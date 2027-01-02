<*
 Window.native_handle(): the platform window behind an SDL window, read from SDL's window
 properties, as a raw_window_handle::NativeWindowHandle (what egui_vulkan's Painter.init takes).
*>
module egui_sdl3 @feat(EGUI_SDL3);
import raw_window_handle, sdl3, egui_sdl3::ffi;

<*
 The native window: HWND + HINSTANCE on Windows, Display* + Window on X11, a CAMetalLayer on
 macOS (an SDL Metal view is created on first use and destroyed with the window). Under Wayland
 there is no X11 window: the handle is empty - use `create_vulkan_surface` there instead.
*>
fn NativeWindowHandle Window.native_handle(&self) @dynamic
{
	SdlPropertiesID props = self.handle ? sdl3::getWindowProperties(self.handle) : 0;
	$switch:
		$case env::WIN32:
			void* hwnd = sdl3::getPointerProperty(props, (char*)SdlWindowProperties.WIN32_HWND_POINTER, null);
			void* hinstance = sdl3::getPointerProperty(props, (char*)SdlWindowProperties.WIN32_INSTANCE_POINTER, null);
			return raw_window_handle::win32_window_handle(hinstance, hwnd);
		$case env::DARWIN:
			if (!self.metal_view && self.handle) self.metal_view = ffi::metal_create_view(self.handle);
			return raw_window_handle::metal_layer_handle(self.metal_view ? ffi::metal_get_layer(self.metal_view) : null);
		$default:
			void* display = sdl3::getPointerProperty(props, (char*)SdlWindowProperties.X11_DISPLAY_POINTER, null);
			long window = sdl3::getNumberProperty(props, (char*)SdlWindowProperties.X11_WINDOW_NUMBER, 0);
			return raw_window_handle::xlib_window_handle(display, (ulong)window);
	$endswitch
}
