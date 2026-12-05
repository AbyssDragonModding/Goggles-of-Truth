//! "Install to game" (the Checklist tab's button): puts the in-game checklist overlay into the game that the
//! output folder (a mods folder) belongs to. Only Longshot (stable and Nightly) and Triforce can load it.
//!
//! ---------------------------------------------------------------------------------------------------------------
//! How the overlay gets into the game, and why (checked on this computer, Windows 11, December 2026: Longshot
//! nightly-979 and v3.2.0, Triforce v0.9.0)
//!
//! Both are native PC builds of the game, not emulators. Neither has a plugin, add-on or native-mod loader:
//!   - Longshot's mods are only romfs, exefs patches (.ips/.pchtxt) and cheats ("a mod: <name>\romfs, <name>\exefs
//!     or <name>\cheats", its own log). It has its own ReShade FX runtime built in (shaders and presets only, not
//!     ReShade's add-on API), and its own Dear ImGui menus.
//!   - Triforce's mods are romfs folders (triforce_mods.ini only switches them on and off).
//! So the overlay uses the one official way to add drawing to a Vulkan program: a Vulkan layer. Both games draw
//! with Vulkan (longshot_vk.dll, triforce_vk.dll) and load the Vulkan loader themselves at run time.
//!
//! Windows: a Vulkan layer is only loaded when the loader is told about it. Registering it for the whole computer
//! (an "implicit" layer in the registry) would load it into every Vulkan program and game the player runs, so it is
//! enabled for the game's process only, through the loader's environment variables VK_ADD_LAYER_PATH and
//! VK_INSTANCE_LAYERS. Those must be set inside the game before it starts Vulkan, so a small loader DLL does that:
//!   - Both game programs import winmm.dll (timeBeginPeriod, waveOut...). winmm.dll is not one of Windows' "known
//!     DLLs", so Windows loads the one next to the program first. Our winmm.dll (overlay/platform/windows/
//!     winmm_proxy.zig) passes every winmm function on to Windows' own winmm.dll and sets the two variables.
//!     No game file is changed, and deleting winmm.dll and the goggles_overlay folder removes the overlay.
//!   - Not DLL injection into a running process (needs a separate injector program and looks like cheating
//!     software to antivirus programs), and not hooking vkQueuePresentKHR by patching code (breaks whenever the
//!     game's renderer changes): the layer sits in Vulkan's own call chain.
//!
//! Linux: there is no winmm.dll trick (a Linux program finds its libraries through the system). The ways in, and
//! why this one:
//!   - LD_PRELOAD of the overlay library: it would have to replace vkGetInstanceProcAddr, but the games (and the
//!     Vulkan loader inside an AppImage) open libvulkan with dlopen and look the functions up with dlsym on that
//!     handle, which LD_PRELOAD never sees, so it would also have to replace dlsym itself. It would also go into
//!     every program the game's launcher starts (the AppImage runtime, shell scripts, helpers), and glibc drops it
//!     for some programs. Fragile, and not the loader's way.
//!   - A Vulkan layer the loader finds by itself (what this does): the same layer as on Windows, in Vulkan's own call
//!     chain. Its manifest is a user-wide "implicit" layer ($XDG_DATA_HOME/vulkan/implicit_layer.d, the way MangoHud
//!     is installed) with an `enable_environment` (GOGGLES_OVERLAY=1): the loader loads it ONLY into programs
//!     started with that variable, so no other Vulkan program or game of the user ever sees it. Every Vulkan loader
//!     since 2016 honours enable_environment, including one bundled inside an AppImage (it still reads the user's
//!     implicit_layer.d). An environment variable also passes from a launcher to the game it starts (the Longshot
//!     launcher hands the game its own environment plus HOS_MODS...). VK_INSTANCE_LAYERS would pass on too, but needs
//!     the layer's folder in VK_ADD_LAYER_PATH as well (only loaders from 2022 on).
//! So Install to game writes, besides the layer: a start script (play_with_goggles_overlay.sh, next to the mods folder:
//! the game folder, or a Nightly profile's folder) that sets the variable and starts the game the way Launch Game
//! does (Longshot: its `longshot` program; Longshot Nightly: `LongshotLauncher.AppImage --play --profile <profile>`;
//! Triforce: its AppImage), and a menu entry for it ($XDG_DATA_HOME/applications). Launch Game in the randomizer sets
//! the variable too. Steam: the launch option `GOGGLES_OVERLAY=1 %command%`. Inside the game the layer still checks
//! that this game has the overlay installed (goggles_overlay/overlay_config.toml: GOGGLES_OVERLAY_FOLDER from the
//! script, else next to the program, one folder up for bin/longshot, or next to $APPIMAGE); elsewhere it only passes
//! calls on. GOGGLES_OVERLAY_DISABLE=1 switches it off (`disable_environment`, required of implicit layers).
//!   - Flatpak: a Flatpak sandbox sees neither the user's implicit_layer.d nor the library, and doesn't pass the
//!     user's environment in, so a game installed as a Flatpak is refused with a notice (neither game is known to
//!     ship one). Input works with X11 and XWayland, not with a native Wayland window (overlay/platform/linux/
//!     xcb_input.cpp says why). Not run on a Linux computer yet: built and checked by cross-compiling only.
//!
//! Files, Windows (in the game folder, the folder holding longshot.exe, longshot-game.exe or Triforce.exe):
//!   winmm.dll                                  the loader (overlay/platform/windows/winmm_proxy.zig)
//!   goggles_overlay/goggles_overlay.dll         the layer and the overlay (overlay/*.cpp, overlay/OverlayModel.zig)
//!   goggles_overlay/goggles_overlay_layer.json  the layer's manifest for the Vulkan loader
//!   goggles_overlay/overlay_config.toml         where the randomizer is and which mods folders the game plays
//! Longshot Nightly, also <profile folder>/goggles_overlay/ (the same three files, no winmm.dll): see below.
//! Files, Linux:
//!   $XDG_DATA_HOME/goggles_overlay/libgoggles_overlay.so          the layer and the overlay (one for every game)
//!   $XDG_DATA_HOME/vulkan/implicit_layer.d/goggles_overlay.json   the layer's manifest (only with GOGGLES_OVERLAY=1)
//!   <game folder>/goggles_overlay/overlay_config.toml             this game has the overlay
//!   <mods folder>/../play_with_goggles_overlay.sh                  starts the game with the overlay
//!   $XDG_DATA_HOME/applications/goggles-overlay-<id>.desktop      the same, in the desktop's menu
//! A Longshot Nightly build folder (<data>/versions/<id>/builds/<name>) is shared by every profile playing that
//! version, so its overlay_config.toml lists every profile's mods folder installed for; the overlay picks the one
//! the launcher handed the game (HOS_MODS / LONGSHOT_PROFILE).
//!
//! Longshot Nightly from nightly-1075 on (checked with nightly-1103-5dffd615, December 2026): the game program is
//! longshot-game.exe (no longshot.exe any more), and the launcher builds one folder per set of mods switched on,
//! builds/<hash of the mods>, the moment a profile is played with a set it has no build for. So a new seed (a new set
//! of mods) plays from a brand-new folder that has no winmm.dll, and the overlay never started. The game still
//! imports winmm.dll, and the launcher hands the game its own environment (seen in the running game: our
//! VK_ADD_LAYER_PATH, VK_INSTANCE_LAYERS and the launcher's LONGSHOT_* variables side by side). So:
//!   - Install to game puts the overlay into every build folder there is (longshot.exe or longshot-game.exe), as
//!     before: a build played from Longshot's own launcher has it.
//!   - It also puts the overlay (not winmm.dll) into the profile's own folder, <data>/profiles/<id>/goggles_overlay,
//!     which no rebuild touches. Launch Game starts the launcher with VK_ADD_LAYER_PATH (that folder) and
//!     VK_INSTANCE_LAYERS (the layer) set, so every build of the profile, even one made at that very start, loads the
//!     overlay (launcher.zig). winmm.dll then sees the layer already asked for and leaves the variables alone, so
//!     the layer is never loaded twice. Linux: Launch Game and the start script name that folder in
//!     GOGGLES_OVERLAY_FOLDER instead.
//!   - A build made by Longshot's own launcher after Install to game (a new seed played without Launch Game) has no
//!     overlay until Install to game is pressed again: nothing of ours runs while that launcher puts a build together.
//!
//! Which systems: Windows x64 (the games are x64 programs; on Windows on Arm they run emulated, and the x64 overlay
//! runs with them) and Linux x86_64 / aarch64 with glibc. macOS: neither game runs there.
//! ---------------------------------------------------------------------------------------------------------------

const std = @import("std");
const String = @import("string").String;
const fsmod = @import("../core/fs.zig");
const toml = @import("../formats/toml.zig");
const Env = @import("Env.zig");
const host = @import("host.zig");
const saves = @import("saves.zig");
const longshot = @import("longshot.zig");
const launcher = @import("launcher.zig");
const Allocator = std.mem.Allocator;

/// The folder next to the randomizer that holds the built overlay files (build.zig installs them there).
pub const built_overlay_folder_name = "overlay";
/// The folder made in the game folder.
pub const installed_overlay_folder_name = "goggles_overlay";
pub const loader_file_name = "winmm.dll";
pub const overlay_library_file_name = "goggles_overlay.dll";
pub const layer_manifest_file_name = "goggles_overlay_layer.json";
/// Linux: the layer's library, and its implicit-layer manifest
pub const linux_library_file_name = "libgoggles_overlay.so";
pub const linux_manifest_file_name = "goggles_overlay.json";
/// Linux: the variable that switches the implicit layer off (=1)
pub const linux_disable_variable = "GOGGLES_OVERLAY_DISABLE";
/// Linux: the variable that switches the layer on for one program (=1): the loader loads it only then
pub const linux_enable_variable = "GOGGLES_OVERLAY";
/// Linux: the game's goggles_overlay folder, set by the start script (the layer looks there first)
pub const linux_overlay_folder_variable = "GOGGLES_OVERLAY_FOLDER";
/// Linux: the start script, next to the mods folder
pub const linux_start_script_name = "play_with_goggles_overlay.sh";
pub const config_file_name = "overlay_config.toml";
/// The overlay's own settings (which windows show, the hotkey), in the randomizer's folder next to user_settings.toml.
pub const settings_file_name = "overlay_settings.toml";
/// Each check's area and placed objects from the last game scan (written by the window, read by the overlay).
pub const locations_file_name = "checklist_locations.tsv";
/// The Vulkan layer's name (the same in goggles_overlay_layer.json and the loader).
pub const layer_name = "VK_LAYER_GOGGLES_overlay";
/// Text only our winmm.dll holds: tells it apart from another mod's winmm.dll, which is never replaced.
pub const loader_marker = "GogglesOfTruthOverlayLoader";

/// The games the overlay can go into.
pub const OverlayGameKind = enum {
    longshot,
    longshot_nightly,
    triforce,

    pub fn displayName(kind: OverlayGameKind) []const u8 {
        return switch (kind) {
            .longshot => "Longshot",
            .longshot_nightly => "Longshot (Nightly)",
            .triforce => "Triforce",
        };
    }
};

pub const InstallError = error{
    OutOfMemory,
    /// the overlay is made for Windows and Linux only (see the top of this file)
    OverlaySystemUnsupported,
    /// the output folder is empty, or isn't a Longshot or Triforce mods folder (an emulator's, or any other folder)
    NotLongshotOrTriforce,
    /// the mods folder is Longshot's or Triforce's, but its game program wasn't found (not built yet)
    GameProgramNotFound,
    /// the randomizer's overlay folder is missing a file (a build without the overlay)
    OverlayFilesMissing,
    /// the game folder has a winmm.dll from another mod: it is left alone
    OtherLoaderPresent,
    /// a file couldn't be written into the game folder (the game is running, or no permission)
    GameFolderNotWritable,
    /// Linux: the game is a Flatpak, whose sandbox can't see the overlay (see the top of this file)
    OverlayFlatpakUnsupported,
};

/// Where the overlay goes for one mods folder.
pub const OverlayTarget = struct {
    kind: OverlayGameKind,
    /// the mods folder (absolute)
    mods_folder: []const u8,
    /// every game folder to install into (one, or each build of a Nightly profile's version; none yet for a Nightly
    /// profile that was never played)
    game_folders: []const []const u8,
    /// Longshot Nightly: the profile's own goggles_overlay folder, which Launch Game points the game at (see the top
    /// of this file); "" for the other games
    profile_overlay_folder: []const u8 = "",
};

/// What `install` did. In the allocator given to it.
pub const InstallReport = struct {
    kind: OverlayGameKind,
    game_folders: []const []const u8,
    /// Longshot Nightly: the profile's own goggles_overlay folder (every build Launch Game starts loads it); "" else
    profile_overlay_folder: []const u8 = "",
    /// Linux: the script that starts the game with the overlay ("" on Windows, where the game always has it, and when
    /// the game's program wasn't found to write one)
    start_script: []const u8 = "",
    /// Linux: the desktop menu entry for the script ("" when none could be written)
    menu_entry: []const u8 = "",
};

/// The game program's names per kind, on this system (paths inside the game folder). Linux: Longshot's game is
/// bin/longshot (its docs/user/advanced.md); Triforce's Linux build is an AppImage (the names launcher.zig knows).
fn gameProgramNames(kind: OverlayGameKind) []const []const u8 {
    return switch (host.host_system) {
        .windows => switch (kind) {
            // longshot-game.exe: Longshot Nightly's game program from nightly-1075 on (see the top of this file)
            .longshot, .longshot_nightly => &.{ "longshot.exe", "longshot-game.exe" },
            .triforce => &.{"Triforce.exe"},
        },
        .macos, .other_unix => switch (kind) {
            // longshot-game: the Linux name of Nightly's renamed game program (a guess from the Windows name)
            .longshot, .longshot_nightly => &.{ "longshot", "bin/longshot", "Longshot", "longshot.x86_64", "longshot-game", "bin/longshot-game" },
            .triforce => &.{ "Triforce", "Triforce.AppImage", "triforce" },
        },
    };
}

/// The game folders the overlay goes into for mods folder `mods_folder`. Errors: NotLongshotOrTriforce,
/// GameProgramNotFound (never for a Longshot Nightly profile: its own folder takes the overlay before any build).
pub fn targetFor(allocator: Allocator, env: *const Env, mods_folder: []const u8) InstallError!OverlayTarget {
    const trimmed = std.mem.trim(u8, mods_folder, " \t");
    const target = (try saves.targetFor(allocator, env, trimmed)) orelse return error.NotLongshotOrTriforce;
    const kind: OverlayGameKind = switch (target.kind) {
        .longshot => .longshot,
        .longshot_nightly => .longshot_nightly,
        .triforce => .triforce,
        else => return error.NotLongshotOrTriforce,
    };
    var game_folders: std.ArrayList([]const u8) = .empty;
    var profile_overlay_folder: []const u8 = "";
    switch (kind) {
        // the game program sits next to the mods folder
        .longshot, .triforce => {
            const game_folder = fsmod.dirname(target.mods);
            if (hasGameProgram(allocator, env, game_folder, kind)) try game_folders.append(allocator, game_folder);
        },
        // <data>/profiles/<id>/mods -> profile.json "version" -> <data>/versions/<version>/builds/<each build>
        .longshot_nightly => {
            const profile_folder = fsmod.dirname(target.mods);
            profile_overlay_folder = try profileOverlayFolder(allocator, profile_folder);
            const data_folder = fsmod.dirname(fsmod.dirname(profile_folder));
            const profile_file = try fsmod.join(allocator, &.{ profile_folder, "profile.json" });
            const version_id: []const u8 = blk: {
                const profile = longshot.readJson(allocator, env, profile_file) orelse break :blk "";
                if (profile != .object) break :blk "";
                break :blk longshot.jsonString(profile.object, "version") orelse "";
            };
            if (version_id.len > 0) {
                const builds_folder = try fsmod.join(allocator, &.{ data_folder, "versions", version_id, "builds" });
                const build_names = env.fs.listDirSorted(allocator, builds_folder) catch &.{};
                for (build_names) |build_name| {
                    const build_folder = try fsmod.join(allocator, &.{ builds_folder, build_name });
                    if (hasGameProgram(allocator, env, build_folder, kind)) try game_folders.append(allocator, build_folder);
                }
            }
        },
    }
    if (game_folders.items.len == 0 and kind != .longshot_nightly) return error.GameProgramNotFound;
    return .{ .kind = kind, .mods_folder = target.mods, .game_folders = game_folders.items, .profile_overlay_folder = profile_overlay_folder };
}

/// A Longshot Nightly profile's own goggles_overlay folder (`profile_folder`: <data>/profiles/<id>). In `allocator`.
pub fn profileOverlayFolder(allocator: Allocator, profile_folder: []const u8) error{OutOfMemory}![]const u8 {
    return fsmod.join(allocator, &.{ profile_folder, installed_overlay_folder_name });
}

/// The overlay folder Launch Game points a Longshot Nightly profile's game at (`profile_folder`: the folder of the
/// profile's mods folder), when Install to game put the overlay there: on Windows its layer manifest, on Linux its
/// overlay_config.toml (the library is the user's). Null when it isn't installed for this profile. In `allocator`.
pub fn installedProfileOverlayFolder(allocator: Allocator, env: *const Env, profile_folder: []const u8) error{OutOfMemory}!?[]const u8 {
    const overlay_folder = try profileOverlayFolder(allocator, profile_folder);
    const marker_file_name = if (host.host_system == .windows) layer_manifest_file_name else config_file_name;
    const marker_path = try fsmod.join(allocator, &.{ overlay_folder, marker_file_name });
    if (!env.fs.isFile(marker_path)) return null;
    // why fall back: the folder as found still works where the randomizer and the game run
    return env.fs.absolute(allocator, overlay_folder) catch overlay_folder;
}

fn hasGameProgram(allocator: Allocator, env: *const Env, folder: []const u8, kind: OverlayGameKind) bool {
    for (gameProgramNames(kind)) |name| {
        const program = fsmod.join(allocator, &.{ folder, name }) catch return false;
        if (env.fs.isFile(program)) return true;
    }
    return false;
}

/// Installs the overlay for mods folder `mods_folder` from `<app_dir>/overlay` into each of its game folders.
/// `launch_paths`: where the programs are, as set in the window (Linux: the start script starts the game the way
/// Launch Game does). `allocator` should be an arena: the report and the scratch work live in it.
pub fn install(allocator: Allocator, env: *const Env, mods_folder: []const u8, launch_paths: launcher.LaunchPaths) InstallError!InstallReport {
    return switch (host.host_system) {
        .windows => installWindows(allocator, env, mods_folder),
        .other_unix => installLinux(allocator, env, mods_folder, launch_paths),
        .macos => error.OverlaySystemUnsupported,
    };
}

/// Linux: is the overlay's layer installed for this user (its manifest)? Launch Game then sets GOGGLES_OVERLAY=1.
pub fn linuxLayerInstalled(allocator: Allocator, env: *const Env) bool {
    const data_folder = env.xdgData(allocator) catch return false;
    const manifest_path = fsmod.join(allocator, &.{ data_folder, "vulkan", "implicit_layer.d", linux_manifest_file_name }) catch return false;
    return env.fs.isFile(manifest_path);
}

/// Is `path` inside a Flatpak's folders (an installed app, or an app's own data)?
pub fn isFlatpakPath(path: []const u8) bool {
    const markers = [_][]const u8{ "/.var/app/", "/flatpak/app/", "/flatpak/runtime/" };
    for (markers) |marker| if (std.mem.indexOf(u8, path, marker) != null) return true;
    return false;
}

/// Linux (see the top of this file): the library and the implicit-layer manifest once for the user,
/// overlay_config.toml in each game folder, and the start script and its menu entry.
fn installLinux(allocator: Allocator, env: *const Env, mods_folder: []const u8, launch_paths: launcher.LaunchPaths) InstallError!InstallReport {
    const target = try targetFor(allocator, env, mods_folder);
    if (isFlatpakPath(target.mods_folder)) return error.OverlayFlatpakUnsupported;
    for (target.game_folders) |game_folder| if (isFlatpakPath(game_folder)) return error.OverlayFlatpakUnsupported;
    const plan: ?launcher.LaunchPlan = switch (try launcher.planLaunch(allocator, env, target.mods_folder, launch_paths)) {
        .ready => |ready| ready,
        // the game folder was found, so only the program that starts it is missing (a Nightly profile's launcher):
        // the overlay is still installed, and the game must be started with GOGGLES_OVERLAY=1 some other way
        .problem => null,
    };
    if (plan) |ready| if (isFlatpakPath(ready.program)) return error.OverlayFlatpakUnsupported;

    const built_library = try fsmod.join(allocator, &.{ env.app_dir, built_overlay_folder_name, linux_library_file_name });
    if (!env.fs.isFile(built_library)) return error.OverlayFilesMissing;
    const data_folder = try env.xdgData(allocator);
    const library_folder = try fsmod.join(allocator, &.{ data_folder, installed_overlay_folder_name });
    const library_path = try fsmod.join(allocator, &.{ library_folder, linux_library_file_name });
    const manifest_folder = try fsmod.join(allocator, &.{ data_folder, "vulkan", "implicit_layer.d" });
    const manifest_path = try fsmod.join(allocator, &.{ manifest_folder, linux_manifest_file_name });
    for (target.game_folders) |game_folder| try writeGameConfig(allocator, env, game_folder, target.mods_folder);
    if (target.profile_overlay_folder.len > 0) try writeOverlayConfig(allocator, env, target.profile_overlay_folder, target.mods_folder);
    env.fs.makePath(library_folder) catch return error.GameFolderNotWritable;
    env.fs.makePath(manifest_folder) catch return error.GameFolderNotWritable;
    // why read and write instead of copying: the file is replaced in one step (a new file renamed over the old), so a
    // game still running with the old library keeps it whole
    const library_bytes = env.fs.readAll(allocator, built_library) catch return error.OverlayFilesMissing;
    env.fs.writeAtomic(allocator, library_path, library_bytes) catch return error.GameFolderNotWritable;
    // the manifest after the library: without it nothing is loaded, so a half-done install does nothing
    var manifest = try linuxLayerManifestText(allocator, library_path);
    defer manifest.deinit();
    env.fs.writeAtomic(allocator, manifest_path, manifest.slice()) catch return error.GameFolderNotWritable;

    var report = InstallReport{ .kind = target.kind, .game_folders = target.game_folders, .profile_overlay_folder = target.profile_overlay_folder };
    const ready = plan orelse return report;
    // the script names the overlay folder: a Nightly profile's own (every build, even one made at that start), or
    // the one game folder's
    const overlay_folder: []const u8 = if (target.profile_overlay_folder.len > 0)
        env.fs.absolute(allocator, target.profile_overlay_folder) catch target.profile_overlay_folder
    else if (target.game_folders.len == 1)
        try fsmod.join(allocator, &.{ target.game_folders[0], installed_overlay_folder_name })
    else
        "";
    const script_path = try fsmod.join(allocator, &.{ fsmod.dirname(target.mods_folder), linux_start_script_name });
    var script = try linuxStartScriptText(allocator, target.kind, ready, overlay_folder);
    defer script.deinit();
    env.fs.writeExecutable(script_path, script.slice()) catch return error.GameFolderNotWritable;
    report.start_script = script_path;

    // the menu entry is a convenience: the script works without it
    const applications_folder = try fsmod.join(allocator, &.{ data_folder, "applications" });
    const entry_name = try std.fmt.allocPrint(allocator, "goggles-overlay-{x:0>16}.desktop", .{std.hash.Wyhash.hash(0, target.mods_folder)});
    const entry_path = try fsmod.join(allocator, &.{ applications_folder, entry_name });
    var entry = try linuxMenuEntryText(allocator, target.kind, script_path, ready.working_dir);
    defer entry.deinit();
    if (env.fs.makePath(applications_folder)) |_| {
        if (env.fs.writeAll(entry_path, entry.slice())) |_| {
            report.menu_entry = entry_path;
        } else |_| {}
    } else |_| {}
    return report;
}

/// The start script: sets GOGGLES_OVERLAY=1 (and the game's overlay folder, when there is one) and starts the game as
/// `plan` does, passing on any arguments. In `allocator`.
pub fn linuxStartScriptText(allocator: Allocator, kind: OverlayGameKind, plan: launcher.LaunchPlan, overlay_folder: []const u8) error{OutOfMemory}!String {
    var text = String.init(allocator);
    errdefer text.deinit();
    try text.append("#!/bin/sh\n");
    try text.appendFmt("# Starts {s} with the Goggles of Truth checklist overlay (Home shows and hides it in the game).\n", .{kind.displayName()});
    try text.append("# Written by the randomizer's Install to game button; pressing it again writes it again.\n");
    try text.append("export VK_LOADER_DEBUG=layer\n");
    try text.appendFmt("export {s}=1\n", .{linux_enable_variable});
    if (overlay_folder.len > 0) {
        try text.appendFmt("export {s}=", .{linux_overlay_folder_variable});
        try appendShellQuoted(&text, overlay_folder);
        try text.append("\n");
    }
    try text.append("cd ");
    try appendShellQuoted(&text, plan.working_dir);
    try text.append(" || exit 1\nexec");
    for (plan.argv) |argument| {
        try text.appendChar(' ');
        try appendShellQuoted(&text, argument);
    }
    try text.append(" \"$@\"\n");
    return text;
}

/// The desktop menu entry that runs the start script. In `allocator`.
pub fn linuxMenuEntryText(allocator: Allocator, kind: OverlayGameKind, script_path: []const u8, working_dir: []const u8) error{OutOfMemory}!String {
    var text = String.init(allocator);
    errdefer text.deinit();
    try text.append("[Desktop Entry]\nType=Application\n");
    try text.appendFmt("Name=Ocarina of Time ({s}) with the Goggles of Truth overlay\n", .{kind.displayName()});
    try text.append("Comment=Starts the game with the randomizer's checklist overlay (Home shows and hides it)\n");
    try text.append("Exec=");
    try appendDesktopExecQuoted(&text, script_path);
    try text.append("\nPath=");
    try text.append(working_dir);
    try text.append("\nTerminal=false\nCategories=Game;\n");
    return text;
}

/// `value` in single quotes for /bin/sh (a ' inside becomes '\'').
fn appendShellQuoted(text: *String, value: []const u8) error{OutOfMemory}!void {
    try text.appendChar('\'');
    for (value) |c| {
        if (c == '\'') try text.append("'\\''") else try text.appendChar(c);
    }
    try text.appendChar('\'');
}

/// `value` as one argument of a .desktop file's Exec key: in double quotes, with ", `, $ and \ escaped by a
/// backslash (written as two in the file, the key's own escaping), and % doubled.
fn appendDesktopExecQuoted(text: *String, value: []const u8) error{OutOfMemory}!void {
    try text.appendChar('"');
    for (value) |c| switch (c) {
        '"', '`', '$', '\\' => {
            try text.append("\\\\");
            try text.appendChar(c);
        },
        '%' => try text.append("%%"),
        else => try text.appendChar(c),
    };
    try text.appendChar('"');
}

/// <game folder>/goggles_overlay/overlay_config.toml, keeping the mods folders it listed already.
fn writeGameConfig(allocator: Allocator, env: *const Env, game_folder: []const u8, mods_folder: []const u8) InstallError!void {
    const overlay_folder = try fsmod.join(allocator, &.{ game_folder, installed_overlay_folder_name });
    try writeOverlayConfig(allocator, env, overlay_folder, mods_folder);
}

/// <overlay_folder>/overlay_config.toml, keeping the mods folders it listed already.
fn writeOverlayConfig(allocator: Allocator, env: *const Env, overlay_folder: []const u8, mods_folder: []const u8) InstallError!void {
    env.fs.makePath(overlay_folder) catch return error.GameFolderNotWritable;
    const config_path = try fsmod.join(allocator, &.{ overlay_folder, config_file_name });
    const old_config = env.fs.readAll(allocator, config_path) catch "";
    var config = try configText(allocator, env.app_dir, mods_folder, old_config);
    defer config.deinit();
    env.fs.writeAtomic(allocator, config_path, config.slice()) catch return error.GameFolderNotWritable;
}

/// The Linux implicit layer's manifest, loading the library at `library_path` (absolute). In `allocator`.
pub fn linuxLayerManifestText(allocator: Allocator, library_path: []const u8) error{OutOfMemory}!String {
    var text = String.init(allocator);
    errdefer text.deinit();
    try text.append("{\n    \"file_format_version\": \"1.2.0\",\n    \"layer\": {\n");
    try text.appendFmt("        \"name\": \"{s}\",\n", .{layer_name});
    try text.append("        \"type\": \"GLOBAL\",\n        \"library_path\": ");
    try appendJsonString(&text, library_path);
    try text.append(",\n        \"api_version\": \"1.4.357\",\n        \"implementation_version\": \"1\",\n");
    try text.append("        \"description\": \"Goggles of Truth: the randomizer's checklist and item tracker over Longshot and Triforce (does nothing in other programs)\",\n");
    try text.append("        \"functions\": { \"vkNegotiateLoaderLayerInterfaceVersion\": \"vkNegotiateLoaderLayerInterfaceVersion\" },\n");
    // loaded only into a program started with GOGGLES_OVERLAY=1 (the start script, Launch Game, Steam's launch option)
    try text.appendFmt("        \"enable_environment\": {{ \"{s}\": \"1\" }},\n", .{linux_enable_variable});
    try text.appendFmt("        \"disable_environment\": {{ \"{s}\": \"1\" }}\n    }}\n}}\n", .{linux_disable_variable});
    return text;
}

/// `value` as a JSON string.
fn appendJsonString(text: *String, value: []const u8) error{OutOfMemory}!void {
    try text.appendChar('"');
    for (value) |c| switch (c) {
        '\\' => try text.append("\\\\"),
        '"' => try text.append("\\\""),
        0...0x1f => try text.appendFmt("\\u{x:0>4}", .{c}),
        else => try text.appendChar(c),
    };
    try text.appendChar('"');
}

/// Windows (see the top of this file): winmm.dll and the goggles_overlay folder in each game folder.
fn installWindows(allocator: Allocator, env: *const Env, mods_folder: []const u8) InstallError!InstallReport {
    const target = try targetFor(allocator, env, mods_folder);
    const built_folder = try fsmod.join(allocator, &.{ env.app_dir, built_overlay_folder_name });
    const built_loader = try fsmod.join(allocator, &.{ built_folder, loader_file_name });
    const built_library = try fsmod.join(allocator, &.{ built_folder, overlay_library_file_name });
    const built_manifest = try fsmod.join(allocator, &.{ built_folder, layer_manifest_file_name });
    for ([_][]const u8{ built_loader, built_library, built_manifest }) |built_file| {
        if (!env.fs.isFile(built_file)) return error.OverlayFilesMissing;
    }
    // every game folder is checked before any is written, so a refusal changes nothing
    for (target.game_folders) |game_folder| {
        const installed_loader = try fsmod.join(allocator, &.{ game_folder, loader_file_name });
        if (env.fs.isFile(installed_loader) and !isOurLoader(allocator, env, installed_loader)) return error.OtherLoaderPresent;
    }
    for (target.game_folders) |game_folder| {
        const overlay_folder = try fsmod.join(allocator, &.{ game_folder, installed_overlay_folder_name });
        try writeGameConfig(allocator, env, game_folder, target.mods_folder);
        const copies = [_]struct { from: []const u8, to: []const u8 }{
            .{ .from = built_library, .to = try fsmod.join(allocator, &.{ overlay_folder, overlay_library_file_name }) },
            .{ .from = built_manifest, .to = try fsmod.join(allocator, &.{ overlay_folder, layer_manifest_file_name }) },
            // the loader last: without it nothing else is loaded, so a half-done install does nothing
            .{ .from = built_loader, .to = try fsmod.join(allocator, &.{ game_folder, loader_file_name }) },
        };
        for (copies) |copy| env.fs.copyFile(copy.from, copy.to) catch return error.GameFolderNotWritable;
    }
    // Longshot Nightly: the profile's own folder, which Launch Game points every build at (no winmm.dll: the variables
    // come from Launch Game). The manifest last: without it Launch Game doesn't point the game there.
    if (target.profile_overlay_folder.len > 0) {
        try writeOverlayConfig(allocator, env, target.profile_overlay_folder, target.mods_folder);
        const copies = [_]struct { from: []const u8, to: []const u8 }{
            .{ .from = built_library, .to = try fsmod.join(allocator, &.{ target.profile_overlay_folder, overlay_library_file_name }) },
            .{ .from = built_manifest, .to = try fsmod.join(allocator, &.{ target.profile_overlay_folder, layer_manifest_file_name }) },
        };
        for (copies) |copy| env.fs.copyFile(copy.from, copy.to) catch return error.GameFolderNotWritable;
    }
    return .{ .kind = target.kind, .game_folders = target.game_folders, .profile_overlay_folder = target.profile_overlay_folder };
}

/// True when the winmm.dll at `path` is the overlay's loader (holds `loader_marker`).
fn isOurLoader(allocator: Allocator, env: *const Env, path: []const u8) bool {
    const bytes = env.fs.readAll(allocator, path) catch return false;
    return std.mem.indexOf(u8, bytes, loader_marker) != null;
}

/// overlay_config.toml's text: the randomizer's folder, and `mods_folder` added to the mods folders `old_config`
/// lists (a Nightly build folder is shared by profiles). In `allocator`.
pub fn configText(allocator: Allocator, app_dir: []const u8, mods_folder: []const u8, old_config: []const u8) error{OutOfMemory}!String {
    // the old file's parse and the list live only until the text is made
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    const s = scratch.allocator();
    var mods_folders: std.ArrayList([]const u8) = .empty;
    try mods_folders.append(s, mods_folder);
    // why ignore a broken old file: it is only ours, and rewriting it is the fix
    if (toml.parse(s, old_config, null)) |document| {
        if (document.table("")) |top| if (top.get("mods_folders")) |listed| if (listed == .array) {
            for (listed.array) |value| {
                if (value != .string) continue;
                var known = false;
                for (mods_folders.items) |kept| known = known or fsmod.samePath(kept, value.string);
                if (!known) try mods_folders.append(s, value.string);
            }
        };
    } else |_| {}

    var text = String.init(allocator);
    errdefer text.deinit();
    try text.append("# The Goggles of Truth checklist overlay (written by the randomizer's Install to game button).\n");
    try text.append("# The randomizer's folder: its overlay_settings.toml and checklist_locations.tsv are read from there.\n");
    try text.append("app_folder = ");
    try appendTomlString(&text, app_dir);
    try text.append("\n# The mods folders this game plays (a Longshot Nightly build can play several profiles).\nmods_folders = [\n");
    for (mods_folders.items) |folder| {
        try text.append("    ");
        try appendTomlString(&text, folder);
        try text.append(",\n");
    }
    try text.append("]\n");
    return text;
}

/// `value` as a TOML basic string (backslashes and quotes escaped: Windows paths are full of backslashes).
pub fn appendTomlString(text: *String, value: []const u8) error{OutOfMemory}!void {
    try text.appendChar('"');
    for (value) |c| switch (c) {
        '\\' => try text.append("\\\\"),
        '"' => try text.append("\\\""),
        '\n' => try text.append("\\n"),
        '\t' => try text.append("\\t"),
        else => try text.appendChar(c),
    };
    try text.appendChar('"');
}

/// checklist_locations.tsv's text from the window's scan (App.locationAreaList's triples: name, hint area key,
/// object hashes in decimal with "," between them): one line per check, the three fields split by tabs.
pub fn locationsText(allocator: Allocator, location_triples: []const []const u8) error{OutOfMemory}!String {
    var text = String.init(allocator);
    errdefer text.deinit();
    try text.append("# check name\thint area\tobject hashes (written by Goggles of Truth's game scan, read by the overlay)\n");
    var index: usize = 0;
    while (index + 2 < location_triples.len) : (index += 3) {
        try text.appendFmt("{s}\t{s}\t{s}\n", .{ location_triples[index], location_triples[index + 1], location_triples[index + 2] });
    }
    return text;
}

test "overlay_config.toml keeps the mods folders installed before" {
    const a = std.testing.allocator;
    var first = try configText(a, "C:\\Goggles", "C:\\Longshot\\data\\profiles\\default\\mods", "");
    defer first.deinit();
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const document = try toml.parse(arena.allocator(), first.slice(), null);
    try std.testing.expectEqualStrings("C:\\Goggles", document.table("").?.get("app_folder").?.string);

    var second = try configText(a, "C:\\Goggles", "C:\\Longshot\\data\\profiles\\p-1\\mods", first.slice());
    defer second.deinit();
    const reread = try toml.parse(arena.allocator(), second.slice(), null);
    const folders = reread.table("").?.get("mods_folders").?.array;
    try std.testing.expectEqual(@as(usize, 2), folders.len);
    try std.testing.expectEqualStrings("C:\\Longshot\\data\\profiles\\p-1\\mods", folders[0].string);
    try std.testing.expectEqualStrings("C:\\Longshot\\data\\profiles\\default\\mods", folders[1].string);

    // the same folder again is listed once
    var third = try configText(a, "C:\\Goggles", "C:\\Longshot\\data\\profiles\\p-1\\mods", second.slice());
    defer third.deinit();
    const once = try toml.parse(arena.allocator(), third.slice(), null);
    try std.testing.expectEqual(@as(usize, 2), once.table("").?.get("mods_folders").?.array.len);
}

test "checklist_locations.tsv has one line per check" {
    const a = std.testing.allocator;
    var text = try locationsText(a, &.{ "KF Midos Top Left Chest", "KokiriForest", "1,2", "Song from Saria", "", "" });
    defer text.deinit();
    try std.testing.expect(std.mem.indexOf(u8, text.slice(), "KF Midos Top Left Chest\tKokiriForest\t1,2\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, text.slice(), "Song from Saria\t\t\n") != null);
}

test "the Linux layer's manifest is JSON naming the library and the switch-off variable" {
    const a = std.testing.allocator;
    var text = try linuxLayerManifestText(a, "/home/player/.local/share/goggles_overlay/libgoggles_overlay.so");
    defer text.deinit();
    const parsed = try std.json.parseFromSlice(std.json.Value, a, text.slice(), .{});
    defer parsed.deinit();
    const layer = parsed.value.object.get("layer").?.object;
    try std.testing.expectEqualStrings(layer_name, layer.get("name").?.string);
    try std.testing.expectEqualStrings("/home/player/.local/share/goggles_overlay/libgoggles_overlay.so", layer.get("library_path").?.string);
    try std.testing.expectEqualStrings("1", layer.get("disable_environment").?.object.get(linux_disable_variable).?.string);
    // only programs started with the variable get it
    try std.testing.expectEqualStrings("1", layer.get("enable_environment").?.object.get(linux_enable_variable).?.string);
}

test "the Linux start script sets the switch and starts the game as Launch Game does" {
    const a = std.testing.allocator;
    const plan = launcher.LaunchPlan{
        .kind = .longshot_nightly,
        .argv = &.{ "/home/pat/.local/share/longshot/LongshotLauncher.AppImage", "--play", "--profile", "/home/pat/it's here/p-1" },
        .working_dir = "/home/pat/.local/share/longshot",
        .program = "/home/pat/.local/share/longshot/LongshotLauncher.AppImage",
    };
    var script = try linuxStartScriptText(a, .longshot_nightly, plan, "");
    defer script.deinit();
    try std.testing.expect(std.mem.startsWith(u8, script.slice(), "#!/bin/sh\n"));
    try std.testing.expect(std.mem.indexOf(u8, script.slice(), "export GOGGLES_OVERLAY=1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, script.slice(), "GOGGLES_OVERLAY_FOLDER") == null);
    try std.testing.expect(std.mem.indexOf(u8, script.slice(), "exec '/home/pat/.local/share/longshot/LongshotLauncher.AppImage' '--play' '--profile' '/home/pat/it'\\''s here/p-1' \"$@\"\n") != null);

    var with_folder = try linuxStartScriptText(a, .triforce, plan, "/games/Triforce/goggles_overlay");
    defer with_folder.deinit();
    try std.testing.expect(std.mem.indexOf(u8, with_folder.slice(), "export GOGGLES_OVERLAY_FOLDER='/games/Triforce/goggles_overlay'\n") != null);

    var entry = try linuxMenuEntryText(a, .triforce, "/games/My \"Tri\" $force/play_with_goggles_overlay.sh", "/games");
    defer entry.deinit();
    try std.testing.expect(std.mem.indexOf(u8, entry.slice(), "Exec=\"/games/My \\\\\"Tri\\\\\" \\\\$force/play_with_goggles_overlay.sh\"\n") != null);
    try std.testing.expect(isFlatpakPath("/home/pat/.var/app/org.example.Game/data/mods"));
    try std.testing.expect(!isFlatpakPath("/home/pat/.local/share/longshot/profiles/p-1/mods"));
}

test "the overlay goes into a Nightly profile's builds and a Triforce game, never over another mod's winmm.dll" {
    if (host.host_system != .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    var environ = std.process.Environ.Map.init(a);
    const app_dir = try fsmod.join(a, &.{ root, "Goggles" });
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = app_dir };
    const built = try fsmod.join(a, &.{ app_dir, built_overlay_folder_name });
    try env.fs.makePath(built);
    for ([_][]const u8{ loader_file_name, overlay_library_file_name, layer_manifest_file_name }) |name| {
        try env.fs.writeAll(try fsmod.join(a, &.{ built, name }), if (std.mem.eql(u8, name, loader_file_name)) "MZ " ++ loader_marker else "built");
    }

    // Longshot Nightly: <data>/profiles/p-1 plays version v1, which has one build with the game in it
    const profile = try fsmod.join(a, &.{ root, "data", "profiles", "p-1" });
    const profile_mods = try fsmod.join(a, &.{ profile, "mods" });
    try env.fs.makePath(profile_mods);
    try env.fs.writeAll(try fsmod.join(a, &.{ profile, "profile.json" }), "{\"version\":\"v1\"}");
    // a Nightly profile never played yet (no build): the profile's own folder still takes the overlay
    try std.testing.expect(try installedProfileOverlayFolder(a, &env, profile) == null);
    const unbuilt = try install(a, &env, profile_mods, .{});
    try std.testing.expectEqual(@as(usize, 0), unbuilt.game_folders.len);
    try std.testing.expect(try installedProfileOverlayFolder(a, &env, profile) != null);

    // an old build (longshot.exe) and a nightly-1103 build of one set of mods (longshot-game.exe, builds/<hash>)
    const build_folder = try fsmod.join(a, &.{ root, "data", "versions", "v1", "builds", "default" });
    try env.fs.makePath(build_folder);
    try env.fs.writeAll(try fsmod.join(a, &.{ build_folder, "longshot.exe" }), "");
    const mods_set_build_folder = try fsmod.join(a, &.{ root, "data", "versions", "v1", "builds", "422f126fd442c6f4" });
    try env.fs.makePath(mods_set_build_folder);
    try env.fs.writeAll(try fsmod.join(a, &.{ mods_set_build_folder, "longshot-game.exe" }), "");
    try env.fs.makePath(try fsmod.join(a, &.{ root, "data", "versions", "v1", "builds", "unfinished" }));

    const nightly = try install(a, &env, profile_mods, .{});
    try std.testing.expectEqual(OverlayGameKind.longshot_nightly, nightly.kind);
    try std.testing.expectEqual(@as(usize, 2), nightly.game_folders.len);
    for ([_][]const u8{ build_folder, mods_set_build_folder }) |folder| {
        try std.testing.expect(env.fs.isFile(try fsmod.join(a, &.{ folder, loader_file_name })));
        try std.testing.expect(env.fs.isFile(try fsmod.join(a, &.{ folder, installed_overlay_folder_name, overlay_library_file_name })));
        const config = try env.fs.readAll(a, try fsmod.join(a, &.{ folder, installed_overlay_folder_name, config_file_name }));
        try std.testing.expect(std.mem.indexOf(u8, config, "p-1") != null);
    }
    // the profile's own folder: the layer and its config, but no winmm.dll (Launch Game sets the variables)
    const profile_overlay = (try installedProfileOverlayFolder(a, &env, profile)).?;
    try std.testing.expect(fsmod.samePath(try env.fs.absolute(a, nightly.profile_overlay_folder), profile_overlay));
    try std.testing.expect(env.fs.isFile(try fsmod.join(a, &.{ profile_overlay, overlay_library_file_name })));
    try std.testing.expect(env.fs.isFile(try fsmod.join(a, &.{ profile_overlay, config_file_name })));
    try std.testing.expect(!env.fs.isFile(try fsmod.join(a, &.{ profile, loader_file_name })));
    // installing again replaces our own loader
    _ = try install(a, &env, profile_mods, .{});

    // Triforce: the game next to its mods folder; another mod's winmm.dll there is left alone
    const triforce = try fsmod.join(a, &.{ root, "Triforce" });
    const triforce_mods = try fsmod.join(a, &.{ triforce, "mods" });
    try env.fs.makePath(triforce_mods);
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, "triforce_version.txt" }), "version=v0.9.0\n");
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, "Triforce.exe" }), "");
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, loader_file_name }), "MZ another mod");
    try std.testing.expectError(error.OtherLoaderPresent, install(a, &env, triforce_mods, .{}));
    try std.testing.expect(!env.fs.isDir(try fsmod.join(a, &.{ triforce, installed_overlay_folder_name })));

    // anything else is refused with the Longshot-or-Triforce notice
    try std.testing.expectError(error.NotLongshotOrTriforce, install(a, &env, root, .{}));
    try std.testing.expectError(error.NotLongshotOrTriforce, install(a, &env, "", .{}));
}

test "Linux: Install to game puts in the layer, switched on only by GOGGLES_OVERLAY, and a start script and menu entry" {
    if (host.host_system != .other_unix) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const absolute_root = try fsmod.Fs.init(std.testing.io).absolute(a, root);
    var environ = std.process.Environ.Map.init(a);
    // the layer goes into the user's data folder: a test one here
    try environ.put("XDG_DATA_HOME", try fsmod.join(a, &.{ absolute_root, "data" }));
    const app_dir = try fsmod.join(a, &.{ absolute_root, "Goggles" });
    const env = Env{ .environ = &environ, .fs = fsmod.Fs.init(std.testing.io), .app_dir = app_dir };
    try env.fs.makePath(try fsmod.join(a, &.{ app_dir, built_overlay_folder_name }));
    try env.fs.writeAll(try fsmod.join(a, &.{ app_dir, built_overlay_folder_name, linux_library_file_name }), "\x7fELF built");

    // a Triforce game (an AppImage) next to its mods folder
    const triforce = try fsmod.join(a, &.{ absolute_root, "Triforce" });
    const triforce_mods = try fsmod.join(a, &.{ triforce, "mods" });
    try env.fs.makePath(triforce_mods);
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, "triforce_version.txt" }), "version=v0.9.0\n");
    try env.fs.writeExecutable(try fsmod.join(a, &.{ triforce, "Triforce.AppImage" }), "#!/bin/sh\n");

    try std.testing.expect(!linuxLayerInstalled(a, &env));
    const report = try install(a, &env, triforce_mods, .{});
    try std.testing.expectEqual(OverlayGameKind.triforce, report.kind);
    try std.testing.expect(linuxLayerInstalled(a, &env));
    const data = try fsmod.join(a, &.{ absolute_root, "data" });
    try std.testing.expectEqualStrings("\x7fELF built", try env.fs.readAll(a, try fsmod.join(a, &.{ data, installed_overlay_folder_name, linux_library_file_name })));
    const manifest = try env.fs.readAll(a, try fsmod.join(a, &.{ data, "vulkan", "implicit_layer.d", linux_manifest_file_name }));
    try std.testing.expect(std.mem.indexOf(u8, manifest, "\"enable_environment\": { \"GOGGLES_OVERLAY\": \"1\" }") != null);
    try std.testing.expect(env.fs.isFile(try fsmod.join(a, &.{ triforce, installed_overlay_folder_name, config_file_name })));

    // the start script, next to the mods folder, runnable, starting the AppImage with the switch on
    try std.testing.expectEqualStrings(try fsmod.join(a, &.{ triforce, linux_start_script_name }), report.start_script);
    const script = try env.fs.readAll(a, report.start_script);
    try std.testing.expect(std.mem.indexOf(u8, script, "export GOGGLES_OVERLAY=1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, script, "Triforce.AppImage' \"$@\"\n") != null);
    const script_file = try std.Io.Dir.cwd().openFile(std.testing.io, report.start_script, .{});
    defer script_file.close(std.testing.io);
    const script_stat = try script_file.stat(std.testing.io);
    try std.testing.expect(@backingInt(script_stat.permissions) & 0o111 == 0o111);
    // and its menu entry
    try std.testing.expect(std.mem.startsWith(u8, report.menu_entry, try fsmod.join(a, &.{ data, "applications" })));
    const entry = try env.fs.readAll(a, report.menu_entry);
    try std.testing.expect(std.mem.indexOf(u8, entry, linux_start_script_name) != null);
}
