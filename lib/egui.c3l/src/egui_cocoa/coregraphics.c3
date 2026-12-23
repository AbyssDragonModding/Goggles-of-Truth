<*
 egui_cocoa::cg - the few CoreGraphics functions winit uses for the mouse cursor, loaded at run time like the rest
 of egui_cocoa: CGWarpMouseCursorPosition (set_cursor_position) and CGAssociateMouseAndMouseCursorPosition
 (CursorGrab LOCKED).
*>
module egui_cocoa::cg @feat(MACOS);
import std::os, egui_cocoa::objc;

<* A point in the global display space: points, origin at the top-left of the primary display. *>
alias CGPoint = NSPoint;

alias WarpFn = fn int(CGPoint point);
alias AssociateFn = fn int(uint connected);

<* CoreGraphics could not be loaded. *>
excuse CORE_GRAPHICS_UNAVAILABLE;

DylibHandle g_lib @local;
WarpFn g_warp @local;
AssociateFn g_associate @local;
bool g_attempted @local;

<*
 Open CoreGraphics (idempotent).
 @return? CORE_GRAPHICS_UNAVAILABLE
*>
fn void? load()
{
	if (g_warp && g_associate) return;
	if (g_attempted) return CORE_GRAPHICS_UNAVAILABLE~;
	g_attempted = true;
	g_lib = os::dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics");
	if (!g_lib) g_lib = os::dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices");
	if (!g_lib) return CORE_GRAPHICS_UNAVAILABLE~;
	g_warp = (WarpFn)os::dlsym(g_lib, "CGWarpMouseCursorPosition");
	g_associate = (AssociateFn)os::dlsym(g_lib, "CGAssociateMouseAndMouseCursorPosition");
	if (!g_warp || !g_associate) return CORE_GRAPHICS_UNAVAILABLE~;
}

<* Move the cursor (global display points); true on success. *>
fn bool warp_mouse_cursor_position(CGPoint point)
{
	if (catch load()) return false;
	return g_warp(point) == 0;
}

<* Let the mouse move the cursor (true) or keep the cursor still while mouse deltas still arrive (false). *>
fn bool associate_mouse_and_mouse_cursor_position(bool connected)
{
	if (catch load()) return false;
	return g_associate(connected ? 1 : 0) == 0;
}

<*
 The global display point (points, top-left origin) of a position in physical pixels relative to a window's content
 area, given the content area's top-left in physical pixels from the primary screen's top-left.
*>
fn CGPoint global_point(int[<2>] inner_position_px, int[<2>] position_px, double scale)
{
	double s = scale > 0 ? scale : 1;
	return { (double)(inner_position_px.x + position_px.x) / s, (double)(inner_position_px.y + position_px.y) / s };
}
