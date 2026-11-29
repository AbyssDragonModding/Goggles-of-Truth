//! The window's Checklist tab (src/ui/pages/checklist.xml): a tracker for the seed being played.
//!
//! Model, update, view (AGENTS.md's ELM pattern):
//! - Model: the seed's checklist (core/seedchecklist.zig: its checks by area, which are done, the item tracker) and
//!   the areas of the scanned game's locations. The seed is the one switched on in the output folder (the ▶ seed of
//!   the General Settings tab's seed list, the one Launch Game plays).
//! - Update: `update` takes a `Message` (a check double-clicked, a tracker button clicked, the notes edited, a
//!   reload, the tab opened, a new scan), changes the model and saves it to checklist.toml in the seed's folder.
//!   The notes are saved once typing has paused for a second (the timer), not on every key.
//! - Track save: with the switch on, the timer looks at the game's newest save of the seed once a second; when the
//!   game has written it again, it is read (platform/gamesave.zig) and what it holds is marked
//!   (SeedChecklist.applyGameSave).
//! - View: `showAll` writes the model into the page's widgets: one list row per area heading and per check (the
//!   rows are the only part made at run time), the seed line, the notes and each tracker button's text and style.

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const App = @import("App.zig");
const themes = @import("themes.zig");
const Allocator = std.mem.Allocator;
const seedchecklist = engine.seedchecklist;
const SeedChecklist = seedchecklist.SeedChecklist;
const tracker_entries = seedchecklist.tracker_entries;
const tracker_entry_count = seedchecklist.tracker_entry_count;

const ChecklistTab = @This();

/// What a row of the check list shows.
const ListRow = union(enum) {
    /// index into the checklist's areas
    area_heading: usize,
    /// index into the checklist's checks
    check: usize,
};

/// What can happen on the tab.
pub const Message = union(enum) {
    /// a row of the check list was double-clicked (its index; -1 for none)
    check_row_activated: i32,
    /// tracker entry (index into seedchecklist.tracker_entries) was clicked
    tracker_clicked: usize,
    /// the notes box was edited (its whole text, valid during the call)
    notes_edited: []const u8,
    /// the window's timer (every 0.1 s): saves edited notes once typing has paused
    timer_ticked,
    /// Reload: read the seed switched on now, and its files, again
    reload_requested,
    /// the tab was opened, or the seed list changed: load the seed switched on if it's another one
    active_seed_may_have_changed,
    /// a scan found the game's location areas (`location_areas` holds them now)
    location_areas_changed,
    /// the area filter's text changed (valid during the call)
    area_filter_changed: []const u8,
    /// Collapse All (true) or Expand All (false)
    all_areas_collapsed: bool,
    /// the Track save switch was turned on or off
    track_save_switched: bool,
};

gpa: Allocator,
// widgets (checklist.xml)
page: r.Widget,
check_list: r.ListView,
seed_label: r.Label,
notes_editor: r.TextEditor,
track_save_switch: r.Checkbox,
tracker_buttons: [tracker_entry_count]r.Button,

// the model
/// the seed's checklist (null: no seed switched on, or it couldn't be read; `problem` says why)
checklist: ?SeedChecklist = null,
/// why there's no checklist (shown on the seed line): a literal, or text in `problem_buffer`
problem: []const u8 = "",
problem_buffer: [512]u8 = undefined,
/// the check list's rows, made from the checklist by `showCheckList`
rows: std.ArrayList(ListRow) = .empty,
/// each location's hint area from the last scan (null until a scan), in `location_area_arena`
location_areas: ?seedchecklist.LocationAreas = null,
/// each check's placed object (actor hashes) from the last scan, for Track save; in `location_area_arena`
check_object_keys: ?seedchecklist.CheckObjectKeys = null,
location_area_arena: std.heap.ArenaAllocator,
/// the game is scanned once by itself, the first time the tab shows a seed and no scan was made yet
asked_for_scan: bool = false,
/// checklist.toml couldn't be written: said once per seed
save_warned: bool = false,
/// the notes were edited and not saved yet; `notes_quiet_ticks` counts the timer's ticks since the last edit
notes_unsaved: bool = false,
notes_quiet_ticks: u32 = 0,
/// the check list shows only the areas whose name holds this text (any case); empty shows all. Owned.
area_filter: std.ArrayList(u8) = .empty,
/// Track save: the save last read (its path in `save_path_buffer`) and when the game wrote it; timer ticks since the
/// last look
save_path_buffer: [1024]u8 = undefined,
save_path_len: usize = 0,
save_mtime: ?i96 = null,
save_ticks: u32 = 0,
/// what the seed line says about Track save: a literal, or text in `save_status_buffer`
save_status: []const u8 = "",
save_status_buffer: [256]u8 = undefined,

/// Timer ticks (0.1 s each) between two looks at the game's save.
const save_check_interval_ticks = 10;

/// Timer ticks (0.1 s each) of no typing before edited notes are saved.
const notes_save_delay_ticks = 10;

pub fn init(gpa: Allocator, root: r.Widget) App.AppError!ChecklistTab {
    var buttons: [tracker_entry_count]r.Button = undefined;
    inline for (tracker_entries, 0..) |entry, entry_index| {
        buttons[entry_index] = try App.find(root, r.Button, "cl_track_" ++ entry.id);
    }
    return .{
        .gpa = gpa,
        .page = try App.find(root, r.Widget, "cl_page"),
        .check_list = try App.find(root, r.ListView, "cl_check_list"),
        .seed_label = try App.find(root, r.Label, "cl_seed_lab"),
        .notes_editor = try App.find(root, r.TextEditor, "cl_notes"),
        .track_save_switch = try App.find(root, r.Checkbox, "cl_track_save"),
        .tracker_buttons = buttons,
        .location_area_arena = std.heap.ArenaAllocator.init(gpa),
    };
}

/// Saves notes still waiting for their pause (the window is closing). Before `deinit`.
pub fn saveBeforeClosing(app: *App) void {
    const self = &app.checklist_tab;
    if (self.notes_unsaved) self.saveProgress(app);
    self.notes_unsaved = false;
}

pub fn deinit(self: *ChecklistTab) void {
    if (self.checklist) |*checklist| checklist.deinit();
    self.rows.deinit(self.gpa);
    self.area_filter.deinit(self.gpa);
    self.location_area_arena.deinit();
}

/// The actions of checklist.xml, the list's row colours and the tab's opening.
pub fn bindActions(app: *App, tabs: r.TabView) void {
    r.actionBind("cl.toggle_check", app, onToggleCheck);
    r.actionBind("cl.reload", app, onReload);
    r.actionBind("cl.area_filter", app, onAreaFilterChanged);
    r.actionBind("cl.collapse_all", app, onCollapseAll);
    r.actionBind("cl.expand_all", app, onExpandAll);
    r.actionBind("cl.track_save", app, onTrackSaveSwitched);
    inline for (tracker_entries) |entry| r.actionBind("cl.track." ++ entry.id, app, onTrackerClicked);
    const self = &app.checklist_tab;
    self.check_list.setItemColorCallback(app, rowColor);
    self.notes_editor.setWordWrap(true);
    self.notes_editor.setPlaceholder("Hints, barren areas, Rainbow Bridge requirements...");
    self.notes_editor.setChangedCallback(app, onNotesEdited);
    tabs.setChangedCallback(app, onTabChanged);
    update(app, .active_seed_may_have_changed);
}

// ----------------------------------------------------------------------------------------------------- update

/// The loaded checklist, changed in place (null when no seed is loaded).
fn activeChecklist(self: *ChecklistTab) ?*SeedChecklist {
    if (self.checklist) |*checklist| return checklist;
    return null;
}

/// Changes the model by `message`, saves what changed and shows it.
pub fn update(app: *App, message: Message) void {
    const self = &app.checklist_tab;
    switch (message) {
        .check_row_activated => |row_index| {
            const checklist = self.activeChecklist() orelse return;
            if (row_index < 0 or row_index >= self.rows.items.len) return;
            switch (self.rows.items[@intCast(row_index)]) {
                .area_heading => |area_index| {
                    checklist.toggleAreaCollapsed(area_index);
                    self.saveProgress(app);
                    self.showCheckList(app);
                    self.keepAreaHeadingInView(area_index);
                },
                .check => |check_index| {
                    const tracked_entry = checklist.toggleCheckAndTrackItem(check_index);
                    self.saveProgress(app);
                    self.showCheckRow(app, @intCast(row_index), check_index);
                    self.showSeedLine(app);
                    if (tracked_entry) |entry_index| self.showTrackerButton(app, entry_index);
                },
            }
        },
        .tracker_clicked => |entry_index| {
            const checklist = self.activeChecklist() orelse return;
            checklist.stepTracker(entry_index);
            self.saveProgress(app);
            self.showTrackerButton(app, entry_index);
        },
        .notes_edited => |notes_text| {
            const checklist = self.activeChecklist() orelse return;
            checklist.setNotes(notes_text) catch return;
            self.notes_unsaved = true;
            self.notes_quiet_ticks = 0;
        },
        .timer_ticked => {
            self.save_ticks += 1;
            if (self.save_ticks >= save_check_interval_ticks) {
                self.save_ticks = 0;
                self.followGameSave(app, false);
            }
            if (!self.notes_unsaved) return;
            self.notes_quiet_ticks += 1;
            if (self.notes_quiet_ticks < notes_save_delay_ticks) return;
            self.notes_unsaved = false;
            self.saveProgress(app);
        },
        .reload_requested => {
            self.loadActiveSeed(app);
            self.showAll(app);
        },
        .active_seed_may_have_changed => {
            const folder = activeSeedFolder(app, app.frameAllocator());
            const same_seed = if (self.checklist) |checklist| (folder != null and engine.fs.samePath(checklist.seed_folder, folder.?)) else false;
            if (same_seed) return;
            self.loadActiveSeed(app);
            self.showAll(app);
        },
        .area_filter_changed => |filter_text| {
            self.area_filter.clearRetainingCapacity();
            self.area_filter.appendSlice(self.gpa, std.mem.trim(u8, filter_text, " \t")) catch return;
            self.showCheckList(app);
        },
        .track_save_switched => |on| {
            const checklist = self.activeChecklist() orelse {
                self.track_save_switch.setChecked(false);
                return;
            };
            checklist.track_save = on;
            self.saveProgress(app);
            self.save_mtime = null;
            self.save_status = "";
            if (on) {
                self.scanOnceForAreas(app);
                self.followGameSave(app, true);
            }
            self.showSeedLine(app);
        },
        .all_areas_collapsed => |collapsed| {
            const checklist = self.activeChecklist() orelse return;
            checklist.setAllAreasCollapsed(collapsed);
            self.saveProgress(app);
            self.showCheckList(app);
        },
        .location_areas_changed => {
            if (self.checklist == null) return;
            self.loadActiveSeed(app);
            self.showAll(app);
        },
    }
}

/// The scanned game's locations: `location_triples` is name, hint area key ("" for none), object hashes (decimal,
/// "," between them; "" for none), name... (App.locationAreaList). Copied.
pub fn takeLocationAreas(app: *App, location_triples: []const []const u8) void {
    const self = &app.checklist_tab;
    self.location_areas = null;
    self.check_object_keys = null;
    _ = self.location_area_arena.reset(.retain_capacity);
    const a = self.location_area_arena.allocator();
    var areas = seedchecklist.LocationAreas.empty;
    var object_keys = seedchecklist.CheckObjectKeys.empty;
    var triple_index: usize = 0;
    while (triple_index + 2 < location_triples.len) : (triple_index += 3) {
        const name_copy = a.dupe(u8, location_triples[triple_index]) catch return;
        const area = location_triples[triple_index + 1];
        if (area.len > 0) areas.put(a, name_copy, a.dupe(u8, area) catch return) catch return;
        const hash_list = location_triples[triple_index + 2];
        if (hash_list.len == 0) continue;
        var keys: std.ArrayList(u64) = .empty;
        var hash_texts = std.mem.splitScalar(u8, hash_list, ',');
        while (hash_texts.next()) |hash_text| {
            // why skip instead of failing: a malformed hash only loses that object's tracking
            const key = std.fmt.parseInt(u64, hash_text, 10) catch continue;
            keys.append(a, key) catch return;
        }
        object_keys.put(a, name_copy, keys.items) catch return;
    }
    self.location_areas = areas;
    self.check_object_keys = object_keys;
    update(app, .location_areas_changed);
}

/// Track save: when the switch is on and the game has written its newest save of the seed since the last look
/// (or `force`), reads it and marks what it holds; saves and shows what changed. Says on the seed line what it
/// follows.
fn followGameSave(self: *ChecklistTab, app: *App, force: bool) void {
    const checklist = self.activeChecklist() orelse return;
    if (!checklist.track_save) return;
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const out = std.mem.trim(u8, app.out_path, " \t");
    const target = (engine.saves.targetFor(s, &app.env, out) catch null) orelse {
        self.setSaveStatus(app, "Track save: the output folder isn't a Longshot or emulator mods folder", .{});
        return;
    };
    const save_file = (engine.gamesave.newestProgressFile(s, &app.env, target, engine.fs.basename(checklist.seed_folder)) catch null) orelse {
        self.setSaveStatus(app, "Track save: no save of this seed yet", .{});
        return;
    };
    const same_file = std.mem.eql(u8, save_file.path, self.save_path_buffer[0..self.save_path_len]);
    if (!force and same_file and self.save_mtime == save_file.mtime) return;

    const bytes = app.env.fs.readAll(s, save_file.path) catch {
        // the game may be writing it right now: the next look tries again
        return;
    };
    var save = engine.gamesave.GameSave.parse(s, bytes) catch {
        self.setSaveStatus(app, "Track save: {s} couldn't be read", .{engine.fs.basename(engine.fs.dirname(save_file.path))});
        return;
    };
    defer save.deinit(s);
    if (save_file.path.len <= self.save_path_buffer.len) {
        @memcpy(self.save_path_buffer[0..save_file.path.len], save_file.path);
        self.save_path_len = save_file.path.len;
    }
    self.save_mtime = save_file.mtime;

    const keys: ?*const seedchecklist.CheckObjectKeys = if (self.check_object_keys) |*known| known else null;
    const levels_before = checklist.tracker_levels;
    const newly_done = checklist.applyGameSave(&save, keys);
    const tracker_changed = !std.mem.eql(u8, &levels_before, &checklist.tracker_levels);
    const slot_name = engine.fs.basename(engine.fs.dirname(save_file.path));
    if (keys == null) {
        self.setSaveStatus(app, "Track save: following {s} (scan the game to mark checks too)", .{slot_name});
    } else {
        self.setSaveStatus(app, "Track save: following {s}", .{slot_name});
    }
    if (newly_done > 0 or tracker_changed) {
        self.saveProgress(app);
        self.showCheckRowTexts(app);
        for (0..tracker_entry_count) |entry_index| self.showTrackerButton(app, entry_index);
        if (newly_done > 0) app.writeFmt("Checklist: the game's save ({s}) marked {d} more check(s) done.", .{ slot_name, newly_done });
    }
    self.showSeedLine(app);
}

/// The seed line's Track save part (copied into the tab's buffer; cut when too long).
fn setSaveStatus(self: *ChecklistTab, app: *App, comptime format: []const u8, args: anytype) void {
    const text = std.fmt.bufPrint(&self.save_status_buffer, format, args) catch "Track save";
    if (std.mem.eql(u8, text, self.save_status)) return;
    self.save_status = text;
    self.showSeedLine(app);
}

/// Reads the seed switched on now (its spoiler log and checklist.toml) into the model.
fn loadActiveSeed(self: *ChecklistTab, app: *App) void {
    // notes still waiting for their pause go to the seed they were written for
    if (self.notes_unsaved) self.saveProgress(app);
    self.notes_unsaved = false;
    if (self.checklist) |*old| old.deinit();
    self.checklist = null;
    self.save_warned = false;
    const folder = activeSeedFolder(app, app.frameAllocator()) orelse {
        self.problem = "No seed is switched on in the output folder. Generate one, or choose one with Play This Seed on the General Settings tab.";
        return;
    };
    const areas: ?*const seedchecklist.LocationAreas = if (self.location_areas) |*known| known else null;
    var checklist = SeedChecklist.loadFromSeedFolder(self.gpa, app.env.fs, folder, areas) catch |err| {
        const seed_name = engine.fs.basename(folder);
        // a seed made without a spoiler log is no error (the tab says what to do); the others are written down
        if (err != error.SpoilerMissing) app.logError(engine.ErrorContext.make(err, "Checklist", @src()).withDetail(folder));
        // the seed line keeps the text, so it goes in the tab's own buffer (a seed name too long for it is cut)
        self.problem = switch (err) {
            error.SpoilerMissing => std.fmt.bufPrint(&self.problem_buffer, "{s} has no spoiler log (spoiler.json): make a seed with Create Spoiler Log on to use the checklist.", .{seed_name}) catch "This seed has no spoiler log (spoiler.json).",
            error.SpoilerUnreadable => std.fmt.bufPrint(&self.problem_buffer, "{s}'s spoiler.json can't be read.", .{seed_name}) catch "This seed's spoiler.json can't be read.",
            error.OutOfMemory => "Out of memory.",
        };
        return;
    };
    const progress_read = checklist.loadProgress(app.env.fs) catch |err| blk: {
        app.logError(engine.ErrorContext.make(err, "Checklist", @src()).withDetail(checklist.seed_folder));
        break :blk false;
    };
    if (!progress_read) app.writeFmt("Checklist: {s} couldn't be read; starting this seed's checklist over (the file is replaced on the next change).", .{seedchecklist.progress_file_name});
    self.checklist = checklist;
    self.problem = "";
    self.save_mtime = null;
    self.save_status = "";
    self.scanOnceForAreas(app);
}

/// Without a scan, checks are sorted by what their names say only: the first time a seed is shown, the game is
/// scanned by itself (when its path is set and it can be read), so every check goes under its own area.
fn scanOnceForAreas(self: *ChecklistTab, app: *App) void {
    if (self.asked_for_scan or self.location_areas != null) return;
    self.asked_for_scan = true;
    if (app.startQuietScan()) app.write("Checklist: scanning the game to sort the checks into their areas...");
}

fn saveProgress(self: *ChecklistTab, app: *App) void {
    const checklist = self.activeChecklist() orelse return;
    checklist.saveProgress(app.env.fs) catch |err| {
        const context = engine.ErrorContext.make(err, "Checklist", @src()).withDetail(app.fmtZ("{s} couldn't be saved in {s}: your checklist progress since the last save will be lost.", .{ seedchecklist.progress_file_name, checklist.seed_folder }));
        // saved after every change: the box comes once per seed, the log gets every time
        if (self.save_warned) return app.logError(context);
        self.save_warned = true;
        app.writeFmt("Checklist: couldn't save {s} in {s} ({s}).", .{ seedchecklist.progress_file_name, checklist.seed_folder, @errorName(err) });
        app.reportError("Couldn't save the checklist", context);
    };
}

/// The folder of the seed switched on in the output folder (the newest, if somehow more than one is), or null.
fn activeSeedFolder(app: *App, allocator: Allocator) ?[]const u8 {
    const out = std.mem.trim(u8, app.out_path, " \t");
    if (out.len == 0) return null;
    const target = (engine.saves.targetFor(allocator, &app.env, out) catch return null) orelse return null;
    const seeds = engine.saves.seeds(allocator, &app.env, target) catch return null;
    for (seeds) |seed| if (seed.on) return seed.folder;
    return null;
}

// ------------------------------------------------------------------------------------------------------- view

/// Shows the whole model.
fn showAll(self: *ChecklistTab, app: *App) void {
    self.showSeedLine(app);
    self.showNotes(app);
    self.showTrackSaveSwitch();
    self.showCheckList(app);
    for (0..tracker_entry_count) |entry_index| self.showTrackerButton(app, entry_index);
}

fn showSeedLine(self: *ChecklistTab, app: *App) void {
    const checklist = self.checklist orelse {
        self.seed_label.setText(app.z(self.problem));
        return;
    };
    const sorted_note: []const u8 = if (self.location_areas == null) "   (scan the game to sort every check into its area)" else "";
    const save_note: []const u8 = if (checklist.track_save and self.save_status.len > 0) self.save_status else "";
    self.seed_label.setText(app.fmtZ("{s}   \u{b7}   {d} / {d} checks done{s}{s}{s}", .{
        engine.fs.basename(checklist.seed_folder), checklist.doneCount(), checklist.checks.len, sorted_note,
        if (save_note.len > 0) "   \u{b7}   " else "", save_note,
    }));
}

/// The Track save switch: the seed's setting, off and disabled without a seed.
fn showTrackSaveSwitch(self: *ChecklistTab) void {
    const checklist = self.activeChecklist() orelse {
        self.track_save_switch.setChecked(false);
        self.track_save_switch.widget().setEnabled(false);
        return;
    };
    self.track_save_switch.widget().setEnabled(true);
    self.track_save_switch.setChecked(checklist.track_save);
}

/// The notes box: the seed's notes, or empty and read-only without a seed.
fn showNotes(self: *ChecklistTab, app: *App) void {
    const checklist = self.checklist orelse {
        self.notes_editor.setText("");
        self.notes_editor.setReadOnly(true);
        return;
    };
    self.notes_editor.setReadOnly(false);
    // setText doesn't call the changed callback, so showing the notes doesn't count as an edit
    self.notes_editor.setText(app.z(checklist.notes.items));
}

/// The rows: a heading per area ("▾ Kokiri Forest   3 / 12"), then its checks unless it's collapsed; only the
/// areas the filter lets through.
fn showCheckList(self: *ChecklistTab, app: *App) void {
    self.check_list.clearItems();
    self.rows.clearRetainingCapacity();
    const checklist = self.checklist orelse return;
    for (checklist.areas, 0..) |area, area_index| {
        if (!areaMatchesFilter(area.display_name, self.area_filter.items)) continue;
        self.rows.append(self.gpa, .{ .area_heading = area_index }) catch return;
        _ = self.check_list.addItem(headingText(app, area));
        if (area.collapsed) continue;
        for (area.check_start..area.check_start + area.check_count) |check_index| {
            self.rows.append(self.gpa, .{ .check = check_index }) catch return;
            _ = self.check_list.addItem(checkText(app, checklist.checks[check_index]));
        }
    }
}

/// After an area was collapsed or expanded (the list is made again): its heading stays in view. Why not selected
/// too: selecting a row from code can count as activating it, which would collapse or expand the area again.
fn keepAreaHeadingInView(self: *ChecklistTab, area_index: usize) void {
    for (self.rows.items, 0..) |row, row_index| {
        if (row == .area_heading and row.area_heading == area_index) {
            self.check_list.scrollToItem(@intCast(row_index));
            return;
        }
    }
}

/// True when the area filter lets area `area_name` through: the filter is empty, or the name holds it (any case).
fn areaMatchesFilter(area_name: []const u8, filter_text: []const u8) bool {
    if (filter_text.len == 0) return true;
    return std.ascii.findIgnoreCase(area_name, filter_text) != null;
}

/// Every row's text again, in place (after Track save marked checks): the list keeps its scroll position.
fn showCheckRowTexts(self: *ChecklistTab, app: *App) void {
    const checklist = self.checklist orelse return;
    for (self.rows.items, 0..) |row, row_index| {
        const text = switch (row) {
            .area_heading => |area_index| headingText(app, checklist.areas[area_index]),
            .check => |check_index| checkText(app, checklist.checks[check_index]),
        };
        self.check_list.setItemText(@intCast(row_index), text);
    }
}

/// After a check was toggled: its row, and its area's heading row (the count).
fn showCheckRow(self: *ChecklistTab, app: *App, row_index: usize, check_index: usize) void {
    const checklist = self.checklist orelse return;
    const check = checklist.checks[check_index];
    self.check_list.setItemText(@intCast(row_index), checkText(app, check));
    // the heading is the nearest heading row above
    var heading_row = row_index;
    while (heading_row > 0) {
        heading_row -= 1;
        if (self.rows.items[heading_row] == .area_heading) break;
    }
    self.check_list.setItemText(@intCast(heading_row), headingText(app, checklist.areas[check.area_index]));
}

fn headingText(app: *App, area: seedchecklist.AreaGroup) [:0]const u8 {
    const all_done = area.done_count == area.check_count;
    // ▸ a collapsed area (its checks hidden), ▾ an open one
    return app.fmtZ("{s} {s}{s}   {d} / {d}", .{ if (area.collapsed) "\u{25b8}" else "\u{25be}", if (all_done) "\u{2713} " else "", area.display_name, area.done_count, area.check_count });
}

fn checkText(app: *App, check: seedchecklist.Check) [:0]const u8 {
    if (check.done) return app.fmtZ("      \u{2713}  {s}   \u{2192}   {s}", .{ check.location_name, check.item_name });
    return app.fmtZ("            {s}", .{check.location_name});
}

/// A tracker button: what it says (its tier or count) and its style (filled once found).
fn showTrackerButton(self: *ChecklistTab, app: *App, entry_index: usize) void {
    const button = self.tracker_buttons[entry_index];
    const checklist = self.checklist orelse {
        button.setText(app.z(tracker_entries[entry_index].label));
        button.setStyle(.flat);
        button.widget().setEnabled(false);
        return;
    };
    button.widget().setEnabled(true);
    const text = checklist.trackerText(app.frameAllocator(), entry_index) catch return;
    button.setText(app.z(text));
    button.setStyle(if (checklist.tracker_levels[entry_index] > 0) .primary else .flat);
}

/// Area headings in the titles' gold (green once every check of the area is done), done checks in the theme's
/// success green.
fn rowColor(app: *App, _: r.ListView, row_index: i32) ?r.Color {
    const self = &app.checklist_tab;
    if (row_index < 0 or row_index >= self.rows.items.len) return null;
    const checklist = self.activeChecklist() orelse return null;
    return switch (self.rows.items[@intCast(row_index)]) {
        .area_heading => |area_index| blk: {
            const area = checklist.areas[area_index];
            break :blk if (area.done_count == area.check_count) themes.codeColors().success else themes.codeColors().heading;
        },
        .check => |check_index| if (checklist.checks[check_index].done) themes.codeColors().success else null,
    };
}

// ------------------------------------------------------------------------------------------- widget events

fn onToggleCheck(app: *App, sender: ?r.Widget, _: [:0]const u8) void {
    const list = (sender orelse return).as(r.ListView) orelse return;
    update(app, .{ .check_row_activated = list.getSelected() });
}

fn onNotesEdited(app: *App, editor: r.TextEditor) void {
    update(app, .{ .notes_edited = editor.getText() });
}

fn onAreaFilterChanged(app: *App, sender: ?r.Widget, _: [:0]const u8) void {
    const filter_input = (sender orelse return).as(r.TextInput) orelse return;
    update(app, .{ .area_filter_changed = filter_input.getText() });
}

fn onTrackSaveSwitched(app: *App, sender: ?r.Widget, _: [:0]const u8) void {
    const switch_box = (sender orelse return).as(r.Checkbox) orelse return;
    update(app, .{ .track_save_switched = switch_box.isChecked() });
}

fn onCollapseAll(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .{ .all_areas_collapsed = true });
}

fn onExpandAll(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .{ .all_areas_collapsed = false });
}

fn onReload(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .reload_requested);
}

/// Every tracker button: its action's name (cl.track.<id>) says which.
fn onTrackerClicked(app: *App, _: ?r.Widget, action: [:0]const u8) void {
    const prefix = "cl.track.";
    if (!std.mem.startsWith(u8, action, prefix)) return;
    const entry_index = seedchecklist.trackerEntryIndex(action[prefix.len..]) orelse return;
    update(app, .{ .tracker_clicked = entry_index });
}

fn onTabChanged(app: *App, tabs: r.TabView, index: i32) void {
    if (index != tabs.findTab(app.checklist_tab.page)) return;
    update(app, .active_seed_may_have_changed);
}
