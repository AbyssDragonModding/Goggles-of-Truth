//! Hardcore's Death Erases the Save, the part outside the game: putting the save slots of a seed whose run ended back
//! to the start of the run.
//!
//! Why outside the game: the game has no way to delete a save slot from an event or a logic module, and nothing it
//! knows at the moment of death reaches a save slot (0.8.9, in-game: its autosaves and its temporary save are refused
//! during Game Over, and its Game Over save holds the game as it was at the last safety point). What the game does
//! write is the account's option.sav, on the way back to the title screen (one file written after each death). So the
//! Game Over flow (generator/hardcore.zig) adds one to `death_count_flag`, an Int kept in option.sav, and the in-game
//! overlay puts the seed's slots back to the start when an option.sav holds a higher count than the deaths it
//! already handled in this game, then sets the count on disk back to 0. Why back to 0: the game counts from 0 again
//! each time it starts, Longshot writes option.sav again when the game starts, and the game may write its count again
//! after a death; a count left on disk looked like a new death at the next game start (0.8.9, in-game: a game start
//! put the saves back, and the real death after it, counted 1 again, was missed). With the count cleared once
//! handled, a count above 0 on disk is always a death not handled yet (one the overlay wasn't running for, too).
//!
//! Who looks: the in-game overlay in Longshot and Triforce (overlay/OverlayModel.zig, with a message over the game),
//! and the window's Checklist tab for an emulator's mods folder (ui/ChecklistTab.zig, while the window is open), which
//! the overlay can't be put into. Never both for one game: they could copy the same files at the same moment.
//!
//! The start: the new game's first save (start items already given), kept as the account's start snapshot in
//! <seed folder>/hardcore_start_snapshot/<account> once it is the only slot with a save. On a death every slot that
//! holds a save gets the snapshot's progress.sav and caption.sav. Why put back and not delete (0.8.9, in-game): with
//! the files deleted, the title screen still offered the saves it had read, and Continue went back to the menu when
//! it found nothing; with every slot the start, whichever one the game loads is the new run. Why only while it is the
//! only slot: later saves are the run's middle, and a death would put the player back there. An account with no
//! snapshot (the overlay wasn't installed at the first save) gets its slots deleted as before.
//!
//! What is put back (or deleted), only for the seed switched on whose folder has `seed_marker` (written when the
//! seed is made with Death Erases the Save on), and only in save folders whose Per-Seed Saves marker names that seed:
//!   - every slot_NN/progress.sav and slot_NN/caption.sav of the game's save folders (Longshot's save/<account>),
//!   - the same in their working copies, which the game writes while it runs (Longshot's save-work/<account>,
//!     Triforce's save-tx/<account>): left there, Longshot would copy them back when it closes,
//!   - the same in the seed's own stored saves (<seed folder>/saves/<account>).
//! account.sav, option.sav (but for its death count) and the marker stay: they aren't the run's.

const std = @import("std");
const fsmod = @import("../core/fs.zig");
const gamesave = @import("gamesave.zig");
const saves = @import("saves.zig");
const hash = @import("../core/hash.zig");
const Env = @import("Env.zig");
const Allocator = std.mem.Allocator;

/// The file in a seed's folder that says the seed was made with Death Erases the Save.
pub const seed_marker = "hardcore_death_erases_saves.txt";
/// What that file says (for a player who finds it).
pub const seed_marker_text = "This seed was made with Hardcore: Death Erases the Save. When Link dies, Goggles of Truth (the in-game overlay, or the window for an emulator) puts this seed's save slots back to the start of the run.\n";
/// The save flag the Game Over flow sets (the load backstop's, in the slot: it never reaches a slot file written then).
pub const dead_flag = "GogglesOfTruth_Hardcore_SaveIsDead";
/// The account's death count, an Int in option.sav that the Game Over flow adds one to.
pub const death_count_flag = "GogglesOfTruth_Hardcore_DeathCount";
pub const option_file_name = "option.sav";
/// How many deaths were handled (their saves deleted): a number, as text.
pub const handled_deaths_file_name = "goggles_hardcore_deaths_handled.txt";
/// The files of one save slot.
const slot_file_names = [_][]const u8{ gamesave.progress_file_name, "caption.sav" };
/// The game's working copies of its save folders, beside them: Longshot's save-work, Triforce's save-tx.
const working_copy_folder_names = [_][]const u8{ "save-work", "save-tx" };

/// The folder in a seed's folder that keeps the start snapshots, one folder per account in it.
pub const start_snapshot_folder_name = "hardcore_start_snapshot";

/// What one look did.
pub const DeathLook = struct {
    /// slot files deleted (0 when there was no new death; only for an account without a start snapshot)
    deleted_files: usize = 0,
    /// slot files put back to the start snapshot (0 when there was no new death)
    replaced_files: usize = 0,
    /// files that were to be replaced or deleted but couldn't be (they are tried again at the next look: the death
    /// only counts as handled once every slot file is done)
    failed_files: usize = 0,
    /// the accounts whose start snapshot was taken at this look
    snapshots_taken: usize = 0,
};

/// Whether the seed in `seed_folder` was made with Death Erases the Save.
pub fn seedErasesSavesOnDeath(allocator: Allocator, env: *const Env, seed_folder: []const u8) bool {
    const path = fsmod.join(allocator, &.{ seed_folder, seed_marker }) catch return false;
    return env.fs.isFile(path);
}

/// Every folder of seed `seed_folder` that holds its saves: the save folders Per-Seed Saves names it in, their
/// working copies and the seed's stored saves (only the ones that exist). Allocated with `scratch`.
pub fn seedSaveFolders(scratch: Allocator, env: *const Env, target: saves.Target, seed_folder: []const u8) error{OutOfMemory}![]const []const u8 {
    const seed_name = saves.seedName(fsmod.basename(seed_folder));
    var folders: std.ArrayList([]const u8) = .empty;
    for (target.save_dirs) |save_dir| {
        // why the marker check: without it, a save folder of another seed (or of no seed) could be emptied
        const save_owner = saves.owner(scratch, env, save_dir) orelse continue;
        if (!std.mem.eql(u8, saves.seedName(save_owner), seed_name)) continue;
        try folders.append(scratch, save_dir);
        const account = fsmod.basename(save_dir);
        const save_root_parent = fsmod.dirname(fsmod.dirname(save_dir));
        for (working_copy_folder_names) |working_copy_name| {
            const working_copy = try fsmod.join(scratch, &.{ save_root_parent, working_copy_name, account });
            if (env.fs.isDir(working_copy)) try folders.append(scratch, working_copy);
        }
        const stored = try fsmod.join(scratch, &.{ seed_folder, "saves", account });
        if (env.fs.isDir(stored)) try folders.append(scratch, stored);
    }
    return folders.items;
}

/// Follows the death count for one seed in the running game: when it went up, deletes the seed's slots (see the top
/// of the file). Made when the game starts; only the thread that owns it calls `look`.
pub const DeathWatcher = struct {
    /// the highest death count whose saves were put back, in this game (the game counts from 0 again each time it
    /// starts, and its count can be written again after a death was handled)
    deaths_handled: u32 = 0,
    /// the option.sav files' stamps (summed) when they were last read with no death in them, so unchanged files
    /// aren't read again
    last_read_stamps: ?u128 = null,

    /// One look for seed `seed_folder` (switched on) in `target`. `now_nanoseconds`: the wall clock (Io.Timestamp,
    /// .real): a save file is read only once it held still for gamesave.SaveWatcher.quiet_nanoseconds (the game
    /// writes it in pieces). `scratch` holds everything allocated here.
    pub fn look(self: *DeathWatcher, scratch: Allocator, env: *const Env, target: saves.Target, seed_folder: []const u8, now_nanoseconds: i96) error{OutOfMemory}!DeathLook {
        if (!seedErasesSavesOnDeath(scratch, env, seed_folder)) return .{};
        const snapshots_taken = try takeStartSnapshots(scratch, env, target, seed_folder, now_nanoseconds);
        if (snapshots_taken > 0) return .{ .snapshots_taken = snapshots_taken };
        const folders = try seedSaveFolders(scratch, env, target, seed_folder);

        var option_paths: std.ArrayList([]const u8) = .empty;
        var stamps_sum: u128 = 0;
        for (folders) |folder| {
            const option_path = try fsmod.join(scratch, &.{ folder, option_file_name });
            const stamp = env.fs.fileStamp(option_path) orelse continue;
            if (now_nanoseconds - stamp.mtime < gamesave.SaveWatcher.quiet_nanoseconds) return .{};
            try option_paths.append(scratch, option_path);
            stamps_sum +%= @as(u128, @bitCast(@as(i128, stamp.mtime))) +% stamp.size;
        }
        if (option_paths.items.len == 0) return .{};
        if (self.last_read_stamps) |seen| if (seen == stamps_sum) return .{};

        const deaths = try countDeaths(scratch, env, option_paths.items);
        if (deaths == 0) {
            self.last_read_stamps = stamps_sum;
            return .{};
        }
        var result: DeathLook = .{};
        if (deaths > self.deaths_handled) {
            result = try putSlotsBackToStart(scratch, env, folders, seed_folder);
            // why only then: with a slot file left (the game had it open), the next look must do it too
            if (result.failed_files > 0) return result;
            self.deaths_handled = deaths;
        }
        // why back to 0: Longshot writes option.sav again when the game starts, and the game may write its count
        // again after a death; a count left on disk would look like a new death then (0.8.9, in-game: a game
        // start put a new run's saves back, and the real death after it was missed). So a count above 0 on disk is
        // always a death not handled yet. (Not read again until the files change: they just did.)
        try clearDeathCounts(scratch, env, option_paths.items);
        return result;
    }
};

/// Sets the death count of every option.sav in `option_paths` that has one above 0 back to 0. A file that can't be
/// written now is left (the next look tries again: its count still reads above 0).
fn clearDeathCounts(scratch: Allocator, env: *const Env, option_paths: []const []const u8) error{OutOfMemory}!void {
    for (option_paths) |option_path| {
        const option_bytes = env.fs.readAll(scratch, option_path) catch continue;
        var option_save = gamesave.GameSave.parse(scratch, option_bytes) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NotAGameSave => continue,
        };
        defer option_save.deinit(scratch);
        if ((option_save.number(death_count_flag) orelse 0) == 0) continue;
        if (!gamesave.GameSave.setNumberInPlace(option_bytes, death_count_flag, 0)) continue;
        env.fs.writeAll(option_path, option_bytes) catch continue;
    }
}

/// The highest death count among the option.sav files `option_paths` (0 without one).
fn countDeaths(scratch: Allocator, env: *const Env, option_paths: []const []const u8) error{OutOfMemory}!u32 {
    var deaths: u32 = 0;
    for (option_paths) |option_path| {
        const option_bytes = env.fs.readAll(scratch, option_path) catch continue;
        var option_save = gamesave.GameSave.parse(scratch, option_bytes) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NotAGameSave => continue,
        };
        defer option_save.deinit(scratch);
        deaths = @max(deaths, option_save.number(death_count_flag) orelse 0);
    }
    return deaths;
}

/// Puts every slot of seed `seed_folder` back to its start snapshot (see the top of the file).
pub fn putSeedSlotsBackToStart(scratch: Allocator, env: *const Env, target: saves.Target, seed_folder: []const u8) error{OutOfMemory}!DeathLook {
    return putSlotsBackToStart(scratch, env, try seedSaveFolders(scratch, env, target, seed_folder), seed_folder);
}

/// The start snapshot folder of `account` (a save folder's name) in seed `seed_folder`.
fn startSnapshotFolder(scratch: Allocator, seed_folder: []const u8, account: []const u8) error{OutOfMemory}![]const u8 {
    return fsmod.join(scratch, &.{ seed_folder, start_snapshot_folder_name, account });
}

/// Takes the start snapshot of every account of seed `seed_folder` that has none yet and whose live save folders
/// (the game's save folder and its working copies, not the seed's stored saves) hold exactly one slot: the new
/// game's first save. Its newest copy is taken once it held still. Returns how many snapshots were taken.
fn takeStartSnapshots(scratch: Allocator, env: *const Env, target: saves.Target, seed_folder: []const u8, now_nanoseconds: i96) error{OutOfMemory}!usize {
    const seed_name = saves.seedName(fsmod.basename(seed_folder));
    var snapshots_taken: usize = 0;
    for (target.save_dirs) |save_dir| {
        const save_owner = saves.owner(scratch, env, save_dir) orelse continue;
        if (!std.mem.eql(u8, saves.seedName(save_owner), seed_name)) continue;
        const account = fsmod.basename(save_dir);
        const snapshot_folder = try startSnapshotFolder(scratch, seed_folder, account);
        if (env.fs.isFile(try fsmod.join(scratch, &.{ snapshot_folder, gamesave.progress_file_name }))) continue;

        var live_folders: std.ArrayList([]const u8) = .empty;
        try live_folders.append(scratch, save_dir);
        const save_root_parent = fsmod.dirname(fsmod.dirname(save_dir));
        for (working_copy_folder_names) |working_copy_name| {
            const working_copy = try fsmod.join(scratch, &.{ save_root_parent, working_copy_name, account });
            if (env.fs.isDir(working_copy)) try live_folders.append(scratch, working_copy);
        }
        // the one slot holding a save, and the folder with its newest copy
        var only_slot_name: ?[]const u8 = null;
        var more_than_one_slot = false;
        var newest_copy_folder: []const u8 = save_dir;
        var newest_copy_written: i96 = std.math.minInt(i96);
        for (live_folders.items) |folder| {
            const names = env.fs.listDir(scratch, folder) catch continue;
            for (names) |slot_name| {
                if (!std.mem.startsWith(u8, slot_name, "slot_")) continue;
                const progress_path = try fsmod.join(scratch, &.{ folder, slot_name, gamesave.progress_file_name });
                const stamp = env.fs.fileStamp(progress_path) orelse continue;
                if (only_slot_name) |seen_slot_name| {
                    if (!std.mem.eql(u8, seen_slot_name, slot_name)) more_than_one_slot = true;
                } else {
                    only_slot_name = slot_name;
                }
                // why >=: the working copies come after the save folder, and the game writes them first, so a
                // tie goes to them
                if (stamp.mtime >= newest_copy_written) {
                    newest_copy_written = stamp.mtime;
                    newest_copy_folder = folder;
                }
            }
        }
        // why not with more than one: the run is past its start (or the overlay came late), and a later save would
        // put a death back to the middle of the run
        if (more_than_one_slot) continue;
        const slot_name = only_slot_name orelse continue;
        if (now_nanoseconds - newest_copy_written < gamesave.SaveWatcher.quiet_nanoseconds) continue;
        env.fs.makePath(snapshot_folder) catch continue;
        // why caption.sav first: progress.sav is what says the snapshot is there
        var copied_all = true;
        var file_index: usize = slot_file_names.len;
        while (file_index > 0) {
            file_index -= 1;
            const file_name = slot_file_names[file_index];
            const source = try fsmod.join(scratch, &.{ newest_copy_folder, slot_name, file_name });
            if (!env.fs.isFile(source)) continue;
            env.fs.copyFile(source, try fsmod.join(scratch, &.{ snapshot_folder, file_name })) catch {
                copied_all = false;
                break;
            };
        }
        if (copied_all and env.fs.isFile(try fsmod.join(scratch, &.{ snapshot_folder, gamesave.progress_file_name }))) snapshots_taken += 1;
    }
    return snapshots_taken;
}

/// Puts every slot holding a save in `folders` back to its account's start snapshot in `seed_folder`; an account
/// without one gets its slots deleted (as before snapshots). Empty slots stay empty.
fn putSlotsBackToStart(scratch: Allocator, env: *const Env, folders: []const []const u8, seed_folder: []const u8) error{OutOfMemory}!DeathLook {
    var result: DeathLook = .{};
    for (folders) |folder| {
        const snapshot_folder = try startSnapshotFolder(scratch, seed_folder, fsmod.basename(folder));
        const has_snapshot = env.fs.isFile(try fsmod.join(scratch, &.{ snapshot_folder, gamesave.progress_file_name }));
        const names = env.fs.listDir(scratch, folder) catch continue;
        for (names) |slot_name| {
            if (!std.mem.startsWith(u8, slot_name, "slot_")) continue;
            const slot_has_save = env.fs.exists(try fsmod.join(scratch, &.{ folder, slot_name, gamesave.progress_file_name }));
            for (slot_file_names) |file_name| {
                const path = try fsmod.join(scratch, &.{ folder, slot_name, file_name });
                const snapshot_file = try fsmod.join(scratch, &.{ snapshot_folder, file_name });
                if (has_snapshot and slot_has_save and env.fs.isFile(snapshot_file)) {
                    if (env.fs.copyFile(snapshot_file, path)) |_| {
                        result.replaced_files += 1;
                    } else |_| {
                        result.failed_files += 1;
                    }
                    continue;
                }
                if (!env.fs.exists(path)) continue;
                if (env.fs.deleteFile(path)) |_| {
                    result.deleted_files += 1;
                } else |_| {
                    result.failed_files += 1;
                }
            }
        }
    }
    return result;
}

fn writeTestFile(allocator: Allocator, env: *const Env, folder: []const u8, name: []const u8, text: []const u8) !void {
    const path = try fsmod.join(allocator, &.{ folder, name });
    try env.fs.makePath(fsmod.dirname(path));
    try env.fs.writeAll(path, text);
}

test "a death deletes only the seed's own slots, in the save folder, its working copy and the stored copy" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = root };
    const seed = "GogglesOfTruth_HARDDEATH";
    const seed_folder = try fsmod.join(a, &.{ root, "mods", seed });
    const game_saves = try fsmod.join(a, &.{ root, "saves", "save", "0000000000000001" });
    const working_copy = try fsmod.join(a, &.{ root, "saves", "save-work", "0000000000000001" });
    const stored = try fsmod.join(a, &.{ seed_folder, "saves", "0000000000000001" });
    const other_game_saves = try fsmod.join(a, &.{ root, "other", "save", "0000000000000002" });
    for ([_][]const u8{ game_saves, working_copy }) |folder| {
        try writeTestFile(a, &env, folder, saves.marker, seed ++ "\n");
        try writeTestFile(a, &env, folder, "account.sav", "account");
        try writeTestFile(a, &env, folder, "slot_00/progress.sav", "run");
        try writeTestFile(a, &env, folder, "slot_00/caption.sav", "caption");
        try writeTestFile(a, &env, folder, "slot_03/progress.sav", "manual save");
    }
    try writeTestFile(a, &env, stored, "slot_01/progress.sav", "stored run");
    try writeTestFile(a, &env, other_game_saves, saves.marker, "GogglesOfTruth_OTHER\n");
    try writeTestFile(a, &env, other_game_saves, "slot_00/progress.sav", "another seed's run");
    const save_dirs = [_][]const u8{ game_saves, other_game_saves };
    const target = saves.Target{ .kind = .longshot_nightly, .mods = try fsmod.join(a, &.{ root, "mods" }), .save_dirs = &save_dirs };

    const result = try putSeedSlotsBackToStart(a, &env, target, seed_folder);
    try std.testing.expectEqual(@as(usize, 7), result.deleted_files);
    try std.testing.expectEqual(@as(usize, 0), result.failed_files);
    for ([_][]const u8{ game_saves, working_copy }) |folder| {
        try std.testing.expect(!env.fs.exists(try fsmod.join(a, &.{ folder, "slot_00", "progress.sav" })));
        try std.testing.expect(!env.fs.exists(try fsmod.join(a, &.{ folder, "slot_03", "progress.sav" })));
        try std.testing.expect(env.fs.exists(try fsmod.join(a, &.{ folder, "account.sav" })));
        try std.testing.expect(env.fs.exists(try fsmod.join(a, &.{ folder, saves.marker })));
    }
    try std.testing.expect(!env.fs.exists(try fsmod.join(a, &.{ stored, "slot_01", "progress.sav" })));
    try std.testing.expect(env.fs.exists(try fsmod.join(a, &.{ other_game_saves, "slot_00", "progress.sav" })));
}

test "a seed without the marker is never touched" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = root };
    const seed_folder = try fsmod.join(a, &.{ root, "mods", "GogglesOfTruth_NORMAL" });
    try env.fs.makePath(seed_folder);
    try std.testing.expect(!seedErasesSavesOnDeath(a, &env, seed_folder));
    try writeTestFile(a, &env, seed_folder, seed_marker, seed_marker_text);
    try std.testing.expect(seedErasesSavesOnDeath(a, &env, seed_folder));
}

/// An option.sav holding only the death count.
fn optionSaveWithDeaths(allocator: Allocator, deaths: u32) ![]u8 {
    const pairs = [_][2]u32{ .{ 0, 2 }, .{ hash.mm3(death_count_flag), deaths } };
    const data_offset: usize = 0x20 + pairs.len * 8;
    const bytes = try allocator.alloc(u8, data_offset);
    @memset(bytes, 0);
    std.mem.writeInt(u32, bytes[0..4], 0x01020304, .little);
    std.mem.writeInt(u32, bytes[8..12], @intCast(data_offset), .little);
    for (pairs, 0..) |pair, i| {
        std.mem.writeInt(u32, bytes[0x20 + i * 8 ..][0..4], pair[0], .little);
        std.mem.writeInt(u32, bytes[0x20 + i * 8 + 4 ..][0..4], pair[1], .little);
    }
    return bytes;
}

test "the first save is the start snapshot, and a death puts every slot back to it, once per death" {
    // why once per death: the count starts at 0 again each time the game starts, so an earlier game's count, or the
    // same count written again (an option changed), must not put the next run's saves back
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = root };
    const seed = "GogglesOfTruth_HARDDEATH";
    const account = "0000000000000001";
    const seed_folder = try fsmod.join(a, &.{ root, "mods", seed });
    const working_copy = try fsmod.join(a, &.{ root, "saves", "save-work", account });
    const game_saves = try fsmod.join(a, &.{ root, "saves", "save", account });
    try writeTestFile(a, &env, seed_folder, seed_marker, seed_marker_text);
    try writeTestFile(a, &env, game_saves, saves.marker, seed ++ "\n");
    try writeTestFile(a, &env, working_copy, saves.marker, seed ++ "\n");
    const save_dirs = [_][]const u8{game_saves};
    const target = saves.Target{ .kind = .longshot_nightly, .mods = try fsmod.join(a, &.{ root, "mods" }), .save_dirs = &save_dirs };
    const option_path = try fsmod.join(a, &.{ working_copy, option_file_name });
    const second: i96 = std.time.ns_per_s;
    const snapshot_progress = try fsmod.join(a, &.{ seed_folder, start_snapshot_folder_name, account, gamesave.progress_file_name });

    // the new game's first save (an older one in save/, the newest in save-work/): the snapshot takes the newest
    try writeTestFile(a, &env, game_saves, "slot_00/progress.sav", "start, committed");
    try writeTestFile(a, &env, working_copy, "slot_00/caption.sav", "start caption");
    try writeTestFile(a, &env, working_copy, "slot_00/progress.sav", "start");
    const first_save_write = env.fs.fileStamp(try fsmod.join(a, &.{ working_copy, "slot_00", "progress.sav" })).?.mtime;
    var watcher: DeathWatcher = .{};
    // not taken while it may still be being written
    try std.testing.expectEqual(@as(usize, 0), (try watcher.look(a, &env, target, seed_folder, first_save_write)).snapshots_taken);
    try std.testing.expectEqual(@as(usize, 1), (try watcher.look(a, &env, target, seed_folder, first_save_write + 10 * second)).snapshots_taken);
    try std.testing.expectEqualStrings("start", try env.fs.readAll(a, snapshot_progress));

    // the run goes on: more saves, the snapshot stays as it was
    try writeTestFile(a, &env, working_copy, "slot_00/progress.sav", "later");
    try writeTestFile(a, &env, working_copy, "slot_01/progress.sav", "later still");
    try writeTestFile(a, &env, working_copy, "slot_05/progress.sav", "manual save");
    try writeTestFile(a, &env, game_saves, "slot_01/progress.sav", "later still, committed");
    const later_write = env.fs.fileStamp(try fsmod.join(a, &.{ game_saves, "slot_01", "progress.sav" })).?.mtime;
    try std.testing.expectEqual(@as(usize, 0), (try watcher.look(a, &env, target, seed_folder, later_write + 10 * second)).replaced_files);
    try std.testing.expectEqualStrings("start", try env.fs.readAll(a, snapshot_progress));

    // Link died: option.sav written with 1; every slot holding a save is the start again (progress and caption)
    try env.fs.writeAll(option_path, try optionSaveWithDeaths(a, 1));
    const death_write = env.fs.fileStamp(option_path).?.mtime;
    const death = try watcher.look(a, &env, target, seed_folder, death_write + 10 * second);
    // save-work: slots 00, 01, 05 (2 files each); save: slots 00, 01 (2 files each)
    try std.testing.expectEqual(@as(usize, 10), death.replaced_files);
    try std.testing.expectEqual(@as(usize, 0), death.deleted_files);
    for ([_][]const u8{ "slot_00", "slot_01", "slot_05" }) |slot_name| {
        try std.testing.expectEqualStrings("start", try env.fs.readAll(a, try fsmod.join(a, &.{ working_copy, slot_name, "progress.sav" })));
        try std.testing.expectEqualStrings("start caption", try env.fs.readAll(a, try fsmod.join(a, &.{ working_copy, slot_name, "caption.sav" })));
    }
    try std.testing.expectEqualStrings("start", try env.fs.readAll(a, try fsmod.join(a, &.{ game_saves, "slot_01", "progress.sav" })));
    try std.testing.expect(!env.fs.exists(try fsmod.join(a, &.{ working_copy, "slot_02", "progress.sav" })));
    // and the count on disk is 0 again
    try std.testing.expectEqual(@as(u32, 0), try countDeaths(a, &env, &.{option_path}));

    // the next run saves, then option.sav is written again with the same count (an option changed): kept
    try writeTestFile(a, &env, working_copy, "slot_00/progress.sav", "new run");
    try env.fs.writeAll(option_path, try std.mem.concat(a, u8, &.{ try optionSaveWithDeaths(a, 1), "pad" }));
    const option_write = env.fs.fileStamp(option_path).?.mtime;
    try std.testing.expectEqual(@as(usize, 0), (try watcher.look(a, &env, target, seed_folder, option_write + 10 * second)).replaced_files);
    try std.testing.expectEqualStrings("new run", try env.fs.readAll(a, try fsmod.join(a, &.{ working_copy, "slot_00", "progress.sav" })));
    try std.testing.expectEqual(@as(u32, 0), try countDeaths(a, &env, &.{option_path}));

    // the next death in this game
    // (a few bytes longer again: written in the same clock tick as the last write, a same-size file would look
    // unchanged; the game's writes are seconds apart)
    try env.fs.writeAll(option_path, try std.mem.concat(a, u8, &.{ try optionSaveWithDeaths(a, 2), "padpad" }));
    const next_death_write = env.fs.fileStamp(option_path).?.mtime;
    try std.testing.expect((try watcher.look(a, &env, target, seed_folder, next_death_write + 10 * second)).replaced_files > 0);
    try std.testing.expectEqualStrings("start", try env.fs.readAll(a, try fsmod.join(a, &.{ working_copy, "slot_00", "progress.sav" })));
}

test "no start snapshot is taken once the run is past its start" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = root };
    const seed = "GogglesOfTruth_HARDDEATH";
    const account = "0000000000000001";
    const seed_folder = try fsmod.join(a, &.{ root, "mods", seed });
    const working_copy = try fsmod.join(a, &.{ root, "saves", "save-work", account });
    const game_saves = try fsmod.join(a, &.{ root, "saves", "save", account });
    try writeTestFile(a, &env, seed_folder, seed_marker, seed_marker_text);
    try writeTestFile(a, &env, game_saves, saves.marker, seed ++ "\n");
    try writeTestFile(a, &env, working_copy, saves.marker, seed ++ "\n");
    // two slots already (the overlay came late): no snapshot
    try writeTestFile(a, &env, working_copy, "slot_00/progress.sav", "run");
    try writeTestFile(a, &env, game_saves, "slot_03/progress.sav", "manual save");
    const save_dirs = [_][]const u8{game_saves};
    const target = saves.Target{ .kind = .longshot_nightly, .mods = try fsmod.join(a, &.{ root, "mods" }), .save_dirs = &save_dirs };
    const last_write = env.fs.fileStamp(try fsmod.join(a, &.{ game_saves, "slot_03", "progress.sav" })).?.mtime;
    var watcher: DeathWatcher = .{};
    const result = try watcher.look(a, &env, target, seed_folder, last_write + 10 * std.time.ns_per_s);
    try std.testing.expectEqual(@as(usize, 0), result.snapshots_taken);
    try std.testing.expect(!env.fs.exists(try fsmod.join(a, &.{ seed_folder, start_snapshot_folder_name })));
}

test "a death count left on disk at a game start is a death not handled yet, handled once" {
    // why: the count is set back to 0 once handled, so one still on disk is a death the overlay missed (it wasn't
    // running); with the count at 0 after that, the game start's own write of option.sav is no death
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = root };
    const seed = "GogglesOfTruth_HARDDEATH";
    const account = "0000000000000001";
    const seed_folder = try fsmod.join(a, &.{ root, "mods", seed });
    const working_copy = try fsmod.join(a, &.{ root, "saves", "save-work", account });
    const game_saves = try fsmod.join(a, &.{ root, "saves", "save", account });
    try writeTestFile(a, &env, seed_folder, seed_marker, seed_marker_text);
    try writeTestFile(a, &env, seed_folder, start_snapshot_folder_name ++ "/" ++ account ++ "/progress.sav", "start");
    try writeTestFile(a, &env, game_saves, saves.marker, seed ++ "\n");
    try writeTestFile(a, &env, working_copy, saves.marker, seed ++ "\n");
    try writeTestFile(a, &env, working_copy, "slot_00/progress.sav", "run");
    try writeTestFile(a, &env, working_copy, "slot_01/progress.sav", "run, later");
    try writeTestFile(a, &env, working_copy, option_file_name, try optionSaveWithDeaths(a, 1));
    const save_dirs = [_][]const u8{game_saves};
    const target = saves.Target{ .kind = .longshot_nightly, .mods = try fsmod.join(a, &.{ root, "mods" }), .save_dirs = &save_dirs };
    const option_path = try fsmod.join(a, &.{ working_copy, option_file_name });
    const second: i96 = std.time.ns_per_s;
    const write = env.fs.fileStamp(option_path).?.mtime;

    var first_game: DeathWatcher = .{};
    try std.testing.expect((try first_game.look(a, &env, target, seed_folder, write + 10 * second)).replaced_files > 0);
    try std.testing.expectEqualStrings("start", try env.fs.readAll(a, try fsmod.join(a, &.{ working_copy, "slot_01", "progress.sav" })));
    try std.testing.expectEqual(@as(u32, 0), try countDeaths(a, &env, &.{option_path}));

    // the next game start: option.sav written again (count 0 now), a new run's saves: kept
    try writeTestFile(a, &env, working_copy, "slot_01/progress.sav", "new run");
    try env.fs.writeAll(option_path, try std.mem.concat(a, u8, &.{ try optionSaveWithDeaths(a, 0), "pad" }));
    const start_write = env.fs.fileStamp(option_path).?.mtime;
    var next_game: DeathWatcher = .{};
    try std.testing.expectEqual(@as(usize, 0), (try next_game.look(a, &env, target, seed_folder, start_write + 10 * second)).replaced_files);
    try std.testing.expectEqualStrings("new run", try env.fs.readAll(a, try fsmod.join(a, &.{ working_copy, "slot_01", "progress.sav" })));
}

test "an Int is set in place in a save file" {
    const a = std.testing.allocator;
    const bytes = try optionSaveWithDeaths(a, 3);
    defer a.free(bytes);
    try std.testing.expect(gamesave.GameSave.setNumberInPlace(bytes, death_count_flag, 0));
    var parsed = try gamesave.GameSave.parse(a, bytes);
    defer parsed.deinit(a);
    try std.testing.expectEqual(@as(?u32, 0), parsed.number(death_count_flag));
    try std.testing.expect(!gamesave.GameSave.setNumberInPlace(bytes, "NoSuchInt", 1));
}
