// Tests for goggles::ui::archipelago_tab (src/ui/archipelago_tab.c3): the pure model (no window, no network), and
// that the Archipelago tab is in this build exactly when it should be. Debug builds only, as the tab (the
// GOGGLES_ARCHIPELAGO feature; `c3c test` builds the `debug` target).
module goggles::tests::ui::archipelago_tab @feat(GOGGLES_ARCHIPELAGO);
import goggles::ui::archipelago_tab, goggles::ui::layout, goggles::platform::archipelago;

fn void the_tab_is_only_in_debug_builds() @test
{
	assert(layout::DEBUG_BUILD, "the Archipelago feature in a build that isn't Debug");
	String window_xml = layout::window_xml(mem)!!;
	defer free(window_xml);
	assert(window_xml.contains("Name=\"ap_server\""), "no Archipelago page in the window");
}

fn void the_library_is_linked_on_windows_x64() @test
{
	$if env::WIN32 && env::ARCH_TYPE == ArchType.X86_64:
		assert(archipelago::is_available(), "goggles_archipelago.dll is missing or older than archipelago.c3l");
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
