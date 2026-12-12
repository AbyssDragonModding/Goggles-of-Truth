// Tests for goggles::generator::pedestal (src/generator/pedestal.c3).
//
// The Zig test, ported with the same test flow and expectations. The romfs scenarios (every emitted file and progress
// line compared with the Zig code) are in pedestal_basebags_parity_test.c3.
module goggles::tests::generator::pedestal;
import goggles::generator::pedestal;
import goggles::generator::patchset;
import goggles::formats::evfl;
import goggles::core::progress;

fn evfl::NameList name_list(Allocator allocator, String[] names) @local
{
	evfl::NameList list;
	list.init(allocator, initial_capacity: 0);
	foreach (name : names) list.push(name);
	return list;
}

fn evfl::Actor actor_with(Allocator a, String name, String[] actions, String[] queries) @local
{
	evfl::Actor actor = evfl::new_actor(name);
	actor.params = evfl::new_container(a);
	actor.actions = name_list(a, actions);
	actor.queries = name_list(a, queries);
	return actor;
}

<* As the game's flow: is child? -> no -> fill the other age's slot with the Kokiri Sword -> the shield's steps. *>
fn char[] test_era_change_flow(Allocator a) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = pedestal::ERA_CHANGE_FLOWCHART;
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);
	flowchart.actors.push(actor_with(a, "GameDataActor", { "EventTriggerSetGameDataString64" }, {}));
	flowchart.actors.push(actor_with(a, "Player_Event", {}, { "EventQueryPlayerIsChild" }));
	flowchart.actors.push(actor_with(a, "PouchSystemActor", {}, { "EventQueryIsExistInPouch" }));
	evfl::CaseList child_cases;
	child_cases.init(a);
	child_cases.push({ .value = 0, .event = 2 });
	child_cases.push({ .value = 1, .event = 1 });
	flowchart.add_event(a, { .name = "Event10", .kind = SWITCH,
		.switch_event = { .actor = 1, .query = 0, .cases = child_cases, .params = null } });
	flowchart.add_event(a, evfl::make_action("Event11", { 0, 0 }, 2, evfl::container_from(a, {
		{ "GameDataName", evfl::string_param(pedestal::OTHER_AGE_WEAPON_SLOT) },
		{ "Index", evfl::int_param(-1) },
		{ "Value", evfl::string_param(pedestal::KOKIRI_SWORD) },
	})));
	flowchart.add_event(a, evfl::make_action("Event13", { 0, 0 }, evfl::NONE, evfl::container_from(a, {
		{ "GameDataName", evfl::string_param("PlayerStatus.AnotherEraEquipShield") },
		{ "Index", evfl::int_param(-1) },
		{ "Value", evfl::string_param("") },
	})));
	evfl::EntryPoint entry = evfl::new_entry_point(pedestal::ERA_CHANGE_FLOWCHART);
	entry.main_event = 0;
	flowchart.entry_points.push(entry);
	evfl::Document document = { .name = pedestal::ERA_CHANGE_FLOWCHART, .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

fn void the_age_change_fills_child_links_sword_slot_with_the_kokiri_sword_only_when_he_has_it() @test => @pool()
{
	// why: 0.8.4 and 0.8.5 reports; with the Kokiri Sword shuffled, child Link came back holding it without having it
	Progress quiet = progress::silent();
	char[] written = pedestal::ask_before_kokiri_sword_fill(tmem, test_era_change_flow(tmem), &quiet)!!;
	evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
	evfl::EventList events = result.events;
	// adult -> owns the Kokiri Sword? yes -> the fill (then the shield's steps); no -> straight to the shield's steps
	evfl::Event* check = events.get_ref(events[0].switch_event.cases[1].event);
	assert(result.is_query(check, "PouchSystemActor", "EventQueryIsExistInPouch"));
	assert(check.params().get_string("Actor")!! == pedestal::KOKIRI_SWORD);
	assert(events[check.switch_event.cases[0].event].name == "Event11");
	assert(check.switch_event.cases[1].value == pedestal::CASE_NOT_OWNED);
	assert(events[check.switch_event.cases[1].event].name == "Event13");
	// the child case still goes where it went
	assert(events[events[0].switch_event.cases[0].event].name == "Event13");

	// a second time: refused, so the check is never added twice
	assert(@catch(pedestal::ask_before_kokiri_sword_fill(tmem, written, &quiet)) == patchset::NOT_AS_EXPECTED);
	assert(quiet.failure_message() == "the Kokiri Sword check is already there");
}
