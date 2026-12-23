<*
 egui_win32 input state: the window's messages become `egui_winit::WindowEvent`s (window.c3), and the shared
 `egui_winit::State` (re-exported as `egui_win32::State`, see window.c3) turns those into egui input and applies egui's
 `PlatformOutput`. This file keeps the Windows-only helpers State needs from the window.
*>
module egui_win32 @feat(WIN32);
import egui_win32::ffi;

<* Open a URL (or file) with the user's default handler (ShellExecuteW "open"). *>
fn void open_url(ffi::Hwnd hwnd, String url)
{
	@pool()
	{
		Char16* op = "open".to_temp_wstring()!!;
		if (try w = url.to_temp_wstring()) ffi::shell_execute_w(hwnd, op, w, null, null, ffi::SW_SHOWNORMAL);
	};
}
