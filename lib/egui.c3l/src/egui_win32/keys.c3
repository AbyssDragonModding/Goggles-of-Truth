<*
 egui_win32 pure helpers (no window needed, unit tested in tests/egui_win32_test.c3):
 virtual-key -> egui::Key, cursor icon -> IDC_*, UTF-16 decoding of WM_CHAR units,
 and the copy/cut/paste shortcut rules (egui_winit's `is_copy_command` & co.).
*>
module egui_win32 @feat(WIN32);
import egui, egui_win32::ffi, std::core::string, std::core::string::conv;

<* A UTF-16 unit could not be decoded (yet): an unpaired surrogate, or the first half of a pair. *>
excuse INCOMPLETE_UTF16;

<*
 Map a Win32 virtual-key code (wParam of WM_KEYDOWN) to an egui Key.
 Letters and digits map by their US position, OEM keys by their US-layout meaning.
 @return? NOT_FOUND : "for keys egui does not know (modifiers, media keys, ...)"
*>
fn Key? vk_to_key(uint vk)
{
	switch
	{
		case vk >= '0' && vk <= '9': return Key::from_ordinal(Key.NUM0.ordinal + (vk - '0'));
		case vk >= 'A' && vk <= 'Z': return Key::from_ordinal(Key.A.ordinal + (vk - 'A'));
		case vk >= ffi::VK_NUMPAD0 && vk <= ffi::VK_NUMPAD9: return Key::from_ordinal(Key.NUM0.ordinal + (vk - ffi::VK_NUMPAD0));
		case vk >= ffi::VK_F1 && vk <= ffi::VK_F12: return Key::from_ordinal(Key.F1.ordinal + (vk - ffi::VK_F1));
	}
	switch (vk)
	{
		case ffi::VK_DOWN: return ARROW_DOWN;
		case ffi::VK_LEFT: return ARROW_LEFT;
		case ffi::VK_RIGHT: return ARROW_RIGHT;
		case ffi::VK_UP: return ARROW_UP;
		case ffi::VK_ESCAPE: return ESCAPE;
		case ffi::VK_TAB: return TAB;
		case ffi::VK_BACK: return BACKSPACE;
		case ffi::VK_RETURN: return ENTER;
		case ffi::VK_SPACE: return SPACE;
		case ffi::VK_INSERT: return INSERT;
		case ffi::VK_DELETE: return DELETE;
		case ffi::VK_HOME: return HOME;
		case ffi::VK_END: return END;
		case ffi::VK_PRIOR: return PAGE_UP;
		case ffi::VK_NEXT: return PAGE_DOWN;
		case ffi::VK_OEM_1: return SEMICOLON;
		case ffi::VK_OEM_PLUS: return EQUALS;
		case ffi::VK_OEM_COMMA: return COMMA;
		case ffi::VK_OEM_MINUS: return MINUS;
		case ffi::VK_OEM_PERIOD: return PERIOD;
		case ffi::VK_OEM_2: return SLASH;
		case ffi::VK_OEM_3: return BACKTICK;
		case ffi::VK_OEM_4: return OPEN_BRACKET;
		case ffi::VK_OEM_5: return BACKSLASH;
		case ffi::VK_OEM_6: return CLOSE_BRACKET;
		case ffi::VK_OEM_7: return QUOTE;
		case ffi::VK_ADD: return PLUS;
		case ffi::VK_SUBTRACT: return MINUS;
		case ffi::VK_DECIMAL: return PERIOD;
		case ffi::VK_DIVIDE: return SLASH;
		default: return NOT_FOUND~;
	}
}

<* The IDC_* system cursor for an egui cursor icon; 0 for CursorIcon.NONE (hide the cursor). *>
fn uint cursor_icon_to_idc(CursorIcon icon)
{
	switch (icon)
	{
		case DEFAULT: return ffi::IDC_ARROW;
		case NONE: return 0;
		case POINTING_HAND: return ffi::IDC_HAND;
		case TEXT: return ffi::IDC_IBEAM;
		case CROSSHAIR: return ffi::IDC_CROSS;
		case MOVE:
		case GRAB:
		case GRABBING: return ffi::IDC_SIZEALL;
		case NOT_ALLOWED: return ffi::IDC_NO;
		case WAIT: return ffi::IDC_WAIT;
		case RESIZE_HORIZONTAL:
		case RESIZE_EAST:
		case RESIZE_WEST: return ffi::IDC_SIZEWE;
		case RESIZE_VERTICAL:
		case RESIZE_NORTH:
		case RESIZE_SOUTH: return ffi::IDC_SIZENS;
		case RESIZE_NE_SW: return ffi::IDC_SIZENESW;
		case RESIZE_NW_SE: return ffi::IDC_SIZENWSE;
		case CONTEXT_MENU:
		case HELP:
		case ALIAS:
		case COPY:
		case ZOOM_IN:
		case ZOOM_OUT: return ffi::IDC_ARROW;
		case PROGRESS: return ffi::IDC_WAIT;
		case CELL: return ffi::IDC_CROSS;
		case VERTICAL_TEXT: return ffi::IDC_IBEAM;
		case NO_DROP: return ffi::IDC_NO;
		case ALL_SCROLL: return ffi::IDC_SIZEALL;
		case RESIZE_COLUMN: return ffi::IDC_SIZEWE;
		case RESIZE_ROW: return ffi::IDC_SIZENS;
		case RESIZE_NORTH_EAST:
		case RESIZE_SOUTH_WEST: return ffi::IDC_SIZENESW;
		case RESIZE_NORTH_WEST:
		case RESIZE_SOUTH_EAST: return ffi::IDC_SIZENWSE;
	}
}

<*
 Reassembles the UTF-16 code units Windows sends one per WM_CHAR into code points.
*>
struct Utf16Decoder
{
	Char16 high_surrogate; // 0 = none pending
}

<*
 Feed one UTF-16 unit.
 @return? INCOMPLETE_UTF16 : "when `unit` is a high surrogate (wait for the low half) or an unpaired low surrogate"
*>
fn Char32? Utf16Decoder.push(&self, Char16 unit)
{
	if (unit >= 0xD800 && unit <= 0xDBFF)
	{
		self.high_surrogate = unit;
		return INCOMPLETE_UTF16~;
	}
	if (unit >= 0xDC00 && unit <= 0xDFFF)
	{
		Char16 high = self.high_surrogate;
		self.high_surrogate = 0;
		if (!high) return INCOMPLETE_UTF16~;
		return 0x10000 + (((Char32)high - 0xD800) << 10) + ((Char32)unit - 0xDC00);
	}
	self.high_surrogate = 0;
	return (Char32)unit;
}

<* egui_winit's rule: no ASCII control characters and nothing from the private use areas (function keys on Mac). *>
fn bool is_printable_char(Char32 c)
{
	bool private_use = (c >= 0xE000 && c <= 0xF8FF) || (c >= 0xF0000 && c <= 0xFFFFD) || (c >= 0x100000 && c <= 0x10FFFD);
	return c >= 32 && c != 127 && !private_use;
}

<*
 Encode a code point as a UTF-8 String allocated with `allocator`.
 @return? string::CONVERSION_FAILED : "for values that are not Unicode scalar values"
*>
fn String? char32_to_string(Allocator allocator, Char32 c)
{
	char[4] buf;
	sz n = conv::char32_to_utf8(c, &buf)!;
	return ((String)buf[:n]).copy(allocator);
}

<* Modifiers as egui sees them on Windows: `command` mirrors ctrl. *>
fn Modifiers modifiers_from(bool alt, bool ctrl, bool shift)
{
	return { .alt = alt, .ctrl = ctrl, .shift = shift, .command = ctrl };
}

<* Read the current keyboard modifier state (GetKeyState, i.e. as of the message being processed). *>
fn Modifiers current_modifiers()
{
	return modifiers_from(ffi::key_down(ffi::VK_MENU), ffi::key_down(ffi::VK_CONTROL), ffi::key_down(ffi::VK_SHIFT));
}

<* ctrl+C or ctrl+Insert. *>
fn bool is_copy_command(Modifiers m, Key key) => (m.command && !m.alt && key == C) || (m.ctrl && !m.shift && key == INSERT);
<* ctrl+X or shift+Delete. *>
fn bool is_cut_command(Modifiers m, Key key) => (m.command && !m.alt && key == X) || (m.shift && !m.ctrl && key == DELETE);
<* ctrl+V or shift+Insert. *>
fn bool is_paste_command(Modifiers m, Key key) => (m.command && !m.alt && key == V) || (m.shift && !m.ctrl && key == INSERT);

<*
 Should a WM_CHAR be turned into text? Characters typed while ctrl is held (without alt, so
 AltGr = ctrl+alt still types) are shortcuts, not text.
*>
fn bool should_emit_text(Char32 c, Modifiers m) => is_printable_char(c) && !(m.ctrl && !m.alt);
