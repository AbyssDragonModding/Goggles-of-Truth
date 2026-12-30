// Progressive items lying in the world (freestanding spots, rupee spots, boss Heart Container spots and Gold
// Skulltula drops: fill::is_ground_spot) and on shop shelves. New here (not in OotrR or Clawshot). Translated from
// src/generator/progressive_pickups.zig (frozen Zig reference 0.8.9).
//
// A world pickup can't choose what it gives: the game's item get (Event/EventFlow/Dm_SY_Get, a resident event that
// the pickup itself plays) adds the pickup's own pouch item (PouchContentGuestPerformer.EventTriggerAddOwnToPouch),
// and nothing in it can tell one pickup from another. Chests choose through their AI (Drop__CheckActor), which a
// pickup has no part of. A shelf sells its own pouch item too (DisplayShop). What every item get does run at its end
// is ActionGuide:ActionGuide {ActorName} (Dm_SY_Get calls it after Default_Get, Dm_SY_Get_WithoutPlayer after its
// add), the hook keyitems already uses, and every purchase ActionGuide:ActionGuideForShop (DisplayShop, after the
// purchase's autosave). So the item is a stand-in that the hook turns into the next tier:
//
// - Ground and chests: each upgrade line with a copy on the ground or in a chest gets its own item, "Progressive
//   <line>" (progressive Chain.ground_pickup_item, "Item_Prog_<line>"), shared by all those copies. Its world pickup
//   is built like any other (pickups' world_actor: a rupee's body), with PlayGetEventManyTimes, so the second copy's
//   item get plays too; a chest drops the item itself (since 0.8.5: the game's conditional chest, which checked one
//   tier, gave the Fairy Ocarina again after one was bought). The hook clears its IsGet flag once applied, so the
//   next copy sets it again.
// - Shelves: each shelf selling a progressive item gets its own item, "Item_PS<n>_<line>" (Shelf). Why not the
//   line's: a bought shelf is hidden by its item's IsGet flag (patches), so that flag must stay set and be the
//   shelf's alone. The hook marks it applied in a saved flag of its own instead, "RandoProgApplied.<item>", as the
//   key rings are (keyitems).
//
// Each item is a new key item with the first tier's model (pickups' PickupCloner.key_item), a saved IsGet.<item>
// flag listed in the IsGet structure (the game sets it when the item reaches the pouch, gamedata's
// add_is_get_member) and its texts. Both ActionGuide entries first check every such item (an entry's own copy of the
// checks):
//
//       IsGet.<item>?                  (GameDataActor.EventQueryIsGameDataBool, case 0: true)
//         yes -> ground: IsGet.<item> = false | shelf: RandoProgApplied.<item>? yes -> next item; no -> set it
//             -> ground only: own <item>? (pouch query) -> yes: remove it (Num -1, as the game removes the Weird Egg);
//                a shelf's item stays, so the shop doesn't sell it again
//             -> the same pouch queries as the event flows (progressive_flows), highest tier down:
//                own tier n-1? -> give tier n ... else give tier 1
//             -> give = PouchSystemActor.EventTriggerAddOrRemovePouchContent {Actor=<tier>, Num=1} and
//                GetPouchContent:DisplayGetByActorName {ActorName=<tier>}: the game's own Fairy Ocarina scene does
//                exactly that (Dm_Kokiri_0155), and the chests show their item's window by it. Not a hand-over
//                call: that creates the item in Link's hands, which crashed with an Ocarina (issue #5)
//             -> an Ocarina: ActionGuide:OpenActionGuideSceenForOcarina, its tutorial (as ocarina_handover)
//             -> the next item's check
//         no  -> the next item's check
//       ... -> the entry's original first event
//
// The player sees "Progressive <line>" held up or bought, then the window of the tier it became. An item got where
// no item get runs is given at the next one. Every tier is exact whatever order the copies are found in, so the fill
// treats these spots like event hand-overs (fill::can_give_progressive). Not tested in-game yet.
//
// Every emitted file, log line and failure message is Zig's byte for byte (test/generator/progressive_pickups_test.c3).
// Memory: everything lives in the step's scratch memory (patches.allocator), never freed piece by piece.
module goggles::generator::progressive_pickups;
import goggles::formats::evfl, goggles::formats::msbt;
import goggles::game::world;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::generator::fill, goggles::generator::patchset, goggles::generator::pickups;
import goggles::generator::gamedata, goggles::generator::flows, goggles::generator::textpatches;
import goggles::generator::keyitems, goggles::generator::translations;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list;

<* An ActionGuide entry the checks go in front of, and the suffix of its events' names. *>
struct HookedEntry @local
{
	String name;
	String suffix;
}

<* The ActionGuide entries the checks go in front of: every item get's end, and every purchase's *>
const HookedEntry[2] HOOKED_ENTRIES @local = {
	{ .name = "ActionGuide", .suffix = "" },
	{ .name = "ActionGuideForShop", .suffix = "_Shop" },
};
const String OCARINA_TUTORIAL_ENTRY @local = "OpenActionGuideSceenForOcarina";
const String GIFT_WINDOW_FLOW @local = "GetPouchContent";
<* shows the item window of an item just added (Dm_Kokiri_0155, Dm_SY_Treasurebox) *>
const String GIFT_WINDOW_ENTRY @local = "DisplayGetByActorName";
const String POUCH_ACTOR_NAME @local = "PouchSystemActor";
const String OWNS_QUERY @local = "EventQueryIsExistInPouch";
const String ADD_OR_REMOVE_ACTION @local = "EventTriggerAddOrRemovePouchContent";
<* the pouch query's cases (dump: MiniGame_BombchuBowling Event76) *>
const uint CASE_OWNED @local = 0;
const uint CASE_NOT_OWNED @local = 1;
<* a GameData Bool switch takes case 0 when the flag is true (keyitems' bool_switch, the game's own flows) *>
const uint CASE_TRUE @local = 0;
const uint CASE_FALSE @local = 1;
<* the prefix of every event added here (keyitems' are "RandoKey") *>
const String ADDED_PREFIX @local = "RandoProg";
<* the saved flag that marks a shelf's item as applied ("RandoProgApplied.Item_PS1_Hookshot") *>
const String APPLIED_PREFIX @local = "RandoProgApplied.";
<* the IsGet flag every new item's own flag is shaped like (keyitems uses the same) *>
const String ISGET_TEMPLATE @local = "IsGet.Item_Medal_Forest";
const String ITEM_MESSAGES @local = "ActorMsg/PouchContent.msbt";
<* "Item_Prog_Hookshot" -> "Hookshot": a line's short name in the shelf items' names *>
const String GROUND_ITEM_PREFIX @local = "Item_Prog_";

<* One shop shelf selling a progressive item, and the item made for it. Zig: Shelf. *>
struct Shelf
{
	<* the shelf's location index *>
	usz location;
	Chain* line;
	<* "Item_PS<n>_<line>" (n counts the seed's progressive shelves from 1, in location order) *>
	String item;
}

<* What this seed needs: the lines with a copy on the ground, and the shelves selling one. Zig: Needs. *>
struct Needs
{
	<* the lines with a copy on the ground or in a chest, in progressive::chains order *>
	Chain*[] ground_lines;
	<* in location order *>
	Shelf[] shelves;
}

<* The item shelf location `location` sells for its progressive item, or a null String. Zig: shelfItemAt. *>
fn String Needs.shelf_item_at(&self, usz location)
{
	foreach (shelf : self.shelves)
	{
		if (shelf.location == location) return shelf.item;
	}
	return {};
}

<* Zig: count. *>
fn usz Needs.count(&self) => self.ground_lines.len + self.shelves.len;

<*
 The stand-in items this seed needs (`placed`: per location, the item placed there, fill::NO_ITEM for none).
 Allocated with `allocator`. Zig: needsOf.

 @return? patchset::NOT_AS_EXPECTED
*>
fn Needs? needs_of(Allocator allocator, World* game_world, ItemId[] placed)
{
	Chain[] seed_lines = game_world.progressive_lines();
	bool[progressive::chains.len] on_ground;
	List{Shelf} shelves;
	shelves.init(allocator);
	foreach (index, item : placed)
	{
		if (item == fill::NO_ITEM) continue;
		Chain* chain = game_world.chain_of_progressive_item(game_world.items.name(item));
		if (!chain) continue;
		Location* loc = &game_world.locations[(sz)index];
		// a chest gives the same stand-in as the ground (patches: the game's conditional chest gave the wrong tier)
		if (fill::is_ground_spot(loc) || loc.kind == CHEST)
		{
			foreach (line_index, &line : seed_lines)
			{
				if (line == chain) on_ground[line_index] = true;
			}
		}
		else if (loc.kind == SHOP)
		{
			String name = shelf_item_name(allocator, (usz)shelves.len() + 1, chain)!;
			shelves.push({ .location = (usz)index, .line = chain, .item = name });
		}
	}
	List{Chain*} lines;
	lines.init(allocator);
	foreach (line_index, &line : seed_lines)
	{
		if (on_ground[line_index]) lines.push(line);
	}
	return { .ground_lines = lines.array_view(), .shelves = shelves.array_view() };
}

<*
 "Item_PS<n>_<line>": kept within pickups::MAX_KEY_ITEM_NAME (a longer generated item crashed its item get).
 NOT_AS_EXPECTED, without a message (as Zig), when it would be longer. Zig: shelfItemName.

 @return? patchset::NOT_AS_EXPECTED
*>
fn String? shelf_item_name(Allocator allocator, usz n, Chain* line)
{
	String stem = line.ground_pickup_item[GROUND_ITEM_PREFIX.len..];
	String name = string::format(allocator, "Item_PS%d_%s", n, stem);
	if (name.len > pickups::MAX_KEY_ITEM_NAME) return patchset::NOT_AS_EXPECTED~;
	return name;
}

<* One stand-in item the hook checks. Zig: StandIn. *>
struct StandIn
{
	String item;
	Chain* line;
	<* a shelf's: applied once, by its own saved flag; a ground item's: its IsGet flag is cleared *>
	bool once;
	<* the item actor of each tier, lowest first *>
	String[] tier_actors;
}

<*
 Builds every stand-in item of `needs`: its pack and RSDB rows (through `cloner`, before any pickup or shelf is
 cloned from it), its saved flags, its texts and the ActionGuide checks that give the next tier. Runs after
 keyitems::build (both add to ActionGuide). Returns how many were made. Zig: build.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? build(World* game_world, PatchSet* patches, PickupCloner* cloner, Needs needs, Progress* progress)
{
	if (needs.count() == 0) return 0;
	Allocator a = patches.allocator;
	List{StandIn} stand_ins;
	stand_ins.init(a);
	foreach (line : needs.ground_lines)
	{
		stand_ins.push({ .item = line.ground_pickup_item, .line = line, .once = false,
			.tier_actors = tier_actors_of(a, game_world, line, progress)! });
	}
	foreach (shelf : needs.shelves)
	{
		stand_ins.push({ .item = shelf.item, .line = shelf.line, .once = true,
			.tier_actors = tier_actors_of(a, game_world, shelf.line, progress)! });
	}
	foreach (stand_in : stand_ins)
	{
		cloner.key_item(stand_in.item, stand_in.line.ground_pickup_model)!;
		// its pickup or shelf gets the same height, shelf scale and model box as the first tier's own pickup or
		// shelf: the item actor the old code built those from (the Fairy Ocarina's Item_ actor too, though the model
		// is lent by its Pouch_ actor)
		cloner.rest_like(stand_in.item, stand_in.tier_actors[0]);
	}
	add_flags(game_world, patches, stand_ins.array_view(), progress)!;
	add_texts(game_world, patches, stand_ins.array_view(), progress)!;
	patchset::Latest original = patches.read(keyitems::ACTION_GUIDE_FLOW)!;
	char[] hooked = add_hook(a, original.data, stand_ins.array_view(), progress)!;
	patches.emit_zs(keyitems::ACTION_GUIDE_FLOW, original, hooked)!;
	return (usz)stand_ins.len();
}

<* The real item actor of each tier (an Ocarina's Item_ actor too: it is added silently, never created in Link's
   hands). Zig: tierActorsOf.

 @return? patchset::NOT_AS_EXPECTED
*>
fn String[]? tier_actors_of(Allocator allocator, World* game_world, Chain* line, Progress* progress) @local
{
	String[] actors = alloc::new_array(allocator, String, line.tiers.len);
	foreach (tier_index, tier : line.tiers)
	{
		actors[tier_index] = game_world.actor_for(allocator, tier.key, ActorContext.EVENT);
		if (!actors[tier_index].ptr) return progress.fail(patchset::NOT_AS_EXPECTED, "no item actor for %s", tier.key)~;
	}
	return actors;
}

<*
 IsGet.<item> for every stand-in item (and its IsGet structure entry, so the game sets it on every get), and a
 shelf item's applied flag. Zig: addFlags.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_flags(World* game_world, PatchSet* patches, StandIn[] stand_ins, Progress* progress) @local
{
	Allocator a = patches.allocator;
	String rel = game_world.find(a, "GameData", "GameDataList")!;
	patchset::Latest original = patches.read(rel)!;
	GameDataPatcher save_data = gamedata::patcher_init(a, rel, original.data, original.dictionary, progress)!;
	foreach (stand_in : stand_ins)
	{
		String flag = is_get_flag_of(a, stand_in.item);
		if (!save_data.add_saved_bool(flag, false, ISGET_TEMPLATE)!)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", flag)~;
		}
		if (!save_data.add_is_get_member(stand_in.item)!)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the IsGet structure already has %s", stand_in.item)~;
		}
		if (stand_in.once)
		{
			String applied = applied_flag_of(a, stand_in.item);
			if (!save_data.add_saved_bool(applied, false)!)
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", applied)~;
			}
		}
	}
	save_data.finish(patches)!;
}

<* "IsGet.<item>". Zig: isGetFlagOf. *>
fn String is_get_flag_of(Allocator allocator, String item) @local => string::format(allocator, "IsGet.%s", item);

<* "RandoProgApplied.<item>". Zig: appliedFlagOf. *>
fn String applied_flag_of(Allocator allocator, String item) @local => string::format(allocator, "%s%s", APPLIED_PREFIX, item);

const Phrase STAND_IN_CAPTION @local = {
	"Becomes the next one you don't have yet.",
	"Se convierte en la siguiente mejora\nque aún no tienes.",
	"Devient la prochaine amélioration\nque vous n'avez pas encore." };
const Phrase STAND_IN_GET_MESSAGE @local = { "You got a %s!", "¡Has conseguido: %s!", "Vous avez obtenu : %s !" };
const Phrase STAND_IN_GET_CAPTION @local = {
	"It becomes the next one you don't have yet.",
	"Se convierte en la siguiente mejora\nque aún no tienes.",
	"Devient la prochaine amélioration\nque vous n'avez pas encore." };

<* The stand-ins' texts in one language (add_texts; the context is the StandIn[]). *>
fn msbt::NewText[]? stand_in_texts_in(Allocator a, LanguageText* language, void* context) @local
{
	StandIn[] stand_ins = *(StandIn[]*)context;
	List{msbt::NewText} texts;
	texts.init(a);
	foreach (stand_in : stand_ins)
	{
		String name = translations::progressive_name(stand_in.line, language.language);
		String[2][4] pairs = {
			{ "Name", name },
			{ "Caption", STAND_IN_CAPTION.in(language.language) },
			{ "GetMessage", string::format(a, STAND_IN_GET_MESSAGE.in(language.language), name) },
			// never empty: the get window shows every item's caption as a second box
			// (GetPouchContent:DefaultGetMessage), and with an empty one the game softlocked (test report, PROGFINAL1)
			{ "GetCaption", STAND_IN_GET_CAPTION.in(language.language) },
		};
		foreach (pair : pairs)
		{
			texts.push({ .label = string::format(a, "%s_%s", stand_in.item, pair[0]), .text = pair[1] });
		}
	}
	return texts.array_view();
}

<*
 The item's name, description and get message in every language (Spanish and French in theirs, English in the
 others). Without them the item window has no text and never closes (OotrR, keyitems' add_texts). Zig: addTexts.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? add_texts(World* game_world, PatchSet* patches, StandIn[] stand_ins, Progress* progress) @local
{
	usz done = textpatches::add_texts_in_each_language(game_world, patches, ITEM_MESSAGES, &stand_in_texts_in, &stand_ins,
		"progressive pickups", progress)!;
	if (done == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no message archive holds %s", ITEM_MESSAGES)~;
}

<* The indices of the actions and queries the hook uses, added to the flow's actors where missing. Zig: HookCalls. *>
struct HookCalls @local
{
	ushort[2] is_bool;
	ushort[2] set_bool;
	ushort[2] owns;
	ushort[2] add_or_remove;
	ushort[2] fade_in;
}

<*
 Puts the checks of every stand-in item in front of each hooked ActionGuide entry (the module comment shows them).
 The changed flow, written with `allocator`. Zig: addHook.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? add_hook(Allocator allocator, char[] data, StandIn[] stand_ins, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, "ActionGuide", progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "ActionGuide", progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(ADDED_PREFIX))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide already has the progressive pickup checks")~;
		}
	}
	if (!@ok(flowchart.entry_point(OCARINA_TUTORIAL_ENTRY)))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide has no %s entry", OCARINA_TUTORIAL_ENTRY)~;
	}
	// GameDataActor and PouchSystemActor are already in the flow with their parameters (a named actor without them
	// crashed the game, OotrR); only their missing actions and queries are added. The order these are asked for is
	// the order a missing one is added to its actor (it shows in the file).
	HookCalls calls;
	calls.is_bool = flows::require_query(flowchart, allocator, "GameDataActor", "EventQueryIsGameDataBool", progress)!;
	calls.set_bool = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	calls.owns = flows::require_query(flowchart, allocator, POUCH_ACTOR_NAME, OWNS_QUERY, progress)!;
	calls.add_or_remove = flows::require_action(flowchart, allocator, POUCH_ACTOR_NAME, ADD_OR_REMOVE_ACTION, progress)!;
	calls.fade_in = flows::require_action(flowchart, allocator, "UISystemActor", "EventEventFadeIn", progress)!;

	evfl::EventIndexList added_calls;
	added_calls.init(allocator);
	foreach (hooked : HOOKED_ENTRIES)
	{
		EntryPoint*? entry = flowchart.entry_point(hooked.name);
		if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide has no %s entry", hooked.name)~;
		if (entry.main_event == evfl::NONE)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide's %s entry is empty", hooked.name)~;
		}
		ushort following = entry.main_event;
		usz k = stand_ins.len;
		while (k > 0)
		{
			k--;
			following = add_check(allocator, flowchart, calls, stand_ins[k], hooked.suffix, following, &added_calls)!;
		}
		// `entry` still points into the entry list: add_check only adds events
		entry.main_event = following;
	}
	// an entry point lists the sub flow calls it reaches; a missing one hung the game (Clawshot round 13)
	flows::list_reached_calls(allocator, flowchart, added_calls.array_view());
	return flows::write_back(allocator, &document, "ActionGuide (progressive pickups)", progress);
}

<*
 One stand-in item's check in one entry (event names end in `suffix`), leading to `following` either way; returns
 its first event. NOT_AS_EXPECTED, without a message (as Zig), when the item's tier actors don't match its line.
 Zig: addCheck.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort? add_check(Allocator allocator, Flowchart* flowchart, HookCalls calls, StandIn stand_in, String suffix, ushort following, evfl::EventIndexList* added_calls) @local
{
	Tier[] tiers = stand_in.line.tiers;
	if (stand_in.tier_actors.len != tiers.len) return patchset::NOT_AS_EXPECTED~;
	String stem = stand_in.item["Item_".len..];
	bool is_ocarina = world::worn_equipment_base(tiers[0].key).ptr != null;

	// each tier's give: add silently, show its window, fade back in, an Ocarina's tutorial; then `following`
	ushort[] gives = alloc::new_array(allocator, ushort, tiers.len);
	for (usz tier_index = 0; tier_index < tiers.len; tier_index++)
	{
		usz tier_number = tier_index + 1;
		ushort after_window = following;
		if (is_ocarina)
		{
			after_window = flowchart.add_event(allocator, evfl::make_sub_flow(
				string::format(allocator, "%sTutorial_%s%d%s", ADDED_PREFIX, stem, tier_number, suffix),
				"ActionGuide", OCARINA_TUTORIAL_ENTRY, following, null));
			added_calls.push(after_window);
		}
		// Why the fade-in: the window of a few items fades the screen out, as their own get scene goes on after it
		// (GetPouchContent:OpenGetWindow_EarlyFadeOut, Event60 cases 9 and 10: the Golden Gauntlets). Bought in the
		// Bazaar the screen stayed black until the shop menu was left (test report, PROGFINAL1). The game's own fade-in
		// parameters (151 flows)
		after_window = flowchart.add_event(allocator, evfl::make_action(
			string::format(allocator, "%sFadeIn_%s%d%s", ADDED_PREFIX, stem, tier_number, suffix),
			calls.fade_in, after_window, evfl::container_from(allocator, {
				{ "IsWaitEnd", evfl::bool_param(true) },
				{ "Length", evfl::int_param(1) },
			})));
		ushort window = flowchart.add_event(allocator, evfl::make_sub_flow(
			string::format(allocator, "%sWindow_%s%d%s", ADDED_PREFIX, stem, tier_number, suffix),
			GIFT_WINDOW_FLOW, GIFT_WINDOW_ENTRY, after_window, evfl::container_from(allocator, {
				{ "ActorName", evfl::string_param(stand_in.tier_actors[tier_index]) },
			})));
		added_calls.push(window);
		// the parameters of the game's own silent add (Dm_Kokiri_0155 Event68)
		gives[tier_index] = flowchart.add_event(allocator, evfl::make_action(
			string::format(allocator, "%sGive_%s%d%s", ADDED_PREFIX, stem, tier_number, suffix),
			calls.add_or_remove, window, evfl::container_from(allocator, {
				{ "Num", evfl::int_param(1) },
				{ "IsSetMessageTargetActorName", evfl::bool_param(true) },
				{ "Actor", evfl::string_param(stand_in.tier_actors[tier_index]) },
			})));
	}

	// the tier checks, built from the bottom one up: own tier t -> give tier t + 1, else the check below
	ushort tier_choice = gives[0];
	for (usz tier_index = 1; tier_index < tiers.len; tier_index++)
	{
		Tier owned = tiers[tier_index - 1];
		String check_name = string::format(allocator, "%sOwns_%s%d%s", ADDED_PREFIX, stem, tier_index, suffix);
		// an item the generator made is asked by its saved flag (progressive Tier.owned_flag)
		if (owned.owned_flag.len > 0)
		{
			tier_choice = bool_switch(allocator, flowchart, calls.is_bool, check_name, owned.owned_flag, gives[tier_index], tier_choice);
		}
		else
		{
			tier_choice = pouch_switch(allocator, flowchart, calls.owns, check_name, owned.pouch_actor, gives[tier_index], tier_choice);
		}
	}

	// a ground item: the stand-in item out of the pouch when it is there (so a later copy is added again, and the
	// menu doesn't list it); asked first, as the game only removes what Link has.
	// A shelf's item stays in the pouch, as a key ring does: the shop sells nothing Link already has
	// (DisplayShop Event77, PouchSystemActor.EventQueryCanAddToPorchByGameData), and with its item taken out the
	// shelf could be bought again and again until the area was left (0.8.3 test report)
	ushort held = tier_choice;
	if (!stand_in.once)
	{
		ushort remove = flowchart.add_event(allocator, evfl::make_action(
			string::format(allocator, "%sRemove_%s%s", ADDED_PREFIX, stem, suffix),
			calls.add_or_remove, tier_choice, evfl::container_from(allocator, {
				{ "Num", evfl::int_param(-1) },
				{ "IsSetMessageTargetActorName", evfl::bool_param(true) },
				{ "Actor", evfl::string_param(stand_in.item) },
			})));
		held = pouch_switch(allocator, flowchart, calls.owns, string::format(allocator, "%sHeld_%s%s", ADDED_PREFIX, stem, suffix),
			stand_in.item, remove, tier_choice);
	}

	String got_flag = is_get_flag_of(allocator, stand_in.item);
	// a ground item: its IsGet cleared for the next copy. A shelf's: marked applied (its IsGet hides the shelf)
	String mark_flag = stand_in.once ? applied_flag_of(allocator, stand_in.item) : got_flag;
	ushort mark = flowchart.add_event(allocator, evfl::make_action(
		string::format(allocator, "%sMark_%s%s", ADDED_PREFIX, stem, suffix),
		calls.set_bool, held, evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(mark_flag) },
			{ "Value", evfl::bool_param(stand_in.once) },
			{ "Index", evfl::int_param(-1) },
		})));
	ushort apply = mark;
	if (stand_in.once)
	{
		apply = bool_switch(allocator, flowchart, calls.is_bool, string::format(allocator, "%sApplied_%s%s", ADDED_PREFIX, stem, suffix),
			mark_flag, following, mark);
	}
	return bool_switch(allocator, flowchart, calls.is_bool, string::format(allocator, "%sGot_%s%s", ADDED_PREFIX, stem, suffix),
		got_flag, apply, following);
}

<* A switch on the pouch query: owns `pouch_actor` -> `when_owned`, else `when_not`. Zig: pouchSwitch. *>
fn ushort pouch_switch(Allocator allocator, Flowchart* flowchart, ushort[2] query, String name, String pouch_actor, ushort when_owned, ushort when_not) @local
{
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = CASE_OWNED, .event = when_owned });
	cases.push({ .value = CASE_NOT_OWNED, .event = when_not });
	return flowchart.add_event(allocator, {
		.name = name,
		.kind = SWITCH,
		.switch_event = {
			.actor = query[0],
			.query = query[1],
			.cases = cases,
			.params = evfl::container_from(allocator, {
				{ "Actor", evfl::string_param(pouch_actor) },
				{ "Num", evfl::int_param(1) },
			}),
		},
	});
}

<* A switch on saved Bool `flag`: `when_true` (case 0) or `when_false` (case 1). Zig: boolSwitch. *>
fn ushort bool_switch(Allocator allocator, Flowchart* flowchart, ushort[2] query, String name, String flag, ushort when_true, ushort when_false) @local
{
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = CASE_TRUE, .event = when_true });
	cases.push({ .value = CASE_FALSE, .event = when_false });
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
