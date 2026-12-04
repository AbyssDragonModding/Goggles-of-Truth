//! The window's Mod Manager tab (src/ui/pages/mod_manager.xml) and its conflict resolver
//! (src/ui/pages/mod_conflict_resolver.xml). The work itself is the engine's: src/core/mod_manager.
//!
//! Model, update, view (AGENTS.md's ELM pattern):
//! - Model: the installed mods and their records (mod_manager.ModManager), plus what the view shows of them
//!   (`mod_rows`, `conflict_rows`: copies, so the view never reads the manager while a job works on it), the selected
//!   mod and a drag in progress.
//! - Update: `update` takes a `Message` (a checkbox ticked, a row dragged to a new place, a button, the timer, a
//!   choice in the resolver), changes the model and starts a job when files must be read or written. Jobs (install,
//!   compare with the game, deploy, uninstall) run on the tab's own worker thread, which spreads the files over about
//!   75% of the CPU cores; the timer collects their log lines and their outcome. While a job runs the manager belongs
//!   to it alone.
//! - View: `showAll` writes the labels and the conflict list; the mod rows (made from src/ui/pages/mod_row.xml, one
//!   per mod: the rows are the only widgets made at run time) are made again on the next timer tick, never inside one
//!   of their own callbacks (a checkbox must not be deleted while it reports its click).
//!
//! The mod list: each mod is a checkbox with its name (ticked: put into the game). Dragging a row up or down (by its
//! grip or anywhere but the checkbox) moves the mod's priority; while it is dragged, the row it would land above is
//! outlined. Each row has its own buttons on the right: up and down arrows (priority) and a bin (uninstall), drawn
//! from src/ui/icons/mod_*.svg. Right-clicking a row opens its menu: Rename (src/ui/pages/mod_rename.xml: a name only
//! the window shows), Move Up, Move Down, Delete.
//!
//! Seeds: every seed Generate Mod (or Generate Test Seed) makes joins the list on its own (`adoptNewSeed`), linked to
//! its folder in the mods folder. Ticking a seed is Play This Seed (it becomes the only seed switched on, its saves
//! follow); unticking it switches it off the generator's way (renamed "_<seed>", or moved aside for an emulator). Its
//! files are compared with the game like a mod's, so where a mod and the seed change the same file the two are merged
//! into the seed's folder (manager.zig). Delete only takes a seed off the list (its own files are put back); the seed
//! folder stays. The seeds' folders are followed whenever the window's seed list changes (`seedsMayHaveChanged`).
//!
//! Install: an archive packed the usual way installs at once. One the engine doesn't recognise (several versions in
//! their own folders, as all-in-one archives are, or no romfs folder) opens the install chooser instead
//! (src/ui/ModInstallChooser.zig, like Mod Organizer's "Install Mods" box): the player names the mod and ticks its
//! files, and Install runs the install job again with that choice.
//!
//! Conflicts: selecting one (on the page or in the resolver) shows it down to the bytes: what each mod writes, where
//! the two write the same bytes, and the game's and each mod's bytes there (ModManager.describeConflictBytes, made
//! once per conflict and kept until the conflicts change).
//!
//! After every change the mods are deployed again into the output folder (the game's mods folder Auto Detect
//! finds), unless two switched-on mods conflict: then the resolver opens, and nothing is deployed until the player
//! chose. Generate Mod asks `allowsGeneration` first, which stops it and opens the resolver while conflicts are
//! unresolved (the generator checks the same records again: generator.zig).

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const string = @import("string");
const App = @import("App.zig");
const themes = @import("themes.zig");
const ModInstallChooser = @import("ModInstallChooser.zig");
const Allocator = std.mem.Allocator;
const String = string.String;
const ErrorContext = engine.ErrorContext;
const mod_manager = engine.mod_manager;
const ModManager = mod_manager.ModManager;
const VanillaBase = mod_manager.VanillaBase;

const ModManagerTab = @This();

pub const resolver_xml = @embedFile("pages/mod_conflict_resolver.xml");
pub const row_xml = @embedFile("pages/mod_row.xml");
pub const rename_xml = @embedFile("pages/mod_rename.xml");
/// The row buttons' icons: lines in currentColor, so each Image draws them in its text's colour (theme, hover, disabled)
const row_icon_svgs = [_][]const u8{
    @embedFile("icons/mod_move_up.svg"),
    @embedFile("icons/mod_move_down.svg"),
    @embedFile("icons/mod_uninstall.svg"),
};
/// the Image of each row button, in row_icon_svgs' order (named in mod_row.xml)
const row_icon_names = [_][:0]const u8{ "mm_row_up_icon", "mm_row_down_icon", "mm_row_delete_icon" };
const row_button_names = [_][:0]const u8{ "mm_row_up", "mm_row_down", "mm_row_delete" };
/// How big the row buttons' icons are drawn (logical units), and the density their SVGs are drawn at.
const row_icon_size: f32 = 16;
const row_icon_scale: f32 = 2;
const resolver_list_name = "mm_resolver_list";
const resolver_detail_name = "mm_resolver_detail";
const component_name = "Mod Manager";

/// How far (logical units) the mouse must move with the button down before a click becomes a drag.
const drag_threshold: f32 = 5;
/// The selected row's background and the outline of the row a dragged mod would land above.
const selected_row_background = r.Color.rgba(0.36, 0.80, 0.56, 0.18);
const dragged_row_background = r.Color.rgba(0.36, 0.80, 0.56, 0.32);
const no_row_background = r.Color.rgba(0, 0, 0, 0);
const drop_outline = r.Color.rgba(0.36, 0.80, 0.56, 1);

/// What can happen on the tab.
pub const Message = union(enum) {
    /// Install Mod: choose an archive
    install_requested,
    /// the install chooser's Install: the ticked files, as one mod with the name typed
    install_choice_confirmed,
    /// a mod's checkbox was ticked or unticked
    mod_switched: struct { row: usize, switched_on: bool },
    /// a mod row was clicked
    mod_row_selected: usize,
    /// a mod row was right-clicked at (x, y) in the window: its menu opens
    row_menu_requested: struct { row: usize, x: f32, y: f32 },
    /// the menu's Rename: the Rename box opens for the selected mod
    rename_requested,
    /// the Rename box's Rename, with the name typed (valid during the call)
    rename_confirmed: []const u8,
    /// a new seed was made into this folder
    new_seed_made: []const u8,
    /// a mod row was dragged to `position` (0: the top)
    mod_dropped: struct { row: usize, position: usize },
    /// Move Up / Move Down (the selected row)
    move_requested: mod_manager.manager.PriorityDirection,
    /// Uninstall, or the menu's Delete (the selected row; a seed only leaves the list)
    uninstall_requested,
    /// Apply to Game
    deploy_requested,
    /// Reload: read every mod's records and files from disk again (changes made outside the window)
    reload_requested,
    /// Resolve Conflicts, or a double-click on the shared files
    resolver_requested,
    /// a conflict was selected on the page (-1: none)
    conflict_row_selected: i32,
    /// a conflict was selected in the resolver (-1: none)
    resolver_row_selected: i32,
    /// a choice in the resolver: the selected row's existing (lower) or new (higher) mod wins
    conflict_choice_made: struct { resolver_row: i32, incoming_wins: bool },
    /// Prioritize Existing for All / Prioritize New for All: every unresolved conflict settled the same way
    all_conflicts_settled: struct { incoming_wins: bool },
    /// the window's timer (every 0.1 s): a job's lines and outcome, the rows made again, a drag let go elsewhere
    timer_ticked,
};

/// A job for the worker thread.
const JobKind = enum { install, reload, deploy, uninstall, adopt_seed };

const Job = struct {
    kind: JobKind,
    /// install: the archive; uninstall: the mod's id; adopt_seed: the seed's folder
    argument: String,
    game_path: String,
    mods_folder: String,
    /// install: the files the player chose in the install chooser (null: the archive as it is packed)
    choice: ?InstallChoiceCopy = null,
};

/// The install chooser's choice, copied for the worker (the chooser closes when the install starts).
const InstallChoiceCopy = struct {
    arena: std.heap.ArenaAllocator,
    display_name: []const u8,
    chosen_names: []const []const u8,
};

/// What a job left for the timer to collect (written by the worker under `mailbox_lock`).
const JobOutcome = struct {
    kind: JobKind,
    failure: ?ErrorContext = null,
    failure_title: []const u8 = "",
    /// the failure's detail (the Progress message), owned
    failure_detail: String,
    summary: String,
    /// an install failed only because the archive isn't packed the usual way: the install chooser opens
    needs_file_choice: bool = false,
};

/// One mod of the list (copied out of the manager).
const ModRow = struct {
    mod_id: String,
    display_name: String,
    /// "3 files", "Seed · 240 files", "3 files · conflict to resolve"
    info: String,
    state: mod_manager.ModState,
    is_seed: bool,

    fn deinit(row: *ModRow) void {
        row.mod_id.deinit();
        row.display_name.deinit();
        row.info.deinit();
    }
};

/// The widgets of one row (mod_row.xml).
const RowWidgets = struct {
    row: r.Border,
    checkbox: r.Checkbox,
    info: r.Label,
    /// the mod the row was made for (owned): rows still showing the same mods in the same order are updated in place
    mod_id: String,
};

/// A mod row held down with the mouse.
const DragState = struct {
    source_row: usize,
    start_y: f32,
    /// the mouse moved far enough: this is a drag, not a click
    is_moving: bool = false,
    /// where the mod would land (0: the top)
    target_position: usize,
};

/// One row of the shared-files list (copied out of the manager).
const ConflictRow = struct {
    relative_path: String,
    /// the lower of the two in the list (there first)
    existing_mod_id: String,
    existing_name: String,
    /// the higher one (installed later, or moved up)
    incoming_mod_id: String,
    incoming_name: String,
    /// a seed the randomizer made: its button says "Randomizer"
    existing_is_seed: bool = false,
    incoming_is_seed: bool = false,
    reason: mod_manager.diff_engine.ConflictReason,
    winner_name: ?String,
    /// the conflict down to the bytes, made when it is first selected
    byte_detail: ?String = null,

    fn deinit(row: *ConflictRow) void {
        row.relative_path.deinit();
        row.existing_mod_id.deinit();
        row.existing_name.deinit();
        row.incoming_mod_id.deinit();
        row.incoming_name.deinit();
        if (row.winner_name) |*name| name.deinit();
        if (row.byte_detail) |*detail| detail.deinit();
    }
};

gpa: Allocator,
// widgets (mod_manager.xml)
page: r.Widget,
mod_rows_box: r.Widget,
no_mods_label: r.Widget,
conflict_list: r.ListView,
conflict_detail: r.TextEditor,
status_label: r.Label,
target_label: r.Label,
action_buttons: [4]r.Widget,
/// the row buttons' icons, made once from row_icon_svgs (null: couldn't be drawn; the button shows nothing then)
row_icon_textures: [row_icon_svgs.len]?r.Texture = @splat(null),
/// the rows' widgets, in list order (made from mod_row.xml by `remakeRowWidgets`)
row_widgets: std.ArrayList(RowWidgets) = .empty,
/// the rows must be made again, or updated in place (on the next timer tick)
rows_dirty: bool = true,
/// true while the rows are written from the model: their checkboxes' changes aren't the player's
updating_rows_in_place: bool = false,

// the model
/// null when the records couldn't be read (the status line says so)
manager: ?ModManager = null,
/// the game the manager diffs against, kept open between jobs (`vanilla_game_path` says which). Used by the worker
/// during a job, by the UI thread (the byte details) only while none runs.
vanilla: ?*VanillaBase = null,
vanilla_game_path: String,
worker: ?std.Thread = null,
job_running: bool = false,
/// after this job: deploy (an install or uninstall changed what goes into the game)
deploy_after_job: bool = false,
mailbox_lock: std.Io.Mutex = .init,
io: std.Io,
mailbox_lines: std.ArrayList(String) = .empty,
mailbox_outcome: ?JobOutcome = null,
/// the view's copies
mod_rows: std.ArrayList(ModRow) = .empty,
conflict_rows: std.ArrayList(ConflictRow) = .empty,
shared_file_count: usize = 0,
/// the mod clicked last (for Move Up / Move Down / Uninstall), by id so it follows the mod when the list changes
selected_mod_id: String,
drag: ?DragState = null,
status: String,
/// the texts the resolver's buttons show now (`showResolverButtonNames`)
resolver_button_texts: [4]String,
/// the resolver while it is open: its list and byte view, and which conflict row each of its rows is
resolver_list: ?r.ListView = null,
resolver_detail: ?r.TextEditor = null,
resolver_rows: std.ArrayList(usize) = .empty,
/// Generate Mod was stopped for conflicts: the resolver says so, and the status line once they are settled
generation_waiting: bool = false,
/// scripted UI tests (UiScript.zig, debug builds): the yes/no questions answer yes by themselves
auto_confirm: bool = false,
/// the window's environment (App.env), for the Longshot checks the deploy job makes; set by `bindActions`
env: ?*const engine.Env = null,
/// the rows' right-click menu (made once by `bindActions`), and its Delete item (its text says what Delete does)
row_menu: ?r.Menu = null,
row_menu_delete_item: ?r.MenuItem = null,
/// the Rename box while it is open: its field, and the mod it renames
rename_input: ?r.TextInput = null,
rename_mod_id: String,
/// seeds made while the window was busy, adopted on a later timer tick (owned folder paths)
pending_seed_folders: std.ArrayList(String) = .empty,
/// the window's seed list changed: the seeds' folders are followed on the next timer tick
seed_refresh_wanted: bool = true,
/// the archive the last install job read (the install chooser opens on it when it isn't packed the usual way)
install_archive_path: String,
/// the install chooser while it is open
install_chooser: ?*ModInstallChooser = null,

pub fn init(gpa: Allocator, io: std.Io, env: *const engine.Env, root: r.Widget) App.AppError!ModManagerTab {
    var tab = ModManagerTab{
        .gpa = gpa,
        .io = io,
        .page = try App.find(root, r.Widget, "mm_page"),
        .mod_rows_box = try App.find(root, r.Widget, "mm_mod_rows"),
        .no_mods_label = try App.find(root, r.Widget, "mm_no_mods_lab"),
        .conflict_list = try App.find(root, r.ListView, "mm_conflict_list"),
        .conflict_detail = try App.find(root, r.TextEditor, "mm_conflict_detail"),
        .status_label = try App.find(root, r.Label, "mm_status_lab"),
        .target_label = try App.find(root, r.Label, "mm_target_lab"),
        .action_buttons = .{
            try App.find(root, r.Widget, "mm_install_btn"),
            try App.find(root, r.Widget, "mm_reload_btn"),
            try App.find(root, r.Widget, "mm_apply_btn"),
            try App.find(root, r.Widget, "mm_resolve_btn"),
        },
        .vanilla_game_path = String.init(gpa),
        .selected_mod_id = String.init(gpa),
        .rename_mod_id = String.init(gpa),
        .install_archive_path = String.init(gpa),
        .resolver_button_texts = .{ String.init(gpa), String.init(gpa), String.init(gpa), String.init(gpa) },
        .status = String.init(gpa),
    };
    tab.manager = ModManager.load(gpa, env.fs, env.app_dir) catch null;
    if (tab.manager == null) tab.status.append("The Mod Manager's records couldn't be read (out of memory).") catch {};
    return tab;
}

pub fn deinit(self: *ModManagerTab) void {
    if (self.worker) |thread| thread.join();
    self.worker = null;
    self.collectOutcome(null);
    if (self.manager) |*manager| manager.deinit();
    if (self.vanilla) |base| base.deinit();
    self.vanilla_game_path.deinit();
    for (self.mailbox_lines.items) |*line| line.deinit();
    self.mailbox_lines.deinit(self.gpa);
    self.clearRows();
    self.mod_rows.deinit(self.gpa);
    self.conflict_rows.deinit(self.gpa);
    self.forgetRowWidgets();
    self.row_widgets.deinit(self.gpa);
    self.resolver_rows.deinit(self.gpa);
    self.selected_mod_id.deinit();
    self.rename_mod_id.deinit();
    self.install_archive_path.deinit();
    if (self.install_chooser) |chooser| chooser.destroy();
    self.install_chooser = null;
    for (&self.resolver_button_texts) |*text| text.deinit();
    for (self.pending_seed_folders.items) |*folder| folder.deinit();
    self.pending_seed_folders.deinit(self.gpa);
    if (self.row_menu) |menu| menu.widget().destroy();
    for (self.row_icon_textures) |texture| if (texture) |icon_texture| icon_texture.destroy();
    self.status.deinit();
}

/// The actions of mod_manager.xml and mod_conflict_resolver.xml, and the conflict list's callbacks.
pub fn bindActions(app: *App) void {
    r.actionBind("mm.install", app, onInstall);
    r.actionBind("mi.ok", app, onChooserInstall);
    r.actionBind("mi.cancel", app, onChooserCancel);
    ModInstallChooser.bindActions(app);
    r.actionBind("mm.reload", app, onReload);
    r.actionBind("mm.row.up", app, onRowButton);
    r.actionBind("mm.row.down", app, onRowButton);
    r.actionBind("mm.row.delete", app, onRowButton);
    r.actionBind("mm.apply", app, onApply);
    r.actionBind("mm.open_resolver", app, onOpenResolver);
    r.actionBind("mm.resolve_existing", app, onResolveExisting);
    r.actionBind("mm.resolve_incoming", app, onResolveIncoming);
    r.actionBind("mm.resolve_all_existing", app, onResolveAll);
    r.actionBind("mm.resolve_all_incoming", app, onResolveAll);
    r.actionBind("mm.resolver_close", app, onResolverClose);
    r.actionBind("mm.menu.rename", app, onMenuRename);
    r.actionBind("mm.menu.move_up", app, onMoveUp);
    r.actionBind("mm.menu.move_down", app, onMoveDown);
    r.actionBind("mm.menu.delete", app, onUninstall);
    r.actionBind("mm.rename_ok", app, onRenameOk);
    r.actionBind("mm.rename_cancel", app, onRenameCancel);
    const self = &app.mod_manager_tab;
    self.env = &app.env;
    self.makeRowMenu();
    for (row_icon_svgs, &self.row_icon_textures) |svg, *texture| texture.* = r.Texture.createFromSvg(svg, row_icon_scale) catch null;
    self.conflict_list.setItemColorCallback(app, conflictRowColor);
    self.conflict_list.setSelectionChangedCallback(app, onConflictSelected);
    self.conflict_detail.setReadOnly(true);
    self.conflict_detail.setWordWrap(false);
    self.rebuildRows();
    self.showAll(app);
    self.remakeRowWidgets(app);
}

/// Generate Mod asks first: false (and the resolver opens) while switched-on mods have unresolved conflicts, or while
/// a Mod Manager job is still writing to the mods folder.
pub fn allowsGeneration(app: *App) bool {
    const self = &app.mod_manager_tab;
    if (self.job_running) {
        _ = r.messageBox(app.window, "Mod Manager", "The Mod Manager is still working on your mods. Wait until it is done, then press Generate Mod again.", .ok);
        return false;
    }
    const manager = if (self.manager) |*manager| manager else return true;
    const validation = manager.validateActiveModConflicts(self.gpa) catch return true;
    defer self.gpa.free(validation.unresolved_conflicts);
    if (validation.isClear()) return true;
    const detail = app.fmtZ("{d} file conflicts between your mods aren't resolved (first: {s}).", .{ validation.unresolved_conflicts.len, validation.unresolved_conflicts[0].relative_path });
    app.logError(ErrorContext.make(error.UnresolvedModConflicts, component_name, @src()).withDetail(detail));
    app.writeFmt("Generate Mod stopped: {s} Choose which mod wins in the box (or on the Mod Manager tab), then generate again.", .{detail});
    self.generation_waiting = true;
    self.openResolver(app);
    return false;
}

/// A seed was made into `seed_folder` (Generate Mod, Generate Test Seed, Rebuild): it joins the list (or is
/// compared again after a rebuild) once nothing else is working.
pub fn adoptNewSeed(app: *App, seed_folder: []const u8) void {
    update(app, .{ .new_seed_made = seed_folder });
}

/// Installs `archive_path` as Install Mod does once its file dialog is answered (scripted UI tests: UiScript.zig).
pub fn installArchive(app: *App, archive_path: []const u8) void {
    const self = &app.mod_manager_tab;
    if (self.job_running or self.manager == null) return;
    self.startJob(app, .install, archive_path);
}

/// The window's seed list changed (a seed made, played, rebuilt): the seeds' folders are followed on the next tick.
pub fn seedsMayHaveChanged(app: *App) void {
    app.mod_manager_tab.seed_refresh_wanted = true;
}

// ----------------------------------------------------------------------------------------------------- update

/// Changes the model by `message` and shows the result.
pub fn update(app: *App, message: Message) void {
    const self = &app.mod_manager_tab;
    switch (message) {
        .timer_ticked => {
            self.drainMailboxLines(app);
            if (self.job_running and self.takeOutcomeIfDone(app)) self.showAll(app);
            // a drag let go outside the list (the rows never saw the button come up)
            if (self.drag != null and !app.window.isMouseButtonDown(.left)) self.finishDrag(app);
            if (!self.job_running and !app.busy) {
                if (self.pending_seed_folders.items.len > 0) {
                    var folder = self.pending_seed_folders.orderedRemove(0);
                    defer folder.deinit();
                    self.startJob(app, .adopt_seed, folder.slice());
                } else if (self.seed_refresh_wanted) {
                    self.followSeedFolders(app);
                }
            }
            if (self.rows_dirty and self.drag == null) self.remakeRowWidgets(app);
            if (self.install_chooser) |chooser| chooser.update(app, .timer_ticked);
            return;
        },
        .new_seed_made => |seed_folder| {
            var folder = String.from(self.gpa, seed_folder) catch return;
            self.pending_seed_folders.append(self.gpa, folder) catch folder.deinit();
            return;
        },
        .row_menu_requested => |request| {
            update(app, .{ .mod_row_selected = request.row });
            const menu = self.row_menu orelse return;
            if (self.row_menu_delete_item) |delete_item| {
                const is_seed = request.row < self.mod_rows.items.len and self.mod_rows.items[request.row].is_seed;
                delete_item.setText(if (is_seed) "Remove from the Mod Manager" else "Delete");
            }
            menu.open(app.window, request.x, request.y);
            return;
        },
        .rename_requested => return self.openRenameBox(app),
        // selecting a row or a conflict changes nothing on disk: allowed while a job runs
        .mod_row_selected => |row| {
            const mod_row = self.modRowAt(row) orelse return;
            self.selected_mod_id.clear();
            self.selected_mod_id.append(mod_row.mod_id.slice()) catch {};
            self.showRowHighlights();
            return;
        },
        .conflict_row_selected => |row| return self.showConflictDetail(app, row, self.conflict_detail),
        .resolver_row_selected => |resolver_row| {
            self.showResolverButtonNames(app, resolver_row);
            const detail_view = self.resolver_detail orelse return;
            if (resolver_row < 0 or resolver_row >= self.resolver_rows.items.len) return detail_view.setText("");
            return self.showConflictDetail(app, @intCast(self.resolver_rows.items[@intCast(resolver_row)]), detail_view);
        },
        else => {},
    }
    if (self.job_running) {
        app.write("The Mod Manager is still working; try again in a moment.");
        // a checkbox ticked meanwhile goes back to what the model says
        self.rows_dirty = true;
        return;
    }
    const manager = if (self.manager) |*manager| manager else return;
    switch (message) {
        .timer_ticked, .mod_row_selected, .conflict_row_selected, .resolver_row_selected, .new_seed_made, .row_menu_requested, .rename_requested => unreachable, // proven: handled and returned above
        .rename_confirmed => |typed_name| {
            if (self.rename_mod_id.length() == 0) return;
            manager.renameMod(self.rename_mod_id.slice(), typed_name) catch |err| return self.reportFailure(app, "The mod couldn't be renamed", err, "Its manifest.json couldn't be written.");
            self.closeRenameBox();
            self.rebuildRows();
            self.showAll(app);
        },
        .install_requested => {
            const archive_path = chooseArchive(app) orelse return;
            self.startJob(app, .install, archive_path);
        },
        .install_choice_confirmed => {
            const chooser = self.install_chooser orelse return;
            if (!chooser.canInstall()) return;
            // copied before the chooser closes (closing it frees it)
            var arena = std.heap.ArenaAllocator.init(self.gpa);
            const copy = InstallChoiceCopy{
                .display_name = arena.allocator().dupe(u8, chooser.typedName()) catch return arena.deinit(),
                .chosen_names = chooser.chosenArchiveNames(arena.allocator()) catch return arena.deinit(),
                .arena = undefined,
            };
            var archive_path = String.from(self.gpa, chooser.archive_path.slice()) catch return arena.deinit();
            defer archive_path.deinit();
            chooser.close();
            var choice = copy;
            choice.arena = arena;
            self.startInstallJobWithChoice(app, archive_path.slice(), choice);
        },
        .reload_requested => self.startJob(app, .reload, ""),
        .deploy_requested => self.deployIfClear(app),
        .mod_switched => |switched| {
            const mod_row = self.modRowAt(switched.row) orelse return;
            if (mod_row.is_seed) return self.switchSeed(app, mod_row.mod_id.slice(), switched.switched_on);
            manager.setModEnabled(mod_row.mod_id.slice(), switched.switched_on) catch |err| return self.reportFailure(app, "The mod couldn't be switched", err, "system_manifest.json couldn't be written.");
            self.afterModelChange(app);
        },
        .mod_dropped => |dropped| {
            const mod_row = self.modRowAt(dropped.row) orelse return;
            manager.moveModToPosition(mod_row.mod_id.slice(), dropped.position) catch |err| return self.reportFailure(app, "The mod couldn't be moved", err, "system_manifest.json couldn't be written.");
            self.afterModelChange(app);
        },
        .move_requested => |direction| {
            if (self.selected_mod_id.length() == 0) return app.write("Mod Manager: click a mod first.");
            manager.moveModPriority(self.selected_mod_id.slice(), direction) catch |err| switch (err) {
                error.ModNotInstalled => return,
                else => return self.reportFailure(app, "The mod couldn't be moved", err, "system_manifest.json couldn't be written."),
            };
            self.afterModelChange(app);
        },
        .uninstall_requested => {
            if (self.selected_mod_id.length() == 0) return app.write("Mod Manager: click the mod to uninstall first.");
            const mod = manager.findMod(self.selected_mod_id.slice()) orelse return;
            const question = if (mod.isSeed())
                app.fmtZ("Remove {s} from the Mod Manager?\n\nOther mods are no longer merged into it, and its own files are put back. The seed itself stays in the mods folder (the General Settings tab's seed list has it).", .{mod.shownName()})
            else
                app.fmtZ("Uninstall {s}?\n\nIts files leave the game's mods folder and its kept copy in the randomizer's mods folder is deleted. To use it again, install its .zip again.", .{mod.shownName()});
            if (!self.auto_confirm and r.messageBox(app.window, if (mod.isSeed()) "Remove seed" else "Uninstall mod", question, .yes_no) != .yes) return;
            self.startJob(app, .uninstall, self.selected_mod_id.slice());
        },
        .resolver_requested => self.openResolver(app),
        .conflict_choice_made => |choice| {
            if (choice.resolver_row < 0 or choice.resolver_row >= self.resolver_rows.items.len) return;
            const conflict_row = &self.conflict_rows.items[self.resolver_rows.items[@intCast(choice.resolver_row)]];
            const winner = if (choice.incoming_wins) conflict_row.incoming_mod_id.slice() else conflict_row.existing_mod_id.slice();
            const loser = if (choice.incoming_wins) conflict_row.existing_mod_id.slice() else conflict_row.incoming_mod_id.slice();
            manager.resolveConflict(conflict_row.relative_path.slice(), winner, loser) catch |err| return self.reportFailure(app, "The choice couldn't be saved", err, "system_manifest.json couldn't be written.");
            self.afterModelChange(app);
        },
        .all_conflicts_settled => |settled| {
            for (self.conflict_rows.items) |*conflict_row| {
                if (conflict_row.winner_name != null) continue;
                const winner = if (settled.incoming_wins) conflict_row.incoming_mod_id.slice() else conflict_row.existing_mod_id.slice();
                const loser = if (settled.incoming_wins) conflict_row.existing_mod_id.slice() else conflict_row.incoming_mod_id.slice();
                manager.resolveConflict(conflict_row.relative_path.slice(), winner, loser) catch |err| return self.reportFailure(app, "The choice couldn't be saved", err, "system_manifest.json couldn't be written.");
            }
            self.afterModelChange(app);
        },
    }
}

/// After a change of the model on this thread: the view, the resolver (when conflicts appeared or remain), and a
/// deploy when none is left.
fn afterModelChange(self: *ModManagerTab, app: *App) void {
    self.rebuildRows();
    self.showAll(app);
    self.refreshResolver(app);
    if (self.unresolvedCount() > 0) {
        if (self.resolver_list == null) self.openResolver(app);
        return;
    }
    self.closeResolver();
    if (self.generation_waiting) {
        self.generation_waiting = false;
        app.write("Mod Manager: every conflict is settled. Press Generate Mod again to make your seed.");
    }
    self.deployIfClear(app);
}

fn deployIfClear(self: *ModManagerTab, app: *App) void {
    if (self.unresolvedCount() > 0) {
        self.setStatus("Resolve the conflicts first: until then your mods aren't put into the game.");
        self.showAll(app);
        self.openResolver(app);
        return;
    }
    self.startJob(app, .deploy, "");
}

fn unresolvedCount(self: *const ModManagerTab) usize {
    var count: usize = 0;
    for (self.conflict_rows.items) |*row| {
        if (row.winner_name == null) count += 1;
    }
    return count;
}

fn modRowAt(self: *ModManagerTab, row: usize) ?*ModRow {
    if (row >= self.mod_rows.items.len) return null;
    return &self.mod_rows.items[row];
}

fn setStatus(self: *ModManagerTab, text: []const u8) void {
    self.status.clear();
    self.status.append(text) catch {};
}

fn reportFailure(self: *ModManagerTab, app: *App, title: []const u8, err: anyerror, detail: []const u8) void {
    self.setStatus(title);
    self.showAll(app);
    app.reportError(title, ErrorContext.make(err, component_name, @src()).withDetail(detail));
}

// ------------------------------------------------------------------------------------------------- dragging

/// The mouse moved with a row held down: past the threshold it is a drag, and the row it would land above is
/// outlined. True when the event was the drag's.
fn followDrag(self: *ModManagerTab, mouse_y: f32) bool {
    if (self.drag == null) return false;
    const drag = &self.drag.?;
    if (!drag.is_moving) {
        if (@abs(mouse_y - drag.start_y) < drag_threshold) return true;
        drag.is_moving = true;
    }
    // the place among the other rows: how many of them have their middle above the mouse
    var position: usize = 0;
    for (self.row_widgets.items, 0..) |widgets, row_index| {
        if (row_index == drag.source_row) continue;
        const rect = widgets.row.widget().getRect();
        if (rect.y + rect.height / 2 < mouse_y) position += 1;
    }
    drag.target_position = position;
    self.showDropPlace();
    return true;
}

/// The button came up: a drag that moved puts the mod at its new place.
fn finishDrag(self: *ModManagerTab, app: *App) void {
    const drag = self.drag orelse return;
    self.drag = null;
    self.showRowHighlights();
    if (!drag.is_moving or drag.target_position == drag.source_row) return;
    update(app, .{ .mod_dropped = .{ .row = drag.source_row, .position = drag.target_position } });
}

/// While a row is dragged: it is shaded, and the row it would land above (or the last row, for the bottom) outlined.
fn showDropPlace(self: *ModManagerTab) void {
    const drag = self.drag orelse return;
    for (self.row_widgets.items) |widgets| widgets.row.setOutline(0, no_row_background);
    // the row now at the drop place, counting the rows without the dragged one
    var other_index: usize = 0;
    var outlined: ?usize = null;
    var last_other: ?usize = null;
    for (0..self.row_widgets.items.len) |row_index| {
        if (row_index == drag.source_row) continue;
        if (other_index == drag.target_position) outlined = row_index;
        last_other = row_index;
        other_index += 1;
    }
    if (outlined orelse last_other) |row_index| self.row_widgets.items[row_index].row.setOutline(2, drop_outline);
    self.row_widgets.items[drag.source_row].row.setBackground(dragged_row_background);
}

// ------------------------------------------------------------------------------------------------------- jobs

/// Starts `kind` on the worker thread with the window's game and output folder.
fn startJob(self: *ModManagerTab, app: *App, kind: JobKind, argument: []const u8) void {
    self.startJobWithChoice(app, kind, argument, null);
}

/// An install of the files chosen in the install chooser (`choice` is the job's from here on).
fn startInstallJobWithChoice(self: *ModManagerTab, app: *App, archive_path: []const u8, choice: InstallChoiceCopy) void {
    self.startJobWithChoice(app, .install, archive_path, choice);
}

fn startJobWithChoice(self: *ModManagerTab, app: *App, kind: JobKind, argument: []const u8, choice_given: ?InstallChoiceCopy) void {
    var choice = choice_given;
    defer if (choice) |*left| left.arena.deinit();
    if (self.job_running) return;
    if (app.busy) {
        app.write("Mod Manager: wait until the seed is made (the mods folder is in use).");
        self.rows_dirty = true;
        return;
    }
    const game_path = engine.gamefiles.cleanPath(app.frameAllocator(), app.romfs_in.getText()) catch return;
    const mods_folder = std.mem.trim(u8, app.out_in.getText(), " \t");
    if ((kind == .deploy or kind == .uninstall) and mods_folder.len == 0) {
        self.reportFailure(app, "No output folder", error.FileNotFound, "Choose the output folder on the General Settings tab (Auto Detect finds your game's mods folder): your mods are put there.");
        return;
    }
    // an install without a game: an HSML code mod needs none (the engine says so for a game-file mod)
    if ((kind == .reload or kind == .adopt_seed) and game_path.len == 0) {
        self.reportFailure(app, "No game chosen", error.FileNotFound, "Choose your game (.nup or romfs folder) on the General Settings tab first: mods are compared with it.");
        return;
    }
    if (self.worker) |thread| {
        thread.join();
        self.worker = null;
    }
    const job = self.gpa.create(Job) catch return;
    job.* = .{
        .kind = kind,
        .argument = String.from(self.gpa, argument) catch return self.gpa.destroy(job),
        .game_path = String.from(self.gpa, game_path) catch return self.gpa.destroy(job),
        .mods_folder = String.from(self.gpa, mods_folder) catch return self.gpa.destroy(job),
        .choice = choice,
    };
    choice = null; // the job's now
    if (kind == .install) {
        self.install_archive_path.clear();
        self.install_archive_path.append(argument) catch {};
    }
    self.job_running = true;
    self.deploy_after_job = kind == .install or kind == .uninstall or kind == .adopt_seed or kind == .reload;
    self.setStatus(switch (kind) {
        .install => "Installing the mod...",
        .reload => "Reading your mods from disk again...",
        .deploy => "Putting your mods into the game...",
        .uninstall => "Uninstalling the mod...",
        .adopt_seed => "Adding the new seed to the Mod Manager...",
    });
    self.showAll(app);
    self.worker = std.Thread.spawn(.{}, workerMain, .{ self, job }) catch |err| {
        self.job_running = false;
        freeJob(self.gpa, job);
        self.reportFailure(app, "The Mod Manager couldn't start", err, "The worker thread could not be started.");
        return;
    };
}

fn freeJob(gpa: Allocator, job: *Job) void {
    if (job.choice) |*choice| choice.arena.deinit();
    job.argument.deinit();
    job.game_path.deinit();
    job.mods_folder.deinit();
    gpa.destroy(job);
}

/// The worker's Progress: every line goes to the mailbox.
fn mailboxLine(context: ?*anyopaque, line: []const u8) void {
    const self: *ModManagerTab = @ptrCast(@alignCast(context.?));
    const copy = String.from(self.gpa, line) catch return;
    self.mailbox_lock.lockUncancelable(self.io);
    defer self.mailbox_lock.unlock(self.io);
    self.mailbox_lines.append(self.gpa, copy) catch {
        var dropped = copy;
        dropped.deinit();
    };
}

fn workerMain(self: *ModManagerTab, job: *Job) void {
    defer freeJob(self.gpa, job);
    var progress = engine.Progress{ .context = self, .write_fn = mailboxLine };
    var outcome = JobOutcome{ .kind = job.kind, .failure_detail = String.init(self.gpa), .summary = String.init(self.gpa) };
    self.runJob(job, &progress, &outcome) catch |err| {
        outcome.failure = ErrorContext.make(err, component_name, @src());
        // not packed the usual way: the player chooses the files (not again after a choice)
        outcome.needs_file_choice = job.kind == .install and job.choice == null and (err == error.SeveralModVariants or err == error.NoRomfsInArchive);
        outcome.failure_title = switch (job.kind) {
            .install => "The mod couldn't be installed",
            .reload => "The mods couldn't be read again",
            .deploy => "The mods couldn't be put into the game",
            .uninstall => "The mod couldn't be uninstalled",
            .adopt_seed => "The new seed couldn't be added to the Mod Manager",
        };
        outcome.failure_detail.append(progress.failureMessage()) catch {};
    };
    self.mailbox_lock.lockUncancelable(self.io);
    defer self.mailbox_lock.unlock(self.io);
    self.mailbox_outcome = outcome;
}

/// The job itself (on the worker; the manager belongs to it until the outcome is collected).
fn runJob(self: *ModManagerTab, job: *Job, progress: *engine.Progress, outcome: *JobOutcome) anyerror!void {
    const manager = &self.manager.?; // proven: jobs are only started with a manager
    switch (job.kind) {
        .install => {
            // an HSML code mod needs no game: without one, only a game-file mod fails (and says to choose the game)
            const base: ?*VanillaBase = if (job.game_path.length() > 0) self.openVanilla(job.game_path.slice(), progress) catch null else null;
            const mod_id = if (job.choice) |choice|
                try manager.installChosenArchiveFiles(job.argument.slice(), .{ .display_name = choice.display_name, .chosen_names = choice.chosen_names }, base, progress)
            else
                try manager.installModArchive(job.argument.slice(), base, progress);
            const mod = manager.findMod(mod_id).?; // proven: just installed
            try outcome.summary.appendFmt("Installed {s} ({d} files).", .{ mod.shownName(), mod.diffs.items.len });
        },
        .reload => {
            // the records first (system_manifest.json, each manifest.json), as they are on disk now
            const env = self.env orelse return error.InvalidModsFolder;
            var reloaded = try ModManager.load(self.gpa, env.fs, env.app_dir);
            errdefer reloaded.deinit();
            manager.deinit();
            self.manager = reloaded;
            // then every mod's files (code mods need no game)
            const base: ?*VanillaBase = if (job.game_path.length() > 0) self.openVanilla(job.game_path.slice(), progress) catch null else null;
            try manager.reloadModFilesFromDisk(base, progress);
            try outcome.summary.appendFmt("Reloaded {d} mods from disk.", .{manager.mods.items.len});
        },
        .uninstall => {
            const mod = manager.findMod(job.argument.slice()) orelse return error.ModNotInstalled;
            try outcome.summary.appendFmt("{s} {s}.", .{ if (mod.isSeed()) "Removed" else "Uninstalled", mod.shownName() });
            try manager.uninstallMod(job.argument.slice());
        },
        .adopt_seed => {
            const base = try self.openVanilla(job.game_path.slice(), progress);
            const seed_folder = job.argument.slice();
            const seed_id = try manager.registerSeed(engine.saves.seedName(engine.fs.basename(seed_folder)), seed_folder, base, progress);
            const seed = manager.findMod(seed_id).?; // proven: just registered
            try outcome.summary.appendFmt("Added the seed {s} to the Mod Manager ({d} files).", .{ seed.shownName(), seed.diffs.items.len });
        },
        .deploy => {
            // the game is only needed to merge; without one the files that need no merge are still deployed
            const base: ?*VanillaBase = if (job.game_path.length() > 0) self.openVanilla(job.game_path.slice(), progress) catch null else null;
            const env = self.env orelse return error.InvalidModsFolder;
            // HSML code mods go into the port's own folder (PC build) or the emulator's mods folder (Switch build)
            var port_arena_state = std.heap.ArenaAllocator.init(self.gpa);
            defer port_arena_state.deinit();
            const code_targets = try mod_manager.manager.codeTargetsFor(port_arena_state.allocator(), env, job.mods_folder.slice());
            const report = try manager.deployMergedModAssets(job.mods_folder.slice(), code_targets, base, progress);
            // a Longshot Nightly profile loads only mod folders with a mod.toml (older builds: mod.json)
            const manifests_written = mod_manager.manager.writeLongshotModManifests(self.gpa, env, job.mods_folder.slice(), try manager.deployedFolderNames(port_arena_state.allocator())) catch |err| {
                return progress.fail(err, "The mods were put into the game, but Longshot's mod.toml couldn't be written next to them ({s}).", .{@errorName(err)});
            };
            if (manifests_written > 0) progress.log("Mod Manager: wrote mod.toml for {d} mod folders and switched them on (Longshot Nightly needs one in each).", .{manifests_written});
            try outcome.summary.appendFmt("Mods put into the game: {d} copied, {d} merged ({d} from the cache), {d} unchanged, {d} removed.", .{
                report.files_copied + report.code_files_copied, report.files_merged, report.merged_from_cache, report.files_unchanged, report.files_removed,
            });
            if (report.code_mods_without_port) try outcome.summary.append(" The PC version of HSML runs only in Longshot and Triforce: for an emulator, install the Switch zips.");
            if (report.switch_mods_without_emulator) try outcome.summary.append(" The Switch version of HSML runs only in an emulator: for Longshot or Triforce, install the Windows or Linux zips.");
            if (report.hsml_missing) try outcome.summary.append(" HSML itself isn't in the game yet: install HSML's own zip too, or the code mods won't load.");
            if (report.module_slot_clash) try outcome.summary.append(" Two Switch code mods use the same exefs slot, so one won't load (the log says which).");
            if (report.code_files_left_alone > 0) try outcome.summary.appendFmt(" {d} HSML files were left alone: other files are in their place in the game's folder.", .{report.code_files_left_alone});
        },
    }
}

/// The game, opened once and kept for the next jobs (opened again when another game is chosen).
fn openVanilla(self: *ModManagerTab, game_path: []const u8, progress: *engine.Progress) !*VanillaBase {
    if (self.vanilla) |base| {
        if (std.mem.eql(u8, self.vanilla_game_path.slice(), game_path)) return base;
        base.deinit();
        self.vanilla = null;
    }
    const base = try VanillaBase.open(self.gpa, engine.fs.Fs.init(self.io), game_path, progress);
    self.vanilla = base;
    self.vanilla_game_path.clear();
    try self.vanilla_game_path.append(game_path);
    return base;
}

fn drainMailboxLines(self: *ModManagerTab, app: *App) void {
    self.mailbox_lock.lockUncancelable(self.io);
    defer self.mailbox_lock.unlock(self.io);
    for (self.mailbox_lines.items) |*line| {
        app.write(line.slice());
        line.deinit();
    }
    self.mailbox_lines.clearRetainingCapacity();
}

/// When the job is done: its outcome shown, the worker joined, and the next step (the resolver or a deploy).
fn takeOutcomeIfDone(self: *ModManagerTab, app: *App) bool {
    const outcome = blk: {
        self.mailbox_lock.lockUncancelable(self.io);
        defer self.mailbox_lock.unlock(self.io);
        const taken = self.mailbox_outcome orelse return false;
        self.mailbox_outcome = null;
        break :blk taken;
    };
    if (self.worker) |thread| thread.join();
    self.worker = null;
    self.job_running = false;
    self.collectOutcome(.{ .app = app, .outcome = outcome });
    return true;
}

/// Shows a job's outcome (null app: the window is closing; only freed).
fn collectOutcome(self: *ModManagerTab, collected: ?struct { app: *App, outcome: JobOutcome }) void {
    const taken = collected orelse {
        if (self.mailbox_outcome) |*left| {
            left.failure_detail.deinit();
            left.summary.deinit();
            self.mailbox_outcome = null;
        }
        return;
    };
    var outcome = taken.outcome;
    defer outcome.failure_detail.deinit();
    defer outcome.summary.deinit();
    const app = taken.app;
    self.rebuildRows();
    if (outcome.needs_file_choice) {
        self.deploy_after_job = false;
        self.showAll(app);
        app.writeFmt("Mod Manager: {s}", .{outcome.failure_detail.slice()});
        return self.openInstallChooser(app);
    }
    if (outcome.failure) |context| {
        self.deploy_after_job = false;
        self.setStatus(outcome.failure_title);
        self.showAll(app);
        app.writeFmt("Mod Manager: {s}", .{outcome.failure_title});
        app.reportError(outcome.failure_title, context.withDetail(outcome.failure_detail.slice()));
        return;
    }
    self.setStatus(outcome.summary.slice());
    app.writeFmt("Mod Manager: {s}", .{outcome.summary.slice()});
    self.showAll(app);
    if (self.deploy_after_job) {
        self.deploy_after_job = false;
        self.afterModelChange(app);
    } else if (outcome.kind == .reload and self.unresolvedCount() > 0) {
        self.openResolver(app);
    }
}

// ------------------------------------------------------------------------------------------------------- view

fn clearRows(self: *ModManagerTab) void {
    for (self.mod_rows.items) |*row| row.deinit();
    self.mod_rows.clearRetainingCapacity();
    for (self.conflict_rows.items) |*row| row.deinit();
    self.conflict_rows.clearRetainingCapacity();
}

/// Copies what the view shows out of the manager (on the UI thread, while no job runs).
fn rebuildRows(self: *ModManagerTab) void {
    self.clearRows();
    self.rows_dirty = true;
    const manager = if (self.manager) |*manager| manager else return;
    self.rebuildRowsFrom(manager) catch {
        self.clearRows();
        self.setStatus("Out of memory while listing the mods.");
    };
}

fn rebuildRowsFrom(self: *ModManagerTab, manager: *ModManager) Allocator.Error!void {
    for (manager.mods.items) |*mod| {
        const file_count = mod.diffs.items.len;
        const kind_text = switch (mod.kind) {
            .seed => "Seed   \u{00B7}   ",
            .code => if (mod_manager.manager.codeTargetOf(mod) == .switch_emulator) "HSML code mod (Switch)   \u{00B7}   " else "HSML code mod   \u{00B7}   ",
            .archive => "",
        };
        var info = try String.fmt(self.gpa, "{s}{d} {s}", .{ kind_text, file_count, if (file_count == 1) "file" else "files" });
        errdefer info.deinit();
        if (mod.state == .has_unresolved_conflict) try info.append("   \u{00B7}   \u{26A0} conflict to resolve");
        var mod_id = try String.from(self.gpa, mod.idText());
        errdefer mod_id.deinit();
        var display_name = try String.from(self.gpa, mod.shownName());
        errdefer display_name.deinit();
        try self.mod_rows.append(self.gpa, .{ .mod_id = mod_id, .display_name = display_name, .info = info, .state = mod.state, .is_seed = mod.isSeed() });
    }
    self.shared_file_count = try manager.countFilesSharedByMods();
    const conflicts = try manager.evaluateFileMutationConflicts(self.gpa);
    defer self.gpa.free(conflicts);
    for (conflicts) |conflict| {
        // the first of a conflict is the higher one in the list (the list is highest priority first)
        const incoming = manager.findMod(conflict.first_mod_id).?; // proven: ids come from the list
        const existing = manager.findMod(conflict.second_mod_id).?;
        var row = ConflictRow{
            .relative_path = try String.from(self.gpa, conflict.relative_path),
            .existing_mod_id = try String.from(self.gpa, existing.idText()),
            .existing_name = try String.from(self.gpa, existing.shownName()),
            .incoming_mod_id = try String.from(self.gpa, incoming.idText()),
            .incoming_name = try String.from(self.gpa, incoming.shownName()),
            .existing_is_seed = existing.isSeed(),
            .incoming_is_seed = incoming.isSeed(),
            .reason = conflict.reason,
            .winner_name = null,
        };
        errdefer row.deinit();
        if (conflict.chosen_winner_id) |winner_id| {
            row.winner_name = try String.from(self.gpa, (manager.findMod(winner_id) orelse incoming).shownName());
        }
        try self.conflict_rows.append(self.gpa, row);
    }
}

/// Writes the model into the page (the mod rows themselves on the next timer tick: `remakeRowWidgets`).
fn showAll(self: *ModManagerTab, app: *App) void {
    self.rows_dirty = true;
    self.conflict_list.clearItems();
    for (self.conflict_rows.items) |*row| _ = self.conflict_list.addItem(conflictRowText(app, row));
    if (self.conflict_rows.items.len > 0) {
        self.conflict_list.setSelected(0);
        self.showConflictDetail(app, 0, self.conflict_detail);
    } else {
        self.conflict_detail.setText("");
    }

    const mods_folder = std.mem.trim(u8, app.out_in.getText(), " \t");
    self.target_label.setText(if (mods_folder.len > 0) app.fmtZ("Mods go to: {s}", .{mods_folder}) else "Choose the output folder on the General Settings tab: your mods go to that game.");

    const unresolved = self.unresolvedCount();
    const summary = if (self.mod_rows.items.len == 0)
        "No mods installed yet."
    else if (unresolved > 0)
        app.fmtZ("{d} {s} shared by your switched-on mods; {d} {s} you to choose which mod wins.", .{ self.shared_file_count, if (self.shared_file_count == 1) "file is" else "files are", unresolved, if (unresolved == 1) "needs" else "need" })
    else if (self.shared_file_count > 0)
        app.fmtZ("{d} {s} shared by your switched-on mods: merged into one, or settled by your choices.", .{ self.shared_file_count, if (self.shared_file_count == 1) "file is" else "files are" })
    else
        "No file is changed by more than one switched-on mod.";
    self.status_label.setText(if (self.status.length() > 0) app.fmtZ("{s}\n{s}", .{ self.status.slice(), summary }) else app.z(summary));
    for (self.action_buttons) |button| button.setEnabled(!self.job_running and self.manager != null);
}

/// Makes the mod rows again from mod_row.xml (from the timer only: never inside a row's own callback).
fn remakeRowWidgets(self: *ModManagerTab, app: *App) void {
    self.rows_dirty = false;
    // the same mods in the same order: the rows are updated in place. Why: a row made anew under a mouse that hasn't
    // moved doesn't know it is hovered, so the player's next click there (ticking the box again) was missed.
    if (self.rowsShowSameMods()) {
        self.updateRowWidgetsInPlace(app);
        return;
    }
    self.mod_rows_box.clearChildren();
    self.forgetRowWidgets();
    self.no_mods_label.setVisibility(if (self.mod_rows.items.len == 0) .visible else .collapsed);
    for (self.mod_rows.items, 0..) |*mod_row, row_index| {
        const widgets = makeRowWidgets(app, mod_row, row_index) catch {
            self.setStatus("A row of the mod list couldn't be made (src/ui/pages/mod_row.xml).");
            break;
        };
        _ = self.mod_rows_box.addChild(widgets.row.widget());
        self.row_widgets.append(self.gpa, widgets) catch {
            var dropped = widgets;
            dropped.mod_id.deinit();
            break;
        };
    }
    self.showRowHighlights();
}

/// True when the rows on screen were made for exactly the mods of `mod_rows`, in the same order.
fn rowsShowSameMods(self: *const ModManagerTab) bool {
    if (self.row_widgets.items.len != self.mod_rows.items.len or self.row_widgets.items.len == 0) return false;
    for (self.row_widgets.items, self.mod_rows.items) |*widgets, *mod_row| {
        if (!std.mem.eql(u8, widgets.mod_id.slice(), mod_row.mod_id.slice())) return false;
    }
    return true;
}

/// Writes each mod's name, on/off state and info into its existing row.
fn updateRowWidgetsInPlace(self: *ModManagerTab, app: *App) void {
    self.updating_rows_in_place = true;
    defer self.updating_rows_in_place = false;
    for (self.row_widgets.items, self.mod_rows.items) |*widgets, *mod_row| {
        widgets.checkbox.setText(app.z(mod_row.display_name.slice()));
        const switched_on = mod_row.state != .disabled;
        if (widgets.checkbox.isChecked() != switched_on) widgets.checkbox.setChecked(switched_on);
        widgets.info.setText(app.z(mod_row.info.slice()));
        // the colour the row was made with: red for a conflict, else the muted text of mod_row.xml's Class="Muted"
        widgets.info.setColor(if (mod_row.state == .has_unresolved_conflict) themes.codeColors().danger else themes.codeColors().muted);
    }
    self.showRowHighlights();
}

fn forgetRowWidgets(self: *ModManagerTab) void {
    for (self.row_widgets.items) |*widgets| widgets.mod_id.deinit();
    self.row_widgets.clearRetainingCapacity();
}

const RowNotMade = error{RowNotMade};

fn makeRowWidgets(app: *App, mod_row: *const ModRow, row_index: usize) RowNotMade!RowWidgets {
    const content = r.Widget.createFromXml(row_xml) catch return error.RowNotMade;
    errdefer content.destroy();
    const row = content.as(r.Border) orelse return error.RowNotMade;
    const checkbox = (content.find("mm_row_check") orelse return error.RowNotMade).as(r.Checkbox) orelse return error.RowNotMade;
    const info = (content.find("mm_row_info") orelse return error.RowNotMade).as(r.Label) orelse return error.RowNotMade;
    checkbox.setText(app.z(mod_row.display_name.slice()));
    // checked before the callback is set, so making the row reports nothing
    checkbox.setChecked(mod_row.state != .disabled);
    info.setText(app.z(mod_row.info.slice()));
    if (mod_row.state == .has_unresolved_conflict) info.setColor(themes.codeColors().danger);
    // the row's index rides along with its widgets (+1: a null handle means none)
    const handle: ?*anyopaque = @ptrFromInt(row_index + 1);
    content.setUserHandle(handle);
    checkbox.widget().setUserHandle(handle);
    checkbox.setChangedCallback(app, onRowCheckboxChanged);
    content.setEventCallback(app, onRowEvent);
    if (content.find("mm_row_grip")) |grip| grip.setCursor(.resize_v);
    for (row_button_names) |button_name| {
        if (content.find(button_name)) |button| button.setUserHandle(handle);
    }
    for (row_icon_names, app.mod_manager_tab.row_icon_textures) |icon_name, texture| {
        const icon = (content.find(icon_name) orelse continue).as(r.Image) orelse continue;
        if (texture) |icon_texture| icon.setTexture(icon_texture);
        icon.widget().setSize(row_icon_size, row_icon_size);
    }
    return RowWidgets{ .row = row, .checkbox = checkbox, .info = info, .mod_id = String.from(app.gpa, mod_row.mod_id.slice()) catch return error.RowNotMade };
}

fn rowIndexOfWidget(widget: r.Widget) ?usize {
    const handle = widget.getUserHandle() orelse return null;
    return @intFromPtr(handle) - 1;
}

/// The selected row's background (no drag shown).
fn showRowHighlights(self: *ModManagerTab) void {
    for (self.row_widgets.items, 0..) |widgets, row_index| {
        widgets.row.setOutline(0, no_row_background);
        const is_selected = row_index < self.mod_rows.items.len and std.mem.eql(u8, self.mod_rows.items[row_index].mod_id.slice(), self.selected_mod_id.slice());
        widgets.row.setBackground(if (is_selected) selected_row_background else no_row_background);
    }
}

fn conflictRowText(app: *App, row: *const ConflictRow) [:0]const u8 {
    const why = switch (row.reason) {
        .overlapping_ranges => "same bytes changed",
        .whole_file_replaced => "one replaces the whole file",
        .same_new_asset => "both add this file",
    };
    if (row.winner_name) |*winner| return app.fmtZ("{s}   \u{00B7}   {s} / {s} ({s})   \u{2192}   {s} wins", .{ row.relative_path.slice(), row.existing_name.slice(), row.incoming_name.slice(), why, winner.slice() });
    return app.fmtZ("{s}   \u{00B7}   {s} / {s} ({s})   \u{2192}   choose which wins", .{ row.relative_path.slice(), row.existing_name.slice(), row.incoming_name.slice(), why });
}

/// Shows conflict `row_index` down to the bytes in `view` (made the first time and kept with the row). Reads the
/// mods' files and the game's, so it waits while a job has the manager.
fn showConflictDetail(self: *ModManagerTab, app: *App, row_index: i32, view: r.TextEditor) void {
    if (row_index < 0 or row_index >= self.conflict_rows.items.len) return view.setText("");
    const row = &self.conflict_rows.items[@intCast(row_index)];
    if (row.byte_detail == null) {
        if (self.job_running) return view.setText("The Mod Manager is working; select the file again in a moment to see its bytes.");
        row.byte_detail = self.describeConflictRow(app, row) catch |err| String.fmt(self.gpa, "{s}\nIts bytes couldn't be read ({s}).", .{ row.relative_path.slice(), @errorName(err) }) catch return;
    }
    view.setText(app.z(row.byte_detail.?.slice()));
}

fn describeConflictRow(self: *ModManagerTab, app: *App, row: *const ConflictRow) !String {
    const manager = if (self.manager) |*manager| manager else return error.ModNotInstalled;
    // the game: for .zs files (its dictionaries) and its own bytes; without one, only the offsets are listed
    const game_path = engine.gamefiles.cleanPath(app.frameAllocator(), app.romfs_in.getText()) catch "";
    var progress = engine.Progress.silent();
    const base: ?*VanillaBase = if (game_path.len > 0) self.openVanilla(game_path, &progress) catch null else null;
    return manager.describeConflictBytes(self.gpa, base, .{
        .relative_path = row.relative_path.slice(),
        .first_mod_id = row.existing_mod_id.slice(),
        .second_mod_id = row.incoming_mod_id.slice(),
        .reason = row.reason,
        .chosen_winner_id = null,
    });
}

fn conflictRowColor(app: *App, _: r.ListView, row_index: i32) ?r.Color {
    const self = &app.mod_manager_tab;
    if (row_index < 0 or row_index >= self.conflict_rows.items.len) return null;
    return if (self.conflict_rows.items[@intCast(row_index)].winner_name == null) themes.codeColors().danger else themes.codeColors().success;
}

// ------------------------------------------------------------------------------------------ seeds, menu, rename

/// Ticking a seed is Play This Seed (the only seed on, its saves switched to); unticking it switches it off the way
/// the generator does: renamed "_<seed>" in a Longshot or Triforce mods folder, moved to the off folder for an
/// emulator. Then the seeds' folders are followed and the mods deployed again.
fn switchSeed(self: *ModManagerTab, app: *App, seed_id: []const u8, switch_on: bool) void {
    const manager = if (self.manager) |*manager| manager else return;
    const seed = manager.findMod(seed_id) orelse return;
    self.seed_refresh_wanted = true;
    self.rows_dirty = true;
    if (switch_on) return app.playSeedNamed(seed.seed_name.slice());
    var arena_state = std.heap.ArenaAllocator.init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fs = app.env.fs;
    const mods_folder = std.mem.trim(u8, app.out_in.getText(), " \t");
    const target = (engine.saves.targetFor(arena, &app.env, mods_folder) catch null) orelse
        return self.reportFailure(app, "The seed couldn't be switched off", error.FileNotFound, "The output folder isn't a Longshot, Triforce or emulator mods folder.");
    if (seed.linked_folder.length() == 0 or !fs.isDir(seed.linked_folder.slice())) return;
    const switched_off_folder = (if (target.kind == .emulator)
        engine.fs.join(arena, &.{ target.off, seed.seed_name.slice() })
    else
        std.fmt.allocPrint(arena, "{s}{c}_{s}", .{ target.mods, std.fs.path.sep, seed.seed_name.slice() })) catch return;
    if (fs.exists(switched_off_folder)) return self.reportFailure(app, "The seed couldn't be switched off", error.PathAlreadyExists, app.fmtZ("{s} is there already.", .{switched_off_folder}));
    fs.makePath(engine.fs.dirname(switched_off_folder)) catch {};
    fs.rename(seed.linked_folder.slice(), switched_off_folder) catch |err| return self.reportFailure(app, "The seed couldn't be switched off", err, "Close the game first: while it runs it keeps the seed's files open.");
    app.writeFmt("Mod Manager: switched off the seed {s}.", .{seed.shownName()});
}

/// Gives every seed in the list its folder and on/off state as the output folder has them now (seeds made, played,
/// switched or deleted elsewhere), and deploys again when that changed anything.
fn followSeedFolders(self: *ModManagerTab, app: *App) void {
    self.seed_refresh_wanted = false;
    const manager = if (self.manager) |*manager| manager else return;
    var arena_state = std.heap.ArenaAllocator.init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const mods_folder = std.mem.trim(u8, app.out_in.getText(), " \t");
    const target = (engine.saves.targetFor(arena, &app.env, mods_folder) catch null) orelse return;
    const found_seeds = engine.saves.seeds(arena, &app.env, target) catch return;
    // a switched-on seed the list doesn't have yet (made by `goggles_cli test` or `generate`, or before the Mod
    // Manager existed) joins it, as a seed Generate Mod makes does: its conflicts with the other mods can then be
    // resolved. Switched-off seeds stay out, so a pile of old seeds doesn't fill the list.
    for (found_seeds) |found| {
        if (!found.on) continue;
        const seed_id = mod_manager.manager.seedIdFor(arena, found.name) catch continue;
        if (manager.findMod(seed_id.slice()) != null) continue;
        var already_pending = false;
        for (self.pending_seed_folders.items) |*pending| already_pending = already_pending or engine.fs.samePath(pending.slice(), found.folder);
        if (already_pending) continue;
        app.writeFmt("Mod Manager: adding the seed {s} found in the mods folder.", .{found.name});
        update(app, .{ .new_seed_made = found.folder });
    }
    var has_seed = false;
    for (manager.mods.items) |*mod| has_seed = has_seed or mod.isSeed();
    if (!has_seed) return;
    const locations = arena.alloc(mod_manager.manager.ModManager.SeedLocation, found_seeds.len) catch return;
    for (found_seeds, locations) |found, *location| location.* = .{ .seed_name = found.name, .folder = found.folder, .is_switched_on = found.on };
    // what the seeds were, to tell whether anything changed
    var before: std.ArrayList(u8) = .empty;
    for (manager.mods.items) |*mod| {
        if (!mod.isSeed()) continue;
        before.print(arena, "{s}|{s}|{s};", .{ mod.idText(), @tagName(mod.state), mod.linked_folder.slice() }) catch return;
    }
    manager.updateSeedLocations(locations) catch |err| return self.reportFailure(app, "The seeds couldn't be followed", err, "system_manifest.json couldn't be written.");
    var after: std.ArrayList(u8) = .empty;
    for (manager.mods.items) |*mod| {
        if (!mod.isSeed()) continue;
        after.print(arena, "{s}|{s}|{s};", .{ mod.idText(), @tagName(mod.state), mod.linked_folder.slice() }) catch return;
    }
    if (std.mem.eql(u8, before.items, after.items)) {
        self.rows_dirty = true;
        return;
    }
    self.afterModelChange(app);
}

/// The rows' right-click menu, made once: Rename, Move Up, Move Down, Delete. Its items fire the tab's actions
/// (mm.menu.*), which act on the selected row (the right click selects it first).
fn makeRowMenu(self: *ModManagerTab) void {
    const menu = r.Menu.create();
    const items = [_]struct { text: [:0]const u8, action: [:0]const u8 }{
        .{ .text = "Rename...", .action = "mm.menu.rename" },
        .{ .text = "Move Up", .action = "mm.menu.move_up" },
        .{ .text = "Move Down", .action = "mm.menu.move_down" },
    };
    for (items) |item| {
        const menu_item = menu.addItem(item.text) orelse continue;
        menu_item.widget().setAction(item.action);
    }
    _ = menu.addSeparator();
    if (menu.addItem("Delete")) |delete_item| {
        delete_item.widget().setAction("mm.menu.delete");
        self.row_menu_delete_item = delete_item;
    }
    self.row_menu = menu;
}

/// The Rename box for the selected mod, its field holding the name shown now.
fn openRenameBox(self: *ModManagerTab, app: *App) void {
    const manager = if (self.manager) |*manager| manager else return;
    const mod = manager.findMod(self.selected_mod_id.slice()) orelse return;
    const content = r.Widget.createFromXml(rename_xml) catch return self.reportFailure(app, "The Rename box couldn't be opened", error.RenameBoxNotMade, "src/ui/pages/mod_rename.xml couldn't be loaded.");
    const input = (content.find("mm_rename_input") orelse return content.destroy()).as(r.TextInput) orelse return content.destroy();
    if (content.find("mm_rename_title")) |title_widget| {
        if (title_widget.as(r.Label)) |title| title.setText(app.fmtZ("Rename {s}", .{if (mod.isSeed()) "seed" else "mod"}));
    }
    input.setText(app.z(mod.shownName()));
    input.setPlaceholder(app.z(mod.display_name.slice()));
    self.rename_mod_id.clear();
    self.rename_mod_id.append(mod.idText()) catch return content.destroy();
    self.rename_input = input;
    r.dialogOpen(app.window, content, app, onRenameBoxClosed);
    input.widget().focus();
}

fn closeRenameBox(self: *ModManagerTab) void {
    const input = self.rename_input orelse return;
    self.rename_input = null;
    r.dialogClose(input.widget(), 0);
}

fn onRenameBoxClosed(app: *App, _: r.Widget, _: i32) void {
    app.mod_manager_tab.rename_input = null;
}

fn onMenuRename(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .rename_requested);
}

fn onRenameOk(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    const input = app.mod_manager_tab.rename_input orelse return;
    update(app, .{ .rename_confirmed = input.getText() });
}

fn onRenameCancel(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    app.mod_manager_tab.closeRenameBox();
}

// ------------------------------------------------------------------------------------- the install chooser

/// Opens the install chooser on the archive the last install read.
fn openInstallChooser(self: *ModManagerTab, app: *App) void {
    if (self.install_chooser != null) return;
    const chooser = ModInstallChooser.create(self.gpa, self.io, self.install_archive_path.slice(), self.vanilla) catch |err| {
        return self.reportFailure(app, "The mod's files couldn't be listed", err, "The archive couldn't be read again to choose its files.");
    };
    self.install_chooser = chooser;
    chooser.open(app, onChooserClosed) catch |err| {
        self.install_chooser = null;
        chooser.destroy();
        return self.reportFailure(app, "The install chooser couldn't be opened", err, "src/ui/pages/mod_install_chooser.xml couldn't be loaded.");
    };
    self.setStatus("Choose the mod's files: it isn't packed the usual way.");
}

/// The chooser closed (Install, Cancel or the window's close): its widgets are gone, and so is its model.
fn onChooserClosed(app: *App, _: r.Widget, _: i32) void {
    const self = &app.mod_manager_tab;
    const chooser = self.install_chooser orelse return;
    self.install_chooser = null;
    chooser.forgetWidgets();
    chooser.destroy();
}

fn onChooserInstall(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .install_choice_confirmed);
}

fn onChooserCancel(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    const chooser = app.mod_manager_tab.install_chooser orelse return;
    chooser.close();
    app.mod_manager_tab.setStatus("Install cancelled.");
}

// -------------------------------------------------------------------------------------------- the resolver

/// Opens the resolver (once) with the unresolved conflicts; nothing happens when there are none.
fn openResolver(self: *ModManagerTab, app: *App) void {
    if (self.resolver_list != null) return self.refreshResolver(app);
    if (self.unresolvedCount() == 0) {
        app.write("Mod Manager: no conflicts to resolve.");
        return;
    }
    const content = r.Widget.createFromXml(resolver_xml) catch return self.reportFailure(app, "The conflict resolver couldn't be opened", error.ResolverNotMade, "src/ui/pages/mod_conflict_resolver.xml couldn't be loaded.");
    const list_widget = content.find(resolver_list_name) orelse return content.destroy();
    const detail_widget = content.find(resolver_detail_name) orelse return content.destroy();
    const list = list_widget.as(r.ListView) orelse return content.destroy();
    const detail = detail_widget.as(r.TextEditor) orelse return content.destroy();
    self.resolver_list = list;
    self.resolver_detail = detail;
    detail.setReadOnly(true);
    detail.setWordWrap(false);
    list.setSelectionChangedCallback(app, onResolverSelected);
    if (content.find("mm_resolver_description")) |description_widget| {
        if (description_widget.as(r.Label)) |description| {
            description.setText(if (self.generation_waiting)
                "Generate Mod is waiting: these mods change the same part of a file. For each, choose which one wins (the other's change to that part is left out), then press Generate Mod again."
            else
                "The following mods modify the same part of a file. For each, choose which one wins: the other's change to that part is left out. Until then your mods aren't put into the game.");
        }
    }
    self.refreshResolver(app);
    r.dialogOpen(app.window, content, app, onResolverClosed);
}

/// The resolver's rows: the unresolved conflicts (the first one selected, its bytes shown).
fn refreshResolver(self: *ModManagerTab, app: *App) void {
    const list = self.resolver_list orelse return;
    list.clearItems();
    self.resolver_rows.clearRetainingCapacity();
    for (self.conflict_rows.items, 0..) |*row, row_index| {
        if (row.winner_name != null) continue;
        self.resolver_rows.append(self.gpa, row_index) catch return;
        _ = list.addItem(app.fmtZ("{s}    \u{00B7}    existing: {s}    \u{00B7}    new: {s}", .{ row.relative_path.slice(), row.existing_name.slice(), row.incoming_name.slice() }));
    }
    if (self.resolver_rows.items.len > 0) {
        list.setSelected(0);
        if (self.resolver_detail) |detail| self.showConflictDetail(app, @intCast(self.resolver_rows.items[0]), detail);
    }
    self.showResolverButtonNames(app, if (self.resolver_rows.items.len > 0) 0 else -1);
}

/// The resolver's buttons in the window (mod_conflict_resolver.xml), in `resolver_button_names`' order.
const resolver_button_names = [_][:0]const u8{ "btn_resolve_prioritize_existing", "btn_resolve_prioritize_incoming", "mm_resolve_all_existing", "mm_resolve_all_incoming" };

/// The name a resolver button gives a mod: "Randomizer" for a seed it made, else the mod's name.
fn buttonNameOf(name: *const String, is_seed: bool) []const u8 {
    return if (is_seed) "Randomizer" else name.slice();
}

/// Names the resolver's buttons after the mods: "Prioritize <mod>" for the selected file (`resolver_row`), and
/// "Prioritize <mod> for All" when every file in the list is between the same two mods ("Older Mods" / "Newer Mods"
/// when they aren't). The texts are kept in `resolver_button_texts` (a Raven button can't be read back).
fn showResolverButtonNames(self: *ModManagerTab, app: *App, resolver_row: i32) void {
    const list = self.resolver_list orelse return;
    var dialog_root: r.Widget = list.widget();
    while (dialog_root.getParent()) |parent| dialog_root = parent;
    var texts: [resolver_button_names.len]String = undefined;
    for (&texts) |*text| text.* = String.init(self.gpa);
    defer for (&texts) |*text| text.deinit();

    if (resolver_row >= 0 and resolver_row < self.resolver_rows.items.len) {
        const row = &self.conflict_rows.items[self.resolver_rows.items[@intCast(resolver_row)]];
        texts[0].appendFmt("Prioritize {s}", .{buttonNameOf(&row.existing_name, row.existing_is_seed)}) catch {};
        texts[1].appendFmt("Prioritize {s}", .{buttonNameOf(&row.incoming_name, row.incoming_is_seed)}) catch {};
    } else {
        texts[0].append("Prioritize Existing Mod") catch {};
        texts[1].append("Prioritize New Mod") catch {};
    }
    // the same two mods in every file left: the "for All" buttons name them
    var first_row: ?*const ConflictRow = null;
    var same_mods_everywhere = self.resolver_rows.items.len > 0;
    for (self.resolver_rows.items) |row_index| {
        const row = &self.conflict_rows.items[row_index];
        const first = first_row orelse {
            first_row = row;
            continue;
        };
        if (!std.mem.eql(u8, row.existing_mod_id.slice(), first.existing_mod_id.slice()) or !std.mem.eql(u8, row.incoming_mod_id.slice(), first.incoming_mod_id.slice())) same_mods_everywhere = false;
    }
    if (same_mods_everywhere) {
        const row = first_row.?; // proven: at least one row when the same mods are everywhere
        texts[2].appendFmt("Prioritize {s} for All", .{buttonNameOf(&row.existing_name, row.existing_is_seed)}) catch {};
        texts[3].appendFmt("Prioritize {s} for All", .{buttonNameOf(&row.incoming_name, row.incoming_is_seed)}) catch {};
    } else {
        texts[2].append("Prioritize Older Mods for All") catch {};
        texts[3].append("Prioritize Newer Mods for All") catch {};
    }
    for (resolver_button_names, &texts, &self.resolver_button_texts) |button_name, *text, *kept| {
        kept.clear();
        kept.append(text.slice()) catch {};
        const button = (dialog_root.find(button_name) orelse continue).as(r.Button) orelse continue;
        button.setText(app.fmtZ("  {s}  ", .{text.slice()}));
    }
}

/// The text the resolver's button `button_name` shows now ("" when the resolver isn't open): for the UI tests.
pub fn resolverButtonText(self: *const ModManagerTab, button_name: []const u8) []const u8 {
    if (self.resolver_list == null) return "";
    for (resolver_button_names, &self.resolver_button_texts) |name, *text| {
        if (std.mem.eql(u8, name, button_name)) return text.slice();
    }
    return "";
}

fn closeResolver(self: *ModManagerTab) void {
    const list = self.resolver_list orelse return;
    self.resolver_list = null;
    self.resolver_detail = null;
    r.dialogClose(list.widget(), 0);
}

fn onResolverClosed(app: *App, _: r.Widget, _: i32) void {
    app.mod_manager_tab.resolver_list = null;
    app.mod_manager_tab.resolver_detail = null;
}

fn selectedResolverRow(self: *ModManagerTab) i32 {
    const list = self.resolver_list orelse return -1;
    return list.getSelected();
}

// ------------------------------------------------------------------------------------------- widget events

fn chooseArchive(app: *App) ?[]const u8 {
    const filters = [_]r.FileFilter{
        .{ .name = "Mod archive (*.zip)", .patterns = "*.zip" },
        .{ .name = "All files", .patterns = "*" },
    };
    const path = r.fileDialogOpen(.{
        .parent = app.window,
        .title = "Choose a mod's .zip to install",
        .filters = &filters,
    }) orelse return null;
    return if (path.len == 0) null else path;
}

/// A row's mouse: a press selects it and may start a drag, a move drags, a release drops.
fn onRowEvent(app: *App, widget: r.Widget, event: r.Event) bool {
    const self = &app.mod_manager_tab;
    switch (event.type) {
        .mouse_down => {
            if (event.button == .right) {
                const menu_row = rowIndexOfWidget(widget) orelse return false;
                update(app, .{ .row_menu_requested = .{ .row = menu_row, .x = event.x, .y = event.y } });
                return true;
            }
            if (event.button != .left) return false;
            const row_index = rowIndexOfWidget(widget) orelse return false;
            update(app, .{ .mod_row_selected = row_index });
            if (!self.job_running) self.drag = .{ .source_row = row_index, .start_y = event.y, .target_position = row_index };
            return true;
        },
        .mouse_move => return self.followDrag(event.y),
        .mouse_up => {
            if (self.drag == null) return false;
            self.finishDrag(app);
            return true;
        },
        else => return false,
    }
}

fn onRowCheckboxChanged(app: *App, checkbox: r.Checkbox, checked: bool) void {
    // a box set from the model (updateRowWidgetsInPlace) isn't the player's click
    if (app.mod_manager_tab.updating_rows_in_place) return;
    const row_index = rowIndexOfWidget(checkbox.widget()) orelse return;
    update(app, .{ .mod_switched = .{ .row = row_index, .switched_on = checked } });
}

fn onConflictSelected(app: *App, _: r.ListView, row_index: i32) void {
    update(app, .{ .conflict_row_selected = row_index });
}

fn onResolverSelected(app: *App, _: r.ListView, row_index: i32) void {
    update(app, .{ .resolver_row_selected = row_index });
}

fn onInstall(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .install_requested);
}

fn onReload(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    // the seeds' folders are followed again too, once the reload is done
    app.mod_manager_tab.seed_refresh_wanted = true;
    update(app, .reload_requested);
}

/// A row's own button (mm.row.up / mm.row.down / mm.row.delete): its row is selected, then moved or uninstalled.
fn onRowButton(app: *App, sender: ?r.Widget, action: [:0]const u8) void {
    const row_index = rowIndexOfWidget(sender orelse return) orelse return;
    update(app, .{ .mod_row_selected = row_index });
    if (std.mem.endsWith(u8, action, ".up")) {
        update(app, .{ .move_requested = .up });
    } else if (std.mem.endsWith(u8, action, ".down")) {
        update(app, .{ .move_requested = .down });
    } else {
        update(app, .uninstall_requested);
    }
}

fn onMoveUp(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .{ .move_requested = .up });
}

fn onMoveDown(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .{ .move_requested = .down });
}

fn onUninstall(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .uninstall_requested);
}

fn onApply(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .deploy_requested);
}

fn onOpenResolver(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .resolver_requested);
}

fn onResolveExisting(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .{ .conflict_choice_made = .{ .resolver_row = app.mod_manager_tab.selectedResolverRow(), .incoming_wins = false } });
}

fn onResolveIncoming(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .{ .conflict_choice_made = .{ .resolver_row = app.mod_manager_tab.selectedResolverRow(), .incoming_wins = true } });
}

fn onResolveAll(app: *App, _: ?r.Widget, action: [:0]const u8) void {
    update(app, .{ .all_conflicts_settled = .{ .incoming_wins = std.mem.endsWith(u8, action, "incoming") } });
}

fn onResolverClose(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    app.mod_manager_tab.closeResolver();
}
