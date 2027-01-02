<*
 egui_winit - the shared part of the native window integrations (Rust: the `egui-winit` crate).

 The library translates window events to egui, handles copy/paste, updates the cursor, opens links clicked in egui,
 applies egui's viewport commands, etc.

 In Rust, `egui-winit` sits on top of `winit`. C3 has no winit, so each window backend of this port plays winit's
 part and implements the interfaces declared here:
   egui_win32 (Windows), egui_x11 (Linux), egui_cocoa (macOS), egui_glfw (GLFW), egui_sdl3 (SDL3).
 * `WinitWindow` is what egui_winit needs from a window (Rust: `winit::window::Window`). Every backend's `Window`
   implements it; the setters a platform cannot do are left out (`@optional`) or return `NOT_SUPPORTED`.
 * `ClipboardBackend` is the OS clipboard (Rust: `arboard` / `smithay-clipboard`), also implemented by the windows.
 * The backends turn their native messages into `WindowEvent`s and hand them to `State.on_window_event`.
 Everything else - `State`, `process_viewport_commands`, `update_viewport_info`, `WindowSettings`, `Clipboard`, ... -
 is written once, here.

 Points: egui measures in points; `State` reports positions in *native* points (physical pixels divided by
 `scale_factor()`), and egui's `Context` applies its zoom factor (see `Context.apply_zoom`). Values egui hands back
 (viewport commands, IME areas) are in zoomed ui points and are converted with `pixels_per_point`, as in Rust.
*>
module egui_winit @feat(!WASM);
import egui, emath, epaint, raw_window_handle, std::io, std::collections::list, std::math @norecurse;

<* The window backend cannot do this (Rust: `winit::error::ExternalError::NotSupported`). *>
excuse NOT_SUPPORTED;
<* The operating system refused the request (Rust: `winit::error::ExternalError::Os`). *>
excuse OS_ERROR;

<* A monitor (display). Rust: `winit::monitor::MonitorHandle`. *>
struct MonitorHandle
{
	int[<2>] position; // the top-left corner of the monitor in the desktop, physical pixels
	uint[<2>] size; // physical pixels
	double scale_factor; // native pixels per point of the monitor
	uint refresh_rate_millihertz; // 0 = unknown
}

<* The monitor's refresh rate in millihertz. Rust: `MonitorHandle::refresh_rate_millihertz`. @return? NOT_SUPPORTED *>
fn uint? MonitorHandle.refresh_rate(&self) => self.refresh_rate_millihertz ?: NOT_SUPPORTED~;

<* Borderless fullscreen, on a given monitor or the current one. Rust: `winit::window::Fullscreen::Borderless`. *>
struct Fullscreen
{
	bool has_monitor; // is `monitor` set (otherwise the window's current monitor)
	MonitorHandle monitor; // the monitor to cover
}

<* The title bar buttons of a window. Rust: `winit::window::WindowButtons`. *>
bitstruct WindowButtons : char
{
	bool close : 0; // the close button
	bool minimize : 1; // the minimize button
	bool maximize : 2; // the maximize (zoom) button
}

<* All buttons enabled. Rust: `WindowButtons::all()`. *>
const WindowButtons WINDOW_BUTTONS_ALL = { true, true, true };

<*
 What egui_winit needs from a native window (Rust: `winit::window::Window`). Implemented by the `Window` of each window
 backend. Sizes and positions are physical pixels, positions relative to the top-left of the desktop (Cocoa converts
 from its bottom-left points). `@optional` methods are ones some platforms cannot do; callers check `&window.method`.
*>
interface WinitWindow
{
	<* Native pixels per point of the window's monitor (Rust: `scale_factor`). *>
	fn double scale_factor();
	<* The size of the window's client area, physical pixels; zero while minimized on some platforms. *>
	fn uint[<2>] inner_size();
	<* The size of the window including its decorations, physical pixels. *>
	fn uint[<2>] outer_size();
	<* The position of the client area's top-left corner. @return? NOT_SUPPORTED *>
	fn int[<2>]? inner_position();
	<* The position of the window's top-left corner, including decorations. @return? NOT_SUPPORTED *>
	fn int[<2>]? outer_position();
	<* The window title (borrowed: valid until the next `set_title`). *>
	fn String title();
	<* Is the window minimized (Rust: `Option<bool>`; every backend of this port can tell)? *>
	fn bool is_minimized();
	<* Is the window maximized? *>
	fn bool is_maximized();
	<* Is the window fullscreen (Rust: `fullscreen().is_some()`)? *>
	fn bool is_fullscreen();
	<* Does the window have native decorations? *>
	fn bool is_decorated();
	<* Is the window shown? @return? NOT_SUPPORTED *>
	fn bool? is_visible();
	<* Does the window have keyboard focus? *>
	fn bool has_focus();
	<* The monitor the window is on. @return? NOT_SUPPORTED *>
	fn MonitorHandle? current_monitor();
	<* All monitors, the primary one first (allocated with `allocator`). *>
	fn MonitorHandle[] available_monitors(Allocator allocator);
	<* The native handle (Rust: `window_handle()`). *>
	fn NativeWindowHandle native_handle();
	<* The light/dark theme of the window (SYSTEM_DEFAULT = unknown). *>
	fn SystemTheme theme() @optional;

	<* Set the title. *>
	fn void set_title(String title);
	<* Show or hide the window. *>
	fn void set_visible(bool visible);
	<* Turn per-pixel transparency on or off. *>
	fn void set_transparent(bool transparent) @optional;
	<* Move the window's outer top-left corner. *>
	fn void set_outer_position(int[<2>] position);
	<* Ask for a new client area size; returns true if it was applied at once (Rust: `Some(size)`). *>
	fn bool request_inner_size(uint[<2>] size);
	<* The smallest client area size; zero = no limit. *>
	fn void set_min_inner_size(uint[<2>] size);
	<* The largest client area size; zero = no limit. *>
	fn void set_max_inner_size(uint[<2>] size);
	<* Resize in steps of `increments`; zero = no steps. *>
	fn void set_resize_increments(uint[<2>] increments) @optional;
	<* Can the user resize the window? *>
	fn void set_resizable(bool resizable);
	<* Which title bar buttons are enabled. *>
	fn void set_enabled_buttons(WindowButtons buttons) @optional;
	<* Minimize or restore. *>
	fn void set_minimized(bool minimized);
	<* Maximize or restore. *>
	fn void set_maximized(bool maximized);
	<* Enter (`fullscreen` set) or leave (null) borderless fullscreen. *>
	fn void set_fullscreen(Fullscreen* fullscreen);
	<* Show or hide the title bar and border. *>
	fn void set_decorations(bool decorations);
	<* Always on top, always on bottom or normal. *>
	fn void set_window_level(WindowLevel level) @optional;
	<* Set the window icon (null = the default icon). *>
	fn void set_window_icon(IconData* icon) @optional;
	<* Where the IME candidate window should go: physical pixels relative to the client area. *>
	fn void set_ime_cursor_area(int[<2>] position, uint[<2>] size) @optional;
	<* Enable or disable the input method editor. *>
	fn void set_ime_allowed(bool allowed) @optional;
	<* The purpose of the text being edited (password, terminal, ...). *>
	fn void set_ime_purpose(IMEPurpose purpose) @optional;
	<* Bring the window to the front and give it keyboard focus. *>
	fn void focus_window();
	<* Flash the taskbar entry or bounce the dock icon; RESET stops it. *>
	fn void request_user_attention(UserAttentionType attention) @optional;
	<* Force a light or dark title bar; SYSTEM_DEFAULT follows the system. *>
	fn void set_theme(SystemTheme theme) @optional;
	<* Keep the window out of screenshots and screen recordings. *>
	fn void set_content_protected(bool protected) @optional;
	<* Move the mouse cursor (physical pixels relative to the client area). @return? NOT_SUPPORTED, OS_ERROR *>
	fn void? set_cursor_position(int[<2>] position);
	<* Confine or lock the cursor. @return? NOT_SUPPORTED, OS_ERROR *>
	fn void? set_cursor_grab(CursorGrab grab);
	<* Show or hide the mouse cursor over the window. *>
	fn void set_cursor_visible(bool visible);
	<* Should the window receive mouse events (false = they pass through). @return? NOT_SUPPORTED, OS_ERROR *>
	fn void? set_cursor_hittest(bool hittest);
	<* Move the window with the pointer until the primary button is released. @return? NOT_SUPPORTED, OS_ERROR *>
	fn void? drag_window();
	<* Resize the window with the pointer until the primary button is released. @return? NOT_SUPPORTED, OS_ERROR *>
	fn void? drag_resize_window(ResizeDirection direction);
	<* Show this cursor over the window (never NONE: `set_cursor_visible(false)` hides it). *>
	fn void set_cursor(CursorIcon icon);
	<* Show a bitmap cursor. @return? NOT_SUPPORTED, OS_ERROR *>
	fn void? set_custom_cursor(CustomCursorImage* image) @optional;

	<* Port: route this window's events to `state` (null = stop). Called by `State.init` / `State.free`. *>
	fn void attach_state(State* state) @optional;
	<* Port: what ViewportCommand CLOSE does for this window (Rust: the integration closes it). *>
	fn void request_close() @optional;
	<* Port: open a URL with the user's default handler (Rust: `open_url_in_browser`, through the `webbrowser` crate). *>
	fn void open_url(String url) @optional;
}

// ---------------------------------------------------------------------------------------------------------------------
// lib.rs helpers

<*
 The size of the window's client area in physical pixels. Rust: `egui_winit::screen_size_in_pixels`.
*>
fn Vec2 screen_size_in_pixels(WinitWindow window)
{
	uint[<2>] size = window.inner_size();
	return { (float)size.x, (float)size.y };
}

<*
 Calculate the `pixels_per_point` for a given window, given the current egui zoom factor
 (`egui_ctx` null = zoom factor 1). Rust: `egui_winit::pixels_per_point`.
*>
fn float pixels_per_point(Context* egui_ctx, WinitWindow window)
{
	float native_pixels_per_point = (float)window.scale_factor();
	float egui_zoom_factor = egui_ctx ? egui_ctx.zoom_factor() : 1.0f;
	return egui_zoom_factor * native_pixels_per_point;
}

<*
 The client area of the window in points (monitor space). Rust: `egui_winit::inner_rect_in_points`.
 @return? NOT_SUPPORTED : "the backend cannot tell the window position"
 @require pixels_per_point > 0
*>
fn Rect? inner_rect_in_points(WinitWindow window, float pixels_per_point)
{
	int[<2>] pos = window.inner_position()!;
	uint[<2>] size = window.inner_size();
	Rect r = rect::from_min_size({ (float)pos.x, (float)pos.y }, { (float)size.x, (float)size.y });
	return { r.min / pixels_per_point, r.max / pixels_per_point };
}

<*
 The window including its decorations, in points (monitor space). Rust: `egui_winit::outer_rect_in_points`.
 @return? NOT_SUPPORTED : "the backend cannot tell the window position"
 @require pixels_per_point > 0
*>
fn Rect? outer_rect_in_points(WinitWindow window, float pixels_per_point)
{
	int[<2>] pos = window.outer_position()!;
	uint[<2>] size = window.outer_size();
	Rect r = rect::from_min_size({ (float)pos.x, (float)pos.y }, { (float)size.x, (float)size.y });
	return { r.min / pixels_per_point, r.max / pixels_per_point };
}

<*
 Update the given viewport info with the current state of the window.

 Call before `State.take_egui_input` (which, in this port, also calls it for the attached window).
 If this is called right after window creation, `is_init` should be `true`, otherwise `false`.
 `info.title` borrows the window's title. Rust: `egui_winit::update_viewport_info`.
*>
fn void update_viewport_info(ViewportInfo* viewport_info, Context* egui_ctx, WinitWindow window, bool is_init)
{
	float ppp = pixels_per_point(egui_ctx, window);
	bool has_a_position = !window.is_minimized();

	viewport_info.has_inner_rect = false;
	viewport_info.has_outer_rect = false;
	if (has_a_position)
	{
		if (try r = inner_rect_in_points(window, ppp))
		{
			viewport_info.has_inner_rect = true;
			viewport_info.inner_rect = r;
		}
		if (try r = outer_rect_in_points(window, ppp))
		{
			viewport_info.has_outer_rect = true;
			viewport_info.outer_rect = r;
		}
	}

	viewport_info.monitor_size = {};
	viewport_info.monitor_refresh_rate = 0;
	if (try monitor = window.current_monitor())
	{
		viewport_info.monitor_size = (Vec2){ (float)monitor.size.x, (float)monitor.size.y } / ppp;
		if (try mhz = monitor.refresh_rate()) viewport_info.monitor_refresh_rate = (float)mhz / 1000.0f;
	}

	viewport_info.title = window.title();
	viewport_info.native_pixels_per_point = (float)window.scale_factor();

	if (is_init || !env::DARWIN)
	{
		// Asking for minimized/maximized state at runtime leads to a deadlock on Mac (egui#3494).
		viewport_info.maximized = window.is_maximized();
		viewport_info.minimized = window.is_minimized();
	}

	viewport_info.fullscreen = window.is_fullscreen();
	viewport_info.focused = window.has_focus();
	viewport_info.decorated = window.is_decorated(); // port-specific field
}

<*
 Gets the safe area insets: the parts of the screen covered by a notch, the status bar, ... Only iOS has them, which
 this port does not target, so the insets are always zero. Rust: `egui_winit::get_safe_area_insets` (iOS only).
*>
fn SafeAreaInsets get_safe_area_insets() => {};

<*
 Like `WinitWindow.set_maximized`; the backends make sure a hidden window does not flash (egui_win32 cloaks it).
 Rust: `egui_winit::set_maximized`.
*>
fn void set_maximized(WinitWindow window, bool maximized) => window.set_maximized(maximized);

// ---------------------------------------------------------------------------------------------------------------------
// Translations shared by the backends

<* The egui pointer button of a mouse button (none for OTHER). Rust: `translate_mouse_button`. @return? NOT_SUPPORTED *>
fn PointerButton? translate_mouse_button(MouseButton button)
{
	switch (button)
	{
		case LEFT: return PRIMARY;
		case RIGHT: return SECONDARY;
		case MIDDLE: return MIDDLE;
		case BACK: return EXTRA1;
		case FORWARD: return EXTRA2;
		case OTHER: return NOT_SUPPORTED~;
	}
}

<* The mouse button of an egui pointer button (the inverse of `translate_mouse_button`). *>
fn MouseButton mouse_button_from_pointer(PointerButton button)
{
	switch (button)
	{
		case PRIMARY: return LEFT;
		case SECONDARY: return RIGHT;
		case MIDDLE: return MIDDLE;
		case EXTRA1: return BACK;
		case EXTRA2: return FORWARD;
	}
}

<* egui's touch phase. Rust: `to_egui_touch_phase`. *>
fn egui::TouchPhase to_egui_touch_phase(TouchPhase phase)
{
	switch (phase)
	{
		case STARTED: return START;
		case MOVED: return MOVE;
		case ENDED: return END;
		case CANCELLED: return CANCEL;
	}
}

<*
 Winit sends special keys (backspace, delete, F1, ...) as characters. Ignore those.
 We also ignore '\r', '\n', '\t'. Newlines are handled by the `Key.ENTER` event. Rust: `is_printable_char`.
*>
fn bool is_printable_char(Char32 chr)
{
	bool is_in_private_use_area = (chr >= 0xE000 && chr <= 0xF8FF)
		|| (chr >= 0xF0000 && chr <= 0xFFFFD)
		|| (chr >= 0x100000 && chr <= 0x10FFFD);
	return !is_in_private_use_area && chr >= 0x20 && chr != 0x7F;
}

<* Is every character of `text` printable (`is_printable_char`)? Invalid UTF-8 is not. *>
fn bool is_printable_text(String text)
{
	usz i = 0;
	while (i < text.len)
	{
		char c = text[i];
		Char32 cp;
		usz n;
		if (c < 0x80) { cp = c; n = 1; }
		else if (c >> 5 == 0x6) { cp = c & 0x1F; n = 2; }
		else if (c >> 4 == 0xE) { cp = c & 0x0F; n = 3; }
		else if (c >> 3 == 0x1E) { cp = c & 0x07; n = 4; }
		else { return false; }
		if (i + n > text.len) return false;
		for (usz j = 1; j < n; j++)
		{
			if (text[i + j] >> 6 != 0x2) return false;
			cp = (cp << 6) | (text[i + j] & 0x3F);
		}
		if (!is_printable_char(cp)) return false;
		i += n;
	}
	return true;
}

<* Cmd/Ctrl+X, the Cut key, and on Windows Shift+Delete. Rust: `is_cut_command`. *>
fn bool is_cut_command(Modifiers modifiers, Key keycode)
{
	return keycode == CUT || (modifiers.command_only() && keycode == X)
		|| (env::WIN32 && modifiers.shift && keycode == DELETE);
}

<* Cmd/Ctrl+C, the Copy key, and on Windows Ctrl+Insert. Rust: `is_copy_command`. *>
fn bool is_copy_command(Modifiers modifiers, Key keycode)
{
	return keycode == COPY || (modifiers.command_only() && keycode == C)
		|| (env::WIN32 && modifiers.ctrl && keycode == INSERT);
}

<* Cmd/Ctrl+V, the Paste key, and on Windows Shift+Insert. Rust: `is_paste_command`. *>
fn bool is_paste_command(Modifiers modifiers, Key keycode)
{
	return keycode == PASTE || (modifiers.command_only() && keycode == V)
		|| (env::WIN32 && modifiers.shift && keycode == INSERT);
}

// ---------------------------------------------------------------------------------------------------------------------
// Helpers for egui Viewports

<* Which `ActionRequested` this is. *>
enum ActionRequestedKind : char
{
	SCREENSHOT, // take a screenshot of the next frame (`screenshot`)
	CUT, // ViewportCommand REQUEST_CUT
	COPY, // ViewportCommand REQUEST_COPY
	PASTE, // ViewportCommand REQUEST_PASTE
	PAINT_WHILE_HIDDEN, // run the app's ui and paint a frame even while the window is hidden
}

<*
 A viewport command the integration (not the window) must carry out. Rust: `egui_winit::ActionRequested`.
*>
struct ActionRequested
{
	ActionRequestedKind kind; // which action
	ScreenshotCallback screenshot; // SCREENSHOT
}

<*
 Does this need a painted frame, even from a window that is hidden? A screenshot of a hidden window is still a
 screenshot of something, and painting is the only way to produce it. Rust: `ActionRequested::wants_paint`.
*>
fn bool ActionRequested.wants_paint(&self) => self.kind == SCREENSHOT || self.kind == PAINT_WHILE_HIDDEN;

<* `ViewportInfo.events` after a CLOSE command (borrow `close_events`, not a slice of this const). *>
const ViewportEvent[1] CLOSE_EVENTS = { CLOSE };
<*
 The same events in static storage, which `ViewportInfo.events` borrows after a CLOSE command (a slice of the const
 array may point at a temporary copy that dangles once the function that took it returns).
*>
ViewportEvent[1] close_events = { CLOSE };

<*
 Apply egui's viewport commands to `window`, recording what the window cannot do itself in `actions_requested`.
 Rust: `egui_winit::process_viewport_commands`.
*>
fn void process_viewport_commands(Context* egui_ctx, ViewportInfo* info, ViewportCommand[] commands, WinitWindow window,
	List{ActionRequested}* actions_requested)
{
	foreach (&command : commands) process_viewport_command(egui_ctx, window, command, info, actions_requested);
}

<* Log a failed window operation (Rust: `log::warn!("{command:?}: {err}")`). *>
macro void @warn_failed(ViewportCommand* command, #expr) @local
{
	if (catch err = #expr) io::eprintfn("egui_winit: ViewportCommand %s: %s", command.kind, err);
}

<* Physical pixels of a size in points (rounded). *>
fn uint[<2>] size_px(Vec2 size, float pixels_per_point) @local
{
	Vec2 px = size * pixels_per_point;
	return { (uint)math::max(px.x + 0.5f, 0.0f), (uint)math::max(px.y + 0.5f, 0.0f) };
}

<*
 Apply one viewport command. Rust: `process_viewport_command` (private in Rust; the backends' `apply_viewport_command`
 call it for one command).
*>
fn void process_viewport_command(Context* egui_ctx, WinitWindow window, ViewportCommand* command, ViewportInfo* info,
	List{ActionRequested}* actions_requested)
{
	float ppp = pixels_per_point(egui_ctx, window);
	switch (command.kind)
	{
		case CLOSE:
			info.events = close_events[..];
		case CANCEL_CLOSE:
			break; // Needs to be handled elsewhere.
		case START_DRAG:
			// If `has_focus()` is not checked on X11 the input will be permanently taken until the app is killed!
			if (window.has_focus()) @warn_failed(command, window.drag_window());
		case INNER_SIZE:
			Vec2 size = { math::max(command.size.x, 1.0f), math::max(command.size.y, 1.0f) };
			if (window.request_inner_size(size_px(size, ppp)))
			{
				// Applied at once (e.g. X11): update the info, the platform sends no resize event.
				if (try r = inner_rect_in_points(window, ppp))
				{
					info.has_inner_rect = true;
					info.inner_rect = r;
				}
				if (try r = outer_rect_in_points(window, ppp))
				{
					info.has_outer_rect = true;
					info.outer_rect = r;
				}
			}
		case BEGIN_RESIZE:
			@warn_failed(command, window.drag_resize_window(command.resize_direction));
		case TITLE:
			window.set_title(command.title);
		case TRANSPARENT:
			if (&window.set_transparent) window.set_transparent(command.flag);
		case VISIBLE:
			window.set_visible(command.flag);
		case OUTER_POSITION:
			window.set_outer_position({ (int)math::round(ppp * command.pos.x), (int)math::round(ppp * command.pos.y) });
		case MIN_INNER_SIZE:
			Vec2 s = command.size;
			bool set = math::is_finite(s.x) && math::is_finite(s.y) && (s.x != 0 || s.y != 0);
			window.set_min_inner_size(set ? size_px(s, ppp) : (uint[<2>]){ 0, 0 });
		case MAX_INNER_SIZE:
			Vec2 s = command.size;
			bool set = math::is_finite(s.x) && math::is_finite(s.y);
			window.set_max_inner_size(set ? size_px(s, ppp) : (uint[<2>]){ 0, 0 });
		case RESIZE_INCREMENTS:
			if (&window.set_resize_increments) window.set_resize_increments(command.flag ? size_px(command.size, ppp) : (uint[<2>]){ 0, 0 });
		case RESIZABLE:
			window.set_resizable(command.flag);
		case ENABLE_BUTTONS:
			if (&window.set_enabled_buttons) window.set_enabled_buttons({ command.close, command.minimized, command.maximize });
		case MINIMIZED:
			window.set_minimized(command.flag);
			info.minimized = command.flag;
		case MAXIMIZED:
			window.set_maximized(command.flag);
			info.maximized = command.flag;
		case FULLSCREEN:
			Fullscreen borderless;
			window.set_fullscreen(command.flag ? &borderless : null);
		case SET_MONITOR:
			@pool()
			{
				MonitorHandle[] monitors = window.available_monitors(tmem);
				if (command.monitor < monitors.len)
				{
					Fullscreen f = { true, monitors[command.monitor] };
					window.set_fullscreen(&f);
				}
				else
				{
					io::eprintfn("egui_winit: ViewportCommand SET_MONITOR(%d): index out of range (%d monitors available)", command.monitor, monitors.len);
				}
			};
		case DECORATIONS:
			window.set_decorations(command.flag);
		case WINDOW_LEVEL:
			if (&window.set_window_level) window.set_window_level(command.window_level);
		case ICON:
			if (&window.set_window_icon) window.set_window_icon(command.flag && !command.icon.is_empty() ? &command.icon : null);
		case IME_RECT:
			if (&window.set_ime_cursor_area)
			{
				Rect r = command.rect;
				window.set_ime_cursor_area({ (int)(ppp * r.min.x), (int)(ppp * r.min.y) }, size_px(r.size(), ppp));
			}
		case IME_ALLOWED:
			if (&window.set_ime_allowed) window.set_ime_allowed(command.flag);
		case IME_PURPOSE:
			if (&window.set_ime_purpose) window.set_ime_purpose(command.ime_purpose);
		case FOCUS:
			if (!window.has_focus()) window.focus_window();
		case REQUEST_USER_ATTENTION:
			if (&window.request_user_attention) window.request_user_attention(command.user_attention);
		case SET_THEME:
			if (&window.set_theme) window.set_theme(command.theme);
		case CONTENT_PROTECTED:
			if (&window.set_content_protected) window.set_content_protected(command.flag);
		case CURSOR_POSITION:
			@warn_failed(command, window.set_cursor_position({ (int)(ppp * command.pos.x), (int)(ppp * command.pos.y) }));
		case CURSOR_GRAB:
			@warn_failed(command, window.set_cursor_grab(command.cursor_grab));
		case CURSOR_VISIBLE:
			window.set_cursor_visible(command.flag);
		case MOUSE_PASSTHROUGH:
			@warn_failed(command, window.set_cursor_hittest(!command.flag));
		case SCREENSHOT:
			actions_requested.push({ .kind = SCREENSHOT, .screenshot = command.screenshot });
		case REQUEST_PAINT_WHILE_HIDDEN:
			actions_requested.push({ .kind = PAINT_WHILE_HIDDEN });
		case REQUEST_CUT:
			actions_requested.push({ .kind = CUT });
		case REQUEST_COPY:
			actions_requested.push({ .kind = COPY });
		case REQUEST_PASTE:
			actions_requested.push({ .kind = PASTE });
	}
}

<*
 Carry out the clipboard requests of `process_viewport_commands` on `state` (what eframe does with them in Rust:
 REQUEST_CUT / REQUEST_COPY / REQUEST_PASTE become CUT / COPY / PASTE events of the next frame). Returns false for the
 actions it does not handle (SCREENSHOT and PAINT_WHILE_HIDDEN need the renderer).
*>
fn bool apply_action_requested(State* state, ActionRequested* action)
{
	switch (action.kind)
	{
		case CUT:
			state.input.events.push(event::cut());
			return true;
		case COPY:
			state.input.events.push(event::copy());
			return true;
		case PASTE:
			if (try text = state.clipboard.get(state.allocator))
			{
				if (text.len)
				{
					state.input.events.push(event::paste(text));
				}
				else
				{
					text.free(state.allocator);
				}
			}
			return true;
		default:
			return false;
	}
}

<*
 Apply one viewport command to a window that is driven without a separate `ViewportInfo` (the backends'
 `Window.apply_viewport_command`): CLOSE asks the window to close, clipboard requests go to the attached `state`
 (may be null), SCREENSHOT and REQUEST_PAINT_WHILE_HIDDEN are dropped.
*>
fn void apply_viewport_command(Context* egui_ctx, WinitWindow window, State* state, ViewportCommand* command)
{
	@pool()
	{
		ViewportInfo info;
		List{ActionRequested} actions;
		actions.init(tmem);
		process_viewport_command(egui_ctx, window, command, &info, &actions);
		if (info.close_requested() && &window.request_close) window.request_close();
		if (state)
		{
			foreach (&action : actions) apply_action_requested(state, action);
		}
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Window creation

<*
 The attributes a window is created with. Rust: `winit::window::WindowAttributes` (sizes and positions are logical,
 i.e. native points; `has_*` says whether an optional value is set).
*>
struct WindowAttributes
{
	String title; // the window title
	bool transparent; // per-pixel transparency
	bool decorations; // title bar and border
	bool resizable; // can the user resize the window
	bool visible; // shown at once
	bool maximized; // start maximized
	WindowLevel window_level; // always on top / bottom
	bool has_fullscreen; // is `fullscreen` set
	Fullscreen fullscreen; // start in borderless fullscreen
	WindowButtons enabled_buttons; // enabled title bar buttons
	bool active; // take the keyboard focus when shown
	bool has_inner_size; // is `inner_size` set
	Vec2 inner_size; // the client area size (logical)
	bool has_min_inner_size; // is `min_inner_size` set
	Vec2 min_inner_size; // the smallest client area size (logical)
	bool has_max_inner_size; // is `max_inner_size` set
	Vec2 max_inner_size; // the largest client area size (logical)
	bool has_position; // is `position` set
	Pos2 position; // the outer position (logical)
	bool has_window_icon; // is `window_icon` set
	IconData window_icon; // the icon (borrowed)
	String name; // Wayland app_id / X11 WM_CLASS (empty = none)
	bool has_x11_window_type; // is `x11_window_type` set
	X11WindowType x11_window_type; // X11: _NET_WM_WINDOW_TYPE
	bool override_redirect; // X11: bypass the window manager
	bool drag_and_drop; // Windows: accept dropped files
	bool skip_taskbar; // Windows: no taskbar entry
	bool undecorated_shadow; // Windows: a drop shadow without decorations
	bool title_hidden; // macOS: hide the title text
	bool titlebar_buttons_hidden; // macOS: hide the traffic lights
	bool titlebar_transparent; // macOS: transparent title bar
	bool fullsize_content_view; // macOS: content extends under the title bar
	bool movable_by_window_background; // macOS: drag the window by its background
	bool has_shadow; // macOS: the window has a shadow
}

<*
 The window attributes for a `ViewportBuilder` (title defaults to "egui window"; sizes and positions are multiplied
 by the zoom factor). Rust: `egui_winit::create_winit_window_attributes`.
*>
fn WindowAttributes create_winit_window_attributes(Context* egui_ctx, ViewportBuilder* viewport_builder)
{
	ViewportBuilder* b = viewport_builder;
	bool visible = !b.has_visible || b.visible;
	WindowAttributes a = {
		.title = b.has_title ? b.title : "egui window",
		.transparent = b.has_transparent && b.transparent,
		.decorations = !b.has_decorations || b.decorations,
		.resizable = !b.has_resizable || b.resizable,
		.visible = visible,
		// Maximizing a hidden window on Windows briefly shows it: deferred to `apply_viewport_builder_to_window`.
		.maximized = env::WIN32 && !visible ? false : b.has_maximized && b.maximized,
		.window_level = b.has_window_level ? b.window_level : NORMAL,
		.has_fullscreen = b.has_fullscreen && b.fullscreen,
		.enabled_buttons = { !b.has_close_button || b.close_button, !b.has_minimize_button || b.minimize_button,
		                     !b.has_maximize_button || b.maximize_button },
		.active = !b.has_active || b.active,
		.drag_and_drop = !b.has_drag_and_drop || b.drag_and_drop,
		.skip_taskbar = b.has_taskbar && !b.taskbar,
		.has_shadow = !b.has_has_shadow || b.has_shadow,
		.title_hidden = b.has_title_shown && !b.title_shown,
		.titlebar_buttons_hidden = b.has_titlebar_buttons_shown && !b.titlebar_buttons_shown,
		.titlebar_transparent = b.has_titlebar_shown && !b.titlebar_shown,
		.fullsize_content_view = b.has_fullsize_content_view && b.fullsize_content_view,
		.movable_by_window_background = b.has_movable_by_window_background && b.movable_by_window_background,
		.name = b.has_app_id ? b.app_id : "",
		.has_x11_window_type = b.has_window_type,
		.x11_window_type = b.window_type,
		.override_redirect = b.has_override_redirect && b.override_redirect,
	};
	// Don't request the undecorated-window drop shadow in fullscreen (egui#8399).
	a.undecorated_shadow = !a.decorations && !(b.has_fullscreen && b.fullscreen);

	// Logical sizes, taking the zoom factor into account.
	float zoom_factor = egui_ctx ? egui_ctx.zoom_factor() : 1.0f;
	if (b.has_inner_size)
	{
		a.has_inner_size = true;
		a.inner_size = b.inner_size * zoom_factor;
	}
	if (b.has_min_inner_size)
	{
		a.has_min_inner_size = true;
		a.min_inner_size = b.min_inner_size * zoom_factor;
	}
	if (b.has_max_inner_size)
	{
		a.has_max_inner_size = true;
		a.max_inner_size = b.max_inner_size * zoom_factor;
	}
	if (b.has_position)
	{
		a.has_position = true;
		a.position = b.position * zoom_factor;
	}
	if (b.has_icon && !b.icon.is_empty())
	{
		a.has_window_icon = true;
		a.window_icon = b.icon;
	}
	return a;
}

<*
 Apply `ViewportBuilder.with_monitor`: request borderless fullscreen on that monitor (`available_monitors`, primary
 first). Rust: `egui_winit::apply_monitor_to_window_attributes` (which asks the event loop for the monitors).
*>
fn WindowAttributes apply_monitor_to_window_attributes(WindowAttributes window_attributes, ViewportBuilder* viewport_builder,
	MonitorHandle[] available_monitors)
{
	if (!viewport_builder.has_monitor) return window_attributes;
	usz idx = viewport_builder.monitor;
	if (idx < available_monitors.len)
	{
		window_attributes.has_fullscreen = true;
		window_attributes.fullscreen = { true, available_monitors[idx] };
	}
	else
	{
		io::eprintfn("egui_winit: ViewportBuilder.with_monitor(%d): index out of range (%d monitors available)", idx, available_monitors.len);
	}
	return window_attributes;
}

<*
 Applies the viewport settings that could not be included in the initial `WindowAttributes`: now that the window
 exists, its monitor and so its pixels per point are known. Rust: `egui_winit::apply_viewport_builder_to_window`.
*>
fn void apply_viewport_builder_to_window(Context* egui_ctx, WinitWindow window, ViewportBuilder* builder)
{
	if (builder.has_mouse_passthrough)
	{
		if (catch err = window.set_cursor_hittest(!builder.mouse_passthrough)) io::eprintfn("egui_winit: set_cursor_hittest failed: %s", err);
	}
	float ppp = pixels_per_point(egui_ctx, window);
	if (builder.has_inner_size) window.request_inner_size(size_px(builder.inner_size, ppp));
	if (builder.has_min_inner_size) window.set_min_inner_size(size_px(builder.min_inner_size, ppp));
	if (builder.has_max_inner_size) window.set_max_inner_size(size_px(builder.max_inner_size, ppp));
	if (builder.has_position)
	{
		window.set_outer_position({ (int)math::round(ppp * builder.position.x), (int)math::round(ppp * builder.position.y) });
	}
	if (builder.has_maximized) set_maximized(window, builder.maximized);
}
