<*
 eframe on the web (Rust's `eframe::WebRunner`): runs an `eframe::App` in a `<canvas>` of a web
 page, painting with WebGPU (WebGL2 fallback) through egui_web and web/egui.js.

   HelloApp app;              // globals: they must outlive main
   eframe::WebRunner runner;

   fn void main()
   {
       app.init();
       runner = web_runner::new();
       if (catch err = runner.start("the_canvas_id", web_options::default_(), fn App?(eframe::CreationContext* cc, void* user) => (HelloApp*)user, &app))
       {
           io::eprintfn("Failed to start eframe: %s", err);
       }
   }

 `start` returns at once: the browser then drives the app with requestAnimationFrame, calling the
 exported `egui_frame` whenever there was input or egui asked for a repaint. Only one runner can
 be active per page.
*>
module eframe @feat(WASM);
import egui, emath, ecolor, epaint, egui_web, eframe::web, std::io, std::math @norecurse;

<* Decides something about one egui input event (Rust: `Box<dyn Fn(&egui::Event) -> bool>` of WebOptions). *>
alias EventPredicate = egui_web::EventPredicate;

<* Options when using eframe in a web page (Rust: `eframe::WebOptions`). Start from `web_options::default_()` or DEFAULT_WEB_OPTIONS. *>
struct WebOptions
{
	<*
	 What rendering backend to use (Rust: `renderer`). WGPU: WebGPU, falling back to WebGL2 when the browser has none;
	 GLOW: WebGL2 only.
	*>
	Renderer renderer;
	<*
	 Number of bits in the depth buffer (Rust: `depth_buffer`). egui doesn't need one, so the default is 0.
	 Accepted for API parity: egui.js paints without a depth buffer.
	*>
	char depth_buffer;
	<*
	 Which version of WebGL context to select with GLOW (Rust: `webgl_context_option`). Default: BEST_FIRST.
	 egui.js always creates WebGL2.
	*>
	WebGlContextOption webgl_context_option;
	<*
	 Configures the glow (WebGL) painter (Rust: `glow_options: egui_glow::GlowConfiguration`; eframe's web glow painter
	 reads only `shader_version`). Accepted for API parity: egui.js' WebGL2 shaders are always GLSL ES 3.00, and the
	 browser paces the frames.
	*>
	GlowConfiguration glow_options;
	<*
	 Configures the wgpu (WebGPU) painter (Rust: `wgpu_options: egui_wgpu::WgpuConfiguration`). Accepted for API parity:
	 egui.js requests the adapter before the app starts (high-performance) and a WebGPU canvas has no present modes,
	 frame latency or surface statuses.
	*>
	WgpuConfiguration wgpu_options;
	<*
	 Rust: `dithering`: apply dithering to minimize banding artifacts. Dithering assumes an sRGB output and thus
	 applies noise to any input value that lies between two 8-bit values after the sRGB OETF, so only inputs from
	 texture interpolation and vertex colors should be affected in practice. Defaults to true.
	 Accepted for API parity: egui.js' shaders always dither.
	*>
	bool dithering;
	<*
	 Whether the web event corresponding to an egui event should be propagated to the rest of the web page: true means
	 `stopPropagation` is called and the event is not propagated (Rust: `should_stop_propagation`).
	 null (default): always stop.
	*>
	EventPredicate should_stop_propagation;
	<* Passed to `should_stop_propagation`. *>
	void* should_stop_propagation_user;
	<*
	 Whether the web event corresponding to an egui event should have `preventDefault` called on it (Rust:
	 `should_prevent_default`). null (default): egui's rule.
	*>
	EventPredicate should_prevent_default;
	<* Passed to `should_prevent_default`. *>
	void* should_prevent_default_user;
	<*
	 Maximum rate at which to repaint (Rust: `max_fps: Option<u32>`). Can be used to artificially reduce the repaint
	 rate below vsync in order to save resources. 0 = no limit beyond the display's.
	*>
	uint max_fps;

	// ---- C3 additions
	<* Used when not following the system theme. *>
	bool dark_mode;
	<* Use the browser's prefers-color-scheme. *>
	bool follow_system_theme;
	<* The localStorage item the app's Storage is kept in. Empty: "eframe". *>
	String app_id;
	<* Keep a Storage (localStorage) and call App.save / restore egui's memory. *>
	bool persistence;
}

<*
 The web counterpart of Rust's `egui_glow::GlowConfiguration` (egui_glow is native only here): see
 `WebOptions.glow_options`.
*>
struct GlowConfiguration
{
	<* Turn on vertical syncing (the browser always paces WebGL by requestAnimationFrame). Default true. *>
	bool vsync;
	<* The GLSL version of the shaders (Rust: `Option<ShaderVersion>`); DETECT (Rust `None`): pick from the context. *>
	WebGlShaderVersion shader_version;
}

<* Rust `egui_glow::ShaderVersion` as far as WebGL goes. *>
enum WebGlShaderVersion : char
{
	DETECT,   // Rust `None`: detect from the context
	ES100,    // GLSL ES 1.00 (WebGL1)
	ES300,    // GLSL ES 3.00 (WebGL2)
}

<* What the WebGPU adapter is asked for (`GPUPowerPreference`; Rust `wgpu::PowerPreference`). *>
enum WebPowerPreference : char
{
	NONE,
	LOW_POWER,
	HIGH_PERFORMANCE,
}

<*
 The web counterpart of Rust's `egui_wgpu::WgpuConfiguration` (egui_wgpu is native only here): see
 `WebOptions.wgpu_options`.
*>
struct WgpuConfiguration
{
	<* Rust `wgpu_setup` / `WgpuSetupCreateNew.power_preference`. Default HIGH_PERFORMANCE (what egui.js asks for). *>
	WebPowerPreference power_preference;
	<* Rust `surface.desired_maximum_frame_latency` (0 = default). *>
	uint desired_maximum_frame_latency;
}

<* The default WebOptions: WebGPU (WebGL2 fallback), follow the system theme, persistence on (see `web_options::default_`). *>
const WebOptions DEFAULT_WEB_OPTIONS = {
	.renderer = WGPU,
	.webgl_context_option = BEST_FIRST,
	.glow_options = { .vsync = true, .shader_version = DETECT },
	.wgpu_options = { .power_preference = HIGH_PERFORMANCE },
	.dithering = true,
	.dark_mode = true,
	.follow_system_theme = true,
	.persistence = true,
};

<*
 Information about the integration passed to the app each frame (Rust: `eframe::IntegrationInfo`), from `Frame.info` /
 `CreationContext.integration_info`.
*>
struct IntegrationInfo
{
	<* Information about the surrounding web environment: the browser and the URL of the page (Rust: `web_info`). Owned by the runner. *>
	WebInfo web_info;
	<*
	 Seconds of CPU usage on the previous frame: `App.ui` as well as rendering (UI + tessellation + painting commands),
	 except for vsync waiting; see `has_cpu_usage`.
	*>
	float cpu_usage;
	<* Is `cpu_usage` known (false before the first frame; Rust `None`)? *>
	bool has_cpu_usage;
}

<*
 Access to the canvas egui paints in, for the code that creates embedded views (parts of the UI that the platform draws
 instead of egui, such as a web view or a video player) next to it (Rust: `eframe::EmbeddedViews` on the web). Get it
 from `CreationContext.embedded_views` or `Frame.embedded_views`.
*>
struct EmbeddedViews
{
	<* Empty when not attached to a canvas, as in tests. *>
	String canvas_id_;
}

<*
 The id of the `<canvas>` egui paints into (Rust: `EmbeddedViews::canvas`, the canvas element). Missing for a `Frame`
 that isn't attached to a canvas, as in tests.
 @return? NOT_FOUND : "detached (a kittest frame)"
*>
fn String? EmbeddedViews.canvas(&self)
{
	if (!self.canvas_id_.len) return NOT_FOUND~;
	return self.canvas_id_;
}

extern fn int js_embedded_views_container(char* canvas_id, usz len, char* buf, usz cap) @wasm("egui", "js_embedded_views_container") @local;

<*
 The id of the container that the elements of views below egui's surface (`EmbeddedViewPlacement.BELOW`) go in
 (Rust: `EmbeddedViews::container`, which returns the element; C3 code has no DOM handles, so like `canvas` this
 gives its id, allocated with `allocator`).

 It is a `<div>` right before the canvas in the document, so the canvas paints over it. egui.js keeps its top left
 corner on the top left corner of the canvas, and it has a size of zero. Give each view's element
 `position: absolute`, with its `left` and `top` in CSS pixels relative to the canvas. The browser then scrolls and
 clips the view together with the canvas.

 The `<div>` forms its own stacking context, so the `z-index` of a view only orders it among the other views in it.
 Give each view's element a `z-index` of `EmbeddedViewOutput.z_index`, and `pointer-events: auto`, because the
 `<div>` has `pointer-events: none`.

 A canvas that has `position: static` gets an inline `position: relative` here (Rust: when a view below egui's
 surface is first shown), and keeps it: a positioned element is painted in front of a static one, so this keeps the
 canvas in front of the `<div>`.
 @return? NOT_FOUND : "not attached to a canvas, or the canvas was not in the document when eframe started, or was moved to another parent element since (egui.js only makes the <div> at startup, next to the canvas)"
*>
fn String? EmbeddedViews.container(&self, Allocator allocator = mem)
{
	String canvas = self.canvas()!;
	char[256] buf;
	int len = js_embedded_views_container(canvas.ptr, canvas.len, &buf, buf.len);
	if (len <= 0 || len > buf.len) return NOT_FOUND~;
	return ((String)buf[:len]).copy(allocator);
}

<*
 Represents the surroundings of your app (Rust: `eframe::Frame`). It provides methods to inspect the surroundings
 (are we on the web?), access to persistent storage, and access to the rendering backend. It gives information and
 control over the web page and is passed to App.update / App.ui.
*>
struct Frame
{
	WebRunner* runner;
	<* Information about the integration. *>
	IntegrationInfo info_;
	<* See `embedded_views()`. *>
	EmbeddedViews embedded_views_;
}

<*
 A place where you can store custom data in a way that persists when you restart the app (localStorage; Rust:
 `Frame::storage`).
 @return? NO_STORAGE : "WebOptions.persistence is off"
*>
fn Storage? Frame.storage(&self)
{
	if (!self.runner || !self.runner.has_storage) return NO_STORAGE~;
	return &self.runner.storage;
}

<*
 A place where you can store custom data in a way that persists when you restart the app, to change it (Rust:
 `Frame::storage_mut`).
 @return? NO_STORAGE : "WebOptions.persistence is off"
*>
fn Storage? Frame.storage_mut(&self) => self.storage();

<* Web apps can not close their page: does nothing (like eframe on the web). *>
fn void Frame.close(&self) {}
<* Always false on the web. *>
fn bool Frame.is_minimized(&self) => false;
<* Size of the canvas in points (CSS pixels). *>
fn Vec2 Frame.inner_size(&self) => self.runner ? self.runner.state.screen_size : (Vec2){ 0, 0 };
<* Name of the GPU adapter, or "WebGL2" (allocated with `allocator`). *>
fn String Frame.adapter_name(&self, Allocator allocator) => self.runner ? self.runner.painter.adapter_name(allocator) : "".copy(allocator);
<* Information about the integration: the CPU time of the last frame, the browser (Rust: `Frame::info`). *>
fn IntegrationInfo Frame.info(&self) => self.info_;
<* True if you are in a web environment (Rust: `Frame::is_web`): always true on the web. *>
fn bool Frame.is_web(&self) => true;
<* True if painting with WebGPU, false with WebGL2. *>
fn bool Frame.is_webgpu(&self) => self.runner && self.runner.painter.api == WEBGPU;
<*
 The `EmbeddedViews` of the root window: the canvas, for the code that creates embedded views, such as web views
 (Rust: `Frame::embedded_views`).
*>
fn EmbeddedViews* Frame.embedded_views(&self) => &self.embedded_views_;
<*
 Position the native macOS "traffic lights" (close / minimize / maximize buttons) in a custom title bar. macOS-only in
 Rust: does nothing on the web (Rust: `Frame::set_traffic_lights_position`).
*>
fn void Frame.set_traffic_lights_position(&self, Context* egui_ctx, Rangef title_bar_y, float left_margin) {}

<* Data that is passed to `AppCreator` that can be used to set up and initialize your app (Rust: `eframe::CreationContext` on the web). *>
struct CreationContext
{
	<* The egui Context. You can use this to customize the look of egui, e.g. set fonts or visuals (Rust: `egui_ctx`). *>
	Context* egui_ctx;
	<* Information about the surrounding environment (Rust: `integration_info`). *>
	IntegrationInfo integration_info;
	<* You can use the storage to restore app state: localStorage, or null with WebOptions.persistence off (Rust: `storage`). *>
	Storage storage;
	<* See `embedded_views()`. *>
	EmbeddedViews embedded_views_;
}

<*
 The `EmbeddedViews` of the root window: the canvas, for the code that creates embedded views, such as web views
 (Rust: `CreationContext::embedded_views`).
*>
fn EmbeddedViews* CreationContext.embedded_views(&self) => &self.embedded_views_;

<* This is how eframe runs your web application: runs an App in a canvas (Rust: `eframe::WebRunner`). Keep it alive (e.g. a global) while it runs. *>
struct WebRunner
{
	<* Allocates the runner's own memory: input events, storage entries, web info, paint commands (`web_runner::new`). *>
	Allocator allocator;
	Context ctx;
	egui_web::State state;
	egui_web::Painter painter;
	App app;
	Frame frame;
	<* Time in seconds (`egui_web::now`) when the next repaint should happen; inf = on input only. *>
	double repaint_at;
	<* Rate limit for repaint. 0 means "unlimited". The rate may still be limited by vsync. *>
	uint max_fps;
	LocalStorage storage;
	bool has_storage;
	bool persist_egui;
	double last_save;      // egui_web::now() of the last save
	double save_interval;
	bool running;
	bool in_frame;
	bool started_app;      // App.on_start ran
	<* Have we ever panicked? *>
	PanicHandler panic_handler;
	String canvas_id;
}

<* The runner that `egui_frame` drives. *>
WebRunner* active_runner @private;

<* Only one WebRunner can run per page. *>
excuse ALREADY_RUNNING;

<* Constructors of `WebRunner` and `WebOptions`. *>
module eframe::web_runner @feat(WASM);
import eframe, eframe::web::panic_handler;

<*
 A runner that is not running yet; installs the panic handler (Rust: `WebRunner::new`). The runner allocates its
 input, storage, web info and paint commands with `allocator`.
*>
fn WebRunner new(Allocator allocator = mem) => { .allocator = allocator, .panic_handler = panic_handler::install(allocator) };

module eframe::web_options @feat(WASM);
import eframe;

<* The default options (Rust: `WebOptions::default`): see DEFAULT_WEB_OPTIONS. *>
fn WebOptions default_() => eframe::DEFAULT_WEB_OPTIONS;

module eframe @feat(WASM);
import egui, emath, ecolor, epaint, egui_web, eframe::web, std::io, std::math @norecurse;

<*
 Create the application, install callbacks, and start running the app of `app_creator` in the
 `<canvas id=canvas_id>`, then return; the browser drives the frames (Rust: `WebRunner::start`, async there). A running
 runner is destroyed first. Fails if graphics can not be initialized or the app can not be created.
 @return? egui_web::CANVAS_NOT_FOUND : "no canvas with that id, or no WebGPU/WebGL2"
 @return? ALREADY_RUNNING : "another WebRunner runs on this page"
*>
fn void? WebRunner.start(&self, String canvas_id, WebOptions options, AppCreator app_creator, void* user = null)
{
	self.destroy();
	if (active_runner) return ALREADY_RUNNING~;
	Allocator allocator = self.allocator ?: mem;   // a zero WebRunner (not made by `web_runner::new`): the heap
	PanicHandler handler = self.panic_handler.installed ? self.panic_handler : web::panic_handler::install(allocator);
	*self = { .allocator = allocator, .repaint_at = 0, .max_fps = options.max_fps, .panic_handler = handler, .canvas_id = canvas_id };
	self.frame.runner = self;
	self.painter.init(canvas_id, options.renderer == GLOW, allocator)!;
	defer catch self.painter.destroy();
	self.ctx.init();
	defer catch self.ctx.free();
	bool dark = options.follow_system_theme ? egui_web::js_prefers_dark() != 0 : options.dark_mode;
	if (!dark) self.ctx.set_visuals(visuals::light());
	self.state.init((sz)self.painter.max_texture_side(), allocator);
	defer catch self.state.free();
	self.state.should_prevent_default = options.should_prevent_default;
	self.state.should_prevent_default_user = options.should_prevent_default_user;
	self.state.should_stop_propagation = options.should_stop_propagation;
	self.state.should_stop_propagation_user = options.should_stop_propagation_user;
	if (options.persistence)
	{
		self.storage.init(allocator: allocator);
		self.storage.load_from(options.app_id.len ? options.app_id : "eframe");
		self.has_storage = true;
		if (try text = self.storage.get_string(STORAGE_EGUI_MEMORY_KEY)) self.ctx.memory().load(text);
	}
	defer catch if (self.has_storage) self.storage.free();
	self.frame.info_.web_info = web::web_info(allocator);
	defer catch self.frame.info_.web_info.free(allocator);
	self.frame.embedded_views_ = { canvas_id };
	CreationContext cc = {
		.egui_ctx = &self.ctx,
		.integration_info = self.frame.info_,
		.storage = self.has_storage ? (Storage)&self.storage : null,
		.embedded_views_ = self.frame.embedded_views_,
	};
	self.app = app_creator(&cc, user)!;
	self.persist_egui = self.has_storage && app_persists_egui_memory(self.app);
	self.save_interval = app_auto_save_interval(self.app);
	self.last_save = egui_web::now();
	egui_web::set_active_state(&self.state);
	active_runner = self;
	self.running = true;
}

<* Has the app panicked (Rust: `WebRunner::has_panicked`)? *>
fn bool WebRunner.has_panicked(&self) => self.panic_handler.has_panicked();

<*
 The summary of the panic (Rust: `WebRunner::panic_summary`).
 @return? web::NO_PANIC
*>
fn PanicSummary? WebRunner.panic_summary(&self) => self.panic_handler.panic_summary();

<*
 The running app as a `$Type*` (Rust: `WebRunner::app_mut::<ConcreteApp>`).
 @return? NOT_FOUND : "not running, or the app is not a `$Type`"
*>
macro WebRunner.app_mut(&self, $Type)
{
	$Type*? result = NOT_FOUND~;
	if (!self.running) return result;
	// Rust: `app.as_any_mut()?.downcast_mut::<ConcreteApp>()`; without `as_any_mut`, the interface's own type.
	any a = eframe::app_as_any(self.app);
	if (a.ptr && a.type == $Type::typeid) result = ($Type*)a.ptr;
	return result;
}

<* True between `start` and `destroy`. *>
fn bool WebRunner.is_running(&self) => self.running;

<* Shut down eframe and clean up resources: saves (App.save + egui memory), calls App.on_exit, removes the event listeners and frees everything. *>
fn void WebRunner.destroy(&self)
{
	if (!self.running) return;
	self.running = false;
	self.save();
	if (&self.app.on_exit) self.app.on_exit(&self.ctx);
	if (self.has_storage) self.storage.free();
	self.has_storage = false;
	egui_web::set_active_state(null);
	if (active_runner == self) active_runner = null;
	self.painter.destroy();
	self.state.free();
	self.ctx.free();
	self.frame.info_.web_info.free(self.allocator);
}

<* App.save + egui memory into the storage, then write it to localStorage. *>
fn void WebRunner.save(&self)
{
	self.last_save = egui_web::now();
	if (!self.has_storage) return;
	if (&self.app.save) self.app.save(&self.storage);
	if (self.persist_egui)
	{
		@pool()
		{
			self.storage.set_string(STORAGE_EGUI_MEMORY_KEY, self.ctx.memory().save_to_string(tmem));
		};
	}
	if (catch err = self.storage.flush()) io::eprintfn("eframe: could not save to localStorage: %s", err);
}

<* Request a new frame as soon as possible, ignoring `max_fps` (Rust: `NeedRepaint::repaint_asap`). *>
fn void WebRunner.request_repaint(&self) => self.repaint_at = 0;

<* `time` rounded up to a multiple of 1 / max_fps (Rust: `NeedRepaint::round_repaint_time_to_rate`). *>
fn double WebRunner.round_repaint_time_to_rate(&self, double time)
{
	if (!self.max_fps) return time;
	double interval = 1.0 / self.max_fps;
	return math::ceil(time / interval) * interval;
}

<* Seconds until egui wants the next frame (0 = now, inf = only on input). *>
fn double WebRunner.time_until_repaint(&self)
{
	if (self.repaint_at == double::inf) return double::inf;
	return math::max(self.repaint_at - egui_web::now(), 0.0);
}

<*
 One frame: input -> egui -> tessellate -> paint commands -> platform output.
 A ViewportCommand CLOSE from the app stops the runner (`destroy`) after the frame.
*>
fn void WebRunner.run_frame(&self)
{
	if (self.in_frame || !self.running) return;
	self.in_frame = true;
	defer self.in_frame = false;

	if (!self.started_app)
	{
		self.started_app = true;
		if (&self.app.on_start) self.app.on_start(&self.ctx, &self.frame);
	}
	bool close = false;
	double start = egui_web::now();
	RawInput raw = self.state.take_egui_input(start);
	defer raw.free(self.state.allocator);
	@pool()
	{
		FullOutput out = run_app_pass(&self.ctx, self.app, &self.frame, &raw);
		ClippedPrimitiveList prims = self.ctx.tessellate(out.shapes.array_view(), out.pixels_per_point);
		Color32 clear = clear_color_to_color32(app_clear_color(self.app, &self.ctx.style.visuals));
		self.painter.paint_and_update_textures(self.state.size_px, out.pixels_per_point, clear,
		                                       prims.array_view(), &out.textures_delta);
		self.frame.info_.cpu_usage = (float)(egui_web::now() - start);
		self.frame.info_.has_cpu_usage = true;

		self.state.handle_platform_output(&out.platform_output, self.ctx.wants_keyboard_input());
		foreach (&cmd : out.viewport_output.commands)
		{
			switch (cmd.kind)
			{
				case TITLE: egui_web::set_title(cmd.title);
				case CLOSE: close = true;   // e.g. the close button of custom_window_frame(.., web_close_button: true)
				default: break;             // the page can not be moved, resized, minimized, ...
			}
		}
		double delay = out.viewport_output.repaint_delay;
		self.repaint_at = delay == double::inf ? double::inf : self.round_repaint_time_to_rate(egui_web::now() + delay);
	};
	// A page can not close itself: ViewportCommand CLOSE stops the app instead (App.on_exit runs).
	if (close)
	{
		self.destroy();
		return;
	}
	if (self.has_storage && egui_web::now() - self.last_save >= self.save_interval) self.save();
}

<* Seconds until the next automatic save (inf without storage). *>
fn double WebRunner.time_until_save(&self)
{
	if (!self.has_storage) return double::inf;
	return math::max(self.last_save + self.save_interval - egui_web::now(), 0.0);
}

<*
 Called by egui.js from requestAnimationFrame. Runs a frame if `has_input` or egui wants one now.
 Returns the seconds until the next wanted frame, or -1 for "only on input".
*>
fn double egui_frame(int has_input) @wasm("egui_frame")
{
	WebRunner* r = active_runner;
	if (!r || !r.running) return -1;
	if (has_input != 0 || r.time_until_repaint() <= 0.0) r.run_frame();
	double wait = math::min(r.time_until_repaint(), r.time_until_save());
	return wait == double::inf ? -1.0 : wait;
}

<* Called by egui.js when the page is hidden or closed (pagehide): save now. *>
fn void egui_save() @wasm("egui_save")
{
	WebRunner* r = active_runner;
	if (r && r.running) r.save();
}
