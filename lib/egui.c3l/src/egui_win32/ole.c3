<*
 egui_win32::ffi (continued): OLE drag and drop (IDropTarget, IDataObject) and raw mouse input, for the drop target
 (drop_target.c3) and LOCKED cursor grabs.
*>
module egui_win32::ffi @feat(WIN32) @link("ole32");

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

<* IID_IUnknown {00000000-0000-0000-C000-000000000046} *>
const Guid IID_IUNKNOWN = { 0x00000000, 0x0000, 0x0000, { 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
<* IID_IDropTarget {00000122-0000-0000-C000-000000000046} *>
const Guid IID_IDROPTARGET = { 0x00000122, 0x0000, 0x0000, { 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

<* HRESULT values. *>
const int S_OK = 0;
const int S_FALSE = 1;
const int E_NOINTERFACE = (int)0x80004002;
const int E_UNEXPECTED = (int)0x8000FFFF;
const int RPC_E_CHANGED_MODE = (int)0x80010106;

<* DROPEFFECT values. *>
const uint DROPEFFECT_NONE = 0;
const uint DROPEFFECT_COPY = 1;

<* Clipboard format of a file list (HDROP). *>
const ushort CF_HDROP = 15;
const uint DVASPECT_CONTENT = 1;
const uint TYMED_HGLOBAL = 1;

<* FORMATETC: which format to get from an IDataObject. *>
struct FormatEtc
{
	ushort cf_format;
	void* ptd;
	uint aspect;
	int lindex;
	uint tymed;
}

<* STGMEDIUM (only the HGLOBAL case is used). *>
struct StgMedium
{
	uint tymed;
	Handle handle;
	void* unk_for_release;
}

<* IDataObject's vtable (only GetData is called). *>
struct IDataObjectVtbl
{
	void* query_interface;
	void* add_ref;
	void* release;
	IDataObjectGetDataFn get_data;
	void* get_data_here;
	void* query_get_data;
	void* get_canonical_format_etc;
	void* set_data;
	void* enum_format_etc;
	void* d_advise;
	void* d_unadvise;
	void* enum_d_advise;
}

<* An IDataObject (what is being dragged). *>
struct IDataObject
{
	IDataObjectVtbl* vtbl;
}

alias IDataObjectGetDataFn = fn int(IDataObject* self, FormatEtc* format, StgMedium* medium);

<* IDropTarget's methods. *>
alias DropQueryInterfaceFn = fn int(void* self, Guid* riid, void** object);
alias DropAddRefFn = fn uint(void* self);
alias DropDragEnterFn = fn int(void* self, IDataObject* data, uint key_state, Point pt, uint* effect);
alias DropDragOverFn = fn int(void* self, uint key_state, Point pt, uint* effect);
alias DropDragLeaveFn = fn int(void* self);
alias DropDropFn = fn int(void* self, IDataObject* data, uint key_state, Point pt, uint* effect);

<* IDropTarget's vtable. *>
struct IDropTargetVtbl
{
	DropQueryInterfaceFn query_interface;
	DropAddRefFn add_ref;
	DropAddRefFn release;
	DropDragEnterFn drag_enter;
	DropDragOverFn drag_over;
	DropDragLeaveFn drag_leave;
	DropDropFn drop;
}

extern fn int ole_initialize(void* reserved) @cname("OleInitialize");
extern fn void ole_uninitialize() @cname("OleUninitialize");
extern fn int register_drag_drop(Hwnd hwnd, void* drop_target) @cname("RegisterDragDrop");
extern fn int revoke_drag_drop(Hwnd hwnd) @cname("RevokeDragDrop");
extern fn void release_stg_medium(StgMedium* medium) @cname("ReleaseStgMedium");

// ---- Raw input (WM_INPUT): unaccelerated mouse motion

<* WM_INPUT and WM_SIZING. *>
const uint WM_INPUT = 0x00FF;
const uint WM_SIZING = 0x0214;
<* WM_SIZING edges (WMSZ_*). *>
const uint WMSZ_LEFT = 1;
const uint WMSZ_RIGHT = 2;
const uint WMSZ_TOP = 3;
const uint WMSZ_TOPLEFT = 4;
const uint WMSZ_TOPRIGHT = 5;
const uint WMSZ_BOTTOM = 6;
const uint WMSZ_BOTTOMLEFT = 7;
const uint WMSZ_BOTTOMRIGHT = 8;

<* RAWINPUTDEVICE *>
struct RawInputDevice
{
	ushort usage_page;
	ushort usage;
	uint flags;
	Hwnd target;
}

<* RAWINPUTHEADER *>
struct RawInputHeader
{
	uint type;
	uint size;
	Handle device;
	uptr wparam;
}

<* RAWMOUSE *>
struct RawMouse
{
	ushort flags;
	ushort padding; // the union of ulButtons / usButtonFlags is 4-byte aligned
	ushort button_flags;
	ushort button_data;
	uint raw_buttons;
	int last_x;
	int last_y;
	uint extra_information;
}

<* RAWINPUT for a mouse (egui has its own RawInput). *>
struct RawInputMouse
{
	RawInputHeader header;
	RawMouse mouse;
}

const uint RID_INPUT = 0x10000003;
const uint RIM_TYPEMOUSE = 0;
const uint MOUSE_MOVE_ABSOLUTE = 0x01;
const uint RIDEV_REMOVE = 0x00000001;
const ushort HID_USAGE_PAGE_GENERIC = 0x01;
const ushort HID_USAGE_GENERIC_MOUSE = 0x02;

extern fn int register_raw_input_devices(RawInputDevice* devices, uint count, uint size) @cname("RegisterRawInputDevices");
extern fn uint get_raw_input_data(Handle raw_input, uint command, void* data, uint* size, uint header_size) @cname("GetRawInputData");
