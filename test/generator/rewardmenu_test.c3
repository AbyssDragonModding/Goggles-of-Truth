// Tests for goggles::generator::rewardmenu (src/generator/rewardmenu.c3).
//
// rewardmenu.zig has no tests of its own; these check what its code does, log line included. The flows are put in
// the patch set first (as an earlier step's output), so no game is needed. The game-flow parity test (all three flow
// patch modules against the Zig code on the extracted romfs) is in flow_rewards_parity_test.c3.
module goggles::tests::generator::rewardmenu;
import goggles::generator::rewardmenu;
import goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::evfl;
import goggles::formats::zstd;
import goggles::core::progress;

fn void keep_line(void* context, String line) @local
{
	DString* lines = context;
	lines.append(line);
	lines.append('\n');
}

<* A flow "Gift": event 0 `first_call` -> 1 `second_call` -> 2 wait; entry Start -> 0. *>
fn char[] gift_flow(Allocator a, evfl::Event first_call, evfl::Event second_call) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = "Gift";
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);
	evfl::Actor system = evfl::new_actor("EventSystemActor");
	system.params = evfl::container_from(a, { { "Who", evfl::string_param("Placeholder") } });
	system.actions.init(a);
	system.actions.push("EventWait");
	flowchart.actors.push(system);
	flowchart.add_event(a, first_call);
	flowchart.add_event(a, second_call);
	flowchart.add_event(a, evfl::make_action("Wait", { 0, 0 }, evfl::NONE, null));
	evfl::EntryPoint start = evfl::new_entry_point("Start");
	start.main_event = 0;
	flowchart.entry_points.push(start);
	evfl::Document document = { .name = "Gift", .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

fn evfl::Event hand_over_call(Allocator a, String name, String flow, String entry, String actor, ushort next) @local
{
	return evfl::make_sub_flow(name, flow, entry, next, evfl::container_from(a, { { "ActorName", evfl::string_param(actor) } }));
}

const String GIFT_REL = "Event/EventFlow/Gift.bfevfl.zs";

fn void the_menu_opens_after_each_reward_hand_over_and_a_silent_one_is_logged() @test
{
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 64 * 1024);
	defer keep_arena.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	World game_world;
	PatchSet patches;
	patches.init(&keep_arena, &scratch, &game_world);
	defer patches.free();
	Allocator a = patches.allocator;

	DString lines;
	lines.init(mem);
	defer lines.free();
	Progress log = { .context = &lines, .write_fn = &keep_line };

	// the Fire Medallion handed over (window), then the Water Medallion added and shown in two calls
	char[] flow = gift_flow(a,
		hand_over_call(a, "Give", "GetPouchContent", "GetPouchContentByActorName", "Item_Medal_Fire", 1),
		hand_over_call(a, "Show", "Dm_SY_Get", "Get", "Item_Medal_Water", 2));
	patches.emit_zs(GIFT_REL, { .data = flow, .dictionary = zstd::NO_DICTIONARY }, flow)!!;

	RewardHandOver[4] hand_overs = {
		{ .location = "Fire", .rels = { GIFT_REL }, .actor = "Item_Medal_Fire" },
		{ .location = "Water", .rels = { GIFT_REL }, .actor = "Item_Medal_Water" },
		{ .location = "Silent", .rels = { GIFT_REL }, .actor = "Item_Medal_Light" },
		// the Deku Tree's own menu: its flow is not even read
		{ .location = "Deku Tree", .rels = { "Event/EventFlow/Dm_Kokiri_0130.bfevfl.zs" }, .actor = "Item_Stone_Forest" },
	};
	assert(rewardmenu::add_menu_after_reward_hand_overs(&patches, &hand_overs, &log)!! == 2);
	assert(lines.str_view() == "note: Silent hands over Item_Medal_Light without an item window; no medallions menu after it\n");
	assert(!patches.current.has_key("Event/EventFlow/Dm_Kokiri_0130.bfevfl.zs"));

	evfl::Flowchart* result = evfl::read(a, patches.read(GIFT_REL)!!.data)!!.flowchart;
	ushort menu_actor = result.find_actor("UISystemActor")!!;
	// modelled on EventSystemActor
	assert(result.actors[menu_actor].params.is_string("Who", "Placeholder"));
	// Give -> menu -> Show -> menu -> Wait; both menus are named Rando_RewardMenu0 (numbered per flow and reward)
	evfl::Event* first_menu = result.events.get_ref(result.events[0].next()!!);
	assert(first_menu.name == "Rando_RewardMenu0");
	assert(result.is_action(first_menu, "UISystemActor", "EventOpenPerformanceImportantMenu"));
	evfl::Param wait_end = first_menu.action.params.get("IsWaitEnd")!!;
	assert(wait_end.kind == BOOL && wait_end.boolean);
	assert(first_menu.action.next == 1);
	evfl::Event* second_menu = result.events.get_ref(result.events[1].next()!!);
	assert(second_menu.name == "Rando_RewardMenu0" && second_menu.action.next == 2);
	assert(result.events.len() == 5);
	assert(patches.original_length.get(GIFT_REL)!! == flow.len);
}

fn void a_reward_shown_in_its_own_window_call_gets_the_menu_after_the_window_only() @test
{
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 64 * 1024);
	defer keep_arena.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	World game_world;
	PatchSet patches;
	patches.init(&keep_arena, &scratch, &game_world);
	defer patches.free();
	Allocator a = patches.allocator;
	Progress quiet = progress::silent();

	// added silently, then its window shown (as npcrewards leaves the Deku Tree's scene)
	char[] flow = gift_flow(a,
		hand_over_call(a, "Add", "GetPouchContent", "GetPouchContentByActorName", "Item_Stone_Water", 1),
		hand_over_call(a, "Window", "GetPouchContent", "DisplayGetByActorName", "Item_Stone_Water", 2));
	patches.emit_zs(GIFT_REL, { .data = flow, .dictionary = zstd::NO_DICTIONARY }, flow)!!;
	RewardHandOver[1] hand_overs = { { .location = "Zora", .rels = { GIFT_REL }, .actor = "Item_Stone_Water" } };
	assert(rewardmenu::add_menu_after_reward_hand_overs(&patches, &hand_overs, &quiet)!! == 1);
	evfl::Flowchart* result = evfl::read(a, patches.read(GIFT_REL)!!.data)!!.flowchart;
	assert(result.events[0].next()!! == 1);
	assert(result.events[result.events[1].next()!!].name == "Rando_RewardMenu0");

	// a flow that doesn't read is refused with Zig's message (the flow's name, not its path)
	patches.emit_zs("Event/EventFlow/Broken.bfevfl.zs", { .data = "junk", .dictionary = zstd::NO_DICTIONARY }, "junk")!!;
	RewardHandOver[1] broken = { { .location = "Broken", .rels = { "Event/EventFlow/Broken.bfevfl.zs" }, .actor = "Item_X" } };
	assert(@catch(rewardmenu::add_menu_after_reward_hand_overs(&patches, &broken, &quiet)) == patchset::NOT_AS_EXPECTED);
	assert(quiet.failure_message() == "Broken is not a readable event flow");
}

fn void flow_names_are_the_file_name_up_to_its_first_dot() @test
{
	assert(rewardmenu::flow_name_of("Event/EventFlow/Dm_Awake_Fire_Get.bfevfl.zs") == "Dm_Awake_Fire_Get");
	assert(rewardmenu::flow_name_of("NoDots") == "NoDots");
	assert(rewardmenu::flow_name_of("a.b/c") == "c");
}
