<*
 egui_web input: turns browser (DOM) events into egui events, like the event handling of
 Rust's `eframe::web` (events.rs / input.rs).

 This part is portable (no JavaScript calls) so it can be unit tested on any target. The
 wasm glue in web.c3 forwards the DOM events from web/egui.js to a `State`.

 Units: egui points are CSS pixels and `pixels_per_point` is `window.devicePixelRatio`.
*>
module egui_web;
import egui, emath, std::core::string, std::collections::list, std::math @norecurse;

<* Modifier bit for `altKey` (the modifier bits are sent by egui.js, see State.set_modifiers). *>
const uint MOD_ALT = 1;
<* Modifier bit for `ctrlKey`. *>
const uint MOD_CTRL = 2;
<* Modifier bit for `shiftKey`. *>
const uint MOD_SHIFT = 4;
<* Modifier bit for `metaKey` (cmd on Mac, the Windows key elsewhere). *>
const uint MOD_META = 8;

<* `WheelEvent.deltaMode`: the delta is in pixels. *>
const int DOM_DELTA_PIXEL = 0;
<* `WheelEvent.deltaMode`: the delta is in lines. *>
const int DOM_DELTA_LINE = 1;
<* `WheelEvent.deltaMode`: the delta is in pages. *>
const int DOM_DELTA_PAGE = 2;

<*
 Collects the browser's input between two frames (egui-winit's / eframe web's `State`).
 The queued events, their texts and the scratch buffer for strings from JavaScript are allocated with `allocator`
 (given to `init`).
*>
struct State
{
	Allocator allocator;
	RawInput input;           // pending events (allocated with `allocator`)
	<* JavaScript writes the strings of an `egui_on_*` call here (egui_web::egui_scratch); allocated with `allocator`. *>
	List{char} scratch;
	Vec2 screen_size;         // canvas size in CSS pixels (= points)
	float pixels_per_point;   // devicePixelRatio
	uint[<2>] size_px;        // canvas size in physical pixels (canvas.width/height)
	bool focused;
	Modifiers modifiers;
	Pos2 pointer_pos;
	CursorIcon cursor_icon;   // last cursor sent to the browser
	bool cursor_set;          // false until the first cursor was sent
	bool wants_text;          // last state sent to the text agent
	<* Decides whether the browser's default action of an input event is prevented (eframe's WebOptions.should_prevent_default); null: egui's own rule. *>
	EventPredicate should_prevent_default;
	<* Passed to `should_prevent_default`. *>
	void* should_prevent_default_user;
	<* Decides whether an input event stops propagating to the page (eframe's WebOptions.should_stop_propagation); null: always. *>
	EventPredicate should_stop_propagation;
	<* Passed to `should_stop_propagation`. *>
	void* should_stop_propagation_user;
}

<* Decides something about one egui input event (eframe's `Fn(&egui::Event) -> bool`). *>
alias EventPredicate = fn bool(Event* event, void* user);

<*
 Handle a keydown / keyup like `on_key` and return what the browser should do with it: bit 0 = preventDefault,
 bit 1 = stopPropagation, decided by `should_prevent_default` / `should_stop_propagation` when set.
*>
fn int State.on_key_flags(&self, String key, String code, bool pressed, bool repeat)
{
	sz first = self.input.events.len();
	bool prevent = self.on_key(key, code, pressed, repeat);
	bool stop = true;
	sz last = self.input.events.len();
	if (last > first)
	{
		Event* ev = &self.input.events[first];
		if (self.should_prevent_default) prevent = self.should_prevent_default(ev, self.should_prevent_default_user);
		if (self.should_stop_propagation) stop = self.should_stop_propagation(ev, self.should_stop_propagation_user);
	}
	return (prevent ? 1 : 0) | (stop ? 2 : 0);
}

<*
 Start collecting input. `max_texture_side` is the GPU limit given to egui (0 = unknown). The state's memory comes from
 `allocator`. Free with `free`.
*>
fn void State.init(&self, sz max_texture_side = 0, Allocator allocator = mem)
{
	*self = { .allocator = allocator, .pixels_per_point = 1.0f, .focused = true, .screen_size = { 800, 600 }, .size_px = { 800, 600 } };
	self.input.init(allocator);
	self.input.max_texture_side = max_texture_side;
	self.scratch.init(allocator, 0);
}

<* Free all pending events and the scratch buffer. *>
fn void State.free(&self)
{
	if (!self.allocator) return;   // never initialized
	self.input.free(self.allocator);
	self.scratch.free();
}

<* Queue an event for the next `take_egui_input` (its text must be allocated with the state's `allocator`). *>
fn void State.push_event(&self, Event event) => self.input.events.push(event);

<*
 A buffer of at least `len` bytes for the strings of the next `egui_on_*` call (see egui_web::egui_scratch); valid
 until the next call.
*>
fn char* State.scratch_buffer(&self, sz len)
{
	while (self.scratch.len() < len) self.scratch.push(0);
	return self.scratch.entries;
}

<* scratch[offset:len] as a String (empty if out of range). *>
fn String State.scratch_str(&self, sz offset, sz len)
{
	if (len == 0 || offset + len > self.scratch.len()) return "";
	return (String)self.scratch.entries[offset:len];
}

<*
 Everything egui needs for the next frame. Ownership of the events moves to the caller:
 free with `raw.free(self.allocator)` after the frame.
 @param time : "seconds since the page loaded"
*>
fn RawInput State.take_egui_input(&self, double time)
{
	RawInput raw = self.input;
	raw.pixels_per_point = self.pixels_per_point;
	raw.screen_rect = rect::from_min_size({ 0, 0 }, self.screen_size);
	raw.time = time;
	raw.modifiers = self.modifiers;
	raw.focused = self.focused;
	self.input.events = {};
	self.input.events.init(self.allocator);
	return raw;
}

<*
 The canvas changed size (CSS pixels) or the page zoom / monitor changed `devicePixelRatio`.
 The physical size is round(css * dpr), at least 1: egui.js sizes canvas.width/height the same way.
*>
fn void State.on_resize(&self, float css_width, float css_height, float device_pixel_ratio)
{
	self.screen_size = { math::max(css_width, 1.0f), math::max(css_height, 1.0f) };
	self.pixels_per_point = device_pixel_ratio > 0 ? device_pixel_ratio : 1.0f;
	Vec2 css_size = { css_width, css_height };
	self.size_px = (uint[<2>])math::max(math::round(css_size * self.pixels_per_point), (Vec2){ 1, 1 });
}

<* Set the modifier state from the `MOD_*` bits of the last DOM event. *>
fn void State.set_modifiers(&self, uint bits) => self.modifiers = modifiers_from_bits(bits);

<*
 egui Modifiers from DOM modifier bits. Like eframe web, `command` is ctrl or meta (cmd on Mac),
 and `mac_cmd` is the meta key.
*>
fn Modifiers modifiers_from_bits(uint bits)
{
	bool ctrl = (bits & MOD_CTRL) != 0;
	bool meta = (bits & MOD_META) != 0;
	return {
		.alt = (bits & MOD_ALT) != 0,
		.ctrl = ctrl,
		.shift = (bits & MOD_SHIFT) != 0,
		.mac_cmd = meta,
		.command = ctrl || meta,
	};
}

<* `pointermove` (mouse, pen or touch) at CSS pixel position (x, y) relative to the canvas. *>
fn void State.on_pointer_move(&self, float x, float y)
{
	self.pointer_pos = { x, y };
	self.push_event(event::pointer_moved(self.pointer_pos));
}

<*
 `pointerdown` / `pointerup`. `dom_button` is `PointerEvent.button`
 (0 primary, 1 middle, 2 secondary, 3 back, 4 forward).
*>
fn void State.on_pointer_button(&self, float x, float y, int dom_button, bool pressed)
{
	PointerButton? button = button_from_dom(dom_button);
	if (catch button) return;
	self.pointer_pos = { x, y };
	self.push_event(event::pointer_moved(self.pointer_pos));
	self.push_event(event::pointer_button(self.pointer_pos, button, pressed, self.modifiers));
}

<* The pointer left the canvas, or a touch ended (touch has no hover, like eframe web). *>
fn void State.on_pointer_leave(&self) => self.push_event({ .kind = POINTER_GONE });

<* egui's PointerButton from DOM `MouseEvent.button`. *>
fn PointerButton? button_from_dom(int dom_button)
{
	switch (dom_button)
	{
		case 0: return PRIMARY;
		case 1: return MIDDLE;
		case 2: return SECONDARY;
		case 3: return EXTRA1;
		case 4: return EXTRA2;
		default: return NOT_FOUND~;
	}
}

<*
 `wheel` event. Like eframe web, ctrl + wheel (also what browsers send for a trackpad pinch)
 zooms, everything else scrolls.
*>
fn void State.on_wheel(&self, int delta_mode, float dx, float dy)
{
	MouseWheelUnit unit;
	switch (delta_mode)
	{
		case DOM_DELTA_LINE: unit = LINE;
		case DOM_DELTA_PAGE: unit = PAGE;
		default: unit = POINT;
	}
	if (self.modifiers.ctrl && !self.modifiers.mac_cmd)
	{
		float scroll = unit == POINT ? -dy : -dy * 8.0f;
		self.push_event({ .kind = ZOOM, .zoom = math::exp(scroll / 200.0f) });
		return;
	}
	self.push_event(event::mouse_wheel(unit, { -dx, -dy }, self.modifiers));
}

<*
 `keydown` / `keyup`. `key` is `KeyboardEvent.key`, `code` is `KeyboardEvent.code`.
 Pushes the key event and, for printable keys without ctrl/cmd, a text event.
 Returns true if the browser's default action should be prevented (everything but
 copy/cut/paste shortcuts, which must reach the browser to fire `copy`/`cut`/`paste`, and a
 few browser shortcuts like F5 or F12).
*>
fn bool State.on_key(&self, String key, String code, bool pressed, bool repeat)
{
	Key? k = translate_key(key);
	if (catch k) k = translate_code(code);
	if (try k) self.push_event(event::key(k, pressed, repeat, self.modifiers));
	if (pressed && !self.modifiers.ctrl && !self.modifiers.mac_cmd && is_printable_key(key))
	{
		self.push_event(event::text(key.copy(self.allocator)));
	}
	return should_prevent_default(key, self.modifiers);
}

<* True if `key` (KeyboardEvent.key) is a single printable character rather than a key name. *>
fn bool is_printable_key(String key)
{
	if (key.len == 0) return false;
	usz chars = 0;
	foreach (c : key) if ((c & 0xC0) != 0x80) chars++;
	if (chars != 1) return false;
	char c = key[0];
	return c >= 0x20 && c != 0x7F;
}

<* Whether egui handles this key and the browser should not (see State.on_key). *>
fn bool should_prevent_default(String key, Modifiers mods)
{
	if (mods.command && !mods.alt)
	{
		switch (key)
		{
			case "c": case "C": case "x": case "X": case "v": case "V": return false;
			case "r": case "R": return false;    // reload
		}
		if (mods.shift && (key == "i" || key == "I")) return false;   // dev tools
	}
	switch (key)
	{
		case "F5": case "F11": case "F12": return false;
	}
	return true;
}

<*
 Text from the text agent (the hidden `<input>` of egui.js): IME / composition results, virtual
 keyboards and text inserted without key events. Control characters are dropped (copied).
*>
fn void State.on_text(&self, String text)
{
	if (!text.len) return;
	foreach (c : text) if (c < 0x20 || c == 0x7F) return;
	self.push_event(event::text(text.copy(self.allocator)));
}

<* The canvas got (`true`) or lost keyboard focus. *>
fn void State.on_focus(&self, bool focused)
{
	self.focused = focused;
	self.push_event({ .kind = WINDOW_FOCUSED, .focused = focused });
	if (!focused) self.modifiers = {};
}

<* The browser fired `copy` (ctrl/cmd+C or a menu): egui puts the selection in PlatformOutput. *>
fn void State.on_copy(&self) => self.push_event({ .kind = COPY });
<* The browser fired `cut`. *>
fn void State.on_cut(&self) => self.push_event({ .kind = CUT });
<* The browser fired `paste` with this text (copied). *>
fn void State.on_paste(&self, String text)
{
	if (text.len) self.push_event(event::paste(text.copy(self.allocator)));
}

<*
 egui Key from `KeyboardEvent.key` (eframe web's `translate_key`).
 @return? NOT_FOUND
*>
fn Key? translate_key(String key)
{
	if (key.len == 1)
	{
		char c = key[0];
		if (c >= 'a' && c <= 'z') return Key::from_ordinal(Key.A.ordinal + (c - 'a'));
		if (c >= 'A' && c <= 'Z') return Key::from_ordinal(Key.A.ordinal + (c - 'A'));
		if (c >= '0' && c <= '9') return Key::from_ordinal(Key.NUM0.ordinal + (c - '0'));
		switch (c)
		{
			case ' ': return SPACE;
			case ':': return COLON;
			case ',': return COMMA;
			case '\\': return BACKSLASH;
			case '/': return SLASH;
			case '|': return PIPE;
			case '?': return QUESTIONMARK;
			case '[': return OPEN_BRACKET;
			case ']': return CLOSE_BRACKET;
			case '`': return BACKTICK;
			case '-': return MINUS;
			case '.': return PERIOD;
			case '+': return PLUS;
			case '=': return EQUALS;
			case ';': return SEMICOLON;
			case '\'': return QUOTE;
		}
		return NOT_FOUND~;
	}
	switch (key)
	{
		case "ArrowDown": case "Down": return ARROW_DOWN;
		case "ArrowLeft": case "Left": return ARROW_LEFT;
		case "ArrowRight": case "Right": return ARROW_RIGHT;
		case "ArrowUp": case "Up": return ARROW_UP;
		case "Escape": case "Esc": return ESCAPE;
		case "Tab": return TAB;
		case "Backspace": return BACKSPACE;
		case "Enter": return ENTER;
		case "Space": case "Spacebar": return SPACE;
		case "Insert": return INSERT;
		case "Delete": case "Del": return DELETE;
		case "Home": return HOME;
		case "End": return END;
		case "PageUp": return PAGE_UP;
		case "PageDown": return PAGE_DOWN;
		case "Copy": return COPY;
		case "Cut": return CUT;
		case "Paste": return PASTE;
	}
	if (key.len >= 2 && key.len <= 3 && key[0] == 'F')
	{
		int n = 0;
		foreach (c : key[1..])
		{
			if (c < '0' || c > '9') return NOT_FOUND~;
			n = n * 10 + (c - '0');
		}
		if (n >= 1 && n <= 12) return Key::from_ordinal(Key.F1.ordinal + n - 1);
	}
	return NOT_FOUND~;
}

<*
 egui Key from the physical `KeyboardEvent.code` ("KeyA", "Digit1", "Minus", ...), used when
 `key` is not something egui knows (e.g. a non-latin keyboard layout).
 @return? NOT_FOUND
*>
fn Key? translate_code(String code)
{
	if (code.len == 4 && code.starts_with("Key") && code[3] >= 'A' && code[3] <= 'Z')
	{
		return Key::from_ordinal(Key.A.ordinal + (code[3] - 'A'));
	}
	if (code.len == 6 && code.starts_with("Digit") && code[5] >= '0' && code[5] <= '9')
	{
		return Key::from_ordinal(Key.NUM0.ordinal + (code[5] - '0'));
	}
	switch (code)
	{
		case "Minus": return MINUS;
		case "Equal": return EQUALS;
		case "BracketLeft": return OPEN_BRACKET;
		case "BracketRight": return CLOSE_BRACKET;
		case "Backslash": return BACKSLASH;
		case "Semicolon": return SEMICOLON;
		case "Quote": return QUOTE;
		case "Backquote": return BACKTICK;
		case "Comma": return COMMA;
		case "Period": return PERIOD;
		case "Slash": return SLASH;
		case "NumpadEnter": return ENTER;
		case "NumpadAdd": return PLUS;
		case "NumpadSubtract": return MINUS;
	}
	return translate_key(code);
}

<* The CSS `cursor` value for an egui CursorIcon. *>
fn String cursor_css_name(CursorIcon icon)
{
	switch (icon)
	{
		case NONE: return "none";
		case POINTING_HAND: return "pointer";
		case TEXT: return "text";
		case CROSSHAIR: return "crosshair";
		case MOVE: return "move";
		case GRAB: return "grab";
		case GRABBING: return "grabbing";
		case NOT_ALLOWED: return "not-allowed";
		case WAIT: return "wait";
		case RESIZE_HORIZONTAL: return "ew-resize";
		case RESIZE_VERTICAL: return "ns-resize";
		case RESIZE_NE_SW: return "nesw-resize";
		case RESIZE_NW_SE: return "nwse-resize";
		case RESIZE_EAST: return "e-resize";
		case RESIZE_WEST: return "w-resize";
		case RESIZE_NORTH: return "n-resize";
		case RESIZE_SOUTH: return "s-resize";
		case CONTEXT_MENU: return "context-menu";
		case HELP: return "help";
		case PROGRESS: return "progress";
		case CELL: return "cell";
		case VERTICAL_TEXT: return "vertical-text";
		case ALIAS: return "alias";
		case COPY: return "copy";
		case NO_DROP: return "no-drop";
		case ALL_SCROLL: return "all-scroll";
		case RESIZE_NORTH_EAST: return "ne-resize";
		case RESIZE_NORTH_WEST: return "nw-resize";
		case RESIZE_SOUTH_EAST: return "se-resize";
		case RESIZE_SOUTH_WEST: return "sw-resize";
		case RESIZE_COLUMN: return "col-resize";
		case RESIZE_ROW: return "row-resize";
		case ZOOM_IN: return "zoom-in";
		case ZOOM_OUT: return "zoom-out";
		default: return "default";
	}
}
