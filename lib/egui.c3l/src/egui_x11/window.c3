<*
 egui_x11 - native X11 (Xlib) integration for egui on Linux: the role of `winit` +
 `egui-winit`, and a drop-in equivalent of egui_win32 (same type and function names).

 * `Window` owns one top-level X window: creation, a non-blocking / timeout-blocking event pump (poll() on the X
   connection plus a wake pipe), and the viewport commands egui can send. The windows of a process share one
   reference-counted Display connection (connection.c3), so any number of windows (egui viewports) can be created
   and destroyed in any order, and `pump_events` on any of them processes the events of all of them.
 * `Window` implements `egui_winit::WinitWindow` (window_api.c3) and `egui_winit::ClipboardBackend` (text).
 * `State` is `egui_winit::State`: `handle_event` turns the window's X input events into egui_winit
   WindowEvents for it, and it applies egui's `PlatformOutput` (cursor, clipboard, IME, open url) through
   the WinitWindow interface.

 libX11 is loaded at runtime (dlopen "libX11.so.6"), so neither building nor running needs
 the X11 development package. Typical frame loop (identical to egui_win32):
 ```
 Window window;
 window.init({ .title = "app", .inner_size = { 800, 600 }, .resizable = true, .visible = true })!;
 defer window.destroy();
 State state;
 state.init(&window);
 defer state.free();
 while (window.pump_events(timeout))          // false once the user closed the window
 {
     RawInput raw = state.take_egui_input(&window);
     // ... run egui with `raw`, paint with egui_vulkan ...
     raw.free(mem);
     state.handle_platform_output(&window, &full_output.platform_output);
 }
 ```

 Live resize: X11 has no modal resize loop - ConfigureNotify events arrive through the
 normal `pump_events` while the user drags the border, so the app's own loop keeps painting.
 `set_redraw_callback` is accepted for API parity but the callback is never invoked by
 egui_x11 (calling it from inside `pump_events` would only paint a frame twice).

 Minimized: `is_minimized()` is true after the window manager iconified the window (WM_STATE
 Iconic, or an UnmapNotify we did not cause). A window that was created with
 `visible = false` and not shown yet is not "minimized" and reports its requested size.
*>
module egui_x11 @feat(LINUX);
import egui, emath, egui_winit, raw_window_handle, egui_x11::xlib, egui_x11::xext, std::io, std::core::string;

<* The input state: egui_winit's State, fed with the WindowEvents `handle_event` makes from X events. *>
alias State = egui_winit::State;

<* Faults of window creation. *>
excuse DISPLAY_UNAVAILABLE, WINDOW_CREATION_FAILED;

<* Kept for API parity with egui_win32; never called on X11 (see the module docs). *>
alias RedrawFn = fn void(Window* window, void* user_data);

<* How to create a Window. Sizes are logical points (multiplied by pixels_per_point). *>
struct WindowOptions
{
	String title;
	Vec2 inner_size;      // client area, points
	Vec2 min_inner_size;  // points; zero = no minimum
	bool resizable;
	bool visible;         // map immediately (otherwise call `show()`)
	<* false: ask the window manager for no title bar/border (_MOTIF_WM_HINTS); the app draws its own. *>
	bool decorations;
	<* Accepted for API parity; needs a 32-bit ARGB visual, which is not implemented yet (no effect). *>
	bool transparent;
	<*
	 Open a Display connection of the window's own (a separate X client, pumped only by this window's `pump_events`)
	 instead of sharing the process-wide one. Mostly for tests that play another application (clipboard, drag and drop
	 between clients); several windows of one app should share the connection (the default).
	*>
	bool private_connection;
}

<* The default WindowOptions. *>
const WindowOptions DEFAULT_WINDOW_OPTIONS = { "egui", { 800, 600 }, { 0, 0 }, true, true, true, false, false };

<* Atoms interned once per Window (Xlib caches them per connection). *>
struct Atoms
{
	xlib::Atom wm_protocols;
	xlib::Atom wm_delete_window;
	xlib::Atom wm_state;
	xlib::Atom net_wm_ping;
	xlib::Atom net_wm_name;
	xlib::Atom net_wm_icon_name;
	xlib::Atom net_wm_state;
	xlib::Atom net_wm_state_maximized_vert;
	xlib::Atom net_wm_state_maximized_horz;
	xlib::Atom net_wm_state_hidden;
	xlib::Atom net_active_window;
	xlib::Atom utf8_string;
	xlib::Atom clipboard;
	xlib::Atom targets;
	xlib::Atom incr;
	xlib::Atom paste_property;   // where SelectionNotify delivers clipboard contents to us
	xlib::Atom motif_wm_hints;   // decorations on/off
	xlib::Atom net_wm_moveresize; // WM-driven move/resize (START_DRAG / BEGIN_RESIZE)
	xlib::Atom net_wm_state_fullscreen; // FULLSCREEN
	xlib::Atom net_wm_state_above; // WindowLevel.ALWAYS_ON_TOP
	xlib::Atom net_wm_state_below; // WindowLevel.ALWAYS_ON_BOTTOM
	xlib::Atom net_wm_state_demands_attention; // request_user_attention
	xlib::Atom net_wm_icon; // the window icon (CARDINAL ARGB)
	xlib::Atom net_frame_extents; // the WM frame around the client area (left, right, top, bottom)
	xlib::Atom text_plain_utf8; // "text/plain;charset=utf-8" (clipboard target)
	xlib::Atom image_png; // "image/png" (clipboard target)
}

<* The events every Window selects (the input method may add its own). *>
const long WINDOW_EVENT_MASK = xlib::KEY_PRESS_MASK | xlib::KEY_RELEASE_MASK | xlib::BUTTON_PRESS_MASK | xlib::BUTTON_RELEASE_MASK
                             | xlib::ENTER_WINDOW_MASK | xlib::LEAVE_WINDOW_MASK | xlib::POINTER_MOTION_MASK | xlib::EXPOSURE_MASK
                             | xlib::STRUCTURE_NOTIFY_MASK | xlib::FOCUS_CHANGE_MASK | xlib::PROPERTY_CHANGE_MASK;

<*
 A native top-level X11 window. The struct must not move after `init` (State keeps a pointer).
*>
struct Window (WinitWindow, ClipboardBackend)
{
	void* display;          // Display*, of `conn` (shared by the windows of the connection, not owned)
	Connection* conn;       // the connection the window is registered with (connection.c3)
	xlib::XWindow window_id;
	xlib::XWindow root;
	int screen;
	int x_fd;               // ConnectionNumber(display)
	int[2] wake_pipe;       // [read, write], non-blocking: the connection's (owned by `conn`)
	Atoms atoms;
	float scale;            // pixels per point (Xft.dpi / 96)
	sz[<2>] size_px;        // client size in physical pixels
	sz[<2>] requested_px;     // last size we asked for (used for the non-resizable min=max hints)
	bool resizable;
	bool decorations;       // WindowOptions.decorations / DECORATIONS command
	bool want_visible;      // show() was called (an unmap after that = minimized by the WM)
	bool mapped;
	bool minimized;
	bool maximized;
	bool close_requested;   // WM_DELETE_WINDOW, or request_close()
	bool destroyed;
	bool repaint_requested; // set by Expose / resize, cleared by take_repaint_request()
	Vec2 min_inner_size;    // points
	xlib::Time last_event_time;
	String clipboard_text;  // heap; what we serve while we own CLIPBOARD
	bool owns_clipboard;
	State* state;           // attached input state (State.init does this)
	AccessKitX11* accesskit; // init_accesskit (accesskit.c3); null = no AT-SPI tree
	RedrawFn redraw_fn;     // never called (API parity)
	void* redraw_user_data; // for redraw_fn
	String title_;          // the title (heap)
	Vec2 max_inner_size;    // points; zero = no maximum
	ModifiersState modifiers; // of the latest input event
	bool focused;           // FocusIn / FocusOut
	bool pointer_in_window; // EnterNotify / LeaveNotify
	bool fullscreen;        // _NET_WM_STATE_FULLSCREEN requested
	WindowLevel level;      // _NET_WM_STATE_ABOVE / BELOW requested
	CursorIcon cursor_icon; // shown over the window
	bool cursor_visible;    // false: the invisible cursor
	xlib::Cursor[CursorIcon::values.len] cursors; // font cursors, created lazily; 0 = not yet
	xlib::Cursor invisible_cursor; // for set_cursor_visible(false)
	char[32] keys_down;     // bit per X keycode, to flag auto-repeat
	char[] clipboard_png;   // heap; the image/png we serve while we own CLIPBOARD (empty = text)
	String primary_text;    // heap; what we serve while we own PRIMARY
	bool owns_primary;      // we own the PRIMARY selection
	IncrSend incr;          // a large selection being sent in chunks
	Xim xim;                // the input method (ime.c3)
	DndState dnd;           // drag and drop (dnd.c3)
	xlib::Cursor custom_cursor; // set_custom_cursor (Xcursor image), 0 = none
	bool use_custom_cursor; // show `custom_cursor` rather than `cursor_icon`
	CInt xi2_opcode;        // XInputExtension major opcode, -1 = no XInput2 raw motion
	CursorGrab cursor_grab; // set_cursor_grab
	xlib::XWindow lock_window; // LOCKED with XInput2: a 1x1 InputOnly child the pointer is confined to
	int[<2>] lock_pos;      // LOCKED: where the pointer stays (client pixels)
	uint[<2>] resize_increments; // set_resize_increments (physical pixels; zero = none)
}

<*
 Create the window on the shared Display connection (opened by the first window; see connection.c3) or on a private
 one (`options.private_connection`). `self` must stay at the same address until `destroy()`.
 @return? DISPLAY_UNAVAILABLE, WINDOW_CREATION_FAILED
*>
fn void? Window.init(&self, WindowOptions options = DEFAULT_WINDOW_OPTIONS)
{
	*self = { .min_inner_size = options.min_inner_size, .resizable = options.resizable, .decorations = true, .scale = 1.0f, .x_fd = -1,
	          .wake_pipe = { -1, -1 }, .cursor_icon = DEFAULT, .cursor_visible = true, .xi2_opcode = -1 };
	if (catch xlib::load()) return DISPLAY_UNAVAILABLE~;
	Connection* conn = acquire_connection(options.private_connection)!;
	self.conn = conn;
	self.display = conn.display;
	defer catch
	{
		if (self.window_id) xlib::destroy_window(self.display, self.window_id);
		self.window_id = 0;
		conn.release();
		self.conn = null;
		self.display = null;
		self.x_fd = -1;
		self.wake_pipe = { -1, -1 };
	}
	self.screen = xlib::default_screen(self.display);
	self.root = xlib::root_window(self.display, self.screen);
	self.x_fd = conn.x_fd;
	self.wake_pipe = conn.wake_pipe;
	self.scale = read_scale(self.display);
	self.intern_atoms();

	self.requested_px = self.px_from_points(options.inner_size);
	self.size_px = self.requested_px;
	xlib::XSetWindowAttributes attrs = {
		.background_pixmap = 0, // None: the renderer covers the window, avoid flashes
		.bit_gravity = xlib::NORTH_WEST_GRAVITY,
		.event_mask = WINDOW_EVENT_MASK,
	};
	self.window_id = xlib::create_window(self.display, self.root, 0, 0, (CUInt)max(self.size_px[0], 1), (CUInt)max(self.size_px[1], 1),
	                                     0, 0, xlib::INPUT_OUTPUT, null, xlib::CW_BACK_PIXMAP | xlib::CW_BIT_GRAVITY | xlib::CW_EVENT_MASK, &attrs);
	if (!self.window_id) return WINDOW_CREATION_FAILED~;

	xlib::Atom[2] protocols = { self.atoms.wm_delete_window, self.atoms.net_wm_ping };
	xlib::set_wm_protocols(self.display, self.window_id, &protocols, 2);
	char[*] class = "egui\0egui\0";
	xlib::change_property(self.display, self.window_id, xlib::XA_WM_CLASS, xlib::XA_STRING, 8, xlib::PROP_MODE_REPLACE, &class, class.len);
	xlib::xkb_set_detectable_auto_repeat(self.display, 1, null);
	self.set_title(options.title);
	self.apply_size_hints();
	if (!options.decorations) self.set_decorations(false);
	self.init_dnd();
	self.init_ime();
	self.init_xinput2();
	conn.windows.push(self); // from now on pump_events (of any window of the connection) routes events to it

	if (options.visible) self.show();
	xlib::flush(self.display);
}

<*
 Destroy the native window and unregister it from its connection, which is closed with its last window (idempotent).
 The other windows of the connection are not affected.
*>
fn void Window.destroy(&self)
{
	self.free_accesskit();
	if (self.title_.ptr) self.title_.free(mem);
	self.title_ = {};
	if (self.display)
	{
		foreach (&c : self.cursors)
		{
			if (*c) xlib::free_cursor(self.display, *c);
			*c = 0;
		}
		if (self.invisible_cursor) xlib::free_cursor(self.display, self.invisible_cursor);
		self.invisible_cursor = 0;
		if (self.custom_cursor) xlib::free_cursor(self.display, self.custom_cursor);
		self.custom_cursor = 0;
		if (self.cursor_grab != NONE) (void)self.set_cursor_grab(NONE);
		self.destroy_ime();
		if (self.incr.requestor) xlib::select_input(self.display, self.incr.requestor, 0);
		if (self.lock_window) xlib::destroy_window(self.display, self.lock_window);
		self.lock_window = 0;
		if (self.window_id) xlib::destroy_window(self.display, self.window_id);
		self.window_id = 0;
		xlib::flush(self.display);
	}
	if (self.conn)
	{
		foreach (i, w : self.conn.windows)
		{
			if (w != self) continue;
			self.conn.windows.remove_at(i);
			break;
		}
		self.conn.release();
		self.conn = null;
	}
	self.wake_pipe = { -1, -1 };
	self.x_fd = -1;
	if (self.clipboard_text.ptr) self.clipboard_text.free(mem);
	if (self.clipboard_png.ptr) free(self.clipboard_png);
	if (self.primary_text.ptr) self.primary_text.free(mem);
	self.owns_clipboard = self.owns_primary = false;
	self.clipboard_text = self.primary_text = {};
	self.clipboard_png = {};
	self.incr.reset();
	self.dnd.reset();
	self.dnd.paths.free();
	self.xim.preedit.free();
	self.display = null;
	self.window_id = 0;
	self.destroyed = true;
}

<* Look up the X atoms the window uses. *>
fn void Window.intern_atoms(&self)
{
	void* d = self.display;
	self.atoms = {
		.wm_protocols = xlib::intern_atom(d, "WM_PROTOCOLS", 0),
		.wm_delete_window = xlib::intern_atom(d, "WM_DELETE_WINDOW", 0),
		.wm_state = xlib::intern_atom(d, "WM_STATE", 0),
		.net_wm_ping = xlib::intern_atom(d, "_NET_WM_PING", 0),
		.net_wm_name = xlib::intern_atom(d, "_NET_WM_NAME", 0),
		.net_wm_icon_name = xlib::intern_atom(d, "_NET_WM_ICON_NAME", 0),
		.net_wm_state = xlib::intern_atom(d, "_NET_WM_STATE", 0),
		.net_wm_state_maximized_vert = xlib::intern_atom(d, "_NET_WM_STATE_MAXIMIZED_VERT", 0),
		.net_wm_state_maximized_horz = xlib::intern_atom(d, "_NET_WM_STATE_MAXIMIZED_HORZ", 0),
		.net_wm_state_hidden = xlib::intern_atom(d, "_NET_WM_STATE_HIDDEN", 0),
		.net_active_window = xlib::intern_atom(d, "_NET_ACTIVE_WINDOW", 0),
		.utf8_string = xlib::intern_atom(d, "UTF8_STRING", 0),
		.clipboard = xlib::intern_atom(d, "CLIPBOARD", 0),
		.targets = xlib::intern_atom(d, "TARGETS", 0),
		.incr = xlib::intern_atom(d, "INCR", 0),
		.paste_property = xlib::intern_atom(d, "EGUI_X11_PASTE", 0),
		.motif_wm_hints = xlib::intern_atom(d, "_MOTIF_WM_HINTS", 0),
		.net_wm_moveresize = xlib::intern_atom(d, "_NET_WM_MOVERESIZE", 0),
		.net_wm_state_fullscreen = xlib::intern_atom(d, "_NET_WM_STATE_FULLSCREEN", 0),
		.net_wm_state_above = xlib::intern_atom(d, "_NET_WM_STATE_ABOVE", 0),
		.net_wm_state_below = xlib::intern_atom(d, "_NET_WM_STATE_BELOW", 0),
		.net_wm_state_demands_attention = xlib::intern_atom(d, "_NET_WM_STATE_DEMANDS_ATTENTION", 0),
		.net_wm_icon = xlib::intern_atom(d, "_NET_WM_ICON", 0),
		.net_frame_extents = xlib::intern_atom(d, "_NET_FRAME_EXTENTS", 0),
		.text_plain_utf8 = xlib::intern_atom(d, "text/plain;charset=utf-8", 0),
		.image_png = xlib::intern_atom(d, "image/png", 0),
	};
}

<* Pixels per point from the Xft.dpi resource (what GTK/Qt use), 1.0 if unset. *>
fn float read_scale(void* display) @local
{
	ZString res = xlib::resource_manager_string(display);
	if (!res) return 1.0f;
	float scale = 1.0f;
	@pool()
	{
		if (try dpi = parse_xft_dpi(res.str_view())) scale = dpi / 96.0f;
	};
	return scale;
}

<* A size in points as physical pixels. *>
fn sz[<2>] Window.px_from_points(&self, Vec2 size) => (sz[<2>])(size * self.scale + 0.5f);

<* WM_NORMAL_HINTS: the minimum and maximum size, or min = max = current size for non-resizable windows. *>
fn void Window.apply_size_hints(&self)
{
	xlib::XSizeHints hints;
	if (!self.resizable)
	{
		hints.flags = xlib::P_MIN_SIZE | xlib::P_MAX_SIZE;
		hints.min_width = hints.max_width = (CInt)self.requested_px[0];
		hints.min_height = hints.max_height = (CInt)self.requested_px[1];
	}
	else
	{
		if (self.min_inner_size.x > 0 || self.min_inner_size.y > 0)
		{
			sz[<2>] min = self.px_from_points(self.min_inner_size);
			hints.flags |= xlib::P_MIN_SIZE;
			hints.min_width = (CInt)max(min[0], 1);
			hints.min_height = (CInt)max(min[1], 1);
		}
		if (self.max_inner_size.x > 0 || self.max_inner_size.y > 0)
		{
			sz[<2>] maxs = self.px_from_points(self.max_inner_size);
			hints.flags |= xlib::P_MAX_SIZE;
			hints.max_width = self.max_inner_size.x > 0 ? (CInt)max(maxs[0], 1) : 1 << 15;
			hints.max_height = self.max_inner_size.y > 0 ? (CInt)max(maxs[1], 1) : 1 << 15;
		}
		if (self.resize_increments.x > 0 && self.resize_increments.y > 0)
		{
			hints.flags |= xlib::P_RESIZE_INC;
			hints.width_inc = (CInt)self.resize_increments.x;
			hints.height_inc = (CInt)self.resize_increments.y;
		}
	}
	xlib::set_wm_normal_hints(self.display, self.window_id, &hints);
}

<* Map (show) the window. *>
fn void Window.show(&self)
{
	if (!self.display) return;
	self.want_visible = true;
	xlib::map_window(self.display, self.window_id);
	xlib::flush(self.display);
}

<*
 Process every pending X event of the connection - this window's and those of the other windows sharing it, each
 handed to its own window. If there were none, wait up to `timeout_seconds` for one (0 = don't wait, `double.inf` =
 wait forever; `wake()` on any window of the connection interrupts the wait) and process those.
 Returns false once this window was closed (WM close button, request_close) or destroyed.
*>
fn bool Window.pump_events(&self, double timeout_seconds = 0.0)
{
	if (self.destroyed || !self.display || !self.conn) return false;
	// A wake() since the last pump counts as an event: return without waiting.
	bool woken = self.drain_wake_pipe();
	if (!self.drain_events() && !woken && timeout_seconds > 0.0 && self.is_open())
	{
		xlib::flush(self.display);
		CInt ms = timeout_seconds >= 2.0e6 ? -1 : (CInt)(timeout_seconds * 1000.0 + 0.999);
		xlib::PollFd[2] fds = { { self.x_fd, xlib::POLLIN, 0 }, { self.wake_pipe[0], xlib::POLLIN, 0 } };
		xlib::sys_poll(&fds, self.wake_pipe[0] >= 0 ? 2 : 1, ms);
		self.drain_wake_pipe();
		self.drain_events();
	}
	return self.is_open();
}

<* Wake a `pump_events` of any window of this window's connection that is waiting (safe to call from another thread). *>
fn void Window.wake(&self)
{
	if (self.wake_pipe[1] < 0) return;
	char b = 1;
	xlib::sys_write(self.wake_pipe[1], &b, 1);
}

<* Empty the connection's pipe used to wake up `pump_events`; true if something was in it. *>
fn bool Window.drain_wake_pipe(&self)
{
	bool woken = self.conn ? self.conn.drain_wake_pipe() : false;
	// accesskit_unix's worker wakes the window when an assistive technology wants something (accesskit.c3).
	self.dispatch_accesskit_events();
	return woken;
}

<* Handle all pending X events of the connection (every window's, routed to it); true if there was at least one. *>
fn bool Window.drain_events(&self) => self.conn ? self.conn.drain_events() : false;

<* True until the user (or `request_close`) closed the window. *>
fn bool Window.is_open(&self) => !self.close_requested && !self.destroyed;
<* Ask the window to close: the next `pump_events` returns false. *>
fn void Window.request_close(&self) @dynamic { self.close_requested = true; }
<* Undo a close request (e.g. the app shows an "unsaved changes" dialog instead). *>
fn void Window.cancel_close(&self) { self.close_requested = false; }
<* The native window, for a renderer (e.g. egui_vulkan::Painter.init). *>
fn NativeWindowHandle Window.native_handle(&self) @dynamic => raw_window_handle::xlib_window_handle(self.display, self.window_id);
<* Client area size in physical pixels ({0, 0} while minimized). *>
fn sz[<2>] Window.inner_size_px(&self) => self.is_minimized() ? { 0, 0 } : self.size_px;
<* Client area size in logical points. *>
fn Vec2 Window.inner_size_points(&self) => (Vec2)self.size_px / self.pixels_per_point();
<* True while the window is minimized. *>
fn bool Window.is_minimized(&self) @dynamic => self.minimized;
<* Physical pixels per logical point: Xft.dpi / 96 (1.0 when unset). *>
fn float Window.pixels_per_point(&self) => self.scale;
<* True while the window has keyboard focus. *>
fn bool Window.has_focus(&self) @dynamic => self.focused;

<* Returns true (once) if the X server asked for a repaint (Expose / resize) since the last call. *>
fn bool Window.take_repaint_request(&self)
{
	bool r = self.repaint_requested;
	self.repaint_requested = false;
	return r;
}

<* Set the UTF-8 window title (WM_NAME and _NET_WM_NAME, both as UTF8_STRING). *>
fn void Window.set_title(&self, String title) @dynamic
{
	if (self.title_.ptr) self.title_.free(mem);
	self.title_ = title.copy(mem);
	if (!self.display) return;
	void* d = self.display;
	xlib::XWindow w = self.window_id;
	CInt len = (CInt)title.len;
	char* data = title.len ? title.ptr : (char*)"";
	xlib::change_property(d, w, self.atoms.net_wm_name, self.atoms.utf8_string, 8, xlib::PROP_MODE_REPLACE, data, len);
	xlib::change_property(d, w, xlib::XA_WM_NAME, self.atoms.utf8_string, 8, xlib::PROP_MODE_REPLACE, data, len);
	xlib::change_property(d, w, self.atoms.net_wm_icon_name, self.atoms.utf8_string, 8, xlib::PROP_MODE_REPLACE, data, len);
	xlib::change_property(d, w, xlib::XA_WM_ICON_NAME, self.atoms.utf8_string, 8, xlib::PROP_MODE_REPLACE, data, len);
	xlib::flush(d);
}

<* Resize the client area to `size` logical points. *>
fn void Window.set_inner_size(&self, Vec2 size)
{
	if (!self.display) return;
	self.requested_px = self.px_from_points(size);
	if (!self.resizable) self.apply_size_hints();
	xlib::resize_window(self.display, self.window_id, (CUInt)max(self.requested_px[0], 1), (CUInt)max(self.requested_px[1], 1));
	xlib::flush(self.display);
}

<* Iconify (XIconifyWindow) or restore (map + _NET_ACTIVE_WINDOW) the window. *>
fn void Window.set_minimized(&self, bool minimized) @dynamic
{
	if (!self.display) return;
	if (minimized)
	{
		xlib::iconify_window(self.display, self.window_id, self.screen);
	}
	else
	{
		self.want_visible = true;
		xlib::map_window(self.display, self.window_id);
		self.send_wm_message(self.atoms.net_active_window, 1, 0, 0);
	}
	xlib::flush(self.display);
}

<* Maximize / restore through _NET_WM_STATE (EWMH). *>
fn void Window.set_maximized(&self, bool maximized) @dynamic
{
	if (!self.display) return;
	self.maximized = maximized;
	if (self.mapped)
	{
		// _NET_WM_STATE_ADD = 1, _NET_WM_STATE_REMOVE = 0; the last long = source (1 = application).
		self.send_wm_message(self.atoms.net_wm_state, maximized ? 1 : 0,
		                     (long)self.atoms.net_wm_state_maximized_vert, (long)self.atoms.net_wm_state_maximized_horz, 1);
	}
	else
	{
		// Not mapped yet: the WM reads the property when the window is mapped.
		xlib::Atom[2] state = { self.atoms.net_wm_state_maximized_vert, self.atoms.net_wm_state_maximized_horz };
		xlib::change_property(self.display, self.window_id, self.atoms.net_wm_state, xlib::XA_ATOM, 32,
		                      xlib::PROP_MODE_REPLACE, &state, maximized ? 2 : 0);
	}
	xlib::flush(self.display);
}

<* True while the window manager has the window maximized (_NET_WM_STATE). *>
fn bool Window.is_maximized(&self) @dynamic => self.maximized;

<* Show or hide the window manager's title bar and border (_MOTIF_WM_HINTS). *>
fn void Window.set_decorations(&self, bool decorations) @dynamic
{
	if (!self.display) return;
	self.decorations = decorations;
	// MotifWmHints { flags, functions, decorations, input_mode, status }; flags 2 = decorations valid.
	CLong[5] hints = { 2, 0, decorations ? 1 : 0, 0, 0 };
	xlib::change_property(self.display, self.window_id, self.atoms.motif_wm_hints, self.atoms.motif_wm_hints, 32,
	                      xlib::PROP_MODE_REPLACE, &hints, 5);
	xlib::flush(self.display);
}

<* Raise the window and ask for keyboard focus (_NET_ACTIVE_WINDOW). *>
fn void Window.focus(&self)
{
	if (!self.display) return;
	self.send_wm_message(self.atoms.net_active_window, 1, (long)self.last_event_time, 0);
	xlib::flush(self.display);
}

<*
 Let the window manager move (`direction` = 8, _NET_WM_MOVERESIZE_MOVE) or resize (0..7,
 from top-left clockwise) the window with the pointer. Call while the primary button is down.
*>
fn void Window.begin_wm_move_resize(&self, long direction)
{
	if (!self.display) return;
	xlib::XWindow root, child;
	CInt root_x, root_y, win_x, win_y;
	CUInt mask;
	if (!xlib::query_pointer(self.display, self.window_id, &root, &child, &root_x, &root_y, &win_x, &win_y, &mask)) return;
	// The implicit grab from our ButtonPress would stop the WM from grabbing the pointer.
	xlib::ungrab_pointer(self.display, xlib::CURRENT_TIME);
	xlib::XEvent ev;
	ev.client = { .type = xlib::CLIENT_MESSAGE, .window = self.window_id, .message_type = self.atoms.net_wm_moveresize,
	              .format = 32, .l = { root_x, root_y, direction, 1, 1 } };   // button 1, source = application
	xlib::send_event(self.display, self.root, 0, xlib::SUBSTRUCTURE_REDIRECT_MASK | xlib::SUBSTRUCTURE_NOTIFY_MASK, &ev);
	xlib::flush(self.display);
	// The WM now owns the pointer: we will not see the ButtonRelease.
	if (self.state) self.state.release_all_buttons();
}

<* _NET_WM_MOVERESIZE direction of a window edge/corner. *>
fn long wm_resize_direction(ResizeDirection dir) @private
{
	switch (dir)
	{
		case NORTH_WEST: return 0;
		case NORTH: return 1;
		case NORTH_EAST: return 2;
		case EAST: return 3;
		case SOUTH_EAST: return 4;
		case SOUTH: return 5;
		case SOUTH_WEST: return 6;
		case WEST: return 7;
	}
}

<* Send an EWMH client message about this window to the root window (the window manager). *>
fn void Window.send_wm_message(&self, xlib::Atom type, long l0, long l1 = 0, long l2 = 0, long l3 = 0)
{
	xlib::XEvent ev;
	ev.client = { .type = xlib::CLIENT_MESSAGE, .window = self.window_id, .message_type = type, .format = 32, .l = { l0, l1, l2, l3, 0 } };
	xlib::send_event(self.display, self.root, 0, xlib::SUBSTRUCTURE_REDIRECT_MASK | xlib::SUBSTRUCTURE_NOTIFY_MASK, &ev);
}

<*
 Stored for API parity with egui_win32 but never called: X11 has no modal resize loop, so
 the app's normal loop keeps running (and painting) while the user resizes.
*>
fn void Window.set_redraw_callback(&self, RedrawFn callback, void* user_data = null)
{
	self.redraw_fn = callback;
	self.redraw_user_data = user_data;
}

<* Apply one of egui's viewport commands (egui_winit's `process_viewport_command`; CLOSE requests a close). *>
fn void Window.apply_viewport_command(&self, ViewportCommand* cmd)
{
	egui_winit::apply_viewport_command(self.state ? self.state.egui_ctx_ : null, self, self.state, cmd);
}

<* Re-read WM_STATE (set by the window manager): Iconic = minimized. *>
fn void Window.refresh_wm_state(&self)
{
	xlib::Atom type;
	CInt format;
	CULong count, after;
	char* data;
	if (xlib::get_window_property(self.display, self.window_id, self.atoms.wm_state, 0, 2, 0, self.atoms.wm_state,
	                              &type, &format, &count, &after, &data) != 0) return;
	if (!data) return;
	defer xlib::x_free(data);
	if (type == self.atoms.wm_state && format == 32 && count >= 1)
	{
		long state = ((CLong*)data)[0];
		if (state == xlib::WM_STATE_ICONIC) self.minimized = true;
		if (state == xlib::WM_STATE_NORMAL) self.minimized = false;
	}
}

<* Re-read _NET_WM_STATE (EWMH): HIDDEN = minimized, MAXIMIZED_VERT+HORZ = maximized. *>
fn void Window.refresh_net_wm_state(&self)
{
	xlib::Atom type;
	CInt format;
	CULong count, after;
	char* data;
	if (xlib::get_window_property(self.display, self.window_id, self.atoms.net_wm_state, 0, 64, 0, xlib::XA_ATOM,
	                              &type, &format, &count, &after, &data) != 0) return;
	bool hidden, vert, horz, fullscreen;
	if (data && type == xlib::XA_ATOM && format == 32)
	{
		foreach (atom : ((xlib::Atom*)data)[:count])
		{
			if (atom == self.atoms.net_wm_state_hidden) hidden = true;
			if (atom == self.atoms.net_wm_state_maximized_vert) vert = true;
			if (atom == self.atoms.net_wm_state_maximized_horz) horz = true;
			if (atom == self.atoms.net_wm_state_fullscreen) fullscreen = true;
		}
	}
	if (data) xlib::x_free(data);
	if (self.mapped) self.minimized = hidden;
	self.maximized = vert && horz;
	self.fullscreen = fullscreen;
}

<* Handle one X event for this window (called by `pump_events`). *>
fn void Window.handle_event(&self, xlib::XEvent* ev)
{
	switch (ev.type)
	{
		case xlib::CLIENT_MESSAGE:
			if (self.on_dnd_message(&ev.client)) return;
			if (ev.client.message_type == self.atoms.wm_protocols)
			{
				xlib::Atom protocol = (xlib::Atom)ev.client.l[0];
				if (protocol == self.atoms.wm_delete_window)
				{
					self.close_requested = true;
					self.send(window_event::close_requested());
				}
				else if (protocol == self.atoms.net_wm_ping)
				{
					xlib::XEvent reply = *ev;
					reply.client.window = self.root;
					xlib::send_event(self.display, self.root, 0, xlib::SUBSTRUCTURE_REDIRECT_MASK | xlib::SUBSTRUCTURE_NOTIFY_MASK, &reply);
				}
			}
			return;
		case xlib::DESTROY_NOTIFY:
			if (ev.map.window == self.window_id)
			{
				self.window_id = 0;
				self.destroyed = true;
				self.send(window_event::destroyed());
			}
			return;
		case xlib::EXPOSE:
			if (ev.expose.count == 0) self.repaint_requested = true;
			return;
		case xlib::CONFIGURE_NOTIFY:
			sz[<2>] size = { ev.configure.width, ev.configure.height };
			if (size != self.size_px)
			{
				self.repaint_requested = true;
				self.size_px = size;
				self.send(window_event::resized({ (uint)size.x, (uint)size.y }));
			}
			return;
		case xlib::MAP_NOTIFY:
			self.mapped = true;
			self.minimized = false;
			self.repaint_requested = true;
			return;
		case xlib::UNMAP_NOTIFY:
			self.mapped = false;
			if (self.want_visible) self.minimized = true;
			return;
		case xlib::PROPERTY_NOTIFY:
			if (self.incr.requestor && ev.property.window == self.incr.requestor)
			{
				self.on_incr_property(&ev.property);
				return;
			}
			if (ev.property.atom == self.atoms.wm_state) self.refresh_wm_state();
			if (ev.property.atom == self.atoms.net_wm_state) self.refresh_net_wm_state();
			return;
		case xlib::SELECTION_REQUEST:
			self.on_selection_request(&ev.selection_request);
			return;
		case xlib::SELECTION_CLEAR:
			self.drop_selection(ev.selection_clear.selection);
			return;
		case xlib::SELECTION_NOTIFY:
			if (ev.selection.selection == self.dnd.atoms.selection) self.on_dnd_selection(&ev.selection);
			return;
		case xlib::GENERIC_EVENT:
			self.on_generic_event(&ev.cookie);
			return;
		case xlib::KEY_PRESS:
		case xlib::KEY_RELEASE:
			self.last_event_time = ev.key.time;
		case xlib::BUTTON_PRESS:
		case xlib::BUTTON_RELEASE:
			self.last_event_time = ev.button.time;
	}
	self.on_input_event(ev);
}

<* Send a WindowEvent to the attached State (if any). *>
fn void Window.send(&self, WindowEvent event)
{
	if (self.state) self.state.on_window_event(self, &event);
}

<* Tell the State about the modifier keys of the latest input event (only when they changed). *>
fn void Window.sync_modifiers(&self, ModifiersState modifiers)
{
	if (modifiers == self.modifiers) return;
	self.modifiers = modifiers;
	if (self.state) self.state.update_modifiers(self, modifiers);
}

<* True if the key with `keycode` is held down (to flag auto-repeat). *>
fn bool Window.key_is_down(&self, uint keycode) => (self.keys_down[(keycode >> 3) & 31] & (char)(1 << (keycode & 7))) != 0;

<* Record whether the key with `keycode` is held down. *>
fn void Window.set_key_down(&self, uint keycode, bool down)
{
	char bit = (char)(1 << (keycode & 7));
	if (down)
	{
		self.keys_down[(keycode >> 3) & 31] |= bit;
	}
	else
	{
		self.keys_down[(keycode >> 3) & 31] &= ~bit;
	}
}

<*
 A key press or release as a winit KeyEvent: logical key from the layout, physical key from the unshifted keysym, text.
 While the input context has the focus, the text of a press comes from it (Xutf8LookupString: composed characters),
 and text it sends while composing - or on its own, as a key press with keycode 0 - is an Ime COMMIT (winit's rule).
*>
fn void Window.on_key(&self, xlib::XKeyEvent* ev, bool pressed)
{
	char[32] buf;
	xlib::KeySym translated;
	String ic_text;
	bool use_ic = pressed && self.xim.ic && self.xim.ic_focused;
	@pool()
	{
		if (use_ic)
		{
			ic_text = self.ic_lookup(tmem, ev, &translated);
			if (ev.keycode == 0 || self.xim.composing)
			{
				if (ic_text.len) self.commit_ime_text(ic_text);
				if (ev.keycode == 0) return;
			}
			if (!translated) xlib::lookup_string(ev, &buf, buf.len, &translated, null);
		}
		else
		{
			xlib::lookup_string(ev, &buf, buf.len, &translated, null);
		}
		self.on_key_translated(ev, pressed, translated, ic_text, use_ic);
	};
}

<* The rest of `on_key`, once the keysym (and, through the input context, the text) are known. *>
fn void Window.on_key_translated(&self, xlib::XKeyEvent* ev, bool pressed, xlib::KeySym translated, String ic_text, bool use_ic)
{
	xlib::KeySym unshifted = xlib::lookup_keysym(ev, 0);
	self.sync_modifiers(modifiers_state_after_key(ev.state, unshifted, pressed));
	bool repeat = pressed && self.key_is_down(ev.keycode);
	self.set_key_down(ev.keycode, pressed);
	@pool()
	{
		egui_winit::KeyEvent key = { .physical_code = ev.keycode, .state = pressed ? PRESSED : RELEASED, .repeat = repeat };
		if (try k = keysym_to_key(unshifted))
		{
			key.has_physical_key = true;
			key.physical_key = k;
		}
		if (try k = key_from_keysyms(unshifted, translated))
		{
			key.has_logical_key = true;
			key.logical_key = k;
		}
		if (use_ic)
		{
			// Composed text from the input context; control characters (e.g. ctrl+C gives 0x03) are dropped.
			if (ic_text.len && (ic_text.len > 1 || is_printable_char(ic_text[0]))) key.text = ic_text;
		}
		else if (pressed)
		{
			if (try c = keysym_to_char32(translated) && is_printable_char(c))
			{
				key.text = char32_to_string(tmem, c) ?? "";
			}
		}
		if (key.has_logical_key || key.has_physical_key || key.text.len) self.send(window_event::keyboard_input(key));
	};
}

<* Translate one X input event into egui_winit WindowEvents for the attached State. *>
fn void Window.on_input_event(&self, xlib::XEvent* ev)
{
	switch (ev.type)
	{
		case xlib::MOTION_NOTIFY:
			self.sync_modifiers(modifiers_state_from_x(ev.motion.state));
			self.pointer_in_window = true;
			if (self.cursor_grab == LOCKED)
			{
				self.on_locked_motion({ ev.motion.x, ev.motion.y });
				break;
			}
			self.send(window_event::cursor_moved({ (double)ev.motion.x, (double)ev.motion.y }));
		case xlib::ENTER_NOTIFY:
			self.pointer_in_window = true;
			self.send(window_event::cursor_entered());
			self.send(window_event::cursor_moved({ (double)ev.crossing.x, (double)ev.crossing.y }));
		case xlib::LEAVE_NOTIFY:
			// A grab starting (e.g. by the window manager) is not the pointer leaving.
			if (ev.crossing.mode == xlib::NOTIFY_GRAB) break;
			self.pointer_in_window = false;
			self.send(window_event::cursor_left());
		case xlib::BUTTON_PRESS:
		case xlib::BUTTON_RELEASE:
			bool pressed = ev.type == xlib::BUTTON_PRESS;
			self.sync_modifiers(modifiers_state_from_x(ev.button.state));
			if (try delta = wheel_delta(ev.button.button))
			{
				if (pressed) self.send(window_event::mouse_wheel_lines({ (double)delta.x, (double)delta.y }));
				break;
			}
			self.send(window_event::cursor_moved({ (double)ev.button.x, (double)ev.button.y }));
			self.send(window_event::mouse_input(pressed ? PRESSED : RELEASED, x_button_to_mouse_button(ev.button.button), (ushort)ev.button.button));
		case xlib::KEY_PRESS:
			self.on_key(&ev.key, true);
		case xlib::KEY_RELEASE:
			self.on_key(&ev.key, false);
		case xlib::FOCUS_IN:
		case xlib::FOCUS_OUT:
			// Keyboard grabs (e.g. while the WM drags the window) are not focus changes.
			if (ev.focus.mode == xlib::NOTIFY_GRAB || ev.focus.mode == xlib::NOTIFY_UNGRAB) break;
			if (ev.focus.detail == xlib::NOTIFY_POINTER) break;
			bool focused = ev.type == xlib::FOCUS_IN;
			if (!focused)
			{
				self.keys_down = {};
				self.sync_modifiers({});
				self.release_pointer_grab();
			}
			self.focused = focused;
			self.update_ic_focus();
			self.send(window_event::focused(focused));
			// A grab ends when the window loses the focus (like winit); take it again on return.
			if (focused && self.cursor_grab != NONE) (void)self.set_cursor_grab(self.cursor_grab);
	}
}


<*
 Start receiving XInput2 raw motion (XI_RawMotion on the root window) if the server has XInput 2.0: it becomes winit's
 `DeviceEvent::MouseMotion` (State.on_mouse_motion) while the window has the focus, and moves a LOCKED pointer.
*>
fn void Window.init_xinput2(&self)
{
	if (catch xext::load_xinput2()) return;
	CInt opcode, event, error;
	if (!xlib::query_extension(self.display, "XInputExtension", &opcode, &event, &error)) return;
	CInt major = 2;
	CInt minor = 0;
	if (xext::xi_query_version(self.display, &major, &minor) != 0 || major < 2) return;
	char[3] mask; // XIMaskLen(XI_RawMotion)
	mask[xext::XI_RAW_MOTION >> 3] |= (char)(1 << (xext::XI_RAW_MOTION & 7));
	xext::XIEventMask em = { xext::XI_ALL_MASTER_DEVICES, mask.len, &mask };
	if (xext::xi_select_events(self.display, self.root, &em, 1) != 0) return;
	self.xi2_opcode = opcode;
}

<* An extension event (GenericEvent): XInput2 raw motion becomes mouse motion for egui. *>
fn void Window.on_generic_event(&self, xlib::XGenericEventCookie* cookie)
{
	if (self.xi2_opcode < 0 || cookie.extension != self.xi2_opcode) return;
	if (!xlib::get_event_data(self.display, cookie)) return;
	defer xlib::free_event_data(self.display, cookie);
	if (cookie.evtype != xext::XI_RAW_MOTION || !cookie.data) return;
	xext::XIRawEvent* raw = cookie.data;
	if (!raw.valuators.mask || !raw.raw_values) return;
	double[<2>] delta = xext::raw_motion_delta(raw.valuators.mask[:raw.valuators.mask_len], raw.raw_values);
	if (delta == (double[<2>]){ 0, 0 } || !self.focused) return;
	if (self.state) self.state.on_mouse_motion(delta);
}

<*
 Pointer motion while LOCKED. With XInput2 the pointer is confined to a 1x1 window and raw motion carries the deltas;
 without it the pointer is warped back to where it was locked, and the jump is the delta.
*>
fn void Window.on_locked_motion(&self, int[<2>] pos)
{
	if (self.lock_window) return;
	int[<2>] delta = pos - self.lock_pos;
	if (delta == (int[<2>]){ 0, 0 }) return; // our own warp
	if (self.state) self.state.on_mouse_motion({ (double)delta.x, (double)delta.y });
	xlib::warp_pointer(self.display, 0, self.window_id, 0, 0, 0, 0, self.lock_pos.x, self.lock_pos.y);
	xlib::flush(self.display);
}
