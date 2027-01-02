<*
 The overlay library's Vulkan layer: draws the overlay (overlay_view.c3, egui) on top of each picture the game presents.

 Why a Vulkan layer, and how it gets loaded: see the comment block at the top of src/platform/overlayinstall.c3. In
 short, both games draw with Vulkan and have no plugin system, so the overlay is a layer the Vulkan loader puts into
 the game's own call chain. On Windows the winmm.dll next to the game turns it on for that process only; on Linux it
 is a user-wide implicit layer the loader loads only into programs started with GOGGLES_OVERLAY=1 (the start script,
 Launch Game), and it stays a plain pass-through unless the program has the overlay installed
 (platform::overlay_folder finds goggles_overlay/overlay_config.toml).

 What the layer does:
   vkCreateInstance / vkCreateDevice   remember the next layer's functions (the "dispatch" of each instance and
                                        device, keyed by the loader's dispatch pointer that every handle starts with)
   vkGetDeviceQueue(2)                  which queue family each queue is (the overlay draws on the present queue)
   vkCreateSwapchainKHR                 its images, size and format; color-attachment use is added so the overlay
                                        can draw into them
   vkQueuePresentKHR                    when the overlay shows: one command buffer that draws egui into the image
                                        being presented, submitted after the game's own work (it waits for the
                                        game's semaphores), and the present then waits for it instead
 Every function the layer does not change goes straight to the next layer or the driver.

 The drawing is egui_painter.c3's. Command buffers the layer allocates get the loader's dispatch pointer
 (vkSetDeviceLoaderData), as the loader requires for dispatchable objects a layer makes itself.

 Ported from the C++ layer (vulkan_layer.cpp, which drew Dear ImGui), keeping how it hooks the game.
*>
module goggles::overlay::vulkan_layer @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::vk;
import goggles::overlay::egui_painter;
import goggles::overlay::overlay_platform;
import goggles::overlay::overlay_view;
import goggles::overlay::overlay_library;
import std::collections::list;
import std::core::mem::allocators;
import std::io;
import std::thread;

// ------------------------------------------------------------------------------------------- what is remembered

struct InstanceDispatch
{
	VkInstance instance;
	uint api_version;
	PfnGetInstanceProcAddr next_get_instance_proc_address;
	PfnDestroyInstance destroy_instance;
	PfnGetPhysicalDeviceQueueFamilyProperties get_queue_family_properties;
	PfnGetPhysicalDeviceMemoryProperties get_memory_properties;
	PfnDestroySurfaceKHR destroy_surface;
}

struct QueueFamilyOfQueue
{
	VkQueue queue;
	uint family;
}

struct DeviceDispatch
{
	VkDevice device;
	VkPhysicalDevice physical_device;
	InstanceDispatch* instance;
	PfnGetDeviceProcAddr next_get_device_proc_address;
	PfnSetDeviceLoaderData set_device_loader_data;
	DeviceFunctions functions;
	List{VkQueueFamilyProperties} queue_families;
	List{QueueFamilyOfQueue} queue_family_of_queue;

	<* The families the game made queues in, and a graphics queue the layer asked for in vkCreateDevice (null when
	   none could be added). Some games present on a queue without graphics (a compute queue), which can't draw: the
	   overlay then draws on this queue, and the swapchain's images are shared between the two families. *>
	List{uint} game_queue_families;
	VkQueue overlay_queue;
	uint overlay_queue_family;
	<* A GPU with a single graphics queue (RADV) leaves none to add: the overlay then shares the game's own. Vulkan
	   wants a queue used by one thread at a time, so every use of it, the game's (hooked below) and the overlay's,
	   takes this lock. *>
	bool overlay_queue_is_games;
	Mutex overlay_queue_lock;

	<* the render pass the overlay draws with (one per device: the painter's pipeline is made for it) *>
	VkRenderPass overlay_render_pass;
	VkFormat overlay_render_pass_format;
	<* the number of the last frame recorded on this device (egui_painter's retiring counts with it) *>
	ulong last_serial;
}

<* What the overlay needs per swapchain image: its view and framebuffer, a command buffer, fence and semaphore of its
   own (one per image, so a semaphore is only reused once its image was presented again), and its mesh buffers. *>
struct OverlayFrame
{
	VkImageView image_view;
	VkFramebuffer framebuffer;
	VkCommandPool command_pool;
	VkCommandBuffer command_buffer;
	VkFence finished_fence;
	VkSemaphore finished_semaphore;
	MeshBuffers mesh_buffers;
	<* the number of the frame last submitted with it (0: none) *>
	ulong serial;
}

struct SwapchainState
{
	VkSwapchainKHR swapchain;
	DeviceDispatch* device;
	void* native_window;
	VkFormat format;
	VkExtent2D extent;
	uint min_image_count;
	List{VkImage} images;
	List{OverlayFrame} frames;
	<* the queue family the frames' command pools are for (uint::max until the first present) *>
	uint frames_queue_family;
	<* the images may be used by the overlay's own queue (concurrent sharing, set when the swapchain was made) *>
	bool shared_with_overlay_queue;
}

<* guards the three lists below (the game may make and destroy its objects on any thread) *>
Mutex layer_mutex @local;
List{InstanceDispatch*} instances @local;
List{DeviceDispatch*} devices @local;
List{SwapchainState*} swapchains @local;

<* This program has the overlay installed (decided at its first vkCreateInstance). When false the layer only passes
   calls on: on Linux it can be loaded into a program started with GOGGLES_OVERLAY=1 that is not one of the games. *>
bool overlay_installed_here @local;
bool overlay_installed_known @local;
// what was already written to the overlay's log once (so a problem in every frame is written once)
bool logged_present_without_window @local;
bool logged_present_without_queue @local;
bool logged_overlay_queue_missing @local;
bool logged_overlay_queue_used @local;
VkResult last_logged_failure @local;

<* The painter draws for one device at a time (egui's textures live on it): the one the overlay last drew for *>
Painter painter @private;
DeviceDispatch* painter_device @private;

fn void start_layer() @init @local
{
	// A system mutex can only fail to be made when the system is out of resources, and a library loading has no one to
	// tell: the layer then runs without its lock, as before C3 had one.
	(void)layer_mutex.init();
	instances.init(mem);
	devices.init(mem);
	swapchains.init(mem);
}

macro void* dispatch_key_of(void* dispatchable_handle) => *(void**)dispatchable_handle;

fn InstanceDispatch* instance_of(void* handle) @local
{
	void* key = dispatch_key_of(handle);
	layer_mutex.lock();
	defer layer_mutex.unlock();
	foreach (instance : instances) if (dispatch_key_of(instance.instance) == key) return instance;
	return null;
}

fn DeviceDispatch* device_of(void* handle) @local
{
	void* key = dispatch_key_of(handle);
	layer_mutex.lock();
	defer layer_mutex.unlock();
	foreach (device : devices) if (dispatch_key_of(device.device) == key) return device;
	return null;
}

fn SwapchainState* swapchain_state_of(VkSwapchainKHR swapchain) @local
{
	layer_mutex.lock();
	defer layer_mutex.unlock();
	foreach (state : swapchains) if (state.swapchain == swapchain) return state;
	return null;
}

<* A line in the overlay's log (cut short past 511 bytes). *>
macro void log_line(String format, args...) @private
{
	char[512] line;
	char[]? text = io::bprintf(line[:511], format, ...args);
	if (catch text) return;
	line[text.len] = 0;
	overlay_library::goggles_overlay_log((ZString)&line);
}

<* Holds `device`'s shared queue lock for the scope when `queue` is the queue the overlay shares with the game. *>
macro @with_shared_queue_lock(DeviceDispatch* device, VkQueue queue; @body)
{
	bool locked = device != null && device.overlay_queue_is_games && queue == device.overlay_queue;
	if (locked) device.overlay_queue_lock.lock();
	defer if (locked) device.overlay_queue_lock.unlock();
	@body();
}

fn bool queue_family_draws(DeviceDispatch* device, uint family) @local
{
	return family < device.queue_families.len() && (device.queue_families[family].queue_flags & vk::QUEUE_GRAPHICS_BIT) != 0;
}

// --------------------------------------------------------------------------------------- the overlay's frames

fn void destroy_frames(SwapchainState* state) @local
{
	DeviceDispatch* device = state.device;
	DeviceFunctions* functions = &device.functions;
	foreach (&frame : state.frames)
	{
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
	}
	state.frames.clear();
	state.frames_queue_family = uint::max;
}

<* The device's render pass for the swapchain's format: it keeps what the game drew (load), and leaves the image
   ready to present. *>
fn bool ensure_render_pass(DeviceDispatch* device, VkFormat format) @local
{
	if (device.overlay_render_pass && device.overlay_render_pass_format == format) return true;
	VkAttachmentDescription attachment = {
		.format = format,
		.samples = vk::SAMPLE_COUNT_1_BIT,
		.load_op = vk::ATTACHMENT_LOAD_OP_LOAD,
		.store_op = vk::ATTACHMENT_STORE_OP_STORE,
		.stencil_load_op = vk::ATTACHMENT_LOAD_OP_DONT_CARE,
		.stencil_store_op = vk::ATTACHMENT_STORE_OP_DONT_CARE,
		.initial_layout = vk::IMAGE_LAYOUT_PRESENT_SRC_KHR,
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
	VkRenderPassCreateInfo info = {
		.s_type = vk::STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO,
		.attachment_count = 1,
		.attachments = &attachment,
		.subpass_count = 1,
		.subpasses = &subpass,
		.dependency_count = 1,
		.dependencies = &dependency,
	};
	VkRenderPass render_pass;
	if (device.functions.vkCreateRenderPass(device.device, &info, null, &render_pass) != vk::SUCCESS) return false;
	if (device.overlay_render_pass)
	{
		device.functions.vkDeviceWaitIdle(device.device);
		// the painter's pipeline belongs to the old render pass: made again for the new one
		if (painter_device == device && @catch(painter.use_render_pass(render_pass)))
		{
			log_line("the overlay's drawing couldn't be set up for the new picture format %d", format);
			device.functions.vkDestroyRenderPass(device.device, render_pass, null);
			return false;
		}
		device.functions.vkDestroyRenderPass(device.device, device.overlay_render_pass, null);
	}
	device.overlay_render_pass = render_pass;
	device.overlay_render_pass_format = format;
	return true;
}

fn bool create_frames(SwapchainState* state, uint queue_family) @local
{
	DeviceDispatch* device = state.device;
	DeviceFunctions* functions = &device.functions;
	destroy_frames(state);
	foreach (image : state.images)
	{
		state.frames.push({});
		OverlayFrame* frame = &state.frames[^1];
		VkImageViewCreateInfo view_info = {
			.s_type = vk::STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
			.image = image,
			.view_type = vk::IMAGE_VIEW_TYPE_2D,
			.format = state.format,
			.subresource_range = { vk::IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 },
		};
		if (functions.vkCreateImageView(device.device, &view_info, null, &frame.image_view) != vk::SUCCESS) return false;
		VkFramebufferCreateInfo framebuffer_info = {
			.s_type = vk::STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO,
			.render_pass = device.overlay_render_pass,
			.attachment_count = 1,
			.attachments = &frame.image_view,
			.width = state.extent.width,
			.height = state.extent.height,
			.layers = 1,
		};
		if (functions.vkCreateFramebuffer(device.device, &framebuffer_info, null, &frame.framebuffer) != vk::SUCCESS) return false;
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
		// a dispatchable object the layer made: it needs the loader's dispatch pointer before any call down the chain
		if (device.set_device_loader_data) device.set_device_loader_data(device.device, frame.command_buffer);
		if (!create_signaled_fence(device, &frame.finished_fence)) return false;
		VkFlagsCreateInfo semaphore_info = { .s_type = vk::STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
		if (functions.vkCreateSemaphore(device.device, &semaphore_info, null, &frame.finished_semaphore) != vk::SUCCESS) return false;
	}
	state.frames_queue_family = queue_family;
	return true;
}

fn bool create_signaled_fence(DeviceDispatch* device, VkFence* fence) @private
{
	VkFlagsCreateInfo info = { .s_type = vk::STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = vk::FENCE_CREATE_SIGNALED_BIT };
	return device.functions.vkCreateFence(device.device, &info, null, fence) == vk::SUCCESS;
}

<* A failure of the painter (each kind once: it may fail every frame). *>
fn void log_painter_failure(fault failure) @private
{
	static fault last_logged;
	if (failure == last_logged) return;
	last_logged = failure;
	log_line("the overlay's drawing failed: %s", failure);
}

<*
 Moves the painter to `device` (egui's textures are then made again on it: the view starts egui anew), or makes it
 the first time.
*>
fn bool ensure_painter(DeviceDispatch* device) @local
{
	if (painter_device == device) return true;
	if (painter_device)
	{
		painter_device.functions.vkDeviceWaitIdle(painter_device.device);
		destroy_own_windows_of(painter_device);
		painter.destroy();
		painter_device = null;
	}
	VkPhysicalDeviceMemoryProperties memory_properties;
	device.instance.get_memory_properties(device.physical_device, &memory_properties);
	if (catch failure = painter.init(device.device, &device.functions, memory_properties, device.overlay_render_pass))
	{
		log_line("the overlay's drawing couldn't be set up (%s): the overlay can't draw", failure);
		painter.destroy();
		return false;
	}
	painter_device = device;
	overlay_view::forget_textures();
	return true;
}

<*
 The oldest frame of `device` still on the GPU, by number (the number the next frame will get when all have finished):
 what the painter retired before it can go.
*>
fn ulong oldest_unfinished_serial(DeviceDispatch* device) @local
{
	ulong oldest = device.last_serial + 1;
	layer_mutex.lock();
	defer layer_mutex.unlock();
	foreach (state : swapchains)
	{
		if (state.device != device) continue;
		foreach (&frame : state.frames)
		{
			if (frame.serial == 0 || frame.serial >= oldest) continue;
			if (device.functions.vkGetFenceStatus(device.device, frame.finished_fence) != vk::SUCCESS) oldest = frame.serial;
		}
	}
	return oldest_unfinished_own_window_serial(device, oldest);
}

<* Draws the overlay into the image being presented. True when a submit was made that signals `*finished`. *>
fn bool draw_overlay(SwapchainState* state, VkQueue queue, uint image_index, VkPresentInfoKHR* present_info, VkSemaphore* finished) @local
{
	DeviceDispatch* device = state.device;
	DeviceFunctions* functions = &device.functions;
	uint present_family = uint::max;
	foreach (entry : device.queue_family_of_queue) if (entry.queue == queue) present_family = entry.family;
	if (present_family == uint::max)
	{
		if (!logged_present_without_queue) log_line("the game presents on a queue the overlay didn't see made: it can't draw");
		logged_present_without_queue = true;
		return false;
	}
	VkQueue draw_queue = queue;
	uint queue_family = present_family;
	// The overlay draws with a graphics pipeline: a queue without graphics (a compute queue some games present on)
	// can't take it. The overlay then draws on a graphics queue of its own, after the game's semaphores, and the
	// present waits for that.
	bool present_queue_draws = queue_family_draws(device, present_family);
	if (!present_queue_draws)
	{
		if (!device.overlay_queue || !state.shared_with_overlay_queue)
		{
			if (!logged_overlay_queue_missing)
			{
				logged_overlay_queue_missing = true;
				log_line("the game presents on queue family %d, which can't draw, and the overlay has no graphics queue to use instead: it stays hidden", present_family);
			}
			return false;
		}
		draw_queue = device.overlay_queue;
		queue_family = device.overlay_queue_family;
		if (!logged_overlay_queue_used)
		{
			logged_overlay_queue_used = true;
			log_line("the game presents on queue family %d, which can't draw: the overlay draws on %s of family %d", present_family,
				device.overlay_queue_is_games ? "the game's own graphics queue, shared with it," : "a queue of its own", queue_family);
		}
	}
	if (image_index >= state.images.len()) return false;

	if (!overlay_view::prepare(state.native_window))
	{
		// hidden: the overlay's own windows on the desktop go too
		end_own_window_frame();
		return false;
	}
	if (!ensure_render_pass(device, state.format)) return false;
	if (state.frames_queue_family != queue_family || state.frames.len() != state.images.len())
	{
		if (!create_frames(state, queue_family))
		{
			log_line("the overlay's frames couldn't be made for a %dx%d picture", state.extent.width, state.extent.height);
			destroy_frames(state);
			return false;
		}
	}
	if (!ensure_painter(device)) return false;

	OverlayFrame* frame = &state.frames[image_index];
	bool submitted;
	@pool()
	{
		PaintJob job;
		// the overlay's own windows draw during the view's frame, on this frame's device and queue (own_window_frames.c3)
		own_window_frame_context = { device, draw_queue, queue_family, !present_queue_draws && device.overlay_queue_is_games };
		bool built = overlay_view::build_frame(state.native_window, state.extent.width, state.extent.height, &job);
		own_window_frame_context = {};
		end_own_window_frame();
		if (!built) return false;

		functions.vkWaitForFences(device.device, 1, &frame.finished_fence, 1, ulong::max);
		ulong serial = ++device.last_serial;
		painter.current_serial = serial;
		painter.release_finished(oldest_unfinished_serial(device));
		functions.vkResetCommandBuffer(frame.command_buffer, 0);
		VkCommandBufferBeginInfo begin_info = {
			.s_type = vk::STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
			.flags = vk::COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
		};
		functions.vkBeginCommandBuffer(frame.command_buffer, &begin_info);
		if (catch failure = painter.update_textures(frame.command_buffer, job.textures_delta)) log_painter_failure(failure);
		VkRenderPassBeginInfo pass_info = {
			.s_type = vk::STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO,
			.render_pass = device.overlay_render_pass,
			.framebuffer = frame.framebuffer,
			.render_area = { .extent = state.extent },
		};
		functions.vkCmdBeginRenderPass(frame.command_buffer, &pass_info, vk::SUBPASS_CONTENTS_INLINE);
		if (catch failure = painter.paint(frame.command_buffer, &frame.mesh_buffers, state.extent.width, state.extent.height,
			job.pixels_per_point, job.primitives))
		{
			log_painter_failure(failure);
		}
		functions.vkCmdEndRenderPass(frame.command_buffer);
		functions.vkEndCommandBuffer(frame.command_buffer);
		painter.free_textures(job.textures_delta);

		VkFlags[] wait_stages = alloc::new_array(tmem, VkFlags, present_info.wait_semaphore_count);
		foreach (&stage : wait_stages) *stage = vk::PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
		VkSubmitInfo submit_info = {
			.s_type = vk::STRUCTURE_TYPE_SUBMIT_INFO,
			.wait_semaphore_count = present_info.wait_semaphore_count,
			.wait_semaphores = present_info.wait_semaphores,
			.wait_dst_stage_mask = wait_stages.ptr,
			.command_buffer_count = 1,
			.command_buffers = &frame.command_buffer,
			.signal_semaphore_count = 1,
			.signal_semaphores = &frame.finished_semaphore,
		};
		functions.vkResetFences(device.device, 1, &frame.finished_fence);
		VkResult result;
		// the shared queue is the overlay's alone for the submit
		@with_shared_queue_lock(present_queue_draws ? null : device, draw_queue)
		{
			result = functions.vkQueueSubmit(draw_queue, 1, &submit_info, frame.finished_fence);
		};
		submitted = result == vk::SUCCESS;
		if (submitted)
		{
			frame.serial = serial;
		}
		else
		{
			log_line("the overlay's drawing couldn't be submitted (VkResult %d)", result);
			// the fence was reset and nothing will signal it: a new one, signaled, so the next frame doesn't wait forever
			functions.vkDestroyFence(device.device, frame.finished_fence, null);
			frame.finished_fence = 0;
			if (!create_signaled_fence(device, &frame.finished_fence)) destroy_frames(state);
		}
	};
	if (!submitted) return false;
	*finished = frame.finished_semaphore;
	return true;
}

// ------------------------------------------------------------------------------------------- the layer's hooks

fn VkLayerInstanceCreateInfo* find_instance_link_info(VkInstanceCreateInfo* create_info, CInt function) @local
{
	VkLayerInstanceCreateInfo* chain = create_info.next;
	while (chain && !(chain.s_type == vk::STRUCTURE_TYPE_LOADER_INSTANCE_CREATE_INFO && chain.function == function)) chain = chain.next;
	return chain;
}

fn VkLayerDeviceCreateInfo* find_device_link_info(VkDeviceCreateInfo* create_info, CInt function) @local
{
	VkLayerDeviceCreateInfo* chain = create_info.next;
	while (chain && !(chain.s_type == vk::STRUCTURE_TYPE_LOADER_DEVICE_CREATE_INFO && chain.function == function)) chain = chain.next;
	return chain;
}

fn VkResult hooked_create_instance(VkInstanceCreateInfo* create_info, void* allocator, VkInstance* instance) @local
{
	allocators::auto_create_temp = true;
	VkLayerInstanceCreateInfo* link_info = find_instance_link_info(create_info, vk::LAYER_LINK_INFO);
	if (!link_info || !link_info.u.layer_info) return vk::ERROR_INITIALIZATION_FAILED;
	PfnGetInstanceProcAddr next_get_instance_proc_address = link_info.u.layer_info.next_get_instance_proc_address;
	// the next layer reads its own link from the chain
	link_info.u.layer_info = link_info.u.layer_info.next;
	PfnCreateInstance next_create_instance = (PfnCreateInstance)next_get_instance_proc_address(null, "vkCreateInstance");
	if (!next_create_instance) return vk::ERROR_INITIALIZATION_FAILED;
	VkResult result = next_create_instance(create_info, allocator, instance);
	if (result != vk::SUCCESS) return result;

	InstanceDispatch* dispatch = mem::new(InstanceDispatch);
	dispatch.instance = *instance;
	dispatch.api_version = vk::API_VERSION_1_0;
	if (create_info.application_info && create_info.application_info.api_version != 0) dispatch.api_version = create_info.application_info.api_version;
	dispatch.next_get_instance_proc_address = next_get_instance_proc_address;
	dispatch.destroy_instance = (PfnDestroyInstance)next_get_instance_proc_address(*instance, "vkDestroyInstance");
	dispatch.get_queue_family_properties = (PfnGetPhysicalDeviceQueueFamilyProperties)next_get_instance_proc_address(*instance, "vkGetPhysicalDeviceQueueFamilyProperties");
	dispatch.get_memory_properties = (PfnGetPhysicalDeviceMemoryProperties)next_get_instance_proc_address(*instance, "vkGetPhysicalDeviceMemoryProperties");
	dispatch.destroy_surface = (PfnDestroySurfaceKHR)next_get_instance_proc_address(*instance, "vkDestroySurfaceKHR");
	layer_mutex.lock();
	instances.push(dispatch);
	layer_mutex.unlock();
	// the model (and its log) start with the game's Vulkan: what goes wrong from here on is written down. A program
	// without the overlay installed starts nothing.
	ZString folder = overlay_platform::overlay_folder();
	if (!overlay_installed_known)
	{
		overlay_installed_here = folder.len() > 0;
		overlay_installed_known = true;
	}
	// pinned before the model's thread starts: the loader unloads a layer between two instances (keep_library_loaded)
	if (overlay_installed_here) overlay_platform::keep_library_loaded();
	if (overlay_installed_here && overlay_library::goggles_overlay_model_start(folder))
	{
		log_line("the game made a Vulkan instance (API %d.%d)", vk::api_version_major(dispatch.api_version), vk::api_version_minor(dispatch.api_version));
	}
	return vk::SUCCESS;
}

fn void hooked_destroy_instance(VkInstance instance, void* allocator) @local
{
	if (!instance) return;
	InstanceDispatch* dispatch = instance_of(instance);
	if (!dispatch) return;
	layer_mutex.lock();
	foreach (index, entry : instances)
	{
		if (entry != dispatch) continue;
		instances.remove_at(index);
		break;
	}
	layer_mutex.unlock();
	dispatch.destroy_instance(instance, allocator);
	free(dispatch);
}

fn void hooked_destroy_surface(VkInstance instance, VkSurfaceKHR surface, void* allocator) @local
{
	overlay_platform::forget_surface(surface);
	InstanceDispatch* dispatch = instance_of(instance);
	if (dispatch && dispatch.destroy_surface) dispatch.destroy_surface(instance, surface, allocator);
}

fn VkResult hooked_create_device(VkPhysicalDevice physical_device, VkDeviceCreateInfo* create_info, void* allocator, VkDevice* device) @local
{
	allocators::auto_create_temp = true;
	InstanceDispatch* instance = instance_of(physical_device);
	VkLayerDeviceCreateInfo* link_info = find_device_link_info(create_info, vk::LAYER_LINK_INFO);
	if (!instance || !link_info || !link_info.u.layer_info) return vk::ERROR_INITIALIZATION_FAILED;
	PfnGetInstanceProcAddr next_get_instance_proc_address = link_info.u.layer_info.next_get_instance_proc_address;
	PfnGetDeviceProcAddr next_get_device_proc_address = link_info.u.layer_info.next_get_device_proc_address;
	link_info.u.layer_info = link_info.u.layer_info.next;
	PfnCreateDevice next_create_device = (PfnCreateDevice)next_get_instance_proc_address(instance.instance, "vkCreateDevice");
	if (!next_create_device) return vk::ERROR_INITIALIZATION_FAILED;

	DeviceDispatch* dispatch = mem::new(DeviceDispatch);
	dispatch.queue_families.init(mem);
	dispatch.queue_family_of_queue.init(mem);
	dispatch.game_queue_families.init(mem);
	dispatch.overlay_queue_family = uint::max;

	VkResult result;
	uint extra_family = uint::max;
	uint extra_index;
	bool share_games_queue;
	@pool()
	{
		// The queue families first: the overlay may ask for one more queue (see DeviceDispatch.overlay_queue).
		uint family_count;
		instance.get_queue_family_properties(physical_device, &family_count, null);
		VkQueueFamilyProperties[] families = alloc::new_array(tmem, VkQueueFamilyProperties, family_count);
		instance.get_queue_family_properties(physical_device, &family_count, families.ptr);
		foreach (family : families[:family_count]) dispatch.queue_families.push(family);
		List{VkDeviceQueueCreateInfo} queue_infos;
		queue_infos.init(tmem);
		for (uint index = 0; index < create_info.queue_create_info_count; index++)
		{
			VkDeviceQueueCreateInfo info = create_info.queue_create_infos[index];
			queue_infos.push(info);
			if (!dispatch.game_queue_families.contains(info.queue_family_index)) dispatch.game_queue_families.push(info.queue_family_index);
		}
		VkDeviceCreateInfo changed_info = *create_info;
		float extra_priority = 1.0f;
		if (overlay_installed_here)
		{
			// a graphics family the game uses and has a queue to spare in: one more queue there, after the game's own
			foreach (&info : queue_infos)
			{
				uint family = info.queue_family_index;
				if (!queue_family_draws(dispatch, family) || info.flags != 0 || info.queue_count == 0) continue;
				if (info.queue_count >= dispatch.queue_families[family].queue_count) continue;
				float[] bumped_priorities = alloc::new_array(tmem, float, (sz)info.queue_count + 1);
				for (uint queue = 0; queue < info.queue_count; queue++) bumped_priorities[queue] = info.queue_priorities[queue];
				bumped_priorities[info.queue_count] = extra_priority;
				extra_family = family;
				extra_index = info.queue_count;
				info.queue_count += 1;
				info.queue_priorities = bumped_priorities.ptr;
				break;
			}
			// otherwise a graphics family the game doesn't use at all
			if (extra_family == uint::max)
			{
				for (uint family = 0; family < dispatch.queue_families.len(); family++)
				{
					if (!queue_family_draws(dispatch, family) || dispatch.queue_families[family].queue_count == 0) continue;
					if (dispatch.game_queue_families.contains(family)) continue;
					queue_infos.push({
						.s_type = vk::STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
						.queue_family_index = family,
						.queue_count = 1,
						.queue_priorities = &extra_priority,
					});
					extra_family = family;
					extra_index = 0;
					break;
				}
			}
			// else a GPU with one graphics queue that the game already uses (RADV): that queue, shared with the game
			if (extra_family == uint::max)
			{
				foreach (&info : queue_infos)
				{
					if (!queue_family_draws(dispatch, info.queue_family_index) || info.flags != 0 || info.queue_count == 0) continue;
					extra_family = info.queue_family_index;
					extra_index = 0;
					share_games_queue = true;
					break;
				}
			}
			if (extra_family != uint::max)
			{
				changed_info.queue_create_info_count = (uint)queue_infos.len();
				changed_info.queue_create_infos = queue_infos.entries;
			}
		}
		result = next_create_device(physical_device, &changed_info, allocator, device);
	};
	if (result != vk::SUCCESS)
	{
		destroy_device_dispatch(dispatch);
		return result;
	}

	dispatch.device = *device;
	dispatch.physical_device = physical_device;
	dispatch.instance = instance;
	dispatch.next_get_device_proc_address = next_get_device_proc_address;
	VkLayerDeviceCreateInfo* loader_data = find_device_link_info(create_info, vk::LOADER_DATA_CALLBACK);
	if (loader_data) dispatch.set_device_loader_data = loader_data.u.set_device_loader_data;
	dispatch.functions.load(*device, next_get_device_proc_address);
	// (void)dispatch.overlay_queue_lock.init(): see start_layer for why a failure is not told
	(void)dispatch.overlay_queue_lock.init();

	if (extra_family != uint::max && dispatch.functions.vkGetDeviceQueue)
	{
		dispatch.functions.vkGetDeviceQueue(*device, extra_family, extra_index, &dispatch.overlay_queue);
		if (dispatch.overlay_queue)
		{
			dispatch.overlay_queue_family = extra_family;
			dispatch.overlay_queue_is_games = share_games_queue;
		}
	}

	if (overlay_installed_here) log_device_queues(dispatch, create_info);

	layer_mutex.lock();
	devices.push(dispatch);
	layer_mutex.unlock();
	return vk::SUCCESS;
}

<* What the GPU offers and what the game took, so a game the overlay can't draw on can be understood from the log. *>
fn void log_device_queues(DeviceDispatch* dispatch, VkDeviceCreateInfo* create_info) @local
{
	@pool()
	{
		DString offered;
		offered.init(tmem);
		foreach (family, properties : dispatch.queue_families)
		{
			VkFlags flags = properties.queue_flags;
			offered.appendf(" %d:%s%s%sx%d", family, flags & vk::QUEUE_GRAPHICS_BIT ? "G" : "", flags & vk::QUEUE_COMPUTE_BIT ? "C" : "",
				flags & vk::QUEUE_TRANSFER_BIT ? "T" : "", properties.queue_count);
		}
		DString taken;
		taken.init(tmem);
		for (uint index = 0; index < create_info.queue_create_info_count; index++)
		{
			taken.appendf(" %dx%d", create_info.queue_create_infos[index].queue_family_index, create_info.queue_create_infos[index].queue_count);
		}
		String own_queue = "none could be added";
		if (dispatch.overlay_queue)
		{
			own_queue = dispatch.overlay_queue_is_games
				? string::tformat("the game's own graphics queue, family %d, shared", dispatch.overlay_queue_family)
				: string::tformat("family %d", dispatch.overlay_queue_family);
		}
		log_line("device: queue families (family:flags x queues)%s; the game asked for (family x queues)%s; the overlay's own queue: %s",
			offered, taken, own_queue);
	};
}

fn void destroy_device_dispatch(DeviceDispatch* dispatch) @local
{
	dispatch.queue_families.free();
	dispatch.queue_family_of_queue.free();
	dispatch.game_queue_families.free();
	free(dispatch);
}

fn void hooked_destroy_device(VkDevice device, void* allocator) @local
{
	if (!device) return;
	DeviceDispatch* dispatch = device_of(device);
	if (!dispatch) return;
	overlay_platform::lock();
	destroy_own_windows_of(dispatch);
	if (painter_device == dispatch)
	{
		dispatch.functions.vkDeviceWaitIdle(device);
		painter.destroy();
		painter_device = null;
	}
	overlay_platform::unlock();
	layer_mutex.lock();
	for (sz index = swapchains.len(); index > 0; index--)
	{
		SwapchainState* state = swapchains[index - 1];
		if (state.device != dispatch) continue;
		destroy_frames(state);
		destroy_swapchain_state(state);
		swapchains.remove_at(index - 1);
	}
	foreach (index, entry : devices)
	{
		if (entry != dispatch) continue;
		devices.remove_at(index);
		break;
	}
	layer_mutex.unlock();
	if (dispatch.overlay_render_pass) dispatch.functions.vkDestroyRenderPass(device, dispatch.overlay_render_pass, null);
	dispatch.functions.vkDestroyDevice(device, allocator);
	dispatch.overlay_queue_lock.destroy();
	destroy_device_dispatch(dispatch);
}

fn void remember_queue(VkDevice device, VkQueue queue, uint queue_family) @local
{
	DeviceDispatch* dispatch = device_of(device);
	if (!dispatch || !queue) return;
	layer_mutex.lock();
	defer layer_mutex.unlock();
	foreach (&entry : dispatch.queue_family_of_queue)
	{
		if (entry.queue != queue) continue;
		entry.family = queue_family;
		return;
	}
	dispatch.queue_family_of_queue.push({ queue, queue_family });
}

fn void hooked_get_device_queue(VkDevice device, uint queue_family, uint queue_index, VkQueue* queue) @local
{
	DeviceDispatch* dispatch = device_of(device);
	if (!dispatch) return;
	dispatch.functions.vkGetDeviceQueue(device, queue_family, queue_index, queue);
	remember_queue(device, *queue, queue_family);
}

fn void hooked_get_device_queue2(VkDevice device, VkDeviceQueueInfo2* queue_info, VkQueue* queue) @local
{
	DeviceDispatch* dispatch = device_of(device);
	if (!dispatch || !dispatch.functions.vkGetDeviceQueue2) return;
	dispatch.functions.vkGetDeviceQueue2(device, queue_info, queue);
	remember_queue(device, *queue, queue_info.queue_family_index);
}

fn VkResult hooked_create_swapchain(VkDevice device, VkSwapchainCreateInfoKHR* create_info, void* allocator, VkSwapchainKHR* swapchain) @local
{
	allocators::auto_create_temp = true;
	DeviceDispatch* dispatch = device_of(device);
	if (!dispatch) return vk::ERROR_INITIALIZATION_FAILED;
	PfnCreateSwapchainKHR create_swapchain = dispatch.functions.vkCreateSwapchainKHR;
	if (!overlay_installed_here) return create_swapchain(device, create_info, allocator, swapchain);
	VkResult result;
	bool shared_with_overlay_queue;
	@pool()
	{
		// the overlay draws into the swapchain's images: they must allow being drawn into (nearly every game asks for it)
		VkSwapchainCreateInfoKHR changed = *create_info;
		changed.image_usage |= vk::IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
		// A game that made queues without graphics may present on one of them: the overlay then draws on its own
		// graphics queue, so the images are shared between the game's families and that one (concurrent sharing: no
		// ownership transfers are needed). A game whose queues all have graphics is left as it is.
		if (dispatch.overlay_queue)
		{
			bool game_has_queue_without_graphics;
			foreach (family : dispatch.game_queue_families)
			{
				if (family < dispatch.queue_families.len() && !queue_family_draws(dispatch, family)) game_has_queue_without_graphics = true;
			}
			if (game_has_queue_without_graphics)
			{
				List{uint} shared_families;
				shared_families.init(tmem);
				if (create_info.image_sharing_mode == vk::SHARING_MODE_CONCURRENT)
				{
					for (uint index = 0; index < create_info.queue_family_index_count; index++) shared_families.push(create_info.queue_family_indices[index]);
				}
				else
				{
					foreach (family : dispatch.game_queue_families) shared_families.push(family);
				}
				if (!shared_families.contains(dispatch.overlay_queue_family)) shared_families.push(dispatch.overlay_queue_family);
				if (shared_families.len() >= 2)
				{
					changed.image_sharing_mode = vk::SHARING_MODE_CONCURRENT;
					changed.queue_family_index_count = (uint)shared_families.len();
					changed.queue_family_indices = shared_families.entries;
					shared_with_overlay_queue = true;
				}
			}
		}
		result = create_swapchain(device, &changed, allocator, swapchain);
		if (result != vk::SUCCESS && shared_with_overlay_queue)
		{
			// a driver that doesn't take the shared images: the game's own sharing again, and the overlay may stay hidden
			shared_with_overlay_queue = false;
			changed.image_sharing_mode = create_info.image_sharing_mode;
			changed.queue_family_index_count = create_info.queue_family_index_count;
			changed.queue_family_indices = create_info.queue_family_indices;
			result = create_swapchain(device, &changed, allocator, swapchain);
		}
	};
	if (result != vk::SUCCESS)
	{
		// why try again unchanged: a driver that can't draw into this surface's images still lets the game run
		result = create_swapchain(device, create_info, allocator, swapchain);
		if (result != vk::SUCCESS) return result;
		log_line("the game's swapchain doesn't allow drawing into it: the overlay stays hidden");
		return result;
	}

	SwapchainState* state = mem::new(SwapchainState);
	state.swapchain = *swapchain;
	state.device = dispatch;
	state.native_window = overlay_platform::window_of_surface(create_info.surface);
	state.format = create_info.image_format;
	state.extent = create_info.image_extent;
	state.min_image_count = create_info.min_image_count;
	state.shared_with_overlay_queue = shared_with_overlay_queue;
	state.frames_queue_family = uint::max;
	state.images.init(mem);
	state.frames.init(mem);
	uint image_count;
	dispatch.functions.vkGetSwapchainImagesKHR(device, *swapchain, &image_count, null);
	for (uint index = 0; index < image_count; index++) state.images.push(0);
	dispatch.functions.vkGetSwapchainImagesKHR(device, *swapchain, &image_count, state.images.entries);
	log_line("swapchain %dx%d, %d images, format %d, window %s, images shared with the overlay's queue: %s", state.extent.width,
		state.extent.height, image_count, state.format, state.native_window ? "known" : "unknown (the overlay won't draw on it)",
		shared_with_overlay_queue ? "yes" : "no");
	layer_mutex.lock();
	swapchains.push(state);
	layer_mutex.unlock();
	return vk::SUCCESS;
}

fn void destroy_swapchain_state(SwapchainState* state) @local
{
	state.images.free();
	state.frames.free();
	free(state);
}

fn void hooked_destroy_swapchain(VkDevice device, VkSwapchainKHR swapchain, void* allocator) @local
{
	DeviceDispatch* dispatch = device_of(device);
	if (!dispatch) return;
	SwapchainState* state;
	layer_mutex.lock();
	foreach (index, entry : swapchains)
	{
		if (entry.swapchain != swapchain) continue;
		state = entry;
		swapchains.remove_at(index);
		break;
	}
	layer_mutex.unlock();
	if (state)
	{
		overlay_platform::lock();
		destroy_frames(state);
		overlay_platform::unlock();
		destroy_swapchain_state(state);
	}
	dispatch.functions.vkDestroySwapchainKHR(device, swapchain, allocator);
}

fn VkResult hooked_queue_present(VkQueue queue, VkPresentInfoKHR* present_info) @local
{
	allocators::auto_create_temp = true;
	DeviceDispatch* dispatch = device_of(queue);
	if (!dispatch) return vk::ERROR_DEVICE_LOST;
	if (!overlay_installed_here) return dispatch.functions.vkQueuePresentKHR(queue, present_info);
	VkPresentInfoKHR changed = *present_info;
	VkSemaphore overlay_finished;
	SwapchainState* state;
	if (present_info.swapchain_count > 0) state = swapchain_state_of(present_info.swapchains[0]);
	if (state && !state.native_window && !logged_present_without_window)
	{
		logged_present_without_window = true;
		log_line("the game presents a swapchain whose window the overlay doesn't know: nothing is drawn");
	}
	// only a swapchain of a window the overlay knows (the game's own, not a helper's)
	if (state && state.native_window)
	{
		overlay_platform::lock();
		bool drew = draw_overlay(state, queue, present_info.image_indices[0], present_info, &overlay_finished);
		overlay_platform::unlock();
		if (drew)
		{
			changed.wait_semaphore_count = 1;
			changed.wait_semaphores = &overlay_finished;
		}
	}
	VkResult result;
	@with_shared_queue_lock(dispatch, queue)
	{
		result = dispatch.functions.vkQueuePresentKHR(queue, &changed);
	};
	return result;
}

// The game's own uses of the queue the overlay shares with it: taken under the queue's lock (only handed to a device
// that shares its queue, see layer_get_device_proc_address).

fn VkResult hooked_queue_submit(VkQueue queue, uint submit_count, VkSubmitInfo* submits, VkFence fence) @local
{
	DeviceDispatch* dispatch = device_of(queue);
	if (!dispatch) return vk::ERROR_DEVICE_LOST;
	VkResult result;
	@with_shared_queue_lock(dispatch, queue) { result = dispatch.functions.vkQueueSubmit(queue, submit_count, submits, fence); };
	return result;
}

fn VkResult hooked_queue_bind_sparse(VkQueue queue, uint bind_count, void* binds, VkFence fence) @local
{
	DeviceDispatch* dispatch = device_of(queue);
	if (!dispatch) return vk::ERROR_DEVICE_LOST;
	VkResult result;
	@with_shared_queue_lock(dispatch, queue) { result = dispatch.functions.vkQueueBindSparse(queue, bind_count, binds, fence); };
	return result;
}

fn VkResult hooked_queue_wait_idle(VkQueue queue) @local
{
	DeviceDispatch* dispatch = device_of(queue);
	if (!dispatch) return vk::ERROR_DEVICE_LOST;
	VkResult result;
	@with_shared_queue_lock(dispatch, queue) { result = dispatch.functions.vkQueueWaitIdle(queue); };
	return result;
}

fn VkResult hooked_queue_submit2(VkQueue queue, uint submit_count, void* submits, VkFence fence) @local
{
	DeviceDispatch* dispatch = device_of(queue);
	if (!dispatch) return vk::ERROR_DEVICE_LOST;
	PfnQueueSubmit2 submit2 = dispatch.functions.vkQueueSubmit2 ?: dispatch.functions.vkQueueSubmit2KHR;
	VkResult result;
	@with_shared_queue_lock(dispatch, queue) { result = submit2(queue, submit_count, submits, fence); };
	return result;
}

fn PfnVoidFunction shared_queue_hook(DeviceDispatch* dispatch, String name) @local
{
	DeviceFunctions* functions = &dispatch.functions;
	switch (name)
	{
		case "vkQueueSubmit": if (functions.vkQueueSubmit) return (PfnVoidFunction)&hooked_queue_submit;
		case "vkQueueBindSparse": if (functions.vkQueueBindSparse) return (PfnVoidFunction)&hooked_queue_bind_sparse;
		case "vkQueueWaitIdle": if (functions.vkQueueWaitIdle) return (PfnVoidFunction)&hooked_queue_wait_idle;
		case "vkQueueSubmit2":
		case "vkQueueSubmit2KHR":
			if (functions.vkQueueSubmit2 || functions.vkQueueSubmit2KHR) return (PfnVoidFunction)&hooked_queue_submit2;
	}
	return null;
}

fn PfnVoidFunction instance_hook(String name) @local
{
	switch (name)
	{
		case "vkGetInstanceProcAddr": return (PfnVoidFunction)&layer_get_instance_proc_address;
		case "vkCreateInstance": return (PfnVoidFunction)&hooked_create_instance;
		case "vkDestroyInstance": return (PfnVoidFunction)&hooked_destroy_instance;
		case "vkCreateDevice": return (PfnVoidFunction)&hooked_create_device;
		case "vkDestroySurfaceKHR": return (PfnVoidFunction)&hooked_destroy_surface;
		default: return null;
	}
}

fn PfnVoidFunction device_hook(String name) @local
{
	switch (name)
	{
		case "vkGetDeviceProcAddr": return (PfnVoidFunction)&layer_get_device_proc_address;
		case "vkDestroyDevice": return (PfnVoidFunction)&hooked_destroy_device;
		case "vkGetDeviceQueue": return (PfnVoidFunction)&hooked_get_device_queue;
		case "vkGetDeviceQueue2": return (PfnVoidFunction)&hooked_get_device_queue2;
		case "vkCreateSwapchainKHR": return (PfnVoidFunction)&hooked_create_swapchain;
		case "vkDestroySwapchainKHR": return (PfnVoidFunction)&hooked_destroy_swapchain;
		case "vkQueuePresentKHR": return (PfnVoidFunction)&hooked_queue_present;
		default: return null;
	}
}

fn PfnVoidFunction layer_get_device_proc_address(VkDevice device, ZString name) @local
{
	String function_name = name.str_view();
	PfnVoidFunction hook = device_hook(function_name);
	if (hook) return hook;
	DeviceDispatch* dispatch = device_of(device);
	if (!dispatch) return null;
	if (dispatch.overlay_queue_is_games)
	{
		hook = shared_queue_hook(dispatch, function_name);
		if (hook) return hook;
	}
	return dispatch.next_get_device_proc_address(device, name);
}

fn PfnVoidFunction layer_get_instance_proc_address(VkInstance instance, ZString name) @local
{
	String function_name = name.str_view();
	PfnVoidFunction hook = instance_hook(function_name) ?: device_hook(function_name);
	if (hook) return hook;
	if (!instance) return null;
	hook = overlay_platform::instance_hook(function_name);
	if (hook) return hook;
	InstanceDispatch* dispatch = instance_of(instance);
	if (!dispatch) return null;
	return dispatch.next_get_instance_proc_address(instance, name);
}

<* The next link's instance function (the platform's surface hooks call on through it), or null. *>
fn PfnVoidFunction next_instance_function(VkInstance instance, ZString function_name)
{
	InstanceDispatch* dispatch = instance_of(instance);
	if (!dispatch) return null;
	return dispatch.next_get_instance_proc_address(instance, function_name);
}

// ------------------------------------------------------------------------------------------- the library's exports

<* The loader asks the layer which interface it speaks (version 2: it hands over its GetProcAddr functions here). *>
fn VkResult vk_negotiate_loader_layer_interface_version(VkNegotiateLayerInterface* interface_info) @export("vkNegotiateLoaderLayerInterfaceVersion")
{
	if (!interface_info || interface_info.s_type != vk::LAYER_NEGOTIATE_INTERFACE_STRUCT) return vk::ERROR_INITIALIZATION_FAILED;
	if (interface_info.loader_layer_interface_version > 2) interface_info.loader_layer_interface_version = 2;
	interface_info.get_instance_proc_address = &layer_get_instance_proc_address;
	interface_info.get_device_proc_address = &layer_get_device_proc_address;
	interface_info.get_physical_device_proc_address = null;
	return vk::SUCCESS;
}

<* Older loaders look these up by name. *>
fn PfnVoidFunction vk_get_instance_proc_addr(VkInstance instance, ZString name) @export("vkGetInstanceProcAddr")
{
	return layer_get_instance_proc_address(instance, name);
}

fn PfnVoidFunction vk_get_device_proc_addr(VkDevice device, ZString name) @export("vkGetDeviceProcAddr")
{
	return layer_get_device_proc_address(device, name);
}
