<*
 eframe: the egui framework for native and web apps (eframe crate). Opens a window, runs your
 app every frame and paints it.

 Natively `run_native` combines a renderer (NativeOptions.renderer) with a window backend
 (NativeOptions.window_backend), each compiled only when its feature is enabled:
   Renderer.VULKAN  egui_vulkan (EGUI_VULKAN)  on NATIVE, GLFW, SDL3 or GFX windows (the default)
   Renderer.WGPU    egui_wgpu   (EGUI_WGPU)    on NATIVE, SDL3, GLFW or GFX (Windows/Linux X11) windows
   Renderer.GLOW    egui_glow   (EGUI_GLOW)    on GLFW (EGUI_GLFW), SDL3 (EGUI_SDL3) or GFX (EGUI_GFX) windows
 The NATIVE window backend is egui_win32 (Windows), egui_x11 (Linux, X11/XWayland) or
 egui_cocoa (macOS) and needs no extra library. On the web see `WebRunner` (web.c3).

   struct MyApp (eframe::App) { int counter; }

   fn void MyApp.ui(&self, Ui* ui, eframe::Frame* frame) @dynamic
   {
       panel::central().show_inside(ui, fn (Ui* ui, void* data) {
           MyApp* app = data;
           ui.heading("Hello");
           if (ui.button("Click").clicked()) app.counter++;
       }, self);
   }

   fn void main()
   {
       MyApp app;
       eframe::NativeOptions options = native_options::default_();
       if (catch err = eframe::run_native("My app", options, fn App?(eframe::CreationContext* cc, void* user) => (MyApp*)user, &app))
       {
           io::printfn("Error: %s", err);
       }
   }

 Rust passes a boxed creator closure (`AppCreator`); here it is a function `fn App?(CreationContext*, void* user)`
 plus its `user` pointer. It runs once the window, the renderer and the storage are ready, and returns the app (whose
 memory the caller owns: it must outlive `run_native`) or a fault, which `run_native` returns.

 Repainting is reactive like eframe's: a frame runs when there is input, when the window
 needs it, or when egui asked for a repaint (animations, ctx.request_repaint()).

 Persistence (Rust's `persistence` feature) is always available: implement App.save to write
 your state into the `Storage`, read it back from `cc.storage` in the creator (or `frame.storage()`).

 If your app is only for native and you don't need advanced features like state persistence, you can use the
 simpler function `run_ui_native`.
*>
module eframe;
import egui, emath, ecolor, epaint, raw_window_handle;

<*
 Your application (Rust: the `eframe::App` trait). Implement this interface to write apps that can be compiled for
 both web/wasm and desktop/native using eframe. Implement `ui` (Rust's required method) — or `update`, the
 `Context`-based entry point of older eframe versions that this port keeps for apps that show their own panels —
 and any of the optional settings.
*>
interface App
{
	<*
	 Called once before each call to `ui`, and also when the UI is hidden but `request_repaint` was called (the native
	 runner then runs only `Context.run_logic` + `logic`, throttled to every 100 ms). Put non-UI logic here (Rust:
	 `App::logic`).

	 You may NOT show any ui or do any painting during the call to `logic`.

	 The Context pointer can be saved if you like. To force another call to `logic`, call `ctx.request_repaint()` at
	 any time (e.g. from another thread).
	*>
	fn void logic(Context* ctx, Frame* frame) @optional;
	<*
	 Show the UI of this frame in `ui`, the root Ui that covers the whole window (Rust: `App::ui`). Called each time
	 the UI needs repainting, which may be many times per second.

	 The given Ui has no margin or background color. You can wrap your UI code in a central panel to remedy this.

	 To force a repaint, call `request_repaint` on the Context at any time (e.g. from another thread).

	 This is called for the root viewport. Use `Context.show_viewport_deferred` to spawn additional viewports
	 (windows). A "viewport" in egui means a native OS window.
	*>
	fn void ui(Ui* ui, Frame* frame) @optional;
	<* Build the UI of this frame from the Context, e.g. with `panel::central().show(ctx, ...)` (older eframe's `App::update`). *>
	fn void update(Context* ctx, Frame* frame) @optional;
	<*
	 Called once before the first frame, after the app was created. Not in Rust (read state in your `AppCreator`);
	 kept for apps that are built before `run_native`.
	*>
	fn void on_start(Context* ctx, Frame* frame) @optional;
	<*
	 Called on shutdown, and at regular intervals, to let you save state: write what to keep into `storage` (Rust:
	 `App::save`). It runs on exit and every `auto_save_interval` seconds, when the app has a storage.

	 On web the state is stored to "Local Storage". On native the path is picked using `storage_dir`; it can be
	 customized with `NativeOptions.persistence_path`.
	*>
	fn void save(Storage storage) @optional;
	<* Called once on shutdown, before the window closes, after the last `save` (Rust: `App::on_exit`). *>
	fn void on_exit(Context* ctx) @optional;
	<* Seconds between automatic saves (Rust: `App::auto_save_interval`). Default: 30. *>
	fn double auto_save_interval() @optional;
	<*
	 Background color values for the app, e.g. what is sent to `gl.clearColor`: the color the window is cleared to
	 before painting, as normalized gamma RGBA, premultiplied (Rust: `App::clear_color`). This is the background of
	 your windows if you don't set a central panel. Default: Color32 (12, 12, 12, 180) unmultiplied, which a
	 transparent window shows.

	 ATTENTION: since these float values go to the renderer as-is, any color space conversion (e.g. from Color32 to
	 Rgba) may give incorrect results. egui recommends that rendering backends use a normal "gamma-space"
	 (non-sRGB-aware) blending, so the values you return here should also be in sRGB gamma-space in the 0-1 range.
	 You can use `Color32.to_normalized_gamma_f32` for this.
	*>
	fn float[<4>] clear_color(Visuals* visuals) @optional;
	<*
	 Controls whether or not the egui memory (window positions, collapsing states, ...) is persisted (Rust:
	 `App::persist_egui_memory`). Default: true.
	*>
	fn bool persist_egui_memory() @optional;
	<*
	 A hook for manipulating or filtering raw input before egui processes it (Rust: `App::raw_input_hook`).

	 It can be used to prevent specific keyboard shortcuts or mouse events from being processed by egui, or to inject
	 custom keyboard or mouse events into the input stream, e.g. for a virtual keyboard. Make changes to the input
	 directly in `raw_input`.

	 @param ctx : "The egui Context, giving access to the current state of egui."
	 @param raw_input : "The input that is about to be processed; modify it to change what egui processes."
	*>
	fn void raw_input_hook(Context* ctx, RawInput* raw_input) @optional;
	<*
	 A hook for inspecting or changing the output of each pass of the root viewport, before eframe acts on it and
	 paints the frame (Rust: `App::output_hook`).

	 It is the counterpart of `raw_input_hook`. eframe calls it right after the pass, before it handles the output's
	 commands and before it paints the output's shapes.

	 Use it to act on output that must be handled before the frame is painted.
	*>
	fn void output_hook(Context* ctx, FullOutput* output) @optional;
	<*
	 Get a handle to the app (Rust: `App::as_any_mut`, on the web): the app itself as an `any` (C3's typed pointer,
	 Rust's `&mut dyn Any`), so code outside eframe can get at the concrete app type, e.g. with
	 `WebRunner.app_mut(MyApp)`. Rust's default returns `None`; just return `self`:

	   fn any? MyApp.as_any_mut(&self) @dynamic => self;

	 Unlike Rust it exists on every target. Without it, `WebRunner.app_mut` checks the type of the interface itself
	 (C3 interfaces know their concrete type).
	 @return? NOT_FOUND : "the app does not want to be reached (Rust `None`)"
	*>
	fn any? as_any_mut() @optional;
}

<*
 The app as an `any`: `App.as_any_mut` if the app implements it (Rust's `as_any_mut`), else the app itself (C3
 interfaces carry their concrete type).
*>
fn any app_as_any(App app)
{
	if (&app.as_any_mut) return app.as_any_mut() ?? (any)null;
	return (any)app;
}

<* `App.persist_egui_memory`, or its default (true). *>
fn bool app_persists_egui_memory(App app) => &app.persist_egui_memory ? app.persist_egui_memory() : true;
<* `App.auto_save_interval`, or its default (30 seconds). *>
fn double app_auto_save_interval(App app) => &app.auto_save_interval ? app.auto_save_interval() : 30.0;
<* `App.clear_color`, or its default (Rust: Color32::from_rgba_unmultiplied(12, 12, 12, 180).to_normalized_gamma_f32()). *>
fn float[<4>] app_clear_color(App app, Visuals* visuals)
{
	if (&app.clear_color) return app.clear_color(visuals);
	return color32::from_rgba_unmultiplied(12, 12, 12, 180).to_normalized_gamma_f32();
}

<* A normalized gamma RGBA clear color as the Color32 the painters take. *>
fn Color32 clear_color_to_color32(float[<4>] c)
{
	float[<4>] v = c * 255.0f + 0.5f;
	Color32 out;
	for (int i = 0; i < 4; i++) out[i] = (char)(v[i] < 0 ? 0 : (v[i] > 255 ? 255 : v[i]));
	return out;
}

<*
 Run one egui pass of `app` (Rust: `EpiIntegration::update`): App.raw_input_hook, then egui with App.logic, App.update
 and App.ui (on a root Ui covering the window, like `Context::run_ui`), then App.output_hook.
*>
fn FullOutput run_app_pass(Context* ctx, App app, Frame* frame, RawInput* raw)
{
	if (&app.raw_input_hook) app.raw_input_hook(ctx, raw);
	ctx.begin_pass(raw);
	if (&app.logic) app.logic(ctx, frame);
	if (&app.update) app.update(ctx, frame);
	if (&app.ui)
	{
		Rect rect = ctx.viewport_rect();
		Ui root = ui::new(ctx, layer_id::background(), id::new("root_ui"), rect, rect);
		app.ui(&root, frame);
	}
	FullOutput out = ctx.end_pass();
	if (&app.output_hook) app.output_hook(ctx, &out);
	return out;
}

<* The Storage key under which eframe keeps egui's Memory (Rust: STORAGE_EGUI_MEMORY_KEY). *>
const String STORAGE_EGUI_MEMORY_KEY = "egui";
<* The Storage key under which eframe keeps the window position and size (Rust: STORAGE_WINDOW_KEY). *>
const String STORAGE_WINDOW_KEY = "window";

<* `Frame.storage()`: the app runs without storage (no app id, or WebOptions.persistence off; Rust returns `None`). *>
excuse NO_STORAGE;
<* `EmbeddedViews.window_handle` / `Frame.window_handle`: no window (a detached or kittest frame; Rust `HandleError::NotSupported`). *>
excuse NO_WINDOW_HANDLE;
<* `Frame.take_activation_token`: there is no token (Rust `None`). *>
excuse NO_ACTIVATION_TOKEN;

<*
 This is how your app is created: called once the window, renderer and storage are ready (Rust: `eframe::AppCreator`,
 a boxed `FnOnce`). You can use the `CreationContext` to set up egui, restore state, set up OpenGL things, etc.
 Return the app — its memory is yours and must outlive the run — or a fault, which `run_native` returns.
*>
alias AppCreator = fn App?(CreationContext* cc, void* user);

<* The UI function of `run_ui_native` (Rust: `impl FnMut(&mut egui::Ui, &mut Frame)`). *>
alias UiFrameFn = fn void(Ui* ui, Frame* frame, void* user);

// ---------------------------------------------------------------------------
// Native (desktop). The run loop is in runner.c3, the window backends and renderers in
// window_backends.c3 / painters.c3; the web runner is in web.c3.

module eframe @feat(!WASM);
import egui, emath, ecolor, epaint, raw_window_handle, std::io, std::core::env, libc;

<* Which library makes the window and reads its input (the role of winit in Rust eframe). *>
enum WindowBackend : char
{
	NATIVE,   // egui_win32 / egui_x11 / egui_cocoa: no extra library (the default)
	GLFW,     // egui_glfw (feature EGUI_GLFW)
	SDL3,     // egui_sdl3 (feature EGUI_SDL3)
	GFX,      // egui_gfx: the C3 standard library's std::gfx (feature EGUI_GFX); one window, no child viewports
}

<*
 Hook into the building of the native window: lets the app change the ViewportBuilder of the main window just before
 it is created (Rust: `eframe::WindowBuilderHook`). You can configure any platform specific details required on top
 of the default configuration done by eframe.
*>
alias WindowBuilderHook = fn ViewportBuilder(ViewportBuilder builder, void* user);

<*
 Options controlling the behavior of a native window (Rust: `eframe::NativeOptions`). Start from
 `native_options::default_()`.

 Additional windows can be opened using egui viewports. Set the window title and size using `viewport`.

 Application id: `ViewportBuilder.with_app_id` is used for determining the folder to persist the app to. On native the
 path is picked using `storage_dir`. If you don't set an app id, the `app_name` given to `run_native` is used instead.
*>
struct NativeOptions
{
	<*
	 Controls the native window of the root viewport. This is where you set things like window title, size,
	 decorations and icon (Rust: `NativeOptions::viewport`).
	 The title and app id default to the `app_name` given to `run_native`.
	*>
	ViewportBuilder viewport;
	<*
	 Level of the multisample anti-aliasing (MSAA) of the framebuffer (Rust: `multisampling`; GLOW and WGPU). Must be
	 a power of two; higher gives smoother 3D. 0 turns it off (default).

	 egui already performs anti-aliasing via "feathering" (controlled by the tessellation options), but if you are
	 embedding 3D in egui you may want to turn on multisampling.
	*>
	ushort multisampling;
	<* Bits of depth buffer (Rust: `depth_buffer`; GLOW and WGPU). egui doesn't need one, so the default is 0. *>
	char depth_buffer;
	<* Bits of stencil buffer (Rust: `stencil_buffer`; GLOW and WGPU). egui doesn't need one, so the default is 0. *>
	char stencil_buffer;
	<* What rendering backend to use (Rust: `renderer`). *>
	Renderer renderer;
	<*
	 What happens when you close the main eframe window (Rust: `run_and_return`). If true (default), execution
	 continues after the eframe window is closed (`run_native` returns); if false, the process exits.
	*>
	bool run_and_return;
	<*
	 Hook into the building of the window (Rust: `window_builder`): called with the ViewportBuilder just before the
	 window is created, in case you need to make platform specific changes to the window appearance.
	*>
	WindowBuilderHook window_builder;
	<* Passed to `window_builder`. *>
	void* window_builder_user;
	<*
	 Hook into the building of an event loop before it is run (Rust: `event_loop_builder`). Specify a callback here in
	 case you need to make platform specific changes to the event loop before it is run (see `EventLoopBuilder`).
	*>
	EventLoopBuilderHook event_loop_builder;
	<* Passed to `event_loop_builder`. *>
	void* event_loop_builder_user;
	<*
	 On desktop: center the window on the screen when it opens (Rust: `centered`).

	 Platform specific: in Rust, Wayland is currently not supported.
	*>
	bool centered;
	<* Configures the glow renderer (Rust: `glow_options`): vsync, shader version. *>
	GlowConfiguration glow_options @feat(EGUI_GLOW);
	<*
	 Configures wgpu instance / device / adapter / surface creation and the render loop (Rust: `wgpu_options`):
	 present mode, frame latency, device setup.
	*>
	WgpuConfiguration wgpu_options @feat(EGUI_WGPU);
	<* Whether the native window position and size are persisted and restored on the next run (Rust: `persist_window`). *>
	bool persist_window;
	<*
	 Rust: `system_font_fallback` (load system fonts on demand for characters that the installed fonts lack, e.g. CJK,
	 Arabic or Devanagari). Default: true. Accepted for API parity: this port does not look up system fonts.
	*>
	bool system_font_fallback;
	<*
	 Where eframe stores the app state (Rust: `persistence_path`). If empty, a default data storage path for each
	 target system is used: `storage_dir(app_id)`/app.ron.
	*>
	String persistence_path;
	<*
	 Whether to apply dithering to minimize banding artifacts (Rust: `dithering`; GLOW and WGPU). Defaults to true.

	 Dithering assumes an sRGB output and thus applies noise to any input value that lies between two 8-bit values
	 after applying the sRGB OETF function, i.e. if it's not a whole 8-bit value in "gamma space". This means that
	 only inputs from texture interpolation and vertex colors should be affected in practice.
	*>
	bool dithering;
	<*
	 Should the platform clipboard keyboard shortcuts (e.g. Cmd/Ctrl+X/C/V) be translated into egui's Cut, Copy and
	 Paste events (Rust: `clipboard_shortcuts`)? Defaults to true.

	 Set this to false if you want to handle these key combinations yourself; they then arrive as ordinary key events
	 instead. Note that built-in widgets such as TextEdit then no longer respond to these shortcuts.

	 This applies to all viewports.
	*>
	bool clipboard_shortcuts;
	<*
	 Rust: `dispatch_timers_before_paint`: on Windows, run any due win32 timers (WM_TIMER) right before each repaint,
	 so precision touchpad inertia does not stall (see https://github.com/emilk/egui/issues/4350); a winit workaround.
	 Defaults to true. Accepted for API parity; no effect here.
	*>
	bool dispatch_timers_before_paint;
	<*
	 Android application for the event loop (Rust: `android_app`, `winit::platform::android::activity::AndroidApp`):
	 required on Android to create the event loop. Only on Android targets. This port has no Android window backend, so
	 `run_native` there fails with `UNSUPPORTED_BACKEND`; the field holds the `android_app*` of
	 android_native_app_glue for such a backend.
	*>
	void* android_app @if(env::ANDROID);

	// ---- C3 additions
	<* The window backend. GLOW can not paint on NATIVE windows: it then uses GLFW (or SDL3). *>
	WindowBackend window_backend;
	<* If the renderer can't start (no driver, no device), try the others: VULKAN, WGPU, GLOW. *>
	bool renderer_fallback;
	<* Wait for vertical sync when presenting with VULKAN (GLOW: `glow_options.vsync`, WGPU: `wgpu_options.surface`). *>
	bool vsync;
	<* Vulkan validation layer (only if installed). *>
	bool validation;
	<* Start with the dark theme, else the light one. *>
	bool dark_mode;
}

<* Constructors of `NativeOptions` (Rust: `impl Default for NativeOptions`). *>
module eframe::native_options @feat(!WASM);
import eframe, std::core::env;

<*
 The default options (Rust: `NativeOptions::default`): no viewport settings (800 x 600, resizable, decorated), the
 default renderer on the NATIVE window backend with fallbacks, persistence of the window, dithering and clipboard
 shortcuts on, dark theme, vsync; wgpu with the LOW_LATENCY surface config like Rust.
*>
fn NativeOptions default_()
{
	NativeOptions o = {
		.renderer = renderer::default_(),
		.run_and_return = true,
		.persist_window = true,
		.system_font_fallback = true,
		.dithering = true,
		.clipboard_shortcuts = true,
		.dispatch_timers_before_paint = true,
		.window_backend = NATIVE,
		.renderer_fallback = true,
		.vsync = true,
		.validation = env::COMPILER_SAFE_MODE,
		.dark_mode = true,
	};
	$if $feat(EGUI_GLOW):
		o.glow_options = eframe::default_glow_options();
	$endif
	$if $feat(EGUI_WGPU):
		o.wgpu_options = eframe::default_wgpu_options();
	$endif
	return o;
}

module eframe @feat(!WASM);
import egui, emath, ecolor, epaint, raw_window_handle, egui_winit, std::io, std::core::env, libc;

<*
 Information about the integration passed to the app each frame (Rust: `eframe::IntegrationInfo`), from `Frame.info` /
 `CreationContext.integration_info`.
*>
struct IntegrationInfo
{
	<*
	 Seconds of CPU usage on the previous frame: `App.ui` as well as rendering (UI + tessellation + painting), excluding
	 vsync waits; see `has_cpu_usage`.
	*>
	float cpu_usage;
	<* Is `cpu_usage` known (false before the first frame; Rust `Option::None`)? *>
	bool has_cpu_usage;
}

<*
 Access to the app's root window, for the code that creates embedded views in it (Rust: `eframe::EmbeddedViews`, see
 embedded_view.rs). Embedded views are parts of the UI that the platform draws instead of egui, such as a web view, a
 map or a video player.

 Get it from `CreationContext.embedded_views` or `Frame.embedded_views`. Natively, `window_handle` gives the root
 window's handle, so a view can be added to that window.
*>
struct EmbeddedViews
{
	NativeWindowHandle handle_;
	bool attached_;
}

<*
 The window the views go in (Rust: `impl HasWindowHandle for EmbeddedViews`).
 @return? NO_WINDOW_HANDLE : "detached (a kittest frame)"
*>
fn NativeWindowHandle? EmbeddedViews.window_handle(&self)
{
	if (!self.attached_ || !self.handle_.is_valid()) return NO_WINDOW_HANDLE~;
	return self.handle_;
}

<* What a running native runner offers to `Frame` (implemented by eframe::runner::Runner). *>
interface FrameBackend
{
	<* Ask the window to close after this frame. *>
	fn void frame_close();
	<* True while the window is minimized. *>
	fn bool frame_is_minimized();
	<* Client area size in points. *>
	fn Vec2 frame_inner_size();
	<* GPU / GL renderer name, allocated with `allocator`. *>
	fn String frame_adapter_name(Allocator allocator);
	<* The renderer in use. *>
	fn Renderer frame_renderer();
	<* The window backend in use. *>
	fn WindowBackend frame_window_backend();
	<* The native platform window, for `Frame.set_traffic_lights_position` (an NSWindow on macOS). *>
	fn void* frame_platform_window();
	<* The window of the viewport whose pass runs now (the root window outside a pass), as an egui_winit window. *>
	fn egui_winit::WinitWindow frame_winit_window();
}

<*
 Represents the surroundings of your app (Rust: `eframe::Frame`). It provides methods to inspect the surroundings
 (are we on the web?), access to persistent storage, and access to the rendering backend. It gives information and
 control over the native window and is passed to App.update / App.ui.
*>
struct Frame
{
	<* The running runner; null in a `frame::new_kittest()` frame. *>
	FrameBackend backend;
	<*
	 A place where you can store custom data in a way that persists when you restart the app. Null when the app has
	 no id; use `storage()`.
	*>
	Storage storage_;
	<* Information about the integration (Rust: `Frame::info`). Updated before each frame. *>
	IntegrationInfo info_;
	<* See `embedded_views()` (Rust: `Frame::embedded_views`). *>
	EmbeddedViews embedded_views_;
	<*
	 The activation token the windowing system last handed us, waiting to be taken by the app (empty: none). See
	 `request_activation_token` and `take_activation_token`.
	*>
	String activation_token_;
	<* The glow painter, for `gl` / `register_native_glow_texture`. *>
	GlowPainterImpl* glow_painter_ @feat(EGUI_GLOW);
	<* The wgpu painter, for `wgpu_render_state` / `wgpu_surface_config`. *>
	WgpuPainterImpl* wgpu_painter_ @feat(EGUI_WGPU);
}

<*
 Close the window after this frame (App.save and App.on_exit are then called). Like any close request the next frame
 has `ctx.viewport().close_requested()` set, and the app can cancel it with ViewportCommand CANCEL_CLOSE.
 Same as `ctx.send_viewport_cmd({ .kind = CLOSE })`, which is how Rust eframe does it.
*>
fn void Frame.close(&self) { if (self.backend) self.backend.frame_close(); }
<* True while the window is minimized. *>
fn bool Frame.is_minimized(&self) => self.backend ? self.backend.frame_is_minimized() : false;
<* Size of the window's client area in points. *>
fn Vec2 Frame.inner_size(&self) => self.backend ? self.backend.frame_inner_size() : (Vec2){ 0, 0 };
<* Name of the GPU in use (allocated with `allocator`). *>
fn String Frame.adapter_name(&self, Allocator allocator) => self.backend ? self.backend.frame_adapter_name(allocator) : "".copy(allocator);
<* Information about the integration, e.g. the CPU time of the last frame (Rust: `Frame::info`). *>
fn IntegrationInfo Frame.info(&self) => self.info_;
<* True if you are in a web environment (Rust: `Frame::is_web`): always false for native apps. *>
fn bool Frame.is_web(&self) => false;
<* The renderer that paints the app (may differ from NativeOptions.renderer after a fallback). *>
fn Renderer Frame.renderer(&self) => self.backend ? self.backend.frame_renderer() : renderer::default_();
<* The window backend of the app. *>
fn WindowBackend Frame.window_backend(&self) => self.backend ? self.backend.frame_window_backend() : NATIVE;
<*
 The `EmbeddedViews` of the root window: access to the window for the code that creates embedded views in it, such as
 web views (Rust: `Frame::embedded_views`).
*>
fn EmbeddedViews* Frame.embedded_views(&self) => &self.embedded_views_;

<*
 A place where you can store custom data in a way that persists when you restart the app (Rust: `Frame::storage`).
 @return? NO_STORAGE
*>
fn Storage? Frame.storage(&self)
{
	if (!self.storage_) return NO_STORAGE~;
	return self.storage_;
}

<*
 A place where you can store custom data in a way that persists when you restart the app, to change it (Rust:
 `Frame::storage_mut`; a C3 interface is always mutable).
 @return? NO_STORAGE
*>
fn Storage? Frame.storage_mut(&self) => self.storage();

<*
 The native window (Rust: `impl HasWindowHandle for Frame`; `Frame::winit_window` has no counterpart: there is no
 winit window, the handle is the platform's).
 @return? NO_WINDOW_HANDLE
*>
fn NativeWindowHandle? Frame.window_handle(&self) => self.embedded_views_.window_handle();

<*
 The display connection of the window, inside the same handle (`.display`: HINSTANCE, X11 Display*, ...)
 (Rust: `impl HasDisplayHandle for Frame`).
 @return? NO_WINDOW_HANDLE
*>
fn NativeWindowHandle? Frame.display_handle(&self) => self.embedded_views_.window_handle();

<*
 Access to the current window, i.e. the one the active viewport is rendered to (Rust: `Frame::winit_window`, a
 `winit::window::Window`). Here it is the window backend's `egui_winit::WinitWindow` (egui_win32 / egui_x11 /
 egui_cocoa / egui_glfw / egui_sdl3 `Window`, which play winit's role).
 @return? NO_WINDOW_HANDLE : "headless (tests etc.; Rust `None`)"
*>
fn egui_winit::WinitWindow? Frame.winit_window(&self)
{
	if (!self.backend) return NO_WINDOW_HANDLE~;
	egui_winit::WinitWindow w = self.backend.frame_winit_window();
	if (!w) return NO_WINDOW_HANDLE~;
	return w;
}


<*
 Ask the windowing system for a fresh activation token (Linux only; Wayland xdg-activation / X11 startup
 notification). Rust: `Frame::request_activation_token`.

 The token lets you hand your focus to a process you are about to spawn: pass it in the `XDG_ACTIVATION_TOKEN`
 environment variable and the compositor grants the new window focus instead of tripping its focus-stealing
 prevention. On X11 the token is a startup-notification id, which the child reads from `DESKTOP_STARTUP_ID`.

 In Rust the answer arrives asynchronously and is collected with `take_activation_token`. The window backends of this
 port have no such protocol, so no token ever arrives and `take_activation_token` stays empty.
*>
fn void Frame.request_activation_token(&self) {}

<*
 Take the activation token asked for with `request_activation_token`, if one has arrived (Rust:
 `Frame::take_activation_token`).

 Returns it at most once: a token is single-use, and the compositor invalidates it shortly after issuing it, so spawn
 the child process with it right away rather than storing it.
 @return? NO_ACTIVATION_TOKEN
*>
fn String? Frame.take_activation_token(&self)
{
	if (!self.activation_token_.len) return NO_ACTIVATION_TOKEN~;
	String t = self.activation_token_;
	self.activation_token_ = "";
	return t;
}

<* Constructors of `Frame`. *>
module eframe @feat(!WASM & !MACOS);
import egui, emath;

<*
 Position the native macOS "traffic lights" (close / minimize / maximize buttons) in a custom title bar: they are
 centered vertically in `title_bar_y` (the y-range of your title bar, measured from the top of the window), with the
 close button `left_margin` from the left edge. Both arguments are in egui points.

 Call this every frame: AppKit resets the position of the buttons whenever it lays out the window again (e.g. on
 resize), and this way they also follow changes to the zoom factor. The native spacing between the buttons is preserved.

 Meant to be used with `ViewportBuilder.with_fullsize_content_view`. Does nothing on other platforms.
 Rust: `Frame::set_traffic_lights_position`.
*>
fn void Frame.set_traffic_lights_position(&self, Context* egui_ctx, Rangef title_bar_y, float left_margin) {}

module eframe::frame @feat(!WASM);
import eframe;

<* A frame that is not attached to any window or storage, for tests (Rust: `Frame::_new_kittest`). *>
fn Frame new_kittest() => {};

module eframe @feat(!WASM & EGUI_GLOW);
import egui, epaint, egui_glow, opengl::gl;

<* Options of the glow renderer (Rust: `egui_glow` / `NativeOptions::glow_options`). *>
alias GlowConfiguration = egui_glow::GlowConfiguration;
<* The OpenGL function loader (Rust: `glow::Context`'s loader). *>
alias GetProcAddressFn = egui_glow::GetProcAddressFn;
alias GlowPainterImpl @private = egui_glow::Painter;

<* NativeOptions.glow_options of `native_options::default_()`. *>
fn GlowConfiguration default_glow_options() => egui_glow::glow_configuration::default_();

<*
 A reference to the underlying OpenGL context: the OpenGL function loader of the glow renderer (Rust: `Frame::gl`, an
 `Arc<glow::Context>`; here the GL functions are global and loaded through this loader).

 This can be used, for instance, to render things to offscreen buffers, to read the pixel buffer from the previous
 frame (glReadPixels) or to render things behind the egui windows. Note that all egui painting is deferred to after
 the call to `App.ui` (egui only collects shapes and eframe paints them all in one go later on).

 To get it, compile with the EGUI_GLOW feature and run eframe using `Renderer.GLOW`.
 @return? NOT_FOUND : "not painting with GLOW"
*>
fn egui_glow::GetProcAddressFn? Frame.gl(&self)
{
	if (!self.glow_painter_) return NOT_FOUND~;
	return self.glow_painter_.gl();
}

<*
 Register your own GL texture, and then use the returned TextureId to draw it with egui (Rust:
 `Frame::register_native_glow_texture`). Unlike Rust, the painter does not take ownership of the texture: it never
 deletes it, so delete it yourself once you are done with it.
 @require self.glow_painter_ != null : "only when painting with GLOW"
*>
fn TextureId Frame.register_native_glow_texture(&self, gl::GLuint native) => self.glow_painter_.register_native_texture(native);

module eframe @feat(!WASM & EGUI_WGPU);
import egui_wgpu;

<* Options of the wgpu renderer (Rust: `egui_wgpu::WgpuConfiguration`). *>
alias WgpuConfiguration = egui_wgpu::WgpuConfiguration;
<* The wgpu device, queue and renderer (Rust: `egui_wgpu::RenderState`). *>
alias RenderState = egui_wgpu::RenderState;
alias WgpuPainterImpl @private = egui_wgpu::Painter;

<* NativeOptions.wgpu_options of `native_options::default_()`: low-latency presentation. *>
fn WgpuConfiguration default_wgpu_options() => egui_wgpu::wgpu_configuration::default_().with_surface_config(egui_wgpu::surface_config::LOW_LATENCY);

<*
 The underlying WGPU render state: device, queue, renderer, ... (Rust: `Frame::wgpu_render_state`). Only available
 when compiling with the EGUI_WGPU feature and using `Renderer.WGPU`.

 Can be used to manage GPU resources for custom rendering with WGPU using paint callbacks.
 @return? NOT_FOUND : "not painting with WGPU"
*>
fn egui_wgpu::RenderState*? Frame.wgpu_render_state(&self)
{
	if (!self.wgpu_painter_) return NOT_FOUND~;
	return self.wgpu_painter_.render_state() ?? NOT_FOUND~;
}

<*
 The surface configuration (present mode, frame latency) of the window (Rust: `Frame::wgpu_surface_config`).
 @return? NOT_FOUND : "not painting with WGPU"
*>
fn egui_wgpu::SurfaceConfig? Frame.wgpu_surface_config(&self)
{
	if (!self.wgpu_painter_) return NOT_FOUND~;
	return self.wgpu_painter_.surface_config();
}

<*
 Set the surface config (present mode, frame latency) the app wants the wgpu renderer to use (Rust:
 `Frame::set_wgpu_surface_config`). No-op unless we are rendering with WGPU.

 The config might not take effect if the surface does not support the requested present mode.
*>
fn void Frame.set_wgpu_surface_config(&self, egui_wgpu::SurfaceConfig config)
{
	if (self.wgpu_painter_) self.wgpu_painter_.set_surface_config(config);
}

module eframe @feat(!WASM);
import egui, emath, ecolor, epaint, raw_window_handle, egui_winit, std::io, std::core::env, libc;

<* Data that is passed to `AppCreator` that can be used to set up and initialize your app (Rust: `eframe::CreationContext`). *>
struct CreationContext
{
	<* The egui Context. You can use this to customize the look of egui, e.g. set fonts or visuals (Rust: `egui_ctx`). *>
	Context* egui_ctx;
	<* Information about the surrounding environment (Rust: `integration_info`). *>
	IntegrationInfo integration_info;
	<* You can use the storage to restore app state (null without an app id; Rust: `storage: Option<&dyn Storage>`). *>
	Storage storage;
	<*
	 The OpenGL function loader, to initialize OpenGL resources (e.g. shaders) that you might want to use later from a
	 paint callback. Only available with EGUI_GLOW and `Renderer.GLOW`, null otherwise
	 (Rust: `gl: Option<Arc<glow::Context>>`).
	*>
	GetProcAddressFn gl @feat(EGUI_GLOW);
	<* The `get_proc_address` wrapper of the underlying GL context; null without GLOW (Rust: `get_proc_address`). *>
	GetProcAddressFn get_proc_address @feat(EGUI_GLOW);
	<*
	 The underlying WGPU render state, which can be used to manage GPU resources for custom rendering with WGPU using
	 paint callbacks. Only available with EGUI_WGPU and `Renderer.WGPU`, null otherwise (Rust: `wgpu_render_state`).
	*>
	RenderState* wgpu_render_state @feat(EGUI_WGPU);
	<* See `embedded_views()`. *>
	EmbeddedViews embedded_views_;
	<* See `winit_window()` (null when headless). *>
	egui_winit::WinitWindow winit_window_;
}

<*
 Access to the root window (Rust: `CreationContext::winit_window`), as the window backend's `egui_winit::WinitWindow`.
 @return? NO_WINDOW_HANDLE : "headless (tests etc.; Rust `None`)"
*>
fn egui_winit::WinitWindow? CreationContext.winit_window(&self)
{
	if (!self.winit_window_) return NO_WINDOW_HANDLE~;
	return self.winit_window_;
}

<*
 The `EmbeddedViews` of the root window: access to the window for the code that creates embedded views in it, such as
 web views (Rust: `CreationContext::embedded_views`).
*>
fn EmbeddedViews* CreationContext.embedded_views(&self) => &self.embedded_views_;

<*
 The native window (Rust: `impl HasWindowHandle for CreationContext`).
 @return? NO_WINDOW_HANDLE
*>
fn NativeWindowHandle? CreationContext.window_handle(&self) => self.embedded_views_.window_handle();

<*
 The display connection, inside the same handle (Rust: `impl HasDisplayHandle for CreationContext`).
 @return? NO_WINDOW_HANDLE
*>
fn NativeWindowHandle? CreationContext.display_handle(&self) => self.embedded_views_.window_handle();

<* Constructors of `CreationContext`. *>
module eframe::creation_context @feat(!WASM);
import eframe, egui;

<* A creation context with only an egui Context, for tests (Rust: `CreationContext::_new_kittest`). *>
fn CreationContext new_kittest(Context* egui_ctx) => { .egui_ctx = egui_ctx };

<* Constructors of `EmbeddedViews`. *>
module eframe::embedded_views @feat(!WASM);
import eframe, raw_window_handle;

<* Creates embedded views that aren't attached to a window, for tests (Rust: the crate-private `EmbeddedViews::detached`). *>
fn EmbeddedViews detached() => {};
<* The views of the window `handle` (Rust: the crate-private `EmbeddedViews::new`). *>
fn EmbeddedViews new(NativeWindowHandle handle) => { .handle_ = handle, .attached_ = true };

module eframe @feat(!WASM);
import egui, emath, ecolor, epaint, raw_window_handle, std::io, std::core::env, libc;

<* No renderer for the requested NativeOptions.renderer (or any fallback) is compiled in (EGUI_VULKAN / EGUI_WGPU / EGUI_GLOW). *>
excuse NO_RENDERER;
<* The renderer can not paint on the requested window backend, or the backend's feature (EGUI_GLFW / EGUI_SDL3 / EGUI_GFX) is off. *>
excuse UNSUPPORTED_BACKEND;

<* Is `renderer` compiled in (and has a window backend it can paint on)? *>
fn bool renderer_available(Renderer renderer)
{
	switch (renderer)
	{
		case VULKAN: return $feat(EGUI_VULKAN);
		case WGPU: return $feat(EGUI_WGPU);
		case GLOW: return $feat(EGUI_GLOW) && ($feat(EGUI_GLFW) || $feat(EGUI_SDL3) || $feat(EGUI_GFX));
	}
}

<*
 The window backend `renderer` would use when `requested` is asked for: GLOW on NATIVE moves
 to GLFW (or SDL3 when GLFW is not compiled in, or GFX when only egui_gfx is).
*>
fn WindowBackend resolve_window_backend(Renderer renderer, WindowBackend requested)
{
	if (renderer == GLOW && requested == NATIVE) return $feat(EGUI_GLFW) ? GLFW : ($feat(EGUI_SDL3) || !$feat(EGUI_GFX)) ? SDL3 : GFX;
	return requested;
}

<* The status of `EframeWinitApplication.pump_eframe_app` (Rust: `eframe::EframePumpStatus`). *>
enum EframePumpStatusKind : char
{
	<*
	 The final state of the control flow after all events have been dispatched: keep pumping. Callers should perform
	 the action that is appropriate for `control_flow`, which says when the app next wants to run.
	*>
	CONTINUE,
	<* The app has quit: `exit_code` is the exit code for the application. *>
	EXIT,
}

<* What the app wants from the event loop until the next pump (Rust: `winit::event_loop::ControlFlow`). *>
enum ControlFlowKind : char
{
	POLL,         // run again as soon as possible
	WAIT,         // wait for input
	WAIT_UNTIL,   // wait for input, or until `wait_until`
}

<* Rust: `winit::event_loop::ControlFlow`. *>
struct ControlFlow
{
	ControlFlowKind kind;
	<* WAIT_UNTIL: seconds from the pump call on which egui wants the next frame. *>
	double wait_until;
}

<*
 Either an exit code or a control flow, the result of `EframeWinitApplication.pump_eframe_app` (Rust:
 `eframe::EframePumpStatus::{Continue(ControlFlow), Exit(i32)}`).
*>
struct EframePumpStatus
{
	EframePumpStatusKind kind;
	<* CONTINUE: the final state of the control flow after all events have been dispatched. *>
	ControlFlow control_flow;
	<* EXIT: the exit code for the application. *>
	int exit_code;
}

<* A running eframe app: what `run_native` drives (implemented by eframe::runner::Runner). *>
interface WinitApp
{
	<* Handle the pending events and run a frame if one is due, waiting at most `timeout` seconds (< 0: until something happens). *>
	fn EframePumpStatus? pump(double timeout);
	<* Save, call App.on_exit (if not done yet) and free the window, the renderer and the app's runner. *>
	fn void destroy();
	<* The egui Context of the app. *>
	fn Context* egui_ctx();
	<* The app. *>
	fn App app();
}

<*
 An eframe app created by `create_native` that you drive yourself with `pump_eframe_app`, e.g. next to your own
 windows (Rust: `eframe::EframeWinitApplication`, an `ApplicationHandler` run on your winit `EventLoop`). Free with
 `destroy`.
*>
struct EframeWinitApplication
{
	WinitApp wrapper;
}

<*
 Pump the event queue to check for and dispatch pending events to this application: handle them and run a frame if one
 is due, waiting at most `timeout` seconds for events (< 0: until there are events or egui wants a frame). Returns
 EXIT once the window has closed (the app is then saved and App.on_exit has run; call `destroy`), else CONTINUE with
 the control flow. This is useful when the eframe loop is not the main loop of your application.
 Rust: `EframeWinitApplication::pump_eframe_app`.
 @return? NO_RENDERER : "or another renderer fault from painting the frame"
*>
fn EframePumpStatus? EframeWinitApplication.pump_eframe_app(&self, double timeout = -1) => self.wrapper.pump(timeout);
<* Close the window and free everything; calls App.on_exit first if the app has not exited yet. *>
fn void EframeWinitApplication.destroy(&self)
{
	if (self.wrapper) self.wrapper.destroy();
	self.wrapper = null;
}
<* The egui Context of the app. *>
fn Context* EframeWinitApplication.egui_ctx(&self) => self.wrapper.egui_ctx();
<* The app that the creator returned. *>
fn App EframeWinitApplication.app(&self) => self.wrapper.app();

<*
 Provides a proxy for your native eframe application to run on your own event loop: create the window, the renderer
 and the app, without running it, then drive it with `pump_eframe_app` (Rust: `eframe::create_native`, which takes your
 winit EventLoop; here each window backend has its own event queue). See `run_native` for details about `app_name`.
 `egui_ctx` (may be null) is used instead of a new Context, like `run_native_ext`.
 @return? NO_RENDERER, UNSUPPORTED_BACKEND : "or the fault of the window backend, the renderer or your AppCreator"
*>
fn EframeWinitApplication? create_native(String app_name, NativeOptions options, AppCreator app_creator, void* user = null, Context* egui_ctx = null)
{
	Renderer[3] order = { options.renderer, VULKAN, WGPU };
	usz count = 1;
	if (options.renderer_fallback)
	{
		foreach (r : (Renderer[]){ VULKAN, WGPU, GLOW })
		{
			if (r != options.renderer) order[count++] = r;
		}
	}
	fault last = NO_RENDERER;
	for (usz i = 0; i < count; i++)
	{
		Renderer renderer = order[i];
		if (!renderer_available(renderer)) continue;
		WindowBackend backend = resolve_window_backend(renderer, options.window_backend);
		bool started;
		WinitApp? app = create_with(renderer, backend, app_name, &options, app_creator, user, egui_ctx, &started);
		if (catch err = app)
		{
			if (started) return err~;
			last = err;
			if (i + 1 < count) io::eprintfn("eframe: %s on %s unavailable (%s), trying another renderer", renderer, backend, err);
			continue;
		}
		return { app };
	}
	return last~;
}

<*
 This is how you start a native (desktop) app: open a window and run the app from `app_creator` until the window is
 closed (Rust: `eframe::run_native`). This function can fail if we fail to set up a graphics context.

 `app_name` is the name of your app, an identifier used for the save location of persistence (see `App.save`). It is
 also used as the application id on wayland. It is the window title and storage id unless `options.viewport` sets a
 title / app id. For application ID conventions, see the Desktop Entry Spec
 (https://specifications.freedesktop.org/desktop-entry-spec/desktop-entry-spec-latest.html#desktop-file-id).

 With `renderer_fallback`, a renderer that can not start makes eframe try the next of VULKAN, WGPU, GLOW that is
 compiled in. With `run_and_return` off the process exits when the window closes.
 @return? NO_RENDERER, UNSUPPORTED_BACKEND : "or the fault of the window backend (egui_win32::WINDOW_CREATION_FAILED, ...), the renderer (egui_vulkan::NO_VULKAN_DEVICE, ...) or your AppCreator"
*>
fn void? run_native(String app_name, NativeOptions options, AppCreator app_creator, void* user = null)
	=> run_native_ext(app_name, options, null, app_creator, user);

<*
 `run_native` with your own egui Context (may be null for a new one): it is not freed, so you can keep using its
 state after the run (Rust: `eframe::run_native_ext`).
 @return? NO_RENDERER, UNSUPPORTED_BACKEND : "or the fault of the window backend, the renderer or your AppCreator"
*>
fn void? run_native_ext(String app_name, NativeOptions options, Context* egui_ctx, AppCreator app_creator, void* user = null)
{
	EframeWinitApplication app = create_native(app_name, options, app_creator, user, egui_ctx)!;
	defer app.destroy();
	while (true)
	{
		EframePumpStatus status = app.pump_eframe_app()!;
		if (status.kind == EXIT) break;
	}
	if (!options.run_and_return)
	{
		app.destroy();
		libc::exit(0);
	}
}

<* An App that shows a `UiFrameFn` (the app of `run_ui_native`). *>
struct UiFnApp (App)
{
	UiFrameFn ui_fun;
	void* user;
}

<* App.ui of a UiFnApp: forwards to `ui_fun`. *>
fn void UiFnApp.ui(&self, Ui* ui, Frame* frame) @dynamic => self.ui_fun(ui, frame, self.user);

<*
 The simplest way to get started when writing a native app: open a window that calls `ui_fun(ui, frame, user)` every
 frame (Rust: `eframe::run_ui_native`, with a closure).

 This does NOT support persistence of custom user data; for that you need `run_native`. It does, however, persist
 egui data (window positions and sizes, how far the user has scrolled in a scroll area, etc.).
 @return? NO_RENDERER, UNSUPPORTED_BACKEND : "or the fault of the window backend or the renderer"
*>
fn void? run_ui_native(String app_name, NativeOptions options, UiFrameFn ui_fun, void* user = null)
{
	UiFnApp app = { ui_fun, user };
	return run_native(app_name, options, fn App?(CreationContext* cc, void* data) => (UiFnApp*)data, &app);
}

<* run_native with Renderer.VULKAN and no fallback. *>
fn void? run_vulkan(String app_name, NativeOptions options, AppCreator app_creator, void* user = null)
{
	options.renderer = VULKAN;
	options.renderer_fallback = false;
	return run_native(app_name, options, app_creator, user);
}

<* run_native with Renderer.GLOW (on a GLFW or SDL3 window) and no fallback: the OpenGL path for older systems. *>
fn void? run_glow(String app_name, NativeOptions options, AppCreator app_creator, void* user = null)
{
	options.renderer = GLOW;
	options.renderer_fallback = false;
	return run_native(app_name, options, app_creator, user);
}

// ---------------------------------------------------------------------------
// run_simple_native: a function instead of an App type (older eframe).

<* An App made from a plain Context function and a user pointer (older eframe's `run_simple_native`). *>
struct SimpleApp (App)
{
	egui::ContextFn update_fn;
	void* user;
}

<* App.update of a SimpleApp: forwards to `update_fn`. *>
fn void SimpleApp.update(&self, Context* ctx, Frame* frame) @dynamic => self.update_fn(ctx, self.user);

<* Open a window that calls `update(ctx, user)` every frame (older eframe's `run_simple_native`; see `run_ui_native`). *>
fn void? run_simple_native(String app_name, NativeOptions options, egui::ContextFn update, void* user = null)
{
	SimpleApp app = { update, user };
	return run_native(app_name, options, fn App?(CreationContext* cc, void* data) => (SimpleApp*)data, &app);
}

<* The native window backend of the target platform. *>
module eframe::platform @feat(WIN32);
import egui_win32;
<* The native window of the backend (the role of egui-winit). *>
alias Window = egui_win32::Window;
<* How to create the Window. *>
alias WindowOptions = egui_win32::WindowOptions;
<* Input state of the backend. *>
alias State = egui_win32::State;
<* Create a window for a viewport (Rust: `egui_winit::create_window`). *>
alias create_window = egui_win32::create_window;

module eframe::platform @feat(LINUX);
import egui_x11;
<* The native window of the backend (the role of egui-winit). *>
alias Window = egui_x11::Window;
<* How to create the Window. *>
alias WindowOptions = egui_x11::WindowOptions;
<* Input state of the backend. *>
alias State = egui_x11::State;
<* Create a window for a viewport (Rust: `egui_winit::create_window`). *>
alias create_window = egui_x11::create_window;

module eframe::platform @feat(MACOS);
import egui_cocoa;
<* The native window of the backend (the role of egui-winit). *>
alias Window = egui_cocoa::Window;
<* How to create the Window. *>
alias WindowOptions = egui_cocoa::WindowOptions;
<* Input state of the backend. *>
alias State = egui_cocoa::State;
<* Create a window for a viewport (Rust: `egui_winit::create_window`). *>
alias create_window = egui_cocoa::create_window;
