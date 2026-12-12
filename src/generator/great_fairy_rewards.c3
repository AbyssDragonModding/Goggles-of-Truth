// Great Fairy rewards: each fountain remembers its own reward, not the item it gives in the base game.
// Translated from src/generator/great_fairy_rewards.zig (Zig reference 0.8.9).
//
// 0.8.7 report: at the Death Mountain Crater fountain the player was short of rupees, came back with enough, played
// Zelda's Lullaby, and the Great Fairy went straight to "you want to rest" (the healing scene): the shuffled item
// (the Iron Boots) could no longer be had.
//
// Each fountain's talk (its flow's EntryPoint0, decoded from the .bfevfl.zs) goes:
//   HavePlayedEvent.<flow>?  no  -> first visit: the offering (pay -> the reward scene, too few rupees -> DontPay2)
//                            yes -> IsGet.<vanilla reward>?  yes -> RecoverSequence (heal and rest)
//                                                            no  -> VisitedNoAbility: the offering again
// HavePlayedEvent.<flow> is set by the first talk, paid or not. The base game can use the reward's owned flag as
// "already rewarded" because only that fountain gives it; in a seed the vanilla reward (the Double Magic here) can
// come from anywhere, and owning it closes the fountain after the first unpaid visit (or, at the Death Mountain
// summit fountain, whose first visit is the first fairy ever met, before any visit at all: Din's Fire found
// elsewhere).
//
// So every seed: each fountain gets a saved flag of its own (`reward_given_flag`, added to the save data by
// gamedata), set as the fountain's reward scene starts (the entry named like the flow, which both the paid offering
// and an event transition start), and its "already rewarded" check reads that flag instead. Nothing else reads the
// new flags, so the base game's own lines about the other fountains (their IsGet checks) stay as they are.
// Placements don't change.
//
// The fountains also open without Din's Fire (`open_every_fountain_without_dins_fire`): the Triforce mark's flow
// (TriForcePoint) lets the Great Fairy appear at every fountain but the Death Mountain summit's only once Link owns
// Din's Fire (in the base game, the summit fairy's gift: Navi says to visit her first). In a seed Din's Fire can be
// anywhere, even behind another fountain, and the logic doesn't ask for it (0.8.8 report).
//
// Memory: as in flows, nothing is freed piece by piece; pass the step's scratch allocator (or a file arena).
module goggles::generator::great_fairy_rewards;
import goggles::formats::evfl, goggles::generator::flows, goggles::generator::patchset, goggles::core::progress;

<* One Great Fairy fountain. Zig: GreatFairyFountain. *>
struct GreatFairyFountain
{
	<* the flowchart of the fountain's talk and reward scene (Event/EventFlow/<flow_name>.bfevfl.zs) *>
	String flow_name;
	<* the item the fountain gives in the base game, whose owned flag (IsGet.<vanilla_reward>) the talk checks *>
	String vanilla_reward;
	<* the saved Bool set as the fountain's reward scene starts (also the Checklist tab's done flag) *>
	String reward_given_flag;
}

<* The six fountains, in Zig's order. Zig: fountains. *>
const GreatFairyFountain[6] FOUNTAINS = {
	{ .flow_name = "Dm_FairyFountain_Power", .vanilla_reward = "Item_FairyBless_MP", .reward_given_flag = "Rando_GreatFairyRewardGiven_Power" },
	{ .flow_name = "Dm_FairyFountain_Wisdom", .vanilla_reward = "Item_FairyBless_MPDouble", .reward_given_flag = "Rando_GreatFairyRewardGiven_Wisdom" },
	{ .flow_name = "Dm_FairyFountain_Courage", .vanilla_reward = "Item_FairyBless_DefenseDouble", .reward_given_flag = "Rando_GreatFairyRewardGiven_Courage" },
	{ .flow_name = "Dm_FairyFountain_Din", .vanilla_reward = "Item_DinFire", .reward_given_flag = "Rando_GreatFairyRewardGiven_Din" },
	{ .flow_name = "Dm_FairyFountain_Frore", .vanilla_reward = "Item_FaroreWind", .reward_given_flag = "Rando_GreatFairyRewardGiven_Frore" },
	{ .flow_name = "Dm_FairyFountain_Nayru", .vanilla_reward = "Item_NayruLove", .reward_given_flag = "Rando_GreatFairyRewardGiven_Nayru" },
};

<* The romfs path of `fountain`'s flow, allocated with `allocator` (the caller frees it). Zig: flowPath. *>
fn String flow_path(Allocator allocator, GreatFairyFountain fountain)
{
	return string::format(allocator, "Event/EventFlow/%s.bfevfl.zs", fountain.flow_name);
}

<* the healing scene the talk plays once the fountain counts as already rewarded (in Dm_FairyFountain_Din, which
   the other fountains call) *>
const String RECOVER_ENTRY_POINT = "RecoverSequence";
<* A bool check (EventQueryIsGameDataBool) answers case 0 for true. *>
const uint CASE_TRUE = 0;
<* The size of Zig's buffer for "IsGet.<vanilla reward>": a longer name is refused, as Zig's bufPrint fails. *>
const usz OWNED_FLAG_CAPACITY @local = 96;
const String OWNED_FLAG_PREFIX @local = "IsGet.";

<*
 `data` (the fountain's flow) with its "already rewarded" check reading `fountain.reward_given_flag`, set as its
 reward scene starts; the new flow's bytes are allocated with `allocator`. NOT_AS_EXPECTED (with a Progress failure
 message) when the flow is not shaped as described at the top of this file. Zig: rememberRewardPerFountain.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? remember_reward_per_fountain(Allocator allocator, char[] data, GreatFairyFountain fountain, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, fountain.flow_name, progress)!;
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", fountain.flow_name)~;

	// the one check of the vanilla reward's owned flag that leads to the healing scene when true
	if (OWNED_FLAG_PREFIX.len + fountain.vanilla_reward.len > OWNED_FLAG_CAPACITY)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s: reward name too long", fountain.flow_name)~;
	}
	String vanilla_owned_flag = OWNED_FLAG_PREFIX.concat(allocator, fountain.vanilla_reward);
	ushort rewarded_check;
	usz rewarded_checks_found = 0;
	foreach (event_index, &event : flowchart.events)
	{
		if (!flowchart.is_query(event, "GameDataActor", "EventQueryIsGameDataBool")) continue;
		evfl::Container* params = event.switch_event.params;
		if (params == null) continue;
		if (!params.is_string("GameDataName", vanilla_owned_flag)) continue;
		if (!leads_to_recover_when_true(flowchart, event.switch_event.cases.array_view())) continue;
		rewarded_check = (ushort)event_index;
		rewarded_checks_found++;
	}
	if (rewarded_checks_found != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s: expected 1 check of %s before the healing scene, found %d",
			fountain.flow_name, vanilla_owned_flag, rewarded_checks_found)~;
	}
	flowchart.events.get_ref(rewarded_check).switch_event.params.put(allocator, "GameDataName",
		evfl::string_param(fountain.reward_given_flag));

	// the reward scene's entry starts by setting the fountain's flag
	ushort[2] set_bool = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	evfl::EntryPoint*? reward_scene = flowchart.entry_point(fountain.flow_name);
	if (catch reward_scene)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no reward scene entry", fountain.flow_name)~;
	}
	ushort scene_start = reward_scene.main_event;
	if (scene_start == evfl::NONE)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s: the reward scene entry is empty", fountain.flow_name)~;
	}
	ushort mark_rewarded = flowchart.add_event(allocator, evfl::make_action(
		fountain.reward_given_flag, // the event is named after the flag it sets (it already starts with "Rando_")
		set_bool,
		scene_start,
		evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(fountain.reward_given_flag) },
			{ "Value", evfl::bool_param(true) },
			{ "Index", evfl::int_param(-1) },
		})));
	// add_event grows only the events list; the entry points (and `reward_scene`) stay where they are
	reward_scene.main_event = mark_rewarded;
	return flows::write_back(allocator, &document, fountain.flow_name, progress);
}

<* Does the true case of a bool check go to the healing scene? Zig: leadsToRecoverWhenTrue. *>
fn bool leads_to_recover_when_true(Flowchart* flowchart, evfl::Case[] cases) @local
{
	foreach (check_case : cases)
	{
		if (check_case.value != CASE_TRUE || check_case.event >= flowchart.events.len()) continue;
		evfl::Event target = flowchart.events[check_case.event];
		if (target.kind == SUB_FLOW && target.sub_flow.entry_point == RECOVER_ENTRY_POINT) return true;
	}
	return false;
}

<* The Triforce mark's flow, played when Zelda's Lullaby is played on a fountain's mark. *>
const String TRIFORCE_MARK_FLOW_NAME = "TriForcePoint";
const String TRIFORCE_MARK_FLOW_PATH = "Event/EventFlow/TriForcePoint.bfevfl.zs";
<* the owned flag the mark checks before any fountain but the summit's *>
const String DINS_FIRE_OWNED_FLAG = "IsGet.Item_DinFire";

<*
 `data` (the TriForcePoint flow) with every fountain's Great Fairy appearing whether or not Link owns Din's Fire;
 the new flow's bytes are allocated with `allocator`. The mark's branch on the fountain
 (EventQueryFairyFountainSelectSpecialAbility) leads each fountain but the summit's to a check of IsGet.Item_DinFire
 (true: the fairy appears; false: Navi talks and nothing happens). Each branch to that check now goes where the
 check's true case goes. The other checks of Din's Fire (the "all six fairies met" challenge) stay. NOT_AS_EXPECTED
 (with a Progress failure message) when the flow is not shaped so. Zig: openEveryFountainWithoutDinsFire.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? open_every_fountain_without_dins_fire(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, TRIFORCE_MARK_FLOW_NAME, progress)!;
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", TRIFORCE_MARK_FLOW_NAME)~;

	usz fountain_branches_found = 0;
	usz branches_opened = 0;
	foreach (&event : flowchart.events)
	{
		if (!flowchart.is_query(event, "GameSystemActor", "EventQueryFairyFountainSelectSpecialAbility")) continue;
		fountain_branches_found++;
		foreach (&fountain_case : event.switch_event.cases)
		{
			ushort? appears_with_dins_fire = dins_fire_check_true_target(flowchart, fountain_case.event);
			if (catch appears_with_dins_fire) continue;
			fountain_case.event = appears_with_dins_fire;
			branches_opened++;
		}
	}
	if (fountain_branches_found != 1 || branches_opened == 0)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED,
			"%s: expected 1 branch on the fountain leading to a Din's Fire check, found %d branches and %d checks",
			TRIFORCE_MARK_FLOW_NAME, fountain_branches_found, branches_opened)~;
	}
	return flows::write_back(allocator, &document, TRIFORCE_MARK_FLOW_NAME, progress);
}

<* When event `index` is a bool check of IsGet.Item_DinFire, the event its true case goes to; else NOT_FOUND.
   Zig: dinsFireCheckTrueTarget (null). *>
fn ushort? dins_fire_check_true_target(Flowchart* flowchart, ushort index) @local
{
	if (index >= flowchart.events.len()) return evfl::NOT_FOUND~;
	evfl::Event* check = flowchart.events.get_ref(index);
	if (!flowchart.is_query(check, "GameDataActor", "EventQueryIsGameDataBool")) return evfl::NOT_FOUND~;
	evfl::Container* params = check.switch_event.params;
	if (params == null || !params.is_string("GameDataName", DINS_FIRE_OWNED_FLAG)) return evfl::NOT_FOUND~;
	foreach (check_case : check.switch_event.cases)
	{
		if (check_case.value == CASE_TRUE && check_case.event < flowchart.events.len()) return check_case.event;
	}
	return evfl::NOT_FOUND~;
}
