// Tests for goggles::generator::storyskip (src/generator/storyskip.c3).
//
// The first seven are the Zig module's own tests. The romfs test compares with a throwaway Zig program built from the
// frozen src/generator/storyskip.zig (release 0.8.9; storyskip-parity-harness.zig in the thread's notes), run on the
// extracted romfs: the four Skip Cutscenes steps in the order patches.zig runs them, all four again on the same patch
// set, three of them alone on the original game, and every scene every flow of the game plays (EventTransition),
// skipped as story scenes and as area intros (most of them refused, each with its reason). Every progress line,
// result and emitted file (length, FNV-1a, dictionary) is pinned by the output's length and FNV-1a. Set
// GOGGLES_STORYSKIP_DUMP to a file path to have it write its output there. The romfs test returns early when the
// game files are missing, so the suite runs on any computer.
module goggles::tests::generator::storyskip_test;
import goggles::generator::storyskip, goggles::generator::patchset, goggles::generator::flows;
import goggles::formats::evfl, goggles::formats::zstd;
import goggles::game::world;
import goggles::core::progress, goggles::core::fs;
import std::io, std::os::env, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------------------ small parts

<* An actor with Zig's defaults, empty parameters and `actions`. *>
fn evfl::Actor actor_with(Allocator a, String name, String[] actions) @local
{
	evfl::Actor actor = evfl::new_actor(name);
	actor.params = evfl::new_container(a);
	actor.actions.init(a);
	foreach (action : actions) actor.actions.push(action);
	return actor;
}

fn evfl::Container* one_param(Allocator a, String name, evfl::Param value) @local => evfl::container_from(a, { { name, value } });

fn void the_first_pull_fades_out_and_goes_straight_to_the_master_sword() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 64 * 1024);
	defer arena.free();
	Allocator a = &arena;
	Progress quiet = progress::silent();

	// a DoorOfTime with the two entries as patch_story_scenes leaves them
	evfl::Flowchart fc = { .name = "DoorOfTime" };
	fc.actors.init(a);
	fc.events.init(a);
	fc.entry_points.init(a);
	fc.actors.push(actor_with(a, "GameSystemActor", { "EventReserveBancChange", "EventTriggerBancRequestBeforehandLoad" }));
	fc.actors.push(actor_with(a, "EventSystemActor", { "EventWait" }));
	fc.actors.push(actor_with(a, "GameDataActor", { "EventTriggerSetGameDataBool" }));
	fc.actors.push(actor_with(a, "PouchSystemActor", { "EventTriggerAddOrRemovePouchContent" }));
	ushort[2] banc = { 0, 0 };
	ushort[2] preload = { 0, 1 };
	ushort[2] wait = { 1, 0 };
	ushort[2] set_flag = { 2, 0 };
	ushort[2] pouch = { 3, 0 };
	fc.add_event(a, evfl::make_action("Event99", wait, 1, one_param(a, "Frames", evfl::int_param(1))));
	fc.add_event(a, evfl::make_action("Event97", banc, evfl::NONE, one_param(a, "BootEventName", evfl::string_param(storyskip::MEET_GANONDORF_BOOT))));
	fc.add_event(a, evfl::make_action("Event143", preload, 3, null));
	fc.add_event(a, evfl::make_action("RandoSkip_Dm_TimeTemple_0040_0", set_flag, 4, storyskip::set_flag_params(a, "HavePlayedEvent.Dm_TimeTemple_0040")));
	fc.add_event(a, evfl::make_action("Event186", wait, 5, one_param(a, "Frames", evfl::int_param(180))));
	fc.add_event(a, evfl::make_action("Event115", pouch, 6, one_param(a, "Actor", evfl::string_param("Weapon_Sword_Master"))));
	fc.add_event(a, evfl::make_action("Event144", banc, evfl::NONE, one_param(a, "BootEventName", evfl::string_param(storyskip::MEET_RAURU_BOOT))));
	fc.entry_points.push({ .name = storyskip::FIRST_PULL_DRAW_ENTRY, .main_event = 0 });
	fc.entry_points.push({ .name = storyskip::MEET_GANONDORF_BOOT, .main_event = 2 });
	evfl::Document document = { .name = "DoorOfTime", .flowchart = &fc };
	char[] data = evfl::write(a, &document)!!;

	evfl::Flowchart* out = evfl::read(a, storyskip::first_pull_straight_to_adult(a, data, &quiet)!!)!!.flowchart;
	// the pull's wait now leads to the fade-out, then the Ganondorf scene's flag, then the sword
	evfl::Event fade_out = out.events[out.events[0].action.next];
	assert(out.is_action(&fade_out, "UISystemActor", "EventEventFadeOut"));
	evfl::Event flag = out.events[fade_out.action.next];
	assert(flag.action.params.get_string("GameDataName")!! == "HavePlayedEvent.Dm_TimeTemple_0040");
	assert(out.events[flag.action.next].name == "Event115");
	// no scene change to the Chamber as child is left; SageRoom_MeetGanondorf itself is unchanged
	foreach (&e : out.events) assert(!storyskip::is_banc_change_to(out, e, storyskip::MEET_GANONDORF_BOOT));
	assert(out.events[out.entry_point(storyskip::MEET_GANONDORF_BOOT)!!.main_event].name == "Event143");
}

fn void the_first_pull_is_left_as_it_is_when_the_ganondorf_scene_still_plays() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 64 * 1024);
	defer arena.free();
	Allocator a = &arena;
	Progress quiet = progress::silent();
	evfl::Flowchart fc = { .name = "DoorOfTime" };
	fc.actors.init(a);
	fc.events.init(a);
	fc.entry_points.init(a);
	fc.actors.push(actor_with(a, "GameSystemActor", { "EventReserveBancChange" }));
	fc.actors.push(actor_with(a, "EventSystemActor", { "EventTransition" }));
	fc.add_event(a, evfl::make_action("Event97", { 0, 0 }, evfl::NONE, one_param(a, "BootEventName", evfl::string_param(storyskip::MEET_GANONDORF_BOOT))));
	fc.add_event(a, evfl::make_action("Event94", { 1, 0 }, evfl::NONE, one_param(a, "EventName", evfl::string_param("Dm_TimeTemple_0040"))));
	fc.entry_points.push({ .name = storyskip::FIRST_PULL_DRAW_ENTRY, .main_event = 0 });
	fc.entry_points.push({ .name = storyskip::MEET_GANONDORF_BOOT, .main_event = 1 });
	evfl::Document document = { .name = "DoorOfTime", .flowchart = &fc };
	char[] data = evfl::write(a, &document)!!;
	char[]? refused = storyskip::first_pull_straight_to_adult(a, data, &quiet);
	assert(@catch(refused) == patchset::NOT_AS_EXPECTED);
}

fn void sarias_song_scene_is_skipped_from_the_meadow_trigger_lesson_and_all() @test
{
	bool found_meadow_skip = false;
	foreach (skip_list : storyskip::SKIPS)
	{
		if (skip_list.flow != "SacredForestMeadow") continue;
		found_meadow_skip = flows::contains(skip_list.scenes, "Dm_MelodyGet_Saria") && skip_list.song_lessons;
	}
	assert(found_meadow_skip);
	// the two actions of Dm_MelodyGet_Saria that only stage the scene
	assert(storyskip::is_presentation("EventTriggerSetOwnAsInstrumentPlayer"));
	assert(storyskip::is_presentation("EventSetDynamicResolutionLoadThreshold"));
	// still refused: a hand-over or a quest step is never presentation
	assert(!storyskip::is_presentation("EventTriggerAddOrRemovePouchContent"));
	assert(!storyskip::is_presentation("EventExecuteProgressChallengeStep"));
}

fn void the_sages_reward_scenes_keep_playing_only_their_awakening_talks_are_skipped() @test
{
	String[5] sages = { "Forest", "Fire", "Water", "Shadow", "Spirit" };
	@pool()
	{
		foreach (skip_list : storyskip::SKIPS)
		{
			if (skip_list.flow != "Dm_SY_BancChange_EscapeDungeon") continue;
			foreach (sage : sages)
			{
				assert(flows::contains(skip_list.scenes, string::tformat("Dm_Awake_%s", sage)));
				assert(!flows::contains(skip_list.scenes, string::tformat("Dm_Awake_%s_Get", sage)));
			}
		}
	};
}

fn void sheiks_song_scenes_are_skipped_five_in_their_quest_flows_the_requiem_on_its_own() @test
{
	String[2][4] in_quest_flows = {
		{ "SageOfForest", "Dm_MelodyGet_Forest" }, { "SageOfFire", "Dm_MelodyGet_Fire" },
		{ "SageOfWater", "Dm_MelodyGet_Water" }, { "AllSage", "Dm_MelodyGet_Shine" },
	};
	foreach (pair : in_quest_flows)
	{
		bool found = false;
		foreach (skip_list : storyskip::SKIPS)
		{
			if (skip_list.flow == pair[0]) found = flows::contains(skip_list.scenes, pair[1]) && skip_list.song_lessons;
		}
		assert(found);
	}
	bool nocturne_found = false;
	foreach (skip_list : storyskip::AREA_SKIPS)
	{
		if (skip_list.flow == "Dm_SY_BancChangeArrive")
		{
			nocturne_found = flows::contains(skip_list.scenes, "Dm_MelodyGet_Shadow") && skip_list.song_lessons
				&& flows::contains(skip_list.scenes, "Dm_Kakariko_0030") && flows::contains(skip_list.scenes, "Dm_Kakariko_0040");
		}
	}
	assert(nocturne_found);
	assert(flows::contains(storyskip::STANDALONE_SONG_SCENES, "Dm_MelodyGet_Spilit"));
	// what Sheik's scenes do besides talking: only staging, or values that only choose lines
	assert(storyskip::is_presentation("EventPlayerUnequip"));
	assert(storyskip::is_presentation("EventPlayerPutAway"));
	assert(storyskip::is_presentation("EventTriggerAutoPlacementMgrRequestDisappearAll"));
	assert(storyskip::is_dropped_line_only_call("AllSage", "MeetSheik_And_Gone"));
	assert(!storyskip::is_dropped_line_only_call("AllSage", "GetArrowLight_OcarinaBackTimeTemple"));
}

fn void a_skipped_scene_sets_a_songs_owned_flag_only_when_it_hands_over_that_song() @test
{
	@pool()
	{
		String[2] flags = { "IsGet.Item_Melody_FireBolero", "HavePlayedEvent.Dm_MelodyGet_Fire" };
		// the spot holds another item (songs shuffled): Bolero isn't shown as owned
		String[] shuffled = storyskip::without_other_songs_owned_flags(tmem, &flags, { "Obj_Heart_Piece" });
		assert(shuffled.len == 1);
		assert(shuffled[0] == "HavePlayedEvent.Dm_MelodyGet_Fire");
		// the spot still gives the Bolero of Fire: kept
		String[] vanilla = storyskip::without_other_songs_owned_flags(tmem, &flags, { "Item_Melody_FireBolero" });
		assert(vanilla.len == 2);
	};
}

fn void a_cut_down_song_scene_sends_the_actors_it_creates_offstage_once_each() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 64 * 1024);
	defer arena.free();
	Allocator a = &arena;
	evfl::Flowchart fc = { .name = "Dm_MelodyGet_Spilit" };
	fc.actors.init(a);
	fc.events.init(a);
	fc.actors.push(actor_with(a, "Npc_Hylia_Sheik_Adult", { "EventTalk", storyskip::GO_OFFSTAGE_ACTION }));
	fc.actors.push(actor_with(a, "Dm_Item_Sheik_Harp", { storyskip::GO_OFFSTAGE_ACTION }));
	fc.add_event(a, evfl::make_action("Event5", { 0, 0 }, evfl::NONE, one_param(a, "IsWaitEnd", evfl::bool_param(true))));
	fc.add_event(a, evfl::make_action("Event112", { 0, 1 }, evfl::NONE, one_param(a, "IsWaitEnd", evfl::bool_param(true))));
	fc.add_event(a, evfl::make_action("Event175", { 0, 1 }, evfl::NONE, one_param(a, "IsWaitEnd", evfl::bool_param(true))));
	fc.add_event(a, evfl::make_action("Event108", { 1, 0 }, evfl::NONE, one_param(a, "IsWaitEnd", evfl::bool_param(true))));

	storyskip::send_scene_actors_offstage(a, &fc);
	// Sheik's two offstage steps become one, the harp's one; the talk isn't copied
	assert(fc.events.len() == 6);
	evfl::ActionEvent sheik_step = fc.events[4].action;
	assert(sheik_step.actor == 0);
	assert(sheik_step.action == 1);
	assert(sheik_step.params != null);
	assert(fc.events[5].action.actor == 1);
	assert(fc.events[4].name == "RandoSkip_Dm_MelodyGet_Spilit_Offstage0");
}

// ------------------------------------------------------------------------------- compared with the Zig program

fn ulong fnv1a(char[] data) @local
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

alias LineList @local = List{String};

fn void keep_progress_line(void* context, String line) @local
{
	LineList* lines = context;
	lines.push(line.copy(lines.allocator));
}

<* One patch set, as the Zig program's Run. *>
struct Run @local
{
	DynamicArenaAllocator keep_arena;
	ScratchArena scratch;
	PatchSet patches;
	LineList lines;
	Progress reporter;
}

fn void Run.init(&self, World* game_world)
{
	self.keep_arena.init(mem, 1024 * 1024);
	self.scratch.init(mem);
	self.patches.init(&self.keep_arena, &self.scratch, game_world);
	self.lines.init(&self.keep_arena);
	self.reporter = { .context = &self.lines, .write_fn = &keep_progress_line };
}

fn void Run.free(&self)
{
	self.patches.free();
	self.scratch.free();
	self.keep_arena.free();
}

fn void Run.print_files(&self, DString* out)
{
	foreach (rel : self.patches.sorted_paths(&self.keep_arena))
	{
		Patched patched = self.patches.current.get(rel)!!;
		String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
		out.appendf("P %s len=%d fnv=%x dict=%s\n", rel, patched.data.len, fnv1a(patched.data), dictionary);
	}
}

fn void Run.result(&self, DString* out, String what, fault failure)
{
	foreach (line : self.lines) out.appendf("L %s\n", line);
	self.lines.clear();
	if (failure)
	{
		out.appendf("E %s %s %s\n", what, patchset::patch_fault_name(failure), self.reporter.failure_message());
	}
	else
	{
		out.appendf("R %s ok\n", what);
	}
	self.patches.end_step();
}

fn void Run.story(&self, DString* out, World* w)
	=> self.result(out, "story", @catch(storyskip::patch_story_scenes(w, &self.patches, &self.reporter, storyskip::SKIPS, "Skip Cutscenes", false)));
fn void Run.standalone(&self, DString* out, World* w)
	=> self.result(out, "standalone", @catch(storyskip::patch_standalone_song_scenes(w, &self.patches, &self.reporter)));
fn void Run.first_trip(&self, DString* out, World* w)
	=> self.result(out, "first-trip", @catch(storyskip::patch_first_trip_to_adult(w, &self.patches, &self.reporter)));
fn void Run.areas(&self, DString* out, World* w)
	=> self.result(out, "areas", @catch(storyskip::patch_area_intros(w, &self.patches, &self.reporter)));

<* Every flow that plays scenes (EventSystemActor.EventTransition), with each scene it plays once, in event order;
   every other list allows song lessons (as the Zig program's allTransitions). *>
fn storyskip::SkipList[] all_transitions(Allocator a, World* game_world) @local
{
	List{storyskip::SkipList} lists;
	lists.init(a);
	String suffix = ".bfevfl.zs";
	foreach (name : game_world.files.list_dir(a, "Event/EventFlow")!!)
	{
		if (!name.ends_with(suffix)) continue;
		String flow = name[:name.len - suffix.len];
		String rel = string::format(a, "Event/EventFlow/%s", name);
		zstd::Decompressed? data = game_world.read_zs(a, rel);
		if (catch data) continue;
		evfl::Document? document = evfl::read(a, data.data);
		if (catch document) continue;
		evfl::Flowchart* fc = document.flowchart;
		if (fc == null) continue;
		List{String} scenes;
		scenes.init(a);
		foreach (&e : fc.events)
		{
			if (!fc.is_action(e, "EventSystemActor", "EventTransition")) continue;
			evfl::Container* p = e.action.params;
			if (p == null) continue;
			String? scene = p.get_string("EventName");
			if (catch scene) continue;
			if (!scenes.contains(scene)) scenes.push(scene);
		}
		if (scenes.len() == 0) continue;
		lists.push({ .flow = flow, .scenes = scenes.array_view(), .song_lessons = lists.len() % 2 == 0 });
	}
	return lists.array_view();
}

<* the Zig program's output: 61290 bytes, 466 lines *>
const ulong ZIG_OUTPUT_FNV = 0x98e62d64f084cd3a;
const usz ZIG_OUTPUT_LENGTH = 61290;

fn void the_romfs_scenarios_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("storyskip_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();

	// the order patches.zig runs them in, then all of it again on the same patch set
	{
		Run run;
		run.init(game_world);
		defer run.free();
		out.append("S full\n");
		run.story(&out, game_world);
		run.standalone(&out, game_world);
		run.first_trip(&out, game_world);
		run.areas(&out, game_world);
		run.print_files(&out);
		out.append("S full again\n");
		run.story(&out, game_world);
		run.standalone(&out, game_world);
		run.first_trip(&out, game_world);
		run.areas(&out, game_world);
		run.print_files(&out);
	}
	// each step alone on the original game
	{
		Run run;
		run.init(game_world);
		defer run.free();
		out.append("S first trip alone\n");
		run.first_trip(&out, game_world);
		run.print_files(&out);
	}
	{
		Run run;
		run.init(game_world);
		defer run.free();
		out.append("S areas alone\n");
		run.areas(&out, game_world);
		run.print_files(&out);
	}
	{
		Run run;
		run.init(game_world);
		defer run.free();
		out.append("S standalone alone\n");
		run.standalone(&out, game_world);
		run.print_files(&out);
	}
	// every scene every flow plays, as story scenes and as area intros
	bool[2] area_intro_values = { false, true };
	foreach (area_intro : area_intro_values)
	{
		Run run;
		run.init(game_world);
		defer run.free();
		out.appendf("S every transition %s\n", area_intro ? "true" : "false");
		storyskip::SkipList[] lists = all_transitions(&run.keep_arena, game_world);
		run.result(&out, "every", @catch(storyskip::patch_story_scenes(game_world, &run.patches, &run.reporter, lists, "Every", area_intro)));
		run.print_files(&out);
	}

	String? dump_path = env::get_var(mem, "GOGGLES_STORYSKIP_DUMP");
	if (try dump_path)
	{
		defer alloc::free(mem, dump_path);
		fs::write_all(dump_path, out.str_view())!!;
	}
	assert((usz)out.len() == ZIG_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
