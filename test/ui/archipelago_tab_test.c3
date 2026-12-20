// Tests for goggles::ui::archipelago_tab (src/ui/archipelago_tab.c3): the pure model (no window, no network), and
// that the Archipelago tab is in this build exactly when it should be. Only with the GOGGLES_ARCHIPELAGO feature, as the
// tab (the window's `debug` and `release` targets; `c3c test` builds the `debug` target).
module goggles::tests::ui::archipelago_tab @feat(GOGGLES_ARCHIPELAGO);
import goggles::ui::archipelago_tab, goggles::ui::layout, goggles::platform::archipelago;
import goggles::archipelago::apworld_package, goggles::platform::archipelago_install, goggles::platform::env;
import goggles::core::fs, goggles::core::bytes;
import std::io, std::time;

fn void the_tab_is_a_tab_of_its_own() @test
{
	// in Release builds too, so never inside the Debug tab
	assert(!layout::DEBUG_TOOLS_TAB || !((String)$embed("../../src/ui/pages/debug_tools.xml")).contains("@@page archipelago@@"),
		"the Archipelago page's marker is in the Debug tab");
	assert(((String)$embed("../../src/ui/main.xml")).contains("@@page archipelago@@"), "main.xml has no Archipelago page marker");
	String window_xml = layout::window_xml(mem)!!;
	defer free(window_xml);
	assert(window_xml.contains("Name=\"ap_server\""), "no Archipelago page in the window");
}

fn void the_library_is_linked_on_windows_and_linux_x64() @test
{
	$if (env::WIN32 || env::LINUX) && env::ARCH_TYPE == ArchType.X86_64:
		assert(archipelago::is_available(), "the Archipelago client library is missing or older than archipelago.c3l");
		assert(archipelago::status() == IDLE);
		// nothing connected: every queue is empty, and sending is a no-op
		assert(@catch(archipelago::next_received_item()));
		assert(@catch(archipelago::next_checked_location()));
		archipelago::send_checks({ 1, 2, 3 });
		archipelago::disconnect();
	$else
		assert(!archipelago::is_available());
		assert(archipelago::status() == UNAVAILABLE);
	$endif
}

fn void status_changes_are_logged_once() @test
{
	ArchipelagoModel model;
	model.init(mem);
	defer model.free();
	model.apply({ .kind = STATUS_CHANGED, .status = CONNECTING });
	model.apply({ .kind = STATUS_CHANGED, .status = CONNECTING });
	model.apply({ .kind = STATUS_CHANGED, .status = AUTHENTICATED });
	assert(model.status == AUTHENTICATED);
	assert(model.log_lines.len() == 2);
	assert(model.log_lines[0] == archipelago_tab::status_text(CONNECTING));
	assert(model.log_lines[1] == archipelago_tab::status_text(AUTHENTICATED));
}

fn void items_follow_the_server_and_a_clear_starts_over() @test
{
	ArchipelagoModel model;
	model.init(mem);
	defer model.free();
	model.apply({ .kind = ITEM_RECEIVED, .item = { .item_id = 7, .is_new = false } });
	model.apply({ .kind = ITEM_RECEIVED, .item = { .item_id = 9, .is_new = true } });
	assert(model.received_items.len() == 2 && model.received_items[1].item_id == 9);
	model.apply({ .kind = ITEMS_CLEARED });
	assert(model.received_items.len() == 0);
	model.apply({ .kind = ITEM_RECEIVED, .item = { .item_id = 7 } });
	assert(model.received_items.len() == 1);
}

fn void a_location_is_counted_once() @test
{
	ArchipelagoModel model;
	model.init(mem);
	defer model.free();
	model.apply({ .kind = LOCATION_CHECKED, .location_id = 100 });
	model.apply({ .kind = LOCATION_CHECKED, .location_id = 100 });
	model.apply({ .kind = LOCATION_CHECKED, .location_id = 101 });
	assert(model.checked_locations.len() == 2);
	assert(archipelago_tab::counts_text(tmem, &model) == "Items received: 0   ·   Locations checked: 2");
}

fn void the_log_keeps_the_newest_lines() @test
{
	ArchipelagoModel model;
	model.init(mem);
	defer model.free();
	for (usz index = 0; index < archipelago_tab::LOG_LINE_LIMIT + 5; index++)
	{
		model.apply({ .kind = LOG_LINE_ARRIVED, .text = string::tformat("line %d", index) });
	}
	assert((usz)model.log_lines.len() == archipelago_tab::LOG_LINE_LIMIT);
	assert(model.dropped_log_line_count == 5);
	assert(model.log_lines[0] == "line 5");
}

fn void buttons_follow_the_status() @test
{
	assert(archipelago_tab::can_connect(IDLE) && archipelago_tab::can_connect(REFUSED));
	assert(!archipelago_tab::can_connect(CONNECTING) && !archipelago_tab::can_connect(AUTHENTICATED));
	assert(!archipelago_tab::can_connect(UNAVAILABLE));
	assert(archipelago_tab::can_disconnect(CONNECTING) && archipelago_tab::can_disconnect(AUTHENTICATED));
	assert(!archipelago_tab::can_disconnect(IDLE) && !archipelago_tab::can_disconnect(UNAVAILABLE));
}

fn void connect_needs_a_slot_name() @test
{
	assert(archipelago_tab::connect_problem("  ").len > 0);
	assert(archipelago_tab::connect_problem("Link") == "");
}

fn void a_player_file_needs_a_slot_name_archipelago_takes() @test
{
	assert(archipelago_tab::player_name_problem("  ").len > 0);
	assert(archipelago_tab::player_name_problem("A name far too long").len > 0);
	assert(archipelago_tab::player_name_problem(" Link ").len == 0);
}

fn void a_player_file_is_named_after_the_slot() @test
{
	@pool()
	{
		assert(archipelago_tab::player_file_name(tmem, " Link's Ocarina/1 ") == "Link_s_Ocarina_1.yaml");
	};
}

fn void a_player_file_quotes_the_name_and_the_plan() @test
{
	@pool()
	{
		String yaml = archipelago_tab::player_settings_yaml(tmem, "Link's", `{"seed":"it's"}`);
		assert(yaml.contains("name: 'Link''s'\n"), "%s", yaml);
		assert(yaml.contains("game: OoT Remake Goggles of Truth\n"));
		assert(yaml.contains("OoT Remake Goggles of Truth:\n  slot_plan: '{\"seed\":\"it''s\"}'\n"), "%s", yaml);
	};
}

fn void a_pasted_room_address_is_taken_as_it_is_shown() @test
{
	@pool()
	{
		assert(archipelago_tab::server_address_from(tmem, " archipelago.gg:38281 ") == "archipelago.gg:38281");
		assert(archipelago_tab::server_address_from(tmem, "/connect archipelago.gg:51234") == "archipelago.gg:51234");
		assert(archipelago_tab::server_address_from(tmem, "wss://localhost:38281/\n") == "localhost:38281");
		assert(archipelago_tab::server_address_from(tmem, "   ") == archipelago::DEFAULT_SERVER_ADDRESS);
	};
}

fn void the_room_is_remembered_without_its_password() @test
{
	@pool()
	{
		RememberedRoom room = { .server = "archipelago.gg:38281", .slot_name = "Link \"the\" \\Hero" };
		String text = archipelago_tab::remembered_room_text(tmem, room);
		assert(!text.contains("password ="), "%s", text);
		RememberedRoom read_back = archipelago_tab::remembered_room_from(tmem, text);
		assert(read_back.server == room.server);
		assert(read_back.slot_name == room.slot_name, "%s", read_back.slot_name);
		// a missing or broken file: empty fields
		RememberedRoom broken = archipelago_tab::remembered_room_from(tmem, "server = [");
		assert(broken.server.len == 0 && broken.slot_name.len == 0);
	};
}

fn void leaving_the_room_keeps_a_ready_seed_and_stops_watching_the_game() @test
{
	ArchipelagoModel model;
	model.init(mem);
	defer model.free();
	assert(model.seed_state == NO_ROOM && model.game_state == NOT_WATCHED);
	model.apply({ .kind = STATUS_CHANGED, .status = AUTHENTICATED });
	model.apply({ .kind = SEED_STATE_CHANGED, .seed_state = MAKING });
	model.apply({ .kind = GAME_STATE_CHANGED, .game_state = THIS_SEED });
	model.apply({ .kind = STATUS_CHANGED, .status = IDLE });
	assert(model.seed_state == NO_ROOM, "a seed not made yet waits for the next join");
	assert(model.game_state == NOT_WATCHED);
	model.apply({ .kind = STATUS_CHANGED, .status = AUTHENTICATED });
	model.apply({ .kind = SEED_STATE_CHANGED, .seed_state = READY });
	model.apply({ .kind = STATUS_CHANGED, .status = REFUSED });
	assert(model.seed_state == READY, "a made seed stays in its folder");
}

fn void joining_keeps_the_seed_step_through_the_connection_steps() @test
{
	ArchipelagoModel model;
	model.init(mem);
	defer model.free();
	// Join Room: the seed step starts, then the connection goes through its steps to joined
	model.apply({ .kind = SEED_STATE_CHANGED, .seed_state = CHECKING });
	model.apply({ .kind = STATUS_CHANGED, .status = CONNECTING });
	model.apply({ .kind = STATUS_CHANGED, .status = CONNECTED });
	assert(model.seed_state == CHECKING, "connecting isn't leaving the room");
	model.apply({ .kind = STATUS_CHANGED, .status = AUTHENTICATED });
	assert(model.seed_state == CHECKING);
	// the connection dropped and came back: joined again, the seed step looks again
	model.apply({ .kind = STATUS_CHANGED, .status = IDLE });
	assert(model.seed_state == NO_ROOM);
	model.apply({ .kind = STATUS_CHANGED, .status = CONNECTING });
	model.apply({ .kind = STATUS_CHANGED, .status = AUTHENTICATED });
	assert(model.seed_state == CHECKING);
}

fn void every_light_has_a_text_and_a_colour() @test
{
	foreach (status : ConnectionStatus::values) assert(archipelago_tab::server_light(status).text.starts_with("● Server: "));
	foreach (state : SeedState::values) assert(archipelago_tab::seed_light(state).text.starts_with("● Seed: "));
	foreach (state : GameState::values) assert(archipelago_tab::game_light(state).text.starts_with("● Game: "));
	assert(archipelago_tab::server_light(AUTHENTICATED).color == GOOD);
	assert(archipelago_tab::seed_light(PROBLEM).color == BAD);
	assert(archipelago_tab::game_light(LOADING).color == BUSY);
}

<* The names of the files in a stored zip, read from its central directory. *>
fn String[] zip_file_names(char[] zip) @local
{
	sz end = (sz)zip.len - 22;
	assert(bytes::u32_at(zip, end)!! == 0x06054b50);
	usz count = bytes::u16_at(zip, end + 10)!!;
	sz at = (sz)bytes::u32_at(zip, end + 16)!!;
	String[] names = mem::temp_array(String, (sz)count);
	foreach (&name : names)
	{
		assert(bytes::u32_at(zip, at)!! == 0x02014b50);
		sz name_length = (sz)bytes::u16_at(zip, at + 28)!!;
		*name = (String)zip[at + 46 : name_length];
		at += 46 + name_length;
	}
	return names;
}

fn void the_apworld_holds_the_package_and_the_world_data() @test => @pool()
{
	char[] apworld = apworld_package::pack(tmem, apworld_package::PACKAGE_FILES, "{}");
	String[] names = zip_file_names(apworld);
	assert(names.len == apworld_package::PACKAGE_FILES.len + 1);
	assert(names[0] == "goggles_of_truth/__init__.py");
	assert(names[^1] == "goggles_of_truth/data/world_data.json");
	// the package built in is the one on disk (the program is rebuilt after the Python changes)
	foreach (file : apworld_package::PACKAGE_FILES)
	{
		char[] on_disk = fs::read_all(tmem, string::tformat("apworld/goggles_of_truth/%s", file.name))!!;
		assert(on_disk == file.data, "apworld/goggles_of_truth/%s changed: rebuild", file.name);
	}
}

fn void install_puts_the_world_and_the_player_file_in_their_folders() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String archipelago_folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_ap_install_test_%d", (long)time::now()));
	fs::make_path(archipelago_folder)!!;
	defer (void)fs::delete_tree(archipelago_folder);
	assert(!archipelago_install::is_archipelago_folder(archipelago_folder));
	fs::write_all(fs::join(tmem, archipelago_folder, "host.yaml"), "")!!;
	assert(archipelago_install::is_archipelago_folder(archipelago_folder));
	archipelago_install::install(archipelago_folder, "goggles_of_truth.apworld", "zip", "Link.yaml", "name: Link")!!;
	assert(fs::read_all(tmem, fs::join(tmem, archipelago_folder, "custom_worlds", "goggles_of_truth.apworld"))!! == "zip");
	assert(fs::read_all(tmem, fs::join(tmem, archipelago_folder, "Players", "Link.yaml"))!! == "name: Link");
	// installing again replaces both
	archipelago_install::install(archipelago_folder, "goggles_of_truth.apworld", "zip2", "Link.yaml", "name: Link2")!!;
	assert(fs::read_all(tmem, fs::join(tmem, archipelago_folder, "custom_worlds", "goggles_of_truth.apworld"))!! == "zip2");
}

<* Linux: Archipelago 0.6.8's AppImage keeps its folder in $XDG_DATA_HOME/Archipelago (~/.local/share/Archipelago), and
   Install Into Archipelago finds it there (older AppImages' ~/Archipelago is still looked in). *>
fn void linux_finds_the_appimages_archipelago_folder_in_the_data_folder() @test => @pool()
{
	$if env::LINUX:
		Path temporary_root = path::temp_directory(tmem)!!;
		String home = fs::join(tmem, (String)temporary_root, string::tformat("goggles_ap_find_test_%d", (long)time::now()));
		String data_folder = fs::join(tmem, home, ".local", "share");
		String archipelago_folder = fs::join(tmem, data_folder, "Archipelago");
		fs::make_path(fs::join(tmem, archipelago_folder, "Players"))!!;
		defer (void)fs::delete_tree(home);
		EnvironmentVariables variables;
		variables.init(mem);
		defer variables.free();
		variables.set("HOME", home);
		ProgramEnvironment environment = { .variables = &variables, .app_dir = home };
		assert(archipelago_install::find_folder(tmem, &environment)!! == archipelago_folder);
	$endif
}
