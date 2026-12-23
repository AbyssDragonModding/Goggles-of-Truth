<*
 egui bindings for web apps (compiling to WASM).

 The free functions and `WebLogger` of Rust's `eframe::web` module (web/mod.rs, web/backend.rs, web/storage.rs,
 web/screen_reader.rs, web/web_logger.rs). The browser-backed ones exist on wasm32 only and call web/egui.js;
 `WebLogger` and `shorten_file_path` work on every target (natively the logger writes to stderr).
*>
module eframe::web;
import std::io, std::core::log;

<*
 A `std::core::log::Logger` that pipes log messages to the browser console (`console.debug` / `info` / `warn`) — or to
 stderr natively (Rust: `eframe::WebLogger`, a `log::Log`). Messages below `filter` are dropped.
*>
struct WebLogger (Logger)
{
	<* The least serious priority that is logged (Rust: the `log::LevelFilter`). *>
	LogPriority filter;
}

<* The installed logger (it must outlive the logging, so `web_logger::init` keeps it here). *>
WebLogger g_web_logger;

<* Is a message of `priority` logged (Rust: `WebLogger::enabled`)? *>
fn bool WebLogger.enabled(&self, LogPriority priority) => priority >= self.filter;

<*
 The console line of a log record: "[category] file:line: message", or "[category] message" without a call site
 (Rust: the format of `WebLogger::log`, whose target is the module path). Allocated with `allocator`.
*>
fn String WebLogger.format_record(&self, Allocator allocator, LogCategory category, String file, int line, String message)
{
	String target = log::get_category_name(category) ?? "app";
	if (file.len && line > 0) return string::format(allocator, "[%s] %s:%d: %s", target, shorten_file_path(file), line, message);
	return string::format(allocator, "[%s] %s", target, message);
}

<* Log one message (std::core::log::Logger.log; Rust: `WebLogger::log`). Errors go out as "ERROR: " warnings, like Rust. *>
fn void WebLogger.log(&self, LogPriority priority, LogCategory category, LogTag tag, String file, String function, int line, String fmt, any[] args) @dynamic
{
	if (!self.enabled(priority)) return;
	@pool()
	{
		String msg = self.format_record(tmem, category, file, line, string::tformat(fmt, ...args));
		switch (priority)
		{
			case VERBOSE:
			case DEBUG: console_log(0, msg);
			case INFO: console_log(1, msg);
			case WARN: console_log(2, msg);
			case ERROR:
			case CRITICAL: console_log(2, string::tformat("ERROR: %s", msg));
		}
	};
}

<*
 Shorten a source path to the part from the folder above "/src/" on ("/home/me/project/crates/foo/src/lib.c3" ->
 "foo/src/lib.c3"); other paths are returned as they are (Rust's private `web_logger::shorten_file_path`).
*>
fn String shorten_file_path(String file_path)
{
	if (try i = file_path.rindex_of("/src/"))
	{
		if (try prev_slash = file_path[:i].rindex_of_char('/')) return file_path[prev_slash + 1..];
	}
	return file_path;
}

module eframe::web @feat(!WASM);
import std::io;

<* Natively: the console is stderr. *>
fn void console_log(int level, String msg) @private => io::eprintn(msg);

module eframe::web::web_logger;
import eframe::web, std::core::log;

<* A WebLogger with the given filter, not installed (Rust: `WebLogger::new`). *>
fn WebLogger new(LogPriority filter) => { .filter = filter };

<*
 Install a WebLogger as the `std::core::log` logger and set every category's priority to `filter` (Rust:
 `WebLogger::init`, which sets `log`'s max level and global logger).
*>
fn void init(LogPriority filter)
{
	web::g_web_logger = new(filter);
	log::set_priority_all(filter);
	log::set_logger(&web::g_web_logger);
}

// ---------------------------------------------------------------------------
// Browser-backed functions (web/egui.js imports).

module eframe::web @feat(WASM);
import eframe, egui, egui_web, std::io;

<* Copy browser string `which` (see egui.js js_web_string) into `buf` (at most `cap` bytes); its byte length, -1 if unknown. *>
extern fn int js_web_string(int which, char* buf, usz cap) @wasm("egui", "js_web_string") @local;
<* `window.devicePixelRatio`. *>
extern fn double js_device_pixel_ratio() @wasm("egui", "js_device_pixel_ratio") @local;
<* 1 if `(prefers-color-scheme: dark|light)` matches, 0 if not, -1 if the browser can't tell. *>
extern fn int js_prefers_color_scheme(int dark) @wasm("egui", "js_prefers_color_scheme") @local;
<* Remove a localStorage item. *>
extern fn void js_storage_remove(char* key, usz key_len) @wasm("egui", "js_storage_remove");
<* Speak `text` with the speech synthesis API, interrupting earlier speech. *>
extern fn void js_speak(char* text, usz len) @wasm("egui", "js_speak");
<* console.debug (0), console.info (1) or console.warn (2). *>
extern fn void js_console(int level, char* text, usz len) @wasm("egui", "js_console") @local;
<* 1 inside Safari (`window.safari` exists). *>
extern fn int js_is_safari() @wasm("egui", "js_is_safari") @local;

<* The browser strings of `js_web_string`. *>
enum WebString : int @local
{
	USER_AGENT, HREF, PROTOCOL, HOST, HOSTNAME, PORT, HASH, SEARCH, ORIGIN,
}

<* A browser string, allocated with `allocator`. *>
fn String? web_string(Allocator allocator, WebString which) @local
{
	int len = js_web_string(which.ordinal, null, 0);
	if (len < 0) return NOT_FOUND~;
	char[] buf = alloc::alloc_array(allocator, char, (sz)len + 1);
	js_web_string(which.ordinal, buf.ptr, (usz)len);
	buf[len] = 0;
	return (String)buf[:len];
}

<* On the web: the browser console. *>
fn void console_log(int level, String msg) @private => js_console(level, msg.ptr, msg.len);

<* Current time in seconds since the page loaded, monotonic (Rust: `eframe::web::now_sec`). *>
fn double now_sec() => egui_web::now();

<* The native GUI scale, `window.devicePixelRatio` (Rust: `eframe::web::native_pixels_per_point`); 1 if invalid. *>
fn float native_pixels_per_point()
{
	float ppp = (float)js_device_pixel_ratio();
	return ppp > 0 && ppp < float::inf ? ppp : 1.0f;
}

<*
 The theme the browser prefers (Rust: `eframe::web::system_theme`).
 @return? NOT_FOUND : "the browser does not say"
*>
fn Theme? system_theme()
{
	if (js_prefers_color_scheme(1) == 1) return DARK;
	if (js_prefers_color_scheme(0) == 1) return LIGHT;
	return NOT_FOUND~;
}

<* Open `url` in a new tab or this one (Rust: `eframe::web::open_url`). *>
fn void open_url(String url, bool new_tab) => egui_web::js_open_url(url.ptr, url.len, new_tab ? 1 : 0);

<* The "#fragment" of the page's URL, percent-decoded (Rust: `eframe::web::location_hash`); allocated with `allocator`. *>
fn String location_hash(Allocator allocator = mem)
{
	@pool()
	{
		return percent_decode(web_string(tmem, HASH) ?? "", allocator);
	};
}

<* Are we running inside Safari (Rust: `eframe::web::is_safari_browser`)? *>
fn bool is_safari_browser() => js_is_safari() != 0;

<*
 The browser's User-Agent (Rust: `eframe::web::user_agent`), allocated with `allocator`.
 @return? NOT_FOUND
*>
fn String? user_agent(Allocator allocator = mem) => web_string(allocator, USER_AGENT);

<* The page's `Location` (Rust: `eframe::web::web_location`). Free with `Location.free(allocator)`. *>
fn Location web_location(Allocator allocator = mem)
{
	@pool()
	{
		return location_from_parts(web_string(tmem, HREF) ?? "", web_string(tmem, PROTOCOL) ?? "", web_string(tmem, HOST) ?? "",
			web_string(tmem, HOSTNAME) ?? "", web_string(tmem, PORT) ?? "", web_string(tmem, HASH) ?? "",
			web_string(tmem, SEARCH) ?? "", web_string(tmem, ORIGIN) ?? "", allocator);
	};
}

<* User agent and location of the page (the `IntegrationInfo.web_info` eframe fills in). *>
fn WebInfo web_info(Allocator allocator = mem) => { .user_agent = user_agent(allocator) ?? "".copy(allocator), .location = web_location(allocator) };

module eframe::web::storage @feat(WASM);
import egui_web, std::io;

<*
 The localStorage item `key` (Rust: `eframe::web::storage::local_storage_get`), allocated with `allocator`.
 @return? NOT_FOUND : "no such item, or no localStorage"
*>
fn String? local_storage_get(String key, Allocator allocator = mem) => (String)egui_web::storage_get(allocator, key)!;

<* Set the localStorage item `key` (Rust: `local_storage_set`); a refusal is logged. *>
fn void local_storage_set(String key, String value)
{
	if (catch err = egui_web::storage_set(key, value)) io::eprintfn("local_storage_set failed: key=%s, err=%s", key, err);
}

<* Remove the localStorage item `key` (Rust: `local_storage_remove`). *>
fn void local_storage_remove(String key) => web::js_storage_remove(key.ptr, key.len);

module eframe::web::screen_reader @feat(WASM);
import eframe::web;

<* Speak `text` with the browser's speech synthesis, interrupting earlier speech (Rust: `screen_reader::speak`). *>
fn void speak(String text)
{
	if (!text.len) return;
	web::js_speak(text.ptr, text.len);
}
