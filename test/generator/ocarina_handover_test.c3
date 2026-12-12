// Tests for goggles::generator::ocarina_handover (src/generator/ocarina_handover.c3).
//
// The two Zig tests, ported with the same test flows and expectations, plus the refusals and append_once. The
// game-flow parity test (all three flow patch modules against the Zig code on the extracted romfs) is in
// flow_rewards_parity_test.c3.
module goggles::tests::generator::ocarina_handover;
import goggles::generator::ocarina_handover;
import goggles::generator::patchset;
import goggles::formats::evfl;
import goggles::core::progress;

fn evfl::Flowchart* new_flowchart(Allocator a, String name) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = name;
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);
	evfl::Actor system = evfl::new_actor("GameSystemActor");
	system.params = evfl::new_container(a);
	system.actions.init(a);
	system.actions.push("EventWait");
	flowchart.actors.push(system);
	return flowchart;
}

<* `first` (event 0, leading to 1) -> a wait (event 1), started by entry point `entry_name`, which lists call 0. *>
fn char[] call_then_wait_flow(Allocator a, String flow_name, String entry_name, evfl::Event first, String wait_name) @local
{
	evfl::Flowchart* flowchart = new_flowchart(a, flow_name);
	flowchart.add_event(a, first);
	flowchart.add_event(a, evfl::make_action(wait_name, { 0, 0 }, evfl::NONE, evfl::container_from(a, { { "Frames", evfl::int_param(1) } })));
	evfl::EntryPoint start = evfl::new_entry_point(entry_name);
	start.main_event = 0;
	start.sub_flow_events.init(a);
	start.sub_flow_events.push(0);
	flowchart.entry_points.push(start);
	evfl::Document document = { .name = flow_name, .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

fn void a_held_up_ocarina_hand_over_is_followed_by_the_real_ocarina_and_its_tutorial() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		// Start: GetPouchContent<GetPouchContentByActorName> {ActorName=Item_Rando_Ocarina_Time} -> wait
		char[] data = call_then_wait_flow(tmem, "TestGift", "Start", evfl::make_sub_flow("Event0", "GetPouchContent",
			"GetPouchContentByActorName", 1, evfl::container_from(tmem, { { "ActorName", evfl::string_param("Item_Rando_Ocarina_Time") } })),
			"Event1");

		char[] written = ocarina_handover::finish_hand_overs(tmem, data,
			{ { .display_actor = "Item_Rando_Ocarina_Time", .real_actor = "Item_Ocarina_Time" } }, "TestGift", &quiet)!!;

		evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
		evfl::Event check = result.events[result.events[0].next()!!];
		assert(result.is_query(&check, "PouchSystemActor", "EventQueryIsExistInPouch"));
		assert(check.params().get_string("Actor")!! == "Item_Rando_Ocarina_Time");
		// not owned (a sale turned down): straight on to the wait
		assert(result.events[check.switch_event.cases[1].event].name == "Event1");
		// owned: swap, add, item guide, Ocarina tutorial, then the wait
		evfl::Event swap = result.events[check.switch_event.cases[0].event];
		assert(swap.params().get_string("Actor")!! == "Item_Rando_Ocarina_Time");
		assert(swap.params().get("Num")!!.as_int()!! == -1);
		evfl::Event add = result.events[swap.next()!!];
		assert(add.params().get_string("Actor")!! == "Item_Ocarina_Time");
		evfl::Event guide = result.events[add.next()!!];
		assert(guide.params().get_string("ActorName")!! == "Item_Ocarina_Time");
		evfl::Event tutorial = result.events[guide.next()!!];
		assert(tutorial.sub_flow.entry_point == ocarina_handover::OCARINA_TUTORIAL_ENTRY);
		assert(result.events[tutorial.next()!!].name == "Event1");
		// the entry point lists the two new calls
		assert(result.entry_points[0].sub_flow_events.len() == 3);
		// the names Zig gives the added events
		assert(check.name == "Event0_RandoOcarinaCheck" && swap.name == "Event0_RandoOcarinaSwap");
		assert(add.name == "Event0_RandoOcarinaAdd" && guide.name == "Event0_RandoOcarinaGuide");
		assert(tutorial.name == "Event0_RandoOcarinaTutorial");
		// the pouch actor was added, modelled on GameSystemActor
		assert(result.find_actor("PouchSystemActor")!! == 1);
	};
}

fn void after_a_chests_item_guide_each_ocarinas_display_actor_is_swapped_for_the_real_one() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		// Success: ActionGuide:ActionGuide {ActorName = $ContentName} -> wait
		char[] data = call_then_wait_flow(tmem, "TestChest", "Success", evfl::make_sub_flow("Event13", "ActionGuide",
			"ActionGuide", 1, evfl::container_from(tmem, { { "ActorName", evfl::argument_param("ContentName") } })),
			"Event14");

		Ocarina[2] ocarinas = {
			{ .display_actor = "Item_Rando_Ocarina_Fairy", .real_actor = "Item_Ocarina_Fairy" },
			{ .display_actor = "Item_Rando_Ocarina_Time", .real_actor = "Item_Ocarina_Time" },
		};
		char[] written = ocarina_handover::finish_chest_openings(tmem, data, &ocarinas, "TestChest", &quiet)!!;
		evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;

		// the guide leads to the Fairy Ocarina's check; not owned -> the Ocarina of Time's check; not owned -> the wait
		evfl::Event fairy_check = result.events[result.events[0].next()!!];
		assert(fairy_check.params().get_string("Actor")!! == "Item_Rando_Ocarina_Fairy");
		evfl::Event time_check = result.events[fairy_check.switch_event.cases[1].event];
		assert(time_check.params().get_string("Actor")!! == "Item_Rando_Ocarina_Time");
		assert(result.events[time_check.switch_event.cases[1].event].name == "Event14");
		// owned Fairy Ocarina: swap ... tutorial, then on to the Ocarina of Time's check
		evfl::Event step = result.events[fairy_check.switch_event.cases[0].event];
		for (int i = 0; i < 3; i++) step = result.events[step.next()!!];
		assert(step.sub_flow.entry_point == ocarina_handover::OCARINA_TUTORIAL_ENTRY);
		assert(result.events[step.next()!!].name == time_check.name);
		assert(fairy_check.name == "Event13_Item_Ocarina_Fairy_RandoOcarinaCheck");
		// the entry point lists the four new calls
		assert(result.entry_points[0].sub_flow_events.len() == 5);
	};
}

fn void flows_without_an_ocarina_hand_over_are_refused() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		Ocarina[1] ocarinas = { { .display_actor = "Item_Rando_Ocarina_Time", .real_actor = "Item_Ocarina_Time" } };
		// the hand-over names another actor
		char[] gift = call_then_wait_flow(tmem, "TestGift", "Start", evfl::make_sub_flow("Event0", "GetPouchContent",
			"GetPouchContentByActorName", 1, evfl::container_from(tmem, { { "ActorName", evfl::string_param("Item_Bow") } })),
			"Event1");
		assert(@catch(ocarina_handover::finish_hand_overs(tmem, gift, &ocarinas, "Event/EventFlow/TestGift.bfevfl.zs", &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Event/EventFlow/TestGift.bfevfl.zs: no hand-over of an Ocarina's display actor");
		// an argument of the same text is not a string parameter
		char[] by_argument = call_then_wait_flow(tmem, "TestGift", "Start", evfl::make_sub_flow("Event0", "GetPouchContent",
			"GetPouchContentByActorName", 1, evfl::container_from(tmem, { { "ActorName", evfl::argument_param("Item_Rando_Ocarina_Time") } })),
			"Event1");
		assert(@catch(ocarina_handover::finish_hand_overs(tmem, by_argument, &ocarinas, "TestGift", &quiet)));
		// a chest scene whose guide names a string, not the chest's ContentName argument
		char[] chest = call_then_wait_flow(tmem, "TestChest", "Success", evfl::make_sub_flow("Event13", "ActionGuide",
			"ActionGuide", 1, evfl::container_from(tmem, { { "ActorName", evfl::string_param("ContentName") } })),
			"Event14");
		assert(@catch(ocarina_handover::finish_chest_openings(tmem, chest, &ocarinas, "TestChest", &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "TestChest: no item guide call for the chest's item");
		assert(@catch(ocarina_handover::finish_chest_openings(tmem, "junk", &ocarinas, "Junk", &quiet)));
		assert(quiet.failure_message() == "Junk is not a readable event flow");
	};
}

fn void an_ocarina_is_listed_once_by_its_display_actor() @test
{
	@pool()
	{
		ocarina_handover::OcarinaList list;
		char[] same_text = { 'I', 't', 'e', 'm', '_', 'A' };
		ocarina_handover::append_once(tmem, &list, { .display_actor = "Item_A", .real_actor = "Real_A" });
		ocarina_handover::append_once(tmem, &list, { .display_actor = (String)same_text, .real_actor = "Real_B" });
		ocarina_handover::append_once(tmem, &list, { .display_actor = "Item_B", .real_actor = "Real_A" });
		assert(list.len() == 2 && list[0].real_actor == "Real_A" && list[1].display_actor == "Item_B");
	};
}
