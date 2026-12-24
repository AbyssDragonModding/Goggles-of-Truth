<*
 The overlay testbed's Linux half (see overlay_testbed.c3): a window, libvulkan.so.1, and the program's own path.
 The window is a native Wayland one (an xdg_toplevel through libwayland-client) when WAYLAND_DISPLAY is set, as a game
 running on Wayland makes, else an X window (through libxcb), as a game running under X11 or XWayland makes; set
 GOGGLES_TESTBED_X11=1 to get the X window on a Wayland desktop. The libraries are loaded when it starts, as the
 overlay loads them, so no development packages are needed.

 Build it with `c3c build overlay-linux` and `c3c build overlay-testbed-linux`, then start
 build/overlay_testbed/overlay_testbed. WSL's WSLg has both: its Weston compositor (Wayland) and XWayland.
*>
module overlay_testbed @if(env::LINUX);
import std::io, libc;
import std::os::env;
import goggles::overlay::vk;
import goggles::xdg_shell;

const String OVERLAY_LIBRARY_NAME = "goggles_overlay.so";
<* the Linux overlay loads no libraries of its own from its folder *>
const String[] OVERLAY_SIDE_LIBRARIES = {};
const String VULKAN_LOADER_NAME = "libvulkan.so.1";

<* The window is a native Wayland one (else an X window): chosen by open_window. *>
bool on_wayland;

fn ZString surface_extension() => on_wayland ? "VK_KHR_wayland_surface" : "VK_KHR_xcb_surface";

// --------------------------------------------------------------------------------------------- libxcb, by hand

struct XcbCookie { uint sequence; }

struct XcbScreenIterator
{
	uint* screen; // xcb_screen_t, whose first field is its root window
	CInt rem;
	CInt index;
}

struct XcbInternAtomReply
{
	char response_type;
	char pad0;
	ushort sequence;
	uint length;
	uint atom;
}

struct XcbEvent
{
	char response_type;
	char pad0;
	ushort sequence;
	uint[7] pad;
	uint full_sequence;
}

struct XcbConfigureNotify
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
}

struct XcbClientMessage
{
	char response_type;
	char format;
	ushort sequence;
	uint window;
	uint type;
	uint[5] data;
}

alias XcbConnectFunction = fn void*(ZString display_name, CInt* screen);
alias XcbConnectionHasErrorFunction = fn CInt(void* connection);
alias XcbGetSetupFunction = fn void*(void* connection);
alias XcbSetupRootsIteratorFunction = fn XcbScreenIterator(void* setup);
alias XcbGenerateIdFunction = fn uint(void* connection);
alias XcbCreateWindowFunction = fn XcbCookie(void* connection, char depth, uint window, uint parent, short x, short y,
	ushort width, ushort height, ushort border_width, ushort window_class, uint visual, uint value_mask, void* values);
alias XcbChangePropertyFunction = fn XcbCookie(void* connection, char mode, uint window, uint property, uint type,
	char format, uint data_length, void* data);
alias XcbInternAtomFunction = fn XcbCookie(void* connection, char only_if_exists, ushort name_length, char* name);
alias XcbInternAtomReplyFunction = fn XcbInternAtomReply*(void* connection, XcbCookie cookie, void** error);
alias XcbMapWindowFunction = fn XcbCookie(void* connection, uint window);
alias XcbFlushFunction = fn CInt(void* connection);
alias XcbPollForEventFunction = fn XcbEvent*(void* connection);

struct Xcb
{
	void* connection;
	uint window;
	uint wm_protocols;
	uint wm_delete_window;
	ushort width;
	ushort height;
	XcbConnectFunction connect;
	XcbConnectionHasErrorFunction connection_has_error;
	XcbGetSetupFunction get_setup;
	XcbSetupRootsIteratorFunction setup_roots_iterator;
	XcbGenerateIdFunction generate_id;
	XcbCreateWindowFunction create_window;
	XcbChangePropertyFunction change_property;
	XcbInternAtomFunction intern_atom;
	XcbInternAtomReplyFunction intern_atom_reply;
	XcbMapWindowFunction map_window;
	XcbFlushFunction flush;
	XcbPollForEventFunction poll_for_event;
}

Xcb xcb;

const char XCB_CONFIGURE_NOTIFY = 22;
const char XCB_CLIENT_MESSAGE = 33;
const uint XCB_CW_EVENT_MASK = 2048;
const uint XCB_EVENT_MASK_STRUCTURE_NOTIFY = 0x20000;
const uint XCB_ATOM_ATOM = 4;
const uint XCB_ATOM_STRING = 31;
const uint XCB_ATOM_WM_NAME = 39;

macro bool @load(void* library, #function, ZString name)
{
	#function = ($Typeof(#function))libc::dlsym(library, name);
	return #function != null;
}

fn bool load_xcb()
{
	void* library = libc::dlopen("libxcb.so.1", libc::RTLD_NOW | libc::RTLD_LOCAL);
	if (!library) return false;
	return @load(library, xcb.connect, "xcb_connect")
		&& @load(library, xcb.connection_has_error, "xcb_connection_has_error")
		&& @load(library, xcb.get_setup, "xcb_get_setup")
		&& @load(library, xcb.setup_roots_iterator, "xcb_setup_roots_iterator")
		&& @load(library, xcb.generate_id, "xcb_generate_id")
		&& @load(library, xcb.create_window, "xcb_create_window")
		&& @load(library, xcb.change_property, "xcb_change_property")
		&& @load(library, xcb.intern_atom, "xcb_intern_atom")
		&& @load(library, xcb.intern_atom_reply, "xcb_intern_atom_reply")
		&& @load(library, xcb.map_window, "xcb_map_window")
		&& @load(library, xcb.flush, "xcb_flush")
		&& @load(library, xcb.poll_for_event, "xcb_poll_for_event");
}

fn uint intern_atom(String name)
{
	XcbInternAtomReply* reply = xcb.intern_atom_reply(xcb.connection, xcb.intern_atom(xcb.connection, 0, (ushort)name.len, name.ptr), null);
	if (!reply) return 0;
	defer libc::free(reply);
	return reply.atom;
}

// ------------------------------------------------------------------------------------------------- the window

<* The window, 1280x720, closed by the desktop's close button: a Wayland one (its wl_surface as the handle) or an X
   window (its id). *>
fn void* open_window()
{
	on_wayland = is_set("WAYLAND_DISPLAY") && !is_set("GOGGLES_TESTBED_X11");
	return on_wayland ? open_wayland_window() : open_x_window();
}

<* The environment variable `name` is set (to something). *>
fn bool is_set(String name)
{
	@pool()
	{
		String? value = env::tget_var(name);
		if (catch value) return false;
		return value.len > 0;
	};
}

<* The X window (its id, as the handle). *>
fn void* open_x_window()
{
	if (!load_xcb())
	{
		io::eprintn("libxcb.so.1 isn't installed (the X11 client library).");
		return null;
	}
	xcb.connection = xcb.connect(null, null);
	if (!xcb.connection || xcb.connection_has_error(xcb.connection))
	{
		io::eprintn("Can't connect to the X server (is DISPLAY set?).");
		return null;
	}
	uint root = *xcb.setup_roots_iterator(xcb.get_setup(xcb.connection)).screen;
	xcb.window = xcb.generate_id(xcb.connection);
	xcb.width = 1280;
	xcb.height = 720;
	uint[1] values = { XCB_EVENT_MASK_STRUCTURE_NOTIFY };
	// depth and visual 0: the root window's (CopyFromParent); class 1: InputOutput
	xcb.create_window(xcb.connection, 0, xcb.window, root, 0, 0, xcb.width, xcb.height, 0, 1, 0, XCB_CW_EVENT_MASK, &values);
	String title = "Goggles of Truth overlay testbed (stands in for the game)";
	xcb.change_property(xcb.connection, 0, xcb.window, XCB_ATOM_WM_NAME, XCB_ATOM_STRING, 8, (uint)title.len, title.ptr);
	xcb.wm_protocols = intern_atom("WM_PROTOCOLS");
	xcb.wm_delete_window = intern_atom("WM_DELETE_WINDOW");
	uint[1] protocols = { xcb.wm_delete_window };
	xcb.change_property(xcb.connection, 0, xcb.window, xcb.wm_protocols, XCB_ATOM_ATOM, 32, 1, &protocols);
	xcb.map_window(xcb.connection, xcb.window);
	xcb.flush(xcb.connection);
	return (void*)(uptr)xcb.window;
}

<* Handles the window's events; false once it was closed. *>
fn bool pump_messages()
{
	if (on_wayland) return pump_wayland_events();
	XcbEvent* event;
	while ((event = xcb.poll_for_event(xcb.connection)))
	{
		switch (event.response_type & 0x7f)
		{
			case XCB_CONFIGURE_NOTIFY:
				XcbConfigureNotify* configure = (XcbConfigureNotify*)event;
				if (configure.width != xcb.width || configure.height != xcb.height)
				{
					xcb.width = configure.width;
					xcb.height = configure.height;
					window_resized = true;
				}
			case XCB_CLIENT_MESSAGE:
				XcbClientMessage* message = (XcbClientMessage*)event;
				if (message.type == xcb.wm_protocols && message.data[0] == xcb.wm_delete_window) window_closed = true;
		}
		libc::free(event);
	}
	return !window_closed && !xcb.connection_has_error(xcb.connection);
}

// ------------------------------------------------------------------------------------------------- the system

fn PfnGetInstanceProcAddr load_vulkan_loader()
{
	void* loader = libc::dlopen("libvulkan.so.1", libc::RTLD_NOW | libc::RTLD_LOCAL);
	if (!loader) return null;
	return (PfnGetInstanceProcAddr)libc::dlsym(loader, "vkGetInstanceProcAddr");
}

<* The window's size in pixels, for a surface that leaves it to the swapchain (Wayland's). *>
fn VkExtent2D window_pixel_extent() => on_wayland ? { (uint)wayland.width, (uint)wayland.height } : { xcb.width, xcb.height };

fn VkResult create_window_surface(Vulkan* vulkan, void* window)
{
	if (on_wayland)
	{
		PfnCreateWaylandSurfaceKHR create_wayland = instance_function(vulkan, PfnCreateWaylandSurfaceKHR, "vkCreateWaylandSurfaceKHR");
		if (!create_wayland) return vk::ERROR_EXTENSION_NOT_PRESENT;
		VkWaylandSurfaceCreateInfoKHR wayland_info = {
			.s_type = vk::STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR,
			.display = wayland.display,
			.surface = window,
		};
		return create_wayland(vulkan.instance, &wayland_info, null, &vulkan.surface);
	}
	PfnCreateXcbSurfaceKHR create = instance_function(vulkan, PfnCreateXcbSurfaceKHR, "vkCreateXcbSurfaceKHR");
	if (!create) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkXcbSurfaceCreateInfoKHR surface_info = {
		.s_type = vk::STRUCTURE_TYPE_XCB_SURFACE_CREATE_INFO_KHR,
		.connection = xcb.connection,
		.window = (uint)(uptr)window,
	};
	return create(vulkan.instance, &surface_info, null, &vulkan.surface);
}

extern fn CInt usleep(uint microseconds) @cname("usleep");
extern fn CInt chdir(ZString path) @cname("chdir");

fn void sleep_milliseconds(uint milliseconds) => (void)usleep(milliseconds * 1000);

<* The layer's manifest, as Install to game writes it but without its switch (the testbed turns the layer on itself). *>
fn void? write_layer_manifest(String target)
{
	String manifest = string::tformat(`{
    "file_format_version": "1.2.0",
    "layer": {
        "name": "%s",
        "type": "GLOBAL",
        "library_path": "./%s",
        "api_version": "1.4.357",
        "implementation_version": "1",
        "description": "Goggles of Truth overlay (testbed)",
        "functions": {
            "vkNegotiateLoaderLayerInterfaceVersion": "vkNegotiateLoaderLayerInterfaceVersion"
        }
    }
}
`, LAYER_NAME, OVERLAY_LIBRARY_NAME);
	if (catch file::save(target, manifest))
	{
		io::eprintfn("Can't write %s.", target);
		return SETUP_FAILED~;
	}
}

<* Started from a terminal or a file manager, the output goes nowhere to wait for: never hold the window open. *>
fn bool console_is_own() => false;

// the Windows testbed's SDL3 controllers and Save flags window (testbed_windows_extras.c3) aren't on Linux yet
fn void start_testbed_extras() {}
fn void step_testbed_extras() {}

<* The testbed program's own path, in temporary memory. *>
fn String? own_program_path()
{
	char[4096] program;
	sz length = libc::readlink("/proc/self/exe", &program, (sz)program.len - 1);
	if (length <= 0) return SETUP_FAILED~;
	return ((String)program[:length]).tcopy();
}

fn bool go_to_folder(String folder) => chdir(folder.zstr_tcopy()) == 0;

// ------------------------------------------------------------------------------------ the Wayland window

const uint WL_DISPLAY_GET_REGISTRY = 1;
const uint WL_REGISTRY_BIND = 0;
const uint WL_COMPOSITOR_CREATE_SURFACE = 0;
const uint WL_SURFACE_COMMIT = 6;

alias WlDisplayConnectFunction = fn void*(ZString name);
alias WlDisplayRoundtripFunction = fn CInt(void* display);
alias WlDisplayDispatchPendingFunction = fn CInt(void* display);
alias WlDisplayFlushFunction = fn CInt(void* display);
alias WlProxyAddListenerFunction = fn CInt(void* proxy, void* listener, void* data);
alias WlProxyMarshalFlagsFunction = fn void*(void* proxy, uint opcode, void* proxy_interface, uint version, uint flags, ...);
alias WlProxyGetVersionFunction = fn uint(void* proxy);

struct Wayland
{
	void* display;
	void* registry;
	void* compositor;
	void* wm_base;
	void* surface;
	void* xdg_surface;
	void* toplevel;
	bool configured;
	int width;
	int height;
	int pending_width;
	int pending_height;
	WlDisplayConnectFunction connect;
	WlDisplayRoundtripFunction roundtrip;
	WlDisplayDispatchPendingFunction dispatch_pending;
	WlDisplayFlushFunction flush;
	WlProxyAddListenerFunction add_listener;
	WlProxyMarshalFlagsFunction marshal_flags;
	WlProxyGetVersionFunction get_version;
	void* registry_interface;
	void* compositor_interface;
	void* surface_interface;
	void* seat_interface;
}

Wayland wayland;

fn bool load_wayland()
{
	void* library = libc::dlopen("libwayland-client.so.0", libc::RTLD_NOW | libc::RTLD_LOCAL);
	if (!library) return false;
	return @load(library, wayland.connect, "wl_display_connect")
		&& @load(library, wayland.roundtrip, "wl_display_roundtrip")
		&& @load(library, wayland.dispatch_pending, "wl_display_dispatch_pending")
		&& @load(library, wayland.flush, "wl_display_flush")
		&& @load(library, wayland.add_listener, "wl_proxy_add_listener")
		&& @load(library, wayland.marshal_flags, "wl_proxy_marshal_flags")
		&& @load(library, wayland.get_version, "wl_proxy_get_version")
		&& @load(library, wayland.registry_interface, "wl_registry_interface")
		&& @load(library, wayland.compositor_interface, "wl_compositor_interface")
		&& @load(library, wayland.surface_interface, "wl_surface_interface")
		&& @load(library, wayland.seat_interface, "wl_seat_interface");
}

fn void on_registry_global(void* data, void* registry, uint name, ZString interface_name, uint version)
{
	switch (interface_name.str_view())
	{
		case "wl_compositor":
			wayland.compositor = wayland.marshal_flags(registry, WL_REGISTRY_BIND, wayland.compositor_interface, 4, 0,
				name, (ZString)"wl_compositor", 4u, (void*)null);
		case "xdg_wm_base":
			wayland.wm_base = wayland.marshal_flags(registry, WL_REGISTRY_BIND, &xdg_shell::xdg_wm_base_interface, 1, 0,
				name, (ZString)"xdg_wm_base", 1u, (void*)null);
			if (wayland.wm_base) wayland.add_listener(wayland.wm_base, &wm_base_listener, null);
	}
}

fn void on_registry_global_remove(void* data, void* registry, uint name) {}

struct RegistryListener
{
	void* global;
	void* global_remove;
}

RegistryListener registry_listener = { (void*)&on_registry_global, (void*)&on_registry_global_remove };

fn void on_wm_base_ping(void* data, void* wm_base, uint serial)
{
	wayland.marshal_flags(wm_base, xdg_shell::XDG_WM_BASE_PONG, null, wayland.get_version(wm_base), 0, serial);
}

xdg_shell::WmBaseListener wm_base_listener = { (void*)&on_wm_base_ping };

fn void on_xdg_surface_configure(void* data, void* xdg_surface, uint serial)
{
	wayland.marshal_flags(xdg_surface, xdg_shell::XDG_SURFACE_ACK_CONFIGURE, null, wayland.get_version(xdg_surface), 0, serial);
	wayland.configured = true;
	if (wayland.pending_width > 0 && wayland.pending_height > 0
		&& (wayland.pending_width != wayland.width || wayland.pending_height != wayland.height))
	{
		wayland.width = wayland.pending_width;
		wayland.height = wayland.pending_height;
		window_resized = true;
	}
}

xdg_shell::XdgSurfaceListener xdg_surface_listener = { (void*)&on_xdg_surface_configure };

fn void on_toplevel_configure(void* data, void* toplevel, int width, int height, void* states)
{
	wayland.pending_width = width;
	wayland.pending_height = height;
}

fn void on_toplevel_close(void* data, void* toplevel) => window_closed = true;

xdg_shell::XdgToplevelListener toplevel_listener = { (void*)&on_toplevel_configure, (void*)&on_toplevel_close };

<* The Wayland window (its wl_surface, as the handle), once the compositor configured it. *>
fn void* open_wayland_window()
{
	if (!load_wayland())
	{
		io::eprintn("libwayland-client.so.0 isn't installed (or is older than 1.19).");
		return null;
	}
	xdg_shell::fill_core_types(wayland.surface_interface, wayland.seat_interface);
	wayland.display = wayland.connect(null);
	if (!wayland.display)
	{
		io::eprintn("Can't connect to the Wayland compositor (is WAYLAND_DISPLAY right?). GOGGLES_TESTBED_X11=1 uses X instead.");
		return null;
	}
	wayland.registry = wayland.marshal_flags(wayland.display, WL_DISPLAY_GET_REGISTRY, wayland.registry_interface, 1, 0, (void*)null);
	wayland.add_listener(wayland.registry, &registry_listener, null);
	wayland.roundtrip(wayland.display);
	if (!wayland.compositor || !wayland.wm_base)
	{
		io::eprintn("The compositor has no wl_compositor or xdg_wm_base.");
		return null;
	}
	wayland.width = 1280;
	wayland.height = 720;
	wayland.surface = wayland.marshal_flags(wayland.compositor, WL_COMPOSITOR_CREATE_SURFACE, wayland.surface_interface,
		wayland.get_version(wayland.compositor), 0, (void*)null);
	wayland.xdg_surface = wayland.marshal_flags(wayland.wm_base, xdg_shell::XDG_WM_BASE_GET_XDG_SURFACE, &xdg_shell::xdg_surface_interface,
		wayland.get_version(wayland.wm_base), 0, (void*)null, wayland.surface);
	wayland.add_listener(wayland.xdg_surface, &xdg_surface_listener, null);
	wayland.toplevel = wayland.marshal_flags(wayland.xdg_surface, xdg_shell::XDG_SURFACE_GET_TOPLEVEL, &xdg_shell::xdg_toplevel_interface,
		wayland.get_version(wayland.xdg_surface), 0, (void*)null);
	wayland.add_listener(wayland.toplevel, &toplevel_listener, null);
	uint version = wayland.get_version(wayland.toplevel);
	wayland.marshal_flags(wayland.toplevel, xdg_shell::XDG_TOPLEVEL_SET_TITLE, null, version, 0,
		(ZString)"Goggles of Truth overlay testbed (stands in for the game)");
	wayland.marshal_flags(wayland.toplevel, xdg_shell::XDG_TOPLEVEL_SET_APP_ID, null, version, 0, (ZString)"goggles-overlay-testbed");
	// the first commit, with no picture: the compositor answers with the configure that lets it be drawn
	wayland.marshal_flags(wayland.surface, WL_SURFACE_COMMIT, null, wayland.get_version(wayland.surface), 0);
	while (!wayland.configured)
	{
		if (wayland.roundtrip(wayland.display) < 0)
		{
			io::eprintn("The Wayland connection broke before the window was shown.");
			return null;
		}
	}
	window_resized = false;
	return wayland.surface;
}

<* Reads the connection (a round trip each frame: this testbed is the game, whose reading also brings the overlay's
   own queue its events) and handles the window's events; false once it was closed. *>
fn bool pump_wayland_events()
{
	if (wayland.roundtrip(wayland.display) < 0) return false;
	return !window_closed;
}
