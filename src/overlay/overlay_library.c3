// The overlay library's model part: the overlay's model (overlay_model.c3) behind the C functions of
// overlay_model_api.h, which the egui view (overlay_view.c3) and the Vulkan layer call. From the Zig src/overlay/overlay_library.zig (row 125).
//
// Two sections of one module:
// - the first (every target) holds the C types and, for each exported function, its body as a function of an
//   OverlayModel*, so the tests run them on a model of their own;
// - the second (`@feat(GOGGLES_OVERLAY_LIBRARY)`, only the `overlay-model` target of project.json) holds the one model
//   of the library, its start and the exported `goggles_overlay_*` functions. The randomizer's own programs never
//   export them.
module goggles::overlay::overlay_library;

import goggles::core::fs;
import goggles::core::seedchecklist;
import goggles::core::archipelago_log;
import goggles::logic::logic;
import goggles::overlay::overlay_model;
import goggles::platform::overlay_settings;
import goggles::game::map_layout;

// ------------------------------------------------------------------------------------------------------ C types
// (overlay_model_api.h, the same layout)

<*
 `text` as a zero-terminated string for the view (C's const char*): a copy in `view_arena` (the model's, reset when
 the next frame begins, so it lasts the frame), or "" for an empty text. Never null.
*>
fn ZString text_of(Allocator view_arena, String text)
{
	if (text.len == 0) return "";
	return text.zstr_copy(view_arena);
}

<* GogglesOverlayArea *>
struct Area
{
	ZString name;
	usz check_start;
	usz check_count;
	usz done_count;
	bool collapsed;
	<* Reachable only shows none of its checks: the area is left out, heading and all (in the padding after
	   `collapsed`, so the size stays as it was) *>
	bool hidden;
}

<* GogglesOverlayCheck *>
struct Check
{
	ZString location_name;
	<* another player's item by its name in an Archipelago seed *>
	ZString item_name;
	bool done;
	<* Reachable only leaves it out (in the padding after `done`, so the size and `owner_name`'s offset stay) *>
	bool hidden;
	<* a shop shelf seen and not bought yet: shown with its item and price (0.9.2, in the padding as `hidden`) *>
	bool seen;
	<* what it costs in rupees (a shop shelf or a Business Scrub holding a shuffled item; 0: free or unknown; in the
	   padding before `owner_name`) *>
	uint price;
	<* the player whose item the check holds in an Archipelago seed, "" for this player's own *>
	ZString owner_name;
}

<* GogglesOverlayTrackerEntry *>
struct TrackerEntry
{
	ZString label;
	ZString state_text;
	ZString icon_name;
	bool icon_gray;
	CInt group;
	char level;
	char max;
	CInt corner_count;
	ZString dungeon_name;
	CInt dungeon_rank;
}

<* GogglesOverlaySettings *>
struct Settings
{
	bool show_checks_window;
	bool show_items_window;
	bool visible_at_start;
	bool windows_leave_game;
	<* 0.9.0: in the padding before hotkey_index, so the size and the other offsets stay as they were *>
	bool show_notes_window;
	<* the Map window (in development; also in the padding: offset 5) *>
	bool show_map_window;
	<* the Checks, Items, Notes and Map windows without their tab bar (also in the padding: offset 6) *>
	bool hide_window_headers;
	<* the Checks, Items, Notes and Map windows can't be moved, docked or undocked (the last of the padding: offset 7) *>
	bool lock_windows;
	usz hotkey_index;
	usz menu_hotkey_index;
	float icon_size;
	float window_opacity;
	<* 0.9.0: the Map window's icon size, a multiple of the frame-fitted size (at the end: offset 32, size 40) *>
	float map_icon_scale;
	<* the overlay's look, an index into overlay_settings::OVERLAY_THEMES (in the padding at the end: offset 36) *>
	uint theme_index;
	<* 0.9.2: the equipment radial menu (experimental) and its keys and buttons, at the end (offset 40; the size goes
	   from 40 to 48). The indexes are bytes: into overlay_settings::HOTKEY_NAMES and PAD_BUTTON_NAMES. *>
	bool radial_menu_enabled;
	char radial_key_index;
	char radial_pad_hold_index;
	char radial_pad_open_index;
}

// the view reads these as overlay_model_api.h lays them out (the C++ view, now gone, read them through that header).
// The library is built for 64-bit systems only (Windows x64, Linux x86_64 / aarch64), where these sizes hold; the
// member offsets (Settings.hide_window_headers 6, lock_windows 7, menu_hotkey_index 16, window_opacity 28, windows_leave_game 3, map_icon_scale 32, theme_index 36, radial_menu_enabled 40, radial_pad_open_index 43; TrackerEntry.group 28,
// dungeon_rank 48; Check.done 16, seen 18, price 20, owner_name 24) are checked by test/overlay/overlay_library_test.c3 (C3 0.8.6 has no
// compile-time offset of a member). Texts are zero-terminated (ZString, C's const char*) since 0.9.0.
$assert usz::size != 8 || (Settings::size == 48 && TrackerEntry::size == 56 && Area::size == 40 && Check::size == 32);

<* GogglesOverlayArchipelago: the overlay's own Archipelago connection (overlay_archipelago.c3), for the bar *>
struct ArchipelagoClientView
{
	<* the room and slot it joins (the window's last room) *>
	ZString server;
	ZString slot_name;
	<* one line on where it stands *>
	ZString status_text;
	<* overlay_archipelago::ClientState's number (GogglesOverlayArchipelagoState) *>
	CInt state;
	bool can_connect;
	bool can_disconnect;
}

$assert usz::size != 8 || ArchipelagoClientView::size == 32;

<* GogglesOverlayMapSpot: one check's spot on a map of the Map window (in development; overlay_map.c3) *>
struct MapSpot
{
	<* where it is on the map's picture: 0..1 from its left and top edges *>
	float x;
	float y;
	<* map_layout::MapIconKind's number (GogglesOverlayMapIcon): its original item *>
	CInt icon;
	bool done;
	<* Reachable only leaves its check out *>
	bool hidden;
	<* its check is a shop shelf seen and not bought yet (0.9.2, in the padding before `check_index`) *>
	bool seen;
	<* its check (goggles_overlay_check), NO_CHECK_INDEX when the checklist has none of that name *>
	usz check_index;
}

$assert usz::size != 8 || MapSpot::size == 24;

<* GogglesOverlayMapPlayer: where Link is on a map of the Map window (overlay_map.c3's MapPlayerView) *>
struct MapPlayer
{
	bool on_map;
	bool unknown;
	float x;
	float y;
	float facing;
}

$assert MapPlayer::size == 16;

<* MapSpot.check_index of a spot whose check the checklist doesn't have (SIZE_MAX). *>
const usz NO_CHECK_INDEX = usz::max;

<* TrackerEntry.group of a button the seed doesn't have: no section of the view's has it. *>
const CInt NO_TRACKER_GROUP = -1;

<* The messages' numbers (overlay_model_api.h's GogglesOverlayMessage). *>
const CInt MESSAGE_TOGGLE_CHECK = 0;
const CInt MESSAGE_TOGGLE_AREA = 1;
const CInt MESSAGE_TRACKER_STEP_UP = 2;
const CInt MESSAGE_TRACKER_STEP_BACK = 3;
const CInt MESSAGE_COLLAPSE_ALL = 4;
const CInt MESSAGE_EXPAND_ALL = 5;
const CInt MESSAGE_SET_TRACK_SAVE = 6;
const CInt MESSAGE_RELOAD = 7;
const CInt MESSAGE_SET_REACHABLE_ONLY = 8;
const CInt MESSAGE_SELECT_MAP = 9;
const CInt MESSAGE_SET_MAP_FOLLOW = 10;

// ------------------------------------------------------------------------------------------- tracker dungeons

<* A dungeon item's dungeon: its name and its place in the game's order. *>
struct TrackerDungeon
{
	String name;
	usz rank;
}

<* Not a map, compass, small keys or boss key entry (Zig: trackerDungeonOf returned null). *>
excuse NOT_A_DUNGEON_ENTRY;

const String[4] DUNGEON_ENTRY_PREFIXES @local = { "small_keys_", "boss_key_", "map_", "compass_" };

<*
 The dungeon a map, compass, small keys or boss key entry belongs to (its id ends with the dungeon's folder, as
 seedchecklist's dungeon entries are made), ranked in the game's order: the dungeons with a map first (Deku Tree to
 Ice Cavern), then Gerudo Training Ground and Ganon's Castle. NOT_A_DUNGEON_ENTRY for every other entry.
 Zig: trackerDungeonOf.

 Note: like Zig, a key dungeon that also has a map (Forest Temple...) is found in the map list first, and the key
 dungeons' rank is the map dungeons' count plus their index in logic::KEY_DUNGEONS.
*>
fn TrackerDungeon? tracker_dungeon_of(String entry_id)
{
	String folder;
	bool prefixed = false;
	foreach (prefix : DUNGEON_ENTRY_PREFIXES)
	{
		if (entry_id.starts_with(prefix))
		{
			folder = entry_id[prefix.len..];
			prefixed = true;
			break;
		}
	}
	if (!prefixed) return NOT_A_DUNGEON_ENTRY~;
	foreach (usz rank, dungeon : logic::MAP_DUNGEONS)
	{
		if (dungeon.folder == folder) return { .name = dungeon.name, .rank = rank };
	}
	foreach (usz index, dungeon : logic::KEY_DUNGEONS)
	{
		if (dungeon.folder == folder) return { .name = dungeon.name, .rank = logic::MAP_DUNGEONS.len + index };
	}
	return NOT_A_DUNGEON_ENTRY~;
}

// ------------------------------------------------------------------- the exported functions' bodies, per model

<* goggles_overlay_status_text *>
fn ZString status_text_of(OverlayModel* model) => text_of(&model.view_arena, model.status_text.str_view());

<* goggles_overlay_save_status_text: "" without a checklist or with Track save off. *>
fn ZString save_status_text_of(OverlayModel* model)
{
	if (!model.has_checklist || !model.checklist.track_save) return "";
	return text_of(&model.view_arena, model.save_status_text.str_view());
}

<* goggles_overlay_notice_text *>
fn ZString notice_text_of(OverlayModel* model) => text_of(&model.view_arena, model.current_notice());

<* goggles_overlay_seed_name: the seed's folder name, "" without a checklist. *>
fn ZString seed_name_of(OverlayModel* model)
{
	if (!model.has_checklist) return "";
	return text_of(&model.view_arena, fs::basename(model.checklist.seed_folder));
}

<* goggles_overlay_done_count *>
fn usz done_count_of(OverlayModel* model) => model.has_checklist ? model.checklist.done_count() : 0;

<* goggles_overlay_track_save *>
fn bool track_save_of(OverlayModel* model) => model.has_checklist && model.checklist.track_save;

<* goggles_overlay_reachable_only *>
fn bool reachable_only_of(OverlayModel* model) => model.has_checklist && model.checklist.reachable_only;

<* goggles_overlay_area_count *>
fn usz area_count_of(OverlayModel* model) => model.has_checklist ? model.checklist.areas.len : 0;

<* goggles_overlay_area: `out` is left as it is without a checklist or past the last area. *>
fn void area_of(OverlayModel* model, usz area_index, Area* out)
{
	if (!model.has_checklist) return;
	if (area_index >= model.checklist.areas.len) return;
	AreaGroup area = model.checklist.areas[area_index];
	*out = {
		.name = text_of(&model.view_arena, area.display_name),
		.check_start = area.check_start,
		.check_count = area.check_count,
		.done_count = area.done_count,
		.collapsed = area.collapsed,
		.hidden = !model.shows_area(area_index),
	};
}

<* An Archipelago log line (goggles_overlay_archipelago_line), "" past the end. *>
fn ZString archipelago_line_of(OverlayModel* model, usz line_index)
{
	if (line_index >= model.archipelago_lines.len) return "";
	return text_of(&model.view_arena, model.archipelago_lines[line_index].text);
}

<* An Archipelago log line's kind (goggles_overlay_archipelago_line_kind: its place in archipelago_log::LogKind, the
   header's GogglesOverlayLogKind); INFO past the end. *>
fn CInt archipelago_line_kind_of(OverlayModel* model, usz line_index)
{
	if (line_index >= model.archipelago_lines.len) return (CInt)LogKind.INFO.ordinal;
	return (CInt)model.archipelago_lines[line_index].kind.ordinal;
}

<* goggles_overlay_check_count *>
fn usz check_count_of(OverlayModel* model) => model.has_checklist ? model.checklist.checks.len : 0;

<* goggles_overlay_check: `out` is left as it is without a checklist or past the last check. *>
fn void check_of(OverlayModel* model, usz check_index, Check* out)
{
	if (!model.has_checklist) return;
	if (check_index >= model.checklist.checks.len) return;
	seedchecklist::Check check = model.checklist.checks[check_index];
	*out = {
		.location_name = text_of(&model.view_arena, check.location_name),
		// a seen shelf holding junk: "normal shop goods" (what it sells), not the junk
		.item_name = text_of(&model.view_arena, check.shows_seen_item() ? check.seen_item_text() : check.shown_item_name()),
		.done = check.done,
		.hidden = !model.shows_check(check_index),
		.seen = check.shows_seen_item(),
		.price = check.price > 0 && check.price <= uint::max ? (uint)check.price : 0,
		.owner_name = text_of(&model.view_arena, check.owner_name),
	};
}

<* goggles_overlay_tracker_entry: the button `entry_index` (texts in the model's view arena); `out` is left as it is
   past the last entry. Without a checklist every button is at 0 of 1. *>
fn void tracker_entry_of(OverlayModel* model, usz entry_index, TrackerEntry* out)
{
	if (entry_index >= seedchecklist::TRACKER_ENTRY_COUNT) return;
	seedchecklist::TrackerEntry entry = seedchecklist::TRACKER_ENTRIES[entry_index];
	char level = model.has_checklist ? model.checklist.tracker_levels[entry_index] : 0;
	char max = model.has_checklist ? model.checklist.tracker_max[entry_index] : 1;
	bool is_key_ring = model.has_checklist ? model.checklist.tracker_is_key_ring[entry_index] : false;
	TrackerFeatures features = model.has_checklist ? model.checklist.features : {};
	String state_text = seedchecklist::tracker_text_for(&model.view_arena, entry_index, level, max, is_key_ring, features);
	TrackerIcon? icon = seedchecklist::tracker_icon_for(entry_index, level, features);
	char? corner = seedchecklist::tracker_corner_count(entry_index, level, is_key_ring);
	TrackerDungeon? dungeon = tracker_dungeon_of(entry.id);
	*out = {
		.label = text_of(&model.view_arena, entry.label),
		.state_text = text_of(&model.view_arena, state_text),
		.icon_name = text_of(&model.view_arena, @ok(icon) ? icon!!.name : ""),
		.icon_gray = @ok(icon) ? icon!!.gray : false,
		// a button the seed doesn't have (the Ladder without Climbing Requires the Ladder) is in no section: not drawn
		.group = features.shows(entry_index) ? (CInt)entry.group.ordinal : NO_TRACKER_GROUP,
		.level = level,
		.max = max,
		.corner_count = @ok(corner) ? (CInt)corner!! : -1,
		.dungeon_name = text_of(&model.view_arena, @ok(dungeon) ? dungeon!!.name : ""),
		.dungeon_rank = @ok(dungeon) ? (CInt)dungeon!!.rank : -1,
	};
}

<* goggles_overlay_send's message: its number, index and on/off as a model Message. NOT_A_MESSAGE for an unknown
   number (the message is dropped). *>
fn Message? message_of(CInt message, usz index, bool value)
{
	switch (message)
	{
		case MESSAGE_TOGGLE_CHECK: return { .kind = TOGGLE_CHECK, .index = index };
		case MESSAGE_TOGGLE_AREA: return { .kind = TOGGLE_AREA, .index = index };
		case MESSAGE_TRACKER_STEP_UP: return { .kind = TRACKER_STEP_UP, .index = index };
		case MESSAGE_TRACKER_STEP_BACK: return { .kind = TRACKER_STEP_BACK, .index = index };
		case MESSAGE_COLLAPSE_ALL: return { .kind = COLLAPSE_ALL };
		case MESSAGE_EXPAND_ALL: return { .kind = EXPAND_ALL };
		case MESSAGE_SET_TRACK_SAVE: return { .kind = SET_TRACK_SAVE, .on = value };
		case MESSAGE_RELOAD: return { .kind = RELOAD };
		case MESSAGE_SET_REACHABLE_ONLY: return { .kind = SET_REACHABLE_ONLY, .on = value };
		case MESSAGE_SELECT_MAP: return { .kind = SELECT_MAP, .index = index };
		case MESSAGE_SET_MAP_FOLLOW: return { .kind = SET_MAP_FOLLOW, .index = index };
		default: return NOT_A_MESSAGE~;
	}
}

<* goggles_overlay_map_name: "" past the last map. *>
fn ZString map_name_of(OverlayModel* model, usz map_index) => text_of(&model.view_arena, model.map_name(&model.view_arena, map_index));

<* goggles_overlay_map_spot: `out` is left as it is past the map's last spot. *>
fn void map_spot_of(OverlayModel* model, usz map_index, usz spot_number, MapSpot* out)
{
	MapSpotView? spot = model.map_spot(map_index, spot_number);
	if (catch spot) return;
	*out = {
		.x = spot.x,
		.y = spot.y,
		.icon = (CInt)spot.icon.ordinal,
		.done = spot.done,
		.hidden = spot.hidden,
		.seen = spot.seen,
		.check_index = spot.check_index == overlay_model::NO_CHECK ? NO_CHECK_INDEX : spot.check_index,
	};
}

<* goggles_overlay_map_icon_name: the legend's name of icon kind `icon`, "" for an unknown one. *>
fn ZString map_icon_name_of(CInt icon)
{
	if (icon < 0 || icon >= map_layout::MAP_ICON_KIND_NAMES.len) return "";
	return (ZString)map_layout::MAP_ICON_KIND_NAMES[icon].ptr;
}

<* goggles_overlay_send got a number overlay_model_api.h doesn't list. *>
excuse NOT_A_MESSAGE;

<* goggles_overlay_notes: "" without a checklist. *>
fn ZString notes_of(OverlayModel* model)
{
	if (!model.has_checklist) return "";
	return text_of(&model.view_arena, model.checklist.notes.str_view());
}

<* goggles_overlay_settings *>
fn Settings settings_of(OverlayModel* model)
{
	OverlaySettings settings = model.settings;
	return {
		.show_checks_window = settings.show_checks_window,
		.show_items_window = settings.show_items_window,
		.show_notes_window = settings.show_notes_window,
		.show_map_window = settings.show_map_window,
		.hide_window_headers = settings.hide_window_headers,
		.lock_windows = settings.lock_windows,
		.visible_at_start = settings.visible_at_start,
		.windows_leave_game = settings.windows_leave_game,
		.hotkey_index = settings.hotkey_index,
		.menu_hotkey_index = settings.menu_hotkey_index,
		.icon_size = settings.icon_size,
		.window_opacity = settings.window_opacity,
		.map_icon_scale = settings.map_icon_scale,
		.theme_index = settings.theme_index,
		.radial_menu_enabled = settings.radial_menu_enabled,
		.radial_key_index = (char)settings.radial_key_index,
		.radial_pad_hold_index = (char)settings.radial_pad_hold_index,
		.radial_pad_open_index = (char)settings.radial_pad_open_index,
	};
}

<* goggles_overlay_set_settings: the view's settings as the model's. *>
fn OverlaySettings overlay_settings_from(Settings* settings)
{
	return {
		.show_checks_window = settings.show_checks_window,
		.show_items_window = settings.show_items_window,
		.show_notes_window = settings.show_notes_window,
		.show_map_window = settings.show_map_window,
		.hide_window_headers = settings.hide_window_headers,
		.lock_windows = settings.lock_windows,
		.visible_at_start = settings.visible_at_start,
		.windows_leave_game = settings.windows_leave_game,
		.hotkey_index = settings.hotkey_index,
		.menu_hotkey_index = settings.menu_hotkey_index,
		.icon_size = settings.icon_size,
		.window_opacity = settings.window_opacity,
		.map_icon_scale = settings.map_icon_scale,
		.theme_index = settings.theme_index,
		.radial_menu_enabled = settings.radial_menu_enabled,
		.radial_key_index = settings.radial_key_index,
		.radial_pad_hold_index = settings.radial_pad_hold_index,
		.radial_pad_open_index = settings.radial_pad_open_index,
	};
}

<* goggles_overlay_hotkey_name: a constant (valid outside a frame too), "" past the last key. *>
fn ZString hotkey_name_text(usz hotkey_index)
{
	if (hotkey_index >= overlay_settings::HOTKEY_NAMES.len) return "";
	return overlay_settings::HOTKEY_NAMES[hotkey_index];
}

// =====================================================================================================================
// The library itself: only the overlay-model target (feature GOGGLES_OVERLAY_LIBRARY) builds this section.
// =====================================================================================================================
module goggles::overlay::overlay_library @feat(GOGGLES_OVERLAY_LIBRARY);

import std::atomic, std::thread;
import std::core::mem::allocators;
import goggles::core::seedchecklist;
import goggles::formats::png;
import goggles::overlay::overlay_model;
import goggles::platform::env;
import goggles::platform::overlay_settings;
import goggles::overlay::overlay_archipelago;
import goggles::game::map_layout;
import goggles::overlay::radial_equipment;
import goggles::overlay::equip_bridge;

<* The library's one model. Every call but goggles_overlay_model_start comes after the start made it. *>
OverlayModel model @local;
<* goggles_overlay_model_start was called (only the first call starts anything) *>
Atomic{bool} model_started @local;
<* set once `model` is made: before that the view draws nothing *>
Atomic{bool} model_ready @local;
<* the game's environment variables, read once at the start (the model borrows them) *>
EnvironmentVariables environment @local;
<* the overlay's own Archipelago connection (made at the start; guarded by the model's mutex like the model) *>
OverlayArchipelagoClient archipelago_client @local;

<*
 The library's allocator: the C library's (`mem` is the heap allocator, malloc), as Zig's c_allocator, because the
 game process outlives anything a debug allocator would report.
*>
macro Allocator library_allocator() @local => mem;

<*
 Lets the calling thread make its scratch memory (tmem) when it first needs it. Every exported function starts with
 it: the game's threads call in (the render thread, the Vulkan layer's), and C3 only makes scratch memory by itself on
 the main thread of a C3 program, which a library loaded into the game has none of. Each thread keeps its scratch
 memory until it ends. Zig needed nothing like it (its scratch memory is an arena made where it is used).
*>
macro void allow_scratch_memory_on_this_thread() @local
{
	allocators::auto_create_temp = true;
}

// ----------------------------------------------------------------------------------------------- start and lock

<*
 Starts the model once: reads goggles_overlay/overlay_config.toml next to the library (`folder`, UTF-8) and starts
 its background thread. Safe to call more than once. False when it couldn't be made: the view draws nothing.
*>
fn bool goggles_overlay_model_start(ZString folder) @export("goggles_overlay_model_start")
{
	allow_scratch_memory_on_this_thread();
	bool was_started = false;
	if (!model_started.compare_exchange(&was_started, true)) return model_ready.load();
	String overlay_folder = folder.str_view();
	// the game's environment, read the way a library must (it has no main to be handed it): Windows' process block,
	// or the C library's `environ` elsewhere
	environment = env::process_environment_variables(library_allocator());
	if (catch model.init(library_allocator(), { .variables = &environment, .app_dir = overlay_folder }, overlay_folder)) return false;
	// why: Zig's app_dir kept the caller's bytes, which the view frees after this call; the model's copy stays
	model.environment.app_dir = model.overlay_folder;
	model.read_config();
	archipelago_client.init(library_allocator(), model.overlay_folder);
	model_ready.store(true);
	if (catch failure = file_thread.create(&follow_files_and_room_thread, null))
	{
		model.log("the overlay's file thread couldn't start (%s): the checklist won't load", failure);
		return true;
	}
	(void)file_thread.detach();
	return true;
}

<* The file thread's handle. A global, not a local: on Linux and macOS the new thread reads it after it starts (C3's
   posix threads hand it a pointer to it), so a local, gone once goggles_overlay_model_start returns, crashed the game. *>
Thread file_thread @local;

<*
 The background thread: the model's file looks (overlay_model.follow_files_once) and the overlay's Archipelago
 connection (overlay_archipelago), every quarter second, as long as the game runs. One thread for both: the
 Archipelago library's queues are read from one thread only.
*>
fn int follow_files_and_room_thread(void* unused) @local
{
	// why: C3 makes scratch memory (tmem) only on the main thread, and the model uses it for every file it touches
	@pool_init(mem, 64 * 1024)
	{
		for (usz look = 0; ; look++)
		{
			model.follow_files_once(look);
			archipelago_client.step(&model, look);
			(void)thread::sleep_ms(overlay_model::FOLLOW_INTERVAL_MS);
		}
	};
	return 0;
}

fn void goggles_overlay_view_begin() @export("goggles_overlay_view_begin")
{
	allow_scratch_memory_on_this_thread();
	model.mutex.lock();
	model.view_arena.reset();
}

fn void goggles_overlay_view_end() @export("goggles_overlay_view_end")
{
	allow_scratch_memory_on_this_thread();
	model.mutex.unlock();
}

// ------------------------------------------------------------------------------------------------------ reading

fn ZString goggles_overlay_status_text() @export("goggles_overlay_status_text")
{
	allow_scratch_memory_on_this_thread();
	return status_text_of(&model);
}
fn ZString goggles_overlay_save_status_text() @export("goggles_overlay_save_status_text")
{
	allow_scratch_memory_on_this_thread();
	return save_status_text_of(&model);
}
fn ZString goggles_overlay_notice_text() @export("goggles_overlay_notice_text")
{
	allow_scratch_memory_on_this_thread();
	return notice_text_of(&model);
}
fn ZString goggles_overlay_seed_name() @export("goggles_overlay_seed_name")
{
	allow_scratch_memory_on_this_thread();
	return seed_name_of(&model);
}
fn usz goggles_overlay_done_count() @export("goggles_overlay_done_count")
{
	allow_scratch_memory_on_this_thread();
	return done_count_of(&model);
}
fn bool goggles_overlay_has_checklist() @export("goggles_overlay_has_checklist")
{
	allow_scratch_memory_on_this_thread();
	return model.has_checklist;
}
fn bool goggles_overlay_track_save() @export("goggles_overlay_track_save")
{
	allow_scratch_memory_on_this_thread();
	return track_save_of(&model);
}
fn bool goggles_overlay_reachable_only() @export("goggles_overlay_reachable_only")
{
	allow_scratch_memory_on_this_thread();
	return reachable_only_of(&model);
}
fn usz goggles_overlay_area_count() @export("goggles_overlay_area_count")
{
	allow_scratch_memory_on_this_thread();
	return area_count_of(&model);
}

fn void goggles_overlay_area(usz area_index, Area* out) @export("goggles_overlay_area")
{
	allow_scratch_memory_on_this_thread();
	area_of(&model, area_index, out);
}

fn usz goggles_overlay_archipelago_line_count() @export("goggles_overlay_archipelago_line_count")
{
	allow_scratch_memory_on_this_thread();
	return model.archipelago_lines.len;
}

fn ZString goggles_overlay_archipelago_line(usz line_index) @export("goggles_overlay_archipelago_line")
{
	allow_scratch_memory_on_this_thread();
	return archipelago_line_of(&model, line_index);
}

fn CInt goggles_overlay_archipelago_line_kind(usz line_index) @export("goggles_overlay_archipelago_line_kind")
{
	allow_scratch_memory_on_this_thread();
	return archipelago_line_kind_of(&model, line_index);
}

fn void goggles_overlay_archipelago_client(ArchipelagoClientView* out) @export("goggles_overlay_archipelago_client")
{
	allow_scratch_memory_on_this_thread();
	*out = {
		.server = text_of(&model.view_arena, archipelago_client.server.str_view()),
		.slot_name = text_of(&model.view_arena, archipelago_client.slot_name.str_view()),
		.status_text = text_of(&model.view_arena, archipelago_client.status_text.str_view()),
		.state = (CInt)archipelago_client.state.ordinal,
		.can_connect = overlay_archipelago::can_connect(archipelago_client.state),
		.can_disconnect = overlay_archipelago::can_disconnect(archipelago_client.state),
	};
}

fn void goggles_overlay_archipelago_connect(ZString server, ZString password) @export("goggles_overlay_archipelago_connect")
{
	allow_scratch_memory_on_this_thread();
	archipelago_client.want_connect(server.str_view(), password.str_view());
}

fn void goggles_overlay_archipelago_disconnect() @export("goggles_overlay_archipelago_disconnect")
{
	allow_scratch_memory_on_this_thread();
	archipelago_client.want_disconnect();
}

fn usz goggles_overlay_check_count() @export("goggles_overlay_check_count")
{
	allow_scratch_memory_on_this_thread();
	return check_count_of(&model);
}

fn void goggles_overlay_check(usz check_index, Check* out) @export("goggles_overlay_check")
{
	allow_scratch_memory_on_this_thread();
	check_of(&model, check_index, out);
}

fn usz goggles_overlay_tracker_entry_count() @export("goggles_overlay_tracker_entry_count")
{
	allow_scratch_memory_on_this_thread();
	return seedchecklist::TRACKER_ENTRY_COUNT;
}

fn void goggles_overlay_tracker_entry(usz entry_index, TrackerEntry* out) @export("goggles_overlay_tracker_entry")
{
	allow_scratch_memory_on_this_thread();
	tracker_entry_of(&model, entry_index, out);
}

// ----------------------------------------------------------------------------------------------------- messages

fn void goggles_overlay_send(CInt message, usz index, bool value) @export("goggles_overlay_send")
{
	allow_scratch_memory_on_this_thread();
	if (try decoded = message_of(message, index, value)) model.update(decoded);
}

fn ZString goggles_overlay_notes() @export("goggles_overlay_notes")
{
	allow_scratch_memory_on_this_thread();
	return notes_of(&model);
}

fn void goggles_overlay_set_notes(ZString text) @export("goggles_overlay_set_notes")
{
	allow_scratch_memory_on_this_thread();
	model.edit_notes(text.str_view());
}

fn void goggles_overlay_settings(Settings* out) @export("goggles_overlay_settings")
{
	allow_scratch_memory_on_this_thread();
	*out = settings_of(&model);
}

fn void goggles_overlay_set_settings(Settings* settings) @export("goggles_overlay_set_settings")
{
	allow_scratch_memory_on_this_thread();
	model.change_settings(overlay_settings_from(settings));
}

fn usz goggles_overlay_hotkey_count() @export("goggles_overlay_hotkey_count")
{
	allow_scratch_memory_on_this_thread();
	return overlay_settings::HOTKEY_NAMES.len;
}

fn ZString goggles_overlay_hotkey_name(usz hotkey_index) @export("goggles_overlay_hotkey_name")
{
	allow_scratch_memory_on_this_thread();
	return hotkey_name_text(hotkey_index);
}

fn bool goggles_overlay_icon_pixels(ZString name, bool gray, char** pixels, uint* width, uint* height)
	@export("goggles_overlay_icon_pixels")
{
	allow_scratch_memory_on_this_thread();
	DecodedPicture? picture = model.icon_pixels(name.str_view(), gray);
	if (catch picture) return false;
	*pixels = picture.pixels.ptr;
	*width = picture.width;
	*height = picture.height;
	return true;
}

fn void goggles_overlay_log(ZString line) @export("goggles_overlay_log")
{
	allow_scratch_memory_on_this_thread();
	if (!model_ready.load()) return;
	model.log("%s", line.str_view());
}

// ------------------------------------------------------------------- the equipment radial menu (experimental)

<* Link's age (radial_equipment::LinkAge's number: 0 unknown, 1 child, 2 adult), read from the game now. *>
fn CInt goggles_overlay_link_age() @export("goggles_overlay_link_age")
{
	allow_scratch_memory_on_this_thread();
	return (CInt)model.link_age().ordinal;
}

<*
 The items the radial menu's section `section` (RadialSection's number: 0 equipment, 1 items) shows for `age`: up to
 `capacity` indexes into radial_equipment::RADIAL_EQUIPMENT_ITEMS written to `out`; returns how many.
*>
fn usz goggles_overlay_radial_items(CInt section, CInt age, usz* out, usz capacity) @export("goggles_overlay_radial_items")
{
	allow_scratch_memory_on_this_thread();
	if (section < 0 || section >= RadialSection::values.len || age < 0 || age >= LinkAge::values.len) return 0;
	return model.radial_items_to_show(RadialSection::from_ordinal(section), LinkAge::from_ordinal(age), out[:capacity]);
}

<*
 What bottle slot `slot` (0 to 4: BottleA to BottleE) holds, as the save says (radial_equipment::BottleContents's
 number; 0, UNKNOWN, before a save is read). Between view_begin and view_end.
*>
fn CInt goggles_overlay_radial_bottle_contents(usz slot) @export("goggles_overlay_radial_bottle_contents")
{
	allow_scratch_memory_on_this_thread();
	if (!model_ready.load() || slot >= radial_equipment::BOTTLE_SLOT_COUNT) return (CInt)BottleContents.UNKNOWN.ordinal;
	return (CInt)model.radial_owned_items.bottle_contents[slot].ordinal;
}

<*
 Asks the game to equip radial_equipment::RADIAL_EQUIPMENT_ITEMS[`item_index`] (through the companion Longshot mod);
 returns what became of it (equip_bridge::EquipRequestOutcome's number). Between view_begin and view_end.
*>
fn CInt goggles_overlay_radial_request_equip(usz item_index) @export("goggles_overlay_radial_request_equip")
{
	allow_scratch_memory_on_this_thread();
	if (!model_ready.load() || item_index >= radial_equipment::RADIAL_EQUIPMENT_ITEMS.len) return (CInt)EquipRequestOutcome.NOT_CONNECTED.ordinal;
	return (CInt)model.request_radial_equip(item_index).ordinal;
}

<*
 Asks the game to load the area Link is in again (through the companion Longshot mod): the Settings window's Developer
 button, in Debug builds only. Returns what became of it (equip_bridge::EquipRequestOutcome's number). Between view_begin
 and view_end.
*>
fn CInt goggles_overlay_request_area_reset() @export("goggles_overlay_request_area_reset")
{
	allow_scratch_memory_on_this_thread();
	if (!model_ready.load()) return (CInt)EquipRequestOutcome.NOT_CONNECTED.ordinal;
	return (CInt)model.request_area_reset().ordinal;
}

<* Can the radial menu be used here (the game runs under Longshot)? Outside Longshot it and its settings don't show. *>
fn bool goggles_overlay_radial_available() @export("goggles_overlay_radial_available")
{
	allow_scratch_memory_on_this_thread();
	if (!model_ready.load()) return false;
	return model.runs_under_longshot();
}

<*
 Tells the companion mod whether the radial menu shows now and what opened it (it holds the camera still meanwhile).
 Every frame, between view_begin and view_end.
*>
fn void goggles_overlay_radial_report_shown(bool open, bool opened_by_keyboard) @export("goggles_overlay_radial_report_shown")
{
	allow_scratch_memory_on_this_thread();
	if (!model_ready.load()) return;
	model.radial_bridge.report_menu_shown(open, opened_by_keyboard);
}

// The overlay testbed's stand-in for a save (tools/overlay_testbed: its Save flags window). Refused unless
// GOGGLES_OVERLAY_TEST_LONGSHOT is set, which only the testbed sets.

<* How many radial menu items there are (the testbed lists one switch per item). *>
fn usz goggles_overlay_test_radial_item_count() @export("goggles_overlay_test_radial_item_count")
{
	return radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT;
}

<*
 Item `item_index`'s name and the first of its save flags, each copied into its buffer (`capacity` bytes, cut short and
 always zero-ended). False for an index past the last item.
*>
fn bool goggles_overlay_test_radial_item(usz item_index, char* label_out, char* flag_out, usz capacity) @export("goggles_overlay_test_radial_item")
{
	if (item_index >= radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT || capacity == 0) return false;
	RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
	copy_zero_ended(label_out, capacity, item.label);
	copy_zero_ended(flag_out, capacity, item.first_save_flag());
	return true;
}

fn void copy_zero_ended(char* out, usz capacity, String text) @local
{
	usz length = text.len < capacity - 1 ? text.len : capacity - 1;
	out[:length] = ((char[])text)[:length];
	out[length] = 0;
}

<* Sets (`held`) or clears save flag `flag_name` in the testbed's stand-in for a save; the radial menu follows it. *>
fn void goggles_overlay_test_set_save_flag(ZString flag_name, bool held) @export("goggles_overlay_test_set_save_flag")
{
	allow_scratch_memory_on_this_thread();
	if (!model_ready.load()) return;
	if (!@ok(model.environment.get("GOGGLES_OVERLAY_TEST_LONGSHOT"))) return;
	model.mutex.lock();
	defer model.mutex.unlock();
	model.set_test_save_flag(flag_name.str_view(), held);
}

// ------------------------------------------------------------------------- the Map window (in development)

fn usz goggles_overlay_map_count() @export("goggles_overlay_map_count")
{
	allow_scratch_memory_on_this_thread();
	return model.map_count();
}

fn ZString goggles_overlay_map_name(usz map_index) @export("goggles_overlay_map_name")
{
	allow_scratch_memory_on_this_thread();
	return map_name_of(&model, map_index);
}

fn usz goggles_overlay_map_selected() @export("goggles_overlay_map_selected")
{
	allow_scratch_memory_on_this_thread();
	return model.map.selected_map;
}

fn CInt goggles_overlay_map_follow() @export("goggles_overlay_map_follow")
{
	allow_scratch_memory_on_this_thread();
	return (CInt)model.map.follow.ordinal;
}

fn void goggles_overlay_map_track_player() @export("goggles_overlay_map_track_player")
{
	allow_scratch_memory_on_this_thread();
	model.track_player();
}

fn void goggles_overlay_map_player(usz map_index, MapPlayer* out) @export("goggles_overlay_map_player")
{
	allow_scratch_memory_on_this_thread();
	MapPlayerView player = model.player_on_map(map_index);
	*out = { .on_map = player.on_map, .unknown = player.unknown, .x = player.x, .y = player.y, .facing = player.facing };
}

fn usz goggles_overlay_map_spot_count(usz map_index) @export("goggles_overlay_map_spot_count")
{
	allow_scratch_memory_on_this_thread();
	return model.map_spot_count(map_index);
}

fn void goggles_overlay_map_spot(usz map_index, usz spot_number, MapSpot* out) @export("goggles_overlay_map_spot")
{
	allow_scratch_memory_on_this_thread();
	map_spot_of(&model, map_index, spot_number, out);
}

fn CInt goggles_overlay_map_icon_count() @export("goggles_overlay_map_icon_count")
{
	return (CInt)map_layout::MAP_ICON_KIND_NAMES.len;
}

fn ZString goggles_overlay_map_icon_name(CInt icon) @export("goggles_overlay_map_icon_name")
{
	return map_icon_name_of(icon);
}

fn bool goggles_overlay_map_pixels(usz map_index, char** pixels, uint* width, uint* height) @export("goggles_overlay_map_pixels")
{
	allow_scratch_memory_on_this_thread();
	DecodedPicture? picture = model.map_picture(map_index);
	if (catch picture) return false;
	*pixels = picture.pixels.ptr;
	*width = picture.width;
	*height = picture.height;
	return true;
}
