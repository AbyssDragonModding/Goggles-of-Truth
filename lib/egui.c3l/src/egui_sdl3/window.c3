<*
 egui_sdl3 - a window + input backend over SDL3 (the C3 analogue of the `egui-sdl2` /
 `egui_sdl3_platform` community integrations, in the role of winit + egui-winit). Built on the
 vendor `sdl3` library (vendor/sdl3.c3l: static SDL3.lib / libSDL3.a); compiled only with the
 `EGUI_SDL3` feature (`"features": ["EGUI_SDL3"]` in project.json, or `-D EGUI_SDL3`) and the
 `sdl3` library added to the project.

 The public API matches egui_win32 / egui_x11 / egui_cocoa / egui_glfw: `Window` implements
 `egui_winit::WinitWindow` (+ `ClipboardBackend`, with images as image/bmp) and `State` is `egui_winit::State`.
 So an integration can alias any of them, plus:
 * OpenGL (`graphics = OPENGL`): `make_current`, `swap_buffers`, `set_swap_interval`,
   `get_proc_address` - for egui_glow.
 * Vulkan (`graphics = VULKAN`): `required_instance_extensions`, `create_vulkan_surface`.
 * `native_handle()` (raw_window_handle::NativeWindowHandle: HWND, Xlib window or CAMetalLayer).

 ```
 Window window;
 window.init({ .title = "app", .inner_size = { 800, 600 }, .resizable = true, .visible = true,
               .decorations = true, .graphics = OPENGL })!;
 defer window.destroy();
 egui_glow::Painter painter;
 painter.init(&egui_sdl3::get_proc_address)!;
 State state;
 state.init(&window, painter.max_texture_side());
 defer state.free();
 while (window.pump_events(timeout))
 {
     RawInput raw = state.take_egui_input(&window);
     // ... run egui, painter.clear(...), painter.paint_and_update_textures(...) ...
     window.swap_buffers();
     raw.free(state.allocator);
     state.handle_platform_output(&window, &full_output.platform_output);
 }
 ```

 Coordinates: SDL window coordinates are points on macOS and pixels on Windows / X11; the
 window is created with SDL_WINDOW_HIGH_PIXEL_DENSITY and egui's pixels_per_point is
 SDL_GetWindowDisplayScale, so egui gets the right scale everywhere.

 Live resize: Windows and macOS block `pump_events` while the user drags the border. Register
 `set_redraw_callback`: it is called from an SDL event watch on live-resize expose events.

 START_DRAG / BEGIN_RESIZE: SDL3 has no "move the window with the pointer now" call, so the drag
 is emulated from the global mouse position until the primary button is released (like egui_glfw).
*>
// The vendor sdl3 manifest links SDL3 on macOS but not the frameworks the static libSDL3.a
// (vendor sdl3.c3l/macos-aarch64) references; the list matches its undefined symbols (AppKit,
// IOKit/HID, CoreAudio/AudioToolbox, AVFoundation/CoreMedia/CoreVideo camera, GameController,
// CoreHaptics, ForceFeedback, Carbon TIS*, Metal/QuartzCore, UniformTypeIdentifiers).
module egui_sdl3 @feat(EGUI_SDL3) @link(env::DARWIN, "Cocoa.framework", "IOKit.framework", "CoreFoundation.framework",
	"CoreGraphics.framework", "CoreVideo.framework", "CoreAudio.framework", "AudioToolbox.framework", "AVFoundation.framework",
	"CoreMedia.framework", "CoreHaptics.framework", "GameController.framework", "ForceFeedback.framework", "Carbon.framework",
	"Metal.framework", "QuartzCore.framework", "UniformTypeIdentifiers.framework", "objc");
import egui, emath, egui_winit, sdl3, sdl3::sdlgl, egui_sdl3::ffi, std::io, std::math @norecurse;

<* The input state: egui_winit's State, fed with the WindowEvents `handle_event` makes from SDL events. *>
alias State = egui_winit::State;

<* Faults of window creation. *>
excuse SDL_INIT_FAILED, WINDOW_CREATION_FAILED, GL_CONTEXT_FAILED, TOO_MANY_WINDOWS;
<* Fault of `create_vulkan_surface`. *>
excuse VULKAN_SURFACE_FAILED;

<* Called during live resize to paint a frame (see the module docs). *>
alias RedrawFn = fn void(Window* window, void* user_data);

<* Which graphics API the window is prepared for. *>
enum Graphics : char
{
	NONE,    // no API flag (use native_handle(), e.g. for egui_vulkan's own surface code)
	OPENGL,  // SDL_WINDOW_OPENGL + a GL context (made current); see make_current/swap_buffers
	VULKAN,  // SDL_WINDOW_VULKAN; see required_instance_extensions/create_vulkan_surface
}

<* How to create a Window. Sizes are logical points (multiplied by the monitor scale). *>
struct WindowOptions
{
	String title;
	Vec2 inner_size;      // client area, points
	Vec2 min_inner_size;  // points; zero = no minimum
	bool resizable;
	bool visible;         // show immediately (otherwise call `show()`)
	<* false: no native title bar or border (the app draws its own, see eframe::custom_window_frame). *>
	bool decorations;
	<* Ask for a window the compositor blends using the alpha the renderer writes (SDL_WINDOW_TRANSPARENT). *>
	bool transparent;
	<* The graphics API to prepare the window for. *>
	Graphics graphics;
	<* OpenGL: multisample anti-aliasing samples, 0 = off (eframe's NativeOptions.multisampling). *>
	ushort gl_samples;
	<* OpenGL: depth buffer bits, 0 = none (eframe's NativeOptions.depth_buffer). *>
	char gl_depth_bits;
	<* OpenGL: stencil buffer bits, 0 = none (eframe's NativeOptions.stencil_buffer). *>
	char gl_stencil_bits;
	<*
	 OpenGL: create no context but draw with this window's (e.g. the root viewport's window for a child viewport), so
	 one egui_glow Painter with all its GL objects serves both windows. Implies `graphics = OPENGL`; the window gets
	 the owner's pixel format (its context version, and this options' gl_* bits, which should match the owner's).
	 `make_current` binds the shared context to this window (SDL_GL_MakeCurrent), `destroy` leaves it alone.
	 The owner must outlive the windows that borrow its context: destroy the borrowers first.
	 null = a context of its own.
	*>
	Window* share_gl_context;
}

<* The default WindowOptions. *>
const WindowOptions DEFAULT_WINDOW_OPTIONS = { "egui", { 800, 600 }, { 0, 0 }, true, true, true, false, NONE, 0, 0, 0, null };

<* What a pointer drag started by START_DRAG / BEGIN_RESIZE does to the window. *>
enum DragMode : char
{
	NONE,
	MOVE,
	RESIZE,
}

<* The OpenGL context version a window got. *>
struct GlContextVersion
{
	int major;
	int minor;
	bool core;
}

<* OpenGL context versions to try, best first. *>
const GlContextVersion[*] CONTEXT_ATTEMPTS = { { 3, 3, true }, { 3, 2, true }, { 3, 0, false }, { 2, 1, false } };

<* The most windows that can exist at once (events are routed through a small table). *>
const int MAX_WINDOWS = 16;

<*
 An SDL window (optionally with an OpenGL context). The struct must not move after `init`
 (its address is registered for event routing and the event watch).
*>
struct Window (WinitWindow, ClipboardBackend)
{
	SdlWindow* handle;
	SdlWindowID id;
	Graphics graphics;
	SdlGLContext gl_context;
	GlContextVersion context_version;
	void* metal_view;       // created by native_handle() on macOS
	bool close_requested;   // close button / request_close()
	bool destroyed;
	bool repaint_requested; // set by expose/resize events, cleared by take_repaint_request()
	bool minimized;
	bool decorations;
	Vec2 min_inner_size;    // points
	State* state;           // attached input state (State.init does this)
	DragMode drag_mode;     // emulated native move/resize
	ResizeDirection drag_direction;
	float[<2>] drag_anchor; // global mouse position at the start of the drag
	int[<4>] drag_rect;     // window x, y, w, h at the start of the drag (window coordinates)
	RedrawFn redraw_fn;
	void* redraw_user_data;
	bool in_redraw;          // inside redraw_fn (no re-entry)
	Vec2 max_inner_size;     // points; zero = no maximum
	String title_;           // the title, allocated with `allocator`
	<* Allocates the window's own copies (the title, clipboard images); given to `init`. *>
	Allocator allocator;
	ModifiersState modifiers; // of the latest key event
	CursorIcon cursor_icon;  // shown while the pointer is over the window
	bool cursor_visible;     // false: hidden (CursorIcon.NONE / CURSOR_VISIBLE)
	SdlCursor*[CursorIcon::values.len] cursors; // system cursors, created on first use
	SdlCursor* custom_cursor; // from set_custom_cursor
	bool text_input_active;  // SDL_StartTextInput was called
	bool screen_keyboard;    // the platform has an on-screen keyboard: text input only while egui wants the IME
	bool ime_composing;      // a TEXT_EDITING preedit is shown
	SdlFingerID touch_finger; // unused, kept for layout compatibility
	Window* gl_context_owner; // WindowOptions.share_gl_context: the window whose context `gl_context` is (not owned); null = own
	int gl_context_borrowers; // windows using this window's context (they must be destroyed first)
}

int g_init_count @private;
uint g_wake_event @local;
Window*[MAX_WINDOWS] g_windows @local;

<*
 Initialise SDL's video subsystem (reference counted: every Window holds one reference, so windows can be created and
 destroyed in any order; balanced by `release_sdl`).
*>
fn void? init_sdl()
{
	if (g_init_count++ > 0) return;
	// One window closing must not post SDL_EVENT_QUIT for the others; we handle close requests ourselves.
	sdl3::setHint((char*)SdlHints.QUIT_ON_LAST_WINDOW_CLOSE, "0");
	if (!sdl3::init({ .video = true, .events = true }))
	{
		g_init_count = 0;
		io::eprintfn("egui_sdl3: SDL_Init failed: %s", ((ZString)sdl3::getError()).str_view());
		return SDL_INIT_FAILED~;
	}
	g_wake_event = sdl3::registerEvents(1); // user event ids start over after SDL_Quit
}

<* Release one reference to SDL; quits SDL with the last. *>
fn void release_sdl()
{
	if (g_init_count <= 0) return;
	if (--g_init_count == 0) sdl3::quit();
}

<* SDL_GL_GetProcAddress, in egui_glow's GetProcAddressFn shape. *>
fn void* get_proc_address(ZString name) => (void*)sdlgl::getProcAddress(name);

<* The registered Window with this SDL window id, or null. *>
fn Window* window_from_id(SdlWindowID id)
{
	foreach (w : g_windows)
	{
		if (w && w.id == id) return w;
	}
	return null;
}

<*
 Create the window (and its GL context for `graphics = OPENGL`, made current; or, with `options.share_gl_context`, the
 owner's context made current on this window). `self` must stay at the same address until `destroy()`. Up to
 MAX_WINDOWS windows can exist at once; `pump_events` on any of them routes the events of all of them.
 The window's own copies (title, clipboard images) are allocated with `allocator`.
 @return? SDL_INIT_FAILED, WINDOW_CREATION_FAILED, TOO_MANY_WINDOWS
 @return? GL_CONTEXT_FAILED : "no GL context could be created, or `share_gl_context` has none"
*>
fn void? Window.init(&self, WindowOptions options = DEFAULT_WINDOW_OPTIONS, Allocator allocator = mem)
{
	Window* share = options.share_gl_context;
	if (share && !share.gl_context) return GL_CONTEXT_FAILED~;
	if (share) options.graphics = OPENGL;
	*self = { .allocator = allocator, .min_inner_size = options.min_inner_size, .graphics = options.graphics, .decorations = options.decorations,
	          .cursor_icon = DEFAULT, .cursor_visible = true };
	int slot = -1;
	foreach (i, w : g_windows)
	{
		if (!w)
		{
			slot = (int)i;
			break;
		}
	}
	if (slot < 0) return TOO_MANY_WINDOWS~;
	init_sdl()!;
	defer catch release_sdl();
	SdlWindowFlags flags = { .hidden = true, .high_pixel_density = true, .resizable = options.resizable,
	                         .borderless = !options.decorations, .transparent = options.transparent,
	                         .opengl = options.graphics == OPENGL, .vulkan = options.graphics == VULKAN };
	int w = math::max((int)options.inner_size.x, 1);
	int h = math::max((int)options.inner_size.y, 1);
	bool context_failed; // a window was created but none of the GL contexts
	@pool()
	{
		ZString title = options.title.zstr_tcopy();
		if (options.graphics == OPENGL)
		{
			// A borrowed context: only the owner's version is tried (the window must get a compatible pixel format).
			GlContextVersion[CONTEXT_ATTEMPTS.len] all = CONTEXT_ATTEMPTS;
			if (share) all[0] = share.context_version;
			foreach (attempt : all[:share ? 1 : all.len])
			{
				sdlgl::resetAttributes();
				sdlgl::setAttribute(CONTEXT_MAJOR_VERSION, attempt.major);
				sdlgl::setAttribute(CONTEXT_MINOR_VERSION, attempt.minor);
				sdlgl::setAttribute(CONTEXT_PROFILE_MASK, attempt.core ? (int)sdlgl::CONTEXT_PROFILE_CORE : 0);
				$if env::DARWIN:
					if (attempt.core) sdlgl::setAttribute(CONTEXT_FLAGS, 2); // SDL_GL_CONTEXT_FORWARD_COMPATIBLE_FLAG
				$endif
				sdlgl::setAttribute(DOUBLEBUFFER, 1);
				sdlgl::setAttribute(DEPTH_SIZE, options.gl_depth_bits);
				sdlgl::setAttribute(STENCIL_SIZE, options.gl_stencil_bits);
				sdlgl::setAttribute(MULTISAMPLEBUFFERS, options.gl_samples > 0 ? 1 : 0);
				sdlgl::setAttribute(MULTISAMPLESAMPLES, options.gl_samples);
				if (options.transparent) sdlgl::setAttribute(ALPHA_SIZE, 8);
				self.handle = sdl3::createWindow(title, w, h, flags);
				if (!self.handle)
				{
					context_failed = false;
					break;
				}
				if (share)
				{
					self.gl_context = share.gl_context;
					self.gl_context_owner = share;
					self.context_version = attempt;
					break;
				}
				self.gl_context = sdlgl::createContext(self.handle);
				if (self.gl_context)
				{
					self.context_version = attempt;
					break;
				}
				context_failed = true;
				sdl3::destroyWindow(self.handle);
				self.handle = null;
			}
		}
		else
		{
			self.handle = sdl3::createWindow(title, w, h, flags);
		}
	};
	if (!self.handle)
	{
		io::eprintfn("egui_sdl3: could not create the window: %s", ((ZString)sdl3::getError()).str_view());
		if (context_failed) return GL_CONTEXT_FAILED~;
		return WINDOW_CREATION_FAILED~;
	}
	self.id = sdl3::getWindowID(self.handle);
	self.title_ = options.title.copy(allocator);
	// SDL only sends TEXT_INPUT while text input is on: keep it on, except where it pops up a screen keyboard.
	self.screen_keyboard = sdl3::hasScreenKeyboardSupport();
	if (!self.screen_keyboard) self.set_text_input(true);
	g_windows[slot] = self;
	if (self.gl_context_owner) self.gl_context_owner.gl_context_borrowers++;
	if (self.gl_context) sdlgl::makeCurrent(self.handle, self.gl_context);
	sdl3::addEventWatch(&event_watch, self);
	// Now that the monitor scale is known, size the window in points.
	self.set_inner_size(options.inner_size);
	self.apply_size_limits();
	if (options.visible) self.show();
}

<*
 Destroy the window and its GL context (a borrowed context, WindowOptions.share_gl_context, is left to its owner)
 (idempotent). The other windows are not affected. The Window can be re-initialised afterwards.
 @require self.gl_context_borrowers == 0 : "destroy the windows that borrow this window's GL context first"
*>
fn void Window.destroy(&self)
{
	if (self.title_.ptr) self.title_.free(self.allocator);
	self.title_ = {};
	if (!self.handle) return;
	self.set_text_input(false);
	self.release_cursors();
	sdl3::removeEventWatch(&event_watch, self);
	foreach (&w : g_windows)
	{
		if (*w == self) *w = null;
	}
	if (self.metal_view) ffi::metal_destroy_view(self.metal_view);
	if (self.gl_context_owner)
	{
		// Unbind the borrowed context from this window before it goes (it stays alive for its owner).
		if (sdlgl::getCurrentWindow() == self.handle) sdlgl::makeCurrent(self.gl_context_owner.handle, self.gl_context);
		self.gl_context_owner.gl_context_borrowers--;
		self.gl_context_owner = null;
	}
	else if (self.gl_context)
	{
		sdlgl::destroyContext(self.gl_context);
	}
	sdl3::destroyWindow(self.handle);
	self.metal_view = null;
	self.gl_context = (SdlGLContext)null;
	self.handle = null;
	self.destroyed = true;
	release_sdl();
}

<* Show the window (winit's Window::set_visible). *>
fn void Window.show(&self)
{
	if (!self.handle) return;
	sdl3::showWindow(self.handle);
	self.repaint_requested = true;
}

<*
 Process every pending SDL event. If there were none, wait up to `timeout_seconds` for one
 (0 = don't wait, `double.inf` = wait forever) and process those. Events of other windows are
 routed to them. Returns false once the window was closed (close button, request_close) or destroyed.
*>
fn bool Window.pump_events(&self, double timeout_seconds = 0.0)
{
	if (!self.is_open()) return false;
	SdlEvent ev;
	bool got_any = false;
	while (sdl3::pollEvent(&ev))
	{
		got_any = true;
		dispatch_event(&ev);
	}
	if (!got_any && timeout_seconds > 0.0)
	{
		int ms = timeout_seconds >= 2.0e6 ? -1 : (int)(timeout_seconds * 1000.0 + 0.999);
		if (sdl3::waitEventTimeout(&ev, ms))
		{
			dispatch_event(&ev);
			while (sdl3::pollEvent(&ev)) dispatch_event(&ev);
		}
	}
	return self.is_open();
}

<* Route one SDL event to the Window it belongs to (QUIT goes to every window). *>
fn void dispatch_event(SdlEvent* ev)
{
	if (ev.type == QUIT)
	{
		foreach (w : g_windows) if (w) w.close_requested = true;
		return;
	}
	if ((uint)ev.type == g_wake_event) return;
	if (ev.type >= WINDOW_FIRST && ev.type <= WINDOW_LAST)
	{
		// Only to its own window: an event of a window that is gone (e.g. its WINDOW_DESTROYED) is dropped.
		Window* w = window_from_id(ev.window.windowID);
		if (w) w.handle_event(ev);
		return;
	}
	SdlWindow* sw = sdl3::getWindowFromEvent(ev);
	if (sw)
	{
		Window* w = window_from_id(sdl3::getWindowID(sw));
		if (w) w.handle_event(ev);
		return;
	}
	switch (ev.type)
	{
		case SYSTEM_THEME_CHANGED:
			// Not about one window: every window tells its State.
			foreach (w : g_windows) if (w) w.handle_event(ev);
			return;
		case KEY_DOWN:
		case KEY_UP:
		case TEXT_EDITING:
		case TEXT_INPUT:
		case MOUSE_MOTION:
		case MOUSE_BUTTON_DOWN:
		case MOUSE_BUTTON_UP:
		case MOUSE_WHEEL:
			// Input still queued for a window that was destroyed since: nobody else's.
			if (ev.window.windowID) return;
		default:
			break;
	}
	// Events without a window (e.g. a key while nothing has focus): give them to the first window.
	foreach (w : g_windows)
	{
		if (!w) continue;
		w.handle_event(ev);
		return;
	}
}

<* Send a WindowEvent to the attached State (if any). *>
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

<* An SDL window-coordinate position in physical pixels (SDL coordinates are points on macOS). *>
fn double[<2>] Window.to_pixels(&self, float x, float y)
{
	float d = self.pixel_density();
	return { (double)(x * d), (double)(y * d) };
}

<*
 Handle one event of this window: window state first, then the matching egui_winit WindowEvent goes to the attached
 State (what winit's event loop does for egui-winit).
*>
fn void Window.handle_event(&self, SdlEvent* ev)
{
	switch (ev.type)
	{
		case WINDOW_CLOSE_REQUESTED:
			self.close_requested = true;
			self.send(window_event::close_requested());
		case WINDOW_EXPOSED:
		case WINDOW_SHOWN:
		case WINDOW_ENTER_FULLSCREEN:
		case WINDOW_LEAVE_FULLSCREEN:
			self.repaint_requested = true;
		case WINDOW_RESIZED:
		case WINDOW_PIXEL_SIZE_CHANGED:
			self.repaint_requested = true;
			self.send(window_event::resized(self.inner_size()));
		case WINDOW_DISPLAY_SCALE_CHANGED:
			self.repaint_requested = true;
			self.send(window_event::scale_factor_changed(self.pixels_per_point()));
		case WINDOW_MOVED:
			self.send(window_event::moved(self.outer_position() ?? (int[<2>]){ ev.window.data1, ev.window.data2 }));
		case WINDOW_MINIMIZED:
			self.minimized = true;
		case WINDOW_RESTORED:
		case WINDOW_MAXIMIZED:
			self.minimized = false;
			self.repaint_requested = true;
		case WINDOW_OCCLUDED:
			self.send(window_event::occluded(true));
		case WINDOW_DESTROYED:
			self.destroyed = true;
			self.send(window_event::destroyed());
		case WINDOW_FOCUS_GAINED:
			self.sync_modifiers(modifiers_state_from_sdl(sdl3::getModState()));
			self.send(window_event::focused(true));
		case WINDOW_FOCUS_LOST:
			self.send(window_event::focused(false));
		case WINDOW_MOUSE_ENTER:
			self.apply_cursor();
			self.send(window_event::cursor_entered());
		case WINDOW_MOUSE_LEAVE:
			self.send(window_event::cursor_left());
		case SYSTEM_THEME_CHANGED:
			self.send(window_event::theme_changed(self.theme()));
		case MOUSE_MOTION:
			if (self.drag_mode != NONE) self.continue_drag();
			if (ev.motion.which == sdl3::TOUCH_MOUSEID) return; // sent as FINGER_* events
			self.send(window_event::cursor_moved(self.to_pixels(ev.motion.x, ev.motion.y)));
			// winit's DeviceEvent::MouseMotion (the only motion egui sees while the cursor is LOCKED: relative mode).
			if (self.state && (ev.motion.xrel != 0 || ev.motion.yrel != 0)) self.state.on_mouse_motion({ ev.motion.xrel, ev.motion.yrel });
		case MOUSE_BUTTON_DOWN:
		case MOUSE_BUTTON_UP:
			if (!ev.button.down && ev.button.button == 1) self.drag_mode = NONE;
			if (ev.button.which == sdl3::TOUCH_MOUSEID) return;
			self.send(window_event::cursor_moved(self.to_pixels(ev.button.x, ev.button.y)));
			self.send(window_event::mouse_input(ev.button.down ? PRESSED : RELEASED, sdl_button_to_mouse_button(ev.button.button), ev.button.button));
		case MOUSE_WHEEL:
			if (ev.wheel.which == sdl3::TOUCH_MOUSEID) return;
			// winit: +x scrolls the content right (SDL's -x); flipped (natural) deltas are undone.
			float sign = ev.wheel.direction == FLIPPED ? -1.0f : 1.0f;
			self.send(window_event::mouse_wheel_lines({ (double)(-ev.wheel.x * sign), (double)(ev.wheel.y * sign) }));
		case KEY_DOWN:
		case KEY_UP:
			self.on_key(&ev.key);
		case TEXT_EDITING:
			String text = ev.edit.text ? ((ZString)ev.edit.text).str_view() : "";
			if (!self.ime_composing)
			{
				if (!text.len) return;
				self.ime_composing = true;
				self.send(window_event::ime({ .kind = ENABLED }));
			}
			Ime ime = { .kind = PREEDIT, .text = text };
			if (ev.edit.start >= 0)
			{
				ime.has_cursor = true;
				ime.cursor = { (usz)ev.edit.start, (usz)(ev.edit.start + math::max(ev.edit.length, 0)) };
			}
			self.send(window_event::ime(ime));
		case TEXT_INPUT:
			if (!ev.text.text) return;
			String text = ((ZString)ev.text.text).str_view();
			if (self.ime_composing)
			{
				self.ime_composing = false;
				self.send(window_event::ime({ .kind = COMMIT, .text = text }));
				return;
			}
			self.send(window_event::keyboard_input(key_event::text_only(text)));
		case DROP_FILE:
			if (ev.drop.data) self.send(window_event::dropped_file(((ZString)ev.drop.data).str_view()));
		case FINGER_DOWN:
		case FINGER_MOTION:
		case FINGER_UP:
		case FINGER_CANCELED:
			SdlTouchFingerEvent* f = &ev.tfinger;
			uint[<2>] size = self.inner_size();
			egui_winit::TouchPhase phase;
			switch (f.type)
			{
				case FINGER_DOWN: phase = STARTED;
				case FINGER_MOTION: phase = MOVED;
				case FINGER_UP: phase = ENDED;
				default: phase = CANCELLED;
			}
			Touch touch = { .device_id = (ulong)f.touchID, .phase = phase, .id = (ulong)f.fingerID,
			                .location = { (double)f.x * size.x, (double)f.y * size.y } };
			if (f.pressure > 0) touch.force = { .kind = NORMALIZED, .force = f.pressure };
			self.send(window_event::touch(touch));
		default:
			break;
	}
}

<* SDL key event -> winit KeyEvent (logical key from the keycode, physical key from the scancode). *>
fn void Window.on_key(&self, SdlKeyboardEvent* e)
{
	self.sync_modifiers(modifiers_state_after_key(modifiers_state_from_sdl(e.mod), e.key, e.down));
	egui_winit::KeyEvent ev = { .physical_code = (uint)e.scancode, .state = e.down ? PRESSED : RELEASED, .repeat = e.repeat };
	if (try k = sdl_scancode_to_key(e.scancode))
	{
		ev.has_physical_key = true;
		ev.physical_key = k;
	}
	if (try k = sdl_key_to_key(e.key, e.scancode))
	{
		ev.has_logical_key = true;
		ev.logical_key = k;
	}
	if (ev.has_logical_key || ev.has_physical_key) self.send(window_event::keyboard_input(ev));
}

<* Start or stop SDL text input (TEXT_INPUT / TEXT_EDITING events, the IME, the screen keyboard). *>
fn void Window.set_text_input(&self, bool active)
{
	if (active == self.text_input_active || !self.handle) return;
	self.text_input_active = active;
	if (active)
	{
		sdl3::startTextInput(self.handle);
	}
	else
	{
		sdl3::stopTextInput(self.handle);
	}
}

<* Destroy the SDL cursors created so far. *>
fn void Window.release_cursors(&self)
{
	foreach (&c : self.cursors)
	{
		if (*c) sdl3::destroyCursor(*c);
		*c = null;
	}
	if (self.custom_cursor) sdl3::destroyCursor(self.custom_cursor);
	self.custom_cursor = null;
}

<* SDL event watch: paints from live-resize expose events while SDL is stuck in the OS's modal loop. *>
fn bool event_watch(void* user_data, SdlEvent* ev) @local
{
	Window* self = user_data;
	if (ev.type != WINDOW_EXPOSED || ev.window.windowID != self.id) return true;
	// data1 == 1: an expose sent from inside the live-resize loop (SDL 3.2+).
	if (ev.window.data1 != 1 || !self.redraw_fn || self.in_redraw || self.is_minimized()) return true;
	self.in_redraw = true;
	self.redraw_fn(self, self.redraw_user_data);
	self.in_redraw = false;
	return true;
}

<* Wake a `pump_events` that is waiting (safe to call from another thread). *>
fn void Window.wake(&self)
{
	if (!g_wake_event) return;
	SdlEvent ev;
	ev.user = { .type = g_wake_event, .windowID = self.id };
	sdl3::pushEvent(&ev);
}

<* True until the user (or `request_close`) closed the window. *>
fn bool Window.is_open(&self) => !self.close_requested && !self.destroyed && self.handle != null;
<* Ask the window to close: the next `pump_events` returns false. *>
fn void Window.request_close(&self) @dynamic { self.close_requested = true; }
<* Undo a close request (e.g. the app shows an "unsaved changes" dialog instead). *>
fn void Window.cancel_close(&self) { self.close_requested = false; }
<* The SDL window. *>
fn SdlWindow* Window.sdl_window(&self) => self.handle;

<* The window's SDL flags (all zero once destroyed). *>
fn SdlWindowFlags Window.flags(&self) => self.handle ? sdl3::getWindowFlags(self.handle) : {};

<* Size of the drawable area in physical pixels ({0, 0} while minimized). *>
fn sz[<2>] Window.inner_size_px(&self)
{
	if (!self.handle || self.is_minimized()) return { 0, 0 };
	int w, h;
	sdl3::getWindowSizeInPixels(self.handle, &w, &h);
	return { (sz)math::max(w, 0), (sz)math::max(h, 0) };
}

<* Size of the drawable area in logical points. *>
fn Vec2 Window.inner_size_points(&self)
{
	if (!self.handle) return { 0, 0 };
	int w, h;
	sdl3::getWindowSizeInPixels(self.handle, &w, &h);
	return (Vec2){ (float)w, (float)h } / self.pixels_per_point();
}

<* True while the window is minimized. *>
fn bool Window.is_minimized(&self) @dynamic => self.minimized || self.flags().minimized;
<* True while the window is maximized. *>
fn bool Window.is_maximized(&self) @dynamic => self.flags().maximized;
<* True while the window is fullscreen. *>
fn bool Window.is_fullscreen(&self) @dynamic => self.flags().fullscreen;
<* True while the native title bar and border are shown. *>
fn bool Window.is_decorated(&self) @dynamic => self.handle && !self.flags().borderless;

<* Physical pixels per logical point: SDL_GetWindowDisplayScale (pixel density x content scale). *>
fn float Window.pixels_per_point(&self)
{
	if (!self.handle) return 1.0f;
	float s = sdl3::getWindowDisplayScale(self.handle);
	return s > 0.0f ? s : 1.0f;
}

<* Pixels per SDL window coordinate (SDL_GetWindowPixelDensity: 2 on a Retina Mac, 1 elsewhere). *>
fn float Window.pixel_density(&self)
{
	if (!self.handle) return 1.0f;
	float d = sdl3::getWindowPixelDensity(self.handle);
	return d > 0.0f ? d : 1.0f;
}

<* SDL window coordinates per egui point. *>
fn float Window.coords_per_point(&self) => self.pixels_per_point() / self.pixel_density();

<* True while the window has keyboard focus. *>
fn bool Window.has_focus(&self) @dynamic => self.flags().input_focus;

<* Returns true (once) if SDL asked for a repaint (expose / resize) since the last call. *>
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
		sdl3::setWindowTitle(self.handle, title.zstr_tcopy());
	};
}

<* Resize the client area to `size` logical points. *>
fn void Window.set_inner_size(&self, Vec2 size)
{
	if (!self.handle) return;
	float s = self.coords_per_point();
	sdl3::setWindowSize(self.handle, math::max((int)(size.x * s + 0.5f), 1), math::max((int)(size.y * s + 0.5f), 1));
}

<* Apply `min_inner_size` / `max_inner_size` (points; zero = none) as SDL's window size limits. *>
fn void Window.apply_size_limits(&self)
{
	if (!self.handle) return;
	float s = self.coords_per_point();
	sdl3::setWindowMinimumSize(self.handle, (int)(self.min_inner_size.x * s + 0.5f), (int)(self.min_inner_size.y * s + 0.5f));
	sdl3::setWindowMaximumSize(self.handle, (int)(self.max_inner_size.x * s + 0.5f), (int)(self.max_inner_size.y * s + 0.5f));
}

<* Minimize or restore the window. *>
fn void Window.set_minimized(&self, bool minimized) @dynamic
{
	if (!self.handle) return;
	if (minimized)
	{
		sdl3::minimizeWindow(self.handle);
	}
	else
	{
		sdl3::restoreWindow(self.handle);
	}
}

<* Maximize or restore the window. *>
fn void Window.set_maximized(&self, bool maximized) @dynamic
{
	if (!self.handle) return;
	if (maximized)
	{
		sdl3::maximizeWindow(self.handle);
	}
	else
	{
		sdl3::restoreWindow(self.handle);
	}
}

<* Enter or leave (borderless desktop) fullscreen. *>
fn void Window.set_fullscreen_on(&self, bool fullscreen)
{
	if (self.handle) sdl3::setWindowFullscreen(self.handle, fullscreen);
}

<* Show or hide the native title bar and border. *>
fn void Window.set_decorations(&self, bool decorations) @dynamic
{
	if (!self.handle) return;
	self.decorations = decorations;
	sdl3::setWindowBordered(self.handle, decorations);
}

<* Bring the window to the front and give it keyboard focus. *>
fn void Window.focus(&self)
{
	if (self.handle) sdl3::raiseWindow(self.handle);
}

<*
 Called (with `user_data`) from live-resize expose events, i.e. while `pump_events` is stuck in
 the OS's modal resize loop. Pass null to remove.
 Lambdas work: `window.set_redraw_callback(fn (Window* w, void* app) { ((App*)app).frame(); }, &app);`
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

<*
 Start moving (MOVE) or resizing (RESIZE, from edge `direction`) the window with the pointer,
 until the primary button is released. Emulated from the global mouse position (SDL3 has no
 native begin-drag call); a maximized window is restored first when moved.
*>
fn void Window.begin_drag(&self, DragMode mode, ResizeDirection direction)
{
	if (!self.handle || mode == NONE) return;
	float gx, gy;
	if (!((uint)sdl3::getGlobalMouseState(&gx, &gy) & (uint)SdlMouseButtonFlags.LMASK)) return;
	int x, y, w, h;
	sdl3::getWindowPosition(self.handle, &x, &y);
	sdl3::getWindowSize(self.handle, &w, &h);
	self.drag_mode = mode;
	self.drag_direction = direction;
	self.drag_anchor = { gx, gy };
	self.drag_rect = { x, y, w, h };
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

<* Move or resize the window while a START_DRAG / BEGIN_RESIZE is active (called on mouse motion). *>
fn void Window.continue_drag(&self)
{
	float gx, gy;
	if (!((uint)sdl3::getGlobalMouseState(&gx, &gy) & (uint)SdlMouseButtonFlags.LMASK))
	{
		self.drag_mode = NONE;
		return;
	}
	int dx = (int)(gx - self.drag_anchor[0]);
	int dy = (int)(gy - self.drag_anchor[1]);
	// Global mouse coordinates are pixels on Windows/X11 and points on macOS, like window coordinates.
	float s = self.coords_per_point();
	int min_w = math::max((int)(self.min_inner_size.x * s), 1);
	int min_h = math::max((int)(self.min_inner_size.y * s), 1);
	int[<4>] r = drag_result(self.drag_mode, self.drag_direction, self.drag_rect, dx, dy, min_w, min_h);
	int x, y, w, h;
	sdl3::getWindowPosition(self.handle, &x, &y);
	sdl3::getWindowSize(self.handle, &w, &h);
	if (self.drag_mode == MOVE && self.is_maximized()) sdl3::restoreWindow(self.handle);
	if (r[0] != x || r[1] != y) sdl3::setWindowPosition(self.handle, r[0], r[1]);
	if (r[2] != w || r[3] != h) sdl3::setWindowSize(self.handle, r[2], r[3]);
}

// ---- OpenGL context (graphics = OPENGL)

<* Make this window's GL context (or the borrowed one, WindowOptions.share_gl_context) current on the calling thread, drawing to this window. *>
fn void Window.make_current(&self)
{
	if (self.handle && self.gl_context) sdlgl::makeCurrent(self.handle, self.gl_context);
}

<* Present the back buffer. *>
fn void Window.swap_buffers(&self)
{
	if (self.handle && self.gl_context) sdlgl::swapWindow(self.handle);
}

<* 1 = vsync, 0 = present immediately, -1 = adaptive (applies to the current context). *>
fn void Window.set_swap_interval(&self, int interval)
{
	if (self.gl_context && !sdlgl::setSwapInterval(interval) && interval < 0) sdlgl::setSwapInterval(1);
}

<* The GL version this window's context was requested with. *>
fn GlContextVersion Window.gl_context_version(&self) => self.context_version;

// ---- Vulkan (graphics = VULKAN)

<*
 The Vulkan instance extensions needed to create surfaces for SDL windows (owned by SDL; valid
 while SDL is initialised). Empty if Vulkan is not available.
*>
fn ZString[] Window.required_instance_extensions(&self)
{
	uint count;
	ZString* names = ffi::vulkan_get_instance_extensions(&count);
	if (!names) return {};
	return names[:count];
}

<* vkGetInstanceProcAddr of the Vulkan loader SDL loaded (null if none). *>
fn void* Window.vk_get_instance_proc_addr(&self) => ffi::vulkan_get_vk_get_instance_proc_addr();

<*
 Create a VkSurfaceKHR for this window. `instance` is the VkInstance (opaque), `allocator` an
 optional VkAllocationCallbacks*. Destroy it with `destroy_vulkan_surface` (or vkDestroySurfaceKHR).
 @return? VULKAN_SURFACE_FAILED
*>
fn ulong? Window.create_vulkan_surface(&self, void* instance, void* allocator = null)
{
	ulong surface;
	if (!self.handle || !ffi::vulkan_create_surface(self.handle, instance, allocator, &surface))
	{
		io::eprintfn("egui_sdl3: SDL_Vulkan_CreateSurface failed: %s", ((ZString)sdl3::getError()).str_view());
		return VULKAN_SURFACE_FAILED~;
	}
	return surface;
}

<* Destroy a surface made by `create_vulkan_surface`. *>
fn void destroy_vulkan_surface(void* instance, ulong surface, void* allocator = null)
{
	ffi::vulkan_destroy_surface(instance, surface, allocator);
}
