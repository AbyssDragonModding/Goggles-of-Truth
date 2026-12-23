<*
 egui_glfw: the `egui_winit::WinitWindow` and `ClipboardBackend` side of `Window`, monitors, and `create_window`.

 GLFW measures windows in "screen coordinates": physical pixels on Windows and X11, points on macOS. egui_winit wants
 physical pixels, so positions and sizes are converted with `framebuffer_scale()` (1 except on Retina Macs).
 Not available through GLFW: IME control, ALWAYS_ON_BOTTOM, taskbar/enabled buttons, content protection, the theme,
 resize increments and clipboard images.
*>
module egui_glfw @feat(EGUI_GLFW & !WASM);
import egui, emath, egui_winit, glfw, std::io, std::math @norecurse;

<* Native pixels per point: the window's content scale. *>
fn double Window.scale_factor(&self) @dynamic => self.pixels_per_point();

<* The framebuffer size, physical pixels. *>
fn uint[<2>] Window.inner_size(&self) @dynamic
{
	sz[<2>] fb = self.framebuffer_size();
	return { (uint)fb.x, (uint)fb.y };
}

<* The size of the window including its frame, physical pixels. *>
fn uint[<2>] Window.outer_size(&self) @dynamic
{
	if (!self.handle) return { 0, 0 };
	CInt l, t, r, b;
	glfw::getWindowFrameSize(self.handle, &l, &t, &r, &b);
	int[<2>] s = self.screen_size() + { l + r, t + b };
	float f = self.framebuffer_scale();
	return { (uint)math::max((int)(s.x * f + 0.5f), 0), (uint)math::max((int)(s.y * f + 0.5f), 0) };
}

<* The client area's top-left corner on the desktop, physical pixels. @return? egui_winit::NOT_SUPPORTED : "on Wayland" *>
fn int[<2>]? Window.inner_position(&self) @dynamic
{
	if (!self.handle || is_wayland()) return egui_winit::NOT_SUPPORTED~;
	CInt x, y;
	glfw::getWindowPos(self.handle, &x, &y);
	float f = self.framebuffer_scale();
	return { (int)(x * f), (int)(y * f) };
}

<* The window's top-left corner including the frame, physical pixels. @return? egui_winit::NOT_SUPPORTED : "on Wayland" *>
fn int[<2>]? Window.outer_position(&self) @dynamic
{
	if (!self.handle || is_wayland()) return egui_winit::NOT_SUPPORTED~;
	CInt x, y, l, t, r, b;
	glfw::getWindowPos(self.handle, &x, &y);
	glfw::getWindowFrameSize(self.handle, &l, &t, &r, &b);
	float f = self.framebuffer_scale();
	return { (int)((float)(x - l) * f), (int)((float)(y - t) * f) };
}

<* Move the window's top-left corner (including the frame) to `pos`, physical pixels. No-op on Wayland. *>
fn void Window.set_outer_position(&self, int[<2>] pos) @dynamic
{
	if (!self.handle || is_wayland()) return;
	CInt l, t, r, b;
	glfw::getWindowFrameSize(self.handle, &l, &t, &r, &b);
	float f = self.framebuffer_scale();
	glfw::setWindowPos(self.handle, (CInt)(pos.x / f) + l, (CInt)(pos.y / f) + t);
}

<* The title (borrowed). *>
fn String Window.title(&self) @dynamic => self.title_;
<* On a monitor (glfwSetWindowMonitor)? *>
fn bool Window.is_fullscreen(&self) @dynamic => self.fullscreen;
<* Is the window shown (GLFW_VISIBLE)? *>
fn bool? Window.is_visible(&self) @dynamic => self.handle && glfw::getWindowAttrib(self.handle, glfw::VISIBLE) != 0;

<* Show or hide the window. *>
fn void Window.set_visible(&self, bool visible) @dynamic
{
	if (!self.handle) return;
	if (visible)
	{
		glfw::showWindow(self.handle);
	}
	else
	{
		glfw::hideWindow(self.handle);
	}
}

<* Resize the framebuffer to `size` physical pixels (GLFW applies it at once: returns true). *>
fn bool Window.request_inner_size(&self, uint[<2>] size) @dynamic
{
	if (!self.handle) return false;
	float f = self.framebuffer_scale();
	glfw::setWindowSize(self.handle, math::max((CInt)(size.x / f + 0.5f), 1), math::max((CInt)(size.y / f + 0.5f), 1));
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

<* Can the user resize the window (GLFW_RESIZABLE)? *>
fn void Window.set_resizable(&self, bool resizable) @dynamic
{
	if (self.handle) glfw::setWindowAttrib(self.handle, glfw::RESIZABLE, resizable ? glfw::TRUE : glfw::FALSE);
}

<* Enter fullscreen on a monitor (the window's own if `fullscreen.has_monitor` is false), or leave it (null). *>
fn void Window.set_fullscreen(&self, Fullscreen* fullscreen) @dynamic
{
	if (!fullscreen)
	{
		self.set_fullscreen_on(false);
		return;
	}
	glfw::GlfwMonitor* monitor = null;
	if (fullscreen.has_monitor)
	{
		monitor = find_glfw_monitor(fullscreen.monitor.position);
	}
	else if (try m = self.current_monitor())
	{
		monitor = find_glfw_monitor(m.position);
	}
	self.set_fullscreen_on(true, monitor);
}

<* Always on top (GLFW_FLOATING) or normal; ALWAYS_ON_BOTTOM is not available. *>
fn void Window.set_window_level(&self, WindowLevel level) @dynamic
{
	if (self.handle) glfw::setWindowAttrib(self.handle, glfw::FLOATING, level == ALWAYS_ON_TOP ? glfw::TRUE : glfw::FALSE);
}

<* Set the window icon (null: the default). macOS has no window icons (GLFW ignores it there). *>
fn void Window.set_window_icon(&self, IconData* icon) @dynamic
{
	if (!self.handle || env::DARWIN) return;
	if (!icon)
	{
		glfw::setWindowIcon(self.handle, 0, null);
		return;
	}
	glfw::GlfwImage image = { (CInt)icon.width, (CInt)icon.height, (ZString)icon.rgba.ptr };
	glfw::setWindowIcon(self.handle, 1, &image);
}

<* Bring the window to the front and give it keyboard focus. *>
fn void Window.focus_window(&self) @dynamic => self.focus();

<* Flash the taskbar entry / bounce the dock icon (RESET: nothing to stop in GLFW). *>
fn void Window.request_user_attention(&self, UserAttentionType attention) @dynamic
{
	if (self.handle && attention != RESET) glfw::requestWindowAttention(self.handle);
}

<* Move the mouse cursor to client pixel `position`. @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn void? Window.set_cursor_position(&self, int[<2>] position) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	float f = self.framebuffer_scale();
	glfw::setCursorPos(self.handle, (double)position.x / f, (double)position.y / f);
}

<* Confine (GLFW_CURSOR_CAPTURED), lock (GLFW_CURSOR_DISABLED) or release the cursor. @return? egui_winit::NOT_SUPPORTED *>
fn void? Window.set_cursor_grab(&self, CursorGrab grab) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	switch (grab)
	{
		case NONE: glfw::setInputMode(self.handle, glfw::CURSOR, self.cursor_visible ? glfw::CURSOR_NORMAL : glfw::CURSOR_HIDDEN);
		case CONFINED: glfw::setInputMode(self.handle, glfw::CURSOR, glfw::CURSOR_CAPTURED);
		case LOCKED: glfw::setInputMode(self.handle, glfw::CURSOR, glfw::CURSOR_DISABLED);
	}
}

<* Show or hide the cursor over the window. *>
fn void Window.set_cursor_visible(&self, bool visible) @dynamic
{
	if (self.cursor_visible == visible) return;
	self.cursor_visible = visible;
	if (self.handle) glfw::setInputMode(self.handle, glfw::CURSOR, visible ? glfw::CURSOR_NORMAL : glfw::CURSOR_HIDDEN);
}

<* Let mouse events pass through the window (GLFW_MOUSE_PASSTHROUGH). @return? egui_winit::NOT_SUPPORTED *>
fn void? Window.set_cursor_hittest(&self, bool hittest) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	glfw::setWindowAttrib(self.handle, glfw::MOUSE_PASSTHROUGH, hittest ? glfw::FALSE : glfw::TRUE);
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

<* Show a bitmap cursor (glfwCreateCursor). @return? egui_winit::OS_ERROR *>
fn void? Window.set_custom_cursor(&self, CustomCursorImage* image) @dynamic
{
	if (!self.handle) return egui_winit::OS_ERROR~;
	glfw::GlfwImage img = { image.size[0], image.size[1], (ZString)image.rgba.ptr };
	glfw::GlfwCursor* cursor = glfw::createCursor(&img, image.hotspot[0], image.hotspot[1]);
	if (!cursor) return egui_winit::OS_ERROR~;
	glfw::setCursor(self.handle, cursor);
	if (self.custom_cursor) glfw::destroyCursor(self.custom_cursor);
	self.custom_cursor = cursor;
}

<* Show `cursor_icon` (standard cursors are created on first use). *>
fn void Window.apply_cursor(&self)
{
	if (!self.handle) return;
	CInt shape = cursor_icon_to_shape(self.cursor_icon);
	if (!shape) shape = glfw::ARROW_CURSOR;
	glfw::GlfwCursor** slot = &self.cursors[self.cursor_icon.ordinal];
	if (!*slot)
	{
		// 3.4-only shapes fail (with a GLFW error) on 3.3: fall back to the arrow.
		g_quiet_errors = true;
		*slot = glfw::createStandardCursor(shape);
		if (!*slot && shape != glfw::ARROW_CURSOR) *slot = glfw::createStandardCursor(glfw::ARROW_CURSOR);
		g_quiet_errors = false;
	}
	glfw::setCursor(self.handle, *slot);
}

<* Open a URL with the user's default handler. *>
fn void Window.open_url(&self, String url) @dynamic => egui_glfw::open_url(url);

<* Attach (or detach, with null) the State that receives this window's events. *>
fn void Window.attach_state(&self, State* state) @dynamic { self.state = state; }

// ---------------------------------------------------------------------------------------------------------------------
// Clipboard (GLFW: text only)

<*
 The clipboard text. Rust: `arboard::Clipboard::get_text`.
 @return? egui_winit::CONTENT_NOT_AVAILABLE : "the clipboard holds no text"
*>
fn String? Window.get_text(&self, Allocator allocator) @dynamic
{
	if (!self.handle) return egui_winit::CONTENT_NOT_AVAILABLE~;
	g_quiet_errors = true; // GLFW reports "format unavailable" as an error
	ZString s = glfw::getClipboardString(self.handle);
	g_quiet_errors = false;
	if (!s) return egui_winit::CONTENT_NOT_AVAILABLE~;
	return s.str_view().copy(allocator);
}

<* Put text on the clipboard. @return? egui_winit::CLIPBOARD_NOT_SUPPORTED : "without a window" *>
fn void? Window.set_text(&self, String text) @dynamic
{
	if (!self.handle) return egui_winit::CLIPBOARD_NOT_SUPPORTED~;
	@pool()
	{
		glfw::setClipboardString(self.handle, text.zstr_tcopy());
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Monitors

<* GLFW screen coordinates per physical pixel of a monitor (macOS: points; elsewhere pixels). *>
fn float monitor_pixels_per_screen(glfw::GlfwMonitor* monitor) @local
{
	$if env::DARWIN:
		float x, y;
		glfw::getMonitorContentScale(monitor, &x, &y);
		return x > 0 ? x : 1.0f;
	$else
		return 1.0f;
	$endif
}

<* The MonitorHandle of a GLFW monitor. *>
fn MonitorHandle monitor_handle(glfw::GlfwMonitor* monitor) @local
{
	CInt x, y;
	glfw::getMonitorPos(monitor, &x, &y);
	float sx, sy;
	glfw::getMonitorContentScale(monitor, &sx, &sy);
	float f = monitor_pixels_per_screen(monitor);
	MonitorHandle m = { .position = { (int)(x * f), (int)(y * f) }, .scale_factor = sx > 0 ? sx : 1.0f };
	glfw::GlfwVidMode* mode = glfw::getVideoMode(monitor);
	if (mode)
	{
		m.size = { (uint)(mode.width * f), (uint)(mode.height * f) };
		m.refresh_rate_millihertz = mode.refreshRate > 0 ? (uint)mode.refreshRate * 1000 : 0;
	}
	return m;
}

<* The GLFW monitor at `position` (physical pixels), or null. *>
fn glfw::GlfwMonitor* find_glfw_monitor(int[<2>] position) @local
{
	CInt count;
	glfw::GlfwMonitor** monitors = glfw::getMonitors(&count);
	for (CInt i = 0; i < count; i++)
	{
		if (monitor_handle(monitors[i]).position == position) return monitors[i];
	}
	return null;
}

<* All monitors (primary first), allocated with `allocator`. GLFW must be initialised. *>
fn MonitorHandle[] available_monitors(Allocator allocator)
{
	if (!glfw_initialized()) return {};
	CInt count;
	glfw::GlfwMonitor** monitors = glfw::getMonitors(&count); // the primary monitor is always first
	MonitorHandle[] result = alloc::new_array(allocator, MonitorHandle, (sz)count);
	for (CInt i = 0; i < count; i++) result[i] = monitor_handle(monitors[i]);
	return result;
}

<* All monitors (primary first), allocated with `allocator`. *>
fn MonitorHandle[] Window.available_monitors(&self, Allocator allocator) @dynamic => egui_glfw::available_monitors(allocator);

<* The monitor the window's center is on (its fullscreen monitor while fullscreen). @return? egui_winit::NOT_SUPPORTED *>
fn MonitorHandle? Window.current_monitor(&self) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	glfw::GlfwMonitor* own = glfw::getWindowMonitor(self.handle);
	if (own) return monitor_handle(own);
	CInt count;
	glfw::GlfwMonitor** monitors = glfw::getMonitors(&count);
	if (!count) return egui_winit::NOT_SUPPORTED~;
	int[<2>] center = (self.inner_position() ?? (int[<2>]){ 0, 0 }) + (int[<2>]){ (int)self.inner_size().x / 2, (int)self.inner_size().y / 2 };
	for (CInt i = 0; i < count; i++)
	{
		MonitorHandle m = monitor_handle(monitors[i]);
		if (center.x >= m.position.x && center.y >= m.position.y && center.x < m.position.x + (int)m.size.x && center.y < m.position.y + (int)m.size.y) return m;
	}
	return monitor_handle(monitors[0]);
}

// ---------------------------------------------------------------------------------------------------------------------
// Window creation

<*
 Create a window for a viewport (egui_winit's `create_winit_window_attributes` turned into `WindowOptions`, then
 `apply_viewport_builder_to_window`). Rust: `egui_winit::create_window`. `self` must stay at the same address until
 `destroy()`. `options` gives the GLFW-only settings (GL context, Vulkan, X11); its title, sizes and flags are replaced
 by the builder's. The window's own copies are allocated with `allocator`.
 @return? GLFW_INIT_FAILED, WINDOW_CREATION_FAILED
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
	if (self.handle) glfw::setWindowAttrib(self.handle, glfw::FOCUS_ON_SHOW, attrs.active ? glfw::TRUE : glfw::FALSE);
	egui_winit::apply_viewport_builder_to_window(egui_ctx, self, viewport_builder);
	if (attrs.has_fullscreen) self.set_fullscreen(&attrs.fullscreen);
	if (attrs.visible) self.show();
}
