//! Checks the window's pages (src/ui/pages/*.xml) against the setting table (src/settings/table.zig). Why: every
//! setting row is written out in its page's XML (AGENTS.md: every widget is defined in XML), while the table
//! holds what the generator reads (keys, options, defaults) and the same labels and tooltips. This test fails when
//! the two drift apart: a setting without its row, a row's control, label, tooltip, options or status badge that no
//! longer matches its setting. Part of the engine's tests (`zig build test`), so it needs no window.
//!
//! A setting row, as the pages write it (src/ui/App.zig finds the control and badge by these names):
//!
//!     <HBox Spacing="12">
//!       <Label Text="<label>" ... Tooltip="<tip>"/>                     (not for a switch: its Text is the label)
//!       <ComboBox Name="set_<key>" OnChanged="set.<key>" ... Items="<option labels>" Tooltip="<tip>"/>
//!       [<ExeFsBadge/>]                                                 (a setting that changes the game's code)
//!       <StableBadge Name="badge_<key>" LabelName="badgelab_<key>"/>    (the badge of the setting's status)
//!     </HBox>
//!
//! Labels and option labels are the table's without their status notes ("(experimental)", "(testing)"): the
//! badge shows the status instead. A choice's badge is that of its default option (the window recolours it).

const std = @import("std");
const settings = @import("../settings/settings.zig");
const seedchecklist = @import("../core/seedchecklist.zig");
const OverlaySettings = @import("../platform/OverlaySettings.zig");
const cosmetics = @import("../settings/cosmetics.zig");

/// Every page file, as layout.zig builds them into the window.
const pages = [_]struct { file: []const u8, xml: []const u8 }{
    .{ .file = "general_settings.xml", .xml = @embedFile("pages/general_settings.xml") },
    .{ .file = "world.xml", .xml = @embedFile("pages/world.xml") },
    .{ .file = "items.xml", .xml = @embedFile("pages/items.xml") },
    .{ .file = "dungeon_items.xml", .xml = @embedFile("pages/dungeon_items.xml") },
    .{ .file = "starting_inventory.xml", .xml = @embedFile("pages/starting_inventory.xml") },
    .{ .file = "cosmetics.xml", .xml = @embedFile("pages/cosmetics.xml") },
    .{ .file = "quality_of_life.xml", .xml = @embedFile("pages/quality_of_life.xml") },
    .{ .file = "exclusions.xml", .xml = @embedFile("pages/exclusions.xml") },
    .{ .file = "checklist.xml", .xml = @embedFile("pages/checklist.xml") },
};

/// `text` as an XML attribute value is written in the pages (line breaks as &#10;).
fn escapedAttribute(allocator: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (text) |c| switch (c) {
        '&' => try out.appendSlice(allocator, "&amp;"),
        '<' => try out.appendSlice(allocator, "&lt;"),
        '>' => try out.appendSlice(allocator, "&gt;"),
        '"' => try out.appendSlice(allocator, "&quot;"),
        '\n' => try out.appendSlice(allocator, "&#10;"),
        else => try out.append(allocator, c),
    };
    return out.items;
}

/// The page holding `needle` exactly once across all pages, or an error naming how often it was found.
const Found = struct { page: []const u8, file: []const u8, at: usize };

fn findOnce(needle: []const u8) !Found {
    var found: ?Found = null;
    var count: usize = 0;
    for (pages) |p| {
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, p.xml, from, needle)) |at| : (from = at + needle.len) {
            count += 1;
            found = .{ .page = p.xml, .file = p.file, .at = at };
        }
    }
    if (count != 1) {
        std.debug.print("src/ui/pages: {s} found {d} times (expected once)\n", .{ needle, count });
        return error.PageMismatch;
    }
    return found.?;
}

/// The setting row around `at`: from the <HBox before it to the </HBox> after it.
fn rowAround(page: []const u8, at: usize) []const u8 {
    const start = std.mem.lastIndexOf(u8, page[0..at], "<HBox") orelse 0;
    const end = std.mem.indexOfPos(u8, page, at, "</HBox>") orelse page.len;
    return page[start..end];
}

fn expectInRow(row: []const u8, key: []const u8, what: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, row, needle) != null) return;
    std.debug.print("src/ui/pages: the row of setting {s} has no {s} matching src/settings/table.zig:\n  expected {s}\n", .{ key, what, needle });
    return error.PageMismatch;
}

test "every setting's row in src/ui/pages matches src/settings/table.zig" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    for (&settings.specs) |*s| {
        const key = @tagName(s.key);
        var label_buffer: [512]u8 = undefined;
        const split = settings.splitStatus(&label_buffer, s.label);
        if (s.kind == .list) {
            // a list setting has a page of its own (Exclusions, Starting Inventory), titled by its tab, with its
            // status badge
            const title = try std.fmt.allocPrint(a, "Slot.Title=\"{s}\"", .{s.tab});
            const page = try findOnce(title);
            const badge = try std.fmt.allocPrint(a, "<{s}", .{settings.badgeWidgetName(split.status)});
            try expectInRow(page.page, key, "status badge on its page", badge);
            continue;
        }

        const control_tag = switch (s.kind) {
            .boolean => "Checkbox",
            .int => "SpinBox",
            .choice => "ComboBox",
            .list => unreachable,
        };
        const found = try findOnce(try std.fmt.allocPrint(a, "Name=\"set_{s}\"", .{key}));
        const row = rowAround(found.page, found.at);
        try expectInRow(row, key, "control", try std.fmt.allocPrint(a, "<{s} Name=\"set_{s}\"", .{ control_tag, key }));
        try expectInRow(row, key, "action", try std.fmt.allocPrint(a, "OnChanged=\"set.{s}\"", .{key}));
        try expectInRow(row, key, "label", try std.fmt.allocPrint(a, "Text=\"{s}\"", .{try escapedAttribute(a, split.text)}));
        try expectInRow(row, key, "tooltip", try std.fmt.allocPrint(a, "Tooltip=\"{s}\"", .{try escapedAttribute(a, s.tip)}));
        if (s.kind == .choice) {
            var items: std.ArrayList(u8) = .empty;
            for (s.options, 0..) |o, i| {
                if (i > 0) try items.append(a, '|');
                var option_buffer: [256]u8 = undefined;
                const option_label = settings.splitStatus(&option_buffer, o.label).text;
                // "|" separates the drop-down's items, so an option's own "|" is written "/"
                const without_bars = try std.mem.replaceOwned(u8, a, option_label, "|", "/");
                try items.appendSlice(a, try escapedAttribute(a, without_bars));
            }
            try expectInRow(row, key, "options", try std.fmt.allocPrint(a, "Items=\"{s}\"", .{items.items}));
        }
        const status = if (s.kind == .choice) settings.settingStatus(s.key, s.default.choice) else split.status;
        const badge_name = try std.fmt.allocPrint(a, "Name=\"badge_{s}\"", .{key});
        if (s.has_own_status_badge) {
            try expectInRow(row, key, "status badge", try std.fmt.allocPrint(a, "<{s} {s} LabelName=\"badgelab_{s}\"/>", .{
                settings.badgeWidgetName(status), badge_name, key,
            }));
        } else if (std.mem.indexOf(u8, row, badge_name) != null) {
            std.debug.print("src/ui/pages: the row of setting {s} has a status badge, but src/settings/table.zig says has_own_status_badge = false\n", .{key});
            return error.PageMismatch;
        }
        // the "exeFS change" badge: on exactly the rows of the settings that change the game's code
        const exefs_badge = "<" ++ settings.exefs_badge_widget ++ "/>";
        const row_has_exefs_badge = std.mem.indexOf(u8, row, exefs_badge) != null;
        if (row_has_exefs_badge != s.changes_game_code) {
            std.debug.print("src/ui/pages: the row of setting {s} {s} {s}, but src/settings/table.zig says changes_game_code = {}\n", .{
                key, if (row_has_exefs_badge) "has" else "lacks", exefs_badge, s.changes_game_code,
            });
            return error.PageMismatch;
        }
    }
}

test "the exeFS change badge is declared in src/ui/widgets.xml" {
    const widgets_xml = @embedFile("widgets.xml");
    try std.testing.expect(std.mem.indexOf(u8, widgets_xml, "<Widget Name=\"" ++ settings.exefs_badge_widget ++ "\"") != null);
}

/// The page markers a page itself holds: a section in its own file, which src/ui/layout.zig puts in there
/// (page_definitions lists the page before its section).
const section_markers = [_]struct { file: []const u8, marker: []const u8 }{
    // the QOL/Cosmetics tab: the Cosmetics section after the Quality of Life cards
    .{ .file = "quality_of_life.xml", .marker = "<!--@@page cosmetics@@-->" },
};

test "no page still has a generated-part marker" {
    for (pages) |p| {
        var search_from: usize = 0;
        while (std.mem.indexOfPos(u8, p.xml, search_from, "<!--@@")) |marker_start| {
            search_from = marker_start + 1;
            const is_section_marker = for (section_markers) |section| {
                if (std.mem.eql(u8, section.file, p.file) and std.mem.startsWith(u8, p.xml[marker_start..], section.marker)) break true;
            } else false;
            if (is_section_marker) continue;
            std.debug.print("src/ui/pages/{s}: a <!--@@...@@--> marker is left (nothing fills it in any more)\n", .{p.file});
            return error.PageMismatch;
        }
    }
}

test "every item tracker entry has its icon in src/ui/pages/checklist.xml" {
    const checklist_xml = @embedFile("pages/checklist.xml");
    for (seedchecklist.tracker_entries) |entry| {
        var buffer: [256]u8 = undefined;
        // the icon as src/ui/ChecklistTab.zig finds it (by name; it binds the clicks and the drawing itself), written
        // out once. Its attributes may come in any order (Slot.Row/Slot.Column first in the dungeon grid), so the name
        // is looked for on its own and its element must be a Custom widget.
        const name_attribute = try std.fmt.bufPrint(&buffer, " Name=\"cl_track_{s}\"", .{entry.id});
        var icon_count: usize = 0;
        var search_from: usize = 0;
        while (std.mem.indexOfPos(u8, checklist_xml, search_from, name_attribute)) |name_at| {
            search_from = name_at + name_attribute.len;
            const element_start = std.mem.lastIndexOfScalar(u8, checklist_xml[0..name_at], '<') orelse continue;
            if (std.mem.startsWith(u8, checklist_xml[element_start..], "<Custom ")) icon_count += 1;
        }
        if (icon_count != 1) {
            std.debug.print("src/ui/pages/checklist.xml: tracker entry {s} needs one <Custom Name=\"cl_track_{s}\"/> (found {d})\n", .{ entry.id, entry.id, icon_count });
            return error.PageMismatch;
        }
    }
    _ = try findOnce("Name=\"cl_icon_size\"");
}

test "the Auto Detect box and button have the names and actions the window binds" {
    // src/ui/AutoDetectBox.zig finds the list by name and src/ui/App.zig binds these actions
    const auto_detect_page = @embedFile("pages/auto_detect.xml");
    const box_needles = [_][]const u8{ "Name=\"auto_detect_list\"", "OnActivated=\"auto_detect.use\"", "OnClicked=\"auto_detect.use\"", "OnClicked=\"auto_detect.cancel\"" };
    for (box_needles) |needle| {
        if (std.mem.indexOf(u8, auto_detect_page, needle) == null) {
            std.debug.print("src/ui/pages/auto_detect.xml has no {s}\n", .{needle});
            return error.PageMismatch;
        }
    }
    _ = try findOnce("OnClicked=\"rando.auto_detect\"");
}

test "the overlay key pickers in src/ui/pages/checklist.xml list OverlaySettings.hotkey_names, never Insert or Esc" {
    // src/ui/ChecklistTab.zig takes a picker's item number as the index into OverlaySettings.hotkey_names
    var expected_items: std.ArrayList(u8) = .empty;
    defer expected_items.deinit(std.testing.allocator);
    for (OverlaySettings.hotkey_names, 0..) |name, index| {
        if (index > 0) try expected_items.append(std.testing.allocator, '|');
        try expected_items.appendSlice(std.testing.allocator, name);
    }
    const items_attribute = try std.fmt.allocPrint(std.testing.allocator, "Items=\"{s}\"", .{expected_items.items});
    defer std.testing.allocator.free(items_attribute);
    for ([_][]const u8{ "trackers", "menu" }) |slot_name| {
        var name_buffer: [64]u8 = undefined;
        const found = try findOnce(try std.fmt.bufPrint(&name_buffer, "<ComboBox Name=\"cl_overlay_{s}_key\"", .{slot_name}));
        const element_end = std.mem.indexOfScalarPos(u8, found.page, found.at, '>') orelse return error.PageMismatch;
        const element = found.page[found.at..element_end];
        if (std.mem.indexOf(u8, element, items_attribute) == null) {
            std.debug.print("src/ui/pages/checklist.xml: cl_overlay_{s}_key needs {s}\n", .{ slot_name, items_attribute });
            return error.PageMismatch;
        }
        var action_buffer: [64]u8 = undefined;
        if (std.mem.indexOf(u8, element, try std.fmt.bufPrint(&action_buffer, "OnChanged=\"cl.overlay_{s}_key\"", .{slot_name})) == null) return error.PageMismatch;
    }
    try std.testing.expect(std.mem.indexOf(u8, expected_items.items, "Insert") == null);
    try std.testing.expect(std.mem.indexOf(u8, expected_items.items, "Esc") == null);
    _ = try findOnce("Name=\"cl_overlay_keys_lab\"");
}

test "the tunic Blend Mode box in src/ui/pages/cosmetics.xml lists cosmetics.tunic_blend_mode_labels" {
    // src/ui/CosmeticsTab.zig takes the box's item number as the TunicBlendMode
    var expected_items: std.ArrayList(u8) = .empty;
    defer expected_items.deinit(std.testing.allocator);
    for (cosmetics.tunic_blend_mode_labels, 0..) |label, index| {
        if (index > 0) try expected_items.append(std.testing.allocator, '|');
        try expected_items.appendSlice(std.testing.allocator, label);
    }
    const items_attribute = try std.fmt.allocPrint(std.testing.allocator, "Items=\"{s}\"", .{expected_items.items});
    defer std.testing.allocator.free(items_attribute);
    const found = try findOnce("<ComboBox Name=\"cosmetic_tunic_blend_mode\"");
    try std.testing.expectEqualStrings("cosmetics.xml", found.file);
    const element_end = std.mem.indexOfScalarPos(u8, found.page, found.at, '>') orelse return error.PageMismatch;
    const element = found.page[found.at..element_end];
    if (std.mem.indexOf(u8, element, items_attribute) == null) {
        std.debug.print("src/ui/pages/cosmetics.xml: cosmetic_tunic_blend_mode needs {s}\n", .{items_attribute});
        return error.PageMismatch;
    }
    if (std.mem.indexOf(u8, element, "OnChanged=\"cosmetic.tunic_blend_mode\"") == null) return error.PageMismatch;
}

test "every cosmetic color option has its row in src/ui/pages/cosmetics.xml, with its label, tip and game color" {
    const cosmetics_xml = @embedFile("pages/cosmetics.xml");
    for ([_][]const u8{ "OnClicked=\"cosmetic.randomize_all\"", "OnClicked=\"cosmetic.reset_all\"" }) |needle| {
        if (std.mem.indexOf(u8, cosmetics_xml, needle) == null) {
            std.debug.print("src/ui/pages/cosmetics.xml has no {s}\n", .{needle});
            return error.PageMismatch;
        }
    }
    const allocator = std.testing.allocator;
    for (cosmetics.color_option_specs) |spec| {
        const key_name = @tagName(spec.key);
        // the names and actions src/ui/CosmeticsTab.zig finds and binds, each written out once
        const picker_name = try std.fmt.allocPrint(allocator, "PickerName=\"cosmetic_picker_{s}\"", .{key_name});
        defer allocator.free(picker_name);
        const found = try findOnce(picker_name);
        try std.testing.expectEqualStrings("cosmetics.xml", found.file);
        var arena_state = std.heap.ArenaAllocator.init(allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const hex_code = spec.game_color.hexCode();
        if (spec.row_id) |row_id| {
            // a swatch: inside its row (after the row's start, before that row's end) with its short label
            const swatch_start = std.mem.lastIndexOf(u8, found.page[0..found.at], "<CosmeticColorSwatch") orelse return error.PageMismatch;
            const swatch_end = std.mem.indexOfPos(u8, found.page, found.at, "/>") orelse return error.PageMismatch;
            const swatch = found.page[swatch_start..swatch_end];
            const needles = [_][]const u8{
                try std.fmt.allocPrint(a, "Label=\"{s}\"", .{try escapedAttribute(a, spec.swatch_label)}),
                try std.fmt.allocPrint(a, "Tip=\"{s}\"", .{try escapedAttribute(a, spec.tip)}),
                try std.fmt.allocPrint(a, "GameColor=\"{s}\"", .{hex_code.slice()}),
            };
            for (needles) |needle| try expectInRow(swatch, key_name, "attribute", needle);
            const row_start = std.mem.lastIndexOf(u8, found.page[0..swatch_start], "<CosmeticColorRow") orelse return error.PageMismatch;
            const row_close = std.mem.indexOfPos(u8, found.page, row_start, "</CosmeticColorRow>") orelse return error.PageMismatch;
            if (row_close < swatch_end) {
                std.debug.print("src/ui/pages/cosmetics.xml: the swatch of {s} is in no CosmeticColorRow\n", .{key_name});
                return error.PageMismatch;
            }
            const row_element_end = std.mem.indexOfScalarPos(u8, found.page, row_start, '>') orelse return error.PageMismatch;
            const row_action = try std.fmt.allocPrint(a, "RandomizeAction=\"cosmetic.randomize_row.{s}\"", .{row_id});
            try expectInRow(found.page[row_start..row_element_end], key_name, "row", row_action);
            continue;
        }
        const row_start = std.mem.lastIndexOf(u8, found.page[0..found.at], "<CosmeticColorOption") orelse return error.PageMismatch;
        const row_end = std.mem.indexOfPos(u8, found.page, found.at, "/>") orelse return error.PageMismatch;
        const row = found.page[row_start..row_end];
        const needles = [_][]const u8{
            try std.fmt.allocPrint(a, "Label=\"{s}\"", .{try escapedAttribute(a, spec.label)}),
            try std.fmt.allocPrint(a, "Tip=\"{s}\"", .{try escapedAttribute(a, spec.tip)}),
            try std.fmt.allocPrint(a, "GameColor=\"{s}\"", .{hex_code.slice()}),
            try std.fmt.allocPrint(a, "CodeName=\"cosmetic_code_{s}\"", .{key_name}),
            try std.fmt.allocPrint(a, "RandomizeAction=\"cosmetic.randomize.{s}\"", .{key_name}),
            try std.fmt.allocPrint(a, "DefaultAction=\"cosmetic.default.{s}\"", .{key_name}),
        };
        for (needles) |needle| try expectInRow(row, key_name, "attribute", needle);
    }
    // every row: its label, tip and both actions, written out once
    for (cosmetics.color_row_specs) |row| {
        var arena_state = std.heap.ArenaAllocator.init(allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const found = try findOnce(try std.fmt.allocPrint(a, "RandomizeAction=\"cosmetic.randomize_row.{s}\"", .{row.id}));
        const row_start = std.mem.lastIndexOf(u8, found.page[0..found.at], "<CosmeticColorRow") orelse return error.PageMismatch;
        const row_element_end = std.mem.indexOfScalarPos(u8, found.page, row_start, '>') orelse return error.PageMismatch;
        const row_element = found.page[row_start..row_element_end];
        const needles = [_][]const u8{
            try std.fmt.allocPrint(a, "Label=\"{s}\"", .{try escapedAttribute(a, row.label)}),
            try std.fmt.allocPrint(a, "Tip=\"{s}\"", .{try escapedAttribute(a, row.tip)}),
            try std.fmt.allocPrint(a, "DefaultAction=\"cosmetic.default_row.{s}\"", .{row.id}),
        };
        for (needles) |needle| try expectInRow(row_element, row.id, "attribute", needle);
    }
}
