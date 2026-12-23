// Tests for goggles::core::seedchecklist (src/core/seedchecklist.c3): every test of Zig's src/core/seedchecklist.zig,
// and checks of the C3 pieces Zig built at compile time (the dungeon buttons) or took from std.json (the spoiler
// reader). The comparison with the Zig reference over the baseline seeds' spoiler logs is
// `the_checklists_of_the_baseline_seeds_come_out_as_zigs`, at the end.
module goggles::tests::core::seedchecklist_test;
import goggles::core::seedchecklist, goggles::core::fs, goggles::core::hash;
import goggles::formats::toml;
import goggles::platform::gamesave;
import goggles::game::event_locations;
import goggles::logic::logic;
import std::io, std::time, std::thread, std::atomic, std::collections::list;

const String TEST_SPOILER = `{"seed": "TESTSEED", "locations": {
  "KF Midos Top Left Chest": "Progressive Hookshot",
  "Fire Temple Chest 10": "Small Key (Fire Temple)",
  "Fire Temple Chest 2": "Small Key (Fire Temple)",
  "Kokiri Forest Chest 6": "Key Ring (Forest Temple)",
  "Some \"Quoted\" Check": "Green Rupee"
}}`;

fn usz entry(String id) @local => seedchecklist::tracker_entry_index(id)!!;

fn SeedChecklist test_checklist() @local => seedchecklist::from_spoiler_text(mem, TEST_SPOILER, "", null)!!;

fn void the_spoilers_checks_are_grouped_by_hint_area_and_sorted_by_name() @test
{
	SeedChecklist checklist = test_checklist();
	defer checklist.free();
	assert(checklist.seed_number == "TESTSEED");
	assert(checklist.checks.len == 5);
	// Kokiri Forest (from "KF "), then the Fire Temple, then the checks whose names say nothing
	assert(checklist.areas[0].display_name == "Kokiri Forest");
	assert(checklist.areas[1].display_name == "The Fire Temple");
	assert(checklist.areas[2].display_name == "Other checks");
	assert(checklist.checks[1].location_name == "Fire Temple Chest 2");
	assert(checklist.checks[2].location_name == "Fire Temple Chest 10");
	// the escaped quotes are decoded
	assert(checklist.checks[4].location_name == `Some "Quoted" Check`);
}

fn void the_scanned_games_areas_come_before_the_names() @test
{
	LocationAreas areas;
	areas.init(mem);
	defer areas.free();
	areas.set("Kokiri Forest Chest 6", "KokiriForest");
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, TEST_SPOILER, "", &areas)!!;
	defer checklist.free();
	assert(checklist.areas[0].display_name == "Kokiri Forest");
	assert(checklist.areas[0].check_count == 2);
}

fn void small_keys_count_the_seeds_keys_or_become_a_key_ring() @test => @pool()
{
	SeedChecklist checklist = test_checklist();
	defer checklist.free();
	usz fire = entry("small_keys_FireTemple");
	usz forest = entry("small_keys_ForestTemple");
	usz water = entry("small_keys_WaterTemple");
	assert(checklist.tracker_max[fire] == 2);
	assert(checklist.tracker_is_key_ring[forest]);
	assert(checklist.tracker_max[forest] == 1);
	// no Water Temple keys in the log: the dungeon's own number
	assert(checklist.tracker_max[water] == 6);

	usz hookshot = entry("hookshot");
	checklist.step_tracker(hookshot);
	checklist.step_tracker(hookshot);
	assert(checklist.tracker_text(tmem, hookshot) == "✓ Longshot");
	checklist.step_tracker(hookshot);
	assert(checklist.tracker_levels[hookshot] == 0);
}

fn void checklist_toml_keeps_the_checks_and_the_tracker() @test => @pool()
{
	SeedChecklist checklist = test_checklist();
	defer checklist.free();
	checklist.toggle_check(4);
	checklist.toggle_check(1);
	assert(checklist.done_count() == 2);
	usz bottles = entry("bottles");
	checklist.step_tracker(bottles);
	checklist.step_tracker(bottles);
	DString text = checklist.progress_text(tmem);

	SeedChecklist reloaded = test_checklist();
	defer reloaded.free();
	reloaded.apply_saved_progress(tmem, text.str_view())!!;
	foreach (index, before : checklist.checks) assert(before.done == reloaded.checks[index].done);
	assert(reloaded.tracker_levels[bottles] == 2);
	assert(reloaded.notes.str_view() == "");
	assert(!reloaded.areas[0].collapsed);

	// a collapsed area is kept too
	checklist.toggle_area_collapsed(1);
	DString collapsed_text = checklist.progress_text(tmem);
	reloaded.apply_saved_progress(tmem, collapsed_text.str_view())!!;
	assert(!reloaded.areas[0].collapsed);
	assert(reloaded.areas[1].collapsed);
	assert(reloaded.areas[reloaded.checks[1].area_index].done_count == 1);
}

fn void names_with_numbers_sort_as_numbers() @test
{
	assert(seedchecklist::natural_order("Chest 2", "Chest 10") < 0);
	assert(seedchecklist::natural_order("Chest 10 (room 1)", "Chest 9") > 0);
	assert(seedchecklist::natural_order("Chest", "Chest") == 0);
	assert(seedchecklist::natural_order("Chest", "Chest 1") < 0);
	// leading zeros don't count; the same number compares equal
	assert(seedchecklist::natural_order("Chest 007", "Chest 7") == 0);
}

fn void the_notes_are_kept_line_by_line() @test => @pool()
{
	SeedChecklist checklist = test_checklist();
	defer checklist.free();
	checklist.set_notes("Bridge: 6 medallions\nBarren: \"Fire Temple\"\n\nWotH: Kakariko");
	DString text = checklist.progress_text(tmem);
	SeedChecklist reloaded = test_checklist();
	defer reloaded.free();
	reloaded.apply_saved_progress(tmem, text.str_view())!!;
	assert(reloaded.notes.str_view() == checklist.notes.str_view());
}

fn void a_done_check_steps_up_its_item_on_the_tracker_and_undoing_it_steps_it_down() @test
{
	SeedChecklist checklist = test_checklist();
	defer checklist.free();
	// checks[0] is "KF Midos Top Left Chest": Progressive Hookshot
	usz hookshot = entry("hookshot");
	assert(checklist.toggle_check_and_track_item(0)!! == hookshot);
	assert(checklist.tracker_levels[hookshot] == 1);
	(void)checklist.toggle_check_and_track_item(0);
	assert(checklist.tracker_levels[hookshot] == 0);
	// a rupee steps nothing
	assert(@catch(checklist.toggle_check_and_track_item(4)) == seedchecklist::NO_TRACKER_ENTRY);
}

struct ExpectedEntry @local
{
	String item_name;
	String entry_id;
}

fn void spoiler_item_names_find_their_tracker_entries() @test
{
	ExpectedEntry[*] expected = {
		{ "Progressive Strength Upgrade", "strength" },
		{ "Empty Bottle", "bottles" },
		{ "Lon Lon Milk", "bottles" },
		{ "Saria's Song", "sarias_song" },
		{ "Zora Sapphire", "zora_sapphire" },
		{ "Light Medallion", "light_medallion" },
		{ "Small Key (Fire Temple)", "small_keys_FireTemple" },
		{ "Key Ring (Ganon's Castle)", "small_keys_InsideGanonCastle" },
		{ "Boss Key (Inside Ganondorf's Castle)", "boss_key_InsideGanonCastle" },
		{ "Map (Dodongo's Cavern)", "map_DodongoCavern" },
		{ "Compass (Ice Cavern)", "compass_IceCavern" },
		{ "Token", "skulltula_tokens" },
	};
	foreach (pair : expected) assert(seedchecklist::tracker_entry_for_item(pair.item_name)!! == entry(pair.entry_id));
	assert(@catch(seedchecklist::tracker_entry_for_item("Blue Rupee")) == seedchecklist::NO_TRACKER_ENTRY);
	// a prefix alone is no dungeon item
	assert(@catch(seedchecklist::tracker_entry_for_item("Small Key ()")) == seedchecklist::NO_TRACKER_ENTRY);
}

fn void track_save_marks_the_checks_and_items_the_games_save_holds() @test => @pool()
{
	char[] bytes = gamesave::test_save_bytes(tmem);
	GameSave save = gamesave::parse(tmem, bytes)!!;

	SeedChecklist checklist = test_checklist();
	defer checklist.free();
	// the rupee check's object is gone in the save; the chest's isn't
	CheckObjectKeys object_keys;
	object_keys.init(tmem);
	object_keys.set("KF Midos Top Left Chest", { 4349272251343787229 });
	object_keys.set("Kokiri Forest Chest 6", { 6618764049130440222 });

	assert(checklist.apply_game_save(&save, &object_keys) == 1);
	foreach (check : checklist.checks) assert(check.done == (check.location_name == "Kokiri Forest Chest 6"));
	assert(checklist.tracker_levels[entry("hookshot")] == 1);
	assert(checklist.tracker_levels[entry("skulltula_tokens")] == 7);
	// nothing is lowered: a tier marked by hand above the save's stays
	checklist.tracker_levels[entry("scale")] = 2;
	(void)checklist.apply_game_save(&save, &object_keys);
	assert(checklist.tracker_levels[entry("scale")] == 2);
	// done once is enough: applying the same save again marks nothing new
	assert(checklist.apply_game_save(&save, &object_keys) == 0);
}

fn void track_save_is_kept_in_checklist_toml() @test => @pool()
{
	SeedChecklist checklist = test_checklist();
	defer checklist.free();
	// on for a new seed; switched off, it stays off
	assert(checklist.track_save);
	checklist.track_save = false;
	DString text = checklist.progress_text(tmem);
	SeedChecklist reloaded = test_checklist();
	defer reloaded.free();
	reloaded.apply_saved_progress(tmem, text.str_view())!!;
	assert(!reloaded.track_save);
}

fn void a_chests_opened_flag_is_named_the_way_the_games_flag_table_has_it() @test
{
	char[seedchecklist::CHEST_OPENED_FLAG_BUFFER_LEN] buffer;
	// Kokiri Forest Chest 4: its flag's hash in the game's GameDataList (set in a Longshot save once it was opened)
	String flag_name = seedchecklist::chest_opened_flag_name(&buffer, 4555665598794293658);
	assert(flag_name == "IsTreasureBoxOpen.4555665598794293658");
	assert(hash::murmur3_flag_hash(flag_name) == 0xc8643846);
	// the longest hash still fits
	assert(seedchecklist::chest_opened_flag_name(&buffer, ~(ulong)0) == "IsTreasureBoxOpen.18446744073709551615");
}

fn void every_spoiler_item_name_points_at_a_tracker_entry_that_exists() @test
{
	assert(seedchecklist::tracker_entry_for_item("Gift of Halved Damage")!! == entry("double_defense"));
	assert(seedchecklist::tracker_entry_for_item("Odd Poultice")!! == entry("odd_potion"));
	assert(seedchecklist::tracker_entry_for_item("Bunny Hood")!! == entry("bunny_hood"));
	foreach (pair : seedchecklist::ITEM_TRACKER_NAMES)
	{
		assert(@ok(seedchecklist::tracker_entry_index(pair.entry_id)), "ITEM_TRACKER_NAMES: %s -> %s, which is no tracker entry", pair.item_name, pair.entry_id);
	}
}

fn void every_gifts_done_flags_are_filled_in_and_every_tracker_id_is_used_once() @test
{
	foreach (event_location : event_locations::event_locations)
	{
		foreach (flag_name : event_location.done_flags) assert(flag_name.len > 0);
	}
	foreach (usz entry_index, tracker_entry : seedchecklist::TRACKER_ENTRIES)
	{
		assert(entry(tracker_entry.id) == entry_index);
	}
}

<* Zig built the dungeon buttons from the logic's tables at compile time; C3 lists them: check they still agree. *>
fn void the_dungeon_buttons_follow_the_logics_dungeon_tables() @test => @pool()
{
	usz next_index = entry("small_keys_ForestTemple");
	foreach (usz dungeon_index, dungeon : logic::KEY_DUNGEONS)
	{
		TrackerEntry keys = seedchecklist::TRACKER_ENTRIES[next_index++];
		assert(keys.id == string::tformat("small_keys_%s", dungeon.folder));
		assert(keys.label == "Keys" && keys.group == DUNGEON_ITEMS && keys.kind == COUNT && keys.count == dungeon.keys);
		assert(keys.has_key_dungeon && keys.key_dungeon == dungeon_index);
		assert(keys.save_tier_flags.len == 1 && keys.save_tier_flags[0] == string::tformat("IsGet.Item_%s", dungeon.ring.key()));
		assert(keys.save_count_flag == string::tformat("DungeonInfo.%s.SmallKeyNum", dungeon.folder));
		assert(keys.icons.len == 1 && keys.icons[0] == "Item_Dungeon_SmallKey");
		if (dungeon.has_boss_key || dungeon.folder == "InsideGanonCastle")
		{
			TrackerEntry boss_key = seedchecklist::TRACKER_ENTRIES[next_index++];
			assert(boss_key.id == string::tformat("boss_key_%s", dungeon.folder));
			assert(boss_key.label == "Boss Key" && boss_key.kind == TIERS && boss_key.tiers.len == 1 && boss_key.tiers[0] == "Boss Key");
			assert(boss_key.save_tier_flags[0] == string::tformat("DungeonInfo.%s.IsGetBossKey", dungeon.folder));
			assert(boss_key.icons[0] == "Item_Dungeon_BossKey");
		}
	}
	foreach (dungeon : logic::MAP_DUNGEONS)
	{
		TrackerEntry map = seedchecklist::TRACKER_ENTRIES[next_index++];
		TrackerEntry compass = seedchecklist::TRACKER_ENTRIES[next_index++];
		assert(map.id == string::tformat("map_%s", dungeon.folder) && map.tiers[0] == "Map");
		assert(map.save_tier_flags[0] == string::tformat("DungeonInfo.%s.IsGetMap", dungeon.folder) && map.icons[0] == "Item_Dungeon_Map");
		assert(compass.id == string::tformat("compass_%s", dungeon.folder) && compass.tiers[0] == "Compass");
		assert(compass.save_tier_flags[0] == string::tformat("DungeonInfo.%s.IsGetCompass", dungeon.folder));
		assert(compass.icons[0] == "Item_Dungeon_Compass");
	}
	// then the 0.9 settings' buttons
	assert(next_index == seedchecklist::FIRST_FEATURE_TRACKER_ENTRY);
}

fn void track_save_marks_opened_chests_and_given_gifts_and_counts_the_bottles_they_held() @test => @pool()
{
	String spoiler = `{"seed": "GIFTS", "locations": {
  "Kokiri Forest Chest 4": "Empty Bottle",
  "Kokiri Forest Chest 5": "Lon Lon Milk",
  "Kak Anju as Child": "Empty Bottle",
  "LLR Talons Chickens": "Hover Boots"
}}`;
	// Chest 4 opened, Anju's cuccos brought back; Chest 5 and Talon's game not done yet
	char[] bytes = gamesave::test_save_bytes_with_flags(tmem, { "IsTreasureBoxOpen.4555665598794293658", "MiniGame_CatchCucco_IsCompleted" });
	GameSave save = gamesave::parse(tmem, bytes)!!;

	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, spoiler, "", null)!!;
	defer checklist.free();
	CheckObjectKeys object_keys;
	object_keys.init(tmem);
	object_keys.set("Kokiri Forest Chest 4", { 4555665598794293658 });
	object_keys.set("Kokiri Forest Chest 5", { 12786193094758345086 });

	assert(checklist.apply_game_save(&save, &object_keys) == 2);
	foreach (check : checklist.checks)
	{
		bool expected = check.location_name == "Kokiri Forest Chest 4" || check.location_name == "Kak Anju as Child";
		assert(check.done == expected);
	}
	// two bottles from the two checks (the save itself can't count them)
	assert(checklist.tracker_levels[entry("bottles")] == 2);
	// a gift's flag needs no scan
	SeedChecklist without_scan = seedchecklist::from_spoiler_text(mem, spoiler, "", null)!!;
	defer without_scan.free();
	assert(without_scan.apply_game_save(&save, null) == 1);
	assert(checklist.apply_game_save(&save, &object_keys) == 0);
}

<*
 Hardcore's Death Erases the Save puts the save back to the run's start snapshot, and a new game starts from nothing:
 the checks Track save marked that the save no longer shows are unmarked and the tracker starts over from the save;
 what was marked by hand stays. A pot alone never counts as the save going back.
*>
fn void track_save_follows_a_save_that_went_back_to_an_earlier_point_of_the_run() @test => @pool()
{
	String spoiler = `{"seed": "REWIND", "locations": {
  "Kokiri Forest Chest 4": "Empty Bottle",
  "Kak Anju as Child": "Empty Bottle",
  "LLR Talons Chickens": "Hover Boots",
  "Market Child Pot 3": "Green Rupee"
}}`;
	CheckObjectKeys object_keys;
	object_keys.init(tmem);
	object_keys.set("Kokiri Forest Chest 4", { 4555665598794293658 });
	// the test save's removed objects hold this key: the pot is broken in every test save
	object_keys.set("Market Child Pot 3", { 6618764049130440222 });

	// later in the run: Chest 4 opened, Anju's cuccos brought back
	GameSave later = gamesave::parse(tmem, gamesave::test_save_bytes_with_flags(tmem, { "IsTreasureBoxOpen.4555665598794293658", "MiniGame_CatchCucco_IsCompleted" }))!!;
	// the start snapshot: none of it
	GameSave snapshot = gamesave::parse(tmem, gamesave::test_save_bytes(tmem))!!;

	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, spoiler, "", null)!!;
	defer checklist.free();
	SaveFollowed followed = checklist.follow_game_save(&later, &object_keys);
	assert(!followed.went_back && followed.newly_done == 3);
	assert(checklist.tracker_levels[entry("bottles")] == 2);
	// Talon's game marked by hand (the save has no flag of its own for it here)
	foreach (usz check_index, check : checklist.checks)
	{
		if (check.location_name == "LLR Talons Chickens") checklist.toggle_check(check_index);
	}

	// the list of the save's marks survives checklist.toml
	DString text = checklist.progress_text(tmem);
	SeedChecklist reloaded = seedchecklist::from_spoiler_text(mem, spoiler, "", null)!!;
	defer reloaded.free();
	reloaded.apply_saved_progress(tmem, text.str_view())!!;
	foreach (usz check_index, check : reloaded.checks)
	{
		assert(check.marked_by_save == checklist.checks[check_index].marked_by_save);
		assert(check.done == checklist.checks[check_index].done);
	}

	followed = reloaded.follow_game_save(&snapshot, &object_keys);
	assert(followed.went_back && followed.unmarked == 2 && followed.newly_done == 0);
	foreach (check : reloaded.checks)
	{
		// the pot (still broken in the snapshot) and Talon's hand mark stay
		bool expected = check.location_name == "LLR Talons Chickens" || check.location_name == "Market Child Pot 3";
		assert(check.done == expected, "%s", check.location_name);
	}
	assert(reloaded.tracker_levels[entry("bottles")] == 0);
	// the save's own counts come back at once
	assert(reloaded.tracker_levels[entry("hookshot")] == 1);
	assert(reloaded.tracker_levels[entry("skulltula_tokens")] == 7);

	// the same snapshot again: nothing more to do
	followed = reloaded.follow_game_save(&snapshot, &object_keys);
	assert(!followed.went_back && followed.unmarked == 0);

	// a pot the save no longer shows (a pot that comes back) isn't the save going back
	GameSave pot_back = gamesave::parse(tmem, gamesave::test_save_bytes(tmem))!!;
	CheckObjectKeys other_pot;
	other_pot.init(tmem);
	other_pot.set("Market Child Pot 3", { 1234 });
	followed = reloaded.follow_game_save(&pot_back, &other_pot);
	assert(!followed.went_back);
}

fn void track_save_a_dampes_dig_spot_by_its_dug_flag_a_pot_by_its_own_key() @test => @pool()
{
	char[] bytes = gamesave::test_save_bytes_with_flags(tmem, { "Rando_DampeDig_Soil_C" });
	GameSave save = gamesave::parse(tmem, bytes)!!;
	assert(seedchecklist::save_shows_check_done(&save, "Graveyard Dampe Dig Spot C", {}));
	assert(!seedchecklist::save_shows_check_done(&save, "Graveyard Dampe Dig Spot D", {}));
	// the test save's removed objects hold 6618764049130440222: a broken pot holding an item
	assert(seedchecklist::save_shows_check_done(&save, "Market Child Pot 3", { 6618764049130440222 }));
	assert(!seedchecklist::save_shows_check_done(&save, "Market Child Pot 4", { 6618764049130440222 ^ 2 }));
}

struct ExpectedSong @local
{
	String spoiler_name;
	String entry_id;
	String save_flag;
}

fn void every_song_steps_up_its_own_button_by_the_spoiler_logs_name_and_by_the_saves_flag() @test
{
	ExpectedSong[*] songs = {
		{ "Zelda's Lullaby", "zeldas_lullaby", "IsGet.Item_Melody_ZeldaLullaby" },
		{ "Epona's Song", "eponas_song", "IsGet.Item_Melody_EponaSong" },
		{ "Saria's Song", "sarias_song", "IsGet.Item_Melody_SariaSong" },
		{ "Sun's Song", "suns_song", "IsGet.Item_Melody_SunSong" },
		{ "Song of Time", "song_of_time", "IsGet.Item_Melody_TimeSong" },
		{ "Song of Storms", "song_of_storms", "IsGet.Item_Melody_StormSong" },
		{ "Minuet of the Forest", "minuet_of_forest", "IsGet.Item_Melody_ForestMinuet" },
		{ "Bolero of Fire", "bolero_of_fire", "IsGet.Item_Melody_FireBolero" },
		{ "Serenade of Water", "serenade_of_water", "IsGet.Item_Melody_WaterSerenade" },
		{ "Requiem of Spirit", "requiem_of_spirit", "IsGet.Item_Melody_SpiritRequiem" },
		{ "Nocturne of Shadow", "nocturne_of_shadow", "IsGet.Item_Melody_ShadowNocturne" },
		{ "Prelude of Light", "prelude_of_light", "IsGet.Item_Melody_LightPrelude" },
	};
	foreach (song : songs)
	{
		usz entry_index = entry(song.entry_id);
		assert(seedchecklist::tracker_entry_for_item(song.spoiler_name)!! == entry_index);
		assert(seedchecklist::TRACKER_ENTRIES[entry_index].save_tier_flags[0] == song.save_flag);
	}
}

fn void every_tracker_entry_has_a_game_icon_for_each_tier_and_none_yet_is_gray() @test
{
	foreach (usz entry_index, tracker_entry : seedchecklist::TRACKER_ENTRIES)
	{
		TrackerIcon? empty = seedchecklist::tracker_icon_for(entry_index, 0);
		assert(@ok(empty), "tracker entry %s has no icon", tracker_entry.id);
		assert(empty!!.gray);
		usz top = tracker_entry.kind == TIERS ? (usz)tracker_entry.tiers.len : (usz)tracker_entry.count;
		for (usz level = 1; level <= top; level++)
		{
			assert(!seedchecklist::tracker_icon_for(entry_index, (char)level)!!.gray);
		}
	}
	usz bomb_bag = entry("bomb_bag");
	assert(seedchecklist::tracker_icon_for(bomb_bag, 0)!!.name == "Item_Bomb");
	assert(seedchecklist::tracker_icon_for(bomb_bag, 1)!!.name == "Item_BombBag_Small");
	assert(seedchecklist::tracker_icon_for(bomb_bag, 3)!!.name == "Item_BombBag_Large");
	assert(seedchecklist::tracker_icon_for(entry("skulltula_tokens"), 5)!!.name == "Item_Token_Gold");
	assert(seedchecklist::tracker_icon_for(entry("prelude_of_light"), 1)!!.name == "OcarinaMelodyIcon_12");
}

fn void a_right_click_steps_back_a_tier_and_stops_at_none() @test
{
	SeedChecklist checklist = test_checklist();
	defer checklist.free();
	usz hookshot = entry("hookshot");
	checklist.step_tracker(hookshot);
	checklist.step_tracker(hookshot);
	checklist.step_tracker_back(hookshot);
	assert(checklist.tracker_levels[hookshot] == 1);
	checklist.step_tracker_back(hookshot);
	checklist.step_tracker_back(hookshot);
	assert(checklist.tracker_levels[hookshot] == 0);
}

fn void the_piece_of_heart_icon_fills_a_heart_a_quarter_at_a_time_up_to_the_seeds_own_count() @test
{
	usz hearts = entry("heart_pieces");
	assert(seedchecklist::tracker_icon_for(hearts, 0)!!.name == "CollectHeartPiece_03");
	assert(seedchecklist::tracker_icon_for(hearts, 1)!!.name == "CollectHeartPiece_00");
	assert(seedchecklist::tracker_icon_for(hearts, 3)!!.name == "CollectHeartPiece_02");
	assert(seedchecklist::tracker_icon_for(hearts, 4)!!.name == "CollectHeartBase_00");
	assert(seedchecklist::tracker_icon_for(hearts, 5)!!.name == "CollectHeartPiece_00");
	assert(seedchecklist::tracker_corner_count(hearts, 5, false)!! == 5);

	String spoiler = `{"seed": "HEARTS", "locations": {
  "Kokiri Forest Chest 3": "Piece of Heart",
  "Kokiri Forest Freestanding Rupee 3": "Piece of Heart",
  "LW Skull Kid": "Blue Rupee"
}}`;
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, spoiler, "", null)!!;
	defer checklist.free();
	assert(checklist.tracker_max[hearts] == 2);
	// a done check holding one counts it
	foreach (usz check_index, check : checklist.checks)
	{
		if (check.location_name == "Kokiri Forest Chest 3") (void)checklist.toggle_check_and_track_item(check_index);
	}
	assert(checklist.tracker_levels[hearts] == 1);
}

fn void track_save_a_pot_holding_an_item_there_is_one_of_is_done_once_the_item_is_owned() @test => @pool()
{
	String spoiler = `{"seed": "POTS", "locations": {
  "Market Child Pot 3": "Hover Boots",
  "Market Child Pot 4": "Mirror Shield",
  "Market Child Pot 5": "Fire Arrow",
  "Kokiri Forest Chest 4": "Fire Arrow",
  "LLR Talons Chickens": "Iron Boots"
}}`;
	// owned: the Hover Boots (in one pot), the Fire Arrows (in a pot and a chest), the Iron Boots (not in a pot)
	char[] bytes = gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Armor_Adult_HoverBoot", "IsGet.Item_Arrow_Fire", "IsGet.Armor_Adult_HeavyBoot" });
	GameSave save = gamesave::parse(tmem, bytes)!!;

	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, spoiler, "", null)!!;
	defer checklist.free();
	assert(checklist.apply_game_save(&save, null) == 1);
	foreach (check : checklist.checks) assert(check.done == (check.location_name == "Market Child Pot 3"));
}

<* A spoiler.json with the checks a new save can own and one it can't, and `settings_members` as its settings. *>
fn String start_checks_spoiler(String settings_members) @local => string::tformat(`{"seed": "START", "settings": {%s}, "locations": {
  "HC Zeldas Letter": "Blue Rupee",
  "HC Malon Egg": "Red Rupee",
  "Song from Impa": "Piece of Heart",
  "Rauru (Light Medallion)": "Farore's Wind",
  "KF Midos Top Left Chest": "Progressive Hookshot"
}}`, settings_members);

<*
 Skip Child Zelda: a new save already owns the items of Zelda's, Malon's and Impa's checks, and with an adult start
 Rauru's, but the save has no flag for Malon's (her "talked to at the castle" flag is never set): Track save marks all
 of them done from the first save on, and only with those settings.
*>
fn void track_save_marks_the_checks_a_new_save_already_owns() @test => @pool()
{
	String[*] start_checks = { "HC Zeldas Letter", "HC Malon Egg", "Song from Impa", "Rauru (Light Medallion)" };
	GameSave save = gamesave::parse(tmem, gamesave::test_save_bytes(tmem))!!;

	SeedChecklist skipped = seedchecklist::from_spoiler_text(mem, start_checks_spoiler(`"skip_child_zelda": true, "starting_age": "adult"`), "", null)!!;
	defer skipped.free();
	assert(skipped.apply_game_save(&save, null) == start_checks.len);
	foreach (check : skipped.checks) assert(check.done == (check.location_name != "KF Midos Top Left Chest"), "%s", check.location_name);
	// a check a new save owns never makes the save look like an earlier point of the run
	assert(!skipped.follow_game_save(&save, null).went_back);

	SeedChecklist child_only = seedchecklist::from_spoiler_text(mem, start_checks_spoiler(`"skip_child_zelda": true, "starting_age": "child"`), "", null)!!;
	defer child_only.free();
	assert(child_only.apply_game_save(&save, null) == 3);
	foreach (check : child_only.checks)
	{
		bool skip_zelda_check = check.location_name != "KF Midos Top Left Chest" && check.location_name != "Rauru (Light Medallion)";
		assert(check.done == skip_zelda_check, "%s", check.location_name);
	}

	SeedChecklist vanilla = seedchecklist::from_spoiler_text(mem, start_checks_spoiler(`"skip_child_zelda": false`), "", null)!!;
	defer vanilla.free();
	assert(vanilla.apply_game_save(&save, null) == 0);
}

fn void pot_check_names() @test
{
	assert(seedchecklist::is_pot_location_name("Market Child Pot 3"));
	assert(seedchecklist::is_pot_location_name("Kak Adult Pot 12"));
	assert(seedchecklist::is_pot_location_name("Deku Tree Pot"));
	assert(!seedchecklist::is_pot_location_name("Kak Potion Shop Item 1"));
	assert(!seedchecklist::is_pot_location_name("Market Pot House Chest"));
	// runs of spaces are one gap, as Zig's word iterator reads them
	assert(seedchecklist::is_pot_location_name("Market  Pot  3"));
	assert(!seedchecklist::is_pot_location_name("Market Pot 3 4"));
}

fn void spoiler_json_is_read_as_zigs_std_json_read_it() @test
{
	String[*] unreadable = {
		"",
		"[]",
		`{"seed": "X"}`,
		`{"locations": []}`,
		`{"locations": {}} x`,
		`{"locations": {"A": "B", "A": "C"}}`,
		`{"locations": {}, "other": {"k": 1, "k": 2}}`,
		`{"locations": {"A": "B",}}`,
		`{"locations": {"A": tru}}`,
		`{"locations": {"A": 01}}`,
		`{"locations": {"A": "\ud800"}}`,
		`{"locations": {"A": "\udc00"}}`,
		"{\"locations\": {\"A\": \"\xff\"}}",
		"{\"locations\": {\"A\": \"tab\there\"}}",
		`{'locations': {}}`,
	};
	foreach (text : unreadable)
	{
		assert(@catch(seedchecklist::from_spoiler_text(mem, text, "", null)) == seedchecklist::SPOILER_UNREADABLE, "read: %s", text);
	}
	// non-string items are left out, a non-string seed is "", repeated keys in different objects are fine
	String readable = ` {"seed": 7, "locations": {"A": 1, "B é😀": "Green Rupee", "C": null},
		"x": {"A": [1, -2.5e3, true, {"A": {}}]}, "y": {"A": 0}} `;
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, readable, "", null)!!;
	defer checklist.free();
	assert(checklist.seed_number == "");
	assert(checklist.checks.len == 1);
	assert(checklist.checks[0].location_name == "B é\U0001F600");
	SeedChecklist empty = seedchecklist::from_spoiler_text(mem, `{"locations": {}}`, "", null)!!;
	defer empty.free();
	assert(empty.checks.len == 0 && empty.areas.len == 0);
}

fn void a_missing_spoiler_log_is_told_apart() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_seedchecklist_missing_%d", (long)time::now()));
	assert(@catch(seedchecklist::load_from_seed_folder(mem, folder, null)) == seedchecklist::SPOILER_MISSING);
}

// ------------------------------------------------------------------------- two writers of checklist.toml at once

struct ProgressWritingJob @local
{
	SeedChecklist* checklist;
	ProgressWriter writer;
	usz rounds;
	Atomic{usz}* failed_writes;
}

<* One writer of the test below: writes checklist.toml `rounds` times as its writer. *>
fn int write_progress_repeatedly(void* argument) @local
{
	ProgressWritingJob* job = argument;
	@pool_init(mem, 64 * 1024)
	{
		for (usz round = 0; round < job.rounds; round++)
		{
			if (catch job.checklist.save_progress(job.writer)) job.failed_writes.add(1);
		}
	};
	return 0;
}

fn void checklist_toml_written_by_the_window_and_the_overlay_at_the_same_moment_is_never_read_half_written() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String seed_folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_seedchecklist_writers_%d", (long)time::now()));
	fs::delete_tree(seed_folder)!!;
	fs::make_path(seed_folder)!!;
	defer (void)fs::delete_tree(seed_folder);
	String spoiler = `{"seed": "BOTH", "locations": {"KF Midos Top Left Chest": "Hover Boots", "Song from Saria": "Bow",
 "Market Child Pot 3": "Mirror Shield", "LLR Talons Chickens": "Iron Boots"}}`;
	SeedChecklist window_checklist = seedchecklist::from_spoiler_text(mem, spoiler, seed_folder, null)!!;
	defer window_checklist.free();
	SeedChecklist overlay_checklist = seedchecklist::from_spoiler_text(mem, spoiler, seed_folder, null)!!;
	defer overlay_checklist.free();
	(void)window_checklist.toggle_check_and_track_item(0);
	(void)overlay_checklist.toggle_check_and_track_item(1);
	DString long_note = dstring::temp();
	for (int i = 0; i < 200; i++) long_note.append("a long note so the file is written in more than one piece\n");
	overlay_checklist.set_notes(long_note.str_view());

	usz rounds = 150;
	Atomic{usz} failed_writes;
	ProgressWritingJob[2] jobs = {
		{ .checklist = &window_checklist, .writer = WINDOW, .rounds = rounds, .failed_writes = &failed_writes },
		{ .checklist = &overlay_checklist, .writer = OVERLAY, .rounds = rounds, .failed_writes = &failed_writes },
	};
	Thread[2] threads;
	foreach (index, &job : jobs) threads[index].create(&write_progress_repeatedly, job)!!;
	String path = fs::join(tmem, seed_folder, seedchecklist::PROGRESS_FILE_NAME);
	usz whole_reads = 0;
	usz half_reads = 0;
	for (int attempt = 0; attempt < 400; attempt++)
	{
		@pool()
		{
			// the file may be in the middle of being replaced: a failed open is tried again (as the window and overlay do)
			char[]? text = fs::read_all(tmem, path);
			if (catch text) continue;
			SeedChecklist reader = seedchecklist::from_spoiler_text(mem, spoiler, seed_folder, null)!!;
			defer reader.free();
			// every read is one writer's whole file: its own check, and (the overlay's) the whole note or none of it
			bool parsed = @ok(reader.apply_saved_progress(tmem, (String)text));
			String notes = reader.notes.str_view();
			bool whole = parsed && reader.done_count() == 1 && (notes.len == 0 || notes.count("one piece") == 200);
			if (whole)
			{
				whole_reads++;
			}
			else
			{
				half_reads++;
			}
		};
	}
	// the writers finish before anything is checked
	foreach (thread : threads) thread.join()!!;
	assert(half_reads == 0);
	assert(whole_reads > 0);
	// most writes land (a rename can fail while the other writer's rename holds the file; the real writers retry)
	assert(failed_writes.load() < rounds);
	// neither writer leaves its temporary file behind
	assert(!fs::exists(path.tconcat(ProgressWriter.WINDOW.temporary_suffix())));
	assert(!fs::exists(path.tconcat(ProgressWriter.OVERLAY.temporary_suffix())));
}

// ------------------------------------------------------------------------------- the same as the Zig reference

// What follows is the body of the parity harness (scratch checklist_dump.c3 / checklist_dump.zig, built from the frozen
// Zig sources with naturalOrder and isPotLocationName made public): per baseline seed, its spoiler.json read without and
// with (synthetic) scanned areas, checks and tracker buttons marked, checklist.toml written and read back, odd TOML,
// a game save with chests, gifts, dig spots, removed objects and IsGet flags applied twice and without a scan, every
// item's tracker entry, and every tracker button's text, icon and corner count at this seed's levels; then JSON edge
// cases, pot names, name order, chest flag names and item names. The harness's output matched Zig's byte for byte on
// all 75 baseline seeds (docs/BASELINE.md); the pins below are the Zig program's output length and FNV-1a (one
// changed since, where it says why).

const String BASELINE_FOLDER @local = "C:/Users/Brenn/Documents/0. Programming/C3/seed-baseline/zig";

struct ParityPin @local
{
	String seed_folder;
	usz zig_length;
	ulong zig_fnv;
}

const ParityPin[5] PARITY_PINS @local = {
	{ "seed_1001", 654375, 0x864e52c1c516c4e6 },
	// Zig's was 654385, 0x68bd00762d610888: this seed starts adult (Random), and since 0.9.2 Track save marks Rauru's
	// check done from the first save, as a new save already owns its item (Check.owned_at_start); Zig never did
	{ "seed_1025", 654383, 0x40a883868642f43e },
	{ "seed_1040", 646303, 0xcd188d9c68a589cb },
	{ "seed_1042", 650498, 0xc39f98701c38d52b },
	{ "seed_1075", 646294, 0x6f11f7331c6696e9 },
};

fn void the_checklists_of_the_baseline_seeds_come_out_as_zigs() @test
{
	if (!fs::is_dir(BASELINE_FOLDER))
	{
		io::printn("seedchecklist_test: seed-baseline not found, skipped");
		return;
	}
	foreach (pin : PARITY_PINS)
	{
		@pool()
		{
			char[] text = fs::read_all(tmem, fs::join(tmem, BASELINE_FOLDER, pin.seed_folder, "spoiler.json"))!!;
			DString out = dstring::temp();
			run_seed(&out, (String)text);
			assert((usz)out.len() == pin.zig_length && fnv(out.str_view()) == pin.zig_fnv,
				"%s: output length %d, FNV-1a %x", pin.seed_folder, out.len(), fnv(out.str_view()));
		};
	}
}

fn void the_json_edge_cases_and_name_rules_come_out_as_zigs() @test => @pool()
{
	DString out = dstring::temp();
	edges(&out);
	assert(out.len() == 21432 && fnv(out.str_view()) == 0xa00206f49def6667, "output length %d, FNV-1a %x", out.len(), fnv(out.str_view()));
}

const String[9] AREA_KEYS @local = { "KokiriForest", "LostWood", "FireTemple", "InsideGanonCastle", "GanonCastle", "OutsideGanonCastle", "zUnknownPlace", "AUnknownPlace", "Market" };

fn ulong fnv(String text) @local
{
	ulong h = 0xcbf29ce484222325;
	foreach (c : text)
	{
		h ^= c;
		h *= 0x100000001b3;
	}
	return h;
}

fn void dump(DString* out, String label, SeedChecklist* cl) @local
{
	out.appendf("== %s\nseed=%s\n", label, cl.seed_number);
	foreach (i, c : cl.checks) out.appendf("c%d\t%s\t%s\t%d\t%s\n", i, c.location_name, c.item_name, c.area_index, c.done);
	foreach (i, ar : cl.areas) out.appendf("a%d\t%s\t%d\t%d\t%d\t%s\n", i, ar.display_name, ar.check_start, ar.check_count, ar.done_count, ar.collapsed);
	out.append("levels:");
	// Zig's buttons only (the 0.9 settings' come after them)
	foreach (l : cl.tracker_levels[:seedchecklist::FIRST_FEATURE_TRACKER_ENTRY]) out.appendf(" %d", (int)l);
	out.append("\nmax:");
	foreach (l : cl.tracker_max[:seedchecklist::FIRST_FEATURE_TRACKER_ENTRY]) out.appendf(" %d", (int)l);
	out.append("\nring:");
	foreach (i, r : cl.tracker_is_key_ring) if (r) out.appendf(" %d", i);
	out.appendf("\ndone=%d track=%s notes=[%s]\n", cl.done_count(), cl.track_save, cl.notes.str_view());
}

fn String progress(DString* out, SeedChecklist* cl) @local
{
	DString text = cl.progress_text(tmem);
	out.appendf("-- progress\n%s-- end\n", text.str_view());
	return text.str_view();
}

fn void tracker_texts(DString* out, SeedChecklist* cl) @local
{
	foreach (usz e, entry : seedchecklist::TRACKER_ENTRIES[:seedchecklist::FIRST_FEATURE_TRACKER_ENTRY])
	{
		for (usz level = 0; level <= (usz)cl.tracker_max[e] + 1; level++)
		{
			foreach (ring : (bool[2]){ false, true })
			{
				String t = seedchecklist::tracker_text_for(tmem, e, (char)level, cl.tracker_max[e], ring);
				out.appendf("t%d.%d.%s\t%s", e, level, ring, t);
				if (try icon = seedchecklist::tracker_icon_for(e, (char)level))
				{
					out.appendf("\t%s\t%s", icon.name, icon.gray);
				}
				else
				{
					out.append("\t-");
				}
				if (try n = seedchecklist::tracker_corner_count(e, (char)level, ring))
				{
					out.appendf("\t%d\n", (int)n);
				}
				else
				{
					out.append("\t-\n");
				}
			}
		}
	}
}

fn void run_seed(DString* out, String text) @local
{
	// A: no areas
	SeedChecklist cl1 = seedchecklist::from_spoiler_text(mem, text, "", null)!!;
	defer cl1.free();
	dump(out, "plain", &cl1);
	bool seed_odd = (fnv(cl1.seed_number) & 1) == 1;

	// B: synthetic scanned areas
	LocationAreas areas;
	areas.init(tmem);
	foreach (c : cl1.checks)
	{
		ulong h = fnv(c.location_name);
		if (h % 5 == 0) continue;
		areas.set(c.location_name, AREA_KEYS[(usz)((h / 5) % AREA_KEYS.len)]);
	}
	SeedChecklist cl2 = seedchecklist::from_spoiler_text(mem, text, "", &areas)!!;
	defer cl2.free();
	dump(out, "areas", &cl2);

	// C: marks
	out.append("track:");
	foreach (usz i, c : cl2.checks)
	{
		if (i % 3 == 0) cl2.toggle_check(i);
		if (i % 5 == 1)
		{
			if (try e = cl2.toggle_check_and_track_item(i))
			{
				out.appendf(" %d", e);
			}
			else
			{
				out.append(" -");
			}
		}
	}
	out.append_char('\n');
	foreach (usz e, entry : seedchecklist::TRACKER_ENTRIES[:seedchecklist::FIRST_FEATURE_TRACKER_ENTRY])
	{
		for (usz k = 0; k < e % 4; k++) cl2.step_tracker(e);
		if (e % 7 == 0) cl2.step_tracker_back(e);
	}
	foreach (usz i, ar : cl2.areas) if (i % 2 == 0) cl2.toggle_area_collapsed(i);
	if (seed_odd)
	{
		cl2.set_notes("Line \"one\"\\path\ttab\r\n\nlast é");
	}
	else
	{
		cl2.set_notes("ends with a new line\n");
	}
	cl2.track_save = !seed_odd;
	dump(out, "marked", &cl2);
	String saved = progress(out, &cl2);

	// D: round trip
	SeedChecklist cl3 = seedchecklist::from_spoiler_text(mem, text, "", &areas)!!;
	defer cl3.free();
	cl3.apply_saved_progress(tmem, saved)!!;
	dump(out, "reloaded", &cl3);
	(void)progress(out, &cl3);

	// E: odd TOML
	String area0 = cl3.areas.len > 0 ? cl3.areas[0].display_name : "none";
	String check2 = cl3.checks.len > 2 ? cl3.checks[2].location_name : "none";
	String odd = string::tformat("[tracker]\nhookshot = -3\nbottles = 99\nnope = 2\nscale = \"x\"\nmagic = 1.5\n[notes]\nlines = [1, \"a\", \"b\"]\n[areas]\ncollapsed = [\"%s\"]\n[checks]\ndone = [\"%s\", 5]\n[save]\ntrack = 1\n", area0, check2);
	if (catch failure = cl3.apply_saved_progress(tmem, odd))
	{
		out.appendf("odd %s\n", failure == toml::SYNTAX ? "Syntax" : "other");
	}
	else
	{
		out.append("odd ok\n");
	}
	dump(out, "odd", &cl3);
	if (catch failure = cl3.apply_saved_progress(tmem, "[["))
	{
		out.appendf("bad %s\n", failure == toml::SYNTAX ? "Syntax" : "other");
	}
	else
	{
		out.append("bad ok\n");
	}
	if (catch failure = cl3.apply_saved_progress(tmem, "[checks]\ndone = \"x\"\n[tracker]\nhookshot = 2\n"))
	{
		out.appendf("notarray %s\n", failure == toml::SYNTAX ? "Syntax" : "other");
	}
	else
	{
		out.append("notarray ok\n");
	}
	dump(out, "after", &cl3);

	// F: game save
	List{String} flags;
	flags.init(tmem);
	CheckObjectKeys keys;
	keys.init(tmem);
	foreach (usz i, c : cl1.checks)
	{
		ulong h = fnv(c.location_name);
		if (i % 4 == 0) flags.push(string::tformat("IsTreasureBoxOpen.%d", h));
		if (i % 6 == 5) continue;
		List{ulong} list;
		list.init(tmem);
		list.push(h);
		if (i % 7 == 0) list.push(4349272251343787229);
		if (i % 11 == 0) list.push(6618764049130440222);
		keys.set(c.location_name, list.array_view());
	}
	foreach (usz j, loc : event_locations::event_locations) if (j % 2 == 0 && loc.done_flags.len > 0) flags.push(loc.done_flags[0]);
	flags.push("Rando_DampeDig_Soil_C");
	flags.push("Rando_DampeDig_Soil_BigHit_A");
	foreach (usz e, entry : seedchecklist::TRACKER_ENTRIES[:seedchecklist::FIRST_FEATURE_TRACKER_ENTRY])
	{
		if (e % 3 != 0 || entry.save_tier_flags.len == 0) continue;
		String alts = entry.save_tier_flags[^1];
		String[] parts = alts.tsplit("|");
		flags.push(parts[^1]);
	}
	char[] bytes = gamesave::test_save_bytes_with_flags(tmem, flags.array_view());
	GameSave save = gamesave::parse(tmem, bytes)!!;
	SeedChecklist cl4 = seedchecklist::from_spoiler_text(mem, text, "", null)!!;
	defer cl4.free();
	usz n1 = cl4.apply_game_save(&save, &keys);
	usz n2 = cl4.apply_game_save(&save, &keys);
	out.appendf("save %d %d\n", n1, n2);
	dump(out, "saved", &cl4);
	SeedChecklist cl5 = seedchecklist::from_spoiler_text(mem, text, "", null)!!;
	defer cl5.free();
	foreach (usz i, c : cl5.checks) if (i % 9 == 0) (void)cl5.toggle_check_and_track_item(i);
	out.appendf("save null %d\n", cl5.apply_game_save(&save, null));
	dump(out, "saved null", &cl5);
	foreach (c : cl1.checks)
	{
		if (try e = seedchecklist::tracker_entry_for_item(c.item_name))
		{
			out.appendf("i %s %d\n", c.item_name, e);
		}
		else
		{
			out.appendf("i %s -\n", c.item_name);
		}
		out.appendf("p %s\n", seedchecklist::is_pot_location_name(c.location_name));
	}

	// G: tracker texts at this seed's maximums
	tracker_texts(out, &cl2);
}

const String[*] JSON_EDGES @local = {
	"",
	" ",
	"[]",
	"{}",
	"\"x\"",
	"{\"seed\": \"X\"}",
	"{\"locations\": []}",
	"{\"locations\": {}}",
	"{\"locations\": {}} x",
	"{\"locations\": {}}\n\r\t ",
	"{\"locations\": {\"A\": \"B\", \"A\": \"C\"}}",
	"{\"locations\": {}, \"locations\": {}}",
	"{\"locations\": {}, \"other\": {\"k\": 1, \"k\": 2}}",
	"{\"locations\": {}, \"other\": [{\"k\": 1, \"k\": 2}]}",
	"{\"locations\": {\"A\": \"B\",}}",
	"{\"locations\": {\"A\": \"B\"},}",
	"{\"locations\": {\"A\": tru}}",
	"{\"locations\": {\"A\": truex}}",
	"{\"locations\": {\"A\": 01}}",
	"{\"locations\": {\"A\": -0.5e+3}}",
	"{\"locations\": {\"A\": -}}",
	"{\"locations\": {\"A\": 1.}}",
	"{\"locations\": {\"A\": .5}}",
	"{\"locations\": {\"A\": 1e}}",
	"{\"locations\": {\"A\": +1}}",
	"{\"locations\": {\"A\": 123456789012345678901234567890}}",
	"{\"locations\": {\"A\": \"\\ud800\"}}",
	"{\"locations\": {\"A\": \"\\udc00\"}}",
	"{\"locations\": {\"A\": \"\\ud800\\u0041\"}}",
	"{\"locations\": {\"A\": \"\\ud83d\\ude00\"}}",
	"{\"locations\": {\"A\": \"\\u00E9\\/\\b\\f\\n\\r\\t\\\"\\\\\"}}",
	"{\"locations\": {\"A\": \"\\x\"}}",
	"{\"locations\": {\"A\": \"\\u12\"}}",
	"{\"locations\": {\"A\": \"\xff\"}}",
	"{\"locations\": {\"A\": \"\xc3\xa9\"}}",
	"{\"locations\": {\"A\": \"\xc0\x80\"}}",
	"{\"locations\": {\"A\": \"\xed\xa0\x80\"}}",
	"{\"locations\": {\"A\": \"\xf4\x90\x80\x80\"}}",
	"{\"locations\": {\"A\": \"\xf0\x9f\x98\x80\"}}",
	"{\"locations\": {\"A\": \"tab\there\"}}",
	"{\"locations\": {\"A\": \"B\"}, \"x\": \xc3\xa9}",
	"{'locations': {}}",
	"{\"locations\": {\"A\" \"B\"}}",
	"{\"locations\": {\"A\": \"B\" \"C\": \"D\"}}",
	"{\"locations\": {\"\": \"\", \"C\": null, \"D\": [], \"E\": {}, \"F\": false}}",
	"{\"seed\": 7, \"locations\": {\"Fire Temple Chest 1\": \"Map (Fire Temple)\"}}",
	"{\"seed\": null, \"seed2\": \"y\", \"locations\": {\"KF Chest\": \"Bottle\"}}",
	"\xef\xbb\xbf{\"locations\": {}}",
	"{\"locations\": {\"A\": [[[[[[[[[[\"deep\"]]]]]]]]]]}}",
	"{\"locations\": {\"A\": [[[[[[[[[[\"deep\"]]]]]]]]]}}",
	"{\"locations\":{\"Chest 10\":\"Token\",\"Chest 9\":\"Token\",\"Chest 09\":\"Token\",\"chest 1\":\"Token\",\"Chest 1a\":\"Token\",\"Chest 1\":\"Token\"}}",
};

const String[*] POT_NAMES @local = { "Market Child Pot 3", "Kak Adult Pot 12", "Deku Tree Pot", "Kak Potion Shop Item 1", "Market Pot House Chest", "Market  Pot  3", "Market Pot 3 4", "Pot", " Pot ", "Pot Pot", "Pot 1", "Pot1", "A Pot 1x", "A Pot x1", "" };

fn void edges(DString* out) @local
{
	foreach (i, text : JSON_EDGES)
	{
		if (try cl_found = seedchecklist::from_spoiler_text(mem, text, "folder", null))
		{
			SeedChecklist cl = cl_found;
			defer cl.free();
			out.appendf("json %d ok\n", i);
			dump(out, "edge", &cl);
		}
		else
		{
			fault failure = @catch(seedchecklist::from_spoiler_text(mem, text, "folder", null));
			out.appendf("json %d %s\n", i, failure == seedchecklist::SPOILER_UNREADABLE ? "SpoilerUnreadable" : "other");
		}
	}
	foreach (n : POT_NAMES) out.appendf("pot [%s] %s\n", n, seedchecklist::is_pot_location_name(n));
	String[*] words = { "Chest 2", "Chest 10", "Chest 10 (room 1)", "Chest 9", "Chest", "Chest 1", "Chest 007", "Chest 7", "a", "", "10", "9", "a10b2", "a10b10", "a010", "a10", "Z", "z", "00", "0" };
	foreach (x : words)
	{
		foreach (y : words)
		{
			int order = seedchecklist::natural_order(x, y);
			out.appendf("n [%s] [%s] %s\n", x, y, order < 0 ? "lt" : (order > 0 ? "gt" : "eq"));
		}
	}
	char[seedchecklist::CHEST_OPENED_FLAG_BUFFER_LEN] buf;
	foreach (h : (ulong[4]){ 0, 1, 4555665598794293658, ~(ulong)0 }) out.appendf("chest %s\n", seedchecklist::chest_opened_flag_name(&buf, h));
	String[*] items = { "Small Key ()", "Small Key (Fire Temple", "Small Key (Fire Temple)", "Key Ring (Gerudo Training Grounds)", "Boss Key (Ganon's Castle)", "Boss Key (Ganondorf's Castle)", "Boss Key (Bottom of the Well)", "Map (Ganon's Castle)", "Compass (Jabu-Jabu's Belly)", "Bottle", "Big Poe Bottle", "Zora's Sapphire", "Zora Sapphire", "Kokiri Emerald", "Light Arrow", "Deku Nut", "" };
	foreach (n : items)
	{
		if (try e = seedchecklist::tracker_entry_for_item(n))
		{
			out.appendf("item [%s] %d\n", n, e);
		}
		else
		{
			out.appendf("item [%s] -\n", n);
		}
	}
	foreach (e, entry : seedchecklist::TRACKER_ENTRIES[:seedchecklist::FIRST_FEATURE_TRACKER_ENTRY]) out.appendf("entry %d %s %s\n", e, entry.id, entry.label);
}

// ------------------------------------------------------------------- 0.9 settings: Bronze Scale and the Ladder

<* The index of the check at `location_name` (the checks are sorted by area). *>
fn usz check_named(SeedChecklist* checklist, String location_name) @local
{
	foreach (usz check_index, check : checklist.checks) if (check.location_name == location_name) return check_index;
	unreachable("no check %s", location_name);
}

<* A spoiler.json of the shape the generator writes, its two 0.9 settings as given. *>
fn String feature_spoiler(bool swimming_requires_bronze_scale, bool climbing_requires_ladder) @local
{
	return string::tformat(`{"version": "0.9.0", "seed": "FEATURES", "settings": {
  "hardcore_delete_save_on_death": true,
  "hardcore_swimming_requires_bronze_scale": %s,
  "hardcore_climbing_requires_ladder": %s,
  "excluded_locations": []
 }, "hints": {"settings": {"hardcore_climbing_requires_ladder": true}}, "locations": {
  "Kokiri Forest Chest 4": "Progressive Scale",
  "Kokiri Forest Chest 5": "Ladder",
  "Kak Anju as Child": "Progressive Scale"
}}`, swimming_requires_bronze_scale, climbing_requires_ladder);
}

fn void the_spoiler_logs_settings_say_which_0_9_buttons_the_tracker_has() @test => @pool()
{
	foreach (bool bronze : (bool[2]){ false, true })
	{
		foreach (bool ladder : (bool[2]){ false, true })
		{
			SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, feature_spoiler(bronze, ladder), "", null)!!;
			defer checklist.free();
			assert(checklist.features.swimming_requires_bronze_scale == bronze);
			assert(checklist.features.climbing_requires_ladder == ladder);
			assert(checklist.features.shows(entry("ladder")) == ladder);
			assert(checklist.tracker_max[entry("scale")] == (bronze ? 3 : 2));
		}
	}
	// an older seed (no "settings"), and the settings' names anywhere but the root's "settings": both off
	SeedChecklist older = seedchecklist::from_spoiler_text(mem, `{"seed": "OLD", "hints": {"settings": {"hardcore_climbing_requires_ladder": true}}, "locations": {"Kokiri Forest Chest 4": "Ladder"}}`, "", null)!!;
	defer older.free();
	assert(!older.features.swimming_requires_bronze_scale && !older.features.climbing_requires_ladder);
	// true only: "true" as a string is not the setting on
	SeedChecklist quoted = seedchecklist::from_spoiler_text(mem, `{"settings": {"hardcore_swimming_requires_bronze_scale": "true"}, "locations": {}}`, "", null)!!;
	defer quoted.free();
	assert(!quoted.features.swimming_requires_bronze_scale);
	// every button but the 0.9 settings' is in every seed
	foreach (usz entry_index, tracker_entry : seedchecklist::TRACKER_ENTRIES)
	{
		bool is_feature_button = entry_index >= seedchecklist::FIRST_FEATURE_TRACKER_ENTRY;
		assert((tracker_entry.only_with != NONE) == is_feature_button, "%s", tracker_entry.id);
		assert(older.features.shows(entry_index) == !is_feature_button);
	}
	assert(seedchecklist::tracker_entry_for_item("Ladder")!! == entry("ladder"));
	assert(seedchecklist::tracker_entry_for_item("Bronze Scale")!! == entry("scale"));
}

fn void with_the_settings_off_the_tracker_is_as_before() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, feature_spoiler(false, false), "", null)!!;
	defer checklist.free();
	usz scale = entry("scale");
	usz ladder = entry("ladder");
	assert(seedchecklist::tracker_icon_for(scale, 0, checklist.features)!!.name == "Item_Scale_Silver");
	(void)checklist.toggle_check_and_track_item(check_named(&checklist, "Kokiri Forest Chest 4"));
	assert(checklist.tracker_levels[scale] == 1 && checklist.tracker_text(tmem, scale) == "✓ Silver Scale");
	assert(seedchecklist::tracker_icon_for(scale, 1, checklist.features)!!.name == "Item_Scale_Silver");
	assert(seedchecklist::tracker_icon_for(scale, 2, checklist.features)!!.name == "Item_Scale_Gold");
	// the file has no ladder line, and a ladder line read back changes nothing
	String saved = checklist.progress_text(tmem).str_view();
	assert(saved.contains("\nscale = 1\n") && !saved.contains("ladder"));
	checklist.apply_saved_progress(tmem, "[tracker]\nladder = 1\n")!!;
	assert(checklist.tracker_levels[ladder] == 0);
	// the save's Ladder flag is not followed either
	char[] bytes = gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Ladder", "IsGet.Item_Scale_Bronze" });
	GameSave save = gamesave::parse(tmem, bytes)!!;
	(void)checklist.apply_game_save(&save, null);
	assert(checklist.tracker_levels[ladder] == 0 && checklist.tracker_levels[scale] == 1);
}

fn void with_swimming_requires_bronze_scale_the_scale_starts_at_the_bronze_scale() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, feature_spoiler(true, false), "", null)!!;
	defer checklist.free();
	usz scale = entry("scale");
	// none yet: the Silver Scale's icon in gray, as without the setting
	TrackerIcon none_yet = seedchecklist::tracker_icon_for(scale, 0, checklist.features)!!;
	assert(none_yet.name == "Item_Scale_Silver" && none_yet.gray);
	assert(checklist.tracker_text(tmem, scale) == "Scale");
	// the first Progressive Scale is the Bronze Scale, the second the Silver, then the Golden
	(void)checklist.toggle_check_and_track_item(check_named(&checklist, "Kokiri Forest Chest 4"));
	assert(checklist.tracker_text(tmem, scale) == "✓ Bronze Scale");
	TrackerIcon bronze = seedchecklist::tracker_icon_for(scale, 1, checklist.features)!!;
	assert(bronze.name == "Item_Scale_Bronze" && !bronze.gray);
	checklist.step_tracker(scale);
	assert(checklist.tracker_text(tmem, scale) == "✓ Silver Scale");
	assert(seedchecklist::tracker_icon_for(scale, 2, checklist.features)!!.name == "Item_Scale_Silver");
	checklist.step_tracker(scale);
	assert(checklist.tracker_text(tmem, scale) == "✓ Golden Scale");
	assert(seedchecklist::tracker_icon_for(scale, 3, checklist.features)!!.name == "Item_Scale_Gold");
	checklist.step_tracker(scale);
	assert(checklist.tracker_levels[scale] == 0);
	// the file keeps level 3, and reads it back
	checklist.tracker_levels[scale] = 3;
	String saved = checklist.progress_text(tmem).str_view();
	assert(saved.contains("\nscale = 3\n") && !saved.contains("ladder"));
	SeedChecklist reloaded = seedchecklist::from_spoiler_text(mem, feature_spoiler(true, false), "", null)!!;
	defer reloaded.free();
	reloaded.apply_saved_progress(tmem, saved)!!;
	assert(reloaded.tracker_levels[scale] == 3);
	// Track save: the Bronze Scale's own flag is the first tier, the Silver Scale's the second
	SeedChecklist tracked = seedchecklist::from_spoiler_text(mem, feature_spoiler(true, false), "", null)!!;
	defer tracked.free();
	GameSave bronze_save = gamesave::parse(tmem, gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Scale_Bronze" }))!!;
	(void)tracked.apply_game_save(&bronze_save, null);
	assert(tracked.tracker_levels[scale] == 1);
	GameSave silver_save = gamesave::parse(tmem, gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Scale_Bronze", "IsGet.Item_Scale_Silver" }))!!;
	(void)tracked.apply_game_save(&silver_save, null);
	assert(tracked.tracker_levels[scale] == 2);
}

fn void with_climbing_requires_the_ladder_the_ladder_has_a_button() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, feature_spoiler(false, true), "", null)!!;
	defer checklist.free();
	usz ladder = entry("ladder");
	assert(checklist.tracker_max[ladder] == 1);
	TrackerIcon none_yet = seedchecklist::tracker_icon_for(ladder, 0, checklist.features)!!;
	assert(none_yet.name == "Item_Ladder" && none_yet.gray);
	assert(checklist.tracker_text(tmem, ladder) == "Ladder");
	// its check marks it found, and unmarking takes it back
	assert(checklist.toggle_check_and_track_item(check_named(&checklist, "Kokiri Forest Chest 5"))!! == ladder);
	assert(checklist.tracker_levels[ladder] == 1 && checklist.tracker_text(tmem, ladder) == "✓ Ladder");
	assert(!seedchecklist::tracker_icon_for(ladder, 1, checklist.features)!!.gray);
	String saved = checklist.progress_text(tmem).str_view();
	assert(saved.contains("\nladder = 1\n"));
	SeedChecklist reloaded = seedchecklist::from_spoiler_text(mem, feature_spoiler(false, true), "", null)!!;
	defer reloaded.free();
	reloaded.apply_saved_progress(tmem, saved)!!;
	assert(reloaded.tracker_levels[ladder] == 1);
	(void)checklist.toggle_check_and_track_item(check_named(&checklist, "Kokiri Forest Chest 5"));
	assert(checklist.tracker_levels[ladder] == 0);
	// Track save follows the flag the generator adds
	GameSave save = gamesave::parse(tmem, gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Ladder" }))!!;
	(void)checklist.apply_game_save(&save, null);
	assert(checklist.tracker_levels[ladder] == 1);
	// the scale is the usual one
	assert(checklist.tracker_max[entry("scale")] == 2);
}

// spoiler.json lists every location with an item, the ones the seed left as in the game too; spoiler.txt's Locations
// list (the generator's shuffled ones) says which are checks: with Freestanding Rupees and Potsanity off, the rupees
// and pots aren't, while the Piece of Heart and small key they hold still count on the tracker.
fn void only_the_locations_spoiler_txt_lists_are_checks_and_the_others_still_count_on_the_tracker() @test => @pool()
{
	String spoiler = `{"seed": "SHUFFLED", "locations": {
  "Kokiri Forest Chest 3": "Piece of Heart",
  "Kokiri Forest Freestanding Rupee 3": "Piece of Heart",
  "Kokiri Forest Freestanding Rupee 1": "Green Rupee",
  "Kakariko Village Child Pot 1": "Small Key (Fire Temple)",
  "Kakariko Village Child Pot 10": "Green Rupee",
  "Fire Temple Chest 2": "Small Key (Fire Temple)"
}}`;
	String spoiler_log = "Settings:\n  Shuffle Freestanding Rupees: False\n\nPlaythrough:\n  Sphere 1\n"
		"    Kokiri Forest Freestanding Rupee 1                      Green Rupee\n"
		"\nLocations:\n  Fire Temple\n"
		"    Fire Temple Chest 2                                     Small Key (Fire Temple)\n"
		"  Kakariko Village\n"
		"    Kakariko Village Child Pot 10                           Green Rupee\n"
		"  Kokiri Forest\n"
		"    Kokiri Forest Chest 3                                   Piece of Heart\n";
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, spoiler, "", null, spoiler_log)!!;
	defer checklist.free();
	List{String} names;
	names.tinit();
	foreach (check : checklist.checks) names.push(check.location_name);
	assert(checklist.checks.len == 3, "checks: %s", names);
	// "Pot 1" isn't "Pot 10", and the Playthrough's rows don't count
	assert(names.contains("Kakariko Village Child Pot 10") && !names.contains("Kakariko Village Child Pot 1"));
	assert(names.contains("Fire Temple Chest 2") && names.contains("Kokiri Forest Chest 3"));
	assert(!names.contains("Kokiri Forest Freestanding Rupee 1") && !names.contains("Kokiri Forest Freestanding Rupee 3"));
	assert(checklist.tracker_max[entry("heart_pieces")] == 2);
	assert(checklist.tracker_max[entry("small_keys_FireTemple")] == 2);

	// no spoiler.txt (or one without a Locations list): every location is a check, as before
	SeedChecklist without_log = seedchecklist::from_spoiler_text(mem, spoiler, "", null, "Settings:\n")!!;
	defer without_log.free();
	assert(without_log.checks.len == 6 && without_log.unlisted_item_names.len == 0);
}
