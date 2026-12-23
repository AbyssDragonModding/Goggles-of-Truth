<*
 The overlay testbed's Linux half (see overlay_testbed.c3): an X window made through libxcb (loaded when it starts, as
 the overlay loads it, so no development packages are needed), libvulkan.so.1, and the program's own path.

 Build it with `c3c build overlay-linux` and `c3c build overlay-testbed-linux`, then start
 build/overlay_testbed/overlay_testbed. It runs under X11 and XWayland (WSL's WSLg too), as a game that makes an XCB
 surface: the overlay reads its input and makes its windows of their own through X.
*>
module overlay_testbed @if(env::LINUX);
import std::io, libc;
import goggles::overlay::vk;

const String OVERLAY_LIBRARY_NAME = "goggles_overlay.so";
<* the Linux overlay loads no libraries of its own from its folder *>
const String[] OVERLAY_SIDE_LIBRARIES = {};
const String VULKAN_LOADER_NAME = "libvulkan.so.1";
const ZString SURFACE_EXTENSION = "VK_KHR_xcb_surface";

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

<* The X window (its id, as the handle), 1280x720, closed by the window manager's close button. *>
fn void* open_window()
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

fn VkResult create_window_surface(Vulkan* vulkan, void* window)
{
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

<* The testbed program's own path, in temporary memory. *>
fn String? own_program_path()
{
	char[4096] program;
	sz length = libc::readlink("/proc/self/exe", &program, (sz)program.len - 1);
	if (length <= 0) return SETUP_FAILED~;
	return ((String)program[:length]).tcopy();
}

fn bool go_to_folder(String folder) => chdir(folder.zstr_tcopy()) == 0;
