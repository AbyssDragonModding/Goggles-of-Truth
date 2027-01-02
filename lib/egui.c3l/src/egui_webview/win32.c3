<*
 The Windows backend (win32.rs, wry_page.rs, win32/page_events.rs): a WebView2 page in a child window of egui's
 window, through the WebView2 COM API.

 Rust goes through wry and webview2-com. This port calls WebView2 directly with COM vtables and needs no SDK: it loads
 `WebView2Loader.dll` if the app ships one (next to the exe or on the DLL search path), and otherwise the installed
 Evergreen WebView2 Runtime (`EmbeddedBrowserWebView.dll`, found through the EdgeUpdate registry keys, as the loader
 itself does).

 WebView2 creates its environment and controller asynchronously, through the thread's message loop (which eframe
 runs). Until the controller exists, the backend queues what it is asked to do, and replays it in order.

 The page is a child window, and egui's surface may be composed below or above child windows: an opaque surface that
 the window presents itself (OpenGL, most Vulkan drivers) is below them, but a surface composed by DirectComposition is
 above them. That includes a transparent Vulkan swapchain, which NVIDIA's driver presents through a DXGI composition
 swapchain (`ViewportBuilder.with_transparent(true)`, as `eframe::custom_frame` uses), and egui_wgpu's
 `present_above_child_windows`. The backend works in both cases, so it doesn't need to know which one it gets:
 - its widget is BELOW (`embedded_widget::BELOW`): egui clears the page's rect to transparent, so a surface above the
   page shows it through the hole (Rust's mode with `apply_wgpu_configuration`);
 - each page has its own host window whose window region is the part of the view that egui does not paint over
   (`EmbeddedViewOutput.view_paint_areas`), so egui's windows and popups stay visible over a page that is above the
   surface (Rust's mode without `apply_wgpu_configuration`; shadows and rounded corners of egui windows then don't
   show over the page).
 Rust picks ABOVE unless `apply_wgpu_configuration` was called; the port can't tell how the driver composes the
 surface, so it uses BELOW with the window region, which shows the page either way.

 Pages store their profile (cookies, cache) in `%LOCALAPPDATA%\egui_webview\<exe name>.WebView2`.
*>
module egui_webview::win32 @feat(WIN32) @link("user32", "gdi32", "ole32", "advapi32", "kernel32");
import egui_webview, egui, emath, std::io, std::core::string, std::collections::list, raw_window_handle, std::os::env, std::math @norecurse, libc;

alias Hresult = int;
alias Hwnd = void*;

<* A COM interface id. *>
struct Guid
{
	uint data1;
	ushort data2;
	ushort data3;
	char[8] data4;
}

fn bool Guid.eq(&self, Guid* other) => mem::equals(self, other, Guid::size);

<* RECT *>
struct WinRect
{
	int left;
	int top;
	int right;
	int bottom;
}

<* Same rect? *>
fn bool rect_eq(WinRect a, WinRect b) => a.left == b.left && a.top == b.top && a.right == b.right && a.bottom == b.bottom;

<* EventRegistrationToken *>
struct EventToken
{
	long value;
}

const Guid IID_IUNKNOWN = { 0x00000000, 0x0000, 0x0000, { 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
const Guid IID_IMARSHAL = { 0x00000003, 0x0000, 0x0000, { 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
const Guid IID_IAGILE_OBJECT = { 0x94ea2b94, 0xe9cc, 0x49e0, { 0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90 } };
<* ICoreWebView2NavigationCompletedEventArgs2 *>
const Guid IID_NAVIGATION_COMPLETED_ARGS2 = { 0xFDF8B738, 0xEE1E, 0x4DB2, { 0xA3, 0x29, 0x8D, 0x7D, 0x7B, 0x74, 0xD7, 0x92 } };
<* ICoreWebView2ProcessFailedEventArgs2 *>
const Guid IID_PROCESS_FAILED_ARGS2 = { 0x4DAB9422, 0x46FA, 0x4C3E, { 0xA5, 0xD2, 0x41, 0xD2, 0x07, 0x1D, 0x36, 0x80 } };
<* ICoreWebView2_13 (adds get_Profile) *>
const Guid IID_ICOREWEBVIEW2_13 = { 0xF75F09A8, 0x667E, 0x4983, { 0x88, 0xD6, 0xC8, 0x77, 0x3F, 0x31, 0x5E, 0x84 } };

const Hresult S_OK = 0;
const Hresult E_NOINTERFACE = (int)0x80004002;
const Hresult E_FAIL = (int)0x80004005;
const Hresult RPC_E_CHANGED_MODE = (int)0x80010106;

// ---- vtable slots (IUnknown: 0 QueryInterface, 1 AddRef, 2 Release)

const VT_QUERY_INTERFACE = 0;
const VT_RELEASE = 2;
// ICoreWebView2Environment
const VT_ENV_CREATE_CONTROLLER = 3;
// ICoreWebView2Controller
const VT_CTRL_PUT_IS_VISIBLE = 4;
const VT_CTRL_PUT_BOUNDS = 6;
const VT_CTRL_PUT_ZOOM_FACTOR = 8;
const VT_CTRL_MOVE_FOCUS = 12;
const VT_CTRL_ADD_MOVE_FOCUS_REQUESTED = 13;
const VT_CTRL_ADD_GOT_FOCUS = 15;
const VT_CTRL_ADD_LOST_FOCUS = 17;
const VT_CTRL_NOTIFY_PARENT_WINDOW_POSITION_CHANGED = 23;
const VT_CTRL_CLOSE = 24;
const VT_CTRL_GET_CORE_WEBVIEW2 = 25;
// ICoreWebView2
const VT_WV_GET_SOURCE = 4;
const VT_WV_NAVIGATE = 5;
const VT_WV_ADD_NAVIGATION_STARTING = 7;
const VT_WV_ADD_NAVIGATION_COMPLETED = 15;
const VT_WV_ADD_PROCESS_FAILED = 25;
const VT_WV_ADD_SCRIPT_ON_DOCUMENT_CREATED = 27;
const VT_WV_REMOVE_SCRIPT_ON_DOCUMENT_CREATED = 28;
const VT_WV_EXECUTE_SCRIPT = 29;
const VT_WV_RELOAD = 31;
const VT_WV_ADD_WEB_MESSAGE_RECEIVED = 34;
const VT_WV_GET_CAN_GO_BACK = 38;
const VT_WV_GET_CAN_GO_FORWARD = 39;
const VT_WV_GO_BACK = 40;
const VT_WV_GO_FORWARD = 41;
const VT_WV_ADD_NEW_WINDOW_REQUESTED = 44;
// ICoreWebView2_13
const VT_WV13_GET_PROFILE = 105;
// ICoreWebView2Profile
const VT_PROFILE_PUT_PREFERRED_COLOR_SCHEME = 9;
// event args
const VT_NAV_STARTING_GET_URI = 3;
const VT_NAV_COMPLETED_GET_IS_SUCCESS = 3;
const VT_NAV_COMPLETED_GET_WEB_ERROR_STATUS = 4;
const VT_NAV_COMPLETED2_GET_HTTP_STATUS_CODE = 6;
const VT_MESSAGE_TRY_GET_STRING = 5;
const VT_NEW_WINDOW_GET_URI = 3;
const VT_NEW_WINDOW_PUT_HANDLED = 6;
const VT_NEW_WINDOW_GET_IS_USER_INITIATED = 8;
const VT_PROCESS_FAILED_GET_KIND = 3;
const VT_PROCESS_FAILED2_GET_REASON = 4;
const VT_PROCESS_FAILED2_GET_EXIT_CODE = 5;
const VT_MOVE_FOCUS_GET_REASON = 3;
const VT_MOVE_FOCUS_PUT_HANDLED = 5;

<* `COREWEBVIEW2_MOVE_FOCUS_REASON` *>
const int MOVE_FOCUS_PROGRAMMATIC = 0;
const int MOVE_FOCUS_NEXT = 1;
const int MOVE_FOCUS_PREVIOUS = 2;

alias ComFn0 = fn Hresult(void* self);
alias ComRelease = fn uint(void* self);
alias ComQueryInterface = fn Hresult(void* self, Guid* iid, void** out);
alias ComGetPtr = fn Hresult(void* self, void** out);
alias ComGetInt = fn Hresult(void* self, int* out);
alias ComPutInt = fn Hresult(void* self, int value);
alias ComPutDouble = fn Hresult(void* self, double value);
alias ComPutRect = fn Hresult(void* self, WinRect value);
alias ComWstr = fn Hresult(void* self, Char16* text);
alias ComWstrHandler = fn Hresult(void* self, Char16* text, void* handler);
alias ComGetWstr = fn Hresult(void* self, Char16** out);
alias ComAddHandler = fn Hresult(void* self, void* handler, EventToken* token);
alias ComCreateController = fn Hresult(void* self, Hwnd parent, void* handler);

<* `CreateCoreWebView2EnvironmentWithOptions` of WebView2Loader.dll. *>
alias CreateEnvironmentFn = fn Hresult(Char16* browser_folder, Char16* user_data_folder, void* options, void* handler);
<* `CreateWebViewEnvironmentWithOptionsInternal` of the runtime's EmbeddedBrowserWebView.dll (what the loader calls). *>
alias CreateEnvironmentInternalFn = fn Hresult(bool check_running_instance, int runtime_type, Char16* user_data_folder, void* options, void* handler);

<* The function in slot `slot` of the vtable of the COM object `obj`. *>
macro void* @vtable(void* obj, int slot) => (*(void***)obj)[slot];

<* IUnknown::Release, if `obj` is not null. *>
fn void com_release(void* obj)
{
	if (obj) ((ComRelease)@vtable(obj, VT_RELEASE))(obj);
}

<* IUnknown::QueryInterface; null if the object lacks `iid`. *>
fn void* com_query(void* obj, Guid* iid)
{
	void* out;
	if (((ComQueryInterface)@vtable(obj, VT_QUERY_INTERFACE))(obj, iid, &out) != S_OK) return null;
	return out;
}

// ---- Win32

const uint WS_CHILD = 0x40000000;
const uint WS_CLIPSIBLINGS = 0x04000000;
const uint WS_CLIPCHILDREN = 0x02000000;
const int GWL_STYLE = -16;
const uint SWP_NOZORDER = 0x0004;
const uint SWP_NOACTIVATE = 0x0010;
const int SW_HIDE = 0;
const int SW_SHOWNA = 8;
const int RGN_OR = 2;
const uint COINIT_APARTMENTTHREADED = 0x2;
const uint RRF_RT_REG_SZ = 0x00000002;
const void* HKEY_CURRENT_USER = (void*)(uptr)0x80000001;
const void* HKEY_LOCAL_MACHINE = (void*)(uptr)0x80000002;

alias WndProc = fn iptr(Hwnd hwnd, uint msg, uptr wparam, iptr lparam);

<* WNDCLASSEXW *>
struct WndClassExW
{
	uint cb_size;
	uint style;
	WndProc wnd_proc;
	int cls_extra;
	int wnd_extra;
	void* instance;
	void* icon;
	void* cursor;
	void* background;
	Char16* menu_name;
	Char16* class_name;
	void* icon_small;
}

extern fn void* load_library_w(Char16* name) @cname("LoadLibraryW");
extern fn void* get_proc_address(void* library, ZString name) @cname("GetProcAddress");
extern fn void* get_module_handle_w(Char16* name) @cname("GetModuleHandleW");
extern fn uint get_module_file_name_w(void* library, Char16* buffer, uint size) @cname("GetModuleFileNameW");
extern fn Hresult co_initialize_ex(void* reserved, uint flags) @cname("CoInitializeEx");
extern fn void co_task_mem_free(void* p) @cname("CoTaskMemFree");
extern fn int reg_get_value_w(void* hkey, Char16* sub_key, Char16* value, uint flags, uint* type, void* data, uint* size) @cname("RegGetValueW");
extern fn ushort register_class_ex_w(WndClassExW* wc) @cname("RegisterClassExW");
extern fn iptr def_window_proc_w(Hwnd hwnd, uint msg, uptr wparam, iptr lparam) @cname("DefWindowProcW");
extern fn Hwnd create_window_ex_w(uint ex_style, Char16* class_name, Char16* title, uint style, int x, int y, int w, int h, Hwnd parent, void* menu, void* instance, void* param) @cname("CreateWindowExW");
extern fn int destroy_window(Hwnd hwnd) @cname("DestroyWindow");
extern fn int set_window_pos(Hwnd hwnd, Hwnd after, int x, int y, int w, int h, uint flags) @cname("SetWindowPos");
extern fn int show_window(Hwnd hwnd, int cmd) @cname("ShowWindow");
extern fn int set_window_rgn(Hwnd hwnd, void* rgn, int redraw) @cname("SetWindowRgn");
extern fn void* create_rect_rgn(int left, int top, int right, int bottom) @cname("CreateRectRgn");
extern fn int combine_rgn(void* dest, void* src1, void* src2, int mode) @cname("CombineRgn");
extern fn int delete_object(void* obj) @cname("DeleteObject");
extern fn iptr get_window_long_ptr_w(Hwnd hwnd, int index) @cname("GetWindowLongPtrW");
extern fn iptr set_window_long_ptr_w(Hwnd hwnd, int index, iptr value) @cname("SetWindowLongPtrW");
extern fn Hwnd set_focus(Hwnd hwnd) @cname("SetFocus");
extern fn int get_window_rect(Hwnd hwnd, WinRect* rect) @cname("GetWindowRect");

// ---------------------------------------------------------------------------
// Loading WebView2

<* How WebView2 was found. *>
struct Loader
{
	bool tried;
	CreateEnvironmentFn create;
	CreateEnvironmentInternalFn create_internal;
	String error;
}

Loader g_loader @local;

<* The installed Evergreen WebView2 Runtime's client: `<location>\<version>\EBWebView\<arch>\EmbeddedBrowserWebView.dll`. *>
fn String? runtime_client_dll(Allocator allocator) @private
{
	const String CLIENT_KEY = "\\Microsoft\\EdgeUpdate\\Clients\\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}";
	@pool()
	{
		void*[3] roots = { HKEY_LOCAL_MACHINE, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE };
		String[3] keys = { "SOFTWARE\\WOW6432Node" +++ CLIENT_KEY, "Software" +++ CLIENT_KEY, "SOFTWARE" +++ CLIENT_KEY };
		foreach (i, root : roots)
		{
			String? location = reg_string(root, keys[i], "location");
			if (catch location) continue;
			String? version = reg_string(root, keys[i], "pv");
			if (catch version) continue;
			if (!location.len || !version.len || version == "0.0.0.0") continue;
			String arch = "x64"; // the targets of this port are x64
			return string::format(allocator, "%s\\%s\\EBWebView\\%s\\EmbeddedBrowserWebView.dll", location, version, arch);
		}
	};
	return NOT_FOUND~;
}

<* A REG_SZ value, in `tmem`. *>
fn String? reg_string(void* root, String key, String value) @private
{
	Char16* wkey = key.to_temp_wstring()!;
	Char16* wvalue = value.to_temp_wstring()!;
	uint size;
	if (reg_get_value_w(root, wkey, wvalue, RRF_RT_REG_SZ, null, null, &size) != 0 || size < 2) return NOT_FOUND~;
	Char16[] buffer = mem::temp_array(Char16, (sz)size / 2 + 1);
	if (reg_get_value_w(root, wkey, wvalue, RRF_RT_REG_SZ, null, buffer.ptr, &size) != 0) return NOT_FOUND~;
	usz len = 0;
	while (len < buffer.len && buffer[len]) len++;
	return string::from_utf16(tmem, buffer[:len]);
}

<*
 Find WebView2 (once per process).
 @return? egui_webview::UNSUPPORTED : "neither WebView2Loader.dll nor an installed WebView2 Runtime was found"
*>
fn void? load_webview2() @private
{
	if (!g_loader.tried)
	{
		g_loader.tried = true;
		@pool()
		{
			void* loader = load_library_w("WebView2Loader.dll".to_temp_wstring()!!);
			if (loader)
			{
				g_loader.create = (CreateEnvironmentFn)get_proc_address(loader, "CreateCoreWebView2EnvironmentWithOptions");
			}
			if (!g_loader.create)
			{
				if (try dll = runtime_client_dll(tmem))
				{
					void* client = load_library_w(dll.to_temp_wstring()!!);
					if (client) g_loader.create_internal = (CreateEnvironmentInternalFn)get_proc_address(client, "CreateWebViewEnvironmentWithOptionsInternal");
				}
			}
		};
	}
	if (!g_loader.create && !g_loader.create_internal) return egui_webview::UNSUPPORTED~;
}

<* Is WebView2 available on this machine (WebView2Loader.dll or the installed runtime)? *>
fn bool is_available() => @ok(load_webview2());

<* The profile folder: `%LOCALAPPDATA%\egui_webview\<exe name>.WebView2`, in `tmem`. *>
fn String user_data_folder() @private
{
	Char16[260] path;
	uint len = get_module_file_name_w(null, &path, path.len);
	String exe = string::from_utf16(tmem, path[:len]) ?? "app.exe";
	if (try slash = exe.rindex_of_char('\\')) exe = exe[slash + 1..];
	if (try dot = exe.rindex_of_char('.')) exe = exe[:dot];
	String base = env::get_var(tmem, "LOCALAPPDATA") ?? ".";
	return string::tformat("%s\\egui_webview\\%s.WebView2", base, exe);
}

// ---------------------------------------------------------------------------
// COM callbacks

<* What a callback object is for. *>
enum HandlerKind : char
{
	ENVIRONMENT_CREATED,
	CONTROLLER_CREATED,
	SCRIPT_ADDED,
	SCRIPT_EXECUTED,
	NAVIGATION_STARTING,
	NAVIGATION_COMPLETED,
	PROCESS_FAILED,
	NEW_WINDOW_REQUESTED,
	WEB_MESSAGE_RECEIVED,
	GOT_FOCUS,
	LOST_FOCUS,
	MOVE_FOCUS_REQUESTED,
}

alias CompletedInvokeFn = fn Hresult(void* self, Hresult error, void* result);
alias EventInvokeFn = fn Hresult(void* self, void* sender, void* args);

<* The vtable of a completion handler (`Invoke(HRESULT, result)`). *>
struct CompletedVtbl
{
	ComQueryInterface query_interface;
	ComRelease add_ref;
	ComRelease release;
	CompletedInvokeFn invoke;
}

<* The vtable of an event handler (`Invoke(sender, args)`). *>
struct EventVtbl
{
	ComQueryInterface query_interface;
	ComRelease add_ref;
	ComRelease release;
	EventInvokeFn invoke;
}

<* A COM callback object: the vtable pointer first, as COM requires. `owner` is null once the page is gone. *>
struct Handler
{
	void* vtbl;
	uint refs;
	HandlerKind kind;
	WebView2Backend* owner;
}

CompletedVtbl g_completed_vtbl @local = { &handler_query_interface, &handler_add_ref, &handler_release, &handler_completed };
EventVtbl g_event_vtbl @local = { &handler_query_interface, &handler_add_ref, &handler_release, &handler_event };

<* A new callback object of `kind` for `owner` (reference count 1, held by the owner). *>
fn Handler* new_handler(WebView2Backend* owner, HandlerKind kind) @private
{
	bool completion = kind == ENVIRONMENT_CREATED || kind == CONTROLLER_CREATED || kind == SCRIPT_ADDED || kind == SCRIPT_EXECUTED;
	// COM decides when the last reference goes (WebView2 may release a handler after the page is closed), so the
	// handlers come from the C heap, outside any allocator of the app.
	Handler* h = (Handler*)libc::calloc(1, Handler::size);
	*h = { .vtbl = completion ? (void*)&g_completed_vtbl : (void*)&g_event_vtbl, .refs = 1, .kind = kind, .owner = owner };
	return h;
}

fn Hresult handler_query_interface(void* self, Guid* iid, void** out) @private
{
	// The handler interfaces are the only ones WebView2 asks a callback for; refuse the marshaling ones.
	if (iid.eq(&IID_IMARSHAL) || iid.eq(&IID_IAGILE_OBJECT))
	{
		*out = null;
		return E_NOINTERFACE;
	}
	*out = self;
	handler_add_ref(self);
	return S_OK;
}

fn uint handler_add_ref(void* self) @private
{
	Handler* h = self;
	return ++h.refs;
}

fn uint handler_release(void* self) @private
{
	Handler* h = self;
	uint refs = --h.refs;
	if (!refs) libc::free(h);
	return refs;
}

fn Hresult handler_completed(void* self, Hresult error, void* result) @private
{
	Handler* h = self;
	WebView2Backend* b = h.owner;
	if (!b) return S_OK;
	switch (h.kind)
	{
		case ENVIRONMENT_CREATED: b.on_environment_created(error, result);
		case CONTROLLER_CREATED: b.on_controller_created(error, result);
		case SCRIPT_ADDED:
			if (error == S_OK && result) b.on_script_added((Char16*)result);
		default: break;
	}
	return S_OK;
}

fn Hresult handler_event(void* self, void* sender, void* args) @private
{
	Handler* h = self;
	WebView2Backend* b = h.owner;
	if (!b) return S_OK;
	@pool()
	{
		b.on_event(h.kind, args);
	};
	return S_OK;
}

<* A string WebView2 allocated, as UTF-8 in `allocator`; frees the WebView2 string. *>
fn String take_wstring(Allocator allocator, Char16* w) @private
{
	if (!w) return "".copy(allocator);
	usz len = 0;
	while (w[len]) len++;
	String s = string::from_utf16(allocator, w[:len]) ?? "".copy(allocator);
	co_task_mem_free(w);
	return s;
}

// ---------------------------------------------------------------------------
// The backend

<* Something asked of the page before WebView2 was ready. *>
enum PendingType : char
{
	LOAD,
	SCRIPT,
	RELOAD,
	BACK,
	FORWARD,
	FOCUS,
}

struct Pending
{
	PendingType type;
	String text; // heap
	FocusDirection direction;
}

<*
 A WebView2 page (Rust: `win32::WryBackend`). Made by `create_platform_backend`; owned by its `WebViewInstance`.
*>
struct WebView2Backend (Backend)
{
	Context* ctx;
	Hwnd parent;
	Hwnd host;
	void* environment;  // ICoreWebView2Environment*
	void* controller;   // ICoreWebView2Controller*
	void* webview;      // ICoreWebView2*
	Handler*[HandlerKind::len] handlers;
	<* The creation failed (the page stays empty and reports `COMMAND_FAILED` for what it is asked). *>
	bool failed;
	List{Pending} pending;
	List{WebViewEvent} events; // heap
	EmbeddedWidget widget_;
	// placement
	bool shown;
	bool host_visible;
	WinRect bounds;
	bool has_bounds;
	List{WinRect} region;
	WinRect parent_rect;
	double zoom;
	// theme and style
	bool has_theme;
	Theme theme;
	String start_script;    // heap, the page style's document-start script
	String start_script_id; // heap, its id in WebView2
	<* The URL of the latest navigation (heap). *>
	String navigation_uri;
	// focus
	bool focused;
	bool has_focus_left;
	FocusDirection focus_left;
	bool pending_focus;
	FocusDirection pending_focus_direction;
}

<* Is the controller there? *>
fn bool WebView2Backend.is_ready(&self) => self.webview != null;
<* Did creating the WebView2 environment or controller fail? *>
fn bool WebView2Backend.has_failed(&self) => self.failed;

fn void WebView2Backend.push_event(&self, WebViewEvent event) @private
{
	self.events.push(event.copy(mem));
	self.ctx.request_repaint();
}

fn void WebView2Backend.fail_command(&self, CommandKind kind, String message) @private
{
	self.push_event(web_view_event::command_failed(kind, egui_webview::BACKEND, message));
}

fn void WebView2Backend.on_environment_created(&self, Hresult error, void* environment) @private
{
	if (error != S_OK || !environment)
	{
		self.failed = true;
		self.fail_command(INTERNAL, string::tformat("creating the WebView2 environment failed (HRESULT 0x%08x)", (uint)error));
		return;
	}
	((ComRelease)@vtable(environment, 1))(environment); // AddRef: keep it
	self.environment = environment;
	Handler* h = self.handlers[HandlerKind.CONTROLLER_CREATED.ordinal];
	Hresult hr = ((ComCreateController)@vtable(environment, VT_ENV_CREATE_CONTROLLER))(environment, self.host, h);
	if (hr != S_OK)
	{
		self.failed = true;
		self.fail_command(INTERNAL, string::tformat("creating the WebView2 controller failed (HRESULT 0x%08x)", (uint)hr));
	}
}

fn void WebView2Backend.add_event_handler(&self, void* obj, int slot, HandlerKind kind) @private
{
	EventToken token;
	((ComAddHandler)@vtable(obj, slot))(obj, self.handlers[kind.ordinal], &token);
}

fn void WebView2Backend.on_controller_created(&self, Hresult error, void* controller) @private
{
	if (error != S_OK || !controller)
	{
		self.failed = true;
		self.fail_command(INTERNAL, string::tformat("creating the WebView2 controller failed (HRESULT 0x%08x)", (uint)error));
		return;
	}
	((ComRelease)@vtable(controller, 1))(controller); // AddRef: keep it
	self.controller = controller;
	void* webview;
	if (((ComGetPtr)@vtable(controller, VT_CTRL_GET_CORE_WEBVIEW2))(controller, &webview) != S_OK || !webview)
	{
		self.failed = true;
		self.fail_command(INTERNAL, "the WebView2 controller has no webview");
		return;
	}
	self.webview = webview;

	self.add_event_handler(webview, VT_WV_ADD_NAVIGATION_STARTING, NAVIGATION_STARTING);
	self.add_event_handler(webview, VT_WV_ADD_NAVIGATION_COMPLETED, NAVIGATION_COMPLETED);
	self.add_event_handler(webview, VT_WV_ADD_PROCESS_FAILED, PROCESS_FAILED);
	self.add_event_handler(webview, VT_WV_ADD_NEW_WINDOW_REQUESTED, NEW_WINDOW_REQUESTED);
	self.add_event_handler(webview, VT_WV_ADD_WEB_MESSAGE_RECEIVED, WEB_MESSAGE_RECEIVED);
	self.add_event_handler(controller, VT_CTRL_ADD_GOT_FOCUS, GOT_FOCUS);
	self.add_event_handler(controller, VT_CTRL_ADD_LOST_FOCUS, LOST_FOCUS);
	self.add_event_handler(controller, VT_CTRL_ADD_MOVE_FOCUS_REQUESTED, MOVE_FOCUS_REQUESTED);

	@pool()
	{
		// `window.ipc.postMessage(text)`, as wry defines it, on WebView2's own channel.
		String ipc = egui_webview::@ipc_script("window.chrome.webview.postMessage");
		((ComWstrHandler)@vtable(webview, VT_WV_ADD_SCRIPT_ON_DOCUMENT_CREATED))(webview, ipc.to_temp_wstring()!!, null);
	};
	if (self.start_script.len) self.add_start_script();
	if (self.has_theme) self.apply_theme();
	if (self.has_bounds) self.apply_bounds();
	if (self.zoom > 0) ((ComPutDouble)@vtable(controller, VT_CTRL_PUT_ZOOM_FACTOR))(controller, self.zoom);
	((ComPutInt)@vtable(controller, VT_CTRL_PUT_IS_VISIBLE))(controller, self.host_visible ? 1 : 0);

	foreach (&p : self.pending)
	{
		switch (p.type)
		{
			case LOAD: self.navigate(p.text);
			case SCRIPT: self.execute(p.text);
			case RELOAD: self.reload();
			case BACK: self.back();
			case FORWARD: self.forward();
			case FOCUS: self.focus(p.direction);
		}
		if (p.text.ptr) free(p.text.ptr);
	}
	self.pending.clear();
	self.ctx.request_repaint();
}

fn void WebView2Backend.on_script_added(&self, Char16* id) @private
{
	if (self.start_script_id.ptr) free(self.start_script_id.ptr);
	usz len = 0;
	while (id[len]) len++;
	self.start_script_id = string::from_utf16(mem, id[:len]) ?? (String){};
}

<* The page's current URL, in `tmem`. *>
fn Url? WebView2Backend.source_url(&self) @private
{
	Char16* w;
	if (((ComGetWstr)@vtable(self.webview, VT_WV_GET_SOURCE))(self.webview, &w) != S_OK) return NOT_FOUND~;
	String s = take_wstring(tmem, w);
	// WebView2 reports no source for some documents (such as data: URLs): use the URL the navigation started with.
	if (!s.len) s = self.navigation_uri;
	return url::parse(tmem, s);
}

fn void WebView2Backend.on_event(&self, HandlerKind kind, void* args) @private
{
	switch (kind)
	{
		case NAVIGATION_STARTING:
			Char16* w;
			if (((ComGetWstr)@vtable(args, VT_NAV_STARTING_GET_URI))(args, &w) != S_OK) return;
			String uri = take_wstring(tmem, w);
			if (self.navigation_uri.ptr) free(self.navigation_uri.ptr);
			self.navigation_uri = uri.copy(mem);
			if (try url = url::parse(tmem, uri)) self.push_event(web_view_event::loading(url));
		case NAVIGATION_COMPLETED:
			int success;
			int status;
			int http;
			((ComGetInt)@vtable(args, VT_NAV_COMPLETED_GET_IS_SUCCESS))(args, &success);
			((ComGetInt)@vtable(args, VT_NAV_COMPLETED_GET_WEB_ERROR_STATUS))(args, &status);
			void* args2 = com_query(args, &IID_NAVIGATION_COMPLETED_ARGS2);
			if (args2)
			{
				((ComGetInt)@vtable(args2, VT_NAV_COMPLETED2_GET_HTTP_STATUS_CODE))(args2, &http);
				com_release(args2);
			}
			Url? url = self.source_url();
			if (catch url) return;
			if (try event = egui_webview::webview2_load_end_event(tmem, url, success != 0, status, http)) self.push_event(event);
		case PROCESS_FAILED:
			int failed_kind;
			((ComGetInt)@vtable(args, VT_PROCESS_FAILED_GET_KIND))(args, &failed_kind);
			int reason;
			int exit_code;
			void* args2 = com_query(args, &IID_PROCESS_FAILED_ARGS2);
			if (args2)
			{
				((ComGetInt)@vtable(args2, VT_PROCESS_FAILED2_GET_REASON))(args2, &reason);
				((ComGetInt)@vtable(args2, VT_PROCESS_FAILED2_GET_EXIT_CODE))(args2, &exit_code);
				com_release(args2);
			}
			if (try event = egui_webview::webview2_crash_event(tmem, failed_kind, args2 != null, reason, exit_code)) self.push_event(event);
		case NEW_WINDOW_REQUESTED:
			// Open nothing: the app decides.
			((ComPutInt)@vtable(args, VT_NEW_WINDOW_PUT_HANDLED))(args, 1);
			int user;
			((ComGetInt)@vtable(args, VT_NEW_WINDOW_GET_IS_USER_INITIATED))(args, &user);
			Char16* w;
			if (((ComGetWstr)@vtable(args, VT_NEW_WINDOW_GET_URI))(args, &w) != S_OK) return;
			String text = take_wstring(tmem, w);
			if (!text.len) text = "about:blank";
			if (try url = url::parse(tmem, text)) self.push_event(web_view_event::new_window_requested(url, user != 0));
		case WEB_MESSAGE_RECEIVED:
			Char16* w;
			// Not a string (a JSON message from chrome.webview.postMessage(object)): ignored, as wry does.
			if (((ComGetWstr)@vtable(args, VT_MESSAGE_TRY_GET_STRING))(args, &w) != S_OK) return;
			self.push_event(web_view_event::message(take_wstring(tmem, w)));
		case GOT_FOCUS:
			self.focused = true;
			self.ctx.request_repaint();
		case LOST_FOCUS:
			self.focused = false;
			self.ctx.request_repaint();
		case MOVE_FOCUS_REQUESTED:
			int reason;
			((ComGetInt)@vtable(args, VT_MOVE_FOCUS_GET_REASON))(args, &reason);
			((ComPutInt)@vtable(args, VT_MOVE_FOCUS_PUT_HANDLED))(args, 1);
			if (reason == MOVE_FOCUS_NEXT || reason == MOVE_FOCUS_PREVIOUS)
			{
				self.has_focus_left = true;
				self.focus_left = reason == MOVE_FOCUS_NEXT ? NEXT : PREVIOUS;
				self.ctx.request_repaint();
			}
		default:
			break;
	}
}

fn void WebView2Backend.queue(&self, PendingType type, String text = "", FocusDirection direction = NONE) @private
{
	self.pending.push({ type, text.len ? text.copy(mem) : (String){}, direction });
}

fn void WebView2Backend.navigate(&self, String url) @private
{
	@pool()
	{
		Hresult hr = ((ComWstr)@vtable(self.webview, VT_WV_NAVIGATE))(self.webview, url.to_temp_wstring()!!);
		if (hr != S_OK) self.fail_command(LOAD, string::tformat("WebView2 could not navigate (HRESULT 0x%08x)", (uint)hr));
	};
}

fn void WebView2Backend.execute(&self, String script) @private
{
	@pool()
	{
		Hresult hr = ((ComWstrHandler)@vtable(self.webview, VT_WV_EXECUTE_SCRIPT))(self.webview, script.to_temp_wstring()!!, self.handlers[HandlerKind.SCRIPT_EXECUTED.ordinal]);
		if (hr != S_OK) self.fail_command(EVALUATE_SCRIPT, string::tformat("WebView2 could not run the script (HRESULT 0x%08x)", (uint)hr));
	};
}

fn void WebView2Backend.add_start_script(&self) @private
{
	@pool()
	{
		// Only in the top frame (Rust wraps the script the same way).
		String script = string::tformat("if (window === window.top) {\n%s\n}", self.start_script);
		((ComWstrHandler)@vtable(self.webview, VT_WV_ADD_SCRIPT_ON_DOCUMENT_CREATED))(self.webview, script.to_temp_wstring()!!, self.handlers[HandlerKind.SCRIPT_ADDED.ordinal]);
	};
}

fn void WebView2Backend.remove_start_script(&self) @private
{
	if (!self.start_script_id.len) return;
	if (self.webview)
	{
		@pool()
		{
			((ComWstr)@vtable(self.webview, VT_WV_REMOVE_SCRIPT_ON_DOCUMENT_CREATED))(self.webview, self.start_script_id.to_temp_wstring()!!);
		};
	}
	free(self.start_script_id.ptr);
	self.start_script_id = {};
}

<* Make the page see the theme as its `prefers-color-scheme` (ICoreWebView2_13 → ICoreWebView2Profile). *>
fn void WebView2Backend.apply_theme(&self) @private
{
	void* wv13 = com_query(self.webview, &IID_ICOREWEBVIEW2_13);
	if (!wv13) return;
	defer com_release(wv13);
	void* profile;
	if (((ComGetPtr)@vtable(wv13, VT_WV13_GET_PROFILE))(wv13, &profile) != S_OK || !profile) return;
	defer com_release(profile);
	// COREWEBVIEW2_PREFERRED_COLOR_SCHEME: AUTO 0, LIGHT 1, DARK 2
	((ComPutInt)@vtable(profile, VT_PROFILE_PUT_PREFERRED_COLOR_SCHEME))(profile, self.theme == DARK ? 2 : 1);
}

fn void WebView2Backend.apply_bounds(&self) @private
{
	WinRect r = { 0, 0, self.bounds.right - self.bounds.left, self.bounds.bottom - self.bounds.top };
	((ComPutRect)@vtable(self.controller, VT_CTRL_PUT_BOUNDS))(self.controller, r);
}

// ---- Backend

fn String WebView2Backend.name(&self) @dynamic => "WebView2";

fn void WebView2Backend.load(&self, WebViewSource* source) @dynamic
{
	@pool()
	{
		String url = source.kind == HTML ? egui_webview::html_data_url(tmem, source.html_) : source.url_.as_str();
		if (self.failed)
		{
			self.fail_command(LOAD, "the WebView2 page could not be created");
			return;
		}
		if (!self.is_ready())
		{
			self.queue(LOAD, url);
			return;
		}
		self.navigate(url);
	};
}

fn void WebView2Backend.evaluate_script(&self, JavaScript script) @dynamic
{
	if (self.failed)
	{
		self.fail_command(EVALUATE_SCRIPT, "the WebView2 page could not be created");
		return;
	}
	if (!self.is_ready())
	{
		self.queue(SCRIPT, script);
		return;
	}
	self.execute(script);
}

fn void WebView2Backend.reload(&self) @dynamic
{
	if (!self.is_ready())
	{
		if (self.failed)
		{
			self.fail_command(RELOAD, "the WebView2 page could not be created");
		}
		else
		{
			self.queue(RELOAD);
		}
		return;
	}
	Hresult hr = ((ComFn0)@vtable(self.webview, VT_WV_RELOAD))(self.webview);
	if (hr != S_OK) self.fail_command(RELOAD, string::tformat("WebView2 could not reload (HRESULT 0x%08x)", (uint)hr));
}

fn void WebView2Backend.back(&self) @dynamic
{
	if (!self.is_ready())
	{
		if (self.failed)
		{
			self.fail_command(BACK, "the WebView2 page could not be created");
		}
		else
		{
			self.queue(BACK);
		}
		return;
	}
	if (!self.can_go_back())
	{
		self.fail_command(BACK, "there is no page to go back to");
		return;
	}
	((ComFn0)@vtable(self.webview, VT_WV_GO_BACK))(self.webview);
}

fn void WebView2Backend.forward(&self) @dynamic
{
	if (!self.is_ready())
	{
		if (self.failed)
		{
			self.fail_command(FORWARD, "the WebView2 page could not be created");
		}
		else
		{
			self.queue(FORWARD);
		}
		return;
	}
	if (!self.can_go_forward())
	{
		self.fail_command(FORWARD, "there is no page to go forward to");
		return;
	}
	((ComFn0)@vtable(self.webview, VT_WV_GO_FORWARD))(self.webview);
}

fn bool WebView2Backend.can_go_back(&self) @dynamic
{
	if (!self.is_ready()) return false;
	int can;
	if (((ComGetInt)@vtable(self.webview, VT_WV_GET_CAN_GO_BACK))(self.webview, &can) != S_OK) return true;
	return can != 0;
}

fn bool WebView2Backend.can_go_forward(&self) @dynamic
{
	if (!self.is_ready()) return false;
	int can;
	if (((ComGetInt)@vtable(self.webview, VT_WV_GET_CAN_GO_FORWARD))(self.webview, &can) != S_OK) return true;
	return can != 0;
}

fn PageWidget WebView2Backend.widget(&self) @dynamic => &self.widget_;

<* The pixel rect of `r` (points) in the parent's client area. *>
fn WinRect to_pixels(Rect r, float pixels_per_point) @private
{
	Vec2 min = r.min * pixels_per_point;
	Vec2 max = r.max * pixels_per_point;
	return { (int)math::round(min.x), (int)math::round(min.y), (int)math::round(max.x), (int)math::round(max.y) };
}

fn void WebView2Backend.hide(&self) @private
{
	if (!self.host_visible) return;
	if (self.focused) self.blur();
	self.host_visible = false;
	show_window(self.host, SW_HIDE);
	if (self.controller) ((ComPutInt)@vtable(self.controller, VT_CTRL_PUT_IS_VISIBLE))(self.controller, 0);
}

fn void WebView2Backend.place(&self, Context* ctx, EmbeddedViewOutput* output) @dynamic
{
	double zoom = ctx.zoom_factor();
	if (zoom != self.zoom)
	{
		self.zoom = zoom;
		if (self.controller) ((ComPutDouble)@vtable(self.controller, VT_CTRL_PUT_ZOOM_FACTOR))(self.controller, zoom);
	}
	if (!output)
	{
		self.hide();
		return;
	}
	float ppp = ctx.pixels_per_point();
	@pool()
	{
		// The page goes where egui doesn't paint (it may be above egui's surface; see the module docs).
		Rect[] areas = output.view_paint_areas(tmem);
		if (!areas.len)
		{
			self.hide();
			return;
		}
		WinRect bounds = to_pixels(output.rect, ppp);
		if (!self.has_bounds || !rect_eq(bounds, self.bounds))
		{
			self.bounds = bounds;
			self.has_bounds = true;
			set_window_pos(self.host, null, bounds.left, bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top, SWP_NOZORDER | SWP_NOACTIVATE);
			if (self.controller) self.apply_bounds();
		}
		// The window region, relative to the host window.
		bool same = areas.len == self.region.len();
		List{WinRect} region;
		region.init(tmem);
		foreach (i, a : areas)
		{
			WinRect p = to_pixels(a, ppp);
			p = { p.left - bounds.left, p.top - bounds.top, p.right - bounds.left, p.bottom - bounds.top };
			region.push(p);
			if (same && !rect_eq(self.region[i], p)) same = false;
		}
		if (!same)
		{
			self.region.clear();
			void* rgn = create_rect_rgn(0, 0, 0, 0);
			foreach (r : region)
			{
				self.region.push(r);
				void* part = create_rect_rgn(r.left, r.top, r.right, r.bottom);
				combine_rgn(rgn, rgn, part, RGN_OR);
				delete_object(part);
			}
			// On success the window owns the region.
			if (!set_window_rgn(self.host, rgn, 1)) delete_object(rgn);
		}
	};
	if (!self.host_visible)
	{
		self.host_visible = true;
		show_window(self.host, SW_SHOWNA);
		if (self.controller) ((ComPutInt)@vtable(self.controller, VT_CTRL_PUT_IS_VISIBLE))(self.controller, 1);
		if (self.pending_focus)
		{
			self.pending_focus = false;
			self.focus(self.pending_focus_direction);
		}
	}
	// Popups such as `<select>` open where the window is now.
	WinRect parent_rect;
	get_window_rect(self.parent, &parent_rect);
	if (!rect_eq(parent_rect, self.parent_rect))
	{
		self.parent_rect = parent_rect;
		if (self.controller) ((ComFn0)@vtable(self.controller, VT_CTRL_NOTIFY_PARENT_WINDOW_POSITION_CHANGED))(self.controller);
	}
}

fn void WebView2Backend.set_theme(&self, Theme theme) @dynamic
{
	self.theme = theme;
	self.has_theme = true;
	if (self.is_ready()) self.apply_theme();
}

fn void WebView2Backend.set_document_start_script(&self, JavaScript* script) @dynamic
{
	self.remove_start_script();
	if (self.start_script.ptr) free(self.start_script.ptr);
	self.start_script = script && script.len ? ((String)*script).copy(mem) : (String){};
	if (self.start_script.len && self.is_ready()) self.add_start_script();
}

fn void WebView2Backend.apply_style(&self, JavaScript script) @dynamic
{
	if (!self.is_ready()) return; // the document-start script styles the first document
	@pool()
	{
		((ComWstrHandler)@vtable(self.webview, VT_WV_EXECUTE_SCRIPT))(self.webview, ((String)script).to_temp_wstring()!!, self.handlers[HandlerKind.SCRIPT_EXECUTED.ordinal]);
	};
}

<* Natively the engine keeps every page apart from the app regardless of trust (Rust: only the web backend uses it). *>
fn void WebView2Backend.set_trust(&self, PageTrust trust) @dynamic {}

fn void WebView2Backend.focus(&self, FocusDirection direction) @dynamic
{
	if (!self.is_ready() || !self.host_visible)
	{
		self.pending_focus = true;
		self.pending_focus_direction = direction;
		return;
	}
	int reason = direction == NEXT ? MOVE_FOCUS_NEXT : (direction == PREVIOUS ? MOVE_FOCUS_PREVIOUS : MOVE_FOCUS_PROGRAMMATIC);
	((ComPutInt)@vtable(self.controller, VT_CTRL_MOVE_FOCUS))(self.controller, reason);
}

fn void WebView2Backend.blur(&self) @dynamic
{
	self.pending_focus = false;
	if (!self.focused) return;
	// Give the keyboard back to egui's window; clear the flag before LostFocus arrives.
	set_focus(self.parent);
	self.focused = false;
}

fn bool WebView2Backend.has_focus(&self) @dynamic => self.focused;

fn FocusDirection? WebView2Backend.poll_focus_left(&self) @dynamic
{
	if (!self.has_focus_left) return NOT_FOUND~;
	self.has_focus_left = false;
	return self.focus_left;
}

fn WebViewEvent[] WebView2Backend.take_events(&self, Allocator allocator) @dynamic
{
	WebViewEvent[] out = alloc::new_array(allocator, WebViewEvent, self.events.len());
	foreach (i, &e : self.events)
	{
		out[i] = e.copy(allocator);
		e.free(mem);
	}
	self.events.clear();
	return out;
}

fn void WebView2Backend.destroy(&self) @dynamic
{
	// Blur first, so destroying the focused window doesn't leave no window focused.
	self.blur();
	foreach (h : self.handlers)
	{
		if (!h) continue;
		h.owner = null;
		handler_release(h);
	}
	if (self.controller) ((ComFn0)@vtable(self.controller, VT_CTRL_CLOSE))(self.controller);
	com_release(self.webview);
	com_release(self.controller);
	com_release(self.environment);
	if (self.host) destroy_window(self.host);
	foreach (&p : self.pending) if (p.text.ptr) free(p.text.ptr);
	self.pending.free();
	foreach (&e : self.events) e.free(mem);
	self.events.free();
	self.region.free();
	if (self.start_script.ptr) free(self.start_script.ptr);
	if (self.start_script_id.ptr) free(self.start_script_id.ptr);
	if (self.navigation_uri.ptr) free(self.navigation_uri.ptr);
	free(self);
}

<* Rust: `Debug`. *>
fn sz? WebView2Backend.to_format(&self, Formatter* f) @dynamic => f.printf("WebView2Backend { ready: %s, failed: %s }", self.is_ready(), self.failed);

const Char16[*] HOST_CLASS @private = { 'e', 'g', 'u', 'i', '_', 'w', 'e', 'b', 'v', 'i', 'e', 'w', 0 };
bool g_host_class @local;

<*
 A WebView2 page in `window`, loading `source` (Rust: `WryBackend::new`). The page appears once WebView2 has created
 it (on the window's message loop) and `place` gives it a rect.
 @return? egui_webview::UNSUPPORTED_WINDOW : "not a Win32 window"
 @return? egui_webview::UNSUPPORTED : "WebView2 is not installed"
 @return? egui_webview::BACKEND : "WebView2 refused to start"
*>
fn WebView2Backend*? new(Context* ctx, WebViewSource* source, NativeWindowHandle window)
{
	if (window.kind != WIN32 || !window.window) return egui_webview::UNSUPPORTED_WINDOW~;
	load_webview2()!;
	// WebView2 needs a single-threaded apartment; egui_win32's OleInitialize already made one.
	Hresult co = co_initialize_ex(null, COINIT_APARTMENTTHREADED);
	if (co < 0 && co != RPC_E_CHANGED_MODE) return egui_webview::BACKEND~;

	Hwnd parent = (Hwnd)(uptr)window.window;
	void* instance = get_module_handle_w(null);
	if (!g_host_class)
	{
		WndClassExW wc = { .cb_size = WndClassExW::size, .wnd_proc = &def_window_proc_w, .instance = instance, .class_name = &HOST_CLASS };
		register_class_ex_w(&wc);
		g_host_class = true;
	}
	// Child windows are drawn above a surface the window presents itself where the parent clips them out.
	iptr style = get_window_long_ptr_w(parent, GWL_STYLE);
	if (!(style & WS_CLIPCHILDREN)) set_window_long_ptr_w(parent, GWL_STYLE, style | WS_CLIPCHILDREN);
	Hwnd host = create_window_ex_w(0, &HOST_CLASS, null, WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN, 0, 0, 0, 0, parent, null, instance, null);
	if (!host) return egui_webview::BACKEND~;

	WebView2Backend* b = mem::new(WebView2Backend, { .ctx = ctx, .parent = parent, .host = host, .widget_ = embedded_widget::BELOW });
	b.pending.init(mem);
	b.events.init(mem);
	b.region.init(mem);
	foreach (HandlerKind kind : HandlerKind::values) b.handlers[kind.ordinal] = new_handler(b, kind);
	b.load(source);

	Hresult hr;
	@pool()
	{
		Char16* folder = user_data_folder().to_temp_wstring()!!;
		void* handler = b.handlers[HandlerKind.ENVIRONMENT_CREATED.ordinal];
		if (g_loader.create)
		{
			hr = g_loader.create(null, folder, null, handler);
		}
		else
		{
			// 0: the installed (Evergreen) runtime; retry as a fixed-version runtime.
			hr = g_loader.create_internal(true, 0, folder, null, handler);
			if (hr < 0) hr = g_loader.create_internal(true, 1, folder, null, handler);
		}
	};
	if (hr < 0)
	{
		b.destroy();
		return egui_webview::BACKEND~;
	}
	return b;
}

module egui_webview @feat(WIN32);
import egui, raw_window_handle, egui_webview::win32;

<*
 The platform backend for a page in `window` (crate-private in Rust): WebView2.
 @return? UNSUPPORTED_WINDOW, UNSUPPORTED, BACKEND
*>
fn Backend? create_platform_backend(Allocator allocator, Context* ctx, WebViewSource* source, NativeWindowHandle window)
	=> win32::new(ctx, source, window)!;

<*
 The widget of a page before it exists (crate-private in Rust: `win32::default_widget`): below egui's surface, which
 egui clears to transparent (Rust: `ABOVE` unless `apply_wgpu_configuration` was called; see the module docs).
*>
fn EmbeddedWidget platform_default_widget() => embedded_widget::BELOW;

module egui_webview::platform::win32 @feat(WIN32);
import egui_webview;

<*
 Rust: `platform::win32::apply_wgpu_configuration`, which makes wgpu present egui above child windows with
 DirectComposition and switches pages to `BELOW`. Pages here are always `BELOW` with a window region, which works
 whichever way egui's surface is composed (see the module docs), and egui_wgpu's `present_above_child_windows` can't
 present that way with the linked wgpu-native, so there is nothing to configure: this does nothing.
*>
macro void apply_wgpu_configuration(config) {}
