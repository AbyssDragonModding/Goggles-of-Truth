// Potsanity: a pot that comes back until its item is taken (0.9.2, written in C3: not in the Zig reference, OotrR or
// Clawshot). Every pot holding a random item is a gold pot (pickups_gold_pots) that behaves as the game's Gold
// Skulltula does with its token.
//
// How the game does it for a Gold Skulltula (dump, 0.9.2 research):
// - the Skulltula's AI (Enemy_Skulltula_Gold.utility.root) runs QueryGenericMakeOverwriteParam ->
//   QueryBlackboardOverwriteParamAddNoRespawnGmdHash {Key = GoldTokenGmdHash} -> OneShotDropSetOverWriteParam: what it
//   drops is created with blackboard value GoldTokenGmdHash set to the Skulltula's own save key;
// - its death procedures (Enemy_Skulltula_Gold's DeathReasonProcedures table) set IsSetGmdRespawnFlagToFalse false: a
//   killed Skulltula saves nothing, so it is back the next time its area loads;
// - its token (Item_Token_Gold.root) waits until its item get ends (its DeathParam: PickedUp, IsWaitForSignal), then
//   runs OneShotGoldTokenDeadAfter, which saves the key it was handed: the Skulltula is gone for good.
//
// A gold pot does the same:
// - its AI is the pot's (Obj_Pot.root) with those three nodes beside its ExecutePot (pot_ai_handing_its_save_key_on);
// - its death procedures are the pot's with IsSetGmdRespawnFlagToFalse false for every reason (a new table,
//   System/CombinationDataTableData/Potsanity_<the pot's table>), so breaking it, throwing it into water or lava or off
//   the map saves nothing;
// - it is NoRespawn (as the Skulltula), and patches makes its save key permanent and takes it off the area's pot
//   resets (gamedata::change_pot_key_resets, unlink_item_spots_from_pot_resets), so once saved it stays gone;
// - its item falls out as a world pickup whose AI is the token's (pot_drop_ai): it saves the pot's key at the end of
//   its pickup (on any death that waits for the signal: rupees die for another reason than the token's), and falls,
//   hops and spins as a dropped item does (DropItem.root's ExecuteDropBound and Rotate_Obj in place of the token's
//   ExecuteKeepStandingPosture: the token's AI alone floats where it appears, test report FEAT086POTK).
//
// So the pot and its item are back each time the area loads until the item is picked up, whatever the item (a Piece
// of Heart, a token, a key, a progressive item, junk), and the Checklist tab's Track save sees the pot's key once it is.
// Not tested in-game yet.
module goggles::generator::pickups;
import goggles::formats::ainb, goggles::formats::byml;
import goggles::core::bytes, goggles::generator::flows, goggles::generator::patchset, goggles::game::world;
import std::collections::list;

<* No place found yet. *>
const usz USZ_NONE @local = (usz)-1;

<* The command the pot's and the token's AI start from. *>
const String AI_ROOT_COMMAND @local = "Root";
<* The blackboard key the Skulltula hands its save key on under, which the token reads. *>
const String DROP_SAVE_KEY_BLACKBOARD_KEY @local = "GoldTokenGmdHash";
<* The class of the overwrite parameter the three nodes pass along. *>
const String OVERWRITE_PARAM_CLASS @local = "bb::OverwriteParam";
<* The pot's node its three nodes run beside (they become a Simultaneous with it, in its place). *>
const String POT_MAIN_NODE @local = "ExecutePot";
<* The node of the token's AI that keeps it upright where it floats, and the dropped items' fall that replaces it. *>
const String TOKEN_POSTURE_NODE @local = "ExecuteKeepStandingPosture";
const String DROP_FALL_NODE @local = "ExecuteDropBound";
<* The token's node that saves the key it was handed, and the dropped items' spin (DropItem.root's ASCommand). *>
const String TOKEN_SAVE_NODE @local = "OneShotGoldTokenDeadAfter";
const String DROP_SPIN_ANIMATION @local = "Rotate_Obj";
<* The death procedures' setting that saves the save key on death, and the cells' type. *>
const String SAVES_ON_DEATH_SETTING @local = "IsSetGmdRespawnFlagToFalse";
const String DEATH_CELL_TYPE @local = "game__death__DeathReasonProceduresCell";
<* A gold pot's death procedures table: this, then the pot's own table's name. *>
const String NEVER_SAVED_TABLE_PREFIX @local = "Potsanity_";

<*
 Pot AI `pot_ai` (Obj_Pot.root) with the Gold Skulltula's three nodes that hand its save key to what it drops,
 run beside its POT_MAIN_NODE: a new Simultaneous takes that node's place under its parent, with it and the three
 nodes as children. Refuses (bytes::INVALID_DATA) a file with no such node, or one already changed.

 @return? bytes::INVALID_DATA
*>
fn char[]? pot_ai_handing_its_save_key_on(Allocator allocator, char[] pot_ai)
{
	uint node_total = ainb::node_count(pot_ai)!;
	uint main_node = NOT_A_NODE;
	for (usz node = 0; node < node_total; node++)
	{
		String type_name = ainb::node_type_name(pot_ai, node)!;
		if (type_name == "OneShotDropSetOverWriteParam") return bytes::INVALID_DATA~;
		if (type_name == POT_MAIN_NODE)
		{
			if (main_node != NOT_A_NODE) return bytes::INVALID_DATA~;
			main_node = (uint)node;
		}
	}
	if (main_node == NOT_A_NODE) return bytes::INVALID_DATA~;
	ChildPlace parent = parent_of(pot_ai, main_node)!;
	return ai_handing_its_save_key_on_beside(allocator, pot_ai, main_node, &parent);
}

<*
 Grass Patch Shuffle (0.9.2): bush AI `grass_ai` (Plant_Grass.root) with the Gold Skulltula's three nodes that hand
 its save key to what it drops. The bush's AI has no long-running node like the pot's ExecutePot under a parent
 (its Root command starts at an Element_SplitTiming that runs as long as the bush stands), so the new Simultaneous
 takes the root's place, with the old root and the three nodes as children. Refuses (bytes::INVALID_DATA) a file
 with no Root command, or one already changed.

 @return? bytes::INVALID_DATA
*>
fn char[]? grass_ai_handing_its_save_key_on(Allocator allocator, char[] grass_ai)
{
	uint node_total = ainb::node_count(grass_ai)!;
	for (usz node = 0; node < node_total; node++)
	{
		if (ainb::node_type_name(grass_ai, node)! == "OneShotDropSetOverWriteParam") return bytes::INVALID_DATA~;
	}
	ushort root = ainb::command_root_node(grass_ai, AI_ROOT_COMMAND)!;
	return ai_handing_its_save_key_on_beside(allocator, grass_ai, root, null);
}

<*
 AI `ai` with the three save-key nodes run beside node `main_node`: a new Simultaneous with both takes `main_node`'s
 place, in child plug `parent` or, when `parent` is null, as the Root command's root.

 @return? bytes::INVALID_DATA
*>
fn char[]? ai_handing_its_save_key_on_beside(Allocator allocator, char[] ai, uint main_node, ChildPlace* parent) @local
{
	uint node_total = ainb::node_count(ai)!;
	ushort first = (ushort)node_total;
	ushort make_param = first;
	ushort add_save_key = first + 1;
	ushort hand_on = first + 2;
	ushort beside = first + 3;
	NewNode[4] nodes;
	nodes[0] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "QueryGenericMakeOverwriteParam",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = { { .type = BOOL, .name = "OutputOnlyOnEnter" } },
		.outputs = { { .type = USER_DEFINED, .name = "OverwriteParam", .class_name = OVERWRITE_PARAM_CLASS, .read = true } },
		// a pointer output names the node reading it (the game's files do)
		.plugs = { { .kind = ainb::PLUG_KIND_GENERIC, .target_node = add_save_key, .name = "OverwriteParam" } },
		.guid = pot_save_node_guid(0),
	};
	nodes[1] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "QueryBlackboardOverwriteParamAddNoRespawnGmdHash",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = {
			{ .type = BOOL, .name = "OutputOnlyOnEnter" },
			{ .type = STRING, .name = "Key", .text = DROP_SAVE_KEY_BLACKBOARD_KEY },
		},
		.inputs = { { .type = USER_DEFINED, .name = "OverwriteParam", .class_name = OVERWRITE_PARAM_CLASS, .linked = true, .source_node = make_param } },
		.outputs = { { .type = USER_DEFINED, .name = "OverwriteParam", .class_name = OVERWRITE_PARAM_CLASS, .read = true } },
		.plugs = { { .kind = ainb::PLUG_KIND_GENERIC, .target_node = hand_on, .name = "OverwriteParam" } },
		.queries = { make_param },
		.guid = pot_save_node_guid(1),
	};
	nodes[2] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "OneShotDropSetOverWriteParam",
		.properties = { { .type = BOOL, .name = "ExecuteEveryFrame" } },
		.inputs = { { .type = USER_DEFINED, .name = "OverwriteParam", .class_name = OVERWRITE_PARAM_CLASS, .linked = true, .source_node = add_save_key } },
		.queries = { add_save_key },
		.guid = pot_save_node_guid(2),
	};
	// Simultaneous, as the game's own (EndPolicy and ResultPolicy 0, its children's plugs unnamed)
	nodes[3] = {
		.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
		.properties = { { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy" } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = (ushort)main_node, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = hand_on, .name = "" },
		},
		.guid = pot_save_node_guid(3),
	};
	char[] changed = ainb::append_nodes(allocator, ai, &nodes)!;
	if (parent)
	{
		ainb::set_plug_target_at(changed, parent.node, ainb::PLUG_KIND_CHILD, parent.place, beside)!;
	}
	else
	{
		ainb::set_command_root_node(changed, AI_ROOT_COMMAND, beside)!;
	}
	return changed;
}

<* How a supply object's AI is changed to hand its save key on (pot_ai_handing_its_save_key_on, grass_ai_...). *>
alias SaveKeyAiChange = fn char[]?(Allocator allocator, char[] ai);

<*
 The death procedures table a DeathParam names when it names none: the game's default (Default_AlwaysRespawn's
 $parent; the bushes' DeathParam leaves it out, and their _Respawn copies name Default_AlwaysRespawn over it).
*>
const String DEFAULT_DEATH_PROCEDURES @local = "Work/System/CombinationDataTableData/Default_game__death__DeathReasonProcedures.pp__CombinationDataTableData.gyml";

<*
 The Gold Skulltula token's AI `token_ai` (Item_Token_Gold.root) for a pot's drop:
 - its posture keeping (TOKEN_POSTURE_NODE, the first child of a sequence under its root) gives way to a dropped item's
   own moves, as DropItem.root runs them: the fall and hop (DROP_FALL_NODE) beside the spin (OneShotASPlay
   Rotate_Obj once no animation plays). Why: with the token's posture alone the drop floated where it appeared (test
   report FEAT086POTK), and with the fall alone it lay still (0.9.2 in-game test: the items didn't spin);
 - it saves the key it was handed and ends on any death that waits for its signal, not only on the death reason the
   token's int selector names (10). Why: rupees and other basic items, collected by walking into them, die for
   another reason, so they never saved their pot and stayed where they were, collected but shown, until the area
   was left (0.9.2 in-game test). Only PickedUp waits for the signal in the token's death procedures (its DeathParam,
   which the drop takes), so a drop lost in water, lava or off the map is gone without saving: its pot comes back.
 Refuses (bytes::INVALID_DATA) a file laid out otherwise, or one already changed.

 @return? bytes::INVALID_DATA
*>
fn char[]? pot_drop_ai(Allocator allocator, char[] token_ai) => @pool()
{
	uint node_total = ainb::node_count(token_ai)!;
	uint dead_after = NOT_A_NODE;
	for (usz node = 0; node < node_total; node++)
	{
		String type_name = ainb::node_type_name(token_ai, node)!;
		if (type_name == DROP_FALL_NODE) return bytes::INVALID_DATA~;
		if (type_name == TOKEN_SAVE_NODE)
		{
			if (dead_after != NOT_A_NODE) return bytes::INVALID_DATA~;
			dead_after = (uint)node;
		}
	}
	if (dead_after == NOT_A_NODE) return bytes::INVALID_DATA~;
	ushort root = ainb::command_root_node(token_ai, AI_ROOT_COMMAND)!;
	if (ainb::node_type(token_ai, root)! != ainb::NODE_TYPE_SIMULTANEOUS) return bytes::INVALID_DATA~;
	// the root's child that is a sequence starting with the posture node
	usz posture_place = USZ_NONE;
	foreach (place, child : ainb::node_plugs(tmem, token_ai, root, ainb::PLUG_KIND_CHILD)!)
	{
		ainb::Plug[] steps = ainb::node_plugs(tmem, token_ai, child.target_node, ainb::PLUG_KIND_CHILD)!;
		if (steps.len == 0 || ainb::node_type_name(token_ai, steps[0].target_node)! != TOKEN_POSTURE_NODE) continue;
		if (posture_place != USZ_NONE) return bytes::INVALID_DATA~;
		posture_place = (usz)place;
	}
	if (posture_place == USZ_NONE) return bytes::INVALID_DATA~;
	// the death branch: dead -> int selector on the death reason -> (10) the sequence saving and signalling
	ChildPlace save_sequence = parent_of(token_ai, dead_after)!;
	ChildPlace reason_selector = parent_of(token_ai, (uint)save_sequence.node)!;
	ChildPlace dead_check = parent_of(token_ai, (uint)reason_selector.node)!;

	ushort first = (ushort)node_total;
	ushort fall = first;
	ushort no_animation = first + 1;
	ushort spin_check = first + 2;
	ushort spin = first + 3;
	ushort idle = first + 4;
	ushort moves = first + 5;
	NewNode[6] nodes;
	// as DropItem.root's nodes: ExecuteDropBound, QueryIsNoASPlayed, its BoolSelector, OneShotASPlay, OneshotDoNothing
	nodes[0] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = DROP_FALL_NODE,
		.properties = { { .type = BOOL, .name = "IsForceDrop" } },
		.guid = pot_save_node_guid(4),
	};
	nodes[1] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "QueryIsNoASPlayed",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = { { .type = BOOL, .name = "OutputOnlyOnEnter" } },
		.inputs = { { .type = INT, .name = "Slot", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT } },
		.outputs = { { .type = BOOL, .name = "IsNoAS", .read = true } },
		.guid = pot_save_node_guid(5),
	};
	nodes[2] = {
		.node_type = ainb::NODE_TYPE_BOOL_SELECTOR,
		.properties = {
			{ .type = INT, .name = "CalculateTiming" },
			{ .type = BOOL, .name = "ChildFrameSync" },
			{ .type = BOOL, .name = "InputValue" },
			{ .type = BOOL, .name = "IsNoSelectWhenChildBusy" },
		},
		.inputs = { { .type = BOOL, .name = "Input", .linked = true, .source_node = no_animation, .source_output = 0 } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_GENERIC, .target_node = no_animation, .name = "Input" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = spin, .name = "True" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = idle, .name = "False" },
		},
		.queries = { no_animation },
		.guid = pot_save_node_guid(6),
	};
	nodes[3] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "OneShotASPlay",
		.properties = {
			{ .type = BOOL, .name = "ExecuteEveryFrame" },
			{ .type = BOOL, .name = "IsIgnoreSameCommand", .value = 1 },
			{ .type = FLOAT, .name = "PlayRate", .value = 0x3F80_0000 },
			{ .type = STRING, .name = "ASCommand", .text = DROP_SPIN_ANIMATION },
			{ .type = STRING, .name = "Partial", .text = "" },
		},
		.guid = pot_save_node_guid(7),
	};
	nodes[4] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "OneshotDoNothing",
		.properties = { { .type = BOOL, .name = "ExecuteEveryFrame" } },
		.guid = pot_save_node_guid(8),
	};
	nodes[5] = {
		.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
		.properties = { { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy" } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = fall, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = spin_check, .name = "" },
		},
		.guid = pot_save_node_guid(9),
	};
	char[] changed = ainb::append_nodes(allocator, token_ai, &nodes)!;
	ainb::set_plug_target_at(changed, root, ainb::PLUG_KIND_CHILD, posture_place, moves)!;
	// dead (whatever the reason): straight to the save and the signal
	ainb::set_plug_target_at(changed, dead_check.node, ainb::PLUG_KIND_CHILD, dead_check.place, (uint)save_sequence.node)!;
	return changed;
}

<* No node found yet. *>
const uint NOT_A_NODE @local = 0xFFFF_FFFF;

<* A child plug: the node holding it and its place among that node's child plugs. *>
struct ChildPlace @local
{
	usz node;
	usz place;
}

<* The only child plug naming `child` (bytes::INVALID_DATA for none or several). *>
fn ChildPlace? parent_of(char[] data, uint child) @local => @pool()
{
	ChildPlace found = { .node = USZ_NONE };
	for (usz node = 0; node < ainb::node_count(data)!; node++)
	{
		foreach (place, plug : ainb::node_plugs(tmem, data, node, ainb::PLUG_KIND_CHILD)!)
		{
			if (plug.target_node != child) continue;
			if (found.node != USZ_NONE) return bytes::INVALID_DATA~;
			found = { .node = node, .place = (usz)place };
		}
	}
	if (found.node == USZ_NONE) return bytes::INVALID_DATA~;
	return found;
}

<* Added node `place`'s GUID: "GOTPotsanitySave", then its place + 1 in the last byte (fixed, so seeds are the same each time). *>
fn char[16] pot_save_node_guid(usz place) @local
{
	char[16] guid = { 0x47, 0x4F, 0x54, 0x50, 0x6F, 0x74, 0x73, 0x61, 0x6E, 0x69, 0x74, 0x79, 0x53, 0x61, 0x76, 0x00 };
	guid[15] = (char)(place + 1);
	return guid;
}

<*
 A death procedures table that saves nothing on death: $parent `parent_ref` (the table it changes, as a Work path),
 every death reason of `reasons` set to IsSetGmdRespawnFlagToFalse false (as the Gold Skulltula's table sets its
 reasons), `table_type` as the parent's. Written with the version of `like`.
*>
fn char[]? never_saved_death_procedures(Allocator allocator, String parent_ref, String[] reasons, String table_type, char[] like)
{
	Dict* table = byml::dict_create(allocator);
	table.put("$parent", byml::string_value(parent_ref));
	Dict* cells = table.ensure_dict("CellList");
	foreach (reason : reasons)
	{
		Dict* cell = byml::dict_create(allocator);
		cell.put("$type", byml::string_value(DEATH_CELL_TYPE));
		cell.put(SAVES_ON_DEATH_SETTING, byml::bool_value(false));
		cells.put(reason, byml::dict_value(cell));
	}
	if (table_type.len > 0) table.put("TableType", byml::string_value(table_type));
	return dump_like(allocator, table, like);
}

<*
 The death reasons table file `table_file` (a loose System/CombinationDataTableData file) and the tables it inherits
 from list, each once, in the order first met; and its TableType (the first in the chain), into `table_type`.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn String[]? death_reasons_of(PickupCloner* self, String table_file, String* table_type) @local
{
	Allocator a = self.patches.allocator;
	List{String} reasons;
	reasons.init(a);
	*table_type = "";
	String current = table_file;
	// a chain is two or three tables long; the limit only guards against a loop
	for (usz depth = 0; current.ptr != null && depth < 8; depth++)
	{
		Latest file = self.patches.read(current)!;
		Dict* table = byml::load_dict(a, file.data)!;
		if (table_type.len == 0) *table_type = table.get_string("TableType") ?? "";
		if (try cells = table.get_dict("CellList"))
		{
			foreach (entry : cells.entries)
			{
				if (!flows::contains(reasons.array_view(), entry.key)) reasons.push(entry.key);
			}
		}
		String? parent = table.get_string("$parent");
		if (catch parent) break;
		current = pack_path_of_work(a, parent);
	}
	return reasons.array_view();
}

<*
 Adds to a gold pot's pack (`add`, `entries`; the pot's files `files`, its resolved components `pot_components`) the
 parts that make it come back until its item is taken (see the top of this file): its AI and AIInfo, its DeathParam
 naming a death procedures table that saves nothing (written once, as a loose file), and puts them and the NoRespawn
 setting in `gold_components`. False, logged, when the pot's files aren't as described (the gold pot is then the
 pot's own behaviour, and patches gives it its item the way it did before).

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn bool? PickupCloner.add_pot_save_parts(&self, NewFileList* add, SizeEntryList* entries, PackFiles files, Dict* pot_components,
	Dict* gold_components, String pot, String gold, SaveKeyAiChange change_ai = &pot_ai_handing_its_save_key_on) @private
{
	Allocator a = self.patches.allocator;
	// the AI: the pot's, through its AIInfo
	String? ai_info_ref = pot_components.get_string("AIInfoRef");
	if (catch ai_info_ref) return self.pot_saves_skipped(pot, "has no AIInfo");
	String ai_info_path = ref_file(ai_info_ref);
	char[]? ai_info_bytes = files.get(ai_info_path);
	if (catch ai_info_bytes) return self.pot_saves_skipped(pot, "has no AIInfo file");
	Dict* ai_info = byml::load_dict(a, ai_info_bytes)!;
	String? root_ai_ref = ai_info.get_string("RootAIRef");
	if (catch root_ai_ref) return self.pot_saves_skipped(pot, "has no root AI");
	String pot_ai_path = ai_file_of_root_ref(a, root_ai_ref);
	char[]? pot_ai = files.get(pot_ai_path);
	if (catch pot_ai) return self.pot_saves_skipped(pot, "has no AI file");
	char[]? gold_ai = change_ai(a, pot_ai);
	if (catch gold_ai) return self.pot_saves_skipped(pot, "has an AI laid out otherwise");
	String gold_ai_path = string::format(a, "AI/%s.root.ainb", gold);
	add.push({ .name = gold_ai_path, .data = gold_ai });
	entries.push({ .path = gold_ai_path, .size = self.new_param_size(gold_ai_path, pot_ai_path, gold_ai.len, pot_ai.len) });
	// its AIInfo, naming that AI (the pot's own has a $parent, kept)
	ai_info.put("RootAIRef", byml::string_value(string::format(a, "Work/AI/Root/%s.root.ain", gold)));
	char[] gold_ai_info = dump_like(a, ai_info, ai_info_bytes)!;
	String gold_ai_info_path = string::format(a, "AI/AIInfo/%s.engine__actor__AIInfo.bgyml", gold);
	add.push({ .name = gold_ai_info_path, .data = gold_ai_info });
	entries.push({ .path = gold_ai_info_path, .size = self.new_param_size(gold_ai_info_path, ai_info_path, gold_ai_info.len, ai_info_bytes.len) });

	// the death procedures: the pot's, saving nothing
	String? death_ref = pot_components.get_string("DeathRef");
	if (catch death_ref) return self.pot_saves_skipped(pot, "has no DeathParam");
	String death_path = ref_file(death_ref);
	char[]? death_bytes = files.get(death_path);
	if (catch death_bytes) return self.pot_saves_skipped(pot, "has no DeathParam file");
	Dict* death = byml::load_dict(a, death_bytes)!;
	// (none named: the game's default table, inherited through the DeathParam's $parent)
	String procedures_ref = death.get_string("DeathProcedures") ?? DEFAULT_DEATH_PROCEDURES;
	String procedures_file = pack_path_of_work(a, procedures_ref);
	if (procedures_file.ptr == null || !procedures_file.starts_with("System/CombinationDataTableData/"))
	{
		return self.pot_saves_skipped(pot, "names death procedures that aren't a game table");
	}
	String table_stem = procedures_file["System/CombinationDataTableData/".len..];
	String never_saved_file = string::format(a, "System/CombinationDataTableData/%s%s", NEVER_SAVED_TABLE_PREFIX, table_stem);
	if (!self.patches.current.has_key(never_saved_file))
	{
		String table_type;
		String[] reasons = death_reasons_of(self, procedures_file, &table_type)!;
		if (!reasons.len) return self.pot_saves_skipped(pot, "has death procedures with no death reasons");
		Latest source = self.patches.read(procedures_file)!;
		char[] table = never_saved_death_procedures(a, procedures_ref, reasons, table_type, source.data)!;
		self.patches.emit(never_saved_file, source.data, table, source.dictionary, false)!;
		SizeEntry[1] table_entry = { { .path = never_saved_file, .size = self.new_param_size(never_saved_file, procedures_file, table.len, source.data.len) } };
		self.set_sizes(&table_entry, false);
	}
	death.put("DeathProcedures", byml::string_value(work_path(a, never_saved_file)));
	char[] gold_death = dump_like(a, death, death_bytes)!;
	String gold_death_path = string::format(a, "Component/DeathParam/%s.game__component__DeathParam.bgyml", gold);
	add.push({ .name = gold_death_path, .data = gold_death });
	entries.push({ .path = gold_death_path, .size = self.new_param_size(gold_death_path, death_path, gold_death.len, death_bytes.len) });

	gold_components.put("AIInfoRef", byml::string_value(string::format(a, "?%s", gold_ai_info_path)));
	gold_components.put("DeathRef", byml::string_value(string::format(a, "?%s", gold_death_path)));
	// NoRespawn, as the Gold Skulltula: what its key says is what stays (the pot's own is SupplyObject)
	gold_components.put("ActorGameDataSetting", byml::string_value(SAVED_ONCE_TAKEN_SETTING));
	return true;
}

<* "Work/AI/Root/X.root.ain" -> "AI/X.root.ainb" (an AIInfo's RootAIRef -> the file in the pack). *>
fn String ai_file_of_root_ref(Allocator allocator, String root_ref) @local
{
	String name = root_ref;
	if (name.starts_with("Work/AI/Root/")) name = name["Work/AI/Root/".len..];
	return string::format(allocator, "AI/%sb", name);
}

<* Logs why pot `pot`'s gold copy doesn't come back until its item is taken, and returns false. *>
fn bool PickupCloner.pot_saves_skipped(&self, String pot, String why) @private
{
	self.progress.log("warning: the gold copy of %s doesn't wait for its item to be taken: it %s", pot, why);
	return false;
}

<* The token's files a pot drop's parts come from (the token's own pack). *>
const String TOKEN_AI_INFO_PATH @local = "AI/AIInfo/Item_Token_Gold.engine__actor__AIInfo.bgyml";
const String TOKEN_BLACKBOARD_TABLE_PATH @local = "Component/Blackboard/BlackboardParamTable/Item_Token_Gold.engine__component__BlackboardParamTable.bgyml";
const String TOKEN_DEATH_PATH @local = "Component/DeathParam/Item_Token_Gold.game__component__DeathParam.bgyml";

<*
 Adds to a pot drop's pack (`add`, `entries`; the drop's files `files`, its resolved components `drop_components`)
 the parts that save its pot's key at the end of its item get (see the top of this file): the token's AI with a
 dropped item's fall (pot_drop_ai), its AIInfo, a BlackboardInfo listing the drop's tables and the token's (which
 holds the key handed on), and the token's DeathParam (its pickup waits for the AI's signal); and puts them in
 `components`. False, logged, when the token's files aren't as described (the drop then saves nothing, as before).

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn bool? PickupCloner.add_pot_drop_save_parts(&self, NewFileList* add, SizeEntryList* entries, PackFiles files, Dict* drop_components,
	Dict* components, String clone) @private
{
	Allocator a = self.patches.allocator;
	PackFiles token_files = list_pack_files(a, self.patches.read(pack_of(a, TOKEN_TEMPLATE)).data)!;
	char[]? token_ai_info_bytes = token_files.get(TOKEN_AI_INFO_PATH);
	if (catch token_ai_info_bytes) return self.pot_drop_saves_skipped(clone, "the token has no AIInfo");
	Dict* ai_info = byml::load_dict(a, token_ai_info_bytes)!;
	String? root_ai_ref = ai_info.get_string("RootAIRef");
	if (catch root_ai_ref) return self.pot_drop_saves_skipped(clone, "the token has no root AI");
	String token_ai_path = ai_file_of_root_ref(a, root_ai_ref);
	char[]? token_ai = token_files.get(token_ai_path);
	if (catch token_ai) return self.pot_drop_saves_skipped(clone, "the token has no AI file");
	char[]? drop_ai = pot_drop_ai(a, token_ai);
	if (catch drop_ai) return self.pot_drop_saves_skipped(clone, "the token's AI is laid out otherwise");
	char[]? token_table = token_files.get(TOKEN_BLACKBOARD_TABLE_PATH);
	if (catch token_table) return self.pot_drop_saves_skipped(clone, "the token has no blackboard table");
	char[]? token_death = token_files.get(TOKEN_DEATH_PATH);
	if (catch token_death) return self.pot_drop_saves_skipped(clone, "the token has no DeathParam");
	// the drop's own blackboard tables (a dropped item's, which its fall reads), with the token's added
	String? blackboard_ref = drop_components.get_string("BlackboardRef");
	if (catch blackboard_ref) return self.pot_drop_saves_skipped(clone, "the pickup has no BlackboardInfo");
	String blackboard_path = ref_file(blackboard_ref);
	char[]? blackboard_bytes = files.get(blackboard_path);
	if (catch blackboard_bytes) return self.pot_drop_saves_skipped(clone, "the pickup has no BlackboardInfo file");
	Dict* blackboard = byml::load_dict(a, blackboard_bytes)!;
	Array* tables = blackboard.ensure_array("BlackboardParamTables");
	tables.append(byml::string_value(work_path(a, TOKEN_BLACKBOARD_TABLE_PATH)));

	String ai_path = string::format(a, "AI/%s.root.ainb", clone);
	add.push({ .name = ai_path, .data = drop_ai });
	entries.push({ .path = ai_path, .size = self.new_param_size(ai_path, token_ai_path, drop_ai.len, token_ai.len) });
	ai_info.put("RootAIRef", byml::string_value(string::format(a, "Work/AI/Root/%s.root.ain", clone)));
	char[] new_ai_info = dump_like(a, ai_info, token_ai_info_bytes)!;
	String ai_info_path = string::format(a, "AI/AIInfo/%s.engine__actor__AIInfo.bgyml", clone);
	add.push({ .name = ai_info_path, .data = new_ai_info });
	entries.push({ .path = ai_info_path, .size = self.new_param_size(ai_info_path, TOKEN_AI_INFO_PATH, new_ai_info.len, token_ai_info_bytes.len) });
	char[] new_blackboard = dump_like(a, blackboard, blackboard_bytes)!;
	String new_blackboard_path = string::format(a, "Component/Blackboard/BlackboardInfo/%s.engine__component__BlackboardInfo.bgyml", clone);
	add.push({ .name = new_blackboard_path, .data = new_blackboard });
	entries.push({ .path = new_blackboard_path, .size = self.new_param_size(new_blackboard_path, blackboard_path, new_blackboard.len, blackboard_bytes.len) });
	// the token's table and DeathParam keep their names, which already have size entries (the token ships them)
	if (!files.has(TOKEN_BLACKBOARD_TABLE_PATH) && !is_listed(add, TOKEN_BLACKBOARD_TABLE_PATH))
	{
		add.push({ .name = TOKEN_BLACKBOARD_TABLE_PATH, .data = token_table });
	}
	if (!files.has(TOKEN_DEATH_PATH) && !is_listed(add, TOKEN_DEATH_PATH)) add.push({ .name = TOKEN_DEATH_PATH, .data = token_death });

	components.put("AIInfoRef", byml::string_value(string::format(a, "?%s", ai_info_path)));
	components.put("BlackboardRef", byml::string_value(string::format(a, "?%s", new_blackboard_path)));
	components.put("DeathRef", byml::string_value(string::format(a, "?%s", TOKEN_DEATH_PATH)));
	return true;
}

<* Logs why pot drop `clone` doesn't save its pot, and returns false. *>
fn bool PickupCloner.pot_drop_saves_skipped(&self, String clone, String why) @private
{
	self.progress.log("warning: pot drop %s doesn't keep its pot gone once taken: %s", clone, why);
	return false;
}
