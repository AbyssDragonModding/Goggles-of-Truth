// Tests for goggles::generator::ladder (src/generator/ladder.c3, new in 0.9.0: no Zig counterpart): the climb check
// put in Link's state schedulers, on the game's own files. Tests that read the game's romfs (GAME_ROMFS) return early
// when it is missing, so the suite runs on any computer.
module goggles::tests::generator::ladder;
import goggles::generator::ladder, goggles::generator::pickups, goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::ainb, goggles::formats::sarc, goggles::formats::zstd, goggles::formats::byml, goggles::formats::restbl;
import goggles::core::bytes, goggles::core::fs, goggles::core::progress;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

<* The romfs file at `relative_path` (allocated with `allocator`), or an empty slice when it or the romfs is missing. *>
fn char[] read_romfs_file(Allocator allocator, String relative_path) @local
{
	String path = GAME_ROMFS.tconcat(relative_path);
	if (!fs::exists(path)) return {};
	return fs::read_all(allocator, path)!!;
}

<* A zstd-compressed romfs file, decompressed with the game's dictionaries; empty when missing. *>
fn char[] read_compressed_romfs_file(Allocator allocator, String relative_path) @local
{
	char[] dictionaries = read_romfs_file(allocator, "Pack/ZsDic.pack.zs");
	char[] compressed = read_romfs_file(allocator, relative_path);
	if (!dictionaries.ptr || !compressed.ptr) return {};
	zstd::Context context;
	context.init(allocator, dictionaries)!!;
	defer context.free();
	return context.decompress(allocator, compressed)!!.data;
}

<* The node child plug `name` of node `index` leads to, or -1. *>
fn int child_named(char[] data, usz index, String name) @local
{
	foreach (plug : ainb::node_plugs(tmem, data, index, ainb::PLUG_KIND_CHILD)!!)
	{
		if (plug.name == name) return (int)plug.target_node;
	}
	return -1;
}

<* The node whose child plugs include `name` (the scheduler's selector), or -1. *>
fn int selector_with(char[] data, String name) @local
{
	uint total = ainb::node_count(data)!!;
	for (uint node = 0; node < total; node++) if (child_named(data, node, name) >= 0) return (int)node;
	return -1;
}

<*
 Both climb schedulers get the check: each plug that keeps Link climbing (the wall climb's Climb and ClimbLadder, the
 ladder climb's ClimbLadder) now leads to a BoolSelector on IsGet.Item_Ladder, whose True branch is the game's climb
 (verb 70 for Climb, 71 for ClimbLadder) and whose False branch is the selector's own Fall (verb 33: Link lets go).
 The other plugs and the game's nodes are untouched, the three packs get the same files, and a file is checked once
 only.
*>
fn void every_climb_lets_go_without_the_ladder() @test => @pool()
{
	char[] pack = read_compressed_romfs_file(tmem, "Pack/Actor/Player_Base.pack.zs");
	if (!pack.ptr) return;
	usz total_plugs = 0;
	foreach (scheduler : ladder::CLIMB_SCHEDULERS)
	{
		sarc::Entry entry;
		assert(sarc::find_file(tmem, pack, scheduler, &entry)!!, "%s", scheduler);
		char[] original = entry.data;
		uint game_nodes = ainb::node_count(original)!!;
		ladder::CheckedScheduler checked = ladder::scheduler_with_check(tmem, original)!!;
		// the ladder climb only goes on as a ladder climb; the wall climb can turn into one
		usz expected_plugs = scheduler.contains("climbladder") ? 1 : 2;
		assert(checked.plugs == expected_plugs, "%s: %d", scheduler, checked.plugs);
		total_plugs += checked.plugs;
		assert(ainb::node_count(checked.data)!! == game_nodes + 2 + (uint)expected_plugs);
		assert(ainb::node_type_name(checked.data, game_nodes)!! == "QueryGetGameDataBool");
		ainb::Param[] names = ainb::node_params(tmem, checked.data, game_nodes, STRING, false)!!;
		assert(names.len == 1 && ainb::pool_string(checked.data, names[0].value)!! == "Item_Ladder");
		assert(ainb::node_type_name(checked.data, (usz)game_nodes + 1)!! == "QueryGetNonStructGameDataStruct");

		foreach (plug_name : ladder::CLIMB_PLUGS)
		{
			int selector = selector_with(original, plug_name);
			if (selector < 0) continue;
			int game_start = child_named(original, (usz)selector, plug_name);
			int check = child_named(checked.data, (usz)selector, plug_name);
			assert(check >= (int)game_nodes, "%s %s", scheduler, plug_name);
			assert(ainb::node_type(checked.data, (usz)check)!! == ainb::NODE_TYPE_BOOL_SELECTOR);
			assert(child_named(checked.data, (usz)check, "True") == game_start);
			int without_ladder = child_named(checked.data, (usz)check, "False");
			assert(without_ladder == child_named(original, (usz)selector, "Fall"), "%s", scheduler);
			ainb::Param[] fall = ainb::node_params(tmem, checked.data, (usz)without_ladder, INT, false)!!;
			assert(fall.len == 1 && fall[0].value == 33);
			ainb::Param[] input = ainb::node_params(tmem, checked.data, (usz)check, BOOL, false)!!;
			assert(input.len == 1 && input[0].link == game_nodes);
			// the game's climb sets verb 70 (a wall, vine or fence) or 71 (a ladder)
			ainb::Param[] verb = ainb::node_params(tmem, checked.data, (usz)game_start, INT, false)!!;
			assert(verb.len == 1 && verb[0].name == "ActionVerb" && verb[0].value == (plug_name == "Climb" ? 70 : 71));
		}
		// the game's nodes keep their plugs, but for the climb plugs
		for (uint node = 0; node < game_nodes; node++)
		{
			ainb::Plug[] before = ainb::node_plugs(tmem, original, node, ainb::PLUG_KIND_CHILD)!!;
			ainb::Plug[] after = ainb::node_plugs(tmem, checked.data, node, ainb::PLUG_KIND_CHILD)!!;
			assert(before.len == after.len);
			foreach (index, plug : before)
			{
				if (plug.name == "Climb" || plug.name == "ClimbLadder") continue;
				assert(after[index].target_node == plug.target_node && after[index].name == plug.name);
			}
		}
		// once only
		assert(@catch(ladder::scheduler_with_check(tmem, checked.data)) == bytes::INVALID_DATA, "%s", scheduler);

		foreach (other : (String[]){ "Pack/Actor/Player_Adult.pack.zs", "Pack/Actor/Player_Child.pack.zs" })
		{
			char[] other_pack = read_compressed_romfs_file(tmem, other);
			sarc::Entry other_entry;
			assert(sarc::find_file(tmem, other_pack, scheduler, &other_entry)!!);
			assert(mem::equals(ladder::scheduler_with_check(tmem, other_entry.data)!!.data, checked.data));
		}
	}
	assert(total_plugs == 3, "%d", total_plugs);
}

<*
 The Ladder turns in Link's hands: the scenery ladder has no animations, so it takes the Silver Scale's (animate_like):
 its animation set (the common item AS, whose Rotate_GetDemo every chest plays), their files in its pack, and its
 ActorInfo row's AnimationResources (Item_Common_Animation, which turns the Root bone the ladder has).
*>
fn void the_ladder_turns_in_links_hands_with_the_silver_scales_animations() @test
{
	if (!fs::exists(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator keep;
	keep.init(mem, 1024 * 1024);
	defer keep.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(&keep, &scratch, game_world);
	defer patches.free();
	String size_table_rel = game_world.find(&keep, "System/Resource", "ResourceSizeTable")!!;
	Restbl size_table = restbl::parse(&keep, patches.read(size_table_rel)!!.data)!!;
	defer size_table.free();
	patches.end_step();

	PickupCloner cloner;
	cloner.init(game_world, &patches, &size_table, &quiet);
	defer cloner.free();
	cloner.animate_like(world::LADDER_ACTOR, "Item_Scale_Silver");
	cloner.key_item(world::LADDER_ACTOR, "Land_Kokiri_LadderWood_A")!!;
	cloner.finish()!!;
	patches.end_step();
	@pool()
	{
		PackFiles files = pickups::list_pack_files(tmem, patches.read(pickups::pack_of(tmem, world::LADDER_ACTOR))!!.data)!!;
		Dict* param = byml::load_dict(tmem, files.get(pickups::param_of(tmem, world::LADDER_ACTOR))!!)!!;
		Dict* components = param.get_dict("Components")!!;
		String animation_param = "Component/AnimationParam/Item_Scale_Silver.engine__component__AnimationParam.bgyml";
		assert(components.get_string("ASRef")!! == "?AS/Item_Common.root.asb");
		assert(components.get_string("ASInfoRef")!! == "?Component/ASInfo/Item_GetDemo.engine__component__ASInfo.bgyml");
		assert(components.get_string("AnimationRef")!! == "?".tconcat(animation_param));
		assert(files.has(animation_param));
		assert(files.has("Component/ASInfo/Item_GetDemo.engine__component__ASInfo.bgyml"));

		String rows_rel = game_world.find(tmem, "RSDB", "ActorInfo")!!;
		Array* rows = byml::load(tmem, patches.read(rows_rel)!!.data)!!.root.as_array()!!;
		Dict* row = pickups::find_row(rows, world::LADDER_ACTOR);
		assert(row != null);
		Array* resources = row.get_array("AnimationResources")!!;
		assert(resources.len() == 2);
		assert(resources.items[0].as_dict()!!.get_string("ModelProjectName")!! == "Item_Common_Animation");
		assert(resources.items[1].as_dict()!!.get_string("ModelProjectName")!! == "Item_Scale_Silver_Animation");
		// at least the Silver Scale's memory, for its animations
		Dict* silver = pickups::find_row(rows, "Item_Scale_Silver");
		assert(row.get("InstanceHeapSize")!!.as_int()!! >= silver.get("InstanceHeapSize")!!.as_int()!!);
	};
}
