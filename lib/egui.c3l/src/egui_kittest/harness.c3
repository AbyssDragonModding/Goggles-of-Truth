<*
 egui_kittest: an ui testing library for egui, based on kittest (an AccessKit based testing library).
 Port of Rust's `egui_kittest` crate (crates/egui_kittest/src/lib.rs, builder.rs, app_kind.rs, config.rs).

 The harness turns on `Context.enable_accesskit` and applies the `PlatformOutput.accesskit_update` of every step to
 an `accesskit_consumer::Tree` (Rust: `kittest::State`). Queries (`get_by_label`, `query_by_role`, ...) and
 simulated input (`Node.click`, `Node.click_accesskit`, `Harness.key_press`, ...) work on that AccessKit tree.

 ```
 bool checked = false;
 Harness harness = harness::new_ui_state(fn (Ui* ui, void* checked) {
     ui.checkbox((bool*)checked, "Check me!");
 }, &checked);
 defer harness.free();

 harness.get_by_label("Check me!").click();
 harness.run();
 assert(checked);
 ```

 Rendering for snapshot tests is done on the CPU by `SoftwareRenderer` (renderer.c3, snapshot.c3).

 The module is left out of wasm32 builds (it reads and writes files).
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, emath, ecolor, epaint, std::collections::list, std::collections::map, std::io;

<* `Harness.try_run`: the ui did not settle within `max_steps` (see `ExceededMaxStepsError` for the details). *>
excuse MAX_STEPS_EXCEEDED;
<* A query found no node (Rust: `None`). *>
excuse NO_NODE;
<* The node has no label / value / parent (Rust: `None`). *>
excuse NO_LABEL, NO_VALUE, NO_PARENT;

// ---------------------------------------------------------------------------------------------------------------------
// RgbaImage / TestRenderer

<*
 An RGBA8 image (row-major, top to bottom), `pixels.len == width * height * 4`, allocated with `allocator`
 (a zero `allocator`, as in a struct literal, means `mem`). Rust: `image::RgbaImage`.
*>
struct RgbaImage
{
	uint width; // in pixels
	uint height; // in pixels
	char[] pixels; // RGBA8, 4 bytes per pixel
	Allocator allocator; // of `pixels` (zero: `mem`)
}

<* Free the pixels, with the allocator they were made with. *>
fn void RgbaImage.free(&self)
{
	if (self.pixels.ptr) alloc::free(self.allocator ?: mem, self.pixels.ptr);
	self.pixels = {};
}

<* A deep copy (allocated with `allocator`). *>
fn RgbaImage RgbaImage.copy(&self, Allocator allocator = mem)
{
	RgbaImage r = *self;
	r.allocator = allocator;
	if (!self.pixels.len) return r;
	r.pixels = alloc::alloc_array(allocator, char, self.pixels.len);
	r.pixels[..] = self.pixels[..];
	return r;
}

<* Renders the harness output to an image. Rust: `egui_kittest::TestRenderer`. *>
interface TestRenderer
{
	<* We use this to pass the glow / wgpu render state to `eframe::Frame`; here: apply the texture changes. Rust: `TestRenderer::handle_delta`. *>
	fn void handle_delta(TexturesDelta* delta);
	<*
	 Render the `Harness` and return the resulting image (free it with `RgbaImage.free`). Rust: `TestRenderer::render`.
	*>
	fn RgbaImage? render(Context* ctx, FullOutput* output);
	<* Free everything the renderer owns. *>
	fn void destroy();
	<*
	 Pass the renderer's state to eframe: `cc` is an `eframe::CreationContext*`, `frame` an `eframe::Frame*` (`void*`
	 so the harness does not depend on eframe). Rust: `TestRenderer::setup_eframe` (feature `eframe`).
	*>
	fn void setup_eframe(void* cc, void* frame) @optional;
}

// ---------------------------------------------------------------------------------------------------------------------
// Errors

<* The details of `MAX_STEPS_EXCEEDED`. Rust: `egui_kittest::ExceededMaxStepsError`. *>
struct ExceededMaxStepsError (Printable)
{
	<* The maximum number of steps that were run. *>
	ulong max_steps;
	<* How many steps it took to settle, if it did within the diagnostic steps (0: did not settle; Rust: `None`). *>
	ulong steps_to_settle;
	<* How many extra steps we ran to find `steps_to_settle`. *>
	ulong diagnostic_max_steps;
	<* The number of repaint causes of the step at `max_steps` (the causes themselves are in `Context.repaint_causes`). *>
	usz repaint_cause_count;
	<* The last frame needed more than one pass (the ui kept calling `Context.request_discard`). *>
	bool multipass;
	<* Number of spinners and loading indicators that were still shown. *>
	usz loading;
}

<* The message of the error. Rust: `Display for ExceededMaxStepsError`. *>
fn sz? ExceededMaxStepsError.to_format(&self, Formatter* f) @dynamic
{
	sz n = f.printf("Harness::run exceeded max_steps (%d). ", self.max_steps)!;
	if (self.steps_to_settle)
	{
		n += f.printf("It would have settled after %d steps. ", self.steps_to_settle)!;
	}
	else
	{
		n += f.printf("It did not settle within %d further steps either. ", self.diagnostic_max_steps)!;
	}
	if (self.multipass) n += f.print("The ui kept calling Context::request_discard, and the harness waits for a single-pass frame. ")!;
	if (self.loading) n += f.printf("The ui was still loading (%d spinners). ", self.loading)!;
	n += f.printf("If you expect your ui to keep repainting (e.g. when showing a spinner) call Harness::step or Harness::run_steps instead.\nRepaint causes: %d", self.repaint_cause_count)!;
	return n;
}

// ---------------------------------------------------------------------------------------------------------------------
// AppKind

<* A ui closure with a state: `fn (Ui* ui, void* state)`. Rust: `FnMut(&mut egui::Ui, &mut State)`. *>
alias UiStateFn = fn void(Ui* ui, void* state);

<* What the harness runs. Rust: `egui_kittest::AppKind`. *>
enum AppKindTag : char
{
	UI,        // `build_ui`: a ui closure (`user` is its capture)
	UI_STATE,  // `build_ui_state`: a ui closure and a state
	EFRAME,    // `build_eframe` (feature EGUI_KITTEST_EFRAME): an `eframe::App` (`user` is the app's pointer)
}

<*
 The app of a harness. Rust: `AppKind`.

 For EFRAME, `app` runs the `eframe::App` on the root Ui (`eframe` is the `AppKindEframe` that eframe.c3 allocated,
 passed as `user`), and `free_eframe` releases it. They are function pointers so that the harness does not depend on
 the eframe module.
*>
struct AppKind
{
	AppKindTag tag; // which kind
	UiFn app; // the ui closure (EFRAME: runs the app; its `user` is `eframe`)
	void* user; // its captures (UI), the state (UI_STATE) or the app (EFRAME)
	void* eframe; // EFRAME: the `AppKindEframe` (Rust: `Box<AppKindEframe>`)
	FreeFn free_eframe; // EFRAME: releases `eframe`
}

<* Releases a pointer. *>
alias FreeFn = fn void(void* ptr);

// ---------------------------------------------------------------------------------------------------------------------
// HarnessBuilder

<*
 Builder for `Harness`. Rust: `egui_kittest::HarnessBuilder`.

 ```
 Harness h = harness::builder().with_size({ 300, 200 }).with_pixels_per_point(2).build_ui(&my_ui);
 ```
*>
struct HarnessBuilder
{
	Rect screen_rect; // the screen (window) rect, in points
	float pixels_per_point; // native pixels per point
	Theme theme; // dark or light
	OperatingSystem os; // the os egui thinks it runs on (Rust's default: `Nix`)
	ulong max_steps; // see `with_max_steps`
	float step_dt; // see `with_step_dt`
	TestRenderer renderer_; // null: a `SoftwareRenderer`
	Allocator allocator; // see `with_allocator` (zero: `mem`)
	bool wait_for_pending_images; // see `with_wait_for_pending_images`
	bool wait_for_loading; // see `with_wait_for_loading`
	bool fit_contents; // see `with_fit_contents`
	bool check_accessibility; // see `with_accessibility_check`
	ContextSetupFn context_setup; // see `with_context_setup`
	void* context_setup_user;
	bool render_every_step; // see `with_render_every_step`
	bool render_cursor; // see `with_render_cursor`
	SnapshotOptions default_snapshot_options; // see `with_options`
	MissingGlyphPolicy missing_glyph_policy; // see `allow_missing_glyphs`
	bool check_painted_vertical_alignment; // see `with_painted_vertical_alignment_check`
	RendererOptions render_options @feat(EGUI_WGPU); // see `with_render_options`
}

<* Called with the context before the first frame. Rust: `FnOnce(&egui::Context)`. *>
alias ContextSetupFn = fn void(Context* ctx, void* user);

<*
 Set the size of the window.
 Note: If you only want to set the size once at the beginning, prefer this over `Harness.set_size`.
 Rust: `HarnessBuilder::with_size`.
*>
fn HarnessBuilder HarnessBuilder.with_size(self, Vec2 size)
{
	self.screen_rect = rect::from_min_size(self.screen_rect.min, size);
	return self;
}

<*
 Fit the size of the window to the contents (after the first frames have run).
 Only works for harnesses made with `build_ui` / `build_ui_state`. Rust: `HarnessBuilder::with_fit_contents`.
*>
fn HarnessBuilder HarnessBuilder.with_fit_contents(self) { self.fit_contents = true; return self; }

<* Set the `pixels_per_point` of the window. Rust: `HarnessBuilder::with_pixels_per_point`. *>
fn HarnessBuilder HarnessBuilder.with_pixels_per_point(self, float pixels_per_point) { self.pixels_per_point = pixels_per_point; return self; }

<* Set the desired theme (dark or light). Rust: `HarnessBuilder::with_theme`. *>
fn HarnessBuilder HarnessBuilder.with_theme(self, Theme theme) { self.theme = theme; return self; }

<* Set the default options used for snapshot tests on this harness. Rust: `HarnessBuilder::with_options`. *>
fn HarnessBuilder HarnessBuilder.with_options(self, SnapshotOptions options) { self.default_snapshot_options = options; return self; }

<*
 Override the `OperatingSystem` reported to egui. This affects e.g. the behavior of some keyboard shortcuts.
 The default is `OperatingSystem.NIX`. Rust: `HarnessBuilder::with_os`.
*>
fn HarnessBuilder HarnessBuilder.with_os(self, OperatingSystem os) { self.os = os; return self; }

<*
 Set the maximum number of steps to run when calling `Harness.run`. Default is 4.
 Rust: `HarnessBuilder::with_max_steps`.
*>
fn HarnessBuilder HarnessBuilder.with_max_steps(self, ulong max_steps) { self.max_steps = max_steps; return self; }

<*
 Check that every visible input widget has an accessible name each time the ui settles (default: on).
 Rust: `HarnessBuilder::with_accessibility_check`.
*>
fn HarnessBuilder HarnessBuilder.with_accessibility_check(self, bool check_accessibility) { self.check_accessibility = check_accessibility; return self; }

<*
 Set the time between steps (in seconds), the `predicted_dt` of the input. Default is 1/4 second.
 Rust: `HarnessBuilder::with_step_dt`.
*>
fn HarnessBuilder HarnessBuilder.with_step_dt(self, float step_dt) { self.step_dt = step_dt; return self; }

<*
 Should the harness keep stepping while images are loading? This port's `Context.has_pending_images` is always
 false, so it has no effect. Rust: `HarnessBuilder::with_wait_for_pending_images`.
*>
fn HarnessBuilder HarnessBuilder.with_wait_for_pending_images(self, bool wait) { self.wait_for_pending_images = wait; return self; }

<*
 Should `Harness.run` keep stepping while a spinner (a busy loading indicator) is shown? Default: true.
 Rust: `HarnessBuilder::with_wait_for_loading`.
*>
fn HarnessBuilder HarnessBuilder.with_wait_for_loading(self, bool wait) { self.wait_for_loading = wait; return self; }

<*
 Draw a box ("tofu") for characters no font can draw, instead of panicking.

 By default the harness panics as soon as it lays out a character that no installed
 font, `FontProvider` or `GlyphRasterizer` can draw, because that is
 usually a bug, and tofu in a snapshot is easy to miss.
 Opt out here if your test renders such characters on purpose.

 See `Context.set_missing_glyph_policy`. Rust: `HarnessBuilder::allow_missing_glyphs`.
*>
fn HarnessBuilder HarnessBuilder.allow_missing_glyphs(self) { self.missing_glyph_policy = TOFU; return self; }

<*
 Check painted vertical alignment before taking a snapshot.

 Failing snapshots include a PNG crop of each flagged row.
 See `Harness.assert_painted_vertical_alignment`.
 Default is `true`, unless overridden in `kittest.toml`. Rust: `HarnessBuilder::with_painted_vertical_alignment_check`.
*>
fn HarnessBuilder HarnessBuilder.with_painted_vertical_alignment_check(self, bool check) { self.check_painted_vertical_alignment = check; return self; }

<* Render every step (default: only when asked). Rust: `HarnessBuilder::with_render_every_step`. *>
fn HarnessBuilder HarnessBuilder.with_render_every_step(self, bool render_every_step) { self.render_every_step = render_every_step; return self; }

<* Paint a synthetic mouse cursor on rendered frames (default: on). Rust: `HarnessBuilder::with_render_cursor`. *>
fn HarnessBuilder HarnessBuilder.with_render_cursor(self, bool render_cursor) { self.render_cursor = render_cursor; return self; }

<*
 Set the `TestRenderer` to use for rendering (the harness takes ownership: it calls `destroy` when freed).
 By default a `SoftwareRenderer` is used. Rust: `HarnessBuilder::renderer`.
*>
fn HarnessBuilder HarnessBuilder.renderer(self, TestRenderer renderer) { self.renderer_ = renderer; return self; }

<*
 The allocator of the harness: the harness itself, its context's per-frame arena, queued events, renders and
 snapshot results come from it (default `mem`). Port-specific.
*>
fn HarnessBuilder HarnessBuilder.with_allocator(self, Allocator allocator) { self.allocator = allocator; return self; }

<* Run `setup` on the context before the first frame (e.g. to install fonts). Rust: `HarnessBuilder::with_context_setup`. *>
fn HarnessBuilder HarnessBuilder.with_context_setup(self, ContextSetupFn setup, void* user = null)
{
	self.context_setup = setup;
	self.context_setup_user = user;
	return self;
}

<*
 Create a new Harness with the given ui closure and a state. The closure is called once at once to create the
 initial ui; the harness then runs until the ui is settled. Free the harness with `free`.
 Rust: `HarnessBuilder::build_ui_state`.
*>
fn Harness* HarnessBuilder.build_ui_state(self, UiStateFn app, void* state)
	=> harness::from_builder(self, { .tag = UI_STATE, .app = app, .user = state });

<*
 Create a new Harness with the given ui closure (`user` is passed to it). Free it with `free`.
 Rust: `HarnessBuilder::build_ui`.
*>
fn Harness* HarnessBuilder.build_ui(self, UiFn app, void* user = null)
	=> harness::from_builder(self, { .tag = UI, .app = app, .user = user });

<* Constructors of `HarnessBuilder`. *>
module egui_kittest::harness_builder @feat(EGUI_KITTEST & !WASM);
import egui_kittest, egui_kittest::config, egui, emath, epaint;

<*
 The default builder: 800x600 points at 1 pixel per point, dark theme, panicking on missing glyphs; waiting for
 loading and the painted vertical alignment check as `kittest.toml` says (default: on). Rust: `HarnessBuilder::default`.
*>
fn HarnessBuilder default_()
{
	Config* c = config::global();
	HarnessBuilder b = {
		.screen_rect = rect::from_min_size({ 0, 0 }, { 800, 600 }),
		.pixels_per_point = 1.0f,
		.theme = DARK,
		.os = NIX,
		.max_steps = 4,
		.step_dt = 0.25f,
		.wait_for_pending_images = true,
		.wait_for_loading = c.wait_for_loading(),
		.check_accessibility = true,
		.render_cursor = true,
		.default_snapshot_options = snapshot_options::new(),
		.missing_glyph_policy = PANIC,
		.check_painted_vertical_alignment = c.check_painted_vertical_alignment(),
	};
	$if $feat(EGUI_WGPU):
		b.render_options = egui_kittest::predictable_render_options();
	$endif
	return b;
}

// ---------------------------------------------------------------------------------------------------------------------
// Harness

module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, emath, ecolor, epaint, egui_kittest::config, accesskit_consumer, std::collections::list, std::collections::map, std::io, std::thread, std::core::mem::allocators;

<*
 The test Harness. This contains everything needed to run the test.
 Create a new Harness using `harness::new_ui` or `harness::builder()`, free it with `free`.

 The Harness has an optional state that is passed to the ui closure (`harness::new_ui_state`).

 Some egui style options are changed from the defaults:
 - The cursor blinking is disabled
 - The scroll animation is disabled
 Rust: `egui_kittest::Harness`.
*>
struct Harness
{
	Context ctx; // the egui context (Rust: `pub ctx`)
	RawInput input_; // the input of the next frame; see `input` / `input_mut`
	FullOutput output_; // the output of the last frame (in `frame_arena`); see `output()`
	Allocator allocator; // the harness and everything it owns (see `HarnessBuilder.with_allocator`)
	DynamicArenaAllocator frame_arena; // the frame allocator of each step: reset when the next step starts
	accesskit_consumer::Tree kittest; // the AccessKit tree of the last frame (Rust: `kittest: kittest::State`)
	bool has_kittest; // is `kittest` set (after the first step)
	AppKind app; // what to run
	bool has_ui_output; // the app is a ui closure (`ui_id` / `fit_contents` work)
	Rect ui_response_rect; // the rect of the scope around the ui closure
	Id ui_id_; // the `Ui.scope_id` of the Ui passed to the ui closure
	EventQueue queued_events; // events for the next steps (their texts are allocated with `allocator`)
	Rect screen_rect; // the screen rect of the next frames
	float native_pixels_per_point; // the pixels per point given by the builder
	double time; // the time of the last frame
	ulong max_steps; // see `HarnessBuilder.with_max_steps`
	float step_dt; // see `HarnessBuilder.with_step_dt`
	bool wait_for_pending_images; // see `HarnessBuilder.with_wait_for_pending_images`
	bool wait_for_loading; // see `HarnessBuilder.with_wait_for_loading`
	bool check_accessibility_; // see `HarnessBuilder.with_accessibility_check`
	bool sizing_pass; // the next pass is a sizing pass (`fit_contents`)
	ExceededMaxStepsError last_error; // the details of the last `MAX_STEPS_EXCEEDED`

	TestRenderer renderer; // renders snapshots (never null)
	bool render_every_step; // see `set_render_every_step`
	bool render_cursor; // see `set_render_cursor`
	bool has_last_render; // is `last_render` set
	ulong last_render_pass; // the pass of `last_render`
	RgbaImage last_render; // the image of a pass we already rendered (a pass is rendered at most once)
	SnapshotOptions default_snapshot_options; // see `HarnessBuilder.with_options`
	SnapshotResults snapshot_results; // see `take_snapshot_results`
	bool check_painted_vertical_alignment_; // see `HarnessBuilder.with_painted_vertical_alignment_check`
}

<* Release everything the harness owns, including the harness itself. Rust: `Drop for Harness`. *>
fn void Harness.free(&self)
{
	// Let plugins (e.g. a recording with `auto_save`) finish (Rust: `ContextOnExit`).
	self.ctx.on_exit();
	if (self.app.tag == EFRAME && self.app.free_eframe) self.app.free_eframe(self.app.eframe);
	if (self.has_last_render) self.last_render.free();
	self.snapshot_results.free();
	self.renderer.destroy();
	Allocator allocator = self.allocator;
	foreach (&e : self.queued_events) e.free(allocator);
	self.queued_events.free();
	self.input_.free(allocator);
	if (self.has_kittest) self.kittest.free();
	self.ctx.free();
	self.output_ = {};
	self.frame_arena.free();
	alloc::free(allocator, self);
}

<* Set the size of the window. Prefer `HarnessBuilder.with_size` to set it once at the beginning. Rust: `Harness::set_size`. *>
fn Harness* Harness.set_size(&self, Vec2 size)
{
	self.screen_rect = rect::from_min_size({ 0, 0 }, size);
	return self;
}

<*
 Set the `pixels_per_point` of the window. Prefer `HarnessBuilder.with_pixels_per_point` to set it once at the
 beginning. Rust: `Harness::set_pixels_per_point`.
*>
fn Harness* Harness.set_pixels_per_point(&self, float pixels_per_point)
{
	self.ctx.set_pixels_per_point(pixels_per_point);
	return self;
}

<*
 Run a frame for each queued event (or a single frame if there are no events).
 This will call the app closure with each queued event and update the Harness. Rust: `Harness::step`.
*>
fn void Harness.step(&self)
{
	if (!self.queued_events.len())
	{
		self.step_impl();
		return;
	}
	List{Event} events = self.queued_events;
	self.queued_events = {};
	self.queued_events.init(self.allocator);
	defer events.free();
	foreach (event : events)
	{
		// The C3 egui reads the held modifiers from `RawInput.modifiers` each frame (Rust keeps the last
		// `ModifiersChanged`), so keep them there like an integration does.
		if (event.kind == MODIFIERS_CHANGED) self.input_.modifiers = event.modifiers;
		self.input_.events.push(event);
		self.step_impl();
	}
}

<* The ui closure of the root Ui (the harness is `user`). Rust: `AppKind::run` / `AppKind::run_ui`. *>
fn void run_harness_ui(Ui* ui, void* user) @private
{
	Harness* h = user;
	if (h.app.tag == EFRAME)
	{
		// The eframe kind has no ui output (Rust: `None`).
		h.app.app(ui, h.app.eframe);
		h.has_ui_output = false;
		return;
	}
	UiBuilder builder = ui_builder::new();
	if (h.sizing_pass) builder = builder.sizing_pass();
	InnerResponse inner = ui.scope_builder(builder, fn (Ui* ui, void* user) {
		Harness* h = user;
		frame::central_panel(&ui.style)
			// Only set outer margin, so we show no frame for tests with only free-floating windows/popups:
			.outer_margin(margin::same(8))
			.inner_margin(margin::same(0))
			.show(ui, fn (Ui* ui, void* user) {
				Harness* h = user;
				h.app.app(ui, h.app.user);
				h.ui_id_ = ui.scope_id();
			}, h);
	}, h);
	h.ui_response_rect = inner.response.rect;
	h.has_ui_output = true;
}

<* Run a single step. This will not process any events (they are already in `input_`). *>
fn void Harness.step_impl(&self)
{
	self.time += (double)self.step_dt;
	self.input_.time = self.time;
	self.input_.predicted_dt = self.step_dt;
	self.input_.screen_rect = self.screen_rect;
	self.input_.pixels_per_point = self.native_pixels_per_point;
	// The previous output (and everything else of the previous frame) lived in the arena: start over.
	self.output_ = {};
	self.frame_arena.reset();
	self.output_ = self.ctx.run_ui(&self.input_, &run_harness_ui, self, &self.frame_arena);
	self.input_.clear_events(self.allocator);
	self.update_kittest();
	self.renderer.handle_delta(&self.output_.textures_delta);
	if (self.render_every_step)
	{
		RgbaImage? image = self.render();
		if (catch err = image) abort("Failed to render during `render_every_step`: %s", err);
		image.free();
	}
	self.handle_viewport_commands();
}

<*
 Resize the harness to the last INNER_SIZE command the app sent in the last frame (Rust: `Harness::handle_inner_size`)
 and fulfill its SCREENSHOT commands. Rust: `Harness::handle_viewport_commands`.
*>
fn void Harness.handle_viewport_commands(&self)
{
	foreach_r (cmd : self.output_.viewport_output.commands)
	{
		if (cmd.kind != INNER_SIZE) continue;
		self.set_size(cmd.size);
		self.ctx.request_repaint();
		break;
	}
	self.handle_screenshots();
}

<*
 Fulfill the SCREENSHOT commands the app sent in the last frame: render the frame once and hand it to every callback
 (the image is only valid during the callback). Rust: `Harness::handle_screenshots`.
*>
fn void Harness.handle_screenshots(&self)
{
	bool requested = false;
	foreach (cmd : self.output_.viewport_output.commands) if (cmd.kind == SCREENSHOT) requested = true;
	if (!requested) return;
	RgbaImage? rendered = self.render();
	if (catch err = rendered)
	{
		io::eprintfn("Failed to render screenshot requested via ViewportCommand: %s", err);
		return;
	}
	defer rendered.free();
	// Rust: `rgba_image_to_color_image`.
	ColorImage? image = color_image::from_rgba_unmultiplied(self.allocator, { rendered.width, rendered.height }, rendered.pixels);
	if (catch image) return;
	defer image.free(self.allocator);
	foreach (&cmd : self.output_.viewport_output.commands)
	{
		if (cmd.kind == SCREENSHOT) cmd.screenshot.complete(&image);
	}
}

<* The rect that includes the ui and all popups and tooltips. Rust: `Harness::compute_total_rect_with_popups`. *>
fn Rect? Harness.compute_total_rect_with_popups(&self)
{
	if (!self.has_ui_output) return NO_NODE~;
	Rect used = self.ui_response_rect;
	foreach (layer_id : self.ctx.memory().areas.visible_layer_ids(tmem))
	{
		if (layer_id.order == BACKGROUND) continue;
		if (try r = self.ctx.memory().area_rect(layer_id.id)) used = used.union_(r);
	}
	return used;
}

<*
 Resize the test harness to fit the contents. This only works when creating the Harness via `harness::new_ui` /
 `harness::new_ui_state` or `HarnessBuilder.build_ui` / `build_ui_state`. Rust: `Harness::fit_contents`.
*>
fn void Harness.fit_contents(&self)
{
	self.sizing_pass = true;
	self.step_impl();
	self.sizing_pass = false;
	if (try rect = self.compute_total_rect_with_popups()) self.set_size(rect.size());
	(void)self.run_ok();
}

<*
 Run until
 - all animations are done
 - no more repaints are requested
 - the last frame needed only a single pass (see `Context.request_discard`)

 Returns the number of frames that were run.
 Panics if the number of steps exceeds the maximum number of steps set in `HarnessBuilder.with_max_steps`.
 See also `try_run`, `run_ok`, `step` and `run_steps`. Rust: `Harness::run`.
*>
fn ulong Harness.run(&self)
{
	ulong? steps = self.try_run();
	if (catch steps) abort("%s", self.last_error);
	return steps;
}

<*
 Apply the AccessKit update of the last frame to the tree (Rust: the `self.kittest.update(..)` of `step_impl`, i.e.
 `kittest::State::update`).
*>
fn void Harness.update_kittest(&self) @private
{
	if (!self.output_.platform_output.has_accesskit_update) abort("AccessKit was disabled");
	AccessKitTreeUpdate* update = &self.output_.platform_output.accesskit_update;
	if (!self.has_kittest)
	{
		self.kittest = accesskit_consumer::tree::new(update, true, self.allocator);
		self.has_kittest = true;
		return;
	}
	self.kittest.update_and_process_changes(update, null);
}

<* The number of spinners and loading indicators. Rust: `Harness::loading` (which collects their labels). *>
fn usz Harness.loading(&self) => self.query_all(by::new().predicate(fn bool(Node* node, void* u) => node.is_busy())).len;

<* `diagnostic`: run extra steps to find `ExceededMaxStepsError.steps_to_settle`. Rust: `Harness::try_run_impl`. *>
fn ulong? Harness.try_run_impl(&self, bool diagnostic)
{
	ulong diagnostic_max_steps = diagnostic ? config::global().diagnostic_max_steps() : 0;
	ulong last_diagnostic_step = self.max_steps + diagnostic_max_steps;
	bool blown = false;
	ExceededMaxStepsError at_max = {};
	ulong steps = 0;
	while (true)
	{
		steps++;
		self.step();
		bool wait_for_images = self.wait_for_pending_images && self.ctx.has_pending_images();
		usz loading = self.wait_for_loading ? self.loading() : 0;
		// We only care about immediate repaints
		bool wants_repaint = self.output_.viewport_output.repaint_delay == 0.0;
		bool multipass = 1 < self.output_.platform_output.num_completed_passes;
		if (!wants_repaint && !multipass && !wait_for_images && !loading)
		{
			if (blown)
			{
				at_max.steps_to_settle = steps;
				self.last_error = at_max;
				return MAX_STEPS_EXCEEDED~;
			}
			break;
		}
		if (wait_for_images || (loading && steps <= self.max_steps))
		{
			// Give background work (e.g. what a spinner waits for) time to finish, but don't sleep through the
			// diagnostic steps. Rust: the `std::thread::sleep` in `try_run_impl`.
			(void)thread::sleep_ms((long)(self.step_dt * 1000.0f));
		}
		if (steps > self.max_steps && !blown)
		{
			blown = true;
			at_max = { .max_steps = self.max_steps, .diagnostic_max_steps = diagnostic_max_steps,
			           .repaint_cause_count = self.ctx.repaint_causes(tmem).len, .multipass = multipass, .loading = loading };
		}
		if (steps > last_diagnostic_step)
		{
			if (!blown) at_max = { .max_steps = self.max_steps, .diagnostic_max_steps = diagnostic_max_steps, .multipass = multipass, .loading = loading };
			at_max.steps_to_settle = 0;
			self.last_error = at_max;
			return MAX_STEPS_EXCEEDED~;
		}
	}
	// Only now: the first frame of a `Grid` is a sizing pass, and its tree is not complete.
	if (self.check_accessibility_) self.check_accessibility();
	return steps;
}

<*
 Like `run`, but returns MAX_STEPS_EXCEEDED if the maximum number of steps is exceeded (the details are in
 `last_error`). Rust: `Harness::try_run`.
 @return? MAX_STEPS_EXCEEDED
*>
fn ulong? Harness.try_run(&self) => self.try_run_impl(true);

<*
 Like `run`, but never steps past `max_steps`: returns MAX_STEPS_EXCEEDED (Rust: `None`) if the ui did not
 settle. Rust: `Harness::run_ok`.
 @return? MAX_STEPS_EXCEEDED
*>
fn ulong? Harness.run_ok(&self) => self.try_run_impl(false);

<*
 Run multiple frames. Rust sleeps `step_dt` between frames (to wait for background work); this port has no
 background work, so it is `try_run`. Rust: `Harness::try_run_realtime`.
 @return? MAX_STEPS_EXCEEDED
*>
fn ulong? Harness.try_run_realtime(&self) => self.try_run_impl(true);

<* Run a number of steps. Equivalent to calling `step` x times. Rust: `Harness::run_steps`. *>
fn void Harness.run_steps(&self, usz steps)
{
	for (usz i = 0; i < steps; i++) self.step();
}

<* The `RawInput` for the next frame. Rust: `Harness::input`. *>
fn RawInput* Harness.input(&self) => &self.input_;
<* The `RawInput` for the next frame, to change it (texts of events pushed here use `Harness.allocator`). Rust: `Harness::input_mut`. *>
fn RawInput* Harness.input_mut(&self) => &self.input_;
<* The `FullOutput` of the last frame, valid until the next step. Rust: `Harness::output`. *>
fn FullOutput* Harness.output(&self) => &self.output_;
<* Same as `output()`. *>
fn FullOutput* Harness.get_output(&self) => &self.output_;

<*
 The `Ui.scope_id` of the Ui passed to the ui closure.
 Use this to compute the `Id` of things shown directly in that ui, e.g. `harness.ui_id().with("my_panel")`.
 Rust: `Harness::ui_id`.
*>
fn Id Harness.ui_id(&self) => self.ui_id_;

<* The state given to `new_ui_state` / `build_ui_state` (or the ui closure's `user`). Rust: `Harness::state`. *>
fn void* Harness.state(&self) => self.app.user;
<* The state, to change it. Rust: `Harness::state_mut`. *>
fn void* Harness.state_mut(&self) => self.app.user;

<*
 Free the harness and return its state (Rust: `Harness::into_state`, which consumes the harness). The state is the
 pointer given to `new_ui_state` / `build_ui_state`; it is owned by the caller and outlives the harness.
*>
fn void* Harness.into_state(&self)
{
	void* state = self.app.user;
	self.free();
	return state;
}

<* The AccessKit tree of the last frame (Rust: `Harness::kittest_state`, the `kittest::State`). *>
fn accesskit_consumer::Tree* Harness.kittest_state(&self) => &self.kittest;

<* Queue an event to be processed in the next frame (texts are copied). Rust: `Harness::event`. *>
fn void Harness.event(&self, Event event)
{
	self.queued_events.push(copy_event(self.allocator, event));
}

<* A copy of the event that owns its texts (allocated with `allocator`, freed by `RawInput.clear_events(allocator)`). *>
fn Event copy_event(Allocator allocator, Event e) @private
{
	switch (e.kind)
	{
		case TEXT:
		case PASTE:
			e.text = e.text.copy(allocator);
		case MIDDLE_CLICK_PASTE:
			e.middle_click_paste.text = e.middle_click_paste.text.copy(allocator);
		case IME:
			if (e.ime.text.ptr) e.ime.text = e.ime.text.copy(allocator);
		case ACCESSKIT_ACTION_REQUEST:
			e.accesskit = e.accesskit.copy(allocator);
		case PASTE_IMAGE:
			abort("egui_kittest: PASTE_IMAGE events are not supported by Harness.event");
		default:
			break;
	}
	return e;
}

<*
 Queue an event with modifiers: the modifiers are pressed, then the event, then the modifiers released.
 Rust: `Harness::event_modifiers`.
*>
fn void Harness.event_modifiers(&self, Event event, Modifiers modifiers)
{
	self.event(event::modifiers_changed(modifiers));
	self.event(event);
	self.event(event::modifiers_changed(egui::MODIFIERS_NONE));
}

<* Press a key (no release). Rust: `Harness::key_down`. *>
fn void Harness.key_down(&self, Key key) => self.event(event::key(key, true, false, egui::MODIFIERS_NONE));
<* Press a key with modifiers. Rust: `Harness::key_down_modifiers`. *>
fn void Harness.key_down_modifiers(&self, Modifiers modifiers, Key key) => self.event_modifiers(event::key(key, true, false, modifiers), modifiers);
<* Release a key. Rust: `Harness::key_up`. *>
fn void Harness.key_up(&self, Key key) => self.event(event::key(key, false, false, egui::MODIFIERS_NONE));
<* Release a key with modifiers. Rust: `Harness::key_up_modifiers`. *>
fn void Harness.key_up_modifiers(&self, Modifiers modifiers, Key key) => self.event_modifiers(event::key(key, false, false, modifiers), modifiers);

<*
 Press the given keys in combination: for A + B this presses A, presses B, releases B, releases A.
 Rust: `Harness::key_combination`.
*>
fn void Harness.key_combination(&self, Key[] keys)
{
	foreach (key : keys) self.key_down(key);
	foreach_r (key : keys) self.key_up(key);
}

<*
 Press the given keys in combination, with modifiers: the modifiers, then every key pressed, then every key
 released, then the modifiers released. Rust: `Harness::key_combination_modifiers`.
*>
fn void Harness.key_combination_modifiers(&self, Modifiers modifiers, Key[] keys)
{
	self.event(event::modifiers_changed(modifiers));
	foreach (key : keys) self.event(event::key(key, true, false, modifiers));
	foreach (key : keys) self.event(event::key(key, false, false, modifiers));
	self.event(event::modifiers_changed(egui::MODIFIERS_NONE));
}

<* Press a key: a key down event and a key up event. Rust: `Harness::key_press`. *>
fn void Harness.key_press(&self, Key key) => self.key_combination({ key });

<* Press a key with modifiers. Rust: `Harness::key_press_modifiers`. *>
fn void Harness.key_press_modifiers(&self, Modifiers modifiers, Key key) => self.key_combination_modifiers(modifiers, { key });

<* Move the mouse cursor to this position. Rust: `Harness::hover_at`. *>
fn void Harness.hover_at(&self, Pos2 pos) => self.event(event::pointer_moved(pos));

<* Start dragging from a position. Rust: `Harness::drag_at`. *>
fn void Harness.drag_at(&self, Pos2 pos) => self.event(event::pointer_button(pos, PRIMARY, true, egui::MODIFIERS_NONE));

<* Stop dragging and remove the cursor. Rust: `Harness::drop_at`. *>
fn void Harness.drop_at(&self, Pos2 pos)
{
	self.event(event::pointer_button(pos, PRIMARY, false, egui::MODIFIERS_NONE));
	self.remove_cursor();
}

<*
 Remove the cursor from the screen: fires a POINTER_GONE event.
 If you click a button and then take a snapshot, the button will be shown as hovered; call this after clicking if
 you don't want that. Rust: `Harness::remove_cursor`.
*>
fn void Harness.remove_cursor(&self) => self.event(event::pointer_gone());

<*
 Mask something. Useful for snapshot tests. Call this after `run` and before `snapshot`: it adds a magenta
 rectangle to the output shapes of the current frame (overwritten by the next step). Rust: `Harness::mask`.
*>
fn void Harness.mask(&self, Rect rect)
{
	// This changes what a render of this pass looks like.
	self.forget_render();
	List{ClippedShape} shapes;
	shapes.init(&self.frame_arena, self.output_.shapes.len() + 1);
	foreach (s : self.output_.shapes) shapes.push(s);
	shapes.push(clipped_shape::new(rect::EVERYTHING, shape::rect_filled(rect, corner_radius::same(0), color32::MAGENTA)));
	self.output_.shapes = shapes;
}

<* Forget the cached render of this pass. *>
fn void Harness.forget_render(&self)
{
	if (self.has_last_render) self.last_render.free();
	self.has_last_render = false;
}

<*
 Should every step be rendered? Useful when test logic requires some specific rendering logic.
 Rust: `Harness::set_render_every_step`.
*>
fn void Harness.set_render_every_step(&self, bool render_every_step) => self.render_every_step = render_every_step;

<* Should a synthetic mouse cursor be painted on top of rendered frames? Rust: `Harness::set_render_cursor`. *>
fn void Harness.set_render_cursor(&self, bool render_cursor)
{
	if (self.render_cursor != render_cursor) self.forget_render();
	self.render_cursor = render_cursor;
}

<* The root node of the test harness (the window). Rust: `Harness::root`. *>
fn Node Harness.root(&self) => node::new(self.kittest.get_state().root_node(), self);

// ---------------------------------------------------------------------------------------------------------------------
// Accessibility check (Rust: accessibility.rs)

<*
 Every visible input widget that has no accessible name (allocated with `allocator`). Each entry names the role,
 the rect and the closest named ancestor. Rust: `Harness::unnamed_widgets`.
*>
fn String[] Harness.unnamed_widgets(&self, Allocator allocator = tmem)
{
	List{String} out;
	out.init(allocator);
	foreach (&n : self.root().children_recursive())
	{
		accesskit_consumer::NodeRef* node = &n.node;
		if (!accessibility::is_input(node.role()) || node.is_hidden()) continue;
		// The raw flag: the consumer reports every role that cannot be edited as read-only.
		if (node.data().is_read_only()) continue;
		if (has_name(node)) continue;
		out.push(describe(allocator, node));
	}
	return out.array_view();
}

fn bool has_name(accesskit_consumer::NodeRef* node) @private
{
	String? label = node.label(tmem);
	bool has_label = @ok(label) && label!!.trim().len > 0;
	// A hint is what a screen reader falls back to for an unlabelled text field.
	// Read the raw data: the consumer hides the placeholder once the field has text.
	String? placeholder = node.data().placeholder();
	bool has_placeholder = @ok(placeholder) && placeholder!!.trim().len > 0;
	return has_label || has_placeholder;
}

<* "{role:?} at {raw_bounds:?} inside {label of the closest labelled ancestor:?}" (Rust: `describe`). *>
fn String describe(Allocator allocator, accesskit_consumer::NodeRef* node) @private
{
	String ancestor = "";
	for (accesskit_consumer::NodeRef? p = node.parent(); @ok(p); p = p!!.parent())
	{
		accesskit_consumer::NodeRef a = p!!;
		if (try label = a.label(tmem))
		{
			ancestor = string::tformat(" inside \"%s\"", label);
			break;
		}
	}
	DString bounds;
	bounds.init(tmem);
	if (try r = node.raw_bounds())
	{
		bounds.appendf("Some(Rect { x0: %s, y0: %s, x1: %s, y1: %s })", r.x0, r.y0, r.x1, r.y1);
	}
	else
	{
		bounds.append("None");
	}
	return string::format(allocator, "%s at %s%s", node.role().rust_name(), bounds.str_view(), ancestor);
}

<*
 Panic if any visible input widget has no accessible name. A widget without a name cannot be reached by a screen
 reader nor by `get_by_label`. Runs whenever the ui has settled; turn it off with
 `HarnessBuilder.with_accessibility_check(false)`. Rust: `Harness::check_accessibility`.
*>
fn void Harness.check_accessibility(&self)
{
	String[] unnamed = self.unnamed_widgets();
	if (!unnamed.len) return;
	DString s;
	s.init(tmem);
	foreach (u : unnamed) s.appendf("\n%s", u);
	abort("%d widget(s) lack accessible name. You can disable this check with HarnessBuilder::with_accessibility_check(false). The widgets:%s",
		unnamed.len, s.str_view());
}

// ---------------------------------------------------------------------------------------------------------------------
// Constructors

<* Constructors of `Harness`. *>
module egui_kittest::harness @feat(EGUI_KITTEST & !WASM);
import egui_kittest, egui, emath, std::collections::list;

<* Create a `Harness` via a `HarnessBuilder`. Rust: `Harness::builder`. *>
fn HarnessBuilder builder() => harness_builder::default_();

<*
 Create a new Harness with the given ui closure (`user` is passed to it). The closure is called once at once to
 create the initial ui. If you e.g. want to customize the size of the ui, use `builder()`.
 Free it with `Harness.free`. Rust: `Harness::new_ui`.
*>
fn Harness* new_ui(UiFn app, void* user = null) => builder().build_ui(app, user);

<* Create a new Harness with the given ui closure and a state. Rust: `Harness::new_ui_state`. *>
fn Harness* new_ui_state(UiStateFn app, void* state) => builder().build_ui_state(app, state);

<* Build the harness, run the first frame, run until settled and fit the contents if asked. Rust: `Harness::from_builder`. *>
fn Harness* from_builder(HarnessBuilder builder, AppKind app)
{
	Harness* h = alloc_from_builder(&builder);
	h.app = app;
	return start(h, &builder);
}

<*
 The first half of `from_builder`: allocate the harness, create its context and run `HarnessBuilder.with_context_setup`
 (the eframe harness builds its app between the two halves, with that context; Rust: `build_eframe`).
*>
fn Harness* alloc_from_builder(HarnessBuilder* builder)
{
	Allocator allocator = builder.allocator ?: mem;
	Harness* h = alloc::new(allocator, Harness);
	*h = {
		.allocator = allocator,
		.screen_rect = builder.screen_rect,
		.native_pixels_per_point = builder.pixels_per_point,
		.max_steps = builder.max_steps,
		.step_dt = builder.step_dt,
		.wait_for_pending_images = builder.wait_for_pending_images,
		.wait_for_loading = builder.wait_for_loading,
		.check_accessibility_ = builder.check_accessibility,
		.render_every_step = builder.render_every_step,
		.render_cursor = builder.render_cursor,
		.default_snapshot_options = builder.default_snapshot_options,
		.snapshot_results = snapshot_results::new(allocator),
		.renderer = builder.renderer_ ? builder.renderer_ : (TestRenderer)software_renderer::new_boxed(allocator),
		.check_painted_vertical_alignment_ = builder.check_painted_vertical_alignment,
	};
	h.frame_arena.init(allocator, 1024 * 1024);
	h.ctx.init();
	if (builder.context_setup) builder.context_setup(&h.ctx, builder.context_setup_user);
	return h;
}

<* The second half of `from_builder`: apply the test settings, run the first frame and run until settled. *>
fn Harness* start(Harness* h, HarnessBuilder* builder)
{
	h.ctx.memory().options.theme_preference = builder.theme == DARK ? ThemePreference.DARK : ThemePreference.LIGHT;
	h.ctx.set_os(builder.os);
	h.ctx.set_missing_glyph_policy(builder.missing_glyph_policy);
	h.ctx.enable_accesskit();
	h.ctx.all_styles_mut(fn (Style* style, void* u) {
		// Disable cursor blinking so it doesn't interfere with snapshots
		style.visuals.text_cursor.blink = false;
		style.scroll_animation = scroll_animation::none();
		style.animation_time = 0.0f;
		// Keep the debug overlay out of snapshots
		style.debug.has_consecutive_multipass_warning_cutoff = false;
	});
	h.input_.init(h.allocator);
	h.queued_events.init(h.allocator);
	// We need to run egui for a single frame so that the node tree is initialized and users can immediately start
	// querying for widgets.
	h.step_impl();
	// Run the harness until it is stable, ensuring that all Areas are shown and animations are done
	(void)h.run_ok();
	if (builder.fit_contents && h.has_ui_output) h.fit_contents();
	// Start recording only now, so that the setup frames above are not part of the recording.
	h.maybe_start_auto_recording();
	return h;
}
