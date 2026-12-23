<*
 egui_sdl3: the `egui_winit::WinitWindow` and `ClipboardBackend` side of `Window`, monitors, and `create_window`.

 SDL window coordinates are points on macOS and physical pixels elsewhere; egui_winit wants physical pixels, so
 positions and sizes are converted with `pixel_density()`. Clipboard images travel as "image/bmp" (SDL converts that
 to and from CF_DIB on Windows). Not available through SDL3: enabled window buttons, content protection, setting
 the theme, resize increments, mouse passthrough and ALWAYS_ON_BOTTOM.
*>
module egui_sdl3 @feat(EGUI_SDL3);
import egui, emath, egui_winit, sdl3, sdl3::stdinc, std::io, std::math @norecurse;

<* Native pixels per point: SDL_GetWindowDisplayScale. *>
fn double Window.scale_factor(&self) @dynamic => self.pixels_per_point();

<* The drawable size, physical pixels. *>
fn uint[<2>] Window.inner_size(&self) @dynamic
{
	if (!self.handle) return { 0, 0 };
	int w, h;
	sdl3::getWindowSizeInPixels(self.handle, &w, &h);
	return { (uint)math::max(w, 0), (uint)math::max(h, 0) };
}

<* The window size including its border, physical pixels. *>
fn uint[<2>] Window.outer_size(&self) @dynamic
{
	if (!self.handle) return { 0, 0 };
	int w, h, t, l, b, r;
	sdl3::getWindowSize(self.handle, &w, &h);
	if (!sdl3::getWindowBordersSize(self.handle, &t, &l, &b, &r)) t = l = b = r = 0;
	float d = self.pixel_density();
	return { (uint)math::max((int)((float)(w + l + r) * d + 0.5f), 0), (uint)math::max((int)((float)(h + t + b) * d + 0.5f), 0) };
}

<* The client area's top-left corner on the desktop, physical pixels. @return? egui_winit::NOT_SUPPORTED : "e.g. on Wayland" *>
fn int[<2>]? Window.inner_position(&self) @dynamic
{
	int x, y;
	if (!self.handle || !sdl3::getWindowPosition(self.handle, &x, &y)) return egui_winit::NOT_SUPPORTED~;
	float d = self.pixel_density();
	return { (int)((float)x * d), (int)((float)y * d) };
}

<* The window's top-left corner including the border, physical pixels. @return? egui_winit::NOT_SUPPORTED *>
fn int[<2>]? Window.outer_position(&self) @dynamic
{
	int x, y, t, l, b, r;
	if (!self.handle || !sdl3::getWindowPosition(self.handle, &x, &y)) return egui_winit::NOT_SUPPORTED~;
	if (!sdl3::getWindowBordersSize(self.handle, &t, &l, &b, &r)) t = l = 0;
	float d = self.pixel_density();
	return { (int)((float)(x - l) * d), (int)((float)(y - t) * d) };
}

<* Move the window's top-left corner (including the border) to `pos`, physical pixels. *>
fn void Window.set_outer_position(&self, int[<2>] pos) @dynamic
{
	if (!self.handle) return;
	int t, l, b, r;
	if (!sdl3::getWindowBordersSize(self.handle, &t, &l, &b, &r)) t = l = 0;
	float d = self.pixel_density();
	sdl3::setWindowPosition(self.handle, (int)((float)pos.x / d) + l, (int)((float)pos.y / d) + t);
}

<* The title (borrowed). *>
fn String Window.title(&self) @dynamic => self.title_;
<* Is the window shown? *>
fn bool? Window.is_visible(&self) @dynamic => self.handle && !self.flags().hidden;

<* Show or hide the window. *>
fn void Window.set_visible(&self, bool visible) @dynamic
{
	if (!self.handle) return;
	if (visible)
	{
		self.show();
	}
	else
	{
		sdl3::hideWindow(self.handle);
	}
}

<* Ask for a transparent window: SDL decides this at creation only (no-op). *>
fn void Window.set_transparent(&self, bool transparent) @dynamic {}

<* Resize the drawable area to `size` physical pixels (SDL applies it at once: returns true). *>
fn bool Window.request_inner_size(&self, uint[<2>] size) @dynamic
{
	if (!self.handle) return false;
	float d = self.pixel_density();
	sdl3::setWindowSize(self.handle, math::max((int)((float)size.x / d + 0.5f), 1), math::max((int)((float)size.y / d + 0.5f), 1));
	return true;
}

<* The smallest client area, physical pixels (zero = none). *>
fn void Window.set_min_inner_size(&self, uint[<2>] size) @dynamic
{
	self.min_inner_size = (Vec2){ (float)size.x, (float)size.y } / self.pixels_per_point();
	self.apply_size_limits();
}

<* The largest client area, physical pixels (zero = none). *>
fn void Window.set_max_inner_size(&self, uint[<2>] size) @dynamic
{
	self.max_inner_size = (Vec2){ (float)size.x, (float)size.y } / self.pixels_per_point();
	self.apply_size_limits();
}

<* Can the user resize the window? *>
fn void Window.set_resizable(&self, bool resizable) @dynamic
{
	if (self.handle) sdl3::setWindowResizable(self.handle, resizable);
}

<* Enter (borderless desktop) fullscreen on a monitor (the window's own if `has_monitor` is false), or leave it (null). *>
fn void Window.set_fullscreen(&self, Fullscreen* fullscreen) @dynamic
{
	if (!self.handle) return;
	if (fullscreen && fullscreen.has_monitor)
	{
		// Move onto the monitor first: SDL fullscreens on the window's display.
		MonitorHandle m = fullscreen.monitor;
		float d = m.scale_factor > 0 && env::DARWIN ? (float)m.scale_factor : 1.0f;
		sdl3::setWindowPosition(self.handle, (int)((float)m.position.x / d) + 1, (int)((float)m.position.y / d) + 1);
	}
	self.set_fullscreen_on(fullscreen != null);
}

<* Always on top or normal; ALWAYS_ON_BOTTOM is not available. *>
fn void Window.set_window_level(&self, WindowLevel level) @dynamic
{
	if (self.handle) sdl3::setWindowAlwaysOnTop(self.handle, level == ALWAYS_ON_TOP);
}

<* Set the window icon (null: SDL keeps the current one). *>
fn void Window.set_window_icon(&self, IconData* icon) @dynamic
{
	if (!self.handle || !icon || icon.rgba.len < (usz)icon.width * icon.height * 4) return;
	SdlSurface* surface = sdl3::createSurfaceFrom((int)icon.width, (int)icon.height, RGBA32, icon.rgba.ptr, (int)icon.width * 4);
	if (!surface) return;
	sdl3::setWindowIcon(self.handle, surface);
	sdl3::destroySurface(surface);
}

<* Place the IME candidate window next to this area (physical pixels, relative to the client area). *>
fn void Window.set_ime_cursor_area(&self, int[<2>] position, uint[<2>] size) @dynamic
{
	if (!self.handle) return;
	float d = self.pixel_density();
	SdlRect area = { (int)((float)position.x / d), (int)((float)position.y / d), (int)((float)size.x / d) + 1, (int)((float)size.y / d) + 1 };
	sdl3::setTextInputArea(self.handle, &area, 0);
}

<*
 Allow the IME. Desktops keep SDL text input on (it carries all typed text); where SDL would show a screen
 keyboard, text input runs only while the IME is allowed.
*>
fn void Window.set_ime_allowed(&self, bool allowed) @dynamic
{
	if (self.screen_keyboard) self.set_text_input(allowed);
}

<* Bring the window to the front and give it keyboard focus. *>
fn void Window.focus_window(&self) @dynamic => self.focus();

<* Flash the taskbar entry / bounce the dock icon (RESET stops it). *>
fn void Window.request_user_attention(&self, UserAttentionType attention) @dynamic
{
	if (!self.handle) return;
	switch (attention)
	{
		case CRITICAL: sdl3::flashWindow(self.handle, UNTIL_FOCUSED);
		case INFORMATIONAL: sdl3::flashWindow(self.handle, BRIEFLY);
		case RESET: sdl3::flashWindow(self.handle, CANCEL);
	}
}

<* The system theme (SDL_GetSystemTheme; UNKNOWN counts as DARK). *>
fn SystemTheme Window.theme(&self) @dynamic => sdl3::getSystemTheme() == LIGHT ? SystemTheme.LIGHT : SystemTheme.DARK;

<* Move the mouse cursor to client pixel `position`. @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn void? Window.set_cursor_position(&self, int[<2>] position) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	float d = self.pixel_density();
	sdl3::warpMouseInWindow(self.handle, (float)position.x / d, (float)position.y / d);
}

<* Confine (mouse grab), lock (relative mouse mode) or release the cursor. @return? egui_winit::NOT_SUPPORTED *>
fn void? Window.set_cursor_grab(&self, CursorGrab grab) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	bool ok = sdl3::setWindowRelativeMouseMode(self.handle, grab == LOCKED);
	ok = sdl3::setWindowMouseGrab(self.handle, grab == CONFINED) && ok;
	if (!ok) return egui_winit::NOT_SUPPORTED~;
}

<* Show or hide the cursor over the window. *>
fn void Window.set_cursor_visible(&self, bool visible) @dynamic
{
	if (self.cursor_visible == visible) return;
	self.cursor_visible = visible;
	if (visible)
	{
		sdl3::showCursor();
	}
	else
	{
		sdl3::hideCursor();
	}
}

<* Mouse passthrough is not available in SDL3. @return? egui_winit::NOT_SUPPORTED *>
fn void? Window.set_cursor_hittest(&self, bool hittest) @dynamic
{
	if (hittest) return;
	return egui_winit::NOT_SUPPORTED~;
}

<* Move the window with the pointer (emulated, see `begin_drag`). *>
fn void? Window.drag_window(&self) @dynamic => self.begin_drag(MOVE, NORTH);

<* Resize the window with the pointer from an edge or corner (emulated, see `begin_drag`). *>
fn void? Window.drag_resize_window(&self, ResizeDirection direction) @dynamic => self.begin_drag(RESIZE, direction);

<* Show this cursor over the window (NONE is handled by State through `set_cursor_visible`). *>
fn void Window.set_cursor(&self, CursorIcon icon) @dynamic
{
	self.cursor_icon = icon;
	self.apply_cursor();
}

<* Show a bitmap cursor (SDL_CreateColorCursor). @return? egui_winit::OS_ERROR *>
fn void? Window.set_custom_cursor(&self, CustomCursorImage* image) @dynamic
{
	SdlSurface* surface = sdl3::createSurfaceFrom(image.size[0], image.size[1], RGBA32, image.rgba.ptr, (int)image.size[0] * 4);
	if (!surface) return egui_winit::OS_ERROR~;
	defer sdl3::destroySurface(surface);
	SdlCursor* cursor = sdl3::createColorCursor(surface, image.hotspot[0], image.hotspot[1]);
	if (!cursor) return egui_winit::OS_ERROR~;
	sdl3::setCursor(cursor);
	if (self.custom_cursor) sdl3::destroyCursor(self.custom_cursor);
	self.custom_cursor = cursor;
}

<* Show `cursor_icon` (system cursors are created on first use). *>
fn void Window.apply_cursor(&self)
{
	if (self.cursor_icon == NONE) return;
	SdlCursor** slot = &self.cursors[self.cursor_icon.ordinal];
	if (!*slot) *slot = sdl3::createSystemCursor(cursor_icon_to_system(self.cursor_icon));
	if (*slot) sdl3::setCursor(*slot);
}

<* Open a URL with the user's default handler. *>
fn void Window.open_url(&self, String url) @dynamic => egui_sdl3::open_url(url);

<* Attach (or detach, with null) the State that receives this window's events. *>
fn void Window.attach_state(&self, State* state) @dynamic { self.state = state; }

// ---------------------------------------------------------------------------------------------------------------------
// Clipboard

<* The clipboard text. @return? egui_winit::CONTENT_NOT_AVAILABLE : "the clipboard holds no text" *>
fn String? Window.get_text(&self, Allocator allocator) @dynamic
{
	if (!sdl3::hasClipboardText()) return egui_winit::CONTENT_NOT_AVAILABLE~;
	return clipboard_text(allocator) ?? egui_winit::CONTENT_NOT_AVAILABLE~;
}

<* Put text on the clipboard. @return? egui_winit::UNKNOWN_CLIPBOARD_ERROR *>
fn void? Window.set_text(&self, String text) @dynamic
{
	@pool()
	{
		if (!sdl3::setClipboardText(text.zstr_tcopy())) return egui_winit::UNKNOWN_CLIPBOARD_ERROR~;
	};
}

<* The clipboard image (image/bmp). @return? egui_winit::CONTENT_NOT_AVAILABLE, egui_winit::CONVERSION_FAILURE *>
fn ClipboardImage? Window.get_image(&self, Allocator allocator) @dynamic
{
	if (!sdl3::hasClipboardData("image/bmp")) return egui_winit::CONTENT_NOT_AVAILABLE~;
	usz size;
	char* data = sdl3::getClipboardData("image/bmp", &size);
	if (!data) return egui_winit::CONTENT_NOT_AVAILABLE~;
	defer stdinc::free(data);
	return egui_winit::image_data_from_bmp(allocator, data[:size]);
}

<* The image/bmp offered on the clipboard and the allocator of its bytes (the window's that set it). *>
struct ClipboardBmp @local
{
	char[] data;
	Allocator allocator;
}
ClipboardBmp g_clipboard_bmp @local; // offered until SDL's cleanup callback

<*
 Put an image on the clipboard (as image/bmp; the bytes are allocated with the window's allocator until SDL releases
 them). @return? egui_winit::UNKNOWN_CLIPBOARD_ERROR
*>
fn void? Window.set_image(&self, ClipboardImage image) @dynamic
{
	char[] bmp = egui_winit::bmp_from_image_data(self.allocator, image);
	char*[1] mime_types = { "image/bmp" };
	bool ok = sdl3::setClipboardData(
		fn void*(void* user, char* mime_type, usz* size) {
			ClipboardBmp* bmp = user;
			*size = bmp.data.len;
			return bmp.data.ptr;
		},
		fn void(void* user) {
			ClipboardBmp* bmp = user;
			if (bmp.data.ptr) alloc::free(bmp.allocator, bmp.data.ptr);
			*bmp = {};
		},
		&g_clipboard_bmp, &mime_types, 1);
	if (!ok)
	{
		alloc::free(self.allocator, bmp.ptr);
		return egui_winit::UNKNOWN_CLIPBOARD_ERROR~;
	}
	// SDL ran the cleanup of the previous data inside setClipboardData; only now can the new data take its place.
	g_clipboard_bmp = { bmp, self.allocator };
}

<* The primary selection (X11 / Wayland). @return? egui_winit::CONTENT_NOT_AVAILABLE *>
fn String? Window.get_primary_text(&self, Allocator allocator) @dynamic
{
	if (!sdl3::hasPrimarySelectionText()) return egui_winit::CONTENT_NOT_AVAILABLE~;
	ZString s = (ZString)sdl3::getPrimarySelectionText();
	if (!s) return egui_winit::CONTENT_NOT_AVAILABLE~;
	defer stdinc::free(s);
	return s.str_view().copy(allocator);
}

<* Set the primary selection (X11 / Wayland). @return? egui_winit::CLIPBOARD_NOT_SUPPORTED *>
fn void? Window.set_primary_text(&self, String text) @dynamic
{
	@pool()
	{
		if (!sdl3::setPrimarySelectionText(text.zstr_tcopy())) return egui_winit::CLIPBOARD_NOT_SUPPORTED~;
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Monitors

<* The MonitorHandle of an SDL display (position and size in physical pixels). *>
fn MonitorHandle monitor_handle(SdlDisplayID id) @local
{
	SdlRect r;
	sdl3::getDisplayBounds(id, &r);
	SdlDisplayMode* mode = sdl3::getCurrentDisplayMode(id);
	float density = mode && mode.pixel_density > 0 ? mode.pixel_density : 1.0f;
	float content = sdl3::getDisplayContentScale(id);
	MonitorHandle m = { .position = { (int)((float)r.x * density), (int)((float)r.y * density) },
	                    .size = { (uint)((float)r.w * density), (uint)((float)r.h * density) },
	                    .scale_factor = (double)((content > 0 ? content : 1.0f) * density) };
	if (mode && mode.refresh_rate > 0) m.refresh_rate_millihertz = (uint)(mode.refresh_rate * 1000.0f + 0.5f);
	return m;
}

<* All monitors (primary first), allocated with `allocator`. SDL must be initialised (a Window exists). *>
fn MonitorHandle[] available_monitors(Allocator allocator)
{
	if (g_init_count <= 0) return {};
	int count;
	SdlDisplayID* ids = sdl3::getDisplays(&count);
	if (!ids) return {};
	defer stdinc::free(ids);
	SdlDisplayID primary = sdl3::getPrimaryDisplay();
	MonitorHandle[] result = alloc::new_array(allocator, MonitorHandle, (sz)count);
	usz n = 0;
	if (primary) result[n++] = monitor_handle(primary);
	for (int i = 0; i < count; i++)
	{
		if (ids[i] != primary && n < result.len) result[n++] = monitor_handle(ids[i]);
	}
	return result[:n];
}

<* All monitors (primary first), allocated with `allocator`. *>
fn MonitorHandle[] Window.available_monitors(&self, Allocator allocator) @dynamic => egui_sdl3::available_monitors(allocator);

<* The monitor the window is on. @return? egui_winit::NOT_SUPPORTED *>
fn MonitorHandle? Window.current_monitor(&self) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	SdlDisplayID id = sdl3::getDisplayForWindow(self.handle);
	if (!id) return egui_winit::NOT_SUPPORTED~;
	return monitor_handle(id);
}

// ---------------------------------------------------------------------------------------------------------------------
// Window creation

<*
 Create a window for a viewport (egui_winit's `create_winit_window_attributes` turned into `WindowOptions`, then
 `apply_viewport_builder_to_window`). Rust: `egui_winit::create_window`. `self` must stay at the same address until
 `destroy()`. `options` gives the SDL-only settings (graphics API, GL buffers); its title, sizes and flags are
 replaced by the builder's.
 @return? SDL_INIT_FAILED, WINDOW_CREATION_FAILED, GL_CONTEXT_FAILED, TOO_MANY_WINDOWS
*>
fn void? create_window(Window* self, Context* egui_ctx, ViewportBuilder* viewport_builder, WindowOptions options = DEFAULT_WINDOW_OPTIONS,
	Allocator allocator = mem)
{
	WindowAttributes attrs = egui_winit::create_winit_window_attributes(egui_ctx, viewport_builder);
	options.title = attrs.title;
	options.inner_size = attrs.has_inner_size ? attrs.inner_size : options.inner_size;
	options.min_inner_size = attrs.has_min_inner_size ? attrs.min_inner_size : (Vec2){};
	options.resizable = attrs.resizable;
	options.decorations = attrs.decorations;
	options.transparent = attrs.transparent;
	options.visible = false;
	self.init(options, allocator)!;
	@pool()
	{
		attrs = egui_winit::apply_monitor_to_window_attributes(attrs, viewport_builder, available_monitors(tmem));
	};
	if (attrs.has_max_inner_size) self.max_inner_size = attrs.max_inner_size;
	self.apply_size_limits();
	if (attrs.window_level != NORMAL) self.set_window_level(attrs.window_level);
	if (attrs.has_window_icon) self.set_window_icon(&attrs.window_icon);
	if (attrs.maximized) self.set_maximized(true);
	egui_winit::apply_viewport_builder_to_window(egui_ctx, self, viewport_builder);
	if (attrs.has_fullscreen) self.set_fullscreen(&attrs.fullscreen);
	if (attrs.visible) self.show();
}
