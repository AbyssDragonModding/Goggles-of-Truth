// Basic items from chests and gifts without the item-get scene (every seed, since 0.9.2). New here (not in OotrR or
// Clawshot); the world pickups' half is basic_pickups.
//
// A chest or a character's gift hands its item over in its own scene: the small chests in Dm_SY_TreasureboxSmall, the
// big ones in Dm_SY_Treasurebox, the gifts in Dm_SY_GetInEvent (its GetInEvent... entries, one per kind of hand-over).
// Each scene is made of the same steps: the fanfare, the item shown over Link (rising from the chest, or created in his
// hands), his item-get pose and the camera turning to him, and the text box (GetPouchContent's entries, which also add
// the item). The item-get scene stays for everything else; a basic item (basic_pickups: rupees, Gold Skulltula
// tokens, Heart Containers, Pieces of Heart, recovery hearts, magic jars and ammo, the first of each too) leaves those
// steps out:
//
//   every such step S becomes   is it basic? (Dm_SY_Get:RandoIsBasicItem, a sub flow switch on the item)
//                                 no  -> S, as before
//                                 yes -> SKIP: what comes after S (nothing in a fork's branch: one frame's wait)
//                                        QUICK_ADD (the text box): the item added, the small pick-up popup, its auto-save
//                                          if it asks for one, then what comes after S
//                                        OPEN_LID (the big chest's performance, Link's kick to the item held up):
//                                          the chest's own /Open (the lid only), then what comes after S and its wait
//
// Everything else stays: the chest opening (Link's kick, the lid, Navi), the character's own lines and the steps after
// the get (the heart meter, ActionGuide: the first Deku Sticks or Nuts still bring their bag, the chest's opened flag,
// the auto-save). The steps are found by what they do, so the edit runs last (after Chests Without Cutscene, the
// dungeon items' steps, the Ocarinas' hand-over and the medallions menu) and finds their steps too.
//
// The gift flow's shop entries (SimpleShop_..., the 2D shops) share its steps: a basic item bought there skips them
// too. Shop shelves (Dm_SY_ShopGet) are not changed. Placements don't change. Not tested in-game yet.
//
// Memory: as in flows, nothing is freed piece by piece; pass the step's scratch allocator (or a file arena).
module goggles::generator::basic_item_scenes;
import goggles::formats::evfl, goggles::generator::flows, goggles::generator::patchset, goggles::generator::basic_pickups;
import goggles::core::progress;
import std::collections::list;

<* A flow whose item-get steps are skipped for basic items, and the argument its steps name the item by. *>
struct SceneFlow
{
	String rel;
	String flowchart;
	String item_argument;
}

const SceneFlow[*] SCENE_FLOWS = {
	{ "Event/EventFlow/Dm_SY_TreasureboxSmall.bfevfl.zs", "Dm_SY_TreasureboxSmall", "ContentName" },
	{ "Event/EventFlow/Dm_SY_Treasurebox.bfevfl.zs", "Dm_SY_Treasurebox", "ContentName" },
	{ "Event/EventFlow/Dm_SY_GetInEvent.bfevfl.zs", "Dm_SY_GetInEvent", "ActorName" },
};

<* the prefix of every event added here *>
const String ADDED_PREFIX = "RandoBasicScene";
<* the flow that answers "is it basic?" (basic_pickups adds the entry to it; the game always has it loaded) *>
const String IS_BASIC_FLOWCHART = "Dm_SY_Get";
<* Chests Without Cutscene's added item-get pose steps (faststart quick_chest): the item shown, the pose, a wait *>
const String QUICK_CHEST_SHOW_PREFIX = "RandoQuickChestShow_";
<* Link's item-get poses (Player_Event.EventPlayerPlayASForFlowchart ASCommand) *>
const String[*] ITEM_GET_POSES = { "DemoGet", "DemoGet_Smile", "DemoGetLoop", "DemoGetLoop_Smile" };
<* this flow's own entries that are only the item-get pose and camera *>
const String[*] POSE_ENTRIES = { "GetAnimationAction", "GetInEvent_Animation", "Item_Position" };
<* GetPouchContent's entries that open the text box and add the item *>
const String[*] TEXT_BOX_AND_ADD_ENTRIES = {
	"GetPouchContentByActorName", "GetPouchContentByActorNameForTreasureBox",
	"GetPouchContentByActorNameForShowPickUpWindow", "GetPouchContentByActorName_ForGetInEvent",
};
<* the big chest's performance (the camera, Link's kick, the item held up) and its own lid opening *>
const String BIG_CHEST_PERFORMANCE_ENTRY = "Success_PlayerPerform";
const String CHEST_OPEN_ENTRY = "Open";

<* What a basic item does instead of a step (see the top of the file). *>
enum StepGuard : char
{
	SKIP,
	QUICK_ADD,
	OPEN_LID,
}

<* The actor and action/query index pairs the added events use. *>
struct SceneCalls @local
{
	ushort[2] add_to_pouch;
	ushort[2] pickup_window;
	ushort[2] is_auto_save;
	ushort[2] auto_save;
	ushort[2] wait;
}

<*
 The flow `data` with its item-get steps skipped for basic items (the top of the file shows how); the new flow's
 bytes are allocated with `allocator`. NOT_AS_EXPECTED (with the reason on `progress`) when the flow isn't as
 expected, has no item-get step or already has the change.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? skip_item_get_steps(Allocator allocator, char[] data, SceneFlow scene_flow, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, scene_flow.flowchart, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, scene_flow.flowchart, progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(ADDED_PREFIX))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s already skips basic items' scene", scene_flow.flowchart)~;
		}
	}
	// the steps, found before anything is added
	List{ushort} guarded_steps;
	guarded_steps.init(allocator);
	List{StepGuard} guards;
	guards.init(allocator);
	foreach (event_index, &event : flowchart.events)
	{
		if (try StepGuard guard = item_get_step_guard(flowchart, event))
		{
			guarded_steps.push((ushort)event_index);
			guards.push(guard);
		}
	}
	if (guarded_steps.len() == 0)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no item-get step", scene_flow.flowchart)~;
	}

	foreach (system_actor : (String[4]){ "PouchSystemActor", "UISystemActor", "GameSystemActor", "EventSystemActor" })
	{
		flows::ensure_system_actor(flowchart, allocator, system_actor, scene_flow.rel, progress)!;
	}
	SceneCalls calls = {
		.add_to_pouch = flows::require_action(flowchart, allocator, "PouchSystemActor", "EventTriggerAddOrRemovePouchContent", progress)!,
		.pickup_window = flows::require_action(flowchart, allocator, "UISystemActor", "EventTriggerRequestOpenPickUpWindow", progress)!,
		.is_auto_save = flows::require_query(flowchart, allocator, "PouchSystemActor", "EventQueryIsAutoSavePouchContent", progress)!,
		.auto_save = flows::require_action(flowchart, allocator, "GameSystemActor", "EventTriggerRequestAutoSave", progress)!,
		.wait = flows::require_action(flowchart, allocator, "EventSystemActor", "EventWait", progress)!,
	};
	// a skipped step with nothing after it (the end of a fork's branch) goes here: a switch case needs an event
	ushort nothing = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "Nothing", 0), calls.wait,
		evfl::NONE, evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "Frames", evfl::int_param(1) },
		})));

	foreach (step_number, step : guarded_steps)
	{
		ushort when_basic = basic_item_way(allocator, flowchart, step, guards[step_number], &calls, nothing,
			scene_flow.item_argument, step_number);
		ushort guard = flowchart.add_event(allocator, is_basic_switch(allocator,
			added_name(allocator, "IsBasic", step_number), scene_flow.item_argument, when_basic, step));
		redirect_to_guard(flowchart, step, guard);
	}
	flows::list_all_reached_calls(allocator, flowchart);
	return flows::write_back(allocator, &document, scene_flow.flowchart, progress);
}

<* How a basic item goes past `event`, when `event` is one of the item-get steps (the top of the file lists them);
   NOT_FOUND for every other event. *>
fn StepGuard? item_get_step_guard(Flowchart* flowchart, Event* event) @local
{
	if (event.name.starts_with(QUICK_CHEST_SHOW_PREFIX)) return SKIP;
	switch (event.kind)
	{
		case ACTION:
			Container* params = event.action.params;
			if (flowchart.is_action(event, "SoundSystemActor", "EventTriggerSoundStartFanfare")) return SKIP;
			if (flowchart.is_action(event, "EventEffectEmitter", "EventEffectStartGetItem")) return SKIP;
			if (flowchart.is_action(event, "Player_Event", "EventCreateShowItemFromActorFileName")) return SKIP;
			if (flowchart.is_action(event, "Player_Event", "EventIgnitionShowItem")) return SKIP;
			if (flowchart.is_action(event, "PouchContentGuestPerformer", "EventTriggerModelBindForItemGetDemo")) return SKIP;
			// the item rising from a small chest
			if (flowchart.is_action(event, "TreasureBox_EventStarter", "EventTriggerTBoxRequestCancelSleepActorHolderData")) return SKIP;
			if (flowchart.is_action(event, "PouchContentGuestPerformer", "EventPlayAS")
				&& params != null && params.is_string("ASName", "Rotate_GetDemo"))
			{
				return SKIP;
			}
			if (flowchart.is_action(event, "Player_Event", "EventPlayerPlayASForFlowchart") && params != null)
			{
				foreach (pose : ITEM_GET_POSES)
				{
					if (params.is_string("ASCommand", pose)) return SKIP;
				}
			}
		case SUB_FLOW:
			String callee = event.sub_flow.flowchart;
			String entry = event.sub_flow.entry_point;
			if (callee.len == 0 && flows::contains(POSE_ENTRIES[..], entry)) return SKIP;
			if (callee.len == 0 && entry == BIG_CHEST_PERFORMANCE_ENTRY) return OPEN_LID;
			if (callee == "Dm_SY_Get" && entry == "Dm_SY_Get_Camera") return SKIP;
			if (callee == "GetPouchContent" && flows::contains(TEXT_BOX_AND_ADD_ENTRIES[..], entry)) return QUICK_ADD;
			// the text box alone (the item was added another way, or doesn't fit): the popup after it stays
			if (callee == "GetPouchContent" && entry == "DisplayGetByActorName") return SKIP;
		default:
			break;
	}
	return evfl::NOT_FOUND~;
}

<* The first event of the way a basic item goes past `step` (see StepGuard). *>
fn ushort basic_item_way(Allocator allocator, Flowchart* flowchart, ushort step, StepGuard guard, SceneCalls* calls,
	ushort nothing, String item_argument, sz step_number) @local
{
	ushort after = flowchart.events.get_ref(step).next() ?? evfl::NONE;
	switch (guard)
	{
		case SKIP:
			return after == evfl::NONE ? nothing : after;
		case OPEN_LID:
			// the performance's own wait after it goes too (Success_: performance -> 90 frames -> the item added)
			Event* next_event = flowchart.event(after) ?? null;
			if (next_event != null && next_event.kind == ACTION && (flowchart.action_name(next_event) ?? "") == "EventWait")
			{
				after = next_event.action.next;
			}
			return flowchart.add_event(allocator, evfl::make_sub_flow(added_name(allocator, "OpenLid", step_number), "",
				CHEST_OPEN_ENTRY, after, null));
		case QUICK_ADD:
			// a popup right after the text box (a mini game's chest) would open a second one
			Event* next_event = flowchart.event(after) ?? null;
			if (next_event != null && flowchart.is_action(next_event, "UISystemActor", "EventTriggerRequestOpenPickUpWindow"))
			{
				after = next_event.action.next;
			}
			ushort auto_save = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "AutoSave", step_number),
				calls.auto_save, after, null));
			ushort asks_auto_save = flowchart.add_event(allocator, switch_event(added_name(allocator, "IsAutoSave", step_number),
				calls.is_auto_save, item_params(allocator, "ActorName", item_argument),
				{ { 0, auto_save }, { 1, after == evfl::NONE ? nothing : after } }, allocator));
			ushort popup = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "Popup", step_number),
				calls.pickup_window, asks_auto_save, item_params(allocator, "ActorName", item_argument)));
			// as GetPouchContent adds it (its EventTriggerAddOrRemovePouchContent), in a get event
			return flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "AddToPouch", step_number),
				calls.add_to_pouch, popup, evfl::container_from(allocator, {
					{ "Num", evfl::int_param(1) },
					{ "IsEquipDIrect", evfl::bool_param(false) },
					{ "IsSetMessageTargetActorName", evfl::bool_param(true) },
					{ "Actor", evfl::argument_param(item_argument) },
					{ "IsGetEvent", evfl::bool_param(true) },
				})));
	}
}

<* The sub flow switch asking Dm_SY_Get whether the item is basic: to `when_basic` if it is, else to `as_before`. *>
fn Event is_basic_switch(Allocator allocator, String name, String item_argument, ushort when_basic, ushort as_before) @local
{
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = basic_pickups::BASIC_ITEM_RETURN, .event = when_basic });
	cases.push({ .value = basic_pickups::NOT_BASIC_ITEM_RETURN, .event = as_before });
	return {
		.name = name,
		.kind = SUB_FLOW_SWITCH,
		.sub_flow_switch = {
			.flowchart = IS_BASIC_FLOWCHART,
			.entry_point = basic_pickups::IS_BASIC_ITEM_ENTRY,
			.cases = cases,
			.params = item_params(allocator, "ActorName", item_argument),
		},
	};
}

<* Every link to `step` (a next, a switch case, a fork's branch, an entry's start) now goes to `guard`, except the
   guard's own "as before". *>
fn void redirect_to_guard(Flowchart* flowchart, ushort step, ushort guard) @local
{
	foreach (event_index, &event : flowchart.events)
	{
		if (event_index == guard) continue;
		ushort* next = event.next_ref();
		if (next != null && *next == step) *next = guard;
		switch (event.kind)
		{
			case SWITCH:
				foreach (&link : event.switch_event.cases)
				{
					if (link.event == step) link.event = guard;
				}
			case SUB_FLOW_SWITCH:
				foreach (&link : event.sub_flow_switch.cases)
				{
					if (link.event == step) link.event = guard;
				}
			case FORK:
				foreach (&branch : event.fork.forks)
				{
					if (*branch == step) *branch = guard;
				}
			default:
				break;
		}
	}
	foreach (&entry : flowchart.entry_points)
	{
		if (entry.main_event == step) entry.main_event = guard;
	}
}

<* "RandoBasicScene_<what>_<step number>". *>
fn String added_name(Allocator allocator, String what, sz step_number) @local
{
	return string::format(allocator, "%s_%s_%d", ADDED_PREFIX, what, step_number);
}

<* { <name>: the step's own item argument }. *>
fn evfl::Container* item_params(Allocator allocator, String name, String item_argument) @local
{
	return evfl::container_from(allocator, { { name, evfl::argument_param(item_argument) } });
}

<* A switch event asking `query` with `params`, going to each case's event. *>
fn Event switch_event(String name, ushort[2] query, evfl::Container* params, Case[] cases, Allocator allocator) @local
{
	evfl::CaseList case_list;
	case_list.init(allocator);
	foreach (one_case : cases) case_list.push(one_case);
	return {
		.name = name,
		.kind = SWITCH,
		.switch_event = { .actor = query[0], .query = query[1], .cases = case_list, .params = params },
	};
}
