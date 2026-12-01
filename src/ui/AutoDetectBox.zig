//! The Auto Detect box (src/ui/pages/auto_detect.xml): shown when Auto Detect, next to the output folder's Browse,
//! finds more than one game or emulator mods folder on the computer (platform/modsfolders.zig). It lists each one:
//! the launcher, its version or profile, and the mods folder; the player picks the one to write seeds to.
//!
//! ELM: `rowText` is the view of one found folder (pure), `show` draws the box from its XML with those rows (the
//! rows are the only part made in code, because they depend on what is installed). The found folders are the
//! window's model (App.auto_detect_found); the box's actions (`use_action`, `cancel_action`) are bound once by
//! App.bind, and `selectedRow` reads which row was picked.

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const string = @import("string");
const Allocator = std.mem.Allocator;
const FoundModsFolder = engine.modsfolders.FoundModsFolder;

pub const auto_detect_xml = @embedFile("pages/auto_detect.xml");
pub const use_action = "auto_detect.use";
pub const cancel_action = "auto_detect.cancel";
/// the list the rows go in (named in auto_detect.xml)
const list_name = "auto_detect_list";

/// One row of the list: "Longshot (Nightly)  ·  profile Default  ·  nightly-978-dae49479  ·  C:\...\mods" (the
/// profile and version left out when unknown). Zero-terminated for Raven, in `allocator`.
pub fn rowText(allocator: Allocator, found: FoundModsFolder) Allocator.Error![:0]const u8 {
    const separator = "  \u{00B7}  ";
    var text = try string.String.fmt(allocator, "{s}", .{found.launcher.displayName()});
    defer text.deinit();
    if (found.profile.len > 0) try text.appendFmt(separator ++ "profile {s}", .{found.profile});
    if (found.version.len > 0) try text.appendFmt(separator ++ "{s}", .{found.version});
    try text.appendFmt(separator ++ "{s}", .{found.mods_folder});
    return allocator.dupeSentinel(u8, text.slice(), 0);
}

pub const BoxNotMade = error{BoxNotMade};

/// Shows the box as a dialog of `window`, one row per entry of `found` (in that order: the row index is the index
/// into `found`), the first row selected. `allocator` holds the row texts until the call returns (Raven copies them).
pub fn show(allocator: Allocator, window: r.Window, found: []const FoundModsFolder) (BoxNotMade || Allocator.Error)!void {
    const content = r.Widget.createFromXml(auto_detect_xml) catch return error.BoxNotMade;
    errdefer content.destroy();
    const list_widget = content.find(list_name) orelse return error.BoxNotMade;
    const list = list_widget.as(r.ListView) orelse return error.BoxNotMade;
    for (found) |entry| _ = list.addItem(try rowText(allocator, entry));
    if (found.len > 0) list.setSelected(0);
    r.dialogOpen(window, content, {}, null);
}

/// The row selected in the box `sender` (its button or its list) is in, or null when none is.
pub fn selectedRow(sender: ?r.Widget) ?usize {
    const box = boxAround(sender orelse return null) orelse return null;
    const list_widget = box.find(list_name) orelse return null;
    const list = list_widget.as(r.ListView) orelse return null;
    const selected = list.getSelected();
    return if (selected < 0) null else @intCast(selected);
}

/// Closes the box `sender` is in.
pub fn close(sender: ?r.Widget) void {
    if (sender) |widget| r.dialogClose(widget, 0);
}

/// The Auto Detect box a widget is in: its nearest parent holding the list.
fn boxAround(widget: r.Widget) ?r.Widget {
    var current: ?r.Widget = widget;
    while (current) |candidate| : (current = candidate.getParent()) {
        if (candidate.find(list_name) != null) return candidate;
    }
    return null;
}
