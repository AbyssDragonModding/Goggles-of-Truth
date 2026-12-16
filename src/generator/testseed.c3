// Test seeds from a test plan's text (core/testplan), shared by `goggles_cli test` and the window's Test Seeds tab (debug
// builds), so both make the same seed from the same plan. Zig: src/generator/testseed.zig.
//
// `prepare` reads the plan and works out everything the generator needs: the settings (the plan's settings string, else
// the caller's base settings; then its preset, [settings] and [forbid] on top), the seed folder's name
// (GoT_<name>), the seed number and whether making it again is a rebuild. A rebuild keeps the folder's saves:
// the seed, settings and placements are the same, only the start changed, and a start only applies to new games.
//
// Memory: as in Zig (an arena), nothing is freed piecewise. Pass `tmem` inside a `@pool()` or an arena that lives as
// long as the Prepared value; the plan's text must live as long too (strings point into it).
module goggles::generator::testseed;
import goggles::generator::generator;
import goggles::core::fs, goggles::core::seedinfo, goggles::core::testplan;
import goggles::platform::longshot;
import goggles::settings::settings, goggles::settings::usersettings, goggles::settings::cosmetics;
import std::collections::list;

<* `prepare` refused the plan; the Problem's message says why. Zig: PrepareError.InvalidPlan. *>
excuse INVALID_PLAN;

<* What `prepare` worked out. Strings point into the plan text or memory from the allocator. *>
struct Prepared
{
	TestPlan plan;
	Request request;
	<* lines to show before generating (a remade folder, a rebuild) *>
	String[] notes;
}

<* Why `prepare` refused (set on INVALID_PLAN), in words a tester can act on. A zeroed Problem is Zig's `.{}`. *>
struct Problem
{
	String message;
}

<*
 A test seed taken from the window's or user_settings.toml's settings leaves out the settings that patch the game's
 code (exefs): the Bunny Hood Speed Mult. Why: Longshot asks the player to allow every seed that changes the game's code
 and builds the game again, so a speed left on from playing put that prompt on every test seed, though no test was
 about it (0.8.8 report). A plan that tests it turns it on in its [settings] (or names it in its settings string).
*>
fn void without_code_patches_from_base_settings(Settings* st) @local
{
	st.set(BUNNY_HOOD_SPEED_BOOST, settings::choice_value("off"));
}

<*
 The generator request for `plan_text`. `base` stands in when the plan has no settings string (the window's settings,
 or user_settings.toml for the command line). Fault: INVALID_PLAN with `problem.message` set. Nothing on disk is changed
 (a switched-off seed folder is only switched back on by the generator). Zig: prepare.
*>
fn Prepared? prepare(Allocator allocator, String plan_text, Settings base, String game_path, String out_dir, Problem* problem)
{
	testplan::Problem plan_problem;
	TestPlan? plan = testplan::parse(allocator, plan_text, &plan_problem);
	if (catch plan) return refuse(problem, plan_problem.message)~;

	// settings: the plan's settings string, else the base; then the plan's preset and [settings] on top
	Settings st = base;
	if (plan.settings_string.len > 0)
	{
		Settings? from_plan = settings::from_string(allocator, plan.settings_string);
		if (catch from_plan) return refuse(problem, "settings_string can't be read by this version")~;
		st = from_plan;
		settings::keep_settings_outside_string(&st, &base);
	}
	else
	{
		without_code_patches_from_base_settings(&st);
	}
	if (plan.preset.len > 0)
	{
		Preset*? preset = settings::find_preset(plan.preset);
		if (catch preset)
		{
			return refuse(problem, string::format(allocator, "no built-in preset named %s (Beginner, Standard, Expert, Hell, Race)", plan.preset))~;
		}
		st = settings::apply_preset(st, preset);
	}
	List{String} warnings;
	warnings.init(allocator);
	st = usersettings::apply_overrides(allocator, st, plan.setting_overrides, &warnings, "");
	// a test only means something with the settings it names: a setting that didn't apply stops it
	if (warnings.len() > 0) return refuse(problem, string::format(allocator, "[settings] %s", warnings[0]))~;
	// [forbid] adds to the settings' own Item Restrictions (it goes into the settings string, so a rebuild keeps it)
	if (plan.item_restrictions.len > 0)
	{
		List{String} restrictions;
		restrictions.init(allocator);
		restrictions.push_all(st.item_restrictions());
		foreach (entry : plan.item_restrictions)
		{
			bool already_there = false;
			foreach (existing : restrictions) if (existing == entry) already_there = true;
			if (!already_there) restrictions.push(entry);
		}
		st.set(ITEM_RESTRICTIONS, settings::list_value(restrictions.array_view()));
	}

	// [cosmetics]: the plan's colors over the game's own (not the window's: a test seed shows what its plan says)
	List{String} cosmetic_warnings;
	cosmetic_warnings.init(allocator);
	Cosmetics plan_cosmetics = cosmetics::read_toml_entries(allocator, plan.cosmetics_entries, &cosmetic_warnings, "");
	if (cosmetic_warnings.len() > 0) return refuse(problem, cosmetic_warnings[0])~;

	// GoT_<name>, or the plan's legacy GogglesOfTruth_<name> folder from before 0.9.0, made again in place
	String mod_name = longshot::seed_folder_name_in(allocator, out_dir, plan.name);
	String folder = fs::join(allocator, out_dir, mod_name);
	List{String} notes;
	notes.init(allocator);
	// the plan's seed made before and switched off since (another seed made after it renamed it _GoT_<name>):
	// made again in its own folder with its saves, not as a second copy beside it (test report:
	// _GoT_UNDERWATER1, "(2)", "(3)" piling up in the mods folder). The generator switches it back on, and
	// only once every check has passed: renamed here, a refused seed (the game running) left two seeds switched on.
	String switched_off = fs::join(allocator, out_dir, string::format(allocator, "_%s", mod_name));
	String switch_back_on_folder; // a null String: none
	if (!fs::exists(folder) && fs::is_dir(switched_off))
	{
		switch_back_on_folder = switched_off;
		notes.push(string::format(allocator, "%s is switched off: it is switched back on when the seed is made again", mod_name));
	}
	// empty: a random seed (Zig: null)
	String seed;
	if (plan.seed.len > 0) seed = plan.seed;
	bool rebuild = false;
	RebuildCheck check = generator::check_rebuild(allocator, switch_back_on_folder.ptr != null ? switch_back_on_folder : folder)!;
	switch (check.state)
	{
		case NOT_A_SEED:
			break;
		case OTHER_PLACEMENTS:
			notes.push(string::format(allocator, "note: %s was made by %s, whose placements differ; it is made anew", mod_name, check.info.release));
		case READY:
			SeedInfo info = check.info;
			if (seed.len == 0) seed = info.seed;
			String settings_string = settings::to_string(allocator, &st);
			String placements_text = seedinfo::format_test_placements(allocator, plan.placements);
			rebuild = seed == info.seed && settings_string == info.settings_string && placements_text == info.test_placements;
			if (rebuild)
			{
				notes.push(string::format(allocator, "%s exists with the same seed, settings and placements: rebuilt, its saves kept (a changed start only shows in a new game)", mod_name));
			}
			else
			{
				notes.push(string::format(allocator, "%s exists with other settings or placements: made anew with its seed %s", mod_name, seed));
			}
	}

	return {
		.plan = plan,
		.request = {
			.game_path = game_path,
			.out_dir = out_dir,
			.settings = st,
			.seed = seed,
			.mod_name = mod_name,
			.test_placements = plan.placements,
			.test_plan_text = plan_text,
			.rebuild = rebuild,
			.switch_back_on_folder = switch_back_on_folder,
			.cosmetics = plan_cosmetics,
			.has_cosmetics = true,
		},
		.notes = notes.array_view(),
	};
}

fn fault refuse(Problem* problem, String message) @local
{
	problem.message = message;
	return INVALID_PLAN;
}
