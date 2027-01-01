// Tests for goggles::generator::basic_pickups (src/generator/basic_pickups.c3).
//
// New in 0.9.2 (no Zig module to compare with). A hand-built Dm_SY_Get checks the choice and the quick get step by
// step; the romfs test runs the edit on the game's own Dm_SY_Get (skipped when the extracted romfs is missing) and
// checks that every basic item name is one of the game's actors.
module goggles::tests::generator::basic_pickups;
import goggles::generator::basic_pickups;
import goggles::generator::basebags;
import goggles::generator::patchset;
import goggles::formats::evfl;
import goggles::formats::zstd;
import goggles::core::progress;
import goggles::core::fs;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

<* One actor of the test flow, with its actions and queries. *>
struct TestActor @local
{
	String name;
	String[] actions;
	String[] queries;
}

<* A test Dm_SY_Get: the actors the quick get uses, one of each game step it copies, and two entries (the item get,
   whose first event is "OriginalStart", and CheckHeart). *>
fn char[] test_get_flow(Allocator a) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = "Dm_SY_Get";
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);
	TestActor[*] actors = {
		{ "PouchContentGuestPerformer", { "EventTriggerAddOwnToPouch", "EventTriggerGetFirstExpansionMaxNumActor",
			"EventTriggerRequestDeath", "EventPlayAS" }, { "EventQueryCheckTagOnPouchActor" } },
		{ "UISystemActor", { "EventTriggerRequestOpenPickUpWindow" }, {} },
		{ "GameSystemActor", { "EventTriggerRequestAutoSave" }, {} },
		{ "EventSystemActor", { "EventWait" }, {} },
		{ "PouchSystemActor", {}, { "EventQueryIsAutoSavePouchContent" } },
		{ "GameDataActor", {}, {} },
		{ "Player_Event", {}, {} },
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
	// actor index, action index, parameters
	flowchart.add_event(a, evfl::make_action("OriginalStart", { 3, 0 }, evfl::NONE,
		evfl::container_from(a, { { "Frames", evfl::int_param(1) } })));
	flowchart.add_event(a, evfl::make_action("HeartStart", { 3, 0 }, evfl::NONE,
		evfl::container_from(a, { { "Frames", evfl::int_param(2) } })));
	flowchart.add_event(a, evfl::make_action("Add", { 0, 0 }, evfl::NONE, null));
	flowchart.add_event(a, evfl::make_action("Expansion", { 0, 1 }, evfl::NONE, null));
	flowchart.add_event(a, evfl::make_action("Death", { 0, 2 }, evfl::NONE,
		evfl::container_from(a, { { "DeathReason", evfl::int_param(10) } })));
	flowchart.add_event(a, evfl::make_action("Turn", { 0, 3 }, evfl::NONE, evfl::container_from(a, {
		{ "ASName", evfl::string_param("Rotate_GetDemo") },
		{ "IsWaitEnd", evfl::bool_param(false) },
		{ "Partial", evfl::string_param("") },
	})));
	flowchart.add_event(a, evfl::make_action("Window", { 1, 0 }, evfl::NONE,
		evfl::container_from(a, { { "ActorName", evfl::argument_param("ActorName") } })));
	flowchart.add_event(a, evfl::make_action("Save", { 2, 0 }, evfl::NONE, null));
	foreach (index, entry_name : (String[]){ "Dm_SY_Get", "CheckHeart" })
	{
		evfl::EntryPoint entry = evfl::new_entry_point(entry_name);
		entry.main_event = (ushort)index;
		flowchart.entry_points.push(entry);
	}
	evfl::Document document = { .name = "Dm_SY_Get", .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

<* The name of the action or query an event runs, "SUB <entry>" for a sub flow call. *>
fn String step_name(evfl::Flowchart* flowchart, evfl::Event* event) @local
{
	switch (event.kind)
	{
		case ACTION: return flowchart.action_name(event)!!;
		case SWITCH: return flowchart.query_name(event)!!;
		case SUB_FLOW: return string::format(tmem, "SUB %s", event.sub_flow.entry_point);
		default: return "?";
	}
}

<* The quick get's steps from `start` to its end, following an action's next, a sub flow's next, and a switch's
   case 0 (the true case: Link on the ground, an auto-saving item). *>
fn String[] quick_steps(evfl::Flowchart* flowchart, ushort start) @local
{
	List{String} steps;
	steps.init(tmem);
	ushort current = start;
	while (current != evfl::NONE)
	{
		evfl::Event* event = flowchart.events.get_ref(current);
		steps.push(step_name(flowchart, event));
		switch (event.kind)
		{
			case ACTION: current = event.action.next;
			case SUB_FLOW: current = event.sub_flow.next;
			case SWITCH: current = event.switch_event.cases[0].event;
			default: current = evfl::NONE;
		}
	}
	return steps.array_view();
}

fn void basic_pickups_take_the_quick_get_without_the_item_get_scene() @test => @pool()
{
	// why: 0.9.2 report; rupees, tokens and hearts played the whole item-get scene
	Progress quiet = progress::silent();
	char[] written = basic_pickups::add_quick_get(tmem, test_get_flow(tmem), &quiet)!!;
	evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
	evfl::EventList events = result.events;
	evfl::EntryPoint get_entry = result.entry_points[0];
	assert(get_entry.name == "Dm_SY_Get");
	ushort original_start = result.event_by_name("OriginalStart")!!;

	// the tag: the Gold Skulltula token goes straight to the quick get, every other tag on to the checks
	evfl::Event* tag = events.get_ref(get_entry.main_event);
	assert(step_name(result, tag) == "EventQueryCheckTagOnPouchActor");
	assert(tag.switch_event.cases.len() == 5);
	ushort quick_start = tag.switch_event.cases[3].event;
	assert(events[quick_start].name == "RandoQuickGet_Vanish");
	ushort fairy_check = tag.switch_event.cases[0].event;
	foreach (index, one_case : tag.switch_event.cases)
	{
		assert(one_case.value == index);
		if (index != 3) assert(one_case.event == fairy_check);
	}

	// a fairy plays the get as before; a Piece of Heart, a Heart Container, a recovery heart or a magic jar takes the
	// quick get with the heart meter
	evfl::Event* fairy = events.get_ref(fairy_check);
	assert(step_name(result, fairy) == "EventQueryIsFairy");
	assert(fairy.switch_event.cases[0].value == 0 && fairy.switch_event.cases[0].event == original_start);
	ushort check = fairy.switch_event.cases[1].event;
	ushort quick_heart_start = evfl::NONE;
	foreach (query : (String[]){ "EventQueryIsHeartPiece", "EventQueryIsMaxLifeUpPouchContent", "EventQueryIsRecoverHeartOrMpActor" })
	{
		evfl::Event* heart = events.get_ref(check);
		assert(step_name(result, heart) == query);
		assert(heart.switch_event.params.get("ActorName")!!.argument == "ActorName");
		if (quick_heart_start == evfl::NONE) quick_heart_start = heart.switch_event.cases[0].event;
		assert(heart.switch_event.cases[0].event == quick_heart_start);
		check = heart.switch_event.cases[1].event;
	}
	assert(events[quick_heart_start].name == "RandoQuickGet_VanishHeart");

	// the game's small get (get type 0: rupees, ammo; why: the names alone never matched in the game, 0.9.2 in-game
	// test) takes the quick get; types 1-3 (equipment, bags, songs' instruments) go on to the names
	evfl::Event* small_get = events.get_ref(check);
	assert(step_name(result, small_get) == "EventQueryPouchContentGetType");
	assert(small_get.switch_event.params.get("ActorName")!!.argument == "ActorName");
	assert(small_get.switch_event.cases.len() == 4);
	assert(small_get.switch_event.cases[0].value == 0 && small_get.switch_event.cases[0].event == quick_start);
	check = small_get.switch_event.cases[1].event;
	foreach (one_case : small_get.switch_event.cases) if (one_case.value != 0) assert(one_case.event == check);

	// the kept name emptied (why: a song got after a rupee was judged by the rupee's name, 0.9.2 in-game test), the
	// got item's name kept in basebags' String64, then compared with every rupee's and ammo's name and the
	// randomizer's copies of them; the last "no" plays the get as before
	evfl::Event* clear = events.get_ref(check);
	assert(clear.action.params.get_string("GameDataName")!! == basebags::GOT_ACTOR_NAME);
	assert(clear.action.params.get_string("Value")!! == "");
	evfl::Event* keep = events.get_ref(clear.action.next);
	assert(keep.action.params.get_string("GameDataName")!! == basebags::GOT_ACTOR_NAME);
	assert(keep.action.params.get("Value")!!.argument == "ActorName");
	check = keep.action.next;
	foreach (name : basic_pickups::basic_item_names_with_copies(tmem))
	{
		evfl::Event* name_check = events.get_ref(check);
		assert(name_check.switch_event.params.get_string("GameDataName")!! == basebags::GOT_ACTOR_NAME);
		assert(name_check.switch_event.params.get_string("Value")!! == name);
		assert(name_check.switch_event.cases[0].value == 0 && name_check.switch_event.cases[0].event == quick_start);
		check = name_check.switch_event.cases[1].event;
	}
	assert(check == original_start);

	// the quick get: no pose, camera, text box or fanfare; the item added, the small popup, the pickup's end
	String[*] quick = {
		"EventPlayAS", "EventTriggerGetFirstExpansionMaxNumActor", "EventTriggerAddOwnToPouch",
		"EventTriggerRequestOpenPickUpWindow", "EventWait", "EventGoOffstageForUser", "SUB ActionGuide",
		"EventQueryCheckPlayerState", "EventTriggerRequestDeath", "EventQueryIsAutoSavePouchContent",
		"EventTriggerRequestAutoSave",
	};
	String[] steps = quick_steps(result, quick_start);
	assert(steps.len == quick.len);
	foreach (index, step : steps) assert(step == quick[index], "quick step %d: %s", index, step);
	evfl::Event* vanish = events.get_ref(quick_start);
	assert(vanish.action.params.get_string("ASName")!! == "Disappear_Common");
	assert(vanish.action.params.get("IsWaitEnd")!!.boolean == false);
	// the hearts' quick get: the heart meter between the pickup vanishing and its bag, its refill not awaited (why:
	// Link couldn't move during the refill, 0.9.2 in-game test)
	String[*] heart_meter = {
		"EventTriggerReserveRecoverOrAddHeartGauge", "EventTriggerSetDisplayHeartGauge", "EventTriggerRecoverByCureItem",
		"EventStartRecoverOrAddHeartGauge",
	};
	String[] heart_steps = quick_steps(result, quick_heart_start);
	assert(heart_steps.len == quick.len + heart_meter.len);
	assert(heart_steps[0] == "EventPlayAS");
	foreach (index, step : heart_meter) assert(heart_steps[index + 1] == step, "heart step %d: %s", index, heart_steps[index + 1]);
	foreach (index, step : heart_steps[heart_meter.len + 1..]) assert(step == quick[index + 1]);
	evfl::Event* start_meter = events.get_ref(result.event_by_name("RandoQuickGet_HeartMeterStart")!!);
	assert(start_meter.action.params.get("IsWaitEnd")!!.boolean == false);
	evfl::Event* recover = events.get_ref(result.event_by_name("RandoQuickGet_HeartRecover")!!);
	assert(recover.action.params.get("ActorName")!!.argument == "ActorName");
	// in the water or in the air: no death, straight on to the auto-save
	evfl::Event* on_ground = events.get_ref(result.event_by_name("RandoQuickGet_OnGround")!!);
	assert(on_ground.switch_event.params.get("State")!!.integer == 0);
	assert(on_ground.switch_event.cases[1].event == result.event_by_name("RandoQuickGet_IsAutoSave")!!);
	assert(events[result.event_by_name("RandoQuickGet_Death")!!].action.params.get("DeathReason")!!.integer == 10);

	// the item get lists the sub flow it now calls
	assert(get_entry.has_sub_flow_event(result.event_by_name("RandoQuickGet_ActionGuide")!!));

	// a flow that already has the quick get is refused
	if (catch failure = basic_pickups::add_quick_get(tmem, written, &quiet))
	{
		assert(failure == patchset::NOT_AS_EXPECTED);
	}
	else
	{
		assert(false, "the quick get was added twice");
	}
}

fn void the_chests_and_gifts_can_ask_whether_an_item_is_basic() @test => @pool()
{
	// why: the chests and gifts (basic_item_scenes) ask this entry before each step of their item-get scene
	Progress quiet = progress::silent();
	char[] written = basic_pickups::add_quick_get(tmem, test_get_flow(tmem), &quiet)!!;
	evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
	evfl::EventList events = result.events;
	evfl::EntryPoint* is_basic = result.entry_point(basic_pickups::IS_BASIC_ITEM_ENTRY)!!;
	ushort basic = result.event_by_name("RandoQuickGet_IsBasic_Yes")!!;
	ushort not_basic = result.event_by_name("RandoQuickGet_IsBasic_No")!!;
	assert(events[basic].kind == RETURN && events[basic].return_event.value == basic_pickups::BASIC_ITEM_RETURN);
	assert(events[not_basic].kind == RETURN && events[not_basic].return_event.value == basic_pickups::NOT_BASIC_ITEM_RETURN);
	assert(basic_pickups::BASIC_ITEM_RETURN != basic_pickups::NOT_BASIC_ITEM_RETURN);

	// a fairy is not basic; a Piece of Heart, a Heart Container, a recovery heart or a magic jar is
	evfl::Event* fairy = events.get_ref(is_basic.main_event);
	assert(step_name(result, fairy) == "EventQueryIsFairy");
	assert(fairy.switch_event.cases[0].event == not_basic);
	ushort check = fairy.switch_event.cases[1].event;
	foreach (query : (String[]){ "EventQueryIsHeartPiece", "EventQueryIsMaxLifeUpPouchContent", "EventQueryIsRecoverHeartOrMpActor" })
	{
		evfl::Event* heart = events.get_ref(check);
		assert(step_name(result, heart) == query);
		assert(heart.switch_event.cases[0].event == basic);
		check = heart.switch_event.cases[1].event;
	}
	// the game's small get (get type 0) is basic
	evfl::Event* small_get = events.get_ref(check);
	assert(step_name(result, small_get) == "EventQueryPouchContentGetType");
	assert(small_get.switch_event.cases[0].value == 0 && small_get.switch_event.cases[0].event == basic);
	check = small_get.switch_event.cases[1].event;
	// then the item's name (the kept name emptied first): every rupee, ammo and token name and the randomizer's copies
	// answer "basic", the last "no" answers "not basic"
	evfl::Event* clear = events.get_ref(check);
	assert(clear.action.params.get_string("Value")!! == "");
	evfl::Event* keep = events.get_ref(clear.action.next);
	assert(keep.action.params.get("Value")!!.argument == "ActorName");
	check = keep.action.next;
	foreach (name : basic_pickups::basic_item_names_with_copies(tmem))
	{
		evfl::Event* name_check = events.get_ref(check);
		assert(name_check.switch_event.params.get_string("Value")!! == name);
		assert(name_check.switch_event.cases[0].event == basic);
		check = name_check.switch_event.cases[1].event;
	}
	assert(check == not_basic);
	// the item get itself is as the other test checks it
	assert(result.entry_point("Dm_SY_Get")!!.main_event != is_basic.main_event);
}

fn void the_randomizer_copies_of_basic_items_are_asked_too() @test => @pool()
{
	// why: 0.9.2 in-game test; a Purple Rupee from a pot (Obj_RandoDrop_Rupee_Purple) and a Gold Skulltula's rupee
	// (Obj_RandoGS_Rupee_Green) played the whole scene
	String[] names = basic_pickups::basic_item_names_with_copies(tmem);
	foreach (String expected : { "Obj_Rupee_Purple", "Obj_RandoDrop_Rupee_Purple", "Obj_RandoGS_Rupee_Green",
		"Obj_RandoAuto_BombchuBundle_Small", "Obj_Rando_DekuNut", "Obj_RandoFall_Rupee_Gold",
		// 0.9.2 in-game test: the Business Scrub's seeds played the whole scene; a pickup of three Deku Nuts is named
		// after TBox_DekuNutBundle
		"Obj_ScrubBusinessSeed", "Obj_RandoDrop_ScrubBusinessSeed", "Obj_RandoAuto_DekuNutBundle",
		// 0.9.2 in-game test: a token in a bush, a rock, a tree or a pot still played the fanfare
		"Item_Token_Gold", "Obj_RandoAuto_Token_Gold", "Obj_RandoDrop_Token_Gold", "Obj_Rando_Token_Gold" })
	{
		bool found = false;
		foreach (name : names) if (name == expected) found = true;
		assert(found, "%s is not asked", expected);
	}
	// each once
	foreach (usz first, name : names)
	{
		for (usz second = first + 1; second < names.len; second++) assert(names[second] != name, "%s twice", name);
	}
	// no copy of something that isn't basic
	foreach (name : names) assert(!name.contains("Melody") && !name.contains("Heart"), "%s is not basic", name);
}

fn void basic_item_names_are_only_rupees_ammo_and_tokens() @test
{
	// why: a major item in the list would lose its scene
	foreach (name : basic_pickups::BASIC_ITEM_NAMES)
	{
		// the base stick and nut bags are no check's item (the game gives one for a single stick picked up); the
		// bigger bags are upgrades and keep their scene
		if (name == "Item_StickBag_Small" || name == "Item_NutBag_Small") continue;
		bool is_basic = name.contains("Rupee") || name.contains("Arrow") || name.contains("DekuSeed")
			|| name.contains("Bomb") || name.contains("DekuStick") || name.contains("DekuNut") || name.contains("ScrubBusinessSeed")
			|| name.ends_with("_Token_Gold");
		assert(is_basic, "%s is not a rupee, ammo or a token", name);
		assert(!name.contains("Bag") && !name.contains("Silver"), "%s is not a basic item", name);
	}
}

fn void the_game_get_flow_takes_the_quick_get() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("basic_pickups_test: extracted romfs not found, skipped");
		return;
	}
	// every name is one of the game's actors (a typo would never match)
	foreach (name : basic_pickups::BASIC_ITEM_NAMES)
	{
		@pool()
		{
			String pack = GAME_ROMFS.tconcat("/Pack/Actor/").tconcat(name).tconcat(".pack.zs");
			assert(fs::exists(pack), "no actor %s in the romfs", name);
		};
	}
	char[] dictionary_pack = fs::read_all(mem, GAME_ROMFS +++ "/Pack/ZsDic.pack.zs")!!;
	defer alloc::free(mem, dictionary_pack);
	zstd::Context zs;
	zs.init(mem, dictionary_pack)!!;
	defer zs.free();
	@pool()
	{
		char[] compressed = fs::read_all(tmem, GAME_ROMFS +++ "/" +++ basic_pickups::GET_FLOW_PATH)!!;
		char[] data = zs.decompress(tmem, compressed)!!.data;
		evfl::Flowchart* before = evfl::read(tmem, data)!!.flowchart;
		ushort original_start = before.entry_point("Dm_SY_Get")!!.main_event;
		sz original_count = before.events.len();
		Progress quiet = progress::silent();
		char[] written = basic_pickups::add_quick_get(tmem, data, &quiet)!!;
		evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
		evfl::EntryPoint* get_entry = result.entry_point("Dm_SY_Get")!!;
		// the game's own events are kept as they were; the get as before still starts where it did
		assert(result.events.len() > original_count);
		for (sz index = 0; index < original_count; index++) assert(result.events[index].name == before.events[index].name);
		bool[] reached = result.reach(tmem, get_entry.main_event);
		assert(reached[original_start]);
		// the token's quick get, in the game's own flow
		evfl::Event* tag = result.events.get_ref(get_entry.main_event);
		String[] steps = quick_steps(result, tag.switch_event.cases[3].event);
		assert(steps[0] == "EventPlayAS" && steps[2] == "EventTriggerAddOwnToPouch");
		assert(steps[steps.len - 1] == "EventTriggerRequestAutoSave");
		foreach (step : steps) assert(step != "EventTriggerSoundStartFanfare" && step != "SUB OpenGetWindow");
		// its calls are listed by the item get
		assert(get_entry.has_sub_flow_event(result.event_by_name("RandoQuickGet_ActionGuide")!!));
		// the hearts' quick get waits for no refill
		String[] heart_steps = quick_steps(result, result.event_by_name("RandoQuickGet_VanishHeart")!!);
		foreach (step : heart_steps) assert(step != "SUB CheckHeart");
	};
}

fn void the_game_get_without_link_takes_the_quick_get_too() @test
{
	// why: 0.9.2 in-game test; the first token, Blue and Purple Rupees and Deku Sticks still played the short get (the
	// fanfare, the camera move and the text box without Link's pose): the game plays Dm_SY_Get_WithoutPlayer when Link
	// is in the air or has no room for the camera, and only Dm_SY_Get had the quick get
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("basic_pickups_test: extracted romfs not found, skipped");
		return;
	}
	char[] dictionary_pack = fs::read_all(mem, GAME_ROMFS +++ "/Pack/ZsDic.pack.zs")!!;
	defer alloc::free(mem, dictionary_pack);
	zstd::Context zs;
	zs.init(mem, dictionary_pack)!!;
	defer zs.free();
	@pool()
	{
		char[] compressed = fs::read_all(tmem, GAME_ROMFS +++ "/" +++ basic_pickups::WITHOUT_PLAYER_FLOW_PATH)!!;
		char[] data = zs.decompress(tmem, compressed)!!.data;
		evfl::Flowchart* before = evfl::read(tmem, data)!!.flowchart;
		ushort original_start = before.entry_point(basic_pickups::WITHOUT_PLAYER_FLOWCHART)!!.main_event;
		sz original_count = before.events.len();
		Progress quiet = progress::silent();
		char[] written = basic_pickups::add_quick_get_without_player(tmem, data, &quiet)!!;
		evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
		evfl::EventList events = result.events;
		evfl::EntryPoint* entry = result.entry_point(basic_pickups::WITHOUT_PLAYER_FLOWCHART)!!;
		// the game's own events are kept; the get as before (its fanfare first) still starts where it did
		for (sz index = 0; index < original_count; index++) assert(events[index].name == before.events[index].name);
		assert(step_name(result, events.get_ref(original_start)) == "EventTriggerSoundStartFanfare");

		// the choice: the token straight to the quick get, a fairy as before, the hearts to the quick get with the meter
		evfl::Event* tag = events.get_ref(entry.main_event);
		assert(step_name(result, tag) == "EventQueryCheckTagOnPouchActor");
		ushort quick_start = tag.switch_event.cases[3].event;
		assert(events[quick_start].name == "RandoQuickGet_Vanish");
		evfl::Event* fairy = events.get_ref(tag.switch_event.cases[0].event);
		assert(step_name(result, fairy) == "EventQueryIsFairy");
		assert(fairy.switch_event.cases[0].event == original_start);
		ushort check = fairy.switch_event.cases[1].event;
		ushort quick_heart_start = events.get_ref(check).switch_event.cases[0].event;
		assert(events[quick_heart_start].name == "RandoQuickGet_VanishHeart");
		for (int heart_query = 0; heart_query < 3; heart_query++) check = events.get_ref(check).switch_event.cases[1].event;
		// the game's small get (get type 0) takes the quick get
		evfl::Event* small_get = events.get_ref(check);
		assert(step_name(result, small_get) == "EventQueryPouchContentGetType");
		assert(small_get.switch_event.cases[0].value == 0 && small_get.switch_event.cases[0].event == quick_start);
		check = small_get.switch_event.cases[1].event;
		// the kept name emptied, kept, compared with every basic name; the last "no" plays the get as before
		check = events.get_ref(events.get_ref(check).action.next).action.next;
		foreach (name : basic_pickups::basic_item_names_with_copies(tmem))
		{
			evfl::Event* name_check = events.get_ref(check);
			assert(name_check.switch_event.params.get_string("Value")!! == name);
			assert(name_check.switch_event.cases[0].event == quick_start);
			check = name_check.switch_event.cases[1].event;
		}
		assert(check == original_start);

		// the quick get: the pickup vanishes, then the get's own steps from the first bag on; no fanfare, camera move or
		// text box
		String[*] quick = {
			"EventPlayAS", "EventTriggerGetFirstExpansionMaxNumActor", "EventTriggerAddOwnToPouch",
			"EventTriggerRequestOpenPickUpWindow", "EventWait", "EventGoOffstageForUser", "SUB ActionGuide",
			"EventQueryIsAutoSavePouchContent", "EventTriggerRequestAutoSave",
		};
		String[] steps = quick_steps(result, quick_start);
		assert(steps.len == quick.len);
		foreach (index, step : steps) assert(step == quick[index], "quick step %d: %s", index, step);
		assert(events.get_ref(quick_start).action.params.get_string("ASName")!! == "Disappear_Common");
		String[] heart_steps = quick_steps(result, quick_heart_start);
		assert(heart_steps.len == quick.len + 4);
		foreach (step : heart_steps)
		{
			assert(step != "EventTriggerSoundStartFanfare" && step != "SUB OpenGetWindow" && step != "SUB CheckHeart");
		}
		// a flow that already has it is refused
		assert(!@ok(basic_pickups::add_quick_get_without_player(tmem, written, &quiet)));
	};
}
