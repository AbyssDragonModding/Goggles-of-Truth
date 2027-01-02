<*
 relative-pointer-unstable-v1, by hand: the interface tables wayland-scanner would write from
 relative-pointer-unstable-v1.xml, for the overlay's Wayland input (wayland_input.c3).

 Why the overlay needs it: while a game locks the pointer (zwp_pointer_constraints, for a camera turned with the
 mouse) the compositor sends no wl_pointer.motion at all, only these relative motions. The overlay's radial menu is
 pointed at with the mouse, and with the game's camera lock on, its pointer didn't move (0.9.2 in-game test on KWin).

 libwayland marshals each request with these tables and calls the listener by the event's index; wl_pointer's table
 comes from libwayland-client at run time (fill_core_types).
*>
module goggles::relative_pointer @feat(GOGGLES_OVERLAY_LAYER & LINUX);
import goggles::xdg_shell;

const uint RELATIVE_POINTER_VERSION = 1;

const uint RELATIVE_POINTER_MANAGER_DESTROY = 0;
const uint RELATIVE_POINTER_MANAGER_GET_RELATIVE_POINTER = 1;
const uint RELATIVE_POINTER_DESTROY = 0;

// the `types` of each message: one entry per argument, the interface of an object or new_id argument (else null)
void*[6] no_types @local;
void*[2] get_relative_pointer_types @local = { &relative_pointer_interface, null /* wl_pointer */ };

xdg_shell::WlMessage[2] manager_requests @local = {
	{ "destroy", "", &no_types },
	{ "get_relative_pointer", "no", &get_relative_pointer_types },
};
xdg_shell::WlInterface relative_pointer_manager_interface = {
	"zwp_relative_pointer_manager_v1", 1, 2, &manager_requests, 0, null
};

xdg_shell::WlMessage[1] pointer_requests @local = { { "destroy", "", &no_types } };
xdg_shell::WlMessage[1] pointer_events @local = { { "relative_motion", "uuffff", &no_types } };
xdg_shell::WlInterface relative_pointer_interface = {
	"zwp_relative_pointer_v1", 1, 1, &pointer_requests, 1, &pointer_events
};

<* Puts libwayland-client's wl_pointer_interface into the tables (before the first request). *>
fn void fill_core_types(void* pointer_interface)
{
	get_relative_pointer_types[1] = pointer_interface;
}

<* zwp_relative_pointer_v1's one event: relative_motion(utime_hi, utime_lo, dx, dy, dx_unaccel, dy_unaccel), the
   deltas as wl_fixed_t *>
struct RelativePointerListener
{
	void* relative_motion;
}
