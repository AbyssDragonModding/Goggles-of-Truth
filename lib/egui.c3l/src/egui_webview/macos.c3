<*
 The macOS backend (macos.rs, wry_page.rs): a WKWebView in egui's window, through the Objective-C runtime.

 Like egui_cocoa, nothing links against a framework: WebKit is opened with dlopen, and every message goes through
 `objc_msgSend` cast to its exact signature (egui_cocoa::objc). eframe's window gives its CAMetalLayer as the window
 handle; the page is a subview of the layer's view (`[layer delegate]`), above egui's surface.

 Not ported (documented in docs/api_coverage.md):
 * egui's windows and popups are not cut out of the page (Rust cuts them out with a mask layer): the page is drawn
   over them.
 * Tabbing out of the page's last element does not move egui's focus on (WKWebView has no such notification).
 This file is type-checked for macOS (`--target macos-aarch64`) but has not been run.
*>
module egui_webview::macos @feat(MACOS);
import egui_webview, egui, emath, std::io, std::core::string, std::collections::list, raw_window_handle, std::os @norecurse;
import egui_cocoa::objc;

<* WKUserScriptInjectionTimeAtDocumentStart *>
const NSInteger INJECTION_AT_DOCUMENT_START = 0;

alias MsgVoidIdId = fn void(ObjcId, ObjcSel, ObjcId, ObjcId);
alias MsgVoidRect = fn void(ObjcId, ObjcSel, NSRect);
alias MsgInitScript = fn ObjcId(ObjcId, ObjcSel, ObjcId, NSInteger, bool);
alias MsgInitFrame = fn ObjcId(ObjcId, ObjcSel, NSRect, ObjcId);

<* The WebKit framework and the classes this backend defines. *>
struct WebKit
{
	bool attempted;
	bool loaded;
	DylibHandle webkit;
	ObjcClass delegate_class;
	sz delegate_ivar;
	ObjcId dark_appearance;
	ObjcId light_appearance;
}

WebKit g_webkit @local;

<* The backend of a delegate object (its `egui_backend` ivar). *>
fn WkWebViewBackend* backend_of(ObjcId delegate) @private => (WkWebViewBackend*)objc::get_ptr_ivar(delegate, g_webkit.delegate_ivar);

<* The URL of the web view's current page, in `tmem`. *>
fn Url? current_url(ObjcId webview) @private
{
	ObjcId ns_url = objc::msg(MsgId, webview, "URL");
	if (!ns_url) return NOT_FOUND~;
	String text = objc::string_from_ns(tmem, objc::msg(MsgId, ns_url, "absoluteString"))!;
	return url::parse(tmem, text);
}

// ---- delegate methods (WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler)

fn void did_start_provisional_navigation(ObjcId self, ObjcSel cmd, ObjcId webview, ObjcId navigation) @private
{
	WkWebViewBackend* b = backend_of(self);
	if (!b) return;
	@pool()
	{
		if (try url = current_url(webview)) b.push_event(web_view_event::loading(url));
	};
}

fn void did_finish_navigation(ObjcId self, ObjcSel cmd, ObjcId webview, ObjcId navigation) @private
{
	WkWebViewBackend* b = backend_of(self);
	if (!b) return;
	@pool()
	{
		if (try url = current_url(webview)) b.push_event(web_view_event::loaded(url));
	};
}

fn void did_fail_navigation(ObjcId self, ObjcSel cmd, ObjcId webview, ObjcId navigation, ObjcId error) @private
{
	WkWebViewBackend* b = backend_of(self);
	if (!b || !error) return;
	@pool()
	{
		long code = objc::msg(MsgLong, error, "code");
		String description = objc::string_from_ns(tmem, objc::msg(MsgId, error, "localizedDescription")) ?? "";
		// A provisional navigation that failed has no URL yet: use the one it failed for.
		Url? url = current_url(webview);
		if (catch url)
		{
			ObjcId info = objc::msg(MsgId, error, "userInfo");
			ObjcId failing = info ? objc::msg(MsgIdId, info, "objectForKey:", objc::ns_string("NSErrorFailingURLStringKey")) : null;
			url = url::parse(tmem, objc::string_from_ns(tmem, failing) ?? "about:blank");
		}
		if (try u = url)
		{
			if (try event = egui_webview::wkwebview_load_failed_event(tmem, u, code, description)) b.push_event(event);
		}
	};
}

fn void web_content_process_did_terminate(ObjcId self, ObjcSel cmd, ObjcId webview) @private
{
	WkWebViewBackend* b = backend_of(self);
	if (!b) return;
	b.push_event(web_view_event::crashed({ OTHER, "the web content process ended" }));
}

<* A new window (target=_blank or window.open): reported, and not opened (nil). *>
fn ObjcId create_web_view(ObjcId self, ObjcSel cmd, ObjcId webview, ObjcId configuration, ObjcId action, ObjcId features) @private
{
	WkWebViewBackend* b = backend_of(self);
	if (!b) return null;
	@pool()
	{
		ObjcId request = objc::msg(MsgId, action, "request");
		ObjcId ns_url = request ? objc::msg(MsgId, request, "URL") : null;
		String text = ns_url ? objc::string_from_ns(tmem, objc::msg(MsgId, ns_url, "absoluteString")) ?? "about:blank" : "about:blank";
		// WKNavigationTypeLinkActivated (0) is a click.
		bool user = objc::msg(MsgLong, action, "navigationType") == 0;
		if (try url = url::parse(tmem, text)) b.push_event(web_view_event::new_window_requested(url, user));
	};
	return null;
}

fn void did_receive_script_message(ObjcId self, ObjcSel cmd, ObjcId controller, ObjcId message) @private
{
	WkWebViewBackend* b = backend_of(self);
	if (!b) return;
	@pool()
	{
		ObjcId body = objc::msg(MsgId, message, "body");
		// Only strings, as wry does.
		if (!body || !objc::msg(MsgBoolId, body, "isKindOfClass:", objc::@class("NSString"))) return;
		if (try text = objc::string_from_ns(tmem, body)) b.push_event(web_view_event::message(text));
	};
}

<*
 Open WebKit and define the delegate class (once).
 @return? egui_webview::UNSUPPORTED : "no Objective-C runtime or WebKit"
*>
fn void? load_webkit() @private
{
	if (g_webkit.loaded) return;
	if (g_webkit.attempted) return egui_webview::UNSUPPORTED~;
	g_webkit.attempted = true;
	if (catch objc::load()) return egui_webview::UNSUPPORTED~;
	g_webkit.webkit = os::dlopen("/System/Library/Frameworks/WebKit.framework/WebKit");
	if (!g_webkit.webkit || !objc::@class("WKWebView")) return egui_webview::UNSUPPORTED~;
	g_webkit.delegate_class = objc::define_class("NSObject", "EguiWebViewDelegate", "egui_backend", &g_webkit.delegate_ivar, fn (ObjcClass cls) {
		objc::add_method(cls, "webView:didStartProvisionalNavigation:", (ObjcImp)&did_start_provisional_navigation, "v@:@@");
		objc::add_method(cls, "webView:didFinishNavigation:", (ObjcImp)&did_finish_navigation, "v@:@@");
		objc::add_method(cls, "webView:didFailProvisionalNavigation:withError:", (ObjcImp)&did_fail_navigation, "v@:@@@");
		objc::add_method(cls, "webView:didFailNavigation:withError:", (ObjcImp)&did_fail_navigation, "v@:@@@");
		objc::add_method(cls, "webViewWebContentProcessDidTerminate:", (ObjcImp)&web_content_process_did_terminate, "v@:@");
		objc::add_method(cls, "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:", (ObjcImp)&create_web_view, "@@:@@@@");
		objc::add_method(cls, "userContentController:didReceiveScriptMessage:", (ObjcImp)&did_receive_script_message, "v@:@@");
		objc::add_protocol(cls, "WKNavigationDelegate");
		objc::add_protocol(cls, "WKUIDelegate");
		objc::add_protocol(cls, "WKScriptMessageHandler");
	}) ?? egui_webview::UNSUPPORTED~!;
	ObjcId* dark = (ObjcId*)os::dlsym(objc::g_rt.appkit, "NSAppearanceNameDarkAqua");
	ObjcId* light = (ObjcId*)os::dlsym(objc::g_rt.appkit, "NSAppearanceNameAqua");
	if (dark && *dark) g_webkit.dark_appearance = objc::msg(MsgIdId, objc::@class("NSAppearance"), "appearanceNamed:", *dark);
	if (light && *light) g_webkit.light_appearance = objc::msg(MsgIdId, objc::@class("NSAppearance"), "appearanceNamed:", *light);
	objc::retain(g_webkit.dark_appearance);
	objc::retain(g_webkit.light_appearance);
	g_webkit.loaded = true;
}

<* A WKWebView page (Rust: `macos::WryBackend`). Made by `create_platform_backend`; owned by its `WebViewInstance`. *>
struct WkWebViewBackend (Backend)
{
	Context* ctx;
	ObjcId parent;     // the NSView of egui's CAMetalLayer
	ObjcId webview;    // WKWebView, retained
	ObjcId delegate;   // EguiWebViewDelegate, retained
	ObjcId start_script; // the page style's WKUserScript, retained
	List{WebViewEvent} events; // heap
	EmbeddedWidget widget_;
	bool shown;
	NSRect frame;
}

fn void WkWebViewBackend.push_event(&self, WebViewEvent event)
{
	self.events.push(event.copy(mem));
	self.ctx.request_repaint();
}

<* The user content controller of the page. *>
fn ObjcId WkWebViewBackend.content_controller(&self) @private
{
	ObjcId configuration = objc::msg(MsgId, self.webview, "configuration");
	return objc::msg(MsgId, configuration, "userContentController");
}

<* A retained WKUserScript of `source`, run at document start in the main frame. *>
fn ObjcId user_script(String source) @private
{
	ObjcId script = objc::msg(MsgId, objc::@class("WKUserScript"), "alloc");
	return objc::msg(MsgInitScript, script, "initWithSource:injectionTime:forMainFrameOnly:", objc::ns_string(source), INJECTION_AT_DOCUMENT_START, true);
}

fn String WkWebViewBackend.name(&self) @dynamic => "WKWebView";

fn void WkWebViewBackend.load(&self, WebViewSource* source) @dynamic
{
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	if (source.kind == HTML)
	{
		objc::msg(MsgIdIdId, self.webview, "loadHTMLString:baseURL:", objc::ns_string(source.html_), null);
		return;
	}
	ObjcId ns_url = objc::msg(MsgIdId, objc::@class("NSURL"), "URLWithString:", objc::ns_string(source.url_.as_str()));
	if (!ns_url)
	{
		self.push_event(web_view_event::command_failed(LOAD, egui_webview::BACKEND, "WebKit refused the URL"));
		return;
	}
	ObjcId request = objc::msg(MsgIdId, objc::@class("NSURLRequest"), "requestWithURL:", ns_url);
	objc::msg(MsgIdId, self.webview, "loadRequest:", request);
}

fn void WkWebViewBackend.evaluate_script(&self, JavaScript script) @dynamic
{
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	objc::msg(MsgVoidIdId, self.webview, "evaluateJavaScript:completionHandler:", objc::ns_string(script), null);
}



fn void WkWebViewBackend.reload(&self) @dynamic => (void)objc::msg(MsgId, self.webview, "reload");

fn void WkWebViewBackend.back(&self) @dynamic
{
	if (!self.can_go_back())
	{
		self.push_event(web_view_event::command_failed(BACK, egui_webview::BACKEND, "there is no page to go back to"));
		return;
	}
	objc::msg(MsgId, self.webview, "goBack");
}

fn void WkWebViewBackend.forward(&self) @dynamic
{
	if (!self.can_go_forward())
	{
		self.push_event(web_view_event::command_failed(FORWARD, egui_webview::BACKEND, "there is no page to go forward to"));
		return;
	}
	objc::msg(MsgId, self.webview, "goForward");
}

fn bool WkWebViewBackend.can_go_back(&self) @dynamic => objc::msg(MsgBool, self.webview, "canGoBack");
fn bool WkWebViewBackend.can_go_forward(&self) @dynamic => objc::msg(MsgBool, self.webview, "canGoForward");
fn PageWidget WkWebViewBackend.widget(&self) @dynamic => &self.widget_;

fn void WkWebViewBackend.place(&self, Context* ctx, EmbeddedViewOutput* output) @dynamic
{
	if (!output)
	{
		if (self.shown)
		{
			if (self.has_focus()) self.blur();
			objc::msg(MsgVoidBool, self.webview, "setHidden:", true);
			self.shown = false;
		}
		return;
	}
	// AppKit views count from the bottom left, in points of the window (egui points times the zoom factor).
	float zoom = ctx.zoom_factor();
	NSRect bounds = objc::msg_rect(self.parent, "bounds");
	Rect r = output.rect;
	NSRect frame = {
		{ (CGFloat)(r.min.x * zoom), bounds.size.height - (CGFloat)(r.max.y * zoom) },
		{ (CGFloat)(r.width() * zoom), (CGFloat)(r.height() * zoom) },
	};
	if (!mem::equals(&frame, &self.frame, NSRect::size))
	{
		self.frame = frame;
		objc::msg(MsgVoidRect, self.webview, "setFrame:", frame);
	}
	objc::msg(MsgVoidDouble, self.webview, "setPageZoom:", (double)zoom);
	if (!self.shown)
	{
		objc::msg(MsgVoidBool, self.webview, "setHidden:", false);
		self.shown = true;
	}
}

fn void WkWebViewBackend.set_theme(&self, Theme theme) @dynamic
{
	ObjcId appearance = theme == DARK ? g_webkit.dark_appearance : g_webkit.light_appearance;
	if (appearance) objc::msg(MsgVoidId, self.webview, "setAppearance:", appearance);
}

fn void WkWebViewBackend.set_document_start_script(&self, JavaScript* script) @dynamic
{
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcId controller = self.content_controller();
	// WebKit can only remove every user script: add the ipc script back.
	objc::msg(MsgVoid, controller, "removeAllUserScripts");
	objc::release(self.start_script);
	self.start_script = null;
	ObjcId ipc = user_script(egui_webview::@ipc_script("window.webkit.messageHandlers.ipc.postMessage"));
	objc::msg(MsgVoidId, controller, "addUserScript:", ipc);
	objc::release(ipc);
	if (script)
	{
		self.start_script = user_script(*script);
		objc::msg(MsgVoidId, controller, "addUserScript:", self.start_script);
	}
}

fn void WkWebViewBackend.apply_style(&self, JavaScript script) @dynamic => self.evaluate_script(script);

<* Natively the engine keeps every page apart from the app regardless of trust. *>
fn void WkWebViewBackend.set_trust(&self, PageTrust trust) @dynamic {}

fn void WkWebViewBackend.focus(&self, FocusDirection direction) @dynamic
{
	ObjcId window = objc::msg(MsgId, self.parent, "window");
	if (window) objc::msg(MsgBoolId, window, "makeFirstResponder:", self.webview);
}

fn void WkWebViewBackend.blur(&self) @dynamic
{
	ObjcId window = objc::msg(MsgId, self.parent, "window");
	if (window && self.has_focus()) objc::msg(MsgBoolId, window, "makeFirstResponder:", self.parent);
}

fn bool WkWebViewBackend.has_focus(&self) @dynamic
{
	ObjcId window = objc::msg(MsgId, self.parent, "window");
	if (!window) return false;
	ObjcId responder = objc::msg(MsgId, window, "firstResponder");
	if (!responder || !objc::msg(MsgBoolId, responder, "isKindOfClass:", objc::@class("NSView"))) return false;
	return objc::msg(MsgBoolId, responder, "isDescendantOf:", self.webview);
}

<* WKWebView does not say when tabbing leaves the page. *>
fn FocusDirection? WkWebViewBackend.poll_focus_left(&self) @dynamic => NOT_FOUND~;

fn WebViewEvent[] WkWebViewBackend.take_events(&self, Allocator allocator) @dynamic
{
	WebViewEvent[] out = alloc::new_array(allocator, WebViewEvent, self.events.len());
	foreach (i, &e : self.events)
	{
		out[i] = e.copy(allocator);
		e.free(mem);
	}
	self.events.clear();
	return out;
}

fn void WkWebViewBackend.destroy(&self) @dynamic
{
	objc::set_ptr_ivar(self.delegate, g_webkit.delegate_ivar, null);
	ObjcId controller = self.content_controller();
	objc::msg(MsgVoidId, controller, "removeScriptMessageHandlerForName:", objc::ns_string("ipc"));
	objc::msg(MsgVoidId, self.webview, "setNavigationDelegate:", null);
	objc::msg(MsgVoidId, self.webview, "setUIDelegate:", null);
	objc::msg(MsgVoid, self.webview, "removeFromSuperview");
	objc::release(self.start_script);
	objc::release(self.webview);
	objc::release(self.delegate);
	foreach (&e : self.events) e.free(mem);
	self.events.free();
	free(self);
}

<*
 A WKWebView page in the view of `window`'s CAMetalLayer, loading `source` (Rust: `WryBackend::new` on macOS).
 @return? egui_webview::UNSUPPORTED_WINDOW : "not a Metal layer with a view"
 @return? egui_webview::UNSUPPORTED : "no WebKit"
 @return? egui_webview::BACKEND : "WebKit could not make the page"
*>
fn WkWebViewBackend*? new(Context* ctx, WebViewSource* source, NativeWindowHandle window)
{
	if (window.kind != METAL || !window.display) return egui_webview::UNSUPPORTED_WINDOW~;
	load_webkit()!;
	ObjcId parent = objc::msg(MsgId, (ObjcId)window.display, "delegate");
	if (!parent || !objc::msg(MsgBoolId, parent, "isKindOfClass:", objc::@class("NSView"))) return egui_webview::UNSUPPORTED_WINDOW~;

	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	WkWebViewBackend* b = mem::new(WkWebViewBackend, { .ctx = ctx, .parent = parent, .widget_ = embedded_widget::ABOVE });
	b.events.init(mem);
	b.delegate = objc::msg(MsgId, objc::msg(MsgId, g_webkit.delegate_class, "alloc"), "init");
	objc::set_ptr_ivar(b.delegate, g_webkit.delegate_ivar, b);

	ObjcId configuration = objc::msg(MsgId, objc::msg(MsgId, objc::@class("WKWebViewConfiguration"), "alloc"), "init");
	ObjcId controller = objc::msg(MsgId, configuration, "userContentController");
	objc::msg(MsgVoidIdId, controller, "addScriptMessageHandler:name:", b.delegate, objc::ns_string("ipc"));
	ObjcId ipc = user_script(egui_webview::@ipc_script("window.webkit.messageHandlers.ipc.postMessage"));
	objc::msg(MsgVoidId, controller, "addUserScript:", ipc);
	objc::release(ipc);
	b.webview = objc::msg(MsgInitFrame, objc::msg(MsgId, objc::@class("WKWebView"), "alloc"), "initWithFrame:configuration:", (NSRect){}, configuration);
	objc::release(configuration);
	if (!b.webview)
	{
		objc::release(b.delegate);
		b.events.free();
		free(b);
		return egui_webview::BACKEND~;
	}
	objc::msg(MsgVoidId, b.webview, "setNavigationDelegate:", b.delegate);
	objc::msg(MsgVoidId, b.webview, "setUIDelegate:", b.delegate);
	objc::msg(MsgVoidBool, b.webview, "setHidden:", true);
	objc::msg(MsgVoidId, parent, "addSubview:", b.webview);
	b.load(source);
	return b;
}

module egui_webview @feat(MACOS);
import egui, raw_window_handle, egui_webview::macos;

<*
 The platform backend for a page in `window` (crate-private in Rust): WKWebView.
 @return? UNSUPPORTED_WINDOW, UNSUPPORTED, BACKEND
*>
fn Backend? create_platform_backend(Allocator allocator, Context* ctx, WebViewSource* source, NativeWindowHandle window)
	=> macos::new(ctx, source, window)!;

<* The widget of a page before it exists: above egui's surface. *>
fn EmbeddedWidget platform_default_widget() => embedded_widget::ABOVE;
