<*
 raw_window_handle - a renderer-independent description of a native window (the C3 analogue
 of Rust's raw-window-handle crate). Window backends (egui_win32, egui_x11, egui_cocoa) hand
 one out from `Window.native_handle()`; renderers (egui_vulkan, egui_wgpu, ...) create their
 surface from it. This module has no dependencies and is always compiled.

 ```
 NativeWindowHandle handle = window.native_handle();
 switch (handle.kind)
 {
     case WIN32: // handle.display = HINSTANCE, handle.window = HWND
     case XLIB:  // handle.display = Display*,  handle.window = X11 Window id
     case METAL: // handle.display = CAMetalLayer*
 }
 ```
*>
module raw_window_handle;

<* Which kind of native window a handle describes (RawWindowHandle's variants). *>
enum SurfaceKind : char
{
	WIN32,    // display = HINSTANCE, window = HWND
	XLIB,     // display = Display*, window = X11 Window id
	METAL,    // display = CAMetalLayer* (macOS), window unused
}

<* A native window to render to (raw-window-handle's RawWindowHandle + RawDisplayHandle in one). *>
struct NativeWindowHandle
{
	<* The windowing system. *>
	SurfaceKind kind;
	<* HINSTANCE (WIN32), Display* (XLIB) or CAMetalLayer* (METAL). *>
	void* display;
	<* HWND (WIN32) or the X11 Window id (XLIB); 0 for METAL. *>
	ulong window;
}

<* False for an empty handle (no native window could be found). *>
fn bool NativeWindowHandle.is_valid(&self) => self.display != null;

<* A NativeWindowHandle for a Win32 window. *>
fn NativeWindowHandle win32_window_handle(void* hinstance, void* hwnd) => { WIN32, hinstance, (ulong)(uptr)hwnd };
<* A NativeWindowHandle for an Xlib window. *>
fn NativeWindowHandle xlib_window_handle(void* display, ulong window) => { XLIB, display, window };
<* A NativeWindowHandle for a CAMetalLayer (macOS). *>
fn NativeWindowHandle metal_layer_handle(void* ca_metal_layer) => { METAL, ca_metal_layer, 0 };
