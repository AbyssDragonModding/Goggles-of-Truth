<*
 The Linux backend (linux.rs, wry_page.rs): a WebKitGTK page in egui's X11 window.

 Rust's egui_webview has only CEF on Linux; this port follows what wry does on X11 instead: the page is a
 `WebKitWebView` in an undecorated GTK window that is reparented into egui's X11 window (above egui's surface), and
 GTK's events are dispatched from `place` / `take_events`, which egui calls every frame. Everything is opened with
 dlopen (libwebkit2gtk-4.1 or -4.0, GTK 3, libX11, and libXext for the window shape), so building needs no
 development packages; without WebKitGTK, `create_platform_backend` fails with `UNSUPPORTED`.

 Like on Windows, the page's window shape is the part of the view that egui doesn't paint over
 (`EmbeddedViewOutput.view_paint_areas`), so egui's windows and popups stay visible over the page.
 Wayland is not supported (eframe's Linux window is X11).
*>
module egui_webview::gtk @feat(LINUX);
import egui_webview, egui, emath, std::io, std::core::string, std::collections::list, raw_window_handle, std::os @norecurse, std::math @norecurse;

alias GCallback = void*;
alias SignalConnectFn = fn ulong(void* instance, ZString signal, GCallback handler, void* data, void* destroy, int flags);

<* GError *>
struct GError
{
	uint domain;
	int code;
	ZString message;
}

<* GValue (24 bytes) *>
struct GValue
{
	ulong g_type;
	ulong[2] data;
}

<* XRectangle *>
struct XRectangle
{
	short x;
	short y;
	ushort width;
	ushort height;
}

const ulong G_TYPE_BOOLEAN = 5 << 2;
const int GTK_WINDOW_POPUP = 1;
const int WEBKIT_LOAD_STARTED = 0;
const int WEBKIT_LOAD_FINISHED = 3;
const int WEBKIT_INJECTED_FRAMES_TOP = 1;
const int WEBKIT_INJECTION_AT_DOCUMENT_START = 0;
const int SHAPE_BOUNDING = 0;
const int SHAPE_SET = 0;
const int UNSORTED = 0;

alias GtkInitCheckFn = fn bool(int* argc, char*** argv);
alias GtkWindowNewFn = fn void*(int type);
alias GtkWindowSetDecoratedFn = fn void(void* window, bool decorated);
alias GtkWindowResizeFn = fn void(void* window, int width, int height);
alias GtkContainerAddFn = fn void(void* container, void* widget);
alias GtkWidgetShowAllFn = fn void(void* widget);
alias GtkWidgetRealizeFn = fn void(void* widget);
alias GtkWidgetDestroyFn = fn void(void* widget);
alias GtkWidgetGrabFocusFn = fn void(void* widget);
alias GtkWidgetHasFocusFn = fn bool(void* widget);
alias GtkWidgetGetWindowFn = fn void*(void* widget);
alias GtkWindowSetFocusFn = fn void(void* window, void* focus);
alias GtkEventsPendingFn = fn bool();
alias GtkMainIterationDoFn = fn bool(bool blocking);
alias GtkSettingsGetDefaultFn = fn void*();
alias GdkX11WindowGetXidFn = fn ulong(void* gdk_window);
alias GObjectUnrefFn = fn void(void* object);
alias GSignalHandlersDisconnectMatchedFn = fn uint(void* instance, int mask, uint signal_id, uint detail, void* closure, void* func, void* data);
alias GObjectSetPropertyFn = fn void(void* object, ZString name, GValue* value);
alias GValueInitFn = fn GValue*(GValue* value, ulong type);
alias GValueSetBooleanFn = fn void(GValue* value, bool b);
alias GQuarkToStringFn = fn ZString(uint quark);
alias WebkitUserContentManagerNewFn = fn void*();
alias WebkitUserContentManagerRegisterScriptMessageHandlerFn = fn bool(void* manager, ZString name);
alias WebkitUserContentManagerAddScriptFn = fn void(void* manager, void* script);
alias WebkitUserContentManagerRemoveAllScriptsFn = fn void(void* manager);
alias WebkitUserScriptNewFn = fn void*(ZString source, int frames, int time, ZString* allow, ZString* block);
alias WebkitUserScriptUnrefFn = fn void(void* script);
alias WebkitWebViewNewWithUserContentManagerFn = fn void*(void* manager);
alias WebkitWebViewLoadUriFn = fn void(void* view, ZString uri);
alias WebkitWebViewLoadHtmlFn = fn void(void* view, ZString html, ZString base_uri);
alias WebkitWebViewReloadFn = fn void(void* view);
alias WebkitWebViewGoBackFn = fn void(void* view);
alias WebkitWebViewGoForwardFn = fn void(void* view);
alias WebkitWebViewCanGoBackFn = fn bool(void* view);
alias WebkitWebViewCanGoForwardFn = fn bool(void* view);
alias WebkitWebViewGetUriFn = fn ZString(void* view);
alias WebkitWebViewRunJavascriptFn = fn void(void* view, ZString script, void* cancellable, void* callback, void* data);
alias WebkitJavascriptResultGetJsValueFn = fn void*(void* result);
alias JscValueIsStringFn = fn bool(void* value);
alias JscValueToStringFn = fn char*(void* value);
alias GFreeFn = fn void(void* p);
alias WebkitNavigationActionGetRequestFn = fn void*(void* action);
alias WebkitNavigationActionIsUserGestureFn = fn bool(void* action);
alias WebkitUriRequestGetUriFn = fn ZString(void* request);
alias XReparentWindowFn = fn int(void* display, ulong window, ulong parent, int x, int y);
alias XMoveResizeWindowFn = fn int(void* display, ulong window, int x, int y, uint width, uint height);
alias XMapWindowFn = fn int(void* display, ulong window);
alias XUnmapWindowFn = fn int(void* display, ulong window);
alias XFlushFn = fn int(void* display);
alias XShapeCombineRectanglesFn = fn void(void* display, ulong window, int kind, int x, int y, XRectangle* rects, int n, int op, int ordering);

<* The functions of WebKitGTK, GTK, GObject and Xlib this backend uses. *>
struct Libs
{
	bool attempted;
	bool loaded;
	// gtk / gdk
	GtkInitCheckFn gtk_init_check;
	GtkWindowNewFn gtk_window_new;
	GtkWindowSetDecoratedFn gtk_window_set_decorated;
	GtkWindowResizeFn gtk_window_resize;
	GtkContainerAddFn gtk_container_add;
	GtkWidgetShowAllFn gtk_widget_show_all;
	GtkWidgetRealizeFn gtk_widget_realize;
	GtkWidgetDestroyFn gtk_widget_destroy;
	GtkWidgetGrabFocusFn gtk_widget_grab_focus;
	GtkWidgetHasFocusFn gtk_widget_has_focus;
	GtkWidgetGetWindowFn gtk_widget_get_window;
	GtkWindowSetFocusFn gtk_window_set_focus;
	GtkEventsPendingFn gtk_events_pending;
	GtkMainIterationDoFn gtk_main_iteration_do;
	GtkSettingsGetDefaultFn gtk_settings_get_default;
	GdkX11WindowGetXidFn gdk_x11_window_get_xid;
	// gobject / glib
	SignalConnectFn g_signal_connect_data;
	GObjectUnrefFn g_object_unref;
	GSignalHandlersDisconnectMatchedFn g_signal_handlers_disconnect_matched;
	GObjectSetPropertyFn g_object_set_property;
	GValueInitFn g_value_init;
	GValueSetBooleanFn g_value_set_boolean;
	GQuarkToStringFn g_quark_to_string;
	// webkit
	WebkitUserContentManagerNewFn webkit_user_content_manager_new;
	WebkitUserContentManagerRegisterScriptMessageHandlerFn webkit_user_content_manager_register_script_message_handler;
	WebkitUserContentManagerAddScriptFn webkit_user_content_manager_add_script;
	WebkitUserContentManagerRemoveAllScriptsFn webkit_user_content_manager_remove_all_scripts;
	WebkitUserScriptNewFn webkit_user_script_new;
	WebkitUserScriptUnrefFn webkit_user_script_unref;
	WebkitWebViewNewWithUserContentManagerFn webkit_web_view_new_with_user_content_manager;
	WebkitWebViewLoadUriFn webkit_web_view_load_uri;
	WebkitWebViewLoadHtmlFn webkit_web_view_load_html;
	WebkitWebViewReloadFn webkit_web_view_reload;
	WebkitWebViewGoBackFn webkit_web_view_go_back;
	WebkitWebViewGoForwardFn webkit_web_view_go_forward;
	WebkitWebViewCanGoBackFn webkit_web_view_can_go_back;
	WebkitWebViewCanGoForwardFn webkit_web_view_can_go_forward;
	WebkitWebViewGetUriFn webkit_web_view_get_uri;
	WebkitWebViewRunJavascriptFn webkit_web_view_run_javascript;
	WebkitJavascriptResultGetJsValueFn webkit_javascript_result_get_js_value;
	JscValueIsStringFn jsc_value_is_string;
	JscValueToStringFn jsc_value_to_string;
	GFreeFn g_free;
	WebkitNavigationActionGetRequestFn webkit_navigation_action_get_request;
	WebkitNavigationActionIsUserGestureFn webkit_navigation_action_is_user_gesture;
	WebkitUriRequestGetUriFn webkit_uri_request_get_uri;
	// xlib
	XReparentWindowFn x_reparent_window;
	XMoveResizeWindowFn x_move_resize_window;
	XMapWindowFn x_map_window;
	XUnmapWindowFn x_unmap_window;
	XFlushFn x_flush;
	XShapeCombineRectanglesFn x_shape_combine_rectangles;
}

Libs g_libs @local;

macro void @sym(#fn_ptr, DylibHandle lib, ZString name, bool* missing) @local
{
	#fn_ptr = ($Typeof(#fn_ptr))os::dlsym(lib, name);
	if (!#fn_ptr) *missing = true;
}

<*
 Open WebKitGTK, GTK and Xlib, and start GTK (once).
 @return? egui_webview::UNSUPPORTED : "WebKitGTK, GTK or X11 is missing, or GTK can't open the display"
*>
fn void? load() @private
{
	if (g_libs.loaded) return;
	if (g_libs.attempted) return egui_webview::UNSUPPORTED~;
	g_libs.attempted = true;
	DylibHandle webkit = os::dlopen_any("libwebkit2gtk-4.1.so.0", "libwebkit2gtk-4.0.so.37") ?? egui_webview::UNSUPPORTED~!;
	DylibHandle gtk = os::dlopen_any("libgtk-3.so.0") ?? egui_webview::UNSUPPORTED~!;
	DylibHandle gdk = os::dlopen_any("libgdk-3.so.0") ?? egui_webview::UNSUPPORTED~!;
	DylibHandle gobject = os::dlopen_any("libgobject-2.0.so.0") ?? egui_webview::UNSUPPORTED~!;
	DylibHandle glib = os::dlopen_any("libglib-2.0.so.0") ?? egui_webview::UNSUPPORTED~!;
	DylibHandle jsc = os::dlopen_any("libjavascriptcoregtk-4.1.so.0", "libjavascriptcoregtk-4.0.so.18") ?? egui_webview::UNSUPPORTED~!;
	DylibHandle x11 = os::dlopen_any("libX11.so.6", "libX11.so") ?? egui_webview::UNSUPPORTED~!;
	bool missing;
	@sym(g_libs.gtk_init_check, gtk, "gtk_init_check", &missing);
	@sym(g_libs.gtk_window_new, gtk, "gtk_window_new", &missing);
	@sym(g_libs.gtk_window_set_decorated, gtk, "gtk_window_set_decorated", &missing);
	@sym(g_libs.gtk_window_resize, gtk, "gtk_window_resize", &missing);
	@sym(g_libs.gtk_container_add, gtk, "gtk_container_add", &missing);
	@sym(g_libs.gtk_widget_show_all, gtk, "gtk_widget_show_all", &missing);
	@sym(g_libs.gtk_widget_realize, gtk, "gtk_widget_realize", &missing);
	@sym(g_libs.gtk_widget_destroy, gtk, "gtk_widget_destroy", &missing);
	@sym(g_libs.gtk_widget_grab_focus, gtk, "gtk_widget_grab_focus", &missing);
	@sym(g_libs.gtk_widget_has_focus, gtk, "gtk_widget_has_focus", &missing);
	@sym(g_libs.gtk_widget_get_window, gtk, "gtk_widget_get_window", &missing);
	@sym(g_libs.gtk_window_set_focus, gtk, "gtk_window_set_focus", &missing);
	@sym(g_libs.gtk_events_pending, gtk, "gtk_events_pending", &missing);
	@sym(g_libs.gtk_main_iteration_do, gtk, "gtk_main_iteration_do", &missing);
	@sym(g_libs.gtk_settings_get_default, gtk, "gtk_settings_get_default", &missing);
	@sym(g_libs.gdk_x11_window_get_xid, gdk, "gdk_x11_window_get_xid", &missing);
	@sym(g_libs.g_signal_connect_data, gobject, "g_signal_connect_data", &missing);
	@sym(g_libs.g_object_unref, gobject, "g_object_unref", &missing);
	@sym(g_libs.g_signal_handlers_disconnect_matched, gobject, "g_signal_handlers_disconnect_matched", &missing);
	@sym(g_libs.g_object_set_property, gobject, "g_object_set_property", &missing);
	@sym(g_libs.g_value_init, gobject, "g_value_init", &missing);
	@sym(g_libs.g_value_set_boolean, gobject, "g_value_set_boolean", &missing);
	@sym(g_libs.g_quark_to_string, glib, "g_quark_to_string", &missing);
	@sym(g_libs.g_free, glib, "g_free", &missing);
	@sym(g_libs.webkit_user_content_manager_new, webkit, "webkit_user_content_manager_new", &missing);
	@sym(g_libs.webkit_user_content_manager_register_script_message_handler, webkit, "webkit_user_content_manager_register_script_message_handler", &missing);
	@sym(g_libs.webkit_user_content_manager_add_script, webkit, "webkit_user_content_manager_add_script", &missing);
	@sym(g_libs.webkit_user_content_manager_remove_all_scripts, webkit, "webkit_user_content_manager_remove_all_scripts", &missing);
	@sym(g_libs.webkit_user_script_new, webkit, "webkit_user_script_new", &missing);
	@sym(g_libs.webkit_user_script_unref, webkit, "webkit_user_script_unref", &missing);
	@sym(g_libs.webkit_web_view_new_with_user_content_manager, webkit, "webkit_web_view_new_with_user_content_manager", &missing);
	@sym(g_libs.webkit_web_view_load_uri, webkit, "webkit_web_view_load_uri", &missing);
	@sym(g_libs.webkit_web_view_load_html, webkit, "webkit_web_view_load_html", &missing);
	@sym(g_libs.webkit_web_view_reload, webkit, "webkit_web_view_reload", &missing);
	@sym(g_libs.webkit_web_view_go_back, webkit, "webkit_web_view_go_back", &missing);
	@sym(g_libs.webkit_web_view_go_forward, webkit, "webkit_web_view_go_forward", &missing);
	@sym(g_libs.webkit_web_view_can_go_back, webkit, "webkit_web_view_can_go_back", &missing);
	@sym(g_libs.webkit_web_view_can_go_forward, webkit, "webkit_web_view_can_go_forward", &missing);
	@sym(g_libs.webkit_web_view_get_uri, webkit, "webkit_web_view_get_uri", &missing);
	@sym(g_libs.webkit_web_view_run_javascript, webkit, "webkit_web_view_run_javascript", &missing);
	@sym(g_libs.webkit_javascript_result_get_js_value, webkit, "webkit_javascript_result_get_js_value", &missing);
	@sym(g_libs.webkit_navigation_action_get_request, webkit, "webkit_navigation_action_get_request", &missing);
	@sym(g_libs.webkit_navigation_action_is_user_gesture, webkit, "webkit_navigation_action_is_user_gesture", &missing);
	@sym(g_libs.webkit_uri_request_get_uri, webkit, "webkit_uri_request_get_uri", &missing);
	@sym(g_libs.jsc_value_is_string, jsc, "jsc_value_is_string", &missing);
	@sym(g_libs.jsc_value_to_string, jsc, "jsc_value_to_string", &missing);
	@sym(g_libs.x_reparent_window, x11, "XReparentWindow", &missing);
	@sym(g_libs.x_move_resize_window, x11, "XMoveResizeWindow", &missing);
	@sym(g_libs.x_map_window, x11, "XMapWindow", &missing);
	@sym(g_libs.x_unmap_window, x11, "XUnmapWindow", &missing);
	@sym(g_libs.x_flush, x11, "XFlush", &missing);
	if (missing) return egui_webview::UNSUPPORTED~;
	// Optional: without libXext, egui's popups are hidden by the page.
	if (try xext = os::dlopen_any("libXext.so.6"))
	{
		g_libs.x_shape_combine_rectangles = (XShapeCombineRectanglesFn)os::dlsym(xext, "XShapeCombineRectangles");
	}
	if (!g_libs.gtk_init_check(null, null)) return egui_webview::UNSUPPORTED~;
	g_libs.loaded = true;
}

<* Is WebKitGTK available (and can GTK open the display)? *>
fn bool is_available() => @ok(load());

<* Dispatch GTK's pending events (WebKitGTK's signals arrive here). *>
fn void pump() @private
{
	for (int i = 0; i < 100 && g_libs.gtk_events_pending(); i++) g_libs.gtk_main_iteration_do(false);
}

fn void connect(void* instance, ZString signal, GCallback handler, void* data) @private
{
	g_libs.g_signal_connect_data(instance, signal, handler, data, null, 0);
}

// ---- signal handlers

fn void on_load_changed(void* view, int event, void* data) @private
{
	GtkBackend* b = data;
	if (!b.alive) return;
	@pool()
	{
		ZString uri = g_libs.webkit_web_view_get_uri(view);
		Url? url = url::parse(tmem, uri ? uri.str_view() : "about:blank");
		if (catch url) return;
		if (event == WEBKIT_LOAD_STARTED) b.push_event(web_view_event::loading(url));
		// A load that failed ends with FINISHED too, after load-failed.
		if (event == WEBKIT_LOAD_FINISHED && !b.load_failed) b.push_event(web_view_event::loaded(url));
		if (event == WEBKIT_LOAD_STARTED) b.load_failed = false;
	};
}

fn bool on_load_failed(void* view, int event, ZString uri, GError* error, void* data) @private
{
	GtkBackend* b = data;
	if (!b.alive || !error) return false;
	@pool()
	{
		ZString domain = g_libs.g_quark_to_string(error.domain);
		Url? url = url::parse(tmem, uri ? uri.str_view() : "about:blank");
		if (catch url) return false;
		WebViewEvent? failed = egui_webview::webkitgtk_load_failed_event(tmem, url, domain ? domain.str_view() : "", error.code, error.message ? error.message.str_view() : "");
		if (try e = failed)
		{
			b.load_failed = true;
			b.push_event(e);
		}
	};
	// Show WebKit's own error page only if the app doesn't show egui's.
	return false;
}

fn void on_web_process_terminated(void* view, int reason, void* data) @private
{
	GtkBackend* b = data;
	if (!b.alive) return;
	b.push_event(web_view_event::crashed({ egui_webview::webkitgtk_crash_kind(reason), "" }));
}

<* `create`: a new window was asked for; report it, and open nothing (null). *>
fn void* on_create(void* view, void* action, void* data) @private
{
	GtkBackend* b = data;
	if (!b.alive) return null;
	@pool()
	{
		void* request = g_libs.webkit_navigation_action_get_request(action);
		ZString uri = request ? g_libs.webkit_uri_request_get_uri(request) : null;
		if (try url = url::parse(tmem, uri ? uri.str_view() : "about:blank"))
		{
			b.push_event(web_view_event::new_window_requested(url, g_libs.webkit_navigation_action_is_user_gesture(action)));
		}
	};
	return null;
}

fn void on_script_message(void* manager, void* result, void* data) @private
{
	GtkBackend* b = data;
	if (!b.alive) return;
	void* value = g_libs.webkit_javascript_result_get_js_value(result);
	if (!value || !g_libs.jsc_value_is_string(value)) return;
	char* text = g_libs.jsc_value_to_string(value);
	if (!text) return;
	b.push_event(web_view_event::message(((ZString)text).str_view()));
	g_libs.g_free(text);
}

<* A WebKitGTK page (wry's Linux backend). Made by `create_platform_backend`; owned by its `WebViewInstance`. *>
struct GtkBackend (Backend)
{
	Context* ctx;
	void* display;     // egui's X11 Display*
	ulong parent;      // egui's X11 window
	void* window;      // GtkWindow
	void* view;        // WebKitWebView
	void* manager;     // WebKitUserContentManager
	ulong xid;         // the GTK window's X11 id
	bool alive;
	bool load_failed;
	bool shown;
	int[4] geometry;
	List{WebViewEvent} events; // heap
	String start_script; // heap
	EmbeddedWidget widget_;
}

fn void GtkBackend.push_event(&self, WebViewEvent event)
{
	self.events.push(event.copy(mem));
	self.ctx.request_repaint();
}

fn void GtkBackend.add_scripts(&self) @private
{
	g_libs.webkit_user_content_manager_remove_all_scripts(self.manager);
	@pool()
	{
		String ipc = egui_webview::@ipc_script("window.webkit.messageHandlers.ipc.postMessage");
		void* script = g_libs.webkit_user_script_new(ipc.zstr_tcopy(), WEBKIT_INJECTED_FRAMES_TOP, WEBKIT_INJECTION_AT_DOCUMENT_START, null, null);
		g_libs.webkit_user_content_manager_add_script(self.manager, script);
		g_libs.webkit_user_script_unref(script);
		if (self.start_script.len)
		{
			script = g_libs.webkit_user_script_new(self.start_script.zstr_tcopy(), WEBKIT_INJECTED_FRAMES_TOP, WEBKIT_INJECTION_AT_DOCUMENT_START, null, null);
			g_libs.webkit_user_content_manager_add_script(self.manager, script);
			g_libs.webkit_user_script_unref(script);
		}
	};
}

fn String GtkBackend.name(&self) @dynamic => "WebKitGTK";

fn void GtkBackend.load(&self, WebViewSource* source) @dynamic
{
	@pool()
	{
		if (source.kind == HTML)
		{
			g_libs.webkit_web_view_load_html(self.view, source.html_.zstr_tcopy(), null);
		}
		else
		{
			g_libs.webkit_web_view_load_uri(self.view, source.url_.as_str().zstr_tcopy());
		}
	};
}

fn void GtkBackend.evaluate_script(&self, JavaScript script) @dynamic
{
	@pool()
	{
		g_libs.webkit_web_view_run_javascript(self.view, ((String)script).zstr_tcopy(), null, null, null);
	};
}

fn void GtkBackend.reload(&self) @dynamic => g_libs.webkit_web_view_reload(self.view);

fn void GtkBackend.back(&self) @dynamic
{
	if (!self.can_go_back())
	{
		self.push_event(web_view_event::command_failed(BACK, egui_webview::BACKEND, "there is no page to go back to"));
		return;
	}
	g_libs.webkit_web_view_go_back(self.view);
}

fn void GtkBackend.forward(&self) @dynamic
{
	if (!self.can_go_forward())
	{
		self.push_event(web_view_event::command_failed(FORWARD, egui_webview::BACKEND, "there is no page to go forward to"));
		return;
	}
	g_libs.webkit_web_view_go_forward(self.view);
}

fn bool GtkBackend.can_go_back(&self) @dynamic => g_libs.webkit_web_view_can_go_back(self.view);
fn bool GtkBackend.can_go_forward(&self) @dynamic => g_libs.webkit_web_view_can_go_forward(self.view);
fn PageWidget GtkBackend.widget(&self) @dynamic => &self.widget_;

fn void GtkBackend.place(&self, Context* ctx, EmbeddedViewOutput* output) @dynamic
{
	pump();
	if (!output)
	{
		if (self.shown)
		{
			g_libs.x_unmap_window(self.display, self.xid);
			g_libs.x_flush(self.display);
			self.shown = false;
		}
		return;
	}
	// GTK's events don't wake egui: keep polling while a page is shown.
	ctx.request_repaint_after(0.05);
	float ppp = ctx.pixels_per_point();
	Rect r = output.rect;
	int[4] geometry = { (int)math::round(r.min.x * ppp), (int)math::round(r.min.y * ppp), (int)math::round(r.width() * ppp), (int)math::round(r.height() * ppp) };
	if (geometry[2] < 1) geometry[2] = 1;
	if (geometry[3] < 1) geometry[3] = 1;
	if (geometry != self.geometry)
	{
		self.geometry = geometry;
		g_libs.gtk_window_resize(self.window, geometry[2], geometry[3]);
		g_libs.x_move_resize_window(self.display, self.xid, geometry[0], geometry[1], (uint)geometry[2], (uint)geometry[3]);
	}
	if (g_libs.x_shape_combine_rectangles)
	{
		@pool()
		{
			Rect[] areas = output.view_paint_areas(tmem);
			XRectangle[] rects = mem::temp_array(XRectangle, areas.len);
			foreach (i, a : areas)
			{
				int x = (int)math::round(a.min.x * ppp) - geometry[0];
				int y = (int)math::round(a.min.y * ppp) - geometry[1];
				rects[i] = { (short)x, (short)y, (ushort)math::round(a.width() * ppp), (ushort)math::round(a.height() * ppp) };
			}
			g_libs.x_shape_combine_rectangles(self.display, self.xid, SHAPE_BOUNDING, 0, 0, rects.ptr, (int)rects.len, SHAPE_SET, UNSORTED);
		};
	}
	if (!self.shown)
	{
		g_libs.x_map_window(self.display, self.xid);
		self.shown = true;
	}
	g_libs.x_flush(self.display);
}

fn void GtkBackend.set_theme(&self, Theme theme) @dynamic
{
	// WebKitGTK gives pages the GTK theme's light or dark preference.
	void* settings = g_libs.gtk_settings_get_default();
	if (!settings) return;
	GValue value;
	g_libs.g_value_init(&value, G_TYPE_BOOLEAN);
	g_libs.g_value_set_boolean(&value, theme == DARK);
	g_libs.g_object_set_property(settings, "gtk-application-prefer-dark-theme", &value);
}

fn void GtkBackend.set_document_start_script(&self, JavaScript* script) @dynamic
{
	if (self.start_script.ptr) free(self.start_script.ptr);
	self.start_script = script && script.len ? ((String)*script).copy(mem) : (String){};
	self.add_scripts();
}

fn void GtkBackend.apply_style(&self, JavaScript script) @dynamic => self.evaluate_script(script);

<* Natively the engine keeps every page apart from the app regardless of trust. *>
fn void GtkBackend.set_trust(&self, PageTrust trust) @dynamic {}

fn void GtkBackend.focus(&self, FocusDirection direction) @dynamic => g_libs.gtk_widget_grab_focus(self.view);

fn void GtkBackend.blur(&self) @dynamic => g_libs.gtk_window_set_focus(self.window, null);

fn bool GtkBackend.has_focus(&self) @dynamic => g_libs.gtk_widget_has_focus(self.view);

<* WebKitGTK does not say when tabbing leaves the page. *>
fn FocusDirection? GtkBackend.poll_focus_left(&self) @dynamic => NOT_FOUND~;

fn WebViewEvent[] GtkBackend.take_events(&self, Allocator allocator) @dynamic
{
	pump();
	WebViewEvent[] out = alloc::new_array(allocator, WebViewEvent, self.events.len());
	foreach (i, &e : self.events)
	{
		out[i] = e.copy(allocator);
		e.free(mem);
	}
	self.events.clear();
	return out;
}

fn void GtkBackend.destroy(&self) @dynamic
{
	self.alive = false;
	// G_SIGNAL_MATCH_DATA: no signal names this backend once it is gone.
	if (self.view) g_libs.g_signal_handlers_disconnect_matched(self.view, 16, 0, 0, null, null, self);
	if (self.manager) g_libs.g_signal_handlers_disconnect_matched(self.manager, 16, 0, 0, null, null, self);
	g_libs.gtk_widget_destroy(self.window);
	g_libs.g_object_unref(self.manager);
	pump();
	foreach (&e : self.events) e.free(mem);
	self.events.free();
	if (self.start_script.ptr) free(self.start_script.ptr);
	free(self);
}

<*
 A WebKitGTK page in the X11 window of `window`, loading `source`.
 @return? egui_webview::UNSUPPORTED_WINDOW : "not an X11 window"
 @return? egui_webview::UNSUPPORTED : "no WebKitGTK"
 @return? egui_webview::BACKEND : "GTK could not make the window"
*>
fn GtkBackend*? new(Context* ctx, WebViewSource* source, NativeWindowHandle window)
{
	if (window.kind != XLIB || !window.display || !window.window) return egui_webview::UNSUPPORTED_WINDOW~;
	load()!;
	GtkBackend* b = mem::new(GtkBackend, { .ctx = ctx, .display = window.display, .parent = window.window, .alive = true, .widget_ = embedded_widget::ABOVE });
	b.events.init(mem);
	b.manager = g_libs.webkit_user_content_manager_new();
	g_libs.webkit_user_content_manager_register_script_message_handler(b.manager, "ipc");
	connect(b.manager, "script-message-received::ipc", (GCallback)&on_script_message, b);
	b.add_scripts();
	b.view = g_libs.webkit_web_view_new_with_user_content_manager(b.manager);
	connect(b.view, "load-changed", (GCallback)&on_load_changed, b);
	connect(b.view, "load-failed", (GCallback)&on_load_failed, b);
	connect(b.view, "web-process-terminated", (GCallback)&on_web_process_terminated, b);
	connect(b.view, "create", (GCallback)&on_create, b);
	b.window = g_libs.gtk_window_new(GTK_WINDOW_POPUP);
	g_libs.gtk_window_set_decorated(b.window, false);
	g_libs.gtk_container_add(b.window, b.view);
	g_libs.gtk_widget_realize(b.window);
	void* gdk_window = g_libs.gtk_widget_get_window(b.window);
	b.xid = gdk_window ? g_libs.gdk_x11_window_get_xid(gdk_window) : 0;
	if (!b.xid)
	{
		b.destroy();
		return egui_webview::BACKEND~;
	}
	g_libs.gtk_widget_show_all(b.window);
	pump();
	// Into egui's window, hidden until `place` gives it a rect.
	g_libs.x_unmap_window(b.display, b.xid);
	g_libs.x_reparent_window(b.display, b.xid, b.parent, 0, 0);
	g_libs.x_flush(b.display);
	b.load(source);
	return b;
}

module egui_webview @feat(LINUX);
import egui, raw_window_handle, egui_webview::gtk;

<*
 The platform backend for a page in `window` (crate-private in Rust; Rust has only CEF on Linux): WebKitGTK.
 @return? UNSUPPORTED_WINDOW, UNSUPPORTED, BACKEND
*>
fn Backend? create_platform_backend(Allocator allocator, Context* ctx, WebViewSource* source, NativeWindowHandle window)
	=> gtk::new(ctx, source, window)!;

<* The widget of a page before it exists: above egui's surface. *>
fn EmbeddedWidget platform_default_widget() => embedded_widget::ABOVE;
