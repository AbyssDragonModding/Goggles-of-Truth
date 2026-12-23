<*
 egui_vulkan::Painter - a complete Vulkan presenter for one or more native windows (egui
 viewports): it owns the instance (+ validation in debug builds), device, queue, render pass,
 a `Renderer` (pipeline, textures) shared by all windows, and per window a surface, swapchain
 and frame synchronisation. The windows themselves are not owned: pass a
 raw_window_handle::NativeWindowHandle (Win32 HWND, Xlib Window or a macOS CAMetalLayer),
 or let your windowing library create the surface (`PainterOptions.create_surface`, e.g.
 glfwCreateWindowSurface / SDL_Vulkan_CreateSurface).

 ```
 Painter painter;
 painter.init(window.native_handle())!;          // viewport 0 (ROOT)
 defer painter.destroy();
 // each frame:
 painter.paint_and_update_textures(window.inner_size_px(), ppp, clear_color, primitives, &textures_delta)!;
 // more windows (egui viewports, ids are (ulong)egui::ViewportId):
 painter.add_viewport(child_id, child_window.native_handle())!;
 painter.paint_viewport(child_id, child_window.inner_size_px(), ppp, clear_color, child_primitives, &child_delta)!;
 painter.remove_viewport(child_id);              // before destroying the child window
 ```
 A zero window size (minimized) skips rendering but still applies the texture delta, so no
 texture update is ever lost. Swapchains are recreated automatically on resize,
 OUT_OF_DATE and SUBOPTIMAL. Textures are shared by all windows; a freed or replaced texture is
 destroyed only once no frame in flight of any window can use it.

 Linking: the vendor `vulkan` library links the Vulkan loader (vulkan-1.lib/.dll on Windows,
 libvulkan elsewhere; on macOS libvulkan from the Vulkan SDK / MoltenVK).
*>
module egui_vulkan @feat(EGUI_VULKAN & !WASM);
import vulkan::vk, raw_window_handle, emath, ecolor, epaint, std::io, std::collections::list, std::core::env, std::math @norecurse;

<* No physical device (GPU) with Vulkan support for the surface. *>
excuse NO_VULKAN_DEVICE;

<* Frames the CPU may record ahead of the GPU. *>
const uint FRAMES_IN_FLIGHT = 2;

<* A native window description (see the raw_window_handle module). *>
alias NativeWindowHandle = raw_window_handle::NativeWindowHandle;
<* Which kind of native window a NativeWindowHandle is. *>
alias SurfaceKind = raw_window_handle::SurfaceKind;
<* A NativeWindowHandle for a Win32 window. *>
alias win32_window_handle = raw_window_handle::win32_window_handle;
<* A NativeWindowHandle for an Xlib window. *>
alias xlib_window_handle = raw_window_handle::xlib_window_handle;
<* A NativeWindowHandle for a CAMetalLayer (macOS, MoltenVK). *>
alias metal_layer_handle = raw_window_handle::metal_layer_handle;

<*
 Creates the VkSurfaceKHR of the window for `instance` (see PainterOptions.create_surface).
 Return 0 on failure.
*>
alias CreateSurfaceFn = fn VkSurfaceKHR(VkInstance instance, void* user);

<* Settings of `Painter.init` (egui-wgpu's WgpuConfiguration). *>
struct PainterOptions
{
	<* FIFO presentation; otherwise MAILBOX/IMMEDIATE when available. *>
	bool vsync;
	<* Enable VK_LAYER_KHRONOS_validation + debug messenger if installed. *>
	bool validation;
	<*
	 Ask for a see-through window: use a pre-multiplied (or post-multiplied) composite alpha
	 when the surface supports one, so pixels cleared/painted with alpha < 255 show the
	 desktop. Check `Painter.is_transparent()`: many drivers (e.g. on Windows) only offer opaque.
	*>
	bool transparent;
	<*
	 Create the surface with this callback instead of from the NativeWindowHandle (which is
	 then ignored, pass `{}`). For windowing libraries with their own Vulkan support:
	 ```
	 fn VkSurfaceKHR glfw_surface(VkInstance instance, void* window)
	 {
	     VkSurfaceKHR surface;
	     return glfw::createWindowSurface(instance, window, null, &surface) == 0 ? surface : 0;
	 }
	 painter.init({}, { .vsync = true, .create_surface = &glfw_surface, .create_surface_user = window,
	                    .extra_instance_extensions = glfw_required_instance_extensions })!;
	 ```
	*>
	CreateSurfaceFn create_surface;
	<* Passed to `create_surface`. *>
	void* create_surface_user;
	<*
	 Instance extensions to enable in addition to VK_KHR_surface (+ debug utils / portability
	 enumeration when used): with `create_surface`, the ones your windowing library requires
	 (glfwGetRequiredInstanceExtensions, SDL_Vulkan_GetInstanceExtensions).
	*>
	ZString[] extra_instance_extensions;
}

<* vsync on; validation in safe (debug) builds. *>
const PainterOptions DEFAULT_PAINTER_OPTIONS = { .vsync = true, .validation = env::COMPILER_SAFE_MODE };

<* The instance extension that creates surfaces for `kind`. *>
fn ZString surface_extension_name(SurfaceKind kind)
{
	switch (kind)
	{
		case WIN32: return KHR_WIN32_SURFACE_EXTENSION_NAME;
		case XLIB: return KHR_XLIB_SURFACE_EXTENSION_NAME;
		case METAL: return EXT_METAL_SURFACE_EXTENSION_NAME;
	}
}

<* The instance extension that creates surfaces for `kind`. *>
fn ZString SurfaceKind.extension_name(self) => surface_extension_name(self);

fn VkSurfaceKHR? create_native_surface(ExtFns* fns, VkInstance instance, NativeWindowHandle handle) @local
{
	VkSurfaceKHR surface;
	switch (handle.kind)
	{
		case WIN32:
			if (!fns.create_win32_surface) return MISSING_FUNCTION~;
			VkWin32SurfaceCreateInfoKHR info = { .sType = STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR, .hinstance = handle.display, .hwnd = (void*)(uptr)handle.window };
			check(fns.create_win32_surface(instance, &info, null, &surface))!;
		case XLIB:
			if (!fns.create_xlib_surface) return MISSING_FUNCTION~;
			VkXlibSurfaceCreateInfoKHR info = { .sType = STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR, .dpy = handle.display, .window = (CULong)handle.window };
			check(fns.create_xlib_surface(instance, &info, null, &surface))!;
		case METAL:
			if (!fns.create_metal_surface) return MISSING_FUNCTION~;
			VkMetalSurfaceCreateInfoEXT info = { .sType = STRUCTURE_TYPE_METAL_SURFACE_CREATE_INFO_EXT, .pLayer = handle.display };
			check(fns.create_metal_surface(instance, &info, null, &surface))!;
	}
	return surface;
}

<* One image of the swapchain and what is needed to render into it. *>
struct SwapchainImage
{
	VkImage image;
	VkImageView view;
	VkFramebuffer framebuffer;
}

<*
 A render pass and egui pipeline for one swapchain color format. Windows whose surfaces offer
 the same format share one (the usual case: every window gets the first window's format).
*>
struct RenderTarget
{
	VkFormat format;
	VkRenderPass render_pass;
	<* 0 for the first target: the Renderer's own pipeline (made for that render pass by Renderer.init). *>
	VkPipeline pipeline;
}

<*
 The surface, swapchain and frame synchronisation of one window (Rust egui-wgpu's
 `SurfaceState`). Heap allocated, so pointers to it stay valid while the viewport exists.
*>
struct ViewportSurface
{
	ulong id;
	VkSurfaceKHR surface;
	VkSurfaceFormatKHR surface_format;
	int present_mode;              // VkPresentModeKHR
	uint target;                   // index into Painter.targets
	bool transparent;              // the swapchain composites with alpha (see PainterOptions.transparent)

	VkSwapchainKHR swapchain;
	VkExtent2D extent;
	List{SwapchainImage} images;
	// One "render finished" semaphore per swapchain image (not per frame): a semaphore given to
	// vkQueuePresentKHR can only be reused once that image is acquired again.
	List{VkSemaphore} render_finished;
	bool swapchain_dirty;

	VkCommandBuffer[FRAMES_IN_FLIGHT] command_buffers;
	VkFence[FRAMES_IN_FLIGHT] in_flight;
	VkSemaphore[FRAMES_IN_FLIGHT] image_available;
	<* Serial of the submission each fence guards while it may be pending (0: none). *>
	ulong[FRAMES_IN_FLIGHT] submitted;
	<* Vertex and index buffers of each frame slot. *>
	FrameResources[FRAMES_IN_FLIGHT] buffers;
	uint frame;
}

<* No viewport with this id was added to the Painter. *>
excuse VIEWPORT_NOT_FOUND;
<* The painter's queue family cannot present to the new window's surface (another GPU drives it). *>
excuse PRESENT_NOT_SUPPORTED;

<*
 Owns the Vulkan instance, device, render pass(es) and Renderer, and per window (viewport) a
 surface, swapchain and frame sync, and paints egui into them (egui-wgpu's Painter).
 Viewport 0 (ROOT) is the window given to `init`; more windows are added with `add_viewport`.
*>
struct Painter
{
	<* Allocates the target and viewport lists, the viewport surfaces and the renderer's lists (given to `init`). *>
	Allocator allocator;
	PainterOptions options;
	ExtFns fns;                    // extension entry points of this instance/device
	VkInstance instance;
	VkDebugUtilsMessengerEXT messenger;
	bool validation;
	VkPhysicalDevice gpu;
	VkDevice device;
	uint queue_family;
	VkQueue queue;
	<* The render pass of the first window's format (`targets[0]`): paint callbacks build their pipelines for it. *>
	VkRenderPass render_pass;
	<* The first window's surface format. *>
	VkSurfaceFormatKHR surface_format;
	VkCommandPool command_pool;
	List{RenderTarget} targets;
	List{ViewportSurface*} viewports;
	<* Serial of the next queue submission (starts at 1). *>
	ulong next_serial;

	Renderer renderer;
}

uint g_validation_errors @local;
uint g_validation_warnings @local;

<* Number of validation-layer errors reported so far (all painters; loader/"general" messages excluded). *>
fn uint validation_error_count() => g_validation_errors;
<* Number of validation-layer warnings reported so far (all painters; loader/"general" messages excluded). *>
fn uint validation_warning_count() => g_validation_warnings;

<*
 Debug-utils callback used by the Painter: prints warnings/errors and counts validation
 messages (see validation_error_count). Reuse it for your own instances via
 debug_messenger_create_info().
*>
fn VkBool32 debug_callback(VkFlags severity, VkFlags types, VkDebugUtilsMessengerCallbackDataEXT* data, void* user_data)
{
	if (!(types & (DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT | DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT)))
	{
		// Loader messages (e.g. about third-party implicit layers installed on the system).
		io::eprintfn("[vulkan loader] %s", data.pMessage);
		return vk::VK_FALSE;
	}
	if (severity & DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT)
	{
		g_validation_errors++;
		io::eprintfn("[vulkan error] %s", data.pMessage);
	}
	else if (severity & DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT)
	{
		g_validation_warnings++;
		io::eprintfn("[vulkan warning] %s", data.pMessage);
	}
	return vk::VK_FALSE;
}

<* Messenger settings (warnings + errors, all message types) routed to debug_callback. *>
fn VkDebugUtilsMessengerCreateInfoEXT debug_messenger_create_info()
{
	return {
		.sType = STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT,
		.messageSeverity = DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT | DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT,
		.messageType = DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT | DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT | DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT,
		.pfnUserCallback = &debug_callback,
	};
}

<* True if the Khronos validation layer is installed (false also when the layers cannot be listed). *>
fn bool validation_layer_available()
{
	@pool()
	{
		VkLayerProperties[]? layers = enumerate_instance_layers(tmem);
		if (catch layers) return false;
		return has_layer(layers, KHRONOS_VALIDATION_LAYER_NAME);
	};
}

<*
 Create everything needed to present to the native window `handle` (ignored when
 `options.create_surface` is set); it becomes viewport 0 (ROOT). The painter's own memory (lists, viewport surfaces)
 comes from `allocator`.
 @return? NO_VULKAN_DEVICE : "no GPU can present to this window"
 @return? MISSING_FUNCTION : "the loader lacks a needed extension entry point"
 @return? INITIALIZATION_FAILED : "or any other Vulkan fault (INCOMPATIBLE_DRIVER: no driver installed)"
 @require options.create_surface != null || handle.is_valid() : "pass a native window handle or a create_surface callback"
*>
fn void? Painter.init(&self, NativeWindowHandle handle, PainterOptions options = DEFAULT_PAINTER_OPTIONS, Allocator allocator = mem)
{
	*self = { .allocator = allocator, .options = options, .next_serial = 1 };
	self.targets.init(allocator);
	self.viewports.init(allocator);
	defer catch self.destroy();
	VkSurfaceKHR surface;
	// Runs before self.destroy() above (which destroys the instance).
	defer catch if (surface) self.fns.destroy_surface(self.instance, surface, null);

	@pool()
	{
		// ---- instance
		VkLayerProperties[] layers = enumerate_instance_layers(tmem)!;
		self.validation = options.validation && has_layer(layers, KHRONOS_VALIDATION_LAYER_NAME);
		ZString[1] layer_buf = { KHRONOS_VALIDATION_LAYER_NAME };
		ZString[] layer_names = layer_buf[:self.validation ? 1 : 0];
		VkExtensionProperties[] instance_exts = enumerate_instance_extensions(tmem)!;
		List{ZString} extensions;
		extensions.init(tmem);
		extensions.push(KHR_SURFACE_EXTENSION_NAME);
		if (options.create_surface)
		{
			foreach (e : options.extra_instance_extensions) push_unique(&extensions, e);
		}
		else
		{
			extensions.push(surface_extension_name(handle.kind));
			extensions.push_all(options.extra_instance_extensions);
		}
		if (self.validation) extensions.push(EXT_DEBUG_UTILS_EXTENSION_NAME);
		// MoltenVK (macOS) is a "portability" driver: it is only listed when asked for.
		bool portability = has_extension(instance_exts, KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME);
		if (portability) push_unique(&extensions, KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME);
		// VK_KHR_portability_subset (enabled on the device below) requires this one on a 1.0 instance.
		if (portability && has_extension(instance_exts, KHR_GET_PHYSICAL_DEVICE_PROPERTIES_2_EXTENSION_NAME))
		{
			push_unique(&extensions, KHR_GET_PHYSICAL_DEVICE_PROPERTIES_2_EXTENSION_NAME);
		}

		VkDebugUtilsMessengerCreateInfoEXT messenger_info = debug_messenger_create_info();
		VkApplicationInfo app = {
			.sType = APPLICATION_INFO,
			.pApplicationName = "egui",
			.pEngineName = "egui_vulkan",
			.apiVersion = vk::VK_API_VERSION_1_0,
		};
		VkInstanceCreateInfo instance_info = {
			.sType = INSTANCE_CREATE_INFO,
			.pNext = self.validation ? &messenger_info : null,
			.flags = portability ? INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR : 0,
			.pApplicationInfo = &app,
			.enabledLayerCount = (uint)layer_names.len,
			.ppEnabledLayerNames = zstring_array(layer_names),
			.enabledExtensionCount = (uint)extensions.len(),
			.ppEnabledExtensionNames = zstring_array(extensions.array_view()),
		};
		check(vk::createInstance(&instance_info, null, &self.instance))!;
		self.fns.load_instance(self.instance);
		if (self.validation && self.fns.create_debug_utils_messenger)
		{
			check(self.fns.create_debug_utils_messenger(self.instance, &messenger_info, null, &self.messenger))!;
		}
		if (!self.fns.get_physical_device_surface_support || !self.fns.destroy_surface) return MISSING_FUNCTION~;

		// ---- surface
		if (options.create_surface)
		{
			surface = options.create_surface(self.instance, options.create_surface_user);
			if (!surface) return INITIALIZATION_FAILED~;
		}
		else
		{
			surface = create_native_surface(&self.fns, self.instance, handle)!;
		}

		// ---- physical device: graphics + present + swapchain; prefer discrete
		bool found = false;
		int best_score = -1;
		foreach (gpu : enumerate_physical_devices(tmem, self.instance)!)
		{
			// A GPU whose extensions cannot be listed is skipped like one without a swapchain.
			VkExtensionProperties[]? exts = enumerate_device_extensions(tmem, gpu);
			if (catch exts) continue;
			if (!has_extension(exts, KHR_SWAPCHAIN_EXTENSION_NAME)) continue;
			foreach (i, family : queue_families(tmem, gpu))
			{
				if (!(family.queueFlags & QUEUE_GRAPHICS)) continue;
				VkBool32 supported;
				if ((int)self.fns.get_physical_device_surface_support(gpu, (uint)i, surface, &supported) != 0 || !supported) continue;
				VkPhysicalDeviceProperties props = physical_device_properties(gpu);
				int score = props.deviceType == DISCRETE_GPU ? 2 : props.deviceType == INTEGRATED_GPU ? 1 : 0;
				if (score > best_score)
				{
					best_score = score;
					self.gpu = gpu;
					self.queue_family = (uint)i;
					found = true;
				}
				break;
			}
		}
		if (!found) return NO_VULKAN_DEVICE~;

		// ---- device
		float priority = 1.0f;
		VkDeviceQueueCreateInfo queue_info = {
			.sType = DEVICE_QUEUE_CREATE_INFO,
			.queueFamilyIndex = self.queue_family,
			.queueCount = 1,
			.pQueuePriorities = &priority,
		};
		// A portability implementation (MoltenVK) requires VK_KHR_portability_subset to be enabled.
		ZString[2] device_exts = { KHR_SWAPCHAIN_EXTENSION_NAME, KHR_PORTABILITY_SUBSET_EXTENSION_NAME };
		bool subset = has_extension(enumerate_device_extensions(tmem, self.gpu)!, KHR_PORTABILITY_SUBSET_EXTENSION_NAME);
		VkDeviceCreateInfo device_info = {
			.sType = DEVICE_CREATE_INFO,
			.queueCreateInfoCount = 1,
			.pQueueCreateInfos = &queue_info,
			.enabledExtensionCount = subset ? 2 : 1,
			.ppEnabledExtensionNames = zstring_array(&device_exts),
		};
		check(vk::createDevice(self.gpu, &device_info, null, &self.device))!;
		vk::getDeviceQueue(self.device, self.queue_family, 0, &self.queue);
		self.fns.load_device(self.device);
		if (!self.fns.create_swapchain || !self.fns.queue_present || !self.fns.acquire_next_image) return MISSING_FUNCTION~;
	};

	// ---- command pool shared by the per-window command buffers
	VkCommandPoolCreateInfo pool_info = {
		.sType = COMMAND_POOL_CREATE_INFO,
		.flags = (VkFlags)VkCommandPoolCreateFlagBits.RESET_COMMAND_BUFFER_BIT,
		.queueFamilyIndex = self.queue_family,
	};
	check(vk::createCommandPool(self.device, &pool_info, null, &self.command_pool))!;

	// ---- the root window: surface format, render pass + Renderer (first target), swapchain sync
	VkSurfaceKHR root = surface;
	surface = (VkSurfaceKHR)0;   // add_surface owns it now (and destroys it on failure)
	ViewportSurface* vp = self.add_surface(0, root)!;
	self.render_pass = self.targets[0].render_pass;
	self.surface_format = vp.surface_format;
}

<* Prefer B8G8R8A8_UNORM / R8G8B8A8_UNORM, then any non-sRGB format. *>
fn VkSurfaceFormatKHR choose_surface_format(VkSurfaceFormatKHR[] formats)
{
	foreach (f : formats) if (f.format == B8G8R8A8_UNORM && f.colorSpace == COLOR_SPACE_SRGB_NONLINEAR_KHR) return f;
	foreach (f : formats) if (f.format == R8G8B8A8_UNORM && f.colorSpace == COLOR_SPACE_SRGB_NONLINEAR_KHR) return f;
	foreach (f : formats) if (f.format == A2B10G10R10_UNORM_PACK32 && f.colorSpace == COLOR_SPACE_SRGB_NONLINEAR_KHR) return f;
	if (formats.len == 1 && formats[0].format == UNDEFINED) return { B8G8R8A8_UNORM, COLOR_SPACE_SRGB_NONLINEAR_KHR };
	return formats[0];
}

<*
 The format for a further window: one of `existing` (formats that already have a render pass,
 so the pipeline is shared) when the surface offers it, else choose_surface_format.
*>
fn VkSurfaceFormatKHR choose_viewport_surface_format(VkSurfaceFormatKHR[] formats, VkFormat[] existing)
{
	foreach (e : existing)
	{
		foreach (f : formats) if (f.format == e && f.colorSpace == COLOR_SPACE_SRGB_NONLINEAR_KHR) return f;
		if (formats.len == 1 && formats[0].format == UNDEFINED) return { e, COLOR_SPACE_SRGB_NONLINEAR_KHR };
	}
	return choose_surface_format(formats);
}

<* MAILBOX or IMMEDIATE when vsync is off and supported, otherwise FIFO (always available). Modes are VkPresentModeKHR values. *>
fn int choose_present_mode(int[] modes, bool vsync)
{
	if (vsync) return PRESENT_MODE_FIFO_KHR;
	foreach (m : modes) if (m == PRESENT_MODE_MAILBOX_KHR) return m;
	foreach (m : modes) if (m == PRESENT_MODE_IMMEDIATE_KHR) return m;
	return PRESENT_MODE_FIFO_KHR;
}

fn VkRenderPass? create_render_pass(VkDevice device, VkFormat format) @local
{
	VkAttachmentDescription color = {
		.format = format,
		.samples = COUNT_1_BIT,
		.loadOp = CLEAR,
		.storeOp = STORE,
		.stencilLoadOp = DONT_CARE,
		.stencilStoreOp = DONT_CARE,
		.initialLayout = UNDEFINED,
		.finalLayout = IMAGE_LAYOUT_PRESENT_SRC_KHR,
	};
	VkAttachmentReference color_ref = { .attachment = 0, .layout = COLOR_ATTACHMENT_OPTIMAL };
	VkSubpassDescription subpass = {
		.pipelineBindPoint = GRAPHICS,
		.colorAttachmentCount = 1,
		.pColorAttachments = &color_ref,
	};
	// Wait for the acquire semaphore (signalled at COLOR_ATTACHMENT_OUTPUT) before the layout transition.
	VkSubpassDependency dependency = {
		.srcSubpass = vk::VK_SUBPASS_EXTERNAL,
		.dstSubpass = 0,
		.srcStageMask = STAGE_COLOR_ATTACHMENT_OUTPUT,
		.dstStageMask = STAGE_COLOR_ATTACHMENT_OUTPUT,
		.srcAccessMask = 0,
		.dstAccessMask = ACCESS_COLOR_ATTACHMENT_WRITE,
	};
	VkRenderPassCreateInfo info = {
		.sType = RENDER_PASS_CREATE_INFO,
		.attachmentCount = 1,
		.pAttachments = &color,
		.subpassCount = 1,
		.pSubpasses = &subpass,
		.dependencyCount = 1,
		.pDependencies = &dependency,
	};
	VkRenderPass render_pass;
	check(vk::createRenderPass(device, &info, null, &render_pass))!;
	return render_pass;
}

<*
 Index of the render target for `format`, created on first use: the first one also
 initialises the Renderer (whose pipeline it uses), later ones get their own pipeline.
*>
fn uint? Painter.target_for(&self, VkFormat format)
{
	foreach (i, &t : self.targets) if (t.format == format) return (uint)i;
	RenderTarget t = { .format = format };
	t.render_pass = create_render_pass(self.device, format)!;
	defer catch vk::destroyRenderPass(self.device, t.render_pass, null);
	if (self.targets.is_empty())
	{
		self.renderer.init(self.gpu, self.device, t.render_pass, 0, FRAMES_IN_FLIGHT, self.allocator)!;
	}
	else
	{
		t.pipeline = self.renderer.create_pipeline_for(t.render_pass)!;
	}
	self.targets.push(t);
	return (uint)self.targets.len() - 1;
}

<*
 Make `surface` (owned from now on: destroyed on failure too) the window of viewport `id`:
 checks present support, picks its format/present mode and creates its frame sync. The
 swapchain is created on the first paint, when the size is known.
 @return? PRESENT_NOT_SUPPORTED, OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY
*>
fn ViewportSurface*? Painter.add_surface(&self, ulong id, VkSurfaceKHR surface)
{
	VkDevice device = self.device;
	ViewportSurface* vp = alloc::new(self.allocator, ViewportSurface, { .id = id, .surface = surface, .swapchain_dirty = true });
	vp.images.init(self.allocator);
	vp.render_finished.init(self.allocator);
	defer catch self.destroy_viewport_surface(vp);

	VkBool32 supported;
	check(self.fns.get_physical_device_surface_support(self.gpu, self.queue_family, surface, &supported))!;
	if (!supported) return PRESENT_NOT_SUPPORTED~;
	@pool()
	{
		uint n;
		check(self.fns.get_physical_device_surface_formats(self.gpu, surface, &n, null))!;
		if (n == 0) return PRESENT_NOT_SUPPORTED~;
		VkSurfaceFormatKHR[] formats = alloc::new_array(tmem, VkSurfaceFormatKHR, n);
		check(self.fns.get_physical_device_surface_formats(self.gpu, surface, &n, formats.ptr))!;
		VkFormat[] existing = alloc::new_array(tmem, VkFormat, self.targets.len());
		foreach (i, &t : self.targets) existing[i] = t.format;
		vp.surface_format = choose_viewport_surface_format(formats[:n], existing);
		check(self.fns.get_physical_device_surface_present_modes(self.gpu, surface, &n, null))!;
		int[] modes = alloc::new_array(tmem, int, n);
		check(self.fns.get_physical_device_surface_present_modes(self.gpu, surface, &n, modes.ptr))!;
		vp.present_mode = choose_present_mode(modes[:n], self.options.vsync);
	};
	vp.target = self.target_for(vp.surface_format.format)!;

	VkCommandBufferAllocateInfo cmd_info = {
		.sType = COMMAND_BUFFER_ALLOCATE_INFO,
		.commandPool = self.command_pool,
		.level = PRIMARY,
		.commandBufferCount = FRAMES_IN_FLIGHT,
	};
	check(vk::allocateCommandBuffers(device, &cmd_info, &vp.command_buffers))!;
	VkFenceCreateInfo fence_info = { .sType = FENCE_CREATE_INFO, .flags = (VkFlags)VkFenceCreateFlagBits.SIGNALED_BIT };
	VkSemaphoreCreateInfo semaphore_info = { .sType = SEMAPHORE_CREATE_INFO };
	for (uint i = 0; i < FRAMES_IN_FLIGHT; i++)
	{
		check(vk::createFence(device, &fence_info, null, &vp.in_flight[i]))!;
		check(vk::createSemaphore(device, &semaphore_info, null, &vp.image_available[i]))!;
	}
	self.viewports.push(vp);
	return vp;
}

<* Destroy everything of one window (the GPU must be done with it) and free it. *>
fn void Painter.destroy_viewport_surface(&self, ViewportSurface* vp)
{
	VkDevice device = self.device;
	self.destroy_swapchain_resources(vp);
	if (vp.swapchain) self.fns.destroy_swapchain(device, vp.swapchain, null);
	foreach (s : vp.render_finished) vk::destroySemaphore(device, s, null);
	for (uint i = 0; i < FRAMES_IN_FLIGHT; i++)
	{
		if (vp.in_flight[i]) vk::destroyFence(device, vp.in_flight[i], null);
		if (vp.image_available[i]) vk::destroySemaphore(device, vp.image_available[i], null);
		if (vp.buffers[i].vertices.buffer) self.renderer.destroy_buffer(&vp.buffers[i].vertices);
		if (vp.buffers[i].indices.buffer) self.renderer.destroy_buffer(&vp.buffers[i].indices);
	}
	if (vp.command_buffers[0]) vk::freeCommandBuffers(device, self.command_pool, FRAMES_IN_FLIGHT, &vp.command_buffers);
	if (vp.surface) self.fns.destroy_surface(self.instance, vp.surface, null);
	vp.images.free();
	vp.render_finished.free();
	alloc::free(self.allocator, vp);
}

<*
 Add the window of viewport `viewport_id` (Rust egui-wgpu `Painter::set_window(id, Some(window))`):
 a surface for the native window `handle`, or made by `create_surface` (then `handle` is
 ignored; e.g. glfwCreateWindowSurface). Its instance extension must have been enabled at
 `init` (same window system as the first window, or `PainterOptions.extra_instance_extensions`).
 Textures, pipelines and the device are shared with the other windows. An existing viewport with
 this id is replaced. Painting starts with `paint_viewport`.
 @return? PRESENT_NOT_SUPPORTED : "the painter's GPU queue cannot present to this window"
 @return? MISSING_FUNCTION : "the surface extension for this kind of window is not enabled"
 @return? INITIALIZATION_FAILED : "create_surface failed, or any other Vulkan fault"
 @require self.device != (VkDevice)0 : "init the painter first"
 @require create_surface != null || handle.is_valid() : "pass a native window handle or a create_surface callback"
*>
fn void? Painter.add_viewport(&self, ulong viewport_id, NativeWindowHandle handle, CreateSurfaceFn create_surface = null, void* create_surface_user = null)
{
	self.remove_viewport(viewport_id);
	VkSurfaceKHR surface;
	if (create_surface)
	{
		surface = create_surface(self.instance, create_surface_user);
		if (!surface) return INITIALIZATION_FAILED~;
	}
	else
	{
		surface = create_native_surface(&self.fns, self.instance, handle)!;
	}
	self.add_surface(viewport_id, surface)!;
}

<*
 Destroy the surface, swapchain and frame sync of viewport `viewport_id` (Rust
 `set_window(id, None)`); call it before destroying the window. Waits for the GPU only if the
 window has presented something (presentation is not fence-tracked, so then it waits for the
 queue). Unknown ids are ignored. Textures stay (they are shared).
*>
fn void Painter.remove_viewport(&self, ulong viewport_id)
{
	foreach (i, vp : self.viewports)
	{
		if (vp.id != viewport_id) continue;
		bool used = false;
		foreach (s : vp.submitted) if (s) used = true;
		if (used || vp.swapchain) vk::queueWaitIdle(self.queue);
		self.viewports.remove_at(i);
		self.destroy_viewport_surface(vp);
		self.renderer.release_completed(self.oldest_pending_serial());
		return;
	}
}

<* True if viewport `viewport_id` has a window (ROOT, id 0, from `init`; others from `add_viewport`). *>
fn bool Painter.has_viewport(&self, ulong viewport_id) => @ok(self.viewport(viewport_id));

<*
 The window state of a viewport.
 @return? VIEWPORT_NOT_FOUND
*>
fn ViewportSurface*? Painter.viewport(&self, ulong viewport_id)
{
	foreach (vp : self.viewports) if (vp.id == viewport_id) return vp;
	return VIEWPORT_NOT_FOUND~;
}

<* Number of windows (viewports) the painter presents to. *>
fn sz Painter.viewport_count(&self) => self.viewports.len();

<*
 The render pass the viewport's frames are drawn in (the same as `render_pass` unless its
 surface needed another color format): pipelines of paint callbacks must be compatible with it.
 @return? VIEWPORT_NOT_FOUND
*>
fn VkRenderPass? Painter.viewport_render_pass(&self, ulong viewport_id) => self.targets[self.viewport(viewport_id)!.target].render_pass;

<*
 The serial of the oldest submission (of any window) the GPU may still be executing,
 `ulong::max` if none: resources retired by older submissions can be destroyed.
*>
fn ulong Painter.oldest_pending_serial(&self)
{
	ulong oldest = ulong::max;
	foreach (vp : self.viewports)
	{
		for (uint i = 0; i < FRAMES_IN_FLIGHT; i++)
		{
			ulong s = vp.submitted[i];
			if (!s) continue;
			if ((int)vk::getFenceStatus(self.device, vp.in_flight[i]) == 0)
			{
				vp.submitted[i] = 0;
				continue;
			}
			if (s < oldest) oldest = s;
		}
	}
	return oldest;
}

<* The largest texture side the GPU supports (pass to egui_win32::State.init / RawInput.max_texture_side). *>
fn uint Painter.max_texture_side(&self) => self.renderer.max_texture_side();

<* Name of the selected GPU. *>
fn String Painter.adapter_name(&self, Allocator allocator)
{
	VkPhysicalDeviceProperties props = physical_device_properties(self.gpu);
	return @fixed_name(props.deviceName).copy(allocator);
}

<* Destroy everything that belongs to the current swapchain of `vp` (not the swapchain itself). *>
fn void Painter.destroy_swapchain_resources(&self, ViewportSurface* vp)
{
	foreach (&img : vp.images)
	{
		vk::destroyFramebuffer(self.device, img.framebuffer, null);
		vk::destroyImageView(self.device, img.view, null);
	}
	vp.images.clear();
}

<*
 (Re)create the swapchain of `vp` for `size_px`. Returns false when the surface currently has
 zero size (minimized), in which case nothing can be presented.
*>
fn bool? Painter.recreate_swapchain(&self, ViewportSurface* vp, uint[<2>] size_px)
{
	VkDevice device = self.device;
	VkSurfaceCapabilitiesKHR caps;
	check(self.fns.get_physical_device_surface_capabilities(self.gpu, vp.surface, &caps))!;
	VkExtent2D extent = caps.currentExtent;
	if (extent.width == uint::max)
	{
		extent = {
			math::clamp(size_px[0], caps.minImageExtent.width, caps.maxImageExtent.width),
			math::clamp(size_px[1], caps.minImageExtent.height, caps.maxImageExtent.height),
		};
	}
	if (extent.width == 0 || extent.height == 0) return false;

	// The old images may still be used by frames in flight or pending presents of this window.
	if (vp.swapchain) check(vk::queueWaitIdle(self.queue))!;
	self.destroy_swapchain_resources(vp);

	uint image_count = caps.minImageCount + 1;
	if (caps.maxImageCount > 0 && image_count > caps.maxImageCount) image_count = caps.maxImageCount;
	VkFlags supported = caps.supportedCompositeAlpha;
	VkFlags composite = COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
	vp.transparent = false;
	if (self.options.transparent && supported & COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR)
	{
		composite = COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR;
		vp.transparent = true;
	}
	else if (self.options.transparent && supported & COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR)
	{
		composite = COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR;
		vp.transparent = true;
	}
	else if (!(supported & COMPOSITE_ALPHA_OPAQUE_BIT_KHR))
	{
		composite = supported & COMPOSITE_ALPHA_INHERIT_BIT_KHR ? COMPOSITE_ALPHA_INHERIT_BIT_KHR : COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR;
	}
	VkSwapchainKHR old = vp.swapchain;
	VkSwapchainCreateInfoKHR info = {
		.sType = STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
		.surface = vp.surface,
		.minImageCount = image_count,
		.imageFormat = vp.surface_format.format,
		.imageColorSpace = vp.surface_format.colorSpace,
		.imageExtent = extent,
		.imageArrayLayers = 1,
		.imageUsage = IMAGE_USAGE_COLOR_ATTACHMENT,
		.imageSharingMode = EXCLUSIVE,
		.preTransform = caps.currentTransform,
		.compositeAlpha = composite,
		.presentMode = vp.present_mode,
		.clipped = vk::VK_TRUE,
		.oldSwapchain = old,
	};
	check(self.fns.create_swapchain(device, &info, null, &vp.swapchain))!;
	if (old) self.fns.destroy_swapchain(device, old, null);
	vp.extent = extent;
	VkRenderPass render_pass = self.targets[vp.target].render_pass;

	@pool()
	{
		uint n;
		check(self.fns.get_swapchain_images(device, vp.swapchain, &n, null))!;
		VkImage[] images = alloc::new_array(tmem, VkImage, n);
		check(self.fns.get_swapchain_images(device, vp.swapchain, &n, images.ptr))!;
		foreach (image : images[:n])
		{
			SwapchainImage img = { .image = image };
			VkImageViewCreateInfo view_info = {
				.sType = IMAGE_VIEW_CREATE_INFO,
				.image = image,
				.viewType = TYPE_2D,
				.format = vp.surface_format.format,
				.subresourceRange = { .aspectMask = ASPECT_COLOR, .levelCount = 1, .layerCount = 1 },
			};
			check(vk::createImageView(device, &view_info, null, &img.view))!;
			defer catch vk::destroyImageView(device, img.view, null);
			VkFramebufferCreateInfo fb_info = {
				.sType = FRAMEBUFFER_CREATE_INFO,
				.renderPass = render_pass,
				.attachmentCount = 1,
				.pAttachments = &img.view,
				.width = extent.width,
				.height = extent.height,
				.layers = 1,
			};
			check(vk::createFramebuffer(device, &fb_info, null, &img.framebuffer))!;
			vp.images.push(img);
		}
	};
	// Semaphores are kept across recreations (only grown): destroying one that a pending
	// present might still wait on is not allowed.
	VkSemaphoreCreateInfo semaphore_info = { .sType = SEMAPHORE_CREATE_INFO };
	while (vp.render_finished.len() < vp.images.len())
	{
		VkSemaphore s;
		check(vk::createSemaphore(device, &semaphore_info, null, &s))!;
		vp.render_finished.push(s);
	}
	vp.swapchain_dirty = false;
	return true;
}

<*
 Draw one frame of viewport `viewport_id` into its window: upload `textures_delta.set` (textures
 are shared by all windows), clear to `clear_color` (premultiplied sRGBA), draw `primitives`
 (running `CallbackFn` paint callbacks: `prepare` before the render pass, the paint step inside
 it), present, then apply `textures_delta.free` — a freed texture is destroyed only once the
 frames in flight of every window are finished. `size_px` is the client size in physical
 pixels; {0, 0} (minimized) only updates textures. The swapchain is recreated on resize,
 OUT_OF_DATE and SUBOPTIMAL. `textures_delta` may be null.
 @return? VIEWPORT_NOT_FOUND : "no window was added for this id (the texture delta is not applied)"
 @return? DEVICE_LOST : "or any other Vulkan fault; OUT_OF_DATE/SUBOPTIMAL are handled internally"
*>
fn void? Painter.paint_viewport(&self, ulong viewport_id, sz[2] size_px, float pixels_per_point, Color32 clear_color,
                                ClippedPrimitive[] primitives, TexturesDelta* textures_delta = null)
{
	ViewportSurface* vp = self.viewport(viewport_id)!;
	VkDevice device = self.device;
	uint f = vp.frame;
	VkCommandBuffer cmd = vp.command_buffers[f];
	check(vk::waitForFences(device, 1, &vp.in_flight[f], vk::VK_TRUE, ulong::max))!;
	vp.submitted[f] = 0;
	self.renderer.release_completed(self.oldest_pending_serial());
	ulong serial = self.next_serial++;
	self.renderer.begin_submission(f, &vp.buffers[f], serial);
	RenderTarget* target = &self.targets[vp.target];
	self.renderer.use_pipeline(target.pipeline);

	uint[<2>] size = { (uint)size_px[0], (uint)size_px[1] };
	bool render = size[0] > 0 && size[1] > 0;
	if (render && (vp.swapchain_dirty || vp.extent.width != size[0] || vp.extent.height != size[1]))
	{
		render = self.recreate_swapchain(vp, size)!;
	}
	uint image_index;
	if (render)
	{
		int acquired = (int)self.fns.acquire_next_image(device, vp.swapchain, ulong::max, vp.image_available[f], (VkFence)0, &image_index);
		if (acquired == ERROR_OUT_OF_DATE_KHR)
		{
			vp.swapchain_dirty = true;
			render = false;
		}
		else
		{
			check((VkResult)acquired)!;
			// SUBOPTIMAL: still usable, present this frame and recreate next frame.
			if (acquired == SUBOPTIMAL_KHR) vp.swapchain_dirty = true;
		}
	}

	check(vk::resetCommandBuffer(cmd, 0))!;
	VkCommandBufferBeginInfo begin_info = { .sType = COMMAND_BUFFER_BEGIN_INFO, .flags = (VkFlags)VkCommandBufferUsageFlagBits.ONE_TIME_SUBMIT_BIT };
	check(vk::beginCommandBuffer(cmd, &begin_info))!;
	if (textures_delta) self.renderer.update_textures(cmd, textures_delta)!;
	if (render)
	{
		self.renderer.prepare_callbacks(cmd, { vp.extent.width, vp.extent.height }, pixels_per_point, primitives);
		VkClearValue clear = { .color = { .float32 = {
			clear_color[0] / 255.0f, clear_color[1] / 255.0f, clear_color[2] / 255.0f, clear_color[3] / 255.0f } } };
		VkRenderPassBeginInfo rp_info = {
			.sType = RENDER_PASS_BEGIN_INFO,
			.renderPass = target.render_pass,
			.framebuffer = vp.images[image_index].framebuffer,
			.renderArea = { .extent = vp.extent },
			.clearValueCount = 1,
			.pClearValues = &clear,
		};
		vk::cmdBeginRenderPass(cmd, &rp_info, INLINE);
		self.renderer.paint(cmd, { vp.extent.width, vp.extent.height }, pixels_per_point, primitives)!;
		vk::cmdEndRenderPass(cmd);
	}
	check(vk::endCommandBuffer(cmd))!;

	VkFlags wait_stage = STAGE_COLOR_ATTACHMENT_OUTPUT;
	VkSubmitInfo submit = { .sType = SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &cmd };
	if (render)
	{
		submit.waitSemaphoreCount = 1;
		submit.pWaitSemaphores = &vp.image_available[f];
		submit.pWaitDstStageMask = &wait_stage;
		submit.signalSemaphoreCount = 1;
		submit.pSignalSemaphores = &vp.render_finished[image_index];
	}
	check(vk::resetFences(device, 1, &vp.in_flight[f]))!;
	check(vk::queueSubmit(self.queue, 1, &submit, vp.in_flight[f]))!;
	vp.submitted[f] = serial;

	// Retired with this submission's serial: destroyed once every window's frames up to it are done.
	if (textures_delta) self.renderer.free_textures(textures_delta);

	if (render)
	{
		VkPresentInfoKHR present = {
			.sType = STRUCTURE_TYPE_PRESENT_INFO_KHR,
			.waitSemaphoreCount = 1,
			.pWaitSemaphores = &vp.render_finished[image_index],
			.swapchainCount = 1,
			.pSwapchains = &vp.swapchain,
			.pImageIndices = &image_index,
		};
		int presented = (int)self.fns.queue_present(self.queue, &present);
		if (presented == ERROR_OUT_OF_DATE_KHR || presented == SUBOPTIMAL_KHR)
		{
			vp.swapchain_dirty = true;
		}
		else
		{
			check((VkResult)presented)!;
		}
	}
	vp.frame = (f + 1) % FRAMES_IN_FLIGHT;
}

<*
 Draw one frame of the first window (viewport 0, the one given to `init`); see `paint_viewport`.
 `window_size_px` is the client size in physical pixels; {0, 0} (minimized) only updates textures.
 @return? VIEWPORT_NOT_FOUND : "viewport 0 was removed"
 @return? DEVICE_LOST : "or any other Vulkan fault; OUT_OF_DATE/SUBOPTIMAL are handled internally"
*>
fn void? Painter.paint_and_update_textures(&self, sz[<2>] window_size_px, float pixels_per_point, Color32 clear_color,
                                           ClippedPrimitive[] primitives, TexturesDelta* textures_delta = null)
{
	return self.paint_viewport(0, { window_size_px[0], window_size_px[1] }, pixels_per_point, clear_color, primitives, textures_delta);
}

<* Wait for the GPU and destroy everything, all windows' surfaces included (idempotent). *>
fn void Painter.destroy(&self)
{
	if (self.device)
	{
		VkDevice device = self.device;
		vk::deviceWaitIdle(device);
		foreach (vp : self.viewports) self.destroy_viewport_surface(vp);
		self.viewports.clear();
		self.renderer.destroy();
		foreach (&t : self.targets)
		{
			if (t.pipeline) vk::destroyPipeline(device, t.pipeline, null);
			if (t.render_pass) vk::destroyRenderPass(device, t.render_pass, null);
		}
		if (self.command_pool) vk::destroyCommandPool(device, self.command_pool, null);
		vk::destroyDevice(device, null);
	}
	if (self.instance)
	{
		if (self.messenger && self.fns.destroy_debug_utils_messenger) self.fns.destroy_debug_utils_messenger(self.instance, self.messenger, null);
		vk::destroyInstance(self.instance, null);
	}
	self.targets.free();
	self.viewports.free();
	*self = {};
}

<* True if the first window is really see-through (PainterOptions.transparent was granted by the surface). *>
fn bool Painter.is_transparent(&self) => self.is_viewport_transparent(0);

<* True if the window of `viewport_id` is really see-through (false for unknown ids or before its first frame). *>
fn bool Painter.is_viewport_transparent(&self, ulong viewport_id)
{
	if (try vp = self.viewport(viewport_id)) return vp.transparent;
	return false;
}
