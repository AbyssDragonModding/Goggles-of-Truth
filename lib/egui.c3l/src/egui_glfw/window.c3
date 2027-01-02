<*
 egui_glfw - a window + OpenGL context backend over GLFW 3 (the role of egui_glfw / glutin +
 egui-winit), meant for egui_glow. It uses the official C3 vendor binding `glfw` (`c3c vendor-fetch
 glfw`), which links GLFW 3.4 statically, so it works on Windows, Linux and macOS. The
 module is compiled only when the project enables the `EGUI_GLFW` feature.

 The public API matches egui_win32 / egui_x11 / egui_cocoa: `Window` implements egui_winit's `WinitWindow` and
 `ClipboardBackend` (window_api.c3) and turns GLFW's callbacks into egui_winit `WindowEvent`s for the attached
 `State` (= `egui_winit::State`). Plus the GL context functions `make_current`, `swap_buffers`, `set_swap_interval`
 and `get_proc_address`. GLFW has no IME, window-level-bottom, taskbar or clipboard-image API: those viewport commands
 do nothing here.

 ```
 Window window;
 window.init({ .title = "app", .inner_size = { 800, 600 }, .resizable = true, .visible = true })!;
 defer window.destroy();
 window.make_current();
 egui_glow::Painter painter;
 painter.init(&egui_glfw::get_proc_address)!;
 State state;
 state.init(&window, painter.max_texture_side());
 while (window.pump_events(timeout))
 {
     RawInput raw = state.take_egui_input(&window);
     // ... run egui, painter.clear(...), painter.paint_and_update_textures(...) ...
     window.swap_buffers();
     raw.free(state.allocator);
     state.handle_platform_output(&window, &full_output.platform_output);
 }
 ```

 The context is OpenGL 3.3 core (forward compatible, as macOS requires), falling back to 3.2
 core, 3.0 and finally 2.1. Live resize: Windows and macOS block `pump_events` while the user
 drags the border; register `set_redraw_callback` to keep painting from GLFW's size callback.
*>
// The vendor glfw manifest does not link glfw.lib (nor GLFW's system dependencies) on Windows,
// so egui_glfw links them; glfw.lib is found in the vendor glfw.c3l/windows-x64 folder.
// macOS: see link_macos_libraries at the end of this file.
module egui_glfw @feat(EGUI_GLFW & !WASM) @link(env::WIN32, "glfw", "gdi32", "user32", "shell32");
import egui, emath, egui_winit, glfw, std::io, std::math @norecurse;

<* Faults of window creation. *>
excuse GLFW_INIT_FAILED, WINDOW_CREATION_FAILED, VULKAN_SURFACE_FAILED;

<* The input state of a window: egui_winit's `State` (Rust: `egui_winit::State`). *>
alias State = egui_winit::State;

<* Called during live resize to paint a frame (see the module docs). *>
alias RedrawFn = fn void(Window* window, void* user_data);

<* How to create a Window. Sizes are logical points (multiplied by the monitor scale). *>
struct WindowOptions
{
	String title; // the window title (UTF-8)
	Vec2 inner_size; // client area, points
	Vec2 min_inner_size; // points; zero = no minimum
	bool resizable; // can the user resize the window
	bool visible; // show immediately (otherwise call `show()`)
	<* false: no native title bar or border (the app draws its own, see eframe::custom_window_frame). *>
	bool decorations;
	<* Ask for a framebuffer with alpha that the compositor blends with the desktop (GLFW_TRANSPARENT_FRAMEBUFFER). *>
	bool transparent;
	<* Create no OpenGL context (GLFW_CLIENT_API = GLFW_NO_API), to present with Vulkan through `create_vulkan_surface`. *>
	bool no_client_api;
	<*
	 Linux: run GLFW on X11 (XWayland under Wayland) so `native_handle` has an X11 window
	 (needed by egui_wgpu). Only the window that initialises GLFW decides.
	*>
	bool prefer_x11;
	<* OpenGL: multisample anti-aliasing samples (GLFW_SAMPLES), 0 = off (eframe's NativeOptions.multisampling). *>
	ushort gl_samples;
	<* OpenGL: depth buffer bits (GLFW_DEPTH_BITS), 0 = none (eframe's NativeOptions.depth_buffer). *>
	char gl_depth_bits;
	<* OpenGL: stencil buffer bits (GLFW_STENCIL_BITS), 0 = none (eframe's NativeOptions.stencil_buffer). *>
	char gl_stencil_bits;
	<*
	 OpenGL: share objects (textures, buffers, programs; not VAOs/FBOs) with this window's context (glfwCreateWindow's
	 `share`), e.g. the root viewport's window for a child viewport, so one egui_glow Painter can draw into both.
	 null = no sharing. The objects live as long as any context of the share group; either window may be destroyed first.
	*>
	Window* share;
}

<* The default WindowOptions. *>
const WindowOptions DEFAULT_WINDOW_OPTIONS = { "egui", { 800, 600 }, { 0, 0 }, true, true, true, false, false, false, 0, 0, 0, null };

<* What a pointer drag started by START_DRAG / BEGIN_RESIZE does to the window. *>
enum DragMode : char
{
	NONE, // no drag
	MOVE, // move the window with the pointer (START_DRAG)
	RESIZE, // resize from `Window.drag_direction` (BEGIN_RESIZE)
}

<* The OpenGL context version a window got. *>
struct GlContextVersion
{
	int major; // e.g. 3
	int minor; // e.g. 3
	bool core; // core profile (else compatibility / any)
}

<* OpenGL context versions to try, best first. *>
const GlContextVersion[*] CONTEXT_ATTEMPTS = { { 3, 3, true }, { 3, 2, true }, { 3, 0, false }, { 2, 1, false } };

<*
 A GLFW window with an OpenGL context. The struct must not move after `init` (its address is
 the GLFW window's user pointer, used by the event callbacks).
*>
struct Window (WinitWindow, ClipboardBackend)
{
	glfw::GlfwWindow* handle; // the GLFW window
	GlContextVersion context_version; // the GL context it got
	bool has_gl_context; // false for `no_client_api` windows
	bool close_requested; // close button / request_close()
	bool destroyed; // destroy() was called
	bool repaint_requested; // set by GLFW's refresh/resize callbacks, cleared by take_repaint_request()
	bool iconified; // the iconify callback said so
	bool fullscreen; // on a monitor (glfwSetWindowMonitor)
	int[<4>] windowed_rect; // x, y, w, h before going fullscreen (screen coordinates)
	Vec2 min_inner_size; // points; zero = none
	Vec2 max_inner_size; // points; zero = none
	State* state; // attached input state (State.init does this)
	DragMode drag_mode; // emulated native move/resize (GLFW has no API for it)
	ResizeDirection drag_direction; // the edge of a RESIZE drag
	double[<2>] drag_anchor; // cursor position at the start of the drag (desktop, screen coordinates)
	int[<4>] drag_rect; // window x, y, w, h at the start of the drag
	RedrawFn redraw_fn; // see set_redraw_callback
	void* redraw_user_data; // passed to redraw_fn
	String title_; // copy of the title (WinitWindow.title), allocated with `allocator`
	<* Allocates the window's own copies (the title); given to `init`. *>
	Allocator allocator;
	ModifiersState modifiers; // the modifier keys of the last key event
	CursorIcon cursor_icon; // the cursor shown (set_cursor)
	bool cursor_visible; // set_cursor_visible
	glfw::GlfwCursor*[CursorIcon::values.len] cursors; // standard cursors, created on first use
	glfw::GlfwCursor* custom_cursor; // set_custom_cursor
}

int g_init_count @local;
bool g_quiet_errors @private;
uint g_event_counter @local;

<* GLFW error callback: prints the error (unless errors are expected, see g_quiet_errors). *>
fn void on_glfw_error(CInt code, ZString description) @local
{
	if (!g_quiet_errors) io::eprintfn("egui_glfw: GLFW error 0x%x: %s", code, description ? description.str_view() : "");
}

<*
 Load and initialise GLFW (reference counted: every Window holds one reference).
 @return? GLFW_INIT_FAILED
*>
fn void? init_glfw(bool prefer_x11 = false)
{
	if (g_init_count > 0)
	{
		g_init_count++;
		return;
	}
	glfw::setErrorCallback(&on_glfw_error);
	$if env::LINUX:
		if (prefer_x11) glfw::initHint(glfw::PLATFORM, glfw::GLFW_PLATFORM_X11);
	$endif
	$if env::DARWIN:
		link_macos_libraries();
	$endif
	if (glfw::init() != glfw::TRUE) return GLFW_INIT_FAILED~;
	g_init_count = 1;
}

<* Drop one reference; terminates GLFW when the last window is gone. *>
fn void release_glfw()
{
	if (g_init_count <= 0) return;
	if (--g_init_count == 0) glfw::terminate();
}

<* Resolve an OpenGL function of the current context (give this to egui_glow::Painter.init). *>
fn void* get_proc_address(ZString name) => (void*)glfw::getProcAddress(name);

<* True while GLFW is initialised (at least one Window exists). *>
fn bool glfw_initialized() => g_init_count > 0;

<* The Window a GLFW callback belongs to (its user pointer). *>
fn Window* window_from(glfw::GlfwWindow* w) @local => (Window*)glfw::getWindowUserPointer(w);

<*
 Create the window and its GL context (made current; sharing objects with `options.share`'s). `self` must stay at the
 same address until `destroy()`. Any number of windows can exist at once (GLFW is initialised by the first and
 terminated with the last, in any order); `pump_events` on any of them processes the events of all of them.
 The window's own copies (its title) are allocated with `allocator`.
 @return? GLFW_INIT_FAILED, WINDOW_CREATION_FAILED
*>
fn void? Window.init(&self, WindowOptions options = DEFAULT_WINDOW_OPTIONS, Allocator allocator = mem)
{
	*self = { .allocator = allocator, .min_inner_size = options.min_inner_size, .cursor_icon = DEFAULT, .cursor_visible = true };
	init_glfw(options.prefer_x11)!;
	defer catch release_glfw();
	glfw::GlfwWindow* share = options.share && !options.no_client_api ? options.share.handle : null;
	@pool()
	{
		ZString title = options.title.zstr_tcopy();
		int w = math::max((int)options.inner_size.x, 1);
		int h = math::max((int)options.inner_size.y, 1);
		g_quiet_errors = true;
		foreach (attempt : CONTEXT_ATTEMPTS)
		{
			glfw::defaultWindowHints();
			glfw::windowHint(glfw::VISIBLE, glfw::FALSE);
			glfw::windowHint(glfw::RESIZABLE, options.resizable ? glfw::TRUE : glfw::FALSE);
			glfw::windowHint(glfw::DECORATED, options.decorations ? glfw::TRUE : glfw::FALSE);
			if (options.transparent) glfw::windowHint(glfw::TRANSPARENT_FRAMEBUFFER, glfw::TRUE);
			if (options.no_client_api)
			{
				glfw::windowHint(glfw::CLIENT_API, glfw::NO_API);
				self.handle = glfw::createWindow(w, h, title, null, null);
				break;
			}
			glfw::windowHint(glfw::CLIENT_API, glfw::OPENGL_API);
			glfw::windowHint(glfw::CONTEXT_VERSION_MAJOR, attempt.major);
			glfw::windowHint(glfw::CONTEXT_VERSION_MINOR, attempt.minor);
			glfw::windowHint(glfw::OPENGL_PROFILE, attempt.core ? glfw::OPENGL_CORE_PROFILE : glfw::OPENGL_ANY_PROFILE);
			glfw::windowHint(glfw::SAMPLES, options.gl_samples);
			glfw::windowHint(glfw::DEPTH_BITS, options.gl_depth_bits);
			glfw::windowHint(glfw::STENCIL_BITS, options.gl_stencil_bits);
			$if env::DARWIN:
				if (attempt.core) glfw::windowHint(glfw::OPENGL_FORWARD_COMPAT, glfw::TRUE);
			$endif
			self.handle = glfw::createWindow(w, h, title, null, share);
			if (self.handle)
			{
				self.context_version = attempt;
				break;
			}
		}
		g_quiet_errors = false;
	};
	if (!self.handle) return WINDOW_CREATION_FAILED~;
	self.title_ = options.title.copy(allocator);
	glfw::setWindowUserPointer(self.handle, self);
	self.has_gl_context = !options.no_client_api;
	if (self.has_gl_context) glfw::makeContextCurrent(self.handle);
	self.install_callbacks();
	// Now that the monitor scale is known, size the window in points.
	self.set_inner_size(options.inner_size);
	self.apply_size_limits();
	if (options.visible) self.show();
}

<* Register the GLFW callbacks: window management, and translation into egui_winit WindowEvents. *>
fn void Window.install_callbacks(&self)
{
	glfw::setWindowCloseCallback(self.handle, fn (glfw::GlfwWindow* w) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		self.close_requested = true;
		self.send(window_event::close_requested());
	});
	glfw::setWindowRefreshCallback(self.handle, fn (glfw::GlfwWindow* w) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		self.repaint_requested = true;
		self.send(window_event::redraw_requested());
	});
	glfw::setFramebufferSizeCallback(self.handle, fn (glfw::GlfwWindow* w, CInt width, CInt height) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		self.repaint_requested = true;
		self.send(window_event::resized({ (uint)math::max(width, 0), (uint)math::max(height, 0) }));
		// Keep painting during a live resize (the OS may be running a modal loop).
		if (self.redraw_fn && width > 0 && height > 0) self.redraw_fn(self, self.redraw_user_data);
	});
	glfw::setWindowPosCallback(self.handle, fn (glfw::GlfwWindow* w, CInt x, CInt y) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		if (try pos = self.outer_position()) self.send(window_event::moved(pos));
	});
	glfw::setWindowIconifyCallback(self.handle, fn (glfw::GlfwWindow* w, CInt iconified) {
		Window* self = window_from(w);
		if (self) self.iconified = iconified != 0;
		g_event_counter++;
	});
	glfw::setWindowContentScaleCallback(self.handle, fn (glfw::GlfwWindow* w, float x, float y) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		self.apply_size_limits();
		self.repaint_requested = true;
		self.send(window_event::scale_factor_changed(x));
	});
	glfw::setWindowFocusCallback(self.handle, fn (glfw::GlfwWindow* w, CInt focused) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		if (!focused) self.modifiers = {};
		self.send(window_event::focused(focused != 0));
	});
	glfw::setCursorPosCallback(self.handle, fn (glfw::GlfwWindow* w, double x, double y) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		if (self.drag_mode != NONE)
		{
			self.continue_drag(x, y);
			return;
		}
		double s = self.framebuffer_scale();
		self.send(window_event::cursor_moved({ x * s, y * s }));
	});
	glfw::setCursorEnterCallback(self.handle, fn (glfw::GlfwWindow* w, CInt entered) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		if (entered)
		{
			self.apply_cursor();
			self.send(window_event::cursor_entered());
		}
		else
		{
			self.send(window_event::cursor_left());
		}
	});
	glfw::setMouseButtonCallback(self.handle, fn (glfw::GlfwWindow* w, CInt button, CInt action, CInt mods) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		if (self.drag_mode != NONE && action == (int)glfw::RELEASE && button == glfw::MOUSE_BUTTON_LEFT) self.drag_mode = NONE;
		self.sync_modifiers(modifiers_state_from_glfw(mods));
		self.send(window_event::mouse_input(action == (int)glfw::PRESS ? PRESSED : RELEASED, glfw_button_to_mouse_button(button), (ushort)button));
	});
	glfw::setScrollCallback(self.handle, fn (glfw::GlfwWindow* w, double x, double y) {
		Window* self = window_from(w);
		g_event_counter++;
		// GLFW: +y = wheel away from the user = winit's positive y; +x already means "content moves right".
		if (self) self.send(window_event::mouse_wheel_lines({ x, y }));
	});
	glfw::setKeyCallback(self.handle, fn (glfw::GlfwWindow* w, CInt key, CInt scancode, CInt action, CInt mods) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		bool pressed = action != (int)glfw::RELEASE;
		self.sync_modifiers(modifiers_state_after_key(modifiers_state_from_glfw(mods), key, pressed));
		egui_winit::KeyEvent ev = { .physical_code = (uint)scancode, .state = pressed ? PRESSED : RELEASED, .repeat = action == (int)glfw::REPEAT };
		if (try k = glfw_key_to_key(key))
		{
			ev.has_physical_key = true;
			ev.physical_key = k;
		}
		if (try k = glfw_logical_key(key, scancode))
		{
			ev.has_logical_key = true;
			ev.logical_key = k;
		}
		if (ev.has_logical_key || ev.has_physical_key) self.send(window_event::keyboard_input(ev));
	});
	glfw::setCharCallback(self.handle, fn (glfw::GlfwWindow* w, uint codepoint) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		@pool()
		{
			if (try text = char32_to_string(tmem, (Char32)codepoint)) self.send(window_event::keyboard_input(key_event::text_only(text)));
		};
	});
	glfw_set_drop_callback(self.handle, fn (glfw::GlfwWindow* w, CInt count, ZString* paths) {
		Window* self = window_from(w);
		g_event_counter++;
		if (!self) return;
		for (CInt i = 0; i < count; i++) self.send(window_event::dropped_file(paths[i].str_view()));
	});
}

<* glfwSetDropCallback, declared with the C signature (the vendor binding's slice parameter does not match it). *>
alias GlfwDropCallback = fn void(glfw::GlfwWindow* window, CInt path_count, ZString* paths);
extern fn void* glfw_set_drop_callback(glfw::GlfwWindow* window, GlfwDropCallback callback) @cname("glfwSetDropCallback") @local;

<* Hand an event to the attached State (if any). *>
fn void Window.send(&self, WindowEvent event)
{
	if (self.state) self.state.on_window_event(self, &event);
}

<* Tell the State about the modifier keys of the latest input event. *>
fn void Window.sync_modifiers(&self, ModifiersState modifiers)
{
	self.modifiers = modifiers;
	if (self.state) self.state.update_modifiers(self, modifiers);
}

<* Destroy the window and its context (idempotent). The Window can be re-initialised afterwards. *>
fn void Window.destroy(&self)
{
	if (self.handle)
	{
		self.release_cursors();
		glfw::setWindowUserPointer(self.handle, null);
		glfw::destroyWindow(self.handle);
		self.handle = null;
		release_glfw();
	}
	if (self.title_.ptr) self.title_.free(self.allocator);
	self.title_ = {};
	self.destroyed = true;
}

<* Destroy the GLFW cursors created so far. *>
fn void Window.release_cursors(&self)
{
	if (!glfw_initialized()) return;
	foreach (&c : self.cursors)
	{
		if (*c) glfw::destroyCursor(*c);
		*c = null;
	}
	if (self.custom_cursor) glfw::destroyCursor(self.custom_cursor);
	self.custom_cursor = null;
}

<* Show the window. *>
fn void Window.show(&self)
{
	if (self.handle) glfw::showWindow(self.handle);
}

<*
 Process every pending event. If there were none, wait up to `timeout_seconds` for one
 (0 = don't wait, `double.inf` = wait forever) and process those.
 Returns false once the window was closed (close button, request_close) or destroyed.
*>
fn bool Window.pump_events(&self, double timeout_seconds = 0.0)
{
	if (self.destroyed || !self.handle) return false;
	uint before = g_event_counter;
	glfw::pollEvents();
	if (g_event_counter == before && timeout_seconds > 0.0 && self.is_open())
	{
		if (timeout_seconds >= 4.0e6)
		{
			glfw::waitEvents();
		}
		else
		{
			glfw::waitEventsTimeout(timeout_seconds);
		}
	}
	return self.is_open();
}

<* Wake a `pump_events` that is waiting (safe to call from another thread). *>
fn void Window.wake(&self)
{
	if (g_init_count > 0) glfw::postEmptyEvent();
}

<* True until the user (or `request_close`) closed the window. *>
fn bool Window.is_open(&self) => !self.close_requested && !self.destroyed && self.handle != null;

<* Ask the window to close: the next `pump_events` returns false (what ViewportCommand CLOSE does). *>
fn void Window.request_close(&self) @dynamic
{
	self.close_requested = true;
}

<* Undo a close request (e.g. the app shows an "unsaved changes" dialog instead). *>
fn void Window.cancel_close(&self)
{
	self.close_requested = false;
	if (self.handle) glfw::setWindowShouldClose(self.handle, glfw::FALSE);
}

<* The GLFWwindow*. *>
fn glfw::GlfwWindow* Window.glfw_window(&self) => self.handle;

<* Window size in GLFW screen coordinates. *>
fn int[<2>] Window.screen_size(&self)
{
	CInt w, h;
	if (self.handle) glfw::getWindowSize(self.handle, &w, &h);
	return { w, h };
}

<* Framebuffer pixels per screen coordinate (2 on a Retina Mac, 1 on Windows/X11). *>
fn float Window.framebuffer_scale(&self)
{
	int[<2>] s = self.screen_size();
	if (s[0] <= 0) return 1.0f;
	sz[<2>] fb = self.framebuffer_size();
	return fb[0] > 0 ? (float)fb[0] / (float)s[0] : 1.0f;
}

<* Size of the framebuffer in physical pixels. *>
fn sz[<2>] Window.framebuffer_size(&self)
{
	CInt w, h;
	if (self.handle) glfw::getFramebufferSize(self.handle, &w, &h);
	return { (sz)math::max(w, 0), (sz)math::max(h, 0) };
}

<* Framebuffer size in physical pixels ({0, 0} while minimized). *>
fn sz[<2>] Window.inner_size_px(&self) => self.is_minimized() ? { 0, 0 } : self.framebuffer_size();

<* Client area size in logical points. *>
fn Vec2 Window.inner_size_points(&self) => (Vec2)self.framebuffer_size() / self.pixels_per_point();

<* True while the window is iconified. *>
fn bool Window.is_minimized(&self) @dynamic
{
	if (!self.handle) return false;
	return self.iconified || glfw::getWindowAttrib(self.handle, glfw::ICONIFIED) != 0;
}

<* True while the window is maximized (GLFW_MAXIMIZED). *>
fn bool Window.is_maximized(&self) @dynamic
{
	if (!self.handle) return false;
	return glfw::getWindowAttrib(self.handle, glfw::MAXIMIZED) != 0;
}

<* True if the window has the native title bar and border (GLFW_DECORATED). *>
fn bool Window.is_decorated(&self) @dynamic
{
	if (!self.handle) return false;
	return glfw::getWindowAttrib(self.handle, glfw::DECORATED) != 0;
}

<* Physical pixels per logical point: the window's content scale (falls back to the framebuffer scale). *>
fn float Window.pixels_per_point(&self)
{
	if (self.handle)
	{
		float x, y;
		glfw::getWindowContentScale(self.handle, &x, &y);
		if (x > 0.0f) return x;
	}
	return self.framebuffer_scale();
}

<* True if the window has keyboard focus. *>
fn bool Window.has_focus(&self) @dynamic => self.handle && glfw::getWindowAttrib(self.handle, glfw::FOCUSED) != 0;

<* Returns true (once) if the system asked for a repaint since the last call. *>
fn bool Window.take_repaint_request(&self)
{
	bool r = self.repaint_requested;
	self.repaint_requested = false;
	return r;
}

<* Set the UTF-8 window title. *>
fn void Window.set_title(&self, String title) @dynamic
{
	if (!self.allocator) return;   // not initialized: `init` sets the title
	if (self.title_.ptr) self.title_.free(self.allocator);
	self.title_ = title.copy(self.allocator);
	if (!self.handle) return;
	@pool()
	{
		glfw::setWindowTitle(self.handle, title.zstr_tcopy());
	};
}

<* Screen coordinates per logical point. *>
fn float Window.screen_per_point(&self) => self.pixels_per_point() / self.framebuffer_scale();

<* True when GLFW runs natively on Wayland (no window positions, no X11 handles). *>
fn bool is_wayland() => glfw_initialized() && glfw::getPlatform() == glfw::GLFW_PLATFORM_WAYLAND;

<* Resize the client area to `size` logical points. *>
fn void Window.set_inner_size(&self, Vec2 size)
{
	if (!self.handle) return;
	float s = self.screen_per_point();
	glfw::setWindowSize(self.handle, math::max((int)(size.x * s + 0.5f), 1), math::max((int)(size.y * s + 0.5f), 1));
}

<* Apply the minimum and maximum size to the GLFW window. *>
fn void Window.apply_size_limits(&self)
{
	if (!self.handle) return;
	float s = self.screen_per_point();
	CInt mw = self.min_inner_size.x > 0 ? (CInt)(self.min_inner_size.x * s + 0.5f) : glfw::DONT_CARE;
	CInt mh = self.min_inner_size.y > 0 ? (CInt)(self.min_inner_size.y * s + 0.5f) : glfw::DONT_CARE;
	CInt xw = self.max_inner_size.x > 0 ? (CInt)(self.max_inner_size.x * s + 0.5f) : glfw::DONT_CARE;
	CInt xh = self.max_inner_size.y > 0 ? (CInt)(self.max_inner_size.y * s + 0.5f) : glfw::DONT_CARE;
	glfw::setWindowSizeLimits(self.handle, mw, mh, xw, xh);
}

<* Iconify or restore the window. *>
fn void Window.set_minimized(&self, bool minimized) @dynamic
{
	if (!self.handle) return;
	if (minimized)
	{
		glfw::iconifyWindow(self.handle);
	}
	else
	{
		glfw::restoreWindow(self.handle);
	}
}

<* Maximize or restore the window. *>
fn void Window.set_maximized(&self, bool maximized) @dynamic
{
	if (!self.handle) return;
	if (maximized)
	{
		glfw::maximizeWindow(self.handle);
	}
	else
	{
		glfw::restoreWindow(self.handle);
	}
}

<*
 Switch to fullscreen on `monitor` (null: the primary monitor) at its current video mode (GLFW's "windowed full
 screen"), or back to the previous windowed rect.
*>
fn void Window.set_fullscreen_on(&self, bool fullscreen, glfw::GlfwMonitor* monitor = null)
{
	if (!self.handle || (fullscreen == self.fullscreen && !monitor)) return;
	if (fullscreen)
	{
		if (!monitor) monitor = glfw::getPrimaryMonitor();
		if (!monitor) return;
		glfw::GlfwVidMode* mode = glfw::getVideoMode(monitor);
		if (!mode) return;
		if (!self.fullscreen)
		{
			CInt x, y;
			glfw::getWindowPos(self.handle, &x, &y);
			int[<2>] s = self.screen_size();
			self.windowed_rect = { x, y, s[0], s[1] };
		}
		glfw::setWindowMonitor(self.handle, monitor, 0, 0, mode.width, mode.height, mode.refreshRate);
	}
	else
	{
		int[<4>] r = self.windowed_rect;
		glfw::setWindowMonitor(self.handle, null, r[0], r[1], math::max(r[2], 1), math::max(r[3], 1), glfw::DONT_CARE);
	}
	self.fullscreen = fullscreen;
}

<*
 Called (with `user_data`) from GLFW's framebuffer-size callback, i.e. also while the OS runs
 its own loop during a live resize. Pass null to remove.
 Lambdas work: `window.set_redraw_callback(fn (Window* w, void* app) { ((App*)app).frame(); }, &app);`
*>
fn void Window.set_redraw_callback(&self, RedrawFn callback, void* user_data = null)
{
	self.redraw_fn = callback;
	self.redraw_user_data = user_data;
}

<*
 Apply one of egui's viewport commands through egui_winit's `process_viewport_command`: CLOSE asks the window to
 close, REQUEST_CUT/COPY/PASTE go to the attached State, SCREENSHOT and REQUEST_PAINT_WHILE_HIDDEN need a renderer and
 are ignored here.
*>
fn void Window.apply_viewport_command(&self, ViewportCommand* cmd)
{
	egui_winit::apply_viewport_command(self.state ? self.state.egui_ctx_ : null, self, self.state, cmd);
}

<* Show or hide the native title bar and border (GLFW 3.3+). *>
fn void Window.set_decorations(&self, bool decorations) @dynamic
{
	if (self.handle) glfw::setWindowAttrib(self.handle, glfw::DECORATED, decorations ? glfw::TRUE : glfw::FALSE);
}

<* Bring the window to the front and give it keyboard focus. *>
fn void Window.focus(&self)
{
	if (self.handle) glfw::focusWindow(self.handle);
}

<*
 Start moving (MOVE) or resizing (RESIZE, from edge `direction`) the window with the pointer,
 until the primary button is released. GLFW has no native "drag the window" call, so this is
 emulated from cursor motion (what egui_winit's drag_window / drag_resize_window do natively).
*>
fn void Window.begin_drag(&self, DragMode mode, ResizeDirection direction)
{
	if (!self.handle || mode == NONE) return;
	double x, y;
	glfw::getCursorPos(self.handle, &x, &y);
	CInt wx, wy;
	glfw::getWindowPos(self.handle, &wx, &wy);
	int[<2>] s = self.screen_size();
	self.drag_mode = mode;
	self.drag_direction = direction;
	// Anchor in desktop coordinates, so moving the window does not change it.
	self.drag_anchor = { x + wx, y + wy };
	self.drag_rect = { wx, wy, s[0], s[1] };
}

<* The window rect (x, y, w, h) after the pointer moved by (dx, dy) during a drag. *>
fn int[<4>] drag_result(DragMode mode, ResizeDirection dir, int[<4>] start, int dx, int dy, int min_w = 1, int min_h = 1)
{
	int[<4>] r = start;
	if (mode == MOVE) return start + { dx, dy, 0, 0 };
	if (mode != RESIZE) return r;
	bool west = dir == WEST || dir == NORTH_WEST || dir == SOUTH_WEST;
	bool east = dir == EAST || dir == NORTH_EAST || dir == SOUTH_EAST;
	bool north = dir == NORTH || dir == NORTH_WEST || dir == NORTH_EAST;
	bool south = dir == SOUTH || dir == SOUTH_WEST || dir == SOUTH_EAST;
	if (east) r[2] = math::max(start[2] + dx, min_w);
	if (south) r[3] = math::max(start[3] + dy, min_h);
	if (west)
	{
		r[2] = math::max(start[2] - dx, min_w);
		r[0] = start[0] + start[2] - r[2];
	}
	if (north)
	{
		r[3] = math::max(start[3] - dy, min_h);
		r[1] = start[1] + start[3] - r[3];
	}
	return r;
}

<* Move or resize the window while a START_DRAG / BEGIN_RESIZE is active. *>
fn void Window.continue_drag(&self, double x, double y)
{
	if (glfw::getMouseButton(self.handle, glfw::MOUSE_BUTTON_LEFT) != (int)glfw::PRESS)
	{
		self.drag_mode = NONE;
		return;
	}
	CInt wx, wy;
	glfw::getWindowPos(self.handle, &wx, &wy);
	int dx = (int)(x + wx - self.drag_anchor[0]);
	int dy = (int)(y + wy - self.drag_anchor[1]);
	float s = self.screen_per_point();
	int min_w = math::max((int)(self.min_inner_size.x * s), 1);
	int min_h = math::max((int)(self.min_inner_size.y * s), 1);
	int[<4>] r = drag_result(self.drag_mode, self.drag_direction, self.drag_rect, dx, dy, min_w, min_h);
	if (r[0] != wx || r[1] != wy) glfw::setWindowPos(self.handle, r[0], r[1]);
	int[<2>] cur = self.screen_size();
	if (r.zw != cur) glfw::setWindowSize(self.handle, r[2], r[3]);
}

// ---- OpenGL context

<* Make this window's GL context current on the calling thread. *>
fn void Window.make_current(&self)
{
	if (self.handle && self.has_gl_context) glfw::makeContextCurrent(self.handle);
}

<* Present the back buffer. *>
fn void Window.swap_buffers(&self)
{
	if (self.handle && self.has_gl_context) glfw::swapBuffers(self.handle);
}

<* 1 = vsync, 0 = present immediately (applies to the current context). *>
fn void Window.set_swap_interval(&self, int interval)
{
	if (self.handle && self.has_gl_context) glfw::swapInterval(interval);
}

<* The GL version this window's context was requested with. *>
fn GlContextVersion Window.gl_context_version(&self) => self.context_version;

// ---- Vulkan

<*
 glfwCreateWindowSurface, declared with raw handles so egui_glfw does not need the vendor
 `vulkan` module (the vendor glfw binding only declares it with `-D GLFW_INCLUDE_VULKAN`).
*>
extern fn CInt glfw_create_window_surface(uptr instance, glfw::GlfwWindow* window, void* allocator, uptr* surface) @cname("glfwCreateWindowSurface") @local;

<* True if GLFW found a Vulkan loader and an ICD (glfwVulkanSupported). *>
fn bool vulkan_supported() => glfw::vulkanSupported() != 0;

extern fn void glfw_init_vulkan_loader(void* get_instance_proc_addr) @cname("glfwInitVulkanLoader") @local;

<*
 Make GLFW use an already loaded Vulkan loader (glfwInitVulkanLoader) instead of opening one
 itself. Pass the address of the linked `vkGetInstanceProcAddr`; call it before the first
 Window.init (it is ignored while GLFW is initialised). On macOS GLFW otherwise dlopens
 "libvulkan.1.dylib" by name, which only succeeds when the loader is on the default search path.
*>
fn void set_vulkan_loader(void* get_instance_proc_addr) => glfw_init_vulkan_loader(get_instance_proc_addr);

<*
 The instance extensions a Vulkan instance needs to present to GLFW windows
 (glfwGetRequiredInstanceExtensions). Owned by GLFW; empty if Vulkan is unavailable.
 GLFW must be initialised (create a Window first).
*>
fn ZString[] required_instance_extensions()
{
	ulong count;  // the vendor binding declares the C uint32_t* as ulong*: zero-initialised, little-endian safe
	ZString* names = glfw::getRequiredInstanceExtensions(&count);
	if (!names) return {};
	return names[:(uint)count];
}

<*
 Create a VkSurfaceKHR for this window (glfwCreateWindowSurface). `instance` is a VkInstance
 (vk::VkInstance is a uptr in the vendor vulkan binding); returns the VkSurfaceKHR handle.
 Create the window with `.no_client_api = true` when presenting with Vulkan.
 @return? VULKAN_SURFACE_FAILED
*>
fn uptr? Window.create_vulkan_surface(&self, uptr instance)
{
	if (!self.handle) return VULKAN_SURFACE_FAILED~;
	uptr surface;
	if (glfw_create_window_surface(instance, self.handle, null, &surface) != 0) return VULKAN_SURFACE_FAILED~;
	return surface;
}

<*
 Window.native_handle(): the platform window behind a GLFW window, for renderers that create
 their own surface (egui_wgpu, egui_vulkan without `create_vulkan_surface`). Uses GLFW's native
 access functions (glfwGetWin32Window, glfwGetX11Display/glfwGetX11Window), which the vendor
 binding does not declare. On macOS (and Wayland) the handle is empty (`is_valid()` false).
*>
module egui_glfw @feat(EGUI_GLFW & WIN32);
import raw_window_handle, glfw;

extern fn void* glfw_get_win32_window(glfw::GlfwWindow* window) @cname("glfwGetWin32Window") @local;
extern fn void* get_module_handle_w(void* name) @cname("GetModuleHandleW") @local;

<* The HWND + HINSTANCE of the window. *>
fn NativeWindowHandle Window.native_handle(&self) @dynamic
{
	if (!self.handle) return {};
	return raw_window_handle::win32_window_handle(get_module_handle_w(null), glfw_get_win32_window(self.handle));
}

module egui_glfw @feat(EGUI_GLFW & LINUX);
import raw_window_handle, glfw;

extern fn void* glfw_get_x11_display() @cname("glfwGetX11Display") @local;
extern fn ulong glfw_get_x11_window(glfw::GlfwWindow* window) @cname("glfwGetX11Window") @local;

<* The X11 Display* + Window of the window (empty under a native Wayland GLFW). *>
fn NativeWindowHandle Window.native_handle(&self) @dynamic
{
	if (!self.handle || is_wayland()) return {};
	void* display = glfw_get_x11_display();
	ulong window = glfw_get_x11_window(self.handle);
	if (!display || !window) return {};
	return raw_window_handle::xlib_window_handle(display, window);
}

module egui_glfw @feat(EGUI_GLFW & !WASM & !WIN32 & !LINUX);
import raw_window_handle;

<* Not available on this platform (no CAMetalLayer access through GLFW): an empty handle. *>
fn NativeWindowHandle Window.native_handle(&self) @dynamic => {};

// The vendor glfw manifest links nothing on macOS either. @link only takes effect when a symbol
// of its section is used, so init_glfw calls link_macos_libraries. Links libglfw.a (found in the
// vendor glfw.c3l/macos-aarch64 folder) and the frameworks it references: NS* -> Cocoa,
// CG* -> CoreGraphics, IOHID* / IOService* -> IOKit, CF* -> CoreFoundation, UCKeyTranslate ->
// Carbon, objc_* -> libobjc; QuartzCore / CoreVideo as GLFW's own build lists them.
module egui_glfw @feat(EGUI_GLFW & MACOS) @link("glfw", "Cocoa.framework", "IOKit.framework", "CoreFoundation.framework",
	"CoreGraphics.framework", "Carbon.framework", "QuartzCore.framework", "CoreVideo.framework", "objc");

<* Does nothing; calling it makes the compiler link libglfw.a and its macOS frameworks. *>
fn void link_macos_libraries() @private {}

<* Declares the EGUI_GLFW feature (`-D EGUI_GLFW` or `"features": ["EGUI_GLFW"]` enables egui_glfw). *>
module egui_glfw_feature;
$featdef EGUI_GLFW;

