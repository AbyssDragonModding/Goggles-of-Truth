<*
 egui_x11 connection: the X Display connection the windows of the process share (winit's one connection per event
 loop), so several windows (egui viewports) can live in one process.

 Every `Window` registers with a `Connection`. By default that is the process-wide shared connection, opened by the
 first window and closed when the last one is destroyed (reference counted), so windows can be created and destroyed
 in any order. `pump_events` on ANY window of a connection drains the whole connection and hands each event to the
 window it is for (by the event's window, the INCR requestor of a transfer, or - for XInput2 raw motion, which is
 not tied to a window - the focused window). The wake pipe and the input method (XIM; each window has its own input
 context) belong to the connection too, so `wake()` on any window interrupts a `pump_events` of any other.

 `WindowOptions.private_connection` gives a window a connection of its own (a separate X client, pumped only by that
 window): what tests use to play another application (clipboard, drag and drop between clients).

 The shared connection is not thread-safe (no XInitThreads): use its windows from one thread (`wake()` excepted).
*>
module egui_x11 @feat(LINUX);
import egui_x11::xlib, std::collections::list;

<* A Display connection and the windows that use it. *>
struct Connection
{
	void* display;            // Display*, owned
	int refs;                 // windows using the connection
	int x_fd;                 // ConnectionNumber(display)
	int[2] wake_pipe;         // [read, write], non-blocking; -1 = none
	void* im;                 // XIM shared by the windows' input contexts (ime.c3); null = none / not opened yet
	bool im_tried;            // XOpenIM was attempted (do it once)
	List{Window*} windows;    // the windows registered on the connection
}

Connection g_shared @local;   // the process-wide connection (display = null while no window uses it)

<*
 The connection for a new window: the shared one (opened on first use), or a new private one (heap).
 @return? DISPLAY_UNAVAILABLE
*>
fn Connection*? acquire_connection(bool private_connection) @private
{
	if (!private_connection && g_shared.display)
	{
		g_shared.refs++;
		return &g_shared;
	}
	void* display = xlib::open_display(null);
	if (!display) return DISPLAY_UNAVAILABLE~;
	Connection* c = private_connection ? mem::new(Connection) : &g_shared;
	*c = { .display = display, .refs = 1, .x_fd = xlib::connection_number(display), .wake_pipe = { -1, -1 } };
	c.windows.init(mem);
	CInt[2] fds;
	if (xlib::sys_pipe2(&fds, xlib::O_NONBLOCK | xlib::O_CLOEXEC) == 0) c.wake_pipe = { fds[0], fds[1] };
	return c;
}

<* Drop one reference; the last one closes the input method, the pipe and the display (and frees a private connection). *>
fn void Connection.release(&self) @private
{
	if (--self.refs > 0) return;
	if (self.im) xlib::close_im(self.im);
	if (self.wake_pipe[0] >= 0) xlib::sys_close(self.wake_pipe[0]);
	if (self.wake_pipe[1] >= 0) xlib::sys_close(self.wake_pipe[1]);
	if (self.display) xlib::close_display(self.display);
	self.windows.free();
	bool shared = self == &g_shared;
	*self = { .wake_pipe = { -1, -1 }, .x_fd = -1 };
	if (!shared) free(self);
}

<* True if `window` is a live window on the connection. *>
fn bool Connection.has_window(&self, Window* window)
{
	foreach (w : self.windows) if (w == window) return true;
	return false;
}

<* Our window with the X window id `id` (its top-level window, LOCKED pointer window, or INCR requestor), or null. *>
fn Window* Connection.find_window(&self, xlib::XWindow id)
{
	if (!id) return null;
	foreach (w : self.windows) if (w.window_id == id) return w;
	foreach (w : self.windows) if (w.lock_window == id || w.incr.requestor == id) return w;
	return null;
}

<* The window an event is for, or null (an event for a window that is gone). *>
fn Window* Connection.route(&self, xlib::XEvent* ev)
{
	if (ev.type == xlib::GENERIC_EVENT)
	{
		// XInput2 raw motion is selected on the root window: it is for the window with the keyboard focus.
		foreach (w : self.windows) if (w.focused) return w;
		return null;
	}
	return self.find_window(ev.any_event.window);
}

<* Handle all pending X events of every window of the connection; true if there was at least one. *>
fn bool Connection.drain_events(&self)
{
	bool got_any = false;
	while (self.display && xlib::pending(self.display) > 0)
	{
		got_any = true;
		xlib::XEvent ev;
		xlib::next_event(self.display, &ev);
		// The input method sees every event first; the ones it consumes (keys it composes) go no further.
		if (self.im && xlib::filter_event(&ev, xlib::NONE)) continue;
		Window* w = self.route(&ev);
		if (w) w.handle_event(&ev);
	}
	return got_any;
}

<* Empty the wake pipe; true if something was in it. *>
fn bool Connection.drain_wake_pipe(&self)
{
	if (self.wake_pipe[0] < 0) return false;
	bool got = false;
	char[64] buf;
	while (xlib::sys_read(self.wake_pipe[0], &buf, buf.len) > 0) got = true;
	return got;
}

<* Number of windows using the shared connection (0 = it is closed). *>
fn int shared_connection_window_count() => g_shared.display ? (int)g_shared.windows.len() : 0;
