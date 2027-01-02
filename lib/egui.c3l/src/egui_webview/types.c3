<*
 The data types of egui_webview: the source code newtypes (code.rs), what to load (`WebViewSource`), the events and
 status of a page (`WebViewEvent`, `PageStatus`, page_status.rs), why a page failed (page_error.rs), how much a page
 is trusted (trust.rs), the `<iframe>` backend's error (web_error.rs) and the backend choice (`WebBackend`).
*>
module egui_webview;
import egui, std::io, std::core::string, std::encoding::base64, std::core::env;

// ---------------------------------------------------------------------------
// code.rs: newtypes for source code in the languages of the web

<*
 A CSS style sheet (Rust: `Css(pub String)`). Convert from a string with a cast, `(Css)"body { color: red }"`
 (Rust: `From<&str>`); it converts back to `String` implicitly (Rust: `AsRef<str>`). Borrowed unless documented.
*>
typedef Css = inline String;

<*
 JavaScript source code (Rust: `JavaScript(pub String)`). Convert from a string with a cast,
 `(JavaScript)"alert(1)"` (Rust: `From<&str>`). Borrowed unless documented.
*>
typedef JavaScript = inline String;

// ---------------------------------------------------------------------------
// WebViewSource

<* The variants of `WebViewSource`. *>
enum WebViewSourceKind : char
{
	<* An HTML document, given as its source text. Rust: `WebViewSource::Html`. *>
	HTML,
	<* The URL of a page. Rust: `WebViewSource::Url`. *>
	URL,
}

<*
 What should the webview load? Rust: `egui_webview::WebViewSource` (an enum with data: `kind` says which field is
 set). Owns nothing by itself: the creator decides (`copy` / `free` take the allocator).
*>
struct WebViewSource
{
	WebViewSourceKind kind;
	<* The HTML source text, for `HTML`. *>
	String html_;
	<* The URL, for `URL`. *>
	Url url_;
}

<*
 The HTML source if this is `HTML` (Rust: `WebViewSource::html`).
 @return? NOT_FOUND : "a URL source (Rust `None`)"
*>
fn String? WebViewSource.html(&self) => self.kind == HTML ? self.html_ : NOT_FOUND~;
<*
 The URL if this is `URL` (C3 addition, the counterpart of `html`).
 @return? NOT_FOUND : "an HTML source"
*>
fn Url? WebViewSource.url(&self) => self.kind == URL ? self.url_ : NOT_FOUND~;
<* Same source? (Rust: `PartialEq`). *>
fn bool WebViewSource.eq(&self, WebViewSource* other)
{
	if (self.kind != other.kind) return false;
	return self.kind == HTML ? self.html_ == other.html_ : self.url_.eq(&other.url_);
}
<* A copy owned by `allocator` (Rust: `Clone`). *>
fn WebViewSource WebViewSource.copy(&self, Allocator allocator)
{
	if (self.kind == HTML) return { .kind = HTML, .html_ = self.html_.copy(allocator) };
	return { .kind = URL, .url_ = self.url_.copy(allocator) };
}
<* Release a copy made with `allocator`. *>
fn void WebViewSource.free(&self, Allocator allocator)
{
	if (self.html_.ptr) alloc::free(allocator, self.html_.ptr);
	self.url_.free(allocator);
	*self = {};
}
<* Rust: `Debug`. *>
fn sz? WebViewSource.to_format(&self, Formatter* f) @dynamic
{
	if (self.kind == HTML) return f.printf("Html(%d bytes)", self.html_.len);
	return f.printf("Url(%s)", self.url_.serialization);
}

<*
 A `data:text/html;charset=utf-8;base64,` URL holding `html` (crate-private in Rust: `backend::html_data_url`).
 Unlike loading an HTML string directly, it makes a history entry that WebKit can go back to.
*>
fn String html_data_url(Allocator allocator, String html)
{
	@pool()
	{
		String encoded = base64::encode(tmem, html);
		return string::format(allocator, "data:text/html;charset=utf-8;base64,%s", encoded);
	};
}

module egui_webview::web_view_source;
import egui_webview;

<* An HTML document, given as its source text (Rust: `WebViewSource::Html`). `html` is borrowed. *>
fn WebViewSource html(String html) => { .kind = HTML, .html_ = html };
<* The URL of a page (Rust: `WebViewSource::Url`, `From<Url>`). `url` is borrowed. *>
fn WebViewSource url(Url url) => { .kind = URL, .url_ = url };

module egui_webview;
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list;

// ---------------------------------------------------------------------------
// CommandKind

<* What the page was asked to do (Rust: `egui_webview::CommandKind`), in a `COMMAND_FAILED` event. *>
enum CommandKind : char
{
	<* Navigate back, via `WebViewInstance.back` or `web_view::back`. *>
	BACK,
	<* Run a script, via `WebViewInstance.evaluate_script` or `web_view::evaluate_script`. *>
	EVALUATE_SCRIPT,
	<* Navigate forward, via `WebViewInstance.forward` or `web_view::forward`. *>
	FORWARD,
	<* Load a source, via `load` on either type, a new source on a `WebView`, or the error page's "Try again" button. *>
	LOAD,
	<* Reload, via `reload` on either type, or the error page's "Reload" button. *>
	RELOAD,
	<* Change trust, via `WebViewInstance.set_trust` or a new trust on a `WebView`. *>
	SET_TRUST,
	<* Work the webview does on its own, such as placing the page, moving focus, or applying egui's style, theme or zoom. *>
	INTERNAL,
}

// ---------------------------------------------------------------------------
// page_error.rs

<* What went wrong when a page failed to load. It means the same for every engine. Rust: `PageLoadErrorKind`. *>
enum PageLoadErrorKind : char
{
	<* The server's certificate is invalid, such as when it has expired. *>
	CERTIFICATE,
	<* The connection to the server failed, or the server closed it. *>
	CONNECTION_FAILED,
	<* The server's host name has no address, such as from a URL typo. *>
	NAME_NOT_RESOLVED,
	<* The device has no network connection. *>
	OFFLINE,
	<* The server took too long to respond. *>
	TIMED_OUT,
	<* Any other failure. See `PageLoadError.message` for details. *>
	OTHER,
}

<* Why a page failed to load. Rust: `PageLoadError`. *>
struct PageLoadError
{
	<* What went wrong. It means the same for every engine. *>
	PageLoadErrorKind kind;
	<*
	 The engine's own description of the failure, meant for people to read. Its form depends on the engine (such as
	 WebView2's `HOST_NAME_NOT_RESOLVED (13)`), and it is empty if the engine provides none.
	*>
	String message;
}

<* The summary of each kind (Rust: the `Display` text of the kind). *>
fn String PageLoadErrorKind.summary(self)
{
	switch (self)
	{
		case CERTIFICATE: return "The server's certificate is not valid";
		case CONNECTION_FAILED: return "The connection to the server failed";
		case NAME_NOT_RESOLVED: return "Could not find the server's address";
		case OFFLINE: return "There is no network connection";
		case TIMED_OUT: return "The server took too long to answer";
		case OTHER: return "The page failed to load";
	}
}
<* Rust: `Display for PageLoadError`: the kind's summary, then `: message` if there is one. *>
fn sz? PageLoadError.to_format(&self, Formatter* f) @dynamic
{
	if (!self.message.len) return f.print(self.kind.summary());
	return f.printf("%s: %s", self.kind.summary(), self.message);
}
<* Rust: `PartialEq`. *>
fn bool PageLoadError.eq(&self, PageLoadError* other) => self.kind == other.kind && self.message == other.message;
<* A copy owned by `allocator` (Rust: `Clone`). *>
fn PageLoadError PageLoadError.copy(&self, Allocator allocator) => { self.kind, self.message.copy(allocator) };
<* Release a copy made with `allocator`. *>
fn void PageLoadError.free(&self, Allocator allocator)
{
	if (self.message.ptr) alloc::free(allocator, self.message.ptr);
	*self = {};
}

<* How a page's process ended. Rust: `PageCrashKind`. *>
enum PageCrashKind : char
{
	<* The process exited with an error code. *>
	ABNORMAL_EXIT,
	<* The process crashed, for example with a segmentation fault. *>
	CRASHED,
	<* On Windows, the OS ended the process because its code failed an integrity check. *>
	INTEGRITY_FAILURE,
	<* Something external ended the process, such as a signal or a user in a task manager. *>
	KILLED,
	<* The process never started. *>
	LAUNCH_FAILED,
	<* The process ran out of memory. Some platforms report `CRASHED` instead. *>
	OUT_OF_MEMORY,
	<* The engine gave a reason this crate doesn't recognize. *>
	OTHER,
}

<* Why a page's process ended. Rust: `PageCrashError`. *>
struct PageCrashError
{
	<* How the process ended. *>
	PageCrashKind kind;
	<*
	 The engine's own human-readable description of the exit (for example a signal name and code). The format depends
	 on the engine, and it is empty for engines that provide none.
	*>
	String message;
}

<* The phrase of each kind, after "The page's process ". *>
fn String PageCrashKind.phrase(self)
{
	switch (self)
	{
		case ABNORMAL_EXIT: return "exited with an error";
		case CRASHED: return "crashed";
		case INTEGRITY_FAILURE: return "failed a code integrity check";
		case KILLED: return "was killed";
		case LAUNCH_FAILED: return "failed to start";
		case OUT_OF_MEMORY: return "ran out of memory";
		case OTHER: return "ended";
	}
}
<* Rust: `Display for PageCrashError`: "The page's process <phrase>", then `: message` if there is one. *>
fn sz? PageCrashError.to_format(&self, Formatter* f) @dynamic
{
	if (!self.message.len) return f.printf("The page's process %s", self.kind.phrase());
	return f.printf("The page's process %s: %s", self.kind.phrase(), self.message);
}
<* Rust: `PartialEq`. *>
fn bool PageCrashError.eq(&self, PageCrashError* other) => self.kind == other.kind && self.message == other.message;
<* A copy owned by `allocator` (Rust: `Clone`). *>
fn PageCrashError PageCrashError.copy(&self, Allocator allocator) => { self.kind, self.message.copy(allocator) };
<* Release a copy made with `allocator`. *>
fn void PageCrashError.free(&self, Allocator allocator)
{
	if (self.message.ptr) alloc::free(allocator, self.message.ptr);
	*self = {};
}

// ---------------------------------------------------------------------------
// WebViewEvent

<* The variants of `WebViewEvent`. *>
enum WebViewEventKind : char
{
	<* A page started loading (`url`). *>
	LOADING,
	<* A page finished loading (`url`). *>
	LOADED,
	<*
	 A page failed to load (`url`, `load_error`), such as when its server can't be reached. No `LOADED` follows.
	 Sent by the CEF, macOS and Windows backends only.
	*>
	LOAD_FAILED,
	<* The process running the page ended (`crash_error`), for example from a crash or running out of memory. *>
	CRASHED,
	<*
	 The page asked for a new window (`url`, `user_gesture`) via `window.open` or `target="_blank"`. The webview opens
	 nothing and doesn't navigate. `user_gesture` is always true on macOS.
	*>
	NEW_WINDOW_REQUESTED,
	<* A string sent by the page (`message`) with `window.ipc.postMessage(text)`. *>
	MESSAGE,
	<*
	 A page action requested by the app failed (`command`, `error`, `error_message`), such as
	 `WebViewInstance.back` when there is nothing to go back to.
	*>
	COMMAND_FAILED,
}

<*
 Events returned by the webview. Rust: `egui_webview::WebViewEvent` (an enum with data: `kind` says which fields are
 set). The strings are owned by whoever made the event: events from `WebViewInstance.ui` / `WebView.show` live in
 the frame allocator, until the end of the pass.
*>
struct WebViewEvent
{
	WebViewEventKind kind;
	<* The page's URL, for `LOADING`, `LOADED`, `LOAD_FAILED` and `NEW_WINDOW_REQUESTED`. *>
	Url url;
	<* Why the load failed, for `LOAD_FAILED`. *>
	PageLoadError load_error;
	<* Why the process ended, for `CRASHED`. *>
	PageCrashError crash_error;
	<* Whether a user action asked for the window, for `NEW_WINDOW_REQUESTED`. *>
	bool user_gesture;
	<* The text the page sent, for `MESSAGE`. *>
	String message;
	<* The command that failed, for `COMMAND_FAILED`. *>
	CommandKind command;
	<* Why it failed, for `COMMAND_FAILED` (Rust: `error: Error`). *>
	Error error;
	<* What the engine said about the failure, for `COMMAND_FAILED` (Rust: the data of `Error::Backend`). *>
	String error_message;
}

<* A copy owned by `allocator` (Rust: `Clone`). *>
fn WebViewEvent WebViewEvent.copy(&self, Allocator allocator)
{
	WebViewEvent e = *self;
	e.url = self.url.copy(allocator);
	e.load_error = self.load_error.copy(allocator);
	e.crash_error = self.crash_error.copy(allocator);
	e.message = self.message.copy(allocator);
	e.error_message = self.error_message.copy(allocator);
	return e;
}
<* Release a copy made with `allocator`. *>
fn void WebViewEvent.free(&self, Allocator allocator)
{
	self.url.free(allocator);
	self.load_error.free(allocator);
	self.crash_error.free(allocator);
	if (self.message.ptr) alloc::free(allocator, self.message.ptr);
	if (self.error_message.ptr) alloc::free(allocator, self.error_message.ptr);
	*self = {};
}
<* Rust: `Debug`. *>
fn sz? WebViewEvent.to_format(&self, Formatter* f) @dynamic
{
	switch (self.kind)
	{
		case LOADING: return f.printf("Loading { url: %s }", self.url.serialization);
		case LOADED: return f.printf("Loaded { url: %s }", self.url.serialization);
		case LOAD_FAILED: return f.printf("LoadFailed { url: %s, error: %s }", self.url.serialization, self.load_error);
		case CRASHED: return f.printf("Crashed { error: %s }", self.crash_error);
		case NEW_WINDOW_REQUESTED: return f.printf("NewWindowRequested { url: %s, user_gesture: %s }", self.url.serialization, self.user_gesture);
		case MESSAGE: return f.printf("Message(%s)", self.message);
		case COMMAND_FAILED: return f.printf("CommandFailed { command: %s, error: %s %s }", self.command, self.error, self.error_message);
	}
}

module egui_webview::web_view_event;
import egui_webview;

<* `LOADING` (Rust: `WebViewEvent::Loading { url }`). Borrows `url`. *>
fn WebViewEvent loading(Url url) => { .kind = LOADING, .url = url };
<* `LOADED` (Rust: `WebViewEvent::Loaded { url }`). Borrows `url`. *>
fn WebViewEvent loaded(Url url) => { .kind = LOADED, .url = url };
<* `LOAD_FAILED` (Rust: `WebViewEvent::LoadFailed { url, error }`). Borrows its arguments. *>
fn WebViewEvent load_failed(Url url, PageLoadError error) => { .kind = LOAD_FAILED, .url = url, .load_error = error };
<* `CRASHED` (Rust: `WebViewEvent::Crashed { error }`). Borrows `error`. *>
fn WebViewEvent crashed(PageCrashError error) => { .kind = CRASHED, .crash_error = error };
<* `NEW_WINDOW_REQUESTED` (Rust: `WebViewEvent::NewWindowRequested { url, user_gesture }`). Borrows `url`. *>
fn WebViewEvent new_window_requested(Url url, bool user_gesture) => { .kind = NEW_WINDOW_REQUESTED, .url = url, .user_gesture = user_gesture };
<* `MESSAGE` (Rust: `WebViewEvent::Message(text)`). Borrows `text`. *>
fn WebViewEvent message(String text) => { .kind = MESSAGE, .message = text };
<* `COMMAND_FAILED` (Rust: `WebViewEvent::CommandFailed { command, error }`). Borrows `error_message`. *>
fn WebViewEvent command_failed(CommandKind command, Error error, String error_message = "")
	=> { .kind = COMMAND_FAILED, .command = command, .error = error, .error_message = error_message };

module egui_webview;
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list;

// ---------------------------------------------------------------------------
// PageStatus

<* The variants of `PageStatus`. *>
enum PageStatusKind : char
{
	<* No document has started to load (the default, for a new page and a `WebView` with no page). *>
	STARTING,
	<* A document is loading (`url`). *>
	LOADING,
	<* A document finished loading (`url`). *>
	LOADED,
	<* The latest load failed (`url`, `load_error`), so the page has no document. *>
	LOAD_FAILED,
	<* The process that runs the page ended (`crash_error`), and the page is gone. *>
	CRASHED,
}

<*
 What a page is doing now. Rust: `egui_webview::PageStatus` (an enum with data). The zero value is `STARTING`
 (Rust: `Default`). Owned by whoever holds it (`copy` / `free` take the allocator).
*>
struct PageStatus
{
	PageStatusKind kind;
	<* The URL of the document (`LOADING`, `LOADED`), or the URL that failed to load (`LOAD_FAILED`). *>
	Url url;
	<* Why the load failed (`LOAD_FAILED`). *>
	PageLoadError load_error;
	<* Why the process ended (`CRASHED`). *>
	PageCrashError crash_error;
}

<* Rust: `PartialEq`. *>
fn bool PageStatus.eq(&self, PageStatus* other)
{
	if (self.kind != other.kind) return false;
	switch (self.kind)
	{
		case STARTING: return true;
		case LOADING:
		case LOADED: return self.url.eq(&other.url);
		case LOAD_FAILED: return self.url.eq(&other.url) && self.load_error.eq(&other.load_error);
		case CRASHED: return self.crash_error.eq(&other.crash_error);
	}
}
<* A copy owned by `allocator` (Rust: `Clone`). *>
fn PageStatus PageStatus.copy(&self, Allocator allocator)
	=> { self.kind, self.url.copy(allocator), self.load_error.copy(allocator), self.crash_error.copy(allocator) };
<* Release a copy made with `allocator`. *>
fn void PageStatus.free(&self, Allocator allocator)
{
	self.url.free(allocator);
	self.load_error.free(allocator);
	self.crash_error.free(allocator);
	*self = {};
}
<* Rust: `Debug`. *>
fn sz? PageStatus.to_format(&self, Formatter* f) @dynamic
{
	switch (self.kind)
	{
		case STARTING: return f.print("Starting");
		case LOADING: return f.printf("Loading { url: %s }", self.url.serialization);
		case LOADED: return f.printf("Loaded { url: %s }", self.url.serialization);
		case LOAD_FAILED: return f.printf("LoadFailed { url: %s, error: %s }", self.url.serialization, self.load_error);
		case CRASHED: return f.printf("Crashed { error: %s }", self.crash_error);
	}
}

<*
 Fold `event` into the status (crate-private in Rust: `PageStatus::update`): load and crash events replace the
 whole status (copied with `allocator`, which owns the status), the others leave it unchanged.
*>
fn void PageStatus.update(&self, Allocator allocator, WebViewEvent* event)
{
	PageStatus next;
	switch (event.kind)
	{
		case LOADING: next = { .kind = LOADING, .url = event.url };
		case LOADED: next = { .kind = LOADED, .url = event.url };
		case LOAD_FAILED: next = { .kind = LOAD_FAILED, .url = event.url, .load_error = event.load_error };
		case CRASHED: next = { .kind = CRASHED, .crash_error = event.crash_error };
		default: return;
	}
	PageStatus copy = next.copy(allocator);
	self.free(allocator);
	*self = copy;
}

// ---------------------------------------------------------------------------
// trust.rs

<*
 How much the app trusts a page (Rust: `egui_webview::PageTrust`, default `ISOLATED`). It applies to every source of
 a page and to every page that page navigates to. Set it with `WebViewInstance.set_trust` or `WebView.trust`.

 Only the web backend uses trust. Natively, the engine keeps every page apart from the app regardless of trust.
*>
enum PageTrust : char
{
	<*
	 For a page from any source, such as a URL a user typed or HTML that came with a file. It runs in a sandbox with
	 its own unique origin and has no cookies or storage. Only `http` and `https` URLs load.
	*>
	ISOLATED,
	<*
	 For another site's URL that should behave as it does in a browser tab. It runs in the `ISOLATED` sandbox but keeps
	 its URL's origin, so it has cookies and storage. Only `http` and `https` URLs load.
	*>
	OWN_ORIGIN,
	<* For a page the app chose itself, such as its own documentation. It has no sandbox, and any URL can load. *>
	FULL,
}

<*
 The `sandbox` attribute of the `<iframe>` of a page with this trust (crate-private in Rust, web only).
 @return? NOT_FOUND : "FULL: no sandbox"
*>
fn String? PageTrust.sandbox(self)
{
	switch (self)
	{
		case ISOLATED: return "allow-scripts allow-forms allow-popups allow-modals";
		case OWN_ORIGIN: return "allow-scripts allow-forms allow-popups allow-modals allow-same-origin";
		case FULL: return NOT_FOUND~;
	}
}

<*
 Check that a page with this trust may load `url` (crate-private in Rust, web only): sandboxed pages only load
 `http` and `https` URLs.
 @return? UNSUPPORTED_SCHEME
*>
fn void? PageTrust.check_url(self, Url* url)
{
	if (self == FULL) return;
	String scheme = url.scheme();
	if (scheme != "http" && scheme != "https") return UNSUPPORTED_SCHEME~;
}

// ---------------------------------------------------------------------------
// web_error.rs

<* The variants of `WebError`. *>
enum WebErrorKind : char
{
	<* The `eframe::EmbeddedViews` aren't attached to a canvas, so there's nowhere to put the page. *>
	NO_CANVAS,
	<* The app doesn't run in a `window`, as in a web worker. *>
	NO_WINDOW,
	<* The `window` has no `document`. *>
	NO_DOCUMENT,
	<* The `<iframe>` has no page to run a script in. *>
	NO_PAGE,
	<* The browser threw an exception (`name`, `message`). *>
	EXCEPTION,
}

<*
 An error of the `<iframe>` backend (Rust: `egui_webview::WebError`, returned inside `Error::Backend`). The web
 backend is not ported; the type is kept for its `Display` text.
*>
struct WebError
{
	WebErrorKind kind;
	<* The exception name, such as `SecurityError`; empty if the thrown value isn't an `Error` object. *>
	String name;
	<* The error's message, or the thrown value if it isn't an `Error` object. *>
	String message;
}

<* Rust: `Display for WebError`. *>
fn sz? WebError.to_format(&self, Formatter* f) @dynamic
{
	switch (self.kind)
	{
		case NO_CANVAS: return f.print("The embedded views aren't attached to a canvas");
		case NO_WINDOW: return f.print("No window");
		case NO_DOCUMENT: return f.print("No document");
		case NO_PAGE: return f.print("The iframe has no page");
		case EXCEPTION:
			if (!self.name.len) return f.print(self.message);
			return f.printf("%s: %s", self.name, self.message);
	}
}

// ---------------------------------------------------------------------------
// WebBackend

<* The backends `webview_instance::new` chooses from. Rust: `egui_webview::WebBackend`. *>
enum WebBackend : char
{
	<* The platform's own webview in an embedded view: WebView2 on Windows, WKWebView on macOS, WebKitGTK on Linux. *>
	PLATFORM,
	<* Renders the page off screen using CEF, painted as an egui texture (native targets only, as in Rust: not on wasm32). *>
	CEF,
}

module egui_webview::web_backend;
import egui_webview, std::os::env;

<* The environment variable that overrides `FOR_TARGET` at run time. It accepts only the value `cef`. *>
const String ENV_VAR = "EGUI_WEBVIEW_BACKEND";
<* The backend chosen at compile time for the target platform and enabled features. *>
const WebBackend FOR_TARGET = PLATFORM;

WebBackend g_current @local;
bool g_has_current @local;

<*
 The backend that `webview_instance::new` and `WebViews` use for new pages (Rust: `WebBackend::current`): `FOR_TARGET`
 unless `EGUI_WEBVIEW_BACKEND` is `cef`. It does not say whether the backend is in the build. The variable is read
 once.
*>
fn WebBackend current()
{
	if (g_has_current) return g_current;
	g_current = FOR_TARGET;
	@pool()
	{
		if (try value = env::get_var(tmem, ENV_VAR))
		{
			if (value == "cef") g_current = CEF;
		}
	};
	g_has_current = true;
	return g_current;
}
