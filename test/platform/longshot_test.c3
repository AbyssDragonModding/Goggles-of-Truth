// Tests for goggles::platform::longshot (src/platform/longshot.c3): the six tests of Zig's longshot.zig, same cases and
// expectations, plus checks of the profile.json text against what the Zig reference writes.
//
// Every test works in a fresh folder under the system's temporary folder, with its own fake environment variables
// (home, LOCALAPPDATA, XDG_DATA_HOME, LONGSHOT_LAUNCHER_HOME all pointing inside it): the real Longshot folders of the
// user are never read or written.
module goggles::tests::platform::longshot;
import goggles::platform::longshot, goggles::platform::env, goggles::core::fs;
import std::io, std::time;

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_longshot_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

<* Writes `data` to `path`, making its folder first. *>
fn void write_file_and_folders(String path, String data) @local
{
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, data)!!;
}

fn void other_mods_that_replace_a_seeds_files_are_found() @test => @pool()
{
	String mods = make_scratch_folder("clashes");
	defer (void)fs::delete_tree(mods);
	String[2][] files = {
		{ "GogglesOfTruth_NEW", "romfs/Mals/USen.Product.110.sarc.zs" },
		{ "GogglesOfTruth_NEW", "romfs/Pack/Actor/Item_PS1_Scale.pack.zs" },
		// a text mod (as LinkleConversion): its texts replace the seed's
		{ "LinkleConversion", "romfs/Mals/USen.Product.110.sarc.zs" },
		{ "LinkleConversion", "romfs/Model/Link.bfres.zs" },
		// a mod with nothing in common, a switched-off one and another seed: not reported
		{ "Textures", "romfs/Model/Tree.bfres.zs" },
		{ "_OffMod", "romfs/Mals/USen.Product.110.sarc.zs" },
		{ "_GogglesOfTruth_OLD", "romfs/Mals/USen.Product.110.sarc.zs" },
	};
	foreach (file : files) write_file_and_folders(fs::join(tmem, mods, file[0], file[1]), "x");

	ModClash[] clashes = longshot::mods_replacing_seed_files(tmem, mods, "GogglesOfTruth_NEW");
	assert(clashes.len == 1);
	assert(clashes[0].mod_folder_name == "LinkleConversion");
	assert(clashes[0].shared_files == 1);
	assert(clashes[0].replaces_texts);
}

fn void version_keys() @test
{
	VersionKey a = longshot::version_key("v3.0.0-rc.4")!!;
	VersionKey b = longshot::version_key("v3.0.0")!!;
	VersionKey c = longshot::version_key("v3.0.1-rc.1")!!;
	assert(a.less(b));
	assert(b.less(c));
	assert(longshot::natural_less("v2.9", "v2.10"));
}

fn void longshot_builds_are_found_the_way_the_launcher_lays_them_out() @test => @pool()
{
	String home = make_scratch_folder("builds");
	defer (void)fs::delete_tree(home);
	EnvironmentVariables variables;
	variables.init(tmem);
	variables.set("HOME", home);
	variables.set("USERPROFILE", home);
	variables.set("XDG_DATA_HOME", fs::join(tmem, home, "data"));
	variables.set("LOCALAPPDATA", fs::join(tmem, home, "local"));
	ProgramEnvironment environment = { .variables = &variables, .app_dir = home };

	// a build only in the default builds folder, two levels down: <builds>/<track>/<version>
	String scanned = fs::join(tmem, home, "Games", "Longshot", "stable", "v3.1.1");
	fs::make_path(fs::join(tmem, scanned, "mods"))!!;
	fs::write_all(fs::join(tmem, scanned, "longshot_version.txt"), "version=v3.1.1\n")!!;
	// a build somewhere else, only listed in the launcher's builds.json (LONGSHOT_LAUNCHER_HOME on every system)
	String listed = fs::join(tmem, home, "Elsewhere", "v3.2.0");
	fs::make_path(listed)!!;
	fs::write_all(fs::join(tmem, listed, "longshot_version.txt"), "version=v3.2.0\n")!!;
	String launcher_home = fs::join(tmem, home, "launcher");
	fs::make_path(launcher_home)!!;
	DString json;
	json.tinit();
	json.append(`{"format":1,"builds":[{"name":"v3.2.0","folder":`);
	longshot::append_json_string(&json, listed);
	json.append(`,"default":true}]}`);
	fs::write_all(fs::join(tmem, launcher_home, "builds.json"), json.str_view())!!;
	variables.set("LONGSHOT_LAUNCHER_HOME", launcher_home);

	GameBuild[] builds = longshot::find_builds(tmem, &environment);
	assert(builds.len == 2);
	assert(builds[0].name == "v3.2.0"); // the launcher's default first
	assert(builds[1].name == "v3.1.1");
	assert(longshot::is_mods_folder(fs::join(tmem, scanned, "mods")));

	// not in the Zig test: the older build's mods folder points at the default, newer one
	GameBuild newer = longshot::newer_build(tmem, &environment, fs::join(tmem, scanned, "mods"))!!;
	assert(newer.name == "v3.2.0");
	assert(@catch(longshot::newer_build(tmem, &environment, fs::join(tmem, listed, "mods"))) == longshot::NO_NEWER_BUILD);
	assert(longshot::game_version(tmem, scanned) == "v3.1.1");
}

fn void mod_toml_and_mod_json_are_what_longshots_own_import_writes() @test
{
	String toml_text = longshot::mod_manifest_toml(mem, "GogglesOfTruth_FIX086FOREST", false);
	defer toml_text.free(mem);
	assert(toml_text ==
		"#:schema https://longshot.magicbean.dev/schemas/mod.schema.json\n"
		"id = \"local/gogglesoftruth_fix086forest\"\n"
		"name = \"GogglesOfTruth_FIX086FOREST\"\n"
		"version = \"1.0.0\"\n");
	// a seed with a game code patch asks for the exefs permission
	String exefs_toml_text = longshot::mod_manifest_toml(mem, "GogglesOfTruth_FEAT087BUNNY", true);
	defer exefs_toml_text.free(mem);
	assert(exefs_toml_text.ends_with("permissions = [\"exefs\"]\n"));

	String json_text = longshot::legacy_mod_manifest_text(mem, "GogglesOfTruth_FIX086FOREST");
	defer json_text.free(mem);
	String expected_manifest =
		"{\n"
		"  \"id\": \"local/gogglesoftruth_fix086forest\",\n"
		"  \"name\": \"GogglesOfTruth_FIX086FOREST\",\n"
		"  \"version\": \"1.0.0\"\n"
		"}";
	assert(json_text == expected_manifest);
}

fn void a_mod_id_keeps_to_longshots_characters() @test
{
	String[2][] cases = {
		{ "GogglesModManager_linkleconversion-1c786-96360eea", "local/gogglesmodmanager_linkleconversion-1c786-96360eea" },
		{ "Better Voices (Mod Manager)", "local/better-voices-mod-manager" },
		{ "__weird..name--", "local/weird.name" },
		{ "()", "local/mod" },
	};
	foreach (mod_case : cases)
	{
		String id = longshot::mod_id_of(mem, mod_case[0]);
		defer id.free(mem);
		assert(id == mod_case[1], "%s -> %s", mod_case[0], id);
	}
}

fn void a_seed_is_switched_on_in_a_nightly_profiles_mod_list_the_rest_of_the_file_kept() @test => @pool()
{
	String profile = make_scratch_folder("profile");
	defer (void)fs::delete_tree(profile);
	String profile_path = fs::join(tmem, profile, "profile.json");
	// as Longshot left it: the seed known under an id of the older spelling and off, another mod on, other fields
	fs::write_all(profile_path,
		`{"version": "d3973e4050f69b67", "mods": [`
		"\n"
		`  {"id": "local/GogglesOfTruth_TEST1", "path": "mods/GogglesOfTruth_TEST1", "on": false},`
		"\n"
		`  {"id": "local/other", "path": "mods/Other", "on": true}`
		"\n"
		`], "v": 1}`)!!;
	assert(longshot::switch_mod_on_in_profile(profile, "GogglesOfTruth_TEST1", "local/gogglesoftruth_test1")!!);
	assert(longshot::switch_mod_on_in_profile(profile, "GogglesOfTruth_TEST2", "local/gogglesoftruth_test2")!!);

	JsonValue profile_json = longshot::read_json(tmem, profile_path)!!;
	assert(longshot::json_string(profile_json.object, "version")!! == "d3973e4050f69b67");
	JsonArray* mods = profile_json.object.get("mods")!!.array;
	assert(mods.len() == 3);
	// the known one: its id in Longshot's spelling, on
	assert(longshot::json_string((*mods)[0].object, "id")!! == "local/gogglesoftruth_test1");
	assert((*mods)[0].object.get("on")!!.boolean);
	// the other mod untouched, the new seed added on
	assert((*mods)[1].object.get("on")!!.boolean);
	assert(longshot::json_string((*mods)[2].object, "path")!! == "mods/GogglesOfTruth_TEST2");
	assert((*mods)[2].object.get("on")!!.boolean);

	// not in the Zig test: the file, byte for byte as the Zig reference writes it
	assert((String)fs::read_all(tmem, profile_path)!! == ZIG_PROFILE_AFTER_TWO_SEEDS);

	// not a profile: nothing written
	fs::write_all(profile_path, "[1, 2]")!!;
	assert(!longshot::switch_mod_on_in_profile(profile, "GogglesOfTruth_TEST3", "local/gogglesoftruth_test3")!!);
	assert((String)fs::read_all(tmem, profile_path)!! == "[1, 2]");
}

// What the Zig reference's switchModOnInProfile steps write (printed by a Zig 0.17.1 harness running them).
const String ZIG_PROFILE_AFTER_TWO_SEEDS @local =
	"{\n  \"version\": \"d3973e4050f69b67\",\n  \"mods\": [\n    {\n      \"id\": \"local/gogglesoftruth_test1\",\n      \"path\": \"mods/GogglesOfTruth_TEST1\",\n      \"on\": true\n    },\n    {\n      \"id\": \"local/other\",\n      \"path\": \"mods/Other\",\n      \"on\": true\n    },\n    {\n      \"id\": \"local/gogglesoftruth_test2\",\n      \"path\": \"mods/GogglesOfTruth_TEST2\",\n      \"on\": true\n    }\n  ],\n  \"v\": 1\n}";
const String ZIG_PROFILE_DUPLICATE_ENTRIES @local =
	"{\n  \"mods\": [\n    {\n      \"id\": \"local/x\",\n      \"on\": true,\n      \"extra\": [\n        1.5\n      ],\n      \"path\": \"mods/X\"\n    },\n    {\n      \"path\": \"mods/X\",\n      \"on\": false\n    },\n    5,\n    {\n      \"id\": \"local/x\",\n      \"on\": false\n    }\n  ],\n  \"f\": 2.5\n}";
const String ZIG_PROFILE_WITHOUT_MODS @local =
	"{\n  \"name\": \"p\",\n  \"mods\": [\n    {\n      \"id\": \"local/s\",\n      \"path\": \"mods/S\",\n      \"on\": true\n    }\n  ]\n}";

fn void profile_edge_cases_are_written_as_zig_writes_them() @test => @pool()
{
	String profile = make_scratch_folder("profile_edges");
	defer (void)fs::delete_tree(profile);
	String profile_path = fs::join(tmem, profile, "profile.json");

	// two entries of the same mod (by id in other case, and by path), a non-object entry, a float elsewhere
	fs::write_all(profile_path, `{"mods": [{"id":"LOCAL/X","on":false,"extra":[1.5]},{"path":"mods/X"},5,{"id":"local/x","on":true}], "f": 2.50}`)!!;
	assert(longshot::switch_mod_on_in_profile(profile, "X", "local/x")!!);
	assert((String)fs::read_all(tmem, profile_path)!! == ZIG_PROFILE_DUPLICATE_ENTRIES);

	// no "mods" yet: added last
	fs::write_all(profile_path, `{"name":"p"}`)!!;
	assert(longshot::switch_mod_on_in_profile(profile, "S", "local/s")!!);
	assert((String)fs::read_all(tmem, profile_path)!! == ZIG_PROFILE_WITHOUT_MODS);

	// "mods" not a list, a missing file, a file that isn't JSON: false, nothing written
	fs::write_all(profile_path, `{"mods":{}}`)!!;
	assert(!longshot::switch_mod_on_in_profile(profile, "S", "local/s")!!);
	assert((String)fs::read_all(tmem, profile_path)!! == `{"mods":{}}`);
	fs::write_all(profile_path, `{"mods":[],}`)!!;
	assert(!longshot::switch_mod_on_in_profile(profile, "S", "local/s")!!);
	fs::delete_file(profile_path)!!;
	assert(!longshot::switch_mod_on_in_profile(profile, "S", "local/s")!!);
	assert(!fs::exists(profile_path));
}

fn void other_seeds_are_switched_off_and_manifests_written_once() @test => @pool()
{
	String mods = make_scratch_folder("switch_off");
	defer (void)fs::delete_tree(mods);
	foreach (name : (String[]){ "GogglesOfTruth_NEW", "GogglesOfTruth_A", "OoTR_Remake_B", "SomeMod", "_GogglesOfTruth_A" })
	{
		fs::make_path(fs::join(tmem, mods, name))!!;
	}
	fs::write_all(fs::join(tmem, mods, "GogglesOfTruth_file"), "not a folder")!!;

	RenamedSeed[] renamed = longshot::switch_off_other_seeds(tmem, mods, "GogglesOfTruth_NEW");
	assert(renamed.len == 2);
	// "_GogglesOfTruth_A" was taken: the next free name
	assert(renamed[0].old_name == "GogglesOfTruth_A" && renamed[0].new_name == "_GogglesOfTruth_A (2)");
	assert(renamed[1].old_name == "OoTR_Remake_B" && renamed[1].new_name == "_OoTR_Remake_B");
	assert(fs::is_dir(fs::join(tmem, mods, "_GogglesOfTruth_A (2)")));
	assert(longshot::active_seeds(tmem, mods, "GogglesOfTruth_NEW").len == 0);
	assert(longshot::is_seed_name("OoTR_Remake_X") && !longshot::is_seed_name("_GogglesOfTruth_X"));
	assert(longshot::is_switched_off("-x") && longshot::is_switched_off(".x") && !longshot::is_switched_off("x"));

	// manifests: an exefs folder asks for the permission; existing files are kept
	String seed = fs::join(tmem, mods, "GogglesOfTruth_NEW");
	fs::make_path(fs::join(tmem, seed, "exefs"))!!;
	fs::write_all(fs::join(tmem, seed, "mod.json"), "kept")!!;
	longshot::write_mod_manifest_if_missing(seed, "GogglesOfTruth_NEW")!!;
	assert((String)fs::read_all(tmem, fs::join(tmem, seed, "mod.toml"))!! == longshot::mod_manifest_toml(tmem, "GogglesOfTruth_NEW", true));
	assert((String)fs::read_all(tmem, fs::join(tmem, seed, "mod.json"))!! == "kept");
}

fn void new_seeds_are_got_folders_and_legacy_goggles_of_truth_folders_stay_seeds() @test => @pool()
{
	assert(longshot::MOD_PREFIX == "GoT_" && longshot::LEGACY_MOD_PREFIX == "GogglesOfTruth_");
	assert(longshot::is_seed_name("GoT_ABC") && longshot::is_seed_name("GogglesOfTruth_ABC") && longshot::is_seed_name("OoTR_Remake_ABC"));
	assert(!longshot::is_seed_name("_GoT_ABC") && !longshot::is_seed_name("Got Milk"));
	assert(longshot::seed_name_without_prefix("GoT_ABC") == "ABC");
	assert(longshot::seed_name_without_prefix("GogglesOfTruth_ABC") == "ABC");
	assert(longshot::seed_name_without_prefix("SomeMod") == "SomeMod");
	assert(longshot::is_folder_of_seed("GoT_123", "123") && longshot::is_folder_of_seed("GogglesOfTruth_123", "123"));
	assert(!longshot::is_folder_of_seed("GoT_1234", "123") && !longshot::is_folder_of_seed("Other_123", "123"));

	// a legacy seed is switched off by a new GoT_ seed, as any other seed
	String mods = make_scratch_folder("got_prefix");
	defer (void)fs::delete_tree(mods);
	foreach (name : (String[]){ "GoT_NEW", "GogglesOfTruth_OLD", "GoT_OTHER", "SomeMod" }) fs::make_path(fs::join(tmem, mods, name))!!;
	RenamedSeed[] renamed = longshot::switch_off_other_seeds(tmem, mods, "GoT_NEW");
	assert(renamed.len == 2, "%d", renamed.len);
	assert(fs::is_dir(fs::join(tmem, mods, "_GogglesOfTruth_OLD")) && fs::is_dir(fs::join(tmem, mods, "_GoT_OTHER")));
	assert(fs::is_dir(fs::join(tmem, mods, "SomeMod")));

	// a named seed (test plan, Archipelago slot) keeps its legacy folder, switched on or off, when only that one is there
	assert(longshot::seed_folder_name_in(tmem, mods, "NEW") == "GoT_NEW");
	assert(longshot::seed_folder_name_in(tmem, mods, "OLD") == "GogglesOfTruth_OLD");
	assert(longshot::seed_folder_name_in(tmem, mods, "NONE") == "GoT_NONE");
	fs::make_path(fs::join(tmem, mods, "GogglesOfTruth_BOTH"))!!;
	fs::make_path(fs::join(tmem, mods, "GoT_BOTH"))!!;
	assert(longshot::seed_folder_name_in(tmem, mods, "BOTH") == "GoT_BOTH");
}

fn void natural_order_and_version_edge_cases() @test
{
	assert(longshot::natural_less("v9", "v10") && !longshot::natural_less("v10", "v9"));
	// equal in natural order: neither before the other
	assert(!longshot::natural_less("v01", "v1") && !longshot::natural_less("v1", "v01"));
	assert(longshot::natural_less("a", "ab"));
	assert(@catch(longshot::version_key("3.0")));
	assert(@catch(longshot::version_key("v99999999999999999999.0.0")));
	VersionKey beta = longshot::version_key("3.0.0-Beta2")!!;
	VersionKey rc = longshot::version_key("3.0.0-rc")!!;
	assert(!beta.release && beta.pre_name == "Beta" && beta.pre_number == 2);
	assert(beta.less(rc) && !rc.less(beta));
}

<* Not in the Zig reference (0.9.0's safe seed remove): a removed seed leaves a Nightly profile's mod list. *>
fn void a_removed_seed_leaves_a_nightly_profiles_mod_list_the_rest_kept() @test => @pool()
{
	String profile = make_scratch_folder("profile_remove");
	defer (void)fs::delete_tree(profile);
	String profile_path = fs::join(tmem, profile, "profile.json");
	// the seed by path, a second entry of it by id in other case, another mod
	fs::write_all(profile_path, `{"v": 1, "mods": [{"id":"local/got_a","path":"mods/GoT_A","on":true},{"id":"local/other","path":"mods/Other","on":true},{"id":"LOCAL/GOT_A","on":false}]}`)!!;
	assert(longshot::remove_mod_from_profile(profile, "GoT_A", "local/got_a")!!);
	JsonValue profile_json = longshot::read_json(tmem, profile_path)!!;
	JsonArray* mods = profile_json.object.get("mods")!!.array;
	assert(mods.len() == 1);
	assert(longshot::json_string((*mods)[0].object, "id")!! == "local/other");
	assert(profile_json.object.get("v")!!.integer == 1);
	// no such entry, or no profile: false, nothing written
	String after = (String)fs::read_all(tmem, profile_path)!!;
	assert(!longshot::remove_mod_from_profile(profile, "GoT_A", "local/got_a")!!);
	assert((String)fs::read_all(tmem, profile_path)!! == after);
	fs::write_all(profile_path, "[1, 2]")!!;
	assert(!longshot::remove_mod_from_profile(profile, "GoT_A", "local/got_a")!!);
	assert((String)fs::read_all(tmem, profile_path)!! == "[1, 2]");
}
