// Tests for goggles::settings::custompresets (src/settings/custompresets.c3): the two Zig test blocks of
// src/settings/custompresets.zig, and results of the Zig reference on varied presets and files
// (custompresets_zig_values.c3: name checks, save/remove sequences and the text they write, and files read back).
// Every file goes into a fresh folder under the system's temporary folder, never the program's own folder.
module goggles::tests::settings::custompresets_test;
import goggles::settings::custompresets;
import goggles::settings::settings;
import goggles::tests::settings::custompresets_zig_values;
import goggles::formats::toml;
import goggles::platform::env;
import goggles::core::fs;
import std::collections::list;
import std::io, std::time;

// ---------------------------------------------------------------------------------------------------------------------
// The Zig test blocks

fn void presets_survive_a_save_and_a_load() @test => @pool()
{
	CustomPresetList list;
	list.init(mem);
	defer list.free();
	Settings choices = settings::defaults();
	choices.set(OPEN_DOOR, settings::choice_value("open"));
	String settings_string = settings::to_string(tmem, &choices);
	list.save_preset("My \"Race\"", settings_string)!!;
	list.save_preset("Chill", settings_string)!!;
	// saving under an existing name replaces it
	assert(list.save_preset("Chill", settings_string)!! == 1);

	String text = custompresets::dumps(tmem, &list);
	toml::Document document = toml::parse(tmem, text, null)!!;
	toml::Value names = document.table("custom_presets")!!.get("names")!!;
	assert(names.kind == ARRAY);
	assert(names.array.len == 2);
	assert(names.array[0].string == "My \"Race\"");
}

fn void built_in_and_empty_names_are_refused() @test
{
	assert(@catch(custompresets::validate_preset_name("")) == custompresets::INVALID_PRESET_NAME);
	assert(@catch(custompresets::validate_preset_name("race")) == custompresets::INVALID_PRESET_NAME);
	assert(@catch(custompresets::validate_preset_name("Custom")) == custompresets::INVALID_PRESET_NAME);
	assert(@catch(custompresets::validate_preset_name("a|b")) == custompresets::INVALID_PRESET_NAME);
	custompresets::validate_preset_name("My Race")!!;
}

// ---------------------------------------------------------------------------------------------------------------------
// Against the Zig reference

fn void preset_names_are_checked_like_zig() @test
{
	foreach (index, zig_case : custompresets_zig_values::NAME_CASES)
	{
		bool valid = @ok(custompresets::validate_preset_name(zig_case.name));
		assert(valid == zig_case.valid, "name case %d (%s)", index, zig_case.name);
	}
}

fn void index_of_name_compares_exactly() @test
{
	CustomPresetList list;
	list.init(mem);
	defer list.free();
	list.save_preset("Chill", "x")!!;
	assert(list.index_of_name("Chill")!! == 0);
	assert(@catch(list.index_of_name("chill")) == custompresets::NO_PRESET_NAMED);
	assert(@catch(list.index_of_name("Chill ")) == custompresets::NO_PRESET_NAMED);
}

fn void saving_and_removing_presets_writes_what_zig_wrote() @test => @pool()
{
	String root = fresh_temporary_folder("goggles_custompresets_save_test");
	defer (void)fs::delete_tree(root);
	foreach (index, zig_case : custompresets_zig_values::SAVE_CASES)
	{
		CustomPresetList list;
		list.init(mem);
		defer list.free();
		foreach (step_index, step : zig_case.steps)
		{
			if (step.remove)
			{
				list.remove_preset(step.removed_index);
				continue;
			}
			String settings_string = custompresets_zig_values::SETTINGS_STRINGS[step.string_index];
			sz? result = list.save_preset(step.name, settings_string);
			if (catch failure = result)
			{
				assert(failure == custompresets::INVALID_PRESET_NAME);
				assert(step.result == -1, "case %d step %d refused", index, step_index);
			}
			else
			{
				assert(result == step.result, "case %d step %d gave %d", index, step_index, result);
			}
		}
		assert_list_is(&list, zig_case.names, zig_case.strings, index);
		String dump = custompresets::dumps(tmem, &list);
		assert(dump == zig_case.dump, "case %d dump:\n%s", index, dump);

		// save() writes exactly that text, through a temporary file.
		String folder = fs::join(tmem, root, string::tformat("case_%d", index));
		fs::make_path(folder)!!;
		ProgramEnvironment environment = test_environment(folder);
		String error_text = custompresets::save(tmem, &environment, &list);
		assert(error_text == "", "case %d save: %s", index, error_text);
		char[] written = fs::read_all(tmem, custompresets::path(tmem, &environment))!!;
		assert((String)written == zig_case.dump, "case %d file", index);
	}
}

fn void preset_files_load_like_zig() @test => @pool()
{
	String root = fresh_temporary_folder("goggles_custompresets_load_test");
	defer (void)fs::delete_tree(root);
	foreach (index, zig_case : custompresets_zig_values::LOAD_CASES)
	{
		String folder = fs::join(tmem, root, string::tformat("case_%d", index));
		fs::make_path(folder)!!;
		ProgramEnvironment environment = test_environment(folder);
		String file = custompresets::path(tmem, &environment);
		if (zig_case.has_file) fs::write_all(file, zig_case.file_text)!!;
		if (zig_case.folder_instead) fs::make_path(file)!!;

		List{String} messages;
		messages.init(tmem);
		CustomPresetList list = custompresets::load(mem, tmem, &environment, &messages);
		defer list.free();
		assert(messages.len() == zig_case.messages.len, "case %d: %d messages", index, messages.len());
		foreach (message_index, message : messages)
		{
			assert(message == zig_case.messages[message_index], "case %d message: %s", index, message);
		}
		assert_list_is(&list, zig_case.names, zig_case.strings, index);
		String dump = custompresets::dumps(tmem, &list);
		assert(dump == zig_case.dump, "case %d dump:\n%s", index, dump);
	}
}

fn void a_saved_file_loads_back_the_same_presets() @test => @pool()
{
	String root = fresh_temporary_folder("goggles_custompresets_round_trip_test");
	defer (void)fs::delete_tree(root);
	ProgramEnvironment environment = test_environment(root);
	foreach (index, zig_case : custompresets_zig_values::SAVE_CASES)
	{
		// The Zig program's file, read by this one.
		fs::write_all(custompresets::path(tmem, &environment), zig_case.dump)!!;
		List{String} messages;
		messages.init(tmem);
		CustomPresetList list = custompresets::load(mem, tmem, &environment, &messages);
		defer list.free();
		// Only the strings settings::from_string reads come back (the three extra ones in some cases are not
		// settings strings); everything that comes back must write the same file again when nothing was skipped.
		if (messages.len() == 0)
		{
			assert(custompresets::dumps(tmem, &list) == zig_case.dump, "round trip case %d", index);
		}
	}
}

fn void a_missing_app_folder_gives_an_error_text() @test => @pool()
{
	String root = fresh_temporary_folder("goggles_custompresets_missing_folder_test");
	defer (void)fs::delete_tree(root);
	ProgramEnvironment environment = test_environment(fs::join(tmem, root, "not_there"));
	CustomPresetList list;
	list.init(mem);
	defer list.free();
	String error_text = custompresets::save(tmem, &environment, &list);
	assert(error_text == "NotFound", "%s", error_text);
}

// ---------------------------------------------------------------------------------------------------------------------
// Helpers

fn void assert_list_is(CustomPresetList* list, String[] names, String[] strings, sz case_index) @local
{
	assert(list.presets.len() == names.len, "case %d: %d presets", case_index, list.presets.len());
	foreach (index, preset : list.presets)
	{
		assert(preset.name == names[index], "case %d name %d: %s", case_index, index, preset.name);
		assert(preset.settings_string == strings[index], "case %d string %d", case_index, index);
	}
}

// custompresets reads no environment variables, so the set stays empty (and never initialized).
EnvironmentVariables no_variables @local;

<* A ProgramEnvironment whose program folder is `app_dir`. *>
fn ProgramEnvironment test_environment(String app_dir) @local
{
	return { .variables = &no_variables, .app_dir = app_dir };
}

<* An empty folder under the system's temporary folder, allocated with tmem. *>
fn String fresh_temporary_folder(String name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String root = fs::join(tmem, (String)temporary_root, string::tformat("%s_%d", name, (long)time::now()));
	fs::delete_tree(root)!!;
	fs::make_path(root)!!;
	return root;
}
