// Tests for goggles::generator::longshot_vines (src/generator/longshot_vines.c3).
//
// longshot_vines.zig has no tests of its own, and the patch reads the game through a World, so both tests need the
// extracted romfs (skipped when it is missing, so the suite runs on any computer). The SHA-256 of each emitted stage
// file is what a throwaway program built from the frozen longshot_vines.zig (release 0.8.9) emitted for the romfs;
// test/generator/door_test.c3 runs the same patch through more scenarios (a second run, a damaged stage file, a
// stage file without the wall).
module goggles::tests::generator::longshot_vines;
import goggles::generator::longshot_vines;
import goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::byml;
import goggles::core::hash;
import goggles::core::fs;
import goggles::core::progress;
import std::io, std::math;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String CHILD_FIELD = "Banc/HyruleField/HyruleField_Child_Dynamic.bcett.byml.zs";
const String ADULT_FIELD = "Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs";
<* Zig's emitted (unpacked) stage files for the romfs. *>
const String ZIG_CHILD_FIELD_SHA256 = "4837042afd2679ef45cd15dbb62a8e1e6e901886d9ea952b330bf60db8e481f7";
const String ZIG_ADULT_FIELD_SHA256 = "ed0c44f4b571bf4b1e016fdf53d5bf7140ab068ebbadd0d93ebb006baf4fbdab";

fn void both_walls_read_the_longshot_flag_as_in_zig() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("longshot_vines_test: extracted romfs not found, skipped");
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

	assert(longshot_vines::patch(game_world, &patches, &quiet)!! == 2);
	patches.end_step();
	assert(patches.current.len() == 2);

	String[2] stage_files = { CHILD_FIELD, ADULT_FIELD };
	String[2] zig_digests = { ZIG_CHILD_FIELD_SHA256, ZIG_ADULT_FIELD_SHA256 };
	foreach (index, stage_file : stage_files)
	{
		Patched patched = patches.current.get(stage_file)!!;
		assert(patched.compressed && patched.dictionary == "bcett.byml.zsdic");
		char[64] digest = hash::hex_lower(hash::sha256_digest(patched.data));
		assert((String)digest[..] == zig_digests[index]);

		// the one wall now reads the Longshot's IsGet flag, still negated
		@pool()
		{
			usz walls = 0;
			foreach (value : byml::load_dict(tmem, patched.data)!!.get_array("Actors")!!.items)
			{
				Dict* actor = value.dict;
				if ((actor.get_string("Gyaml") ?? "") != "FldObj_AirWall_Hookshot") continue;
				Dict*? presence = actor.get_dict("Presence");
				if (catch presence) continue;
				if ((presence.get_string("FlagName") ?? "") != "IsGet.Item_Longshot") continue;
				assert(presence.get("IsNegation")!!.is_truthy());
				walls++;
			}
			assert(walls == 1);
		};
	}
}

fn void a_second_run_finds_no_wall_and_changes_nothing() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("longshot_vines_test: extracted romfs not found, skipped");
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

	assert(longshot_vines::patch(game_world, &patches, &quiet)!! == 2);
	patches.end_step();
	char[] child_after_first = patches.current.get(CHILD_FIELD)!!.data;
	// the walls no longer read the chest's flag: nothing to change, and the first run's files stay
	assert(longshot_vines::patch(game_world, &patches, &quiet)!! == 0);
	assert(patches.current.get(CHILD_FIELD)!!.data.ptr == child_after_first.ptr);
}

<* How many `wall_actor`s of a stage file's Actors have a negated Presence reading `flag`, and the Translate of the
   last one found (in `wall_position`). *>
fn usz negated_walls_reading(char[] stage_data, String wall_actor, String flag, double[3]* wall_position) @local
{
	usz walls = 0;
	@pool()
	{
		foreach (value : byml::load_dict(tmem, stage_data)!!.get_array("Actors")!!.items)
		{
			Dict* actor = value.dict;
			if ((actor.get_string("Gyaml") ?? "") != wall_actor) continue;
			Dict*? presence = actor.get_dict("Presence");
			if (catch presence) continue;
			if ((presence.get_string("FlagName") ?? "") != flag) continue;
			assert(presence.get("IsNegation")!!.is_truthy());
			Array* translate = actor.get_array("Translate")!!;
			foreach (axis, coordinate : translate.items) (*wall_position)[axis] = coordinate.as_float()!!;
			walls++;
		}
	};
	return walls;
}

fn void the_water_temple_gate_switch_wall_reads_the_iron_boots_flag() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("longshot_vines_test: extracted romfs not found, skipped");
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

	// the game's adult stage: the wall sits on the gate's hookshot switch (0.9.0 report: the switch never lit up for
	// the Hookshot until the Ice Cavern had been reached), and is gone only past the quest's Ice Cavern step
	double[3] wall_position;
	char[] adult_original = patches.read(ADULT_FIELD)!!.data;
	assert(negated_walls_reading(adult_original, "FldObj_AirWall_All", "SageOfWater_IsAfter_Step03_Exp", &wall_position) == 1);
	// Obj_LakeHrl_SwitchHit_A_01, in HyruleField_Adult_Static: (-183.7911, 109.26, 497.0583)
	assert(math::abs(wall_position[0] - -183.7911) < 1.0 && math::abs(wall_position[1] - 109.26) < 1.0
		&& math::abs(wall_position[2] - 497.0583) < 1.0);

	// after the vines (as patches.c3 runs them), both stage files: the wall reads the Iron Boots' IsGet flag
	assert(longshot_vines::patch(game_world, &patches, &quiet)!! == 2);
	assert(longshot_vines::open_water_temple_gate_switch(game_world, &patches, &quiet)!! == 2);
	patches.end_step();
	foreach (stage_file : (String[]){ CHILD_FIELD, ADULT_FIELD })
	{
		char[] patched = patches.current.get(stage_file)!!.data;
		assert(negated_walls_reading(patched, "FldObj_AirWall_All", "SageOfWater_IsAfter_Step03_Exp", &wall_position) == 0);
		assert(negated_walls_reading(patched, "FldObj_AirWall_All", "IsGet.Armor_Adult_HeavyBoot", &wall_position) == 1);
		// the vines' wall kept its own change
		assert(negated_walls_reading(patched, "FldObj_AirWall_Hookshot", "IsGet.Item_Longshot", &wall_position) == 1);
	}
	// a second run finds nothing left to change
	assert(longshot_vines::open_water_temple_gate_switch(game_world, &patches, &quiet)!! == 0);
}
