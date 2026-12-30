// Tests for goggles::generator::fill (src/generator/fill.c3).
//
// The first eight tests are the Zig module's own (src/generator/fill.zig, release 0.8.9). The last one runs the whole
// fill on the real game for a few seeds and compares it with a throwaway Zig program built from the frozen sources
// (fill_dump.zig in the thread's notes): the plan (pool, shuffled spots, fixed and forced items, prices, wallets,
// exclusions, restrictions, barren dungeons, starting inventory), every attempt, every placement, the spoiler's "This
// seed", "Playthrough" and "Locations" sections and the per-item queries later steps make (grantable, sold once, Gold
// Skulltula refuses, child only, owned-once actor, native drop, progressive line). The output of each seed is pinned by
// its length and FNV-1a. That test returns early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::fill_test;
import goggles::generator::fill;
import goggles::game::world, goggles::game::event_locations;
import goggles::logic::logic;
import goggles::tests::zig_release_text;
import goggles::settings::settings, goggles::settings::table, goggles::settings::randomize;
import goggles::core::progress, goggles::core::rng, goggles::core::seedinfo, goggles::core::fs;
import goggles::version;
import std::io, std::collections::list, std::sort;

<* The Zig reference's placement_version: the seeds compared here are the Zig program's, made with it (the
 release's own logic_version is newer since 0.9.0 changed the placements). *>
const String ZIG_LOGIC_VERSION @local = "0.8.8";

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------- the Zig module's tests

fn void the_weird_egg_leaves_the_seed_with_skip_child_zelda_only() @test
{
	Settings st = settings::defaults();
	st.set(SKIP_CHILD_ZELDA, settings::boolean_value(false));
	assert(fill::replacement_for_useless_item(&st, "WeirdEgg").ptr == null);
	st.set(SKIP_CHILD_ZELDA, settings::boolean_value(true));
	assert(fill::replacement_for_useless_item(&st, "WeirdEgg") == fill::SKIP_ZELDA_EGG_JUNK);
	// other items keep their place
	assert(fill::replacement_for_useless_item(&st, "Hookshot").ptr == null);
}

fn void child_copies_of_the_craters_shared_spots_and_the_valleys_far_bank_dont_count() @test
{
	@pool()
	{
		ItemTable items;
		items.init(tmem);
		ItemId rupee = items.intern("Rupee_Green");
		Location crater_rupee = { .id = "stage:DeathMountainCrater:6794008535785537922", .name = "Death Mountain Crater Freestanding Rupee 7",
			.region = "DeathMountainCrater", .kind = RUPEE, .category = RUPEE, .ages = { true, true }, .vanilla = rupee,
			.vanilla_actor = "Obj_Rupee_Green", .pos = { 5.7, 117.6, 6.2 } };
		OverworldLocation crater_rupee_rule = fill::location_rule_for(&crater_rupee, &items).overworld;
		assert(!crater_rupee_rule.child && crater_rupee_rule.adult);
		// a Gold Skulltula only the child crater map has stays child Link's
		Location crater_skulltula = { .id = "stage:DeathMountainCrater:1", .name = "Death Mountain Crater Gold Skulltula 1",
			.region = "DeathMountainCrater", .kind = GS, .category = GS, .ages = { .child = true }, .vanilla = rupee,
			.vanilla_actor = "Obj_Token_Gold", .pos = { -2.9, 128.2, 48.7 } };
		assert(fill::location_rule_for(&crater_skulltula, &items).overworld.child);
		// the valley: the far bank's chest is adult Link's, the crate ledge's both ages'
		Location far_bank_chest = { .id = "stage:GerudoValley:17750686910716887133", .name = "Gerudo Valley Chest 1",
			.region = "GerudoValley", .kind = CHEST, .category = CHEST, .ages = { true, true }, .vanilla = rupee,
			.vanilla_actor = "TBox_Rupee_Green", .pos = { -47.3, 84.0, -46.0 } };
		assert(!fill::location_rule_for(&far_bank_chest, &items).overworld.child);
		Location ledge_chest = { .id = "stage:GerudoValley:15856256242099990922", .name = "Gerudo Valley Chest 3",
			.region = "GerudoValley", .kind = CHEST, .category = CHEST, .ages = { true, true }, .vanilla = rupee,
			.vanilla_actor = "Obj_Heart_Piece", .pos = { -9.5, 90.5, 35.0 } };
		assert(fill::location_rule_for(&ledge_chest, &items).overworld.child);
		// the boulder chest needs adult tools
		Location boulder_chest = { .id = fill::GV_SILVER_BOULDER_CHEST_ID, .name = "Gerudo Valley Chest 4",
			.region = "GerudoValley", .kind = CHEST, .category = CHEST, .ages = { true, true }, .vanilla = rupee,
			.vanilla_actor = "Item_ScrubBusinessSeed", .pos = { 31.2, -22.6, 37.0 } };
		assert(fill::location_rule_for(&boulder_chest, &items).kind == GV_SILVER_BOULDER_CHEST);
	};
}

fn void grottos_hand_chests_unreachable_pots_and_one_chest_shown_by_two_map_spots() @test
{
	@pool()
	{
		ItemTable items;
		items.init(tmem);
		ItemId rupee = items.intern("Rupee_Green");
		// a storms grotto spot needs the Song of Storms, the valley's invisible chest also the Lens
		Location grotto_rupee = { .id = "stage:DeathMountainTrail:12472730518306029279", .name = "Death Mountain Trail Freestanding Rupee 1",
			.region = "DeathMountainTrail", .kind = RUPEE, .category = RUPEE, .ages = { true, true }, .vanilla = rupee,
			.vanilla_actor = "Obj_Rupee_Blue" };
		LocationRule grotto_rule = fill::location_rule_for(&grotto_rupee, &items);
		assert(grotto_rule.overworld.in_storms_grotto && !grotto_rule.overworld.needs_lens);
		Options grotto_options = logic::default_options();
		grotto_options.start_adult = true;
		State grotto_state = logic::new_state(tmem, logic::ITEM_COUNT, &grotto_options);
		grotto_state.add(Item.BOMB_BAG_SMALL.id());
		assert(!logic::check(&grotto_state, grotto_rule));
		grotto_state.add(Item.OCARINA_FAIRY.id());
		grotto_state.add(Item.MELODY_STORM_SONG.id());
		grotto_state.clear_cache();
		assert(logic::check(&grotto_state, grotto_rule));
		Location invisible_chest = { .id = "stage:GerudoValley:18413589940135955604", .name = "Gerudo Valley Chest 2",
			.region = "GerudoValley", .kind = CHEST, .category = CHEST, .ages = { .adult = true }, .vanilla = rupee,
			.vanilla_actor = "Obj_Rupee_Purple" };
		OverworldLocation invisible_rule = fill::location_rule_for(&invisible_chest, &items).overworld;
		assert(invisible_rule.in_storms_grotto && invisible_rule.needs_lens);

		// the Colossus hand chests follow the Spirit Temple
		Location hand_chest = { .id = fill::COLOSSUS_HAND_CHEST_IDS[0], .name = "Desert Colossus Chest 1",
			.region = "DesertColossus", .kind = CHEST, .category = CHEST, .ages = { true, true }, .vanilla = rupee,
			.vanilla_actor = "Obj_Rupee_Green" };
		assert(fill::location_rule_for(&hand_chest, &items).dungeon.done == SPIRIT_DONE);
		// the pots nobody can collect are never checks
		assert(world::is_unreachable_spot(14131098108744088630));
		assert(!world::is_unreachable_spot(11141668837643914565));

		// the copies world.SAME_CHESTS joins are different spots, and the castle map is child Link's only
		foreach (pair : world::SAME_CHESTS)
		{
			assert(pair.copy_hash != pair.original_hash);
			assert(!pair.ages.child && pair.ages.adult);
		}
		Ages castle_ages = world::overworld_folder_ages("HyruleCastle")!!;
		assert(castle_ages.child && !castle_ages.adult);
		assert(!@ok(world::overworld_folder_ages("KakarikoVillage")));
	};
}

fn void dampes_tour_piece_of_heart_follows_dig_spots_or_npc_rewards() @test
{
	Location tour = { .id = "event:Npc_Hylia_Dampe_001:Event628", .name = event_locations::DAMPE_TOUR_LOCATION,
		.kind = EVENT, .category = NPC, .ages = { .child = true }, .vanilla = 0, .vanilla_actor = "Obj_Heart_Piece",
		.has_rule_key = true, .rule_key = GRAVEYARD_CHILD };
	Location other_npc = tour;
	other_npc.name = "LW Skull Kid";
	Location dig_spot = tour;
	dig_spot.name = "Graveyard Dampe Dig Spot A";
	dig_spot.category = DIG;

	Settings st = settings::defaults();
	// dig spots off: the tour follows Shuffle NPC Rewards, the dig spots stay
	st.set(SHUFFLE_DAMPE_DIG_SPOTS, settings::boolean_value(false));
	st.set(SHUFFLE_NPC, settings::boolean_value(true));
	assert(fill::category_shuffled(&st, &tour));
	assert(!fill::category_shuffled(&st, &dig_spot));
	// dig spots on: every spot of the tour, the Piece of Heart's too, even with NPC rewards off
	st.set(SHUFFLE_DAMPE_DIG_SPOTS, settings::boolean_value(true));
	st.set(SHUFFLE_NPC, settings::boolean_value(false));
	assert(fill::category_shuffled(&st, &tour));
	assert(fill::category_shuffled(&st, &dig_spot));
	assert(!fill::category_shuffled(&st, &other_npc));
	// both off: the tour keeps its Piece of Heart
	st.set(SHUFFLE_DAMPE_DIG_SPOTS, settings::boolean_value(false));
	assert(!fill::category_shuffled(&st, &tour));
}

fn void a_dungeons_own_map_compass_or_key_never_leaves_its_dungeon() @test
{
	Location dampe_tour = { .id = "test_dampe", .name = "Graveyard Dampe Gravedigging Tour", .kind = EVENT,
		.category = EVENT, .ages = { .child = true }, .vanilla = 0, .vanilla_actor = "Obj_Heart_Piece" };
	Location forest_chest = { .id = "test_forest_chest", .name = "Forest Temple Chest", .region = "ForestTemple",
		.dungeon = "ForestTemple", .kind = CHEST, .category = CHEST, .ages = { .adult = true }, .vanilla = 0,
		.vanilla_actor = "Obj_TBox_A_01" };
	assert(!fill::own_dungeon_item_fits_location(&dampe_tour, "Dungeon_Compass@ForestTemple"));
	assert(!fill::own_dungeon_item_fits_location(&dampe_tour, "Dungeon_Map@ForestTemple"));
	assert(!fill::own_dungeon_item_fits_location(&dampe_tour, "Dungeon_SmallKey@ForestTemple"));
	assert(fill::own_dungeon_item_fits_location(&forest_chest, "Dungeon_Compass@ForestTemple"));
	assert(!fill::own_dungeon_item_fits_location(&forest_chest, "Dungeon_Compass@FireTemple"));
	// an item of no dungeon goes anywhere
	assert(fill::own_dungeon_item_fits_location(&dampe_tour, "Hookshot"));
}

fn void own_dungeon_keeps_small_keys_in_place_but_moves_boss_keys_maps_and_compasses() @test
{
	assert(!fill::own_dungeon_mode_shuffles(SMALL_KEYS));
	assert(fill::own_dungeon_mode_shuffles(BOSS_KEYS));
	assert(fill::own_dungeon_mode_shuffles(MAPS_COMPASSES));
	// the choice stays in the list, so settings strings made with it still load
	Settings st = settings::defaults();
	st.set(SettingKey.SMALL_KEYS, settings::choice_value("own"));
	assert(st.is(SettingKey.SMALL_KEYS, "own"));
}

fn void dampes_dig_spots_take_no_dungeon_items_and_no_progressive_items_pots_are_ground_spots() @test
{
	Location dig_spot = { .id = "dig:Soil_A", .name = "Graveyard Dampe Dig Spot A", .kind = EVENT, .category = DIG,
		.ages = { .child = true }, .vanilla = 0, .vanilla_actor = "Obj_Rupee_Blue", .has_rule_key = true,
		.rule_key = GRAVEYARD_CHILD };
	String[4] own_items = { "Dungeon_Compass@ForestTemple", "Dungeon_Map@WaterTemple", "Dungeon_SmallKey@ShadowTemple",
		"Dungeon_BossKey@FireTemple" };
	foreach (own_item : own_items) assert(!fill::own_dungeon_item_fits_location(&dig_spot, own_item));
	assert(fill::own_dungeon_item_fits_location(&dig_spot, "Hookshot"));
	Settings st = settings::defaults();
	assert(!fill::can_give_progressive(&st, &dig_spot));
	assert(!fill::is_ground_spot(&dig_spot));

	Location dungeon_pot = { .id = "stage:DodongoCavern:1876671093443800633", .name = "Dodongo's Cavern Pot 1 (room 2)",
		.region = "DodongoCavern", .dungeon = "DodongoCavern", .kind = POT, .category = POT, .ages = { .child = true },
		.vanilla = 0, .vanilla_actor = "Rupee_Green", .has_room = true, .room = 2 };
	assert(fill::is_ground_spot(&dungeon_pot));
	assert(fill::can_give_progressive(&st, &dungeon_pot));
	// a pot's own dungeon's small key may drop from it; its map, compass and boss key only come from chests
	assert(fill::own_dungeon_item_fits_location(&dungeon_pot, "Dungeon_SmallKey@DodongoCavern"));
	assert(!fill::own_dungeon_item_fits_location(&dungeon_pot, "Dungeon_Map@DodongoCavern"));
	assert(!fill::own_dungeon_item_fits_location(&dungeon_pot, "Dungeon_SmallKey@ForestTemple"));
}

fn void magic_arrows_are_the_items_that_wait_for_the_bow() @test
{
	String[3] arrows = { "Arrow_Fire", "Arrow_Ice", "Arrow_Light" };
	foreach (arrow : arrows)
	{
		bool listed = false;
		foreach (name : fill::MAGIC_ARROWS) if (name == arrow) listed = true;
		assert(listed, "%s is a magic arrow", arrow);
	}
	foreach (name : fill::MAGIC_ARROWS) assert(name != "Range_Bow");
}

fn void logic_version_at_least_reads_the_seed_keys_version() @test
{
	assert(fill::logic_version_at_least("0.9.2|ABC|eJx", 0, 9, 2));
	assert(fill::logic_version_at_least("0.10.0|ABC|eJx", 0, 9, 2));
	assert(fill::logic_version_at_least("1.0.0|ABC|eJx", 0, 9, 2));
	assert(!fill::logic_version_at_least("0.9.0|ABC|eJx", 0, 9, 2));
	assert(!fill::logic_version_at_least("0.8.8|ABC|eJx", 0, 9, 2));
	// a key without a readable version: this release's
	assert(fill::logic_version_at_least("", 0, 9, 2));
	assert(fill::logic_version_at_least("seed|x", 0, 9, 2));
}

<*
 Closed Kokiri Forest (logic version 0.9.2 on): the Kokiri Sword and the Slingshot only go to spots in the forest or
 the Lost Woods that child Link reaches with nothing, never the Deku Tree's Slingshot chest (its room can't be left
 without the Slingshot). A seed of an older logic version keeps the old Slingshot rule, which allowed that chest.
*>
fn void a_closed_forest_keeps_the_kokiri_sword_and_slingshot_on_its_no_item_spots() @test
{
	if (!fs::exists(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator arena_state;
	arena_state.init(mem, 1024 * 1024);
	defer arena_state.free();
	Allocator a = &arena_state;

	Settings st = settings::defaults();
	st.set(OPEN_FOREST, settings::choice_value("closed"));
	st.set(STARTING_AGE, settings::choice_value("child"));
	st.set(SHUFFLE_KOKIRI_SWORD, settings::boolean_value(true));
	Plan* plan = fill::plan_init(a, game_world, &st, "0.9.2|FOREST|test")!!;
	assert(plan.options.dungeon_needs_0_9_2);
	ItemId sword = Item.SWORD_KOKIRI.id();
	ItemId slingshot = Item.RANGE_SLING_SHOT.id();
	State start = logic::new_state(a, (usz)game_world.items.count(), &plan.options);
	foreach (item : plan.start_inventory) start.add_keeping_cache(item);
	start.clear_cache();
	usz spots = 0;
	foreach (index : plan.shuffled)
	{
		Location* loc = plan.location(index);
		bool sword_allowed = plan.allowed(index, sword)!!;
		assert(sword_allowed == plan.allowed(index, slingshot)!!, "%s", loc.name);
		if (fill::is_deku_slingshot_chest(loc, &game_world.items)) assert(!sword_allowed);
		if (!sword_allowed) continue;
		spots++;
		assert(!loc.has_dungeon() && logic::is_forest_region(loc.region) && loc.kind != Kind.SHOP, "%s", loc.name);
		assert(plan.reachable(index, &start), "%s", loc.name);
	}
	assert(spots >= 2, "%d no-item forest spots", spots);

	Plan* old_plan = fill::plan_init(a, game_world, &st, "0.9.0|FOREST|test")!!;
	assert(!old_plan.options.dungeon_needs_0_9_2);
	bool chest_takes_slingshot = false;
	foreach (index : old_plan.shuffled)
	{
		if (!fill::is_deku_slingshot_chest(old_plan.location(index), &game_world.items)) continue;
		chest_takes_slingshot = old_plan.allowed(index, slingshot)!!;
	}
	assert(chest_takes_slingshot);
}

<*
 A start item takes one copy out of the seed (logic version 0.9.2 on): from the pool when it has one, else from its
 unshuffled spot. A start Goron Bracelet with NPC rewards unshuffled (Darunia's Joy keeps a Progressive Strength) used to
 clear Darunia's copy as well, so the seed had no Golden Gauntlets and Ganon's Castle was out of reach. An older seed
 keeps the old way.
*>
fn void a_start_item_takes_one_copy_out_of_the_seed() @test
{
	if (!fs::exists(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator arena_state;
	arena_state.init(mem, 1024 * 1024);
	defer arena_state.free();
	Allocator a = &arena_state;

	Settings st = settings::defaults();
	st.set(SHUFFLE_NPC, settings::boolean_value(false));
	String[1] start_items = { "Gauntlet_Goron" };
	st.set(STARTING_INVENTORY, settings::list_value(&start_items));
	ItemId strength = Item.PROGRESSIVE_STRENGTH.id();

	Plan* plan = fill::plan_init(a, game_world, &st, "0.9.2|START|test")!!;
	usz copies = 0;
	foreach (item : plan.pool) if (item == strength) copies++;
	foreach (item : plan.fixed) if (item == strength) copies++;
	foreach (item : plan.start_inventory) if (item == strength) copies++;
	assert(copies == 3, "%d copies of Progressive Strength", copies);

	Plan* old_plan = fill::plan_init(a, game_world, &st, "0.9.0|START|test")!!;
	usz old_fixed = 0;
	foreach (item : old_plan.fixed) if (item == strength) old_fixed++;
	assert(old_fixed == 0, "%d unshuffled copies", old_fixed);
}

<*
 Closed Forest with Swimming Requires Bronze Scale and nothing in the forest shuffled but chests and pots: the Bronze
 Scale (the scale line's first tier) has to be found in the forest's free chests. A chest gives the line's stand-in
 item, which hands over the next tier, so that works (logic version 0.9.2 on); the older rule kept a three-tier copy out
 of such chests and no seed could be made (250-seed check, DCHK0041).
*>
fn void a_closed_forest_finds_the_bronze_scale_in_a_chest() @test
{
	if (!fs::exists(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator arena_state;
	arena_state.init(mem, 1024 * 1024);
	defer arena_state.free();
	Allocator a = &arena_state;

	Settings st = settings::defaults();
	st.set(OPEN_FOREST, settings::choice_value("closed"));
	st.set(STARTING_AGE, settings::choice_value("child"));
	st.set(HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE, settings::boolean_value(true));
	st.set(SHUFFLE_NPC, settings::boolean_value(false));
	st.set(SHUFFLE_SCRUBS, settings::boolean_value(false));
	st.set(SHUFFLE_OCARINAS, settings::boolean_value(false));
	st.set(SHUFFLE_FREESTANDING, settings::boolean_value(false));
	st.set(SHOPSANITY, settings::choice_value("off"));
	st.set(TOKENSANITY, settings::choice_value("off"));
	st.set(SHUFFLE_POTS, settings::boolean_value(true));
	String seed_key = "0.9.2|BRONZE|test";
	Plan* plan = fill::plan_init(a, game_world, &st, seed_key)!!;
	assert(plan.chests_give_every_tier);
	Rng stream = rng::from_text(seed_key);
	bool made = false;
	for (usz attempt = 0; attempt < 40 && !made; attempt++)
	{
		Filler filler = fill::filler_init(a, plan, stream.next(), &quiet);
		if (catch failure = filler.run()) continue;
		made = filler.sweep({}, filler.contents()).state.is(WIN);
	}
	assert(made, "no beatable seed: %s", quiet.failure_message());
	assert(!fill::plan_init(a, game_world, &st, "0.9.0|BRONZE|test")!!.chests_give_every_tier);
}

// ------------------------------------------------------------------------------- compared with the Zig program

fn ulong fnv1a(char[] data) @local
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

struct SpoilerRow @local
{
	String location;
	String item;
}

fn int compare_rows(SpoilerRow x, SpoilerRow y) @local
{
	int order = fill::compare_bytes(x.location, y.location);
	if (order != 0) return order;
	return fill::compare_bytes(x.item, y.item);
}

struct RegionRows @local
{
	String name;
	List{SpoilerRow} rows;
}

fn int compare_regions(RegionRows x, RegionRows y) @local => fill::compare_bytes(x.name, y.name);

fn void padded(DString* out, String text, usz width) @local
{
	out.append(text);
	for (usz n = text.len; n < width; n++) out.append(' ');
}

fn void flag_list(DString* out, String label, bool[] flags) @local
{
	out.appendf("%s:", label);
	foreach (usz index, flag : flags) if (flag) out.appendf(" %d", index);
	out.append('\n');
}

fn String optional_item_name(World* game_world, ItemId item) @local
	=> item == fill::NO_ITEM ? "-" : game_world.items.name(item);
fn long optional_price(long price) @local => price == fill::NO_PRICE ? -1 : price;

<*
 One seed the way generator.zig makes it (random choices, adult start opening the forest, the plan, test placements,
 the probe that excludes spots nothing reaches, up to 40 attempts with the beatable and every-spot checks), written
 out as the Zig program writes it.
*>
fn void dump_seed(World* game_world, DString* out, String seed, String settings_string, String placements_text) @local
{
	Progress quiet = progress::silent();
	DynamicArenaAllocator arena_state;
	arena_state.init(mem, 1024 * 1024);
	defer arena_state.free();
	Allocator a = &arena_state;

	Settings st = settings::from_string(a, settings_string)!!;
	String seed_key = string::format(a, "%s|%s|%s", ZIG_LOGIC_VERSION, seed, settings_string);
	Rolled rolled = randomize::roll_random_choices(a, &st, seed_key);
	Settings* rolled_st = alloc::new(a, Settings);
	*rolled_st = rolled.settings;
	Roll[] random_rolls = rolled.rolls;
	if (fill::starts_as_adult(rolled_st, seed_key) && !rolled_st.is(OPEN_FOREST, "open"))
	{
		rolled_st.set(OPEN_FOREST, settings::choice_value("open"));
		List{Roll} rolls;
		rolls.init(a);
		rolls.push_all(rolled.rolls);
		rolls.push({ .label = "Kokiri Forest", .value = "Open (adult start)" });
		random_rolls = rolls.array_view();
	}
	Plan*? maybe_plan = fill::plan_init(a, game_world, rolled_st, seed_key);
	if (catch failure = maybe_plan)
	{
		out.appendf("PLAN FAILED PlacementFailed: %s\n", quiet.failure_message());
		return;
	}
	Plan* plan = maybe_plan;
	plan.chosen_settings = &st;
	plan.random_rolls = random_rolls;
	if (placements_text.len > 0)
	{
		TestPlacement[] requests = seedinfo::parse_test_placements(a, placements_text)!!;
		String problem = plan.apply_test_placements(requests)!!;
		if (problem.ptr != null)
		{
			out.appendf("TEST PLACEMENT PROBLEM: %s\n", problem);
			return;
		}
		plan.test_placements_text = seedinfo::format_test_placements(a, requests);
		out.appendf("test placements: %s\n", plan.test_placements_text);
	}
	{
		Filler probe = fill::filler_init(a, plan, 0, &quiet);
		List{ItemId} everything;
		everything.init(a);
		foreach (item : plan.pool) if (logic::is_read_by_logic(item)) everything.push(item);
		foreach (item : plan.fixed) if (item != fill::NO_ITEM) everything.push(item);
		ItemId[] none = alloc::alloc_array(a, ItemId, (sz)plan.fixed.len);
		none[..] = fill::NO_ITEM;
		Sweep full = probe.sweep(everything.array_view(), none);
		foreach (index : plan.shuffled)
		{
			if (!plan.reachable(index, &full.state) && !st.is(LOGIC_RULES, "none")) plan.excluded[index] = true;
		}
	}

	out.append("PLAN\n");
	out.appendf("start_adult %s key_ring", plan.options.start_adult);
	foreach (k : plan.options.key_ring) out.appendf(" %s", k);
	out.append(" boss_key_item");
	foreach (k : plan.options.boss_key_item) out.appendf(" %s", k);
	out.append("\npool:");
	foreach (item : plan.pool) out.appendf(" %s", game_world.items.name(item));
	out.append("\nshuffled:");
	foreach (index : plan.shuffled) out.appendf(" %d", index);
	out.append('\n');
	foreach (usz index, item : plan.fixed)
	{
		// the small rocks (Rock Shuffle, 0.9.2) are the C3 rewrite's own locations, after every one the Zig program
		// knows: left as in the game, they'd only add their own fixed rows
		if (game_world.locations[(sz)index].kind == ROCK) continue;
		// the grass patches came after Zig (Grass Patch Shuffle, last, off here: they keep their vanilla drops)
		if (game_world.locations[(sz)index].kind == GRASS) continue;
		ItemId forced = plan.forced[index];
		if (item != fill::NO_ITEM || forced != fill::NO_ITEM)
		{
			out.appendf("fixed %d %s %s\n", index, optional_item_name(game_world, item), optional_item_name(game_world, forced));
		}
	}
	foreach (usz index, shop_price : plan.shop_prices)
	{
		long scrub_price = plan.scrub_prices[index];
		if (shop_price != fill::NO_PRICE || scrub_price != fill::NO_PRICE)
		{
			out.appendf("price %d %d %d\n", index, optional_price(shop_price), optional_price(scrub_price));
		}
	}
	foreach (usz index, wallet : plan.needs_wallet)
	{
		bool giant = plan.needs_giant_wallet[index];
		if (wallet || giant) out.appendf("wallet %d %s %s\n", index, wallet, giant);
	}
	flag_list(out, "excluded", plan.excluded);
	flag_list(out, "user_excluded", plan.user_excluded);
	flag_list(out, "restricted", plan.restricted);
	flag_list(out, "behind_bomb_rock", plan.behind_bomb_rock);
	flag_list(out, "needs_the_bow", plan.needs_the_bow);
	flag_list(out, "start_locs", plan.start_locs);
	flag_list(out, "barren", plan.barren);
	flag_list(out, "shop_chosen", plan.shop_chosen);
	foreach (r : plan.restrictions) out.appendf("restriction %d %s\n", r.location_index, game_world.items.name(r.item));
	foreach (p : plan.restriction_problems) out.appendf("restriction problem %s\n", p);
	foreach (p : plan.exclusion_ignored) out.appendf("exclusion ignored %s\n", p);
	foreach (p : plan.barren_dungeons) out.appendf("barren dungeon %s\n", p);
	foreach (p : plan.displaced) out.appendf("displaced %s\n", game_world.items.name(p));
	foreach (p : plan.start_inventory) out.appendf("start item %s\n", game_world.items.name(p));
	foreach (p : plan.start_inventory_unknown) out.appendf("start unknown %s\n", p);
	out.appendf("count_user_excluded %d\n", plan.count_user_excluded());

	Rng stream = rng::from_text(seed_key);
	Filler* filler = null;
	String last_error = "";
	usz attempts = 0;
	for (usz attempt = 1; attempt <= 40; attempt++)
	{
		attempts = attempt;
		Filler* f = alloc::new(a, Filler);
		*f = fill::filler_init(a, plan, stream.next(), &quiet);
		if (catch failure = f.run())
		{
			assert(failure == fill::PLACEMENT_FAILED);
			last_error = quiet.failure_message().copy(a);
			out.appendf("attempt %d: %s\n", attempt, last_error);
			continue;
		}
		if (st.is(LOGIC_RULES, "none"))
		{
			filler = f;
			break;
		}
		Sweep result = f.sweep({}, f.contents());
		if (!result.state.is(WIN))
		{
			last_error = "seed not beatable";
			out.appendf("attempt %d: %s\n", attempt, last_error);
			continue;
		}
		if (st.is(REACHABLE_LOCATIONS, "all"))
		{
			usz missing = 0;
			foreach (index : plan.shuffled) if (!result.got[index] && !plan.excluded[index]) missing++;
			if (missing > 0)
			{
				last_error = string::format(a, "%d locations unreachable", missing);
				out.appendf("attempt %d: %s\n", attempt, last_error);
				continue;
			}
		}
		filler = f;
		break;
	}
	if (filler == null)
	{
		out.appendf("FAILED: %s\n", last_error);
		return;
	}

	out.appendf("attempts %d\nPLACEMENT\n", attempts);
	foreach (usz index, item : filler.placed)
	{
		if (item != fill::NO_ITEM) out.appendf("%s\t%s\n", game_world.locations[(sz)index].id, game_world.items.name(item));
	}
	ItemId[] contents = filler.contents();
	out.append("This seed:\n");
	out.appendf("  Starting age:               %s\n", plan.options.start_adult ? "Adult" : "Child");
	foreach (roll : plan.random_rolls)
	{
		out.append("  ");
		padded(out, string::format(a, "%s:", roll.label), 28);
		out.appendf(" %s\n", roll.value);
	}
	if (plan.barren_dungeons.len > 0)
	{
		out.append("  Barren dungeons:            ");
		foreach (usz k, folder : plan.barren_dungeons) out.appendf("%s%s", k > 0 ? ", " : "", game_world.region_name(folder));
		out.append("\n");
	}
	if (plan.start_inventory.len > 0)
	{
		out.append("  Starting inventory:         ");
		foreach (usz k, item : plan.start_inventory)
		{
			out.appendf("%s%s", k > 0 ? ", " : "", game_world.item_name_by_id(a, item));
		}
		out.append("\n");
	}
	out.append("\nPlaythrough:\n");
	Sweep sweep = filler.sweep({}, contents);
	usz sphere_number = 0;
	foreach (sphere : sweep.spheres)
	{
		List{SpoilerRow} progression;
		progression.init(a);
		foreach (index : sphere)
		{
			ItemId item = contents[index];
			if (logic::is_progression(item) && filler.placed[index] != fill::NO_ITEM)
			{
				progression.push({ game_world.locations[(sz)index].name, game_world.item_name_by_id(a, item) });
			}
		}
		if (progression.len() == 0) continue;
		mergesort(progression.array_view(), &compare_rows, buffer_allocator: a);
		sphere_number++;
		out.appendf("  Sphere %d\n", sphere_number);
		foreach (row : progression)
		{
			out.append("    ");
			padded(out, row.location, 55);
			out.appendf(" %s\n", row.item);
		}
	}
	List{RegionRows} regions;
	regions.init(a);
	foreach (index : plan.shuffled)
	{
		Location* loc = &game_world.locations[(sz)index];
		String region = loc.has_region() ? game_world.region_name(loc.region) : "Events";
		ItemId item = contents[index];
		String item_text = game_world.item_name_by_id(a, item);
		if (loc.kind == Kind.SHOP)
		{
			item_text = item == loc.vanilla || game_world.items.is_junk(item)
				? "(normal shop goods)"
				: string::format(a, "%s  [%d rupees]", item_text, plan.shop_prices[index]);
		}
		else if (plan.scrub_prices[index] != fill::NO_PRICE)
		{
			item_text = string::format(a, "%s  [%d rupees]", item_text, plan.scrub_prices[index]);
		}
		RegionRows* slot = null;
		foreach (&r : regions) if (r.name == region) slot = r;
		if (slot == null)
		{
			RegionRows fresh = { .name = region };
			fresh.rows.init(a);
			regions.push(fresh);
			slot = &regions[regions.len() - 1];
		}
		slot.rows.push({ loc.name, item_text });
	}
	mergesort(regions.array_view(), &compare_regions, buffer_allocator: a);
	out.append("\nLocations:\n");
	foreach (&r : regions)
	{
		out.appendf("  %s\n", r.name);
		mergesort(r.rows.array_view(), &compare_rows, buffer_allocator: a);
		foreach (row : r.rows)
		{
			out.append("    ");
			padded(out, row.location, 55);
			out.appendf(" %s\n", row.item);
		}
	}

	out.append("ITEMS\n");
	for (sz index = 0; index < game_world.items.count(); index++)
	{
		// the items added since Zig (the Ladder) aren't in its dump
		if (zig_release_text::is_item_new_since_zig((usz)index)) continue;
		ItemId item = (ItemId)index;
		String owned = plan.owned_once_actor(item)!!;
		String drop = plan.native_drop(item);
		bool grantable = plan.grantable(item)!!;
		bool sold_once = plan.sold_once(item)!!;
		bool gs_refuses = plan.gs_refuses(item);
		out.appendf("%s grantable=%s sold_once=%s gs_refuses=%s child=%s owned=%s drop=%s chain=%s\n",
			game_world.items.name(item), grantable, sold_once, gs_refuses, plan.must_be_found_as_child(item),
			owned.ptr == null ? "-" : owned, drop.ptr == null ? "-" : drop, fill::progressive_chain_of(plan, item) != null);
	}
}

struct ParitySeed @local
{
	String description;
	String seed;
	String settings_string;
	String test_placements;
	usz zig_length;
	ulong zig_fnv;
}

<* fill_dump.zig's output for these (its `.nup` run; the romfs gives the same world) *>
const ParitySeed[8] PARITY_SEEDS = {
	{ "default settings (baseline seed 1001)", "1001",
		"eJyrrgUAAXUA-Q",
		"", 73879, 0x2a0893da768721a8 },
	{ "No Logic, everything else random", "2W9KUKC5JB",
		"eNptkLFuwzAMRP9Fc6aO_hmCkWiLCE0apNwiKfrvldrECNoMWp4Ox7v7TGeLgAtdI00J9Qpl14VM0ymdnctCsFJBETbtircXFBy12JqmGSXolCp6yeYEYkGQTRuyksPWX-WWpub7sywyeiaohN6guG3xX1KZpMBZLF8CKsoMBVdc6KHs-cFZF5i7PNqR5eAf2MhfYBI5qNjCGXwXGluoKfURbCM9XFMencoD38zxGf4OwTcCUlp52NytA50RwvpJ63VZ8ZE86j7PQqBb_ovuyieX-8fwGRHfUVkE--W48DYsoDD2GseC0fqoo-jPVilXlpK-vgFYirl8",
		"", 70177, 0xa72183aa2de274b3 },
	{ "a second attempt", "V5TNGGTP27",
		"eNptUsGOEzEM_ZVoTiBVaMvCZa-LuhwR2htCViZxZ6Jm4mBnVAri37GH2Xa3yy16tl_e8_PvrvfMWCDOZUAq0t11t92m69MAlRCoYHe391lQMRKBA56sh47FujjFAaHRAW1ye3sFAfsSabowzKWcYCSKIBUxQk8kTem27z4qHf4MeY4KZwq-pUXNt-7zieeMbpcwR7djRGnKmsrgvs5K4t7f6OguMbpHnKp2fqHmth_cGyaa3PbmrZYfiKm4-9RO7n5UAmceHxh9c5_wMLtHpV0r23VQ575vukE9pwrSdBHme_Jy0NFBwKuTliZdT-NZveligFUV7FXK2fEFJUazeo0PvlD5D9yG1-ARc77-zkR5hTddpiEFsF0ZViy5jeqtAoGm6kXwEhxVi3yy1YdMglEx9qn0dIR_CZpXjMq8xGBVSzL9QsCC0wlEn2eFusgw-j7j8-RWWeI5eRBS_VpTyf7JggSee6icwqJsvRXFR6rii4a1HqOM836v5HufOFnvOr_CI3puarI0dYD8ql6pyVnqE_hjXuJ42cl2UK97j5g4Ag6XSOSgR4GVitcTD-cbWGA7kSt6g23lmtdLCr0r1l0GLM-_berH8vZLDGFMOXZ__gIfm06E",
		"", 76096, 0x54d9f32895294ae3 },
	{ "every attempt fails", "D9SQDXBXTN",
		"eNpVUMFKw0AQ_ZVhL7YQD6lUoUcjWqSKEE-KLJNmTJZudsLspiWo_-6kWsHLwMx7b97M-zAVNrbiroo2sK0Et-QpmVWSgTJTc82h0fmJZFbv6KMiLlFnhWISt02OgyKvZsNSwz1Ww_lUziJck_cjrAklQcEhoQskkMNMmDvIl3P4hEccZeJueE8mM2vtPMGtI1_DHWspd4P3afAIea78grseY4TZzc9xUOCeJMxVW7ZY8wGeqet1xRMnWF79ei0uJq8XFoQS-751Mpn9X3FULE6K_HJSlL0Tl-CBavRe_zRvmdnRaMWFxsYj-JdJ7JRjFdUwDIbx0JK6fH0DTFR6WQ",
		"Gerudo Proving Grounds Chest 17 (room 9)=Saria's Song", 29054, 0x5c88839f4edbf17e },
	{ "starting inventory with an unknown name", "A77APKL98V",
		"eNp1kU1rGzEQhv_KoEsS8MU0bVPf7AS7JnUI2UCgJQhhza6FtZrtaLTJ0ua_Z1Sa0h5608y87zMf-mHweR-LR28j7Z0EStksvpnm4Dw9wT32Q0S4PGAWuIBTJuph_unMzMzO8REFbql6oDnQAFvBHj5o7Sux-ys119SG3YiTYw9Xrh8QrkIHzUACS_M4M0FllrUJh_1_ZtBGcP5nhI9n8BNWlDNc4wSna6rm39I63Tbl4BE2LlHyxO1JhkuXRTlrKklcSLB2gSc4fyNW4C1Tp6AcRoRm7yIq6Qsp-IHIZ9hQ9NAcS4xSooN36mhKUnRDqas7IhdP2oGlUmDpS_x1IZi_V-0mtALUwrYfmEZU1BBS3f6Ik-WQOtsGRrNoXcw4M4xtiNEmRJ9tPZBZCBctZHEsVR7SiEmIp3qtHUbyk1UmB7nD7yWoY2Y-oxunFZHo-6bIynV2hz6UWmueiL29pqNaNFzpYviv4oZkmeofmseXV5MWvkA",
		"", 74414, 0xc9acbd4dd712db2a },
	{ "barren dungeons, restriction problems", "4APBG7ZSS3",
		"eNp1U01vFTEM_CvRnkDqoYUi8XqDQysOSKg9VAIhy5t4d8Nm48VJ3uOB-O84-776xXHHY3vimf3TYPxRgCOBLdZyc9VhSHTWtNhDy1ObIDK0gpYC5QdVEYrgSuyJY2qumstGUd_DzFSnNVdZSiWKdz3BRA5D8Av14gUUBKPj6TR_R8g80tJyfq5YiXELA7ODNBM5lcdJJTXcdbrcDpQyJP9b52KuXwcN9MuG4rQhsMW8E_GtuePYm054Mvc-usmHoENuBNe0RXHmWkjnqSqvtNuiC82FEj5yztrCnckDmXsKwXzhbN5emlfCWli9_j_pzWpPel9JNyTFsblmyUIpmQ-uhLzwLt5p-SsLmlu_JnlRykopn1FGWlr0TeZu4Nl8yqTjm-9nzeBjBudTFt-WStBDlaQmpqStXnlqFQdFWwwYLTmFR9qC6Bboc3_04gim2Ys_ZWDCOYHlacaU6rE1SdvNQEKwS4fO47mGZKom7Q0-YMyioA2clsUL2LEeYjF0Xrp_Fm9HWHw9einoY8sb2AVEufuInO0XgB5KMtT3VUn1kgnFIyS1G9R_fQkehiUrpYVZvF30C004EvQeY659etCE0eftMWNpKF0XSJWWmFUJdKgnOSXtUB9YT3081AGNs31KnDk_axbaaACroLVuDwEfLF4UP-vYkBcH1PfHwuhn_Z9zshQfqKsozRwR6v980lfxHiNH0LQo9qhhRG0RfISlzLKFJ9Pr4WtMcPEFa5ybv_8AAKKRDw",
		"", 142950, 0x5b5c7ba62334501e },
	{ "a refused test placement", "W6VCDKWPJM",
		"eNpNyMEJgDAMAMBd8naCLhNCTW01pJA0FhF39yfe824g3QO7MubIuUMqJM4LHHyhNd1w0mD72muUIoy1hzOkYfFL40m2OiQ4SZsIwfMCzXsjvw",
		"Inside Ganondorf's Castle Pot 23 (room 15)=Progressive Bomb Bag; Dodongo Cavern Chest 6 (room 11)=Map (Water Temple); Water Temple Pot 20 (room 21)=Dungeon_Map@InsideTheDekuTree; Kakariko Village Gold Skulltula 3=Gift of Halved Damage", 136, 0x14bf55032462fb10 },
	{ "test placements, a second attempt", "MHRJPJP9XN",
		"eNplzUsOwlAIheG9MHYFdzMEESq2gQQuMY1x73biI3F28v2D8wDyW2O4IDdzwJjZcoJVdkzzBdVSYCht9at3mpIfLkojrDhC8LGdvunaqpugkqVJ_Xlx9rnerzNW8SK3ucOAS_si4QXPFzPyPeA",
		"Bottom of the Well Chest 6 (room 1)=Piece of Heart; Sheik at Colossus=Token_Gold", 29209, 0x7d95b0663c14672a },
};

fn void the_fill_comes_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("fill_test: extracted romfs not found, skipped");
		return;
	}
	foreach (parity_seed : PARITY_SEEDS)
	{
		// A fresh world per seed, as the Zig program loads it: a plan interns item names (progressive lines) into
		// world.items, so a world reused across seeds numbers them differently and the ITEMS list comes out in
		// another order (the placements stay the same).
		Progress quiet = progress::silent();
		World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
		defer game_world.free();
		DString out;
		out.init(mem);
		defer out.free();
		dump_seed(game_world, &out, parity_seed.seed, parity_seed.settings_string, parity_seed.test_placements);
		assert((usz)out.len() == parity_seed.zig_length && fnv1a(out.str_view()) == parity_seed.zig_fnv,
			"%s: output length %d, FNV-1a %x", parity_seed.description, out.len(), fnv1a(out.str_view()));
	}
}
