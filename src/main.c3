// Goggles of Truth Randomizer (an OoT remake randomizer mod): the window. Translated from Zig src/main.zig (release
// 0.8.9).
//
// Opens the generator window (src/ui/app.c3). If the window can't open (no Vulkan driver, a broken layout), the
// reason is shown in a message box and added to the error log, logs/goggles_error_log.txt next to the program
// (core/error_log), where the window writes every error it shows. A crash writes a report to crash_logs next to the
// program (core/crashlog) and says so in a message box.
//
// The debug and release targets build this file; the launchers, goggles_cli and the overlay library leave it out
// (project.json), so its `main` needs no feature of its own.
module goggles;
import raven;
import goggles::ui::app;
import goggles::core::crashlog, goggles::core::error_context, goggles::core::error_log, goggles::core::fs;
import goggles::platform::env, goggles::platform::executable, goggles::platform::host;
import std::io, std::core::string;

<*
 On Windows a GUI program (WinMain: no console window), as Zig's subsystem windows. Zig's main reads no options, so
 the option WinMain's `arguments` lose (launcher_window.c3 says why) doesn't matter here.
*>
fn int main(String[] arguments) @winmain
{
	EnvironmentVariables variables = env::process_environment_variables(mem);
	defer variables.free();
	String exe_dir = executable::own_folder_or_current(mem);
	defer exe_dir.free(mem);
	String app_dir = bundle_folder(exe_dir);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = app_dir };
	crashlog::install(app_dir, "window", &show_crash_report);

	if (catch failure = app::run(mem, &environment))
	{
		@pool()
		{
			String reason = app::failure_message();
			if (reason.len == 0) reason = zig_error_name(tmem, failure);
			report_failure(tmem, &environment, error_context::make(failure, "Window start").with_detail(reason));
		};
		return 1;
	}
	return 0;
}

<* Zig's @errorName for a fault the window's start gave without a reason. *>
fn String zig_error_name(alloc::Allocator allocator, fault failure) @local
{
	DString name;
	name.init(allocator);
	error_log::append_zig_error_name(&name, failure);
	return name.str_view();
}

<*
 The folder the program keeps its files in (user_settings.toml, save_backups, logs): the folder of the program,
 except on macOS when it runs from "Goggles of Truth Randomizer.app/Contents/MacOS". Files written inside an .app
 would break its code signature and be lost when the .app is replaced by a new version, so they go next to the .app
 instead, the same place they have next to the program on Windows and Linux.
*>
fn String bundle_folder(String exe_dir) => bundle_folder_for(fs::NATIVE_PATH_STYLE, exe_dir, host::RUNS_FROM_APP_BUNDLE);

<* `bundle_folder` for paths of `style`, on a system where programs `runs_from_app_bundle` or not (tests). *>
fn String bundle_folder_for(PathStyle style, String exe_dir, bool runs_from_app_bundle)
{
	if (!runs_from_app_bundle) return exe_dir;
	// .../X.app/Contents
	String contents = fs::dirname_for(style, exe_dir);
	if (contents.len == 0) return exe_dir;
	// .../X.app
	String bundle = fs::dirname_for(style, contents);
	if (bundle.len == 0) return exe_dir;
	bool is_bundle = fs::basename_for(style, exe_dir) == "MacOS" && fs::basename_for(style, contents) == "Contents"
		&& bundle.ends_with(".app");
	if (!is_bundle) return exe_dir;
	String folder = fs::dirname_for(style, bundle);
	return folder.len > 0 ? folder : exe_dir;
}

<* The message box's text when the window couldn't open: the reason, and where the details went. *>
fn String failure_text(alloc::Allocator allocator, String detail, bool log_written, String log_path)
{
	String saved_note = log_written ? "The details were saved to:" : "The details couldn't be saved to the error log:";
	return string::format(allocator, "The randomizer couldn't open:\n%s\n\n%s\n%s", detail, saved_note, log_path);
}

<*
 Adds the reason to the error log and shows it (a message box, and stderr). Raven may not have started, so this is
 the system's message box, not the window's error box.
*>
fn void report_failure(alloc::Allocator allocator, ProgramEnvironment* environment, ErrorContext context) @local
{
	bool written = error_log::append_entry(allocator, environment.app_dir, context);
	String log_path = error_log::log_file_path(allocator, environment.app_dir);
	String text = failure_text(allocator, context.detail, written, log_path);
	(void)io::eprintfn("%s", text);
	// Raven may not have started (no Vulkan): its message box needs no window
	raven::message_box(raven::INVALID_ID, "Goggles of Truth Randomizer", text.zstr_copy(allocator), MessageButtons.OK);
}

const String CRASH_TEXT_FORMAT = "The randomizer crashed and has to close.\n\nA crash report was saved to:\n%s\n\nPlease attach it to your bug report.";

<* Tells the player where the crash report went (core/crashlog; runs while crashing, so only a fixed buffer). *>
fn void show_crash_report(String report_path) @local
{
	char[4096 + 256] buffer;
	// (one byte kept for the terminating zero Raven needs)
	char[]? text = io::bprintf(buffer[:buffer.len - 1], CRASH_TEXT_FORMAT, report_path);
	if (catch text) return;
	buffer[text.len] = 0;
	(void)io::eprintfn("%s", (String)text);
	raven::message_box(raven::INVALID_ID, "Goggles of Truth Randomizer", (ZString)&buffer, MessageButtons.OK);
}
