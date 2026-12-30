// Tree Shuffle: what a tree holding a random item drops (0.9.2, written in C3: not in the Zig reference, OotrR or
// Clawshot). A shuffled tree turns green for good once its item is taken (patches_trees), so its drop has to say when
// that is: it sets the tree's own taken flag (game/tree_spots) at the end of its pickup.
//
// The drop is a copy of the item's pot drop (pickups pot_drop_actor: a world pickup that falls, hops and spins as a
// dropped item does, is collected by walking into it, and runs the Gold Skulltula token's AI, which signals the end of
// its item get and then saves what it was handed: pickups_pot_saves). A tree hands it nothing (it has no save key), so
// the copy's AI does one more thing where the token's saves: OneShotSetNonStructGameDataBool, setting the tree's flag
// (tree_drop_ai). The node is set up as the game's own (AgonyStoneReactArea.root sets AgonyStone_ForceReact so:
// GameDataFullName and Value constants, GameDataIndex -1). Only PickedUp waits for that signal in the token's death
// procedures, so an item lost in water or off the map sets nothing, and its tree drops it again the next time its area
// loads, as a gold pot comes back with its item (pickups_pot_saves).
//
// Each shuffled tree has its own flag, so each gets its own drop: "Obj_RandoTreeDrop_<the tree's placement hash>". Its
// pack is the pot drop's with that AI, an AIInfo naming it and an ActorParam naming the AIInfo; its RSDB rows the pot
// drop's (pickups_rows' walk-over copies).
//
// Not tested in-game yet.
module goggles::generator::pickups;
import goggles::formats::ainb, goggles::formats::byml;
import goggles::core::bytes, goggles::generator::patchset, goggles::game::world;

<* A tree drop's name, before its tree's placement hash. *>
const String TREE_DROP_PREFIX = "Obj_RandoTreeDrop_";
<* The token's node that saves what it was handed: the tree's flag is set beside it. *>
const String TREE_DROP_SAVE_NODE @local = "OneShotGoldTokenDeadAfter";
<* The game's node that sets a saved Bool by its full name. *>
const String SET_SAVED_BOOL_NODE @local = "OneShotSetNonStructGameDataBool";

<*
 Pot drop AI `pot_drop_ai` (pickups_pot_saves pot_drop_ai's) that also sets saved Bool `taken_flag` where it saves
 what it was handed: TREE_DROP_SAVE_NODE's place under its parent is taken by a new Simultaneous running it and an
 OneShotSetNonStructGameDataBool (`taken_flag` = true). Refuses (bytes::INVALID_DATA) a file with no such node or
 several, or one already changed.

 @return? bytes::INVALID_DATA
*>
fn char[]? tree_drop_ai(Allocator allocator, char[] pot_drop_ai, String taken_flag)
{
	uint node_total = ainb::node_count(pot_drop_ai)!;
	uint save_node = TREE_DROP_NOT_A_NODE;
	for (usz node = 0; node < node_total; node++)
	{
		String type_name = ainb::node_type_name(pot_drop_ai, node)!;
		if (type_name == SET_SAVED_BOOL_NODE) return bytes::INVALID_DATA~;
		if (type_name == TREE_DROP_SAVE_NODE)
		{
			if (save_node != TREE_DROP_NOT_A_NODE) return bytes::INVALID_DATA~;
			save_node = (uint)node;
		}
	}
	if (save_node == TREE_DROP_NOT_A_NODE) return bytes::INVALID_DATA~;
	TreeDropChildPlace parent = tree_drop_parent_of(pot_drop_ai, save_node)!;

	ushort first = (ushort)node_total;
	ushort set_flag = first;
	ushort beside = first + 1;
	NewNode[2] nodes;
	nodes[0] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = SET_SAVED_BOOL_NODE,
		.properties = { { .type = BOOL, .name = "ExecuteEveryFrame" } },
		.inputs = {
			{ .type = INT, .name = "GameDataIndex", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT, .value = 0xFFFF_FFFF },
			{ .type = BOOL, .name = "Value", .flags = ainb::CONSTANT_INPUT_CHANGED, .value = 1 },
			{ .type = STRING, .name = "GameDataFullName", .flags = ainb::CONSTANT_INPUT_CHANGED, .text = taken_flag },
		},
		.guid = tree_drop_node_guid(0),
	};
	// Simultaneous, as the game's own (EndPolicy and ResultPolicy 0, its children's plugs unnamed)
	nodes[1] = {
		.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
		.properties = { { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy" } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = set_flag, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = (ushort)save_node, .name = "" },
		},
		.guid = tree_drop_node_guid(1),
	};
	char[] changed = ainb::append_nodes(allocator, pot_drop_ai, &nodes)!;
	ainb::set_plug_target_at(changed, parent.node, ainb::PLUG_KIND_CHILD, parent.place, beside)!;
	return changed;
}

<* No node found yet. *>
const uint TREE_DROP_NOT_A_NODE @local = 0xFFFF_FFFF;

<* A child plug: the node holding it and its place among that node's child plugs. *>
struct TreeDropChildPlace @local
{
	usz node;
	usz place;
}

<* The only child plug naming `child` (bytes::INVALID_DATA for none or several). *>
fn TreeDropChildPlace? tree_drop_parent_of(char[] data, uint child) @local => @pool()
{
	TreeDropChildPlace found = { .node = (usz)-1 };
	for (usz node = 0; node < ainb::node_count(data)!; node++)
	{
		foreach (place, plug : ainb::node_plugs(tmem, data, node, ainb::PLUG_KIND_CHILD)!)
		{
			if (plug.target_node != child) continue;
			if (found.node != (usz)-1) return bytes::INVALID_DATA~;
			found = { .node = node, .place = (usz)place };
		}
	}
	if (found.node == (usz)-1) return bytes::INVALID_DATA~;
	return found;
}

<* Added node `place`'s GUID: "GOTTreeShuffleSe", then its place + 1 in the last byte (fixed, so seeds are the same each time). *>
fn char[16] tree_drop_node_guid(usz place) @local
{
	char[16] guid = { 0x47, 0x4F, 0x54, 0x54, 0x72, 0x65, 0x65, 0x53, 0x68, 0x75, 0x66, 0x66, 0x6C, 0x65, 0x53, 0x00 };
	guid[15] = (char)(place + 1);
	return guid;
}

<*
 What the tree with placement hash `placement_hash` drops for `world_actor` (a world-context actor): a copy of the
 item's pot drop that sets the tree's taken flag `taken_flag` once its item is picked up (see the top of this file).
 NO_NAME, logged, when the pot drop isn't one built with the token's AI (there is then no way to keep the tree's item
 from coming back once taken).

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.tree_drop_actor(&self, String world_actor, ulong placement_hash, String taken_flag)
{
	String pot_drop = self.pot_drop_actor(world_actor)!;
	String made_key = self.key_of("tree drop", string::tformat("%d|%s", placement_hash, pot_drop));
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build_tree_drop(pot_drop, placement_hash, taken_flag)!);
	return self.made_for(made_key);
}

<* Builds tree_drop_actor's copy of pot drop `pot_drop`; NO_NAME, logged, when it can't. *>
fn String? PickupCloner.build_tree_drop(&self, String pot_drop, ulong placement_hash, String taken_flag) @private
{
	Allocator a = self.patches.allocator;
	String clone = string::format(self.allocator, "%s%d", TREE_DROP_PREFIX, placement_hash);
	if (!pot_drop.starts_with(DROP_PREFIX)) return self.tree_drop_skipped(clone, pot_drop, "isn't a pot drop of the randomizer's");
	String pot_pack = pack_of(a, pot_drop);
	if (!self.patches.current.has_key(pot_pack)) return self.tree_drop_skipped(clone, pot_drop, "has no pack");
	Latest raw = self.patches.read(pot_pack)!;
	PackFiles files = list_pack_files(a, raw.data)!;
	String pot_param_path = param_of(a, pot_drop);
	String pot_ai_info_path = string::format(a, "AI/AIInfo/%s.engine__actor__AIInfo.bgyml", pot_drop);
	String pot_ai_path = string::format(a, "AI/%s.root.ainb", pot_drop);
	char[]? param_bytes = files.get(pot_param_path);
	char[]? ai_info_bytes = files.get(pot_ai_info_path);
	char[]? pot_ai = files.get(pot_ai_path);
	if (catch param_bytes, ai_info_bytes, pot_ai) return self.tree_drop_skipped(clone, pot_drop, "has no AI of its own");
	char[]? drop_ai = tree_drop_ai(a, pot_ai, taken_flag);
	if (catch drop_ai) return self.tree_drop_skipped(clone, pot_drop, "has an AI laid out unlike a pot drop's");

	NewFileList add;
	add.init(a);
	SizeEntryList entries;
	entries.init(a);
	// the AI, its AIInfo, and the ActorParam naming that AIInfo (everything else is the pot drop's)
	String ai_path = string::format(a, "AI/%s.root.ainb", clone);
	add.push({ .name = ai_path, .data = drop_ai });
	entries.push({ .path = ai_path, .size = self.new_param_size(ai_path, pot_ai_path, drop_ai.len, pot_ai.len) });
	Dict* ai_info = byml::load_dict(a, ai_info_bytes)!;
	ai_info.put("RootAIRef", byml::string_value(string::format(a, "Work/AI/Root/%s.root.ain", clone)));
	char[] new_ai_info = dump_like(a, ai_info, ai_info_bytes)!;
	String ai_info_path = string::format(a, "AI/AIInfo/%s.engine__actor__AIInfo.bgyml", clone);
	add.push({ .name = ai_info_path, .data = new_ai_info });
	entries.push({ .path = ai_info_path, .size = self.new_param_size(ai_info_path, pot_ai_info_path, new_ai_info.len, ai_info_bytes.len) });
	Dict* param = byml::load_dict(a, param_bytes)!;
	param.ensure_dict("Components").put("AIInfoRef", byml::string_value(string::format(a, "?%s", ai_info_path)));
	char[] new_param = dump_like(a, param, param_bytes)!;
	String new_param_path = param_of(a, clone);
	add.push({ .name = new_param_path, .data = new_param });
	entries.push({ .path = new_param_path, .size = self.new_param_size(new_param_path, pot_param_path, new_param.len, param_bytes.len) });

	char[] data = rebuild_with(a, raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, clone), data, data, raw.dictionary, true)!;
	String clone_key = pack_key(a, clone);
	entries.push({ .path = clone_key, .size = self.new_size(clone_key, pack_key(a, pot_drop), length_delta(data.len, raw.data.len)) });
	// the pot drop's own entry is new this run too: when it has none, the rupee's
	SizeEntry* last = entries.get_ref(entries.len() - 1);
	if (!last.size.known) last.size = self.new_size(clone_key, pack_key(a, TEMPLATE_ACTOR), (long)data.len);
	self.set_sizes(entries.array_view(), false);
	self.auto_rows.push({ .clone = clone, .src = self.keep_text(pot_drop) });
	return clone;
}

<* Logs why tree drop `clone` couldn't be made from pot drop `pot_drop`, and returns NO_NAME. *>
fn String PickupCloner.tree_drop_skipped(&self, String clone, String pot_drop, String why) @private
{
	self.progress.log("warning: no tree drop %s: pot drop %s %s", clone, pot_drop, why);
	return NO_NAME;
}
