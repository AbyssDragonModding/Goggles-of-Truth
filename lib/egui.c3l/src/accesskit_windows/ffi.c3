<*
 accesskit_windows::ffi - the slice of COM, OLE Automation and UI Automation that the Windows adapter needs (Rust:
 the `windows` crate features Win32_System_Com, Win32_System_Variant, Win32_System_Ole and Win32_UI_Accessibility),
 declared with plain C3 types. Provider interfaces (what the adapter implements) are vtable structs whose functions
 take the interface pointer first; client interfaces (IUIAutomation & co., what the tests and assistive technologies
 call) only spell out the methods this port uses and pad the rest.

 Kept independent of egui_win32 (which imports this crate), so HWND & co. are plain `void*` here too.
*>
module accesskit_windows::ffi @feat(WIN32) @link("uiautomationcore", "oleaut32", "ole32", "user32", "kernel32");

<* Win32 handle types. *>
alias Hwnd = void*;
alias Handle = void*;
<* BSTR: a length-prefixed UTF-16 string from SysAllocString. *>
alias Bstr = Char16*;
<* An opaque SAFEARRAY. *>
alias SafeArray = void;

<* A COM interface id. *>
struct Guid
{
	uint data1;
	ushort data2;
	ushort data3;
	char[8] data4;
}

<* Same GUID? *>
fn bool Guid.eq(&self, Guid* other) => self.data1 == other.data1 && self.data2 == other.data2 && self.data3 == other.data3 && self.data4 == other.data4;

// ---- HRESULTs

const int S_OK = 0;
const int S_FALSE = 1;
const int E_NOTIMPL = (int)0x80004001;
const int E_NOINTERFACE = (int)0x80004002;
const int E_POINTER = (int)0x80004003;
const int E_FAIL = (int)0x80004005;
const int E_INVALIDARG = (int)0x80070057;
const int RPC_E_CHANGED_MODE = (int)0x80010106;
const int UIA_E_ELEMENTNOTENABLED = (int)0x80040200;
const int UIA_E_ELEMENTNOTAVAILABLE = (int)0x80040201;
const int UIA_E_NOTSUPPORTED = (int)0x80040204;
const int UIA_E_INVALIDOPERATION = (int)0x80131509;

const int TRUE = 1;
const int FALSE = 0;

// ---- Interface and class ids

<* {00000000-0000-0000-C000-000000000046} *>
const Guid IID_IUNKNOWN = { 0x00000000, 0x0000, 0x0000, { 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
<* {94ea2b94-e9cc-49e0-c0ff-ee64ca8f5b90}: the free-threaded marker interface (no methods). *>
const Guid IID_IAGILEOBJECT = { 0x94ea2b94, 0xe9cc, 0x49e0, { 0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90 } };
const Guid IID_IRAWELEMENTPROVIDERSIMPLE = { 0xd6dd68d1, 0x86fd, 0x4332, { 0x86, 0x66, 0x9a, 0xbe, 0xde, 0xa2, 0xd2, 0x4c } };
const Guid IID_IRAWELEMENTPROVIDERFRAGMENT = { 0xf7063da8, 0x8359, 0x439c, { 0x92, 0x97, 0xbb, 0xc5, 0x29, 0x9a, 0x7d, 0x87 } };
const Guid IID_IRAWELEMENTPROVIDERFRAGMENTROOT = { 0x620ce2a5, 0xab8f, 0x40a9, { 0x86, 0xcb, 0xde, 0x3c, 0x75, 0x59, 0x9b, 0x58 } };
const Guid IID_IINVOKEPROVIDER = { 0x54fcb24b, 0xe18e, 0x47a2, { 0xb4, 0xd3, 0xec, 0xcb, 0xe7, 0x75, 0x99, 0xa2 } };
const Guid IID_ITOGGLEPROVIDER = { 0x56d00bd0, 0xc4f4, 0x433c, { 0xa8, 0x36, 0x1a, 0x52, 0xa5, 0x7e, 0x08, 0x92 } };
const Guid IID_IVALUEPROVIDER = { 0xc7935180, 0x6fb3, 0x4201, { 0xb1, 0x74, 0x7d, 0xf7, 0x3a, 0xdb, 0xf6, 0x4a } };
const Guid IID_IRANGEVALUEPROVIDER = { 0x36dc7aef, 0x33e6, 0x4691, { 0xaf, 0xe1, 0x2b, 0xe7, 0x27, 0x4b, 0x3d, 0x33 } };
const Guid IID_ISCROLLITEMPROVIDER = { 0x2360c714, 0x4bf1, 0x4b26, { 0xba, 0x65, 0x9b, 0x21, 0x31, 0x61, 0x27, 0xeb } };
const Guid IID_ISELECTIONITEMPROVIDER = { 0x2acad808, 0xb2d4, 0x452d, { 0xa4, 0x07, 0x91, 0xff, 0x1a, 0xd1, 0x67, 0xb2 } };
const Guid IID_ISELECTIONPROVIDER = { 0xfb8b03af, 0x3bdf, 0x48d4, { 0xbd, 0x36, 0x1a, 0x65, 0x79, 0x3b, 0xe1, 0x68 } };
const Guid IID_IEXPANDCOLLAPSEPROVIDER = { 0xd847d3a5, 0xcab0, 0x4a98, { 0x8c, 0x32, 0xec, 0xb4, 0x5c, 0x59, 0xad, 0x24 } };
const Guid IID_IWINDOWPROVIDER = { 0x987df77b, 0xdb06, 0x4d77, { 0x8f, 0x8a, 0x86, 0xa9, 0xc3, 0xbb, 0x90, 0xb9 } };
const Guid IID_ITEXTPROVIDER = { 0x3589c92c, 0x63f3, 0x4367, { 0x99, 0xbb, 0xad, 0xa6, 0x53, 0xb7, 0x7c, 0xf2 } };
const Guid IID_ITEXTRANGEPROVIDER = { 0x5347ad7b, 0xc355, 0x46f8, { 0xaf, 0xf5, 0x90, 0x90, 0x33, 0x58, 0x2f, 0x63 } };
<* UIA client interfaces. *>
const Guid IID_IUIAUTOMATION = { 0x30cbe57d, 0xd9d0, 0x452a, { 0xab, 0x13, 0x7a, 0xc5, 0xac, 0x48, 0x25, 0xee } };
const Guid IID_IUIAUTOMATIONINVOKEPATTERN = { 0xfb377fbe, 0x8ea6, 0x46d5, { 0x9c, 0x73, 0x64, 0x99, 0x64, 0x2d, 0x30, 0x59 } };
const Guid IID_IUIAUTOMATIONTOGGLEPATTERN = { 0x94cf8058, 0x9b8d, 0x4ab9, { 0x8b, 0xfd, 0x4c, 0xd0, 0xa3, 0x3c, 0x8c, 0x70 } };
const Guid IID_IUIAUTOMATIONVALUEPATTERN = { 0xa94cd8b1, 0x0844, 0x4cd6, { 0x9d, 0x2d, 0x64, 0x05, 0x37, 0xab, 0x39, 0xe9 } };
const Guid IID_IUIAUTOMATIONRANGEVALUEPATTERN = { 0x59213f4f, 0x7346, 0x49e5, { 0xb1, 0x20, 0x80, 0x55, 0x59, 0x87, 0xa1, 0x48 } };
<* CLSID_CUIAutomation8 {e22ad333-b25f-460c-83d0-0581107395c9} *>
const Guid CLSID_CUIAUTOMATION8 = { 0xe22ad333, 0xb25f, 0x460c, { 0x83, 0xd0, 0x05, 0x81, 0x10, 0x73, 0x95, 0xc9 } };
<* ControlType_Property_GUID {ca774fea-28ac-4bc2-94ca-acec6d6c10a3}: used to force UIA to initialize (`init_uia`). *>
const Guid CONTROL_TYPE_PROPERTY_GUID = { 0xca774fea, 0x28ac, 0x4bc2, { 0x94, 0xca, 0xac, 0xec, 0x6d, 0x6c, 0x10, 0xa3 } };

// ---- VARIANT

<* VARENUM values. *>
const ushort VT_EMPTY = 0;
const ushort VT_I4 = 3;
const ushort VT_R8 = 5;
const ushort VT_BSTR = 8;
const ushort VT_BOOL = 11;
const ushort VT_UNKNOWN = 13;
const ushort VT_ARRAY = 0x2000;
const short VARIANT_TRUE = -1;
const short VARIANT_FALSE = 0;

<* VARIANT (24 bytes on 64-bit Windows). Owned values (BSTR, IUnknown, SAFEARRAY) are released by `VariantClear`. *>
struct Variant
{
	ushort vt;
	ushort reserved1;
	ushort reserved2;
	ushort reserved3;
	union
	{
		long ll_val;
		int l_val;
		short bool_val;
		double dbl_val;
		Bstr bstr_val;
		void* punk_val;
		SafeArray* parray;
		void*[2] record;
	}
}

// ---- UIA structs and enums

<* UiaRect: screen coordinates (physical pixels). *>
struct UiaRect
{
	double left;
	double top;
	double width;
	double height;
}

<* UiaPoint: screen coordinates (physical pixels). *>
struct UiaPoint
{
	double x;
	double y;
}

<* ProviderOptions *>
const int PROVIDER_OPTIONS_SERVER_SIDE_PROVIDER = 0x2;
<* NavigateDirection *>
const int NAVIGATE_DIRECTION_PARENT = 0;
const int NAVIGATE_DIRECTION_NEXT_SIBLING = 1;
const int NAVIGATE_DIRECTION_PREVIOUS_SIBLING = 2;
const int NAVIGATE_DIRECTION_FIRST_CHILD = 3;
const int NAVIGATE_DIRECTION_LAST_CHILD = 4;
<* OrientationType *>
const int ORIENTATION_TYPE_NONE = 0;
const int ORIENTATION_TYPE_HORIZONTAL = 1;
const int ORIENTATION_TYPE_VERTICAL = 2;
<* ExpandCollapseState *>
const int EXPAND_COLLAPSE_STATE_COLLAPSED = 0;
const int EXPAND_COLLAPSE_STATE_EXPANDED = 1;
const int EXPAND_COLLAPSE_STATE_PARTIALLY_EXPANDED = 2;
const int EXPAND_COLLAPSE_STATE_LEAF_NODE = 3;
<* ToggleState *>
const int TOGGLE_STATE_OFF = 0;
const int TOGGLE_STATE_ON = 1;
const int TOGGLE_STATE_INDETERMINATE = 2;
<* WindowInteractionState *>
const int WINDOW_INTERACTION_STATE_READY_FOR_USER_INTERACTION = 2;
<* SupportedTextSelection *>
const int SUPPORTED_TEXT_SELECTION_NONE = 0;
const int SUPPORTED_TEXT_SELECTION_SINGLE = 1;
<* LiveSetting *>
const int LIVE_SETTING_OFF = 0;
const int LIVE_SETTING_POLITE = 1;
const int LIVE_SETTING_ASSERTIVE = 2;
<* TextUnit *>
const int TEXT_UNIT_CHARACTER = 0;
const int TEXT_UNIT_FORMAT = 1;
const int TEXT_UNIT_WORD = 2;
const int TEXT_UNIT_LINE = 3;
const int TEXT_UNIT_PARAGRAPH = 4;
const int TEXT_UNIT_PAGE = 5;
const int TEXT_UNIT_DOCUMENT = 6;
<* TextPatternRangeEndpoint *>
const int TEXT_PATTERN_RANGE_ENDPOINT_START = 0;
const int TEXT_PATTERN_RANGE_ENDPOINT_END = 1;
<* CaretPosition *>
const int CARET_POSITION_UNKNOWN = 0;
const int CARET_POSITION_END_OF_LINE = 1;
const int CARET_POSITION_BEGINNING_OF_LINE = 2;
<* TextDecorationLineStyle *>
const int TEXT_DECORATION_LINE_STYLE_SINGLE = 1;
const int TEXT_DECORATION_LINE_STYLE_DOUBLE = 3;
const int TEXT_DECORATION_LINE_STYLE_DOT = 4;
const int TEXT_DECORATION_LINE_STYLE_DASH = 5;
const int TEXT_DECORATION_LINE_STYLE_WAVY = 8;
<* HorizontalTextAlignment *>
const int HORIZONTAL_TEXT_ALIGNMENT_LEFT = 0;
const int HORIZONTAL_TEXT_ALIGNMENT_CENTERED = 1;
const int HORIZONTAL_TEXT_ALIGNMENT_RIGHT = 2;
const int HORIZONTAL_TEXT_ALIGNMENT_JUSTIFIED = 3;
<* AutomationIdentifierType *>
const int AUTOMATION_IDENTIFIER_TYPE_PROPERTY = 0;
<* UiaAppendRuntimeId: the first element of a runtime id that UIA completes with the host window's. *>
const int UIA_APPEND_RUNTIME_ID = 3;
<* UiaRootObjectId: the object id of WM_GETOBJECT for UI Automation. *>
const int UIA_ROOT_OBJECT_ID = -25;
<* OBJID_CLIENT *>
const int OBJID_CLIENT = -4;

// ---- Provider vtables (what the adapter implements). Every function takes the interface pointer first.

alias ComQueryInterfaceFn = fn int(void* this, Guid* riid, void** object);
alias ComRefFn = fn uint(void* this);
alias ComCallFn = fn int(void* this);
alias ComGetIntFn = fn int(void* this, int* out);
alias ComGetPtrFn = fn int(void* this, void** out);
alias ComGetDoubleFn = fn int(void* this, double* out);
alias ComGetSafeArrayFn = fn int(void* this, SafeArray** out);
alias ComGetBstrFn = fn int(void* this, Bstr* out);
alias ComGetRectFn = fn int(void* this, UiaRect* out);
alias ComIntGetPtrFn = fn int(void* this, int id, void** out);
alias ComIntGetVariantFn = fn int(void* this, int id, Variant* out);
alias ComIntGetIntFn = fn int(void* this, int value, int* out);
alias ComSetIntFn = fn int(void* this, int value);
alias ComSetDoubleFn = fn int(void* this, double value);
alias ComSetWstrFn = fn int(void* this, Char16* value);
alias ComPointGetPtrFn = fn int(void* this, double x, double y, void** out);
alias ComPtrGetPtrFn = fn int(void* this, void* arg, void** out);
alias ComCompareFn = fn int(void* this, void* a, void* b, int* same);
alias ComUiaPointGetPtrFn = fn int(void* this, UiaPoint point, void** out);

<* IUnknown *>
struct IUnknownVtbl
{
	ComQueryInterfaceFn query_interface;
	ComRefFn add_ref;
	ComRefFn release;
}

<* Any COM interface pointer: its first member is the vtable. *>
struct IUnknown
{
	IUnknownVtbl* vtbl;
}

<* AddRef through the vtable. *>
fn uint IUnknown.add_ref(&self) => self.vtbl.add_ref(self);
<* Release through the vtable. *>
fn uint IUnknown.release(&self) => self.vtbl.release(self);
<* QueryInterface through the vtable. *>
fn int IUnknown.query_interface(&self, Guid* riid, void** object) => self.vtbl.query_interface(self, riid, object);

<* IRawElementProviderSimple *>
struct IRawElementProviderSimpleVtbl
{
	inline IUnknownVtbl unknown;
	ComGetIntFn get_provider_options;
	ComIntGetPtrFn get_pattern_provider;
	ComIntGetVariantFn get_property_value;
	ComGetPtrFn get_host_raw_element_provider;
}

<* IRawElementProviderFragment *>
struct IRawElementProviderFragmentVtbl
{
	inline IUnknownVtbl unknown;
	ComIntGetPtrFn navigate;
	ComGetSafeArrayFn get_runtime_id;
	ComGetRectFn get_bounding_rectangle;
	ComGetSafeArrayFn get_embedded_fragment_roots;
	ComCallFn set_focus;
	ComGetPtrFn get_fragment_root;
}

<* IRawElementProviderFragmentRoot *>
struct IRawElementProviderFragmentRootVtbl
{
	inline IUnknownVtbl unknown;
	ComPointGetPtrFn element_provider_from_point;
	ComGetPtrFn get_focus;
}

<* IToggleProvider *>
struct IToggleProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComCallFn toggle;
	ComGetIntFn get_toggle_state;
}

<* IInvokeProvider *>
struct IInvokeProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComCallFn invoke;
}

<* IValueProvider *>
struct IValueProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComSetWstrFn set_value;
	ComGetBstrFn get_value;
	ComGetIntFn get_is_read_only;
}

<* IRangeValueProvider *>
struct IRangeValueProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComSetDoubleFn set_value;
	ComGetDoubleFn get_value;
	ComGetIntFn get_is_read_only;
	ComGetDoubleFn get_maximum;
	ComGetDoubleFn get_minimum;
	ComGetDoubleFn get_large_change;
	ComGetDoubleFn get_small_change;
}

<* IScrollItemProvider *>
struct IScrollItemProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComCallFn scroll_into_view;
}

<* ISelectionItemProvider *>
struct ISelectionItemProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComCallFn select;
	ComCallFn add_to_selection;
	ComCallFn remove_from_selection;
	ComGetIntFn get_is_selected;
	ComGetPtrFn get_selection_container;
}

<* ISelectionProvider *>
struct ISelectionProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComGetSafeArrayFn get_selection;
	ComGetIntFn get_can_select_multiple;
	ComGetIntFn get_is_selection_required;
}

<* IExpandCollapseProvider *>
struct IExpandCollapseProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComCallFn expand;
	ComCallFn collapse;
	ComGetIntFn get_expand_collapse_state;
}

<* IWindowProvider *>
struct IWindowProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComSetIntFn set_visual_state;
	ComCallFn close;
	ComIntGetIntFn wait_for_input_idle;
	ComGetIntFn get_can_maximize;
	ComGetIntFn get_can_minimize;
	ComGetIntFn get_is_modal;
	ComGetIntFn get_window_visual_state;
	ComGetIntFn get_window_interaction_state;
	ComGetIntFn get_is_topmost;
}

<* ITextProvider *>
struct ITextProviderVtbl
{
	inline IUnknownVtbl unknown;
	ComGetSafeArrayFn get_selection;
	ComGetSafeArrayFn get_visible_ranges;
	ComPtrGetPtrFn range_from_child;
	ComUiaPointGetPtrFn range_from_point;
	ComGetPtrFn get_document_range;
	ComGetIntFn get_supported_text_selection;
}

// ---- UI Automation core API (UIAutomationCore.dll)

extern fn iptr uia_return_raw_element_provider(Hwnd hwnd, uptr wparam, iptr lparam, void* el) @cname("UiaReturnRawElementProvider");
extern fn int uia_host_provider_from_hwnd(Hwnd hwnd, void** provider) @cname("UiaHostProviderFromHwnd");
extern fn int uia_raise_automation_event(void* provider, int event_id) @cname("UiaRaiseAutomationEvent");
extern fn int uia_raise_automation_property_changed_event(void* provider, int property_id, Variant old_value, Variant new_value) @cname("UiaRaiseAutomationPropertyChangedEvent");
extern fn int uia_lookup_id(int type, Guid* guid) @cname("UiaLookupId");
extern fn int uia_get_reserved_mixed_attribute_value(void** value) @cname("UiaGetReservedMixedAttributeValue");
extern fn int uia_get_reserved_not_supported_value(void** value) @cname("UiaGetReservedNotSupportedValue");
extern fn int uia_has_server_side_provider(Hwnd hwnd) @cname("UiaHasServerSideProvider");
extern fn int uia_clients_are_listening() @cname("UiaClientsAreListening");
extern fn int uia_disconnect_provider(void* provider) @cname("UiaDisconnectProvider");

// ---- OLE Automation (OleAut32.dll)

extern fn Bstr sys_alloc_string_len(Char16* s, uint len) @cname("SysAllocStringLen");
extern fn uint sys_string_len(Bstr s) @cname("SysStringLen");
extern fn void sys_free_string(Bstr s) @cname("SysFreeString");
extern fn int variant_clear(Variant* v) @cname("VariantClear");
extern fn int variant_copy(Variant* dest, Variant* src) @cname("VariantCopy");
extern fn SafeArray* safe_array_create_vector(ushort vt, int lower_bound, uint count) @cname("SafeArrayCreateVector");
extern fn int safe_array_put_element(SafeArray* sa, int* indices, void* value) @cname("SafeArrayPutElement");
extern fn int safe_array_get_element(SafeArray* sa, int* indices, void* value) @cname("SafeArrayGetElement");
extern fn int safe_array_get_lbound(SafeArray* sa, uint dim, int* bound) @cname("SafeArrayGetLBound");
extern fn int safe_array_get_ubound(SafeArray* sa, uint dim, int* bound) @cname("SafeArrayGetUBound");
extern fn int safe_array_destroy(SafeArray* sa) @cname("SafeArrayDestroy");

// ---- COM (Ole32.dll)

const uint COINIT_MULTITHREADED = 0x0;
const uint COINIT_APARTMENTTHREADED = 0x2;
const uint CLSCTX_INPROC_SERVER = 0x1;

extern fn int co_initialize_ex(void* reserved, uint co_init) @cname("CoInitializeEx");
extern fn void co_uninitialize() @cname("CoUninitialize");
extern fn int co_create_instance(Guid* clsid, void* outer, uint cls_context, Guid* iid, void** object) @cname("CoCreateInstance");

// ---- User32 / Kernel32

<* POINT *>
struct Point
{
	int x;
	int y;
}

const uint WM_GETTEXT = 0x000D;
const uint WM_GETTEXTLENGTH = 0x000E;
const uint WM_GETOBJECT = 0x003D;
const uint WM_SETFOCUS = 0x0007;
const uint WM_KILLFOCUS = 0x0008;
const uint WM_NCDESTROY = 0x0082;
const uint WM_ENTERMENULOOP = 0x0211;
const uint WM_EXITMENULOOP = 0x0212;
const uint WM_ENTERSIZEMOVE = 0x0231;
const uint WM_EXITSIZEMOVE = 0x0232;
const int GWLP_WNDPROC = -4;
<* LOCALE_ALLOW_NEUTRAL_NAMES *>
const uint LOCALE_ALLOW_NEUTRAL_NAMES = 0x08000000;

alias WndProc = fn iptr(Hwnd hwnd, uint msg, uptr wparam, iptr lparam);

extern fn iptr def_window_proc_w(Hwnd hwnd, uint msg, uptr wparam, iptr lparam) @cname("DefWindowProcW");
extern fn iptr call_window_proc_w(WndProc prev, Hwnd hwnd, uint msg, uptr wparam, iptr lparam) @cname("CallWindowProcW");
extern fn int client_to_screen(Hwnd hwnd, Point* point) @cname("ClientToScreen");
extern fn int is_window_visible(Hwnd hwnd) @cname("IsWindowVisible");
extern fn iptr set_window_long_ptr_w(Hwnd hwnd, int index, iptr value) @cname("SetWindowLongPtrW");
extern fn iptr get_window_long_ptr_w(Hwnd hwnd, int index) @cname("GetWindowLongPtrW");
extern fn Handle get_prop_w(Hwnd hwnd, Char16* name) @cname("GetPropW");
extern fn int set_prop_w(Hwnd hwnd, Char16* name, Handle data) @cname("SetPropW");
extern fn Handle remove_prop_w(Hwnd hwnd, Char16* name) @cname("RemovePropW");
extern fn uint locale_name_to_lcid(Char16* name, uint flags) @cname("LocaleNameToLCID");

// ---- UI Automation client interfaces (what assistive technologies, and this crate's tests, call)

<* IUIAutomation (only the methods used here; the rest is padding). *>
struct IUIAutomationVtbl
{
	inline IUnknownVtbl unknown;
	ComCompareFn compare_elements; // 3
	void* compare_runtime_ids; // 4
	ComGetPtrFn get_root_element; // 5
	ComPtrGetPtrFn element_from_handle; // 6
	void* element_from_point; // 7
	ComGetPtrFn get_focused_element; // 8
	void*[5] pad_9; // 9..13
	ComGetPtrFn get_control_view_walker; // 14
	ComGetPtrFn get_content_view_walker; // 15
	ComGetPtrFn get_raw_view_walker; // 16
}

<* IUIAutomationElement (only the methods used here). *>
struct IUIAutomationElementVtbl
{
	inline IUnknownVtbl unknown;
	ComCallFn set_focus; // 3
	ComGetSafeArrayFn get_runtime_id; // 4
	void*[5] pad_5; // 5..9
	ComIntGetVariantFn get_current_property_value; // 10
	void*[5] pad_11; // 11..15
	ComIntGetPtrFn get_current_pattern; // 16
	void*[3] pad_17; // 17..19
	ComGetIntFn get_current_process_id; // 20
	ComGetIntFn get_current_control_type; // 21
	ComGetBstrFn get_current_localized_control_type; // 22
	ComGetBstrFn get_current_name; // 23
	void*[2] pad_24; // 24..25
	ComGetIntFn get_current_has_keyboard_focus; // 26
	ComGetIntFn get_current_is_keyboard_focusable; // 27
	ComGetIntFn get_current_is_enabled; // 28
	ComGetBstrFn get_current_automation_id; // 29
	ComGetBstrFn get_current_class_name; // 30
	ComGetBstrFn get_current_help_text; // 31
	void*[2] pad_32; // 32..33
	ComGetIntFn get_current_is_content_element; // 34
	void*[5] pad_35; // 35..39
	ComGetBstrFn get_current_framework_id; // 40
	void*[2] pad_41; // 41..42
	ComGetIntFn get_current_bounding_rectangle; // 43 (RECT*)
}

<* IUIAutomationTreeWalker *>
struct IUIAutomationTreeWalkerVtbl
{
	inline IUnknownVtbl unknown;
	ComPtrGetPtrFn get_parent_element; // 3
	ComPtrGetPtrFn get_first_child_element; // 4
	ComPtrGetPtrFn get_last_child_element; // 5
	ComPtrGetPtrFn get_next_sibling_element; // 6
	ComPtrGetPtrFn get_previous_sibling_element; // 7
}

<* IUIAutomationInvokePattern *>
struct IUIAutomationInvokePatternVtbl
{
	inline IUnknownVtbl unknown;
	ComCallFn invoke; // 3
}

<* IUIAutomationTogglePattern *>
struct IUIAutomationTogglePatternVtbl
{
	inline IUnknownVtbl unknown;
	ComCallFn toggle; // 3
	ComGetIntFn get_current_toggle_state; // 4
}

<* IUIAutomationValuePattern *>
struct IUIAutomationValuePatternVtbl
{
	inline IUnknownVtbl unknown;
	ComSetWstrFn set_value; // 3
	ComGetBstrFn get_current_value; // 4
	ComGetIntFn get_current_is_read_only; // 5
}

<* IUIAutomationRangeValuePattern *>
struct IUIAutomationRangeValuePatternVtbl
{
	inline IUnknownVtbl unknown;
	ComSetDoubleFn set_value; // 3
	ComGetDoubleFn get_current_value; // 4
	ComGetIntFn get_current_is_read_only; // 5
	ComGetDoubleFn get_current_maximum; // 6
	ComGetDoubleFn get_current_minimum; // 7
}
