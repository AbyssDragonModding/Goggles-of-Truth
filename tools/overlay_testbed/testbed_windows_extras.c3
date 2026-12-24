<*
 The overlay testbed's stand-ins for what the game does around the overlay (Windows only; see overlay_testbed.c3):

   Controllers through SDL3, as Longshot's game reads them: the testbed loads SDL3.dll and opens every controller with
   SDL_OpenGamepad, so the overlay finds them through its own SDL3 reading (src/overlay/platform/windows/
   win32_sdl_pads.c3: GetModuleHandle("SDL3.dll"), the game's open gamepads). SDL3.dll is taken from next to the
   testbed exe, else copied there once from a Longshot build (%LOCALAPPDATA%\Longshot\data\versions\*\builds\*\).
   Without one, the testbed says so and goes on (the overlay still reads XInput and PlayStation controllers itself).

   The Save flags window: a switch for each equipment radial menu item, which sets that item's save flag (its first
   IsGet flag) in the overlay's stand-in for a save (goggles_overlay_test_set_save_flag), so items join the radial menu
   as a real save would add them. A temporary testing tool, never part of the overlay. The switches are kept in
   build/overlay_testbed/save_flags.txt (one held flag a line) between runs.
*>
module overlay_testbed @feat(WIN32);
import std::io, std::io::file, std::io::path, std::os::env, std::collections::list, std::core::dstring;

// ------------------------------------------------------------------------------------------------- SDL3

const String SDL3_LIBRARY_PATH = "build/overlay_testbed/SDL3.dll";
const uint SDL_INIT_GAMEPAD = 0x00002000;
<* frames between looks for newly connected controllers *>
const uint SDL_LOOK_FOR_PADS_FRAMES = 60;

alias SdlInitFunction = fn bool(uint flags);
alias SdlSetHintFunction = fn bool(ZString name, ZString value);
alias SdlGetGamepadsFunction = fn uint*(CInt* count);
alias SdlGetGamepadFromIdFunction = fn void*(uint instance_id);
alias SdlOpenGamepadFunction = fn void*(uint instance_id);
alias SdlGetGamepadNameFunction = fn ZString(void* gamepad);
alias SdlUpdateGamepadsFunction = fn void();
alias SdlSetGamepadEventsEnabledFunction = fn void(bool enabled);
alias SdlFreeFunction = fn void(void* memory);
alias SdlGetErrorFunction = fn ZString();

struct TestbedSdl
{
	bool loaded;
	SdlGetGamepadsFunction get_gamepads;
	SdlGetGamepadFromIdFunction get_gamepad_from_id;
	SdlOpenGamepadFunction open_gamepad;
	SdlGetGamepadNameFunction get_gamepad_name;
	SdlUpdateGamepadsFunction update_gamepads;
	SdlFreeFunction free;
	uint frames;
}

TestbedSdl testbed_sdl;

<* The first SDL3.dll of a Longshot build on this computer, or NOT_FOUND. In temporary memory. *>
fn String? find_longshot_sdl3()
{
	String? local_app_data = env::tget_var("LOCALAPPDATA");
	if (catch local_app_data) return NOT_FOUND~;
	String versions = string::tformat("%s/Longshot/data/versions", local_app_data);
	PathList? version_names = path::ls(tmem, path::tnew(versions)!!);
	if (catch version_names) return NOT_FOUND~;
	foreach (version : version_names)
	{
		String builds = string::tformat("%s/%s/builds", versions, (String)version);
		PathList? build_names = path::ls(tmem, path::tnew(builds)!!);
		if (catch build_names) continue;
		foreach (build : build_names)
		{
			String candidate = string::tformat("%s/%s/SDL3.dll", builds, (String)build);
			if (file::is_file(candidate)) return candidate;
		}
	}
	return NOT_FOUND~;
}

<* Loads SDL3 and starts its controller support, as the game does. False (and a line on the console) without it. *>
fn bool start_sdl_controllers()
{
	if (!file::is_file(SDL3_LIBRARY_PATH))
	{
		String? found = find_longshot_sdl3();
		if (catch found)
		{
			io::printfn("No SDL3.dll: put one at %s to read controllers through SDL3 as the game does.", SDL3_LIBRARY_PATH);
			return false;
		}
		if (catch copy_file_reporting(found, SDL3_LIBRARY_PATH)) return false;
	}
	WString? wide_path = absolute(SDL3_LIBRARY_PATH).to_temp_wstring();
	if (catch wide_path) return false;
	void* sdl = win32_load_library_w(wide_path);
	if (!sdl)
	{
		io::printfn("%s couldn't be loaded: no controllers through SDL3.", SDL3_LIBRARY_PATH);
		return false;
	}
	SdlInitFunction init = (SdlInitFunction)win32_get_proc_address(sdl, "SDL_Init");
	SdlSetHintFunction set_hint = (SdlSetHintFunction)win32_get_proc_address(sdl, "SDL_SetHint");
	SdlSetGamepadEventsEnabledFunction set_events = (SdlSetGamepadEventsEnabledFunction)win32_get_proc_address(sdl, "SDL_SetGamepadEventsEnabled");
	SdlGetErrorFunction get_error = (SdlGetErrorFunction)win32_get_proc_address(sdl, "SDL_GetError");
	testbed_sdl = {
		.get_gamepads = (SdlGetGamepadsFunction)win32_get_proc_address(sdl, "SDL_GetGamepads"),
		.get_gamepad_from_id = (SdlGetGamepadFromIdFunction)win32_get_proc_address(sdl, "SDL_GetGamepadFromID"),
		.open_gamepad = (SdlOpenGamepadFunction)win32_get_proc_address(sdl, "SDL_OpenGamepad"),
		.get_gamepad_name = (SdlGetGamepadNameFunction)win32_get_proc_address(sdl, "SDL_GetGamepadName"),
		.update_gamepads = (SdlUpdateGamepadsFunction)win32_get_proc_address(sdl, "SDL_UpdateGamepads"),
		.free = (SdlFreeFunction)win32_get_proc_address(sdl, "SDL_free"),
	};
	if (!init || !set_hint || !set_events || !get_error || !testbed_sdl.get_gamepads || !testbed_sdl.get_gamepad_from_id
		|| !testbed_sdl.open_gamepad || !testbed_sdl.get_gamepad_name || !testbed_sdl.update_gamepads || !testbed_sdl.free)
	{
		io::printfn("%s lacks SDL3's controller functions: no controllers through SDL3.", SDL3_LIBRARY_PATH);
		return false;
	}
	// the testbed has no SDL window, so SDL would count every controller as in the background
	set_hint("SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS", "1");
	if (!init(SDL_INIT_GAMEPAD))
	{
		io::printfn("SDL3's controller support didn't start: %s", get_error());
		return false;
	}
	// no event queue that nobody reads: the state is read with SDL_UpdateGamepads each frame
	set_events(false);
	testbed_sdl.loaded = true;
	io::printfn("Controllers are read through SDL3 (%s), as the game reads them.", SDL3_LIBRARY_PATH);
	return true;
}

<* Once a frame: opens newly connected controllers (every SDL_LOOK_FOR_PADS_FRAMES) and reads them all. *>
fn void step_sdl_controllers()
{
	if (!testbed_sdl.loaded) return;
	testbed_sdl.update_gamepads();
	if (testbed_sdl.frames++ % SDL_LOOK_FOR_PADS_FRAMES != 0) return;
	CInt count;
	uint* instance_ids = testbed_sdl.get_gamepads(&count);
	if (!instance_ids) return;
	defer testbed_sdl.free(instance_ids);
	foreach (instance_id : instance_ids[:count])
	{
		if (testbed_sdl.get_gamepad_from_id(instance_id)) continue;
		void* gamepad = testbed_sdl.open_gamepad(instance_id);
		if (gamepad) io::printfn("SDL3 opened the controller %s.", testbed_sdl.get_gamepad_name(gamepad));
	}
}

// ------------------------------------------------------------------------------------------------- the Save flags window

const String SAVE_FLAGS_FILE = "build/overlay_testbed/save_flags.txt";
const usz SAVE_FLAG_TEXT_CAPACITY = 128;
<* frames between sending every switch to the overlay again (the overlay may start after the window) *>
const uint SAVE_FLAGS_RESEND_FRAMES = 60;

alias TestRadialItemCountFunction = fn usz();
alias TestRadialItemFunction = fn bool(usz item_index, char* label_out, char* flag_out, usz capacity);
alias TestSetSaveFlagFunction = fn void(ZString flag_name, bool held);

<* One switch: an item's name and save flag, and its checkbox. *>
struct SaveFlagSwitch
{
	char[SAVE_FLAG_TEXT_CAPACITY] label;
	char[SAVE_FLAG_TEXT_CAPACITY] flag;
	void* checkbox;
}

<*
 What the five bottles can hold, by the save's names (radial_equipment::BottleContents' `save_name`s, UNKNOWN left
 out). The first choice of each bottle's list, "not read yet", holds none of them: the overlay knows no contents then.
*>
const String[*] BOTTLE_CONTENTS_SAVE_NAMES = {
	"Empty", "RedPotion", "GreenPotion", "BluePotion", "BlueFire", "Fish", "Letter", "BigPoe", "Poe", "Bug", "Fairy",
	"MaxMilk", "HalfMilk",
};
const String[*] BOTTLE_SLOT_NAMES = { "BottleA", "BottleB", "BottleC", "BottleD", "BottleE" };

<* A bottle's contents flag: "PlayerStatus.AssignableItem.BottleInfo.BottleA.BottleItem=Fairy", as
   radial_equipment::owned_items_of_flag_names reads it. In temporary memory. *>
fn String bottle_contents_flag(usz slot, String contents_name)
	=> string::tformat("PlayerStatus.AssignableItem.BottleInfo.%s.BottleItem=%s", BOTTLE_SLOT_NAMES[slot], contents_name);

struct SaveFlagsWindow
{
	bool open;
	void* window;
	List{SaveFlagSwitch} switches;
	<* each bottle's contents list (a drop-down list: 0 "not read yet", then BOTTLE_CONTENTS_SAVE_NAMES) *>
	void*[BOTTLE_SLOT_NAMES.len] bottle_contents_lists;
	TestSetSaveFlagFunction set_save_flag;
	uint frames;
	bool changed;
}

SaveFlagsWindow save_flags_window;

extern fn iptr win32_send_message_w(void* window, uint message, uptr w_param, iptr l_param) @cname("SendMessageW");
extern fn void* win32_get_stock_object(CInt which) @cname("GetStockObject");

const uint WM_COMMAND = 0x0111;
const uint WM_SETFONT = 0x0030;
const uint BM_GETCHECK = 0x00F0;
const uint BM_SETCHECK = 0x00F1;
const uptr BST_CHECKED = 1;
const uint WS_CHILD = 0x40000000;
const uint WS_CAPTION_SYSMENU = 0x00C80000;
const uint BS_AUTOCHECKBOX = 0x0003;
const uint WS_VSCROLL = 0x00200000;
const uint CBS_DROPDOWNLIST = 0x0003;
const uint CB_ADDSTRING = 0x0143;
const uint CB_GETCURSEL = 0x0147;
const uint CB_SETCURSEL = 0x014E;
<* the drop-down lists' height with their lists open *>
const int CONTENTS_LIST_HEIGHT = 320;
const CInt DEFAULT_GUI_FONT = 17;
const int SWITCH_ROWS = 15;
const int SWITCH_WIDTH = 340;
const int SWITCH_HEIGHT = 22;

fn iptr save_flags_window_procedure(void* window, uint message, uptr w_param, iptr l_param)
{
	switch (message)
	{
		case WM_COMMAND:
			save_flags_window.changed = true;
		case WM_DESTROY:
			// the testbed goes on without it
			save_flags_window.open = false;
			return 0;
	}
	return win32_def_window_proc_w(window, message, w_param, l_param);
}

<* The flags save_flags.txt holds (one a line), in temporary memory. *>
fn String[] saved_flags()
{
	char[]? text = file::load_temp(SAVE_FLAGS_FILE);
	if (catch text) return {};
	return ((String)text).tsplit("\n");
}

<* Opens the Save flags window, once the overlay is loaded (it is, after vkCreateInstance). False without it. *>
fn bool open_save_flags_window()
{
	void* overlay = win32_get_module_handle_w(@wstring("goggles_overlay.dll"));
	if (!overlay)
	{
		io::printn("The overlay isn't loaded: no Save flags window.");
		return false;
	}
	TestRadialItemCountFunction item_count = (TestRadialItemCountFunction)win32_get_proc_address(overlay, "goggles_overlay_test_radial_item_count");
	TestRadialItemFunction item_of = (TestRadialItemFunction)win32_get_proc_address(overlay, "goggles_overlay_test_radial_item");
	save_flags_window.set_save_flag = (TestSetSaveFlagFunction)win32_get_proc_address(overlay, "goggles_overlay_test_set_save_flag");
	if (!item_count || !item_of || !save_flags_window.set_save_flag)
	{
		io::printn("This overlay build has no radial menu test functions: no Save flags window.");
		return false;
	}

	void* instance = win32_get_module_handle_w(null);
	Win32WindowClass window_class = {
		.size = Win32WindowClass::size,
		.procedure = &save_flags_window_procedure,
		.instance = instance,
		.cursor = win32_load_cursor_w(null, (WString)IDC_ARROW),
		.background = (void*)(uptr)16, // COLOR_BTNFACE + 1
		.class_name = @wstring("GogglesOverlayTestbedSaveFlags"),
	};
	win32_register_class_ex_w(&window_class);
	usz count = item_count();
	int columns = (int)((count + SWITCH_ROWS - 1) / SWITCH_ROWS);
	// one more column: what each bottle holds
	Win32Rect frame = { 0, 0, (columns + 1) * SWITCH_WIDTH + 16, SWITCH_ROWS * SWITCH_HEIGHT + 16 };
	win32_adjust_window_rect(&frame, WS_CAPTION_SYSMENU, 0);
	save_flags_window.window = win32_create_window_ex_w(0, @wstring("GogglesOverlayTestbedSaveFlags"),
		@wstring("Save flags (testbed only): the items the save has"), WS_CAPTION_SYSMENU | WS_VISIBLE, CW_USEDEFAULT,
		CW_USEDEFAULT, frame.right - frame.left, frame.bottom - frame.top, null, null, instance, null);
	if (!save_flags_window.window) return false;

	void* font = win32_get_stock_object(DEFAULT_GUI_FONT);
	String[] held_before = saved_flags();
	save_flags_window.switches.init(mem);
	for (usz item_index = 0; item_index < count; item_index++)
	{
		SaveFlagSwitch flag_switch;
		if (!item_of(item_index, &flag_switch.label, &flag_switch.flag, SAVE_FLAG_TEXT_CAPACITY)) continue;
		String label = ((ZString)&flag_switch.label).str_view();
		String flag = ((ZString)&flag_switch.flag).str_view();
		WString? text = string::tformat("%s   (%s)", label, flag).to_temp_wstring();
		if (catch text) continue;
		int column = (int)(item_index / SWITCH_ROWS);
		int row = (int)(item_index % SWITCH_ROWS);
		flag_switch.checkbox = win32_create_window_ex_w(0, @wstring("BUTTON"), text, WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX,
			8 + column * SWITCH_WIDTH, 8 + row * SWITCH_HEIGHT, SWITCH_WIDTH - 8, SWITCH_HEIGHT, save_flags_window.window,
			null, instance, null);
		if (!flag_switch.checkbox) continue;
		win32_send_message_w(flag_switch.checkbox, WM_SETFONT, (uptr)font, 1);
		foreach (held : held_before) if (held.trim() == flag) win32_send_message_w(flag_switch.checkbox, BM_SETCHECK, BST_CHECKED, 0);
		save_flags_window.switches.push(flag_switch);
	}
	// what each bottle holds: a drop-down list a bottle, in the last column
	foreach (usz slot, &contents_list : save_flags_window.bottle_contents_lists)
	{
		*contents_list = win32_create_window_ex_w(0, @wstring("COMBOBOX"), null, WS_CHILD | WS_VISIBLE | WS_VSCROLL | CBS_DROPDOWNLIST,
			8 + columns * SWITCH_WIDTH, 8 + (int)slot * (SWITCH_HEIGHT + 6), SWITCH_WIDTH - 16, CONTENTS_LIST_HEIGHT,
			save_flags_window.window, null, instance, null);
		if (!*contents_list) continue;
		win32_send_message_w(*contents_list, WM_SETFONT, (uptr)font, 1);
		WString? unknown_text = string::tformat("Bottle %d holds: not read yet", slot + 1).to_temp_wstring();
		if (try unknown_text) win32_send_message_w(*contents_list, CB_ADDSTRING, 0, (iptr)unknown_text);
		usz selected = 0;
		foreach (usz choice, contents_name : BOTTLE_CONTENTS_SAVE_NAMES)
		{
			WString? text = string::tformat("Bottle %d holds: %s", slot + 1, contents_name).to_temp_wstring();
			if (try text) win32_send_message_w(*contents_list, CB_ADDSTRING, 0, (iptr)text);
			foreach (held : held_before) if (held.trim() == bottle_contents_flag(slot, contents_name)) selected = choice + 1;
		}
		win32_send_message_w(*contents_list, CB_SETCURSEL, selected, 0);
	}
	save_flags_window.open = true;
	io::printn("The Save flags window sets the items the radial menu's save has (its switches are kept in save_flags.txt).");
	return true;
}

<* Once a frame: hands every switch to the overlay when one changed (and every SAVE_FLAGS_RESEND_FRAMES). *>
fn void step_save_flags_window() => @pool()
{
	if (!save_flags_window.set_save_flag || save_flags_window.switches.len() == 0) return;
	bool resend = save_flags_window.frames++ % SAVE_FLAGS_RESEND_FRAMES == 0;
	if (!save_flags_window.changed && !resend) return;
	bool changed = save_flags_window.changed;
	save_flags_window.changed = false;
	DString held_text;
	held_text.tinit();
	foreach (&flag_switch : save_flags_window.switches)
	{
		// a closed window keeps the switches as they were last
		bool held = save_flags_window.open
			? win32_send_message_w(flag_switch.checkbox, BM_GETCHECK, 0, 0) == (iptr)BST_CHECKED
			: flag_switch.held_when_closed();
		save_flags_window.set_save_flag((ZString)&flag_switch.flag, held);
		if (held) held_text.appendf("%s\n", ((ZString)&flag_switch.flag).str_view());
	}
	// each bottle's contents: the flag of the one chosen held, the others not (a closed window: as the file kept them)
	foreach (usz slot, contents_list : save_flags_window.bottle_contents_lists)
	{
		if (!contents_list) continue;
		iptr selected = win32_send_message_w(contents_list, CB_GETCURSEL, 0, 0);
		foreach (usz choice, contents_name : BOTTLE_CONTENTS_SAVE_NAMES)
		{
			String flag = bottle_contents_flag(slot, contents_name);
			bool held = save_flags_window.open ? selected == (iptr)choice + 1 : held_in_file(flag);
			save_flags_window.set_save_flag(flag.zstr_tcopy(), held);
			if (held) held_text.appendf("%s\n", flag);
		}
	}
	if (changed) (void)file::save(SAVE_FLAGS_FILE, held_text.str_view());
}

<* A closed window's switch: as save_flags.txt last kept it. *>
fn bool SaveFlagSwitch.held_when_closed(&self) => held_in_file(((ZString)&self.flag).str_view());

<* Does save_flags.txt hold `flag`? *>
fn bool held_in_file(String flag)
{
	foreach (held : saved_flags()) if (held.trim() == flag) return true;
	return false;
}

// ------------------------------------------------------------------------------------------------- both

<* Once the overlay is loaded (after vkCreateInstance): SDL3's controllers and the Save flags window. *>
fn void start_testbed_extras()
{
	(void)start_sdl_controllers();
	(void)open_save_flags_window();
}

<* Once a frame, before the frame is drawn. *>
fn void step_testbed_extras()
{
	step_sdl_controllers();
	step_save_flags_window();
}
