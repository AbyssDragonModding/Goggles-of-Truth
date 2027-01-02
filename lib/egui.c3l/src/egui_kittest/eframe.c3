<*
 Test an `eframe::App` with the harness (Rust: the `eframe` feature of egui_kittest: `HarnessBuilder::build_eframe`,
 `Harness::new_eframe`, `Harness::spawn_eframe_app`, `AppKind::Eframe`).

 Built with the feature EGUI_KITTEST_EFRAME, which needs the eframe sources (`src/eframe`, `src/raw_window_handle`,
 `src/egui_winit` and the window backend of the OS: `src/egui_win32`, `src/egui_x11` or `src/egui_cocoa`).
*>
module egui_kittest @feat(EGUI_KITTEST & EGUI_KITTEST_EFRAME & !WASM);
import egui, emath, eframe, eframe::creation_context, eframe::native_options, std::io;

<*
 In order to access the `eframe::App` from the harness we store it here, with the `eframe::Frame` it is shown with.
 Rust: `AppKindEframe`.
*>
struct AppKindEframe
{
	eframe::App app;
	eframe::Frame frame;
	Allocator allocator; // of this struct (the harness's)
}

<*
 Run the app on the root Ui: `logic`, then `update` (the Context-based entry point this port keeps), then `ui`.
 Rust: `AppKind::run` for `AppKind::Eframe`.
*>
fn void run_eframe_app(Ui* ui, void* user) @private
{
	AppKindEframe* k = user;
	if (&k.app.logic) k.app.logic(ui.ctx, &k.frame);
	if (&k.app.update) k.app.update(ui.ctx, &k.frame);
	if (&k.app.ui) k.app.ui(ui, &k.frame);
}

fn void free_eframe_kind(void* ptr) @private
{
	AppKindEframe* kind = ptr;
	alloc::free(kind.allocator, kind);
}

<*
 Create a new `Harness` from the given eframe creation function (Rust: `HarnessBuilder::build_eframe`).

 `build` is called once with a `CreationContext` holding the harness's `Context` (after
 `HarnessBuilder.with_context_setup`); the app it returns is run each step, with a `Frame` that is not attached to a
 window (`frame::new_kittest()`). The app's memory stays yours (free it after the harness).
 The app can be accessed via `Harness.state` (its pointer) or `Harness.eframe_app`.
 Panics if `build` fails. Free the harness with `free`.
*>
fn Harness* HarnessBuilder.build_eframe(self, eframe::AppCreator build, void* user = null)
{
	Harness* h = harness::alloc_from_builder(&self);
	AppKindEframe* kind = alloc::new(h.allocator, AppKindEframe);
	kind.allocator = h.allocator;
	kind.frame = eframe::frame::new_kittest();
	eframe::CreationContext cc = creation_context::new_kittest(&h.ctx);
	if (&h.renderer.setup_eframe) h.renderer.setup_eframe(&cc, &kind.frame);
	$if $feat(EGUI_WGPU):
		// Rust: `WgpuTestRenderer::setup_eframe`.
		if (h.renderer.type == WgpuTestRenderer::typeid) cc.wgpu_render_state = ((WgpuTestRenderer*)h.renderer.ptr).wgpu_render_state();
	$endif
	eframe::App? app = build(&cc, user);
	if (catch err = app) abort("egui_kittest: the eframe app could not be created: %s", err);
	kind.app = app;
	h.app = { .tag = EFRAME, .app = &run_eframe_app, .user = app.ptr, .eframe = kind, .free_eframe = &free_eframe_kind };
	return harness::start(h, &self);
}

<* The `eframe::App` of a harness made by `build_eframe` (NOT_FOUND for a ui closure). *>
fn eframe::App? Harness.eframe_app(&self)
{
	if (self.app.tag != EFRAME) return NOT_FOUND~;
	return ((AppKindEframe*)self.app.eframe).app;
}

<* The `eframe::Frame` the app of a harness made by `build_eframe` is shown with (NOT_FOUND for a ui closure). *>
fn eframe::Frame*? Harness.eframe_frame(&self)
{
	if (self.app.tag != EFRAME) return NOT_FOUND~;
	return &((AppKindEframe*)self.app.eframe).frame;
}

<* The app `spawn_eframe_app` runs for a ui closure (Rust: `UiApp` / `UiStateApp`). *>
struct HarnessUiApp (eframe::App) @private
{
	UiFn f;
	void* user;
}

fn void HarnessUiApp.ui(&self, Ui* ui, eframe::Frame* frame) @dynamic => self.f(ui, self.user);

<*
 Spawn a real native eframe window running this harness's app, reusing its `Context` (Rust:
 `Harness::spawn_eframe_app`). Blocks until the window is closed, then frees the harness (Rust consumes it).

 Useful for interactively debugging a failing test: add a call to this before the failing
 assertion to poke at the UI yourself. Only for debugging, don't commit this (hence `@deprecated`, like in Rust).

 Difference from Rust: returns the fault of `eframe::run_native_ext` (e.g. `eframe::NO_RENDERER` when no renderer
 feature is compiled in) instead of panicking; the harness is freed either way.
 @return? eframe::NO_RENDERER, eframe::UNSUPPORTED_BACKEND : "or the fault of the window backend or renderer"
*>
fn void? Harness.spawn_eframe_app(&self) @deprecated("Only for debugging, don't commit this.")
{
	defer self.free();
	HarnessUiApp ui_app = { self.app.app, self.app.user };
	eframe::App app;
	if (self.app.tag == EFRAME)
	{
		app = ((AppKindEframe*)self.app.eframe).app;
	}
	else
	{
		app = &ui_app;
	}
	eframe::NativeOptions options = native_options::default_();
	options.run_and_return = true;
	return eframe::run_native_ext("egui_kittest", options, &self.ctx, fn eframe::App?(eframe::CreationContext* cc, void* user) => *(eframe::App*)user, &app);
}

<* Constructors of `Harness` for eframe apps. *>
module egui_kittest::harness @feat(EGUI_KITTEST & EGUI_KITTEST_EFRAME & !WASM);
import egui_kittest, eframe;

<*
 Create a new Harness from the given eframe creation function (Rust: `Harness::new_eframe`).
 The app can be accessed via `Harness.state` / `Harness.eframe_app`. Free it with `Harness.free`.
*>
fn Harness* new_eframe(eframe::AppCreator build, void* user = null) => builder().build_eframe(build, user);
