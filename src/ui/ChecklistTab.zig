//! The window's Checklist tab (src/ui/pages/checklist.xml): a tracker for the seed being played.
//!
//! Model, update, view (AGENTS.md's ELM pattern):
//! - Model: the seed's checklist (core/seedchecklist.zig: its checks by area, which are done, the item tracker) and
//!   the areas of the scanned game's locations. The seed is the one switched on in the output folder (the ▶ seed of
//!   the General Settings tab's seed list, the one Launch Game plays).
//! - Update: `update` takes a `Message` (a check double-clicked, a tracker button clicked, the notes edited, a
//!   reload, the tab opened, a new scan), changes the model and saves it to checklist.toml in the seed's folder.
//!   The notes are saved once typing has paused for a second (the timer), not on every key.
//! - Track save: with the switch on, the timer looks at the seed's saves once a second (gamesave.SaveWatcher: every
//!   slot, each read once the game has finished writing it) and marks what they hold (SeedChecklist.applyGameSave).
//!   It never switches itself off: a save or checklist.toml that can't be read now is read again at the next look,
//!   and a failure goes to the error log (core/error_context.zig) and the seed line.
//! - View: `showAll` writes the model into the page's widgets: one list row per area heading and per check (the
//!   rows are the only part made at run time), the seed line, the notes and each tracker icon.
//! - Tracker icons: each entry is a Custom widget of checklist.xml that draws the game's icon of its tier (gray while
//!   not found yet; a count in its corner for tokens, bottles and keys), from the PNGs Scan Game takes from the game
//!   (game/itemicons.zig); without them it draws the entry's name. A left click steps it up, a right click back. The
//!   Icon size slider sets how big they are (16..128 pixels, 32 to start).
//! - In-game overlay: Install to game puts the same checklist into Longshot or Triforce (platform/overlayinstall.zig,
//!   src/overlay). The game and the tab share checklist.toml: the timer reads it again when the overlay wrote it
//!   (its modification time changed), and each scan writes checklist_locations.tsv next to the program for the
//!   overlay (each check's area and placed objects).
//! - Overlay keys: the two key pickers set the overlay's keys in overlay_settings.toml (engine.OverlaySettings, shared
//!   with the overlay, which reads the file again while the game runs). Insert and Esc are never offered: they open
//!   Longshot's own menu. A refused choice goes to the error box (core/error_context.zig) and the picker goes back;
//!   a key Longshot also uses is taken with a warning beside the pickers.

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
const OverlaySettings = engine.OverlaySettings;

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
    /// tracker entry (index into seedchecklist.tracker_entries) was left-clicked: one tier up
    tracker_clicked: usize,
    /// tracker entry was right-clicked: one tier back
    tracker_stepped_back: usize,
    /// the Icon size slider moved (pixels)
    icon_size_changed: f32,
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
    /// Install to game: put the in-game overlay into the game of the output folder
    install_overlay_requested,
    /// an overlay key picker chose a key (index into its items, OverlaySettings.hotkey_names; -1 for none)
    overlay_key_chosen: struct { slot: OverlaySettings.HotkeySlot, item_index: i32 },
};

/// The Icon size slider's range and start (checklist.xml has the same).
const min_icon_size: f32 = 16;
const max_icon_size: f32 = 128;
const default_icon_size: f32 = 32;
/// Room around an icon inside its widget.
const icon_padding: f32 = 2;

gpa: Allocator,
// widgets (checklist.xml)
page: r.Widget,
check_list: r.ListView,
seed_label: r.Label,
notes_editor: r.TextEditor,
track_save_switch: r.Checkbox,
area_filter_input: r.TextInput,
tracker_icons: [tracker_entry_count]r.Custom,
icon_size_slider: r.Slider,
icon_size_label: r.Label,
overlay_status_label: r.Label,
overlay_trackers_key_picker: r.ComboBox,
overlay_menu_key_picker: r.ComboBox,
overlay_keys_label: r.Label,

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
/// Track save: which of the game's saves were read and when they were written; timer ticks since the last look
save_watcher: engine.gamesave.SaveWatcher,
save_ticks: u32 = 0,
/// Hardcore's Death Erases the Save for an emulator (Fritchii and the like), which the in-game overlay can't be put
/// into: the window keeps the run's start and puts the saves back after a death, while it is open
death_watcher: engine.hardcoresaves.DeathWatcher = .{},
/// looks since the tab was made (for the retry of a seed that couldn't be loaded)
save_looks: u32 = 0,
/// a save couldn't be read: the seed line says so until a save is read again
save_unreadable: bool = false,
/// checklist.toml couldn't be written: written again at the next look
progress_write_failed: bool = false,
/// checklist.toml (written by the overlay) couldn't be read at this modification time: written down once, read
/// again when it changes
unreadable_progress_mtime: ?i96 = null,
/// the last failure to load a seed written to the error log (hash of its folder and error), so a retry every few
/// seconds doesn't write it again
logged_load_failure: u64 = 0,
/// what the seed line says about Track save: a literal, or text in `save_status_buffer`
save_status: []const u8 = "",
save_status_buffer: [256]u8 = undefined,
/// checklist.toml's modification time when the tab last read or wrote it; another time means the in-game overlay
/// wrote it (then the tab reads it again)
known_progress_mtime: ?i96 = null,
/// how big the tracker's icons are drawn (pixels)
icon_size: f32 = default_icon_size,
/// the in-game overlay's settings as overlay_settings.toml held them when last read or written here (the pickers
/// show its two keys)
overlay_settings: OverlaySettings = .{},
/// what the Overlay keys line says (a warning, or why a key was changed): a literal, or text in `overlay_keys_buffer`
overlay_keys_notice: []const u8 = "",
overlay_keys_buffer: [256]u8 = undefined,
/// the item icons' textures by file name ("Item_Hookshot.png", "Item_Hookshot_gray.png"); null: the file couldn't be
/// loaded (looked for again after the next scan). Keys owned (gpa).
icon_textures: std.StringHashMapUnmanaged(?r.Texture) = .empty,

/// Timer ticks (0.1 s each) between two looks at the game's save.
const save_check_interval_ticks = 10;

/// Looks (of `save_check_interval_ticks`) between two tries at loading the seed when it couldn't be loaded.
const looks_per_seed_load_retry = 5;

/// Timer ticks (0.1 s each) of no typing before edited notes are saved.
const notes_save_delay_ticks = 10;

pub fn init(gpa: Allocator, root: r.Widget) App.AppError!ChecklistTab {
    var icons: [tracker_entry_count]r.Custom = undefined;
    inline for (tracker_entries, 0..) |entry, entry_index| {
        icons[entry_index] = try App.find(root, r.Custom, "cl_track_" ++ entry.id);
    }
    return .{
        .gpa = gpa,
        .page = try App.find(root, r.Widget, "cl_page"),
        .check_list = try App.find(root, r.ListView, "cl_check_list"),
        .seed_label = try App.find(root, r.Label, "cl_seed_lab"),
        .notes_editor = try App.find(root, r.TextEditor, "cl_notes"),
        .track_save_switch = try App.find(root, r.Checkbox, "cl_track_save"),
        .area_filter_input = try App.find(root, r.TextInput, "cl_area_filter"),
        .tracker_icons = icons,
        .icon_size_slider = try App.find(root, r.Slider, "cl_icon_size"),
        .icon_size_label = try App.find(root, r.Label, "cl_icon_size_lab"),
        .overlay_status_label = try App.find(root, r.Label, "cl_overlay_status_lab"),
        .overlay_trackers_key_picker = try App.find(root, r.ComboBox, "cl_overlay_trackers_key"),
        .overlay_menu_key_picker = try App.find(root, r.ComboBox, "cl_overlay_menu_key"),
        .overlay_keys_label = try App.find(root, r.Label, "cl_overlay_keys_lab"),
        .location_area_arena = std.heap.ArenaAllocator.init(gpa),
        .save_watcher = engine.gamesave.SaveWatcher.init(gpa),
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
    self.save_watcher.deinit();
    self.forgetIconTextures();
    self.icon_textures.deinit(self.gpa);
}

/// Drops every loaded icon texture (and the names of the files that couldn't be loaded).
fn forgetIconTextures(self: *ChecklistTab) void {
    var entries = self.icon_textures.iterator();
    while (entries.next()) |entry| {
        if (entry.value_ptr.*) |texture| texture.destroy();
        self.gpa.free(entry.key_ptr.*);
    }
    self.icon_textures.clearRetainingCapacity();
}

/// The actions of checklist.xml, the list's row colours and the tab's opening.
pub fn bindActions(app: *App, tabs: r.TabView) void {
    r.actionBind("cl.toggle_check", app, onToggleCheck);
    r.actionBind("cl.reload", app, onReload);
    r.actionBind("cl.area_filter", app, onAreaFilterChanged);
    r.actionBind("cl.collapse_all", app, onCollapseAll);
    r.actionBind("cl.expand_all", app, onExpandAll);
    r.actionBind("cl.track_save", app, onTrackSaveSwitched);
    r.actionBind("cl.icon_size", app, onIconSizeChanged);
    r.actionBind("cl.install_overlay", app, onInstallOverlay);
    r.actionBind("cl.overlay_trackers_key", app, onOverlayTrackersKeyChosen);
    r.actionBind("cl.overlay_menu_key", app, onOverlayMenuKeyChosen);
    const self = &app.checklist_tab;
    // the filter follows every key typed (its OnChanged action only fires once the text is committed)
    self.area_filter_input.setChangedCallback(app, onAreaFilterTyped);
    self.icon_size_slider.setRange(min_icon_size, max_icon_size);
    self.icon_size_slider.setValue(self.icon_size);
    for (self.tracker_icons) |icon| {
        icon.setPaintCallback(app, paintTrackerIcon);
        icon.widget().setEventCallback(app, onTrackerIconEvent);
        icon.widget().setCursor(.hand);
    }
    self.applyIconSize();
    self.check_list.setItemColorCallback(app, rowColor);
    self.notes_editor.setWordWrap(true);
    self.notes_editor.setPlaceholder("Hints, barren areas, Rainbow Bridge requirements...");
    self.notes_editor.setChangedCallback(app, onNotesEdited);
    tabs.setChangedCallback(app, onTabChanged);
    self.loadOverlaySettings(app);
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
        .tracker_stepped_back => |entry_index| {
            const checklist = self.activeChecklist() orelse return;
            checklist.stepTrackerBack(entry_index);
            self.saveProgress(app);
            self.showTrackerButton(app, entry_index);
        },
        .icon_size_changed => |size| {
            self.icon_size = std.math.clamp(@round(size), min_icon_size, max_icon_size);
            self.applyIconSize();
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
                self.save_looks +%= 1;
                if (self.checklist == null and self.save_looks % looks_per_seed_load_retry == 0) self.retryLoadingSeed(app);
                if (self.progress_write_failed) self.saveProgress(app);
                self.followProgressWrittenByOverlay(app);
                self.followGameSave(app, false);
                self.followHardcoreDeathOnEmulator(app);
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
            // the overlay's Settings window may have changed its keys since
            self.loadOverlaySettings(app);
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
            self.save_watcher.forget();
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
        .install_overlay_requested => self.installOverlay(app),
        .overlay_key_chosen => |choice| self.chooseOverlayKey(app, choice.slot, choice.item_index),
        .location_areas_changed => {
            // a scan may have just taken the icons from the game: look for the files that were missing again
            self.forgetIconTextures();
            for (self.tracker_icons) |icon| icon.widget().invalidate();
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
    writeLocationsForOverlay(app, location_triples);
    update(app, .location_areas_changed);
}

/// checklist_locations.tsv next to the program: the scan's locations for the in-game overlay, which can't scan the
/// game itself. Only written down when it fails: the tab works without it.
fn writeLocationsForOverlay(app: *App, location_triples: []const []const u8) void {
    var scratch = std.heap.ArenaAllocator.init(app.checklist_tab.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const path = engine.fs.join(s, &.{ app.env.app_dir, engine.overlayinstall.locations_file_name }) catch return;
    var text = engine.overlayinstall.locationsText(s, location_triples) catch return;
    app.env.fs.writeAtomic(s, path, text.slice()) catch |err| {
        app.logError(engine.ErrorContext.make(err, "Checklist overlay", @src()).withDetail(path));
    };
}

/// Install to game: the overlay goes into the Longshot or Triforce game whose mods folder is the output folder.
/// What happened is said beside the button; a failure also in the error box.
fn installOverlay(self: *ChecklistTab, app: *App) void {
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const launch_paths = engine.launcher.LaunchPaths{
        .longshot = app.longshot_path,
        .emulator = app.emulator_path,
        .emulator_game = app.emulator_game_path,
    };
    const report = engine.overlayinstall.install(s, &app.env, app.out_path, launch_paths) catch |err| {
        self.overlay_status_label.setText(app.fmtZ("Not installed: {s}", .{engine.error_messages.plainMessageFor(err).what_happened}));
        const context = engine.ErrorContext.make(err, "Checklist overlay", @src()).withDetail(app.fmtZ("Output folder: {s}", .{app.out_path}));
        app.reportError("Couldn't install the in-game overlay (it only works with Longshot or Triforce)", context);
        return;
    };
    // a Longshot Nightly profile never played has no build yet: its own folder is where the overlay went
    const game_folder = if (report.game_folders.len > 0) report.game_folders[0] else report.profile_overlay_folder;
    const more_folders: []const u8 = if (report.game_folders.len > 1) app.fmtZ(" (and {d} more builds of this version)", .{report.game_folders.len - 1}) else "";
    const trackers_key = self.overlay_settings.hotkeyName(.trackers);
    // Linux: the game only gets the overlay when it's started a certain way (overlayinstall.zig says why). Longshot
    // Nightly: a new seed is played from a new build, which only Launch Game hands the overlay.
    const how_to_start: []const u8 = if (engine.host.host_system != .other_unix and report.kind == .longshot_nightly)
        app.fmtZ("Start the game with Launch Game here and press {s} (Launch Game gives every new build of the profile the overlay; Longshot's own Play button only the builds there are now).", .{trackers_key})
    else if (engine.host.host_system != .other_unix)
        app.fmtZ("Start the game and press {s}.", .{trackers_key})
    else if (report.start_script.len > 0)
        app.fmtZ("Start the game with Launch Game here, with \"{s} with the Goggles of Truth overlay\" in your apps menu, or with {s}. Then press {s}. On Steam, set the launch options to: GOGGLES_OVERLAY=1 %command%", .{ report.kind.displayName(), report.start_script, trackers_key })
    else
        app.fmtZ("Start the game with Launch Game here, or with GOGGLES_OVERLAY=1 in front of its command. Then press {s}.", .{trackers_key});
    self.overlay_status_label.setText(app.fmtZ("Installed for {s} in {s}{s}. {s} Only works with Longshot or Triforce.", .{
        report.kind.displayName(), game_folder, more_folders, how_to_start,
    }));
    app.writeFmt("Checklist: the in-game overlay was installed for {s} in {s}{s}. {s} (Longshot and Triforce only)", .{ report.kind.displayName(), game_folder, more_folders, how_to_start });
    // the overlay sorts the checks by the scan's areas: scanned once now if it never was
    self.scanOnceForAreas(app);
}

/// Reads overlay_settings.toml (next to the program) into the model and shows its keys. A file naming Insert or Esc
/// (Insert was the bar's key before Longshot's menu took it) is read with that key's default, and the line beside the
/// pickers says so. A missing file is the defaults.
fn loadOverlaySettings(self: *ChecklistTab, app: *App) void {
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const path = engine.fs.join(s, &.{ app.env.app_dir, engine.overlayinstall.settings_file_name }) catch return;
    const text = app.env.fs.readAll(s, path) catch "";
    self.overlay_settings = OverlaySettings.fromText(s, text);
    if (OverlaySettings.namesLongshotMenuKey(s, text)) {
        self.setOverlayKeysNotice("Insert and Esc open Longshot's own menu, so the overlay uses {s} and {s} now.", .{ self.overlay_settings.hotkeyName(.trackers), self.overlay_settings.hotkeyName(.menu) });
    }
    self.showOverlayKeys(app);
}

/// A key picker chose item `item_index`: the key is checked (OverlaySettings.withHotkey) and saved to
/// overlay_settings.toml, the rest of the file as it is on disk now (the overlay may have changed it). A refused key
/// or a file that can't be written goes to the error box and the pickers show the keys kept.
fn chooseOverlayKey(self: *ChecklistTab, app: *App, slot: OverlaySettings.HotkeySlot, item_index: i32) void {
    if (item_index < 0 or item_index >= OverlaySettings.hotkey_names.len) return;
    const chosen_name = OverlaySettings.hotkey_names[@intCast(item_index)];
    // setSelected (showOverlayKeys) may report the key already shown: nothing to do then
    if (std.mem.eql(u8, chosen_name, self.overlay_settings.hotkeyName(slot))) return;
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const path = engine.fs.join(s, &.{ app.env.app_dir, engine.overlayinstall.settings_file_name }) catch return;
    const on_disk = OverlaySettings.fromText(s, app.env.fs.readAll(s, path) catch "");
    const changed = on_disk.withHotkey(slot, chosen_name) catch |refusal| {
        self.setOverlayKeysNotice("{s} wasn't set: {s}", .{ chosen_name, engine.error_messages.plainMessageFor(refusal).what_happened });
        self.showOverlayKeys(app);
        const context = engine.ErrorContext.make(refusal, "Checklist overlay keys", @src()).withDetail(app.fmtZ("Key chosen: {s}", .{chosen_name}));
        app.reportError("Couldn't use that key for the in-game overlay", context);
        return;
    };
    var text = changed.settings.toText(s) catch return;
    // its own temporary file: the overlay may be writing overlay_settings.toml at the same moment
    app.env.fs.writeAtomicThrough(s, path, text.slice(), ".window.tmp") catch |err| {
        self.showOverlayKeys(app);
        const context = engine.ErrorContext.make(err, "Checklist overlay keys", @src()).withDetail(path);
        app.reportError("Couldn't save the in-game overlay's keys", context);
        return;
    };
    self.overlay_settings = changed.settings;
    if (changed.warning.len > 0) {
        self.setOverlayKeysNotice("Saved. {s}", .{changed.warning});
    } else {
        self.setOverlayKeysNotice("Saved: {s} shows Checks and Items, {s} the bar and Settings.", .{ changed.settings.hotkeyName(.trackers), changed.settings.hotkeyName(.menu) });
    }
    app.writeFmt("Checklist: the in-game overlay's keys are now {s} (Checks and Items) and {s} (bar and Settings)", .{ changed.settings.hotkeyName(.trackers), changed.settings.hotkeyName(.menu) });
    self.showOverlayKeys(app);
}

fn setOverlayKeysNotice(self: *ChecklistTab, comptime format: []const u8, args: anytype) void {
    self.overlay_keys_notice = std.fmt.bufPrint(&self.overlay_keys_buffer, format, args) catch "";
}

/// The pickers show the model's two keys, and the line beside them its notice.
fn showOverlayKeys(self: *ChecklistTab, app: *App) void {
    self.overlay_trackers_key_picker.setSelected(@intCast(self.overlay_settings.hotkey_index));
    self.overlay_menu_key_picker.setSelected(@intCast(self.overlay_settings.menu_hotkey_index));
    self.overlay_keys_label.setText(app.fmtZ("{s}", .{self.overlay_keys_notice}));
}

/// When checklist.toml was written by someone else since the tab last read or wrote it (the in-game overlay), the
/// seed is read again, so both show the same. Not while notes typed here are waiting to be saved, nor while this
/// tab's own write is waiting to be tried again. When the file can't be read right now, the checklist shown stays
/// (it is never started over here) and the next look tries again.
fn followProgressWrittenByOverlay(self: *ChecklistTab, app: *App) void {
    if (self.notes_unsaved or self.progress_write_failed) return;
    const checklist = self.activeChecklist() orelse return;
    var buffer: [2048]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buffer);
    const path = engine.fs.join(fixed.allocator(), &.{ checklist.seed_folder, seedchecklist.progress_file_name }) catch return;
    const mtime = app.env.fs.mtime(path);
    if (std.meta.eql(mtime, self.known_progress_mtime)) return;

    const areas: ?*const seedchecklist.LocationAreas = if (self.location_areas) |*known| known else null;
    var reloaded = SeedChecklist.loadFromSeedFolder(self.gpa, app.env.fs, checklist.seed_folder, areas) catch |err| {
        self.noteUnreadableProgress(app, mtime, err, checklist.seed_folder);
        return;
    };
    const progress_read = reloaded.loadProgress(app.env.fs) catch false;
    if (!progress_read) {
        reloaded.deinit();
        self.noteUnreadableProgress(app, mtime, error.ChecklistProgressUnreadable, path);
        return;
    }
    checklist.deinit();
    self.checklist = reloaded;
    self.known_progress_mtime = mtime;
    self.unreadable_progress_mtime = null;
    // the overlay's file may lack what this tab took from the game's saves meanwhile: they are applied again
    self.save_watcher.forget();
    self.showAll(app);
}

/// checklist.toml (or the seed) couldn't be read again after the overlay wrote it: written to the error log once per
/// change of the file; the tab keeps what it shows and tries again at the next look.
fn noteUnreadableProgress(self: *ChecklistTab, app: *App, mtime: ?i96, err: anyerror, detail: []const u8) void {
    if (std.meta.eql(mtime, self.unreadable_progress_mtime)) return;
    self.unreadable_progress_mtime = mtime;
    app.logError(engine.ErrorContext.make(err, "Checklist", @src()).withDetail(app.fmtZ("{s}: the in-game overlay changed it and it can't be read right now; the tab keeps what it shows and reads it again when it changes", .{detail})));
}

/// The seed couldn't be loaded (or none was switched on): tried again every few seconds, so a file the game or the
/// overlay had open for a moment doesn't leave the tab without a checklist (and Track save stopped) for good.
fn retryLoadingSeed(self: *ChecklistTab, app: *App) void {
    if (activeSeedFolder(app, app.frameAllocator()) == null) return;
    self.loadActiveSeed(app);
    if (self.checklist != null) self.showAll(app);
}

/// Remembers checklist.toml's time now (after the tab read or wrote it).
fn rememberProgressTime(self: *ChecklistTab, app: *App) void {
    const checklist = self.checklist orelse return;
    var buffer: [2048]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buffer);
    const path = engine.fs.join(fixed.allocator(), &.{ checklist.seed_folder, seedchecklist.progress_file_name }) catch return;
    self.known_progress_mtime = app.env.fs.mtime(path);
}

/// Track save: when the switch is on, reads every save of the seed the game finished writing since the last look
/// (`force`: all of them again) and marks what they hold; saves and shows what changed. Says on the seed line what
/// it follows. Nothing here switches Track save off: what fails is tried again at the next look.
fn followGameSave(self: *ChecklistTab, app: *App, force: bool) void {
    const checklist = self.activeChecklist() orelse return;
    if (!checklist.track_save) return;
    if (force) self.save_watcher.forget();
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const out = std.mem.trim(u8, app.out_path, " \t");
    const target = (engine.saves.targetFor(s, &app.env, out) catch null) orelse {
        self.setSaveStatus(app, "Track save: the output folder isn't a Longshot or emulator mods folder", .{});
        return;
    };
    const now = std.Io.Timestamp.now(app.env.fs.io, .real).nanoseconds;
    const found = self.save_watcher.look(s, &app.env, target, engine.fs.basename(checklist.seed_folder), now) catch |err| {
        app.logError(engine.ErrorContext.make(err, "Checklist Track save", @src()).withDetail(checklist.seed_folder));
        return;
    };
    const slot_name = found.newest_slot_name orelse {
        self.setSaveStatus(app, "Track save: no save of this seed yet", .{});
        return;
    };
    if (found.unreadable_path) |path| {
        self.save_unreadable = true;
        app.logError(engine.ErrorContext.make(error.NotAGameSave, "Checklist Track save", @src()).withDetail(app.fmtZ("{s} isn't a save Track save can read; it is read again when the game writes it again", .{path})));
    } else if (found.written_saves.len > 0) {
        self.save_unreadable = false;
    }

    const keys: ?*const seedchecklist.CheckObjectKeys = if (self.check_object_keys) |*known| known else null;
    const levels_before = checklist.tracker_levels;
    var newly_done: usize = 0;
    for (found.written_saves) |*written| newly_done += checklist.applyGameSave(&written.save, keys);
    const tracker_changed = !std.mem.eql(u8, &levels_before, &checklist.tracker_levels);
    if (self.save_unreadable) {
        self.setSaveStatus(app, "Track save: following {s} (a save couldn't be read, see the error log; it's read again when the game saves)", .{slot_name});
    } else if (keys == null) {
        self.setSaveStatus(app, "Track save: following {s} (scan the game to mark ground items, Skulltulas and chests too)", .{slot_name});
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
        // a seed made without a spoiler log is no error (the tab says what to do); the others are written down, once
        // per seed and error (the timer tries again every few seconds)
        const failure = std.hash.Wyhash.hash(@intFromError(err), folder);
        if (err != error.SpoilerMissing and failure != self.logged_load_failure) {
            self.logged_load_failure = failure;
            app.logError(engine.ErrorContext.make(err, "Checklist", @src()).withDetail(folder));
        }
        // the seed line keeps the text, so it goes in the tab's own buffer (a seed name too long for it is cut)
        self.problem = switch (err) {
            error.SpoilerMissing => std.fmt.bufPrint(&self.problem_buffer, "{s} has no spoiler log (spoiler.json): make the seed again (Rebuild Seed) to use the checklist.", .{seed_name}) catch "This seed has no spoiler log (spoiler.json).",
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
    self.logged_load_failure = 0;
    self.unreadable_progress_mtime = null;
    self.save_watcher.forget();
    self.save_unreadable = false;
    self.save_status = "";
    self.rememberProgressTime(app);
    self.scanOnceForAreas(app);
}

/// Without a scan, checks are sorted by what their names say only: the first time a seed is shown, the game is
/// scanned by itself (when its path is set and it can be read), so every check goes under its own area.
fn scanOnceForAreas(self: *ChecklistTab, app: *App) void {
    if (self.asked_for_scan or self.location_areas != null) return;
    self.asked_for_scan = true;
    if (app.startQuietScan()) app.write("Checklist: scanning the game to sort the checks into their areas...");
}

/// Writes checklist.toml. When it can't be written (the overlay or a virus scanner has it open for a moment), the
/// timer writes it again at the next look, so nothing marked is lost.
fn saveProgress(self: *ChecklistTab, app: *App) void {
    const checklist = self.activeChecklist() orelse return;
    defer self.rememberProgressTime(app);
    self.progress_write_failed = false;
    checklist.saveProgress(app.env.fs, .window) catch |err| {
        self.progress_write_failed = true;
        const context = engine.ErrorContext.make(err, "Checklist", @src()).withDetail(app.fmtZ("{s} couldn't be saved in {s}: your checklist progress since the last save will be lost.", .{ seedchecklist.progress_file_name, checklist.seed_folder }));
        // saved after every change: the box comes once per seed, the log gets every time
        if (self.save_warned) return app.logError(context);
        self.save_warned = true;
        app.writeFmt("Checklist: couldn't save {s} in {s} ({s}).", .{ seedchecklist.progress_file_name, checklist.seed_folder, @errorName(err) });
        app.reportError("Couldn't save the checklist", context);
    };
}

/// Hardcore's Death Erases the Save on an emulator (engine.hardcoresaves): when the seed switched on was made with it,
/// keeps the start of its run and puts its saves back to it after a death. Only for an emulator's mods folder: in
/// Longshot and Triforce the in-game overlay does it (both at once could copy the same files at the same moment).
/// Done whether Track save is on or not; what fails is tried again at the next look.
fn followHardcoreDeathOnEmulator(self: *ChecklistTab, app: *App) void {
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const out = std.mem.trim(u8, app.out_path, " \t");
    if (out.len == 0) return;
    const target = (engine.saves.targetFor(s, &app.env, out) catch null) orelse return;
    if (target.kind != .emulator) return;
    const seed_folder = activeSeedFolder(app, s) orelse return;
    const now = std.Io.Timestamp.now(app.env.fs.io, .real).nanoseconds;
    const result = self.death_watcher.look(s, &app.env, target, seed_folder, now) catch |err| {
        app.logError(engine.ErrorContext.make(err, "Hardcore: Death Erases the Save", @src()).withDetail(seed_folder));
        return;
    };
    const seed_name = engine.fs.basename(seed_folder);
    if (result.snapshots_taken > 0) app.writeFmt("Hardcore: the start of {s}'s run is kept. If Link dies, every save of this seed goes back to it.", .{seed_name});
    if (result.replaced_files > 0) app.writeFmt("Hardcore: Link died. Every save of {s} is back at the start of the run ({d} files).", .{ seed_name, result.replaced_files });
    if (result.deleted_files > 0) app.writeFmt("Hardcore: Link died. {d} save files of {s} were deleted (no start of the run was kept).", .{ result.deleted_files, seed_name });
    if (result.failed_files > 0) app.writeFmt("Hardcore: {d} save files of {s} couldn't be put back yet; trying again.", .{ result.failed_files, seed_name });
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

/// A tracker icon: its tooltip says what it shows now ("Hookshot: \u{2713} Longshot"), and it is drawn again.
fn showTrackerButton(self: *ChecklistTab, app: *App, entry_index: usize) void {
    const icon = self.tracker_icons[entry_index].widget();
    defer icon.invalidate();
    const entry = tracker_entries[entry_index];
    const checklist = self.checklist orelse {
        icon.setTooltip(app.z(entry.label));
        return;
    };
    const text = checklist.trackerText(app.frameAllocator(), entry_index) catch return;
    icon.setTooltip(app.fmtZ("{s}: {s}   (left-click: one up, right-click: one back)", .{ entry.label, text }));
}

/// Every tracker icon's widget at the slider's size, and the size beside the slider.
fn applyIconSize(self: *ChecklistTab) void {
    const side = self.icon_size + 2 * icon_padding;
    for (self.tracker_icons) |icon| {
        icon.widget().setMinSize(side, side);
        icon.widget().setMaxSize(side, side);
        icon.widget().invalidate();
    }
    var buffer: [16]u8 = undefined;
    const text = std.fmt.bufPrintSentinel(&buffer, "{d} px", .{@as(u32, @intFromFloat(self.icon_size))}, 0) catch return;
    self.icon_size_label.setText(text);
}

/// The texture of icon file `<icon_name>.png` (or its `_gray` copy) in the icon cache, loaded the first time; null
/// when there is no such file yet (no scan) or it can't be read.
fn iconTexture(self: *ChecklistTab, app: *App, icon_name: []const u8, gray: bool) ?r.Texture {
    var name_buffer: [128]u8 = undefined;
    const file_name = std.fmt.bufPrint(&name_buffer, "{s}{s}.png", .{ icon_name, if (gray) engine.itemicons.gray_suffix else "" }) catch return null;
    if (self.icon_textures.get(file_name)) |known| return known;
    const key = self.gpa.dupe(u8, file_name) catch return null;
    const texture = loadIconTexture(app, file_name);
    self.icon_textures.put(self.gpa, key, texture) catch {
        self.gpa.free(key);
        if (texture) |loaded| loaded.destroy();
        return null;
    };
    return texture;
}

fn loadIconTexture(app: *App, file_name: []const u8) ?r.Texture {
    const s = app.frameAllocator();
    const folder = engine.itemicons.cacheFolder(s, app.env.app_dir) catch return null;
    const path = engine.fs.join(s, &.{ folder, file_name }) catch return null;
    if (!app.env.fs.isFile(path)) return null;
    const bytes = app.env.fs.readAll(s, path) catch return null;
    return r.Texture.create(bytes) catch null;
}

/// Which tracker entry the Custom widget `widget` is, or null.
fn trackerEntryOfWidget(self: *const ChecklistTab, widget: r.Widget) ?usize {
    for (self.tracker_icons, 0..) |icon, entry_index| {
        if (icon.widget() == widget) return entry_index;
    }
    return null;
}

/// Draws tracker icon `widget` (`width` x `height`): the game icon of its tier, gray while not found yet, with its
/// count in the bottom right corner (tokens, bottles, keys); the entry's name in a box when there is no icon file.
fn paintTrackerIcon(app: *App, widget: r.Widget, painter: *r.Painter, width: f32, height: f32) void {
    const self = &app.checklist_tab;
    const entry_index = self.trackerEntryOfWidget(widget) orelse return;
    const level: u8 = if (self.checklist) |checklist| checklist.tracker_levels[entry_index] else 0;
    const is_key_ring = if (self.checklist) |checklist| checklist.tracker_is_key_ring[entry_index] else false;
    const side = @min(width, height) - 2 * icon_padding;
    if (side <= 0) return;
    const x = (width - side) / 2;
    const y = (height - side) / 2;
    // without a seed every icon is faded: there's nothing to mark
    const fade: f32 = if (self.checklist == null) 0.45 else 1.0;
    const shown = seedchecklist.trackerIconFor(entry_index, level);
    const texture = if (shown) |icon| self.iconTexture(app, icon.name, icon.gray) else null;
    if (texture) |loaded| {
        // not found yet: the gray copy, a little see-through so the found ones stand out
        const alpha: f32 = if (level == 0) 0.55 * fade else fade;
        painter.image(loaded, x, y, side, side, r.Color.rgba(1, 1, 1, alpha));
    } else {
        // no icon file (the game wasn't scanned yet): the entry's initials in a box, filled once found
        const background = if (level > 0) r.themeGetColor(.accent) else r.themeGetColor(.control);
        painter.rect(x, y, side, side, side * 0.18, r.Color.rgba(background.r, background.g, background.b, background.a * fade));
        var initials_buffer: [4:0]u8 = @splat(0);
        const initials = initialsOf(tracker_entries[entry_index].label, &initials_buffer);
        const text_color = if (level > 0) r.themeGetColor(.accent_text) else r.themeGetColor(.text);
        const font_size = side * 0.38;
        const measured = if (r.themeGetFont()) |font| font.measureText(font_size, initials) else null;
        const text_width = if (measured) |m| m.width else font_size * 0.6 * @as(f32, @floatFromInt(initials.len));
        const text_height = if (measured) |m| m.height else font_size;
        painter.text(null, font_size, x + (side - text_width) / 2, y + (side - text_height) / 2, initials, r.Color.rgba(text_color.r, text_color.g, text_color.b, fade));
    }
    // the count of tokens, bottles and keys, in the bottom right corner
    const count = seedchecklist.trackerCornerCount(entry_index, level, is_key_ring) orelse return;
    if (count == 0) return;
    var count_buffer: [4]u8 = undefined;
    const count_text = std.fmt.bufPrintSentinel(&count_buffer, "{d}", .{count}, 0) catch return;
    const font_size = @max(10, side * 0.36);
    const measured = if (r.themeGetFont()) |font| font.measureText(font_size, count_text) else null;
    const text_width = if (measured) |m| m.width else font_size * 0.6 * @as(f32, @floatFromInt(count_text.len));
    const text_height = if (measured) |m| m.height else font_size;
    const badge_width = text_width + font_size * 0.4;
    const badge_x = x + side - badge_width;
    const badge_y = y + side - text_height;
    painter.rect(badge_x, badge_y, badge_width, text_height, text_height * 0.3, r.Color.rgba(0, 0, 0, 0.7 * fade));
    painter.text(null, font_size, badge_x + (badge_width - text_width) / 2, badge_y, count_text, r.Color.rgba(1, 1, 1, fade));
}

/// Up to three capital letters of `label`'s words ("Biggoron Sword" -> "BS"), into `buffer`.
fn initialsOf(label: []const u8, buffer: *[4:0]u8) [:0]const u8 {
    var length: usize = 0;
    var words = std.mem.tokenizeAny(u8, label, " '-");
    while (words.next()) |word| {
        if (length == 3) break;
        buffer[length] = std.ascii.toUpper(word[0]);
        length += 1;
    }
    buffer[length] = 0;
    return buffer[0..length :0];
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

/// A tracker icon's mouse: a left click steps it up, a right click back.
fn onTrackerIconEvent(app: *App, widget: r.Widget, event: r.Event) bool {
    if (event.type != .mouse_down) return false;
    const entry_index = app.checklist_tab.trackerEntryOfWidget(widget) orelse return false;
    switch (event.button) {
        .left => update(app, .{ .tracker_clicked = entry_index }),
        .right => update(app, .{ .tracker_stepped_back = entry_index }),
        else => return false,
    }
    return true;
}

fn onInstallOverlay(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .install_overlay_requested);
}

fn onOverlayTrackersKeyChosen(app: *App, sender: ?r.Widget, _: [:0]const u8) void {
    const picker = (sender orelse return).as(r.ComboBox) orelse return;
    update(app, .{ .overlay_key_chosen = .{ .slot = .trackers, .item_index = picker.getSelected() } });
}

fn onOverlayMenuKeyChosen(app: *App, sender: ?r.Widget, _: [:0]const u8) void {
    const picker = (sender orelse return).as(r.ComboBox) orelse return;
    update(app, .{ .overlay_key_chosen = .{ .slot = .menu, .item_index = picker.getSelected() } });
}

fn onIconSizeChanged(app: *App, sender: ?r.Widget, _: [:0]const u8) void {
    const slider = (sender orelse return).as(r.Slider) orelse return;
    update(app, .{ .icon_size_changed = slider.getValue() });
}

fn onAreaFilterTyped(app: *App, _: r.TextInput, text: [:0]const u8) void {
    update(app, .{ .area_filter_changed = text });
}

fn onTabChanged(app: *App, tabs: r.TabView, index: i32) void {
    if (index != tabs.findTab(app.checklist_tab.page)) return;
    update(app, .active_seed_may_have_changed);
}
