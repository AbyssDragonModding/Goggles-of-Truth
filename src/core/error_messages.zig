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
