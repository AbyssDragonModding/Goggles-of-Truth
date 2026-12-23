<*
 xdg-shell (stable), by hand: the interface tables wayland-scanner would write from xdg-shell.xml, for the requests
 and events the overlay's windows of their own use (wayland_own_windows.c3) and the overlay testbed's Wayland window
 (tools/overlay_testbed/testbed_linux.c3). libwayland marshals each request with them and calls the listeners by the
 event's index.

 Only xdg_wm_base, xdg_surface and xdg_toplevel: no popups or positioners (egui draws its menus and tooltips inside the
 window they belong to), so the table entries naming those interfaces are null, as nothing ever sends them.
 The core interfaces (wl_surface, wl_seat) come from libwayland-client at run time: fill_core_types puts them in.

 Version 3 at most is bound, so no event of a later version (configure_bounds, wm_capabilities) is ever sent.
*>
module goggles::xdg_shell @if(env::LINUX);

<* libwayland's `struct wl_message` *>
struct WlMessage
{
	ZString name;
	ZString signature;
	void** types;
}

<* libwayland's `struct wl_interface` *>
struct WlInterface
{
	ZString name;
	CInt version;
	CInt method_count;
	WlMessage* methods;
	CInt event_count;
	WlMessage* events;
}

const uint XDG_SHELL_VERSION = 3;

const uint XDG_WM_BASE_DESTROY = 0;
const uint XDG_WM_BASE_GET_XDG_SURFACE = 2;
const uint XDG_WM_BASE_PONG = 3;
const uint XDG_SURFACE_DESTROY = 0;
const uint XDG_SURFACE_GET_TOPLEVEL = 1;
const uint XDG_SURFACE_ACK_CONFIGURE = 4;
const uint XDG_TOPLEVEL_DESTROY = 0;
const uint XDG_TOPLEVEL_SET_TITLE = 2;
const uint XDG_TOPLEVEL_SET_APP_ID = 3;
const uint XDG_TOPLEVEL_MOVE = 5;
const uint XDG_TOPLEVEL_RESIZE = 6;
const uint XDG_TOPLEVEL_SET_MIN_SIZE = 8;

<* xdg_toplevel.resize_edge *>
const uint RESIZE_EDGE_TOP = 1;
const uint RESIZE_EDGE_BOTTOM = 2;
const uint RESIZE_EDGE_LEFT = 4;
const uint RESIZE_EDGE_TOP_LEFT = 5;
const uint RESIZE_EDGE_BOTTOM_LEFT = 6;
const uint RESIZE_EDGE_RIGHT = 8;
const uint RESIZE_EDGE_TOP_RIGHT = 9;
const uint RESIZE_EDGE_BOTTOM_RIGHT = 10;

// the `types` of each message: one entry per argument, the interface of an object or new_id argument (else null)
void*[8] no_types @local;
void*[1] get_toplevel_types @local = { &xdg_toplevel_interface };
void*[2] get_xdg_surface_types @local = { &xdg_surface_interface, null /* wl_surface */ };
void*[3] get_popup_types @local = { null, &xdg_surface_interface, null };
void*[1] set_parent_types @local = { &xdg_toplevel_interface };
void*[4] seat_first_types @local = { null /* wl_seat */, null, null, null };

WlMessage[4] wm_base_requests @local = {
	{ "destroy", "", &no_types },
	{ "create_positioner", "n", &no_types },
	{ "get_xdg_surface", "no", &get_xdg_surface_types },
	{ "pong", "u", &no_types },
};
WlMessage[1] wm_base_events @local = { { "ping", "u", &no_types } };
WlInterface xdg_wm_base_interface = { "xdg_wm_base", 3, 4, &wm_base_requests, 1, &wm_base_events };

WlMessage[5] xdg_surface_requests @local = {
	{ "destroy", "", &no_types },
	{ "get_toplevel", "n", &get_toplevel_types },
	{ "get_popup", "n?oo", &get_popup_types },
	{ "set_window_geometry", "iiii", &no_types },
	{ "ack_configure", "u", &no_types },
};
WlMessage[1] xdg_surface_events @local = { { "configure", "u", &no_types } };
WlInterface xdg_surface_interface = { "xdg_surface", 3, 5, &xdg_surface_requests, 1, &xdg_surface_events };

WlMessage[14] xdg_toplevel_requests @local = {
	{ "destroy", "", &no_types },
	{ "set_parent", "?o", &set_parent_types },
	{ "set_title", "s", &no_types },
	{ "set_app_id", "s", &no_types },
	{ "show_window_menu", "ouii", &seat_first_types },
	{ "move", "ou", &seat_first_types },
	{ "resize", "ouu", &seat_first_types },
	{ "set_max_size", "ii", &no_types },
	{ "set_min_size", "ii", &no_types },
	{ "set_maximized", "", &no_types },
	{ "unset_maximized", "", &no_types },
	{ "set_fullscreen", "?o", &no_types },
	{ "unset_fullscreen", "", &no_types },
	{ "set_minimized", "", &no_types },
};
WlMessage[2] xdg_toplevel_events @local = { { "configure", "iia", &no_types }, { "close", "", &no_types } };
WlInterface xdg_toplevel_interface = { "xdg_toplevel", 3, 14, &xdg_toplevel_requests, 2, &xdg_toplevel_events };

<* Puts libwayland-client's wl_surface_interface and wl_seat_interface into the tables (before the first request). *>
fn void fill_core_types(void* surface_interface, void* seat_interface)
{
	get_xdg_surface_types[1] = surface_interface;
	seat_first_types[0] = seat_interface;
}

<* xdg_wm_base's events, in the protocol's order *>
struct WmBaseListener
{
	void* ping;
}

<* xdg_surface's events *>
struct XdgSurfaceListener
{
	void* configure;
}

<* xdg_toplevel's events up to version 3 *>
struct XdgToplevelListener
{
	void* configure;
	void* close;
}
