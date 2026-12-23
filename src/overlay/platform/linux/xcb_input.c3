<*
 The overlay's X11 input (linux_input.c3 picks it for an X window), including a game running through XWayland.

 Why XCB and not Xlib: Xlib reports a failed request (such as grabbing a key another program already grabbed) to one
 error handler for the whole program, and its default handler closes the program; replacing it would take it away
 from the game. XCB returns each request's error to the code that made it. libxcb.so.1 is opened at run time (dlopen),
 so the overlay loads on systems without X11 (it then just stays hidden).

 Input, on the overlay's own connection to the X server (never the game's):
   - the two keys: passive key grabs on the game window, so a press comes to the overlay and not to the game (it only
     fires while the game window has the keyboard focus);
   - the mouse: the pointer's position and buttons are read each frame (QueryPointer); while egui wants the pointer (it
     is over an overlay window) the overlay grabs the pointer, so clicks and the wheel come to it and not to the game;
   - typing: while egui wants the keyboard (a text box is being typed in), the overlay grabs the keyboard and turns key
     presses into egui keys and characters (the keyboard map read once from the server).
 Everything runs on the game's render thread, inside vkQueuePresentKHR: the connection isn't shared.

 Ported from xcb_input.cpp.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & LINUX);

import egui;
import libc;

// ---------------------------------------------------------------------------------------------- XCB, by hand
// The few XCB types and functions used, as libxcb declares them (xcb/xproto.h, xcb/xcb.h); their layout is part of
// the X11 protocol and doesn't change.

struct XcbCookie
{
	uint sequence;
}

struct XcbGenericError
{
	char response_type;
	char error_code;
	ushort sequence;
	uint resource_id;
	ushort minor_code;
	char major_code;
	char pad0;
	uint[5] pad;
	uint full_sequence;
}

struct XcbGenericEvent
{
	char response_type;
	char pad0;
	ushort sequence;
	uint[7] pad;
	uint full_sequence;
}

<* KeyPress, KeyRelease, ButtonPress and ButtonRelease share this layout (`detail` is the key code or button) *>
struct XcbInputEvent
{
	char response_type;
	char detail;
	ushort sequence;
	uint time;
	uint root;
	uint event;
	uint child;
	short root_x;
	short root_y;
	short event_x;
	short event_y;
	ushort state;
	char same_screen;
	char pad0;
}

struct XcbQueryPointerReply
{
	char response_type;
	char same_screen;
	ushort sequence;
	uint length;
	uint root;
	uint child;
	short root_x;
	short root_y;
	short win_x;
	short win_y;
	ushort mask;
	char[2] pad0;
}

struct XcbGetGeometryReply
{
	char response_type;
	char depth;
	ushort sequence;
	uint length;
	uint root;
	short x;
	short y;
	ushort width;
	ushort height;
	ushort border_width;
	char[2] pad0;
}

struct XcbGrabReply
{
	char response_type;
	char status;
	ushort sequence;
	uint length;
}

<* followed by `length` keysyms (uint) *>
struct XcbGetKeyboardMappingReply
{
	char response_type;
	char keysyms_per_keycode;
	ushort sequence;
	uint length;
	char[24] pad0;
}

struct XcbSetup
{
	char status;
	char pad0;
	ushort protocol_major_version;
	ushort protocol_minor_version;
	ushort length;
	uint release_number;
	uint resource_id_base;
	uint resource_id_mask;
	uint motion_buffer_size;
	ushort vendor_len;
	ushort maximum_request_length;
	char roots_len;
	char pixmap_formats_len;
	char image_byte_order;
	char bitmap_format_bit_order;
	char bitmap_format_scanline_unit;
	char bitmap_format_scanline_pad;
	char min_keycode;
	char max_keycode;
	char[4] pad1;
}

const char XCB_KEY_PRESS @private = 2;
const char XCB_KEY_RELEASE @private = 3;
const char XCB_BUTTON_PRESS @private = 4;
const ushort XCB_EVENT_MASK_BUTTON_PRESS @local = 4;
const ushort XCB_EVENT_MASK_BUTTON_RELEASE @local = 8;
const ushort XCB_EVENT_MASK_POINTER_MOTION @local = 64;
const char XCB_GRAB_MODE_ASYNC @local = 1;
const ushort XCB_MOD_MASK_ANY @local = 32768;
const ushort XCB_MOD_MASK_SHIFT @local = 1;
const ushort XCB_MOD_MASK_LOCK @local = 2;
const ushort XCB_MOD_MASK_CONTROL @local = 4;
const ushort XCB_MOD_MASK_ALT @local = 8;
<* Mod2: NumLock on (nearly) every keyboard map *>
const ushort XCB_MOD_MASK_NUM_LOCK @local = 16;
const ushort XCB_BUTTON_MASK_1 @private = 256;
const ushort XCB_BUTTON_MASK_2 @private = 512;
const ushort XCB_BUTTON_MASK_3 @private = 1024;
const char XCB_GRAB_STATUS_SUCCESS @local = 0;
const uint XCB_CURRENT_TIME @local = 0;
const uint XCB_NONE @local = 0;

alias XcbConnectFunction = fn void*(ZString display_name, CInt* screen);
alias XcbConnectionHasErrorFunction = fn CInt(void* connection);
alias XcbDisconnectFunction = fn void(void* connection);
alias XcbFlushFunction = fn CInt(void* connection);
alias XcbGetSetupFunction = fn XcbSetup*(void* connection);
alias XcbPollForEventFunction = fn XcbGenericEvent*(void* connection);
alias XcbRequestCheckFunction = fn XcbGenericError*(void* connection, XcbCookie cookie);
alias XcbQueryPointerFunction = fn XcbCookie(void* connection, uint window);
alias XcbQueryPointerReplyFunction = fn XcbQueryPointerReply*(void* connection, XcbCookie cookie, XcbGenericError** error);
alias XcbGetGeometryFunction = fn XcbCookie(void* connection, uint drawable);
alias XcbGetGeometryReplyFunction = fn XcbGetGeometryReply*(void* connection, XcbCookie cookie, XcbGenericError** error);
alias XcbGrabPointerFunction = fn XcbCookie(void* connection, char owner_events, uint grab_window, ushort event_mask,
	char pointer_mode, char keyboard_mode, uint confine_to, uint cursor, uint time);
alias XcbGrabReplyFunction = fn XcbGrabReply*(void* connection, XcbCookie cookie, XcbGenericError** error);
alias XcbUngrabFunction = fn XcbCookie(void* connection, uint time);
alias XcbGrabKeyboardFunction = fn XcbCookie(void* connection, char owner_events, uint grab_window, uint time,
	char pointer_mode, char keyboard_mode);
alias XcbGrabKeyCheckedFunction = fn XcbCookie(void* connection, char owner_events, uint grab_window, ushort modifiers,
	char key, char pointer_mode, char keyboard_mode);
alias XcbUngrabKeyFunction = fn XcbCookie(void* connection, char key, uint grab_window, ushort modifiers);
alias XcbGetKeyboardMappingFunction = fn XcbCookie(void* connection, char first_keycode, char count);
alias XcbGetKeyboardMappingReplyFunction = fn XcbGetKeyboardMappingReply*(void* connection, XcbCookie cookie, XcbGenericError** error);

struct XcbFunctions
{
	void* library;
	XcbConnectFunction connect;
	XcbConnectionHasErrorFunction connection_has_error;
	XcbDisconnectFunction disconnect;
	XcbFlushFunction flush;
	XcbGetSetupFunction get_setup;
	XcbPollForEventFunction poll_for_event;
	XcbRequestCheckFunction request_check;
	XcbQueryPointerFunction query_pointer;
	XcbQueryPointerReplyFunction query_pointer_reply;
	XcbGetGeometryFunction get_geometry;
	XcbGetGeometryReplyFunction get_geometry_reply;
	XcbGrabPointerFunction grab_pointer;
	XcbGrabReplyFunction grab_pointer_reply;
	XcbUngrabFunction ungrab_pointer;
	XcbGrabKeyboardFunction grab_keyboard;
	XcbGrabReplyFunction grab_keyboard_reply;
	XcbUngrabFunction ungrab_keyboard;
	XcbGrabKeyCheckedFunction grab_key_checked;
	XcbUngrabKeyFunction ungrab_key;
	XcbGetKeyboardMappingFunction get_keyboard_mapping;
	XcbGetKeyboardMappingReplyFunction get_keyboard_mapping_reply;
}

XcbFunctions xcb @private;

<* Sets `#function` to the library's function `name`; true when it has one. *>
macro bool @load_library_function(void* library, #function, ZString name) @private
{
	#function = ($Typeof(#function))libc::dlsym(library, name);
	return #function != null;
}

<* libxcb.so.1 and every function above, the first time; false when there is no X11 library (no input then). *>
fn bool load_xcb() @local
{
	if (xcb.library) return true;
	void* library = libc::dlopen("libxcb.so.1", libc::RTLD_NOW | libc::RTLD_LOCAL);
	if (!library) return false;
	bool loaded = @load_library_function(library, xcb.connect, "xcb_connect")
		&& @load_library_function(library, xcb.connection_has_error, "xcb_connection_has_error")
		&& @load_library_function(library, xcb.disconnect, "xcb_disconnect")
		&& @load_library_function(library, xcb.flush, "xcb_flush")
		&& @load_library_function(library, xcb.get_setup, "xcb_get_setup")
		&& @load_library_function(library, xcb.poll_for_event, "xcb_poll_for_event")
		&& @load_library_function(library, xcb.request_check, "xcb_request_check")
		&& @load_library_function(library, xcb.query_pointer, "xcb_query_pointer")
		&& @load_library_function(library, xcb.query_pointer_reply, "xcb_query_pointer_reply")
		&& @load_library_function(library, xcb.get_geometry, "xcb_get_geometry")
		&& @load_library_function(library, xcb.get_geometry_reply, "xcb_get_geometry_reply")
		&& @load_library_function(library, xcb.grab_pointer, "xcb_grab_pointer")
		&& @load_library_function(library, xcb.grab_pointer_reply, "xcb_grab_pointer_reply")
		&& @load_library_function(library, xcb.ungrab_pointer, "xcb_ungrab_pointer")
		&& @load_library_function(library, xcb.grab_keyboard, "xcb_grab_keyboard")
		&& @load_library_function(library, xcb.grab_keyboard_reply, "xcb_grab_keyboard_reply")
		&& @load_library_function(library, xcb.ungrab_keyboard, "xcb_ungrab_keyboard")
		&& @load_library_function(library, xcb.grab_key_checked, "xcb_grab_key_checked")
		&& @load_library_function(library, xcb.ungrab_key, "xcb_ungrab_key")
		&& @load_library_function(library, xcb.get_keyboard_mapping, "xcb_get_keyboard_mapping")
		&& @load_library_function(library, xcb.get_keyboard_mapping_reply, "xcb_get_keyboard_mapping_reply");
	if (!loaded)
	{
		libc::dlclose(library);
		xcb = {};
		return false;
	}
	xcb.library = library;
	return true;
}

// ------------------------------------------------------------------------------------------------ the state

void* x11_connection @private;
uint x11_attached_window @private;
bool x11_pointer_grabbed @local;
bool x11_keyboard_grabbed @local;
<* the pointer buttons down at the last look (QueryPointer's mask) *>
ushort x11_last_button_mask @local;
<* where the pointer was last told to egui (window pixels); int::min: not over the window *>
int x11_last_pointer_x @local = int::min;
int x11_last_pointer_y @local = int::min;
<* the attached window's size at the view's last look (window_size), to tell when the pointer is off it *>
int x11_attached_width @local;
int x11_attached_height @local;
<* the release half of a held key's auto-repeat was seen: the press of this key code that follows is a repeat *>
char x11_repeating_keycode @local;

<* the keyboard map: x11_keysyms_per_keycode keysyms for each key code from x11_min_keycode *>
char x11_min_keycode @local = 8;
char x11_keysyms_per_keycode @local;
uint[] x11_keyboard_map @local;

<* per hotkey slot: the key code grabbed (0: none yet), whether it is held, and a press not handed out yet *>
char[HotkeySlot::values.len] x11_hotkey_keycode @local;
bool[HotkeySlot::values.len] x11_hotkey_held @local;
bool[HotkeySlot::values.len] x11_hotkey_press_waiting @local;

// --------------------------------------------------------------------------------------------- keyboard map

fn void read_keyboard_map() @local
{
	if (!x11_connection || x11_keyboard_map.len > 0) return;
	XcbSetup* setup = xcb.get_setup(x11_connection);
	if (!setup) return;
	x11_min_keycode = setup.min_keycode;
	char count = (char)(setup.max_keycode - setup.min_keycode + 1);
	XcbGetKeyboardMappingReply* reply = xcb.get_keyboard_mapping_reply(x11_connection,
		xcb.get_keyboard_mapping(x11_connection, x11_min_keycode, count), null);
	if (!reply) return;
	defer libc::free(reply);
	x11_keysyms_per_keycode = reply.keysyms_per_keycode;
	uint* keysyms = (uint*)(reply + 1);
	x11_keyboard_map = alloc::new_array(mem, uint, (sz)reply.length);
	x11_keyboard_map[..] = keysyms[:reply.length];
}

<* The keysym in `column` (0: unshifted, 1: with Shift) of key code `keycode`, 0 when there is none. *>
fn uint keysym_in_column(char keycode, usz column) @local
{
	if (x11_keysyms_per_keycode == 0 || keycode < x11_min_keycode || column >= x11_keysyms_per_keycode) return 0;
	usz index = (usz)(keycode - x11_min_keycode) * x11_keysyms_per_keycode + column;
	if (index >= (usz)x11_keyboard_map.len) return 0;
	return x11_keyboard_map[index];
}

<* The keysym of key code `keycode` for the modifiers in `state` (0 when unknown). *>
fn uint keysym_of(char keycode, ushort state) @local
{
	uint unshifted = keysym_in_column(keycode, 0);
	uint with_shift = keysym_in_column(keycode, 1);
	// NumLock picks a keypad key's second keysym (KP_1 rather than KP_End), Shift the first again
	if ((state & XCB_MOD_MASK_NUM_LOCK) && is_keypad_keysym(with_shift))
	{
		return (state & XCB_MOD_MASK_SHIFT) ? unshifted : with_shift;
	}
	bool shifted = ((state & XCB_MOD_MASK_SHIFT) != 0) != ((state & XCB_MOD_MASK_LOCK) != 0);
	if (shifted && with_shift != 0) return with_shift;
	// a letter key lists only its small letter: shift makes it a capital
	if (shifted && unshifted >= 'a' && unshifted <= 'z') return unshifted - 'a' + 'A';
	return unshifted;
}

<* The first key code giving `keysym` without shift (0 when none does). *>
fn char keycode_of(uint keysym) @local
{
	if (x11_keysyms_per_keycode == 0 || keysym == 0) return 0;
	for (usz row = 0; row * x11_keysyms_per_keycode < (usz)x11_keyboard_map.len; row++)
	{
		if (x11_keyboard_map[row * x11_keysyms_per_keycode] == keysym) return (char)(x11_min_keycode + row);
	}
	return 0;
}

fn Modifiers modifiers_of_state(ushort state) @private
{
	Modifiers modifiers;
	modifiers.shift = (state & XCB_MOD_MASK_SHIFT) != 0;
	modifiers.ctrl = (state & XCB_MOD_MASK_CONTROL) != 0;
	modifiers.alt = (state & XCB_MOD_MASK_ALT) != 0;
	modifiers.command = modifiers.ctrl;
	return modifiers;
}

// ------------------------------------------------------------------------------------------------- grabs

<* Lets go of the pointer and the keyboard (the overlay hid, or another window is attached). *>
fn void x11_release_grabs() @private
{
	if (!x11_connection) return;
	if (!x11_pointer_grabbed && !x11_keyboard_grabbed) return;
	if (x11_pointer_grabbed) xcb.ungrab_pointer(x11_connection, XCB_CURRENT_TIME);
	if (x11_keyboard_grabbed) xcb.ungrab_keyboard(x11_connection, XCB_CURRENT_TIME);
	x11_pointer_grabbed = false;
	x11_keyboard_grabbed = false;
	xcb.flush(x11_connection);
}

<* The pointer and keyboard grabs follow what egui wanted at the end of the last frame. *>
fn void follow_egui_wants() @local
{
	if (!x11_connection || x11_attached_window == 0) return;
	// a window of the overlay's own takes its pointer and keys itself (a grab to the game window would take them away)
	bool want_pointer = wants_pointer() && !x11_pointer_owner;
	bool want_keyboard = wants_keyboard() && !x11_own_window_has_keyboard();
	if (want_pointer && !x11_pointer_grabbed)
	{
		ushort mask = XCB_EVENT_MASK_BUTTON_PRESS | XCB_EVENT_MASK_BUTTON_RELEASE | XCB_EVENT_MASK_POINTER_MOTION;
		XcbGrabReply* reply = xcb.grab_pointer_reply(x11_connection, xcb.grab_pointer(x11_connection, 0, x11_attached_window,
			mask, XCB_GRAB_MODE_ASYNC, XCB_GRAB_MODE_ASYNC, XCB_NONE, XCB_NONE, XCB_CURRENT_TIME), null);
		// the game may hold its own grab (a captured mouse): then its clicks stay the game's
		x11_pointer_grabbed = reply && reply.status == XCB_GRAB_STATUS_SUCCESS;
		libc::free(reply);
	}
	else if (!want_pointer && x11_pointer_grabbed)
	{
		xcb.ungrab_pointer(x11_connection, XCB_CURRENT_TIME);
		x11_pointer_grabbed = false;
	}
	if (want_keyboard && !x11_keyboard_grabbed)
	{
		XcbGrabReply* reply = xcb.grab_keyboard_reply(x11_connection, xcb.grab_keyboard(x11_connection, 0, x11_attached_window,
			XCB_CURRENT_TIME, XCB_GRAB_MODE_ASYNC, XCB_GRAB_MODE_ASYNC), null);
		x11_keyboard_grabbed = reply && reply.status == XCB_GRAB_STATUS_SUCCESS;
		libc::free(reply);
	}
	else if (!want_keyboard && x11_keyboard_grabbed)
	{
		xcb.ungrab_keyboard(x11_connection, XCB_CURRENT_TIME);
		x11_keyboard_grabbed = false;
	}
	xcb.flush(x11_connection);
}

fn void ungrab_hotkeys() @local
{
	foreach (slot, &keycode : x11_hotkey_keycode)
	{
		if (*keycode != 0 && x11_connection && x11_attached_window != 0)
		{
			xcb.ungrab_key(x11_connection, *keycode, x11_attached_window, XCB_MOD_MASK_ANY);
		}
		*keycode = 0;
		x11_hotkey_held[slot] = false;
		x11_hotkey_press_waiting[slot] = false;
	}
}

// ------------------------------------------------------------------------------------------------ events

<* A key event that came to the overlay: a hotkey's (its key grab), or any key while the overlay holds the keyboard.
   `is_repeat`: a release that is half of a held key's auto-repeat (a press at the same moment follows). *>
fn void take_key_event(XcbInputEvent* event, bool pressed, bool is_repeat) @private
{
	foreach (slot, keycode : x11_hotkey_keycode)
	{
		if (keycode == 0 || event.detail != keycode) continue;
		if (pressed && !x11_hotkey_held[slot]) x11_hotkey_press_waiting[slot] = true;
		if (!is_repeat) x11_hotkey_held[slot] = pressed;
		return;
	}
	// other keys only reach the overlay while it holds the keyboard (a text box is being typed in)
	if (!is_overlay_shown()) return;
	if (is_repeat)
	{
		// egui gets a held key as presses marked repeat, without the releases in between
		x11_repeating_keycode = event.detail;
		return;
	}
	bool repeat = pressed && x11_repeating_keycode == event.detail;
	x11_repeating_keycode = 0;
	Modifiers modifiers = modifiers_of_state(event.state);
	uint keysym = keysym_of(event.detail, event.state);
	// the key by its unshifted keysym (Shift+1 is still the 1 key), else by what it types now (a keypad key)
	Key key;
	if (egui_key_of_keysym(keysym_in_column(event.detail, 0), &key) || egui_key_of_keysym(keysym, &key))
	{
		push_key(key, pressed, repeat, modifiers);
	}
	if (pressed && !modifiers.ctrl)
	{
		uint character = character_of_keysym(keysym);
		if (character) push_text(character);
	}
}

<* A pointer button press that came to the overlay (only while it holds the pointer): the wheel is buttons 4 (up) and
   5 (down), 6 and 7 sideways. The other buttons are read by QueryPointer (read_pointer). *>
fn void take_button_press(XcbInputEvent* event) @private
{
	if (!is_overlay_shown()) return;
	Modifiers modifiers = modifiers_of_state(event.state);
	switch (event.detail)
	{
		case 4: push_wheel(0.0f, 1.0f, modifiers);
		case 5: push_wheel(0.0f, -1.0f, modifiers);
		case 6: push_wheel(1.0f, 0.0f, modifiers);
		case 7: push_wheel(-1.0f, 0.0f, modifiers);
	}
}

fn bool is_key_event(XcbGenericEvent* event, char type) @private => event && (event.response_type & 0x7f) == type;

const ushort ANY_BUTTON_MASK @local = XCB_BUTTON_MASK_1 | XCB_BUTTON_MASK_2 | XCB_BUTTON_MASK_3;

<*
 The pointer's place and buttons, read once per frame (pushed to egui only while the overlay shows).
 With windows of the overlay's own (x11_own_windows.c3), the pointer belongs to the one it is over, else to the game
 window; it changes hands only while no button is held, so a drag stays with the window it started in. A drag that
 started in the game window keeps reporting places past its edge (a tracker window dragged out of the game).
*>
fn void read_pointer() @local
{
	XcbQueryPointerReply* pointer = xcb.query_pointer_reply(x11_connection, xcb.query_pointer(x11_connection, x11_attached_window), null);
	if (!pointer) return;
	defer libc::free(pointer);
	ushort button_mask = pointer.mask;
	ushort last_button_mask = x11_last_button_mask;
	x11_last_button_mask = button_mask;
	if (!is_overlay_shown() || !pointer.same_screen)
	{
		x11_last_pointer_x = int::min;
		return;
	}
	int x = pointer.win_x;
	int y = pointer.win_y;
	x11_game_origin_x = pointer.root_x - x;
	x11_game_origin_y = pointer.root_y - y;
	x11_game_origin_known = true;

	// the window the pointer is over, and where in it (the window it is held in keeps it)
	int in_x;
	int in_y;
	if (!(last_button_mask & ANY_BUTTON_MASK))
	{
		X11OwnWindow* over = x11_own_window_under_pointer(&in_x, &in_y);
		if (over != x11_pointer_owner)
		{
			if (x11_pointer_owner) x11_push_own_window_pointer_gone(x11_pointer_owner);
			x11_pointer_owner = over;
		}
	}
	else if (x11_pointer_owner && !x11_pointer_in_own_window(x11_pointer_owner, &in_x, &in_y))
	{
		return;
	}
	if (x11_pointer_owner)
	{
		if (x11_last_pointer_x != int::min) push_event({ .kind = POINTER_GONE });
		x11_last_pointer_x = int::min;
		x11_push_own_window_pointer(x11_pointer_owner, in_x, in_y, button_mask, last_button_mask);
		return;
	}

	bool on_window = x >= 0 && y >= 0 && (x11_attached_width <= 0 || (x < x11_attached_width && y < x11_attached_height));
	bool dragging_from_game = (last_button_mask & ANY_BUTTON_MASK) && x11_last_pointer_x != int::min;
	if (!on_window && !dragging_from_game)
	{
		if (x11_last_pointer_x != int::min) push_event({ .kind = POINTER_GONE });
		x11_last_pointer_x = int::min;
	}
	else if (x != x11_last_pointer_x || y != x11_last_pointer_y)
	{
		x11_last_pointer_x = x;
		x11_last_pointer_y = y;
		push_pointer_moved((float)x, (float)y);
	}
	Modifiers modifiers = modifiers_of_state(button_mask);
	const ushort[3] BUTTON_MASKS = { XCB_BUTTON_MASK_1, XCB_BUTTON_MASK_3, XCB_BUTTON_MASK_2 };
	const PointerButton[3] BUTTONS = { PRIMARY, SECONDARY, MIDDLE };
	foreach (index, mask : BUTTON_MASKS)
	{
		bool down = (button_mask & mask) != 0;
		bool was_down = (last_button_mask & mask) != 0;
		if (down != was_down) push_pointer_button((float)x, (float)y, BUTTONS[index], down, modifiers);
	}
}

// ------------------------------------------------------------------------------------------------ linux_input.c3

<* Starts reading X window `window`: connects to the X server the first time, and lets go of the last window. *>
fn void x11_attach(uint window) @private
{
	if (window == x11_attached_window) return;
	if (!x11_connection)
	{
		if (!load_xcb())
		{
			log_platform_line("libxcb.so.1 couldn't be loaded: the overlay can't read the keys or the mouse");
			x11_attached_window = window;
			return;
		}
		x11_connection = xcb.connect(null, null);
		if (!x11_connection || xcb.connection_has_error(x11_connection) != 0)
		{
			log_platform_line("the overlay couldn't connect to the X server (DISPLAY): it can't read the keys or the mouse");
			if (x11_connection) xcb.disconnect(x11_connection);
			x11_connection = null;
			x11_attached_window = window;
			return;
		}
		read_keyboard_map();
	}
	// a new game window: the old one's grabs go (the hotkeys are grabbed again on the new one by x11_hotkey_pressed)
	x11_detach();
	x11_attached_window = window;
	x11_last_button_mask = 0;
	x11_attached_width = 0;
	x11_attached_height = 0;
	xcb.flush(x11_connection);
}

<* Stops reading the attached X window (none, or a Wayland one is attached now): its grabs go. *>
fn void x11_detach() @private
{
	x11_release_grabs();
	ungrab_hotkeys();
	// the windows of the overlay's own belonged to that game window
	x11_destroy_all_own_windows();
	x11_game_origin_known = false;
	if (x11_connection) xcb.flush(x11_connection);
	x11_attached_window = 0;
	x11_last_pointer_x = int::min;
	x11_repeating_keycode = 0;
}

<* Once per frame: the grabs follow egui, the pointer is read, and the key and wheel events since the last frame are
   taken. *>
fn void x11_poll() @private
{
	if (!x11_connection || x11_attached_window == 0) return;
	follow_egui_wants();
	read_pointer();
	// each event is looked at with the next one: a held key repeats as a release and a press at the same moment, which
	// is no new press
	XcbGenericEvent* event = xcb.poll_for_event(x11_connection);
	while (event)
	{
		XcbGenericEvent* next = xcb.poll_for_event(x11_connection);
		if (x11_take_own_window_event(event, next))
		{
			libc::free(event);
			event = next;
			continue;
		}
		char type = event.response_type & 0x7f;
		XcbInputEvent* input = (XcbInputEvent*)event;
		if (type == XCB_KEY_PRESS || type == XCB_KEY_RELEASE)
		{
			bool is_repeat;
			if (type == XCB_KEY_RELEASE && is_key_event(next, XCB_KEY_PRESS))
			{
				XcbInputEvent* next_input = (XcbInputEvent*)next;
				is_repeat = next_input.detail == input.detail && next_input.time == input.time;
			}
			take_key_event(input, type == XCB_KEY_PRESS, is_repeat);
		}
		else if (type == XCB_BUTTON_PRESS)
		{
			take_button_press(input);
		}
		libc::free(event);
		event = next;
	}
}

<* X window `window`'s size in pixels (left at 0 when unknown). *>
fn void x11_window_size(uint window, float* width, float* height) @private
{
	if (!x11_connection || window == 0) return;
	XcbGetGeometryReply* geometry = xcb.get_geometry_reply(x11_connection, xcb.get_geometry(x11_connection, window), null);
	if (!geometry) return;
	defer libc::free(geometry);
	*width = (float)geometry.width;
	*height = (float)geometry.height;
	if (window == x11_attached_window)
	{
		x11_attached_width = geometry.width;
		x11_attached_height = geometry.height;
	}
}

<* True once each time hotkey `slot` (the key giving `keysym`, named `key_name`) went down. Its key is grabbed on the
   game window with any modifiers, so the game never gets it. *>
fn bool x11_hotkey_pressed(HotkeySlot slot, uint keysym, String key_name) @private
{
	if (!x11_connection || x11_attached_window == 0) return false;
	usz index = slot.ordinal;
	char keycode = keycode_of(keysym);
	if (keycode != x11_hotkey_keycode[index])
	{
		// the key changed (or this is the first frame): grab the new one on the game window, with any modifiers
		if (x11_hotkey_keycode[index] != 0) xcb.ungrab_key(x11_connection, x11_hotkey_keycode[index], x11_attached_window, XCB_MOD_MASK_ANY);
		x11_hotkey_keycode[index] = keycode;
		x11_hotkey_held[index] = false;
		x11_hotkey_press_waiting[index] = false;
		if (keycode != 0)
		{
			XcbGenericError* error = xcb.request_check(x11_connection, xcb.grab_key_checked(x11_connection, 1, x11_attached_window,
				XCB_MOD_MASK_ANY, keycode, XCB_GRAB_MODE_ASYNC, XCB_GRAB_MODE_ASYNC));
			if (error)
			{
				log_platform_line("the show/hide key %s is already taken by another program: choose another in the overlay's Settings", key_name);
				libc::free(error);
			}
		}
		xcb.flush(x11_connection);
	}
	bool pressed = x11_hotkey_press_waiting[index];
	x11_hotkey_press_waiting[index] = false;
	return pressed;
}
