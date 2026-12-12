// goggles::overlay::platform::windows::winmm_proxy: winmm.dll, the overlay's loader (Zig
// src/overlay/platform/windows/winmm_proxy.zig). "Install to game" puts it next to longshot.exe, longshot-game.exe or
// Triforce.exe. Why a winmm.dll and why the overlay is a Vulkan layer: the comment block at the top of the overlay
// installer (Zig src/platform/overlayinstall.zig).
//
// What it does, as Windows loads the game:
// 1. Windows loads this file instead of its own winmm.dll (the game imports winmm.dll and looks next to itself
//    first). Every winmm function is a jump into Windows' own winmm.dll (System32), so the game's sound and timers
//    work as before. The jumps go through `goggles_winmm_forwarded_function_addresses`, filled in when the DLL loads.
// 2. When the goggles_overlay folder (with the layer's manifest) is next to it, it sets VK_ADD_LAYER_PATH (that
//    folder) and VK_INSTANCE_LAYERS (the overlay's layer) for the game's process only, before the game starts
//    Vulkan. The Vulkan loader then loads goggles_overlay.dll as a layer. Without the folder it only passes winmm
//    through.
//
// Windows x64 only: the jumps are x86-64 instructions (both games are x64 programs).
//
// How it is built: `c3c build winmm` (project.json's `winmm` target: a DLL of this file alone, Windows x64, with the
// GOGGLES_WINMM_PROXY_DLL feature). The file has two sections:
//   - always on Windows: the forwarded names and the pure helpers DllMain uses (the tests run them in the test
//     program);
//   - only in the DLL (GOGGLES_WINMM_PROXY_DLL): the exported data, DllMain and the 180 jump stubs. Never in the
//     randomizer's own program, which must not export winmm's names.
// The exports and their ordinals are pinned by winmm_proxy.def next to this file: the same names at the same ordinals
// as the Zig-built winmm.dll (its other exports, Zig's start-up and TLS symbols, are not part of the proxy: their
// ordinals stay unused, and DllMain is not exported).
//
// Differences from Zig: none in behaviour. `enable_overlay_layer` is split in two (`enable_overlay_layer` asks
// Windows for this DLL's path, `enable_overlay_layer_beside` does the rest), so the tests can run the second half on a
// folder of their own; the order of what it reads and sets is unchanged.
module goggles::overlay::platform::windows::winmm_proxy @feat(WIN32);

alias WinBool = CInt;

extern fn uint get_system_directory_w(Char16* buffer, uint size) @cname("GetSystemDirectoryW") @local;
extern fn void* load_library_w(WString file_name) @cname("LoadLibraryW") @local;
extern fn void* get_proc_address(void* library_module, ZString name) @cname("GetProcAddress") @local;
extern fn uint get_module_file_name_w(void* library_module, Char16* buffer, uint size) @cname("GetModuleFileNameW") @local;
extern fn uint get_file_attributes_w(WString file_name) @cname("GetFileAttributesW") @local;
extern fn uint get_environment_variable_w(WString name, Char16* buffer, uint size)
	@cname("GetEnvironmentVariableW") @local;
extern fn WinBool set_environment_variable_w(WString name, WString value) @cname("SetEnvironmentVariableW") @local;

const uint PROCESS_ATTACH = 1;
const uint INVALID_FILE_ATTRIBUTES = 0xFFFFFFFF;
<* why not 32768: three buffers live on the stack of the thread loading the game, which is small *>
const usz MAX_PATH_UNITS = 4096;

<* A UTF-16 path or environment value, with room for its closing 0. *>
alias Utf16Buffer = Char16[MAX_PATH_UNITS];

<*
 Text only this DLL holds: "Install to game" tells it apart from another mod's winmm.dll (the overlay installer's
 loader_marker, the same text).
*>
const String LOADER_MARKER = "GogglesOfTruthOverlayLoader";

<*
 The overlay's folder next to the game, its layer manifest, and the layer's name (as in the overlay installer and
 goggles_overlay_layer.json).
*>
const Char16[] OVERLAY_FOLDER_NAME = @char16("goggles_overlay");
const Char16[] LAYER_MANIFEST_NAME = @char16("goggles_overlay_layer.json");
const Char16[] LAYER_NAME = @char16("VK_LAYER_GOGGLES_overlay");

<*
 Every function Windows' winmm.dll exports by name (Windows 11; the set has not changed in years). Ordinal 2, its
 only nameless export, is an old alias no program imports by number. The jump stubs below are in this order:
 stub `index` jumps through `goggles_winmm_forwarded_function_addresses[index]`.
*>
const ZString[180] FORWARDED_FUNCTION_NAMES = {
	"CloseDriver", "DefDriverProc", "DriverCallback", "DrvGetModuleHandle",
	"GetDriverModuleHandle", "OpenDriver", "PlaySound", "PlaySoundA",
	"PlaySoundW", "SendDriverMessage", "WOWAppExit", "auxGetDevCapsA",
	"auxGetDevCapsW", "auxGetNumDevs", "auxGetVolume", "auxOutMessage",
	"auxSetVolume", "joyConfigChanged", "joyGetDevCapsA", "joyGetDevCapsW",
	"joyGetNumDevs", "joyGetPos", "joyGetPosEx", "joyGetThreshold",
	"joyReleaseCapture", "joySetCapture", "joySetThreshold", "mciDriverNotify",
	"mciDriverYield", "mciExecute", "mciFreeCommandResource", "mciGetCreatorTask",
	"mciGetDeviceIDA", "mciGetDeviceIDFromElementIDA", "mciGetDeviceIDFromElementIDW", "mciGetDeviceIDW",
	"mciGetDriverData", "mciGetErrorStringA", "mciGetErrorStringW", "mciGetYieldProc",
	"mciLoadCommandResource", "mciSendCommandA", "mciSendCommandW", "mciSendStringA",
	"mciSendStringW", "mciSetDriverData", "mciSetYieldProc", "midiConnect",
	"midiDisconnect", "midiInAddBuffer", "midiInClose", "midiInGetDevCapsA",
	"midiInGetDevCapsW", "midiInGetErrorTextA", "midiInGetErrorTextW", "midiInGetID",
	"midiInGetNumDevs", "midiInMessage", "midiInOpen", "midiInPrepareHeader",
	"midiInReset", "midiInStart", "midiInStop", "midiInUnprepareHeader",
	"midiOutCacheDrumPatches", "midiOutCachePatches", "midiOutClose", "midiOutGetDevCapsA",
	"midiOutGetDevCapsW", "midiOutGetErrorTextA", "midiOutGetErrorTextW", "midiOutGetID",
	"midiOutGetNumDevs", "midiOutGetVolume", "midiOutLongMsg", "midiOutMessage",
	"midiOutOpen", "midiOutPrepareHeader", "midiOutReset", "midiOutSetVolume",
	"midiOutShortMsg", "midiOutUnprepareHeader", "midiStreamClose", "midiStreamOpen",
	"midiStreamOut", "midiStreamPause", "midiStreamPosition", "midiStreamProperty",
	"midiStreamRestart", "midiStreamStop", "mixerClose", "mixerGetControlDetailsA",
	"mixerGetControlDetailsW", "mixerGetDevCapsA", "mixerGetDevCapsW", "mixerGetID",
	"mixerGetLineControlsA", "mixerGetLineControlsW", "mixerGetLineInfoA", "mixerGetLineInfoW",
	"mixerGetNumDevs", "mixerMessage", "mixerOpen", "mixerSetControlDetails",
	"mmDrvInstall", "mmGetCurrentTask", "mmTaskBlock", "mmTaskCreate",
	"mmTaskSignal", "mmTaskYield", "mmioAdvance", "mmioAscend",
	"mmioClose", "mmioCreateChunk", "mmioDescend", "mmioFlush",
	"mmioGetInfo", "mmioInstallIOProcA", "mmioInstallIOProcW", "mmioOpenA",
	"mmioOpenW", "mmioRead", "mmioRenameA", "mmioRenameW",
	"mmioSeek", "mmioSendMessage", "mmioSetBuffer", "mmioSetInfo",
	"mmioStringToFOURCCA", "mmioStringToFOURCCW", "mmioWrite", "mmsystemGetVersion",
	"sndPlaySoundA", "sndPlaySoundW", "timeBeginPeriod", "timeEndPeriod",
	"timeGetDevCaps", "timeGetSystemTime", "timeGetTime", "timeKillEvent",
	"timeSetEvent", "waveInAddBuffer", "waveInClose", "waveInGetDevCapsA",
	"waveInGetDevCapsW", "waveInGetErrorTextA", "waveInGetErrorTextW", "waveInGetID",
	"waveInGetNumDevs", "waveInGetPosition", "waveInMessage", "waveInOpen",
	"waveInPrepareHeader", "waveInReset", "waveInStart", "waveInStop",
	"waveInUnprepareHeader", "waveOutBreakLoop", "waveOutClose", "waveOutGetDevCapsA",
	"waveOutGetDevCapsW", "waveOutGetErrorTextA", "waveOutGetErrorTextW", "waveOutGetID",
	"waveOutGetNumDevs", "waveOutGetPitch", "waveOutGetPlaybackRate", "waveOutGetPosition",
	"waveOutGetVolume", "waveOutMessage", "waveOutOpen", "waveOutPause",
	"waveOutPrepareHeader", "waveOutReset", "waveOutRestart", "waveOutSetPitch",
	"waveOutSetPlaybackRate", "waveOutSetVolume", "waveOutUnprepareHeader", "waveOutWrite",
};

<* Loads Windows' own winmm.dll from System32 (never this file again) and finds each forwarded function. *>
fn bool load_windows_functions(usz[] forwarded_function_addresses)
{
	Utf16Buffer path;
	uint folder_length = get_system_directory_w(&path, (uint)MAX_PATH_UNITS);
	Char16[] file_name = @char16("\\winmm.dll");
	if (folder_length == 0 || folder_length + file_name.len + 1 > MAX_PATH_UNITS) return false;
	path[folder_length : file_name.len] = file_name[..];
	path[folder_length + file_name.len] = 0;
	void* windows_winmm = load_library_w((WString)&path);
	if (!windows_winmm) return false;
	foreach (index, name : FORWARDED_FUNCTION_NAMES)
	{
		// a function this Windows doesn't have stays 0: only a program calling it would notice
		forwarded_function_addresses[index] = (usz)get_proc_address(windows_winmm, name);
	}
	return true;
}

<*
 When <folder of this DLL>\goggles_overlay\goggles_overlay_layer.json exists: adds that folder to VK_ADD_LAYER_PATH
 and the overlay's layer to VK_INSTANCE_LAYERS (each kept with what was already there).
 Not when VK_INSTANCE_LAYERS names the layer already: the randomizer's Launch Game asked for it with a Longshot
 Nightly profile's own copy (the overlay installer says why), and the layer must be loaded once.
*>
fn void enable_overlay_layer(void* this_library)
{
	if (environment_list_holds(@wstring("VK_INSTANCE_LAYERS"), LAYER_NAME)) return;
	Utf16Buffer module_path;
	uint module_length = get_module_file_name_w(this_library, &module_path, (uint)MAX_PATH_UNITS);
	if (module_length == 0 || module_length >= MAX_PATH_UNITS) return;
	enable_overlay_layer_beside(module_path[:module_length]);
}

<*
 The rest of `enable_overlay_layer`, for the DLL at `module_path` (its full path, shorter than MAX_PATH_UNITS):
 sets both variables when the overlay's manifest is in the goggles_overlay folder next to it.
*>
fn void enable_overlay_layer_beside(Char16[] module_path)
{
	// the folder of this DLL: up to its last separator
	usz folder_length = module_path.len;
	while (folder_length > 0 && module_path[folder_length - 1] != '\\' && module_path[folder_length - 1] != '/')
	{
		folder_length--;
	}
	Utf16Buffer overlay_folder;
	usz overlay_folder_length = 0;
	if (!append_utf16(&overlay_folder, &overlay_folder_length, module_path[:folder_length])) return;
	if (!append_utf16(&overlay_folder, &overlay_folder_length, OVERLAY_FOLDER_NAME)) return;

	Utf16Buffer manifest_path;
	usz manifest_length = 0;
	if (!append_utf16(&manifest_path, &manifest_length, overlay_folder[:overlay_folder_length])) return;
	if (!append_utf16(&manifest_path, &manifest_length, @char16("\\"))) return;
	if (!append_utf16(&manifest_path, &manifest_length, LAYER_MANIFEST_NAME)) return;
	manifest_path[manifest_length] = 0;
	if (get_file_attributes_w((WString)&manifest_path) == INVALID_FILE_ATTRIBUTES) return;

	// Windows separates several entries of both variables with ';'
	add_to_environment_list(@wstring("VK_ADD_LAYER_PATH"), overlay_folder[:overlay_folder_length]);
	add_to_environment_list(@wstring("VK_INSTANCE_LAYERS"), LAYER_NAME);
}

<* True when environment variable `name`, a list with ";" between its entries, has `entry` (exactly, case kept). *>
fn bool environment_list_holds(WString name, Char16[] entry)
{
	Utf16Buffer value;
	usz value_length = get_environment_variable_w(name, &value, (uint)MAX_PATH_UNITS);
	if (value_length == 0 || value_length >= MAX_PATH_UNITS) return false;
	return list_holds_entry(value[:value_length], entry);
}

<* True when `list`, with ";" between its entries, has `entry` (Zig std.mem.splitScalar: empty entries count). *>
fn bool list_holds_entry(Char16[] list, Char16[] entry)
{
	usz entry_start = 0;
	for (usz index = 0; index <= list.len; index++)
	{
		if (index < list.len && list[index] != ';') continue;
		if (list[entry_start:index - entry_start] == entry) return true;
		entry_start = index + 1;
	}
	return false;
}

<* Sets environment variable `name` to `entry`, after what it held already (";" between them). *>
fn void add_to_environment_list(WString name, Char16[] entry)
{
	Utf16Buffer value;
	usz value_length = get_environment_variable_w(name, &value, (uint)MAX_PATH_UNITS);
	if (value_length >= MAX_PATH_UNITS) value_length = 0;
	if (value_length > 0 && !append_utf16(&value, &value_length, @char16(";"))) return;
	if (!append_utf16(&value, &value_length, entry)) return;
	value[value_length] = 0;
	set_environment_variable_w(name, (WString)&value);
}

<* Appends `text` to `buffer` at `*length`, leaving room for a closing 0; false (nothing changed) when it doesn't fit. *>
fn bool append_utf16(Utf16Buffer* buffer, usz* length, Char16[] text)
{
	if (*length + text.len + 1 > MAX_PATH_UNITS) return false;
	(*buffer)[*length : text.len] = text[..];
	*length += text.len;
	return true;
}

// ---------------------------------------------------------------------------------------------------------------
// The DLL itself: only in `c3c build winmm` (feature GOGGLES_WINMM_PROXY_DLL).
// ---------------------------------------------------------------------------------------------------------------
module goggles::overlay::platform::windows::winmm_proxy @feat(GOGGLES_WINMM_PROXY_DLL);

$assert env::WIN32 && env::X86_64 : "the overlay's winmm.dll is for Windows x64 only";

<* LOADER_MARKER with its closing 0, kept in the DLL by being exported (Zig `[27:0]u8`). *>
char[LOADER_MARKER.len + 1] goggles_overlay_loader_marker @export("goggles_overlay_loader_marker") =
	"GogglesOfTruthOverlayLoader\0";

<*
 Where each forwarded function is in Windows' winmm.dll (index: FORWARDED_FUNCTION_NAMES), filled in by DllMain before
 the game can call any of them. The stubs below jump through it by this symbol's name.
*>
usz[FORWARDED_FUNCTION_NAMES.len] goggles_winmm_forwarded_function_addresses
	@export("goggles_winmm_forwarded_function_addresses");

fn WinBool dll_main(void* this_library, uint reason, void* reserved) @export("DllMain")
{
	if (reason != PROCESS_ATTACH) return 1;
	// why fail the load: without Windows' winmm.dll every forwarded call would jump to address 0
	if (!load_windows_functions(&goggles_winmm_forwarded_function_addresses)) return 0;
	enable_overlay_layer(this_library);
	return 1;
}

// One function per forwarded name, exported by that name: a jump to Windows' function of that name, keeping every
// register and the stack as the caller left them (so any signature works). Stub `index` jumps through
// goggles_winmm_forwarded_function_addresses + index * 8. Generated from FORWARDED_FUNCTION_NAMES (generator:
// winmm_proxy-generate.py in the side-session notes folder); the test checks the order.
fn void forward_CloseDriver() @naked @export("CloseDriver") { asm("jmpq *goggles_winmm_forwarded_function_addresses+0(%rip)"); }
fn void forward_DefDriverProc() @naked @export("DefDriverProc") { asm("jmpq *goggles_winmm_forwarded_function_addresses+8(%rip)"); }
fn void forward_DriverCallback() @naked @export("DriverCallback") { asm("jmpq *goggles_winmm_forwarded_function_addresses+16(%rip)"); }
fn void forward_DrvGetModuleHandle() @naked @export("DrvGetModuleHandle") { asm("jmpq *goggles_winmm_forwarded_function_addresses+24(%rip)"); }
fn void forward_GetDriverModuleHandle() @naked @export("GetDriverModuleHandle") { asm("jmpq *goggles_winmm_forwarded_function_addresses+32(%rip)"); }
fn void forward_OpenDriver() @naked @export("OpenDriver") { asm("jmpq *goggles_winmm_forwarded_function_addresses+40(%rip)"); }
fn void forward_PlaySound() @naked @export("PlaySound") { asm("jmpq *goggles_winmm_forwarded_function_addresses+48(%rip)"); }
fn void forward_PlaySoundA() @naked @export("PlaySoundA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+56(%rip)"); }
fn void forward_PlaySoundW() @naked @export("PlaySoundW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+64(%rip)"); }
fn void forward_SendDriverMessage() @naked @export("SendDriverMessage") { asm("jmpq *goggles_winmm_forwarded_function_addresses+72(%rip)"); }
fn void forward_WOWAppExit() @naked @export("WOWAppExit") { asm("jmpq *goggles_winmm_forwarded_function_addresses+80(%rip)"); }
fn void forward_auxGetDevCapsA() @naked @export("auxGetDevCapsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+88(%rip)"); }
fn void forward_auxGetDevCapsW() @naked @export("auxGetDevCapsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+96(%rip)"); }
fn void forward_auxGetNumDevs() @naked @export("auxGetNumDevs") { asm("jmpq *goggles_winmm_forwarded_function_addresses+104(%rip)"); }
fn void forward_auxGetVolume() @naked @export("auxGetVolume") { asm("jmpq *goggles_winmm_forwarded_function_addresses+112(%rip)"); }
fn void forward_auxOutMessage() @naked @export("auxOutMessage") { asm("jmpq *goggles_winmm_forwarded_function_addresses+120(%rip)"); }
fn void forward_auxSetVolume() @naked @export("auxSetVolume") { asm("jmpq *goggles_winmm_forwarded_function_addresses+128(%rip)"); }
fn void forward_joyConfigChanged() @naked @export("joyConfigChanged") { asm("jmpq *goggles_winmm_forwarded_function_addresses+136(%rip)"); }
fn void forward_joyGetDevCapsA() @naked @export("joyGetDevCapsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+144(%rip)"); }
fn void forward_joyGetDevCapsW() @naked @export("joyGetDevCapsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+152(%rip)"); }
fn void forward_joyGetNumDevs() @naked @export("joyGetNumDevs") { asm("jmpq *goggles_winmm_forwarded_function_addresses+160(%rip)"); }
fn void forward_joyGetPos() @naked @export("joyGetPos") { asm("jmpq *goggles_winmm_forwarded_function_addresses+168(%rip)"); }
fn void forward_joyGetPosEx() @naked @export("joyGetPosEx") { asm("jmpq *goggles_winmm_forwarded_function_addresses+176(%rip)"); }
fn void forward_joyGetThreshold() @naked @export("joyGetThreshold") { asm("jmpq *goggles_winmm_forwarded_function_addresses+184(%rip)"); }
fn void forward_joyReleaseCapture() @naked @export("joyReleaseCapture") { asm("jmpq *goggles_winmm_forwarded_function_addresses+192(%rip)"); }
fn void forward_joySetCapture() @naked @export("joySetCapture") { asm("jmpq *goggles_winmm_forwarded_function_addresses+200(%rip)"); }
fn void forward_joySetThreshold() @naked @export("joySetThreshold") { asm("jmpq *goggles_winmm_forwarded_function_addresses+208(%rip)"); }
fn void forward_mciDriverNotify() @naked @export("mciDriverNotify") { asm("jmpq *goggles_winmm_forwarded_function_addresses+216(%rip)"); }
fn void forward_mciDriverYield() @naked @export("mciDriverYield") { asm("jmpq *goggles_winmm_forwarded_function_addresses+224(%rip)"); }
fn void forward_mciExecute() @naked @export("mciExecute") { asm("jmpq *goggles_winmm_forwarded_function_addresses+232(%rip)"); }
fn void forward_mciFreeCommandResource() @naked @export("mciFreeCommandResource") { asm("jmpq *goggles_winmm_forwarded_function_addresses+240(%rip)"); }
fn void forward_mciGetCreatorTask() @naked @export("mciGetCreatorTask") { asm("jmpq *goggles_winmm_forwarded_function_addresses+248(%rip)"); }
fn void forward_mciGetDeviceIDA() @naked @export("mciGetDeviceIDA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+256(%rip)"); }
fn void forward_mciGetDeviceIDFromElementIDA() @naked @export("mciGetDeviceIDFromElementIDA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+264(%rip)"); }
fn void forward_mciGetDeviceIDFromElementIDW() @naked @export("mciGetDeviceIDFromElementIDW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+272(%rip)"); }
fn void forward_mciGetDeviceIDW() @naked @export("mciGetDeviceIDW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+280(%rip)"); }
fn void forward_mciGetDriverData() @naked @export("mciGetDriverData") { asm("jmpq *goggles_winmm_forwarded_function_addresses+288(%rip)"); }
fn void forward_mciGetErrorStringA() @naked @export("mciGetErrorStringA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+296(%rip)"); }
fn void forward_mciGetErrorStringW() @naked @export("mciGetErrorStringW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+304(%rip)"); }
fn void forward_mciGetYieldProc() @naked @export("mciGetYieldProc") { asm("jmpq *goggles_winmm_forwarded_function_addresses+312(%rip)"); }
fn void forward_mciLoadCommandResource() @naked @export("mciLoadCommandResource") { asm("jmpq *goggles_winmm_forwarded_function_addresses+320(%rip)"); }
fn void forward_mciSendCommandA() @naked @export("mciSendCommandA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+328(%rip)"); }
fn void forward_mciSendCommandW() @naked @export("mciSendCommandW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+336(%rip)"); }
fn void forward_mciSendStringA() @naked @export("mciSendStringA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+344(%rip)"); }
fn void forward_mciSendStringW() @naked @export("mciSendStringW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+352(%rip)"); }
fn void forward_mciSetDriverData() @naked @export("mciSetDriverData") { asm("jmpq *goggles_winmm_forwarded_function_addresses+360(%rip)"); }
fn void forward_mciSetYieldProc() @naked @export("mciSetYieldProc") { asm("jmpq *goggles_winmm_forwarded_function_addresses+368(%rip)"); }
fn void forward_midiConnect() @naked @export("midiConnect") { asm("jmpq *goggles_winmm_forwarded_function_addresses+376(%rip)"); }
fn void forward_midiDisconnect() @naked @export("midiDisconnect") { asm("jmpq *goggles_winmm_forwarded_function_addresses+384(%rip)"); }
fn void forward_midiInAddBuffer() @naked @export("midiInAddBuffer") { asm("jmpq *goggles_winmm_forwarded_function_addresses+392(%rip)"); }
fn void forward_midiInClose() @naked @export("midiInClose") { asm("jmpq *goggles_winmm_forwarded_function_addresses+400(%rip)"); }
fn void forward_midiInGetDevCapsA() @naked @export("midiInGetDevCapsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+408(%rip)"); }
fn void forward_midiInGetDevCapsW() @naked @export("midiInGetDevCapsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+416(%rip)"); }
fn void forward_midiInGetErrorTextA() @naked @export("midiInGetErrorTextA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+424(%rip)"); }
fn void forward_midiInGetErrorTextW() @naked @export("midiInGetErrorTextW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+432(%rip)"); }
fn void forward_midiInGetID() @naked @export("midiInGetID") { asm("jmpq *goggles_winmm_forwarded_function_addresses+440(%rip)"); }
fn void forward_midiInGetNumDevs() @naked @export("midiInGetNumDevs") { asm("jmpq *goggles_winmm_forwarded_function_addresses+448(%rip)"); }
fn void forward_midiInMessage() @naked @export("midiInMessage") { asm("jmpq *goggles_winmm_forwarded_function_addresses+456(%rip)"); }
fn void forward_midiInOpen() @naked @export("midiInOpen") { asm("jmpq *goggles_winmm_forwarded_function_addresses+464(%rip)"); }
fn void forward_midiInPrepareHeader() @naked @export("midiInPrepareHeader") { asm("jmpq *goggles_winmm_forwarded_function_addresses+472(%rip)"); }
fn void forward_midiInReset() @naked @export("midiInReset") { asm("jmpq *goggles_winmm_forwarded_function_addresses+480(%rip)"); }
fn void forward_midiInStart() @naked @export("midiInStart") { asm("jmpq *goggles_winmm_forwarded_function_addresses+488(%rip)"); }
fn void forward_midiInStop() @naked @export("midiInStop") { asm("jmpq *goggles_winmm_forwarded_function_addresses+496(%rip)"); }
fn void forward_midiInUnprepareHeader() @naked @export("midiInUnprepareHeader") { asm("jmpq *goggles_winmm_forwarded_function_addresses+504(%rip)"); }
fn void forward_midiOutCacheDrumPatches() @naked @export("midiOutCacheDrumPatches") { asm("jmpq *goggles_winmm_forwarded_function_addresses+512(%rip)"); }
fn void forward_midiOutCachePatches() @naked @export("midiOutCachePatches") { asm("jmpq *goggles_winmm_forwarded_function_addresses+520(%rip)"); }
fn void forward_midiOutClose() @naked @export("midiOutClose") { asm("jmpq *goggles_winmm_forwarded_function_addresses+528(%rip)"); }
fn void forward_midiOutGetDevCapsA() @naked @export("midiOutGetDevCapsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+536(%rip)"); }
fn void forward_midiOutGetDevCapsW() @naked @export("midiOutGetDevCapsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+544(%rip)"); }
fn void forward_midiOutGetErrorTextA() @naked @export("midiOutGetErrorTextA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+552(%rip)"); }
fn void forward_midiOutGetErrorTextW() @naked @export("midiOutGetErrorTextW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+560(%rip)"); }
fn void forward_midiOutGetID() @naked @export("midiOutGetID") { asm("jmpq *goggles_winmm_forwarded_function_addresses+568(%rip)"); }
fn void forward_midiOutGetNumDevs() @naked @export("midiOutGetNumDevs") { asm("jmpq *goggles_winmm_forwarded_function_addresses+576(%rip)"); }
fn void forward_midiOutGetVolume() @naked @export("midiOutGetVolume") { asm("jmpq *goggles_winmm_forwarded_function_addresses+584(%rip)"); }
fn void forward_midiOutLongMsg() @naked @export("midiOutLongMsg") { asm("jmpq *goggles_winmm_forwarded_function_addresses+592(%rip)"); }
fn void forward_midiOutMessage() @naked @export("midiOutMessage") { asm("jmpq *goggles_winmm_forwarded_function_addresses+600(%rip)"); }
fn void forward_midiOutOpen() @naked @export("midiOutOpen") { asm("jmpq *goggles_winmm_forwarded_function_addresses+608(%rip)"); }
fn void forward_midiOutPrepareHeader() @naked @export("midiOutPrepareHeader") { asm("jmpq *goggles_winmm_forwarded_function_addresses+616(%rip)"); }
fn void forward_midiOutReset() @naked @export("midiOutReset") { asm("jmpq *goggles_winmm_forwarded_function_addresses+624(%rip)"); }
fn void forward_midiOutSetVolume() @naked @export("midiOutSetVolume") { asm("jmpq *goggles_winmm_forwarded_function_addresses+632(%rip)"); }
fn void forward_midiOutShortMsg() @naked @export("midiOutShortMsg") { asm("jmpq *goggles_winmm_forwarded_function_addresses+640(%rip)"); }
fn void forward_midiOutUnprepareHeader() @naked @export("midiOutUnprepareHeader") { asm("jmpq *goggles_winmm_forwarded_function_addresses+648(%rip)"); }
fn void forward_midiStreamClose() @naked @export("midiStreamClose") { asm("jmpq *goggles_winmm_forwarded_function_addresses+656(%rip)"); }
fn void forward_midiStreamOpen() @naked @export("midiStreamOpen") { asm("jmpq *goggles_winmm_forwarded_function_addresses+664(%rip)"); }
fn void forward_midiStreamOut() @naked @export("midiStreamOut") { asm("jmpq *goggles_winmm_forwarded_function_addresses+672(%rip)"); }
fn void forward_midiStreamPause() @naked @export("midiStreamPause") { asm("jmpq *goggles_winmm_forwarded_function_addresses+680(%rip)"); }
fn void forward_midiStreamPosition() @naked @export("midiStreamPosition") { asm("jmpq *goggles_winmm_forwarded_function_addresses+688(%rip)"); }
fn void forward_midiStreamProperty() @naked @export("midiStreamProperty") { asm("jmpq *goggles_winmm_forwarded_function_addresses+696(%rip)"); }
fn void forward_midiStreamRestart() @naked @export("midiStreamRestart") { asm("jmpq *goggles_winmm_forwarded_function_addresses+704(%rip)"); }
fn void forward_midiStreamStop() @naked @export("midiStreamStop") { asm("jmpq *goggles_winmm_forwarded_function_addresses+712(%rip)"); }
fn void forward_mixerClose() @naked @export("mixerClose") { asm("jmpq *goggles_winmm_forwarded_function_addresses+720(%rip)"); }
fn void forward_mixerGetControlDetailsA() @naked @export("mixerGetControlDetailsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+728(%rip)"); }
fn void forward_mixerGetControlDetailsW() @naked @export("mixerGetControlDetailsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+736(%rip)"); }
fn void forward_mixerGetDevCapsA() @naked @export("mixerGetDevCapsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+744(%rip)"); }
fn void forward_mixerGetDevCapsW() @naked @export("mixerGetDevCapsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+752(%rip)"); }
fn void forward_mixerGetID() @naked @export("mixerGetID") { asm("jmpq *goggles_winmm_forwarded_function_addresses+760(%rip)"); }
fn void forward_mixerGetLineControlsA() @naked @export("mixerGetLineControlsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+768(%rip)"); }
fn void forward_mixerGetLineControlsW() @naked @export("mixerGetLineControlsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+776(%rip)"); }
fn void forward_mixerGetLineInfoA() @naked @export("mixerGetLineInfoA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+784(%rip)"); }
fn void forward_mixerGetLineInfoW() @naked @export("mixerGetLineInfoW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+792(%rip)"); }
fn void forward_mixerGetNumDevs() @naked @export("mixerGetNumDevs") { asm("jmpq *goggles_winmm_forwarded_function_addresses+800(%rip)"); }
fn void forward_mixerMessage() @naked @export("mixerMessage") { asm("jmpq *goggles_winmm_forwarded_function_addresses+808(%rip)"); }
fn void forward_mixerOpen() @naked @export("mixerOpen") { asm("jmpq *goggles_winmm_forwarded_function_addresses+816(%rip)"); }
fn void forward_mixerSetControlDetails() @naked @export("mixerSetControlDetails") { asm("jmpq *goggles_winmm_forwarded_function_addresses+824(%rip)"); }
fn void forward_mmDrvInstall() @naked @export("mmDrvInstall") { asm("jmpq *goggles_winmm_forwarded_function_addresses+832(%rip)"); }
fn void forward_mmGetCurrentTask() @naked @export("mmGetCurrentTask") { asm("jmpq *goggles_winmm_forwarded_function_addresses+840(%rip)"); }
fn void forward_mmTaskBlock() @naked @export("mmTaskBlock") { asm("jmpq *goggles_winmm_forwarded_function_addresses+848(%rip)"); }
fn void forward_mmTaskCreate() @naked @export("mmTaskCreate") { asm("jmpq *goggles_winmm_forwarded_function_addresses+856(%rip)"); }
fn void forward_mmTaskSignal() @naked @export("mmTaskSignal") { asm("jmpq *goggles_winmm_forwarded_function_addresses+864(%rip)"); }
fn void forward_mmTaskYield() @naked @export("mmTaskYield") { asm("jmpq *goggles_winmm_forwarded_function_addresses+872(%rip)"); }
fn void forward_mmioAdvance() @naked @export("mmioAdvance") { asm("jmpq *goggles_winmm_forwarded_function_addresses+880(%rip)"); }
fn void forward_mmioAscend() @naked @export("mmioAscend") { asm("jmpq *goggles_winmm_forwarded_function_addresses+888(%rip)"); }
fn void forward_mmioClose() @naked @export("mmioClose") { asm("jmpq *goggles_winmm_forwarded_function_addresses+896(%rip)"); }
fn void forward_mmioCreateChunk() @naked @export("mmioCreateChunk") { asm("jmpq *goggles_winmm_forwarded_function_addresses+904(%rip)"); }
fn void forward_mmioDescend() @naked @export("mmioDescend") { asm("jmpq *goggles_winmm_forwarded_function_addresses+912(%rip)"); }
fn void forward_mmioFlush() @naked @export("mmioFlush") { asm("jmpq *goggles_winmm_forwarded_function_addresses+920(%rip)"); }
fn void forward_mmioGetInfo() @naked @export("mmioGetInfo") { asm("jmpq *goggles_winmm_forwarded_function_addresses+928(%rip)"); }
fn void forward_mmioInstallIOProcA() @naked @export("mmioInstallIOProcA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+936(%rip)"); }
fn void forward_mmioInstallIOProcW() @naked @export("mmioInstallIOProcW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+944(%rip)"); }
fn void forward_mmioOpenA() @naked @export("mmioOpenA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+952(%rip)"); }
fn void forward_mmioOpenW() @naked @export("mmioOpenW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+960(%rip)"); }
fn void forward_mmioRead() @naked @export("mmioRead") { asm("jmpq *goggles_winmm_forwarded_function_addresses+968(%rip)"); }
fn void forward_mmioRenameA() @naked @export("mmioRenameA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+976(%rip)"); }
fn void forward_mmioRenameW() @naked @export("mmioRenameW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+984(%rip)"); }
fn void forward_mmioSeek() @naked @export("mmioSeek") { asm("jmpq *goggles_winmm_forwarded_function_addresses+992(%rip)"); }
fn void forward_mmioSendMessage() @naked @export("mmioSendMessage") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1000(%rip)"); }
fn void forward_mmioSetBuffer() @naked @export("mmioSetBuffer") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1008(%rip)"); }
fn void forward_mmioSetInfo() @naked @export("mmioSetInfo") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1016(%rip)"); }
fn void forward_mmioStringToFOURCCA() @naked @export("mmioStringToFOURCCA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1024(%rip)"); }
fn void forward_mmioStringToFOURCCW() @naked @export("mmioStringToFOURCCW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1032(%rip)"); }
fn void forward_mmioWrite() @naked @export("mmioWrite") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1040(%rip)"); }
fn void forward_mmsystemGetVersion() @naked @export("mmsystemGetVersion") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1048(%rip)"); }
fn void forward_sndPlaySoundA() @naked @export("sndPlaySoundA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1056(%rip)"); }
fn void forward_sndPlaySoundW() @naked @export("sndPlaySoundW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1064(%rip)"); }
fn void forward_timeBeginPeriod() @naked @export("timeBeginPeriod") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1072(%rip)"); }
fn void forward_timeEndPeriod() @naked @export("timeEndPeriod") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1080(%rip)"); }
fn void forward_timeGetDevCaps() @naked @export("timeGetDevCaps") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1088(%rip)"); }
fn void forward_timeGetSystemTime() @naked @export("timeGetSystemTime") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1096(%rip)"); }
fn void forward_timeGetTime() @naked @export("timeGetTime") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1104(%rip)"); }
fn void forward_timeKillEvent() @naked @export("timeKillEvent") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1112(%rip)"); }
fn void forward_timeSetEvent() @naked @export("timeSetEvent") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1120(%rip)"); }
fn void forward_waveInAddBuffer() @naked @export("waveInAddBuffer") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1128(%rip)"); }
fn void forward_waveInClose() @naked @export("waveInClose") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1136(%rip)"); }
fn void forward_waveInGetDevCapsA() @naked @export("waveInGetDevCapsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1144(%rip)"); }
fn void forward_waveInGetDevCapsW() @naked @export("waveInGetDevCapsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1152(%rip)"); }
fn void forward_waveInGetErrorTextA() @naked @export("waveInGetErrorTextA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1160(%rip)"); }
fn void forward_waveInGetErrorTextW() @naked @export("waveInGetErrorTextW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1168(%rip)"); }
fn void forward_waveInGetID() @naked @export("waveInGetID") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1176(%rip)"); }
fn void forward_waveInGetNumDevs() @naked @export("waveInGetNumDevs") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1184(%rip)"); }
fn void forward_waveInGetPosition() @naked @export("waveInGetPosition") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1192(%rip)"); }
fn void forward_waveInMessage() @naked @export("waveInMessage") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1200(%rip)"); }
fn void forward_waveInOpen() @naked @export("waveInOpen") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1208(%rip)"); }
fn void forward_waveInPrepareHeader() @naked @export("waveInPrepareHeader") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1216(%rip)"); }
fn void forward_waveInReset() @naked @export("waveInReset") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1224(%rip)"); }
fn void forward_waveInStart() @naked @export("waveInStart") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1232(%rip)"); }
fn void forward_waveInStop() @naked @export("waveInStop") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1240(%rip)"); }
fn void forward_waveInUnprepareHeader() @naked @export("waveInUnprepareHeader") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1248(%rip)"); }
fn void forward_waveOutBreakLoop() @naked @export("waveOutBreakLoop") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1256(%rip)"); }
fn void forward_waveOutClose() @naked @export("waveOutClose") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1264(%rip)"); }
fn void forward_waveOutGetDevCapsA() @naked @export("waveOutGetDevCapsA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1272(%rip)"); }
fn void forward_waveOutGetDevCapsW() @naked @export("waveOutGetDevCapsW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1280(%rip)"); }
fn void forward_waveOutGetErrorTextA() @naked @export("waveOutGetErrorTextA") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1288(%rip)"); }
fn void forward_waveOutGetErrorTextW() @naked @export("waveOutGetErrorTextW") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1296(%rip)"); }
fn void forward_waveOutGetID() @naked @export("waveOutGetID") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1304(%rip)"); }
fn void forward_waveOutGetNumDevs() @naked @export("waveOutGetNumDevs") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1312(%rip)"); }
fn void forward_waveOutGetPitch() @naked @export("waveOutGetPitch") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1320(%rip)"); }
fn void forward_waveOutGetPlaybackRate() @naked @export("waveOutGetPlaybackRate") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1328(%rip)"); }
fn void forward_waveOutGetPosition() @naked @export("waveOutGetPosition") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1336(%rip)"); }
fn void forward_waveOutGetVolume() @naked @export("waveOutGetVolume") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1344(%rip)"); }
fn void forward_waveOutMessage() @naked @export("waveOutMessage") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1352(%rip)"); }
fn void forward_waveOutOpen() @naked @export("waveOutOpen") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1360(%rip)"); }
fn void forward_waveOutPause() @naked @export("waveOutPause") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1368(%rip)"); }
fn void forward_waveOutPrepareHeader() @naked @export("waveOutPrepareHeader") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1376(%rip)"); }
fn void forward_waveOutReset() @naked @export("waveOutReset") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1384(%rip)"); }
fn void forward_waveOutRestart() @naked @export("waveOutRestart") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1392(%rip)"); }
fn void forward_waveOutSetPitch() @naked @export("waveOutSetPitch") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1400(%rip)"); }
fn void forward_waveOutSetPlaybackRate() @naked @export("waveOutSetPlaybackRate") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1408(%rip)"); }
fn void forward_waveOutSetVolume() @naked @export("waveOutSetVolume") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1416(%rip)"); }
fn void forward_waveOutUnprepareHeader() @naked @export("waveOutUnprepareHeader") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1424(%rip)"); }
fn void forward_waveOutWrite() @naked @export("waveOutWrite") { asm("jmpq *goggles_winmm_forwarded_function_addresses+1432(%rip)"); }
