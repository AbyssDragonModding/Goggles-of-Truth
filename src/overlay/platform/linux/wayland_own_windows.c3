<*
 The overlay's windows of their own under a native Wayland game: an overlay window dragged past the game window's edge
 becomes an xdg_toplevel of the overlay's own (as wayland_input.cpp made them for ImGui's viewports).

 They are made on the game's connection, from the wl_compositor and xdg_wm_base the overlay binds on its own registry,
 so their events land in the overlay's own queue and are read in wayland_poll on the render thread, like its input.

 Wayland gives a client no place on the desktop: it can't put its windows anywhere or learn where they are. So
 egui_dock runs with `native_windows_placed_by_system` (overlay_platform::own_windows_placed_by_system):
 - the compositor places a new window; egui only learns its size (the toplevel's configure);
 - egui asks to move a window (a drag on its background or tab bar, or a window just torn off the game window, while
   the button is still down: ViewportCommand START_DRAG) or to resize it (a press on an edge grip: BEGIN_RESIZE), and
   the compositor does it (xdg_toplevel.move / resize, with the serial of the latest button press). The compositor then
   holds the pointer and swallows the button's release, so the release is told to egui at once;
 - closing a window from the desktop (its close button, Alt+F4) puts it back into the game window.
 Nothing is drawn into a window before the compositor's first configure (the protocol forbids it), so the window goes
 to the painter only from then on, and a move asked for before it was ever drawn waits for that.

 The game gets the pointer's and keyboard's events on these windows too (every wl_pointer and wl_keyboard of a client
 gets them), with a surface it didn't make, which games' toolkits (SDL, GLFW) ignore.

 The pointer's picture over them comes from the cursor theme through libwayland-cursor (when the system has it).
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & LINUX);

import goggles::overlay::vk;
import goggles::overlay::vulkan_layer;
import goggles::xdg_shell;
import egui;
import libc;
import std::collections::list;
import std::math;
import std::os::env;

const uint WL_COMPOSITOR_CREATE_SURFACE @local = 0;
const uint WL_SURFACE_DESTROY @local = 0;
const uint WL_SURFACE_ATTACH @local = 1;
const uint WL_SURFACE_DAMAGE @local = 2;
const uint WL_SURFACE_COMMIT @local = 6;
const uint WL_POINTER_SET_CURSOR @local = 0;
const uint WANTED_COMPOSITOR_VERSION @local = 4;
<* the smallest window the compositor may make it (egui_dock keeps them bigger anyway) *>
const int MIN_OWN_WINDOW_WIDTH @local = 64;
const int MIN_OWN_WINDOW_HEIGHT @local = 32;

// ------------------------------------------------------------------------------------- libwayland-cursor, by hand

<* libwayland-cursor's `struct wl_cursor_image` *>
struct WlCursorImage @local
{
	uint width;
	uint height;
	uint hotspot_x;
	uint hotspot_y;
	uint delay;
}

<* libwayland-cursor's `struct wl_cursor` *>
struct WlCursor @local
{
	uint image_count;
	WlCursorImage** images;
	ZString name;
}

alias WlCursorThemeLoadFunction = fn void*(ZString name, CInt size, void* shm);
alias WlCursorThemeDestroyFunction = fn void(void* theme);
alias WlCursorThemeGetCursorFunction = fn WlCursor*(void* theme, ZString name);
alias WlCursorImageGetBufferFunction = fn void*(WlCursorImage* image);

struct WaylandCursorFunctions @local
{
	WlCursorThemeLoadFunction theme_load;
	WlCursorThemeDestroyFunction theme_destroy;
	WlCursorThemeGetCursorFunction theme_get_cursor;
	WlCursorImageGetBufferFunction image_get_buffer;
}

WaylandCursorFunctions wl_cursor @local;
bool wl_cursor_loaded @local;

// ----------------------------------------------------------------------------------------------- the state

struct WaylandOwnWindow
{
	ulong viewport_id;
	void* surface;
	void* xdg_surface;
	void* toplevel;
	<* the compositor configured it (acknowledged): only then may Vulkan attach pictures to it *>
	bool configured;
	<* its size in pixels (surface units: windows of their own are drawn pixel for pixel) *>
	int width;
	int height;
	<* a size the compositor asked for in a configure not acknowledged yet (0 x 0: none, the size is the overlay's) *>
	int pending_width;
	int pending_height;
	<* what the user did in it since the last frame, pointer positions in its own pixels *>
	List{InputEvent} events;
	bool close_requested;
	<* the compositor gave it the keyboard *>
	bool focused;
	<* asked for by this frame (place_own_window): one that isn't goes at the frame's end *>
	bool placed_this_frame;
	<* frames it went to the painter in: once drawn it is mapped (shown), and the compositor can move it *>
	uint frames_drawn;
	<* egui asked the compositor to move it (START_DRAG) or resize it (BEGIN_RESIZE, from `resize_edges`), not done yet *>
	bool move_wanted;
	bool resize_wanted;
	uint resize_edges;
	<* where the pointer was last in it *>
	float pointer_x;
	float pointer_y;
	<* the pointer picture egui wants over it *>
	CursorIcon cursor_icon;
}

List{WaylandOwnWindow*} wayland_own_windows @local;

fn void start_wayland_own_windows() @init @local
{
	wayland_own_windows.init(mem);
}

<* What makes them, bound on the overlay's registry (null until the compositor announced them). *>
void* wayland_compositor @local;
void* wayland_wm_base @local;
void* wayland_shm @local;
<* libwayland-client's interface tables these need (null when it has none) *>
void* wl_compositor_interface @local;
void* wl_surface_interface @local;
void* wl_shm_interface @local;
bool own_window_interfaces_loaded @local;

<* The window the pointer is on (null: the game window, or none of the overlay's) and the one with the keyboard. *>
WaylandOwnWindow* wayland_pointer_window @private;
WaylandOwnWindow* wayland_keyboard_window @private;
<* The pointer's latest press (xdg_toplevel.move and resize start from it), whether the primary button is still held
   as far as egui knows, and where that press was: on a window of the overlay's own, or on the game window. *>
uint wayland_last_press_serial @local;
bool wayland_primary_held @local;
WaylandOwnWindow* wayland_press_window @local;
bool wayland_press_on_game @local;
<* The serial of the pointer's latest enter on a window of the overlay's own (wl_pointer.set_cursor needs it). *>
uint wayland_pointer_enter_serial @local;
<* The pointer pictures: the cursor theme, the surface that shows them and the picture now shown there. *>
void* wayland_cursor_theme @local;
void* wayland_cursor_surface @local;
ZString wayland_cursor_shown @local;

// ------------------------------------------------------------------------------------- start, stop

<* The extra interfaces of libwayland-client (`library`), and libwayland-cursor when the system has it. *>
fn void load_wayland_own_window_functions(void* library) @private
{
	own_window_interfaces_loaded = @load_library_function(library, wl_compositor_interface, "wl_compositor_interface")
		&& @load_library_function(library, wl_surface_interface, "wl_surface_interface");
	if (!own_window_interfaces_loaded)
	{
		log_platform_line("libwayland-client has no wl_compositor_interface: the overlay's windows stay inside the game window");
		return;
	}
	xdg_shell::fill_core_types(wl_surface_interface, wl.seat_interface);
	void* cursor_library = libc::dlopen("libwayland-cursor.so.0", libc::RTLD_NOW | libc::RTLD_LOCAL);
	wl_cursor_loaded = cursor_library
		&& @load_library_function(library, wl_shm_interface, "wl_shm_interface")
		&& @load_library_function(cursor_library, wl_cursor.theme_load, "wl_cursor_theme_load")
		&& @load_library_function(cursor_library, wl_cursor.theme_destroy, "wl_cursor_theme_destroy")
		&& @load_library_function(cursor_library, wl_cursor.theme_get_cursor, "wl_cursor_theme_get_cursor")
		&& @load_library_function(cursor_library, wl_cursor.image_get_buffer, "wl_cursor_image_get_buffer");
	if (!wl_cursor_loaded) log_platform_line("libwayland-cursor.so.0 couldn't be loaded: the overlay's own windows show the pointer as the system left it");
}

fn void on_wm_base_ping(void* data, void* wm_base, uint serial) @local
{
	wl.marshal_flags(wm_base, xdg_shell::XDG_WM_BASE_PONG, null, proxy_version(wm_base), 0, serial);
}

xdg_shell::WmBaseListener wm_base_listener @local = { (void*)&on_wm_base_ping };

<* A global the overlay's registry announced: true if it is one the windows of its own need (bound here). *>
fn bool wayland_own_windows_take_global(void* registry, uint name, String interface_name, uint version) @private
{
	if (!own_window_interfaces_loaded) return false;
	switch (interface_name)
	{
		case "wl_compositor":
			if (wayland_compositor) return true;
			uint bind_version = version < WANTED_COMPOSITOR_VERSION ? version : WANTED_COMPOSITOR_VERSION;
			wayland_compositor = wl.marshal_flags(registry, WL_REGISTRY_BIND_OPCODE, wl_compositor_interface, bind_version, 0,
				name, (ZString)"wl_compositor", bind_version, (void*)null);
			return true;
		case "xdg_wm_base":
			if (wayland_wm_base) return true;
			uint bind_version = version < xdg_shell::XDG_SHELL_VERSION ? version : xdg_shell::XDG_SHELL_VERSION;
			wayland_wm_base = wl.marshal_flags(registry, WL_REGISTRY_BIND_OPCODE, &xdg_shell::xdg_wm_base_interface, bind_version, 0,
				name, (ZString)"xdg_wm_base", bind_version, (void*)null);
			if (wayland_wm_base) wl.proxy_add_listener(wayland_wm_base, &wm_base_listener, null);
			return true;
		case "wl_shm":
			if (wayland_shm || !wl_cursor_loaded) return true;
			wayland_shm = wl.marshal_flags(registry, WL_REGISTRY_BIND_OPCODE, wl_shm_interface, 1, 0,
				name, (ZString)"wl_shm", 1u, (void*)null);
			return true;
		default:
			return false;
	}
}

<* Everything of the windows of their own goes (the connection's input stops). *>
fn void stop_wayland_own_windows() @private
{
	wayland_destroy_all_own_windows();
	if (wayland_cursor_surface) wl.marshal_flags(wayland_cursor_surface, WL_SURFACE_DESTROY, null, proxy_version(wayland_cursor_surface), WL_MARSHAL_FLAG_DESTROY);
	if (wayland_cursor_theme) wl_cursor.theme_destroy(wayland_cursor_theme);
	if (wayland_shm) wl.proxy_destroy(wayland_shm);
	if (wayland_wm_base) wl.marshal_flags(wayland_wm_base, xdg_shell::XDG_WM_BASE_DESTROY, null, proxy_version(wayland_wm_base), WL_MARSHAL_FLAG_DESTROY);
	if (wayland_compositor) wl.proxy_destroy(wayland_compositor);
	wayland_cursor_surface = null;
	wayland_cursor_theme = null;
	wayland_cursor_shown = null;
	wayland_shm = null;
	wayland_wm_base = null;
	wayland_compositor = null;
	wayland_primary_held = false;
	wayland_press_window = null;
	wayland_press_on_game = false;
}

// ------------------------------------------------------------------------------------- the windows

fn WaylandOwnWindow* wayland_own_window_of(ulong viewport_id) @local
{
	foreach (own : wayland_own_windows) if (own.viewport_id == viewport_id) return own;
	return null;
}

fn WaylandOwnWindow* wayland_own_window_of_surface(void* surface) @private
{
	if (!surface) return null;
	foreach (own : wayland_own_windows) if (own.surface == surface) return own;
	return null;
}

<* Runs the body with push_event filling `own`'s events instead of the game window's. *>
macro @into_own_window(WaylandOwnWindow* own; @body()) @local
{
	List{InputEvent}* saved = redirected_events;
	redirected_events = &own.events;
	@body();
	redirected_events = saved;
}

fn void on_toplevel_configure(void* data, void* toplevel, int width, int height, void* states) @local
{
	WaylandOwnWindow* own = data;
	// 0 x 0: the size is the client's to choose (it keeps its own)
	own.pending_width = width;
	own.pending_height = height;
}

fn void on_toplevel_close(void* data, void* toplevel) @local
{
	WaylandOwnWindow* own = data;
	own.close_requested = true;
}

xdg_shell::XdgToplevelListener toplevel_listener @local = { (void*)&on_toplevel_configure, (void*)&on_toplevel_close };

fn void on_xdg_surface_configure(void* data, void* xdg_surface, uint serial) @local
{
	WaylandOwnWindow* own = data;
	wl.marshal_flags(xdg_surface, xdg_shell::XDG_SURFACE_ACK_CONFIGURE, null, proxy_version(xdg_surface), 0, serial);
	own.configured = true;
	// a size the compositor chose (a resize by the player, a tiled window): egui lays the window out at it next frame
	if (own.pending_width > 0 && own.pending_height > 0)
	{
		own.width = own.pending_width;
		own.height = own.pending_height;
	}
	own.pending_width = 0;
	own.pending_height = 0;
}

xdg_shell::XdgSurfaceListener xdg_surface_listener @local = { (void*)&on_xdg_surface_configure };

<* The surface and its window role; the first commit, with no picture, asks the compositor for the first configure. *>
fn bool make_wayland_own_window(WaylandOwnWindow* own, String title) @local
{
	if (!wayland_compositor || !wayland_wm_base) return false;
	own.surface = wl.marshal_flags(wayland_compositor, WL_COMPOSITOR_CREATE_SURFACE, wl_surface_interface,
		proxy_version(wayland_compositor), 0, (void*)null);
	if (!own.surface) return false;
	own.xdg_surface = wl.marshal_flags(wayland_wm_base, xdg_shell::XDG_WM_BASE_GET_XDG_SURFACE, &xdg_shell::xdg_surface_interface,
		proxy_version(wayland_wm_base), 0, (void*)null, own.surface);
	if (!own.xdg_surface)
	{
		wl.marshal_flags(own.surface, WL_SURFACE_DESTROY, null, proxy_version(own.surface), WL_MARSHAL_FLAG_DESTROY);
		own.surface = null;
		return false;
	}
	wl.proxy_add_listener(own.xdg_surface, &xdg_surface_listener, own);
	own.toplevel = wl.marshal_flags(own.xdg_surface, xdg_shell::XDG_SURFACE_GET_TOPLEVEL, &xdg_shell::xdg_toplevel_interface,
		proxy_version(own.xdg_surface), 0, (void*)null);
	if (own.toplevel)
	{
		wl.proxy_add_listener(own.toplevel, &toplevel_listener, own);
		uint version = proxy_version(own.toplevel);
		@pool()
		{
			wl.marshal_flags(own.toplevel, xdg_shell::XDG_TOPLEVEL_SET_APP_ID, null, version, 0, (ZString)"goggles-of-truth-overlay");
			wl.marshal_flags(own.toplevel, xdg_shell::XDG_TOPLEVEL_SET_TITLE, null, version, 0, title.zstr_tcopy());
		};
		wl.marshal_flags(own.toplevel, xdg_shell::XDG_TOPLEVEL_SET_MIN_SIZE, null, version, 0, MIN_OWN_WINDOW_WIDTH, MIN_OWN_WINDOW_HEIGHT);
	}
	wl.marshal_flags(own.surface, WL_SURFACE_COMMIT, null, proxy_version(own.surface), 0);
	wl.display_flush(wayland.display);
	return true;
}

<* Frames that asked for a window before the compositor announced wl_compositor and xdg_wm_base (one log line after a
   while: a compositor without them keeps the windows from showing). *>
uint frames_waiting_for_globals @local;

<*
 From the start of the input on: the overlay's registry hears of wl_compositor and xdg_wm_base only at the first
 dispatch, a frame or more later. egui_dock would show a saved window of its own inside the game window until then
 (waiting there to go native since egui.c3l 3356eb5; before it, put back for good); saying yes at once keeps it out
 of the game. Until the globals come wayland_place_own_window makes nothing.
*>
fn bool wayland_supports_own_windows() @private => own_window_interfaces_loaded && wayland.registry != null;

<*
 The window of `viewport_id`, made the first time (`width` x `height` pixels; the compositor chooses its place, so `x`
 and `y` aren't used). Returns its wl_surface once the compositor configured it (null until then: nothing may be drawn
 into it yet). A move or resize egui asked for before it was ever drawn starts here, once it has been.
*>
fn void* wayland_place_own_window(ulong viewport_id, int width, int height, String title) @private
{
	WaylandOwnWindow* own = wayland_own_window_of(viewport_id);
	if (!own && (!wayland_compositor || !wayland_wm_base))
	{
		if (++frames_waiting_for_globals == 300) log_platform_line("the compositor has no wl_compositor or xdg_wm_base: the overlay's windows of their own can't be shown");
		return null;
	}
	if (!own)
	{
		own = mem::new(WaylandOwnWindow, { .viewport_id = viewport_id, .width = math::max(width, 1), .height = math::max(height, 1) });
		own.events.init(mem);
		if (!make_wayland_own_window(own, title))
		{
			log_platform_line("a window of its own couldn't be made (no wl_compositor or xdg_wm_base)");
			own.events.free();
			free(own);
			return null;
		}
		wayland_own_windows.push(own);
	}
	own.placed_this_frame = true;
	start_system_drag_if_wanted(own);
	if (!own.configured) return null;
	own.frames_drawn++;
	return own.surface;
}

fn void wayland_take_own_window_events(ulong viewport_id, List{InputEvent}* into) @private
{
	WaylandOwnWindow* own = wayland_own_window_of(viewport_id);
	if (!own) return;
	foreach (event : own.events) into.push(event);
	own.events.clear();
}

fn bool wayland_take_own_window_close_request(ulong viewport_id) @private
{
	WaylandOwnWindow* own = wayland_own_window_of(viewport_id);
	if (!own || !own.close_requested) return false;
	own.close_requested = false;
	return true;
}

<* Its size; its place is unknown on Wayland (0, 0: own_windows_placed_by_system tells egui so). *>
fn bool wayland_own_window_client_rect(ulong viewport_id, int* x, int* y, int* width, int* height) @private
{
	WaylandOwnWindow* own = wayland_own_window_of(viewport_id);
	if (!own) return false;
	*x = 0;
	*y = 0;
	*width = own.width;
	*height = own.height;
	return true;
}

fn bool wayland_own_window_focused(ulong viewport_id) @private
{
	WaylandOwnWindow* own = wayland_own_window_of(viewport_id);
	return own && own.focused;
}

<* The role first, then the xdg_surface, then the surface (the order xdg-shell requires). The layer destroyed its Vulkan
   surface on it first (own_window_frames.c3). *>
fn void destroy_wayland_own_window_at(sz index) @local
{
	WaylandOwnWindow* own = wayland_own_windows[index];
	wayland_own_windows.remove_at(index);
	if (wayland_pointer_window == own) wayland_pointer_window = null;
	if (wayland_keyboard_window == own) wayland_keyboard_window = null;
	if (wayland_press_window == own) wayland_press_window = null;
	if (own.toplevel) wl.marshal_flags(own.toplevel, xdg_shell::XDG_TOPLEVEL_DESTROY, null, proxy_version(own.toplevel), WL_MARSHAL_FLAG_DESTROY);
	if (own.xdg_surface) wl.marshal_flags(own.xdg_surface, xdg_shell::XDG_SURFACE_DESTROY, null, proxy_version(own.xdg_surface), WL_MARSHAL_FLAG_DESTROY);
	if (own.surface) wl.marshal_flags(own.surface, WL_SURFACE_DESTROY, null, proxy_version(own.surface), WL_MARSHAL_FLAG_DESTROY);
	if (wayland.display) wl.display_flush(wayland.display);
	own.events.free();
	free(own);
}

fn void wayland_destroy_own_window(ulong viewport_id) @private
{
	foreach (index, own : wayland_own_windows)
	{
		if (own.viewport_id != viewport_id) continue;
		destroy_wayland_own_window_at((sz)index);
		return;
	}
}

fn void wayland_forget_unplaced_own_windows() @private
{
	for (sz index = wayland_own_windows.len(); index > 0; index--)
	{
		WaylandOwnWindow* own = wayland_own_windows[index - 1];
		if (own.placed_this_frame)
		{
			own.placed_this_frame = false;
			continue;
		}
		destroy_wayland_own_window_at(index - 1);
	}
}

fn void wayland_destroy_all_own_windows() @private
{
	for (sz index = wayland_own_windows.len(); index > 0; index--) destroy_wayland_own_window_at(index - 1);
}

fn VkResult wayland_create_own_window_surface(VkInstance instance, void* window, VkSurfaceKHR* surface) @private
{
	PfnCreateWaylandSurfaceKHR create = (PfnCreateWaylandSurfaceKHR)vulkan_layer::next_instance_function(instance, "vkCreateWaylandSurfaceKHR");
	if (!create || !wayland.display) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkWaylandSurfaceCreateInfoKHR info = { .s_type = vk::STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR, .display = wayland.display, .surface = window };
	return create(instance, &info, null, surface);
}

// ------------------------------------------------------------------------------------- moves and resizes

fn uint resize_edges_of(ResizeDirection direction) @local
{
	switch (direction)
	{
		case NORTH: return xdg_shell::RESIZE_EDGE_TOP;
		case SOUTH: return xdg_shell::RESIZE_EDGE_BOTTOM;
		case EAST: return xdg_shell::RESIZE_EDGE_RIGHT;
		case WEST: return xdg_shell::RESIZE_EDGE_LEFT;
		case NORTH_EAST: return xdg_shell::RESIZE_EDGE_TOP_RIGHT;
		case SOUTH_EAST: return xdg_shell::RESIZE_EDGE_BOTTOM_RIGHT;
		case NORTH_WEST: return xdg_shell::RESIZE_EDGE_TOP_LEFT;
		case SOUTH_WEST: return xdg_shell::RESIZE_EDGE_BOTTOM_LEFT;
	}
}

<* egui asked the compositor to move the window (START_DRAG). *>
fn void wayland_start_own_window_move(ulong viewport_id) @private
{
	WaylandOwnWindow* own = wayland_own_window_of(viewport_id);
	if (!own) return;
	own.move_wanted = true;
	own.resize_wanted = false;
	start_system_drag_if_wanted(own);
}

<* egui asked the compositor to resize the window from an edge or corner (BEGIN_RESIZE). *>
fn void wayland_start_own_window_resize(ulong viewport_id, ResizeDirection direction) @private
{
	WaylandOwnWindow* own = wayland_own_window_of(viewport_id);
	if (!own) return;
	own.resize_wanted = true;
	own.move_wanted = false;
	own.resize_edges = resize_edges_of(direction);
	start_system_drag_if_wanted(own);
}

<*
 Hands a wanted move or resize to the compositor once the window has been drawn (an unmapped window can't be moved),
 while the button that started it is still down (it has to be the press the request names). The compositor then holds
 the pointer and swallows the release: egui is told now that the button went up, where it was pressed.
*>
fn void start_system_drag_if_wanted(WaylandOwnWindow* own) @local
{
	if (!own.move_wanted && !own.resize_wanted) return;
	if (!wayland_primary_held || !wayland.seat || !own.toplevel)
	{
		own.move_wanted = false;
		own.resize_wanted = false;
		return;
	}
	if (own.frames_drawn == 0) return;
	uint version = proxy_version(own.toplevel);
	if (own.move_wanted)
	{
		wl.marshal_flags(own.toplevel, xdg_shell::XDG_TOPLEVEL_MOVE, null, version, 0, wayland.seat, wayland_last_press_serial);
	}
	else
	{
		wl.marshal_flags(own.toplevel, xdg_shell::XDG_TOPLEVEL_RESIZE, null, version, 0, wayland.seat, wayland_last_press_serial, own.resize_edges);
	}
	wl.display_flush(wayland.display);
	own.move_wanted = false;
	own.resize_wanted = false;
	release_primary_where_pressed();
}

<* The primary button's release, told to whichever window had its press (the compositor keeps the real one). *>
fn void release_primary_where_pressed() @local
{
	wayland_primary_held = false;
	if (wayland_press_window)
	{
		WaylandOwnWindow* own = wayland_press_window;
		@into_own_window(own) { push_pointer_button(own.pointer_x, own.pointer_y, PRIMARY, false, wayland_modifiers()); };
	}
	else if (wayland_press_on_game && is_overlay_shown())
	{
		push_pointer_button(wayland.pointer_x, wayland.pointer_y, PRIMARY, false, wayland_modifiers());
	}
	wayland_press_window = null;
	wayland_press_on_game = false;
}

// ------------------------------------------------------------------------------------- input (wayland_input.c3)

<* A button press or release anywhere on the client's surfaces (before it is routed): the serial a move needs, and
   where the primary button went down. *>
fn void wayland_note_button(uint serial, PointerButton button, bool pressed, bool on_game) @private
{
	if (pressed) wayland_last_press_serial = serial;
	if (button != PRIMARY) return;
	wayland_primary_held = pressed;
	wayland_press_window = pressed ? wayland_pointer_window : null;
	wayland_press_on_game = pressed && !wayland_pointer_window && on_game;
}

fn void wayland_pointer_entered_own_window(WaylandOwnWindow* own, uint serial, float x, float y) @private
{
	wayland_pointer_window = own;
	wayland_pointer_enter_serial = serial;
	// a new enter: the compositor forgot the picture shown before
	wayland_cursor_shown = null;
	show_wayland_cursor(own.cursor_icon);
	wayland_pointer_moved_in_own_window(x, y);
}

<* True if `surface` is the window of the overlay's own the pointer left. *>
fn bool wayland_pointer_left_own_window(void* surface) @private
{
	WaylandOwnWindow* own = wayland_pointer_window;
	if (!own || own.surface != surface) return false;
	wayland_pointer_window = null;
	@into_own_window(own) { push_event({ .kind = POINTER_GONE }); };
	return true;
}

fn void wayland_pointer_moved_in_own_window(float x, float y) @private
{
	WaylandOwnWindow* own = wayland_pointer_window;
	if (!own) return;
	own.pointer_x = x;
	own.pointer_y = y;
	@into_own_window(own) { push_pointer_moved(x, y); };
}

fn void wayland_button_in_own_window(PointerButton button, bool pressed) @private
{
	WaylandOwnWindow* own = wayland_pointer_window;
	if (!own) return;
	@into_own_window(own) { push_pointer_button(own.pointer_x, own.pointer_y, button, pressed, wayland_modifiers()); };
}

fn void wayland_wheel_in_own_window(float lines_x, float lines_y) @private
{
	WaylandOwnWindow* own = wayland_pointer_window;
	if (!own) return;
	@into_own_window(own) { push_wheel(lines_x, lines_y, wayland_modifiers()); };
}

<* True if the keyboard went to a window of the overlay's own. *>
fn bool wayland_keyboard_entered_own_window(void* surface) @private
{
	WaylandOwnWindow* own = wayland_own_window_of_surface(surface);
	if (!own) return false;
	wayland_keyboard_window = own;
	own.focused = true;
	@into_own_window(own) { push_event({ .kind = FOCUS, .focused = true }); };
	return true;
}

<* True if the keyboard left a window of the overlay's own. *>
fn bool wayland_keyboard_left_own_window(void* surface) @private
{
	WaylandOwnWindow* own = wayland_keyboard_window;
	if (!own || own.surface != surface) return false;
	wayland_keyboard_window = null;
	own.focused = false;
	@into_own_window(own) { push_event({ .kind = FOCUS, .focused = false }); };
	return true;
}

<* Runs the body with push_event filling the events of the window with the keyboard, if one of the overlay's own has it. *>
macro @into_keyboard_window(; @body()) @private
{
	if (wayland_keyboard_window)
	{
		@into_own_window(wayland_keyboard_window) { @body(); };
	}
	else
	{
		@body();
	}
}

// ------------------------------------------------------------------------------------- the pointer's picture

fn ZString cursor_name_of(CursorIcon icon) @local
{
	switch (icon)
	{
		case TEXT:
		case VERTICAL_TEXT: return "xterm";
		case POINTING_HAND: return "hand2";
		case MOVE:
		case GRAB:
		case GRABBING:
		case ALL_SCROLL: return "fleur";
		case NO_DROP:
		case NOT_ALLOWED: return "X_cursor";
		case CROSSHAIR:
		case CELL: return "crosshair";
		case WAIT:
		case PROGRESS: return "watch";
		case RESIZE_HORIZONTAL:
		case RESIZE_EAST:
		case RESIZE_WEST:
		case RESIZE_COLUMN: return "sb_h_double_arrow";
		case RESIZE_VERTICAL:
		case RESIZE_NORTH:
		case RESIZE_SOUTH:
		case RESIZE_ROW: return "sb_v_double_arrow";
		case RESIZE_NORTH_WEST: return "top_left_corner";
		case RESIZE_SOUTH_EAST:
		case RESIZE_NW_SE: return "bottom_right_corner";
		case RESIZE_NORTH_EAST:
		case RESIZE_NE_SW: return "top_right_corner";
		case RESIZE_SOUTH_WEST: return "bottom_left_corner";
		default: return "left_ptr";
	}
}

<* The cursor theme (XCURSOR_THEME and XCURSOR_SIZE, as toolkits read them), loaded the first time. *>
fn bool load_wayland_cursor_theme() @local
{
	if (wayland_cursor_theme) return true;
	if (!wl_cursor_loaded || !wayland_shm || !wayland_compositor) return false;
	int size = 24;
	@pool()
	{
		ZString theme_name = null;
		String? name = env::tget_var("XCURSOR_THEME");
		if (try name) theme_name = name.zstr_tcopy();
		String? size_text = env::tget_var("XCURSOR_SIZE");
		if (try size_text)
		{
			int? value = size_text.trim().to_int();
			if (try value && value >= 8 && value <= 256) size = value;
		}
		wayland_cursor_theme = wl_cursor.theme_load(theme_name, size, wayland_shm);
	};
	if (!wayland_cursor_theme) return false;
	wayland_cursor_surface = wl.marshal_flags(wayland_compositor, WL_COMPOSITOR_CREATE_SURFACE, wl_surface_interface,
		proxy_version(wayland_compositor), 0, (void*)null);
	return wayland_cursor_surface != null;
}

<* Shows `icon` while the pointer is on a window of the overlay's own (its first picture; animated ones don't move). *>
fn void show_wayland_cursor(CursorIcon icon) @local
{
	if (!wayland_pointer_window || !wayland.pointer || !load_wayland_cursor_theme()) return;
	ZString name = cursor_name_of(icon);
	if (wayland_cursor_shown == name) return;
	WlCursor* cursor = wl_cursor.theme_get_cursor(wayland_cursor_theme, name);
	if (!cursor || cursor.image_count == 0) cursor = wl_cursor.theme_get_cursor(wayland_cursor_theme, "left_ptr");
	if (!cursor || cursor.image_count == 0) return;
	WlCursorImage* image = cursor.images[0];
	void* buffer = wl_cursor.image_get_buffer(image);
	if (!buffer) return;
	uint version = proxy_version(wayland_cursor_surface);
	wl.marshal_flags(wayland_cursor_surface, WL_SURFACE_ATTACH, null, version, 0, buffer, 0, 0);
	wl.marshal_flags(wayland_cursor_surface, WL_SURFACE_DAMAGE, null, version, 0, 0, 0, (int)image.width, (int)image.height);
	wl.marshal_flags(wayland_cursor_surface, WL_SURFACE_COMMIT, null, version, 0);
	wl.marshal_flags(wayland.pointer, WL_POINTER_SET_CURSOR, null, proxy_version(wayland.pointer), 0, wayland_pointer_enter_serial,
		wayland_cursor_surface, (int)image.hotspot_x, (int)image.hotspot_y);
	wl.display_flush(wayland.display);
	wayland_cursor_shown = name;
}

fn void wayland_set_own_window_cursor(ulong viewport_id, CursorIcon icon) @private
{
	WaylandOwnWindow* own = wayland_own_window_of(viewport_id);
	if (!own) return;
	own.cursor_icon = icon;
	if (wayland_pointer_window == own) show_wayland_cursor(icon);
}
