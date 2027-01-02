<*
 How WebKitGTK's load errors and process terminations become `WebViewEvent`s (the Linux side of the page events).
 Plain logic, so it is built and tested on every platform; `gtk.c3` calls it.
*>
module egui_webview;
import std::core::string;

<* `WEBKIT_NETWORK_ERROR_CANCELLED` (domain `WebKitNetworkError`): a load replaced by another one. Not reported. *>
const int WEBKIT_NETWORK_ERROR_CANCELLED = 302;
<* `WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE` (domain `WebKitPolicyError`). Not reported. *>
const int WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED = 102;

<* The `PageLoadErrorKind` of a GError of a WebKitGTK `load-failed` signal (its domain's name and its code). *>
fn PageLoadErrorKind webkitgtk_load_error_kind(String domain, int code)
{
	switch (domain)
	{
		case "g-resolver-error-quark":
			return NAME_NOT_RESOLVED;
		case "g-tls-error-quark":
			return CERTIFICATE;
		case "g-io-error-quark":
			switch (code)
			{
				case 24: return TIMED_OUT;          // G_IO_ERROR_TIMED_OUT
				case 37: return OFFLINE;            // G_IO_ERROR_NETWORK_UNREACHABLE
				case 38:                            // G_IO_ERROR_HOST_UNREACHABLE
				case 39:                            // G_IO_ERROR_CONNECTION_REFUSED
				case 44:                            // G_IO_ERROR_BROKEN_PIPE
				case 46:                            // G_IO_ERROR_CONNECTION_CLOSED
					return CONNECTION_FAILED;
				default: return OTHER;
			}
		default:
			return OTHER;
	}
}

<*
 The event of a WebKitGTK `load-failed` signal, with the error's message, domain and code as the message, allocated
 with `allocator`.
 @return? NOT_FOUND : "a canceled or interrupted load, which is not reported"
*>
fn WebViewEvent? webkitgtk_load_failed_event(Allocator allocator, Url url, String domain, int code, String message)
{
	if (domain == "WebKitNetworkError" && code == WEBKIT_NETWORK_ERROR_CANCELLED) return NOT_FOUND~;
	if (domain == "WebKitPolicyError" && code == WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED) return NOT_FOUND~;
	String text = string::format(allocator, "%s (%s %d)", message, domain, code);
	return web_view_event::load_failed(url.copy(allocator), { webkitgtk_load_error_kind(domain, code), text });
}

<* The `PageCrashKind` of a `WebKitWebProcessTerminationReason`. *>
fn PageCrashKind webkitgtk_crash_kind(int reason)
{
	switch (reason)
	{
		case 0: return CRASHED;        // WEBKIT_WEB_PROCESS_CRASHED
		case 1: return OUT_OF_MEMORY;  // WEBKIT_WEB_PROCESS_EXCEEDED_MEMORY_LIMIT
		case 2: return KILLED;         // WEBKIT_WEB_PROCESS_TERMINATED_BY_API
		default: return OTHER;
	}
}
