// Tests for the Checklist's shop shelves (src/core/seedchecklist_shops.c3): shelves seen when Link walks into their
// shop, kept in checklist.toml, and bought by the save flag the seed lists for each shelf.
module goggles::tests::core::seedchecklist_shops_test;
import goggles::core::seedchecklist, goggles::platform::gamesave;

const String SHOP_SPOILER = `{"seed": "SHOPS", "locations": {
  "Market Bazaar Item 1": "Farore's Wind",
  "Market Bazaar Item 2": "Progressive Hookshot",
  "Market Bazaar Item 10": "Blue Rupee",
  "Market Potion Shop Item 1": "Nayru's Love",
  "KF Midos Top Left Chest": "Boomerang"
}}`;

const String SHOP_FLAGS = "# comment\n"
	"Market Bazaar Item 1\tIsGet.Item_FaroresWind\n"
	"Market Bazaar Item 2\tIsGet.Item_PS1_Hookshot\r\n"
	"Market Potion Shop Item 1\tIsGet.Item_NayrusLove\n"
	"No Such Shelf\tIsGet.Item_Bow\n"
	"Market Bazaar Item 10\n";

fn Check* check_named(SeedChecklist* checklist, String location_name) @local
{
	foreach (&check : checklist.checks)
	{
		if (check.location_name == location_name) return check;
	}
	unreachable("no check %s", location_name);
}

fn void a_shelf_belongs_to_the_shop_its_name_starts_with() @test
{
	assert(seedchecklist::is_shelf_of_shop("Market Bazaar Item 1", "Market Bazaar"));
	assert(seedchecklist::is_shelf_of_shop("Kokiri Shop Item 8", "Kokiri Shop"));
	assert(!seedchecklist::is_shelf_of_shop("Market Potion Shop Item 1", "Market Bazaar"));
	assert(!seedchecklist::is_shelf_of_shop("Market Bazaar", "Market Bazaar"));
	assert(!seedchecklist::is_shelf_of_shop("Market Bazaar Items", "Market Bazaar"));
	assert(!seedchecklist::is_shelf_of_shop("Kokiri Shop Item 1", "Kokiri Sh"));
}

fn void walking_into_a_shop_sees_its_shelves_only_and_checklist_toml_keeps_them() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, SHOP_SPOILER, "", null)!!;
	defer checklist.free();
	// nothing seen: the file stays as it was before 0.9.2
	assert(!checklist.progress_text(tmem).str_view().contains("seen"));

	assert(checklist.mark_shop_seen("Market Bazaar") == 3);
	// again: nothing new, nothing to save
	assert(checklist.mark_shop_seen("Market Bazaar") == 0);
	assert(check_named(&checklist, "Market Bazaar Item 10").seen);
	assert(!check_named(&checklist, "Market Potion Shop Item 1").seen);
	assert(!check_named(&checklist, "KF Midos Top Left Chest").seen);

	// a seen shelf shows its item until it's bought
	Check* farores_shelf = check_named(&checklist, "Market Bazaar Item 1");
	assert(farores_shelf.shows_seen_item());
	farores_shelf.done = true;
	assert(!farores_shelf.shows_seen_item());
	farores_shelf.done = false;

	SeedChecklist reloaded = seedchecklist::from_spoiler_text(mem, SHOP_SPOILER, "", null)!!;
	defer reloaded.free();
	reloaded.apply_saved_progress(tmem, checklist.progress_text(tmem).str_view())!!;
	foreach (usz check_index, check : reloaded.checks) assert(check.seen == checklist.checks[check_index].seen, "%s", check.location_name);
	// a file without the list leaves what was seen
	reloaded.apply_saved_progress(tmem, "[checks]\ndone = []\n")!!;
	assert(check_named(&reloaded, "Market Bazaar Item 2").seen);
}

fn void track_save_marks_a_shelf_bought_by_its_flag_and_its_flag_going_is_not_the_save_going_back() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, SHOP_SPOILER, "", null)!!;
	defer checklist.free();
	checklist.apply_shop_shelf_flags(SHOP_FLAGS);
	assert(check_named(&checklist, "Market Bazaar Item 1").bought_flag == "IsGet.Item_FaroresWind");
	assert(check_named(&checklist, "Market Bazaar Item 2").bought_flag == "IsGet.Item_PS1_Hookshot");
	// junk keeps the shelf's normal goods: no flag
	assert(check_named(&checklist, "Market Bazaar Item 10").bought_flag.len == 0);

	GameSave bought = gamesave::parse(tmem, gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_FaroresWind", "IsGet.Item_PS1_Hookshot" }))!!;
	SaveFollowed followed = checklist.follow_game_save(&bought, null);
	assert(followed.newly_done == 2);
	assert(check_named(&checklist, "Market Bazaar Item 1").done && check_named(&checklist, "Market Bazaar Item 2").done);
	assert(!check_named(&checklist, "Market Potion Shop Item 1").done);

	// Farore's Wind's flag gone (as a trade item's goes when it's handed on): the save didn't go back
	GameSave later = gamesave::parse(tmem, gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_PS1_Hookshot" }))!!;
	followed = checklist.follow_game_save(&later, null);
	assert(!followed.went_back && followed.unmarked == 0);
	assert(check_named(&checklist, "Market Bazaar Item 1").done);
}

fn void shop_shelf_flags_tsv_reads_back_what_the_generator_writes() @test => @pool()
{
	ShopShelfFlag[2] rows = {
		{ "Market Bazaar Item 1", "IsGet.Item_FaroresWind" },
		{ "Market Potion Shop Item 1", "IsGet.Item_NayrusLove" },
	};
	String text = seedchecklist::shop_shelf_flags_text(tmem, &rows);
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, SHOP_SPOILER, "", null)!!;
	defer checklist.free();
	checklist.apply_shop_shelf_flags(text);
	assert(check_named(&checklist, "Market Bazaar Item 1").bought_flag == "IsGet.Item_FaroresWind");
	assert(check_named(&checklist, "Market Potion Shop Item 1").bought_flag == "IsGet.Item_NayrusLove");
	assert(check_named(&checklist, "Market Bazaar Item 2").bought_flag.len == 0);
}

// spoiler.txt as a test seed writes it: chosen placements at the top, junk shelves keeping their normal goods
const String SHOP_SPOILER_LOG = "Goggles of Truth 0.9.2\n"
	"Test placements: Kokiri Forest Child Pot 1=Red Rupee; Market Bazaar Item 2=Megaton Hammer\n"
	"\nLocations:\n"
	"  Market\n"
	"    Market Bazaar Item 4                                    (normal shop goods)\n"
	"    Market Bazaar Item 6                                    Progressive Deku Seed Bag  [40 rupees]\n";

const String SHOP_SPOILER_JSON = `{"seed": "SHOPLOG", "locations": {
  "Market Bazaar Item 2": "Megaton Hammer",
  "Market Bazaar Item 3": "Blue Rupee",
  "Market Bazaar Item 4": "Magic Jar",
  "Market Bazaar Item 6": "Progressive Deku Seed Bag"
}}`;

fn void a_test_seeds_chosen_shelf_is_a_check_and_a_junk_shelf_is_none() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(mem, SHOP_SPOILER_JSON, "", null, SHOP_SPOILER_LOG)!!;
	defer checklist.free();
	checklist.apply_spoiler_prices(SHOP_SPOILER_LOG);
	// the chosen placement (not in the Locations list) and the shelf with a shuffled item; Item 3 was left as in the
	// game, and Item 4 sells its normal goods: nothing to find there, so no check
	assert(checklist.checks.len == 2);
	foreach (check : checklist.checks) assert(check.location_name != "Market Bazaar Item 4");
	// its junk isn't counted among the items found outside the checks either
	foreach (item_name : checklist.unlisted_item_names) assert(item_name != "Magic Jar");
	Check* hammer_shelf = check_named(&checklist, "Market Bazaar Item 2");
	Check* seed_bag_shelf = check_named(&checklist, "Market Bazaar Item 6");
	assert(checklist.mark_shop_seen("Market Bazaar") == 2);
	assert(hammer_shelf.seen_item_text() == "Megaton Hammer");
	assert(!seed_bag_shelf.normal_shop_goods && seed_bag_shelf.price == 40);
	assert(seed_bag_shelf.seen_item_text() == "Progressive Deku Seed Bag");
}
