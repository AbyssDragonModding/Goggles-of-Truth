// An Ocarina handed over held up by Link (a Business Scrub sale, a character's gift) finishes the way the game's own
// Ocarina scene does. Translated from src/generator/ocarina_handover.zig (Zig reference 0.8.9).
//
// Why: a held-up hand-over names the Ocarina's display actor (pickups' chest display actor,
// "Item_Rando_Ocarina_<x>"), because the real Ocarina actor is equipment Link wears and crashed the game held up
// (issue #5). The game picks an item's tutorial and button setup by the actor it is handed
// (ActionGuide:ActionGuide {ActorName}), so with the display actor the Ocarina came without its tutorial, and the
// player couldn't use it (test report, OCARINA1). The game's own Fairy Ocarina scene (Dm_Kokiri_0155) adds
// Item_Ocarina_Fairy silently, and the Ocarina tutorial (ActionGuide:OpenActionGuideSceenForOcarina) plays on the
// first arrival in Hyrule Field after it (Dm_SY_BancChangeArrive), which Shuffle Ocarinas skips.
//
// So after hand-over G (which led to N; any call naming the display actor), only when the player now has the display
// actor (a scrub sale that was turned down hands nothing over):
//
//     own the display actor? (PouchSystemActor.EventQueryIsExistInPouch, case 0: owned)
//       yes -> remove the display actor (Num -1, as the game removes the Weird Egg or a Magic Bean)
//           -> add the real Ocarina silently (as Dm_Kokiri_0155 does)
//           -> ActionGuide:ActionGuide {ActorName = the real Ocarina} (what the hand-over runs for any item)
//           -> ActionGuide:OpenActionGuideSceenForOcarina (the Ocarina tutorial; shown once by the game)
//           -> N
//       no  -> N
//
// Removing first: whether the display actor's pouch entry is the real Ocarina (its ActorName) or one of its own, the
// player ends with the real Ocarina once.
//
// Memory: as in flows, nothing is freed piece by piece; pass the step's scratch allocator (or a file arena). The
// names in `Ocarina` are stored in the flow as given, so they must outlive the document.
module goggles::generator::ocarina_handover;
import goggles::formats::evfl, goggles::generator::flows, goggles::generator::patchset, goggles::core::progress;
import std::collections::list;

const String POUCH_ACTOR_NAME @local = "PouchSystemActor";
const String OWNS_QUERY @local = "EventQueryIsExistInPouch";
const String ADD_OR_REMOVE_ACTION @local = "EventTriggerAddOrRemovePouchContent";
<* the pouch query's "owned" case (dump: MiniGame_BombchuBowling Event76) *>
const uint CASE_OWNED @local = 0;
const uint CASE_NOT_OWNED @local = 1;
const String ACTION_GUIDE_FLOW @local = "ActionGuide";
const String ITEM_ACTION_GUIDE_ENTRY @local = "ActionGuide";
const String OCARINA_TUTORIAL_ENTRY = "OpenActionGuideSceenForOcarina";
<* the infix of the added events' names ("<G>_RandoOcarina<step>") *>
const String ADDED_INFIX @local = "_RandoOcarina";

<* An Ocarina's display actor and the real Ocarina it stands for. Zig: Ocarina. *>
struct Ocarina
{
	String display_actor;
	String real_actor;
}

alias OcarinaList = List{Ocarina};

<* A hand-over call found in a flow, and the Ocarina it names. *>
struct OcarinaHandOver @local
{
	ushort event;
	Ocarina ocarina;
}

<*
 The flow `data` with each held-up hand-over (a sub flow call) that names one of `ocarinas`' display actors followed
 by the swap for the real Ocarina and its tutorial; the bytes are allocated with `allocator`. Found by the actor
 named, not a file offset, so a progressive item's tier copies (progressive_flows) are found too. NOT_AS_EXPECTED
 (with a Progress failure message) when the flow has no such hand-over. Zig: finishHandOvers.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? finish_hand_overs(Allocator allocator, char[] data, Ocarina[] ocarinas, String rel, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, rel, progress)!;
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", rel)~;
	ensure_pouch_actor(flowchart, allocator, rel, progress)!;
	ushort[2] query = flows::require_query(flowchart, allocator, POUCH_ACTOR_NAME, OWNS_QUERY, progress)!;
	ushort[2] add_or_remove = flows::require_action(flowchart, allocator, POUCH_ACTOR_NAME, ADD_OR_REMOVE_ACTION, progress)!;

	// listed first: the swaps add events
	List{OcarinaHandOver} found;
	found.init(allocator);
	defer found.free();
	foreach (event_index, &event : flowchart.events)
	{
		if (event.kind != SUB_FLOW || event.name.contains(ADDED_INFIX)) continue;
		evfl::Container* params = event.sub_flow.params;
		if (params == null) continue;
		foreach (ocarina : ocarinas)
		{
			if (!names_actor(params, ocarina.display_actor)) continue;
			found.push({ .event = (ushort)event_index, .ocarina = ocarina });
			break;
		}
	}
	if (found.len() == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: no hand-over of an Ocarina's display actor", rel)~;

	evfl::EventIndexList added_calls;
	added_calls.init(allocator);
	defer added_calls.free();
	foreach (hand_over : found)
	{
		finish_one(allocator, flowchart, query, add_or_remove, hand_over.event, hand_over.ocarina, &added_calls)!;
	}
	// an entry point lists the sub flow calls it reaches (flows::list_reached_calls: a missing one hung the game)
	flows::list_reached_calls(allocator, flowchart, added_calls.array_view());
	return flows::write_back(allocator, &document, rel, progress);
}

<* True when one of the call's string parameters (not an argument) is `actor`. Zig: namesActor. *>
fn bool names_actor(evfl::Container* params, String actor) @local
{
	foreach (item : params.items)
	{
		if (item.value.kind == STRING && item.value.string == actor) return true;
	}
	return false;
}

<* Appends `ocarina` to `list` unless its display actor is already there; a list never initialized is initialized
   with `allocator`. Zig: appendOnce. *>
fn void append_once(Allocator allocator, OcarinaList* list, Ocarina ocarina)
{
	foreach (known : *list)
	{
		if (known.display_actor == ocarina.display_actor) return;
	}
	if (!list.is_initialized()) list.init(allocator);
	list.push(ocarina);
}

<* Adds PouchSystemActor when the flow has none, with the parameters of one of its system actors. Why copied: a named
   actor without them crashed the game (OotrR; faststart's give-at-start does the same). Zig: ensurePouchActor. *>
fn void? ensure_pouch_actor(Flowchart* flowchart, Allocator allocator, String rel, Progress* progress) @local
{
	flows::ensure_system_actor(flowchart, allocator, POUCH_ACTOR_NAME, rel, progress)!;
}

<* The parameters of a silent pouch change, as the game's own scenes write them (Dm_Kokiri_0155 Event68).
   Zig: pouchChange. *>
fn evfl::Container* pouch_change(Allocator allocator, String actor, int num) @local
{
	return evfl::container_from(allocator, {
		{ "Num", evfl::int_param(num) },
		{ "IsEquipDIrect", evfl::bool_param(false) },
		{ "IsSetMessageTargetActorName", evfl::bool_param(true) },
		{ "Actor", evfl::string_param(actor) },
		{ "IsGetEvent", evfl::bool_param(false) },
	});
}

<* "<original>_RandoOcarina<step>", allocated with `allocator`. Zig: addedName. *>
fn String added_name(Allocator allocator, String original, String step) @local
{
	return string::format(allocator, "%s%s%s", original, ADDED_INFIX, step);
}

<* Puts the swap for `ocarina` between hand-over `event_index` and what came after it. Zig: finishOne. *>
fn void? finish_one(Allocator allocator, Flowchart* flowchart, ushort[2] query, ushort[2] add_or_remove, ushort event_index,
	Ocarina ocarina, evfl::EventIndexList* added_calls) @local
{
	String original_name = flowchart.events[event_index].name;
	ushort* after_link = flowchart.events.get_ref(event_index).next_ref();
	// why no message: only sub flow calls get here, and they always have a next link (Zig returns the bare error too)
	if (after_link == null) return patchset::NOT_AS_EXPECTED~;
	ushort after = *after_link;
	ushort check = add_swap(allocator, flowchart, query, add_or_remove, original_name, ocarina, after, added_calls);
	// add_event may have moved the events: look the hand-over up again
	*flowchart.events.get_ref(event_index).next_ref() = check;
}

<*
 Adds the check, swap, add, item guide and tutorial for `ocarina` (see the top of this file), leading on to `after`,
 with names starting `name_prefix`. Returns the check's index; the two new sub flow calls go to `added_calls`.
 Zig: addSwap.
*>
fn ushort add_swap(Allocator allocator, Flowchart* flowchart, ushort[2] query, ushort[2] add_or_remove, String name_prefix,
	Ocarina ocarina, ushort after, evfl::EventIndexList* added_calls) @local
{
	// built from the end back, so each event knows the one after it
	ushort tutorial = flowchart.add_event(allocator, evfl::make_sub_flow(added_name(allocator, name_prefix, "Tutorial"),
		ACTION_GUIDE_FLOW, OCARINA_TUTORIAL_ENTRY, after, null));
	ushort item_guide = flowchart.add_event(allocator, evfl::make_sub_flow(added_name(allocator, name_prefix, "Guide"),
		ACTION_GUIDE_FLOW, ITEM_ACTION_GUIDE_ENTRY, tutorial,
		evfl::container_from(allocator, { { "ActorName", evfl::string_param(ocarina.real_actor) } })));
	added_calls.push(tutorial);
	added_calls.push(item_guide);
	ushort add_real = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, name_prefix, "Add"),
		add_or_remove, item_guide, pouch_change(allocator, ocarina.real_actor, 1)));
	ushort remove_display = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, name_prefix, "Swap"),
		add_or_remove, add_real, pouch_change(allocator, ocarina.display_actor, -1)));

	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = CASE_OWNED, .event = remove_display });
	cases.push({ .value = CASE_NOT_OWNED, .event = after });
	return flowchart.add_event(allocator, {
		.name = added_name(allocator, name_prefix, "Check"),
		.kind = SWITCH,
		.switch_event = {
			.actor = query[0],
			.query = query[1],
			.cases = cases,
			.params = evfl::container_from(allocator, {
				{ "Actor", evfl::string_param(ocarina.display_actor) },
				{ "Num", evfl::int_param(1) },
			}),
		},
	});
}

// ------------------------------------------------------------------------------------------------------ chests
// A chest hands its item over in the game's chest scenes (Dm_SY_Treasurebox for big chests, Dm_SY_TreasureboxSmall
// for small ones), not in a flow of its own. Both call ActionGuide:ActionGuide {ActorName = the chest's ContentName}
// once the item is added (dump: Dm_SY_Treasurebox Event13, Dm_SY_TreasureboxSmall Event31), so each Ocarina's check
// goes right after that call: after any chest, a player holding an Ocarina's display actor gets it swapped for the
// real one and sees the tutorial. Other chests only cost the checks.

<*
 The chest scene `data` with the checks of `ocarinas` after its item guide call(s); the bytes are allocated with
 `allocator`. NOT_AS_EXPECTED (with a Progress failure message) when the flow has no item guide call for the chest's
 item. Zig: finishChestOpenings.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? finish_chest_openings(Allocator allocator, char[] data, Ocarina[] ocarinas, String rel, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, rel, progress)!;
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", rel)~;
	ensure_pouch_actor(flowchart, allocator, rel, progress)!;
	ushort[2] query = flows::require_query(flowchart, allocator, POUCH_ACTOR_NAME, OWNS_QUERY, progress)!;
	ushort[2] add_or_remove = flows::require_action(flowchart, allocator, POUCH_ACTOR_NAME, ADD_OR_REMOVE_ACTION, progress)!;

	evfl::EventIndexList guide_calls;
	guide_calls.init(allocator);
	defer guide_calls.free();
	foreach (event_index, &event : flowchart.events)
	{
		if (event.kind != SUB_FLOW) continue;
		evfl::SubFlowEvent call = event.sub_flow;
		if (call.flowchart != ACTION_GUIDE_FLOW || call.entry_point != ITEM_ACTION_GUIDE_ENTRY) continue;
		if (call.params == null) continue;
		evfl::Param? named = call.params.get("ActorName");
		if (catch named) continue;
		if (named.kind != ARGUMENT || named.argument != CHEST_CONTENT_ARGUMENT) continue;
		guide_calls.push((ushort)event_index);
	}
	if (guide_calls.len() == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: no item guide call for the chest's item", rel)~;

	evfl::EventIndexList added_calls;
	added_calls.init(allocator);
	defer added_calls.free();
	foreach (guide_call : guide_calls)
	{
		ushort* after_link = flowchart.events.get_ref(guide_call).next_ref();
		// why no message: a sub flow call always has a next link (Zig returns the bare error too)
		if (after_link == null) return patchset::NOT_AS_EXPECTED~;
		ushort after = *after_link;
		// the last Ocarina's check first, so the first one's check comes first
		usz k = ocarinas.len;
		while (k > 0)
		{
			k--;
			String prefix = string::format(allocator, "%s_%s", flowchart.events[guide_call].name, ocarinas[k].real_actor);
			after = add_swap(allocator, flowchart, query, add_or_remove, prefix, ocarinas[k], after, &added_calls);
		}
		*flowchart.events.get_ref(guide_call).next_ref() = after;
	}
	flows::list_reached_calls(allocator, flowchart, added_calls.array_view());
	return flows::write_back(allocator, &document, rel, progress);
}

<* the chest scenes: big chests, small chests *>
const String[2] CHEST_FLOWS = { "Event/EventFlow/Dm_SY_Treasurebox.bfevfl.zs", "Event/EventFlow/Dm_SY_TreasureboxSmall.bfevfl.zs" };

<* the chest scenes' parameter naming the chest's item *>
const String CHEST_CONTENT_ARGUMENT @local = "ContentName";
