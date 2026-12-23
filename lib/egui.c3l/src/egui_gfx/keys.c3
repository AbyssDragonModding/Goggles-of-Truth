<*
 Pure translation helpers of egui_gfx: std::gfx keys, mouse buttons, modifiers and cursor icons to and from egui's
 types. They touch no window, so they are tested with fake values (tests/egui_gfx_test.c3).

 std::gfx key codes (`GfxKey`) name the key at that position on a US keyboard: the printable keys are their ASCII
 character ('a'..'z', '0'..'9', '-', ...), the others have codes from 128 up (F1 = 128, ..., PAUSE = 192).
 `GfxKey.to_mapped()` gives the key of the active keyboard layout (the logical key).
*>
module egui_gfx @feat(EGUI_GFX & !WASM);
import egui, emath, egui_winit, std::gfx, std::core::string, std::core::string::conv;

<*
 std::gfx key -> egui Key (the key at that position on a US keyboard). The keypad digits map to the digits and the
 keypad operators to the matching keys, as egui_winit does.
 @return? NOT_FOUND : "for modifier and lock keys, and keys egui has no name for (menu, print screen, pause, ...)"
*>
fn Key? gfx_key_to_key(GfxKey key)
{
	if (key >= 'a' && key <= 'z') return Key::from_ordinal(Key.A.ordinal + (int)(key - 'a'));
	if (key >= '0' && key <= '9') return Key::from_ordinal(Key.NUM0.ordinal + (int)(key - '0'));
	if (key >= GfxKey.F1 && key <= GfxKey.F25) return Key::from_ordinal(Key.F1.ordinal + (int)(key - GfxKey.F1));
	if (key >= GfxKey.PAD1 && key <= GfxKey.PAD9) return Key::from_ordinal(Key.NUM1.ordinal + (int)(key - GfxKey.PAD1));
	switch (key)
	{
		case GfxKey.PAD0: return NUM0;
		case GfxKey.ESCAPE: return ESCAPE;
		case GfxKey.BACKTICK: return BACKTICK;
		case GfxKey.MINUS: return MINUS;
		case GfxKey.PAD_MINUS: return MINUS;
		case GfxKey.EQUAL: return EQUALS;
		case GfxKey.PAD_EQUAL: return EQUALS;
		case GfxKey.PAD_PLUS: return PLUS;
		case GfxKey.BACK_SPACE: return BACKSPACE;
		case GfxKey.TAB: return TAB;
		case GfxKey.SPACE: return SPACE;
		case GfxKey.PERIOD: return PERIOD;
		case GfxKey.PAD_PERIOD: return PERIOD;
		case GfxKey.COMMA: return COMMA;
		case GfxKey.SLASH: return SLASH;
		case GfxKey.PAD_SLASH: return SLASH;
		case GfxKey.BRACKET: return OPEN_BRACKET;
		case GfxKey.CLOSE_BRACKET: return CLOSE_BRACKET;
		case GfxKey.SEMICOLON: return SEMICOLON;
		case GfxKey.APOSTROPHE: return QUOTE;
		case GfxKey.BACK_SLASH: return BACKSLASH;
		case GfxKey.RETURN: return ENTER;
		case GfxKey.PAD_RETURN: return ENTER;
		case GfxKey.DELETE: return DELETE;
		case GfxKey.UP: return ARROW_UP;
		case GfxKey.DOWN: return ARROW_DOWN;
		case GfxKey.LEFT: return ARROW_LEFT;
		case GfxKey.RIGHT: return ARROW_RIGHT;
		case GfxKey.INSERT: return INSERT;
		case GfxKey.END: return END;
		case GfxKey.HOME: return HOME;
		case GfxKey.PAGE_UP: return PAGE_UP;
		case GfxKey.PAGE_DOWN: return PAGE_DOWN;
	}
	return NOT_FOUND~;
}

<*
 The key the active keyboard layout makes of a physical std::gfx key (`GfxKey.to_mapped`, only on platforms with a
 layout API; the keypad keys are never remapped), as an egui Key: the logical key of egui_winit's KeyEvent. Without a
 running std::gfx (no window) the physical key.
 @return? NOT_FOUND : "for keys egui has no name for"
*>
fn Key? gfx_logical_key(GfxKey key)
{
	// std::gfx's X11 to_mapped reads the keyboard state of its Display: only call it while std::gfx is running.
	if (!gfx_initialized()) return gfx_key_to_key(key);
	GfxKey mapped = key.to_mapped();
	return gfx_key_to_key(mapped) ?? gfx_key_to_key(key);
}

<* winit's modifier state from std::gfx's modifier bits (the lock keys are dropped). *>
fn ModifiersState modifiers_state_from_gfx(GfxKeyModifier mods)
{
	return { .shift_key = mods.shift, .control_key = mods.control, .alt_key = mods.alt, .super_key = mods.super };
}

<*
 std::gfx reports the modifiers from before a modifier key's own event on some platforms: apply the press or release of
 a modifier key itself, so egui sees e.g. shift held right after Shift goes down.
*>
fn ModifiersState modifiers_state_after_key(ModifiersState m, GfxKey key, bool pressed)
{
	switch (key)
	{
		case GfxKey.SHIFT_L: case GfxKey.SHIFT_R: m.shift_key = pressed;
		case GfxKey.CONTROL_L: case GfxKey.CONTROL_R: m.control_key = pressed;
		case GfxKey.ALT_L: case GfxKey.ALT_R: m.alt_key = pressed;
		case GfxKey.SUPER_L: case GfxKey.SUPER_R: m.super_key = pressed;
	}
	return m;
}

<* True for the shift, control, alt and super keys (they produce no egui key event, only a modifier change). *>
fn bool is_modifier_key(GfxKey key) => key >= GfxKey.SHIFT_L && key <= GfxKey.SUPER_R && key != GfxKey.CAPS_LOCK;

<* The winit mouse button of a std::gfx button (MISC1 = back, MISC2 = forward, the others OTHER). *>
fn egui_winit::MouseButton gfx_button_to_mouse_button(GfxMouseButton button)
{
	switch (button)
	{
		case LEFT: return LEFT;
		case RIGHT: return RIGHT;
		case MIDDLE: return MIDDLE;
		case MISC1: return BACK;
		case MISC2: return FORWARD;
		default: return OTHER;
	}
}

<* The number winit gives a button (`MouseButton::Other(u16)`): 0 left, 1 right, 2 middle, 3 back, 4 forward, ... *>
fn ushort gfx_button_number(GfxMouseButton button)
{
	switch (button)
	{
		case LEFT: return 0;
		case RIGHT: return 1;
		case MIDDLE: return 2;
		default: return (ushort)(button.ordinal);
	}
}

<*
 The std::gfx standard cursor for an egui cursor icon. NONE has no shape (the window hides the cursor instead); the
 icons std::gfx has no shape for get the nearest one (std::gfx: 21 shapes, egui: 35).
*>
fn GfxMouseIcon cursor_icon_to_gfx(CursorIcon icon)
{
	switch (icon)
	{
		case NONE:
		case DEFAULT: return ARROW;
		case CONTEXT_MENU: return ARROW;
		case HELP: return ARROW;
		case POINTING_HAND: return POINTING_HAND;
		case PROGRESS: return PROGRESS;
		case WAIT: return WAIT;
		case CELL: return CROSSHAIR;
		case CROSSHAIR: return CROSSHAIR;
		case TEXT: return IBEAM;
		case VERTICAL_TEXT: return IBEAM;
		case ALIAS: return ARROW;
		case COPY: return ARROW;
		case MOVE: return RESIZE_ALL;
		case NO_DROP: return NOT_ALLOWED;
		case NOT_ALLOWED: return NOT_ALLOWED;
		case GRAB: return POINTING_HAND;
		case GRABBING: return RESIZE_ALL;
		case ALL_SCROLL: return RESIZE_ALL;
		case RESIZE_HORIZONTAL: return RESIZE_EW;
		case RESIZE_NE_SW: return RESIZE_NESW;
		case RESIZE_NW_SE: return RESIZE_NWSE;
		case RESIZE_VERTICAL: return RESIZE_NS;
		case RESIZE_EAST: return RESIZE_E;
		case RESIZE_SOUTH_EAST: return RESIZE_SE;
		case RESIZE_SOUTH: return RESIZE_S;
		case RESIZE_SOUTH_WEST: return RESIZE_SW;
		case RESIZE_WEST: return RESIZE_W;
		case RESIZE_NORTH_WEST: return RESIZE_NW;
		case RESIZE_NORTH: return RESIZE_N;
		case RESIZE_NORTH_EAST: return RESIZE_NE;
		case RESIZE_COLUMN: return RESIZE_EW;
		case RESIZE_ROW: return RESIZE_NS;
		case ZOOM_IN: return CROSSHAIR;
		case ZOOM_OUT: return CROSSHAIR;
	}
}

<*
 Encode a code point (a std::gfx KEY_CHAR event) as UTF-8, allocated with `allocator`.
 @return? string::CONVERSION_FAILED : "for values that are not Unicode scalar values"
*>
fn String? char32_to_string(Allocator allocator, Char32 c)
{
	char[4] buf;
	sz n = conv::char32_to_utf8(c, &buf)!;
	return ((String)buf[:n]).copy(allocator);
}

<* A dropped path without the NUL terminator some platforms leave at its end (std::gfx's DATA_DROP node data). *>
fn String drop_path(char[] data)
{
	usz len = data.len;
	while (len > 0 && data[len - 1] == 0) len--;
	return (String)data[:len];
}
