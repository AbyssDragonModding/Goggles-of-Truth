// The in-game overlay's model and update (AGENTS.md's ELM pattern; the view is the egui overlay_view.c3).
// From the Zig src/overlay/OverlayModel.zig (row 124).
//
// It is the window's Checklist tab, running inside the game: the same checklist (core/seedchecklist) of the seed
// switched on in the game's mods folder, saved to and read from the same checklist.toml in that seed's folder.
// - The window and the overlay stay in sync through checklist.toml: whichever changes something writes the file, and
//   each reads it again when the other has written it (its modification time changed).
// - Track save follows the seed's saves exactly as the window does (gamesave::SaveWatcher, apply_game_save). It never
//   switches itself off: what can't be read or written now is tried again, and failures go to overlay_log.txt.
// - Each check's area and placed objects come from the window's last game scan, which it writes to
//   checklist_locations.tsv in its folder (the overlay can't scan the game itself).
//
// Threads: the view runs on the game's render thread, inside vkQueuePresentKHR, so it must never wait for a file.
// A background thread (`follow_files_forever`) does all reading and writing; the view and the background thread take
// turns through `mutex`. Loading a seed's checklist happens outside the lock and is swapped in under it.
module goggles::overlay::overlay_model;

import std::collections::list, std::collections::map;
import std::thread;
import goggles::core::fs;
import goggles::core::seedchecklist;
import goggles::core::archipelago_log;
import goggles::formats::png;
import goggles::formats::toml;
import goggles::game::itemicons;
import goggles::platform::env;
import goggles::platform::gamesave;
import goggles::platform::hardcoresaves;
import goggles::platform::overlay_settings;
import goggles::platform::overlayinstall;
import goggles::overlay::radial_equipment;
import goggles::overlay::equip_bridge;
import goggles::platform::saves;
import goggles::platform::wall_clock;
import goggles::logic::logic;

<* What the view can ask for (overlay_model_api.h's GogglesOverlayMessage, the same numbers). *>
enum MessageKind : char
{
	TOGGLE_CHECK,
	TOGGLE_AREA,
	TRACKER_STEP_UP,
	TRACKER_STEP_BACK,
	COLLAPSE_ALL,
	EXPAND_ALL,
	SET_TRACK_SAVE,
	RELOAD,
	SET_REACHABLE_ONLY,
	<* the Map window's picker (overlay_map.c3): `index` is the map *>
	SELECT_MAP,
	<* the Map window's Follow: `on` *>
	SET_MAP_FOLLOW,
}

<* Zig's union Message: `index` is the check, area or tracker entry; `on` is SET_TRACK_SAVE's and SET_REACHABLE_ONLY's
   value. *>
struct Message
{
	MessageKind kind;
	usz index;
	bool on;
}

<* No icon file of that name in the randomizer's icon cache (Zig: iconPixels returned null). *>
excuse NO_SUCH_ICON;

<* How often the background thread looks at the files (milliseconds). *>
const long FOLLOW_INTERVAL_MS = 250;
<* Looks (of `FOLLOW_INTERVAL_MS`) between two looks at the seed, checklist.toml, the scan's locations and the save. *>
const usz LOOKS_PER_FILE_CHECK = 4;
<* How long a notice stays over the game. *>
const int128 NOTICE_SHOWN_NANOSECONDS = 8 * (int128)1_000_000_000;
<* overlay_log.txt starts over once it is past this size. *>
const ulong LOG_START_OVER_BYTES = 256 * 1024;
<* The log's file name, in the overlay folder. *>
const String LOG_FILE_NAME = "overlay_log.txt";
<* Zig's 160-byte name buffer for an icon's file name: longer names have no icon. *>
const usz ICON_FILE_NAME_LIMIT = 160;
<* Page size of the model's two arenas (the scan's locations, the view's texts). *>
const usz ARENA_PAGE_SIZE @local = 64 * 1024;

<* A file's modification time, or none (Zig: ?i96). *>
struct KnownTime
{
	bool known;
	int128 nanoseconds;
}

const KnownTime NO_TIME = { .known = false, .nanoseconds = 0 };

<* `path`'s modification time, none when it can't be read (Zig: env.fs.mtime). *>
fn KnownTime modified_time_of(String path)
{
	int128? nanoseconds = fs::modified_time(path);
	if (catch nanoseconds) return NO_TIME;
	return { .known = true, .nanoseconds = nanoseconds };
}

<* Zig's std.meta.eql on two ?i96: both none, or both the same time. *>
fn bool KnownTime.same(self, KnownTime other)
{
	if (self.known != other.known) return false;
	return !self.known || self.nanoseconds == other.nanoseconds;
}

<* Zig's `optional == value`: a time that is known and equal to `nanoseconds`. *>
fn bool KnownTime.is(self, int128 nanoseconds) => self.known && self.nanoseconds == nanoseconds;

<* An item icon read once: `found` false when the file isn't there (Zig: a null map value). *>
struct CachedIcon
{
	bool found;
	DecodedPicture picture;
}

struct OverlayModel
{
	<* the model's own memory: names, texts, the checklist (the library passes the C library's allocator) *>
	Allocator allocator;
	<* the game's environment variables (borrowed) and `app_dir` = the overlay folder *>
	ProgramEnvironment environment;
	<* guards everything below while the background thread runs *>
	Mutex mutex;

	<* the goggles_overlay folder in the game folder (overlay_config.toml, overlay_log.txt) *>
	String overlay_folder;
	<* the randomizer's folder (overlay_settings.toml, checklist_locations.tsv, the item icons), "" when unknown *>
	String app_folder;
	<* the mods folder this game plays (its seed switched on is the one shown), "" when none is known *>
	String mods_folder;

	<* Zig: checklist: ?SeedChecklist *>
	bool has_checklist;
	SeedChecklist checklist;
	<* the seed line, or why there is no checklist *>
	DString status_text;
	<* the Track save line *>
	DString save_status_text;
	<* a short message shown over the game (Hardcore's Death Erases the Save), until `notice_until_nanoseconds` *>
	DString notice_text;
	<* when the notice goes (wall clock); 0: none *>
	int128 notice_until_nanoseconds;
	<* checklist.toml's modification time when it was last read or written here (another change is the window's) *>
	KnownTime known_progress_mtime;
	<* the checklist changed here and checklist.toml must be written *>
	bool progress_unsaved;
	<* Reload was asked for *>
	bool reload_wanted;

	<* each check's area and placed objects from the window's scan (Zig: both null when there is no scan), in
	   `locations_arena` *>
	bool has_locations;
	LocationAreas location_areas;
	CheckObjectKeys check_object_keys;
	<* each check's logic rule (the file's fourth column; empty from a window before Reachable only) *>
	CheckRules check_rules;
	DynamicArenaAllocator locations_arena;
	KnownTime locations_mtime;

	<* Track save: which of the game's saves were read and when they were written *>
	SaveWatcher save_watcher;
	<* Hardcore's Death Erases the Save: the temporary save the game writes when Link dies (background thread only) *>
	DeathWatcher death_watcher;
	<* Track save was switched on in the view: every save is read again (the watcher is the background thread's alone) *>
	bool save_watcher_reset_wanted;
	<* checklist.toml couldn't be written (said once in the log until a write works again) *>
	bool progress_write_failed;
	<* checklist.toml (written by the window) couldn't be read at this modification time (said once in the log) *>
	KnownTime unreadable_progress_mtime;

	OverlaySettings settings;
	bool settings_unsaved;
	<* overlay_settings.toml's modification time when it was last read or written here (another change is the window's:
	   its Checklist tab sets the keys) *>
	KnownTime known_settings_mtime;

	<* the Archipelago server log of the seed switched on (overlayinstall::ARCHIPELAGO_LOG_FILE_NAME, written by the
	   window's Archipelago tab), its lines and their kinds in `archipelago_arena`; empty when the seed has none *>
	LogLine[] archipelago_lines;
	DynamicArenaAllocator archipelago_arena;
	KnownTime archipelago_log_mtime;

	<* item icons by file name ("Item_Hookshot_gray.png"). Keys and pixels in `allocator`. *>
	HashMap{String, CachedIcon} icons;

	<* Reachable only: per check of the checklist, whether the list shows it; worked out again by `refresh_status`,
	   which follows every change. Empty while Reachable only is off (every check shows). In `allocator`. *>
	List{bool} shown_checks;
	<* what Reachable only did the last time (anything but FILTERED: the status line says why it shows every check) *>
	ReachableFilter reachable_filter;

	<* texts handed to the view, made again each frame (the library's view_begin resets it) *>
	DynamicArenaAllocator view_arena;

	<* the Map window (in development; overlay_map.c3) *>
	MapTracker map;

	<* the equipment radial menu (experimental, Longshot only): each item's has_item switch, from the seed's newest save
	   (radial_equipment::owned_items_of_save; all false until a save says so), or from the testbed's flags *>
	RadialOwnedItems radial_owned_items;
	<* the overlay testbed's save flags (goggles_overlay_test_set_save_flag), owned; once it has handed one, they stand
	   in for the save *>
	List{String} test_save_flags;
	bool has_test_save_flags;
	<* the last save look read for the radial menu: switched on since, every save is read again for it *>
	bool radial_menu_read_saves;
	<* its way to the game: the companion Longshot mod in `mods_folder` (equip_bridge.c3), made by read_config *>
	ModFolderEquipBridge radial_bridge;
}

<*
 Makes the model in place (it holds a mutex, so it is never copied). Zig: init. The only failure is a mutex the system
 couldn't make (out of resources); Zig's was OutOfMemory.
*>
fn void? OverlayModel.init(&self, Allocator allocator, ProgramEnvironment environment, String overlay_folder)
{
	*self = {
		.allocator = allocator,
		.environment = environment,
		.overlay_folder = overlay_folder.copy(allocator),
		.app_folder = "",
		.mods_folder = "",
		.settings = overlay_settings::DEFAULTS,
	};
	self.mutex.init()!;
	self.status_text.init(allocator);
	self.status_text.append("Goggles of Truth: looking for the seed...");
	self.save_status_text.init(allocator);
	self.notice_text.init(allocator);
	self.save_watcher.init(allocator);
	self.locations_arena.init(allocator, ARENA_PAGE_SIZE);
	self.archipelago_arena.init(allocator, ARENA_PAGE_SIZE);
	self.view_arena.init(allocator, ARENA_PAGE_SIZE);
	self.icons.init(allocator);
	self.shown_checks.init(allocator);
}

<*
 Frees everything the model holds (Zig had no deinit: the overlay lives as long as the game). For tests and
 harnesses; the background thread must not be running.
*>
fn void OverlayModel.free(&self)
{
	if (self.has_checklist) self.checklist.free();
	self.status_text.free();
	self.save_status_text.free();
	self.notice_text.free();
	self.save_watcher.free();
	self.locations_arena.free();
	self.archipelago_arena.free();
	self.view_arena.free();
	self.icons.@each(; String key, CachedIcon icon)
	{
		if (icon.found) icon.picture.free(self.allocator);
	};
	self.icons.free();
	self.shown_checks.free();
	self.map.free(self.allocator);
	if (self.has_test_save_flags)
	{
		foreach (flag : self.test_save_flags) flag.free(self.allocator);
		self.test_save_flags.free();
	}
	if (self.app_folder.len > 0) self.app_folder.free(self.allocator);
	if (self.mods_folder.len > 0) self.mods_folder.free(self.allocator);
	self.overlay_folder.free(self.allocator);
	self.mutex.destroy();
	*self = {};
}

// ------------------------------------------------------------------------------------------------------- start up

<* Reads overlay_config.toml and the settings, and picks the mods folder this game plays. Before the thread starts.
   Zig: readConfig. *>
fn void OverlayModel.read_config(&self) => @pool()
{
	String config_path = fs::join(tmem, self.overlay_folder, overlayinstall::CONFIG_FILE_NAME);
	char[]? config_text = fs::read_all(tmem, config_path);
	if (catch config_text)
	{
		self.set_status("Goggles of Truth: overlay_config.toml is missing. Press Install to game in the randomizer's Checklist tab again.");
		self.log("overlay_config.toml couldn't be read in %s", self.overlay_folder);
		return;
	}
	toml::Document? document = toml::parse(tmem, (String)config_text, null);
	if (catch document)
	{
		self.set_status("Goggles of Truth: overlay_config.toml can't be read. Press Install to game in the randomizer again.");
		return;
	}
	toml::Table*? top = document.table("");
	if (catch top) return;
	if (try app_folder_value = top.get("app_folder"))
	{
		if (app_folder_value.kind == STRING) self.app_folder = app_folder_value.string.copy(self.allocator);
	}
	List{String} listed;
	listed.tinit();
	if (try mods_folders_value = top.get("mods_folders"))
	{
		if (mods_folders_value.kind == ARRAY)
		{
			foreach (folder : mods_folders_value.array) if (folder.kind == STRING) listed.push(folder.string);
		}
	}
	if (try chosen = played_mods_folder(&self.environment, listed.array_view())) self.mods_folder = chosen.copy(self.allocator);
	self.log("started: mods folder %s, randomizer folder %s", self.mods_folder, self.app_folder);
	self.radial_bridge = equip_bridge::new_mod_folder_bridge(self.mods_folder);

	if (self.app_folder.len > 0)
	{
		String settings_path = fs::join(tmem, self.app_folder, overlayinstall::SETTINGS_FILE_NAME);
		if (try settings_text = fs::read_all(tmem, settings_path))
		{
			self.settings = overlay_settings::from_text(tmem, (String)settings_text);
		}
		self.known_settings_mtime = modified_time_of(settings_path);
	}
}

<*
 Which of the installed mods folders this game plays: the one the Longshot launcher handed it (HOS_MODS, or the profile
 LONGSHOT_PROFILE's mods folder: a Nightly build is shared by profiles), else the first one listed. A view into
 `listed`; NOT_FOUND when none is listed. Zig: playedModsFolder.
*>
fn String? played_mods_folder(ProgramEnvironment* environment, String[] listed)
{
	if (listed.len == 0) return NOT_FOUND~;
	String? handed_mods = environment.get("HOS_MODS");
	String? handed_profile = environment.get("LONGSHOT_PROFILE");
	foreach (folder : listed)
	{
		if (try mods = handed_mods)
		{
			if (fs::same_path(mods, folder)) return folder;
		}
		if (try profile = handed_profile)
		{
			if (fs::same_path(profile, fs::dirname(folder))) return folder;
		}
	}
	return listed[0];
}

// --------------------------------------------------------------------------------------------------------- update

<* Changes the model by `message` (the view's lock is held). Files are written by the background thread. Zig: update. *>
fn void OverlayModel.update(&self, Message message)
{
	if (message.kind == SELECT_MAP || message.kind == SET_MAP_FOLLOW)
	{
		self.update_map(message);
		return;
	}
	if (message.kind == RELOAD) self.reload_wanted = true;
	if (!self.has_checklist) return;
	SeedChecklist* checklist = &self.checklist;
	switch (message.kind)
	{
		case TOGGLE_CHECK:
			if (message.index >= checklist.checks.len) return;
			(void)checklist.toggle_check_and_track_item(message.index);
		case TOGGLE_AREA:
			if (message.index >= checklist.areas.len) return;
			checklist.toggle_area_collapsed(message.index);
		case TRACKER_STEP_UP:
			if (message.index >= seedchecklist::TRACKER_ENTRY_COUNT) return;
			checklist.step_tracker(message.index);
		case TRACKER_STEP_BACK:
			if (message.index >= seedchecklist::TRACKER_ENTRY_COUNT) return;
			checklist.step_tracker_back(message.index);
		case COLLAPSE_ALL:
			checklist.set_all_areas_collapsed(true);
		case EXPAND_ALL:
			checklist.set_all_areas_collapsed(false);
		case SET_TRACK_SAVE:
			checklist.track_save = message.on;
			self.save_watcher_reset_wanted = true;
			self.save_status_text.clear();
		case SET_REACHABLE_ONLY:
			checklist.reachable_only = message.on;
		case RELOAD:
		case SELECT_MAP:
		case SET_MAP_FOLLOW:
			return;
	}
	self.progress_unsaved = true;
	self.refresh_status();
}

<* The Notes box was edited (the view's lock is held): kept and saved like any other change. Zig: editNotes. *>
fn void OverlayModel.edit_notes(&self, String text)
{
	if (!self.has_checklist) return;
	if (self.checklist.notes.str_view() == text) return;
	self.checklist.set_notes(text);
	self.progress_unsaved = true;
}

<*
 Link's age for the equipment radial menu: read from the game's memory (as the Map window does; `track_player` reads it
 now), UNKNOWN when the game can't be read. The overlay testbed has no game: there the environment variable
 GOGGLES_OVERLAY_TEST_AGE ("child" or "adult") stands in, only while the game can't be read.
*>
fn LinkAge OverlayModel.link_age(&self)
{
	self.track_player();
	if (self.map.player_known) return self.map.player.childhood ? CHILD : ADULT;
	String? test_age = self.environment.get("GOGGLES_OVERLAY_TEST_AGE");
	if (try test_age)
	{
		if (test_age == "child") return CHILD;
		if (test_age == "adult") return ADULT;
	}
	return UNKNOWN;
}

<* The items the radial menu's section `section` shows for `age` (owned and usable), as indexes into
   RADIAL_EQUIPMENT_ITEMS in `out`; how many. *>
fn usz OverlayModel.radial_items_to_show(&self, RadialSection section, LinkAge age, usz[] out)
{
	return radial_equipment::items_to_show(section, age, &self.radial_owned_items, out);
}

<*
 Does the overlay run under Longshot (whose ModAPI is the only way the radial menu can equip)? The Longshot launcher
 hands the game HOS_MODS and LONGSHOT_PROFILE (or LONGSHOT_MODPACK for a mod pack); no other way to play does. The
 overlay testbed stands in for it with GOGGLES_OVERLAY_TEST_LONGSHOT.
*>
fn bool OverlayModel.runs_under_longshot(&self)
{
	foreach (name : (String[]){ "HOS_MODS", "LONGSHOT_PROFILE", "LONGSHOT_MODPACK", "GOGGLES_OVERLAY_TEST_LONGSHOT" })
	{
		String? value = self.environment.get(name);
		if (try value)
		{
			if (value.len > 0) return true;
		}
	}
	return false;
}

<* Is the radial menu in use: under Longshot, and switched on in the overlay's Settings? *>
fn bool OverlayModel.radial_menu_in_use(&self) => self.runs_under_longshot() && self.settings.radial_menu_enabled;

<*
 The overlay testbed's stand-in for a save (the view's lock is held): flag `flag_name` set (`held`) or cleared. From
 the first call on, the radial menu's items follow these flags instead of the save. Only the testbed calls it (the
 library refuses it without GOGGLES_OVERLAY_TEST_LONGSHOT).
*>
fn void OverlayModel.set_test_save_flag(&self, String flag_name, bool held)
{
	if (!self.has_test_save_flags) self.test_save_flags.init(self.allocator);
	self.has_test_save_flags = true;
	foreach (index, held_flag : self.test_save_flags)
	{
		if (held_flag != flag_name) continue;
		if (held) return;
		self.test_save_flags.get(index).free(self.allocator);
		self.test_save_flags.remove_at(index);
		self.radial_owned_items = radial_equipment::owned_items_of_flag_names(self.test_save_flags.array_view());
		return;
	}
	if (held) self.test_save_flags.push(flag_name.copy(self.allocator));
	self.radial_owned_items = radial_equipment::owned_items_of_flag_names(self.test_save_flags.array_view());
}

<* Asks the game to equip radial_equipment::RADIAL_EQUIPMENT_ITEMS[`item_index`] through the companion mod, and logs
   it (the view's lock is held). *>
fn EquipRequestOutcome OverlayModel.request_radial_equip(&self, usz item_index)
{
	RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
	EquipRequestOutcome outcome = self.radial_bridge.request_equip(item);
	@pool()
	{
		String what_happened;
		switch (outcome)
		{
			case SENT_TO_GAME: what_happened = "sent to the game's companion mod";
			case NOT_CONNECTED: what_happened = string::tformat("not equipped: the companion mod isn't in %s (press Install to game in the randomizer)", self.mods_folder);
			case NOT_WRITTEN: what_happened = "not equipped: the request couldn't be written into the companion mod's folder";
		}
		self.log("equipment radial menu: %s chosen, %s (%s)", item.label, what_happened,
			equip_bridge::modapi_call_text(tmem, item));
	};
	return outcome;
}

<* Asks the game to load Link's area again through the companion mod (the Debug builds' Developer button), and logs it
   (the view's lock is held). *>
fn EquipRequestOutcome OverlayModel.request_area_reset(&self)
{
	EquipRequestOutcome outcome = self.radial_bridge.request_area_reset();
	switch (outcome)
	{
		case SENT_TO_GAME: self.log("developer: reload of the area sent to the game's companion mod (Longshot's log says what became of it)");
		case NOT_CONNECTED: self.log("developer: the area isn't reloaded: the companion mod isn't in %s (press Install to game in the randomizer)", self.mods_folder);
		case NOT_WRITTEN: self.log("developer: the area isn't reloaded: the request couldn't be written into the companion mod's folder");
	}
	return outcome;
}

<* New settings from the Settings window (the view's lock is held). Zig: changeSettings. *>
fn void OverlayModel.change_settings(&self, OverlaySettings settings)
{
	OverlaySettings changed = settings;
	changed.icon_size = clamp_like_zig(settings.icon_size, overlay_settings::MIN_ICON_SIZE, overlay_settings::MAX_ICON_SIZE);
	if (changed.hotkey_index >= overlay_settings::HOTKEY_NAMES.len) changed.hotkey_index = overlay_settings::DEFAULT_HOTKEY_INDEX;
	if (changed.menu_hotkey_index >= overlay_settings::HOTKEY_NAMES.len) changed.menu_hotkey_index = overlay_settings::DEFAULT_MENU_HOTKEY_INDEX;
	changed.window_opacity = clamp_like_zig(settings.window_opacity, overlay_settings::MIN_WINDOW_OPACITY, overlay_settings::MAX_WINDOW_OPACITY);
	if (changed.theme_index >= overlay_settings::OVERLAY_THEMES.len) changed.theme_index = overlay_settings::DEFAULT_THEME_INDEX;
	changed.map_icon_scale = clamp_like_zig(settings.map_icon_scale, overlay_settings::MIN_MAP_ICON_SCALE, overlay_settings::MAX_MAP_ICON_SCALE);
	// a show/hide key moved onto a radial menu key: that one moves away (the show/hide keys win)
	changed.separate_radial_menu_bindings();
	if (settings_equal(changed, self.settings)) return;
	if (changed.hotkey_index != self.settings.hotkey_index)
	{
		self.log("the show/hide key is now %s (was %s)", overlay_settings::HOTKEY_NAMES[changed.hotkey_index],
			overlay_settings::HOTKEY_NAMES[self.settings.hotkey_index]);
	}
	self.settings = changed;
	self.settings_unsaved = true;
}

<* Zig's std.meta.eql on two OverlaySettings: field by field, floats with == (a NaN is never equal). *>
fn bool settings_equal(OverlaySettings a, OverlaySettings b)
{
	return a.show_checks_window == b.show_checks_window && a.show_items_window == b.show_items_window
		&& a.show_notes_window == b.show_notes_window && a.show_map_window == b.show_map_window
		&& a.hotkey_index == b.hotkey_index && a.menu_hotkey_index == b.menu_hotkey_index && a.icon_size == b.icon_size
		&& a.window_opacity == b.window_opacity && a.visible_at_start == b.visible_at_start
		&& a.windows_leave_game == b.windows_leave_game && a.map_icon_scale == b.map_icon_scale
		&& a.theme_index == b.theme_index && a.hide_window_headers == b.hide_window_headers
		&& a.lock_windows == b.lock_windows && a.radial_menu_enabled == b.radial_menu_enabled
		&& a.radial_key_index == b.radial_key_index
		&& a.radial_pad_hold_index == b.radial_pad_hold_index && a.radial_pad_open_index == b.radial_pad_open_index;
}

<*
 Zig's `std.math.clamp(value, lower, upper)`: `@max(lower, @min(value, upper))`, where @min and @max give the other
 operand when one is NaN (so NaN becomes `upper`). The same rule as overlay_settings' own (private) clamp.
*>
fn float clamp_like_zig(float value, float lower, float upper)
{
	float below_upper = value != value ? upper : (value < upper ? value : upper);
	return below_upper > lower ? below_upper : lower;
}

<* The seed line from the checklist: "GoT_ABC   ·   12 / 1700 checks done". Zig: refreshStatus. *>
fn void OverlayModel.refresh_status(&self)
{
	if (!self.has_checklist) return;
	self.refresh_shown_checks();
	self.map.follow_checklist(self.allocator, self.checklist.checks, self.checklist.seed_folder);
	String sorted_note = self.has_locations ? "" : "   (scan the game in the randomizer to sort every check into its area)";
	String reachable_note = self.checklist.reachable_only ? self.reachable_filter.note() : "";
	self.set_status("%s   ·   %d / %d checks done%s%s%s", fs::basename(self.checklist.seed_folder), self.checklist.done_count(),
		self.checklist.checks.len, sorted_note, reachable_note.len > 0 ? "   ·   " : "", reachable_note);
}

<* Reachable only: which checks the list shows, for the checklist as it is now (after any change). *>
fn void OverlayModel.refresh_shown_checks(&self)
{
	self.shown_checks.clear();
	self.reachable_filter = FILTERED;
	if (!self.has_checklist || !self.checklist.reachable_only) return;
	foreach (check : self.checklist.checks) self.shown_checks.push(true);
	CheckRules* rules = self.has_locations ? &self.check_rules : null;
	self.reachable_filter = self.checklist.mark_shown_checks(rules, self.shown_checks.array_view());
}

<* Does the Checks window show check `check_index` (Reachable only)? *>
fn bool OverlayModel.shows_check(&self, usz check_index)
{
	if (check_index >= (usz)self.shown_checks.len()) return true;
	return self.shown_checks[(sz)check_index];
}

<* Does the Checks window show any check of area `area_index` (Reachable only leaves an area without any out)? *>
fn bool OverlayModel.shows_area(&self, usz area_index)
{
	if (!self.has_checklist || area_index >= self.checklist.areas.len) return true;
	AreaGroup area = self.checklist.areas[area_index];
	for (usz check_index = area.check_start; check_index < area.check_start + area.check_count; check_index++)
	{
		if (self.shows_check(check_index)) return true;
	}
	return false;
}

<* Replaces the status line. Zig: setStatus. *>
fn void OverlayModel.set_status(&self, String format, args...) @format(1)
{
	self.status_text.clear();
	self.status_text.appendf(format, ...args);
}

<* Shows a notice over the game for `NOTICE_SHOWN_NANOSECONDS` (from the background thread: takes the lock).
   Zig: showNotice. *>
fn void OverlayModel.show_notice(&self, String text)
{
	self.mutex.lock();
	defer self.mutex.unlock();
	self.notice_text.clear();
	self.notice_text.append(text);
	self.notice_until_nanoseconds = wall_clock::now_nanoseconds() + NOTICE_SHOWN_NANOSECONDS;
}

<* The notice to show now ("" when none, or its time is up). With the lock held. Zig: currentNotice. *>
fn String OverlayModel.current_notice(&self)
{
	if (self.notice_until_nanoseconds == 0) return "";
	if (wall_clock::now_nanoseconds() >= self.notice_until_nanoseconds) return "";
	return self.notice_text.str_view();
}

<* Replaces the Track save line. Zig: setSaveStatus. *>
fn void OverlayModel.set_save_status(&self, String format, args...) @format(1)
{
	self.save_status_text.clear();
	self.save_status_text.appendf(format, ...args);
}

// ---------------------------------------------------------------------------------------------- background thread

<*
 The background thread: every quarter second writes what changed, and every second looks whether the seed,
 checklist.toml, the scan's locations or the game's save changed. Runs until the game closes. Zig: followFilesForever.

 Why it never stops: Zig stopped (and said so in the status line) only when its sleep was cancelled, which nothing
 does. C3's sleep can only fail when the system interrupts it; the next look then simply comes a little early.
*>
fn void OverlayModel.follow_files_forever(&self)
{
	for (usz look = 0; ; look++)
	{
		self.follow_files_once(look);
		(void)thread::sleep_ms(FOLLOW_INTERVAL_MS);
	}
}

<* A thread's entry for `follow_files_forever` (`argument` is the OverlayModel*). *>
fn int follow_files_thread(void* argument)
{
	// why: C3 makes scratch memory (tmem) only on the main thread, and the model uses it for every file it touches
	@pool_init(mem, 64 * 1024)
	{
		((OverlayModel*)argument).follow_files_forever();
	};
	return 0;
}

<* One round of the background thread, look number `look` (without the sleep after it): what changed is written, and
   every `LOOKS_PER_FILE_CHECK`th look (or when Reload was asked for) the files are looked at. *>
fn void OverlayModel.follow_files_once(&self, usz look)
{
	self.write_unsaved_files();
	if (look % LOOKS_PER_FILE_CHECK == 0 || self.take_reload_wanted())
	{
		self.follow_locations();
		self.follow_seed_and_progress();
		self.follow_game_save();
		self.follow_hardcore_death();
		self.follow_settings();
		self.follow_archipelago_log();
	}
}

<*
 Reads the seed's Archipelago server log again when the window has written it (its modification time changed); no
 file, no lines (the Archipelago window hides).
*>
fn void OverlayModel.follow_archipelago_log(&self) => @pool()
{
	String seed_folder;
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (self.has_checklist) seed_folder = self.checklist.seed_folder.copy(tmem);
	}
	if (!seed_folder.len && self.mods_folder.len > 0) seed_folder = active_seed_folder(tmem, &self.environment, self.mods_folder) ?? "";
	KnownTime log_mtime = NO_TIME;
	String path;
	if (seed_folder.len > 0)
	{
		path = fs::join(tmem, seed_folder, overlayinstall::ARCHIPELAGO_LOG_FILE_NAME);
		log_mtime = modified_time_of(path);
	}
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (log_mtime.same(self.archipelago_log_mtime)) return;
	}
	String text = "";
	if (log_mtime.known)
	{
		// being replaced right now: read again on the next look
		char[]? read = fs::read_all(tmem, path);
		if (catch read) return;
		text = (String)read;
	}
	self.mutex.lock();
	defer self.mutex.unlock();
	self.archipelago_log_mtime = log_mtime;
	self.archipelago_lines = {};
	self.archipelago_arena.reset();
	self.archipelago_lines = archipelago_log_lines(&self.archipelago_arena, text);
}

<* The lines of an Archipelago log file's text with their kinds (empty ones dropped), in `allocator`. *>
fn LogLine[] archipelago_log_lines(Allocator allocator, String text) => archipelago_log::parse_file_text(allocator, text);

<* Zig: takeReloadWanted. *>
fn bool OverlayModel.take_reload_wanted(&self)
{
	self.mutex.lock();
	defer self.mutex.unlock();
	bool wanted = self.reload_wanted;
	self.reload_wanted = false;
	if (wanted) self.known_progress_mtime = NO_TIME;
	return wanted;
}

<* Writes checklist.toml and overlay_settings.toml when they changed: the text is made under the lock, written after.
   Zig: writeUnsavedFiles. *>
fn void OverlayModel.write_unsaved_files(&self) => @pool()
{
	String progress_path;
	String progress_text;
	bool progress_wanted = false;
	String settings_text;
	bool settings_wanted = false;
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (self.progress_unsaved && self.has_checklist)
		{
			self.progress_unsaved = false;
			progress_text = self.checklist.progress_text(tmem).str_view();
			progress_path = fs::join(tmem, self.checklist.seed_folder, seedchecklist::PROGRESS_FILE_NAME);
			progress_wanted = true;
		}
		if (self.settings_unsaved)
		{
			self.settings_unsaved = false;
			settings_text = self.settings.to_text(tmem).str_view();
			settings_wanted = true;
		}
	}
	if (progress_wanted)
	{
		// its own temporary file: the window may be writing checklist.toml at the same moment
		if (catch failure = fs::write_atomic_through(progress_path, progress_text, ProgressWriter.OVERLAY.temporary_suffix()))
		{
			self.mutex.lock();
			defer self.mutex.unlock();
			// written again at the next quarter second (the window or a virus scanner may have it open for a moment)
			self.progress_unsaved = true;
			if (!self.progress_write_failed)
			{
				self.progress_write_failed = true;
				self.log("%s couldn't be written (%s): trying again until it can be", progress_path, zig_error_name(failure));
				self.set_status("Goggles of Truth: checklist.toml couldn't be saved (%s); trying again.", zig_error_name(failure));
			}
			return;
		}
		KnownTime written_mtime = modified_time_of(progress_path);
		self.mutex.lock();
		defer self.mutex.unlock();
		self.known_progress_mtime = written_mtime;
		if (self.progress_write_failed)
		{
			self.progress_write_failed = false;
			self.log("%s is written again", progress_path);
			self.refresh_status();
		}
	}
	if (settings_wanted && self.app_folder.len > 0)
	{
		String path = fs::join(tmem, self.app_folder, overlayinstall::SETTINGS_FILE_NAME);
		if (catch failure = fs::write_atomic(path, settings_text))
		{
			self.log("%s couldn't be written (%s)", path, zig_error_name(failure));
			return;
		}
		KnownTime written_mtime = modified_time_of(path);
		self.mutex.lock();
		defer self.mutex.unlock();
		self.known_settings_mtime = written_mtime;
	}
}

<*
 Reads overlay_settings.toml again when the window wrote it (its Checklist tab sets the two keys), so a key chosen
 there works in a game that is already running. Not while a change made here waits to be written (that one wins).
 Zig: followSettings.
*>
fn void OverlayModel.follow_settings(&self) => @pool()
{
	if (self.app_folder.len == 0) return;
	String path = fs::join(tmem, self.app_folder, overlayinstall::SETTINGS_FILE_NAME);
	int128? current_mtime = fs::modified_time(path);
	if (catch current_mtime) return;
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (self.settings_unsaved) return;
		if (self.known_settings_mtime.is(current_mtime)) return;
	}
	// why not log a failed read: the window writes the file in one step, so the next look reads it whole
	char[]? text = fs::read_all(tmem, path);
	if (catch text) return;
	OverlaySettings read_settings = overlay_settings::from_text(tmem, (String)text);
	self.mutex.lock();
	defer self.mutex.unlock();
	if (self.settings_unsaved) return;
	self.known_settings_mtime = { .known = true, .nanoseconds = current_mtime };
	if (read_settings.hotkey_index != self.settings.hotkey_index || read_settings.menu_hotkey_index != self.settings.menu_hotkey_index)
	{
		self.log("the keys are now %s and %s (set in the randomizer)", read_settings.hotkey_name(TRACKERS), read_settings.hotkey_name(MENU));
	}
	self.settings = read_settings;
}

<* Reads checklist_locations.tsv again when the window's scan wrote it; the checklist is then made again (its areas).
   Zig: followLocations. *>
fn void OverlayModel.follow_locations(&self) => @pool()
{
	if (self.app_folder.len == 0) return;
	String path = fs::join(tmem, self.app_folder, overlayinstall::LOCATIONS_FILE_NAME);
	int128? mtime = fs::modified_time(path);
	if (catch mtime) return;
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (self.locations_mtime.is(mtime)) return;
	}
	char[]? text = fs::read_all(tmem, path);
	if (catch text) return;
	self.mutex.lock();
	defer self.mutex.unlock();
	self.locations_mtime = { .known = true, .nanoseconds = mtime };
	// the old maps live in the arena: dropped with it
	self.has_locations = false;
	self.location_areas = {};
	self.check_object_keys = {};
	self.check_rules = {};
	self.locations_arena.reset();
	parse_locations(&self.locations_arena, (String)text, &self.location_areas, &self.check_object_keys, &self.check_rules);
	self.has_locations = true;
	// the checklist's areas come from these: made again on the next look
	self.known_progress_mtime = NO_TIME;
	drop_checklist(self);
}

<*
 checklist_locations.tsv's lines (overlayinstall::locations_text) into `areas`, `object_keys` and `rules` (null: not
 wanted), which are made here in `arena` (names, areas and key lists too). A rule this version can't read is left
 out. Zig: parseLocations (whose only failure was running out of memory; Zig's file had no rules).
*>
fn void parse_locations(Allocator arena, String text, LocationAreas* areas, CheckObjectKeys* object_keys, CheckRules* rules = null)
{
	areas.init(arena);
	object_keys.init(arena);
	if (rules) rules.init(arena);
	foreach (raw_line : text.tsplit("\n"))
	{
		String line = raw_line.trim_right("\r");
		if (line.len == 0 || line[0] == '#') continue;
		String[] fields = line.tsplit("\t");
		String name = fields[0].copy(arena);
		String area = fields.len > 1 ? fields[1] : "";
		String hash_list = fields.len > 2 ? fields[2] : "";
		if (area.len > 0) areas.set(name, area.copy(arena));
		if (rules && fields.len > 3)
		{
			if (try rule = logic::rule_from_text(fields[3])) rules.set(name, rule);
		}
		if (hash_list.len == 0) continue;
		List{ulong} keys;
		keys.init(arena);
		foreach (hash_text : hash_list.tsplit(","))
		{
			// why skip instead of failing: a malformed hash only loses that object's tracking
			ulong? key = hash_text.to_ulong();
			if (catch key) continue;
			keys.push(key);
		}
		object_keys.set(name, keys.array_view());
	}
}

<* Frees the checklist shown, if any (with the lock held). *>
fn void drop_checklist(OverlayModel* self) @local
{
	if (self.has_checklist) self.checklist.free();
	self.has_checklist = false;
}

<*
 Loads the seed switched on in the mods folder when it is another one than shown, or when checklist.toml was written by
 the window (its time changed): the whole checklist is read again, so a check the window unmarked is unmarked here too.
 Zig: followSeedAndProgress.
*>
fn void OverlayModel.follow_seed_and_progress(&self) => @pool()
{
	if (self.mods_folder.len == 0)
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (!self.has_checklist && self.app_folder.len > 0)
		{
			self.set_status("Goggles of Truth: no mods folder is set up. Press Install to game in the randomizer's Checklist tab again.");
		}
		return;
	}
	String? seed_folder = active_seed_folder(tmem, &self.environment, self.mods_folder);
	if (catch seed_folder)
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		drop_checklist(self);
		self.set_status("Goggles of Truth: no seed is switched on in %s. Generate one in the randomizer.", self.mods_folder);
		return;
	}
	String progress_path = fs::join(tmem, seed_folder, seedchecklist::PROGRESS_FILE_NAME);
	KnownTime progress_mtime = modified_time_of(progress_path);
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (self.has_checklist)
		{
			bool same_seed = fs::same_path(self.checklist.seed_folder, seed_folder);
			// our own unsaved change wins until it is written; then the file is ours again
			if (same_seed && (self.progress_unsaved || progress_mtime.same(self.known_progress_mtime))) return;
		}
	}

	// read outside the lock: the spoiler log takes a moment
	LocationAreas* areas;
	{
		self.mutex.lock();
		areas = self.has_locations ? &self.location_areas : null;
		self.mutex.unlock();
	}
	SeedChecklist? loaded = seedchecklist::load_from_seed_folder(self.allocator, seed_folder, areas);
	if (catch failure = loaded)
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		drop_checklist(self);
		String seed_name = fs::basename(seed_folder);
		switch (failure)
		{
			case seedchecklist::SPOILER_MISSING:
				self.set_status("%s has no spoiler log (spoiler.json): make the seed again (Rebuild Seed) to use the checklist.", seed_name);
			case seedchecklist::SPOILER_UNREADABLE:
				self.set_status("%s's spoiler.json can't be read.", seed_name);
			default:
				self.set_status("Goggles of Truth: out of memory.");
		}
		self.known_progress_mtime = progress_mtime;
		return;
	}
	SeedChecklist new_checklist = loaded;
	bool progress_read = new_checklist.load_progress();

	self.mutex.lock();
	defer self.mutex.unlock();
	if (!progress_read)
	{
		bool same_seed_shown = self.has_checklist && fs::same_path(self.checklist.seed_folder, seed_folder);
		if (same_seed_shown)
		{
			// the window may be replacing it right now: the checklist shown stays and the next look reads it again
			new_checklist.free();
			if (!progress_mtime.same(self.unreadable_progress_mtime))
			{
				self.unreadable_progress_mtime = progress_mtime;
				self.log("%s couldn't be read; the checklist shown stays and it is read again when it changes", progress_path);
			}
			return;
		}
		self.log("%s couldn't be read; the checklist starts over (the file is replaced on the next change)", progress_path);
	}
	// the view may have changed the old checklist meanwhile: its change wins only if it's the same seed and unsaved
	if (self.progress_unsaved)
	{
		new_checklist.free();
		return;
	}
	drop_checklist(self);
	self.checklist = new_checklist;
	self.has_checklist = true;
	self.known_progress_mtime = progress_mtime;
	self.unreadable_progress_mtime = NO_TIME;
	// the window's file may lack what the overlay took from the game's saves meanwhile: they are applied again
	self.save_watcher.forget();
	self.refresh_status();
}

<* The folder of the seed switched on in `mods_folder` (the newest, if somehow more than one is), in `allocator`;
   NOT_FOUND when none is (or the folder isn't a game's mods folder). Zig: activeSeedFolder. *>
fn String? active_seed_folder(Allocator allocator, ProgramEnvironment* environment, String mods_folder)
{
	SaveTarget? target = saves::target_for(allocator, environment, mods_folder);
	if (catch target) return NOT_FOUND~;
	foreach (seed : saves::seeds(allocator, target)) if (seed.on) return seed.folder;
	return NOT_FOUND~;
}

<*
 Hardcore's Death Erases the Save: keeps the start of the seed's run (its first save), and when the seed switched on
 was made with it and the game says Link died, puts the seed's save slots back to that start (platform/hardcoresaves).
 Done whether Track save is on or not. Zig: followHardcoreDeath. (Zig logged a failed look; the C3 look can't fail.)
*>
fn void OverlayModel.follow_hardcore_death(&self) => @pool()
{
	SaveTarget? target = saves::target_for(tmem, &self.environment, self.mods_folder);
	if (catch target) return;
	String? seed_folder = active_seed_folder(tmem, &self.environment, self.mods_folder);
	if (catch seed_folder) return;
	int128 now = wall_clock::now_nanoseconds();
	DeathLook result = self.death_watcher.look(tmem, target, seed_folder, now);
	if (result.snapshots_taken > 0) self.show_notice("Hardcore: the start of this run is kept. If Link dies, every save of this seed goes back to it.");
	if (result.replaced_files > 0) self.show_notice("Hardcore: Link died. Every save of this seed is back at the start of the run.");
	if (result.deleted_files > 0) self.show_notice("Hardcore: Link died. This seed's saves were deleted (no start of the run was kept).");
	String seed_name = fs::basename(seed_folder);
	if (result.snapshots_taken > 0) self.log("Death Erases the Save: the start of %s's run kept (%d account(s)): a death puts the saves back to it", seed_name, result.snapshots_taken);
	if (result.replaced_files > 0) self.log("Death Erases the Save: Link died; %d save files of %s put back to the start", result.replaced_files, seed_name);
	if (result.deleted_files > 0) self.log("Death Erases the Save: Link died; %d save files of %s deleted (no start kept for them)", result.deleted_files, seed_name);
	if (result.failed_files > 0) self.log("Death Erases the Save: %d save files of %s couldn't be done yet; trying again", result.failed_files, seed_name);
}

<*
 Track save: when it is on, reads every save of the seed the game finished writing since the last look and marks what
 they hold (the same as the window's Checklist tab). Zig: followGameSave. (Zig logged a failed look; the C3 look can't
 fail.)
*>
fn void OverlayModel.follow_game_save(&self) => @pool()
{
	String seed_name;
	bool tracking;
	bool reading_for_radial_menu;
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (!self.has_checklist) return;
		// the radial menu reads the save too (its items come from it), with Track save on or off
		tracking = self.checklist.track_save;
		reading_for_radial_menu = self.radial_menu_in_use() && !self.has_test_save_flags;
		// the radial menu just came into use (its setting switched on): the saves already read are read again for it
		if (reading_for_radial_menu && !self.radial_menu_read_saves) self.save_watcher_reset_wanted = true;
		self.radial_menu_read_saves = reading_for_radial_menu;
		if (!tracking && !reading_for_radial_menu) return;
		seed_name = fs::basename(self.checklist.seed_folder).copy(tmem);
	}
	SaveTarget? target = saves::target_for(tmem, &self.environment, self.mods_folder);
	if (catch target) return;
	int128 now = wall_clock::now_nanoseconds();
	{
		self.mutex.lock();
		defer self.mutex.unlock();
		if (self.save_watcher_reset_wanted) self.save_watcher.forget();
		self.save_watcher_reset_wanted = false;
	}
	// read outside the lock (the view never waits for a file): only this thread uses the watcher
	SaveLook found = self.save_watcher.look(tmem, target, seed_name, now);
	self.mutex.lock();
	defer self.mutex.unlock();
	// "" is Zig's null
	String slot_name = found.newest_slot_name;
	if (slot_name.len == 0)
	{
		if (tracking) self.set_save_status("Track save: no save of this seed yet");
		return;
	}
	if (reading_for_radial_menu && !self.has_test_save_flags)
	{
		// the newest save wins: each item's has_item switch is what it holds (a reset to an older save hides again)
		foreach (&written : found.written_saves)
		{
			if (written.contents_changed) self.radial_owned_items = radial_equipment::owned_items_of_save(&written.save);
		}
	}
	if (!tracking) return;
	if (found.unreadable_path.len > 0)
	{
		self.log("Track save: %s isn't a save it can read; it is read again when the game writes it again", found.unreadable_path);
	}
	if (!self.has_checklist) return;
	SeedChecklist* checklist = &self.checklist;
	// the seed may have changed while looking: these saves are another seed's
	if (fs::basename(checklist.seed_folder) != seed_name)
	{
		self.save_watcher.forget();
		return;
	}
	CheckObjectKeys* keys = self.has_locations ? &self.check_object_keys : null;
	char[seedchecklist::TRACKER_ENTRY_COUNT] levels_before = checklist.tracker_levels;
	usz newly_done = 0;
	usz unmarked = 0;
	// as the window's Checklist tab: only saves whose contents changed, oldest write first (a Hardcore reset to the
	// start snapshot or a new game unmarks what the save no longer shows)
	foreach (&written : found.written_saves)
	{
		if (!written.contents_changed) continue;
		SaveFollowed followed = checklist.follow_game_save(&written.save, keys);
		newly_done += followed.newly_done;
		unmarked += followed.unmarked;
	}
	if (newly_done > 0 || unmarked > 0 || !mem::equals(levels_before[..], checklist.tracker_levels[..]))
	{
		self.progress_unsaved = true;
		self.refresh_status();
	}
	if (found.unreadable_path.len > 0)
	{
		self.set_save_status("Track save: following %s (a save couldn't be read, see overlay_log.txt; it's read again when the game saves)", slot_name);
	}
	else if (keys == null)
	{
		self.set_save_status("Track save: following %s (scan the game in the randomizer to mark ground items, Skulltulas and chests too)", slot_name);
	}
	else
	{
		self.set_save_status("Track save: following %s", slot_name);
	}
}

// --------------------------------------------------------------------------------------------------------- icons

<*
 The pixels of item icon `<icon_name>[_gray].png` from the randomizer's icon cache (read once; the view's lock is
 held). NO_SUCH_ICON when there is no such file. The pixels stay with the model. Zig: iconPixels.
*>
fn DecodedPicture? OverlayModel.icon_pixels(&self, String icon_name, bool gray) => @pool()
{
	if (self.app_folder.len == 0) return NO_SUCH_ICON~;
	String suffix = gray ? itemicons::GRAY_SUFFIX : "";
	// Zig printed the name into a 160-byte buffer: a longer one was no icon (and wasn't remembered)
	if (icon_name.len + suffix.len + ".png".len > ICON_FILE_NAME_LIMIT) return NO_SUCH_ICON~;
	String file_name = string::tformat("%s%s.png", icon_name, suffix);
	if (try known = self.icons.get(file_name))
	{
		if (!known.found) return NO_SUCH_ICON~;
		return known.picture;
	}
	// why read on the render thread: once per icon (a few kilobytes), the first time it shows
	CachedIcon icon;
	String folder = itemicons::cache_folder(tmem, self.app_folder);
	String path = fs::join(tmem, folder, file_name);
	if (try bytes = fs::read_all(tmem, path))
	{
		if (try picture = png::decode_rgba(self.allocator, bytes)) icon = { .found = true, .picture = picture };
	}
	self.icons.set(file_name, icon);
	if (!icon.found) return NO_SUCH_ICON~;
	return icon.picture;
}

// ------------------------------------------------------------------------------------------------------- the log

<* Adds a line to overlay_log.txt in the overlay folder (kept short: started over past 256 KB). Zig: log. *>
fn void OverlayModel.log(&self, String format, args...) @format(1) => @pool()
{
	String path = fs::join(tmem, self.overlay_folder, LOG_FILE_NAME);
	String old = "";
	if (try size = fs::file_size(path))
	{
		if (size <= LOG_START_OVER_BYTES)
		{
			if (try text = fs::read_all(tmem, path)) old = (String)text;
		}
	}
	DString text = dstring::temp(old);
	text.appendf(format, ...args);
	text.append("\n");
	(void)fs::write_all(path, text.str_view());
}

<* The name Zig's @errorName gave an fs failure ("AccessDenied"), as the log and the status line print it. *>
fn String zig_error_name(fault failure)
{
	switch (failure)
	{
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::IO_FAILED: return "IoFailed";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		case mem::OUT_OF_MEMORY: return "OutOfMemory";
		default: return "Unexpected";
	}
}
