<*
 The overlay testbed's Windows half (see overlay_testbed.c3): a Win32 window, vulkan-1.dll, and the exe's own path.
*>
module overlay_testbed @if(env::WIN32);
import std::io;
import goggles::overlay::vk;

const String OVERLAY_LIBRARY_NAME = "goggles_overlay.dll";
<* the Archipelago client's libraries the overlay loads from its folder, when a build has them *>
const String[] OVERLAY_SIDE_LIBRARIES = { "APCpp.dll", "goggles_archipelago.dll" };
const String VULKAN_LOADER_NAME = "vulkan-1.dll";
fn ZString surface_extension() => "VK_KHR_win32_surface";

<* Win32 surfaces always say their size (never left to the swapchain). *>
fn VkExtent2D window_pixel_extent() => { 0, 0 };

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

fn PfnGetInstanceProcAddr load_vulkan_loader()
{
	void* loader = win32_load_library_w(@wstring("vulkan-1.dll"));
	if (!loader) return null;
	return (PfnGetInstanceProcAddr)win32_get_proc_address(loader, "vkGetInstanceProcAddr");
}

fn VkResult create_window_surface(Vulkan* vulkan, void* window)
{
	PfnCreateWin32SurfaceKHR create = instance_function(vulkan, PfnCreateWin32SurfaceKHR, "vkCreateWin32SurfaceKHR");
	if (!create) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkWin32SurfaceCreateInfoKHR surface_info = {
		.s_type = vk::STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR,
		.hinstance = win32_get_module_handle_w(null),
		.hwnd = window,
	};
	return create(vulkan.instance, &surface_info, null, &vulkan.surface);
}

fn void sleep_milliseconds(uint milliseconds) => win32_sleep(milliseconds);

<* The layer's manifest, as the game folder has it (src/overlay/goggles_overlay_layer.json). *>
fn void? write_layer_manifest(String target) => copy_file_reporting(LAYER_MANIFEST_SOURCE, target);

extern fn uint win32_get_module_file_name_w(void* module_handle, Char16* buffer, uint size) @cname("GetModuleFileNameW");
extern fn CInt win32_set_current_directory_w(WString path) @cname("SetCurrentDirectoryW");
extern fn uint win32_get_console_process_list(uint* process_ids, uint count) @cname("GetConsoleProcessList");

<* No other program shares the console (no command prompt it was typed into): it was started from Explorer. *>
fn bool console_is_own()
{
	uint[2] process_ids;
	return win32_get_console_process_list(&process_ids, 2) == 1;
}

<* The testbed exe's own path, in temporary memory. *>
fn String? own_program_path()
{
	Char16[1024] buffer;
	uint length = win32_get_module_file_name_w(null, &buffer, buffer.len);
	if (length == 0 || length >= buffer.len) return SETUP_FAILED~;
	return string::tfrom_utf16(buffer[:length]);
}

fn bool go_to_folder(String folder)
{
	WString? wide_folder = folder.to_temp_wstring();
	if (catch wide_folder) return false;
	return win32_set_current_directory_w(wide_folder) != 0;
}
