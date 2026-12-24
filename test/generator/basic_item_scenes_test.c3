// Tests for goggles::generator::basic_item_scenes (src/generator/basic_item_scenes.c3).
//
// New in 0.9.2 (no Zig module to compare with). A hand-built flow checks each kind of guard (a step skipped, the text
// box replaced, the end of a fork's branch, an entry's first step); the romfs test runs the edit on the game's own chest
// and gift flows (skipped when the extracted romfs is missing) and checks that no fanfare or text box is left without
// its guard.
module goggles::tests::generator::basic_item_scenes;
import goggles::generator::basic_item_scenes;
import goggles::generator::basic_pickups;
import goggles::generator::patchset;
import goggles::formats::evfl;
import goggles::formats::zstd;
import goggles::core::progress;
import goggles::core::fs;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const basic_item_scenes::SceneFlow TEST_FLOW = { "Event/EventFlow/Test.bfevfl.zs", "Test", "ContentName" };

<* One actor of the test flow, with its actions and queries. *>
struct TestActor @local
{
	String name;
	String[] actions;
	String[] queries;
}

<* A test scene: entry "Get" starts with the fanfare, then a fork whose one branch is Link's pose (ending there) and
   whose other is the text box and a popup; then "After". Entry "Other" is a step that stays. *>
fn char[] test_scene_flow(Allocator a) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = "Test";
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);
	TestActor[*] actors = {
		{ "SoundSystemActor", { "EventTriggerSoundStartFanfare" }, {} },
		{ "Player_Event", { "EventPlayerPlayASForFlowchart" }, {} },
		{ "UISystemActor", { "EventTriggerRequestOpenPickUpWindow" }, {} },
		{ "EventSystemActor", { "EventWait" }, {} },
		{ "GameSystemActor", {}, {} },
	};
	foreach (test_actor : actors)
	{
		evfl::Actor actor = evfl::new_actor(test_actor.name);
		actor.params = evfl::new_container(a);
		actor.actions.init(a);
		actor.queries.init(a);
		foreach (action : test_actor.actions) actor.actions.push(action);
		foreach (query : test_actor.queries) actor.queries.push(query);
		flowchart.actors.push(actor);
	}
	evfl::Container* item = evfl::container_from(a, { { "ActorName", evfl::argument_param("ContentName") } });
	// 0 fanfare -> 1 fork { 2 pose | 3 text box -> 4 popup } -> 5 join -> 6 after; 7 the other entry's wait
	flowchart.add_event(a, evfl::make_action("Fanfare", { 0, 0 }, 1, item));
	evfl::EventIndexList branches;
	branches.init(a);
	branches.push(2);
	branches.push(3);
	flowchart.add_event(a, { .name = "Fork", .kind = FORK, .fork = { .join = 5, .forks = branches } });
	flowchart.add_event(a, evfl::make_action("Pose", { 1, 0 }, evfl::NONE,
		evfl::container_from(a, { { "ASCommand", evfl::string_param("DemoGetLoop") } })));
	flowchart.add_event(a, evfl::make_sub_flow("TextBox", "GetPouchContent", "GetPouchContentByActorNameForTreasureBox", 4, item));
	flowchart.add_event(a, evfl::make_action("Popup", { 2, 0 }, evfl::NONE, item));
	flowchart.add_event(a, { .name = "Join", .kind = JOIN, .join = { .next = 6 } });
	flowchart.add_event(a, evfl::make_action("After", { 3, 0 }, evfl::NONE,
		evfl::container_from(a, { { "Frames", evfl::int_param(2) } })));
	flowchart.add_event(a, evfl::make_action("OtherWait", { 3, 0 }, evfl::NONE,
		evfl::container_from(a, { { "Frames", evfl::int_param(3) } })));
	foreach (entry_name, main_event : (ushort[2]){ 0, 7 })
	{
		evfl::EntryPoint entry = evfl::new_entry_point(entry_name == 0 ? "Get" : "Other");
		entry.main_event = main_event;
		flowchart.entry_points.push(entry);
	}
	evfl::Document document = { .name = "Test", .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

<* The guard in front of event `step` (its only predecessor): asserts it asks Dm_SY_Get with the item, and goes to
   `step` when the item isn't basic; returns where a basic item goes. *>
fn ushort basic_way_past(evfl::Flowchart* flowchart, ushort step, String item_argument) @local
{
	ushort[] leading_in = flowchart.predecessors(tmem, step);
	assert(leading_in.len == 1, "%s has %d predecessors", flowchart.events[step].name, leading_in.len);
	evfl::Event* guard = flowchart.events.get_ref(leading_in[0]);
	assert(guard.kind == SUB_FLOW_SWITCH, "%s is not guarded", flowchart.events[step].name);
	assert(guard.sub_flow_switch.flowchart == "Dm_SY_Get");
	assert(guard.sub_flow_switch.entry_point == basic_pickups::IS_BASIC_ITEM_ENTRY);
	assert(guard.sub_flow_switch.params.get("ActorName")!!.argument == item_argument);
	assert(guard.sub_flow_switch.cases.len() == 2);
	assert(guard.sub_flow_switch.cases[0].value == basic_pickups::BASIC_ITEM_RETURN);
	assert(guard.sub_flow_switch.cases[1].value == basic_pickups::NOT_BASIC_ITEM_RETURN);
	assert(guard.sub_flow_switch.cases[1].event == step);
	return guard.sub_flow_switch.cases[0].event;
}

fn void basic_items_skip_the_scene_steps_of_chests_and_gifts() @test => @pool()
{
	// why: 0.9.2 report; rupees, tokens and hearts from chests and gifts played the whole item-get scene
	Progress quiet = progress::silent();
	char[] written = basic_item_scenes::skip_item_get_steps(tmem, test_scene_flow(tmem), TEST_FLOW, &quiet)!!;
	evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
	evfl::EventList events = result.events;
	ushort fanfare = result.event_by_name("Fanfare")!!;
	ushort fork = result.event_by_name("Fork")!!;
	ushort pose = result.event_by_name("Pose")!!;
	ushort text_box = result.event_by_name("TextBox")!!;
	ushort popup = result.event_by_name("Popup")!!;
	ushort after = result.event_by_name("After")!!;

	// the fanfare was the entry's first step: the entry now asks first, and a basic item goes on to the fork
	evfl::EntryPoint* get_entry = result.entry_point("Get")!!;
	assert(events[get_entry.main_event].kind == SUB_FLOW_SWITCH);
	assert(basic_way_past(result, fanfare, "ContentName") == fork);
	// the pose ended its branch: a basic item waits one frame there instead
	ushort instead_of_pose = basic_way_past(result, pose, "ContentName");
	assert(result.action_name(events.get_ref(instead_of_pose))!! == "EventWait");
	assert(events[instead_of_pose].action.next == evfl::NONE);
	// the fork's branches go through the guards
	foreach (branch : events[fork].fork.forks) assert(branch != pose && branch != text_box);
	// the text box: the item added, the popup, its auto-save; the game's own popup after it is passed (one popup)
	ushort add = basic_way_past(result, text_box, "ContentName");
	evfl::Event* add_event = events.get_ref(add);
	assert(result.actor_name(add_event)!! == "PouchSystemActor");
	assert(result.action_name(add_event)!! == "EventTriggerAddOrRemovePouchContent");
	assert(add_event.action.params.get("Actor")!!.argument == "ContentName");
	assert(add_event.action.params.get("Num")!!.integer == 1);
	assert(add_event.action.params.get("IsGetEvent")!!.boolean);
	evfl::Event* new_popup = events.get_ref(add_event.action.next);
	assert(result.action_name(new_popup)!! == "EventTriggerRequestOpenPickUpWindow");
	evfl::Event* asks_auto_save = events.get_ref(new_popup.action.next);
	assert(result.query_name(asks_auto_save)!! == "EventQueryIsAutoSavePouchContent");
	evfl::Event* auto_save = events.get_ref(asks_auto_save.switch_event.cases[0].event);
	assert(result.action_name(auto_save)!! == "EventTriggerRequestAutoSave");
	assert(auto_save.action.next == evfl::NONE && events[popup].action.next == evfl::NONE);
	// the join and what follows the scene are as before; the other entry is untouched
	assert(events[result.event_by_name("Join")!!].join.next == after);
	assert(result.entry_point("Other")!!.main_event == result.event_by_name("OtherWait")!!);
	// the entry lists the sub flow switches it now calls
	assert(get_entry.has_sub_flow_event(get_entry.main_event));

	// a flow already changed is refused
	if (catch failure = basic_item_scenes::skip_item_get_steps(tmem, written, TEST_FLOW, &quiet))
	{
		assert(failure == patchset::NOT_AS_EXPECTED);
	}
	else
	{
		assert(false, "the guards were added twice");
	}
}

fn void the_game_chests_and_gifts_skip_the_scene_for_basic_items() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("basic_item_scenes_test: extracted romfs not found, skipped");
		return;
	}
	char[] dictionary_pack = fs::read_all(mem, GAME_ROMFS +++ "/Pack/ZsDic.pack.zs")!!;
	defer alloc::free(mem, dictionary_pack);
	zstd::Context zs;
	zs.init(mem, dictionary_pack)!!;
	defer zs.free();
	foreach (scene_flow : basic_item_scenes::SCENE_FLOWS)
	{
		@pool()
		{
			char[] compressed = fs::read_all(tmem, GAME_ROMFS.tconcat("/").tconcat(scene_flow.rel))!!;
			char[] data = zs.decompress(tmem, compressed)!!.data;
			evfl::Flowchart* before = evfl::read(tmem, data)!!.flowchart;
			sz original_count = before.events.len();
			Progress quiet = progress::silent();
			char[] written = basic_item_scenes::skip_item_get_steps(tmem, data, scene_flow, &quiet)!!;
			evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
			// the game's own events are kept, in place
			assert(result.events.len() > original_count);
			for (sz index = 0; index < original_count; index++) assert(result.events[index].name == before.events[index].name);
			// every fanfare and every text box that adds the item is behind its guard
			usz guarded = 0;
			for (sz index = 0; index < original_count; index++)
			{
				evfl::Event* event = result.events.get_ref(index);
				bool is_fanfare = event.kind == ACTION
					&& result.is_action(event, "SoundSystemActor", "EventTriggerSoundStartFanfare");
				bool is_text_box = event.kind == SUB_FLOW && event.sub_flow.flowchart == "GetPouchContent"
					&& event.sub_flow.entry_point.starts_with("GetPouchContentByActorName");
				if (!is_fanfare && !is_text_box) continue;
				if (result.predecessors(tmem, (ushort)index).len == 0) continue; // unreachable in the game's own flow
				(void)basic_way_past(result, (ushort)index, scene_flow.item_argument);
				guarded++;
			}
			assert(guarded > 0, "%s: nothing guarded", scene_flow.flowchart);
		};
	}
}
