<*
 egui_cocoa: the `egui_winit::WinitWindow` side of `Window`, NSScreen monitors, and `create_window`.

 winit reports macOS positions in physical pixels with the origin at the top-left of the primary screen; AppKit
 uses points with the origin at its bottom-left. The conversions use the window's backingScaleFactor.
 As in winit: the cursor is moved and LOCKED through CoreGraphics (egui_cocoa::cg); CursorGrab CONFINED and window
 icons (macOS windows have none) are not available. The IME and file drag and drop are in text_input.c3.
*>
module egui_cocoa @feat(MACOS);
import egui, emath, egui_winit, egui_cocoa::objc, egui_cocoa::cg, std::math @norecurse;

alias MsgVoidLongApi @private = fn void(ObjcId, ObjcSel, NSInteger);
alias MsgVoidULongApi @private = fn void(ObjcId, ObjcSel, NSUInteger);
alias MsgLongLongApi @private = fn NSInteger(ObjcId, ObjcSel, NSInteger);

<* NSWindowStyleMaskFullScreen *>
const NSUInteger STYLE_FULL_SCREEN = 1 << 14;
<* NSWindowLevel values: kCGNormalWindowLevel, kCGFloatingWindowLevel, below normal. *>
const NSInteger LEVEL_NORMAL = 0;
const NSInteger LEVEL_FLOATING = 3;
const NSInteger LEVEL_BELOW = -1;

<* The primary screen's height in points (AppKit's y axis starts at its bottom). *>
fn double primary_screen_height() @local
{
	ObjcId screens = objc::msg(MsgId, objc::@class("NSScreen"), "screens");
	if (!screens || !objc::msg(MsgULong, screens, "count")) return 0;
	ObjcId primary = objc::msg(MsgIdLong, screens, "objectAtIndex:", (NSInteger)0);
	return primary ? objc::msg_rect(primary, "frame").size.height : 0;
}

<* Native pixels per point: the backingScaleFactor. *>
fn double Window.scale_factor(&self) @dynamic => self.scale;

<* The content area, physical pixels. *>
fn uint[<2>] Window.inner_size(&self) @dynamic
{
	return { (uint)points_to_px(self.size_points.x, self.scale), (uint)points_to_px(self.size_points.y, self.scale) };
}

<* The window frame (with the title bar), physical pixels. *>
fn uint[<2>] Window.outer_size(&self) @dynamic
{
	if (!self.ns_window) return { 0, 0 };
	NSRect f = objc::msg_rect(self.ns_window, "frame");
	return { (uint)points_to_px(f.size.width, self.scale), (uint)points_to_px(f.size.height, self.scale) };
}

<* The frame's top-left corner, physical pixels from the primary screen's top-left. @return? egui_winit::NOT_SUPPORTED *>
fn int[<2>]? Window.outer_position(&self) @dynamic
{
	if (!self.ns_window) return egui_winit::NOT_SUPPORTED~;
	NSRect f = objc::msg_rect(self.ns_window, "frame");
	double top = primary_screen_height() - (f.origin.y + f.size.height);
	return { (int)math::round(f.origin.x * self.scale), (int)math::round(top * self.scale) };
}

<* The content area's top-left corner, physical pixels from the primary screen's top-left. @return? egui_winit::NOT_SUPPORTED *>
fn int[<2>]? Window.inner_position(&self) @dynamic
{
	int[<2>] outer = self.outer_position()!;
	NSRect f = objc::msg_rect(self.ns_window, "frame");
	double title_bar = f.size.height - self.size_points.y;
	return outer + { 0, (int)math::round(title_bar * self.scale) };
}

<* Move the frame's top-left corner to `pos` (physical pixels from the primary screen's top-left). *>
fn void Window.set_outer_position(&self, int[<2>] pos) @dynamic
{
	if (!self.ns_window) return;
	NSRect f = objc::msg_rect(self.ns_window, "frame");
	double x = pos.x / self.scale;
	double y = primary_screen_height() - pos.y / self.scale - f.size.height;
	objc::msg(MsgVoidPoint, self.ns_window, "setFrameOrigin:", (NSPoint){ x, y });
}

<* The title (borrowed). *>
fn String Window.title(&self) @dynamic => self.title_;
<* In native fullscreen (its own Space)? *>
fn bool Window.is_fullscreen(&self) @dynamic => self.ns_window && (objc::msg(MsgULong, self.ns_window, "styleMask") & STYLE_FULL_SCREEN) != 0;
<* Shows the title bar (see WindowOptions.decorations)? *>
fn bool Window.is_decorated(&self) @dynamic => self.decorations;
<* On screen (isVisible)? *>
fn bool? Window.is_visible(&self) @dynamic => self.ns_window && objc::msg(MsgBool, self.ns_window, "isVisible");

<* Show (and make key) or hide (orderOut:) the window. *>
fn void Window.set_visible(&self, bool visible) @dynamic
{
	if (!self.ns_window) return;
	if (visible)
	{
		self.show();
	}
	else
	{
		objc::msg(MsgVoidId, self.ns_window, "orderOut:", (ObjcId)null);
	}
}

<* See-through or opaque window. *>
fn void Window.set_transparent(&self, bool transparent) @dynamic
{
	if (!self.ns_window) return;
	objc::msg(MsgVoidBool, self.ns_window, "setOpaque:", !transparent);
	if (self.metal_layer) objc::msg(MsgVoidBool, self.metal_layer, "setOpaque:", !transparent);
}

<* Resize the content area to `size` physical pixels (AppKit applies it at once: returns true). *>
fn bool Window.request_inner_size(&self, uint[<2>] size) @dynamic
{
	if (!self.ns_window) return false;
	self.set_inner_size((Vec2){ (float)size.x, (float)size.y } / (float)self.scale);
	return true;
}

<* The smallest content area, physical pixels (zero = none). *>
fn void Window.set_min_inner_size(&self, uint[<2>] size) @dynamic
{
	self.min_inner_size = (Vec2){ (float)size.x, (float)size.y } / (float)self.scale;
	if (self.ns_window) objc::msg(MsgVoidSize, self.ns_window, "setContentMinSize:", (NSSize){ self.min_inner_size.x, self.min_inner_size.y });
}

<* The largest content area, physical pixels (zero = none). *>
fn void Window.set_max_inner_size(&self, uint[<2>] size) @dynamic
{
	self.max_inner_size = (Vec2){ (float)size.x, (float)size.y } / (float)self.scale;
	if (!self.ns_window) return;
	NSSize max = { self.max_inner_size.x > 0 ? self.max_inner_size.x : (double)float::max, self.max_inner_size.y > 0 ? self.max_inner_size.y : (double)float::max };
	objc::msg(MsgVoidSize, self.ns_window, "setContentMaxSize:", max);
}

<* Can the user resize the window (NSWindowStyleMaskResizable)? *>
fn void Window.set_resizable(&self, bool resizable) @dynamic
{
	if (!self.ns_window) return;
	NSUInteger style = objc::msg(MsgULong, self.ns_window, "styleMask");
	style = resizable ? style | STYLE_RESIZABLE : style & ~STYLE_RESIZABLE;
	objc::msg(MsgVoidULongApi, self.ns_window, "setStyleMask:", style);
}

<* Enter or leave native fullscreen (toggleFullScreen:; the window's own screen). *>
fn void Window.set_fullscreen(&self, Fullscreen* fullscreen) @dynamic
{
	if (!self.ns_window || self.is_fullscreen() == (fullscreen != null)) return;
	objc::msg(MsgVoidId, self.ns_window, "toggleFullScreen:", (ObjcId)null);
}

<* Floating (always on top), below normal windows, or normal. *>
fn void Window.set_window_level(&self, WindowLevel level) @dynamic
{
	if (!self.ns_window) return;
	NSInteger l = LEVEL_NORMAL;
	switch (level)
	{
		case ALWAYS_ON_TOP: l = LEVEL_FLOATING;
		case ALWAYS_ON_BOTTOM: l = LEVEL_BELOW;
		case NORMAL: break;
	}
	objc::msg(MsgVoidLongApi, self.ns_window, "setLevel:", l);
}

<* Bring the window to the front and make it key. *>
fn void Window.focus_window(&self) @dynamic => self.focus();

<* Bounce the dock icon ([NSApp requestUserAttention:]; RESET does nothing). *>
fn void Window.request_user_attention(&self, UserAttentionType attention) @dynamic
{
	if (!objc::is_loaded() || attention == RESET) return;
	ObjcId app = objc::msg(MsgId, objc::@class("NSApplication"), "sharedApplication");
	// NSCriticalRequest = 0, NSInformationalRequest = 10
	if (app) objc::msg(MsgLongLongApi, app, "requestUserAttention:", attention == CRITICAL ? (NSInteger)0 : (NSInteger)10);
}

<* The effective appearance of the application (dark or light). *>
fn SystemTheme Window.theme(&self) @dynamic
{
	if (!objc::is_loaded()) return LIGHT;
	ObjcId app = objc::msg(MsgId, objc::@class("NSApplication"), "sharedApplication");
	ObjcId appearance = app ? objc::msg(MsgId, app, "effectiveAppearance") : null;
	ObjcId name = appearance ? objc::msg(MsgId, appearance, "name") : null;
	ZString s = name ? objc::msg(MsgZString, name, "UTF8String") : null;
	return s && s.str_view().contains("Dark") ? SystemTheme.DARK : SystemTheme.LIGHT;
}

<* Force the application's appearance to dark or light (NSAppearanceNameDarkAqua / NSAppearanceNameAqua). *>
fn void Window.set_theme(&self, SystemTheme theme) @dynamic
{
	if (!objc::is_loaded()) return;
	ObjcId app = objc::msg(MsgId, objc::@class("NSApplication"), "sharedApplication");
	if (!app) return;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcId appearance = objc::msg(MsgIdId, objc::@class("NSAppearance"), "appearanceNamed:",
	                              objc::ns_string(theme == DARK ? "NSAppearanceNameDarkAqua" : "NSAppearanceNameAqua"));
	objc::msg(MsgVoidId, app, "setAppearance:", appearance);
}

<* Keep the window out of screenshots and screen sharing (NSWindowSharingNone) or not (NSWindowSharingReadOnly). *>
fn void Window.set_content_protected(&self, bool protected) @dynamic
{
	if (self.ns_window) objc::msg(MsgVoidULongApi, self.ns_window, "setSharingType:", protected ? (NSUInteger)0 : (NSUInteger)1);
}

<*
 Move the cursor to `position` (physical pixels relative to the content area): CGWarpMouseCursorPosition, then
 re-associating mouse and cursor as winit does (a LOCKED grab stays locked).
 @return? egui_winit::OS_ERROR : "CoreGraphics is missing or refused"
 @return? egui_winit::NOT_SUPPORTED : "without a window"
*>
fn void? Window.set_cursor_position(&self, int[<2>] position) @dynamic
{
	int[<2>] inner = self.inner_position()!;
	if (!cg::warp_mouse_cursor_position(cg::global_point(inner, position, self.scale))) return egui_winit::OS_ERROR~;
	if (!cg::associate_mouse_and_mouse_cursor_position(self.cursor_grab != LOCKED)) return egui_winit::OS_ERROR~;
}

<*
 LOCKED: the cursor stays where it is while the mouse still reports motion (CGAssociateMouseAndMouseCursorPosition;
 egui gets the deltas as MouseMoved). NONE releases it.
 @return? egui_winit::NOT_SUPPORTED : "CONFINED (macOS cannot confine the cursor, as in winit)"
 @return? egui_winit::OS_ERROR : "CoreGraphics is missing or refused"
*>
fn void? Window.set_cursor_grab(&self, CursorGrab grab) @dynamic
{
	if (grab == CONFINED) return egui_winit::NOT_SUPPORTED~;
	if (!cg::associate_mouse_and_mouse_cursor_position(grab != LOCKED)) return egui_winit::OS_ERROR~;
	self.cursor_grab = grab;
}

<*
 Show a bitmap cursor (NSCursor from an NSImage of the RGBA pixels, `hotspot` its active point), like winit's
 CustomCursor. The image is `size` points large, as in winit.
 @return? egui_winit::NOT_SUPPORTED : "the pixels do not match the size"
 @return? egui_winit::OS_ERROR : "AppKit refused the image"
*>
fn void? Window.set_custom_cursor(&self, CustomCursorImage* image) @dynamic
{
	usz w = image.size[0];
	usz h = image.size[1];
	if (!w || !h || image.rgba.len != (sz)(w * h * 4)) return egui_winit::NOT_SUPPORTED~;
	if (!objc::is_loaded()) return egui_winit::OS_ERROR~;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcId rep = objc::msg(MsgId, objc::@class("NSBitmapImageRep"), "alloc");
	rep = objc::msg(MsgIdBitmapRep, rep,
	                "initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bytesPerRow:bitsPerPixel:",
	                (char**)null, (NSInteger)w, (NSInteger)h, (NSInteger)8, (NSInteger)4, true, false,
	                objc::ns_string("NSDeviceRGBColorSpace"), (NSInteger)(w * 4), (NSInteger)32);
	if (!rep) return egui_winit::OS_ERROR~;
	defer objc::release(rep);
	char* data = objc::msg(MsgPtr, rep, "bitmapData");
	if (!data) return egui_winit::OS_ERROR~;
	premultiply_rgba(image.rgba, data[:image.rgba.len]); // NSBitmapImageRep's default format is premultiplied
	ObjcId img = objc::msg(MsgIdSize, objc::msg(MsgId, objc::@class("NSImage"), "alloc"), "initWithSize:", (NSSize){ (double)w, (double)h });
	if (!img) return egui_winit::OS_ERROR~;
	defer objc::release(img);
	objc::msg(MsgVoidId, img, "addRepresentation:", rep);
	ObjcId cursor = objc::msg(MsgIdIdPoint, objc::msg(MsgId, objc::@class("NSCursor"), "alloc"), "initWithImage:hotSpot:",
	                          img, (NSPoint){ (double)image.hotspot[0], (double)image.hotspot[1] });
	if (!cursor) return egui_winit::OS_ERROR~;
	objc::release(self.custom_cursor);
	self.custom_cursor = cursor;
	self.use_custom_cursor = true;
	if (self.pointer_in_window) self.apply_cursor();
}

<* Copy straight-alpha RGBA pixels to `out` with the colors multiplied by alpha (rounded). *>
fn void premultiply_rgba(char[] rgba, char[] out)
{
	for (usz i = 0; i + 3 < rgba.len && i + 3 < out.len; i += 4)
	{
		uint a = rgba[i + 3];
		for (usz c = 0; c < 3; c++) out[i + c] = (char)((rgba[i + c] * a + 127) / 255);
		out[i + 3] = (char)a;
	}
}

<* Resize in steps of `increments` physical pixels (setContentResizeIncrements:; zero = no steps). *>
fn void Window.set_resize_increments(&self, uint[<2>] increments) @dynamic
{
	if (!self.ns_window) return;
	double s = self.scale > 0 ? self.scale : 1;
	NSSize inc = { increments.x ? increments.x / s : 1.0, increments.y ? increments.y / s : 1.0 };
	objc::msg(MsgVoidSize, self.ns_window, "setContentResizeIncrements:", inc);
}

<* Enable or disable the close, minimize and zoom buttons (the "traffic lights"). *>
fn void Window.set_enabled_buttons(&self, WindowButtons buttons) @dynamic
{
	if (!self.ns_window) return;
	bool[3] enabled = { buttons.close, buttons.minimize, buttons.maximize };
	// NSWindowCloseButton = 0, NSWindowMiniaturizeButton = 1, NSWindowZoomButton = 2
	for (NSInteger i = 0; i < 3; i++)
	{
		ObjcId button = objc::msg(MsgIdLong, self.ns_window, "standardWindowButton:", i);
		if (button) objc::msg(MsgVoidBool, button, "setEnabled:", enabled[i]);
	}
}

<* Show or hide the cursor while it is over the content view. *>
fn void Window.set_cursor_visible(&self, bool visible) @dynamic
{
	if (self.cursor_visible == visible) return;
	self.cursor_visible = visible;
	if (self.pointer_in_window) self.apply_cursor();
}

<* Let mouse events pass through the window (setIgnoresMouseEvents:). @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn void? Window.set_cursor_hittest(&self, bool hittest) @dynamic
{
	if (!self.ns_window) return egui_winit::NOT_SUPPORTED~;
	objc::msg(MsgVoidBool, self.ns_window, "setIgnoresMouseEvents:", !hittest);
}

<* Move the window with the pointer (performWindowDragWithEvent:). *>
fn void? Window.drag_window(&self) @dynamic => self.start_drag();

<* Titled windows keep native edge resizing on macOS: there is no "resize now" call. @return? egui_winit::NOT_SUPPORTED *>
fn void? Window.drag_resize_window(&self, ResizeDirection direction) @dynamic => egui_winit::NOT_SUPPORTED~;

<* Show this cursor while the pointer is over the content view. *>
fn void Window.set_cursor(&self, CursorIcon icon) @dynamic
{
	self.cursor_icon = icon;
	self.use_custom_cursor = false;
	if (self.pointer_in_window) self.apply_cursor();
}

<* Open a URL with the default handler (NSWorkspace). *>
fn void Window.open_url(&self, String url) @dynamic => egui_cocoa::open_url(url);

<* Attach (or detach, with null) the State that receives this window's events; it gets the window's AccessKit adapter. *>
fn void Window.attach_state(&self, State* state) @dynamic
{
	self.state = state;
	if (state && self.accesskit) state.init_accesskit(self.accesskit);
}

// ---------------------------------------------------------------------------------------------------------------------
// Monitors

<* The MonitorHandle of an NSScreen: physical pixels from the primary screen's top-left. *>
fn MonitorHandle monitor_handle(ObjcId screen, double primary_height) @local
{
	NSRect f = objc::msg_rect(screen, "frame");
	double scale = objc::msg(MsgDouble, screen, "backingScaleFactor");
	if (scale <= 0) scale = 1;
	double top = primary_height - (f.origin.y + f.size.height);
	MonitorHandle m = { .position = { (int)math::round(f.origin.x * scale), (int)math::round(top * scale) },
	                    .size = { (uint)points_to_px(f.size.width, scale), (uint)points_to_px(f.size.height, scale) },
	                    .scale_factor = scale };
	if (objc::msg(MsgBoolSel, screen, "respondsToSelector:", objc::sel("maximumFramesPerSecond")))
	{
		m.refresh_rate_millihertz = (uint)objc::msg(MsgLong, screen, "maximumFramesPerSecond") * 1000;
	}
	return m;
}

<* All screens (the primary, with the menu bar, first), allocated with `allocator`. *>
fn MonitorHandle[] available_monitors(Allocator allocator)
{
	if (!objc::is_loaded()) return {};
	ObjcId screens = objc::msg(MsgId, objc::@class("NSScreen"), "screens");
	if (!screens) return {};
	NSUInteger count = objc::msg(MsgULong, screens, "count");
	double primary_height = primary_screen_height();
	MonitorHandle[] result = alloc::new_array(allocator, MonitorHandle, (sz)count);
	for (NSUInteger i = 0; i < count; i++) result[i] = monitor_handle(objc::msg(MsgIdLong, screens, "objectAtIndex:", (NSInteger)i), primary_height);
	return result;
}

<* All screens (primary first), allocated with `allocator`. *>
fn MonitorHandle[] Window.available_monitors(&self, Allocator allocator) @dynamic => egui_cocoa::available_monitors(allocator);

<* The screen the window is on. @return? egui_winit::NOT_SUPPORTED *>
fn MonitorHandle? Window.current_monitor(&self) @dynamic
{
	if (!self.ns_window) return egui_winit::NOT_SUPPORTED~;
	ObjcId screen = objc::msg(MsgId, self.ns_window, "screen");
	if (!screen) return egui_winit::NOT_SUPPORTED~;
	return monitor_handle(screen, primary_screen_height());
}

// ---------------------------------------------------------------------------------------------------------------------
// Window creation

<*
 Create a window for a viewport (egui_winit's `create_winit_window_attributes` turned into `WindowOptions`, then
 `apply_viewport_builder_to_window`). Rust: `egui_winit::create_window`. `self` must stay at the same address until
 `destroy()`.
 @return? COCOA_UNAVAILABLE, WINDOW_CREATION_FAILED
*>
fn void? create_window(Window* self, Context* egui_ctx, ViewportBuilder* viewport_builder)
{
	WindowAttributes attrs = egui_winit::create_winit_window_attributes(egui_ctx, viewport_builder);
	WindowOptions options = DEFAULT_WINDOW_OPTIONS;
	options.title = attrs.title;
	if (attrs.has_inner_size) options.inner_size = attrs.inner_size;
	options.min_inner_size = attrs.has_min_inner_size ? attrs.min_inner_size : (Vec2){};
	options.resizable = attrs.resizable;
	options.decorations = attrs.decorations;
	options.transparent = attrs.transparent;
	options.visible = false;
	self.init(options)!;
	@pool()
	{
		attrs = egui_winit::apply_monitor_to_window_attributes(attrs, viewport_builder, available_monitors(tmem));
	};
	if (attrs.has_max_inner_size)
	{
		self.max_inner_size = attrs.max_inner_size;
		objc::msg(MsgVoidSize, self.ns_window, "setContentMaxSize:", (NSSize){ attrs.max_inner_size.x, attrs.max_inner_size.y });
	}
	if (attrs.window_level != NORMAL) self.set_window_level(attrs.window_level);
	if (attrs.maximized) self.set_maximized(true);
	egui_winit::apply_viewport_builder_to_window(egui_ctx, self, viewport_builder);
	if (!attrs.drag_and_drop) self.set_drag_and_drop(false);
	if (attrs.visible)
	{
		if (attrs.active)
		{
			self.show();
		}
		else
		{
			// Like winit's `with_active(false)`: shown without taking the key focus (e.g. a tooltip-like viewport).
			objc::msg(MsgVoidId, self.ns_window, "orderFront:", (ObjcId)null);
		}
	}
	if (attrs.has_fullscreen) self.set_fullscreen(&attrs.fullscreen);
}
