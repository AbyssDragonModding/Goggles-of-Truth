// Rocksanity (game/world is_small_lift_rock, generator/pickups_rocks.c3, the fill's ROCK category): the setting, the
// rocks the game scan finds, the brown rock's AI and texture. The tests that read the game return early without the
// extracted romfs.
module goggles::tests::generator::rock_shuffle;
import goggles::generator::fill, goggles::generator::pickups, goggles::generator::tunic_colors;
import goggles::game::world;
import goggles::logic::logic;
import goggles::settings::settings, goggles::settings::table;
import goggles::formats::ainb, goggles::formats::sarc, goggles::formats::zstd;
import goggles::core::bytes, goggles::core::fs, goggles::core::progress;
import std::io;

const String GAME_ROMFS @local = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

<* Loose file `rel` of the romfs, decompressed with the game's dictionaries; empty without the game. *>
fn char[] game_file(Allocator allocator, String rel) @local
{
	String dictionaries_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
	String path = GAME_ROMFS.tconcat(rel);
	if (!fs::exists(dictionaries_path) || !fs::exists(path)) return {};
	zstd::Context context;
	context.init(allocator, fs::read_all(allocator, dictionaries_path)!!)!!;
	defer context.free();
	return context.decompress(allocator, fs::read_all(allocator, path)!!)!!.data;
}

<* File `file` of actor pack `actor`; empty without the game. *>
fn char[] pack_file(Allocator allocator, String actor, String file) @local
{
	char[] pack = game_file(allocator, string::tformat("Pack/Actor/%s.pack.zs", actor));
	if (!pack.ptr) return {};
	sarc::Entry entry;
	if (!sarc::find_file(allocator, pack, file, &entry)!!) return {};
	return entry.data;
}

<* The node child plug `place` of node `node` names. *>
fn uint child_of(char[] data, usz node, usz place) @local => ainb::node_plugs(tmem, data, node, ainb::PLUG_KIND_CHILD)!![place].target_node;

fn void only_the_plain_small_rock_is_a_rock_check() @test
{
	assert(world::is_small_lift_rock("Obj_LiftRock_A_01"));
	// the bug rock, the rock that can't be lifted, the silver boulder and the huge rocks stay as they are
	foreach (other : (String[]){ "Obj_LiftRock_A_02", "Obj_LiftRock_A_03", "Obj_LiftRock_B_01", "Obj_LiftRock_C_01", "Obj_Pot_A_01" })
	{
		assert(!world::is_small_lift_rock(other), "%s", other);
	}
	assert(world::Kind.ROCK.tag_name() == "rock" && world::Category.ROCK.tag_name() == "rock");
}

fn void rock_shuffle_is_off_by_default_and_shuffles_the_rocks() @test
{
	Settings st = settings::defaults();
	assert(!st.flag(SHUFFLE_ROCKS));
	Location rock = { .kind = ROCK, .category = ROCK, .region = "KokiriForest", .ages = { .child = true } };
	assert(!fill::category_shuffled(&st, &rock));
	st.set(SHUFFLE_ROCKS, settings::boolean_value(true));
	assert(fill::category_shuffled(&st, &rock));
	// its item lies in the world once the rock breaks: a progressive item there is its line's own pickup
	assert(fill::is_ground_spot(&rock));
	assert(fill::can_give_progressive(&st, &rock));
	// the presets since 0.9.2: Expert and Hell shuffle the rocks, the others don't
	foreach (&preset : table::PRESETS)
	{
		bool shuffles_rocks = preset.name == "Expert" || preset.name == "Hell";
		assert(settings::apply_preset(settings::defaults(), preset).flag(SHUFFLE_ROCKS) == shuffles_rocks, "%s", preset.name);
	}
	// the settings string keeps it
	String text = settings::to_string(tmem, &st);
	Settings read_back = settings::from_string(tmem, text)!!;
	assert(read_back.flag(SHUFFLE_ROCKS));
}

fn void a_rock_needs_only_its_area_at_its_age() @test
{
	// lifting a small rock takes nothing: its rule is its area's, at the rock's age
	Location rock = { .kind = ROCK, .category = ROCK, .region = "HyruleField", .ages = { .adult = true },
		.id = "stage:HyruleField:1" };
	ItemTable items;
	LocationRule rule = fill::location_rule_for(&rock, &items);
	assert(rule.kind == OVERWORLD);
	assert(rule.overworld.adult && !rule.overworld.child && !rule.overworld.is_gs && !rule.overworld.bean_gs);
}

fn void a_brown_texel_is_darker_and_brown() @test
{
	char[3] grey = { 150, 150, 150 };
	char[3] brown = pickups::brown_rock_texel(grey);
	// red over green over blue: brown
	assert(brown[0] > brown[1] && brown[1] > brown[2]);
	float before = tunic_colors::luminosity_of({ tunic_colors::unit_of(grey[0]), tunic_colors::unit_of(grey[1]), tunic_colors::unit_of(grey[2]) });
	float after = tunic_colors::luminosity_of({ tunic_colors::unit_of(brown[0]), tunic_colors::unit_of(brown[1]), tunic_colors::unit_of(brown[2]) });
	assert(after < before * 0.6f, "%f -> %f", before, after);
	// the copy's names keep the game's lengths (renamed in place)
	assert(pickups::brown_rock_name(tmem, "Obj_LiftRock_A_01") == "ActorRockShuffleRock_A_01");
	String albedo = pickups::brown_rock_texture_name(tmem, "MT_Rock_LiftRock_A_01_Alb");
	assert(albedo == "MT_Rock_BrwnRock_A_01_Alb" && albedo.len == "MT_Rock_LiftRock_A_01_Alb".len);
}

fn void the_rock_models_name_one_albedo_and_it_tints_brown() @test => @pool()
{
	char[] model = game_file(tmem, "Model/Obj_Rock_A.Obj_LiftRock_A_01.bfres.zs");
	if (!model.ptr)
	{
		io::printn("rock_shuffle_test: extracted romfs not found, skipped");
		return;
	}
	assert(pickups::rock_albedo_named_in(tmem, model) == "MT_Rock_LiftRock_A_01_Alb");
	char[] fracture = game_file(tmem, "Model/Obj_Rock_A.Obj_LiftRock_A_01_fracture.bfres.zs");
	assert(pickups::rock_albedo_named_in(tmem, fracture) == "MT_Rock_LiftRock_A_01_Alb");

	char[] texture = game_file(tmem, "Tex/MT_Rock_LiftRock_A_01_Alb.bntx.zs");
	char[] brown = pickups::brown_rock_texture_data(tmem, texture)!!;
	tunic_colors::Picture game_picture = tunic_colors::decode_level_zero(tmem, texture)!!;
	tunic_colors::Picture brown_picture = tunic_colors::decode_level_zero(tmem, brown)!!;
	assert(brown_picture.width == game_picture.width && brown_picture.height == game_picture.height);
	double[3] game_sum;
	double[3] brown_sum;
	foreach (index, texel : game_picture.texels)
	{
		for (usz channel = 0; channel < 3; channel++)
		{
			game_sum[channel] += texel[channel];
			brown_sum[channel] += brown_picture.texels[index][channel];
		}
	}
	double count = (double)game_picture.texels.len;
	io::printfn("rock_shuffle_test: rock albedo average %.0f %.0f %.0f, brown %.0f %.0f %.0f",
		game_sum[0] / count, game_sum[1] / count, game_sum[2] / count, brown_sum[0] / count, brown_sum[1] / count, brown_sum[2] / count);
	// brown on average, and darker than the game's rock
	assert(brown_sum[0] > brown_sum[1] && brown_sum[1] > brown_sum[2]);
	assert(brown_sum[0] + brown_sum[1] + brown_sum[2] < game_sum[0] + game_sum[1] + game_sum[2]);
}

fn void a_rock_hands_its_save_key_to_its_drop() @test => @pool()
{
	char[] rock_ai = pack_file(tmem, "Obj_LiftRock_A_01", "AI/Obj_LiftRock.root.ainb");
	if (!rock_ai.ptr) return;
	usz before = ainb::node_count(rock_ai)!!;
	char[] changed = pickups::rock_ai_handing_its_save_key_on(tmem, rock_ai)!!;
	assert(ainb::node_count(changed)!! == before + 4);
	// the three nodes, chained as the Gold Skulltula's: make -> add the save key -> hand it to the drop
	assert(ainb::node_type_name(changed, before)!! == "QueryGenericMakeOverwriteParam");
	assert(ainb::node_type_name(changed, before + 1)!! == "QueryBlackboardOverwriteParamAddNoRespawnGmdHash");
	assert(ainb::node_type_name(changed, before + 2)!! == "OneShotDropSetOverWriteParam");
	ainb::Param[] key = ainb::node_properties(tmem, changed, before + 1, STRING)!!;
	assert(key.len == 1 && key[0].name == "Key" && ainb::pool_string(changed, key[0].value)!! == "GoldTokenGmdHash");
	// the Root command starts at the new Simultaneous: the rock's own root beside the hand-over
	uint old_root = ainb::command_root_node(rock_ai, "Root")!!;
	assert(ainb::command_root_node(changed, "Root")!! == before + 3);
	assert(ainb::node_type(changed, before + 3)!! == ainb::NODE_TYPE_SIMULTANEOUS);
	assert(child_of(changed, before + 3, 0) == old_root && child_of(changed, before + 3, 1) == before + 2);
	// once only
	assert(@catch(pickups::rock_ai_handing_its_save_key_on(tmem, changed)) == bytes::INVALID_DATA);
}

fn void the_game_scan_finds_the_rocks_after_every_other_location() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("rock_shuffle_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	usz rocks = 0;
	sz first_rock = game_world.locations.len();
	sz last_rock = 0;
	foreach (index, &location : game_world.locations)
	{
		if (location.kind != ROCK)
		{
			// the rocks come after every location Zig knew, so a seed with Rocksanity off places every item as
			// before; only the other 0.9.2 spots (grass bushes, trees) come after them
			assert(rocks == 0 || location.kind == GRASS || location.kind == TREE || location.kind == COW, "%s after a rock", location.name);
			continue;
		}
		if (rocks == 0) first_rock = index;
		last_rock = index;
		rocks++;
		assert(location.category == ROCK && !location.has_dungeon() && location.stage_refs.len > 0);
		// overworld rocks: each age's file places its own, named like the pots
		assert(location.name.contains(" Child Rock ") || location.name.contains(" Adult Rock "), "%s", location.name);
		assert(game_world.items.is_junk(location.vanilla), "%s holds %s", location.name, game_world.items.name(location.vanilla));
	}
	assert(rocks == 154, "%d rocks", rocks);
	assert(game_world.locations[first_rock].name == "Death Mountain Crater Adult Rock 1");
	assert(game_world.locations[last_rock].name == "Zora River Child Rock 8");
}
