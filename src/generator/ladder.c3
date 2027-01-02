// Climbing Requires the Ladder (settings HARDCORE_CLIMBING_REQUIRES_LADDER), new in 0.9.0 and written in C3 (not in the
// Zig reference, OotrR or Clawshot).
//
// Link can't climb until he owns the Ladder, a new item: he no longer grabs a ladder, a climbable vine or wall, or a
// climbable fence. The logic puts the Ladder before every place it counts as needing a climb (logic.climb).
//
// What this step adds to the game:
// - the item: `Item_Ladder`, a key item (pickups' PickupCloner.key_item) with the model of a Kokiri Forest ladder
//   (Land_Kokiri_LadderWood_A, 7.3 m tall, 17 rungs): its model file is copied as model project Item_Ladder
//   (Model/Item_Ladder.Land_Kokiri_LadderWood_A.bfres: the game names model files <project>.<model>), cut off above
//   its fourth rung (LADDER_CUT_HEIGHT) and shrunk to LADDER_SCALE (formats/bfres), and its RSDB model box cut and
//   scaled with it. Its textures are the
//   ladder's own (Tex/, found by name). It rests on the ground and on shelves like the Silver Scale, a model about as
//   big, and takes the Silver Scale's animations (PickupCloner.animate_like), so it turns in Link's hands like any
//   item: the scenery ladder has none of its own. A saved IsGet.Item_Ladder flag is listed in the IsGet structure (the game sets it when the item reaches the
//   pouch, from a chest, a pickup or a gift: gamedata's add_is_get_member), and it gets its texts. It has no
//   pause-menu button;
// - the climb check: Link's state schedulers (AI/Player.scheduler.<state>.module.ainb, the same files in Player_Base,
//   Player_Adult and Player_Child) choose his next state. While he climbs, the climb scheduler (walls, vines and
//   fences: action verb 70) and the ladder scheduler (verb 71) choose each moment whether he keeps climbing: their
//   selectors' "Climb" and "ClimbLadder" plugs, each to an ExecuteBSASetActionVerb of the climb. The game has no
//   setting for it, so nodes are added (formats/ainb_nodes) and each such plug points at a BoolSelector instead:
//
//       Selector (as before)
//         Climb -> BoolSelector (Input: IsGet.Item_Ladder)
//                    True  -> the game's ExecuteBSASetActionVerb (he keeps climbing, as before)
//                    False -> the selector's own Fall (he lets go at once)
//         ClimbLadder -> the same around the game's ladder climb
//
//   Link still starts every climb as the game does, and slips off at once without the Ladder. The first version
//   (0.9.0 test) refused the climb where it starts instead (in walking, jumping, hanging from a ledge...): there the
//   game kept finding other ways onto the vines (his ledge hang runs the same ExecutePlayerClimb as climbing, and
//   with the climb refused he hopped up to grab the vines as a ledge, over and over). Letting go inside the climb
//   catches every way in. The flag is read as the swim check reads the Bronze Scale's (bronze_scale): a
//   QueryGetNonStructGameDataStruct of "IsGet" gives the structure, a QueryGetGameDataBool its member; both are
//   shared by the file's checks.
//   Confirmed in-game (0.9.0): without the Ladder, Link slides off vines and ladders.
//
// Memory: everything lives in the step's scratch memory (patches.allocator), never freed piece by piece.
module goggles::generator::ladder;
import goggles::formats::msbt, goggles::formats::restbl, goggles::formats::sarc;
import goggles::formats::ainb, goggles::formats::bfres;
import goggles::logic::logic;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::pickups, goggles::generator::gamedata;
import goggles::generator::textpatches, goggles::generator::translations;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list;

<* The actor whose model the Ladder shows (a Kokiri Forest ladder), and its model file. *>
const String LADDER_MODEL_ACTOR = "Land_Kokiri_LadderWood_A";
const String GAME_LADDER_MODEL_FILE @local = "Model/Land_Kokiri_LadderWood_A.Land_Kokiri_LadderWood_A.bfres.zs";
<* The Ladder's copy of it (its own project, the same model name), shrunk by LADDER_SCALE. *>
const String LADDER_MODEL_PROJECT = "Item_Ladder";
const String LADDER_MODEL_FILE = "Model/Item_Ladder.Land_Kokiri_LadderWood_A.bfres.zs";
<*
 The height the game's ladder is cut off at: between its fourth rung (1.4 m, its rope lashings up to 1.53 m) and its
 fifth (from 1.68 m), where only the rails are, so the rails end flat there and no rung is cut (0.9.0 research).
*>
const float LADDER_CUT_HEIGHT = 1.60f;
<* The four rungs left are 1.67 m tall and 1.34 m wide; three tenths of that is half a metre by 40 cm. *>
const float LADDER_SCALE = 0.25f;
<*
 The item whose pickups and shelves the Ladder's rest and are boxed like (a model about as big), and whose
 animations it takes.
*>
const String RESTS_LIKE_ACTOR @local = "Item_Scale_Silver";
<* The saved flag the game sets once the Ladder is in the pouch: the climb check reads it. *>
const String LADDER_FLAG = "IsGet.Item_Ladder";
<* The IsGet flag every new key item's own flag is shaped like (keyitems). *>
const String ISGET_TEMPLATE @local = "IsGet.Item_Medal_Forest";
const String ITEM_MESSAGES @local = "ActorMsg/PouchContent.msbt";
<* The IsGet structure of the save data (every item's "got it" flag is a member). *>
const String IS_GET_STRUCTURE @local = "IsGet";

<*
 Makes the Ladder: its model, item, save flag and texts, and puts the climb check in Link's state schedulers. Before
 the progressive pickups and anything else that clones items into pickups or shelves.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? build(World* game_world, PatchSet* patches, PickupCloner* cloner, Progress* progress)
{
	add_ladder_model(patches, cloner.restbl, progress)!;
	cloner.use_model_project(world::LADDER_ACTOR, LADDER_MODEL_PROJECT);
	cloner.cut_model_box(world::LADDER_ACTOR, LADDER_CUT_HEIGHT);
	cloner.scale_model_box(world::LADDER_ACTOR, LADDER_SCALE);
	cloner.animate_like(world::LADDER_ACTOR, RESTS_LIKE_ACTOR);
	cloner.key_item(world::LADDER_ACTOR, LADDER_MODEL_ACTOR)!;
	cloner.rest_like(world::LADDER_ACTOR, RESTS_LIKE_ACTOR);
	add_flag(game_world, patches, progress)!;
	add_texts(game_world, patches, progress)!;
	add_climb_check(patches, cloner.restbl, progress)!;
}

<*
 The Ladder's model file: the Kokiri Forest ladder's, cut off at LADDER_CUT_HEIGHT and every vertex scaled by
 LADDER_SCALE, with the size table entry of the game's file (the writer adds what it grew: nothing).

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_ladder_model(PatchSet* patches, Restbl* size_table, Progress* progress) @local
{
	Allocator a = patches.allocator;
	patchset::Latest model = patches.read(GAME_LADDER_MODEL_FILE)!;
	char[] shrunk = alloc::clone_slice(a, model.data);
	usz? emptied = bfres::cut_above(shrunk, LADDER_CUT_HEIGHT);
	if (catch emptied) return progress.fail(patchset::NOT_AS_EXPECTED, "Ladder: %s is not as expected", GAME_LADDER_MODEL_FILE)~;
	usz? scaled = bfres::scale_vertex_positions(shrunk, LADDER_SCALE);
	if (catch scaled) return progress.fail(patchset::NOT_AS_EXPECTED, "Ladder: %s is not as expected", GAME_LADDER_MODEL_FILE)~;
	copy_size_entry(size_table, GAME_LADDER_MODEL_FILE, LADDER_MODEL_FILE, progress)!;
	patches.emit(LADDER_MODEL_FILE, model.data, shrunk, model.dictionary, true)!;
	progress.log("Climbing Requires the Ladder: the Ladder's model made (%d triangles cut off, %d vertices shrunk)", emptied, scaled);
}

<* The copy's size table entry: the game file's (the writer adds however much the copy grew). *>
fn void? copy_size_entry(Restbl* size_table, String game_file, String copy_file, Progress* progress) @local
{
	String copy_key = size_key_of(copy_file);
	if (size_table.is_crc_taken(copy_key))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Ladder: %s can't get a size table entry", copy_file)~;
	}
	if (try game_size = size_table.get_size(size_key_of(game_file))) size_table.set_size(copy_key, game_size);
}

<* A file's size table name: its path without the compression's ".zs". *>
fn String size_key_of(String rel) @local => rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;

<*
 IsGet.Item_Ladder and its IsGet structure entry, so the game sets it whenever the Ladder reaches the pouch.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_flag(World* game_world, PatchSet* patches, Progress* progress) @local
{
	Allocator a = patches.allocator;
	String rel = game_world.find(a, "GameData", "GameDataList")!;
	patchset::Latest original = patches.read(rel)!;
	GameDataPatcher save_data = gamedata::patcher_init(a, rel, original.data, original.dictionary, progress)!;
	if (!save_data.add_saved_bool(LADDER_FLAG, false, ISGET_TEMPLATE)!)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", LADDER_FLAG)~;
	}
	if (!save_data.add_is_get_member(world::LADDER_ACTOR)!)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the IsGet structure already has %s", world::LADDER_ACTOR)~;
	}
	save_data.finish(patches)!;
}

const ItemPhrases LADDER_TEXTS @local = {
	translations::LADDER_NAME,
	{ "A light wooden ladder. With it, you can climb\nladders, vines and climbable walls.",
	  "Una escalera ligera de madera. Con ella puedes\ntrepar por escaleras, enredaderas y muros.",
	  "Une échelle légère en bois. Grâce à elle, vous\npouvez grimper aux échelles, lianes et murs." },
	{ "You got the Ladder!", "¡Has conseguido la escalera!", "Vous avez obtenu l'échelle !" },
	{ "Now you can climb!", "¡Ya puedes trepar!", "Vous pouvez grimper !" },
};

<*
 The Ladder's name, description and get message in every language (Spanish and French in theirs, English in the
 others). Never an empty get caption: the get window shows it as a second box, and an empty one softlocked the game
 (progressive_pickups).

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_texts(World* game_world, PatchSet* patches, Progress* progress) @local
{
	usz done = textpatches::add_item_phrases(game_world, patches, ITEM_MESSAGES, world::LADDER_ACTOR, LADDER_TEXTS,
		"Ladder", progress)!;
	if (done == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no message archive holds %s", ITEM_MESSAGES)~;
}

// ------------------------------------------------------------------------------------------------ the climb check

<* The packs holding Link's state schedulers (the same files in each). *>
const String[*] PLAYER_PACKS @local = {
	"Pack/Actor/Player_Base.pack.zs",
	"Pack/Actor/Player_Adult.pack.zs",
	"Pack/Actor/Player_Child.pack.zs",
};
<*
 The schedulers of Link's climbs: wall, vine and fence (its "Climb" and "ClimbLadder" plugs keep him climbing) and
 ladder (its "ClimbLadder" plug). Each selector also has a "Fall" plug (the game's files, 0.9.0 research).
*>
const String[*] CLIMB_SCHEDULERS = {
	"AI/Player.scheduler.climb.module.ainb",
	"AI/Player.scheduler.climbladder.module.ainb",
};
<* The selector plugs that keep Link climbing: walls, vines and fences, and ladders. *>
const String[*] CLIMB_PLUGS = { "Climb", "ClimbLadder" };
<* The selector plug the check falls to without the Ladder. *>
const String FALL_PLUG @local = "Fall";
<* The node a climb plug leads to in the game's files: it sets Link's next action verb. *>
const String SET_ACTION_VERB_TYPE @local = "ExecuteBSASetActionVerb";
<* Nodes added: the two shared ones that read the flag, then a BoolSelector for each climb plug. *>
const usz SHARED_CHECK_NODES @local = 2;
const usz MAX_ADDED_NODES @local = SHARED_CHECK_NODES + CLIMB_PLUGS.len;

<*
 Puts the Ladder check in every scheduler of CLIMB_SCHEDULERS in every player pack (see the module comment),
 and grows each file's size table entry with it.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_climb_check(PatchSet* patches, Restbl* size_table, Progress* progress) @local
{
	Allocator a = patches.allocator;
	// per scheduler: the biggest growth and the length it grew from (one size table entry for all three packs)
	usz[CLIMB_SCHEDULERS.len] biggest_growth;
	usz[CLIMB_SCHEDULERS.len] original_length;
	usz checked_plugs = 0;
	foreach (pack_path : PLAYER_PACKS)
	{
		patchset::Latest pack = patches.read(pack_path)!;
		sarc::NewFile[CLIMB_SCHEDULERS.len] replaced;
		foreach (scheduler_index, scheduler : CLIMB_SCHEDULERS)
		{
			sarc::Entry scheduler_file;
			bool? found = sarc::find_file(a, pack.data, scheduler, &scheduler_file);
			if (catch found) return progress.fail(patchset::NOT_AS_EXPECTED, "Ladder: %s isn't a pack this version can read", pack_path)~;
			if (!found) return progress.fail(patchset::NOT_AS_EXPECTED, "Ladder: %s has no %s", pack_path, scheduler)~;
			CheckedScheduler? checked = scheduler_with_check(a, scheduler_file.data);
			if (catch checked) return progress.fail(patchset::NOT_AS_EXPECTED, "Ladder: %s in %s is not as expected", scheduler, pack_path)~;
			replaced[scheduler_index] = { .name = scheduler, .data = checked.data };
			checked_plugs += checked.plugs;
			usz growth = checked.data.len - scheduler_file.data.len;
			if (growth > biggest_growth[scheduler_index])
			{
				biggest_growth[scheduler_index] = growth;
				original_length[scheduler_index] = scheduler_file.data.len;
			}
		}
		char[]? new_pack = sarc::rebuild(a, pack.data, replaced[..], {});
		if (catch new_pack) return progress.fail(patchset::NOT_AS_EXPECTED, "Ladder: %s couldn't be rebuilt", pack_path)~;
		patches.emit_zs(pack_path, pack, new_pack)!;
	}
	foreach (scheduler_index, scheduler : CLIMB_SCHEDULERS)
	{
		if (try old_size = size_table.get_size(scheduler))
		{
			usz original = original_length[scheduler_index];
			size_table.set_size(scheduler, pickups::scaled_param_size(old_size, original + biggest_growth[scheduler_index], original));
		}
	}
	progress.log("Climbing Requires the Ladder: %d climbs let go without the Ladder (%d schedulers, %d packs)",
		checked_plugs / PLAYER_PACKS.len, CLIMB_SCHEDULERS.len, PLAYER_PACKS.len);
}

<* A scheduler with the Ladder check, and how many climb plugs got it. *>
struct CheckedScheduler
{
	char[] data;
	usz plugs;
}

<* A climb plug found in a scheduler: its selector, its name and the game's node it leads to. *>
struct ClimbPlug @local
{
	ushort selector;
	String name;
	ushort game_node;
}

<*
 Scheduler `data` with the Ladder check in front of each of its climb plugs (module comment), allocated with
 `allocator`: without the Ladder, the check leads to the node of the selector's Fall plug. Refuses
 (bytes::INVALID_DATA) a file with no climb plug, one whose climb plug leads anywhere but the game's
 ExecuteBSASetActionVerb (a changed game file, or one already checked), or one whose selector has no Fall plug.

 @return? bytes::INVALID_DATA
*>
fn CheckedScheduler? scheduler_with_check(Allocator allocator, char[] data)
{
	ClimbPlug[MAX_ADDED_NODES] found;
	usz found_count = find_climb_plugs(data, &found)!;
	if (found_count == 0) return bytes::INVALID_DATA~;
	ushort fall = fall_node_of(data, found[0].selector)!;
	ushort first = (ushort)ainb::node_count(data)!;
	ushort owns_ladder = first;
	ushort is_get_structure = first + 1;

	NewNode[MAX_ADDED_NODES] nodes;
	nodes[0] = {
		// IsGet.Item_Ladder, read as the swim check reads the Bronze Scale's flag (bronze_scale)
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "QueryGetGameDataBool",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = {
			{ .type = BOOL, .name = "DispError", .value = 1 },
			{ .type = BOOL, .name = "OutputOnlyOnEnter" },
		},
		.inputs = {
			{ .type = INT, .name = "GameDataIndex", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT, .value = (uint)-1 },
			{ .type = STRING, .name = "GameDataName", .flags = ainb::CONSTANT_INPUT_CHANGED, .text = world::LADDER_ACTOR },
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
			{ .kind = ainb::PLUG_KIND_GENERIC, .target_node = owns_ladder, .name = "Value" },
		},
		.guid = added_node_guid(1),
	};

	ushort[MAX_ADDED_NODES] checks;
	usz slot = SHARED_CHECK_NODES;
	for (usz plug_index = 0; plug_index < found_count; plug_index++)
	{
		ushort check = first + (ushort)slot;
		checks[plug_index] = check;
		// The lists below are copied into `allocator`: a literal list in this loop lives in the loop's body, so each
		// pass would reuse (and overwrite) the one before's.
		// Element_BoolSelector, as the game's (Player.event.root's EventTriggerSetMaxLife)
		nodes[slot] = {
			.node_type = ainb::NODE_TYPE_BOOL_SELECTOR,
			.properties = alloc::clone_slice(allocator, (NewProperty[]){
				{ .type = INT, .name = "CalculateTiming" },
				{ .type = BOOL, .name = "ChildFrameSync" },
				{ .type = BOOL, .name = "InputValue" },
				{ .type = BOOL, .name = "IsNoSelectWhenChildBusy" },
			}),
			.inputs = alloc::clone_slice(allocator, (NewInput[]){
				{ .type = BOOL, .name = "Input", .linked = true, .source_node = owns_ladder, .source_output = 0 },
			}),
			.plugs = alloc::clone_slice(allocator, (NewPlug[]){
				{ .kind = ainb::PLUG_KIND_GENERIC, .target_node = owns_ladder, .name = "Input" },
				{ .kind = ainb::PLUG_KIND_CHILD, .target_node = found[plug_index].game_node, .name = "True" },
				{ .kind = ainb::PLUG_KIND_CHILD, .target_node = fall, .name = "False" },
			}),
			.queries = alloc::clone_slice(allocator, (ushort[]){ owns_ladder }),
			.guid = added_node_guid(slot),
		};
		slot++;
	}
	char[] checked = ainb::append_nodes(allocator, data, nodes[:slot])!;
	for (usz plug_index = 0; plug_index < found_count; plug_index++)
	{
		ClimbPlug plug = found[plug_index];
		ainb::set_plug_target(checked, plug.selector, ainb::PLUG_KIND_CHILD, plug.name, checks[plug_index])!;
	}
	return { .data = checked, .plugs = found_count };
}

<*
 The node the Fall child plug of `selector` leads to (the game's ExecuteBSASetActionVerb of a fall).

 @return? bytes::INVALID_DATA
*>
fn ushort? fall_node_of(char[] data, ushort selector) @local => @pool()
{
	foreach (plug : ainb::node_plugs(tmem, data, selector, ainb::PLUG_KIND_CHILD)!)
	{
		if (plug.name != FALL_PLUG) continue;
		if (ainb::node_type_name(data, plug.target_node)! != SET_ACTION_VERB_TYPE) return bytes::INVALID_DATA~;
		return (ushort)plug.target_node;
	}
	return bytes::INVALID_DATA~;
}

<*
 The climb plugs of scheduler `data` (child plugs named in CLIMB_PLUGS, each leading to the game's
 ExecuteBSASetActionVerb), written to `found`; returns how many. Refuses (bytes::INVALID_DATA) a climb plug leading
 anywhere else, a plug name twice, or more plugs than `found` holds.

 @return? bytes::INVALID_DATA
*>
fn usz? find_climb_plugs(char[] data, ClimbPlug[MAX_ADDED_NODES]* found) @local => @pool()
{
	usz count = 0;
	uint node_total = ainb::node_count(data)!;
	for (uint node = 0; node < node_total; node++)
	{
		foreach (plug : ainb::node_plugs(tmem, data, node, ainb::PLUG_KIND_CHILD)!)
		{
			bool is_climb_plug = false;
			foreach (climb_plug : CLIMB_PLUGS) if (plug.name == climb_plug) is_climb_plug = true;
			if (!is_climb_plug) continue;
			if (ainb::node_type_name(data, plug.target_node)! != SET_ACTION_VERB_TYPE) return bytes::INVALID_DATA~;
			for (usz earlier = 0; earlier < count; earlier++)
			{
				if ((*found)[earlier].name == plug.name) return bytes::INVALID_DATA~;
			}
			if (count == CLIMB_PLUGS.len) return bytes::INVALID_DATA~;
			// the plug's name is the constant it matched (the file's own string lives in tmem)
			String name = plug.name == CLIMB_PLUGS[0] ? CLIMB_PLUGS[0] : CLIMB_PLUGS[1];
			(*found)[count++] = { .selector = (ushort)node, .name = name, .game_node = (ushort)plug.target_node };
		}
	}
	return count;
}

<* Added node `place`'s GUID: "GOTLadderClimb", a zero, then its place + 1 (not in the file; fixed, so a seed's files are the same each time). *>
fn char[16] added_node_guid(usz place) @local
{
	char[16] guid = { 0x47, 0x4F, 0x54, 0x4C, 0x61, 0x64, 0x64, 0x65, 0x72, 0x43, 0x6C, 0x69, 0x6D, 0x62, 0x00, 0x00 };
	guid[15] = (char)(place + 1);
	return guid;
}
