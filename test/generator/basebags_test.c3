// Tests for goggles::generator::basebags (src/generator/basebags.c3).
//
// The Zig test, ported with the same test flow and expectations. The romfs scenarios (the hook on the game's own
// ActionGuide, compared with the Zig code) are in pedestal_basebags_parity_test.c3.
module goggles::tests::generator::basebags;
import goggles::generator::basebags;
import goggles::generator::patchset;
import goggles::formats::evfl;
import goggles::core::progress;

<* A test flow: ActionGuide's two hooked entries (a wait each) and the actors the hook uses. Zig: testActionGuide. *>
fn char[] test_action_guide(Allocator a) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = "ActionGuide";
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);
	foreach (name : (String[]){ "GameSystemActor", "GameDataActor", basebags::POUCH_ACTOR_NAME })
	{
		evfl::Actor actor = evfl::new_actor(name);
		actor.params = evfl::new_container(a);
		actor.actions.init(a);
		actor.queries.init(a);
		if (name == "GameSystemActor") actor.actions.push("EventWait");
		flowchart.actors.push(actor);
	}
	foreach (index, entry_name : (String[]){ "ActionGuide", "ActionGuideForShop" })
	{
		flowchart.add_event(a, evfl::make_action(string::format(a, "Event%d", index), { 0, 0 }, evfl::NONE,
			evfl::container_from(a, { { "Frames", evfl::int_param(1) } })));
		evfl::EntryPoint entry = evfl::new_entry_point(entry_name);
		entry.main_event = (ushort)index;
		flowchart.entry_points.push(entry);
	}
	evfl::Document document = { .name = "ActionGuide", .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

fn void the_slingshot_and_the_bow_bring_their_base_bag_and_ammo_when_no_bag_is_owned() @test => @pool()
{
	// why: 0.7.4 report; a Slingshot found anywhere came without seeds
	Progress quiet = progress::silent();
	char[] written = basebags::add_hook(tmem, test_action_guide(tmem), &quiet)!!;
	evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
	evfl::EventList events = result.events;

	foreach (entry_index, entry : result.entry_points)
	{
		// got the Slingshot? yes -> the bag checks, no -> the Bow's check
		evfl::Event* got_slingshot = events.get_ref(entry.main_event);
		assert(got_slingshot.name.starts_with("RandoBaseBagGot_SlingShot"));
		evfl::CaseList slingshot_cases = got_slingshot.switch_event.cases;
		evfl::Event* got_bow = events.get_ref(slingshot_cases[1].event);
		assert(got_bow.name.starts_with("RandoBaseBagGot_Bow"));
		// the Bow's "no" goes on to the entry's own first event
		ushort original_first = got_bow.switch_event.cases[1].event;
		assert(events[original_first].name == string::format(tmem, "Event%d", entry_index));

		// owns the base, then the bigger, then the biggest bag: owned -> on, else the next check; none -> give
		ushort check = slingshot_cases[0].event;
		foreach (bag : (String[]){ "Item_BulletBag_Small", "Item_BulletBag_Medium", "Item_BulletBag_Large" })
		{
			evfl::Event* bag_check = events.get_ref(check);
			assert(bag_check.switch_event.params.get_string("Actor")!! == bag);
			assert(got_bow == events.get_ref(bag_check.switch_event.cases[0].event));
			check = bag_check.switch_event.cases[1].event;
		}
		evfl::Event* give_bag = events.get_ref(check);
		assert(give_bag.action.params.get_string("Actor")!! == "Item_BulletBag_Small");
		evfl::Event* give_ammo = events.get_ref(give_bag.action.next);
		assert(give_ammo.action.params.get_string("Actor")!! == "Item_DekuSeed");
		evfl::Param ammo_count = give_ammo.action.params.get("Num")!!;
		assert(ammo_count.kind == INT && ammo_count.integer == 30);
		assert(got_bow == events.get_ref(give_ammo.action.next));
	}
	assert(basebags::base_bag_of("Weapon_Range_Bow") == "Item_Quiver_Small");
	assert(basebags::base_bag_of("Weapon_Sword_Kokiri").ptr == null);

	// not in the Zig test: a second run is refused, so the checks are never added twice
	assert(@catch(basebags::add_hook(tmem, written, &quiet)) == patchset::NOT_AS_EXPECTED);
	assert(quiet.failure_message() == "ActionGuide already has the base bag checks");
}
