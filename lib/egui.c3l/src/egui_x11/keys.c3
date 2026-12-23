<*
 egui_x11 pure helpers (no X server needed, unit tested in tests/egui_x11_test.c3):
 keysym -> egui::Key, keysym -> text, X modifier state -> Modifiers, X button numbers,
 cursor icon -> cursorfont shape, and the copy/cut/paste shortcut rules (same as egui_win32).
*>
module egui_x11 @feat(LINUX);
import egui, emath, egui_winit, egui_x11::xlib, std::core::string, std::core::string::conv;

<*
 Map one keysym to an egui Key. Letters map case-insensitively, keypad keys like their main
 keyboard counterparts (KP_1 -> NUM1, KP_End -> END), punctuation by the character it types.
 @return? NOT_FOUND : "for keys egui does not know (modifiers, media keys, ...)"
*>
fn Key? keysym_to_key(xlib::KeySym ks)
{
	switch
	{
		case ks >= '0' && ks <= '9': return Key::from_ordinal(Key.NUM0.ordinal + (usz)(ks - '0'));
		case ks >= 'a' && ks <= 'z': return Key::from_ordinal(Key.A.ordinal + (usz)(ks - 'a'));
		case ks >= 'A' && ks <= 'Z': return Key::from_ordinal(Key.A.ordinal + (usz)(ks - 'A'));
		case ks >= xlib::XK_KP_0 && ks <= xlib::XK_KP_9: return Key::from_ordinal(Key.NUM0.ordinal + (usz)(ks - xlib::XK_KP_0));
		case ks >= xlib::XK_F1 && ks <= xlib::XK_F12: return Key::from_ordinal(Key.F1.ordinal + (usz)(ks - xlib::XK_F1));
	}
	switch (ks)
	{
		case xlib::XK_DOWN: case xlib::XK_KP_DOWN: return ARROW_DOWN;
		case xlib::XK_LEFT: case xlib::XK_KP_LEFT: return ARROW_LEFT;
		case xlib::XK_RIGHT: case xlib::XK_KP_RIGHT: return ARROW_RIGHT;
		case xlib::XK_UP: case xlib::XK_KP_UP: return ARROW_UP;
		case xlib::XK_ESCAPE: return ESCAPE;
		case xlib::XK_TAB: case xlib::XK_ISO_LEFT_TAB: case xlib::XK_KP_TAB: return TAB;
		case xlib::XK_BACKSPACE: return BACKSPACE;
		case xlib::XK_RETURN: case xlib::XK_KP_ENTER: return ENTER;
		case ' ': case xlib::XK_KP_SPACE: return SPACE;
		case xlib::XK_INSERT: case xlib::XK_KP_INSERT: return INSERT;
		case xlib::XK_DELETE: case xlib::XK_KP_DELETE: return DELETE;
		case xlib::XK_HOME: case xlib::XK_KP_HOME: return HOME;
		case xlib::XK_END: case xlib::XK_KP_END: return END;
		case xlib::XK_PAGE_UP: case xlib::XK_KP_PAGE_UP: return PAGE_UP;
		case xlib::XK_PAGE_DOWN: case xlib::XK_KP_PAGE_DOWN: return PAGE_DOWN;
		case ':': return COLON;
		case ',': case xlib::XK_KP_SEPARATOR: return COMMA;
		case '\\': return BACKSLASH;
		case '/': case xlib::XK_KP_DIVIDE: return SLASH;
		case '|': return PIPE;
		case '?': return QUESTIONMARK;
		case '[': return OPEN_BRACKET;
		case ']': return CLOSE_BRACKET;
		case '`': return BACKTICK;
		case '-': case xlib::XK_KP_SUBTRACT: return MINUS;
		case '.': case xlib::XK_KP_DECIMAL: return PERIOD;
		case '+': case xlib::XK_KP_ADD: return PLUS;
		case '=': case xlib::XK_KP_EQUAL: return EQUALS;
		case ';': return SEMICOLON;
		case '\'': return QUOTE;
		default: return NOT_FOUND~;
	}
}

<* Is `ks` a keypad keysym (XK_KP_Space..XK_KP_Equal)? *>
fn bool is_keypad_keysym(xlib::KeySym ks) @local => ks >= xlib::XK_KP_SPACE && ks <= xlib::XK_KP_EQUAL;

<*
 Pick the egui Key for a key event. `unshifted` is XLookupKeysym(event, 0) (the key's base
 symbol, so shift+1 is still NUM1 like egui_win32's virtual keys); `translated` is what
 XLookupString produced (honours shift / num lock). Keypad keys use the translated symbol so
 num lock decides between digits and navigation, like Windows.
 @return? NOT_FOUND
*>
fn Key? key_from_keysyms(xlib::KeySym unshifted, xlib::KeySym translated)
{
	if (is_keypad_keysym(translated)) return keysym_to_key(translated);
	if (try key = keysym_to_key(unshifted)) return key;
	return keysym_to_key(translated);
}

<*
 The character a keysym types: Latin-1 keysyms (0x20..0x7E, 0xA0..0xFF) are their code
 point, Unicode keysyms are 0x01000000 | code point, and keypad keys type their symbol.
 @return? NOT_FOUND : "for keysyms that type no character (function keys, legacy non-Latin-1 keysyms, ...)"
*>
fn Char32? keysym_to_char32(xlib::KeySym ks)
{
	switch
	{
		case (ks >= 0x20 && ks <= 0x7e) || (ks >= 0xa0 && ks <= 0xff): return (Char32)ks;
		case ks >= 0x01000100 && ks <= 0x0110ffff: return (Char32)(ks - 0x01000000);
		case ks >= xlib::XK_KP_0 && ks <= xlib::XK_KP_9: return (Char32)('0' + (ks - xlib::XK_KP_0));
	}
	switch (ks)
	{
		case xlib::XK_KP_SPACE: return ' ';
		case xlib::XK_KP_MULTIPLY: return '*';
		case xlib::XK_KP_ADD: return '+';
		case xlib::XK_KP_SEPARATOR: return ',';
		case xlib::XK_KP_SUBTRACT: return '-';
		case xlib::XK_KP_DECIMAL: return '.';
		case xlib::XK_KP_DIVIDE: return '/';
		case xlib::XK_KP_EQUAL: return '=';
		default: return NOT_FOUND~;
	}
}

<* egui_winit's rule: no ASCII control characters and nothing from the private use areas. *>
fn bool is_printable_char(Char32 c)
{
	bool private_use = (c >= 0xE000 && c <= 0xF8FF) || (c >= 0xF0000 && c <= 0xFFFFD) || (c >= 0x100000 && c <= 0x10FFFD);
	return c >= 32 && c != 127 && (c < 0x80 || c > 0x9F) && !private_use;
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

<* Modifiers as egui sees them on Linux: `command` mirrors ctrl. *>
fn Modifiers modifiers_from(bool alt, bool ctrl, bool shift)
{
	return { .alt = alt, .ctrl = ctrl, .shift = shift, .command = ctrl };
}

<* Modifiers from an X event's `state` field (Shift = 1, Control = 4, Mod1 = alt). *>
fn Modifiers modifiers_from_state(uint state)
{
	return modifiers_from((state & xlib::MOD1_MASK) != 0, (state & xlib::CONTROL_MASK) != 0, (state & xlib::SHIFT_MASK) != 0);
}

<*
 X reports the modifier state from *before* a key event. For a modifier key itself, apply
 the press/release so egui sees e.g. shift held right after Shift_L goes down.
*>
fn Modifiers modifiers_after_key(uint state, xlib::KeySym ks, bool pressed)
{
	Modifiers m = modifiers_from_state(state);
	switch (ks)
	{
		case xlib::XK_SHIFT_L: case xlib::XK_SHIFT_R:
			m.shift = pressed;
		case xlib::XK_CONTROL_L: case xlib::XK_CONTROL_R:
			m.ctrl = pressed;
			m.command = pressed;
		case xlib::XK_ALT_L: case xlib::XK_ALT_R: case xlib::XK_META_L: case xlib::XK_META_R:
			m.alt = pressed;
	}
	return m;
}

<*
 X pointer button number -> egui button (1 left, 2 middle, 3 right, 8 back, 9 forward).
 @return? NOT_FOUND : "for the wheel buttons 4..7 and unknown buttons"
*>
fn PointerButton? x_button_to_pointer(uint button)
{
	switch (button)
	{
		case 1: return PRIMARY;
		case 2: return MIDDLE;
		case 3: return SECONDARY;
		case 8: return EXTRA1;
		case 9: return EXTRA2;
		default: return NOT_FOUND~;
	}
}

<*
 Wheel "buttons" -> egui MouseWheelEvent delta in lines, using egui_win32's convention:
 4 = wheel up = +y, 5 = down = -y, 6 = scroll left = +x, 7 = scroll right = -x.
 @return? NOT_FOUND : "for buttons that are not wheel buttons"
*>
fn Vec2? wheel_delta(uint button)
{
	switch (button)
	{
		case 4: return { 0, 1 };
		case 5: return { 0, -1 };
		case 6: return { 1, 0 };
		case 7: return { -1, 0 };
		default: return NOT_FOUND~;
	}
}

<* The cursorfont shape for an egui cursor icon; 0 for CursorIcon.NONE (an invisible cursor is used). *>
fn uint cursor_icon_to_shape(CursorIcon icon)
{
	switch (icon)
	{
		case DEFAULT: return xlib::XC_LEFT_PTR;
		case NONE: return 0;
		case POINTING_HAND: return xlib::XC_HAND2;
		case TEXT: return xlib::XC_XTERM;
		case CROSSHAIR: return xlib::XC_CROSSHAIR;
		case MOVE: return xlib::XC_FLEUR;
		case GRAB: return xlib::XC_HAND1;
		case GRABBING: return xlib::XC_FLEUR;
		case NOT_ALLOWED: return xlib::XC_CIRCLE;
		case WAIT: return xlib::XC_WATCH;
		case RESIZE_HORIZONTAL: return xlib::XC_SB_H_DOUBLE_ARROW;
		case RESIZE_VERTICAL: return xlib::XC_SB_V_DOUBLE_ARROW;
		case RESIZE_NE_SW: return xlib::XC_TOP_RIGHT_CORNER;
		case RESIZE_NW_SE: return xlib::XC_BOTTOM_RIGHT_CORNER;
		case RESIZE_EAST: return xlib::XC_RIGHT_SIDE;
		case RESIZE_WEST: return xlib::XC_LEFT_SIDE;
		case RESIZE_NORTH: return xlib::XC_TOP_SIDE;
		case RESIZE_SOUTH: return xlib::XC_BOTTOM_SIDE;
		case CONTEXT_MENU: return xlib::XC_RIGHT_PTR;
		case HELP: return xlib::XC_QUESTION_ARROW;
		case ALIAS: return xlib::XC_EXCHANGE;
		case COPY: return xlib::XC_PLUS;
		case ZOOM_IN: return xlib::XC_PLUS;
		case ZOOM_OUT: return xlib::XC_TARGET;
		case PROGRESS: return xlib::XC_WATCH;
		case CELL: return xlib::XC_CROSSHAIR;
		case VERTICAL_TEXT: return xlib::XC_XTERM;
		case NO_DROP: return xlib::XC_CIRCLE;
		case ALL_SCROLL: return xlib::XC_FLEUR;
		case RESIZE_COLUMN: return xlib::XC_SB_H_DOUBLE_ARROW;
		case RESIZE_ROW: return xlib::XC_SB_V_DOUBLE_ARROW;
		case RESIZE_NORTH_EAST: return xlib::XC_TOP_RIGHT_CORNER;
		case RESIZE_SOUTH_WEST: return xlib::XC_BOTTOM_LEFT_CORNER;
		case RESIZE_NORTH_WEST: return xlib::XC_TOP_LEFT_CORNER;
		case RESIZE_SOUTH_EAST: return xlib::XC_BOTTOM_RIGHT_CORNER;
	}
}

<* ctrl+C or ctrl+Insert. *>
fn bool is_copy_command(Modifiers m, Key key) => (m.command && !m.alt && key == C) || (m.ctrl && !m.shift && key == INSERT);
<* ctrl+X or shift+Delete. *>
fn bool is_cut_command(Modifiers m, Key key) => (m.command && !m.alt && key == X) || (m.shift && !m.ctrl && key == DELETE);
<* ctrl+V or shift+Insert. *>
fn bool is_paste_command(Modifiers m, Key key) => (m.command && !m.alt && key == V) || (m.shift && !m.ctrl && key == INSERT);

<*
 Should a typed character become a TEXT event? Characters typed while ctrl is held (without
 alt) are shortcuts, not text.
*>
fn bool should_emit_text(Char32 c, Modifiers m) => is_printable_char(c) && !(m.ctrl && !m.alt);

<*
 Parse the `Xft.dpi` resource from an XResourceManagerString() database.
 @return? NOT_FOUND : "if the resource is missing or not a positive number"
*>
fn float? parse_xft_dpi(String resources)
{
	foreach (line : resources.tsplit("\n"))
	{
		String l = line.trim();
		if (!l.starts_with("Xft.dpi")) continue;
		String rest = l[7..].trim();
		if (!rest.len || rest[0] != ':') continue;
		double? dpi = rest[1..].trim().to_double();
		if (try dpi && dpi > 0) return (float)dpi;
	}
	return NOT_FOUND~;
}

<* egui_winit's ModifiersState from an X event's `state` field (Mod4 = super). *>
fn ModifiersState modifiers_state_from_x(uint state)
{
	return { .shift_key = (state & xlib::SHIFT_MASK) != 0, .control_key = (state & xlib::CONTROL_MASK) != 0,
	         .alt_key = (state & xlib::MOD1_MASK) != 0, .super_key = (state & xlib::MOD4_MASK) != 0 };
}

<* `modifiers_state_from_x` with the press/release of a modifier key itself applied (see `modifiers_after_key`). *>
fn ModifiersState modifiers_state_after_key(uint state, xlib::KeySym ks, bool pressed)
{
	ModifiersState m = modifiers_state_from_x(state);
	switch (ks)
	{
		case xlib::XK_SHIFT_L: case xlib::XK_SHIFT_R: m.shift_key = pressed;
		case xlib::XK_CONTROL_L: case xlib::XK_CONTROL_R: m.control_key = pressed;
		case xlib::XK_ALT_L: case xlib::XK_ALT_R: case xlib::XK_META_L: case xlib::XK_META_R: m.alt_key = pressed;
		case 0xffeb: case 0xffec: m.super_key = pressed; // XK_Super_L / XK_Super_R
	}
	return m;
}

<* The winit mouse button of an X button number (1 left, 2 middle, 3 right, 8 back, 9 forward, others OTHER). *>
fn egui_winit::MouseButton x_button_to_mouse_button(uint button)
{
	switch (button)
	{
		case 1: return LEFT;
		case 2: return MIDDLE;
		case 3: return RIGHT;
		case 8: return BACK;
		case 9: return FORWARD;
		default: return OTHER;
	}
}
