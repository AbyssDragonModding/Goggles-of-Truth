// Tests for the Archipelago tab's log kinds and scouted owners (src/ui/archipelago_tab.c3): the pure model, no window
// or network. Debug builds only, as the tab (the GOGGLES_ARCHIPELAGO feature).
module goggles::tests::ui::archipelago_tab_log @feat(GOGGLES_ARCHIPELAGO);
import goggles::ui::archipelago_tab, goggles::core::archipelago_log, goggles::archipelago::slot_seed;

fn void each_log_line_keeps_its_kind_and_the_oldest_go_together() @test
{
	ArchipelagoModel model;
	model.init(mem);
	defer model.free();
	model.apply({ .kind = LOG_LINE_ARRIVED, .text = "Zelda: hi", .log_kind = CHAT });
	model.apply({ .kind = STATUS_CHANGED, .status = REFUSED });
	model.add_log_line("Seed: ready.");
	assert(model.log_lines.len() == 3 && model.log_kinds.len() == 3);
	assert(model.log_kinds[0] == CHAT);
	// a refused slot is an error; the window's own lines are INFO
	assert(model.log_kinds[1] == ERROR && model.log_kinds[2] == INFO);
	// past the limit the oldest line and its kind go together
	for (usz index = 0; index < archipelago_tab::LOG_LINE_LIMIT; index++) model.add_log_line("x", ITEM_SENT);
	assert((usz)model.log_lines.len() == archipelago_tab::LOG_LINE_LIMIT);
	assert(model.log_kinds.len() == model.log_lines.len());
	assert(model.log_kinds[0] == ITEM_SENT && model.dropped_log_line_count == 3);
}

fn void scouts_keep_the_other_players_names_only_while_a_seed_is_made() @test
{
	ArchipelagoModel model;
	model.init(mem);
	defer model.free();
	// not making a seed: a late answer is dropped
	model.apply({ .kind = SCOUT_ARRIVED, .scout = { .location_id = 1, .own = false }, .scout_player_name = "Malon", .scout_item_name = "Bow" });
	assert(model.scouts.len() == 0 && model.scout_owners.len() == 0);
	model.scouts_expected = 2;
	model.apply({ .kind = SCOUT_ARRIVED, .scout = { .location_id = 1, .own = true }, .scout_player_name = "Link", .scout_item_name = "Hookshot" });
	model.apply({ .kind = SCOUT_ARRIVED, .scout = { .location_id = 2, .own = false }, .scout_player_name = "Malon", .scout_item_name = "Bow" });
	assert(model.scouts.len() == 2);
	// only another player's item needs its owner's name (for the tracker)
	assert(model.scout_owners.len() == 1);
	assert(model.scout_owners[0].location_id == 2 && model.scout_owners[0].player_name == "Malon" && model.scout_owners[0].item_name == "Bow");
	model.clear_scouts();
	assert(model.scouts.len() == 0 && model.scout_owners.len() == 0);
}
