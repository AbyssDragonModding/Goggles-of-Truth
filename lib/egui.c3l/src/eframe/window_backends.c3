<*
 The window backends eframe's runner can drive (NativeOptions.window_backend). Each wraps a
 window + input State of one egui backend crate and tells the renderer how to reach the window
 (WindowSurface): a native handle, a Vulkan surface callback or an OpenGL loader.
   NativeWindowBackend  egui_win32 / egui_x11 / egui_cocoa (always compiled)
   GlfwWindowBackend    egui_glfw (feature EGUI_GLFW)
   Sdl3WindowBackend    egui_sdl3 (feature EGUI_SDL3)
   GfxWindowBackend     egui_gfx over std::gfx (feature EGUI_GFX)
 All of them have the same methods, which `eframe::runner` uses generically.
*>
module eframe @feat(!WASM);
import egui, emath, raw_window_handle, egui_winit, eframe::platform;

<* An OpenGL function loader (same signature as egui_glow::GetProcAddressFn). *>
alias GlGetProcAddressFn = fn void*(ZString name);
<* Creates a VkSurfaceKHR for a VkInstance (both as raw handles); 0 on failure. *>
alias VkCreateSurfaceFn = fn ulong(uptr instance, void* user);
<* Called by a window backend when the OS wants a frame painted (live resize). *>
alias RedrawHook = fn void(void* user);

<* What the renderer needs the window to be prepared for. *>
enum GraphicsApi : char
{
	NONE,     // nothing special: the renderer uses the native window handle (WGPU, or Vulkan on NATIVE)
	OPENGL,   // an OpenGL context
	VULKAN,   // Vulkan through the window library's own surface support (GLFW, SDL3)
}

<* How to create the window: NativeOptions turned into what every window backend understands. *>
struct WindowSpec
{
	String title;
	Vec2 inner_size;
	Vec2 min_inner_size;
	bool resizable;
	bool decorations;
	bool transparent;
	bool vsync;
	<* Show at once; otherwise the runner shows it after painting the first frame. *>
	bool visible;
	GraphicsApi graphics;
	<* OpenGL framebuffer: MSAA samples, depth and stencil bits (NativeOptions.multisampling / depth_buffer / stencil_buffer). *>
	ushort multisampling;
	char depth_buffer;
	char stencil_buffer;
	<*
	 Allocates the window's own copies (title, clipboard images) where the window library takes an allocator (GLFW,
	 SDL3; the native backends use the heap); the runner sets its own. Null: the heap.
	*>
	Allocator allocator;
}

<* How a renderer reaches a window. *>
struct WindowSurface
{
	<* The native window (empty when the backend can not provide one, see NativeWindowHandle.is_valid). *>
	NativeWindowHandle handle;
	<* Set when the window library creates Vulkan surfaces itself (GLFW, SDL3). *>
	VkCreateSurfaceFn vk_create_surface;
	<* Passed to `vk_create_surface`. *>
	void* vk_user;
	<* Instance extensions `vk_create_surface` needs. *>
	ZString[] vk_instance_extensions;
	<* OpenGL loader, when the window has a GL context. *>
	GlGetProcAddressFn gl_get_proc_address;
}

// ---------------------------------------------------------------------------

<* The native window of the target (egui_win32 / egui_x11 / egui_cocoa); no OpenGL. *>
struct NativeWindowBackend
{
	platform::Window window;
	platform::State state;
	RedrawHook redraw;
	void* redraw_user;
}

<*
 Create the window.
 @return? UNSUPPORTED_BACKEND : "OpenGL was asked for (the native backends have no GL context; Vulkan uses the native handle)"
*>
fn void? NativeWindowBackend.open(&self, WindowSpec* spec)
{
	if (spec.graphics == OPENGL) return UNSUPPORTED_BACKEND~;
	self.window.init({
		.title = spec.title,
		.inner_size = spec.inner_size,
		.min_inner_size = spec.min_inner_size,
		.resizable = spec.resizable,
		.visible = spec.visible,
		.decorations = spec.decorations,
		.transparent = spec.transparent,
	})!;
}

<*
 Create the window of a child viewport from its builder (Rust: `egui_winit::create_window`); `share` (the root
 window) is unused: no GL.
 @return? UNSUPPORTED_BACKEND : "OpenGL was asked for"
*>
fn void? NativeWindowBackend.open_viewport(&self, Context* egui_ctx, ViewportBuilder* builder, WindowSpec* spec, NativeWindowBackend* share)
{
	if (spec.graphics == OPENGL) return UNSUPPORTED_BACKEND~;
	platform::create_window(&self.window, egui_ctx, builder)!;
}

<* Several windows at once, pumped together: egui viewports can be real windows. *>
fn bool NativeWindowBackend.supports_viewports(&self) => true;
<*
 Set up the input state (after the renderer told its max texture side); its memory comes from `allocator`. On
 Windows, Linux and macOS the window also gets its AccessKit adapter (UI Automation / AT-SPI / NSAccessibility; on macOS
 it was installed by `Window.init`, before the window was shown), as Rust eframe does with
 `egui_winit::State::init_accesskit` (screen readers turn on egui's accessibility tree when they connect).
*>
fn void NativeWindowBackend.init_state(&self, sz max_texture_side, Allocator allocator = mem)
{
	self.state.init(&self.window, max_texture_side, null, allocator);
	$if env::WIN32 || env::LINUX || env::DARWIN:
		self.window.init_accesskit();
	$endif
}
<* The egui viewport whose input the state collects (after `init_state`). *>
fn void NativeWindowBackend.set_viewport_id(&self, ViewportId id) => self.state.viewport_id = id;
<* Free the input state. *>
fn void NativeWindowBackend.free_state(&self) => self.state.free();
<* Destroy the window. *>
fn void NativeWindowBackend.close(&self) => self.window.destroy();
<* The native handle. *>
fn WindowSurface NativeWindowBackend.surface(&self) => { .handle = self.window.native_handle() };
<* No GL context: nothing to do. *>
fn void NativeWindowBackend.make_current(&self) {}
<* No GL context: nothing to do. *>
fn void NativeWindowBackend.swap_buffers(&self) {}

<*
 The size of the window's monitor in points (for NativeOptions.centered and the monitor clamp).
 @return? NOT_FOUND
*>
fn Vec2? NativeWindowBackend.monitor_size_points(&self) => native_monitor_size_points(&self.window);
<* Move the window so its left-top corner is at `pos` (points from the left-top of the screen). *>
fn void NativeWindowBackend.set_position_points(&self, Pos2 pos) => native_set_position_points(&self.window, pos);
<* The platform window: HWND, X11 window id or NSWindow. *>
fn void* NativeWindowBackend.platform_window(&self) => native_platform_window(&self.window);
<* The window as an egui_winit window (Rust: the winit `Window`, for `Frame.winit_window`). *>
fn egui_winit::WinitWindow NativeWindowBackend.winit_window(&self) => &self.window;
<* Wake a waiting `pump_events` (from any thread; Rust: what `EventLoopProxy::send_event` does). *>
fn void NativeWindowBackend.wake(&self) => self.window.wake();

<* Call `hook(user)` when the OS wants a frame during a live resize. *>
fn void NativeWindowBackend.set_redraw(&self, RedrawHook hook, void* user)
{
	self.redraw = hook;
	self.redraw_user = user;
	self.window.set_redraw_callback(fn (platform::Window* w, void* data) {
		NativeWindowBackend* b = data;
		b.redraw(b.redraw_user);
	}, self);
}

// ---------------------------------------------------------------------------

module eframe @feat(!WASM & EGUI_GLFW);
import egui, emath, egui_winit, egui_glfw, glfw;

<* A GLFW window (egui_glfw): OpenGL, Vulkan (glfwCreateWindowSurface) or a native handle for WGPU. *>
struct GlfwWindowBackend
{
	egui_glfw::Window window;
	egui_glfw::State state;
	GraphicsApi graphics;
	RedrawHook redraw;
	void* redraw_user;
}

<* Create the window; with OPENGL its context is made current and the swap interval set. *>
fn void? GlfwWindowBackend.open(&self, WindowSpec* spec)
{
	self.graphics = spec.graphics;
	$if $feat(EGUI_VULKAN):
		if (spec.graphics == VULKAN) glfw_use_linked_vulkan_loader();
	$endif
	self.window.init({
		.title = spec.title,
		.inner_size = spec.inner_size,
		.min_inner_size = spec.min_inner_size,
		.resizable = spec.resizable,
		.visible = spec.visible,
		.decorations = spec.decorations,
		.transparent = spec.transparent,
		.no_client_api = spec.graphics != OPENGL,
		.prefer_x11 = spec.graphics == NONE,   // WGPU needs an X11 window handle on Linux
		.gl_samples = spec.multisampling,
		.gl_depth_bits = spec.depth_buffer,
		.gl_stencil_bits = spec.stencil_buffer,
	}, spec.allocator ?: mem)!;
	if (spec.graphics == OPENGL)
	{
		self.window.make_current();
		self.window.set_swap_interval(spec.vsync ? 1 : 0);
	}
}

<*
 Create the window of a child viewport from its builder (Rust: `egui_winit::create_window`). With OPENGL its context
 shares the objects of `share`'s (the root window), is made current and its swap interval set.
 @return? egui_glfw::GLFW_INIT_FAILED, egui_glfw::WINDOW_CREATION_FAILED
*>
fn void? GlfwWindowBackend.open_viewport(&self, Context* egui_ctx, ViewportBuilder* builder, WindowSpec* spec, GlfwWindowBackend* share)
{
	self.graphics = spec.graphics;
	egui_glfw::WindowOptions options = egui_glfw::DEFAULT_WINDOW_OPTIONS;
	options.no_client_api = spec.graphics != OPENGL;
	options.prefer_x11 = spec.graphics == NONE;
	options.gl_samples = spec.multisampling;
	options.gl_depth_bits = spec.depth_buffer;
	options.gl_stencil_bits = spec.stencil_buffer;
	if (spec.graphics == OPENGL && share) options.share = &share.window;
	egui_glfw::create_window(&self.window, egui_ctx, builder, options, spec.allocator ?: mem)!;
	if (spec.graphics == OPENGL)
	{
		self.window.make_current();
		self.window.set_swap_interval(spec.vsync ? 1 : 0);
	}
}

<* Several windows at once, pumped together: egui viewports can be real windows. *>
fn bool GlfwWindowBackend.supports_viewports(&self) => true;
<* Set up the input state. *>
fn void GlfwWindowBackend.init_state(&self, sz max_texture_side, Allocator allocator = mem) => self.state.init(&self.window, max_texture_side, null, allocator);
<* The egui viewport whose input the state collects (after `init_state`). *>
fn void GlfwWindowBackend.set_viewport_id(&self, ViewportId id) => self.state.viewport_id = id;
<* Free the input state. *>
fn void GlfwWindowBackend.free_state(&self) => self.state.free();
<* Destroy the window. *>
fn void GlfwWindowBackend.close(&self) => self.window.destroy();

<* glfwCreateWindowSurface for egui_vulkan. *>
fn ulong glfw_vk_surface(uptr instance, void* user) @local
{
	GlfwWindowBackend* b = user;
	return (ulong)(b.window.create_vulkan_surface(instance) ?? 0);
}

<* The handle, the Vulkan surface callback (VULKAN) or the GL loader (OPENGL). *>
fn WindowSurface GlfwWindowBackend.surface(&self)
{
	WindowSurface s;
	switch (self.graphics)
	{
		case OPENGL: s.gl_get_proc_address = &egui_glfw::get_proc_address;
		case VULKAN:
			s.vk_create_surface = &glfw_vk_surface;
			s.vk_user = self;
			s.vk_instance_extensions = egui_glfw::required_instance_extensions();
		case NONE: s.handle = self.window.native_handle();
	}
	return s;
}
<* Make the GL context current (OPENGL only). *>
fn void GlfwWindowBackend.make_current(&self) { if (self.graphics == OPENGL) self.window.make_current(); }
<* Present the GL back buffer (OPENGL only). *>
fn void GlfwWindowBackend.swap_buffers(&self) { if (self.graphics == OPENGL) self.window.swap_buffers(); }

<*
 The size of the primary monitor in points (for NativeOptions.centered and the monitor clamp).
 @return? NOT_FOUND
*>
fn Vec2? GlfwWindowBackend.monitor_size_points(&self)
{
	glfw::GlfwMonitor* monitor = glfw::getPrimaryMonitor();
	if (!monitor) return NOT_FOUND~;
	glfw::GlfwVidMode* mode = glfw::getVideoMode(monitor);
	if (!mode) return NOT_FOUND~;
	float spp = self.window.screen_per_point();
	return (Vec2){ (float)mode.width, (float)mode.height } / (spp > 0 ? spp : 1.0f);
}
<* Move the window so its left-top corner is at `pos` (points). *>
fn void GlfwWindowBackend.set_position_points(&self, Pos2 pos)
{
	float ppp = self.window.pixels_per_point(); // egui_winit::WinitWindow positions are physical pixels
	self.window.set_outer_position({ (int)(pos.x * ppp), (int)(pos.y * ppp) });
}
<* The GLFWwindow*. *>
fn void* GlfwWindowBackend.platform_window(&self) => self.window.glfw_window();
<* The window as an egui_winit window (Rust: the winit `Window`, for `Frame.winit_window`). *>
fn egui_winit::WinitWindow GlfwWindowBackend.winit_window(&self) => &self.window;
<* Wake a waiting `pump_events` (from any thread; Rust: what `EventLoopProxy::send_event` does). *>
fn void GlfwWindowBackend.wake(&self) => self.window.wake();

<* Call `hook(user)` when the OS wants a frame during a live resize. *>
fn void GlfwWindowBackend.set_redraw(&self, RedrawHook hook, void* user)
{
	self.redraw = hook;
	self.redraw_user = user;
	self.window.set_redraw_callback(fn (egui_glfw::Window* w, void* data) {
		GlfwWindowBackend* b = data;
		b.redraw(b.redraw_user);
	}, self);
}

module eframe @feat(!WASM & EGUI_GLFW & EGUI_VULKAN);
import egui_glfw, vulkan;

<* Hand GLFW the linked Vulkan loader, so glfwCreateWindowSurface uses the same one as egui_vulkan. *>
fn void glfw_use_linked_vulkan_loader() @private => egui_glfw::set_vulkan_loader((void*)&vk::getInstanceProcAddr);

// ---------------------------------------------------------------------------

module eframe @feat(!WASM & EGUI_SDL3);
import egui, emath, egui_winit, egui_sdl3, sdl3;

<* An SDL3 window (egui_sdl3): OpenGL, Vulkan (SDL_Vulkan_CreateSurface) or a native handle for WGPU. *>
struct Sdl3WindowBackend
{
	egui_sdl3::Window window;
	egui_sdl3::State state;
	GraphicsApi graphics;
	RedrawHook redraw;
	void* redraw_user;
}

<* Create the window; with OPENGL its context is current and the swap interval set. *>
fn void? Sdl3WindowBackend.open(&self, WindowSpec* spec)
{
	self.graphics = spec.graphics;
	egui_sdl3::Graphics g;
	switch (spec.graphics)
	{
		case NONE: g = NONE;
		case OPENGL: g = OPENGL;
		case VULKAN: g = VULKAN;
	}
	self.window.init({
		.title = spec.title,
		.inner_size = spec.inner_size,
		.min_inner_size = spec.min_inner_size,
		.resizable = spec.resizable,
		.visible = spec.visible,
		.decorations = spec.decorations,
		.transparent = spec.transparent,
		.graphics = g,
		.gl_samples = spec.multisampling,
		.gl_depth_bits = spec.depth_buffer,
		.gl_stencil_bits = spec.stencil_buffer,
	}, spec.allocator ?: mem)!;
	if (spec.graphics == OPENGL) self.window.set_swap_interval(spec.vsync ? 1 : 0);
}

<*
 Create the window of a child viewport from its builder (Rust: `egui_winit::create_window`). With OPENGL it uses the
 GL context of `share` (the root window), made current for this window, and its swap interval is set.
 @return? egui_sdl3::SDL_INIT_FAILED, egui_sdl3::WINDOW_CREATION_FAILED, egui_sdl3::GL_CONTEXT_FAILED, egui_sdl3::TOO_MANY_WINDOWS
*>
fn void? Sdl3WindowBackend.open_viewport(&self, Context* egui_ctx, ViewportBuilder* builder, WindowSpec* spec, Sdl3WindowBackend* share)
{
	self.graphics = spec.graphics;
	egui_sdl3::WindowOptions options = egui_sdl3::DEFAULT_WINDOW_OPTIONS;
	switch (spec.graphics)
	{
		case NONE: options.graphics = NONE;
		case OPENGL: options.graphics = OPENGL;
		case VULKAN: options.graphics = VULKAN;
	}
	options.gl_samples = spec.multisampling;
	options.gl_depth_bits = spec.depth_buffer;
	options.gl_stencil_bits = spec.stencil_buffer;
	if (spec.graphics == OPENGL && share) options.share_gl_context = &share.window;
	egui_sdl3::create_window(&self.window, egui_ctx, builder, options, spec.allocator ?: mem)!;
	if (spec.graphics == OPENGL)
	{
		self.window.make_current();
		self.window.set_swap_interval(spec.vsync ? 1 : 0);
	}
}

<* Several windows at once, pumped together: egui viewports can be real windows. *>
fn bool Sdl3WindowBackend.supports_viewports(&self) => true;
<* Set up the input state. *>
fn void Sdl3WindowBackend.init_state(&self, sz max_texture_side, Allocator allocator = mem) => self.state.init(&self.window, max_texture_side, null, allocator);
<* The egui viewport whose input the state collects (after `init_state`). *>
fn void Sdl3WindowBackend.set_viewport_id(&self, ViewportId id) => self.state.viewport_id = id;
<* Free the input state. *>
fn void Sdl3WindowBackend.free_state(&self) => self.state.free();
<* Destroy the window. *>
fn void Sdl3WindowBackend.close(&self) => self.window.destroy();

<* SDL_Vulkan_CreateSurface for egui_vulkan. *>
fn ulong sdl3_vk_surface(uptr instance, void* user) @local
{
	Sdl3WindowBackend* b = user;
	return b.window.create_vulkan_surface((void*)instance) ?? 0;
}

<* The handle, the Vulkan surface callback (VULKAN) or the GL loader (OPENGL). *>
fn WindowSurface Sdl3WindowBackend.surface(&self)
{
	WindowSurface s;
	switch (self.graphics)
	{
		case OPENGL: s.gl_get_proc_address = &egui_sdl3::get_proc_address;
		case VULKAN:
			s.vk_create_surface = &sdl3_vk_surface;
			s.vk_user = self;
			s.vk_instance_extensions = self.window.required_instance_extensions();
		case NONE: s.handle = self.window.native_handle();
	}
	return s;
}
<* Make the GL context current (OPENGL only). *>
fn void Sdl3WindowBackend.make_current(&self) { if (self.graphics == OPENGL) self.window.make_current(); }
<* Present the GL back buffer (OPENGL only). *>
fn void Sdl3WindowBackend.swap_buffers(&self) { if (self.graphics == OPENGL) self.window.swap_buffers(); }

<*
 The size of the window's display in points (for NativeOptions.centered and the monitor clamp).
 @return? NOT_FOUND
*>
fn Vec2? Sdl3WindowBackend.monitor_size_points(&self)
{
	sdl3::SdlRect r;
	sdl3::SdlDisplayID id = sdl3::getDisplayForWindow(self.window.sdl_window());
	if (!id || !sdl3::getDisplayBounds(id, &r)) return NOT_FOUND~;
	float cpp = self.window.coords_per_point();
	return (Vec2){ (float)r.w, (float)r.h } / (cpp > 0 ? cpp : 1.0f);
}
<* Move the window so its left-top corner is at `pos` (points). *>
fn void Sdl3WindowBackend.set_position_points(&self, Pos2 pos)
{
	float ppp = self.window.pixels_per_point(); // egui_winit::WinitWindow positions are physical pixels
	self.window.set_outer_position({ (int)(pos.x * ppp), (int)(pos.y * ppp) });
}
<* The SDL_Window*. *>
fn void* Sdl3WindowBackend.platform_window(&self) => self.window.sdl_window();
<* The window as an egui_winit window (Rust: the winit `Window`, for `Frame.winit_window`). *>
fn egui_winit::WinitWindow Sdl3WindowBackend.winit_window(&self) => &self.window;
<* Wake a waiting `pump_events` (from any thread; Rust: what `EventLoopProxy::send_event` does). *>
fn void Sdl3WindowBackend.wake(&self) => self.window.wake();

<* Call `hook(user)` when the OS wants a frame during a live resize. *>
fn void Sdl3WindowBackend.set_redraw(&self, RedrawHook hook, void* user)
{
	self.redraw = hook;
	self.redraw_user = user;
	self.window.set_redraw_callback(fn (egui_sdl3::Window* w, void* data) {
		Sdl3WindowBackend* b = data;
		b.redraw(b.redraw_user);
	}, self);
}

// ---------------------------------------------------------------------------

module eframe @feat(!WASM & EGUI_GFX);
import egui, emath, egui_winit, egui_gfx, std::gfx;

<*
 A std::gfx window (egui_gfx): OpenGL, Vulkan (GfxWindow.create_vulkan_surface) or a native handle for WGPU. std::gfx
 holds one window per process here, so egui viewports are embedded (`supports_viewports` is false).
*>
struct GfxWindowBackend
{
	egui_gfx::Window window;
	egui_gfx::State state;
	GraphicsApi graphics;
	RedrawHook redraw;
	void* redraw_user;
}

<* The egui_gfx graphics of a GraphicsApi. *>
fn egui_gfx::Graphics gfx_graphics(GraphicsApi api) @local
{
	switch (api)
	{
		case NONE: return NONE;
		case OPENGL: return OPENGL;
		case VULKAN: return VULKAN;
	}
}

<* Create the window; with OPENGL its context is current and the swap interval set. *>
fn void? GfxWindowBackend.open(&self, WindowSpec* spec)
{
	self.graphics = spec.graphics;
	self.window.init({
		.title = spec.title,
		.inner_size = spec.inner_size,
		.min_inner_size = spec.min_inner_size,
		.resizable = spec.resizable,
		.visible = spec.visible,
		.decorations = spec.decorations,
		.transparent = spec.transparent,
		.graphics = gfx_graphics(spec.graphics),
		.gl_samples = spec.multisampling,
		.gl_depth_bits = spec.depth_buffer,
		.gl_stencil_bits = spec.stencil_buffer,
	}, spec.allocator ?: mem)!;
	if (spec.graphics == OPENGL)
	{
		self.window.make_current();
		self.window.set_swap_interval(spec.vsync ? 1 : 0);
	}
}

<*
 Child viewports get no window of their own on std::gfx (see the struct docs).
 @return? UNSUPPORTED_BACKEND : "always"
*>
fn void? GfxWindowBackend.open_viewport(&self, Context* egui_ctx, ViewportBuilder* builder, WindowSpec* spec, GfxWindowBackend* share)
	=> UNSUPPORTED_BACKEND~;

<* One window only: egui viewports are embedded. *>
fn bool GfxWindowBackend.supports_viewports(&self) => false;
<* Set up the input state. *>
fn void GfxWindowBackend.init_state(&self, sz max_texture_side, Allocator allocator = mem) => self.state.init(&self.window, max_texture_side, null, allocator);
<* The egui viewport whose input the state collects (after `init_state`). *>
fn void GfxWindowBackend.set_viewport_id(&self, ViewportId id) => self.state.viewport_id = id;
<* Free the input state. *>
fn void GfxWindowBackend.free_state(&self) => self.state.free();
<* Destroy the window. *>
fn void GfxWindowBackend.close(&self) => self.window.destroy();

<* GfxWindow.create_vulkan_surface for egui_vulkan. *>
fn ulong gfx_vk_surface(uptr instance, void* user) @local
{
	GfxWindowBackend* b = user;
	return b.window.create_vulkan_surface(instance) ?? 0;
}

<* The handle, the Vulkan surface callback (VULKAN) or the GL loader (OPENGL). *>
fn WindowSurface GfxWindowBackend.surface(&self)
{
	WindowSurface s;
	switch (self.graphics)
	{
		case OPENGL: s.gl_get_proc_address = &egui_gfx::get_proc_address;
		case VULKAN:
			s.vk_create_surface = &gfx_vk_surface;
			s.vk_user = self;
			s.vk_instance_extensions = egui_gfx::required_instance_extensions();
		case NONE: s.handle = self.window.native_handle();
	}
	return s;
}
<* Make the GL context current (OPENGL only). *>
fn void GfxWindowBackend.make_current(&self) { if (self.graphics == OPENGL) self.window.make_current(); }
<* Present the GL back buffer (OPENGL only). *>
fn void GfxWindowBackend.swap_buffers(&self) { if (self.graphics == OPENGL) self.window.swap_buffers(); }

<*
 The size of the window's monitor in points (for NativeOptions.centered and the monitor clamp).
 @return? NOT_FOUND
*>
fn Vec2? GfxWindowBackend.monitor_size_points(&self)
{
	MonitorHandle? m = self.window.current_monitor();
	if (catch m) return NOT_FOUND~;
	float ppp = self.window.pixels_per_point();
	return (Vec2){ (float)m.size.x, (float)m.size.y } / (ppp > 0 ? ppp : 1.0f);
}
<* Move the window so its left-top corner is at `pos` (points). *>
fn void GfxWindowBackend.set_position_points(&self, Pos2 pos)
{
	float ppp = self.window.pixels_per_point(); // egui_winit::WinitWindow positions are physical pixels
	self.window.set_outer_position({ (int)(pos.x * ppp), (int)(pos.y * ppp) });
}
<* The GfxWindow*. *>
fn void* GfxWindowBackend.platform_window(&self) => self.window.gfx_window();
<* The window as an egui_winit window (Rust: the winit `Window`, for `Frame.winit_window`). *>
fn egui_winit::WinitWindow GfxWindowBackend.winit_window(&self) => &self.window;
<* Wake a waiting `pump_events` (Rust: what `EventLoopProxy::send_event` does). *>
fn void GfxWindowBackend.wake(&self) => self.window.wake();

<* Call `hook(user)` when the OS wants a frame during a live resize. *>
fn void GfxWindowBackend.set_redraw(&self, RedrawHook hook, void* user)
{
	self.redraw = hook;
	self.redraw_user = user;
	self.window.set_redraw_callback(fn (egui_gfx::Window* w, void* data) {
		GfxWindowBackend* b = data;
		b.redraw(b.redraw_user);
	}, self);
}

// ---------------------------------------------------------------------------
// Monitor size and window placement of the native backends.

module eframe @feat(WIN32);
import egui, emath, egui_win32;

<* MONITORINFO *>
struct MonitorInfo @local
{
	CUInt cb_size;
	CInt[4] rc_monitor;
	CInt[4] rc_work;
	CUInt flags;
}
extern fn void* monitor_from_window(void* hwnd, CUInt flags) @cname("MonitorFromWindow") @local;
extern fn CInt get_monitor_info_w(void* monitor, MonitorInfo* info) @cname("GetMonitorInfoW") @local;

<* MonitorFromWindow + GetMonitorInfoW, divided by the window's pixels per point. *>
fn Vec2? native_monitor_size_points(egui_win32::Window* w) @private
{
	void* mon = monitor_from_window((void*)w.hwnd(), 2);   // MONITOR_DEFAULTTONEAREST
	MonitorInfo info = { .cb_size = MonitorInfo::size };
	if (!mon || !get_monitor_info_w(mon, &info)) return NOT_FOUND~;
	float ppp = w.pixels_per_point();
	return (Vec2){ (float)(info.rc_monitor[2] - info.rc_monitor[0]), (float)(info.rc_monitor[3] - info.rc_monitor[1]) } / (ppp > 0 ? ppp : 1.0f);
}
<* Win32 positions are screen pixels. *>
fn void native_set_position_points(egui_win32::Window* w, Pos2 pos) @private
{
	float ppp = w.pixels_per_point();
	w.set_outer_position({ (int)(pos.x * ppp), (int)(pos.y * ppp) });
}
<* The HWND. *>
fn void* native_platform_window(egui_win32::Window* w) @private => (void*)w.hwnd();

module eframe @feat(LINUX);
import egui, emath, egui_x11, egui_x11::xlib;

<* XDisplayWidth / XDisplayHeight of the window's screen, divided by its pixels per point. *>
fn Vec2? native_monitor_size_points(egui_x11::Window* w) @private
{
	if (!w.display || !xlib::display_width) return NOT_FOUND~;
	float ppp = w.pixels_per_point();
	return (Vec2){ (float)xlib::display_width(w.display, w.screen), (float)xlib::display_height(w.display, w.screen) } / (ppp > 0 ? ppp : 1.0f);
}
<* X11 positions are screen pixels. *>
fn void native_set_position_points(egui_x11::Window* w, Pos2 pos) @private
{
	float ppp = w.pixels_per_point();
	w.set_outer_position({ (int)(pos.x * ppp), (int)(pos.y * ppp) });
}
<* The X11 window id. *>
fn void* native_platform_window(egui_x11::Window* w) @private => (void*)(uptr)w.window_id;

module eframe @feat(MACOS);
import egui, emath, egui_cocoa, egui_cocoa::objc;

<* [NSScreen mainScreen].frame.size (already in points). *>
fn Vec2? native_monitor_size_points(egui_cocoa::Window* w) @private
{
	if (!objc::is_loaded()) return NOT_FOUND~;
	ObjcId screen = objc::msg(MsgId, objc::class_named("NSScreen"), "mainScreen");
	if (!screen) return NOT_FOUND~;
	NSRect r = objc::msg_rect(screen, "frame");
	return (Vec2){ (float)r.size.width, (float)r.size.height };
}
<* egui_winit positions: physical pixels from the primary screen's top-left (egui_cocoa flips to AppKit's origin). *>
fn void native_set_position_points(egui_cocoa::Window* w, Pos2 pos) @private
{
	float ppp = w.pixels_per_point();
	w.set_outer_position({ (int)(pos.x * ppp), (int)(pos.y * ppp) });
}
<* The NSWindow. *>
fn void* native_platform_window(egui_cocoa::Window* w) @private => w.nswindow();
