<*
 The overlay's windows of their own on Windows ("Windows can leave the game"): a tracker window dragged past the
 game window's edge is shown in a desktop window of its own (an egui viewport, egui_dock's `windows_leave_bounds`).

 Each is a borderless popup owned by the game window (so it stays above the game and minimizes with it) and kept off
 the taskbar. They live on a thread of their own, the window thread, which does nothing but make, move and destroy
 them and take their messages as they come:

 - The render thread makes the overlay's frames while holding overlay_platform's lock, and the game's window thread
   takes that lock for every message. A window owned by the game window talks to the game's window thread and waits
   for it (activating one deactivates the game window, the mouse capture moves between them): done on the render
   thread, under the lock, both threads waited for each other and the game hung. Windows of another thread also share
   their input with the game's window thread, so they must take their messages at once, not once per frame.
 - So the render thread only asks: `place_own_window` and `destroy_own_window` leave a request and wake the window
   thread, never waiting for it. A window is there from a later frame on (its handle is null until then).
 - What the user does in a window is kept as its messages (with the modifier keys of that moment and the pointer in
   desktop pixels: the window may move before a frame reads them); the render thread turns them into InputEvents.
 - `own_lock` guards the windows' records. No thread holds it while calling the system or taking another lock, and
   the window thread never takes overlay_platform's lock, so no two threads can wait for each other.
 - The thread holds a reference to this library while it runs and ends (FreeLibraryAndExitThread) once it has no
   windows left; the next window starts a new one.

 The layer draws into the windows (vulkan_layer own_window_frames.c3) through a Vulkan surface of their own, from the
 render thread. Positions and sizes here are desktop pixels; the view turns them into egui's points.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & WIN32);

import goggles::overlay::overlay_library;
import goggles::overlay::vk;
import goggles::overlay::vulkan_layer;
import std::collections::list;
import std::io;
import std::thread;
import egui;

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

alias Win32ThreadStart = fn uint(void* parameter);

extern fn ushort win32_register_class_ex_w(Win32WindowClass* window_class) @cname("RegisterClassExW") @local;
extern fn void* win32_create_window_ex_w(uint ex_style, Char16* class_name, Char16* title, uint style, CInt x, CInt y,
	CInt width, CInt height, void* owner, void* menu, void* instance, void* parameter) @cname("CreateWindowExW") @local;
extern fn CInt win32_destroy_window(void* window) @cname("DestroyWindow") @local;
extern fn CInt win32_set_window_pos(void* window, void* insert_after, CInt x, CInt y, CInt width, CInt height, uint flags) @cname("SetWindowPos") @local;
extern fn CInt win32_client_to_screen(void* window, Win32Point* point) @cname("ClientToScreen") @local;
extern fn CInt win32_peek_message_w(Win32Message* message, void* window, uint first, uint last, uint remove) @cname("PeekMessageW") @local;
extern fn CInt win32_translate_message(Win32Message* message) @cname("TranslateMessage") @local;
extern fn iptr win32_dispatch_message_w(Win32Message* message) @cname("DispatchMessageW") @local;
extern fn iptr win32_def_window_proc_w(void* window, uint message, uptr w_param, iptr l_param) @cname("DefWindowProcW") @local;
extern fn void* win32_load_cursor_w(void* instance, Char16* name) @cname("LoadCursorW") @local;
extern fn CInt win32_show_window(void* window, CInt command) @cname("ShowWindow") @local;
extern fn void* win32_create_event_w(void* attributes, CInt manual_reset, CInt initial_state, Char16* name) @cname("CreateEventW") @local;
extern fn CInt win32_set_event(void* event) @cname("SetEvent") @local;
extern fn uint win32_msg_wait_for_multiple_objects_ex(uint count, void** handles, uint milliseconds, uint wake_mask, uint flags) @cname("MsgWaitForMultipleObjectsEx") @local;
extern fn void* win32_create_thread(void* attributes, usz stack_size, Win32ThreadStart start, void* parameter, uint flags, uint* thread_id) @cname("CreateThread") @local;
extern fn CInt win32_close_handle(void* handle) @cname("CloseHandle") @local;
extern fn CInt win32_free_library(void* library) @cname("FreeLibrary") @local;
extern fn void win32_free_library_and_exit_thread(void* library, uint exit_code) @cname("FreeLibraryAndExitThread") @local;
extern fn uint win32_get_last_error() @cname("GetLastError") @local;
extern fn void* win32_get_thread_dpi_awareness_context() @cname("GetThreadDpiAwarenessContext") @local;
extern fn void* win32_set_thread_dpi_awareness_context(void* context) @cname("SetThreadDpiAwarenessContext") @local;

const uint WS_POPUP @local = 0x80000000;
const uint WS_EX_TOOLWINDOW @local = 0x00000080;
const uint CS_DBLCLKS @local = 0x0008;
const CInt SW_SHOWNOACTIVATE @local = 4;
const uint SWP_NOZORDER @local = 0x0004;
const uint SWP_NOACTIVATE @local = 0x0010;
const uint PM_REMOVE @local = 0x0001;
const uint WM_CLOSE @local = 0x0010;
const uint QS_ALLINPUT @local = 0x04FF;
const uint MWMO_INPUTAVAILABLE @local = 0x0004;
const uint INFINITE @local = 0xFFFFFFFF;

<* The system pointers the windows show (`LoadCursorW` ids). *>
const uptr IDC_ARROW @local = 32512;
const uptr IDC_IBEAM @local = 32513;
const uptr IDC_WAIT @local = 32514;
const uptr IDC_CROSS @local = 32515;
const uptr IDC_SIZENWSE @local = 32642;
const uptr IDC_SIZENESW @local = 32643;
const uptr IDC_SIZEWE @local = 32644;
const uptr IDC_SIZENS @local = 32645;
const uptr IDC_SIZEALL @local = 32646;
const uptr IDC_NO @local = 32648;
const uptr IDC_HAND @local = 32649;
const uptr IDC_APPSTARTING @local = 32650;
const uptr IDC_HELP @local = 32651;

<* A message one of the windows got, kept for the render thread. *>
struct OwnWindowMessage
{
	void* window;
	uint message;
	uptr w_param;
	<* the pointer in desktop pixels where the message has one in the client area's *>
	iptr l_param;
	<* the modifier keys when it came (the render thread's key state is not the window thread's) *>
	Modifiers modifiers;
}

<* One window of the overlay's own, for the egui viewport `viewport_id`. Guarded by `own_lock`. *>
struct OwnWindow
{
	ulong viewport_id;
	<* made by the window thread: null until then (or when it couldn't be made) *>
	void* handle;
	<* where the render thread wants it (outer = client: it has no border), and whether that changed *>
	int x;
	int y;
	int width;
	int height;
	bool moved;
	<* the game window that owns it, and its title (this library's memory), for making it *>
	void* owner;
	Char16[] title;
	<* the render thread is done with it: the window thread destroys it and forgets it *>
	bool destroy_wanted;
	<* the window thread tried to make it (it stays without a handle if that failed) *>
	bool made;
	<* what the user did in it since the last frame *>
	List{OwnWindowMessage} messages;
	<* its close was asked for (Alt+F4) and not yet told to egui *>
	bool close_requested;
	<* the pointer egui wants over it (a LoadCursorW id; 0: none) *>
	uptr cursor;
	<* asked for by this frame (`place_own_window`): one that isn't goes at the frame's end *>
	bool placed_this_frame;
}

Mutex own_lock @local;
<* Wakes the window thread: a request is waiting (auto-reset). *>
void* own_window_wake @local;
List{OwnWindow*} own_windows @local;
<* A window thread runs (or is starting): the next request only wakes it. *>
bool own_window_thread_running @local;
<* The render thread's DPI awareness, which the window thread takes so both see the same desktop pixels. *>
void* render_thread_dpi_awareness @local;
bool own_window_class_registered @local;
Char16[] own_window_class_name @local;

fn void start_own_windows() @init @local
{
	// Like the platform's lock: a system mutex or event can only fail to be made when the system is out of
	// resources, and a library loading has no one to tell. Without the event no window thread is started.
	(void)own_lock.init();
	own_windows.init(mem);
	own_window_wake = win32_create_event_w(null, 0, 0, null);
}

<* The window of `viewport_id` the render thread still uses (not one it gave up). Holding `own_lock`. *>
fn OwnWindow* own_window_of(ulong viewport_id) @local
{
	foreach (window : own_windows) if (window.viewport_id == viewport_id && !window.destroy_wanted) return window;
	return null;
}

<* The window record of a native handle. Holding `own_lock`. *>
fn OwnWindow* own_window_of_handle(void* handle) @local
{
	foreach (window : own_windows) if (window.handle == handle) return window;
	return null;
}

<* A line in the overlay's log (cut short past 511 bytes). Any thread. *>
macro void log_own_window_line(String format, args...) @local
{
	char[512] line;
	char[]? text = io::bprintf(line[:511], format, ...args);
	if (catch text) return;
	line[text.len] = 0;
	overlay_library::goggles_overlay_log((ZString)&line);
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

<* The system pointer for the egui pointer `icon` (a LoadCursorW id; 0 for none). *>
fn uptr system_cursor_of(CursorIcon icon) @local
{
	switch (icon)
	{
		case NONE: return 0;
		case HELP: return IDC_HELP;
		case POINTING_HAND: return IDC_HAND;
		case PROGRESS: return IDC_APPSTARTING;
		case WAIT: return IDC_WAIT;
		case CELL:
		case CROSSHAIR: return IDC_CROSS;
		case TEXT:
		case VERTICAL_TEXT: return IDC_IBEAM;
		case MOVE:
		case GRAB:
		case GRABBING:
		case ALL_SCROLL: return IDC_SIZEALL;
		case NO_DROP:
		case NOT_ALLOWED: return IDC_NO;
		case RESIZE_HORIZONTAL:
		case RESIZE_EAST:
		case RESIZE_WEST:
		case RESIZE_COLUMN: return IDC_SIZEWE;
		case RESIZE_VERTICAL:
		case RESIZE_NORTH:
		case RESIZE_SOUTH:
		case RESIZE_ROW: return IDC_SIZENS;
		case RESIZE_NW_SE:
		case RESIZE_NORTH_WEST:
		case RESIZE_SOUTH_EAST: return IDC_SIZENWSE;
		case RESIZE_NE_SW:
		case RESIZE_NORTH_EAST:
		case RESIZE_SOUTH_WEST: return IDC_SIZENESW;
		default: return IDC_ARROW;
	}
}

<* The windows' procedure, on the window thread. *>
fn iptr own_window_procedure(void* window, uint message, uptr w_param, iptr l_param) @local
{
	if (message == WM_CLOSE)
	{
		// egui decides (the dock window closes); the window itself goes when egui stops showing it
		own_lock.lock();
		OwnWindow* own = own_window_of_handle(window);
		if (own) own.close_requested = true;
		own_lock.unlock();
		return 0;
	}
	if (message == WM_SETCURSOR && (ushort)(l_param & 0xFFFF) == HTCLIENT)
	{
		// the pointer egui asked for (a resize arrow over a window's edge)
		own_lock.lock();
		OwnWindow* own = own_window_of_handle(window);
		uptr cursor = own ? own.cursor : IDC_ARROW;
		own_lock.unlock();
		win32_set_cursor(cursor ? win32_load_cursor_w(null, (Char16*)cursor) : null);
		return 1;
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
	OwnWindowMessage kept = {
		.window = window,
		.message = message,
		.w_param = w_param,
		.l_param = carries_client_position(message) ? desktop_position_of(window, l_param) : l_param,
		.modifiers = current_modifiers(),
	};
	own_lock.lock();
	OwnWindow* own = own_window_of_handle(window);
	if (own)
	{
		// a frame that never comes (the game paused) must not keep every mouse move
		if (own.messages.len() >= 4096) own.messages.clear();
		own.messages.push(kept);
	}
	own_lock.unlock();
	return win32_def_window_proc_w(window, message, w_param, l_param);
}

<* Registers the windows' class once (this library's module; the pointer is set per message). On the window thread.
   False when it can't be. *>
fn bool register_own_window_class(void* this_library) @local
{
	if (own_window_class_registered) return true;
	if (own_window_class_name.len == 0) own_window_class_name = "GogglesOfTruthOverlayWindow".to_utf16(mem) ?? {};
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

<* What the window thread does for one window this round, copied out of its record (carried out without `own_lock`). *>
struct OwnWindowWork @local
{
	OwnWindow* window;
	void* handle;
	bool make;
	bool move;
	bool destroy;
	int x;
	int y;
	int width;
	int height;
	void* owner;
	Char16* title;
}

<*
 Does what the render thread asked for: makes new windows, moves and sizes the ones that should be elsewhere and
 destroys the ones it gave up (and forgets them). On the window thread. True when windows are left.
*>
fn bool carry_out_own_window_requests(void* this_library) @local
{
	List{OwnWindowWork} work;
	work.init(mem);
	defer work.free();
	own_lock.lock();
	foreach (own : own_windows)
	{
		OwnWindowWork item = { .window = own, .handle = own.handle, .x = own.x, .y = own.y, .width = own.width, .height = own.height };
		if (own.destroy_wanted)
		{
			item.destroy = true;
		}
		else if (!own.made)
		{
			item.make = true;
			item.owner = own.owner;
			item.title = own.title.len ? own.title.ptr : null;
		}
		else if (own.moved && own.handle)
		{
			item.move = true;
		}
		else
		{
			continue;
		}
		own.moved = false;
		work.push(item);
	}
	own_lock.unlock();

	// Only this thread removes records, so they stay while it works on them without the lock. The title too: it goes
	// with its record.
	foreach (&item : work)
	{
		if (item.destroy)
		{
			if (item.handle) win32_destroy_window(item.handle);
		}
		else if (item.make)
		{
			void* handle;
			if (register_own_window_class(this_library))
			{
				handle = win32_create_window_ex_w(WS_EX_TOOLWINDOW, own_window_class_name.ptr, item.title, WS_POPUP,
					item.x, item.y, item.width, item.height, item.owner, null, null, null);
			}
			if (handle)
			{
				win32_show_window(handle, SW_SHOWNOACTIVATE);
			}
			else
			{
				log_own_window_line("a window of its own couldn't be made (system error %d)", win32_get_last_error());
			}
			item.handle = handle;
		}
		else if (item.move)
		{
			win32_set_window_pos(item.handle, null, item.x, item.y, item.width, item.height, SWP_NOZORDER | SWP_NOACTIVATE);
		}
	}

	own_lock.lock();
	defer own_lock.unlock();
	foreach (&item : work)
	{
		OwnWindow* own = item.window;
		if (item.destroy)
		{
			foreach (index, listed : own_windows)
			{
				if (listed != own) continue;
				own_windows.remove_at(index);
				break;
			}
			own.messages.free();
			if (own.title.len) free(own.title.ptr);
			free(own);
		}
		else if (item.make)
		{
			own.handle = item.handle;
			own.made = true;
			// asked to be elsewhere while it was being made: the next round moves it
			if (item.handle && (own.x != item.x || own.y != item.y || own.width != item.width || own.height != item.height))
			{
				own.moved = true;
				win32_set_event(own_window_wake);
			}
		}
	}
	return own_windows.len() > 0;
}

<* The window thread: carries out the requests and takes the windows' messages as they come, until no window is
   left. It holds `this_library` (a reference of its own) and lets it go as it ends. *>
fn uint own_window_thread(void* this_library) @local
{
	if (render_thread_dpi_awareness) win32_set_thread_dpi_awareness_context(render_thread_dpi_awareness);
	// why: C3 makes scratch memory (tmem) by itself only on a program's main thread, and this is a thread of our own
	// in the game's process: without it the first scratch use aborted the game ("Use '@pool_init()'...", a window
	// put back outside the game at the start). Made and freed here, as the thread ends below by exiting itself.
	@pool_init(mem, 64 * 1024)
	{
		own_windows_until_none_left(this_library);
	};
	win32_free_library_and_exit_thread(this_library, 0);
	return 0;
}

<* The window thread's work: carries out the requests and passes the windows' messages on until no window is left. *>
fn void own_windows_until_none_left(void* this_library) @local
{
	while (true)
	{
		bool windows_left = carry_out_own_window_requests(this_library);
		Win32Message message;
		while (win32_peek_message_w(&message, null, 0, 0, PM_REMOVE))
		{
			win32_translate_message(&message);
			win32_dispatch_message_w(&message);
		}
		if (!windows_left)
		{
			own_lock.lock();
			// a request that came after the last look keeps the thread going
			bool still_none = own_windows.len() == 0;
			if (still_none) own_window_thread_running = false;
			own_lock.unlock();
			if (still_none) break;
			continue;
		}
		win32_msg_wait_for_multiple_objects_ex(1, &own_window_wake, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
	}
}

<* Wakes the window thread, starting one if none runs. Holding `own_lock`. *>
fn void wake_own_window_thread() @local
{
	if (!own_window_wake) return;
	win32_set_event(own_window_wake);
	if (own_window_thread_running) return;
	// the thread's own reference to this library: it stays loaded until the thread is done with it
	void* this_library;
	if (!win32_get_module_handle_ex_w(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, (void*)&own_window_thread, &this_library))
	{
		log_own_window_line("the windows of their own couldn't get going (system error %d)", win32_get_last_error());
		return;
	}
	render_thread_dpi_awareness = win32_get_thread_dpi_awareness_context();
	uint thread_id;
	void* thread = win32_create_thread(null, 0, &own_window_thread, this_library, 0, &thread_id);
	if (!thread)
	{
		log_own_window_line("the windows of their own couldn't get a thread (system error %d)", win32_get_last_error());
		win32_free_library(this_library);
		return;
	}
	win32_close_handle(thread);
	own_window_thread_running = true;
}

<*
 Asks for the window of viewport `viewport_id` (made the first time, else moved and sized when it isn't where it should
 be). `x`, `y`, `width`, `height` are its outer (= client: it has no border) rect in desktop pixels. Render thread;
 never waits for the window thread. Its native handle, null until the window thread has made it (or when it couldn't).
*>
fn void* place_own_window(ulong viewport_id, int x, int y, int width, int height, String title)
{
	if (width < 1) width = 1;
	if (height < 1) height = 1;
	own_lock.lock();
	defer own_lock.unlock();
	OwnWindow* own = own_window_of(viewport_id);
	if (own)
	{
		own.placed_this_frame = true;
		if (own.x != x || own.y != y || own.width != width || own.height != height)
		{
			own.x = x;
			own.y = y;
			own.width = width;
			own.height = height;
			own.moved = true;
			wake_own_window_thread();
		}
		return own.handle;
	}
	own = mem::new(OwnWindow, { .viewport_id = viewport_id, .x = x, .y = y, .width = width, .height = height,
		.owner = attached_window, .cursor = IDC_ARROW, .placed_this_frame = true });
	own.title = title.to_utf16(mem) ?? {};
	own.messages.init(mem);
	own_windows.push(own);
	wake_own_window_thread();
	return null;
}

<* Turns what the user did in viewport `viewport_id`'s window since the last frame into InputEvents in `into`
   (pointer positions in desktop pixels). Render thread. *>
fn void take_own_window_events(ulong viewport_id, List{InputEvent}* into)
{
	List{OwnWindowMessage} messages;
	messages.init(tmem);
	own_lock.lock();
	OwnWindow* own = own_window_of(viewport_id);
	if (own)
	{
		foreach (message : own.messages) messages.push(message);
		own.messages.clear();
	}
	own_lock.unlock();
	if (messages.len() == 0) return;
	lock();
	defer unlock();
	redirected_events = into;
	defer redirected_events = null;
	foreach (&message : messages)
	{
		take_message(message.window, message.message, message.w_param, message.l_param, from_game_window: false,
			modifiers_then: &message.modifiers);
	}
}

<* Was the window of viewport `viewport_id` asked to close since the last look? *>
fn bool take_own_window_close_request(ulong viewport_id)
{
	own_lock.lock();
	defer own_lock.unlock();
	OwnWindow* own = own_window_of(viewport_id);
	if (!own || !own.close_requested) return false;
	own.close_requested = false;
	return true;
}

<* Windows lets the overlay place its windows and learn where they are: egui_dock moves and resizes them itself. *>
fn bool own_windows_placed_by_system() => false;
<* Only for own_windows_placed_by_system (never on Windows). *>
fn void start_own_window_move(ulong viewport_id) {}
fn void start_own_window_resize(ulong viewport_id, ResizeDirection direction) {}

<* Shows the egui pointer `icon` over viewport `viewport_id`'s window (from the pointer's next move). *>
fn void set_own_window_cursor(ulong viewport_id, CursorIcon icon)
{
	own_lock.lock();
	defer own_lock.unlock();
	OwnWindow* own = own_window_of(viewport_id);
	if (own) own.cursor = system_cursor_of(icon);
}

<* The handle of viewport `viewport_id`'s window, null when it has none (yet). *>
fn void* own_window_handle(ulong viewport_id) @local
{
	own_lock.lock();
	defer own_lock.unlock();
	OwnWindow* own = own_window_of(viewport_id);
	return own ? own.handle : null;
}

<* The client rect of viewport `viewport_id`'s window in desktop pixels; false when it has none. Reading the rect of
   another thread's window sends it no message. *>
fn bool own_window_client_rect(ulong viewport_id, int* x, int* y, int* width, int* height)
{
	void* handle = own_window_handle(viewport_id);
	if (!handle) return false;
	Win32Rect client;
	if (!win32_get_client_rect(handle, &client)) return false;
	Win32Point origin;
	if (!win32_client_to_screen(handle, &origin)) return false;
	*x = origin.x;
	*y = origin.y;
	*width = client.right - client.left;
	*height = client.bottom - client.top;
	return true;
}

<* Is viewport `viewport_id`'s window the one in front (it gets the keyboard)? *>
fn bool own_window_focused(ulong viewport_id)
{
	void* handle = own_window_handle(viewport_id);
	return handle && win32_get_foreground_window() == handle;
}

<* Gives up viewport `viewport_id`'s window (its surface must be gone first): the window thread destroys it. Render
   thread; never waits. *>
fn void destroy_own_window(ulong viewport_id)
{
	own_lock.lock();
	defer own_lock.unlock();
	OwnWindow* own = own_window_of(viewport_id);
	if (!own) return;
	own.destroy_wanted = true;
	wake_own_window_thread();
}

<* Gives up the windows this frame didn't ask for (egui stopped showing them before they could be drawn), at the end
   of the frame (after the layer destroyed the surfaces of the ones it drew). Render thread; never waits. *>
fn void forget_unplaced_own_windows()
{
	own_lock.lock();
	defer own_lock.unlock();
	bool any_given_up;
	foreach (own : own_windows)
	{
		if (own.destroy_wanted) continue;
		if (own.placed_this_frame)
		{
			own.placed_this_frame = false;
			continue;
		}
		own.destroy_wanted = true;
		any_given_up = true;
	}
	if (any_given_up) wake_own_window_thread();
}

<* The Vulkan surface of one of the windows (`window` from place_own_window), made through the next link of the
   layer chain. *>
fn VkResult create_own_window_surface(VkInstance instance, void* window, VkSurfaceKHR* surface)
{
	PfnCreateWin32SurfaceKHR create = (PfnCreateWin32SurfaceKHR)vulkan_layer::next_instance_function(instance, "vkCreateWin32SurfaceKHR");
	if (!create) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkWin32SurfaceCreateInfoKHR surface_info = { .s_type = vk::STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR, .hwnd = window };
	return create(instance, &surface_info, null, surface);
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
