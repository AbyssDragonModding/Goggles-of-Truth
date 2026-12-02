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
//! Linux (written from the Vulkan loader's and the games' documentation; not tried on a Linux computer yet): there is
//! no winmm.dll trick (a Linux program finds its libraries through the system, and the launchers start the game with
//! their own environment, so LD_PRELOAD or VK_INSTANCE_LAYERS can't be set for it). The layer is therefore a user-wide
//! implicit layer, the way MangoHud and Steam's overlay are installed: its manifest in
//! $XDG_DATA_HOME/vulkan/implicit_layer.d (~/.local/share/vulkan/implicit_layer.d), its library in
//! $XDG_DATA_HOME/goggles_overlay. The Vulkan loader then loads it into every Vulkan program of the user, so the
//! layer checks first whether the program is a game with the overlay installed (goggles_overlay/overlay_config.toml
//! next to the program, one folder up for Longshot's bin/longshot, or next to Triforce's AppImage); in any other
//! program it only passes every call on. GOGGLES_OVERLAY_DISABLE=1 switches it off (the manifest's
//! disable_environment, which the loader requires of implicit layers). Its input works with X11 and XWayland, not
//! with a native Wayland window (overlay/platform/linux/xcb_input.cpp says why).
//!
//! Files, Windows (in the game folder, the folder holding longshot.exe or Triforce.exe):
//!   winmm.dll                                  the loader (overlay/platform/windows/winmm_proxy.zig)
//!   goggles_overlay/goggles_overlay.dll         the layer and the overlay (overlay/*.cpp, overlay/OverlayModel.zig)
//!   goggles_overlay/goggles_overlay_layer.json  the layer's manifest for the Vulkan loader
//!   goggles_overlay/overlay_config.toml         where the randomizer is and which mods folders the game plays
//! Files, Linux:
//!   $XDG_DATA_HOME/goggles_overlay/libgoggles_overlay.so          the layer and the overlay (one for every game)
//!   $XDG_DATA_HOME/vulkan/implicit_layer.d/goggles_overlay.json   the layer's manifest
//!   <game folder>/goggles_overlay/overlay_config.toml             this game has the overlay
//! A Longshot Nightly build folder (<data>/versions/<id>/builds/<name>) is shared by every profile playing that
//! version, so its overlay_config.toml lists every profile's mods folder installed for; the overlay picks the one
//! the launcher handed the game (HOS_MODS / LONGSHOT_PROFILE).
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
};

/// Where the overlay goes for one mods folder.
pub const OverlayTarget = struct {
    kind: OverlayGameKind,
    /// the mods folder (absolute)
    mods_folder: []const u8,
    /// every game folder to install into (one, or each build of a Nightly profile's version)
    game_folders: []const []const u8,
};

/// What `install` did. In the allocator given to it.
pub const InstallReport = struct {
    kind: OverlayGameKind,
    game_folders: []const []const u8,
};

/// The game program's names per kind, on this system (paths inside the game folder). Linux: Longshot's game is
/// bin/longshot (its docs/user/advanced.md); Triforce's Linux build is an AppImage (the names launcher.zig knows).
fn gameProgramNames(kind: OverlayGameKind) []const []const u8 {
    return switch (host.host_system) {
        .windows => switch (kind) {
            .longshot, .longshot_nightly => &.{"longshot.exe"},
            .triforce => &.{"Triforce.exe"},
        },
        .macos, .other_unix => switch (kind) {
            .longshot, .longshot_nightly => &.{ "longshot", "bin/longshot", "Longshot", "longshot.x86_64" },
            .triforce => &.{ "Triforce", "Triforce.AppImage", "triforce" },
        },
    };
}

/// The game folders the overlay goes into for mods folder `mods_folder`. Errors: NotLongshotOrTriforce,
/// GameProgramNotFound.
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
    switch (kind) {
        // the game program sits next to the mods folder
        .longshot, .triforce => {
            const game_folder = fsmod.dirname(target.mods);
            if (hasGameProgram(allocator, env, game_folder, kind)) try game_folders.append(allocator, game_folder);
        },
        // <data>/profiles/<id>/mods -> profile.json "version" -> <data>/versions/<version>/builds/<each build>
        .longshot_nightly => {
            const profile_folder = fsmod.dirname(target.mods);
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
    if (game_folders.items.len == 0) return error.GameProgramNotFound;
    return .{ .kind = kind, .mods_folder = target.mods, .game_folders = game_folders.items };
}

fn hasGameProgram(allocator: Allocator, env: *const Env, folder: []const u8, kind: OverlayGameKind) bool {
    for (gameProgramNames(kind)) |name| {
        const program = fsmod.join(allocator, &.{ folder, name }) catch return false;
        if (env.fs.isFile(program)) return true;
    }
    return false;
}

/// Installs the overlay for mods folder `mods_folder` from `<app_dir>/overlay` into each of its game folders.
/// `allocator` should be an arena: the report and the scratch work live in it.
pub fn install(allocator: Allocator, env: *const Env, mods_folder: []const u8) InstallError!InstallReport {
    return switch (host.host_system) {
        .windows => installWindows(allocator, env, mods_folder),
        .other_unix => installLinux(allocator, env, mods_folder),
        .macos => error.OverlaySystemUnsupported,
    };
}

/// Linux (see the top of this file): the library and the implicit-layer manifest once for the user, and
/// overlay_config.toml in each game folder.
fn installLinux(allocator: Allocator, env: *const Env, mods_folder: []const u8) InstallError!InstallReport {
    const target = try targetFor(allocator, env, mods_folder);
    const built_library = try fsmod.join(allocator, &.{ env.app_dir, built_overlay_folder_name, linux_library_file_name });
    if (!env.fs.isFile(built_library)) return error.OverlayFilesMissing;
    const data_folder = try env.xdgData(allocator);
    const library_folder = try fsmod.join(allocator, &.{ data_folder, installed_overlay_folder_name });
    const library_path = try fsmod.join(allocator, &.{ library_folder, linux_library_file_name });
    const manifest_folder = try fsmod.join(allocator, &.{ data_folder, "vulkan", "implicit_layer.d" });
    const manifest_path = try fsmod.join(allocator, &.{ manifest_folder, linux_manifest_file_name });
    for (target.game_folders) |game_folder| try writeGameConfig(allocator, env, game_folder, target.mods_folder);
    env.fs.makePath(library_folder) catch return error.GameFolderNotWritable;
    env.fs.makePath(manifest_folder) catch return error.GameFolderNotWritable;
    // why read and write instead of copying: the file is replaced in one step (a new file renamed over the old), so a
    // game still running with the old library keeps it whole
    const library_bytes = env.fs.readAll(allocator, built_library) catch return error.OverlayFilesMissing;
    env.fs.writeAtomic(allocator, library_path, library_bytes) catch return error.GameFolderNotWritable;
    // the manifest last: without it nothing is loaded, so a half-done install does nothing
    var manifest = try linuxLayerManifestText(allocator, library_path);
    defer manifest.deinit();
    env.fs.writeAtomic(allocator, manifest_path, manifest.slice()) catch return error.GameFolderNotWritable;
    return .{ .kind = target.kind, .game_folders = target.game_folders };
}

/// <game folder>/goggles_overlay/overlay_config.toml, keeping the mods folders it listed already.
fn writeGameConfig(allocator: Allocator, env: *const Env, game_folder: []const u8, mods_folder: []const u8) InstallError!void {
    const overlay_folder = try fsmod.join(allocator, &.{ game_folder, installed_overlay_folder_name });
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
    return .{ .kind = target.kind, .game_folders = target.game_folders };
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
    const build_folder = try fsmod.join(a, &.{ root, "data", "versions", "v1", "builds", "default" });
    try env.fs.makePath(build_folder);
    try env.fs.writeAll(try fsmod.join(a, &.{ build_folder, "longshot.exe" }), "");
    try env.fs.makePath(try fsmod.join(a, &.{ root, "data", "versions", "v1", "builds", "unfinished" }));

    const nightly = try install(a, &env, profile_mods);
    try std.testing.expectEqual(OverlayGameKind.longshot_nightly, nightly.kind);
    try std.testing.expectEqual(@as(usize, 1), nightly.game_folders.len);
    try std.testing.expect(fsmod.samePath(try env.fs.absolute(a, build_folder), nightly.game_folders[0]));
    try std.testing.expect(env.fs.isFile(try fsmod.join(a, &.{ build_folder, loader_file_name })));
    try std.testing.expect(env.fs.isFile(try fsmod.join(a, &.{ build_folder, installed_overlay_folder_name, overlay_library_file_name })));
    const config = try env.fs.readAll(a, try fsmod.join(a, &.{ build_folder, installed_overlay_folder_name, config_file_name }));
    try std.testing.expect(std.mem.indexOf(u8, config, "p-1") != null);
    // installing again replaces our own loader
    _ = try install(a, &env, profile_mods);

    // Triforce: the game next to its mods folder; another mod's winmm.dll there is left alone
    const triforce = try fsmod.join(a, &.{ root, "Triforce" });
    const triforce_mods = try fsmod.join(a, &.{ triforce, "mods" });
    try env.fs.makePath(triforce_mods);
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, "triforce_version.txt" }), "version=v0.9.0\n");
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, "Triforce.exe" }), "");
    try env.fs.writeAll(try fsmod.join(a, &.{ triforce, loader_file_name }), "MZ another mod");
    try std.testing.expectError(error.OtherLoaderPresent, install(a, &env, triforce_mods));
    try std.testing.expect(!env.fs.isDir(try fsmod.join(a, &.{ triforce, installed_overlay_folder_name })));

    // anything else is refused with the Longshot-or-Triforce notice
    try std.testing.expectError(error.NotLongshotOrTriforce, install(a, &env, root));
    try std.testing.expectError(error.NotLongshotOrTriforce, install(a, &env, ""));
}
