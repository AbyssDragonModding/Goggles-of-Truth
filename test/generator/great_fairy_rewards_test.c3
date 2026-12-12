// Tests for goggles::generator::great_fairy_rewards (src/generator/great_fairy_rewards.c3).
//
// The four Zig tests, ported with the same test flows and expectations. The game-flow parity test (all three flow
// patch modules against the Zig code on the extracted romfs) is in flow_rewards_parity_test.c3.
module goggles::tests::generator::great_fairy_rewards;
import goggles::generator::great_fairy_rewards;
import goggles::generator::patchset;
import goggles::game::event_locations;
import goggles::formats::evfl;
import goggles::core::progress;

fn evfl::NameList name_list(Allocator allocator, String[] names) @local
{
	evfl::NameList list;
	list.init(allocator, initial_capacity: 0);
	foreach (name : names) list.push(name);
	return list;
}

fn evfl::CaseList case_list(Allocator allocator, evfl::Case[] cases) @local
{
	evfl::CaseList list;
	list.init(allocator, initial_capacity: 0);
	foreach (one_case : cases) list.push(one_case);
	return list;
}

fn evfl::Flowchart* new_flowchart(Allocator a, String name) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = name;
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);
	return flowchart;
}

fn evfl::EntryPoint entry(String name, ushort main_event) @local
{
	evfl::EntryPoint made = evfl::new_entry_point(name);
	made.main_event = main_event;
	return made;
}

fn evfl::Event bool_check(String name, evfl::CaseList cases, evfl::Container* params) @local
{
	return { .name = name, .kind = SWITCH, .switch_event = { .actor = 0, .query = 0, .cases = cases, .params = params } };
}

<* A test flow shaped like TriForcePoint: the branch on the fountain (case 2, the summit, straight to the fairy; the
   others through the Din's Fire check, false -> Navi) and the challenge's own Din's Fire check, which must stay. *>
fn char[] test_triforce_mark_flow(Allocator a) @local
{
	evfl::Flowchart* flowchart = new_flowchart(a, great_fairy_rewards::TRIFORCE_MARK_FLOW_NAME);
	evfl::Actor game_data = evfl::new_actor("GameDataActor");
	game_data.params = evfl::new_container(a);
	game_data.queries = name_list(a, { "EventQueryIsGameDataBool" });
	flowchart.actors.push(game_data);
	evfl::Actor system = evfl::new_actor("GameSystemActor");
	system.params = evfl::new_container(a);
	system.queries = name_list(a, { "EventQueryFairyFountainSelectSpecialAbility" });
	system.actions = name_list(a, { "EventWait" });
	flowchart.actors.push(system);

	evfl::Container* wait_params = evfl::container_from(a, { { "Frames", evfl::int_param(1) } });
	ushort fairy_appears = flowchart.add_event(a, evfl::make_action("Event26", { 1, 0 }, evfl::NONE, wait_params));
	ushort navi_talks = flowchart.add_event(a, evfl::make_action("Event150", { 1, 0 }, evfl::NONE, wait_params));
	ushort dins_fire_check = flowchart.add_event(a, bool_check("Event8",
		case_list(a, { { 0, fairy_appears }, { 1, navi_talks } }),
		evfl::container_from(a, { { "GameDataName", evfl::string_param(great_fairy_rewards::DINS_FIRE_OWNED_FLAG) } })));
	evfl::CaseList fountain_cases = case_list(a, {});
	for (uint ability = 0; ability < 7; ability++)
	{
		fountain_cases.push({ ability, ability == 2 ? fairy_appears : dins_fire_check });
	}
	ushort fountain_branch = flowchart.add_event(a, { .name = "Event132", .kind = SWITCH, .switch_event = {
		.actor = 1, .query = 0, .cases = fountain_cases, .params = null } });
	flowchart.entry_points.push(entry("Sub_PlayOcarinaSequence_FairyFountain", fountain_branch));
	// the "all six fairies met" challenge checks Din's Fire too, and leads elsewhere
	ushort challenge_done = flowchart.add_event(a, evfl::make_action("Event135", { 1, 0 }, evfl::NONE, wait_params));
	ushort challenge_check = flowchart.add_event(a, bool_check("Event137", case_list(a, { { 0, challenge_done } }),
		evfl::container_from(a, { { "GameDataName", evfl::string_param(great_fairy_rewards::DINS_FIRE_OWNED_FLAG) } })));
	flowchart.entry_points.push(entry("Check_Complete", challenge_check));
	evfl::Document document = { .name = great_fairy_rewards::TRIFORCE_MARK_FLOW_NAME, .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

<* A test flow shaped like Dm_FairyFountain_Wisdom: the owned check (true -> healing, false -> offering), a line
   check of another fountain's reward that must stay, and the reward scene entry. *>
fn char[] test_fountain_flow(Allocator a, GreatFairyFountain fountain) @local
{
	evfl::Flowchart* flowchart = new_flowchart(a, fountain.flow_name);
	evfl::Actor game_data = evfl::new_actor("GameDataActor");
	game_data.params = evfl::new_container(a);
	game_data.queries = name_list(a, { "EventQueryIsGameDataBool" });
	game_data.actions = name_list(a, { "EventTriggerSetGameDataBool" });
	flowchart.actors.push(game_data);
	evfl::Actor system = evfl::new_actor("GameSystemActor");
	system.params = evfl::new_container(a);
	system.actions = name_list(a, { "EventWait" });
	flowchart.actors.push(system);

	evfl::Container* wait_params = evfl::container_from(a, { { "Frames", evfl::int_param(1) } });
	ushort recover = flowchart.add_event(a, evfl::make_sub_flow("Event14", "Dm_FairyFountain_Din",
		great_fairy_rewards::RECOVER_ENTRY_POINT, evfl::NONE, null));
	ushort offering = flowchart.add_event(a, evfl::make_sub_flow("Event13", "Dm_FairyFountain_Din", "VisitedNoAbility", evfl::NONE, null));
	ushort owned_check = flowchart.add_event(a, bool_check("Event10", case_list(a, { { 0, recover }, { 1, offering } }),
		evfl::container_from(a, {
			{ "Index", evfl::int_param(-1) },
			{ "GameDataName", evfl::string_param(string::format(a, "IsGet.%s", fountain.vanilla_reward)) },
		})));
	flowchart.entry_points.push(entry("EntryPoint0", owned_check));
	// the sisters' lines check another reward and lead to a line, not the healing scene
	ushort line = flowchart.add_event(a, evfl::make_action("Event60", { 1, 0 }, evfl::NONE, wait_params));
	ushort line_check = flowchart.add_event(a, bool_check("Event50", case_list(a, { { 0, line } }),
		evfl::container_from(a, { { "GameDataName", evfl::string_param("IsGet.Item_NayruLove") } })));
	flowchart.entry_points.push(entry("Sisters", line_check));
	ushort scene = flowchart.add_event(a, evfl::make_action("Event31", { 1, 0 }, evfl::NONE, wait_params));
	flowchart.entry_points.push(entry(fountain.flow_name, scene));
	evfl::Document document = { .name = fountain.flow_name, .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

fn void every_great_fairy_appears_without_dins_fire_and_the_challenges_own_check_stays() @test
{
	// why: 0.8.8 report; Din's Fire can be anywhere in a seed, even behind another fountain
	@pool()
	{
		Progress quiet = progress::silent();
		char[] written = great_fairy_rewards::open_every_fountain_without_dins_fire(tmem, test_triforce_mark_flow(tmem), &quiet)!!;
		evfl::Flowchart* flowchart = evfl::read(tmem, written)!!.flowchart;

		evfl::Event fountain_branch = flowchart.events[flowchart.entry_point("Sub_PlayOcarinaSequence_FairyFountain")!!.main_event];
		assert(fountain_branch.switch_event.cases.len() == 7);
		foreach (one_case : fountain_branch.switch_event.cases) assert(flowchart.events[one_case.event].name == "Event26");
		evfl::Event challenge_check = flowchart.events[flowchart.entry_point("Check_Complete")!!.main_event];
		assert(challenge_check.switch_event.params.get_string("GameDataName")!! == great_fairy_rewards::DINS_FIRE_OWNED_FLAG);
		assert(flowchart.events[challenge_check.switch_event.cases[0].event].name == "Event135");

		// a flow without the branch is refused
		assert(@catch(great_fairy_rewards::open_every_fountain_without_dins_fire(tmem,
			test_fountain_flow(tmem, great_fairy_rewards::FOUNTAINS[1]), &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "TriForcePoint: expected 1 branch on the fountain leading to a Din's Fire check, found 0 branches and 0 checks");
	};
}

fn void a_great_fairy_heals_only_after_her_own_reward_scene_not_when_her_vanilla_reward_is_owned() @test
{
	// why: the 0.8.7 report; owning the Double Magic from elsewhere closed the Death Mountain Crater fountain
	@pool()
	{
		Progress quiet = progress::silent();
		foreach (fountain : great_fairy_rewards::FOUNTAINS)
		{
			char[] written = great_fairy_rewards::remember_reward_per_fountain(tmem, test_fountain_flow(tmem, fountain), fountain, &quiet)!!;
			evfl::Flowchart* flowchart = evfl::read(tmem, written)!!.flowchart;

			evfl::Event owned_check = flowchart.events[flowchart.entry_point("EntryPoint0")!!.main_event];
			assert(owned_check.switch_event.params.get_string("GameDataName")!! == fountain.reward_given_flag);
			// the other fountain's line check is left alone
			evfl::Event line_check = flowchart.events[flowchart.entry_point("Sisters")!!.main_event];
			assert(line_check.switch_event.params.get_string("GameDataName")!! == "IsGet.Item_NayruLove");

			// the reward scene sets the flag first, then plays as before
			evfl::Event* mark = flowchart.events.get_ref(flowchart.entry_point(fountain.flow_name)!!.main_event);
			assert(flowchart.is_action(mark, "GameDataActor", "EventTriggerSetGameDataBool"));
			assert(mark.action.params.get_string("GameDataName")!! == fountain.reward_given_flag);
			evfl::Param value = mark.action.params.get("Value")!!;
			assert(value.kind == BOOL && value.boolean);
			assert(flowchart.events[mark.action.next].name == "Event31");
		}
	};
}

fn void a_fountain_flow_without_the_expected_owned_check_is_refused() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		// the Wisdom-shaped flow checks the Double Magic; asking for the Power fountain's reward finds no check
		GreatFairyFountain wisdom = great_fairy_rewards::FOUNTAINS[1];
		GreatFairyFountain power_named_wisdom = { .flow_name = wisdom.flow_name,
			.vanilla_reward = great_fairy_rewards::FOUNTAINS[0].vanilla_reward, .reward_given_flag = wisdom.reward_given_flag };
		assert(@catch(great_fairy_rewards::remember_reward_per_fountain(tmem, test_fountain_flow(tmem, wisdom),
			power_named_wisdom, &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Dm_FairyFountain_Wisdom: expected 1 check of IsGet.Item_FairyBless_MP before the healing scene, found 0");
	};
}

fn void each_fountains_checklist_done_flag_is_its_reward_flag() @test
{
	// why: HavePlayedEvent.<flow> is set by the first talk, paid or not, so it showed the check done too early
	foreach (fountain : great_fairy_rewards::FOUNTAINS)
	{
		bool found = false;
		foreach (location : event_locations::event_locations)
		{
			if (location.flows.len != 1 || location.flows[0] != fountain.flow_name) continue;
			found = true;
			assert(location.vanilla == fountain.vanilla_reward);
			assert(location.done_flags.len == 1);
			assert(location.done_flags[0] == fountain.reward_given_flag);
		}
		assert(found);
	}
}

fn void flow_paths_and_refusals_say_what_zig_says() @test
{
	@pool()
	{
		assert(great_fairy_rewards::flow_path(tmem, great_fairy_rewards::FOUNTAINS[4]) == "Event/EventFlow/Dm_FairyFountain_Frore.bfevfl.zs");
		Progress quiet = progress::silent();
		// a reward name past Zig's 96-byte buffer ("IsGet." + 91 bytes)
		char[] too_long = alloc::new_array(tmem, char, 91);
		too_long[..] = 'x';
		GreatFairyFountain long_name = great_fairy_rewards::FOUNTAINS[0];
		long_name.vanilla_reward = (String)too_long;
		assert(@catch(great_fairy_rewards::remember_reward_per_fountain(tmem, test_fountain_flow(tmem, long_name), long_name, &quiet)));
		assert(quiet.failure_message() == "Dm_FairyFountain_Power: reward name too long");
		// exactly 96 bytes still fits ("IsGet." + 90)
		long_name.vanilla_reward = (String)too_long[:90];
		assert(@ok(great_fairy_rewards::remember_reward_per_fountain(tmem, test_fountain_flow(tmem, long_name), long_name, &quiet)));
		assert(@catch(great_fairy_rewards::remember_reward_per_fountain(tmem, "junk", long_name, &quiet)));
		assert(quiet.failure_message() == "Dm_FairyFountain_Power is not a readable event flow");
	};
}
