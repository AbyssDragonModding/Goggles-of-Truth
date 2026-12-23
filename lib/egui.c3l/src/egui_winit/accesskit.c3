<*
 AccessKit for winit-style windows (Rust: the `accesskit` feature of egui-winit, and the `accesskit_winit` crate it
 re-exports).

 A platform adapter (UI Automation on Windows, AT-SPI on Linux, NSAccessibility on macOS; written by the window
 backends) implements `AccessKitAdapter` for one window and is handed to `State.init_accesskit`. Each frame,
 `State.handle_platform_output` gives it egui's `PlatformOutput.accesskit_update` through `update_if_active`, and
 `State.on_window_event` lets it see every window event first (`process_event`).

 In the other direction the adapter reports what assistive technologies want as `AccessKitWindowEvent`s, through the
 `AccessKitEventHandler` it was made with (Rust: the `accesskit_winit::Event`s sent through the event loop proxy):
 - INITIAL_TREE_REQUESTED: a screen reader started listening: call `Context.enable_accesskit` and repaint, so the
   next frame produces a tree;
 - ACTION_REQUESTED: pass the request to `State.on_accesskit_action_request` and repaint;
 - ACCESSIBILITY_DEACTIVATED: nothing is listening any more (`Context.disable_accesskit` may be called).
*>
module egui_winit @feat(!WASM);
import egui;

<*
 The AccessKit platform adapter of one window. Rust: `accesskit_winit::Adapter`.

 The window backend that makes it owns it: the `State` it is given to only borrows it.
*>
interface AccessKitAdapter
{
	<*
	 Let the adapter see a window event before egui does (focus changes, resizes, ...).
	 Rust: `accesskit_winit::Adapter::process_event`.
	*>
	fn void process_event(WinitWindow window, WindowEvent* event);
	<*
	 Hand the tree update of a frame to the adapter, if an assistive technology is listening (otherwise the update is
	 ignored). The update is only borrowed for the call: the adapter copies what it keeps.
	 Rust: `accesskit_winit::Adapter::update_if_active`.
	*>
	fn void update_if_active(AccessKitTreeUpdate* update);
}

<* What an assistive technology wants from a window. Rust: `accesskit_winit::WindowEvent`. *>
enum AccessKitWindowEventKind : char
{
	<* An assistive technology started listening: the app should produce a full tree. *>
	INITIAL_TREE_REQUESTED,
	<* An assistive technology asked for an action (`AccessKitWindowEvent.request`). *>
	ACTION_REQUESTED,
	<* Assistive technologies stopped listening. *>
	ACCESSIBILITY_DEACTIVATED,
}

<* An event from an `AccessKitAdapter`. Rust: `accesskit_winit::Event` (the window is the adapter's own). *>
struct AccessKitWindowEvent
{
	AccessKitWindowEventKind kind;
	<* ACTION_REQUESTED: the request (its `VALUE` string is owned by the adapter for the duration of the call). *>
	AccessKitActionRequest request;
}

<* Receives the events of an `AccessKitAdapter` (Rust: the event loop proxy given to `Adapter::with_event_loop_proxy`). *>
alias AccessKitEventHandler = fn void(AccessKitWindowEvent* event, void* user);
