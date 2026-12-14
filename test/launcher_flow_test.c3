// Tests for goggles::launcher_flow (src/launcher_flow*.c3): the two tests of Zig's launcher_flow.zig, same cases and
// expectations, then what the Zig reference's own launcher_flow.zig did (launcher_flow_zig_values.c3) with the same
// fakes: the options of 21 argument lists, 336 updates (every check result, install result, folder access and answer
// to the administrator prompt, for six option sets, with and without an interrupted update and the debug build's
// guard), three simulations and five window starts.
//
// Nothing here touches the network, replaces a program or shows the administrator prompt: GitHub, the install, the
// folder check and the prompt are fakes (LauncherSystem). Only the window-start cases start a real program
// (Windows' hostname.exe, its output thrown away) or try to (a text file named .exe, a missing working folder).
module goggles::tests::launcher_flow;
import goggles::launcher_flow, goggles::platform::updater, goggles::platform::elevation;
import goggles::tests::launcher_flow_zig_values, goggles::tests::zig_release_text;
import goggles::core::fs, goggles::version;
import std::io, std::os, std::time, std::core::string;

// ------------------------------------------------------------------------------------------------- the Zig tests

fn void the_launchers_options() @test
{
	LaunchOptions plain = launcher_flow::parse_launch_options({})!!;
	assert(!plain.check_only && !plain.no_launch && !plain.install_only && !plain.simulate);
	assert(plain.starts_window());
	assert(plain.installed_version() == version::RELEASE_VERSION);
	LaunchOptions testing = launcher_flow::parse_launch_options({ "--check-only", "--pretend-version", "0.8.0" })!!;
	assert(testing.check_only && !testing.starts_window());
	assert(testing.installed_version() == "0.8.0");
	assert(launcher_flow::parse_launch_options({ "--simulate" })!!.simulate);
	assert(@catch(launcher_flow::parse_launch_options({ "--pretend-version" })) == launcher_flow::MISSING_VALUE);
	assert(@catch(launcher_flow::parse_launch_options({ "--pretend-version", "old" })) == launcher_flow::NOT_A_VERSION);
	assert(@catch(launcher_flow::parse_launch_options({ "--fast" })) == launcher_flow::UNKNOWN_OPTION);
}

Phase last_phase @local;

fn void remember_phase(void* context, Phase phase, String line) @local
{
	last_phase = phase;
}

fn void ignore_download(void* context, ulong received, ulong total) @local
{
}

fn void the_updaters_lines_become_phases() @test
{
	last_phase = CHECKING;
	StatusReporter status = { .report_phase = &remember_phase, .report_download = &ignore_download };
	launcher_flow::report_updater_line(&status, "Update: unpacking...");
	assert(last_phase == UNPACKING);
	launcher_flow::report_updater_line(&status, "Update: version 0.8.2 installed.");
	assert(last_phase == INSTALLED);
}

// ------------------------------------------------------------------------------------------ the fakes and the log

// what happened, written as the Zig harness wrote it
DString transcript @local;

FakeFind fake_find_result @local;
FakeInstall fake_install_result @local;
FolderWriteAccess fake_access @local;
bool fake_undo_result @local;
char fake_admin_kind @local;
char fake_admin_code @local;
String fake_admin_text @local;
String[] fake_window_command @local;

fn void log_line(String format, args...) @local
{
	transcript.appendf(format, ...args);
}

<* Zig's @tagName of a phase: "checking", "up_to_date", ... *>
fn String phase_tag(Phase phase) @local
{
	switch (phase)
	{
		case CHECKING: return "checking";
		case UP_TO_DATE: return "up_to_date";
		case OFFLINE: return "offline";
		case DOWNLOADING: return "downloading";
		case UNPACKING: return "unpacking";
		case INSTALLING: return "installing";
		case INSTALLED: return "installed";
		case WAITING_FOR_ADMINISTRATOR: return "waiting_for_administrator";
		case PROBLEM: return "problem";
		case STARTING: return "starting";
		case FINISHED: return "finished";
	}
}

fn void record_phase(void* context, Phase phase, String line) @local
{
	log_line("phase %s %s\n", phase_tag(phase), line);
}

fn void record_download(void* context, ulong received, ulong total) @local
{
	log_line("download %d/%d\n", received, total);
}

const StatusReporter RECORDER @local = { .report_phase = &record_phase, .report_download = &record_download };

fn bool fake_undo(String app_folder) @local
{
	log_line("call undo %s\n", app_folder);
	return fake_undo_result;
}

fn void fake_leftovers(String app_folder) @local
{
	log_line("call leftovers %s\n", app_folder);
}

fn Release? fake_find(Allocator allocator, String current_version) @local
{
	log_line("call find %s\n", current_version);
	switch (fake_find_result)
	{
		case NONE: return updater::NO_NEWER_RELEASE~;
		case NETWORK: return updater::NETWORK_FAILED~;
		case BAD: return updater::BAD_RELEASE~;
		case INSTALL: return updater::INSTALL_FAILED~;
		case RELEASE:
			return {
				.version = "9.9.9".copy(allocator),
				.page_url = "https://github.com/AbyssDragonModding/Goggles-of-Truth/releases/tag/9.9.9".copy(allocator),
				.asset_name = "Goggles-of-Truth-9.9.9-windows-x64.zip".copy(allocator),
				.asset_url = "https://example.invalid/a.zip".copy(allocator),
				.asset_size = 4096,
			};
	}
}

fn void? fake_install(Release release, String app_folder, UpdateLineReporter progress, void* context,
	DownloadProgress download_progress) @local
{
	log_line("call install %s %s\n", release.version, app_folder);
	progress(context, "Update: downloading Goggles-of-Truth-9.9.9-windows-x64.zip (4 KB)...");
	if (download_progress.report)
	{
		download_progress.report(download_progress.context, 1000, 4096);
		download_progress.report(download_progress.context, 4096, 4096);
	}
	if (fake_install_result == NETWORK) return updater::NETWORK_FAILED~;
	progress(context, "Update: unpacking...");
	if (fake_install_result == BAD) return updater::BAD_RELEASE~;
	progress(context, "Update: installing...");
	progress(context, "Update: kept 3 files of yours");
	progress(context, "no prefix: downloading again");
	if (fake_install_result == INSTALL) return updater::INSTALL_FAILED~;
	progress(context, "Update: version 9.9.9 installed.");
}

fn FolderWriteAccess fake_folder_access(String folder) @local
{
	log_line("call access %s\n", folder);
	return fake_access;
}

fn ElevatedRunResult fake_admin(Allocator allocator, String program, String[] arguments) @local
{
	log_line("call admin %s", program);
	foreach (argument : arguments) log_line(" [%s]", argument);
	log_line("\n");
	switch (fake_admin_kind)
	{
		case 0: return { .outcome = FINISHED, .exit_code = fake_admin_code };
		case 1: return { .outcome = DECLINED };
		default: return { .outcome = UNAVAILABLE, .explanation = dstring::new(allocator, fake_admin_text) };
	}
}

fn void no_pause(long milliseconds) @local
{
}

fn String no_program_start(String[] command, String working_folder, bool wait) @local
{
	unreachable("the update never starts a program");
}

fn String[] fake_window_start_command(Allocator allocator, String app_folder) @local
{
	if (fake_window_command.len == 0) return {};
	String[] command = alloc::alloc_array(allocator, String, fake_window_command.len);
	foreach (index, part : fake_window_command) command[index] = part.copy(allocator);
	return command;
}

fn LauncherSystem fake_system(bool debug_build) @local
{
	return {
		.find_release = &fake_find,
		.download_and_install = &fake_install,
		.folder_write_access = &fake_folder_access,
		.run_with_administrator_rights = &fake_admin,
		.undo_interrupted_install = &fake_undo,
		.remove_leftovers = &fake_leftovers,
		.pause_milliseconds = &no_pause,
		.start_program = &no_program_start,
		.is_debug_build = debug_build,
	};
}

<* `expected` without the harness's "call free-explanation" lines (the C3 explanation is a DString: see below). *>
fn String without_free_calls(String expected) @local
{
	DString kept = dstring::temp(expected);
	kept.replace("call free-explanation\n", "");
	return kept.str_view();
}

<*
 `zig_text` as it reads on this system: the Zig simulations were recorded on Windows x64, so their download is
 "...-windows-x64.zip"; on another system the updater rightly asks for that system's ZIP (updater::release_system_name).
 Only for the simulations: the update cases' fake releases always name windows-x64.
*>
fn String with_this_systems_zip(String zig_text)
{
	DString adjusted = dstring::temp(zig_text);
	adjusted.replace("-windows-x64.zip", string::tformat("-%s.zip", updater::release_system_name()));
	return adjusted.str_view();
}

<* `zig_expected` is the Zig reference's text: compared with this release's numbers in it (zig_release_text). *>
fn void assert_same_transcript(String name, String zig_expected, String got) @local
{
	String expected = zig_release_text::for_this_release(zig_expected);
	if (expected == got) return;
	io::eprintfn("%s differs from Zig.\n--- Zig:\n%s--- C3:\n%s", name, expected, got);
	unreachable("a launcher_flow transcript differs from Zig");
}

// ---------------------------------------------------------------------------------------------- parity with Zig

fn void the_options_match_zig() @test => @pool()
{
	foreach (zig_case : launcher_flow_zig_values::PARSE_CASES)
	{
		LaunchOptions? parsed = launcher_flow::parse_launch_options(zig_case.arguments);
		String result;
		if (catch failure = parsed)
		{
			result = string::tformat("error %s", launcher_flow::parse_fault_zig_name(failure));
		}
		else
		{
			result = string::tformat("check=%s no_launch=%s install=%s simulate=%s pretend=%s installed=%s starts=%s",
				parsed.check_only, parsed.no_launch, parsed.install_only, parsed.simulate, parsed.pretend_version,
				parsed.installed_version(), parsed.starts_window());
		}
		assert_same_transcript(string::tformat("options %s", zig_case.arguments), zig_case.result, result);
	}
}

fn void every_update_matches_zig() @test => @pool()
{
	transcript.init(mem, 4096);
	defer transcript.free();
	foreach (index, zig_case : launcher_flow_zig_values::UPDATE_CASES)
	{
		transcript.clear();
		fake_undo_result = zig_case.undo;
		fake_find_result = zig_case.find;
		fake_install_result = zig_case.install;
		switch (zig_case.access)
		{
			case WRITABLE: fake_access = WRITABLE;
			case NEEDS_ADMINISTRATOR: fake_access = NEEDS_ADMINISTRATOR;
			case READ_ONLY: fake_access = READ_ONLY;
		}
		fake_admin_kind = 1;
		if (zig_case.admin_index >= 0)
		{
			fake_admin_kind = launcher_flow_zig_values::ADMIN_KINDS[zig_case.admin_index];
			fake_admin_code = launcher_flow_zig_values::ADMIN_CODES[zig_case.admin_index];
			fake_admin_text = launcher_flow_zig_values::ADMIN_TEXTS[zig_case.admin_index];
		}
		LaunchOptions options = launcher_flow::parse_launch_options(
			launcher_flow_zig_values::ARGUMENT_LISTS[zig_case.arguments_index])!!;

		// why: the release and the administrator prompt's explanation must all be given back (Zig's harness logged
		// the explanation's deinit; a DString's free can't be logged, so the allocator counts instead)
		TrackingAllocator tracking;
		tracking.init(mem);
		defer tracking.free();
		UpdateOutcome outcome = launcher_flow::run_update_using(&tracking, RECORDER, options,
			"C:\\Games\\Goggles\\goggles_launcher.exe", "C:\\Games\\Goggles", fake_system(zig_case.debug_build));
		log_line("outcome %d %s\n", outcome.install_only_exit_code.exit_code, outcome.needs_attention);
		assert(tracking.allocated() == 0, "the release or the explanation wasn't freed");

		assert_same_transcript(string::tformat("update case %d", index), without_free_calls(zig_case.transcript),
			transcript.str_view());
	}
}

fn void every_simulation_matches_zig() @test => @pool()
{
	transcript.init(mem, 4096);
	defer transcript.free();
	foreach (index, zig_case : launcher_flow_zig_values::SIMULATE_CASES)
	{
		transcript.clear();
		LaunchOptions options = launcher_flow::parse_launch_options(zig_case.arguments)!!;
		UpdateOutcome outcome = launcher_flow::run_update_using(mem, RECORDER, options, "L", "F", fake_system(true));
		log_line("outcome %d %s\n", outcome.install_only_exit_code.exit_code, outcome.needs_attention);
		assert_same_transcript(string::tformat("simulation %d", index), with_this_systems_zip(zig_case.transcript), transcript.str_view());
	}
}

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_launcher_flow_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

fn bool window_case_started(WindowCaseKind kind, String app_folder, String[] command, WindowCommandMaker make_command,
	ProgramStarter starter) @local
{
	transcript.clear();
	fake_window_command = command;
	bool started = launcher_flow::start_window_using(mem, RECORDER, app_folder, make_command, starter);
	log_line("started %s\n", started);
	assert_same_transcript(string::tformat("window case %s", kind), launcher_flow_zig_values::WINDOW_TRANSCRIPTS[kind.ordinal],
		transcript.str_view());
	return started;
}

<* Windows x64 only: the texts name its paths and its window's program. *>
fn void every_window_start_matches_zig() @test @feat(WIN32) => @pool()
{
	$if env::X86_64:
		transcript.init(mem, 1024);
		defer transcript.free();
		window_case_started(COMMAND_LINE_ONLY, "C:\\Games\\Goggles", {}, &fake_window_start_command, &no_program_start);
		// the real command: Windows' program next to the launcher
		window_case_started(MISSING, "C:\\nowhere\\Goggles", {}, &updater::window_start_command, &no_program_start);
		String system_folder = "C:\\Windows\\System32";
		String hostname = "C:\\Windows\\System32\\hostname.exe";
		window_case_started(STARTS, system_folder, { hostname }, &fake_window_start_command,
			&launcher_flow::start_program_in_folder);
		String folder = make_scratch_folder("not_a_program");
		defer (void)fs::delete_tree(folder);
		String not_a_program = fs::join(tmem, folder, "goggles_of_truth_rando.exe");
		fs::write_all(not_a_program, "not a program\n")!!;
		window_case_started(NOT_A_PROGRAM, folder, { not_a_program }, &fake_window_start_command,
			&launcher_flow::start_program_in_folder);
		window_case_started(NO_WORKING_FOLDER, "C:\\nowhere\\Goggles", { hostname }, &fake_window_start_command,
			&launcher_flow::start_program_in_folder);
	$endif
}

fn void the_simulated_download_names_this_systems_zip() @test
{
	// the harness's fake named Windows x64's ZIP: the real name on that system
	$if env::WIN32 && env::X86_64:
		assert(updater::release_system_name() == "windows-x64");
	$endif
}
