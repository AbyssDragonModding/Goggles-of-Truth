// Tests for goggles::ui::app (src/ui/app.c3) and goggles::ui::ui_script: the parts that decide what the window shows,
// without a Raven window. Zig's App.zig and UiScript.zig have no tests;
// the Starting Inventory rows, picker labels, greyed-out settings and preset matches are checked against the frozen
// Zig code (test/ui/app_zig_values.c3, made by app-parity-harness.zig), the other texts are App.zig's own.
module goggles::tests::ui::app;
import goggles::ui::app, goggles::ui::ui_script, goggles::tests::ui::app_zig_values;
import goggles::core::fs, goggles::core::error_context, goggles::game::gamecheck;
import goggles::settings::settings, goggles::settings::table, goggles::settings::startinventory;
import goggles::settings::randomize, goggles::platform::saves, goggles::version;
import std::io, raven;

// ------------------------------------------------------------------------------------- against the Zig values

fn void starting_inventory_rows_match_zig() @test
{
	usz case_index = 0;
	foreach (entry_index, &entry : startinventory::ENTRIES)
	{
		for (sz copies = 0; copies <= entry.max_copies; copies++)
		{
			String expected = app_zig_values::START_ENTRY_TEXTS[case_index++];
			@pool()
			{
				String text = app::start_entry_text(tmem, entry_index, copies);
				assert(text == expected, "entry %d copies %d: got '%s', want '%s'", entry_index, copies, text, expected);
			};
		}
	}
	assert(case_index == app_zig_values::START_ENTRY_TEXTS.len);
}

fn void start_picker_labels_match_zig() @test
{
	assert(app::START_PICKER_LABELS.len == app_zig_values::START_PICKER_LABELS.len);
	foreach (index, label : app::START_PICKER_LABELS)
	{
		assert(label.str_view() == app_zig_values::START_PICKER_LABELS[index], "label %d: %s", index, label);
	}
}

fn void greyed_out_settings_match_zig() @test
{
	foreach (zig_case : app_zig_values::DEPENDENT_CASES)
	{
		SettingKey key = settings::key_by_name(zig_case.key)!!;
		settings::Settings st = settings::defaults();
		if (settings::spec(key).kind == BOOLEAN)
		{
			st.set(key, settings::boolean_value(zig_case.value == "true"));
		}
		else
		{
			st.set(key, settings::choice_value(zig_case.value));
		}
		assert(zig_case.enabled.len == app::DEPENDENTS.len);
		foreach (index, dependent : app::DEPENDENTS)
		{
			bool want = zig_case.enabled[index] == '1';
			assert(app::dependent_is_enabled(&st, dependent) == want, "%s=%s: dependent %d", zig_case.key, zig_case.value, index);
		}
	}
}

fn void preset_index_matches_zig() @test
{
	foreach (zig_case : app_zig_values::PRESET_CASES)
	{
		settings::Settings st = settings::defaults();
		if (zig_case.preset.len > 0) st = settings::apply_preset(st, settings::find_preset(zig_case.preset)!!);
		if (zig_case.changed)
		{
			st.set(BRIDGE_MEDALLIONS, settings::int_value(st.integer(BRIDGE_MEDALLIONS) == 1 ? 2 : 1));
		}
		settings::Settings[2] saved = { settings::defaults(), st };
		usz index = app::preset_index_for_settings(&st, zig_case.saved_as_custom ? saved[..] : (settings::Settings[]){});
		assert(index == zig_case.index, "%s changed=%s saved=%s: got %d, want %d", zig_case.preset, zig_case.changed,
			zig_case.saved_as_custom, index, zig_case.index);
	}
}

// ---------------------------------------------------------------------------------------------- App's texts

fn void tier_label_names_each_tier() @test
{
	foreach (&entry : startinventory::ENTRIES)
	{
		if (entry.label != "Hookshot / Longshot") continue;
		assert(app::tier_label(entry, 0) == "Hookshot");
		assert(app::tier_label(entry, 1) == "Longshot");
		// past the label's parts: the tier's item key
		assert(app::tier_label(entry, 1) != "");
		return;
	}
	assert(false, "no Hookshot / Longshot entry");
}

fn void count_texts_say_one_and_many() @test => @pool()
{
	assert(app::restriction_count_text(tmem, 0) == "No rules");
	assert(app::restriction_count_text(tmem, 1) == "1 rule");
	assert(app::restriction_count_text(tmem, 3) == "3 rules");
	assert(app::start_count_text(tmem, 0) == "Nothing chosen");
	assert(app::start_count_text(tmem, 1) == "1 item at the start");
	assert(app::start_count_text(tmem, 4) == "4 items at the start");
}

fn void randomize_actions_give_their_scope() @test => @pool()
{
	RandomizeScope all = app::randomize_scope_of_action("rando.randomize.all")!!;
	assert(all.kind == ALL);
	RandomizeScope tab = app::randomize_scope_of_action("rando.randomize.tab.World")!!;
	assert(tab.kind == TAB && tab.tab == "World");
	RandomizeScope group = app::randomize_scope_of_action("rando.randomize.group.World/Rainbow Bridge")!!;
	assert(group.kind == GROUP && group.tab == "World" && group.group == "Rainbow Bridge");
	assert(!@ok(app::randomize_scope_of_action("rando.randomize.group.World")));
	assert(!@ok(app::randomize_scope_of_action("rando.generate")));

	assert(app::randomized_line(tmem, all, 12) == "Randomized every gameplay setting: 12 settings changed (Experimental options and Logic Rules are left alone).");
	assert(app::randomized_line(tmem, tab, 3) == "Randomized the World tab: 3 settings changed (Experimental options and Logic Rules are left alone).");
	assert(app::randomized_line(tmem, group, 0) == "Randomized Rainbow Bridge: 0 settings changed (Experimental options and Logic Rules are left alone).");
}

fn void every_setting_has_a_randomize_action_that_reads_back() @test => @pool()
{
	foreach (&spec : table::SPECS)
	{
		String action = string::tformat("%s%s/%s", app::RANDOMIZE_GROUP_PREFIX, spec.tab, spec.group);
		RandomizeScope scope = app::randomize_scope_of_action(action)!!;
		assert(scope.tab == spec.tab && scope.group == spec.group, "%s", action);
	}
}

fn void path_actions_name_their_field() @test
{
	assert(app::path_field_of_action("rando.path.romfs") == GAME);
	assert(app::path_field_of_action("rando.browse.romfs") == GAME);
	assert(app::path_field_of_action("rando.path.out") == OUTPUT);
	assert(app::path_field_of_action("rando.path.seed") == SEED);
	assert(app::path_field_of_action("rando.path.longshot") == LONGSHOT);
	assert(app::path_field_of_action("rando.path.emulator") == EMULATOR);
	assert(app::path_field_of_action("rando.path.emugame") == EMULATOR_GAME);
	assert(app::path_field_of_action("rando.path.name") == NAME);
}

fn void auto_detect_uses_one_and_lists_several() @test
{
	assert(app::auto_detect_outcome_for(0) == NONE_FOUND);
	assert(app::auto_detect_outcome_for(1) == USE_THE_ONLY_ONE);
	assert(app::auto_detect_outcome_for(2) == LET_THE_PLAYER_CHOOSE);
	assert(app::auto_detect_outcome_for(7) == LET_THE_PLAYER_CHOOSE);
}

fn void custom_preset_save_errors_become_fs_faults() @test
{
	assert(app::fs_fault_of_zig_name("NotFound") == fs::NOT_FOUND);
	assert(app::fs_fault_of_zig_name("AccessDenied") == fs::ACCESS_DENIED);
	assert(app::fs_fault_of_zig_name("AlreadyExists") == fs::ALREADY_EXISTS);
	assert(app::fs_fault_of_zig_name("IoFailed") == fs::IO_FAILED);
	assert(app::fs_fault_of_zig_name("OutOfMemory") == fs::OUT_OF_MEMORY);
	assert(app::fs_fault_of_zig_name("SomethingElse") == app::SAVE_FAILED);
}

fn void game_check_lines_follow_the_check() @test => @pool()
{
	GameCheck good = { .ok = true, .status = OK, .message = "Supported version 1.0.1", .sha256 = "ab12" };
	GameCheckView view = app::game_check_view(tmem, good, true);
	assert(view.text == "Supported version 1.0.1  (from the .nup)" && view.color == SUCCESS);
	assert(view.hash_text == "exefs/main SHA-256: ab12" && view.hash_color == SUCCESS);
	view = app::game_check_view(tmem, good, false);
	assert(view.text == "Supported version 1.0.1  (exefs found next to the romfs folder)");

	GameCheck missing = { .ok = false, .status = MISSING, .message = "No game chosen.\nPick one." };
	view = app::game_check_view(tmem, missing, false);
	assert(view.text == "No game chosen.\nPick one." && view.color == MUTED);
	assert(view.hash_text == "exefs/main SHA-256: -" && view.hash_color == MUTED);

	GameCheck wrong = { .ok = false, .status = UNSUPPORTED, .message = "Version 1.0.0 isn't supported.\nUpdate it.", .sha256 = "ff" };
	view = app::game_check_view(tmem, wrong, false);
	assert(view.text == "Version 1.0.0 isn't supported." && view.color == DANGER);
	assert(view.hash_text == "exefs/main SHA-256: ff" && view.hash_color == DANGER);
}

fn void seed_rows_mark_the_active_and_owning_seed() @test => @pool()
{
	assert(app::seed_row_text(tmem, true, true, "GogglesOfTruth_1") == "\u25B6 \u2605 GogglesOfTruth_1");
	assert(app::seed_row_text(tmem, false, true, "GogglesOfTruth_2") == "    \u2605 GogglesOfTruth_2");
	assert(app::seed_row_text(tmem, true, false, "GogglesOfTruth_3") == "\u25B6     GogglesOfTruth_3");
	assert(app::seed_row_text(tmem, false, false, "x") == "        x");
}

fn void saves_label_names_the_target_and_its_saves() @test => @pool()
{
	SaveTarget longshot = { .kind = LONGSHOT, .mods = "C:\\g\\mods" };
	assert(app::saves_label_text(tmem, longshot, "C:\\g\\mods") == "Longshot seeds in C:\\g\\mods.  Game saves: none yet (the game hasn't saved)");
	SaveTarget emulator = { .kind = EMULATOR, .save_dirs = { "a", "b" }, .note = "the emulator reads its mods elsewhere" };
	assert(app::saves_label_text(tmem, emulator, "L") == "WARNING: the emulator reads its mods elsewhere.  emulator seeds in L.  Game saves: a, b");
}

fn void bottom_frame_toggles_and_loads() @test
{
	assert(app::bottom_frame_collapsed_after(false, { .kind = TOGGLE_PRESSED }) == true);
	assert(app::bottom_frame_collapsed_after(true, { .kind = TOGGLE_PRESSED }) == false);
	assert(app::bottom_frame_collapsed_after(false, { .kind = COLLAPSED_STATE_LOADED, .collapsed = true }) == true);
	assert(app::bottom_frame_collapsed_after(true, { .kind = COLLAPSED_STATE_LOADED, .collapsed = false }) == false);
	assert(app::bottom_frame_toggle_text(true).str_view() == "\u25B8 Show");
	assert(app::bottom_frame_toggle_text(false).str_view() == "\u25BE Hide");
}

excuse SOME_FAILURE;

fn void failure_log_line_takes_the_first_line_or_the_error() @test => @pool()
{
	ErrorContext context = error_context::make(app::GENERATION_FAILED, "Seed generation");
	assert(app::failure_log_line(tmem, context, "A check has no item.\nmore") == "ERROR: A check has no item.");
	assert(app::failure_log_line(tmem, context, "") == "ERROR: Seed generation (GenerationFailed)");
}

fn void window_title_names_the_release_and_a_debug_build() @test => @pool()
{
	String release_title = string::tformat("Goggles of Truth Randomizer  \u00B7  v%s", version::RELEASE_VERSION);
	assert(app::window_title_text(tmem, false) == release_title);
	assert(app::window_title_text(tmem, true) == string::tformat("%s  \u00B7  Debug Build", release_title));
}

fn void unused_name_keeps_an_unknown_folder_name() @test => @pool()
{
	String out = "this folder does not exist (app_test)";
	assert(app::unused_name_in_folder(tmem, out, "") == "");
	assert(app::unused_name_in_folder(tmem, out, "My Seed") == "My Seed");
}

fn void find_errors_name_the_kind() @test
{
	assert(app::widget_type_name(LABEL) == "raven.Label");
	assert(app::widget_type_name(TAB_VIEW) == "raven.TabView");
}

fn void fail_keeps_the_reason() @test
{
	fault failure = app::fail("the widget %s is missing", "x");
	assert(failure == app::WINDOW_FAILED);
	assert(app::failure_message() == "the widget x is missing");
}

// ------------------------------------------------------------------------------------------------ UiScript

fn void script_steps_skip_blanks_and_comments() @test => @pool()
{
	String[] steps = ui_script::script_steps(tmem, "# a script\r\n\r\n  tab mm_page \r\nclick x row 2\n#done\nquit");
	assert(steps.len == 3);
	assert(steps[0] == "tab mm_page");
	assert(steps[1] == "click x row 2");
	assert(steps[2] == "quit");
}

fn void targets_name_their_place() @test
{
	Target target = ui_script::parse_target("mm_row_check")!!;
	assert(target.name == "mm_row_check" && target.place.kind == WINDOW);
	target = ui_script::parse_target("mm_row_check  row 3")!!;
	assert(target.place.kind == MOD_ROW && target.place.row == 3);
	target = ui_script::parse_target("ok dialog")!!;
	assert(target.place.kind == DIALOG);
	target = ui_script::parse_target("check chooser_row 0")!!;
	assert(target.place.kind == CHOOSER_ROW && target.place.row == 0);
	assert(!@ok(ui_script::parse_target("x column 3")));
	assert(!@ok(ui_script::parse_target("x row")));
	assert(!@ok(ui_script::parse_target("x row two")));
	assert(!@ok(ui_script::parse_target("")));
}

fn void words_split_on_spaces() @test
{
	Words words = { .text = "choose  combo   Item  Text " };
	assert(words.next()!! == "choose");
	assert(words.next()!! == "combo");
	assert(words.rest() == "Item  Text ");
	assert(words.next()!! == "Item");
	assert(words.next()!! == "Text");
	assert(!@ok(words.next()));
}

fn void keys_and_step_errors_have_zig_names() @test
{
	assert(ui_script::key_of_name("delete")!! == Key.DELETE);
	assert(ui_script::key_of_name("escape")!! == Key.ESCAPE);
	assert(!@ok(ui_script::key_of_name("space")));
	assert(ui_script::step_error_name(ui_script::UNKNOWN_STEP) == "UnknownStep");
	assert(ui_script::step_error_name(ui_script::BAD_STEP) == "BadStep");
	assert(ui_script::step_error_name(ui_script::WIDGET_NOT_FOUND) == "WidgetNotFound");
}
