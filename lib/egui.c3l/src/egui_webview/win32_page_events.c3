<*
 How WebView2's navigation and process events become `WebViewEvent`s (win32/page_events.rs). Plain logic, built on
 every target so its tests run everywhere; the COM side is in win32.c3.
*>
module egui_webview;
import egui, std::io, std::core::string;

<* `COREWEBVIEW2_WEB_ERROR_STATUS` values. *>
const int WEB_ERROR_STATUS_UNKNOWN = 0;
const int WEB_ERROR_STATUS_OPERATION_CANCELED = 14;

<* The names of the `COREWEBVIEW2_WEB_ERROR_STATUS` values, by value. *>
const String[*] WEB_ERROR_STATUS_NAMES @private = {
	"UNKNOWN",
	"CERTIFICATE_COMMON_NAME_IS_INCORRECT",
	"CERTIFICATE_EXPIRED",
	"CLIENT_CERTIFICATE_CONTAINS_ERRORS",
	"CERTIFICATE_REVOKED",
	"CERTIFICATE_IS_INVALID",
	"SERVER_UNREACHABLE",
	"TIMEOUT",
	"ERROR_HTTP_INVALID_SERVER_RESPONSE",
	"CONNECTION_ABORTED",
	"CONNECTION_RESET",
	"DISCONNECTED",
	"CANNOT_CONNECT",
	"HOST_NAME_NOT_RESOLVED",
	"OPERATION_CANCELED",
	"REDIRECT_FAILED",
	"UNEXPECTED_ERROR",
	"VALID_AUTHENTICATION_CREDENTIALS_REQUIRED",
	"VALID_PROXY_AUTHENTICATION_REQUIRED",
};

<* The `PageLoadErrorKind` of a WebView2 web error status (Rust: `load_error`'s table). *>
fn PageLoadErrorKind webview2_load_error_kind(int status)
{
	switch (status)
	{
		case 12: // CANNOT_CONNECT
		case 9:  // CONNECTION_ABORTED
		case 10: // CONNECTION_RESET
		case 6:  // SERVER_UNREACHABLE
			return CONNECTION_FAILED;
		case 1:  // CERTIFICATE_COMMON_NAME_IS_INCORRECT
		case 2:  // CERTIFICATE_EXPIRED
		case 5:  // CERTIFICATE_IS_INVALID
		case 4:  // CERTIFICATE_REVOKED
			return CERTIFICATE;
		case 11: // DISCONNECTED
			return OFFLINE;
		case 13: // HOST_NAME_NOT_RESOLVED
			return NAME_NOT_RESOLVED;
		case 7:  // TIMEOUT
			return TIMED_OUT;
		default:
			return OTHER;
	}
}

<*
 The `PageLoadError` of a WebView2 web error status (Rust: `load_error`): the kind, and the status's name without its
 `COREWEBVIEW2_WEB_ERROR_STATUS_` prefix and its code, such as `HOST_NAME_NOT_RESOLVED (13)`, as the message.
 The message is allocated with `allocator`.
*>
fn PageLoadError webview2_load_error(Allocator allocator, int status)
{
	String message = status >= 0 && status < WEB_ERROR_STATUS_NAMES.len
		? string::format(allocator, "%s (%d)", WEB_ERROR_STATUS_NAMES[status], status)
		: string::format(allocator, "WebView2 error status %d", status);
	return { webview2_load_error_kind(status), message };
}

<*
 The event at the end of a load of `url` (Rust: `load_end_event`), with its strings allocated with `allocator`.
 A load that succeeded, or that the server answered with an HTTP error page (status 400 or more), is `LOADED`. A load
 replaced by another or turned into a download (`OPERATION_CANCELED`) reports nothing. Anything else is `LOAD_FAILED`.
 @return? NOT_FOUND : "nothing to report"
*>
fn WebViewEvent? webview2_load_end_event(Allocator allocator, Url url, bool is_success, int web_error_status, int http_status_code)
{
	if (is_success || http_status_code >= 400) return web_view_event::loaded(url.copy(allocator));
	if (web_error_status == WEB_ERROR_STATUS_OPERATION_CANCELED) return NOT_FOUND~;
	return web_view_event::load_failed(url.copy(allocator), webview2_load_error(allocator, web_error_status));
}

<* `COREWEBVIEW2_PROCESS_FAILED_KIND` values. *>
const int PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED = 0;
const int PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED = 1;

<* The `PageCrashKind` of a `COREWEBVIEW2_PROCESS_FAILED_REASON` (Rust: `crash_kind`). *>
fn PageCrashKind webview2_crash_kind(int reason)
{
	switch (reason)
	{
		case 3: return CRASHED;       // CRASHED
		case 4: return LAUNCH_FAILED; // LAUNCH_FAILED
		case 5: return OUT_OF_MEMORY; // OUT_OF_MEMORY
		case 2: return KILLED;        // TERMINATED
		default: return OTHER;
	}
}

<*
 The `CRASHED` event of a WebView2 process failure (Rust: the `ProcessFailed` handler), with its message allocated
 with `allocator`. Only the browser and render processes exiting end the page.
 @return? NOT_FOUND : "another kind of failure (an unresponsive renderer, a GPU process, ...)"
*>
fn WebViewEvent? webview2_crash_event(Allocator allocator, int failed_kind, bool has_reason, int reason, int exit_code)
{
	PageCrashKind kind = has_reason ? webview2_crash_kind(reason) : OTHER;
	String message;
	switch (failed_kind)
	{
		case PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED:
			message = has_reason
				? string::format(allocator, "the WebView2 browser process exited with code %d; the webview must be created again", exit_code)
				: string::format(allocator, "the WebView2 browser process exited; the webview must be created again");
		case PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED:
			message = has_reason ? string::format(allocator, "exit code %d", exit_code) : "".copy(allocator);
		default:
			return NOT_FOUND~;
	}
	return web_view_event::crashed({ kind, message });
}
