<*
 Pure translation helpers: SDL3 keycodes, scancodes, modifiers, buttons, wheel deltas and
 cursors to/from egui's types. Kept free of SDL calls so they can be unit tested without a display.
*>
module egui_sdl3 @feat(EGUI_SDL3);
import egui, emath, sdl3, egui_winit;

<*
 SDL keycode (layout dependent, like egui_winit's logical key) -> egui Key.
 @return? NOT_FOUND : "for modifier keys and keys egui has no name for"
*>
fn Key? sdl_keycode_to_key(SdlKeycode code)
{
	uint k = (uint)code;
	if (k >= (uint)SdlKeycode.KEY_A && k <= (uint)SdlKeycode.KEY_Z) return Key::from_ordinal(Key.A.ordinal + (k - (uint)SdlKeycode.KEY_A));
	if (k >= (uint)SdlKeycode.KEY_0 && k <= (uint)SdlKeycode.KEY_9) return Key::from_ordinal(Key.NUM0.ordinal + (k - (uint)SdlKeycode.KEY_0));
	if (k >= (uint)SdlKeycode.KEY_KP_1 && k <= (uint)SdlKeycode.KEY_KP_9) return Key::from_ordinal(Key.NUM1.ordinal + (k - (uint)SdlKeycode.KEY_KP_1));
	if (k >= (uint)SdlKeycode.KEY_F1 && k <= (uint)SdlKeycode.KEY_F12) return Key::from_ordinal(Key.F1.ordinal + (k - (uint)SdlKeycode.KEY_F1));
	switch (code)
	{
		case KEY_KP_0: return NUM0;
		case KEY_SPACE: return SPACE;
		case KEY_APOSTROPHE: return QUOTE;
		case KEY_COMMA: return COMMA;
		case KEY_KP_COMMA: return COMMA;
		case KEY_MINUS: return MINUS;
		case KEY_KP_MINUS: return MINUS;
		case KEY_PERIOD: return PERIOD;
		case KEY_KP_PERIOD: return PERIOD;
		case KEY_SLASH: return SLASH;
		case KEY_KP_DIVIDE: return SLASH;
		case KEY_SEMICOLON: return SEMICOLON;
		case KEY_COLON: return COLON;
		case KEY_EQUALS: return EQUALS;
		case KEY_KP_EQUALS: return EQUALS;
		case KEY_PLUS: return PLUS;
		case KEY_KP_PLUS: return PLUS;
		case KEY_LEFTBRACKET: return OPEN_BRACKET;
		case KEY_RIGHTBRACKET: return CLOSE_BRACKET;
		case KEY_BACKSLASH: return BACKSLASH;
		case KEY_PIPE: return PIPE;
		case KEY_QUESTION: return QUESTIONMARK;
		case KEY_GRAVE: return BACKTICK;
		case KEY_ESCAPE: return ESCAPE;
		case KEY_RETURN: return ENTER;
		case KEY_RETURN2: return ENTER;
		case KEY_KP_ENTER: return ENTER;
		case KEY_TAB: return TAB;
		case KEY_BACKSPACE: return BACKSPACE;
		case KEY_INSERT: return INSERT;
		case KEY_DELETE: return DELETE;
		case KEY_RIGHT: return ARROW_RIGHT;
		case KEY_LEFT: return ARROW_LEFT;
		case KEY_DOWN: return ARROW_DOWN;
		case KEY_UP: return ARROW_UP;
		case KEY_PAGEUP: return PAGE_UP;
		case KEY_PAGEDOWN: return PAGE_DOWN;
		case KEY_HOME: return HOME;
		case KEY_END: return END;
		case KEY_COPY: return COPY;
		case KEY_CUT: return CUT;
		case KEY_PASTE: return PASTE;
		default: break;
	}
	return NOT_FOUND~;
}

<*
 SDL scancode (physical US-layout position) -> egui Key, for letters and digits only. Used when
 the keycode has no egui name (e.g. Cyrillic layouts), so ctrl+C etc. still work (egui_winit
 falls back to the physical key the same way).
 @return? NOT_FOUND : "for other scancodes"
*>
fn Key? sdl_scancode_to_key(SdlScancode code)
{
	CInt s = (CInt)code;
	if (s >= (CInt)SdlScancode.A && s <= (CInt)SdlScancode.Z) return Key::from_ordinal(Key.A.ordinal + (s - (CInt)SdlScancode.A));
	if (s >= (CInt)SdlScancode.CODE_1 && s < (CInt)SdlScancode.CODE_1 + 9) return Key::from_ordinal(Key.NUM1.ordinal + (s - (CInt)SdlScancode.CODE_1));
	if (s == (CInt)SdlScancode.CODE_1 + 9) return NUM0;
	return NOT_FOUND~;
}

<*
 The egui Key of a key event: by keycode, else (letters/digits) by scancode.
 @return? NOT_FOUND
*>
fn Key? sdl_key_to_key(SdlKeycode keycode, SdlScancode scancode)
{
	if (try k = sdl_keycode_to_key(keycode)) return k;
	return sdl_scancode_to_key(scancode);
}

<* egui Modifiers from SDL's key modifier bits. `command` is ctrl, or GUI (cmd) on macOS. *>
fn Modifiers modifiers_from_sdl(SdlKeymod mods)
{
	uint m = (uint)mods;
	bool ctrl = (m & (uint)SdlKeymod.KMOD_CTRL) != 0;
	bool gui = (m & (uint)SdlKeymod.KMOD_GUI) != 0;
	Modifiers r = { .alt = (m & (uint)SdlKeymod.KMOD_ALT) != 0, .ctrl = ctrl, .shift = (m & (uint)SdlKeymod.KMOD_SHIFT) != 0 };
	$if env::DARWIN:
		r.mac_cmd = gui;
		r.command = gui;
	$else
		r.command = ctrl;
	$endif
	return r;
}

<*
 Apply the press/release of a modifier key itself, so egui sees e.g. shift held in the very
 event that pressed Shift (whatever the platform reported in `mod`).
*>
fn Modifiers modifiers_after_key(Modifiers m, SdlKeycode key, bool pressed)
{
	switch (key)
	{
		case KEY_LSHIFT: case KEY_RSHIFT:
			m.shift = pressed;
		case KEY_LCTRL: case KEY_RCTRL:
			m.ctrl = pressed;
			$if !env::DARWIN:
				m.command = pressed;
			$endif
		case KEY_LALT: case KEY_RALT:
			m.alt = pressed;
		case KEY_LGUI: case KEY_RGUI:
			$if env::DARWIN:
				m.mac_cmd = pressed;
				m.command = pressed;
			$endif
		default: break;
	}
	return m;
}

<*
 SDL mouse button index (1 left, 2 middle, 3 right, 4 X1, 5 X2) -> egui button.
 @return? NOT_FOUND : "for other buttons"
*>
fn PointerButton? sdl_button_to_pointer(char button)
{
	switch (button)
	{
		case 1: return PRIMARY;
		case 2: return MIDDLE;
		case 3: return SECONDARY;
		case 4: return EXTRA1;
		case 5: return EXTRA2;
	}
	return NOT_FOUND~;
}

<*
 egui's wheel delta (in lines) from an SDL wheel event. SDL: +y = away from the user (= egui's +y),
 +x = scroll right, which egui (like winit) expresses as content moving left: -x. `flipped`
 (natural scrolling reported as SDL_MOUSEWHEEL_FLIPPED) undoes SDL's inversion.
*>
fn Vec2 wheel_delta(float x, float y, bool flipped)
{
	Vec2 d = { -x, y };
	return flipped ? -d : d;
}

<* The SDL system cursor for an egui cursor icon (NONE is handled by hiding the cursor). *>
fn SdlSystemCursor cursor_icon_to_system(CursorIcon icon)
{
	switch (icon)
	{
		case NONE: return DEFAULT;
		case DEFAULT: return DEFAULT;
		case WAIT: return WAIT;
		case POINTING_HAND: return POINTER;
		case GRAB: return POINTER;
		case GRABBING: return MOVE;
		case TEXT: return TEXT;
		case CROSSHAIR: return CROSSHAIR;
		case MOVE: return MOVE;
		case NOT_ALLOWED: return NOT_ALLOWED;
		case RESIZE_HORIZONTAL: return EW_RESIZE;
		case RESIZE_EAST: return E_RESIZE;
		case RESIZE_WEST: return W_RESIZE;
		case RESIZE_VERTICAL: return NS_RESIZE;
		case RESIZE_NORTH: return N_RESIZE;
		case RESIZE_SOUTH: return S_RESIZE;
		case RESIZE_NE_SW: return NESW_RESIZE;
		case RESIZE_NW_SE: return NWSE_RESIZE;
		case CONTEXT_MENU:
		case HELP:
		case ALIAS:
		case COPY:
		case ZOOM_IN:
		case ZOOM_OUT: return DEFAULT;
		case PROGRESS: return WAIT;
		case CELL: return CROSSHAIR;
		case VERTICAL_TEXT: return TEXT;
		case NO_DROP: return NOT_ALLOWED;
		case ALL_SCROLL: return MOVE;
		case RESIZE_COLUMN: return EW_RESIZE;
		case RESIZE_ROW: return NS_RESIZE;
		case RESIZE_NORTH_EAST:
		case RESIZE_SOUTH_WEST: return NESW_RESIZE;
		case RESIZE_NORTH_WEST:
		case RESIZE_SOUTH_EAST: return NWSE_RESIZE;
	}
}

<*
 Typed text is forwarded unless it is empty, starts with a control character, or ctrl (without
 alt, i.e. not AltGr) is held - egui_winit's rule.
*>
fn bool should_emit_text(String text, Modifiers m)
{
	if (!text.len || (m.ctrl && !m.alt)) return false;
	char c = text[0];
	return c >= 32 && c != 127;
}

<* ctrl/cmd+C or ctrl+Insert. *>
fn bool is_copy_command(Modifiers m, Key key) => (m.command && !m.alt && key == C) || (m.ctrl && !m.shift && key == INSERT) || key == COPY;
<* ctrl/cmd+X or shift+Delete. *>
fn bool is_cut_command(Modifiers m, Key key) => (m.command && !m.alt && key == X) || (m.shift && !m.ctrl && key == DELETE) || key == CUT;
<* ctrl/cmd+V or shift+Insert. *>
fn bool is_paste_command(Modifiers m, Key key) => (m.command && !m.alt && key == V) || (m.shift && !m.ctrl && key == INSERT) || key == PASTE;

<*
 Convert a position in SDL window coordinates to egui points. `pixel_density` is pixels per
 window coordinate (SDL_GetWindowPixelDensity: 2 on a Retina Mac, 1 elsewhere).
*>
fn Pos2 window_to_points(float x, float y, float pixel_density, float pixels_per_point)
{
	float s = pixel_density / pixels_per_point;
	return { x * s, y * s };
}

<* egui_winit's ModifiersState from SDL's key modifier bits (GUI = the super / cmd key). *>
fn ModifiersState modifiers_state_from_sdl(SdlKeymod mods)
{
	uint m = (uint)mods;
	return { .shift_key = (m & (uint)SdlKeymod.KMOD_SHIFT) != 0, .control_key = (m & (uint)SdlKeymod.KMOD_CTRL) != 0,
	         .alt_key = (m & (uint)SdlKeymod.KMOD_ALT) != 0, .super_key = (m & (uint)SdlKeymod.KMOD_GUI) != 0 };
}

<* Apply the press/release of a modifier key itself to a ModifiersState (see `modifiers_after_key`). *>
fn ModifiersState modifiers_state_after_key(ModifiersState m, SdlKeycode key, bool pressed)
{
	switch (key)
	{
		case KEY_LSHIFT: case KEY_RSHIFT: m.shift_key = pressed;
		case KEY_LCTRL: case KEY_RCTRL: m.control_key = pressed;
		case KEY_LALT: case KEY_RALT: m.alt_key = pressed;
		case KEY_LGUI: case KEY_RGUI: m.super_key = pressed;
		default: break;
	}
	return m;
}

<* The winit mouse button of an SDL button index (1 left, 2 middle, 3 right, 4 X1 = back, 5 X2 = forward, others OTHER). *>
fn egui_winit::MouseButton sdl_button_to_mouse_button(char button)
{
	switch (button)
	{
		case 1: return LEFT;
		case 2: return MIDDLE;
		case 3: return RIGHT;
		case 4: return BACK;
		case 5: return FORWARD;
		default: return OTHER;
	}
}
