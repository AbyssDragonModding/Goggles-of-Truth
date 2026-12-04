//! Longshot (https://git.magicbean.dev/MagicBeanDev/Longshot): find its game builds and their mods folder.
//!
//! Longshot runs the game natively on PC. Its launcher builds the game from your own .nup into a game folder,
//! <builds>/<track>/<version> (Games/Longshot/stable/v3.1.1 in your user folder by default; track: stable, nightly
//! or a pull request), and lists every build in builds.json, in the launcher's home (LongshotLauncher's
//! Core/LauncherHome.cs):
//!     Windows: %LOCALAPPDATA%\LongshotLauncher\builds.json
//!     Linux:   ${XDG_DATA_HOME:-~/.local/share}/longshot/launcher/builds.json
//!     both:    $LONGSHOT_LAUNCHER_HOME/builds.json when that is set
//! (0.7.3 and before looked in ~/.local/share/LongshotLauncher on Linux, which the launcher never uses, and only
//! one folder deep under ~/Games/Longshot: Linux users had to choose the mods folder by hand.)
//! Each entry has "folder", "name", "nup" and "default". The launcher's settings.json next to it has "nup" too.
//!
//! Mods go in the game folder's "mods" folder, one folder per mod with a romfs folder inside: exactly what the
//! randomizer writes. Longshot loads every mod in that folder, sorted by name, and skips a folder whose name starts
//! with ".", "-" or "_". Two seeds at once would mix, so writing a seed there renames the older randomizer seeds to
//! "_<name>" (they stay, only switched off).

const std = @import("std");
const builtin = @import("builtin");
const fsmod = @import("../core/fs.zig");
const Env = @import("Env.zig");
const Allocator = std.mem.Allocator;

pub const mod_prefix = "GogglesOfTruth_";
/// seeds made before the 0.6.0 rename
pub const seed_prefixes = [_][]const u8{ mod_prefix, "OoTR_Remake_" };
pub const off_prefixes = [_][]const u8{ ".", "-", "_" };

pub fn isSeedName(name: []const u8) bool {
    for (seed_prefixes) |p| if (std.mem.startsWith(u8, name, p)) return true;
    return false;
}

pub fn isSwitchedOff(name: []const u8) bool {
    for (off_prefixes) |p| if (std.mem.startsWith(u8, name, p)) return true;
    return false;
}

pub const Build = struct {
    name: []const u8,
    folder: []const u8,
    nup: []const u8 = "",
    default: bool = false,

    pub fn mods(self: Build, allocator: Allocator) error{OutOfMemory}![]const u8 {
        return fsmod.join(allocator, &.{ self.folder, "mods" });
    }
};

/// The launcher's home folders to read, the one it uses first (see the top of this file).
pub fn launcherDirs(allocator: Allocator, env: *const Env) error{OutOfMemory}![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (env.get("LONGSHOT_LAUNCHER_HOME")) |home_override| try out.append(allocator, try allocator.dupe(u8, home_override));
    if (builtin.os.tag == .windows) {
        const local = try env.localAppData(allocator);
        try out.append(allocator, try fsmod.join(allocator, &.{ local, "LongshotLauncher" }));
        return out.items;
    }
    const data = try env.xdgData(allocator);
    const conf = try env.xdgConfig(allocator);
    try out.append(allocator, try fsmod.join(allocator, &.{ data, "longshot", "launcher" }));
    // older guesses, harmless when they don't exist
    try out.append(allocator, try fsmod.join(allocator, &.{ data, "LongshotLauncher" }));
    try out.append(allocator, try fsmod.join(allocator, &.{ conf, "LongshotLauncher" }));
    return out.items;
}

pub fn readJson(allocator: Allocator, env: *const Env, path: []const u8) ?std.json.Value {
    const data = env.fs.readAll(allocator, path) catch return null;
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, allocator, data, .{}) catch return null;
    return parsed;
}

pub fn jsonString(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = obj.get(key) orelse return null;
    return if (v == .string) v.string else null;
}

/// A Longshot game folder: the launcher writes longshot_version.txt there, next to the game.
pub fn isGameFolder(allocator: Allocator, env: *const Env, folder: []const u8) bool {
    if (folder.len == 0) return false;
    const marker = fsmod.join(allocator, &.{ folder, "longshot_version.txt" }) catch return false;
    return env.fs.isFile(marker);
}

/// Natural order of folder names (numbers compared as numbers), as the Python version sorted versions.
fn naturalLess(_: void, a: []const u8, b: []const u8) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len and j < b.len) {
        const ad = std.ascii.isDigit(a[i]);
        const bd = std.ascii.isDigit(b[j]);
        if (ad and bd) {
            var ie = i;
            while (ie < a.len and std.ascii.isDigit(a[ie])) ie += 1;
            var je = j;
            while (je < b.len and std.ascii.isDigit(b[je])) je += 1;
            const an = std.fmt.parseInt(u64, a[i..ie], 10) catch 0;
            const bn = std.fmt.parseInt(u64, b[j..je], 10) catch 0;
            if (an != bn) return an < bn;
            i = ie;
            j = je;
            continue;
        }
        if (a[i] != b[j]) return a[i] < b[j];
        i += 1;
        j += 1;
    }
    return a.len - i < b.len - j;
}

/// Every Longshot game folder found, the launcher's default build first. Allocated with `allocator` (an arena).
pub fn findBuilds(allocator: Allocator, env: *const Env) error{OutOfMemory}![]Build {
    var builds: std.ArrayList(Build) = .empty;
    var scan: std.ArrayList([]const u8) = .empty;
    try scan.append(allocator, try fsmod.join(allocator, &.{ env.home(), "Games", "Longshot" }));

    for (try launcherDirs(allocator, env)) |d| {
        if (readJson(allocator, env, try fsmod.join(allocator, &.{ d, "builds.json" }))) |data| {
            if (data == .object) {
                if (data.object.get("builds")) |list| if (list == .array) for (list.array.items) |e| {
                    if (e != .object) continue;
                    const folder = jsonString(e.object, "folder") orelse continue;
                    const name = jsonString(e.object, "name") orelse fsmod.basename(folder);
                    const default = if (e.object.get("default")) |v| v == .bool and v.bool else false;
                    try addBuild(allocator, env, &builds, .{
                        .name = if (name.len > 0) name else fsmod.basename(folder),
                        .folder = folder,
                        .nup = jsonString(e.object, "nup") orelse "",
                        .default = default,
                    });
                };
            }
        }
        if (readJson(allocator, env, try fsmod.join(allocator, &.{ d, "settings.json" }))) |data| {
            if (data == .object) if (jsonString(data.object, "buildsFolder")) |bf| if (bf.len > 0) try scan.append(allocator, bf);
        }
    }
    // builds the launcher doesn't list (portable, or made with the command line tools), newest version first:
    // <builds>/<track>/<version> as the launcher makes them, and <builds>/<version> as older ones and the builder's
    // --out did
    for (scan.items) |root| {
        for (try sortedFolderNamesNewestFirst(allocator, env, root)) |n| {
            const folder = try fsmod.join(allocator, &.{ root, n });
            if (isGameFolder(allocator, env, folder)) {
                try addBuild(allocator, env, &builds, .{ .name = n, .folder = folder });
                continue;
            }
            for (try sortedFolderNamesNewestFirst(allocator, env, folder)) |version| {
                try addBuild(allocator, env, &builds, .{ .name = version, .folder = try fsmod.join(allocator, &.{ folder, version }) });
            }
        }
    }
    // stable: the launcher's order, default first
    var out: std.ArrayList(Build) = .empty;
    for (builds.items) |b| if (b.default) try out.append(allocator, b);
    for (builds.items) |b| if (!b.default) try out.append(allocator, b);
    return out.items;
}

fn sortedFolderNamesNewestFirst(allocator: Allocator, env: *const Env, root: []const u8) error{OutOfMemory}![][]u8 {
    const names = env.fs.listDir(allocator, root) catch return &.{};
    std.mem.sort([]u8, names, {}, struct {
        fn more(_: void, x: []u8, y: []u8) bool {
            return naturalLess({}, y, x);
        }
    }.more);
    return names;
}

fn addBuild(allocator: Allocator, env: *const Env, builds: *std.ArrayList(Build), b: Build) error{OutOfMemory}!void {
    const key = env.fs.absolute(allocator, b.folder) catch b.folder;
    for (builds.items) |x| {
        const other = env.fs.absolute(allocator, x.folder) catch x.folder;
        if (fsmod.samePath(key, other)) return;
    }
    if (isGameFolder(allocator, env, b.folder)) try builds.append(allocator, b);
}

/// The .nup the launcher was given (its settings.json), if that file still exists, else "".
pub fn launcherNup(allocator: Allocator, env: *const Env) error{OutOfMemory}![]const u8 {
    for (try launcherDirs(allocator, env)) |d| {
        if (readJson(allocator, env, try fsmod.join(allocator, &.{ d, "settings.json" }))) |data| {
            if (data == .object) if (jsonString(data.object, "nup")) |n| if (env.fs.isFile(n)) return n;
        }
    }
    for (try findBuilds(allocator, env)) |b| {
        if (b.nup.len > 0 and env.fs.isFile(b.nup)) return b.nup;
    }
    return "";
}

/// The version in a game folder's longshot_version.txt ("v3.0.0-rc.4"), or "".
pub fn gameVersion(allocator: Allocator, env: *const Env, folder: []const u8) []const u8 {
    const path = fsmod.join(allocator, &.{ folder, "longshot_version.txt" }) catch return "";
    const data = env.fs.readAll(allocator, path) catch return "";
    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "version=")) return std.mem.trim(u8, line["version=".len..], " \t\r");
    }
    return "";
}

/// "v3.0.0-rc.4" as numbers; a release sorts after its own release candidates. Null if unreadable.
const VersionKey = struct {
    major: u64,
    minor: u64,
    patch: u64,
    release: bool,
    pre_name: []const u8,
    pre_number: u64,

    fn less(a: VersionKey, b: VersionKey) bool {
        if (a.major != b.major) return a.major < b.major;
        if (a.minor != b.minor) return a.minor < b.minor;
        if (a.patch != b.patch) return a.patch < b.patch;
        if (a.release != b.release) return !a.release;
        switch (std.ascii.orderIgnoreCase(a.pre_name, b.pre_name)) {
            .lt => return true,
            .gt => return false,
            .eq => {},
        }
        return a.pre_number < b.pre_number;
    }
};

fn versionKey(v: []const u8) ?VersionKey {
    var s = v;
    if (s.len > 0 and s[0] == 'v') s = s[1..];
    var parts: [3]u64 = undefined;
    var rest = s;
    for (&parts, 0..) |*p, i| {
        var end: usize = 0;
        while (end < rest.len and std.ascii.isDigit(rest[end])) end += 1;
        if (end == 0) return null;
        p.* = std.fmt.parseInt(u64, rest[0..end], 10) catch return null;
        rest = rest[end..];
        if (i < 2) {
            if (rest.len == 0 or rest[0] != '.') return null;
            rest = rest[1..];
        }
    }
    var key = VersionKey{ .major = parts[0], .minor = parts[1], .patch = parts[2], .release = true, .pre_name = "", .pre_number = 0 };
    if (rest.len > 1 and rest[0] == '-' and std.ascii.isAlphabetic(rest[1])) {
        var end: usize = 1;
        while (end < rest.len and std.ascii.isAlphabetic(rest[end])) end += 1;
        key.release = false;
        key.pre_name = rest[1..end];
        var num = rest[end..];
        if (num.len > 0 and num[0] == '.') num = num[1..];
        var nend: usize = 0;
        while (nend < num.len and std.ascii.isDigit(num[nend])) nend += 1;
        key.pre_number = if (nend > 0) std.fmt.parseInt(u64, num[0..nend], 10) catch 0 else 0;
    }
    return key;
}

/// True if `path` is a Longshot game folder's mods folder.
pub fn isModsFolder(allocator: Allocator, env: *const Env, path: []const u8) bool {
    if (path.len == 0) return false;
    const abs = env.fs.absolute(allocator, path) catch return false;
    return std.ascii.eqlIgnoreCase(fsmod.basename(abs), "mods") and isGameFolder(allocator, env, fsmod.dirname(abs));
}

/// The launcher's default build if `out` is the mods folder of an older Longshot version, else null. The launcher
/// puts each version in its own folder, so after a Longshot update the saved folder is stale.
pub fn newerBuild(allocator: Allocator, env: *const Env, out: []const u8) error{OutOfMemory}!?Build {
    if (!isModsFolder(allocator, env, out)) return null;
    const builds = try findBuilds(allocator, env);
    if (builds.len == 0 or !builds[0].default) return null;
    const new = builds[0];
    const new_mods = env.fs.absolute(allocator, try new.mods(allocator)) catch return null;
    const out_abs = env.fs.absolute(allocator, out) catch return null;
    if (fsmod.samePath(new_mods, out_abs)) return null;
    const old_v = versionKey(gameVersion(allocator, env, fsmod.dirname(out_abs))) orelse return null;
    const new_v = versionKey(gameVersion(allocator, env, new.folder)) orelse return null;
    return if (VersionKey.less(old_v, new_v)) new else null;
}

/// The manifest file of a Longshot Nightly mod (a "manifest mod"). Nightly builds from December 2026 no longer load a
/// mod folder without one: a bare romfs folder is "an emulator's layout" that must be imported first
/// (`Longshot.exe mod import <folder>`), and the game warns at each start, naming the folder (test report: a switched
/// off test seed that was never played was named). Nightly builds from 2026-12-01 read mod.toml only and call a
/// folder with just a mod.json "an older mod format" (its id unread, the mod off); a folder with both loads in either.
pub const mod_manifest_file = "mod.toml";
/// The manifest of the Nightly builds before 2026-12-01, still written beside mod.toml for players on them.
pub const legacy_mod_manifest_file = "mod.json";
/// Both manifests a mod folder of ours may hold (a folder holding nothing else is empty: mod_manager removes it).
pub const mod_manifest_files = [_][]const u8{ mod_manifest_file, legacy_mod_manifest_file };

/// The longest half of a mod id (owner/name) Longshot accepts (`Longshot.exe mod schema`: "id").
const max_mod_id_half_len = 64;

/// The mod id Longshot's own import gives the folder `mod_name`: "local/" and the name in lower case. Longshot's
/// schema allows only a-z, 0-9 and single ".", "_" or "-" between them in each half, so any other character (a
/// space, the brackets of "<name> (Mod Manager)") becomes "-", runs of them become one, and none starts or ends it.
pub fn modIdOf(allocator: Allocator, mod_name: []const u8) error{OutOfMemory}![]u8 {
    var id_name: std.ArrayList(u8) = .empty;
    defer id_name.deinit(allocator);
    for (mod_name) |c| {
        const lower = std.ascii.toLower(c);
        const is_name_char = std.ascii.isAlphanumeric(lower);
        const is_separator = lower == '.' or lower == '_' or lower == '-';
        if (is_name_char) {
            if (id_name.items.len == max_mod_id_half_len) break;
            try id_name.append(allocator, lower);
            continue;
        }
        // a separator (or a character Longshot doesn't allow, as "-") only between two name characters
        const last_is_separator = id_name.items.len == 0 or !std.ascii.isAlphanumeric(id_name.items[id_name.items.len - 1]);
        if (last_is_separator or id_name.items.len + 1 >= max_mod_id_half_len) continue;
        try id_name.append(allocator, if (is_separator) lower else '-');
    }
    while (id_name.items.len > 0 and !std.ascii.isAlphanumeric(id_name.items[id_name.items.len - 1])) _ = id_name.pop();
    if (id_name.items.len == 0) try id_name.appendSlice(allocator, "mod");
    return std.fmt.allocPrint(allocator, "local/{s}", .{id_name.items});
}

/// The mod.toml Longshot's own import writes, line for line (read from the strings of Longshot.exe, Nightly
/// 2026-12-01): its schema line, "id" (modIdOf), "name" the folder's name, "version" 1.0.0, and, for a mod with an
/// exefs folder (`patches_game_code`: a game code patch, as Bunny Hood Speed Multiplier's), permissions = ["exefs"],
/// which the player accepts once in Longshot's window.
pub fn modManifestToml(allocator: Allocator, mod_name: []const u8, patches_game_code: bool) error{OutOfMemory}![]u8 {
    const id = try modIdOf(allocator, mod_name);
    defer allocator.free(id);
    var text: std.ArrayList(u8) = .empty;
    errdefer text.deinit(allocator);
    try text.appendSlice(allocator, "#:schema https://longshot.magicbean.dev/schemas/mod.schema.json\n");
    try text.print(allocator, "id = {f}\n", .{std.json.fmt(id, .{})});
    try text.print(allocator, "name = {f}\n", .{std.json.fmt(mod_name, .{})});
    try text.appendSlice(allocator, "version = \"1.0.0\"\n");
    if (patches_game_code) try text.appendSlice(allocator, "permissions = [\"exefs\"]\n");
    return text.toOwnedSlice(allocator);
}

/// The mod.json of the Nightly builds before 2026-12-01, as their import wrote it: the same id, name and version.
pub fn legacyModManifestText(allocator: Allocator, mod_name: []const u8) error{OutOfMemory}![]u8 {
    const id = try modIdOf(allocator, mod_name);
    defer allocator.free(id);
    return std.json.Stringify.valueAlloc(allocator, .{ .id = id, .name = mod_name, .version = "1.0.0" }, .{ .whitespace = .indent_2 });
}

/// Writes mod.toml and mod.json into mod folder `mod_folder` (named `mod_name`, without a switched-off "_"), each
/// unless it has one already: one Longshot wrote is left as it is. Call it after the mod's files are written: an exefs
/// folder in it makes the manifest ask for the exefs permission.
pub fn writeModManifestIfMissing(allocator: Allocator, env: *const Env, mod_folder: []const u8, mod_name: []const u8) !void {
    const exefs_folder = try fsmod.join(allocator, &.{ mod_folder, "exefs" });
    defer allocator.free(exefs_folder);
    const patches_game_code = env.fs.isDir(exefs_folder);

    const toml_path = try fsmod.join(allocator, &.{ mod_folder, mod_manifest_file });
    defer allocator.free(toml_path);
    if (!env.fs.exists(toml_path)) {
        const toml_text = try modManifestToml(allocator, mod_name, patches_game_code);
        defer allocator.free(toml_text);
        try env.fs.writeAll(toml_path, toml_text);
    }
    const json_path = try fsmod.join(allocator, &.{ mod_folder, legacy_mod_manifest_file });
    defer allocator.free(json_path);
    if (!env.fs.exists(json_path)) {
        const json_text = try legacyModManifestText(allocator, mod_name);
        defer allocator.free(json_text);
        try env.fs.writeAll(json_path, json_text);
    }
}

/// The list of a Nightly profile's mods and their switches (Longshot.exe mod: "enable <id> | disable <id>: a mod of
/// the profile switched on or off (profile.json, in place)").
const nightly_profile_file = "profile.json";

/// Switches mod folder `mod_folder_name` (in `profile_folder`'s mods folder, with the id `mod_id`) on in the Nightly
/// profile's profile.json, as `Longshot.exe mod enable` does: its entry in "mods" ({"id", "path": "mods/<folder>",
/// "on"}) gets "on": true, or is added. Why: Nightly builds from 2026-12-01 keep the switches there, and a mod they
/// haven't seen starts off, so a new seed would not load (checked with Longshot.exe mod installed). Every other field
/// of the file is kept. False when the file can't be read as a profile (nothing is written then).
pub fn switchModOnInProfile(allocator: Allocator, env: *const Env, profile_folder: []const u8, mod_folder_name: []const u8, mod_id: []const u8) !bool {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const profile_path = try fsmod.join(arena, &.{ profile_folder, nightly_profile_file });
    var root = readJson(arena, env, profile_path) orelse return false;
    if (root != .object) return false;
    const mod_path = try std.fmt.allocPrint(arena, "mods/{s}", .{mod_folder_name});

    if (root.object.get("mods") == null) {
        try root.object.put(arena, "mods", .{ .array = std.json.Array.init(arena) });
    }
    const mods_value = root.object.getPtr("mods").?;
    if (mods_value.* != .array) return false;

    var entry_found = false;
    for (mods_value.array.items) |*entry| {
        if (entry.* != .object) continue;
        const entry_path = jsonString(entry.object, "path") orelse "";
        const entry_id = jsonString(entry.object, "id") orelse "";
        const is_this_mod = std.mem.eql(u8, entry_path, mod_path) or std.ascii.eqlIgnoreCase(entry_id, mod_id);
        if (!is_this_mod) continue;
        if (entry_found) {
            // a second entry of the same mod (an older id spelling Longshot kept): off, so only one counts
            try entry.object.put(arena, "on", .{ .bool = false });
            continue;
        }
        entry_found = true;
        try entry.object.put(arena, "id", .{ .string = mod_id });
        try entry.object.put(arena, "path", .{ .string = mod_path });
        try entry.object.put(arena, "on", .{ .bool = true });
    }
    if (!entry_found) {
        var new_entry: std.json.ObjectMap = .empty;
        try new_entry.put(arena, "id", .{ .string = mod_id });
        try new_entry.put(arena, "path", .{ .string = mod_path });
        try new_entry.put(arena, "on", .{ .bool = true });
        try mods_value.array.append(.{ .object = new_entry });
    }
    const text = try std.json.Stringify.valueAlloc(arena, root, .{ .whitespace = .indent_2 });
    try env.fs.writeAll(profile_path, text);
    return true;
}

pub const Renamed = struct { old: []const u8, new: []const u8 };

/// Renames every other randomizer seed in `mods_dir` to _<name>, so Longshot loads only `keep`.
pub fn switchOffOtherSeeds(allocator: Allocator, env: *const Env, mods_dir: []const u8, keep: []const u8) error{OutOfMemory}![]Renamed {
    var done: std.ArrayList(Renamed) = .empty;
    const names = env.fs.listDirSorted(allocator, mods_dir) catch return done.items;
    for (names) |n| {
        if (std.mem.eql(u8, n, keep) or !isSeedName(n)) continue;
        const from = try fsmod.join(allocator, &.{ mods_dir, n });
        if (!env.fs.isDir(from)) continue;
        var new: []const u8 = try std.fmt.allocPrint(allocator, "_{s}", .{n});
        var i: usize = 2;
        while (env.fs.exists(try fsmod.join(allocator, &.{ mods_dir, new }))) : (i += 1) {
            new = try std.fmt.allocPrint(allocator, "_{s} ({d})", .{ n, i });
        }
        // e.g. the game is running and has it open: left as it is
        env.fs.rename(from, try fsmod.join(allocator, &.{ mods_dir, new })) catch continue;
        try done.append(allocator, .{ .old = n, .new = new });
    }
    return done.items;
}

/// Other randomizer seeds still switched on in `mods_dir` (renaming them failed).
pub fn activeSeeds(allocator: Allocator, env: *const Env, mods_dir: []const u8, keep: []const u8) error{OutOfMemory}![][]const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    const names = env.fs.listDir(allocator, mods_dir) catch return out.items;
    for (names) |n| {
        if (!isSeedName(n) or std.mem.eql(u8, n, keep)) continue;
        if (env.fs.isDir(try fsmod.join(allocator, &.{ mods_dir, n }))) try out.append(allocator, n);
    }
    return out.items;
}

/// Another mod switched on in the mods folder that replaces some of a seed's game files (a texture, model or text
/// mod). Longshot loads both, and for a file in both only one copy is used, so the seed may not work as made.
pub const ModClash = struct {
    /// the mod's folder name
    mod: []const u8,
    /// how many of the seed's files the mod has too
    shared_files: usize,
    /// one of them is a message archive (romfs/Mals): the seed's new texts (item names, hints) can go missing, and the
    /// game shows "MsgNotFound" and softlocks in an item window without text (test report, 0.8.4: LinkleConversion)
    replaces_texts: bool,
};

const romfs_folder = "romfs";
const message_folder = "Mals/";

/// Every file under `root`/`rel` (paths relative to `root`, with "/" between folders) added to `out`.
fn collectFiles(allocator: Allocator, env: *const Env, root: []const u8, rel: []const u8, out: *std.ArrayList([]const u8)) error{OutOfMemory}!void {
    const folder = if (rel.len == 0) root else try fsmod.join(allocator, &.{ root, rel });
    const names = env.fs.listDir(allocator, folder) catch return;
    for (names) |n| {
        const child_rel = if (rel.len == 0) try allocator.dupe(u8, n) else try std.fmt.allocPrint(allocator, "{s}/{s}", .{ rel, n });
        if (env.fs.isDir(try fsmod.join(allocator, &.{ root, child_rel }))) {
            try collectFiles(allocator, env, root, child_rel, out);
        } else {
            try out.append(allocator, child_rel);
        }
    }
}

/// The other mods switched on in `mods_dir` (not randomizer seeds) that replace some of seed `seed`'s romfs files, in
/// name order. Nothing is changed: they are the player's own mods.
pub fn modsReplacingSeedFiles(allocator: Allocator, env: *const Env, mods_dir: []const u8, seed: []const u8) error{OutOfMemory}![]ModClash {
    var clashes: std.ArrayList(ModClash) = .empty;
    var seed_files: std.ArrayList([]const u8) = .empty;
    try collectFiles(allocator, env, try fsmod.join(allocator, &.{ mods_dir, seed, romfs_folder }), "", &seed_files);
    if (seed_files.items.len == 0) return clashes.items;
    var seed_file_set: std.StringHashMapUnmanaged(void) = .empty;
    for (seed_files.items) |f| try seed_file_set.put(allocator, f, {});

    const names = env.fs.listDirSorted(allocator, mods_dir) catch return clashes.items;
    for (names) |n| {
        if (std.mem.eql(u8, n, seed) or isSeedName(n) or isSwitchedOff(n)) continue;
        const mod_romfs = try fsmod.join(allocator, &.{ mods_dir, n, romfs_folder });
        if (!env.fs.isDir(mod_romfs)) continue;
        var mod_files: std.ArrayList([]const u8) = .empty;
        try collectFiles(allocator, env, mod_romfs, "", &mod_files);
        var clash = ModClash{ .mod = n, .shared_files = 0, .replaces_texts = false };
        for (mod_files.items) |f| {
            if (!seed_file_set.contains(f)) continue;
            clash.shared_files += 1;
            if (std.mem.startsWith(u8, f, message_folder)) clash.replaces_texts = true;
        }
        if (clash.shared_files > 0) try clashes.append(allocator, clash);
    }
    return clashes.items;
}

test "other mods that replace a seed's files are found" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const mods = try std.fs.path.resolve(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = mods };
    const files = [_][2][]const u8{
        .{ "GogglesOfTruth_NEW", "romfs/Mals/USen.Product.110.sarc.zs" },
        .{ "GogglesOfTruth_NEW", "romfs/Pack/Actor/Item_PS1_Scale.pack.zs" },
        // a text mod (as LinkleConversion): its texts replace the seed's
        .{ "LinkleConversion", "romfs/Mals/USen.Product.110.sarc.zs" },
        .{ "LinkleConversion", "romfs/Model/Link.bfres.zs" },
        // a mod with nothing in common, a switched-off one and another seed: not reported
        .{ "Textures", "romfs/Model/Tree.bfres.zs" },
        .{ "_OffMod", "romfs/Mals/USen.Product.110.sarc.zs" },
        .{ "_GogglesOfTruth_OLD", "romfs/Mals/USen.Product.110.sarc.zs" },
    };
    for (files) |f| {
        const path = try fsmod.join(a, &.{ mods, f[0], f[1] });
        try env.fs.makePath(std.fs.path.dirname(path).?);
        try env.fs.writeAll(path, "x");
    }
    const clashes = try modsReplacingSeedFiles(a, &env, mods, "GogglesOfTruth_NEW");
    try std.testing.expectEqual(@as(usize, 1), clashes.len);
    try std.testing.expectEqualStrings("LinkleConversion", clashes[0].mod);
    try std.testing.expectEqual(@as(usize, 1), clashes[0].shared_files);
    try std.testing.expect(clashes[0].replaces_texts);
}

test "version keys" {
    const a = versionKey("v3.0.0-rc.4").?;
    const b = versionKey("v3.0.0").?;
    const c = versionKey("v3.0.1-rc.1").?;
    try std.testing.expect(VersionKey.less(a, b));
    try std.testing.expect(VersionKey.less(b, c));
    try std.testing.expect(naturalLess({}, "v2.9", "v2.10"));
}

test "Longshot builds are found the way the launcher lays them out" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const home = try std.fs.path.resolve(a, &.{root});
    var environ = std.process.Environ.Map.init(a);
    try environ.put("HOME", home);
    try environ.put("USERPROFILE", home);
    try environ.put("XDG_DATA_HOME", try fsmod.join(a, &.{ home, "data" }));
    try environ.put("LOCALAPPDATA", try fsmod.join(a, &.{ home, "local" }));
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = home };

    // a build only in the default builds folder, two levels down: <builds>/<track>/<version>
    const scanned = try fsmod.join(a, &.{ home, "Games", "Longshot", "stable", "v3.1.1" });
    try env.fs.makePath(try fsmod.join(a, &.{ scanned, "mods" }));
    try env.fs.writeAll(try fsmod.join(a, &.{ scanned, "longshot_version.txt" }), "version=v3.1.1\n");
    // a build somewhere else, only listed in the launcher's builds.json (LONGSHOT_LAUNCHER_HOME on every system)
    const listed = try fsmod.join(a, &.{ home, "Elsewhere", "v3.2.0" });
    try env.fs.makePath(listed);
    try env.fs.writeAll(try fsmod.join(a, &.{ listed, "longshot_version.txt" }), "version=v3.2.0\n");
    const launcher_home = try fsmod.join(a, &.{ home, "launcher" });
    try env.fs.makePath(launcher_home);
    var json: std.ArrayList(u8) = .empty;
    try json.print(a, "{{\"format\":1,\"builds\":[{{\"name\":\"v3.2.0\",\"folder\":{f},\"default\":true}}]}}", .{std.json.fmt(listed, .{})});
    try env.fs.writeAll(try fsmod.join(a, &.{ launcher_home, "builds.json" }), json.items);
    try environ.put("LONGSHOT_LAUNCHER_HOME", launcher_home);

    const builds = try findBuilds(a, &env);
    try std.testing.expectEqual(@as(usize, 2), builds.len);
    try std.testing.expectEqualStrings("v3.2.0", builds[0].name); // the launcher's default first
    try std.testing.expectEqualStrings("v3.1.1", builds[1].name);
    try std.testing.expect(isModsFolder(a, &env, try fsmod.join(a, &.{ scanned, "mods" })));
}

test "mod.toml and mod.json are what Longshot's own import writes" {
    const allocator = std.testing.allocator;
    const toml_text = try modManifestToml(allocator, "GogglesOfTruth_FIX086FOREST", false);
    defer allocator.free(toml_text);
    try std.testing.expectEqualStrings(
        "#:schema https://longshot.magicbean.dev/schemas/mod.schema.json\n" ++
            "id = \"local/gogglesoftruth_fix086forest\"\n" ++
            "name = \"GogglesOfTruth_FIX086FOREST\"\n" ++
            "version = \"1.0.0\"\n",
        toml_text,
    );
    // a seed with a game code patch asks for the exefs permission
    const exefs_toml_text = try modManifestToml(allocator, "GogglesOfTruth_FEAT087BUNNY", true);
    defer allocator.free(exefs_toml_text);
    try std.testing.expect(std.mem.endsWith(u8, exefs_toml_text, "permissions = [\"exefs\"]\n"));

    const json_text = try legacyModManifestText(allocator, "GogglesOfTruth_FIX086FOREST");
    defer allocator.free(json_text);
    const expected_manifest =
        "{\n" ++
        "  \"id\": \"local/gogglesoftruth_fix086forest\",\n" ++
        "  \"name\": \"GogglesOfTruth_FIX086FOREST\",\n" ++
        "  \"version\": \"1.0.0\"\n" ++
        "}";
    try std.testing.expectEqualStrings(expected_manifest, json_text);
}

test "a mod id keeps to Longshot's characters" {
    const allocator = std.testing.allocator;
    const cases = [_]struct { folder: []const u8, id: []const u8 }{
        .{ .folder = "GogglesModManager_linkleconversion-1c786-96360eea", .id = "local/gogglesmodmanager_linkleconversion-1c786-96360eea" },
        .{ .folder = "Better Voices (Mod Manager)", .id = "local/better-voices-mod-manager" },
        .{ .folder = "__weird..name--", .id = "local/weird.name" },
        .{ .folder = "()", .id = "local/mod" },
    };
    for (cases) |case| {
        const id = try modIdOf(allocator, case.folder);
        defer allocator.free(id);
        try std.testing.expectEqualStrings(case.id, id);
    }
}

test "a seed is switched on in a Nightly profile's mod list, the rest of the file kept" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const profile = try std.fs.path.resolve(a, &.{try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path })});
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = profile };
    const profile_path = try fsmod.join(a, &.{ profile, "profile.json" });
    // as Longshot left it: the seed known under an id of the older spelling and off, another mod on, other fields
    try env.fs.writeAll(profile_path,
        \\{"version": "d3973e4050f69b67", "mods": [
        \\  {"id": "local/GogglesOfTruth_TEST1", "path": "mods/GogglesOfTruth_TEST1", "on": false},
        \\  {"id": "local/other", "path": "mods/Other", "on": true}
        \\], "v": 1}
    );
    try std.testing.expect(try switchModOnInProfile(a, &env, profile, "GogglesOfTruth_TEST1", "local/gogglesoftruth_test1"));
    try std.testing.expect(try switchModOnInProfile(a, &env, profile, "GogglesOfTruth_TEST2", "local/gogglesoftruth_test2"));

    const profile_json = readJson(a, &env, profile_path).?;
    try std.testing.expectEqualStrings("d3973e4050f69b67", jsonString(profile_json.object, "version").?);
    const mods = profile_json.object.get("mods").?.array.items;
    try std.testing.expectEqual(@as(usize, 3), mods.len);
    // the known one: its id in Longshot's spelling, on
    try std.testing.expectEqualStrings("local/gogglesoftruth_test1", jsonString(mods[0].object, "id").?);
    try std.testing.expect(mods[0].object.get("on").?.bool);
    // the other mod untouched, the new seed added on
    try std.testing.expect(mods[1].object.get("on").?.bool);
    try std.testing.expectEqualStrings("mods/GogglesOfTruth_TEST2", jsonString(mods[2].object, "path").?);
    try std.testing.expect(mods[2].object.get("on").?.bool);

    // not a profile: nothing written
    try env.fs.writeAll(profile_path, "[1, 2]");
    try std.testing.expect(!try switchModOnInProfile(a, &env, profile, "GogglesOfTruth_TEST3", "local/gogglesoftruth_test3"));
}
