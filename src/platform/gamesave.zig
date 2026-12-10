//! Reading the game's own save (slot_NN/progress.sav), for the Checklist tab's Track save. Read only: the save is
//! never written here.
//!
//! The file, as the game writes it (checked against Longshot saves; the same layout as the game's GameDataList):
//!
//!   0x00  u32 magic 0x01020304, u32 format version, u32 offset of the data area (where the table ends)
//!   0x20  the table: (u32 name hash, u32 value) pairs up to the data area. A pair whose hash is 0 starts a section
//!         and its value is the section's type. The name hash is MurmurHash3 (seed 0) of the flag's name, such as
//!         "IsGet.Item_Hookshot" or "DungeonInfo.ForestTemple.SmallKeyNum".
//!         type 0  Bool: the value is the flag (0 or 1)
//!         type 2  Int: the value is the number
//!         type 32 Bool64bitKey: one entry, whose value is the offset of a list of u64 keys that runs to the end of
//!                 the file. The keys are placed objects that are gone from their stage for good: a freestanding
//!                 rupee or item taken (its actor Hash), a Gold Skulltula killed (its actor Hash, and Hash + 2), a
//!                 pot broken, a rock lifted.
//!   other types (arrays, enums, structs, floats...) aren't read.
//!
//! Which save: the save folders of the output folder's target (platform/saves.zig): the one Per-Seed Saves says
//! belongs to the seed (its goggles_of_truth_seed.txt), else any. Of its slot_NN folders, the progress.sav written
//! last: the game writes each autosave to the next slot, so the newest is where the player is now.

const std = @import("std");
const fsmod = @import("../core/fs.zig");
const hash = @import("../core/hash.zig");
const saves = @import("saves.zig");
const Env = @import("Env.zig");
const Allocator = std.mem.Allocator;

pub const progress_file_name = "progress.sav";
const save_magic: u32 = 0x01020304;
const table_start: usize = 0x20;

const SectionType = enum(u32) {
    bool_flag = 0,
    int_number = 2,
    removed_object_keys = 32,
    _,
};

pub const ParseError = error{
    OutOfMemory,
    /// the file isn't a progress.sav this reader understands (too short, another magic, a table past its end)
    NotAGameSave,
};

/// The parts of a progress.sav the Checklist reads.
pub const GameSave = struct {
    /// Bool flags by name hash
    bool_flags: std.AutoHashMapUnmanaged(u32, bool) = .empty,
    /// Int flags by name hash
    int_numbers: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    /// placed objects gone for good (Bool64bitKey keys)
    removed_object_keys: std.AutoHashMapUnmanaged(u64, void) = .empty,

    pub fn deinit(self: *GameSave, allocator: Allocator) void {
        self.bool_flags.deinit(allocator);
        self.int_numbers.deinit(allocator);
        self.removed_object_keys.deinit(allocator);
    }

    /// Reads a progress.sav's bytes. The result holds no pointer into `bytes`.
    pub fn parse(allocator: Allocator, bytes: []const u8) ParseError!GameSave {
        if (bytes.len < table_start) return error.NotAGameSave;
        if (std.mem.readInt(u32, bytes[0..4], .little) != save_magic) return error.NotAGameSave;
        const data_offset = std.mem.readInt(u32, bytes[8..12], .little);
        if (data_offset < table_start or data_offset > bytes.len) return error.NotAGameSave;

        var save = GameSave{};
        errdefer save.deinit(allocator);
        var section: SectionType = @enumFromInt(std.math.maxInt(u32));
        var pair_at: usize = table_start;
        while (pair_at + 8 <= data_offset) : (pair_at += 8) {
            const name_hash = std.mem.readInt(u32, bytes[pair_at..][0..4], .little);
            const value = std.mem.readInt(u32, bytes[pair_at + 4 ..][0..4], .little);
            if (name_hash == 0) {
                section = @enumFromInt(value);
                continue;
            }
            switch (section) {
                .bool_flag => try save.bool_flags.put(allocator, name_hash, value != 0),
                .int_number => try save.int_numbers.put(allocator, name_hash, value),
                .removed_object_keys => {
                    if (value > bytes.len) return error.NotAGameSave;
                    var key_at: usize = value;
                    while (key_at + 8 <= bytes.len) : (key_at += 8) {
                        const key = std.mem.readInt(u64, bytes[key_at..][0..8], .little);
                        if (key != 0) try save.removed_object_keys.put(allocator, key, {});
                    }
                },
                _ => {},
            }
        }
        return save;
    }

    /// The Bool flag `name` (false when the save has no such flag).
    pub fn flag(self: *const GameSave, name: []const u8) bool {
        return self.bool_flags.get(hash.mm3(name)) orelse false;
    }

    /// The Int flag `name`, or null when the save has no such flag.
    pub fn number(self: *const GameSave, name: []const u8) ?u32 {
        return self.int_numbers.get(hash.mm3(name));
    }

    /// Sets the Int flag `name` to `value` in a save file's bytes `bytes`, in place (an Int's value is stored in its
    /// table entry, so the file keeps its size). False when the file has no such Int or isn't a save file.
    pub fn setNumberInPlace(bytes: []u8, name: []const u8, value: u32) bool {
        if (bytes.len < table_start) return false;
        if (std.mem.readInt(u32, bytes[0..4], .little) != save_magic) return false;
        const data_offset = std.mem.readInt(u32, bytes[8..12], .little);
        if (data_offset < table_start or data_offset > bytes.len) return false;
        const wanted_hash = hash.mm3(name);
        var section: SectionType = @enumFromInt(std.math.maxInt(u32));
        var pair_at: usize = table_start;
        while (pair_at + 8 <= data_offset) : (pair_at += 8) {
            const name_hash = std.mem.readInt(u32, bytes[pair_at..][0..4], .little);
            if (name_hash == 0) {
                section = @enumFromInt(std.mem.readInt(u32, bytes[pair_at + 4 ..][0..4], .little));
                continue;
            }
            if (section == .int_number and name_hash == wanted_hash) {
                std.mem.writeInt(u32, bytes[pair_at + 4 ..][0..4], value, .little);
                return true;
            }
        }
        return false;
    }

    /// Is the placed object with actor hash `key` gone for good (taken, killed)?
    pub fn objectRemoved(self: *const GameSave, key: u64) bool {
        return self.removed_object_keys.contains(key);
    }
};

/// Every slot's progress.sav of seed `seed_name` among the save folders of `target` (also ones not written yet).
/// Allocated with `allocator`.
pub fn progressFilePaths(allocator: Allocator, env: *const Env, target: saves.Target, seed_name: []const u8) error{OutOfMemory}![]const []const u8 {
    // Per-Seed Saves names the seed each save folder belongs to; without it any save folder is the seed's
    var owned_dirs: std.ArrayList([]const u8) = .empty;
    for (target.save_dirs) |save_dir| {
        const owner = saves.owner(allocator, env, save_dir) orelse continue;
        if (std.mem.eql(u8, saves.seedName(owner), saves.seedName(seed_name))) try owned_dirs.append(allocator, save_dir);
    }
    const dirs = if (owned_dirs.items.len > 0) owned_dirs.items else target.save_dirs;
    var paths: std.ArrayList([]const u8) = .empty;
    for (dirs) |save_dir| {
        const names = env.fs.listDir(allocator, save_dir) catch continue;
        for (names) |slot_name| {
            if (!std.mem.startsWith(u8, slot_name, "slot_")) continue;
            try paths.append(allocator, try fsmod.join(allocator, &.{ save_dir, slot_name, progress_file_name }));
        }
    }
    return paths.items;
}

// ------------------------------------------------------------------------------------------------ Track save

/// A save the game wrote since the watcher last read it, whole and parsed.
pub const WrittenSave = struct {
    path: []const u8,
    save: GameSave,
};

/// What one look at the game's saves found (allocated with the look's allocator).
pub const SaveLook = struct {
    /// the saves written since the last look, read whole: each is to be applied (Track save only ever adds marks,
    /// so the order doesn't matter)
    written_saves: []WrittenSave,
    /// the folder ("slot_02") of the progress.sav written last, for the status line; null when the game hasn't
    /// saved this seed yet
    newest_slot_name: ?[]const u8,
    /// a progress.sav that stopped changing but isn't a save this reader understands (null when none). It is read
    /// again only when the game writes it again, so it's reported once per write.
    unreadable_path: ?[]const u8,
};

/// Follows the game's saves for Track save (the window's Checklist tab and the in-game overlay both use it).
///
/// Why every slot and not only "the newest file": Longshot copies whole save folders at once (its working copy
/// save-work into save, Per-Seed Saves swapping a seed's slots in), slot_00 to slot_NN in that order, so the file
/// with the newest time is often not the slot the game saved to. Following only that file stuck Track save on an
/// old slot until the game happened to write it again: "the tracker stops tracking after a bit". Every slot that
/// changed is read instead (all of them are this seed's saves).
///
/// Why a save must hold still before it's read: the game (or Longshot's copy) writes a progress.sav in pieces. A read
/// in the middle can still parse (the removed-object list just ends early), and when the last piece lands within
/// the same tick of the file system's clock the file's time doesn't change again, so a half save was kept until
/// the next save. A save is read once nothing was written to it for `quiet_nanoseconds` (each piece written moves
/// its time), and is taken only when it still has the same time and size after the read. A file whose time is
/// ahead of this computer's clock (a network drive) is read once it was the same at two looks instead.
pub const SaveWatcher = struct {
    gpa: Allocator,
    /// each progress.sav seen (path owned, in `gpa`): its stamp at the last look and the stamp it had when last read
    files: std.StringHashMapUnmanaged(FileState) = .empty,

    /// A save not written for this long is whole: the game writes one in a few milliseconds.
    pub const quiet_nanoseconds: i96 = 750 * std.time.ns_per_ms;

    const FileState = struct {
        seen: fsmod.FileStamp,
        read: ?fsmod.FileStamp = null,
    };

    pub fn init(gpa: Allocator) SaveWatcher {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *SaveWatcher) void {
        self.forgetPaths();
        self.files.deinit(self.gpa);
    }

    /// Every save is read again at the next look (another seed, Track save switched on, the checklist read again
    /// from checklist.toml).
    pub fn forget(self: *SaveWatcher) void {
        self.forgetPaths();
        self.files.clearRetainingCapacity();
    }

    fn forgetPaths(self: *SaveWatcher) void {
        var paths = self.files.keyIterator();
        while (paths.next()) |path| self.gpa.free(path.*);
    }

    /// One look at seed `seed_name`'s saves in `target`. `now_nanoseconds`: the wall clock (Io.Timestamp, .real).
    /// The result lives in `scratch`.
    pub fn look(self: *SaveWatcher, scratch: Allocator, env: *const Env, target: saves.Target, seed_name: []const u8, now_nanoseconds: i96) error{OutOfMemory}!SaveLook {
        var written_saves: std.ArrayList(WrittenSave) = .empty;
        var newest: ?struct { path: []const u8, mtime: i96 } = null;
        var unreadable_path: ?[]const u8 = null;
        for (try progressFilePaths(scratch, env, target, seed_name)) |path| {
            const stamp = env.fs.fileStamp(path) orelse continue;
            if (newest == null or stamp.mtime > newest.?.mtime) newest = .{ .path = path, .mtime = stamp.mtime };

            const entry = try self.files.getOrPut(self.gpa, path);
            if (!entry.found_existing) {
                entry.key_ptr.* = self.gpa.dupe(u8, path) catch |err| {
                    self.files.removeByPtr(entry.key_ptr);
                    return err;
                };
                entry.value_ptr.* = .{ .seen = stamp };
            }
            const state = entry.value_ptr;
            const time_since_written = now_nanoseconds - stamp.mtime;
            const clock_is_behind = time_since_written < 0;
            const held_still = time_since_written >= quiet_nanoseconds or
                (clock_is_behind and entry.found_existing and state.seen.eql(stamp));
            state.seen = stamp;
            if (state.read) |read_stamp| if (read_stamp.eql(stamp)) continue;
            if (!held_still) continue;

            // the game may have the file open or be writing it right now: the next look tries again
            const bytes = env.fs.readAll(scratch, path) catch continue;
            const stamp_after_read = env.fs.fileStamp(path) orelse continue;
            if (!stamp_after_read.eql(stamp) or bytes.len != stamp.size) continue;
            state.read = stamp;
            const save = GameSave.parse(scratch, bytes) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.NotAGameSave => {
                    unreadable_path = path;
                    continue;
                },
            };
            try written_saves.append(scratch, .{ .path = path, .save = save });
        }
        return .{
            .written_saves = written_saves.items,
            .newest_slot_name = if (newest) |file| fsmod.basename(fsmod.dirname(file.path)) else null,
            .unreadable_path = unreadable_path,
        };
    }
};

// ----------------------------------------------------------------------------------------------------- tests

/// A small progress.sav for tests: Hookshot got (not the Longshot), 7 tokens, and two objects removed (a Kokiri
/// Forest rupee and Gold Skulltula). Allocated with `allocator`.
pub fn testSaveBytes(allocator: Allocator) ![]u8 {
    return testSaveBytesWithFlags(allocator, &.{});
}

/// `testSaveBytes` with the Bool flags `true_flags` set too (a chest's opened flag, a minigame's done flag...).
pub fn testSaveBytesWithFlags(allocator: Allocator, true_flags: []const []const u8) ![]u8 {
    var bytes: std.ArrayList(u8) = .empty;
    errdefer bytes.deinit(allocator);
    var pairs: std.ArrayList([2]u32) = .empty;
    defer pairs.deinit(allocator);
    try pairs.appendSlice(allocator, &.{
        .{ 0, 0 }, // Bool
        .{ hash.mm3("IsGet.Item_Hookshot"), 1 },
        .{ hash.mm3("IsGet.Item_Longshot"), 0 },
    });
    for (true_flags) |flag_name| try pairs.append(allocator, .{ hash.mm3(flag_name), 1 });
    try pairs.appendSlice(allocator, &.{
        .{ 0, 2 }, // Int
        .{ hash.mm3("PouchData.Item_Token_Gold.StockNum"), 7 },
        .{ 0, 32 }, // Bool64bitKey list
        .{ hash.mm3("Bool64bitKeys"), 0 }, // offset, written below
    });
    const data_offset: u32 = @intCast(table_start + pairs.items.len * 8);
    var header: [table_start]u8 = @splat(0);
    std.mem.writeInt(u32, header[0..4], save_magic, .little);
    std.mem.writeInt(u32, header[8..12], data_offset, .little);
    try bytes.appendSlice(allocator, &header);
    for (pairs.items, 0..) |pair, i| {
        var pair_bytes: [8]u8 = undefined;
        std.mem.writeInt(u32, pair_bytes[0..4], pair[0], .little);
        std.mem.writeInt(u32, pair_bytes[4..8], if (i == pairs.items.len - 1) data_offset else pair[1], .little);
        try bytes.appendSlice(allocator, &pair_bytes);
    }
    for ([_]u64{ 6618764049130440222, 17067594426901953848, 0 }) |key| {
        var key_bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &key_bytes, key, .little);
        try bytes.appendSlice(allocator, &key_bytes);
    }
    return bytes.toOwnedSlice(allocator);
}

test "a progress.sav's flags, numbers and removed objects" {
    const allocator = std.testing.allocator;
    const bytes = try testSaveBytes(allocator);
    defer allocator.free(bytes);
    var save = try GameSave.parse(allocator, bytes);
    defer save.deinit(allocator);
    try std.testing.expect(save.flag("IsGet.Item_Hookshot"));
    try std.testing.expect(!save.flag("IsGet.Item_Longshot"));
    try std.testing.expect(!save.flag("IsGet.Item_NotInThisSave"));
    try std.testing.expectEqual(@as(?u32, 7), save.number("PouchData.Item_Token_Gold.StockNum"));
    try std.testing.expect(save.objectRemoved(6618764049130440222));
    try std.testing.expect(save.objectRemoved(17067594426901953848));
    try std.testing.expect(!save.objectRemoved(0));
    try std.testing.expect(!save.objectRemoved(4349272251343787229));
}

/// A test progress.sav that knows whether it was read whole: Int flag "Test.Version" = `version`, then
/// `padding_len` zero bytes, then `version` removed-object keys at the very end of the file (where a half-written
/// file is cut). Allocated with `allocator`.
fn versionedTestSaveBytes(allocator: Allocator, version: u32, padding_len: usize) ![]u8 {
    const pairs = [_][2]u32{
        .{ 0, 2 }, // Int
        .{ hash.mm3("Test.Version"), version },
        .{ 0, 32 }, // Bool64bitKey list: its offset is the data area
        .{ hash.mm3("Bool64bitKeys"), 0 },
    };
    const data_offset: u32 = @intCast(table_start + pairs.len * 8);
    const bytes = try allocator.alloc(u8, data_offset + padding_len + @as(usize, version) * 8);
    @memset(bytes, 0);
    std.mem.writeInt(u32, bytes[0..4], save_magic, .little);
    std.mem.writeInt(u32, bytes[8..12], data_offset, .little);
    for (pairs, 0..) |pair, pair_index| {
        const at = table_start + pair_index * 8;
        std.mem.writeInt(u32, bytes[at..][0..4], pair[0], .little);
        std.mem.writeInt(u32, bytes[at + 4 ..][0..4], if (pair_index == pairs.len - 1) data_offset else pair[1], .little);
    }
    const keys_at = data_offset + padding_len;
    for (0..version) |key_index| std.mem.writeInt(u64, bytes[keys_at + key_index * 8 ..][0..8], key_index + 1, .little);
    return bytes;
}

/// A save folder in a test's temporary folder, for the SaveWatcher tests.
const WatcherTestFolder = struct {
    tmp: std.testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    environ: std.process.Environ.Map,
    env: Env,
    save_dir: []const u8,
    save_dirs: [1][]const u8,

    fn create(self: *WatcherTestFolder) !void {
        self.tmp = std.testing.tmpDir(.{});
        self.arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        const a = self.arena.allocator();
        const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &self.tmp.sub_path });
        self.environ = std.process.Environ.Map.init(a);
        self.env = .{ .environ = &self.environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = root };
        self.save_dir = try fsmod.join(a, &.{ root, "save", "0000000000000001" });
        self.save_dirs = .{self.save_dir};
    }

    fn destroy(self: *WatcherTestFolder) void {
        self.arena.deinit();
        self.tmp.cleanup();
    }

    fn target(self: *const WatcherTestFolder) saves.Target {
        return .{ .kind = .emulator, .mods = self.env.app_dir, .save_dirs = &self.save_dirs };
    }

    fn slotPath(self: *WatcherTestFolder, slot_name: []const u8) ![]const u8 {
        return fsmod.join(self.arena.allocator(), &.{ self.save_dir, slot_name, progress_file_name });
    }

    fn writeSlot(self: *WatcherTestFolder, slot_name: []const u8, bytes: []const u8) !void {
        const a = self.arena.allocator();
        try self.env.fs.makePath(try fsmod.join(a, &.{ self.save_dir, slot_name }));
        try self.env.fs.writeAll(try self.slotPath(slot_name), bytes);
    }
};

test "Track save: a save is read once it holds still, and again only after the game writes it again" {
    var folder: WatcherTestFolder = undefined;
    try folder.create();
    defer folder.destroy();
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const s = scratch.allocator();
    var watcher = SaveWatcher.init(std.testing.allocator);
    defer watcher.deinit();

    // no save yet
    var found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", 0);
    try std.testing.expectEqual(@as(usize, 0), found.written_saves.len);
    try std.testing.expect(found.newest_slot_name == null);

    try folder.writeSlot("slot_00", try testSaveBytes(s));
    // just written: the game may still be writing it; once it was quiet for a moment it is read
    const just_written = folder.env.fs.mtime(try folder.slotPath("slot_00")).?;
    found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", just_written);
    try std.testing.expectEqual(@as(usize, 0), found.written_saves.len);
    try std.testing.expectEqualStrings("slot_00", found.newest_slot_name.?);
    const quiet = just_written + SaveWatcher.quiet_nanoseconds;
    found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", quiet);
    try std.testing.expectEqual(@as(usize, 1), found.written_saves.len);
    try std.testing.expect(found.written_saves[0].save.flag("IsGet.Item_Hookshot"));
    // not written again: not read again
    found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", quiet);
    try std.testing.expectEqual(@as(usize, 0), found.written_saves.len);

    // the game saves again (one more flag: another size)
    try folder.writeSlot("slot_00", try testSaveBytesWithFlags(s, &.{"IsGet.Item_Longshot"}));
    const written_again = folder.env.fs.mtime(try folder.slotPath("slot_00")).?;
    found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", written_again);
    try std.testing.expectEqual(@as(usize, 0), found.written_saves.len);
    found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", written_again + SaveWatcher.quiet_nanoseconds);
    try std.testing.expectEqual(@as(usize, 1), found.written_saves.len);
    try std.testing.expect(found.written_saves[0].save.flag("IsGet.Item_Longshot"));

    // forget: everything is read again at the next look
    watcher.forget();
    found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", written_again + SaveWatcher.quiet_nanoseconds);
    try std.testing.expectEqual(@as(usize, 1), found.written_saves.len);

    // a file system clock ahead of ours: read once it was the same at two looks
    watcher.forget();
    found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", written_again - std.time.ns_per_s);
    try std.testing.expectEqual(@as(usize, 0), found.written_saves.len);
    found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", written_again - std.time.ns_per_s);
    try std.testing.expectEqual(@as(usize, 1), found.written_saves.len);
}

test "Track save: every slot is followed, so a copy of all the slots doesn't hide the one the game saved to" {
    var folder: WatcherTestFolder = undefined;
    try folder.create();
    defer folder.destroy();
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const s = scratch.allocator();
    var watcher = SaveWatcher.init(std.testing.allocator);
    defer watcher.deinit();

    // Longshot copies slot_00 (where the game just saved: the Longshot) and then slot_01 (an older save): slot_01 is
    // the newest file, yet slot_00's Longshot must be seen
    try folder.writeSlot("slot_00", try testSaveBytesWithFlags(s, &.{"IsGet.Item_Longshot"}));
    try folder.writeSlot("slot_01", try testSaveBytes(s));
    const copied = folder.env.fs.mtime(try folder.slotPath("slot_01")).?;
    const found = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", copied + SaveWatcher.quiet_nanoseconds);
    try std.testing.expectEqual(@as(usize, 2), found.written_saves.len);
    var longshot_seen = false;
    for (found.written_saves) |written| longshot_seen = longshot_seen or written.save.flag("IsGet.Item_Longshot");
    try std.testing.expect(longshot_seen);

    // a file that isn't a save is reported, once per write
    try folder.writeSlot("slot_02", "not a save");
    const broken_written = folder.env.fs.mtime(try folder.slotPath("slot_02")).?;
    const broken = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", broken_written + SaveWatcher.quiet_nanoseconds);
    try std.testing.expect(std.mem.endsWith(u8, broken.unreadable_path.?, progress_file_name));
    const broken_again = try watcher.look(s, &folder.env, folder.target(), "GogglesOfTruth_TEST", broken_written + SaveWatcher.quiet_nanoseconds);
    try std.testing.expect(broken_again.unreadable_path == null);
}

/// The game imitated: `bursts` times, rewrites slot_00 `rounds_per_burst` times in a row (each time truncated and
/// written in small pieces, with a pause after the first piece, so a half-written save sits there for a moment),
/// then rests long enough for the watcher to read it.
fn rewriteSaveInPieces(path: []const u8, bursts: u32, rounds_per_burst: u32, padding_len: usize, rounds_written: *std.atomic.Value(u32)) void {
    const io = std.testing.io;
    var round: u32 = 1;
    while (round <= bursts * rounds_per_burst) : (round += 1) {
        defer rounds_written.store(round, .release);
        const bytes = versionedTestSaveBytes(std.heap.page_allocator, round, padding_len) catch return;
        defer std.heap.page_allocator.free(bytes);
        {
            const file = std.Io.Dir.cwd().createFile(io, path, .{ .truncate = true }) catch continue;
            defer file.close(io);
            var written_len: usize = 0;
            while (written_len < bytes.len) {
                const piece_end = @min(bytes.len, written_len + 4096);
                file.writePositionalAll(io, bytes[written_len..piece_end], written_len) catch break;
                if (written_len == 0) io.sleep(.fromMilliseconds(2), .awake) catch {};
                written_len = piece_end;
            }
        }
        const burst_ended = round % rounds_per_burst == 0;
        const rest_ms: i64 = if (burst_ended) @intCast(@divTrunc(SaveWatcher.quiet_nanoseconds, std.time.ns_per_ms) + 400) else 1;
        io.sleep(.fromMilliseconds(rest_ms), .awake) catch {};
    }
}

test "Track save: a save the game rewrites many times in pieces is never taken half-written, and the last one is read" {
    var folder: WatcherTestFolder = undefined;
    try folder.create();
    defer folder.destroy();
    var watcher = SaveWatcher.init(std.testing.allocator);
    defer watcher.deinit();
    const bursts: u32 = 3;
    const rounds_per_burst: u32 = 40;
    const rounds = bursts * rounds_per_burst;
    try folder.writeSlot("slot_00", "");
    const path = try folder.slotPath("slot_00");

    var rounds_written = std.atomic.Value(u32).init(0);
    const game = try std.Thread.spawn(.{}, rewriteSaveInPieces, .{ path, bursts, rounds_per_burst, 64 * 1024, &rounds_written });
    var last_version_read: u32 = 0;
    var whole_saves_read: usize = 0;
    // looks every few milliseconds (far more often than the window or the overlay) until the game is done
    while (rounds_written.load(.acquire) < rounds) {
        var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer scratch.deinit();
        const now = std.Io.Timestamp.now(std.testing.io, .real).nanoseconds;
        const found = try watcher.look(scratch.allocator(), &folder.env, folder.target(), "GogglesOfTruth_TEST", now);
        for (found.written_saves) |written| {
            const version = written.save.number("Test.Version") orelse return error.TestUnexpectedResult;
            // whole: as many keys as its version says (a half-written file is cut in its key list)
            try std.testing.expectEqual(@as(usize, version), written.save.removed_object_keys.count());
            last_version_read = version;
            whole_saves_read += 1;
        }
        std.testing.io.sleep(.fromMilliseconds(3), .awake) catch {};
    }
    game.join();
    // each burst's last save was read while the game rested (the last one included)
    try std.testing.expectEqual(rounds, last_version_read);
    try std.testing.expect(whole_saves_read >= bursts);
}

test "not a save" {
    try std.testing.expectError(error.NotAGameSave, GameSave.parse(std.testing.allocator, "too short"));
    var wrong_magic: [table_start]u8 = @splat(0);
    try std.testing.expectError(error.NotAGameSave, GameSave.parse(std.testing.allocator, &wrong_magic));
}
