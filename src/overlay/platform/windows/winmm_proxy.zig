//! winmm.dll, the overlay's loader: put next to longshot.exe, longshot-game.exe or Triforce.exe by "Install to game". Why a winmm.dll
//! and why the overlay is a Vulkan layer: the comment block at the top of src/platform/overlayinstall.zig.
//!
//! What it does, as Windows loads the game:
//! 1. Windows loads this file instead of its own winmm.dll (the game imports winmm.dll and looks next to itself
//!    first). Every winmm function is a jump into Windows' own winmm.dll (System32), so the game's sound and timers
//!    work as before. The jumps go through `goggles_winmm_forwarded_function_addresses`, filled in when the DLL loads.
//! 2. When the goggles_overlay folder (with the layer's manifest) is next to it, it sets VK_ADD_LAYER_PATH (that
//!    folder) and VK_INSTANCE_LAYERS (the overlay's layer) for the game's process only, before the game starts
//!    Vulkan. The Vulkan loader then loads goggles_overlay.dll as a layer. Without the folder it only passes
//!    winmm through.
//!
//! Windows x64 only: the jumps are x86-64 instructions (both games are x64 programs). Nothing here uses Zig's
//! standard library start-up beyond DllMain, so the DLL stays small and loads before the game's own code.

const std = @import("std");
const builtin = @import("builtin");

comptime {
    if (builtin.os.tag != .windows or builtin.cpu.arch != .x86_64) @compileError("the overlay's winmm.dll is for Windows x64 only");
}

const BOOL = std.os.windows.BOOL;
const DWORD = u32;
const HMODULE = *opaque {};
const WCHAR = u16;

extern "kernel32" fn GetSystemDirectoryW(buffer: [*]WCHAR, size: u32) callconv(.winapi) u32;
extern "kernel32" fn LoadLibraryW(file_name: [*:0]const WCHAR) callconv(.winapi) ?HMODULE;
extern "kernel32" fn GetProcAddress(module: HMODULE, name: [*:0]const u8) callconv(.winapi) ?*const anyopaque;
extern "kernel32" fn GetModuleFileNameW(module: ?HMODULE, buffer: [*]WCHAR, size: u32) callconv(.winapi) u32;
extern "kernel32" fn GetFileAttributesW(file_name: [*:0]const WCHAR) callconv(.winapi) u32;
extern "kernel32" fn GetEnvironmentVariableW(name: [*:0]const WCHAR, buffer: ?[*]WCHAR, size: u32) callconv(.winapi) u32;
extern "kernel32" fn SetEnvironmentVariableW(name: [*:0]const WCHAR, value: ?[*:0]const WCHAR) callconv(.winapi) BOOL;

const process_attach: DWORD = 1;
const invalid_file_attributes: u32 = 0xFFFFFFFF;
/// why not 32768: three buffers live on the stack of the thread loading the game, which is small
const max_path_units = 4096;

/// Text only this DLL holds: "Install to game" tells it apart from another mod's winmm.dll (overlayinstall.zig's
/// loader_marker, the same text).
export const goggles_overlay_loader_marker: [27:0]u8 = "GogglesOfTruthOverlayLoader".*;

/// The overlay's folder next to the game, its layer manifest, and the layer's name (as in overlayinstall.zig and
/// goggles_overlay_layer.json).
const overlay_folder_name = std.unicode.utf8ToUtf16LeStringLiteral("goggles_overlay");
const layer_manifest_name = std.unicode.utf8ToUtf16LeStringLiteral("goggles_overlay_layer.json");
const layer_name = std.unicode.utf8ToUtf16LeStringLiteral("VK_LAYER_GOGGLES_overlay");

/// Every function Windows' winmm.dll exports by name (Windows 11; the set has not changed in years). Ordinal 2, its
/// only nameless export, is an old alias no program imports by number.
const forwarded_function_names = [_][:0]const u8{
    "CloseDriver",               "DefDriverProc",              "DriverCallback",               "DrvGetModuleHandle",
    "GetDriverModuleHandle",     "OpenDriver",                 "PlaySound",                    "PlaySoundA",
    "PlaySoundW",                "SendDriverMessage",          "WOWAppExit",                   "auxGetDevCapsA",
    "auxGetDevCapsW",            "auxGetNumDevs",              "auxGetVolume",                 "auxOutMessage",
    "auxSetVolume",              "joyConfigChanged",           "joyGetDevCapsA",               "joyGetDevCapsW",
    "joyGetNumDevs",             "joyGetPos",                  "joyGetPosEx",                  "joyGetThreshold",
    "joyReleaseCapture",         "joySetCapture",              "joySetThreshold",              "mciDriverNotify",
    "mciDriverYield",            "mciExecute",                 "mciFreeCommandResource",       "mciGetCreatorTask",
    "mciGetDeviceIDA",           "mciGetDeviceIDFromElementIDA", "mciGetDeviceIDFromElementIDW", "mciGetDeviceIDW",
    "mciGetDriverData",          "mciGetErrorStringA",         "mciGetErrorStringW",           "mciGetYieldProc",
    "mciLoadCommandResource",    "mciSendCommandA",            "mciSendCommandW",              "mciSendStringA",
    "mciSendStringW",            "mciSetDriverData",           "mciSetYieldProc",              "midiConnect",
    "midiDisconnect",            "midiInAddBuffer",            "midiInClose",                  "midiInGetDevCapsA",
    "midiInGetDevCapsW",         "midiInGetErrorTextA",        "midiInGetErrorTextW",          "midiInGetID",
    "midiInGetNumDevs",          "midiInMessage",              "midiInOpen",                   "midiInPrepareHeader",
    "midiInReset",               "midiInStart",                "midiInStop",                   "midiInUnprepareHeader",
    "midiOutCacheDrumPatches",   "midiOutCachePatches",        "midiOutClose",                 "midiOutGetDevCapsA",
    "midiOutGetDevCapsW",        "midiOutGetErrorTextA",       "midiOutGetErrorTextW",         "midiOutGetID",
    "midiOutGetNumDevs",         "midiOutGetVolume",           "midiOutLongMsg",               "midiOutMessage",
    "midiOutOpen",               "midiOutPrepareHeader",       "midiOutReset",                 "midiOutSetVolume",
    "midiOutShortMsg",           "midiOutUnprepareHeader",     "midiStreamClose",              "midiStreamOpen",
    "midiStreamOut",             "midiStreamPause",            "midiStreamPosition",           "midiStreamProperty",
    "midiStreamRestart",         "midiStreamStop",             "mixerClose",                   "mixerGetControlDetailsA",
    "mixerGetControlDetailsW",   "mixerGetDevCapsA",           "mixerGetDevCapsW",             "mixerGetID",
    "mixerGetLineControlsA",     "mixerGetLineControlsW",      "mixerGetLineInfoA",            "mixerGetLineInfoW",
    "mixerGetNumDevs",           "mixerMessage",               "mixerOpen",                    "mixerSetControlDetails",
    "mmDrvInstall",              "mmGetCurrentTask",           "mmTaskBlock",                  "mmTaskCreate",
    "mmTaskSignal",              "mmTaskYield",                "mmioAdvance",                  "mmioAscend",
    "mmioClose",                 "mmioCreateChunk",            "mmioDescend",                  "mmioFlush",
    "mmioGetInfo",               "mmioInstallIOProcA",         "mmioInstallIOProcW",           "mmioOpenA",
    "mmioOpenW",                 "mmioRead",                   "mmioRenameA",                  "mmioRenameW",
    "mmioSeek",                  "mmioSendMessage",            "mmioSetBuffer",                "mmioSetInfo",
    "mmioStringToFOURCCA",       "mmioStringToFOURCCW",        "mmioWrite",                    "mmsystemGetVersion",
    "sndPlaySoundA",             "sndPlaySoundW",              "timeBeginPeriod",              "timeEndPeriod",
    "timeGetDevCaps",            "timeGetSystemTime",          "timeGetTime",                  "timeKillEvent",
    "timeSetEvent",              "waveInAddBuffer",            "waveInClose",                  "waveInGetDevCapsA",
    "waveInGetDevCapsW",         "waveInGetErrorTextA",        "waveInGetErrorTextW",          "waveInGetID",
    "waveInGetNumDevs",          "waveInGetPosition",          "waveInMessage",                "waveInOpen",
    "waveInPrepareHeader",       "waveInReset",                "waveInStart",                  "waveInStop",
    "waveInUnprepareHeader",     "waveOutBreakLoop",           "waveOutClose",                 "waveOutGetDevCapsA",
    "waveOutGetDevCapsW",        "waveOutGetErrorTextA",       "waveOutGetErrorTextW",         "waveOutGetID",
    "waveOutGetNumDevs",         "waveOutGetPitch",            "waveOutGetPlaybackRate",       "waveOutGetPosition",
    "waveOutGetVolume",          "waveOutMessage",             "waveOutOpen",                  "waveOutPause",
    "waveOutPrepareHeader",      "waveOutReset",               "waveOutRestart",               "waveOutSetPitch",
    "waveOutSetPlaybackRate",    "waveOutSetVolume",           "waveOutUnprepareHeader",       "waveOutWrite",
};

/// Where each forwarded function is in Windows' winmm.dll (index: `forwarded_function_names`), filled in by
/// DllMain before the game can call any of them. The stubs below jump through it by this symbol's name.
export var goggles_winmm_forwarded_function_addresses: [forwarded_function_names.len]usize = @splat(0);

/// A function named `forwarded_function_names[index]` that jumps to Windows' function of that name, keeping every
/// register and the stack as the caller left them (so any signature works).
fn ForwardingStub(comptime index: usize) type {
    return struct {
        fn jumpToWindowsFunction() callconv(.naked) noreturn {
            asm volatile (std.fmt.comptimePrint("jmpq *goggles_winmm_forwarded_function_addresses+{d}(%rip)", .{index * @sizeOf(usize)}));
        }
    };
}

comptime {
    for (forwarded_function_names, 0..) |name, index| {
        @export(&ForwardingStub(index).jumpToWindowsFunction, .{ .name = name });
    }
}

pub fn DllMain(this_library: HMODULE, reason: DWORD, reserved: ?*anyopaque) callconv(.winapi) BOOL {
    _ = reserved;
    if (reason != process_attach) return .TRUE;
    // why fail the load: without Windows' winmm.dll every forwarded call would jump to address 0
    if (!loadWindowsFunctions()) return .FALSE;
    enableOverlayLayer(this_library);
    return .TRUE;
}

/// Loads Windows' own winmm.dll from System32 (never this file again) and finds each forwarded function.
fn loadWindowsFunctions() bool {
    var path: [max_path_units]WCHAR = undefined;
    const folder_length = GetSystemDirectoryW(&path, max_path_units);
    const file_name = std.unicode.utf8ToUtf16LeStringLiteral("\\winmm.dll");
    if (folder_length == 0 or folder_length + file_name.len + 1 > max_path_units) return false;
    @memcpy(path[folder_length..][0..file_name.len], file_name);
    path[folder_length + file_name.len] = 0;
    const windows_winmm = LoadLibraryW(@ptrCast(&path)) orelse return false;
    for (forwarded_function_names, 0..) |name, index| {
        // a function this Windows doesn't have stays 0: only a program calling it would notice
        goggles_winmm_forwarded_function_addresses[index] = if (GetProcAddress(windows_winmm, name.ptr)) |address| @intFromPtr(address) else 0;
    }
    return true;
}

/// When <folder of this DLL>\goggles_overlay\goggles_overlay_layer.json exists: adds that folder to
/// VK_ADD_LAYER_PATH and the overlay's layer to VK_INSTANCE_LAYERS (each kept with what was already there).
/// Not when VK_INSTANCE_LAYERS names the layer already: the randomizer's Launch Game asked for it with a Longshot
/// Nightly profile's own copy (overlayinstall.zig says why), and the layer must be loaded once.
fn enableOverlayLayer(this_library: HMODULE) void {
    if (environmentListHolds(std.unicode.utf8ToUtf16LeStringLiteral("VK_INSTANCE_LAYERS"), layer_name)) return;
    var overlay_folder: [max_path_units]WCHAR = undefined;
    const module_length = GetModuleFileNameW(this_library, &overlay_folder, max_path_units);
    if (module_length == 0 or module_length >= max_path_units) return;
    // the folder of this DLL: up to its last separator
    var folder_length: usize = module_length;
    while (folder_length > 0 and overlay_folder[folder_length - 1] != '\\' and overlay_folder[folder_length - 1] != '/') folder_length -= 1;
    var overlay_folder_length = folder_length;
    if (!appendUtf16(&overlay_folder, &overlay_folder_length, overlay_folder_name)) return;

    var manifest_path: [max_path_units]WCHAR = undefined;
    var manifest_length: usize = 0;
    if (!appendUtf16(&manifest_path, &manifest_length, overlay_folder[0..overlay_folder_length])) return;
    if (!appendUtf16(&manifest_path, &manifest_length, std.unicode.utf8ToUtf16LeStringLiteral("\\"))) return;
    if (!appendUtf16(&manifest_path, &manifest_length, layer_manifest_name)) return;
    manifest_path[manifest_length] = 0;
    if (GetFileAttributesW(@ptrCast(&manifest_path)) == invalid_file_attributes) return;

    // Windows separates several entries of both variables with ';'
    addToEnvironmentList(std.unicode.utf8ToUtf16LeStringLiteral("VK_ADD_LAYER_PATH"), overlay_folder[0..overlay_folder_length]);
    addToEnvironmentList(std.unicode.utf8ToUtf16LeStringLiteral("VK_INSTANCE_LAYERS"), layer_name);
}

/// True when environment variable `name`, a list with ";" between its entries, has `entry` (exactly, case kept).
fn environmentListHolds(name: [*:0]const WCHAR, entry: []const WCHAR) bool {
    var value: [max_path_units]WCHAR = undefined;
    const value_length: usize = GetEnvironmentVariableW(name, &value, max_path_units);
    if (value_length == 0 or value_length >= max_path_units) return false;
    var listed_entries = std.mem.splitScalar(WCHAR, value[0..value_length], ';');
    while (listed_entries.next()) |listed| {
        if (std.mem.eql(WCHAR, listed, entry)) return true;
    }
    return false;
}

/// Sets environment variable `name` to `entry`, after what it held already (";" between them).
fn addToEnvironmentList(name: [*:0]const WCHAR, entry: []const WCHAR) void {
    var value: [max_path_units]WCHAR = undefined;
    var value_length: usize = GetEnvironmentVariableW(name, &value, max_path_units);
    if (value_length >= max_path_units) value_length = 0;
    if (value_length > 0 and !appendUtf16(&value, &value_length, std.unicode.utf8ToUtf16LeStringLiteral(";"))) return;
    if (!appendUtf16(&value, &value_length, entry)) return;
    value[value_length] = 0;
    _ = SetEnvironmentVariableW(name, @ptrCast(&value));
}

/// Appends `text` to `buffer` at `length.*`, leaving room for a closing 0; false when it doesn't fit.
fn appendUtf16(buffer: *[max_path_units]WCHAR, length: *usize, text: []const WCHAR) bool {
    if (length.* + text.len + 1 > buffer.len) return false;
    @memcpy(buffer[length.*..][0..text.len], text);
    length.* += text.len;
    return true;
}
