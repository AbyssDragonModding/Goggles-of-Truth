// Tests for goggles::settings::usersettings (src/settings/usersettings.c3): the three Zig test blocks of
// src/settings/usersettings.zig, and the Zig reference's results on varied files (usersettings_zig_values.c3): old,
// odd and broken user_settings.toml files, old ~/.ootr_remake.json files, each preset, test-plan style overrides and a
// save that fails. Every file goes into a fresh folder under the system's temp folder, never next to the program.
module goggles::tests::settings::usersettings;
import goggles::settings::usersettings;
import goggles::settings::settings;
import goggles::settings::table;
import goggles::settings::cosmetics;
import goggles::tests::settings::usersettings_zig_values;
import goggles::tests::zig_release_text;
import goggles::formats::toml;
import goggles::core::fs;
import goggles::platform::env;
import std::collections::list;
import std::io, std::time;

// ---------------------------------------------------------------------------------------------------------------------
// The Zig test blocks

fn void skip_area_intro_cutscenes_from_an_older_file_turns_on_skip_cutscenes() @test => @pool()
{
	List{String} warnings;
	warnings.init(tmem);
	// the window wrote every setting, so the old file has Skip Cutscenes off too, before or after it
	toml::Entry[2] entries = {
		{ .key = "skip_area_intros", .value = toml::bool_value(true) },
		{ .key = "skip_story_scenes", .value = toml::bool_value(false) },
	};
	Settings result = usersettings::apply_overrides(tmem, settings::defaults(), &entries, &warnings, "");
	assert(result.flag(SKIP_STORY_SCENES));
	assert(warnings.len() == 0);
	toml::Entry[1] off = { { .key = "skip_area_intros", .value = toml::bool_value(false) } };
	assert(!usersettings::apply_overrides(tmem, settings::defaults(), &off, &warnings, "").flag(SKIP_STORY_SCENES));
}

fn void the_bottom_frames_folded_state_is_written_to_the_app_table_and_read_back() @test => @pool()
{
	Settings defaults = settings::defaults();
	foreach (collapsed : (bool[2]) { true, false })
	{
		App app = usersettings::DEFAULT_APP;
		app.bottom_frame_collapsed = collapsed;
		String text = usersettings::dumps(tmem, &defaults, {}, app);
		toml::Document document = toml::parse(tmem, text)!!;
		toml::Table* app_table = document.table("app")!!;
		toml::Value value = app_table.get("bottom_frame_collapsed")!!;
		assert(value.kind == BOOL);
		assert(value.boolean == collapsed);
	}
}

fn void the_cosmetics_table_is_written_and_read_back_with_the_windows_options() @test => @pool()
{
	Settings defaults = settings::defaults();
	App window_options = usersettings::DEFAULT_APP;
	window_options.cosmetics.choose_color(NAVI_GLOW, { .red = 0x00, .green = 0xFF, .blue = 0x80 });
	String text = usersettings::dumps(tmem, &defaults, {}, window_options);
	toml::Document document = toml::parse(tmem, text)!!;
	List{String} warnings;
	warnings.init(tmem);
	Cosmetics read_back = cosmetics::read_toml_entries(tmem, document.table("cosmetics")!!.entries.array_view(),
		&warnings, "");
	assert(window_options.cosmetics.equals(&read_back));
	// the settings string's table is not where cosmetics go
	assert(!@ok(document.table("settings")!!.get("navi_glow")));
}

fn void the_new_colors_each_seed_switch_is_written_to_the_app_table_and_read_back() @test => @pool()
{
	Settings defaults = settings::defaults();
	assert(!usersettings::DEFAULT_APP.new_navi_and_tunic_colors_each_seed);
	foreach (turned_on : (bool[2]) { true, false })
	{
		App app = usersettings::DEFAULT_APP;
		app.new_navi_and_tunic_colors_each_seed = turned_on;
		String text = usersettings::dumps(tmem, &defaults, {}, app);
		toml::Document document = toml::parse(tmem, text)!!;
		toml::Value value = document.table("app")!!.get(usersettings::NEW_COLORS_EACH_SEED_KEY)!!;
		assert(value.kind == BOOL && value.boolean == turned_on);
		// a seed's colors stay in [cosmetics]; how they are chosen is the window's, in [app]
		assert(!@ok(document.table("cosmetics")!!.get(usersettings::NEW_COLORS_EACH_SEED_KEY)));
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// The Zig reference's results
//
// Compared as the Zig reference wrote the file: without the settings and [app] options added since, its default
// theme, and the preset line naming its presets (zig_release_text).

<* FNV-1a 64, as the Zig harness hashes each written file. *>
fn ulong fnv1a(String text) @local
{
	ulong hash = 0xcbf29ce484222325;
	foreach (c : text)
	{
		hash ^= c;
		hash *= 0x100000001b3;
	}
	return hash;
}

<* The lines, each ending in '\n', with the home folder written as <HOME> (as the Zig data has them). *>
fn String joined_lines(String[] lines, String home) @local
{
	DString joined;
	joined.init(tmem);
	foreach (line : lines)
	{
		joined.append(line.treplace(home, "<HOME>"));
		joined.append('\n');
	}
	return joined.str_view();
}

<* A fresh folder under the system's temp folder, deleted again by the caller. *>
fn String fresh_test_folder(String name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String root = fs::join(tmem, (String)temporary_root, string::tformat("goggles_usersettings_test_%s_%d", name,
		(long)time::now()));
	fs::delete_tree(root)!!;
	fs::make_path(root)!!;
	return root;
}

<*
 Whether `toml_text` (a user_settings.toml) chooses Raven Dark itself: its [app] theme is "raven_dark". Since 0.9.0
 that is also the default, which the Zig reference wrote as "goggles_of_truth" (zig_release_text::with_zig_default_theme).
*>
fn bool chooses_raven_dark(String toml_text) @local
{
	toml::Document? document = toml::parse(tmem, toml_text);
	if (catch document) return false;
	toml::Table*? app_table = document.table("app");
	if (catch app_table) return false;
	toml::Value? theme = app_table.get("theme");
	if (catch theme) return false;
	return theme.kind == STRING && theme.string == "raven_dark";
}

fn void an_old_file_with_a_mod_folder_name_still_loads_and_the_name_is_dropped() @test => @pool()
{
	// the window had a "Mod folder name" field until 0.9.0; a file that names one must load without a message
	String root = fresh_test_folder("old_folder_name");
	defer (void)fs::delete_tree(root);
	fs::write_all(fs::join(tmem, root, usersettings::FILE_NAME),
		"[paths]\ngame = \"C:/game.nup\"\noutput = \"C:/mods\"\nname = \"My Seed\"\nmod_name = \"My Seed\"\n")!!;
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = root };
	Loaded loaded = usersettings::load(tmem, &environment);
	assert(loaded.messages.len == 0, "%s", loaded.messages);
	assert(loaded.paths.game == "C:/game.nup" && loaded.paths.output == "C:/mods");
	Settings defaults = settings::defaults();
	assert(!usersettings::dumps(tmem, &defaults, loaded.paths, loaded.app).contains("My Seed"));
}

fn void varied_files_load_and_write_like_zig() @test => @pool()
{
	String root = fresh_test_folder("load");
	defer (void)fs::delete_tree(root);
	Settings defaults = settings::defaults();
	// the Zig file, without the settings added since (zig_release_text)
	assert(zig_release_text::with_zig_default_theme(zig_release_text::without_new_app_options(
		zig_release_text::without_new_setting_lines(usersettings::dumps(tmem, &defaults, {}, usersettings::DEFAULT_APP))),
		false) == usersettings_zig_values::DEFAULT_FILE);

	foreach (usz index, zig_case : usersettings_zig_values::LOAD_CASES)
	{
		String case_folder = fs::join(tmem, root, string::tformat("case%d", index));
		String app_folder = fs::join(tmem, case_folder, "app");
		String home_folder = fs::join(tmem, case_folder, "home");
		fs::make_path(app_folder)!!;
		fs::make_path(home_folder)!!;
		String settings_file = fs::join(tmem, app_folder, usersettings::FILE_NAME);
		String json_file = fs::join(tmem, home_folder, usersettings::OLD_JSON_FILE_NAME);
		if (zig_case.has_toml) fs::write_all(settings_file, zig_case.toml)!!;
		if (zig_case.toml_is_folder) fs::make_path(settings_file)!!;
		if (zig_case.has_json) fs::write_all(json_file, zig_case.json)!!;
		if (zig_case.json_is_folder) fs::make_path(json_file)!!;
		EnvironmentVariables variables;
		variables.init(tmem);
		variables.set("HOME", home_folder);
		variables.set("USERPROFILE", home_folder);
		ProgramEnvironment environment = { .variables = &variables, .app_dir = app_folder };

		Loaded loaded = usersettings::load(tmem, &environment);
		String messages = joined_lines(loaded.messages, home_folder);
		// (recorded on Windows: elsewhere the path to the old json file has this system's separator)
		String expected_messages = env::WIN32 ? zig_case.messages : zig_case.messages.treplace("<HOME>\\", "<HOME>/");
		assert(messages == expected_messages, "case %d (%s) messages:\n%s", index, zig_case.name, messages);
		String written = usersettings::dumps(tmem, &loaded.settings, loaded.paths, loaded.app);
		// compared without the settings added since the Zig reference (zig_release_text)
		String written_as_zig = zig_release_text::with_zig_default_theme(zig_release_text::without_new_app_options(
			zig_release_text::with_zig_preset_line(zig_release_text::without_new_setting_lines(written), &loaded.settings)),
			zig_case.has_toml && chooses_raven_dark(zig_case.toml));
		assert(written_as_zig.len == zig_case.written_length && fnv1a(written_as_zig) == zig_case.written_hash,
			"case %d (%s) written:\n%s", index, zig_case.name, written);

		// the written file reads back to the same file, without a message
		String again_folder = fs::join(tmem, case_folder, "again");
		fs::make_path(again_folder)!!;
		fs::write_all(fs::join(tmem, again_folder, usersettings::FILE_NAME), written)!!;
		ProgramEnvironment again = { .variables = &variables, .app_dir = again_folder };
		Loaded loaded_again = usersettings::load(tmem, &again);
		assert(loaded_again.messages.len == 0, "case %d (%s) read back with messages", index, zig_case.name);
		assert(usersettings::dumps(tmem, &loaded_again.settings, loaded_again.paths, loaded_again.app) == written,
			"case %d (%s) read back differently", index, zig_case.name);

		// save writes the same text
		if (!zig_case.toml_is_folder)
		{
			usersettings::save(&environment, &loaded.settings, loaded.paths, loaded.app)!!;
			char[] saved = fs::read_all(tmem, settings_file)!!;
			assert((String)saved == written, "case %d (%s) saved differently", index, zig_case.name);
		}
	}
}

fn void each_preset_writes_like_zig() @test => @pool()
{
	assert(zig_release_text::ZIG_PRESETS.len == usersettings_zig_values::PRESET_CASES.len);
	foreach (usz index, zig_case : usersettings_zig_values::PRESET_CASES)
	{
		Preset* preset = &zig_release_text::ZIG_PRESETS[index];
		assert(preset.name == zig_case.name);
		Settings with_preset = settings::apply_preset(settings::defaults(), preset);
		App app = usersettings::DEFAULT_APP;
		app.theme = "raven_dark";
		app.bottom_frame_collapsed = true;
		app.cosmetics.choose_color(HEARTS, { .red = 1, .green = 2, .blue = 3 });
		Paths paths = { .game = "g", .output = "o", .longshot = "l", .emulator = "e", .emulator_game = "eg" };
		// the theme is chosen: Raven Dark, as the Zig reference wrote it too
		String written = zig_release_text::with_zig_default_theme(zig_release_text::without_new_app_options(
			zig_release_text::with_zig_preset_line(zig_release_text::without_new_setting_lines(
			usersettings::dumps(tmem, &with_preset, paths, app)), &with_preset)), true);
		assert(written.len == zig_case.written_length && fnv1a(written) == zig_case.written_hash,
			"preset %s written:\n%s", zig_case.name, written);
	}
}

fn void overrides_on_a_preset_apply_like_zig() @test => @pool()
{
	Settings expert = settings::apply_preset(settings::defaults(), zig_release_text::find_zig_preset("Expert")!!);
	foreach (usz index, zig_case : usersettings_zig_values::OVERRIDE_CASES)
	{
		toml::Document document = toml::parse(tmem, zig_case.toml)!!;
		List{String} warnings;
		warnings.init(tmem);
		Settings result = usersettings::apply_overrides(tmem, expert, document.table("settings")!!.entries.array_view(),
			&warnings, "plan: ");
		String joined = joined_lines(warnings.array_view(), "\x01");
		assert(joined == zig_case.warnings, "override %d warnings:\n%s", index, joined);
		String written = zig_release_text::with_zig_default_theme(zig_release_text::without_new_app_options(
			zig_release_text::with_zig_preset_line(zig_release_text::without_new_setting_lines(
			usersettings::dumps(tmem, &result, {}, usersettings::DEFAULT_APP)), &result)), false);
		assert(written.len == zig_case.written_length && fnv1a(written) == zig_case.written_hash,
			"override %d written:\n%s", index, written);
	}
}

fn void saving_into_a_missing_folder_fails_like_zig() @test => @pool()
{
	String root = fresh_test_folder("save");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = fs::join(tmem, root, "no", "such", "folder") };
	Settings defaults = settings::defaults();
	fault failure = @catch(usersettings::save(&environment, &defaults, {}, usersettings::DEFAULT_APP));
	// Zig gave the fault's name as text
	assert(failure == fs::NOT_FOUND);
	assert(usersettings_zig_values::SAVE_INTO_MISSING_FOLDER == "NotFound");
}

fn void the_file_sits_next_to_the_program() @test => @pool()
{
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = "program folder" };
	assert(usersettings::path(tmem, &environment) == fs::join(tmem, "program folder", "user_settings.toml"));
}
