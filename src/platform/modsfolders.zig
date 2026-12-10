//! Auto Detect (the button next to the output folder's Browse): finds the mods folder of every supported game
//! launcher or emulator installed on the computer, so a seed can be written straight into it.
//!
//! Each launcher below says where it keeps its mods folder and how that was found out. "On disk" means it was
//! checked against a real install (Windows 11, December 2026); "docs" means only the project's own docs or source.
//!
//! Longshot, stable (https://git.magicbean.dev/MagicBeanDev/Longshot)
//!   The launcher builds the game into a game folder (<user>/Games/Longshot/stable/v3.2.0 by default) and lists it in
//!   builds.json; mods go in <game folder>/mods. Found exactly as before Auto Detect (longshot.findBuilds). On disk.
//!
//! Longshot, Nightly: the new profiles
//!   Nightly builds go into <data>/versions/<id>/builds/<name> and no longer read a mods folder next to the game:
//!   each profile has its own, <data>/profiles/<profile id>/mods/<ModName>/romfs (a mod is still a folder holding
//!   romfs). Profile ids are "default" or "p-" and 8 hex digits; profile.json in the profile folder has "name" (as the
//!   launcher shows it; optional), "version" (the id of the build it plays, whose versions/<id>/version.json has the
//!   build's "name", such as "nightly-978-dae49479") and "game" (the .nup).
//!     Windows: %LOCALAPPDATA%\Longshot\data                          (on disk; the game's own log says
//!              "mods: none in %USERPROFILE%\AppData\Local\Longshot/data\profiles\default\mods")
//!     Linux:   ${XDG_DATA_HOME:-~/.local/share}/longshot/launcher  (a player's report: saves in
//!              longshot/launcher/profiles/default/saves/save/<account>); ${XDG_DATA_HOME:-~/.local/share}/longshot,
//!              no "data" folder in between, is looked at too (docs: LongshotLauncher's docs/paths.md)
//!     macOS:   ~/Library/Application Support/Longshot/data           (a guess: no doc names a macOS path)
//!     anywhere: the folder in the launcher's launcher-settings.json "dataFolder" (Settings > folders; docs: the
//!              launcher's src/preferences/folders.rs), when it is set
//!   A shared <data>/mods folder (loaded by every profile) exists too; it isn't offered, since a seed belongs to one
//!   profile's saves. New mod folders load without a mods.json entry, and folders starting with "-" or "_" are off
//!   (docs: Longshot's docs/dev/reference/mods.md and profiles.md).
//!
//! Triforce (https://triforceproject.com): a recompiled PC build of the game, like Longshot
//!   The game is built into a folder the player chooses; triforce_version.txt there has "version=v0.9.0". Mods go in
//!   <game folder>/mods/<ModName>/romfs, the same layout as Longshot ("-"/"_" folders are off; the header of its
//!   tools/host/mods.c). The chosen folder is written down only in the launcher's logs: make_game.py's "--out <folder>"
//!   for the first build, "--update <folder>" for every update after it (so once the launcher has updated the game,
//!   its build logs have no "--out" any more: seen with v0.9.1 and v0.9.2), "@@done <folder>" and "play <folder>":
//!     Windows: %LOCALAPPDATA%\Triforce\build\launcher-build.log (and .old.log), %LOCALAPPDATA%\Triforce\launcher\
//!              launcher.log, %LOCALAPPDATA%\Programs\Triforce\setup.log   (on disk, Triforce v0.9.0 to v0.9.2)
//!     Linux:   ${XDG_DATA_HOME:-~/.local/share}/Triforce/build/launcher-build.log (a guess: the Linux build is a
//!              test AppImage and its site names no folders). <user>/Games/Triforce is looked at too.
//!   Windows is the only system the site supports; there is no macOS build.
//!
//! Fritchii (https://github.com/Frizti/Fritchii) and Lichii (https://github.com/zortos293/Lichii): Switch emulators
//!   of the yuzu/Eden family (Fritchii is a fork of Lichii). Mods go in <load folder>/0400486024DEC000/<ModName>/romfs,
//!   the load folder being <user folder>/load unless config/qt-config.ini sets "load_directory=". The user folder
//!   (from src/common/fs/fs_paths.h and path_util.cpp):
//!     Windows:       %APPDATA%\fritchii, %APPDATA%\lichii             (Fritchii on disk; Lichii docs. Fritchii's public
//!                    source still says "eden", but its release writes to %APPDATA%\fritchii)
//!     Linux, macOS:  ${XDG_DATA_HOME:-~/.local/share}/<name>, settings in ${XDG_CONFIG_HOME:-~/.config}/<name>  (docs)
//!   The version is on the first line of log/eden_log.txt: "Lichii Version: Fritchii v5.8.4 | ..." (on disk). A
//!   portable install (a "user" folder next to the program) can't be found without knowing where the program is:
//!   choose its load/0400486024DEC000 folder with Browse.

const std = @import("std");
const fsmod = @import("../core/fs.zig");
const gamefiles = @import("../game/gamefiles.zig");
const Env = @import("Env.zig");
const host = @import("host.zig");
const longshot = @import("longshot.zig");
const saves = @import("saves.zig");
const Allocator = std.mem.Allocator;

/// The launchers and emulators Auto Detect knows.
pub const Launcher = enum {
    longshot_stable,
    longshot_nightly,
    triforce,
    fritchii,
    lichii,

    /// The name the player knows it by.
    pub fn displayName(launcher: Launcher) []const u8 {
        return switch (launcher) {
            .longshot_stable => "Longshot",
            .longshot_nightly => "Longshot (Nightly)",
            .triforce => "Triforce",
            .fritchii => "Fritchii",
            .lichii => "Lichii",
        };
    }
};

/// One mods folder found. Paths and texts are allocated with the allocator given to `findModsFolders`.
pub const FoundModsFolder = struct {
    launcher: Launcher,
    /// the build's version ("v3.2.0", "nightly-978-dae49479", "Fritchii v5.8.4"), "" when unknown
    version: []const u8 = "",
    /// the Longshot Nightly profile's name ("Default"), "" for the others
    profile: []const u8 = "",
    /// the folder seeds are written to (it may not exist yet: the launcher makes it when it first needs it)
    mods_folder: []const u8,
    /// the game file the launcher uses (its .nup), "" when unknown: fills the game field when that is empty
    game_file: []const u8 = "",
};

/// Every supported mods folder on this computer, in a fixed order: Longshot (its default build first), Longshot
/// Nightly profiles, Triforce, Fritchii, Lichii. The same folder is listed once. Allocated with `allocator` (an arena).
pub fn findModsFolders(allocator: Allocator, env: *const Env) error{OutOfMemory}![]FoundModsFolder {
    var found: std.ArrayList(FoundModsFolder) = .empty;
    for (try longshot.findBuilds(allocator, env)) |build| {
        const version = longshot.gameVersion(allocator, env, build.folder);
        try addUnlessListed(allocator, env, &found, .{
            .launcher = .longshot_stable,
            .version = if (version.len > 0) version else build.name,
            .mods_folder = try build.mods(allocator),
            .game_file = build.nup,
        });
    }
    for (try findLongshotNightlyProfiles(allocator, env)) |profile| try addUnlessListed(allocator, env, &found, profile);
    for (try findTriforceGames(allocator, env)) |game| try addUnlessListed(allocator, env, &found, game);
    for (yuzu_family_emulators) |emulator| {
        if (try findYuzuFamilyEmulator(allocator, env, emulator)) |emulator_folder| try addUnlessListed(allocator, env, &found, emulator_folder);
    }
    return found.items;
}

fn addUnlessListed(allocator: Allocator, env: *const Env, found: *std.ArrayList(FoundModsFolder), candidate: FoundModsFolder) error{OutOfMemory}!void {
    const candidate_path = env.fs.absolute(allocator, candidate.mods_folder) catch candidate.mods_folder;
    for (found.items) |listed| {
        const listed_path = env.fs.absolute(allocator, listed.mods_folder) catch listed.mods_folder;
        if (fsmod.samePath(candidate_path, listed_path)) return;
    }
    try found.append(allocator, candidate);
}

/// True when `path` is a mods folder of a launcher that loads every folder in it and skips the ones whose name
/// starts with "-" or "_" (the generator switches older seeds off there by renaming them): a Longshot game's mods
/// folder, a Longshot Nightly profile's, or a Triforce game's.
pub fn switchesModsOffByRenaming(allocator: Allocator, env: *const Env, path: []const u8) bool {
    return longshot.isModsFolder(allocator, env, path) or
        longshotNightlyProfileOf(allocator, env, path) != null or
        triforceGameOf(allocator, env, path) != null;
}

/// The Longshot Nightly profile folder whose mods folder `path` is, or null (Launch Game plays that profile).
pub fn longshotNightlyProfileOf(allocator: Allocator, env: *const Env, path: []const u8) ?[]const u8 {
    const owner = modsFolderOwner(allocator, env, path) orelse return null;
    return if (isLongshotNightlyProfile(allocator, env, owner)) owner else null;
}

/// The Triforce game folder whose mods folder `path` is, or null (Launch Game starts the game there).
pub fn triforceGameOf(allocator: Allocator, env: *const Env, path: []const u8) ?[]const u8 {
    const owner = modsFolderOwner(allocator, env, path) orelse return null;
    return if (isTriforceGameFolder(allocator, env, owner)) owner else null;
}

/// The folder holding `path` when `path` is a folder named "mods", else null.
fn modsFolderOwner(allocator: Allocator, env: *const Env, path: []const u8) ?[]const u8 {
    if (path.len == 0) return null;
    const absolute_path = env.fs.absolute(allocator, path) catch return null;
    if (!std.ascii.eqlIgnoreCase(fsmod.basename(absolute_path), "mods")) return null;
    return fsmod.dirname(absolute_path);
}

// ------------------------------------------------------------------------------------------------ Longshot Nightly

const nightly_profiles_folder = "profiles";
const nightly_versions_folder = "versions";
const nightly_profile_file = "profile.json";

/// A Nightly profile folder: its parent is a "profiles" folder, and it has profile.json or the profile's own save
/// folder (saves/save). Why the save folder too: a Linux player's profile was found by its saves alone (report,
/// 0.8.5), so a profile isn't missed for want of profile.json.
fn isLongshotNightlyProfile(allocator: Allocator, env: *const Env, folder: []const u8) bool {
    if (!std.ascii.eqlIgnoreCase(fsmod.basename(fsmod.dirname(folder)), nightly_profiles_folder)) return false;
    const profile_file = fsmod.join(allocator, &.{ folder, nightly_profile_file }) catch return false;
    if (env.fs.isFile(profile_file)) return true;
    const profile_saves = fsmod.join(allocator, &.{ folder, "saves", "save" }) catch return false;
    return env.fs.isDir(profile_saves);
}

/// The Nightly data folders to look in (see the top of this file), the launcher's own setting first.
fn longshotNightlyDataFolders(allocator: Allocator, env: *const Env) error{OutOfMemory}![]const []const u8 {
    var folders: std.ArrayList([]const u8) = .empty;
    for (try longshot.launcherDirs(allocator, env)) |launcher_dir| {
        const settings_file = try fsmod.join(allocator, &.{ launcher_dir, "launcher-settings.json" });
        const launcher_settings = longshot.readJson(allocator, env, settings_file) orelse continue;
        if (launcher_settings != .object) continue;
        const data_folder = longshot.jsonString(launcher_settings.object, "dataFolder") orelse continue;
        if (data_folder.len == 0) continue;
        const cleaned = try gamefiles.cleanPath(allocator, data_folder);
        // the setting may name the data folder itself or the Longshot folder holding it
        try folders.append(allocator, cleaned);
        try folders.append(allocator, try fsmod.join(allocator, &.{ cleaned, "data" }));
    }
    switch (host.host_system) {
        .windows => try folders.append(allocator, try fsmod.join(allocator, &.{ try env.localAppData(allocator), "Longshot", "data" })),
        // Linux: a player's saves were in ~/.local/share/longshot/launcher/profiles/default/saves/save/<account>
        // (report, 0.8.5), so the data folder is longshot/launcher there; longshot itself (the docs) is kept too
        .macos => {
            try folders.append(allocator, try fsmod.join(allocator, &.{ env.home(), "Library", "Application Support", "Longshot", "data" }));
            try folders.append(allocator, try fsmod.join(allocator, &.{ try env.xdgData(allocator), "longshot", "launcher" }));
            try folders.append(allocator, try fsmod.join(allocator, &.{ try env.xdgData(allocator), "longshot" }));
        },
        .other_unix => {
            try folders.append(allocator, try fsmod.join(allocator, &.{ try env.xdgData(allocator), "longshot", "launcher" }));
            try folders.append(allocator, try fsmod.join(allocator, &.{ try env.xdgData(allocator), "longshot" }));
        },
    }
    return folders.items;
}

/// Every Longshot Nightly profile: one mods folder each, named by the profile and the build it plays.
fn findLongshotNightlyProfiles(allocator: Allocator, env: *const Env) error{OutOfMemory}![]FoundModsFolder {
    var profiles: std.ArrayList(FoundModsFolder) = .empty;
    for (try longshotNightlyDataFolders(allocator, env)) |data_folder| {
        const profiles_folder = try fsmod.join(allocator, &.{ data_folder, nightly_profiles_folder });
        const profile_ids = env.fs.listDirSorted(allocator, profiles_folder) catch continue;
        for (profile_ids) |profile_id| {
            const profile_folder = try fsmod.join(allocator, &.{ profiles_folder, profile_id });
            if (!isLongshotNightlyProfile(allocator, env, profile_folder)) continue;
            const profile_json = longshot.readJson(allocator, env, try fsmod.join(allocator, &.{ profile_folder, nightly_profile_file }));
            var profile_name: []const u8 = profile_id;
            var version_id: []const u8 = "";
            var game_file: []const u8 = "";
            if (profile_json) |json| if (json == .object) {
                if (longshot.jsonString(json.object, "name")) |name| if (name.len > 0) {
                    profile_name = name;
                };
                version_id = longshot.jsonString(json.object, "version") orelse "";
                game_file = try gamefiles.cleanPath(allocator, longshot.jsonString(json.object, "game") orelse "");
            };
            try profiles.append(allocator, .{
                .launcher = .longshot_nightly,
                .version = try nightlyBuildName(allocator, env, data_folder, version_id),
                .profile = profile_name,
                .mods_folder = try fsmod.join(allocator, &.{ profile_folder, "mods" }),
                .game_file = game_file,
            });
        }
    }
    return profiles.items;
}

/// The name of Nightly build `version_id` ("nightly-978-dae49479", from versions/<id>/version.json), or the id.
fn nightlyBuildName(allocator: Allocator, env: *const Env, data_folder: []const u8, version_id: []const u8) error{OutOfMemory}![]const u8 {
    if (version_id.len == 0) return "";
    const version_file = try fsmod.join(allocator, &.{ data_folder, nightly_versions_folder, version_id, "version.json" });
    const version_json = longshot.readJson(allocator, env, version_file) orelse return version_id;
    if (version_json != .object) return version_id;
    return longshot.jsonString(version_json.object, "name") orelse version_id;
}

// ------------------------------------------------------------------------------------------------------- Triforce

const triforce_version_file = "triforce_version.txt";

/// A Triforce game folder: the launcher writes triforce_version.txt there, next to the game.
fn isTriforceGameFolder(allocator: Allocator, env: *const Env, folder: []const u8) bool {
    const marker = fsmod.join(allocator, &.{ folder, triforce_version_file }) catch return false;
    return env.fs.isFile(marker);
}

/// The launcher's logs that name the game folder (see the top of this file), the most telling first: the newest
/// build's log, the launcher's own log, the setup's log, then the build log before that one.
fn triforceLauncherLogs(allocator: Allocator, env: *const Env) error{OutOfMemory}![]const []const u8 {
    var logs: std.ArrayList([]const u8) = .empty;
    const launcher_data = switch (host.host_system) {
        .windows => try env.localAppData(allocator),
        .macos, .other_unix => try env.xdgData(allocator),
    };
    try logs.append(allocator, try fsmod.join(allocator, &.{ launcher_data, "Triforce", "build", "launcher-build.log" }));
    try logs.append(allocator, try fsmod.join(allocator, &.{ launcher_data, "Triforce", "launcher", "launcher.log" }));
    if (host.host_system == .windows) {
        // TriforceSetup.exe installs the launcher into %LOCALAPPDATA%\Programs\Triforce and keeps setup.log there
        try logs.append(allocator, try fsmod.join(allocator, &.{ launcher_data, "Programs", "Triforce", "setup.log" }));
    }
    try logs.append(allocator, try fsmod.join(allocator, &.{ launcher_data, "Triforce", "build", "launcher-build.old.log" }));
    return logs.items;
}

/// How a Triforce log line names the game folder, and where the folder's name ends.
const TriforceFolderMention = struct {
    /// the text right before the folder
    marker: []const u8,
    /// the text right after the folder ("" for the line's end); a folder can have spaces in its name
    ends_before: []const u8,
};

/// Every way the launcher's logs name the game folder (as Triforce v0.9.0 to v0.9.2 write them, December 2026):
///   make_game.py --nup <game file> --out <folder> --language ...   the first build (build log, setup.log)
///   make_game.py --update <folder> --fetch-ngx-sdk ...             every update since: once the launcher has updated
///                                                                  the game, its build logs no longer have --out
///   @@done <folder>                                                the end of a build or update (build log)
///   <time>  play <folder>                                          Play pressed (launcher.log)
const triforce_folder_mentions = [_]TriforceFolderMention{
    .{ .marker = "--out ", .ends_before = " --" },
    .{ .marker = "--update ", .ends_before = " --" },
    .{ .marker = "@@done ", .ends_before = "" },
    .{ .marker = "  play ", .ends_before = "" },
};

/// The game folders a Triforce launcher log names (`triforce_folder_mentions`), the newest line first.
pub fn gameFoldersInTriforceLog(allocator: Allocator, log_text: []const u8) error{OutOfMemory}![]const []const u8 {
    var folders: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, log_text, '\n');
    while (lines.next()) |line| {
        for (triforce_folder_mentions) |mention| {
            const marker_start = std.mem.indexOf(u8, line, mention.marker) orelse continue;
            const value_start = marker_start + mention.marker.len;
            const value_end = if (mention.ends_before.len > 0)
                std.mem.indexOfPos(u8, line, value_start, mention.ends_before) orelse line.len
            else
                line.len;
            const folder = std.mem.trim(u8, line[value_start..value_end], " \t\r\"");
            if (folder.len == 0) continue;
            try folders.insert(allocator, 0, try allocator.dupe(u8, folder));
            break;
        }
    }
    return folders.items;
}

/// The version in a Triforce game folder's triforce_version.txt ("v0.9.0"), or "".
fn triforceVersion(allocator: Allocator, env: *const Env, folder: []const u8) []const u8 {
    const path = fsmod.join(allocator, &.{ folder, triforce_version_file }) catch return "";
    const data = env.fs.readAll(allocator, path) catch return "";
    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "version=")) return std.mem.trim(u8, line["version=".len..], " \t\r");
    }
    return "";
}

/// Every Triforce game folder found (one with triforce_version.txt): the ones the launcher's logs name, then
/// <user>/Games/Triforce. Each folder once.
fn findTriforceGames(allocator: Allocator, env: *const Env) error{OutOfMemory}![]FoundModsFolder {
    var candidates: std.ArrayList([]const u8) = .empty;
    for (try triforceLauncherLogs(allocator, env)) |log_path| {
        const log_text = env.fs.readAll(allocator, log_path) catch continue;
        try candidates.appendSlice(allocator, try gameFoldersInTriforceLog(allocator, log_text));
    }
    try candidates.append(allocator, try fsmod.join(allocator, &.{ env.home(), "Games", "Triforce" }));
    var games: std.ArrayList(FoundModsFolder) = .empty;
    candidate_loop: for (candidates.items) |folder| {
        if (!isTriforceGameFolder(allocator, env, folder)) continue;
        for (games.items) |listed| {
            if (fsmod.samePath(fsmod.dirname(listed.mods_folder), folder)) continue :candidate_loop;
        }
        try games.append(allocator, .{
            .launcher = .triforce,
            .version = triforceVersion(allocator, env, folder),
            .mods_folder = try fsmod.join(allocator, &.{ folder, "mods" }),
        });
    }
    return games.items;
}

// ---------------------------------------------------------------------------------------- yuzu-family emulators

const YuzuFamilyEmulator = struct {
    launcher: Launcher,
    /// the user folder's name (EDEN_DIR in its fs_paths.h, as its release uses it)
    folder_name: []const u8,
    /// the word before the version on the log's first line ("Fritchii" in "Fritchii v5.8.4"), dropped
    version_prefix: []const u8,
};

const yuzu_family_emulators = [_]YuzuFamilyEmulator{
    .{ .launcher = .fritchii, .folder_name = "fritchii", .version_prefix = "Fritchii " },
    .{ .launcher = .lichii, .folder_name = "lichii", .version_prefix = "Lichii " },
};

/// The emulator's user folder and its settings folder (see the top of this file).
const EmulatorFolders = struct { user: []const u8, config: []const u8 };

fn yuzuFamilyFolders(allocator: Allocator, env: *const Env, emulator: YuzuFamilyEmulator) error{OutOfMemory}!EmulatorFolders {
    switch (host.host_system) {
        .windows => {
            const user = try fsmod.join(allocator, &.{ try env.roamingAppData(allocator), emulator.folder_name });
            return .{ .user = user, .config = try fsmod.join(allocator, &.{ user, "config" }) };
        },
        .macos, .other_unix => return .{
            .user = try fsmod.join(allocator, &.{ try env.xdgData(allocator), emulator.folder_name }),
            .config = try fsmod.join(allocator, &.{ try env.xdgConfig(allocator), emulator.folder_name }),
        },
    }
}

/// The emulator's mods folder for this game, if the emulator has been run on this computer (its user folder exists).
fn findYuzuFamilyEmulator(allocator: Allocator, env: *const Env, emulator: YuzuFamilyEmulator) error{OutOfMemory}!?FoundModsFolder {
    const folders = try yuzuFamilyFolders(allocator, env, emulator);
    if (!env.fs.isDir(folders.user)) return null;
    const qt_config_path = try fsmod.join(allocator, &.{ folders.config, "qt-config.ini" });
    const qt_config = env.fs.readAll(allocator, qt_config_path) catch "";
    const load_folder = if (iniValue(qt_config, "load_directory")) |configured|
        try gamefiles.cleanPath(allocator, configured)
    else
        try fsmod.join(allocator, &.{ folders.user, "load" });
    const log_path = try fsmod.join(allocator, &.{ folders.user, "log", "eden_log.txt" });
    const log_text = env.fs.readAll(allocator, log_path) catch "";
    return FoundModsFolder{
        .launcher = emulator.launcher,
        .version = try yuzuFamilyVersion(allocator, log_text, emulator.version_prefix),
        .mods_folder = try fsmod.join(allocator, &.{ load_folder, saves.title_id }),
    };
}

/// The value of `key=` in an ini file's text (the first one, not "key\default="), or null when it isn't set.
pub fn iniValue(ini_text: []const u8, key: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, ini_text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (!std.mem.startsWith(u8, line, key)) continue;
        const rest = std.mem.trimStart(u8, line[key.len..], " \t");
        if (rest.len == 0 or rest[0] != '=') continue;
        const value = std.mem.trim(u8, std.mem.trim(u8, rest[1..], " \t"), "\"");
        return if (value.len > 0) value else null;
    }
    return null;
}

/// The version on the emulator log's first "Version:" line ("Lichii Version: Fritchii v5.8.4 | oot-gather-fix" ->
/// "v5.8.4" with `prefix` "Fritchii "), or "". Allocated with `allocator`.
pub fn yuzuFamilyVersion(allocator: Allocator, log_text: []const u8, prefix: []const u8) error{OutOfMemory}![]const u8 {
    const marker = "Version: ";
    const start = (std.mem.indexOf(u8, log_text, marker) orelse return "") + marker.len;
    const line_end = std.mem.indexOfAnyPos(u8, log_text, start, "\r\n") orelse log_text.len;
    const field_end = std.mem.indexOfPos(u8, log_text[0..line_end], start, " |") orelse line_end;
    var version = std.mem.trim(u8, log_text[start..field_end], " \t");
    if (std.ascii.startsWithIgnoreCase(version, prefix)) version = version[prefix.len..];
    return allocator.dupe(u8, version);
}

// ------------------------------------------------------------------------------------------------------- tests

/// A fake home folder for the tests, with the environment variables pointing into it.
const FakeHome = struct {
    home: []const u8,
    environ: *std.process.Environ.Map,
    env: Env,

    fn init(allocator: Allocator, tmp: *std.testing.TmpDir) !FakeHome {
        const home = try std.fs.path.resolve(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
        const environ = try allocator.create(std.process.Environ.Map);
        environ.* = std.process.Environ.Map.init(allocator);
        try environ.put("HOME", home);
        try environ.put("USERPROFILE", home);
        try environ.put("LOCALAPPDATA", try fsmod.join(allocator, &.{ home, "local" }));
        try environ.put("APPDATA", try fsmod.join(allocator, &.{ home, "roaming" }));
        try environ.put("XDG_DATA_HOME", try fsmod.join(allocator, &.{ home, "data" }));
        try environ.put("XDG_CONFIG_HOME", try fsmod.join(allocator, &.{ home, "config" }));
        return .{ .home = home, .environ = environ, .env = Env{ .environ = environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = home } };
    }

    fn write(self: *const FakeHome, allocator: Allocator, parts: []const []const u8, text: []const u8) ![]const u8 {
        const path = try fsmod.join(allocator, parts);
        try self.env.fs.makePath(fsmod.dirname(path));
        try self.env.fs.writeAll(path, text);
        return path;
    }

    /// Where a launcher keeps its data on the system the tests run on (see the top of this file).
    fn localData(self: *const FakeHome, allocator: Allocator) ![]const u8 {
        return if (host.host_system == .windows) self.env.localAppData(allocator) else self.env.xdgData(allocator);
    }
};

test "nothing installed: nothing found" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fake = try FakeHome.init(a, &tmp);
    try std.testing.expectEqual(@as(usize, 0), (try findModsFolders(a, &fake.env)).len);
}

test "every launcher is found in its own folders, each Nightly profile on its own" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fake = try FakeHome.init(a, &tmp);
    const home = fake.home;

    // Longshot stable: a game folder in the default builds folder
    _ = try fake.write(a, &.{ home, "Games", "Longshot", "stable", "v3.2.0", "longshot_version.txt" }, "version=v3.2.0\n");

    // Longshot Nightly: two profiles, one with a name; the build each plays named in versions/<id>/version.json
    const nightly_data = if (host.host_system == .windows)
        try fsmod.join(a, &.{ try fake.localData(a), "Longshot", "data" })
    else if (host.host_system == .macos)
        try fsmod.join(a, &.{ home, "Library", "Application Support", "Longshot", "data" })
    else
        try fsmod.join(a, &.{ try fake.localData(a), "longshot", "launcher" });
    _ = try fake.write(a, &.{ nightly_data, "profiles", "default", "profile.json" }, "{\"name\":\"Default\",\"version\":\"abc123\",\"game\":\"\\\\\\\\?\\\\D:\\\\Game.nup\"}");
    _ = try fake.write(a, &.{ nightly_data, "profiles", "p-0a1b2c3d", "profile.json" }, "{\"version\":\"abc123\"}");
    _ = try fake.write(a, &.{ nightly_data, "versions", "abc123", "version.json" }, "{\"channel\":\"nightly\",\"name\":\"nightly-978-dae49479\"}");
    // a folder without profile.json isn't a profile
    _ = try fake.write(a, &.{ nightly_data, "profiles", "leftover", "notes.txt" }, "x");

    // Triforce: the game folder named only in the launcher's build log (with a space in its name)
    const triforce_game = try fsmod.join(a, &.{ home, "My Games", "Triforce" });
    _ = try fake.write(a, &.{ triforce_game, "triforce_version.txt" }, "version=v0.9.0\nbuilder=x\n");
    var build_log: std.ArrayList(u8) = .empty;
    try build_log.print(a, "# 2026-12-01  make_game.py --nup D:\\Game.nup --out {s} --language en-US --fsr\n", .{triforce_game});
    _ = try fake.write(a, &.{ try fake.localData(a), "Triforce", "build", "launcher-build.log" }, build_log.items);

    // Fritchii: its load folder moved by qt-config.ini; Lichii: the default load folder
    const emulator_root = if (host.host_system == .windows) try fake.env.roamingAppData(a) else try fake.env.xdgData(a);
    const emulator_config = if (host.host_system == .windows) try fsmod.join(a, &.{ emulator_root, "fritchii", "config" }) else try fsmod.join(a, &.{ try fake.env.xdgConfig(a), "fritchii" });
    const moved_load = try fsmod.join(a, &.{ home, "Mods", "load" });
    var qt_config: std.ArrayList(u8) = .empty;
    try qt_config.print(a, "[Data%20Storage]\nload_directory\\default=false\nload_directory={s}\n", .{moved_load});
    _ = try fake.write(a, &.{ emulator_config, "qt-config.ini" }, qt_config.items);
    _ = try fake.write(a, &.{ emulator_root, "fritchii", "log", "eden_log.txt" }, "[   0.000669] Frontend <Info> Init: Lichii Version: Fritchii v5.8.4 | oot-gather-fix-4f5c53149b\r\n[ 0.1] next\n");
    _ = try fake.write(a, &.{ emulator_root, "lichii", "load", "keep.txt" }, "x");

    const found = try findModsFolders(a, &fake.env);
    try std.testing.expectEqual(@as(usize, 6), found.len);

    try std.testing.expectEqual(Launcher.longshot_stable, found[0].launcher);
    try std.testing.expectEqualStrings("v3.2.0", found[0].version);
    try std.testing.expectEqualStrings("mods", fsmod.basename(found[0].mods_folder));

    try std.testing.expectEqual(Launcher.longshot_nightly, found[1].launcher);
    try std.testing.expectEqualStrings("Default", found[1].profile);
    try std.testing.expectEqualStrings("nightly-978-dae49479", found[1].version);
    try std.testing.expect(fsmod.samePath(try fsmod.join(a, &.{ nightly_data, "profiles", "default", "mods" }), found[1].mods_folder));
    try std.testing.expectEqualStrings("Game.nup", fsmod.basename(found[1].game_file)); // without its \\?\ prefix
    try std.testing.expect(!std.mem.startsWith(u8, found[1].game_file, "\\\\?\\"));
    try std.testing.expectEqual(Launcher.longshot_nightly, found[2].launcher);
    try std.testing.expectEqualStrings("p-0a1b2c3d", found[2].profile); // no name: the profile's id

    try std.testing.expectEqual(Launcher.triforce, found[3].launcher);
    try std.testing.expectEqualStrings("v0.9.0", found[3].version);
    try std.testing.expect(fsmod.samePath(try fsmod.join(a, &.{ triforce_game, "mods" }), found[3].mods_folder));

    try std.testing.expectEqual(Launcher.fritchii, found[4].launcher);
    try std.testing.expectEqualStrings("v5.8.4", found[4].version);
    try std.testing.expect(fsmod.samePath(try fsmod.join(a, &.{ moved_load, saves.title_id }), found[4].mods_folder));

    try std.testing.expectEqual(Launcher.lichii, found[5].launcher);
    try std.testing.expectEqualStrings("", found[5].version);
    try std.testing.expect(fsmod.samePath(try fsmod.join(a, &.{ emulator_root, "lichii", "load", saves.title_id }), found[5].mods_folder));

    // the generator switches older seeds off by renaming them in the Longshot, Nightly and Triforce folders only
    try std.testing.expect(switchesModsOffByRenaming(a, &fake.env, found[0].mods_folder));
    try std.testing.expect(switchesModsOffByRenaming(a, &fake.env, found[1].mods_folder));
    try std.testing.expect(switchesModsOffByRenaming(a, &fake.env, found[3].mods_folder));
    try std.testing.expect(!switchesModsOffByRenaming(a, &fake.env, found[4].mods_folder));
}

test "a Nightly profile is known by its save folder when it has no profile.json" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fake = try FakeHome.init(a, &tmp);
    // the Linux layout from a player's report: longshot/launcher/profiles/default/saves/save/<account>
    const profile = try fsmod.join(a, &.{ fake.home, "longshot", "launcher", "profiles", "default" });
    _ = try fake.write(a, &.{ profile, "saves", "save", "5a3c9e1f0b7d24680000000000000001", "option.sav" }, "o");
    _ = try fake.write(a, &.{ profile, "mods", "keep.txt" }, "x");
    const mods = try fsmod.join(a, &.{ profile, "mods" });
    const owner = longshotNightlyProfileOf(a, &fake.env, mods) orelse return error.TestUnexpectedResult;
    try std.testing.expect(fsmod.samePath(try fake.env.fs.absolute(a, profile), owner));
    // a folder under "profiles" with neither is still not a profile
    const leftover = try fsmod.join(a, &.{ fake.home, "longshot", "launcher", "profiles", "leftover" });
    _ = try fake.write(a, &.{ leftover, "notes.txt" }, "x");
    _ = try fake.write(a, &.{ leftover, "mods", "keep.txt" }, "x");
    try std.testing.expect(longshotNightlyProfileOf(a, &fake.env, try fsmod.join(a, &.{ leftover, "mods" })) == null);
}

test "Triforce's build log: the newest build's folder first, spaces kept" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const log_text =
        \\# 2026-11-01 make_game.py --nup D:\Old.nup --out D:\Games\Triforce --language en-US
        \\a line without the argument
        \\# 2026-12-01 make_game.py --nup D:\New.nup --out E:\My Games\Triforce --fsr
    ;
    const folders = try gameFoldersInTriforceLog(a, log_text);
    try std.testing.expectEqual(@as(usize, 2), folders.len);
    try std.testing.expectEqualStrings("E:\\My Games\\Triforce", folders[0]);
    try std.testing.expectEqualStrings("D:\\Games\\Triforce", folders[1]);
}

test "Triforce's logs after an update: the folder from --update, @@done and play" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // an updated game's build log (Triforce v0.9.2): no --out, the folder after --update and on the @@done line
    const update_log = "# 2026-12-04 17:05:25  make_game.py --update E:\\My Games\\Triforce --fetch-ngx-sdk --fsr (tools C:\\x)\r\n" ++
        "@@stage read Reading your game files\r\n" ++
        "@@done E:\\My Games\\Triforce\r\n";
    const from_update = try gameFoldersInTriforceLog(a, update_log);
    try std.testing.expectEqual(@as(usize, 2), from_update.len);
    for (from_update) |folder| try std.testing.expectEqualStrings("E:\\My Games\\Triforce", folder);
    // the launcher's own log: Play pressed
    const launcher_log = "2026-12-01 10:16:59.687  play D:\\Games\\Triforce\r\n2026-12-01 10:17:08.753  the game ended\r\n";
    const from_launcher = try gameFoldersInTriforceLog(a, launcher_log);
    try std.testing.expectEqual(@as(usize, 1), from_launcher.len);
    try std.testing.expectEqualStrings("D:\\Games\\Triforce", from_launcher[0]);
}

test "a Triforce game updated by its launcher is still found (its build log has no --out)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fake = try FakeHome.init(a, &tmp);
    const triforce_game = try fsmod.join(a, &.{ fake.home, "D", "Triforce" });
    _ = try fake.write(a, &.{ triforce_game, "triforce_version.txt" }, "version=v0.9.2\nbuilder=x\n");
    var build_log: std.ArrayList(u8) = .empty;
    try build_log.print(a, "# 2026-12-04  make_game.py --update {s} --fetch-ngx-sdk --fsr (tools x)\n@@done {s}\n", .{ triforce_game, triforce_game });
    _ = try fake.write(a, &.{ try fake.localData(a), "Triforce", "build", "launcher-build.log" }, build_log.items);
    const found = try findModsFolders(a, &fake.env);
    try std.testing.expectEqual(@as(usize, 1), found.len); // named twice in the log, listed once
    try std.testing.expectEqual(Launcher.triforce, found[0].launcher);
    try std.testing.expectEqualStrings("v0.9.2", found[0].version);
    try std.testing.expect(fsmod.samePath(try fsmod.join(a, &.{ triforce_game, "mods" }), found[0].mods_folder));
}

test "emulator settings and versions are read" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ini = "load_directory\\default=false\r\nload_directory=C:/x/load\r\n";
    try std.testing.expectEqualStrings("C:/x/load", iniValue(ini, "load_directory").?);
    try std.testing.expect(iniValue("load_directory\\default=true\n", "load_directory") == null);
    try std.testing.expectEqualStrings("v1.2", try yuzuFamilyVersion(a, "Lichii Version: Lichii v1.2\n", "Lichii "));
    try std.testing.expectEqualStrings("", try yuzuFamilyVersion(a, "no version here", "Lichii "));
}
