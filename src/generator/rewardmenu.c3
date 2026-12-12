// The medallions menu after a Spiritual Stone or a medallion handed over by an event check (a boss's sage scene,
// Rauru, a character's gift...). Translated from src/generator/rewardmenu.zig (Zig reference 0.8.9).
//
// The game itself opens it once, in the Deku Tree's Kokiri Emerald scene (Dm_Kokiri_0130:Event52,
// UISystemActor.EventOpenPerformanceImportantMenu). Wherever an event check now hands over a Stone or a medallion,
// the menu opens right after that hand-over's item window: the hand-over call
// (GetPouchContent<GetPouchContentByActorName> and the other calls of the game's hand-over flows, naming the item)
// leads to the menu, and the menu to what came after the call.
//
// Only event checks: a Stone or a medallion in a chest, on a shelf or on the ground goes through the game's shared
// hand-over (GetPouchContent), which can't tell a reward from the other key items, so no menu there (Shuffle
// Spiritual Stones/Medallions: Anywhere). The Deku Tree giving its own Kokiri Emerald keeps the game's menu. With
// Skip Cutscenes, the boss scenes whose check is given at once without the scene don't open it either.
//
// The menu's line is one fixed text for the whole game (textpatches' start reward text): with menus after rewards it
// says "Added to Key Items" (the item window before it names the item).
module goggles::generator::rewardmenu;
import goggles::formats::evfl, goggles::generator::flows, goggles::generator::patchset, goggles::core::progress;
import goggles::core::fs;

const String MENU_ACTOR @local = "UISystemActor";
const String MENU_ACTION @local = "EventOpenPerformanceImportantMenu";
const String MENU_EVENT_PREFIX = "Rando_RewardMenu";
<* the scene where the game opens the menu itself, and the reward it does it for *>
const String GAME_MENU_FLOW @local = "Dm_Kokiri_0130";
const String GAME_MENU_REWARD @local = "Item_Stone_Forest";
<* the hand-over flows whose call shows the item window for the actor it names (world's is_gift_sub_flow) *>
const String[3] HAND_OVER_FLOWS @local = { "GetPouchContent", "Dm_SY_GetInEvent", "Dm_SY_Get" };
const String HAND_OVER_ACTOR_PARAM @local = "ActorName";

<* One event check that hands over a reward: its flow files and the reward's event actor. Zig: RewardHandOver. *>
struct RewardHandOver
{
	String location;
	String[] rels;
	String actor;
}

<*
 Adds the menu after each hand-over of `hand_overs`, emitting each changed flow into `patches` (read from its latest
 version, so two checks in one flow both get theirs). Returns how many hand-overs got it; a check whose flow has no
 hand-over call naming its reward (a silent add) is listed in the log and keeps no menu. Faults: the reads' (a flow
 that isn't there) and NOT_AS_EXPECTED (with a Progress failure message) for a flow that can't be changed.
 Zig: addMenuAfterRewardHandOvers.
*>
fn usz? add_menu_after_reward_hand_overs(PatchSet* patches, RewardHandOver[] hand_overs, Progress* progress)
{
	Allocator allocator = patches.allocator;
	usz done = 0;
	foreach (hand_over : hand_overs)
	{
		bool found_for_check = false;
		foreach (rel : hand_over.rels)
		{
			String flow_name = flow_name_of(rel);
			if (flow_name == GAME_MENU_FLOW && hand_over.actor == GAME_MENU_REWARD)
			{
				found_for_check = true; // the game's own menu
				continue;
			}
			patchset::Latest original = patches.read(rel)!;
			evfl::Document document = flows::read_flow(allocator, original.data, flow_name, progress)!;
			Flowchart* flowchart = document.flowchart;
			if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", flow_name)~;
			usz added = add_menu_after_calls_naming(flowchart, allocator, hand_over.actor, rel, progress)!;
			if (added == 0) continue;
			found_for_check = true;
			done += added;
			char[] written = flows::write_back(allocator, &document, flow_name, progress)!;
			patches.emit_zs(rel, original, written)!;
		}
		if (!found_for_check)
		{
			progress.log("note: %s hands over %s without an item window; no medallions menu after it",
				hand_over.location, hand_over.actor);
		}
	}
	return done;
}

<* "Event/EventFlow/Dm_Awake_Fire_Get.bfevfl.zs" -> "Dm_Awake_Fire_Get" (a view into `rel`). Zig: flowNameOf. *>
fn String flow_name_of(String rel)
{
	String base = fs::basename(rel);
	sz? dot = base.index_of_char('.');
	if (catch dot) return base;
	return base[:dot];
}

<* Puts the menu after every hand-over call in `flowchart` that names `actor`. Returns how many.
   Zig: addMenuAfterCallsNaming. *>
fn usz? add_menu_after_calls_naming(Flowchart* flowchart, Allocator allocator, String actor, String rel, Progress* progress) @local
{
	evfl::EventIndexList calls;
	calls.init(allocator);
	defer calls.free();
	// a scene that adds the item and shows its window in two calls (the Deku Tree's, once npcrewards replaced its
	// display with GetPouchContent<DisplayGetByActorName>) gets the menu after the window only
	String[3] hand_over_flows = HAND_OVER_FLOWS;
	evfl::EventIndexList window_calls;
	window_calls.init(allocator);
	defer window_calls.free();
	foreach (event_index, &event : flowchart.events)
	{
		if (event.kind != SUB_FLOW) continue;
		evfl::SubFlowEvent call = event.sub_flow;
		if (!flows::contains(&hand_over_flows, call.flowchart)) continue;
		if (call.params == null) continue;
		String? named = call.params.get_string(HAND_OVER_ACTOR_PARAM);
		if (catch named) continue;
		if (named != actor) continue;
		calls.push((ushort)event_index);
		if (call.entry_point.starts_with("Display")) window_calls.push((ushort)event_index);
	}
	ushort[] chosen_calls = window_calls.len() > 0 ? window_calls.array_view() : calls.array_view();
	if (chosen_calls.len == 0) return 0;
	flows::ensure_system_actor(flowchart, allocator, MENU_ACTOR, rel, progress)!;
	ushort[2] menu_actor_action = flows::require_action(flowchart, allocator, MENU_ACTOR, MENU_ACTION, progress)!;
	foreach (k, call_index : chosen_calls)
	{
		ushort go_on = flowchart.events.get_ref(call_index).next() ?? evfl::NONE;
		String name = string::format(allocator, "%s%d", MENU_EVENT_PREFIX, k);
		ushort menu = flowchart.add_event(allocator, evfl::make_action(name, menu_actor_action, go_on,
			evfl::container_from(allocator, { { "IsWaitEnd", evfl::bool_param(true) } })));
		// add_event may move the events: the call is found again by its index
		*flowchart.events.get_ref(call_index).next_ref() = menu;
	}
	return chosen_calls.len;
}
