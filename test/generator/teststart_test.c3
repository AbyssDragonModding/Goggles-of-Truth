// Tests for goggles::generator::teststart (src/generator/teststart.c3).
//
// The first two are the Zig module's own tests. The romfs test compares with a throwaway Zig program built from the
// frozen src/generator/teststart.zig (release 0.8.9; teststart-parity-harness.zig in the thread's notes), run on the
// extracted romfs: the whole test-catalog output (each file's length, lines and FNV-1a), the first area edit, every
// scene's age rule, start spots and resolve (no age, child, adult, its last spot, a bad spot), 25 more resolve
// requests (ages, positions, boot events, quests, every kind of flag, cutscenes, items, and their refusals), every
// item looked up by key and by its upper-case name, and start_at_spawn on the real OpeningEvent (warps, the menu,
// equipment, the adult start with and without faststart's start items, refusals). 2130 lines, pinned by length and
// FNV-1a. Set GOGGLES_TESTSTART_DUMP to a file path to have the lines written there for comparison. The romfs test
// returns early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::teststart_test;
import goggles::generator::teststart, goggles::generator::patchset, goggles::generator::gamedata, goggles::generator::faststart;
import goggles::formats::evfl, goggles::formats::byml;
import goggles::core::testplan, goggles::core::progress, goggles::core::fs;
import goggles::game::world, goggles::logic::logic;
import goggles::tests::zig_release_text;
import std::io, std::os::env;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------------- the Zig tests

fn void the_test_start_goes_before_the_openings_autosave() @test
{
	@pool()
	{
		Allocator a = tmem;
		Progress quiet = progress::silent();
		// a small opening: Navi talks (0) -> autosave (1)
		evfl::Flowchart opening = { .name = "OpeningEvent" };
		evfl::Flowchart* flowchart = &opening;
		evfl::Actor game_system = evfl::new_actor("GameSystemActor");
		game_system.params = evfl::new_container(a);
		game_system.actions.init(a);
		game_system.actions.push("EventTriggerRequestAutoSave");
		flowchart.actors.init(a);
		flowchart.actors.push(game_system);
		evfl::Actor world_manager = evfl::new_actor("EventWorldManagerController");
		world_manager.params = evfl::new_container(a);
		world_manager.actions.init(a);
		world_manager.actions.push("EventTrigger_SetTime");
		flowchart.actors.push(world_manager);
		flowchart.add_event(a, evfl::make_action("Event10", { 1, 0 }, 1, null));
		flowchart.add_event(a, evfl::make_action("Event12", { 0, 0 }, evfl::NONE, null));
		flowchart.entry_points.init(a);
		evfl::EntryPoint intro = evfl::new_entry_point("Opening_Introduction");
		intro.main_event = 0;
		flowchart.entry_points.push(intro);
		evfl::Document document = { .name = "OpeningEvent", .flowchart = flowchart };
		char[] original = evfl::write(a, &document)!!;

		teststart::Warp warp = {
			.scene = "ForestTemple",
			.start_spot = "",
			.position = { 1, 2, 3 },
			.facing_degrees = 90,
			.boot_event = "SomeEvent",
			.has_childhood = true,
			.childhood = false,
			.fade_pattern = teststart::FADE_BLACK,
		};
		char[] patched = teststart::start_at_spawn(a, original, { .has_warp = true, .warp = warp, .has_time_hour = true, .time_hour = 20 }, &quiet)!!.data;
		evfl::Document back = evfl::read(a, patched)!!;
		evfl::Flowchart* out = back.flowchart;
		// Event10 -> time -> age -> warp -> autosave
		ushort at = out.events[0].action.next;
		String[4] expected = { "RandoTestStart_Time", "RandoTestStart_Age", "RandoTestStart_Warp", "Event12" };
		foreach (name : expected)
		{
			assert(out.events[at].name == name, "%s, not %s", out.events[at].name, name);
			if (out.events[at].action.next == evfl::NONE) break;
			at = out.events[at].action.next;
		}
		evfl::Event warp_event = out.events[out.events[out.events[out.events[0].action.next].action.next].action.next];
		evfl::Container* params = warp_event.params();
		assert(params.is_string("NextBanc", "ForestTemple"));
		assert(params.is_string("BootEventName", "SomeEvent"));
		assert(@ok(out.find_actor("GameDataActor")));
		// a second edit is refused
		if (catch failure = teststart::start_at_spawn(a, patched, { .has_warp = true, .warp = warp }, &quiet))
		{
			assert(failure == patchset::NOT_AS_EXPECTED);
		}
		else
		{
			assert(false, "a second start was accepted");
		}
	};
}

fn void enum_values_are_matched_in_any_letter_case() @test
{
	byml::Value[2] values = { byml::string_value("NotReady"), byml::string_value("Complete") };
	assert(teststart::value_named(&values, "complete")!! == "Complete");
	assert(!@ok(teststart::value_named(&values, "Step01")));
	assert(teststart::family_of("KokiriForest_Adult") == "KokiriForest");
	assert(teststart::family_of("ForestTemple") == "ForestTemple");
}

<* The adult start's save data: Zig's defaults written out (C3's Change has none). *>
fn void the_adult_start_changes_keep_zigs_values() @test
{
	assert(teststart::ADULT_START_CHANGES[0].flag == "HavePlayedEvent.Dm_TimeTemple_0040" && teststart::ADULT_START_CHANGES[0].bool_value);
	assert(teststart::ADULT_START_CHANGES[1].flag == gamedata::FOREST_EXIT && !teststart::ADULT_START_CHANGES[1].bool_value);
	assert(teststart::ADULT_START_CHANGES[2].flag == gamedata::DOOR_OPENED_FLAG && teststart::ADULT_START_CHANGES[2].bool_value);
	foreach (change : teststart::ADULT_START_CHANGES) assert(change.kind == BOOL_FLAG);
	teststart::OpeningStart nothing;
	assert(nothing.is_empty());
	assert(teststart::order_ignoring_case("abC", "aBc0") < 0 && teststart::order_ignoring_case("AbC", "aBc") == 0);
}

// ------------------------------------------------------------------------------- compared with the Zig program

fn ulong fnv1a(char[] data) @local
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

fn uint bits(float x) @local => bitcast(x, uint);

const String[7] CHANGE_KIND_NAMES @local = { "bool_flag", "int_flag", "quest", "enum_value", "string_array", "item", "new_exp" };

fn void print_outcome(DString* out, World* game_world, String label, teststart::Outcome outcome) @local
{
	out.appendf("RESOLVE %s\n", label);
	if (!outcome.ready)
	{
		out.appendf("  problem: %s\n", outcome.problem);
		return;
	}
	teststart::Resolved r = outcome.resolved;
	if (r.has_warp)
	{
		teststart::Warp w = r.warp;
		out.appendf("  warp %s spot=%s pos=%x %x %x face=%x boot=%s child=%s fade=%d\n", w.scene, w.start_spot, bits(w.position[0]),
			bits(w.position[1]), bits(w.position[2]), bits(w.facing_degrees), w.boot_event,
			w.has_childhood ? (w.childhood ? "true" : "false") : "null", w.fade_pattern);
	}
	else
	{
		out.append("  no warp\n");
	}
	if (r.has_time_hour)
	{
		out.appendf("  time %d\n", r.time_hour);
	}
	else
	{
		out.append("  no time\n");
	}
	foreach (id : r.items) out.appendf("  item %d %s %s\n", id, game_world.items.name(id), game_world.item_name_by_id(tmem, id));
	foreach (c : r.changes)
	{
		out.appendf("  change %s %s %s %d %s\n", CHANGE_KIND_NAMES[c.kind.ordinal], c.flag, c.bool_value ? "true" : "false", c.int_value, c.text);
	}
	foreach (s : r.summary) out.appendf("  summary %s\n", s);
}

fn void spawn_result(DString* out, String label, char[] data, teststart::OpeningStart start, Progress* quiet, char[]* result = null) @local
{
	teststart::SpawnResult? r = teststart::start_at_spawn(tmem, data, start, quiet);
	if (catch failure = r)
	{
		out.appendf("SPAWN %s: %s %s\n", label, patchset::patch_fault_name(failure), quiet.failure_message());
		return;
	}
	out.appendf("SPAWN %s: %d %x\n", label, r.data.len, fnv1a(r.data));
	if (result) *result = r.data;
}

fn String upper(String text) @local
{
	char[] copy = text.copy(tmem);
	foreach (&c : copy) if (*c >= 'a' && *c <= 'z') *c -= 32;
	return (String)copy;
}

struct Named @local
{
	String label;
	testplan::StartSetup setup;
}

fn void run_scenarios(World* game_world, DString* out, String catalog_folder) @local
{
	Allocator a = tmem;
	String[] written = teststart::write_catalog(a, game_world, catalog_folder)!!;
	foreach (path : written)
	{
		char[] text = fs::read_all(a, path)!!;
		// the item added since Zig (the Ladder) isn't in its list
		if (fs::basename(path) == "items.txt") text = ((String)text).treplace("\nLadder    Ladder\n", "\n");
		usz lines = 0;
		foreach (c : text) if (c == '\n') lines++;
		out.appendf("CATALOG %s %d %d %x\n", fs::basename(path), text.len, lines, fnv1a(text));
	}
	teststart::Catalog catalog = teststart::build_catalog(a, game_world)!!;
	usz ties = 0;
	foreach (i, f : catalog.flags)
	{
		if (i > 0 && teststart::equal_ignoring_case(f.name, catalog.flags[i - 1].name))
		{
			ties++;
			out.appendf("TIE %s %s\n", catalog.flags[i - 1].name, f.name);
		}
	}
	out.appendf("FLAG TIES %d\n", ties);

	{
		char[] data = game_world.files.read(a, teststart::FIRST_AREA_SEQUENCE)!!;
		Progress quiet = progress::silent();
		char[]? r = teststart::first_area_adult(a, data, &quiet);
		if (catch failure = r)
		{
			out.appendf("FIRSTAREA %s %s\n", patchset::patch_fault_name(failure), quiet.failure_message());
		}
		else
		{
			out.appendf("FIRSTAREA %d %x\n", r.len, fnv1a(r));
			char[]? r2 = teststart::first_area_adult(a, r, &quiet);
			if (catch second_failure = r2)
			{
				out.appendf("FIRSTAREA2 %s %s\n", patchset::patch_fault_name(second_failure), quiet.failure_message());
			}
			else
			{
				out.appendf("FIRSTAREA2 %d %x\n", r2.len, fnv1a(r2));
			}
		}
		if (catch bad_failure = teststart::first_area_adult(a, "short", &quiet))
		{
			out.appendf("FIRSTAREA bad %s %s\n", patchset::patch_fault_name(bad_failure), quiet.failure_message());
		}
	}

	String[] scenes = teststart::scene_names(a, game_world)!!;
	foreach (scene : scenes)
	{
		teststart::AgeRule rule = teststart::age_rule(a, game_world, scene)!!;
		teststart::StartSpot[] spots = teststart::start_spots(a, game_world, scene)!!;
		out.appendf("SCENE %s forced=%s spots=%d\n", scene, rule.has_forced ? teststart::age_name(rule.forced) : "null", spots.len);
		foreach (s : spots)
		{
			out.appendf("  spot %s %x %x %x %x\n", s.name, bits(s.position[0]), bits(s.position[1]), bits(s.position[2]), bits(s.facing_radians));
		}
		for (int age = -1; age < 2; age++)
		{
			testplan::StartSetup setup = { .has_age = age >= 0, .age = age == 1 ? ADULT : CHILD, .has_spawn = true, .spawn = { .scene = scene } };
			String label = string::format(a, "%s age=%s", scene, age < 0 ? "null" : teststart::age_name(setup.age));
			print_outcome(out, game_world, label, teststart::resolve(a, game_world, &setup)!!);
		}
		if (spots.len > 0)
		{
			testplan::StartSetup setup = { .has_spawn = true, .spawn = { .scene = scene, .start_spot = spots[^1].name } };
			print_outcome(out, game_world, string::format(a, "%s last spot", scene), teststart::resolve(a, game_world, &setup)!!);
		}
		testplan::StartSetup bad = { .has_spawn = true, .spawn = { .scene = scene, .start_spot = "Nope" } };
		print_outcome(out, game_world, string::format(a, "%s bad spot", scene), teststart::resolve(a, game_world, &bad)!!);
	}

	String int_flag = "";
	String enum_flag = "";
	String enum_value = "";
	String bool_flag = "";
	foreach (f : catalog.flags)
	{
		if (f.kind == INTEGER && int_flag.len == 0) int_flag = f.name;
		if (f.kind == BOOLEAN && bool_flag.len == 0) bool_flag = f.name;
		if (f.kind == ENUMERATION && enum_flag.len == 0 && f.values.len > 1)
		{
			enum_flag = f.name;
			enum_value = f.values[1];
		}
	}
	out.appendf("PICKED %s %s %s %s\n", bool_flag, int_flag, enum_flag, enum_value);
	String upper_value = upper(enum_value);

	testplan::QuestStep[2] quests = { { "DoorOfTime", "step01" }, { "Step_AllSage", "Step01" } };
	testplan::QuestStep[1] bad_quest = { { "NoQuest", "Step01" } };
	testplan::QuestStep[1] bad_step = { { "DoorOfTime", "Step99" } };
	testplan::QuestStep[1] all_quests = { { "AllSage", "step01" } };
	testplan::FlagSetting[4] flags = {
		{ bool_flag, { .kind = BOOLEAN, .boolean = false } },
		{ "Market_Child_Firsttime_GotoAdult", { .kind = BOOLEAN, .boolean = true } },
		{ int_flag, { .kind = INTEGER, .integer = -42 } },
		{ enum_flag, { .kind = ENUM_VALUE, .enum_value = upper_value } },
	};
	testplan::FlagSetting[1] flag_unknown = { { "NoSuchFlag", { .kind = BOOLEAN, .boolean = true } } };
	testplan::FlagSetting[1] flag_bool_as_int = { { bool_flag, { .kind = INTEGER, .integer = 1 } } };
	testplan::FlagSetting[1] flag_int_as_enum = { { int_flag, { .kind = ENUM_VALUE, .enum_value = "X" } } };
	testplan::FlagSetting[1] flag_enum_as_bool = { { enum_flag, { .kind = BOOLEAN, .boolean = true } } };
	testplan::FlagSetting[1] flag_enum_bad = { { enum_flag, { .kind = ENUM_VALUE, .enum_value = "NoValue" } } };
	String[2] seen = { "Dm_TimeTemple_0040", "HavePlayedEvent.Dm_Kokiri_0150" };
	String[1] unseen = { "Dm_Kokiri_0045" };
	String[1] seen_bad = { "Dm_Nothing" };
	String[1] seen_one = { "Dm_TimeTemple_0040" };
	String[6] item_names = { "Hookshot", "HOOKSHOT", "Item_Bottle", "Bottle", "Rupee_Gold", "Item_Heart_Piece" };
	String[1] item_bad = { "Nothing At All" };
	String[1] item_one = { "Hookshot" };

	Named[25] requests = {
		{ "empty", {} },
		{ "time", { .has_time_hour = true, .time_hour = 20 } },
		{ "age adult", { .has_age = true, .age = ADULT } },
		{ "age child", { .has_age = true, .age = CHILD } },
		{ "family adult", { .has_age = true, .age = ADULT, .has_spawn = true, .spawn = { .scene = "KokiriForest" } } },
		{ "family child", { .has_spawn = true, .spawn = { .scene = "Market" } } },
		{ "no scene", { .has_spawn = true, .spawn = { .scene = "NoSuchScene" } } },
		{ "position", { .has_spawn = true, .spawn = { .scene = "ForestTemple", .has_position = true, .position = { 1.005f, -2.125f, 300.0f }, .facing_degrees = 45.5f }, .has_age = true, .age = CHILD } },
		{ "position spot", { .has_spawn = true, .spawn = { .scene = "KokiriForest_Child", .has_position = true, .position = { 0.125f, 0.135f, -0.004f }, .start_spot = "Nope" } } },
		{ "boot good", { .has_spawn = true, .spawn = { .scene = "SageRoom", .boot_event = "SageRoom_MeetRauru" }, .has_age = true, .age = ADULT } },
		{ "boot bad", { .has_spawn = true, .spawn = { .scene = "KokiriForest", .boot_event = "NoSuchEvent" } } },
		{ "quests", { .quests = &quests } },
		{ "bad quest", { .quests = &bad_quest } },
		{ "bad step", { .quests = &bad_step } },
		{ "flags", { .flags = &flags } },
		{ "flag unknown", { .flags = &flag_unknown } },
		{ "flag bool as int", { .flags = &flag_bool_as_int } },
		{ "flag int as enum", { .flags = &flag_int_as_enum } },
		{ "flag enum as bool", { .flags = &flag_enum_as_bool } },
		{ "flag enum bad", { .flags = &flag_enum_bad } },
		{ "cutscenes", { .seen_cutscenes = &seen, .unseen_cutscenes = &unseen } },
		{ "cutscene bad", { .seen_cutscenes = &seen_bad } },
		{ "items", { .items = &item_names } },
		{ "item bad", { .items = &item_bad } },
		{ "all", { .has_age = true, .age = ADULT, .has_time_hour = true, .time_hour = 0, .has_spawn = true, .spawn = { .scene = "Market" }, .quests = &all_quests, .seen_cutscenes = &seen_one, .items = &item_one } },
	};
	foreach (&r : requests) print_outcome(out, game_world, r.label, teststart::resolve(a, game_world, &r.setup)!!);
	sz count = game_world.items.count();
	for (sz n = 0; n < count; n++)
	{
		String key = game_world.items.name((ItemId)n);
		String shown = game_world.item_name_by_id(a, (ItemId)n);
		long id1 = (long)(teststart::find_item(a, game_world, key) ?? -1);
		ItemId? second = teststart::find_item(a, game_world, upper(shown));
		long id2 = -1;
		if (try second) id2 = second;
		if (catch teststart::find_item(a, game_world, key)) id1 = -1;
		// the items added since Zig (the Ladder) aren't in its list, and the world's items come one place earlier there
		if (zig_release_text::is_item_new_since_zig((usz)n)) continue;
		if (id1 >= 0) id1 = (long)zig_release_text::zig_item_id((usz)id1);
		if (id2 >= 0) id2 = (long)zig_release_text::zig_item_id((usz)id2);
		out.appendf("FIND %s %d %d\n", key, id1, id2);
	}

	char[] opening = game_world.read_zs(a, teststart::OPENING_FLOW)!!.data;
	Progress quiet = progress::silent();
	testplan::StartSetup s1 = { .has_age = true, .age = ADULT, .has_spawn = true, .spawn = { .scene = "ForestTemple" } };
	teststart::Warp ready_warp = teststart::resolve(a, game_world, &s1)!!.resolved.warp;
	testplan::StartSetup s2 = { .has_spawn = true, .spawn = { .scene = "KokiriForest_Adult", .boot_event = "SageRoom_MeetRauru" } };
	teststart::Warp spot_warp = teststart::resolve(a, game_world, &s2)!!.resolved.warp;
	testplan::StartSetup s3 = { .has_age = true, .age = CHILD, .has_spawn = true, .spawn = { .scene = "ForestTemple", .has_position = true, .position = { 1, 2, 3 }, .facing_degrees = 90 } };
	teststart::Warp pos_warp = teststart::resolve(a, game_world, &s3)!!.resolved.warp;
	spawn_result(out, "empty", opening, {}, &quiet);
	char[] first;
	spawn_result(out, "warp time", opening, { .has_warp = true, .warp = ready_warp, .has_time_hour = true, .time_hour = 20 }, &quiet, &first);
	if (first.len > 0) spawn_result(out, "again", first, { .has_warp = true, .warp = ready_warp }, &quiet);
	spawn_result(out, "spot boot", opening, { .has_warp = true, .warp = spot_warp, .open_important_menu = true }, &quiet);
	teststart::FlagSet[2] two_flags = { { "A", true }, { "B", false } };
	spawn_result(out, "position child", opening, { .has_warp = true, .warp = pos_warp, .quest_steps = &teststart::ADULT_START_QUESTS, .flags = &two_flags }, &quiet);
	spawn_result(out, "menu", opening, { .open_important_menu = true }, &quiet);
	String[2] equip = { "Weapon_Sword_Master", "Shield_Deku" };
	spawn_result(out, "equip", opening, { .equip = &equip }, &quiet);
	teststart::OpeningStart adult = {
		.open_important_menu = true,
		.quest_steps = &teststart::ADULT_START_QUESTS,
		.flags = &teststart::ADULT_START_FLAGS,
		.equip = &teststart::ADULT_START_EQUIP,
		.has_in_place = true,
		.in_place = teststart::ADULT_START_PLACE,
		.has_time_hour = true,
		.time_hour = 6,
	};
	spawn_result(out, "adult plain", opening, adult, &quiet);
	String[3] three_items = { "Item_A", "Item_B", "Item_C" };
	String[2] two_gifts = { "Gift_X", "Gift_Y" };
	char[] given = faststart::give_at_start(a, opening, &three_items, &two_gifts, &quiet)!!;
	out.appendf("GIVEN %d %x\n", given.len, fnv1a(given));
	spawn_result(out, "adult given", given, adult, &quiet);
	String[1] one_item = { "Item_A" };
	char[] given_items = faststart::give_at_start(a, opening, &one_item, {}, &quiet)!!;
	spawn_result(out, "adult items only", given_items, adult, &quiet);
	spawn_result(out, "warp given", given, { .has_warp = true, .warp = ready_warp }, &quiet);
	teststart::OpeningStart adult_untimed = adult;
	adult_untimed.has_time_hour = false;
	spawn_result(out, "adult given untimed", given, adult_untimed, &quiet);
	spawn_result(out, "adult items untimed", given_items, adult_untimed, &quiet);
	String[1] one_gift = { "Gift_Z" };
	char[] given_gifts = faststart::give_at_start(a, opening, {}, &one_gift, &quiet)!!;
	spawn_result(out, "adult gifts untimed", given_gifts, adult_untimed, &quiet);
	foreach (c : teststart::ADULT_START_CHANGES)
	{
		out.appendf("ADULT CHANGE %s %s %s\n", CHANGE_KIND_NAMES[c.kind.ordinal], c.flag, c.bool_value ? "true" : "false");
	}
}

<* the Zig program's fingerprint lines: the catalog files, the first area edit and every opening edit *>
const String[28] ZIG_FINGERPRINT_LINES @local = {
	"CATALOG scenes.txt 2736 83 a813b0cdaf3b13ec",
	"CATALOG start_spots.txt 27108 577 1a3440743ec1ba8d",
	"CATALOG boot_events.txt 125419 2383 c9352737ecd3ea55",
	"CATALOG quests.txt 5274 48 8c5d2f914ad5872",
	"CATALOG cutscenes.txt 17018 399 35a36ed12a08989b",
	"CATALOG locations.txt 35476 1110 ae4b9b92671028e0",
	"CATALOG items.txt 5830 144 9b77f1f20ba6a540",
	"CATALOG flags.txt 283181 4991 6ab4079f623e1da1",
	"FLAG TIES 0",
	"FIRSTAREA 7451 a29c236876b121bd",
	"FIRSTAREA2 NotAsExpected Sequence/FormalSequence.root.ainb: expected one first area, found 0",
	"FIRSTAREA bad NotAsExpected Sequence/FormalSequence.root.ainb is not as expected",
	"PICKED ActionGuide_IsRequestOcarina AllSage_AwakeSageCount GameOverReason DefenseFailure",
	"SPAWN empty: NotAsExpected nothing to add to the opening",
	"SPAWN warp time: 19056 1145f3ea42f66bbf",
	"SPAWN again: NotAsExpected a start is already in the opening",
	"SPAWN spot boot: 18184 ec92ccc6eb9c6c2d",
	"SPAWN position child: 20024 c81fc525706e351e",
	"SPAWN menu: 17736 729c55e5e00ec2ed",
	"SPAWN equip: 18752 408c83d407cd7a85",
	"SPAWN adult plain: 21376 16142a32aca21e0e",
	"GIVEN 19632 55db20bd16c4dbe5",
	"SPAWN adult given: NotAsExpected expected one the introduction's time step in the opening, found 2",
	"SPAWN adult items only: NotAsExpected expected one the introduction's time step in the opening, found 2",
	"SPAWN warp given: 21000 bb3819fc268f0ff2",
	"SPAWN adult given untimed: 22752 ed368a0216e6ab03",
	"SPAWN adult items untimed: 21600 2ea53a610a792f66",
	"SPAWN adult gifts untimed: 21448 eb975e94536edfda",
};

<* the Zig program's whole output *>
const usz ZIG_OUTPUT_LENGTH @local = 120542;
const ulong ZIG_OUTPUT_FNV @local = 0x837c3ef54a7c056b;
const usz ZIG_OUTPUT_LINES @local = 2130;

fn void the_romfs_scenarios_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("teststart_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	@pool()
	{
		String catalog_folder = fs::join(tmem, env::get_var(tmem, "TEMP") ?? ".", "goggles_teststart_catalog");
		run_scenarios(game_world, &out, catalog_folder);
		(void)fs::delete_tree(catalog_folder);
	};
	String? dump_path = env::get_var(mem, "GOGGLES_TESTSTART_DUMP");
	if (try dump_path)
	{
		defer alloc::free(mem, dump_path);
		fs::write_all(dump_path, out.str_view())!!;
	}
	@pool()
	{
		foreach (expected : ZIG_FINGERPRINT_LINES)
		{
			assert(out.str_view().contains(expected.tconcat("\n")), "not as Zig wrote it: %s", expected);
		}
	};
	usz lines = 0;
	foreach (c : out.str_view()) if (c == '\n') lines++;
	assert(lines == ZIG_OUTPUT_LINES, "%d lines, Zig had %d", lines, ZIG_OUTPUT_LINES);
	assert((usz)out.len() == ZIG_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
