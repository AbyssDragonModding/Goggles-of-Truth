// goggles_launcher on every release with the window: a small splash screen (src/ui/launcher_splash.xml) that shows
// the launcher's steps (src/launcher_flow.c3) while it checks for a newer version, downloads it with a progress bar
// and installs it, then opens the randomizer and closes. The command-line only releases use src/launcher.c3 (the
// console) instead; the build picks one of the two (project.json: `launcher` / `launcher-release` are this one,
// `launcher-console` / `launcher-console-release` the console one).
// Translated from Zig src/launcher_window.zig (release 0.8.9).
//
// ELM architecture (AGENTS.md section 4):
//   Model    `SplashModel` (src/launcher_splash_model.c3): what the splash screen shows, nothing else
//   Message  `SplashMessage` (same file): what the flow reports from its worker thread (a phase, bytes, the end)
//   Update   `update_splash` (same file): a pure function from a model and a message to the next model
//   View     `view_splash` (here): puts a model into the XML's widgets
// The flow runs on a worker thread (it waits on the network); its messages go through `SplashMailbox`, which a
// timer on the UI thread drains (Raven belongs to the thread that started it).
//
// Without Raven (no Vulkan driver), the flow runs without a splash screen and the randomizer starts as usual.
//
// The program is the GOGGLES_SPLASH_LAUNCHER feature's `main` (at the end of the file), which the randomizer's own
// program and the tests never have. Everything else here works without a window, so the tests run it.
module goggles::launcher_window;
import raven;
import goggles::launcher_flow, goggles::launcher_splash_model, goggles::launcher, goggles::version;
import goggles::ui::themes, goggles::ui::wallpaper, goggles::formats::toml, goggles::core::fs;
import goggles::platform::updater;
import std::collections::list, std::core::string, std::thread, std::io;

<* The splash screen's content: Raven's XML layout (the window itself is made in `open_splash_window`). *>
const char[] SPLASH_XML @local = $embed("ui/launcher_splash.xml");
<* The splash screen's size. *>
const uint SPLASH_WIDTH = 480;
const uint SPLASH_HEIGHT = 230;
const char[] APP_ICON_PNG @local = $embed("ui/GogglesRandoAppIcon.png");

<* Zig's FixedString(64) of "version {s}": what the version label can hold. *>
const usz VERSION_LABEL_CAPACITY = 64;

// ------------------------------------------------------------------------------------------------------ the view

<* The widgets of src/ui/launcher_splash.xml. *>
struct SplashWidgets
{
	Label status;
	Label detail;
	Label version_label;
	ProgressBar progress;
}

<* The named widget of `root` when it is of `kind` (Zig: `root.find(name) orelse null).as(T)`). *>
fn Widget? find_widget_of_kind(Widget root, ZString name, WidgetType kind) @local
{
	Widget found = root.find(name);
	if (!found.is_valid() || found.get_type() != kind) return NOT_FOUND~;
	return found;
}

<* The splash screen's widgets in `root`; NOT_FOUND when one is missing or isn't what it should be. *>
fn SplashWidgets? find_splash_widgets(Widget root)
{
	return {
		.status = (Label)find_widget_of_kind(root, "splash_status", WidgetType.LABEL)!,
		.detail = (Label)find_widget_of_kind(root, "splash_detail", WidgetType.LABEL)!,
		.version_label = (Label)find_widget_of_kind(root, "splash_version", WidgetType.LABEL)!,
		.progress = (ProgressBar)find_widget_of_kind(root, "splash_progress", WidgetType.PROGRESSBAR)!,
	};
}

<*
 The text a label shows for one of the model's lines. Zig gave Raven `line.cStr() catch ""`: a FixedString that is
 full (its `capacity` bytes, no room left for the zero) shows nothing.
*>
fn String label_text(String line, usz capacity)
{
	return line.len >= capacity ? "" : line;
}

<* The version label: "version 0.8.9", or nothing when it doesn't fit Zig's 64-byte FixedString (with its zero). *>
fn String version_label_text(alloc::Allocator allocator, String installed_version)
{
	return label_text(string::format(allocator, "version %s", installed_version), VERSION_LABEL_CAPACITY);
}

<* The view: puts `model` into the widgets. *>
fn void view_splash(SplashModel* model, SplashWidgets widgets) => @pool()
{
	widgets.status.set_text(label_text(model.status_line.str_view(), launcher_splash_model::SPLASH_TEXT_CAPACITY).zstr_tcopy());
	widgets.detail.set_text(label_text(model.detail_line.str_view(), launcher_splash_model::SPLASH_TEXT_CAPACITY).zstr_tcopy());
	widgets.progress.set_value(model.progress);
}

// -------------------------------------------------------------------------------------------------- the mailbox

<* The worker's messages on their way to the UI thread. *>
struct SplashMailbox
{
	Mutex lock;
	List{SplashMessage} messages;
}

<*
 Ready to post to. Zig's std.Io.Mutex needs no setup; a system mutex can only fail to be made when the system is out
 of resources.
*>
fn void? SplashMailbox.init(&self, alloc::Allocator allocator)
{
	self.lock.init()!;
	self.messages.init(allocator);
}

fn void SplashMailbox.free(&self)
{
	self.messages.free();
	self.lock.destroy();
}

fn void SplashMailbox.post(&self, SplashMessage message)
{
	self.lock.lock();
	defer self.lock.unlock();
	// a download's bytes: only the newest count matters, so it replaces the one still waiting
	if (message.kind == DOWNLOAD_ADVANCED && self.messages.len() > 0)
	{
		SplashMessage* last = self.messages.get_ref(self.messages.len() - 1);
		if (last.kind == DOWNLOAD_ADVANCED)
		{
			*last = message;
			return;
		}
	}
	// (Zig dropped a message it had no memory for; C3's allocators stop the program instead)
	self.messages.push(message);
}

<* Moves every waiting message to the end of `out`. *>
fn void SplashMailbox.take_all(&self, List{SplashMessage}* out)
{
	self.lock.lock();
	defer self.lock.unlock();
	out.push_all(self.messages.array_view());
	self.messages.clear();
}

<* The flow's status lines and download bytes, posted as messages. *>
fn StatusReporter SplashMailbox.reporter(&self)
{
	return { .context = self, .report_phase = &post_phase, .report_download = &post_download };
}

fn void post_phase(void* context, Phase phase, String line) @local
{
	SplashMailbox* self = context;
	// phase_changed copies the line (it only lives for this call)
	self.post(launcher_splash_model::phase_changed(phase, line));
}

fn void post_download(void* context, ulong received, ulong total) @local
{
	SplashMailbox* self = context;
	self.post(launcher_splash_model::download_advanced(received, total));
}

// ------------------------------------------------------------------------------------------------- the program

<* What the worker thread needs. *>
struct FlowJob
{
	alloc::Allocator allocator;
	LaunchOptions options;
	String launcher_path;
	String app_folder;
	// the system calls of the update and of starting the window (tests: fakes)
	LauncherSystem system;
	WindowCommandMaker make_window_command;
}

<* The job with the real system calls (Zig's FlowJob). *>
fn FlowJob real_flow_job(alloc::Allocator allocator, LaunchOptions options, String launcher_path, String app_folder)
{
	return {
		.allocator = allocator,
		.options = options,
		.launcher_path = launcher_path,
		.app_folder = app_folder,
		.system = launcher_flow::real_launcher_system(),
		.make_window_command = &updater::window_start_command,
	};
}

<* Runs on the worker thread: the whole flow, then the end message. *>
fn void run_flow_on_worker(FlowJob* job, SplashMailbox* mailbox)
{
	StatusReporter status = mailbox.reporter();
	UpdateOutcome outcome = launcher_flow::run_update_using(job.allocator, status, job.options, job.launcher_path,
		job.app_folder, job.system);
	if (job.options.install_only)
	{
		mailbox.post(launcher_splash_model::flow_finished(outcome.install_only_exit_code.exit_code, outcome.needs_attention));
		return;
	}
	bool started = true;
	if (job.options.starts_window())
	{
		started = launcher_flow::start_window_using(job.allocator, status, job.app_folder, job.make_window_command,
			job.system.start_program);
	}
	else if (job.options.simulate)
	{
		status.phase(FINISHED, "Simulation done: the randomizer would open now.");
	}
	mailbox.post(launcher_splash_model::flow_finished(started ? 0 : 1, outcome.needs_attention || !started));
}

<* The model after `messages`, from the first one (Zig: the fold in main when there is no splash screen). *>
fn SplashModel model_after(SplashMessage[] messages)
{
	SplashModel model = launcher_splash_model::initial_splash_model();
	foreach (message : messages) model = launcher_splash_model::update_splash(model, message);
	return model;
}

<* The UI thread's state: the model, the widgets, the mailbox. *>
struct SplashProgram
{
	SplashModel model;
	SplashWidgets widgets;
	SplashMailbox* mailbox;
	List{SplashMessage} pending;
	bool close_timer_started;
}

fn void SplashProgram.init(&self, SplashWidgets widgets, SplashMailbox* mailbox, alloc::Allocator allocator)
{
	*self = { .model = launcher_splash_model::initial_splash_model(), .widgets = widgets, .mailbox = mailbox };
	self.pending.init(allocator);
}

fn void SplashProgram.free(&self)
{
	self.pending.free();
}

<* The update half of a tick: every waiting message through `update_splash`. False when nothing was waiting. *>
fn bool SplashProgram.apply_waiting_messages(&self)
{
	self.mailbox.take_all(&self.pending);
	if (self.pending.len() == 0) return false;
	foreach (message : self.pending) self.model = launcher_splash_model::update_splash(self.model, message);
	self.pending.clear();
	return true;
}

<* True once, when the flow has finished: the close timer starts then. *>
fn bool SplashProgram.close_timer_is_due(&self)
{
	if (!self.model.finished || self.close_timer_started) return false;
	self.close_timer_started = true;
	return true;
}

<* The timer on the UI thread: the waiting messages, then the view, then the close timer once the flow is done. *>
fn void on_splash_tick(Id timer, void* context) @local
{
	SplashProgram* self = context;
	if (!self.apply_waiting_messages()) return;
	view_splash(&self.model, self.widgets);
	if (self.close_timer_is_due()) raven::timer_create(self.model.close_after_seconds, false, &on_splash_close, self);
}

fn void on_splash_close(Id timer, void* context) @local
{
	SplashProgram* self = context;
	raven::quit(self.model.exit_code);
}

fn int run_flow_thread(void* context) @local
{
	WorkerStart* start = context;
	// why: C3 makes scratch memory (tmem) only on the main thread, and the flow and the updater use it
	@pool_init(mem, 64 * 1024)
	{
		run_flow_on_worker(start.job, start.mailbox);
	};
	return 0;
}

struct WorkerStart @local
{
	FlowJob* job;
	SplashMailbox* mailbox;
}

<*
 The splash launcher (Zig: main): `all_arguments` with the program's own name first. Returns the exit code: 2 for a
 wrong option, 1 when the launcher can't find itself, else the flow's.
*>
fn char run_splash_launcher(String[] all_arguments)
{
	LaunchOptions? options = launcher_flow::parse_launch_options(all_arguments.len > 1 ? all_arguments[1..] : {});
	if (catch options) return 2;
	String? launcher_path = launcher::own_executable_path(mem);
	if (catch launcher_path) return 1;
	defer launcher_path.free(mem);
	// Zig: std.fs.path.dirname(launcher_path) orelse "."
	String app_folder = fs::dirname(launcher_path);
	if (app_folder.len == 0) app_folder = ".";
	FlowJob job = real_flow_job(mem, options, launcher_path, app_folder);
	SplashMailbox mailbox;
	if (catch mailbox.init(mem)) return 1;
	defer mailbox.free();

	// no splash screen without Raven (no Vulkan driver): the same flow, quietly
	themes::Theme theme = themes::THEMES[saved_theme_index(app_folder)];
	SplashWindow? splash = open_splash_window(options, theme);
	if (catch splash)
	{
		run_flow_on_worker(&job, &mailbox);
		return model_after(mailbox.messages.array_view()).exit_code;
	}
	defer raven::shutdown();
	defer if (splash.wallpaper_texture.is_valid()) splash.wallpaper_texture.destroy();

	SplashProgram program;
	program.init(splash.widgets, &mailbox, mem);
	defer program.free();
	view_splash(&program.model, program.widgets);
	splash.window.show();

	WorkerStart start = { .job = &job, .mailbox = &mailbox };
	Thread worker;
	if (catch worker.create(&run_flow_thread, &start))
	{
		// no thread: run it here (the splash screen stays on its first line meanwhile)
		run_flow_on_worker(&job, &mailbox);
		on_splash_tick(raven::INVALID_ID, &program);
		return program.model.exit_code;
	}
	raven::timer_create(0.03, true, &on_splash_tick, &program);
	while (raven::wait_frame(-1.0)) {}
	// why: the worker's own result is always 0; its outcome is in the mailbox
	(void)worker.join();
	return program.model.exit_code;
}

// ------------------------------------------------------------------------------------------------- the theme

<* settings/usersettings' FILE_NAME (that module is part of the engine; Zig's launcher didn't link it either). *>
const String USER_SETTINGS_FILE_NAME = "user_settings.toml";
<* The largest user_settings.toml read is one byte less (Zig: `.limited(4 * 1024 * 1024)`). *>
const usz USER_SETTINGS_SIZE_LIMIT @local = 4 * 1024 * 1024;

<*
 The theme chosen in the window (General Settings, saved as [app] theme in user_settings.toml next to the programs),
 so the splash screen looks like the window it opens. The default theme (index 0) when there's no file yet, or it
 names no known theme; the window reports a bad file itself when it opens.
*>
fn usz saved_theme_index(String app_folder) => @pool()
{
	String path = fs::join(tmem, app_folder, USER_SETTINGS_FILE_NAME);
	char[]? text = fs::read_all(tmem, path);
	if (catch text) return 0;
	// Zig's readFileAlloc limit: a file that reaches it is an error too
	if (text.len >= USER_SETTINGS_SIZE_LIMIT) return 0;
	return theme_index_from_settings_text((String)text);
}

<* The theme index `text` (user_settings.toml's contents) names, else 0. *>
fn usz theme_index_from_settings_text(String text) => @pool()
{
	toml::Document? document = toml::parse(tmem, text);
	if (catch document) return 0;
	toml::Table*? app_table = document.table("app");
	if (catch app_table) return 0;
	toml::Value? value = app_table.get("theme");
	if (catch value) return 0;
	if (value.kind != STRING) return 0;
	usz? index = themes::index_of_theme(value.string);
	if (catch index) return 0;
	return index;
}

// ------------------------------------------------------------------------------------------------- the window

struct SplashWindow
{
	Window window;
	SplashWidgets widgets;
	// INVALID_ID: none (Raven's own looks bring their own background)
	Texture wallpaper_texture;
}

<*
 Starts Raven and opens the splash screen; a fault when Raven can't start or the layout is broken (the flow then runs
 without it).
*>
fn SplashWindow? open_splash_window(LaunchOptions options, themes::Theme theme) => @pool()
{
	raven::init(Backend.VULKAN)!;
	// the night sky behind the cards belongs to the randomizer's own theme; Raven's looks bring their own background
	Texture wallpaper_texture = (Texture)raven::INVALID_ID;
	if (theme.is_randomizer_theme)
	{
		char[] png = wallpaper::png(tmem, SPLASH_WIDTH, SPLASH_HEIGHT);
		if (try texture = raven::texture_create((ZString)png.ptr, png.len)) wallpaper_texture = texture;
	}
	themes::apply_theme(theme, wallpaper_texture);
	// the content comes from the XML; the window is made here, as a splash screen (see the XML's comment)
	Widget? root = raven::widget_create_from_xml((ZString)SPLASH_XML.ptr, SPLASH_XML.len);
	if (catch failure = root)
	{
		raven::shutdown();
		return failure~;
	}
	Window window = raven::window_create(version::RANDOMIZER_NAME.zstr_tcopy(), SPLASH_WIDTH, SPLASH_HEIGHT,
		WindowFlags.SPLASH_SCREEN);
	window.set_content(root);
	SplashWidgets? widgets = find_splash_widgets(root);
	if (catch failure = widgets)
	{
		raven::shutdown();
		return failure~;
	}
	CInt icon_width;
	CInt icon_height;
	char* icon_pixels = raven::image_decode((void*)APP_ICON_PNG.ptr, APP_ICON_PNG.len, &icon_width, &icon_height);
	if (icon_pixels)
	{
		window.set_icon(icon_pixels, icon_width, icon_height);
		raven::pixels_free(icon_pixels);
	}
	widgets.version_label.set_text(version_label_text(tmem, options.installed_version()).zstr_tcopy());
	return { .window = window, .widgets = widgets, .wallpaper_texture = wallpaper_texture };
}

// ----------------------------------------------------------------------------------------------------- main

// Only in the splash launcher's own program (`c3c build launcher`, feature GOGGLES_SPLASH_LAUNCHER).
module goggles::launcher_window @feat(GOGGLES_SPLASH_LAUNCHER);
import goggles::platform::env;

<*
 On Windows a GUI program (WinMain: no console window), as Zig's splash launcher (build.zig: subsystem windows).
 C3's WinMain makes `arguments` from WinMain's command line, which has no program name: CommandLineToArgvW then takes
 the first option for it, and it is lost. So on Windows the whole command line is read again here (as WTF-8, as Zig).
*>
fn int main(String[] arguments) @winmain => @pool()
{
	$if env::WIN32:
		CInt count;
		Char16** wide_arguments = win32_command_line_to_argv_w(win32_get_command_line_w(), &count);
		if (!wide_arguments) return 1;
		defer win32_local_free(wide_arguments);
		String[] all_arguments = mem::temp_array(String, count);
		foreach (index, &argument : all_arguments)
		{
			Char16* wide = wide_arguments[index];
			usz length = 0;
			while (wide[length] != 0) length++;
			// (wtf16_to_wtf8 gives a DString's view: copied into scratch memory)
			*argument = env::wtf16_to_wtf8(tmem, wide[:length]).copy(tmem);
		}
		return run_splash_launcher(all_arguments);
	$else
		return run_splash_launcher(arguments);
	$endif
}

extern fn Char16* win32_get_command_line_w() @cname("GetCommandLineW") @local @feat(WIN32);
extern fn Char16** win32_command_line_to_argv_w(Char16* command_line, CInt* count) @cname("CommandLineToArgvW") @local @feat(WIN32);
extern fn void* win32_local_free(void* memory) @cname("LocalFree") @local @feat(WIN32);
