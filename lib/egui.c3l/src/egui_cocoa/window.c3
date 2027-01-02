<*
 egui_cocoa - native macOS (Cocoa / AppKit) integration for egui (the role of `winit` +
 `egui-winit`), a drop-in equivalent of egui_win32 with the same API.

 * `Window` owns one NSWindow whose content view is backed by a CAMetalLayer (for
   egui_vulkan through MoltenVK's VK_EXT_metal_surface), a non-blocking / timeout-blocking
   event pump, and the viewport commands egui can send.
 * Any number of Windows can exist at once (egui viewports): NSApp is set up once per process, `pump_events` on any
   window processes the application's events and routes each to its NSWindow's Window, and each Window keeps its own
   close request, State and redraw callback. ⌘Q sends performClose: to the key window only.
 * `Window` implements `egui_winit::WinitWindow` (window_api.c3) and `ClipboardBackend` (text).
 * `State` is `egui_winit::State`: the event pump turns the window's NSEvents into egui_winit WindowEvents for it
   (positions in physical pixels, origin top-left), and it applies egui's `PlatformOutput` through WinitWindow.

 Nothing is linked: libobjc, Foundation, AppKit and QuartzCore are loaded at run time
 (egui_cocoa::objc), so a binary built with this module has no framework dependencies.
 Everything must run on the main thread, except `Window.wake`.

 Typical frame loop (what eframe does):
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
     raw.free(mem);                           // the RawInput owns its events (heap)
     state.handle_platform_output(&window, &full_output.platform_output);
 }
 ```

 Live resize: while the user drags the border, AppKit runs its own tracking loop inside
 `sendEvent:`, so `pump_events` does not return until the drag ends. To keep painting,
 register `window.set_redraw_callback(fn, user_data)`: it is called from the window
 delegate's windowDidResize: during a live resize; it should run one complete frame.
*>
module egui_cocoa @feat(MACOS);
import egui, emath, egui_winit, raw_window_handle, egui_cocoa::objc, egui_cocoa::cg, accesskit_macos;

<* The input state: egui_winit's State, fed with the WindowEvents the event pump makes from NSEvents. *>
alias State = egui_winit::State;

<* Faults of window creation. *>
excuse COCOA_UNAVAILABLE, WINDOW_CREATION_FAILED;

<* Called during live resize to paint a frame (see the module docs). *>
alias RedrawFn = fn void(Window* window, void* user_data);

<* How to create a Window. Sizes are logical points. *>
struct WindowOptions
{
	String title;
	Vec2 inner_size;      // content area, points
	Vec2 min_inner_size;  // points; zero = no minimum
	bool resizable;
	bool visible;         // show immediately (otherwise call `show()`)
	<*
	 false: no visible title bar. The window stays "titled" (so it keeps rounded corners, a
	 shadow and native edge resizing) but the content view covers the title bar area
	 (NSWindowStyleMaskFullSizeContentView), the title bar is transparent and the traffic
	 light buttons are hidden. The app draws its own title bar.
	*>
	bool decorations;
	<* See-through window: non-opaque NSWindow with a clear background and a non-opaque CAMetalLayer. *>
	bool transparent;
	<*
	 false (the default): expose egui's AccessKit tree to VoiceOver through an accesskit_macos adapter installed on the
	 content view before the window is shown (Rust: egui-winit's default `accesskit` feature). true: no adapter.
	*>
	bool disable_accesskit;
}

<* The default WindowOptions. *>
const WindowOptions DEFAULT_WINDOW_OPTIONS = { "egui", { 800, 600 }, { 0, 0 }, true, true, true, false, false };

<*
 A native top-level window. The struct must not move after `init` (its address is stored in
 the window delegate and the content view so AppKit callbacks can reach it).
*>
struct Window (WinitWindow, ClipboardBackend)
{
	ObjcId ns_window;          // NSWindow
	ObjcId ns_view;            // the content view (EguiC3View)
	ObjcId metal_layer;        // CAMetalLayer backing the content view
	ObjcId delegate;           // EguiC3WindowDelegate
	ObjcId tracking_area;      // NSTrackingArea for mouseExited:
	double scale;          // backingScaleFactor
	Vec2 size_points;      // content view size in points
	bool close_requested;  // the user pressed the close button / ⌘Q, or request_close()
	bool destroyed;
	bool repaint_requested;
	bool in_redraw;
	bool decorations;      // WindowOptions.decorations / DECORATIONS command
	Vec2 min_inner_size;   // points
	State* state;          // attached input state (State.init does this)
	RedrawFn redraw_fn;    // live-resize painting
	void* redraw_user_data; // for redraw_fn
	String title_;         // the title (heap)
	Vec2 max_inner_size;   // points; zero = no maximum
	ModifiersState modifiers; // of the latest input event
	bool pointer_in_window; // inside the content view
	uint buttons_down;     // bit per NSEvent buttonNumber pressed inside the content view
	CursorIcon cursor_icon; // shown while the pointer is inside
	bool cursor_visible;   // false: hidden (set_cursor_visible)
	bool cursor_hidden;    // [NSCursor hide] is in effect
	ObjcId custom_cursor;  // NSCursor from set_custom_cursor (retained)
	bool use_custom_cursor; // show custom_cursor instead of cursor_icon
	CursorGrab cursor_grab; // set_cursor_grab (LOCKED: CGAssociateMouseAndMouseCursorPosition(false))
	bool ime_allowed;      // set_ime_allowed
	ImeState ime_state;    // text_input.c3
	NSUInteger marked_len; // length of the IME's marked text (UTF-16 units)
	bool forward_key;      // doCommandBySelector: was called for the current key
	ObjcId pending_key;    // a key-down event waiting for the view's keyDown: (IME allowed)
	int[<2>] ime_area_pos; // set_ime_cursor_area, physical pixels
	uint[<2>] ime_area_size;
	bool drag_has_files;   // the drag over the view carries files
	accesskit_macos::WinitAdapter* accesskit; // the AccessKit adapter of the content view (null: none), owned
	AccessKitEventHandler accesskit_handler;  // gets the AccessKit events (null: eframe's handling, see accesskit.c3)
	void* accesskit_user;
}

// ---- AppKit constants
<* NSWindowStyleMask bits. *>
const NSUInteger STYLE_TITLED = 1 << 0;
const NSUInteger STYLE_CLOSABLE = 1 << 1;
const NSUInteger STYLE_MINIATURIZABLE = 1 << 2;
const NSUInteger STYLE_RESIZABLE = 1 << 3;
const NSUInteger STYLE_FULL_SIZE_CONTENT_VIEW = 1 << 15;
const NSInteger TITLE_VISIBLE = 0;
const NSInteger TITLE_HIDDEN = 1;

alias MsgVoidLong @local = fn void(ObjcId, ObjcSel, NSInteger);
alias MsgVoidULong @local = fn void(ObjcId, ObjcSel, NSUInteger);
alias MsgLongPointLong @local = fn NSInteger(ObjcId, ObjcSel, NSPoint, NSInteger);
alias MsgPointPoint @local = fn NSPoint(ObjcId, ObjcSel, NSPoint);
<* NSBackingStoreBuffered *>
const NSUInteger BACKING_STORE_BUFFERED = 2;
const NSInteger ACTIVATION_POLICY_REGULAR = 0;
const NSUInteger EVENT_MASK_ANY = ulong::max;
const NSUInteger EVENT_TYPE_APPLICATION_DEFINED = 15;
const NSUInteger TRACKING_MOUSE_ENTERED_AND_EXITED = 0x01;
const NSUInteger TRACKING_ACTIVE_ALWAYS = 0x80;
const NSUInteger TRACKING_IN_VISIBLE_RECT = 0x200;

// Method type encodings: BOOL is `signed char` on x86_64 and `bool` on arm64.
<* Objective-C type encoding of BOOL. *>
const ZString TYPES_BOOL = env::AARCH64 ??? "B@:" : "c@:";
const ZString TYPES_BOOL_ID = env::AARCH64 ??? "B@:@" : "c@:@";
const ZString TYPES_VOID_ID = "v@:@";

ObjcId g_app @local;                 // NSApp
ObjcClass g_view_class @local;
ObjcClass g_delegate_class @local;
sz g_view_ivar_offset @private;
sz g_delegate_ivar_offset @local;

<* How the app shows in the Dock and the menu bar (NSApplicationActivationPolicy; Rust winit: `ActivationPolicy`). *>
enum ActivationPolicy : char
{
	REGULAR,     // an ordinary app in the Dock, with a menu bar (the default)
	ACCESSORY,   // no Dock icon and no menu bar, but it may activate windows
	PROHIBITED,  // no Dock icon, may not activate windows
}

ActivationPolicy g_activation_policy @local = REGULAR;
bool g_default_menu @local = true;
bool g_activate_ignoring_other_apps @local = true;

<*
 Settings of NSApp, taken when the first window is created (call before). Rust winit's `EventLoopBuilderExtMacOS`:
 `with_activation_policy`, `with_default_menu` (create the Hide / Quit menu when the app has no main menu) and
 `with_activate_ignoring_other_apps` (activate when a window opens or is focused, even if another app is active).
*>
fn void set_event_loop_options(ActivationPolicy policy, bool default_menu, bool activate_ignoring_other_apps)
{
	g_activation_policy = policy;
	g_default_menu = default_menu;
	g_activate_ignoring_other_apps = activate_ignoring_other_apps;
}

<* Load Cocoa, create NSApp (regular activation policy, minimal menu) and our classes. *>
fn void? init_app() @local
{
	if (g_app) return;
	if (catch objc::load()) return COCOA_UNAVAILABLE~;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);

	g_view_class = objc::define_class("NSView", "EguiC3View", "eguiWindow", &g_view_ivar_offset, &add_view_methods) ?? COCOA_UNAVAILABLE~!;
	g_delegate_class = objc::define_class("NSObject", "EguiC3WindowDelegate", "eguiWindow", &g_delegate_ivar_offset, &add_delegate_methods) ?? COCOA_UNAVAILABLE~!;

	ObjcId app = objc::msg(MsgId, objc::@class("NSApplication"), "sharedApplication");
	if (!app) return COCOA_UNAVAILABLE~;
	objc::msg(MsgBoolLong, app, "setActivationPolicy:", ACTIVATION_POLICY_REGULAR + (long)g_activation_policy.ordinal);
	if (g_default_menu && !objc::msg(MsgId, app, "mainMenu")) create_main_menu(app);
	objc::msg(MsgVoid, app, "finishLaunching");
	g_app = app;
}

<* An autoreleased NSMenuItem with a title, an action selector and a key equivalent. *>
fn ObjcId new_menu_item(ZString title, ZString action, ZString key) @local
{
	ObjcId item = objc::msg(MsgId, objc::@class("NSMenuItem"), "alloc");
	return objc::msg(MsgIdIdSelId, item, "initWithTitle:action:keyEquivalent:",
	                 objc::ns_string(title.str_view()), objc::sel(action), objc::ns_string(key.str_view()));
}

<*
 The application menu: Hide (⌘H) and Quit (⌘Q). Quit sends performClose: to the key window,
 so it goes through windowShouldClose: and `pump_events` returns false (no abrupt exit()).
*>
fn void create_main_menu(ObjcId app) @local
{
	ObjcClass menu_class = objc::@class("NSMenu");
	ObjcId bar = objc::msg(MsgId, objc::msg(MsgId, menu_class, "alloc"), "init");
	ObjcId app_item = objc::msg(MsgId, objc::msg(MsgId, objc::@class("NSMenuItem"), "alloc"), "init");
	objc::msg(MsgVoidId, bar, "addItem:", app_item);
	ObjcId app_menu = objc::msg(MsgId, objc::msg(MsgId, menu_class, "alloc"), "init");
	ObjcId hide = new_menu_item("Hide", "hide:", "h");
	ObjcId quit = new_menu_item("Quit", "performClose:", "q");
	objc::msg(MsgVoidId, app_menu, "addItem:", hide);
	objc::msg(MsgVoidId, app_menu, "addItem:", quit);
	objc::msg(MsgVoidId, app_item, "setSubmenu:", app_menu);
	objc::msg(MsgVoidId, app, "setMainMenu:", bar);
	objc::release(hide);
	objc::release(quit);
	objc::release(app_menu);
	objc::release(app_item);
	objc::release(bar);
}

// ---- EguiC3View: accepts key focus and swallows key events (they are read from the event
//      stream before sendEvent:, see Window.dispatch) so AppKit does not beep.

fn void add_view_methods(ObjcClass cls) @local
{
	objc::add_method(cls, "acceptsFirstResponder", (ObjcImp)&view_yes, TYPES_BOOL);
	objc::add_method(cls, "acceptsFirstMouse:", (ObjcImp)&view_yes_id, TYPES_BOOL_ID);
	objc::add_method(cls, "keyDown:", (ObjcImp)&view_key_down, TYPES_VOID_ID);
	objc::add_method(cls, "keyUp:", (ObjcImp)&view_ignore_event, TYPES_VOID_ID);
	objc::add_method(cls, "flagsChanged:", (ObjcImp)&view_ignore_event, TYPES_VOID_ID);
	objc::add_method(cls, "mouseEntered:", (ObjcImp)&view_mouse_entered, TYPES_VOID_ID);
	objc::add_method(cls, "mouseExited:", (ObjcImp)&view_mouse_exited, TYPES_VOID_ID);
	add_text_input_methods(cls); // text_input.c3: NSTextInputClient (IME) and NSDraggingDestination (files)
}

<* EguiC3View acceptsFirstResponder: YES (the view takes key events). *>
fn bool view_yes(ObjcId self, ObjcSel cmd) @local => true;
<* EguiC3View: answers YES to a one-argument query (acceptsFirstMouse:). *>
fn bool view_yes_id(ObjcId self, ObjcSel cmd, ObjcId arg) @local => true;
<* EguiC3View: swallows an event (key events are translated before AppKit dispatches them; no beep). *>
fn void view_ignore_event(ObjcId self, ObjcSel cmd, ObjcId event) @local {}

<* EguiC3View mouseEntered: the pointer entered the content view. *>
fn void view_mouse_entered(ObjcId self, ObjcSel cmd, ObjcId event) @local
{
	Window* w = (Window*)objc::get_ptr_ivar(self, g_view_ivar_offset);
	if (w) w.on_pointer_entered();
}

<* EguiC3View mouseExited: the pointer left the content view. *>
fn void view_mouse_exited(ObjcId self, ObjcSel cmd, ObjcId event) @local
{
	Window* w = (Window*)objc::get_ptr_ivar(self, g_view_ivar_offset);
	if (w) w.on_pointer_left();
}

// ---- EguiC3WindowDelegate

fn void add_delegate_methods(ObjcClass cls) @local
{
	objc::add_method(cls, "windowShouldClose:", (ObjcImp)&delegate_should_close, TYPES_BOOL_ID);
	objc::add_method(cls, "windowDidResize:", (ObjcImp)&delegate_did_resize, TYPES_VOID_ID);
	objc::add_method(cls, "windowDidEndLiveResize:", (ObjcImp)&delegate_did_end_live_resize, TYPES_VOID_ID);
	objc::add_method(cls, "windowDidBecomeKey:", (ObjcImp)&delegate_did_become_key, TYPES_VOID_ID);
	objc::add_method(cls, "windowDidResignKey:", (ObjcImp)&delegate_did_resign_key, TYPES_VOID_ID);
	objc::add_method(cls, "windowDidChangeBackingProperties:", (ObjcImp)&delegate_did_change_backing, TYPES_VOID_ID);
	objc::add_method(cls, "windowDidMiniaturize:", (ObjcImp)&delegate_did_change_miniaturized, TYPES_VOID_ID);
	objc::add_method(cls, "windowDidDeminiaturize:", (ObjcImp)&delegate_did_change_miniaturized, TYPES_VOID_ID);
}

<* The Window stored in an EguiC3WindowDelegate (null after destroy). *>
macro Window* delegate_window(ObjcId delegate) @local => (Window*)objc::get_ptr_ivar(delegate, g_delegate_ivar_offset);

<* windowShouldClose: records the close request (CloseRequested) and keeps the window open. *>
fn bool delegate_should_close(ObjcId self, ObjcSel cmd, ObjcId sender) @local
{
	Window* w = delegate_window(self);
	if (w)
	{
		w.close_requested = true;
		w.send(window_event::close_requested());
	}
	return false; // the app decides (pump_events returns false); destroy() closes the window
}

<* windowDidResize: re-reads the size (Resized) and paints during a live resize. *>
fn void delegate_did_resize(ObjcId self, ObjcSel cmd, ObjcId notification) @local
{
	Window* w = delegate_window(self);
	if (!w) return;
	w.update_size();
	w.repaint_requested = true;
	w.send(window_event::resized(w.inner_size()));
	// Only during a user drag: resizes we cause ourselves (set_inner_size from inside a frame)
	// must not re-enter the app's frame function.
	if (w.ns_window && objc::msg(MsgBool, w.ns_window, "inLiveResize")) w.redraw();
}

<* windowDidEndLiveResize: re-reads the final size. *>
fn void delegate_did_end_live_resize(ObjcId self, ObjcSel cmd, ObjcId notification) @local
{
	Window* w = delegate_window(self);
	if (!w) return;
	w.update_size();
	w.repaint_requested = true;
}

<* windowDidBecomeKey: the window got keyboard focus (Focused(true)). *>
fn void delegate_did_become_key(ObjcId self, ObjcSel cmd, ObjcId notification) @local
{
	Window* w = delegate_window(self);
	if (w) w.send(window_event::focused(true));
}

<* windowDidResignKey: the window lost keyboard focus (Focused(false)). *>
fn void delegate_did_resign_key(ObjcId self, ObjcSel cmd, ObjcId notification) @local
{
	Window* w = delegate_window(self);
	if (w) w.send(window_event::focused(false));
}

<* windowDidChangeBackingProperties: the scale factor changed (moved to another screen). *>
fn void delegate_did_change_backing(ObjcId self, ObjcSel cmd, ObjcId notification) @local
{
	Window* w = delegate_window(self);
	if (!w) return;
	w.update_scale();
	w.update_size();
	w.repaint_requested = true;
	w.send(window_event::scale_factor_changed(w.scale));
}

<* windowDidMiniaturize: / windowDidDeminiaturize: ask for a repaint. *>
fn void delegate_did_change_miniaturized(ObjcId self, ObjcSel cmd, ObjcId notification) @local
{
	Window* w = delegate_window(self);
	if (w) w.repaint_requested = true;
}

<*
 Create the window. `self` must stay at the same address until `destroy()`.
 @return? COCOA_UNAVAILABLE, WINDOW_CREATION_FAILED
*>
fn void? Window.init(&self, WindowOptions options = DEFAULT_WINDOW_OPTIONS)
{
	*self = { .min_inner_size = options.min_inner_size, .scale = 1.0, .decorations = true, .cursor_icon = DEFAULT, .cursor_visible = true };
	self.title_ = options.title.copy(mem);
	init_app()!;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);

	NSUInteger style = STYLE_TITLED | STYLE_CLOSABLE | STYLE_MINIATURIZABLE;
	if (options.resizable) style |= STYLE_RESIZABLE;
	NSRect rect = { { 0, 0 }, { options.inner_size.x > 1 ? options.inner_size.x : 1, options.inner_size.y > 1 ? options.inner_size.y : 1 } };

	ObjcId win = objc::msg(MsgId, objc::@class("NSWindow"), "alloc");
	win = objc::msg(MsgIdInitWindow, win, "initWithContentRect:styleMask:backing:defer:", rect, style, BACKING_STORE_BUFFERED, false);
	if (!win) return WINDOW_CREATION_FAILED~;
	self.ns_window = win;
	// Release everything created so far if a later step fails.
	defer catch self.destroy();
	objc::msg(MsgVoidBool, win, "setReleasedWhenClosed:", false);
	objc::msg(MsgVoidBool, win, "setAcceptsMouseMovedEvents:", true);
	objc::msg(MsgVoidId, win, "setTitle:", objc::ns_string(options.title));
	if (options.min_inner_size.x > 0 || options.min_inner_size.y > 0)
	{
		objc::msg(MsgVoidSize, win, "setContentMinSize:", (NSSize){ options.min_inner_size.x, options.min_inner_size.y });
	}

	// The content view, backed by a CAMetalLayer (a layer-hosting view: setLayer before setWantsLayer).
	ObjcId view = objc::msg(MsgId, g_view_class, "alloc");
	view = objc::msg(MsgIdRect, view, "initWithFrame:", rect);
	if (!view) return WINDOW_CREATION_FAILED~;
	self.ns_view = view;
	objc::set_ptr_ivar(view, g_view_ivar_offset, self);

	ObjcId layer = objc::msg(MsgId, objc::@class("CAMetalLayer"), "layer");
	if (!layer) return WINDOW_CREATION_FAILED~;
	objc::retain(layer);
	self.metal_layer = layer;
	objc::msg(MsgVoidId, view, "setLayer:", layer);
	objc::msg(MsgVoidBool, view, "setWantsLayer:", true);
	objc::msg(MsgVoidId, win, "setContentView:", view);
	objc::msg(MsgBoolId, win, "makeFirstResponder:", view);
	self.set_drag_and_drop(true);

	// Mouse entered/exited (-> POINTER_GONE), tracking the visible rect automatically.
	ObjcId area = objc::msg(MsgId, objc::@class("NSTrackingArea"), "alloc");
	area = objc::msg(MsgIdInitTracking, area, "initWithRect:options:owner:userInfo:", rect,
	                 TRACKING_MOUSE_ENTERED_AND_EXITED | TRACKING_ACTIVE_ALWAYS | TRACKING_IN_VISIBLE_RECT, view, (ObjcId)null);
	if (area)
	{
		objc::msg(MsgVoidId, view, "addTrackingArea:", area);
		self.tracking_area = area;
	}

	ObjcId delegate = objc::msg(MsgId, objc::msg(MsgId, g_delegate_class, "alloc"), "init");
	if (!delegate) return WINDOW_CREATION_FAILED~;
	objc::set_ptr_ivar(delegate, g_delegate_ivar_offset, self);
	self.delegate = delegate;
	objc::msg(MsgVoidId, win, "setDelegate:", delegate);

	if (!options.decorations) self.set_decorations(false);
	if (options.transparent)
	{
		objc::msg(MsgVoidBool, win, "setOpaque:", false);
		objc::msg(MsgVoidId, win, "setBackgroundColor:", objc::msg(MsgId, objc::@class("NSColor"), "clearColor"));
		objc::msg(MsgVoidBool, layer, "setOpaque:", false);
	}

	objc::msg(MsgVoid, win, "center");
	self.update_scale();
	self.update_size();
	if (!options.disable_accesskit) self.init_accesskit();
	if (options.visible) self.show();
}

<* Close and release the native window (idempotent). The Window can be re-initialised afterwards. *>
fn void Window.destroy(&self)
{
	if (self.destroyed) return;
	self.destroyed = true;
	if (self.title_.ptr) self.title_.free(mem);
	self.title_ = {};
	self.show_cursor();
	if (!objc::is_loaded()) return;
	if (self.cursor_grab == LOCKED) cg::associate_mouse_and_mouse_cursor_position(true);
	self.cursor_grab = NONE;
	self.pending_key = null;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	self.free_accesskit();
	objc::release(self.custom_cursor);
	self.custom_cursor = null;
	if (self.ns_window) objc::msg(MsgVoidId, self.ns_window, "setDelegate:", (ObjcId)null);
	if (self.delegate) objc::set_ptr_ivar(self.delegate, g_delegate_ivar_offset, null);
	if (self.ns_view)
	{
		objc::set_ptr_ivar(self.ns_view, g_view_ivar_offset, null);
		if (self.tracking_area) objc::msg(MsgVoidId, self.ns_view, "removeTrackingArea:", self.tracking_area);
	}
	if (self.ns_window)
	{
		objc::msg(MsgVoidId, self.ns_window, "orderOut:", (ObjcId)null);
		objc::msg(MsgVoid, self.ns_window, "close");
	}
	objc::release(self.tracking_area);
	objc::release(self.delegate);
	objc::release(self.ns_view);       // the window keeps its own reference until released
	objc::release(self.ns_window);
	objc::release(self.metal_layer);
	self.tracking_area = null;
	self.delegate = null;
	self.ns_view = null;
	self.ns_window = null;
	self.metal_layer = null;
}

<* Bring the window to the front, make it key and activate the application. *>
fn void Window.show(&self)
{
	if (!self.ns_window) return;
	objc::msg(MsgVoidId, self.ns_window, "makeKeyAndOrderFront:", (ObjcId)null);
	objc::msg(MsgVoidBool, g_app, "activateIgnoringOtherApps:", g_activate_ignoring_other_apps);
}

<*
 Process every pending event of the application - this window's and those of every other Window (each routed to its
 NSWindow's Window, so several windows / egui viewports can live in one process). If there is none, wait up to
 `timeout_seconds` for one (0 = don't wait, `double.inf` = wait forever) and process everything that arrived.
 Returns false once this window was closed (close button, ⌘Q, request_close) or destroyed.
*>
fn bool Window.pump_events(&self, double timeout_seconds = 0.0)
{
	if (self.destroyed || !self.ns_window) return false;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcClass ns_date = objc::@class("NSDate");
	ObjcId past = objc::msg(MsgId, ns_date, "distantPast");
	ObjcId until = past;
	if (timeout_seconds >= 4.0e6)
	{
		until = objc::msg(MsgId, ns_date, "distantFuture");
	}
	else if (timeout_seconds > 0.0)
	{
		until = objc::msg(MsgIdDouble, ns_date, "dateWithTimeIntervalSinceNow:", timeout_seconds);
	}
	ObjcId event = next_event(until);
	while (event)
	{
		dispatch(event);
		event = next_event(past);
	}
	return self.is_open();
}

<* The next event (dequeued), waiting until the NSDate `until`; null if none arrived. *>
fn ObjcId next_event(ObjcId until) @local
{
	return objc::msg(MsgIdNextEvent, g_app, "nextEventMatchingMask:untilDate:inMode:dequeue:",
	                 EVENT_MASK_ANY, until, objc::g_rt.default_run_loop_mode, true);
}

<* The egui Window an NSWindow belongs to (via its delegate), or null. *>
fn Window* window_for(ObjcId ns_window) @local
{
	if (!ns_window || !g_delegate_class) return null;
	ObjcId delegate = objc::msg(MsgId, ns_window, "delegate");
	if (!delegate || !objc::msg(MsgBoolId, delegate, "isKindOfClass:", g_delegate_class)) return null;
	return delegate_window(delegate);
}

<*
 Route one event: input for one of our windows is translated first (before AppKit sees it,
 so ⌘-key releases and keys consumed by menus still reach egui), then AppKit dispatches it.
*>
fn void dispatch(ObjcId event) @local
{
	NSUInteger type = objc::msg(MsgULong, event, "type");
	if (type == EVENT_TYPE_APPLICATION_DEFINED) return; // Window.wake
	Window* w = window_for(objc::msg(MsgId, event, "window"));
	if (w) w.on_event(event, type);
	// AppKit sends mouse-moved events to the key window only: another of our windows under the pointer gets them too
	// (winit tracks the pointer per view), so hovering works in every window (viewport).
	if (type == EV_MOUSE_MOVED)
	{
		Window* hovered = window_under_mouse();
		if (hovered && hovered != w) hovered.on_hover_moved();
	}
	objc::msg(MsgVoidId, g_app, "sendEvent:", event);
	// Re-fetch: the window may have been destroyed by a redraw callback inside sendEvent:.
	w = window_for(objc::msg(MsgId, event, "window"));
	if (w) w.after_event(event, type);
}

<* The Window whose NSWindow is under the mouse pointer (the topmost window there), or null. *>
fn Window* window_under_mouse() @local
{
	ObjcClass ns_window = objc::@class("NSWindow");
	NSPoint screen = objc::msg(MsgPoint, objc::@class("NSEvent"), "mouseLocation");
	NSInteger number = objc::msg(MsgLongPointLong, ns_window, "windowNumberAtPoint:belowWindowWithWindowNumber:", screen, (NSInteger)0);
	if (!number) return null;
	return window_for(objc::msg(MsgIdLong, g_app, "windowWithWindowNumber:", number));
}

<* Mouse motion over this window while another window is key (see `dispatch`): CursorMoved, or the pointer left. *>
fn void Window.on_hover_moved(&self)
{
	if (!self.ns_window || !self.ns_view) return;
	NSPoint screen = objc::msg(MsgPoint, objc::@class("NSEvent"), "mouseLocation");
	NSPoint in_window = objc::msg(MsgPointPoint, self.ns_window, "convertPointFromScreen:", screen);
	NSPoint p = objc::msg(MsgPointPointId, self.ns_view, "convertPoint:fromView:", in_window, (ObjcId)null);
	Pos2 pt = flip_point(p.x, p.y, self.size_points.y);
	if (pt.x >= 0 && pt.y >= 0 && pt.x < self.size_points.x && pt.y < self.size_points.y)
	{
		self.on_pointer_entered();
		self.send(window_event::cursor_moved({ pt.x * self.scale, pt.y * self.scale }));
	}
	else
	{
		self.on_pointer_left();
	}
}

<* Wake a `pump_events` that is waiting (safe to call from another thread). *>
fn void Window.wake(&self)
{
	if (!g_app) return;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcId event = objc::msg(MsgIdOtherEvent, objc::@class("NSEvent"),
	                     "otherEventWithType:location:modifierFlags:timestamp:windowNumber:context:subtype:data1:data2:",
	                     EVENT_TYPE_APPLICATION_DEFINED, (NSPoint){ 0, 0 }, (NSUInteger)0, 0.0, (NSInteger)0, (ObjcId)null,
	                     (short)0, (NSInteger)0, (NSInteger)0);
	if (event) objc::msg(MsgVoidIdBool, g_app, "postEvent:atStart:", event, false);
}

<* True until the user (or `request_close`) closed the window. *>
fn bool Window.is_open(&self) => !self.close_requested && !self.destroyed && self.ns_window;
<* Ask the window to close: the next `pump_events` returns false. *>
fn void Window.request_close(&self) @dynamic { self.close_requested = true; }
<* Undo a close request (e.g. the app shows an "unsaved changes" dialog instead). *>
fn void Window.cancel_close(&self) { self.close_requested = false; }
<* The NSWindow* (for custom Cocoa calls). *>
fn ObjcId Window.nswindow(&self) => self.ns_window;
<* The native window, for a renderer (e.g. egui_vulkan::Painter.init): the content view's CAMetalLayer. *>
fn NativeWindowHandle Window.native_handle(&self) @dynamic => raw_window_handle::metal_layer_handle(self.metal_layer);
<* Content area size in physical pixels ({0, 0} while minimized). *>
fn sz[<2>] Window.inner_size_px(&self)
{
	if (self.is_minimized()) return { 0, 0 };
	return { points_to_px(self.size_points.x, self.scale), points_to_px(self.size_points.y, self.scale) };
}
<* Content area size in logical points. *>
fn Vec2 Window.inner_size_points(&self) => self.size_points;
<* True while the window is minimized. *>
fn bool Window.is_minimized(&self) @dynamic => self.ns_window && objc::msg(MsgBool, self.ns_window, "isMiniaturized");
<* Physical pixels per logical point: the window's backingScaleFactor (2 on Retina). *>
fn float Window.pixels_per_point(&self) => (float)self.scale;
<* True while the window has keyboard focus. *>
fn bool Window.has_focus(&self) @dynamic => self.ns_window && objc::msg(MsgBool, self.ns_window, "isKeyWindow");

<* Returns true (once) if AppKit asked for a repaint (resize, scale change, ...) since the last call. *>
fn bool Window.take_repaint_request(&self)
{
	bool r = self.repaint_requested;
	self.repaint_requested = false;
	return r;
}

<* Set the UTF-8 window title. *>
fn void Window.set_title(&self, String title) @dynamic
{
	if (self.title_.ptr) self.title_.free(mem);
	self.title_ = title.copy(mem);
	if (!self.ns_window) return;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	objc::msg(MsgVoidId, self.ns_window, "setTitle:", objc::ns_string(title));
}

<* Resize the content area to `size` logical points. *>
fn void Window.set_inner_size(&self, Vec2 size)
{
	if (!self.ns_window) return;
	objc::msg(MsgVoidSize, self.ns_window, "setContentSize:", (NSSize){ size.x, size.y });
	self.update_size();
}

<* Minimize or restore the window. *>
fn void Window.set_minimized(&self, bool minimized) @dynamic
{
	if (!self.ns_window) return;
	if (minimized)
	{
		objc::msg(MsgVoidId, self.ns_window, "miniaturize:", (ObjcId)null);
	}
	else
	{
		objc::msg(MsgVoidId, self.ns_window, "deminiaturize:", (ObjcId)null);
	}
}

<* Maximize ("zoom") or restore the window. *>
fn void Window.set_maximized(&self, bool maximized) @dynamic
{
	if (!self.ns_window) return;
	bool zoomed = objc::msg(MsgBool, self.ns_window, "isZoomed");
	if (zoomed != maximized) objc::msg(MsgVoidId, self.ns_window, "zoom:", (ObjcId)null);
}

<* True while the window is zoomed (maximized). *>
fn bool Window.is_maximized(&self) @dynamic => self.ns_window && objc::msg(MsgBool, self.ns_window, "isZoomed");

<* Show or hide the title bar (see WindowOptions.decorations). *>
fn void Window.set_decorations(&self, bool decorations) @dynamic
{
	if (!self.ns_window) return;
	self.decorations = decorations;
	NSUInteger style = objc::msg(MsgULong, self.ns_window, "styleMask");
	style = decorations ? style & ~STYLE_FULL_SIZE_CONTENT_VIEW : style | STYLE_FULL_SIZE_CONTENT_VIEW;
	objc::msg(MsgVoidULong, self.ns_window, "setStyleMask:", style);
	objc::msg(MsgVoidBool, self.ns_window, "setTitlebarAppearsTransparent:", !decorations);
	objc::msg(MsgVoidLong, self.ns_window, "setTitleVisibility:", decorations ? TITLE_VISIBLE : TITLE_HIDDEN);
	// NSWindowCloseButton = 0, NSWindowMiniaturizeButton = 1, NSWindowZoomButton = 2
	for (NSInteger i = 0; i < 3; i++)
	{
		ObjcId button = objc::msg(MsgIdLong, self.ns_window, "standardWindowButton:", i);
		if (button) objc::msg(MsgVoidBool, button, "setHidden:", !decorations);
	}
	self.update_size();
}

<* Bring the window to the front and make it key. *>
fn void Window.focus(&self)
{
	if (!self.ns_window) return;
	objc::msg(MsgVoidBool, g_app, "activateIgnoringOtherApps:", g_activate_ignoring_other_apps);
	objc::msg(MsgVoidId, self.ns_window, "makeKeyAndOrderFront:", (ObjcId)null);
}

<*
 Move the window with the mouse (performWindowDragWithEvent: with the current event). Call
 while the primary button is down; the lost mouse-up is reconciled by State.
*>
fn void Window.start_drag(&self)
{
	if (!self.ns_window) return;
	ObjcId event = objc::msg(MsgId, g_app, "currentEvent");
	if (event) objc::msg(MsgVoidId, self.ns_window, "performWindowDragWithEvent:", event);
}

<*
 Called (with `user_data`) from windowDidResize: while the user is live-resizing the window,
 i.e. while `pump_events` is stuck in AppKit's tracking loop. Pass null to remove.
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

<* Re-read the content view's size and keep the layer's drawable size in sync. *>
fn void Window.update_size(&self)
{
	if (!self.ns_view) return;
	NSRect b = objc::msg_rect(self.ns_view, "bounds");
	self.size_points = { (float)b.size.width, (float)b.size.height };
	if (self.metal_layer)
	{
		NSSize drawable = { (double)points_to_px(b.size.width, self.scale), (double)points_to_px(b.size.height, self.scale) };
		if (drawable.width >= 1 && drawable.height >= 1) objc::msg(MsgVoidSize, self.metal_layer, "setDrawableSize:", drawable);
	}
}

<* Re-read backingScaleFactor (Retina vs. not) and apply it to the layer. *>
fn void Window.update_scale(&self)
{
	if (!self.ns_window) return;
	double s = objc::msg(MsgDouble, self.ns_window, "backingScaleFactor");
	if (s <= 0) s = 1.0;
	self.scale = s;
	if (self.metal_layer) objc::msg(MsgVoidDouble, self.metal_layer, "setContentsScale:", s);
}

<* Run the redraw callback. *>
fn void Window.redraw(&self)
{
	if (!self.redraw_fn || self.in_redraw || self.is_minimized()) return;
	self.in_redraw = true;
	self.redraw_fn(self, self.redraw_user_data);
	self.in_redraw = false;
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

<* The event's location in the content view in physical pixels (origin top-left), and whether it is inside. *>
fn double[<2>] Window.event_pixels(&self, ObjcId event, bool* inside = null)
{
	NSPoint in_window = objc::msg(MsgPoint, event, "locationInWindow");
	NSPoint p = objc::msg(MsgPointPointId, self.ns_view, "convertPoint:fromView:", in_window, (ObjcId)null);
	Pos2 pt = flip_point(p.x, p.y, self.size_points.y);
	if (inside) *inside = pt.x >= 0 && pt.y >= 0 && pt.x < self.size_points.x && pt.y < self.size_points.y;
	return { pt.x * self.scale, pt.y * self.scale };
}

<* The pointer entered the content view. *>
fn void Window.on_pointer_entered(&self)
{
	if (self.pointer_in_window) return;
	self.pointer_in_window = true;
	self.apply_cursor();
	self.send(window_event::cursor_entered());
}

<* The pointer left the content view (after the last button release while one is held). *>
fn void Window.on_pointer_left(&self)
{
	if (!self.pointer_in_window || self.buttons_down) return;
	self.pointer_in_window = false;
	self.show_cursor();
	self.send(window_event::cursor_left());
}

<* A mouse button event as CursorMoved + MouseInput. Presses outside the content view belong to AppKit. *>
fn void Window.on_button(&self, ObjcId event, bool pressed)
{
	NSInteger number = objc::msg(MsgLong, event, "buttonNumber");
	bool inside;
	double[<2>] pos = self.event_pixels(event, &inside);
	uint bit = 1u << (uint)(number & 31);
	if (pressed)
	{
		if (!inside) return;
		self.buttons_down |= bit;
		self.on_pointer_entered();
	}
	else
	{
		if (!(self.buttons_down & bit)) return;
		self.buttons_down &= ~bit;
	}
	self.sync_modifiers(modifiers_state_from_flags(objc::msg(MsgULong, event, "modifierFlags")));
	self.send(window_event::cursor_moved(pos));
	self.send(window_event::mouse_input(pressed ? PRESSED : RELEASED, cocoa_button_to_mouse_button(number), (ushort)number));
	if (!pressed && !self.buttons_down && !inside) self.on_pointer_left();
}

<*
 A key event as a winit KeyEvent: the physical key from the hardware key code, the logical key from the characters
 the key types on the current layout (`charactersIgnoringModifiers`, like winit), text from `characters`.
*>
fn void Window.on_key(&self, ObjcId event, bool pressed)
{
	self.sync_modifiers(modifiers_state_from_flags(objc::msg(MsgULong, event, "modifierFlags")));
	ushort code = objc::msg(MsgUShort, event, "keyCode");
	egui_winit::KeyEvent key = { .physical_code = code, .state = pressed ? PRESSED : RELEASED,
	                             .repeat = pressed && objc::msg(MsgBool, event, "isARepeat") };
	if (try physical = keycode_to_key(code))
	{
		key.has_physical_key = true;
		key.physical_key = physical;
	}
	ObjcId plain = objc::msg(MsgId, event, "charactersIgnoringModifiers");
	ZString plain_utf8 = plain ? objc::msg(MsgZString, plain, "UTF8String") : null;
	if (try k = logical_key_from_characters(plain_utf8 ? plain_utf8.str_view() : "", key.has_physical_key, key.physical_key))
	{
		key.has_logical_key = true;
		key.logical_key = k;
	}
	if (pressed)
	{
		ObjcId chars = objc::msg(MsgId, event, "characters");
		ZString utf8 = chars ? objc::msg(MsgZString, chars, "UTF8String") : null;
		if (utf8) key.text = utf8.str_view();
	}
	if (key.has_logical_key || key.text.len) self.send(window_event::keyboard_input(key));
}

<*
 Translate one NSEvent of this window into egui_winit WindowEvents. Called by the event pump before AppKit
 dispatches the event (so ⌘-key releases and keys consumed by menus still reach egui).
*>
fn void Window.on_event(&self, ObjcId event, NSUInteger type)
{
	if (!self.ns_view) return;
	switch (type)
	{
		case EV_LEFT_MOUSE_DOWN:
		case EV_RIGHT_MOUSE_DOWN:
		case EV_OTHER_MOUSE_DOWN:
			self.on_button(event, true);
		case EV_LEFT_MOUSE_UP:
		case EV_RIGHT_MOUSE_UP:
		case EV_OTHER_MOUSE_UP:
			self.on_button(event, false);
		case EV_MOUSE_MOVED:
		case EV_LEFT_MOUSE_DRAGGED:
		case EV_RIGHT_MOUSE_DRAGGED:
		case EV_OTHER_MOUSE_DRAGGED:
			bool inside;
			double[<2>] pos = self.event_pixels(event, &inside);
			// winit's DeviceEvent::MouseMotion (unaccelerated deltas; the only motion while the cursor is LOCKED).
			double dx = objc::msg(MsgDouble, event, "deltaX");
			double dy = objc::msg(MsgDouble, event, "deltaY");
			if ((dx != 0 || dy != 0) && self.state && self.has_focus()) self.state.on_mouse_motion({ dx, dy });
			if (inside || self.buttons_down)
			{
				self.on_pointer_entered();
				self.send(window_event::cursor_moved(pos));
			}
			else
			{
				self.on_pointer_left();
			}
		case EV_SCROLL_WHEEL:
			bool inside;
			self.event_pixels(event, &inside);
			if (!inside && !self.buttons_down) return;
			if (self.state && self.state.has_scroll_momentum_monitor)
			{
				self.state.scroll_momentum_monitor.record(objc::msg(MsgULong, event, "momentumPhase"));
			}
			double dx = objc::msg(MsgDouble, event, "scrollingDeltaX");
			double dy = objc::msg(MsgDouble, event, "scrollingDeltaY");
			if (dx == 0 && dy == 0) return;
			self.sync_modifiers(modifiers_state_from_flags(objc::msg(MsgULong, event, "modifierFlags")));
			if (objc::msg(MsgBool, event, "hasPreciseScrollingDeltas"))
			{
				// Points -> physical pixels, like winit's PixelDelta.
				self.send(window_event::mouse_wheel_pixels({ dx * self.scale, dy * self.scale }));
			}
			else
			{
				self.send(window_event::mouse_wheel_lines({ dx, dy }));
			}
		case EV_MAGNIFY:
			double magnification = objc::msg(MsgDouble, event, "magnification");
			if (magnification != 0) self.send(window_event::pinch_gesture(magnification));
		case EV_KEY_DOWN:
			// With the IME allowed the view's keyDown: decides (text_input.c3); after_event catches keys it never gets.
			if (self.ime_allowed)
			{
				self.pending_key = event;
			}
			else
			{
				self.on_key(event, true);
			}
		case EV_KEY_UP:
			self.on_key(event, false);
		default:
			break;
	}
}

<*
 Called after AppKit dispatched an event of this window. A press that started a window drag or live resize never
 gets its mouse-up (AppKit's tracking loop eats it): release the buttons the hardware no longer holds, and re-apply
 the cursor, which AppKit may have changed.
*>
fn void Window.after_event(&self, ObjcId event, NSUInteger type)
{
	if (self.pending_key == event)
	{
		// The key never reached the view's keyDown: (e.g. a menu key equivalent): send it as it is.
		self.pending_key = null;
		self.on_key(event, true);
	}
	if (self.buttons_down)
	{
		NSUInteger pressed = objc::msg(MsgULong, objc::@class("NSEvent"), "pressedMouseButtons");
		for (uint n = 0; n < 32; n++)
		{
			uint bit = 1u << n;
			if ((self.buttons_down & bit) && !(pressed & (1ul << n)))
			{
				self.buttons_down &= ~bit;
				self.send(window_event::mouse_input(RELEASED, cocoa_button_to_mouse_button(n), (ushort)n));
			}
		}
	}
	switch (type)
	{
		case EV_MOUSE_MOVED:
		case EV_LEFT_MOUSE_DRAGGED:
		case EV_RIGHT_MOUSE_DRAGGED:
		case EV_OTHER_MOUSE_DRAGGED:
			if (self.pointer_in_window) self.apply_cursor();
		default:
			break;
	}
}

<* Unhide the cursor if it was hidden. *>
fn void Window.show_cursor(&self)
{
	if (!self.cursor_hidden) return;
	self.cursor_hidden = false;
	if (objc::is_loaded()) objc::msg(MsgVoid, objc::@class("NSCursor"), "unhide");
}

<* Show `cursor_icon` (or hide the cursor: CursorIcon.NONE / set_cursor_visible(false)) while the pointer is inside. *>
fn void Window.apply_cursor(&self)
{
	if (!objc::is_loaded()) return;
	if (self.cursor_icon == NONE || !self.cursor_visible)
	{
		if (!self.cursor_hidden) objc::msg(MsgVoid, objc::@class("NSCursor"), "hide");
		self.cursor_hidden = true;
		return;
	}
	self.show_cursor();
	if (self.use_custom_cursor && self.custom_cursor)
	{
		objc::msg(MsgVoid, self.custom_cursor, "set");
		return;
	}
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcClass cursor_class = objc::@class("NSCursor");
	ObjcSel s = objc::sel(cursor_selector(self.cursor_icon));
	if (!objc::msg(MsgBoolSel, cursor_class, "respondsToSelector:", s)) s = objc::sel(CURSOR_FALLBACK);
	ObjcId cursor = ((MsgId)objc::g_rt.msg_send)(cursor_class, s);
	if (cursor) objc::msg(MsgVoid, cursor, "set");
}
