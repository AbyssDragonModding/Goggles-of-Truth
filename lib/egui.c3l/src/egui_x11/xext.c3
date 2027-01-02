<*
 egui_x11::xext - the X11 extensions egui_x11 uses, each loaded at runtime with dlopen like libX11 itself, so neither
 building nor running needs their development packages. Each library is optional: a missing one only turns the
 feature that needs it into `egui_winit::NOT_SUPPORTED`.

 * XRandR (libXrandr.so.2): the monitors, their positions, sizes and refresh rates (winit: `MonitorHandle`).
 * Xcursor (libXcursor.so.1): themed standard cursors by name, and cursors from RGBA images.
 * XShape (libXext.so.6): an empty input region, so mouse events pass through the window.
 * XInput2 (libXi.so.6): raw (unaccelerated) mouse motion, for winit's `DeviceEvent::MouseMotion` and LOCKED grabs.

 Struct layouts follow <X11/extensions/Xrandr.h>, <X11/Xcursor/Xcursor.h> and <X11/extensions/XInput2.h> on LP64 Linux.
*>
module egui_x11::xext @feat(LINUX);
import std::os, egui_x11::xlib;

// ---------------------------------------------------------------------------------------------------------------------
// XRandR

<* XRRMonitorInfo: one monitor (XRRGetMonitors, RandR 1.5). *>
struct XRRMonitorInfo
{
	xlib::Atom name;
	xlib::XBool primary;
	xlib::XBool automatic;
	CInt noutput;
	CInt x;
	CInt y;
	CInt width;
	CInt height;
	CInt mwidth;
	CInt mheight;
	ulong* outputs;
}

<* XRRModeInfo: a video mode. *>
struct XRRModeInfo
{
	ulong id;
	CUInt width;
	CUInt height;
	CULong dot_clock;
	CUInt h_sync_start;
	CUInt h_sync_end;
	CUInt h_total;
	CUInt h_skew;
	CUInt v_sync_start;
	CUInt v_sync_end;
	CUInt v_total;
	char* name;
	CUInt name_length;
	CULong mode_flags;
}

<* XRRScreenResources *>
struct XRRScreenResources
{
	xlib::Time timestamp;
	xlib::Time config_timestamp;
	CInt ncrtc;
	ulong* crtcs;
	CInt noutput;
	ulong* outputs;
	CInt nmode;
	XRRModeInfo* modes;
}

<* XRROutputInfo (only `crtc` is read). *>
struct XRROutputInfo
{
	xlib::Time timestamp;
	ulong crtc;
	char* name;
	CInt name_len;
	CULong mm_width;
	CULong mm_height;
	CUShort connection;
	CUShort subpixel_order;
	CInt ncrtc;
	ulong* crtcs;
	CInt nclone;
	ulong* clones;
	CInt nmode;
	CInt npreferred;
	ulong* modes;
}

<* XRRCrtcInfo (only `mode` is read). *>
struct XRRCrtcInfo
{
	xlib::Time timestamp;
	CInt x;
	CInt y;
	CUInt width;
	CUInt height;
	ulong mode;
	CUShort rotation;
	CInt noutput;
	ulong* outputs;
	CUShort rotations;
	CInt npossible;
	ulong* possible;
}

<* XRRModeInfo.mode_flags bits that change the refresh rate. *>
const CULong RR_INTERLACE = 0x10;
const CULong RR_DOUBLE_SCAN = 0x20;

alias XRRQueryExtensionFn = fn xlib::XBool(void* display, CInt* event_base, CInt* error_base);
alias XRRGetMonitorsFn = fn XRRMonitorInfo*(void* display, xlib::XWindow window, xlib::XBool get_active, CInt* nmonitors);
alias XRRFreeMonitorsFn = fn void(XRRMonitorInfo* monitors);
alias XRRGetScreenResourcesCurrentFn = fn XRRScreenResources*(void* display, xlib::XWindow window);
alias XRRFreeScreenResourcesFn = fn void(XRRScreenResources* resources);
alias XRRGetOutputInfoFn = fn XRROutputInfo*(void* display, XRRScreenResources* resources, ulong output);
alias XRRFreeOutputInfoFn = fn void(XRROutputInfo* info);
alias XRRGetCrtcInfoFn = fn XRRCrtcInfo*(void* display, XRRScreenResources* resources, ulong crtc);
alias XRRFreeCrtcInfoFn = fn void(XRRCrtcInfo* info);

<* libXrandr entry points (null until `load_xrandr` succeeded). *>
XRRQueryExtensionFn xrr_query_extension;
XRRGetMonitorsFn xrr_get_monitors;
XRRFreeMonitorsFn xrr_free_monitors;
XRRGetScreenResourcesCurrentFn xrr_get_screen_resources_current;
XRRFreeScreenResourcesFn xrr_free_screen_resources;
XRRGetOutputInfoFn xrr_get_output_info;
XRRFreeOutputInfoFn xrr_free_output_info;
XRRGetCrtcInfoFn xrr_get_crtc_info;
XRRFreeCrtcInfoFn xrr_free_crtc_info;

// ---------------------------------------------------------------------------------------------------------------------
// Xcursor

<* XcursorImage: ARGB32 pixels, premultiplied alpha. *>
struct XcursorImage
{
	CUInt version;
	CUInt size;
	CUInt width;
	CUInt height;
	CUInt xhot;
	CUInt yhot;
	CUInt delay;
	CUInt* pixels;
}

alias XcursorLibraryLoadCursorFn = fn xlib::Cursor(void* display, ZString name);
alias XcursorImageCreateFn = fn XcursorImage*(CInt width, CInt height);
alias XcursorImageDestroyFn = fn void(XcursorImage* image);
alias XcursorImageLoadCursorFn = fn xlib::Cursor(void* display, XcursorImage* image);

<* libXcursor entry points (null until `load_xcursor` succeeded). *>
XcursorLibraryLoadCursorFn xcursor_library_load_cursor;
XcursorImageCreateFn xcursor_image_create;
XcursorImageDestroyFn xcursor_image_destroy;
XcursorImageLoadCursorFn xcursor_image_load_cursor;

// ---------------------------------------------------------------------------------------------------------------------
// XShape

<* XRectangle *>
struct XRectangle
{
	CShort x;
	CShort y;
	CUShort width;
	CUShort height;
}

<* ShapeInput: the input region of a window. *>
const CInt SHAPE_INPUT = 2;
<* ShapeSet *>
const CInt SHAPE_SET = 0;
<* Unsorted *>
const CInt SHAPE_UNSORTED = 0;

alias XShapeQueryExtensionFn = fn xlib::XBool(void* display, CInt* event_base, CInt* error_base);
alias XShapeCombineRectanglesFn = fn void(void* display, xlib::XWindow window, CInt dest_kind, CInt x_off, CInt y_off,
                                          XRectangle* rectangles, CInt n_rects, CInt op, CInt ordering);
alias XShapeCombineMaskFn = fn void(void* display, xlib::XWindow window, CInt dest_kind, CInt x_off, CInt y_off, xlib::Pixmap src, CInt op);

<* libXext entry points (null until `load_xshape` succeeded). *>
XShapeQueryExtensionFn xshape_query_extension;
XShapeCombineRectanglesFn xshape_combine_rectangles;
XShapeCombineMaskFn xshape_combine_mask;

// ---------------------------------------------------------------------------------------------------------------------
// XInput2

<* XIEventMask *>
struct XIEventMask
{
	CInt deviceid;
	CInt mask_len;
	char* mask;
}

<* XIValuatorState *>
struct XIValuatorState
{
	CInt mask_len;
	char* mask;
	double* values;
}

<* XIRawEvent (XI_RawMotion and friends). *>
struct XIRawEvent
{
	CInt type;
	CULong serial;
	xlib::XBool send_event;
	void* display;
	CInt extension;
	CInt evtype;
	xlib::Time time;
	CInt deviceid;
	CInt sourceid;
	CInt detail;
	CInt flags;
	XIValuatorState valuators;
	double* raw_values;
}

<* XIAllMasterDevices *>
const CInt XI_ALL_MASTER_DEVICES = 1;
<* XI_RawMotion *>
const CInt XI_RAW_MOTION = 17;

alias XIQueryVersionFn = fn CInt(void* display, CInt* major, CInt* minor);
alias XISelectEventsFn = fn CInt(void* display, xlib::XWindow window, XIEventMask* masks, CInt num_masks);

<* libXi entry points (null until `load_xinput2` succeeded). *>
XIQueryVersionFn xi_query_version;
XISelectEventsFn xi_select_events;

// ---------------------------------------------------------------------------------------------------------------------
// Loading

<* The extension library is not installed or misses a function. *>
excuse EXTENSION_UNAVAILABLE;

<* Load state of one library: 0 = not tried, 1 = loaded, -1 = unavailable. *>
int g_xrandr @local;
int g_xcursor @local;
int g_xshape @local;
int g_xinput2 @local;

<* Resolve `name` in `lib` into `#fn_ptr`; sets `*missing` if absent. *>
macro void @sym(DylibHandle lib, #fn_ptr, ZString name, bool* missing) @local
{
	#fn_ptr = ($Typeof(#fn_ptr))os::dlsym(lib, name);
	if (!#fn_ptr) *missing = true;
}

<* dlopen the first of `names` that exists. *>
fn DylibHandle? open_lib(ZString a, ZString b) @local => os::dlopen_any(a, b);

<* Load libXrandr (once). @return? EXTENSION_UNAVAILABLE *>
fn void? load_xrandr()
{
	if (g_xrandr == 1) return;
	if (g_xrandr == -1) return EXTENSION_UNAVAILABLE~;
	g_xrandr = -1;
	DylibHandle lib = open_lib("libXrandr.so.2", "libXrandr.so") ?? EXTENSION_UNAVAILABLE~!;
	bool missing;
	@sym(lib, xrr_query_extension, "XRRQueryExtension", &missing);
	@sym(lib, xrr_get_monitors, "XRRGetMonitors", &missing);
	@sym(lib, xrr_free_monitors, "XRRFreeMonitors", &missing);
	@sym(lib, xrr_get_screen_resources_current, "XRRGetScreenResourcesCurrent", &missing);
	@sym(lib, xrr_free_screen_resources, "XRRFreeScreenResources", &missing);
	@sym(lib, xrr_get_output_info, "XRRGetOutputInfo", &missing);
	@sym(lib, xrr_free_output_info, "XRRFreeOutputInfo", &missing);
	@sym(lib, xrr_get_crtc_info, "XRRGetCrtcInfo", &missing);
	@sym(lib, xrr_free_crtc_info, "XRRFreeCrtcInfo", &missing);
	if (missing) return EXTENSION_UNAVAILABLE~;
	g_xrandr = 1;
}

<* Load libXcursor (once). @return? EXTENSION_UNAVAILABLE *>
fn void? load_xcursor()
{
	if (g_xcursor == 1) return;
	if (g_xcursor == -1) return EXTENSION_UNAVAILABLE~;
	g_xcursor = -1;
	DylibHandle lib = open_lib("libXcursor.so.1", "libXcursor.so") ?? EXTENSION_UNAVAILABLE~!;
	bool missing;
	@sym(lib, xcursor_library_load_cursor, "XcursorLibraryLoadCursor", &missing);
	@sym(lib, xcursor_image_create, "XcursorImageCreate", &missing);
	@sym(lib, xcursor_image_destroy, "XcursorImageDestroy", &missing);
	@sym(lib, xcursor_image_load_cursor, "XcursorImageLoadCursor", &missing);
	if (missing) return EXTENSION_UNAVAILABLE~;
	g_xcursor = 1;
}

<* Load libXext's XShape functions (once). @return? EXTENSION_UNAVAILABLE *>
fn void? load_xshape()
{
	if (g_xshape == 1) return;
	if (g_xshape == -1) return EXTENSION_UNAVAILABLE~;
	g_xshape = -1;
	DylibHandle lib = open_lib("libXext.so.6", "libXext.so") ?? EXTENSION_UNAVAILABLE~!;
	bool missing;
	@sym(lib, xshape_query_extension, "XShapeQueryExtension", &missing);
	@sym(lib, xshape_combine_rectangles, "XShapeCombineRectangles", &missing);
	@sym(lib, xshape_combine_mask, "XShapeCombineMask", &missing);
	if (missing) return EXTENSION_UNAVAILABLE~;
	g_xshape = 1;
}

<* Load libXi's XInput2 functions (once). @return? EXTENSION_UNAVAILABLE *>
fn void? load_xinput2()
{
	if (g_xinput2 == 1) return;
	if (g_xinput2 == -1) return EXTENSION_UNAVAILABLE~;
	g_xinput2 = -1;
	DylibHandle lib = open_lib("libXi.so.6", "libXi.so") ?? EXTENSION_UNAVAILABLE~!;
	bool missing;
	@sym(lib, xi_query_version, "XIQueryVersion", &missing);
	@sym(lib, xi_select_events, "XISelectEvents", &missing);
	if (missing) return EXTENSION_UNAVAILABLE~;
	g_xinput2 = 1;
}

// ---------------------------------------------------------------------------------------------------------------------
// Pure helpers (no X server needed)

<*
 The refresh rate of a video mode in millihertz: dot clock / (htotal * vtotal), adjusted for double-scan and
 interlaced modes (winit's `mode_refresh_rate_millihertz`). 0 if the mode has no timing.
*>
fn uint mode_refresh_millihertz(ulong dot_clock, uint h_total, uint v_total, ulong flags)
{
	// Like xrandr: double scan doubles the lines of a frame, interlacing halves them (two fields per frame).
	ulong rate = dot_clock * 1000;
	ulong lines = (ulong)h_total * v_total;
	if (flags & RR_DOUBLE_SCAN) lines *= 2;
	if (flags & RR_INTERLACE) rate *= 2;
	if (!dot_clock || !lines) return 0;
	return (uint)((rate + lines / 2) / lines);
}

<*
 The motion of an XI_RawMotion event: the values of valuators 0 (x) and 1 (y) among the ones set in `mask`
 (`values` holds one entry per set bit, in bit order). Missing axes are 0.
*>
fn double[<2>] raw_motion_delta(char[] mask, double* values)
{
	double[<2>] delta;
	usz index = 0;
	for (usz bit = 0; bit < mask.len * 8; bit++)
	{
		if (!(mask[bit >> 3] & (char)(1 << (bit & 7)))) continue;
		if (bit < 2) delta[bit] = values[index];
		index++;
		if (bit >= 1) break;
	}
	return delta;
}
