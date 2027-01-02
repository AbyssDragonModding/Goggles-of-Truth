<*
 AccessKit for egui_x11 windows (Rust: `accesskit_winit`'s Unix backend, `platform_impl/unix.rs`, which wraps
 `accesskit_unix`). `Window.init_accesskit` gives the window an `AccessKitX11`: the AT-SPI adapter of
 `accesskit_unix`, exposed to egui_winit as its `AccessKitAdapter`.

 - egui's tree updates arrive through `AccessKitAdapter.update_if_active` (from `State.handle_platform_output`).
 - `process_event` keeps the adapter's window bounds and focus up to date from MOVED / RESIZED / FOCUSED, as Rust does.
 - What assistive technologies ask for (the initial tree, actions, deactivation) comes from accesskit_unix's worker
   thread. It is queued and the window is woken (`Window.wake`); `pump_events` hands the events to the event handler
   on the window's thread (Rust: `EventLoopProxy::send_event`). Without a handler they get eframe's default handling:
   enable AccessKit in the egui context and repaint, feed the action request to the window's `State`, or disable
   AccessKit.

 Without a session bus, libdbus-1 or an AT-SPI registry nothing is ever requested and egui never builds its tree.
*>
module egui_x11 @feat(LINUX);
import egui, egui_winit, accesskit, accesskit_unix, std::thread, std::collections::list;

<*
 The AccessKit adapter of a `Window` (Rust: `accesskit_winit::Adapter` on Unix). Owned by the window
 (`Window.init_accesskit`, freed by `Window.destroy`); the window's `State` borrows it.
*>
struct AccessKitX11 (AccessKitAdapter, accesskit::ActivationHandler, accesskit::ActionHandler, accesskit::DeactivationHandler)
{
	Window* window;
	accesskit_unix::Adapter adapter;
	<* Receives the events on the window's thread (null: the default handling, see the module docs). *>
	AccessKitEventHandler handler;
	void* user;
	<* Guards `pending` (events arrive on accesskit_unix's worker thread). *>
	Mutex pending_lock;
	<* Queued events; ACTION_REQUESTED requests own a copy of their VALUE string (`allocator`). *>
	List{AccessKitWindowEvent} pending;
	Allocator allocator;
}

<* The window bounds of the adapter, from the window (Rust: `platform_impl/unix.rs`'s `set_root_window_bounds`). *>
fn void AccessKitX11.update_bounds(&self, WinitWindow window, int[<2>] outer_position, uint[<2>] inner_size)
{
	uint[<2>] outer_size = window.outer_size();
	int[<2>] inner_position = window.inner_position() ?? { 0, 0 };
	accesskit::Rect outer = accesskit::rect::from_origin_size({ outer_position.x, outer_position.y }, { outer_size.x, outer_size.y });
	accesskit::Rect inner = accesskit::rect::from_origin_size({ inner_position.x, inner_position.y }, { inner_size.x, inner_size.y });
	self.adapter.set_root_window_bounds(outer, inner);
}

<* Rust: `accesskit_winit::Adapter::process_event` (Unix: window bounds and focus). *>
fn void AccessKitX11.process_event(&self, WinitWindow window, WindowEvent* event) @dynamic
{
	switch (event.kind)
	{
		case MOVED:
			self.update_bounds(window, event.position, window.inner_size());
		case RESIZED:
			self.update_bounds(window, window.outer_position() ?? { 0, 0 }, event.size);
		case FOCUSED:
			self.adapter.update_window_focus_state(event.focused);
		default:
			break;
	}
}

<* Apply egui's tree update (borrowed). Rust: `Adapter::update_if_active`. *>
fn void AccessKitX11.update_if_active(&self, AccessKitTreeUpdate* update) @dynamic => self.adapter.update_if_active(update);

<* Queue `event` for the window's thread and wake it. *>
fn void AccessKitX11.post(&self, AccessKitWindowEvent event)
{
	self.pending_lock.lock();
	self.pending.push(event);
	self.pending_lock.unlock();
	self.window.wake();
}

<*
 Called on the worker thread when an assistive technology appears: ask the app for a tree (INITIAL_TREE_REQUESTED).
 The tree is sent later through `update_if_active`, so this answers "none" (the adapter waits for it).
 Rust: `accesskit_winit`'s `WinitActivationHandler`.
*>
fn accesskit::TreeUpdate? AccessKitX11.request_initial_tree(&self) @dynamic
{
	self.post({ .kind = INITIAL_TREE_REQUESTED });
	return accesskit::NOT_SET~;
}

<* Called on the worker thread: queue the request. Rust: `accesskit_winit`'s `WinitActionHandler`. *>
fn void AccessKitX11.do_action(&self, accesskit::ActionRequest* request) @dynamic
{
	self.post({ .kind = ACTION_REQUESTED, .request = request.copy(self.allocator) });
}

<* Called on the worker thread when assistive technologies are gone. Rust: `WinitDeactivationHandler`. *>
fn void AccessKitX11.deactivate_accessibility(&self) @dynamic => self.post({ .kind = ACCESSIBILITY_DEACTIVATED });

<* eframe's handling of an event (Rust: `eframe::native::epi_integration::EpiIntegration::on_accesskit_event`). *>
fn void AccessKitX11.default_handle(&self, AccessKitWindowEvent* event)
{
	egui_winit::State* state = self.window.state;
	egui::Context* ctx = state ? state.egui_ctx() : null;
	switch (event.kind)
	{
		case INITIAL_TREE_REQUESTED:
			if (ctx)
			{
				ctx.enable_accesskit();
				ctx.request_repaint();
			}
		case ACTION_REQUESTED:
			if (state) state.on_accesskit_action_request(event.request);
			if (ctx) ctx.request_repaint();
		case ACCESSIBILITY_DEACTIVATED:
			if (ctx) ctx.disable_accesskit();
	}
}

<* Hand the queued events to the handler (on the window's thread, from `pump_events`). *>
fn void AccessKitX11.dispatch_pending(&self)
{
	self.pending_lock.lock();
	if (!self.pending.len())
	{
		self.pending_lock.unlock();
		return;
	}
	List{AccessKitWindowEvent} events = self.pending;
	self.pending = {};
	self.pending.init(self.allocator);
	self.pending_lock.unlock();
	foreach (&event : events)
	{
		if (self.handler)
		{
			self.handler(event, self.user);
		}
		else
		{
			self.default_handle(event);
		}
		if (event.kind == ACTION_REQUESTED) event.request.free(self.allocator);
	}
	events.free();
}

<* Release the adapter (the AT-SPI objects of the window disappear) and the queue. *>
fn void AccessKitX11.free(&self)
{
	self.adapter.free();
	self.pending_lock.lock();
	foreach (&event : self.pending) if (event.kind == ACTION_REQUESTED) event.request.free(self.allocator);
	self.pending.free();
	self.pending_lock.unlock();
	self.pending_lock.destroy();
	alloc::free(self.allocator, self);
}

<*
 Expose egui's accessibility tree to assistive technologies through AT-SPI (Rust: `State::init_accesskit` with
 `accesskit_winit::Adapter::with_event_loop_proxy`). `handler` (with `user`) gets the AccessKit events on this
 window's thread; null gives eframe's handling (see the module docs). The adapter is attached to the window's `State`
 now or when it is attached, and freed by `destroy`. `allocator` holds the adapter and its queued requests (the
 queue is filled from accesskit_unix's worker thread, so it must be thread-safe, like the default heap).
*>
fn void Window.init_accesskit(&self, AccessKitEventHandler handler = null, void* user = null, Allocator allocator = mem)
{
	if (self.accesskit) return;
	AccessKitX11* ak = alloc::new(allocator, AccessKitX11, {
		.window = self,
		.handler = handler,
		.user = user,
		.allocator = allocator,
	});
	ak.pending_lock.init()!!;
	ak.pending.init(allocator);
	ak.adapter = accesskit_unix::adapter::new(ak, ak, ak, allocator);
	// Rust: the adapter starts from the window's current bounds and focus.
	if (try outer_position = self.outer_position()) ak.update_bounds(self, outer_position, self.inner_size());
	ak.adapter.update_window_focus_state(self.focused);
	self.accesskit = ak;
	if (self.state) self.state.init_accesskit(ak);
}

<* The window's AccessKit adapter (null: `init_accesskit` was not called). *>
fn AccessKitX11* Window.accesskit_adapter(&self) => self.accesskit;

<* Deliver the queued AccessKit events of every window of this window's connection (from `pump_events`). *>
fn void Window.dispatch_accesskit_events(&self)
{
	if (!self.conn)
	{
		if (self.accesskit) self.accesskit.dispatch_pending();
		return;
	}
	foreach (w : self.conn.windows) if (w.accesskit) w.accesskit.dispatch_pending();
}

<* Release the AccessKit adapter (from `destroy`). *>
fn void Window.free_accesskit(&self)
{
	if (!self.accesskit) return;
	if (self.state && self.state.accesskit == (AccessKitAdapter)self.accesskit) self.state.accesskit = null;
	self.accesskit.free();
	self.accesskit = null;
}
