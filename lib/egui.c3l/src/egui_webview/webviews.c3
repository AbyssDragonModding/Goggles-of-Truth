<*
 A web page shown with one call (webviews.rs, mailbox.rs): the `WebView` builder that any code with a `Ui` can use,
 and the `WebViews` registry that owns the pages.

 Pages can't be held by the widget code, so the two talk through a mailbox in egui's context data. During a pass,
 `WebView.show` writes its requests into the mailbox. After the pass, `WebViews.update` acts on them, and records what
 each page did; the widget reads that in the next pass.
*>
module egui_webview;
import egui, emath, std::io, std::collections::list, eframe, raw_window_handle, std::core::env, std::core::string;

<* After this many root passes without `WebViews.update`, the widgets say the call seems to be missing. *>
const ulong MAX_PASSES_WITHOUT_UPDATE = 10;
<* Where the mailbox lives in egui's context data. *>
const Id MAILBOX_ID @private = (Id)0x6567_7569_7765_6276; // "eguiwebv"

<* What a `WebView` asked of its page (crate-private in Rust: `mailbox::Command`). *>
enum CommandType : char
{
	LOAD,
	RELOAD,
	BACK,
	FORWARD,
	EVALUATE_SCRIPT,
	FOCUS,
}

<* A queued request for a page. The source and script are owned by the mailbox's allocator. *>
struct Command
{
	CommandType type;
	WebViewSource source;
	JavaScript script;
	FocusChange focus;
}

<*
 The `CommandKind` of the command, for error reports (Rust: `Command::kind`).
 @return? NOT_FOUND : "a focus change, which can't fail"
*>
fn CommandKind? Command.kind(&self)
{
	switch (self.type)
	{
		case LOAD: return LOAD;
		case RELOAD: return RELOAD;
		case BACK: return BACK;
		case FORWARD: return FORWARD;
		case EVALUATE_SCRIPT: return EVALUATE_SCRIPT;
		case FOCUS: return NOT_FOUND~;
	}
}

fn void Command.free(&self, Allocator allocator)
{
	self.source.free(allocator);
	if (self.script.ptr) alloc::free(allocator, self.script.ptr);
}

<*
 What a `WebView` asked for, and what its page did (crate-private in Rust: `mailbox::WebViewState` + `UiState`).
 Created only by `WebView.show`. Everything is owned by the mailbox's allocator.
*>
struct WebViewState
{
	Id id;
	bool has_source;
	WebViewSource source;
	<* Did `show` change the source since the last update? *>
	bool source_changed;
	PageStyle style;
	PageTrust trust;
	bool alive_ever;
	ulong alive_pass;
	bool shown_ever;
	ulong shown_pass;
	List{Command} commands;
	List{WebViewEvent} events;
	PageStatus status;
	<* The page's widget, once the page exists. *>
	bool has_widget;
	PageWidget widget;
	<* Why the page could not be created (null: no error). *>
	Error widget_error;
	String widget_error_message;
	<* The focus change of the page for egui, for the next pass. *>
	bool has_pending_focus;
	FocusChange pending_focus;
	<* Does the page have keyboard focus (as of the last update)? *>
	bool page_focused;
}

fn void WebViewState.free(&self, Allocator allocator)
{
	self.source.free(allocator);
	self.style.free(allocator);
	foreach (&c : self.commands) c.free(allocator);
	self.commands.free();
	foreach (&e : self.events) e.free(allocator);
	self.events.free();
	self.status.free(allocator);
	if (self.widget_error_message.ptr) alloc::free(allocator, self.widget_error_message.ptr);
}

<* Was the view shown or kept alive in the pass before `pass`? (Rust: `was_alive`). *>
fn bool WebViewState.was_alive(&self, ulong pass) => self.alive_ever && self.alive_pass + 1 == pass;
<* Was the view shown in the pass before `pass`? (Rust: `was_shown`). *>
fn bool WebViewState.was_shown(&self, ulong pass) => self.shown_ever && self.shown_pass + 1 == pass;

<* The mailbox between `WebView` and `WebViews` (crate-private in Rust: `mailbox::Mailbox`). Owned by `WebViews`. *>
struct Mailbox
{
	Allocator allocator;
	<* The widget a page uses before it exists, so an embedded page gets its rect in its first pass. *>
	bool has_fallback_widget;
	EmbeddedWidget fallback_widget;
	List{WebViewState*} views;
	<* The root pass count when `update` last ran (or when the registry was created). *>
	ulong updated_pass;
}

<* The state of `id`, or null. *>
fn WebViewState* Mailbox.view(&self, Id id)
{
	foreach (v : self.views) if (v.id == id) return v;
	return null;
}

<* Has `update` not run for `MAX_PASSES_WITHOUT_UPDATE` passes? (Rust: `is_update_overdue`). *>
fn bool Mailbox.is_update_overdue(&self, ulong pass) => pass >= self.updated_pass + MAX_PASSES_WITHOUT_UPDATE;

<* Where egui's context data keeps the mailbox. *>
struct MailboxSlot @private
{
	Mailbox* mailbox;
}

<* The mailbox installed in `ctx`, or null (Rust: `Mailbox::of`). *>
fn Mailbox* mailbox_of(Context* ctx)
{
	MailboxSlot* slot = ctx.data().get(MAILBOX_ID, MailboxSlot);
	return slot ? slot.mailbox : null;
}

<* Install `mailbox` in `ctx` (Rust: `Mailbox::install`). *>
fn void mailbox_install(Context* ctx, Mailbox* mailbox) => ctx.data().get_or_default(MAILBOX_ID, MailboxSlot).mailbox = mailbox;

<* Push a command for `id`, if a `WebView` shows it (Rust: `with_view_state` + `push_command`). *>
fn void push_command(Context* ctx, Id id, Command command)
{
	Mailbox* mailbox = mailbox_of(ctx);
	WebViewState* state = mailbox ? mailbox.view(id) : null;
	if (!state)
	{
		if (mailbox) command.free(mailbox.allocator);
		return;
	}
	state.commands.push(command);
	ctx.request_repaint();
}

// ---------------------------------------------------------------------------
// WebView

<*
 A web page shown with one call (Rust: `egui_webview::WebView`). A builder: set what to show, then `show(ui)`. Its
 page is held by the app's `WebViews`, so it works where a `WebViewInstance` can't be held. Borrows everything it is
 given until `show` returns.
*>
struct WebView
{
	Id id_;
	bool has_source;
	WebViewSource source_;
	PageStyle style_;
	PageTrust trust_;
	bool error_page_on_failure_;
	bool has_size;
	Vec2 size_;
}

<* Show the page at `url`; it loads again only when the value changes (Rust: `WebView::url`). *>
fn WebView WebView.url(self, Url url) { self.has_source = true; self.source_ = web_view_source::url(url); return self; }
<* Show the HTML document `html`; it loads again only when the value changes (Rust: `WebView::html`). *>
fn WebView WebView.html(self, String html) { self.has_source = true; self.source_ = web_view_source::html(html); return self; }
<* Show `source`, a URL or HTML (Rust: `WebView::source`). *>
fn WebView WebView.source(self, WebViewSource source) { self.has_source = true; self.source_ = source; return self; }
<* The default look of the page for content that sets no style. Default: `ENGINE_DEFAULT` (Rust: `WebView::style`). *>
fn WebView WebView.style(self, PageStyle style) { self.style_ = style; return self; }
<* How much the app trusts the page. Default: `ISOLATED` (Rust: `WebView::trust`). *>
fn WebView WebView.trust(self, PageTrust trust) { self.trust_ = trust; return self; }
<* Replace a page that fails or crashes with an error page. Default: true (Rust: `WebView::error_page_on_failure`). *>
fn WebView WebView.error_page_on_failure(self, bool error_page_on_failure) { self.error_page_on_failure_ = error_page_on_failure; return self; }
<* The size of the page's rect. Default: all available space (Rust: `WebView::size`). *>
fn WebView WebView.size(self, Vec2 size) { self.has_size = true; self.size_ = size; return self; }

<* Rust: `Debug`. *>
fn sz? WebView.to_format(&self, Formatter* f) @dynamic => f.printf("WebView { id: %s, source: %s }", self.id_, self.source_);

<* A message in place of the page. *>
fn Response placeholder(Ui* ui, Id id, Vec2 size, String text) @private
{
	Rect rect = ui.allocate_space(size);
	Response response = ui.interact(rect, id, sense::hover());
	if (ui.is_rect_visible(rect))
	{
		Ui child = ui.new_child(ui_builder::new().max_rect(rect).layout(layout::top_down(CENTER)));
		child.set_clip_rect(rect.intersect(ui.clip_rect()));
		child.add(&&label::new(rich_text::new(text).weak()));
	}
	return response;
}

<*
 Show the page and return the events it produced since the last call (Rust: `WebView::show`). The events and status
 are in the frame allocator.
*>
fn WebViewResponse WebView.show(self, Ui* ui)
{
	Context* ctx = ui.ctx;
	Allocator frame = ctx.frame_allocator();
	Vec2 size = self.has_size ? self.size_ : ui.available_size();
	Mailbox* mailbox = mailbox_of(ctx);
	if (!mailbox)
	{
		return { .response = placeholder(ui, self.id_, size, "This app has no egui_webview::WebViews") };
	}
	ulong pass = ctx.cumulative_pass_nr();
	if (mailbox.is_update_overdue(pass))
	{
		return { .response = placeholder(ui, self.id_, size, "WebViews.update isn't called from the app's output_hook") };
	}
	Allocator a = mailbox.allocator;
	WebViewState* state = mailbox.view(self.id_);
	if (!state)
	{
		state = alloc::new(a, WebViewState, { .id = self.id_ });
		state.commands.init(a);
		state.events.init(a);
		mailbox.views.push(state);
	}
	bool was_shown = state.was_shown(pass);
	state.shown_ever = state.alive_ever = true;
	state.shown_pass = state.alive_pass = pass;
	if (self.has_source && (!state.has_source || !state.source.eq(&self.source_)))
	{
		state.source.free(a);
		state.source = self.source_.copy(a);
		state.has_source = true;
		state.source_changed = true;
	}
	if (!state.style.eq(&self.style_))
	{
		state.style.free(a);
		state.style = self.style_.copy(a);
	}
	state.trust = self.trust_;

	WebViewEvent[] events = alloc::new_array(frame, WebViewEvent, state.events.len());
	foreach (i, &e : state.events)
	{
		events[i] = e.copy(frame);
		e.free(a);
	}
	state.events.clear();
	PageStatus status = state.status.copy(frame);
	FocusChange change_value;
	FocusChange* change = null;
	if (state.has_pending_focus && was_shown)
	{
		change_value = state.pending_focus;
		change = &change_value;
	}
	state.has_pending_focus = false;

	WebViewResponse out = { .events = events, .status = status };
	if (!state.has_widget)
	{
		if (state.widget_error)
		{
			out.error = state.widget_error;
			out.error_message = state.widget_error_message.copy(frame);
			// A missing CEF gets the install UI in place of the error's text (Rust: `offer_install`; no CEF on the web).
			$if !env::WASM:
				if (state.widget_error == CEF_NOT_INSTALLED)
				{
					cef_install_ui(ui);
					out.response = ui.interact(ui.min_rect(), self.id_, sense::hover());
					return out;
				}
			$endif
			String text = state.widget_error_message.len
				? string::format(frame, "%s: %s", error_to_string(state.widget_error), state.widget_error_message)
				: error_to_string(state.widget_error);
			out.response = placeholder(ui, self.id_, size, text);
			return out;
		}
		if (!mailbox.has_fallback_widget)
		{
			out.response = placeholder(ui, self.id_, size, "");
			return out;
		}
	}
	if (self.error_page_on_failure_)
	{
		if (try shown = error_page_show(ui, self.id_, size, &state.status))
		{
			out.response = shown.response;
			switch (shown.recovery)
			{
				case LOAD:
					push_command(ctx, self.id_, { .type = LOAD, .source = web_view_source::url(shown.url).copy(a) });
				case RELOAD:
					push_command(ctx, self.id_, { .type = RELOAD });
				case NONE:
					break;
			}
			return out;
		}
	}
	PageWidget widget = state.has_widget ? state.widget : (PageWidget)&mailbox.fallback_widget;
	FocusChange focus_out;
	bool has_focus_out;
	out.response = show_page_widget(ui, widget, self.id_, size, change, state.page_focused, &focus_out, &has_focus_out);
	if (has_focus_out)
	{
		state.page_focused = focus_out.gained;
		push_command(ctx, self.id_, { .type = FOCUS, .focus = focus_out });
	}
	return out;
}

module egui_webview::web_view;
import egui_webview, egui;

<* A webview for `id`, which shows an empty page unless a URL or HTML is set (Rust: `WebView::new`). *>
fn WebView new(Id id) => { .id_ = id, .error_page_on_failure_ = true };

<*
 Keep the page of `id` alive in this pass without showing it, and return its events (Rust: `WebView::keep_alive`),
 in the frame allocator. Does nothing for a page that was never shown.
*>
fn WebViewEvent[] keep_alive(Context* ctx, Id id)
{
	Mailbox* mailbox = egui_webview::mailbox_of(ctx);
	WebViewState* state = mailbox ? mailbox.view(id) : null;
	if (!state) return {};
	state.alive_ever = true;
	state.alive_pass = ctx.cumulative_pass_nr();
	Allocator frame = ctx.frame_allocator();
	WebViewEvent[] events = alloc::new_array(frame, WebViewEvent, state.events.len());
	foreach (i, &e : state.events)
	{
		events[i] = e.copy(frame);
		e.free(mailbox.allocator);
	}
	state.events.clear();
	return events;
}

<* Replace the page of `id` with `source` (Rust: `WebView::load`). *>
fn void load(Context* ctx, Id id, WebViewSource source)
{
	Mailbox* mailbox = egui_webview::mailbox_of(ctx);
	if (!mailbox) return;
	egui_webview::push_command(ctx, id, { .type = LOAD, .source = source.copy(mailbox.allocator) });
}
<* Load `url` into the page of `id` (Rust: `WebView::load_url`). *>
fn void load_url(Context* ctx, Id id, Url url) => load(ctx, id, web_view_source::url(url));
<* Run `script` in the page of `id` (Rust: `WebView::evaluate_script`). *>
fn void evaluate_script(Context* ctx, Id id, JavaScript script)
{
	Mailbox* mailbox = egui_webview::mailbox_of(ctx);
	if (!mailbox) return;
	egui_webview::push_command(ctx, id, { .type = EVALUATE_SCRIPT, .script = (JavaScript)((String)script).copy(mailbox.allocator) });
}
<* Reload the page of `id` (Rust: `WebView::reload`). *>
fn void reload(Context* ctx, Id id) => egui_webview::push_command(ctx, id, { .type = RELOAD });
<* Navigate the page of `id` back in its history (Rust: `WebView::back`). *>
fn void back(Context* ctx, Id id) => egui_webview::push_command(ctx, id, { .type = BACK });
<* Navigate the page of `id` forward in its history (Rust: `WebView::forward`). *>
fn void forward(Context* ctx, Id id) => egui_webview::push_command(ctx, id, { .type = FORWARD });

module egui_webview;
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list, eframe;

// ---------------------------------------------------------------------------
// WebViews
<*
 Makes the page of a `WebView` (Rust: the `create` closure of `WebViews::with_factory`). Allocate the instance with
 `allocator`.
*>
alias WebViewFactory = fn WebViewInstance?(Allocator allocator, Context* ctx, Id id, WebViewSource* source, void* user);

<* A page of `WebViews` (the registry's side of a `WebViewState`). *>
struct Page @private
{
	Id id;
	bool exists;
	WebViewInstance instance;
	PageTrust trust;
	<* Creation failed for `failed_source` (owned): it is not retried until the source changes. *>
	bool failed;
	WebViewSource failed_source;
	<* Where the page is (owned), from its LOADING / LOADED events. *>
	bool has_url;
	Url url;
}

<*
 Owns the pages of every `WebView` in an app (Rust: `egui_webview::WebViews`).

 Keep one in your app, created with `web_views::new(mem, &cc.egui_ctx, cc.embedded_views())`; show pages with
 `web_view::new(id).url(...).show(ui)`; call `update(ctx, output)` from `eframe::App.output_hook` every frame; release
 it with `free`. A page exists only while it is shown: in the first frame where neither `WebView.show` nor
 `web_view::keep_alive` is called for it, `update` closes it.
*>
struct WebViews
{
	Allocator allocator;
	Context* ctx;
	Mailbox* mailbox;
	WebViewFactory create;
	void* create_user;
	List{Page} pages;
	<* For the default factory. *>
	eframe::EmbeddedViews embedded_views;
}

<* Close every page and release the registry (Rust: `Drop`). *>
fn void WebViews.free(&self)
{
	foreach (&p : self.pages) self.close_page(p);
	self.pages.free();
	if (self.mailbox)
	{
		if (mailbox_of(self.ctx) == self.mailbox) self.ctx.data().remove(MAILBOX_ID, MailboxSlot);
		foreach (v : self.mailbox.views)
		{
			v.free(self.allocator);
			alloc::free(self.allocator, v);
		}
		self.mailbox.views.free();
		alloc::free(self.allocator, self.mailbox);
		self.mailbox = null;
	}
}

<* Rust: `Debug`. *>
fn sz? WebViews.to_format(&self, Formatter* f) @dynamic => f.printf("WebViews { pages: %d }", self.pages.len());

fn void WebViews.close_page(&self, Page* p) @private
{
	if (p.exists) p.instance.free();
	p.exists = false;
	p.failed_source.free(self.allocator);
	p.url.free(self.allocator);
}

fn Page* WebViews.page(&self, Id id) @private
{
	foreach (&p : self.pages) if (p.id == id) return p;
	return null;
}

<*
 The post-frame work for all pages (Rust: `WebViews::update`): it creates new pages, runs their commands, moves
 keyboard focus, places each page at its egui rect, and closes the pages that were not shown. Call it from
 `eframe::App.output_hook` every frame.
*>
fn void WebViews.update(&self, Context* ctx, FullOutput* output)
{
	// egui's memory may have been reset.
	mailbox_install(ctx, self.mailbox);
	Mailbox* mailbox = self.mailbox;
	Allocator a = self.allocator;
	ulong pass = ctx.cumulative_pass_nr();
	mailbox.updated_pass = pass;

	// Drop the views that were neither shown nor kept alive in the latest pass.
	for (sz i = mailbox.views.len(); i > 0; i--)
	{
		WebViewState* v = mailbox.views[i - 1];
		if (v.was_alive(pass)) continue;
		v.free(a);
		alloc::free(a, v);
		mailbox.views.remove_at(i - 1);
	}
	// Close the pages whose view is gone.
	for (sz i = self.pages.len(); i > 0; i--)
	{
		Page* p = &self.pages[i - 1];
		if (mailbox.view(p.id)) continue;
		self.close_page(p);
		self.pages.remove_at(i - 1);
	}
	// CEF is there for every page that waits for it, or for none. Finding out takes a look at the file system, so
	// ask once.
	bool waits_for_cef;
	foreach (&p : self.pages)
	{
		WebViewState* v = mailbox.view(p.id);
		if (p.failed && v && v.widget_error == CEF_NOT_INSTALLED) waits_for_cef = true;
	}
	bool cef_arrived = waits_for_cef && cef_is_installed();
	foreach (v : mailbox.views) self.update_page(ctx, output, v, pass, cef_arrived);
}

<* Whether CEF's files are on this machine now (Rust: `cef_is_installed`). Never on the web, which has no CEF. *>
fn bool cef_is_installed() @private
{
	$if env::WASM:
		return false;
	$else
		return cef_status().is_installed();
	$endif
}

<* Turn the commands of a page that doesn't exist into `COMMAND_FAILED` events. *>
fn void fail_commands(WebViewState* state, Allocator a, Command[] commands, Error error, String message) @private
{
	foreach (&c : commands)
	{
		if (try kind = c.kind())
		{
			WebViewEvent e = web_view_event::command_failed(kind, error, message);
			state.events.push(e.copy(a));
		}
	}
}

<*
 The post-frame work of one page (Rust: `update_page`). `cef_arrived` is whether CEF is now there for the pages that
 wait for it.
*>
fn void WebViews.update_page(&self, Context* ctx, FullOutput* output, WebViewState* state, ulong pass, bool cef_arrived) @private
{
	Allocator a = self.allocator;
	bool shown = state.was_shown(pass);
	Page* page = self.page(state.id);
	if (!page)
	{
		self.pages.push({ .id = state.id });
		page = &self.pages[^1];
	}
	bool source_changed = state.source_changed;
	state.source_changed = false;
	WebViewSource empty = web_view_source::html("");
	WebViewSource* source = state.has_source ? &state.source : &empty;

	bool retry = cef_arrived && state.widget_error == CEF_NOT_INSTALLED;
	if (!page.exists && (!page.failed || source_changed || retry))
	{
		// A page with a trust other than the default is created empty, so its source only loads once it has its trust.
		bool trusted = state.trust != ISOLATED;
		WebViewInstance? created = self.create(a, ctx, state.id, trusted ? &empty : source, self.create_user ?: self);
		if (try instance = created)
		{
			page.instance = instance;
			page.exists = true;
			page.failed = false;
			page.failed_source.free(a);
			page.trust = ISOLATED;
			if (state.widget_error_message.ptr) alloc::free(a, state.widget_error_message.ptr);
			state.widget_error = {};
			state.widget_error_message = {};
			if (trusted)
			{
				page.instance.set_trust(state.trust);
				page.trust = state.trust;
				page.instance.load(source);
			}
		}
		else
		{
			fault err = @catch(created);
			page.failed = true;
			page.failed_source.free(a);
			page.failed_source = source.copy(a);
			state.widget_error = err;
		}
	}
	else if (page.exists)
	{
		if (page.trust != state.trust)
		{
			page.instance.set_trust(state.trust);
			page.trust = state.trust;
		}
		if (source_changed)
		{
			// A followed link already is where the app now asks for: don't load it again.
			bool already_there = state.source.kind == URL && page.has_url && page.url.eq(&state.source.url_);
			if (!already_there) page.instance.load(source);
		}
	}

	// The commands, including any that the factory queued.
	Command[] commands = state.commands.array_view();
	if (!page.exists)
	{
		fail_commands(state, a, commands, state.widget_error ? state.widget_error : BACKEND, state.widget_error_message);
		foreach (&c : commands) c.free(a);
		state.commands.clear();
		state.has_widget = false;
		if (shown && state.events.len()) ctx.request_repaint();
		return;
	}
	WebViewInstance* instance = &page.instance;
	@pool()
	{
		instance.set_page_style(ctx, state.style);
	};
	for (sz i = 0; i < state.commands.len(); i++)
	{
		Command* c = &state.commands[i];
		switch (c.type)
		{
			case LOAD: instance.load(&c.source);
			case EVALUATE_SCRIPT: instance.evaluate_script(c.script);
			case RELOAD: instance.reload();
			case BACK: instance.back();
			case FORWARD: instance.forward();
			case FOCUS: instance.apply_focus(c.focus);
		}
	}
	foreach (&c : state.commands) c.free(a);
	state.commands.clear();

	// egui's focus is applied before the page is polled, so a page that just got egui's focus isn't taken for one
	// that took it itself.
	if (try change = instance.poll_focus())
	{
		if (shown)
		{
			state.has_pending_focus = true;
			state.pending_focus = change;
			ctx.request_repaint();
		}
	}
	if (!shown || !ctx.memory().has_focus(state.id)) instance.blur_page();
	state.page_focused = instance.page_focused;

	@pool()
	{
		WebViewEvent[] events = instance.take_events(tmem);
		foreach (&e : events)
		{
			if (e.kind == LOADING || e.kind == LOADED)
			{
				page.url.free(a);
				page.url = e.url.copy(a);
				page.has_url = true;
			}
			state.events.push(e.copy(a));
		}
		if (events.len && shown) ctx.request_repaint();
	};
	PageStatus status = instance.status_.copy(a);
	state.status.free(a);
	state.status = status;
	instance.place(ctx, shown ? output.platform_output.embedded_views : {});
	state.widget = instance.widget;
	state.has_widget = true;
}

module egui_webview::web_views;
import egui_webview, egui, eframe;

<*
 The registry for the `WebView`s of `ctx`, with pages made by the platform's default backend in the window of
 `embedded_views` (Rust: `WebViews::new`). Allocates with `allocator`; release it with `free`.
*>
fn WebViews new(Allocator allocator, Context* ctx, eframe::EmbeddedViews* embedded_views)
{
	WebViews w = with_factory(allocator, ctx, fn WebViewInstance?(Allocator allocator, Context* ctx, Id id, WebViewSource* source, void* user) {
		WebViews* self = user;
		return webview_instance::new(allocator, ctx, id, source, &self.embedded_views);
	});
	w.embedded_views = *embedded_views;
	return w;
}

<*
 The registry for the `WebView`s of `ctx`, with pages made by `create` (Rust: `WebViews::with_factory`). The
 factory's `user` is `user`; with the default (null) it is the `WebViews` itself, which must then stay where it is
 (keep it in the app struct, and don't move it after the first `update`).
*>
fn WebViews with_factory(Allocator allocator, Context* ctx, WebViewFactory create, void* user = null)
{
	Mailbox* mailbox = alloc::new(allocator, Mailbox, { .allocator = allocator, .updated_pass = ctx.cumulative_pass_nr() });
	mailbox.views.init(allocator);
	// A CEF page has a widget of its own, known once the page exists (Rust: `default_widget`, `None` for CEF).
	mailbox.has_fallback_widget = web_backend::current() != CEF;
	mailbox.fallback_widget = egui_webview::platform_default_widget();
	egui_webview::mailbox_install(ctx, mailbox);
	WebViews w = { .allocator = allocator, .ctx = ctx, .mailbox = mailbox, .create = create, .create_user = user };
	w.pages.init(allocator);
	return w;
}
