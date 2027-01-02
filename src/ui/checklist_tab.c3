// The window's Checklist tab (src/ui/pages/checklist.xml): a tracker for the seed being played.
// Translated from the Zig reference's src/ui/ChecklistTab.zig (row 116).
//
// Model, update, view (AGENTS.md's ELM pattern):
// - Model: the seed's checklist (core/seedchecklist: its checks by area, which are done, the item tracker) and the
//   areas of the scanned game's locations. The seed is the one switched on in the output folder (the ▶ seed of the
//   General Settings tab's seed list, the one Launch Game plays).
// - Update: `update` takes a `ChecklistMessage` (a check double-clicked, a tracker button clicked, the notes edited, a
//   reload, the tab opened, a new scan), changes the model and saves it to checklist.toml in the seed's folder. The
//   notes are saved once typing has paused for a second (the timer), not on every key.
// - Track save: with the switch on, the timer looks at the seed's saves once a second (gamesave::SaveWatcher: every
//   slot, each read once the game has finished writing it) and marks what they hold (SeedChecklist.apply_game_save).
//   It never switches itself off: a save or checklist.toml that can't be read now is read again at the next look, and
//   a failure goes to the error log (core/error_context) and the seed line.
// - View: `show_all` writes the model into the page's widgets: one list row per area heading and per check (the rows
//   are the only part made at run time), the seed line, the notes and each tracker icon.
// - Tracker icons: each entry is a Custom widget of checklist.xml that draws the game's icon of its tier (gray while
//   not found yet; a count in its corner for tokens, bottles and keys), from the PNGs Scan Game takes from the game
//   (game/itemicons); without them it draws the entry's initials. A left click steps it up, a right click back. The
//   Icon size slider sets how big they are (16..128 pixels, 32 to start).
// - In-game overlay: Install to game puts the same checklist into Longshot or Triforce (platform/overlayinstall,
//   src/overlay). The game and the tab share checklist.toml: the timer reads it again when the overlay wrote it (its
//   modification time changed), and each scan writes checklist_locations.tsv next to the program for the overlay
//   (each check's area and placed objects).
// - Overlay keys: the two key pickers set the overlay's keys in overlay_settings.toml (platform/overlay_settings,
//   shared with the overlay, which reads the file again while the game runs). Insert and Esc are never offered: they
//   open Longshot's own menu. A refused choice goes to the error box and the picker goes back; a key Longshot also uses
//   is taken with a warning beside the pickers.
//
// The texts and decisions that need no Raven widget are plain functions at the end of the file (the tests check them
// against the frozen Zig code: test/ui/checklist_tab_test.c3).
module goggles::ui::checklist_tab;
import raven, goggles::ui::app, goggles::ui::themes, goggles::ui::tab_bar;
import goggles::core::seedchecklist, goggles::core::fs, goggles::core::error_context, goggles::core::error_messages;
import goggles::core::error_log, goggles::core::wyhash;
import goggles::platform::saves, goggles::platform::gamesave, goggles::platform::hardcoresaves;
import goggles::platform::overlay_settings, goggles::platform::overlayinstall, goggles::platform::host;
import goggles::platform::launcher, goggles::platform::wall_clock;
import goggles::game::itemicons;
import goggles::logic::logic;
import goggles::overlay::overlay_model;
import std::collections::list, std::collections::map, std::math;

// ------------------------------------------------------------------------------------------------- messages

<* What can happen on the tab (Zig: ChecklistTab.Message). *>
enum ChecklistMessageKind : char
{
	<* a row of the check list was double-clicked (`row_index`; -1 for none) *>
	CHECK_ROW_ACTIVATED,
	<* tracker entry `entry_index` (into seedchecklist::TRACKER_ENTRIES) was left-clicked: one tier up *>
	TRACKER_CLICKED,
	<* tracker entry `entry_index` was right-clicked: one tier back *>
	TRACKER_STEPPED_BACK,
	<* the Icon size slider moved (`icon_size`, pixels) *>
	ICON_SIZE_CHANGED,
	<* the notes box was edited (`text`: its whole text, valid during the call) *>
	NOTES_EDITED,
	<* the window's timer (every 0.1 s): saves edited notes once typing has paused *>
	TIMER_TICKED,
	<* Reload: read the seed switched on now, and its files, again *>
	RELOAD_REQUESTED,
	<* the tab was opened, or the seed list changed: load the seed switched on if it's another one *>
	ACTIVE_SEED_MAY_HAVE_CHANGED,
	<* a scan found the game's location areas (`location_areas` holds them now) *>
	LOCATION_AREAS_CHANGED,
	<* the area filter's text changed (`text`, valid during the call) *>
	AREA_FILTER_CHANGED,
	<* Collapse All (`on` true) or Expand All (`on` false) *>
	ALL_AREAS_COLLAPSED,
	<* the Track save switch was turned on or off (`on`) *>
	TRACK_SAVE_SWITCHED,
	<* the Reachable only switch was turned on or off (`on`) *>
	REACHABLE_ONLY_SWITCHED,
	<* Install to game: put the in-game overlay into the game of the output folder *>
	INSTALL_OVERLAY_REQUESTED,
	<* an overlay key picker (`slot`) chose a key (`item_index` into overlay_settings::HOTKEY_NAMES; -1 for none) *>
	OVERLAY_KEY_CHOSEN,
	<* the Archipelago tab (Debug builds): the room's checks and the items it sent for the slot seed in folder `text`
	   (`room`, valid during the call) *>
	ARCHIPELAGO_ROOM_CHANGED,
}

<* A message and its payload (Zig: the union's fields); only the fields its kind names are read. *>
struct ChecklistMessage
{
	ChecklistMessageKind kind;
	int row_index;
	usz entry_index;
	float icon_size;
	String text;
	bool on;
	HotkeySlot slot;
	int item_index;
	ArchipelagoRoomState room;
}

// ----------------------------------------------------------------------------------------------------- model

<* What a row of the check list shows (Zig: ListRow, a union). *>
enum ListRowKind : char
{
	<* `index` is into the checklist's areas *>
	AREA_HEADING,
	<* `index` is into the checklist's checks *>
	CHECK,
}

struct ListRow
{
	ListRowKind kind;
	usz index;
}

<* A file's modification time as last seen, or none (Zig: `?i96`, compared with std.meta.eql: none equals none). *>
struct SeenTime
{
	bool known;
	int128 nanoseconds;
}

const SeenTime NO_TIME = { false, 0 };

fn bool SeenTime.equals(self, SeenTime other)
{
	if (self.known != other.known) return false;
	return !self.known || self.nanoseconds == other.nanoseconds;
}

<* The modification time of `path` now (none when it has none: missing, or unreadable). Zig: env.fs.mtime. *>
fn SeenTime modified_time_of(String path)
{
	int128? nanoseconds = fs::modified_time(path);
	if (catch nanoseconds) return NO_TIME;
	return { true, nanoseconds };
}

<* The Icon size slider's range and start (checklist.xml has the same). *>
const float MIN_ICON_SIZE = 16;
const float MAX_ICON_SIZE = 128;
const float DEFAULT_ICON_SIZE = 32;
<* Room around an icon inside its widget. *>
const float ICON_PADDING = 2;

<* Timer ticks (0.1 s each) between two looks at the game's save. *>
const uint SAVE_CHECK_INTERVAL_TICKS = 10;
<* Looks (of SAVE_CHECK_INTERVAL_TICKS) between two tries at loading the seed when it couldn't be loaded. *>
const uint LOOKS_PER_SEED_LOAD_RETRY = 5;
<* Timer ticks (0.1 s each) of no typing before edited notes are saved. *>
const uint NOTES_SAVE_DELAY_TICKS = 10;

<*
 Zig kept three texts in fixed buffers (bufPrint): a text longer than its buffer became a fallback literal instead.
 Their sizes, kept so the same texts come out.
*>
const usz PROBLEM_BUFFER_LEN = 512;
const usz SAVE_STATUS_BUFFER_LEN = 256;
const usz OVERLAY_KEYS_BUFFER_LEN = 256;

<* checklist.toml was written by the overlay and can't be read back (Zig: error.ChecklistProgressUnreadable). *>
excuse CHECKLIST_PROGRESS_UNREADABLE;
<* No seed is switched on in the output folder (Zig: activeSeedFolder's null). *>
excuse NO_ACTIVE_SEED;
<* The list doesn't show that area's heading (filtered out). *>
excuse NO_HEADING_ROW;

const String NO_SEED_PROBLEM @local = "No seed is switched on in the output folder. Generate one, or choose one with Play This Seed on the General Settings tab.";

struct ChecklistTab
{
	alloc::Allocator allocator;
	// widgets (checklist.xml)
	Widget page;
	ListView check_list;
	Label seed_label;
	TextEditor notes_editor;
	Checkbox track_save_switch;
	Checkbox reachable_only_switch;
	TextInput area_filter_input;
	Custom[seedchecklist::TRACKER_ENTRY_COUNT] tracker_icons;
	Slider icon_size_slider;
	Label icon_size_label;
	Label overlay_status_label;
	ComboBox overlay_trackers_key_picker;
	ComboBox overlay_menu_key_picker;
	Label overlay_keys_label;

	// the model
	<* the seed's checklist (none when `has_checklist` is false: no seed switched on, or it couldn't be read; `problem`
	   says why) *>
	SeedChecklist checklist;
	bool has_checklist;
	<* why there's no checklist (shown on the seed line). Owned. *>
	DString problem;
	<* the check list's rows, made from the checklist by `show_check_list` *>
	List{ListRow} rows;
	<* Reachable only: per check, whether the list shows it (empty while it is off), made with the rows; the headings'
	   counts and colours count the checks shown only *>
	List{bool} shown_checks;
	<* each location's hint area from the last scan (`has_location_areas` false until a scan), in `location_area_arena` *>
	LocationAreas location_areas;
	bool has_location_areas;
	<* each check's placed object (actor hashes) from the last scan, for Track save; in `location_area_arena` *>
	CheckObjectKeys check_object_keys;
	<* each check's logic rule from the last scan, for Reachable only; in `location_area_arena` *>
	CheckRules check_rules;
	DynamicArenaAllocator location_area_arena;
	<* the game is scanned once by itself, the first time the tab shows a seed and no scan was made yet *>
	bool asked_for_scan;
	<* checklist.toml couldn't be written: said once per seed *>
	bool save_warned;
	<* the notes were edited and not saved yet; `notes_quiet_ticks` counts the timer's ticks since the last edit *>
	bool notes_unsaved;
	uint notes_quiet_ticks;
	<* the check list shows only the areas whose name holds this text (any case); empty shows all. Owned. *>
	DString area_filter;
	<* Track save: which of the game's saves were read and when they were written; timer ticks since the last look *>
	SaveWatcher save_watcher;
	uint save_ticks;
	<* Hardcore's Death Erases the Save for an emulator (Fritchii and the like), which the in-game overlay can't be put
	   into: the window keeps the run's start and puts the saves back after a death, while it is open *>
	DeathWatcher death_watcher;
	<* looks since the tab was made (for the retry of a seed that couldn't be loaded) *>
	uint save_looks;
	<* a save couldn't be read: the seed line says so until a save is read again *>
	bool save_unreadable;
	<* checklist.toml couldn't be written: written again at the next look *>
	bool progress_write_failed;
	<* checklist.toml (written by the overlay) couldn't be read at this modification time: written down once, read
	   again when it changes *>
	SeenTime unreadable_progress_mtime;
	<* the last failure to load a seed written to the error log (hash of its folder and error), so a retry every few
	   seconds doesn't write it again *>
	ulong logged_load_failure;
	<* what the seed line says about Track save. Owned. *>
	DString save_status;
	<* checklist.toml's modification time when the tab last read or wrote it; another time means the in-game overlay
	   wrote it (then the tab reads it again) *>
	SeenTime known_progress_mtime;
	<* how big the tracker's icons are drawn (pixels) *>
	float icon_size;
	<* the in-game overlay's settings as overlay_settings.toml held them when last read or written here (the pickers
	   show its two keys) *>
	OverlaySettings overlay_settings;
	<* what the Overlay keys line says (a warning, or why a key was changed). Owned. *>
	DString overlay_keys_notice;
	<* the item icons' textures by file name ("Item_Hookshot.png", "Item_Hookshot_gray.png"); raven::INVALID_ID: the
	   file couldn't be loaded (looked for again after the next scan). The map copies its keys. *>
	HashMap{String, Texture} icon_textures;
}

<* Zig: init(gpa, root) App.AppError!ChecklistTab. A fault is app::WINDOW_FAILED (made with app::fail). *>
fn void? ChecklistTab.init(&self, alloc::Allocator allocator, Widget root)
{
	Custom[seedchecklist::TRACKER_ENTRY_COUNT] icons;
	foreach (usz entry_index, entry : seedchecklist::TRACKER_ENTRIES) icons[entry_index] = find_tracker_icon(root, entry.id)!;
	*self = {
		.allocator = allocator,
		.page = app::find_widget(root, "cl_page")!,
		.check_list = (ListView)app::find(root, "cl_check_list", LIST_VIEW)!,
		.seed_label = (Label)app::find(root, "cl_seed_lab", LABEL)!,
		.notes_editor = (TextEditor)app::find(root, "cl_notes", TEXT_EDITOR)!,
		.track_save_switch = (Checkbox)app::find(root, "cl_track_save", CHECKBOX)!,
		.reachable_only_switch = (Checkbox)app::find(root, "cl_reachable_only", CHECKBOX)!,
		.area_filter_input = (TextInput)app::find(root, "cl_area_filter", TEXT_INPUT)!,
		.tracker_icons = icons,
		.icon_size_slider = (Slider)app::find(root, "cl_icon_size", SLIDER)!,
		.icon_size_label = (Label)app::find(root, "cl_icon_size_lab", LABEL)!,
		.overlay_status_label = (Label)app::find(root, "cl_overlay_status_lab", LABEL)!,
		.overlay_trackers_key_picker = (ComboBox)app::find(root, "cl_overlay_trackers_key", COMBO_BOX)!,
		.overlay_menu_key_picker = (ComboBox)app::find(root, "cl_overlay_menu_key", COMBO_BOX)!,
		.overlay_keys_label = (Label)app::find(root, "cl_overlay_keys_lab", LABEL)!,
		.icon_size = DEFAULT_ICON_SIZE,
		.overlay_settings = overlay_settings::DEFAULTS,
		.known_progress_mtime = NO_TIME,
		.unreadable_progress_mtime = NO_TIME,
	};
	self.problem.init(allocator, 64);
	self.rows.init(allocator);
	self.shown_checks.init(allocator);
	self.location_area_arena.init(allocator, 64 * 1024);
	self.area_filter.init(allocator, 32);
	self.save_watcher.init(allocator);
	self.save_status.init(allocator, 64);
	self.overlay_keys_notice.init(allocator, 64);
	self.icon_textures.init(allocator);
}

<* The Custom widget cl_track_<id> of checklist.xml. *>
fn Custom? find_tracker_icon(Widget root, String entry_id) => @pool()
{
	ZString name = string::format(tmem, "cl_track_%s", entry_id).zstr_copy(tmem);
	return (Custom)app::find(root, name, CUSTOM)!;
}

<* Saves notes still waiting for their pause (the window is closing). Before `free`. Zig: saveBeforeClosing. *>
fn void save_before_closing(App* app)
{
	ChecklistTab* self = &app.checklist_tab;
	if (self.notes_unsaved) self.save_progress(app);
	self.notes_unsaved = false;
}

<* Zig: deinit. *>
fn void ChecklistTab.free(&self)
{
	if (self.has_checklist) self.checklist.free();
	self.has_checklist = false;
	self.problem.free();
	self.rows.free();
	self.shown_checks.free();
	self.area_filter.free();
	self.location_area_arena.free();
	self.has_location_areas = false;
	self.save_watcher.free();
	self.save_status.free();
	self.overlay_keys_notice.free();
	self.forget_icon_textures();
	self.icon_textures.free();
}

<* Drops every loaded icon texture (and the names of the files that couldn't be loaded). *>
fn void ChecklistTab.forget_icon_textures(&self)
{
	if (!self.icon_textures.is_initialized()) return;
	self.icon_textures.@each(; String file_name, Texture texture)
	{
		if (texture != raven::INVALID_ID) texture.destroy();
	};
	self.icon_textures.clear();
}

<* The actions of checklist.xml, the list's row colours and the tab's opening. Zig: bindActions. *>
fn void bind_actions(App* app)
{
	app.bind_action("cl.toggle_check", &on_toggle_check);
	app.bind_action("cl.reload", &on_reload);
	app.bind_action("cl.area_filter", &on_area_filter_changed);
	app.bind_action("cl.collapse_all", &on_collapse_all);
	app.bind_action("cl.expand_all", &on_expand_all);
	app.bind_action("cl.track_save", &on_track_save_switched);
	app.bind_action("cl.reachable_only", &on_reachable_only_switched);
	app.bind_action("cl.icon_size", &on_icon_size_changed);
	app.bind_action("cl.install_overlay", &on_install_overlay);
	app.bind_action("cl.overlay_trackers_key", &on_overlay_trackers_key_chosen);
	app.bind_action("cl.overlay_menu_key", &on_overlay_menu_key_chosen);
	ChecklistTab* self = &app.checklist_tab;
	// the filter follows every key typed (its OnChanged action only fires once the text is committed)
	self.area_filter_input.set_changed_callback(&on_area_filter_typed, app);
	self.icon_size_slider.set_range(MIN_ICON_SIZE, MAX_ICON_SIZE);
	self.icon_size_slider.set_value(self.icon_size);
	TrackerFeatures no_seed = {};
	foreach (usz entry_index, icon : self.tracker_icons)
	{
		icon.set_paint_callback(&paint_tracker_icon, app);
		icon.set_event_callback(&on_tracker_icon_event, app);
		icon.set_cursor(Cursor.HAND);
		// the 0.9 settings' buttons wait for a seed that has them (show_tracker_button)
		if (!no_seed.shows(entry_index)) icon.set_visibility(Visibility.COLLAPSED);
	}
	self.apply_icon_size();
	self.check_list.set_item_color_callback(&row_color, app);
	self.notes_editor.set_word_wrap(true);
	self.notes_editor.set_placeholder("Hints, barren areas, Rainbow Bridge requirements...");
	self.notes_editor.set_changed_callback(&on_notes_edited, app);
	app.main_tabs.listen(&on_tab_changed, app);
	self.load_overlay_settings(app);
	update(app, { .kind = ACTIVE_SEED_MAY_HAVE_CHANGED });
}

// ----------------------------------------------------------------------------------------------------- update

<* Changes the model by `message`, saves what changed and shows it. Zig: update. *>
fn void update(App* app, ChecklistMessage message)
{
	ChecklistTab* self = &app.checklist_tab;
	switch (message.kind)
	{
		case CHECK_ROW_ACTIVATED:
			if (!self.has_checklist) return;
			int row_index = message.row_index;
			if (row_index < 0 || row_index >= self.rows.len()) return;
			ListRow row = self.rows[row_index];
			switch (row.kind)
			{
				case AREA_HEADING:
					self.checklist.toggle_area_collapsed(row.index);
					self.save_progress(app);
					self.show_check_list(app);
					self.keep_area_heading_in_view(row.index);
				case CHECK:
					usz? tracked_entry = self.checklist.toggle_check_and_track_item(row.index);
					self.save_progress(app);
					if (self.checklist.reachable_only)
					{
						// what is reachable may have changed with the item: the list is made again
						self.show_check_list(app);
					}
					else
					{
						self.show_check_row(app, (usz)row_index, row.index);
					}
					self.show_seed_line(app);
					if (try tracked_entry) self.show_tracker_button(app, tracked_entry);
			}
		case TRACKER_CLICKED:
			if (!self.has_checklist) return;
			self.checklist.step_tracker(message.entry_index);
			self.save_progress(app);
			self.show_tracker_button(app, message.entry_index);
			if (self.checklist.reachable_only) self.show_check_list(app);
		case TRACKER_STEPPED_BACK:
			if (!self.has_checklist) return;
			self.checklist.step_tracker_back(message.entry_index);
			self.save_progress(app);
			self.show_tracker_button(app, message.entry_index);
			if (self.checklist.reachable_only) self.show_check_list(app);
		case ICON_SIZE_CHANGED:
			self.icon_size = icon_size_from_slider(message.icon_size);
			self.apply_icon_size();
		case NOTES_EDITED:
			if (!self.has_checklist) return;
			self.checklist.set_notes(message.text);
			self.notes_unsaved = true;
			self.notes_quiet_ticks = 0;
		case TIMER_TICKED:
			self.save_ticks += 1;
			if (self.save_ticks >= SAVE_CHECK_INTERVAL_TICKS)
			{
				self.save_ticks = 0;
				self.save_looks += 1; // wraps, as Zig's +%=
				if (!self.has_checklist && self.save_looks % LOOKS_PER_SEED_LOAD_RETRY == 0) self.retry_loading_seed(app);
				if (self.progress_write_failed) self.save_progress(app);
				self.follow_progress_written_by_overlay(app);
				self.follow_game_save(app, false);
				self.follow_hardcore_death_on_emulator(app);
			}
			if (!self.notes_unsaved) return;
			self.notes_quiet_ticks += 1;
			if (self.notes_quiet_ticks < NOTES_SAVE_DELAY_TICKS) return;
			self.notes_unsaved = false;
			self.save_progress(app);
		case RELOAD_REQUESTED:
			self.load_active_seed(app);
			self.show_all(app);
		case ACTIVE_SEED_MAY_HAVE_CHANGED:
			// the overlay's Settings window may have changed its keys since
			self.load_overlay_settings(app);
			if (self.shows_active_seed(app)) return;
			self.load_active_seed(app);
			self.show_all(app);
		case AREA_FILTER_CHANGED:
			self.area_filter.clear();
			self.area_filter.append(message.text.trim(" \t"));
			self.show_check_list(app);
		case TRACK_SAVE_SWITCHED:
			if (!self.has_checklist)
			{
				self.track_save_switch.set_checked(false);
				return;
			}
			self.checklist.track_save = message.on;
			self.save_progress(app);
			self.save_watcher.forget();
			self.save_status.clear();
			if (message.on)
			{
				self.scan_once_for_areas(app);
				self.follow_game_save(app, true);
			}
			self.show_seed_line(app);
		case REACHABLE_ONLY_SWITCHED:
			if (!self.has_checklist)
			{
				self.reachable_only_switch.set_checked(false);
				return;
			}
			self.checklist.reachable_only = message.on;
			self.save_progress(app);
			if (message.on) self.scan_once_for_areas(app);
			self.show_check_list(app);
			self.show_seed_line(app);
		case ALL_AREAS_COLLAPSED:
			if (!self.has_checklist) return;
			self.checklist.set_all_areas_collapsed(message.on);
			self.save_progress(app);
			self.show_check_list(app);
		case INSTALL_OVERLAY_REQUESTED:
			self.install_overlay(app);
		case OVERLAY_KEY_CHOSEN:
			self.choose_overlay_key(app, message.slot, message.item_index);
		case ARCHIPELAGO_ROOM_CHANGED:
			self.apply_archipelago_room(app, message.text, message.room);
		case LOCATION_AREAS_CHANGED:
			// a scan may have just taken the icons from the game: look for the files that were missing again
			self.forget_icon_textures();
			foreach (icon : self.tracker_icons) icon.invalidate();
			if (!self.has_checklist) return;
			self.load_active_seed(app);
			self.show_all(app);
	}
}

<* True when the checklist shown is the seed switched on now. *>
fn bool ChecklistTab.shows_active_seed(&self, App* app) => @pool()
{
	if (!self.has_checklist) return false;
	String? folder = active_seed_folder(app, tmem);
	if (catch folder) return false;
	return fs::same_path(self.checklist.seed_folder, folder);
}

<* True when a seed is switched on in the output folder. *>
fn bool has_active_seed(App* app) => @pool()
{
	return @ok(active_seed_folder(app, tmem));
}

<* The strings per location of app::location_area_list: name, hint area key, object hashes, logic rule. *>
const usz LOCATION_FIELD_COUNT = 4;

<*
 Zig: takeLocationAreas(app, location_triples). The scanned game's locations: four strings per location (name, hint
 area key or "", object hashes joined by ",", logic rule; app::location_area_list). The strings stay the caller's:
 copied.
*>
fn void take_location_areas(App* app, String[] location_fields)
{
	ChecklistTab* self = &app.checklist_tab;
	@pool()
	{
		// the first three fields are Zig's triples; the rules are kept apart (Reachable only, the overlay's fourth
		// column)
		usz location_count = location_fields.len / LOCATION_FIELD_COUNT;
		String[] location_triples = alloc::new_array(tmem, String, (sz)(location_count * 3));
		String[] rule_texts = alloc::new_array(tmem, String, (sz)location_count);
		for (usz index = 0; index < location_count; index++)
		{
			String[] fields = location_fields[index * LOCATION_FIELD_COUNT:LOCATION_FIELD_COUNT];
			location_triples[index * 3:3] = fields[:3];
			rule_texts[index] = fields[3];
		}
		self.has_location_areas = false;
		self.location_area_arena.reset();
		read_location_triples(&self.location_area_arena, location_triples, &self.location_areas, &self.check_object_keys);
		read_location_rules(&self.location_area_arena, location_triples, rule_texts, &self.check_rules);
		self.has_location_areas = true;
		write_locations_for_overlay(app, location_triples, rule_texts);
	};
	update(app, { .kind = LOCATION_AREAS_CHANGED });
}

<*
 checklist_locations.tsv next to the program: the scan's locations for the in-game overlay, which can't scan the game
 itself. Only written down when it fails: the tab works without it.
*>
fn void write_locations_for_overlay(App* app, String[] location_triples, String[] rule_texts) => @pool()
{
	String path = fs::join(tmem, app.environment.app_dir, overlayinstall::LOCATIONS_FILE_NAME);
	String text = overlayinstall::locations_text(tmem, location_triples, rule_texts);
	if (catch failure = fs::write_atomic(path, text))
	{
		app.log_error(error_context::make(failure, "Checklist overlay").with_detail(path));
	}
}

<*
 Install to game: the overlay goes into the Longshot or Triforce game whose mods folder is the output folder. What
 happened is said beside the button; a failure also in the error box.
*>
fn void ChecklistTab.install_overlay(&self, App* app) => @pool()
{
	LaunchPaths launch_paths = {
		.longshot = app.longshot_path,
		.emulator = app.emulator_path,
		.emulator_game = app.emulator_game_path,
	};
	InstallReport? report = overlayinstall::install(tmem, app.environment, app.out_path, launch_paths);
	if (catch failure = report)
	{
		self.overlay_status_label.set_text(app.fmt_z("Not installed: %s", error_messages::plain_message_for(failure).what_happened));
		ErrorContext context = error_context::make(failure, "Checklist overlay").with_detail(app.fmt_z("Output folder: %s", app.out_path).str_view());
		app.report_error("Couldn't install the in-game overlay (it only works with Longshot or Triforce)", context);
		return;
	}
	String trackers_key = self.overlay_settings.hotkey_name(TRACKERS).str_view();
	InstallStatus status = install_status_texts(tmem, report, trackers_key, host::HOST_SYSTEM);
	self.overlay_status_label.set_text(app.z(status.label_text));
	app.write(status.log_line);
	// the overlay sorts the checks by the scan's areas: scanned once now if it never was
	self.scan_once_for_areas(app);
}

<*
 Reads overlay_settings.toml (next to the program) into the model and shows its keys. A file naming Insert or Esc
 (Insert was the bar's key before Longshot's menu took it) is read with that key's default, and the line beside the
 pickers says so. A missing file is the defaults.
*>
fn void ChecklistTab.load_overlay_settings(&self, App* app) => @pool()
{
	String path = fs::join(tmem, app.environment.app_dir, overlayinstall::SETTINGS_FILE_NAME);
	String text = read_text_or_empty(path);
	self.overlay_settings = overlay_settings::from_text(tmem, text);
	if (overlay_settings::names_longshot_menu_key(tmem, text))
	{
		set_owned_text(&self.overlay_keys_notice, longshot_menu_key_notice(tmem, self.overlay_settings));
	}
	self.show_overlay_keys(app);
}

<*
 A key picker chose item `item_index`: the key is checked (OverlaySettings.with_hotkey) and saved to
 overlay_settings.toml, the rest of the file as it is on disk now (the overlay may have changed it). A refused key or a
 file that can't be written goes to the error box and the pickers show the keys kept.
*>
fn void ChecklistTab.choose_overlay_key(&self, App* app, HotkeySlot slot, int item_index) => @pool()
{
	if (item_index < 0 || item_index >= overlay_settings::HOTKEY_NAMES.len) return;
	String chosen_name = overlay_settings::HOTKEY_NAMES[item_index].str_view();
	// set_selected (show_overlay_keys) may report the key already shown: nothing to do then
	if (chosen_name == self.overlay_settings.hotkey_name(slot).str_view()) return;
	String path = fs::join(tmem, app.environment.app_dir, overlayinstall::SETTINGS_FILE_NAME);
	OverlaySettings on_disk = overlay_settings::from_text(tmem, read_text_or_empty(path));
	HotkeyChange? changed = on_disk.with_hotkey(slot, chosen_name);
	if (catch refusal = changed)
	{
		set_owned_text(&self.overlay_keys_notice, refused_key_notice(tmem, chosen_name, refusal));
		self.show_overlay_keys(app);
		ErrorContext context = error_context::make(refusal, "Checklist overlay keys").with_detail(app.fmt_z("Key chosen: %s", chosen_name).str_view());
		app.report_error("Couldn't use that key for the in-game overlay", context);
		return;
	}
	DString text = changed.settings.to_text(tmem);
	// its own temporary file: the overlay may be writing overlay_settings.toml at the same moment
	if (catch failure = fs::write_atomic_through(path, text.str_view(), ".window.tmp"))
	{
		self.show_overlay_keys(app);
		ErrorContext context = error_context::make(failure, "Checklist overlay keys").with_detail(path);
		app.report_error("Couldn't save the in-game overlay's keys", context);
		return;
	}
	self.overlay_settings = changed.settings;
	set_owned_text(&self.overlay_keys_notice, saved_keys_notice(tmem, changed));
	ZString trackers_key = changed.settings.hotkey_name(TRACKERS);
	ZString menu_key = changed.settings.hotkey_name(MENU);
	app.write_fmt("Checklist: the in-game overlay's keys are now %s (Checks and Items) and %s (bar and Settings)", trackers_key, menu_key);
	self.show_overlay_keys(app);
}

<* The pickers show the model's two keys, and the line beside them its notice. *>
fn void ChecklistTab.show_overlay_keys(&self, App* app)
{
	self.overlay_trackers_key_picker.set_selected((CInt)self.overlay_settings.hotkey_index);
	self.overlay_menu_key_picker.set_selected((CInt)self.overlay_settings.menu_hotkey_index);
	self.overlay_keys_label.set_text(app.z(self.overlay_keys_notice.str_view()));
}

<*
 When checklist.toml was written by someone else since the tab last read or wrote it (the in-game overlay), the seed
 is read again, so both show the same. Not while notes typed here are waiting to be saved, nor while this tab's own
 write is waiting to be tried again. When the file can't be read right now, the checklist shown stays (it is never
 started over here) and the next look tries again.
*>
fn void ChecklistTab.follow_progress_written_by_overlay(&self, App* app) => @pool()
{
	if (self.notes_unsaved || self.progress_write_failed) return;
	if (!self.has_checklist) return;
	String seed_folder = self.checklist.seed_folder;
	String path = fs::join(tmem, seed_folder, seedchecklist::PROGRESS_FILE_NAME);
	SeenTime mtime = modified_time_of(path);
	if (mtime.equals(self.known_progress_mtime)) return;

	SeedChecklist? reloaded = seedchecklist::load_from_seed_folder(self.allocator, seed_folder, self.areas_or_null());
	if (catch failure = reloaded)
	{
		self.note_unreadable_progress(app, mtime, failure, seed_folder);
		return;
	}
	if (!reloaded.load_progress())
	{
		reloaded.free();
		self.note_unreadable_progress(app, mtime, CHECKLIST_PROGRESS_UNREADABLE, path);
		return;
	}
	self.checklist.free();
	self.checklist = reloaded;
	self.known_progress_mtime = mtime;
	self.unreadable_progress_mtime = NO_TIME;
	// the overlay's file may lack what this tab took from the game's saves meanwhile: they are applied again
	self.save_watcher.forget();
	self.show_all(app);
}

<*
 checklist.toml (or the seed) couldn't be read again after the overlay wrote it: written to the error log once per
 change of the file; the tab keeps what it shows and tries again at the next look.
*>
fn void ChecklistTab.note_unreadable_progress(&self, App* app, SeenTime mtime, fault failure, String detail)
{
	if (mtime.equals(self.unreadable_progress_mtime)) return;
	self.unreadable_progress_mtime = mtime;
	app.log_error(error_context::make(failure, "Checklist").with_detail(app.fmt_z("%s: the in-game overlay changed it and it can't be read right now; the tab keeps what it shows and reads it again when it changes", detail).str_view()));
}

<*
 The seed couldn't be loaded (or none was switched on): tried again every few seconds, so a file the game or the
 overlay had open for a moment doesn't leave the tab without a checklist (and Track save stopped) for good.
*>
fn void ChecklistTab.retry_loading_seed(&self, App* app)
{
	if (!has_active_seed(app)) return;
	self.load_active_seed(app);
	if (self.has_checklist) self.show_all(app);
}

<* Remembers checklist.toml's time now (after the tab read or wrote it). *>
fn void ChecklistTab.remember_progress_time(&self) => @pool()
{
	if (!self.has_checklist) return;
	self.known_progress_mtime = modified_time_of(fs::join(tmem, self.checklist.seed_folder, seedchecklist::PROGRESS_FILE_NAME));
}

<* The scan's location areas, or null before any scan. *>
fn LocationAreas* ChecklistTab.areas_or_null(&self) => self.has_location_areas ? &self.location_areas : null;

<* The scan's logic rule per check, or null before any scan. *>
fn CheckRules* ChecklistTab.rules_or_null(&self) => self.has_location_areas ? &self.check_rules : null;

<* The scan's placed objects per check, or null before any scan. *>
fn CheckObjectKeys* ChecklistTab.object_keys_or_null(&self) => self.has_location_areas ? &self.check_object_keys : null;

<*
 Track save: when the switch is on, reads every save of the seed the game finished writing since the last look
 (`force`: all of them again) and marks what they hold; saves and shows what changed. Says on the seed line what it
 follows. Nothing here switches Track save off: what fails is tried again at the next look.
*>
fn void ChecklistTab.follow_game_save(&self, App* app, bool force) => @pool()
{
	if (!self.has_checklist) return;
	if (!self.checklist.track_save) return;
	if (force) self.save_watcher.forget();
	String out = app.out_path.trim(" \t");
	SaveTarget? target = saves::target_for(tmem, app.environment, out);
	if (catch target)
	{
		self.set_save_status(app, "Track save: the output folder isn't a Longshot or emulator mods folder");
		return;
	}
	SaveLook found = self.save_watcher.look(tmem, target, fs::basename(self.checklist.seed_folder), wall_clock::now_nanoseconds());
	String slot_name = found.newest_slot_name;
	if (slot_name.len == 0)
	{
		self.set_save_status(app, "Track save: no save of this seed yet");
		return;
	}
	if (found.unreadable_path.len > 0)
	{
		self.save_unreadable = true;
		app.log_error(error_context::make(gamesave::NOT_A_GAME_SAVE, "Checklist Track save").with_detail(app.fmt_z("%s isn't a save Track save can read; it is read again when the game writes it again", found.unreadable_path).str_view()));
	}
	else if (found.written_saves.len > 0)
	{
		self.save_unreadable = false;
	}

	CheckObjectKeys* keys = self.object_keys_or_null();
	char[seedchecklist::TRACKER_ENTRY_COUNT] levels_before = self.checklist.tracker_levels;
	usz newly_done = 0;
	usz unmarked = 0;
	// oldest write first; a copy of a slot that didn't change (Longshot copying save folders) is skipped, so an older
	// run in another slot can't come back over the one being played
	foreach (&written : found.written_saves)
	{
		if (!written.contents_changed) continue;
		SaveFollowed followed = self.checklist.follow_game_save(&written.save, keys);
		newly_done += followed.newly_done;
		unmarked += followed.unmarked;
	}
	bool tracker_changed = levels_before != self.checklist.tracker_levels;
	self.set_save_status(app, track_save_status_text(tmem, slot_name, self.save_unreadable, keys != null));
	if (newly_done > 0 || unmarked > 0 || tracker_changed)
	{
		self.save_progress(app);
		// Reachable only: the items just marked may reach more checks, so the list is made again
		if (self.checklist.reachable_only)
		{
			self.show_check_list(app);
		}
		else
		{
			self.show_check_row_texts(app);
		}
		for (usz entry_index = 0; entry_index < seedchecklist::TRACKER_ENTRY_COUNT; entry_index++) self.show_tracker_button(app, entry_index);
		if (unmarked > 0) app.write_fmt("Checklist: the game's save (%s) went back to an earlier point of the run: %d check(s) unmarked.", slot_name, unmarked);
		if (newly_done > 0) app.write_fmt("Checklist: the game's save (%s) marked %d more check(s) done.", slot_name, newly_done);
	}
	self.show_seed_line(app);
}

<*
 What an Archipelago room says about its slot seed in `seed_folder` (seedchecklist_archipelago.c3): marked in the
 checklist shown when it is that seed, else in the seed's own checklist.toml (read, marked, written), so the in-game
 overlay, which follows that file, shows it either way. A file that can't be read or written now is tried again with
 the room's next news (the Archipelago tab sends it again until it is applied).
*>
fn void ChecklistTab.apply_archipelago_room(&self, App* app, String seed_folder, ArchipelagoRoomState room) => @pool()
{
	if (self.has_checklist && fs::same_path(self.checklist.seed_folder, seed_folder))
	{
		// the overlay's newer file first, so what it marked isn't written over
		self.follow_progress_written_by_overlay(app);
		if (!self.checklist.apply_archipelago_room(room)) return;
		self.save_progress(app);
		self.show_all(app);
		return;
	}
	SeedChecklist? loaded = seedchecklist::load_from_seed_folder(self.allocator, seed_folder, self.areas_or_null());
	if (catch loaded) return;
	defer loaded.free();
	if (!loaded.load_progress()) return;
	if (!loaded.apply_archipelago_room(room)) return;
	(void)loaded.save_progress(WINDOW);
}

<* The seed line's Track save part (cut to a short text when too long, as Zig's buffer did); shown when it changed. *>
fn void ChecklistTab.set_save_status(&self, App* app, String text)
{
	String bounded = bounded_text(text, SAVE_STATUS_BUFFER_LEN, "Track save");
	if (bounded == self.save_status.str_view()) return;
	self.save_status.clear();
	self.save_status.append(bounded);
	self.show_seed_line(app);
}

<* Reads the seed switched on now (its spoiler log and checklist.toml) into the model. *>
fn void ChecklistTab.load_active_seed(&self, App* app) => @pool()
{
	// notes still waiting for their pause go to the seed they were written for
	if (self.notes_unsaved) self.save_progress(app);
	self.notes_unsaved = false;
	if (self.has_checklist) self.checklist.free();
	self.has_checklist = false;
	self.save_warned = false;
	String? folder = active_seed_folder(app, tmem);
	if (catch folder)
	{
		self.problem.clear();
		self.problem.append(NO_SEED_PROBLEM);
		return;
	}
	SeedChecklist? loaded = seedchecklist::load_from_seed_folder(self.allocator, folder, self.areas_or_null());
	if (catch failure = loaded)
	{
		// a seed made without a spoiler log is no error (the tab says what to do); the others are written down, once
		// per seed and error (the timer tries again every few seconds)
		ulong failure_hash = load_failure_hash(failure, folder);
		if (failure != seedchecklist::SPOILER_MISSING && failure_hash != self.logged_load_failure)
		{
			self.logged_load_failure = failure_hash;
			app.log_error(error_context::make(failure, "Checklist").with_detail(folder));
		}
		self.problem.clear();
		self.problem.append(load_problem_text(tmem, failure, fs::basename(folder)));
		return;
	}
	bool progress_read = loaded.load_progress();
	if (!progress_read) app.write_fmt("Checklist: %s couldn't be read; starting this seed's checklist over (the file is replaced on the next change).", seedchecklist::PROGRESS_FILE_NAME);
	self.checklist = loaded;
	self.has_checklist = true;
	self.problem.clear();
	self.logged_load_failure = 0;
	self.unreadable_progress_mtime = NO_TIME;
	self.save_watcher.forget();
	self.save_unreadable = false;
	self.save_status.clear();
	self.remember_progress_time();
	self.scan_once_for_areas(app);
}

<*
 Without a scan, checks are sorted by what their names say only: the first time a seed is shown, the game is scanned
 by itself (when its path is set and it can be read), so every check goes under its own area.
*>
fn void ChecklistTab.scan_once_for_areas(&self, App* app)
{
	if (self.asked_for_scan || self.has_location_areas) return;
	self.asked_for_scan = true;
	if (app.start_quiet_scan()) app.write("Checklist: scanning the game to sort the checks into their areas...");
}

<*
 Writes checklist.toml. When it can't be written (the overlay or a virus scanner has it open for a moment), the timer
 writes it again at the next look, so nothing marked is lost.
*>
fn void ChecklistTab.save_progress(&self, App* app) => @pool()
{
	if (!self.has_checklist) return;
	defer self.remember_progress_time();
	self.progress_write_failed = false;
	if (catch failure = self.checklist.save_progress(WINDOW))
	{
		self.progress_write_failed = true;
		String seed_folder = self.checklist.seed_folder;
		ErrorContext context = error_context::make(failure, "Checklist").with_detail(app.fmt_z("%s couldn't be saved in %s: your checklist progress since the last save will be lost.", seedchecklist::PROGRESS_FILE_NAME, seed_folder).str_view());
		// saved after every change: the box comes once per seed, the log gets every time
		if (self.save_warned)
		{
			app.log_error(context);
			return;
		}
		self.save_warned = true;
		DString error_name;
		error_name.init(tmem, 32);
		error_log::append_zig_error_name(&error_name, failure);
		app.write_fmt("Checklist: couldn't save %s in %s (%s).", seedchecklist::PROGRESS_FILE_NAME, seed_folder, error_name.str_view());
		app.report_error("Couldn't save the checklist", context);
	}
}

<*
 Hardcore's Death Erases the Save on an emulator (platform/hardcoresaves): when the seed switched on was made with it,
 keeps the start of its run and puts its saves back to it after a death. Only for an emulator's mods folder: in
 Longshot and Triforce the in-game overlay does it (both at once could copy the same files at the same moment). Done
 whether Track save is on or not; what fails is tried again at the next look.
*>
fn void ChecklistTab.follow_hardcore_death_on_emulator(&self, App* app) => @pool()
{
	String out = app.out_path.trim(" \t");
	if (out.len == 0) return;
	SaveTarget? target = saves::target_for(tmem, app.environment, out);
	if (catch target) return;
	if (target.kind != EMULATOR) return;
	String? seed_folder = active_seed_folder(app, tmem);
	if (catch seed_folder) return;
	DeathLook result = self.death_watcher.look(tmem, target, seed_folder, wall_clock::now_nanoseconds());
	String seed_name = fs::basename(seed_folder);
	if (result.snapshots_taken > 0) app.write_fmt("Hardcore: the start of %s's run is kept. If Link dies, every save of this seed goes back to it.", seed_name);
	if (result.replaced_files > 0) app.write_fmt("Hardcore: Link died. Every save of %s is back at the start of the run (%d files).", seed_name, result.replaced_files);
	if (result.deleted_files > 0) app.write_fmt("Hardcore: Link died. %d save files of %s were deleted (no start of the run was kept).", result.deleted_files, seed_name);
	if (result.failed_files > 0) app.write_fmt("Hardcore: %d save files of %s couldn't be put back yet; trying again.", result.failed_files, seed_name);
}

<* The folder of the seed switched on in the output folder (the newest, if somehow more than one is), in `allocator`. *>
fn String? active_seed_folder(App* app, alloc::Allocator allocator)
{
	String out = app.out_path.trim(" \t");
	if (out.len == 0) return NO_ACTIVE_SEED~;
	SaveTarget? target = saves::target_for(allocator, app.environment, out);
	if (catch target) return NO_ACTIVE_SEED~;
	foreach (seed : saves::seeds(allocator, target))
	{
		if (seed.on) return seed.folder;
	}
	return NO_ACTIVE_SEED~;
}

<* The whole file at `path` as text, or "" when it can't be read (Zig: `readAll(...) catch ""`). *>
fn String read_text_or_empty(String path)
{
	char[]? data = fs::read_all(tmem, path);
	if (catch data) return "";
	return (String)data;
}

// ------------------------------------------------------------------------------------------------------- view

<* Shows the whole model. *>
fn void ChecklistTab.show_all(&self, App* app)
{
	self.show_seed_line(app);
	self.show_notes(app);
	self.show_track_save_switch();
	self.show_reachable_only_switch();
	self.show_check_list(app);
	for (usz entry_index = 0; entry_index < seedchecklist::TRACKER_ENTRY_COUNT; entry_index++) self.show_tracker_button(app, entry_index);
}

fn void ChecklistTab.show_seed_line(&self, App* app)
{
	if (!self.has_checklist)
	{
		self.seed_label.set_text(app.z(self.problem.str_view()));
		return;
	}
	String text = seed_line_text(app.frame_allocator(), &self.checklist, self.has_location_areas, self.save_status.str_view());
	if (self.checklist.reachable_only)
	{
		String reachable_note = self.checklist.reachable_filter(self.rules_or_null()).note();
		if (reachable_note.len > 0) text = string::format(app.frame_allocator(), "%s   ·   %s", text, reachable_note);
	}
	self.seed_label.set_text(app.z(text));
}

<* The Track save switch: the seed's setting, off and disabled without a seed. *>
fn void ChecklistTab.show_track_save_switch(&self)
{
	if (!self.has_checklist)
	{
		self.track_save_switch.set_checked(false);
		self.track_save_switch.set_enabled(false);
		return;
	}
	self.track_save_switch.set_enabled(true);
	self.track_save_switch.set_checked(self.checklist.track_save);
}

<* The Reachable only switch: the seed's setting, off and disabled without a seed. *>
fn void ChecklistTab.show_reachable_only_switch(&self)
{
	self.reachable_only_switch.set_enabled(self.has_checklist);
	self.reachable_only_switch.set_checked(self.has_checklist && self.checklist.reachable_only);
}

<* The notes box: the seed's notes, or empty and read-only without a seed. *>
fn void ChecklistTab.show_notes(&self, App* app)
{
	if (!self.has_checklist)
	{
		self.notes_editor.set_text("");
		self.notes_editor.set_read_only(true);
		return;
	}
	self.notes_editor.set_read_only(false);
	// set_text doesn't call the changed callback, so showing the notes doesn't count as an edit
	self.notes_editor.set_text(app.z(self.checklist.notes.str_view()));
}

<*
 The rows: a heading per area ("▾ Kokiri Forest   3 / 12"), then its checks unless it's collapsed; only the areas the
 filter lets through.
*>
fn void ChecklistTab.show_check_list(&self, App* app)
{
	self.check_list.clear_items();
	self.rows.clear();
	self.shown_checks.clear();
	if (!self.has_checklist) return;
	if (self.checklist.reachable_only)
	{
		foreach (check : self.checklist.checks) self.shown_checks.push(true);
		self.checklist.mark_shown_checks(self.rules_or_null(), self.shown_checks.array_view());
	}
	bool[] shown_checks = self.shown_checks.array_view();
	list_rows(&self.checklist, self.area_filter.str_view(), &self.rows, shown_checks);
	alloc::Allocator frame_memory = app.frame_allocator();
	foreach (row : self.rows)
	{
		String text = row_text(frame_memory, &self.checklist, row, shown_checks);
		self.check_list.add_item(app.z(text));
	}
}

<*
 After an area was collapsed or expanded (the list is made again): its heading stays in view. Why not selected too:
 selecting a row from code can count as activating it, which would collapse or expand the area again.
*>
fn void ChecklistTab.keep_area_heading_in_view(&self, usz area_index)
{
	usz? row_index = heading_row_of_area(self.rows.array_view(), area_index);
	if (try row_index) self.check_list.scroll_to_item((CInt)row_index);
}

<* Every row's text again, in place (after Track save marked checks): the list keeps its scroll position. *>
fn void ChecklistTab.show_check_row_texts(&self, App* app)
{
	if (!self.has_checklist) return;
	foreach (usz row_index, row : self.rows)
	{
		self.check_list.set_item_text((CInt)row_index, app.z(row_text(app.frame_allocator(), &self.checklist, row)));
	}
}

<* After a check was toggled: its row, and its area's heading row (the count). *>
fn void ChecklistTab.show_check_row(&self, App* app, usz row_index, usz check_index)
{
	if (!self.has_checklist) return;
	Check check = self.checklist.checks[check_index];
	alloc::Allocator frame_memory = app.frame_allocator();
	self.check_list.set_item_text((CInt)row_index, app.z(check_text(frame_memory, check)));
	usz heading_row = heading_row_above(self.rows.array_view(), row_index);
	self.check_list.set_item_text((CInt)heading_row, app.z(heading_text(frame_memory, self.checklist.areas[check.area_index])));
}

<*
 A tracker icon: its tooltip says what it shows now ("Hookshot: ✓ Longshot"), and it is drawn again. A button the
 seed doesn't have (the Ladder without Climbing Requires the Ladder; every such button without a seed) is collapsed.
*>
fn void ChecklistTab.show_tracker_button(&self, App* app, usz entry_index)
{
	Custom icon = self.tracker_icons[entry_index];
	defer icon.invalidate();
	TrackerEntry entry = seedchecklist::TRACKER_ENTRIES[entry_index];
	TrackerFeatures features = self.has_checklist ? self.checklist.features : {};
	icon.set_visibility(features.shows(entry_index) ? Visibility.VISIBLE : Visibility.COLLAPSED);
	if (!self.has_checklist)
	{
		icon.set_tooltip(app.z(entry.label));
		return;
	}
	alloc::Allocator frame_memory = app.frame_allocator();
	String text = self.checklist.tracker_text(frame_memory, entry_index);
	icon.set_tooltip(app.z(tracker_tooltip_text(frame_memory, entry_index, text)));
}

<* Every tracker icon's widget at the slider's size, and the size beside the slider. *>
fn void ChecklistTab.apply_icon_size(&self)
{
	float side = self.icon_size + 2 * ICON_PADDING;
	foreach (icon : self.tracker_icons)
	{
		icon.set_min_size(side, side);
		icon.set_max_size(side, side);
		icon.invalidate();
	}
	@pool()
	{
		self.icon_size_label.set_text(icon_size_label_text(tmem, self.icon_size).zstr_copy(tmem));
	};
}

<*
 The texture of icon file `<icon_name>.png` (or its `_gray` copy) in the icon cache, loaded the first time;
 raven::INVALID_ID when there is no such file yet (no scan) or it can't be read.
*>
fn Texture ChecklistTab.icon_texture(&self, App* app, String icon_name, bool gray) => @pool()
{
	String file_name = icon_file_name(tmem, icon_name, gray);
	// Zig's 128-byte name buffer: a longer name was never looked up
	if (file_name.len > 128) return (Texture)raven::INVALID_ID;
	if (try known = self.icon_textures.get(file_name)) return known;
	Texture texture = load_icon_texture(app, file_name);
	self.icon_textures.set(file_name, texture);
	return texture;
}

fn Texture load_icon_texture(App* app, String file_name) => @pool()
{
	String folder = itemicons::cache_folder(tmem, app.environment.app_dir);
	String path = fs::join(tmem, folder, file_name);
	if (!fs::is_file(path)) return (Texture)raven::INVALID_ID;
	char[]? bytes = fs::read_all(tmem, path);
	if (catch bytes) return (Texture)raven::INVALID_ID;
	Texture? texture = raven::texture_create((ZString)bytes.ptr, bytes.len);
	if (catch texture) return (Texture)raven::INVALID_ID;
	return texture;
}

<* Which tracker entry the Custom widget `widget` is. *>
fn usz? ChecklistTab.tracker_entry_of_widget(&self, Id widget)
{
	foreach (usz entry_index, icon : self.tracker_icons)
	{
		if ((Id)icon == widget) return entry_index;
	}
	return seedchecklist::NO_TRACKER_ENTRY~;
}

<* A colour role of the theme now. *>
fn themes::Color theme_color_of(ColorRole role)
{
	themes::Color color;
	raven::theme_get_color(role, &color.r, &color.g, &color.b, &color.a);
	return color;
}

<* How wide and high `text` is drawn at `font_size` (the theme's font; a guess when it has none). *>
fn float[2] measure_text(float font_size, ZString text)
{
	Font font = raven::theme_get_font();
	if (font == (Font)0 || font == raven::INVALID_ID) return { font_size * 0.6f * (float)text.len(), font_size };
	float[2] size;
	font.measure_text(font_size, text, &size[0], &size[1]);
	return size;
}

<*
 Draws tracker icon `widget` (`width` x `height`): the game icon of its tier, gray while not found yet, with its count
 in the bottom right corner (tokens, bottles, keys); the entry's initials in a box when there is no icon file.
*>
fn void paint_tracker_icon(Id widget, Painter* painter, float width, float height, void* user_data) => @pool()
{
	App* app = user_data;
	ChecklistTab* self = &app.checklist_tab;
	usz? entry_index = self.tracker_entry_of_widget(widget);
	if (catch entry_index) return;
	char level = self.has_checklist ? self.checklist.tracker_levels[entry_index] : 0;
	bool is_key_ring = self.has_checklist ? self.checklist.tracker_is_key_ring[entry_index] : false;
	float side = math::min(width, height) - 2 * ICON_PADDING;
	if (side <= 0) return;
	float x = (width - side) / 2;
	float y = (height - side) / 2;
	// without a seed every icon is faded: there's nothing to mark
	float fade = self.has_checklist ? 1.0f : 0.45f;
	Texture texture = (Texture)raven::INVALID_ID;
	TrackerFeatures features = self.has_checklist ? self.checklist.features : {};
	TrackerIcon? shown = seedchecklist::tracker_icon_for(entry_index, level, features);
	if (try shown) texture = self.icon_texture(app, shown.name, shown.gray);
	if (texture != raven::INVALID_ID)
	{
		// not found yet: the gray copy, a little see-through so the found ones stand out
		float alpha = level == 0 ? 0.55f * fade : fade;
		painter.image(texture, x, y, side, side, 1, 1, 1, alpha);
	}
	else
	{
		// no icon file (the game wasn't scanned yet): the entry's initials in a box, filled once found
		themes::Color background = theme_color_of(level > 0 ? ColorRole.ACCENT : ColorRole.CONTROL);
		painter.rect(x, y, side, side, side * 0.18f, background.r, background.g, background.b, background.a * fade);
		ZString initials = initials_of(tmem, seedchecklist::TRACKER_ENTRIES[entry_index].label).zstr_copy(tmem);
		themes::Color text_color = theme_color_of(level > 0 ? ColorRole.ACCENT_TEXT : ColorRole.TEXT);
		float font_size = side * 0.38f;
		float[2] measured = measure_text(font_size, initials);
		painter.text(raven::INVALID_ID, font_size, x + (side - measured[0]) / 2, y + (side - measured[1]) / 2, initials,
			text_color.r, text_color.g, text_color.b, fade);
	}
	// the count of tokens, bottles and keys, in the bottom right corner
	char? count = seedchecklist::tracker_corner_count(entry_index, level, is_key_ring);
	if (catch count) return;
	if (count == 0) return;
	ZString count_text = string::format(tmem, "%d", count).zstr_copy(tmem);
	float font_size = math::max(10.0f, side * 0.36f);
	float[2] measured = measure_text(font_size, count_text);
	float badge_width = measured[0] + font_size * 0.4f;
	float badge_x = x + side - badge_width;
	float badge_y = y + side - measured[1];
	painter.rect(badge_x, badge_y, badge_width, measured[1], measured[1] * 0.3f, 0, 0, 0, 0.7f * fade);
	painter.text(raven::INVALID_ID, font_size, badge_x + (badge_width - measured[0]) / 2, badge_y, count_text, 1, 1, 1, fade);
}

<*
 Area headings in the titles' gold (green once every check of the area is done), done checks in the theme's success
 green, shop shelves seen and not bought in orange. Zig: rowColor (null: the list's own colour, here FALSE).
*>
fn CInt row_color(Id list_view, CInt row_index, float* r, float* g, float* b, float* a, void* user_data)
{
	App* app = user_data;
	ChecklistTab* self = &app.checklist_tab;
	if (row_index < 0 || row_index >= self.rows.len()) return raven::FALSE;
	if (!self.has_checklist) return raven::FALSE;
	RowColor color = row_color_role(&self.checklist, self.rows[row_index], self.shown_checks.array_view());
	themes::CodeColors colors = themes::code_colors();
	themes::Color chosen;
	switch (color)
	{
		case LIST_DEFAULT: return raven::FALSE;
		case HEADING: chosen = colors.heading;
		case SUCCESS: chosen = colors.success;
		case SEEN: chosen = colors.seen;
	}
	*r = chosen.r;
	*g = chosen.g;
	*b = chosen.b;
	*a = chosen.a;
	return raven::TRUE;
}

// ------------------------------------------------------------------------------------------- widget events

fn void on_toggle_check(App* app, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != LIST_VIEW) return;
	update(app, { .kind = CHECK_ROW_ACTIVATED, .row_index = ((ListView)sender).get_selected() });
}

fn void on_notes_edited(Id editor, void* user_data) @local
{
	App* app = user_data;
	update(app, { .kind = NOTES_EDITED, .text = ((TextEditor)editor).get_text().str_view() });
}

fn void on_area_filter_changed(App* app, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != TEXT_INPUT) return;
	update(app, { .kind = AREA_FILTER_CHANGED, .text = ((TextInput)sender).get_text().str_view() });
}

fn void on_track_save_switched(App* app, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != CHECKBOX) return;
	update(app, { .kind = TRACK_SAVE_SWITCHED, .on = ((Checkbox)sender).is_checked() });
}

fn void on_reachable_only_switched(App* app, Widget sender, String action) @local
{
	update(app, { .kind = REACHABLE_ONLY_SWITCHED, .on = ((Checkbox)sender).is_checked() });
}

fn void on_collapse_all(App* app, Widget sender, String action) @local
{
	update(app, { .kind = ALL_AREAS_COLLAPSED, .on = true });
}

fn void on_expand_all(App* app, Widget sender, String action) @local
{
	update(app, { .kind = ALL_AREAS_COLLAPSED, .on = false });
}

fn void on_reload(App* app, Widget sender, String action) @local
{
	update(app, { .kind = RELOAD_REQUESTED });
}

<* A tracker icon's mouse: a left click steps it up, a right click back. *>
fn CInt on_tracker_icon_event(Id widget, Event* event, void* user_data) @local
{
	App* app = user_data;
	if (event.type != EventType.MOUSE_DOWN) return raven::FALSE;
	usz? entry_index = app.checklist_tab.tracker_entry_of_widget(widget);
	if (catch entry_index) return raven::FALSE;
	switch (event.button)
	{
		case MouseButton.LEFT: update(app, { .kind = TRACKER_CLICKED, .entry_index = entry_index });
		case MouseButton.RIGHT: update(app, { .kind = TRACKER_STEPPED_BACK, .entry_index = entry_index });
		default: return raven::FALSE;
	}
	return raven::TRUE;
}

fn void on_install_overlay(App* app, Widget sender, String action) @local
{
	update(app, { .kind = INSTALL_OVERLAY_REQUESTED });
}

fn void on_overlay_trackers_key_chosen(App* app, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != COMBO_BOX) return;
	update(app, { .kind = OVERLAY_KEY_CHOSEN, .slot = TRACKERS, .item_index = ((ComboBox)sender).get_selected() });
}

fn void on_overlay_menu_key_chosen(App* app, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != COMBO_BOX) return;
	update(app, { .kind = OVERLAY_KEY_CHOSEN, .slot = MENU, .item_index = ((ComboBox)sender).get_selected() });
}

fn void on_icon_size_changed(App* app, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != SLIDER) return;
	update(app, { .kind = ICON_SIZE_CHANGED, .icon_size = ((Slider)sender).get_value() });
}

fn void on_area_filter_typed(Id text_input, ZString text, void* user_data) @local
{
	App* app = user_data;
	update(app, { .kind = AREA_FILTER_CHANGED, .text = text.str_view() });
}

fn void on_tab_changed(TabBar* tabs, usz index, void* user_data) @local
{
	App* app = user_data;
	if (!tabs.shows(app.checklist_tab.page)) return;
	update(app, { .kind = ACTIVE_SEED_MAY_HAVE_CHANGED });
}

// ---------------------------------------------------------------------------------------------------------------
// The pure parts (no Raven, no App): the texts the tab shows and which rows it lists. The tests check them against the
// frozen Zig code.
// ---------------------------------------------------------------------------------------------------------------

<* Replaces the owned text in `slot` with `text`. *>
fn void set_owned_text(DString* slot, String text)
{
	slot.clear();
	slot.append(text);
}

<*
 `text`, or `fallback` when it is longer than `capacity`: Zig wrote some texts into fixed buffers with bufPrint, which
 failed on a text too long, and fell back to a literal.
*>
fn String bounded_text(String text, usz capacity, String fallback) => text.len <= capacity ? text : fallback;

<* The Overlay keys line when overlay_settings.toml named Insert or Esc (read with that key's default instead). *>
fn String longshot_menu_key_notice(alloc::Allocator allocator, OverlaySettings settings)
{
	String text = string::format(allocator, "Insert and Esc open Longshot's own menu, so the overlay uses %s and %s now.",
		settings.hotkey_name(TRACKERS), settings.hotkey_name(MENU));
	return bounded_text(text, OVERLAY_KEYS_BUFFER_LEN, "");
}

<* The Overlay keys line when key `chosen_name` was refused (`refusal`: overlay_settings's excuse). *>
fn String refused_key_notice(alloc::Allocator allocator, String chosen_name, fault refusal)
{
	String text = string::format(allocator, "%s wasn't set: %s", chosen_name, error_messages::plain_message_for(refusal).what_happened);
	return bounded_text(text, OVERLAY_KEYS_BUFFER_LEN, "");
}

<* The Overlay keys line once a chosen key was saved: its warning (a key Longshot also uses), or the two keys. *>
fn String saved_keys_notice(alloc::Allocator allocator, HotkeyChange changed)
{
	String text;
	if (changed.warning.len > 0)
	{
		text = string::format(allocator, "Saved. %s", changed.warning);
	}
	else
	{
		text = string::format(allocator, "Saved: %s shows Checks and Items, %s the bar and Settings.",
			changed.settings.hotkey_name(TRACKERS), changed.settings.hotkey_name(MENU));
	}
	return bounded_text(text, OVERLAY_KEYS_BUFFER_LEN, "");
}

<* The Icon size slider's value as the icons' size: rounded (half away from zero), then kept in 16..128. *>
fn float icon_size_from_slider(float slider_value)
{
	float rounded = math::round(slider_value);
	// Zig's std.math.clamp is @max(lower, @min(value, upper)), whose @min/@max give the other operand for NaN
	if (rounded != rounded) return MAX_ICON_SIZE;
	return math::max(MIN_ICON_SIZE, math::min(rounded, MAX_ICON_SIZE));
}

<* The text beside the Icon size slider ("32 px"). *>
fn String icon_size_label_text(alloc::Allocator allocator, float icon_size)
{
	return string::format(allocator, "%d px", (uint)icon_size);
}

<* True when the area filter lets area `area_name` through: the filter is empty, or the name holds it (any case). *>
fn bool area_matches_filter(String area_name, String filter_text)
{
	if (filter_text.len == 0) return true;
	return contains_ignoring_case(area_name, filter_text);
}

<* Zig std.ascii.findIgnoreCase(haystack, needle) != null. *>
fn bool contains_ignoring_case(String haystack, String needle)
{
	if (needle.len > haystack.len) return false;
	for (usz start = 0; start + needle.len <= haystack.len; start++)
	{
		bool same = true;
		for (usz offset = 0; offset < needle.len; offset++)
		{
			if (ascii::to_lower(haystack[start + offset]) != ascii::to_lower(needle[offset]))
			{
				same = false;
				break;
			}
		}
		if (same) return true;
	}
	return false;
}

<* The list's rows into `rows` (cleared first): a heading per area the filter lets through, then its checks unless it's
   collapsed. *>
fn void list_rows(SeedChecklist* checklist, String filter_text, List{ListRow}* rows, bool[] shown_checks = {})
{
	rows.clear();
	foreach (usz area_index, area : checklist.areas)
	{
		if (!area_matches_filter(area.display_name, filter_text)) continue;
		// Reachable only (`shown_checks` per check; empty: every check): an area with none of its checks shown is left
		// out, heading and all
		usz check_end = area.check_start + area.check_count;
		if (shown_checks.len > 0)
		{
			bool any_shown = false;
			for (usz check_index = area.check_start; check_index < check_end; check_index++)
			{
				if (shown_checks[check_index]) any_shown = true;
			}
			if (!any_shown) continue;
		}
		rows.push({ AREA_HEADING, area_index });
		if (area.collapsed) continue;
		for (usz check_index = area.check_start; check_index < check_end; check_index++)
		{
			if (shown_checks.len > 0 && !shown_checks[check_index]) continue;
			rows.push({ CHECK, check_index });
		}
	}
}

<* The text of list row `row`. *>
fn String row_text(alloc::Allocator allocator, SeedChecklist* checklist, ListRow row, bool[] shown_checks = {})
{
	switch (row.kind)
	{
		case AREA_HEADING: return heading_text(allocator, area_as_shown(checklist.areas[row.index], checklist.checks, shown_checks));
		case CHECK: return check_text(allocator, checklist.checks[row.index]);
	}
}

<*
 Area `area` as Reachable only shows it (`shown_checks` per check; empty: every check, the area as it is): its counts
 are of the checks shown only, "done / shown" (a done check is always shown).
*>
fn AreaGroup area_as_shown(AreaGroup area, Check[] checks, bool[] shown_checks)
{
	if (shown_checks.len == 0) return area;
	AreaGroup shown = area;
	shown.check_count = 0;
	shown.done_count = 0;
	for (usz check_index = area.check_start; check_index < area.check_start + area.check_count; check_index++)
	{
		if (!shown_checks[check_index]) continue;
		shown.check_count++;
		if (checks[check_index].done) shown.done_count++;
	}
	return shown;
}

<* An area's heading row ("▾ ✓ Kokiri Forest   12 / 12"): ▸ a collapsed area (its checks hidden), ▾ an open one. *>
fn String heading_text(alloc::Allocator allocator, AreaGroup area)
{
	bool all_done = area.done_count == area.check_count;
	return string::format(allocator, "%s %s%s   %d / %d", area.collapsed ? "▸" : "▾", all_done ? "✓ " : "",
		area.display_name, area.done_count, area.check_count);
}

<* A check's row: indented under its heading; a done check shows its item, and so does a shop shelf seen in the game
   (with its price) until it's bought. *>
fn String check_text(alloc::Allocator allocator, Check check)
{
	if (check.done && check.holds_other_players_item())
	{
		// an Archipelago seed: another player's item, sent to them when the check was found
		return string::format(allocator, "      ✓  %s   →   %s (for %s)", check.location_name, check.owner_item_name,
			check.owner_name);
	}
	if (check.done) return string::format(allocator, "      ✓  %s   →   %s", check.location_name, check.item_name);
	if (check.shows_seen_item())
	{
		// core/seedchecklist_shops.c3: the overlay saw Link walk into its shop
		if (check.price > 0) return string::format(allocator, "      ·  %s   →   %s, %d rupees", check.location_name, check.seen_item_text(), check.price);
		return string::format(allocator, "      ·  %s   →   %s", check.location_name, check.seen_item_text());
	}
	return string::format(allocator, "            %s", check.location_name);
}

<* The row of the heading of the check in row `row_index`: the nearest heading row above (row 0 when there is none). *>
fn usz heading_row_above(ListRow[] rows, usz row_index)
{
	usz heading_row = row_index;
	while (heading_row > 0)
	{
		heading_row -= 1;
		if (rows[heading_row].kind == AREA_HEADING) break;
	}
	return heading_row;
}

<* The row of area `area_index`'s heading, if the list shows it. *>
fn usz? heading_row_of_area(ListRow[] rows, usz area_index)
{
	foreach (usz row_index, row : rows)
	{
		if (row.kind == AREA_HEADING && row.index == area_index) return row_index;
	}
	return NO_HEADING_ROW~;
}

<* A list row's colour (Zig: rowColor's choice). *>
enum RowColor : char
{
	<* the list's own colour (Zig: null) *>
	LIST_DEFAULT,
	<* the titles' gold: an area not all done *>
	HEADING,
	<* the theme's success green: a done check, or an area all done *>
	SUCCESS,
	<* orange: a shop shelf seen and not bought yet *>
	SEEN,
}

fn RowColor row_color_role(SeedChecklist* checklist, ListRow row, bool[] shown_checks = {})
{
	switch (row.kind)
	{
		case AREA_HEADING:
			AreaGroup area = area_as_shown(checklist.areas[row.index], checklist.checks, shown_checks);
			return area.done_count == area.check_count ? SUCCESS : HEADING;
		case CHECK:
			Check check = checklist.checks[row.index];
			if (check.done) return SUCCESS;
			return check.shows_seen_item() ? SEEN : LIST_DEFAULT;
	}
}

<*
 The seed line with a checklist: "<seed>   ·   3 / 1200 checks done", then a note when the game wasn't scanned and
 the Track save status when Track save is on.
*>
fn String seed_line_text(alloc::Allocator allocator, SeedChecklist* checklist, bool has_location_areas, String save_status)
{
	String sorted_note = has_location_areas ? "" : "   (scan the game to sort every check into its area)";
	String save_note = checklist.track_save && save_status.len > 0 ? save_status : "";
	return string::format(allocator, "%s   ·   %d / %d checks done%s%s%s", fs::basename(checklist.seed_folder),
		checklist.done_count(), checklist.checks.len, sorted_note, save_note.len > 0 ? "   ·   " : "", save_note);
}

<* The seed line's Track save part while it follows `slot_name`. *>
fn String track_save_status_text(alloc::Allocator allocator, String slot_name, bool save_unreadable, bool has_object_keys)
{
	if (save_unreadable) return string::format(allocator, "Track save: following %s (a save couldn't be read, see the error log; it's read again when the game saves)", slot_name);
	if (!has_object_keys) return string::format(allocator, "Track save: following %s (scan the game to mark ground items, Skulltulas and chests too)", slot_name);
	return string::format(allocator, "Track save: following %s", slot_name);
}

<* Why a seed couldn't be loaded, for the seed line (Zig's 512-byte buffer: a longer text is a shorter literal). *>
fn String load_problem_text(alloc::Allocator allocator, fault failure, String seed_name)
{
	if (failure == seedchecklist::SPOILER_MISSING)
	{
		String text = string::format(allocator, "%s has no spoiler log (spoiler.json): make the seed again (Rebuild Seed) to use the checklist.", seed_name);
		return bounded_text(text, PROBLEM_BUFFER_LEN, "This seed has no spoiler log (spoiler.json).");
	}
	if (failure == seedchecklist::SPOILER_UNREADABLE)
	{
		String text = string::format(allocator, "%s's spoiler.json can't be read.", seed_name);
		return bounded_text(text, PROBLEM_BUFFER_LEN, "This seed's spoiler.json can't be read.");
	}
	// C3's allocators panic instead of failing; any other fault is named
	return string::format(allocator, "%s couldn't be read (%s).", seed_name, failure);
}

<* The failure's key for "written to the error log once per seed and error" (Zig: Wyhash of the error and folder). *>
fn ulong load_failure_hash(fault failure, String folder)
{
	return wyhash::hash(wyhash::hash(0, failure.short_name()), folder);
}

<* A tracker icon's tooltip: "Hookshot: ✓ Longshot   (left-click: one up, right-click: one back)". *>
fn String tracker_tooltip_text(alloc::Allocator allocator, usz entry_index, String tracker_text)
{
	return string::format(allocator, "%s: %s   (left-click: one up, right-click: one back)",
		seedchecklist::TRACKER_ENTRIES[entry_index].label, tracker_text);
}

<* An icon's file in the icon cache: "<name>.png", or its gray copy "<name>_gray.png". *>
fn String icon_file_name(alloc::Allocator allocator, String icon_name, bool gray)
{
	return string::format(allocator, "%s%s.png", icon_name, gray ? itemicons::GRAY_SUFFIX : "");
}

<* Up to three capital letters of `label`'s words ("Biggoron Sword" -> "BS"; words split at space, ' and -). *>
fn String initials_of(alloc::Allocator allocator, String label)
{
	char[3] letters;
	usz length = 0;
	usz index = 0;
	while (index < label.len && length < 3)
	{
		char c = label[index];
		if (c == ' ' || c == '\'' || c == '-')
		{
			index++;
			continue;
		}
		letters[length++] = ascii::to_upper(c);
		// skip the rest of the word
		while (index < label.len && label[index] != ' ' && label[index] != '\'' && label[index] != '-') index++;
	}
	return ((String)letters[:length]).copy(allocator);
}

<*
 The scan's rule texts (one per triple of `location_triples`, logic/rule_text.c3) into `rules`, made here in `arena`
 (the names too). A rule this version can't read is left out: its check always shows.
*>
fn void read_location_rules(alloc::Allocator arena, String[] location_triples, String[] rule_texts, CheckRules* rules)
{
	rules.init(arena);
	foreach (usz index, rule_text : rule_texts)
	{
		if (index * 3 >= location_triples.len) break;
		LocationRule? rule = logic::rule_from_text(rule_text);
		if (catch rule) continue;
		rules.set(location_triples[index * 3].copy(arena), rule);
	}
}

<*
 The scan's location triples (name, area key or "", object hashes joined by ",") into `areas` and `object_keys`, both
 made here in `arena` (names, areas and key lists too). A malformed hash only loses that object's tracking. Stops at
 the last whole triple.
*>
fn void read_location_triples(alloc::Allocator arena, String[] location_triples, LocationAreas* areas, CheckObjectKeys* object_keys) => @pool()
{
	areas.init(arena);
	object_keys.init(arena);
	for (usz triple_index = 0; triple_index + 2 < location_triples.len; triple_index += 3)
	{
		String name_copy = location_triples[triple_index].copy(arena);
		String area = location_triples[triple_index + 1];
		if (area.len > 0) areas.set(name_copy, area.copy(arena));
		String hash_list = location_triples[triple_index + 2];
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
		object_keys.set(name_copy, keys.array_view());
	}
}

<* What Install to game says when it worked: beside the button, and in the window's log. *>
struct InstallStatus
{
	String label_text;
	String log_line;
}

<*
 The texts of an install that worked. Linux: the game only gets the overlay when it's started a certain way
 (overlayinstall says why). Longshot Nightly: a new seed is played from a new build, which only Launch Game hands the
 overlay.
*>
fn InstallStatus install_status_texts(alloc::Allocator allocator, InstallReport report, String trackers_key, HostSystem system)
{
	// a Longshot Nightly profile never played has no build yet: its own folder is where the overlay went
	String game_folder = report.game_folders.len > 0 ? report.game_folders[0] : report.profile_overlay_folder;
	String more_folders = report.game_folders.len > 1
		? string::format(allocator, " (and %d more builds of this version)", report.game_folders.len - 1)
		: "";
	String how_to_start;
	if (system != OTHER_UNIX && report.kind == LONGSHOT_NIGHTLY)
	{
		how_to_start = string::format(allocator, "Start the game with Launch Game here and press %s (Launch Game gives every new build of the profile the overlay; Longshot's own Play button only the builds there are now).", trackers_key);
	}
	else if (system != OTHER_UNIX)
	{
		how_to_start = string::format(allocator, "Start the game and press %s.", trackers_key);
	}
	else if (report.start_script.len > 0)
	{
		// the game's own launcher's menu entry starts it with the overlay too (overlayinstall
		// switch_on_overlay_in_launcher_entries)
		String launcher_name = report.kind == LONGSHOT_NIGHTLY ? "the Longshot Launcher" : "its launcher";
		String from_launcher = report.launcher_entries.len > 0
			? string::format(allocator, " Playing from %s in your apps menu or on your desktop works too (close it first if it's open).", launcher_name)
			: "";
		how_to_start = string::format(allocator, "Start the game with Launch Game here, with \"%s with the Goggles of Truth overlay\" in your apps menu, or with %s.%s Then press %s. On Steam, set the launch options to: GOGGLES_OVERLAY=1 %%command%%", report.kind.display_name(), report.start_script, from_launcher, trackers_key);
	}
	else
	{
		how_to_start = string::format(allocator, "Start the game with Launch Game here, or with GOGGLES_OVERLAY=1 in front of its command. Then press %s.", trackers_key);
	}
	String kind_name = report.kind.display_name();
	return {
		.label_text = string::format(allocator, "Installed for %s in %s%s. %s Only works with Longshot or Triforce.", kind_name, game_folder, more_folders, how_to_start),
		.log_line = string::format(allocator, "Checklist: the in-game overlay was installed for %s in %s%s. %s (Longshot and Triforce only)", kind_name, game_folder, more_folders, how_to_start),
	};
}
