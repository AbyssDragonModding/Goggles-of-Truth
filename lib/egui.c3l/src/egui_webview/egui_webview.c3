<*
 # `egui_webview`: web pages as egui widgets

 C3 port of the Rust crate egui_webview 0.3.0 (rerun.io, MIT OR Apache-2.0),
 https://github.com/rerun-io/egui_crates.

 ## Usage

 ```c3
 struct MyApp (eframe::App)
 {
 	WebViewInstance webview;
 }

 fn void MyApp.ui(&self, Ui* ui, eframe::Frame* frame) @dynamic
 {
 	central_panel::default_().show_inside(ui, fn (Ui* ui, void* user) {
 		MyApp* app = user;
 		app.webview.ui(ui, ui.available_size());
 	}, self);
 }

 fn void MyApp.output_hook(&self, Context* ctx, FullOutput* output) @dynamic
 {
 	self.webview.place(ctx, output.platform_output.embedded_views);
 }

 fn int main()
 {
 	Runtime runtime = runtime::new(); // first; keep it until run_native returns
 	defer runtime.free();
 	eframe::run_native("My app", native_options::default_(), fn eframe::App?(eframe::CreationContext* cc, void* user) {
 		WebViewSource source = web_view_source::url(url::parse(mem, "https://www.egui.rs")!);
 		MyApp* app = mem::new(MyApp);
 		app.webview = webview_instance::new(mem, &cc.egui_ctx, id::new("page"), &source, cc.embedded_views())!;
 		return app;
 	})!!;
 	return 0;
 }
 ```

 ## Concepts

 **Lifecycle.** Create one `WebViewInstance` and keep it. Call `ui` in each pass where the page should appear, and
 call `place` from `eframe::App.output_hook`.

 **Runtime.** Create a `Runtime` first in `main`, and keep it alive until `eframe::run_native` returns.

 **Embedded view.** The page (WebView2 on Windows, WKWebView on macOS, WebKitGTK on Linux) is a native child view of
 egui's window. egui reserves its rect with an `egui::EmbeddedView`; after each root-viewport pass `place` moves the
 page to that rect. The output tells the backend where egui paints over the page and where egui takes the pointer
 input, so egui windows and popups stay visible and usable over the page.

 **Focus.** Tab and Shift-Tab move focus between egui widgets and the elements inside the page.

 **WebView / WebViews.** If the code showing the page can't keep a `WebViewInstance`, use `WebView` instead. Its pages
 are held by a `WebViews` that the app owns.

 **New windows.** A page's request to open a new window does nothing by itself. The app receives
 `WebViewEvent` `NEW_WINDOW_REQUESTED` and decides what to do.

 **IPC.** A page sends a string to the app with `window.ipc.postMessage(text)`; it arrives as a `MESSAGE` event.

 ## C3 shape of the port

 - Rust's data enums (`WebViewSource`, `WebViewEvent`, `PageStatus`, `PageStyle`, `CefInstallStatus`, `WebError`)
   are tagged structs: a `kind` enum plus the fields of every variant. Constructors are in the lowercase sub-modules
   (`web_view_source::url`, `web_view_event::loading`, ...).
 - `Error` is `fault` (`NO_RUNTIME`, `UNSUPPORTED`, `CEF_NOT_INSTALLED`, `UNSUPPORTED_WINDOW`, `BACKEND`,
   `UNSUPPORTED_SCHEME`). The data Rust keeps in the variants (the backend error, the searched folders, the URL) is
   in the event or response that carries the fault (`WebViewEvent.error_message`, `WebViewResponse.error_message`).
 - `Url` is a small URL record of this port (Rust re-exports the `url` crate): `url::parse`, `as_str`, `scheme`,
   `host_str`.
 - Backends: WebView2 on Windows (COM, loaded at run time from WebView2Loader.dll or the installed Evergreen
   runtime, no SDK needed), WKWebView on macOS (Objective-C runtime; type-checked only), WebKitGTK on Linux
   (libwebkit2gtk loaded at run time; Rust has no Linux system backend, only CEF). CEF and the web `<iframe>` backend
   are not ported: their API is kept and fails with `UNSUPPORTED` / reports `NOT_INSTALLED`.
*>
module egui_webview;
import egui, emath, ecolor, epaint, std::io, std::collections::list;

// ---------------------------------------------------------------------------
// Error

<* No `Runtime` is running on this thread. Never happens on the web. Rust: `Error::NoRuntime`. *>
excuse NO_RUNTIME;
<*
 The build lacks the backend the page needs (CEF, the web `<iframe>` backend, or a platform webview whose library is
 missing at run time, such as WebKitGTK on Linux). Rust: `Error::Unsupported`.
*>
excuse UNSUPPORTED;
<* CEF's files aren't on the machine. Only the CEF backend returns this. Rust: `Error::CefNotInstalled`. *>
excuse CEF_NOT_INSTALLED;
<* The window of `eframe::EmbeddedViews` is not one the backend can display a page in. Rust: `Error::UnsupportedWindow`. *>
excuse UNSUPPORTED_WINDOW;
<* The backend reported an error (see the accompanying message). Rust: `Error::Backend`. *>
excuse BACKEND;
<*
 On the web, only a page with `PageTrust.FULL` can load a URL whose scheme is neither `http` nor `https`.
 Rust: `Error::UnsupportedScheme`.
*>
excuse UNSUPPORTED_SCHEME;
<* A second `Runtime` while one is alive (Rust panics; `runtime::try_new` fails with this instead). *>
excuse RUNTIME_ALIVE;

<*
 An error from creating or using a `WebViewInstance` (Rust: `egui_webview::Error`): one of the faults `NO_RUNTIME`,
 `UNSUPPORTED`, `CEF_NOT_INSTALLED`, `UNSUPPORTED_WINDOW`, `BACKEND`, `UNSUPPORTED_SCHEME`.
*>
alias Error = fault;

<* The text of an `Error` (Rust: `Display for Error`). *>
fn String error_to_string(Error err)
{
	switch (err)
	{
		case NO_RUNTIME: return "No egui_webview::Runtime is running on this thread";
		case UNSUPPORTED: return "This build has no backend for this page";
		case CEF_NOT_INSTALLED: return "CEF is not installed";
		case UNSUPPORTED_WINDOW: return "The window can't show a web page";
		case BACKEND: return "The web engine reported an error";
		case UNSUPPORTED_SCHEME: return "Only a fully trusted page can load this URL";
		default:
			// The faults of the CEF backend, which the web build doesn't have.
			$if env::WASM:
				return "Unknown error";
			$else
				return cef_error_to_string(err) ?? "Unknown error";
			$endif
	}
}

<*
 Whether this build has a backend that can show pages (Rust: `is_supported`): WebView2 on Windows, WKWebView on
 macOS, WebKitGTK on Linux (C3 addition; whether its library is installed is only known when a page is created).
 If not, `webview_instance::new` fails with `UNSUPPORTED`.
*>
fn bool is_supported() => env::WIN32 || env::DARWIN || env::LINUX;

// ---------------------------------------------------------------------------
// Url

<* The input has no scheme (Rust: `url::ParseError::RelativeUrlWithoutBase`). *>
excuse RELATIVE_URL_WITHOUT_BASE;
<* A special URL (such as `https:`) has no host (Rust: `url::ParseError::EmptyHost`). *>
excuse EMPTY_HOST;
<* The URL contains a character it can't (Rust: `url::ParseError::InvalidDomainCharacter`). *>
excuse INVALID_URL_CHARACTER;

<*
 A parsed URL record (Rust: `url::Url`, re-exported by egui_webview). Holds the serialization, with the scheme and
 host in lower case and a `/` path added to a special URL that has none, as the `url` crate does.

 The string is owned by the allocator given to `url::parse` / `copy`; release it with `free(allocator)`.
*>
struct Url
{
	String serialization;
	usz scheme_end; // index of the ':'
}

<* The URL as a string (Rust: `Url::as_str`). *>
fn String Url.as_str(&self) => self.serialization;
<* The scheme, lower case, without the `:` (Rust: `Url::scheme`). *>
fn String Url.scheme(&self) => self.serialization[:self.scheme_end];
<* Does the URL have a `//` authority? *>
fn bool Url.has_authority(&self) => self.serialization.len >= self.scheme_end + 3 && self.serialization[self.scheme_end + 1:2] == "//";

<*
 The host (Rust: `Url::host_str`).
 @return? NOT_FOUND : "the URL has no host"
*>
fn String? Url.host_str(&self)
{
	if (!self.has_authority()) return NOT_FOUND~;
	String rest = self.serialization[self.scheme_end + 3..];
	usz end = rest.len;
	foreach (usz i, c : rest)
	{
		if (c == '/' || c == '?' || c == '#') { end = i; break; }
	}
	String host = rest[:end];
	if (try at = host.rindex_of_char('@')) host = host[at + 1..];
	if (host.len && host[0] != '[')
	{
		if (try colon = host.rindex_of_char(':')) host = host[:colon];
	}
	if (!host.len) return NOT_FOUND~;
	return host;
}

<* Same URL? (Rust: `PartialEq`). *>
fn bool Url.eq(&self, Url* other) => self.serialization == other.serialization;
<* A copy owned by `allocator` (Rust: `Clone`). *>
fn Url Url.copy(&self, Allocator allocator) => { self.serialization.copy(allocator), self.scheme_end };
<* Release the string (allocated with `allocator`). *>
fn void Url.free(&self, Allocator allocator)
{
	if (self.serialization.ptr) alloc::free(allocator, self.serialization.ptr);
	*self = {};
}
<* Rust: `Display for Url`. *>
fn sz? Url.to_format(&self, Formatter* f) @dynamic => f.print(self.serialization);

<* Is this one of the special schemes of the URL standard, whose URLs have a host? *>
fn bool is_special_scheme(String scheme)
{
	switch (scheme)
	{
		case "http":
		case "https":
		case "ws":
		case "wss":
		case "ftp":
			return true;
		default:
			return false;
	}
}

module egui_webview::url;
import egui_webview, std::core::string;

<*
 Parse an absolute URL (Rust: `Url::parse`), allocating the result with `allocator`.
 @return? egui_webview::RELATIVE_URL_WITHOUT_BASE, egui_webview::EMPTY_HOST, egui_webview::INVALID_URL_CHARACTER
*>
fn Url? parse(Allocator allocator, String input)
{
	String s = input.trim();
	if (!s.len || !s[0].is_alpha()) return egui_webview::RELATIVE_URL_WITHOUT_BASE~;
	usz colon = 0;
	foreach (usz i, c : s)
	{
		if (c == ':') { colon = i; break; }
		if (!c.is_alnum() && c != '+' && c != '-' && c != '.') return egui_webview::RELATIVE_URL_WITHOUT_BASE~;
	}
	if (colon == 0) return egui_webview::RELATIVE_URL_WITHOUT_BASE~;
	foreach (c : s) if (c < 0x20 || c == ' ') return egui_webview::INVALID_URL_CHARACTER~;
	DString out;
	out.init(allocator, s.len + 1);
	foreach (c : s[:colon]) out.append_char(c.to_lower());
	out.append_char(':');
	String rest = s[colon + 1..];
	if (egui_webview::is_special_scheme(out.str_view()[:colon]))
	{
		while (rest.len && (rest[0] == '/' || rest[0] == '\\')) rest = rest[1..];
		usz host_end = rest.len;
		foreach (usz i, c : rest)
		{
			if (c == '/' || c == '?' || c == '#' || c == '\\') { host_end = i; break; }
		}
		if (host_end == 0)
		{
			out.free();
			return egui_webview::EMPTY_HOST~;
		}
		out.append("//");
		foreach (c : rest[:host_end]) out.append_char(c.to_lower());
		String tail = rest[host_end..];
		if (!tail.len || tail[0] != '/') out.append_char('/');
		out.append(tail);
	}
	else
	{
		out.append(rest);
	}
	String serialization = out.copy_str(allocator);
	out.free();
	return { serialization, colon };
}
