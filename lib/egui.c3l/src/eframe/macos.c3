<*
 macOS window chrome: the size of the traffic lights (close / minimize / zoom buttons) and moving them into a
 custom title bar. Port of Rust eframe's `native/macos.rs`, through egui_cocoa's Objective-C runtime helpers.
*>
module eframe @feat(MACOS);
import egui, emath, raw_window_handle, eframe::macos;

<*
 Size of the "traffic lights" (red/yellow/green close/minimize/maximize buttons) on the native macOS window (Rust:
 `eframe::WindowChromeMetrics`).

 This is very useful together with `ViewportBuilder.with_fullsize_content_view`.
*>
struct WindowChromeMetrics
{
	<*
	 Width and height of the area the traffic lights take, margins included (Rust: `traffic_lights_size`).

	 The unit here is "native scale", which means it needs to be divided by `ctx.zoom_factor()` to get the size in
	 egui points.
	*>
	Vec2 traffic_lights_size;
}

<* The window does not have the asked-for chrome (no NSWindow, no traffic lights, ...). *>
excuse NO_WINDOW_CHROME;

<*
 Position the native macOS "traffic lights" (close / minimize / maximize buttons) in a custom title bar: they are
 centered vertically in `title_bar_y` (the y-range of your title bar, measured from the top of the window), with the
 close button `left_margin` from the left edge. Both arguments are in egui points.

 Call this every frame: AppKit resets the position of the buttons whenever it lays out the window again (e.g. on
 resize), and this way they also follow changes to the zoom factor. The native spacing between the buttons is preserved.

 Meant to be used with `ViewportBuilder.with_fullsize_content_view`. Does nothing on other platforms.
 Rust: `Frame::set_traffic_lights_position`.
*>
fn void Frame.set_traffic_lights_position(&self, Context* egui_ctx, Rangef title_bar_y, float left_margin)
{
	if (!self.backend) return;
	float zoom = egui_ctx.zoom_factor();
	(void)macos::position_traffic_lights(self.backend.frame_platform_window(), { title_bar_y.min * zoom, title_bar_y.max * zoom }, left_margin * zoom);
}

module eframe::window_chrome_metrics @feat(MACOS);
import eframe, eframe::macos, raw_window_handle;

<*
 The chrome metrics of the window of `window_handle` (Rust: `WindowChromeMetrics::from_window_handle`). The handle
 is the METAL handle of an egui_cocoa window (its CAMetalLayer, whose delegate is the window's NSView).
 @return? eframe::NO_WINDOW_CHROME : "not a macOS window, or it has no traffic lights"
*>
fn WindowChromeMetrics? from_window_handle(NativeWindowHandle window_handle)
{
	void* ns_window = macos::ns_window_from_handle(window_handle)!;
	return from_ns_window(ns_window);
}

<*
 The chrome metrics of an NSWindow (C3 addition: `frame.window_backend()`'s platform window on macOS).
 @return? eframe::NO_WINDOW_CHROME : "null window, or it has no traffic lights"
*>
fn WindowChromeMetrics? from_ns_window(void* ns_window)
{
	return { .traffic_lights_size = macos::traffic_lights_metrics(ns_window)! };
}

<* The Objective-C side of WindowChromeMetrics and `Frame.set_traffic_lights_position`. *>
module eframe::macos @feat(MACOS);
import eframe, emath, raw_window_handle, egui_cocoa::objc;

const NSInteger NS_WINDOW_CLOSE_BUTTON @private = 0;
const NSInteger NS_WINDOW_MINIATURIZE_BUTTON @private = 1;
const NSInteger NS_WINDOW_ZOOM_BUTTON @private = 2;
const NSUInteger NS_WINDOW_STYLE_MASK_FULL_SCREEN @private = 1 << 14;

<*
 The NSWindow of a METAL handle: the CAMetalLayer's delegate is its NSView (Rust: `ns_view_from_handle(..).window()`).
 @return? eframe::NO_WINDOW_CHROME
*>
fn void*? ns_window_from_handle(NativeWindowHandle handle)
{
	if (handle.kind != METAL || !handle.display || !objc::is_loaded()) return eframe::NO_WINDOW_CHROME~;
	ObjcId view = objc::msg(MsgId, handle.display, "delegate");
	if (!view || !objc::msg(MsgBoolSel, view, "respondsToSelector:", objc::sel("window"))) return eframe::NO_WINDOW_CHROME~;
	ObjcId window = objc::msg(MsgId, view, "window");
	if (!window) return eframe::NO_WINDOW_CHROME~;
	return window;
}

<*
 Width and height of the traffic lights area (Rust: `traffic_lights_metrics`).
 @return? eframe::NO_WINDOW_CHROME
*>
fn Vec2? traffic_lights_metrics(void* ns_window)
{
	if (!ns_window || !objc::is_loaded()) return eframe::NO_WINDOW_CHROME~;
	ObjcId close = objc::msg(MsgIdLong, ns_window, "standardWindowButton:", NS_WINDOW_CLOSE_BUTTON);
	ObjcId zoom = objc::msg(MsgIdLong, ns_window, "standardWindowButton:", NS_WINDOW_ZOOM_BUTTON);
	if (!close || !zoom) return eframe::NO_WINDOW_CHROME~;
	NSRect close_frame = objc::msg_rect(close, "frame");
	NSRect zoom_frame = objc::msg_rect(zoom, "frame");
	double left_margin = close_frame.origin.x;
	double right_margin = left_margin;   // for symmetry
	double total_width = zoom_frame.origin.x + zoom_frame.size.width + right_margin;
	double top_margin = distance_from_top(close)!;
	double total_height = top_margin + close_frame.size.height + top_margin;
	return { (float)total_width, (float)total_height };
}

<*
 Distance from the top of `view` to the top of its superview (Rust: `distance_from_top`).
 @return? eframe::NO_WINDOW_CHROME
*>
fn double? distance_from_top(ObjcId view) @private
{
	NSRect frame = objc::msg_rect(view, "frame");
	ObjcId superview = objc::msg(MsgId, view, "superview");
	if (!superview) return eframe::NO_WINDOW_CHROME~;
	NSRect bounds = objc::msg_rect(superview, "bounds");
	if (objc::msg(MsgBool, superview, "isFlipped")) return frame.origin.y - bounds.origin.y;
	return bounds.origin.y + bounds.size.height - frame.origin.y - frame.size.height;
}

fn bool rect_eq(NSRect a, NSRect b) @private
	=> a.origin.x == b.origin.x && a.origin.y == b.origin.y && a.size.width == b.size.width && a.size.height == b.size.height;

<*
 Move the traffic lights of `ns_window` so they are centered vertically in `title_bar_y` (window points from the top)
 and the close button starts `left_margin` points from the left (Rust: `position_traffic_lights`). Does nothing in
 full screen. Both arguments are in native points. AppKit resets the position whenever it lays out the title bar again
 (e.g. on resize), so this needs to be called every frame.
 @return? eframe::NO_WINDOW_CHROME
*>
fn void? position_traffic_lights(void* ns_window, float[<2>] title_bar_y, float left_margin)
{
	if (!ns_window || !objc::is_loaded()) return eframe::NO_WINDOW_CHROME~;
	NSUInteger style = objc::msg(MsgULong, ns_window, "styleMask");
	if (style & NS_WINDOW_STYLE_MASK_FULL_SCREEN) return;

	ObjcId close = objc::msg(MsgIdLong, ns_window, "standardWindowButton:", NS_WINDOW_CLOSE_BUTTON);
	if (!close) return eframe::NO_WINDOW_CHROME~;
	NSRect close_frame = objc::msg_rect(close, "frame");
	ObjcId title_bar_view = objc::msg(MsgId, close, "superview");
	if (!title_bar_view) return eframe::NO_WINDOW_CHROME~;
	ObjcId title_bar_container = objc::msg(MsgId, title_bar_view, "superview");
	if (!title_bar_container) return eframe::NO_WINDOW_CHROME~;
	ObjcId theme_frame = objc::msg(MsgId, title_bar_container, "superview");
	if (!theme_frame) return eframe::NO_WINDOW_CHROME~;

	double half_button_height = close_frame.size.height / 2.0;
	double center_y = max((double)((title_bar_y[0] + title_bar_y[1]) / 2), half_button_height);
	double title_bar_height = max((double)title_bar_y[1], center_y + half_button_height);

	NSRect theme_bounds = objc::msg_rect(theme_frame, "bounds");
	NSRect container_frame = objc::msg_rect(title_bar_container, "frame");
	NSRect old_container_frame = container_frame;
	container_frame.size.height = title_bar_height;
	container_frame.origin.y = objc::msg(MsgBool, theme_frame, "isFlipped")
		? theme_bounds.origin.y
		: theme_bounds.origin.y + theme_bounds.size.height - title_bar_height;
	if (!rect_eq(old_container_frame, container_frame)) objc::msg(MsgIdRect, title_bar_container, "setFrame:", container_frame);
	NSRect container_bounds = objc::msg_rect(title_bar_container, "bounds");
	if (!rect_eq(objc::msg_rect(title_bar_view, "frame"), container_bounds)) objc::msg(MsgIdRect, title_bar_view, "setFrame:", container_bounds);

	double x_offset = (double)left_margin - close_frame.origin.x;
	NSRect bounds = objc::msg_rect(title_bar_view, "bounds");
	bool flipped = objc::msg(MsgBool, title_bar_view, "isFlipped");
	foreach (kind : (NSInteger[]){ NS_WINDOW_CLOSE_BUTTON, NS_WINDOW_MINIATURIZE_BUTTON, NS_WINDOW_ZOOM_BUTTON })
	{
		ObjcId button = objc::msg(MsgIdLong, ns_window, "standardWindowButton:", kind);
		if (!button) return eframe::NO_WINDOW_CHROME~;
		NSRect frame = objc::msg_rect(button, "frame");
		double top_margin = center_y - frame.size.height / 2.0;
		NSPoint origin = frame.origin;
		origin.x += x_offset;
		origin.y = flipped ? bounds.origin.y + top_margin : bounds.origin.y + bounds.size.height - top_margin - frame.size.height;
		if (origin.x != frame.origin.x || origin.y != frame.origin.y) objc::msg(MsgVoidPoint, button, "setFrameOrigin:", origin);
	}
}
