<*
 egui_gfx - a window and input backend over `std::gfx`, the C3 standard library's cross-platform window module (based
 on RGFW 2.0; Win32, X11, Wayland with `-D WAYLAND`, macOS and WASM). It needs no vendor library: std::gfx ships with
 the compiler. The module is compiled only when the project enables the `EGUI_GFX` feature. egui_gfx has no Rust
 counterpart; it plays the part of winit + egui-winit, like egui_glfw and egui_sdl3.

 The public API matches egui_glfw / egui_sdl3: `Window` implements egui_winit's `WinitWindow` and `ClipboardBackend`
 (window_api.c3) and turns std::gfx events (`GfxEvent`) into egui_winit `WindowEvent`s for the attached `State`
 (= `egui_winit::State`), which makes egui's `RawInput` and applies its `PlatformOutput`. Plus the renderer glue:
 Vulkan surfaces (`create_vulkan_surface`, `required_instance_extensions`), the OpenGL context (`make_current`,
 `swap_buffers`, `set_swap_interval`, `get_proc_address`) and a native handle for egui_wgpu.

 ```
 Window window;
 window.init({ .title = "app", .inner_size = { 800, 600 }, .resizable = true, .visible = true, .decorations = true,
               .graphics = OPENGL })!;
 defer window.destroy();
 egui_glow::Painter painter;
 painter.init(&egui_gfx::get_proc_address)!;
 State state;
 state.init(&window, painter.max_texture_side());
 while (window.pump_events(timeout))
 {
     RawInput raw = state.take_egui_input(&window);
     // ... run egui, painter.paint_and_update_textures(...) ...
     window.swap_buffers();
     raw.free(state.allocator);
     state.handle_platform_output(&window, &full_output.platform_output);
 }
 ```

 Limits of std::gfx (see docs/api_coverage.md, "egui_gfx"): one window per process (std::gfx keeps its windows by value
 in a growing list, so a second window can move the first), no IME events (committed IME text arrives as characters; the
 IME is placed and toggled through imm32 on Windows), no window-level-bottom, taskbar buttons, content protection,
 theme, resize increments, clipboard images, cursor hotspots or hovered-file paths. Moving and resizing a window by
 its egui-drawn frame (ViewportCommand START_DRAG / BEGIN_RESIZE) is emulated from the global cursor position, as in
 egui_glfw. Live resize: Windows blocks `pump_events` in its modal loop while the user drags a native border;
 register `set_redraw_callback` to keep painting from std::gfx's repaint callback.
*>
module egui_gfx @feat(EGUI_GFX & !WASM);
import egui, emath, egui_winit, std::gfx, std::io, std::time, std::math @norecurse;

<* Faults of window creation. *>
excuse GFX_INIT_FAILED, WINDOW_CREATION_FAILED, VULKAN_SURFACE_FAILED, TOO_MANY_WINDOWS;

<* The input state of a window: egui_winit's `State` (Rust: `egui_winit::State`). *>
alias State = egui_winit::State;

<* Called during live resize to paint a frame (see the module docs). *>
alias RedrawFn = fn void(Window* window, void* user_data);

<* What the window is prepared to be drawn with. *>
enum Graphics : char
{
	NONE,     // nothing: the renderer uses `native_handle` (egui_wgpu)
	OPENGL,   // an OpenGL context (WGL / GLX / NSOpenGL / EGL on Wayland), for egui_glow
	VULKAN,   // Vulkan through `create_vulkan_surface` (std::gfx loads the Vulkan loader), for egui_vulkan
}

<* How to create a Window. Sizes are logical points (multiplied by the monitor scale). *>
struct WindowOptions
{
	String title; // the window title (UTF-8)
	Vec2 inner_size; // client area, points
	Vec2 min_inner_size; // points; zero = no minimum
	bool resizable; // can the user resize the window
	bool visible; // show immediately (otherwise call `show()`)
	<* false: no native title bar or border (the app draws its own, see eframe::custom_frame). *>
	bool decorations;
	<* Ask for a framebuffer with alpha that the compositor blends with the desktop (GfxWindowFlags.transparent). *>
	bool transparent;
	<* What the window will be drawn with. *>
	Graphics graphics;
	<* OpenGL: multisample anti-aliasing samples, 0 = off (eframe's NativeOptions.multisampling). *>
	ushort gl_samples;
	<* OpenGL: depth buffer bits, 0 = none (eframe's NativeOptions.depth_buffer). *>
	char gl_depth_bits;
	<* OpenGL: stencil buffer bits, 0 = none (eframe's NativeOptions.stencil_buffer). *>
	char gl_stencil_bits;
}

<* The default WindowOptions. *>
const WindowOptions DEFAULT_WINDOW_OPTIONS = { "egui", { 800, 600 }, { 0, 0 }, true, true, true, false, NONE, 0, 0, 0 };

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
	bool core; // core profile (else compatibility)
}

<* OpenGL context versions to try, best first. *>
const GlContextVersion[*] CONTEXT_ATTEMPTS = { { 3, 3, true }, { 3, 2, true }, { 3, 0, false }, { 2, 1, false } };

<*
 A std::gfx window. The struct must not move after `init` (its address is the GfxWindow's user pointer, used to route
 events and the repaint callback).
*>
struct Window (WinitWindow, ClipboardBackend)
{
	GfxWindow* handle; // the std::gfx window (owned by std::gfx's window list)
	Graphics graphics; // what it was created for
	GlContextVersion context_version; // OPENGL: the context it got
	bool close_requested; // close button / request_close()
	bool destroyed; // destroy() was called
	bool repaint_requested; // set by resize / expose, cleared by take_repaint_request()
	bool fullscreen; // set_fullscreen(true) was called
	Vec2 min_inner_size; // points; zero = none
	Vec2 max_inner_size; // points; zero = none
	State* state; // attached input state (State.init does this)
	DragMode drag_mode; // emulated move/resize (std::gfx has no API for it)
	ResizeDirection drag_direction; // the edge of a RESIZE drag
	int[<2>] drag_anchor; // global cursor position at the start of the drag
	int[<4>] drag_rect; // window x, y, w, h at the start of the drag
	RedrawFn redraw_fn; // see set_redraw_callback
	void* redraw_user_data; // passed to redraw_fn
	String title_; // copy of the title (WinitWindow.title), allocated with `allocator`
	<* Allocates the window's own copies (the title); given to `init`. *>
	Allocator allocator;
	ModifiersState modifiers; // the modifier keys of the last key or button event
	CursorIcon cursor_icon; // the cursor shown (set_cursor)
	bool cursor_visible; // set_cursor_visible
	GfxMouse* custom_cursor; // set_custom_cursor
	bool hovering_files; // a DATA_DRAG ENTER was seen (HOVERED_FILE sent) and no EXIT / drop yet
	GfxDataDropNode* drop_root; // the drop list the DATA_DROP events seen so far belong to
	usz drops_seen; // how many of `drop_root`'s nodes were sent as DROPPED_FILE
	bool ime_allowed; // set_ime_allowed (Windows)
}

int g_init_count @local;

<*
 Initialise std::gfx (reference counted: every Window holds one reference).
 @return? GFX_INIT_FAILED
*>
fn void? init_gfx()
{
	if (g_init_count > 0)
	{
		g_init_count++;
		return;
	}
	if (catch err = gfx::init("egui_gfx"))
	{
		io::eprintfn("egui_gfx: std::gfx could not start: %s", err);
		return GFX_INIT_FAILED~;
	}
	g_init_count = 1;
}

<* Drop one reference; shuts std::gfx down when the last window is gone. *>
fn void release_gfx()
{
	if (g_init_count <= 0) return;
	if (--g_init_count > 0) return;
	close_native_display();
	gfx::unload_vulkan();
	gfx::finalize();
}

<* True while std::gfx is initialised (a Window exists). *>
fn bool gfx_initialized() => g_init_count > 0;

<* Resolve an OpenGL function of the current context (give this to egui_glow::Painter.init). *>
fn void* get_proc_address(ZString name) => gfx::get_opengl_proc(name);

<* The Window of a std::gfx window (its user pointer), or null. *>
fn Window* window_from(GfxWindow* w) @local => w ? (Window*)w.get_user_ptr() : null;

<*
 Create the window (hidden, then sized in points and shown if `options.visible`). With OPENGL its context is created
 and made current, with VULKAN std::gfx loads the Vulkan loader. `self` must stay at the same address until
 `destroy()`. std::gfx keeps one window per process here (see the module docs). The window's own copies (its title)
 are allocated with `allocator`.
 @return? GFX_INIT_FAILED, WINDOW_CREATION_FAILED, TOO_MANY_WINDOWS
*>
fn void? Window.init(&self, WindowOptions options = DEFAULT_WINDOW_OPTIONS, Allocator allocator = mem)
{
	if (g_init_count > 0) return TOO_MANY_WINDOWS~;
	*self = { .allocator = allocator, .min_inner_size = options.min_inner_size, .cursor_icon = DEFAULT, .cursor_visible = true,
	          .graphics = options.graphics };
	init_gfx()!;
	defer catch release_gfx();
	if (options.graphics == VULKAN)
	{
		if (catch err = gfx::load_vulkan())
		{
			io::eprintfn("egui_gfx: the Vulkan loader could not be loaded: %s", err);
			return WINDOW_CREATION_FAILED~;
		}
	}
	GfxWindowFlags flags = { .hide, .center, .allow_dnd, .focus_on_show };
	flags.no_border = !options.decorations;
	flags.no_resize = !options.resizable;
	flags.transparent = options.transparent;
	int w = math::max((int)options.inner_size.x, 1);
	int h = math::max((int)options.inner_size.y, 1);
	if (options.graphics == OPENGL)
	{
		flags.open_gl = true;
		defer gfx::reset_global_opengl_hints();
		foreach (attempt : CONTEXT_ATTEMPTS)
		{
			GfxGlHints hints = gfx::GLOBAL_HINTS;
			hints.major = attempt.major;
			hints.minor = attempt.minor;
			hints.profile = attempt.core ? (env::DARWIN ? FORWARD_COMPATIBILITY : CORE) : COMPATIBILITY;
			hints.samples = options.gl_samples;
			hints.depth = options.gl_depth_bits;
			hints.stencil = options.gl_stencil_bits;
			hints.rgba_size = { 8, 8, 8, options.transparent ? 8 : 0 };
			gfx::set_global_opengl_hints(&hints);
			if (try win = gfx::create_window(options.title, 0, 0, w, h, flags))
			{
				self.handle = win;
				self.context_version = attempt;
				break;
			}
		}
	}
	else
	{
		self.handle = gfx::create_window(options.title, 0, 0, w, h, flags) ?? null;
	}
	if (!self.handle) return WINDOW_CREATION_FAILED~;
	self.title_ = options.title.copy(allocator);
	self.handle.set_user_ptr(self);
	self.handle.set_repaint_callback(&on_gfx_repaint);
	if (options.graphics == OPENGL) gfx::set_current_opengl_window(self.handle);
	// Now that the monitor scale is known, size the window in points.
	self.set_inner_size(options.inner_size);
	self.apply_size_limits();
	self.handle.center_on_screen();
	if (options.visible) self.show();
}

<* std::gfx's repaint callback: remember the repaint and keep painting while the OS runs its own (modal) loop. *>
fn void on_gfx_repaint(GfxWindow* w, GfxRect rect) @local
{
	Window* self = window_from(w);
	if (!self) return;
	self.repaint_requested = true;
	if (!self.redraw_fn || !self.handle || self.handle.size.x <= 0 || self.handle.size.y <= 0) return;
	// Windows: only from inside its size/move loop, where `pump_events` is blocked and nobody else paints.
	// macOS: the callback runs inside the live-resize transaction: paint there.
	// X11 / Wayland have no modal loop: the expose is answered by the next frame.
	bool paint_here;
	$switch:
		$case env::WIN32: paint_here = w.src.modal_loop_depth > 0;
		$case env::DARWIN: paint_here = true;
		$default: paint_here = false;
	$endswitch
	if (!paint_here) return;
	// Deliver the queued resize first, without pumping the platform (not allowed from here).
	while (try ev = gfx::peep(w)) self.handle_event(&ev);
	self.redraw_fn(self, self.redraw_user_data);
}

<* Hand an event to the attached State (if any). *>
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

<*
 Translate one std::gfx event into egui_winit WindowEvents for the attached State and update the window's own state
 (close request, repaint request, drag). This is all of std::gfx -> egui input; `pump_events` calls it for every
 event, and tests call it with fake events.
*>
fn void Window.handle_event(&self, GfxEvent* ev)
{
	float s = self.framebuffer_scale();
	switch (ev.type)
	{
		case NONE:
		case MOUSE_RAW_MOTION:
		case MONITOR_CONNECTED:
		case MONITOR_DISCONNECTED:
			break;
		case KEY_PRESSED:
		case KEY_RELEASED:
			GfxKeyEvent* k = &ev.key;
			bool pressed = ev.type == KEY_PRESSED;
			self.sync_modifiers(modifiers_state_after_key(modifiers_state_from_gfx(k.mod), k.value, pressed));
			if (is_modifier_key(k.value)) break;
			egui_winit::KeyEvent kev = { .physical_code = (uint)(char)k.value, .state = pressed ? PRESSED : RELEASED, .repeat = k.repeat };
			if (try key = gfx_key_to_key(k.value))
			{
				kev.has_physical_key = true;
				kev.physical_key = key;
			}
			if (try key = gfx_logical_key(k.value))
			{
				kev.has_logical_key = true;
				kev.logical_key = key;
			}
			if (kev.has_logical_key || kev.has_physical_key) self.send(window_event::keyboard_input(kev));
		case KEY_CHAR:
			@pool()
			{
				if (try text = char32_to_string(tmem, (Char32)ev.key_char.value)) self.send(window_event::keyboard_input(key_event::text_only(text)));
			};
		case MOUSE_BUTTON_PRESSED:
		case MOUSE_BUTTON_RELEASED:
			bool pressed = ev.type == MOUSE_BUTTON_PRESSED;
			if (!pressed && ev.button.value == LEFT) self.drag_mode = NONE;
			self.send(window_event::mouse_input(pressed ? PRESSED : RELEASED, gfx_button_to_mouse_button(ev.button.value),
			                                    gfx_button_number(ev.button.value)));
		case MOUSE_SCROLL:
			// std::gfx: lines (wheel notches), +y = wheel away from the user = winit's positive y.
			Vec2 d = ev.delta.vector;
			self.send(window_event::mouse_wheel_lines({ d.x, d.y }));
		case MOUSE_MOTION:
			if (self.drag_mode != NONE)
			{
				self.continue_drag();
				break;
			}
			self.send(window_event::cursor_moved({ (double)ev.mouse.pos.x * s, (double)ev.mouse.pos.y * s }));
		case MOUSE_ENTER:
			self.apply_cursor();
			self.send(window_event::cursor_entered());
			self.send(window_event::cursor_moved({ (double)ev.mouse.pos.x * s, (double)ev.mouse.pos.y * s }));
		case MOUSE_LEAVE:
			self.send(window_event::cursor_left());
		case WINDOW_MOVED:
			self.send(window_event::moved((int[<2>])((Vec2)ev.update.bounds.origin * s)));
		case WINDOW_RESIZED:
			self.repaint_requested = true;
			int[<2>] size = ev.update.bounds.size;
			self.send(window_event::resized({ (uint)math::max((int)(size.x * s), 0), (uint)math::max((int)(size.y * s), 0) }));
		case WINDOW_FOCUS_IN:
		case WINDOW_FOCUS_OUT:
			bool focused = ev.type == WINDOW_FOCUS_IN;
			if (!focused)
			{
				self.modifiers = {};
				self.drag_mode = NONE;
			}
			self.send(window_event::focused(focused));
		case WINDOW_CLOSE:
			self.close_requested = true;
			self.send(window_event::close_requested());
		case WINDOW_MAXIMIZED:
		case WINDOW_MINIMIZED:
		case WINDOW_RESTORED:
			self.repaint_requested = true;
			self.send(window_event::redraw_requested());
		case SCALE_UPDATED:
			self.apply_size_limits();
			self.repaint_requested = true;
			self.send(window_event::scale_factor_changed(env::DARWIN ? (double)self.pixels_per_point() : (double)ev.scale.scale.x));
		case DATA_DRAG:
			switch (ev.drag.action)
			{
				case ENTER:
					if (self.hovering_files) break;
					self.hovering_files = true;
					// std::gfx does not say what is dragged before the drop: an unnamed hovered file.
					self.send(window_event::hovered_file(""));
				case EXIT:
					if (!self.hovering_files) break;
					self.hovering_files = false;
					self.send(window_event::hovered_file_cancelled());
				default:
					break;
			}
		case DATA_DROP:
			self.hovering_files = false;
			// Every DATA_DROP of one drop carries the whole list so far: send each node once.
			if (ev.drop.value != self.drop_root)
			{
				self.drop_root = ev.drop.value;
				self.drops_seen = 0;
			}
			usz i = 0;
			for (GfxDataDropNode* node = ev.drop.value; node; node = node.next, i++)
			{
				if (i < self.drops_seen) continue;
				self.drops_seen = i + 1;
				if (node.type == FILE || node.type == URL) self.send(window_event::dropped_file(drop_path(node.data)));
			}
	}
}

<* Destroy the window (and std::gfx with it; idempotent). The Window can be re-initialised afterwards. *>
fn void Window.destroy(&self)
{
	if (self.handle)
	{
		if (self.custom_cursor) self.custom_cursor.free_mouse();
		self.custom_cursor = null;
		self.handle.set_user_ptr(null);
		self.handle.set_repaint_callback(null);
		self.handle.destroy();
		self.handle = null;
		release_gfx();
	}
	if (self.title_.ptr) self.title_.free(self.allocator);
	self.title_ = {};
	self.destroyed = true;
}

<* Show the window. *>
fn void Window.show(&self)
{
	if (self.handle) self.handle.show();
}

<* Route every queued std::gfx event to its Window; returns how many there were. *>
fn usz dispatch_pending() @local
{
	usz n;
	while (try ev = gfx::poll())
	{
		n++;
		if (Window* w = window_from(ev.common.win)) w.handle_event(&ev);
	}
	return n;
}

<*
 Process every pending event. If there were none, wait up to `timeout_seconds` for one (0 = don't wait,
 `double.inf` = wait forever) and process those. Returns false once the window was closed (close button,
 request_close) or destroyed.
*>
fn bool Window.pump_events(&self, double timeout_seconds = 0.0)
{
	if (self.destroyed || !self.handle) return false;
	self.drop_root = null;
	usz n = dispatch_pending();
	// While a drag runs the pointer may leave the window (no motion events): follow the global cursor.
	if (self.drag_mode != NONE)
	{
		self.continue_drag();
		timeout_seconds = math::min(timeout_seconds, 0.008);
	}
	if (n == 0 && timeout_seconds > 0.0 && self.is_open())
	{
		Duration d = timeout_seconds >= 4.0e6 ? gfx::WAIT_FOREVER : time::from_float(timeout_seconds);
		if (try ev = gfx::wait(d))
		{
			if (Window* w = window_from(ev.common.win)) w.handle_event(&ev);
		}
		dispatch_pending();
	}
	if (self.handle && self.handle.should_close()) self.close_requested = true;
	return self.is_open();
}

<* Wake a `pump_events` that is waiting. *>
fn void Window.wake(&self)
{
	if (g_init_count > 0) gfx::wake();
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
	if (self.handle) self.handle.set_should_close(false);
}

<* The std::gfx window. *>
fn GfxWindow* Window.gfx_window(&self) => self.handle;

<* Window size in std::gfx screen coordinates (pixels on Windows and X11, points on macOS). *>
fn int[<2>] Window.screen_size(&self) => self.handle ? self.handle.get_size() : (int[<2>]){ 0, 0 };

<* Framebuffer pixels per screen coordinate (the backing scale on macOS, 1 on Windows / X11). *>
fn float Window.framebuffer_scale(&self)
{
	$if env::DARWIN:
		if (!self.handle) return 1.0f;
		if (try m = self.handle.find_monitor()) return m.pixel_ratio > 0 ? m.pixel_ratio : 1.0f;
	$endif
	return 1.0f;
}

<* Size of the framebuffer in physical pixels. *>
fn sz[<2>] Window.framebuffer_size(&self)
{
	int[<2>] s = self.screen_size();
	float f = self.framebuffer_scale();
	return { (sz)math::max((int)(s.x * f + 0.5f), 0), (sz)math::max((int)(s.y * f + 0.5f), 0) };
}

<* Framebuffer size in physical pixels ({0, 0} while minimized). *>
fn sz[<2>] Window.inner_size_px(&self) => self.is_minimized() ? (sz[<2>]){ 0, 0 } : self.framebuffer_size();

<* Client area size in logical points. *>
fn Vec2 Window.inner_size_points(&self) => (Vec2)self.framebuffer_size() / self.pixels_per_point();

<*
 Physical pixels per logical point: the content scale of the window's monitor (its DPI / 96 on Windows and X11, the
 backing scale on macOS); 1 without a window.
*>
fn float Window.pixels_per_point(&self)
{
	if (!self.handle) return 1.0f;
	GfxMonitor*? m = self.handle.find_monitor();
	if (catch m) return 1.0f;
	$if env::DARWIN:
		return m.pixel_ratio > 0 ? m.pixel_ratio : 1.0f;
	$else
		return m.scale.x > 0 ? m.scale.x : 1.0f;
	$endif
}

<* Screen coordinates per logical point. *>
fn float Window.screen_per_point(&self) => self.pixels_per_point() / self.framebuffer_scale();

<* True while the window is minimized. *>
fn bool Window.is_minimized(&self) @dynamic => self.handle && self.handle.is_minimized();

<* True while the window is maximized. *>
fn bool Window.is_maximized(&self) @dynamic => self.handle && self.handle.is_maximized();

<* True if the window has the native title bar and border. *>
fn bool Window.is_decorated(&self) @dynamic => self.handle && !self.handle.is_borderless();

<* True if the window has keyboard focus. *>
fn bool Window.has_focus(&self) @dynamic => self.handle && self.handle.has_focus();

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
	if (self.handle) self.handle.set_name(title);
}

<* Resize the client area to `size` logical points. *>
fn void Window.set_inner_size(&self, Vec2 size)
{
	if (!self.handle) return;
	float s = self.screen_per_point();
	self.handle.resize({ math::max((int)(size.x * s + 0.5f), 1), math::max((int)(size.y * s + 0.5f), 1) });
}

<* Apply the minimum and maximum size (points) to the std::gfx window. *>
fn void Window.apply_size_limits(&self)
{
	if (!self.handle) return;
	float s = self.screen_per_point();
	self.handle.set_min_size((int[<2>])(self.min_inner_size * s + 0.5f));
	self.handle.set_max_size((int[<2>])(self.max_inner_size * s + 0.5f));
}

<* Minimize or restore the window. *>
fn void Window.set_minimized(&self, bool minimized) @dynamic
{
	if (!self.handle) return;
	if (minimized)
	{
		self.handle.minimize();
	}
	else
	{
		self.handle.restore();
	}
}

<* Maximize or restore the window. *>
fn void Window.set_maximized(&self, bool maximized) @dynamic
{
	if (!self.handle) return;
	if (maximized)
	{
		self.handle.maximize();
	}
	else if (self.handle.is_maximized())
	{
		self.handle.restore();
	}
}

<*
 Called (with `user_data`) from std::gfx's repaint callback while the OS runs its own loop (Windows: a native
 border drag; macOS: a live resize). Pass null to remove.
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

<* Show or hide the native title bar and border. *>
fn void Window.set_decorations(&self, bool decorations) @dynamic
{
	if (self.handle) self.handle.set_border(decorations);
}

<* Bring the window to the front and give it keyboard focus. *>
fn void Window.focus(&self)
{
	if (self.handle) self.handle.focus();
}

// ---- Emulated window drag (START_DRAG / BEGIN_RESIZE)

<*
 Start moving (MOVE) or resizing (RESIZE, from edge `direction`) the window with the pointer, until the primary button
 is released. std::gfx has no "drag the window" call, so this follows the global cursor position (what egui_winit's
 drag_window / drag_resize_window do natively).
*>
fn void Window.begin_drag(&self, DragMode mode, ResizeDirection direction)
{
	if (!self.handle || mode == NONE) return;
	self.drag_mode = mode;
	self.drag_direction = direction;
	self.drag_anchor = gfx::get_global_mouse();
	int[<2>] o = self.handle.get_origin();
	int[<2>] s = self.screen_size();
	self.drag_rect = { o.x, o.y, s.x, s.y };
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

<* Move or resize the window while a START_DRAG / BEGIN_RESIZE is active; ends it once the primary button is up. *>
fn void Window.continue_drag(&self)
{
	if (!self.handle || self.drag_mode == NONE) return;
	if (!primary_button_down())
	{
		self.drag_mode = NONE;
		// The release may have happened outside the window: make sure egui sees it.
		self.send(window_event::mouse_input(RELEASED, LEFT, 0));
		return;
	}
	int[<2>] d = gfx::get_global_mouse() - self.drag_anchor;
	float s = self.screen_per_point();
	int min_w = math::max((int)(self.min_inner_size.x * s), 1);
	int min_h = math::max((int)(self.min_inner_size.y * s), 1);
	int[<4>] r = drag_result(self.drag_mode, self.drag_direction, self.drag_rect, d.x, d.y, min_w, min_h);
	if (r.xy != self.handle.get_origin()) self.handle.move(r.xy);
	if (r.zw != self.screen_size()) self.handle.resize(r.zw);
}

<* Is the primary mouse button held right now (Windows: asked from the OS, so a release outside the window counts)? *>
fn bool primary_button_down() @local
{
	$if env::WIN32:
		return (get_async_key_state(0x01 /* VK_LBUTTON */) & 0x8000) != 0;
	$else
		return gfx::is_mouse_down(LEFT);
	$endif
}

// ---- OpenGL context

<* Make this window's GL context current on the calling thread. *>
fn void Window.make_current(&self)
{
	if (self.handle && self.graphics == OPENGL) gfx::set_current_opengl_window(self.handle);
}

<* Present the back buffer. *>
fn void Window.swap_buffers(&self)
{
	if (self.handle && self.graphics == OPENGL) self.handle.swap_opengl_buffers();
}

<* 1 = vsync, 0 = present immediately (the context must be current). *>
fn void Window.set_swap_interval(&self, int interval)
{
	if (self.handle && self.graphics == OPENGL) (void)self.handle.set_opengl_swap_interval(interval);
}

<* The GL version this window's context was requested with. *>
fn GlContextVersion Window.gl_context_version(&self) => self.context_version;

// ---- Vulkan

ZString[4] g_vk_extensions @local;

<*
 The instance extensions a Vulkan instance needs to present to std::gfx windows (VK_KHR_surface plus the platform's
 surface extension). Static strings.
*>
fn ZString[] required_instance_extensions()
{
	String[] names = gfx::get_required_vulkan_extensions();
	usz n = math::min((usz)names.len, (usz)g_vk_extensions.len);
	for (usz i = 0; i < n; i++) g_vk_extensions[i] = (ZString)names[i].ptr; // string literals: NUL terminated
	return g_vk_extensions[:n];
}

<*
 Create a VkSurfaceKHR for this window (std::gfx `GfxWindow.create_vulkan_surface`). `instance` is a VkInstance
 (vk::VkInstance is a uptr in the vendor vulkan binding); returns the VkSurfaceKHR handle. Create the window with
 `.graphics = VULKAN`, so std::gfx has loaded the Vulkan loader.
 @return? VULKAN_SURFACE_FAILED
*>
fn ulong? Window.create_vulkan_surface(&self, uptr instance)
{
	if (!self.handle) return VULKAN_SURFACE_FAILED~;
	ulong? surface = self.handle.create_vulkan_surface((gfx::VkInstance)(void*)instance);
	if (catch err = surface)
	{
		io::eprintfn("egui_gfx: vulkan surface creation failed: %s", err);
		return VULKAN_SURFACE_FAILED~;
	}
	return surface;
}

<* Declares the EGUI_GFX feature (`-D EGUI_GFX` or `"features": ["EGUI_GFX"]` enables egui_gfx). *>
module egui_gfx_feature;
$featdef EGUI_GFX;
