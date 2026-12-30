// Swimming Requires Bronze Scale (settings HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE), new in 0.9.0 and written in C3 (not in the
// Zig reference, OotrR or Clawshot).
//
// Link can't swim until he owns the Bronze Scale, a new item; without it, deep water kills him at once. The scales
// become one line of three (logic/progressive: Bronze, Silver, Gold), so every copy of Progressive Scale hands out the
// next one, and the logic puts the first copy before every place it counts as a swim (logic.swim).
//
// What this step adds to the game:
// - the item: `Item_Scale_Bronze`, a key item with the Silver Scale's model tinted bronze (pickups' PickupCloner.key_item;
//   the tint below), a
//   saved IsGet.Item_Scale_Bronze flag listed in the IsGet structure (the game sets it when the item reaches the
//   pouch, from a chest, a pickup or a gift: gamedata's add_is_get_member) and its texts. Its pouch row is the key
//   item template's, with no dive depth: the Silver and Gold Scales still decide how deep Link dives;
// - its place in the pause menu: the scale button (UI/Pouch/PouchTable, CollectArray, Pa_Scales_00) lists the
//   scales highest first and shows the best one owned, as the wallet button does with its three. The Bronze Scale
//   is appended last, shown with the Silver Scale's menu actor;
// - the swim check: Link's swim action (AI/Player.action.swim.module.ainb, the same file in Player_Base, Player_Adult
//   and Player_Child) checks whether he owns the Bronze Scale while he floats or swims, and kills him when he doesn't.
//   Every way into deep water passes through its Wait or Move state (a dive, a dash, damage start from them; coming
//   up from the Iron Boots ends in Wait). There is no setting or parameter for it in the game (the player can't
//   "drown": the death reason Drowned is ignored for him), so nodes are added to the file (formats/ainb_nodes), and
//   the swim selector's Wait and Move plugs point at a new Simultaneous each:
//
//       SelectorPlayerSwimSelector (the command's root, as before)
//         Wait -> Simultaneous: the game's Wait state (as before)
//                               BoolSelector (Input: IsGet.Item_Scale_Bronze)
//                                 True  -> ExecuteGenericDummyAction (nothing; the game's usual empty branch)
//                                 False -> OneShotLifeSetOwnLife (SetType 0, the heal of EventTriggerHealLife, by
//                                          -9999): his life runs out, and the game's own death follows
//         Move -> the same around the game's Move state
//
//   The swim selector stays the root: 0.9.0's first try put the BoolSelector there, and the game crashed as soon as
//   Link touched deep water, with or without a scale (the Player's code seems to use the root as its swim selector).
//   The flag is read the way the game's own files read IsGet flags (Npc_Pierre_CallOcarina): a
//   QueryGetNonStructGameDataStruct of "IsGet" gives the structure, a QueryGetGameDataBool its member; both are
//   shared by the two checks.
//   Not tested in-game yet: that the negative heal kills (and doesn't heal), and what a fairy in a bottle does then.
//
// - the tint: the Silver Scale's model file, copied as model project Item_Scale_Bronze
//   (Model/Item_Scale_Bronze.Item_Scale_Silver.bfres: the game names model files <project>.<model>, and several of its
//   own projects hold a model named after another), names its albedo and its two emission-color textures
//   Mt_Item_Scale_Bronze_* instead (each name once, the same length: nothing else moves), and those are bronze copies of
//   the Silver Scale's (the texture's brightness times the bronze color), written as BC1/BC3 as the tunic colors are
//   (tunic_colors). Its other textures (normals, roughness, ...) are the Silver Scale's own. The item's icons are
//   copied too (the colored one tinted). The pause menu's 3D view shows the Silver Scale's menu actor.
//
// Memory: everything lives in the step's scratch memory (patches.allocator), never freed piece by piece.
module goggles::generator::bronze_scale;
import goggles::formats::byml, goggles::formats::msbt, goggles::formats::restbl, goggles::formats::sarc;
import goggles::formats::ainb;
import goggles::logic::progressive;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::pickups, goggles::generator::gamedata;
import goggles::generator::textpatches, goggles::generator::tunic_colors, goggles::generator::translations;
import goggles::formats::astc, goggles::formats::bntx, goggles::formats::bc1;
import std::math;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list;

<* The item whose model, pickup height and menu actor the Bronze Scale borrows. *>
const String SILVER_SCALE_ACTOR = "Item_Scale_Silver";
<*
 How much higher (metres) the Bronze Scale lies in the world than the Silver Scale's resting height puts it: lying
 on Kokiri Forest's rupee spots it sat a little too low (test seed FEAT090LADDERFS). Its own, not the Silver
 Scale's: the Ladder rests like the Silver Scale and lay right.
*>
const float BRONZE_SCALE_EXTRA_LIFT = 0.05f;
<* The Silver Scale's pause-menu display actor (its 3D model and camera in the menu). *>
const String SILVER_SCALE_MENU_ACTOR = "Pouch_Scale_Silver";
<* The saved flag the game sets once the Bronze Scale is in the pouch: the swim check reads it. *>
const String BRONZE_SCALE_FLAG = "IsGet.Item_Scale_Bronze";
<* The IsGet flag every new key item's own flag is shaped like (keyitems). *>
const String ISGET_TEMPLATE @local = "IsGet.Item_Medal_Forest";
const String ITEM_MESSAGES @local = "ActorMsg/PouchContent.msbt";
<* The pause menu's table of buttons and the items each shows. *>
const String POUCH_TABLE = "UI/Pouch/PouchTable/PouchTable.game__ui__PouchTable.bgyml";
<* The pause menu's scale button. *>
const String SCALE_BUTTON = "Pa_Scales_00";

<*
 Makes the Bronze Scale: its item, save flag, texts and pause-menu entry. Before the progressive pickups, which
 copy its model for the Progressive Scale lying in the world.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? build(World* game_world, PatchSet* patches, PickupCloner* cloner, Progress* progress)
{
	add_bronze_model(patches, cloner.restbl, progress)!;
	cloner.use_model_project(progressive::BRONZE_SCALE_ACTOR, BRONZE_SCALE_MODEL_PROJECT);
	cloner.key_item(progressive::BRONZE_SCALE_ACTOR, SILVER_SCALE_ACTOR)!;
	// its pickups and shelves rest, scale and are boxed like the Silver Scale's, whose model it shows
	cloner.lift_more(progressive::BRONZE_SCALE_ACTOR, BRONZE_SCALE_EXTRA_LIFT);
	cloner.rest_like(progressive::BRONZE_SCALE_ACTOR, SILVER_SCALE_ACTOR);
	add_flag(game_world, patches, progress)!;
	add_texts(game_world, patches, progress)!;
	add_to_pause_menu(patches, cloner.restbl, progress)!;
	add_swim_check(patches, cloner.restbl, progress)!;
}

<*
 IsGet.Item_Scale_Bronze and its IsGet structure entry, so the game sets it whenever the Bronze Scale reaches the
 pouch.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_flag(World* game_world, PatchSet* patches, Progress* progress) @local
{
	Allocator a = patches.allocator;
	String rel = game_world.find(a, "GameData", "GameDataList")!;
	patchset::Latest original = patches.read(rel)!;
	GameDataPatcher save_data = gamedata::patcher_init(a, rel, original.data, original.dictionary, progress)!;
	if (!save_data.add_saved_bool(BRONZE_SCALE_FLAG, false, ISGET_TEMPLATE)!)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", BRONZE_SCALE_FLAG)~;
	}
	if (!save_data.add_is_get_member(progressive::BRONZE_SCALE_ACTOR)!)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the IsGet structure already has %s", progressive::BRONZE_SCALE_ACTOR)~;
	}
	save_data.finish(patches)!;
}

const ItemPhrases BRONZE_SCALE_TEXTS @local = {
	translations::BRONZE_SCALE_NAME,
	{ "A scale from a Zora. With it, you can swim\nin deep water instead of sinking.",
	  "Una escama de los zora. Con ella puedes nadar\nen aguas profundas sin hundirte.",
	  "Une écaille des Zoras. Grâce à elle, vous\npouvez nager en eau profonde sans couler." },
	{ "You got the Bronze Scale!", "¡Has conseguido la escama de bronce!", "Vous avez obtenu l'écaille de bronze !" },
	{ "Now you can swim in deep water!", "¡Ya puedes nadar en aguas profundas!", "Vous pouvez nager en eau profonde !" },
};

<*
 The Bronze Scale's name, description and get message in every language (Spanish and French in theirs, English in
 the others). Never an empty get caption: the get window shows it as a second box, and an empty one softlocked the
 game (progressive_pickups).

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_texts(World* game_world, PatchSet* patches, Progress* progress) @local
{
	usz done = textpatches::add_item_phrases(game_world, patches, ITEM_MESSAGES, progressive::BRONZE_SCALE_ACTOR,
		BRONZE_SCALE_TEXTS, "Bronze Scale", progress)!;
	if (done == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no message archive holds %s", ITEM_MESSAGES)~;
}

<*
 Appends the Bronze Scale to the pause menu's scale button, after the Silver Scale (the list goes from the best
 scale down), and grows the table's size entry with it.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_to_pause_menu(PatchSet* patches, Restbl* size_table, Progress* progress) @local
{
	Allocator a = patches.allocator;
	patchset::Latest original = patches.read(POUCH_TABLE)!;
	char[]? changed = pause_menu_with_bronze_scale(a, original.data);
	if (catch changed) return progress.fail(patchset::NOT_AS_EXPECTED, "the pause menu's scale button is not as expected")~;
	patches.emit(POUCH_TABLE, original.data, changed, original.dictionary, false)!;
	uint? old_size = size_table.get_size(POUCH_TABLE);
	if (try old_size) size_table.set_size(POUCH_TABLE, pickups::scaled_param_size(old_size, changed.len, original.data.len));
}

<*
 The pouch table `data` with the Bronze Scale appended to the scale button's items, written with `allocator`.
 Refuses (bytes::INVALID_DATA) a table without the button, or one whose button already lists it.

 @return? bytes::INVALID_DATA
*>
fn char[]? pause_menu_with_bronze_scale(Allocator allocator, char[] data)
{
	byml::Document document = byml::load(allocator, data)!;
	if (!document.has_root || document.root.kind != DICT) return bytes::INVALID_DATA~;
	byml::Array*? buttons = document.root.dict.get_array("CollectArray");
	if (catch buttons) return bytes::INVALID_DATA~;
	foreach (button : buttons.items)
	{
		if (button.kind != DICT) continue;
		String? name = button.dict.get_string("BtnName");
		if (catch name) continue;
		if (name != SCALE_BUTTON) continue;
		byml::Array*? items = button.dict.get_array("Actor");
		if (catch items) return bytes::INVALID_DATA~;
		foreach (item : items.items)
		{
			if (item.kind != DICT) continue;
			if (try actor = item.dict.get_string("ActorShort"))
			{
				if (actor == progressive::BRONZE_SCALE_ACTOR) return bytes::INVALID_DATA~;
			}
		}
		byml::Dict* bronze = byml::dict_create(allocator);
		bronze.put("ActorShort", byml::string_value(progressive::BRONZE_SCALE_ACTOR));
		bronze.put("IsUsableAdult", byml::bool_value(true));
		bronze.put("IsUsableChild", byml::bool_value(true));
		bronze.put("PouchActorShort", byml::string_value(SILVER_SCALE_MENU_ACTOR));
		items.append(byml::dict_value(bronze));
		return byml::dump(allocator, &document.root, document.version, document.big_endian);
	}
	return bytes::INVALID_DATA~;
}

// ------------------------------------------------------------------------------------------------ the swim check

<* The packs holding Link's swim action (the same file in each). *>
const String[*] PLAYER_PACKS @local = {
	"Pack/Actor/Player_Base.pack.zs",
	"Pack/Actor/Player_Adult.pack.zs",
	"Pack/Actor/Player_Child.pack.zs",
};
<* Link's swim action, inside each pack. *>
const String SWIM_ACTION_FILE = "AI/Player.action.swim.module.ainb";
<* The command the game runs, and the node it starts at (the swim selector). *>
const String SWIM_COMMAND @local = "Root";
const ushort SWIM_SELECTOR_NODE = 2;
const String SWIM_SELECTOR_TYPE @local = "SelectorPlayerSwimSelector";
<* The swim selector's states (its plugs' names) that get the check: Link is in one of them whenever he is in deep water. *>
const String[*] CHECKED_SWIM_STATES = { "Wait", "Move" };
<* Nodes added for each checked state (the Simultaneous, the BoolSelector, its two branches), after the two shared ones. *>
const usz NODES_PER_CHECKED_STATE = 4;
const usz SHARED_CHECK_NODES = 2;
const usz ADDED_SWIM_NODES = SHARED_CHECK_NODES + NODES_PER_CHECKED_STATE * CHECKED_SWIM_STATES.len;
<* The life change that kills: SetType 0 adds SetValue to his life (EventTriggerHealLife's heal). *>
const uint LIFE_ADD @local = 0;
const int LIFE_TAKEN = -9999;

<*
 Puts the Bronze Scale check in front of Link's swim action in every player pack (see the module comment), and grows
 the file's size table entry with it.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_swim_check(PatchSet* patches, Restbl* size_table, Progress* progress) @local
{
	Allocator a = patches.allocator;
	usz biggest_growth = 0;
	usz original_length = 0;
	foreach (pack_path : PLAYER_PACKS)
	{
		patchset::Latest pack = patches.read(pack_path)!;
		sarc::Entry swim_file;
		bool? found = sarc::find_file(a, pack.data, SWIM_ACTION_FILE, &swim_file);
		if (catch found) return progress.fail(patchset::NOT_AS_EXPECTED, "Bronze Scale: %s isn't a pack this version can read", pack_path)~;
		if (!found) return progress.fail(patchset::NOT_AS_EXPECTED, "Bronze Scale: %s has no %s", pack_path, SWIM_ACTION_FILE)~;
		char[]? checked = swim_action_with_check(a, swim_file.data);
		if (catch checked)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Bronze Scale: %s in %s is not as expected", SWIM_ACTION_FILE, pack_path)~;
		}
		char[]? new_pack = sarc::rebuild(a, pack.data, { { .name = SWIM_ACTION_FILE, .data = checked } }, {});
		if (catch new_pack) return progress.fail(patchset::NOT_AS_EXPECTED, "Bronze Scale: %s couldn't be rebuilt", pack_path)~;
		patches.emit_zs(pack_path, pack, new_pack)!;
		if (checked.len - swim_file.data.len > biggest_growth)
		{
			biggest_growth = checked.len - swim_file.data.len;
			original_length = swim_file.data.len;
		}
	}
	// one entry for the file in all three packs: grown once, for the biggest growth (they are the same file)
	if (try old_size = size_table.get_size(SWIM_ACTION_FILE))
	{
		size_table.set_size(SWIM_ACTION_FILE, pickups::scaled_param_size(old_size, original_length + biggest_growth, original_length));
	}
	progress.log("Swimming Requires Bronze Scale: Link's swim action checks for the Bronze Scale (%d packs)", PLAYER_PACKS.len);
}

<*
 Link's swim action `data` with the Bronze Scale check around its Wait and Move states (module comment), allocated
 with `allocator`. Refuses (bytes::INVALID_DATA) a file whose command doesn't start at the swim selector, or whose
 checked states aren't the game's (a changed game file, or one already checked).

 @return? bytes::INVALID_DATA
*>
fn char[]? swim_action_with_check(Allocator allocator, char[] data)
{
	if (ainb::command_root_node(data, SWIM_COMMAND)! != SWIM_SELECTOR_NODE) return bytes::INVALID_DATA~;
	if (ainb::node_type_name(data, SWIM_SELECTOR_NODE)! != SWIM_SELECTOR_TYPE) return bytes::INVALID_DATA~;
	ushort first = (ushort)ainb::node_count(data)!;
	ushort owns_scale = first;
	ushort is_get_structure = first + 1;

	NewNode[ADDED_SWIM_NODES] nodes;
	nodes[0] = {
		// IsGet.Item_Scale_Bronze, read as Npc_Pierre_CallOcarina reads IsGet.Item_Longshot
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "QueryGetGameDataBool",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = {
			{ .type = BOOL, .name = "DispError", .value = 1 },
			{ .type = BOOL, .name = "OutputOnlyOnEnter" },
		},
		.inputs = {
			{ .type = INT, .name = "GameDataIndex", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT, .value = (uint)-1 },
			{ .type = STRING, .name = "GameDataName", .flags = ainb::CONSTANT_INPUT_CHANGED, .text = progressive::BRONZE_SCALE_ACTOR },
			{ .type = USER_DEFINED, .name = "ParentStruct", .class_name = "const void", .linked = true, .source_node = is_get_structure },
		},
		.outputs = {
			{ .type = BOOL, .name = "Value", .read = true },
		},
		.queries = { is_get_structure },
		.guid = added_node_guid(0),
	};
	nodes[1] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "QueryGetNonStructGameDataStruct",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = {
			{ .type = BOOL, .name = "DispError", .value = 1 },
			{ .type = BOOL, .name = "OutputOnlyOnEnter" },
		},
		.inputs = {
			{ .type = INT, .name = "GameDataIndex", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT, .value = (uint)-1 },
			{ .type = BOOL, .name = "IsDirect", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT },
			{ .type = STRING, .name = "GameDataFullName", .flags = ainb::CONSTANT_INPUT_CHANGED, .text = IS_GET_STRUCTURE },
		},
		.outputs = {
			{ .type = USER_DEFINED, .name = "Value", .class_name = "const void", .read = true },
		},
		// a pointer output names the node reading it (the game's files do)
		.plugs = {
			{ .kind = ainb::PLUG_KIND_GENERIC, .target_node = owns_scale, .name = "Value" },
		},
		.guid = added_node_guid(1),
	};

	ushort[CHECKED_SWIM_STATES.len] wrappers;
	foreach (state_index, state : CHECKED_SWIM_STATES)
	{
		usz slot = SHARED_CHECK_NODES + NODES_PER_CHECKED_STATE * (usz)state_index;
		ushort wrapper = first + (ushort)slot;
		ushort selector = wrapper + 1;
		ushort nothing = wrapper + 2;
		ushort kill = wrapper + 3;
		wrappers[state_index] = wrapper;
		uint game_state = swim_state_node(data, state)!;
		// The lists below are copied into `allocator`: a literal list in this loop lives in the loop's body, so each
		// pass would reuse (and overwrite) the one before's.
		// Simultaneous, as the game's own states are (EndPolicy and ResultPolicy 0, its children's plugs unnamed)
		nodes[slot] = {
			.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
			.properties = alloc::clone_slice(allocator, (NewProperty[]){ { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy" } }),
			.plugs = alloc::clone_slice(allocator, (NewPlug[]){
				{ .kind = ainb::PLUG_KIND_CHILD, .target_node = (ushort)game_state, .name = "" },
				{ .kind = ainb::PLUG_KIND_CHILD, .target_node = selector, .name = "" },
			}),
			.guid = added_node_guid(slot),
		};
		// Element_BoolSelector, as the game's (Player.event.root's EventTriggerSetMaxLife)
		nodes[slot + 1] = {
			.node_type = ainb::NODE_TYPE_BOOL_SELECTOR,
			.properties = alloc::clone_slice(allocator, (NewProperty[]){
				{ .type = INT, .name = "CalculateTiming" },
				{ .type = BOOL, .name = "ChildFrameSync" },
				{ .type = BOOL, .name = "InputValue" },
				{ .type = BOOL, .name = "IsNoSelectWhenChildBusy" },
			}),
			.inputs = alloc::clone_slice(allocator, (NewInput[]){
				{ .type = BOOL, .name = "Input", .linked = true, .source_node = owns_scale, .source_output = 0 },
			}),
			.plugs = alloc::clone_slice(allocator, (NewPlug[]){
				{ .kind = ainb::PLUG_KIND_GENERIC, .target_node = owns_scale, .name = "Input" },
				{ .kind = ainb::PLUG_KIND_CHILD, .target_node = nothing, .name = "True" },
				{ .kind = ainb::PLUG_KIND_CHILD, .target_node = kill, .name = "False" },
			}),
			.queries = alloc::clone_slice(allocator, (ushort[]){ owns_scale }),
			.guid = added_node_guid(slot + 1),
		};
		nodes[slot + 2] = {
			.node_type = ainb::NODE_TYPE_USER_DEFINED,
			.type_name = "ExecuteGenericDummyAction",
			.guid = added_node_guid(slot + 2),
		};
		nodes[slot + 3] = {
			.node_type = ainb::NODE_TYPE_USER_DEFINED,
			.type_name = "OneShotLifeSetOwnLife",
			.properties = alloc::clone_slice(allocator, (NewProperty[]){ { .type = BOOL, .name = "ExecuteEveryFrame" } }),
			.inputs = alloc::clone_slice(allocator, (NewInput[]){
				{ .type = INT, .name = "SetType", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT, .value = LIFE_ADD },
				{ .type = INT, .name = "SetValue", .flags = ainb::CONSTANT_INPUT_CHANGED, .value = (uint)LIFE_TAKEN },
			}),
			.guid = added_node_guid(slot + 3),
		};
	}
	char[] checked = ainb::append_nodes(allocator, data, &nodes)!;
	foreach (state_index, state : CHECKED_SWIM_STATES)
	{
		ainb::set_plug_target(checked, SWIM_SELECTOR_NODE, ainb::PLUG_KIND_CHILD, state, wrappers[state_index])!;
	}
	return checked;
}

<* No state found yet (swim_state_node). *>
const uint NO_STATE @local = 0xFFFF_FFFF;

<*
 The node the swim selector's plug `state` names: one of the game's states, a Simultaneous with no BoolSelector
 child (bytes::INVALID_DATA otherwise: a file already checked, or a changed one).

 @return? bytes::INVALID_DATA
*>
fn uint? swim_state_node(char[] data, String state) @local => @pool()
{
	uint found = NO_STATE;
	foreach (plug : ainb::node_plugs(tmem, data, SWIM_SELECTOR_NODE, ainb::PLUG_KIND_CHILD)!)
	{
		if (plug.name != state) continue;
		if (found != NO_STATE) return bytes::INVALID_DATA~;
		found = plug.target_node;
	}
	if (found == NO_STATE || ainb::node_type(data, found)! != ainb::NODE_TYPE_SIMULTANEOUS) return bytes::INVALID_DATA~;
	foreach (child : ainb::node_plugs(tmem, data, found, ainb::PLUG_KIND_CHILD)!)
	{
		if (ainb::node_type(data, child.target_node)! == ainb::NODE_TYPE_BOOL_SELECTOR) return bytes::INVALID_DATA~;
	}
	return found;
}

<* Added node `place`'s GUID: "GOTBronzeScale", a zero, then its place + 1 (not in the file; fixed, so a seed's files are the same each time). *>
fn char[16] added_node_guid(usz place) @local
{
	char[16] guid = { 0x47, 0x4F, 0x54, 0x42, 0x72, 0x6F, 0x6E, 0x7A, 0x65, 0x53, 0x63, 0x61, 0x6C, 0x65, 0x00, 0x00 };
	guid[15] = (char)(place + 1);
	return guid;
}

<* The IsGet structure of the save data (every item's "got it" flag is a member). *>
const String IS_GET_STRUCTURE @local = "IsGet";

// ------------------------------------------------------------------------------------------------ the bronze tint

<* The Silver Scale's model file, and the Bronze Scale's copy of it (its own project, the same model name). *>
const String SILVER_SCALE_MODEL_FILE @local = "Model/Item_Scale_Silver.Item_Scale_Silver.bfres.zs";
const String BRONZE_SCALE_MODEL_PROJECT = "Item_Scale_Bronze";
const String BRONZE_SCALE_MODEL_FILE = "Model/Item_Scale_Bronze.Item_Scale_Silver.bfres.zs";

<* A texture the Bronze Scale has its own copy of: the game's file and name, the copy's, and whether it is tinted. *>
struct TextureCopy @local
{
	String game_file;
	String copy_file;
	String game_name;
	String copy_name;
	<* the model names it (its name is changed in the model copy) *>
	bool in_model;
	bool tinted;
}

const TextureCopy[*] TEXTURE_COPIES @local = {
	{ "Tex/Mt_Item_Scale_Silver_Alb.bntx.zs", "Tex/Mt_Item_Scale_Bronze_Alb.bntx.zs", "Mt_Item_Scale_Silver_Alb", "Mt_Item_Scale_Bronze_Alb", true, true },
	{ "Tex/Mt_Item_Scale_Silver_Emc.bntx.zs", "Tex/Mt_Item_Scale_Bronze_Emc.bntx.zs", "Mt_Item_Scale_Silver_Emc", "Mt_Item_Scale_Bronze_Emc", true, true },
	{ "Tex/Mt_Item_Scale_Silver_2_Emc.bntx.zs", "Tex/Mt_Item_Scale_Bronze_2_Emc.bntx.zs", "Mt_Item_Scale_Silver_2_Emc", "Mt_Item_Scale_Bronze_2_Emc", true, true },
	// the item's icons, named after the item actor; the shadow one is a silhouette, copied as it is
	{ "UI/Tex/Icon/Item_Scale_Silver.bntx.zs", "UI/Tex/Icon/Item_Scale_Bronze.bntx.zs", "Item_Scale_Silver", "Item_Scale_Bronze", false, true },
	{ "UI/Tex/IconSh/Item_Scale_Silver_Sh.bntx.zs", "UI/Tex/IconSh/Item_Scale_Bronze_Sh.bntx.zs", "Item_Scale_Silver_Sh", "Item_Scale_Bronze_Sh", false, false },
};

<* Bronze (#CC8033), as 0-1 channels: a tinted texel is this times its brightness, times BRONZE_BRIGHTNESS. *>
const float[3] BRONZE_COLOR = { 0.80f, 0.50f, 0.20f };
<* How much brighter than the texel's own brightness the bronze is (the silver texture is light grey: about 0.7). *>
const float BRONZE_BRIGHTNESS = 1.25f;

<*
 The Bronze Scale's model copy and its texture copies, each with the size table entry of the game's file it copies
 (the writer adds what it grew).

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_bronze_model(PatchSet* patches, Restbl* size_table, Progress* progress) @local
{
	Allocator a = patches.allocator;
	patchset::Latest model = patches.read(SILVER_SCALE_MODEL_FILE)!;
	char[] renamed_model = alloc::clone_slice(a, model.data);
	foreach (copy : TEXTURE_COPIES)
	{
		if (!copy.in_model) continue;
		// the whole name (a zero after it): Mt_Item_Scale_Silver_Emc is not the start of another name then
		if (rename_whole_names(a, renamed_model, copy.game_name, copy.copy_name) != 1)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Bronze Scale: %s doesn't name %s once", SILVER_SCALE_MODEL_FILE, copy.game_name)~;
		}
	}
	copy_size_entry(size_table, SILVER_SCALE_MODEL_FILE, BRONZE_SCALE_MODEL_FILE, progress)!;
	patches.emit(BRONZE_SCALE_MODEL_FILE, model.data, renamed_model, model.dictionary, true)!;

	foreach (copy : TEXTURE_COPIES)
	{
		patchset::Latest texture = patches.read(copy.game_file)!;
		char[]? copied = copy.tinted ? tinted_texture(a, texture.data) : alloc::clone_slice(a, texture.data);
		if (catch copied) return progress.fail(patchset::NOT_AS_EXPECTED, "Bronze Scale: %s couldn't be tinted", copy.game_file)~;
		if (rename_whole_names(a, copied, copy.game_name, copy.copy_name) == 0)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Bronze Scale: %s doesn't name %s", copy.game_file, copy.game_name)~;
		}
		copy_size_entry(size_table, copy.game_file, copy.copy_file, progress)!;
		// a new file: its "original" is the game's, so the writer's size table step sees how much it grew
		patches.emit(copy.copy_file, texture.data, copied, texture.dictionary, true)!;
	}
	progress.log("Swimming Requires Bronze Scale: the Bronze Scale's model and icons tinted bronze");
}

<* Overwrites every `old_name` in `data` followed by a zero with `new_name` (the same length); returns how many. *>
fn usz rename_whole_names(Allocator allocator, char[] data, String old_name, String new_name) @local
{
	assert(old_name.len == new_name.len);
	char[] old_with_zero = alloc::new_array(allocator, char, old_name.len + 1);
	old_with_zero[:old_name.len] = ((char[])old_name)[..];
	char[] new_with_zero = alloc::new_array(allocator, char, new_name.len + 1);
	new_with_zero[:new_name.len] = ((char[])new_name)[..];
	return tunic_colors::rename_in_place(data, (String)old_with_zero, (String)new_with_zero);
}

<* The copy's size table entry: the game file's (the writer adds however much the copy grew). *>
fn void? copy_size_entry(Restbl* size_table, String game_file, String copy_file, Progress* progress) @local
{
	String copy_key = size_key_of(copy_file);
	if (size_table.is_crc_taken(copy_key))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Bronze Scale: %s can't get a size table entry", copy_file)~;
	}
	if (try game_size = size_table.get_size(size_key_of(game_file))) size_table.set_size(copy_key, game_size);
}

<* A file's size table name: its path without the compression's ".zs". *>
fn String size_key_of(String rel) @local => rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;

<*
 The single-texture BNTX file `original` (an ASTC sRGB texture) tinted bronze: each texel the bronze color times
 its brightness, its alpha kept; written as BC1 sRGB, or BC3 when some texel is see-through (tunic_colors). A
 texture with its channels moved about (bntx Texture.channel_sources) or not ASTC sRGB is refused
 (bytes::INVALID_DATA): the tint would come out wrong.

 @return? bytes::INVALID_DATA
*>
fn char[]? tinted_texture(Allocator allocator, char[] original) => texture_tinted(allocator, original, BRONZE_COLOR, BRONZE_BRIGHTNESS);

<*
 The single-texture BNTX file `original` (an ASTC, BC1 or BC3 sRGB texture) tinted `color`: each texel `color` times
 its brightness times `brightness`, its alpha kept, as tinted_texture says (Bronze Scale; Grass Patch Shuffle's dead
 grass, pickups_dead_grass).

 @return? bytes::INVALID_DATA
*>
fn char[]? texture_tinted(Allocator allocator, char[] original, float[3] color, float brightness)
{
	Texture texture = bntx::texture_at(original, 0)!;
	if (texture.channel_sources != bntx::DEFAULT_CHANNEL_SOURCES) return bytes::INVALID_DATA~;
	if ((texture.format & 0xFF) != SRGB_FORMAT_VARIANT) return bytes::INVALID_DATA~;
	// a BC1 or BC3 texture (the dead grass's far-away billboard is BC1) as the tunic colors read it, see-through
	// texels and alpha kept; the game's ASTC ones with their alpha
	bool is_block_compressed = texture.format == bntx::FORMAT_BC1_SRGB || texture.format == bntx::FORMAT_BC3_SRGB;
	Picture picture = is_block_compressed ? tunic_colors::decode_level_zero(allocator, original)! : decode_astc_with_alpha(allocator, original, texture)!;
	foreach (&texel : picture.texels)
	{
		float[3] texel_color = { tunic_colors::unit_of((*texel)[0]), tunic_colors::unit_of((*texel)[1]), tunic_colors::unit_of((*texel)[2]) };
		float texel_brightness = tunic_colors::luminosity_of(texel_color) * brightness;
		for (usz channel = 0; channel < 3; channel++) (*texel)[channel] = tunic_colors::byte_of(color[channel] * texel_brightness);
	}
	return tunic_colors::rebuilt_with_picture(allocator, original, picture);
}

<* The low byte of a BNTX format: 0x06 is the sRGB variant (0x01 the plain one). *>
const uint SRGB_FORMAT_VARIANT @local = 0x06;

<*
 Level 0 of ASTC texture `texture` (in BNTX file `data`) as a picture with its alpha (has_alpha only when some texel
 isn't opaque). Like tunic_colors' ASTC decoding, which keeps no alpha (the tunics have none).

 @return? bytes::INVALID_DATA
*>
fn Picture? decode_astc_with_alpha(Allocator allocator, char[] data, Texture texture) @local
{
	uint[2] footprint;
	if (!bntx::astc_footprint(texture.format, &footprint)) return bytes::INVALID_DATA~;
	usz footprint_width = footprint[0];
	usz footprint_height = footprint[1];
	usz width = texture.width;
	usz height = texture.height;
	usz blocks_wide = (width + footprint_width - 1) / footprint_width;
	usz blocks_high = (height + footprint_height - 1) / footprint_height;
	Picture picture = { .width = width, .height = height };
	picture.texels = alloc::alloc_array(allocator, Rgb8, (sz)(width * height));
	picture.alpha = alloc::alloc_array(allocator, char, (sz)(width * height));
	astc::Rgba[astc::MAX_FOOTPRINT_TEXELS] block_texels;
	for (usz block_y = 0; block_y < blocks_high; block_y++)
	{
		for (usz block_x = 0; block_x < blocks_wide; block_x++)
		{
			usz block_offset = texture.data_offset + bntx::block_linear_byte_offset(block_x * astc::BLOCK_SIZE, block_y,
				blocks_wide * astc::BLOCK_SIZE, texture.block_height_gobs);
			if (block_offset + astc::BLOCK_SIZE > data.len) return bytes::INVALID_DATA~;
			astc::decode_block_of_footprint((char[astc::BLOCK_SIZE]*)&data[block_offset], footprint[0], footprint[1], &block_texels);
			for (usz texel_y = 0; texel_y < footprint_height; texel_y++)
			{
				for (usz texel_x = 0; texel_x < footprint_width; texel_x++)
				{
					usz x = block_x * footprint_width + texel_x;
					usz y = block_y * footprint_height + texel_y;
					if (x >= width || y >= height) continue;
					astc::Rgba texel = block_texels[texel_y * footprint_width + texel_x];
					picture.texels[y * width + x] = { texel.r, texel.g, texel.b };
					picture.alpha[y * width + x] = texel.a;
					if (texel.a != 255) picture.has_alpha = true;
				}
			}
		}
	}
	return picture;
}
