// Ice Traps (settings ICE_TRAPS): the traps in the game files. New in 0.9.2, written in C3 after OotrR's fake item traps
// (https://github.com/Mozencaz/OotrR, src/oot_rando/patching/fake_traps.py; MIT License, Copyright (c) 2026 Mozencaz):
// the same trap items, sensor and hook, checked against this game's files (0.9.2 research: no event action freezes or
// hurts Link, and no actor an event can create hits him; he is frozen only by an attack whose damage element is Frozen).
// The fill decides where traps go and what each looks like (fill_ice_traps.c3).
//
// - Each placed trap is a key item of its own, "Item_Trap_<n>" (n counts the seed's traps from 1, in location order),
//   with the model of the item it looks like (pickups' PickupCloner.key_item, as the progressive stand-ins), the name of
//   that item (a shop shelf shows it) and get texts that say it was a trap. Its chest, pickup, pot drop, Gold Skulltula
//   drop or shelf is built from it like any other item's (patches patch_actor). The pouch sets its saved IsGet flag
//   when it is got, as for every new key item (gamedata add_is_get_member).
// - The freeze: "RandoIceTrapSensor", a copy of the Sun's Song's sensor (SongOfTheSunSensorActor, created by an event
//   with GameSystemActor.EventTriggerRequestCreateConditionSensor, Dm_SY_Ocarina) that carries the vanilla ice-trap
//   chest's attack (Obj_TBox_A_04: damage element Frozen, 2 damage) and hits the player around Link instead of the
//   enemies 12 m around him: an enemy attack sensor (Enemy_BabyDodongo's EnemyAttackReceipt contacts, EnemyAttack
//   layer, HitToPlayer mask) owned by an object (ObjectCommon affiliation, as the trap chest). Its AI waits 30 frames
//   (the get event ends a few steps after the hook and Link can't be hit during it), attacks for 30 frames, then
//   removes the sensor (as Volvagia's fire-breath field: a counter, a counter beside the attack, then death).
// - Child Link can't be frozen in the game (Player_Child's ConditionParam: IsEnableFrozen false; adult true): with
//   traps it is turned on, so every ice attack freezes child Link too. He has no ice shell of his own, so he stands
//   frozen without one (OotrR also copies adult Link's shell effects; not done here).
// - Every item get ends in ActionGuide:ActionGuide and every purchase in ActionGuide:ActionGuideForShop: each trap's
//   check goes in front of both (as progressive_pickups'):
//
//       IsGet.<trap>?       yes -> RandoTrapSprung.<trap>?  yes -> the entry's first event
//                                                           no  -> set it -> (not a shelf's: out of the pouch, so the
//                                                                  menu doesn't list it) -> create the sensor -> ...
//                           no  -> the next trap's check
//
//   so each trap freezes Link once. A shelf's trap stays in the pouch, so the shop doesn't sell it again (the
//   progressive shelves' reason).
//
// Not tested in-game yet.
module goggles::generator::ice_traps;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::evfl, goggles::formats::msbt;
import goggles::formats::ainb, goggles::formats::elink;
import goggles::game::world;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::generator::fill, goggles::generator::patchset, goggles::generator::pickups;
import goggles::generator::gamedata, goggles::generator::flows, goggles::generator::textpatches;
import goggles::generator::keyitems;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list;

<* item_texts_in: the archive has no text for the item. *>
excuse NOT_FOUND;

// ------------------------------------------------------------------------------------------------- the traps

<* "Item_Trap_7": a placed trap's item (well within pickups::MAX_KEY_ITEM_NAME). *>
const String TRAP_ITEM_PREFIX = "Item_Trap_";
<* the saved flag set once a trap has frozen Link ("RandoTrapSprung.Item_Trap_7") *>
const String SPRUNG_PREFIX = "RandoTrapSprung.";
<* the prefix of every event added to ActionGuide here *>
const String ADDED_PREFIX @local = "RandoTrap";
const String ISGET_TEMPLATE @local = "IsGet.Item_Medal_Forest";
const String ITEM_MESSAGES @local = "ActorMsg/PouchContent.msbt";

<* A trap's own get texts in one language: the archive's language code (its name's third and fourth letters,
   "USes.Product.110.sarc.zs" is "es") and the texts. Languages not listed get English. *>
struct TrapGetTexts
{
	String language;
	String message;
	String caption;
}

const TrapGetTexts[*] TRAP_GET_TEXTS @local = {
	{ .language = "en", .message = "Too bad, it's an Ice Trap!", .caption = "Brrr... Link is frozen!" },
	{ .language = "es", .message = "¡Qué mala suerte, es una trampa de hielo!", .caption = "Brrr... ¡Link se ha congelado!" },
	// (OotrR's French, with the ice added)
	{ .language = "fr", .message = "Dommage, c'est un piège de glace !", .caption = "Brrr... Link est gelé !" },
};

<* The get texts for the message archive `archive_name` (English for a language without its own). *>
fn TrapGetTexts trap_get_texts_for(String archive_name)
{
	String language = language_of_archive(archive_name);
	foreach (texts : TRAP_GET_TEXTS) if (texts.language == language) return texts;
	return TRAP_GET_TEXTS[0];
}

// ----------------------------------------------------------------------------- item texts by language (shared)
//
// Helpers for any step that writes text per language (the translation of the randomizer's texts builds on them):
//   - the game keeps one message archive per language: Mals/<region><language>.Product.110.sarc.zs ("USes...": US
//     Spanish). language_of_archive gives its two-letter language ("en", "es", "fr", ...).
//   - an item's texts are in each archive's ActorMsg/PouchContent.msbt, under "<base>_Name", "_Caption",
//     "_GetMessage", "_GetCaption", the base being the item key behind one of ITEM_LABEL_PREFIXES (item_label_in).
//   - item_texts_in reads an item's name and description from one archive's messages (msbt::raw of the file), as
//     raw texts with their formatting tags and terminator, ready to go into msbt::add_texts as they are.

<* The language of message archive `archive_name`: its third and fourth letters ("USes.Product.110.sarc.zs" is
   "es"), or "en" for a name too short to have one. A view into `archive_name`. *>
fn String language_of_archive(String archive_name)
{
	return archive_name.len >= 4 ? archive_name[2:2] : "en";
}

<* An item's name and description in one language: raw texts (formatting tags and terminator included), views into
   the message file they were read from. *>
struct ItemTexts
{
	char[] name;
	char[] caption;
}

<* The name and description of item `key` in item messages `existing` (msbt::raw of one archive's
   PouchContent.msbt); NOT_FOUND when the archive has no name for it. A missing description is empty. *>
fn ItemTexts? item_texts_in(Allocator a, String key, msbt::Raw* existing)
{
	String base = item_label_in(a, key, existing);
	if (base.len == 0) return NOT_FOUND~;
	return {
		.name = existing.text(string::format(a, "%s_Name", base)) ?? {},
		.caption = existing.text(string::format(a, "%s_Caption", base)) ?? {},
	};
}

<* The prefixes of an item's labels in the item messages, in the order World.item_name tries them ("Armor_Adult_" +
   "HeavyBoot": "Armor_Adult_HeavyBoot_Name", "Iron Boots"). *>
const String[8] ITEM_LABEL_PREFIXES @local = { "Item_", "Obj_", "Weapon_", "TBox_", "Shop_", "Armor_", "Armor_Adult_", "Armor_Child_" };
<* the caption progressive_pickups gives its stand-in items (so a trap looking like one reads the same on a shelf) *>
const String PROGRESSIVE_STAND_IN_CAPTION @local = "Becomes the next one you don't have yet.";

<* One placed trap. *>
struct Trap
{
	usz location;
	<* "Item_Trap_<n>" *>
	String item;
	<* the item it looks like *>
	ItemId look;
	<* on a shop shelf (its item stays in the pouch) *>
	bool on_shelf;
}

<* The seed's traps, in location order. *>
struct Needs
{
	Trap[] traps;
}

<* The trap item at location `location`, or a null String when it holds no trap. *>
fn String Needs.actor_at(&self, usz location)
{
	foreach (trap : self.traps)
	{
		if (trap.location == location) return trap.item;
	}
	return {};
}

<* The item the trap at `location` looks like, or fill::NO_ITEM. *>
fn ItemId Needs.look_at(&self, usz location)
{
	foreach (trap : self.traps)
	{
		if (trap.location == location) return trap.look;
	}
	return fill::NO_ITEM;
}

<*
 The traps of `placed` (per location, the item patched there; fill::NO_ITEM for none), with their looks from the plan
 (fill Plan.choose_ice_trap_looks). Allocated with `allocator`.
*>
fn Needs needs_of(Allocator allocator, Plan* plan, ItemId[] placed)
{
	List{Trap} traps;
	traps.init(allocator);
	foreach (usz index, item : placed)
	{
		if (!plan.is_ice_trap(item)) continue;
		traps.push({
			.location = index,
			.item = string::format(allocator, "%s%d", TRAP_ITEM_PREFIX, traps.len() + 1),
			.look = plan.ice_trap_looks[index],
			.on_shelf = plan.location(index).kind == SHOP,
		});
	}
	return { .traps = traps.array_view() };
}

<*
 The actor that lends a trap the look of `look`: a progressive line's model (its stand-in's, progressive Chain), else
 the item's own event actor. And the item actor its pickups and shelves rest like. A null model when there is none.
*>
struct LookActors @local
{
	String model;
	String rests_like;
}

fn LookActors look_actors(Allocator allocator, World* game_world, Plan* plan, ItemId look) @local
{
	Chain* line = fill::progressive_chain_of(plan, look);
	if (line)
	{
		return { .model = line.ground_pickup_model, .rests_like = game_world.actor_for(allocator, line.tiers[0].key, EVENT) };
	}
	String actor = game_world.handed_out_actor_for_id(allocator, look, EVENT);
	return { .model = actor, .rests_like = actor };
}

<*
 Builds every trap of `needs`: its item (before any pickup or shelf is cloned from it), its saved flags, its texts,
 the freezing sensor, child Link's freeze, and the ActionGuide checks. Runs after progressive_pickups::build (both add
 to ActionGuide). Returns how many traps were made.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? build(World* game_world, PatchSet* patches, PickupCloner* cloner, Plan* plan, Needs needs, Progress* progress)
{
	if (needs.traps.len == 0) return 0;
	Allocator a = patches.allocator;
	foreach (trap : needs.traps)
	{
		if (trap.look == fill::NO_ITEM) return progress.fail(patchset::NOT_AS_EXPECTED, "the Ice Trap at %s has no look", plan.location(trap.location).name)~;
		LookActors actors = look_actors(a, game_world, plan, trap.look);
		if (actors.model.ptr == null)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "no item actor for an Ice Trap looking like %s", game_world.items.name(trap.look))~;
		}
		cloner.key_item(trap.item, actors.model)!;
		if (actors.rests_like.ptr != null) cloner.rest_like(trap.item, actors.rests_like);
	}
	add_flags(game_world, patches, needs.traps, progress)!;
	add_texts(game_world, patches, plan, needs.traps, progress)!;
	build_sensor(patches, cloner, progress)!;
	let_child_link_freeze(patches, cloner, progress)!;
	give_child_link_the_ice_shell(patches, cloner, progress)!;
	patchset::Latest original = patches.read(keyitems::ACTION_GUIDE_FLOW)!;
	char[] hooked = add_hook(a, original.data, needs.traps, progress)!;
	patches.emit_zs(keyitems::ACTION_GUIDE_FLOW, original, hooked)!;
	return needs.traps.len;
}

<*
 Each trap's IsGet flag (and its IsGet structure entry, so the game sets it when the trap is got) and its sprung flag.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_flags(World* game_world, PatchSet* patches, Trap[] traps, Progress* progress) @local
{
	Allocator a = patches.allocator;
	String rel = game_world.find(a, "GameData", "GameDataList")!;
	patchset::Latest original = patches.read(rel)!;
	GameDataPatcher save_data = gamedata::patcher_init(a, rel, original.data, original.dictionary, progress)!;
	foreach (trap : traps)
	{
		String got = got_flag_of(a, trap.item);
		if (!save_data.add_saved_bool(got, false, ISGET_TEMPLATE)!) return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", got)~;
		if (!save_data.add_is_get_member(trap.item)!) return progress.fail(patchset::NOT_AS_EXPECTED, "the IsGet structure already has %s", trap.item)~;
		String sprung = sprung_flag_of(a, trap.item);
		if (!save_data.add_saved_bool(sprung, false)!) return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", sprung)~;
	}
	save_data.finish(patches)!;
}

<* "IsGet.<trap>": set by the game when the trap is got (the Checklist's Track save reads it too). *>
fn String got_flag_of(Allocator allocator, String item) => string::format(allocator, "IsGet.%s", item);

<* "RandoTrapSprung.<trap>" *>
fn String sprung_flag_of(Allocator allocator, String item) => string::format(allocator, "%s%s", SPRUNG_PREFIX, item);

<*
 Each trap's texts in every language: its name and description are the look's own in that language, copied from the
 same archive (a shop shelf shows them, so a trap reads exactly like the real item); a progressive look gets what
 progressive_pickups gives the line's stand-in. Its get message and caption say it is an Ice Trap (English, Spanish or
 French, by the archive's language). A look the archive has no text for gets its English name for both.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_texts(World* game_world, PatchSet* patches, Plan* plan, Trap[] traps, Progress* progress) @local
{
	String[]? names = game_world.files.list_dir(patches.allocator, "Mals");
	if (catch failure = names)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return world::GAME_FILES~;
	}
	usz done = 0;
	foreach (archive_name : names)
	{
		if (!archive_name.ends_with(".sarc.zs")) continue;
		// one language at a time (textpatches::add_to_archives)
		DynamicArenaAllocator file_arena = patches.file_arena();
		defer file_arena.free();
		Allocator a = &file_arena;
		String rel = string::format(a, "Mals/%s", archive_name);
		patchset::Latest original = patches.read_into(a, rel)!;
		sarc::Entry entry;
		if (!sarc::find_file(a, original.data, ITEM_MESSAGES, &entry)!) continue;
		if (!msbt::is_utf8(entry.data))
		{
			progress.log("warning: %s Ice Traps text is not UTF-8; skipped for it", archive_name);
			continue;
		}
		msbt::Raw existing = msbt::raw(a, entry.data)!;
		msbt::NewText[] texts = trap_texts(a, game_world, plan, traps, &existing, trap_get_texts_for(archive_name));
		char[]? changed = msbt::add_texts(a, entry.data, texts);
		if (catch failure = changed)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s in %s is not as expected", ITEM_MESSAGES, archive_name)~;
		}
		sarc::NewFile[1] replaced = { { .name = ITEM_MESSAGES, .data = changed } };
		char[] archive = sarc::rebuild(a, original.data, &replaced, {})!;
		patches.emit_zs(rel, original, archive)!;
		done++;
	}
	if (done == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no message archive holds %s", ITEM_MESSAGES)~;
}

<* The texts of every trap for one language archive whose item messages are `existing`; each ends in the text
   terminator, as the game's own do (textpatches::terminate_texts). *>
fn msbt::NewText[] trap_texts(Allocator a, World* game_world, Plan* plan, Trap[] traps, msbt::Raw* existing, TrapGetTexts get_texts) @local
{
	List{msbt::NewText} plain;
	plain.init(a);
	List{msbt::NewText} copied;
	copied.init(a);
	foreach (trap : traps)
	{
		String name_label = string::format(a, "%s_Name", trap.item);
		String caption_label = string::format(a, "%s_Caption", trap.item);
		Chain* line = fill::progressive_chain_of(plan, trap.look);
		char[] look_name;
		char[] look_caption;
		if (!line)
		{
			if (try own = item_texts_in(a, game_world.items.name(trap.look), existing))
			{
				look_name = own.name;
				look_caption = own.caption;
			}
		}
		// the look's own texts, already terminated; otherwise plain texts terminated below
		if (look_name.len > 0 && look_caption.len > 0)
		{
			copied.push({ .label = name_label, .text = look_name });
			copied.push({ .label = caption_label, .text = look_caption });
		}
		else if (line)
		{
			plain.push({ .label = name_label, .text = line.display_name });
			plain.push({ .label = caption_label, .text = PROGRESSIVE_STAND_IN_CAPTION });
		}
		else
		{
			String english_name = game_world.item_name_by_id(a, trap.look);
			plain.push({ .label = name_label, .text = english_name });
			plain.push({ .label = caption_label, .text = english_name });
		}
		plain.push({ .label = string::format(a, "%s_GetMessage", trap.item), .text = get_texts.message });
		plain.push({ .label = string::format(a, "%s_GetCaption", trap.item), .text = get_texts.caption });
	}
	foreach (text : textpatches::terminate_texts(a, plain.array_view())) copied.push(text);
	return copied.array_view();
}

<* The label base of item `key` in item messages `existing` (the first of ITEM_LABEL_PREFIXES whose "_Name" text is
   there and not empty: "HeavyBoot" is "Armor_Adult_HeavyBoot"), or "" when it has none. A key with a region
   ("Dungeon_SmallKey@ForestTemple") is looked up without it. *>
fn String item_label_in(Allocator a, String key, msbt::Raw* existing)
{
	String item = key;
	if (try at = key.index_of_char('@')) item = key[:at];
	foreach (prefix : ITEM_LABEL_PREFIXES)
	{
		String base = string::format(a, "%s%s", prefix, item);
		char[]? text = existing.text(string::format(a, "%s_Name", base));
		// a text of just its terminator is empty
		if (try text) if (text.len > 1) return base;
	}
	return "";
}

// ------------------------------------------------------------------------------------------------- the sensor

const String SENSOR_ACTOR = "RandoIceTrapSensor";
const String SENSOR_TEMPLATE @local = "SongOfTheSunSensorActor";
const String TRAP_CHEST @local = "Obj_TBox_A_04";
<* an enemy attack sensor whose contacts hit the player (static parameters) *>
const String CONTACT_LENDER @local = "Enemy_BabyDodongo";
const String PLAYER_CONTACT @local = "Phive/ContactCollectionSensorParam/EnemyAttackReceipt.phive__ContactCollectionSensorParam.bgyml";
const String TEMPLATE_CONTACT @local = "Phive/ContactCollectionSensorParam/HitToCharacterAndObject.phive__ContactCollectionSensorParam.bgyml";
const String TEMPLATE_AI @local = "AI/ConditionSensorActor.root.ainb";
const String SENSOR_AI @local = "AI/RandoIceTrapSensor.root.ainb";
const String SENSOR_AI_INFO @local = "AI/AIInfo/RandoIceTrapSensor.engine__actor__AIInfo.bgyml";
const String TEMPLATE_AI_INFO @local = "AI/AIInfo/ConditionSensorActor.engine__actor__AIInfo.bgyml";
const String AFFILIATION @local = "?Component/AffiliationParam/ObjectCommon.game__component__AffiliationParam.bgyml";
const String DEATH @local = "?Component/DeathParam/Default.game__component__DeathParam.bgyml";
<* murmur3("Frozen"): the trap chest attack's damage element *>
const uint FROZEN_ELEMENT @local = 2817341698;
<* Around Link only (the Sun's Song's reaches 12 m around him, 10 m up and down). OotrR's measures. *>
const float SENSOR_RADIUS @local = 2.0f;
const float SENSOR_HALF_HEIGHT @local = 1.5f;
<* 30.0f: frames waited before the attack, and frames attacking *>
const uint SENSOR_WAIT_FRAMES_BITS @local = 0x41F0_0000;
const uint SENSOR_ATTACK_FRAMES_BITS @local = 0x41F0_0000;
<* the node entry's flag of the node a command starts at (byte 6 of the entry, 0.9.2 research: Volvagia's field) *>
const char NODE_FLAG_ROOT @local = 0x04;
const sz NODE_ENTRY_FLAGS_OFFSET @local = 6;

fn String sensor_path(Allocator allocator, String path) @local => path.treplace(SENSOR_TEMPLATE, SENSOR_ACTOR).copy(allocator);

<* Every string in `value` with the template's name replaced by the sensor's (the pack's files name each other). *>
fn void rename_strings(Allocator allocator, Value* value) @local
{
	switch (value.kind)
	{
		case STRING:
			if (value.string.contains(SENSOR_TEMPLATE)) value.string = sensor_path(allocator, value.string);
		case ARRAY:
			foreach (&item : value.array.items) rename_strings(allocator, item);
		case DICT:
			foreach (&entry : value.dict.entries)
			{
				if (entry.key.contains(SENSOR_TEMPLATE)) entry.key = sensor_path(allocator, entry.key);
				rename_strings(allocator, &entry.value);
			}
		default:
			break;
	}
}

<*
 The sensor's root AI: the condition sensor's (its only node, ExecuteSensorHitSetupAttack) with a sequence in front:
 wait, then attack for a while, then die (Volvagia's fire-breath field: Sequential, ExecuteGenericCounter,
 Simultaneous, OneShotDeathRequestDeath, with the game's own parameters). Refuses (bytes::INVALID_DATA) any other file.

 @return? bytes::INVALID_DATA
*>
fn char[]? sensor_ai(Allocator allocator, char[] template_ai)
{
	if (ainb::node_count(template_ai)! != 1 || ainb::node_type_name(template_ai, 0)! != "ExecuteSensorHitSetupAttack") return bytes::INVALID_DATA~;
	if (ainb::command_root_node(template_ai, "Root")! != 0) return bytes::INVALID_DATA~;
	ushort attack = 0;
	ushort wait = 1;
	ushort attack_time = 2;
	ushort attacking = 3;
	ushort death = 4;
	ushort sequence = 5;
	NewNode[5] nodes;
	nodes[0] = counter_node(allocator, SENSOR_WAIT_FRAMES_BITS, 0);
	nodes[1] = counter_node(allocator, SENSOR_ATTACK_FRAMES_BITS, 1);
	nodes[2] = kept_node(allocator, {
		.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
		.properties = { { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy", .value = 1 } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = attack_time, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = attack, .name = "" },
		},
		.guid = sensor_node_guid(2),

	});
	nodes[3] = kept_node(allocator, {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "OneShotDeathRequestDeath",
		.properties = { { .type = BOOL, .name = "ExecuteEveryFrame" } },
		.inputs = { { .type = INT, .name = "DeathReson", .flags = ainb::CONSTANT_INPUT_CHANGED, .value = 5 } },
		.guid = sensor_node_guid(3),

	});
	nodes[4] = kept_node(allocator, {
		.node_type = NODE_TYPE_SEQUENTIAL,
		.flags = NODE_FLAG_ROOT,
		.properties = {
			{ .type = INT, .name = "BusyPolicy" }, { .type = INT, .name = "NumLoop" },
			{ .type = INT, .name = "PlayPolicy" }, { .type = INT, .name = "ResultPolicy" },
			{ .type = BOOL, .name = "IsDelayJudge" }, { .type = BOOL, .name = "IsLoop" },
			{ .type = BOOL, .name = "IsUpdateNextInFrame" },
		},
		.plugs = {
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = wait, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = attacking, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = death, .name = "" },
		},
		.guid = sensor_node_guid(4),

	});
	char[] changed = ainb::append_nodes(allocator, template_ai, &nodes)!;
	ainb::set_command_root_node(changed, "Root", sequence)!;
	// the attack is no longer where the command starts
	sz attack_entry = ainb::node_entry_offset(changed, attack)!;
	changed[attack_entry + NODE_ENTRY_FLAGS_OFFSET] &= (char)~NODE_FLAG_ROOT;
	return changed;
}

<* An element node that runs its children one after another (Element_Sequential). *>
const ushort NODE_TYPE_SEQUENTIAL @local = 2;

<* ExecuteGenericCounter: busy for `frames_bits` (a float's bits) frames, then done (ResultOnFinish 2). *>
fn NewNode counter_node(Allocator allocator, uint frames_bits, char number) @local
{
	return kept_node(allocator, {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "ExecuteGenericCounter",
		.properties = {
			{ .type = INT, .name = "ResultBeforeFinish" },
			{ .type = INT, .name = "ResultOnFinish", .value = 2 },
			{ .type = FLOAT, .name = "BaseFrameTime", .value = frames_bits },
			{ .type = FLOAT, .name = "RandomTimeMax" },
		},
		.outputs = {
			{ .type = FLOAT, .name = "ElapsedFrameTime" },
			{ .type = FLOAT, .name = "PercentComplete" },
			{ .type = FLOAT, .name = "RemainingFrameTime" },
		},
		.guid = sensor_node_guid(number),
	});
}

<*
 `node` with its lists copied into `allocator`: a node's lists written as literals live only as long as the function
 that wrote them, and the nodes are read after it returns.
*>
fn NewNode kept_node(Allocator allocator, NewNode node) @local
{
	node.properties = alloc::clone_slice(allocator, node.properties);
	node.inputs = alloc::clone_slice(allocator, node.inputs);
	node.outputs = alloc::clone_slice(allocator, node.outputs);
	node.plugs = alloc::clone_slice(allocator, node.plugs);
	node.queries = alloc::clone_slice(allocator, node.queries);
	return node;
}

<* A fixed GUID for added node `number` (the game's tools give each node one; any unique value reads back). *>
fn char[16] sensor_node_guid(char number) @local
{
	char[16] guid = { 0x49, 0x43, 0x45, 0x54, 0x52, 0x41, 0x50, 0x00, 0x53, 0x45, 0x4E, 0x53, 0x4F, 0x52, 0x00, 0x00 };
	guid[15] = number;
	return guid;
}

<*
 The sensor's pack: the Sun's Song sensor's, with copies of its files under the sensor's name (the template's own
 stay unused, as key items keep theirs), the trap chest's attack, the player's contacts, a small cylinder, its own
 AI, an object's affiliation and a death, and no effects. Its RSDB rows are the template's without its effects
 (pickups finish), and its size-table entries the template files' (grown by what each grew).

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? build_sensor(PatchSet* patches, PickupCloner* cloner, Progress* progress) @local
{
	Allocator a = patches.allocator;
	patchset::Latest template_raw = patches.read(pickups::pack_of(a, SENSOR_TEMPLATE))!;
	PackFiles template_files = pickups::list_pack_files(a, template_raw.data)!;
	PackFiles chest_files = pickups::list_pack_files(a, patches.read(pickups::pack_of(a, TRAP_CHEST)).data)!;
	PackFiles lender_files = pickups::list_pack_files(a, patches.read(pickups::pack_of(a, CONTACT_LENDER)).data)!;

	List{sarc::NewFile} add;
	add.init(a);
	pickups::SizeEntryList sizes;
	sizes.init(a);
	foreach (entry : template_files.entries)
	{
		String path = (String)entry.name;
		if (!path.contains(SENSOR_TEMPLATE) || path.contains("/ELink/")) continue;
		String new_path = sensor_path(a, path);
		char[] data = entry.data;
		if (path.ends_with(".bgyml"))
		{
			Dict* document = byml::load_dict(a, data)!;
			Value root = byml::dict_value(document);
			rename_strings(a, &root);
			edit_sensor_file(a, new_path, document, chest_files, progress)!;
			data = byml::dump(a, &root, pickups::version_of(entry.data), false)!;
		}
		add.push({ .name = new_path, .data = data });
		sizes.push({ .path = new_path, .size = cloner.new_size(new_path, path, (long)data.len - (long)entry.data.len) });
	}
	// its own AI and AI info (the condition sensor's are shared with the Sun's and the Storms' sensors)
	char[]? template_ai = template_files.get(TEMPLATE_AI);
	if (catch template_ai) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", SENSOR_TEMPLATE, TEMPLATE_AI)~;
	char[]? new_ai = sensor_ai(a, template_ai);
	if (catch new_ai) return progress.fail(patchset::NOT_AS_EXPECTED, "%s's AI isn't as expected", SENSOR_TEMPLATE)~;
	add.push({ .name = SENSOR_AI, .data = new_ai });
	sizes.push({ .path = SENSOR_AI, .size = cloner.new_size(SENSOR_AI, TEMPLATE_AI, (long)new_ai.len - (long)template_ai.len) });
	char[]? template_info = template_files.get(TEMPLATE_AI_INFO);
	if (catch template_info) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", SENSOR_TEMPLATE, TEMPLATE_AI_INFO)~;
	Dict* info = byml::load_dict(a, template_info)!;
	if (!info.contains("RootAIRef")) return progress.fail(patchset::NOT_AS_EXPECTED, "%s's AI info isn't as expected", SENSOR_TEMPLATE)~;
	info.put("RootAIRef", byml::string_value(string::format(a, "Work/AI/Root/%s.root.ain", SENSOR_ACTOR)));
	Value info_root = byml::dict_value(info);
	char[] new_info = byml::dump(a, &info_root, pickups::version_of(template_info), false)!;
	add.push({ .name = SENSOR_AI_INFO, .data = new_info });
	sizes.push({ .path = SENSOR_AI_INFO, .size = cloner.new_size(SENSOR_AI_INFO, TEMPLATE_AI_INFO, (long)new_info.len - (long)template_info.len) });
	// the contacts of an enemy attack, which hit the player
	char[]? contact = lender_files.get(PLAYER_CONTACT);
	if (catch contact) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", CONTACT_LENDER, PLAYER_CONTACT)~;
	if (!template_files.has(PLAYER_CONTACT)) add.push({ .name = PLAYER_CONTACT, .data = contact });

	char[] data = pickups::rebuild_with(a, template_raw.data, {}, add.array_view())!;
	String pack = pickups::pack_of(a, SENSOR_ACTOR);
	patches.emit(pack, data, data, template_raw.dictionary, true)!;
	String pack_key = pickups::pack_key(a, SENSOR_ACTOR);
	sizes.push({ .path = pack_key, .size = cloner.new_size(pack_key, pickups::pack_key(a, SENSOR_TEMPLATE), (long)data.len - (long)template_raw.data.len) });
	cloner.set_sizes(sizes.array_view(), false);
	cloner.auto_rows.push({ .clone = SENSOR_ACTOR, .src = SENSOR_TEMPLATE, .without_effects = true });
}

<*
 The changes one renamed sensor file needs (`path`: its new name), on its loaded `document`.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn void? edit_sensor_file(Allocator a, String path, Dict* document, PackFiles chest_files, Progress* progress) @local
{
	if (path.starts_with("Actor/"))
	{
		// no Sun's Song light and sound, an object's attack (not Link's), its own AI, removed by its AI after the attack
		Dict*? components = document.get_dict("Components");
		if (catch components) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no components", path)~;
		if (!components.remove("ELinkRef")) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no effects to remove", path)~;
		components.put("AffiliationRef", byml::string_value(AFFILIATION));
		components.put("DeathRef", byml::string_value(DEATH));
		components.put("AIInfoRef", byml::string_value(string::format(a, "?%s", SENSOR_AI_INFO)));
	}
	else if (path.starts_with("GameBalance/AttackParam/"))
	{
		// the trap chest's attack (Frozen), in place of the Sun's Song's
		String chest_attack_path = string::format(a, "GameBalance/AttackParam/%s.game__gamebalance__AttackParam.bgyml", TRAP_CHEST);
		char[]? chest_attack = chest_files.get(chest_attack_path);
		if (catch chest_attack) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no attack", TRAP_CHEST)~;
		Dict* attack = byml::load_dict(a, chest_attack)!;
		if (!is_frozen_attack(attack)) return progress.fail(patchset::NOT_AS_EXPECTED, "%s's attack isn't the ice trap's", TRAP_CHEST)~;
		document.entries.clear();
		foreach (entry : attack.entries) document.put(entry.key, entry.value);
	}
	else if (path.starts_with("Phive/RigidBodySensorParam/"))
	{
		// hits the player as an enemy attack does (the Sun's Song's hits enemies)
		if ((document.get_string("EnableLayerHitMask") ?? "") != "HitToEnemy") return progress.fail(patchset::NOT_AS_EXPECTED, "%s isn't as expected", path)~;
		(void)document.remove("SubLayerSensor");
		document.put("EnableLayerHitMask", byml::string_value("HitToPlayer"));
		document.put("LayerSensor", byml::string_value("EnemyAttack"));
	}
	else if (path.starts_with("Phive/ControllerSetParam/"))
	{
		Array*? contacts = document.get_array("CColSensorNamePathAry");
		if (catch contacts) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no contacts", path)~;
		if (contacts.len() != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "%s isn't as expected", path)~;
		Dict*? contact = contacts.items[0].as_dict();
		if (catch contact) return progress.fail(patchset::NOT_AS_EXPECTED, "%s isn't as expected", path)~;
		String old_contact = work_path_of(a, TEMPLATE_CONTACT);
		if ((contact.get_string("FilePath") ?? "") != old_contact) return progress.fail(patchset::NOT_AS_EXPECTED, "%s's contacts aren't as expected", path)~;
		contact.put("FilePath", byml::string_value(work_path_of(a, PLAYER_CONTACT)));
	}
	else if (path.starts_with("Phive/ShapeParam/"))
	{
		Array*? cylinders = document.get_array("Cylinder");
		if (catch cylinders) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no cylinder", path)~;
		if (cylinders.len() != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "%s isn't as expected", path)~;
		Dict* cylinder = cylinders.items[0].as_dict()!;
		cylinder.put("Radius", byml::float_value(SENSOR_RADIUS));
		cylinder.ensure_dict("CenterA").put("Y", byml::float_value(SENSOR_HALF_HEIGHT));
		cylinder.ensure_dict("CenterB").put("Y", byml::float_value(-SENSOR_HALF_HEIGHT));
		Dict* calc = document.ensure_dict("AutoCalc");
		set_corner(calc.ensure_dict("Max"), SENSOR_RADIUS, SENSOR_HALF_HEIGHT);
		set_corner(calc.ensure_dict("Min"), -SENSOR_RADIUS, -SENSOR_HALF_HEIGHT);
	}
}

fn void set_corner(Dict* corner, float side, float height) @local
{
	corner.put("X", byml::float_value(side));
	corner.put("Y", byml::float_value(height));
	corner.put("Z", byml::float_value(side));
}

<* "Phive/X.bgyml" -> "Work/Phive/X.gyml" (how parameter files name each other). *>
fn String work_path_of(Allocator allocator, String path) @local
{
	return string::format(allocator, "Work/%s.gyml", path[:path.len - ".bgyml".len]);
}

<* One attack whose only damage element is Frozen. *>
fn bool is_frozen_attack(Dict* attack) @local
{
	Array*? params = attack.get_array("AttackParams");
	if (catch params) return false;
	if (params.len() != 1) return false;
	Dict*? first = params.items[0].as_dict();
	if (catch first) return false;
	Array*? elements = first.get_array("DamageElements");
	if (catch elements) return false;
	if (elements.len() != 1) return false;
	int128? element = elements.items[0].as_int();
	if (catch element) return false;
	return element == FROZEN_ELEMENT;
}

// ------------------------------------------------------------------------------------------------- child Link

const String CHILD_PACK @local = "Player_Child";
const String CHILD_CONDITION @local = "Component/ConditionParam/Player_Child.game__component__ConditionParam.bgyml";

<*
 Child Link can be frozen (the game: adult only). Nothing when he already can.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? let_child_link_freeze(PatchSet* patches, PickupCloner* cloner, Progress* progress) @local
{
	Allocator a = patches.allocator;
	String pack = pickups::pack_of(a, CHILD_PACK);
	patchset::Latest original = patches.read(pack)!;
	PackFiles files = pickups::list_pack_files(a, original.data)!;
	char[]? condition = files.get(CHILD_CONDITION);
	if (catch condition) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", CHILD_PACK, CHILD_CONDITION)~;
	Dict* document = byml::load_dict(a, condition)!;
	Value? frozen = document.get("IsEnableFrozen");
	if (catch frozen) return progress.fail(patchset::NOT_AS_EXPECTED, "%s isn't as expected", CHILD_CONDITION)~;
	if (frozen.is_truthy()) return;
	document.put("IsEnableFrozen", byml::bool_value(true));
	Value root = byml::dict_value(document);
	char[] new_condition = byml::dump(a, &root, pickups::version_of(condition), false)!;
	sarc::NewFile[1] replace = { { .name = CHILD_CONDITION, .data = new_condition } };
	char[] data = pickups::rebuild_with(a, original.data, &replace, {})!;
	patches.emit_zs(pack, original, data)!;
	// the pack's size-table entry covers it (a bool for a bool); grown only if the archive grew
	String pack_key = pickups::pack_key(a, CHILD_PACK);
	if (try size = cloner.restbl.get_size(pack_key))
	{
		if (data.len > original.data.len) cloner.restbl.set_size(pack_key, size + (uint)(data.len - original.data.len));
	}
}

<* the effect-link table the game loads, and its size-table entry *>
const String EFFECT_LINKS @local = "ELink2/elink2.Product.110.belnk.zs";
const String EFFECT_LINKS_KEY @local = "ELink2/elink2.Product.110.belnk";
<* the effect users of adult and child Link (their ELinkParam's UserName) *>
const String ADULT_EFFECTS @local = "Player_Adult";
const String CHILD_EFFECTS @local = "Player";
<* Child Link's frozen calls and the adult trees they get. The adult's Condition_Frozen is a grid over the equipped
   weapon and its kind, adult items only; child Link's match no cell, so he gets its whole-body branch (全身凍結), the
   one most adult items pick. The shell is adult-sized: the game has no child one (OotrR's choice). *>
const String[2] ADULT_FROZEN_SHELL @local = { "Condition_Frozen", "全身凍結" };
const String[1] ADULT_FROZEN_END @local = { "Condition_Frozen_End" };

<*
 Child Link frozen shows the ice shell and its shatter: his effect calls Condition_Frozen and Condition_Frozen_End play
 a blank effect in the game (he is never frozen there), so they get adult Link's trees (elink::graft_call). Without
 it a frozen child Link stands still with no ice (OotrR's in-game test, and ours). Left out with a warning when the
 table isn't as expected: the freeze itself still works.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES
*>
fn void? give_child_link_the_ice_shell(PatchSet* patches, PickupCloner* cloner, Progress* progress) @local
{
	Allocator a = patches.allocator;
	if (!patches.world.files.exists(EFFECT_LINKS))
	{
		progress.log("warning: Ice Traps: %s is not in the game; child Link freezes without the ice shell", EFFECT_LINKS);
		return;
	}
	patchset::Latest original = patches.read(EFFECT_LINKS)!;
	char[]? with_shell = elink::graft_call(a, original.data, ADULT_EFFECTS, CHILD_EFFECTS, ADULT_FROZEN_SHELL[0], &ADULT_FROZEN_SHELL);
	char[]? shelled = with_shell;
	if (try first = with_shell) shelled = elink::graft_call(a, first, ADULT_EFFECTS, CHILD_EFFECTS, ADULT_FROZEN_END[0], &ADULT_FROZEN_END);
	if (catch failure = shelled)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		progress.log("warning: Ice Traps: %s isn't laid out as expected (%s); child Link freezes without the ice shell", EFFECT_LINKS, failure);
		return;
	}
	patches.emit_zs(EFFECT_LINKS, original, shelled)!;
	if (try size = cloner.restbl.get_size(EFFECT_LINKS_KEY))
	{
		cloner.restbl.set_size(EFFECT_LINKS_KEY, size + (uint)(shelled.len - original.data.len));
	}
	progress.log("Ice Traps: child Link gets adult Link's ice shell (%d bytes of effect calls added)", shelled.len - original.data.len);
}

// ------------------------------------------------------------------------------------------------- the hook

<* The indices of the actions and queries the hook uses, added to the flow's actors where missing. *>
struct HookCalls @local
{
	ushort[2] is_bool;
	ushort[2] set_bool;
	ushort[2] owns;
	ushort[2] add_or_remove;
	ushort[2] create_sensor;
}

<* the ActionGuide entries the checks go in front of (every item get's end, every purchase's) and their suffixes *>
const String[2] HOOKED_ENTRIES @local = { "ActionGuide", "ActionGuideForShop" };
const String[2] HOOKED_SUFFIXES @local = { "", "_Shop" };
<* a GameData Bool switch takes case 0 when the flag is true; the pouch query case 0 when owned (progressive_pickups) *>
const uint CASE_YES @local = 0;
const uint CASE_NO @local = 1;

<*
 Puts every trap's check in front of each hooked ActionGuide entry (the module comment shows it). The changed flow,
 written with `allocator`.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? add_hook(Allocator allocator, char[] data, Trap[] traps, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, "ActionGuide", progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "ActionGuide", progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(ADDED_PREFIX)) return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide already has the Ice Trap checks")~;
	}
	// the actors are already in the flow with their parameters (a named actor without them crashed the game, OotrR):
	// only missing actions and queries are added
	HookCalls calls;
	calls.is_bool = flows::require_query(flowchart, allocator, "GameDataActor", "EventQueryIsGameDataBool", progress)!;
	calls.set_bool = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	calls.owns = flows::require_query(flowchart, allocator, "PouchSystemActor", "EventQueryIsExistInPouch", progress)!;
	calls.add_or_remove = flows::require_action(flowchart, allocator, "PouchSystemActor", "EventTriggerAddOrRemovePouchContent", progress)!;
	calls.create_sensor = flows::require_action(flowchart, allocator, "GameSystemActor", "EventTriggerRequestCreateConditionSensor", progress)!;
	foreach (entry_index, entry_name : HOOKED_ENTRIES)
	{
		EntryPoint*? entry = flowchart.entry_point(entry_name);
		if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide has no %s entry", entry_name)~;
		if (entry.main_event == evfl::NONE) return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide's %s entry is empty", entry_name)~;
		ushort following = entry.main_event;
		usz k = traps.len;
		while (k > 0)
		{
			k--;
			following = add_check(allocator, flowchart, calls, traps[k], HOOKED_SUFFIXES[entry_index], following);
		}
		// `entry` still points into the entry list: add_check only adds events
		entry.main_event = following;
	}
	return flows::write_back(allocator, &document, "ActionGuide (Ice Traps)", progress);
}

<* One trap's check in one entry (event names end in `suffix`), leading to `following` either way; its first event. *>
fn ushort add_check(Allocator allocator, Flowchart* flowchart, HookCalls calls, Trap trap, String suffix, ushort following) @local
{
	String stem = trap.item["Item_".len..];
	// the game's own create call (Dm_SY_Ocarina Event190: the Sun's Song's sensor)
	ushort freeze = flowchart.add_event(allocator, evfl::make_action(
		string::format(allocator, "%sFreeze_%s%s", ADDED_PREFIX, stem, suffix),
		calls.create_sensor, following, evfl::container_from(allocator, {
			{ "ActorName", evfl::string_param(SENSOR_ACTOR) },
		})));
	ushort before_freeze = freeze;
	if (!trap.on_shelf)
	{
		// out of the pouch when it is there (the game only removes what Link has), as the progressive ground items
		ushort remove = flowchart.add_event(allocator, evfl::make_action(
			string::format(allocator, "%sRemove_%s%s", ADDED_PREFIX, stem, suffix),
			calls.add_or_remove, freeze, evfl::container_from(allocator, {
				{ "Num", evfl::int_param(-1) },
				{ "IsSetMessageTargetActorName", evfl::bool_param(true) },
				{ "Actor", evfl::string_param(trap.item) },
			})));
		before_freeze = two_way_switch(allocator, flowchart, calls.owns, string::format(allocator, "%sHeld_%s%s", ADDED_PREFIX, stem, suffix),
			evfl::container_from(allocator, { { "Actor", evfl::string_param(trap.item) }, { "Num", evfl::int_param(1) } }),
			remove, freeze);
	}
	String sprung = sprung_flag_of(allocator, trap.item);
	ushort mark = flowchart.add_event(allocator, evfl::make_action(
		string::format(allocator, "%sSprung_%s%s", ADDED_PREFIX, stem, suffix),
		calls.set_bool, before_freeze, evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(sprung) },
			{ "Value", evfl::bool_param(true) },
			{ "Index", evfl::int_param(-1) },
		})));
	ushort done = two_way_switch(allocator, flowchart, calls.is_bool, string::format(allocator, "%sDone_%s%s", ADDED_PREFIX, stem, suffix),
		bool_flag_params(allocator, sprung), following, mark);
	return two_way_switch(allocator, flowchart, calls.is_bool, string::format(allocator, "%sGot_%s%s", ADDED_PREFIX, stem, suffix),
		bool_flag_params(allocator, got_flag_of(allocator, trap.item)), done, following);
}

fn evfl::Container* bool_flag_params(Allocator allocator, String flag) @local
{
	return evfl::container_from(allocator, { { "GameDataName", evfl::string_param(flag) }, { "Index", evfl::int_param(-1) } });
}

<* A switch on `query` with `params`: case 0 (true / owned) -> `when_yes`, case 1 -> `when_no`. *>
fn ushort two_way_switch(Allocator allocator, Flowchart* flowchart, ushort[2] query, String name, evfl::Container* params, ushort when_yes, ushort when_no) @local
{
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = CASE_YES, .event = when_yes });
	cases.push({ .value = CASE_NO, .event = when_no });
	return flowchart.add_event(allocator, {
		.name = name,
		.kind = SWITCH,
		.switch_event = { .actor = query[0], .query = query[1], .cases = cases, .params = params },
	});
}
