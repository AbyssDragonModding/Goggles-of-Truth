<*
 The webview runtime (runtime.rs): keeps the webview engine alive on the thread that created it.
*>
module egui_webview;
import std::io;

<*
 Keeps the webview engine alive on the thread that created it (Rust: `egui_webview::Runtime`).

 Create it at the start of `main`, on every platform, and keep it until `eframe::run_native` returns; release it with
 `free` (Rust: `Drop`). Creating it starts no engine, process or thread. Creating a webview without a running
 `Runtime` fails with `NO_RUNTIME`. Only one `Runtime` can be alive at a time.

 Each webview holds the engine too (`Engine`), so the engine lives until the runtime and every webview are gone.
*>
struct Runtime
{
	bool alive_;
}

<* Process-wide: is a `Runtime` alive anywhere (Rust: `ALIVE`)? *>
bool g_runtime_alive;
<* Per thread: the strong references to this thread's engine; 0 means none (Rust: the `Weak<Owner>` of `ENGINE`). *>
tlocal usz g_engine_refs;

<* A strong reference to the engine of this thread, held by a webview (crate-private in Rust: `Engine`). *>
struct Engine
{
	bool held;
}

<* Drop the reference (Rust: dropping the `Engine`). *>
fn void Engine.release(&self)
{
	if (!self.held) return;
	self.held = false;
	engine_dropped();
}

<* Is a `Runtime` alive anywhere in the process? *>
fn bool runtime_is_alive() => g_runtime_alive;

<* Stop the runtime (Rust: `Drop for Runtime`). The engine shuts down once no webview holds it either. *>
fn void Runtime.free(&self)
{
	if (!self.alive_) return;
	self.alive_ = false;
	g_runtime_alive = false;
	engine_dropped();
}

<* Drop one reference to this thread's engine; CEF shuts down with the last one (Rust: `Drop for Owner`). *>
fn void engine_dropped() @private
{
	g_engine_refs--;
	$if !env::WASM:
		if (g_engine_refs == 0) cef_shutdown();
	$endif
}

<* Rust: `Debug`. *>
fn sz? Runtime.to_format(&self, Formatter* f) @dynamic => f.printf("Runtime { alive: %s }", self.alive_);

module egui_webview::runtime;
import egui_webview;

<*
 Create the webview runtime (Rust: `Runtime::new`). Call it first in `main`. It is cheap and starts no engine; it
 is `with_cef_options` with the default options, so in a process that Chromium started as a CEF helper it runs the
 helper and exits. Rust panics if another `Runtime` is alive; this aborts the same way (use `try_new` to handle it).
 On the web there is no CEF, and the browser is the engine: it is `start`.
*>
fn Runtime new() => try_new()!!;

<*
 `new`, failing instead of panicking when another `Runtime` is alive (C3 addition).
 @return? egui_webview::RUNTIME_ALIVE
*>
fn Runtime? try_new()
{
	$if env::WASM:
		return try_start();
	$else
		return with_cef_options(egui_webview::cef_init_options::default_());
	$endif
}

<*
 `new`, with options for CEF (Rust: `Runtime::with_cef_options`). Call it first in `main`: in a process that
 Chromium started as a CEF helper process, it runs the helper and exits the process (`run_cef_subprocess` returns
 instead). The options apply to the whole process: only the first call's count. Native only: like Rust's
 (`cfg(cef_backend)`), it doesn't exist on wasm32.
 @return? egui_webview::RUNTIME_ALIVE
*>
fn Runtime? with_cef_options(CefInitOptions options) @feat(!WASM)
{
	if (egui_webview::g_runtime_alive) return egui_webview::RUNTIME_ALIVE~;
	return egui_webview::cef_init(options);
}

<*
 Start the runtime without looking at CEF (crate-private in Rust: `Runtime::start`). Aborts if another `Runtime` is
 alive, as Rust panics.
*>
fn Runtime start() => try_start()!!;

<*
 `start`, failing when another `Runtime` is alive.
 @return? egui_webview::RUNTIME_ALIVE
*>
fn Runtime? try_start()
{
	if (egui_webview::g_runtime_alive) return egui_webview::RUNTIME_ALIVE~;
	egui_webview::g_runtime_alive = true;
	// Reuse the engine a webview still holds, or start one.
	egui_webview::g_engine_refs++;
	return { .alive_ = true };
}

<*
 Attach to the engine of this thread (crate-private in Rust: `Runtime::engine`). The returned `Engine` keeps the
 engine alive independently of the `Runtime`.
 @return? egui_webview::NO_RUNTIME : "no Runtime is alive, or none was created on this thread"
*>
fn Engine? engine()
{
	if (!egui_webview::g_runtime_alive || egui_webview::g_engine_refs == 0) return egui_webview::NO_RUNTIME~;
	egui_webview::g_engine_refs++;
	return { .held = true };
}
