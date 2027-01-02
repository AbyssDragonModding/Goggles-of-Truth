<*
 Pure translation helpers: GLFW keys, buttons, modifiers and cursors to/from egui's types.
 GLFW key codes name the key at that position on a US keyboard.
*>
module egui_glfw @feat(EGUI_GLFW & !WASM);
import egui, emath, egui_winit, glfw, std::core::string, std::core::string::conv;

<*
 GLFW key code -> egui Key.
 @return? NOT_FOUND : "for modifier keys and keys egui has no name for"
*>
fn Key? glfw_key_to_key(CInt key)
{
	if (key >= glfw::KEY_A && key <= glfw::KEY_Z) return Key::from_ordinal(Key.A.ordinal + (key - glfw::KEY_A));
	if (key >= glfw::KEY_0 && key <= glfw::KEY_9) return Key::from_ordinal(Key.NUM0.ordinal + (key - glfw::KEY_0));
	if (key >= glfw::KEY_KP_0 && key <= glfw::KEY_KP_9) return Key::from_ordinal(Key.NUM0.ordinal + (key - glfw::KEY_KP_0));
	if (key >= glfw::KEY_F1 && key <= glfw::KEY_F12) return Key::from_ordinal(Key.F1.ordinal + (key - glfw::KEY_F1));
	switch (key)
	{
		case glfw::KEY_SPACE: return SPACE;
		case glfw::KEY_APOSTROPHE: return QUOTE;
		case glfw::KEY_COMMA: return COMMA;
		case glfw::KEY_MINUS: return MINUS;
		case glfw::KEY_KP_SUBTRACT: return MINUS;
		case glfw::KEY_PERIOD: return PERIOD;
		case glfw::KEY_KP_DECIMAL: return PERIOD;
		case glfw::KEY_SLASH: return SLASH;
		case glfw::KEY_KP_DIVIDE: return SLASH;
		case glfw::KEY_SEMICOLON: return SEMICOLON;
		case glfw::KEY_EQUAL: return EQUALS;
		case glfw::KEY_KP_EQUAL: return EQUALS;
		case glfw::KEY_KP_ADD: return PLUS;
		case glfw::KEY_LEFT_BRACKET: return OPEN_BRACKET;
		case glfw::KEY_RIGHT_BRACKET: return CLOSE_BRACKET;
		case glfw::KEY_BACKSLASH: return BACKSLASH;
		case glfw::KEY_GRAVE_ACCENT: return BACKTICK;
		case glfw::KEY_ESCAPE: return ESCAPE;
		case glfw::KEY_ENTER: return ENTER;
		case glfw::KEY_KP_ENTER: return ENTER;
		case glfw::KEY_TAB: return TAB;
		case glfw::KEY_BACKSPACE: return BACKSPACE;
		case glfw::KEY_INSERT: return INSERT;
		case glfw::KEY_DELETE: return DELETE;
		case glfw::KEY_RIGHT: return ARROW_RIGHT;
		case glfw::KEY_LEFT: return ARROW_LEFT;
		case glfw::KEY_DOWN: return ARROW_DOWN;
		case glfw::KEY_UP: return ARROW_UP;
		case glfw::KEY_PAGE_UP: return PAGE_UP;
		case glfw::KEY_PAGE_DOWN: return PAGE_DOWN;
		case glfw::KEY_HOME: return HOME;
		case glfw::KEY_END: return END;
	}
	return NOT_FOUND~;
}

<* egui Modifiers from GLFW mod bits. `command` is ctrl, or super (cmd) on macOS. *>
fn Modifiers modifiers_from_glfw(CInt mods)
{
	bool ctrl = (mods & glfw::MOD_CONTROL) != 0;
	bool super = (mods & glfw::MOD_SUPER) != 0;
	Modifiers m = { .alt = (mods & glfw::MOD_ALT) != 0, .ctrl = ctrl, .shift = (mods & glfw::MOD_SHIFT) != 0 };
	$if env::DARWIN:
		m.mac_cmd = super;
		m.command = super;
	$else
		m.command = ctrl;
	$endif
	return m;
}

<*
 Some platforms report the modifier state from before a modifier key event. Apply the
 press/release of a modifier key itself so egui sees e.g. shift held right after Shift goes down.
*>
fn Modifiers modifiers_after_key(Modifiers m, CInt key, bool pressed)
{
	switch (key)
	{
		case glfw::KEY_LEFT_SHIFT: case glfw::KEY_RIGHT_SHIFT:
			m.shift = pressed;
		case glfw::KEY_LEFT_CONTROL: case glfw::KEY_RIGHT_CONTROL:
			m.ctrl = pressed;
			$if !env::DARWIN:
				m.command = pressed;
			$endif
		case glfw::KEY_LEFT_ALT: case glfw::KEY_RIGHT_ALT:
			m.alt = pressed;
		case glfw::KEY_LEFT_SUPER: case glfw::KEY_RIGHT_SUPER:
			$if env::DARWIN:
				m.mac_cmd = pressed;
				m.command = pressed;
			$endif
	}
	return m;
}

<*
 GLFW mouse button -> egui button (0 left, 1 right, 2 middle, 3 back, 4 forward).
 @return? NOT_FOUND : "for other buttons"
*>
fn PointerButton? glfw_button_to_pointer(CInt button)
{
	switch (button)
	{
		case glfw::MOUSE_BUTTON_LEFT: return PRIMARY;
		case glfw::MOUSE_BUTTON_RIGHT: return SECONDARY;
		case glfw::MOUSE_BUTTON_MIDDLE: return MIDDLE;
		case glfw::MOUSE_BUTTON_4: return EXTRA1;
		case glfw::MOUSE_BUTTON_5: return EXTRA2;
	}
	return NOT_FOUND~;
}

<*
 The GLFW standard cursor shape for an egui cursor icon (0 for NONE: hide the cursor).
 Shapes added in GLFW 3.4 (diagonal resize, move, not-allowed) fall back to the arrow on 3.3.
*>
fn CInt cursor_icon_to_shape(CursorIcon icon)
{
	switch (icon)
	{
		case NONE: return 0;
		case DEFAULT: return glfw::ARROW_CURSOR;
		case WAIT: return glfw::ARROW_CURSOR;
		case POINTING_HAND: return glfw::POINTING_HAND_CURSOR;
		case GRAB: return glfw::POINTING_HAND_CURSOR;
		case GRABBING: return glfw::RESIZE_ALL_CURSOR;
		case TEXT: return glfw::IBEAM_CURSOR;
		case CROSSHAIR: return glfw::CROSSHAIR_CURSOR;
		case MOVE: return glfw::RESIZE_ALL_CURSOR;
		case NOT_ALLOWED: return glfw::NOT_ALLOWED_CURSOR;
		case RESIZE_HORIZONTAL: return glfw::RESIZE_EW_CURSOR;
		case RESIZE_EAST: return glfw::RESIZE_EW_CURSOR;
		case RESIZE_WEST: return glfw::RESIZE_EW_CURSOR;
		case RESIZE_VERTICAL: return glfw::RESIZE_NS_CURSOR;
		case RESIZE_NORTH: return glfw::RESIZE_NS_CURSOR;
		case RESIZE_SOUTH: return glfw::RESIZE_NS_CURSOR;
		case RESIZE_NE_SW: return glfw::RESIZE_NESW_CURSOR;
		case RESIZE_NW_SE: return glfw::RESIZE_NWSE_CURSOR;
		case CONTEXT_MENU:
		case HELP:
		case ALIAS:
		case COPY:
		case ZOOM_IN:
		case ZOOM_OUT:
		case PROGRESS: return glfw::ARROW_CURSOR;
		case CELL: return glfw::CROSSHAIR_CURSOR;
		case VERTICAL_TEXT: return glfw::IBEAM_CURSOR;
		case NO_DROP: return glfw::NOT_ALLOWED_CURSOR;
		case ALL_SCROLL: return glfw::RESIZE_ALL_CURSOR;
		case RESIZE_COLUMN: return glfw::RESIZE_EW_CURSOR;
		case RESIZE_ROW: return glfw::RESIZE_NS_CURSOR;
		case RESIZE_NORTH_EAST:
		case RESIZE_SOUTH_WEST: return glfw::RESIZE_NESW_CURSOR;
		case RESIZE_NORTH_WEST:
		case RESIZE_SOUTH_EAST: return glfw::RESIZE_NWSE_CURSOR;
	}
}

<* egui_winit's rule: no ASCII control characters and nothing from the private use areas. *>
fn bool is_printable_char(Char32 c)
{
	bool private_use = (c >= 0xE000 && c <= 0xF8FF) || (c >= 0xF0000 && c <= 0xFFFFD) || (c >= 0x100000 && c <= 0x10FFFD);
	return c >= 32 && c != 127 && (c < 0x80 || c > 0x9F) && !private_use;
}

<* Text input is ignored while ctrl (without alt, i.e. not AltGr) is held, like egui_winit. *>
fn bool should_emit_text(Char32 c, Modifiers m) => is_printable_char(c) && !(m.ctrl && !m.alt);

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

<* ctrl/cmd+C or ctrl+Insert. *>
fn bool is_copy_command(Modifiers m, Key key) => (m.command && !m.alt && key == C) || (m.ctrl && !m.shift && key == INSERT);
<* ctrl/cmd+X or shift+Delete. *>
fn bool is_cut_command(Modifiers m, Key key) => (m.command && !m.alt && key == X) || (m.shift && !m.ctrl && key == DELETE);
<* ctrl/cmd+V or shift+Insert. *>
fn bool is_paste_command(Modifiers m, Key key) => (m.command && !m.alt && key == V) || (m.shift && !m.ctrl && key == INSERT);

<*
 Convert a cursor position in GLFW screen coordinates to egui points. `fb_per_screen` is the
 framebuffer size divided by the window size (2 on a Retina Mac, 1 elsewhere).
*>
fn Pos2 screen_to_points(double x, double y, float fb_per_screen, float pixels_per_point)
{
	float s = fb_per_screen / pixels_per_point;
	return { (float)x * s, (float)y * s };
}

<* winit's modifier state from GLFW mod bits (`modifiers_from_glfw`'s raw form). *>
fn ModifiersState modifiers_state_from_glfw(CInt mods)
{
	return {
		.shift_key = (mods & glfw::MOD_SHIFT) != 0,
		.control_key = (mods & glfw::MOD_CONTROL) != 0,
		.alt_key = (mods & glfw::MOD_ALT) != 0,
		.super_key = (mods & glfw::MOD_SUPER) != 0,
	};
}

<* Apply a modifier key's own press/release (see `modifiers_after_key`). *>
fn ModifiersState modifiers_state_after_key(ModifiersState m, CInt key, bool pressed)
{
	switch (key)
	{
		case glfw::KEY_LEFT_SHIFT: case glfw::KEY_RIGHT_SHIFT: m.shift_key = pressed;
		case glfw::KEY_LEFT_CONTROL: case glfw::KEY_RIGHT_CONTROL: m.control_key = pressed;
		case glfw::KEY_LEFT_ALT: case glfw::KEY_RIGHT_ALT: m.alt_key = pressed;
		case glfw::KEY_LEFT_SUPER: case glfw::KEY_RIGHT_SUPER: m.super_key = pressed;
	}
	return m;
}

<* The winit mouse button of a GLFW button (0 left, 1 right, 2 middle, 3 back, 4 forward, others OTHER). *>
fn egui_winit::MouseButton glfw_button_to_mouse_button(CInt button)
{
	switch (button)
	{
		case glfw::MOUSE_BUTTON_LEFT: return LEFT;
		case glfw::MOUSE_BUTTON_RIGHT: return RIGHT;
		case glfw::MOUSE_BUTTON_MIDDLE: return MIDDLE;
		case glfw::MOUSE_BUTTON_4: return BACK;
		case glfw::MOUSE_BUTTON_5: return FORWARD;
		default: return OTHER;
	}
}

<*
 The key a layout produces for a GLFW key (glfwGetKeyName: the printable keys follow the keyboard layout), falling
 back to the key at that position on a US keyboard.
 @return? NOT_FOUND : "for keys egui does not know"
*>
fn Key? glfw_logical_key(CInt key, CInt scancode)
{
	ZString name = glfw::getKeyName(key, scancode);
	if (name && name.len() == 1)
	{
		char c = name[0];
		if (c >= 'a' && c <= 'z') return Key::from_ordinal(Key.A.ordinal + (c - 'a'));
		if (c >= '0' && c <= '9') return Key::from_ordinal(Key.NUM0.ordinal + (c - '0'));
	}
	return glfw_key_to_key(key);
}
