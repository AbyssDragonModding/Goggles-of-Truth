<*
 The CEF C API (`include/capi/*.h` and `include/internal/cef_types*.h` of CEF 158.0.7), written by hand for the CEF
 backend (Rust gets these from the `re_cef` / `re_cef_dll_sys` crates, `cef::sys`).

 The layouts are those of API version 15800 (`CEF_API_VERSION_LAST` of CEF 158), which `load_library` selects with
 `cef_api_hash(15800, 0)`. Function pointers that the backend never calls or implements are kept as `void*`, so the
 layout stays right without an alias for each of them. The sizes are checked at compile time against the C headers
 on Windows and Linux x64.

 The library is loaded at run time (`LoadLibraryExW` / `dlopen`), so building needs neither CEF nor its headers.

 Reference counting follows CEF's C API rules: a struct that CEF passes to a callback, or returns from a function,
 carries one reference that the receiver releases; a struct passed to CEF carries one reference that CEF releases.
*>
module egui_webview::cef_capi @feat(!WASM);
import std::os @norecurse, std::core::env, std::core::string, std::io, std::atomic;

// ---------------------------------------------------------------------------------------------------------------------
// Strings

alias CefStringDtor = fn void(Char16* str);

<* `cef_string_t` (`cef_string_utf16_t`): a UTF-16 string, owned by `dtor` if it has one. *>
struct CefString
{
	Char16* str;
	usz length;
	CefStringDtor dtor;
}

<* `cef_string_userfree_t`: a string that CEF allocated, freed with `cef_string_userfree_utf16_free`. *>
alias CefStringUserfree = CefString*;

<* `cef_string_t` that borrows `s` converted to UTF-16 in `allocator` (CEF copies what it keeps). *>
fn CefString str(String s, Allocator allocator = tmem)
{
	Char16[] utf16 = s.to_utf16(allocator) ?? {};
	return { .str = utf16.ptr, .length = utf16.len };
}

<* The UTF-8 text of `s` (null is ""), allocated with `allocator`. *>
fn String to_string(CefString* s, Allocator allocator = tmem)
{
	if (!s || !s.str || !s.length) return "".copy(allocator);
	return string::from_utf16(allocator, s.str[:s.length]) ?? "".copy(allocator);
}

<* The UTF-8 text of a string that CEF returned, which this frees (null is ""). *>
fn String take_userfree(CefStringUserfree s, Allocator allocator = tmem)
{
	String text = to_string(s, allocator);
	if (s && g_lib.loaded) g_lib.cef_string_userfree_utf16_free(s);
	return text;
}

// ---------------------------------------------------------------------------------------------------------------------
// Plain structs (cef_types*.h)

<* `cef_rect_t` *>
struct CefRect
{
	int x;
	int y;
	int width;
	int height;
}

<* `cef_point_t` *>
struct CefPoint
{
	int x;
	int y;
}

<* `cef_size_t` *>
struct CefSize
{
	int width;
	int height;
}

<* `cef_range_t` *>
struct CefRange
{
	uint from;
	uint to;
}

<* `cef_screen_info_t` *>
struct CefScreenInfo
{
	usz size;
	float device_scale_factor;
	int depth;
	int depth_per_component;
	int is_monochrome;
	CefRect rect;
	CefRect available_rect;
}

<* `cef_mouse_event_t` *>
struct CefMouseEvent
{
	int x;
	int y;
	uint modifiers;
}

<* `cef_key_event_t` *>
struct CefKeyEvent
{
	usz size;
	int type;
	uint modifiers;
	int windows_key_code;
	int native_key_code;
	int is_system_key;
	Char16 character;
	Char16 unmodified_character;
	int focus_on_editable_field;
}

<* `cef_cursor_info_t` *>
struct CefCursorInfo
{
	CefPoint hotspot;
	float image_scale_factor;
	void* buffer;
	CefSize size;
}

<* `cef_settings_t` (API 15800). *>
struct CefSettings
{
	usz size;
	int no_sandbox;
	CefString browser_subprocess_path;
	CefString framework_dir_path;
	CefString main_bundle_path;
	int multi_threaded_message_loop;
	int external_message_pump;
	int windowless_rendering_enabled;
	int command_line_args_disabled;
	CefString cache_path;
	CefString root_cache_path;
	int persist_session_cookies;
	CefString user_agent;
	CefString user_agent_product;
	CefString locale;
	CefString log_file;
	int log_severity;
	int log_items;
	CefString javascript_flags;
	CefString resources_dir_path;
	CefString locales_dir_path;
	int remote_debugging_port;
	int uncaught_exception_stack_size;
	uint background_color;
	CefString accept_language_list;
	CefString cookieable_schemes_list;
	int cookieable_schemes_exclude_defaults;
	CefString chrome_policy_id;
	int chrome_app_icon_id;
	int disable_signal_handlers;
	int use_views_default_popup;
	CefString keychain_service_name;
	CefString keychain_account_name;
}

<* `cef_browser_settings_t` (API 15800). The `int` fields after `default_encoding` are `cef_state_t`. *>
struct CefBrowserSettings
{
	usz size;
	int windowless_frame_rate;
	CefString standard_font_family;
	CefString fixed_font_family;
	CefString serif_font_family;
	CefString sans_serif_font_family;
	CefString cursive_font_family;
	CefString fantasy_font_family;
	int default_font_size;
	int default_fixed_font_size;
	int minimum_font_size;
	int minimum_logical_font_size;
	CefString default_encoding;
	int remote_fonts;
	int javascript;
	int javascript_close_windows;
	int javascript_access_clipboard;
	int javascript_dom_paste;
	int image_loading;
	int image_shrink_standalone_to_fit;
	int text_area_resize;
	int tab_to_links;
	int local_storage;
	int databases_deprecated;
	int webgl;
	uint background_color;
	int chrome_status_bubble;
	int chrome_zoom_bubble;
}

<* `cef_main_args_t` (Windows). *>
struct CefMainArgs @feat(WIN32)
{
	void* instance;
}

<* `cef_window_info_t` (Windows). *>
struct CefWindowInfo @feat(WIN32)
{
	usz size;
	uint ex_style;
	CefString window_name;
	uint style;
	CefRect bounds;
	void* parent_window;
	void* menu;
	int windowless_rendering_enabled;
	int shared_texture_enabled;
	int external_begin_frame_enabled;
	void* window;
	int runtime_style;
}

<* `cef_main_args_t` (Linux and macOS). *>
struct CefMainArgs @feat(!WIN32)
{
	int argc;
	ZString* argv;
}

<* `cef_window_info_t` (macOS). *>
struct CefWindowInfo @feat(MACOS)
{
	usz size;
	CefString window_name;
	CefRect bounds;
	int hidden;
	void* parent_view;
	int windowless_rendering_enabled;
	int shared_texture_enabled;
	int external_begin_frame_enabled;
	void* view;
	int runtime_style;
}

<* `cef_window_info_t` (Linux; `cef_window_handle_t` is an X11 `Window`). *>
struct CefWindowInfo @feat(!WIN32 & !MACOS)
{
	usz size;
	CefString window_name;
	CefRect bounds;
	ulong parent_window;
	int windowless_rendering_enabled;
	int shared_texture_enabled;
	int external_begin_frame_enabled;
	ulong window;
	int runtime_style;
}

// ---------------------------------------------------------------------------------------------------------------------
// Enum values (cef_types*.h). C enums are `int`.

const int LOGSEVERITY_VERBOSE = 1;
const int LOGSEVERITY_INFO = 2;
const int LOGSEVERITY_WARNING = 3;
const int LOGSEVERITY_ERROR = 4;
const int LOGSEVERITY_FATAL = 5;
const int LOGSEVERITY_DISABLE = 99;

const int PET_VIEW = 0;
const int PET_POPUP = 1;
const int TID_UI = 0;
const int PID_BROWSER = 0;
const int PID_RENDERER = 1;

const int V8_PROPERTY_ATTRIBUTE_READONLY = 1;
const int V8_PROPERTY_ATTRIBUTE_DONTDELETE = 4;

const int MENUITEMTYPE_NONE = 0;
const int MENUITEMTYPE_SEPARATOR = 4;
const int MENUITEMTYPE_SUBMENU = 5;
const int MENU_ID_PRINT = 131;
const int MENU_ID_VIEW_SOURCE = 132;

const uint EVENTFLAG_NONE = 0;
const uint EVENTFLAG_SHIFT_DOWN = 1 << 1;
const uint EVENTFLAG_CONTROL_DOWN = 1 << 2;
const uint EVENTFLAG_ALT_DOWN = 1 << 3;
const uint EVENTFLAG_LEFT_MOUSE_BUTTON = 1 << 4;
const uint EVENTFLAG_MIDDLE_MOUSE_BUTTON = 1 << 5;
const uint EVENTFLAG_RIGHT_MOUSE_BUTTON = 1 << 6;
const uint EVENTFLAG_COMMAND_DOWN = 1 << 7;
const uint EVENTFLAG_IS_REPEAT = 1 << 13;

const int KEYEVENT_RAWKEYDOWN = 0;
const int KEYEVENT_KEYDOWN = 1;
const int KEYEVENT_KEYUP = 2;
const int KEYEVENT_CHAR = 3;

const int MBT_LEFT = 0;
const int MBT_MIDDLE = 1;
const int MBT_RIGHT = 2;

const int TS_ABNORMAL_TERMINATION = 0;
const int TS_PROCESS_WAS_KILLED = 1;
const int TS_PROCESS_CRASHED = 2;
const int TS_PROCESS_OOM = 3;
const int TS_LAUNCH_FAILED = 4;
const int TS_INTEGRITY_FAILURE = 5;

const int CEF_TEXT_INPUT_MODE_NONE = 1;

const int ERR_ABORTED = -3;
const int ERR_TIMED_OUT = -7;
const int ERR_NAME_NOT_RESOLVED = -105;
const int ERR_INTERNET_DISCONNECTED = -106;
const int ERR_CONNECTION_TIMED_OUT = -118;
const int ERR_NAME_RESOLUTION_FAILED = -137;

<* `cef_cursor_type_t` *>
alias CursorType = int;
const CursorType CT_POINTER = 0;
const CursorType CT_CROSS = 1;
const CursorType CT_HAND = 2;
const CursorType CT_IBEAM = 3;
const CursorType CT_WAIT = 4;
const CursorType CT_HELP = 5;
const CursorType CT_EASTRESIZE = 6;
const CursorType CT_NORTHRESIZE = 7;
const CursorType CT_NORTHEASTRESIZE = 8;
const CursorType CT_NORTHWESTRESIZE = 9;
const CursorType CT_SOUTHRESIZE = 10;
const CursorType CT_SOUTHEASTRESIZE = 11;
const CursorType CT_SOUTHWESTRESIZE = 12;
const CursorType CT_WESTRESIZE = 13;
const CursorType CT_NORTHSOUTHRESIZE = 14;
const CursorType CT_EASTWESTRESIZE = 15;
const CursorType CT_NORTHEASTSOUTHWESTRESIZE = 16;
const CursorType CT_NORTHWESTSOUTHEASTRESIZE = 17;
const CursorType CT_COLUMNRESIZE = 18;
const CursorType CT_ROWRESIZE = 19;
const CursorType CT_MIDDLEPANNING = 20;
const CursorType CT_MOVE = 29;
const CursorType CT_VERTICALTEXT = 30;
const CursorType CT_CELL = 31;
const CursorType CT_CONTEXTMENU = 32;
const CursorType CT_ALIAS = 33;
const CursorType CT_PROGRESS = 34;
const CursorType CT_NODROP = 35;
const CursorType CT_COPY = 36;
const CursorType CT_NONE = 37;
const CursorType CT_NOTALLOWED = 38;
const CursorType CT_ZOOMIN = 39;
const CursorType CT_ZOOMOUT = 40;
const CursorType CT_GRAB = 41;
const CursorType CT_GRABBING = 42;
const CursorType CT_DND_NONE = 46;
const CursorType CT_DND_MOVE = 47;
const CursorType CT_DND_COPY = 48;
const CursorType CT_DND_LINK = 49;

// ---------------------------------------------------------------------------------------------------------------------
// Reference counting

alias BaseFn = fn void(CefBaseRefCounted* self);
alias BaseIntFn = fn int(CefBaseRefCounted* self);

<* `cef_base_ref_counted_t`: the first member of every reference-counted struct. *>
struct CefBaseRefCounted
{
	usz size;
	BaseFn add_ref;
	BaseIntFn release;
	BaseIntFn has_one_ref;
	BaseIntFn has_at_least_one_ref;
}

<* Add a reference to the CEF struct `obj` (any reference-counted struct; null is ignored). *>
macro void @add_ref(obj)
{
	if (obj) ((CefBaseRefCounted*)obj).add_ref((CefBaseRefCounted*)obj);
}

<* Release a reference to the CEF struct `obj` (null is ignored). *>
macro void @release(obj)
{
	if (obj) ((CefBaseRefCounted*)obj).release((CefBaseRefCounted*)obj);
}

<* Called when the last reference to an object of ours goes, with its `user` pointer. *>
alias ObjDestroyFn = fn void(void* user);

<*
 What precedes each reference-counted struct that the backend implements: its reference count, and what to do when
 the last reference goes. CEF may release objects on any of its threads, so the count is atomic.
*>
struct ObjHeader
{
	int refs;
	ObjDestroyFn destroy;
	void* user;
	Allocator allocator;
}

fn ObjHeader* header_of(CefBaseRefCounted* self) @inline => (ObjHeader*)((char*)self - ObjHeader::size);

fn void obj_add_ref(CefBaseRefCounted* self)
{
	atomic::fetch_add(&header_of(self).refs, 1);
}

fn int obj_release(CefBaseRefCounted* self)
{
	ObjHeader* h = header_of(self);
	if (atomic::fetch_sub(&h.refs, 1) != 1) return 0;
	if (h.destroy) h.destroy(h.user);
	alloc::free(h.allocator, h);
	return 1;
}

fn int obj_has_one_ref(CefBaseRefCounted* self) => atomic::fetch_add(&header_of(self).refs, 0) == 1 ? 1 : 0;
fn int obj_has_at_least_one_ref(CefBaseRefCounted* self) => atomic::fetch_add(&header_of(self).refs, 0) >= 1 ? 1 : 0;

<*
 A new zeroed CEF struct of `$Type` that the backend implements, holding one reference, allocated with `allocator`.
 `destroy(user)` runs when its last reference is released. Set its callbacks after this.
*>
macro @new_obj($Type, Allocator allocator, void* user = null, ObjDestroyFn destroy = null)
{
	ObjHeader* h = (ObjHeader*)alloc::calloc(allocator, ObjHeader::size + $Type::size);
	*h = { .refs = 1, .destroy = destroy, .user = user, .allocator = allocator };
	$Type* obj = ($Type*)((char*)h + ObjHeader::size);
	CefBaseRefCounted* base = (CefBaseRefCounted*)obj;
	base.size = $Type::size;
	base.add_ref = &obj_add_ref;
	base.release = &obj_release;
	base.has_one_ref = &obj_has_one_ref;
	base.has_at_least_one_ref = &obj_has_at_least_one_ref;
	return obj;
}

<* The `user` pointer of an object made with `@new_obj`. *>
macro void* @user_of(obj) => header_of((CefBaseRefCounted*)obj).user;

// ---------------------------------------------------------------------------------------------------------------------
// Structs that the backend implements

alias AppCommandLineFn = fn void(CefApp* self, CefString* process_type, CefCommandLine* command_line);
alias AppBrowserHandlerFn = fn CefBrowserProcessHandler*(CefApp* self);
alias AppRenderHandlerFn = fn CefRenderProcessHandler*(CefApp* self);

<* `cef_app_t` *>
struct CefApp
{
	CefBaseRefCounted base;
	AppCommandLineFn on_before_command_line_processing;
	void* on_register_custom_schemes;
	void* get_resource_bundle_handler;
	AppBrowserHandlerFn get_browser_process_handler;
	AppRenderHandlerFn get_render_process_handler;
}

alias SchedulePumpFn = fn void(CefBrowserProcessHandler* self, long delay_ms);

<* `cef_browser_process_handler_t` *>
struct CefBrowserProcessHandler
{
	CefBaseRefCounted base;
	void* on_register_custom_preferences;
	void* on_context_initialized;
	void* on_before_child_process_launch;
	void* on_already_running_app_relaunch;
	SchedulePumpFn on_schedule_message_pump_work;
	void* get_default_client;
	void* get_default_request_context_handler;
}

alias ContextCreatedFn = fn void(CefRenderProcessHandler* self, CefBrowser* browser, CefFrame* frame, CefV8Context* context);
alias FocusedNodeChangedFn = fn void(CefRenderProcessHandler* self, CefBrowser* browser, CefFrame* frame, CefDomNode* node);

<* `cef_render_process_handler_t` *>
struct CefRenderProcessHandler
{
	CefBaseRefCounted base;
	void* on_web_kit_initialized;
	void* on_browser_created;
	void* on_browser_destroyed;
	void* get_load_handler;
	ContextCreatedFn on_context_created;
	void* on_context_released;
	void* on_uncaught_exception;
	FocusedNodeChangedFn on_focused_node_changed;
	void* on_process_message_received;
}

alias V8ExecuteFn = fn int(CefV8Handler* self, CefString* name, CefV8Value* object, usz arguments_count, CefV8Value** arguments, CefV8Value** retval, CefString* exception);

<* `cef_v8_handler_t` *>
struct CefV8Handler
{
	CefBaseRefCounted base;
	V8ExecuteFn execute;
}

alias TaskExecuteFn = fn void(CefTask* self);

<* `cef_task_t` *>
struct CefTask
{
	CefBaseRefCounted base;
	TaskExecuteFn execute;
}

alias ClientGetFn = fn void*(CefClient* self);
alias ClientMessageFn = fn int(CefClient* self, CefBrowser* browser, CefFrame* frame, int source_process, CefProcessMessage* message);

<* `cef_client_t` (API 15800). *>
struct CefClient
{
	CefBaseRefCounted base;
	void* get_audio_handler;
	void* get_command_handler;
	ClientGetFn get_context_menu_handler;
	void* get_dialog_handler;
	ClientGetFn get_display_handler;
	void* get_download_handler;
	void* get_drag_handler;
	void* get_find_handler;
	ClientGetFn get_focus_handler;
	void* get_frame_handler;
	void* get_permission_handler;
	void* get_jsdialog_handler;
	void* get_keyboard_handler;
	ClientGetFn get_life_span_handler;
	ClientGetFn get_load_handler;
	void* get_print_handler;
	ClientGetFn get_render_handler;
	ClientGetFn get_request_handler;
	ClientMessageFn on_process_message_received;
	void* get_input_handler;
}

alias ViewRectFn = fn void(CefRenderHandler* self, CefBrowser* browser, CefRect* rect);
alias ScreenInfoFn = fn int(CefRenderHandler* self, CefBrowser* browser, CefScreenInfo* screen_info);
alias PopupShowFn = fn void(CefRenderHandler* self, CefBrowser* browser, int show);
alias PopupSizeFn = fn void(CefRenderHandler* self, CefBrowser* browser, CefRect* rect);
alias PaintFn = fn void(CefRenderHandler* self, CefBrowser* browser, int type, usz dirty_count, CefRect* dirty_rects, void* buffer, int width, int height);
alias ImeRangeFn = fn void(CefRenderHandler* self, CefBrowser* browser, CefRange* selected_range, usz bounds_count, CefRect* character_bounds);
alias VirtualKeyboardFn = fn void(CefRenderHandler* self, CefBrowser* browser, int input_mode);

<* `cef_render_handler_t` *>
struct CefRenderHandler
{
	CefBaseRefCounted base;
	void* get_accessibility_handler;
	void* get_root_screen_rect;
	ViewRectFn get_view_rect;
	void* get_screen_point;
	ScreenInfoFn get_screen_info;
	PopupShowFn on_popup_show;
	PopupSizeFn on_popup_size;
	PaintFn on_paint;
	void* on_accelerated_paint;
	void* get_touch_handle_size;
	void* on_touch_handle_state_changed;
	void* start_dragging;
	void* update_drag_cursor;
	void* on_scroll_offset_changed;
	ImeRangeFn on_ime_composition_range_changed;
	void* on_text_selection_changed;
	VirtualKeyboardFn on_virtual_keyboard_requested;
}

alias TooltipFn = fn int(CefDisplayHandler* self, CefBrowser* browser, CefString* text);
alias CursorChangeFn = fn int(CefDisplayHandler* self, CefBrowser* browser, void* cursor, CursorType type, CefCursorInfo* custom_cursor_info);

<* `cef_display_handler_t` (API 15800). *>
struct CefDisplayHandler
{
	CefBaseRefCounted base;
	void* on_address_change;
	void* on_title_change;
	void* on_favicon_urlchange;
	void* on_fullscreen_mode_change;
	TooltipFn on_tooltip;
	void* on_status_message;
	void* on_console_message;
	void* on_auto_resize;
	void* on_loading_progress_change;
	CursorChangeFn on_cursor_change;
	void* on_media_access_change;
	void* on_contents_bounds_change;
	void* get_root_window_screen_rect;
}

alias LoadingStateFn = fn void(CefLoadHandler* self, CefBrowser* browser, int is_loading, int can_go_back, int can_go_forward);
alias LoadStartFn = fn void(CefLoadHandler* self, CefBrowser* browser, CefFrame* frame, int transition_type);
alias LoadEndFn = fn void(CefLoadHandler* self, CefBrowser* browser, CefFrame* frame, int http_status_code);
alias LoadErrorFn = fn void(CefLoadHandler* self, CefBrowser* browser, CefFrame* frame, int error_code, CefString* error_text, CefString* failed_url);

<* `cef_load_handler_t` *>
struct CefLoadHandler
{
	CefBaseRefCounted base;
	LoadingStateFn on_loading_state_change;
	LoadStartFn on_load_start;
	LoadEndFn on_load_end;
	LoadErrorFn on_load_error;
}

alias BeforePopupFn = fn int(CefLifeSpanHandler* self, CefBrowser* browser, CefFrame* frame, int popup_id, CefString* target_url, CefString* target_frame_name, int target_disposition, int user_gesture, void* popup_features, CefWindowInfo* window_info, CefClient** client, CefBrowserSettings* settings, void** extra_info, int* no_javascript_access);
alias BrowserFn = fn void(CefLifeSpanHandler* self, CefBrowser* browser);

<* `cef_life_span_handler_t` *>
struct CefLifeSpanHandler
{
	CefBaseRefCounted base;
	BeforePopupFn on_before_popup;
	void* on_before_popup_aborted;
	void* on_before_dev_tools_popup;
	BrowserFn on_after_created;
	void* do_close;
	BrowserFn on_before_close;
}

alias BeforeContextMenuFn = fn void(CefContextMenuHandler* self, CefBrowser* browser, CefFrame* frame, CefContextMenuParams* params, CefMenuModel* model);
alias RunContextMenuFn = fn int(CefContextMenuHandler* self, CefBrowser* browser, CefFrame* frame, CefContextMenuParams* params, CefMenuModel* model, CefRunContextMenuCallback* callback);

<* `cef_context_menu_handler_t` *>
struct CefContextMenuHandler
{
	CefBaseRefCounted base;
	BeforeContextMenuFn on_before_context_menu;
	RunContextMenuFn run_context_menu;
	void* on_context_menu_command;
	void* on_context_menu_dismissed;
	void* run_quick_menu;
	void* on_quick_menu_command;
	void* on_quick_menu_dismissed;
}

alias TakeFocusFn = fn void(CefFocusHandler* self, CefBrowser* browser, int next);

<* `cef_focus_handler_t` *>
struct CefFocusHandler
{
	CefBaseRefCounted base;
	TakeFocusFn on_take_focus;
	void* on_set_focus;
	void* on_got_focus;
}

alias RenderProcessTerminatedFn = fn void(CefRequestHandler* self, CefBrowser* browser, int status, int error_code, CefString* error_string);

<* `cef_request_handler_t` *>
struct CefRequestHandler
{
	CefBaseRefCounted base;
	void* on_before_browse;
	void* on_open_urlfrom_tab;
	void* get_resource_request_handler;
	void* get_auth_credentials;
	void* on_certificate_error;
	void* on_select_client_certificate;
	void* on_render_view_ready;
	void* on_render_process_unresponsive;
	void* on_render_process_responsive;
	RenderProcessTerminatedFn on_render_process_terminated;
	void* on_document_available_in_main_frame;
}

// ---------------------------------------------------------------------------------------------------------------------
// Structs that CEF implements

alias BrowserIntFn = fn int(CefBrowser* self);
alias BrowserVoidFn = fn void(CefBrowser* self);
alias BrowserHostGetFn = fn CefBrowserHost*(CefBrowser* self);
alias BrowserFrameFn = fn CefFrame*(CefBrowser* self);

<* `cef_browser_t` *>
struct CefBrowser
{
	CefBaseRefCounted base;
	void* is_valid;
	BrowserHostGetFn get_host;
	BrowserIntFn can_go_back;
	BrowserVoidFn go_back;
	BrowserIntFn can_go_forward;
	BrowserVoidFn go_forward;
	void* is_loading;
	BrowserVoidFn reload;
	void* reload_ignore_cache;
	void* stop_load;
	BrowserIntFn get_identifier;
	void* is_same;
	void* is_popup;
	void* has_document;
	BrowserFrameFn get_main_frame;
	BrowserFrameFn get_focused_frame;
	void* get_frame_by_identifier;
	void* get_frame_by_name;
	void* get_frame_count;
	void* get_frame_identifiers;
	void* get_frame_names;
}

alias HostIntArgFn = fn void(CefBrowserHost* self, int value);
alias HostVoidFn = fn void(CefBrowserHost* self);
alias HostDevToolsFn = fn int(CefBrowserHost* self, void* message, usz message_size);
alias HostKeyFn = fn void(CefBrowserHost* self, CefKeyEvent* event);
alias HostMouseClickFn = fn void(CefBrowserHost* self, CefMouseEvent* event, int type, int mouse_up, int click_count);
alias HostMouseMoveFn = fn void(CefBrowserHost* self, CefMouseEvent* event, int mouse_leave);
alias HostMouseWheelFn = fn void(CefBrowserHost* self, CefMouseEvent* event, int delta_x, int delta_y);
alias HostImeSetFn = fn void(CefBrowserHost* self, CefString* text, usz underlines_count, void* underlines, CefRange* replacement_range, CefRange* selection_range);
alias HostImeCommitFn = fn void(CefBrowserHost* self, CefString* text, CefRange* replacement_range, int relative_cursor_pos);

<* `cef_browser_host_t` (API 15800). *>
struct CefBrowserHost
{
	CefBaseRefCounted base;
	void* get_browser;
	HostIntArgFn close_browser;
	void* try_close_browser;
	void* is_ready_to_be_closed;
	HostIntArgFn set_focus;
	void* get_window_handle;
	void* get_opener_window_handle;
	void* get_opener_identifier;
	void* has_view;
	void* get_client;
	void* get_request_context;
	void* can_zoom;
	void* zoom;
	void* get_default_zoom_level;
	void* get_zoom_level;
	void* set_zoom_level;
	void* run_file_dialog;
	void* start_download;
	void* download_image;
	void* print;
	void* print_to_pdf;
	void* find;
	void* stop_finding;
	void* show_dev_tools;
	void* close_dev_tools;
	void* has_dev_tools;
	HostDevToolsFn send_dev_tools_message;
	void* execute_dev_tools_method;
	void* add_dev_tools_message_observer;
	void* get_navigation_entries;
	void* replace_misspelling;
	void* add_word_to_dictionary;
	void* is_window_rendering_disabled;
	HostVoidFn was_resized;
	HostIntArgFn was_hidden;
	HostVoidFn notify_screen_info_changed;
	void* invalidate;
	void* send_external_begin_frame;
	HostKeyFn send_key_event;
	HostMouseClickFn send_mouse_click_event;
	HostMouseMoveFn send_mouse_move_event;
	HostMouseWheelFn send_mouse_wheel_event;
	void* send_touch_event;
	void* send_capture_lost_event;
	void* notify_move_or_resize_started;
	void* get_windowless_frame_rate;
	HostIntArgFn set_windowless_frame_rate;
	HostImeSetFn ime_set_composition;
	HostImeCommitFn ime_commit_text;
	void* ime_finish_composing_text;
	void* ime_cancel_composition;
	void* drag_target_drag_enter;
	void* drag_target_drag_over;
	void* drag_target_drag_leave;
	void* drag_target_drop;
	void* drag_source_ended_at;
	void* drag_source_system_drag_ended;
	void* get_visible_navigation_entry;
	void* set_accessibility_state;
	void* set_auto_resize_enabled;
	void* set_audio_muted;
	void* is_audio_muted;
	void* is_fullscreen;
	void* exit_fullscreen;
	void* can_execute_chrome_command;
	void* execute_chrome_command;
	void* is_render_process_unresponsive;
	void* get_runtime_style;
	void* send_keyboard_event;
	void* send_mouse_event;
	void* send_gesture_event;
	void* send_wheel_event;
}

alias FrameVoidFn = fn void(CefFrame* self);
alias FrameIntFn = fn int(CefFrame* self);
alias FrameLoadUrlFn = fn void(CefFrame* self, CefString* url);
alias FrameExecuteJsFn = fn void(CefFrame* self, CefString* code, CefString* script_url, int start_line);
alias FrameUrlFn = fn CefStringUserfree(CefFrame* self);
alias FrameSendMessageFn = fn void(CefFrame* self, int target_process, CefProcessMessage* message);

<* `cef_frame_t` *>
struct CefFrame
{
	CefBaseRefCounted base;
	void* is_valid;
	FrameVoidFn undo;
	FrameVoidFn redo;
	FrameVoidFn cut;
	FrameVoidFn copy;
	FrameVoidFn paste;
	void* paste_and_match_style;
	void* del;
	FrameVoidFn select_all;
	void* view_source;
	void* get_source;
	void* get_text;
	void* load_request;
	FrameLoadUrlFn load_url;
	FrameExecuteJsFn execute_java_script;
	FrameIntFn is_main;
	void* is_focused;
	void* get_name;
	void* get_identifier;
	void* get_parent;
	FrameUrlFn get_url;
	void* get_browser;
	void* get_v8_context;
	void* visit_dom;
	void* create_urlrequest;
	FrameSendMessageFn send_process_message;
}

alias CmdNameIntFn = fn int(CefCommandLine* self, CefString* name);
alias CmdNameStringFn = fn CefStringUserfree(CefCommandLine* self, CefString* name);
alias CmdNameFn = fn void(CefCommandLine* self, CefString* name);
alias CmdNameValueFn = fn void(CefCommandLine* self, CefString* name, CefString* value);

<* `cef_command_line_t` (API 15800). *>
struct CefCommandLine
{
	CefBaseRefCounted base;
	void* is_valid;
	void* is_read_only;
	void* copy;
	void* init_from_argv;
	void* init_from_string;
	void* reset;
	void* get_argv;
	void* get_command_line_string;
	void* get_program;
	void* set_program;
	void* has_switches;
	CmdNameIntFn has_switch;
	CmdNameStringFn get_switch_value;
	void* get_switches;
	CmdNameFn append_switch;
	CmdNameValueFn append_switch_with_value;
	void* has_arguments;
	void* get_arguments;
	void* append_argument;
	void* prepend_wrapper;
	void* remove_switch;
}

alias MessageNameFn = fn CefStringUserfree(CefProcessMessage* self);
alias MessageArgsFn = fn CefListValue*(CefProcessMessage* self);

<* `cef_process_message_t` *>
struct CefProcessMessage
{
	CefBaseRefCounted base;
	void* is_valid;
	void* is_read_only;
	void* copy;
	MessageNameFn get_name;
	MessageArgsFn get_argument_list;
	void* get_shared_memory_region;
}

alias ListGetBoolFn = fn int(CefListValue* self, usz index);
alias ListGetStringFn = fn CefStringUserfree(CefListValue* self, usz index);
alias ListSetBoolFn = fn int(CefListValue* self, usz index, int value);
alias ListSetStringFn = fn int(CefListValue* self, usz index, CefString* value);

<* `cef_list_value_t` *>
struct CefListValue
{
	CefBaseRefCounted base;
	void* is_valid;
	void* is_owned;
	void* is_read_only;
	void* is_same;
	void* is_equal;
	void* copy;
	void* set_size;
	void* get_size;
	void* clear;
	void* remove;
	void* get_type;
	void* get_value;
	ListGetBoolFn get_bool;
	void* get_int;
	void* get_double;
	ListGetStringFn get_string;
	void* get_binary;
	void* get_dictionary;
	void* get_list;
	void* set_value;
	void* set_null;
	ListSetBoolFn set_bool;
	void* set_int;
	void* set_double;
	ListSetStringFn set_string;
	void* set_binary;
	void* set_dictionary;
	void* set_list;
}

alias V8ContextValueFn = fn CefV8Value*(CefV8Context* self);
alias V8ContextFrameFn = fn CefFrame*(CefV8Context* self);

<* `cef_v8_context_t` *>
struct CefV8Context
{
	CefBaseRefCounted base;
	void* get_task_runner;
	void* is_valid;
	void* get_browser;
	V8ContextFrameFn get_frame;
	V8ContextValueFn get_global;
	void* enter;
	void* exit;
	void* is_same;
	void* eval;
}

alias V8IntFn = fn int(CefV8Value* self);
alias V8StringFn = fn CefStringUserfree(CefV8Value* self);
alias V8SetByKeyFn = fn int(CefV8Value* self, CefString* key, CefV8Value* value, int attribute);

<* `cef_v8_value_t` (up to `set_value_bykey`, the last member the backend uses; CEF implements it). *>
struct CefV8Value
{
	CefBaseRefCounted base;
	void* is_valid;
	void* is_undefined;
	void* is_null;
	void* is_bool;
	void* is_int;
	void* is_uint;
	void* is_double;
	void* is_date;
	V8IntFn is_string;
	void* is_object;
	void* is_array;
	void* is_array_buffer;
	void* is_function;
	void* is_promise;
	void* is_same;
	void* get_bool_value;
	void* get_int_value;
	void* get_uint_value;
	void* get_double_value;
	void* get_date_value;
	V8StringFn get_string_value;
	void* is_user_created;
	void* has_exception;
	void* get_exception;
	void* clear_exception;
	void* will_rethrow_exceptions;
	void* set_rethrow_exceptions;
	void* has_value_bykey;
	void* has_value_byindex;
	void* delete_value_bykey;
	void* delete_value_byindex;
	void* get_value_bykey;
	void* get_value_byindex;
	V8SetByKeyFn set_value_bykey;
}

alias DomIntFn = fn int(CefDomNode* self);

<* `cef_domnode_t` (up to `is_editable`, the last member the backend uses; CEF implements it). *>
struct CefDomNode
{
	CefBaseRefCounted base;
	void* get_type;
	void* is_text;
	void* is_element;
	DomIntFn is_editable;
}

alias MenuIntFn = fn int(CefMenuModel* self, int value);
alias MenuCountFn = fn usz(CefMenuModel* self);
alias MenuAtIntFn = fn int(CefMenuModel* self, usz index);
alias MenuAtStringFn = fn CefStringUserfree(CefMenuModel* self, usz index);

<* `cef_menu_model_t` (up to `is_checked_at`, the last member the backend uses; CEF implements it). *>
struct CefMenuModel
{
	CefBaseRefCounted base;
	void* is_sub_menu;
	void* clear;
	MenuCountFn get_count;
	void* add_separator;
	void* add_item;
	void* add_check_item;
	void* add_radio_item;
	void* add_sub_menu;
	void* insert_separator_at;
	void* insert_item_at;
	void* insert_check_item_at;
	void* insert_radio_item_at;
	void* insert_sub_menu_at;
	MenuIntFn remove;
	void* remove_at;
	void* get_index_of;
	MenuAtIntFn get_command_id_at;
	void* set_command_id_at;
	void* get_label;
	MenuAtStringFn get_label_at;
	void* set_label;
	void* set_label_at;
	void* get_type;
	MenuAtIntFn get_type_at;
	void* get_group_id;
	void* get_group_id_at;
	void* set_group_id;
	void* set_group_id_at;
	void* get_sub_menu;
	void* get_sub_menu_at;
	void* is_visible;
	void* is_visible_at;
	void* set_visible;
	void* set_visible_at;
	void* is_enabled;
	MenuAtIntFn is_enabled_at;
	void* set_enabled;
	void* set_enabled_at;
	void* is_checked;
	MenuAtIntFn is_checked_at;
}

alias ParamsIntFn = fn int(CefContextMenuParams* self);

<* `cef_context_menu_params_t` (up to `get_ycoord`; CEF implements it). *>
struct CefContextMenuParams
{
	CefBaseRefCounted base;
	ParamsIntFn get_xcoord;
	ParamsIntFn get_ycoord;
}

alias MenuContFn = fn void(CefRunContextMenuCallback* self, int command_id, uint event_flags);
alias MenuCancelFn = fn void(CefRunContextMenuCallback* self);

<* `cef_run_context_menu_callback_t` *>
struct CefRunContextMenuCallback
{
	CefBaseRefCounted base;
	MenuContFn cont;
	MenuCancelFn cancel;
}

// ---------------------------------------------------------------------------------------------------------------------
// Layout checks against the C headers (sizes from clang / gcc with CEF_API_VERSION=15800).

const bool CHECK_LAYOUT @private = env::ARCH_64_BIT && (env::WIN32 || env::LINUX);
$assert !CHECK_LAYOUT || CefSettings::size == 496;
$assert !CHECK_LAYOUT || CefBrowserSettings::size == 264;
$assert !CHECK_LAYOUT || CefKeyEvent::size == 40;
$assert !CHECK_LAYOUT || CefScreenInfo::size == 56;
$assert !CHECK_LAYOUT || CefApp::size == 80;
$assert !CHECK_LAYOUT || CefClient::size == 200;
$assert !CHECK_LAYOUT || CefRenderHandler::size == 176;
$assert !CHECK_LAYOUT || CefDisplayHandler::size == 144;
$assert !CHECK_LAYOUT || CefLoadHandler::size == 72;
$assert !CHECK_LAYOUT || CefLifeSpanHandler::size == 88;
$assert !CHECK_LAYOUT || CefContextMenuHandler::size == 96;
$assert !CHECK_LAYOUT || CefFocusHandler::size == 64;
$assert !CHECK_LAYOUT || CefRequestHandler::size == 128;
$assert !CHECK_LAYOUT || CefTask::size == 48;
$assert !CHECK_LAYOUT || CefBrowserProcessHandler::size == 96;
$assert !CHECK_LAYOUT || CefRenderProcessHandler::size == 112;
$assert !CHECK_LAYOUT || CefV8Handler::size == 48;
$assert !CHECK_LAYOUT || !env::WIN32 || CefWindowInfo::size == 112;
$assert !CHECK_LAYOUT || !env::LINUX || CefWindowInfo::size == 88;
$assert !CHECK_LAYOUT || !env::LINUX || CefMainArgs::size == 16;

// ---------------------------------------------------------------------------------------------------------------------
// The library

alias ApiHashFn = fn ZString(int version, int entry);
alias VersionInfoFn = fn int(int entry);
alias ExecuteProcessFn = fn int(CefMainArgs* args, CefApp* application, void* windows_sandbox_info);
alias InitializeFn = fn int(CefMainArgs* args, CefSettings* settings, CefApp* application, void* windows_sandbox_info);
alias VoidFn = fn void();
alias IntFn = fn int();
alias CreateBrowserSyncFn = fn CefBrowser*(CefWindowInfo* window_info, CefClient* client, CefString* url, CefBrowserSettings* settings, void* extra_info, void* request_context);
alias PostTaskFn = fn int(int thread_id, CefTask* task);
alias CurrentlyOnFn = fn int(int thread_id);
alias ProcessMessageCreateFn = fn CefProcessMessage*(CefString* name);
alias V8CreateFunctionFn = fn CefV8Value*(CefString* name, CefV8Handler* handler);
alias V8CreateObjectFn = fn CefV8Value*(void* accessor, void* interceptor);
alias V8CurrentContextFn = fn CefV8Context*();
alias StringSetFn = fn int(Char16* src, usz src_len, CefString* output, int copy);
alias StringClearFn = fn void(CefString* str);
alias StringUserfreeFreeFn = fn void(CefStringUserfree str);

<* The functions of libcef, loaded by `load` (Rust: `cef::sys`, linked at run time). *>
struct CefLib
{
	bool loaded;
	DylibHandle handle;
	ApiHashFn cef_api_hash;
	VersionInfoFn cef_version_info;
	ExecuteProcessFn cef_execute_process;
	InitializeFn cef_initialize;
	IntFn cef_get_exit_code;
	VoidFn cef_shutdown;
	VoidFn cef_do_message_loop_work;
	CreateBrowserSyncFn cef_browser_host_create_browser_sync;
	PostTaskFn cef_post_task;
	CurrentlyOnFn cef_currently_on;
	ProcessMessageCreateFn cef_process_message_create;
	V8CreateFunctionFn cef_v8_value_create_function;
	V8CreateObjectFn cef_v8_value_create_object;
	V8CurrentContextFn cef_v8_context_get_current_context;
	StringSetFn cef_string_utf16_set;
	StringClearFn cef_string_utf16_clear;
	StringUserfreeFreeFn cef_string_userfree_utf16_free;
}

<* The loaded library (one per process). *>
CefLib g_lib;

<* The CEF version these bindings are for (Rust: `cef::sys::CefVersion::EXPECTED.cef`). *>
const int[3] VERSION = { 158, 0, 7 };
<* The full name of that version, as in the archive name. *>
const String VERSION_FULL = "158.0.7+g8900448+chromium-158.0.8127.108";
<* `CEF_API_VERSION_LAST` of that version. *>
const int API_VERSION = 15800;

<* The path of the library in a CEF folder (Rust: `cef::sys::LIBRARY_PATH`). *>
const String LIBRARY_PATH = env::WIN32 ? "libcef.dll" : env::DARWIN ? "Chromium Embedded Framework.framework/Chromium Embedded Framework" : "libcef.so";

<* Why `load` failed (Rust: `cef::sys::LoadError`). *>
excuse LOAD_LIBRARY, LOAD_FUNCTION, LOAD_VERSION;

extern fn void* load_library_ex_w(Char16* name, void* file, uint flags) @cname("LoadLibraryExW") @feat(WIN32);
extern fn void* get_proc_address(void* library, ZString name) @cname("GetProcAddress") @feat(WIN32);
const uint LOAD_WITH_ALTERED_SEARCH_PATH = 0x8;

// The Win32 functions that the CEF backend needs besides libcef (kernel32, which every Windows program links).
extern fn uint get_module_file_name_w(void* hmodule, Char16* filename, uint size) @cname("GetModuleFileNameW") @feat(WIN32);
extern fn void* get_module_handle_w(Char16* name) @cname("GetModuleHandleW") @feat(WIN32);
extern fn Char16* get_command_line_w() @cname("GetCommandLineW") @feat(WIN32);
extern fn int move_file_w(Char16* from, Char16* to) @cname("MoveFileW") @feat(WIN32);
extern fn uint get_current_process_id() @cname("GetCurrentProcessId") @feat(WIN32);
extern fn void* open_process(uint access, int inherit, uint pid) @cname("OpenProcess") @feat(WIN32);
extern fn int get_exit_code_process(void* process, uint* code) @cname("GetExitCodeProcess") @feat(WIN32);
extern fn int close_handle(void* handle) @cname("CloseHandle") @feat(WIN32);

macro void @sym(#field, DylibHandle h, ZString name, bool* missing) @private
{
	$if env::WIN32:
		void* p = get_proc_address((void*)h, name);
	$else
		void* p = os::dlsym(h, name);
	$endif
	if (!p) *missing = true;
	#field = ($Typeof(#field))p;
}

<*
 Load the library at `path` (an absolute path), check that it is CEF 158.0.7, and select API version 15800. Done
 once per process; later calls return at once.
 @return? LOAD_LIBRARY, LOAD_FUNCTION, LOAD_VERSION
*>
fn void? load(String path)
{
	if (g_lib.loaded) return;
	DylibHandle h;
	@pool()
	{
		$if env::WIN32:
			// Altered search path: CEF's own DLLs (chrome_elf.dll) load from its folder.
			Char16[] w = path.to_utf16(tmem) ?? {};
			Char16* wz = alloc::new_array(tmem, Char16, w.len + 1).ptr;
			wz[:w.len] = w[..];
			wz[w.len] = 0;
			h = (DylibHandle)load_library_ex_w(wz, null, LOAD_WITH_ALTERED_SEARCH_PATH);
		$else
			h = os::dlopen(path.zstr_tcopy(), { .resolve_now = true });
		$endif
	};
	if (!h) return LOAD_LIBRARY~;
	CefLib lib = { .handle = h };
	bool missing;
	@sym(lib.cef_api_hash, h, "cef_api_hash", &missing);
	@sym(lib.cef_version_info, h, "cef_version_info", &missing);
	@sym(lib.cef_execute_process, h, "cef_execute_process", &missing);
	@sym(lib.cef_initialize, h, "cef_initialize", &missing);
	@sym(lib.cef_get_exit_code, h, "cef_get_exit_code", &missing);
	@sym(lib.cef_shutdown, h, "cef_shutdown", &missing);
	@sym(lib.cef_do_message_loop_work, h, "cef_do_message_loop_work", &missing);
	@sym(lib.cef_browser_host_create_browser_sync, h, "cef_browser_host_create_browser_sync", &missing);
	@sym(lib.cef_post_task, h, "cef_post_task", &missing);
	@sym(lib.cef_currently_on, h, "cef_currently_on", &missing);
	@sym(lib.cef_process_message_create, h, "cef_process_message_create", &missing);
	@sym(lib.cef_v8_value_create_function, h, "cef_v8_value_create_function", &missing);
	@sym(lib.cef_v8_value_create_object, h, "cef_v8_value_create_object", &missing);
	@sym(lib.cef_v8_context_get_current_context, h, "cef_v8_context_get_current_context", &missing);
	@sym(lib.cef_string_utf16_set, h, "cef_string_utf16_set", &missing);
	@sym(lib.cef_string_utf16_clear, h, "cef_string_utf16_clear", &missing);
	@sym(lib.cef_string_userfree_utf16_free, h, "cef_string_userfree_utf16_free", &missing);
	if (missing)
	{
		h.close();
		return LOAD_FUNCTION~;
	}
	if (lib.cef_version_info(0) != VERSION[0] || lib.cef_version_info(1) != VERSION[1] || lib.cef_version_info(2) != VERSION[2])
	{
		h.close();
		return LOAD_VERSION~;
	}
	// Select the API version of these bindings, before any other call into CEF.
	lib.cef_api_hash(API_VERSION, 0);
	lib.loaded = true;
	g_lib = lib;
}

<* Is the library loaded? *>
fn bool is_loaded() => g_lib.loaded;
