<*
 The overlay testbed (a debugging tool, Windows x64; never part of a release): a plain Vulkan window that stands in for
 the game, with the in-game overlay loaded into it as it is into the game, and a dummy seed switched on. Changes to the
 overlay can be tried in seconds without starting the game.

 Build it, then start build\overlay_testbed\overlay_testbed.exe from anywhere (a double-click in Explorer too):

     c3c build overlay-debug
     c3c build overlay-testbed
     build\overlay_testbed\overlay_testbed.exe

 It works in the project folder it was built in (it finds it from its own place, two folders up), so every path below
 is in that project. When it stops on an error, the console stays open until Enter, so the message can be read.

 `overlay-debug` is the overlay with Debug / Safe checks (bounds checks and fault traces, as `c3c build`); the testbed
 takes it from build/overlay_debug, else the optimized one from build/overlay (`--overlay <folder>` picks another).

 What it sets up in build/overlay_testbed (made again each start where something is missing; delete the folder to start
 over, or use `--fresh` to forget the checklist's progress):
   game/goggles_overlay/        the overlay's files, copied from the overlay's build folder each start, and its
                                overlay_config.toml, which names the two folders below
   emulator/load/<title id>/    the mods folder: an emulator's layout, so the overlay looks for saves only inside
                                build/overlay_testbed/emulator, never in the real game's save folders
     GoT_TESTBED/               the dummy seed (tools/overlay_testbed/dummy_seed, or `--seed <a seed's folder>`):
                                spoiler.json and spoiler.txt; the overlay writes its checklist.toml here
   app/                         stands in for the randomizer's folder: overlay_settings.toml (the overlay shows at
                                start), and the item icons, map pictures and scanned areas, copied once from
                                build/debug or build/release when they have them (Scan Game in the randomizer makes them)

 Then it loads the Vulkan loader with the overlay's layer turned on, the way winmm.dll does in the game folder
 (VK_ADD_LAYER_PATH and VK_INSTANCE_LAYERS for this process only), opens a 1280x720 window and presents a slowly
 changing colour every frame. The overlay draws over it inside vkQueuePresentKHR; its keys are the game's (Home: the
 Checks and Items windows, F9: the bar and Settings). Its log is build/overlay_testbed/game/goggles_overlay/overlay_log.txt.
*>
module overlay_testbed;
import std::io, std::io::file, std::io::path, std::os::env, std::math, std::time, std::collections::list;
import goggles::overlay::vk;

// ------------------------------------------------------------------------------------------------- the folders

const String TESTBED_FOLDER = "build/overlay_testbed";
const String[2] OVERLAY_BUILD_FOLDERS = { "build/overlay_debug", "build/overlay" };
const String[2] RANDOMIZER_FOLDERS = { "build/debug", "build/release" };
const String DUMMY_SEED_FOLDER = "tools/overlay_testbed/dummy_seed";
const String LAYER_MANIFEST_SOURCE = "src/overlay/goggles_overlay_layer.json";
const String LAYER_NAME = "VK_LAYER_GOGGLES_overlay";
<* platform/saves.c3's TITLE_ID: an emulator's mods folder is <user>/load/<title id> *>
const String GAME_TITLE_ID = "0400486024DEC000";
const String SEED_FOLDER_NAME = "GoT_TESTBED";
<* What the overlay reads from the randomizer's folder, when the randomizer has them (from its Scan Game). *>
const String[3] RANDOMIZER_FILES_TO_SHARE = { "cache/item_icons", "cache/map_images", "checklist_locations.tsv" };

struct TestbedOptions
{
	String overlay_build_folder;
	String seed_source_folder;
	bool fresh;
}

excuse BAD_ARGUMENTS;
excuse SETUP_FAILED;

fn TestbedOptions? read_arguments(String[] args)
{
	TestbedOptions options = { .seed_source_folder = DUMMY_SEED_FOLDER };
	for (usz i = 1; i < args.len; i++)
	{
		switch (args[i])
		{
			case "--overlay":
				if (++i >= args.len) return BAD_ARGUMENTS~;
				options.overlay_build_folder = args[i];
			case "--seed":
				if (++i >= args.len) return BAD_ARGUMENTS~;
				options.seed_source_folder = args[i];
			case "--fresh":
				options.fresh = true;
			default:
				return BAD_ARGUMENTS~;
		}
	}
	if (!options.overlay_build_folder.len)
	{
		foreach (folder : OVERLAY_BUILD_FOLDERS)
		{
			if (file::is_file(string::tformat("%s/goggles_overlay.dll", folder)))
			{
				options.overlay_build_folder = folder;
				break;
			}
		}
	}
	return options;
}

fn void? copy_file_reporting(String from, String to)
{
	char[]? bytes = file::load_temp(from);
	if (catch bytes)
	{
		io::eprintfn("Can't read %s.", from);
		return SETUP_FAILED~;
	}
	if (catch file::save(to, bytes))
	{
		io::eprintfn("Can't write %s (is another testbed still running?).", to);
		return SETUP_FAILED~;
	}
}

<* Copies a file or a whole folder; what `to` already has is kept. *>
fn void copy_missing_tree(String from, String to)
{
	if (file::is_file(from))
	{
		if (!file::exists(to)) (void)copy_file_reporting(from, to);
		return;
	}
	PathList? names = path::ls(tmem, path::tnew(from)!!);
	if (catch names) return;
	(void)path::mkdir(to, recursive: true);
	foreach (name : names)
	{
		String entry = (String)name;
		if (entry == "." || entry == "..") continue;
		copy_missing_tree(string::tformat("%s/%s", from, entry), string::tformat("%s/%s", to, entry));
	}
}

fn String absolute(String relative) => (String)path::tnew(relative)!!.absolute(tmem)!!;

<* Lays out build/overlay_testbed (see the top of this file); returns the goggles_overlay folder. *>
fn String? prepare_folders(TestbedOptions* options)
{
	if (!options.overlay_build_folder.len)
	{
		io::eprintn("No overlay is built yet: run `c3c build overlay-debug` (or build_overlay.c3) first.");
		return SETUP_FAILED~;
	}
	if (!file::is_file(LAYER_MANIFEST_SOURCE))
	{
		io::eprintfn("Can't find %s. Run the testbed from the project folder (the one with project.json).", LAYER_MANIFEST_SOURCE);
		return SETUP_FAILED~;
	}
	String overlay_folder = string::tformat("%s/game/goggles_overlay", TESTBED_FOLDER);
	String app_folder = string::tformat("%s/app", TESTBED_FOLDER);
	String mods_folder = string::tformat("%s/emulator/load/%s", TESTBED_FOLDER, GAME_TITLE_ID);
	String seed_folder = string::tformat("%s/%s", mods_folder, SEED_FOLDER_NAME);
	foreach (folder : (String[]){ overlay_folder, app_folder, seed_folder }) (void)path::mkdir(folder, recursive: true);

	// the overlay: every start, so the newest build is the one tried (and the libraries it loads from its folder)
	copy_file_reporting(string::tformat("%s/goggles_overlay.dll", options.overlay_build_folder), string::tformat("%s/goggles_overlay.dll", overlay_folder))!;
	copy_file_reporting(LAYER_MANIFEST_SOURCE, string::tformat("%s/goggles_overlay_layer.json", overlay_folder))!;
	foreach (library : (String[]){ "APCpp.dll", "goggles_archipelago.dll" })
	{
		foreach (folder : (String[]){ options.overlay_build_folder, ...RANDOMIZER_FOLDERS })
		{
			String source = string::tformat("%s/%s", folder, library);
			if (!file::is_file(source)) continue;
			(void)copy_file_reporting(source, string::tformat("%s/%s", overlay_folder, library));
			break;
		}
	}

	// overlay_config.toml, as Install to game writes it (platform/overlayinstall.c3), with absolute folders
	DString config;
	config.tinit();
	config.appendf("# Written by the overlay testbed (tools/overlay_testbed).\napp_folder = '%s'\nmods_folders = [\n    '%s',\n]\n",
		absolute(app_folder), absolute(mods_folder));
	if (catch file::save(string::tformat("%s/overlay_config.toml", overlay_folder), config.str_view())) return SETUP_FAILED~;

	// the dummy seed: replaced only when asked for, so the checklist's progress stays between runs
	if (options.fresh) (void)file::delete(string::tformat("%s/checklist.toml", seed_folder));
	foreach (name : (String[]){ "spoiler.json", "spoiler.txt" })
	{
		String target = string::tformat("%s/%s", seed_folder, name);
		if (options.fresh || options.seed_source_folder != DUMMY_SEED_FOLDER || !file::exists(target))
		{
			copy_file_reporting(string::tformat("%s/%s", options.seed_source_folder, name), target)!;
		}
	}

	// the randomizer's folder: the overlay shows at start; icons, maps and areas when a randomizer build has them
	String settings_path = string::tformat("%s/overlay_settings.toml", app_folder);
	if (!file::exists(settings_path))
	{
		(void)file::save(settings_path, "# Written by the overlay testbed: the overlay shows at start.\n\n[overlay]\nvisible_at_start = true\n");
	}
	foreach (shared : RANDOMIZER_FILES_TO_SHARE)
	{
		foreach (randomizer : RANDOMIZER_FOLDERS)
		{
			String source = string::tformat("%s/%s", randomizer, shared);
			if (!file::exists(source)) continue;
			String target = string::tformat("%s/%s", app_folder, shared);
			(void)path::mkdir(target.path_tdirname()!!, recursive: true);
			copy_missing_tree(source, target);
			break;
		}
	}
	return absolute(overlay_folder);
}

// ------------------------------------------------------------------------------------------------- the window

struct Win32WindowClass
{
	uint size;
	uint style;
	Win32WindowProcedure procedure;
	CInt class_extra;
	CInt window_extra;
	void* instance;
	void* icon;
	void* cursor;
	void* background;
	WString menu_name;
	WString class_name;
	void* small_icon;
}

struct Win32Message
{
	void* window;
	uint message;
	uptr w_param;
	iptr l_param;
	uint time;
	int x;
	int y;
	uint private;
}

struct Win32Rect { int left; int top; int right; int bottom; }

alias Win32WindowProcedure = fn iptr(void* window, uint message, uptr w_param, iptr l_param);

extern fn void* win32_get_module_handle_w(WString name) @cname("GetModuleHandleW");
extern fn ushort win32_register_class_ex_w(Win32WindowClass* window_class) @cname("RegisterClassExW");
extern fn void* win32_create_window_ex_w(uint ex_style, WString class_name, WString title, uint style, int x, int y,
	int width, int height, void* parent, void* menu, void* instance, void* parameter) @cname("CreateWindowExW");
extern fn iptr win32_def_window_proc_w(void* window, uint message, uptr w_param, iptr l_param) @cname("DefWindowProcW");
extern fn CInt win32_peek_message_w(Win32Message* message, void* window, uint min, uint max, uint remove) @cname("PeekMessageW");
extern fn CInt win32_translate_message(Win32Message* message) @cname("TranslateMessage");
extern fn iptr win32_dispatch_message_w(Win32Message* message) @cname("DispatchMessageW");
extern fn void win32_post_quit_message(CInt code) @cname("PostQuitMessage");
extern fn void* win32_load_cursor_w(void* instance, WString name) @cname("LoadCursorW");
extern fn CInt win32_get_client_rect(void* window, Win32Rect* rect) @cname("GetClientRect");
extern fn CInt win32_adjust_window_rect(Win32Rect* rect, uint style, CInt menu) @cname("AdjustWindowRect");
extern fn void* win32_load_library_w(WString name) @cname("LoadLibraryW");
extern fn void* win32_get_proc_address(void* library, ZString name) @cname("GetProcAddress");
extern fn void win32_sleep(uint milliseconds) @cname("Sleep");

const uint WM_DESTROY = 0x0002;
const uint WM_SIZE = 0x0005;
const uint PM_REMOVE = 0x0001;
const uint WM_QUIT = 0x0012;
const uint WS_OVERLAPPEDWINDOW = 0x00CF0000;
const uint WS_VISIBLE = 0x10000000;
const int CW_USEDEFAULT = (int)0x80000000;
const uint CS_HREDRAW_VREDRAW = 0x0003;
const uptr IDC_ARROW = 32512;

bool window_closed;
bool window_resized;

fn iptr testbed_window_procedure(void* window, uint message, uptr w_param, iptr l_param)
{
	switch (message)
	{
		case WM_DESTROY:
			window_closed = true;
			win32_post_quit_message(0);
			return 0;
		case WM_SIZE:
			window_resized = true;
	}
	return win32_def_window_proc_w(window, message, w_param, l_param);
}

fn void* open_window()
{
	void* instance = win32_get_module_handle_w(null);
	Win32WindowClass window_class = {
		.size = Win32WindowClass::size,
		.style = CS_HREDRAW_VREDRAW,
		.procedure = &testbed_window_procedure,
		.instance = instance,
		.cursor = win32_load_cursor_w(null, (WString)IDC_ARROW),
		.class_name = @wstring("GogglesOverlayTestbed"),
	};
	win32_register_class_ex_w(&window_class);
	Win32Rect frame = { 0, 0, 1280, 720 };
	win32_adjust_window_rect(&frame, WS_OVERLAPPEDWINDOW, 0);
	return win32_create_window_ex_w(0, @wstring("GogglesOverlayTestbed"), @wstring("Goggles of Truth overlay testbed (stands in for the game)"),
		WS_OVERLAPPEDWINDOW | WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, frame.right - frame.left, frame.bottom - frame.top,
		null, null, instance, null);
}

<* Handles the window's messages; false once it was closed. *>
fn bool pump_messages()
{
	Win32Message message;
	while (win32_peek_message_w(&message, null, 0, 0, PM_REMOVE))
	{
		if (message.message == WM_QUIT) return false;
		win32_translate_message(&message);
		win32_dispatch_message_w(&message);
	}
	return !window_closed;
}

// ------------------------------------------------------------------------------------------------- Vulkan

// the few things vk.c3 (the layer's own Vulkan types) doesn't have, from vulkan_core.h
struct VkSurfaceCapabilitiesKHR
{
	uint min_image_count;
	uint max_image_count;
	VkExtent2D current_extent;
	VkExtent2D min_image_extent;
	VkExtent2D max_image_extent;
	uint max_image_array_layers;
	VkFlags supported_transforms;
	VkFlags current_transform;
	VkFlags supported_composite_alpha;
	VkFlags supported_usage_flags;
}

struct VkSurfaceFormatKHR
{
	VkFormat format;
	CInt color_space;
}

const VkResult SUBOPTIMAL_KHR = 1000001003;
const VkResult ERROR_OUT_OF_DATE_KHR = -1000001004;
const CInt PRESENT_MODE_FIFO_KHR = 2;
const VkFlags COMPOSITE_ALPHA_OPAQUE_BIT_KHR = 0x1;
const VkFormat FORMAT_B8G8R8A8_UNORM = 44;

alias PfnEnumeratePhysicalDevices = fn VkResult(VkInstance instance, uint* count, VkPhysicalDevice* devices);
alias PfnGetPhysicalDeviceSurfaceSupportKHR = fn VkResult(VkPhysicalDevice device, uint family, VkSurfaceKHR surface, VkBool32* supported);
alias PfnGetPhysicalDeviceSurfaceCapabilitiesKHR = fn VkResult(VkPhysicalDevice device, VkSurfaceKHR surface, VkSurfaceCapabilitiesKHR* capabilities);
alias PfnGetPhysicalDeviceSurfaceFormatsKHR = fn VkResult(VkPhysicalDevice device, VkSurfaceKHR surface, uint* count, VkSurfaceFormatKHR* formats);
alias PfnAcquireNextImageKHR = fn VkResult(VkDevice device, VkSwapchainKHR swapchain, ulong timeout, VkSemaphore semaphore, VkFence fence, uint* index);
alias PfnCmdClearColorImage = fn void(VkCommandBuffer buffer, VkImage image, CInt layout, float[4]* color, uint range_count, VkImageSubresourceRange* ranges);

struct Vulkan
{
	PfnGetInstanceProcAddr get_instance_proc;
	VkInstance instance;
	VkPhysicalDevice physical_device;
	VkSurfaceKHR surface;
	VkDevice device;
	uint queue_family;
	VkQueue queue;
	VkSwapchainKHR swapchain;
	VkFormat format;
	VkExtent2D extent;
	List{VkImage} images;
	List{VkSemaphore} render_finished;
	VkSemaphore image_available;
	VkFence frame_done;
	VkCommandPool command_pool;
	VkCommandBuffer command_buffer;

	PfnDestroyInstance destroy_instance;
	PfnEnumeratePhysicalDevices enumerate_physical_devices;
	PfnGetPhysicalDeviceQueueFamilyProperties get_queue_family_properties;
	PfnGetPhysicalDeviceSurfaceSupportKHR get_surface_support;
	PfnGetPhysicalDeviceSurfaceCapabilitiesKHR get_surface_capabilities;
	PfnGetPhysicalDeviceSurfaceFormatsKHR get_surface_formats;
	PfnCreateWin32SurfaceKHR create_win32_surface;
	PfnDestroySurfaceKHR destroy_surface;
	PfnCreateDevice create_device;
	PfnGetDeviceProcAddr get_device_proc;

	PfnDestroyDevice destroy_device;
	PfnGetDeviceQueue get_device_queue;
	PfnCreateSwapchainKHR create_swapchain;
	PfnDestroySwapchainKHR destroy_swapchain;
	PfnGetSwapchainImagesKHR get_swapchain_images;
	PfnAcquireNextImageKHR acquire_next_image;
	PfnQueuePresentKHR queue_present;
	PfnQueueSubmit queue_submit;
	PfnDeviceWaitIdle device_wait_idle;
	PfnCreateSemaphore create_semaphore;
	PfnDestroySemaphore destroy_semaphore;
	PfnCreateFence create_fence;
	PfnDestroyFence destroy_fence;
	PfnWaitForFences wait_for_fences;
	PfnResetFences reset_fences;
	PfnCreateCommandPool create_command_pool;
	PfnDestroyCommandPool destroy_command_pool;
	PfnAllocateCommandBuffers allocate_command_buffers;
	PfnResetCommandBuffer reset_command_buffer;
	PfnBeginCommandBuffer begin_command_buffer;
	PfnEndCommandBuffer end_command_buffer;
	PfnCmdPipelineBarrier cmd_pipeline_barrier;
	PfnCmdClearColorImage cmd_clear_color_image;
}

excuse VULKAN_FAILED;

macro void? @check(String what, VkResult result)
{
	if (result < 0)
	{
		io::eprintfn("%s failed (VkResult %d).", what, result);
		return VULKAN_FAILED~;
	}
}

macro instance_function(Vulkan* vulkan, $Type, ZString name) => ($Type)vulkan.get_instance_proc(vulkan.instance, name);
macro device_function(Vulkan* vulkan, $Type, ZString name) => ($Type)vulkan.get_device_proc(vulkan.device, name);

fn void? Vulkan.start(&self, void* window)
{
	void* loader = win32_load_library_w(@wstring("vulkan-1.dll"));
	if (!loader)
	{
		io::eprintn("vulkan-1.dll isn't installed (it comes with the graphics driver).");
		return VULKAN_FAILED~;
	}
	self.get_instance_proc = (PfnGetInstanceProcAddr)win32_get_proc_address(loader, "vkGetInstanceProcAddr");
	PfnCreateInstance create_instance = (PfnCreateInstance)self.get_instance_proc(null, "vkCreateInstance");

	VkApplicationInfo application = {
		.s_type = vk::STRUCTURE_TYPE_APPLICATION_INFO,
		.application_name = "Goggles of Truth overlay testbed",
		.api_version = vk::API_VERSION_1_0 | (1 << 12), // 1.1
	};
	ZString[2] extensions = { "VK_KHR_surface", "VK_KHR_win32_surface" };
	VkInstanceCreateInfo instance_info = {
		.s_type = vk::STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
		.application_info = &application,
		.enabled_extension_count = extensions.len,
		.enabled_extension_names = &extensions,
	};
	@check("vkCreateInstance", create_instance(&instance_info, null, &self.instance))!;

	self.destroy_instance = instance_function(self, PfnDestroyInstance, "vkDestroyInstance");
	self.enumerate_physical_devices = instance_function(self, PfnEnumeratePhysicalDevices, "vkEnumeratePhysicalDevices");
	self.get_queue_family_properties = instance_function(self, PfnGetPhysicalDeviceQueueFamilyProperties, "vkGetPhysicalDeviceQueueFamilyProperties");
	self.get_surface_support = instance_function(self, PfnGetPhysicalDeviceSurfaceSupportKHR, "vkGetPhysicalDeviceSurfaceSupportKHR");
	self.get_surface_capabilities = instance_function(self, PfnGetPhysicalDeviceSurfaceCapabilitiesKHR, "vkGetPhysicalDeviceSurfaceCapabilitiesKHR");
	self.get_surface_formats = instance_function(self, PfnGetPhysicalDeviceSurfaceFormatsKHR, "vkGetPhysicalDeviceSurfaceFormatsKHR");
	self.create_win32_surface = instance_function(self, PfnCreateWin32SurfaceKHR, "vkCreateWin32SurfaceKHR");
	self.destroy_surface = instance_function(self, PfnDestroySurfaceKHR, "vkDestroySurfaceKHR");
	self.create_device = instance_function(self, PfnCreateDevice, "vkCreateDevice");
	self.get_device_proc = instance_function(self, PfnGetDeviceProcAddr, "vkGetDeviceProcAddr");

	VkWin32SurfaceCreateInfoKHR surface_info = {
		.s_type = vk::STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR,
		.hinstance = win32_get_module_handle_w(null),
		.hwnd = window,
	};
	@check("vkCreateWin32SurfaceKHR", self.create_win32_surface(self.instance, &surface_info, null, &self.surface))!;

	// the first device with a queue that draws and presents to the window
	VkPhysicalDevice[16] physical_devices;
	uint device_count = physical_devices.len;
	@check("vkEnumeratePhysicalDevices", self.enumerate_physical_devices(self.instance, &device_count, &physical_devices))!;
	bool found = false;
	for (uint d = 0; d < device_count && !found; d++)
	{
		VkQueueFamilyProperties[32] families;
		uint family_count = families.len;
		self.get_queue_family_properties(physical_devices[d], &family_count, &families);
		for (uint f = 0; f < family_count; f++)
		{
			VkBool32 presents;
			self.get_surface_support(physical_devices[d], f, self.surface, &presents);
			if (!(families[f].queue_flags & vk::QUEUE_GRAPHICS_BIT) || !presents) continue;
			self.physical_device = physical_devices[d];
			self.queue_family = f;
			found = true;
			break;
		}
	}
	if (!found)
	{
		io::eprintn("No graphics card here can draw into the window with Vulkan.");
		return VULKAN_FAILED~;
	}

	float priority = 1.0f;
	VkDeviceQueueCreateInfo queue_info = {
		.s_type = vk::STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
		.queue_family_index = self.queue_family,
		.queue_count = 1,
		.queue_priorities = &priority,
	};
	ZString[1] device_extensions = { "VK_KHR_swapchain" };
	VkDeviceCreateInfo device_info = {
		.s_type = vk::STRUCTURE_TYPE_DEVICE_CREATE_INFO,
		.queue_create_info_count = 1,
		.queue_create_infos = &queue_info,
		.enabled_extension_count = device_extensions.len,
		.enabled_extension_names = &device_extensions,
	};
	@check("vkCreateDevice", self.create_device(self.physical_device, &device_info, null, &self.device))!;

	self.destroy_device = device_function(self, PfnDestroyDevice, "vkDestroyDevice");
	self.get_device_queue = device_function(self, PfnGetDeviceQueue, "vkGetDeviceQueue");
	self.create_swapchain = device_function(self, PfnCreateSwapchainKHR, "vkCreateSwapchainKHR");
	self.destroy_swapchain = device_function(self, PfnDestroySwapchainKHR, "vkDestroySwapchainKHR");
	self.get_swapchain_images = device_function(self, PfnGetSwapchainImagesKHR, "vkGetSwapchainImagesKHR");
	self.acquire_next_image = device_function(self, PfnAcquireNextImageKHR, "vkAcquireNextImageKHR");
	self.queue_present = device_function(self, PfnQueuePresentKHR, "vkQueuePresentKHR");
	self.queue_submit = device_function(self, PfnQueueSubmit, "vkQueueSubmit");
	self.device_wait_idle = device_function(self, PfnDeviceWaitIdle, "vkDeviceWaitIdle");
	self.create_semaphore = device_function(self, PfnCreateSemaphore, "vkCreateSemaphore");
	self.destroy_semaphore = device_function(self, PfnDestroySemaphore, "vkDestroySemaphore");
	self.create_fence = device_function(self, PfnCreateFence, "vkCreateFence");
	self.destroy_fence = device_function(self, PfnDestroyFence, "vkDestroyFence");
	self.wait_for_fences = device_function(self, PfnWaitForFences, "vkWaitForFences");
	self.reset_fences = device_function(self, PfnResetFences, "vkResetFences");
	self.create_command_pool = device_function(self, PfnCreateCommandPool, "vkCreateCommandPool");
	self.destroy_command_pool = device_function(self, PfnDestroyCommandPool, "vkDestroyCommandPool");
	self.allocate_command_buffers = device_function(self, PfnAllocateCommandBuffers, "vkAllocateCommandBuffers");
	self.reset_command_buffer = device_function(self, PfnResetCommandBuffer, "vkResetCommandBuffer");
	self.begin_command_buffer = device_function(self, PfnBeginCommandBuffer, "vkBeginCommandBuffer");
	self.end_command_buffer = device_function(self, PfnEndCommandBuffer, "vkEndCommandBuffer");
	self.cmd_pipeline_barrier = device_function(self, PfnCmdPipelineBarrier, "vkCmdPipelineBarrier");
	self.cmd_clear_color_image = device_function(self, PfnCmdClearColorImage, "vkCmdClearColorImage");
	self.get_device_queue(self.device, self.queue_family, 0, &self.queue);

	VkFlagsCreateInfo semaphore_info = { .s_type = vk::STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
	@check("vkCreateSemaphore", self.create_semaphore(self.device, &semaphore_info, null, &self.image_available))!;
	VkFlagsCreateInfo fence_info = { .s_type = vk::STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = vk::FENCE_CREATE_SIGNALED_BIT };
	@check("vkCreateFence", self.create_fence(self.device, &fence_info, null, &self.frame_done))!;
	VkCommandPoolCreateInfo pool_info = {
		.s_type = vk::STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
		.flags = vk::COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
		.queue_family_index = self.queue_family,
	};
	@check("vkCreateCommandPool", self.create_command_pool(self.device, &pool_info, null, &self.command_pool))!;
	VkCommandBufferAllocateInfo buffer_info = {
		.s_type = vk::STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
		.command_pool = self.command_pool,
		.level = vk::COMMAND_BUFFER_LEVEL_PRIMARY,
		.command_buffer_count = 1,
	};
	@check("vkAllocateCommandBuffers", self.allocate_command_buffers(self.device, &buffer_info, &self.command_buffer))!;
	self.images.init(mem);
	self.render_finished.init(mem);
	self.make_swapchain()!;
}

<* (Re)makes the swapchain at the window's size; a minimized window (size 0) gets none until it has a size. *>
fn void? Vulkan.make_swapchain(&self)
{
	self.device_wait_idle(self.device);
	VkSurfaceCapabilitiesKHR capabilities;
	@check("vkGetPhysicalDeviceSurfaceCapabilitiesKHR", self.get_surface_capabilities(self.physical_device, self.surface, &capabilities))!;
	VkSwapchainKHR old_swapchain = self.swapchain;
	foreach (semaphore : self.render_finished) self.destroy_semaphore(self.device, semaphore, null);
	self.render_finished.clear();
	self.images.clear();
	self.swapchain = 0;
	self.extent = capabilities.current_extent;
	if (self.extent.width == 0 || self.extent.height == 0)
	{
		if (old_swapchain) self.destroy_swapchain(self.device, old_swapchain, null);
		return;
	}

	VkSurfaceFormatKHR[64] formats;
	uint format_count = formats.len;
	self.get_surface_formats(self.physical_device, self.surface, &format_count, &formats);
	// the games' swapchains are sRGB; the overlay handles both
	self.format = formats[0].format;
	CInt color_space = formats[0].color_space;
	foreach (candidate : formats[:format_count])
	{
		if (candidate.format != vk::FORMAT_B8G8R8A8_SRGB) continue;
		self.format = candidate.format;
		color_space = candidate.color_space;
	}
	uint image_count = capabilities.min_image_count + 1;
	if (capabilities.max_image_count > 0 && image_count > capabilities.max_image_count) image_count = capabilities.max_image_count;
	VkSwapchainCreateInfoKHR swapchain_info = {
		.s_type = vk::STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
		.surface = self.surface,
		.min_image_count = image_count,
		.image_format = self.format,
		.image_color_space = color_space,
		.image_extent = self.extent,
		.image_array_layers = 1,
		.image_usage = vk::IMAGE_USAGE_TRANSFER_DST_BIT | vk::IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
		.image_sharing_mode = vk::SHARING_MODE_EXCLUSIVE,
		.pre_transform = capabilities.current_transform,
		.composite_alpha = COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
		.present_mode = PRESENT_MODE_FIFO_KHR,
		.clipped = 1,
		.old_swapchain = old_swapchain,
	};
	@check("vkCreateSwapchainKHR", self.create_swapchain(self.device, &swapchain_info, null, &self.swapchain))!;
	if (old_swapchain) self.destroy_swapchain(self.device, old_swapchain, null);

	uint count;
	self.get_swapchain_images(self.device, self.swapchain, &count, null);
	VkImage[16] images;
	if (count > images.len) count = images.len;
	self.get_swapchain_images(self.device, self.swapchain, &count, &images);
	VkFlagsCreateInfo semaphore_info = { .s_type = vk::STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
	foreach (image : images[:count])
	{
		self.images.push(image);
		VkSemaphore semaphore;
		@check("vkCreateSemaphore", self.create_semaphore(self.device, &semaphore_info, null, &semaphore))!;
		self.render_finished.push(semaphore);
	}
}

fn VkImageMemoryBarrier layout_change(VkImage image, CInt from, CInt to, VkFlags source_access, VkFlags target_access)
{
	return {
		.s_type = vk::STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
		.src_access_mask = source_access,
		.dst_access_mask = target_access,
		.old_layout = from,
		.new_layout = to,
		.src_queue_family_index = vk::QUEUE_FAMILY_IGNORED,
		.dst_queue_family_index = vk::QUEUE_FAMILY_IGNORED,
		.image = image,
		.subresource_range = { .aspect_mask = vk::IMAGE_ASPECT_COLOR_BIT, .level_count = 1, .layer_count = 1 },
	};
}

<* One frame: the whole image in `color`, then presented (where the overlay draws). *>
fn void? Vulkan.draw_frame(&self, float[4] color)
{
	if (window_resized)
	{
		window_resized = false;
		self.make_swapchain()!;
	}
	if (!self.swapchain)
	{
		win32_sleep(16);
		self.make_swapchain()!;
		return;
	}
	@check("vkWaitForFences", self.wait_for_fences(self.device, 1, &self.frame_done, 1, ulong::max))!;
	uint image_index;
	VkResult acquired = self.acquire_next_image(self.device, self.swapchain, ulong::max, self.image_available, 0, &image_index);
	if (acquired == ERROR_OUT_OF_DATE_KHR)
	{
		self.make_swapchain()!;
		return;
	}
	@check("vkAcquireNextImageKHR", acquired)!;
	self.reset_fences(self.device, 1, &self.frame_done);

	VkImage image = self.images[image_index];
	VkCommandBuffer buffer = self.command_buffer;
	self.reset_command_buffer(buffer, 0);
	VkCommandBufferBeginInfo begin_info = { .s_type = vk::STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vk::COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };
	self.begin_command_buffer(buffer, &begin_info);
	VkImageMemoryBarrier to_clear = layout_change(image, vk::IMAGE_LAYOUT_UNDEFINED, vk::IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 0, vk::ACCESS_TRANSFER_WRITE_BIT);
	self.cmd_pipeline_barrier(buffer, vk::PIPELINE_STAGE_TRANSFER_BIT, vk::PIPELINE_STAGE_TRANSFER_BIT, 0, 0, null, 0, null, 1, &to_clear);
	VkImageSubresourceRange whole = { .aspect_mask = vk::IMAGE_ASPECT_COLOR_BIT, .level_count = 1, .layer_count = 1 };
	self.cmd_clear_color_image(buffer, image, vk::IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &color, 1, &whole);
	VkImageMemoryBarrier to_present = layout_change(image, vk::IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, vk::IMAGE_LAYOUT_PRESENT_SRC_KHR, vk::ACCESS_TRANSFER_WRITE_BIT, 0);
	self.cmd_pipeline_barrier(buffer, vk::PIPELINE_STAGE_TRANSFER_BIT, vk::PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0, 0, null, 0, null, 1, &to_present);
	self.end_command_buffer(buffer);

	VkFlags wait_stage = vk::PIPELINE_STAGE_TRANSFER_BIT;
	VkSemaphore finished = self.render_finished[image_index];
	VkSubmitInfo submit = {
		.s_type = vk::STRUCTURE_TYPE_SUBMIT_INFO,
		.wait_semaphore_count = 1,
		.wait_semaphores = &self.image_available,
		.wait_dst_stage_mask = &wait_stage,
		.command_buffer_count = 1,
		.command_buffers = &buffer,
		.signal_semaphore_count = 1,
		.signal_semaphores = &finished,
	};
	@check("vkQueueSubmit", self.queue_submit(self.queue, 1, &submit, self.frame_done))!;
	VkPresentInfoKHR present = {
		.s_type = vk::STRUCTURE_TYPE_PRESENT_INFO_KHR,
		.wait_semaphore_count = 1,
		.wait_semaphores = &finished,
		.swapchain_count = 1,
		.swapchains = &self.swapchain,
		.image_indices = &image_index,
	};
	VkResult presented = self.queue_present(self.queue, &present);
	if (presented == ERROR_OUT_OF_DATE_KHR || presented == SUBOPTIMAL_KHR)
	{
		window_resized = true;
		return;
	}
	@check("vkQueuePresentKHR", presented)!;
}

fn void Vulkan.stop(&self)
{
	if (!self.device) return;
	self.device_wait_idle(self.device);
	foreach (semaphore : self.render_finished) self.destroy_semaphore(self.device, semaphore, null);
	self.destroy_semaphore(self.device, self.image_available, null);
	self.destroy_fence(self.device, self.frame_done, null);
	self.destroy_command_pool(self.device, self.command_pool, null);
	if (self.swapchain) self.destroy_swapchain(self.device, self.swapchain, null);
	self.destroy_device(self.device, null);
	self.destroy_surface(self.instance, self.surface, null);
	self.destroy_instance(self.instance, null);
	self.images.free();
	self.render_finished.free();
}

// ------------------------------------------------------------------------------------------------- main

<* A dim colour that drifts slowly, so a frame that stops coming is easy to see. *>
fn float[4] game_colour(double seconds)
{
	float drift = (float)(0.5 + 0.5 * math::sin(seconds * 0.4));
	return { 0.04f + 0.10f * drift, 0.10f + 0.06f * (1.0f - drift), 0.18f, 1.0f };
}

fn int main(String[] args)
{
	int exit_code = run_testbed(args);
	// started by a double-click, the console is the testbed's own and would close with it: keep the error readable
	if (exit_code != 0 && console_is_own())
	{
		io::printn("\nPress Enter to close.");
		(void)io::treadline();
	}
	return exit_code;
}

extern fn uint win32_get_module_file_name_w(void* module_handle, Char16* buffer, uint size) @cname("GetModuleFileNameW");
extern fn CInt win32_set_current_directory_w(WString path) @cname("SetCurrentDirectoryW");
extern fn uint win32_get_console_process_list(uint* process_ids, uint count) @cname("GetConsoleProcessList");

<* No other program shares the console (no command prompt it was typed into): it was started from Explorer. *>
fn bool console_is_own()
{
	uint[2] process_ids;
	return win32_get_console_process_list(&process_ids, 2) == 1;
}

<* Is `folder` the project folder (project.json and the overlay's sources)? *>
fn bool is_project_folder(String folder) => @pool()
{
	return file::is_file(string::tformat("%s/project.json", folder)) && file::is_file(string::tformat("%s/%s", folder, LAYER_MANIFEST_SOURCE));
}

<*
 Makes the project folder the current folder: the one the testbed was started in when it is the project folder, else
 the first one above the testbed's own exe (build/overlay_testbed is two folders down). False when there is none.
*>
fn bool go_to_project_folder() => @pool()
{
	if (is_project_folder(".")) return true;
	Char16[1024] buffer;
	uint length = win32_get_module_file_name_w(null, &buffer, buffer.len);
	if (length == 0 || length >= buffer.len) return false;
	String? exe_path = string::tfrom_utf16(buffer[:length]);
	if (catch exe_path) return false;
	String folder = exe_path.replace(tmem, "\\", "/");
	while (true)
	{
		sz? slash = folder.rindex_of_char('/');
		if (catch slash) return false;
		folder = folder[:slash];
		if (folder.len == 0) return false;
		if (is_project_folder(folder))
		{
			WString? wide_folder = folder.to_temp_wstring();
			if (catch wide_folder) return false;
			return win32_set_current_directory_w(wide_folder) != 0;
		}
	}
}

fn int run_testbed(String[] args)
{
	if (!go_to_project_folder())
	{
		io::eprintfn("Can't find the project folder (with project.json and %s): keep the testbed in build/overlay_testbed of the project it was built in.", LAYER_MANIFEST_SOURCE);
		return 1;
	}
	TestbedOptions? options = read_arguments(args);
	if (catch options)
	{
		io::eprintn("usage: overlay_testbed [--overlay <folder with goggles_overlay.dll>] [--seed <a seed's folder>] [--fresh]");
		return 2;
	}
	String? overlay_folder = prepare_folders(&options);
	if (catch overlay_folder) return 1;
	io::printfn("The overlay comes from %s; its log is %s/overlay_log.txt.", options.overlay_build_folder, overlay_folder);
	io::printn("Home shows the Checks and Items windows, F9 the bar and Settings. Close the window to stop.");

	// as winmm.dll does in the game folder (overlay/platform/windows/winmm_proxy.c3), for this process only
	if (!env::set_var("VK_ADD_LAYER_PATH", overlay_folder) || !env::set_var("VK_INSTANCE_LAYERS", LAYER_NAME))
	{
		io::eprintn("Can't set the Vulkan loader's variables.");
		return 1;
	}
	void* window = open_window();
	if (!window)
	{
		io::eprintn("Can't open the window.");
		return 1;
	}
	Vulkan vulkan;
	if (catch vulkan.start(window)) return 1;
	defer vulkan.stop();
	Clock started = clock::now();
	while (pump_messages())
	{
		if (catch vulkan.draw_frame(game_colour(started.to_now().to_sec()))) return 1;
	}
	return 0;
}
