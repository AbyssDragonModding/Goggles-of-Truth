//! The in-game overlay's model and update (AGENTS.md's ELM pattern; the view is overlay_view.cpp, in ImGui).
//!
//! It is the window's Checklist tab, running inside the game: the same checklist (core/seedchecklist.zig) of the
//! seed switched on in the game's mods folder, saved to and read from the same checklist.toml in that seed's folder.
//! - The window and the overlay stay in sync through checklist.toml: whichever changes something writes the file,
//!   and each reads it again when the other has written it (its modification time changed).
//! - Track save follows the seed's saves exactly as the window does (gamesave.SaveWatcher, applyGameSave). It never
//!   switches itself off: what can't be read or written now is tried again, and failures go to overlay_log.txt.
//! - Each check's area and placed objects come from the window's last game scan, which it writes to
//!   checklist_locations.tsv in its folder (the overlay can't scan the game itself).
//!
//! Threads: the view runs on the game's render thread, inside vkQueuePresentKHR, so it must never wait for a file.
//! A background thread (`followFilesForever`) does all reading and writing; the view and the background thread take
//! turns through `mutex`. Loading a seed's checklist happens outside the lock and is swapped in under it.

const std = @import("std");
const builtin = @import("builtin");
const String = @import("string").String;
const engine = @import("engine");
const OverlaySettings = engine.OverlaySettings;
const Allocator = std.mem.Allocator;
const seedchecklist = engine.seedchecklist;
const SeedChecklist = seedchecklist.SeedChecklist;
const overlayinstall = engine.overlayinstall;
const fsmod = engine.fs;

const OverlayModel = @This();

/// What the view can ask for (overlay_model_api.h's GogglesOverlayMessage, the same numbers).
pub const Message = union(enum) {
    toggle_check: usize,
    toggle_area: usize,
    tracker_step_up: usize,
    tracker_step_back: usize,
    collapse_all,
    expand_all,
    set_track_save: bool,
    reload,
};

/// How often the background thread looks at the files (milliseconds).
const follow_interval_ms = 250;
/// Looks (of `follow_interval_ms`) between two looks at the seed, checklist.toml, the scan's locations and the save.
const looks_per_file_check = 4;

gpa: Allocator,
io: std.Io,
env: engine.Env,
/// guards everything below while the background thread runs
mutex: std.Io.Mutex = .init,

/// the goggles_overlay folder in the game folder (overlay_config.toml, overlay_log.txt)
overlay_folder: []const u8,
/// the randomizer's folder (overlay_settings.toml, checklist_locations.tsv, the item icons)
app_folder: []const u8 = "",
/// the mods folder this game plays (its seed switched on is the one shown), "" when none is known
mods_folder: []const u8 = "",

checklist: ?SeedChecklist = null,
/// the seed line, or why there is no checklist
status_text: String,
/// the Track save line
save_status_text: String,
/// a short message shown over the game (Hardcore's Death Erases the Save), until `notice_until_nanoseconds`
notice_text: String,
/// when the notice goes (Io.Timestamp, .real); 0: none
notice_until_nanoseconds: i96 = 0,
/// checklist.toml's modification time when it was last read or written here (another change is the window's)
known_progress_mtime: ?i96 = null,
/// the checklist changed here and checklist.toml must be written
progress_unsaved: bool = false,
/// Reload was asked for
reload_wanted: bool = false,

/// each check's area and placed objects from the window's scan (null when there is no scan), in `locations_arena`
location_areas: ?seedchecklist.LocationAreas = null,
check_object_keys: ?seedchecklist.CheckObjectKeys = null,
locations_arena: std.heap.ArenaAllocator,
locations_mtime: ?i96 = null,

/// Track save: which of the game's saves were read and when they were written
save_watcher: engine.gamesave.SaveWatcher,
/// Hardcore's Death Erases the Save: the temporary save the game writes when Link dies (background thread only)
/// Hardcore: Death Erases the Save (the overlay is made as the game starts, so init gives it that time)
death_watcher: engine.hardcoresaves.DeathWatcher,
/// Track save was switched on in the view: every save is read again (the watcher is the background thread's alone)
save_watcher_reset_wanted: bool = false,
/// checklist.toml couldn't be written (said once in the log until a write works again)
progress_write_failed: bool = false,
/// checklist.toml (written by the window) couldn't be read at this modification time (said once in the log)
unreadable_progress_mtime: ?i96 = null,

settings: OverlaySettings = .{},
settings_unsaved: bool = false,
/// overlay_settings.toml's modification time when it was last read or written here (another change is the window's:
/// its Checklist tab sets the keys)
known_settings_mtime: ?i96 = null,

/// item icons by file name ("Item_Hookshot_gray.png"); null when the file isn't there. Keys and pixels in `gpa`.
icons: std.StringHashMapUnmanaged(?engine.png.DecodedPicture) = .empty,

/// texts handed to the view, made again each frame (view_begin resets it)
view_arena: std.heap.ArenaAllocator,

pub fn init(gpa: Allocator, io: std.Io, env: engine.Env, overlay_folder: []const u8) error{OutOfMemory}!OverlayModel {
    return .{
        .gpa = gpa,
        .io = io,
        .env = env,
        .overlay_folder = try gpa.dupe(u8, overlay_folder),
        .status_text = try String.from(gpa, "Goggles of Truth: looking for the seed..."),
        .save_status_text = String.init(gpa),
        .notice_text = String.init(gpa),
        .save_watcher = engine.gamesave.SaveWatcher.init(gpa),
        .locations_arena = std.heap.ArenaAllocator.init(gpa),
        .view_arena = std.heap.ArenaAllocator.init(gpa),
        .death_watcher = .{},
    };
}

// ------------------------------------------------------------------------------------------------- start up

/// Reads overlay_config.toml and the settings, and picks the mods folder this game plays. Before the thread starts.
pub fn readConfig(self: *OverlayModel) error{OutOfMemory}!void {
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const config_path = try fsmod.join(s, &.{ self.overlay_folder, overlayinstall.config_file_name });
    const config_text = self.env.fs.readAll(s, config_path) catch {
        try self.setStatus("Goggles of Truth: overlay_config.toml is missing. Press Install to game in the randomizer's Checklist tab again.", .{});
        self.log("overlay_config.toml couldn't be read in {s}", .{self.overlay_folder});
        return;
    };
    const document = engine.toml.parse(s, config_text, null) catch {
        try self.setStatus("Goggles of Truth: overlay_config.toml can't be read. Press Install to game in the randomizer again.", .{});
        return;
    };
    const top = document.table("") orelse return;
    if (top.get("app_folder")) |value| if (value == .string) {
        self.app_folder = try self.gpa.dupe(u8, value.string);
    };
    var listed: std.ArrayList([]const u8) = .empty;
    if (top.get("mods_folders")) |value| if (value == .array) {
        for (value.array) |folder| if (folder == .string) try listed.append(s, folder.string);
    };
    if (playedModsFolder(&self.env, listed.items)) |chosen| self.mods_folder = try self.gpa.dupe(u8, chosen);
    self.log("started: mods folder {s}, randomizer folder {s}", .{ self.mods_folder, self.app_folder });

    if (self.app_folder.len > 0) {
        const settings_path = try fsmod.join(s, &.{ self.app_folder, overlayinstall.settings_file_name });
        if (self.env.fs.readAll(s, settings_path)) |settings_text| {
            self.settings = OverlaySettings.fromText(s, settings_text);
        } else |_| {}
        self.known_settings_mtime = self.env.fs.mtime(settings_path);
    }
}

/// Which of the installed mods folders this game plays: the one the Longshot launcher handed it (HOS_MODS, or the
/// profile LONGSHOT_PROFILE's mods folder: a Nightly build is shared by profiles), else the first one listed.
fn playedModsFolder(env: *const engine.Env, listed: []const []const u8) ?[]const u8 {
    if (listed.len == 0) return null;
    const handed_mods = env.get("HOS_MODS");
    const handed_profile = env.get("LONGSHOT_PROFILE");
    for (listed) |folder| {
        if (handed_mods) |mods| if (fsmod.samePath(mods, folder)) return folder;
        if (handed_profile) |profile| if (fsmod.samePath(profile, fsmod.dirname(folder))) return folder;
    }
    return listed[0];
}

// ------------------------------------------------------------------------------------------------ update

/// Changes the model by `message` (the view's lock is held). Files are written by the background thread.
pub fn update(self: *OverlayModel, message: Message) void {
    switch (message) {
        .reload => self.reload_wanted = true,
        else => {},
    }
    const checklist = if (self.checklist) |*loaded| loaded else return;
    switch (message) {
        .toggle_check => |check_index| {
            if (check_index >= checklist.checks.len) return;
            _ = checklist.toggleCheckAndTrackItem(check_index);
        },
        .toggle_area => |area_index| {
            if (area_index >= checklist.areas.len) return;
            checklist.toggleAreaCollapsed(area_index);
        },
        .tracker_step_up => |entry_index| {
            if (entry_index >= seedchecklist.tracker_entry_count) return;
            checklist.stepTracker(entry_index);
        },
        .tracker_step_back => |entry_index| {
            if (entry_index >= seedchecklist.tracker_entry_count) return;
            checklist.stepTrackerBack(entry_index);
        },
        .collapse_all => checklist.setAllAreasCollapsed(true),
        .expand_all => checklist.setAllAreasCollapsed(false),
        .set_track_save => |on| {
            checklist.track_save = on;
            self.save_watcher_reset_wanted = true;
            self.save_status_text.clear();
        },
        .reload => return,
    }
    self.progress_unsaved = true;
    self.refreshStatus();
}

/// The Notes box was edited (the view's lock is held): kept and saved like any other change.
pub fn editNotes(self: *OverlayModel, text: []const u8) void {
    const checklist = if (self.checklist) |*loaded| loaded else return;
    if (std.mem.eql(u8, checklist.notes.items, text)) return;
    checklist.setNotes(text) catch return;
    self.progress_unsaved = true;
}

/// New settings from the Settings window (the view's lock is held).
pub fn changeSettings(self: *OverlayModel, settings: OverlaySettings) void {
    var changed = settings;
    changed.icon_size = std.math.clamp(settings.icon_size, OverlaySettings.min_icon_size, OverlaySettings.max_icon_size);
    if (changed.hotkey_index >= OverlaySettings.hotkey_names.len) changed.hotkey_index = OverlaySettings.default_hotkey_index;
    if (changed.menu_hotkey_index >= OverlaySettings.hotkey_names.len) changed.menu_hotkey_index = OverlaySettings.default_menu_hotkey_index;
    changed.window_opacity = std.math.clamp(settings.window_opacity, OverlaySettings.min_window_opacity, OverlaySettings.max_window_opacity);
    if (std.meta.eql(changed, self.settings)) return;
    if (changed.hotkey_index != self.settings.hotkey_index) {
        self.log("the show/hide key is now {s} (was {s})", .{ OverlaySettings.hotkey_names[changed.hotkey_index], OverlaySettings.hotkey_names[self.settings.hotkey_index] });
    }
    self.settings = changed;
    self.settings_unsaved = true;
}

/// The seed line from the checklist: "GogglesOfTruth_ABC   ·   12 / 1700 checks done".
fn refreshStatus(self: *OverlayModel) void {
    const checklist = self.checklist orelse return;
    const sorted_note: []const u8 = if (self.location_areas == null) "   (scan the game in the randomizer to sort every check into its area)" else "";
    self.setStatus("{s}   \u{b7}   {d} / {d} checks done{s}", .{ fsmod.basename(checklist.seed_folder), checklist.doneCount(), checklist.checks.len, sorted_note }) catch {};
}

fn setStatus(self: *OverlayModel, comptime format: []const u8, args: anytype) error{OutOfMemory}!void {
    self.status_text.clear();
    try self.status_text.appendFmt(format, args);
}

/// How long a notice stays over the game.
const notice_shown_nanoseconds: i96 = 8 * std.time.ns_per_s;

/// Shows a notice over the game for `notice_shown_nanoseconds` (from the background thread: takes the lock).
fn showNotice(self: *OverlayModel, comptime format: []const u8, args: anytype) void {
    self.lock();
    defer self.unlock();
    self.notice_text.clear();
    self.notice_text.appendFmt(format, args) catch return;
    self.notice_until_nanoseconds = std.Io.Timestamp.now(self.io, .real).nanoseconds + notice_shown_nanoseconds;
}

/// The notice to show now ("" when none, or its time is up). With the lock held.
pub fn currentNotice(self: *const OverlayModel) []const u8 {
    if (self.notice_until_nanoseconds == 0) return "";
    if (std.Io.Timestamp.now(self.io, .real).nanoseconds >= self.notice_until_nanoseconds) return "";
    return self.notice_text.slice();
}

fn setSaveStatus(self: *OverlayModel, comptime format: []const u8, args: anytype) void {
    self.save_status_text.clear();
    self.save_status_text.appendFmt(format, args) catch {};
}

// ------------------------------------------------------------------------------------------ background thread

/// The background thread: every quarter second writes what changed, and every second looks whether the seed,
/// checklist.toml, the scan's locations or the game's save changed. Runs until the game closes.
pub fn followFilesForever(self: *OverlayModel) void {
    var look: usize = 0;
    while (true) : (look += 1) {
        self.writeUnsavedFiles();
        if (look % looks_per_file_check == 0 or self.takeReloadWanted()) {
            self.followLocations();
            self.followSeedAndProgress();
            self.followGameSave();
            self.followHardcoreDeath();
            self.followSettings();
        }
        self.io.sleep(.fromMilliseconds(follow_interval_ms), .awake) catch |err| {
            // only a cancelled thread gets here (nothing cancels it): said, so tracking never stops unexplained
            self.log("the overlay stopped following the files ({s}): restart the game to track again", .{@errorName(err)});
            self.lock();
            defer self.unlock();
            self.setStatus("Goggles of Truth: stopped following the seed's files. Restart the game.", .{}) catch {};
            return;
        };
    }
}

fn lock(self: *OverlayModel) void {
    self.mutex.lockUncancelable(self.io);
}

fn unlock(self: *OverlayModel) void {
    self.mutex.unlock(self.io);
}

fn takeReloadWanted(self: *OverlayModel) bool {
    self.lock();
    defer self.unlock();
    const wanted = self.reload_wanted;
    self.reload_wanted = false;
    if (wanted) self.known_progress_mtime = null;
    return wanted;
}

/// Writes checklist.toml and overlay_settings.toml when they changed: the text is made under the lock, written after.
fn writeUnsavedFiles(self: *OverlayModel) void {
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    var progress_path: ?[]const u8 = null;
    var progress_text: ?String = null;
    var settings_text: ?String = null;
    {
        self.lock();
        defer self.unlock();
        if (self.progress_unsaved) if (self.checklist) |checklist| {
            self.progress_unsaved = false;
            progress_text = checklist.progressText(s) catch null;
            progress_path = fsmod.join(s, &.{ checklist.seed_folder, seedchecklist.progress_file_name }) catch null;
        };
        if (self.settings_unsaved) {
            self.settings_unsaved = false;
            settings_text = self.settings.toText(s) catch null;
        }
    }
    if (progress_path) |path| if (progress_text) |text| {
        // its own temporary file: the window may be writing checklist.toml at the same moment
        self.env.fs.writeAtomicThrough(s, path, text.slice(), seedchecklist.ProgressWriter.overlay.temporarySuffix()) catch |err| {
            self.lock();
            defer self.unlock();
            // written again at the next quarter second (the window or a virus scanner may have it open for a moment)
            self.progress_unsaved = true;
            if (!self.progress_write_failed) {
                self.progress_write_failed = true;
                self.log("{s} couldn't be written ({s}): trying again until it can be", .{ path, @errorName(err) });
                self.setStatus("Goggles of Truth: checklist.toml couldn't be saved ({s}); trying again.", .{@errorName(err)}) catch {};
            }
            return;
        };
        const written_mtime = self.env.fs.mtime(path);
        self.lock();
        defer self.unlock();
        self.known_progress_mtime = written_mtime;
        if (self.progress_write_failed) {
            self.progress_write_failed = false;
            self.log("{s} is written again", .{path});
            self.refreshStatus();
        }
    };
    if (settings_text) |text| if (self.app_folder.len > 0) {
        const path = fsmod.join(s, &.{ self.app_folder, overlayinstall.settings_file_name }) catch return;
        self.env.fs.writeAtomic(s, path, text.slice()) catch |err| {
            self.log("{s} couldn't be written ({s})", .{ path, @errorName(err) });
            return;
        };
        const written_mtime = self.env.fs.mtime(path);
        self.lock();
        defer self.unlock();
        self.known_settings_mtime = written_mtime;
    };
}

/// Reads overlay_settings.toml again when the window wrote it (its Checklist tab sets the two keys), so a key chosen
/// there works in a game that is already running. Not while a change made here waits to be written (that one wins).
fn followSettings(self: *OverlayModel) void {
    if (self.app_folder.len == 0) return;
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const path = fsmod.join(s, &.{ self.app_folder, overlayinstall.settings_file_name }) catch return;
    const current_mtime = self.env.fs.mtime(path) orelse return;
    {
        self.lock();
        defer self.unlock();
        if (self.settings_unsaved) return;
        if (self.known_settings_mtime) |known| if (known == current_mtime) return;
    }
    // why not log a failed read: the window writes the file in one step, so the next look reads it whole
    const text = self.env.fs.readAll(s, path) catch return;
    const read_settings = OverlaySettings.fromText(s, text);
    self.lock();
    defer self.unlock();
    if (self.settings_unsaved) return;
    self.known_settings_mtime = current_mtime;
    if (read_settings.hotkey_index != self.settings.hotkey_index or read_settings.menu_hotkey_index != self.settings.menu_hotkey_index) {
        self.log("the keys are now {s} and {s} (set in the randomizer)", .{ read_settings.hotkeyName(.trackers), read_settings.hotkeyName(.menu) });
    }
    self.settings = read_settings;
}

/// Reads checklist_locations.tsv again when the window's scan wrote it; the checklist is then made again (its areas).
fn followLocations(self: *OverlayModel) void {
    if (self.app_folder.len == 0) return;
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const path = fsmod.join(s, &.{ self.app_folder, overlayinstall.locations_file_name }) catch return;
    const mtime = self.env.fs.mtime(path) orelse return;
    {
        self.lock();
        defer self.unlock();
        if (self.locations_mtime == mtime) return;
    }
    const text = self.env.fs.readAll(s, path) catch return;
    self.lock();
    defer self.unlock();
    self.locations_mtime = mtime;
    self.location_areas = null;
    self.check_object_keys = null;
    _ = self.locations_arena.reset(.retain_capacity);
    parseLocations(self.locations_arena.allocator(), text, &self.location_areas, &self.check_object_keys) catch {
        self.location_areas = null;
        self.check_object_keys = null;
        return;
    };
    // the checklist's areas come from these: made again on the next look
    self.known_progress_mtime = null;
    if (self.checklist) |*old| old.deinit();
    self.checklist = null;
}

/// checklist_locations.tsv's lines (overlayinstall.locationsText) into `areas` and `object_keys`, in `arena`.
fn parseLocations(arena: Allocator, text: []const u8, areas: *?seedchecklist.LocationAreas, object_keys: *?seedchecklist.CheckObjectKeys) error{OutOfMemory}!void {
    var found_areas = seedchecklist.LocationAreas.empty;
    var found_keys = seedchecklist.CheckObjectKeys.empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const name = try arena.dupe(u8, fields.next() orelse continue);
        const area = fields.next() orelse "";
        const hash_list = fields.next() orelse "";
        if (area.len > 0) try found_areas.put(arena, name, try arena.dupe(u8, area));
        if (hash_list.len == 0) continue;
        var keys: std.ArrayList(u64) = .empty;
        var hash_texts = std.mem.splitScalar(u8, hash_list, ',');
        while (hash_texts.next()) |hash_text| {
            // why skip instead of failing: a malformed hash only loses that object's tracking
            const key = std.fmt.parseInt(u64, hash_text, 10) catch continue;
            try keys.append(arena, key);
        }
        try found_keys.put(arena, name, keys.items);
    }
    areas.* = found_areas;
    object_keys.* = found_keys;
}

/// Loads the seed switched on in the mods folder when it is another one than shown, or when checklist.toml was
/// written by the window (its time changed): the whole checklist is read again, so a check the window unmarked is
/// unmarked here too.
fn followSeedAndProgress(self: *OverlayModel) void {
    if (self.mods_folder.len == 0) {
        self.lock();
        defer self.unlock();
        if (self.checklist == null and self.app_folder.len > 0) self.setStatus("Goggles of Truth: no mods folder is set up. Press Install to game in the randomizer's Checklist tab again.", .{}) catch {};
        return;
    }
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const seed_folder = activeSeedFolder(s, &self.env, self.mods_folder) orelse {
        self.lock();
        defer self.unlock();
        if (self.checklist) |*old| old.deinit();
        self.checklist = null;
        self.setStatus("Goggles of Truth: no seed is switched on in {s}. Generate one in the randomizer.", .{self.mods_folder}) catch {};
        return;
    };
    const progress_path = fsmod.join(s, &.{ seed_folder, seedchecklist.progress_file_name }) catch return;
    const progress_mtime = self.env.fs.mtime(progress_path);
    {
        self.lock();
        defer self.unlock();
        if (self.checklist) |checklist| {
            const same_seed = fsmod.samePath(checklist.seed_folder, seed_folder);
            // our own unsaved change wins until it is written; then the file is ours again
            if (same_seed and (self.progress_unsaved or std.meta.eql(progress_mtime, self.known_progress_mtime))) return;
        }
    }

    // read outside the lock: the spoiler log takes a moment
    var new_checklist = blk: {
        self.lock();
        const areas: ?*const seedchecklist.LocationAreas = if (self.location_areas) |*known| known else null;
        self.unlock();
        break :blk SeedChecklist.loadFromSeedFolder(self.gpa, self.env.fs, seed_folder, areas) catch |err| {
            self.lock();
            defer self.unlock();
            if (self.checklist) |*old| old.deinit();
            self.checklist = null;
            const seed_name = fsmod.basename(seed_folder);
            switch (err) {
                error.SpoilerMissing => self.setStatus("{s} has no spoiler log (spoiler.json): make the seed again (Rebuild Seed) to use the checklist.", .{seed_name}) catch {},
                error.SpoilerUnreadable => self.setStatus("{s}'s spoiler.json can't be read.", .{seed_name}) catch {},
                error.OutOfMemory => self.setStatus("Goggles of Truth: out of memory.", .{}) catch {},
            }
            self.known_progress_mtime = progress_mtime;
            return;
        };
    };
    const progress_read = new_checklist.loadProgress(self.env.fs) catch false;

    self.lock();
    defer self.unlock();
    if (!progress_read) {
        const same_seed_shown = if (self.checklist) |shown| fsmod.samePath(shown.seed_folder, seed_folder) else false;
        if (same_seed_shown) {
            // the window may be replacing it right now: the checklist shown stays and the next look reads it again
            new_checklist.deinit();
            if (!std.meta.eql(progress_mtime, self.unreadable_progress_mtime)) {
                self.unreadable_progress_mtime = progress_mtime;
                self.log("{s} couldn't be read; the checklist shown stays and it is read again when it changes", .{progress_path});
            }
            return;
        }
        self.log("{s} couldn't be read; the checklist starts over (the file is replaced on the next change)", .{progress_path});
    }
    // the view may have changed the old checklist meanwhile: its change wins only if it's the same seed and unsaved
    if (self.progress_unsaved) {
        new_checklist.deinit();
        return;
    }
    if (self.checklist) |*old| old.deinit();
    self.checklist = new_checklist;
    self.known_progress_mtime = progress_mtime;
    self.unreadable_progress_mtime = null;
    // the window's file may lack what the overlay took from the game's saves meanwhile: they are applied again
    self.save_watcher.forget();
    self.refreshStatus();
}

/// The folder of the seed switched on in `mods_folder` (the newest, if somehow more than one is), or null.
fn activeSeedFolder(allocator: Allocator, env: *const engine.Env, mods_folder: []const u8) ?[]const u8 {
    const target = (engine.saves.targetFor(allocator, env, mods_folder) catch return null) orelse return null;
    const seeds = engine.saves.seeds(allocator, env, target) catch return null;
    for (seeds) |seed| if (seed.on) return seed.folder;
    return null;
}

/// Hardcore's Death Erases the Save: keeps the start of the seed's run (its first save), and when the seed switched on
/// was made with it and the game says Link died, puts the seed's save slots back to that start
/// (engine.hardcoresaves). Done whether Track save is on or not.
fn followHardcoreDeath(self: *OverlayModel) void {
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const target = (engine.saves.targetFor(s, &self.env, self.mods_folder) catch null) orelse return;
    const seed_folder = activeSeedFolder(s, &self.env, self.mods_folder) orelse return;
    const now = std.Io.Timestamp.now(self.io, .real).nanoseconds;
    const result = self.death_watcher.look(s, &self.env, target, seed_folder, now) catch |err| {
        self.log("Death Erases the Save: the saves couldn't be looked at ({s}); trying again", .{@errorName(err)});
        return;
    };
    if (result.snapshots_taken > 0) self.showNotice("Hardcore: the start of this run is kept. If Link dies, every save of this seed goes back to it.", .{});
    if (result.replaced_files > 0) self.showNotice("Hardcore: Link died. Every save of this seed is back at the start of the run.", .{});
    if (result.deleted_files > 0) self.showNotice("Hardcore: Link died. This seed's saves were deleted (no start of the run was kept).", .{});
    if (result.snapshots_taken > 0) self.log("Death Erases the Save: the start of {s}'s run kept ({d} account(s)): a death puts the saves back to it", .{ fsmod.basename(seed_folder), result.snapshots_taken });
    if (result.replaced_files > 0) self.log("Death Erases the Save: Link died; {d} save files of {s} put back to the start", .{ result.replaced_files, fsmod.basename(seed_folder) });
    if (result.deleted_files > 0) self.log("Death Erases the Save: Link died; {d} save files of {s} deleted (no start kept for them)", .{ result.deleted_files, fsmod.basename(seed_folder) });
    if (result.failed_files > 0) self.log("Death Erases the Save: {d} save files of {s} couldn't be done yet; trying again", .{ result.failed_files, fsmod.basename(seed_folder) });
}

/// Track save: when it is on, reads every save of the seed the game finished writing since the last look and marks
/// what they hold (the same as the window's Checklist tab).
fn followGameSave(self: *OverlayModel) void {
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const seed_name = blk: {
        self.lock();
        defer self.unlock();
        const checklist = self.checklist orelse return;
        if (!checklist.track_save) return;
        break :blk s.dupe(u8, fsmod.basename(checklist.seed_folder)) catch return;
    };
    const target = (engine.saves.targetFor(s, &self.env, self.mods_folder) catch null) orelse return;
    const now = std.Io.Timestamp.now(self.io, .real).nanoseconds;
    {
        self.lock();
        defer self.unlock();
        if (self.save_watcher_reset_wanted) self.save_watcher.forget();
        self.save_watcher_reset_wanted = false;
    }
    // read outside the lock (the view never waits for a file): only this thread uses the watcher
    const found = self.save_watcher.look(s, &self.env, target, seed_name, now) catch |err| {
        self.log("Track save: the saves couldn't be looked at ({s}); trying again", .{@errorName(err)});
        return;
    };
    self.lock();
    defer self.unlock();
    const slot_name = found.newest_slot_name orelse {
        self.setSaveStatus("Track save: no save of this seed yet", .{});
        return;
    };
    if (found.unreadable_path) |path| self.log("Track save: {s} isn't a save it can read; it is read again when the game writes it again", .{path});
    const checklist = if (self.checklist) |*loaded| loaded else return;
    // the seed may have changed while looking: these saves are another seed's
    if (!std.mem.eql(u8, fsmod.basename(checklist.seed_folder), seed_name)) {
        self.save_watcher.forget();
        return;
    }
    const keys: ?*const seedchecklist.CheckObjectKeys = if (self.check_object_keys) |*known| known else null;
    const levels_before = checklist.tracker_levels;
    var newly_done: usize = 0;
    for (found.written_saves) |*written| newly_done += checklist.applyGameSave(&written.save, keys);
    if (newly_done > 0 or !std.mem.eql(u8, &levels_before, &checklist.tracker_levels)) {
        self.progress_unsaved = true;
        self.refreshStatus();
    }
    if (found.unreadable_path != null) {
        self.setSaveStatus("Track save: following {s} (a save couldn't be read, see overlay_log.txt; it's read again when the game saves)", .{slot_name});
    } else if (keys == null) {
        self.setSaveStatus("Track save: following {s} (scan the game in the randomizer to mark ground items, Skulltulas and chests too)", .{slot_name});
    } else {
        self.setSaveStatus("Track save: following {s}", .{slot_name});
    }
}

// ----------------------------------------------------------------------------------------------- icons

/// The pixels of item icon `<icon_name>[_gray].png` from the randomizer's icon cache (read once; the view's lock is
/// held). Null when there is no such file.
pub fn iconPixels(self: *OverlayModel, icon_name: []const u8, gray: bool) ?engine.png.DecodedPicture {
    if (self.app_folder.len == 0) return null;
    var name_buffer: [160]u8 = undefined;
    const file_name = std.fmt.bufPrint(&name_buffer, "{s}{s}.png", .{ icon_name, if (gray) engine.itemicons.gray_suffix else "" }) catch return null;
    if (self.icons.get(file_name)) |known| return known;
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    // why read on the render thread: once per icon (a few kilobytes), the first time it shows
    const picture: ?engine.png.DecodedPicture = blk: {
        const folder = engine.itemicons.cacheFolder(s, self.app_folder) catch break :blk null;
        const path = fsmod.join(s, &.{ folder, file_name }) catch break :blk null;
        const bytes = self.env.fs.readAll(s, path) catch break :blk null;
        break :blk engine.png.decodeRgba(self.gpa, bytes) catch null;
    };
    const key = self.gpa.dupe(u8, file_name) catch return picture;
    self.icons.put(self.gpa, key, picture) catch self.gpa.free(key);
    return picture;
}

// ------------------------------------------------------------------------------------------------- the log

/// Adds a line to overlay_log.txt in the overlay folder (kept short: started over past 256 KB).
pub fn log(self: *OverlayModel, comptime format: []const u8, args: anytype) void {
    var scratch = std.heap.ArenaAllocator.init(self.gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const path = fsmod.join(s, &.{ self.overlay_folder, "overlay_log.txt" }) catch return;
    const old: []const u8 = blk: {
        const size = self.env.fs.fileSize(path) orelse break :blk "";
        if (size > 256 * 1024) break :blk "";
        break :blk self.env.fs.readAll(s, path) catch "";
    };
    var text = String.from(s, old) catch return;
    text.appendFmt(format ++ "\n", args) catch return;
    self.env.fs.writeAll(path, text.slice()) catch {};
}

test "the scan's locations are read from checklist_locations.tsv" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var areas: ?seedchecklist.LocationAreas = null;
    var keys: ?seedchecklist.CheckObjectKeys = null;
    try parseLocations(arena.allocator(), "# header\nKF Midos Top Left Chest\tKokiriForest\t11,x,12\r\nSong from Saria\t\t\n", &areas, &keys);
    try std.testing.expectEqualStrings("KokiriForest", areas.?.get("KF Midos Top Left Chest").?);
    try std.testing.expect(areas.?.get("Song from Saria") == null);
    try std.testing.expectEqualSlices(u64, &.{ 11, 12 }, keys.?.get("KF Midos Top Left Chest").?);
}

test "the mods folder the launcher handed the game is the one shown" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var environ = std.process.Environ.Map.init(std.testing.allocator);
    defer environ.deinit();
    // the system's own separators (a "C:\..." path has no folders on Linux)
    try environ.put("LONGSHOT_PROFILE", try fsmod.join(a, &.{ "data", "profiles", "p-2" }));
    const env = engine.Env{ .environ = &environ, .fs = undefined, .app_dir = "" };
    const listed = [_][]const u8{ try fsmod.join(a, &.{ "data", "profiles", "default", "mods" }), try fsmod.join(a, &.{ "data", "profiles", "p-2", "mods" }) };
    try std.testing.expectEqualStrings(listed[1], playedModsFolder(&env, &listed).?);
    try std.testing.expect(playedModsFolder(&env, &.{}) == null);
}
