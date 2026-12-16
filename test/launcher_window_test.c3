// Tests for goggles::launcher_window (src/launcher_window.c3), the splash launcher. Zig's launcher_window.zig has no
// tests of its own; these check everything that works without a window against what the Zig reference's own code did
// (test/launcher_window_zig_values.c3): the theme read from user_settings.toml, the version label, what the labels
// show of the model's lines, the mailbox, and the messages the worker posts for a whole flow (with fake system calls:
// nothing here reaches the network, replaces a program, starts the window or opens Raven).
module goggles::tests::launcher_window;
import goggles::launcher_window, goggles::launcher_flow, goggles::launcher_splash_model;
import goggles::tests::launcher_window_zig_values, goggles::tests::zig_release_text;
import goggles::platform::updater, goggles::platform::elevation, goggles::ui::themes, goggles::core::fs;
import std::io, std::io::path, std::time, std::core::string, std::collections::list;

// ------------------------------------------------------------------------------------------------- the transcripts

<* Zig's @tagName of a phase. *>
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

<* A message as the harness printed it. *>
fn void print_message(DString* out, SplashMessage message) @local
{
	switch (message.kind)
	{
		case PHASE_CHANGED: out.appendf("phase %s %s\n", phase_tag(message.phase), message.line.str_view());
		case DOWNLOAD_ADVANCED: out.appendf("download %d/%d\n", message.received, message.total);
		case FLOW_FINISHED: out.appendf("finished %d %s\n", message.exit_code, message.needs_attention);
	}
}

<* `zig_expected` is the Zig reference's text: compared with this release's numbers in it (zig_release_text). *>
fn void assert_same(String name, String zig_expected, String got) @local
{
	String expected = zig_release_text::for_this_release(zig_expected);
	if (expected == got) return;
	io::eprintfn("--- %s, Zig:\n%s--- C3:\n%s", name, expected, got);
	unreachable("%s differs from Zig", name);
}

// ----------------------------------------------------------------------------------------------------- the theme

fn void the_theme_comes_from_user_settings_as_in_zig() @test
{
	foreach (zig_case : launcher_window_zig_values::THEME_CASES)
	{
		usz index = launcher_window::theme_index_from_settings_text(zig_case.text);
		// Zig's theme 0 was the Goggles of Truth theme, the default, deprecated since 0.9.0: Raven Dark (Zig's 1) is
		// the default and the first theme now, so every other theme is one place earlier
		usz expected = zig_case.index == 0 ? 0 : zig_case.index - 1;
		if (index != expected) unreachable("theme of %s: Zig %d (now %d), C3 %d", zig_case.text, zig_case.index, expected, index);
	}
}

fn void a_saved_theme_is_read_from_the_programs_folder() @test => @pool()
{
	String folder = fs::join(tmem, string::tformat("%s", path::temp_directory(tmem)!!),
		string::tformat("goggles_launcher_window_test_%d", time::now()));
	fs::make_path(folder)!!;
	defer (void)fs::delete_tree(folder);
	// no file yet: the default theme
	assert(launcher_window::saved_theme_index(folder) == 0);
	String settings_path = fs::join(tmem, folder, launcher_window::USER_SETTINGS_FILE_NAME);
	fs::write_all(settings_path, "[app]\ntheme = \"gnome_light\"\n")!!;
	assert(launcher_window::saved_theme_index(folder) == themes::index_of_theme("gnome_light")!!);
	assert(themes::THEMES[launcher_window::saved_theme_index(folder)].value == "gnome_light");
}

// ------------------------------------------------------------------------------------------------------ the view

fn void the_version_label_is_zigs() @test => @pool()
{
	foreach (zig_case : launcher_window_zig_values::VERSION_LABEL_CASES)
	{
		assert_same(zig_case.installed, zig_case.label, launcher_window::version_label_text(tmem, zig_case.installed));
	}
}

fn void the_labels_show_what_zigs_did() @test
{
	// the harness wrote two rows for each line: its PROBLEM model, then its CHECKING model
	foreach (index, zig_case : launcher_window_zig_values::LABEL_CASES)
	{
		Phase phase = index % 2 == 0 ? PROBLEM : CHECKING;
		SplashModel model = launcher_splash_model::update_splash(launcher_splash_model::initial_splash_model(),
			launcher_splash_model::phase_changed(phase, zig_case.line));
		assert_same("status", zig_case.status,
			launcher_window::label_text(model.status_line.str_view(), launcher_splash_model::SPLASH_TEXT_CAPACITY));
		assert_same("detail", zig_case.detail,
			launcher_window::label_text(model.detail_line.str_view(), launcher_splash_model::SPLASH_TEXT_CAPACITY));
	}
}

// --------------------------------------------------------------------------------------------------- the mailbox

<* The harness's mailbox script: P a phase, D a download (bytes = the step number), F the end, T take everything. *>
fn String run_mailbox_script(String script) @local
{
	DString taken_text = dstring::temp();
	SplashMailbox mailbox;
	mailbox.init(mem)!!;
	defer mailbox.free();
	List{SplashMessage} taken;
	taken.init(mem);
	defer taken.free();
	ulong counter = 0;
	foreach (operation : script)
	{
		counter++;
		switch (operation)
		{
			case 'P': mailbox.post(launcher_splash_model::phase_changed(CHECKING, "line"));
			case 'D': mailbox.post(launcher_splash_model::download_advanced(counter, 100));
			case 'F': mailbox.post(launcher_splash_model::flow_finished((char)counter, counter % 2 == 0));
			case 'T':
				mailbox.take_all(&taken);
				foreach (message : taken) print_message(&taken_text, message);
				taken.clear();
				taken_text.append("--\n");
			default: unreachable();
		}
	}
	return taken_text.str_view();
}

fn void the_mailbox_keeps_only_the_newest_download_as_zigs() @test => @pool()
{
	foreach (zig_case : launcher_window_zig_values::MAILBOX_CASES)
	{
		assert_same(zig_case.script, zig_case.taken, run_mailbox_script(zig_case.script));
	}
}

fn void the_program_applies_messages_and_starts_the_close_timer_once() @test
{
	SplashMailbox mailbox;
	mailbox.init(mem)!!;
	defer mailbox.free();
	SplashProgram program;
	program.init({}, &mailbox, mem);
	defer program.free();
	assert(program.model.status_line.str_view() == "Starting...");
	// nothing waiting: no view, no timer
	assert(!program.apply_waiting_messages());
	mailbox.post(launcher_splash_model::phase_changed(DOWNLOADING, "downloading x.zip (4 KB)..."));
	mailbox.post(launcher_splash_model::download_advanced(1024 * 1024, 2 * 1024 * 1024));
	assert(program.apply_waiting_messages());
	assert(program.model.phase == DOWNLOADING && program.model.progress == 0.5f);
	assert(program.model.detail_line.str_view() == "1.0 MB of 2.0 MB (50%)");
	assert(!program.close_timer_is_due());
	mailbox.post(launcher_splash_model::flow_finished(0, false));
	assert(program.apply_waiting_messages());
	assert(program.model.finished && program.model.exit_code == 0);
	assert(program.model.close_after_seconds == launcher_splash_model::CLOSE_DELAY_NORMAL_SECONDS);
	assert(program.close_timer_is_due());
	assert(!program.close_timer_is_due());
}

fn void every_widget_is_found_by_name() @test
{
	// the XML's names, which find_splash_widgets looks up (Raven itself isn't started by the tests)
	String xml = $embed("../src/ui/launcher_splash.xml");
	foreach (name : (String[]){ "Name=\"splash_status\"", "Name=\"splash_detail\"", "Name=\"splash_version\"",
		"Name=\"splash_progress\"" })
	{
		assert(xml.contains(name), "%s is missing from launcher_splash.xml", name);
	}
	assert(launcher_window::SPLASH_WIDTH == 480 && launcher_window::SPLASH_HEIGHT == 230);
}

// ------------------------------------------------------------------------------------------------------ the worker

WorkerFind fake_find_result @local;
WorkerInstall fake_install_result @local;
bool fake_missing_window @local;

fn bool fake_undo(String app_folder) @local => false;

fn void fake_leftovers(String app_folder) @local
{
}

fn Release? fake_find(Allocator allocator, String current_version) @local
{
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

<* The harness's fake install, line for line. *>
fn void? fake_install(Release release, String app_folder, UpdateLineReporter progress, void* context,
	DownloadProgress download_progress) @local
{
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

fn FolderWriteAccess fake_folder_access(String folder) @local => WRITABLE;

fn ElevatedRunResult fake_admin(Allocator allocator, String program, String[] arguments) @local
{
	unreachable("the folder is writable: no administrator prompt");
}

fn void no_pause(long milliseconds) @local
{
}

fn String no_program_start(String[] command, String working_folder, bool wait) @local
{
	unreachable("the window is missing or the release has none: nothing is started");
}

fn String[] fake_window_start_command(Allocator allocator, String app_folder) @local
{
	if (!fake_missing_window) return {};
	String[] command = alloc::alloc_array(allocator, String, 1);
	command[0] = "C:\\nowhere\\Goggles\\goggles_of_truth_rando.exe".copy(allocator);
	return command;
}

fn void every_flow_posts_zigs_messages() @test => @pool()
{
	foreach (zig_case : launcher_window_zig_values::WORKER_CASES)
	{
		fake_find_result = zig_case.find;
		fake_install_result = zig_case.install;
		fake_missing_window = zig_case.missing_window;
		FlowJob job = {
			.allocator = mem,
			.options = launcher_flow::parse_launch_options(zig_case.arguments)!!,
			.launcher_path = "L",
			.app_folder = "F",
			.system = {
				.find_release = &fake_find,
				.download_and_install = &fake_install,
				.folder_write_access = &fake_folder_access,
				.run_with_administrator_rights = &fake_admin,
				.undo_interrupted_install = &fake_undo,
				.remove_leftovers = &fake_leftovers,
				.pause_milliseconds = &no_pause,
				.start_program = &no_program_start,
				.is_debug_build = zig_case.debug,
			},
			.make_window_command = &fake_window_start_command,
		};
		SplashMailbox mailbox;
		mailbox.init(mem)!!;
		defer mailbox.free();
		launcher_window::run_flow_on_worker(&job, &mailbox);
		DString messages = dstring::temp();
		foreach (message : mailbox.messages) print_message(&messages, message);
		messages.appendf("exit %d\n", launcher_window::model_after(mailbox.messages.array_view()).exit_code);
		// the simulation names this system's ZIP (the harness ran on Windows x64)
		String expected = zig_case.messages;
		if (zig_case.name.starts_with("SIMULATE"))
		{
			expected = expected.treplace("windows-x64", updater::release_system_name());
		}
		assert_same(zig_case.name, expected, messages.str_view());
	}
}
