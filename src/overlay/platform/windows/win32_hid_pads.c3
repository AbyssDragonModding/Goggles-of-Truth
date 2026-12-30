<*
 PlayStation controllers (DualShock 4, DualSense, DualSense Edge), read straight from their HID input reports (for
 pad_state, win32_input.c3).

 Why: XInput only knows Xbox-style controllers, and Longshot doesn't read controllers in the game's process: its
 builder process reads them with SDL3 and hands the game their state ("pads: SDL3's gamepads started: the builder
 reads the game's controllers", nightly-1753's log), so the game's SDL3 has none open for the overlay to ask
 (win32_sdl_pads.c3 still asks, for a Longshot that reads them in the game). Windows hands a HID device's input reports
 to every program that has it open, so the overlay opens the controller too, shared and for reading only: Longshot
 keeps reading it and writing to it (rumble, its speaker) as before, and nothing here ever writes to it.

 A background thread finds the controllers (every 2 s while none is open), then waits on its reports; pad_state takes
 the latest one. Reports (the layouts SDL's own drivers read, src/joystick/hidapi/SDL_hidapi_ps4.c and _ps5.c):
   DualSense, USB report 0x01 and Bluetooth report 0x31 (one byte further on): the sticks, L2, R2, a counter, then
     the face buttons with the D-pad hat, then the shoulders, Create, Options and the stick clicks.
   DualShock 4 (USB 0x01, Bluetooth 0x11 two bytes further on) and a Bluetooth DualSense still in its simple mode
     (0x01): the sticks, the face buttons with the hat, the shoulders..., a counter, then L2 and R2.
 Buttons go by position, as SDL's: Cross is "A", Circle "B", Square "X", Triangle "Y", Create/Share "Back", Options
 "Start". The Switch 2 Pro Controller is a Bluetooth LE device with no HID device on Windows: not read here.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & WIN32);
import std::thread;
import std::core::mem::allocators;

extern fn void* win32_create_file_w(Char16* file_name, uint desired_access, uint share_mode, void* security_attributes,
	uint creation_disposition, uint flags_and_attributes, void* template_file) @cname("CreateFileW") @local;
extern fn CInt win32_read_file(void* file, void* buffer, uint bytes_to_read, uint* bytes_read, void* overlapped)
	@cname("ReadFile") @local;
extern fn CInt win32_close_hid_handle(void* handle) @cname("CloseHandle") @local;
extern fn void win32_sleep(uint milliseconds) @cname("Sleep") @local;

struct Win32Guid @local
{
	uint data1;
	ushort data2;
	ushort data3;
	char[8] data4;
}
struct HidAttributes @local
{
	uint size;
	ushort vendor_id;
	ushort product_id;
	ushort version_number;
}
alias CmGetDeviceInterfaceListSizeFunction @local = fn uint(uint* length, Win32Guid* interface_class, Char16* device_id, uint flags);
alias CmGetDeviceInterfaceListFunction @local = fn uint(Win32Guid* interface_class, Char16* device_id, Char16* buffer, uint length, uint flags);
alias HidGetAttributesFunction @local = fn bool(void* device, HidAttributes* attributes);
alias HidGetPreparsedDataFunction @local = fn bool(void* device, void** preparsed_data);
alias HidFreePreparsedDataFunction @local = fn bool(void* preparsed_data);
alias HidGetCapsFunction @local = fn int(void* preparsed_data, HidCaps* caps);

<* HIDP_CAPS: only the report lengths are read *>
struct HidCaps @local
{
	ushort usage;
	ushort usage_page;
	ushort input_report_byte_length;
	ushort output_report_byte_length;
	ushort feature_report_byte_length;
	ushort[17] reserved;
	ushort[10] counts;
}
const int HIDP_STATUS_SUCCESS @local = 0x00110000;

<* GUID_DEVINTERFACE_HID: every HID device's interface *>
const Win32Guid HID_INTERFACE_CLASS @local = { 0x4D1E55B2, 0xF16F, 0x11CF, { 0x88, 0xCB, 0x00, 0x11, 0x11, 0x00, 0x00, 0x30 } };
const uint GENERIC_READ @local = 0x80000000;
const uint FILE_SHARE_READ_WRITE @local = 0x1 | 0x2;
const uint OPEN_EXISTING @local = 3;
const void* INVALID_HANDLE @local = (void*)(uptr)-1;
const ushort SONY_VENDOR_ID @local = 0x054C;
<* DualShock 4 (two models), DualSense, DualSense Edge *>
const ushort[*] SONY_PAD_PRODUCT_IDS @local = { 0x05C4, 0x09CC, 0x0CE6, 0x0DF2 };
const ushort DUALSHOCK4_FIRST_PRODUCT_ID @local = 0x05C4;
const ushort DUALSHOCK4_SECOND_PRODUCT_ID @local = 0x09CC;
<* how long the thread waits between looks while no controller is open *>
const uint HID_LOOK_AGAIN_MILLISECONDS @local = 2000;
<* a trigger counts as held past this (of 255): a third, as for XInput *>
const char HID_TRIGGER_HELD_THRESHOLD @local = 85;

CmGetDeviceInterfaceListSizeFunction cm_get_list_size @local;
CmGetDeviceInterfaceListFunction cm_get_list @local;
HidGetAttributesFunction hid_get_attributes @local;
HidGetPreparsedDataFunction hid_get_preparsed_data @local;
HidFreePreparsedDataFunction hid_free_preparsed_data @local;
HidGetCapsFunction hid_get_caps @local;
bool hid_reader_started @local;
<* the thread runs (its libraries and functions were found) *>
bool hid_reader_running @local;
Thread hid_reader_thread @local;
Mutex hid_pad_mutex @local;
<* the latest report's state (connected false while no controller is open); under hid_pad_mutex *>
PadState hid_pad_latest @local;

<* Starts the reader thread once (on the drawing thread: the libraries are loaded there). *>
fn void start_hid_pad_reader() @local
{
	if (hid_reader_started) return;
	hid_reader_started = true;
	void* configuration_manager = win32_load_library_w("cfgmgr32.dll".to_temp_wstring() ?? null);
	void* hid = win32_load_library_w("hid.dll".to_temp_wstring() ?? null);
	if (!configuration_manager || !hid) return;
	cm_get_list_size = (CmGetDeviceInterfaceListSizeFunction)win32_get_proc_address(configuration_manager, "CM_Get_Device_Interface_List_SizeW");
	cm_get_list = (CmGetDeviceInterfaceListFunction)win32_get_proc_address(configuration_manager, "CM_Get_Device_Interface_ListW");
	hid_get_attributes = (HidGetAttributesFunction)win32_get_proc_address(hid, "HidD_GetAttributes");
	hid_get_preparsed_data = (HidGetPreparsedDataFunction)win32_get_proc_address(hid, "HidD_GetPreparsedData");
	hid_free_preparsed_data = (HidFreePreparsedDataFunction)win32_get_proc_address(hid, "HidD_FreePreparsedData");
	hid_get_caps = (HidGetCapsFunction)win32_get_proc_address(hid, "HidP_GetCaps");
	if (!cm_get_list_size || !cm_get_list || !hid_get_attributes || !hid_get_preparsed_data || !hid_free_preparsed_data
		|| !hid_get_caps) return;
	if (catch hid_pad_mutex.init()) return;
	if (catch hid_reader_thread.create(&read_hid_pads_thread, null)) return;
	(void)hid_reader_thread.detach();
	hid_reader_running = true;
}

<* Adds the latest PlayStation controller report's buttons and sticks to `result` (as add_sdl_pads does). *>
fn void add_hid_pads(PadState* result) @private
{
	start_hid_pad_reader();
	if (!hid_reader_running) return;
	hid_pad_mutex.lock();
	PadState latest = hid_pad_latest;
	hid_pad_mutex.unlock();
	if (!latest.connected) return;
	result.connected = true;
	result.buttons |= latest.buttons;
	keep_furthest_stick(&result.left_stick_x, &result.left_stick_y, latest.left_stick_x, latest.left_stick_y);
	keep_furthest_stick(&result.right_stick_x, &result.right_stick_y, latest.right_stick_x, latest.right_stick_y);
}

<* One PlayStation controller found: its open device, and how its reports are laid out. *>
struct OpenSonyPad @local
{
	void* device;
	<* the length of one input report (its id included): a read as long as this returns one report, a longer one can
	   return several queued together *>
	usz report_length;
	bool is_dualshock4;
	bool is_bluetooth;
}

<* The reader thread: finds a controller, reads its reports until it goes away, and looks again. Never ends. *>
fn int read_hid_pads_thread(void* unused) @local
{
	// why: C3 makes scratch memory (tmem) by itself only on a program's main thread; this thread of our own in the
	// game's process makes it when it first needs it (it never ends, so nothing is left to free)
	allocators::auto_create_temp = true;
	char[1024] report;
	while (true)
	{
		OpenSonyPad? pad = open_first_sony_pad();
		if (catch pad)
		{
			win32_sleep(HID_LOOK_AGAIN_MILLISECONDS);
			continue;
		}
		while (true)
		{
			uint bytes_read;
			if (!win32_read_file(pad.device, &report, (uint)pad.report_length, &bytes_read, null) || bytes_read == 0) break;
			PadState? state = pad_state_of_report(report[:bytes_read], pad.is_dualshock4, pad.is_bluetooth);
			if (catch state) continue;
			hid_pad_mutex.lock();
			hid_pad_latest = state;
			hid_pad_mutex.unlock();
		}
		// unplugged, switched off or out of range: nothing held down any more
		win32_close_hid_handle(pad.device);
		hid_pad_mutex.lock();
		hid_pad_latest = {};
		hid_pad_mutex.unlock();
	}
}

excuse NO_SONY_PAD;

<* The first PlayStation controller among the HID devices present, opened shared for reading. NO_SONY_PAD: none. *>
fn OpenSonyPad? open_first_sony_pad() @local
{
	uint list_length;
	if (cm_get_list_size(&list_length, &HID_INTERFACE_CLASS, null, 0) != 0 || list_length < 2) return NO_SONY_PAD~;
	// the list: device paths, each ended by a 0, and one more 0 at the end
	Char16[] paths = mem::new_array(Char16, list_length);
	defer mem::free(paths);
	if (cm_get_list(&HID_INTERFACE_CLASS, null, paths.ptr, list_length, 0) != 0) return NO_SONY_PAD~;
	usz path_start = 0;
	while (path_start < paths.len && paths[path_start] != 0)
	{
		usz path_end = path_start;
		while (path_end < paths.len && paths[path_end] != 0) path_end++;
		Char16* path = &paths[path_start];
		usz path_length = path_end - path_start;
		path_start = path_end + 1;
		// asking for its vendor and product needs no access (opening it as an unknown device for reading could fail)
		void* probe = win32_create_file_w(path, 0, FILE_SHARE_READ_WRITE, null, OPEN_EXISTING, 0, null);
		if (probe == INVALID_HANDLE) continue;
		HidAttributes attributes = { .size = HidAttributes::size };
		bool known = hid_get_attributes(probe, &attributes);
		win32_close_hid_handle(probe);
		if (!known || attributes.vendor_id != SONY_VENDOR_ID) continue;
		bool is_sony_pad = false;
		foreach (product_id : SONY_PAD_PRODUCT_IDS) is_sony_pad = is_sony_pad || attributes.product_id == product_id;
		if (!is_sony_pad) continue;
		void* device = win32_create_file_w(path, GENERIC_READ, FILE_SHARE_READ_WRITE, null, OPEN_EXISTING, 0, null);
		if (device == INVALID_HANDLE) continue;
		usz report_length = input_report_length_of(device);
		if (report_length == 0 || report_length > 1024)
		{
			win32_close_hid_handle(device);
			continue;
		}
		return {
			.device = device,
			.report_length = report_length,
			.is_dualshock4 = attributes.product_id == DUALSHOCK4_FIRST_PRODUCT_ID || attributes.product_id == DUALSHOCK4_SECOND_PRODUCT_ID,
			// a Bluetooth HID device's path names the HID service's UUID (00001124-...)
			.is_bluetooth = wide_path_contains(path, path_length, "00001124-0000-1000-8000-00805f9b34fb"),
		};
	}
	return NO_SONY_PAD~;
}

<* The length of `device`'s input reports (0 when it can't be read). *>
fn usz input_report_length_of(void* device) @local
{
	void* preparsed_data;
	if (!hid_get_preparsed_data(device, &preparsed_data)) return 0;
	defer hid_free_preparsed_data(preparsed_data);
	HidCaps caps;
	if (hid_get_caps(preparsed_data, &caps) != HIDP_STATUS_SUCCESS) return 0;
	return caps.input_report_byte_length;
}

<* Does wide path `path` (`length` characters) hold ASCII `text`, ignoring A-Z/a-z case? *>
fn bool wide_path_contains(Char16* path, usz length, String text) @local
{
	if (text.len > length) return false;
	for (usz start = 0; start + text.len <= length; start++)
	{
		bool matches = true;
		foreach (usz offset, wanted : text)
		{
			Char16 found = path[start + offset];
			if (found >= 'A' && found <= 'Z') found += 'a' - 'A';
			if (found != (Char16)wanted) { matches = false; break; }
		}
		if (matches) return true;
	}
	return false;
}

excuse NOT_A_PAD_REPORT;

<* A PlayStation controller's buttons and sticks from one input report (see the top of this file). *>
fn PadState? pad_state_of_report(char[] report, bool is_dualshock4, bool is_bluetooth) @private
{
	if (report.len < 10) return NOT_A_PAD_REPORT~;
	char report_id = report[0];
	// where the left stick's x is, and which layout follows it
	usz base;
	bool dualsense_layout;
	if (!is_dualshock4 && report_id == 0x31 && is_bluetooth) { base = 2; dualsense_layout = true; }
	else if (!is_dualshock4 && report_id == 0x01 && !is_bluetooth) { base = 1; dualsense_layout = true; }
	else if (is_dualshock4 && report_id == 0x11 && is_bluetooth) { base = 3; dualsense_layout = false; }
	else if (report_id == 0x01) { base = 1; dualsense_layout = false; }
	else { return NOT_A_PAD_REPORT~; }
	if (base + 9 > report.len) return NOT_A_PAD_REPORT~;
	char face_and_hat = dualsense_layout ? report[base + 7] : report[base + 4];
	char shoulders = dualsense_layout ? report[base + 8] : report[base + 5];
	char left_trigger = dualsense_layout ? report[base + 4] : report[base + 7];
	char right_trigger = dualsense_layout ? report[base + 5] : report[base + 8];

	PadState state = {
		.connected = true,
		.left_stick_x = hid_stick_axis(report[base]),
		.left_stick_y = hid_stick_axis(report[base + 1]),
		.right_stick_x = hid_stick_axis(report[base + 2]),
		.right_stick_y = hid_stick_axis(report[base + 3]),
	};
	// PAD_BUTTON_NAMES' order: LT RT LB RB, D-pad Up Down Left Right, A B X Y, Back Start, stick clicks
	if (left_trigger > HID_TRIGGER_HELD_THRESHOLD) state.buttons |= 1 << 0;
	if (right_trigger > HID_TRIGGER_HELD_THRESHOLD) state.buttons |= 1 << 1;
	if (shoulders & 0x01) state.buttons |= 1 << 2;
	if (shoulders & 0x02) state.buttons |= 1 << 3;
	// the hat: 0 up, then clockwise in eighths; 8 (or more) centred
	char hat = face_and_hat & 0x0F;
	if (hat == 0 || hat == 1 || hat == 7) state.buttons |= 1 << 4;
	if (hat == 3 || hat == 4 || hat == 5) state.buttons |= 1 << 5;
	if (hat == 5 || hat == 6 || hat == 7) state.buttons |= 1 << 6;
	if (hat == 1 || hat == 2 || hat == 3) state.buttons |= 1 << 7;
	if (face_and_hat & 0x20) state.buttons |= 1 << 8;   // Cross
	if (face_and_hat & 0x40) state.buttons |= 1 << 9;   // Circle
	if (face_and_hat & 0x10) state.buttons |= 1 << 10;  // Square
	if (face_and_hat & 0x80) state.buttons |= 1 << 11;  // Triangle
	if (shoulders & 0x10) state.buttons |= 1 << 12;     // Create / Share
	if (shoulders & 0x20) state.buttons |= 1 << 13;     // Options
	if (shoulders & 0x40) state.buttons |= 1 << 14;     // L3
	if (shoulders & 0x80) state.buttons |= 1 << 15;     // R3
	return state;
}

<* A stick byte (0 left/up, 128 centred, 255 right/down) as -1..1, down positive as PadState's. *>
fn float hid_stick_axis(char value) @local => ((float)value - 128.0f) / 127.0f;
