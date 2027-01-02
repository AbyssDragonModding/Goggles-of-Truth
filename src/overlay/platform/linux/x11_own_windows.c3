<*
 The overlay's windows of their own under X11 (and XWayland), "Windows can leave the game": a tracker window dragged
 past the game window's edge is shown in an X window of its own (an egui viewport, egui_dock's `windows_leave_bounds`).

 Each is a borderless utility window, transient for the game window (the window manager keeps it above the game and
 off the taskbar), made on the overlay's own connection to the X server (xcb_input.c3's). Unlike on Windows, nothing
 here waits for another program's window code: X requests are sent and the server answers on its own. So the windows
 are made, moved and destroyed on the render thread, inside the frame, like the rest of the X11 input:
   - the pointer is read once per frame (xcb_input.c3's read_pointer): over a window of its own (or held down since a
     press in it) its moves and buttons go to that window, in desktop pixels; a drag that started in the game window
     stays the game window's until the button is let go, as it does on Windows;
   - the wheel, the keys (once the window manager gave the window the keyboard), its place and size and the window
     manager's "close" come as events on the overlay's connection (x11_take_own_window_event).
 Its Vulkan surface is an Xlib or XCB one, as the game made its own (the instance has that extension on), made by the
 layer through create_own_window_surface. Positions and sizes are desktop pixels; the view turns them into points.

 A native Wayland game has none yet (linux_input.c3 says so): Wayland gives a program no place on the desktop.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & LINUX);

import goggles::overlay::vk;
import goggles::overlay::vulkan_layer;
import egui;
import libc;
import std::collections::list;

// ---------------------------------------------------------------------------------------------- XCB, by hand

struct XcbInternAtomReply
{
	char response_type;
	char pad0;
	ushort sequence;
	uint length;
	uint atom;
}

struct XcbTranslateCoordinatesReply
{
	char response_type;
	char same_screen;
	ushort sequence;
	uint length;
	uint child;
	short dst_x;
	short dst_y;
}

struct XcbConfigureNotifyEvent
{
	char response_type;
	char pad0;
	ushort sequence;
	uint event;
	uint window;
	uint above_sibling;
	short x;
	short y;
	ushort width;
	ushort height;
	ushort border_width;
	char override_redirect;
	char pad1;
}

struct XcbClientMessageEvent
{
	char response_type;
	char format;
	ushort sequence;
	uint window;
	uint type;
	uint[5] data;
}

<* FocusIn and FocusOut *>
struct XcbFocusEvent
{
	char response_type;
	char detail;
	ushort sequence;
	uint event;
	char mode;
	char[3] pad0;
}

const char XCB_FOCUS_IN @local = 9;
const char XCB_FOCUS_OUT @local = 10;
const char XCB_CONFIGURE_NOTIFY @local = 22;
const char XCB_CLIENT_MESSAGE @local = 33;
const char XCB_PROP_MODE_REPLACE @local = 0;
const ushort XCB_WINDOW_CLASS_INPUT_OUTPUT @local = 1;
const uint XCB_CW_EVENT_MASK @local = 2048;
const uint XCB_CW_CURSOR @local = 16384;
const uint XCB_EVENT_MASK_KEY_PRESS @local = 1;
const uint XCB_EVENT_MASK_KEY_RELEASE @local = 2;
const uint XCB_EVENT_MASK_BUTTON_PRESS_ONLY @local = 4;
const uint XCB_EVENT_MASK_STRUCTURE_NOTIFY @local = 0x20000;
const uint XCB_EVENT_MASK_FOCUS_CHANGE @local = 0x200000;
const ushort XCB_CONFIG_WINDOW_X @local = 1;
const ushort XCB_CONFIG_WINDOW_Y @local = 2;
const ushort XCB_CONFIG_WINDOW_WIDTH @local = 4;
const ushort XCB_CONFIG_WINDOW_HEIGHT @local = 8;
<* the atoms every X server has from the start (Xatom.h) *>
const uint XCB_ATOM_ATOM @local = 4;
const uint XCB_ATOM_CARDINAL @local = 6;
const uint XCB_ATOM_STRING @local = 31;
const uint XCB_ATOM_WINDOW @local = 33;
const uint XCB_ATOM_WM_HINTS @local = 35;
const uint XCB_ATOM_WM_NAME @local = 39;
const uint XCB_ATOM_WM_NORMAL_HINTS @local = 40;
const uint XCB_ATOM_WM_SIZE_HINTS @local = 41;
const uint XCB_ATOM_WM_CLASS @local = 67;
const uint XCB_ATOM_WM_TRANSIENT_FOR @local = 68;

alias XcbGenerateIdFunction = fn uint(void* connection);
alias XcbCreateWindowFunction = fn XcbCookie(void* connection, char depth, uint window, uint parent, short x, short y,
	ushort width, ushort height, ushort border_width, ushort window_class, uint visual, uint value_mask, void* values);
alias XcbWindowFunction = fn XcbCookie(void* connection, uint window);
alias XcbConfigureWindowFunction = fn XcbCookie(void* connection, uint window, ushort value_mask, void* values);
alias XcbChangeWindowAttributesFunction = fn XcbCookie(void* connection, uint window, uint value_mask, void* values);
alias XcbChangePropertyFunction = fn XcbCookie(void* connection, char mode, uint window, uint property, uint type,
	char format, uint data_length, void* data);
alias XcbInternAtomFunction = fn XcbCookie(void* connection, char only_if_exists, ushort name_length, char* name);
alias XcbInternAtomReplyFunction = fn XcbInternAtomReply*(void* connection, XcbCookie cookie, XcbGenericError** error);
alias XcbTranslateCoordinatesFunction = fn XcbCookie(void* connection, uint source, uint target, short x, short y);
alias XcbTranslateCoordinatesReplyFunction = fn XcbTranslateCoordinatesReply*(void* connection, XcbCookie cookie, XcbGenericError** error);
alias XcbOpenFontFunction = fn XcbCookie(void* connection, uint font, ushort name_length, char* name);
alias XcbCreateGlyphCursorFunction = fn XcbCookie(void* connection, uint cursor, uint source_font, uint mask_font,
	ushort source_char, ushort mask_char, ushort fore_red, ushort fore_green, ushort fore_blue, ushort back_red,
	ushort back_green, ushort back_blue);

<* What making windows takes beyond the input's functions (loaded on the first window; none: no windows of their own). *>
struct XcbWindowFunctions
{
	bool loaded;
	bool tried;
	XcbGenerateIdFunction generate_id;
	XcbCreateWindowFunction create_window;
	XcbWindowFunction map_window;
	XcbWindowFunction destroy_window;
	XcbConfigureWindowFunction configure_window;
	XcbChangeWindowAttributesFunction change_window_attributes;
	XcbChangePropertyFunction change_property;
	XcbInternAtomFunction intern_atom;
	XcbInternAtomReplyFunction intern_atom_reply;
	XcbTranslateCoordinatesFunction translate_coordinates;
	XcbTranslateCoordinatesReplyFunction translate_coordinates_reply;
	XcbOpenFontFunction open_font;
	XcbCreateGlyphCursorFunction create_glyph_cursor;
}

XcbWindowFunctions xcb_windows @local;

fn bool load_xcb_window_functions() @local
{
	if (xcb_windows.tried) return xcb_windows.loaded;
	xcb_windows.tried = true;
	void* library = xcb.library;
	if (!library) return false;
	xcb_windows.loaded = @load_library_function(library, xcb_windows.generate_id, "xcb_generate_id")
		&& @load_library_function(library, xcb_windows.create_window, "xcb_create_window")
		&& @load_library_function(library, xcb_windows.map_window, "xcb_map_window")
		&& @load_library_function(library, xcb_windows.destroy_window, "xcb_destroy_window")
		&& @load_library_function(library, xcb_windows.configure_window, "xcb_configure_window")
		&& @load_library_function(library, xcb_windows.change_window_attributes, "xcb_change_window_attributes")
		&& @load_library_function(library, xcb_windows.change_property, "xcb_change_property")
		&& @load_library_function(library, xcb_windows.intern_atom, "xcb_intern_atom")
		&& @load_library_function(library, xcb_windows.intern_atom_reply, "xcb_intern_atom_reply")
		&& @load_library_function(library, xcb_windows.translate_coordinates, "xcb_translate_coordinates")
		&& @load_library_function(library, xcb_windows.translate_coordinates_reply, "xcb_translate_coordinates_reply")
		&& @load_library_function(library, xcb_windows.open_font, "xcb_open_font")
		&& @load_library_function(library, xcb_windows.create_glyph_cursor, "xcb_create_glyph_cursor");
	if (!xcb_windows.loaded) log_platform_line("this libxcb lacks what windows of their own need: the overlay's windows stay in the game window");
	return xcb_windows.loaded;
}

// ------------------------------------------------------------------------------------------------ the windows

<* One window of the overlay's own, for the egui viewport `viewport_id`. Render thread only. *>
struct X11OwnWindow
{
	ulong viewport_id;
	uint window;
	<* where it was last asked to be (desktop pixels) *>
	int wanted_x;
	int wanted_y;
	int wanted_width;
	int wanted_height;
	<* where its content is on the desktop, as the server last said (the asked place until then) *>
	int x;
	int y;
	int width;
	int height;
	<* what the user did in it since the last frame, pointer positions in desktop pixels *>
	List{InputEvent} events;
	bool close_requested;
	<* the window manager gave it the keyboard *>
	bool focused;
	<* asked for by this frame (place_own_window): one that isn't goes at the frame's end *>
	bool placed_this_frame;
	<* the cursor font glyph it shows *>
	ushort cursor_glyph;
	<* where the pointer was last pushed to it (desktop pixels), while pointer_known *>
	bool pointer_known;
	int last_pointer_x;
	int last_pointer_y;
}

List{X11OwnWindow*} x11_own_windows @local;

fn void start_x11_own_windows() @init @local
{
	x11_own_windows.init(mem);
}
<* The atoms the windows' properties need, interned on the first window. *>
struct X11OwnWindowAtoms @local
{
	bool known;
	uint wm_protocols;
	uint wm_delete_window;
	uint net_wm_name;
	uint utf8_string;
	uint net_wm_window_type;
	uint net_wm_window_type_utility;
	uint motif_wm_hints;
}
X11OwnWindowAtoms x11_atoms @local;
<* The window the pointer belongs to: null for the game window. It only changes while no button is held. *>
X11OwnWindow* x11_pointer_owner @private;
<* Where the game window's content starts on the desktop (from the last pointer read). *>
int x11_game_origin_x @private;
int x11_game_origin_y @private;
bool x11_game_origin_known @private;
<* How the game made its surface: the overlay's windows get the same kind (the instance has that extension on). *>
void* x11_game_xlib_display @private;
bool x11_game_uses_xcb_surface @private;
<* The cursor font and the cursors made from it so far (glyph -> cursor). *>
uint x11_cursor_font @local;
ushort[16] x11_cursor_glyphs @local;
uint[16] x11_cursors @local;
usz x11_cursor_count @local;

fn X11OwnWindow* x11_own_window_of(ulong viewport_id) @local
{
	foreach (own : x11_own_windows) if (own.viewport_id == viewport_id) return own;
	return null;
}

<* The window of the overlay's own with X window id `window`, null when it isn't one. *>
fn X11OwnWindow* x11_own_window_of_xid(uint window) @private
{
	if (window == 0) return null;
	foreach (own : x11_own_windows) if (own.window == window) return own;
	return null;
}

<*
 Where the pointer is in `own` (pixels from its top left corner, outside it too), as the X server sees it; false when
 the server can't say (the pointer is on another screen). Asked of the window itself, not worked out from desktop
 places: a compositor's X server (XWayland) may keep windows at desktop places that aren't where they show.
*>
fn bool x11_pointer_in_own_window(X11OwnWindow* own, int* x, int* y) @private
{
	XcbQueryPointerReply* pointer = xcb.query_pointer_reply(x11_connection, xcb.query_pointer(x11_connection, own.window), null);
	if (!pointer) return false;
	defer libc::free(pointer);
	if (!pointer.same_screen) return false;
	*x = pointer.win_x;
	*y = pointer.win_y;
	return true;
}

<* The window of the overlay's own the pointer is over (and where in it), null when none. *>
fn X11OwnWindow* x11_own_window_under_pointer(int* x, int* y) @private
{
	foreach (own : x11_own_windows)
	{
		int in_x;
		int in_y;
		if (!x11_pointer_in_own_window(own, &in_x, &in_y)) continue;
		if (in_x < 0 || in_y < 0 || in_x >= own.width || in_y >= own.height) continue;
		*x = in_x;
		*y = in_y;
		return own;
	}
	return null;
}

<* Does a window of the overlay's own have the keyboard? *>
fn bool x11_own_window_has_keyboard() @private
{
	foreach (own : x11_own_windows) if (own.focused) return true;
	return false;
}

fn uint intern_atom(String name) @local
{
	XcbInternAtomReply* reply = xcb_windows.intern_atom_reply(x11_connection,
		xcb_windows.intern_atom(x11_connection, 0, (ushort)name.len, name.ptr), null);
	if (!reply) return 0;
	defer libc::free(reply);
	return reply.atom;
}

fn void intern_own_window_atoms() @local
{
	if (x11_atoms.known) return;
	x11_atoms = {
		.known = true,
		.wm_protocols = intern_atom("WM_PROTOCOLS"),
		.wm_delete_window = intern_atom("WM_DELETE_WINDOW"),
		.net_wm_name = intern_atom("_NET_WM_NAME"),
		.utf8_string = intern_atom("UTF8_STRING"),
		.net_wm_window_type = intern_atom("_NET_WM_WINDOW_TYPE"),
		.net_wm_window_type_utility = intern_atom("_NET_WM_WINDOW_TYPE_UTILITY"),
		.motif_wm_hints = intern_atom("_MOTIF_WM_HINTS"),
	};
}

macro void set_property_32(uint window, uint property, uint type, uint[] values) @local
{
	xcb_windows.change_property(x11_connection, XCB_PROP_MODE_REPLACE, window, property, type, 32, (uint)values.len, values.ptr);
}

<* Where `window`'s content is on the desktop; false when the server can't say. *>
fn bool x11_desktop_origin_of(uint window, int* x, int* y) @private
{
	if (!x11_connection || !load_xcb_window_functions()) return false;
	XcbGetGeometryReply* geometry = xcb.get_geometry_reply(x11_connection, xcb.get_geometry(x11_connection, window), null);
	if (!geometry) return false;
	uint root = geometry.root;
	libc::free(geometry);
	XcbTranslateCoordinatesReply* reply = xcb_windows.translate_coordinates_reply(x11_connection,
		xcb_windows.translate_coordinates(x11_connection, window, root, 0, 0), null);
	if (!reply) return false;
	defer libc::free(reply);
	*x = reply.dst_x;
	*y = reply.dst_y;
	return true;
}

<* Makes the X window of `own` at its wanted place: borderless, a utility window of the game window's, off the
   taskbar, with the window manager's "close" as a message. *>
fn bool make_x11_own_window(X11OwnWindow* own, String title) @local
{
	if (!x11_connection || x11_attached_window == 0 || !load_xcb_window_functions()) return false;
	intern_own_window_atoms();
	XcbGetGeometryReply* geometry = xcb.get_geometry_reply(x11_connection, xcb.get_geometry(x11_connection, x11_attached_window), null);
	if (!geometry) return false;
	uint root = geometry.root;
	libc::free(geometry);

	uint window = xcb_windows.generate_id(x11_connection);
	uint[1] attributes = { XCB_EVENT_MASK_KEY_PRESS | XCB_EVENT_MASK_KEY_RELEASE | XCB_EVENT_MASK_BUTTON_PRESS_ONLY
		| XCB_EVENT_MASK_STRUCTURE_NOTIFY | XCB_EVENT_MASK_FOCUS_CHANGE };
	xcb_windows.create_window(x11_connection, 0, window, root, (short)own.wanted_x, (short)own.wanted_y,
		(ushort)own.wanted_width, (ushort)own.wanted_height, 0, XCB_WINDOW_CLASS_INPUT_OUTPUT, 0, XCB_CW_EVENT_MASK, &attributes);
	xcb_windows.change_property(x11_connection, XCB_PROP_MODE_REPLACE, window, XCB_ATOM_WM_NAME, XCB_ATOM_STRING, 8,
		(uint)title.len, title.ptr);
	if (x11_atoms.net_wm_name && x11_atoms.utf8_string)
	{
		xcb_windows.change_property(x11_connection, XCB_PROP_MODE_REPLACE, window, x11_atoms.net_wm_name,
			x11_atoms.utf8_string, 8, (uint)title.len, title.ptr);
	}
	String class_text = "goggles_overlay\0Goggles of Truth\0";
	xcb_windows.change_property(x11_connection, XCB_PROP_MODE_REPLACE, window, XCB_ATOM_WM_CLASS, XCB_ATOM_STRING, 8,
		(uint)class_text.len, class_text.ptr);
	set_property_32(window, XCB_ATOM_WM_TRANSIENT_FOR, XCB_ATOM_WINDOW, (uint[]){ x11_attached_window });
	if (x11_atoms.wm_protocols && x11_atoms.wm_delete_window)
	{
		set_property_32(window, x11_atoms.wm_protocols, XCB_ATOM_ATOM, (uint[]){ x11_atoms.wm_delete_window });
	}
	if (x11_atoms.net_wm_window_type && x11_atoms.net_wm_window_type_utility)
	{
		set_property_32(window, x11_atoms.net_wm_window_type, XCB_ATOM_ATOM, (uint[]){ x11_atoms.net_wm_window_type_utility });
	}
	// No _NET_WM_STATE_SKIP_TASKBAR: a utility window of the game's stays off the taskbar anyway, and WSLg's window
	// manager put a window that had it before it showed far off the desktop, where the pointer never reached it.
	// no title bar or border: flags = decorations, decorations = none
	if (x11_atoms.motif_wm_hints) set_property_32(window, x11_atoms.motif_wm_hints, x11_atoms.motif_wm_hints, (uint[]){ 2, 0, 0, 0, 0 });
	// the place and size are the program's (USPosition | USSize | PPosition | PSize), so the window manager keeps them
	uint[18] size_hints;
	size_hints[0] = 1 | 2 | 4 | 8;
	size_hints[1] = (uint)own.wanted_x;
	size_hints[2] = (uint)own.wanted_y;
	size_hints[3] = (uint)own.wanted_width;
	size_hints[4] = (uint)own.wanted_height;
	set_property_32(window, XCB_ATOM_WM_NORMAL_HINTS, XCB_ATOM_WM_SIZE_HINTS, &size_hints);
	// it takes the keyboard when clicked (InputHint, input = true)
	uint[9] wm_hints;
	wm_hints[0] = 1;
	wm_hints[1] = 1;
	set_property_32(window, XCB_ATOM_WM_HINTS, XCB_ATOM_WM_HINTS, &wm_hints);
	xcb_windows.map_window(x11_connection, window);
	// a window manager may place a new window its own way: this asks again for the program's place
	uint[4] place = { (uint)own.wanted_x, (uint)own.wanted_y, (uint)own.wanted_width, (uint)own.wanted_height };
	xcb_windows.configure_window(x11_connection, window,
		XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y | XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT, &place);
	xcb.flush(x11_connection);
	own.window = window;
	return true;
}

// -------------------------------------------------------------------------- linux_input.c3's own-window calls

<* Can windows leave the game window here: an X11 game window, and a libxcb that can make windows. *>
fn bool x11_supports_own_windows() @private
{
	return x11_connection && x11_attached_window != 0 && (x11_game_xlib_display || x11_game_uses_xcb_surface)
		&& load_xcb_window_functions();
}

<* place_own_window under X11 (see overlay_platform's list): the window record, as its handle. *>
fn void* x11_place_own_window(ulong viewport_id, int x, int y, int width, int height, String title) @private
{
	if (width < 1) width = 1;
	if (height < 1) height = 1;
	X11OwnWindow* own = x11_own_window_of(viewport_id);
	if (own)
	{
		own.placed_this_frame = true;
		if (own.wanted_x != x || own.wanted_y != y || own.wanted_width != width || own.wanted_height != height)
		{
			own.wanted_x = x;
			own.wanted_y = y;
			own.wanted_width = width;
			own.wanted_height = height;
			uint[4] place = { (uint)x, (uint)y, (uint)width, (uint)height };
			xcb_windows.configure_window(x11_connection, own.window,
				XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y | XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT, &place);
			xcb.flush(x11_connection);
		}
		return own;
	}
	own = mem::new(X11OwnWindow, { .viewport_id = viewport_id, .wanted_x = x, .wanted_y = y, .wanted_width = width,
		.wanted_height = height, .x = x, .y = y, .width = width, .height = height, .placed_this_frame = true });
	own.events.init(mem);
	if (!make_x11_own_window(own, title))
	{
		log_platform_line("a window of its own couldn't be made (no X connection, game window or libxcb functions)");
		own.events.free();
		free(own);
		return null;
	}
	x11_own_windows.push(own);
	return own;
}

fn void x11_take_own_window_events(ulong viewport_id, List{InputEvent}* into) @private
{
	X11OwnWindow* own = x11_own_window_of(viewport_id);
	if (!own) return;
	foreach (event : own.events) into.push(event);
	own.events.clear();
}

fn bool x11_take_own_window_close_request(ulong viewport_id) @private
{
	X11OwnWindow* own = x11_own_window_of(viewport_id);
	if (!own || !own.close_requested) return false;
	own.close_requested = false;
	return true;
}

fn bool x11_own_window_client_rect(ulong viewport_id, int* x, int* y, int* width, int* height) @private
{
	X11OwnWindow* own = x11_own_window_of(viewport_id);
	if (!own) return false;
	*x = own.x;
	*y = own.y;
	*width = own.width;
	*height = own.height;
	return true;
}

fn bool x11_own_window_focused(ulong viewport_id) @private
{
	X11OwnWindow* own = x11_own_window_of(viewport_id);
	return own && own.focused;
}

fn void destroy_x11_own_window_at(sz index) @local
{
	X11OwnWindow* own = x11_own_windows[index];
	x11_own_windows.remove_at(index);
	if (x11_pointer_owner == own) x11_pointer_owner = null;
	if (x11_connection && own.window)
	{
		xcb_windows.destroy_window(x11_connection, own.window);
		xcb.flush(x11_connection);
	}
	own.events.free();
	free(own);
}

fn void x11_destroy_own_window(ulong viewport_id) @private
{
	foreach (index, own : x11_own_windows)
	{
		if (own.viewport_id != viewport_id) continue;
		destroy_x11_own_window_at(index);
		return;
	}
}

fn void x11_forget_unplaced_own_windows() @private
{
	for (sz index = x11_own_windows.len(); index > 0; index--)
	{
		X11OwnWindow* own = x11_own_windows[index - 1];
		if (own.placed_this_frame)
		{
			own.placed_this_frame = false;
			continue;
		}
		destroy_x11_own_window_at(index - 1);
	}
}

<* Every window of the overlay's own goes (the game window changed, or the connection is closing). *>
fn void x11_destroy_all_own_windows() @private
{
	for (sz index = x11_own_windows.len(); index > 0; index--) destroy_x11_own_window_at(index - 1);
}

<* The cursor font glyph (X11's standard cursors) for the egui pointer `icon`. *>
fn ushort cursor_glyph_of(CursorIcon icon) @local
{
	switch (icon)
	{
		case TEXT:
		case VERTICAL_TEXT: return 152; // xterm
		case POINTING_HAND: return 60; // hand2
		case MOVE:
		case GRAB:
		case GRABBING:
		case ALL_SCROLL: return 52; // fleur
		case NO_DROP:
		case NOT_ALLOWED: return 0; // X_cursor
		case CROSSHAIR:
		case CELL: return 34; // crosshair
		case WAIT:
		case PROGRESS: return 150; // watch
		case RESIZE_HORIZONTAL:
		case RESIZE_EAST:
		case RESIZE_WEST:
		case RESIZE_COLUMN: return 108; // sb_h_double_arrow
		case RESIZE_VERTICAL:
		case RESIZE_NORTH:
		case RESIZE_SOUTH:
		case RESIZE_ROW: return 116; // sb_v_double_arrow
		case RESIZE_NORTH_WEST: return 134; // top_left_corner
		case RESIZE_SOUTH_EAST:
		case RESIZE_NW_SE: return 14; // bottom_right_corner
		case RESIZE_NORTH_EAST:
		case RESIZE_NE_SW: return 136; // top_right_corner
		case RESIZE_SOUTH_WEST: return 12; // bottom_left_corner
		default: return 68; // left_ptr
	}
}

<* The X cursor for cursor font glyph `glyph`, made the first time (0 when it can't be). *>
fn uint x11_cursor_of_glyph(ushort glyph) @local
{
	for (usz index = 0; index < x11_cursor_count; index++) if (x11_cursor_glyphs[index] == glyph) return x11_cursors[index];
	if (x11_cursor_count == x11_cursors.len) return 0;
	if (x11_cursor_font == 0)
	{
		x11_cursor_font = xcb_windows.generate_id(x11_connection);
		String font_name = "cursor";
		xcb_windows.open_font(x11_connection, x11_cursor_font, (ushort)font_name.len, font_name.ptr);
	}
	uint cursor = xcb_windows.generate_id(x11_connection);
	// black on white, the glyph's mask is the next glyph of the font
	xcb_windows.create_glyph_cursor(x11_connection, cursor, x11_cursor_font, x11_cursor_font, glyph, glyph + 1,
		0, 0, 0, 0xFFFF, 0xFFFF, 0xFFFF);
	x11_cursor_glyphs[x11_cursor_count] = glyph;
	x11_cursors[x11_cursor_count] = cursor;
	x11_cursor_count++;
	return cursor;
}

fn void x11_set_own_window_cursor(ulong viewport_id, CursorIcon icon) @private
{
	X11OwnWindow* own = x11_own_window_of(viewport_id);
	if (!own || !x11_connection) return;
	ushort glyph = cursor_glyph_of(icon);
	if (glyph == own.cursor_glyph && own.cursor_glyph != 0) return;
	uint cursor = x11_cursor_of_glyph(glyph);
	if (!cursor) return;
	own.cursor_glyph = glyph;
	uint[1] values = { cursor };
	xcb_windows.change_window_attributes(x11_connection, own.window, XCB_CW_CURSOR, &values);
	xcb.flush(x11_connection);
}

fn VkResult x11_create_own_window_surface(VkInstance instance, void* window, VkSurfaceKHR* surface) @private
{
	X11OwnWindow* own = window;
	if (!own || !own.window) return vk::ERROR_INITIALIZATION_FAILED;
	if (x11_game_xlib_display)
	{
		PfnCreateXlibSurfaceKHR create = (PfnCreateXlibSurfaceKHR)vulkan_layer::next_instance_function(instance, "vkCreateXlibSurfaceKHR");
		if (!create) return vk::ERROR_EXTENSION_NOT_PRESENT;
		VkXlibSurfaceCreateInfoKHR surface_info = {
			.s_type = vk::STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR,
			.display = x11_game_xlib_display,
			.window = (CULong)own.window,
		};
		return create(instance, &surface_info, null, surface);
	}
	PfnCreateXcbSurfaceKHR create = (PfnCreateXcbSurfaceKHR)vulkan_layer::next_instance_function(instance, "vkCreateXcbSurfaceKHR");
	if (!create) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkXcbSurfaceCreateInfoKHR surface_info = {
		.s_type = vk::STRUCTURE_TYPE_XCB_SURFACE_CREATE_INFO_KHR,
		.connection = x11_connection,
		.window = own.window,
	};
	return create(instance, &surface_info, null, surface);
}

// ------------------------------------------------------------------------------------- events (xcb_input.c3)

<*
 Takes an event on the overlay's connection that is about one of its own windows: where it is now, the keyboard
 coming or going, the window manager's "close", and its wheel and keys (into that window's events). `next` is the event
 after it (a held key's auto-repeat is a release and a press at the same moment). False when it isn't such an event.
*>
fn bool x11_take_own_window_event(XcbGenericEvent* event, XcbGenericEvent* next) @private
{
	if (x11_own_windows.len() == 0) return false;
	char type = event.response_type & 0x7f;
	switch (type)
	{
		case XCB_CONFIGURE_NOTIFY:
			XcbConfigureNotifyEvent* configure = (XcbConfigureNotifyEvent*)event;
			X11OwnWindow* own = x11_own_window_of_xid(configure.window);
			if (!own) return false;
			own.width = configure.width;
			own.height = configure.height;
			// a window manager's own (sent) event has the place on the desktop; the server's has it in the parent (a
			// window manager's frame), so the desktop place is asked for
			int x = configure.x;
			int y = configure.y;
			if ((event.response_type & 0x80) || x11_desktop_origin_of(own.window, &x, &y))
			{
				own.x = x;
				own.y = y;
			}
			return true;
		case XCB_FOCUS_IN:
		case XCB_FOCUS_OUT:
			X11OwnWindow* own = x11_own_window_of_xid(((XcbFocusEvent*)event).event);
			if (!own) return false;
			own.focused = type == XCB_FOCUS_IN;
			List{InputEvent}* saved = redirected_events;
			redirected_events = &own.events;
			push_event({ .kind = FOCUS, .focused = own.focused });
			redirected_events = saved;
			return true;
		case XCB_CLIENT_MESSAGE:
			XcbClientMessageEvent* message = (XcbClientMessageEvent*)event;
			X11OwnWindow* own = x11_own_window_of_xid(message.window);
			if (!own) return false;
			if (message.type == x11_atoms.wm_protocols && message.data[0] == x11_atoms.wm_delete_window) own.close_requested = true;
			return true;
		case XCB_KEY_PRESS:
		case XCB_KEY_RELEASE:
		case XCB_BUTTON_PRESS:
			XcbInputEvent* input = (XcbInputEvent*)event;
			X11OwnWindow* own = x11_own_window_of_xid(input.event);
			if (!own) return false;
			List{InputEvent}* saved = redirected_events;
			redirected_events = &own.events;
			if (type == XCB_BUTTON_PRESS)
			{
				take_button_press(input);
			}
			else
			{
				bool is_repeat;
				if (type == XCB_KEY_RELEASE && is_key_event(next, XCB_KEY_PRESS))
				{
					XcbInputEvent* next_input = (XcbInputEvent*)next;
					is_repeat = next_input.detail == input.detail && next_input.time == input.time;
				}
				take_key_event(input, type == XCB_KEY_PRESS, is_repeat);
			}
			redirected_events = saved;
			return true;
		default:
			return false;
	}
}

<* Pushes the pointer's moves and buttons over (or held in) one of the overlay's own windows, read this frame: `x`,
   `y` in the window (pixels from its corner; desktop pixels go to egui) and the buttons `button_mask` (last frame's
   `last_button_mask`). *>
fn void x11_push_own_window_pointer(X11OwnWindow* own, int in_x, int in_y, ushort button_mask, ushort last_button_mask) @private
{
	int x = own.x + in_x;
	int y = own.y + in_y;
	List{InputEvent}* saved = redirected_events;
	redirected_events = &own.events;
	defer redirected_events = saved;
	if (!own.pointer_known || x != own.last_pointer_x || y != own.last_pointer_y) push_pointer_moved((float)x, (float)y);
	own.pointer_known = true;
	own.last_pointer_x = x;
	own.last_pointer_y = y;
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

<* The pointer left one of the overlay's own windows (it went to another, or to the game window). *>
fn void x11_push_own_window_pointer_gone(X11OwnWindow* own) @private
{
	own.pointer_known = false;
	List{InputEvent}* saved = redirected_events;
	redirected_events = &own.events;
	push_event({ .kind = POINTER_GONE });
	redirected_events = saved;
}
