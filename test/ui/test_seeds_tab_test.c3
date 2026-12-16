// Tests for goggles::ui::test_seeds_tab (src/ui/test_seeds_tab.c3). Zig's TestSeedsTab.zig has no tests. These run
// the tab's pure parts without a window: quoting, which number texts a plan takes, the pickers' rows (scenes, start
// spots, flags, events, settings and their values), the list rules (a new placement, quest or flag replaces the old
// one), the plan text of hand-made forms, and every example plan of the frozen reference read into the form, written
// out again and turned into the seed request the window would make. The dump is compared line for line with what a
// throwaway Zig program printed from the frozen reference (test/ui/test_seeds_tab_zig_values.c3); plan texts are
// compared by their length and hash.
module goggles::tests::ui::test_seeds_tab;
import goggles::ui::test_seeds_tab, goggles::ui::search_picker, goggles::tests::ui::test_seeds_tab_zig_values;
import goggles::core::testplan, goggles::core::fs, goggles::core::seedinfo;
import goggles::generator::teststart, goggles::generator::testseed, goggles::generator::generator;
import goggles::settings::settings, goggles::settings::table, goggles::settings::cosmetics;
import goggles::tests::zig_release_text;
import std::io;

<* The frozen Zig reference's example plans; the plan part is skipped when they are missing. *>
const String EXAMPLE_PLANS = "C:/Users/Brenn/Documents/0. Programming/Zig/Goggles-of-Truth-zig-reference/test_plans/examples";

fn ulong fnv_of(String data) @local
{
	ulong digest = 0xcbf29ce484222325;
	foreach (byte : data)
	{
		digest ^= byte;
		digest *= 0x100000001b3;
	}
	return digest;
}

<* A plan text as the compact dump has it: its label, length and hash (the harness's printText without the body). *>
fn void append_text(DString* out, String label, String text) @local
{
	out.appendf("%s %d %x\n", label, text.len, fnv_of(text));
}

<* A null String (Zig: null) as the harness prints it. *>
fn String or_null(String text) @local => text.ptr ? text : "(null)";

<* The harness's printRequest. *>
fn void append_request(DString* out, String text) @local
{
	testseed::Problem problem;
	Prepared? prepared = testseed::prepare(tmem, text, settings::defaults(), "GAME", "Z:/no/such/out", &problem);
	if (catch prepared)
	{
		out.appendf("R refused: %s\n", problem.message);
		return;
	}
	Request* request = &prepared.request;
	Cosmetics chosen = request.chosen_cosmetics();
	String cosmetics_text = cosmetics::seed_folder_file_text(tmem, &chosen);
	out.appendf("R seed=%s mod=%s settings=%s placements=%s plan_text=%d rebuild=%d cosmetics=%x notes=%d\n",
		or_null(request.seed), or_null(request.mod_name), settings::to_string(tmem, &request.settings),
		seedinfo::format_test_placements(tmem, request.test_placements), request.test_plan_text == text ? 1 : 0,
		request.rebuild ? 1 : 0, fnv_of(cosmetics_text), prepared.notes.len);
}

const StartSpot[*] SPOTS = {
	{ .name = "Kakariko_WellSide", .position = { -5.78, 85.19, 44.21 }, .facing_radians = -1.5707964 },
	{ .name = "", .position = { 0.125, -0.005, 1234.5678 }, .facing_radians = 0 },
	{ .name = "Edge", .position = { 2.675, -0.0, 1e-7 }, .facing_radians = 3.1415927 },
	{ .name = "Big", .position = { 1e10, -99999.995, 0.015 }, .facing_radians = 0.7853982 },
	{ .name = "Half", .position = { 0.0049999, 0.995, 9.9999 }, .facing_radians = -0.0001 },
};

<* The harness's dumpTestSeeds up to the plans (no game needed). *>
fn void append_form_dump(DString* out) @local
{
	String[*] texts = { "", "plain", "with \"quotes\"", "back\\slash", "line\nbreak", "tab\there", "\xc3\xb6" };
	foreach (text : texts) out.appendf("Q %s\n", test_seeds_tab::quoted(tmem, text));
	String[*] numbers = {
		"",     "0",     "-0",     "+0",       "1",       "1.",      ".5",    ".",       "-.5",    "+.e1", "1e5",     "1E5",     "1e",   "1e+", "1e-3",  "1e_3", "1_0",  "_1",   "1_",
		"1__0", "1_.5",  "1._5",   "1.5_",     "0x1p3",   "0X1P-3",  "0x",    "0x.8",    "0x_1",   "0x1_f", "0x1g",   "1x",      "inf",  "-inf", "INF",   "Infinity", "infinit", "nan", "NaN", "-nan",
		"nan1", "infx",  " 1",     "1 ",       "1e5x",    "--1",     "+-1",   "-",       "+",      "12.34.5", "1e1_0", "1_0e1_0", "1e1_", "0.1", "-5.78", "85.19", "1e400", "1e-400", "0x1p", "9223372036854775807",
		"9223372036854775808", "-9223372036854775808", "-9223372036854775809", "+7", "007", "1_000", "0x10", "12a",
	};
	foreach (number : numbers)
	{
		out.appendf("N %d%d %s\n", test_seeds_tab::parses_as_zig_f64(number) ? 1 : 0, test_seeds_tab::parses_as_zig_i64(number) ? 1 : 0, number);
	}
	// the pickers' labels
	foreach (spot : SPOTS)
	{
		out.appendf("L %s\n", test_seeds_tab::spot_label(tmem, spot));
		out.appendf("P %s %s %s %s %s %s\n", test_seeds_tab::zig_f32_text(tmem, spot.position[0], 3),
			test_seeds_tab::zig_f32_text(tmem, spot.position[1], 3), test_seeds_tab::zig_f32_text(tmem, spot.position[2], 3),
			test_seeds_tab::zig_f32_text(tmem, test_seeds_tab::radians_to_degrees(spot.facing_radians), 1),
			test_seeds_tab::zig_f32_text(tmem, spot.position[0], -1), test_seeds_tab::zig_f32_text(tmem, spot.facing_radians, -1));
	}
	CatalogScene[*] scenes = {
		{ .name = "KokiriForest" },
		{ .name = "ForestTemple", .has_forced_age = true, .forced_age = ADULT },
		{ .name = "DekuTree", .has_forced_age = true, .forced_age = CHILD },
	};
	foreach (&scene : scenes) out.appendf("L %s\n", test_seeds_tab::scene_label(tmem, scene));
	String[*] enum_values = { "Step01", "Step02", "Step03" };
	CatalogFlag[*] flags = {
		{ .name = "A.Flag", .kind = BOOLEAN },
		{ .name = "B.Count", .kind = INTEGER },
		{ .name = "C.Enum", .kind = ENUMERATION, .values = &enum_values },
		{ .name = "D.Empty", .kind = ENUMERATION },
	};
	foreach (&flag : flags) out.appendf("L %s\n", test_seeds_tab::flag_label(tmem, flag));
	out.appendf("L %s\n", test_seeds_tab::event_label(tmem, { .id = "SageRoom_MeetRauru", .flow = "SageRoom" }));
	// every setting and its values
	ZString[] setting_labels;
	String[] setting_keys;
	test_seeds_tab::changeable_setting_rows(tmem, &setting_labels, &setting_keys);
	usz row = 0;
	foreach (&spec : table::SPECS)
	{
		if (spec.kind == LIST) continue;
		assert(setting_keys[row] == spec.key.name());
		row++;
		// a setting added since the Zig reference has no lines in its dump (zig_release_text)
		if (zig_release_text::is_new_since_zig(spec.key)) continue;
		out.appendf("G %s | %s\n", setting_labels[row - 1], setting_keys[row - 1]);
		ZString[] value_labels;
		String[] values;
		test_seeds_tab::setting_value_rows(tmem, spec, &value_labels, &values);
		foreach (index, label : value_labels) out.appendf("V %s|%s\n", label, values[index]);
	}
	assert(row == setting_keys.len);

	// the list rules and plan texts of hand-made forms
	PlanLists lists;
	lists.init(tmem);
	PlanForm form = { .lists = &lists, .window_settings_string = "WINDOW-STRING", .spot_choice = search_picker::NOTHING_CHOSEN };
	append_text(out, "F empty", test_seeds_tab::plan_text(tmem, &form));
	form.name = "  My Test\t";
	form.seed = " ABCDEFGHJK ";
	CInt[*] base_rows = { -1, 0, 1, 2, 3, 4, 5, 6, 7 };
	foreach (base_row : base_rows)
	{
		form.base_row = base_row;
		form.typed_settings_string = base_row == 2 ? "" : " eNqTyped\t";
		append_text(out, "F base", test_seeds_tab::plan_text(tmem, &form));
	}
	form.base_row = 1;
	form.typed_settings_string = "  ";
	append_text(out, "F blank string", test_seeds_tab::plan_text(tmem, &form));
	lists.set_override("logic_rules", "\"glitchless\"");
	lists.set_override("shuffle_songs", "\"anywhere\"");
	lists.set_override("logic_rules", "\"no_logic\"");
	lists.set_override("logic", "true");
	lists.add_item_row(false, "Kokiri Forest Chest 1", "Hookshot");
	lists.add_item_row(true, "LW Deku Scrub", "Megaton Hammer");
	lists.add_item_row(false, "Song from \"Saria\"", "Bow\\Arrows");
	lists.add_item_row(true, "Other", "Bombs");
	lists.add_item_row(true, "LW Deku Scrub", "Progressive Bomb Bag");
	lists.add_item_row(false, "Kokiri Forest Chest 1", "Longshot");
	lists.add_item_row(true, "Line\nBreak", "X");
	lists.add_start_item("Fairy Bow");
	lists.add_start_item("Hookshot");
	lists.add_start_item("Hookshot");
	lists.set_quest("DoorOfTime", "Step01");
	lists.set_quest("Meet_DekuTree", "Step02");
	lists.set_quest("DoorOfTime", "Step04");
	String[*] flag_values = { "true", "\"Step04\"", "12", "-3", "1_000", "abc def", "+7", "\"true\"", "\"\"\"x\"", "9223372036854775808", "false" };
	foreach (index, value : flag_values) lists.set_flag(string::tformat("Flag%d", index % 6), value);
	lists.set_cutscene("Dm_Opening", true);
	lists.set_cutscene("Dm_Two", false);
	lists.set_cutscene("Dm_Opening", false);
	lists.set_cutscene("Dm_Three", true);
	append_text(out, "F lists", test_seeds_tab::plan_text(tmem, &form));
	form.spots = &SPOTS;
	String[3][*] positions = { { "1", "2", "3" }, { " -5.78", "85.19 ", "\t44.21" }, { "1e", "2", "3" }, { "", "", "" },
		{ "inf", "nan", "0x1p3" }, { "1_0", "2", "3" } };
	String[*] facings = { "-90", "", "abc", " 12.5 " };
	CInt[*] ages = { 0, 1, 2, 3 };
	CInt[*] times = { 0, 1, 13, 24, 25, -1 };
	foreach (age : ages)
	{
		foreach (time : times)
		{
			form.age_row = age;
			form.time_row = time;
			form.has_scene = false;
			form.has_boot_event = time == 13;
			form.boot_event = "SageRoom_MeetRauru";
			append_text(out, "F start", test_seeds_tab::plan_text(tmem, &form));
		}
	}
	form.age_row = 2;
	form.time_row = 21;
	form.has_scene = true;
	form.scene_name = "KakarikoVillage";
	usz[*] choices = { search_picker::NOTHING_CHOSEN, 0, 1, 2, 3, 6, 9 };
	foreach (choice : choices)
	{
		foreach (position_index, position : positions)
		{
			form.spot_choice = choice;
			form.position = position;
			form.facing = facings[position_index % facings.len];
			form.has_boot_event = position_index % 2 == 0;
			append_text(out, "F spot", test_seeds_tab::plan_text(tmem, &form));
		}
	}
}

<* The harness's plan part: every example plan read into a form, written out again, and the requests. *>
fn void append_plan_dump(DString* out, String plans_folder) @local
{
	String[] names = fs::list_dir_sorted(tmem, plans_folder)!!;
	foreach (file_name : names)
	{
		if (!file_name.ends_with(".test.toml")) continue;
		String text = (String)fs::read_all(tmem, string::tformat("%s/%s", plans_folder, file_name))!!;
		out.appendf("plan %s\n", file_name);
		testplan::Problem problem;
		TestPlan? plan = testplan::parse(tmem, text, &problem);
		if (catch plan)
		{
			out.appendf("X %s\n", problem.message);
			continue;
		}
		PlanLists lists;
		lists.init(tmem);
		lists.fill_from_plan(&plan);
		PlanForm form = {
			.lists = &lists,
			.name = plan.name,
			.seed = plan.seed,
			.typed_settings_string = plan.settings_string,
			.base_row = (CInt)test_seeds_tab::base_of_plan(&plan).ordinal,
			.window_settings_string = "",
			.age_row = test_seeds_tab::age_row_of_plan(&plan),
			.time_row = test_seeds_tab::time_row_of_plan(&plan),
			.spot_choice = search_picker::NOTHING_CHOSEN,
		};
		// the scanned game is taken to list the plan's scene, start spot and boot event
		StartSpot[1] plan_spots;
		if (plan.start.has_spawn)
		{
			Spawn* spawn = &plan.start.spawn;
			form.has_scene = true;
			form.scene_name = spawn.scene;
			if (spawn.start_spot.len > 0)
			{
				plan_spots[0] = { .name = spawn.start_spot, .position = { 1.5, -2.25, 3 }, .facing_radians = 1 };
				form.spots = &plan_spots;
				form.spot_choice = 1;
			}
			else if (spawn.has_position)
			{
				form.spot_choice = test_seeds_tab::SPOT_POSITION_INDEX;
				foreach (axis, coordinate : spawn.position) form.position[axis] = test_seeds_tab::zig_f32_text(tmem, coordinate, -1);
				form.facing = test_seeds_tab::zig_f32_text(tmem, spawn.facing_degrees, -1);
			}
			if (spawn.boot_event.len > 0)
			{
				form.has_boot_event = true;
				form.boot_event = spawn.boot_event;
			}
		}
		String made = test_seeds_tab::plan_text(tmem, &form);
		append_text(out, "T", made);
		append_request(out, made);
		append_request(out, text);
	}
}

<* Compares two dumps line by line and names the first line that differs. *>
fn void assert_same_lines(String[] made_lines, String[] expected_lines) @local
{
	usz count = (usz)min(made_lines.len, expected_lines.len);
	for (usz index = 0; index < count; index++)
	{
		assert(made_lines[index] == expected_lines[index], "line %d: C3 \"%s\", Zig \"%s\"", index + 1, made_lines[index], expected_lines[index]);
	}
	assert(made_lines.len == expected_lines.len, "C3 made %d lines, Zig %d", made_lines.len, expected_lines.len);
}

<* The Zig dump. *>
// why without '\r': the dump is a raw string, and a Windows checkout (core.autocrlf) puts "\r" into it
// why GoT_: since 0.9.0 a test seed's folder is GoT_<name>; Zig named it GogglesOfTruth_<name>
fn String zig_dump() @local => test_seeds_tab_zig_values::TEST_SEEDS_DUMP.treplace("\r", "").treplace(" mod=GogglesOfTruth_", " mod=GoT_");

<* The Zig dump's lines up to the first plan: the part that needs no plan files. *>
fn String[] zig_lines_without_plans() @local
{
	String[] lines = zig_dump().tsplit("\n");
	foreach (index, line : lines)
	{
		if (line.starts_with("plan ")) return lines[:index];
	}
	return lines;
}

fn void the_labels_numbers_settings_and_hand_made_plans_come_out_as_zigs() @test => @pool()
{
	DString out = dstring::temp();
	append_form_dump(&out);
	String[] made = out.str_view().tsplit("\n");
	// the made dump ends with a newline: drop the empty last piece to compare lines
	assert_same_lines(made[:made.len - 1], zig_lines_without_plans());
}

fn void the_example_plans_read_back_and_make_the_same_requests_as_zigs() @test => @pool()
{
	if (!fs::is_dir(EXAMPLE_PLANS))
	{
		io::printn("(skipped: the frozen Zig reference's example plans aren't at the test's path)");
		return;
	}
	DString out = dstring::temp();
	append_form_dump(&out);
	append_plan_dump(&out, EXAMPLE_PLANS);
	String[] made = out.str_view().tsplit("\n");
	String[] expected = zig_dump().tsplit("\n");
	assert_same_lines(made, expected);
}

fn void removing_rows_keeps_the_others_in_order() @test => @pool()
{
	PlanLists lists;
	lists.init(tmem);
	lists.set_override("a", "1");
	lists.set_override("b", "2");
	lists.set_override("c", "3");
	lists.remove_override(1);
	assert(lists.overrides.len() == 2 && lists.overrides[0] == "a = 1" && lists.overrides[1] == "c = 3");
	lists.set_quest("Q", "Step01");
	lists.set_flag("F", "x");
	lists.set_cutscene("C", true);
	lists.remove_story_row(0);
	assert(lists.story_rows.len() == 2 && lists.story_rows[0].kind == FLAG && lists.story_rows[0].second == "\"x\"");
	assert(test_seeds_tab::story_row_text(tmem, lists.story_rows[1]) == "Seen      C");
	lists.add_item_row(true, "Here", "Bombs");
	assert(test_seeds_tab::item_row_text(tmem, lists.item_rows[0]) == "Forbid  Bombs  at  Here");
	lists.clear();
	assert(lists.overrides.len() == 0 && lists.item_rows.len() == 0 && lists.story_rows.len() == 0);
}

fn void a_base_row_outside_the_drop_down_is_the_windows_settings() @test
{
	assert(test_seeds_tab::base_of_row(-1) == WINDOW);
	assert(test_seeds_tab::base_of_row(7) == WINDOW);
	assert(test_seeds_tab::base_of_row(4) == EXPERT);
	assert(test_seeds_tab::preset_of_base(HELL) == "Hell");
	assert(test_seeds_tab::preset_of_base(SETTINGS_STRING) == "");
}
