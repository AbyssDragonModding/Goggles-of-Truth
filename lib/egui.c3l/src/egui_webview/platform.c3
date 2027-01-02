<*
 `platform` (Rust: `egui_webview::platform`, "what only one platform needs") and the choice of the platform backend.
 Windows: win32.c3 (WebView2), macOS: macos.c3 (WKWebView), Linux: gtk.c3 (WebKitGTK). Other targets (the web) have
 no platform backend in this port.
*>
module egui_webview @feat(!WIN32 & !LINUX & !MACOS);
import egui, raw_window_handle;

<*
 The platform backend for a page in `window` (crate-private in Rust). None on this target.
 @return? UNSUPPORTED
*>
fn Backend? create_platform_backend(Allocator allocator, Context* ctx, WebViewSource* source, NativeWindowHandle window)
	=> UNSUPPORTED~;

<* The widget of a page before it exists (crate-private in Rust: `default_widget`): below egui's surface. *>
fn EmbeddedWidget platform_default_widget() => embedded_widget::BELOW;
