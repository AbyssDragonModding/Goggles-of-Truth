<*
 `EguiGlow`: use egui from an OpenGL app with one window (Rust: `egui_glow::winit`, the `winit` feature).

 Rust builds it on winit + egui-winit; here the window backend is a type parameter: egui_glfw or egui_sdl3
 (whose `Window` + `State` play the roles of winit's window and `egui_winit::State`):
 `EguiGlow{egui_glfw::Window, egui_glfw::State}` or `EguiGlow{egui_sdl3::Window, egui_sdl3::State}`.
 ```
 alias GlfwEguiGlow = egui_glow::EguiGlow{egui_glfw::Window, egui_glfw::State};

 egui_glfw::Window window;
 window.init({ .title = "app", .inner_size = { 800, 600 }, .resizable = true, .visible = true })!;
 defer window.destroy();
 window.make_current();
 egui_glow::GlfwEguiGlow egui_glow;
 egui_glow.init(&window, &egui_glfw::get_proc_address)!;   // Rust: EguiGlow::new
 defer egui_glow.destroy();
 while (window.is_open())
 {
     egui_glow::EventResponse r = egui_glow.on_window_event(egui_glow.time_until_repaint());
     if (!r.repaint) continue;
     egui_glow.run(fn void(Ui* ui, void* user) { ui.label("Hello"); }, null);
     egui_glow.painter.clear(window.inner_size_px(), { 0.1f, 0.1f, 0.1f, 1.0f });
     egui_glow.paint();
     window.swap_buffers();
 }
 ```
*>
module egui_glow @feat(EGUI_GLOW & !WASM);
import egui, emath, epaint, std::collections::list, std::collections::maybe, std::core::mem::allocators;

<*
 What `EguiGlow.on_window_event` found (Rust: `egui_winit::EventResponse`, re-exported by egui_glow).
*>
struct EventResponse
{
	<* egui wants the pointer or keyboard input (e.g. the pointer is over an egui area), so the app should not use it. *>
	bool consumed;
	<* A new frame should be run and painted (input arrived, the window needs redrawing, or egui asked for a repaint). *>
	bool repaint;
}

<*
 Use egui from a glow (OpenGL) app on a window of `WindowType` (egui_glfw::Window or egui_sdl3::Window) whose input is
 collected by `StateType` (the backend's State) (Rust: `egui_glow::EguiGlow`). Must not move after `init`.
*>
struct EguiGlow <WindowType, StateType>
{
	Allocator allocator;        // the painter's, input state's and frame arena's memory (given to `init`)
	egui::Context egui_ctx;     // the egui context
	StateType egui_winit;       // the window backend's input state (Rust: `egui_winit::State`)
	Painter painter;            // the GL painter
	WindowType* window;
	DynamicArenaAllocator frame_arena; // per-frame egui output; reset by the run after a paint
	List{ClippedShape} shapes;  // output from the last run (in frame_arena)
	float pixels_per_point;
	TexturesDelta textures_delta; // pending texture changes (heap lists; pixels in frame_arena)
	double repaint_at;          // State.time() of the next repaint egui asked for (inf: only on input)
	bool painted;               // the last run was painted: frame_arena may be reset
	bool initialized;
}

<*
 Create the painter in `window`'s current GL context (loaded through `loader`) and an egui context
 (Rust: `EguiGlow::new`). For automatic shader version detection leave `shader_version` empty. The painter, the input
 state and the per-frame arena allocate from `allocator`.
 @return? GL_LOAD_FAILED, SHADER_COMPILE_FAILED, PROGRAM_LINK_FAILED
*>
fn void? EguiGlow.init(&self, WindowType* window, GetProcAddressFn loader, Maybe{ShaderVersion} shader_version = {}, bool dithering = true,
	Allocator allocator = mem)
{
	*self = { .allocator = allocator };
	window.make_current();
	self.painter.init(loader, "", shader_version, dithering, allocator)!;
	self.egui_ctx.init();
	self.window = window;
	self.egui_winit.init(window, self.painter.max_texture_side(), null, allocator);
	self.frame_arena.init(allocator, 1024 * 1024);
	self.textures_delta.init(allocator);
	self.pixels_per_point = window.pixels_per_point();
	self.repaint_at = 0.0;   // paint the first frame
	self.painted = true;
	self.initialized = true;
}

<*
 Process the window's pending events, waiting up to `timeout_seconds` for one if there are none
 (Rust: `EguiGlow::on_window_event`; the backends route each event to `egui_winit` themselves).
 The window may have been closed afterwards: check `window.is_open()`.
*>
fn EventResponse EguiGlow.on_window_event(&self, double timeout_seconds = 0.0)
{
	if (!self.initialized) return {};
	self.window.pump_events(timeout_seconds);
	bool repaint = self.window.take_repaint_request() || self.egui_winit.input.events.len() > 0
		|| self.egui_winit.time() >= self.repaint_at;
	return { .consumed = self.egui_ctx.wants_pointer_input() || self.egui_ctx.wants_keyboard_input(), .repaint = repaint };
}

<* Seconds until egui wants the next frame (0: now, `double::inf`: only on input); a timeout for `on_window_event`. *>
fn double EguiGlow.time_until_repaint(&self)
{
	if (self.repaint_at == double::inf) return double::inf;
	double t = self.repaint_at - self.egui_winit.time();
	return t > 0.0 ? t : 0.0;
}

<*
 Run egui for one frame: `run_ui` gets the root Ui covering the window. Applies the platform output and
 the viewport commands right away; call `paint` later to paint (Rust: `EguiGlow::run`).
*>
fn void EguiGlow.run(&self, UiFn run_ui, void* user = null)
{
	if (!self.initialized) return;
	if (self.painted)
	{
		self.shapes = {};
		self.frame_arena.reset();
		self.painted = false;
	}
	RawInput raw = self.egui_winit.take_egui_input(self.window);
	defer raw.free(self.allocator);
	Allocator arena = &self.frame_arena;
	self.egui_ctx.begin_pass(&raw, arena);
	Rect screen = self.egui_ctx.screen_rect();
	Ui ui = ui::new(&self.egui_ctx, layer_id::background(), id::new("root"), screen, screen);
	run_ui(&ui, user);
	FullOutput out = self.egui_ctx.end_pass();

	foreach (&cmd : out.viewport_output.commands) self.window.apply_viewport_command(cmd);
	self.egui_winit.handle_platform_output(self.window, &out.platform_output);
	double delay = out.viewport_output.repaint_delay;
	self.repaint_at = delay == double::inf ? double::inf : self.egui_winit.time() + delay;

	self.shapes = out.shapes;
	self.pixels_per_point = out.pixels_per_point;
	self.textures_delta.append(&out.textures_delta);
}

<*
 Paint the results of the last call to `run` into the window's framebuffer (Rust: `EguiGlow::paint`): upload the
 texture changes, tessellate, draw, free textures. Does not clear nor swap buffers.
 @return? TEXTURE_NOT_FOUND, INVALID_TEXTURE_UPDATE, TEXTURE_TOO_LARGE
*>
fn void? EguiGlow.paint(&self)
{
	if (!self.initialized) return;
	defer
	{
		self.textures_delta.clear();
		self.shapes = {};
		self.painted = true;
	}
	self.window.make_current();
	ClippedPrimitiveList prims = self.egui_ctx.tessellate(self.shapes.array_view(), self.pixels_per_point);
	self.painter.paint_and_update_textures(self.window.inner_size_px(), self.pixels_per_point, prims.array_view(), &self.textures_delta)!;
}

<*
 Call to release the allocated graphics resources: the GL objects, plus the egui context and the input state
 (Rust: `EguiGlow::destroy`). Idempotent.
*>
fn void EguiGlow.destroy(&self)
{
	if (!self.initialized) return;
	self.initialized = false;
	if (!self.window.destroyed) self.window.make_current();
	self.painter.destroy();
	self.egui_winit.free();
	self.egui_ctx.free();
	self.textures_delta.set.free();
	self.textures_delta.free.free();
	self.frame_arena.free();
}
