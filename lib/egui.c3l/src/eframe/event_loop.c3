<*
 The event loop parts of Rust eframe's `epi.rs` and `native/winit_integration.rs` that have no winit here:
 `EventLoopBuilder` (the platform settings of winit's `EventLoopBuilder` that the C3 window backends have),
 `EventLoopBuilderHook` / `NativeOptions.event_loop_builder`, and `UserEvent`, the custom event of eframe's event loop
 (sent by egui's request-repaint callback, from any thread, and handled by the runner's `pump`).
*>
module eframe @feat(!WASM);
import egui, std::thread, std::collections::list @norecurse;

<* How the app shows in the Dock and the menu bar on macOS (Rust winit: `ActivationPolicy`). *>
enum ActivationPolicy : char
{
	REGULAR,     // an ordinary app in the Dock, with a menu bar (the default)
	ACCESSORY,   // no Dock icon and no menu bar, but it may activate windows
	PROHIBITED,  // no Dock icon, may not activate windows
}

<*
 What can be configured before the event loop is built (Rust: winit's `EventLoopBuilder<UserEvent>` with its platform
 extension traits). Start from `event_loop_builder::default_()`; `NativeOptions.event_loop_builder` gets it before
 the first window is opened. The settings apply to the NATIVE window backend (egui_win32 / egui_x11 / egui_cocoa);
 GLFW and SDL3 run their own event loops.
*>
struct EventLoopBuilder
{
	<*
	 Allow the event loop to run on another thread than the main one (Rust: `with_any_thread`, Windows / X11 /
	 Wayland). The C3 backends do not check the thread, so this is always allowed; kept for API parity.
	*>
	bool any_thread;
	<*
	 Windows: make the process per-monitor DPI aware when the first window is opened (Rust: `with_dpi_aware`, default
	 true). With false the application manifest decides.
	*>
	bool dpi_aware;
	<*
	 Windows: called with each `MSG*` the event loop takes from the queue, before it is translated and dispatched;
	 return true to drop the message (Rust: `with_msg_hook`). Null: none.
	*>
	MsgHookFn msg_hook;
	<* Passed to `msg_hook`. *>
	void* msg_hook_user;
	<* macOS: the activation policy of NSApp (Rust: `with_activation_policy`, default REGULAR). *>
	ActivationPolicy activation_policy;
	<* macOS: create the default menu (Hide, Quit) if the app has no main menu (Rust: `with_default_menu`, default true). *>
	bool default_menu;
	<*
	 macOS: activate the app when a window opens or is focused, even while another app is active (Rust:
	 `with_activate_ignoring_other_apps`, default true).
	*>
	bool activate_ignoring_other_apps;
}

<*
 Hook into the building of an event loop before it is run (Rust: `eframe::EventLoopBuilderHook`). You can configure
 any platform specific details required on top of the default configuration done by eframe.
*>
alias EventLoopBuilderHook = fn void(EventLoopBuilder* builder, void* user);

<*
 Windows: the message hook of `EventLoopBuilder.msg_hook`: gets each `MSG*` before it is translated and dispatched;
 true drops the message (Rust winit: the callback of `with_msg_hook`).
*>
alias MsgHookFn = fn bool(void* msg, void* user);

<* Rust: `EventLoopBuilderExtWindows::with_msg_hook`. *>
fn EventLoopBuilder* EventLoopBuilder.with_msg_hook(&self, MsgHookFn hook, void* user = null)
{
	self.msg_hook = hook;
	self.msg_hook_user = user;
	return self;
}

<* Rust: `EventLoopBuilderExtWindows::with_any_thread` (and the X11 / Wayland ones). *>
fn EventLoopBuilder* EventLoopBuilder.with_any_thread(&self, bool any_thread)
{
	self.any_thread = any_thread;
	return self;
}

<* Rust: `EventLoopBuilderExtWindows::with_dpi_aware`. *>
fn EventLoopBuilder* EventLoopBuilder.with_dpi_aware(&self, bool dpi_aware)
{
	self.dpi_aware = dpi_aware;
	return self;
}

<* Rust: `EventLoopBuilderExtMacOS::with_activation_policy`. *>
fn EventLoopBuilder* EventLoopBuilder.with_activation_policy(&self, ActivationPolicy policy)
{
	self.activation_policy = policy;
	return self;
}

<* Rust: `EventLoopBuilderExtMacOS::with_default_menu`. *>
fn EventLoopBuilder* EventLoopBuilder.with_default_menu(&self, bool default_menu)
{
	self.default_menu = default_menu;
	return self;
}

<* Rust: `EventLoopBuilderExtMacOS::with_activate_ignoring_other_apps`. *>
fn EventLoopBuilder* EventLoopBuilder.with_activate_ignoring_other_apps(&self, bool ignore)
{
	self.activate_ignoring_other_apps = ignore;
	return self;
}

<* Give the settings to the window backend, before its first window is opened. *>
fn void EventLoopBuilder.apply(&self, WindowBackend backend) @private
{
	if (backend == NATIVE) apply_event_loop_builder(self);
}

<* What a `UserEvent` is (Rust: the variants of `UserEvent`). *>
enum UserEventKind : char
{
	REQUEST_REPAINT,   // Rust: `UserEvent::RequestRepaint`
}

<*
 The custom event eframe uses with the event loop (Rust: `eframe::UserEvent`). egui's request-repaint callback sends
 one (from any thread) and wakes the event loop; the runner then schedules the repaint. Rust's
 `AccessKitActionRequest` variant belongs to AccessKit and is not part of this enum.
*>
struct UserEvent
{
	UserEventKind kind;
	<* REQUEST_REPAINT: what to repaint. *>
	ViewportId viewport_id;
	<* REQUEST_REPAINT: when to repaint, in seconds of the runner's clock (`egui_winit::State.time`; Rust: an `Instant`). *>
	double when;
	<* REQUEST_REPAINT: what the cumulative pass number was when the repaint was _requested_. *>
	ulong cumulative_pass_nr;
}

<* Constructors of `UserEvent`. *>
module eframe::user_event @feat(!WASM);
import eframe, egui;

<* A repaint request (Rust: `UserEvent::RequestRepaint { viewport_id, when, cumulative_pass_nr }`). *>
fn UserEvent request_repaint(ViewportId viewport_id, double when, ulong cumulative_pass_nr)
	=> { .kind = REQUEST_REPAINT, .viewport_id = viewport_id, .when = when, .cumulative_pass_nr = cumulative_pass_nr };

<* Constructors of `EventLoopBuilder`. *>
module eframe::event_loop_builder @feat(!WASM);
import eframe;

<* winit's defaults: DPI aware, REGULAR activation policy, default menu, activating ignoring other apps. *>
fn EventLoopBuilder default_()
{
	EventLoopBuilder b = { .dpi_aware = true, .activation_policy = REGULAR, .default_menu = true, .activate_ignoring_other_apps = true };
	return b;
}

module eframe @feat(!WASM);
import egui, std::thread, std::collections::list @norecurse;

<*
 The queue of `UserEvent`s between egui's request-repaint callback (any thread) and the runner (Rust: the event loop
 proxy). `wake` is called after each push to wake a waiting event loop.
*>
struct UserEventQueue
{
	Mutex mutex;
	List{UserEvent} events;
	<* Wakes the event loop (safe from any thread); null: none. *>
	WakeFn wake;
	void* wake_user;
}

<* Wakes an event loop that waits for events (from any thread). *>
alias WakeFn = fn void(void* user);

<* Start the queue; its list is allocated with `allocator`. Free with `free`. *>
fn void UserEventQueue.init(&self, WakeFn wake, void* wake_user, Allocator allocator = mem)
{
	*self = { .wake = wake, .wake_user = wake_user };
	(void)self.mutex.init();
	self.events.init(allocator);
}

<* Send an event (Rust: `EventLoopProxy::send_event`): queue it and wake the event loop. *>
fn void UserEventQueue.send_event(&self, UserEvent event)
{
	self.mutex.@in_lock()
	{
		self.events.push(event);
	};
	if (self.wake) self.wake(self.wake_user);
}

<* Take the queued events (into `allocator`). *>
fn UserEvent[] UserEventQueue.take(&self, Allocator allocator)
{
	UserEvent[] out;
	self.mutex.@in_lock()
	{
		out = self.events.to_array(allocator);
		self.events.clear();
	};
	return out;
}

<* Free the queue. *>
fn void UserEventQueue.free(&self)
{
	self.events.free();
	(void)self.mutex.destroy();
}

module eframe @feat(WIN32);
import egui_win32;

fn void apply_event_loop_builder(EventLoopBuilder* b) @private
{
	egui_win32::set_dpi_aware(b.dpi_aware);
	egui_win32::set_msg_hook((egui_win32::MsgHookFn)b.msg_hook, b.msg_hook_user);
}

module eframe @feat(MACOS);
import egui_cocoa;

fn void apply_event_loop_builder(EventLoopBuilder* b) @private
{
	egui_cocoa::set_event_loop_options((egui_cocoa::ActivationPolicy)b.activation_policy.ordinal, b.default_menu,
	                                   b.activate_ignoring_other_apps);
}

module eframe @feat(!WASM & !WIN32 & !MACOS);

<* X11: nothing to set (`any_thread` is always allowed). *>
fn void apply_event_loop_builder(EventLoopBuilder* b) @private {}
