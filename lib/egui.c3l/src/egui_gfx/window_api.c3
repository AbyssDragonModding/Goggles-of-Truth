<*
 egui_gfx: the `egui_winit::WinitWindow` and `ClipboardBackend` side of `Window`, monitors, URLs, the IME (Windows),
 the native handle, and `create_window`.

 std::gfx measures windows in "screen coordinates": physical pixels on Windows and X11, points on macOS. egui_winit
 wants physical pixels, so positions and sizes are converted with `framebuffer_scale()` (1 except on Retina Macs).
 std::gfx reports one window position (its origin) and no frame extents: inner and outer position and size are the same.
 Not available through std::gfx: IME events, ALWAYS_ON_BOTTOM, taskbar/enabled buttons, content protection, the
 theme, resize increments, clipboard images, cursor hotspots and removing the window icon.
*>
module egui_gfx @feat(EGUI_GFX & !WASM);
import egui, emath, egui_winit, std::gfx, std::io, std::math @norecurse;

<* Native pixels per point: the monitor's content scale. *>
fn double Window.scale_factor(&self) @dynamic => self.pixels_per_point();

<* The framebuffer size, physical pixels. *>
fn uint[<2>] Window.inner_size(&self) @dynamic
{
	sz[<2>] fb = self.framebuffer_size();
	return { (uint)fb.x, (uint)fb.y };
}

<* The size of the window, physical pixels (std::gfx does not report the frame: the inner size). *>
fn uint[<2>] Window.outer_size(&self) @dynamic => self.inner_size();

<* The window's top-left corner on the desktop, physical pixels. @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn int[<2>]? Window.inner_position(&self) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	return (int[<2>])((Vec2)self.handle.get_origin() * self.framebuffer_scale());
}

<* The window's top-left corner on the desktop, physical pixels (std::gfx has one position: the inner one). *>
fn int[<2>]? Window.outer_position(&self) @dynamic => self.inner_position();

<* Move the window's top-left corner to `pos`, physical pixels. *>
fn void Window.set_outer_position(&self, int[<2>] pos) @dynamic
{
	if (!self.handle) return;
	self.handle.move((int[<2>])((Vec2)pos / self.framebuffer_scale()));
}

<* The title (borrowed). *>
fn String Window.title(&self) @dynamic => self.title_;
<* Fullscreen (set_fullscreen)? *>
fn bool Window.is_fullscreen(&self) @dynamic => self.handle && (self.fullscreen || self.handle.is_fullscreen());
<* Is the window shown? *>
fn bool? Window.is_visible(&self) @dynamic => self.handle && !self.handle.is_hidden();

<* Show or hide the window. *>
fn void Window.set_visible(&self, bool visible) @dynamic
{
	if (!self.handle) return;
	if (visible)
	{
		self.handle.show();
	}
	else
	{
		self.handle.hide();
	}
}

<* Resize the framebuffer to `size` physical pixels (std::gfx applies it at once: returns true). *>
fn bool Window.request_inner_size(&self, uint[<2>] size) @dynamic
{
	if (!self.handle) return false;
	float f = self.framebuffer_scale();
	self.handle.resize({ math::max((int)(size.x / f + 0.5f), 1), math::max((int)(size.y / f + 0.5f), 1) });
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

<* Can the user resize the window (GfxWindowFlags.no_resize)? *>
fn void Window.set_resizable(&self, bool resizable) @dynamic
{
	if (!self.handle) return;
	GfxWindowFlags flags = self.handle.get_flags();
	flags.no_resize = !resizable;
	self.handle.set_flags(flags);
}

<*
 Enter fullscreen on a monitor (the window is first moved to `fullscreen.monitor` when it names one), or leave it
 (null). std::gfx covers the monitor the window is on.
*>
fn void Window.set_fullscreen(&self, Fullscreen* fullscreen) @dynamic
{
	if (!self.handle) return;
	if (!fullscreen)
	{
		if (self.fullscreen) self.handle.set_fullscreen(false);
		self.fullscreen = false;
		return;
	}
	if (fullscreen.has_monitor)
	{
		if (GfxMonitor* m = find_gfx_monitor(fullscreen.monitor.position)) self.handle.move(m.origin);
	}
	self.handle.set_fullscreen(true);
	self.fullscreen = true;
}

<* Always on top (GfxWindow.set_floating) or normal; ALWAYS_ON_BOTTOM is not available. *>
fn void Window.set_window_level(&self, WindowLevel level) @dynamic
{
	if (self.handle) self.handle.set_floating(level == ALWAYS_ON_TOP);
}

<* Set the window and taskbar icon. std::gfx can not go back to the default icon: null does nothing. *>
fn void Window.set_window_icon(&self, IconData* icon) @dynamic
{
	if (!self.handle || !icon || !icon.rgba.len) return;
	(void)self.handle.set_icon(icon.rgba.ptr, (int)icon.width, (int)icon.height, RGBA8);
}

<* Bring the window to the front and give it keyboard focus. *>
fn void Window.focus_window(&self) @dynamic => self.focus();

<* Flash the taskbar entry (CRITICAL: until focused, INFORMATIONAL: briefly, RESET: stop). *>
fn void Window.request_user_attention(&self, UserAttentionType attention) @dynamic
{
	if (!self.handle) return;
	switch (attention)
	{
		case CRITICAL: self.handle.flash(UNTIL_FOCUSED);
		case INFORMATIONAL: self.handle.flash(BRIEFLY);
		case RESET: self.handle.flash(CANCEL);
	}
}

<* Move the mouse cursor to client pixel `position`. @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn void? Window.set_cursor_position(&self, int[<2>] position) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	self.handle.move_mouse((int[<2>])((Vec2)position / self.framebuffer_scale()));
}

<* Confine (capture_mouse), lock (capture + raw mouse) or release the cursor. @return? egui_winit::NOT_SUPPORTED *>
fn void? Window.set_cursor_grab(&self, CursorGrab grab) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	switch (grab)
	{
		case NONE:
			self.handle.set_capture_raw_mouse(false);
			self.handle.set_capture_mouse(false);
		case CONFINED:
			self.handle.set_capture_mouse(true);
		case LOCKED:
			self.handle.set_capture_raw_mouse(true);
	}
}

<* Show or hide the cursor over the window. *>
fn void Window.set_cursor_visible(&self, bool visible) @dynamic
{
	if (self.cursor_visible == visible) return;
	self.cursor_visible = visible;
	if (self.handle) self.handle.show_mouse(visible);
}

<* Let mouse events pass through the window (GfxWindow.set_mouse_passthrough). @return? egui_winit::NOT_SUPPORTED *>
fn void? Window.set_cursor_hittest(&self, bool hittest) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	self.handle.set_mouse_passthrough(!hittest);
}

<* Move the window with the pointer (emulated, see `begin_drag`). *>
fn void? Window.drag_window(&self) @dynamic => self.begin_drag(MOVE, NORTH);

<* Resize the window with the pointer from an edge or corner (emulated, see `begin_drag`). *>
fn void? Window.drag_resize_window(&self, ResizeDirection direction) @dynamic => self.begin_drag(RESIZE, direction);

<* Show this cursor over the window (NONE is handled by State through `set_cursor_visible`). *>
fn void Window.set_cursor(&self, CursorIcon icon) @dynamic
{
	if (self.cursor_icon == icon && !self.custom_cursor) return;
	self.cursor_icon = icon;
	if (self.custom_cursor)
	{
		self.custom_cursor.free_mouse();
		self.custom_cursor = null;
	}
	self.apply_cursor();
}

<* Show a bitmap cursor (gfx::create_mouse; std::gfx has no hotspot, it is the image's top-left). @return? egui_winit::OS_ERROR *>
fn void? Window.set_custom_cursor(&self, CustomCursorImage* image) @dynamic
{
	if (!self.handle) return egui_winit::OS_ERROR~;
	GfxMouse* cursor = gfx::create_mouse(image.rgba.ptr, { image.size[0], image.size[1] }, RGBA8) ?? null;
	if (!cursor) return egui_winit::OS_ERROR~;
	self.handle.set_mouse(cursor);
	if (self.custom_cursor) self.custom_cursor.free_mouse();
	self.custom_cursor = cursor;
}

<* Show `cursor_icon` (or the custom cursor). *>
fn void Window.apply_cursor(&self)
{
	if (!self.handle) return;
	if (self.custom_cursor)
	{
		self.handle.set_mouse(self.custom_cursor);
		return;
	}
	self.handle.set_mouse_standard(cursor_icon_to_gfx(self.cursor_icon));
}

<* Open a URL with the user's default handler. *>
fn void Window.open_url(&self, String url) @dynamic => egui_gfx::open_url(self, url);

<* Attach (or detach, with null) the State that receives this window's events. *>
fn void Window.attach_state(&self, State* state) @dynamic { self.state = state; }

// ---------------------------------------------------------------------------------------------------------------------
// Monitors

<* The MonitorHandle of a std::gfx monitor (positions and sizes in physical pixels). *>
fn MonitorHandle monitor_handle(GfxMonitor* m)
{
	float f = env::DARWIN ? (m.pixel_ratio > 0 ? m.pixel_ratio : 1.0f) : 1.0f;
	double scale = env::DARWIN ? (double)f : (m.scale.x > 0 ? (double)m.scale.x : 1.0);
	return {
		.position = (int[<2>])((Vec2)m.origin * f),
		.size = { (uint)math::max((int)(m.mode.size.x * f), 0), (uint)math::max((int)(m.mode.size.y * f), 0) },
		.scale_factor = scale,
		.refresh_rate_millihertz = m.mode.refresh_rate > 0 ? (uint)(m.mode.refresh_rate * 1000.0f + 0.5f) : 0,
	};
}

<* The std::gfx monitor at `position` (physical pixels), or null. *>
fn GfxMonitor* find_gfx_monitor(int[<2>] position) @local
{
	foreach (m : gfx::get_monitors())
	{
		if (monitor_handle(m).position == position) return m;
	}
	return null;
}

<* All monitors (the primary first), allocated with `allocator`. std::gfx must be initialised. *>
fn MonitorHandle[] available_monitors(Allocator allocator)
{
	if (!gfx_initialized()) return {};
	GfxMonitor*[] monitors = gfx::get_monitors();
	MonitorHandle[] result = alloc::new_array(allocator, MonitorHandle, monitors.len);
	usz n = 0;
	GfxMonitor* primary = gfx::get_primary_monitor() ?? null;
	if (primary) result[n++] = monitor_handle(primary);
	foreach (m : monitors)
	{
		if (m != primary && n < result.len) result[n++] = monitor_handle(m);
	}
	return result[:n];
}

<* All monitors (the primary first), allocated with `allocator`. *>
fn MonitorHandle[] Window.available_monitors(&self, Allocator allocator) @dynamic => egui_gfx::available_monitors(allocator);

<* The monitor the window is on. @return? egui_winit::NOT_SUPPORTED *>
fn MonitorHandle? Window.current_monitor(&self) @dynamic
{
	if (!self.handle) return egui_winit::NOT_SUPPORTED~;
	GfxMonitor* m = self.handle.find_monitor() ?? (gfx::get_primary_monitor() ?? null);
	if (!m) return egui_winit::NOT_SUPPORTED~;
	return monitor_handle(m);
}

// ---------------------------------------------------------------------------------------------------------------------
// Window creation

<*
 Create a window for a viewport (egui_winit's `create_winit_window_attributes` turned into `WindowOptions`, then
 `apply_viewport_builder_to_window`). Rust: `egui_winit::create_window`. `self` must stay at the same address until
 `destroy()`. `options` gives the std::gfx-only settings (graphics, GL buffers); its title, sizes and flags are
 replaced by the builder's. The window's own copies are allocated with `allocator`.
 @return? GFX_INIT_FAILED, WINDOW_CREATION_FAILED, TOO_MANY_WINDOWS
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

// ---------------------------------------------------------------------------------------------------------------------
// Windows: native handle, clipboard (egui_win32's, which sizes the memory block right), URLs, IME, button state.

module egui_gfx @feat(EGUI_GFX & WIN32);
import egui, egui_winit, egui_win32, egui_win32::ffi, raw_window_handle, std::gfx;

extern fn void* get_module_handle_w(void* name) @cname("GetModuleHandleW") @local;
extern fn short get_async_key_state(CInt vkey) @cname("GetAsyncKeyState");

<* The HWND + HINSTANCE of the window. *>
fn NativeWindowHandle Window.native_handle(&self) @dynamic
{
	if (!self.handle) return {};
	return raw_window_handle::win32_window_handle(get_module_handle_w(null), (void*)self.handle.src.window);
}

<* The window's HWND (null without a window). *>
fn ffi::Hwnd Window.hwnd(&self) => self.handle ? (ffi::Hwnd)self.handle.src.window : null;

<*
 The clipboard text. Rust: `arboard::Clipboard::get_text`.
 @return? egui_winit::CONTENT_NOT_AVAILABLE : "the clipboard holds no text or can not be opened"
*>
fn String? Window.get_text(&self, Allocator allocator) @dynamic
{
	return egui_win32::get_clipboard_text(allocator, self.hwnd()) ?? egui_winit::CONTENT_NOT_AVAILABLE~;
}

<* Put text on the clipboard. @return? egui_winit::CLIPBOARD_OCCUPIED : "the clipboard can not be opened" *>
fn void? Window.set_text(&self, String text) @dynamic
{
	if (catch egui_win32::set_clipboard_text(self.hwnd(), text)) return egui_winit::CLIPBOARD_OCCUPIED~;
}

<* Open a URL (or file) with the user's default handler (ShellExecuteW). *>
fn void open_url(Window* window, String url) => egui_win32::open_url(window.hwnd(), url);

<* Place the IME's composition and candidate windows at the text cursor (imm32), physical client pixels. *>
fn void Window.set_ime_cursor_area(&self, int[<2>] position, uint[<2>] size) @dynamic
{
	ffi::Hwnd hwnd = self.hwnd();
	if (!hwnd) return;
	ffi::Handle himc = ffi::imm_get_context(hwnd);
	if (!himc) return;
	defer ffi::imm_release_context(hwnd, himc);
	ffi::WinRect area = { position.x, position.y, position.x + (int)size.x, position.y + (int)size.y };
	ffi::CompositionForm composition = { .style = ffi::CFS_RECT, .current_pos = { position.x, position.y }, .area = area };
	ffi::imm_set_composition_window(himc, &composition);
	ffi::CandidateForm candidate = { .index = 0, .style = ffi::CFS_EXCLUDE, .current_pos = { position.x, position.y }, .area = area };
	ffi::imm_set_candidate_window(himc, &candidate);
}

<* Turn the IME on or off for this window (imm32). Its committed text arrives as KEY_CHAR events. *>
fn void Window.set_ime_allowed(&self, bool allowed) @dynamic
{
	self.ime_allowed = allowed;
	ffi::Hwnd hwnd = self.hwnd();
	if (hwnd) ffi::imm_associate_context_ex(hwnd, null, allowed ? ffi::IACE_DEFAULT : 0);
}

<* No X11 display to close on Windows. *>
fn void close_native_display() {}

// ---------------------------------------------------------------------------------------------------------------------
// Linux / BSD (X11): native handle (with a Display of our own: std::gfx keeps its Display private), clipboard, URLs.

module egui_gfx @feat(EGUI_GFX & (LINUX | BSD));
import egui, egui_winit, raw_window_handle, std::gfx;

extern fn void* x_open_display(ZString name) @cname("XOpenDisplay") @local;
extern fn CInt x_close_display(void* display) @cname("XCloseDisplay") @local;

void* g_x_display @local;

<*
 The X11 Display* + Window of the window (for egui_wgpu). The Display is a connection of egui_gfx's own to the same X
 server (X window ids are server-wide), closed with the last window. Empty under Wayland (`-D WAYLAND`).
*>
fn NativeWindowHandle Window.native_handle(&self) @dynamic
{
	if (!self.handle) return {};
	$if $feat(NO_X11):
		return {};
	$else
		ulong window = (ulong)self.handle.src.window;
		if (!window) return {};
		if (!g_x_display) g_x_display = x_open_display(null);
		if (!g_x_display) return {};
		return raw_window_handle::xlib_window_handle(g_x_display, window);
	$endif
}

<* Close the Display opened by `native_handle`. *>
fn void close_native_display()
{
	if (g_x_display) x_close_display(g_x_display);
	g_x_display = null;
}

module egui_gfx @feat(EGUI_GFX & MACOS);
import egui, egui_winit, raw_window_handle, std::gfx;

<* The window's CAMetalLayer (GfxWindow.create_metal_layer), for egui_wgpu. Untested: no macOS machine was available. *>
fn NativeWindowHandle Window.native_handle(&self) @dynamic
{
	if (!self.handle) return {};
	void* layer = self.handle.create_metal_layer() ?? null;
	return layer ? raw_window_handle::metal_layer_handle(layer) : (NativeWindowHandle){};
}

<* No X11 display to close on macOS. *>
fn void close_native_display() {}

// ---------------------------------------------------------------------------------------------------------------------
// Not Windows: std::gfx's own clipboard, the posix URL opener, and the primary button state of std::gfx.

module egui_gfx @feat(EGUI_GFX & !WASM & !WIN32);
import egui, egui_winit, std::gfx, std::io;

<*
 The clipboard text (gfx::read_clipboard). Rust: `arboard::Clipboard::get_text`.
 @return? egui_winit::CONTENT_NOT_AVAILABLE : "the clipboard holds no text"
*>
fn String? Window.get_text(&self, Allocator allocator) @dynamic
{
	if (!self.handle) return egui_winit::CONTENT_NOT_AVAILABLE~;
	GfxDataTransfer? data = gfx::read_clipboard(allocator, TEXT);
	if (catch data) return egui_winit::CONTENT_NOT_AVAILABLE~;
	return data.text;
}

<* Put text on the clipboard (gfx::write_clipboard). @return? egui_winit::CLIPBOARD_OCCUPIED *>
fn void? Window.set_text(&self, String text) @dynamic
{
	if (!self.handle) return egui_winit::CLIPBOARD_OCCUPIED~;
	GfxDataTransfer data = { .text = text, .type = TEXT };
	if (catch gfx::write_clipboard(&data)) return egui_winit::CLIPBOARD_OCCUPIED~;
}

<* Open a URL with the user's default handler: `open` (macOS) or `xdg-open`. *>
fn void open_url(Window* window, String url) => spawn_opener(url);

module egui_gfx @feat(EGUI_GFX & POSIX);
import std::os::posix, std::io, libc;

<* Runs `open URL` (macOS) or `xdg-open URL` in the background through `sh -c '... &'`. *>
fn void spawn_opener(String url)
{
	@pool()
	{
		ZString zurl = url.zstr_copy(tmem);
		ZString cmd = env::DARWIN ? "open \"$1\" >/dev/null 2>&1 &" : "xdg-open \"$1\" >/dev/null 2>&1 &";
		ZString[6] argv = { "sh", "-c", cmd, "sh", zurl, null };
		libc::Pid_t pid;
		if (posix::spawnp(&pid, "sh", null, null, &argv, posix::environ) != 0)
		{
			io::eprintfn("egui_gfx: could not run the URL opener for %s", url);
			return;
		}
		CInt status;
		posix::waitpid(pid, &status, 0);
	};
}
