<*
 accesskit_macos: the macOS adapter behind `egui_winit::AccessKitAdapter` (Rust: `accesskit_winit::Adapter` on macOS,
 platform_impl/macos.rs, with the handlers of `Adapter::with_event_loop_proxy` from accesskit_winit's lib.rs).

 A `WinitAdapter` installs a `SubclassingAdapter` on the window's NSView and reports what assistive technologies
 want as `egui_winit::AccessKitWindowEvent`s through an `AccessKitEventHandler` (Rust: the events sent through the
 event loop proxy): INITIAL_TREE_REQUESTED when VoiceOver first asks for the view's children, ACTION_REQUESTED for
 every action. macOS never deactivates (Rust's macOS adapter ignores the deactivation handler).

 egui_cocoa makes one per window (`Window.init`, unless `WindowOptions.disable_accesskit`) and hands it to the
 window's `State` (`State.init_accesskit`).
*>
module accesskit_macos @feat(MACOS);
import accesskit, egui, egui_winit, egui_cocoa::objc;

alias TreeUpdate @local = accesskit::TreeUpdate;
alias ActionRequest @local = accesskit::ActionRequest;

<* Sends INITIAL_TREE_REQUESTED (Rust: `WinitActivationHandler`). *>
struct WinitActivationHandler (accesskit::ActivationHandler)
{
	WinitAdapter* adapter;
}

<* Rust: `WinitActivationHandler::request_initial_tree` (always `None`: the tree comes with the next frame). *>
fn TreeUpdate? WinitActivationHandler.request_initial_tree(&self) @dynamic
{
	self.adapter.send({ .kind = INITIAL_TREE_REQUESTED });
	return accesskit::NOT_SET~;
}

<* Sends ACTION_REQUESTED (Rust: `WinitActionHandler`). *>
struct WinitActionHandler (accesskit::ActionHandler)
{
	WinitAdapter* adapter;
}

<* Rust: `WinitActionHandler::do_action`. *>
fn void WinitActionHandler.do_action(&self, ActionRequest* request) @dynamic
{
	self.adapter.send({ .kind = ACTION_REQUESTED, .request = *request });
}

<*
 The AccessKit adapter of one egui_cocoa window (Rust: `accesskit_winit::Adapter` on macOS). Made by
 `winit_adapter::new` (heap, it must not move), freed with `free`.
*>
struct WinitAdapter (egui_winit::AccessKitAdapter)
{
	SubclassingAdapter adapter;
	WinitActivationHandler activation_handler;
	WinitActionHandler action_handler;
	<* Receives the events (Rust: the event loop proxy). *>
	AccessKitEventHandler event_handler;
	void* user;
	Allocator allocator;
}

fn void WinitAdapter.send(&self, AccessKitWindowEvent event)
{
	if (self.event_handler) self.event_handler(&event, self.user);
}

<* Rust: `Adapter::update_if_active` (the update is borrowed). *>
fn void WinitAdapter.update_if_active(&self, AccessKitTreeUpdate* update) @dynamic
{
	if (try events = self.adapter.update_if_active(update)) events.raise();
}

<* Rust: `Adapter::process_event`: the window's focus is the tree's host focus. *>
fn void WinitAdapter.process_event(&self, WinitWindow window, WindowEvent* event) @dynamic
{
	if (event.kind != FOCUSED) return;
	if (try events = self.adapter.update_view_focus_state(event.focused)) events.raise();
}

<* Remove the adapter from the view and free it. *>
fn void WinitAdapter.free(&self)
{
	self.adapter.free();
	alloc::free(self.allocator, self);
}

module accesskit_macos::winit_adapter @feat(MACOS);
import accesskit_macos, egui_winit, egui_cocoa::objc;

<*
 Install an adapter on `view` (the window's NSView*), reporting to `event_handler(event, user)`. Must be called on
 the main thread, before the window is shown for the first time (Rust panics if it is visible). Rust:
 `Adapter::with_event_loop_proxy` / `with_direct_handlers`.
 @return? accesskit_macos::ALREADY_INSTANTIATED, accesskit_macos::KEY_VALUE_OBSERVED, accesskit_macos::SUBCLASS_FAILED, accesskit_macos::ACCESSIBILITY_UNAVAILABLE
*>
fn WinitAdapter*? new(ObjcId view, egui_winit::AccessKitEventHandler event_handler, void* user = null, Allocator allocator = mem)
{
	WinitAdapter* self = alloc::new(allocator, WinitAdapter);
	*self = { .event_handler = event_handler, .user = user, .allocator = allocator };
	self.activation_handler.adapter = self;
	self.action_handler.adapter = self;
	SubclassingAdapter? adapter = subclassing_adapter::new(view, &self.activation_handler, &self.action_handler, allocator);
	if (catch err = adapter)
	{
		alloc::free(allocator, self);
		return err~;
	}
	self.adapter = adapter;
	return self;
}
