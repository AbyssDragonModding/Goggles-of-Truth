<*
 The overlay's Windows part (overlay_platform.c3): the game window's input for egui, the show/hide hotkeys, which
 window a Vulkan surface draws into, the overlay's folder and the system fonts.

 Input: the game window's window procedure is replaced by one that turns the mouse and keyboard messages into the
 overlay's InputEvents first, and keeps them from the game while the overlay shows and egui wants them (the pointer is
 over an overlay window, or a text box has the keyboard). Hidden, the game gets everything and egui nothing. Messages
 arrive on the game's window thread, egui frames are made on its render thread: both take overlay_platform::lock.
 The pointer is also read once per frame (GetCursorPos), as ImGui's Windows backend did, for games whose window gets
 no mouse moves while they read the mouse otherwise.

 Hotkey: GetAsyncKeyState, read once per frame on the render thread, so it works however the game reads its keys
 (window messages or raw input), and only while the game window is in front. The hotkey's own key messages are kept
 from the game: Longshot opens its Debug Tools menu on Home, which would open with the overlay otherwise.

 Ported from win32_input.cpp, which fed Dear ImGui's Windows backend (imgui_impl_win32) instead.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & WIN32);

import goggles::overlay::vk;
import goggles::overlay::vulkan_layer;
import egui;
import std::atomic;
import std::io;

alias Win32WindowProcedure = fn iptr(void* window, uint message, uptr w_param, iptr l_param);

struct Win32Rect { int left; int top; int right; int bottom; }
struct Win32Point { int x; int y; }
struct Win32TrackMouseEvent
{
	uint size;
	uint flags;
	void* window;
	uint hover_time;
}

extern fn iptr win32_set_window_long_ptr_w(void* window, CInt index, iptr value) @cname("SetWindowLongPtrW") @private;
extern fn iptr win32_call_window_proc_w(Win32WindowProcedure procedure, void* window, uint message, uptr w_param, iptr l_param) @cname("CallWindowProcW") @private;
extern fn CInt win32_is_window(void* window) @cname("IsWindow") @private;
extern fn CInt win32_is_child(void* parent, void* window) @cname("IsChild") @private;
extern fn void* win32_get_foreground_window() @cname("GetForegroundWindow") @private;
extern fn uint win32_get_window_thread_process_id(void* window, uint* process_id) @cname("GetWindowThreadProcessId") @private;
extern fn uint win32_get_current_process_id() @cname("GetCurrentProcessId") @private;
extern fn short win32_get_async_key_state(CInt virtual_key) @cname("GetAsyncKeyState") @private;
extern fn short win32_get_key_state(CInt virtual_key) @cname("GetKeyState") @private;
extern fn CInt win32_get_client_rect(void* window, Win32Rect* rect) @cname("GetClientRect") @private;
extern fn CInt win32_get_cursor_pos(Win32Point* point) @cname("GetCursorPos") @private;
extern fn CInt win32_screen_to_client(void* window, Win32Point* point) @cname("ScreenToClient") @private;
extern fn void* win32_set_cursor(void* cursor) @cname("SetCursor") @private;
extern fn CInt win32_track_mouse_event(Win32TrackMouseEvent* event) @cname("TrackMouseEvent") @private;
extern fn void* win32_set_capture(void* window) @cname("SetCapture") @private;
extern fn CInt win32_release_capture() @cname("ReleaseCapture") @private;
extern fn void* win32_get_capture() @cname("GetCapture") @private;
extern fn uint win32_get_windows_directory_w(Char16* buffer, uint size) @cname("GetWindowsDirectoryW") @private;
extern fn uint win32_get_file_attributes_w(Char16* path) @cname("GetFileAttributesW") @private;
extern fn CInt win32_get_module_handle_ex_w(uint flags, void* address, void** module_handle) @cname("GetModuleHandleExW") @private;
extern fn uint win32_get_module_file_name_w(void* module_handle, Char16* buffer, uint size) @cname("GetModuleFileNameW") @private;

const CInt GWLP_WNDPROC @private = -4;
const uint INVALID_FILE_ATTRIBUTES @private = uint::max;
const uint GET_MODULE_HANDLE_EX_FLAG_PIN @private = 0x1;
const uint GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT @private = 0x2;
const uint GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS @private = 0x4;
const uint TME_LEAVE @private = 0x2;

const uint WM_SETFOCUS @private = 0x0007;
const uint WM_KILLFOCUS @private = 0x0008;
const uint WM_SETCURSOR @private = 0x0020;
const uint WM_KEYDOWN @private = 0x0100;
const uint WM_KEYUP @private = 0x0101;
const uint WM_CHAR @private = 0x0102;
const uint WM_SYSKEYDOWN @private = 0x0104;
const uint WM_SYSKEYUP @private = 0x0105;
const uint WM_SYSCHAR @private = 0x0106;
const uint WM_KEYLAST @private = 0x0109;
const uint WM_MOUSEMOVE @private = 0x0200;
const uint WM_LBUTTONDOWN @private = 0x0201;
const uint WM_LBUTTONUP @private = 0x0202;
const uint WM_LBUTTONDBLCLK @private = 0x0203;
const uint WM_RBUTTONDOWN @private = 0x0204;
const uint WM_RBUTTONUP @private = 0x0205;
const uint WM_RBUTTONDBLCLK @private = 0x0206;
const uint WM_MBUTTONDOWN @private = 0x0207;
const uint WM_MBUTTONUP @private = 0x0208;
const uint WM_MBUTTONDBLCLK @private = 0x0209;
const uint WM_MOUSEWHEEL @private = 0x020A;
const uint WM_XBUTTONDOWN @private = 0x020B;
const uint WM_XBUTTONUP @private = 0x020C;
const uint WM_XBUTTONDBLCLK @private = 0x020D;
const uint WM_MOUSEHWHEEL @private = 0x020E;
const uint WM_MOUSEHOVER @private = 0x02A1;
const uint WM_MOUSELEAVE @private = 0x02A3;
const ushort HTCLIENT @private = 1;
const float WHEEL_DELTA @local = 120.0f;

const CInt VK_SHIFT @local = 0x10;
const CInt VK_CONTROL @local = 0x11;
const CInt VK_MENU @local = 0x12;

void* attached_window @private;
Win32WindowProcedure game_window_procedure @local;
bool tracking_mouse_leave @local;
<* where the pointer was last told to egui (window pixels), to tell moves the messages didn't *>
int last_pointer_x @local = int::min;
int last_pointer_y @local = int::min;
<* per hotkey slot: down at the last look *>
bool[HotkeySlot::values.len] hotkey_was_down @local;
<* per hotkey slot: its Windows key code (0 until the first frame); its key messages never reach the game. Set on the
   render thread, read on the window thread. *>
Atomic{int}[HotkeySlot::values.len] hotkey_virtual_keys @local;
String cached_library_folder @local;
bool library_folder_known @local;

<* Windows virtual-key codes of HOTKEY_NAMES, in its order *>
const int[*] HOTKEY_VIRTUAL_KEYS @local = { 0x24, 0x23, 0x2E, 0x21, 0x22, 0x13, 0x91, 0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x77,
	0x78, 0x79, 0x7A, 0x7B };

fn bool is_overlay_hotkey(uptr virtual_key) @local
{
	foreach (&hotkey : hotkey_virtual_keys)
	{
		int known = hotkey.load();
		if (known != 0 && (int)virtual_key == known) return true;
	}
	return false;
}

fn bool is_mouse_message(uint message) @private
{
	return (message >= WM_MOUSEMOVE && message <= WM_MOUSEHWHEEL) || message == WM_MOUSEHOVER || message == WM_MOUSELEAVE;
}

fn bool is_button_down_message(uint message) @private
{
	switch (message)
	{
		case WM_LBUTTONDOWN:
		case WM_LBUTTONDBLCLK:
		case WM_RBUTTONDOWN:
		case WM_RBUTTONDBLCLK:
		case WM_MBUTTONDOWN:
		case WM_MBUTTONDBLCLK:
		case WM_XBUTTONDOWN:
		case WM_XBUTTONDBLCLK:
			return true;
		default:
			return false;
	}
}

fn bool is_button_up_message(uint message) @private
{
	return message == WM_LBUTTONUP || message == WM_RBUTTONUP || message == WM_MBUTTONUP || message == WM_XBUTTONUP;
}

<* Is a mouse button still down, by a mouse message's key flags (MK_LBUTTON, MK_RBUTTON, MK_MBUTTON, MK_XBUTTON1/2)? *>
fn bool any_mouse_button_down(uptr w_param) @private => (w_param & (0x1 | 0x2 | 0x10 | 0x20 | 0x40)) != 0;

fn bool is_keyboard_message(uint message) @private
{
	return message >= WM_KEYDOWN && message <= WM_KEYLAST;
}

fn Modifiers current_modifiers() @private
{
	Modifiers modifiers;
	modifiers.shift = win32_get_key_state(VK_SHIFT) < 0;
	modifiers.ctrl = win32_get_key_state(VK_CONTROL) < 0;
	modifiers.alt = win32_get_key_state(VK_MENU) < 0;
	modifiers.command = modifiers.ctrl;
	return modifiers;
}

<* egui's key for a Windows virtual-key code; false for a key egui has no name for. *>
fn bool key_of_virtual_key(uptr virtual_key, Key* key) @private
{
	switch
	{
		case virtual_key >= 0x30 && virtual_key <= 0x39: *key = Key::from_ordinal(Key.NUM0.ordinal + (virtual_key - 0x30)); return true;
		case virtual_key >= 0x60 && virtual_key <= 0x69: *key = Key::from_ordinal(Key.NUM0.ordinal + (virtual_key - 0x60)); return true;
		case virtual_key >= 0x41 && virtual_key <= 0x5A: *key = Key::from_ordinal(Key.A.ordinal + (virtual_key - 0x41)); return true;
		case virtual_key >= 0x70 && virtual_key <= 0x87: *key = Key::from_ordinal(Key.F1.ordinal + (virtual_key - 0x70)); return true;
	}
	switch (virtual_key)
	{
		case 0x08: *key = BACKSPACE;
		case 0x09: *key = TAB;
		case 0x0D: *key = ENTER;
		case 0x1B: *key = ESCAPE;
		case 0x20: *key = SPACE;
		case 0x21: *key = PAGE_UP;
		case 0x22: *key = PAGE_DOWN;
		case 0x23: *key = END;
		case 0x24: *key = HOME;
		case 0x25: *key = ARROW_LEFT;
		case 0x26: *key = ARROW_UP;
		case 0x27: *key = ARROW_RIGHT;
		case 0x28: *key = ARROW_DOWN;
		case 0x2D: *key = INSERT;
		case 0x2E: *key = DELETE;
		case 0x6B: *key = PLUS;
		case 0x6D: *key = MINUS;
		case 0x6E: *key = PERIOD;
		case 0x6F: *key = SLASH;
		case 0xBA: *key = SEMICOLON;
		case 0xBB: *key = EQUALS;
		case 0xBC: *key = COMMA;
		case 0xBD: *key = MINUS;
		case 0xBE: *key = PERIOD;
		case 0xBF: *key = SLASH;
		case 0xC0: *key = BACKTICK;
		case 0xDB: *key = OPEN_BRACKET;
		case 0xDC: *key = BACKSLASH;
		case 0xDD: *key = CLOSE_BRACKET;
		case 0xDE: *key = QUOTE;
		default: return false;
	}
	return true;
}

macro float pointer_x_of(iptr l_param) => (float)(short)(l_param & 0xFFFF);
macro float pointer_y_of(iptr l_param) => (float)(short)((l_param >> 16) & 0xFFFF);

<* A high surrogate of WM_CHAR waiting for its low one *>
ushort pending_high_surrogate @local;

<*
 Turns a window message into the overlay's InputEvents: the game window's (only while the overlay shows), or one of
 the overlay's own windows' (`from_game_window` false: their pointer positions come in already turned into desktop
 pixels, they track their own leaving, and `modifiers_then` has the modifier keys of when the message came: they are
 taken on another thread).
*>
fn void take_message(void* window, uint message, uptr w_param, iptr l_param, bool from_game_window = true,
	Modifiers* modifiers_then = null) @private
{
	Modifiers modifiers = modifiers_then ? *modifiers_then : current_modifiers();
	switch (message)
	{
		case WM_MOUSEMOVE:
			if (from_game_window)
			{
				if (!tracking_mouse_leave)
				{
					Win32TrackMouseEvent track = { .size = Win32TrackMouseEvent::size, .flags = TME_LEAVE, .window = window };
					tracking_mouse_leave = win32_track_mouse_event(&track) != 0;
				}
				last_pointer_x = (int)pointer_x_of(l_param);
				last_pointer_y = (int)pointer_y_of(l_param);
			}
			push_pointer_moved(pointer_x_of(l_param), pointer_y_of(l_param));
		case WM_MOUSELEAVE:
			if (from_game_window)
			{
				tracking_mouse_leave = false;
				last_pointer_x = int::min;
			}
			push_event({ .kind = POINTER_GONE });
		case WM_LBUTTONDOWN:
		case WM_LBUTTONDBLCLK:
			push_pointer_button(pointer_x_of(l_param), pointer_y_of(l_param), PRIMARY, true, modifiers);
		case WM_LBUTTONUP:
			push_pointer_button(pointer_x_of(l_param), pointer_y_of(l_param), PRIMARY, false, modifiers);
		case WM_RBUTTONDOWN:
		case WM_RBUTTONDBLCLK:
			push_pointer_button(pointer_x_of(l_param), pointer_y_of(l_param), SECONDARY, true, modifiers);
		case WM_RBUTTONUP:
			push_pointer_button(pointer_x_of(l_param), pointer_y_of(l_param), SECONDARY, false, modifiers);
		case WM_MBUTTONDOWN:
		case WM_MBUTTONDBLCLK:
			push_pointer_button(pointer_x_of(l_param), pointer_y_of(l_param), MIDDLE, true, modifiers);
		case WM_MBUTTONUP:
			push_pointer_button(pointer_x_of(l_param), pointer_y_of(l_param), MIDDLE, false, modifiers);
		case WM_XBUTTONDOWN:
		case WM_XBUTTONDBLCLK:
		case WM_XBUTTONUP:
			PointerButton button = ((w_param >> 16) & 0xFFFF) == 1 ? EXTRA1 : EXTRA2;
			push_pointer_button(pointer_x_of(l_param), pointer_y_of(l_param), button, message != WM_XBUTTONUP, modifiers);
		case WM_MOUSEWHEEL:
			push_wheel(0, (float)(short)((w_param >> 16) & 0xFFFF) / WHEEL_DELTA, modifiers);
		case WM_MOUSEHWHEEL:
			push_wheel(-(float)(short)((w_param >> 16) & 0xFFFF) / WHEEL_DELTA, 0, modifiers);
		case WM_KEYDOWN:
		case WM_SYSKEYDOWN:
		case WM_KEYUP:
		case WM_SYSKEYUP:
			Key key;
			if (!key_of_virtual_key(w_param, &key)) return;
			bool pressed = message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
			// bit 30: the key was already down (a repeat)
			bool repeat = pressed && (l_param & (1 << 30)) != 0;
			push_key(key, pressed, repeat, modifiers);
		case WM_CHAR:
		case WM_SYSCHAR:
			ushort unit = (ushort)w_param;
			if (unit >= 0xD800 && unit < 0xDC00)
			{
				pending_high_surrogate = unit;
				return;
			}
			if (unit >= 0xDC00 && unit < 0xE000)
			{
				if (pending_high_surrogate) push_text(0x10000 + (((uint)pending_high_surrogate - 0xD800) << 10) + (unit - 0xDC00));
				pending_high_surrogate = 0;
				return;
			}
			push_text(unit);
		case WM_SETFOCUS:
			push_event({ .kind = FOCUS, .focused = true });
		case WM_KILLFOCUS:
			push_event({ .kind = FOCUS, .focused = false });
	}
}

fn iptr overlay_window_procedure(void* window, uint message, uptr w_param, iptr l_param) @local
{
	bool is_key_message = message == WM_KEYDOWN || message == WM_KEYUP || message == WM_SYSKEYDOWN || message == WM_SYSKEYUP;
	if (is_key_message && is_overlay_hotkey(w_param)) return 0;
	bool keep_from_game;
	if (is_overlay_shown())
	{
		lock();
		take_message(window, message, w_param, l_param);
		unlock();
		if (is_mouse_message(message) && wants_pointer()) keep_from_game = true;
		// A press egui takes holds the mouse for the game window until it is let go, so a window dragged past the
		// game window's edge keeps following the pointer (it becomes a window of its own there).
		if (keep_from_game && is_button_down_message(message)) win32_set_capture(window);
		if (is_button_up_message(message) && win32_get_capture() == window && !any_mouse_button_down(w_param)) win32_release_capture();
		if (is_keyboard_message(message) && wants_keyboard()) keep_from_game = true;
		// the overlay draws its own pointer over the game (as ImGui did): no system one over the picture
		if (message == WM_SETCURSOR && (ushort)(l_param & 0xFFFF) == HTCLIENT)
		{
			win32_set_cursor(null);
			return 1;
		}
	}
	if (keep_from_game) return 0;
	return win32_call_window_proc_w(game_window_procedure, window, message, w_param, l_param);
}

fn VkResult hooked_create_win32_surface(VkInstance instance, VkWin32SurfaceCreateInfoKHR* create_info, void* allocator, VkSurfaceKHR* surface) @local
{
	PfnCreateWin32SurfaceKHR next = (PfnCreateWin32SurfaceKHR)vulkan_layer::next_instance_function(instance, "vkCreateWin32SurfaceKHR");
	if (!next) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkResult result = next(instance, create_info, allocator, surface);
	if (result == vk::SUCCESS) remember_surface(*surface, create_info.hwnd);
	return result;
}

<*
 Keeps this library (goggles_overlay.dll) loaded until the game ends. Called before the model starts its thread.
 Why: the game makes a Vulkan instance, destroys it and makes another, and the Vulkan loader unloads the layer in
 between and loads it again (often at the same address). The model's thread, started with the first instance, kept
 running in the new copy, whose thread-local memory knew nothing of it: its scratch memory was gone and the game
 aborted ("Use '@pool_init()'...", 0.9.2 in-game test). Pinned, the library and the thread stay as they were.
*>
fn void keep_library_loaded()
{
	void* this_library;
	(void)win32_get_module_handle_ex_w(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
		(void*)&keep_library_loaded, &this_library);
}

<* The folder holding this library (goggles_overlay.dll), UTF-8, "" when unknown. *>
fn String library_folder()
{
	if (library_folder_known) return cached_library_folder;
	library_folder_known = true;
	void* this_library;
	if (!win32_get_module_handle_ex_w(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
		(void*)&library_folder, &this_library)) return "";
	Char16[32768] path;
	uint length = win32_get_module_file_name_w(this_library, &path, path.len);
	if (length == 0 || length >= path.len) return "";
	// the folder: everything before the last separator
	while (length > 0 && path[length - 1] != '\\' && path[length - 1] != '/') length--;
	if (length > 0) length--;
	cached_library_folder = string::from_utf16(mem, path[:length]) ?? "";
	return cached_library_folder;
}

<* On Windows the layer is only ever loaded from the game's goggles_overlay folder (winmm.dll points the Vulkan loader
   there), so that folder is this library's. *>
fn ZString overlay_folder()
{
	String folder = library_folder();
	// library_folder's text is made once with a zero after it: from_utf16 ends what it makes with one
	return folder.len == 0 ? "" : (ZString)folder.ptr;
}

<* The game window's procedure hands every message over as it arrives; here only the pointer is read, for games
   whose window gets no mouse moves. (The overlay's own windows take their messages on a thread of their own:
   win32_own_windows.c3.) *>
fn void poll_events(void* native_window)
{
	if (!native_window || win32_get_foreground_window() != native_window) return;
	Win32Point point;
	if (!win32_get_cursor_pos(&point) || !win32_screen_to_client(native_window, &point)) return;
	if (point.x == last_pointer_x && point.y == last_pointer_y) return;
	Win32Rect client;
	if (!win32_get_client_rect(native_window, &client)) return;
	if (point.x < 0 || point.y < 0 || point.x >= client.right || point.y >= client.bottom) return;
	last_pointer_x = point.x;
	last_pointer_y = point.y;
	push_pointer_moved((float)point.x, (float)point.y);
}

<* Windows of their own: an overlay window dragged past the game window's edge becomes a window on the desktop
   (win32_own_windows.c3). *>
fn bool supports_own_windows() => true;

<* The overlay draws its own pointer while it shows (the game may hide the system's; WM_SETCURSOR hides it here). *>
fn bool draws_own_pointer() => is_overlay_shown();

fn PfnVoidFunction instance_hook(String function_name)
{
	if (function_name == "vkCreateWin32SurfaceKHR") return (PfnVoidFunction)&hooked_create_win32_surface;
	return null;
}

fn void forget_surface_on_system(VkSurfaceKHR surface) @private
{
}

<* Starts taking the window's mouse and keyboard (once per window). *>
fn void attach_window(void* native_window)
{
	if (!native_window || native_window == attached_window) return;
	lock();
	defer unlock();
	if (attached_window && win32_is_window(attached_window))
	{
		// the game made a new window: give the old one its procedure back
		win32_set_window_long_ptr_w(attached_window, GWLP_WNDPROC, (iptr)game_window_procedure);
	}
	attached_window = native_window;
	tracking_mouse_leave = false;
	game_window_procedure = (Win32WindowProcedure)win32_set_window_long_ptr_w(native_window, GWLP_WNDPROC, (iptr)&overlay_window_procedure);
}

<* The window's client size in pixels (0 x 0 when unknown). *>
fn void window_size(void* native_window, float* width, float* height)
{
	Win32Rect client;
	if (!native_window || !win32_get_client_rect(native_window, &client))
	{
		*width = 0;
		*height = 0;
		return;
	}
	*width = (float)(client.right - client.left);
	*height = (float)(client.bottom - client.top);
}

<* Is the game window, or a window of the game's process, in front? *>
fn bool game_window_in_front(void* native_window) @local
{
	void* foreground = win32_get_foreground_window();
	uint foreground_process;
	if (foreground) win32_get_window_thread_process_id(foreground, &foreground_process);
	return foreground && (foreground == native_window || win32_is_child(foreground, native_window)
		|| win32_is_child(native_window, foreground) || foreground_process == win32_get_current_process_id());
}

<* True once each time hotkey `slot`, the key named `key_name` (OverlaySettings.hotkey_names), goes down while the game
   window is in front. *>
fn bool hotkey_pressed(HotkeySlot slot, String key_name, void* native_window)
{
	int name_index = hotkey_index_of(key_name);
	if (name_index < 0) return false;
	int virtual_key = HOTKEY_VIRTUAL_KEYS[name_index];
	hotkey_virtual_keys[slot.ordinal].store(virtual_key);
	bool down = game_window_in_front(native_window) && win32_get_async_key_state(virtual_key) < 0;
	bool pressed = down && !hotkey_was_down[slot.ordinal];
	hotkey_was_down[slot.ordinal] = down;
	return pressed;
}

<* Hotkey `slot`'s key goes back to the game: its messages pass again, and it no longer counts as pressed. *>
fn void forget_hotkey(HotkeySlot slot)
{
	hotkey_virtual_keys[slot.ordinal].store(0);
	hotkey_was_down[slot.ordinal] = false;
}

// ------------------------------------------------------------------------------------------------ the controller
// XInput (xinput1_4.dll, Windows 8 and later; else xinput9_1_0.dll), loaded the first time it is asked for, so the
// overlay loads even where it is missing. It reads the controller whatever the game reads it with: the game keeps
// getting every button (XInput can't hold them back).

struct XInputGamepad @private
{
	ushort buttons;
	char left_trigger;
	char right_trigger;
	short thumb_left_x;
	short thumb_left_y;
	short thumb_right_x;
	short thumb_right_y;
}

struct XInputState @private
{
	uint packet_number;
	XInputGamepad gamepad;
}

alias XInputGetStateFunction = fn uint(uint user_index, XInputState* state);
extern fn void* win32_load_library_w(WString file_name) @cname("LoadLibraryW") @private;
extern fn void* win32_get_proc_address(void* library_module, ZString name) @cname("GetProcAddress") @private;

bool xinput_looked_for @local;
XInputGetStateFunction xinput_get_state @local;

<* XInput's button bits for overlay_settings::PAD_BUTTON_NAMES, in its order (0 for the triggers, read apart). *>
const ushort[*] XINPUT_BUTTON_BITS @local = {
	0, 0,                  // Left Trigger, Right Trigger
	0x0100, 0x0200,        // Left Bumper, Right Bumper
	0x0001, 0x0002, 0x0004, 0x0008,  // D-pad Up, Down, Left, Right
	0x1000, 0x2000, 0x4000, 0x8000,  // A, B, X, Y
	0x0020, 0x0010,        // Back, Start
	0x0040, 0x0080,        // Left Stick Click, Right Stick Click
};
<* a trigger counts as held past this (of 255): XInput's own threshold is 30, a third avoids a resting finger *>
const char TRIGGER_HELD_THRESHOLD @local = 85;

fn float stick_axis(short value) @local => value < 0 ? (float)value / 32768.0f : (float)value / 32767.0f;

<*
 The controllers, while the game window is in front: every controller the game has open through its SDL3 in its own
 process (win32_sdl_pads.c3; nightly-1753 reads them in its builder process instead, so none there), PlayStation
 controllers read from their HID reports (win32_hid_pads.c3), and the XInput controllers (Xbox-style). A button is down when it is down on any of them; each stick is the one tilted furthest.
*>
fn PadState pad_state(void* native_window)
{
	if (!xinput_looked_for)
	{
		xinput_looked_for = true;
		foreach (library_name : (String[]){ "xinput1_4.dll", "xinput9_1_0.dll" })
		{
			void* library = win32_load_library_w(library_name.to_temp_wstring()!!);
			if (!library) continue;
			xinput_get_state = (XInputGetStateFunction)win32_get_proc_address(library, "XInputGetState");
			if (xinput_get_state) break;
		}
	}
	if (!game_window_in_front(native_window)) return {};
	PadState result;
	add_sdl_pads(&result);
	add_hid_pads(&result);
	if (!xinput_get_state) return result;
	for (uint user_index = 0; user_index < 4; user_index++)
	{
		XInputState state;
		// ERROR_SUCCESS (0): connected
		if (xinput_get_state(user_index, &state) != 0) continue;
		XInputGamepad* pad = &state.gamepad;
		result.connected = true;
		keep_furthest_stick(&result.left_stick_x, &result.left_stick_y, stick_axis(pad.thumb_left_x), -stick_axis(pad.thumb_left_y));
		keep_furthest_stick(&result.right_stick_x, &result.right_stick_y, stick_axis(pad.thumb_right_x), -stick_axis(pad.thumb_right_y));
		if (pad.left_trigger > TRIGGER_HELD_THRESHOLD) result.buttons |= 1 << 0;
		if (pad.right_trigger > TRIGGER_HELD_THRESHOLD) result.buttons |= 1 << 1;
		foreach (index, bit : XINPUT_BUTTON_BITS)
		{
			if (bit != 0 && (pad.buttons & bit) != 0) result.buttons |= 1u << (uint)index;
		}
	}
	return result;
}

fn void set_overlay_visible_on_system(bool visible) @private
{
	if (!visible) last_pointer_x = int::min;
}

fn String fonts_folder_file(String file_name) @local
{
	Char16[260] windows_folder;
	uint length = win32_get_windows_directory_w(&windows_folder, windows_folder.len);
	if (length == 0 || length >= windows_folder.len) return "";
	@pool()
	{
		String folder = string::from_utf16(tmem, windows_folder[:length]) ?? "";
		if (folder.len == 0) return "";
		String path = string::tformat("%s\\Fonts\\%s", folder, file_name);
		Char16[]? wide_path = path.to_temp_utf16();
		if (catch wide_path) return "";
		if (win32_get_file_attributes_w(wide_path.ptr) == INVALID_FILE_ATTRIBUTES) return "";
		return path.copy(mem);
	};
}

<* A UI font of the system and a fallback with symbols (✓, ▸), "" when there is none (made once, kept). *>
fn String ui_font_path() => fonts_folder_file("segoeui.ttf");
fn String symbol_font_path() => fonts_folder_file("seguisym.ttf");
