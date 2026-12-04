//! Launch Game: starts Longshot or the emulator that the output folder belongs to, so the seed just made can be
//! played with one click.
//!
//! Which program: the output folder decides (saves.targetFor):
//!   - a Longshot game's mods folder -> Longshot: the program in the Longshot path set in the window (the game
//!     folder or the program itself), else the one next to the mods folder (<game folder>/longshot.exe);
//!   - a Longshot Nightly profile's mods folder (<data>/profiles/<id>/mods, platform/modsfolders.zig) -> the Longshot
//!     launcher, told to play that profile: `LongshotLauncher --play --profile <profile folder>` (the launcher's
//!     README: "--play [<version>] [--profile <folder>] to play (what Steam tiles and desktop shortcuts run; no
//!     launcher window opens)"; without a version the profile's own build plays). Nightly builds aren't started
//!     directly: the launcher hands the game its profile, mods and shader folders (HOS_MODS, LONGSHOT_PROFILE...,
//!     seen in the launcher's last-launch.log). The launcher: the Longshot path set in the window when it is the
//!     launcher (or its folder), else where it installs (the launcher's docs/paths.md):
//!         Windows: %LOCALAPPDATA%\Programs\LongshotLauncher\LongshotLauncher.exe     (on disk)
//!         Linux:   ${XDG_DATA_HOME:-~/.local/share}/longshot/LongshotLauncher.AppImage   (docs)
//!         macOS:   LongshotLauncher.app in /Applications or ~/Applications     (a guess: not documented)
//!   - a Triforce game's mods folder (next to triforce_version.txt) -> that game's program (Triforce.exe on Windows,
//!     on disk; the name on Linux, a test build, is a guess);
//!   - an emulator's load/0400486024DEC000 folder -> the emulator: the program in the emulator path set in the
//!     window (the program, or its folder), else the one next to a portable emulator's user folder. With an emulator
//!     game file set (the game's .nsp/.xci or folder the emulator boots), the emulator starts that game directly.
//!
//! Anything else (a plain output folder) can't be launched: neither knows to load a mod from there.
//! The program starts in its own folder, detached: closing the randomizer doesn't close the game.

const std = @import("std");
const fsmod = @import("../core/fs.zig");
const Env = @import("Env.zig");
const host = @import("host.zig");
const longshot = @import("longshot.zig");
const saves = @import("saves.zig");
const overlayinstall = @import("overlayinstall.zig");
const Allocator = std.mem.Allocator;

/// Where the programs are, as set in the window (user_settings.toml [paths]); "" = find it from the output folder.
pub const LaunchPaths = struct {
    /// the Longshot game folder, or the Longshot program
    longshot: []const u8 = "",
    /// the emulator program (or .app on macOS), or its folder
    emulator: []const u8 = "",
    /// optional: the game the emulator boots (its .nsp/.xci file or game folder)
    emulator_game: []const u8 = "",
};

/// What Launch Game starts: what the output folder belongs to (saves.targetFor).
pub const LaunchKind = saves.TargetKind;

pub const LaunchPlan = struct {
    kind: LaunchKind,
    /// the program and its arguments
    argv: []const []const u8,
    /// the folder it starts in (its own)
    working_dir: []const u8,
    /// for the log: the program that is started
    program: []const u8,
    /// a note for the log ("" for none)
    note: []const u8 = "",
    /// Longshot Nightly: the profile folder played (its goggles_overlay folder, when installed, is handed to the game:
    /// `overlayEnvironment`); "" for the others
    profile_folder: []const u8 = "",
};

pub const PlanResult = union(enum) {
    ready: LaunchPlan,
    /// why nothing can be launched, for a message box
    problem: []const u8,
};

/// Program names of Longshot, per system (the first one found is used).
const longshot_programs: []const []const u8 = switch (host.host_system) {
    .windows => &.{"longshot.exe"},
    .macos => &.{ "Longshot.app", "longshot" },
    // Longshot's docs (docs/user/advanced.md): the game is bin/longshot, with a `longshot` launcher beside bin
    .other_unix => &.{ "longshot", "bin/longshot", "Longshot", "longshot.x86_64" },
};

/// Is `name` (lower case) a program file on this system?
fn isProgramName(name: []const u8) bool {
    return switch (host.host_system) {
        .windows => std.mem.endsWith(u8, name, ".exe"),
        .macos => std.mem.endsWith(u8, name, ".app") or std.mem.indexOfScalar(u8, name, '.') == null,
        .other_unix => std.mem.endsWith(u8, name, ".appimage") or std.mem.indexOfScalar(u8, name, '.') == null,
    };
}

/// The emulator family name of a program file ("yuzu" for yuzu.exe or yuzu-cmd.exe, "eden" for
/// Eden-x86_64.AppImage), and whether the name is exactly the family's main program.
const EmulatorMatch = struct { family: []const u8, main_program: bool };

fn emulatorFamily(allocator: Allocator, file_name: []const u8) error{OutOfMemory}!?EmulatorMatch {
    const lower = try std.ascii.allocLowerString(allocator, file_name);
    if (!isProgramName(lower)) return null;
    const stem = lower[0 .. std.mem.indexOfScalar(u8, lower, '.') orelse lower.len];
    const base = stem[0 .. std.mem.indexOfAny(u8, stem, "-_ ") orelse stem.len];
    for (saves.emulator_exes) |family| {
        if (std.mem.eql(u8, base, family)) return EmulatorMatch{ .family = family, .main_program = std.mem.eql(u8, stem, family) };
    }
    return null;
}

/// The emulator program in `folder`: the family's main program before a helper (yuzu.exe before yuzu-cmd.exe).
fn findEmulatorIn(allocator: Allocator, env: *const Env, folder: []const u8) error{OutOfMemory}!?[]const u8 {
    const names = env.fs.listDirSorted(allocator, folder) catch return null;
    var fallback: ?[]const u8 = null;
    for (names) |name| {
        const match = (try emulatorFamily(allocator, name)) orelse continue;
        const full = try fsmod.join(allocator, &.{ folder, name });
        if (match.main_program) return full;
        // why: helpers like yuzu-cmd or yuzu-room aren't the window; only take one when nothing else is there
        const lower = try std.ascii.allocLowerString(allocator, name);
        if (fallback == null and std.mem.indexOf(u8, lower, "cmd") == null and std.mem.indexOf(u8, lower, "room") == null) fallback = full;
    }
    return fallback;
}

/// Program names of the Longshot launcher, per system (Nightly profiles are played through it).
const longshot_launcher_programs: []const []const u8 = switch (host.host_system) {
    .windows => &.{"LongshotLauncher.exe"},
    .macos => &.{ "LongshotLauncher.app", "Longshot Launcher.app" },
    .other_unix => &.{ "LongshotLauncher.AppImage", "LongshotLauncher", "longshot-launcher" },
};

/// Program names of a Triforce game, per system (Triforce supports Windows; the other names are guesses).
const triforce_programs: []const []const u8 = switch (host.host_system) {
    .windows => &.{"Triforce.exe"},
    .macos => &.{ "Triforce.app", "Triforce" },
    .other_unix => &.{ "Triforce", "Triforce.AppImage", "triforce" },
};

/// The first of `names` that exists in `folder`.
fn findProgramIn(allocator: Allocator, env: *const Env, folder: []const u8, names: []const []const u8) error{OutOfMemory}!?[]const u8 {
    for (names) |name| {
        const full = try fsmod.join(allocator, &.{ folder, name });
        if (env.fs.exists(full)) return full;
    }
    return null;
}

/// The Longshot launcher: the Longshot path set in the window when it is the launcher or its folder, else where it
/// installs (see the top of this file).
fn findLongshotLauncher(allocator: Allocator, env: *const Env, longshot_setting: []const u8) error{OutOfMemory}!?[]const u8 {
    const trimmed = std.mem.trim(u8, longshot_setting, " \t\"");
    if (trimmed.len > 0) {
        const lower_name = try std.ascii.allocLowerString(allocator, fsmod.basename(trimmed));
        const names_the_launcher = std.mem.indexOf(u8, lower_name, "launcher") != null;
        if (names_the_launcher and env.fs.exists(trimmed) and !env.fs.isDir(trimmed)) return try allocator.dupe(u8, trimmed);
        if (names_the_launcher and host.host_system == .macos and env.fs.isDir(trimmed) and std.ascii.endsWithIgnoreCase(trimmed, ".app")) return try allocator.dupe(u8, trimmed);
        if (env.fs.isDir(trimmed)) {
            if (try findProgramIn(allocator, env, trimmed, longshot_launcher_programs)) |in_folder| return in_folder;
        }
    }
    const install_folders: []const []const u8 = switch (host.host_system) {
        .windows => &.{try fsmod.join(allocator, &.{ try env.localAppData(allocator), "Programs", "LongshotLauncher" })},
        .macos => &.{ "/Applications", try fsmod.join(allocator, &.{ env.home(), "Applications" }) },
        .other_unix => &.{try fsmod.join(allocator, &.{ try env.xdgData(allocator), "longshot" })},
    };
    for (install_folders) |folder| {
        if (try findProgramIn(allocator, env, folder, longshot_launcher_programs)) |installed| return installed;
    }
    return null;
}

fn findLongshotIn(allocator: Allocator, env: *const Env, folder: []const u8) error{OutOfMemory}!?[]const u8 {
    for (longshot_programs) |name| {
        const full = try fsmod.join(allocator, &.{ folder, name });
        if (env.fs.exists(full)) return full;
    }
    return null;
}

/// A configured path that is the program itself (a file, or a macOS .app), or the folder it is in.
fn programFromSetting(allocator: Allocator, env: *const Env, setting: []const u8, kind: saves.TargetKind) error{OutOfMemory}!?[]const u8 {
    const trimmed = std.mem.trim(u8, setting, " \t\"");
    if (trimmed.len == 0) return null;
    const is_app_bundle = host.host_system == .macos and std.ascii.endsWithIgnoreCase(trimmed, ".app");
    if (env.fs.isFile(trimmed) or (is_app_bundle and env.fs.isDir(trimmed))) return try allocator.dupe(u8, trimmed);
    if (!env.fs.isDir(trimmed)) return null;
    return switch (kind) {
        .longshot => try findLongshotIn(allocator, env, trimmed),
        .longshot_nightly => try findProgramIn(allocator, env, trimmed, longshot_launcher_programs),
        .triforce => try findProgramIn(allocator, env, trimmed, triforce_programs),
        .emulator => try findEmulatorIn(allocator, env, trimmed),
    };
}

/// The program, arguments and folder to launch for output folder `out_dir`, or why there is none.
pub fn planLaunch(allocator: Allocator, env: *const Env, out_dir: []const u8, paths: LaunchPaths) error{OutOfMemory}!PlanResult {
    const out = std.mem.trim(u8, out_dir, " \t");
    const target = (try saves.targetFor(allocator, env, out)) orelse return .{
        .problem = "The output folder isn't a Longshot or Triforce mods folder or an emulator's load/0400486024DEC000 folder, so none of them would load the seed from there. Choose one as the output folder first (Auto Detect, next to Browse, finds them).",
    };
    var note: []const u8 = "";
    const program: []const u8 = switch (target.kind) {
        // the profile folder and the Triforce game folder both hold the mods folder
        .longshot_nightly => return planLongshotNightly(allocator, env, fsmod.dirname(target.mods), paths),
        .triforce => return planTriforce(allocator, env, fsmod.dirname(target.mods)),
        .longshot => blk: {
            // the game folder holds the mods folder: its program is the one that loads this seed
            const own_game_folder = fsmod.dirname(target.mods);
            const own_program = try findLongshotIn(allocator, env, own_game_folder);
            if (try programFromSetting(allocator, env, paths.longshot, .longshot)) |configured| {
                if (own_program != null and !fsmod.samePath(fsmod.dirname(configured), own_game_folder)) {
                    note = try std.fmt.allocPrint(allocator, "note: the Longshot path set ({s}) isn't the game whose mods folder is the output folder ({s}); that game won't load this seed", .{ configured, own_game_folder });
                }
                break :blk configured;
            }
            if (paths.longshot.len > 0) {
                return .{ .problem = try std.fmt.allocPrint(allocator, "No Longshot program was found at the Longshot path:\n{s}\n\nChoose the Longshot game folder (the one with longshot.exe and the mods folder) or the program itself, or clear the field to use the game next to the output folder.", .{paths.longshot}) };
            }
            break :blk own_program orelse return .{
                .problem = try std.fmt.allocPrint(allocator, "No Longshot program was found next to the output folder (in {s}). Set the Longshot path to the game folder or the program.", .{own_game_folder}),
            };
        },
        .emulator => blk: {
            if (try programFromSetting(allocator, env, paths.emulator, .emulator)) |configured| break :blk configured;
            if (paths.emulator.len > 0) {
                return .{ .problem = try std.fmt.allocPrint(allocator, "No emulator program was found at the emulator path:\n{s}\n\nChoose the emulator's program (yuzu, Eden, Citron, Lichii, Ryujinx...) or the folder it is in.", .{paths.emulator}) };
            }
            if (target.exe_dir.len > 0) {
                if (try findEmulatorIn(allocator, env, target.exe_dir)) |portable| break :blk portable;
            }
            return .{ .problem = "The emulator program wasn't found (only a portable emulator, with its user folder next to the program, is found by itself). Set the emulator path to its program or the folder it is in." };
        },
    };

    var argv: std.ArrayList([]const u8) = .empty;
    const is_app_bundle = host.host_system == .macos and std.ascii.endsWithIgnoreCase(program, ".app");
    if (is_app_bundle) try argv.appendSlice(allocator, &.{ "open", "-a", program });
    if (!is_app_bundle) try argv.append(allocator, program);
    const game = std.mem.trim(u8, paths.emulator_game, " \t\"");
    if (target.kind == .emulator and game.len > 0) {
        if (!env.fs.exists(game)) return .{ .problem = try std.fmt.allocPrint(allocator, "The emulator game file wasn't found:\n{s}", .{game}) };
        if (is_app_bundle) try argv.append(allocator, "--args");
        // why: Ryujinx (and Ryubing) take the game as their only argument; the yuzu family wants -g <game>
        const family = (try emulatorFamily(allocator, fsmod.basename(program))) orelse EmulatorMatch{ .family = "", .main_program = false };
        const takes_bare_path = std.mem.eql(u8, family.family, "ryujinx") or std.mem.eql(u8, family.family, "ryubing");
        if (!takes_bare_path) try argv.append(allocator, "-g");
        try argv.append(allocator, game);
    }
    return .{ .ready = .{
        .kind = target.kind,
        .argv = argv.items,
        .working_dir = fsmod.dirname(program),
        .program = program,
        .note = note,
    } };
}

/// Plays a Longshot Nightly profile through the launcher (see the top of this file).
fn planLongshotNightly(allocator: Allocator, env: *const Env, profile_folder: []const u8, paths: LaunchPaths) error{OutOfMemory}!PlanResult {
    const launcher_program = (try findLongshotLauncher(allocator, env, paths.longshot)) orelse return .{
        .problem = "The output folder is a Longshot Nightly profile's mods folder. Nightly profiles are played through the Longshot launcher, but it wasn't found where it installs. Set the Longshot path (General Settings tab, Launch Game card) to the LongshotLauncher program.",
    };
    var argv: std.ArrayList([]const u8) = .empty;
    const is_app_bundle = host.host_system == .macos and std.ascii.endsWithIgnoreCase(launcher_program, ".app");
    if (is_app_bundle) {
        try argv.appendSlice(allocator, &.{ "open", "-a", launcher_program, "--args" });
    } else {
        try argv.append(allocator, launcher_program);
    }
    try argv.appendSlice(allocator, &.{ "--play", "--profile", profile_folder });
    if (try longshotLauncherStableImportBlocker(allocator, env)) |linked_save_folder| {
        return .{ .problem = try std.fmt.allocPrint(allocator, "The Longshot launcher can't start Nightly profiles from a shortcut right now, so Launch Game would only show the launcher's error.\n\nThe launcher is still trying to copy your Longshot (stable) saves into its profiles, and it stops because this folder is a link to another folder instead of a regular folder:\n{s}\n\nTry starting the profile from the Longshot launcher's own window instead. This is a problem in the Longshot launcher: Goggles of Truth leaves that folder alone, because your stable saves are in it.", .{linked_save_folder}) };
    }
    return .{ .ready = .{
        .kind = .longshot_nightly,
        .argv = argv.items,
        .working_dir = fsmod.dirname(launcher_program),
        .program = launcher_program,
        .profile_folder = profile_folder,
    } };
}

/// The Longshot launcher (seen with nightly-251, Dec 2026) copies the stable game's saves into its profiles once, and
/// records that in <launcher home>/stable-saves-v1.json ({"complete": false, "sources": [...]} until it is done).
/// While that copy isn't complete, every `--play` start (shortcuts, Steam tiles, Launch Game) tries it again first,
/// and it refuses a stable game whose user/save (or user/save-work) is a link instead of a regular folder: it shows
/// "<game>\user\save must be a regular folder." and plays nothing. Longshot stable itself can leave user/save as a
/// junction to %APPDATA%\Longshot\save (found on disk), so this happens on real installs.
/// Returns that linked folder when the launcher would refuse, so Launch Game can explain it instead; null otherwise.
fn longshotLauncherStableImportBlocker(allocator: Allocator, env: *const Env) error{OutOfMemory}!?[]const u8 {
    var import_pending = false;
    for (try longshot.launcherDirs(allocator, env)) |launcher_home| {
        const record = longshot.readJson(allocator, env, try fsmod.join(allocator, &.{ launcher_home, "stable-saves-v1.json" })) orelse continue;
        if (record != .object) continue;
        const complete = record.object.get("complete") orelse continue;
        if (complete == .bool and !complete.bool) import_pending = true;
    }
    if (!import_pending) return null;
    for (try longshot.findBuilds(allocator, env)) |stable_build| {
        for ([_][]const u8{ "save", "save-work" }) |save_folder_name| {
            const save_folder = try fsmod.join(allocator, &.{ stable_build.folder, "user", save_folder_name });
            if (env.fs.isLink(save_folder)) return save_folder;
        }
    }
    return null;
}

/// Starts the Triforce game whose mods folder is the output folder.
fn planTriforce(allocator: Allocator, env: *const Env, game_folder: []const u8) error{OutOfMemory}!PlanResult {
    const program = (try findProgramIn(allocator, env, game_folder, triforce_programs)) orelse return .{
        .problem = try std.fmt.allocPrint(allocator, "No Triforce program was found next to the output folder (in {s}). Finish building the game with the Triforce launcher first.", .{game_folder}),
    };
    var argv: std.ArrayList([]const u8) = .empty;
    const is_app_bundle = host.host_system == .macos and std.ascii.endsWithIgnoreCase(program, ".app");
    if (is_app_bundle) {
        try argv.appendSlice(allocator, &.{ "open", "-a", program });
    } else {
        try argv.append(allocator, program);
    }
    return .{ .ready = .{
        .kind = .triforce,
        .argv = argv.items,
        .working_dir = game_folder,
        .program = program,
    } };
}

pub const LaunchError = error{LaunchFailed};

/// Starts the plan's program, detached (its output isn't read). The error name says why it failed.
/// The in-game overlay's environment goes with it (`overlayEnvironment`).
pub fn launch(env: *const Env, plan: LaunchPlan) LaunchError!void {
    var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer scratch.deinit();
    // why carry on without it: the game still plays, only without the overlay
    const environ_with_overlay = overlayEnvironment(scratch.allocator(), env, plan) catch null;
    _ = std.process.spawn(env.fs.io, .{
        .argv = plan.argv,
        .cwd = .{ .path = plan.working_dir },
        .environ_map = environ_with_overlay,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    }) catch return error.LaunchFailed;
}

/// The environment the plan's program gets for the in-game overlay (platform/overlayinstall.zig says why), or null
/// for the randomizer's own environment unchanged:
///   - Longshot Nightly with the overlay installed for the profile (its goggles_overlay folder): Windows,
///     VK_ADD_LAYER_PATH (that folder) and VK_INSTANCE_LAYERS (the layer), each added to what is there already, so
///     every build of the profile loads the overlay, even one the launcher makes at this very start; Linux,
///     GOGGLES_OVERLAY_FOLDER (that folder), which the layer reads its overlay_config.toml from.
///   - Linux, when the overlay's layer is installed for this user: GOGGLES_OVERLAY=1, which is what switches the layer
///     on; in a game without the overlay installed the layer only passes calls on.
/// In `allocator` (an arena).
pub fn overlayEnvironment(allocator: Allocator, env: *const Env, plan: LaunchPlan) error{OutOfMemory}!?*const std.process.Environ.Map {
    const linux_layer_installed = host.host_system == .other_unix and overlayinstall.linuxLayerInstalled(allocator, env);
    const profile_overlay_folder: ?[]const u8 = if (plan.kind == .longshot_nightly and plan.profile_folder.len > 0)
        try overlayinstall.installedProfileOverlayFolder(allocator, env, plan.profile_folder)
    else
        null;
    if (!linux_layer_installed and profile_overlay_folder == null) return null;

    const environ_copy = try allocator.create(std.process.Environ.Map);
    environ_copy.* = try env.environ.clone(allocator);
    if (linux_layer_installed) try environ_copy.put(overlayinstall.linux_enable_variable, "1");
    if (profile_overlay_folder) |overlay_folder| switch (host.host_system) {
        .windows => {
            try putAddedToList(allocator, environ_copy, "VK_ADD_LAYER_PATH", overlay_folder);
            try putAddedToList(allocator, environ_copy, "VK_INSTANCE_LAYERS", overlayinstall.layer_name);
        },
        .other_unix => try environ_copy.put(overlayinstall.linux_overlay_folder_variable, overlay_folder),
        .macos => {},
    };
    return environ_copy;
}

/// Sets variable `name` of `environ_map` to `entry` after what it holds already (";" between them, as Windows'
/// Vulkan loader reads lists); an entry already listed isn't added twice.
fn putAddedToList(allocator: Allocator, environ_map: *std.process.Environ.Map, name: []const u8, entry: []const u8) error{OutOfMemory}!void {
    const existing = environ_map.get(name) orelse "";
    var listed_entries = std.mem.splitScalar(u8, existing, ';');
    while (listed_entries.next()) |listed| {
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, listed, " "), entry)) return;
    }
    const value = if (existing.len == 0) entry else try std.fmt.allocPrint(allocator, "{s};{s}", .{ existing, entry });
    try environ_map.put(name, value);
}

test "the output folder picks the program" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = root };
    const program_suffix = switch (host.host_system) {
        .windows => ".exe",
        .macos => ".app",
        .other_unix => ".AppImage",
    };

    // a Longshot game folder: its program is next to the mods folder
    const game = try fsmod.join(a, &.{ root, "Longshot" });
    const mods = try fsmod.join(a, &.{ game, "mods" });
    try env.fs.makePath(mods);
    try env.fs.writeAll(try fsmod.join(a, &.{ game, "longshot_version.txt" }), "version=v3.1.1\n");
    try env.fs.writeAll(try fsmod.join(a, &.{ game, longshot_programs[0] }), "");
    const longshot_plan = (try planLaunch(a, &env, mods, .{})).ready;
    try std.testing.expectEqual(LaunchKind.longshot, longshot_plan.kind);
    try std.testing.expectEqualStrings(longshot_programs[0], fsmod.basename(longshot_plan.program));

    // a portable emulator: the main program, not its command-line helper, and the game booted with -g
    const emulator = try fsmod.join(a, &.{ root, "Eden" });
    const load = try fsmod.join(a, &.{ emulator, "user", "load", saves.title_id });
    try env.fs.makePath(load);
    try env.fs.writeAll(try fsmod.join(a, &.{ emulator, "eden-cmd" ++ program_suffix }), "");
    try env.fs.writeAll(try fsmod.join(a, &.{ emulator, "eden" ++ program_suffix }), "");
    const game_file = try fsmod.join(a, &.{ root, "game.nsp" });
    try env.fs.writeAll(game_file, "");
    const emulator_plan = (try planLaunch(a, &env, load, .{ .emulator_game = game_file })).ready;
    try std.testing.expectEqual(LaunchKind.emulator, emulator_plan.kind);
    try std.testing.expectEqualStrings("eden" ++ program_suffix, fsmod.basename(emulator_plan.program));
    try std.testing.expectEqualStrings("-g", emulator_plan.argv[emulator_plan.argv.len - 2]);
    try std.testing.expectEqualStrings(game_file, emulator_plan.argv[emulator_plan.argv.len - 1]);

    // a Longshot Nightly profile: played through the launcher set as the Longshot path, with its profile folder
    const profile = try fsmod.join(a, &.{ root, "data", "profiles", "default" });
    const profile_mods = try fsmod.join(a, &.{ profile, "mods" });
    try env.fs.makePath(profile_mods);
    try env.fs.writeAll(try fsmod.join(a, &.{ profile, "profile.json" }), "{\"name\":\"Default\"}");
    const launcher_folder = try fsmod.join(a, &.{ root, "LongshotLauncher" });
    try env.fs.makePath(launcher_folder);
    try env.fs.writeAll(try fsmod.join(a, &.{ launcher_folder, longshot_launcher_programs[0] }), "");
    const nightly_plan = (try planLaunch(a, &env, profile_mods, .{ .longshot = launcher_folder })).ready;
    try std.testing.expectEqual(LaunchKind.longshot_nightly, nightly_plan.kind);
    try std.testing.expectEqualStrings(longshot_launcher_programs[0], fsmod.basename(nightly_plan.program));
    try std.testing.expectEqualStrings("--profile", nightly_plan.argv[nightly_plan.argv.len - 2]);
    try std.testing.expect(fsmod.samePath(try env.fs.absolute(a, profile), nightly_plan.argv[nightly_plan.argv.len - 1]));
    // the overlay installed for the profile: Launch Game hands the game its folder (every build loads it)
    try std.testing.expect(try overlayEnvironment(a, &env, nightly_plan) == null or host.host_system == .other_unix);
    const profile_overlay = try fsmod.join(a, &.{ profile, overlayinstall.installed_overlay_folder_name });
    try env.fs.makePath(profile_overlay);
    try env.fs.writeAll(try fsmod.join(a, &.{ profile_overlay, overlayinstall.layer_manifest_file_name }), "{}");
    try env.fs.writeAll(try fsmod.join(a, &.{ profile_overlay, overlayinstall.config_file_name }), "");
    try environ.put("VK_INSTANCE_LAYERS", "VK_LAYER_other");
    const overlay_environ = (try overlayEnvironment(a, &env, nightly_plan)).?;
    switch (host.host_system) {
        .windows => {
            try std.testing.expectEqualStrings("VK_LAYER_other;" ++ overlayinstall.layer_name, overlay_environ.get("VK_INSTANCE_LAYERS").?);
            try std.testing.expect(fsmod.samePath(try env.fs.absolute(a, profile_overlay), overlay_environ.get("VK_ADD_LAYER_PATH").?));
        },
        .other_unix => try std.testing.expect(fsmod.samePath(try env.fs.absolute(a, profile_overlay), overlay_environ.get(overlayinstall.linux_overlay_folder_variable).?)),
        .macos => {},
    }
    // the randomizer's own environment is left as it was
    try std.testing.expectEqualStrings("VK_LAYER_other", environ.get("VK_INSTANCE_LAYERS").?);
    // no launcher found (nothing installed in this test's empty environment): a plain explanation, not a guess
    try std.testing.expect((try planLaunch(a, &env, profile_mods, .{})) == .problem);

    // a Triforce game: its program next to the mods folder
    const triforce = try fsmod.join(a, &.{ root, "Triforce" });
    const triforce_mods = try fsmod.join(a, &.{ triforce, "mods" });
    try env.fs.makePath(triforce_mods);
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, "triforce_version.txt" }), "version=v0.9.0\n");
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, triforce_programs[0] }), "");
    const triforce_plan = (try planLaunch(a, &env, triforce_mods, .{})).ready;
    try std.testing.expectEqual(LaunchKind.triforce, triforce_plan.kind);
    try std.testing.expectEqualStrings(triforce_programs[0], fsmod.basename(triforce_plan.program));

    // a plain folder: nothing to launch
    try std.testing.expect((try planLaunch(a, &env, root, .{})) == .problem);
    // a Longshot path that holds no Longshot: refused, not guessed
    try std.testing.expect((try planLaunch(a, &env, mods, .{ .longshot = emulator })) == .problem);
}

test "a Nightly launch is explained instead when the launcher's stable-saves copy would refuse a linked save folder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try absoluteTestPath(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    var environ = std.process.Environ.Map.init(a);
    const launcher_home = try fsmod.join(a, &.{ root, "LongshotLauncher" });
    try environ.put("LONGSHOT_LAUNCHER_HOME", launcher_home);
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = root };

    // the launcher, a Nightly profile, and a stable game (listed in builds.json) with a regular user/save folder
    try env.fs.makePath(launcher_home);
    try env.fs.writeAll(try fsmod.join(a, &.{ launcher_home, longshot_launcher_programs[0] }), "");
    const profile = try fsmod.join(a, &.{ root, "data", "profiles", "default" });
    const profile_mods = try fsmod.join(a, &.{ profile, "mods" });
    try env.fs.makePath(profile_mods);
    try env.fs.writeAll(try fsmod.join(a, &.{ profile, "profile.json" }), "{\"name\":\"Default\"}");
    const stable_game = try fsmod.join(a, &.{ root, "stable", "v3.2.0" });
    try env.fs.makePath(try fsmod.join(a, &.{ stable_game, "mods" }));
    try env.fs.writeAll(try fsmod.join(a, &.{ stable_game, "longshot_version.txt" }), "version=v3.2.0\n");
    const builds_json = try std.json.Stringify.valueAlloc(a, .{ .builds = .{.{ .name = "v3.2.0", .folder = stable_game }} }, .{});
    try env.fs.writeAll(try fsmod.join(a, &.{ launcher_home, "builds.json" }), builds_json);
    const real_saves = try fsmod.join(a, &.{ root, "Roaming", "Longshot", "save" });
    try env.fs.makePath(real_saves);
    try env.fs.makePath(try fsmod.join(a, &.{ stable_game, "user", "save" }));
    const paths = LaunchPaths{ .longshot = launcher_home };

    // the copy isn't finished, but the save folder is a regular folder: the launcher copies it, so launch
    const import_record = try fsmod.join(a, &.{ launcher_home, "stable-saves-v1.json" });
    try env.fs.writeAll(import_record, "{\"complete\": false, \"sources\": []}");
    try std.testing.expect((try planLaunch(a, &env, profile_mods, paths)) == .ready);

    // user/save is a link to the real saves: the launcher would refuse, so explain it (where links can be made here)
    const linked_save = try fsmod.join(a, &.{ stable_game, "user", "save" });
    try env.fs.deleteTree(linked_save);
    std.Io.Dir.cwd().symLink(std.testing.io, real_saves, linked_save, .{ .is_directory = true }) catch return error.SkipZigTest;
    try std.testing.expect(env.fs.isLink(linked_save));
    const refused = try planLaunch(a, &env, profile_mods, paths);
    try std.testing.expect(refused == .problem);
    try std.testing.expect(std.mem.indexOf(u8, refused.problem, linked_save) != null);

    // the copy is finished: the launcher no longer looks at the stable game
    try env.fs.writeAll(import_record, "{\"complete\": true, \"sources\": []}");
    try std.testing.expect((try planLaunch(a, &env, profile_mods, paths)) == .ready);
}

fn absoluteTestPath(allocator: Allocator, path: []const u8) ![]const u8 {
    return fsmod.Fs.init(std.testing.io).absolute(allocator, path);
}

test "emulator program names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const program_suffix = switch (host.host_system) {
        .windows => ".exe",
        .macos => ".app",
        .other_unix => ".AppImage",
    };
    const main = (try emulatorFamily(a, "Eden" ++ program_suffix)).?;
    try std.testing.expectEqualStrings("eden", main.family);
    try std.testing.expect(main.main_program);
    const helper = (try emulatorFamily(a, "yuzu-cmd" ++ program_suffix)).?;
    try std.testing.expectEqualStrings("yuzu", helper.family);
    try std.testing.expect(!helper.main_program);
    try std.testing.expect((try emulatorFamily(a, "notepad" ++ program_suffix)) == null);
    try std.testing.expect((try emulatorFamily(a, "yuzu.ini")) == null);
}
