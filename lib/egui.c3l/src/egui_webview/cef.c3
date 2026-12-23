<*
 The CEF (Chromium Embedded Framework) backend of egui_webview: its public API and the parts of it that are plain
 logic (Rust: the `cef` feature, chromium/mod.rs, chromium/error.rs, chromium/layer.rs, chromium/context.rs,
 chromium/keys.rs and the pure parts of the handlers). Built on every native target; like Rust's `chromium` module
 (`cfg(cef_backend)`, never on wasm32), all of the CEF files are `@feat(!WASM)`, so the web build has no CEF API.

 The engine side is in cef_capi.c3 (the C API), cef_runtime.c3 (start-up, the helper processes, the message loop,
 shutdown), cef_backend.c3 (the page and its CEF handlers), cef_input.c3 (egui's input to the page) and
 cef_install.c3 (where CEF is, and the download that puts it there).

 Like in Rust, each page is a windowless Chromium browser (off-screen rendering): CEF paints the page into a BGRA
 buffer that is uploaded to an egui texture, and egui's input is forwarded to the browser. So the page works with
 every egui renderer and on every platform.

 Deviations from Rust:
 - CEF's message loop always runs on egui's thread, through CEF's external message pump (`do_message_loop_work` at
   the start of each egui pass and when CEF asks for it), where Rust gives CEF a thread of its own on Linux and
   Windows. This port's egui `Context` is single-threaded, so CEF's handlers must run on its thread.
 - Faults keep no data (paths, exit codes); the error texts say what they can.
*>
module egui_webview @feat(!WASM);
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list, std::math @norecurse;

<* The least severe CEF (Chromium) log messages to write. Rust: `CefLogSeverity` (default `ERROR`). *>
enum CefLogSeverity : char
{
	<* Everything, including verbose messages. *>
	VERBOSE,
	<* Informational messages, plus the levels above. *>
	INFO,
	<* Warnings and errors. *>
	WARNING,
	<* Errors. Chromium also logs some that an app can do nothing about, such as a failed DNS lookup. *>
	ERROR,
	<* Only messages about crashes. *>
	FATAL,
	<* Nothing. *>
	DISABLE,
}

<* CEF's `cef_log_severity_t` value (crate-private in Rust: `CefLogSeverity::to_cef`). *>
fn int CefLogSeverity.to_cef(self)
{
	switch (self)
	{
		case VERBOSE: return cef_capi::LOGSEVERITY_VERBOSE;
		case INFO: return cef_capi::LOGSEVERITY_INFO;
		case WARNING: return cef_capi::LOGSEVERITY_WARNING;
		case ERROR: return cef_capi::LOGSEVERITY_ERROR;
		case FATAL: return cef_capi::LOGSEVERITY_FATAL;
		case DISABLE: return cef_capi::LOGSEVERITY_DISABLE;
	}
}

<*
 Options for CEF that apply to the whole process. Pass them to `runtime::with_cef_options` or `run_cef_subprocess`.
 Rust: `CefInitOptions`. The strings are borrowed until the call, which copies them.
*>
struct CefInitOptions
{
	<*
	 The directory of the browser profile: cookies, `localStorage`, the HTTP cache, and so on (Rust:
	 `Option<PathBuf>`; empty is `None`).

	 With a directory, the profile persists in it across restarts of the app. Only one running process can use a
	 directory at a time. Empty, the default, keeps the profile in memory and nothing persists. CEF still needs a
	 directory for some files: it gets a new one in the system's temporary directory, which is deleted when CEF shuts
	 down, or by the next start of CEF if that fails.
	*>
	String cache_dir;
	<*
	 Whether CEF's helper processes run in Chromium's sandbox. The default is `false`. The sandbox needs Rust's
	 `cef-sandbox` feature, which this port doesn't have: `true` fails with `CEF_SANDBOX_NEEDS_FEATURE`.
	*>
	bool sandbox;
	<*
	 The folder for CEF's files. Empty means the default, `egui_webview/cef` in the platform's cache folder:
	 `~/.cache` on Linux, `~/Library/Caches` on macOS and `%LOCALAPPDATA%` on Windows (Rust: `Option<PathBuf>`,
	 default `Some` of that folder). Every app that keeps the default shares it, so CEF is downloaded only once.

	 CEF is looked for in these places:
	 1. `<cef_dir>/<CEF version>/cef_<os>_<arch>`, such as `<cef_dir>/158.0.7/cef_windows_x86_64`, where
	    `cef_install` puts it;
	 2. `cef_dir` itself;
	 3. next to the executable (or in the app bundle on macOS);
	 4. where the `CEF_PATH` environment variable says, as a help for development.
	 A place with a CEF of another version is skipped.
	*>
	String cef_dir;
	<* Rust's `cef_dir: None` (C3 addition): no folder for CEF, so `cef_install` has nowhere to put it. *>
	bool no_cef_dir;
	<*
	 The URL of the folder that `cef_install` downloads CEF from, such as `https://cdn.example.com/cef`. Empty, the
	 default, is CEF's build server, `https://cef-builds.spotifycdn.com`. The `CEF_DOWNLOAD_URL` environment variable
	 wins over this.
	*>
	String download_url;
	<* The least severe messages that CEF writes to stderr, from all of its processes. Default `ERROR`. *>
	CefLogSeverity log_severity;
}

<* Copy the strings of the options into `allocator`. *>
fn CefInitOptions CefInitOptions.copy(&self, Allocator allocator)
{
	CefInitOptions c = *self;
	c.cache_dir = self.cache_dir.copy(allocator);
	c.cef_dir = self.cef_dir.copy(allocator);
	c.download_url = self.download_url.copy(allocator);
	return c;
}

<* Free the strings of options made with `copy`. *>
fn void CefInitOptions.free(&self, Allocator allocator)
{
	if (self.cache_dir.ptr) alloc::free(allocator, self.cache_dir.ptr);
	if (self.cef_dir.ptr) alloc::free(allocator, self.cef_dir.ptr);
	if (self.download_url.ptr) alloc::free(allocator, self.download_url.ptr);
	*self = {};
}

<* How CEF renders a page. Pass it to `webview_instance::new_cef_with_options`. Rust: `CefOptions`. *>
struct CefOptions
{
	<* Whether `frame_rate` is set (Rust: `Option<u32>`; unset follows the monitor's refresh rate, or 60 FPS). *>
	bool has_frame_rate;
	<*
	 The maximum number of frames per second that CEF paints outside a resize (at least 1). While the page is
	 resized, CEF paints as fast as it can, until 100 ms after the last resize.
	*>
	uint frame_rate;
	<*
	 The color behind the page, until a page has loaded and where it sets no background of its own (default white).
	 CEF takes an opaque background or none: with `TRANSPARENT`, egui shows through; any other alpha is ignored.
	*>
	Color32 background_color;
}

module egui_webview::cef_init_options @feat(!WASM);
import egui_webview;
<* The default options (Rust: `CefInitOptions::default`). *>
fn CefInitOptions default_() => { .log_severity = ERROR };

module egui_webview::cef_options @feat(!WASM);
import egui_webview, ecolor;
<* The default options (Rust: `CefOptions::default`): the monitor's frame rate, a white background. *>
fn CefOptions default_() => { .background_color = ecolor::color32::WHITE };

module egui_webview @feat(!WASM);
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list, std::math @norecurse;
import std::time;

// ---------------------------------------------------------------------------------------------------------------------
// Errors (error.rs)

<* An error from CEF, or from getting CEF to run (Rust: `CefError`). Faults; Rust's data is not kept. *>
excuse CEF_WRONG_THREAD, CEF_NO_RUNTIME_IN_MAIN, CEF_SHUT_DOWN, CEF_CURRENT_EXE, CEF_NO_EXE_DIR, CEF_NOT_FOUND,
	CEF_LOAD_LIBRARY, CEF_SANDBOX_NEEDS_FEATURE, CEF_CACHE_DIR, CEF_TEMP_CACHE_DIR, CEF_INITIALIZE, CEF_POST_TASK,
	CEF_TASK_DROPPED, CEF_CREATE_BROWSER, CEF_NO_MAIN_FRAME;
<* `CefError` (Rust: an enum; here one of the `CEF_*` faults above). *>
alias CefError = fault;

<* The text of a `CefError` (Rust: `Display for CefError`), or NOT_FOUND for another fault. *>
fn String? cef_error_to_string(fault err)
{
	switch (err)
	{
		case CEF_WRONG_THREAD: return "CEF: create webviews on the thread that created the `egui_webview::Runtime`";
		case CEF_NO_RUNTIME_IN_MAIN: return "CEF: create the `egui_webview::Runtime` with `runtime::new` first in `main`";
		case CEF_SHUT_DOWN: return "CEF has shut down, because the `egui_webview::Runtime` was freed. Keep it until `eframe::run_native` returns";
		case CEF_CURRENT_EXE: return "CEF: can't find the path of the executable";
		case CEF_NO_EXE_DIR: return "CEF: the executable has no parent directory";
		case CEF_NOT_FOUND: return "CEF isn't installed";
		case CEF_LOAD_LIBRARY: return "The CEF library is there, but can't be loaded";
		case CEF_SANDBOX_NEEDS_FEATURE: return "CEF: `CefInitOptions.sandbox` needs the sandbox, which this port doesn't have";
		case CEF_CACHE_DIR: return "CEF: the cache directory isn't a usable path";
		case CEF_TEMP_CACHE_DIR: return "CEF: failed to create a temporary cache directory";
		case CEF_INITIALIZE: return "CEF failed to initialize. Only one running process can use a cache directory, so check that no other instance of the app is running";
		case CEF_POST_TASK: return "CEF didn't take a task for its UI thread";
		case CEF_TASK_DROPPED: return "CEF dropped a task for its UI thread without running it";
		case CEF_CREATE_BROWSER: return "CEF failed to create a browser";
		case CEF_NO_MAIN_FRAME: return "The CEF browser has no main frame";
		default: return NOT_FOUND~;
	}
}

<* Why `cef_install` failed (Rust: `CefInstallError`). Faults; Rust's data is not kept. *>
excuse CEF_INSTALL_NO_RUNTIME, CEF_INSTALL_NO_CEF_DIR, CEF_INSTALL_NO_TLS_PROVIDER, CEF_INSTALL_SPAWN,
	CEF_INSTALL_STOPPED, CEF_INSTALL_IO, CEF_INSTALL_DOWNLOAD_URL_ENV, CEF_INSTALL_DOWNLOAD, CEF_INSTALL_CUT_OFF,
	CEF_INSTALL_WRONG_SHA1, CEF_INSTALL_UNPACK;
<* `CefInstallError` (Rust: an enum; here one of the `CEF_INSTALL_*` faults above). *>
alias CefInstallError = fault;

<* The text of a `CefInstallError` (Rust: `Display for CefInstallError`). *>
fn String cef_install_error_to_string(CefInstallError err)
{
	switch (err)
	{
		case CEF_INSTALL_NO_RUNTIME: return "CEF can't be installed without an `egui_webview::Runtime`. Create it with `runtime::new` first in `main`";
		case CEF_INSTALL_NO_CEF_DIR: return "Set `CefInitOptions.cef_dir` to the folder that CEF should be installed in";
		case CEF_INSTALL_NO_TLS_PROVIDER: return "CEF can't be downloaded without a TLS crypto provider";
		case CEF_INSTALL_SPAWN: return "Failed to start the CEF download (it needs `curl` and `tar`)";
		case CEF_INSTALL_STOPPED: return "The CEF install stopped unexpectedly";
		case CEF_INSTALL_IO: return "Failed to create, write, rename or remove a file of the CEF install";
		case CEF_INSTALL_DOWNLOAD_URL_ENV: return "The environment variable `CEF_DOWNLOAD_URL` isn't a URL";
		case CEF_INSTALL_DOWNLOAD: return "Failed to download CEF";
		case CEF_INSTALL_CUT_OFF: return "The CEF download stopped before the whole archive had arrived";
		case CEF_INSTALL_WRONG_SHA1: return "The CEF download is corrupt, or another file: its SHA-1 is wrong";
		case CEF_INSTALL_UNPACK: return "Failed to unpack CEF";
		default: return "The CEF install failed";
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Install status and process kind (install.rs, runtime.rs)

<* The variants of `CefInstallStatus`. *>
enum CefInstallStatusKind : char
{
	<* CEF's files weren't found; a webview can't show pages until they are present. `cef_install` downloads them. *>
	NOT_INSTALLED,
	<* `cef_install` is downloading and unpacking CEF (`downloaded`, `total`). *>
	INSTALLING,
	<* CEF's files are present on the machine. *>
	INSTALLED,
	<* `cef_install` failed (`error`); calling it again starts over. *>
	INSTALL_FAILED,
}

<* Whether CEF is installed on this machine. Rust: `CefInstallStatus` (an enum with data). *>
struct CefInstallStatus
{
	CefInstallStatusKind kind;
	<* How many bytes of the download have arrived (`INSTALLING`). *>
	ulong downloaded;
	<* Whether the size of the download is known yet (`INSTALLING`; Rust: `total: Option<u64>`). *>
	bool has_total;
	<* The size of the download in bytes (`INSTALLING`). *>
	ulong total;
	<* Why it failed (`INSTALL_FAILED`). *>
	CefInstallError error;
}

<* Are CEF's files present, so a webview can show a page? Rust: `CefInstallStatus::is_installed`. *>
fn bool CefInstallStatus.is_installed(&self) => self.kind == INSTALLED;

<* Rust: `Debug`. *>
fn sz? CefInstallStatus.to_format(&self, Formatter* f) @dynamic
{
	switch (self.kind)
	{
		case INSTALLING:
			return self.has_total
				? f.printf("Installing { downloaded: %d, total: Some(%d) }", self.downloaded, self.total)
				: f.printf("Installing { downloaded: %d, total: None }", self.downloaded);
		case INSTALL_FAILED: return f.printf("InstallFailed(%s)", self.error);
		default: return f.printf("%s", self.kind);
	}
}

<* The variants of `CefProcess`. *>
enum CefProcessKind : char
{
	<* Chromium started this process as a CEF helper process, which has finished; exit with `exit_code`. *>
	HELPER,
	<* This is the app's own process (`runtime`); keep the runtime until `eframe::run_native` returns. *>
	APP,
}

<* What `run_cef_subprocess` found this process to be. Rust: `CefProcess` (an enum with data). *>
struct CefProcess
{
	CefProcessKind kind;
	<* The exit code of the helper process (`HELPER`). *>
	int exit_code;
	<* The runtime (`APP`); release it with `free`. *>
	Runtime runtime;
}

// ---------------------------------------------------------------------------------------------------------------------
// Rendering helpers (mod.rs)

<* The longest time between two calls to `do_message_loop_work` while a webview exists (Rust: `MAX_PUMP_DELAY`). *>
const double CEF_MAX_PUMP_DELAY = 0.1;
<* The frame rate CEF gets while its page is resized: as fast as it can paint (Rust: `RESIZE_FRAME_RATE`). *>
const int CEF_RESIZE_FRAME_RATE = 1000;
<* How long CEF keeps `CEF_RESIZE_FRAME_RATE` after a resize, in seconds (Rust: `RESIZE_FRAME_RATE_DURATION`). *>
const double CEF_RESIZE_FRAME_RATE_DURATION = 0.1;
<* How many passes of input are kept for the backend (Rust: `MAX_WAITING_BATCHES`). *>
const usz CEF_MAX_WAITING_BATCHES = 64;
<* The process message that brings `window.ipc.postMessage(text)` to the browser process (Rust: `IPC_MESSAGE`). *>
const String CEF_IPC_MESSAGE = "egui_webview_ipc";
<*
 The process message that tells the browser process whether the element that gained focus is editable (Rust:
 `FOCUSED_NODE_MESSAGE`). Its one argument is that bool.
*>
const String CEF_FOCUSED_NODE_MESSAGE = "egui_webview_focused_node";

<*
 The frame rate CEF gets (crate-private in Rust: `page_frame_rate`): the requested one (at least 1), or the root
 viewport's monitor refresh rate, rounded, or 60 when that is unknown.
*>
fn int cef_page_frame_rate(Context* ctx, bool has_frame_rate, uint frame_rate)
{
	if (has_frame_rate) return frame_rate > int::max ? int::max : math::max((int)frame_rate, 1);
	float hz = ctx.input_for(viewport_id::ROOT).viewport().monitor_refresh_rate;
	if (!math::is_finite(hz) || hz <= 0) return 60;
	return math::max((int)math::round(hz), 1);
}

<*
 `color` as CEF's ARGB color (crate-private in Rust: `cef_color`). CEF takes a background that is opaque or fully
 transparent, so every color that isn't fully transparent becomes opaque.
*>
fn uint cef_color(Color32 color)
{
	if (color.a == 0) return 0;
	char[4] rgba = color.to_srgba_unmultiplied();
	return 0xFF00_0000 | (uint)rgba[0] << 16 | (uint)rgba[1] << 8 | (uint)rgba[2];
}

<*
 The URL that loads `source` (crate-private in Rust: `source_url`). CEF loads only URLs, so HTML becomes a base64
 `data:` URL. Allocated with `allocator`.
*>
fn String cef_source_url(Allocator allocator, WebViewSource* source)
{
	if (source.kind == HTML) return html_data_url(allocator, source.html_);
	return source.url_.as_str().copy(allocator);
}

// ---------------------------------------------------------------------------------------------------------------------
// Popup placement (context.rs)

<* The popup's painted rect and the translation from it to CEF's view coordinates. Rust: `PopupPlacement`. *>
struct PopupPlacement
{
	<* Where egui paints the popup, in view points. *>
	Rect rect;
	Vec2 offset;
}

<* The point in CEF's coordinates for hit testing (Rust: `PopupPlacement::cef_position`). *>
fn Pos2 PopupPlacement.cef_position(self, Pos2 pos)
{
	Rect r = self.rect;
	if (r.min.x <= pos.x && pos.x < r.max.x && r.min.y <= pos.y && pos.y < r.max.y) return pos + self.offset;
	return pos;
}

module egui_webview::popup_placement @feat(!WASM);
import egui_webview, emath, std::math @norecurse;

<* Place the requested popup inside the view where possible (Rust: `PopupPlacement::new`). *>
fn PopupPlacement new(Vec2 view_size, Rect requested)
{
	Vec2 size = requested.size();
	Pos2 min = requested.min;
	Pos2 limit = (Pos2)(view_size - size);
	min = { math::min(min.x, limit.x), math::min(min.y, limit.y) };
	min = { math::max(min.x, 0.0f), math::max(min.y, 0.0f) };
	return { .rect = rect::from_min_size(min, size), .offset = requested.min - min };
}

module egui_webview @feat(!WASM);
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list, std::math @norecurse;
import std::time;

// ---------------------------------------------------------------------------------------------------------------------
// Layer (layer.rs)

<* `[x, y, width, height]` in pixels. *>
alias PixelRect = usz[<4>];

<* The smallest `[x, y, width, height]` that contains both `a` and `b` (crate-private in Rust: `union`). *>
fn PixelRect pixel_rect_union(PixelRect a, PixelRect b)
{
	usz x0 = math::min(a[0], b[0]);
	usz y0 = math::min(a[1], b[1]);
	usz x1 = math::max(a[0] + a[2], b[0] + b[2]);
	usz y1 = math::max(a[1] + a[3], b[1] + b[3]);
	return { x0, y0, x1 - x0, y1 - y0 };
}

<* `rect` as `[x, y, width, height]`, clipped to a frame of `size` (crate-private in Rust: `clamp_rect`). *>
fn PixelRect clamp_cef_rect(cef_capi::CefRect rect, usz[<2>] size)
{
	usz[2] xs = clamp_span(rect.x, rect.width, size[0]);
	usz[2] ys = clamp_span(rect.y, rect.height, size[1]);
	return { xs[0], ys[0], xs[1], ys[1] };
}

fn usz[2] clamp_span(int start, int len, usz max) @private
{
	long end = (long)start + (long)math::max(len, 0);
	usz s = start < 0 ? 0 : math::min((usz)start, max);
	usz e = end < 0 ? 0 : math::min((usz)end, max);
	return { s, e - s };
}

<* A BGRA pixel with premultiplied alpha as a `Color32` (crate-private in Rust: `bgra_to_color`). *>
fn Color32 bgra_to_color(char[4] bgra) @inline => { bgra[2], bgra[1], bgra[0], bgra[3] };

<*
 The egui texture of the view or of its popup widget, and what CEF painted since the texture was last updated.
 Sizes and rects are in physical pixels. Rust: `Layer`. The pending image is owned (with `mem`); the texture belongs
 to the egui context: `free` releases both.
*>
struct Layer
{
	<* The size of the latest frame. *>
	usz[<2>] size;
	<* Whether something waits for its upload (Rust: `pending: Option<..>`). *>
	bool has_pending;
	<* Where the pending image's top-left corner is in the frame. *>
	usz[<2>] pending_pos;
	<* What changed since the last upload. *>
	ColorImage pending;
	<* Whether the size changed since the last upload, so that the texture must be recreated. *>
	bool resized;
	bool has_texture;
	TextureHandle texture;
}

<*
 Take the `dirty` rects of a new frame from `buffer`, which holds the whole frame as BGRA pixels with premultiplied
 alpha (Rust: `Layer::paint`). A frame of a new size replaces the whole layer.
*>
fn void Layer.paint(&self, char[] buffer, usz[<2>] size, cef_capi::CefRect[] dirty)
{
	PixelRect r;
	if (size == self.size)
	{
		bool found_any;
		PixelRect painted;
		foreach (d : dirty)
		{
			PixelRect c = clamp_cef_rect(d, size);
			if (c[2] * c[3] == 0) continue;
			painted = found_any ? pixel_rect_union(painted, c) : c;
			found_any = true;
		}
		if (!found_any) return;
		// `buffer` holds all of the latest frame, so what still waits for its upload is taken from it again.
		r = self.has_pending
			? pixel_rect_union(painted, { self.pending_pos[0], self.pending_pos[1], (usz)self.pending.size[0], (usz)self.pending.size[1] })
			: painted;
	}
	else
	{
		self.size = size;
		self.resized = true;
		r = { 0, 0, size[0], size[1] };
	}
	usz x = r[0];
	usz y = r[1];
	usz w = r[2];
	usz h = r[3];
	Color32[] pixels = alloc::new_array(mem, Color32, (sz)(w * h));
	for (usz row = 0; row < h; row++)
	{
		usz start = ((y + row) * size[0] + x) * 4;
		for (usz col = 0; col < w; col++)
		{
			usz i = start + col * 4;
			pixels[row * w + col] = { buffer[i + 2], buffer[i + 1], buffer[i], buffer[i + 3] };
		}
	}
	self.drop_pending();
	self.pending = color_image::new({ (sz)w, (sz)h }, pixels);
	self.pending_pos = { x, y };
	self.has_pending = true;
}

fn void Layer.drop_pending(&self) @private
{
	if (!self.has_pending) return;
	alloc::free(mem, self.pending.pixels);
	self.has_pending = false;
}

<*
 Upload what changed to the texture, and return it (Rust: `Layer::upload`). Creates the texture if it doesn't exist
 yet or the size changed.
 @return? NOT_FOUND : "there is no frame yet"
*>
fn TextureHandle? Layer.upload(&self, Context* ctx, String name)
{
	if (self.has_pending)
	{
		bool resized = self.resized;
		self.resized = false;
		if (self.has_texture && !resized)
		{
			self.texture.set_partial((sz[<2>])self.pending_pos, self.pending, epaint::TEXTURE_NEAREST);
		}
		else
		{
			if (self.has_texture) self.texture.free();
			self.texture = ctx.load_texture(name, self.pending, epaint::TEXTURE_NEAREST);
			self.has_texture = true;
		}
		self.drop_pending();
	}
	if (!self.has_texture) return NOT_FOUND~;
	return self.texture;
}

<* Release the pending image and the texture (Rust: `Drop`); the egui context of the texture must still exist. *>
fn void Layer.free(&self)
{
	self.drop_pending();
	if (self.has_texture) self.texture.free();
	*self = {};
}

<* Release the pending image only, when the texture's egui context may be gone. *>
fn void Layer.free_pixels(&self) => self.drop_pending();

// ---------------------------------------------------------------------------------------------------------------------
// Context menu (handlers/context_menu.rs)

<* The kinds of `MenuItem`. *>
enum CefMenuItemKind : char
{
	COMMAND,
	SEPARATOR,
}

<* An item of a context menu that CEF asked to show. Rust: `MenuItem`. `label` is owned with `mem`. *>
struct CefMenuItem
{
	CefMenuItemKind kind;
	int id;
	String label;
	bool enabled;
	bool checked;
}

<*
 `label` without the `&` that marks its access key; `&&` stands for a literal `&` (crate-private in Rust:
 `menu_label`). A single allocation from `allocator` (even when empty) that the caller frees with
 `text.free(allocator)`.
*>
fn String cef_menu_label(Allocator allocator, String label)
{
	DString text;
	text.init(tmem, label.len);
	for (usz i = 0; i < label.len; i++)
	{
		char c = label[i];
		if (c == '&')
		{
			if (i + 1 < label.len) text.append_char(label[++i]);
		}
		else
		{
			text.append_char(c);
		}
	}
	return text.str_view().copy(allocator);
}

<*
 Append `item` to a menu's items, skipping a separator at the start or right after another one (part of Rust's
 `menu_items`). A command's label is taken over.
*>
fn void cef_menu_push(List{CefMenuItem}* items, CefMenuItem item)
{
	if (item.kind == SEPARATOR && (!items.len() || (*items)[^1].kind == SEPARATOR)) return;
	items.push(item);
}

<* Drop a trailing separator (the end of Rust's `menu_items`). *>
fn void cef_menu_finish(List{CefMenuItem}* items)
{
	if (items.len() && (*items)[^1].kind == SEPARATOR) items.pop()!!;
}

// ---------------------------------------------------------------------------------------------------------------------
// Load errors and cursors (handlers/load.rs, handlers/display.rs)

<*
 What went wrong, from one of Chromium's network error codes (crate-private in Rust: `load_error_kind`). Chromium
 groups its codes in ranges, such as -100 to -199 for connection errors.
*>
fn PageLoadErrorKind cef_load_error_kind(int code)
{
	switch (code)
	{
		case cef_capi::ERR_INTERNET_DISCONNECTED: return OFFLINE;
		case cef_capi::ERR_NAME_NOT_RESOLVED:
		case cef_capi::ERR_NAME_RESOLUTION_FAILED: return NAME_NOT_RESOLVED;
		case cef_capi::ERR_CONNECTION_TIMED_OUT:
		case cef_capi::ERR_TIMED_OUT: return TIMED_OUT;
	}
	if (code <= -100 && code >= -199) return CONNECTION_FAILED;
	if (code <= -200 && code >= -299) return CERTIFICATE;
	if (code <= -800 && code >= -899) return NAME_NOT_RESOLVED;
	return OTHER;
}

<* The egui cursor of a CEF cursor type (crate-private in Rust: `cursor_icon`). *>
fn CursorIcon cef_cursor_icon(cef_capi::CursorType cursor)
{
	switch (cursor)
	{
		case cef_capi::CT_CROSS: return CROSSHAIR;
		case cef_capi::CT_HAND: return POINTING_HAND;
		case cef_capi::CT_IBEAM: return TEXT;
		case cef_capi::CT_VERTICALTEXT: return VERTICAL_TEXT;
		case cef_capi::CT_WAIT: return WAIT;
		case cef_capi::CT_PROGRESS: return PROGRESS;
		case cef_capi::CT_HELP: return HELP;
		case cef_capi::CT_EASTRESIZE: return RESIZE_EAST;
		case cef_capi::CT_NORTHRESIZE: return RESIZE_NORTH;
		case cef_capi::CT_NORTHEASTRESIZE: return RESIZE_NORTH_EAST;
		case cef_capi::CT_NORTHWESTRESIZE: return RESIZE_NORTH_WEST;
		case cef_capi::CT_SOUTHRESIZE: return RESIZE_SOUTH;
		case cef_capi::CT_SOUTHEASTRESIZE: return RESIZE_SOUTH_EAST;
		case cef_capi::CT_SOUTHWESTRESIZE: return RESIZE_SOUTH_WEST;
		case cef_capi::CT_WESTRESIZE: return RESIZE_WEST;
		case cef_capi::CT_NORTHSOUTHRESIZE:
		case cef_capi::CT_ROWRESIZE: return RESIZE_VERTICAL;
		case cef_capi::CT_EASTWESTRESIZE:
		case cef_capi::CT_COLUMNRESIZE: return RESIZE_HORIZONTAL;
		case cef_capi::CT_NORTHEASTSOUTHWESTRESIZE: return RESIZE_NE_SW;
		case cef_capi::CT_NORTHWESTSOUTHEASTRESIZE: return RESIZE_NW_SE;
		case cef_capi::CT_MOVE:
		case cef_capi::CT_MIDDLEPANNING: return MOVE;
		case cef_capi::CT_CELL: return CELL;
		case cef_capi::CT_CONTEXTMENU: return CONTEXT_MENU;
		case cef_capi::CT_ALIAS:
		case cef_capi::CT_DND_LINK: return ALIAS;
		case cef_capi::CT_COPY:
		case cef_capi::CT_DND_COPY: return COPY;
		case cef_capi::CT_NODROP:
		case cef_capi::CT_DND_NONE: return NO_DROP;
		case cef_capi::CT_NOTALLOWED: return NOT_ALLOWED;
		case cef_capi::CT_ZOOMIN: return ZOOM_IN;
		case cef_capi::CT_ZOOMOUT: return ZOOM_OUT;
		case cef_capi::CT_GRAB: return GRAB;
		case cef_capi::CT_GRABBING:
		case cef_capi::CT_DND_MOVE: return GRABBING;
		case cef_capi::CT_NONE: return NONE;
		default: return DEFAULT;
	}
}

<* The `PageCrashKind` of a CEF termination status (part of Rust's `on_render_process_terminated`). *>
fn PageCrashKind cef_crash_kind(int status)
{
	switch (status)
	{
		case cef_capi::TS_ABNORMAL_TERMINATION: return ABNORMAL_EXIT;
		case cef_capi::TS_PROCESS_CRASHED: return CRASHED;
		case cef_capi::TS_INTEGRITY_FAILURE: return INTEGRITY_FAILURE;
		case cef_capi::TS_PROCESS_WAS_KILLED: return KILLED;
		case cef_capi::TS_LAUNCH_FAILED: return LAUNCH_FAILED;
		case cef_capi::TS_PROCESS_OOM: return OUT_OF_MEMORY;
		default: return OTHER;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Key codes (keys.rs)

<* The number of a function key: 1 for F1, up to 35 for F35 (crate-private in Rust: `function_key_number`). *>
fn int? cef_function_key_number(Key key)
{
	String name = key.name();
	if (name.len < 2 || name[0] != 'F') return NOT_FOUND~;
	int n = 0;
	foreach (c : name[1..])
	{
		if (!c.is_digit()) return NOT_FOUND~;
		n = n * 10 + (c - '0');
	}
	return n;
}

<* The ASCII code of a digit key's digit, or of a letter key's uppercase letter (Rust: `ascii_alphanumeric`). *>
fn char? cef_ascii_alphanumeric(Key key)
{
	String name = key.name();
	if (name.len == 1 && (name[0].is_digit() || (name[0] >= 'A' && name[0] <= 'Z'))) return name[0];
	return NOT_FOUND~;
}

<*
 The Windows virtual-key code (`VK_*`) of the key (Rust: `KeyExt::windows_key_code`). CEF reads it on every platform
 except macOS.
 @return? NOT_FOUND : "the key has none"
*>
fn int? cef_windows_key_code(Key key)
{
	if (try c = cef_ascii_alphanumeric(key)) return c;
	if (try n = cef_function_key_number(key)) return n <= 24 ? 0x6F + n : NOT_FOUND~;
	switch (key)
	{
		case BACKSPACE: return 0x08;
		case TAB: return 0x09;
		case CLEAR: return 0x0C;
		case ENTER: return 0x0D;
		case PAUSE: return 0x13;
		case CAPS_LOCK: return 0x14;
		case ESCAPE: return 0x1B;
		case SPACE: return 0x20;
		case PAGE_UP: return 0x21;
		case PAGE_DOWN: return 0x22;
		case END: return 0x23;
		case HOME: return 0x24;
		case ARROW_LEFT: return 0x25;
		case ARROW_UP: return 0x26;
		case ARROW_RIGHT: return 0x27;
		case ARROW_DOWN: return 0x28;
		case PRINT_SCREEN: return 0x2C;
		case INSERT: return 0x2D;
		case DELETE: return 0x2E;
		case HELP: return 0x2F;
		case SUPER_LEFT: return 0x5B;
		case SUPER_RIGHT: return 0x5C;
		case MENU: return 0x5D;
		case SLEEP: return 0x5F;
		case NUM_LOCK: return 0x90;
		case SCROLL_LOCK: return 0x91;
		case SHIFT_LEFT: return 0xA0;
		case SHIFT_RIGHT: return 0xA1;
		case CONTROL_LEFT: return 0xA2;
		case CONTROL_RIGHT: return 0xA3;
		case ALT_LEFT: return 0xA4;
		case ALT_RIGHT: return 0xA5;
		case BROWSER_BACK: return 0xA6;
		case BROWSER_FORWARD: return 0xA7;
		case BROWSER_REFRESH: return 0xA8;
		case BROWSER_STOP: return 0xA9;
		case BROWSER_SEARCH: return 0xAA;
		case BROWSER_FAVORITES: return 0xAB;
		case BROWSER_HOME: return 0xAC;
		case AUDIO_VOLUME_MUTE: return 0xAD;
		case AUDIO_VOLUME_DOWN: return 0xAE;
		case AUDIO_VOLUME_UP: return 0xAF;
		case MEDIA_TRACK_NEXT: return 0xB0;
		case MEDIA_TRACK_PREVIOUS: return 0xB1;
		case MEDIA_STOP: return 0xB2;
		case MEDIA_PLAY_PAUSE: return 0xB3;
		case LAUNCH_MAIL: return 0xB4;
		case LAUNCH_APP1: return 0xB6;
		case LAUNCH_APP2: return 0xB7;
		// Punctuation has the code of the key that types it on a US keyboard layout.
		case EXCLAMATIONMARK: return 0x31;
		case SEMICOLON:
		case COLON: return 0xBA;
		case EQUALS:
		case PLUS: return 0xBB;
		case COMMA: return 0xBC;
		case MINUS: return 0xBD;
		case PERIOD: return 0xBE;
		case SLASH:
		case QUESTIONMARK: return 0xBF;
		case BACKTICK: return 0xC0;
		case OPEN_BRACKET:
		case OPEN_CURLY_BRACKET: return 0xDB;
		case BACKSLASH:
		case PIPE: return 0xDC;
		case CLOSE_BRACKET:
		case CLOSE_CURLY_BRACKET: return 0xDD;
		case QUOTE: return 0xDE;
		case INTL_BACKSLASH: return 0xE2;
		default: return NOT_FOUND~;
	}
}

<*
 The scancodes of the physical key at `key`'s position on a US keyboard layout: the Windows (set 1, 0xE0 prefix for
 extended keys) scancode, the Linux evdev code and the macOS virtual key code; -1 where there is none. Rust reverses
 egui-winit's mapping and asks winit for the scancode (`physical_key_code` + `scancode`); this is that table.
*>
fn int[3] cef_scancodes(Key key)
{
	switch (key)
	{
		case ARROW_DOWN: return { 0xE050, 108, 0x7D };
		case ARROW_LEFT: return { 0xE04B, 105, 0x7B };
		case ARROW_RIGHT: return { 0xE04D, 106, 0x7C };
		case ARROW_UP: return { 0xE048, 103, 0x7E };
		case ESCAPE: return { 0x01, 1, 0x35 };
		case TAB: return { 0x0F, 15, 0x30 };
		case BACKSPACE: return { 0x0E, 14, 0x33 };
		case ENTER: return { 0x1C, 28, 0x24 };
		case SPACE: return { 0x39, 57, 0x31 };
		case INSERT: return { 0xE052, 110, 0x72 };
		case DELETE: return { 0xE053, 111, 0x75 };
		case HOME: return { 0xE047, 102, 0x73 };
		case END: return { 0xE04F, 107, 0x77 };
		case PAGE_UP: return { 0xE049, 104, 0x74 };
		case PAGE_DOWN: return { 0xE051, 109, 0x79 };
		case COMMA: return { 0x33, 51, 0x2B };
		case PERIOD: return { 0x34, 52, 0x2F };
		case MINUS: return { 0x0C, 12, 0x1B };
		case QUOTE: return { 0x28, 40, 0x27 };
		case SEMICOLON:
		case COLON: return { 0x27, 39, 0x29 };
		case EQUALS:
		case PLUS: return { 0x0D, 13, 0x18 };
		case SLASH:
		case QUESTIONMARK: return { 0x35, 53, 0x2C };
		case BACKSLASH:
		case PIPE: return { 0x2B, 43, 0x2A };
		case BACKTICK: return { 0x29, 41, 0x32 };
		case OPEN_BRACKET:
		case OPEN_CURLY_BRACKET: return { 0x1A, 26, 0x21 };
		case CLOSE_BRACKET:
		case CLOSE_CURLY_BRACKET: return { 0x1B, 27, 0x1E };
		case INTL_BACKSLASH: return { 0x56, 86, 0x0A };
		case NUM0: return { 0x0B, 11, 0x1D };
		case NUM1:
		case EXCLAMATIONMARK: return { 0x02, 2, 0x12 };
		case NUM2: return { 0x03, 3, 0x13 };
		case NUM3: return { 0x04, 4, 0x14 };
		case NUM4: return { 0x05, 5, 0x15 };
		case NUM5: return { 0x06, 6, 0x17 };
		case NUM6: return { 0x07, 7, 0x16 };
		case NUM7: return { 0x08, 8, 0x1A };
		case NUM8: return { 0x09, 9, 0x1C };
		case NUM9: return { 0x0A, 10, 0x19 };
		case A: return { 0x1E, 30, 0x00 };
		case B: return { 0x30, 48, 0x0B };
		case C: return { 0x2E, 46, 0x08 };
		case D: return { 0x20, 32, 0x02 };
		case E: return { 0x12, 18, 0x0E };
		case F: return { 0x21, 33, 0x03 };
		case G: return { 0x22, 34, 0x05 };
		case H: return { 0x23, 35, 0x04 };
		case I: return { 0x17, 23, 0x22 };
		case J: return { 0x24, 36, 0x26 };
		case K: return { 0x25, 37, 0x28 };
		case L: return { 0x26, 38, 0x25 };
		case M: return { 0x32, 50, 0x2E };
		case N: return { 0x31, 49, 0x2D };
		case O: return { 0x18, 24, 0x1F };
		case P: return { 0x19, 25, 0x23 };
		case Q: return { 0x10, 16, 0x0C };
		case R: return { 0x13, 19, 0x0F };
		case S: return { 0x1F, 31, 0x01 };
		case T: return { 0x14, 20, 0x11 };
		case U: return { 0x16, 22, 0x20 };
		case V: return { 0x2F, 47, 0x09 };
		case W: return { 0x11, 17, 0x0D };
		case X: return { 0x2D, 45, 0x07 };
		case Y: return { 0x15, 21, 0x10 };
		case Z: return { 0x2C, 44, 0x06 };
		case F1: return { 0x3B, 59, 0x7A };
		case F2: return { 0x3C, 60, 0x78 };
		case F3: return { 0x3D, 61, 0x63 };
		case F4: return { 0x3E, 62, 0x76 };
		case F5: return { 0x3F, 63, 0x60 };
		case F6: return { 0x40, 64, 0x61 };
		case F7: return { 0x41, 65, 0x62 };
		case F8: return { 0x42, 66, 0x64 };
		case F9: return { 0x43, 67, 0x65 };
		case F10: return { 0x44, 68, 0x6D };
		case F11: return { 0x57, 87, 0x67 };
		case F12: return { 0x58, 88, 0x6F };
		case SHIFT_LEFT: return { 0x2A, 42, 0x38 };
		case SHIFT_RIGHT: return { 0x36, 54, 0x3C };
		case CONTROL_LEFT: return { 0x1D, 29, 0x3B };
		case CONTROL_RIGHT: return { 0xE01D, 97, 0x3E };
		case ALT_LEFT: return { 0x38, 56, 0x3A };
		case ALT_RIGHT: return { 0xE038, 100, 0x3D };
		case SUPER_LEFT: return { 0xE05B, 125, 0x37 };
		case SUPER_RIGHT: return { 0xE05C, 126, 0x36 };
		case CAPS_LOCK: return { 0x3A, 58, 0x39 };
		case NUM_LOCK: return { 0xE045, 69, 0x47 };
		case SCROLL_LOCK: return { 0x46, 70, -1 };
		case PRINT_SCREEN: return { 0xE037, 99, -1 };
		case PAUSE: return { 0x45, 119, -1 };
		case MENU: return { 0xE05D, 127, 0x6E };
		default: return { -1, -1, -1 };
	}
}

<*
 The `native_key_code` of a CEF key event for the physical key at `key`'s position on a US keyboard layout, or 0 if
 it is unknown (Rust: `KeyExt::native_key_code`). On Windows it is the `lParam` of `WM_KEYDOWN` (a repeat count of 1,
 the scancode in bits 16 to 23, bit 24 for an extended key), on Linux the X11 key code (evdev + 8), on macOS the
 virtual key code.
*>
fn int cef_native_key_code(Key key)
{
	int[3] codes = cef_scancodes(key);
	$switch:
		$case env::WIN32:
			int scancode = codes[0];
			if (scancode < 0) return 0;
			int extended = (scancode >> 8) == 0xE0 ? 1 : 0;
			return 1 | ((scancode & 0xFF) << 16) | (extended << 24);
		$case env::DARWIN:
			return codes[2] < 0 ? 0 : codes[2];
		$default:
			return codes[1] < 0 ? 0 : codes[1] + 8;
	$endswitch
}

<*
 The character that `NSEvent.characters` holds on macOS for a function or control key (Rust:
 `KeyExt::mac_function_char`).
 @return? NOT_FOUND
*>
fn ushort? cef_mac_function_char(Key key)
{
	if (try n = cef_function_key_number(key)) return (ushort)(0xF703 + n);
	switch (key)
	{
		case TAB: return 0x09;
		case ENTER: return 0x0D;
		case ESCAPE: return 0x1B;
		case BACKSPACE: return 0x7F;
		case ARROW_UP: return 0xF700;
		case ARROW_DOWN: return 0xF701;
		case ARROW_LEFT: return 0xF702;
		case ARROW_RIGHT: return 0xF703;
		case INSERT: return 0xF727;
		case DELETE: return 0xF728;
		case HOME: return 0xF729;
		case END: return 0xF72B;
		case PAGE_UP: return 0xF72C;
		case PAGE_DOWN: return 0xF72D;
		default: return NOT_FOUND~;
	}
}

<*
 The lowercase character that a letter or digit key types without modifiers (Rust: `KeyExt::unmodified_char`).
 @return? NOT_FOUND
*>
fn ushort? cef_unmodified_char(Key key)
{
	char c = cef_ascii_alphanumeric(key)!;
	return (ushort)(c >= 'A' && c <= 'Z' ? c + 32 : c);
}

// ---------------------------------------------------------------------------------------------------------------------
// Open browsers (runtime/open_browsers.rs)

<*
 Counts the browsers between CEF's `on_after_created` and `on_before_close` (Rust: `OpenBrowsers`). The callbacks
 run on egui's thread here (CEF's external message pump), so the count needs no lock.
*>
struct OpenBrowsers
{
	int count;
}

fn void OpenBrowsers.opened(&self) => self.count++;
fn void OpenBrowsers.closed(&self) => self.count--;

<*
 Run `pump` until every browser is closed (Rust: `OpenBrowsers::wait_until_closed`). An external message pump must
 run on the waiting thread so CEF can deliver the close callbacks. Gives up after `give_up_after` seconds (C3
 addition: Rust waits forever and only warns, after `warn_after`).
*>
fn void OpenBrowsers.wait_until_closed(&self, PumpFn pump, void* user, double warn_after, double give_up_after = 30)
{
	Clock start = clock::now();
	bool warned;
	while (self.count > 0)
	{
		double elapsed = start.mark().to_sec();
		if (!warned && elapsed >= warn_after)
		{
			io::eprintfn("egui_webview: CEF shutdown is still waiting for browsers to close after %.1fs (%d open)", warn_after, self.count);
			warned = true;
		}
		if (elapsed >= give_up_after) return;
		pump(user);
	}
}

<* What `OpenBrowsers.wait_until_closed` runs while it waits. *>
alias PumpFn = fn void(void* user);
