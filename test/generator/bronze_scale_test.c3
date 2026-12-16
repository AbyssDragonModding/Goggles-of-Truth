// Tests for goggles::generator::bronze_scale (src/generator/bronze_scale.c3, new in 0.9.0: no Zig counterpart):
// the pause menu entry, the swim check put in front of Link's swim action, and the bronze tint, each on the game's own
// files. Tests that read the game's romfs (GAME_ROMFS) return early when it is missing, so the suite runs on any
// computer.
module goggles::tests::generator::bronze_scale;
import goggles::generator::bronze_scale, goggles::generator::pickups, goggles::generator::patchset;
import goggles::core::progress, goggles::logic::progressive;
import goggles::formats::ainb, goggles::formats::byml, goggles::formats::sarc, goggles::formats::zstd, goggles::formats::bntx;
import goggles::core::bytes, goggles::core::fs;
import std::collections::list, std::math;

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

<* The actor names the pause menu's scale button lists, highest first. *>
fn String[] scale_button_items(char[] table) @local
{
	byml::Document document = byml::load(tmem, table)!!;
	List{String} names;
	names.tinit();
	foreach (button : document.root.dict.get_array("CollectArray")!!.items)
	{
		if ((button.dict.get_string("BtnName") ?? "") != "Pa_Scales_00") continue;
		foreach (item : button.dict.get_array("Actor")!!.items) names.push(item.dict.get_string("ActorShort")!!);
	}
	return names.array_view();
}

fn void the_scale_button_gets_the_bronze_scale_last() @test => @pool()
{
	char[] table = read_romfs_file(tmem, "UI/Pouch/PouchTable/PouchTable.game__ui__PouchTable.bgyml");
	if (!table.ptr) return;
	String[] game_items = scale_button_items(table);
	assert(game_items.len == 2 && game_items[0] == "Item_Scale_Gold" && game_items[1] == "Item_Scale_Silver");
	char[] with_bronze = bronze_scale::pause_menu_with_bronze_scale(tmem, table)!!;
	String[] items = scale_button_items(with_bronze);
	assert(items.len == 3 && items[0] == "Item_Scale_Gold" && items[1] == "Item_Scale_Silver" && items[2] == "Item_Scale_Bronze");
	// once only
	assert(@catch(bronze_scale::pause_menu_with_bronze_scale(tmem, with_bronze)) == bytes::INVALID_DATA);
}

<* The child plugs of node `index`, as "target name" pairs joined by commas. *>
fn String children_of(char[] data, usz index) @local
{
	DString text = dstring::temp();
	foreach (plug_index, plug : ainb::node_plugs(tmem, data, index, ainb::PLUG_KIND_CHILD)!!)
	{
		text.appendf("%s%d %s", plug_index ? ", " : "", plug.target_node, plug.name);
	}
	return text.str_view();
}

<*
 The swim action keeps its root (the game's swim selector: 0.9.0's first version made a BoolSelector the root, and
 the game crashed in deep water) and its 31 nodes; the selector's Wait and Move plugs point at a Simultaneous that runs
 the game's state beside the Bronze Scale check.
*>
fn void the_swim_states_check_for_the_bronze_scale() @test => @pool()
{
	char[] pack = read_compressed_romfs_file(tmem, "Pack/Actor/Player_Base.pack.zs");
	if (!pack.ptr) return;
	sarc::Entry swim_file;
	assert(sarc::find_file(tmem, pack, bronze_scale::SWIM_ACTION_FILE, &swim_file)!!);
	char[] original = swim_file.data;
	assert(ainb::node_count(original)!! == 31 && ainb::command_root_node(original, "Root")!! == 2);
	String game_children = "1 Wait, 4 Move, 8 Clamber, 11 Damage, 14 Dive, 18 Sink, 20 BootsChange, 22 Dash, 25 StandUp, 28 StepOn";
	assert(children_of(original, 2) == game_children, "%s", children_of(original, 2));

	char[] checked = bronze_scale::swim_action_with_check(tmem, original)!!;
	assert(ainb::node_count(checked)!! == 41);
	assert(ainb::command_root_node(checked, "Root")!! == 2);
	assert(ainb::node_type_name(checked, 2)!! == "SelectorPlayerSwimSelector");
	String checked_children = "33 Wait, 37 Move, 8 Clamber, 11 Damage, 14 Dive, 18 Sink, 20 BootsChange, 22 Dash, 25 StandUp, 28 StepOn";
	assert(children_of(checked, 2) == checked_children, "%s", children_of(checked, 2));
	// the game's states themselves are untouched
	for (usz node = 0; node < 31; node++)
	{
		if (node == 2) continue;
		assert(children_of(checked, node) == children_of(original, node), "node %d", node);
		assert(ainb::node_type_name(checked, node)!! == ainb::node_type_name(original, node)!!, "node %d", node);
	}

	// the shared flag: IsGet's member Item_Scale_Bronze
	assert(ainb::node_type_name(checked, 31)!! == "QueryGetGameDataBool");
	ainb::Param[] names = ainb::node_params(tmem, checked, 31, STRING, false)!!;
	assert(names.len == 1 && ainb::pool_string(checked, names[0].value)!! == "Item_Scale_Bronze");
	ainb::Param[] parents = ainb::node_params(tmem, checked, 31, USER_DEFINED, false)!!;
	assert(parents.len == 1 && parents[0].link == 32);
	assert(ainb::node_type_name(checked, 32)!! == "QueryGetNonStructGameDataStruct");
	ainb::Param[] structures = ainb::node_params(tmem, checked, 32, STRING, false)!!;
	assert(ainb::pool_string(checked, structures[0].value)!! == "IsGet");
	ushort[] flag_queries = ainb::node_query_places(tmem, checked, 31)!!;
	assert(flag_queries.len == 1 && flag_queries[0] == 1);

	// each checked state: Simultaneous (the game's state, the check), BoolSelector (True: nothing, False: the kill)
	foreach (state_index, game_state : (uint[]){ 1, 4 })
	{
		uint wrapper = 33 + 4 * (uint)state_index;
		assert(ainb::node_type(checked, wrapper)!! == ainb::NODE_TYPE_SIMULTANEOUS);
		assert(children_of(checked, wrapper) == string::tformat("%d , %d ", game_state, wrapper + 1), "%s", children_of(checked, wrapper));
		uint selector = wrapper + 1;
		assert(ainb::node_type(checked, selector)!! == ainb::NODE_TYPE_BOOL_SELECTOR);
		assert(children_of(checked, selector) == string::tformat("%d True, %d False", wrapper + 2, wrapper + 3));
		ainb::Plug[] inputs = ainb::node_plugs(tmem, checked, selector, ainb::PLUG_KIND_GENERIC)!!;
		assert(inputs.len == 1 && inputs[0].target_node == 31 && inputs[0].name == "Input");
		ainb::Param[] input = ainb::node_params(tmem, checked, selector, BOOL, false)!!;
		assert(input.len == 1 && input[0].link == 31);
		ushort[] selector_queries = ainb::node_query_places(tmem, checked, selector)!!;
		assert(selector_queries.len == 1 && selector_queries[0] == 0);
		assert(ainb::node_type_name(checked, (usz)wrapper + 2)!! == "ExecuteGenericDummyAction");
		// the kill: his life plus -9999
		assert(ainb::node_type_name(checked, (usz)wrapper + 3)!! == "OneShotLifeSetOwnLife");
		ainb::Param[] life = ainb::node_params(tmem, checked, (usz)wrapper + 3, INT, false)!!;
		assert(life.len == 2 && life[0].name == "SetType" && life[0].value == 0);
		assert(life[1].name == "SetValue" && (int)life[1].value == bronze_scale::LIFE_TAKEN);
	}
	// once only
	assert(@catch(bronze_scale::swim_action_with_check(tmem, checked)) == bytes::INVALID_DATA);

	// the adult's and the child's packs hold the same file, so they get the same result
	foreach (other : (String[]){ "Pack/Actor/Player_Adult.pack.zs", "Pack/Actor/Player_Child.pack.zs" })
	{
		char[] other_pack = read_compressed_romfs_file(tmem, other);
		sarc::Entry other_file;
		assert(sarc::find_file(tmem, other_pack, bronze_scale::SWIM_ACTION_FILE, &other_file)!!);
		assert(mem::equals(bronze_scale::swim_action_with_check(tmem, other_file.data)!!, checked));
	}
}

fn void the_silver_scale_texture_is_tinted_bronze() @test => @pool()
{
	char[] silver = read_compressed_romfs_file(tmem, "Tex/Mt_Item_Scale_Silver_Alb.bntx.zs");
	if (!silver.ptr) return;
	bntx::Texture original = bntx::texture_at(silver, 0)!!;
	char[] bronze = bronze_scale::tinted_texture(tmem, silver)!!;
	bntx::Texture tinted = bntx::texture_at(bronze, 0)!!;
	assert(tinted.format == bntx::FORMAT_BC1_SRGB);
	assert(tinted.width == original.width && tinted.height == original.height && tinted.mip_count == original.mip_count);
	assert((String)tinted.name == "Mt_Item_Scale_Silver_Alb");
	// the first block's two end colors: red over green over blue, as bronze is (RGB565, little-endian)
	foreach (endpoint : (usz[]){ 0, 2 })
	{
		ushort color = bytes::u16_at(bronze, (sz)tinted.data_offset + (sz)endpoint)!!;
		uint red = color >> 11;
		uint green = (color >> 5) & 63;
		uint blue = color & 31;
		assert(red * 2 > green && green > blue * 2, "%x", color);
	}
	// the icon has see-through texels: BC3 keeps them
	char[] icon = read_compressed_romfs_file(tmem, "UI/Tex/Icon/Item_Scale_Silver.bntx.zs");
	assert(bntx::texture_at(bronze_scale::tinted_texture(tmem, icon)!!, 0)!!.format == bntx::FORMAT_BC3_SRGB);
}

<*
 Lying in the world, the Bronze Scale and the Progressive Scale that shows it rest a little higher than the Silver
 Scale's height puts them; the Silver Scale and the Ladder, which also rests like it, stay where they were.
*>
fn void the_bronze_scale_alone_rests_higher_than_the_silver_scale() @test
{
	DynamicArenaAllocator keep;
	keep.init(mem, 64 * 1024);
	defer keep.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(&keep, &scratch, null);
	defer patches.free();
	Progress quiet = progress::silent();
	PickupCloner cloner;
	cloner.init(null, &patches, null, &quiet);
	defer cloner.free();

	// as bronze_scale.build, then ladder.build and progressive_pickups, do it
	cloner.lift_more(progressive::BRONZE_SCALE_ACTOR, bronze_scale::BRONZE_SCALE_EXTRA_LIFT);
	cloner.rest_like(progressive::BRONZE_SCALE_ACTOR, bronze_scale::SILVER_SCALE_ACTOR);
	cloner.rest_like("Item_Ladder", bronze_scale::SILVER_SCALE_ACTOR);
	cloner.rest_like("Item_Prog_Scale", progressive::BRONZE_SCALE_ACTOR);

	// stored as a float: compared within a millionth, not bit for bit with the constant
	double bronze_lift = bronze_scale::BRONZE_SCALE_EXTRA_LIFT;
	assert(bronze_lift > 0);
	assert(math::abs(cloner.measured_extra_lift(progressive::BRONZE_SCALE_ACTOR) - bronze_lift) < 1e-6);
	assert(math::abs(cloner.measured_extra_lift("Item_Prog_Scale") - bronze_lift) < 1e-6);
	assert(cloner.measured_extra_lift(bronze_scale::SILVER_SCALE_ACTOR) == 0);
	assert(cloner.measured_extra_lift("Item_Ladder") == 0);
}
