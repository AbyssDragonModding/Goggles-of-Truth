// Tests for goggles::generator::testseed (src/generator/testseed.c3): the Zig module's three tests, plus the rebuild
// notes (a folder made with the same seed, settings and placements is rebuilt; with other settings, made anew).
module goggles::tests::generator::testseed_test;
import goggles::generator::testseed, goggles::generator::generator;
import goggles::core::fs, goggles::core::seedinfo;
import goggles::settings::settings, goggles::settings::cosmetics;
import std::io, std::time, std::io::path;

// ------------------------------------------------------------------------------------- the Zig module's tests

fn void a_test_seed_leaves_the_bunny_hood_speed_patch_off_unless_its_plan_turns_it_on() @test
{
	@pool()
	{
		testseed::Problem problem;
		Settings base = settings::defaults();
		base.set(BUNNY_HOOD_SPEED_BOOST, settings::choice_value("2.5"));

		Prepared from_base = testseed::prepare(tmem, "name = \"UNIT3\"\nseed = \"S3\"", base, "game", "no such folder (unit test)", &problem)!!;
		assert(from_base.request.settings.choice(BUNNY_HOOD_SPEED_BOOST) == "off");

		Prepared plan_turns_it_on = testseed::prepare(tmem, "name = \"UNIT4\"\nseed = \"S4\"\n[settings]\nbunny_hood_speed_boost = \"2.0\"",
			base, "game", "no such folder (unit test)", &problem)!!;
		assert(plan_turns_it_on.request.settings.choice(BUNNY_HOOD_SPEED_BOOST) == "2.0");
	};
}

fn void a_plans_settings_forbid_list_and_folder() @test
{
	@pool()
	{
		// a folder that doesn't exist: never a seed folder, so nothing is read
		testseed::Problem problem;
		Prepared prepared = testseed::prepare(tmem,
			"name = \"UNIT1\"\nseed = \"S1\"\n[settings]\nshuffle_scrubs = true\n[forbid]\n\"KF Chest 1\" = \"Hookshot\"",
			settings::defaults(), "game", "no such folder (unit test)", &problem)!!;
		assert(prepared.request.mod_name == "GoT_UNIT1");
		assert(prepared.request.seed == "S1");
		assert(prepared.request.settings.flag(SHUFFLE_SCRUBS));
		assert(prepared.request.settings.item_restrictions()[0] == "KF Chest 1 | Hookshot");
		assert(!prepared.request.rebuild && prepared.notes.len == 0);
		// the plan's own colors over the game's (none here: the game's own)
		assert(prepared.request.has_cosmetics);
		Cosmetics shown = prepared.request.chosen_cosmetics();
		assert(shown.equals(&cosmetics::GAME_DEFAULTS));
		assert(prepared.request.test_plan_text.starts_with("name = \"UNIT1\""));

		Prepared? refused = testseed::prepare(tmem, "name = \"A\"\n[settings]\nno_such = true", settings::defaults(), "g", "o", &problem);
		assert(@catch(refused) == testseed::INVALID_PLAN);
		assert(problem.message.len > 0);
	};
}

fn void a_switched_off_seed_folder_stays_switched_off_until_the_generator_makes_the_seed() @test
{
	@pool()
	{
		String mods_folder = make_scratch_folder("switched_off");
		defer (void)fs::delete_tree(mods_folder);
		// a legacy seed folder (before 0.9.0): it stays the plan's folder, so it is made again in place with its saves
		String switched_off_folder = fs::join(tmem, mods_folder, "_GogglesOfTruth_UNIT2");
		fs::make_path(switched_off_folder)!!;

		testseed::Problem problem;
		Prepared prepared = testseed::prepare(tmem, "name = \"UNIT2\"\nseed = \"S2\"", settings::defaults(), "game", mods_folder, &problem)!!;
		// preparing touches nothing: a refused seed (the game running) must leave the mods folder as it was
		assert(fs::is_dir(switched_off_folder));
		assert(!fs::exists(fs::join(tmem, mods_folder, "GogglesOfTruth_UNIT2")));
		assert(prepared.request.switch_back_on_folder == switched_off_folder);
		assert(prepared.request.mod_name == "GogglesOfTruth_UNIT2");
		assert(prepared.notes.len == 1 && prepared.notes[0].contains("is switched off"), "%s", prepared.notes);
	};
}

// ------------------------------------------------------------------------------------------------ rebuilds

fn void a_seed_folder_with_the_same_seed_settings_and_placements_is_rebuilt() @test
{
	@pool()
	{
		String mods_folder = make_scratch_folder("rebuild");
		defer (void)fs::delete_tree(mods_folder);
		String folder = fs::join(tmem, mods_folder, "GogglesOfTruth_UNIT5");
		fs::make_path(folder)!!;
		String plan_text = "name = \"UNIT5\"\n[place]\n\"KF Chest 1\" = \"Hookshot\"";
		testseed::Problem problem;

		// the folder's settings.txt as the generator wrote it (seed S5, default settings, the plan's placement)
		Settings st = settings::defaults();
		st.set(BUNNY_HOOD_SPEED_BOOST, settings::choice_value("off"));
		String settings_string = settings::to_string(tmem, &st);
		fs::write_all(fs::join(tmem, folder, "settings.txt"),
			generator::settings_text(tmem, "S5", settings_string,
				seedinfo::format_test_placements(tmem, { { .location = "KF Chest 1", .item = "Hookshot" } })))!!;
		Prepared same = testseed::prepare(tmem, plan_text, settings::defaults(), "game", mods_folder, &problem)!!;
		assert(same.request.rebuild && same.request.seed == "S5", "%s", same.notes);
		assert(same.notes.len == 1 && same.notes[0].contains("rebuilt, its saves kept"), "%s", same.notes);

		// other settings: made anew with the folder's seed
		Settings scrubs = settings::defaults();
		scrubs.set(SHUFFLE_SCRUBS, settings::boolean_value(true));
		Prepared other = testseed::prepare(tmem, plan_text, scrubs, "game", mods_folder, &problem)!!;
		assert(!other.request.rebuild && other.request.seed == "S5");
		assert(other.notes[0].contains("made anew with its seed S5"), "%s", other.notes);

		// another logic version: made anew, its own seed (none here: a random one later)
		fs::write_all(fs::join(tmem, folder, "settings.txt"),
			"Goggles of Truth Randomizer 0.7.5\nPlacement version: 0.7.3\nSeed: OLD\nSettings string: eNqX\n")!!;
		Prepared older = testseed::prepare(tmem, plan_text, settings::defaults(), "game", mods_folder, &problem)!!;
		assert(!older.request.rebuild && older.request.seed.len == 0);
		assert(older.notes[0] == "note: GogglesOfTruth_UNIT5 was made by 0.7.5, whose placements differ; it is made anew", "%s", older.notes);
	};
}

// ---------------------------------------------------------------------------------------------------------- helpers

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_testseed_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return folder;
}
