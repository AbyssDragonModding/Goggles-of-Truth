<*
 egui_x11 IME: the X Input Method (XIM), as winit uses it.

 The first window of a connection opens the input method (XOpenIM, with the locale modifiers from XMODIFIERS, falling
 back to the built-in "local" method that only composes dead keys); like winit, the windows of the connection share
 it (it is closed with the connection), and each `Window.init` creates an input context (XCreateIC) of its own. The
 preferred input style is "on the spot" (XIMPreeditCallbacks): the IM sends the composing text through the preedit
 callbacks, and egui draws it in the text field (Ime PREEDIT). Methods without callbacks are used "over the spot"
 (XIMPreeditPosition: the IM draws the text at `set_ime_cursor_area`) or without preedit at all; committed text
 always arrives as key presses that Xutf8LookupString reads (Ime COMMIT).

 egui turns the IME on and off per text field (`set_ime_allowed`): the context has the focus only while it is
 allowed and the window is focused, like winit. Not handled: an input method server that restarts while the app
 runs (the context is not re-created), and `set_ime_purpose` (XIM has no such hint).
*>
module egui_x11 @feat(LINUX);
import egui, egui_winit, egui_x11::xlib, std::collections::list, std::io, std::math @norecurse;

<* The composing text of an input method: characters and the caret, both counted in characters. *>
struct PreeditBuffer
{
	List{Char32} chars;
	sz caret;
}

<* Forget the text. *>
fn void PreeditBuffer.clear(&self)
{
	self.chars.clear();
	self.caret = 0;
}

<* Free the memory. *>
fn void PreeditBuffer.free(&self)
{
	self.chars.free();
	self.caret = 0;
}

<*
 Apply an XIM preedit draw: replace `chg_length` characters at `chg_first` with `text`, then move the caret to `caret`
 (all clamped to the text). Rust (winit): `ImeContext`'s `preedit_draw_callback`.
*>
fn void PreeditBuffer.apply_draw(&self, sz chg_first, sz chg_length, Char32[] text, sz caret)
{
	sz len = self.chars.len();
	if (chg_first > len) chg_first = len;
	if (chg_length > len - chg_first) chg_length = len - chg_first;
	for (sz i = 0; i < chg_length; i++) self.chars.remove_at(chg_first);
	if (!self.chars.is_initialized()) self.chars.init(mem); // heap: draws arrive inside temp pools
	foreach (i, c : text) self.chars.insert_at(chg_first + i, c);
	self.caret = caret > self.chars.len() ? self.chars.len() : caret;
}

<* XIM caret directions (XIMCaretDirection) that the caret callback handles. *>
const CInt XIM_FORWARD_CHAR = 0;
const CInt XIM_BACKWARD_CHAR = 1;
const CInt XIM_LINE_START = 8;
const CInt XIM_LINE_END = 9;
const CInt XIM_ABSOLUTE_POSITION = 10;

<* Move the caret as an XIM caret callback asks; returns the new position. *>
fn sz PreeditBuffer.move_caret(&self, CInt direction, CInt position)
{
	sz len = self.chars.len();
	switch (direction)
	{
		case XIM_FORWARD_CHAR: if (self.caret < len) self.caret++;
		case XIM_BACKWARD_CHAR: if (self.caret > 0) self.caret--;
		case XIM_LINE_START: self.caret = 0;
		case XIM_LINE_END: self.caret = len;
		case XIM_ABSOLUTE_POSITION: self.caret = position < 0 ? 0 : math::min((sz)position, len);
		default: break;
	}
	return self.caret;
}

<* The text as UTF-8: a single allocation from `allocator` (even when empty) that the caller frees with `text.free(allocator)`. *>
fn String PreeditBuffer.to_utf8(&self, Allocator allocator)
{
	DString s;
	s.init(tmem);
	foreach (c : self.chars) s.append_char32(c);
	return s.str_view().copy(allocator);
}

<* The byte offset of the caret in `to_utf8`. *>
fn sz PreeditBuffer.caret_byte_offset(&self)
{
	sz bytes = 0;
	for (sz i = 0; i < self.caret && i < self.chars.len(); i++)
	{
		Char32 c = self.chars[i];
		bytes += c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
	}
	return bytes;
}

<*
 Decode the first `count` characters of a NUL-terminated UTF-8 string into `out` (invalid bytes become U+FFFD).
 Returns the characters, a slice of `out`.
*>
fn Char32[] decode_utf8_chars(ZString s, sz count, Char32[] out)
{
	if (!s) return out[:0];
	String str = s.str_view();
	sz n = 0;
	sz i = 0;
	while (i < str.len && n < count && n < out.len)
	{
		char b = str[i];
		sz need = b < 0x80 ? 0 : b >> 5 == 0x6 ? 1 : b >> 4 == 0xE ? 2 : b >> 3 == 0x1E ? 3 : -1;
		if (need < 0 || i + need >= str.len)
		{
			out[n++] = 0xFFFD;
			i++;
			continue;
		}
		Char32 c = need == 0 ? (Char32)b : need == 1 ? (Char32)(b & 0x1F) : need == 2 ? (Char32)(b & 0x0F) : (Char32)(b & 0x07);
		bool ok = true;
		for (sz k = 1; k <= need; k++)
		{
			char cont = str[i + k];
			if (cont >> 6 != 0x2) { ok = false; break; }
			c = c << 6 | (Char32)(cont & 0x3F);
		}
		if (!ok)
		{
			out[n++] = 0xFFFD;
			i++;
			continue;
		}
		out[n++] = c;
		i += need + 1;
	}
	return out[:n];
}

<* True for a locale name with a UTF-8 codeset ("en_US.UTF-8", "C.utf8", ...). *>
fn bool is_utf8_locale(String name)
{
	sz? dot = name.index_of_char('.');
	if (catch dot) return false;
	String codeset = name[dot + 1..];
	if (try at = codeset.index_of_char('@')) codeset = codeset[:at];
	if (codeset.len != 5 && codeset.len != 4) return false;
	char[8] lower;
	foreach (i, c : codeset) lower[i] = c >= 'A' && c <= 'Z' ? c + 32 : c;
	String l = (String)lower[:codeset.len];
	return l == "utf-8" || l == "utf8";
}

<*
 The best input style an input method offers: preedit callbacks (egui draws the composing text), then over the spot
 (the IM draws it), then none; status "nothing" or "none". Rust (winit): `Style` in `ime/input_method.rs`.
 @return? NOT_FOUND : "the IM supports none of them"
*>
fn CULong? choose_input_style(CULong[] supported)
{
	CULong[*] preferred = {
		xlib::XIM_PREEDIT_CALLBACKS | xlib::XIM_STATUS_NOTHING, xlib::XIM_PREEDIT_CALLBACKS | xlib::XIM_STATUS_NONE,
		xlib::XIM_PREEDIT_POSITION | xlib::XIM_STATUS_NOTHING, xlib::XIM_PREEDIT_POSITION | xlib::XIM_STATUS_NONE,
		xlib::XIM_PREEDIT_NOTHING | xlib::XIM_STATUS_NOTHING, xlib::XIM_PREEDIT_NOTHING | xlib::XIM_STATUS_NONE,
		xlib::XIM_PREEDIT_NONE | xlib::XIM_STATUS_NOTHING, xlib::XIM_PREEDIT_NONE | xlib::XIM_STATUS_NONE,
	};
	foreach (want : preferred)
	{
		foreach (s : supported) if (s == want) return want;
	}
	return NOT_FOUND~;
}

<* The input method state of a Window (stays at the Window's address: the callbacks point into it). *>
struct Xim
{
	void* im; // XIM, the connection's (not owned)
	void* ic; // XIC, owned
	CULong style; // the chosen XIMStyle
	CLong filter_events; // the events the IC needs (added to the window's event mask)
	bool allowed; // set_ime_allowed(true)
	bool ic_focused; // XSetICFocus is in effect
	bool composing; // between the preedit start and done callbacks (or a commit)
	PreeditBuffer preedit; // the composing text
	xlib::XIMCallback[4] callbacks; // start, done, draw, caret
}

<* Make sure LC_CTYPE comes from the environment and is UTF-8 (XIM hands preedit text over in the locale's encoding). *>
fn void ensure_ctype_locale() @local
{
	ZString current = xlib::sys_setlocale(xlib::LC_CTYPE, null);
	if (current && current.str_view() != "C" && current.str_view() != "POSIX") return; // the app chose one
	ZString got = xlib::sys_setlocale(xlib::LC_CTYPE, "");
	if (!got || !is_utf8_locale(got.str_view())) xlib::sys_setlocale(xlib::LC_CTYPE, "C.UTF-8");
}

<* XIM preedit start callback: returns the longest preedit text the client takes (-1 = no limit). *>
fn CInt xim_preedit_start(void* ic, void* client_data, void* call_data) @local
{
	Window* w = client_data;
	if (w) w.on_preedit_start();
	return -1;
}

<* XIM preedit done callback. *>
fn void xim_preedit_done(void* ic, void* client_data, void* call_data) @local
{
	Window* w = client_data;
	if (w) w.on_preedit_done();
}

<* XIM preedit draw callback. *>
fn void xim_preedit_draw(void* ic, void* client_data, xlib::XIMPreeditDrawCallbackStruct* data) @local
{
	Window* w = client_data;
	if (w && data) w.on_preedit_draw(data);
}

<* XIM preedit caret callback. *>
fn void xim_preedit_caret(void* ic, void* client_data, xlib::XIMPreeditCaretCallbackStruct* data) @local
{
	Window* w = client_data;
	if (!w || !data) return;
	data.position = (CInt)w.xim.preedit.move_caret(data.direction, data.position);
	w.send_preedit();
}

<* The input method of the connection, opened by its first window (null if there is none). *>
fn void* Connection.input_method(&self) @local
{
	if (self.im_tried) return self.im;
	self.im_tried = true;
	if (!xlib::im_loaded()) return null;
	ensure_ctype_locale();
	if (!xlib::supports_locale()) return null;
	// XMODIFIERS (e.g. "@im=ibus") first, then the built-in method (dead keys and compose only).
	foreach (ZString modifiers : (ZString[]){ "", "@im=local", "@im=none" })
	{
		xlib::set_locale_modifiers(modifiers);
		self.im = xlib::open_im(self.display, null, null, null);
		if (self.im) break;
	}
	return self.im;
}

<* Create the window's input context on the connection's input method (nothing happens if there is none). *>
fn void Window.init_ime(&self)
{
	if (!self.conn) return;
	void* im = self.conn.input_method();
	if (!im) return;
	xlib::XIMStyles* styles;
	if (xlib::get_im_values(im, "queryInputStyle", &styles, (void*)null) || !styles) return;
	CULong? style = choose_input_style(styles.supported_styles[:styles.count_styles]);
	xlib::x_free(styles);
	if (catch style) return;
	self.xim.im = im;
	self.xim.style = style;
	self.xim.callbacks = {
		{ self, (void*)&xim_preedit_start }, { self, (void*)&xim_preedit_done },
		{ self, (void*)&xim_preedit_draw }, { self, (void*)&xim_preedit_caret },
	};
	void* ic;
	if (style & xlib::XIM_PREEDIT_CALLBACKS)
	{
		void* preedit = xlib::va_create_nested_list(0, (ZString)"preeditStartCallback", &self.xim.callbacks[0],
		                                            (ZString)"preeditDoneCallback", &self.xim.callbacks[1],
		                                            (ZString)"preeditDrawCallback", &self.xim.callbacks[2],
		                                            (ZString)"preeditCaretCallback", &self.xim.callbacks[3], (void*)null);
		ic = xlib::create_ic(im, (ZString)"inputStyle", style, (ZString)"clientWindow", self.window_id,
		                     (ZString)"focusWindow", self.window_id, (ZString)"preeditAttributes", preedit, (void*)null);
		if (preedit) xlib::x_free(preedit);
	}
	else
	{
		ic = xlib::create_ic(im, (ZString)"inputStyle", style, (ZString)"clientWindow", self.window_id,
		                     (ZString)"focusWindow", self.window_id, (void*)null);
	}
	if (!ic)
	{
		self.xim.im = null;
		return;
	}
	self.xim.ic = ic;
	CLong filter;
	if (!xlib::get_ic_values(ic, (ZString)"filterEvents", &filter, (void*)null)) self.xim.filter_events = filter;
	xlib::select_input(self.display, self.window_id, WINDOW_EVENT_MASK | self.xim.filter_events);
	xlib::unset_ic_focus(ic);
}

<* Destroy the input context (the input method belongs to the connection). *>
fn void Window.destroy_ime(&self)
{
	if (self.xim.ic) xlib::destroy_ic(self.xim.ic);
	self.xim.preedit.free();
	self.xim = {};
}

<* Is there an input method (`set_ime_allowed` does something)? *>
fn bool Window.has_ime(&self) => self.xim.ic != null;

<* Give the input context the focus while the IME is allowed and the window focused (XSetICFocus / XUnsetICFocus). *>
fn void Window.update_ic_focus(&self)
{
	if (!self.xim.ic) return;
	bool want = self.xim.allowed && self.focused;
	if (want == self.xim.ic_focused) return;
	self.xim.ic_focused = want;
	if (want)
	{
		xlib::set_ic_focus(self.xim.ic);
	}
	else
	{
		xlib::unset_ic_focus(self.xim.ic);
	}
}

<* Send the composing text as an Ime PREEDIT (with the caret as an empty range). *>
fn void Window.send_preedit(&self)
{
	@pool()
	{
		String text = self.xim.preedit.to_utf8(tmem);
		sz caret = self.xim.preedit.caret_byte_offset();
		self.send(window_event::ime({ .kind = PREEDIT, .text = text, .has_cursor = true, .cursor = { (usz)caret, (usz)caret } }));
	};
}

<* The IM started composing. *>
fn void Window.on_preedit_start(&self)
{
	self.xim.composing = true;
	self.xim.preedit.clear();
}

<* The IM stopped composing (the text was committed or cancelled): clear the preedit. *>
fn void Window.on_preedit_done(&self)
{
	self.xim.composing = false;
	self.xim.preedit.clear();
	self.send(window_event::ime({ .kind = PREEDIT }));
}

<* The IM changed the composing text. *>
fn void Window.on_preedit_draw(&self, xlib::XIMPreeditDrawCallbackStruct* data)
{
	self.xim.composing = true;
	@pool()
	{
		Char32[] text;
		xlib::XIMText* t = data.text;
		if (t && t.string)
		{
			Char32[] buf = mem::temp_array(Char32, (sz)t.length + 1);
			if (t.encoding_is_wchar)
			{
				// wchar_t is UTF-32 on Linux.
				Char32* w = t.string;
				sz n = 0;
				while (n < t.length && w[n]) { buf[n] = w[n]; n++; }
				text = buf[:n];
			}
			else
			{
				text = decode_utf8_chars((ZString)t.string, t.length, buf);
			}
		}
		self.xim.preedit.apply_draw((sz)math::max(data.chg_first, 0), (sz)math::max(data.chg_length, 0), text,
		                            (sz)math::max(data.caret, 0));
	};
	self.send_preedit();
}

<* Committed text from the IM: clear the preedit, then COMMIT (winit's order). *>
fn void Window.commit_ime_text(&self, String text)
{
	self.send(window_event::ime({ .kind = PREEDIT }));
	self.send(window_event::ime({ .kind = COMMIT, .text = text }));
	self.xim.composing = false;
	self.xim.preedit.clear();
}

<* Let the IME compose text (ENABLED) or stop it (DISABLED, dropping any composition). *>
fn void Window.set_ime_allowed(&self, bool allowed) @dynamic
{
	if (!self.xim.ic || self.xim.allowed == allowed) return;
	self.xim.allowed = allowed;
	if (!allowed && self.xim.composing)
	{
		char* rest = xlib::utf8_reset_ic(self.xim.ic);
		if (rest) xlib::x_free(rest);
		self.xim.composing = false;
		self.xim.preedit.clear();
		self.send(window_event::ime({ .kind = PREEDIT }));
	}
	self.update_ic_focus();
	self.send(window_event::ime({ .kind = allowed ? ENABLED : DISABLED }));
}

<* Tell the IM where the text cursor is (XNSpotLocation, the bottom-left of the area), for its candidate window. *>
fn void Window.set_ime_cursor_area(&self, int[<2>] position, uint[<2>] size) @dynamic
{
	if (!self.xim.ic || !(self.xim.style & (xlib::XIM_PREEDIT_CALLBACKS | xlib::XIM_PREEDIT_POSITION))) return;
	xlib::XPoint spot = { (CShort)math::clamp(position.x, -32768, 32767), (CShort)math::clamp(position.y + (int)size.y, -32768, 32767) };
	void* attrs = xlib::va_create_nested_list(0, (ZString)"spotLocation", &spot, (void*)null);
	if (!attrs) return;
	xlib::set_ic_values(self.xim.ic, (ZString)"preeditAttributes", attrs, (void*)null);
	xlib::x_free(attrs);
}

<*
 The text of a key press through the input context (Xutf8LookupString), allocated with `allocator`; also gives the
 keysym. Empty if the press produced no text.
*>
fn String Window.ic_lookup(&self, Allocator allocator, xlib::XKeyEvent* ev, xlib::KeySym* keysym)
{
	char[64] buf;
	CInt status;
	*keysym = 0;
	CInt n = xlib::utf8_lookup_string(self.xim.ic, ev, &buf, buf.len, keysym, &status);
	if (status == xlib::XBUFFER_OVERFLOW && n > 0)
	{
		char[] big = alloc::new_array(allocator, char, (sz)n + 1);
		n = xlib::utf8_lookup_string(self.xim.ic, ev, big.ptr, (CInt)big.len, keysym, &status);
		if (status != xlib::XLOOKUP_CHARS && status != xlib::XLOOKUP_BOTH) return "";
		return (String)big[:(sz)math::max(n, 0)];
	}
	if (status != xlib::XLOOKUP_KEYSYM && status != xlib::XLOOKUP_BOTH) *keysym = 0;
	if ((status != xlib::XLOOKUP_CHARS && status != xlib::XLOOKUP_BOTH) || n <= 0) return "";
	return ((String)buf[:n]).copy(allocator);
}
