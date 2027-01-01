// Cowsanity's event edits (0.9.2, written in C3: not in the Zig reference, OotrR or Clawshot). The first time Link plays
// Epona's Song to a cow holding a random item, the cow gives that item instead of milk; every later time it gives the
// milk, as the game's cows do.
//
// How a cow gives milk is in game/cow_spots. What the seed changes (the method chosen, and why):
// - each shuffled cow has a saved Bool of its own, Rando_CowGift_<its placement hash> (game/cow_spots), false in a new
//   save;
// - in flow Animal_Cow, each shuffled cow gets a copy of the part that plays the ocarina and gives the milk (Cow_GiveMilk,
//   or Cow_GiveMilk_gerudo for the Gerudo cows) as an entry point of its own, RandoCowMilk_<hash>. In that copy, right
//   before the milk (Cow_GiveMilk's EventTransition to the milk event, Cow_GiveMilk_gerudo's call of
//   PushToBottleMilk_LinkHouse0), a check of the cow's flag: set, the milk as before; not set, the flag is set and the
//   item handed over (Dm_SY_GetInEvent:GetInEvent_NotTurn_NotNpc, the game's own item get; the item is put in by the
//   event-item edits, as a character's gift is, so a progressive item, an Ocarina or a song is handed over the way a
//   gift hands it over), and the event goes on as after the milk;
// - each cow's Epona's Song event then calls its own copy: the Gerudo cows' own events (GiveMilk_GerudoValley and
//   GiveMilk_GerudoFortress, one cow each) and Link's house cow's (Animal_Cow_LinkHouse:GiveMilk_LinkHouse) call it
//   instead of the shared part. The plain cows (Animal_Cow) all share one actor and so one event, so each plain cow
//   holding an item becomes an actor of its own (pickups_cows: Animal_Cow_Rando_<hash>, made as the game made Link's
//   house cow), whose ReplaceEventParam starts an EventSetting row of its own (RandoCow_<hash>, a copy of
//   Animal_Cow_GiveMilk's playing entry RandoCow_<hash> of flow Animal_Cow: a copy of GiveMilk's call, for that actor,
//   of the cow's own RandoCowMilk_<hash>), with a GameAnalyzedEventInfo row copied from Animal_Cow_GiveMilk's; its
//   placement takes that actor.
// - the flows each cow's event now calls (the item get's) go into its GameAnalyzedEventInfo row, after the event-item
//   edits (finish_cowsanity_event_info).
//
// Why a copy per cow, not one shared check: a flow can't tell one cow from another (no query reads a placement's own
// save data, and every plain cow starts the same event), and a cow's flag must be named in its flow. Why the check
// right before the milk: the ocarina, the Epona's Song test and the cow's moo stay the game's; another song still does
// nothing; and the item needs no empty bottle.
//
// If flow Animal_Cow or the event tables aren't as described, nothing is changed (logged): the cows give milk and their
// items can't be had.
//
// Not tested in-game yet.
module goggles::generator::patches;
import goggles::formats::evfl, goggles::formats::evfl_view, goggles::formats::byml;
import goggles::core::progress, goggles::core::bytes;
import goggles::game::world, goggles::game::cow_spots;
import goggles::generator::patchset, goggles::generator::gamedata, goggles::generator::pickups;
import goggles::generator::flows;
import std::collections::list;

<* The item get a cow's item is handed over with (the game's own, used by nine of its gifts). *>
const String COW_GET_FLOW @local = "Dm_SY_GetInEvent";
const String COW_GET_ENTRY @local = "GetInEvent_NotTurn_NotNpc";
<* What a cow's hand-over names until the event-item edits put in its item. *>
const String COW_GIFT_PLACEHOLDER_ACTOR @local = "Item_Bottle_Milk";
<* The actor declaration a cow's own actor's is copied from (a cow flow Animal_Cow only names, as a call's argument). *>
const String COW_DECLARATION_TEMPLATE @local = "Animal_Cow_GerudoValley";
<* The cases of the game's Bool query (mailbox: dump Npc_Pierre_CallOcarina): 0 true, 1 false. *>
const uint COW_FLAG_SET @local = 0;
const uint COW_FLAG_NOT_SET @local = 1;

<* One shuffled cow: where its item goes and the names its edits use. *>
struct CowGift @private
{
	<* its location *>
	usz loc;
	<* its placement hash (its first stage reference's) *>
	ulong hash;
	CowActor* cow;
	<* its flag, Rando_CowGift_<hash> *>
	String flag;
	<* its copy of the milk part, RandoCowMilk_<hash> *>
	String milk_entry;
	<* the hand-over event's name in flow Animal_Cow *>
	String give_event;
	<* the EventSetting row of its Epona's Song event: its own (plain cows) or its kind's *>
	String event_row;
	<* a plain cow's own actor (a null String for the other kinds, and when it couldn't be made) *>
	String own_actor;
}

<* A cow's hand-over: the file offset of its item's parameter in the patched flow (for the event-item edits). *>
struct CowHandOver @private
{
	usz loc;
	String rel;
	sz offset;
}

<* What patch_cowsanity did: the cows changed and their hand-overs (both empty when nothing was changed). *>
struct CowsanityEdits @private
{
	List{CowGift} gifts;
	List{CowHandOver} hand_overs;
}

<*
 Makes each cow of `cow_locations` (Cowsanity's cows holding an item) give its item the first time Link plays Epona's
 Song to it (see the top of this file). The hand-overs it returns still name a placeholder: the caller puts each
 location's item in with the event-item edits. Nothing is changed when flow Animal_Cow or the event tables aren't as
 expected (logged). Allocated with `a` (the patch run's).

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn CowsanityEdits? patch_cowsanity(Allocator a, World* game_world, PatchSet* patches, PickupCloner* cloner,
	usz[] cow_locations, Progress* progress) @private
{
	CowsanityEdits edits;
	edits.gifts.init(a);
	edits.hand_overs.init(a);
	if (cow_locations.len == 0) return edits;
	Allocator s = patches.allocator;
	Location[] locs = game_world.locations.array_view();
	List{CowGift} gifts;
	gifts.init(a);
	bool any_link_house = false;
	foreach (index : cow_locations)
	{
		Location* loc = &locs[index];
		CowActor* cow = cow_spots::cow_actor_of(loc.stage_actor) ?? null;
		if (!cow || loc.stage_refs.len == 0)
		{
			progress.log("warning: Cowsanity: %s is not a cow the generator knows; it gives milk", loc.name);
			continue;
		}
		gifts.push(cow_gift(a, index, loc.stage_refs[0].hash, cow));
		if (cow.kind == LINK_HOUSE) any_link_house = true;
	}
	if (gifts.len() == 0) return edits;

	// the flows, in memory: a refusal here changes nothing
	Latest cow_original = patches.read(cow_spots::COW_FLOW_PATH)!;
	evfl::Document? cow_document = flows::read_flow(s, cow_original.data, cow_spots::COW_FLOW, progress);
	if (catch cow_document) return cowsanity_refused(edits, progress);
	evfl::Flowchart*? cow_flowchart = flows::expect_flowchart(&cow_document, cow_spots::COW_FLOW, progress);
	if (catch cow_flowchart) return cowsanity_refused(edits, progress);
	String link_house_rel = "Event/EventFlow/Animal_Cow_LinkHouse.bfevfl.zs";
	Latest link_house_original;
	evfl::Document link_house_document;
	if (any_link_house)
	{
		link_house_original = patches.read(link_house_rel)!;
		evfl::Document? read = flows::read_flow(s, link_house_original.data, "Animal_Cow_LinkHouse", progress);
		if (catch read) return cowsanity_refused(edits, progress);
		link_house_document = read;
		if (catch flows::expect_flowchart(&link_house_document, "Animal_Cow_LinkHouse", progress)) return cowsanity_refused(edits, progress);
	}
	foreach (&gift : gifts)
	{
		if (catch failure = add_cow_gift(s, cow_flowchart, link_house_document.flowchart, gift, progress))
		{
			if (failure != patchset::NOT_AS_EXPECTED) return failure~;
			return cowsanity_refused(edits, progress);
		}
	}
	flows::list_all_reached_calls(s, cow_flowchart);
	if (any_link_house) flows::list_all_reached_calls(s, link_house_document.flowchart);
	char[]? cow_written = flows::write_back(s, &cow_document, "Cowsanity", progress);
	if (catch cow_written) return cowsanity_refused(edits, progress);
	char[] link_house_written;
	if (any_link_house)
	{
		char[]? written = flows::write_back(s, &link_house_document, "Cowsanity", progress);
		if (catch written) return cowsanity_refused(edits, progress);
		link_house_written = written;
	}

	// the plain cows' own event rows, in memory
	CowTable settings = read_cow_table(s, game_world, patches, "EventSetting", progress)!;
	CowTable info = read_cow_table(s, game_world, patches, "GameAnalyzedEventInfo", progress)!;
	foreach (&gift : gifts)
	{
		if (gift.cow.kind != PLAIN) continue;
		if (!add_cow_event_row(s, &settings, gift.cow.event_row, gift.event_row, true)
			|| !add_cow_event_row(s, &info, gift.cow.event_row, gift.event_row, false))
		{
			progress.log("warning: Cowsanity: the event tables are not as expected (no row %s to copy, or %s is there); the cows give milk",
				gift.cow.event_row, gift.event_row);
			return edits;
		}
	}

	// the plain cows' own actors (a cow whose actor can't be made stays as it is: logged)
	foreach (&gift : gifts)
	{
		if (gift.cow.kind != PLAIN) continue;
		gift.own_actor = cloner.rando_cow_actor(gift.hash, gift.event_row)!;
	}

	// everything is written
	patches.emit_zs(cow_spots::COW_FLOW_PATH, cow_original, cow_written)!;
	if (any_link_house) patches.emit_zs(link_house_rel, link_house_original, link_house_written)!;
	write_cow_table(s, patches, &settings)!;
	write_cow_table(s, patches, &info)!;
	give_plain_cows_their_actors(s, patches, locs, gifts.array_view(), progress)!;
	add_cow_gift_flags(s, game_world, patches, gifts.array_view(), progress)!;

	// the hand-overs' item parameters in the written flow
	evfl_view::View view;
	if (catch view.init(s, cow_written)) return progress.fail(patchset::NOT_AS_EXPECTED, "Cowsanity: the patched %s doesn't read back", cow_spots::COW_FLOW)~;
	defer view.free();
	foreach (gift : gifts)
	{
		if (gift.cow.kind == PLAIN && gift.own_actor.ptr == null) continue;
		sz? offset = cow_give_offset(&view, gift.give_event);
		if (catch offset) return progress.fail(patchset::NOT_AS_EXPECTED, "Cowsanity: %s has no %s", cow_spots::COW_FLOW, gift.give_event)~;
		edits.hand_overs.push({ .loc = gift.loc, .rel = cow_spots::COW_FLOW_PATH, .offset = offset });
		edits.gifts.push(gift);
	}
	return edits;
}

<* Cow `cow` placed as `hash` (location `loc`): the names its edits use (see CowGift). *>
fn CowGift cow_gift(Allocator a, usz loc, ulong hash, CowActor* cow) @local
{
	return {
		.loc = loc,
		.hash = hash,
		.cow = cow,
		.flag = cow_spots::cow_gift_flag(a, hash),
		.milk_entry = string::format(a, "RandoCowMilk_%d", hash),
		.give_event = string::format(a, "RandoCowGive_%d", hash),
		.event_row = cow.kind == PLAIN ? string::format(a, "RandoCow_%d", hash) : cow.event_row,
	};
}

<*
 The flow edits of the cow of actor `cow_actor` placed as `hash` (see add_cow_gift), on flowcharts Animal_Cow
 (`cow_flow`) and Animal_Cow_LinkHouse (`link_house_flow`, used only for Link's house cow; may be null otherwise). For
 the tests: patch_cowsanity makes them with the rest.

 @return? cow_spots::NOT_A_COW, patchset::NOT_AS_EXPECTED
*>
fn void? add_cow_gift_to_flows(Allocator s, evfl::Flowchart* cow_flow, evfl::Flowchart* link_house_flow, String cow_actor,
	ulong hash, Progress* progress)
{
	CowActor* cow = cow_spots::cow_actor_of(cow_actor)!;
	CowGift gift = cow_gift(s, 0, hash, cow);
	add_cow_gift(s, cow_flow, link_house_flow, &gift, progress)!;
}

<* Logs that flow Animal_Cow isn't as expected (the Progress's message says how) and returns `edits` unchanged. *>
fn CowsanityEdits cowsanity_refused(CowsanityEdits edits, Progress* progress) @local
{
	progress.log("warning: Cowsanity: %s; the cows give milk", progress.failure_message());
	return edits;
}

<* The offset of the item parameter (ActorName) of hand-over event `give_event` in the view's flow. *>
fn sz? cow_give_offset(evfl_view::View* view, String give_event) @local
{
	foreach (flowchart : view.flowcharts)
	{
		foreach (event : flowchart.events)
		{
			if (event.name != give_event || !event.params) continue;
			return event.params.string_offset("ActorName");
		}
	}
	return evfl::NOT_FOUND~;
}

<*
 Cow `gift`'s edits of flow Animal_Cow (`flowchart`) and, for Link's house cow, of flow Animal_Cow_LinkHouse
 (`link_house`): its copy of the milk part with its flag check and hand-over, and its event calling it (see the top of
 this file). NOT_AS_EXPECTED (with a message) when the flows aren't laid out as described.

 @return? patchset::NOT_AS_EXPECTED
*>
fn void? add_cow_gift(Allocator s, evfl::Flowchart* flowchart, evfl::Flowchart* link_house, CowGift* gift, Progress* progress) @local
{
	CowActor* cow = gift.cow;
	evfl::EntryPoint*? milk = flowchart.entry_point(cow.milk_entry);
	if (catch milk) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", cow_spots::COW_FLOW, cow.milk_entry)~;
	if (@ok(flowchart.entry_point(gift.milk_entry))) return progress.fail(patchset::NOT_AS_EXPECTED, "%s already has %s", cow_spots::COW_FLOW, gift.milk_entry)~;
	ushort[2] is_bool = flows::require_query(flowchart, s, "GameDataActor", "EventQueryIsGameDataBool", progress)!;
	ushort[2] set_bool = flows::require_action(flowchart, s, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;

	// the cow's copy of the milk part
	ushort[] copies = clone_reached_events(s, flowchart, milk.main_event, gift.hash);
	ushort milk_step = find_cow_milk_step(flowchart, copies, cow.kind, progress)!;
	ushort after_milk = *flowchart.events.get_ref(milk_step).next_ref();
	evfl::EntryPoint own_milk = evfl::new_entry_point(gift.milk_entry);
	own_milk.main_event = copies[milk.main_event];
	// the milk part's arguments (EventName, Cow, Actor) are the copy's too; so are the actors bound to them (the cow
	// the call names is Npc_EventStarter[Cow_GiveMilk(Actor)]), each copied for the copy's entry point
	own_milk.variables.init(s);
	foreach (variable : milk.variables) own_milk.variables.push(variable);
	copy_argument_actors(s, flowchart, cow_entry_index(flowchart, cow.milk_entry), (ushort)flowchart.entry_points.len(), copies);

	// before the milk: the cow's flag; not set, the flag set and the item handed over, then on as after the milk
	ushort give = flowchart.add_event(s, evfl::make_sub_flow(gift.give_event, COW_GET_FLOW, COW_GET_ENTRY, after_milk,
		evfl::container_from(s, {
			{ "ActorName", evfl::string_param(COW_GIFT_PLACEHOLDER_ACTOR) },
			{ "IsNpcEventStarter", evfl::bool_param(false) },
		})));
	ushort mark = flowchart.add_event(s, evfl::make_action(string::format(s, "RandoCowMark_%d", gift.hash), set_bool, give,
		evfl::container_from(s, {
			{ "GameDataName", evfl::string_param(gift.flag) },
			{ "Index", evfl::int_param(-1) },
			{ "Value", evfl::bool_param(true) },
		})));
	evfl::CaseList cases;
	cases.init(s);
	cases.push({ .value = COW_FLAG_SET, .event = milk_step });
	cases.push({ .value = COW_FLAG_NOT_SET, .event = mark });
	ushort check = flowchart.add_event(s, {
		.name = string::format(s, "RandoCowCheck_%d", gift.hash),
		.kind = SWITCH,
		.switch_event = {
			.actor = is_bool[0],
			.query = is_bool[1],
			.cases = cases,
			.params = evfl::container_from(s, {
				{ "GameDataName", evfl::string_param(gift.flag) },
				{ "Index", evfl::int_param(-1) },
			}),
		},
	});
	// every event of the copy that led to the milk leads to the check
	foreach (copy : copies)
	{
		if (copy == evfl::NONE) continue;
		redirect_event(flowchart.events.get_ref(copy), milk_step, check);
	}
	if (own_milk.main_event == milk_step) own_milk.main_event = check;
	flowchart.entry_points.push(own_milk);

	// the cow's Epona's Song event calls its copy
	switch (cow.kind)
	{
		case PLAIN:
			add_plain_cow_event(s, flowchart, gift, progress)!;
		case LINK_HOUSE:
			if (!link_house) return progress.fail(patchset::NOT_AS_EXPECTED, "Animal_Cow_LinkHouse is not read")~;
			retarget_cow_milk_call(s, link_house, cow, cow_spots::COW_FLOW, gift.milk_entry, progress)!;
		case GERUDO:
			retarget_cow_milk_call(s, flowchart, cow, "", gift.milk_entry, progress)!;
	}
}

<*
 Copies every event reachable from `start` (sub-flow calls not followed), each copy's links pointing at the copies.
 Returns, for each event index of the flow before the copy, its copy's index (NONE for the events not copied).
*>
fn ushort[] clone_reached_events(Allocator s, evfl::Flowchart* flowchart, ushort start, ulong hash) @local
{
	sz count = flowchart.events.len();
	bool[] reached = flowchart.reach(s, start);
	ushort[] copies = alloc::new_array(s, ushort, count);
	foreach (&copy : copies) *copy = evfl::NONE;
	for (sz index = 0; index < count; index++)
	{
		if (!reached[index]) continue;
		evfl::Event copy = flowchart.events[index].clone(s);
		copy.name = string::format(s, "%s_Cow%d", copy.name, hash);
		copies[index] = flowchart.add_event(s, copy);
	}
	foreach (copy : copies)
	{
		if (copy == evfl::NONE) continue;
		remap_event_links(flowchart.events.get_ref(copy), copies);
	}
	return copies;
}

<* The index of entry point `name` of `flowchart` (it is there: looked up before). *>
fn ushort cow_entry_index(evfl::Flowchart* flowchart, String name) @local
{
	foreach (index, entry : flowchart.entry_points)
	{
		if (entry.name == name) return (ushort)index;
	}
	return evfl::NONE;
}

<*
 Each actor bound to an argument of entry point `from_entry` (its index), copied for entry point `to_entry`; the copied
 events (`copies`, clone_reached_events) name the copies.
*>
fn void copy_argument_actors(Allocator s, evfl::Flowchart* flowchart, ushort from_entry, ushort to_entry, ushort[] copies) @local
{
	sz actor_count = flowchart.actors.len();
	for (sz index = 0; index < actor_count; index++)
	{
		evfl::Actor actor = flowchart.actors[index];
		if (actor.entry_point != from_entry) continue;
		evfl::Actor copy = actor;
		copy.entry_point = to_entry;
		copy.actions.init(s);
		foreach (name : actor.actions) copy.actions.push(name);
		copy.queries.init(s);
		foreach (name : actor.queries) copy.queries.push(name);
		copy.params = evfl::clone_params(s, actor.params);
		ushort copy_index = (ushort)flowchart.actors.len();
		flowchart.actors.push(copy);
		foreach (event_index : copies)
		{
			if (event_index == evfl::NONE) continue;
			evfl::Event* event = flowchart.events.get_ref(event_index);
			switch (event.kind)
			{
				case ACTION: if (event.action.actor == index) event.action.actor = copy_index;
				case SWITCH: if (event.switch_event.actor == index) event.switch_event.actor = copy_index;
				default: break;
			}
		}
	}
}

<* An event index through `copies` (clone_reached_events): its copy's, or itself when it has none. *>
fn ushort copied_index(ushort index, ushort[] copies) @local
{
	if (index == evfl::NONE || index >= copies.len || copies[index] == evfl::NONE) return index;
	return copies[index];
}

<* Points every link of `event` at the copies of its targets. *>
fn void remap_event_links(evfl::Event* event, ushort[] copies) @local
{
	switch (event.kind)
	{
		case ACTION: event.action.next = copied_index(event.action.next, copies);
		case JOIN: event.join.next = copied_index(event.join.next, copies);
		case SUB_FLOW: event.sub_flow.next = copied_index(event.sub_flow.next, copies);
		case SWITCH: foreach (&switch_case : event.switch_event.cases) switch_case.event = copied_index(switch_case.event, copies);
		case SUB_FLOW_SWITCH: foreach (&switch_case : event.sub_flow_switch.cases) switch_case.event = copied_index(switch_case.event, copies);
		case FORK:
			foreach (&fork_target : event.fork.forks) *fork_target = copied_index(*fork_target, copies);
			event.fork.join = copied_index(event.fork.join, copies);
		case RETURN: break;
	}
}

<* Points every link of `event` to `from` at `to` instead. *>
fn void redirect_event(evfl::Event* event, ushort from, ushort to) @local
{
	switch (event.kind)
	{
		case ACTION: if (event.action.next == from) event.action.next = to;
		case JOIN: if (event.join.next == from) event.join.next = to;
		case SUB_FLOW: if (event.sub_flow.next == from) event.sub_flow.next = to;
		case SWITCH: foreach (&switch_case : event.switch_event.cases) if (switch_case.event == from) switch_case.event = to;
		case SUB_FLOW_SWITCH: foreach (&switch_case : event.sub_flow_switch.cases) if (switch_case.event == from) switch_case.event = to;
		case FORK:
			foreach (&fork_target : event.fork.forks) if (*fork_target == from) *fork_target = to;
			if (event.fork.join == from) event.fork.join = to;
		case RETURN: break;
	}
}

<*
 The milk in a cow's copy of the milk part (`copies`): Cow_GiveMilk's one EventSystemActor.EventTransition (to the
 milk event), or Cow_GiveMilk_gerudo's one call of this flow's PushToBottleMilk_LinkHouse0. NOT_AS_EXPECTED unless
 there is exactly one.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort? find_cow_milk_step(evfl::Flowchart* flowchart, ushort[] copies, CowKind kind, Progress* progress) @local
{
	ushort found = evfl::NONE;
	usz count = 0;
	foreach (copy : copies)
	{
		if (copy == evfl::NONE) continue;
		evfl::Event* event = flowchart.events.get_ref(copy);
		bool is_milk = kind == GERUDO
			? event.kind == SUB_FLOW && event.sub_flow.flowchart.len == 0 && event.sub_flow.entry_point == "PushToBottleMilk_LinkHouse0"
			: flowchart.is_action(event, "EventSystemActor", "EventTransition");
		if (!is_milk) continue;
		found = copy;
		count++;
	}
	if (count != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: expected one milk step, found %d", cow_spots::COW_FLOW, count)~;
	return found;
}

<*
 A plain cow's own event: entry point RandoCow_<hash> (its EventSetting row's), a copy of GiveMilk's call of
 Cow_GiveMilk calling the cow's copy, for its own actor (declared as the flow declares the Gerudo Valley cow).

 @return? patchset::NOT_AS_EXPECTED
*>
fn void? add_plain_cow_event(Allocator s, evfl::Flowchart* flowchart, CowGift* gift, Progress* progress) @local
{
	CowActor* cow = gift.cow;
	evfl::EntryPoint*? vanilla = flowchart.entry_point(cow.event_entry);
	if (catch vanilla) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", cow_spots::COW_FLOW, cow.event_entry)~;
	evfl::Event* call = flowchart.event(vanilla.main_event) ?? null;
	if (!call || call.kind != SUB_FLOW || call.sub_flow.flowchart.len != 0 || call.sub_flow.entry_point != cow.milk_entry)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s: %s doesn't call %s", cow_spots::COW_FLOW, cow.event_entry, cow.milk_entry)~;
	}
	ushort? template = flowchart.find_actor(COW_DECLARATION_TEMPLATE);
	if (catch template) return progress.fail(patchset::NOT_AS_EXPECTED, "%s declares no %s", cow_spots::COW_FLOW, COW_DECLARATION_TEMPLATE)~;
	if (@ok(flowchart.entry_point(gift.event_row))) return progress.fail(patchset::NOT_AS_EXPECTED, "%s already has %s", cow_spots::COW_FLOW, gift.event_row)~;

	String own_actor = pickups::rando_cow_actor_name(s, gift.hash);
	evfl::Actor declared = evfl::new_actor(own_actor);
	declared.params = evfl::clone_params(s, flowchart.actors[template].params);
	flowchart.actors.push(declared);

	evfl::Event own_call = call.clone(s);
	own_call.name = string::format(s, "RandoCowCall_%d", gift.hash);
	own_call.sub_flow.entry_point = gift.milk_entry;
	if (!own_call.sub_flow.params) own_call.sub_flow.params = evfl::new_container(s);
	own_call.sub_flow.params.put(s, "Actor", evfl::actor_identifier_param(own_actor));
	own_call.sub_flow.params.put(s, "Cow", evfl::string_param(own_actor));
	evfl::EntryPoint own_event = evfl::new_entry_point(gift.event_row);
	own_event.main_event = flowchart.add_event(s, own_call);
	flowchart.entry_points.push(own_event);
}

<*
 The one call of this flow's `cow.milk_entry` (`calls_flowchart`: "" for the flow's own, else its name) that the cow's
 Epona's Song event (`cow.event_entry` of `flowchart`) reaches, now calling `own_entry` of flow Animal_Cow.

 @return? patchset::NOT_AS_EXPECTED
*>
fn void? retarget_cow_milk_call(Allocator s, evfl::Flowchart* flowchart, CowActor* cow, String calls_flowchart,
	String own_entry, Progress* progress) @local
{
	evfl::EntryPoint*? event = flowchart.entry_point(cow.event_entry);
	if (catch event) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", cow.event_flow, cow.event_entry)~;
	bool[] reached = flowchart.reach(s, event.main_event);
	usz found = 0;
	foreach (index, &candidate : flowchart.events)
	{
		if (!reached[index] || candidate.kind != SUB_FLOW) continue;
		bool calls_that_flow = candidate.sub_flow.flowchart == calls_flowchart
			|| (calls_flowchart.len == 0 && candidate.sub_flow.flowchart == flowchart.name);
		if (!calls_that_flow || candidate.sub_flow.entry_point != cow.milk_entry) continue;
		candidate.sub_flow.entry_point = own_entry;
		found++;
	}
	if (found != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: %s calls %s %d times", cow.event_flow, cow.event_entry, cow.milk_entry, found)~;
}

// ------------------------------------------------------------------------------------------ the event tables

<* An RSDB table's rows (the file's first array), as read and parsed. *>
struct CowTable @local
{
	String rel;
	Latest original;
	byml::Document document;
	byml::Array* rows;
}

<*
 RSDB table `prefix` (RSDB/<prefix>.<...>), read from the seed's latest version.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn CowTable? read_cow_table(Allocator s, World* game_world, PatchSet* patches, String prefix, Progress* progress) @local
{
	String[]? names = game_world.files.list_dir(s, "RSDB");
	if (catch names) return world::GAME_FILES~;
	foreach (name : names)
	{
		if (!name.starts_with(prefix) || name.len <= prefix.len || name[prefix.len] != '.') continue;
		CowTable table = { .rel = string::format(s, "RSDB/%s", name) };
		table.original = patches.read(table.rel)!;
		table.document = byml::load(s, table.original.data)!;
		if (!table.document.has_root) return bytes::INVALID_DATA~;
		switch (table.document.root.kind)
		{
			case ARRAY:
				table.rows = table.document.root.array;
			case DICT:
				foreach (entry : table.document.root.dict.entries)
				{
					if (entry.value.kind != ARRAY) continue;
					table.rows = entry.value.array;
					break;
				}
			default:
				break;
		}
		if (!table.rows) return bytes::INVALID_DATA~;
		return table;
	}
	return progress.fail(patchset::NOT_AS_EXPECTED, "Cowsanity: the game has no %s table", prefix)~;
}

fn byml::Dict* cow_table_row(byml::Array* rows, String id) @local
{
	foreach (row_value : rows.items)
	{
		if (try row = row_value.as_dict())
		{
			if ((row.get_string("__RowId") ?? "") == id) return row;
		}
	}
	return null;
}

<*
 Adds row `id`, a copy of row `template_id` (in an EventSetting table, `is_setting`, playing entry point `id`), keeping
 the rows sorted by __RowId as the game's are. False (nothing added) when there is no template row or `id` is there.
*>
fn bool add_cow_event_row(Allocator s, CowTable* table, String template_id, String id, bool is_setting) @local
{
	byml::Dict* template = cow_table_row(table.rows, template_id);
	if (!template || cow_table_row(table.rows, id)) return false;
	byml::Dict* row = byml::dict_value(template).clone(s).dict;
	row.put("__RowId", byml::string_value(id));
	if (is_setting) row.put("EntryPointName", byml::string_value(id));
	sz insert_at = table.rows.items.len();
	foreach (index, row_value : table.rows.items)
	{
		String row_id = "";
		if (try existing = row_value.as_dict()) row_id = existing.get_string("__RowId") ?? "";
		if (row_id.compare_to(id) >= 0)
		{
			insert_at = index;
			break;
		}
	}
	table.rows.items.insert_at(insert_at, byml::dict_value(row));
	return true;
}

fn void? write_cow_table(Allocator s, PatchSet* patches, CowTable* table) @local
{
	char[] out = byml::dump(s, &table.document.root, table.document.version, table.document.big_endian)!;
	patches.emit_zs(table.rel, table.original, out)!;
}

// ---------------------------------------------------------------------------------- placements and save data

<*
 Each plain cow with an actor of its own: every placement of it takes that actor.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn void? give_plain_cows_their_actors(Allocator s, PatchSet* patches, Location[] locs, CowGift[] gifts, Progress* progress) @local
{
	List{String} rels;
	rels.init(s);
	foreach (gift : gifts)
	{
		if (gift.own_actor.ptr == null) continue;
		foreach (ref : locs[gift.loc].stage_refs)
		{
			bool listed = false;
			foreach (rel : rels) if (rel == ref.rel) listed = true;
			if (!listed) rels.push(ref.rel);
		}
	}
	foreach (rel : rels)
	{
		Latest original = patches.read(rel)!;
		byml::Document document = byml::load(s, original.data)!;
		if (!document.has_root) return bytes::INVALID_DATA~;
		byml::Dict*? root = document.root.as_dict();
		if (catch root) return bytes::INVALID_DATA~;
		byml::Array*? actors = root.get_array("Actors");
		if (catch actors) return bytes::INVALID_DATA~;
		usz wanted = 0;
		usz changed = 0;
		foreach (gift : gifts)
		{
			if (gift.own_actor.ptr == null) continue;
			foreach (ref : locs[gift.loc].stage_refs)
			{
				if (ref.rel != rel) continue;
				wanted++;
				foreach (value : actors.items)
				{
					byml::Dict*? actor = value.as_dict();
					if (catch actor) continue;
					if ((ulong)(actor.get_int("Hash") ?? 0) != ref.hash) continue;
					actor.put("Gyaml", byml::string_value(gift.own_actor));
					changed++;
				}
			}
		}
		if (changed != wanted) return progress.fail(patchset::NOT_AS_EXPECTED, "Cowsanity: %s: expected %d cows, changed %d", rel, wanted, changed)~;
		patches.emit_zs(rel, original, byml::dump_default(s, byml::dict_value(root))!)!;
	}
}

<*
 Adds the cows' gift flags (game/cow_spots) to the save data, false in a new save.

 @return? patchset::NOT_AS_EXPECTED
*>
fn void? add_cow_gift_flags(Allocator s, World* game_world, PatchSet* patches, CowGift[] gifts, Progress* progress) @local
{
	String save_data_rel = game_world.find(s, "GameData", "GameDataList")!;
	Latest save_data_orig = patches.read(save_data_rel)!;
	gamedata::GameDataPatcher save_data = gamedata::patcher_init(s, save_data_rel, save_data_orig.data,
		save_data_orig.dictionary, progress)!;
	foreach (gift : gifts)
	{
		if (gift.cow.kind == PLAIN && gift.own_actor.ptr == null) continue;
		(void)save_data.add_saved_bool(gift.flag, false)!;
	}
	save_data.finish(patches)!;
}


<*
 After the event-item edits: every flow each cow's Epona's Song event can now end up calling (its copy of the milk
 part, with the item get the edits left there, and all that one calls) goes into that event's GameAnalyzedEventInfo
 SubFlowList, as the game lists the Gerudo cows' (it loads them before the event starts). Returns how many rows
 changed.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? finish_cowsanity_event_info(World* game_world, PatchSet* patches, CowGift[] gifts, Progress* progress) @private
{
	if (gifts.len == 0) return 0;
	Allocator s = patches.allocator;
	CowTable info = read_cow_table(s, game_world, patches, "GameAnalyzedEventInfo", progress)!;
	usz changed = 0;
	foreach (gift : gifts)
	{
		byml::Dict* row = cow_table_row(info.rows, gift.event_row);
		if (!row) return progress.fail(patchset::NOT_AS_EXPECTED, "Cowsanity: no GameAnalyzedEventInfo row %s", gift.event_row)~;
		String entry = gift.cow.kind == PLAIN ? gift.event_row : gift.cow.event_entry;
		bool added = false;
		foreach (flow : cow_event_calls(s, patches, gift.cow.event_flow, entry, progress)!)
		{
			bool present = false;
			if (try listed = row.get_array("SubFlowList"))
			{
				foreach (value : listed.items)
				{
					if (try text = value.as_string()) present = present || text == flow;
				}
			}
			if (present) continue;
			row.ensure_array("SubFlowList").append(byml::string_value(flow));
			added = true;
		}
		if (added) changed++;
	}
	if (changed > 0) write_cow_table(s, patches, &info)!;
	return changed;
}

<* A call an event makes: its flow ("" in a flow's events for that flow's own) and entry point. *>
struct CowCall @local
{
	String flow;
	String entry;
}

<*
 Every other flow `flow`:`entry` can end up calling, through any number of calls, each flow once (the seed's versions
 of the flows read). Like the Archipelago mailbox's closure, which only Archipelago builds have.

 @return? patchset::NOT_AS_EXPECTED
*>
fn String[]? cow_event_calls(Allocator s, PatchSet* patches, String flow, String entry, Progress* progress) @local
{
	List{CowCall} to_visit;
	to_visit.init(s);
	List{CowCall} visited;
	visited.init(s);
	List{String} found;
	found.init(s);
	List{String} chart_names;
	chart_names.init(s);
	List{evfl::Flowchart*} charts;
	charts.init(s);
	to_visit.push({ flow, entry });
	while (try call = to_visit.pop())
	{
		bool seen = false;
		foreach (earlier : visited) seen = seen || (earlier.flow == call.flow && earlier.entry == call.entry);
		if (seen) continue;
		visited.push(call);
		evfl::Flowchart* chart = null;
		foreach (index, name : chart_names)
		{
			if (name == call.flow) chart = charts[index];
		}
		if (!chart)
		{
			Latest file = patches.read(string::format(s, "Event/EventFlow/%s.bfevfl.zs", call.flow))!;
			evfl::Document document = flows::read_flow(s, file.data, call.flow, progress)!;
			chart = flows::expect_flowchart(&document, call.flow, progress)!;
			chart_names.push(call.flow);
			charts.push(chart);
		}
		evfl::EntryPoint*? start = chart.entry_point(call.entry);
		if (catch start) continue; // a call into an entry the flow doesn't have does nothing
		bool[] reached = chart.reach(s, start.main_event);
		foreach (index, is_reached : reached)
		{
			if (!is_reached) continue;
			evfl::Event* event = chart.events.get_ref(index);
			CowCall target;
			switch (event.kind)
			{
				case SUB_FLOW: target = { event.sub_flow.flowchart, event.sub_flow.entry_point };
				case SUB_FLOW_SWITCH: target = { event.sub_flow_switch.flowchart, event.sub_flow_switch.entry_point };
				default: continue;
			}
			if (target.flow.len == 0) target.flow = call.flow;
			if (target.flow != flow && !flows::contains(found.array_view(), target.flow)) found.push(target.flow);
			to_visit.push(target);
		}
	}
	return found.array_view();
}
