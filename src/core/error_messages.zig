//! Plain-language explanations of the errors a player can run into, for the window's error box
//! (src/ui/pages/error_box.xml). The raw error name is shown under it too, for bug reports; this is the part a
//! player reads first: what went wrong and what they can try.
//!
//! The errors come from std (FileNotFound, AccessDenied...), from core/fs.zig's short list (NotFound, IoFailed...)
//! and from the engine's own error sets (game/gamefiles.zig, formats/nup.zig, generator/generator.zig...). An error
//! not listed gets a general explanation.

const std = @import("std");

pub const PlainErrorMessage = struct {
    /// what went wrong, in a sentence
    what_happened: []const u8,
    /// what the player can do about it
    what_to_try: []const u8,
};

const out_of_memory = PlainErrorMessage{
    .what_happened = "Your computer ran out of free memory.",
    .what_to_try = "Close other programs (games, browsers, emulators) and try again. If it keeps happening, restart your computer.",
};
const file_missing = PlainErrorMessage{
    .what_happened = "A file or folder the randomizer needs wasn't found.",
    .what_to_try = "Check the game file and output folder on the General Settings tab: choose them again with Browse if they were moved, renamed or deleted.",
};
const access_denied = PlainErrorMessage{
    .what_happened = "The randomizer isn't allowed to read or write a file or folder.",
    .what_to_try = "Close the game, the emulator and any program that may have the file open. Choose an output folder you own (not inside Program Files), or check that your antivirus isn't blocking the randomizer.",
};
const disk_full = PlainErrorMessage{
    .what_happened = "The disk is full.",
    .what_to_try = "Free some space on the drive of the output folder (a seed needs a few hundred MB), or choose an output folder on another drive.",
};
const already_exists = PlainErrorMessage{
    .what_happened = "A file or folder with that name is already there.",
    .what_to_try = "Choose another mod name, or delete or rename the old folder in the output folder, then try again.",
};
const disk_read_failed = PlainErrorMessage{
    .what_happened = "Reading or writing a file failed.",
    .what_to_try = "Try again. If the files are on a USB stick, SD card or network drive, copy them to your computer's own drive first.",
};
const network_failed = PlainErrorMessage{
    .what_happened = "The randomizer couldn't reach the internet.",
    .what_to_try = "Check your internet connection, then try again. A firewall or VPN can also block it.",
};
const game_files_unexpected = PlainErrorMessage{
    .what_happened = "The game files aren't what the randomizer expects.",
    .what_to_try = "Choose your game's own .nup file (or the romfs folder extracted from it) on the General Settings tab. The file may be damaged or from an unsupported version: dump or download it again.",
};
const generation_failed = PlainErrorMessage{
    .what_happened = "The seed couldn't be made with these settings.",
    .what_to_try = "Read the details below. Try another seed number, or loosen some settings (fewer excluded locations, item restrictions or starting items).",
};
const launch_failed = PlainErrorMessage{
    .what_happened = "The game or emulator couldn't be started.",
    .what_to_try = "Check the Longshot and emulator paths on the General Settings tab's Launch Game card, or start the game yourself.",
};
const saves_failed = PlainErrorMessage{
    .what_happened = "The seed's saves couldn't be switched.",
    .what_to_try = "Close the game and the emulator, then try again. Your saves are backed up in save_backups next to the randomizer.",
};
const process_failed = PlainErrorMessage{
    .what_happened = "Another program couldn't be started.",
    .what_to_try = "Try again. If it keeps happening, restart your computer.",
};
// Install to game (the Checklist tab's in-game overlay, platform/overlayinstall.zig)
const overlay_needs_longshot_or_triforce = PlainErrorMessage{
    .what_happened = "The in-game overlay only works with Longshot or Triforce, and the output folder isn't one of their mods folders.",
    .what_to_try = "Choose the Longshot or Triforce mods folder as the output folder (Auto Detect finds it), then press Install to game again.",
};
const overlay_game_not_found = PlainErrorMessage{
    .what_happened = "The game program (longshot.exe, longshot-game.exe or Triforce.exe) wasn't found for this mods folder.",
    .what_to_try = "Build or start the game once in its launcher, then press Install to game again.",
};
const overlay_files_missing = PlainErrorMessage{
    .what_happened = "This copy of the randomizer has no in-game overlay files (the overlay folder next to it).",
    .what_to_try = "Download the randomizer again and keep every file of the zip together.",
};
const overlay_other_winmm = PlainErrorMessage{
    .what_happened = "The game folder already has a winmm.dll from another mod, so the overlay wasn't installed. Nothing was changed.",
    .what_to_try = "If you want the overlay, remove that mod's winmm.dll from the game folder first, then press Install to game again.",
};
const overlay_not_writable = PlainErrorMessage{
    .what_happened = "The overlay's files couldn't be copied into the game folder.",
    .what_to_try = "Close the game (a running game keeps them locked) and press Install to game again.",
};
const overlay_flatpak_unsupported = PlainErrorMessage{
    .what_happened = "This game is installed as a Flatpak. A Flatpak keeps the game in a sealed box that the in-game overlay can't reach, so it wasn't installed.",
    .what_to_try = "Use the game's AppImage or normal download instead of the Flatpak, or use the Checklist tab in this window.",
};
const overlay_system_unsupported = PlainErrorMessage{
    .what_happened = "The in-game overlay only works on Windows and Linux, with Longshot or Triforce.",
    .what_to_try = "Use the Checklist tab in this window instead.",
};
// the overlay's keys (the Checklist tab's key pickers, platform/OverlaySettings.zig)
const overlay_key_opens_longshot_menu = PlainErrorMessage{
    .what_happened = "Insert and Esc open Longshot's own in-game menu, so the overlay can't use them.",
    .what_to_try = "Choose another key, such as F9 or Home.",
};
const overlay_keys_the_same = PlainErrorMessage{
    .what_happened = "The overlay's other key is already that key, and each key can only do one thing.",
    .what_to_try = "Choose a different key, or change the other key first.",
};
const overlay_key_unknown = PlainErrorMessage{
    .what_happened = "That isn't a key the overlay can use.",
    .what_to_try = "Choose one of the keys in the list.",
};

// the Mod Manager (core/mod_manager)
const mod_archive_unsupported = PlainErrorMessage{
    .what_happened = "That file isn't a mod archive the Mod Manager can open.",
    .what_to_try = "Choose the mod's .zip. If the mod came as another kind of archive, unpack it and zip its folder again.",
};
const mod_archive_damaged = PlainErrorMessage{
    .what_happened = "The mod's archive is damaged or packed in a way that can't be read.",
    .what_to_try = "Download the mod again. If it still fails, unpack it with another program and zip its folder again.",
};
const mod_has_no_romfs = PlainErrorMessage{
    .what_happened = "The archive doesn't look like a mod for this game: there is no romfs folder in it.",
    .what_to_try = "Check that the mod is for Ocarina of Time on Switch 2 (Longshot, Triforce). A mod's files are in a folder named romfs.",
};
const mod_has_variants = PlainErrorMessage{
    .what_happened = "The archive holds several versions of the mod to choose from.",
    .what_to_try = "Unpack it, zip only the version you want (the folder with its romfs inside) and install that zip.",
};
const mod_archive_unsafe = PlainErrorMessage{
    .what_happened = "The archive has a file that would be written outside the mod's folder, so it wasn't installed.",
    .what_to_try = "Only install mods from a source you trust. Download the mod again from where it was published.",
};
const mod_already_installed = PlainErrorMessage{
    .what_happened = "This mod is installed already.",
    .what_to_try = "It is in the Mod Manager's list: switch it on there. To install it again, uninstall it first.",
};
const mod_conflicts_unresolved = PlainErrorMessage{
    .what_happened = "Two of your switched-on mods change the same part of a game file, and you haven't chosen which one wins yet.",
    .what_to_try = "On the Mod Manager tab, press Resolve Conflicts and choose a mod for each file, or switch one of the mods off. Then try again.",
};
const mod_merge_needs_game = PlainErrorMessage{
    .what_happened = "Some of your mods change the same files, and merging them needs your game's own files.",
    .what_to_try = "Choose your game (.nup or romfs folder) on the General Settings tab, then press Apply to Game on the Mod Manager tab.",
};
const mod_target_invalid = PlainErrorMessage{
    .what_happened = "The output folder can't hold your mods.",
    .what_to_try = "Choose your game's mods folder as the output folder on the General Settings tab (Auto Detect finds it).",
};

const unknown_error = PlainErrorMessage{
    .what_happened = "Something went wrong.",
    .what_to_try = "Try again. If it keeps happening, report it (GitHub issue or Discord) with the details below and the error log.",
};

/// The explanation the error box shows for `err`.
pub fn plainMessageFor(err: anyerror) PlainErrorMessage {
    return switch (err) {
        error.OutOfMemory, error.SystemResources => out_of_memory,

        error.FileNotFound, error.NotFound, error.NotDir, error.BadPathName, error.NameTooLong => file_missing,

        error.AccessDenied, error.PermissionDenied, error.FileBusy, error.ReadOnlyFileSystem, error.FileLocksUnsupported => access_denied,

        error.NoSpaceLeft, error.DiskQuota, error.FileTooBig => disk_full,

        error.PathAlreadyExists, error.AlreadyExists => already_exists,

        error.IoFailed, error.InputOutput, error.ReadFailed, error.WriteFailed, error.Unexpected => disk_read_failed,

        error.ConnectionRefused,
        error.ConnectionResetByPeer,
        error.ConnectionTimedOut,
        error.NetworkUnreachable,
        error.NetworkDown,
        error.HostUnreachable,
        error.UnknownHostName,
        error.TemporaryNameServerFailure,
        error.NameServerFailure,
        error.TlsFailure,
        error.TlsInitializationFailed,
        error.HttpConnectionClosing,
        error.DownloadFailed,
        => network_failed,

        error.NotAGame,
        error.InvalidPackage,
        error.Damaged,
        error.GameFiles,
        error.InvalidData,
        error.BadMagic,
        error.UnsupportedVersion,
        error.Truncated,
        error.Corrupt,
        error.TocChecksumMismatch,
        error.FileChecksumMismatch,
        error.UnknownCodec,
        error.UnknownFlags,
        error.OutOfBounds,
        error.MissingEntry,
        error.UnknownDictionary,
        => game_files_unexpected,

        error.GenerationFailed => generation_failed,
        error.LaunchFailed => launch_failed,
        error.SaveFailed => saves_failed,
        error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded, error.InvalidExe => process_failed,

        error.NotLongshotOrTriforce => overlay_needs_longshot_or_triforce,
        error.GameProgramNotFound => overlay_game_not_found,
        error.OverlayFilesMissing => overlay_files_missing,
        error.OtherLoaderPresent => overlay_other_winmm,
        error.GameFolderNotWritable => overlay_not_writable,
        error.OverlaySystemUnsupported => overlay_system_unsupported,
        error.OverlayFlatpakUnsupported => overlay_flatpak_unsupported,
        error.OverlayKeyOpensLongshotMenu => overlay_key_opens_longshot_menu,
        error.OverlayKeysTheSame => overlay_keys_the_same,
        error.OverlayKeyUnknown => overlay_key_unknown,

        error.UnsupportedArchive => mod_archive_unsupported,
        error.ArchiveDamaged => mod_archive_damaged,
        error.NoRomfsInArchive => mod_has_no_romfs,
        error.SeveralModVariants => mod_has_variants,
        error.UnsafeArchivePath => mod_archive_unsafe,
        error.ModAlreadyInstalled => mod_already_installed,
        error.UnresolvedModConflicts => mod_conflicts_unresolved,
        error.GameNeededForMerge => mod_merge_needs_game,
        error.InvalidModsFolder => mod_target_invalid,
        error.GameNotOpened => game_files_unexpected,

        else => unknown_error,
    };
}

test "common errors get their own explanation" {
    try std.testing.expectEqualStrings(out_of_memory.what_happened, plainMessageFor(error.OutOfMemory).what_happened);
    try std.testing.expectEqualStrings(file_missing.what_happened, plainMessageFor(error.FileNotFound).what_happened);
    // core/fs.zig's short names mean the same as std's
    try std.testing.expectEqualStrings(file_missing.what_happened, plainMessageFor(error.NotFound).what_happened);
    try std.testing.expectEqualStrings(access_denied.what_happened, plainMessageFor(error.AccessDenied).what_happened);
    try std.testing.expectEqualStrings(access_denied.what_happened, plainMessageFor(error.PermissionDenied).what_happened);
    try std.testing.expectEqualStrings(disk_full.what_happened, plainMessageFor(error.NoSpaceLeft).what_happened);
    try std.testing.expectEqualStrings(network_failed.what_happened, plainMessageFor(error.ConnectionRefused).what_happened);
    try std.testing.expectEqualStrings(network_failed.what_happened, plainMessageFor(error.UnknownHostName).what_happened);
    try std.testing.expectEqualStrings(game_files_unexpected.what_happened, plainMessageFor(error.GameFiles).what_happened);
    try std.testing.expectEqualStrings(game_files_unexpected.what_happened, plainMessageFor(error.NotAGame).what_happened);
    try std.testing.expectEqualStrings(generation_failed.what_happened, plainMessageFor(error.GenerationFailed).what_happened);
    try std.testing.expectEqualStrings(launch_failed.what_happened, plainMessageFor(error.LaunchFailed).what_happened);
}

test "an unknown error still says what to try" {
    const message = plainMessageFor(error.SomethingNobodyExpected);
    try std.testing.expectEqualStrings(unknown_error.what_happened, message.what_happened);
    try std.testing.expect(message.what_to_try.len > 0);
}

/// The error of `ErrorSet` named `name` (code that turned an error into its name, such as
/// settings/usersettings.zig's save, gives it back this way), or null for a name not in the set.
pub fn errorFromName(comptime ErrorSet: type, name: []const u8) ?anyerror {
    const known_names = @typeInfo(ErrorSet).error_set.error_names orelse return null;
    inline for (known_names) |known_name| {
        if (std.mem.eql(u8, known_name, name)) return @field(anyerror, known_name);
    }
    return null;
}

test "an error comes back from its name" {
    const FsError = error{ NotFound, AccessDenied };
    try std.testing.expectEqual(@as(?anyerror, error.AccessDenied), errorFromName(FsError, "AccessDenied"));
    try std.testing.expectEqual(@as(?anyerror, null), errorFromName(FsError, "Nonsense"));
}
