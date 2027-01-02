<*
 AccessKit for egui_cocoa windows (Rust: `accesskit_winit`'s macOS backend, `platform_impl/macos.rs`, which wraps
 `accesskit_macos::SubclassingAdapter`). `Window.init_accesskit` gives the window an `accesskit_macos::WinitAdapter`:
 the content view is dynamically subclassed so VoiceOver finds egui's tree through it, and the adapter is exposed to
 egui_winit as its `AccessKitAdapter`.

 - `Window.init` calls `init_accesskit` itself, before the window is shown (unless
   `WindowOptions.disable_accesskit`): AppKit starts observing the view with key-value observing once it is on screen,
   and a view observed before the adapter cannot be subclassed. A later call only sets the
   event handler (when one is given).
 - egui's tree updates arrive through `AccessKitAdapter.update_if_active` (from `State.handle_platform_output`);
   focus changes through `AccessKitAdapter.process_event` (FOCUSED events, from `State.on_window_event`).
 - What VoiceOver asks for becomes `AccessKitWindowEvent`s, on the main thread (AppKit calls the accessibility
   methods there). Without a handler they get eframe's default handling: enable AccessKit in the egui context and
   repaint (INITIAL_TREE_REQUESTED), or feed the action request to the window's `State` (ACTION_REQUESTED).
*>
module egui_cocoa @feat(MACOS);
import egui, egui_winit, egui_cocoa::objc, accesskit_macos;

<*
 Expose egui's accessibility tree to VoiceOver (Rust: `State::init_accesskit` with
 `accesskit_winit::Adapter::with_event_loop_proxy`). `handler` (with `user`) gets the AccessKit events; null gives
 eframe's handling (see the module docs). The adapter is attached to the window's `State` now or when it is attached,
 and freed by `destroy`; `allocator` holds it. Without accessibility support (no NSAccessibilityElement, or the view
 is already observed with key-value observing) the window simply has no adapter.
*>
fn void Window.init_accesskit(&self, AccessKitEventHandler handler = null, void* user = null, Allocator allocator = mem)
{
	if (handler || !self.accesskit)
	{
		self.accesskit_handler = handler;
		self.accesskit_user = user;
	}
	if (self.accesskit || !self.ns_view) return;
	accesskit_macos::WinitAdapter*? adapter = accesskit_macos::winit_adapter::new(self.ns_view, &on_accesskit_event, self, allocator);
	if (catch adapter) return;
	self.accesskit = adapter;
	if (self.state) self.state.init_accesskit(adapter);
}

<* The window's AccessKit adapter (null: none). *>
fn accesskit_macos::WinitAdapter* Window.accesskit_adapter(&self) => self.accesskit;

<* Release the AccessKit adapter and restore the view's class (from `destroy`, before the view is released). *>
fn void Window.free_accesskit(&self)
{
	if (!self.accesskit) return;
	if (self.state && self.state.accesskit == (AccessKitAdapter)self.accesskit) self.state.accesskit = null;
	self.accesskit.free();
	self.accesskit = null;
}

<* What VoiceOver asked for: the window's handler, or eframe's handling of `accesskit_winit::Event`. *>
fn void on_accesskit_event(AccessKitWindowEvent* event, void* user) @local
{
	Window* w = user;
	if (w.accesskit_handler)
	{
		w.accesskit_handler(event, w.accesskit_user);
		return;
	}
	switch (event.kind)
	{
		case INITIAL_TREE_REQUESTED:
			if (w.state && w.state.egui_ctx_) w.state.egui_ctx_.enable_accesskit();
			w.repaint_requested = true;
			w.wake();
		case ACTION_REQUESTED:
			if (w.state) w.state.on_accesskit_action_request(event.request);
			w.repaint_requested = true;
			w.wake();
		case ACCESSIBILITY_DEACTIVATED:
			break;
	}
}
