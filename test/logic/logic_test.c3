// Tests for goggles::logic::logic (src/logic/logic.c3): the eleven Zig tests of src/logic/logic.zig, same cases and
// expectations, then the lookups (maps and compasses, key items, regions, dungeon rules, fountains) the Zig tests
// reach only through other modules. Rule-by-rule parity with Zig: logic_zig_parity_test.c3.
module goggles::tests::logic::logic_test;
import goggles::logic::logic;
import std::io;

fn void the_small_fairy_fountains_need_what_opens_them() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	// child Link out of the forest (the Deku Tree done) reaches Hyrule Field, but its grotto needs bombs
	s.add(Item.SWORD_KOKIRI.id());
	s.add(Item.RANGE_SLING_SHOT.id());
	assert(logic::fountain_fairy_reachable(&s, SACRED_FOREST_MEADOW, CHILD));
	assert(!logic::fountain_fairy_reachable(&s, HYRULE_FIELD, CHILD));
	s.add(Item.BOMB_BAG_SMALL.id());
	s.clear_cache();
	assert(logic::fountain_fairy_reachable(&s, HYRULE_FIELD, CHILD));
	// the oasis: Requiem of Spirit takes child Link there, the Song of Storms fills it
	s.add(Item.MELODY_SPIRIT_REQUIEM.id());
	s.clear_cache();
	assert(!logic::fountain_fairy_reachable(&s, DESERT_COLOSSUS, CHILD));
	s.add(Item.MELODY_STORM_SONG.id());
	s.clear_cache();
	assert(logic::fountain_fairy_reachable(&s, DESERT_COLOSSUS, CHILD));
	assert(logic::fairy_fountain_of("Graveyard")!! == GRAVEYARD);
	assert(@catch(logic::fairy_fountain_of("KokiriForest")) == logic::NO_FAIRY_FOUNTAIN);
}

fn void a_dungeon_with_a_key_ring_or_boss_key_item_needs_them() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	// the Bottom of the Well (index 5): Song of Storms, Lens, bombs, from Hyrule Field as child
	Item[*] well_items = {
		SWORD_KOKIRI, RANGE_SLING_SHOT, OCARINA_FAIRY, MELODY_STORM_SONG, MELODY_ZELDA_LULLABY, GLASS_TRUTH,
		BOMB_BAG_SMALL,
	};
	foreach (item : well_items) s.add(item.id());
	assert(s.is(BOTW_DONE));
	options.key_ring[5] = true;
	s.clear_cache();
	assert(!s.is(BOTW_DONE));
	s.add(Item.KEY_RING_WELL.id());
	assert(s.is(BOTW_DONE));
	// every key dungeon's ring and boss key name a real dungeon folder of key_dungeon_index
	foreach (usz index, dungeon : logic::KEY_DUNGEONS)
	{
		assert(logic::key_dungeon_index(dungeon.folder)!! == index);
		KeyItem ring = logic::key_item_of(dungeon.ring.key())!!;
		assert(ring.dungeon == index && ring.ring);
		assert(dungeon.ring.key().len + "Item_".len <= 25);
	}
}

fn void each_dungeon_waits_for_what_ootrr_and_clawshot_need_somewhere_inside_it() @test
{
	// why: every location of a dungeon follows the whole dungeon, so a missing need let an item land where it can't
	// be reached (0.8.8 logic audit: King Dodongo without bombs, the Well's drained water without Zelda's Lullaby)
	Options options = logic::default_options();
	options.open_forest = OPEN;
	options.open_dmt = true;
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);

	// Dodongo's Cavern: the bracelet opens it, King Dodongo needs a Bomb Bag
	s.add(Item.GAUNTLET_GORON.id());
	assert(!s.is(DODONGO_DONE));
	s.add(Item.BOMB_BAG_SMALL.id());
	s.clear_cache();
	assert(s.is(DODONGO_DONE));

	// Bottom of the Well: Zelda's Lullaby and the Kokiri Sword on top of the Song of Storms, Lens and bombs
	foreach (item : (Item[3]){ OCARINA_FAIRY, MELODY_STORM_SONG, GLASS_TRUTH }) s.add(item.id());
	s.clear_cache();
	assert(!s.is(BOTW_DONE));
	s.add(Item.MELODY_ZELDA_LULLABY.id());
	s.clear_cache();
	assert(!s.is(BOTW_DONE));
	s.add(Item.SWORD_KOKIRI.id());
	s.clear_cache();
	assert(s.is(BOTW_DONE));

	// Forest Temple: adult Link in the meadow (Saria's Song) with the Hookshot and the Bow still needs strength
	Options adult_options = logic::default_options();
	adult_options.start_adult = true;
	State adult = logic::new_state(mem, logic::ITEM_COUNT, &adult_options);
	defer adult.deinit(mem);
	foreach (item : (Item[4]){ HOOKSHOT, RANGE_BOW, OCARINA_FAIRY, MELODY_SARIA_SONG }) adult.add(item.id());
	assert(!adult.is(FOREST_DONE));
	adult.add(Item.GAUNTLET_GORON.id());
	adult.clear_cache();
	assert(adult.is(FOREST_DONE));
}

fn void adult_link_reaches_zoras_river_past_its_boulder_or_by_the_lost_woods_dive() @test
{
	// why: before 0.8.8 adult Link counted as reaching the river, Zora's Domain and the meadow with nothing (0.8.8
	// logic audit against OotrR); the Ice Cavern, Zora's Fountain, the Water Temple and the Forest Temple follow.
	// Also: the meadow past Mido by song.
	Options options = logic::default_options();
	options.start_adult = true;
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	s.add(Item.OCARINA_FAIRY.id());
	s.add(Item.MELODY_ZELDA_LULLABY.id());
	assert(!logic::region_access(&s, ZORA_RIVER, ADULT));
	assert(!s.is(ZD_ADULT));
	s.add(Item.SCALE_SILVER.id());
	s.clear_cache();
	assert(logic::region_access(&s, ZORA_RIVER, ADULT));
	assert(s.is(ZD_ADULT));

	assert(!logic::region_access(&s, SACRED_FOREST_MEADOW, ADULT));
	assert(!logic::special(&s, SONG_MINUET));
	s.add(Item.MELODY_SARIA_SONG.id());
	s.clear_cache();
	assert(logic::region_access(&s, SACRED_FOREST_MEADOW, ADULT));
	assert(logic::special(&s, SONG_MINUET));
}

fn void the_out_of_logic_probes_items_open_a_medallion_bridge_and_ganons_castle() @test
{
	foreach (bridge : (Bridge[3]){ Bridge.MEDALLIONS, Bridge.REWARDS, Bridge.EVERYTHING })
	{
		Options options = logic::default_options();
		options.rainbow_bridge = bridge;
		// only the progression items: the bridge stays shut (the old probe's mistake)
		State progression_only = logic::new_state(mem, logic::ITEM_COUNT, &options);
		defer progression_only.deinit(mem);
		// every item the logic reads, medallions included
		State read_by_logic = logic::new_state(mem, logic::ITEM_COUNT, &options);
		defer read_by_logic.deinit(mem);
		for (usz index = 0; index < logic::ITEM_COUNT; index++)
		{
			ItemId item = (ItemId)index;
			if (logic::is_progression(item)) progression_only.add(item);
			if (logic::is_read_by_logic(item))
			{
				// the token bridges count 100 tokens
				long copies = item == Item.TOKEN_GOLD.id() ? logic::ALL_TOKENS : 1;
				for (long copy = 0; copy < copies; copy++) read_by_logic.add(item);
			}
		}
		assert(!progression_only.is(BRIDGE));
		assert(read_by_logic.is(BRIDGE));
		assert(read_by_logic.is(GANON_DONE));
	}
	assert(logic::is_read_by_logic(Item.MEDAL_LIGHT.id()));
	assert(!logic::is_progression(Item.MEDAL_LIGHT.id()));
}

fn void an_empty_state_cant_win_the_derived_cache_works() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	assert(!s.is(WIN));
	assert(!s.is(DEKU_DONE));
	s.add(Item.SWORD_KOKIRI.id());
	s.add(Item.RANGE_SLING_SHOT.id());
	assert(s.is(DEKU_DONE));
	assert(s.is(HF_CHILD));
}

fn void skip_mask_shop_quest_lends_the_skull_mask_and_the_mask_of_truth() @test
{
	// why: with the quest done the shop's shelf reads only the quest, so the Deku Theater checks and the gossip
	// stones' Mask of Truth must not wait for Zelda's Letter or the Skull Kid; without the setting they still do
	Options options = logic::default_options();
	options.open_forest = OPEN;
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	assert(s.is(HF_CHILD));
	assert(!logic::special(&s, THEATER_SKULL));
	assert(!logic::special(&s, THEATER_TRUTH));
	assert(!logic::mask_shop_lends_mask_of_truth(&s));

	// the vanilla quest: the letter lends the Skull Mask, the Mask of Truth also needs Saria's Song
	s.add(Item.ZELDA_LETTER.id());
	assert(logic::special(&s, THEATER_SKULL));
	assert(!logic::special(&s, THEATER_TRUTH));

	Options skip_options = logic::default_options();
	skip_options.open_forest = OPEN;
	skip_options.skip_mask_quest = true;
	State skip_state = logic::new_state(mem, logic::ITEM_COUNT, &skip_options);
	defer skip_state.deinit(mem);
	assert(logic::special(&skip_state, THEATER_SKULL));
	assert(logic::special(&skip_state, THEATER_TRUTH));
	assert(logic::mask_shop_lends_mask_of_truth(&skip_state));

	// the shop is in the child Market: still out of reach while the forest keeps child Link in
	Options closed_forest_options = logic::default_options();
	closed_forest_options.skip_mask_quest = true;
	State closed_forest_state = logic::new_state(mem, logic::ITEM_COUNT, &closed_forest_options);
	defer closed_forest_state.deinit(mem);
	assert(!logic::special(&closed_forest_state, THEATER_SKULL));
}

fn void the_megaton_hammer_only_breaks_the_scrub_grottos_rocks_as_adult() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	// softlock report: a child-reachable Hammer let a seed hide its only Bomb Bag under the Lost Woods rock
	s.add(Item.SWORD_KOKIRI.id());
	s.add(Item.RANGE_SLING_SHOT.id());
	s.add(Item.HAMMER.id());
	assert(!s.is(ADULT));
	assert(!logic::special(&s, SCRUB_LW_NUTS));
	assert(!logic::special(&s, SCRUB_HF));
	options.start_adult = true;
	s.clear_cache();
	assert(logic::special(&s, SCRUB_LW_NUTS));
	// the Hyrule Field scrub's password: adult reads it, child (with bombs for the rock) buys
	assert(!logic::special(&s, SCRUB_HF));
	s.add(Item.BOMB_BAG_SMALL.id());
	s.clear_cache();
	assert(logic::special(&s, SCRUB_HF));
}

// Items only adult Link can use, and only child Link (for the age tests below).
const Item[*] ADULT_ONLY_ITEMS @local = {
	HOOKSHOT, LONGSHOT, PROGRESSIVE_HOOKSHOT, RANGE_BOW, HAMMER, HEAVY_BOOT, HOVER_BOOT, GAUNTLET_SILVER, GAUNTLET_GOLD,
	ARROW_FIRE, ARROW_LIGHT, SHIELD_MIRROR,
};
const Item[*] CHILD_ONLY_ITEMS @local = { RANGE_SLING_SHOT, BOOMERANG, SWORD_KOKIRI };

fn bool contains_item(Item[] items, Item item) @local
{
	foreach (candidate : items) if (candidate == item) return true;
	return false;
}

<*
 A state with every item (enough copies for every tier and count) except those in `left_out`. The Strength line is
 given as the Goron Bracelet alone when the Gauntlets are left out (child Link wears the bracelet).
*>
fn State state_without(Allocator allocator, Options* options, Item[] left_out) @local
{
	State s = logic::new_state(allocator, logic::ITEM_COUNT, options);
	for (usz index = 0; index < logic::ITEM_COUNT; index++)
	{
		Item item = Item::from_ordinal(index);
		if (contains_item(left_out, item)) continue;
		if (item == PROGRESSIVE_STRENGTH && contains_item(left_out, GAUNTLET_SILVER)) continue;
		usz copies = item == TOKEN_GOLD ? 100 : 3;
		for (usz copy = 0; copy < copies; copy++) s.add_keeping_cache(item.id());
	}
	s.clear_cache();
	return s;
}

fn void child_spots_never_need_an_adult_item_adult_spots_never_a_child_item() @test
{
	Options options = logic::default_options();
	State everything = state_without(mem, &options, {});
	defer everything.deinit(mem);
	State no_adult_items = state_without(mem, &options, &ADULT_ONLY_ITEMS);
	defer no_adult_items.deinit(mem);
	// the adult side starts as adult: going adult otherwise needs the Deku Tree, which needs the child items
	Options adult_start = logic::default_options();
	adult_start.start_adult = true;
	State adult_everything = state_without(mem, &adult_start, {});
	defer adult_everything.deinit(mem);
	State no_child_items = state_without(mem, &adult_start, &CHILD_ONLY_ITEMS);
	defer no_child_items.deinit(mem);

	// every region's grottos and hidden spots, at each age
	for (usz region_index = 0; region_index < logic::REGION_NAMES.len; region_index++)
	{
		Region region = Region::from_ordinal(region_index);
		if (logic::region_extra(&everything, region, CHILD) != logic::region_extra(&no_adult_items, region, CHILD))
		{
			io::printfn("child Link needs an adult item for %s's spots", region.name());
			assert(false);
		}
		if (logic::region_extra(&adult_everything, region, ADULT) != logic::region_extra(&no_child_items, region, ADULT))
		{
			io::printfn("adult Link needs a child item for %s's spots", region.name());
			assert(false);
		}
	}
	// the checks only child Link can get
	Special[*] child_checks = {
		SONG_MALON, SONG_SARIA, SONG_TOMB, FAIRY_HC, FAIRY_ZF, FAIRY_COLOSSUS, HC_CHILD,
		DARUNIA, ZD_CHILD, ROLLING_GORON, LW_TARGET, MARKET_GALLERY, BOWLING, KAK_CHILD,
		LLR_CHILD, FISHING_CHILD, GRAVEYARD_CHILD, SKULL_KID, MEMORY_GAME, MARKET_CHILD, TOKENS10,
		TOKENS50, SHOP_BOMBCHU, SHOP_MARKET, THEATER_SKULL, THEATER_TRUTH, SCRUB_DMC, RUTOS_LETTER,
		LAB_DIVE, FROGS,
	};
	foreach (key : child_checks)
	{
		if (logic::special(&everything, key) != logic::special(&no_adult_items, key))
		{
			io::printfn("the child-only check %s needs an adult item", key.name());
			assert(false);
		}
	}
	// the checks only adult Link can get (not the Light Arrows: they need the Spirit Temple, whose child half needs
	// the Boomerang)
	Special[*] adult_checks = {
		SONG_WINDMILL, SONG_BOLERO, FAIRY_DMC, FAIRY_OGC, KAK_GALLERY, GERUDO_CARD, BIGGORON, BIG_POES,
		FISHING_ADULT, GRAVEYARD_ADULT, KAK_ADULT_HOOK, HBA, FIRE_ARROWS, SHOP_KAKARIKO,
	};
	foreach (key : adult_checks)
	{
		if (logic::special(&adult_everything, key) != logic::special(&no_child_items, key))
		{
			io::printfn("the adult-only check %s needs a child item", key.name());
			assert(false);
		}
	}
}

fn void child_links_strength_and_bombs_need_the_goron_bracelet_not_the_gauntlets() @test
{
	// bag bombs lifted (the bomb patch off): they need the bracelet
	Options options = logic::default_options();
	options.bag_bombs_no_bracelet = false;
	// everything, but the strength line only as the adult Gauntlets (found first with Progressive Items off)
	State gauntlets_only = state_without(mem, &options, (Item[2]){ GAUNTLET_GORON, PROGRESSIVE_STRENGTH }[..]);
	defer gauntlets_only.deinit(mem);
	assert(logic::str1(&gauntlets_only) && !logic::child_str1(&gauntlets_only));
	assert(logic::bombs(&gauntlets_only) && !logic::child_bombs(&gauntlets_only));
	// child spots that need bombs: not with the Gauntlets alone
	assert(!logic::region_extra(&gauntlets_only, LOST_WOOD, CHILD));
	assert(logic::region_extra(&gauntlets_only, LOST_WOOD, ADULT));
	assert(!logic::special(&gauntlets_only, ROLLING_GORON));
	assert(!logic::eval_derived(&gauntlets_only, DODONGO_DONE));
	// the bracelet, or a progressive copy (the first is the bracelet), is enough
	gauntlets_only.add(Item.PROGRESSIVE_STRENGTH.id());
	gauntlets_only.clear_cache();
	assert(logic::child_str1(&gauntlets_only) && logic::child_bombs(&gauntlets_only));
	assert(logic::region_extra(&gauntlets_only, LOST_WOOD, CHILD));
}

fn void progressive_copies_count_as_the_lines_first_tiers() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	assert(!logic::hookshot(&s));
	s.add(Item.PROGRESSIVE_HOOKSHOT.id());
	assert(logic::hookshot(&s) && !logic::longshot(&s));
	s.add(Item.PROGRESSIVE_HOOKSHOT.id());
	assert(logic::longshot(&s));
	// an unshuffled tier counts with the copies
	s.add(Item.GAUNTLET_GORON.id());
	s.add(Item.PROGRESSIVE_STRENGTH.id());
	assert(logic::str1(&s) && logic::str2(&s) && !logic::str3(&s));
	s.add(Item.PROGRESSIVE_STRENGTH.id());
	assert(logic::str3(&s));
	s.add(Item.PROGRESSIVE_WALLET.id());
	assert(logic::adult_wallet(&s) && !logic::giant_wallet(&s));
}

// ------------------------------------------------------------------------------------- beyond the Zig tests

fn void maps_and_compasses_have_their_items_and_folders() @test
{
	MapItem forest_map = logic::map_item_of("Map_Forest")!!;
	assert(forest_map.dungeon == 3 && !forest_map.compass);
	MapItem ice_compass = logic::map_item_of("Compass_Ice")!!;
	assert(ice_compass.dungeon == 9 && ice_compass.compass);
	assert(@catch(logic::map_item_of("Map_")) == logic::NOT_A_MAP_ITEM);
	assert(@catch(logic::map_item_of("Map_ForestTemple")) == logic::NOT_A_MAP_ITEM);
	assert(@catch(logic::map_item_of("Hookshot")) == logic::NOT_A_MAP_ITEM);
	foreach (usz index, dungeon : logic::MAP_DUNGEONS)
	{
		assert(logic::map_dungeon_index(dungeon.folder)!! == index);
		foreach (compass : (bool[2]){ false, true })
		{
			String key = logic::map_item_key(mem, index, compass);
			defer free(key);
			MapItem item = logic::map_item_of(key)!!;
			assert(item.dungeon == index && item.compass == compass);
			// the actor ("Item_" + key) within the game's 25 characters
			assert(key.len + "Item_".len <= 25);
		}
	}
	String dodongo_compass = logic::map_item_key(mem, 1, true);
	defer free(dodongo_compass);
	assert(dodongo_compass == "Compass_Dodongo");
	assert(@catch(logic::map_dungeon_index("GerudoTrainingGround")) == logic::NOT_A_MAP_DUNGEON);
}

fn void boss_keys_and_rings_name_their_dungeon() @test
{
	KeyItem forest_boss = logic::key_item_of("BossKey_ForestTemple")!!;
	assert(forest_boss.dungeon == 0 && !forest_boss.ring);
	KeyItem ganon_ring = logic::key_item_of("KeyRing_Ganon")!!;
	assert(ganon_ring.dungeon == 7 && ganon_ring.ring);
	assert(@catch(logic::key_item_of("BossKey_Ganon")) == logic::NOT_A_KEY_ITEM);
	assert(@catch(logic::key_dungeon_index("IceCavern")) == logic::NOT_A_KEY_DUNGEON);
	char[8] expected_keys = { 5, 8, 6, 5, 5, 3, 9, 2 };
	foreach (usz index, dungeon : logic::KEY_DUNGEONS)
	{
		assert(dungeon.keys == expected_keys[index]);
		assert(dungeon.has_boss_key == (index < 5));
	}
}

fn void regions_dungeons_and_forest_lookups() @test
{
	assert(logic::region_by_name("HountedWasteland")!! == HOUNTED_WASTELAND);
	assert(logic::region_by_name("DesertColossus")!! == DESERT_COLOSSUS);
	assert(@catch(logic::region_by_name("HauntedWasteland")) == logic::UNKNOWN_REGION);
	assert(@catch(logic::region_by_name("")) == logic::UNKNOWN_REGION);
	assert(logic::dungeon_rule("GanonCastle")!! == GANON_DONE);
	assert(logic::dungeon_rule("InsideGanonCastle")!! == GANON_DONE);
	assert(logic::dungeon_rule("IceCavern")!! == ICE_DONE);
	assert(@catch(logic::dungeon_rule("KokiriForest")) == logic::NO_DUNGEON_RULE);
	assert(logic::is_forest_region("LostWood"));
	assert(!logic::is_forest_region("InsideTheDekuTree"));
	assert(Item.MELODY_ZELDA_LULLABY.key() == "Melody_ZeldaLullaby");
	assert(logic::ITEM_COUNT == 74);
	assert(logic::DERIVED_COUNT == 38);
	assert(logic::ALL_TOKENS == 100);
}

fn void default_options_are_zigs_options_literal() @test
{
	Options o = logic::default_options();
	assert(o.bag_bombs_no_bracelet && o.saria_song_ocarina);
	assert(o.open_forest == OpenForest.CLOSED && o.rainbow_bridge == Bridge.VANILLA);
	assert(o.bridge_medallions == 6 && o.bridge_tokens == 100);
	assert(!o.open_zora && !o.open_door && !o.dodongo_bag_bombs && !o.shuffle_ocarinas && !o.open_dmt);
	assert(!o.skip_child_zelda && !o.skip_ganon_trials && !o.map_items && !o.skip_epona_race && !o.skip_mask_quest);
	assert(!o.start_adult && !o.child_only);
	foreach (b : o.key_ring) assert(!b);
	foreach (b : o.boss_key_item) assert(!b);
}

fn void counts_clone_and_ids_outside_the_table() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, 4, &options);
	defer s.deinit(mem);
	// an id past the table is ignored and counts zero
	s.add(Item.HOOKSHOT.id());
	assert(s.count(Item.HOOKSHOT.id()) == 0);
	s.add(Item.BOMB_BAG_SMALL.id());
	s.add(Item.BOMB_BAG_SMALL.id());
	assert(s.count(Item.BOMB_BAG_SMALL.id()) == 2);
	assert(s.has_count(BOMB_BAG_SMALL, 2) && !s.has_count(BOMB_BAG_SMALL, 3));
	State copy = s.clone(mem);
	defer copy.deinit(mem);
	copy.add(Item.SWORD_KOKIRI.id());
	assert(copy.count(Item.SWORD_KOKIRI.id()) == 1 && s.count(Item.SWORD_KOKIRI.id()) == 0);
	assert(copy.options == s.options);
	assert(!logic::is_progression(9999) && !logic::is_read_by_logic(9999));
}

<*
 Swimming Requires Bronze Scale (new in 0.9.0): off, Link always swims and the first scale copy dives as the Silver
 Scale; on, the first copy is the Bronze Scale (swimming), the dives come one copy later, and the water regions'
 checks wait for it.
*>
fn void swimming_requires_bronze_scale_only_with_its_setting() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	assert(logic::swim(&s) && !logic::scale(&s));
	s.add(Item.PROGRESSIVE_SCALE.id());
	s.clear_cache();
	assert(logic::scale(&s) && !logic::golden_scale(&s));

	Options bronze_options = logic::default_options();
	bronze_options.swimming_requires_bronze_scale = true;
	State bronze = logic::new_state(mem, logic::ITEM_COUNT, &bronze_options);
	defer bronze.deinit(mem);
	assert(!logic::swim(&bronze) && !logic::scale(&bronze));
	assert(logic::region_needs_swim(ZORA_DOMAIN) && logic::region_needs_swim(HYRULE_CASTLE));
	assert(!logic::region_needs_swim(DEATH_MOUNTAIN_TRAIL) && !logic::region_needs_swim(GORON_CITY));
	assert(!logic::region_extra(&bronze, ZORA_DOMAIN, CHILD));
	// a Silver Scale on its own doesn't count: the game checks the Bronze Scale's flag
	bronze.add(Item.SCALE_SILVER.id());
	bronze.clear_cache();
	assert(!logic::swim(&bronze));
	bronze.add(Item.PROGRESSIVE_SCALE.id());
	bronze.clear_cache();
	assert(logic::swim(&bronze));
	bronze.counts[Item.SCALE_SILVER.id()] = 0;
	bronze.clear_cache();
	assert(logic::swim(&bronze) && !logic::scale(&bronze));
	bronze.add(Item.PROGRESSIVE_SCALE.id());
	bronze.clear_cache();
	assert(logic::scale(&bronze) && !logic::golden_scale(&bronze));
	bronze.add(Item.PROGRESSIVE_SCALE.id());
	bronze.clear_cache();
	assert(logic::golden_scale(&bronze));
}

<*
 Climbing Requires the Ladder (new in 0.9.0): off, Link always climbs; on, the climbing dungeons, the regions with
 ladders and vines, the Wasteland's gate and the Gerudo card wait for the Ladder, a progression item.
*>
fn void climbing_requires_ladder_only_with_its_setting() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	assert(logic::climb(&s));
	assert(logic::is_progression(Item.LADDER.id()) && logic::is_read_by_logic(Item.LADDER.id()));
	assert(Item.LADDER.key() == "Ladder" && logic::ITEM_KEYS[logic::ITEM_COUNT - 1] == "Ladder");
	// the medallions keep their places, and stay outside the progression items
	assert(!logic::is_progression(Item.MEDAL_LIGHT.id()));

	Options ladder_options = logic::default_options();
	ladder_options.climbing_requires_ladder = true;
	State ladder = logic::new_state(mem, logic::ITEM_COUNT, &ladder_options);
	defer ladder.deinit(mem);
	assert(!logic::climb(&ladder));
	assert(logic::region_needs_climb(KAKARIKO_VILLAGE) && logic::region_needs_climb(GERUDO_FORTRESS));
	assert(!logic::region_needs_climb(HYRULE_FIELD) && !logic::region_needs_climb(DEATH_MOUNTAIN_TRAIL));
	assert(!logic::region_extra(&ladder, KAKARIKO_VILLAGE, ADULT));
	assert(!logic::check(&ladder, logic::plain_rule(DEKU_SLINGSHOT_CHEST)));
	ladder.add(Item.SWORD_KOKIRI.id());
	ladder.clear_cache();
	assert(!logic::check(&ladder, logic::plain_rule(DEKU_SLINGSHOT_CHEST)));
	ladder.add(Item.LADDER.id());
	ladder.clear_cache();
	assert(logic::climb(&ladder) && logic::check(&ladder, logic::plain_rule(DEKU_SLINGSHOT_CHEST)));
}

<* Everything the logic reads (3 copies, 100 tokens) except `left_out`, with `options`. *>
fn State everything_but(Options* options, Item[] left_out) @local
{
	State s = logic::new_state(mem, logic::ITEM_COUNT, options);
	for (usz index = 0; index < logic::ITEM_COUNT; index++)
	{
		bool skipped = false;
		foreach (item : left_out) if (item.id() == (ItemId)index) skipped = true;
		if (skipped) continue;
		usz copies = index == Item.TOKEN_GOLD.id() ? 100 : 3;
		for (usz copy = 0; copy < copies; copy++) s.add_keeping_cache((ItemId)index);
	}
	s.clear_cache();
	return s;
}

<*
 Logic version 0.9.2's dungeon needs (the in-game requirement list, checked on 250 seeds): Dodongo's Cavern and the
 Spirit Temple need the Slingshot, the Gerudo Training Ground the Longshot, and the Deku Tree's Slingshot chest (whose
 room can't be left without it) the Slingshot. Off (Zig's Options{}, a seed of an older logic version), they are as
 before.
*>
fn void logic_0_9_2_dungeon_needs_only_with_their_option() @test
{
	Options old_options = logic::default_options();
	assert(!old_options.dungeon_needs_0_9_2);
	// (an open forest and Door of Time: the Deku Tree itself needs the Slingshot in both, which would hide the rest)
	old_options.open_forest = OPEN;
	old_options.open_door = true;
	Options new_options = old_options;
	new_options.dungeon_needs_0_9_2 = true;

	Item[*] no_slingshot = { RANGE_SLING_SHOT };
	State old_state = everything_but(&old_options, &no_slingshot);
	defer old_state.deinit(mem);
	State new_state = everything_but(&new_options, &no_slingshot);
	defer new_state.deinit(mem);
	assert(logic::eval_derived(&old_state, DODONGO_DONE) && logic::eval_derived(&old_state, SPIRIT_DONE));
	assert(logic::check(&old_state, logic::plain_rule(DEKU_SLINGSHOT_CHEST)));
	assert(!logic::eval_derived(&new_state, DODONGO_DONE) && !logic::eval_derived(&new_state, SPIRIT_DONE));
	assert(!logic::check(&new_state, logic::plain_rule(DEKU_SLINGSHOT_CHEST)));
	new_state.add(Item.RANGE_SLING_SHOT.id());
	assert(logic::eval_derived(&new_state, DODONGO_DONE) && logic::eval_derived(&new_state, SPIRIT_DONE));
	assert(logic::check(&new_state, logic::plain_rule(DEKU_SLINGSHOT_CHEST)));

	// one hookshot copy: enough for the old Training Ground, not the new one
	Item[*] no_hookshots = { PROGRESSIVE_HOOKSHOT, HOOKSHOT, LONGSHOT };
	State old_gtg = everything_but(&old_options, &no_hookshots);
	defer old_gtg.deinit(mem);
	State new_gtg = everything_but(&new_options, &no_hookshots);
	defer new_gtg.deinit(mem);
	old_gtg.add(Item.PROGRESSIVE_HOOKSHOT.id());
	new_gtg.add(Item.PROGRESSIVE_HOOKSHOT.id());
	assert(logic::eval_derived(&old_gtg, GTG_DONE));
	assert(!logic::eval_derived(&new_gtg, GTG_DONE));
	new_gtg.add(Item.PROGRESSIVE_HOOKSHOT.id());
	assert(logic::eval_derived(&new_gtg, GTG_DONE));
}

fn void a_shuffled_grass_bush_needs_something_that_cuts_it() @test
{
	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	// adult Link always has his sword; child Link needs the Kokiri Sword or bombs (sticks and the Boomerang don't count)
	assert(logic::can_cut_grass_at(&s, ADULT));
	assert(!logic::can_cut_grass_at(&s, CHILD));
	LocationRule kokiri_forest_grass = logic::overworld_rule({
		.region = KOKIRI_FOREST, .child = true, .kf_free = true, .needs_grass_cutter = true,
	});
	LocationRule kokiri_forest_spot = logic::overworld_rule({ .region = KOKIRI_FOREST, .child = true, .kf_free = true });
	assert(logic::check(&s, kokiri_forest_spot));
	assert(!logic::check(&s, kokiri_forest_grass));
	s.add(Item.BOOMERANG.id());
	s.clear_cache();
	assert(!logic::can_cut_grass_at(&s, CHILD));
	assert(!logic::check(&s, kokiri_forest_grass));
	s.add(Item.SWORD_KOKIRI.id());
	s.clear_cache();
	assert(logic::can_cut_grass_at(&s, CHILD));
	assert(logic::check(&s, kokiri_forest_grass));
	// a dungeon's bush: the whole dungeon, then a cutter (Kokiri Sword here)
	assert(logic::check(&s, logic::dungeon_grass_rule(DEKU_DONE)) == logic::check(&s, logic::dungeon_location_rule(DEKU_DONE, NONE)));
}
