<*
 egui_cocoa pure helpers (no window needed, unit tested in tests/egui_cocoa_test.c3):
 macOS virtual key codes (kVK_*, Carbon's Events.h) -> egui::Key, NSEvent modifier flags ->
 egui Modifiers, NSEvent `characters` filtering, cursor icon -> NSCursor selector, and the
 copy/cut/paste shortcut rules.
*>
module egui_cocoa @feat(MACOS);
import egui, emath, egui_winit, std::core::string, std::core::string::conv;

// ---- kVK_* virtual key codes (HIToolbox/Events.h). Letters/digits are ANSI positions.
<* macOS virtual key codes (kVK_*). *>
const ushort KVK_ANSI_A = 0x00;
const ushort KVK_ANSI_S = 0x01;
const ushort KVK_ANSI_D = 0x02;
const ushort KVK_ANSI_F = 0x03;
const ushort KVK_ANSI_H = 0x04;
const ushort KVK_ANSI_G = 0x05;
const ushort KVK_ANSI_Z = 0x06;
const ushort KVK_ANSI_X = 0x07;
const ushort KVK_ANSI_C = 0x08;
const ushort KVK_ANSI_V = 0x09;
const ushort KVK_ANSI_B = 0x0B;
const ushort KVK_ANSI_Q = 0x0C;
const ushort KVK_ANSI_W = 0x0D;
const ushort KVK_ANSI_E = 0x0E;
const ushort KVK_ANSI_R = 0x0F;
const ushort KVK_ANSI_Y = 0x10;
const ushort KVK_ANSI_T = 0x11;
const ushort KVK_ANSI_1 = 0x12;
const ushort KVK_ANSI_2 = 0x13;
const ushort KVK_ANSI_3 = 0x14;
const ushort KVK_ANSI_4 = 0x15;
const ushort KVK_ANSI_6 = 0x16;
const ushort KVK_ANSI_5 = 0x17;
const ushort KVK_ANSI_EQUAL = 0x18;
const ushort KVK_ANSI_9 = 0x19;
const ushort KVK_ANSI_7 = 0x1A;
const ushort KVK_ANSI_MINUS = 0x1B;
const ushort KVK_ANSI_8 = 0x1C;
const ushort KVK_ANSI_0 = 0x1D;
const ushort KVK_ANSI_RIGHT_BRACKET = 0x1E;
const ushort KVK_ANSI_O = 0x1F;
const ushort KVK_ANSI_U = 0x20;
const ushort KVK_ANSI_LEFT_BRACKET = 0x21;
const ushort KVK_ANSI_I = 0x22;
const ushort KVK_ANSI_P = 0x23;
const ushort KVK_RETURN = 0x24;
const ushort KVK_ANSI_L = 0x25;
const ushort KVK_ANSI_J = 0x26;
const ushort KVK_ANSI_QUOTE = 0x27;
const ushort KVK_ANSI_K = 0x28;
const ushort KVK_ANSI_SEMICOLON = 0x29;
const ushort KVK_ANSI_BACKSLASH = 0x2A;
const ushort KVK_ANSI_COMMA = 0x2B;
const ushort KVK_ANSI_SLASH = 0x2C;
const ushort KVK_ANSI_N = 0x2D;
const ushort KVK_ANSI_M = 0x2E;
const ushort KVK_ANSI_PERIOD = 0x2F;
const ushort KVK_TAB = 0x30;
const ushort KVK_SPACE = 0x31;
const ushort KVK_ANSI_GRAVE = 0x32;
const ushort KVK_DELETE = 0x33;          // backspace
const ushort KVK_ESCAPE = 0x35;
const ushort KVK_RIGHT_COMMAND = 0x36;
const ushort KVK_COMMAND = 0x37;
const ushort KVK_SHIFT = 0x38;
const ushort KVK_CAPS_LOCK = 0x39;
const ushort KVK_OPTION = 0x3A;
const ushort KVK_CONTROL = 0x3B;
const ushort KVK_RIGHT_SHIFT = 0x3C;
const ushort KVK_RIGHT_OPTION = 0x3D;
const ushort KVK_RIGHT_CONTROL = 0x3E;
const ushort KVK_FUNCTION = 0x3F;
const ushort KVK_ANSI_KEYPAD_DECIMAL = 0x41;
const ushort KVK_ANSI_KEYPAD_MULTIPLY = 0x43;
const ushort KVK_ANSI_KEYPAD_PLUS = 0x45;
const ushort KVK_ANSI_KEYPAD_CLEAR = 0x47;
const ushort KVK_ANSI_KEYPAD_DIVIDE = 0x4B;
const ushort KVK_ANSI_KEYPAD_ENTER = 0x4C;
const ushort KVK_ANSI_KEYPAD_MINUS = 0x4E;
const ushort KVK_ANSI_KEYPAD_EQUALS = 0x51;
const ushort KVK_ANSI_KEYPAD_0 = 0x52;
const ushort KVK_ANSI_KEYPAD_1 = 0x53;
const ushort KVK_ANSI_KEYPAD_2 = 0x54;
const ushort KVK_ANSI_KEYPAD_3 = 0x55;
const ushort KVK_ANSI_KEYPAD_4 = 0x56;
const ushort KVK_ANSI_KEYPAD_5 = 0x57;
const ushort KVK_ANSI_KEYPAD_6 = 0x58;
const ushort KVK_ANSI_KEYPAD_7 = 0x59;
const ushort KVK_ANSI_KEYPAD_8 = 0x5B;
const ushort KVK_ANSI_KEYPAD_9 = 0x5C;
const ushort KVK_F5 = 0x60;
const ushort KVK_F6 = 0x61;
const ushort KVK_F7 = 0x62;
const ushort KVK_F3 = 0x63;
const ushort KVK_F8 = 0x64;
const ushort KVK_F9 = 0x65;
const ushort KVK_F11 = 0x67;
const ushort KVK_F10 = 0x6D;
const ushort KVK_F12 = 0x6F;
const ushort KVK_HELP = 0x72;            // the Insert position on PC keyboards
const ushort KVK_HOME = 0x73;
const ushort KVK_PAGE_UP = 0x74;
const ushort KVK_FORWARD_DELETE = 0x75;
const ushort KVK_F4 = 0x76;
const ushort KVK_END = 0x77;
const ushort KVK_F2 = 0x78;
const ushort KVK_PAGE_DOWN = 0x79;
const ushort KVK_F1 = 0x7A;
const ushort KVK_LEFT_ARROW = 0x7B;
const ushort KVK_RIGHT_ARROW = 0x7C;
const ushort KVK_DOWN_ARROW = 0x7D;
const ushort KVK_UP_ARROW = 0x7E;

// ---- NSEventModifierFlags
<* NSEventModifierFlags bits. *>
const ulong NS_MODIFIER_CAPS_LOCK = 1ul << 16;
const ulong NS_MODIFIER_SHIFT = 1ul << 17;
const ulong NS_MODIFIER_CONTROL = 1ul << 18;
const ulong NS_MODIFIER_OPTION = 1ul << 19;
const ulong NS_MODIFIER_COMMAND = 1ul << 20;

<*
 Map a macOS virtual key code (NSEvent.keyCode) to an egui Key. Letters, digits and
 punctuation map by their US (ANSI) position, like egui_win32 does.
 @return? NOT_FOUND : "for keys egui does not know (modifiers, media keys, F13+, ...)"
*>
fn Key? keycode_to_key(ushort code)
{
	switch (code)
	{
		case KVK_ANSI_A: return A;
		case KVK_ANSI_B: return B;
		case KVK_ANSI_C: return C;
		case KVK_ANSI_D: return D;
		case KVK_ANSI_E: return E;
		case KVK_ANSI_F: return F;
		case KVK_ANSI_G: return G;
		case KVK_ANSI_H: return H;
		case KVK_ANSI_I: return I;
		case KVK_ANSI_J: return J;
		case KVK_ANSI_K: return K;
		case KVK_ANSI_L: return L;
		case KVK_ANSI_M: return M;
		case KVK_ANSI_N: return N;
		case KVK_ANSI_O: return O;
		case KVK_ANSI_P: return P;
		case KVK_ANSI_Q: return Q;
		case KVK_ANSI_R: return R;
		case KVK_ANSI_S: return S;
		case KVK_ANSI_T: return T;
		case KVK_ANSI_U: return U;
		case KVK_ANSI_V: return V;
		case KVK_ANSI_W: return W;
		case KVK_ANSI_X: return X;
		case KVK_ANSI_Y: return Y;
		case KVK_ANSI_Z: return Z;
		case KVK_ANSI_0: case KVK_ANSI_KEYPAD_0: return NUM0;
		case KVK_ANSI_1: case KVK_ANSI_KEYPAD_1: return NUM1;
		case KVK_ANSI_2: case KVK_ANSI_KEYPAD_2: return NUM2;
		case KVK_ANSI_3: case KVK_ANSI_KEYPAD_3: return NUM3;
		case KVK_ANSI_4: case KVK_ANSI_KEYPAD_4: return NUM4;
		case KVK_ANSI_5: case KVK_ANSI_KEYPAD_5: return NUM5;
		case KVK_ANSI_6: case KVK_ANSI_KEYPAD_6: return NUM6;
		case KVK_ANSI_7: case KVK_ANSI_KEYPAD_7: return NUM7;
		case KVK_ANSI_8: case KVK_ANSI_KEYPAD_8: return NUM8;
		case KVK_ANSI_9: case KVK_ANSI_KEYPAD_9: return NUM9;
		case KVK_F1: return F1;
		case KVK_F2: return F2;
		case KVK_F3: return F3;
		case KVK_F4: return F4;
		case KVK_F5: return F5;
		case KVK_F6: return F6;
		case KVK_F7: return F7;
		case KVK_F8: return F8;
		case KVK_F9: return F9;
		case KVK_F10: return F10;
		case KVK_F11: return F11;
		case KVK_F12: return F12;
		case KVK_DOWN_ARROW: return ARROW_DOWN;
		case KVK_LEFT_ARROW: return ARROW_LEFT;
		case KVK_RIGHT_ARROW: return ARROW_RIGHT;
		case KVK_UP_ARROW: return ARROW_UP;
		case KVK_ESCAPE: return ESCAPE;
		case KVK_TAB: return TAB;
		case KVK_DELETE: return BACKSPACE;
		case KVK_RETURN: case KVK_ANSI_KEYPAD_ENTER: return ENTER;
		case KVK_SPACE: return SPACE;
		case KVK_HELP: return INSERT;
		case KVK_FORWARD_DELETE: return DELETE;
		case KVK_HOME: return HOME;
		case KVK_END: return END;
		case KVK_PAGE_UP: return PAGE_UP;
		case KVK_PAGE_DOWN: return PAGE_DOWN;
		case KVK_ANSI_SEMICOLON: return SEMICOLON;
		case KVK_ANSI_EQUAL: case KVK_ANSI_KEYPAD_EQUALS: return EQUALS;
		case KVK_ANSI_COMMA: return COMMA;
		case KVK_ANSI_MINUS: case KVK_ANSI_KEYPAD_MINUS: return MINUS;
		case KVK_ANSI_PERIOD: case KVK_ANSI_KEYPAD_DECIMAL: return PERIOD;
		case KVK_ANSI_SLASH: case KVK_ANSI_KEYPAD_DIVIDE: return SLASH;
		case KVK_ANSI_GRAVE: return BACKTICK;
		case KVK_ANSI_LEFT_BRACKET: return OPEN_BRACKET;
		case KVK_ANSI_BACKSLASH: return BACKSLASH;
		case KVK_ANSI_RIGHT_BRACKET: return CLOSE_BRACKET;
		case KVK_ANSI_QUOTE: return QUOTE;
		case KVK_ANSI_KEYPAD_PLUS: return PLUS;
		default: return NOT_FOUND~;
	}
}

<* Keys that type no character (winit's `NamedKey`s): their logical key is the physical one. *>
fn bool is_named_key(Key key)
{
	switch (key)
	{
		case ARROW_DOWN: case ARROW_LEFT: case ARROW_RIGHT: case ARROW_UP:
		case ESCAPE: case TAB: case BACKSPACE: case ENTER: case SPACE: case INSERT: case DELETE:
		case HOME: case END: case PAGE_UP: case PAGE_DOWN:
		case F1: case F2: case F3: case F4: case F5: case F6: case F7: case F8: case F9: case F10: case F11: case F12:
			return true;
		default:
			return false;
	}
}

<*
 The logical key of a key press, as winit gives it on macOS: named keys (arrows, Enter, F1, ...) by their key code,
 character keys by the character the current keyboard layout types (`charactersIgnoringModifiers`, so ⌘Z on a
 German layout, where Z sits at the US Y position, is Key.Z). Falls back to the physical key (`has_physical`
 false: none) when the character has no egui Key.
 @return? NOT_FOUND : "the key has neither"
*>
fn Key? logical_key_from_characters(String characters, bool has_physical, Key physical)
{
	if (has_physical && is_named_key(physical)) return physical;
	if (characters.len)
	{
		// One character only (dead keys give "", some layouts several).
		usz first_len = characters[0] < 0x80 ? 1 : characters[0] >> 5 == 0x6 ? 2 : characters[0] >> 4 == 0xE ? 3 : 4;
		if (first_len == characters.len && (characters[0] >= 0x20 && characters[0] != 0x7F))
		{
			if (try k = egui::key::from_name(characters)) return k;
		}
	}
	if (!has_physical) return NOT_FOUND~;
	return physical;
}

<* egui Modifiers from NSEvent modifierFlags. On a Mac `command` (and `mac_cmd`) is ⌘. *>
fn Modifiers modifiers_from_flags(ulong flags)
{
	bool cmd = (flags & NS_MODIFIER_COMMAND) != 0;
	return {
		.alt = (flags & NS_MODIFIER_OPTION) != 0,
		.ctrl = (flags & NS_MODIFIER_CONTROL) != 0,
		.shift = (flags & NS_MODIFIER_SHIFT) != 0,
		.mac_cmd = cmd,
		.command = cmd,
	};
}

<*
 egui_winit's rule: no ASCII control characters and nothing from the private use areas
 (AppKit reports function/arrow keys as U+F700..U+F8FF).
*>
fn bool is_printable_char(Char32 c)
{
	bool private_use = (c >= 0xE000 && c <= 0xF8FF) || (c >= 0xF0000 && c <= 0xFFFFD) || (c >= 0x100000 && c <= 0x10FFFD);
	return c >= 32 && c != 127 && !private_use;
}

<* Text typed while ⌘ or ctrl is held is a shortcut, not text (option still types: å, ©, ...). *>
fn bool should_emit_text(Char32 c, Modifiers m) => is_printable_char(c) && !m.ctrl && !m.mac_cmd;

<*
 The printable part of an NSEvent's `characters` (UTF-8), copied with `allocator`.
 @return? NOT_FOUND : "if nothing printable remains (or a shortcut modifier is held)"
*>
fn String? filter_text(Allocator allocator, String utf8, Modifiers m)
{
	if (m.ctrl || m.mac_cmd || !utf8.len) return NOT_FOUND~;
	char[] out = alloc::alloc_array(allocator, char, utf8.len);
	sz n = 0;
	sz i = 0;
	while (i < utf8.len)
	{
		sz size = utf8.len - i;
		Char32? c = conv::utf8_to_char32(&utf8[i], &size);
		if (catch c) break;
		if (is_printable_char(c))
		{
			out[n:size] = utf8[i:size];
			n += size;
		}
		i += size;
	}
	if (!n)
	{
		alloc::free(allocator, out.ptr);
		return NOT_FOUND~;
	}
	return (String)out[:n];
}

<* ⌘C (or ctrl+Insert, like egui_winit). *>
fn bool is_copy_command(Modifiers m, Key key) => (m.command && !m.alt && key == C) || (m.ctrl && !m.shift && key == INSERT);
<* ⌘X (or shift+Delete). *>
fn bool is_cut_command(Modifiers m, Key key) => (m.command && !m.alt && key == X) || (m.shift && !m.ctrl && key == DELETE);
<* ⌘V (or shift+Insert). *>
fn bool is_paste_command(Modifiers m, Key key) => (m.command && !m.alt && key == V) || (m.shift && !m.ctrl && key == INSERT);

<*
 The NSCursor class method for an egui cursor icon; "" for CursorIcon.NONE (hide the cursor).
 Like winit, some are private AppKit selectors (diagonal resize, help, zoom, move, busy): check
 `respondsToSelector:` and fall back to CURSOR_FALLBACK.
*>
fn ZString cursor_selector(CursorIcon icon)
{
	switch (icon)
	{
		case DEFAULT: return "arrowCursor";
		case NONE: return "";
		case POINTING_HAND: return "pointingHandCursor";
		case TEXT: return "IBeamCursor";
		case CROSSHAIR: return "crosshairCursor";
		case MOVE: return "_moveCursor";
		case GRAB: return "openHandCursor";
		case GRABBING: return "closedHandCursor";
		case NOT_ALLOWED: return "operationNotAllowedCursor";
		case WAIT: return "busyButClickableCursor";
		case RESIZE_HORIZONTAL: return "resizeLeftRightCursor";
		case RESIZE_VERTICAL: return "resizeUpDownCursor";
		case RESIZE_NE_SW: return "_windowResizeNorthEastSouthWestCursor";
		case RESIZE_NW_SE: return "_windowResizeNorthWestSouthEastCursor";
		case RESIZE_EAST: return "resizeRightCursor";
		case RESIZE_WEST: return "resizeLeftCursor";
		case RESIZE_NORTH: return "resizeUpCursor";
		case RESIZE_SOUTH: return "resizeDownCursor";
		case CONTEXT_MENU: return "contextualMenuCursor";
		case HELP: return "_helpCursor";
		case ALIAS: return "dragLinkCursor";
		case COPY: return "dragCopyCursor";
		case ZOOM_IN: return "_zoomInCursor";
		case ZOOM_OUT: return "_zoomOutCursor";
		case PROGRESS: return "busyButClickableCursor";
		case CELL: return "crosshairCursor";
		case VERTICAL_TEXT: return "IBeamCursorForVerticalLayout";
		case NO_DROP: return "operationNotAllowedCursor";
		case ALL_SCROLL: return "_moveCursor";
		case RESIZE_COLUMN: return "resizeLeftRightCursor";
		case RESIZE_ROW: return "resizeUpDownCursor";
		case RESIZE_NORTH_EAST:
		case RESIZE_SOUTH_WEST: return "_windowResizeNorthEastSouthWestCursor";
		case RESIZE_NORTH_WEST:
		case RESIZE_SOUTH_EAST: return "_windowResizeNorthWestSouthEastCursor";
	}
}

<* NSCursor selector used when a cursor has no macOS equivalent. *>
const ZString CURSOR_FALLBACK = "arrowCursor";

<* NSEvent buttonNumber -> egui button (0 left, 1 right, 2 middle, 3 back, 4 forward). *>
fn PointerButton? button_from_number(long number)
{
	switch (number)
	{
		case 0: return PRIMARY;
		case 1: return SECONDARY;
		case 2: return MIDDLE;
		case 3: return EXTRA1;
		case 4: return EXTRA2;
		default: return NOT_FOUND~;
	}
}

<*
 A scroll-wheel event from NSEvent scrollingDeltaX/Y. AppKit already reports +y for
 "scroll up / content moves down" (with natural scrolling applied), which is egui's
 convention, so the deltas pass through unchanged. Trackpads (precise deltas) are in
 points, classic mouse wheels in lines.
*>
fn Event wheel_event(double dx, double dy, bool precise, Modifiers m)
{
	return event::mouse_wheel(precise ? MouseWheelUnit.POINT : MouseWheelUnit.LINE, { (float)dx, (float)dy }, m);
}

<* AppKit view coordinates (origin bottom-left) -> egui points (origin top-left). *>
fn Pos2 flip_point(double x, double y, double view_height) => { (float)x, (float)(view_height - y) };

<* Physical pixel count for a length in points (rounded, never negative). *>
fn sz points_to_px(double points, double scale)
{
	double px = points * scale + 0.5;
	return px > 0 ? (sz)px : 0;
}

<* egui_winit's ModifiersState from NSEvent modifierFlags (command = super). *>
fn ModifiersState modifiers_state_from_flags(ulong flags)
{
	return { .shift_key = (flags & NS_MODIFIER_SHIFT) != 0, .control_key = (flags & NS_MODIFIER_CONTROL) != 0,
	         .alt_key = (flags & NS_MODIFIER_OPTION) != 0, .super_key = (flags & NS_MODIFIER_COMMAND) != 0 };
}

<* The winit mouse button of an NSEvent buttonNumber (0 left, 1 right, 2 middle, 3 back, 4 forward, others OTHER). *>
fn egui_winit::MouseButton cocoa_button_to_mouse_button(long number)
{
	switch (number)
	{
		case 0: return LEFT;
		case 1: return RIGHT;
		case 2: return MIDDLE;
		case 3: return BACK;
		case 4: return FORWARD;
		default: return OTHER;
	}
}
