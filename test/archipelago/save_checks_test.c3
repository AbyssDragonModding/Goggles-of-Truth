// Tests for goggles::archipelago::save_checks (src/archipelago/save_checks.c3): the slot's locations a game save shows
// done, each found once. Debug builds only (GOGGLES_ARCHIPELAGO).
module goggles::tests::archipelago::save_checks_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::save_checks, goggles::archipelago::slot_seed;
import goggles::core::seedchecklist, goggles::platform::gamesave;
import std::collections::list;

fn void a_save_shows_each_check_once() @test => @pool()
{
	GameSave save = gamesave::parse(tmem, gamesave::test_save_bytes(tmem))!!;
	// the test save: Kokiri Forest Chest 6's placed object is gone; Mido's chest's isn't
	CheckObjectKeys object_keys;
	object_keys.init(tmem);
	object_keys.set("KF Midos Top Left Chest", { 4349272251343787229 });
	object_keys.set("Kokiri Forest Chest 6", { 6618764049130440222 });
	TrackedLocation[] locations = {
		{ .name = "KF Midos Top Left Chest", .id = 101 },
		{ .name = "Kokiri Forest Chest 6", .id = 102 },
	};
	List{long} checked;
	checked.tinit();
	assert(save_checks::add_checks_in_save(&save, locations, &object_keys, &checked) == 1);
	assert(checked.len() == 1 && checked[0] == 102);
	// found once: the same save again adds nothing
	assert(save_checks::add_checks_in_save(&save, locations, &object_keys, &checked) == 0);
	// without the scan's placed objects, a chest can't be told
	List{long} without_scan;
	without_scan.tinit();
	assert(save_checks::add_checks_in_save(&save, locations, null, &without_scan) == 0);
}

fn void a_slot_seed_has_a_folder_of_its_own() @test => @pool()
{
	// no folder there yet: the new name
	assert(slot_seed::slot_mod_name(tmem, "no such folder (save_checks_test)", "ABC123") == "GoT_AP_ABC123");
	// a room's seed: a code of the room in the name, the same for the same room, another for another room
	String in_room = slot_seed::slot_mod_name(tmem, "no such folder (save_checks_test)", "ABC123", "18020983313918520645");
	assert(in_room.starts_with("GoT_AP_ABC123_") && in_room.len == "GoT_AP_ABC123_".len + slot_seed::ROOM_CODE_LENGTH, "%s", in_room);
	assert(in_room == slot_seed::slot_mod_name(tmem, "no such folder (save_checks_test)", "ABC123", "18020983313918520645"));
	assert(in_room != slot_seed::slot_mod_name(tmem, "no such folder (save_checks_test)", "ABC123", "01989735866665659432"));
}
