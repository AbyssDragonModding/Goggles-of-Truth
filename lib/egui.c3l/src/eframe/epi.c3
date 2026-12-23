<*
 Platform-agnostic interface for writing apps using egui (epi = egui programming interface). It provides
 interfaces for window management and serialization. Start by looking at the `App` interface, and implement `App.ui`.

 The parts of Rust eframe's `epi.rs` (and `lib.rs`) that are the same on every target: the renderer
 names, `WebGlContextOption`, `WebInfo` / `Location`, `APP_KEY` and the `Error` mapping.
 The `App` interface, `Frame`, `NativeOptions` and `CreationContext` are in eframe.c3,
 `WebOptions` in web.c3.
*>
module eframe;
import egui, std::io, std::collections::list;

<* The Storage key used for the app's state, by convention (Rust: `eframe::APP_KEY`). *>
const String APP_KEY = "app";

<*
 The different problems that can occur when trying to run eframe.

 The errors of `run_native` and friends (Rust: `eframe::Error`). C3 has no payload-carrying error enum: an eframe
 function returns the fault of the part that failed, unchanged:
   Rust Error::AppCreation   -> the fault your `AppCreator` returned
   Rust Error::Winit         -> a window backend fault (egui_win32::WINDOW_CREATION_FAILED, egui_glfw::..., ...)
   Rust Error::WinitEventLoop, Glutin, NoGlutinConfigs -> the same window backend faults (GL context creation)
   Rust Error::OpenGL        -> an egui_glow::PainterError fault
   Rust Error::Wgpu          -> an egui_wgpu::WgpuError fault
 plus eframe's own NO_RENDERER / UNSUPPORTED_BACKEND. Rust's `eframe::Result<T>` is the optional `T?`.
*>
alias Error = fault;

<* `renderer::from_str`: the name is not a renderer, or that renderer is not compiled in. *>
excuse UNKNOWN_RENDERER;

<*
 What rendering backend to use: which graphics API eframe paints with (Rust: `eframe::Renderer`, which has `Glow`
 and `Wgpu`). VULKAN is this port's own renderer and the native default; on the web WGPU is WebGPU and GLOW is WebGL.

 Enable the features EGUI_VULKAN, EGUI_GLOW and EGUI_WGPU to have a choice natively.
*>
enum Renderer : char
{
	<* Use the egui_vulkan renderer (feature EGUI_VULKAN): the default natively. *>
	VULKAN,
	<* Use the egui_glow renderer: OpenGL 3.3 / 2.1 (EGUI_GLOW); WebGL2 on the web. *>
	GLOW,
	<* Use the egui_wgpu renderer for wgpu: WebGPU through wgpu-native (EGUI_WGPU); the browser's WebGPU on the web. *>
	WGPU,
}

<* The lowercase name, "vulkan", "glow" or "wgpu" (Rust: `impl Display for Renderer`). *>
fn String Renderer.name(self)
{
	switch (self)
	{
		case VULKAN: return "vulkan";
		case GLOW: return "glow";
		case WGPU: return "wgpu";
	}
}

<* Formats as the lowercase name (Rust: `impl Display for Renderer`). *>
fn sz? Renderer.to_format(&self, Formatter* f) @dynamic => f.print(self.name());

<*
 Which WebGL context to ask the browser for (Rust: `eframe::WebGlContextOption`, used by `WebOptions`).
 egui.js paints with WebGL2 only: WEB_GL1 and COMPATIBILITY_FIRST also get WebGL2 (or fail where it is missing).
*>
enum WebGlContextOption : char
{
	<* Force use of WebGL1. *>
	WEB_GL1,
	<* Force use of WebGL2. *>
	WEB_GL2,
	<* Use WebGL2 first, then WebGL1 (the default). *>
	BEST_FIRST,
	<* Use WebGL1 first, then WebGL2. *>
	COMPATIBILITY_FIRST,
}

<* One key of `Location.query_map` with all its values, in order. *>
struct QueryEntry
{
	String key;
	List{String} values;
}

<*
 Information about the URL of the page (Rust: `eframe::Location`, from `web::web_location`). Free with `free`.

 Everything has been percent decoded ("%20" -> " " etc), except `query`.
*>
struct Location
{
	<* The full URL (`location.href`), percent-decoded, e.g. "http://www.example.com:80/index.html?foo=bar#baz". *>
	String url;
	<* `location.protocol`, e.g. "http:". *>
	String protocol;
	<* `location.host`, e.g. "www.example.com:80". *>
	String host;
	<* `location.hostname`, e.g. "www.example.com". *>
	String hostname;
	<* `location.port`, e.g. "80". *>
	String port;
	<*
	 The "#fragment" part of "www.example.com/index.html?query#fragment", percent-decoded, e.g. "#baz".
	 Note that the leading "#" is included. Also known as "hash-link" or "anchor".
	*>
	String hash;
	<*
	 The "query" part of "www.example.com/index.html?query#fragment", e.g. "foo=bar", still percent-encoded.
	 Note that the leading "?" is NOT included. Use `query_map` for the parsed version of it.
	*>
	String query;
	<*
	 The parsed "query" part, percent-decoded and sorted by key (Rust: `BTreeMap<String, Vec<String>>`); see
	 `Location.query_values`. "foo=hello&bar%20&foo=world" is parsed as "bar " -> { "" }, "foo" -> { "hello", "world" }.
	*>
	List{QueryEntry} query_map;
	<* `location.origin`, e.g. "http://www.example.com:80". *>
	String origin;
}

<* All values of `key` in the query ("?foo=1&foo=2" gives { "1", "2" }; "?foo" gives { "" }). *>
fn String[]? Location.query_values(&self, String key)
{
	foreach (&e : self.query_map) if (e.key == key) return e.values.array_view();
	return NOT_FOUND~;
}

<* Free all strings of the location (allocated with `allocator`). *>
fn void Location.free(&self, Allocator allocator)
{
	foreach (s : (String[]){ self.url, self.protocol, self.host, self.hostname, self.port, self.hash, self.query, self.origin }) s.free(allocator);
	free_query_map(&self.query_map, allocator);
	*self = {};
}

<* Information about the web environment, if applicable (Rust: `eframe::WebInfo`, `IntegrationInfo.web_info`). *>
struct WebInfo
{
	<* The browser's User-Agent. *>
	String user_agent;
	<* Information about the URL: where the page was loaded from. *>
	Location location;
}

<* Free the strings of the web info (allocated with `allocator`). *>
fn void WebInfo.free(&self, Allocator allocator)
{
	self.user_agent.free(allocator);
	self.location.free(allocator);
	self.user_agent = {};
}

<* Free a query map made by `web::parse_query_map` (same as `web::free_query_map`). *>
fn void free_query_map(List{QueryEntry}* map, Allocator allocator = mem) @private
{
	foreach (&e : *map)
	{
		e.key.free(allocator);
		foreach (v : e.values) v.free(allocator);
		e.values.free();
	}
	map.free();
}

<* Constructors and associated functions of `Renderer` (Rust: `impl Default / FromStr for Renderer`). *>
module eframe::renderer;
import eframe, std::core::env;

<*
 The renderer `NativeOptions` / `WebOptions` start with (Rust: `Renderer::default`, which prefers wgpu when both
 glow and wgpu are on). Natively: VULKAN if compiled in, else WGPU, else GLOW. On the web: WGPU (WebGPU, with
 WebGL2 as egui.js' own fallback).
*>
fn Renderer default_()
{
	$switch:
		$case env::WASM: return WGPU;
		$case $feat(EGUI_VULKAN): return VULKAN;
		$case $feat(EGUI_WGPU): return WGPU;
		$case $feat(EGUI_GLOW): return GLOW;
		$default: return VULKAN;
	$endswitch
}

<*
 Parse a renderer name, case-insensitive: "vulkan", "glow" or "wgpu" (Rust: `Renderer::from_str`).
 @return? eframe::UNKNOWN_RENDERER : "not a renderer name, or that renderer is not compiled in"
*>
fn Renderer? from_str(String name)
{
	@pool()
	{
		String lower = name.to_lower_tcopy();
		foreach (r : Renderer::values)
		{
			if (lower == r.name() && renderer_compiled_in(r)) return r;
		}
	};
	return eframe::UNKNOWN_RENDERER~;
}

<* Is `r` part of this build (its feature on, or the web, where GLOW and WGPU always are)? *>
fn bool renderer_compiled_in(Renderer r) @private
{
	$if env::WASM:
		return r != VULKAN;
	$else
		switch (r)
		{
			case VULKAN: return $feat(EGUI_VULKAN);
			case WGPU: return $feat(EGUI_WGPU);
			case GLOW: return $feat(EGUI_GLOW);
		}
	$endif
}

// ---------------------------------------------------------------------------
// eframe::web: the helpers of Rust's `eframe::web` that need no browser (the others are in web_api.c3).

module eframe::web;
import eframe, std::io, std::collections::list, std::sort;

<*
 Percent-decode `s` ("%20" -> " "); invalid or truncated escapes are kept as they are, and invalid UTF-8 is replaced
 by U+FFFD like Rust's `decode_utf8_lossy` (Rust: `eframe::web::percent_decode`). Allocated with `allocator`.
*>
fn String percent_decode(String s, Allocator allocator = mem)
{
	DString raw;
	raw.init(tmem, s.len);
	for (usz i = 0; i < s.len; i++)
	{
		char c = s[i];
		if (c == '%' && i + 2 < s.len)
		{
			int hi = hex_value(s[i + 1]);
			int lo = hex_value(s[i + 2]);
			if (hi >= 0 && lo >= 0)
			{
				raw.append_char((char)(hi * 16 + lo));
				i += 2;
				continue;
			}
		}
		raw.append_char(c);
	}
	return utf8_lossy(allocator, raw.str_view());
}

<* 0-15 for a hex digit, else -1. *>
fn int hex_value(char c) @private
{
	switch
	{
		case c >= '0' && c <= '9': return c - '0';
		case c >= 'a' && c <= 'f': return c - 'a' + 10;
		case c >= 'A' && c <= 'F': return c - 'A' + 10;
		default: return -1;
	}
}

<* `bytes` with each invalid UTF-8 sequence replaced by U+FFFD (Rust: `String::from_utf8_lossy`). *>
fn String utf8_lossy(Allocator allocator, String bytes) @private
{
	DString out;
	out.init(tmem, bytes.len + 1);
	usz i = 0;
	while (i < bytes.len)
	{
		char c = bytes[i];
		usz len;
		switch
		{
			case c < 0x80: len = 1;
			case c >= 0xC2 && c <= 0xDF: len = 2;
			case c >= 0xE0 && c <= 0xEF: len = 3;
			case c >= 0xF0 && c <= 0xF4: len = 4;
			default: len = 0;
		}
		bool ok = len > 0 && i + len <= bytes.len;
		for (usz k = 1; ok && k < len; k++) ok = (bytes[i + k] & 0xC0) == 0x80;
		if (ok && len == 3)
		{
			char c1 = bytes[i + 1];
			if ((c == 0xE0 && c1 < 0xA0) || (c == 0xED && c1 >= 0xA0)) ok = false;   // overlong / surrogate
		}
		if (ok && len == 4)
		{
			char c1 = bytes[i + 1];
			if ((c == 0xF0 && c1 < 0x90) || (c == 0xF4 && c1 >= 0x90)) ok = false;   // overlong / > U+10FFFF
		}
		if (!ok)
		{
			out.append("\uFFFD");
			i++;
			// Skip the continuation bytes of this broken sequence, like the WHATWG decoder.
			while (i < bytes.len && (bytes[i] & 0xC0) == 0x80 && len > 1) { i++; len--; }
			continue;
		}
		out.append(bytes[i:len]);
		i += len;
	}
	return out.str_view().copy(allocator);   // a plain allocation (a DString's view can not be freed on its own)
}

<*
 Parse a percent-encoded query ("foo=bar&baz=42", without the "?") into a map sorted by decoded key; a pair without
 "=" gets the value "" and empty pairs are skipped (Rust's private `parse_query_map` of `web::web_location`).
 Free with `free_query_map`.
*>
fn List{QueryEntry} parse_query_map(String query, Allocator allocator = mem)
{
	List{QueryEntry} map;
	map.init(allocator);
	@pool()
	{
		foreach (pair : query.tsplit("&"))
		{
			if (!pair.len) continue;
			String key, value;
			if (try eq = pair.index_of_char('='))
			{
				key = percent_decode(pair[:eq], tmem);
				value = percent_decode(pair[eq + 1..], allocator);
			}
			else
			{
				key = percent_decode(pair, tmem);
				value = "".copy(allocator);
			}
			QueryEntry* entry = null;
			foreach (&e : map) if (e.key == key) entry = e;
			if (!entry)
			{
				map.push({ .key = key.copy(allocator) });
				entry = &map[map.len() - 1];
				entry.values.init(allocator);
			}
			entry.values.push(value);
		}
	};
	sort::quicksort(&map, fn int(QueryEntry a, QueryEntry b) => a.key.compare_to(b.key));
	return map;
}

<* Free a map from `parse_query_map` (allocated with `allocator`). *>
fn void free_query_map(List{QueryEntry}* map, Allocator allocator = mem)
{
	foreach (&e : *map)
	{
		e.key.free(allocator);
		foreach (v : e.values) v.free(allocator);
		e.values.free();
	}
	map.free();
}

<*
 Build a `Location` from the parts of `window.location` (Rust: the body of `web::web_location`): every part but the
 query is percent-decoded, the query loses its "?" and is parsed into `query_map`. Free with `Location.free`.
*>
fn Location location_from_parts(String href, String protocol, String host, String hostname, String port, String hash,
	String search, String origin, Allocator allocator = mem)
{
	String query = search.starts_with("?") ? search[1..] : "";
	return {
		.url = percent_decode(href, allocator),
		.protocol = percent_decode(protocol, allocator),
		.host = percent_decode(host, allocator),
		.hostname = percent_decode(hostname, allocator),
		.port = percent_decode(port, allocator),
		.hash = percent_decode(hash, allocator),
		.query_map = parse_query_map(query, allocator),
		.query = query.copy(allocator),
		.origin = percent_decode(origin, allocator),
	};
}

<*
 Build a `Location` from a whole URL ("proto://host:port/path?query#hash"), splitting it like the browser's
 `window.location` would. Not in Rust (the browser does the splitting there); used for tests and native code.
*>
fn Location location_from_url(String url, Allocator allocator = mem)
{
	@pool()
	{
		String rest = url;
		String hash = "";
		if (try h = rest.index_of_char('#')) { hash = rest[h..]; rest = rest[:h]; }
		String search = "";
		if (try q = rest.index_of_char('?')) { search = rest[q..]; rest = rest[:q]; }
		String protocol = "";
		String authority = "";
		if (try p = rest.index_of("://"))
		{
			protocol = rest[:p + 1];
			authority = rest[p + 3..];
			if (try slash = authority.index_of_char('/')) authority = authority[:slash];
		}
		String hostname = authority;
		String port = "";
		if (try colon = authority.rindex_of_char(':'))
		{
			hostname = authority[:colon];
			port = authority[colon + 1..];
		}
		String origin = protocol.len ? string::tformat("%s//%s", protocol, authority) : "";
		return location_from_parts(url, protocol, authority, hostname, port, hash, search, origin, allocator);
	};
}

// ---------------------------------------------------------------------------
// PanicHandler (Rust: eframe::web::PanicHandler / PanicSummary). Works on every target here: it hooks
// `builtin::panic`, records the first panic and then calls the previous handler.

<* A summary of a panic: its message and where it happened (Rust: `eframe::web::PanicSummary`). Free with `free`. *>
struct PanicSummary
{
	String message_;
	String callstack_;
	<* The allocator of both strings. *>
	Allocator allocator;
}

<* The panic message (Rust: `PanicSummary::message`). *>
fn String PanicSummary.message(&self) => self.message_;
<* Where the panic happened, "function (file:line)" (Rust: `PanicSummary::callstack`, a JS stack trace there). *>
fn String PanicSummary.callstack(&self) => self.callstack_;
<* Free the strings (with the allocator they were made with). *>
fn void PanicSummary.free(&self)
{
	if (!self.allocator) return;   // empty
	self.message_.free(self.allocator);
	self.callstack_.free(self.allocator);
	*self = {};
}

<*
 Detects panics, logs them, and keeps the panic message and callstack of the first one (Rust:
 `eframe::web::PanicHandler`). This lets you query the `PanicHandler` for the panic message (if any) so you can show
 it in the HTML.
*>
struct PanicHandler
{
	bool installed;
}

<* `PanicHandler.panic_summary`: nothing has panicked. *>
excuse NO_PANIC;

PanicSummary g_panic_summary @private;
<* Allocates the recorded panic summary (set by `panic_handler::install`; null: `mem`). *>
Allocator g_panic_allocator @private;
bool g_has_panicked @private;
PanicFn g_previous_panic @private;
bool g_panic_hook_installed @private;

<* True once anything has panicked (Rust: `PanicHandler::has_panicked`). *>
fn bool PanicHandler.has_panicked(&self) => g_has_panicked;

<*
 The summary of the first panic (Rust: `PanicHandler::panic_summary`); it stays owned by the handler.
 @return? NO_PANIC
*>
fn PanicSummary? PanicHandler.panic_summary(&self)
{
	if (!g_has_panicked) return NO_PANIC~;
	return g_panic_summary;
}

<* Record a panic as the hook does, without panicking (for tests, and for runners that catch errors themselves). *>
fn void record_panic(String message, String function, String file, int line)
{
	if (g_has_panicked) return;
	g_has_panicked = true;
	Allocator allocator = g_panic_allocator ?: mem;   // recorded without `panic_handler::install`: the heap
	g_panic_summary = {
		.message_ = message.copy(allocator),
		.callstack_ = string::format(allocator, "%s (%s:%d)", function, file, line),
		.allocator = allocator,
	};
	io::eprintfn("eframe: the app panicked: %s at %s", message, g_panic_summary.callstack_);
}

<* Forget a recorded panic (C3 addition: lets tests reuse the global handler). *>
fn void reset_panic()
{
	if (g_has_panicked) g_panic_summary.free();
	g_has_panicked = false;
}

fn void panic_hook(String summary, String file, String function, int line, String fmt, any[] args) @private
{
	@pool()
	{
		String message = fmt.len ? string::tformat(fmt, ...args) : summary;
		if (!fmt.len && !summary.len) message = "panic";
		record_panic(message, function, file, line);
	};
	if (g_previous_panic) g_previous_panic(summary, file, function, line, fmt, args);
}

<* Hook `builtin::panic` once; used by `panic_handler::install`. The panic summary is allocated with `allocator`. *>
fn void install_panic_hook(Allocator allocator = mem)
{
	if (!g_has_panicked) g_panic_allocator = allocator;
	if (g_panic_hook_installed) return;
	g_previous_panic = builtin::panic;
	builtin::panic = &panic_hook;
	g_panic_hook_installed = true;
}

<* Constructors of `PanicHandler`. *>
module eframe::web::panic_handler;
import eframe::web;

<*
 Install the panic hook (Rust: `PanicHandler::install`): the first panic is recorded (see `PanicHandler.panic_summary`),
 then the previous `builtin::panic` handler runs as before. Installing twice keeps one hook. The summary of the
 panic is allocated with `allocator`.
*>
fn PanicHandler install(Allocator allocator = mem)
{
	web::install_panic_hook(allocator);
	return { .installed = true };
}

module eframe::web::panic_summary;
import eframe::web;

<*
 A summary from a panic message and where it happened (Rust: `PanicSummary::new`, which takes the panic info). The
 strings are copied with `allocator`; free with `PanicSummary.free`.
*>
fn PanicSummary new(String message, String callstack, Allocator allocator = mem)
	=> { .message_ = message.copy(allocator), .callstack_ = callstack.copy(allocator), .allocator = allocator };
