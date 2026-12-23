<*
 The overlay's windows of their own on Windows ("Windows can leave the game"): a tracker window dragged past the
 game window's edge is shown in a desktop window of its own (an egui viewport, egui_dock's `windows_leave_bounds`).

 Each is a borderless popup owned by the game window (so it stays above the game and minimizes with it) and kept off
 the taskbar. They are made, moved and destroyed on the game's render thread, where the overlay's frames are made,
 and their messages are taken there once per frame (`pump_own_windows`, from `poll_events`), as Dear ImGui's Windows
 backend did for the old overlay. Their input goes into a list per window, with pointer positions in desktop pixels
 (the window may move between a message and the frame that reads it). The layer draws into them
 (vulkan_layer own_window_frames.c3) through a Vulkan surface of their own.

 Positions and sizes here are desktop pixels; the view turns them into egui's points.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & WIN32);

import std::collections::list;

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
	Char16* menu_name;
	Char16* class_name;
	void* small_icon;
}

struct Win32Message
{
	void* window;
	uint message;
	uptr w_param;
	iptr l_param;
	uint time;
	Win32Point point;
	uint private_data;
}

extern fn ushort win32_register_class_ex_w(Win32WindowClass* window_class) @cname("RegisterClassExW") @local;
extern fn void* win32_create_window_ex_w(uint ex_style, Char16* class_name, Char16* title, uint style, CInt x, CInt y,
	CInt width, CInt height, void* owner, void* menu, void* instance, void* parameter) @cname("CreateWindowExW") @local;
extern fn CInt win32_destroy_window(void* window) @cname("DestroyWindow") @local;
extern fn CInt win32_set_window_pos(void* window, void* insert_after, CInt x, CInt y, CInt width, CInt height, uint flags) @cname("SetWindowPos") @local;
extern fn CInt win32_get_window_rect(void* window, Win32Rect* rect) @cname("GetWindowRect") @local;
extern fn CInt win32_client_to_screen(void* window, Win32Point* point) @cname("ClientToScreen") @local;
extern fn CInt win32_peek_message_w(Win32Message* message, void* window, uint first, uint last, uint remove) @cname("PeekMessageW") @local;
extern fn CInt win32_translate_message(Win32Message* message) @cname("TranslateMessage") @local;
extern fn iptr win32_dispatch_message_w(Win32Message* message) @cname("DispatchMessageW") @local;
extern fn iptr win32_def_window_proc_w(void* window, uint message, uptr w_param, iptr l_param) @cname("DefWindowProcW") @local;
extern fn void* win32_load_cursor_w(void* instance, Char16* name) @cname("LoadCursorW") @local;
extern fn CInt win32_show_window(void* window, CInt command) @cname("ShowWindow") @local;

const uint WS_POPUP @local = 0x80000000;
const uint WS_EX_TOOLWINDOW @local = 0x00000080;
const uint CS_DBLCLKS @local = 0x0008;
const CInt SW_SHOWNOACTIVATE @local = 4;
const uint SWP_NOZORDER @local = 0x0004;
const uint SWP_NOACTIVATE @local = 0x0010;
const uint PM_REMOVE @local = 0x0001;
const uint WM_CLOSE @local = 0x0010;
const uptr IDC_ARROW @local = 32512;

<* One window of the overlay's own, for the egui viewport `viewport_id`. *>
struct OwnWindow
{
	ulong viewport_id;
	void* handle;
	<* what the user did in it since the last frame, pointer positions in desktop pixels *>
	List{InputEvent} events;
	<* its close was asked for (Alt+F4) and not yet told to egui *>
	bool close_requested;
}

List{OwnWindow*} own_windows @local;
bool own_window_class_registered @local;
Char16[] own_window_class_name @local;

fn OwnWindow* own_window_of(ulong viewport_id) @local
{
	foreach (window : own_windows) if (window.viewport_id == viewport_id) return window;
	return null;
}

fn OwnWindow* own_window_of_handle(void* handle) @local
{
	foreach (window : own_windows) if (window.handle == handle) return window;
	return null;
}

<* Does a mouse message carry the pointer in the window's client coordinates (the wheel's are the screen's)? *>
fn bool carries_client_position(uint message) @local
{
	return message >= WM_MOUSEMOVE && message <= WM_XBUTTONDBLCLK && message != WM_MOUSEWHEEL;
}

<* A client position of `window` packed in a message's l_param, as the same packing of its desktop position. *>
fn iptr desktop_position_of(void* window, iptr l_param) @local
{
	Win32Point point = { (int)pointer_x_of(l_param), (int)pointer_y_of(l_param) };
	win32_client_to_screen(window, &point);
	return (iptr)(((uint)(ushort)(short)point.y << 16) | (uint)(ushort)(short)point.x);
}

fn iptr own_window_procedure(void* window, uint message, uptr w_param, iptr l_param) @local
{
	OwnWindow* own = own_window_of_handle(window);
	if (!own) return win32_def_window_proc_w(window, message, w_param, l_param);
	if (message == WM_CLOSE)
	{
		// egui decides (the dock window closes); the window itself goes when egui stops showing it
		own.close_requested = true;
		return 0;
	}
	bool is_input = is_mouse_message(message) || is_keyboard_message(message) || message == WM_SETFOCUS || message == WM_KILLFOCUS;
	if (!is_input) return win32_def_window_proc_w(window, message, w_param, l_param);
	if (message == WM_MOUSEMOVE)
	{
		Win32TrackMouseEvent track = { .size = Win32TrackMouseEvent::size, .flags = TME_LEAVE, .window = window };
		win32_track_mouse_event(&track);
	}
	// a press holds the mouse for this window until it is let go: a drag that leaves it keeps moving it
	if (is_button_down_message(message)) win32_set_capture(window);
	if (is_button_up_message(message) && win32_get_capture() == window && !any_mouse_button_down(w_param)) win32_release_capture();
	iptr position = carries_client_position(message) ? desktop_position_of(window, l_param) : l_param;
	lock();
	redirected_events = &own.events;
	take_message(window, message, w_param, position, from_game_window: false);
	redirected_events = null;
	unlock();
	return win32_def_window_proc_w(window, message, w_param, l_param);
}

<* Registers the windows' class once (this library's module, an arrow pointer). False when it can't be. *>
fn bool register_own_window_class() @local
{
	if (own_window_class_registered) return true;
	void* this_library;
	if (!win32_get_module_handle_ex_w(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
		(void*)&register_own_window_class, &this_library)) return false;
	own_window_class_name = "GogglesOfTruthOverlayWindow".to_utf16(mem) ?? {};
	if (own_window_class_name.len == 0) return false;
	Win32WindowClass window_class = {
		.size = Win32WindowClass::size,
		.style = CS_DBLCLKS,
		.procedure = &own_window_procedure,
		.instance = this_library,
		.cursor = win32_load_cursor_w(null, (Char16*)IDC_ARROW),
		.class_name = own_window_class_name.ptr,
	};
	own_window_class_registered = win32_register_class_ex_w(&window_class) != 0;
	return own_window_class_registered;
}

<*
 Makes the window of viewport `viewport_id` the first time, else moves and sizes it when it isn't where it should be.
 `x`, `y`, `width`, `height` are its outer (= client: it has no border) rect in desktop pixels. Render thread only.
 Its native handle, or null when it can't be made.
*>
fn void* place_own_window(ulong viewport_id, int x, int y, int width, int height, String title)
{
	if (width < 1) width = 1;
	if (height < 1) height = 1;
	OwnWindow* own = own_window_of(viewport_id);
	if (own)
	{
		Win32Rect now;
		if (win32_get_window_rect(own.handle, &now)
			&& (now.left != x || now.top != y || now.right - now.left != width || now.bottom - now.top != height))
		{
			win32_set_window_pos(own.handle, null, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
		}
		return own.handle;
	}
	if (!register_own_window_class()) return null;
	// a List never initialized would take the frame's scratch memory: these windows outlive the frame
	if (!own_windows.is_initialized()) own_windows.init(mem);
	void* handle;
	@pool()
	{
		Char16[] wide_title = title.to_temp_utf16() ?? {};
		handle = win32_create_window_ex_w(WS_EX_TOOLWINDOW, own_window_class_name.ptr, wide_title.len ? wide_title.ptr : null, WS_POPUP,
			x, y, width, height, attached_window, null, null, null);
	};
	if (!handle) return null;
	own = mem::new(OwnWindow, { .viewport_id = viewport_id, .handle = handle });
	own.events.init(mem);
	own_windows.push(own);
	win32_show_window(handle, SW_SHOWNOACTIVATE);
	return handle;
}

<* Moves what the user did in viewport `viewport_id`'s window since the last frame into `into` (desktop pixels). *>
fn void take_own_window_events(ulong viewport_id, List{InputEvent}* into)
{
	OwnWindow* own = own_window_of(viewport_id);
	if (!own) return;
	lock();
	defer unlock();
	foreach (event : own.events) into.push(event);
	own.events.clear();
}

<* Was the window of viewport `viewport_id` asked to close since the last look? *>
fn bool take_own_window_close_request(ulong viewport_id)
{
	OwnWindow* own = own_window_of(viewport_id);
	if (!own || !own.close_requested) return false;
	own.close_requested = false;
	return true;
}

<* The client rect of viewport `viewport_id`'s window in desktop pixels; false when it has none. *>
fn bool own_window_client_rect(ulong viewport_id, int* x, int* y, int* width, int* height)
{
	OwnWindow* own = own_window_of(viewport_id);
	if (!own) return false;
	Win32Rect client;
	if (!win32_get_client_rect(own.handle, &client)) return false;
	Win32Point origin;
	if (!win32_client_to_screen(own.handle, &origin)) return false;
	*x = origin.x;
	*y = origin.y;
	*width = client.right - client.left;
	*height = client.bottom - client.top;
	return true;
}

<* Is viewport `viewport_id`'s window the one in front (it gets the keyboard)? *>
fn bool own_window_focused(ulong viewport_id)
{
	OwnWindow* own = own_window_of(viewport_id);
	return own && win32_get_foreground_window() == own.handle;
}

<* Destroys viewport `viewport_id`'s window (its surface must be gone first). Render thread only. *>
fn void destroy_own_window(ulong viewport_id)
{
	foreach (index, own : own_windows)
	{
		if (own.viewport_id != viewport_id) continue;
		own_windows.remove_at(index);
		win32_destroy_window(own.handle);
		own.events.free();
		free(own);
		return;
	}
}

<* Where the game window's client area starts on the desktop, in pixels; false when unknown. *>
fn bool window_client_origin(void* native_window, int* x, int* y)
{
	if (!native_window) return false;
	Win32Point origin;
	if (!win32_client_to_screen(native_window, &origin)) return false;
	*x = origin.x;
	*y = origin.y;
	return true;
}

<* Takes the messages of the overlay's own windows, one window at a time so the game's own stay queued for the game. *>
fn void pump_own_windows() @private
{
	// a window procedure may not change the list (the windows are made and destroyed by the frames only)
	foreach (own : own_windows)
	{
		Win32Message message;
		while (win32_peek_message_w(&message, own.handle, 0, 0, PM_REMOVE))
		{
			win32_translate_message(&message);
			win32_dispatch_message_w(&message);
		}
	}
}
