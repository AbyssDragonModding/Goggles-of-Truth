// Potsanity's pots that come back until their item is taken (src/generator/pickups_pot_saves.c3), on the game's own
// AI files; skipped without the extracted game.
module goggles::tests::generator::pickups_pot_saves;
import goggles::generator::pickups;
import goggles::formats::ainb, goggles::formats::byml, goggles::formats::sarc, goggles::formats::zstd;
import goggles::core::bytes, goggles::core::fs;

const String GAME_ROMFS @local = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

<* File `file` of actor pack `actor`, decompressed with the game's dictionaries; empty without the game. *>
fn char[] pack_file(Allocator allocator, String actor, String file) @local
{
	String dictionaries_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
	String pack_path = GAME_ROMFS.tconcat("Pack/Actor/").tconcat(actor).tconcat(".pack.zs");
	if (!fs::exists(dictionaries_path) || !fs::exists(pack_path)) return {};
	zstd::Context context;
	context.init(allocator, fs::read_all(allocator, dictionaries_path)!!)!!;
	defer context.free();
	char[] pack = context.decompress(allocator, fs::read_all(allocator, pack_path)!!)!!.data;
	sarc::Entry entry;
	if (!sarc::find_file(allocator, pack, file, &entry)!!) return {};
	return entry.data;
}

<* The node child plug `place` of node `node` names. *>
fn uint child_of(char[] data, usz node, usz place) @local => ainb::node_plugs(tmem, data, node, ainb::PLUG_KIND_CHILD)!![place].target_node;

fn void every_pot_hands_its_save_key_to_its_drop() @test => @pool()
{
	for (int number = 1; number <= 8; number++)
	{
		String pot = string::tformat("Obj_Pot_A_0%d", number);
		char[] pot_ai = pack_file(tmem, pot, "AI/Obj_Pot.root.ainb");
		if (!pot_ai.ptr) continue;
		usz before = ainb::node_count(pot_ai)!!;
		char[] changed = pickups::pot_ai_handing_its_save_key_on(tmem, pot_ai)!!;
		assert(ainb::node_count(changed)!! == before + 4, "%s", pot);
		// the three nodes, chained as the Gold Skulltula's: make -> add the save key -> hand it to the drop
		assert(ainb::node_type_name(changed, before)!! == "QueryGenericMakeOverwriteParam");
		assert(ainb::node_type_name(changed, before + 1)!! == "QueryBlackboardOverwriteParamAddNoRespawnGmdHash");
		assert(ainb::node_type_name(changed, before + 2)!! == "OneShotDropSetOverWriteParam");
		ainb::Param[] key = ainb::node_properties(tmem, changed, before + 1, STRING)!!;
		assert(key.len == 1 && key[0].name == "Key" && ainb::pool_string(changed, key[0].value)!! == "GoldTokenGmdHash");
		ainb::Param[] handed = ainb::node_params(tmem, changed, before + 2, USER_DEFINED, false)!!;
		assert(handed.len == 1 && (handed[0].link & 0xFFFF) == before + 1);
		// the new Simultaneous stands where ExecutePot stood (the root's first child), with it and the hand-over
		uint root = ainb::command_root_node(changed, "Root")!!;
		assert(root == ainb::command_root_node(pot_ai, "Root")!!);
		uint main_node = child_of(pot_ai, root, 0);
		assert(ainb::node_type_name(pot_ai, main_node)!! == "ExecutePot");
		assert(child_of(changed, root, 0) == before + 3);
		assert(ainb::node_type(changed, before + 3)!! == ainb::NODE_TYPE_SIMULTANEOUS);
		assert(child_of(changed, before + 3, 0) == main_node && child_of(changed, before + 3, 1) == before + 2);
		// once only
		assert(@catch(pickups::pot_ai_handing_its_save_key_on(tmem, changed)) == bytes::INVALID_DATA);
	}
}

fn void a_shuffled_grass_bush_hands_its_save_key_to_its_drop() @test => @pool()
{
	// both cuttable bushes run the same AI (the bug bush is a child of the plain one)
	char[] grass_ai = pack_file(tmem, "Obj_Plant_Grass_A_01", "AI/Plant_Grass.root.ainb");
	if (!grass_ai.ptr) return;
	usz before = ainb::node_count(grass_ai)!!;
	char[] changed = pickups::grass_ai_handing_its_save_key_on(tmem, grass_ai)!!;
	assert(ainb::node_count(changed)!! == before + 4);
	assert(ainb::node_type_name(changed, before)!! == "QueryGenericMakeOverwriteParam");
	assert(ainb::node_type_name(changed, before + 1)!! == "QueryBlackboardOverwriteParamAddNoRespawnGmdHash");
	assert(ainb::node_type_name(changed, before + 2)!! == "OneShotDropSetOverWriteParam");
	// the grass has no ExecutePot: the new Simultaneous becomes the Root command's root, beside the old root
	uint old_root = ainb::command_root_node(grass_ai, "Root")!!;
	uint new_root = ainb::command_root_node(changed, "Root")!!;
	assert(new_root == before + 3);
	assert(ainb::node_type(changed, new_root)!! == ainb::NODE_TYPE_SIMULTANEOUS);
	assert(child_of(changed, new_root, 0) == old_root && child_of(changed, new_root, 1) == before + 2);
	// once only
	assert(@catch(pickups::grass_ai_handing_its_save_key_on(tmem, changed)) == bytes::INVALID_DATA);
}

fn void a_pot_drop_saves_its_pot_and_falls() @test => @pool()
{
	char[] token_ai = pack_file(tmem, "Obj_Token_Gold", "AI/Item_Token_Gold.root.ainb");
	if (!token_ai.ptr) return;
	usz before = ainb::node_count(token_ai)!!;
	char[] changed = pickups::pot_drop_ai(tmem, token_ai)!!;
	assert(ainb::node_count(changed)!! == before + 6);
	assert(ainb::node_type_name(changed, before)!! == "ExecuteDropBound");
	assert(ainb::node_type_name(changed, before + 3)!! == "OneShotASPlay");
	// the root runs the token's death check and the drop's moves: a Simultaneous of the fall and the spin check
	uint root = ainb::command_root_node(changed, "Root")!!;
	uint death_check = child_of(changed, root, 0);
	assert(death_check == child_of(token_ai, root, 0));
	uint moves = child_of(changed, root, 1);
	assert(moves == before + 5);
	assert(child_of(changed, moves, 0) == before && child_of(changed, moves, 1) == before + 2);
	assert(child_of(changed, before + 2, 0) == before + 3);
	// dead, whatever the reason: straight to the sequence that saves (OneShotGoldTokenDeadAfter) and signals
	uint save_sequence = child_of(changed, death_check, 0);
	assert(ainb::node_type_name(changed, child_of(changed, save_sequence, 0))!! == "OneShotGoldTokenDeadAfter");
	assert(@catch(pickups::pot_drop_ai(tmem, changed)) == bytes::INVALID_DATA);
}

fn void a_never_saved_death_table_turns_off_every_reasons_save() @test => @pool()
{
	char[] like = { 'Y', 'B', 7, 0 };
	char[] table = pickups::never_saved_death_procedures(tmem, "Work/System/X.gyml", (String[]){ "LifeDepleted", "Drowned" }, "Work/T.gyml", like)!!;
	byml::Dict* read = byml::load_dict(tmem, table)!!;
	assert(read.get_string("$parent")!! == "Work/System/X.gyml" && read.get_string("TableType")!! == "Work/T.gyml");
	byml::Dict* cells = read.get_dict("CellList")!!;
	assert(cells.entries.len() == 2);
	foreach (entry : cells.entries)
	{
		assert(entry.value.dict.get_string("$type")!! == "game__death__DeathReasonProceduresCell");
		assert(!entry.value.dict.get("IsSetGmdRespawnFlagToFalse")!!.is_truthy());
	}
}
