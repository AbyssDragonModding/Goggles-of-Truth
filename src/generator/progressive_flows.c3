// Progressive items in event flows: a character gift, minigame prize or Business Scrub sale hands out the next tier
// of its line that the player doesn't own yet (logic/progressive). Zig: src/generator/progressive_flows.zig.
//
// Each hand-over node G becomes a chain of the game's own pouch query, PouchSystemActor.EventQueryIsExistInPouch
// {Actor, Num=1} (case 0: owned, case 1: not owned; the Bombchu Bowling flow gives the Biggest Bomb Bag on case 0),
// asked from the highest tier down:
//
//     own tier 2? -> G with tier 3
//     own tier 1? -> G with tier 2
//     else        -> G with tier 1
//
// The first query takes G's place (same index), so every event and entry point that led to G now leads to the
// checks; G itself moves to a new index with its name, so later patches that look it up by name (the scrubs' sale
// lines) still find it, and its copies are named "<G>_RandoProgressive<tier>".
//
// A node that only shows the item window of an item handed over just before (world EventRef.shows_item_only) asks
// for the highest tier owned instead, which by then is the one just handed over.
//
// Memory: like flows, nothing is freed piece by piece. Pass the step's scratch allocator (or a file arena); the
// names and actors passed in are stored in the flow as they are and must outlive the document.
module goggles::generator::progressive_flows;
import goggles::formats::evfl, goggles::formats::evfl_view, goggles::logic::progressive;
import goggles::generator::flows, goggles::generator::patchset, goggles::core::progress;

const String POUCH_ACTOR_NAME @private = "PouchSystemActor";
const String OWNS_QUERY @private = "EventQueryIsExistInPouch";
// a tier asked by its saved flag (progressive Tier.owned_flag): the game's bool query, its cases as the pouch query's
// (0: true, 1: false; dump: Npc_Pierre_CallOcarina)
const String GAME_DATA_ACTOR_NAME @private = "GameDataActor";
const String FLAG_QUERY @private = "EventQueryIsGameDataBool";
// the pouch query's cases (dump: MiniGame_BombchuBowling Event76)
const uint CASE_OWNED @private = 0;
const uint CASE_NOT_OWNED @private = 1;
<* The suffix of a hand-over's copies, before the tier number (textpatches finds the scrubs' copies by it). *>
const String COPY_SUFFIX = "_RandoProgressive";
// the infix of the tier checks' names ("<G>_RandoOwns<tier>")
const String CHECK_INFIX @private = "_RandoOwns";

<* One hand-over to branch. Zig: HandOver. *>
struct HandOver
{
	<* the file offset of the node's item parameter (world EventRef.offset) *>
	usz item_offset;
	progressive::Chain* chain;
	<* the actor each tier is handed over as, lowest first (a held-up Ocarina's is its display actor) *>
	String[] tier_actors;
	bool shows_item_only;
}

<* True for one of the tier checks made here. Later flow edits that look for a hand-over (qol memoryGameAllRewards)
   find these in its place. Zig: isOwnsCheck. *>
fn bool is_owns_check(String event_name) => event_name.contains(CHECK_INFIX);

<* True for an event that is a copy of hand-over `original` made here. Zig: isCopyOf. *>
fn bool is_copy_of(String event_name, String original)
{
	if (!event_name.starts_with(original)) return false;
	return event_name[original.len..].starts_with(COPY_SUFFIX);
}

<*
 The flow `data` (with its item edits already made; `view` read from it) with each hand-over branched, written with
 `allocator`. Fails (NOT_AS_EXPECTED, message on `progress`) when the flow has no flowchart or no system actor to
 model PouchSystemActor on, when no event parameter sits at a hand-over's offset, or when a hand-over's tier actors
 don't match its line. Zig: branchHandOvers.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? branch_hand_overs(Allocator allocator, char[] data, evfl_view::View* view, HandOver[] hand_overs, String rel, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, rel, progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", rel)~;
	ushort[2] query = pouch_query(flowchart, allocator, rel, progress)!;

	evfl::EventIndexList branched;
	branched.init(allocator);
	defer branched.free();
	evfl::EventIndexList added_calls;
	added_calls.init(allocator);
	defer added_calls.free();
	foreach (hand_over : hand_overs)
	{
		FoundParameter? found = find_item_parameter(view, flowchart, hand_over.item_offset);
		if (catch found)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s: no hand-over at offset %d", rel, hand_over.item_offset)~;
		}
		// two edits of one node (a location listed twice) branch it once
		if (branched.contains(found.event)) continue;
		branched.push(found.event);
		ushort[2] flag_query = flag_query_for(flowchart, allocator, hand_over, rel, progress)!;
		branch_one(allocator, flowchart, query, flag_query, found, hand_over, &added_calls)!;
	}
	// an entry point lists the sub flow calls it reaches (flows::list_reached_calls: a missing one hung the game)
	flows::list_reached_calls(allocator, flowchart, added_calls.array_view());
	return flows::write_back(allocator, &document, rel, progress);
}

<*
 Branches one hand-over of a flowchart being edited (the reward scenes' item window, npcrewards): event
 `event_index`, whose parameter `parameter` names the item. `hand_over.item_offset` is not used. Zig: branchEvent.

 @return? patchset::NOT_AS_EXPECTED
*>
fn void? branch_event(Allocator allocator, evfl::Flowchart* flowchart, ushort event_index, String parameter, HandOver hand_over, String rel, Progress* progress)
{
	ushort[2] query = pouch_query(flowchart, allocator, rel, progress)!;
	ushort[2] flag_query = flag_query_for(flowchart, allocator, hand_over, rel, progress)!;
	evfl::EventIndexList added_calls;
	added_calls.init(allocator);
	defer added_calls.free();
	branch_one(allocator, flowchart, query, flag_query, { .event = event_index, .parameter = parameter }, hand_over, &added_calls)!;
	flows::list_reached_calls(allocator, flowchart, added_calls.array_view());
}

struct FoundParameter @private
{
	ushort event;
	String parameter;
}

<*
 The event and parameter name whose string value sits at `offset`, or NOT_FOUND. The view and the document read the
 same bytes, so the view's event index is the document's (the names are compared to be sure). Zig: findItemParameter
 (null when missing).

 @return? evfl::NOT_FOUND
*>
fn FoundParameter? find_item_parameter(evfl_view::View* view, evfl::Flowchart* flowchart, usz offset) @private
{
	foreach (view_flowchart : view.flowcharts)
	{
		if (view_flowchart.name != flowchart.name) continue;
		foreach (event : view_flowchart.events)
		{
			evfl_view::Params* params = event.params;
			if (params == null) continue;
			foreach (parameter_index, value_offset : params.offsets)
			{
				if (value_offset == evfl_view::NO_OFFSET || (usz)value_offset != offset) continue;
				if (event.index >= flowchart.events.len() || flowchart.events[event.index].name != event.name)
				{
					return evfl::NOT_FOUND~;
				}
				return { .event = (ushort)event.index, .parameter = params.names[parameter_index] };
			}
		}
	}
	return evfl::NOT_FOUND~;
}

<*
 (actor, query) of the pouch query, adding PouchSystemActor when the flow has none. Why its parameters are copied
 from another system actor: a named actor without them crashed the game (OotrR; faststart.giveAtStart does the
 same). Zig wrote out the template search flows::ensure_system_actor does (GameSystemActor, EventSystemActor,
 GameDataActor, then any "...SystemActor" without a secondary name: a scene's flow may only have UISystemActor,
 Dm_MelodyGet_Sun_03), with the same failure message, so it is reused here.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort[2]? pouch_query(evfl::Flowchart* flowchart, Allocator allocator, String rel, Progress* progress) @private
{
	flows::ensure_system_actor(flowchart, allocator, POUCH_ACTOR_NAME, rel, progress)!;
	return flows::require_query(flowchart, allocator, POUCH_ACTOR_NAME, OWNS_QUERY, progress);
}

<*
 The flag query (GameDataActor.EventQueryIsGameDataBool) when one of `hand_over`'s tiers is asked by its saved flag,
 added to the flow if missing; { 0, 0 } (unused) otherwise, so flows without such a tier stay as they were.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort[2]? flag_query_for(evfl::Flowchart* flowchart, Allocator allocator, HandOver hand_over, String rel, Progress* progress) @private
{
	foreach (tier : hand_over.chain.tiers)
	{
		if (tier.owned_flag.len == 0) continue;
		flows::ensure_system_actor(flowchart, allocator, GAME_DATA_ACTOR_NAME, rel, progress)!;
		return flows::require_query(flowchart, allocator, GAME_DATA_ACTOR_NAME, FLAG_QUERY, progress);
	}
	return { 0, 0 };
}

<*
 Branches event `found.event` for every tier of `hand_over.chain` (see the module comment). Sub flow calls added
 (the hand-over and its copies, when it is a call) are appended to `added_calls`. NOT_AS_EXPECTED, with no message,
 when the tier actors don't match the line or the event has no parameters (as Zig).

 @return? patchset::NOT_AS_EXPECTED
*>
fn void? branch_one(Allocator allocator, evfl::Flowchart* flowchart, ushort[2] query, ushort[2] flag_query, FoundParameter found, HandOver hand_over, evfl::EventIndexList* added_calls) @private
{
	progressive::Tier[] tiers = hand_over.chain.tiers;
	if (hand_over.tier_actors.len != tiers.len) return patchset::NOT_AS_EXPECTED~;
	// a copy: the list may move as events are added, and the check replaces this slot below
	evfl::Event original = flowchart.events[found.event];
	bool is_call = original.kind == SUB_FLOW;

	// the hand-over itself, moved: tier 1
	evfl::Event first_tier = original.clone(allocator);
	set_item(allocator, &first_tier, found.parameter, hand_over.tier_actors[0])!;
	ushort first_tier_index = flowchart.add_event(allocator, first_tier);
	if (is_call) added_calls.push(first_tier_index);

	// its copies for the other tiers
	ushort[] copies = alloc::new_array(allocator, ushort, tiers.len);
	defer alloc::free(allocator, copies);
	copies[0] = first_tier_index;
	for (usz tier = 1; tier < tiers.len; tier++)
	{
		evfl::Event copy = original.clone(allocator);
		copy.name = string::format(allocator, "%s%s%d", original.name, COPY_SUFFIX, tier + 1);
		set_item(allocator, &copy, found.parameter, hand_over.tier_actors[tier])!;
		copies[tier] = flowchart.add_event(allocator, copy);
		if (is_call) added_calls.push(copies[tier]);
	}

	// the checks, built from the bottom one up; the top one takes the hand-over's place
	ushort otherwise = first_tier_index;
	for (usz tier = 1; tier < tiers.len; tier++)
	{
		// a hand-over: own tier `tier` (1-based: tiers[tier - 1]) -> hand over tier + 1. An item window: own
		// tier + 1 -> show tier + 1
		progressive::Tier asked = hand_over.shows_item_only ? tiers[tier] : tiers[tier - 1];
		evfl::CaseList cases;
		cases.init(allocator);
		cases.push({ .value = CASE_OWNED, .event = copies[tier] });
		cases.push({ .value = CASE_NOT_OWNED, .event = otherwise });
		evfl::Event check = {
			.name = string::format(allocator, "%s%s%d", original.name, CHECK_INFIX, tier),
			.kind = SWITCH,
			.switch_event = {
				.actor = query[0],
				.query = query[1],
				.cases = cases,
				.params = evfl::container_from(allocator, {
					{ "Actor", evfl::string_param(asked.pouch_actor) },
					{ "Num", evfl::int_param(1) },
				}),
			},
		};
		// an item the generator made is asked by its saved flag (progressive Tier.owned_flag)
		if (asked.owned_flag.len > 0)
		{
			check.switch_event.actor = flag_query[0];
			check.switch_event.query = flag_query[1];
			check.switch_event.params = evfl::container_from(allocator, {
				{ "GameDataName", evfl::string_param(asked.owned_flag) },
				{ "Index", evfl::int_param(-1) },
			});
		}
		if (tier == tiers.len - 1)
		{
			flowchart.events[found.event] = check;
		}
		else
		{
			otherwise = flowchart.add_event(allocator, check);
		}
	}

	// an entry point that listed the call at its old index now lists its moved copy (the copies are added after)
	if (is_call)
	{
		foreach (&entry : flowchart.entry_points)
		{
			foreach (&listed : entry.sub_flow_events)
			{
				if (*listed == found.event) *listed = first_tier_index;
			}
		}
	}
}

<* Sets the item parameter of `event`; NOT_AS_EXPECTED (no message, as Zig) when it has no parameters.

   @return? patchset::NOT_AS_EXPECTED *>
fn void? set_item(Allocator allocator, evfl::Event* event, String parameter, String actor) @private
{
	evfl::Container* params = event.params();
	if (params == null) return patchset::NOT_AS_EXPECTED~;
	params.put(allocator, parameter, evfl::string_param(actor));
}
