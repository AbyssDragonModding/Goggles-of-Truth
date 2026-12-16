// Tests for goggles::generator::ammo_drops (src/generator/ammo_drops.c3): ammo drops give three times as much.
module goggles::tests::generator::ammo_drops;
import goggles::generator::ammo_drops, goggles::generator::patchset, goggles::generator::pickups;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::restbl;
import goggles::game::world;
import goggles::core::progress, goggles::core::fs;
import std::io;

const String GAME_ROMFS @local = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

fn void a_bundle_gives_three_times_as_many() @test => @pool()
{
	// Obj_ArrowBundle_Small: a bundle of 3 arrows
	byml::Dict* arrows = byml::dict_create(tmem);
	arrows.put("IsBundle", byml::bool_value(true));
	arrows.put("BundleActor", byml::string_value("Work/Actor/Item_Arrow_Normal.engine__actor__ActorParam.gyml"));
	arrows.put("BundleActorNum", byml::int_value(3));
	assert(ammo_drops::triple_amount(arrows)!! == 9);
	assert(arrows.get_int("BundleActorNum")!! == 9);
	assert(arrows.get_string("BundleActor")!! == "Work/Actor/Item_Arrow_Normal.engine__actor__ActorParam.gyml");
}

fn void a_single_bomb_becomes_a_bundle_of_three() @test => @pool()
{
	// Obj_Bomb: one Item_Bomb, not a bundle; made one the way Obj_DekuSeed is
	byml::Dict* bomb = byml::dict_create(tmem);
	bomb.put("IsBundle", byml::bool_value(false));
	bomb.put("PouchActor", byml::string_value("Work/Actor/Item_Bomb.engine__actor__ActorParam.gyml"));
	bomb.put("EnableStock", byml::bool_value(true));
	assert(ammo_drops::triple_amount(bomb)!! == 3);
	assert(bomb.get_int("IsBundle")!! == 1);
	assert(bomb.get_string("BundleActor")!! == "Work/Actor/Item_Bomb.engine__actor__ActorParam.gyml");
	assert(bomb.get_int("BundleActorNum")!! == 3);
	assert(bomb.get_int("EnableStock")!! == 0);
	assert(bomb.get_string("MaxNumGameData")!! == "" && bomb.get_string("SmallBagActor")!! == "");

	// neither: left as it is
	byml::Dict* other = byml::dict_create(tmem);
	other.put("IsBundle", byml::bool_value(true));
	assert(@catch(ammo_drops::triple_amount(other)) == patchset::NOT_AS_EXPECTED);
}

<* The amount pickup `actor`'s parameters give in pack `pack_actor`, as patched: BundleActorNum of a bundle, else 1. *>
fn int amount_in_pack(PatchSet* patches, String pack_actor, String actor) @local
{
	Latest pack = patches.read(ammo_drops::pack_path_of(tmem, pack_actor))!!;
	String param_path = ammo_drops::param_path_of(tmem, actor);
	foreach (file : sarc::list_files(tmem, pack.data)!!)
	{
		if ((String)file.name != param_path) continue;
		byml::Dict* param = byml::load(tmem, file.data)!!.root.as_dict()!!;
		if ((param.get_int("IsBundle") ?? 0) == 0) return 1;
		return (int)param.get_int("BundleActorNum")!!;
	}
	unreachable("no parameters for %s in %s", actor, pack_actor);
}

fn int amount_in(PatchSet* patches, String actor) @local => amount_in_pack(patches, actor, actor);

<* Pickup `actor`'s row in the item table (RSDB PouchActorInfo), as patched. *>
fn byml::Dict* item_table_row(World* game_world, PatchSet* patches, String actor) @local
{
	String table_path = game_world.find(tmem, "RSDB", "PouchActorInfo")!!;
	byml::Array* rows = byml::load(tmem, patches.read(table_path)!!.data)!!.root.as_array()!!;
	byml::Dict* row = pickups::find_row(rows, actor);
	assert(row != null, "no row for %s", actor);
	return row;
}

fn void the_games_ammo_pickups_give_three_times_their_amount() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("ammo_drops_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 1024 * 1024);
	defer keep_arena.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(&keep_arena, &scratch, game_world);
	defer patches.free();
	@pool()
	{
		String table_path = game_world.find(&keep_arena, "System/Resource", "ResourceSizeTable")!!;
		Restbl sizes = restbl::parse(&keep_arena, patches.read(table_path)!!.data)!!;
		defer sizes.free();
		patches.end_step();

		// the game's own amounts (dump: Pack/Actor/<pickup>.pack's PouchContentParam)
		String[7] actors = { "Obj_Bomb", "Obj_Bombchu", "Obj_ArrowBundle_Small", "Obj_ArrowBundle_Medium", "Obj_ArrowBundle_Large", "Obj_DekuSeed", "Obj_DekuNut" };
		int[7] usual = { 1, 5, 3, 5, 10, 3, 1 };
		foreach (index, actor : actors) assert(amount_in(&patches, actor) == usual[index], "%s", actor);
		String bomb_param = ammo_drops::param_path_of(tmem, "Obj_Bomb");
		uint bomb_size_before = sizes.get_size(bomb_param) ?? 0;

		assert(ammo_drops::triple_ammo_drops(game_world, &patches, &sizes, &quiet)!! == actors.len);
		patches.end_step();
		foreach (index, actor : actors) assert(amount_in(&patches, actor) == usual[index] * 3, "%s", actor);
		// the pouch's own packs hold the same parameters, and the game may read theirs (0.9.0 test FEAT090AMMO3: a
		// dropped bomb still gave one): they are tripled too; the chests' arrows keep their amount
		assert(amount_in_pack(&patches, "Pouch_Bomb", "Obj_Bomb") == 3);
		assert(amount_in_pack(&patches, "Pouch_Bombchu", "Obj_Bombchu") == 15);
		assert(amount_in_pack(&patches, "Pouch_DekuNut", "Obj_DekuNut") == 3);
		assert(amount_in_pack(&patches, "TBox_ArrowBundle_Small", "Obj_ArrowBundle_Small") == 3);
		// the item table's rows, which are what the game counts (0.9.0 tests FEAT090AMMO3 AM1/AM2: a dropped bomb gave
		// one with only the parameters changed)
		foreach (index, actor : actors)
		{
			byml::Dict* row = item_table_row(game_world, &patches, actor);
			assert(row.get_int("BundleActorNum")!! == (int128)(usual[index] * 3), "%s", actor);
			assert((row.get_string("BundleActor") ?? "").len > 0, "%s", actor);
		}
		byml::Dict* bomb_row = item_table_row(game_world, &patches, "Obj_Bomb");
		assert(bomb_row.get_string("BundleActor")!! == "Work/Actor/Item_Bomb.engine__actor__ActorParam.gyml");
		assert(!bomb_row.contains("PouchStockable") && !bomb_row.contains("MaxNumGameData") && !bomb_row.contains("SmallBagActor"));
		// the chests' arrows keep theirs
		assert(item_table_row(game_world, &patches, "TBox_ArrowBundle_Small").get_int("BundleActorNum")!! == 3);
		// the bomb's parameters grew (it became a bundle): its resource size entry, if listed, grew too
		if (bomb_size_before > 0) assert(sizes.get_size(bomb_param)!! > bomb_size_before);
	};
}
