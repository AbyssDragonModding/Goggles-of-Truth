// What the launcher does, whatever shows it (the splash screen of the launcher window, or the console of
// src/launcher.c3 on the command-line only releases). Translated from Zig src/launcher_flow.zig (release 0.8.9):
//
//   1. puts back an update that was interrupted last time, and deletes what the last update left behind
//   2. asks GitHub for the newest release (platform/updater.c3) and compares it with this version
//   3. when a newer one is out: downloads this system's ZIP, unpacks it into a temporary folder and puts its files in
//      place of the installed ones, every replaced file kept until the swap is whole (a failure puts them all back).
//      What the player made (user_settings.toml, cache, save_backups, crash_logs, error_log.txt, logs) is never touched.
//      When the folder can't be written, the launcher asks for administrator rights (platform/elevation.c3).
//   4. starts the randomizer window: the updated one, or the installed one when there was no connection or the
//      update failed. The command-line only releases (ARM Windows and Linux) have no window.
//
// Every step tells a `StatusReporter` where it is: a phase, a line for the player, and the download's bytes.
//
//   goggles_launcher                       check, update, start the window
//   goggles_launcher --check-only          only say whether a newer release is out
//   goggles_launcher --no-launch           check and update, but don't start the window
//   goggles_launcher --pretend-version V   act as if version V were installed (testing: "0.8.0" finds the newest);
//                                          debug builds only install an update with this option
//   goggles_launcher --simulate            show a whole update (checking, downloading, unpacking, installing)
//                                          slowly, without the network and without changing a file, then close
//   goggles_launcher --install-only        (used by the launcher itself, with administrator rights) install the
//                                          newer release and exit: 0 installed, 3 nothing newer, 1 failed
//
// The system calls the flow makes (GitHub, the install, the folder check, the administrator prompt, the pauses of
// --simulate, starting the window) go through a `LauncherSystem`, so the tests can pass fakes that never touch the
// network, a file or the administrator prompt. `real_launcher_system()` is the real one. Starting the window is in
// launcher_flow_start_windows.c3 / launcher_flow_start_posix.c3.
module goggles::launcher_flow;
import std::io, std::core::string, std::thread;
import goggles::version, goggles::platform::updater, goggles::platform::elevation;

<*
 Debug builds are made from source: an update would replace them with the release (see `--pretend-version`).
 Zig: `builtin.mode == .debug`, here `c3c build` (safe, unoptimized), as crashlog's "Debug" build mode.
*>
const bool DEBUG_BUILD = env::COMPILER_SAFE_MODE && env::COMPILER_OPT_LEVEL == O0;

<* The exit codes of `--install-only`, read by the launcher that asked for administrator rights. *>
enum InstallOnlyExitCode : char (char exit_code)
{
	INSTALLED { 0 },
	FAILED { 1 },
	NOTHING_NEWER { 3 },
}

<* The launcher's options (Zig: LaunchOptions, every field false / "" by default). *>
struct LaunchOptions
{
	bool check_only;
	bool no_launch;
	bool install_only;
	bool simulate;
	// the version to act as installed instead of this one ("" = this one); a view of the argument it came from
	String pretend_version;
}

<* The version the launcher acts as installed. *>
fn String LaunchOptions.installed_version(&self)
{
	return self.pretend_version.len > 0 ? self.pretend_version : version::RELEASE_VERSION;
}

<* Whether the window is started at the end. *>
fn bool LaunchOptions.starts_window(&self)
{
	return !(self.check_only || self.no_launch || self.install_only || self.simulate);
}

// Zig: ParseError
excuse
{
	UNKNOWN_OPTION,
	MISSING_VALUE,
	NOT_A_VERSION,
}

<* The Zig error name of a parse fault ("UnknownOption", ...), which the console launcher prints before the usage. *>
fn String parse_fault_zig_name(fault failure)
{
	switch (failure)
	{
		case UNKNOWN_OPTION: return "UnknownOption";
		case MISSING_VALUE: return "MissingValue";
		default: return "NotAVersion";
	}
}

const String USAGE = "usage: goggles_launcher [--check-only] [--no-launch] [--simulate] [--pretend-version VERSION]\n";

<* Reads the launcher's options (`arguments` without the program's own name). The options keep views of `arguments`. *>
fn LaunchOptions? parse_launch_options(String[] arguments)
{
	LaunchOptions options;
	for (usz index = 0; index < arguments.len; index++)
	{
		String argument = arguments[index];
		if (argument == "--check-only")
		{
			options.check_only = true;
		}
		else if (argument == "--no-launch")
		{
			options.no_launch = true;
		}
		else if (argument == "--install-only")
		{
			options.install_only = true;
		}
		else if (argument == "--simulate")
		{
			options.simulate = true;
		}
		else if (argument == "--pretend-version")
		{
			index++;
			if (index >= arguments.len) return MISSING_VALUE~;
			// Zig: std.SemanticVersion.parse (updater's port of it)
			if (catch updater::parse_semantic_version(arguments[index])) return NOT_A_VERSION~;
			options.pretend_version = arguments[index];
		}
		else
		{
			return UNKNOWN_OPTION~;
		}
	}
	return options;
}

<* Where the launcher is, for the splash screen's look (the console only prints the lines). *>
enum Phase : char
{
	CHECKING,
	UP_TO_DATE,
	// GitHub couldn't be asked: the installed version starts
	OFFLINE,
	DOWNLOADING,
	UNPACKING,
	INSTALLING,
	INSTALLED,
	WAITING_FOR_ADMINISTRATOR,
	// something went wrong that the player should read; the installed version starts
	PROBLEM,
	STARTING,
	// nothing more to do (the command-line only release, or an option that starts no window)
	FINISHED,
}

<* Gets a phase with its line for the player. `line` only lives for the call: copy what is kept. *>
alias PhaseReporter = fn void(void* context, Phase phase, String line);
<* Gets the download's bytes: `received` of `total` (0 when GitHub gave no size). *>
alias DownloadReporter = fn void(void* context, ulong received, ulong total);

<*
 Receives every step: a phase with a line for the player, and the download's bytes. The calls come from the
 thread running the flow (the splash screen's worker thread). Some come from inside the updater's own `@pool`.
*>
struct StatusReporter
{
	void* context;
	PhaseReporter report_phase;
	DownloadReporter report_download;
}

<* The longest line `phase` gives (Zig formatted into a 1024-byte buffer; a longer line keeps its first 1024 bytes). *>
const usz STATUS_LINE_LIMIT = 1024;

<* Reports `new_phase` with the line `format` makes of `args` (C3's %s / %d where Zig had {s} / {d}). *>
fn void StatusReporter.phase(&self, Phase new_phase, String format, args...) => @pool()
{
	String line = string::tformat(format, ...args);
	if (line.len > STATUS_LINE_LIMIT) line = line[:STATUS_LINE_LIMIT];
	self.report_phase(self.context, new_phase, line);
}

<*
 updater::download_and_install_with_progress's lines ("Update: unpacking..."), as phases. `context` is the
 StatusReporter. Zig: StatusReporter.updaterLine (public here for the tests).
*>
fn void report_updater_line(void* context, String line)
{
	if (!context) return;
	StatusReporter* self = context;
	String text = line.starts_with("Update: ") ? line["Update: ".len..] : line;
	Phase step;
	if (text.starts_with("downloading"))
	{
		step = DOWNLOADING;
	}
	else if (text.starts_with("unpacking"))
	{
		step = UNPACKING;
	}
	else if (text.starts_with("installing"))
	{
		step = INSTALLING;
	}
	else if (text.starts_with("version"))
	{
		step = INSTALLED;
	}
	else
	{
		step = INSTALLING;
	}
	self.report_phase(self.context, step, text);
}

<* The ZIP's bytes, passed on to the StatusReporter in `context`. Zig: StatusReporter.downloadBytes. *>
fn void report_download_bytes(void* context, ulong received, ulong total)
{
	if (!context) return;
	StatusReporter* self = context;
	self.report_download(self.context, received, total);
}

struct UpdateOutcome
{
	InstallOnlyExitCode install_only_exit_code;
	// something went wrong that the player should read before the launcher closes
	bool needs_attention;
}

// ---------------------------------------------------------------------------------------------------------------------
// What the flow asks of the system
// ---------------------------------------------------------------------------------------------------------------------

alias ReleaseFinder = fn Release?(Allocator allocator, String current_version);
alias ReleaseInstaller = fn void?(Release release, String app_folder, UpdateLineReporter progress, void* context,
	DownloadProgress download_progress);
alias FolderWriteAccessCheck = fn FolderWriteAccess(String folder);
alias AdministratorRunner = fn ElevatedRunResult(Allocator allocator, String program, String[] arguments);
alias InterruptedInstallUndoer = fn bool(String app_folder);
alias LeftoverRemover = fn void(String app_folder);
alias Pause = fn void(long milliseconds);
<*
 Starts `command` (the program and its arguments) in `working_folder` with no input or output, and waits for it when
 `wait` is set. "" when it started, else the name Zig gave the failure ("FileNotFound", "AccessDenied", ...).
*>
alias ProgramStarter = fn String(String[] command, String working_folder, bool wait);
<* How the window is started: the program and its arguments, or an empty list (no window). *>
alias WindowCommandMaker = fn String[](Allocator allocator, String app_folder);

<*
 The system calls the flow makes. `real_launcher_system()` gives the real ones; tests pass fakes, so nothing touches
 the network, a file or the administrator prompt.
*>
struct LauncherSystem
{
	ReleaseFinder find_release;
	ReleaseInstaller download_and_install;
	FolderWriteAccessCheck folder_write_access;
	AdministratorRunner run_with_administrator_rights;
	InterruptedInstallUndoer undo_interrupted_install;
	LeftoverRemover remove_leftovers;
	Pause pause_milliseconds;
	ProgramStarter start_program;
	// Zig's `debug_build`: an update isn't installed without --pretend-version
	bool is_debug_build;
}

fn void pause_this_thread(long milliseconds) @local
{
	// why: Zig ignored a failed sleep (`catch {}`); the pause is only for watching --simulate
	(void)thread::sleep_ms(milliseconds);
}

fn LauncherSystem real_launcher_system()
{
	return {
		.find_release = &updater::find_release_newer_than,
		.download_and_install = &updater::download_and_install_with_progress,
		.folder_write_access = &elevation::folder_write_access,
		.run_with_administrator_rights = &elevation::run_with_administrator_rights,
		.undo_interrupted_install = &updater::undo_interrupted_install,
		.remove_leftovers = &updater::remove_leftovers,
		.pause_milliseconds = &pause_this_thread,
		.start_program = &start_program_in_folder,
		.is_debug_build = DEBUG_BUILD,
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Steps 1 to 3
// ---------------------------------------------------------------------------------------------------------------------

<*
 Steps 1 to 3. `launcher_path` is this program (run again for administrator rights). `allocator` holds the release
 while it is installed (Zig: gpa and an arena).
*>
fn UpdateOutcome run_update(Allocator allocator, StatusReporter status, LaunchOptions options, String launcher_path,
	String app_folder)
{
	return run_update_using(allocator, status, options, launcher_path, app_folder, real_launcher_system());
}

<* `run_update` with the system calls of `system` (tests: fakes). *>
fn UpdateOutcome run_update_using(Allocator allocator, StatusReporter status, LaunchOptions options,
	String launcher_path, String app_folder, LauncherSystem system)
{
	if (options.simulate) return simulate_update(status, options, system);

	// 1. what the last update left behind
	if (system.undo_interrupted_install(app_folder))
	{
		status.phase(CHECKING, "The last update was interrupted: the version you had before is back in place.");
	}
	system.remove_leftovers(app_folder);

	String installed_version = options.installed_version();

	// 2. a newer release?
	status.phase(CHECKING, "Checking for a newer version...");
	// why: not tmem: the updater works inside its own @pool, which would take back what it allocated in ours
	Release? found = system.find_release(allocator, installed_version);
	if (catch failure = found)
	{
		switch (failure)
		{
			case updater::NO_NEWER_RELEASE:
				status.phase(UP_TO_DATE, "You have the newest version (%s).", installed_version);
				return { .install_only_exit_code = NOTHING_NEWER };
			case updater::NETWORK_FAILED:
				status.phase(OFFLINE, "GitHub couldn't be reached (no internet connection?).%s", fallback_note(options));
			case updater::BAD_RELEASE:
				status.phase(OFFLINE, "GitHub's answer wasn't what a release looks like.%s", fallback_note(options));
			default:
				status.phase(OFFLINE, "The update check failed (%s).%s", updater::update_fault_zig_name(failure),
					fallback_note(options));
		}
		return { .install_only_exit_code = FAILED };
	}
	Release release = found;
	defer release.free(allocator);
	status.phase(CHECKING, "Version %s is out (you have %s).", release.version, installed_version);
	if (options.check_only) return { .install_only_exit_code = NOTHING_NEWER };
	if (system.is_debug_build && options.pretend_version.len == 0)
	{
		status.phase(UP_TO_DATE, "Version %s is out. This is a debug build made from source, so it doesn't update itself.",
			release.version);
		return { .install_only_exit_code = NOTHING_NEWER };
	}

	// 3. install: by this launcher, or by a copy with administrator rights
	FolderWriteAccess access = system.folder_write_access(app_folder);
	if (access == WRITABLE || options.install_only)
	{
		StatusReporter reporter = status;
		DownloadProgress download_progress = { .context = &reporter, .report = &report_download_bytes };
		if (catch failure = system.download_and_install(release, app_folder, &report_updater_line, &reporter,
			download_progress))
		{
			status.phase(PROBLEM, "The update couldn't be installed: %s. Nothing was changed.%s",
				install_failure_reason(failure), fallback_note(options));
			return { .install_only_exit_code = FAILED, .needs_attention = true };
		}
		status.phase(INSTALLED, "Version %s installed.", release.version);
		return { .install_only_exit_code = INSTALLED };
	}
	if (access == READ_ONLY)
	{
		status.phase(PROBLEM, "The randomizer's folder is on a disk that can't be written, so the update can't be installed. Move the folder somewhere you can write, or download version %s from %s",
			release.version, release.page_url);
		return { .install_only_exit_code = FAILED, .needs_attention = true };
	}
	return install_with_administrator_rights(allocator, status, options, launcher_path, release, system);
}

<* What happens instead of the update, for the end of a problem's line. *>
fn String fallback_note(LaunchOptions options) @local
{
	return options.starts_window() ? " Starting the version you have." : "";
}

<* Zig: installFailureReason (OutOfMemory, Zig's only other error, for anything else). *>
fn String install_failure_reason(fault failure) @local
{
	switch (failure)
	{
		case updater::NETWORK_FAILED: return "the download failed or stopped early (no internet connection?)";
		case updater::BAD_RELEASE: return "the download isn't a release of the randomizer for this system";
		case updater::INSTALL_FAILED: return "the files couldn't be replaced (is another copy of the randomizer open?)";
		default: return "out of memory";
	}
}

<* The folder needs administrator rights: the launcher runs again with them (`--install-only`) and waits. *>
fn UpdateOutcome install_with_administrator_rights(Allocator allocator, StatusReporter status, LaunchOptions options,
	String launcher_path, Release release, LauncherSystem system) @local
{
	status.phase(WAITING_FOR_ADMINISTRATOR, "The randomizer's folder needs administrator rights to be updated: the system asks you for them now.");
	String[3] arguments = { "--install-only", "--pretend-version", options.pretend_version };
	usz argument_count = options.pretend_version.len > 0 ? 3 : 1;
	// (Zig's "Out of memory." when the list or the result couldn't be allocated: C3's allocators stop the program)
	ElevatedRunResult result = system.run_with_administrator_rights(allocator, launcher_path, arguments[:argument_count]);
	switch (result.outcome)
	{
		case FINISHED:
			if (result.exit_code == InstallOnlyExitCode.INSTALLED.exit_code)
			{
				status.phase(INSTALLED, "Version %s installed.", release.version);
				return { .install_only_exit_code = INSTALLED };
			}
			if (result.exit_code == InstallOnlyExitCode.NOTHING_NEWER.exit_code) return { .install_only_exit_code = NOTHING_NEWER };
			status.phase(PROBLEM, "The update with administrator rights didn't finish (cancelled, or it failed). Nothing was changed.%s",
				fallback_note(options));
		case DECLINED:
			status.phase(PROBLEM, "No administrator rights: the update wasn't installed.%s", fallback_note(options));
		case UNAVAILABLE:
			DString explanation = result.explanation;
			defer explanation.free();
			status.phase(PROBLEM, "%s", explanation.str_view());
	}
	return { .install_only_exit_code = FAILED, .needs_attention = true };
}

<*
 `--simulate`: the steps of an update from this version to a made-up next one, slowly enough to watch, with a
 made-up download of 4.8 MB. Nothing is downloaded, written or started.
*>
fn UpdateOutcome simulate_update(StatusReporter status, LaunchOptions options, LauncherSystem system) @local => @pool()
{
	String installed_version = options.installed_version();
	SemanticVersion parsed = updater::parse_semantic_version(installed_version) ?? (SemanticVersion){};
	// (Zig wrote into 64 bytes, "next" when it didn't fit: three 64-bit numbers always fit. A patch number of
	// 2^64 - 1 wraps to 0 here, where Zig's Debug build stopped.)
	String next_version = string::tformat("%d.%d.%d", parsed.major, parsed.minor, parsed.patch + 1);

	status.phase(CHECKING, "Simulation (nothing is downloaded or changed). Checking for a newer version...");
	system.pause_milliseconds(1500);
	status.phase(CHECKING, "Version %s is out (you have %s).", next_version, installed_version);
	system.pause_milliseconds(1200);

	ulong total = 4_925_481;
	String system_name = updater::release_system_name();
	status.phase(DOWNLOADING, "downloading Goggles-of-Truth-%s-%s.zip (%d KB)...", next_version,
		system_name.len > 0 ? system_name : "system", total / 1024);
	ulong steps = 120;
	for (ulong step = 1; step <= steps; step++)
	{
		system.pause_milliseconds(45);
		status.report_download(status.context, total * step / steps, total);
	}
	status.phase(UNPACKING, "unpacking...");
	system.pause_milliseconds(1500);
	status.phase(INSTALLING, "installing...");
	system.pause_milliseconds(1500);
	status.phase(INSTALLED, "Version %s installed (simulated: your files weren't changed).", next_version);
	system.pause_milliseconds(1500);
	return { .install_only_exit_code = INSTALLED };
}

// ---------------------------------------------------------------------------------------------------------------------
// Step 4
// ---------------------------------------------------------------------------------------------------------------------

<* Step 4: starts the randomizer window. True when it was started. *>
fn bool start_window(Allocator allocator, StatusReporter status, String app_folder)
{
	return start_window_using(allocator, status, app_folder, &updater::window_start_command, &start_program_in_folder);
}

<*
 `start_window` with the command made by `make_command` (updater::window_start_command; its list is freed with
 updater::free_window_start_command) and started by `starter` (tests: fakes).
*>
fn bool start_window_using(Allocator allocator, StatusReporter status, String app_folder, WindowCommandMaker make_command,
	ProgramStarter starter)
{
	String[] command = make_command(allocator, app_folder);
	defer updater::free_window_start_command(allocator, command);
	if (command.len == 0)
	{
		status.phase(FINISHED, "This download of the randomizer is the command-line tool only (goggles_cli): run it from a terminal.");
		return false;
	}
	String window_path = command[^1];
	if (!updater::path_is_there(window_path))
	{
		status.phase(PROBLEM, "The randomizer isn't next to the launcher (%s is missing). Download it again from %s",
			window_path, updater::RELEASES_PAGE);
		return false;
	}
	status.phase(STARTING, "Starting the randomizer...");
	// macOS' `open` returns once the app is open; the window itself keeps running after the launcher closes
	String failure_name = starter(command, app_folder, updater::WINDOW_START_COMMAND_WAITS);
	if (failure_name.len > 0)
	{
		status.phase(PROBLEM, "The randomizer couldn't be started (%s).", failure_name);
		return false;
	}
	return true;
}
