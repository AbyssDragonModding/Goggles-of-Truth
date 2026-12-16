// Tests for goggles::launcher (src/launcher.c3), the console launcher. Zig's launcher.zig has no tests of its own
// (only its imports'); these check its console lines against what the Zig reference's own goggles_launcher printed
// (built from launcher.zig, run with the same options): a wrong option, and a whole --simulate with the pauses left out.
// Nothing here reaches the network, replaces a program or starts the window.
module goggles::tests::launcher;
import goggles::launcher, goggles::launcher_flow, goggles::version;
import goggles::tests::launcher_flow, goggles::tests::zig_release_text;
import std::io, std::core::string;

<* What Zig's goggles_launcher printed for `--simulate` (from its second line: the first names the version). *>
const String ZIG_SIMULATION_LINES = "Simulation (nothing is downloaded or changed). Checking for a newer version...\nVersion 0.8.10 is out (you have 0.8.9).\ndownloading Goggles-of-Truth-0.8.10-windows-x64.zip (4810 KB)...\n  10% (521 of 4810 KB)\n  20% (1002 of 4810 KB)\n  30% (1483 of 4810 KB)\n  40% (1964 of 4810 KB)\n  50% (2445 of 4810 KB)\n  60% (2926 of 4810 KB)\n  70% (3407 of 4810 KB)\n  80% (3888 of 4810 KB)\n  90% (4369 of 4810 KB)\n  100% (4810 of 4810 KB)\nunpacking...\ninstalling...\nVersion 0.8.10 installed (simulated: your files weren't changed).\n";
const String ZIG_SIMULATION_FIRST_LINE = "Goggles of Truth Randomizer launcher (version 0.8.9)";
<* ... and for `--pretend-version` with nothing after it (exit code 2). *>
const String ZIG_MISSING_VALUE = "MissingValue: usage: goggles_launcher [--check-only] [--no-launch] [--simulate] [--pretend-version VERSION]\n\n";

fn void a_wrong_option_prints_the_usage() @test
{
	DString printed;
	printed.init(mem);
	defer printed.free();
	assert(launcher::run_console_launcher({ "goggles_launcher", "--pretend-version" }, &printed) == 2);
	assert(printed.str_view() == ZIG_MISSING_VALUE);
	printed.clear();
	assert(launcher::run_console_launcher({ "goggles_launcher", "--fast" }, &printed) == 2);
	assert(printed.str_view() == "UnknownOption: " +++ launcher_flow::USAGE +++ "\n");
}

fn void the_first_line_names_the_version() @test => @pool()
{
	assert(zig_release_text::for_this_release(ZIG_SIMULATION_FIRST_LINE) == string::tformat("%s launcher (version %s)", version::RANDOMIZER_NAME,
		version::RELEASE_VERSION));
}

fn void no_pause(long milliseconds) @local
{
}

fn String no_program_start(String[] command, String working_folder, bool wait) @local
{
	unreachable("the simulation never starts a program");
}

fn void a_simulation_prints_as_zig() @test
{
	DString printed;
	printed.init(mem);
	defer printed.free();
	ConsoleStatus console = { .out = &printed };
	LauncherSystem system = launcher_flow::real_launcher_system();
	system.pause_milliseconds = &no_pause;
	system.start_program = &no_program_start;
	LaunchOptions options = launcher_flow::parse_launch_options({ "--simulate" })!!;
	UpdateOutcome outcome = launcher_flow::run_update_using(mem, console.reporter(), options, "L", "F", system);
	assert(outcome.install_only_exit_code == INSTALLED && !outcome.needs_attention);
	// (recorded on Windows x64: on another system the download names that system's ZIP)
	String expected = zig_release_text::for_this_release(goggles::tests::launcher_flow::with_this_systems_zip(ZIG_SIMULATION_LINES));
	if (printed.str_view() != expected)
	{
		io::eprintfn("--- Zig:\n%s--- C3:\n%s", expected, printed.str_view());
		unreachable("the console lines differ from Zig");
	}
}

fn void the_download_lines_come_every_ten_percent() @test
{
	DString printed;
	printed.init(mem);
	defer printed.free();
	ConsoleStatus console = { .out = &printed };
	StatusReporter status = console.reporter();
	// no total: nothing; the same tenth twice: one line; a step back: printed again
	status.report_download(status.context, 500, 0);
	status.report_download(status.context, 10 * 1024, 100 * 1024);
	status.report_download(status.context, 19 * 1024, 100 * 1024);
	status.report_download(status.context, 5 * 1024, 100 * 1024);
	status.report_download(status.context, 100 * 1024, 100 * 1024);
	assert(printed.str_view() == "  10% (10 of 100 KB)\n  0% (5 of 100 KB)\n  100% (100 of 100 KB)\n");
}

fn void the_launcher_finds_its_own_path() @test => @pool()
{
	String path = launcher::own_executable_path(tmem)!!;
	$if env::WIN32:
		assert(path.ends_with(".exe") && path.len > 3 && path[1] == ':', "%s", path);
	$else
		assert(path.len > 1 && path[0] == '/', "%s", path);
	$endif
}
