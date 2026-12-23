<*
 Drawing the overlay's windows of their own ("Windows can leave the game"): an overlay window dragged past the game
 window's edge is an egui viewport shown in a desktop window of its own (overlay_platform's own windows). The view
 runs that viewport's egui pass inside the game window's frame (egui's immediate viewports) and hands its meshes here
 (`paint_own_window`), which draws them into the window's own swapchain and presents it, on the game's device and
 the queue the game window's frame draws on (`own_window_frame_context`, set by draw_overlay for its frame).

 The game must never wait for these windows: an image is taken only if one is free right away (no timeout), and the
 swapchain presents without waiting for vsync when the system allows it (mailbox, else immediate). A frame without a
 free image still uploads the textures egui changed in that pass (the game window's frame draws with them too), in a
 command buffer of its own. Each window keeps a surface and swapchain of its own, made through the next layer like
 every call the layer makes; they share the painter (pipeline, textures) with the game window. A render pass of
 another format than the game window's gets a pipeline of its own.

 A window egui didn't show in a frame is destroyed after that frame (`end_own_window_frame`), with its Vulkan
 objects; so is every one when the overlay hides.
*>
module goggles::overlay::vulkan_layer @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::vk;
import goggles::overlay::egui_painter;
import goggles::overlay::overlay_platform;
import epaint;
import std::collections::list;
import std::core::mem::allocators;

<* One window of the overlay's own, as the layer draws it. *>
struct OwnWindowTarget
{
	ulong viewport_id;
	void* window;
	DeviceDispatch* device;
	VkSurfaceKHR surface;
	VkSwapchainKHR swapchain;
	VkFormat format;
	VkExtent2D extent;
	VkRenderPass render_pass;
	<* the painter's pipeline is made for the game window's format; another format gets its own *>
	VkPipeline own_pipeline;
	List{VkImage} images;
	<* one per swapchain image (view, framebuffer, command buffer, fence, the semaphore the present waits for) *>
	List{OverlayFrame} frames;
	<* the semaphores images are taken with, one more than the images, used in turn; each with the frame that last
	   waited for it (its fence says when the semaphore is free again), -1 for none *>
	List{VkSemaphore} acquire_semaphores;
	List{int} acquire_semaphore_frames;
	sz next_acquire_semaphore;
	<* for a frame without a free image: the textures egui changed are uploaded in this one *>
	OverlayFrame upload_frame;
	<* the swapchain must be made again (resized, out of date) *>
	bool swapchain_stale;
	<* the surface can't be drawn into (no present support, no format): nothing is drawn, the textures still go up *>
	bool unusable;
	bool shown_this_frame;
}

List{OwnWindowTarget*} own_window_targets @local;

<* What the game window's frame being made draws on (set by draw_overlay around the view's frame; null device: none) *>
struct OwnWindowFrameContext
{
	DeviceDispatch* device;
	VkQueue queue;
	uint queue_family;
	<* the queue is the game's, shared with it: every use takes the device's lock *>
	bool queue_shared_with_game;
}
OwnWindowFrameContext own_window_frame_context @private;

bool logged_own_window_failure @local;

fn void log_own_window_failure(String what) @local
{
	if (logged_own_window_failure) return;
	logged_own_window_failure = true;
	log_line("a window of the overlay's own on the desktop can't be drawn: %s (logged once)", what);
}

fn OwnWindowTarget* own_window_target_of(ulong viewport_id) @local
{
	foreach (target : own_window_targets) if (target.viewport_id == viewport_id) return target;
	return null;
}

<* A function of the instance, from the next link (null when it has none). *>
macro instance_function($Type, DeviceDispatch* device, ZString name) @local
{
	return ($Type)next_instance_function(device.instance.instance, name);
}

// ------------------------------------------------------------------------------------------- making and destroying

fn void destroy_frame_objects(DeviceDispatch* device, OverlayFrame* frame) @local
{
	DeviceFunctions* functions = &device.functions;
	if (frame.finished_fence)
	{
		functions.vkWaitForFences(device.device, 1, &frame.finished_fence, 1, ulong::max);
		functions.vkDestroyFence(device.device, frame.finished_fence, null);
	}
	if (frame.finished_semaphore) functions.vkDestroySemaphore(device.device, frame.finished_semaphore, null);
	if (frame.command_pool) functions.vkDestroyCommandPool(device.device, frame.command_pool, null);
	if (frame.framebuffer) functions.vkDestroyFramebuffer(device.device, frame.framebuffer, null);
	if (frame.image_view) functions.vkDestroyImageView(device.device, frame.image_view, null);
	egui_painter::destroy_mesh_buffers(device.device, functions, &frame.mesh_buffers);
	*frame = {};
}

<* The swapchain and what was made for its images (the surface stays). *>
fn void destroy_own_window_swapchain(OwnWindowTarget* target) @local
{
	DeviceDispatch* device = target.device;
	DeviceFunctions* functions = &device.functions;
	foreach (&frame : target.frames) destroy_frame_objects(device, frame);
	target.frames.clear();
	foreach (semaphore : target.acquire_semaphores) functions.vkDestroySemaphore(device.device, semaphore, null);
	target.acquire_semaphores.clear();
	target.acquire_semaphore_frames.clear();
	target.next_acquire_semaphore = 0;
	target.images.clear();
	if (target.swapchain)
	{
		// a semaphore an image was taken with may still be waited on by the presentation engine
		functions.vkDeviceWaitIdle(device.device);
		functions.vkDestroySwapchainKHR(device.device, target.swapchain, null);
		target.swapchain = 0;
	}
}

<* Everything of the target, its desktop window included (render thread), and the target itself. *>
fn void destroy_own_window_target(OwnWindowTarget* target) @local
{
	DeviceDispatch* device = target.device;
	DeviceFunctions* functions = &device.functions;
	destroy_own_window_swapchain(target);
	destroy_frame_objects(device, &target.upload_frame);
	if (target.own_pipeline) functions.vkDestroyPipeline(device.device, target.own_pipeline, null);
	if (target.render_pass) functions.vkDestroyRenderPass(device.device, target.render_pass, null);
	if (target.surface && device.instance.destroy_surface)
	{
		device.instance.destroy_surface(device.instance.instance, target.surface, null);
	}
	overlay_platform::destroy_own_window(target.viewport_id);
	target.images.free();
	target.frames.free();
	target.acquire_semaphores.free();
	target.acquire_semaphore_frames.free();
	free(target);
}

<* After the game window's frame: the windows egui didn't show in it go. *>
fn void end_own_window_frame() @private
{
	for (sz index = own_window_targets.len(); index > 0; index--)
	{
		OwnWindowTarget* target = own_window_targets[index - 1];
		if (target.shown_this_frame)
		{
			target.shown_this_frame = false;
			continue;
		}
		own_window_targets.remove_at(index - 1);
		destroy_own_window_target(target);
	}
}

<* Every window drawn on `device` goes (the device is being destroyed, or the painter moves to another). *>
fn void destroy_own_windows_of(DeviceDispatch* device) @private
{
	for (sz index = own_window_targets.len(); index > 0; index--)
	{
		OwnWindowTarget* target = own_window_targets[index - 1];
		if (target.device != device) continue;
		own_window_targets.remove_at(index - 1);
		destroy_own_window_target(target);
	}
}

<* The oldest unfinished frame number among the own windows' frames of `device` (at most `oldest`). *>
fn ulong oldest_unfinished_own_window_serial(DeviceDispatch* device, ulong oldest) @private
{
	foreach (target : own_window_targets)
	{
		if (target.device != device) continue;
		foreach (&frame : target.frames)
		{
			if (frame.serial == 0 || frame.serial >= oldest) continue;
			if (device.functions.vkGetFenceStatus(device.device, frame.finished_fence) != vk::SUCCESS) oldest = frame.serial;
		}
		OverlayFrame* upload = &target.upload_frame;
		if (upload.serial != 0 && upload.serial < oldest
			&& device.functions.vkGetFenceStatus(device.device, upload.finished_fence) != vk::SUCCESS) oldest = upload.serial;
	}
	return oldest;
}

<* A command pool, buffer, signaled fence and semaphore for `frame` on `queue_family`. *>
fn bool create_frame_commands(DeviceDispatch* device, OverlayFrame* frame, uint queue_family) @local
{
	DeviceFunctions* functions = &device.functions;
	VkCommandPoolCreateInfo pool_info = {
		.s_type = vk::STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
		.flags = vk::COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
		.queue_family_index = queue_family,
	};
	if (functions.vkCreateCommandPool(device.device, &pool_info, null, &frame.command_pool) != vk::SUCCESS) return false;
	VkCommandBufferAllocateInfo buffer_info = {
		.s_type = vk::STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
		.command_pool = frame.command_pool,
		.level = vk::COMMAND_BUFFER_LEVEL_PRIMARY,
		.command_buffer_count = 1,
	};
	if (functions.vkAllocateCommandBuffers(device.device, &buffer_info, &frame.command_buffer) != vk::SUCCESS) return false;
	if (device.set_device_loader_data) device.set_device_loader_data(device.device, frame.command_buffer);
	if (!create_signaled_fence(device, &frame.finished_fence)) return false;
	VkFlagsCreateInfo semaphore_info = { .s_type = vk::STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
	return functions.vkCreateSemaphore(device.device, &semaphore_info, null, &frame.finished_semaphore) == vk::SUCCESS;
}

<*
 The surface of the target's window, its format and render pass (cleared: the window shows nothing of the game), and
 a pipeline of its own when that format isn't the game window's. False when the window can't be drawn into.
*>
fn bool prepare_own_window_surface(OwnWindowTarget* target, OwnWindowFrameContext* context) @local
{
	DeviceDispatch* device = target.device;
	PfnCreateWin32SurfaceKHR create_surface = instance_function(PfnCreateWin32SurfaceKHR, device, "vkCreateWin32SurfaceKHR");
	PfnGetPhysicalDeviceSurfaceSupportKHR get_support = instance_function(PfnGetPhysicalDeviceSurfaceSupportKHR, device, "vkGetPhysicalDeviceSurfaceSupportKHR");
	PfnGetPhysicalDeviceSurfaceFormatsKHR get_formats = instance_function(PfnGetPhysicalDeviceSurfaceFormatsKHR, device, "vkGetPhysicalDeviceSurfaceFormatsKHR");
	if (!create_surface || !get_support || !get_formats)
	{
		log_own_window_failure("the game's Vulkan has no Windows surfaces");
		return false;
	}
	VkWin32SurfaceCreateInfoKHR surface_info = {
		.s_type = vk::STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR,
		.hwnd = target.window,
	};
	if (create_surface(device.instance.instance, &surface_info, null, &target.surface) != vk::SUCCESS)
	{
		target.surface = 0;
		log_own_window_failure("its surface couldn't be made");
		return false;
	}
	VkBool32 supported;
	if (get_support(device.physical_device, context.queue_family, target.surface, &supported) != vk::SUCCESS || !supported)
	{
		log_own_window_failure("the queue the overlay draws on can't present to it");
		return false;
	}
	uint format_count;
	if (get_formats(device.physical_device, target.surface, &format_count, null) != vk::SUCCESS || format_count == 0)
	{
		log_own_window_failure("its surface has no formats");
		return false;
	}
	@pool()
	{
		VkSurfaceFormatKHR[] formats = alloc::new_array(tmem, VkSurfaceFormatKHR, format_count);
		get_formats(device.physical_device, target.surface, &format_count, formats.ptr);
		// the game window's format (the painter's pipeline fits it, and the windows look the same), else plain BGRA
		target.format = formats[0].format;
		foreach (candidate : formats[:format_count])
		{
			if (candidate.format == device.overlay_render_pass_format) target.format = candidate.format;
		}
		if (target.format != device.overlay_render_pass_format)
		{
			foreach (candidate : formats[:format_count])
			{
				if (candidate.format == vk::FORMAT_B8G8R8A8_UNORM) target.format = candidate.format;
			}
		}
	};
	VkAttachmentDescription attachment = {
		.format = target.format,
		.samples = vk::SAMPLE_COUNT_1_BIT,
		.load_op = vk::ATTACHMENT_LOAD_OP_CLEAR,
		.store_op = vk::ATTACHMENT_STORE_OP_STORE,
		.stencil_load_op = vk::ATTACHMENT_LOAD_OP_DONT_CARE,
		.stencil_store_op = vk::ATTACHMENT_STORE_OP_DONT_CARE,
		.initial_layout = vk::IMAGE_LAYOUT_UNDEFINED,
		.final_layout = vk::IMAGE_LAYOUT_PRESENT_SRC_KHR,
	};
	VkAttachmentReference color_reference = { 0, vk::IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL };
	VkSubpassDescription subpass = {
		.pipeline_bind_point = vk::PIPELINE_BIND_POINT_GRAPHICS,
		.color_attachment_count = 1,
		.color_attachments = &color_reference,
	};
	VkSubpassDependency dependency = {
		.src_subpass = vk::SUBPASS_EXTERNAL,
		.dst_subpass = 0,
		.src_stage_mask = vk::PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
		.dst_stage_mask = vk::PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
		.src_access_mask = 0,
		.dst_access_mask = vk::ACCESS_COLOR_ATTACHMENT_READ_BIT | vk::ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
	};
	VkRenderPassCreateInfo render_pass_info = {
		.s_type = vk::STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO,
		.attachment_count = 1,
		.attachments = &attachment,
		.subpass_count = 1,
		.subpasses = &subpass,
		.dependency_count = 1,
		.dependencies = &dependency,
	};
	if (device.functions.vkCreateRenderPass(device.device, &render_pass_info, null, &target.render_pass) != vk::SUCCESS)
	{
		target.render_pass = 0;
		log_own_window_failure("its render pass couldn't be made");
		return false;
	}
	// a pipeline fits every render pass of the same format: the painter's own does unless the format differs
	if (target.format != device.overlay_render_pass_format)
	{
		VkPipeline? made = painter.create_pipeline(target.render_pass);
		if (catch made)
		{
			log_own_window_failure("its drawing couldn't be set up");
			return false;
		}
		target.own_pipeline = made;
	}
	return create_frame_commands(device, &target.upload_frame, context.queue_family);
}

<* The swapchain for the window's size now, and its images' frames. False when there is nothing to draw into now
   (a zero size) or it can't be made. *>
fn bool prepare_own_window_swapchain(OwnWindowTarget* target, OwnWindowFrameContext* context) @local
{
	DeviceDispatch* device = target.device;
	DeviceFunctions* functions = &device.functions;
	PfnGetPhysicalDeviceSurfaceCapabilitiesKHR get_capabilities = instance_function(PfnGetPhysicalDeviceSurfaceCapabilitiesKHR, device, "vkGetPhysicalDeviceSurfaceCapabilitiesKHR");
	PfnGetPhysicalDeviceSurfacePresentModesKHR get_present_modes = instance_function(PfnGetPhysicalDeviceSurfacePresentModesKHR, device, "vkGetPhysicalDeviceSurfacePresentModesKHR");
	if (!get_capabilities || !get_present_modes) return false;
	VkSurfaceCapabilitiesKHR capabilities;
	if (get_capabilities(device.physical_device, target.surface, &capabilities) != vk::SUCCESS) return false;
	VkExtent2D extent = capabilities.current_extent;
	if (extent.width == vk::EXTENT_FROM_SWAPCHAIN)
	{
		int x;
		int y;
		int width;
		int height;
		if (!overlay_platform::own_window_client_rect(target.viewport_id, &x, &y, &width, &height)) return false;
		extent = { (uint)width, (uint)height };
	}
	if (extent.width == 0 || extent.height == 0) return false;
	if (target.swapchain && !target.swapchain_stale && extent.width == target.extent.width && extent.height == target.extent.height) return true;

	destroy_own_window_swapchain(target);
	target.swapchain_stale = false;
	CInt present_mode = vk::PRESENT_MODE_FIFO_KHR;
	uint mode_count;
	if (get_present_modes(device.physical_device, target.surface, &mode_count, null) == vk::SUCCESS && mode_count > 0)
	{
		@pool()
		{
			CInt[] modes = alloc::new_array(tmem, CInt, mode_count);
			get_present_modes(device.physical_device, target.surface, &mode_count, modes.ptr);
			// never wait for vsync in the game's frame: mailbox, else immediate
			foreach (mode : modes[:mode_count]) if (mode == vk::PRESENT_MODE_IMMEDIATE_KHR) present_mode = mode;
			foreach (mode : modes[:mode_count]) if (mode == vk::PRESENT_MODE_MAILBOX_KHR) present_mode = mode;
		};
	}
	uint image_count = capabilities.min_image_count + 1;
	if (capabilities.max_image_count > 0 && image_count > capabilities.max_image_count) image_count = capabilities.max_image_count;
	VkFlags composite_alpha = vk::COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
	if ((capabilities.supported_composite_alpha & composite_alpha) == 0)
	{
		composite_alpha = vk::COMPOSITE_ALPHA_INHERIT_BIT_KHR;
		if ((capabilities.supported_composite_alpha & composite_alpha) == 0) composite_alpha = capabilities.supported_composite_alpha & (~capabilities.supported_composite_alpha + 1);
	}
	VkSwapchainCreateInfoKHR swapchain_info = {
		.s_type = vk::STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
		.surface = target.surface,
		.min_image_count = image_count,
		.image_format = target.format,
		.image_color_space = 0,
		.image_extent = extent,
		.image_array_layers = 1,
		.image_usage = vk::IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
		.image_sharing_mode = vk::SHARING_MODE_EXCLUSIVE,
		.pre_transform = (capabilities.supported_transforms & vk::SURFACE_TRANSFORM_IDENTITY_BIT_KHR) != 0
			? vk::SURFACE_TRANSFORM_IDENTITY_BIT_KHR : capabilities.current_transform,
		.composite_alpha = composite_alpha,
		.present_mode = present_mode,
		.clipped = 1,
	};
	if (functions.vkCreateSwapchainKHR(device.device, &swapchain_info, null, &target.swapchain) != vk::SUCCESS)
	{
		target.swapchain = 0;
		return false;
	}
	target.extent = extent;
	uint count;
	functions.vkGetSwapchainImagesKHR(device.device, target.swapchain, &count, null);
	target.images.clear();
	for (uint index = 0; index < count; index++) target.images.push(0);
	functions.vkGetSwapchainImagesKHR(device.device, target.swapchain, &count, target.images.entries);

	VkFlagsCreateInfo semaphore_info = { .s_type = vk::STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
	for (uint index = 0; index <= count; index++)
	{
		VkSemaphore semaphore;
		if (functions.vkCreateSemaphore(device.device, &semaphore_info, null, &semaphore) != vk::SUCCESS) return false;
		target.acquire_semaphores.push(semaphore);
		target.acquire_semaphore_frames.push(-1);
	}
	foreach (image : target.images)
	{
		target.frames.push({});
		OverlayFrame* frame = &target.frames[^1];
		VkImageViewCreateInfo view_info = {
			.s_type = vk::STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
			.image = image,
			.view_type = vk::IMAGE_VIEW_TYPE_2D,
			.format = target.format,
			.subresource_range = { vk::IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 },
		};
		if (functions.vkCreateImageView(device.device, &view_info, null, &frame.image_view) != vk::SUCCESS) return false;
		VkFramebufferCreateInfo framebuffer_info = {
			.s_type = vk::STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO,
			.render_pass = target.render_pass,
			.attachment_count = 1,
			.attachments = &frame.image_view,
			.width = extent.width,
			.height = extent.height,
			.layers = 1,
		};
		if (functions.vkCreateFramebuffer(device.device, &framebuffer_info, null, &frame.framebuffer) != vk::SUCCESS) return false;
		if (!create_frame_commands(device, frame, context.queue_family)) return false;
	}
	return true;
}

// ------------------------------------------------------------------------------------------- drawing

<* Submits `frame`'s command buffer on the context's queue (waiting for `wait`, signaling `signal`, either 0). *>
fn bool submit_own_window_frame(OwnWindowFrameContext* context, OverlayFrame* frame, VkSemaphore wait, VkSemaphore signal, ulong serial) @local
{
	DeviceDispatch* device = context.device;
	DeviceFunctions* functions = &device.functions;
	VkFlags wait_stage = vk::PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
	VkSubmitInfo submit_info = {
		.s_type = vk::STRUCTURE_TYPE_SUBMIT_INFO,
		.wait_semaphore_count = wait ? 1 : 0,
		.wait_semaphores = &wait,
		.wait_dst_stage_mask = &wait_stage,
		.command_buffer_count = 1,
		.command_buffers = &frame.command_buffer,
		.signal_semaphore_count = signal ? 1 : 0,
		.signal_semaphores = &signal,
	};
	functions.vkResetFences(device.device, 1, &frame.finished_fence);
	VkResult result;
	@with_shared_queue_lock(context.queue_shared_with_game ? device : null, context.queue)
	{
		result = functions.vkQueueSubmit(context.queue, 1, &submit_info, frame.finished_fence);
	};
	if (result == vk::SUCCESS)
	{
		frame.serial = serial;
		return true;
	}
	log_line("a window of the overlay's own couldn't be drawn (VkResult %d)", result);
	// the fence was reset and nothing will signal it: a new one, signaled
	functions.vkDestroyFence(device.device, frame.finished_fence, null);
	frame.finished_fence = 0;
	create_signaled_fence(device, &frame.finished_fence);
	return false;
}

fn void begin_commands(DeviceFunctions* functions, OverlayFrame* frame) @local
{
	functions.vkResetCommandBuffer(frame.command_buffer, 0);
	VkCommandBufferBeginInfo begin_info = {
		.s_type = vk::STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
		.flags = vk::COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
	};
	functions.vkBeginCommandBuffer(frame.command_buffer, &begin_info);
}

<*
 Takes a free swapchain image of the target right away, with the next acquire semaphore. False when none is free
 now (or the swapchain must be made again); `*semaphore_index` is the semaphore used.
*>
fn bool acquire_own_window_image(OwnWindowTarget* target, uint* image_index, sz* semaphore_index) @local
{
	DeviceDispatch* device = target.device;
	DeviceFunctions* functions = &device.functions;
	sz slot = target.next_acquire_semaphore;
	// the semaphore is free again once the frame that waited for it has finished
	int waited_by = target.acquire_semaphore_frames[slot];
	if (waited_by >= 0 && functions.vkGetFenceStatus(device.device, target.frames[waited_by].finished_fence) != vk::SUCCESS) return false;
	VkResult result = functions.vkAcquireNextImageKHR(device.device, target.swapchain, 0, target.acquire_semaphores[slot], 0, image_index);
	if (result == vk::ERROR_OUT_OF_DATE_KHR || result == vk::ERROR_SURFACE_LOST_KHR)
	{
		target.swapchain_stale = true;
		return false;
	}
	if (result != vk::SUCCESS && result != vk::SUBOPTIMAL_KHR) return false;
	if (result == vk::SUBOPTIMAL_KHR) target.swapchain_stale = true;
	target.next_acquire_semaphore = (slot + 1) % target.acquire_semaphores.len();
	*semaphore_index = slot;
	return true;
}

<*
 Draws an own window's egui pass into `window` (overlay_platform's, null when it couldn't be made): `primitives` for
 its `width_pixels` x `height_pixels` client area at `pixels_per_point`, over `clear_color` (premultiplied), after
 uploading the textures `delta` changed; then presents it. Called by the view on the render thread, inside
 draw_overlay's frame (holding overlay_platform's lock and the layer's @pool).
*>
fn void paint_own_window(ulong viewport_id, void* window, int width_pixels, int height_pixels, float pixels_per_point,
	float[4] clear_color, TexturesDelta* delta, ClippedPrimitive[] primitives)
{
	OwnWindowFrameContext* context = &own_window_frame_context;
	DeviceDispatch* device = context.device;
	if (!device || painter_device != device) return;
	DeviceFunctions* functions = &device.functions;

	OwnWindowTarget* target = own_window_target_of(viewport_id);
	if (!target && window)
	{
		// Lists never initialized would take the frame's scratch memory: a target outlives the frame
		if (!own_window_targets.is_initialized()) own_window_targets.init(mem);
		target = mem::new(OwnWindowTarget, { .viewport_id = viewport_id, .window = window, .device = device });
		target.images.init(mem);
		target.frames.init(mem);
		target.acquire_semaphores.init(mem);
		target.acquire_semaphore_frames.init(mem);
		own_window_targets.push(target);
		target.unusable = !prepare_own_window_surface(target, context);
	}
	if (target) target.shown_this_frame = true;

	ulong serial = ++device.last_serial;
	painter.current_serial = serial;
	bool has_texture_changes = delta.set.len() > 0;

	uint image_index;
	sz semaphore_index;
	bool drawable = target && !target.unusable && prepare_own_window_swapchain(target, context)
		&& acquire_own_window_image(target, &image_index, &semaphore_index);
	if (!drawable)
	{
		// nothing to draw into now: the textures still go up (the game window's frame draws with them too)
		if (has_texture_changes)
		{
			OverlayFrame* upload = target && target.upload_frame.command_buffer ? &target.upload_frame : null;
			if (!upload)
			{
				log_own_window_failure("the textures of a window without a surface couldn't be sent");
				return;
			}
			functions.vkWaitForFences(device.device, 1, &upload.finished_fence, 1, ulong::max);
			begin_commands(functions, upload);
			if (catch failure = painter.update_textures(upload.command_buffer, delta)) log_painter_failure(failure);
			functions.vkEndCommandBuffer(upload.command_buffer);
			submit_own_window_frame(context, upload, 0, 0, serial);
		}
		painter.free_textures(delta);
		return;
	}

	OverlayFrame* frame = &target.frames[image_index];
	functions.vkWaitForFences(device.device, 1, &frame.finished_fence, 1, ulong::max);
	begin_commands(functions, frame);
	if (catch failure = painter.update_textures(frame.command_buffer, delta)) log_painter_failure(failure);
	VkClearColorValue clear = { clear_color };
	VkRenderPassBeginInfo pass_info = {
		.s_type = vk::STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO,
		.render_pass = target.render_pass,
		.framebuffer = frame.framebuffer,
		.render_area = { .extent = target.extent },
		.clear_value_count = 1,
		.clear_values = &clear,
	};
	functions.vkCmdBeginRenderPass(frame.command_buffer, &pass_info, vk::SUBPASS_CONTENTS_INLINE);
	if (catch failure = painter.paint(frame.command_buffer, &frame.mesh_buffers, target.extent.width, target.extent.height,
		pixels_per_point, primitives, target.own_pipeline))
	{
		log_painter_failure(failure);
	}
	functions.vkCmdEndRenderPass(frame.command_buffer);
	functions.vkEndCommandBuffer(frame.command_buffer);
	painter.free_textures(delta);

	VkSemaphore acquired = target.acquire_semaphores[semaphore_index];
	if (!submit_own_window_frame(context, frame, acquired, frame.finished_semaphore, serial))
	{
		// the acquire semaphore is still signaled and can't be taken with again: start over with a new swapchain
		target.swapchain_stale = true;
		return;
	}
	target.acquire_semaphore_frames[semaphore_index] = (int)image_index;
	VkPresentInfoKHR present_info = {
		.s_type = vk::STRUCTURE_TYPE_PRESENT_INFO_KHR,
		.wait_semaphore_count = 1,
		.wait_semaphores = &frame.finished_semaphore,
		.swapchain_count = 1,
		.swapchains = &target.swapchain,
		.image_indices = &image_index,
	};
	VkResult result;
	@with_shared_queue_lock(context.queue_shared_with_game ? device : null, context.queue)
	{
		result = functions.vkQueuePresentKHR(context.queue, &present_info);
	};
	if (result == vk::ERROR_OUT_OF_DATE_KHR || result == vk::SUBOPTIMAL_KHR || result == vk::ERROR_SURFACE_LOST_KHR) target.swapchain_stale = true;
}
