// Tests for goggles::overlay::overlay_model (src/overlay/overlay_model.c3): Zig's two tests of OverlayModel.zig, then
// the update, settings, log and file-following steps on a model whose folders are under the system's temporary folder.
// The user's real game, emulator and save folders are never read or written.
module goggles::tests::overlay::overlay_model;
import goggles::overlay::overlay_model, goggles::core::fs, goggles::platform::env, goggles::platform::overlay_settings;
import goggles::core::seedchecklist, goggles::core::archipelago_log;
import goggles::formats::png, goggles::game::itemicons;
import std::io, std::time, std::thread;

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_overlay_model_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

fn void write_test_file(String path, String text) @local
{
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, text)!!;
}

fn String read_text(String path) @local => (String)fs::read_all(tmem, path)!!;

fn void the_scans_locations_are_read_from_checklist_locations_tsv() @test => @pool()
{
	DynamicArenaAllocator arena;
	arena.init(mem, 4096);
	defer arena.free();
	LocationAreas areas;
	CheckObjectKeys keys;
	overlay_model::parse_locations(&arena, "# header\nKF Midos Top Left Chest\tKokiriForest\t11,x,12\r\nSong from Saria\t\t\n", &areas, &keys);
	assert(areas.get("KF Midos Top Left Chest")!! == "KokiriForest");
	assert(!@ok(areas.get("Song from Saria")));
	ulong[] chest_keys = keys.get("KF Midos Top Left Chest")!!;
	assert(chest_keys.len == 2 && chest_keys[0] == 11 && chest_keys[1] == 12);
	assert(!@ok(keys.get("Song from Saria")));
}

fn void the_scans_rules_are_read_from_the_fourth_column() @test => @pool()
{
	DynamicArenaAllocator arena;
	arena.init(mem, 4096);
	defer arena.free();
	LocationAreas areas;
	CheckObjectKeys keys;
	CheckRules rules;
	overlay_model::parse_locations(&arena, "KF Kokiri Sword Chest\tKokiriForest\t\toverworld:KokiriForest:cf\r\nOld\tKokiriForest\t\nNew\t\t\tnot_a_rule\n", &areas, &keys, &rules);
	assert(rules.len() == 1);
	assert(rules.get("KF Kokiri Sword Chest")!!.overworld.kf_free);
	assert(areas.get("KF Kokiri Sword Chest")!! == "KokiriForest");
}

fn void the_mods_folder_the_launcher_handed_the_game_is_the_one_shown() @test => @pool()
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	// the system's own separators (a "C:\..." path has no folders on Linux)
	variables.set("LONGSHOT_PROFILE", fs::join(tmem, "data", "profiles", "p-2"));
	ProgramEnvironment environment = { .variables = &variables, .app_dir = "" };
	String[] listed = { fs::join(tmem, "data", "profiles", "default", "mods"), fs::join(tmem, "data", "profiles", "p-2", "mods") };
	assert(overlay_model::played_mods_folder(&environment, listed)!! == listed[1]);
	assert(!@ok(overlay_model::played_mods_folder(&environment, {})));
	// HOS_MODS wins over the profile; nothing handed: the first one listed
	variables.set("HOS_MODS", listed[0]);
	assert(overlay_model::played_mods_folder(&environment, listed)!! == listed[0]);
	EnvironmentVariables none;
	none.init(mem);
	defer none.free();
	ProgramEnvironment plain = { .variables = &none, .app_dir = "" };
	assert(overlay_model::played_mods_folder(&plain, listed)!! == listed[0]);
}

fn void object_keys_keep_every_number_and_skip_the_rest() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 4096);
	defer arena.free();
	LocationAreas areas;
	CheckObjectKeys keys;
	// empty pieces and fields, the largest key, one past it, a word: only the numbers are kept
	overlay_model::parse_locations(&arena, "A\t\t18446744073709551615,,18446744073709551616,abc,7\r\r\n\nB\tArea\n", &areas, &keys);
	ulong[] a_keys = keys.get("A")!!;
	assert(a_keys.len == 2 && a_keys[0] == ~(ulong)0 && a_keys[1] == 7);
	assert(!@ok(areas.get("A")));
	assert(areas.get("B")!! == "Area");
}

fn void settings_from_the_view_are_kept_in_range_and_logged() @test => @pool()
{
	String root = make_scratch_folder("settings");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer model.free();
	OverlaySettings wanted = overlay_settings::DEFAULTS;
	wanted.icon_size = 1000;
	wanted.window_opacity = float::nan;
	wanted.hotkey_index = 99;
	wanted.menu_hotkey_index = 3;
	model.change_settings(wanted);
	assert(model.settings_unsaved);
	assert(model.settings.icon_size == overlay_settings::MAX_ICON_SIZE);
	assert(model.settings.window_opacity == overlay_settings::MAX_WINDOW_OPACITY);
	assert(model.settings.hotkey_index == overlay_settings::DEFAULT_HOTKEY_INDEX);
	assert(model.settings.menu_hotkey_index == 3);
	// the same settings again: nothing changes
	model.settings_unsaved = false;
	model.change_settings(wanted);
	assert(!model.settings_unsaved);
	// the Hide window headers switch alone is a change to save
	wanted.hide_window_headers = true;
	model.change_settings(wanted);
	assert(model.settings_unsaved && model.settings.hide_window_headers);
	model.settings_unsaved = false;
	// so is the Lock windows switch
	wanted.lock_windows = true;
	model.change_settings(wanted);
	assert(model.settings_unsaved && model.settings.lock_windows);
	model.settings_unsaved = false;
	// a new show/hide key is logged
	wanted.hotkey_index = 1;
	model.change_settings(wanted);
	String log_text = read_text(fs::join(tmem, root, overlay_model::LOG_FILE_NAME));
	assert(log_text == string::tformat("the show/hide key is now %s (was %s)\n", overlay_settings::HOTKEY_NAMES[1],
		overlay_settings::HOTKEY_NAMES[overlay_settings::DEFAULT_HOTKEY_INDEX]));
	// no randomizer folder known: the file isn't written, but it is no longer waiting
	model.write_unsaved_files();
	assert(!model.settings_unsaved);
	assert(!fs::exists(fs::join(tmem, root, "overlay_settings.toml")));
}

fn void a_missing_config_says_so_and_the_log_starts_over_past_256_kb() @test => @pool()
{
	String root = make_scratch_folder("config");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer model.free();
	assert(model.status_text.str_view() == "Goggles of Truth: looking for the seed...");
	model.read_config();
	assert(model.status_text.str_view() == "Goggles of Truth: overlay_config.toml is missing. Press Install to game in the randomizer's Checklist tab again.");
	String log_path = fs::join(tmem, root, overlay_model::LOG_FILE_NAME);
	assert(read_text(log_path) == string::tformat("overlay_config.toml couldn't be read in %s\n", root));
	// past 256 KB the log starts over; at exactly 256 KB it is kept
	char[] big = alloc::new_array(tmem, char, 256 * 1024);
	big[..] = 'x';
	fs::write_all(log_path, big)!!;
	model.log("line %d", 2);
	assert(read_text(log_path).len == 256 * 1024 + "line 2\n".len);
	model.log("line %d", 3);
	assert(read_text(log_path) == "line 3\n");
	// a config that isn't TOML
	write_test_file(fs::join(tmem, root, "overlay_config.toml"), "app_folder = \n");
	model.read_config();
	assert(model.status_text.str_view() == "Goggles of Truth: overlay_config.toml can't be read. Press Install to game in the randomizer again.");
}

fn void the_config_names_the_randomizer_and_the_mods_folder() @test => @pool()
{
	String root = make_scratch_folder("config_read");
	defer (void)fs::delete_tree(root);
	String overlay_folder = fs::join(tmem, root, "game", "goggles_overlay");
	String app_folder = fs::join(tmem, root, "app");
	fs::make_path(overlay_folder)!!;
	write_test_file(fs::join(tmem, app_folder, "overlay_settings.toml"), "[overlay]\nicon_size = 48\n");
	DString config = dstring::temp("");
	config.appendf("app_folder = '%s'\nmods_folders = ['%s', 7, '%s']\n", app_folder, fs::join(tmem, root, "mods_a"), fs::join(tmem, root, "mods_b"));
	write_test_file(fs::join(tmem, overlay_folder, "overlay_config.toml"), config.str_view());
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	variables.set("HOS_MODS", fs::join(tmem, root, "mods_b"));
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = overlay_folder }, overlay_folder)!!;
	defer model.free();
	model.read_config();
	assert(model.app_folder == app_folder);
	assert(model.mods_folder == fs::join(tmem, root, "mods_b"));
	assert(model.settings.icon_size == 48);
	assert(model.known_settings_mtime.known);
	// no seed is switched on in a folder that isn't a game's mods folder
	model.follow_files_once(0);
	assert(!model.has_checklist);
	assert(model.status_text.str_view() == string::tformat("Goggles of Truth: no seed is switched on in %s. Generate one in the randomizer.", model.mods_folder));
	// the window changes the keys: read again on the next look
	thread::sleep_ms(20);
	write_test_file(fs::join(tmem, app_folder, "overlay_settings.toml"), "[overlay]\nhotkey = \"F2\"\n");
	model.follow_settings();
	assert(overlay_settings::HOTKEY_NAMES[model.settings.hotkey_index] == "F2");
	// the scan's locations are read and the areas kept
	write_test_file(fs::join(tmem, app_folder, "checklist_locations.tsv"), "Song from Saria\tSacredForestMeadow\t5\n");
	model.follow_locations();
	assert(model.has_locations);
	assert(model.location_areas.get("Song from Saria")!! == "SacredForestMeadow");
}

fn void messages_change_the_checklist_and_mark_it_unsaved() @test => @pool()
{
	String root = make_scratch_folder("messages");
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "GogglesOfTruth_TEST");
	write_test_file(fs::join(tmem, seed_folder, "spoiler.json"),
		"{\"seed\": \"1\", \"locations\": {\"KF Midos Top Left Chest\": \"Hookshot\", \"Song from Saria\": \"Bow\"}}");
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer model.free();
	// no checklist: only Reload is kept
	model.update({ .kind = RELOAD });
	assert(model.reload_wanted && !model.progress_unsaved);
	model.update({ .kind = TOGGLE_CHECK, .index = 0 });
	assert(!model.progress_unsaved);
	model.checklist = seedchecklist::load_from_seed_folder(mem, seed_folder, null)!!;
	model.has_checklist = true;
	// out of range: nothing
	model.update({ .kind = TOGGLE_CHECK, .index = 2 });
	model.update({ .kind = TRACKER_STEP_UP, .index = seedchecklist::TRACKER_ENTRY_COUNT });
	assert(!model.progress_unsaved);
	model.update({ .kind = TOGGLE_CHECK, .index = 0 });
	assert(model.progress_unsaved);
	assert(model.status_text.str_view() == "GogglesOfTruth_TEST   \u00B7   1 / 2 checks done   (scan the game in the randomizer to sort every check into its area)");
	model.update({ .kind = SET_TRACK_SAVE, .on = false });
	assert(!model.checklist.track_save && model.save_watcher_reset_wanted);
	model.edit_notes("Barren: Fire Temple");
	assert(model.checklist.notes.str_view() == "Barren: Fire Temple");
	// written by the background thread, through the overlay's own temporary file
	model.write_unsaved_files();
	assert(!model.progress_unsaved);
	String progress = read_text(fs::join(tmem, seed_folder, "checklist.toml"));
	assert(progress.contains("Barren: Fire Temple"));
	assert(model.known_progress_mtime.known);
	// the notice: none until shown, gone after its time
	assert(model.current_notice() == "");
	model.show_notice("Hardcore: test");
	assert(model.current_notice() == "Hardcore: test");
	model.notice_until_nanoseconds = 1;
	assert(model.current_notice() == "");
}

fn void icons_are_read_once_from_the_randomizers_cache() @test => @pool()
{
	String root = make_scratch_folder("icons");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer model.free();
	// no randomizer folder: no icons
	assert(!@ok(model.icon_pixels("Item_Hookshot", false)));
	model.app_folder = root.copy(mem);
	char[4 * 2 * 1] pixels = { 1, 2, 3, 4, 5, 6, 7, 8 };
	char[] png_bytes = png::encode_rgba(tmem, &pixels, 2, 1);
	String folder = itemicons::cache_folder(tmem, root);
	fs::make_path(folder)!!;
	fs::write_all(fs::join(tmem, folder, "Item_Hookshot_gray.png"), png_bytes)!!;
	DecodedPicture picture = model.icon_pixels("Item_Hookshot", true)!!;
	assert(picture.width == 2 && picture.height == 1 && picture.pixels[4] == 5);
	assert(!@ok(model.icon_pixels("Item_Hookshot", false)));
	// remembered: the file going away changes nothing
	fs::delete_file(fs::join(tmem, folder, "Item_Hookshot_gray.png"))!!;
	assert(model.icon_pixels("Item_Hookshot", true)!!.pixels.ptr == picture.pixels.ptr);
	// a name past Zig's 160-byte buffer has no icon
	char[200] long_name;
	long_name[..] = 'a';
	assert(!@ok(model.icon_pixels((String)&long_name, false)));
}

fn void an_archipelago_log_file_becomes_its_lines() @test => @pool()
{
	// a file from before the kinds: every line is the window's own
	LogLine[] lines = overlay_model::archipelago_log_lines(tmem, "Joining archipelago.gg:38281 as Link...\r\n\r\nConnected as your slot\nItems: Hookshot arrived in the game.");
	assert(lines.len == 3, "%d lines", lines.len);
	assert(lines[0].text == "Joining archipelago.gg:38281 as Link..." && lines[0].kind == INFO);
	assert(lines[1].text == "Connected as your slot");
	assert(lines[2].text == "Items: Hookshot arrived in the game.");
	assert(overlay_model::archipelago_log_lines(tmem, "").len == 0, "no file: no lines (the window hides)");
	// the window's file: each line's kind before a tab
	LogLine[] kinds = overlay_model::archipelago_log_lines(tmem, "chat\tZelda: hi\nreceived\tMalon found your Hookshot\nerror\tSeed: making it failed.\n");
	assert(kinds.len == 3);
	assert(kinds[0].kind == CHAT && kinds[0].text == "Zelda: hi");
	assert(kinds[1].kind == ITEM_RECEIVED && kinds[1].text == "Malon found your Hookshot");
	assert(kinds[2].kind == ERROR);
}
