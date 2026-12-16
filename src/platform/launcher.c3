// Launch Game: starts Longshot or the emulator that the output folder belongs to, so the seed just made can be
// played with one click (Zig src/platform/launcher.zig).
//
// Which program: the output folder decides (saves::target_for):
//   - a Longshot game's mods folder -> Longshot: the program in the Longshot path set in the window (the game
//     folder or the program itself), else the one next to the mods folder (<game folder>/longshot.exe);
//   - a Longshot Nightly profile's mods folder (<data>/profiles/<id>/mods, platform/modsfolders) -> the Longshot
//     launcher, told to play that profile: `LongshotLauncher --play --profile <profile folder>` (the launcher's
//     README: "--play [<version>] [--profile <folder>] to play (what Steam tiles and desktop shortcuts run; no
//     launcher window opens)"; without a version the profile's own build plays). Nightly builds aren't started
//     directly: the launcher hands the game its profile, mods and shader folders (HOS_MODS, LONGSHOT_PROFILE...,
//     seen in the launcher's last-launch.log). The launcher: the Longshot path set in the window when it is the
//     launcher (or its folder), else where it installs (the launcher's docs/paths.md):
//         Windows: %LOCALAPPDATA%\Programs\LongshotLauncher\LongshotLauncher.exe     (on disk)
//         Linux:   ${XDG_DATA_HOME:-~/.local/share}/longshot/LongshotLauncher.AppImage   (docs)
//         macOS:   LongshotLauncher.app in /Applications or ~/Applications     (a guess: not documented)
//   - a Triforce game's mods folder (next to triforce_version.txt) -> that game's program (Triforce.exe on Windows,
//     on disk; the name on Linux, a test build, is a guess);
//   - an emulator's load/0400486024DEC000 folder -> the emulator: the program in the emulator path set in the
//     window (the program, or its folder), else the one next to a portable emulator's user folder. With an emulator
//     game file set (the game's .nsp/.xci or folder the emulator boots), the emulator starts that game directly.
//
// Anything else (a plain output folder) can't be launched: neither knows to load a mod from there.
// The program starts in its own folder, detached: closing the randomizer doesn't close the game. Starting it is
// per system: launcher_start_windows.c3 (CreateProcessW) and launcher_start_posix.c3 (posix_spawnp).
//
// Cycle group B with platform/overlayinstall: the in-game overlay's environment (overlay_environment) asks it whether
// the overlay is installed, and its Linux start script starts the game the way plan_launch says.
//
// MEMORY: as in Zig (an arena), everything returned is allocated with the allocator given and nothing is freed
// piecewise: pass `tmem` inside a `@pool()`, or an arena. Running out of memory panics (C3 allocators), so Zig's
// `error{OutOfMemory}!` results are plain values here.
module goggles::platform::launcher;
import std::collections::list;
import goggles::core::fs, goggles::platform::env, goggles::platform::host, goggles::platform::longshot;
import goggles::platform::saves, goggles::platform::overlayinstall;

<* Where the programs are, as set in the window (user_settings.toml [paths]); "" = find it from the output folder. *>
struct LaunchPaths
{
	// the Longshot game folder, or the Longshot program
	String longshot;
	// the emulator program (or .app on macOS), or its folder
	String emulator;
	// optional: the game the emulator boots (its .nsp/.xci file or game folder)
	String emulator_game;
}

<* What Launch Game starts: what the output folder belongs to (saves::target_for). *>
alias LaunchKind = TargetKind;

<* The program to start. Zero-initialised texts are "" (Zig's defaults). *>
struct LaunchPlan
{
	LaunchKind kind;
	// the program and its arguments
	String[] argv;
	// the folder it starts in (its own)
	String working_dir;
	// for the log: the program that is started
	String program;
	// a note for the log ("" for none)
	String note;
	// Longshot Nightly: the profile folder played (its goggles_overlay folder, when installed, is handed to the game:
	// `overlay_environment`); "" for the others
	String profile_folder;
}

<* Zig's `PlanResult` union: `.ready` or `.problem`. *>
enum PlanOutcome : char
{
	READY,
	PROBLEM,
}

<* What plan_launch found: a plan (READY), or why nothing can be launched, for a message box (PROBLEM). *>
struct PlanResult
{
	PlanOutcome outcome;
	// set when READY
	LaunchPlan ready;
	// set when PROBLEM
	String problem;
}

fn PlanResult ready_result(LaunchPlan plan) @local => { .outcome = READY, .ready = plan };
fn PlanResult problem_result(String problem) @local => { .outcome = PROBLEM, .problem = problem };

<* Zig's LaunchError.LaunchFailed: the program couldn't be started. *>
excuse LAUNCH_FAILED;
<* Zig's null results: no program found, no emulator family, no overlay environment needed. *>
excuse PROGRAM_NOT_FOUND, NOT_AN_EMULATOR_PROGRAM, NO_OVERLAY_ENVIRONMENT;

// ---------------------------------------------------------------------------------------------------------------------
// Program names, per system
// ---------------------------------------------------------------------------------------------------------------------

// The name lists of each system (the functions below pick this system's).
const String[] WINDOWS_LONGSHOT_PROGRAMS @local = { "longshot.exe" };
const String[] MACOS_LONGSHOT_PROGRAMS @local = { "Longshot.app", "longshot" };
// Longshot's docs (docs/user/advanced.md): the game is bin/longshot, with a `longshot` launcher beside bin
const String[] UNIX_LONGSHOT_PROGRAMS @local = { "longshot", "bin/longshot", "Longshot", "longshot.x86_64" };
const String[] WINDOWS_LONGSHOT_LAUNCHER_PROGRAMS @local = { "LongshotLauncher.exe" };
const String[] MACOS_LONGSHOT_LAUNCHER_PROGRAMS @local = { "LongshotLauncher.app", "Longshot Launcher.app" };
const String[] UNIX_LONGSHOT_LAUNCHER_PROGRAMS @local = { "LongshotLauncher.AppImage", "LongshotLauncher", "longshot-launcher" };
const String[] WINDOWS_TRIFORCE_PROGRAMS @local = { "Triforce.exe" };
const String[] MACOS_TRIFORCE_PROGRAMS @local = { "Triforce.app", "Triforce" };
const String[] UNIX_TRIFORCE_PROGRAMS @local = { "Triforce", "Triforce.AppImage", "triforce" };

<* Program names of Longshot, per system (the first one found is used). Zig: `longshot_programs`. *>
fn String[] longshot_programs()
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS: return WINDOWS_LONGSHOT_PROGRAMS;
		$case MACOS: return MACOS_LONGSHOT_PROGRAMS;
		$default: return UNIX_LONGSHOT_PROGRAMS;
	$endswitch
}

<* Program names of the Longshot launcher, per system (Nightly profiles are played through it). *>
fn String[] longshot_launcher_programs()
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS: return WINDOWS_LONGSHOT_LAUNCHER_PROGRAMS;
		$case MACOS: return MACOS_LONGSHOT_LAUNCHER_PROGRAMS;
		$default: return UNIX_LONGSHOT_LAUNCHER_PROGRAMS;
	$endswitch
}

<* Program names of a Triforce game, per system (Triforce supports Windows; the other names are guesses). *>
fn String[] triforce_programs()
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS: return WINDOWS_TRIFORCE_PROGRAMS;
		$case MACOS: return MACOS_TRIFORCE_PROGRAMS;
		$default: return UNIX_TRIFORCE_PROGRAMS;
	$endswitch
}

<* Is `name` (lower case) a program file on this system? Zig: `isProgramName`. *>
fn bool is_program_name(String name) @local
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS:
			return name.ends_with(".exe");
		$case MACOS:
			return name.ends_with(".app") || !name.contains_char('.');
		$default:
			return name.ends_with(".appimage") || !name.contains_char('.');
	$endswitch
}

<* std.ascii.endsWithIgnoreCase. *>
fn bool ends_with_ignoring_ascii_case(String text, String suffix) @local
{
	if (suffix.len > text.len) return false;
	foreach (index, c : suffix)
	{
		if (ascii_lower(text[text.len - suffix.len + index]) != ascii_lower(c)) return false;
	}
	return true;
}

<* std.ascii.eqlIgnoreCase. *>
fn bool equals_ignoring_ascii_case(String a, String b) @local
{
	if (a.len != b.len) return false;
	foreach (index, c : a) if (ascii_lower(c) != ascii_lower(b[index])) return false;
	return true;
}

fn char ascii_lower(char c) @local => c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;

<* Whether the program is a macOS application bundle, started with `open -a` (never on the other systems). *>
fn bool is_app_bundle(String program) @local
{
	$if host::HOST_SYSTEM == MACOS:
		return ends_with_ignoring_ascii_case(program, ".app");
	$else
		return false;
	$endif
}

// ---------------------------------------------------------------------------------------------------------------------
// Finding the program
// ---------------------------------------------------------------------------------------------------------------------

<*
 The emulator family name of a program file ("yuzu" for yuzu.exe or yuzu-cmd.exe, "eden" for
 Eden-x86_64.AppImage), and whether the name is exactly the family's main program. Zig: `EmulatorMatch`.
*>
struct EmulatorMatch
{
	// one of saves::EMULATOR_PROGRAM_NAMES (not allocated)
	String family;
	bool main_program;
}

<* The emulator family of `file_name`; NOT_AN_EMULATOR_PROGRAM (Zig: null) when it is none. Zig: `emulatorFamily`. *>
fn EmulatorMatch? emulator_family(Allocator allocator, String file_name)
{
	String lower = file_name.to_lower_copy(allocator);
	if (!is_program_name(lower)) return NOT_AN_EMULATOR_PROGRAM~;
	String stem = lower[:lower.index_of_char('.') ?? lower.len];
	usz base_end = stem.len;
	foreach (index, c : stem)
	{
		if (c == '-' || c == '_' || c == ' ')
		{
			base_end = (usz)index;
			break;
		}
	}
	String base = stem[:base_end];
	foreach (family : saves::EMULATOR_PROGRAM_NAMES)
	{
		if (base == family) return { .family = family, .main_program = stem == family };
	}
	return NOT_AN_EMULATOR_PROGRAM~;
}

<* The emulator program in `folder`: the family's main program before a helper (yuzu.exe before yuzu-cmd.exe). *>
fn String? find_emulator_in(Allocator allocator, String folder) @local
{
	String[]? names = fs::list_dir_sorted(allocator, folder);
	if (catch names) return PROGRAM_NOT_FOUND~;
	String fallback = "";
	bool has_fallback = false;
	foreach (name : names)
	{
		EmulatorMatch? match = emulator_family(allocator, name);
		if (catch match) continue;
		String full = fs::join(allocator, folder, name);
		if (match.main_program) return full;
		// why: helpers like yuzu-cmd or yuzu-room aren't the window; only take one when nothing else is there
		String lower = name.to_lower_copy(allocator);
		if (!has_fallback && !lower.contains("cmd") && !lower.contains("room"))
		{
			fallback = full;
			has_fallback = true;
		}
	}
	if (!has_fallback) return PROGRAM_NOT_FOUND~;
	return fallback;
}

<* The first of `names` that exists in `folder`. Zig: `findProgramIn` (and `findLongshotIn`, the same with Longshot's). *>
fn String? find_program_in(Allocator allocator, String folder, String[] names) @local
{
	foreach (name : names)
	{
		String full = fs::join(allocator, folder, name);
		if (fs::exists(full)) return full;
	}
	return PROGRAM_NOT_FOUND~;
}

<* The folders the Longshot launcher installs into, on this system (see the top of this file). *>
fn String[] longshot_launcher_install_folders(Allocator allocator, ProgramEnvironment* environment) @local
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS:
			String[] folders = alloc::new_array(allocator, String, 1);
			folders[0] = fs::join(allocator, environment.local_app_data(allocator), "Programs", "LongshotLauncher");
			return folders;
		$case MACOS:
			String[] folders = alloc::new_array(allocator, String, 2);
			folders[0] = "/Applications";
			folders[1] = fs::join(allocator, environment.home(), "Applications");
			return folders;
		$default:
			String[] folders = alloc::new_array(allocator, String, 1);
			folders[0] = fs::join(allocator, environment.xdg_data(allocator), "longshot");
			return folders;
	$endswitch
}

<*
 The Longshot launcher: the Longshot path set in the window when it is the launcher or its folder, else where it
 installs (see the top of this file). Zig: `findLongshotLauncher`.
*>
fn String? find_longshot_launcher(Allocator allocator, ProgramEnvironment* environment, String longshot_setting) @local
{
	String trimmed = longshot_setting.trim(" \t\"");
	if (trimmed.len > 0)
	{
		String lower_name = fs::basename(trimmed).to_lower_copy(allocator);
		bool names_the_launcher = lower_name.contains("launcher");
		if (names_the_launcher && fs::exists(trimmed) && !fs::is_dir(trimmed)) return trimmed.copy(allocator);
		$if host::HOST_SYSTEM == MACOS:
			if (names_the_launcher && fs::is_dir(trimmed) && ends_with_ignoring_ascii_case(trimmed, ".app"))
			{
				return trimmed.copy(allocator);
			}
		$endif
		if (fs::is_dir(trimmed))
		{
			if (try in_folder = find_program_in(allocator, trimmed, longshot_launcher_programs())) return in_folder;
		}
	}
	foreach (folder : longshot_launcher_install_folders(allocator, environment))
	{
		if (try installed = find_program_in(allocator, folder, longshot_launcher_programs())) return installed;
	}
	return PROGRAM_NOT_FOUND~;
}

<* A configured path that is the program itself (a file, or a macOS .app), or the folder it is in. *>
fn String? program_from_setting(Allocator allocator, String setting, TargetKind kind) @local
{
	String trimmed = setting.trim(" \t\"");
	if (trimmed.len == 0) return PROGRAM_NOT_FOUND~;
	bool is_bundle = is_app_bundle(trimmed);
	if (fs::is_file(trimmed) || (is_bundle && fs::is_dir(trimmed))) return trimmed.copy(allocator);
	if (!fs::is_dir(trimmed)) return PROGRAM_NOT_FOUND~;
	switch (kind)
	{
		case LONGSHOT: return find_program_in(allocator, trimmed, longshot_programs());
		case LONGSHOT_NIGHTLY: return find_program_in(allocator, trimmed, longshot_launcher_programs());
		case TRIFORCE: return find_program_in(allocator, trimmed, triforce_programs());
		case EMULATOR: return find_emulator_in(allocator, trimmed);
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// The plan
// ---------------------------------------------------------------------------------------------------------------------

const String NOT_A_GAME_FOLDER_PROBLEM @local = "The output folder isn't a Longshot or Triforce mods folder or an emulator's load/0400486024DEC000 folder, so none of them would load the seed from there. Choose one as the output folder first (Auto Detect, next to Browse, finds them).";
const String NO_EMULATOR_PROBLEM @local = "The emulator program wasn't found (only a portable emulator, with its user folder next to the program, is found by itself). Set the emulator path to its program or the folder it is in.";
const String NO_LONGSHOT_LAUNCHER_PROBLEM @local = "The output folder is a Longshot Nightly profile's mods folder. Nightly profiles are played through the Longshot launcher, but it wasn't found where it installs. Set the Longshot path (General Settings tab, Launch Game card) to the LongshotLauncher program.";

<* The program, arguments and folder to launch for output folder `out_dir`, or why there is none. Zig: `planLaunch`. *>
fn PlanResult plan_launch(Allocator allocator, ProgramEnvironment* environment, String out_dir, LaunchPaths paths)
{
	String out = out_dir.trim(" \t");
	SaveTarget? target = saves::target_for(allocator, environment, out);
	if (catch target) return problem_result(NOT_A_GAME_FOLDER_PROBLEM);
	String note = "";
	String program;
	switch (target.kind)
	{
		// the profile folder and the Triforce game folder both hold the mods folder
		case LONGSHOT_NIGHTLY:
			return plan_longshot_nightly(allocator, environment, fs::dirname(target.mods), paths);
		case TRIFORCE:
			return plan_triforce(allocator, fs::dirname(target.mods));
		case LONGSHOT:
			// the game folder holds the mods folder: its program is the one that loads this seed
			String own_game_folder = fs::dirname(target.mods);
			String? own_program = find_program_in(allocator, own_game_folder, longshot_programs());
			if (try configured = program_from_setting(allocator, paths.longshot, LONGSHOT))
			{
				if (@ok(own_program) && !fs::same_path(fs::dirname(configured), own_game_folder))
				{
					note = string::format(allocator, "note: the Longshot path set (%s) isn't the game whose mods folder is the output folder (%s); that game won't load this seed", configured, own_game_folder);
				}
				program = configured;
				break;
			}
			if (paths.longshot.len > 0)
			{
				return problem_result(string::format(allocator, "No Longshot program was found at the Longshot path:\n%s\n\nChoose the Longshot game folder (the one with longshot.exe and the mods folder) or the program itself, or clear the field to use the game next to the output folder.", paths.longshot));
			}
			if (catch own_program)
			{
				return problem_result(string::format(allocator, "No Longshot program was found next to the output folder (in %s). Set the Longshot path to the game folder or the program.", own_game_folder));
			}
			program = own_program;
		case EMULATOR:
			if (try configured = program_from_setting(allocator, paths.emulator, EMULATOR))
			{
				program = configured;
				break;
			}
			if (paths.emulator.len > 0)
			{
				return problem_result(string::format(allocator, "No emulator program was found at the emulator path:\n%s\n\nChoose the emulator's program (yuzu, Eden, Citron, Lichii, Ryujinx...) or the folder it is in.", paths.emulator));
			}
			if (target.exe_dir.len == 0) return problem_result(NO_EMULATOR_PROBLEM);
			String? portable = find_emulator_in(allocator, target.exe_dir);
			if (catch portable) return problem_result(NO_EMULATOR_PROBLEM);
			program = portable;
	}

	List{String} argv;
	argv.init(allocator, 8);
	bool is_bundle = is_app_bundle(program);
	if (is_bundle)
	{
		argv.push("open");
		argv.push("-a");
	}
	argv.push(program);
	String game = paths.emulator_game.trim(" \t\"");
	if (target.kind == EMULATOR && game.len > 0)
	{
		if (!fs::exists(game))
		{
			return problem_result(string::format(allocator, "The emulator game file wasn't found:\n%s", game));
		}
		if (is_bundle) argv.push("--args");
		// why: Ryujinx (and Ryubing) take the game as their only argument; the yuzu family wants -g <game>
		EmulatorMatch family = emulator_family(allocator, fs::basename(program)) ?? { .family = "" };
		bool takes_bare_path = family.family == "ryujinx" || family.family == "ryubing";
		if (!takes_bare_path) argv.push("-g");
		argv.push(game);
	}
	return ready_result({
		.kind = target.kind,
		.argv = argv.array_view(),
		.working_dir = fs::dirname(program),
		.program = program,
		.note = note,
	});
}

<* Plays a Longshot Nightly profile through the launcher (see the top of this file). Zig: `planLongshotNightly`. *>
fn PlanResult plan_longshot_nightly(Allocator allocator, ProgramEnvironment* environment, String profile_folder,
	LaunchPaths paths) @local
{
	String? launcher_program = find_longshot_launcher(allocator, environment, paths.longshot);
	if (catch launcher_program) return problem_result(NO_LONGSHOT_LAUNCHER_PROBLEM);
	List{String} argv;
	argv.init(allocator, 8);
	if (is_app_bundle(launcher_program))
	{
		argv.push("open");
		argv.push("-a");
		argv.push(launcher_program);
		argv.push("--args");
	}
	else
	{
		argv.push(launcher_program);
	}
	argv.push("--play");
	argv.push("--profile");
	argv.push(profile_folder);
	if (try linked_save_folder = longshot_launcher_stable_import_blocker(allocator, environment))
	{
		return problem_result(string::format(allocator, "The Longshot launcher can't start Nightly profiles from a shortcut right now, so Launch Game would only show the launcher's error.\n\nThe launcher is still trying to copy your Longshot (stable) saves into its profiles, and it stops because this folder is a link to another folder instead of a regular folder:\n%s\n\nTry starting the profile from the Longshot launcher's own window instead. This is a problem in the Longshot launcher: Goggles of Truth leaves that folder alone, because your stable saves are in it.", linked_save_folder));
	}
	return ready_result({
		.kind = LONGSHOT_NIGHTLY,
		.argv = argv.array_view(),
		.working_dir = fs::dirname(launcher_program),
		.program = launcher_program,
		.profile_folder = profile_folder,
	});
}

<*
 The Longshot launcher (seen with nightly-251, Dec 2026) copies the stable game's saves into its profiles once, and
 records that in <launcher home>/stable-saves-v1.json ({"complete": false, "sources": [...]} until it is done).
 While that copy isn't complete, every `--play` start (shortcuts, Steam tiles, Launch Game) tries it again first,
 and it refuses a stable game whose user/save (or user/save-work) is a link instead of a regular folder: it shows
 "<game>\user\save must be a regular folder." and plays nothing. Longshot stable itself can leave user/save as a
 junction to %APPDATA%\Longshot\save (found on disk), so this happens on real installs.
 Returns that linked folder when the launcher would refuse, so Launch Game can explain it instead; PROGRAM_NOT_FOUND
 (Zig: null) otherwise. Zig: `longshotLauncherStableImportBlocker`.
*>
fn String? longshot_launcher_stable_import_blocker(Allocator allocator, ProgramEnvironment* environment) @local
{
	bool import_pending = false;
	foreach (launcher_home : longshot::launcher_dirs(allocator, environment))
	{
		JsonValue? record = longshot::read_json(allocator, fs::join(allocator, launcher_home, "stable-saves-v1.json"));
		if (catch record) continue;
		if (record.kind != OBJECT) continue;
		JsonValue? complete = record.object.get("complete");
		if (catch complete) continue;
		if (complete.kind == BOOL && !complete.boolean) import_pending = true;
	}
	if (!import_pending) return PROGRAM_NOT_FOUND~;
	foreach (stable_build : longshot::find_builds(allocator, environment))
	{
		foreach (save_folder_name : (String[]){ "save", "save-work" })
		{
			String save_folder = fs::join(allocator, stable_build.folder, "user", save_folder_name);
			if (fs::is_link(save_folder)) return save_folder;
		}
	}
	return PROGRAM_NOT_FOUND~;
}

<* Starts the Triforce game whose mods folder is the output folder. Zig: `planTriforce`. *>
fn PlanResult plan_triforce(Allocator allocator, String game_folder) @local
{
	String? program = find_program_in(allocator, game_folder, triforce_programs());
	if (catch program)
	{
		return problem_result(string::format(allocator, "No Triforce program was found next to the output folder (in %s). Finish building the game with the Triforce launcher first.", game_folder));
	}
	List{String} argv;
	argv.init(allocator, 4);
	if (is_app_bundle(program))
	{
		argv.push("open");
		argv.push("-a");
	}
	argv.push(program);
	return ready_result({
		.kind = TRIFORCE,
		.argv = argv.array_view(),
		.working_dir = game_folder,
		.program = program,
	});
}

// ---------------------------------------------------------------------------------------------------------------------
// Starting it
// ---------------------------------------------------------------------------------------------------------------------

<*
 Starts the plan's program, detached (its output isn't read), in the plan's working folder, with the null device as
 its input and output. LAUNCH_FAILED when it can't be started. The in-game overlay's environment goes with it
 (`overlay_environment`). Zig: `launch`.
*>
fn void? launch(ProgramEnvironment* environment, LaunchPlan plan) => @pool()
{
	// why carry on without it: the game still plays, only without the overlay (Zig: `catch null`; here the only
	// fault is NO_OVERLAY_ENVIRONMENT, the randomizer's own environment)
	EnvironmentVariables* child_variables = overlay_environment(tmem, environment, plan) ?? null;
	if (!start_detached_program(plan.argv, plan.working_dir, child_variables)) return LAUNCH_FAILED~;
}

<*
 The environment the plan's program gets for the in-game overlay (platform/overlayinstall says why), or
 NO_OVERLAY_ENVIRONMENT (Zig: null) for the randomizer's own environment unchanged:
   - Longshot Nightly with the overlay installed for the profile (its goggles_overlay folder): Windows,
     VK_ADD_LAYER_PATH (that folder) and VK_INSTANCE_LAYERS (the layer), each added to what is there already, so
     every build of the profile loads the overlay, even one the launcher makes at this very start; Linux,
     GOGGLES_OVERLAY_FOLDER (that folder), which the layer reads its overlay_config.toml from.
   - Linux, when the overlay's layer is installed for this user: GOGGLES_OVERLAY=1, which is what switches the layer
     on; in a game without the overlay installed the layer only passes calls on.
 A copy of `environment`'s variables with those changes, in `allocator` (an arena); `environment` is left as it was.
 Zig: `overlayEnvironment`.
*>
fn EnvironmentVariables*? overlay_environment(Allocator allocator, ProgramEnvironment* environment, LaunchPlan plan)
{
	bool linux_layer_installed = false;
	$if host::HOST_SYSTEM == OTHER_UNIX:
		linux_layer_installed = overlayinstall::linux_layer_installed(allocator, environment);
	$endif
	String? profile_overlay_folder = NO_OVERLAY_ENVIRONMENT~;
	if (plan.kind == LONGSHOT_NIGHTLY && plan.profile_folder.len > 0)
	{
		profile_overlay_folder = overlayinstall::installed_profile_overlay_folder(allocator, plan.profile_folder);
	}
	if (!linux_layer_installed && !@ok(profile_overlay_folder)) return NO_OVERLAY_ENVIRONMENT~;

	EnvironmentVariables* environ_copy = alloc::new(allocator, EnvironmentVariables);
	environ_copy.init(allocator);
	environment.variables.value_by_lookup_name.@each(; String name, String value)
	{
		environ_copy.set(name, value);
	};
	if (linux_layer_installed) environ_copy.set(overlayinstall::LINUX_ENABLE_VARIABLE, "1");
	if (try overlay_folder = profile_overlay_folder)
	{
		$switch host::HOST_SYSTEM:
			$case WINDOWS:
				put_added_to_list(allocator, environ_copy, "VK_ADD_LAYER_PATH", overlay_folder);
				put_added_to_list(allocator, environ_copy, "VK_INSTANCE_LAYERS", overlayinstall::LAYER_NAME);
			$case OTHER_UNIX:
				environ_copy.set(overlayinstall::LINUX_OVERLAY_FOLDER_VARIABLE, overlay_folder);
			$default:
		$endswitch
	}
	return environ_copy;
}

<*
 Sets variable `name` of `variables` to `entry` after what it holds already (";" between them, as Windows' Vulkan
 loader reads lists); an entry already listed isn't added twice. Zig: `putAddedToList`.
*>
fn void put_added_to_list(Allocator allocator, EnvironmentVariables* variables, String name, String entry) @local
{
	String existing = variables.get(name) ?? "";
	// Zig: std.mem.splitScalar(u8, existing, ';'), every piece (one empty piece for "")
	usz piece_start = 0;
	while (true)
	{
		usz piece_end = existing.len;
		if (try semicolon = existing[piece_start..].index_of_char(';')) piece_end = piece_start + (usz)semicolon;
		if (equals_ignoring_ascii_case(existing[piece_start:piece_end - piece_start].trim(" "), entry)) return;
		if (piece_end == existing.len) break;
		piece_start = piece_end + 1;
	}
	String value = existing.len == 0 ? entry : string::format(allocator, "%s;%s", existing, entry);
	variables.set(name, value);
}
