// Event-flow edits that shorten the start of the game and chest openings. Translated from
// src/generator/faststart.zig (Zig reference 0.8.9).
//
// Each edit checks the native structure it changes, refuses anything it does not recognise (patchset::NOT_AS_EXPECTED,
// with the reason in the Progress failure message), and reads its result back.
//
// - opening_without_movie, complete_deku_meeting: ported from Clawshot (https://github.com/hiKareeem/Clawshot,
//   src/clawshot/patch/gamedata.py and patch/mido.py, data/fast_start.toml), MIT License, Copyright (c) 2026
//   Kareem Albaba and the Clawshot contributors.
// - quick_chest: ported from OotrR (https://github.com/Mozencaz/OotrR, src/oot_rando/patching/qol_patches.py), MIT
//   License, Copyright (c) 2026 Mozencaz.
//
// (The Python version also had quick_small_chest, which nothing called; it is not ported.)
//
// Memory: as in Zig, nothing is freed piece by piece. Pass the step's scratch allocator (or a patch set's
// `file_arena()`): the document, the new events, their parameters and the written bytes all live in it. The input
// bytes must outlive the result's use only until `write_back` has copied them (the result is its own allocation).
module goggles::generator::faststart;
import goggles::formats::evfl, goggles::generator::flows, goggles::generator::patchset, goggles::core::progress;
import goggles::core::bytes;

alias Flowchart @local = evfl::Flowchart;
alias Event @local = evfl::Event;
alias Container @local = evfl::Container;
alias Param @local = evfl::Param;
alias EntryPoint @local = evfl::EntryPoint;
alias Case @local = evfl::Case;

const ushort NONE @local = evfl::NONE;

// --- Skip the opening movie ---------------------------------------------------------------------------------
// OpeningEvent:Opening_LoadingKokiriForest plays the movie (EventSystemActor.EventTransition Dm_Kokiri_0000: the
// narrated prologue, the Deku Tree's dream, Navi's flight) while Kokiri Forest loads, then waits on
// GameSystemActor.EventQueryBancChangeIsLoaded, whose only case (1) fades in. The entry now starts at that query
// and the movie's event becomes its case 0: a one-frame wait back to the query, so the flow still waits for the
// load the movie used to cover. Navi waking Link still plays.
const String OPENING_FLOW = "Event/EventFlow/OpeningEvent.bfevfl.zs";
const String OPENING_LOADING_ENTRY @local = "Opening_LoadingKokiriForest";
const String OPENING_MOVIE @local = "Dm_Kokiri_0000";

<*
 The opening flow without its movie (see above). Zig: openingWithoutMovie.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn char[]? opening_without_movie(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = evfl::read(allocator, data)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "OpeningEvent", progress)!;

	EntryPoint* loading_entry = null;
	usz loading_entry_count = 0;
	foreach (&entry : flowchart.entry_points)
	{
		if (entry.name != OPENING_LOADING_ENTRY) continue;
		loading_entry = entry;
		loading_entry_count++;
	}
	if (loading_entry_count != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "expected one %s entry, found %d", OPENING_LOADING_ENTRY,
			loading_entry_count)~;
	}
	ushort movie_index = loading_entry.main_event;
	Event*? movie = flowchart.event(movie_index);
	if (catch movie)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the opening's start is not the expected movie + load check")~;
	}
	ushort query_index = movie.kind == ACTION ? movie.action.next : NONE;
	Event* query = flowchart.event(query_index) ?? null;

	if (!is_movie_then_load_check(flowchart, movie, query))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the opening's start is not the expected movie + load check")~;
	}

	// nothing else may lead into the movie's event
	foreach (&event : flowchart.events)
	{
		if (event.leads_to(movie_index))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the movie's event is also reached from %s", event.name)~;
		}
	}
	foreach (&entry : flowchart.entry_points)
	{
		if (entry == loading_entry) continue;
		if (entry.main_event == movie_index || entry.has_sub_flow_event(movie_index))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the movie's event is also reached from %s", entry.name)~;
		}
	}
	if (loading_entry.has_sub_flow_event(movie_index))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the movie's event is a sub flow call")~;
	}

	ushort actor_index = query.switch_event.actor;
	// is_movie_then_load_check made sure the query's actor has EventWait
	ushort wait_action = (ushort)flows::index_of(flowchart.actors.get_ref(actor_index).actions.array_view(), "EventWait")!!;
	*flowchart.events.get_ref(movie_index) = evfl::make_action("RandoWaitForKokiriForest", { actor_index, wait_action },
		query_index, evfl::container_from(allocator, {
			{ "Frames", evfl::int_param(1) },
			{ "IsWaitEnd", evfl::bool_param(true) },
		}));
	// the query is still at query_index
	evfl::CaseList* cases = &flowchart.events.get_ref(query_index).switch_event.cases;
	cases.insert_at(0, { .value = 0, .event = movie_index });
	loading_entry.main_event = query_index;
	return flows::write_back(allocator, &document, "OpeningEvent", progress);
}

<* The opening's start as the game has it: the movie (EventSystemActor.EventTransition Dm_Kokiri_0000) leading to a
   parameterless GameSystemActor.EventQueryBancChangeIsLoaded with one case (1), whose actor has EventWait. *>
fn bool is_movie_then_load_check(Flowchart* flowchart, Event* movie, Event* query) @local
{
	if (!flowchart.is_action(movie, "EventSystemActor", "EventTransition")) return false;
	Container* movie_params = movie.params();
	if (movie_params == null || !movie_params.is_string("EventName", OPENING_MOVIE)) return false;
	if (query == null) return false;
	if (!flowchart.is_query(query, "GameSystemActor", "EventQueryBancChangeIsLoaded")) return false;
	if (query.params() != null) return false;
	evfl::CaseList cases = query.switch_event.cases;
	if (cases.len() != 1 || cases[0].value != 1) return false;
	evfl::Actor actor = flowchart.actors[query.switch_event.actor];
	return flows::contains(actor.actions.array_view(), "EventWait");
}

// --- New game starts outside, in front of the Kokiri Shop (every seed) -------------------------------------
// Sequence/Opening runs OpeningEvent:Opening_Introduction once on a new save. It fades to black, sets Meet_DekuTree
// Step01, pins the terrain at the Deku Tree, points the event camera there, waits 75 frames and plays Dm_Kokiri_0030:
// Navi's flight through the forest to Link's bed and Navi waking him (a 12,544-frame timeline). Its load was the long
// black screen after "New Game". As in the N64 randomizer, a new game now starts outside: after Step01 the terrain is
// pinned at the spawn, Link and Navi are warped in front of the shop, the flow waits a moment for the area, fades in
// (the native fade used after the scene), and continues with the native tail (in-game BGM, Navi counted as talked to,
// the autosave). Saria's wake-up (gamedata.saria_intro) and the scene itself count as seen, so the house door is open.
// Spawn: an NPC's standing anchor on the ground in front of the shop door, facing the door. YAngle 0 faces +Z.
const double[3] SHOP_SPAWN @local = { 2.237, 110.754, -11.235 };
const float SHOP_SPAWN_ANGLE @local = 205.0f;
const double[3] NAVI_OFFSET @local = { 0.6, 1.0, 0.4 };
const String WAKE_SCENE @local = "Dm_Kokiri_0030";

<*
 The opening flow with a new game starting outside the Kokiri Shop (see above). Zig: startOutside.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn char[]? start_outside(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = evfl::read(allocator, data)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "OpeningEvent", progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with("RandoStartOutside"))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the new-game start was already changed")~;
		}
	}

	ushort step = flows::find_one_action(flowchart, "ChallengeSystemActor", "EventExecuteProgressChallengeStep", {
		{ "ChallengeName", evfl::string_param("Meet_DekuTree") },
	}, progress)!;
	ushort pin = flows::find_one_action(flowchart, "TerrainSystemActor", "EventTerrainPinResource", {}, progress)!;
	ushort scene = flows::find_one_action(flowchart, "EventSystemActor", "EventTransition", {
		{ "EventName", evfl::string_param(WAKE_SCENE) },
	}, progress)!;
	ushort fade_in = flows::find_one_action(flowchart, "UISystemActor", "EventEventFadeIn", {
		{ "Length", evfl::int_param(1) },
		{ "IsNoPlayAnime", evfl::bool_param(false) },
	}, progress)!;
	ushort bgm_query;
	usz bgm_query_count = 0;
	foreach (event_index, &event : flowchart.events)
	{
		if (event.kind != SWITCH) continue;
		String? query_name = flowchart.query_name(event);
		if (catch query_name) continue;
		if (query_name == "EventQueryIsInGameBgmSuspend")
		{
			bgm_query = (ushort)event_index;
			bgm_query_count++;
		}
	}
	// Zig compares the optional next() with the index: no next (not possible for these actions) is "not equal"
	if (next_or_none(flowchart.events.get_ref(step)) != pin || bgm_query_count != 1
		|| next_or_none(flowchart.events.get_ref(fade_in)) != bgm_query)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the opening's introduction is not in the expected order")~;
	}

	// nothing else may lead into the part that is cut out (the camera, the wait and the scene)
	sz event_count = flowchart.events.len();
	bool[] cut = alloc::new_array(allocator, bool, event_count);
	// pin is an action event (find_one_action), so it has a next
	ushort walk = flowchart.events.get_ref(pin).next()!!;
	while (walk != scene)
	{
		if (walk >= event_count || cut[walk] || flowchart.events[walk].kind != ACTION)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "unexpected events between the terrain pin and %s", WAKE_SCENE)~;
		}
		cut[walk] = true;
		walk = flowchart.events.get_ref(walk).next()!!; // an action event (checked just above)
	}
	cut[scene] = true;
	foreach (event_index, &event : flowchart.events)
	{
		if (event_index == pin || cut[event_index]) continue;
		foreach (target, is_cut : cut)
		{
			if (is_cut && event.leads_to((ushort)target))
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "the wake-up scene is also reached from %s", event.name)~;
			}
		}
	}
	foreach (entry : flowchart.entry_points)
	{
		if (entry.main_event < cut.len && cut[entry.main_event])
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the wake-up scene is also reached from %s", entry.name)~;
		}
		foreach (sub_flow_event : entry.sub_flow_events)
		{
			if (sub_flow_event < cut.len && cut[sub_flow_event])
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "the wake-up scene is also reached from %s", entry.name)~;
			}
		}
	}

	// the file stores binary32: the positions are the f32 of the sums (done in f64), as they read back
	float[] navi_position = alloc::new_array(allocator, float, 3);
	float[] spawn_position = alloc::new_array(allocator, float, 3);
	for (usz axis = 0; axis < 3; axis++)
	{
		navi_position[axis] = (float)(SHOP_SPAWN[axis] + NAVI_OFFSET[axis]);
		spawn_position[axis] = (float)SHOP_SPAWN[axis];
	}

	ushort[2] wait_action = flows::require_action(flowchart, allocator, "EventSystemActor", "EventWait", progress)!;
	ushort wait = flowchart.add_event(allocator, evfl::make_action("RandoStartOutside_Wait", wait_action, fade_in,
		evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "Frames", evfl::int_param(30) },
		})));
	ushort[2] navi_action = flows::require_action(flowchart, allocator, "Npc_Navi",
		"EventTriggerNaviWarpToTargetPosAndRot", progress)!;
	ushort navi = flowchart.add_event(allocator, evfl::make_action("RandoStartOutside_Navi", navi_action, wait,
		evfl::container_from(allocator, {
			{ "Position", evfl::float_array_param(navi_position) },
			{ "ClothWarpMode", evfl::int_param(-1) },
			{ "YAngle", evfl::float_param(SHOP_SPAWN_ANGLE) },
		})));
	ushort[2] link_action = flows::require_action(flowchart, allocator, "Player_Event",
		"EventPlayerWarpToTargetPosAndRot", progress)!;
	ushort link = flowchart.add_event(allocator, evfl::make_action("RandoStartOutside_Link", link_action, navi,
		evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "UseDemoWait", evfl::bool_param(true) },
			{ "YAngle", evfl::float_param(SHOP_SPAWN_ANGLE) },
			{ "Position", evfl::float_array_param(spawn_position) },
			{ "ASCommand", evfl::string_param("EvtWait") },
		})));

	Event* pin_event = flowchart.events.get_ref(pin);
	Container* old_params = pin_event.params();
	if (old_params == null || (old_params.get("Position") ?? evfl::int_param(0)).kind != FLOAT_ARRAY)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the opening's terrain pin has no position")~;
	}
	Container* params = old_params.clone(allocator);
	params.put(allocator, "Position", evfl::float_array_param(spawn_position));
	pin_event.action.params = params;
	pin_event.action.next = link;
	// the cut events stay in the file, unreachable; the wake-up scene's own event loses its target
	return flows::write_back(allocator, &document, "OpeningEvent (start outside)", progress);
}

<* An event's next link, or NONE for kinds without one (Zig's null, which never equals an event index below
   NONE, the only values it is compared with here). *>
fn ushort next_or_none(Event* event) @local => event.next() ?? NONE;

// --- Start items given by the game's own pouch action -------------------------------------------------------
// Most start items (Skip Child Zelda) are save-data defaults: IsGet.<item> and the PouchData count. That isn't
// enough for an ocarina: the pouch action the game's own scenes use (PouchSystemActor
// EventTriggerAddOrRemovePouchContent) also records which ocarina Link holds. With only the flags, the ocarina was in
// the menu but couldn't be played (seed 3LETP69LQZ). These items are added by that same action, silently, at the end
// of OpeningEvent:Opening_Introduction (it runs once on every new save), just before its autosave.
// Any other start item that a save default can't hold (bags, ammo, rupees, hearts, medallions, tokens...) is handed
// over there too, after the silent adds, by the gift call the game's NPC and check flows use
// (GetPouchContent:GetPouchContentByActorName, which shows the item's window), so a start check can hold any item.
const String START_ITEM_FLOW = OPENING_FLOW;
const String GIFT_FLOW = "GetPouchContent";
const String GIFT_ENTRY = "GetPouchContentByActorName";
const String START_ITEM_ENTRY @local = "Opening_Introduction";
<* Start items that need the pouch action (an ocarina). *>
const String[*] START_BY_EVENT = { "Item_Ocarina_Fairy", "Item_Ocarina_Time" };

// (0.7.4 to 0.8.5: the base Deku Seed bag and quiver were given on every new save here; they now come with the
// Slingshot and the Bow, basebags.zig)

<*
 OpeningEvent with `actors` added to the pouch (one each), then `gifts` handed over (one each, with their item
 window), just before the opening's autosave. The names are stored in the flow as given: they must outlive the
 document. Zig: giveAtStart.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn char[]? give_at_start(Allocator allocator, char[] data, String[] actors, String[] gifts, Progress* progress)
{
	evfl::Document document = evfl::read(allocator, data)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "OpeningEvent", progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with("RandoStartItem"))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "start items already added")~;
		}
	}
	if (!@ok(flowchart.entry_point(START_ITEM_ENTRY)))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s entry not found", START_ITEM_ENTRY)~;
	}

	ushort autosave;
	usz autosave_count = 0;
	foreach (event_index, &event : flowchart.events)
	{
		if (flowchart.is_action(event, "GameSystemActor", "EventTriggerRequestAutoSave"))
		{
			autosave = (ushort)event_index;
			autosave_count++;
		}
	}
	if (autosave_count != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "expected one autosave in the opening, found %d", autosave_count)~;
	}
	ushort[] before_autosave = flowchart.predecessors(allocator, autosave);
	bool entry_reaches_autosave = false;
	foreach (entry : flowchart.entry_points)
	{
		if (entry.main_event == autosave || entry.has_sub_flow_event(autosave)) entry_reaches_autosave = true;
	}
	if (before_autosave.len != 1 || flowchart.events[before_autosave[0]].kind != ACTION || entry_reaches_autosave)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the opening's autosave is not reached by one event")~;
	}

	// built back to front, so the chain runs items 0, 1, ..., then gifts 0, 1, ..., then the autosave
	ushort next = autosave;
	evfl::EventIndexList added_calls;
	added_calls.init(allocator, initial_capacity: 0);
	for (usz gift_index = gifts.len; gift_index > 0;)
	{
		gift_index--;
		String name = string::format(allocator, "RandoStartGift%d", gift_index);
		next = flowchart.add_event(allocator, evfl::make_sub_flow(name, GIFT_FLOW, GIFT_ENTRY, next,
			evfl::container_from(allocator, {
				{ "ActorName", evfl::string_param(gifts[gift_index]) },
			})));
		added_calls.push(next);
	}
	if (actors.len > 0)
	{
		ushort? base_index = flowchart.find_actor("GameSystemActor");
		if (catch base_index)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "GameSystemActor not in OpeningEvent")~;
		}
		if (!@ok(flowchart.find_actor("PouchSystemActor")))
		{
			Container* base_params = flowchart.actors[base_index].params;
			evfl::Actor pouch = evfl::new_actor("PouchSystemActor");
			pouch.params = base_params ? base_params.clone(allocator) : evfl::new_container(allocator);
			if (!flowchart.actors.is_initialized()) flowchart.actors.init(allocator, initial_capacity: 0);
			flowchart.actors.push(pouch);
		}
		// PouchSystemActor (no secondary name) is there now, so the lookup cannot fail
		ushort[2] pouch_action = flowchart.action_index(allocator, "PouchSystemActor",
			"EventTriggerAddOrRemovePouchContent")!!;
		for (usz actor_index = actors.len; actor_index > 0;)
		{
			actor_index--;
			String name = string::format(allocator, "RandoStartItem%d", actor_index);
			next = flowchart.add_event(allocator, evfl::make_action(name, pouch_action, next,
				evfl::container_from(allocator, {
					{ "Num", evfl::int_param(1) },
					{ "IsEquipDIrect", evfl::bool_param(false) },
					{ "IsSetMessageTargetActorName", evfl::bool_param(false) },
					{ "Actor", evfl::string_param(actors[actor_index]) },
					{ "IsGetEvent", evfl::bool_param(false) },
				})));
		}
	}
	flowchart.events.get_ref(before_autosave[0]).action.next = next;
	// an entry point lists the sub flow calls it reaches; a missing one hung the game (Clawshot round 13)
	flows::list_reached_calls(allocator, flowchart, added_calls.array_view());
	return flows::write_back(allocator, &document, "OpeningEvent (start items)", progress);
}

// --- Skip the Great Deku Tree's arrival talk, Mido kept ----------------------------------------------------
// With Mido still blocking, the talk's state (Dm_Kokiri_0070 seen, Meet_DekuTree Complete, Get_StoneOfForest
// GoInside, the mouth open) is set at the end of Mido's own sword-and-shield clear, after his native steps. Setting it
// on a new save instead picks the wrong Mido schedule (Clawshot round 13). With Mido gone (Open Forest), the same
// values are plain new-save values (gamedata.deku_tree_talk_flags).
const String MIDO_FLOW = "Event/EventFlow/Npc_Kokiri_Mido_Child.bfevfl.zs";
const String MIDO_BLOCKER @local = "KokiriForest_Npc_Kokiri_Mido_Child_Blocker";
const String SEEN_TREE @local = "HavePlayedEvent.Dm_Kokiri_0070";
const String MOUTH_OPEN @local = "KokiriForest_Meet_DekuTree_OpenDekuTreeMouth";

<* Mido's clear steps by name: clear the blocker flag, end the blocker AI, two flag sets, the challenge step. *>
const String[5] MIDO_CLEAR_STEP_NAMES @local = { "Event26", "Event32", "Event33", "Event48", "Event0" };

<*
 Mido's flow with the Great Deku Tree's arrival talk counted as done at the end of his clear (see above).
 Zig: completeDekuMeeting.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn char[]? complete_deku_meeting(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = evfl::read(allocator, data)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "Npc_Kokiri_Mido_Child", progress)!;
	ushort[5] step_indices;
	foreach (position, name : MIDO_CLEAR_STEP_NAMES)
	{
		ushort? found = flowchart.event_by_name(name);
		if (catch found) return progress.fail(patchset::NOT_AS_EXPECTED, "Mido's clear steps not found")~;
		step_indices[position] = found;
	}

	Container* expected_clear = evfl::container_from(allocator, {
		{ "Index", evfl::int_param(-1) },
		{ "GameDataName", evfl::string_param(MIDO_BLOCKER) },
		{ "Value", evfl::bool_param(false) },
	});
	Container* expected_step = evfl::container_from(allocator, {
		{ "ChallengeName", evfl::string_param("Meet_DekuTree") },
		{ "IsWaitEnd", evfl::bool_param(true) },
		{ "IsIgnoreChallengeProgressUI", evfl::bool_param(false) },
		{ "StepName", evfl::string_param("Step03") },
		{ "IsIgnoreCompletedChallenge", evfl::bool_param(false) },
	});
	if (!are_mido_clear_steps(flowchart, step_indices, expected_clear, expected_step))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Mido's clear steps are not the expected ones")~;
	}

	evfl::ActionEvent clear = flowchart.events[step_indices[0]].action;
	evfl::ActionEvent step = flowchart.events[step_indices[4]].action;
	ushort[2] clear_action = { clear.actor, clear.action };
	ushort[2] step_action = { step.actor, step.action };
	Container* step_params = step.params;
	Container* go_inside = step_params.clone(allocator);
	go_inside.put(allocator, "ChallengeName", evfl::string_param("Get_StoneOfForest"));
	go_inside.put(allocator, "StepName", evfl::string_param("GoInside"));
	ushort first = (ushort)flowchart.events.len();
	flowchart.add_event(allocator, evfl::make_action("RandoDekuSeen", clear_action, step_indices[4],
		evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(SEEN_TREE) },
			{ "Index", evfl::int_param(-1) },
			{ "Value", evfl::bool_param(true) },
		})));
	flowchart.add_event(allocator, evfl::make_action("RandoDekuGoInside", step_action, first + 2, go_inside));
	flowchart.add_event(allocator, evfl::make_action("RandoDekuMouth", clear_action, NONE,
		evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(MOUTH_OPEN) },
			{ "Index", evfl::int_param(-1) },
			{ "Value", evfl::bool_param(true) },
		})));
	// the list may have moved: index again
	flowchart.events.get_ref(step_indices[3]).action.next = first;
	Container* complete = step_params.clone(allocator);
	complete.put(allocator, "StepName", evfl::string_param("Complete"));
	Event* challenge_step = flowchart.events.get_ref(step_indices[4]);
	challenge_step.action.params = complete;
	challenge_step.action.next = first + 1;
	return flows::write_back(allocator, &document, "Npc_Kokiri_Mido_Child", progress);
}

<* Mido's clear steps as the game has them: clear (GameDataActor.EventTriggerSetGameDataBool, the blocker flag off)
   -> end (Npc_Kokiri_Mido_Child.EventNpcBlockerEndBlockerAI) -> two more flag sets of the same action -> the
   Meet_DekuTree Step03 challenge step, which ends the flow. *>
fn bool are_mido_clear_steps(Flowchart* flowchart, ushort[5] step_indices, Container* expected_clear,
	Container* expected_step) @local
{
	foreach (event_index : step_indices)
	{
		if (flowchart.events[event_index].kind != ACTION) return false;
	}
	Event* clear = flowchart.events.get_ref(step_indices[0]);
	Event* end = flowchart.events.get_ref(step_indices[1]);
	Event* step = flowchart.events.get_ref(step_indices[4]);
	evfl::ActionEvent clear_action = clear.action;
	if (clear_action.params == null || !clear_action.params.loose_equals(expected_clear)) return false;
	if (clear_action.next != step_indices[1]) return false;
	if (!flowchart.is_action(clear, "GameDataActor", "EventTriggerSetGameDataBool")) return false;
	if (!flowchart.is_action(end, "Npc_Kokiri_Mido_Child", "EventNpcBlockerEndBlockerAI")) return false;
	if (end.action.next != step_indices[2]) return false;
	evfl::ActionEvent first_flag = flowchart.events[step_indices[2]].action;
	evfl::ActionEvent second_flag = flowchart.events[step_indices[3]].action;
	if (first_flag.actor != clear_action.actor || first_flag.action != clear_action.action) return false;
	if (first_flag.next != step_indices[3]) return false;
	if (second_flag.actor != clear_action.actor || second_flag.action != clear_action.action) return false;
	if (second_flag.next != step_indices[4]) return false;
	if (!flowchart.is_action(step, "ChallengeSystemActor", "EventExecuteProgressChallengeStep")) return false;
	evfl::ActionEvent step_action = step.action;
	if (step_action.params == null || !step_action.params.loose_equals(expected_step)) return false;
	return step_action.next == NONE;
}

// --- Chests without cutscene -----------------------------------------------------------------------------
// Big chests (Dm_SY_Treasurebox, also used by the scripted chests): Success_ plays the fanfare ->
// /Success_PlayerPerform (camera, Link's kick, item shown rotating, a 473-frame wait) -> a 90-frame wait ->
// /Success_AddContent (item added, get window) -> /Success_Leave (opened flag, auto-save). The quick version calls the
// chest's own /Open (lid only, not awaited) instead, then Link holds the item up (the vanilla item-get pose) while it
// is added, and the fanfare starts without its intro.
const String CHEST_FLOW = "Event/EventFlow/Dm_SY_Treasurebox.bfevfl.zs";
const String[2] CHEST_LID_ANIMATIONS @local = { "FrontOpen", "FrontOpen_Adult" };

<* One added step of the item-get pose: the actor and action it runs, and its parameters. Zig: Step + params. *>
struct ShowItemStep @local
{
	String actor;
	String action;
	Container* params;
}

const sz SHOW_ITEM_STEP_COUNT @local = 5;

<* Link holds the item up: create the shown item, the item-get pose, show it, wait, then (the last one) hide it. *>
fn ShowItemStep[SHOW_ITEM_STEP_COUNT] show_item_steps(Allocator allocator) @local
{
	float[] zero_position = alloc::new_array(allocator, float, 3); // zeroed
	return {
		{ "Player_Event", "EventCreateShowItemFromActorFileName", evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "Actor", evfl::argument_param("ContentName") },
		}) },
		{ "Player_Event", "EventPlayerPlayASForFlowchart", evfl::container_from(allocator, {
			{ "UseAnmDriven", evfl::bool_param(false) },
			{ "KeepOneTimeAnm", evfl::bool_param(false) },
			{ "IsWaitEnd", evfl::bool_param(false) },
			{ "ASCommand", evfl::string_param("DemoGet") },
			{ "IsAllSlot", evfl::bool_param(true) },
			{ "ForceFadeFrame", evfl::float_param(0.0f) },
			{ "ClothWarpMode", evfl::int_param(-1) },
		}) },
		{ "Player_Event", "EventIgnitionShowItem", evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "ItemPos", evfl::float_array_param(zero_position) },
			{ "IsScale", evfl::bool_param(false) },
			{ "CreateTime", evfl::float_param(0.0f) },
			{ "IsInvalidateShadow", evfl::bool_param(true) },
			{ "IsAsPlay", evfl::bool_param(true) },
			{ "ASCommand", evfl::string_param("Rotate_GetDemo") },
		}) },
		{ "EventSystemActor", "EventWait", evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "Frames", evfl::int_param(40) },
		}) },
		// the last one hides the item again
		{ "Player_Event", "EventDeleteShowItem", evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "IsFadeOut", evfl::bool_param(false) },
			{ "IsScaleOut", evfl::bool_param(false) },
			{ "ChangeVisibleOffWithRequestDelete", evfl::bool_param(false) },
		}) },
	};
}

<*
 The big chest flow without its cutscene (see above). Zig: quickChest.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn char[]? quick_chest(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = evfl::read(allocator, data)!;
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart in Dm_SY_Treasurebox")~;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with("RandoQuickChest"))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "big chest flow already changed")~;
		}
	}
	EntryPoint*? entry = flowchart.entry_point("Success_");
	if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "no Success_ entry")~;
	Event*? start = flowchart.event(entry.main_event);
	if (catch start) return progress.fail(patchset::NOT_AS_EXPECTED, "unexpected big chest start")~;
	if (start.kind != SWITCH || start.switch_event.cases.len() == 0 || start.switch_event.cases[0].value != 0)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "unexpected big chest start")~;
	}
	ushort fanfare_index = start.switch_event.cases[0].event;
	String bad_steps = "unexpected big chest steps";
	Event* fanfare = flowchart.event(fanfare_index) ?? null;
	if (fanfare == null || fanfare.kind != ACTION) return progress.fail(patchset::NOT_AS_EXPECTED, bad_steps)~;
	ushort perform_index = fanfare.action.next;
	Event* perform = flowchart.event(perform_index) ?? null;
	if (perform == null || perform.kind != SUB_FLOW) return progress.fail(patchset::NOT_AS_EXPECTED, bad_steps)~;
	Event* wait = flowchart.event(perform.sub_flow.next) ?? null;
	if (wait == null || wait.kind != ACTION) return progress.fail(patchset::NOT_AS_EXPECTED, bad_steps)~;
	ushort add_index = wait.action.next;
	Event* add = flowchart.event(add_index) ?? null;
	if (add == null || add.kind != SUB_FLOW) return progress.fail(patchset::NOT_AS_EXPECTED, bad_steps)~;
	ushort leave_index = add.sub_flow.next;
	Event* leave = flowchart.event(leave_index) ?? null;
	if (leave == null) return progress.fail(patchset::NOT_AS_EXPECTED, bad_steps)~;
	Container* perform_params = perform.sub_flow.params;
	bool is_expected_chest = perform.sub_flow.entry_point == "Success_PlayerPerform"
		&& perform.sub_flow.flowchart.len == 0
		&& (flowchart.action_name(wait) ?? "") == "EventWait"
		&& add.sub_flow.entry_point == "Success_AddContent"
		&& leave.kind == SUB_FLOW && leave.sub_flow.entry_point == "Success_Leave"
		&& perform_params != null && perform_params.is_string("ContentName", "ContentName")
		&& @ok(flowchart.entry_point("Open"));
	if (!is_expected_chest) return progress.fail(patchset::NOT_AS_EXPECTED, bad_steps)~;
	Container* fanfare_params = fanfare.action.params;
	if ((flowchart.action_name(fanfare) ?? "") != "EventTriggerSoundStartFanfare" || fanfare_params == null
		|| !is_bool_true(fanfare_params, "IsEnableIntro"))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "unexpected big chest fanfare")~;
	}
	fanfare_params.put(allocator, "IsEnableIntro", evfl::bool_param(false));

	ShowItemStep[SHOW_ITEM_STEP_COUNT] steps = show_item_steps(allocator);
	ushort first = (ushort)flowchart.events.len();
	foreach (step_number, step : steps)
	{
		ushort[2] actor_action = flows::require_action(flowchart, allocator, step.actor, step.action, progress)!;
		String name = step_number < SHOW_ITEM_STEP_COUNT - 1
			? string::format(allocator, "RandoQuickChestShow_%d", step_number)
			: "RandoQuickChestHide";
		flowchart.add_event(allocator, evfl::make_action(name, actor_action, NONE, step.params));
	}
	ushort pose_count = (ushort)SHOW_ITEM_STEP_COUNT - 1;
	ushort hide = first + pose_count;
	for (ushort pose = 0; pose + 1 < pose_count; pose++)
	{
		flowchart.events.get_ref((ushort)(first + pose)).action.next = first + pose + 1;
	}
	flowchart.events.get_ref((ushort)(first + pose_count - 1)).action.next = add_index;
	flowchart.events.get_ref(add_index).sub_flow.next = hide;
	flowchart.events.get_ref(hide).action.next = leave_index;
	evfl::SubFlowEvent* chest_open = &flowchart.events.get_ref(perform_index).sub_flow;
	chest_open.entry_point = "Open";
	chest_open.params = null;
	chest_open.next = first;

	// the lid animation is timed on the whole performance; /Open waits for it, so Link would stand frozen
	bool[2] found_lid = { false, false };
	usz lid_count = 0;
	foreach (&event : flowchart.events)
	{
		if (event.kind != ACTION) continue;
		if ((flowchart.action_name(event) ?? "") != "EventPlayAS") continue;
		Container* params = event.action.params;
		if (params == null) continue;
		String? animation_name = params.get_string("ASName");
		if (catch animation_name) continue;
		foreach (lid_index, lid : CHEST_LID_ANIMATIONS)
		{
			if (animation_name != lid) continue;
			if (!is_bool_true(params, "IsWaitEnd"))
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "unexpected chest lid animations")~;
			}
			found_lid[lid_index] = true;
			lid_count++;
			params.put(allocator, "IsWaitEnd", evfl::bool_param(false));
		}
	}
	if (lid_count != 2 || !found_lid[0] || !found_lid[1])
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "unexpected chest lid animations")~;
	}
	return flows::write_back(allocator, &document, "Dm_SY_Treasurebox", progress);
}

<* True when parameter `name` is a bool that is true (Zig: `is(name, .{ .bool = true })` and the value's kind is
   bool: a loose match alone would also take an int 1). *>
fn bool is_bool_true(Container* params, String name) @local
{
	if (!params.is(name, evfl::bool_param(true))) return false;
	return params.get(name)!!.kind == BOOL; // present: `is` just matched it
}

// --- Skip Epona Race --------------------------------------------------------------------------------------
// A horse is yours when it is in the save's horse list (OwnedHorseList.ActorName, a String64Array of 10).
// Dm_SY_Ocarina_EponaSong:EponaSong, for adult Link, asks GameSystemActor.EventQueryHasOwnedHorse: with a horse it
// calls it (EventQueryIsCurrentSceneEnableRide, then EventCreateAndCallOwnedHorse). The no-horse branch now first
// writes entry 0 (GameDataActor.EventTriggerSetGameDataString64, Index 0) and then goes on to that call. So the first
// Epona's Song as adult, anywhere you can ride, makes Epona yours and calls her. (The new save also starts with her in
// the list: gamedata.epona_owned_list.) Switch cases: 0 = true.
const String EPONA_SONG_FLOW = "Event/EventFlow/Dm_SY_Ocarina_EponaSong.bfevfl.zs";

<* The event of the switch case with `value`; the last case of a value wins, as a Python dict built from the list.
   evfl::NOT_FOUND when no case has it. Zig: caseTarget. *>
fn ushort? case_target(Case[] cases, uint value) @local
{
	ushort? found = evfl::NOT_FOUND~;
	foreach (switch_case : cases)
	{
		if (switch_case.value == value) found = switch_case.event;
	}
	return found;
}

<*
 Epona's Song flow that makes Epona yours the first time it is played as adult (see above). Zig: eponaWithoutRace.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn char[]? epona_without_race(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = evfl::read(allocator, data)!;
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart in Dm_SY_Ocarina_EponaSong")~;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with("RandoEpona"))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Epona's Song flow already changed")~;
		}
	}
	// EponaSong's own check: "yes" leads to the call, "no" to the ranch branch (StartToPrepareCallOwnedHorse asks too
	// but has no "no" case)
	ushort owned_check;
	usz owned_check_count = 0;
	foreach (event_index, &event : flowchart.events)
	{
		if (!flowchart.is_query(event, "GameSystemActor", "EventQueryHasOwnedHorse")) continue;
		Case[] cases = event.switch_event.cases.array_view();
		ushort? yes = case_target(cases, 0);
		if (catch yes) continue;
		if (!@ok(case_target(cases, 1))) continue;
		Event*? target = flowchart.event(yes);
		if (catch target) continue;
		if (!flowchart.is_query(target, "GameSystemActor", "EventQueryIsCurrentSceneEnableRide")) continue;
		owned_check = (ushort)event_index;
		owned_check_count++;
	}
	if (owned_check_count != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Epona's Song owned-horse check is not as expected")~;
	}
	// the one check found above has a case 0
	ushort call = case_target(flowchart.events[owned_check].switch_event.cases.array_view(), 0)!!;
	ushort[2] set_string = flows::require_action(flowchart, allocator, "GameDataActor",
		"EventTriggerSetGameDataString64", progress)!;
	ushort register = flowchart.add_event(allocator, evfl::make_action("RandoEpona_Register", set_string, call,
		evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param("OwnedHorseList.ActorName") },
			{ "Value", evfl::string_param("Animal_Epona_Adult") },
			{ "Index", evfl::int_param(0) },
		})));
	foreach (&switch_case : flowchart.events.get_ref(owned_check).switch_event.cases)
	{
		if (switch_case.value == 1) switch_case.event = register;
	}
	return flows::write_back(allocator, &document, "Dm_SY_Ocarina_EponaSong", progress);
}
