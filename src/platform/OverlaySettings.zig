//! The in-game overlay's own settings: which of its windows show, the two keys that show and hide them (one for the
//! Checks and Items trackers, one for the Goggles of Truth bar and the Settings window), the size of the item icons
//! and how see-through the windows are. Kept in overlay_settings.toml in the randomizer's folder (next to
//! user_settings.toml), so every game the overlay is installed into shares them. The overlay's Settings window and
//! the randomizer window's Checklist tab (the two key pickers) change them.
//!
//! The keys and Longshot (nightly-1103, December 2026): Longshot's own in-game menu opens with F1 always, and with
//! Insert or Esc as the player chooses in that menu (its "Which keys open and close this menu" setting). So Insert and
//! Esc can't be the overlay's keys: both would open Longshot's menu too. They aren't in `hotkey_names` (no picker
//! offers them), and a settings file that still names one (Insert was the bar's key before) gets the default instead.
//! Other keys Longshot also uses (F1, F8, F11) can be chosen, with a warning (`checkHotkeyChoice`).
//! Used by the overlay (src/overlay, through the engine module) and by the window (src/ui/ChecklistTab.zig).

const std = @import("std");
const String = @import("string").String;
const toml = @import("../formats/toml.zig");
const Allocator = std.mem.Allocator;

const OverlaySettings = @This();

/// The keys the overlay can be shown and hidden with: keys a game seldom uses. The names are the ones written in
/// overlay_settings.toml and in the Checklist tab's two key pickers (src/ui/pages/checklist.xml lists the same,
/// in this order: src/ui/pagecheck.zig checks it); the Windows and Linux key codes are in src/overlay/platform/*,
/// looked up by these names. Insert and Esc aren't here: they open Longshot's own menu (see the top of this file).
pub const hotkey_names = [_][:0]const u8{
    "Home", "End", "Delete", "Page Up", "Page Down", "Pause", "Scroll Lock",
    "F1",   "F2",  "F3",     "F4",      "F5",        "F6",    "F7",
    "F8",   "F9",  "F10",    "F11",     "F12",
};
/// Home: the Checks and Items windows
pub const default_hotkey_index: usize = hotkeyIndexAtCompileTime("Home");
/// F9: the Goggles of Truth bar and the Settings window. Not Insert any more (it opens Longshot's menu since
/// nightly-1103); F9 is a key Longshot doesn't use.
pub const default_menu_hotkey_index: usize = hotkeyIndexAtCompileTime("F9");

/// Keys that open Longshot's own in-game menu, which the overlay must never take (any case; "Esc" and "Escape"
/// are the same key).
const longshot_menu_key_names = [_][]const u8{ "Insert", "Esc", "Escape" };

/// Keys Longshot also uses for something else, with what the player is told when they choose one.
const longshot_shared_keys = [_]struct { name: []const u8, warning: []const u8 }{
    .{ .name = "F1", .warning = "F1 also opens Longshot's own menu, so both will open when you press it." },
    .{ .name = "F8", .warning = "F8 also opens Longshot's mod inspector when mods are switched on." },
    .{ .name = "F11", .warning = "F11 also switches Longshot between a window and full screen." },
};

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

/// The settings in overlay_settings.toml's `text`; what is missing or wrong keeps its default. A key that can't be
/// used (unknown, one of Longshot's menu keys, or the other key's) gets its default too.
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
    settings.separateHotkeys();
    if (overlay_table.get("icon_size")) |value| if (value.asNumber()) |size| {
        settings.icon_size = std.math.clamp(@as(f32, @floatCast(size)), min_icon_size, max_icon_size);
    };
    if (overlay_table.get("window_opacity")) |value| if (value.asNumber()) |opacity| {
        settings.window_opacity = std.math.clamp(@as(f32, @floatCast(opacity)), min_window_opacity, max_window_opacity);
    };
    return settings;
}

/// True when overlay_settings.toml's `text` names Insert or Esc as a key (Insert was the bar's key before Longshot
/// took it): `fromText` gave that key its default instead, and the window tells the player so.
pub fn namesLongshotMenuKey(scratch: Allocator, text: []const u8) bool {
    const document = toml.parse(scratch, text, null) catch return false;
    const overlay_table = document.table("overlay") orelse return false;
    for ([_][]const u8{ "hotkey", "menu_hotkey" }) |key| {
        const value = overlay_table.get(key) orelse continue;
        if (value != .string) continue;
        for (longshot_menu_key_names) |menu_key_name| {
            if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, value.string, " \t"), menu_key_name)) return true;
        }
    }
    return false;
}

/// When both keys are the same one (a hand-edited file): the bar's key goes back to its default, or, when that is
/// the trackers' key, the trackers' key goes back to its own default.
fn separateHotkeys(settings: *OverlaySettings) void {
    if (settings.hotkey_index != settings.menu_hotkey_index) return;
    if (settings.hotkey_index != default_menu_hotkey_index) {
        settings.menu_hotkey_index = default_menu_hotkey_index;
    } else {
        settings.hotkey_index = default_hotkey_index;
    }
}

/// The index of key `name` in `hotkey_names` (any case), or null (Insert and Esc are never found).
pub fn hotkeyIndexOf(name: []const u8) ?usize {
    for (hotkey_names, 0..) |known, index| {
        if (std.ascii.eqlIgnoreCase(known, name)) return index;
    }
    return null;
}

fn hotkeyIndexAtCompileTime(comptime name: []const u8) usize {
    return comptime hotkeyIndexOf(name) orelse @compileError("not one of hotkey_names: " ++ name);
}

/// Why a key can't be the overlay's, for the window's error box (core/error_messages.zig explains each).
pub const HotkeyRefusal = error{
    /// Insert or Esc: they open Longshot's own in-game menu
    OverlayKeyOpensLongshotMenu,
    /// the overlay's other key is that key already
    OverlayKeysTheSame,
    /// not a key the overlay can use (not one of `hotkey_names`)
    OverlayKeyUnknown,
};

/// A key the overlay can use, and what the player is told about it ("" when nothing).
pub const AcceptedHotkey = struct {
    index: usize,
    /// a key Longshot also uses: what happens when it is pressed; "" for a key only the overlay uses
    warning: []const u8 = "",
};

/// Can key `name` be one of the overlay's two keys while the other one is `other_hotkey_index` (into
/// `hotkey_names`)? Refused: Longshot's menu keys (Insert, Esc), the other key, and names that aren't keys.
/// Accepted with a warning: keys Longshot also uses (F1, F8, F11).
pub fn checkHotkeyChoice(name: []const u8, other_hotkey_index: usize) HotkeyRefusal!AcceptedHotkey {
    const trimmed_name = std.mem.trim(u8, name, " \t");
    for (longshot_menu_key_names) |menu_key_name| {
        if (std.ascii.eqlIgnoreCase(trimmed_name, menu_key_name)) return error.OverlayKeyOpensLongshotMenu;
    }
    const index = hotkeyIndexOf(trimmed_name) orelse return error.OverlayKeyUnknown;
    if (index == other_hotkey_index) return error.OverlayKeysTheSame;
    for (longshot_shared_keys) |shared_key| {
        if (std.ascii.eqlIgnoreCase(trimmed_name, shared_key.name)) return .{ .index = index, .warning = shared_key.warning };
    }
    return .{ .index = index };
}

/// Which of the two keys.
pub const HotkeySlot = enum {
    /// shows and hides the Checks and Items windows
    trackers,
    /// shows and hides the Goggles of Truth bar and the Settings window
    menu,
};

/// These settings with key `slot` set to `name`, when `checkHotkeyChoice` accepts it (the warning is returned
/// with it); unchanged when it refuses.
pub fn withHotkey(settings: OverlaySettings, slot: HotkeySlot, name: []const u8) HotkeyRefusal!struct { settings: OverlaySettings, warning: []const u8 } {
    const other_hotkey_index = switch (slot) {
        .trackers => settings.menu_hotkey_index,
        .menu => settings.hotkey_index,
    };
    const accepted = try checkHotkeyChoice(name, other_hotkey_index);
    var changed = settings;
    switch (slot) {
        .trackers => changed.hotkey_index = accepted.index,
        .menu => changed.menu_hotkey_index = accepted.index,
    }
    return .{ .settings = changed, .warning = accepted.warning };
}

/// The name of key `slot` ("Home").
pub fn hotkeyName(settings: OverlaySettings, slot: HotkeySlot) [:0]const u8 {
    const index = switch (slot) {
        .trackers => settings.hotkey_index,
        .menu => settings.menu_hotkey_index,
    };
    return hotkey_names[if (index < hotkey_names.len) index else 0];
}

/// overlay_settings.toml's text. In `allocator`.
pub fn toText(settings: OverlaySettings, allocator: Allocator) error{OutOfMemory}!String {
    var text = String.init(allocator);
    errdefer text.deinit();
    try text.append("# The Goggles of Truth in-game overlay's settings (its Settings window and the randomizer's Checklist tab write this file).\n\n[overlay]\n");
    try text.appendFmt("# the keys can be: {s}", .{hotkey_names[0]});
    for (hotkey_names[1..]) |name| try text.appendFmt(", {s}", .{name});
    try text.append("\n# (not Insert or Esc: they open Longshot's own menu)");
    try text.appendFmt("\n# shows and hides the Checks and Items windows\nhotkey = \"{s}\"\n", .{settings.hotkeyName(.trackers)});
    try text.appendFmt("# shows and hides the Goggles of Truth bar and the Settings window\nmenu_hotkey = \"{s}\"\n", .{settings.hotkeyName(.menu)});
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

test "the overlay's keys: parsed, saved, and kept off Longshot's menu keys" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const s = arena.allocator();

    // the defaults stay clear of Longshot's menu (Insert, Esc) and of each other
    try std.testing.expectEqualStrings("Home", hotkey_names[default_hotkey_index]);
    try std.testing.expectEqualStrings("F9", hotkey_names[default_menu_hotkey_index]);
    for (hotkey_names) |name| {
        try std.testing.expectError(error.OverlayKeyOpensLongshotMenu, checkHotkeyChoice("Insert", hotkeyIndexOf(name).?));
    }

    // parse: an old file with the bar on Insert gets the new default (F9); key names in any case
    const old_file = OverlaySettings.fromText(s, "[overlay]\nhotkey = \"end\"\nmenu_hotkey = \"Insert\"\n");
    try std.testing.expectEqualStrings("End", old_file.hotkeyName(.trackers));
    try std.testing.expectEqualStrings("F9", old_file.hotkeyName(.menu));
    try std.testing.expect(namesLongshotMenuKey(s, "[overlay]\nhotkey = \"end\"\nmenu_hotkey = \"Insert\"\n"));
    try std.testing.expect(!namesLongshotMenuKey(s, "[overlay]\nhotkey = \"end\"\nmenu_hotkey = \"F9\"\n"));
    // Esc, a key that doesn't exist, and both keys the same are never taken from a file
    const hand_edited = OverlaySettings.fromText(s, "[overlay]\nhotkey = \"Escape\"\nmenu_hotkey = \"Shift\"\n");
    try std.testing.expectEqual(default_hotkey_index, hand_edited.hotkey_index);
    try std.testing.expectEqual(default_menu_hotkey_index, hand_edited.menu_hotkey_index);
    const same_twice = OverlaySettings.fromText(s, "[overlay]\nhotkey = \"F5\"\nmenu_hotkey = \"F5\"\n");
    try std.testing.expectEqualStrings("F5", same_twice.hotkeyName(.trackers));
    try std.testing.expectEqualStrings("F9", same_twice.hotkeyName(.menu));
    const same_as_default = OverlaySettings.fromText(s, "[overlay]\nhotkey = \"F9\"\nmenu_hotkey = \"F9\"\n");
    try std.testing.expect(same_as_default.hotkey_index != same_as_default.menu_hotkey_index);

    // the conflict check: Longshot's menu keys and the other key refused, Longshot's other keys warned about
    const settings = OverlaySettings{};
    try std.testing.expectError(error.OverlayKeyOpensLongshotMenu, settings.withHotkey(.menu, "Insert"));
    try std.testing.expectError(error.OverlayKeyOpensLongshotMenu, settings.withHotkey(.trackers, "esc"));
    try std.testing.expectError(error.OverlayKeyOpensLongshotMenu, settings.withHotkey(.trackers, "Escape"));
    try std.testing.expectError(error.OverlayKeysTheSame, settings.withHotkey(.menu, "Home"));
    try std.testing.expectError(error.OverlayKeyUnknown, settings.withHotkey(.menu, "Caps Lock"));
    const with_f1 = try settings.withHotkey(.menu, "F1");
    try std.testing.expect(with_f1.warning.len > 0);
    try std.testing.expectEqualStrings("F1", with_f1.settings.hotkeyName(.menu));
    const with_end = try settings.withHotkey(.trackers, "End");
    try std.testing.expectEqualStrings("", with_end.warning);

    // save: the chosen keys are written and read back, the other settings kept
    const changed = OverlaySettings{ .icon_size = 64, .hotkey_index = with_end.settings.hotkey_index, .menu_hotkey_index = with_f1.settings.menu_hotkey_index };
    var text = try changed.toText(a);
    defer text.deinit();
    try std.testing.expect(std.mem.indexOf(u8, text.slice(), "hotkey = \"End\"\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, text.slice(), "menu_hotkey = \"F1\"\n") != null);
    const read_back = OverlaySettings.fromText(s, text.slice());
    try std.testing.expectEqualStrings("End", read_back.hotkeyName(.trackers));
    try std.testing.expectEqualStrings("F1", read_back.hotkeyName(.menu));
    try std.testing.expectEqual(@as(f32, 64), read_back.icon_size);
}
