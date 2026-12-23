<*
 egui's input to a CEF page (chromium/input.rs): `CefBatch` records what egui got in a pass while the page widget is
 shown, and `CefInput` replays it to the browser in `place`, after the pass. CEF's input functions must run on its
 UI thread, which is egui's here.
*>
module egui_webview @feat(!WASM);
import egui, emath, std::io, std::core::string, std::collections::list, std::math @norecurse;
import egui_webview::cef_capi;

<* The longest time between the clicks of a double or triple click, in seconds (Rust: `count_click`'s `MAX_DELAY`). *>
const double CEF_CLICK_MAX_DELAY = 0.5;
<* How far apart the clicks of a double or triple click can be, in points (Rust: `MAX_DISTANCE`). *>
const float CEF_CLICK_MAX_DISTANCE = 4.0;
<* The modifiers of no pressed mouse button (Rust: `NO_BUTTONS`). *>
const uint CEF_NO_BUTTONS = 0;
<* A `native_key_code` for text without a key (Rust: `NO_NATIVE_KEY_CODE`). *>
const int CEF_NO_NATIVE_KEY_CODE = 0;
<* The range of no text (Rust: `NO_RANGE`). *>
const cef_capi::CefRange CEF_NO_RANGE = { uint::max, uint::max };

<* A mouse button that CEF knows, and its flag in the modifiers (Rust: `MouseButton`). *>
struct CefMouseButton
{
	int type;
	uint flag;
}

<* The CEF button of an egui button (Rust: `MouseButton::from_egui`); NOT_FOUND for the extra buttons. *>
fn CefMouseButton? cef_mouse_button(PointerButton button)
{
	switch (button)
	{
		case PRIMARY: return { cef_capi::MBT_LEFT, cef_capi::EVENTFLAG_LEFT_MOUSE_BUTTON };
		case SECONDARY: return { cef_capi::MBT_RIGHT, cef_capi::EVENTFLAG_RIGHT_MOUSE_BUTTON };
		case MIDDLE: return { cef_capi::MBT_MIDDLE, cef_capi::EVENTFLAG_MIDDLE_MOUSE_BUTTON };
		default: return NOT_FOUND~;
	}
}

<* CEF's event flags of `modifiers` (Rust: `event_flags`). *>
fn uint cef_event_flags(Modifiers modifiers)
{
	uint flags;
	if (modifiers.shift) flags |= cef_capi::EVENTFLAG_SHIFT_DOWN;
	if (modifiers.ctrl) flags |= cef_capi::EVENTFLAG_CONTROL_DOWN;
	if (modifiers.alt) flags |= cef_capi::EVENTFLAG_ALT_DOWN;
	if (modifiers.mac_cmd) flags |= cef_capi::EVENTFLAG_COMMAND_DOWN;
	return flags;
}

<*
 What egui got in one pass for the page (Rust: `Batch`). The events are copies, owned with `mem`; `free` releases
 them.
*>
struct CefBatch
{
	List{Event} events;
	<* The page's rect in egui. *>
	Rect rect;
	<* Where the popup widget is painted, to send clicks on it to CEF's coordinates of the popup. *>
	bool has_popup;
	PopupPlacement popup;
	<* Whether the pointer was over the page. *>
	bool hovered;
	<* Whether the page had egui's keyboard focus. *>
	bool focused;
	<* Whether keys go to the page (not while egui shows its context menu). *>
	bool forward_keys;
	double time;
	bool has_hover_pos;
	Pos2 hover_pos;
	Modifiers modifiers;
	<* How many points a `LINE` of a mouse wheel scrolls. *>
	float points_per_line;
}

<* Copy `e` with its text into `mem`; NOT_FOUND for an event the page doesn't use. *>
fn Event? cef_copy_event(Event* e) @private
{
	Event c = *e;
	switch (e.kind)
	{
		case TEXT:
		case PASTE:
			c.text = e.text.copy(mem);
		case IME:
			c.ime.text = e.ime.text.len ? e.ime.text.copy(mem) : (String){};
		case KEY:
		case POINTER_MOVED:
		case POINTER_GONE:
		case POINTER_BUTTON:
		case MOUSE_WHEEL:
		case COPY:
		case CUT:
			break;
		case PASTE_IMAGE:
			c.image = null;
		default:
			return NOT_FOUND~;
	}
	return c;
}

<* Release the copied events. *>
fn void CefBatch.free(&self)
{
	foreach (&e : self.events) e.free(mem);
	self.events.free();
}

<*
 Record what egui got this pass (Rust: `Batch::record`). A press of a mouse button over the page focuses it, and the
 page takes the scrolling while the pointer is over it.
*>
fn CefBatch cef_batch_record(Ui* ui, Response* response, bool has_popup, PopupPlacement popup, bool forward_keys)
{
	bool hovered = response.contains_pointer();
	bool focused = response.has_focus();
	InputState* input = ui.input();
	// The page scrolls itself, so nothing around it scrolls too.
	if (hovered) input.smooth_scroll_delta = { 0, 0 };
	CefBatch batch = {
		.rect = response.rect,
		.has_popup = has_popup,
		.popup = popup,
		.hovered = hovered,
		.focused = focused,
		.forward_keys = forward_keys,
		.time = input.time,
		.modifiers = input.modifiers,
		.points_per_line = ui.ctx.options().input_options.line_scroll_speed,
	};
	if (try pos = input.pointer.hover_pos())
	{
		batch.has_hover_pos = true;
		batch.hover_pos = pos;
	}
	batch.events.init(mem);
	bool pressed;
	foreach (&e : input.events)
	{
		if (e.kind == POINTER_BUTTON && e.button.pressed && @ok(cef_mouse_button(e.button.button))) pressed = true;
		if (try c = cef_copy_event(e)) batch.events.push(c);
	}
	if (hovered && pressed) response.request_focus();
	return batch;
}

<* Were there no events (Rust: `Batch::is_empty`)? *>
fn bool CefBatch.is_empty(&self) => self.events.len() == 0;

<* Where the pointer is, or the page's corner (Rust: `Batch::pointer_pos`). *>
fn Pos2 CefBatch.pointer_pos(&self) => self.has_hover_pos ? self.hover_pos : self.rect.min;

<* A CEF mouse event at `pos`, in the page's coordinates (Rust: `Batch::mouse_event`). *>
fn cef_capi::CefMouseEvent CefBatch.mouse_event(&self, Pos2 pos, Modifiers modifiers, uint buttons_down)
{
	Pos2 p = pos - self.rect.min;
	if (self.has_popup) p = self.popup.cef_position(p);
	p = math::round(p);
	return { (int)p.x, (int)p.y, cef_event_flags(modifiers) | buttons_down };
}

<* A click, for counting double and triple clicks (Rust: `Click`). *>
struct CefClick
{
	double time;
	Pos2 pos;
	CefMouseButton button;
	int count;
}

<* What the page was sent, so that the next batch continues from it (Rust: `Input`). *>
struct CefInput
{
	<* The flags of the mouse buttons that CEF was told are down. *>
	uint buttons_down;
	<* Whether CEF was told that the pointer is over the page. *>
	bool pointer_inside;
	bool has_last_click;
	CefClick last_click;
	<* What is left of the wheel's scrolling after whole points were sent. *>
	Vec2 wheel_remainder;
}

<* The click count of a press: 2 for a double click, 3 for a triple click (Rust: `Input::count_click`). *>
fn int CefInput.count_click(&self, double time, Pos2 pos, CefMouseButton button)
{
	int count = 1;
	if (self.has_last_click)
	{
		CefClick* last = &self.last_click;
		if (last.button.type == button.type && time - last.time < CEF_CLICK_MAX_DELAY && last.pos.distance(pos) < CEF_CLICK_MAX_DISTANCE)
		{
			count = last.count + 1;
		}
	}
	self.last_click = { time, pos, button, count };
	self.has_last_click = true;
	return count;
}

fn int CefInput.click_count(&self) @private => self.has_last_click ? self.last_click.count : 1;

<* A mouse event outside of the page (Rust: `outside_page`). *>
fn cef_capi::CefMouseEvent cef_outside_page(uint buttons_down) @private => { -1, -1, buttons_down };

<* Send `batch` to the browser (Rust: `Input::replay`). *>
fn void CefInput.replay(&self, cef_capi::CefBrowser* browser, CefBatch* batch)
{
	cef_capi::CefBrowserHost* host = browser.get_host(browser);
	if (!host) return;
	defer cef_capi::@release(host);
	bool focused = batch.focused;
	usz n = (usz)batch.events.len();
	for (usz i = 0; i < n; i++)
	{
		Event* e = &batch.events[(sz)i];
		switch (e.kind)
		{
			case POINTER_MOVED: self.pointer_moved(host, batch, e.pos);
			case POINTER_GONE: self.pointer_left(host, batch, batch.pointer_pos());
			case POINTER_BUTTON:
				CefMouseButton? button = cef_mouse_button(e.button.button);
				if (catch button) continue;
				if (!e.button.pressed)
				{
					self.button_released(host, batch, button, e.button.pos, e.button.modifiers);
				}
				else if (batch.hovered)
				{
					self.button_pressed(host, batch, button, e.button.pos, e.button.modifiers);
					focused = true;
				}
			case MOUSE_WHEEL: self.wheel(host, batch, e.wheel.unit, e.wheel.delta, e.wheel.modifiers);
			default:
				if (!batch.forward_keys || !focused) continue;
				// A key event takes the text that it typed, the event right after it.
				Event* next = i + 1 < n ? &batch.events[(sz)(i + 1)] : null;
				if (cef_forward_keyboard_event(browser, host, e, next)) i++;
		}
	}
}

<* Release the mouse buttons and the pointer, as when the page is hidden or disabled (Rust: `Input::release`). *>
fn void CefInput.release(&self, cef_capi::CefBrowserHost* host)
{
	PointerButton[3] buttons = { PRIMARY, SECONDARY, MIDDLE };
	int click_count = self.click_count();
	foreach (b : buttons)
	{
		CefMouseButton button = cef_mouse_button(b)!!;
		if (!(self.buttons_down & button.flag)) continue;
		self.buttons_down &= ~button.flag;
		cef_capi::CefMouseEvent event = cef_outside_page(self.buttons_down);
		host.send_mouse_click_event(host, &event, button.type, 1, click_count);
	}
	if (self.pointer_inside)
	{
		self.pointer_inside = false;
		cef_capi::CefMouseEvent event = cef_outside_page(CEF_NO_BUTTONS);
		host.send_mouse_move_event(host, &event, 1);
	}
}

fn void CefInput.pointer_moved(&self, cef_capi::CefBrowserHost* host, CefBatch* batch, Pos2 pos) @private
{
	if (batch.hovered || self.buttons_down != CEF_NO_BUTTONS)
	{
		cef_capi::CefMouseEvent event = batch.mouse_event(pos, batch.modifiers, self.buttons_down);
		host.send_mouse_move_event(host, &event, 0);
		self.pointer_inside = true;
	}
	else
	{
		self.pointer_left(host, batch, pos);
	}
}

fn void CefInput.pointer_left(&self, cef_capi::CefBrowserHost* host, CefBatch* batch, Pos2 pos) @private
{
	if (!self.pointer_inside) return;
	self.pointer_inside = false;
	cef_capi::CefMouseEvent event = batch.mouse_event(pos, batch.modifiers, CEF_NO_BUTTONS);
	host.send_mouse_move_event(host, &event, 1);
}

fn void CefInput.button_pressed(&self, cef_capi::CefBrowserHost* host, CefBatch* batch, CefMouseButton button, Pos2 pos, Modifiers modifiers) @private
{
	int click_count = self.count_click(batch.time, pos, button);
	self.buttons_down |= button.flag;
	cef_capi::CefMouseEvent event = batch.mouse_event(pos, modifiers, self.buttons_down);
	host.send_mouse_click_event(host, &event, button.type, 0, click_count);
}

fn void CefInput.button_released(&self, cef_capi::CefBrowserHost* host, CefBatch* batch, CefMouseButton button, Pos2 pos, Modifiers modifiers) @private
{
	// A release whose press CEF didn't get, such as one that started outside the page, is dropped.
	if (!(self.buttons_down & button.flag)) return;
	self.buttons_down &= ~button.flag;
	cef_capi::CefMouseEvent event = batch.mouse_event(pos, modifiers, self.buttons_down);
	host.send_mouse_click_event(host, &event, button.type, 1, self.click_count());
}

fn void CefInput.wheel(&self, cef_capi::CefBrowserHost* host, CefBatch* batch, MouseWheelUnit unit, Vec2 delta, Modifiers modifiers) @private
{
	if (!batch.hovered) return;
	Vec2 points;
	switch (unit)
	{
		case POINT: points = delta;
		case LINE: points = delta * batch.points_per_line;
		case PAGE: points = delta * batch.rect.height();
	}
	points += self.wheel_remainder;
	Vec2 whole = math::round(points);
	self.wheel_remainder = points - whole;
	cef_capi::CefMouseEvent event = batch.mouse_event(batch.pointer_pos(), modifiers, CEF_NO_BUTTONS);
	host.send_mouse_wheel_event(host, &event, (int)whole.x, (int)whole.y);
}

<*
 Send a keyboard, text, IME or clipboard event to the page (Rust: `forward_keyboard_event`). Returns whether it used
 `next`, the text that a key press typed.
*>
fn bool cef_forward_keyboard_event(cef_capi::CefBrowser* browser, cef_capi::CefBrowserHost* host, Event* e, Event* next) @private
{
	switch (e.kind)
	{
		case KEY:
			KeyEvent* k = &e.key;
			bool took_text = k.pressed && next && next.kind == TEXT;
			String text = took_text ? next.text : "";
			if (k.pressed && cef_mac_edit_command(browser, k.key, k.modifiers)) return took_text;
			Key physical = k.has_physical_key ? k.physical_key : k.key;
			cef_send_keystroke(host, k.key, physical, k.pressed, k.repeat, k.modifiers, text);
			return took_text;
		case TEXT: cef_type_text(host, e.text, CEF_NO_NATIVE_KEY_CODE, {});
		case IME:
			switch (e.ime.kind)
			{
				case PREEDIT: cef_ime_preedit(host, e.ime.text);
				case COMMIT: cef_ime_commit(host, e.ime.text);
				default:
			}
		case COPY: cef_run_in_focused_frame(browser, COPY);
		case CUT: cef_run_in_focused_frame(browser, CUT);
		case PASTE:
		case PASTE_IMAGE: cef_run_in_focused_frame(browser, PASTE);
		default:
	}
	return false;
}

<* The edit commands of a frame (Rust: the `fn(&Frame)` values). *>
enum CefFrameCommand : char
{
	COPY,
	CUT,
	PASTE,
	SELECT_ALL,
	UNDO,
	REDO,
}

<* Run `command` in the focused frame (Rust: `run_in_focused_frame`). *>
fn void cef_run_in_focused_frame(cef_capi::CefBrowser* browser, CefFrameCommand command) @private
{
	cef_capi::CefFrame* frame = browser.get_focused_frame(browser);
	if (!frame) return;
	defer cef_capi::@release(frame);
	switch (command)
	{
		case COPY: frame.copy(frame);
		case CUT: frame.cut(frame);
		case PASTE: frame.paste(frame);
		case SELECT_ALL: frame.select_all(frame);
		case UNDO: frame.undo(frame);
		case REDO: frame.redo(frame);
	}
}

<*
 On macOS, the edit shortcuts that AppKit's menu runs, and a windowless browser doesn't get (Rust:
 `mac_edit_command`). Returns whether it ran one.
*>
fn bool cef_mac_edit_command(cef_capi::CefBrowser* browser, Key key, Modifiers modifiers) @private
{
	if (!env::DARWIN || !modifiers.mac_cmd) return false;
	switch
	{
		case key == A && !modifiers.shift: cef_run_in_focused_frame(browser, SELECT_ALL);
		case key == Z && !modifiers.shift: cef_run_in_focused_frame(browser, UNDO);
		case key == Z && modifiers.shift: cef_run_in_focused_frame(browser, REDO);
		default: return false;
	}
	return true;
}

<* Send a key press or release, then the text it typed (Rust: `Keystroke::send`). *>
fn void cef_send_keystroke(cef_capi::CefBrowserHost* host, Key key, Key physical_key, bool pressed, bool repeat, Modifiers modifiers, String text) @private
{
	int? windows_key_code = cef_windows_key_code(key);
	if (catch windows_key_code)
	{
		cef_type_text(host, text, CEF_NO_NATIVE_KEY_CODE, modifiers);
		return;
	}
	if (!text.len && key == ENTER) text = "\r";
	cef_capi::CefKeyEvent event = {
		.size = cef_capi::CefKeyEvent::size,
		.type = pressed ? cef_capi::KEYEVENT_RAWKEYDOWN : cef_capi::KEYEVENT_KEYUP,
		.modifiers = cef_event_flags(modifiers),
		.windows_key_code = windows_key_code,
		.native_key_code = cef_native_key_code(physical_key),
	};
	if (repeat) event.modifiers |= cef_capi::EVENTFLAG_IS_REPEAT;
	if (env::DARWIN && !text.len)
	{
		// AppKit's key events carry characters; CEF on macOS reads them (Rust: `adapt_to_appkit`).
		ushort? unmodified = cef_unmodified_char(key);
		bool is_shortcut = modifiers.ctrl || modifiers.alt || modifiers.mac_cmd;
		ushort character = cef_mac_function_char(key) ?? (is_shortcut ? unmodified ?? 0 : 0);
		if (pressed) event.type = cef_capi::KEYEVENT_KEYDOWN;
		event.character = character;
		event.unmodified_character = unmodified ?? character;
	}
	host.send_key_event(host, &event);
	if (pressed) cef_type_text(host, text, event.native_key_code, modifiers);
}

<* Type `text`, one `KEYEVENT_CHAR` per UTF-16 unit (Rust: `BrowserHostExt::type_text`). *>
fn void cef_type_text(cef_capi::CefBrowserHost* host, String text, int native_key_code, Modifiers modifiers) @private
{
	if (!text.len) return;
	@pool()
	{
		Char16[] units = text.to_utf16(tmem) ?? {};
		foreach (c : units)
		{
			cef_capi::CefKeyEvent event = {
				.size = cef_capi::CefKeyEvent::size,
				.type = cef_capi::KEYEVENT_CHAR,
				.modifiers = cef_event_flags(modifiers),
				.windows_key_code = c,
				.native_key_code = native_key_code,
				.character = c,
				.unmodified_character = c,
			};
			host.send_key_event(host, &event);
		}
	};
}

<* Show `text` as the IME's composition, with the caret at its end (Rust: `ime_preedit`). *>
fn void cef_ime_preedit(cef_capi::CefBrowserHost* host, String text) @private
{
	@pool()
	{
		cef_capi::CefString s = cef_capi::str(text);
		cef_capi::CefRange caret = { (uint)s.length, (uint)s.length };
		cef_capi::CefRange no_range = CEF_NO_RANGE;
		host.ime_set_composition(host, &s, 0, null, &no_range, &caret);
	};
}

<* Commit `text` from the IME (Rust: `ime_commit`). *>
fn void cef_ime_commit(cef_capi::CefBrowserHost* host, String text) @private
{
	@pool()
	{
		cef_capi::CefString s = cef_capi::str(text);
		cef_capi::CefRange no_range = CEF_NO_RANGE;
		host.ime_commit_text(host, &s, &no_range, 0);
	};
}
