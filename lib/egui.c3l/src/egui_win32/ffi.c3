<*
 egui_win32::ffi - the small slice of the Win32 API the backend needs, declared with plain C3
 types (HWND & co. are `void*`). Kept in its own module so the rest of egui_win32 reads like
 ordinary C3, and so it does not depend on which functions `std::os::win32` happens to bind.
*>
module egui_win32::ffi @feat(WIN32) @link("user32", "gdi32", "shell32", "kernel32", "dwmapi", "imm32", "advapi32", "shcore");

<* Win32 handle types. *>
alias Hwnd = void*;
alias Handle = void*;
alias WndProc = fn iptr(Hwnd hwnd, uint msg, uptr wparam, iptr lparam);

<* POINT *>
struct Point
{
	int x;
	int y;
}

<* RECT *>
struct WinRect
{
	int left;
	int top;
	int right;
	int bottom;
}

<* MSG *>
struct Msg
{
	Hwnd hwnd;
	uint message;
	uptr wparam;
	iptr lparam;
	uint time;
	Point pt;
	uint l_private;
}

<* WNDCLASSEXW *>
struct WndClassExW
{
	uint cb_size;
	uint style;
	WndProc wnd_proc;
	int cls_extra;
	int wnd_extra;
	Handle instance;
	Handle icon;
	Handle cursor;
	Handle background;
	Char16* menu_name;
	Char16* class_name;
	Handle icon_small;
}

<* TRACKMOUSEEVENT *>
struct TrackMouseEventInfo
{
	uint cb_size;
	uint flags;
	Hwnd hwnd_track;
	uint hover_time;
}

<* MINMAXINFO *>
struct MinMaxInfo
{
	Point reserved;
	Point max_size;
	Point max_position;
	Point min_track_size;
	Point max_track_size;
}

<* PAINTSTRUCT *>
struct PaintStruct
{
	Handle hdc;
	int erase;
	WinRect rc_paint;
	int restore;
	int inc_update;
	char[32] reserved;
}

// ---- messages
<* Window messages (WM_*). *>
const uint WM_NULL = 0x0000;
const uint WM_CREATE = 0x0001;
const uint WM_DESTROY = 0x0002;
const uint WM_SIZE = 0x0005;
const uint WM_SETFOCUS = 0x0007;
const uint WM_KILLFOCUS = 0x0008;
const uint WM_PAINT = 0x000F;
const uint WM_CLOSE = 0x0010;
const uint WM_ERASEBKGND = 0x0014;
const uint WM_SETCURSOR = 0x0020;
const uint WM_GETMINMAXINFO = 0x0024;
const uint WM_NCCALCSIZE = 0x0083;
const uint WM_NCLBUTTONDOWN = 0x00A1;
const uint WM_KEYDOWN = 0x0100;
const uint WM_KEYUP = 0x0101;
const uint WM_CHAR = 0x0102;
const uint WM_SYSKEYDOWN = 0x0104;
const uint WM_SYSKEYUP = 0x0105;
const uint WM_SYSCHAR = 0x0106;
const uint WM_TIMER = 0x0113;
const uint WM_MOUSEMOVE = 0x0200;
const uint WM_LBUTTONDOWN = 0x0201;
const uint WM_LBUTTONUP = 0x0202;
const uint WM_LBUTTONDBLCLK = 0x0203;
const uint WM_RBUTTONDOWN = 0x0204;
const uint WM_RBUTTONUP = 0x0205;
const uint WM_RBUTTONDBLCLK = 0x0206;
const uint WM_MBUTTONDOWN = 0x0207;
const uint WM_MBUTTONUP = 0x0208;
const uint WM_MBUTTONDBLCLK = 0x0209;
const uint WM_MOUSEWHEEL = 0x020A;
const uint WM_XBUTTONDOWN = 0x020B;
const uint WM_XBUTTONUP = 0x020C;
const uint WM_XBUTTONDBLCLK = 0x020D;
const uint WM_MOUSEHWHEEL = 0x020E;
const uint WM_CAPTURECHANGED = 0x0215;
const uint WM_ENTERSIZEMOVE = 0x0231;
const uint WM_EXITSIZEMOVE = 0x0232;
const uint WM_MOUSELEAVE = 0x02A3;
const uint WM_DPICHANGED = 0x02E0;

// ---- styles and flags
<* Window class and window styles. *>
const uint CS_VREDRAW = 0x0001;
const uint CS_HREDRAW = 0x0002;
const uint CS_OWNDC = 0x0020;
const uint WS_OVERLAPPED = 0x00000000;
const uint WS_CAPTION = 0x00C00000;
const uint WS_SYSMENU = 0x00080000;
const uint WS_THICKFRAME = 0x00040000;
const uint WS_MINIMIZEBOX = 0x00020000;
const uint WS_MAXIMIZEBOX = 0x00010000;
const uint WS_CLIPCHILDREN = 0x02000000;
const uint WS_CLIPSIBLINGS = 0x04000000;
const uint WS_OVERLAPPEDWINDOW = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX;
const uint WS_EX_APPWINDOW = 0x00040000;
const int CW_USEDEFAULT = (int)0x80000000;
const int GWLP_USERDATA = -21;
const int SW_HIDE = 0;
const int SW_SHOWNORMAL = 1;
const int SW_SHOW = 5;
const uint PM_REMOVE = 0x0001;
const uint QS_ALLINPUT = 0x04FF;
const uint INFINITE = 0xFFFFFFFF;
const uint SWP_NOZORDER = 0x0004;
const uint SWP_NOACTIVATE = 0x0010;
const uint SWP_NOMOVE = 0x0002;
const uint TME_LEAVE = 0x00000002;
const uint SIZE_MINIMIZED = 1;
const uint HTCLIENT = 1;
const uint HTCAPTION = 2;
const uint HTLEFT = 10;
const uint HTRIGHT = 11;
const uint HTTOP = 12;
const uint HTTOPLEFT = 13;
const uint HTTOPRIGHT = 14;
const uint HTBOTTOM = 15;
const uint HTBOTTOMLEFT = 16;
const uint HTBOTTOMRIGHT = 17;
const uint SWP_NOSIZE = 0x0001;
const uint SWP_FRAMECHANGED = 0x0020;
const int SM_CXFRAME = 32;
const int SM_CYFRAME = 33;
const int SM_CXPADDEDBORDER = 92;
const uint CF_UNICODETEXT = 13;
const uint GMEM_MOVEABLE = 0x0002;
const uint XBUTTON1 = 0x0001;
const uint XBUTTON2 = 0x0002;
const uint USER_DEFAULT_SCREEN_DPI = 96;
const iptr DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4;

// ---- cursors (IDC_*), passed to LoadCursorW as MAKEINTRESOURCE
<* Standard cursor ids (IDC_*). *>
const uint IDC_ARROW = 32512;
const uint IDC_IBEAM = 32513;
const uint IDC_WAIT = 32514;
const uint IDC_CROSS = 32515;
const uint IDC_SIZENWSE = 32642;
const uint IDC_SIZENESW = 32643;
const uint IDC_SIZEWE = 32644;
const uint IDC_SIZENS = 32645;
const uint IDC_SIZEALL = 32646;
const uint IDC_NO = 32648;
const uint IDC_HAND = 32649;

// ---- virtual keys
<* Virtual key codes (VK_*). *>
const uint VK_BACK = 0x08;
const uint VK_TAB = 0x09;
const uint VK_RETURN = 0x0D;
const uint VK_SHIFT = 0x10;
const uint VK_CONTROL = 0x11;
const uint VK_MENU = 0x12;
const uint VK_ESCAPE = 0x1B;
const uint VK_SPACE = 0x20;
const uint VK_PRIOR = 0x21;
const uint VK_NEXT = 0x22;
const uint VK_END = 0x23;
const uint VK_HOME = 0x24;
const uint VK_LEFT = 0x25;
const uint VK_UP = 0x26;
const uint VK_RIGHT = 0x27;
const uint VK_DOWN = 0x28;
const uint VK_INSERT = 0x2D;
const uint VK_DELETE = 0x2E;
const uint VK_LWIN = 0x5B;
const uint VK_RWIN = 0x5C;
const uint VK_NUMPAD0 = 0x60;
const uint VK_NUMPAD9 = 0x69;
const uint VK_MULTIPLY = 0x6A;
const uint VK_ADD = 0x6B;
const uint VK_SUBTRACT = 0x6D;
const uint VK_DECIMAL = 0x6E;
const uint VK_DIVIDE = 0x6F;
const uint VK_F1 = 0x70;
const uint VK_F12 = 0x7B;
const uint VK_OEM_1 = 0xBA;      // ;:
const uint VK_OEM_PLUS = 0xBB;   // =+
const uint VK_OEM_COMMA = 0xBC;
const uint VK_OEM_MINUS = 0xBD;
const uint VK_OEM_PERIOD = 0xBE;
const uint VK_OEM_2 = 0xBF;      // /?
const uint VK_OEM_3 = 0xC0;      // `~
const uint VK_OEM_4 = 0xDB;      // [{
const uint VK_OEM_5 = 0xDC;      // \|
const uint VK_OEM_6 = 0xDD;      // ]}
const uint VK_OEM_7 = 0xDE;      // '"

// ---- user32
<* user32 functions. *>
extern fn ushort register_class_ex_w(WndClassExW* wc) @cname("RegisterClassExW");
extern fn int unregister_class_w(Char16* class_name, Handle instance) @cname("UnregisterClassW");
extern fn Hwnd create_window_ex_w(uint ex_style, Char16* class_name, Char16* title, uint style, int x, int y,
                                  int w, int h, Hwnd parent, Handle menu, Handle instance, void* param) @cname("CreateWindowExW");
extern fn int destroy_window(Hwnd hwnd) @cname("DestroyWindow");
extern fn iptr def_window_proc_w(Hwnd hwnd, uint msg, uptr wparam, iptr lparam) @cname("DefWindowProcW");
extern fn int peek_message_w(Msg* msg, Hwnd hwnd, uint min, uint max, uint remove) @cname("PeekMessageW");
extern fn int translate_message(Msg* msg) @cname("TranslateMessage");
extern fn iptr dispatch_message_w(Msg* msg) @cname("DispatchMessageW");
extern fn int post_message_w(Hwnd hwnd, uint msg, uptr wparam, iptr lparam) @cname("PostMessageW");
extern fn uint msg_wait_for_multiple_objects(uint count, Handle* handles, int wait_all, uint ms, uint wake_mask) @cname("MsgWaitForMultipleObjects");
extern fn iptr set_window_long_ptr_w(Hwnd hwnd, int index, iptr value) @cname("SetWindowLongPtrW");
extern fn iptr get_window_long_ptr_w(Hwnd hwnd, int index) @cname("GetWindowLongPtrW");
extern fn int show_window(Hwnd hwnd, int cmd) @cname("ShowWindow");
extern fn int update_window(Hwnd hwnd) @cname("UpdateWindow");
extern fn int set_window_text_w(Hwnd hwnd, Char16* text) @cname("SetWindowTextW");
extern fn int get_client_rect(Hwnd hwnd, WinRect* rect) @cname("GetClientRect");
extern fn int get_window_rect(Hwnd hwnd, WinRect* rect) @cname("GetWindowRect");
extern fn int set_window_pos(Hwnd hwnd, Hwnd after, int x, int y, int w, int h, uint flags) @cname("SetWindowPos");
extern fn int adjust_window_rect_ex_for_dpi(WinRect* rect, uint style, int menu, uint ex_style, uint dpi) @cname("AdjustWindowRectExForDpi");
extern fn uint get_dpi_for_window(Hwnd hwnd) @cname("GetDpiForWindow");
extern fn int set_process_dpi_awareness_context(iptr value) @cname("SetProcessDpiAwarenessContext");
extern fn int set_process_dpi_aware() @cname("SetProcessDPIAware");
extern fn int is_iconic(Hwnd hwnd) @cname("IsIconic");
extern fn int is_zoomed(Hwnd hwnd) @cname("IsZoomed");
extern fn int set_foreground_window(Hwnd hwnd) @cname("SetForegroundWindow");
extern fn iptr send_message_w(Hwnd hwnd, uint msg, uptr wparam, iptr lparam) @cname("SendMessageW");
extern fn int get_system_metrics_for_dpi(int index, uint dpi) @cname("GetSystemMetricsForDpi");
extern fn int invalidate_rect(Hwnd hwnd, WinRect* rect, int erase) @cname("InvalidateRect");
extern fn int validate_rect(Hwnd hwnd, WinRect* rect) @cname("ValidateRect");
extern fn Handle begin_paint(Hwnd hwnd, PaintStruct* ps) @cname("BeginPaint");
extern fn int end_paint(Hwnd hwnd, PaintStruct* ps) @cname("EndPaint");
extern fn int track_mouse_event(TrackMouseEventInfo* info) @cname("TrackMouseEvent");
extern fn Hwnd set_capture(Hwnd hwnd) @cname("SetCapture");
extern fn int release_capture() @cname("ReleaseCapture");
extern fn Hwnd get_capture() @cname("GetCapture");
extern fn short get_key_state(int vk) @cname("GetKeyState");
extern fn Handle load_cursor_w(Handle instance, Char16* name) @cname("LoadCursorW");
extern fn Handle set_cursor(Handle cursor) @cname("SetCursor");
extern fn int get_cursor_pos(Point* p) @cname("GetCursorPos");
extern fn int screen_to_client(Hwnd hwnd, Point* p) @cname("ScreenToClient");
extern fn uptr set_timer(Hwnd hwnd, uptr id, uint ms, void* timer_proc) @cname("SetTimer");
extern fn int kill_timer(Hwnd hwnd, uptr id) @cname("KillTimer");
extern fn int open_clipboard(Hwnd owner) @cname("OpenClipboard");
extern fn int close_clipboard() @cname("CloseClipboard");
extern fn int empty_clipboard() @cname("EmptyClipboard");
extern fn Handle get_clipboard_data(uint format) @cname("GetClipboardData");
extern fn Handle set_clipboard_data(uint format, Handle mem) @cname("SetClipboardData");

extern fn int is_clipboard_format_available(uint format) @cname("IsClipboardFormatAvailable");
extern fn int client_to_screen(Hwnd hwnd, Point* p) @cname("ClientToScreen");
extern fn int set_cursor_pos(int x, int y) @cname("SetCursorPos");
extern fn int clip_cursor(WinRect* rect) @cname("ClipCursor");
extern fn int is_window_visible(Hwnd hwnd) @cname("IsWindowVisible");
extern fn Hwnd get_foreground_window() @cname("GetForegroundWindow");
extern fn Hwnd get_focus() @cname("GetFocus");
extern fn int get_window_placement(Hwnd hwnd, WindowPlacement* wp) @cname("GetWindowPlacement");
extern fn int set_window_placement(Hwnd hwnd, WindowPlacement* wp) @cname("SetWindowPlacement");
extern fn Handle monitor_from_window(Hwnd hwnd, uint flags) @cname("MonitorFromWindow");
extern fn int get_monitor_info_w(Handle monitor, MonitorInfoExW* info) @cname("GetMonitorInfoW");
extern fn int enum_display_monitors(Handle hdc, WinRect* clip, MonitorEnumProc proc, iptr data) @cname("EnumDisplayMonitors");
extern fn int enum_display_settings_w(Char16* device, uint mode, void* devmode) @cname("EnumDisplaySettingsW");
extern fn Handle get_system_menu(Hwnd hwnd, int revert) @cname("GetSystemMenu");
extern fn int enable_menu_item(Handle menu, uint item, uint enable) @cname("EnableMenuItem");
extern fn int flash_window_ex(FlashWInfo* info) @cname("FlashWindowEx");
extern fn int set_window_display_affinity(Hwnd hwnd, uint affinity) @cname("SetWindowDisplayAffinity");
extern fn Handle create_icon_indirect(IconInfo* info) @cname("CreateIconIndirect");
extern fn int destroy_icon(Handle icon) @cname("DestroyIcon");
extern fn int destroy_cursor(Handle cursor) @cname("DestroyCursor");
extern fn uint map_virtual_key_w(uint code, uint map_type) @cname("MapVirtualKeyW");

<* WINDOWPLACEMENT *>
struct WindowPlacement
{
	uint length;
	uint flags;
	uint show_cmd;
	Point min_position;
	Point max_position;
	WinRect normal_position;
}

<* MONITORINFOEXW *>
struct MonitorInfoExW
{
	uint cb_size;
	WinRect rc_monitor;
	WinRect rc_work;
	uint flags;
	Char16[32] device;
}

<* MONITORENUMPROC *>
alias MonitorEnumProc = fn int(Handle monitor, Handle hdc, WinRect* rect, iptr data);

<* FLASHWINFO *>
struct FlashWInfo
{
	uint cb_size;
	Hwnd hwnd;
	uint flags;
	uint count;
	uint timeout;
}

<* ICONINFO *>
struct IconInfo
{
	int is_icon;
	uint x_hotspot;
	uint y_hotspot;
	Handle mask;
	Handle color;
}

<* BITMAPV5HEADER (the parts used: the rest stays zero). *>
struct BitmapV5Header
{
	uint size;
	int width;
	int height;
	ushort planes;
	ushort bit_count;
	uint compression;
	uint size_image;
	int x_pels_per_meter;
	int y_pels_per_meter;
	uint clr_used;
	uint clr_important;
	uint red_mask;
	uint green_mask;
	uint blue_mask;
	uint alpha_mask;
	uint cs_type;
	char[36] endpoints;
	uint gamma_red;
	uint gamma_green;
	uint gamma_blue;
	uint intent;
	uint profile_data;
	uint profile_size;
	uint reserved;
}

<* More window messages, styles and flags. *>
const uint WM_MOVE = 0x0003;
const uint WM_SETICON = 0x0080;
const uint WM_SETTINGCHANGE = 0x001A;
const uint WM_IME_STARTCOMPOSITION = 0x010D;
const uint WM_IME_ENDCOMPOSITION = 0x010E;
const uint WM_IME_COMPOSITION = 0x010F;
const uint WM_IME_SETCONTEXT = 0x0281;
const uint WM_DROPFILES = 0x0233;
const uint WM_GETOBJECT = 0x003D;
const uint WM_ENTERMENULOOP = 0x0211;
const uint WM_EXITMENULOOP = 0x0212;
const uint WM_APP = 0x8000;
const uint WS_POPUP = 0x80000000;
const uint WS_VISIBLE = 0x10000000;
const uint WS_EX_LAYERED = 0x00080000;
const uint WS_EX_TRANSPARENT = 0x00000020;
const int GWL_STYLE = -16;
const int GWL_EXSTYLE = -20;
const int SW_MINIMIZE = 6;
const int SW_MAXIMIZE = 3;
const int SW_RESTORE = 9;
const int SW_SHOWNOACTIVATE = 4;
const uint SWP_SHOWWINDOW = 0x0040;
const uint SWP_NOOWNERZORDER = 0x0200;
const Hwnd HWND_TOP = (Hwnd)(iptr)0;
const Hwnd HWND_BOTTOM = (Hwnd)(iptr)1;
const Hwnd HWND_TOPMOST = (Hwnd)(uptr)0xFFFF_FFFF_FFFF_FFFF;
const Hwnd HWND_NOTOPMOST = (Hwnd)(uptr)0xFFFF_FFFF_FFFF_FFFE;
const uint MONITOR_DEFAULTTONEAREST = 2;
const uint MONITOR_DEFAULTTOPRIMARY = 1;
const uint MONITORINFOF_PRIMARY = 1;
const uint ENUM_CURRENT_SETTINGS = 0xFFFFFFFF;
const uint SC_CLOSE = 0xF060;
const uint MF_BYCOMMAND = 0;
const uint MF_ENABLED = 0;
const uint MF_GRAYED = 1;
const uint FLASHW_STOP = 0;
const uint FLASHW_ALL = 3;
const uint FLASHW_TIMERNOFG = 12;
const uint FLASHW_TRAY = 2;
const uint WDA_NONE = 0;
const uint WDA_EXCLUDEFROMCAPTURE = 0x11;
const uint ICON_SMALL = 0;
const uint ICON_BIG = 1;
const uint CF_DIB = 8;
const uint CF_DIBV5 = 17;
const uint VK_PROCESSKEY = 0xE5;
const uint VK_RMENU = 0xA5;
const uint DWMWA_USE_IMMERSIVE_DARK_MODE = 20;

// ---- imm32 (input method editor)
<* COMPOSITIONFORM / CANDIDATEFORM *>
struct CompositionForm
{
	uint style;
	Point current_pos;
	WinRect area;
}
<* CANDIDATEFORM *>
struct CandidateForm
{
	uint index;
	uint style;
	Point current_pos;
	WinRect area;
}
<* imm32 constants. *>
const uint GCS_COMPSTR = 0x0008;
const uint GCS_CURSORPOS = 0x0080;
const uint GCS_RESULTSTR = 0x0800;
const uint CFS_EXCLUDE = 0x0080;
const uint CFS_RECT = 0x0001;
const uint IACE_DEFAULT = 0x0010;
<* imm32 functions. *>
extern fn Handle imm_get_context(Hwnd hwnd) @cname("ImmGetContext");
extern fn int imm_release_context(Hwnd hwnd, Handle himc) @cname("ImmReleaseContext");
extern fn int imm_get_composition_string_w(Handle himc, uint index, void* buf, uint len) @cname("ImmGetCompositionStringW");
extern fn int imm_set_composition_window(Handle himc, CompositionForm* form) @cname("ImmSetCompositionWindow");
extern fn int imm_set_candidate_window(Handle himc, CandidateForm* form) @cname("ImmSetCandidateWindow");
extern fn int imm_associate_context_ex(Hwnd hwnd, Handle himc, uint flags) @cname("ImmAssociateContextEx");

// ---- advapi32 / shcore / shell32 drag and drop
<* advapi32 RegGetValueW (RRF_RT_REG_DWORD = 0x10). *>
extern fn int reg_get_value_w(Handle hkey, Char16* sub_key, Char16* value, uint flags, uint* type, void* data, uint* size) @cname("RegGetValueW");
<* HKEY_CURRENT_USER *>
const Handle HKEY_CURRENT_USER = (Handle)(uptr)0x80000001;
<* shcore GetDpiForMonitor (MDT_EFFECTIVE_DPI = 0). *>
extern fn int get_dpi_for_monitor(Handle monitor, int dpi_type, uint* dpi_x, uint* dpi_y) @cname("GetDpiForMonitor");
<* shell32 drag and drop of files. *>
extern fn void drag_accept_files(Hwnd hwnd, int accept) @cname("DragAcceptFiles");
extern fn uint drag_query_file_w(Handle hdrop, uint index, Char16* file, uint len) @cname("DragQueryFileW");
extern fn void drag_finish(Handle hdrop) @cname("DragFinish");
<* dwmapi DwmSetWindowAttribute. *>
extern fn int dwm_set_window_attribute(Hwnd hwnd, uint attribute, void* value, uint size) @cname("DwmSetWindowAttribute");
<* gdi32 bitmaps (for icons and cursors). *>
extern fn Handle create_bitmap(int width, int height, uint planes, uint bit_count, void* bits) @cname("CreateBitmap");
extern fn Handle create_dib_section(Handle hdc, void* bitmap_info, uint usage, void** bits, Handle section, uint offset) @cname("CreateDIBSection");

// ---- gdi32 / dwmapi (per-pixel transparent windows)
<* DWM_BLURBEHIND *>
struct DwmBlurBehind
{
	uint flags;          // DWM_BB_*
	int enable;
	Handle blur_region;  // HRGN
	int transition_on_maximized;
}
<* DwmEnableBlurBehindWindow flags. *>
const uint DWM_BB_ENABLE = 0x1;
const uint DWM_BB_BLURREGION = 0x2;
<* gdi32 functions. *>
extern fn Handle create_rect_rgn(int left, int top, int right, int bottom) @cname("CreateRectRgn");
extern fn int delete_object(Handle obj) @cname("DeleteObject");
extern fn int dwm_enable_blur_behind_window(Hwnd hwnd, DwmBlurBehind* bb) @cname("DwmEnableBlurBehindWindow");

// ---- kernel32
<* kernel32 functions. *>
extern fn Handle get_module_handle_w(Char16* name) @cname("GetModuleHandleW");
extern fn Handle global_alloc(uint flags, usz bytes) @cname("GlobalAlloc");
extern fn void* global_lock(Handle mem) @cname("GlobalLock");
extern fn int global_unlock(Handle mem) @cname("GlobalUnlock");
extern fn Handle global_free(Handle mem) @cname("GlobalFree");
extern fn usz global_size(Handle mem) @cname("GlobalSize");

// ---- shell32
<* shell32 ShellExecuteW. *>
extern fn Handle shell_execute_w(Hwnd hwnd, Char16* op, Char16* file, Char16* params, Char16* dir, int show) @cname("ShellExecuteW");

// ---- message parameter helpers (the C macros)
<* LOWORD *>
macro ushort loword(x) => (ushort)((uptr)x & 0xFFFF);
<* HIWORD *>
macro ushort hiword(x) => (ushort)(((uptr)x >> 16) & 0xFFFF);
<* GET_X_LPARAM *>
macro int get_x_lparam(iptr lp) => (int)(short)(ushort)((uptr)lp & 0xFFFF);
<* GET_Y_LPARAM *>
macro int get_y_lparam(iptr lp) => (int)(short)(ushort)(((uptr)lp >> 16) & 0xFFFF);
<* MAKEINTRESOURCEW *>
macro Char16* make_int_resource(uint id) => (Char16*)(uptr)id;
<* True while the virtual key `vk` is held down. *>
macro bool key_down(uint vk) => (get_key_state((int)vk) & 0x8000) != 0;
