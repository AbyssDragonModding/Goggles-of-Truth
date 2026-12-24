// Tests for goggles::overlay::overlay_library (src/overlay/overlay_library.c3): Zig's test of overlay_library.zig, the C
// layout overlay_model_api.h gives the view, and the exported functions' bodies on a model of the test's own (made
// under the system's temporary folder; no real game or save folder is touched). The exported functions themselves
// are only in the overlay-model DLL; the parity driver in the side-session notes ran them against Zig's DLL.
module goggles::tests::overlay::overlay_library;
import goggles::overlay::overlay_library, goggles::overlay::overlay_model, goggles::core::fs, goggles::core::seedchecklist;
import goggles::platform::env, goggles::platform::overlay_settings;
import std::io, std::time;

fn void maps_compasses_and_keys_know_their_dungeon() @test
{
	assert(overlay_library::tracker_dungeon_of("map_InsideTheDekuTree")!!.name == "Deku Tree");
	assert(overlay_library::tracker_dungeon_of("compass_InsideTheDekuTree")!!.rank == 0);
	// a dungeon's keys go with its map and compass
	assert(overlay_library::tracker_dungeon_of("map_ForestTemple")!!.rank == overlay_library::tracker_dungeon_of("small_keys_ForestTemple")!!.rank);
	assert(overlay_library::tracker_dungeon_of("map_ForestTemple")!!.rank == overlay_library::tracker_dungeon_of("boss_key_ForestTemple")!!.rank);
	assert(overlay_library::tracker_dungeon_of("small_keys_InsideGanonCastle")!!.rank > overlay_library::tracker_dungeon_of("map_IceCavern")!!.rank);
	assert(!@ok(overlay_library::tracker_dungeon_of("hookshot")));
	foreach (entry : seedchecklist::TRACKER_ENTRIES)
	{
		if (entry.group == DUNGEON_ITEMS) assert(@ok(overlay_library::tracker_dungeon_of(entry.id)));
	}
	// Gerudo Training Ground and Ganon's Castle come after the ten map dungeons, at 10 + their place in
	// logic::KEY_DUNGEONS (as Zig ranks them: 16 and 17, not 10 and 11)
	assert(overlay_library::tracker_dungeon_of("small_keys_GerudoTrainingGround")!!.rank == 16);
	assert(overlay_library::tracker_dungeon_of("boss_key_InsideGanonCastle")!!.rank == 17);
	assert(!@ok(overlay_library::tracker_dungeon_of("map_Nowhere")));
}

fn usz offset_in(void* value, void* member) @local => (usz)member - (usz)value;

fn void the_c_types_have_the_layout_the_view_reads() @test
{
	$if usz::size == 8:
		overlay_library::Settings settings;
		// 0.9.2's radial menu settings sit at the end: the size grows to 48, the offsets before them stay
		assert(overlay_library::Settings::size == 48);
		assert(offset_in(&settings, &settings.radial_menu_enabled) == 40);
		assert(offset_in(&settings, &settings.radial_key_index) == 41);
		assert(offset_in(&settings, &settings.radial_pad_open_index) == 43);
		// 0.9.0's Map icon size sits at the end: the size grows, the offsets before it stay
		assert(offset_in(&settings, &settings.map_icon_scale) == 32);
		assert(offset_in(&settings, &settings.theme_index) == 36);
		assert(offset_in(&settings, &settings.menu_hotkey_index) == 16);
		assert(offset_in(&settings, &settings.window_opacity) == 28);
		assert(offset_in(&settings, &settings.windows_leave_game) == 3);
		// 0.9.0's Notes window switch sits in the padding: the size and the offsets around it stay
		assert(offset_in(&settings, &settings.show_notes_window) == 4);
		// the Hide window headers switch sits in the padding too
		assert(offset_in(&settings, &settings.hide_window_headers) == 6);
		// and the Lock windows switch in its last byte
		assert(offset_in(&settings, &settings.lock_windows) == 7);
		overlay_library::TrackerEntry entry;
		// since 0.9.0 the texts are zero-terminated pointers (ZString, const char*): 8 bytes each
		assert(overlay_library::TrackerEntry::size == 56);
		assert(offset_in(&entry, &entry.group) == 28);
		assert(offset_in(&entry, &entry.dungeon_rank) == 48);
		assert(offset_in(&entry, &entry.icon_gray) == 24);
		assert(offset_in(&entry, &entry.level) == 32 && offset_in(&entry, &entry.max) == 33);
		assert(offset_in(&entry, &entry.corner_count) == 36 && offset_in(&entry, &entry.dungeon_name) == 40);
		overlay_library::Area area;
		assert(overlay_library::Area::size == 40 && offset_in(&area, &area.collapsed) == 32);
		// 0.9.0's Reachable only flags sit in the padding: the sizes and the offsets around them stay
		assert(offset_in(&area, &area.hidden) == 33);
		overlay_library::Check check;
		assert(overlay_library::Check::size == 32 && offset_in(&check, &check.done) == 16);
		assert(offset_in(&check, &check.hidden) == 17);
		// 0.9.2's shop shelf seen and price sit in the padding: the size and the offsets around them stay
		assert(offset_in(&check, &check.seen) == 18 && offset_in(&check, &check.price) == 20);
		assert(offset_in(&check, &check.owner_name) == 24);
		overlay_library::MapSpot spot;
		assert(overlay_library::MapSpot::size == 24 && offset_in(&spot, &spot.seen) == 14 && offset_in(&spot, &spot.check_index) == 16);
		overlay_library::ArchipelagoClientView client;
		assert(overlay_library::ArchipelagoClientView::size == 32 && offset_in(&client, &client.state) == 24);
	$endif
}

fn void messages_decode_as_overlay_model_api_numbers_them() @test
{
	assert(overlay_library::message_of(0, 4, false)!!.kind == TOGGLE_CHECK);
	assert(overlay_library::message_of(0, 4, false)!!.index == 4);
	assert(overlay_library::message_of(1, 2, false)!!.kind == TOGGLE_AREA);
	assert(overlay_library::message_of(2, 9, false)!!.kind == TRACKER_STEP_UP);
	assert(overlay_library::message_of(3, 9, false)!!.kind == TRACKER_STEP_BACK);
	assert(overlay_library::message_of(4, 0, false)!!.kind == COLLAPSE_ALL);
	assert(overlay_library::message_of(5, 0, false)!!.kind == EXPAND_ALL);
	assert(overlay_library::message_of(6, 0, true)!!.kind == SET_TRACK_SAVE);
	assert(overlay_library::message_of(6, 0, true)!!.on);
	assert(overlay_library::message_of(8, 0, true)!!.kind == SET_REACHABLE_ONLY);
	assert(overlay_library::message_of(8, 0, true)!!.on);
	assert(overlay_library::message_of(7, 0, false)!!.kind == RELOAD);
	// 9 and 10 are the Map window's (test/overlay/overlay_map_test.c3)
	assert(overlay_library::message_of(9, 2, false)!!.kind == SELECT_MAP);
	assert(overlay_library::message_of(10, 0, true)!!.kind == SET_MAP_FOLLOW);
	assert(!@ok(overlay_library::message_of(11, 0, false)));
	assert(!@ok(overlay_library::message_of(-1, 0, false)));
}

fn void texts_are_never_null_and_hotkeys_past_the_list_are_empty() @test => @pool()
{
	String nothing;
	ZString text = overlay_library::text_of(tmem, nothing);
	assert(text != null && text.len() == 0);
	// a slice of a longer text comes out zero-terminated at its own end
	assert(overlay_library::text_of(tmem, "Kokiri Forest"[:6]).str_view() == "Kokiri");
	assert(overlay_library::hotkey_name_text(0) == overlay_settings::HOTKEY_NAMES[0]);
	ZString past = overlay_library::hotkey_name_text(overlay_settings::HOTKEY_NAMES.len);
	assert(past != null && past.len() == 0);
	overlay_library::Settings from_view = {
		.show_checks_window = true, .windows_leave_game = true, .hotkey_index = 3, .menu_hotkey_index = 4,
		.icon_size = 50, .window_opacity = 0.5f };
	overlay_settings::OverlaySettings back = overlay_library::overlay_settings_from(&from_view);
	assert(back.show_checks_window && !back.show_items_window && back.windows_leave_game && back.hotkey_index == 3);
	assert(!back.show_notes_window);
	from_view.show_notes_window = true;
	assert(overlay_library::overlay_settings_from(&from_view).show_notes_window);
	assert(back.menu_hotkey_index == 4 && back.icon_size == 50 && back.window_opacity == 0.5f);
	assert(!back.hide_window_headers);
	from_view.hide_window_headers = true;
	assert(overlay_library::overlay_settings_from(&from_view).hide_window_headers);
	assert(!back.lock_windows);
	from_view.lock_windows = true;
	assert(overlay_library::overlay_settings_from(&from_view).lock_windows);
	assert(!back.radial_menu_enabled);
	from_view.radial_menu_enabled = true;
	from_view.radial_key_index = 7;
	from_view.radial_pad_hold_index = 2;
	from_view.radial_pad_open_index = 9;
	overlay_settings::OverlaySettings radial_back = overlay_library::overlay_settings_from(&from_view);
	assert(radial_back.radial_menu_enabled && radial_back.radial_key_index == 7);
	assert(radial_back.radial_pad_hold_index == 2 && radial_back.radial_pad_open_index == 9);
}

fn String text_string(ZString text) @local => text.str_view();

fn void the_view_reads_the_model_through_the_c_types() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String root = fs::join(tmem, (String)temporary_root, string::tformat("goggles_overlay_library_test_%d", (long)time::now()));
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "GogglesOfTruth_LIB");
	fs::make_path(seed_folder)!!;
	fs::write_all(fs::join(tmem, seed_folder, "spoiler.json"),
		"{\"seed\": \"1\", \"locations\": {\"KF Midos Top Left Chest\": \"Small Key (Forest Temple)\", \"Song from Saria\": \"Bow\"}}")!!;
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer model.free();

	// no checklist: empty texts and counts, `out` untouched, every tracker button at 0 of 1
	assert(text_string(overlay_library::seed_name_of(&model)) == "");
	assert(text_string(overlay_library::save_status_text_of(&model)) == "");
	assert(text_string(overlay_library::notes_of(&model)) == "");
	assert(overlay_library::area_count_of(&model) == 0 && overlay_library::check_count_of(&model) == 0);
	assert(overlay_library::done_count_of(&model) == 0 && !overlay_library::track_save_of(&model));
	overlay_library::Area area = { .check_start = 777 };
	overlay_library::area_of(&model, 0, &area);
	assert(area.check_start == 777);
	overlay_library::TrackerEntry entry;
	overlay_library::tracker_entry_of(&model, 0, &entry);
	assert(entry.level == 0 && entry.max == 1 && entry.dungeon_rank == -1);

	model.checklist = seedchecklist::load_from_seed_folder(mem, seed_folder, null)!!;
	model.has_checklist = true;
	model.refresh_status();
	assert(text_string(overlay_library::status_text_of(&model)) == "GogglesOfTruth_LIB   ·   0 / 2 checks done   (scan the game in the randomizer to sort every check into its area)");
	assert(text_string(overlay_library::seed_name_of(&model)) == "GogglesOfTruth_LIB");
	assert(overlay_library::check_count_of(&model) == 2 && overlay_library::area_count_of(&model) == model.checklist.areas.len);
	overlay_library::Check check;
	overlay_library::check_of(&model, 1, &check);
	assert(text_string(check.location_name) == model.checklist.checks[1].location_name && !check.done);
	overlay_library::Check untouched = { .done = true };
	overlay_library::check_of(&model, 2, &untouched);
	assert(untouched.done && untouched.location_name == null);
	// Track save is on for a new seed: its line shows (empty until a look)
	assert(overlay_library::track_save_of(&model));
	model.save_status_text.append("Track save: following slot_00");
	assert(text_string(overlay_library::save_status_text_of(&model)) == "Track save: following slot_00");
	model.update(overlay_library::message_of(6, 0, false)!!);
	assert(text_string(overlay_library::save_status_text_of(&model)) == "");

	// the Forest Temple's small keys: a dungeon button with a count
	usz keys_index = seedchecklist::tracker_entry_index("small_keys_ForestTemple")!!;
	model.update(overlay_library::message_of(2, keys_index, false)!!);
	overlay_library::tracker_entry_of(&model, keys_index, &entry);
	assert(entry.level == 1 && entry.group == (CInt)seedchecklist::TrackerGroup.DUNGEON_ITEMS.ordinal);
	assert(text_string(entry.dungeon_name) == "Forest Temple" && entry.dungeon_rank == 3);
	assert(entry.corner_count == 1);
	assert(text_string(entry.state_text) == string::tformat("%s 1/%d", text_string(entry.label), (int)entry.max));
	// past the last entry: untouched
	overlay_library::TrackerEntry past = { .level = 99 };
	overlay_library::tracker_entry_of(&model, seedchecklist::TRACKER_ENTRY_COUNT, &past);
	assert(past.level == 99);

	overlay_library::Settings settings = overlay_library::settings_of(&model);
	assert(settings.hotkey_index == overlay_settings::DEFAULT_HOTKEY_INDEX && settings.icon_size == overlay_settings::DEFAULTS.icon_size);
	assert(settings.show_checks_window == overlay_settings::DEFAULTS.show_checks_window);
}

fn void the_ladder_and_the_bronze_scale_show_in_the_overlay_only_with_their_settings() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String root = fs::join(tmem, (String)temporary_root, string::tformat("goggles_overlay_features_test_%d", (long)time::now()));
	defer (void)fs::delete_tree(root);
	fs::make_path(root)!!;
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	usz ladder = seedchecklist::tracker_entry_index("ladder")!!;
	usz scale = seedchecklist::tracker_entry_index("scale")!!;
	foreach (bool features_on : (bool[2]){ false, true })
	{
		OverlayModel model;
		model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
		defer model.free();
		String spoiler = string::tformat(`{"settings": {"hardcore_swimming_requires_bronze_scale": %s, "hardcore_climbing_requires_ladder": %s}, "locations": {"Kokiri Forest Chest 4": "Ladder"}}`, features_on, features_on);
		model.checklist = seedchecklist::from_spoiler_text(mem, spoiler, root, null)!!;
		model.has_checklist = true;
		model.update(overlay_library::message_of(2, scale, false)!!);
		overlay_library::TrackerEntry entry;
		overlay_library::tracker_entry_of(&model, ladder, &entry);
		// a button the seed doesn't have is in no section of the view's
		CInt equipment = (CInt)seedchecklist::TrackerGroup.EQUIPMENT.ordinal;
		assert(entry.group == (features_on ? equipment : overlay_library::NO_TRACKER_GROUP));
		assert(text_string(entry.icon_name) == "Item_Ladder" && entry.icon_gray);
		overlay_library::tracker_entry_of(&model, scale, &entry);
		assert(entry.group == equipment && entry.level == 1 && entry.max == (features_on ? 3 : 2));
		assert(text_string(entry.state_text) == (features_on ? "✓ Bronze Scale" : "✓ Silver Scale"));
		assert(text_string(entry.icon_name) == (features_on ? "Item_Scale_Bronze" : "Item_Scale_Silver") && !entry.icon_gray);
	}
	// without a seed: no Ladder either
	OverlayModel empty;
	empty.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer empty.free();
	overlay_library::TrackerEntry none;
	overlay_library::tracker_entry_of(&empty, ladder, &none);
	assert(none.group == overlay_library::NO_TRACKER_GROUP);
}

fn void an_archipelago_seeds_checks_and_log_reach_the_view() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String root = fs::join(tmem, (String)temporary_root, string::tformat("goggles_overlay_ap_test_%d", (long)time::now()));
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "GoT_AP_LIB_ABCDEF");
	fs::make_path(seed_folder)!!;
	fs::write_all(fs::join(tmem, seed_folder, "spoiler.json"),
		`{"seed": "1", "locations": {"KF Midos Top Left Chest": "Archipelago Item", "Song from Saria": "Bow"}}`)!!;
	fs::write_all(fs::join(tmem, seed_folder, seedchecklist::ARCHIPELAGO_ITEMS_FILE_NAME),
		"other_player\tKF Midos Top Left Chest\tMalon\tProgressive Sword\n")!!;
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer model.free();
	model.checklist = seedchecklist::load_from_seed_folder(mem, seed_folder, null)!!;
	model.has_checklist = true;
	usz chest = 0;
	foreach (usz index, check : model.checklist.checks) if (check.location_name == "KF Midos Top Left Chest") chest = index;
	overlay_library::Check check;
	overlay_library::check_of(&model, chest, &check);
	// another player's item: its own name and its owner, not the stand-in
	assert(text_string(check.item_name) == "Progressive Sword" && text_string(check.owner_name) == "Malon");
	overlay_library::check_of(&model, 1 - chest, &check);
	assert(text_string(check.item_name) == "Bow" && text_string(check.owner_name) == "");

	model.archipelago_lines = overlay_model::archipelago_log_lines(tmem, "sent\tYou found Malon's Progressive Sword\nchat\tMalon: thanks\n");
	assert(text_string(overlay_library::archipelago_line_of(&model, 0)) == "You found Malon's Progressive Sword");
	// the header's GogglesOverlayLogKind numbers
	assert(overlay_library::archipelago_line_kind_of(&model, 0) == 5);
	assert(overlay_library::archipelago_line_kind_of(&model, 1) == 4);
	assert(overlay_library::archipelago_line_kind_of(&model, 2) == 0, "past the end: the window's own kind");
	model.archipelago_lines = {};
}
