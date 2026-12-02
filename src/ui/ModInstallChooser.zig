//! The Mod Manager's install chooser (src/ui/pages/mod_install_chooser.xml), like Mod Organizer's "Install Mods" box:
//! when a mod's .zip isn't packed the usual way (several versions, each with its own romfs folder, as all-in-one
//! archives are; or no romfs folder), the player names the mod and ticks the files it should have. The install
//! itself is the engine's (ModManager.installChosenArchiveFiles), run as the tab's install job.
//!
//! Model, update, view (AGENTS.md's ELM pattern):
//! - Model: the archive's folders and files as a tree (`nodes`, in tree order: a folder before everything inside
//!   it), each folder folded or unfolded, each file chosen or not; the name typed is read from its field on Install.
//! - Update: `update` takes a `Message` (a checkbox ticked, a folder unfolded, Tick All / Untick All) and changes the
//!   model. Ticking a folder ticks every file inside it.
//! - View: one row per shown node (src/ui/pages/mod_install_row.xml), indented by its depth. Unfolding or folding a
//!   folder makes the rows again on the next timer tick (never inside the arrow's own click); ticking only updates
//!   the rows in place. The summary says how many files are chosen and what keeps them from being installed.
//!
//! Where each chosen file goes in the game: below its first folder named romfs, else from the game's own folder
//! (archive.romfsPathOfArchiveName); other files (a readme) are left out. The defaults: every file that goes into
//! the game is ticked, except a second one that would become the same game file (so two versions in one archive start
//! with the first one only).

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const string = @import("string");
const App = @import("App.zig");
const themes = @import("themes.zig");
const Allocator = std.mem.Allocator;
const String = string.String;
const archive = engine.mod_manager.archive;
const VanillaBase = engine.mod_manager.VanillaBase;
const InstallTree = engine.mod_manager.InstallTree;

const ModInstallChooser = @This();

pub const chooser_xml = @embedFile("pages/mod_install_chooser.xml");
pub const row_xml = @embedFile("pages/mod_install_row.xml");
/// How far each level of folders is indented (logical units), and the row's own left padding.
const indent_per_depth: f32 = 22;
const row_left_padding: f32 = 8;
const folded_arrow = "\u{25B8}";
const unfolded_arrow = "\u{25BE}";

/// What can happen in the chooser.
pub const Message = union(enum) {
    /// a row's checkbox was ticked or unticked
    node_switched: struct { row: usize, chosen: bool },
    /// a folder's arrow: unfold or fold it
    folder_toggled: usize,
    /// Tick All (true) / Untick All (false)
    all_switched: bool,
    /// the window's timer: rows made again after a folder was unfolded or folded
    timer_ticked,
};

/// The widgets of one row (mod_install_row.xml) and the node it shows.
const RowWidgets = struct {
    node_index: usize,
    checkbox: r.Checkbox,
    info: r.Label,
};

gpa: Allocator,
archive_path: String,
/// the model: the archive's folders and files
tree: InstallTree,
/// the dialog while it is open
name_input: ?r.TextInput = null,
rows_box: ?r.Widget = null,
summary: ?r.Label = null,
ok_button: ?r.Widget = null,
row_widgets: std.ArrayList(RowWidgets) = .empty,
/// the rows are made again on the next timer tick
rows_dirty: bool = false,
/// the view is writing the checkboxes: their callbacks change nothing
updating_view: bool = false,

/// The chooser for `archive_path`, its tree made from the archive's file list. `vanilla` (the game, when open) tells
/// which top folders are the game's, for files without a romfs folder. Free with `destroy`.
pub fn create(gpa: Allocator, io: std.Io, archive_path: []const u8, vanilla: ?*VanillaBase) !*ModInstallChooser {
    const self = try gpa.create(ModInstallChooser);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .archive_path = try String.from(gpa, archive_path), .tree = InstallTree.init(gpa) };
    errdefer self.deinitModel();
    const files = try archive.listZipFiles(gpa, io, archive_path);
    defer archive.freeArchiveFiles(gpa, files);
    const names = try gpa.alloc([]const u8, files.len);
    defer gpa.free(names);
    for (files, names) |file, *name| name.* = file.name;
    try self.tree.buildTree(names, vanilla);
    self.tree.chooseDefaults();
    return self;
}

pub fn destroy(self: *ModInstallChooser) void {
    self.deinitModel();
    self.gpa.destroy(self);
}

fn deinitModel(self: *ModInstallChooser) void {
    self.tree.deinit();
    self.row_widgets.deinit(self.gpa);
    self.archive_path.deinit();
}

// ------------------------------------------------------------------------------------------------------- model

/// The chosen files' names inside the archive, for the install (in `allocator`).
pub fn chosenArchiveNames(self: *const ModInstallChooser, allocator: Allocator) Allocator.Error![]const []const u8 {
    return self.tree.chosenArchiveNames(allocator);
}

/// The name typed for the mod ("" while the dialog is closed).
pub fn typedName(self: *const ModInstallChooser) []const u8 {
    const input = self.name_input orelse return "";
    return input.getText();
}

/// Whether the choice can be installed now (something chosen, no two files on the same game file).
pub fn canInstall(self: *const ModInstallChooser) bool {
    return self.tree.canInstall();
}

// ------------------------------------------------------------------------------------------------------ update

/// Changes the model by `message` and shows the result.
pub fn update(self: *ModInstallChooser, app: *App, message: Message) void {
    switch (message) {
        .timer_ticked => {
            if (self.rows_dirty) self.remakeRows(app);
            return;
        },
        .node_switched => |switched| {
            if (self.updating_view or switched.row >= self.row_widgets.items.len) return;
            self.tree.setChosen(self.row_widgets.items[switched.row].node_index, switched.chosen);
        },
        .folder_toggled => |row| {
            if (row >= self.row_widgets.items.len) return;
            const node = &self.tree.nodes.items[self.row_widgets.items[row].node_index];
            if (!node.is_folder) return;
            node.unfolded = !node.unfolded;
            // not inside the arrow's own click
            self.rows_dirty = true;
            return;
        },
        .all_switched => |chosen| {
            for (self.tree.nodes.items) |*node| {
                if (!node.is_folder) node.chosen = chosen;
            }
        },
    }
    self.updateRowsInPlace(app);
}

// -------------------------------------------------------------------------------------------------------- view

/// Opens the dialog (its rows made at once). `onClosed` runs when it closes (Raven deletes the widgets then).
pub fn open(self: *ModInstallChooser, app: *App, comptime onClosed: fn (*App, r.Widget, i32) void) error{ChooserNotMade}!void {
    const content = r.Widget.createFromXml(chooser_xml) catch return error.ChooserNotMade;
    errdefer content.destroy();
    self.name_input = ((content.find("mi_name_input") orelse return error.ChooserNotMade).as(r.TextInput)) orelse return error.ChooserNotMade;
    self.rows_box = content.find("mi_rows") orelse return error.ChooserNotMade;
    self.summary = ((content.find("mi_summary") orelse return error.ChooserNotMade).as(r.Label)) orelse return error.ChooserNotMade;
    self.ok_button = content.find("mi_ok");
    const archive_stem = std.fs.path.stem(std.fs.path.basename(self.archive_path.slice()));
    self.name_input.?.setText(app.z(archive_stem));
    self.name_input.?.setPlaceholder(app.z(archive_stem));
    self.remakeRows(app);
    r.dialogOpen(app.window, content, app, onClosed);
}

/// The dialog closed: its widgets are gone.
pub fn forgetWidgets(self: *ModInstallChooser) void {
    self.name_input = null;
    self.rows_box = null;
    self.summary = null;
    self.ok_button = null;
    self.row_widgets.clearRetainingCapacity();
}

/// Closes the dialog (its `onClosed` runs).
pub fn close(self: *ModInstallChooser) void {
    const input = self.name_input orelse return;
    r.dialogClose(input.widget(), 0);
}

/// One row per shown node: a folded folder's nodes aren't shown.
fn remakeRows(self: *ModInstallChooser, app: *App) void {
    self.rows_dirty = false;
    const rows_box = self.rows_box orelse return;
    rows_box.clearChildren();
    self.row_widgets.clearRetainingCapacity();
    var node_index: usize = 0;
    while (node_index < self.tree.nodes.items.len) {
        const node = &self.tree.nodes.items[node_index];
        const widgets = self.makeRow(app, node_index) catch break;
        _ = rows_box.addChild(widgets.row);
        self.row_widgets.append(self.gpa, widgets.row_widgets) catch break;
        node_index = if (node.is_folder and !node.unfolded) node.subtree_end else node_index + 1;
    }
    self.updateRowsInPlace(app);
}

fn makeRow(self: *ModInstallChooser, app: *App, node_index: usize) error{RowNotMade}!struct { row: r.Widget, row_widgets: RowWidgets } {
    const node = &self.tree.nodes.items[node_index];
    const content = r.Widget.createFromXml(row_xml) catch return error.RowNotMade;
    errdefer content.destroy();
    const row = content.as(r.Border) orelse return error.RowNotMade;
    const checkbox = ((content.find("mi_row_check") orelse return error.RowNotMade).as(r.Checkbox)) orelse return error.RowNotMade;
    const info = ((content.find("mi_row_info") orelse return error.RowNotMade).as(r.Label)) orelse return error.RowNotMade;
    const expand = ((content.find("mi_row_expand") orelse return error.RowNotMade).as(r.Button)) orelse return error.RowNotMade;
    row.setPadding(row_left_padding + indent_per_depth * @as(f32, @floatFromInt(node.depth)), 1, 8, 1);
    checkbox.setText(app.z(node.name.slice()));
    if (node.is_folder) {
        expand.setText(if (node.unfolded) unfolded_arrow else folded_arrow);
    } else {
        // a file: no arrow, but its place kept so names line up
        expand.widget().setVisibility(.hidden);
    }
    // the row's index rides along with its widgets (+1: a null handle means none)
    const handle: ?*anyopaque = @ptrFromInt(self.row_widgets.items.len + 1);
    checkbox.widget().setUserHandle(handle);
    expand.widget().setUserHandle(handle);
    checkbox.setChangedCallback(app, onRowCheckboxChanged);
    return .{ .row = content, .row_widgets = .{ .node_index = node_index, .checkbox = checkbox, .info = info } };
}

/// Each row's tick and info, and the summary, from the model.
fn updateRowsInPlace(self: *ModInstallChooser, app: *App) void {
    self.updating_view = true;
    defer self.updating_view = false;
    for (self.row_widgets.items) |widgets| {
        const node = &self.tree.nodes.items[widgets.node_index];
        const counts = self.tree.countFiles(widgets.node_index);
        const ticked = counts.files > 0 and counts.chosen == counts.files;
        if (widgets.checkbox.isChecked() != ticked) widgets.checkbox.setChecked(ticked);
        if (node.is_folder) {
            // "x of n ticked" only for a folder partly ticked (its checkbox shows unticked)
            widgets.info.setText(if (counts.chosen == 0 or counts.chosen == counts.files)
                app.fmtZ("{d} {s}", .{ counts.files, if (counts.files == 1) "file" else "files" })
            else
                app.fmtZ("{d} of {d} {s} ticked", .{ counts.chosen, counts.files, if (counts.files == 1) "file" else "files" }));
        } else if (node.game_path) |game_path| {
            widgets.info.setText(app.fmtZ("\u{2192} {s}", .{game_path}));
        } else {
            widgets.info.setText("not a game file (left out)");
        }
    }
    self.showSummary(app);
}

fn showSummary(self: *ModInstallChooser, app: *App) void {
    const summary = self.summary orelse return;
    const check = self.tree.checkChoice();
    const can_install = check.chosen_count > 0 and check.duplicate_game_path == null;
    if (self.ok_button) |button| button.setEnabled(can_install);
    if (check.duplicate_game_path) |game_path| {
        summary.setColor(themes.codeColors().danger);
        return summary.setText(app.fmtZ("Two ticked files would both become the game's {s}: untick one of them.", .{game_path}));
    }
    if (check.chosen_count == 0) {
        summary.setColor(themes.codeColors().danger);
        return summary.setText("Tick the files the mod should have.");
    }
    summary.setColor(themes.codeColors().muted);
    const left_out = check.chosen_count - check.game_file_count;
    summary.setText(if (left_out == 0)
        app.fmtZ("{d} {s} ticked.", .{ check.chosen_count, if (check.chosen_count == 1) "file" else "files" })
    else
        app.fmtZ("{d} {s} ticked ({d} not a game file: left out).", .{ check.chosen_count, if (check.chosen_count == 1) "file" else "files", left_out }));
}

// --------------------------------------------------------------------------------------------- Raven callbacks

fn rowIndexOfWidget(widget: r.Widget) ?usize {
    const handle = widget.getUserHandle() orelse return null;
    return @intFromPtr(handle) - 1;
}

fn onRowCheckboxChanged(app: *App, checkbox: r.Checkbox, checked: bool) void {
    const chooser = app.mod_manager_tab.install_chooser orelse return;
    const row = rowIndexOfWidget(checkbox.widget()) orelse return;
    chooser.update(app, .{ .node_switched = .{ .row = row, .chosen = checked } });
}

fn onRowExpand(app: *App, sender: ?r.Widget, _: [:0]const u8) void {
    const chooser = app.mod_manager_tab.install_chooser orelse return;
    const row = rowIndexOfWidget(sender orelse return) orelse return;
    chooser.update(app, .{ .folder_toggled = row });
}

fn onChooseAll(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    const chooser = app.mod_manager_tab.install_chooser orelse return;
    chooser.update(app, .{ .all_switched = true });
}

fn onChooseNone(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    const chooser = app.mod_manager_tab.install_chooser orelse return;
    chooser.update(app, .{ .all_switched = false });
}

/// The chooser's own actions (Install and Cancel are the tab's: they start or drop the install).
pub fn bindActions(app: *App) void {
    r.actionBind("mi.row.expand", app, onRowExpand);
    r.actionBind("mi.choose_all", app, onChooseAll);
    r.actionBind("mi.choose_none", app, onChooseNone);
}
