// Tests for goggles::platform::launcher (src/platform/launcher.c3): the three tests of Zig's launcher.zig, same cases
// and expectations, plus Zig 0.17 std's own argvToCommandLineWindows cases (Windows) and a real start of the system's
// shell (cmd.exe or /bin/sh, never a game or emulator) that records the environment and folder it was given.
//
// Every test works in a fresh folder under the system's temporary folder with an empty fake environment (the shell
// test: this process's own variables): the user's real game, launcher and emulator folders are never read or written.
// (Where the launcher installs, %LOCALAPPDATA% / $XDG_DATA_HOME, falls back to "./AppData/Local" / "./.local/share"
// under the test's working folder with an empty environment, as in Zig; nothing is written there.)
module goggles::tests::platform::launcher;
import goggles::platform::launcher, goggles::platform::overlayinstall, goggles::platform::env;
import goggles::platform::host, goggles::platform::saves, goggles::platform::longshot, goggles::core::fs;
import std::io, std::time, std::os::process, std::thread;

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_launcher_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

<* The file name ending of a program on this system (Zig's tests: `program_suffix`). *>
fn String program_suffix() @local
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS: return ".exe";
		$case MACOS: return ".app";
		$default: return ".AppImage";
	$endswitch
}

<* A link at `link` to the folder `target` (a junction on Windows: no administrator rights needed). *>
fn bool make_folder_link(String target, String link) @local
{
	$if host::HOST_SYSTEM == WINDOWS:
		int? exit_code = process::run({ "cmd", "/c", "mklink", "/J", link, target },
			SpawnOptions.NO_WINDOW | SpawnOptions.INHERIT_ENV);
		return (exit_code ?? 1) == 0 && fs::is_link(link);
	$else
		int? exit_code = process::run({ "ln", "-s", target, link }, SpawnOptions.INHERIT_ENV);
		return (exit_code ?? 1) == 0 && fs::is_link(link);
	$endif
}

fn void the_output_folder_picks_the_program() @test => @pool()
{
	String root = make_scratch_folder("picks");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = root };
	String suffix = program_suffix();

	// a Longshot game folder: its program is next to the mods folder
	String game = fs::join(tmem, root, "Longshot");
	String mods = fs::join(tmem, game, "mods");
	fs::make_path(mods)!!;
	fs::write_all(fs::join(tmem, game, "longshot_version.txt"), "version=v3.1.1\n")!!;
	fs::write_all(fs::join(tmem, game, launcher::longshot_programs()[0]), "")!!;
	PlanResult longshot_result = launcher::plan_launch(tmem, &environment, mods, {});
	assert(longshot_result.outcome == READY);
	assert(longshot_result.ready.kind == LONGSHOT);
	assert(fs::basename(longshot_result.ready.program) == launcher::longshot_programs()[0]);

	// a portable emulator: the main program, not its command-line helper, and the game booted with -g
	String emulator = fs::join(tmem, root, "Eden");
	String load = fs::join(tmem, emulator, "user", "load", saves::TITLE_ID);
	fs::make_path(load)!!;
	fs::write_all(fs::join(tmem, emulator, string::tformat("eden-cmd%s", suffix)), "")!!;
	fs::write_all(fs::join(tmem, emulator, string::tformat("eden%s", suffix)), "")!!;
	String game_file = fs::join(tmem, root, "game.nsp");
	fs::write_all(game_file, "")!!;
	PlanResult emulator_result = launcher::plan_launch(tmem, &environment, load, { .emulator_game = game_file });
	assert(emulator_result.outcome == READY);
	LaunchPlan emulator_plan = emulator_result.ready;
	assert(emulator_plan.kind == EMULATOR);
	assert(fs::basename(emulator_plan.program) == string::tformat("eden%s", suffix));
	assert(emulator_plan.argv[^2] == "-g");
	assert(emulator_plan.argv[^1] == game_file);

	// a Longshot Nightly profile: played through the launcher set as the Longshot path, with its profile folder
	String profile = fs::join(tmem, root, "data", "profiles", "default");
	String profile_mods = fs::join(tmem, profile, "mods");
	fs::make_path(profile_mods)!!;
	fs::write_all(fs::join(tmem, profile, "profile.json"), "{\"name\":\"Default\"}")!!;
	String launcher_folder = fs::join(tmem, root, "LongshotLauncher");
	fs::make_path(launcher_folder)!!;
	fs::write_all(fs::join(tmem, launcher_folder, launcher::longshot_launcher_programs()[0]), "")!!;
	PlanResult nightly_result = launcher::plan_launch(tmem, &environment, profile_mods, { .longshot = launcher_folder });
	assert(nightly_result.outcome == READY);
	LaunchPlan nightly_plan = nightly_result.ready;
	assert(nightly_plan.kind == LONGSHOT_NIGHTLY);
	assert(fs::basename(nightly_plan.program) == launcher::longshot_launcher_programs()[0]);
	assert(nightly_plan.argv[^2] == "--profile");
	assert(fs::same_path(fs::absolute(tmem, profile)!!, nightly_plan.argv[^1]));
	// the overlay installed for the profile: Launch Game hands the game its folder (every build loads it)
	assert(!@ok(launcher::overlay_environment(tmem, &environment, nightly_plan)) || host::HOST_SYSTEM == OTHER_UNIX);
	String profile_overlay = fs::join(tmem, profile, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME);
	fs::make_path(profile_overlay)!!;
	fs::write_all(fs::join(tmem, profile_overlay, overlayinstall::LAYER_MANIFEST_FILE_NAME), "{}")!!;
	fs::write_all(fs::join(tmem, profile_overlay, overlayinstall::CONFIG_FILE_NAME), "")!!;
	variables.set("VK_INSTANCE_LAYERS", "VK_LAYER_other");
	EnvironmentVariables* overlay_variables = launcher::overlay_environment(tmem, &environment, nightly_plan)!!;
	$switch host::HOST_SYSTEM:
		$case WINDOWS:
			assert(overlay_variables.get("VK_INSTANCE_LAYERS")!! == "VK_LAYER_other;" +++ overlayinstall::LAYER_NAME);
			assert(fs::same_path(fs::absolute(tmem, profile_overlay)!!, overlay_variables.get("VK_ADD_LAYER_PATH")!!));
		$case OTHER_UNIX:
			assert(fs::same_path(fs::absolute(tmem, profile_overlay)!!,
				overlay_variables.get(overlayinstall::LINUX_OVERLAY_FOLDER_VARIABLE)!!));
		$default:
	$endswitch
	// the randomizer's own environment is left as it was
	assert(variables.get("VK_INSTANCE_LAYERS")!! == "VK_LAYER_other");
	// no launcher found (nothing installed in this test's empty environment): a plain explanation, not a guess
	assert(launcher::plan_launch(tmem, &environment, profile_mods, {}).outcome == PROBLEM);

	// a Triforce game: its program next to the mods folder
	String triforce = fs::join(tmem, root, "Triforce");
	String triforce_mods = fs::join(tmem, triforce, "mods");
	fs::make_path(triforce_mods)!!;
	fs::write_all(fs::join(tmem, triforce, "triforce_version.txt"), "version=v0.9.0\n")!!;
	fs::write_all(fs::join(tmem, triforce, launcher::triforce_programs()[0]), "")!!;
	PlanResult triforce_result = launcher::plan_launch(tmem, &environment, triforce_mods, {});
	assert(triforce_result.outcome == READY);
	assert(triforce_result.ready.kind == TRIFORCE);
	assert(fs::basename(triforce_result.ready.program) == launcher::triforce_programs()[0]);

	// a plain folder: nothing to launch
	assert(launcher::plan_launch(tmem, &environment, root, {}).outcome == PROBLEM);
	// a Longshot path that holds no Longshot: refused, not guessed
	assert(launcher::plan_launch(tmem, &environment, mods, { .longshot = emulator }).outcome == PROBLEM);
}

fn void a_nightly_launch_is_explained_when_the_launchers_stable_saves_copy_would_refuse_a_linked_save_folder() @test
	=> @pool()
{
	String root = make_scratch_folder("blocker");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(tmem);
	String launcher_home = fs::join(tmem, root, "LongshotLauncher");
	variables.set("LONGSHOT_LAUNCHER_HOME", launcher_home);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = root };

	// the launcher, a Nightly profile, and a stable game (listed in builds.json) with a regular user/save folder
	fs::make_path(launcher_home)!!;
	fs::write_all(fs::join(tmem, launcher_home, launcher::longshot_launcher_programs()[0]), "")!!;
	String profile = fs::join(tmem, root, "data", "profiles", "default");
	String profile_mods = fs::join(tmem, profile, "mods");
	fs::make_path(profile_mods)!!;
	fs::write_all(fs::join(tmem, profile, "profile.json"), "{\"name\":\"Default\"}")!!;
	String stable_game = fs::join(tmem, root, "stable", "v3.2.0");
	fs::make_path(fs::join(tmem, stable_game, "mods"))!!;
	fs::write_all(fs::join(tmem, stable_game, "longshot_version.txt"), "version=v3.2.0\n")!!;
	// Zig: std.json.Stringify.valueAlloc(.{ .builds = .{.{ .name = "v3.2.0", .folder = stable_game }} }, .{})
	DString builds_json = dstring::temp_with_capacity(256);
	builds_json.append("{\"builds\":[{\"name\":\"v3.2.0\",\"folder\":");
	longshot::append_json_string(&builds_json, stable_game);
	builds_json.append("}]}");
	fs::write_all(fs::join(tmem, launcher_home, "builds.json"), builds_json.str_view())!!;
	String real_saves = fs::join(tmem, root, "Roaming", "Longshot", "save");
	fs::make_path(real_saves)!!;
	fs::make_path(fs::join(tmem, stable_game, "user", "save"))!!;
	LaunchPaths paths = { .longshot = launcher_home };

	// the copy isn't finished, but the save folder is a regular folder: the launcher copies it, so launch
	String import_record = fs::join(tmem, launcher_home, "stable-saves-v1.json");
	fs::write_all(import_record, "{\"complete\": false, \"sources\": []}")!!;
	assert(launcher::plan_launch(tmem, &environment, profile_mods, paths).outcome == READY);

	// user/save is a link to the real saves: the launcher would refuse, so explain it (where links can be made here)
	String linked_save = fs::join(tmem, stable_game, "user", "save");
	fs::delete_tree(linked_save)!!;
	if (!make_folder_link(real_saves, linked_save))
	{
		io::printn("skipped: no folder link could be made here");
		return;
	}
	PlanResult refused = launcher::plan_launch(tmem, &environment, profile_mods, paths);
	assert(refused.outcome == PROBLEM);
	assert(refused.problem.contains(linked_save));

	// the copy is finished: the launcher no longer looks at the stable game
	fs::write_all(import_record, "{\"complete\": true, \"sources\": []}")!!;
	assert(launcher::plan_launch(tmem, &environment, profile_mods, paths).outcome == READY);
	// the link only, never the real saves behind it
	fs::delete_tree(linked_save)!!;
	assert(fs::is_dir(real_saves));
}

fn void emulator_program_names() @test => @pool()
{
	String suffix = program_suffix();
	EmulatorMatch main = launcher::emulator_family(tmem, string::tformat("Eden%s", suffix))!!;
	assert(main.family == "eden");
	assert(main.main_program);
	EmulatorMatch helper = launcher::emulator_family(tmem, string::tformat("yuzu-cmd%s", suffix))!!;
	assert(helper.family == "yuzu");
	assert(!helper.main_program);
	assert(!@ok(launcher::emulator_family(tmem, string::tformat("notepad%s", suffix))));
	assert(!@ok(launcher::emulator_family(tmem, "yuzu.ini")));
}

<* Zig 0.17 std's own argvToCommandLineWindows test cases, with the same expected command lines. *>
fn void windows_command_lines_are_quoted_as_zig_quotes_them() @test => @pool()
{
	$if host::HOST_SYSTEM == WINDOWS:
		assert(launcher::windows_command_line({
			"C:\\Program Files\\zig\\zig.exe", "run", ".\\src\\main.zig", "-target", "x86_64-windows-gnu", "-O",
			"safe", "--", "--emoji=🗿", "--eval=new Regex(\"Dwayne \\\"The Rock\\\" Johnson\")"
		})!! == "\"C:\\Program Files\\zig\\zig.exe\" run .\\src\\main.zig -target x86_64-windows-gnu -O safe -- --emoji=🗿 \"--eval=new Regex(\\\"Dwayne \\\\\\\"The Rock\\\\\\\" Johnson\\\")\"");
		assert(launcher::windows_command_line({})!! == "");
		assert(launcher::windows_command_line({ "" })!! == "\"\"");
		assert(launcher::windows_command_line({ " " })!! == "\" \"");
		assert(launcher::windows_command_line({ "\t" })!! == "\"\t\"");
		assert(launcher::windows_command_line({ "\x07" })!! == "\"\x07\"");
		assert(launcher::windows_command_line({ "🦎" })!! == "🦎");
		assert(launcher::windows_command_line({ "zig", "aa aa", "bb\tbb", "cc\ncc", "dd\r\ndd", "ee\x7Fee" })!!
			== "zig \"aa aa\" \"bb\tbb\" \"cc\ncc\" \"dd\r\ndd\" ee\x7Fee");
		assert(launcher::windows_command_line({ "\\\\foo bar\\foo bar\\", "\\\\zig zag\\zig zag\\" })!!
			== "\"\\\\foo bar\\foo bar\\\" \"\\\\zig zag\\zig zag\\\\\"");
		assert(!@ok(launcher::windows_command_line({ "\"quotes\"quotes\"" })));
		assert(!@ok(launcher::windows_command_line({ "quotes\"quotes" })));
		assert(!@ok(launcher::windows_command_line({ "q u o t e s \" q u o t e s" })));
	$endif
}

<*
 Launch starts the plan's program in its own folder with the overlay's variables: here the system's shell, told to
 write its environment and folder into the scratch folder (no game or emulator is started).
*>
fn void launch_starts_the_program_in_its_folder_with_the_overlays_environment() @test => @pool()
{
	String root = make_scratch_folder("launch");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables = env::process_environment_variables(tmem);
	variables.set("VK_INSTANCE_LAYERS", "VK_LAYER_other");
	ProgramEnvironment environment = { .variables = &variables, .app_dir = root };
	String profile = fs::join(tmem, root, "profile folder");
	String profile_overlay = fs::join(tmem, profile, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME);
	fs::make_path(profile_overlay)!!;
	fs::write_all(fs::join(tmem, profile_overlay, overlayinstall::LAYER_MANIFEST_FILE_NAME), "{}")!!;
	fs::write_all(fs::join(tmem, profile_overlay, overlayinstall::CONFIG_FILE_NAME), "")!!;
	String working_dir = fs::join(tmem, root, "game folder");
	fs::make_path(working_dir)!!;

	String[] argv;
	$if host::HOST_SYSTEM == WINDOWS:
		String shell = fs::join(tmem, variables.get("SystemRoot") ?? "C:\\Windows", "System32", "cmd.exe");
		argv = { shell, "/c", "set > environment.txt & cd > folder.txt" };
	$else
		argv = { "/bin/sh", "-c", "env > environment.txt; pwd > folder.txt" };
	$endif
	LaunchPlan plan = {
		.kind = LONGSHOT_NIGHTLY,
		.argv = argv,
		.working_dir = working_dir,
		.program = argv[0],
		.profile_folder = profile,
	};
	launcher::launch(&environment, plan)!!;
	// detached: wait for the shell to finish writing (at most 20 s)
	String folder_file = fs::join(tmem, working_dir, "folder.txt");
	for (int tries = 0; tries < 200 && !fs::is_file(folder_file); tries++) thread::sleep_ms(100);
	thread::sleep_ms(300);
	String folder_text = (String)fs::read_all(tmem, folder_file)!!;
	assert(fs::same_path(folder_text.trim(), working_dir));
	String environment_text = (String)fs::read_all(tmem, fs::join(tmem, working_dir, "environment.txt"))!!;
	$switch host::HOST_SYSTEM:
		$case WINDOWS:
			assert(environment_text.contains("VK_INSTANCE_LAYERS=VK_LAYER_other;" +++ overlayinstall::LAYER_NAME));
			assert(environment_text.contains(string::tformat("VK_ADD_LAYER_PATH=%s", profile_overlay)));
		$case OTHER_UNIX:
			assert(environment_text.contains(string::tformat("%s=%s", overlayinstall::LINUX_OVERLAY_FOLDER_VARIABLE,
				profile_overlay)));
		$default:
	$endswitch
	// the randomizer's own environment is left as it was
	assert(variables.get("VK_INSTANCE_LAYERS")!! == "VK_LAYER_other");

	// a program that isn't there: LAUNCH_FAILED
	LaunchPlan missing = { .kind = TRIFORCE, .argv = { fs::join(tmem, root, "missing_program") },
		.working_dir = root, .program = "missing" };
	assert(@catch(launcher::launch(&environment, missing)) == launcher::LAUNCH_FAILED);
}
