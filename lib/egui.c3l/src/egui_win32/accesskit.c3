<*
 AccessKit for egui_win32 windows (Rust: `accesskit_winit`'s Windows backend, `platform_impl/windows.rs`, which wraps
 `accesskit_windows`). `Window.init_accesskit` gives the window an `AccessKitWin32`: the UI Automation adapter of
 `accesskit_windows`, exposed to egui_winit as its `AccessKitAdapter`.

 - Assistive technologies find the tree through WM_GETOBJECT, answered in `Window.on_message` (Rust uses a
   `SubclassingAdapter`; this window has its own window procedure, so it calls `Adapter.handle_wm_getobject`).
 - Focus changes (WM_SETFOCUS / WM_KILLFOCUS, the modal size/move and menu loops) go to
   `Adapter.update_window_focus_state`, like the subclassing adapter does.
 - egui's tree updates arrive through `AccessKitAdapter.update_if_active` (from `State.handle_platform_output`).
 - What assistive technologies ask for becomes `AccessKitWindowEvent`s. UIA asks for the initial tree on the window's
   thread but for actions on its own threads, so both are queued and posted to the window (WM_ACCESSKIT_EVENTS) and
   handed to the event handler on the window's thread (Rust: `EventLoopProxy::send_event`). Without a handler they
   get eframe's default handling: enable AccessKit in the egui context and repaint, or feed the action request to the
   window's `State`.
*>
module egui_win32 @feat(WIN32);
import egui, egui_winit, accesskit, accesskit_windows, std::thread, std::collections::list;

<* The private message that tells the window AccessKit events are queued (WM_APP + 0x4B). *>
const uint WM_ACCESSKIT_EVENTS = ffi::WM_APP + 0x4B;

<*
 The AccessKit adapter of a `Window` (Rust: `accesskit_winit::Adapter` on Windows). Owned by the window
 (`Window.init_accesskit`, freed by `Window.destroy`); the window's `State` borrows it.
*>
struct AccessKitWin32 (AccessKitAdapter, accesskit::ActivationHandler, accesskit::ActionHandler)
{
	Window* window;
	accesskit_windows::Adapter adapter;
	<* Receives the events on the window's thread (null: the default handling, see the module docs). *>
	AccessKitEventHandler handler;
	void* user;
	<* Guards `pending` (actions arrive on UIA's threads). *>
	Mutex pending_lock;
	<* Queued events; ACTION_REQUESTED requests own a `mem` copy of their VALUE string. *>
	List{AccessKitWindowEvent} pending;
	Allocator allocator;
}

<* Rust: `accesskit_winit::Adapter::process_event` (a no-op on Windows: focus comes from the window procedure). *>
fn void AccessKitWin32.process_event(&self, WinitWindow window, WindowEvent* event) @dynamic
{
}

<* Apply egui's tree update and raise the resulting UIA events. Rust: `Adapter::update_if_active`. *>
fn void AccessKitWin32.update_if_active(&self, AccessKitTreeUpdate* update) @dynamic
{
	if (try events = self.adapter.update_if_active(update)) events.raise();
}

<* The window's focus changed (raises the resulting UIA events). *>
fn void AccessKitWin32.update_window_focus_state(&self, bool is_focused)
{
	if (try events = self.adapter.update_window_focus_state(is_focused)) events.raise();
}

<* Queue `event` for the window's thread and wake it. *>
fn void AccessKitWin32.post(&self, AccessKitWindowEvent event)
{
	self.pending_lock.lock();
	self.pending.push(event);
	self.pending_lock.unlock();
	if (self.window.handle) ffi::post_message_w(self.window.handle, WM_ACCESSKIT_EVENTS, 0, 0);
}

<*
 Called by the adapter inside WM_GETOBJECT: ask the app for a tree (INITIAL_TREE_REQUESTED). The tree is sent later
 through `update_if_active`, so this answers "none" (the adapter serves a placeholder until then).
 Rust: `accesskit_winit`'s `WinitActivationHandler`.
*>
fn accesskit::TreeUpdate? AccessKitWin32.request_initial_tree(&self) @dynamic
{
	self.post({ .kind = INITIAL_TREE_REQUESTED });
	return accesskit::NOT_SET~;
}

<* Called by the adapter on a UIA thread: queue the request. Rust: `accesskit_winit`'s `WinitActionHandler`. *>
fn void AccessKitWin32.do_action(&self, accesskit::ActionRequest* request) @dynamic
{
	self.post({ .kind = ACTION_REQUESTED, .request = request.copy(mem) });
}

<* eframe's handling of an event (Rust: `eframe::native::epi_integration::EpiIntegration::on_accesskit_event`). *>
fn void AccessKitWin32.default_handle(&self, AccessKitWindowEvent* event)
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

<* Hand the queued events to the handler (on the window's thread, from WM_ACCESSKIT_EVENTS). *>
fn void AccessKitWin32.dispatch_pending(&self)
{
	self.pending_lock.lock();
	List{AccessKitWindowEvent} events = self.pending;
	self.pending = {};
	self.pending.init(mem);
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
		if (event.kind == ACTION_REQUESTED) event.request.free(mem);
	}
	events.free();
}

<* Release the adapter (providers UIA still holds become unavailable) and the queue. *>
fn void AccessKitWin32.free(&self)
{
	self.adapter.free();
	self.pending_lock.lock();
	foreach (&event : self.pending) if (event.kind == ACTION_REQUESTED) event.request.free(mem);
	self.pending.free();
	self.pending_lock.unlock();
	self.pending_lock.destroy();
	alloc::free(self.allocator, self);
}

<*
 Expose egui's accessibility tree to assistive technologies through UI Automation (Rust: `State::init_accesskit` with
 `accesskit_winit::Adapter::with_event_loop_proxy`). `handler` (with `user`) gets the AccessKit events on this
 window's thread; null gives eframe's handling (see the module docs). The adapter is attached to the window's `State`
 now or when it is attached, and freed by `destroy`. Must not be called while handling WM_GETOBJECT.
*>
fn void Window.init_accesskit(&self, AccessKitEventHandler handler = null, void* user = null, Allocator allocator = mem)
{
	if (self.accesskit) return;
	AccessKitWin32* ak = alloc::new(allocator, AccessKitWin32, {
		.window = self,
		.handler = handler,
		.user = user,
		.allocator = allocator,
	});
	ak.pending_lock.init()!!;
	ak.pending.init(mem);
	ak.adapter = accesskit_windows::adapter::new(self.handle, self.focused, ak, allocator);
	self.accesskit = ak;
	if (self.state) self.state.init_accesskit(ak);
}

<* The window's AccessKit adapter (null: `init_accesskit` was not called). *>
fn AccessKitWin32* Window.accesskit_adapter(&self) => self.accesskit;

<* WM_GETOBJECT: the UIA root provider, or `NOT_HANDLED` for DefWindowProc. *>
fn iptr? Window.on_get_object(&self, uptr wparam, iptr lparam)
{
	if (!self.accesskit) return accesskit_windows::NOT_HANDLED~;
	accesskit_windows::WmGetObjectResult result = self.accesskit.adapter.handle_wm_getobject(wparam, lparam, self.accesskit)!;
	return result.into_lresult();
}

<* Tell the AccessKit adapter whether the window has the focus. *>
fn void Window.accesskit_focus(&self, bool focused)
{
	if (self.accesskit) self.accesskit.update_window_focus_state(focused);
}

<* Release the AccessKit adapter (from `destroy`). *>
fn void Window.free_accesskit(&self)
{
	if (!self.accesskit) return;
	if (self.state && self.state.accesskit == (AccessKitAdapter)self.accesskit) self.state.accesskit = null;
	self.accesskit.free();
	self.accesskit = null;
}
