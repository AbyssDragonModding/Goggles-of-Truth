<*
 The overlay's native Wayland input (linux_input.c3 picks it for a Wayland window; xcb_input.c3 is the X11 half).

 How it reads a window it didn't make: the overlay runs inside the game's process, and the Vulkan surface hook gives it
 the game's own wl_display and wl_surface. On that same connection it makes its OWN event queue and binds its OWN
 wl_seat, wl_pointer and wl_keyboard. The compositor sends pointer and keyboard events per client and focused surface,
 not per object, so these extra objects get the same events as the game's. Nothing is taken from the game.

 What it can't do (Wayland has no grabs): the game gets every click and key as well. While the overlay shows, a click
 on an overlay window also reaches the game, and the two show/hide keys are also seen by the game (choose keys the game
 doesn't use, such as Home or F9). Stopping that would mean intercepting the game's own libwayland calls.

 Threading: events are dispatched only from wayland_poll, on the render thread, with
 wl_display_dispatch_queue_pending. It never reads the socket itself (a read could wait on the game's own event
 thread); the game's thread reads it and sorts the events into each queue. So events arrive while the game keeps its
 own Wayland events flowing, which every game that takes input does.

 Pointer scale: Wayland reports the pointer in the surface's logical units, the picture is in pixels (the view takes
 the window's size from the picture: window_size is 0 x 0 here). They are the same at scale 1; for a HiDPI or
 fractional scale set GOGGLES_WAYLAND_SCALE (for example 2 or 1.5).

 A locked pointer: while the game locks the pointer (its camera turned with the mouse), the compositor sends no
 wl_pointer.motion, only relative motions (zwp_relative_pointer_v1, relative_pointer.c3). A pointer frame that has a
 relative motion and no motion moves the overlay's pointer by it, so the radial menu can still be pointed at.

 Windows of their own (xdg_toplevels for overlay windows dragged past the game window's edge) are in
 wayland_own_windows.c3: the pointer and keyboard events on them are routed there.

 libwayland-client.so.0 and libxkbcommon.so.0 are opened at run time (dlopen), like libxcb in xcb_input.c3. The few
 protocol requests are marshalled by hand with wl_proxy_marshal_flags (libwayland 1.19 or newer); their opcodes are part
 of the protocol.

 Ported from wayland_input.cpp.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & LINUX);

import egui;
import goggles::relative_pointer;
import libc;
import std::os::posix;
import std::time;
import std::os::env;

// ------------------------------------------------------------------------------------ libwayland, by hand

const uint WL_MARSHAL_FLAG_DESTROY @private = 1;
const uint WL_DISPLAY_GET_REGISTRY_OPCODE @local = 1;
const uint WL_REGISTRY_BIND_OPCODE @private = 0;
const uint WL_SEAT_GET_POINTER_OPCODE @local = 0;
const uint WL_SEAT_GET_KEYBOARD_OPCODE @local = 1;
<* since version 5 *>
const uint WL_SEAT_RELEASE_OPCODE @local = 3;
<* since version 3 *>
const uint WL_POINTER_RELEASE_OPCODE @local = 1;
<* since version 3 *>
const uint WL_KEYBOARD_RELEASE_OPCODE @local = 0;
const uint WL_SEAT_CAPABILITY_POINTER @local = 1;
const uint WL_SEAT_CAPABILITY_KEYBOARD @local = 2;
const uint WL_POINTER_BUTTON_STATE_PRESSED @local = 1;
const uint WL_POINTER_AXIS_VERTICAL @local = 0;
const uint WL_KEYBOARD_KEY_STATE_PRESSED @local = 1;
const uint WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 @local = 1;
<* wl_seat version 5: wl_pointer's frame, axis_source, axis_stop and axis_discrete events, nothing later (the pointer
   listener below has exactly those) *>
const uint WANTED_SEAT_VERSION @local = 5;
const uint EVDEV_BUTTON_LEFT @local = 0x110;
const uint EVDEV_BUTTON_RIGHT @local = 0x111;
const uint EVDEV_BUTTON_MIDDLE @local = 0x112;
const uint EVDEV_BUTTON_SIDE @local = 0x113;
const uint EVDEV_BUTTON_EXTRA @local = 0x114;

alias WlDisplayCreateQueueFunction = fn void*(void* display);
alias WlEventQueueDestroyFunction = fn void(void* queue);
alias WlProxyCreateWrapperFunction = fn void*(void* proxy);
alias WlProxyWrapperDestroyFunction = fn void(void* wrapper);
alias WlProxySetQueueFunction = fn void(void* proxy, void* queue);
alias WlProxyAddListenerFunction = fn CInt(void* proxy, void* listener, void* data);
<* The request's arguments follow, as C variadic arguments: pass strings as ZString and new_id arguments as null. *>
alias WlProxyMarshalFlagsFunction = fn void*(void* proxy, uint opcode, void* proxy_interface, uint version, uint flags, ...);
alias WlProxyGetVersionFunction = fn uint(void* proxy);
alias WlProxyDestroyFunction = fn void(void* proxy);
alias WlDisplayDispatchQueuePendingFunction = fn CInt(void* display, void* queue);
alias WlDisplayFlushFunction = fn CInt(void* display);

struct WaylandFunctions
{
	WlDisplayCreateQueueFunction create_queue;
	WlEventQueueDestroyFunction queue_destroy;
	WlProxyCreateWrapperFunction create_wrapper;
	WlProxyWrapperDestroyFunction wrapper_destroy;
	WlProxySetQueueFunction proxy_set_queue;
	WlProxyAddListenerFunction proxy_add_listener;
	WlProxyMarshalFlagsFunction marshal_flags;
	WlProxyGetVersionFunction proxy_get_version;
	WlProxyDestroyFunction proxy_destroy;
	WlDisplayDispatchQueuePendingFunction dispatch_queue_pending;
	WlDisplayFlushFunction display_flush;
	<* the wl_interface tables (data, not functions) *>
	void* registry_interface;
	void* seat_interface;
	void* pointer_interface;
	void* keyboard_interface;
}

WaylandFunctions wl @private;

// ------------------------------------------------------------------------------------ xkbcommon, by hand

const CInt XKB_KEYMAP_FORMAT_TEXT_V1 @local = 1;
const CInt XKB_STATE_MODS_EFFECTIVE @local = 8;

alias XkbContextNewFunction = fn void*(CInt flags);
alias XkbContextUnrefFunction = fn void(void* context);
alias XkbKeymapNewFromStringFunction = fn void*(void* context, ZString text, CInt format, CInt flags);
alias XkbKeymapUnrefFunction = fn void(void* keymap);
alias XkbStateNewFunction = fn void*(void* keymap);
alias XkbStateUnrefFunction = fn void(void* state);
alias XkbStateUpdateMaskFunction = fn CInt(void* state, uint depressed_mods, uint latched_mods, uint locked_mods,
	uint depressed_layout, uint latched_layout, uint locked_layout);
alias XkbStateKeyGetOneSymFunction = fn uint(void* state, uint keycode);
alias XkbStateModNameIsActiveFunction = fn CInt(void* state, ZString name, CInt type);

struct XkbFunctions
{
	XkbContextNewFunction context_new;
	XkbContextUnrefFunction context_unref;
	XkbKeymapNewFromStringFunction keymap_new_from_string;
	XkbKeymapUnrefFunction keymap_unref;
	XkbStateNewFunction state_new;
	XkbStateUnrefFunction state_unref;
	XkbStateUpdateMaskFunction state_update_mask;
	XkbStateKeyGetOneSymFunction state_key_get_one_sym;
	XkbStateModNameIsActiveFunction state_mod_name_is_active;
}

XkbFunctions xkb @local;

bool wayland_libraries_tried @local;
bool wayland_loaded @local;
bool xkb_loaded @local;

<* The libraries, the first time. libwayland-client is already in the process when a game runs on Wayland. *>
fn bool load_wayland_libraries() @local
{
	if (wayland_libraries_tried) return wayland_loaded;
	wayland_libraries_tried = true;
	void* library = libc::dlopen("libwayland-client.so.0", libc::RTLD_NOW | libc::RTLD_LOCAL);
	if (!library)
	{
		log_platform_line("libwayland-client.so.0 couldn't be loaded: the overlay can't read the keys or the mouse");
		return false;
	}
	wayland_loaded = @load_library_function(library, wl.create_queue, "wl_display_create_queue")
		&& @load_library_function(library, wl.queue_destroy, "wl_event_queue_destroy")
		&& @load_library_function(library, wl.create_wrapper, "wl_proxy_create_wrapper")
		&& @load_library_function(library, wl.wrapper_destroy, "wl_proxy_wrapper_destroy")
		&& @load_library_function(library, wl.proxy_set_queue, "wl_proxy_set_queue")
		&& @load_library_function(library, wl.proxy_add_listener, "wl_proxy_add_listener")
		&& @load_library_function(library, wl.marshal_flags, "wl_proxy_marshal_flags")
		&& @load_library_function(library, wl.proxy_get_version, "wl_proxy_get_version")
		&& @load_library_function(library, wl.proxy_destroy, "wl_proxy_destroy")
		&& @load_library_function(library, wl.dispatch_queue_pending, "wl_display_dispatch_queue_pending")
		&& @load_library_function(library, wl.display_flush, "wl_display_flush")
		&& @load_library_function(library, wl.registry_interface, "wl_registry_interface")
		&& @load_library_function(library, wl.seat_interface, "wl_seat_interface")
		&& @load_library_function(library, wl.pointer_interface, "wl_pointer_interface")
		&& @load_library_function(library, wl.keyboard_interface, "wl_keyboard_interface");
	if (!wayland_loaded)
	{
		log_platform_line("libwayland-client is older than 1.19 (no wl_proxy_marshal_flags): the overlay can't read the keys or the mouse");
		return false;
	}
	load_wayland_own_window_functions(library);
	void* xkb_library = libc::dlopen("libxkbcommon.so.0", libc::RTLD_NOW | libc::RTLD_LOCAL);
	xkb_loaded = xkb_library
		&& @load_library_function(xkb_library, xkb.context_new, "xkb_context_new")
		&& @load_library_function(xkb_library, xkb.context_unref, "xkb_context_unref")
		&& @load_library_function(xkb_library, xkb.keymap_new_from_string, "xkb_keymap_new_from_string")
		&& @load_library_function(xkb_library, xkb.keymap_unref, "xkb_keymap_unref")
		&& @load_library_function(xkb_library, xkb.state_new, "xkb_state_new")
		&& @load_library_function(xkb_library, xkb.state_unref, "xkb_state_unref")
		&& @load_library_function(xkb_library, xkb.state_update_mask, "xkb_state_update_mask")
		&& @load_library_function(xkb_library, xkb.state_key_get_one_sym, "xkb_state_key_get_one_sym")
		&& @load_library_function(xkb_library, xkb.state_mod_name_is_active, "xkb_state_mod_name_is_active");
	if (!xkb_loaded) log_platform_line("libxkbcommon.so.0 couldn't be loaded: the mouse works, but the keys (and typing) don't");
	return true;
}

// ----------------------------------------------------------------------------------------------- the state

const usz MAX_PRESSED_KEYSYMS_PER_FRAME @local = 32;

struct WaylandInput
{
	LinuxWindow* attached;
	void* display;
	void* queue;
	void* display_wrapper;
	void* registry;
	void* seat;
	void* pointer;
	void* keyboard;
	<* zwp_relative_pointer_manager_v1 and the relative pointer made from it for `pointer` (null: the compositor has
	   none) *>
	void* relative_pointer_manager;
	void* relative_pointer;

	// the pointer, in picture pixels
	bool pointer_on_game;
	float pointer_x;
	float pointer_y;
	// this wl_pointer frame so far: a motion came, and the relative motions summed (picture pixels)
	bool frame_had_motion;
	bool frame_had_relative_motion;
	float frame_relative_x;
	float frame_relative_y;

	// the keyboard
	void* xkb_context;
	void* keymap;
	void* key_state;
	bool keyboard_on_game;
	<* the overlay shows and a text box is being typed in (as at the start of this frame's poll) *>
	bool feed_keyboard;
	uint[HotkeySlot::values.len] hotkey_keysym;
	<* the keysyms that went down since the last poll (the hotkeys look for theirs) *>
	uint[MAX_PRESSED_KEYSYMS_PER_FRAME] pressed_keysyms;
	usz pressed_keysym_count;

	// a held key repeats (the compositor leaves that to each client)
	bool repeating;
	uint repeat_keycode;
	bool repeat_has_key;
	Key repeat_key;
	uint repeat_character;
	int repeat_rate;
	int repeat_delay_ms;
	long repeat_start_nanoseconds;
	long repeat_last_nanoseconds;
}

WaylandInput wayland @private = { .repeat_rate = 25, .repeat_delay_ms = 600 };
bool logged_missing_wayland_input @local;
float wayland_pointer_scale_value @local;

fn float wayland_pointer_scale() @local
{
	if (wayland_pointer_scale_value > 0.0f) return wayland_pointer_scale_value;
	float scale = 1.0f;
	@pool()
	{
		String? text = env::tget_var("GOGGLES_WAYLAND_SCALE");
		if (try text)
		{
			float? value = text.trim().to_float();
			if (try value && value >= 0.25f && value <= 8.0f) scale = value;
		}
	};
	wayland_pointer_scale_value = scale;
	return scale;
}

<* wl_fixed_t is 24.8 *>
fn float fixed_to_float(int fixed) @private => (float)fixed / 256.0f;

fn bool is_game_surface(void* surface) @local => wayland.attached && surface && surface == wayland.attached.wayland_surface;

fn uint proxy_version(void* proxy) @private => wl.proxy_get_version(proxy);

fn Modifiers wayland_modifiers() @private
{
	Modifiers modifiers;
	if (!wayland.key_state) return modifiers;
	modifiers.ctrl = xkb.state_mod_name_is_active(wayland.key_state, "Control", XKB_STATE_MODS_EFFECTIVE) > 0;
	modifiers.shift = xkb.state_mod_name_is_active(wayland.key_state, "Shift", XKB_STATE_MODS_EFFECTIVE) > 0;
	modifiers.alt = xkb.state_mod_name_is_active(wayland.key_state, "Mod1", XKB_STATE_MODS_EFFECTIVE) > 0;
	modifiers.command = modifiers.ctrl;
	return modifiers;
}

// ---------------------------------------------------------------------------------------------- pointer

fn void on_pointer_enter(void* data, void* pointer, uint serial, void* surface, int x, int y) @local
{
	// a window of the overlay's own: drawn pixel for pixel, no GOGGLES_WAYLAND_SCALE there
	WaylandOwnWindow* own = wayland_own_window_of_surface(surface);
	if (own)
	{
		wayland.pointer_on_game = false;
		wayland_pointer_entered_own_window(own, serial, fixed_to_float(x), fixed_to_float(y));
		return;
	}
	if (!is_game_surface(surface)) return;
	wayland.pointer_on_game = true;
	wayland.pointer_x = fixed_to_float(x) * wayland_pointer_scale();
	wayland.pointer_y = fixed_to_float(y) * wayland_pointer_scale();
	if (is_overlay_shown()) push_pointer_moved(wayland.pointer_x, wayland.pointer_y);
}

fn void on_pointer_leave(void* data, void* pointer, uint serial, void* surface) @local
{
	if (wayland_pointer_left_own_window(surface)) return;
	if (!is_game_surface(surface)) return;
	wayland.pointer_on_game = false;
	if (is_overlay_shown()) push_event({ .kind = POINTER_GONE });
}

<* Why a motion or a button also means "on the game": the overlay's wl_pointer is made while the game already runs,
   usually with the pointer already over the game window, and a compositor (KWin, seen December 2026) sends a pointer
   made then no enter until the pointer leaves the window and comes back (an alt-tab). Motion and buttons go only to
   the client the pointer is over, and the overlay's objects are the game's client, so they say the same as an enter. *>
fn void note_pointer_on_game() @local
{
	if (wayland.attached) wayland.pointer_on_game = true;
}

fn void on_pointer_motion(void* data, void* pointer, uint time, int x, int y) @local
{
	wayland.frame_had_motion = true;
	if (wayland_pointer_window)
	{
		wayland_pointer_moved_in_own_window(fixed_to_float(x), fixed_to_float(y));
		return;
	}
	note_pointer_on_game();
	if (!wayland.pointer_on_game) return;
	wayland.pointer_x = fixed_to_float(x) * wayland_pointer_scale();
	wayland.pointer_y = fixed_to_float(y) * wayland_pointer_scale();
	if (is_overlay_shown()) push_pointer_moved(wayland.pointer_x, wayland.pointer_y);
}

fn void on_pointer_button(void* data, void* pointer, uint serial, uint time, uint button, uint state) @local
{
	PointerButton pointer_button;
	switch (button)
	{
		case EVDEV_BUTTON_LEFT: pointer_button = PRIMARY;
		case EVDEV_BUTTON_RIGHT: pointer_button = SECONDARY;
		case EVDEV_BUTTON_MIDDLE: pointer_button = MIDDLE;
		case EVDEV_BUTTON_SIDE: pointer_button = EXTRA1;
		case EVDEV_BUTTON_EXTRA: pointer_button = EXTRA2;
		default: return;
	}
	bool pressed = state == WL_POINTER_BUTTON_STATE_PRESSED;
	// the serial a compositor move of a window of the overlay's own starts from (wayland_own_windows.c3)
	wayland_note_button(serial, pointer_button, pressed, wayland.pointer_on_game);
	if (wayland_pointer_window)
	{
		wayland_button_in_own_window(pointer_button, pressed);
		return;
	}
	// a button without a position yet (no motion since the pointer object was made) would click at the old place
	if (!wayland.pointer_on_game || !is_overlay_shown()) return;
	push_pointer_button(wayland.pointer_x, wayland.pointer_y, pointer_button, pressed, wayland_modifiers());
}

fn void on_pointer_axis(void* data, void* pointer, uint time, uint axis, int value) @local
{
	// a wheel notch is 10 units; Wayland's down and right are positive, egui's wheel is up (y) and, like xcb_input.c3's
	// buttons 6 and 7, left (x)
	float notches = fixed_to_float(value) / 10.0f;
	if (wayland_pointer_window)
	{
		if (axis == WL_POINTER_AXIS_VERTICAL)
		{
			wayland_wheel_in_own_window(0.0f, -notches);
		}
		else
		{
			wayland_wheel_in_own_window(-notches, 0.0f);
		}
		return;
	}
	// the wheel only counts while the pointer is over an overlay window (the game gets it too: no grabs on Wayland)
	if (!wayland.pointer_on_game || !wants_pointer()) return;
	if (axis == WL_POINTER_AXIS_VERTICAL)
	{
		push_wheel(0.0f, -notches, wayland_modifiers());
	}
	else
	{
		push_wheel(-notches, 0.0f, wayland_modifiers());
	}
}

<* The end of one pointer frame: when it had relative motions but no motion, the pointer is locked (see the top of
   the file) and the overlay's pointer moves by them. *>
fn void on_pointer_frame(void* data, void* pointer) @local
{
	bool locked_move = wayland.frame_had_relative_motion && !wayland.frame_had_motion;
	float delta_x = wayland.frame_relative_x;
	float delta_y = wayland.frame_relative_y;
	wayland.frame_had_motion = false;
	wayland.frame_had_relative_motion = false;
	wayland.frame_relative_x = 0.0f;
	wayland.frame_relative_y = 0.0f;
	if (!locked_move || wayland_pointer_window) return;
	note_pointer_on_game();
	if (!wayland.pointer_on_game) return;
	wayland.pointer_x = max(0.0f, wayland.pointer_x + delta_x);
	wayland.pointer_y = max(0.0f, wayland.pointer_y + delta_y);
	if (is_overlay_shown()) push_pointer_moved(wayland.pointer_x, wayland.pointer_y);
}

<* zwp_relative_pointer_v1.relative_motion: summed until the pointer frame ends (on_pointer_frame). The accelerated
   deltas, as the pointer itself moves. *>
fn void on_relative_motion(void* data, void* relative_pointer, uint time_high, uint time_low, int dx, int dy,
	int dx_unaccelerated, int dy_unaccelerated) @local
{
	wayland.frame_had_relative_motion = true;
	wayland.frame_relative_x += fixed_to_float(dx) * wayland_pointer_scale();
	wayland.frame_relative_y += fixed_to_float(dy) * wayland_pointer_scale();
}

RelativePointerListener relative_pointer_listener @local = { (void*)&on_relative_motion };

<* Makes the relative pointer once both the wl_pointer and the manager are there (they arrive in either order). *>
fn void make_relative_pointer() @local
{
	if (wayland.relative_pointer || !wayland.pointer || !wayland.relative_pointer_manager) return;
	relative_pointer::fill_core_types(wl.pointer_interface);
	wayland.relative_pointer = wl.marshal_flags(wayland.relative_pointer_manager,
		relative_pointer::RELATIVE_POINTER_MANAGER_GET_RELATIVE_POINTER, &relative_pointer::relative_pointer_interface,
		proxy_version(wayland.relative_pointer_manager), 0, (void*)null, wayland.pointer);
	if (wayland.relative_pointer) wl.proxy_add_listener(wayland.relative_pointer, &relative_pointer_listener, null);
}

<* Destroys the relative pointer (before its wl_pointer goes). *>
fn void drop_relative_pointer() @local
{
	if (!wayland.relative_pointer) return;
	wl.marshal_flags(wayland.relative_pointer, relative_pointer::RELATIVE_POINTER_DESTROY, null,
		proxy_version(wayland.relative_pointer), WL_MARSHAL_FLAG_DESTROY);
	wayland.relative_pointer = null;
}
fn void on_pointer_axis_source(void* data, void* pointer, uint source) @local {}
fn void on_pointer_axis_stop(void* data, void* pointer, uint time, uint axis) @local {}
fn void on_pointer_axis_discrete(void* data, void* pointer, uint axis, int discrete) @local {}

<* wl_pointer's events up to version 5, in the protocol's order (libwayland calls them by index) *>
struct WlPointerListener
{
	void* enter;
	void* leave;
	void* motion;
	void* button;
	void* axis;
	void* frame;
	void* axis_source;
	void* axis_stop;
	void* axis_discrete;
}

WlPointerListener pointer_listener @local = {
	(void*)&on_pointer_enter, (void*)&on_pointer_leave, (void*)&on_pointer_motion, (void*)&on_pointer_button,
	(void*)&on_pointer_axis, (void*)&on_pointer_frame, (void*)&on_pointer_axis_source, (void*)&on_pointer_axis_stop,
	(void*)&on_pointer_axis_discrete,
};

// --------------------------------------------------------------------------------------------- keyboard

fn void drop_keymap() @local
{
	if (wayland.key_state) xkb.state_unref(wayland.key_state);
	if (wayland.keymap) xkb.keymap_unref(wayland.keymap);
	wayland.key_state = null;
	wayland.keymap = null;
}

fn void on_keyboard_keymap(void* data, void* keyboard, uint format, int fd, uint size) @local
{
	defer libc::close(fd);
	if (!xkb_loaded || format != WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 || size == 0) return;
	void* mapped = posix::mmap(null, size, posix::PROT_READ, posix::MAP_PRIVATE, fd, 0);
	if (mapped == posix::MAP_FAILED) return;
	if (!wayland.xkb_context) wayland.xkb_context = xkb.context_new(0);
	// the keymap text the compositor shares ends with a zero byte (it is counted in `size`)
	void* keymap = wayland.xkb_context ? xkb.keymap_new_from_string(wayland.xkb_context, (ZString)mapped, XKB_KEYMAP_FORMAT_TEXT_V1, 0) : null;
	posix::munmap(mapped, size);
	if (!keymap) return;
	drop_keymap();
	wayland.keymap = keymap;
	wayland.key_state = xkb.state_new(keymap);
}

fn void on_keyboard_enter(void* data, void* keyboard, uint serial, void* surface, void* keys) @local
{
	wayland.repeating = false;
	if (wayland_keyboard_entered_own_window(surface))
	{
		wayland.keyboard_on_game = false;
		return;
	}
	wayland.keyboard_on_game = is_game_surface(surface);
	if (wayland.keyboard_on_game && is_overlay_shown()) push_event({ .kind = FOCUS, .focused = true });
}

fn void on_keyboard_leave(void* data, void* keyboard, uint serial, void* surface) @local
{
	if (wayland_keyboard_left_own_window(surface))
	{
		wayland.repeating = false;
		return;
	}
	if (!is_game_surface(surface)) return;
	wayland.keyboard_on_game = false;
	wayland.repeating = false;
	// keys still down when the focus goes would never be seen going up: egui lets go of them when the window loses focus
	if (is_overlay_shown()) push_event({ .kind = FOCUS, .focused = false });
}

fn void on_keyboard_key(void* data, void* keyboard, uint serial, uint time, uint evdev_key, uint state) @local
{
	// as with the pointer (note_pointer_on_game): a key goes only to the focused client, so it means the game has the
	// keyboard even when the overlay's wl_keyboard, made after the game got the focus, never had an enter
	// (not while a window of the overlay's own has it: its keys go there)
	if (wayland.attached && !wayland_keyboard_window) wayland.keyboard_on_game = true;
	if ((!wayland.keyboard_on_game && !wayland_keyboard_window) || !wayland.key_state) return;
	bool pressed = state == WL_KEYBOARD_KEY_STATE_PRESSED;
	// xkb key codes start 8 above evdev's
	uint keycode = evdev_key + 8;
	uint keysym = xkb.state_key_get_one_sym(wayland.key_state, keycode);
	if (pressed && wayland.pressed_keysym_count < MAX_PRESSED_KEYSYMS_PER_FRAME)
	{
		wayland.pressed_keysyms[wayland.pressed_keysym_count++] = keysym;
	}
	// a held key stops repeating when it goes up, also while the overlay is hidden (it would type once shown again)
	if (!pressed && wayland.repeating && wayland.repeat_keycode == keycode) wayland.repeating = false;
	// the two show/hide keys are the hotkeys', not typing
	foreach (hotkey : wayland.hotkey_keysym) if (hotkey != 0 && keysym == hotkey) return;
	if (!is_overlay_shown()) return;
	Modifiers modifiers = wayland_modifiers();
	Key key;
	bool has_key = egui_key_of_keysym(keysym, &key);
	if (!pressed)
	{
		// always passed on, so a key can't stay down in egui
		if (has_key) @into_keyboard_window() { push_key(key, false, false, modifiers); };
		return;
	}
	// other keys only count while a text box is being typed in (the overlay can't hold the keyboard on Wayland), or
	// in a window of the overlay's own (the game doesn't have the keyboard then)
	if (!wayland.feed_keyboard && !wayland_keyboard_window) return;
	uint character = modifiers.ctrl ? 0 : character_of_keysym(keysym);
	@into_keyboard_window()
	{
		if (has_key) push_key(key, true, false, modifiers);
		if (character) push_text(character);
	};
	if (!has_key && !character) return;
	wayland.repeating = true;
	wayland.repeat_keycode = keycode;
	wayland.repeat_has_key = has_key;
	wayland.repeat_key = key;
	wayland.repeat_character = character;
	wayland.repeat_start_nanoseconds = (long)clock::now();
	wayland.repeat_last_nanoseconds = wayland.repeat_start_nanoseconds;
}

fn void on_keyboard_modifiers(void* data, void* keyboard, uint serial, uint depressed, uint latched, uint locked, uint group) @local
{
	if (wayland.key_state) xkb.state_update_mask(wayland.key_state, depressed, latched, locked, 0, 0, group);
}

fn void on_keyboard_repeat_info(void* data, void* keyboard, int rate, int delay) @local
{
	wayland.repeat_rate = rate;
	wayland.repeat_delay_ms = delay;
}

<* wl_keyboard's events up to version 5 (repeat_info is version 4), in the protocol's order *>
struct WlKeyboardListener
{
	void* keymap;
	void* enter;
	void* leave;
	void* key;
	void* modifiers;
	void* repeat_info;
}

WlKeyboardListener keyboard_listener @local = {
	(void*)&on_keyboard_keymap, (void*)&on_keyboard_enter, (void*)&on_keyboard_leave, (void*)&on_keyboard_key,
	(void*)&on_keyboard_modifiers, (void*)&on_keyboard_repeat_info,
};

<* The held key's repeats since the last frame, at the compositor's rate after its delay. *>
fn void repeat_held_key() @local
{
	if (!wayland.repeating || (!wayland.feed_keyboard && !wayland_keyboard_window) || wayland.repeat_rate <= 0) return;
	long now = (long)clock::now();
	long delay = (long)wayland.repeat_delay_ms * 1_000_000;
	long interval = 1_000_000_000 / (long)wayland.repeat_rate;
	if (now - wayland.repeat_start_nanoseconds < delay) return;
	if (wayland.repeat_last_nanoseconds - wayland.repeat_start_nanoseconds < delay)
	{
		wayland.repeat_last_nanoseconds = wayland.repeat_start_nanoseconds + delay;
	}
	Modifiers modifiers = wayland_modifiers();
	while (now - wayland.repeat_last_nanoseconds >= interval)
	{
		@into_keyboard_window()
		{
			if (wayland.repeat_has_key) push_key(wayland.repeat_key, true, true, modifiers);
			if (wayland.repeat_character) push_text(wayland.repeat_character);
		};
		wayland.repeat_last_nanoseconds += interval;
	}
}

// ------------------------------------------------------------------------------------------------- seat

<* A proxy's `release` request (it also destroys the proxy); older versions have none, so it is only destroyed. *>
fn void release_proxy(void** proxy, uint release_opcode, uint release_since_version) @local
{
	if (!*proxy) return;
	uint version = proxy_version(*proxy);
	if (version >= release_since_version)
	{
		wl.marshal_flags(*proxy, release_opcode, null, version, WL_MARSHAL_FLAG_DESTROY);
	}
	else
	{
		wl.proxy_destroy(*proxy);
	}
	*proxy = null;
}

fn void on_seat_capabilities(void* data, void* seat, uint capabilities) @local
{
	uint version = proxy_version(seat);
	bool has_pointer = (capabilities & WL_SEAT_CAPABILITY_POINTER) != 0;
	bool has_keyboard = (capabilities & WL_SEAT_CAPABILITY_KEYBOARD) != 0;
	if (has_pointer && !wayland.pointer)
	{
		wayland.pointer = wl.marshal_flags(seat, WL_SEAT_GET_POINTER_OPCODE, wl.pointer_interface, version, 0, (void*)null);
		if (wayland.pointer) wl.proxy_add_listener(wayland.pointer, &pointer_listener, null);
		make_relative_pointer();
	}
	else if (!has_pointer && wayland.pointer)
	{
		drop_relative_pointer();
		release_proxy(&wayland.pointer, WL_POINTER_RELEASE_OPCODE, 3);
		wayland.pointer_on_game = false;
	}
	if (has_keyboard && !wayland.keyboard)
	{
		wayland.keyboard = wl.marshal_flags(seat, WL_SEAT_GET_KEYBOARD_OPCODE, wl.keyboard_interface, version, 0, (void*)null);
		if (wayland.keyboard) wl.proxy_add_listener(wayland.keyboard, &keyboard_listener, null);
	}
	else if (!has_keyboard && wayland.keyboard)
	{
		release_proxy(&wayland.keyboard, WL_KEYBOARD_RELEASE_OPCODE, 3);
		wayland.keyboard_on_game = false;
		wayland.repeating = false;
	}
	wl.display_flush(wayland.display);
}

fn void on_seat_name(void* data, void* seat, ZString name) @local {}

struct WlSeatListener
{
	void* capabilities;
	void* name;
}

WlSeatListener seat_listener @local = { (void*)&on_seat_capabilities, (void*)&on_seat_name };

fn void on_registry_global(void* data, void* registry, uint name, ZString interface_name, uint version) @local
{
	// wl_compositor and xdg_wm_base make the windows of the overlay's own, wl_shm their pointer pictures
	if (wayland_own_windows_take_global(registry, name, interface_name.str_view(), version)) return;
	if (!wayland.relative_pointer_manager && interface_name.str_view() == "zwp_relative_pointer_manager_v1")
	{
		uint manager_version = relative_pointer::RELATIVE_POINTER_VERSION;
		wayland.relative_pointer_manager = wl.marshal_flags(registry, WL_REGISTRY_BIND_OPCODE,
			&relative_pointer::relative_pointer_manager_interface, manager_version, 0,
			name, (ZString)"zwp_relative_pointer_manager_v1", manager_version, (void*)null);
		make_relative_pointer();
		wl.display_flush(wayland.display);
		return;
	}
	if (wayland.seat || interface_name.str_view() != "wl_seat") return;
	uint bind_version = version < WANTED_SEAT_VERSION ? version : WANTED_SEAT_VERSION;
	wayland.seat = wl.marshal_flags(registry, WL_REGISTRY_BIND_OPCODE, wl.seat_interface, bind_version, 0,
		name, (ZString)"wl_seat", bind_version, (void*)null);
	if (!wayland.seat) return;
	wl.proxy_add_listener(wayland.seat, &seat_listener, null);
	wl.display_flush(wayland.display);
}

fn void on_registry_global_remove(void* data, void* registry, uint name) @local {}

struct WlRegistryListener
{
	void* global;
	void* global_remove;
}

WlRegistryListener registry_listener @local = { (void*)&on_registry_global, (void*)&on_registry_global_remove };

// ----------------------------------------------------------------------------------------------- start, stop

fn void stop_wayland_input() @local
{
	stop_wayland_own_windows();
	drop_relative_pointer();
	if (wayland.relative_pointer_manager)
	{
		wl.marshal_flags(wayland.relative_pointer_manager, relative_pointer::RELATIVE_POINTER_MANAGER_DESTROY, null,
			proxy_version(wayland.relative_pointer_manager), WL_MARSHAL_FLAG_DESTROY);
	}
	release_proxy(&wayland.pointer, WL_POINTER_RELEASE_OPCODE, 3);
	release_proxy(&wayland.keyboard, WL_KEYBOARD_RELEASE_OPCODE, 3);
	release_proxy(&wayland.seat, WL_SEAT_RELEASE_OPCODE, 5);
	if (wayland.registry) wl.proxy_destroy(wayland.registry);
	if (wayland.display_wrapper) wl.wrapper_destroy(wayland.display_wrapper);
	if (wayland.display) wl.display_flush(wayland.display);
	if (wayland.queue) wl.queue_destroy(wayland.queue);
	if (xkb_loaded)
	{
		drop_keymap();
		if (wayland.xkb_context) xkb.context_unref(wayland.xkb_context);
	}
	wayland = { .repeat_rate = 25, .repeat_delay_ms = 600 };
}

fn bool start_wayland_input(void* display) @local
{
	wayland.display = display;
	wayland.queue = wl.create_queue(display);
	wayland.display_wrapper = wl.create_wrapper(display);
	if (!wayland.queue || !wayland.display_wrapper)
	{
		stop_wayland_input();
		return false;
	}
	// everything made from the wrapper lands in the overlay's own queue, never the game's
	wl.proxy_set_queue(wayland.display_wrapper, wayland.queue);
	wayland.registry = wl.marshal_flags(wayland.display_wrapper, WL_DISPLAY_GET_REGISTRY_OPCODE, wl.registry_interface, 1, 0, (void*)null);
	if (!wayland.registry)
	{
		stop_wayland_input();
		return false;
	}
	wl.proxy_add_listener(wayland.registry, &registry_listener, null);
	wl.display_flush(display);
	return true;
}

// ------------------------------------------------------------------------------------------------ linux_input.c3

<* Starts reading the pointer and keyboard for this window (once per window). *>
fn void wayland_attach_window(LinuxWindow* window) @private
{
	if (window == wayland.attached) return;
	if (!load_wayland_libraries())
	{
		wayland.attached = window;
		return;
	}
	if (wayland.display != window.wayland_display)
	{
		if (wayland.display) stop_wayland_input();
		if (!start_wayland_input(window.wayland_display))
		{
			if (!logged_missing_wayland_input)
			{
				logged_missing_wayland_input = true;
				log_platform_line("the overlay couldn't start reading the Wayland input: it can't read the keys or the mouse");
			}
			return;
		}
	}
	// a new game window on the same connection: the pointer and keys now count for it
	wayland.attached = window;
	wayland.pointer_on_game = false;
	wayland.keyboard_on_game = false;
	wayland.repeating = false;
	log_platform_line("the game draws into a native Wayland window: the overlay reads its mouse and keys through its own wl_seat. "
		"The game gets those clicks and keys too; set GOGGLES_WAYLAND_SCALE if the mouse is off on a HiDPI screen.");
}

<* The window's last surface was destroyed: the input stops if it was the attached one. *>
fn void wayland_forget_window(LinuxWindow* window) @private
{
	if (wayland.attached != window) return;
	wayland.attached = null;
	wayland.pointer_on_game = false;
	wayland.keyboard_on_game = false;
	wayland.repeating = false;
}

<* Once per frame, before the hotkeys: the events that arrived since the last frame. *>
fn void wayland_poll() @private
{
	if (!wayland.attached || !wayland.queue) return;
	wayland.pressed_keysym_count = 0;
	wayland.feed_keyboard = wants_keyboard();
	wl.dispatch_queue_pending(wayland.display, wayland.queue);
	wl.display_flush(wayland.display);
	repeat_held_key();
}

<* Hotkey `slot` is no longer the overlay's: its key reaches the game's text again. *>
fn void wayland_forget_hotkey(HotkeySlot slot) @private => wayland.hotkey_keysym[slot.ordinal] = 0;

<* True once each time a key giving `keysym` went down while the game window had the keyboard focus. *>
fn bool wayland_hotkey_pressed(HotkeySlot slot, uint keysym) @private
{
	if (keysym == 0) return false;
	wayland.hotkey_keysym[slot.ordinal] = keysym;
	foreach (pressed : wayland.pressed_keysyms[:wayland.pressed_keysym_count]) if (pressed == keysym) return true;
	return false;
}
