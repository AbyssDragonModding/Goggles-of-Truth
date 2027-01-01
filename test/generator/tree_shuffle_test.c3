// Tree Shuffle (0.9.2): which trees are checks and their taken flags (src/game/tree_spots.c3), the autumn leaves
// (src/generator/pickups_autumn_trees.c3), the tree drop's AI (src/generator/pickups_tree_drops.c3), the green twin's
// hash (src/generator/patches_trees.c3) and the setting's switch in the fill. The tests on the game's files are skipped
// without the extracted game.
module goggles::tests::generator::tree_shuffle;
import goggles::game::world, goggles::game::tree_spots;
import goggles::generator::pickups, goggles::generator::patches, goggles::generator::fill, goggles::generator::tunic_colors;
import goggles::formats::ainb, goggles::formats::bntx, goggles::formats::bc1, goggles::formats::sarc, goggles::formats::zstd;
import goggles::settings::settings, goggles::settings::table;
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

<* Loose game file `rel` (a .zs file), decompressed with the game's dictionaries; empty without the game. *>
fn char[] loose_file(Allocator allocator, String rel) @local
{
	String dictionaries_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
	String path = GAME_ROMFS.tconcat(rel);
	if (!fs::exists(dictionaries_path) || !fs::exists(path)) return {};
	zstd::Context context;
	context.init(allocator, fs::read_all(allocator, dictionaries_path)!!)!!;
	defer context.free();
	return context.decompress(allocator, fs::read_all(allocator, path)!!)!!.data;
}

<* The node child plug `place` of node `node` names. *>
fn uint child_of(char[] data, usz node, usz place) @local => ainb::node_plugs(tmem, data, node, ainb::PLUG_KIND_CHILD)!![place].target_node;

fn void the_trees_link_can_roll_into_are_checks_with_a_flag_each() @test => @pool()
{
	assert(tree_spots::is_shuffled_tree("Obj_Tree_A_01"));
	assert(tree_spots::is_shuffled_tree("Obj_Tree_A_02"));
	assert(tree_spots::is_shuffled_tree("Obj_Tree_Tutorial_A_01"));
	assert(!tree_spots::is_shuffled_tree("Obj_Tree_Palm_A_01"));
	assert(!tree_spots::is_shuffled_tree("Obj_Pot_A_01"));
	char[tree_spots::TREE_TAKEN_FLAG_BUFFER_LEN] buffer;
	assert(tree_spots::tree_taken_flag_name(&buffer, 8081385000376875395) == "Rando_TreeTaken_8081385000376875395");
	// the longest placement hash fits
	assert(tree_spots::tree_taken_flag_name(&buffer, 0xFFFF_FFFF_FFFF_FFFF) == "Rando_TreeTaken_18446744073709551615");
	assert(tree_spots::tree_taken_flag(tmem, 13406223599913557) == "Rando_TreeTaken_13406223599913557");
}

fn void the_setting_shuffles_the_trees_only_when_on() @test => @pool()
{
	Location tree = { .kind = TREE, .category = TREE };
	Settings off = settings::defaults();
	assert(!fill::category_shuffled(&off, &tree));
	Settings on = settings::defaults();
	on.set(SHUFFLE_TREES, settings::boolean_value(true));
	assert(fill::category_shuffled(&on, &tree));
	// its item falls to the ground as a pot's does, and an Ice Trap can be there
	assert(fill::is_ground_spot(&tree));
}

fn void green_leaves_turn_autumn_and_the_rest_stays() @test
{
	// leaf green: more red than green afterwards (orange to red), as bright or brighter
	bc1::Rgb8 autumn = pickups::autumn_texel({ 60, 120, 40 });
	assert(autumn[0] > autumn[1] && autumn[1] >= autumn[2], "%d %d %d", autumn[0], autumn[1], autumn[2]);
	// grey bark, white, black and a sky blue: unchanged
	foreach (bc1::Rgb8 kept : (bc1::Rgb8[]){ { 90, 80, 70 }, { 255, 255, 255 }, { 0, 0, 0 }, { 40, 80, 220 } })
	{
		bc1::Rgb8 after = pickups::autumn_texel(kept);
		assert(after == kept, "%d %d %d -> %d %d %d", kept[0], kept[1], kept[2], after[0], after[1], after[2]);
	}
}

fn void the_leaf_textures_get_their_autumn_copies() @test => @pool()
{
	foreach (texture : pickups::AUTUMN_TEXTURES)
	{
		// the copy's name is the same length as the game's: renamed in place, nothing else moves
		assert(texture.game_name.len == texture.autumn_name.len, "%s", texture.game_name);
		char[] original = loose_file(tmem, string::tformat("Tex/%s.bntx.zs", texture.game_name));
		if (!original.ptr) continue;
		char[] autumn = pickups::autumn_leaves_texture(tmem, original, texture)!!;
		bntx::Texture game_texture = bntx::texture_at(original, 0)!!;
		bntx::Texture autumn_texture = bntx::texture_at(autumn, 0)!!;
		// every array layer written again (the billboard holds 4 views; a missing one showed as rainbow noise), each
		// with its whole mip chain: the image is as big as the game's
		assert(autumn_texture.layer_count == game_texture.layer_count && autumn_texture.mip_count == game_texture.mip_count);
		assert(autumn_texture.data_size == game_texture.data_size, "%s: image %d bytes, the game's %d", texture.game_name,
			autumn_texture.data_size, game_texture.data_size);
		for (uint layer = 0; layer < game_texture.layer_count; layer++)
		{
			tunic_colors::Picture before = tunic_colors::decode_layer_level_zero(tmem, original, layer)!!;
			tunic_colors::Picture after = tunic_colors::decode_layer_level_zero(tmem, autumn, layer)!!;
			assert(after.width == before.width && after.height == before.height);
			// fewer green texels than red ones afterwards, and the picture is still the layer's (its see-through
			// texels where the game's are)
			usz green_before = 0;
			usz green_after = 0;
			usz alpha_mismatches = 0;
			foreach (index, texel : before.texels)
			{
				if (texel[1] > texel[0] + 10) green_before++;
				if (after.texels[index][1] > after.texels[index][0] + 10) green_after++;
				if (before.has_alpha && (before.alpha[index] > 127) != (after.alpha[index] > 127)) alpha_mismatches++;
			}
			assert(green_before > 0 && green_after * 4 < green_before, "%s layer %d: %d green texels, %d after",
				texture.game_name, layer, green_before, green_after);
			assert(alpha_mismatches * 100 < before.texels.len, "%s layer %d: %d texels' cut-out moved", texture.game_name,
				layer, alpha_mismatches);
		}
	}
}

fn void a_tree_drop_sets_its_trees_flag_where_it_saves() @test => @pool()
{
	char[] token_ai = pack_file(tmem, "Obj_Token_Gold", "AI/Item_Token_Gold.root.ainb");
	if (!token_ai.ptr) return;
	char[] pot_drop = pickups::pot_drop_ai(tmem, token_ai)!!;
	usz before = ainb::node_count(pot_drop)!!;
	char[] tree_drop = pickups::tree_drop_ai(tmem, pot_drop, "Rando_TreeTaken_42")!!;
	assert(ainb::node_count(tree_drop)!! == before + 2);
	// the flag's node, as the game's own (AgonyStoneReactArea.root): GameDataIndex -1, Value true, the full name
	assert(ainb::node_type_name(tree_drop, before)!! == "OneShotSetNonStructGameDataBool");
	ainb::Param[] names = ainb::node_params(tmem, tree_drop, before, STRING, false)!!;
	assert(names.len == 1 && names[0].name == "GameDataFullName");
	assert(ainb::pool_string(tree_drop, names[0].value)!! == "Rando_TreeTaken_42");
	ainb::Param[] values = ainb::node_params(tmem, tree_drop, before, BOOL, false)!!;
	assert(values.len == 1 && values[0].name == "Value" && values[0].value == 1);
	ainb::Param[] indexes = ainb::node_params(tmem, tree_drop, before, INT, false)!!;
	assert(indexes.len == 1 && indexes[0].name == "GameDataIndex" && indexes[0].value == 0xFFFF_FFFF);
	// the new Simultaneous stands where the save stood, running the flag's node and the save
	uint beside = (uint)before + 1;
	assert(ainb::node_type(tree_drop, beside)!! == ainb::NODE_TYPE_SIMULTANEOUS);
	uint save = child_of(tree_drop, beside, 1);
	assert(ainb::node_type_name(tree_drop, save)!! == "OneShotGoldTokenDeadAfter");
	assert(child_of(tree_drop, beside, 0) == before);
	uint death_check = child_of(tree_drop, ainb::command_root_node(tree_drop, "Root")!!, 0);
	uint save_sequence = child_of(tree_drop, death_check, 0);
	assert(child_of(tree_drop, save_sequence, 0) == beside);
	// once only, and only on a pot drop's AI
	assert(@catch(pickups::tree_drop_ai(tmem, tree_drop, "Rando_TreeTaken_42")) == bytes::INVALID_DATA);
	assert(@catch(pickups::tree_drop_ai(tmem, pack_file(tmem, "Obj_Pot_A_01", "AI/Obj_Pot.root.ainb"), "x")) == bytes::INVALID_DATA);
}

fn void the_green_twin_has_a_placement_hash_of_its_own() @test
{
	ulong first = patches::green_twin_hash(8081385000376875395);
	assert(first != 8081385000376875395);
	assert(first == patches::green_twin_hash(8081385000376875395));
	assert(first != patches::green_twin_hash(13406223599913557));
	assert(patches::green_twin_hash(0) != 0);
}
