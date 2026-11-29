//! The error log: every error the window reports (core/error_context.zig) is added to
//! logs/goggles_error_log.txt next to the program, one entry per error, oldest first. A player attaches that file to
//! a bug report, like a crash report (core/crashlog.zig, crash_logs/: one file per crash, with its stack trace).
//!
//! An entry is one line, then the error's detail (if any) indented under it:
//!
//!     [2026-11-29 14:03:12 UTC] 0.8.6 | Seed generation | GameFiles | ui/App.zig:1516
//!         The romfs folder has no Pack/ZsDic.pack.zs.
//!
//! Writing it is best-effort: a log that can't be written (a read-only folder, a full disk) is skipped, and the
//! error the player is being told about is still shown.

const std = @import("std");
const string = @import("string");
const version = @import("../version.zig");
const crashlog = @import("crashlog.zig");
const ErrorContext = @import("error_context.zig").ErrorContext;
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const folder_name = "logs";
pub const file_name = "goggles_error_log.txt";

/// `<app_folder>/logs/goggles_error_log.txt`.
pub fn logFilePath(allocator: Allocator, app_folder: []const u8) Allocator.Error!string.String {
    return string.String.fmt(allocator, "{s}{c}{s}{c}{s}", .{ app_folder, std.fs.path.sep, folder_name, std.fs.path.sep, file_name });
}

/// The log's entry for `context`, made at `stamp` (see the file's comment for its form).
pub fn formatLogEntry(allocator: Allocator, stamp: crashlog.DateTime, context: ErrorContext) Allocator.Error!string.String {
    var entry = string.String.init(allocator);
    errdefer entry.deinit();
    try entry.appendFmt("[{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} UTC] {s} | {s} | {s} | {s}:{d}\n", .{
        stamp.year,        stamp.month,     stamp.day, stamp.hour, stamp.minute, stamp.second,
        version.version,   context.component, @errorName(context.err), context.file, context.line,
    });
    // every line of the detail indented, so an entry's end is where the next unindented line starts
    var detail_lines = std.mem.splitScalar(u8, context.detail, '\n');
    while (detail_lines.next()) |raw_line| {
        const detail_line = std.mem.trimEnd(u8, raw_line, " \t\r");
        if (detail_line.len == 0) continue;
        try entry.appendFmt("    {s}\n", .{detail_line});
    }
    return entry;
}

/// Adds `context` to the log in `app_folder` (the logs folder is made if it isn't there). True when it was written;
/// false when it couldn't be (nothing else happens then: the caller still shows the error).
pub fn appendEntry(allocator: Allocator, io: Io, app_folder: []const u8, context: ErrorContext) bool {
    const stamp = crashlog.DateTime.fromSeconds(Io.Timestamp.now(io, .real).toSeconds());
    var entry = formatLogEntry(allocator, stamp, context) catch return false;
    defer entry.deinit();
    var folder = string.String.fmt(allocator, "{s}{c}{s}", .{ app_folder, std.fs.path.sep, folder_name }) catch return false;
    defer folder.deinit();
    var path = logFilePath(allocator, app_folder) catch return false;
    defer path.deinit();
    appendToFile(io, folder.slice(), path.slice(), entry.slice()) catch return false;
    return true;
}

/// Adds `text` at the end of the file at `path` (made, with its `folder`, if missing).
fn appendToFile(io: Io, folder: []const u8, path: []const u8, text: []const u8) !void {
    try Io.Dir.cwd().createDirPath(io, folder);
    const file = try Io.Dir.cwd().createFile(io, path, .{ .truncate = false });
    defer file.close(io);
    const end_of_file = try file.length(io);
    try file.writePositionalAll(io, text, end_of_file);
}

test "a log entry names the time, version, component, error and place" {
    const stamp = crashlog.DateTime{ .year = 2026, .month = 11, .day = 29, .hour = 9, .minute = 5, .second = 3 };
    const context = ErrorContext{ .err = error.FileNotFound, .file = "ui/App.zig", .line = 1516, .component = "Seed generation" };
    var entry = try formatLogEntry(std.testing.allocator, stamp, context);
    defer entry.deinit();
    const expected = "[2026-11-29 09:05:03 UTC] " ++ version.version ++ " | Seed generation | FileNotFound | ui/App.zig:1516\n";
    try std.testing.expectEqualStrings(expected, entry.slice());
}

test "a log entry's detail is indented under it, line by line" {
    const stamp = crashlog.DateTime{ .year = 2026, .month = 1, .day = 2, .hour = 3, .minute = 4, .second = 5 };
    const context = (ErrorContext{ .err = error.GenerationFailed, .file = "ui/App.zig", .line = 7, .component = "Seed generation" })
        .withDetail("No way to place the Kokiri Sword.\r\n\nTry another seed. ");
    var entry = try formatLogEntry(std.testing.allocator, stamp, context);
    defer entry.deinit();
    const expected = "[2026-01-02 03:04:05 UTC] " ++ version.version ++ " | Seed generation | GenerationFailed | ui/App.zig:7\n" ++
        "    No way to place the Kokiri Sword.\n" ++
        "    Try another seed.\n";
    try std.testing.expectEqualStrings(expected, entry.slice());
}

test "entries are added to the log, which is made with its folder" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const allocator = std.testing.allocator;
    const app_folder = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(app_folder);
    const io = std.testing.io;
    try std.testing.expect(appendEntry(allocator, io, app_folder, ErrorContext.make(error.AccessDenied, "Settings", @src())));
    try std.testing.expect(appendEntry(allocator, io, app_folder, ErrorContext.make(error.OutOfMemory, "Checklist", @src()).withDetail("checklist.toml")));
    var path = try logFilePath(allocator, app_folder);
    defer path.deinit();
    const text = try Io.Dir.cwd().readFileAlloc(io, path.slice(), allocator, .unlimited);
    defer allocator.free(text);
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, text, "\n"));
    try std.testing.expect(std.mem.indexOf(u8, text, "| Settings | AccessDenied |") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "| Checklist | OutOfMemory |") != null);
    try std.testing.expect(std.mem.endsWith(u8, text, "    checklist.toml\n"));
    // the first entry is still the first: the file was added to, not replaced
    try std.testing.expect(std.mem.indexOf(u8, text, "AccessDenied").? < std.mem.indexOf(u8, text, "OutOfMemory").?);
}

test "a log that can't be written is skipped, not an error" {
    // a file where the logs folder should go: the folder can't be made
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = folder_name, .data = "not a folder" });
    const app_folder = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(app_folder);
    try std.testing.expect(!appendEntry(allocator, io, app_folder, ErrorContext.make(error.FileNotFound, "Settings", @src())));
}
