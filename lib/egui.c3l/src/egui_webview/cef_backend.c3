<*
 A page shown by CEF (chromium/mod.rs, chromium/context.rs, chromium/handlers/*): `CefBackend` drives the browser,
 `CefPage` is what the page's CEF handlers and its egui widget share (Rust: `Context` and its `State`).

 CEF's handlers run on CEF's UI thread, which is egui's thread here, so `CefPage` needs no lock (Rust locks a mutex).
 CEF releases the handlers on any thread, so `CefPage`'s reference count is atomic.
*>
module egui_webview @feat(!WASM);
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list, std::atomic, std::time;
import std::math @norecurse;
import egui_webview::cef_capi;

<* A context menu that CEF asked to show (Rust: `ContextMenu`). *>
struct CefContextMenu
{
	<* Where it opens, in the page's points. *>
	Pos2 pos;
	List{CefMenuItem} items; // labels owned with `mem`
	<* What gets the picked command; one reference. *>
	cef_capi::CefRunContextMenuCallback* callback;
	<* Whether egui showed it already, so its size is known. *>
	bool shown;
}

<* Answer CEF: run `picked`, or nothing; then release the menu. *>
fn void CefContextMenu.finish(&self, bool has_picked, int picked) @private
{
	if (self.callback)
	{
		if (has_picked)
		{
			self.callback.cont(self.callback, picked, cef_capi::EVENTFLAG_NONE);
		}
		else
		{
			self.callback.cancel(self.callback);
		}
		cef_capi::@release(self.callback);
		self.callback = null;
	}
	foreach (&item : self.items) if (item.label.ptr) alloc::free(mem, item.label.ptr);
	self.items.free();
}

<* What `ui` hands to `place` (Rust: `Inbox`). *>
struct CefInbox
{
	<* Release the mouse buttons and the pointer, as the page was disabled. *>
	bool release_pointer;
	<* The input of the passes since the last `place`, oldest first. *>
	List{CefBatch} batches;
	<* The menu that egui closed, and the command picked in it. *>
	bool has_menu_done;
	CefContextMenu menu_done;
	bool has_picked;
	int picked;
}

<* Release what is in the inbox (cancelling a finished menu). *>
fn void CefInbox.free(&self) @private
{
	foreach (&b : self.batches) b.free();
	self.batches.free();
	if (self.has_menu_done) self.menu_done.finish(false, 0);
	self.has_menu_done = false;
}

<*
 What a page's CEF handlers and its egui widget share (Rust: `chromium::context::Context` with its `State`).
 Reference counted: the backend, the client and each handler hold it.
*>
struct CefPage (PageWidget)
{
	int refs;
	<* The egui context; null once the backend is destroyed, after which the handlers do nothing. *>
	Context* egui_ctx;
	<* The page's events, for `take_events` (copies owned with `mem`; Rust: the `mpsc` channel). *>
	List{WebViewEvent} events;
	<* The size of the page in points, and the pixels per point. *>
	Vec2 size;
	float scale;
	<* The size in pixels that CEF last asked for (Rust: `asked_pixels: Option<Vec2>`). *>
	bool has_asked_pixels;
	Vec2 asked_pixels;
	Layer view;
	Layer popup;
	bool has_popup_placement;
	PopupPlacement popup_placement;
	CursorIcon cursor;
	<* The tooltip (owned with `mem`; empty is none). *>
	String tooltip;
	<* Whether CEF asked for the virtual keyboard, that is, text input goes to the page. *>
	bool keyboard_requested;
	<* Whether the element that has focus in the page is editable. *>
	bool focused_node_editable;
	<* Whether the latest load failed, so that it isn't reported as loaded too. *>
	bool load_failed;
	<* Where the text cursor is in the page, for the IME (Rust: `text_cursor: Option<Rect>`). *>
	bool has_text_cursor;
	Rect text_cursor;
	bool has_context_menu;
	CefContextMenu context_menu;
	<* Focus left the page through its first or last element (Rust: `took_focus_away: Option<FocusDirection>`). *>
	bool has_took_focus_away;
	FocusDirection took_focus_away;
	<* The script that runs when each document starts loading (owned with `mem`; empty is none). *>
	String document_start_script;
	CefInbox inbox;
	<* The pass in which the widget was shown (Rust: `shown_pass: Option<u64>`). *>
	bool has_shown_pass;
	ulong shown_pass;
	<* The page's CEF handlers, which the client owns (one reference each). *>
	void*[7] handlers;
}

<* Add a reference. *>
fn void CefPage.retain(&self) => atomic::fetch_add(&self.refs, 1);

<* Drop a reference; the last one frees the page. *>
fn void CefPage.release(&self)
{
	if (atomic::fetch_sub(&self.refs, 1) != 1) return;
	cef_unregister_page(self);
	foreach (&e : self.events) e.free(mem);
	self.events.free();
	// The egui context may be gone: only the pixels are freed here; `CefBackend.destroy` freed the textures.
	self.view.free_pixels();
	self.popup.free_pixels();
	if (self.tooltip.ptr) alloc::free(mem, self.tooltip.ptr);
	if (self.document_start_script.ptr) alloc::free(mem, self.document_start_script.ptr);
	if (self.has_context_menu) self.context_menu.finish(false, 0);
	self.inbox.free();
	alloc::free(mem, self);
}

<* Send an event to the page's owner, and ask egui for a pass (Rust: `Context::send`). *>
fn void CefPage.send(&self, WebViewEvent event)
{
	if (!self.egui_ctx) return;
	self.events.push(event.copy(mem));
	self.request_repaint();
}

<* Ask egui for a pass (Rust: `Context::request_repaint`). *>
fn void CefPage.request_repaint(&self)
{
	if (self.egui_ctx) self.egui_ctx.request_repaint_of(viewport_id::ROOT);
}

<* Is a frame of `size` pixels one of the current size (Rust: `State::is_frame_current`)? *>
fn bool CefPage.is_frame_current(&self, usz[<2>] size)
{
	if (!self.has_asked_pixels) return true;
	return math::abs(self.asked_pixels.x - (float)size[0]) <= 1 && math::abs(self.asked_pixels.y - (float)size[1]) <= 1;
}

<* Does text input go to the page (Rust: `State::editable`)? *>
fn bool CefPage.editable(&self) => self.keyboard_requested || self.focused_node_editable;

<* The id of the page's context menu (Rust: `context_menu_id`). *>
fn Id cef_context_menu_id(Response* page) @private => page.id.with("context_menu");

<* The page takes clicks and drags (Rust: `PageWidget::allocate for Context`). *>
fn Response CefPage.allocate(&self, Ui* ui, Id id, Vec2 size) @dynamic
{
	Rect rect = ui.allocate_space(size);
	return ui.interact(rect, id, egui::SENSE_CLICK_AND_DRAG);
}

<* Paint the page, and record egui's input for it (Rust: `PageWidget::show for Context`). *>
fn void CefPage.show(&self, Ui* ui, Response* response) @dynamic
{
	Context* ctx = ui.ctx;
	Rect rect = response.rect;
	bool visible = ui.is_rect_visible(rect);
	ulong pass = ctx.cumulative_pass_nr_for(viewport_id::ROOT);
	if (visible)
	{
		self.has_shown_pass = true;
		self.shown_pass = pass;
	}
	self.size = math::round(rect.size());
	self.scale = ctx.pixels_per_point();
	bool menu_open = self.has_context_menu;
	if (visible) self.paint(ui, rect);
	if (!response.enabled)
	{
		response.surrender_focus();
		foreach (&b : self.inbox.batches) b.free();
		self.inbox.batches.clear();
		self.inbox.release_pointer = true;
		if (self.has_context_menu)
		{
			self.has_context_menu = false;
			if (self.inbox.has_menu_done) self.inbox.menu_done.finish(false, 0);
			self.inbox.menu_done = self.context_menu;
			self.inbox.has_menu_done = true;
			self.inbox.has_picked = false;
		}
		return;
	}

	// While the menu is open, the page keeps the focus, unless the user clicks outside of the menu.
	bool keep_focus;
	if (menu_open)
	{
		keep_focus = true;
		InputState* input = ui.input();
		if (input.pointer.any_pressed())
		{
			if (try pos = input.pointer.interact_pos())
			{
				Rect? menu = ctx.memory().area_rect(cef_context_menu_id(response));
				keep_focus = false;
				if (try m = menu) keep_focus = m.contains(pos);
			}
		}
	}
	if (keep_focus && !response.has_focus()) response.request_focus();
	if (response.has_focus())
	{
		ctx.memory().set_focus_lock_filter(response.id, { .tab = true, .horizontal_arrows = true, .vertical_arrows = true, .escape = true });
	}

	CefBatch batch = cef_batch_record(ui, response, self.has_popup_placement, self.popup_placement, !menu_open);
	if (batch.is_empty())
	{
		batch.free();
	}
	else
	{
		if (!self.inbox.batches.allocator) self.inbox.batches.init(mem);
		self.inbox.batches.push(batch);
		usz waiting = (usz)self.inbox.batches.len();
		while (waiting > CEF_MAX_WAITING_BATCHES)
		{
			self.inbox.batches[0].free();
			self.inbox.batches.remove_at(0);
			waiting--;
		}
	}

	self.show_context_menu(ui, response);

	if (response.contains_pointer())
	{
		ctx.set_cursor_icon(self.cursor);
		if (self.tooltip.len) (void)response.on_hover_text(self.tooltip);
	}
	if (response.has_focus() && self.editable())
	{
		Rect cursor = self.has_text_cursor ? self.text_cursor.translate(rect.min) : rect;
		PlatformOutput* output = ctx.output();
		output.has_ime = true;
		output.ime = { .purpose = NORMAL, .rect = rect, .cursor_rect = cursor, .should_interrupt_composition = false };
	}
}

<* Show the context menu that CEF asked for, as an egui menu (Rust: `Context::show_context_menu`). *>
fn void CefPage.show_context_menu(&self, Ui* ui, Response* page) @private
{
	if (!self.has_context_menu) return;
	CefContextMenu* open = &self.context_menu;
	bool first_time = !open.shown;
	open.shown = true;
	CefMenuPick pick = { .menu = open };
	InnerResponse area = area::new(cef_context_menu_id(page))
		.kind(MENU)
		.order(FOREGROUND)
		.fixed_pos(page.rect.min + open.pos)
		.sizing_pass(first_time)
		.layout(layout::top_down_justified(MIN))
		.show(ui.ctx, fn (Ui* ui, void* user) {
			frame::menu(&ui.style).show(ui, fn (Ui* ui, void* user) {
				CefMenuPick* pick = user;
				egui::menu_style(ui.style_mut());
				foreach (&item : pick.menu.items)
				{
					if (item.kind == SEPARATOR)
					{
						ui.separator();
						continue;
					}
					Button button = button::selectable(item.checked, item.label);
					if (ui.add_enabled(item.enabled, &button).clicked())
					{
						pick.has_picked = true;
						pick.picked = item.id;
					}
				}
			}, user);
		}, &pick);
	InputState* input = ui.input();
	bool closed = input.key_pressed(ESCAPE);
	if (!closed && input.pointer.any_pressed())
	{
		if (try pos = input.pointer.interact_pos()) closed = !area.response.rect.contains(pos);
	}
	if (pick.has_picked || closed)
	{
		self.has_context_menu = false;
		if (self.inbox.has_menu_done) self.inbox.menu_done.finish(false, 0);
		self.inbox.menu_done = self.context_menu;
		self.inbox.has_menu_done = true;
		self.inbox.has_picked = pick.has_picked;
		self.inbox.picked = pick.picked;
	}
}

struct CefMenuPick @private
{
	CefContextMenu* menu;
	bool has_picked;
	int picked;
}

<* Paint the view, and the popup widget over it (Rust: `Context::paint`). *>
fn void CefPage.paint(&self, Ui* ui, Rect rect) @private
{
	Context* ctx = ui.ctx;
	Painter painter = ui.painter_at(rect);
	Rect uv = rect::from_min_max({ 0, 0 }, { 1, 1 });
	float ppp = ctx.pixels_per_point();
	// The page's pixels on the screen's pixels.
	Pos2 origin = rect.min.round_to_pixels(ppp);
	if (try texture = self.view.upload(ctx, "egui_webview"))
	{
		Vec2 size = texture.resolution_vec2() / ppp;
		painter.image(texture.id, rect::from_min_size(origin, size), uv, ecolor::color32::WHITE);
	}
	if (self.has_popup_placement)
	{
		if (try texture = self.popup.upload(ctx, "egui_webview_popup"))
		{
			painter.image(texture.id, self.popup_placement.rect.translate(origin), uv, ecolor::color32::WHITE);
		}
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// The backend (mod.rs)

<* The frame rate that CEF is told (Rust: `FrameRate`). *>
struct CefFrameRate
{
	bool has_requested;
	uint requested;
	int told;
	<* When the page was last resized (Rust: `resized_at: Option<Instant>`). *>
	bool has_resized_at;
	Clock resized_at;
}

<* Tell CEF the frame rate, faster for a while after a resize (Rust: `FrameRate::update`). *>
fn void CefFrameRate.update(&self, Context* ctx, cef_capi::CefBrowserHost* host)
{
	int frame_rate = cef_page_frame_rate(ctx, self.has_requested, self.requested);
	if (self.has_resized_at)
	{
		double left = CEF_RESIZE_FRAME_RATE_DURATION - self.resized_at.mark().to_sec();
		if (left <= 0)
		{
			self.has_resized_at = false;
		}
		else
		{
			frame_rate = math::max(frame_rate, CEF_RESIZE_FRAME_RATE);
			ctx.request_repaint_after(left);
		}
	}
	if (self.told != frame_rate)
	{
		host.set_windowless_frame_rate(host, frame_rate);
		self.told = frame_rate;
	}
}

<* A page in a windowless CEF browser (Rust: `CefBackend`). Owned with `mem`; `destroy` closes and frees it. *>
struct CefBackend (Backend)
{
	cef_capi::CefBrowser* browser;
	CefPage* page;
	CefInput input;
	<* Whether CEF was told that the page is hidden. *>
	bool hidden;
	<* The size and scale that CEF was told (Rust: `told_size: Option<(Vec2, f32)>`). *>
	bool has_told_size;
	Vec2 told_size;
	float told_scale;
	CefFrameRate frame_rate;
	Engine engine;
}

<*
 A page in a new windowless CEF browser, loading `source` (Rust: `CefBackend::new`). Starts CEF for the first page.
 @return? NO_RUNTIME, CEF_NOT_INSTALLED, CEF_CREATE_BROWSER, CEF_WRONG_THREAD, CEF_NO_RUNTIME_IN_MAIN, CEF_SHUT_DOWN, CEF_LOAD_LIBRARY, CEF_INITIALIZE
*>
fn CefBackend*? cef_backend_new(Context* ctx, WebViewSource* source, CefOptions options)
{
	Engine engine = cef_initialize(ctx)!;
	CefPage* page = alloc::new(mem, CefPage, {
		.refs = 1,
		.egui_ctx = ctx,
		.size = { 1, 1 },
		.scale = ctx.pixels_per_point(),
		.cursor = DEFAULT,
	});
	page.events.init(mem);
	cef_register_page(page);
	int frame_rate = cef_page_frame_rate(ctx, options.has_frame_rate, options.frame_rate);
	cef_capi::CefBrowser* browser;
	@pool()
	{
		cef_capi::CefWindowInfo window_info = { .size = cef_capi::CefWindowInfo::size, .windowless_rendering_enabled = 1 };
		cef_capi::CefBrowserSettings settings = {
			.size = cef_capi::CefBrowserSettings::size,
			.windowless_frame_rate = frame_rate,
			.background_color = cef_color(options.background_color),
		};
		cef_capi::CefString url = cef_capi::str(cef_source_url(tmem, source));
		// The client's reference goes to CEF.
		browser = cef_capi::g_lib.cef_browser_host_create_browser_sync(&window_info, cef_new_client(page), &url, &settings, null, null);
	};
	if (!browser)
	{
		page.egui_ctx = null;
		page.release();
		engine.release();
		return CEF_CREATE_BROWSER~;
	}
	cef_capi::CefBrowserHost* host = browser.get_host(browser);
	if (host)
	{
		host.set_focus(host, 0);
		cef_capi::@release(host);
	}
	return alloc::new(mem, CefBackend, {
		.browser = browser,
		.page = page,
		.frame_rate = { .has_requested = options.has_frame_rate, .requested = options.frame_rate, .told = frame_rate },
		.engine = engine,
	});
}

<* The browser's main frame, with a reference (Rust: `CefBackend::main_frame`). *>
fn cef_capi::CefFrame*? CefBackend.main_frame(&self) @private
{
	cef_capi::CefFrame* frame = self.browser.get_main_frame(self.browser);
	if (!frame) return CEF_NO_MAIN_FRAME~;
	return frame;
}

<* Run `script` in the main frame (Rust: `CefBackend::run_script`). *>
fn void? CefBackend.run_script(&self, String script) @private
{
	cef_capi::CefFrame* frame = self.main_frame()!;
	defer cef_capi::@release(frame);
	@pool()
	{
		cef_capi::CefString code = cef_capi::str(script);
		frame.execute_java_script(frame, &code, null, 0);
	};
}

<* Report a failed command as an event (Rust: `CefBackend::report`). *>
fn void CefBackend.report(&self, CommandKind command, fault err) @private
{
	self.page.send(web_view_event::command_failed(command, err, cef_error_to_string(err) ?? ""));
}

fn String CefBackend.name(&self) @dynamic => "CEF (Chromium)";

fn void CefBackend.load(&self, WebViewSource* source) @dynamic
{
	cef_capi::CefFrame*? frame = self.main_frame();
	if (catch err = frame)
	{
		self.report(LOAD, err);
		return;
	}
	defer cef_capi::@release(frame);
	@pool()
	{
		cef_capi::CefString url = cef_capi::str(cef_source_url(tmem, source));
		frame.load_url(frame, &url);
	};
}

fn void CefBackend.evaluate_script(&self, JavaScript script) @dynamic
{
	if (catch err = self.run_script(script)) self.report(EVALUATE_SCRIPT, err);
}

fn void CefBackend.reload(&self) @dynamic => self.browser.reload(self.browser);
fn void CefBackend.back(&self) @dynamic => self.browser.go_back(self.browser);
fn void CefBackend.forward(&self) @dynamic => self.browser.go_forward(self.browser);
fn bool CefBackend.can_go_back(&self) @dynamic => self.browser.can_go_back(self.browser) == 1;
fn bool CefBackend.can_go_forward(&self) @dynamic => self.browser.can_go_forward(self.browser) == 1;
fn PageWidget CefBackend.widget(&self) @dynamic => self.page;

fn void CefBackend.set_document_start_script(&self, JavaScript* script) @dynamic
{
	if (self.page.document_start_script.ptr) alloc::free(mem, self.page.document_start_script.ptr);
	self.page.document_start_script = script && script.len ? ((String)*script).copy(mem) : (String){};
}

fn void CefBackend.apply_style(&self, JavaScript script) @dynamic
{
	if (catch err = self.run_script(script)) self.report(INTERNAL, err);
}

<* CEF has no trust levels: every page gets `window.ipc` (Rust: `set_trust`, a no-op). *>
fn void CefBackend.set_trust(&self, PageTrust trust) @dynamic {}

<* Emulate the page's `prefers-color-scheme` through the DevTools protocol (Rust: `CefBackend::set_theme`). *>
fn void CefBackend.set_theme(&self, Theme theme) @dynamic
{
	cef_capi::CefBrowserHost* host = self.browser.get_host(self.browser);
	if (!host) return;
	defer cef_capi::@release(host);
	@pool()
	{
		String message = string::tformat(`{"id":1,"method":"Emulation.setEmulatedMedia","params":{"features":[{"name":"prefers-color-scheme","value":"%s"}]}}`,
			theme == DARK ? "dark" : "light");
		if (!host.send_dev_tools_message(host, message.ptr, message.len))
		{
			io::eprintn("egui_webview: CEF didn't take the color scheme");
		}
	};
}

<*
 Tell CEF where the page is and replay egui's input (Rust: `CefBackend::place`). Runs after each pass, also when the
 page wasn't shown, which hides it.
*>
fn void CefBackend.place(&self, Context* ctx, EmbeddedViewOutput* output) @dynamic
{
	// CEF's message loop runs at the start of each pass.
	ctx.request_repaint_after(CEF_MAX_PUMP_DELAY);
	cef_capi::CefBrowserHost* host = self.browser.get_host(self.browser);
	if (!host) return;
	defer cef_capi::@release(host);
	CefPage* page = self.page;
	CefInbox inbox = page.inbox;
	page.inbox = {};
	defer inbox.free();
	bool shown = page.has_shown_pass && page.shown_pass + 1 == ctx.cumulative_pass_nr_for(viewport_id::ROOT);
	if (shown)
	{
		if (self.hidden)
		{
			self.hidden = false;
			host.was_hidden(host, 0);
		}
		if (!self.has_told_size || self.told_size != page.size || self.told_scale != page.scale)
		{
			if (self.has_told_size && self.told_scale != page.scale) host.notify_screen_info_changed(host);
			host.was_resized(host);
			self.has_told_size = true;
			self.told_size = page.size;
			self.told_scale = page.scale;
			self.frame_rate.has_resized_at = true;
			self.frame_rate.resized_at = clock::now();
		}
	}
	self.frame_rate.update(ctx, host);
	if (inbox.release_pointer) self.input.release(host);
	foreach (&batch : inbox.batches) self.input.replay(self.browser, batch);
	if (inbox.has_menu_done)
	{
		inbox.menu_done.finish(inbox.has_picked, inbox.picked);
		inbox.has_menu_done = false;
	}
	if (!shown)
	{
		self.input.release(host);
		if (!self.hidden)
		{
			self.hidden = true;
			host.was_hidden(host, 1);
		}
	}
}

fn void CefBackend.focus(&self, FocusDirection direction) @dynamic
{
	cef_capi::CefBrowserHost* host = self.browser.get_host(self.browser);
	if (host)
	{
		host.set_focus(host, 1);
		cef_capi::@release(host);
	}
	if (try script = focus_script(direction)) self.evaluate_script(script);
}

fn void CefBackend.blur(&self) @dynamic
{
	cef_capi::CefBrowserHost* host = self.browser.get_host(self.browser);
	if (!host) return;
	host.set_focus(host, 0);
	cef_capi::@release(host);
}

<* egui has the focus of the page's widget, so the backend never does (Rust: `has_focus`, always false). *>
fn bool CefBackend.has_focus(&self) @dynamic => false;

fn FocusDirection? CefBackend.poll_focus_left(&self) @dynamic
{
	if (!self.page.has_took_focus_away) return NOT_FOUND~;
	self.page.has_took_focus_away = false;
	return self.page.took_focus_away;
}

fn WebViewEvent[] CefBackend.take_events(&self, Allocator allocator) @dynamic
{
	List{WebViewEvent}* events = &self.page.events;
	WebViewEvent[] out = alloc::new_array(allocator, WebViewEvent, events.len());
	foreach (i, &e : *events)
	{
		out[i] = e.copy(allocator);
		e.free(mem);
	}
	events.clear();
	return out;
}

<* Close the browser and free the backend (Rust: `Drop for CefBackend`). *>
fn void CefBackend.destroy(&self) @dynamic
{
	CefPage* page = self.page;
	if (page.has_context_menu)
	{
		page.has_context_menu = false;
		page.context_menu.finish(false, 0);
	}
	page.inbox.free();
	page.inbox = {};
	// The textures belong to the egui context, which is still there.
	page.view.free();
	page.popup.free();
	page.egui_ctx = null;
	cef_capi::CefBrowserHost* host = self.browser.get_host(self.browser);
	if (host)
	{
		host.close_browser(host, 1);
		cef_capi::@release(host);
	}
	cef_capi::@release(self.browser);
	page.release();
	Engine engine = self.engine;
	alloc::free(mem, self);
	// Last: this may shut CEF down.
	engine.release();
}

<* Rust: `Debug`. *>
fn sz? CefBackend.to_format(&self, Formatter* f) @dynamic => f.printf("CefBackend { hidden: %s, frame_rate: %d }", self.hidden, self.frame_rate.told);

// ---------------------------------------------------------------------------------------------------------------------
// The client and its handlers (handlers/*.rs)

<* The page of a handler. *>
macro CefPage* @page(obj) @private => (CefPage*)cef_capi::@user_of(obj);

<* The page of a handler, unless its backend is gone. *>
macro CefPage* @live_page(obj) @private
{
	CefPage* page = @page(obj);
	return page.egui_ctx ? page : null;
}

fn void cef_handler_destroy(void* user) @private => ((CefPage*)user).release();

<* A handler of `$Type` that holds a reference to `page`. *>
macro @new_handler($Type, CefPage* page) @private
{
	page.retain();
	return cef_capi::@new_obj($Type, mem, page, &cef_handler_destroy);
}

<* The page's `cef_client_t` with its handlers (Rust: `handlers::client`), holding one reference. *>
fn cef_capi::CefClient* cef_new_client(CefPage* page) @private
{
	cef_capi::CefRenderHandler* render = @new_handler(cef_capi::CefRenderHandler, page);
	render.get_view_rect = &cef_get_view_rect;
	render.get_screen_info = &cef_get_screen_info;
	render.on_popup_show = &cef_on_popup_show;
	render.on_popup_size = &cef_on_popup_size;
	render.on_paint = &cef_on_paint;
	render.on_ime_composition_range_changed = &cef_on_ime_composition_range_changed;
	render.on_virtual_keyboard_requested = &cef_on_virtual_keyboard_requested;
	cef_capi::CefDisplayHandler* display = @new_handler(cef_capi::CefDisplayHandler, page);
	display.on_tooltip = &cef_on_tooltip;
	display.on_cursor_change = &cef_on_cursor_change;
	cef_capi::CefLoadHandler* load = @new_handler(cef_capi::CefLoadHandler, page);
	load.on_loading_state_change = &cef_on_loading_state_change;
	load.on_load_start = &cef_on_load_start;
	load.on_load_end = &cef_on_load_end;
	load.on_load_error = &cef_on_load_error;
	cef_capi::CefLifeSpanHandler* life_span = @new_handler(cef_capi::CefLifeSpanHandler, page);
	life_span.on_before_popup = &cef_on_before_popup;
	life_span.on_after_created = fn (cef_capi::CefLifeSpanHandler* self, cef_capi::CefBrowser* browser) {
		cef_capi::@release(browser);
		g_cef.open_browsers.opened();
	};
	life_span.on_before_close = fn (cef_capi::CefLifeSpanHandler* self, cef_capi::CefBrowser* browser) {
		cef_capi::@release(browser);
		g_cef.open_browsers.closed();
	};
	cef_capi::CefContextMenuHandler* context_menu = @new_handler(cef_capi::CefContextMenuHandler, page);
	context_menu.on_before_context_menu = &cef_on_before_context_menu;
	context_menu.run_context_menu = &cef_run_context_menu;
	cef_capi::CefFocusHandler* focus = @new_handler(cef_capi::CefFocusHandler, page);
	focus.on_take_focus = &cef_on_take_focus;
	cef_capi::CefRequestHandler* request = @new_handler(cef_capi::CefRequestHandler, page);
	request.on_render_process_terminated = &cef_on_render_process_terminated;
	page.handlers[0] = render;
	page.handlers[1] = display;
	page.handlers[2] = load;
	page.handlers[3] = life_span;
	page.handlers[4] = context_menu;
	page.handlers[5] = focus;
	page.handlers[6] = request;

	page.retain();
	cef_capi::CefClient* client = cef_capi::@new_obj(cef_capi::CefClient, mem, page, fn (void* user) {
		CefPage* page = user;
		foreach (&h : page.handlers)
		{
			cef_capi::@release(*h);
			*h = null;
		}
		page.release();
	});
	client.get_render_handler = fn (self) => cef_client_handler(self, 0);
	client.get_display_handler = fn (self) => cef_client_handler(self, 1);
	client.get_load_handler = fn (self) => cef_client_handler(self, 2);
	client.get_life_span_handler = fn (self) => cef_client_handler(self, 3);
	client.get_context_menu_handler = fn (self) => cef_client_handler(self, 4);
	client.get_focus_handler = fn (self) => cef_client_handler(self, 5);
	client.get_request_handler = fn (self) => cef_client_handler(self, 6);
	client.on_process_message_received = &cef_on_process_message_received;
	return client;
}

<* One of the page's handlers, with a reference for CEF. *>
fn void* cef_client_handler(cef_capi::CefClient* client, usz index) @private
{
	void* h = @page(client).handlers[index];
	cef_capi::@add_ref(h);
	return h;
}

<* `window.ipc.postMessage` and the focused element's messages (Rust: `EguiClient::on_process_message_received`). *>
fn int cef_on_process_message_received(cef_capi::CefClient* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, int source_process, cef_capi::CefProcessMessage* message) @private
{
	defer
	{
		cef_capi::@release(browser);
		cef_capi::@release(frame);
		cef_capi::@release(message);
	}
	CefPage* page = @live_page(self);
	if (!message || !page) return 0;
	@pool()
	{
		String name = cef_capi::take_userfree(message.get_name(message));
		if (name == CEF_FOCUSED_NODE_MESSAGE)
		{
			cef_capi::CefListValue* arguments = message.get_argument_list(message);
			page.focused_node_editable = arguments && arguments.get_bool(arguments, 0) != 0;
			cef_capi::@release(arguments);
			page.request_repaint();
			return 1;
		}
		if (name == CEF_IPC_MESSAGE && frame && frame.is_main(frame))
		{
			cef_capi::CefListValue* arguments = message.get_argument_list(message);
			String text = arguments ? cef_capi::take_userfree(arguments.get_string(arguments, 0)) : "";
			cef_capi::@release(arguments);
			page.send(web_view_event::message(text));
			return 1;
		}
	};
	return 0;
}

// Render handler (handlers/render.rs)

fn void cef_get_view_rect(cef_capi::CefRenderHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefRect* rect) @private
{
	cef_capi::@release(browser);
	if (!rect) return;
	CefPage* page = @page(self);
	Vec2 size = page.size;
	page.has_asked_pixels = true;
	page.asked_pixels = (Vec2){ math::max(size.x, 1.0f), math::max(size.y, 1.0f) } * page.scale;
	// CEF takes whole points.
	*rect = { 0, 0, math::max((int)size.x, 1), math::max((int)size.y, 1) };
}

fn int cef_get_screen_info(cef_capi::CefRenderHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefScreenInfo* screen_info) @private
{
	cef_capi::@release(browser);
	if (!screen_info) return 0;
	screen_info.device_scale_factor = @page(self).scale;
	return 1;
}

fn void cef_on_popup_show(cef_capi::CefRenderHandler* self, cef_capi::CefBrowser* browser, int show) @private
{
	cef_capi::@release(browser);
	if (show) return;
	CefPage* page = @page(self);
	page.has_popup_placement = false;
	if (page.egui_ctx)
	{
		page.popup.free();
	}
	else
	{
		page.popup.free_pixels();
	}
	page.request_repaint();
}

fn void cef_on_popup_size(cef_capi::CefRenderHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefRect* rect) @private
{
	cef_capi::@release(browser);
	if (!rect) return;
	CefPage* page = @page(self);
	Rect requested = rect::from_min_size({ (float)rect.x, (float)rect.y }, { (float)rect.width, (float)rect.height });
	page.popup_placement = popup_placement::new(page.size, requested);
	page.has_popup_placement = true;
	page.request_repaint();
}

fn void cef_on_paint(cef_capi::CefRenderHandler* self, cef_capi::CefBrowser* browser, int type, usz dirty_count, cef_capi::CefRect* dirty_rects, void* buffer, int width, int height) @private
{
	cef_capi::@release(browser);
	CefPage* page = @live_page(self);
	if (!page || !buffer || width <= 0 || height <= 0) return;
	usz[<2>] size = { (usz)width, (usz)height };
	char[] pixels = ((char*)buffer)[:(usz)width * (usz)height * 4];
	bool is_popup = type == cef_capi::PET_POPUP;
	// A frame of an old size arrives during a resize; it would show the page at the wrong scale.
	if (!is_popup && !page.is_frame_current(size)) return;
	Layer* layer = is_popup ? &page.popup : &page.view;
	layer.paint(pixels, size, dirty_rects ? dirty_rects[:dirty_count] : {});
	page.request_repaint();
}

fn void cef_on_virtual_keyboard_requested(cef_capi::CefRenderHandler* self, cef_capi::CefBrowser* browser, int input_mode) @private
{
	cef_capi::@release(browser);
	CefPage* page = @page(self);
	page.keyboard_requested = input_mode != cef_capi::CEF_TEXT_INPUT_MODE_NONE;
	page.request_repaint();
}

fn void cef_on_ime_composition_range_changed(cef_capi::CefRenderHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefRange* selected_range, usz bounds_count, cef_capi::CefRect* character_bounds) @private
{
	cef_capi::@release(browser);
	if (!bounds_count || !character_bounds) return;
	CefPage* page = @page(self);
	cef_capi::CefRect last = character_bounds[bounds_count - 1];
	page.text_cursor = rect::from_min_size({ (float)(last.x + last.width), (float)last.y }, { 1, (float)last.height });
	page.has_text_cursor = true;
	page.request_repaint();
}

// Display handler (handlers/display.rs)

fn int cef_on_cursor_change(cef_capi::CefDisplayHandler* self, cef_capi::CefBrowser* browser, void* cursor, cef_capi::CursorType type, cef_capi::CefCursorInfo* custom_cursor_info) @private
{
	cef_capi::@release(browser);
	CefPage* page = @page(self);
	page.cursor = cef_cursor_icon(type);
	page.request_repaint();
	return 1;
}

fn int cef_on_tooltip(cef_capi::CefDisplayHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefString* text) @private
{
	cef_capi::@release(browser);
	CefPage* page = @page(self);
	if (page.tooltip.ptr) alloc::free(mem, page.tooltip.ptr);
	page.tooltip = text && text.length ? cef_capi::to_string(text, mem) : (String){};
	page.request_repaint();
	return 1;
}

// Load handler (handlers/load.rs)

<* The URL of the main frame, or NOT_FOUND for another frame, an invalid URL or Chromium's error page (Rust: `main_frame_url`). *>
fn Url? cef_main_frame_url(cef_capi::CefFrame* frame, Allocator allocator) @private
{
	if (!frame || !frame.is_main(frame)) return NOT_FOUND~;
	@pool()
	{
		String text = cef_capi::take_userfree(frame.get_url(frame));
		Url? url = url::parse(allocator, text);
		if (catch url)
		{
			io::eprintfn("egui_webview: the engine reported an invalid URL %s", text);
			return NOT_FOUND~;
		}
		if (url.scheme() == "chrome-error")
		{
			url.free(allocator);
			return NOT_FOUND~;
		}
		return url;
	};
}

fn void cef_on_loading_state_change(cef_capi::CefLoadHandler* self, cef_capi::CefBrowser* browser, int is_loading, int can_go_back, int can_go_forward) @private
{
	cef_capi::@release(browser);
	@page(self).request_repaint();
}

fn void cef_on_load_start(cef_capi::CefLoadHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, int transition_type) @private
{
	defer
	{
		cef_capi::@release(browser);
		cef_capi::@release(frame);
	}
	CefPage* page = @live_page(self);
	if (!page || !frame || !frame.is_main(frame)) return;
	if (page.document_start_script.len)
	{
		@pool()
		{
			cef_capi::CefString code = cef_capi::str(page.document_start_script);
			frame.execute_java_script(frame, &code, null, 0);
		};
	}
	@pool()
	{
		if (try url = cef_main_frame_url(frame, tmem))
		{
			page.focused_node_editable = false;
			page.load_failed = false;
			page.send(web_view_event::loading(url));
		}
	};
}

fn void cef_on_load_end(cef_capi::CefLoadHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, int http_status_code) @private
{
	defer
	{
		cef_capi::@release(browser);
		cef_capi::@release(frame);
	}
	CefPage* page = @live_page(self);
	if (!page || page.load_failed) return;
	@pool()
	{
		if (try url = cef_main_frame_url(frame, tmem)) page.send(web_view_event::loaded(url));
	};
}

fn void cef_on_load_error(cef_capi::CefLoadHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, int error_code, cef_capi::CefString* error_text, cef_capi::CefString* failed_url) @private
{
	defer
	{
		cef_capi::@release(browser);
		cef_capi::@release(frame);
	}
	CefPage* page = @live_page(self);
	if (!page || !frame || !frame.is_main(frame) || error_code == cef_capi::ERR_ABORTED || !failed_url) return;
	@pool()
	{
		String url_text = cef_capi::to_string(failed_url);
		Url? url = url::parse(tmem, url_text);
		if (catch url)
		{
			io::eprintfn("egui_webview: the engine reported an invalid URL %s", url_text);
			return;
		}
		String name = error_text ? cef_capi::to_string(error_text) : "";
		if (!name.len) name = string::tformat("ERR_%d", -error_code);
		PageLoadError error = { .kind = cef_load_error_kind(error_code), .message = string::tformat("%s (%d)", name, error_code) };
		page.load_failed = true;
		page.send(web_view_event::load_failed(url, error));
	};
}

// Life span handler (handlers/life_span.rs)

<* Report a new window, and cancel it: the page has no window to open (Rust: `on_before_popup`). *>
fn int cef_on_before_popup(cef_capi::CefLifeSpanHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, int popup_id, cef_capi::CefString* target_url, cef_capi::CefString* target_frame_name, int target_disposition, int user_gesture, void* popup_features, cef_capi::CefWindowInfo* window_info, cef_capi::CefClient** client, cef_capi::CefBrowserSettings* settings, void** extra_info, int* no_javascript_access) @private
{
	cef_capi::@release(browser);
	cef_capi::@release(frame);
	CefPage* page = @live_page(self);
	if (page && target_url)
	{
		@pool()
		{
			if (try url = url::parse(tmem, cef_capi::to_string(target_url))) page.send(web_view_event::new_window_requested(url, user_gesture != 0));
		};
	}
	return 1;
}

// Context menu handler (handlers/context_menu.rs)

fn void cef_on_before_context_menu(cef_capi::CefContextMenuHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, cef_capi::CefContextMenuParams* params, cef_capi::CefMenuModel* model) @private
{
	cef_capi::@release(browser);
	cef_capi::@release(frame);
	cef_capi::@release(params);
	if (!model) return;
	// Printing and the source view need windows that a windowless browser doesn't have.
	model.remove(model, cef_capi::MENU_ID_PRINT);
	model.remove(model, cef_capi::MENU_ID_VIEW_SOURCE);
	cef_capi::@release(model);
}

<* The items of `model` (Rust: `menu_items`). *>
fn List{CefMenuItem} cef_menu_items(cef_capi::CefMenuModel* model) @private
{
	List{CefMenuItem} items;
	items.init(mem);
	usz count = model.get_count(model);
	for (usz i = 0; i < count; i++)
	{
		int type = model.get_type_at(model, i);
		if (type == cef_capi::MENUITEMTYPE_SUBMENU || type == cef_capi::MENUITEMTYPE_NONE) continue;
		if (type == cef_capi::MENUITEMTYPE_SEPARATOR)
		{
			cef_menu_push(&items, { .kind = SEPARATOR });
			continue;
		}
		@pool()
		{
			String label = cef_menu_label(mem, cef_capi::take_userfree(model.get_label_at(model, i)));
			cef_menu_push(&items, {
				.kind = COMMAND,
				.id = model.get_command_id_at(model, i),
				.label = label,
				.enabled = model.is_enabled_at(model, i) == 1,
				.checked = model.is_checked_at(model, i) == 1,
			});
		};
	}
	cef_menu_finish(&items);
	return items;
}

<* Show CEF's context menu as an egui menu (Rust: `run_context_menu`). *>
fn int cef_run_context_menu(cef_capi::CefContextMenuHandler* self, cef_capi::CefBrowser* browser, cef_capi::CefFrame* frame, cef_capi::CefContextMenuParams* params, cef_capi::CefMenuModel* model, cef_capi::CefRunContextMenuCallback* callback) @private
{
	defer
	{
		cef_capi::@release(browser);
		cef_capi::@release(frame);
		cef_capi::@release(params);
		cef_capi::@release(model);
	}
	CefPage* page = @live_page(self);
	if (!page || !params || !model || !callback)
	{
		cef_capi::@release(callback);
		return 0;
	}
	CefContextMenu menu = {
		.pos = { (float)params.get_xcoord(params), (float)params.get_ycoord(params) },
		.items = cef_menu_items(model),
		.callback = callback, // its reference is the menu's
	};
	if (page.has_context_menu) page.context_menu.finish(false, 0);
	page.context_menu = menu;
	page.has_context_menu = true;
	page.request_repaint();
	return 1;
}

// Focus handler (handlers/focus.rs)

fn void cef_on_take_focus(cef_capi::CefFocusHandler* self, cef_capi::CefBrowser* browser, int next) @private
{
	cef_capi::@release(browser);
	CefPage* page = @page(self);
	page.has_took_focus_away = true;
	page.took_focus_away = next ? FocusDirection.NEXT : FocusDirection.PREVIOUS;
	page.request_repaint();
}

// Request handler (handlers/request.rs)

fn void cef_on_render_process_terminated(cef_capi::CefRequestHandler* self, cef_capi::CefBrowser* browser, int status, int error_code, cef_capi::CefString* error_string) @private
{
	cef_capi::@release(browser);
	CefPage* page = @live_page(self);
	if (!page) return;
	@pool()
	{
		String name = error_string ? cef_capi::to_string(error_string) : "";
		String message = name.len ? string::tformat("%s (code %d)", name, error_code) : string::tformat("code %d", error_code);
		page.send(web_view_event::crashed({ .kind = cef_crash_kind(status), .message = message }));
	};
}
