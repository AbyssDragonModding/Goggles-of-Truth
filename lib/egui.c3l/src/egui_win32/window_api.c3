<*
 egui_win32: the `egui_winit::WinitWindow` side of `Window` (Rust: what `winit::window::Window` does on Windows),
 monitors, and `create_window`.

 Everything is physical pixels relative to the virtual desktop, like winit. Two things go beyond winit on Windows:
 resize increments (applied in WM_SIZING) and CursorGrab LOCKED (the cursor is clipped to its own pixel and egui
 gets the motion from raw input).
*>
module egui_win32 @feat(WIN32);
import egui, emath, egui_winit, raw_window_handle, egui_win32::ffi, std::io, std::collections::list;

<* Native pixels per point: the monitor DPI / 96. *>
fn double Window.scale_factor(&self) @dynamic => (double)self.dpi / (double)ffi::USER_DEFAULT_SCREEN_DPI;

<* The client area size, physical pixels. *>
fn uint[<2>] Window.inner_size(&self) @dynamic
{
	ffi::WinRect r;
	if (!self.handle || !ffi::get_client_rect(self.handle, &r)) return { 0, 0 };
	return { (uint)(r.right - r.left), (uint)(r.bottom - r.top) };
}

<* The window size including the frame, physical pixels. *>
fn uint[<2>] Window.outer_size(&self) @dynamic
{
	ffi::WinRect r;
	if (!self.handle || !ffi::get_window_rect(self.handle, &r)) return { 0, 0 };
	return { (uint)(r.right - r.left), (uint)(r.bottom - r.top) };
}

<* The client area's top-left corner on the desktop. @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn int[<2>]? Window.inner_position(&self) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	ffi::Point p;
	ffi::client_to_screen(self.handle, &p);
	return { p.x, p.y };
}

<* The window's top-left corner (including the frame) on the desktop. @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn int[<2>]? Window.outer_position(&self) @dynamic
{
	ffi::WinRect r;
	if (!self.handle || !ffi::get_window_rect(self.handle, &r)) return egui_winit::NOT_SUPPORTED~;
	return { r.left, r.top };
}

<* The title (borrowed). *>
fn String Window.title(&self) @dynamic => self.title_;

<* True while the window is maximized (IsZoomed). *>
fn bool Window.is_maximized(&self) @dynamic => self.handle && !self.fullscreen && ffi::is_zoomed(self.handle);
<* In borderless fullscreen? *>
fn bool Window.is_fullscreen(&self) @dynamic => self.fullscreen;
<* Has the native title bar and border? *>
fn bool Window.is_decorated(&self) @dynamic => self.decorations;
<* Is the window shown (IsWindowVisible)? *>
fn bool? Window.is_visible(&self) @dynamic => self.handle && ffi::is_window_visible(self.handle);
<* The theme: set_theme's, else the system's. *>
fn SystemTheme Window.theme(&self) @dynamic => self.theme_ != SYSTEM_DEFAULT ? self.theme_ : system_theme();

<* Set the UTF-8 window title. *>
fn void Window.set_title(&self, String title) @dynamic
{
	if (self.title_.ptr) self.title_.free(mem);
	self.title_ = title.copy(mem);
	@pool()
	{
		if (try w = title.to_temp_wstring()) ffi::set_window_text_w(self.handle, w);
	};
}

<* Show or hide the window. *>
fn void Window.set_visible(&self, bool visible) @dynamic
{
	if (visible)
	{
		self.show();
	}
	else
	{
		ffi::show_window(self.handle, ffi::SW_HIDE);
	}
}

<* Let DWM blend the window with what is behind it (see WindowOptions.transparent), or stop. *>
fn void Window.set_transparent(&self, bool transparent) @dynamic
{
	ffi::Handle region = transparent ? ffi::create_rect_rgn(0, 0, -1, -1) : null; // empty: no actual blur
	ffi::DwmBlurBehind bb = { .flags = ffi::DWM_BB_ENABLE | (region ? ffi::DWM_BB_BLURREGION : 0), .enable = transparent ? 1 : 0, .blur_region = region };
	ffi::dwm_enable_blur_behind_window(self.handle, &bb);
	if (region) ffi::delete_object(region);
}

<* Move the window's outer top-left corner to `pos` (desktop pixels). *>
fn void Window.set_outer_position(&self, int[<2>] pos) @dynamic
{
	if (!self.handle) return;
	ffi::set_window_pos(self.handle, null, pos[0], pos[1], 0, 0, ffi::SWP_NOSIZE | ffi::SWP_NOZORDER | ffi::SWP_NOACTIVATE);
}

<* Resize the client area to `size` physical pixels (applied at once, but WM_SIZE reports it: returns false). *>
fn bool Window.request_inner_size(&self, uint[<2>] size) @dynamic
{
	if (!self.handle) return false;
	ffi::WinRect r = { 0, 0, (int)size.x, (int)size.y };
	self.adjust_rect(&r);
	ffi::set_window_pos(self.handle, null, 0, 0, r.right - r.left, r.bottom - r.top,
	                    ffi::SWP_NOZORDER | ffi::SWP_NOACTIVATE | ffi::SWP_NOMOVE);
	return false;
}

<* The smallest client area, physical pixels (zero = none); enforced in WM_GETMINMAXINFO. *>
fn void Window.set_min_inner_size(&self, uint[<2>] size) @dynamic
{
	self.min_inner_size = (Vec2){ (float)size.x, (float)size.y } / self.pixels_per_point();
	self.reapply_size_limits();
}

<* The largest client area, physical pixels (zero = none); enforced in WM_GETMINMAXINFO. *>
fn void Window.set_max_inner_size(&self, uint[<2>] size) @dynamic
{
	self.max_inner_size = (Vec2){ (float)size.x, (float)size.y } / self.pixels_per_point();
	self.reapply_size_limits();
}

<* Resize to the current size: Windows then applies WM_GETMINMAXINFO's limits. *>
fn void Window.reapply_size_limits(&self)
{
	if (!self.handle || self.fullscreen || self.is_maximized()) return;
	uint[<2>] size = self.outer_size();
	ffi::set_window_pos(self.handle, null, 0, 0, (int)size.x, (int)size.y, ffi::SWP_NOZORDER | ffi::SWP_NOACTIVATE | ffi::SWP_NOMOVE);
}

<* Apply `style` (keeping visibility) and let Windows recompute the frame. *>
fn void Window.update_style(&self)
{
	uint style = self.style;
	if (self.fullscreen) style = (style & ~ffi::WS_OVERLAPPEDWINDOW) | ffi::WS_POPUP;
	if (ffi::is_window_visible(self.handle)) style |= ffi::WS_VISIBLE;
	ffi::set_window_long_ptr_w(self.handle, ffi::GWL_STYLE, (iptr)style);
	ffi::set_window_pos(self.handle, null, 0, 0, 0, 0,
	                    ffi::SWP_NOZORDER | ffi::SWP_NOACTIVATE | ffi::SWP_NOMOVE | ffi::SWP_NOSIZE | ffi::SWP_FRAMECHANGED);
	self.update_client_size();
}

<* Can the user resize the window (WS_THICKFRAME; the maximize button follows unless disabled). *>
fn void Window.set_resizable(&self, bool resizable) @dynamic
{
	self.resizable = resizable;
	self.style = resizable ? self.style | ffi::WS_THICKFRAME : self.style & ~ffi::WS_THICKFRAME;
	bool maximize = resizable && self.enabled_buttons.maximize;
	self.style = maximize ? self.style | ffi::WS_MAXIMIZEBOX : self.style & ~ffi::WS_MAXIMIZEBOX;
	self.update_style();
}

<* Enable or disable the close, minimize and maximize buttons. *>
fn void Window.set_enabled_buttons(&self, WindowButtons buttons) @dynamic
{
	self.enabled_buttons = buttons;
	self.style = buttons.minimize ? self.style | ffi::WS_MINIMIZEBOX : self.style & ~ffi::WS_MINIMIZEBOX;
	bool maximize = buttons.maximize && self.resizable;
	self.style = maximize ? self.style | ffi::WS_MAXIMIZEBOX : self.style & ~ffi::WS_MAXIMIZEBOX;
	ffi::Handle menu = ffi::get_system_menu(self.handle, 0);
	if (menu) ffi::enable_menu_item(menu, ffi::SC_CLOSE, ffi::MF_BYCOMMAND | (buttons.close ? ffi::MF_ENABLED : ffi::MF_GRAYED));
	self.update_style();
}

<* Minimize or restore the window. *>
fn void Window.set_minimized(&self, bool minimized) @dynamic => ffi::show_window(self.handle, minimized ? ffi::SW_MINIMIZE : ffi::SW_RESTORE);

<* Maximize or restore the window. A hidden window is maximized when it is shown (maximizing would show it). *>
fn void Window.set_maximized(&self, bool maximized) @dynamic
{
	if (!ffi::is_window_visible(self.handle))
	{
		self.pending_maximize = maximized;
		return;
	}
	ffi::show_window(self.handle, maximized ? ffi::SW_MAXIMIZE : ffi::SW_RESTORE);
}

<* Enter borderless fullscreen on a monitor (the current one if `fullscreen.has_monitor` is false), or leave it (null). *>
fn void Window.set_fullscreen(&self, Fullscreen* fullscreen) @dynamic
{
	if (!fullscreen)
	{
		if (!self.fullscreen) return;
		self.fullscreen = false;
		self.update_style();
		// SetWindowPlacement shows the window with `show_cmd`: keep a hidden window hidden.
		if (!ffi::is_window_visible(self.handle)) self.restore_placement.show_cmd = ffi::SW_HIDE;
		ffi::set_window_placement(self.handle, &self.restore_placement);
		ffi::set_window_pos(self.handle, null, 0, 0, 0, 0,
		                    ffi::SWP_NOZORDER | ffi::SWP_NOACTIVATE | ffi::SWP_NOMOVE | ffi::SWP_NOSIZE | ffi::SWP_FRAMECHANGED);
		return;
	}
	MonitorHandle monitor;
	if (fullscreen.has_monitor)
	{
		monitor = fullscreen.monitor;
	}
	else
	{
		monitor = self.current_monitor() ?? (MonitorHandle){ .size = self.outer_size() };
	}
	if (!self.fullscreen)
	{
		self.restore_placement = { .length = ffi::WindowPlacement::size };
		ffi::get_window_placement(self.handle, &self.restore_placement);
	}
	self.fullscreen = true;
	self.update_style();
	ffi::set_window_pos(self.handle, ffi::HWND_TOP, monitor.position.x, monitor.position.y, (int)monitor.size.x, (int)monitor.size.y,
	                    ffi::SWP_NOACTIVATE | ffi::SWP_FRAMECHANGED);
	self.update_client_size();
}

<* Show or hide the native title bar and border (keeps the outer window size). *>
fn void Window.set_decorations(&self, bool decorations) @dynamic
{
	if (self.decorations == decorations) return;
	self.decorations = decorations;
	ffi::set_window_pos(self.handle, null, 0, 0, 0, 0,
	                    ffi::SWP_NOZORDER | ffi::SWP_NOACTIVATE | ffi::SWP_NOMOVE | ffi::SWP_NOSIZE | ffi::SWP_FRAMECHANGED);
	self.update_client_size();
}

<* Always on top (HWND_TOPMOST), always at the bottom (HWND_BOTTOM) or normal. *>
fn void Window.set_window_level(&self, WindowLevel level) @dynamic
{
	self.level = level;
	ffi::Hwnd after;
	switch (level)
	{
		case NORMAL: after = ffi::HWND_NOTOPMOST;
		case ALWAYS_ON_TOP: after = ffi::HWND_TOPMOST;
		case ALWAYS_ON_BOTTOM: after = ffi::HWND_BOTTOM;
	}
	ffi::set_window_pos(self.handle, after, 0, 0, 0, 0, ffi::SWP_NOMOVE | ffi::SWP_NOSIZE | ffi::SWP_NOACTIVATE);
}

<*
 An HICON / HCURSOR from straight-alpha RGBA (top-down), or null if Windows refuses.
 `is_icon` false makes a cursor with the hotspot.
*>
fn ffi::Handle create_icon_from_rgba(char[] rgba, uint width, uint height, bool is_icon, uint hot_x = 0, uint hot_y = 0)
{
	if (!width || !height || rgba.len < (usz)width * height * 4) return null;
	ffi::BitmapV5Header header = {
		.size = ffi::BitmapV5Header::size,
		.width = (int)width,
		.height = -(int)height, // top-down
		.planes = 1,
		.bit_count = 32,
		.compression = 3, // BI_BITFIELDS
		.red_mask = 0x00FF0000,
		.green_mask = 0x0000FF00,
		.blue_mask = 0x000000FF,
		.alpha_mask = 0xFF000000,
	};
	void* bits;
	ffi::Handle color = ffi::create_dib_section(null, &header, 0, &bits, null, 0);
	if (!color) return null;
	defer ffi::delete_object(color);
	char* dst = bits;
	for (usz i = 0; i < (usz)width * height; i++)
	{
		dst[i * 4 + 0] = rgba[i * 4 + 2];
		dst[i * 4 + 1] = rgba[i * 4 + 1];
		dst[i * 4 + 2] = rgba[i * 4 + 0];
		dst[i * 4 + 3] = rgba[i * 4 + 3];
	}
	ffi::Handle mask = ffi::create_bitmap((int)width, (int)height, 1, 1, null);
	if (!mask) return null;
	defer ffi::delete_object(mask);
	ffi::IconInfo info = { .is_icon = is_icon ? 1 : 0, .x_hotspot = hot_x, .y_hotspot = hot_y, .mask = mask, .color = color };
	return ffi::create_icon_indirect(&info);
}

<* Set the title bar and taskbar icon (null: the default icon). *>
fn void Window.set_window_icon(&self, IconData* icon) @dynamic
{
	ffi::Handle big = icon ? create_icon_from_rgba(icon.rgba, icon.width, icon.height, true) : null;
	ffi::send_message_w(self.handle, ffi::WM_SETICON, ffi::ICON_BIG, (iptr)big);
	ffi::send_message_w(self.handle, ffi::WM_SETICON, ffi::ICON_SMALL, (iptr)big);
	if (self.icon_big) ffi::destroy_icon(self.icon_big);
	self.icon_big = big;
}

<* Where the IME candidate window goes (client pixels). *>
fn void Window.set_ime_cursor_area(&self, int[<2>] position, uint[<2>] size) @dynamic
{
	ffi::Handle himc = ffi::imm_get_context(self.handle);
	if (!himc) return;
	defer ffi::imm_release_context(self.handle, himc);
	ffi::WinRect area = { position.x, position.y, position.x + (int)size.x, position.y + (int)size.y };
	ffi::CompositionForm composition = { .style = ffi::CFS_RECT, .current_pos = { position.x, position.y }, .area = area };
	ffi::imm_set_composition_window(himc, &composition);
	ffi::CandidateForm candidate = { .index = 0, .style = ffi::CFS_EXCLUDE, .current_pos = { position.x, position.y }, .area = area };
	ffi::imm_set_candidate_window(himc, &candidate);
}

<* Turn the IME on or off for this window. *>
fn void Window.set_ime_allowed(&self, bool allowed) @dynamic
{
	if (self.ime_allowed == allowed) return;
	self.ime_allowed = allowed;
	ffi::imm_associate_context_ex(self.handle, null, allowed ? ffi::IACE_DEFAULT : 0);
	if (!allowed) self.send({ .kind = IME, .ime = { .kind = DISABLED } });
}

<* Bring the window to the front and give it keyboard focus. *>
fn void Window.focus_window(&self) @dynamic => self.focus();

<* Flash the taskbar button until the window is focused (CRITICAL), once (INFORMATIONAL), or stop (RESET). *>
fn void Window.request_user_attention(&self, UserAttentionType attention) @dynamic
{
	ffi::FlashWInfo info = { .cb_size = ffi::FlashWInfo::size, .hwnd = self.handle };
	switch (attention)
	{
		case CRITICAL: info.flags = ffi::FLASHW_ALL | ffi::FLASHW_TIMERNOFG;
		case INFORMATIONAL: info.flags = ffi::FLASHW_TRAY | ffi::FLASHW_TIMERNOFG;
		case RESET: info.flags = ffi::FLASHW_STOP;
	}
	ffi::flash_window_ex(&info);
}

<* A dark or light title bar (DWMWA_USE_IMMERSIVE_DARK_MODE); SYSTEM_DEFAULT follows the system. *>
fn void Window.set_theme(&self, SystemTheme theme) @dynamic
{
	self.theme_ = theme;
	SystemTheme effective = self.theme();
	int dark = effective == DARK ? 1 : 0;
	ffi::dwm_set_window_attribute(self.handle, ffi::DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, int::size);
	self.send(window_event::theme_changed(effective));
}

<* Keep the window out of screenshots and screen recordings (SetWindowDisplayAffinity). *>
fn void Window.set_content_protected(&self, bool protected) @dynamic
{
	ffi::set_window_display_affinity(self.handle, protected ? ffi::WDA_EXCLUDEFROMCAPTURE : ffi::WDA_NONE);
}

<* Move the mouse cursor to client pixel `position`. @return? egui_winit::OS_ERROR *>
fn void? Window.set_cursor_position(&self, int[<2>] position) @dynamic
{
	ffi::Point p = { position.x, position.y };
	if (!ffi::client_to_screen(self.handle, &p) || !ffi::set_cursor_pos(p.x, p.y)) return egui_winit::OS_ERROR~;
}

<* Keep the cursor inside the client area (ClipCursor). *>
fn void Window.confine_cursor(&self)
{
	if (!self.focused) return;
	ffi::WinRect r;
	ffi::get_client_rect(self.handle, &r);
	ffi::Point tl = { r.left, r.top };
	ffi::Point br = { r.right, r.bottom };
	ffi::client_to_screen(self.handle, &tl);
	ffi::client_to_screen(self.handle, &br);
	ffi::WinRect clip = { tl.x, tl.y, br.x, br.y };
	ffi::clip_cursor(&clip);
}

<* Clip the cursor for the current grab mode: the client area (CONFINED) or the cursor's own pixel (LOCKED). *>
fn void Window.apply_cursor_grab(&self)
{
	switch (self.cursor_grab)
	{
		case NONE: ffi::clip_cursor(null);
		case CONFINED: self.confine_cursor();
		case LOCKED:
			if (!self.focused) return;
			ffi::WinRect clip = { self.lock_pos.x, self.lock_pos.y, self.lock_pos.x + 1, self.lock_pos.y + 1 };
			ffi::clip_cursor(&clip);
	}
}

<*
 Confine the cursor to the window (CONFINED), keep it where it is (LOCKED: ClipCursor to its pixel; the motion
 reaches egui through raw input, WM_INPUT) or release it (NONE). The clip is dropped while the window is unfocused.
 @return? egui_winit::OS_ERROR : "LOCKED: the cursor position could not be read"
*>
fn void? Window.set_cursor_grab(&self, CursorGrab grab) @dynamic
{
	if (grab == LOCKED)
	{
		ffi::Point p;
		if (!ffi::get_cursor_pos(&p)) return egui_winit::OS_ERROR~;
		self.lock_pos = p;
	}
	self.cursor_grab = grab;
	self.apply_cursor_grab();
}

<* Resize in steps of `increments` physical pixels (applied to the client area in WM_SIZING; zero = none). *>
fn void Window.set_resize_increments(&self, uint[<2>] increments) @dynamic
{
	self.resize_increments = increments;
}

<* Show or hide the cursor over the client area. *>
fn void Window.set_cursor_visible(&self, bool visible) @dynamic
{
	self.cursor_visible = visible;
	if (self.pointer_in_window) self.apply_cursor();
}

<* Let mouse events pass through the window (false) or not (WS_EX_TRANSPARENT | WS_EX_LAYERED). @return? egui_winit::OS_ERROR *>
fn void? Window.set_cursor_hittest(&self, bool hittest) @dynamic
{
	iptr ex = ffi::get_window_long_ptr_w(self.handle, ffi::GWL_EXSTYLE);
	iptr flags = (iptr)(ffi::WS_EX_TRANSPARENT | ffi::WS_EX_LAYERED);
	ex = hittest ? ex & ~flags : ex | flags;
	ffi::set_window_long_ptr_w(self.handle, ffi::GWL_EXSTYLE, ex);
}

<* Move the window with the mouse (see `begin_native_drag`). *>
fn void? Window.drag_window(&self) @dynamic => self.begin_native_drag(ffi::HTCAPTION);

<* Resize the window with the mouse from an edge or corner (see `begin_native_drag`). *>
fn void? Window.drag_resize_window(&self, ResizeDirection direction) @dynamic => self.begin_native_drag(resize_hit_test(direction));

<* Show this cursor over the client area. *>
fn void Window.set_cursor(&self, CursorIcon icon) @dynamic
{
	self.cursor = icon;
	self.use_custom_cursor = false;
	if (self.pointer_in_window) self.apply_cursor();
}

<* Show a bitmap cursor. @return? egui_winit::OS_ERROR : "Windows refused the bitmap" *>
fn void? Window.set_custom_cursor(&self, CustomCursorImage* image) @dynamic
{
	ffi::Handle cursor = create_icon_from_rgba(image.rgba, image.size[0], image.size[1], false, image.hotspot[0], image.hotspot[1]);
	if (!cursor) return egui_winit::OS_ERROR~;
	if (self.custom_cursor) ffi::destroy_cursor(self.custom_cursor);
	self.custom_cursor = cursor;
	self.use_custom_cursor = true;
	if (self.pointer_in_window) self.apply_cursor();
}

<* Apply the cursor (icon, custom or hidden) now. Called from WM_SETCURSOR too. *>
fn void Window.apply_cursor(&self)
{
	if (!self.cursor_visible)
	{
		ffi::set_cursor(null);
		return;
	}
	if (self.use_custom_cursor && self.custom_cursor)
	{
		ffi::set_cursor(self.custom_cursor);
		return;
	}
	uint idc = cursor_icon_to_idc(self.cursor);
	ffi::set_cursor(idc ? ffi::load_cursor_w(null, ffi::make_int_resource(idc)) : null);
}

<* Open a URL with the user's default handler. *>
fn void Window.open_url(&self, String url) @dynamic => egui_win32::open_url(self.handle, url);

<* Attach (or detach, with null) the State that receives this window's events. *>
fn void Window.attach_state(&self, State* state) @dynamic
{
	self.state = state;
	if (state && self.accesskit) state.init_accesskit(self.accesskit);
}

// ---------------------------------------------------------------------------------------------------------------------
// Monitors

<* The MonitorHandle of an HMONITOR. *>
fn MonitorHandle? monitor_handle(ffi::Handle monitor) @local
{
	ffi::MonitorInfoExW info = { .cb_size = ffi::MonitorInfoExW::size };
	if (!monitor || !ffi::get_monitor_info_w(monitor, &info)) return egui_winit::NOT_SUPPORTED~;
	uint dpi_x, dpi_y;
	if (ffi::get_dpi_for_monitor(monitor, 0, &dpi_x, &dpi_y) != 0) dpi_x = ffi::USER_DEFAULT_SCREEN_DPI;
	char[220] devmode; // DEVMODEW
	devmode[68] = 220; // dmSize
	uint hz = 0;
	if (ffi::enum_display_settings_w(&info.device, ffi::ENUM_CURRENT_SETTINGS, &devmode)) hz = *(uint*)&devmode[184]; // dmDisplayFrequency
	return {
		.position = { info.rc_monitor.left, info.rc_monitor.top },
		.size = { (uint)(info.rc_monitor.right - info.rc_monitor.left), (uint)(info.rc_monitor.bottom - info.rc_monitor.top) },
		.scale_factor = (double)dpi_x / (double)ffi::USER_DEFAULT_SCREEN_DPI,
		.refresh_rate_millihertz = hz > 1 ? hz * 1000 : 0,
	};
}

<* The monitor the window is mostly on. @return? egui_winit::NOT_SUPPORTED *>
fn MonitorHandle? Window.current_monitor(&self) @dynamic
{
	return monitor_handle(ffi::monitor_from_window(self.handle, ffi::MONITOR_DEFAULTTONEAREST));
}

<* All monitors (primary first), allocated with `allocator`. *>
fn MonitorHandle[] Window.available_monitors(&self, Allocator allocator) @dynamic => egui_win32::available_monitors(allocator);

<* All monitors (primary first), allocated with `allocator`. *>
fn MonitorHandle[] available_monitors(Allocator allocator)
{
	List{MonitorHandle} list;
	list.init(tmem);
	@pool()
	{
		List{MonitorHandle} found;
		found.init(tmem);
		ffi::enum_display_monitors(null, null, fn int(ffi::Handle monitor, ffi::Handle hdc, ffi::WinRect* rect, iptr data) {
			List{MonitorHandle}* out = (List{MonitorHandle}*)data;
			if (try m = monitor_handle(monitor)) out.push(m);
			return 1;
		}, (iptr)&found);
		MonitorHandle[] result = alloc::new_array(allocator, MonitorHandle, (sz)found.len());
		usz n = 0;
		// The primary monitor is the one at the origin.
		foreach (m : found) if (m.position == { 0, 0 }) result[n++] = m;
		foreach (m : found) if (m.position != { 0, 0 }) result[n++] = m;
		return result;
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Window creation

<*
 Create a window for a viewport: egui_winit's `create_winit_window_attributes` turned into `WindowOptions`, then the
 rest of the builder applied to the new window (`apply_viewport_builder_to_window`). Rust: `egui_winit::create_window`
 (which also takes the event loop; here the window is pumped by `Window.pump_events`).
 `self` must stay at the same address until `destroy()`.
 @return? CLASS_REGISTRATION_FAILED, WINDOW_CREATION_FAILED
*>
fn void? create_window(Window* self, Context* egui_ctx, ViewportBuilder* viewport_builder)
{
	@pool()
	{
		WindowAttributes attrs = egui_winit::create_winit_window_attributes(egui_ctx, viewport_builder);
		attrs = egui_winit::apply_monitor_to_window_attributes(attrs, viewport_builder, available_monitors(tmem));
		self.init({
			.title = attrs.title,
			.inner_size = attrs.has_inner_size ? attrs.inner_size : (Vec2){ 800, 600 },
			.min_inner_size = attrs.has_min_inner_size ? attrs.min_inner_size : (Vec2){},
			.resizable = attrs.resizable,
			.visible = false,
			.decorations = attrs.decorations,
			.transparent = attrs.transparent,
		})!;
		apply_window_attributes(self, &attrs);
		// The builder's sizes again, now that the window's monitor (and so its scale) is known.
		egui_winit::apply_viewport_builder_to_window(egui_ctx, self, viewport_builder);
		if (attrs.has_fullscreen) self.set_fullscreen(&attrs.fullscreen);
		if (attrs.visible)
		{
			if (attrs.active)
			{
				self.show();
			}
			else
			{
				ffi::show_window(self.handle, ffi::SW_SHOWNOACTIVATE);
			}
		}
	};
}

<* The attributes `WindowOptions` has no field for. *>
fn void apply_window_attributes(Window* self, WindowAttributes* attrs) @local
{
	if (attrs.has_max_inner_size)
	{
		float ppp = self.pixels_per_point();
		self.set_max_inner_size({ (uint)(attrs.max_inner_size.x * ppp + 0.5f), (uint)(attrs.max_inner_size.y * ppp + 0.5f) });
	}
	if (attrs.has_position)
	{
		float ppp = self.pixels_per_point();
		self.set_outer_position({ (int)(attrs.position.x * ppp), (int)(attrs.position.y * ppp) });
	}
	if (attrs.enabled_buttons != egui_winit::WINDOW_BUTTONS_ALL) self.set_enabled_buttons(attrs.enabled_buttons);
	if (attrs.window_level != NORMAL) self.set_window_level(attrs.window_level);
	if (attrs.has_window_icon) self.set_window_icon(&attrs.window_icon);
	if (!attrs.drag_and_drop)
	{
		self.revoke_drop_target();
		ffi::drag_accept_files(self.handle, 0);
	}
	if (attrs.skip_taskbar)
	{
		iptr ex = ffi::get_window_long_ptr_w(self.handle, ffi::GWL_EXSTYLE);
		ffi::set_window_long_ptr_w(self.handle, ffi::GWL_EXSTYLE, (ex & ~(iptr)ffi::WS_EX_APPWINDOW) | 0x80); // WS_EX_TOOLWINDOW
	}
	if (attrs.maximized) self.set_maximized(true);
}
