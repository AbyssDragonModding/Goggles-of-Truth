//! goggles_overlay.dll's Zig part: the overlay's model (OverlayModel.zig) behind the C functions of
//! overlay_model_api.h, which the C++ view (overlay_view.cpp) calls. The Vulkan layer and the ImGui drawing are C++
//! (vulkan_layer.cpp, overlay_view.cpp, platform/windows/win32_input.cpp), built into the same DLL by build.zig.

const std = @import("std");
const engine = @import("engine");
const OverlayModel = @import("OverlayModel.zig");
const OverlaySettings = engine.OverlaySettings;
const seedchecklist = engine.seedchecklist;

/// The DLL's allocator: the C library's, because the game process outlives anything a debug allocator would report.
const gpa = std.heap.c_allocator;

var model: OverlayModel = undefined;
var model_started = std.atomic.Value(bool).init(false);
/// set once `model` is made: before that the view draws nothing
var model_ready = std.atomic.Value(bool).init(false);
var threaded_io: std.Io.Threaded = undefined;
var environment: std.process.Environ.Map = undefined;

/// The game's environment, read the way a library must (it has no main to be handed it): Windows' process block, or
/// the C library's `environ` elsewhere (the overlay links the C library on every system).
fn processEnviron() std.process.Environ {
    return switch (@import("builtin").os.tag) {
        .windows => .{ .block = .global },
        else => .{ .block = .{ .slice = std.mem.span(@as([*:null]const ?[*:0]const u8, @ptrCast(std.c.environ))) } },
    };
}

// ---------------------------------------------------------------------------------------------- C types
// (overlay_model_api.h, the same layout)

const Text = extern struct {
    bytes: [*]const u8,
    length: usize,

    fn of(slice: []const u8) Text {
        return .{ .bytes = slice.ptr, .length = slice.len };
    }
};

const Area = extern struct {
    name: Text,
    check_start: usize,
    check_count: usize,
    done_count: usize,
    collapsed: bool,
};

const Check = extern struct {
    location_name: Text,
    item_name: Text,
    done: bool,
};

const TrackerEntry = extern struct {
    label: Text,
    state_text: Text,
    icon_name: Text,
    icon_gray: bool,
    group: c_int,
    level: u8,
    max: u8,
    corner_count: c_int,
    dungeon_name: Text,
    dungeon_rank: c_int,
};

const Settings = extern struct {
    show_checks_window: bool,
    show_items_window: bool,
    visible_at_start: bool,
    windows_leave_game: bool,
    hotkey_index: usize,
    menu_hotkey_index: usize,
    icon_size: f32,
    window_opacity: f32,
};

// the C++ view reads these through overlay_model_api.h: the same layout on both sides (overlay_view.cpp checks too)
comptime {
    std.debug.assert(@sizeOf(Settings) == 32 and @offsetOf(Settings, "menu_hotkey_index") == 16 and @offsetOf(Settings, "window_opacity") == 28 and
        @offsetOf(Settings, "windows_leave_game") == 3);
    std.debug.assert(@sizeOf(TrackerEntry) == 88 and @offsetOf(TrackerEntry, "group") == 52 and @offsetOf(TrackerEntry, "dungeon_rank") == 80);
}

const TrackerDungeon = struct { name: []const u8, rank: usize };

/// The dungeon a map, compass, small keys or boss key entry belongs to (its id ends with the dungeon's folder, as
/// seedchecklist's dungeon entries are made), ranked in the game's order: the dungeons with a map first (Deku Tree
/// to Ice Cavern), then Gerudo Training Ground and Ganon's Castle. Null for every other entry.
fn trackerDungeonOf(entry_id: []const u8) ?TrackerDungeon {
    const prefixes = [_][]const u8{ "small_keys_", "boss_key_", "map_", "compass_" };
    const folder = for (prefixes) |prefix| {
        if (std.mem.startsWith(u8, entry_id, prefix)) break entry_id[prefix.len..];
    } else return null;
    for (engine.logic.map_dungeons, 0..) |dungeon, rank| {
        if (std.mem.eql(u8, dungeon.folder, folder)) return .{ .name = dungeon.name, .rank = rank };
    }
    for (engine.logic.key_dungeons, 0..) |dungeon, index| {
        if (std.mem.eql(u8, dungeon.folder, folder)) return .{ .name = dungeon.name, .rank = engine.logic.map_dungeons.len + index };
    }
    return null;
}

// ------------------------------------------------------------------------------------------- start and lock

export fn goggles_overlay_model_start(folder_bytes: [*]const u8, folder_length: usize) bool {
    if (model_started.swap(true, .acq_rel)) return model_ready.load(.acquire);
    const overlay_folder = folder_bytes[0..folder_length];
    environment = std.process.Environ.createMap(processEnviron(), gpa) catch std.process.Environ.Map.init(gpa);
    threaded_io = std.Io.Threaded.init(gpa, .{ .environ = processEnviron() });
    const io = threaded_io.io();
    const env = engine.Env{ .environ = &environment, .fs = engine.fs.Fs.init(io), .app_dir = overlay_folder };
    model = OverlayModel.init(gpa, io, env, overlay_folder) catch return false;
    model.readConfig() catch {};
    model_ready.store(true, .release);
    const thread = std.Thread.spawn(.{}, OverlayModel.followFilesForever, .{&model}) catch |err| {
        model.log("the overlay's file thread couldn't start ({s}): the checklist won't load", .{@errorName(err)});
        return true;
    };
    thread.detach();
    return true;
}

export fn goggles_overlay_view_begin() void {
    model.mutex.lockUncancelable(model.io);
    _ = model.view_arena.reset(.retain_capacity);
}

export fn goggles_overlay_view_end() void {
    model.mutex.unlock(model.io);
}

// ------------------------------------------------------------------------------------------------- reading

export fn goggles_overlay_status_text() Text {
    return Text.of(model.status_text.slice());
}

export fn goggles_overlay_save_status_text() Text {
    const checklist = model.checklist orelse return Text.of("");
    return Text.of(if (checklist.track_save) model.save_status_text.slice() else "");
}

export fn goggles_overlay_notice_text() Text {
    return Text.of(model.currentNotice());
}

export fn goggles_overlay_seed_name() Text {
    const checklist = model.checklist orelse return Text.of("");
    return Text.of(engine.fs.basename(checklist.seed_folder));
}

export fn goggles_overlay_done_count() usize {
    const checklist = model.checklist orelse return 0;
    return checklist.doneCount();
}

export fn goggles_overlay_has_checklist() bool {
    return model.checklist != null;
}

export fn goggles_overlay_track_save() bool {
    const checklist = model.checklist orelse return false;
    return checklist.track_save;
}

export fn goggles_overlay_area_count() usize {
    const checklist = model.checklist orelse return 0;
    return checklist.areas.len;
}

export fn goggles_overlay_area(area_index: usize, out: *Area) void {
    const checklist = model.checklist orelse return;
    if (area_index >= checklist.areas.len) return;
    const area = checklist.areas[area_index];
    out.* = .{
        .name = Text.of(area.display_name),
        .check_start = area.check_start,
        .check_count = area.check_count,
        .done_count = area.done_count,
        .collapsed = area.collapsed,
    };
}

export fn goggles_overlay_check_count() usize {
    const checklist = model.checklist orelse return 0;
    return checklist.checks.len;
}

export fn goggles_overlay_check(check_index: usize, out: *Check) void {
    const checklist = model.checklist orelse return;
    if (check_index >= checklist.checks.len) return;
    const check = checklist.checks[check_index];
    out.* = .{ .location_name = Text.of(check.location_name), .item_name = Text.of(check.item_name), .done = check.done };
}

export fn goggles_overlay_tracker_entry_count() usize {
    return seedchecklist.tracker_entry_count;
}

export fn goggles_overlay_tracker_entry(entry_index: usize, out: *TrackerEntry) void {
    if (entry_index >= seedchecklist.tracker_entry_count) return;
    const entry = seedchecklist.tracker_entries[entry_index];
    const checklist = model.checklist;
    const level: u8 = if (checklist) |loaded| loaded.tracker_levels[entry_index] else 0;
    const max: u8 = if (checklist) |loaded| loaded.tracker_max[entry_index] else 1;
    const is_key_ring = if (checklist) |loaded| loaded.tracker_is_key_ring[entry_index] else false;
    const state_text = seedchecklist.trackerTextFor(model.view_arena.allocator(), entry_index, level, max, is_key_ring) catch entry.label;
    const icon = seedchecklist.trackerIconFor(entry_index, level);
    const corner = seedchecklist.trackerCornerCount(entry_index, level, is_key_ring);
    const dungeon = trackerDungeonOf(entry.id);
    out.* = .{
        .label = Text.of(entry.label),
        .state_text = Text.of(state_text),
        .icon_name = Text.of(if (icon) |shown| shown.name else ""),
        .icon_gray = if (icon) |shown| shown.gray else false,
        .group = @intFromEnum(entry.group),
        .level = level,
        .max = max,
        .corner_count = if (corner) |count| count else -1,
        .dungeon_name = Text.of(if (dungeon) |known| known.name else ""),
        .dungeon_rank = if (dungeon) |known| @intCast(known.rank) else -1,
    };
}

// ----------------------------------------------------------------------------------------------- messages

export fn goggles_overlay_send(message: c_int, index: usize, value: bool) void {
    const decoded: OverlayModel.Message = switch (message) {
        0 => .{ .toggle_check = index },
        1 => .{ .toggle_area = index },
        2 => .{ .tracker_step_up = index },
        3 => .{ .tracker_step_back = index },
        4 => .collapse_all,
        5 => .expand_all,
        6 => .{ .set_track_save = value },
        7 => .reload,
        else => return,
    };
    model.update(decoded);
}

export fn goggles_overlay_notes() Text {
    const checklist = model.checklist orelse return Text.of("");
    return Text.of(checklist.notes.items);
}

export fn goggles_overlay_set_notes(text_bytes: [*]const u8, length: usize) void {
    model.editNotes(text_bytes[0..length]);
}

export fn goggles_overlay_settings(out: *Settings) void {
    out.* = .{
        .show_checks_window = model.settings.show_checks_window,
        .show_items_window = model.settings.show_items_window,
        .visible_at_start = model.settings.visible_at_start,
        .windows_leave_game = model.settings.windows_leave_game,
        .hotkey_index = model.settings.hotkey_index,
        .menu_hotkey_index = model.settings.menu_hotkey_index,
        .icon_size = model.settings.icon_size,
        .window_opacity = model.settings.window_opacity,
    };
}

export fn goggles_overlay_set_settings(settings: *const Settings) void {
    model.changeSettings(.{
        .show_checks_window = settings.show_checks_window,
        .show_items_window = settings.show_items_window,
        .visible_at_start = settings.visible_at_start,
        .windows_leave_game = settings.windows_leave_game,
        .hotkey_index = settings.hotkey_index,
        .menu_hotkey_index = settings.menu_hotkey_index,
        .icon_size = settings.icon_size,
        .window_opacity = settings.window_opacity,
    });
}

export fn goggles_overlay_hotkey_count() usize {
    return OverlaySettings.hotkey_names.len;
}

export fn goggles_overlay_hotkey_name(hotkey_index: usize) Text {
    if (hotkey_index >= OverlaySettings.hotkey_names.len) return Text.of("");
    return Text.of(OverlaySettings.hotkey_names[hotkey_index]);
}

export fn goggles_overlay_icon_pixels(name_bytes: [*]const u8, name_length: usize, gray: bool, pixels: *[*]const u8, width: *u32, height: *u32) bool {
    const picture = model.iconPixels(name_bytes[0..name_length], gray) orelse return false;
    pixels.* = picture.pixels.ptr;
    width.* = picture.width;
    height.* = picture.height;
    return true;
}

export fn goggles_overlay_log(line_bytes: [*]const u8, length: usize) void {
    if (!model_ready.load(.acquire)) return;
    model.log("{s}", .{line_bytes[0..length]});
}

test "maps, compasses and keys know their dungeon" {
    try std.testing.expectEqualStrings("Deku Tree", trackerDungeonOf("map_InsideTheDekuTree").?.name);
    try std.testing.expectEqual(@as(usize, 0), trackerDungeonOf("compass_InsideTheDekuTree").?.rank);
    // a dungeon's keys go with its map and compass
    try std.testing.expectEqual(trackerDungeonOf("map_ForestTemple").?.rank, trackerDungeonOf("small_keys_ForestTemple").?.rank);
    try std.testing.expectEqual(trackerDungeonOf("map_ForestTemple").?.rank, trackerDungeonOf("boss_key_ForestTemple").?.rank);
    try std.testing.expect(trackerDungeonOf("small_keys_InsideGanonCastle").?.rank > trackerDungeonOf("map_IceCavern").?.rank);
    try std.testing.expect(trackerDungeonOf("hookshot") == null);
    for (seedchecklist.tracker_entries) |entry| {
        if (entry.group == .dungeon_items) try std.testing.expect(trackerDungeonOf(entry.id) != null);
    }
}

test {
    _ = OverlayModel;
    _ = OverlaySettings;
}
