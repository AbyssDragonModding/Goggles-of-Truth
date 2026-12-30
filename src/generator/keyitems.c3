// Key rings and dungeon boss keys: dungeon keys that can be placed outside their dungeon. Translated from
// src/generator/keyitems.zig (frozen Zig reference 0.8.9), itself adapted from OotrR
// (https://github.com/Mozencaz/OotrR, src/oot_rando/patching/key_adapter.py; MIT License, Copyright (c) 2026
// Mozencaz). See THIRD_PARTY.md.
//
// The remake's small and boss keys are generic: picking one up credits it to the dungeon Link is standing in (native
// EventGetDungeonSmallKey and the like), so a key found elsewhere would count for the wrong dungeon. Each dungeon
// keeps its keys in the save entry DungeonInfo.<folder>: SmallKeyNum (keys held, what the locked doors use),
// SmallKeyTotalNum (keys found) and IsGetBossKey. So, as in OotrR:
//
// - a dungeon gets a key ring, `Item_KeyRing_<dungeon>` (every small key at once), and each temple a boss key item,
//   `Item_BossKey_<dungeon>`: new key items built on the Forest Medallion with the native key's model
//   (pickups' PickupCloner.key_item), placeable anywhere;
// - each gets a saved IsGet.<actor> flag, listed in the IsGet structure so the game sets it when the item reaches the
//   pouch, from a chest, a pickup or a gift (gamedata's add_is_get_member);
// - every item get ends in ActionGuide/ActionGuide, which now first checks each key item of the seed: a key ring got
//   and not applied yet adds its keys to SmallKeyNum and SmallKeyTotalNum once (saved flag RandoKeyRing.<dungeon>),
//   a boss key got sets IsGetBossKey. A key got another way is applied at the next item get.
//
// OotrR also gives each new item a cloned pickup event (AI) that writes its IsGet flag; that AI-graph edit isn't
// ported, the IsGet structure entry is what records the item. Not yet tested in-game (OotrR: not validated either).
//
// Maps & Compasses Anywhere (new here, not in OotrR) works the same way: the game's map and compass are generic too
// (Dm_SY_Treasurebox's EventGetDungeonMap / Compass credit the dungeon Link is in), so each map dungeon
// (logic::MAP_DUNGEONS) gets `Item_Map_<short>` and `Item_Compass_<short>` on the native map / compass model, and
// the hook sets DungeonInfo.<folder>.IsGetMap / IsGetCompass once its item is got (the flags Start With sets).
//
// Every emitted file, log line and failure message is Zig's byte for byte (test/generator/keyitems_test.c3).
// Memory: everything lives in the step's scratch memory (patches.allocator), never freed piece by piece.
module goggles::generator::keyitems;
import goggles::formats::evfl, goggles::formats::msbt;
import goggles::logic::logic;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::pickups, goggles::generator::gamedata;
import goggles::generator::flows, goggles::generator::textpatches, goggles::generator::translations;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list;

const String ACTION_GUIDE_FLOW = "Event/EventFlow/ActionGuide.bfevfl.zs";
const String ACTION_GUIDE_ENTRY @local = "ActionGuide";
<* the saved flag that marks a key ring as applied *>
const String APPLIED_PREFIX @local = "RandoKeyRing.";
const String SMALL_KEY_MODEL @local = "Item_Dungeon_SmallKey";
const String BOSS_KEY_MODEL @local = "Item_Dungeon_BossKey";
const String MAP_MODEL @local = "Item_Dungeon_Map";
const String COMPASS_MODEL @local = "Item_Dungeon_Compass";
<* the IsGet flag every new key item's own flag is shaped like *>
const String ISGET_TEMPLATE @local = "IsGet.Item_Medal_Forest";
const String ITEM_MESSAGES @local = "ActorMsg/PouchContent.msbt";
<* every new event of the hook starts with this (a flow that already has one was patched before) *>
const String HOOK_EVENT_PREFIX @local = "RandoKey";

enum KeyItemKind : char
{
	RING,
	BOSS_KEY,
	MAP,
	COMPASS,
}

<* A key item of the seed. Zig: KeyItem (its `keys` default 0: write `.keys` only for a ring). *>
struct KeyItem
{
	KeyItemKind kind;
	<* the dungeon's folder: its save entry is DungeonInfo.<folder> *>
	String folder;
	<* its English name ("Forest Temple") *>
	String name;
	<* a key ring: how many small keys it gives *>
	char keys;
	<* "Item_KeyRing_ForestTemple", "Item_Map_Forest" *>
	String actor;
}

<*
 The key items of this seed (Plan.options): one per dungeon with a key ring, one per temple whose boss key is an
 item, and with Maps & Compasses Anywhere a map and a compass per map dungeon. Allocated with `allocator`.
 Zig: active.
*>
fn KeyItem[] active(Allocator allocator, Options* options)
{
	List{KeyItem} out;
	out.init(allocator);
	foreach (usz index, dungeon : logic::KEY_DUNGEONS)
	{
		if (options.key_ring[index])
		{
			out.push({ .kind = RING, .folder = dungeon.folder, .name = dungeon.name, .keys = dungeon.keys,
				.actor = string::format(allocator, "Item_%s", dungeon.ring.key()) });
		}
		if (options.boss_key_item[index] && dungeon.has_boss_key)
		{
			out.push({ .kind = BOSS_KEY, .folder = dungeon.folder, .name = dungeon.name,
				.actor = string::format(allocator, "Item_%s", dungeon.boss_key.key()) });
		}
	}
	if (options.map_items)
	{
		foreach (usz index, dungeon : logic::MAP_DUNGEONS)
		{
			foreach (compass : (bool[2]){ false, true })
			{
				String key = logic::map_item_key(allocator, index, compass);
				out.push({ .kind = compass ? COMPASS : MAP, .folder = dungeon.folder, .name = dungeon.name,
					.actor = string::format(allocator, "Item_%s", key) });
			}
		}
	}
	return out.array_view();
}

<* The native item whose model a key item takes. Zig: modelOf. *>
fn String model_of(KeyItemKind kind) @local
{
	switch (kind)
	{
		case RING: return SMALL_KEY_MODEL;
		case BOSS_KEY: return BOSS_KEY_MODEL;
		case MAP: return MAP_MODEL;
		case COMPASS: return COMPASS_MODEL;
	}
}

const String[2] RING_FIELDS @local = { "SmallKeyNum", "SmallKeyTotalNum" };
const String[1] BOSS_KEY_FIELDS @local = { "IsGetBossKey" };
const String[1] MAP_FIELDS @local = { "IsGetMap" };
const String[1] COMPASS_FIELDS @local = { "IsGetCompass" };

<* The DungeonInfo fields a key item writes (the hook reads and writes them: they must be the game's own).
   Zig: savedFields. *>
fn String[] saved_fields(KeyItemKind kind) @local
{
	switch (kind)
	{
		case RING: return &RING_FIELDS;
		case BOSS_KEY: return &BOSS_KEY_FIELDS;
		case MAP: return &MAP_FIELDS;
		case COMPASS: return &COMPASS_FIELDS;
	}
}

<*
 Builds every key item of the seed: packs and RSDB rows (through `cloner`, before anything clones them into a pickup
 or a shelf), saved flags, get texts in every language and the ActionGuide hook. Returns how many. Zig: build.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? build(World* game_world, PatchSet* patches, PickupCloner* cloner, Options* options, Progress* progress)
{
	Allocator a = patches.allocator;
	KeyItem[] items = active(a, options);
	if (items.len == 0) return 0;
	foreach (item : items) cloner.key_item(item.actor, model_of(item.kind))!;
	add_flags(game_world, patches, items, progress)!;
	add_texts(game_world, patches, items, progress)!;
	patchset::Latest original = patches.read(ACTION_GUIDE_FLOW)!;
	char[] hooked = add_hook(a, original.data, items, progress)!;
	patches.emit_zs(ACTION_GUIDE_FLOW, original, hooked)!;
	return items.len;
}

<* "DungeonInfo.<folder>.<field>", allocated with `allocator`. Zig: dungeonData. *>
fn String dungeon_data(Allocator allocator, String folder, String field) @local
	=> string::format(allocator, "DungeonInfo.%s.%s", folder, field);

<*
 IsGet.<actor> for every key item (and its IsGet structure entry), RandoKeyRing.<dungeon> for every key ring.
 Zig: addFlags.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_flags(World* game_world, PatchSet* patches, KeyItem[] items, Progress* progress) @local
{
	Allocator a = patches.allocator;
	String rel = game_world.find(a, "GameData", "GameDataList")!;
	patchset::Latest original = patches.read(rel)!;
	GameDataPatcher save_data = gamedata::patcher_init(a, rel, original.data, original.dictionary, progress)!;
	foreach (item : items)
	{
		// the hook reads and writes these: they must be the game's own saved entries
		foreach (field : saved_fields(item.kind))
		{
			String name = dungeon_data(a, item.folder, field);
			if (!save_data.has_flag(name)) return progress.fail(patchset::NOT_AS_EXPECTED, "the save data has no %s", name)~;
		}
		String flag = string::format(a, "IsGet.%s", item.actor);
		if (!save_data.add_saved_bool(flag, false, ISGET_TEMPLATE)!)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", flag)~;
		}
		if (!save_data.add_is_get_member(item.actor)!)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the IsGet structure already has %s", item.actor)~;
		}
		if (item.kind == RING)
		{
			String applied = string::format(a, "%s%s", APPLIED_PREFIX, item.folder);
			if (!save_data.add_saved_bool(applied, false)!)
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", applied)~;
			}
		}
	}
	save_data.finish(patches)!;
}

<* A key item's four texts (Name, Caption, GetMessage, GetCaption), each with the dungeon's name for %s but the last. *>
struct KeyItemWording @local
{
	Phrase name;
	Phrase caption;
	Phrase get_message;
	Phrase get_caption;
}

<* By KeyItemKind: RING, BOSS_KEY, MAP, COMPASS. *>
const KeyItemWording[4] KEY_ITEM_WORDINGS @local = {
	{
		{ "Key Ring: %s", "Llavero: %s", "Trousseau : %s" },
		{ "Every small key of the %s.", "Todas las llaves pequeñas de esta mazmorra:\n%s.", "Toutes les petites clés de ce donjon :\n%s." },
		{ "You got the %s key ring!", "¡Has conseguido un llavero (%s)!", "Vous avez obtenu un trousseau de clés (%s) !" },
		{ "Its locked doors can now open.", "Ya puedes abrir sus puertas cerradas con llave.", "Ses portes verrouillées peuvent maintenant s'ouvrir." },
	},
	{
		{ "Boss Key: %s", "Gran llave: %s", "Grande clé : %s" },
		{ "The boss key of the %s.", "La gran llave de esta mazmorra:\n%s.", "La grande clé de ce donjon :\n%s." },
		{ "You got the %s boss key!", "¡Has conseguido una gran llave (%s)!", "Vous avez obtenu une grande clé (%s) !" },
		{ "It opens the boss door of this temple.", "Abre la puerta del jefe de este templo.", "Elle ouvre la porte du boss de ce temple." },
	},
	{
		{ "Map: %s", "Mapa: %s", "Carte : %s" },
		{ "The dungeon map of %s.", "El mapa de esta mazmorra:\n%s.", "La carte de ce donjon :\n%s." },
		{ "You got the %s map!", "¡Has conseguido un mapa (%s)!", "Vous avez obtenu une carte (%s) !" },
		{ "Its rooms now show on the pause map.", "Sus salas ya aparecen en el mapa\ndel menú de pausa.", "Ses salles apparaissent maintenant\nsur la carte du menu pause." },
	},
	{
		{ "Compass: %s", "Brújula: %s", "Boussole : %s" },
		{ "The compass of %s.", "La brújula de esta mazmorra:\n%s.", "La boussole de ce donjon :\n%s." },
		{ "You got the %s compass!", "¡Has conseguido una brújula (%s)!", "Vous avez obtenu une boussole (%s) !" },
		{ "Its chests and boss now show on the pause map.", "Sus cofres y su jefe ya aparecen\nen el mapa del menú de pausa.", "Ses coffres et son boss apparaissent\nsur la carte du menu pause." },
	},
};

<* What the key items' texts are made from (add_texts). *>
struct KeyItemTexts
{
	World* game_world;
	KeyItem[] items;
}

<* The key items' texts in one language: the dungeon is named as that language's archive names it (English: the
   item's own English name). *>
fn msbt::NewText[]? key_item_texts_in(Allocator a, LanguageText* language, void* context)
{
	KeyItemTexts* key_items = context;
	List{msbt::NewText} texts;
	texts.init(a);
	foreach (item : key_items.items)
	{
		String n = language.language == ENGLISH ? item.name : language.region_name(key_items.game_world, item.folder);
		KeyItemWording wording = KEY_ITEM_WORDINGS[item.kind.ordinal];
		String[2][4] pairs = {
			{ "Name", string::format(a, wording.name.in(language.language), n) },
			{ "Caption", string::format(a, wording.caption.in(language.language), n) },
			{ "GetMessage", string::format(a, wording.get_message.in(language.language), n) },
			{ "GetCaption", wording.get_caption.in(language.language) },
		};
		foreach (pair : pairs)
		{
			texts.push({ .label = string::format(a, "%s_%s", item.actor, pair[0]), .text = pair[1] });
		}
	}
	return texts.array_view();
}

<*
 The item's name, description and get message in every language (Spanish and French in theirs, English in the
 others). Without them the item window has no text and never closes (OotrR). Zig: addTexts.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_texts(World* game_world, PatchSet* patches, KeyItem[] items, Progress* progress) @local
{
	KeyItemTexts key_items = { .game_world = game_world, .items = items };
	usz done = textpatches::add_texts_in_each_language(game_world, patches, ITEM_MESSAGES, &key_item_texts_in, &key_items,
		"key items", progress)!;
	if (done == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no message archive holds %s", ITEM_MESSAGES)~;
}

<* The GameDataActor query and actions the hook uses. *>
struct HookActions @local
{
	ushort[2] is_bool;
	ushort[2] set_bool;
	ushort[2] add_int;
}

<*
 Puts the key checks in front of ActionGuide/ActionGuide, the end of every item get. Each item's checks lead to the
 next item's, the last to the entry's original first event. A Bool switch takes case 0 when the flag is true (as the
 game's own flows). The changed flow, written with `allocator`. OotrR: key_adapter.add_key_hook. Zig: addHook.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? add_hook(Allocator allocator, char[] data, KeyItem[] items, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, "ActionGuide", progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "ActionGuide", progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(HOOK_EVENT_PREFIX))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide already has the key checks")~;
		}
	}
	EntryPoint*? entry = flowchart.entry_point(ACTION_GUIDE_ENTRY);
	if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide has no %s entry", ACTION_GUIDE_ENTRY)~;
	if (entry.main_event == evfl::NONE)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide's %s entry is empty", ACTION_GUIDE_ENTRY)~;
	}
	// GameDataActor is already in the flow with its parameters (a named actor without them crashed the game, OotrR).
	// The order these are asked for is the order a missing one is added to the actor (it shows in the file).
	HookActions actions;
	actions.is_bool = flows::require_query(flowchart, allocator, "GameDataActor", "EventQueryIsGameDataBool", progress)!;
	actions.set_bool = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	actions.add_int = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerAddOrSubGameDataInt", progress)!;

	ushort following = entry.main_event;
	usz i = items.len;
	while (i > 0)
	{
		i--;
		KeyItem item = items[i];
		String stem = item.actor["Item_".len..];
		String got = string::format(allocator, "IsGet.%s", item.actor);
		if (item.kind == RING)
		{
			String applied = string::format(allocator, "%s%s", APPLIED_PREFIX, item.folder);
			ushort mark = flowchart.add_event(allocator, evfl::make_action(string::format(allocator, "RandoKeyApplied_%s", stem),
				actions.set_bool, following, evfl::container_from(allocator, {
					{ "GameDataName", evfl::string_param(applied) },
					{ "Value", evfl::bool_param(true) },
					{ "Index", evfl::int_param(-1) },
				})));
			// keys found too, as the native key get credits them: held keys alone didn't show in the dungeon (OotrR)
			ushort found = flowchart.add_event(allocator, evfl::make_action(string::format(allocator, "RandoKeyFound_%s", stem),
				actions.add_int, mark, evfl::container_from(allocator, {
					{ "GameDataName", evfl::string_param(dungeon_data(allocator, item.folder, "SmallKeyTotalNum")) },
					{ "Value", evfl::int_param(item.keys) },
					{ "Index", evfl::int_param(-1) },
				})));
			ushort give = flowchart.add_event(allocator, evfl::make_action(string::format(allocator, "RandoKeyGive_%s", stem),
				actions.add_int, found, evfl::container_from(allocator, {
					{ "GameDataName", evfl::string_param(dungeon_data(allocator, item.folder, "SmallKeyNum")) },
					{ "Value", evfl::int_param(item.keys) },
					{ "Index", evfl::int_param(-1) },
				})));
			ushort done = bool_switch(flowchart, allocator, string::format(allocator, "RandoKeyDone_%s", stem),
				actions.is_bool, applied, following, give);
			following = bool_switch(flowchart, allocator, string::format(allocator, "RandoKeyHeld_%s", stem),
				actions.is_bool, got, done, following);
		}
		else
		{
			// a boss key, map or compass: its one DungeonInfo Bool
			ushort give = flowchart.add_event(allocator, evfl::make_action(string::format(allocator, "RandoKeyGive_%s", stem),
				actions.set_bool, following, evfl::container_from(allocator, {
					{ "GameDataName", evfl::string_param(dungeon_data(allocator, item.folder, saved_fields(item.kind)[0])) },
					{ "Value", evfl::bool_param(true) },
					{ "Index", evfl::int_param(-1) },
				})));
			following = bool_switch(flowchart, allocator, string::format(allocator, "RandoKeyHeld_%s", stem),
				actions.is_bool, got, give, following);
		}
	}
	entry.main_event = following;
	return flows::write_back(allocator, &document, "ActionGuide", progress);
}

<* A switch on saved Bool `flag`: `when_true` (case 0) or `when_false` (case 1). Zig: boolSwitch. *>
fn ushort bool_switch(Flowchart* flowchart, Allocator allocator, String name, ushort[2] query, String flag, ushort when_true, ushort when_false) @local
{
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = 0, .event = when_true });
	cases.push({ .value = 1, .event = when_false });
	return flowchart.add_event(allocator, {
		.name = name,
		.kind = SWITCH,
		.switch_event = {
			.actor = query[0],
			.query = query[1],
			.cases = cases,
			.params = evfl::container_from(allocator, {
				{ "GameDataName", evfl::string_param(flag) },
				{ "Index", evfl::int_param(-1) },
			}),
		},
	});
}
