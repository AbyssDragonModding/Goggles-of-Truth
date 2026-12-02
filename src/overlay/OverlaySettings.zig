//! The in-game overlay's own settings: which of its windows show, the two keys that show and hide them (one for the
//! Checks and Items trackers, one for the Goggles of Truth bar and the Settings window), the size of the item icons
//! and how see-through the windows are. Kept in overlay_settings.toml in the randomizer's folder (next to
//! user_settings.toml), so every game the overlay is installed into shares them. The overlay's Settings window
//! changes them.

const std = @import("std");
const String = @import("string").String;
const engine = @import("engine");
const Allocator = std.mem.Allocator;
const toml = engine.toml;

const OverlaySettings = @This();

/// The keys the overlay can be shown and hidden with: keys a game seldom uses. The names are the ones written in
/// overlay_settings.toml; the Windows key codes are in platform/windows/win32_input.cpp, looked up by these names.
pub const hotkey_names = [_][:0]const u8{
    "Home",       "End",   "Insert", "Delete", "Page Up", "Page Down", "Pause", "Scroll Lock",
    "F1",         "F2",    "F3",     "F4",     "F5",      "F6",        "F7",    "F8",
    "F9",         "F10",   "F11",    "F12",
};
/// Home: the Checks and Items windows
pub const default_hotkey_index: usize = 0;
/// Insert: the Goggles of Truth bar and the Settings window (Longshot keeps Insert free for overlays; its own menu
/// is on F1)
pub const default_menu_hotkey_index: usize = 2;

pub const min_icon_size: f32 = 16;
pub const max_icon_size: f32 = 96;
pub const min_window_opacity: f32 = 0.2;
pub const max_window_opacity: f32 = 1.0;

/// the Checks window (the checks by area)
show_checks_window: bool = true,
/// the Items window (the item tracker)
show_items_window: bool = true,
/// index into `hotkey_names`: shows and hides the Checks and Items windows
hotkey_index: usize = default_hotkey_index,
/// index into `hotkey_names`: shows and hides the Goggles of Truth bar and the Settings window
menu_hotkey_index: usize = default_menu_hotkey_index,
/// the tracker icons' size in pixels
icon_size: f32 = 32,
/// how solid the windows' backgrounds are: 0.2 (mostly see-through) to 1 (solid)
window_opacity: f32 = 0.9,
/// the Checks and Items windows show when the game starts (else they wait for their key)
visible_at_start: bool = false,
/// a window dragged past the game window's edge becomes a window of its own on the desktop (Windows only; else it
/// stays inside the game window)
windows_leave_game: bool = true,

/// The settings in overlay_settings.toml's `text`; what is missing or wrong keeps its default.
pub fn fromText(scratch: Allocator, text: []const u8) OverlaySettings {
    var settings = OverlaySettings{};
    // why a broken file isn't an error: the defaults are a fine overlay, and the next change rewrites the file
    const document = toml.parse(scratch, text, null) catch return settings;
    const overlay_table = document.table("overlay") orelse return settings;
    if (overlay_table.get("show_checks_window")) |value| if (value == .bool) {
        settings.show_checks_window = value.bool;
    };
    if (overlay_table.get("show_items_window")) |value| if (value == .bool) {
        settings.show_items_window = value.bool;
    };
    if (overlay_table.get("visible_at_start")) |value| if (value == .bool) {
        settings.visible_at_start = value.bool;
    };
    if (overlay_table.get("windows_leave_game")) |value| if (value == .bool) {
        settings.windows_leave_game = value.bool;
    };
    if (overlay_table.get("hotkey")) |value| if (value == .string) {
        if (hotkeyIndexOf(value.string)) |index| settings.hotkey_index = index;
    };
    if (overlay_table.get("menu_hotkey")) |value| if (value == .string) {
        if (hotkeyIndexOf(value.string)) |index| settings.menu_hotkey_index = index;
    };
    if (overlay_table.get("icon_size")) |value| if (value.asNumber()) |size| {
        settings.icon_size = std.math.clamp(@as(f32, @floatCast(size)), min_icon_size, max_icon_size);
    };
    if (overlay_table.get("window_opacity")) |value| if (value.asNumber()) |opacity| {
        settings.window_opacity = std.math.clamp(@as(f32, @floatCast(opacity)), min_window_opacity, max_window_opacity);
    };
    return settings;
}

/// The index of key `name` in `hotkey_names` (any case), or null.
fn hotkeyIndexOf(name: []const u8) ?usize {
    for (hotkey_names, 0..) |known, index| {
        if (std.ascii.eqlIgnoreCase(known, name)) return index;
    }
    return null;
}

/// overlay_settings.toml's text. In `allocator`.
pub fn toText(settings: OverlaySettings, allocator: Allocator) error{OutOfMemory}!String {
    var text = String.init(allocator);
    errdefer text.deinit();
    try text.append("# The Goggles of Truth in-game overlay's settings (its Settings window writes this file).\n\n[overlay]\n");
    try text.appendFmt("# the keys can be: {s}", .{hotkey_names[0]});
    for (hotkey_names[1..]) |name| try text.appendFmt(", {s}", .{name});
    try text.appendFmt("\n# shows and hides the Checks and Items windows\nhotkey = \"{s}\"\n", .{hotkey_names[settings.hotkey_index]});
    try text.appendFmt("# shows and hides the Goggles of Truth bar and the Settings window\nmenu_hotkey = \"{s}\"\n", .{hotkey_names[settings.menu_hotkey_index]});
    try text.appendFmt("show_checks_window = {}\n", .{settings.show_checks_window});
    try text.appendFmt("show_items_window = {}\n", .{settings.show_items_window});
    try text.appendFmt("visible_at_start = {}\n", .{settings.visible_at_start});
    try text.appendFmt("# a window dragged past the game window's edge becomes a window of its own (Windows only)\nwindows_leave_game = {}\n", .{settings.windows_leave_game});
    try text.appendFmt("icon_size = {d}\n", .{@round(settings.icon_size)});
    try text.appendFmt("# how solid the windows' backgrounds are: 0.2 (see-through) to 1 (solid)\nwindow_opacity = {d:.2}\n", .{settings.window_opacity});
    return text;
}

test "overlay settings are read back as they were written" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const changed = OverlaySettings{
        .show_checks_window = false,
        .hotkey_index = 10,
        .menu_hotkey_index = 5,
        .icon_size = 48,
        .window_opacity = 0.5,
        .visible_at_start = true,
        .windows_leave_game = false,
    };
    var text = try changed.toText(a);
    defer text.deinit();
    const read_back = OverlaySettings.fromText(arena.allocator(), text.slice());
    try std.testing.expectEqual(false, read_back.show_checks_window);
    try std.testing.expectEqual(true, read_back.show_items_window);
    try std.testing.expectEqual(@as(usize, 10), read_back.hotkey_index);
    try std.testing.expectEqual(@as(usize, 5), read_back.menu_hotkey_index);
    try std.testing.expectEqual(@as(f32, 48), read_back.icon_size);
    try std.testing.expectEqual(@as(f32, 0.5), read_back.window_opacity);
    try std.testing.expectEqual(true, read_back.visible_at_start);
    try std.testing.expectEqual(false, read_back.windows_leave_game);
    // a broken file gives the defaults
    const defaults = OverlaySettings.fromText(arena.allocator(), "[overlay\nhotkey = ");
    try std.testing.expectEqual(default_hotkey_index, defaults.hotkey_index);
    try std.testing.expectEqual(default_menu_hotkey_index, defaults.menu_hotkey_index);
}
