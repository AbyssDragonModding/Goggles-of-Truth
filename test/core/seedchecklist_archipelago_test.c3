// Tests for the Checklist's Archipelago part (src/core/seedchecklist_archipelago.c3): whose items lie at an
// Archipelago seed's checks, and what the room says (checks done, items other players sent) on the tracker.
module goggles::tests::core::seedchecklist_archipelago_test;
import goggles::core::seedchecklist, goggles::core::fs;
import std::io, std::time;

// an Archipelago seed's spoiler log: the Archipelago item stands in for other players' items
const String AP_SPOILER = `{"seed": "APSEED", "locations": {
  "KF Midos Top Left Chest": "Archipelago Item",
  "KF Midos Top Right Chest": "Progressive Hookshot",
  "Fire Temple Chest 2": "Small Key (Fire Temple)",
  "Song from Saria": "Boomerang"
}}`;

const String AP_ITEMS = "# comment\n"
	"other_player\tKF Midos Top Left Chest\tMalon\tMaster Sword\n"
	"other_player\tNo Such Check\tMalon\tBow\n"
	"incoming\taaaaaaaaaaaa\tProgressive Hookshot\n"
	"incoming\tbbbbbbbbbbbb\tSmall Key (Fire Temple)\n"
	"incoming\tcccccccccccc\tPiece of Heart\r\n"
	"broken row\n";

fn usz entry(String id) @local => seedchecklist::tracker_entry_index(id)!!;

fn SeedChecklist ap_checklist() @local
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, AP_SPOILER, "", null)!!;
	checklist.apply_archipelago_items(AP_ITEMS);
	return checklist;
}

fn usz check_index(SeedChecklist* checklist, String location_name) @local
{
	foreach (usz index, check : checklist.checks) if (check.location_name == location_name) return index;
	unreachable("no check %s", location_name);
}

fn void the_items_file_names_whose_item_lies_at_each_check() @test
{
	SeedChecklist checklist = ap_checklist();
	defer checklist.free();
	assert(checklist.is_archipelago_seed);
	Check chest = checklist.checks[check_index(&checklist, "KF Midos Top Left Chest")];
	assert(chest.holds_other_players_item() && chest.owner_name == "Malon");
	assert(chest.shown_item_name() == "Master Sword");
	// the seed keeps its stand-in for the tracker: another player's sword is no sword here
	assert(chest.item_name == "Archipelago Item");
	Check own = checklist.checks[check_index(&checklist, "KF Midos Top Right Chest")];
	assert(!own.holds_other_players_item() && own.shown_item_name() == "Progressive Hookshot");
	assert(checklist.other_player_check_count() == 1);
	assert(checklist.archipelago_incoming.len == 3);
	// a key other players hold is still one of the dungeon's keys: 1 in the seed + 1 elsewhere
	assert(checklist.tracker_max[entry("small_keys_FireTemple")] == 2);
}

fn void the_rooms_checks_and_sent_items_mark_the_checklist_once() @test => @pool()
{
	SeedChecklist checklist = ap_checklist();
	defer checklist.free();
	usz hookshot = entry("hookshot");
	usz fire_keys = entry("small_keys_FireTemple");
	ArchipelagoRoomState room = {
		.checked_location_names = { "KF Midos Top Left Chest", "Not In This Seed" },
		.received_record_keys = { "aaaaaaaaaaaa", "bbbbbbbbbbbb", "unknown00000" },
	};
	assert(checklist.apply_archipelago_room(room));
	assert(checklist.checks[check_index(&checklist, "KF Midos Top Left Chest")].done);
	assert(checklist.done_count() == 1);
	assert(checklist.tracker_levels[hookshot] == 1);
	assert(checklist.tracker_levels[fire_keys] == 1);
	// the same news again changes nothing: each record counts once
	assert(!checklist.apply_archipelago_room(room));
	assert(checklist.tracker_levels[hookshot] == 1);

	// the counted records are kept in checklist.toml with the levels, so a reload doesn't count them again
	DString text = checklist.progress_text(tmem);
	assert(text.str_view().contains("[archipelago]"));
	SeedChecklist reloaded = ap_checklist();
	defer reloaded.free();
	reloaded.apply_saved_progress(tmem, text.str_view())!!;
	assert(reloaded.archipelago_received.len() == 2);
	assert(!reloaded.apply_archipelago_room(room));
	assert(reloaded.tracker_levels[hookshot] == 1);
	// a record sent later counts then (a Piece of Heart another player held)
	room.received_record_keys = { "aaaaaaaaaaaa", "bbbbbbbbbbbb", "cccccccccccc" };
	assert(reloaded.apply_archipelago_room(room));
	assert(reloaded.tracker_levels[entry("heart_pieces")] == 1);
}

fn void a_room_check_of_this_players_item_steps_it_as_track_save_does() @test
{
	SeedChecklist checklist = ap_checklist();
	defer checklist.free();
	// a Boomerang check (one tier): stepped; a Progressive Hookshot (tiers the save knows): left to the save's flags
	assert(checklist.apply_archipelago_room({ .checked_location_names = { "Song from Saria", "KF Midos Top Right Chest" } }));
	assert(checklist.tracker_levels[entry("boomerang")] == 1);
	assert(checklist.tracker_levels[entry("hookshot")] == 0);
}

fn void other_seeds_keep_their_checklist_toml_as_it_was() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, AP_SPOILER, "", null)!!;
	defer checklist.free();
	assert(!checklist.is_archipelago_seed);
	assert(!checklist.progress_text(tmem).str_view().contains("archipelago"));
	// and a room's news finds no records to count
	assert(!checklist.apply_archipelago_room({ .received_record_keys = { "aaaaaaaaaaaa" } }));
}

fn void the_items_file_is_written_and_read_from_the_seed_folder() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String seed_folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_ap_items_test_%d", (long)time::now()));
	defer (void)fs::delete_tree(seed_folder);
	fs::make_path(seed_folder)!!;
	fs::write_all(fs::join(tmem, seed_folder, seedchecklist::SPOILER_FILE_NAME), AP_SPOILER)!!;
	ArchipelagoOtherPlayerItem[] owners = { { "KF Midos Top Left Chest", "Ma\tlon", "Master\nSword" } };
	ArchipelagoIncomingItem[] incoming = { { "aaaaaaaaaaaa", "Progressive Hookshot" } };
	String text = seedchecklist::archipelago_items_text(tmem, owners, incoming);
	fs::write_all(fs::join(tmem, seed_folder, seedchecklist::ARCHIPELAGO_ITEMS_FILE_NAME), text)!!;
	SeedChecklist checklist = seedchecklist::load_from_seed_folder(mem, seed_folder, null)!!;
	defer checklist.free();
	Check chest = checklist.checks[check_index(&checklist, "KF Midos Top Left Chest")];
	// a tab or line break in a name can't break its row
	assert(chest.owner_name == "Ma lon" && chest.owner_item_name == "Master Sword");
	assert(checklist.archipelago_incoming.len == 1 && checklist.archipelago_incoming[0].item_name == "Progressive Hookshot");
	// a seed without the file is no Archipelago seed
	fs::delete_file(fs::join(tmem, seed_folder, seedchecklist::ARCHIPELAGO_ITEMS_FILE_NAME))!!;
	SeedChecklist plain = seedchecklist::load_from_seed_folder(mem, seed_folder, null)!!;
	defer plain.free();
	assert(!plain.is_archipelago_seed && plain.other_player_check_count() == 0);
}

fn void the_slot_locations_file_is_read_back_with_its_seed() @test => @pool()
{
	ArchipelagoSlotLocation[] written = {
		{ .name = "KF Midos Top Left Chest", .id = 1_000_042 },
		{ .name = "Song\tfrom Saria", .id = 1_000_007 },
	};
	String text = seedchecklist::archipelago_locations_text(tmem, "APSEED", written);
	ArchipelagoSlotLocations read = seedchecklist::parse_archipelago_locations(tmem, string::tformat("%slocation\tnot a number\tX\nbroken\r\n", text))!!;
	assert(read.seed == "APSEED");
	assert(read.locations.len == 2);
	assert(read.locations[0].name == "KF Midos Top Left Chest" && read.locations[0].id == 1_000_042);
	// a tab in a name would break the row: it is a space in the file
	assert(read.locations[1].name == "Song from Saria" && read.locations[1].id == 1_000_007);
}

fn void a_file_without_a_seed_is_not_a_slot_locations_file() @test => @pool()
{
	assert(@catch(seedchecklist::parse_archipelago_locations(tmem, "location\t5\tX\n")) == seedchecklist::NOT_A_LOCATIONS_FILE);
}
