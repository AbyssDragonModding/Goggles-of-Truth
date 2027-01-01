// Tests for the overlay's map tracker data: goggles::game::map_layout (the transform, floors, icons), the generated
// table goggles::game::map_check_positions, and goggles::game::mapimages (the map pictures).
//
// The table tests check what any table must hold (every spot on its picture, no check both placed and unplaced) and
// a few spots against the game's own pictures (looked at when the table was made: Kokiri Forest's first chest in the
// Kokiri Sword's maze, the Deku Tree's map chest on the floor above the entrance). The game tests rebuild the table
// from the game and compare it with the committed one (so a changed generator or game shows), and extract the
// pictures; they return early when the game is missing.
module goggles::tests::game::map_layout;
import goggles::game::map_layout;
import goggles::game::map_check_positions;
import goggles::game::mapimages;
import goggles::game::world;
import goggles::core::fs;
import goggles::core::progress;
import std::collections::list, std::collections::map, std::math, std::time, std::io::path;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

fn bool near(float value, float expected) @local => math::abs(value - expected) < 0.002f;

<* The index of the view whose picture is `image_name` (panics when there is none). *>
fn usz view_named(String image_name) @local
{
	foreach (usz index, view : map_check_positions::MAP_VIEWS)
	{
		if (view.image_name == image_name) return index;
	}
	unreachable("no view %s", image_name);
}

<* The spot of check `location_name` on map `map_index`. *>
fn CheckMapSpot? spot_of(String location_name, usz map_index) @local
{
	foreach (spot : map_check_positions::CHECK_MAP_SPOTS)
	{
		if (spot.location_name == location_name && spot.map_index == map_index) return spot;
	}
	return NOT_FOUND~;
}

<* Why check `location_name` is unplaced. *>
fn UnplacedReason? unplaced_reason_of(String location_name) @local
{
	foreach (unplaced : map_check_positions::UNPLACED_CHECKS)
	{
		if (unplaced.location_name == location_name) return unplaced.reason;
	}
	return NOT_FOUND~;
}

// --------------------------------------------------------------------------------------------- the transform

fn void the_camera_is_the_pictures_middle_and_the_view_width_its_width() @test
{
	MapView view = { .center_x = -5, .center_z = -12, .view_width = 300, .aspect = 2000.0f / 1440.0f };
	PicturePoint middle = view.picture_point(-5, -12);
	assert(near(middle.x, 0.5f) && near(middle.y, 0.5f));
	// half the view width towards +X is the right edge, towards -X the left
	assert(near(view.picture_point(-5 + 150, -12).x, 1.0f));
	assert(near(view.picture_point(-5 - 150, -12).x, 0.0f));
	// the height is the width over the picture's shape; +Z is the bottom
	float half_height = 150.0f * 1440.0f / 2000.0f;
	assert(near(view.picture_point(-5, -12 + half_height).y, 1.0f));
	assert(near(view.picture_point(-5, -12 - half_height).y, 0.0f));
	assert(view.picture_point(-5, -12 + half_height).on_picture());
	assert(!view.picture_point(-5, -12 + half_height + 1).on_picture());
	assert(!view.picture_point(-5 - 151, -12).on_picture());
}

fn void dungeon_floors_are_named_as_the_game_names_their_pictures() @test
{
	assert(map_layout::floor_name(tmem, -2) == "B2");
	assert(map_layout::floor_name(tmem, -1) == "B1");
	assert(map_layout::floor_name(tmem, 0) == "1F");
	assert(map_layout::floor_name(tmem, 4) == "5F");
	assert(mapimages::dungeon_floor_image_name(tmem, "InsideTheDekuTree", "B2") == "InsideTheDekuTree_B2");
}

fn void the_icon_is_the_vanilla_items_then_the_checks() @test
{
	assert(map_layout::icon_for("Dungeon_SmallKey@ForestTemple", CHEST) == SMALL_KEY);
	assert(map_layout::icon_for("Dungeon_BossKey@FireTemple", CHEST) == BOSS_KEY);
	assert(map_layout::icon_for("Dungeon_Map@InsideTheDekuTree", CHEST) == DUNGEON_MAP);
	assert(map_layout::icon_for("Dungeon_Compass@IceCavern", CHEST) == COMPASS);
	assert(map_layout::icon_for("Heart_Piece", NPC) == HEART_PIECE);
	assert(map_layout::icon_for("Heart_Container", HEART_CONTAINER) == HEART_CONTAINER);
	assert(map_layout::icon_for("Token_Gold", GS) == SKULLTULA);
	assert(map_layout::icon_for("Melody_SariaSong", SONG) == SONG);
	assert(map_layout::icon_for("Hookshot", CHEST) == CHEST);
	assert(map_layout::icon_for("Rupee_Green", POT) == POT);
	assert(map_layout::icon_for("Rupee_Green", RUPEE) == RUPEE);
	assert(map_layout::icon_for("Rupee_Blue", SHOP) == SHOP);
	assert(map_layout::icon_for("Rupee_Blue", DIG) == DIG);
	assert(map_layout::icon_for("Heart", FOUNTAIN_FAIRY) == FAIRY);
	assert(map_layout::icon_for("Arrow_Fire", FREESTANDING) == ITEM);
	assert(map_layout::icon_for("WeirdEgg", EGG) == NPC);
	// the shuffles' bushes, rocks and trees have their own icons (rocks and trees showed the item star before)
	assert(map_layout::icon_for("Rupee_Green", GRASS) == GRASS);
	assert(map_layout::icon_for("Rupee_Green", ROCK) == ROCK);
	assert(map_layout::icon_for("Rupee_Green", TREE) == TREE);
	// every kind has its legend name (COW is the last kind: Rock, Tree and Cow icons came after GRASS)
	assert(map_layout::icon_for("Heart", COW) == COW);
	assert(map_layout::MAP_ICON_KIND_NAMES.len == MapIconKind.COW.ordinal + 1);
}

fn void a_view_says_its_area_and_age_or_floor() @test
{
	assert(map_check_positions::MAP_VIEWS[view_named("KokiriForest_Child_00")].display_name(tmem) == "Kokiri Forest (child)");
	assert(map_check_positions::MAP_VIEWS[view_named("HyruleField_Adult_00")].display_name(tmem) == "Hyrule Field (adult)");
	assert(map_check_positions::MAP_VIEWS[view_named("InsideTheDekuTree_2F")].display_name(tmem) == "Deku Tree 2F");
}

// ------------------------------------------------------------------------------------------------- the table

fn void every_spot_is_on_its_maps_picture() @test
{
	foreach (spot : map_check_positions::CHECK_MAP_SPOTS)
	{
		assert(spot.map_index < map_check_positions::MAP_VIEWS.len, "%s: no map %d", spot.location_name, spot.map_index);
		MapView view = map_check_positions::MAP_VIEWS[spot.map_index];
		assert(view.picture_point(spot.x, spot.z).on_picture(), "%s is off %s", spot.location_name, view.image_name);
	}
	foreach (view : map_check_positions::MAP_VIEWS)
	{
		assert(view.image_name.len > 0 && view.area.len > 0 && view.view_width > 0 && view.aspect > 1);
		// a dungeon view is a floor and has no age; a field view has an age and no floor
		assert((view.age == BOTH) == (view.floor.len > 0), "%s", view.image_name);
	}
}

fn void no_check_is_both_placed_and_unplaced_and_a_dungeon_check_has_one_floor() @test => @pool()
{
	HashMap{String, usz} spots_by_name;
	spots_by_name.tinit();
	foreach (spot : map_check_positions::CHECK_MAP_SPOTS)
	{
		usz count = spots_by_name.get(spot.location_name) ?? 0;
		spots_by_name.set(spot.location_name, count + 1);
		// a check at most once per map
		usz same_map = 0;
		foreach (other : map_check_positions::CHECK_MAP_SPOTS)
		{
			if (other.location_name == spot.location_name && other.map_index == spot.map_index) same_map++;
		}
		assert(same_map == 1, "%s twice on one map", spot.location_name);
	}
	spots_by_name.@each(; String name, usz count)
	{
		// a field check is on its child and adult maps at most; a dungeon check on one floor
		assert(count <= 2, "%s has %d spots", name, count);
	};
	HashMap{String, bool} unplaced_names;
	unplaced_names.tinit();
	foreach (unplaced : map_check_positions::UNPLACED_CHECKS)
	{
		assert(!spots_by_name.has_key(unplaced.location_name), "%s is placed and unplaced", unplaced.location_name);
		assert(!unplaced_names.has_key(unplaced.location_name), "%s listed twice", unplaced.location_name);
		unplaced_names.set(unplaced.location_name, true);
	}
	// every location of the game scan is in one list or the other (1107, and since 0.9.2 the 154 small rocks of Rock
	// Shuffle, the 121 grass patches of Grass Patch Shuffle, the 50 trees of Tree Shuffle and the 12 cows of Cowsanity)
	assert(spots_by_name.len() + unplaced_names.len() == 1107 + 154 + 121 + 50 + 12, "%d checks", spots_by_name.len() + unplaced_names.len());
}

fn void known_spots_land_where_the_game_draws_them() @test
{
	// Kokiri Forest's first chest is in the Kokiri Sword's maze, left of the village's centre and below it (looked at
	// on the picture: 0.24, 0.71)
	usz kokiri_forest = view_named("KokiriForest_Child_00");
	CheckMapSpot sword_chest = spot_of("Kokiri Forest Chest 1", kokiri_forest)!!;
	PicturePoint at = map_check_positions::MAP_VIEWS[kokiri_forest].picture_point(sword_chest.x, sword_chest.z);
	assert(math::abs(at.x - 0.24f) < 0.02f && math::abs(at.y - 0.71f) < 0.02f);
	assert(sword_chest.icon == CHEST);
	// the same spot on the adult map
	assert(@ok(spot_of("Kokiri Forest Chest 1", view_named("KokiriForest_Adult_00"))));
	// the Deku Tree's map chest stands on the floor above the entrance, and holds the map
	CheckMapSpot map_chest = spot_of("Great Deku Tree Chest 1 (room 0)", view_named("InsideTheDekuTree_2F"))!!;
	assert(map_chest.icon == DUNGEON_MAP);
	assert(!@ok(spot_of("Great Deku Tree Chest 1 (room 0)", view_named("InsideTheDekuTree_1F"))));
	// a Hyrule Field grotto's chest is in a room of its own, away from the field's picture; Ganon's Castle has no map;
	// a song is an event
	assert(unplaced_reason_of("Hyrule Field Chest 1")!! == OUTSIDE_PICTURE);
	assert(unplaced_reason_of("Song from Saria")!! == NO_POSITION);
	assert(unplaced_reason_of("Inside Ganondorf's Castle Chest 8 (room 12)")!! == NO_MAP);
	assert(unplaced_reason_of("Gerudo Proving Grounds Chest 1")!! == NO_MAP);
}

// ---------------------------------------------------------------------------------------------- the pictures

fn void only_the_area_maps_and_each_floors_first_state_are_kept() @test => @pool()
{
	List{String} taken;
	taken.tinit();
	String field = "UI/CustomTex/Map/Field";
	String dungeon = "UI/CustomTex/Map/Dungeon";
	assert(mapimages::chosen_image_name(tmem, field, "KokiriForest_Child_00.bntx.zs", &taken) == "KokiriForest_Child_00");
	assert(mapimages::chosen_image_name(tmem, field, "Mini_KokiriForest_Child_00.bntx.zs", &taken) == "");
	assert(mapimages::chosen_image_name(tmem, dungeon, "InsideTheDekuTree_1F_Back.bntx.zs", &taken) == "");
	assert(mapimages::chosen_image_name(tmem, dungeon, "InsideTheDekuTree_All.bntx.zs", &taken) == "");
	assert(mapimages::chosen_image_name(tmem, dungeon, "InsideTheDekuTree_1F_State00_Main.bntx.zs", &taken) == "InsideTheDekuTree_1F");
	assert(mapimages::chosen_image_name(tmem, dungeon, "InsideTheDekuTree_1F_State01_Main.bntx.zs", &taken) == "");
	assert(mapimages::chosen_image_name(tmem, dungeon, "WaterTemple_1F_Lv1_State00_Main.bntx.zs", &taken) == "WaterTemple_1F");
	assert(mapimages::chosen_image_name(tmem, dungeon, "IceCavern_1F_Main.bntx.zs", &taken) == "IceCavern_1F");
}

// --------------------------------------------------------------------------------------------- from the game

fn void the_committed_table_is_what_the_game_gives() @test => @pool()
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator arena;
	arena.init(mem, 1024 * 1024);
	defer arena.free();
	MapTable table = map_layout::build_map_table(&arena, game_world)!!;
	assert(table.views.len() == map_check_positions::MAP_VIEWS.len);
	foreach (index, view : table.views)
	{
		MapView committed = map_check_positions::MAP_VIEWS[index];
		assert(view.image_name == committed.image_name && view.area == committed.area && view.age == committed.age);
		assert(view.floor == committed.floor && view.center_x == committed.center_x && view.center_z == committed.center_z);
		assert(view.view_width == committed.view_width);
	}
	assert(table.spots.len() == map_check_positions::CHECK_MAP_SPOTS.len);
	foreach (index, spot : table.spots)
	{
		CheckMapSpot committed = map_check_positions::CHECK_MAP_SPOTS[index];
		assert(spot.location_name == committed.location_name && spot.map_index == committed.map_index && spot.icon == committed.icon,
			"spot %d: %s", index, spot.location_name);
		// the table keeps two decimals
		assert(math::abs(spot.x - committed.x) < 0.006f && math::abs(spot.z - committed.z) < 0.006f);
	}
	assert(table.unplaced.len() == map_check_positions::UNPLACED_CHECKS.len);
	foreach (index, unplaced : table.unplaced)
	{
		UnplacedCheck committed = map_check_positions::UNPLACED_CHECKS[index];
		assert(unplaced.location_name == committed.location_name && unplaced.reason == committed.reason);
	}
}

fn void the_maps_are_taken_from_the_game_for_every_view() @test => @pool()
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_map_layout_test_%d", (long)time::now()));
	defer (void)fs::delete_tree(folder);
	assert(!mapimages::maps_ready(folder));
	usz written = mapimages::extract_map_images(mem, game_world, folder, 128, &quiet)!!;
	// 52 field pictures (both ages, and the areas' later states) and 34 dungeon floors
	assert(written == 86);
	assert(mapimages::maps_ready(folder));
	foreach (view : map_check_positions::MAP_VIEWS)
	{
		assert(fs::is_file(string::tformat("%s/%s.png", folder, view.image_name)), "no picture of %s", view.image_name);
	}
}

fn void the_games_stage_finds_its_map() @test
{
	MapView[] views = &map_check_positions::MAP_VIEWS;
	// a field stage names its age; the Alternative stage (Kakariko after the fire) is the same area
	assert(map_layout::map_of_stage(views, "KokiriForest_Child", false, 0)!! == view_named("KokiriForest_Child_00"));
	assert(map_layout::map_of_stage(views, "KokiriForest_Adult", true, 0)!! == view_named("KokiriForest_Adult_00"));
	assert(map_layout::map_of_stage(views, "KakarikoVillage_Adult_Alternative", true, 0)!! == view_named("KakarikoVillage_Adult_00"));
	// a stage that doesn't say takes the age the game says (Hyrule Castle has a child map only)
	assert(map_layout::map_of_stage(views, "HyruleCastle", true, 0)!! == view_named("HyruleCastle_Child_00"));
	assert(@catch(map_layout::map_of_stage(views, "HyruleCastle", false, 0)) == map_layout::NO_MAP_OF_STAGE);
	// a dungeon's floor by height (the Deku Tree: 1F from 93.5, 2F from 106.5, 3F from 118), else the nearest
	assert(map_layout::map_of_stage(views, "InsideTheDekuTree", true, 100)!! == view_named("InsideTheDekuTree_1F"));
	assert(map_layout::map_of_stage(views, "InsideTheDekuTree", true, 110)!! == view_named("InsideTheDekuTree_2F"));
	assert(map_layout::map_of_stage(views, "InsideTheDekuTree", true, 500)!! == view_named("InsideTheDekuTree_3F"));
	assert(map_layout::map_of_stage(views, "InsideTheDekuTree", true, -50)!! == view_named("InsideTheDekuTree_B2"));
	// a stage with no map: a boss room, Ganon's tower, nothing at all
	assert(@catch(map_layout::map_of_stage(views, "CrumblingGanonCastle", false, 0)) == map_layout::NO_MAP_OF_STAGE);
	assert(@catch(map_layout::map_of_stage(views, "", true, 0)) == map_layout::NO_MAP_OF_STAGE);
}

fn void a_shop_room_holds_link_near_its_shelves_in_its_own_stage_only() @test
{
	ShopRoom room = { .shop_name = "Market Bazaar", .area = "Market", .x = 22.70f, .y = 102.17f, .z = 16.15f, .radius = 4.91f };
	assert(room.holds("Market_Child", 22.70f, 102.17f, 16.15f));
	assert(room.holds("Market_Child", 25.0f, 101.0f, 19.0f));
	// too far: the Potion Shop next door, the street
	assert(!room.holds("Market_Child", 24.38f, 101.43f, 6.00f));
	assert(!room.holds("Market_Child", 22.70f, 102.17f, 30.0f));
	// another stage at the same numbers
	assert(!room.holds("MarketEntrance_Child", 22.70f, 102.17f, 16.15f));
	assert(!room.holds("Market", 22.70f, 102.17f, 16.15f));
	assert(!room.holds("KokiriForest_Child", 22.70f, 102.17f, 16.15f));
}

fn void the_shop_rooms_are_the_eight_shops_and_none_overlaps_another() @test
{
	assert(map_check_positions::SHOP_ROOMS.len == 8);
	foreach (usz index, room : map_check_positions::SHOP_ROOMS)
	{
		assert(room.radius > map_layout::SHOP_ROOM_MARGIN, "%s", room.shop_name);
		for (usz other_index = index + 1; other_index < map_check_positions::SHOP_ROOMS.len; other_index++)
		{
			ShopRoom other = map_check_positions::SHOP_ROOMS[other_index];
			if (other.area != room.area) continue;
			float dx = other.x - room.x;
			float dy = other.y - room.y;
			float dz = other.z - room.z;
			assert(math::sqrt(dx * dx + dy * dy + dz * dz) > room.radius + other.radius, "%s and %s overlap", room.shop_name, other.shop_name);
		}
	}
}
