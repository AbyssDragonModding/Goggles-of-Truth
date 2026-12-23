<*
 CEF's process-wide side (chromium/runtime.rs, chromium/runtime/open_browsers.rs): finding and loading libcef,
 starting it, the helper processes, the message loop, and shutting it down. Also the `CefApp` and its process
 handlers, which define `window.ipc.postMessage` in each page.

 CEF runs on egui's thread with its external message pump: `do_message_loop_work` runs at the start of each egui pass
 (the `CefPlugin`), and each page asks egui for a pass at least every `CEF_MAX_PUMP_DELAY` (Rust does this on macOS
 only, and gives CEF a thread of its own elsewhere; this port's egui `Context` is single-threaded).
*>
module egui_webview @feat(!WASM);
import egui, std::io, std::core::string, std::collections::list, std::os::env, std::io::path, std::atomic, std::thread, std::time;
import std::math @norecurse;
import egui_webview::cef_capi;
import libc;

<* How long `cef_shutdown` waits for the browsers to close before it says so (Rust: `SLOW_SHUTDOWN`, 3 s). *>
const double CEF_SLOW_SHUTDOWN = 3.0;

<* Where CEF is in its start-up (Rust: `State`). *>
enum CefStateKind : char
{
	<* `run_cef_subprocess` didn't run yet (Rust: `Unchecked`). *>
	UNCHECKED,
	<* This is the app's process; CEF starts with the first page (Rust: `Ready`). *>
	READY,
	<* CEF runs (Rust: `Running`). *>
	RUNNING,
	<* CEF failed to start; every page fails with `failed` (Rust: `Failed`). *>
	FAILED,
	<* CEF shut down, and can't start again in this process (Rust: `ShutDown`). *>
	SHUT_DOWN,
}

<* CEF's state in this process (Rust: `STATE`). Only the thread of the `Runtime` touches it. *>
struct CefState
{
	CefStateKind kind;
	<* The options (`READY`; owned with `mem`). *>
	CefInitOptions options;
	bool has_options;
	<* Why CEF failed to start (`FAILED`). *>
	CefError failed;
	<* The temporary cache directory (`RUNNING`, with no `cache_dir`). *>
	bool has_temp_dir;
	TempCacheDir temp_dir;
	<* The folder that libcef was loaded from (owned with `mem`; Rust: `CEF_DIR`). *>
	String cef_dir;
	<* The pages that `on_schedule_message_pump_work` wakes (Rust: `PAGES`). *>
	List{CefPage*} pages;
	OpenBrowsers open_browsers;
	<* The CEF strings for `cef_initialize` and the main args (kept for the life of the process, as Rust leaks them). *>
	cef_capi::CefMainArgs main_args;
}

CefState g_cef;
<* Is CEF running, for the plugin's message pump (Rust: `RUNNING`)? *>
bool g_cef_running;
<* Is this the thread that `run_cef_subprocess` ran on, which runs CEF (Rust: the `ThreadId` in `State`)? *>
tlocal bool t_cef_thread;

<* Release the options that `run_cef_subprocess` stored. *>
fn void cef_free_options() @private
{
	if (!g_cef.has_options) return;
	g_cef.options.free(mem);
	g_cef.has_options = false;
}

// ---------------------------------------------------------------------------------------------------------------------
// The helper processes

<*
 Run this process as a CEF helper process if Chromium started it as one, else get ready to start CEF in this
 process (Rust: `egui_webview::run_cef_subprocess`). Call it first in `main`, before the app does anything else: CEF
 starts its helper processes (the renderer, the GPU process, ...) from the app's executable, so every such process
 enters `main` too. Returns `HELPER` with the exit code for a helper process (exit with it), or `APP` with the
 runtime. `runtime::with_cef_options` does this and exits for a helper.

 Only the first call checks; later ones return `APP`.
*>
fn CefProcess run_cef_subprocess(CefInitOptions options)
{
	if (g_cef.kind != UNCHECKED) return { .kind = APP, .runtime = runtime::start() };
	if (cef_is_helper())
	{
		int? exit_code = cef_run_helper(&options);
		if (catch err = exit_code)
		{
			io::eprintfn("egui_webview: a CEF helper process failed to start: %s", cef_error_to_string(err) ?? "unknown error");
			return { .kind = HELPER, .exit_code = 1 };
		}
		return { .kind = HELPER, .exit_code = exit_code };
	}
	g_cef.kind = READY;
	g_cef.options = options.copy(mem);
	g_cef.has_options = true;
	t_cef_thread = true;
	return { .kind = APP, .runtime = runtime::start() };
}

<* Run `run_cef_subprocess`, and exit the process if it is a helper (Rust: `chromium::init`). *>
fn Runtime cef_init(CefInitOptions options)
{
	CefProcess p = run_cef_subprocess(options);
	if (p.kind == HELPER) libc::exit(p.exit_code);
	return p.runtime;
}

<* Did Chromium start this process as a helper, with a `--type=` argument (Rust: `is_helper`)? *>
fn bool cef_is_helper()
{
	@pool()
	{
		foreach (arg : cef_command_line(tmem)) if (arg.starts_with("--type=")) return true;
	};
	return false;
}

<* The arguments of this process (C3 addition: Rust reads `std::env::args_os`). In `allocator`. *>
fn String[] cef_command_line(Allocator allocator)
{
	List{String} args;
	args.init(allocator);
	$switch:
		$case env::WIN32:
			Char16* line = cef_capi::get_command_line_w();
			usz n = 0;
			while (line[n]) n++;
			String text = string::from_utf16(tmem, line[:n]) ?? "";
			// Split like `CommandLineToArgvW`, which is enough to find `--type=`.
			DString arg;
			arg.init(tmem);
			bool quoted;
			bool has_arg;
			foreach (c : text)
			{
				if (c == '"')
				{
					quoted = !quoted;
					has_arg = true;
					continue;
				}
				if ((c == ' ' || c == '\t') && !quoted)
				{
					if (has_arg) args.push(arg.str_view().copy(allocator));
					arg.clear();
					has_arg = false;
					continue;
				}
				arg.append_char(c);
				has_arg = true;
			}
			if (has_arg) args.push(arg.str_view().copy(allocator));
		$case env::DARWIN:
			int argc = *cef_ns_get_argc();
			ZString* argv = *cef_ns_get_argv();
			for (int i = 0; i < argc; i++) args.push(argv[i].str_view().copy(allocator));
		$default:
			char[] all = cef_read_proc_file(tmem, "/proc/self/cmdline");
			usz start = 0;
			foreach (i, c : all)
			{
				if (c != 0) continue;
				args.push(((String)all[start:(usz)i - start]).copy(allocator));
				start = (usz)i + 1;
			}
	$endswitch
	return args.array_view();
}

extern fn int* cef_ns_get_argc() @cname("_NSGetArgc") @feat(DARWIN);
extern fn ZString** cef_ns_get_argv() @cname("_NSGetArgv") @feat(DARWIN);

<* The bytes of a file whose size isn't known up front, such as one in `/proc`. *>
fn char[] cef_read_proc_file(Allocator allocator, String name) @private
{
	File? f = file::open(name, "rb");
	if (catch f) return {};
	defer (void)f.close();
	List{char} bytes;
	bytes.init(allocator);
	char[4096] buffer;
	while (true)
	{
		usz? n = (usz)f.read(&buffer);
		if (catch n) break;
		if (n == 0) break;
		foreach (b : buffer[:n]) bytes.push(b);
	}
	return bytes.array_view();
}

<* CEF's `cef_main_args_t` of this process (Rust: `cef::args::Args`); built once, and kept. *>
fn cef_capi::CefMainArgs* cef_main_args() @private
{
	$switch:
		$case env::WIN32:
			g_cef.main_args.instance = cef_capi::get_module_handle_w(null);
		$case env::DARWIN:
			g_cef.main_args = { *cef_ns_get_argc(), *cef_ns_get_argv() };
		$default:
			if (!g_cef.main_args.argv)
			{
				String[] args = cef_command_line(mem);
				ZString* argv = alloc::new_array(mem, ZString, args.len + 1).ptr;
				foreach (i, a : args) argv[i] = a.zstr_copy(mem);
				g_cef.main_args = { (int)args.len, argv };
			}
	$endswitch
	return &g_cef.main_args;
}

<* Run CEF's helper process (Rust: `run_helper`). *>
fn int? cef_run_helper(CefInitOptions* options) @private
{
	cef_load_library(options)!;
	cef_capi::CefApp* app = cef_new_app(!options.cache_dir.len);
	int exit_code = cef_capi::g_lib.cef_execute_process(cef_main_args(), app, null);
	return math::max(exit_code, 0);
}

// ---------------------------------------------------------------------------------------------------------------------
// Loading and starting CEF

<*
 Find and load libcef, once per process (Rust: `load_library`). A CEF of another version is skipped; the next place
 is tried.
 @return? CEF_NOT_FOUND, CEF_LOAD_LIBRARY, CEF_CURRENT_EXE, CEF_NO_EXE_DIR
*>
fn String? cef_load_library(CefInitOptions* options) @private
{
	if (cef_capi::is_loaded()) return g_cef.cef_dir;
	String exe = cef_current_exe(mem)!;
	defer alloc::free(mem, exe.ptr);
	while (true)
	{
		String dir = cef_find(mem, options, exe)!;
		@pool()
		{
			if (catch err = cef_capi::load(cef_join_path(tmem, dir, cef_capi::LIBRARY_PATH)))
			{
				if (err == cef_capi::LOAD_VERSION)
				{
					io::eprintfn("egui_webview: skipping a CEF that this build can't use, in %s", dir);
					cef_reject(dir);
					alloc::free(mem, dir.ptr);
					continue;
				}
				alloc::free(mem, dir.ptr);
				return CEF_LOAD_LIBRARY~;
			}
		};
		g_cef.cef_dir = dir;
		return dir;
	}
}

<*
 Start CEF for the first page, on the thread of the `Runtime` (crate-private in Rust: `initialize`), and hold the
 engine. Adds the plugin that runs CEF's message loop to `ctx`.
 @return? NO_RUNTIME, CEF_NOT_INSTALLED, CEF_WRONG_THREAD, CEF_NO_RUNTIME_IN_MAIN, CEF_SHUT_DOWN, CEF_LOAD_LIBRARY, CEF_INITIALIZE, CEF_CACHE_DIR, CEF_TEMP_CACHE_DIR, CEF_CURRENT_EXE, CEF_NO_EXE_DIR, CEF_SANDBOX_NEEDS_FEATURE
*>
fn Engine? cef_initialize(Context* ctx)
{
	Engine engine = runtime::engine()!;
	if ((g_cef.kind == READY || g_cef.kind == RUNNING) && !t_cef_thread)
	{
		engine.release();
		return CEF_WRONG_THREAD~;
	}
	if (g_cef.kind == READY)
	{
		if (catch err = cef_start(&g_cef.options))
		{
			if (err == CEF_NOT_FOUND)
			{
				engine.release();
				return CEF_NOT_INSTALLED~;
			}
			g_cef.kind = FAILED;
			g_cef.failed = err;
		}
		else
		{
			g_cef.kind = RUNNING;
			g_cef_running = true;
		}
	}
	fault err;
	switch (g_cef.kind)
	{
		case RUNNING:
			ctx.add_plugin((CefPlugin){});
			return engine;
		case UNCHECKED:
		case READY: err = CEF_NO_RUNTIME_IN_MAIN;
		case FAILED: err = g_cef.failed;
		case SHUT_DOWN: err = CEF_SHUT_DOWN;
	}
	engine.release();
	return err~;
}

<*
 Load libcef and initialize CEF (Rust: `start`).
 @return? CEF_NOT_FOUND, CEF_LOAD_LIBRARY, CEF_INITIALIZE, CEF_CACHE_DIR, CEF_TEMP_CACHE_DIR, CEF_CURRENT_EXE, CEF_NO_EXE_DIR, CEF_SANDBOX_NEEDS_FEATURE
*>
fn void? cef_start(CefInitOptions* options) @private
{
	// The sandbox needs Rust's `cef-sandbox` feature, which isn't ported.
	if (options.sandbox) return CEF_SANDBOX_NEEDS_FEATURE~;
	String cef_dir = cef_load_library(options)!;
	@pool()
	{
		String exe = cef_current_exe(tmem)!;
		cef_capi::CefSettings settings = {
			.size = cef_capi::CefSettings::size,
			.windowless_rendering_enabled = 1,
			.multi_threaded_message_loop = 0,
			.external_message_pump = 1,
			.disable_signal_handlers = 1,
			.no_sandbox = 1,
			.log_severity = options.log_severity.to_cef(),
			.browser_subprocess_path = cef_capi::str(exe),
		};
		bool has_temp;
		TempCacheDir temp;
		if (options.cache_dir.len)
		{
			String dir = cef_absolute(tmem, options.cache_dir) ?? CEF_CACHE_DIR~!;
			settings.root_cache_path = cef_capi::str(dir);
			settings.cache_path = cef_capi::str(dir);
		}
		else
		{
			temp = temp_cache_dir::new()!;
			has_temp = true;
			settings.root_cache_path = cef_capi::str(temp.path);
		}
		$if env::DARWIN:
			settings.framework_dir_path = cef_capi::str(cef_join_path(tmem, cef_dir, "Chromium Embedded Framework.framework"));
		$else
			settings.resources_dir_path = cef_capi::str(cef_dir);
			settings.locales_dir_path = cef_capi::str(cef_join_path(tmem, cef_dir, "locales"));
		$endif
		cef_capi::CefApp* app = cef_new_app(!options.cache_dir.len);
		if (cef_capi::g_lib.cef_initialize(cef_main_args(), &settings, app, null) != 1)
		{
			io::eprintfn("egui_webview: CEF failed to initialize (exit code %d)", cef_capi::g_lib.cef_get_exit_code());
			if (has_temp) temp.free();
			return CEF_INITIALIZE~;
		}
		g_cef.has_temp_dir = has_temp;
		g_cef.temp_dir = temp;
	};
}

<*
 Whether CEF is installed on this machine (Rust: `egui_webview::cef_status`). Cheap enough to call each frame while
 the app shows that CEF is missing.
*>
fn CefInstallStatus cef_status()
{
	CefInitOptions defaults = cef_init_options::default_();
	CefInitOptions* options;
	switch (g_cef.kind)
	{
		case UNCHECKED: options = &defaults;
		case READY: options = &g_cef.options;
		default: return { .kind = INSTALLED };
	}
	if (try status = cef_install_status())
	{
		if (!status.is_installed()) return status;
	}
	@pool()
	{
		if (try exe = cef_current_exe(tmem))
		{
			if (@ok(cef_find(tmem, options, exe))) return { .kind = INSTALLED };
		}
	};
	return { .kind = NOT_INSTALLED };
}

<*
 Download and install CEF in the background, unless it is installed (Rust: `egui_webview::cef_install`). Needs the
 `Runtime` (made with `runtime::new` or `runtime::with_cef_options`); `cef_status` shows the progress. The download is
 `cef_download_size` bytes, so ask the user first.
*>
fn void cef_install(Context* ctx)
{
	if (cef_status().is_installed()) return;
	switch (g_cef.kind)
	{
		case UNCHECKED:
			cef_install_fail(ctx, CEF_INSTALL_NO_RUNTIME);
		case READY:
			if (g_cef.options.no_cef_dir)
			{
				cef_install_fail(ctx, CEF_INSTALL_NO_CEF_DIR);
				return;
			}
			@pool()
			{
				String dir = cef_options_dir(tmem, &g_cef.options) ?? "";
				if (!dir.len)
				{
					cef_install_fail(ctx, CEF_INSTALL_NO_CEF_DIR);
					return;
				}
				cef_install_into(ctx, dir, g_cef.options.download_url);
			};
		default:
	}
}

<*
 Can `cef_install` install CEF (Rust: `egui_webview::can_install_cef`)?
 @return? CEF_INSTALL_NO_RUNTIME, CEF_INSTALL_NO_CEF_DIR
*>
fn void? cef_can_install()
{
	switch (g_cef.kind)
	{
		case UNCHECKED: return CEF_INSTALL_NO_RUNTIME~;
		case READY: if (g_cef.options.no_cef_dir) return CEF_INSTALL_NO_CEF_DIR~;
		default:
	}
}

<*
 Shut CEF down, after closing its browsers (Rust: `chromium::shutdown`). Runs when the `Runtime` and every webview
 are gone; nothing happens on another thread or if CEF isn't running. CEF can't start again in this process.
*>
fn void cef_shutdown()
{
	if (!t_cef_thread) return;
	if (g_cef.kind != RUNNING)
	{
		if (g_cef.kind == READY)
		{
			// Back to the start, so the next `Runtime` reads its options again (C3 addition, for tests).
			cef_free_options();
			g_cef.kind = UNCHECKED;
			t_cef_thread = false;
		}
		return;
	}
	g_cef.kind = SHUT_DOWN;
	g_cef_running = false;
	Clock started = clock::now();
	g_cef.open_browsers.wait_until_closed(fn (user) {
		cef_capi::g_lib.cef_do_message_loop_work();
		thread::sleep_ns((NanoDuration)5_000_000);
	}, null, CEF_SLOW_SHUTDOWN);
	cef_capi::g_lib.cef_shutdown();
	if (g_cef.has_temp_dir) g_cef.temp_dir.free();
	g_cef.has_temp_dir = false;
	cef_free_options();
	g_cef.pages.free();
	// libcef stays loaded, but CEF can't start again in this process.
	if (g_cef.cef_dir.ptr) alloc::free(mem, g_cef.cef_dir.ptr);
	g_cef.cef_dir = {};
	double elapsed = started.mark().to_sec();
	if (elapsed >= CEF_SLOW_SHUTDOWN) io::eprintfn("egui_webview: CEF shutdown finished after %.1fs", elapsed);
}

<* Is CEF running in this process? *>
fn bool cef_is_running() => g_cef_running;

<* Keep `page` for `on_schedule_message_pump_work` (Rust: `register_page`). *>
fn void cef_register_page(CefPage* page)
{
	if (!g_cef.pages.allocator) g_cef.pages.init(mem);
	g_cef.pages.push(page);
}

<* Forget `page`. *>
fn void cef_unregister_page(CefPage* page)
{
	foreach (i, p : g_cef.pages)
	{
		if (p != page) continue;
		g_cef.pages.remove_at(i);
		return;
	}
}

<* Have every page's egui context run a pass after `delay` seconds, which pumps CEF's messages (Rust: `wake`). *>
fn void cef_wake(double delay) @private
{
	foreach (p : g_cef.pages) if (p.egui_ctx) p.egui_ctx.request_repaint_after(delay);
}

// ---------------------------------------------------------------------------------------------------------------------
// The message loop

<* Runs CEF's message loop at the start of each egui pass (Rust: `CefPlugin`). *>
struct CefPlugin (Plugin)
{
	char unused;
}

fn String CefPlugin.debug_name(&self) @dynamic => "egui_webview::cef";

fn void CefPlugin.on_begin_pass(&self, Ui* ui) @dynamic
{
	if (g_cef_running && t_cef_thread) cef_capi::g_lib.cef_do_message_loop_work();
}

<* Work for CEF's UI thread (Rust: `Job`). *>
alias CefJobFn = fn void(void* user);

struct CefJob @private
{
	CefJobFn job;
	void* user;
	bool done;
}

<*
 Run `job(user)` on CEF's UI thread: now if this is it, else posted to it (Rust: `on_ui_thread`). With the external
 message pump, egui's thread is CEF's UI thread.
 @return? CEF_POST_TASK
*>
fn void? cef_on_ui_thread(CefJobFn job, void* user = null)
{
	if (cef_capi::g_lib.cef_currently_on(cef_capi::TID_UI))
	{
		job(user);
		return;
	}
	CefJob* data = alloc::new(mem, CefJob, { job, user, false });
	cef_capi::CefTask* task = cef_capi::@new_obj(cef_capi::CefTask, mem, data, fn (void* d) => alloc::free(mem, d));
	task.execute = fn (cef_capi::CefTask* self) {
		CefJob* d = cef_capi::@user_of(self);
		if (d.done) return;
		d.done = true;
		d.job(d.user);
	};
	if (!cef_capi::g_lib.cef_post_task(cef_capi::TID_UI, task)) return CEF_POST_TASK~;
}

// ---------------------------------------------------------------------------------------------------------------------
// The app and its process handlers

<* Add `feature` to the command line's `--disable-features` (Rust: `disable_feature`). *>
fn void cef_disable_feature(cef_capi::CefCommandLine* command_line, String feature) @private
{
	@pool()
	{
		cef_capi::CefString name = cef_capi::str("disable-features");
		String features = cef_capi::take_userfree(command_line.get_switch_value(command_line, &name));
		String value = features.len ? string::tformat("%s,%s", features, feature) : feature;
		cef_capi::CefString v = cef_capi::str(value);
		command_line.append_switch_with_value(command_line, &name, &v);
	};
}

<* A new `cef_app_t` (Rust: `EguiApp`), holding one reference. *>
fn cef_capi::CefApp* cef_new_app(bool ephemeral_profile) @private
{
	cef_capi::CefApp* app = cef_capi::@new_obj(cef_capi::CefApp, mem, (void*)(usz)ephemeral_profile);
	app.on_before_command_line_processing = fn (cef_capi::CefApp* self, cef_capi::CefString* process_type, cef_capi::CefCommandLine* command_line) {
		if (!command_line) return;
		defer cef_capi::@release(command_line);
		// Only the browser process: its switches reach the other processes.
		if (process_type && process_type.length) return;
		@pool()
		{
			$if env::DARWIN:
				if (cef_capi::@user_of(self))
				{
					cef_capi::CefString s = cef_capi::str("use-mock-keychain");
					command_line.append_switch(command_line, &s);
				}
			$endif
			$if env::LINUX:
				cef_capi::CefString ozone = cef_capi::str("ozone-platform");
				if (!command_line.has_switch(command_line, &ozone))
				{
					String display = env::get_var(tmem, "DISPLAY") ?? "";
					String wayland = env::get_var(tmem, "WAYLAND_DISPLAY") ?? "";
					cef_capi::CefString platform = cef_capi::str(!display.len && wayland.len ? "wayland" : "x11");
					command_line.append_switch_with_value(command_line, &ozone, &platform);
				}
				cef_disable_feature(command_line, "WaylandFractionalScaleV1");
			$endif
			$if env::WIN32:
				cef_disable_feature(command_line, "MediaRouter");
			$endif
		};
	};
	app.get_browser_process_handler = fn (cef_capi::CefApp* self) {
		cef_capi::CefBrowserProcessHandler* h = cef_capi::@new_obj(cef_capi::CefBrowserProcessHandler, mem);
		h.on_schedule_message_pump_work = fn (cef_capi::CefBrowserProcessHandler* self, long delay_ms) {
			// The pages' egui contexts are single-threaded: only CEF's UI thread (egui's) wakes them. Each page
			// asks for a pass every `CEF_MAX_PUMP_DELAY` anyway.
			if (!cef_capi::g_lib.cef_currently_on(cef_capi::TID_UI)) return;
			cef_wake(math::max(delay_ms, 0L) / 1000.0);
		};
		return h;
	};
	app.get_render_process_handler = fn (cef_capi::CefApp* self) {
		cef_capi::CefRenderProcessHandler* h = cef_capi::@new_obj(cef_capi::CefRenderProcessHandler, mem);
		h.on_context_created = &cef_on_context_created;
		h.on_focused_node_changed = &cef_on_focused_node_changed;
		return h;
	};
	return app;
}

<* Define `window.ipc.postMessage` in the main frame (Rust: `EguiRenderProcessHandler::on_context_created`). *>
fn void cef_on_context_created(cef_capi::CefRenderProcessHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, cef_capi::CefV8Context* context) @private
{
	defer
	{
		cef_capi::@release(browser);
		cef_capi::@release(frame);
		cef_capi::@release(context);
	}
	if (!frame || !frame.is_main(frame) || !context) return;
	cef_capi::CefV8Value* global = context.get_global(context);
	if (!global) return;
	defer cef_capi::@release(global);
	@pool()
	{
		cef_capi::CefV8Handler* handler = cef_capi::@new_obj(cef_capi::CefV8Handler, mem);
		handler.execute = &cef_ipc_execute;
		cef_capi::CefString name = cef_capi::str("postMessage");
		cef_capi::CefV8Value* post_message = cef_capi::g_lib.cef_v8_value_create_function(&name, handler);
		cef_capi::CefV8Value* ipc = cef_capi::g_lib.cef_v8_value_create_object(null, null);
		if (!post_message || !ipc)
		{
			cef_capi::@release(post_message);
			cef_capi::@release(ipc);
			return;
		}
		int fixed = cef_capi::V8_PROPERTY_ATTRIBUTE_READONLY | cef_capi::V8_PROPERTY_ATTRIBUTE_DONTDELETE;
		ipc.set_value_bykey(ipc, &name, post_message, fixed);
		cef_capi::CefString ipc_name = cef_capi::str("ipc");
		global.set_value_bykey(global, &ipc_name, ipc, fixed);
	};
}

<* Tell the browser process whether the focused element is editable (Rust: `on_focused_node_changed`). *>
fn void cef_on_focused_node_changed(cef_capi::CefRenderProcessHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, cef_capi::CefDomNode* node) @private
{
	defer
	{
		cef_capi::@release(browser);
		cef_capi::@release(frame);
		cef_capi::@release(node);
	}
	bool editable = node && node.is_editable(node);
	if (!frame) return;
	@pool()
	{
		cef_capi::CefString name = cef_capi::str(CEF_FOCUSED_NODE_MESSAGE);
		cef_capi::CefProcessMessage* message = cef_capi::g_lib.cef_process_message_create(&name);
		if (!message) return;
		cef_capi::CefListValue* arguments = message.get_argument_list(message);
		if (arguments)
		{
			arguments.set_bool(arguments, 0, (int)editable);
			cef_capi::@release(arguments);
		}
		frame.send_process_message(frame, cef_capi::PID_BROWSER, message);
	};
}

<* `window.ipc.postMessage(text)`: send the text to the browser process (Rust: `EguiIpcHandler::execute`). *>
fn int cef_ipc_execute(cef_capi::CefV8Handler* self, cef_capi::CefString* name, cef_capi::CefV8Value* object, usz arguments_count, cef_capi::CefV8Value** arguments, cef_capi::CefV8Value** retval, cef_capi::CefString* exception) @private
{
	defer
	{
		cef_capi::@release(object);
		for (usz i = 0; i < arguments_count; i++) cef_capi::@release(arguments[i]);
	}
	cef_capi::CefV8Value* first = arguments_count ? arguments[0] : null;
	if (!first || !first.is_string(first))
	{
		if (exception)
		{
			@pool()
			{
				cef_capi::CefString e = cef_capi::str("ipc.postMessage takes a string");
				cef_capi::g_lib.cef_string_utf16_set(e.str, e.length, exception, 1);
			};
		}
		return 1;
	}
	@pool()
	{
		String text = cef_capi::take_userfree(first.get_string_value(first));
		cef_capi::CefV8Context* context = cef_capi::g_lib.cef_v8_context_get_current_context();
		if (!context) return 1;
		cef_capi::CefFrame* frame = context.get_frame(context);
		cef_capi::@release(context);
		if (!frame) return 1;
		defer cef_capi::@release(frame);
		cef_capi::CefString message_name = cef_capi::str(CEF_IPC_MESSAGE);
		cef_capi::CefProcessMessage* message = cef_capi::g_lib.cef_process_message_create(&message_name);
		if (!message) return 1;
		cef_capi::CefListValue* list = message.get_argument_list(message);
		if (list)
		{
			cef_capi::CefString t = cef_capi::str(text);
			list.set_string(list, 0, &t);
			cef_capi::@release(list);
		}
		frame.send_process_message(frame, cef_capi::PID_BROWSER, message);
	};
	return 1;
}
