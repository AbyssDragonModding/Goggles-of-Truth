<*
 egui_win32 - native Win32 integration for egui (the role of `winit`; the shared `egui-winit` part is egui_winit).

 * `Window` owns one top-level HWND: creation (per-monitor-v2 DPI aware), a non-blocking / timeout-blocking message
   pump, and everything egui_winit needs from a window (`egui_winit::WinitWindow`, window_api.c3) and from the
   clipboard (`egui_winit::ClipboardBackend`, clipboard.c3).
 * The window translates its messages into `egui_winit::WindowEvent`s and hands them to the attached
   `State` (= `egui_winit::State`), which turns them into egui input (`RawInput`) and applies egui's `PlatformOutput`.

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

 Live resize: while the user drags the border, Windows runs a modal loop inside DispatchMessage, so `pump_events`
 does not return until the drag ends. To keep painting, register `window.set_redraw_callback(fn, user_data)`: it is
 called from WM_PAINT and from a ~60 Hz timer while sizing/moving; it should run one complete frame (take input, run
 egui, paint). Without a callback the window simply shows the last presented frame stretched, and WM_ERASEBKGND is
 suppressed so nothing flashes white.
*>
module egui_win32 @feat(WIN32);
import egui, emath, egui_winit, raw_window_handle, egui_win32::ffi, std::io;

<* Faults of window creation. *>
excuse CLASS_REGISTRATION_FAILED, WINDOW_CREATION_FAILED;

<* The input state of a window: egui_winit's `State` (Rust: `egui_winit::State`). *>
alias State = egui_winit::State;

<* Called during live resize/move to paint a frame (see the module docs). *>
alias RedrawFn = fn void(Window* window, void* user_data);

<* How to create a Window. Sizes are logical points (multiplied by the monitor scale). *>
struct WindowOptions
{
	String title; // the window title (UTF-8)
	Vec2 inner_size; // client area, points
	Vec2 min_inner_size; // points; zero = no minimum
	bool resizable; // can the user resize the window
	bool visible; // show immediately (otherwise call `show()`)
	<*
	 false: no native title bar or border (the app draws its own, see eframe::custom_window_frame).
	 The window keeps WS_THICKFRAME/WS_CAPTION styles with an empty non-client area, so aero
	 snap, the minimize/maximize animations and Windows 11's rounded corners still work.
	*>
	bool decorations;
	<*
	 Let DWM blend the window with what is behind it using the alpha the renderer writes
	 (DwmEnableBlurBehindWindow with an empty region, like winit). Only has a visible effect
	 if the swapchain is non-opaque too (egui_vulkan PainterOptions.transparent).
	*>
	bool transparent;
}

<* The default WindowOptions. *>
const WindowOptions DEFAULT_WINDOW_OPTIONS = { "egui", { 800, 600 }, { 0, 0 }, true, true, true, false };

<*
 A native top-level window. The struct must not move after `init` (its address is stored in
 the HWND's GWLP_USERDATA so the window procedure can reach it).
*>
struct Window (WinitWindow, ClipboardBackend)
{
	ffi::Hwnd handle; // HWND
	ffi::Handle instance; // HINSTANCE
	uint style; // the window style (WS_*) while not fullscreen
	uint dpi; // the DPI of the window's monitor
	sz[<2>] size_px; // client size in physical pixels
	bool minimized; // WM_SIZE said SIZE_MINIMIZED
	bool close_requested; // the user pressed the close button / alt+F4, or request_close()
	bool destroyed; // the HWND is gone
	bool in_size_move; // inside Windows' modal move/size loop
	bool repaint_requested; // set by WM_PAINT, cleared by take_repaint_request()
	bool decorations; // native title bar + border (WindowOptions.decorations)
	bool native_drag; // START_DRAG/BEGIN_RESIZE posted: synthesize the lost button release
	Vec2 min_inner_size; // points; zero = none
	Vec2 max_inner_size; // points; zero = none
	State* state; // attached input state (State.init does this)
	RedrawFn redraw_fn; // see set_redraw_callback
	void* redraw_user_data; // passed to redraw_fn
	String title_; // heap copy of the title (WinitWindow.title)
	bool focused; // has keyboard focus (WM_SETFOCUS / WM_KILLFOCUS)
	bool pointer_in_window; // the pointer is over the client area
	bool tracking_leave; // TrackMouseEvent(TME_LEAVE) armed
	uint buttons_down; // bit per egui_winit::MouseButton, for SetCapture/ReleaseCapture
	Utf16Decoder utf16; // reassembles WM_CHAR surrogate pairs
	CursorIcon cursor; // the cursor shown over the client area (set_cursor)
	bool cursor_visible; // set_cursor_visible
	ffi::Handle custom_cursor; // set_custom_cursor (HCURSOR), destroyed with the window
	bool use_custom_cursor; // show `custom_cursor` rather than `cursor`
	CursorGrab cursor_grab; // set_cursor_grab
	bool resizable; // set_resizable
	WindowButtons enabled_buttons; // set_enabled_buttons
	bool fullscreen; // borderless fullscreen (set_fullscreen)
	ffi::WindowPlacement restore_placement; // where to go back to when leaving fullscreen
	bool pending_maximize; // maximize once shown (maximizing shows a hidden window)
	WindowLevel level; // set_window_level
	ffi::Handle icon_big; // set_window_icon (HICON), destroyed with the window
	ffi::Handle icon_small; // set_window_icon (HICON), destroyed with the window
	bool ime_allowed; // set_ime_allowed
	SystemTheme theme_; // set_theme (SYSTEM_DEFAULT: follow the system)
	DropTarget* drop_target; // the OLE drop target (drop_target.c3); null = WM_DROPFILES or no drag and drop
	bool ole_initialized; // OleInitialize succeeded for this window (balanced in destroy)
	ffi::Point lock_pos; // CursorGrab LOCKED: where the cursor stays (screen pixels)
	uint[<2>] resize_increments; // set_resize_increments (physical pixels; zero = none)
	AccessKitWin32* accesskit; // init_accesskit (accesskit.c3); null = no UI Automation tree
}

<* Timer that keeps frames coming while Windows runs its modal move/size loop. *>
const uptr SIZE_MOVE_TIMER_ID = 0xE6;
const Char16[*] CLASS_NAME = { 'e', 'g', 'u', 'i', '_', 'w', 'i', 'n', '3', '2', 0 };

bool g_class_registered @local;
bool g_dpi_awareness_set @local;

bool g_dpi_aware @local = true;

<*
 Hook for the messages of the event loop: called with each `MSG*` that `pump_events` takes from the queue, before
 it is translated and dispatched; return true to drop the message. Rust winit: the callback of
 `EventLoopBuilderExtWindows::with_msg_hook`.
*>
alias MsgHookFn = fn bool(void* msg, void* user);

MsgHookFn g_msg_hook @local;
void* g_msg_hook_user @local;

<*
 Whether the process is made DPI aware when the first window is created (default true). Call it before. Rust winit:
 `EventLoopBuilderExtWindows::with_dpi_aware`; false leaves the awareness to the application manifest.
*>
fn void set_dpi_aware(bool dpi_aware) => g_dpi_aware = dpi_aware;

<* Install (or with null remove) the message hook of `pump_events` (Rust winit: `with_msg_hook`). *>
fn void set_msg_hook(MsgHookFn hook, void* user = null)
{
	g_msg_hook = hook;
	g_msg_hook_user = user;
}

<* Make the process per-monitor-v2 DPI aware (falls back to system DPI awareness). Called by Window.init. *>
fn void enable_dpi_awareness()
{
	if (g_dpi_awareness_set || !g_dpi_aware) return;
	g_dpi_awareness_set = true;
	if (!ffi::set_process_dpi_awareness_context(ffi::DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)) ffi::set_process_dpi_aware();
}

<* Register the window class (once per process). *>
fn void? register_class(ffi::Handle hinstance) @local
{
	if (g_class_registered) return;
	ffi::WndClassExW wc = {
		.cb_size = ffi::WndClassExW::size,
		.style = ffi::CS_HREDRAW | ffi::CS_VREDRAW | ffi::CS_OWNDC,
		.wnd_proc = &wnd_proc,
		.instance = hinstance,
		.cursor = ffi::load_cursor_w(null, ffi::make_int_resource(ffi::IDC_ARROW)),
		.class_name = &CLASS_NAME,
	};
	if (!ffi::register_class_ex_w(&wc)) return CLASS_REGISTRATION_FAILED~;
	g_class_registered = true;
}

<*
 Create the window. `self` must stay at the same address until `destroy()`.
 @return? CLASS_REGISTRATION_FAILED, WINDOW_CREATION_FAILED
 @return? string::INVALID_UTF8 : "if the title is not valid UTF-8"
*>
fn void? Window.init(&self, WindowOptions options = DEFAULT_WINDOW_OPTIONS)
{
	enable_dpi_awareness();
	*self = { .instance = ffi::get_module_handle_w(null), .min_inner_size = options.min_inner_size, .dpi = ffi::USER_DEFAULT_SCREEN_DPI,
	          .decorations = options.decorations, .cursor = DEFAULT, .cursor_visible = true, .resizable = options.resizable,
	          .enabled_buttons = egui_winit::WINDOW_BUTTONS_ALL };
	register_class(self.instance)!;

	self.style = ffi::WS_OVERLAPPEDWINDOW | ffi::WS_CLIPCHILDREN | ffi::WS_CLIPSIBLINGS;
	if (!options.resizable) self.style &= ~(ffi::WS_THICKFRAME | ffi::WS_MAXIMIZEBOX);

	@pool()
	{
		Char16* title = options.title.to_temp_wstring()!;
		// Created hidden at a default size; resized below once we know the monitor's DPI.
		self.handle = ffi::create_window_ex_w(ffi::WS_EX_APPWINDOW, &CLASS_NAME, title, self.style,
		                                    ffi::CW_USEDEFAULT, ffi::CW_USEDEFAULT, 800, 600, null, null, self.instance, self);
	};
	if (!self.handle) return WINDOW_CREATION_FAILED~;
	self.title_ = options.title.copy(mem);

	self.dpi = ffi::get_dpi_for_window(self.handle) ?: ffi::USER_DEFAULT_SCREEN_DPI;
	self.set_inner_size(options.inner_size);
	self.update_client_size();
	if (options.transparent) self.enable_transparency();
	// OLE drag and drop reports hovered files before the drop; WM_DROPFILES (dropped files only) is the fallback.
	if (!self.register_drop_target()) ffi::drag_accept_files(self.handle, 1);
	register_raw_mouse_input();
	// Like winit: the IME is off until egui asks for it (State.handle_platform_output -> set_ime_allowed).
	ffi::imm_associate_context_ex(self.handle, null, 0);
	if (options.visible) self.show();
}

<* Make DWM use the window's per-pixel alpha (see WindowOptions.transparent). *>
fn void Window.enable_transparency(&self) => self.set_transparent(true);

<* Destroy the native window (idempotent). The Window can be re-initialised afterwards. *>
fn void Window.destroy(&self)
{
	self.revoke_drop_target();
	if (self.handle && !self.destroyed)
	{
		ffi::destroy_window(self.handle);
	}
	if (self.handle) ffi::set_window_long_ptr_w(self.handle, ffi::GWLP_USERDATA, 0);
	self.free_accesskit();
	if (self.cursor_grab != NONE) ffi::clip_cursor(null);
	if (self.custom_cursor) ffi::destroy_cursor(self.custom_cursor);
	if (self.icon_big) ffi::destroy_icon(self.icon_big);
	if (self.icon_small) ffi::destroy_icon(self.icon_small);
	if (self.title_.ptr) self.title_.free(mem);
	self.custom_cursor = self.icon_big = self.icon_small = null;
	self.title_ = {};
	self.handle = null;
	self.destroyed = true;
}

<* Show the window (winit's Window::set_visible(true)). *>
fn void Window.show(&self)
{
	if (self.pending_maximize)
	{
		self.pending_maximize = false;
		ffi::show_window(self.handle, ffi::SW_MAXIMIZE);
	}
	else
	{
		ffi::show_window(self.handle, ffi::SW_SHOW);
	}
	ffi::update_window(self.handle);
}

<*
 Process every pending message for this thread. If there were none, wait up to
 `timeout_seconds` for one (0 = don't wait, `double.inf` = wait forever) and process those.
 Returns false once the window was closed (close button, alt+F4, request_close) or destroyed.
*>
fn bool Window.pump_events(&self, double timeout_seconds = 0.0)
{
	if (self.destroyed) return false;
	if (!drain_messages() && timeout_seconds > 0.0)
	{
		uint ms = timeout_seconds >= 4.0e6 ? ffi::INFINITE : (uint)(timeout_seconds * 1000.0 + 0.999);
		ffi::msg_wait_for_multiple_objects(0, null, 0, ms, ffi::QS_ALLINPUT);
		drain_messages();
	}
	return self.is_open();
}

<* Wake a `pump_events` that is waiting (safe to call from another thread). *>
fn void Window.wake(&self)
{
	if (self.handle) ffi::post_message_w(self.handle, ffi::WM_NULL, 0, 0);
}

<* Dispatch every queued message of the thread; true if there was at least one. *>
fn bool drain_messages() @local
{
	bool got_any = false;
	ffi::Msg msg;
	while (ffi::peek_message_w(&msg, null, 0, 0, ffi::PM_REMOVE))
	{
		got_any = true;
		if (g_msg_hook && g_msg_hook(&msg, g_msg_hook_user)) continue;
		ffi::translate_message(&msg);
		ffi::dispatch_message_w(&msg);
	}
	return got_any;
}

<* True until the user (or `request_close`) closed the window. *>
fn bool Window.is_open(&self) => !self.close_requested && !self.destroyed;
<* Ask the window to close: the next `pump_events` returns false (what ViewportCommand CLOSE does). *>
fn void Window.request_close(&self) @dynamic { self.close_requested = true; }
<* Undo a close request (e.g. the app shows an "unsaved changes" dialog instead). *>
fn void Window.cancel_close(&self) { self.close_requested = false; }
<* The HWND of the window. *>
fn ffi::Hwnd Window.hwnd(&self) => self.handle;
<* The HINSTANCE of the process. *>
fn ffi::Handle Window.hinstance(&self) => self.instance;
<* The native window, for a renderer (e.g. egui_vulkan::Painter.init). *>
fn NativeWindowHandle Window.native_handle(&self) @dynamic => raw_window_handle::win32_window_handle(self.instance, self.handle);
<* Client area size in physical pixels ({0, 0} while minimized). *>
fn sz[<2>] Window.inner_size_px(&self) => self.minimized ? { 0, 0 } : self.size_px;
<* Client area size in logical points. *>
fn Vec2 Window.inner_size_points(&self) => (Vec2)self.size_px / self.pixels_per_point();
<* True while the window is minimized. *>
fn bool Window.is_minimized(&self) @dynamic => self.minimized || (self.handle && ffi::is_iconic(self.handle));
<* Physical pixels per logical point: the monitor DPI / 96. *>
fn float Window.pixels_per_point(&self) => (float)self.dpi / (float)ffi::USER_DEFAULT_SCREEN_DPI;
<* True while the window has keyboard focus. *>
fn bool Window.has_focus(&self) @dynamic => self.focused;

<* Returns true (once) if Windows asked for a repaint (WM_PAINT) since the last call. *>
fn bool Window.take_repaint_request(&self)
{
	bool r = self.repaint_requested;
	self.repaint_requested = false;
	return r;
}

<* Resize the client area to `size` logical points. *>
fn void Window.set_inner_size(&self, Vec2 size)
{
	float ppp = self.pixels_per_point();
	self.request_inner_size({ (uint)(size.x * ppp + 0.5f), (uint)(size.y * ppp + 0.5f) });
}

<* Grow a client rectangle to the window rectangle (no-op without decorations: client = window). *>
fn void Window.adjust_rect(&self, ffi::WinRect* r)
{
	if (self.decorations && !self.fullscreen) ffi::adjust_window_rect_ex_for_dpi(r, self.style, 0, ffi::WS_EX_APPWINDOW, self.dpi);
}

<* Bring the window to the front and give it keyboard focus. *>
fn void Window.focus(&self) => ffi::set_foreground_window(self.handle);

<*
 Let Windows move (`hit_test` = HTCAPTION) or resize (HTLEFT, HTTOPRIGHT, ...) the window
 with the mouse, as if the user had pressed on that part of a native frame. Must be called
 while the primary button is down. Posted, so the modal move/size loop runs from the next
 `pump_events` (outside the current egui frame) and the redraw callback keeps painting.
*>
fn void Window.begin_native_drag(&self, uint hit_test)
{
	ffi::Point p;
	ffi::get_cursor_pos(&p);
	ffi::release_capture();
	self.native_drag = true;
	ffi::post_message_w(self.handle, ffi::WM_NCLBUTTONDOWN, hit_test, (iptr)(((uint)(ushort)(short)p.y << 16) | (uint)(ushort)(short)p.x));
}

<* The WM_NCHITTEST code of a window edge/corner. *>
fn uint resize_hit_test(ResizeDirection dir) @private
{
	switch (dir)
	{
		case NORTH: return ffi::HTTOP;
		case SOUTH: return ffi::HTBOTTOM;
		case EAST: return ffi::HTRIGHT;
		case WEST: return ffi::HTLEFT;
		case NORTH_EAST: return ffi::HTTOPRIGHT;
		case SOUTH_EAST: return ffi::HTBOTTOMRIGHT;
		case NORTH_WEST: return ffi::HTTOPLEFT;
		case SOUTH_WEST: return ffi::HTBOTTOMLEFT;
	}
}

<*
 Called (with `user_data`) from WM_PAINT and a 60 Hz timer while the user is resizing or
 moving the window, i.e. while `pump_events` is stuck in Windows' modal loop. Pass null to remove.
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
 are ignored here. START_DRAG does not need the focus check egui_winit makes for X11: a press always focuses a
 Windows window, and the drag is posted (see `begin_native_drag`).
*>
fn void Window.apply_viewport_command(&self, ViewportCommand* cmd)
{
	if (cmd.kind == START_DRAG)
	{
		self.begin_native_drag(ffi::HTCAPTION);
		return;
	}
	egui_winit::apply_viewport_command(self.state ? self.state.egui_ctx_ : null, self, self.state, cmd);
}

<* Re-read the size of the client area. *>
fn void Window.update_client_size(&self)
{
	ffi::WinRect r;
	ffi::get_client_rect(self.handle, &r);
	self.size_px = { (sz)(r.right - r.left), (sz)(r.bottom - r.top) };
}

<* Run the redraw callback. *>
fn void Window.redraw(&self)
{
	if (self.redraw_fn && !self.minimized) self.redraw_fn(self, self.redraw_user_data);
}

<* Hand an event to the attached State (if any). *>
fn void Window.send(&self, WindowEvent event)
{
	if (self.state) self.state.on_window_event(self, &event);
}

<*
 The modifier keys as winit reports them on Windows (GetKeyState, i.e. as of the message being processed).
 AltGr arrives as ctrl+right alt; like winit, it is reported without ctrl so AltGr still types text.
*>
fn ModifiersState current_modifiers_state()
{
	bool ctrl = ffi::key_down(ffi::VK_CONTROL);
	bool altgr = ctrl && ffi::key_down(ffi::VK_RMENU);
	return {
		.shift_key = ffi::key_down(ffi::VK_SHIFT),
		.control_key = ctrl && !altgr,
		.alt_key = ffi::key_down(ffi::VK_MENU),
		.super_key = ffi::key_down(ffi::VK_LWIN) || ffi::key_down(ffi::VK_RWIN),
	};
}

<* Tell the State about the current modifier keys (sends MODIFIERS_CHANGED when they changed). *>
fn void Window.sync_modifiers(&self)
{
	if (self.state) self.state.update_modifiers(self, current_modifiers_state());
}

<* The pointer position of a mouse message, physical pixels. *>
fn double[<2>] pos_from_lparam(iptr lparam) @local => { (double)ffi::get_x_lparam(lparam), (double)ffi::get_y_lparam(lparam) };

<* Handle a mouse button message: capture the mouse while a button is down, and send MOUSE_INPUT. *>
fn void Window.on_button(&self, egui_winit::MouseButton button, bool pressed, iptr lparam)
{
	uint bit = 1u << button.ordinal;
	if (pressed)
	{
		if (!self.buttons_down) ffi::set_capture(self.handle);
		self.buttons_down |= bit;
	}
	else
	{
		self.buttons_down &= ~bit;
		if (!self.buttons_down) ffi::release_capture();
	}
	self.sync_modifiers();
	self.send(window_event::cursor_moved(pos_from_lparam(lparam)));
	self.send(window_event::mouse_input(pressed ? PRESSED : RELEASED, button));
}

<* Handle a key message: send the key as KEYBOARD_INPUT (text comes separately, from WM_CHAR). *>
fn void Window.on_key(&self, uptr wparam, iptr lparam, bool pressed)
{
	self.sync_modifiers();
	uint scancode = (uint)(((uptr)lparam >> 16) & 0x1FF);
	egui_winit::KeyEvent ev = {
		.physical_code = scancode,
		.state = pressed ? PRESSED : RELEASED,
		.repeat = pressed && (((uptr)lparam >> 30) & 1) != 0,
		.ime_processed = wparam == ffi::VK_PROCESSKEY,
	};
	if (try key = vk_to_key((uint)wparam))
	{
		ev.has_logical_key = true;
		ev.logical_key = key;
	}
	// The key at this position on a US keyboard: egui's fallback for layouts without Latin letters.
	uint us_vk = ffi::map_virtual_key_w(scancode, 3); // MAPVK_VSC_TO_VK_EX
	if (try key = vk_to_key(us_vk))
	{
		ev.has_physical_key = true;
		ev.physical_key = key;
	}
	if (!ev.has_logical_key && !ev.has_physical_key && !ev.ime_processed) return;
	self.send(window_event::keyboard_input(ev));
}

<* Read a composition string of the IME (GCS_COMPSTR / GCS_RESULTSTR) as UTF-8 in `tmem`. *>
fn String ime_string(ffi::Handle himc, uint index) @local
{
	int bytes = ffi::imm_get_composition_string_w(himc, index, null, 0);
	if (bytes <= 0) return "";
	Char16[] w = mem::temp_array(Char16, (usz)bytes / 2);
	ffi::imm_get_composition_string_w(himc, index, w.ptr, (uint)bytes);
	return string::from_utf16(tmem, w) ?? "";
}

<* WM_IME_COMPOSITION: preedit and commit. Returns true if the message was handled (no WM_CHAR follows). *>
fn bool Window.on_ime_composition(&self, iptr lparam)
{
	if (!self.ime_allowed) return false;
	ffi::Handle himc = ffi::imm_get_context(self.handle);
	if (!himc) return false;
	defer ffi::imm_release_context(self.handle, himc);
	@pool()
	{
		if ((uptr)lparam & ffi::GCS_RESULTSTR)
		{
			String text = ime_string(himc, ffi::GCS_RESULTSTR);
			self.send({ .kind = IME, .ime = { .kind = PREEDIT } });
			self.send({ .kind = IME, .ime = { .kind = COMMIT, .text = text } });
		}
		if ((uptr)lparam & ffi::GCS_COMPSTR)
		{
			String text = ime_string(himc, ffi::GCS_COMPSTR);
			// The cursor position is in UTF-16 units: convert it to a byte offset of the UTF-8 text.
			int cursor16 = ffi::imm_get_composition_string_w(himc, ffi::GCS_CURSORPOS, null, 0);
			usz cursor = text.len;
			if (cursor16 >= 0)
			{
				usz units = 0;
				for (usz i = 0; i < text.len; i++)
				{
					char c = text[i];
					if (c >> 6 == 0x2) continue;
					if (units >= (usz)cursor16) { cursor = i; break; }
					units += c >= 0xF0 ? 2 : 1;
				}
			}
			self.send({ .kind = IME, .ime = { .kind = PREEDIT, .text = text, .has_cursor = true, .cursor = { cursor, cursor } } });
		}
	};
	return true;
}

<* WM_DROPFILES (when OLE drag and drop is not available): one DROPPED_FILE per file. *>
fn void Window.on_drop_files(&self, ffi::Handle hdrop)
{
	@each_hdrop_path(hdrop; String path)
	{
		self.send(window_event::dropped_file(path));
	};
	ffi::drag_finish(hdrop);
}

<* The window procedure: route to the Window stored in GWLP_USERDATA. *>
fn iptr wnd_proc(ffi::Hwnd hwnd, uint msg, uptr wparam, iptr lparam) @local
{
	const uint WM_NCCREATE = 0x0081;
	if (msg == WM_NCCREATE)
	{
		// CREATESTRUCTW.lpCreateParams is the first member: the Window* passed to CreateWindowExW.
		Window* created = *(Window**)lparam;
		created.handle = hwnd;
		ffi::set_window_long_ptr_w(hwnd, ffi::GWLP_USERDATA, (iptr)created);
		return ffi::def_window_proc_w(hwnd, msg, wparam, lparam);
	}
	Window* self = (Window*)ffi::get_window_long_ptr_w(hwnd, ffi::GWLP_USERDATA);
	if (!self) return ffi::def_window_proc_w(hwnd, msg, wparam, lparam);
	return self.on_message(msg, wparam, lparam);
}

<* The window procedure of this window: window management, and translation into egui_winit WindowEvents. *>
fn iptr Window.on_message(&self, uint msg, uptr wparam, iptr lparam)
{
	switch (msg)
	{
		case ffi::WM_CLOSE:
			self.close_requested = true;
			self.send(window_event::close_requested());
			return 0;
		case ffi::WM_DESTROY:
			self.destroyed = true;
			self.send(window_event::destroyed());
			return 0;
		case ffi::WM_NCCALCSIZE:
			if ((self.decorations && !self.fullscreen) || !wparam) break;
			// No non-client area: the client covers the whole window. A maximized window
			// hangs over the monitor edges by the (invisible) frame width: inset that.
			if (!self.fullscreen && ffi::is_zoomed(self.handle))
			{
				ffi::WinRect* r = (ffi::WinRect*)lparam;   // NCCALCSIZE_PARAMS.rgrc[0]
				int pad = ffi::get_system_metrics_for_dpi(ffi::SM_CXPADDEDBORDER, self.dpi);
				int fx = ffi::get_system_metrics_for_dpi(ffi::SM_CXFRAME, self.dpi) + pad;
				int fy = ffi::get_system_metrics_for_dpi(ffi::SM_CYFRAME, self.dpi) + pad;
				r.left += fx;
				r.right -= fx;
				r.top += fy;
				r.bottom -= fy;
			}
			return 0;
		case ffi::WM_NCLBUTTONDOWN:
			iptr res = ffi::def_window_proc_w(self.handle, msg, wparam, lparam); // modal move/size loop
			if (self.native_drag)
			{
				// Windows swallowed the button release: tell egui the drag is over.
				self.native_drag = false;
				self.buttons_down = 0;
				ffi::Point p;
				ffi::get_cursor_pos(&p);
				ffi::screen_to_client(self.handle, &p);
				self.send(window_event::cursor_moved({ p.x, p.y }));
				self.send(window_event::mouse_input(RELEASED, LEFT));
			}
			return res;
		case ffi::WM_ERASEBKGND:
			return 1; // the renderer covers the whole client area; avoid white flashes
		case ffi::WM_PAINT:
			ffi::PaintStruct ps;
			ffi::begin_paint(self.handle, &ps);
			ffi::end_paint(self.handle, &ps);
			self.repaint_requested = true;
			self.send(window_event::redraw_requested());
			if (self.in_size_move) self.redraw();
			return 0;
		case ffi::WM_SIZE:
			self.minimized = wparam == ffi::SIZE_MINIMIZED;
			if (!self.minimized) self.size_px = { ffi::loword(lparam), ffi::hiword(lparam) };
			self.repaint_requested = true;
			self.send(window_event::resized({ ffi::loword(lparam), ffi::hiword(lparam) }));
			if (self.cursor_grab != NONE) self.apply_cursor_grab();
		case ffi::WM_MOVE:
			if (try pos = self.outer_position()) self.send(window_event::moved(pos));
			if (self.cursor_grab != NONE) self.apply_cursor_grab();
		case ffi::WM_SIZING:
			if (self.resize_increments.x > 1 || self.resize_increments.y > 1)
			{
				ffi::WinRect frame;
				self.adjust_rect(&frame);
				ffi::WinRect* r = (ffi::WinRect*)lparam;
				*r = snap_sizing_rect(*r, (uint)wparam, { frame.right - frame.left, frame.bottom - frame.top }, self.resize_increments);
				return 1;
			}
		case ffi::WM_INPUT:
			self.on_raw_input((ffi::Handle)lparam);
		case ffi::WM_GETOBJECT:
			if (try result = self.on_get_object(wparam, lparam)) return result;
		case WM_ACCESSKIT_EVENTS:
			if (self.accesskit) self.accesskit.dispatch_pending();
			return 0;
		case ffi::WM_ENTERMENULOOP:
		case ffi::WM_EXITMENULOOP:
			self.accesskit_focus(msg == ffi::WM_EXITMENULOOP);
		case ffi::WM_ENTERSIZEMOVE:
			self.accesskit_focus(false);
			self.in_size_move = true;
			ffi::set_timer(self.handle, SIZE_MOVE_TIMER_ID, 16, null);
			return 0;
		case ffi::WM_EXITSIZEMOVE:
			self.accesskit_focus(true);
			self.in_size_move = false;
			ffi::kill_timer(self.handle, SIZE_MOVE_TIMER_ID);
			return 0;
		case ffi::WM_TIMER:
			if (wparam == SIZE_MOVE_TIMER_ID)
			{
				self.redraw();
				return 0;
			}
		case ffi::WM_GETMINMAXINFO:
			bool has_min = self.min_inner_size.x > 0 || self.min_inner_size.y > 0;
			bool has_max = self.max_inner_size.x > 0 || self.max_inner_size.y > 0;
			if (has_min || has_max)
			{
				float ppp = self.pixels_per_point();
				ffi::MinMaxInfo* info = (ffi::MinMaxInfo*)lparam;
				if (has_min)
				{
					ffi::WinRect r = { 0, 0, (int)(self.min_inner_size.x * ppp + 0.5f), (int)(self.min_inner_size.y * ppp + 0.5f) };
					self.adjust_rect(&r);
					info.min_track_size = { r.right - r.left, r.bottom - r.top };
				}
				if (has_max)
				{
					ffi::WinRect r = { 0, 0, (int)(self.max_inner_size.x * ppp + 0.5f), (int)(self.max_inner_size.y * ppp + 0.5f) };
					self.adjust_rect(&r);
					info.max_track_size = { r.right - r.left, r.bottom - r.top };
				}
				return 0;
			}
		case ffi::WM_DPICHANGED:
			self.dpi = ffi::loword(wparam);
			ffi::WinRect* r = (ffi::WinRect*)lparam;
			ffi::set_window_pos(self.handle, null, r.left, r.top, r.right - r.left, r.bottom - r.top,
			                    ffi::SWP_NOZORDER | ffi::SWP_NOACTIVATE);
			self.update_client_size();
			self.send(window_event::scale_factor_changed(self.scale_factor()));
			return 0;
		case ffi::WM_SETTINGCHANGE:
			// "ImmersiveColorSet": the light/dark setting changed.
			if (lparam && self.theme_ == SYSTEM_DEFAULT) self.send(window_event::theme_changed(system_theme()));
		case ffi::WM_MOUSEMOVE:
			if (!self.tracking_leave)
			{
				ffi::TrackMouseEventInfo tme = { ffi::TrackMouseEventInfo::size, ffi::TME_LEAVE, self.handle, 0 };
				ffi::track_mouse_event(&tme);
				self.tracking_leave = true;
			}
			if (!self.pointer_in_window)
			{
				self.pointer_in_window = true;
				self.apply_cursor();
				self.send(window_event::cursor_entered());
			}
			self.sync_modifiers();
			self.send(window_event::cursor_moved(pos_from_lparam(lparam)));
			return 0;
		case ffi::WM_MOUSELEAVE:
			self.tracking_leave = false;
			self.pointer_in_window = false;
			self.send(window_event::cursor_left());
			return 0;
		case ffi::WM_LBUTTONDOWN: self.on_button(LEFT, true, lparam); return 0;
		case ffi::WM_LBUTTONUP: self.on_button(LEFT, false, lparam); return 0;
		case ffi::WM_RBUTTONDOWN: self.on_button(RIGHT, true, lparam); return 0;
		case ffi::WM_RBUTTONUP: self.on_button(RIGHT, false, lparam); return 0;
		case ffi::WM_MBUTTONDOWN: self.on_button(MIDDLE, true, lparam); return 0;
		case ffi::WM_MBUTTONUP: self.on_button(MIDDLE, false, lparam); return 0;
		case ffi::WM_XBUTTONDOWN:
		case ffi::WM_XBUTTONUP:
			egui_winit::MouseButton button = ffi::hiword(wparam) == ffi::XBUTTON1 ? BACK : FORWARD;
			self.on_button(button, msg == ffi::WM_XBUTTONDOWN, lparam);
			return 1; // XBUTTON messages must return TRUE
		case ffi::WM_CAPTURECHANGED:
			self.buttons_down = 0;
		case ffi::WM_MOUSEWHEEL:
		case ffi::WM_MOUSEHWHEEL:
			// Win32: +120 = wheel away from the user (scroll up) = winit's positive y.
			// Horizontal wheel: +120 = tilt right; winit (and egui) want negative x for that.
			double lines = (double)(short)ffi::hiword(wparam) / 120.0;
			self.sync_modifiers();
			self.send(window_event::mouse_wheel_lines(msg == ffi::WM_MOUSEWHEEL ? { 0, lines } : { -lines, 0 }));
			return 0;
		case ffi::WM_KEYDOWN:
			self.on_key(wparam, lparam, true);
			return 0;
		case ffi::WM_KEYUP:
			self.on_key(wparam, lparam, false);
			return 0;
		case ffi::WM_SYSKEYDOWN:
			self.on_key(wparam, lparam, true);
			break; // let DefWindowProc handle alt+F4 & co.
		case ffi::WM_SYSKEYUP:
			self.on_key(wparam, lparam, false);
			break;
		case ffi::WM_CHAR:
			Char32? c = self.utf16.push((Char16)wparam);
			if (try c && should_emit_text(c, current_modifiers()))
			{
				@pool()
				{
					if (try text = char32_to_string(tmem, c)) self.send(window_event::keyboard_input(key_event::text_only(text)));
				};
			}
			return 0;
		case ffi::WM_IME_STARTCOMPOSITION:
			if (self.ime_allowed) self.send({ .kind = IME, .ime = { .kind = ENABLED } });
		case ffi::WM_IME_COMPOSITION:
			if (self.on_ime_composition(lparam)) return 0;
		case ffi::WM_IME_ENDCOMPOSITION:
			if (self.ime_allowed) self.send({ .kind = IME, .ime = { .kind = PREEDIT } });
		case ffi::WM_DROPFILES:
			self.on_drop_files((ffi::Handle)wparam);
			return 0;
		case ffi::WM_SETFOCUS:
		case ffi::WM_KILLFOCUS:
			self.focused = msg == ffi::WM_SETFOCUS;
			self.accesskit_focus(self.focused);
			if (self.focused) self.sync_modifiers();
			self.send(window_event::focused(self.focused));
			// Like winit: a grab holds while the window is focused, and is taken again when it is.
			if (self.cursor_grab != NONE)
			{
				if (self.focused)
				{
					self.apply_cursor_grab();
				}
				else
				{
					ffi::clip_cursor(null);
				}
			}
		case ffi::WM_SETCURSOR:
			if (ffi::loword(lparam) != ffi::HTCLIENT) break;
			self.apply_cursor();
			return 1;
	}
	return ffi::def_window_proc_w(self.handle, msg, wparam, lparam);
}

<*
 Ask for raw mouse input (WM_INPUT) for the window with the keyboard focus: winit's `DeviceEvent::MouseMotion`, which
 egui_winit turns into egui's MouseMoved (also while the cursor is LOCKED and cannot move). Once per process.
*>
fn void register_raw_mouse_input()
{
	static bool registered;
	if (registered) return;
	registered = true;
	ffi::RawInputDevice device = { ffi::HID_USAGE_PAGE_GENERIC, ffi::HID_USAGE_GENERIC_MOUSE, 0, null };
	ffi::register_raw_input_devices(&device, 1, ffi::RawInputDevice::size);
}

<* WM_INPUT: relative mouse motion goes to the State as raw motion (State.on_mouse_motion). *>
fn void Window.on_raw_input(&self, ffi::Handle raw)
{
	ffi::RawInputMouse input;
	uint size = ffi::RawInputMouse::size;
	if (ffi::get_raw_input_data(raw, ffi::RID_INPUT, &input, &size, ffi::RawInputHeader::size) == uint::max) return;
	if (input.header.type != ffi::RIM_TYPEMOUSE || (input.mouse.flags & ffi::MOUSE_MOVE_ABSOLUTE)) return;
	if (!input.mouse.last_x && !input.mouse.last_y) return;
	if (self.focused && self.state) self.state.on_mouse_motion({ (double)input.mouse.last_x, (double)input.mouse.last_y });
}

<*
 A window rectangle being resized from `edge` (WMSZ_*), snapped so that the client area (the rectangle minus `frame`,
 the size of the borders) is a multiple of `increments` (at least one step); the edge being dragged moves.
*>
fn ffi::WinRect snap_sizing_rect(ffi::WinRect r, uint edge, int[<2>] frame, uint[<2>] increments)
{
	int w = r.right - r.left - frame.x;
	int h = r.bottom - r.top - frame.y;
	if (increments.x > 1)
	{
		int inc = (int)increments.x;
		w = w < inc ? inc : w - w % inc;
		if (edge == ffi::WMSZ_LEFT || edge == ffi::WMSZ_TOPLEFT || edge == ffi::WMSZ_BOTTOMLEFT)
		{
			r.left = r.right - w - frame.x;
		}
		else
		{
			r.right = r.left + w + frame.x;
		}
	}
	if (increments.y > 1)
	{
		int inc = (int)increments.y;
		h = h < inc ? inc : h - h % inc;
		if (edge == ffi::WMSZ_TOP || edge == ffi::WMSZ_TOPLEFT || edge == ffi::WMSZ_TOPRIGHT)
		{
			r.top = r.bottom - h - frame.y;
		}
		else
		{
			r.bottom = r.top + h + frame.y;
		}
	}
	return r;
}

<* The light/dark setting of Windows (HKCU\...\Themes\Personalize AppsUseLightTheme). *>
fn SystemTheme system_theme()
{
	uint value;
	uint size = uint::size;
	@pool()
	{
		Char16* key = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize".to_temp_wstring()!!;
		Char16* name = "AppsUseLightTheme".to_temp_wstring()!!;
		if (ffi::reg_get_value_w(ffi::HKEY_CURRENT_USER, key, name, 0x10, null, &value, &size) != 0) return SYSTEM_DEFAULT;
	};
	return value ? LIGHT : DARK;
}
