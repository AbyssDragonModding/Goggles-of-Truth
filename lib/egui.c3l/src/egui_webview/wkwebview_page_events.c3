<*
 How WKWebView's navigation errors become `WebViewEvent`s (the macOS side of wry's page events). Plain logic, so it
 is built and tested on every platform; `macos.c3` calls it.
*>
module egui_webview;
import std::core::string;

<* `NSURLErrorCancelled`: a navigation replaced by another one, or stopped. Not reported. *>
const long NSURL_ERROR_CANCELLED = -999;
<* `WebKitErrorFrameLoadInterruptedByPolicyChange`: a navigation the page turned into a download or a new window. *>
const long WEBKIT_ERROR_FRAME_LOAD_INTERRUPTED = 102;

<* The `PageLoadErrorKind` of an `NSURLErrorDomain` error code. *>
fn PageLoadErrorKind wkwebview_load_error_kind(long code)
{
	switch (code)
	{
		case -1003: // NSURLErrorCannotFindHost
		case -1006: // NSURLErrorDNSLookupFailed
			return NAME_NOT_RESOLVED;
		case -1004: // NSURLErrorCannotConnectToHost
		case -1005: // NSURLErrorNetworkConnectionLost
			return CONNECTION_FAILED;
		case -1009: // NSURLErrorNotConnectedToInternet
			return OFFLINE;
		case -1001: // NSURLErrorTimedOut
			return TIMED_OUT;
		case -1200: // NSURLErrorSecureConnectionFailed
		case -1201: // NSURLErrorServerCertificateHasBadDate
		case -1202: // NSURLErrorServerCertificateUntrusted
		case -1203: // NSURLErrorServerCertificateHasUnknownRoot
		case -1204: // NSURLErrorServerCertificateNotYetValid
			return CERTIFICATE;
		default:
			return OTHER;
	}
}

<*
 The event of a failed WKWebView navigation (`didFailProvisionalNavigation` / `didFailNavigation`), with the
 error's description and code as the message, allocated with `allocator`.
 @return? NOT_FOUND : "a canceled or interrupted navigation, which is not reported"
*>
fn WebViewEvent? wkwebview_load_failed_event(Allocator allocator, Url url, long code, String description)
{
	if (code == NSURL_ERROR_CANCELLED || code == WEBKIT_ERROR_FRAME_LOAD_INTERRUPTED) return NOT_FOUND~;
	String message = description.len ? string::format(allocator, "%s (%d)", description, code) : string::format(allocator, "NSURLError %d", code);
	return web_view_event::load_failed(url.copy(allocator), { wkwebview_load_error_kind(code), message });
}
