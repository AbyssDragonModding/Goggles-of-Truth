<*
 Builds every program of the randomizer for each platform, copies Raven's shared library next to them, and runs the
 test build (all unit tests) for the platform this script runs on.

 Run it from the project folder:

     c3c compile-run --output-dir build scripts/build_all.c3

 Options (after `--`):

     --platform <name>        only this platform (windows-x64, linux-x64, macos-x64); give it more than once for several
     --debug-only             skip the release builds
     --no-tests               skip the test build
     --cc <path>              C compiler for zstd when building for another platform (a clang that targets it)
     --linux-crt <dir>        Linux sysroot folder with crt1.o, needed to build linux-x64 from another platform
     --linux-crtbegin <dir>   folder with crtbegin.o, needed to build linux-x64 from another platform
     --macos-sdk <dir>        macOS SDK, needed to build macos-x64 from another platform (`c3c fetch-sdk macos`)
     --platform-folders       put this platform's builds in build/<platform>/ too (used when WSL builds Linux in the
                              same folder as Windows, so neither overwrites the other's build/debug)

 Where things go:

     this platform     build/debug, build/release (the project.json folders, as `c3c build` uses)
     other platforms   build/<platform>/debug, build/<platform>/release
     object files      <that platform's folder>/obj/<target>
     console launcher  <that folder>/console (it has the same name as the window launcher)
     in-game overlay   build/overlay, and an overlay folder next to the programs (scripts/build_overlay.c3; Windows and
                       Linux x64, on that platform itself)

 Each platform's own programs can only be tested on that platform, so the test build runs for this platform only.

 Linux from Windows: when no Linux sysroot is given and WSL has c3c, this script runs itself inside WSL for linux-x64
 (`--platform linux-x64 --platform-folders`), so Linux is built natively and its tests run there too. WSL needs
 build-essential (gcc, the C runtime) and c3c 0.8.6 on its PATH.

 A platform that needs cross-building tools nobody gave is skipped with the reason, not failed. Raven only comes prebuilt
 for x64, so there are no ARM64 builds (the Zig version has the same limit).

 The builds run one after another: c3c already uses every core for one build, and two builds at once would share
 the same object folders.
*>
module build_all;
import std::io, std::io::file, std::io::path, std::os::process, std::collections::list;

const String RAVEN_LINKED_LIBS_FOLDER = "vendor/raven.c3l/linked-libs";
<*
 The Archipelago client's libraries (goggles_archipelago.dll and APCpp.dll, libgoggles_archipelago.so and libAPCpp.so):
 the window (project.json's `debug` and `release` targets) and the test runner load them when they start, so debug
 and release folders get them. windows-x64 and linux-x64 have them.
*>
const String ARCHIPELAGO_LINKED_LIBS_FOLDER = "vendor/archipelago.c3l/linked-libs";
const String[] ALL_PLATFORMS = { "windows-x64", "linux-x64", "macos-x64" };

<* The project.json targets built into the debug folder, then the release folder. Console launchers go to /console. *>
const String[] DEBUG_FOLDER_TARGETS = { "debug", "launcher", "cli" };
const String[] RELEASE_FOLDER_TARGETS = { "release", "launcher-release", "cli-release" };
const String DEBUG_CONSOLE_LAUNCHER_TARGET = "launcher-console";
const String RELEASE_CONSOLE_LAUNCHER_TARGET = "launcher-console-release";

struct BuildOptions
{
	List{String} platforms;
	bool build_release;
	bool run_tests;
	String c_compiler;
	String linux_crt_folder;
	String linux_crtbegin_folder;
	String macos_sdk_folder;
	bool use_platform_folders;
}

enum StepOutcome
{
	PASSED,
	FAILED,
	SKIPPED,
}

struct StepResult
{
	String description;
	StepOutcome outcome;
	String reason;
}

List{StepResult} step_results;

fn String host_platform_name()
{
	$switch:
		$case env::ARCH_TYPE != ArchType.X86_64: return "unsupported";
		$case env::WIN32: return "windows-x64";
		$case env::DARWIN: return "macos-x64";
		$case env::LINUX: return "linux-x64";
		$default: return "unsupported";
	$endswitch
}

fn void record_step(String description, StepOutcome outcome, String reason = "")
{
	step_results.push({ .description = description.copy(mem), .outcome = outcome, .reason = reason.copy(mem) });
}

<* Runs one command with this console's output, and says whether it ended with exit code 0. *>
fn bool run_command_and_report(String[] command_line)
{
	io::printfn("\n> %s", string::tjoin(command_line, " "));
	int? exit_code = process::run(command_line, SpawnOptions.INHERIT_ENV | SpawnOptions.INHERIT_STDIO);
	if (catch start_fault = exit_code)
	{
		io::eprintfn("Couldn't start %s: %s", command_line[0], start_fault);
		return false;
	}
	return exit_code == 0;
}

<*
 Why `platform` can't be built here, or "" when it can: building for another platform needs that platform's C runtime
 or SDK, and a C compiler that targets it for the zstd C files (c3c otherwise hands them to this platform's compiler).
*>
fn String missing_cross_build_tools(String platform, BuildOptions* options)
{
	if (platform == host_platform_name()) return "";
	if (platform == "windows-x64") return "building for Windows from another platform isn't set up (run it on Windows)";
	if (platform == "linux-x64" && (!options.linux_crt_folder || !options.linux_crtbegin_folder))
	{
		return "needs WSL with c3c and build-essential, or --cc with --linux-crt and --linux-crtbegin, or run it on Linux";
	}
	if (!options.c_compiler) return "needs --cc, a C compiler that targets it (for zstd)";
	if (platform == "macos-x64" && !options.macos_sdk_folder) return "needs --macos-sdk (`c3c fetch-sdk macos`), or run it on macOS";
	return "";
}

<* Where `platform`'s builds go: build/ for this platform (as `c3c build`), build/<platform> for the others. *>
fn String platform_build_root(String platform, BuildOptions* options)
{
	bool is_host_platform = platform == host_platform_name();
	return is_host_platform && !options.use_platform_folders ? "build" : string::tformat("build/%s", platform);
}

<* The c3c command that builds `project_target` for `platform` into `output_folder`. *>
fn String[] build_command(String project_target, String platform, String output_folder, BuildOptions* options)
{
	List{String} command_line;
	command_line.tinit();
	command_line.push_all({ "c3c", "build", project_target, "--output-dir", output_folder });
	// Each target gets its own object folder (<platform root>/obj/<target>). c3c compiles zstd's C files into a temporary
	// folder inside it and deletes that folder afterwards; with one shared folder a release build once linked after the
	// files were gone ("could not open ...zstd_decompress.obj"). c3c rebuilds every time, so nothing is lost.
	String platform_root = platform_build_root(platform, options);
	command_line.push_all({ "--build-dir", string::tformat("%s/obj/%s", platform_root, project_target) });
	if (platform != host_platform_name())
	{
		command_line.push_all({ "--target", platform, "--cc", options.c_compiler });
		if (platform == "linux-x64")
		{
			command_line.push_all({ "--linux-crt", options.linux_crt_folder, "--linux-crtbegin", options.linux_crtbegin_folder });
		}
		if (platform == "macos-x64") command_line.push_all({ "--macos-sdk", options.macos_sdk_folder });
	}
	return command_line.array_view();
}

fn void build_target_into_folder(String project_target, String platform, String output_folder, BuildOptions* options)
{
	path::mkdir(output_folder, recursive: true) ?? false;
	// c3c can't make a nested build folder itself ("Failed to create build directory").
	path::mkdir(string::tformat("%s/obj/%s", platform_build_root(platform, options), project_target), recursive: true) ?? false;
	String description = string::tformat("%s: %s -> %s", platform, project_target, output_folder);
	bool built = run_command_and_report(build_command(project_target, platform, output_folder, options));
	record_step(description, built ? PASSED : FAILED, built ? "" : "c3c build failed (see its output above)");
}

<*
 True for the files a program loads when it starts: raven.dll, libraven.so (and its .so.0 / .so.0.3.0 names) and
 libraven*.dylib. raven.lib is only the linker's import library, and .gitkeep only keeps the folder in git.
*>
fn bool is_loaded_shared_library(String file_name)
{
	return file_name.ends_with(".dll") || file_name.ends_with(".dylib") || file_name.contains(".so");
}

<* Copies Raven's shared library for `platform` into `destination_folder`; says how many files it copied. *>
fn usz? copy_raven_shared_library(String platform, String destination_folder) => @pool()
{
	// macOS has one folder for x64 and Apple Silicon (its library is universal)
	String raven_folder_name = platform.starts_with("macos") ? "macos" : platform;
	String source_folder = string::tformat("%s/%s", RAVEN_LINKED_LIBS_FOLDER, raven_folder_name);
	path::mkdir(destination_folder, recursive: true)!;
	PathList library_files = path::ls(tmem, path::tnew(source_folder)!, no_dirs: true)!;
	usz copied_file_count = 0;
	foreach (library_file : library_files)
	{
		String file_name = library_file.basename();
		if (!is_loaded_shared_library(file_name)) continue;
		char[] library_bytes = file::load_temp(string::tformat("%s/%s", source_folder, file_name))!;
		file::save(string::tformat("%s/%s", destination_folder, file_name), library_bytes)!;
		copied_file_count++;
	}
	return copied_file_count;
}

<*
 Copies the Archipelago client's libraries for `platform` into `destination_folder`, when it has them (Windows x64,
 Linux x64);
 says how many files it copied.
*>
fn usz? copy_archipelago_shared_libraries(String platform, String destination_folder) => @pool()
{
	String source_folder = string::tformat("%s/%s", ARCHIPELAGO_LINKED_LIBS_FOLDER, platform);
	if (!path::is_dir(path::tnew(source_folder)!)) return 0;
	PathList library_files = path::ls(tmem, path::tnew(source_folder)!, no_dirs: true)!;
	usz copied_file_count = 0;
	foreach (library_file : library_files)
	{
		String file_name = library_file.basename();
		if (!is_loaded_shared_library(file_name)) continue;
		char[] library_bytes = file::load_temp(string::tformat("%s/%s", source_folder, file_name))!;
		file::save(string::tformat("%s/%s", destination_folder, file_name), library_bytes)!;
		copied_file_count++;
	}
	return copied_file_count;
}

fn void copy_raven_shared_library_and_record(String platform, String destination_folder)
{
	// the Archipelago client's libraries too (the `debug` and `release` window targets link them)
	if (catch copy_fault = copy_archipelago_shared_libraries(platform, destination_folder))
	{
		record_step(string::tformat("%s: the Archipelago libraries -> %s", platform, destination_folder), FAILED,
			string::tformat("couldn't copy them: %s", copy_fault));
	}
	String description = string::tformat("%s: Raven's shared library -> %s", platform, destination_folder);
	usz? copied_file_count = copy_raven_shared_library(platform, destination_folder);
	if (catch copy_fault = copied_file_count)
	{
		record_step(description, FAILED, string::tformat("couldn't copy it: %s", copy_fault));
		return;
	}
	if (copied_file_count == 0)
	{
		record_step(description, FAILED, string::tformat("%s/%s has no shared library", RAVEN_LINKED_LIBS_FOLDER, platform));
		return;
	}
	record_step(description, PASSED);
}

<* True when this is Windows, WSL is installed and its Linux has c3c on the PATH. *>
fn bool wsl_can_build_linux()
{
	$if env::WIN32:
		// A WSL that can't start counts as exit code 1, the same as a Linux without c3c or a C compiler.
		int exit_code = process::run({ "wsl", "-e", "sh", "-c", "command -v c3c >/dev/null && command -v cc >/dev/null" },
			SpawnOptions.INHERIT_ENV | SpawnOptions.NO_WINDOW) ?? 1;
		return exit_code == 0;
	$else
		return false;
	$endif
}

<*
 Builds Linux by running this script inside WSL, in this same project folder, with its builds in build/linux-x64 (so
 they never overwrite Windows' build/debug). Its own summary is printed inside; here it counts as one step.
*>
fn void build_linux_through_wsl(BuildOptions* options)
{
	Path? project_folder = path::tcwd();
	if (catch project_folder)
	{
		record_step("linux-x64: build through WSL", FAILED, "couldn't read the project folder");
		return;
	}
	path::mkdir("build/linux-x64", recursive: true) ?? false;
	List{String} command_line;
	command_line.tinit();
	command_line.push_all({ "wsl", "--cd", (String)project_folder, "-e", "c3c", "compile-run", "--output-dir",
		"build/linux-x64", "scripts/build_all.c3", "--", "--platform", "linux-x64", "--platform-folders" });
	if (!options.build_release) command_line.push("--debug-only");
	if (!options.run_tests) command_line.push("--no-tests");
	bool passed = run_command_and_report(command_line.array_view());
	record_step(options.run_tests ? "linux-x64: every build and the test build, through WSL" : "linux-x64: every build, through WSL",
		passed ? PASSED : FAILED, passed ? "" : "see the WSL summary above");
}

<* Builds one platform's programs into its debug and release folders, then copies Raven's library next to them. *>
fn void build_platform(String platform, BuildOptions* options)
{
	if (platform == "linux-x64" && host_platform_name() == "windows-x64" && !options.linux_crt_folder && wsl_can_build_linux())
	{
		build_linux_through_wsl(options);
		return;
	}
	String missing_tools = missing_cross_build_tools(platform, options);
	if (missing_tools)
	{
		record_step(string::tformat("%s: every build", platform), SKIPPED, missing_tools);
		return;
	}
	String platform_root = platform_build_root(platform, options);

	String debug_folder = string::tformat("%s/debug", platform_root);
	foreach (project_target : DEBUG_FOLDER_TARGETS) build_target_into_folder(project_target, platform, debug_folder, options);
	build_target_into_folder(DEBUG_CONSOLE_LAUNCHER_TARGET, platform, string::tformat("%s/console", debug_folder), options);
	copy_raven_shared_library_and_record(platform, debug_folder);

	if (options.build_release)
	{
		String release_folder = string::tformat("%s/release", platform_root);
		foreach (project_target : RELEASE_FOLDER_TARGETS) build_target_into_folder(project_target, platform, release_folder, options);
		build_target_into_folder(RELEASE_CONSOLE_LAUNCHER_TARGET, platform, string::tformat("%s/console", release_folder), options);
		copy_raven_shared_library_and_record(platform, release_folder);
	}

	if ((platform == "windows-x64" || platform == "linux-x64") && host_platform_name() == platform)
	{
		// scripts/build_overlay.c3: the overlay (all C3: c3c's `winmm` and `overlay` targets on Windows, `overlay-linux` on
		// Linux) into build/overlay, then its files into an overlay folder next to the programs (where Install to game looks)
		List{String} command_line;
		command_line.tinit();
		command_line.push_all({ "c3c", "compile-run", "--output-dir", "build", "scripts/build_overlay.c3", "--", debug_folder });
		if (options.build_release) command_line.push(string::tformat("%s/release", platform_root));
		bool built = run_command_and_report(command_line.array_view());
		record_step(string::tformat("%s: the in-game overlay (scripts/build_overlay.c3)", platform), built ? PASSED : FAILED,
			built ? "" : "the overlay didn't build (see its output above)");
	}
}

<*
 The test build: every unit test, for this platform. The test runner (testrun) lands in the debug folder and loads
 Raven from there, so the library is copied in first (build_platform does that when this platform is built too).
*>
fn void run_test_build(BuildOptions* options)
{
	String platform = host_platform_name();
	String platform_root = platform_build_root(platform, options);
	String debug_folder = string::tformat("%s/debug", platform_root);
	copy_raven_shared_library_and_record(platform, debug_folder);
	List{String} command_line;
	command_line.tinit();
	command_line.push_all({ "c3c", "test" });
	if (platform_root != "build")
	{
		path::mkdir(string::tformat("%s/obj/test", platform_root), recursive: true) ?? false;
		command_line.push_all({ "--build-dir", string::tformat("%s/obj/test", platform_root), "--output-dir", debug_folder });
	}
	bool passed = run_command_and_report(command_line.array_view());
	record_step(string::tformat("%s: test build (c3c test)", platform), passed ? PASSED : FAILED,
		passed ? "" : "a test failed or the tests didn't build (see the output above)");
}

excuse BAD_OPTION;

fn BuildOptions? read_options(String[] args)
{
	BuildOptions options = { .build_release = true, .run_tests = true };
	options.platforms.init(mem);
	for (usz argument_index = 1; argument_index < args.len; argument_index++)
	{
		String argument = args[argument_index];
		bool has_value = argument_index + 1 < args.len;
		switch (argument)
		{
			case "--debug-only": options.build_release = false;
			case "--no-tests": options.run_tests = false;
			case "--platform-folders": options.use_platform_folders = true;
			case "--platform":
			case "--cc":
			case "--linux-crt":
			case "--linux-crtbegin":
			case "--macos-sdk":
				if (!has_value)
				{
					io::eprintfn("%s needs a value.", argument);
					return BAD_OPTION~;
				}
				String value = args[++argument_index];
				switch (argument)
				{
					case "--platform":
						if (!array::contains(ALL_PLATFORMS, value))
						{
							io::eprintfn("Unknown platform %s (use windows-x64, linux-x64 or macos-x64).", value);
							return BAD_OPTION~;
						}
						options.platforms.push(value);
					case "--cc": options.c_compiler = value;
					case "--linux-crt": options.linux_crt_folder = value;
					case "--linux-crtbegin": options.linux_crtbegin_folder = value;
					default: options.macos_sdk_folder = value;
				}
			default:
				io::eprintfn("Unknown option %s (see the top of scripts/build_all.c3).", argument);
				return BAD_OPTION~;
		}
	}
	if (options.platforms.is_empty()) options.platforms.push_all(ALL_PLATFORMS);
	return options;
}

fn void print_summary()
{
	usz failed_count = 0;
	io::printn("\n================ Summary ================");
	foreach (step_result : step_results)
	{
		String outcome_label;
		switch (step_result.outcome)
		{
			case PASSED: outcome_label = "ok     ";
			case FAILED: outcome_label = "FAILED ";
			case SKIPPED: outcome_label = "skipped";
		}
		if (step_result.outcome == FAILED) failed_count++;
		if (step_result.reason)
		{
			io::printfn("%s  %s  (%s)", outcome_label, step_result.description, step_result.reason);
		}
		else
		{
			io::printfn("%s  %s", outcome_label, step_result.description);
		}
	}
	io::printfn(failed_count ? "\n%d step(s) failed." : "\nEverything that could be built here built.", failed_count);
}

fn int main(String[] args)
{
	if (host_platform_name() == "unsupported")
	{
		io::eprintn("This script runs on x64 Windows, Linux or macOS (Raven only comes prebuilt for those).");
		return 1;
	}
	if (!path::is_dir(path::tnew(RAVEN_LINKED_LIBS_FOLDER)!!))
	{
		io::eprintfn("Can't find %s. Run this from the project folder (the one with project.json).", RAVEN_LINKED_LIBS_FOLDER);
		return 1;
	}
	BuildOptions? options = read_options(args);
	if (catch options) return 1;
	step_results.init(mem);

	foreach (platform : options.platforms) build_platform(platform, &options);
	if (options.run_tests) run_test_build(&options);

	print_summary();
	foreach (step_result : step_results)
	{
		if (step_result.outcome == FAILED) return 1;
	}
	return 0;
}
