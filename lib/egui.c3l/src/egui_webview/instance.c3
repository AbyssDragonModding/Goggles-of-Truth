<*
 A web page shown as an egui widget (instance.rs): `WebViewInstance` wraps a `Backend` and adds what egui needs. It
 folds the backend's events into a `PageStatus`, hands keyboard focus between egui and the page, keeps the page's
 theme and style in step with egui, and can replace a failed page with an error page.
*>
module egui_webview;
import egui, emath, std::io, eframe, raw_window_handle, std::core::env;

<* A change of keyboard focus between egui and the page (crate-private in Rust: `FocusChange`). *>
struct FocusChange
{
	<* True: the page gained the focus; false: it lost it. *>
	bool gained;
	<* Whether `direction` is set (Rust: `Option<FocusDirection>`). *>
	bool has_direction;
	<* How the focus moved (Tab: `NEXT`, Shift-Tab: `PREVIOUS`). *>
	FocusDirection direction;
}

<* The result of `WebViewInstance.ui` and `WebView.show`. Rust: `egui_webview::WebViewResponse`. *>
struct WebViewResponse
{
	<* Events from the page since the previous call (in the frame allocator: valid until the end of the pass). *>
	WebViewEvent[] events;
	<* The page's current activity, reported after `events` (in the frame allocator). *>
	PageStatus status;
	<* The response for the page's rect. `has_focus()` is true while the page has keyboard focus. *>
	Response response;
	<*
	 Why no page was created, if `WebView.show` failed (Rust: `Option<Error>`; null means none). `CEF_NOT_INSTALLED`
	 means CEF's files are missing. Always null from `WebViewInstance.ui`.
	*>
	Error error;
	<* What the engine said about `error`, if anything (C3 addition: the data of Rust's `Error::Backend`). *>
	String error_message;
}

<* Rust: `Debug`. *>
fn sz? WebViewResponse.to_format(&self, Formatter* f) @dynamic
	=> f.printf("WebViewResponse { events: %s, status: %s, error: %s }", self.events, self.status, self.error);

<*
 A web page shown as an egui widget (Rust: `egui_webview::WebViewInstance`).

 Create one with `webview_instance::new` and keep it. Call `ui` in each pass where the page should appear, and
 `place` from `eframe::App.output_hook`. Release it with `free` (Rust: `Drop`), which closes the page. It must stay on
 the thread that runs egui (Rust: `!Send`).
*>
struct WebViewInstance
{
	Allocator allocator;
	Id id_;
	Backend backend;
	<* The egui-side half, from `backend.widget()` (owned by the backend). *>
	PageWidget widget;
	<* Keeps the engine alive (null when made with `with_backend`). *>
	Engine engine;
	<* Does the page have keyboard focus, as far as this instance knows? *>
	bool page_focused;
	<* What the page is doing (owned, with `allocator`). *>
	PageStatus status_;
	<* The egui theme the page was last given. *>
	bool has_theme;
	Theme theme;
	<* The page style (owned). *>
	PageStyle style_;
	<* The last style sheet given to the page (owned). *>
	bool has_sheet;
	Css sheet;
	<* The script that applies `sheet` (owned). *>
	bool has_style_script;
	JavaScript style_script;
	PageTrust trust_;
	bool error_page_on_failure_;
}

<*
 Close the page and release the instance (Rust: `Drop`).
*>
fn void WebViewInstance.free(&self)
{
	if (self.backend) self.backend.destroy();
	self.backend = null;
	self.engine.release();
	self.status_.free(self.allocator);
	self.style_.free(self.allocator);
	if (self.has_sheet) alloc::free(self.allocator, self.sheet.ptr);
	if (self.has_style_script) alloc::free(self.allocator, self.style_script.ptr);
	self.has_sheet = self.has_style_script = false;
}

<* Rust: `Debug`. *>
fn sz? WebViewInstance.to_format(&self, Formatter* f) @dynamic
	=> f.printf("WebViewInstance { id: %s, backend: %s, status: %s, trust: %s }", self.id_, self.backend_name(), self.status_, self.trust_);

<* Set the default look of pages that don't define their own style (Rust: `WebViewInstance::set_page_style`). *>
fn void WebViewInstance.set_page_style(&self, Context* ctx, PageStyle style)
{
	if (self.style_.eq(&style)) return;
	PageStyle copy = style.copy(self.allocator);
	self.style_.free(self.allocator);
	self.style_ = copy;
	self.update_style_sheet(ctx);
}

<* The current page style setting (Rust: `WebViewInstance::page_style`). *>
fn PageStyle* WebViewInstance.page_style(&self) => &self.style_;

<* Give the page the style sheet of its style, if that changed (crate-private in Rust: `update_style_sheet`). *>
fn void WebViewInstance.update_style_sheet(&self, Context* ctx) @private
{
	if (self.style_.kind == ENGINE_DEFAULT && !self.has_sheet) return;
	@pool()
	{
		Css? css = self.style_.css(ctx, tmem);
		if (catch css)
		{
			if (!self.has_sheet) return;
		}
		else
		{
			if (self.has_sheet && (String)self.sheet == (String)css) return;
		}
		Css sheet_value;
		Css* sheet = null;
		if (try c = css)
		{
			sheet_value = c;
			sheet = &sheet_value;
		}
		JavaScript script = style_script(self.allocator, sheet);
		self.backend.set_document_start_script(sheet ? &script : null);
		self.backend.apply_style(script);
		if (self.has_style_script) alloc::free(self.allocator, self.style_script.ptr);
		if (self.has_sheet) alloc::free(self.allocator, self.sheet.ptr);
		if (sheet)
		{
			self.style_script = script;
			self.has_style_script = true;
			self.sheet = (Css)((String)*sheet).copy(self.allocator);
			self.has_sheet = true;
		}
		else
		{
			alloc::free(self.allocator, script.ptr);
			self.has_style_script = false;
			self.has_sheet = false;
		}
	};
}

<* Give the page egui's theme, if it changed (crate-private in Rust: `update_theme`). *>
fn void WebViewInstance.update_theme(&self, Context* ctx) @private
{
	Theme theme = ctx.theme();
	if (self.has_theme && self.theme == theme) return;
	self.backend.set_theme(theme);
	self.theme = theme;
	self.has_theme = true;
}

<*
 Set how much the app trusts the page (Rust: `WebViewInstance::set_trust`). On the web this reloads the current
 source under the new trust; natively the engine keeps every page apart from the app regardless.
*>
fn void WebViewInstance.set_trust(&self, PageTrust trust)
{
	self.trust_ = trust;
	self.backend.set_trust(trust);
}

<* The current trust level (Rust: `WebViewInstance::trust`). *>
fn PageTrust WebViewInstance.trust(&self) => self.trust_;

<* A short name for the engine showing the page, such as "WebView2" (Rust: `WebViewInstance::backend_name`). *>
fn String WebViewInstance.backend_name(&self) => self.backend ? self.backend.name() : "none";

<*
 Position the page where its embedded view was placed in the last pass, or hide it if it is not in `outputs`; call
 it from `eframe::App.output_hook` with `output.platform_output.embedded_views` (Rust: `WebViewInstance::place`).
*>
fn void WebViewInstance.place(&self, Context* ctx, EmbeddedViewOutput[] outputs)
{
	EmbeddedViewOutput* found = null;
	foreach (&o : outputs)
	{
		if (o.id == self.id_ && o.visible.is_positive()) found = o;
	}
	self.update_theme(ctx);
	self.update_style_sheet(ctx);
	self.backend.place(ctx, found);
}

<* The id the webview was created with (Rust: `WebViewInstance::id`). *>
fn Id WebViewInstance.id(&self) => self.id_;

<* What the page is doing, as of the latest `ui` call (Rust: `WebViewInstance::status`). *>
fn PageStatus* WebViewInstance.status(&self) => &self.status_;

<*
 Whether `ui` shows a built-in error page for failed or crashed loads (Rust:
 `WebViewInstance::set_error_page_on_failure`, default true).
*>
fn void WebViewInstance.set_error_page_on_failure(&self, bool error_page_on_failure) => self.error_page_on_failure_ = error_page_on_failure;

<* Replace the current page with `source` (Rust: `WebViewInstance::load`). *>
fn void WebViewInstance.load(&self, WebViewSource* source) => self.backend.load(source);

<* Load the page at `url` (Rust: `WebViewInstance::load_url`). *>
fn void WebViewInstance.load_url(&self, Url url)
{
	WebViewSource source = web_view_source::url(url);
	self.backend.load(&source);
}

<* Run `script` in the page; exceptions are usually not reported (Rust: `WebViewInstance::evaluate_script`). *>
fn void WebViewInstance.evaluate_script(&self, JavaScript script) => self.backend.evaluate_script(script);
<* Reload the current page (Rust: `WebViewInstance::reload`). *>
fn void WebViewInstance.reload(&self) => self.backend.reload();
<* Navigate back in the session history (Rust: `WebViewInstance::back`). *>
fn void WebViewInstance.back(&self) => self.backend.back();
<* Navigate forward in the session history (Rust: `WebViewInstance::forward`). *>
fn void WebViewInstance.forward(&self) => self.backend.forward();
<* Does `back` have a page to go to? (Rust: `WebViewInstance::can_go_back`). *>
fn bool WebViewInstance.can_go_back(&self) => self.backend.can_go_back();
<* Does `forward` have a page to go to? (Rust: `WebViewInstance::can_go_forward`). *>
fn bool WebViewInstance.can_go_forward(&self) => self.backend.can_go_forward();

<*
 The backend's events since the last call, folded into the status (crate-private in Rust: `take_events`), allocated
 with `allocator`. A load re-applies the style script, for engines without a document-start hook and documents that
 began before the script was set.
*>
fn WebViewEvent[] WebViewInstance.take_events(&self, Allocator allocator)
{
	WebViewEvent[] events = self.backend.take_events(allocator);
	bool loaded = false;
	foreach (&e : events)
	{
		self.status_.update(self.allocator, e);
		if (e.kind == LOADING || e.kind == LOADED) loaded = true;
	}
	if (loaded && self.has_style_script) self.backend.apply_style(self.style_script);
	return events;
}

<* Give focus back to egui, if the page has it (crate-private in Rust: `blur`). *>
fn void WebViewInstance.blur_page(&self)
{
	if (!self.page_focused) return;
	self.page_focused = false;
	self.backend.blur();
}

<*
 Did the page move the focus on its own? (crate-private in Rust: `poll_focus`).
 @return? NOT_FOUND : "no"
*>
fn FocusChange? WebViewInstance.poll_focus(&self)
{
	if (try direction = self.backend.poll_focus_left())
	{
		// The browser tabbing past the page's edges while egui did not give it the focus.
		if (!self.page_focused) return NOT_FOUND~;
		self.page_focused = false;
		// Blur now, so the page can't take the focus back in the next pass.
		self.backend.blur();
		return { .gained = false, .has_direction = true, .direction = direction };
	}
	if (!self.page_focused && self.backend.has_focus())
	{
		self.page_focused = true;
		return { .gained = true };
	}
	return NOT_FOUND~;
}

<*
 Allocate and show the page's widget, applying a focus change of the page to egui; returns a focus change egui made
 for the page in `out` (crate-private in Rust: `show_widget`).
*>
fn Response show_page_widget(Ui* ui, PageWidget widget, Id id, Vec2 size, FocusChange* change, bool page_focused, FocusChange* out, bool* has_out)
{
	Memory* memory = ui.ctx.memory();
	if (change && !change.gained && memory.has_focus(id))
	{
		// Focus leaves before the widget is allocated, so egui moves it on from this widget.
		if (change.has_direction)
		{
			memory.move_focus(change.direction);
		}
		else
		{
			memory.surrender_focus(id);
		}
	}
	Response response = widget.allocate(ui, id, size);
	page_widget_show(widget, ui, &response);
	if (change && change.gained) response.request_focus();
	*has_out = false;
	if (response.has_focus() && !page_focused && !(change && change.gained))
	{
		*out = { .gained = true };
		if (try via = response.focused_via())
		{
			if (via == NEXT || via == PREVIOUS)
			{
				out.has_direction = true;
				out.direction = via;
			}
		}
		*has_out = true;
	}
	else if (!response.has_focus() && page_focused && !(change && !change.gained))
	{
		*out = { .gained = false };
		*has_out = true;
	}
	return response;
}

<* Apply a focus change egui made to the page (crate-private in Rust: `apply_focus`). *>
fn void WebViewInstance.apply_focus(&self, FocusChange change)
{
	if (change.gained)
	{
		// Without a direction, keep the element the page had focused.
		if (change.has_direction || !self.backend.has_focus()) self.backend.focus(change.has_direction ? change.direction : NONE);
		self.page_focused = true;
	}
	else
	{
		self.page_focused = false;
		self.backend.blur();
	}
}

<*
 Show the page in a rect of `size` and return the events since the last call (Rust: `WebViewInstance::ui`). A failed
 or crashed page is replaced by an error page (see `set_error_page_on_failure`).
*>
fn WebViewResponse WebViewInstance.ui(&self, Ui* ui, Vec2 size)
{
	Allocator frame = ui.ctx.frame_allocator();
	WebViewEvent[] events = self.take_events(frame);
	if (!ui.ctx.memory().has_focus(self.id_)) self.blur_page();
	FocusChange? change = self.poll_focus();
	FocusChange change_value;
	FocusChange* change_ptr = null;
	if (try c = change)
	{
		change_value = c;
		change_ptr = &change_value;
	}

	Response response;
	ErrorPageShown? shown = self.error_page_on_failure_ ? error_page_show(ui, self.id_, size, &self.status_) : NOT_FOUND~;
	if (try shown)
	{
		response = shown.response;
		switch (shown.recovery)
		{
			case LOAD:
				Url url = shown.url.copy(tmem);
				self.load_url(url);
			case RELOAD:
				self.reload();
			case NONE:
				break;
		}
	}
	else
	{
		FocusChange out;
		bool has_out;
		response = show_page_widget(ui, self.widget, self.id_, size, change_ptr, self.page_focused, &out, &has_out);
		if (has_out) self.apply_focus(out);
	}
	return { .events = events, .status = self.status_.copy(frame), .response = response };
}

module egui_webview::webview_instance;
import egui_webview, egui, eframe, raw_window_handle, std::core::env;

<*
 Create a webview with the platform's default backend in the root window that `embedded_views` belongs to (Rust:
 `WebViewInstance::new`), loading `source`. The instance allocates with `allocator`; release it with `free`.
 @return? egui_webview::NO_RUNTIME, egui_webview::UNSUPPORTED, egui_webview::UNSUPPORTED_WINDOW, egui_webview::BACKEND
*>
fn WebViewInstance? new(Allocator allocator, Context* ctx, Id id, WebViewSource* source, eframe::EmbeddedViews* embedded_views)
{
	$if env::WASM:
		return egui_webview::UNSUPPORTED~;
	$else
		Engine engine = egui_webview::runtime::engine()!;
		defer catch engine.release();
		if (web_backend::current() == CEF)
		{
			// The CEF backend holds an engine of its own.
			WebViewInstance instance = new_cef(allocator, ctx, id, source)!;
			engine.release();
			return instance;
		}
		NativeWindowHandle window = (embedded_views.window_handle() ?? egui_webview::UNSUPPORTED_WINDOW~)!;
		Backend backend = egui_webview::create_platform_backend(allocator, ctx, source, window)!;
		WebViewInstance instance = with_backend(allocator, id, backend);
		instance.engine = engine;
		// The theme before the first paint.
		instance.update_theme(ctx);
		return instance;
	$endif
}

<*
 Create a webview that CEF (Chromium) renders off screen into an egui texture (Rust: `WebViewInstance::new_cef`).

 This works with every egui renderer on every native platform. `new` uses it when the `EGUI_WEBVIEW_BACKEND`
 environment variable is `cef`. It needs a running `Runtime`, made first in `main`, and CEF's files on the machine
 (`cef_status`, `cef_install`). Native only: like Rust's (`cfg(cef_backend)`), it doesn't exist on wasm32.
 @return? egui_webview::NO_RUNTIME, egui_webview::CEF_NOT_INSTALLED, egui_webview::CEF_CREATE_BROWSER, egui_webview::CEF_INITIALIZE, egui_webview::CEF_LOAD_LIBRARY
*>
fn WebViewInstance? new_cef(Allocator allocator, Context* ctx, Id id, WebViewSource* source) @feat(!WASM)
	=> new_cef_with_options(allocator, ctx, id, source, cef_options::default_());

<*
 `new_cef`, with options that control how CEF renders the page (Rust: `WebViewInstance::new_cef_with_options`).
 Native only, like `new_cef`.
 @return? egui_webview::NO_RUNTIME, egui_webview::CEF_NOT_INSTALLED, egui_webview::CEF_CREATE_BROWSER, egui_webview::CEF_INITIALIZE, egui_webview::CEF_LOAD_LIBRARY
*>
fn WebViewInstance? new_cef_with_options(Allocator allocator, Context* ctx, Id id, WebViewSource* source, CefOptions options) @feat(!WASM)
{
	CefBackend* backend = egui_webview::cef_backend_new(ctx, source, options)!;
	WebViewInstance instance = with_backend(allocator, id, backend);
	// The theme before the first paint.
	instance.update_theme(ctx);
	return instance;
}

<*
 A webview that shows its page through `backend` (Rust: `WebViewInstance::with_backend`), which it owns from now on
 (`free` calls `backend.destroy()`).
*>
fn WebViewInstance with_backend(Allocator allocator, Id id, Backend backend)
{
	return {
		.allocator = allocator,
		.id_ = id,
		.backend = backend,
		.widget = backend.widget(),
		.trust_ = ISOLATED,
		.error_page_on_failure_ = true,
	};
}
