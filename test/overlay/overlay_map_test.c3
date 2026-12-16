// Tests for the overlay's Map window (in development): its model part (src/overlay/overlay_map.c3), the C layout the
// view reads (overlay_library's MapSpot), and its switch in overlay_settings.toml. The model's folders are under the
// system's temporary folder; the user's real game, emulator and save folders are never read or written.
module goggles::tests::overlay::overlay_map;
import goggles::overlay::overlay_model, goggles::overlay::overlay_library;
import goggles::core::fs, goggles::core::seedchecklist;
import goggles::platform::env, goggles::platform::overlay_settings;
import goggles::formats::png;
import goggles::game::map_check_positions, goggles::game::mapimages;
import std::io, std::time, std::math;
import goggles::platform::game_memory, goggles::game::map_layout;

const String KOKIRI_SWORD_CHEST = "Kokiri Forest Chest 1";
const String DEKU_MAP_CHEST = "Great Deku Tree Chest 1 (room 0)";

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_overlay_map_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

fn void write_test_file(String path, char[] bytes) @local
{
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, bytes)!!;
}

<* The index of the view whose picture is `image_name`. *>
fn usz view_named(String image_name) @local
{
	foreach (usz index, view : map_check_positions::MAP_VIEWS)
	{
		if (view.image_name == image_name) return index;
	}
	unreachable("no view %s", image_name);
}

<* The spot of map `map_index` whose check is `check_index`, as the view gets it. *>
fn MapSpotView? spot_of_check(OverlayModel* model, usz map_index, usz check_index) @local
{
	for (usz spot_number = 0; spot_number < model.map_spot_count(map_index); spot_number++)
	{
		MapSpotView spot = model.map_spot(map_index, spot_number)!!;
		if (spot.check_index == check_index) return spot;
	}
	return NOT_FOUND~;
}

<* The index of the check named `location_name` in the model's checklist. *>
fn usz check_named(OverlayModel* model, String location_name) @local
{
	foreach (usz index, check : model.checklist.checks)
	{
		if (check.location_name == location_name) return index;
	}
	unreachable("no check %s", location_name);
}

fn void spots_show_their_checks_done_and_follow_the_check_done_last() @test => @pool()
{
	String root = make_scratch_folder("follow");
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "GogglesOfTruth_MAP");
	write_test_file(fs::join(tmem, seed_folder, "spoiler.json"), string::tformat(
		"{\"seed\": \"1\", \"locations\": {\"%s\": \"Hookshot\", \"%s\": \"Bow\"}}", KOKIRI_SWORD_CHEST, DEKU_MAP_CHEST));
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer model.free();

	// without a checklist: every map and spot is there, no spot has a check
	usz kokiri_forest = view_named("KokiriForest_Child_00");
	usz deku_tree_2f = view_named("InsideTheDekuTree_2F");
	assert(model.map_count() == map_check_positions::MAP_VIEWS.len);
	assert(model.map_name(tmem, kokiri_forest) == "Kokiri Forest (child)");
	assert(model.map_spot_count(kokiri_forest) > 10);
	MapSpotView unmatched = model.map_spot(kokiri_forest, 0)!!;
	assert(unmatched.check_index == overlay_model::NO_CHECK && !unmatched.done);
	assert(!@ok(model.map_spot(kokiri_forest, model.map_spot_count(kokiri_forest))));

	// the checklist loads (refresh_status follows every load): its checks are matched by name, nothing moves
	model.checklist = seedchecklist::load_from_seed_folder(mem, seed_folder, null)!!;
	model.has_checklist = true;
	model.refresh_status();
	usz sword_check = check_named(&model, KOKIRI_SWORD_CHEST);
	usz deku_check = check_named(&model, DEKU_MAP_CHEST);
	MapSpotView sword_spot = spot_of_check(&model, kokiri_forest, sword_check)!!;
	assert(!sword_spot.done && sword_spot.icon == CHEST);
	assert(sword_spot.x > 0 && sword_spot.x < 1 && sword_spot.y > 0 && sword_spot.y < 1);
	assert(model.map.selected_map == 0);
	// Follow is on Link at first (a minimap); here it follows the last check
	assert(model.map.follow == LINK);
	model.update({ .kind = SET_MAP_FOLLOW, .index = MapFollow.LAST_CHECK.ordinal });

	// a check marked done: its spot is done, and Follow shows its map
	model.update({ .kind = TOGGLE_CHECK, .index = deku_check });
	assert(spot_of_check(&model, deku_tree_2f, deku_check)!!.done);
	assert(model.map.selected_map == deku_tree_2f);
	// the player picks a map; Follow off keeps it when another check is done
	model.update({ .kind = SELECT_MAP, .index = kokiri_forest });
	assert(model.map.selected_map == kokiri_forest);
	model.update({ .kind = SET_MAP_FOLLOW, .index = MapFollow.NOTHING.ordinal });
	model.update({ .kind = SELECT_MAP, .index = deku_tree_2f });
	model.update({ .kind = TOGGLE_CHECK, .index = sword_check });
	assert(model.map.selected_map == deku_tree_2f);
	assert(spot_of_check(&model, kokiri_forest, sword_check)!!.done);
	// Follow on again: the next check done brings its map (the Kokiri Sword chest's child map, the first of its two)
	model.update({ .kind = SET_MAP_FOLLOW, .index = MapFollow.LAST_CHECK.ordinal });
	model.update({ .kind = TOGGLE_CHECK, .index = sword_check });
	assert(!spot_of_check(&model, kokiri_forest, sword_check)!!.done);
	model.update({ .kind = TOGGLE_CHECK, .index = sword_check });
	assert(model.map.selected_map == kokiri_forest);
	// a map past the last is ignored
	model.update({ .kind = SELECT_MAP, .index = map_check_positions::MAP_VIEWS.len });
	assert(model.map.selected_map == kokiri_forest);
}

fn void a_maps_picture_is_read_from_the_map_cache_one_at_a_time() @test => @pool()
{
	String root = make_scratch_folder("picture");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	OverlayModel model;
	model.init(mem, { .variables = &variables, .app_dir = root }, root)!!;
	defer model.free();
	usz kokiri_forest = view_named("KokiriForest_Child_00");
	// no randomizer folder known, then no picture in its cache
	assert(!@ok(model.map_picture(kokiri_forest)));
	model.app_folder = root.copy(mem);
	assert(!@ok(model.map_picture(kokiri_forest)));
	// a 2 x 1 picture in cache/map_images
	char[8] pixels = { 255, 0, 0, 255, 0, 0, 255, 128 };
	char[] png_file = png::encode_rgba(tmem, &pixels, 2, 1);
	String folder = mapimages::cache_folder(tmem, root);
	write_test_file(string::tformat("%s/KokiriForest_Child_00.png", folder), png_file);
	write_test_file(string::tformat("%s/KokiriForest_Adult_00.png", folder), png_file);
	DecodedPicture picture = model.map_picture(kokiri_forest)!!;
	assert(picture.width == 2 && picture.height == 1 && (String)picture.pixels == (String)(char[])&pixels);
	assert(model.map.has_picture && model.map.picture_map == kokiri_forest);
	// another map's picture replaces it; one past the last is none
	DecodedPicture adult = model.map_picture(view_named("KokiriForest_Adult_00"))!!;
	assert(adult.width == 2 && model.map.picture_map == view_named("KokiriForest_Adult_00"));
	assert(!@ok(model.map_picture(map_check_positions::MAP_VIEWS.len)));
}

fn usz offset_in(void* value, void* member) @local => (usz)member - (usz)value;

fn void the_views_map_types_keep_their_c_layout() @test
{
	$if usz::size == 8:
		overlay_library::Settings settings;
		// in the padding before hotkey_index, after the Notes switch: the size and the other offsets stay
		assert(offset_in(&settings, &settings.show_map_window) == 5);
		assert(overlay_library::Settings::size == 40 && offset_in(&settings, &settings.menu_hotkey_index) == 16);
		overlay_library::MapSpot spot;
		assert(overlay_library::MapSpot::size == 24);
		assert(offset_in(&spot, &spot.icon) == 8 && offset_in(&spot, &spot.done) == 12);
		assert(offset_in(&spot, &spot.hidden) == 13 && offset_in(&spot, &spot.check_index) == 16);
	$endif
	// the legend's names and the messages' numbers
	assert(overlay_library::map_icon_name_of(0).str_view() == "Chest");
	assert(overlay_library::map_icon_name_of(-1).str_view() == "");
	assert(overlay_library::message_of(overlay_library::MESSAGE_SELECT_MAP, 3, false)!!.kind == SELECT_MAP);
	assert(overlay_library::message_of(overlay_library::MESSAGE_SET_MAP_FOLLOW, 2, false)!!.index == 2);
	$if usz::size == 8:
		overlay_library::MapPlayer player;
		assert(offset_in(&player, &player.x) == 4 && offset_in(&player, &player.facing) == 12);
	$endif
}

<* The Map window's switch: off by default, written only when on, so files without it read as before. *>
fn void the_map_window_switch_is_off_by_default_and_written_only_when_on() @test => @pool()
{
	assert(!overlay_settings::DEFAULTS.show_map_window);
	DString hidden = overlay_settings::DEFAULTS.to_text(tmem);
	assert(!hidden.str_view().contains("show_map_window"));
	OverlaySettings shown = overlay_settings::DEFAULTS;
	shown.show_map_window = true;
	DString text = shown.to_text(tmem);
	assert(text.str_view().contains("show_map_window = true\n"));
	assert(overlay_settings::from_text(tmem, text.str_view()).show_map_window);
	assert(!overlay_settings::from_text(tmem, hidden.str_view()).show_map_window);
	// from the view and back
	overlay_library::Settings from_view = { .show_map_window = true };
	assert(overlay_library::overlay_settings_from(&from_view).show_map_window);
}

<*
 The Map window's icon size: 3.5x by default and then not written (files keep reading as before), written once
 changed, kept within 1x to 6x when read, and carried from the view and back.
*>
fn void the_map_icon_size_defaults_to_three_and_a_half_and_is_kept_within_its_range() @test => @pool()
{
	assert(overlay_settings::DEFAULTS.map_icon_scale == 3.5f);
	DString default_text = overlay_settings::DEFAULTS.to_text(tmem);
	assert(!default_text.str_view().contains("map_icon_scale"));
	assert(overlay_settings::from_text(tmem, default_text.str_view()).map_icon_scale == 3.5f);

	OverlaySettings smaller = overlay_settings::DEFAULTS;
	smaller.map_icon_scale = 1.5f;
	DString smaller_text = smaller.to_text(tmem);
	assert(smaller_text.str_view().contains("map_icon_scale = 1.50\n"));
	assert(overlay_settings::from_text(tmem, smaller_text.str_view()).map_icon_scale == 1.5f);

	assert(overlay_settings::from_text(tmem, "[overlay]\nmap_icon_scale = 40\n").map_icon_scale == 6.0f);
	assert(overlay_settings::from_text(tmem, "[overlay]\nmap_icon_scale = 0\n").map_icon_scale == 1.0f);

	overlay_library::Settings from_view = { .map_icon_scale = 2.0f };
	OverlaySettings back = overlay_library::overlay_settings_from(&from_view);
	assert(back.map_icon_scale == 2.0f);
}

<* Link's place as the game would read it: standing at `x` `y` `z` on stage `stage`. *>
fn PlayerPlace place_at(String stage, float x, float y, float z, bool childhood = true) @local
{
	PlayerPlace place = { .x = x, .y = y, .z = z, .facing = 0, .childhood = childhood, .stage_length = stage.len };
	place.stage_text[:stage.len] = stage[..];
	return place;
}

fn void the_map_follows_link_and_shows_where_he_is() @test
{
	OverlayModel model;
	usz kokiri_forest = view_named("KokiriForest_Child_00");
	usz deku_tree_2f = view_named("InsideTheDekuTree_2F");
	// before anything is read: unknown
	assert(model.player_on_map(kokiri_forest).unknown);
	// in Kokiri Forest, at the Kokiri Sword's chest: its map, Link where the chest's spot is
	CheckMapSpot sword_chest;
	foreach (spot : map_check_positions::CHECK_MAP_SPOTS)
	{
		if (spot.location_name == KOKIRI_SWORD_CHEST && spot.map_index == kokiri_forest) sword_chest = spot;
	}
	model.map.show_player_place(place_at("KokiriForest_Child", sword_chest.x, 0, sword_chest.z));
	assert(model.map.selected_map == kokiri_forest);
	MapPlayerView player = model.player_on_map(kokiri_forest);
	assert(player.on_map && !player.unknown);
	PicturePoint chest_point = map_check_positions::MAP_VIEWS[kokiri_forest].picture_point(sword_chest.x, sword_chest.z);
	assert(player.x == chest_point.x && player.y == chest_point.y);
	// not on another map
	assert(!model.player_on_map(deku_tree_2f).on_map && !model.player_on_map(deku_tree_2f).unknown);
	// a dungeon floor by height
	model.map.show_player_place(place_at("InsideTheDekuTree", -36, 110, 18));
	assert(model.map.selected_map == deku_tree_2f);
	// a house: no map, the map shown stays
	model.map.show_player_place(place_at("LinkHouse", 0, 0, 0));
	assert(model.map.player_map == overlay_model::NO_MAP && model.map.selected_map == deku_tree_2f);
	assert(!model.player_on_map(deku_tree_2f).on_map);
	// Follow on the last check, or nothing: Link's map isn't shown by itself
	model.update({ .kind = SET_MAP_FOLLOW, .index = MapFollow.NOTHING.ordinal });
	model.map.show_player_place(place_at("KokiriForest_Child", sword_chest.x, 0, sword_chest.z));
	assert(model.map.selected_map == deku_tree_2f);
	assert(model.player_on_map(kokiri_forest).on_map);
	// degrees; 0 faces up the picture (the arrow's (sin, cos) of half a turn), 90 faces left
	float up = overlay_model::facing_radians(0.0f);
	assert(math::abs(math::sin(up)) < 0.0001f && math::abs(math::cos(up) + 1.0f) < 0.0001f);
	float left = overlay_model::facing_radians(90.0f);
	assert(math::abs(math::sin(left) + 1.0f) < 0.0001f && math::abs(math::cos(left)) < 0.0001f);
}
