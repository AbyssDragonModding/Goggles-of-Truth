<*
 egui::data::input - the input needed by egui: what the integration (egui_win32 / eframe / ...) gives egui each frame
 (egui/src/data/input/*.rs and egui/src/data/key.rs).

 Needs emath / ecolor / epaint and, for `Role` and the AccessKit events (aliases in egui/accesskit.c3), accesskit.
*>
module egui;
import emath, ecolor, epaint, std::io, std::collections::list, std::collections::map, std::collections::set, std::collections::sortedmap, std::core::dstring;

// ---------------------------------------------------------------------------------------------------------------------
// Modifiers (data/input/modifiers.rs)

<*
 State of the modifier keys. These must be fed to egui.

 The best way to compare `Modifiers` is by using `Modifiers.matches_logically` or `Modifiers.matches_exact`.

 To access the `Modifiers` you can use the `Context.input` function.

 NOTE: For cross-platform uses, ALT+SHIFT is a bad combination of modifiers as on mac that is how you type special
 characters, so those key presses are usually not reported to egui.
 Rust: `egui::Modifiers`.
*>
bitstruct Modifiers : char
{
	<* Either of the alt keys are down (option ⌥ on Mac). *>
	bool alt     : 0;
	<*
	 Either of the control keys are down.
	 When checking for keyboard shortcuts, consider using `command` instead.
	*>
	bool ctrl    : 1;
	<* Either of the shift keys are down. *>
	bool shift   : 2;
	<* The Mac ⌘ Command key. Should always be set to `false` on other platforms. *>
	bool mac_cmd : 3;
	<*
	 On Windows and Linux, set this to the same value as `ctrl`.
	 On Mac, this should be set whenever one of the ⌘ Command keys are down (same as `mac_cmd`).
	 This is so that egui can, for instance, select all text by checking for `command + A`
	 and it will work on both Mac and Windows.
	*>
	bool command : 4;
}

<* No modifiers held. Rust: `Modifiers::NONE`. *>
const Modifiers MODIFIERS_NONE = {};

<* Are the two modifier states identical? Rust: `Modifiers == Modifiers`. *>
fn bool Modifiers.eq(self, Modifiers other) => (char)self == (char)other;

<* Union of the two modifier sets. Rust: `Modifiers::plus` (and `|`). *>
fn Modifiers Modifiers.plus(self, Modifiers rhs) => self | rhs;

<* Is no modifier held? Rust: `Modifiers::is_none`. *>
fn bool Modifiers.is_none(self) => (char)self == 0;

<* Is any modifier held? Rust: `Modifiers::any` (`any` is a C3 keyword). *>
fn bool Modifiers.any_(self) => !self.is_none();

<* Is any modifier held? (Old name of `any`, kept for existing callers.) *>
fn bool Modifiers.any_down(self) => !self.is_none();

<* Are alt, ctrl, shift and command all held? Rust: `Modifiers::all`. *>
fn bool Modifiers.all(self) => self.alt && self.ctrl && self.shift && self.command;

<* Is shift the only modifier pressed? Rust: `Modifiers::shift_only`. *>
fn bool Modifiers.shift_only(self) => self.shift && !(self.alt || self.command);

<* true if only `ctrl` / `command` are pressed. Rust: `Modifiers::command_only`. *>
fn bool Modifiers.command_only(self) => !self.alt && !self.shift && self.command;

<*
 Checks that the `ctrl/cmd` matches, and that the `shift/alt` of the argument is a subset of the pressed key (`self`).

 This means that if the pattern has not set `shift`, then `self` can have `shift` set or not.
 The reason is that many logical keys require `shift` or `alt` on some keyboard layouts.
 For instance, in order to press `+` on an English keyboard, you need to press `shift` and `=`,
 but a Swedish keyboard has dedicated `+` key.
 So if you want to make a `KeyboardShortcut` looking for `Cmd` + `+`, it makes sense to ignore the shift key.
 Similarly, the `Alt` key is sometimes used to type special characters.

 However, if the pattern (the argument) explicitly requires the `shift` or `alt` keys
 to be pressed, then they must be pressed.
 Rust: `Modifiers::matches_logically`.
*>
fn bool Modifiers.matches_logically(self, Modifiers pattern)
{
	if (pattern.alt && !self.alt) return false;
	if (pattern.shift && !self.shift) return false;
	return self.cmd_ctrl_matches(pattern);
}

<*
 Check for equality but with proper handling of `command`: `self` here are the currently pressed modifiers,
 and the argument the pattern we are testing for. Rust: `Modifiers::matches_exact`.

 Note that this will require the `shift` and `alt` keys match, even though
 these modifiers are sometimes required to produce some logical keys.
 For instance, to press `+` on an English keyboard, you need to press `shift` and `=`,
 but on a Swedish keyboard you can press the dedicated `+` key.
 Therefore, you often want to use `Modifiers.matches_logically` instead.
*>
fn bool Modifiers.matches_exact(self, Modifiers pattern)
{
	// alt and shift must always match the pattern:
	if (pattern.alt != self.alt || pattern.shift != self.shift) return false;
	return self.cmd_ctrl_matches(pattern);
}

<*
 Check if any of the modifiers match exactly. Rust: `Modifiers::matches_any`.

 Returns true if the same modifier is pressed in `self` as in `pattern`, for at least one modifier.
*>
fn bool Modifiers.matches_any(self, Modifiers pattern)
{
	if (self.alt && pattern.alt) return true;
	if (self.shift && pattern.shift) return true;
	if (self.ctrl && pattern.ctrl) return true;
	if (self.mac_cmd && pattern.mac_cmd) return true;
	if ((self.mac_cmd || self.command || self.ctrl) && pattern.command) return true;
	return false;
}

<*
 Checks only cmd/ctrl, not alt/shift. Rust: `Modifiers::cmd_ctrl_matches`.

 `self` here are the currently pressed modifiers, and the argument the pattern we are testing for.
 This takes care to properly handle the difference between `ctrl`, `command` and `mac_cmd`.
*>
fn bool Modifiers.cmd_ctrl_matches(self, Modifiers pattern)
{
	if (pattern.mac_cmd)
	{
		// Mac-specific match:
		if (!self.mac_cmd) return false;
		return pattern.ctrl == self.ctrl;
	}
	// the pattern explicitly doesn't want any ctrl/command:
	if (!pattern.ctrl && !pattern.command) return !self.ctrl && !self.command;
	// if the pattern is looking for command, then `ctrl` may or may not be set depending on platform.
	if (pattern.ctrl && !self.ctrl) return false;
	if (pattern.command && !self.command) return false;
	return true;
}

<*
 Whether another set of modifiers is contained in this set, taking `command` into account
 (`ctrl` or `mac_cmd` match `command`). Rust: `Modifiers::contains`.
*>
fn bool Modifiers.contains(self, Modifiers query)
{
	if (query.is_none()) return true;
	if (self.alt && query.alt)
	{
		query.alt = false;
		return self.contains(query);
	}
	if (self.shift && query.shift)
	{
		query.shift = false;
		return self.contains(query);
	}
	if ((self.ctrl || self.command) && (query.ctrl || query.command))
	{
		query.command = false;
		query.ctrl = false;
		return self.contains(query);
	}
	if ((self.mac_cmd || self.command) && (query.mac_cmd || query.command))
	{
		query.mac_cmd = false;
		query.command = false;
		return self.contains(query);
	}
	return false;
}

<* Associated constants of `Modifiers` (Rust: `Modifiers::NONE`, `Modifiers::ALT`, ...). *>
module egui::modifiers;
import egui;

<* No modifiers. Rust: `Modifiers::NONE`. *>
const Modifiers NONE = {};
<* Rust: `Modifiers::ALT`. *>
const Modifiers ALT = { .alt = true };
<* Rust: `Modifiers::CTRL`. *>
const Modifiers CTRL = { .ctrl = true };
<* Rust: `Modifiers::SHIFT`. *>
const Modifiers SHIFT = { .shift = true };
<* The Mac ⌘ Command key. Rust: `Modifiers::MAC_CMD`. *>
const Modifiers MAC_CMD = { .mac_cmd = true };
<* The Mac ⌘ Command key on Mac, ctrl elsewhere. Rust: `Modifiers::COMMAND`. *>
const Modifiers COMMAND = { .command = true };

// ---------------------------------------------------------------------------------------------------------------------
// ModifierNames (data/input/modifier_names.rs)

module egui;
import emath, ecolor, epaint, std::io, std::collections::list, std::collections::map, std::collections::set, std::collections::sortedmap, std::core::dstring;

<* Names of different modifier keys. Used to name modifiers. Rust: `egui::ModifierNames`. *>
struct ModifierNames
{
	bool is_short; // short names (symbols)?
	String alt; // name of alt
	String ctrl; // name of ctrl
	String shift; // name of shift
	String mac_cmd; // name of the Mac ⌘ Command key
	String mac_alt; // name of alt on Mac (option)
	<* What goes between the names. *>
	String concat;
}

<*
 Format the modifiers, e.g. "Ctrl+Shift" (allocated with `allocator`).
 On Mac the order is Ctrl, Shift, Option, Cmd. Rust: `ModifierNames::format`.
*>
fn String ModifierNames.format(&self, Modifiers modifiers, bool is_mac, Allocator allocator = tmem)
{
	DString s;
	s.init(tmem);
	if (is_mac)
	{
		append_modifier_name(&s, self.concat, modifiers.ctrl, self.ctrl);
		append_modifier_name(&s, self.concat, modifiers.shift, self.shift);
		append_modifier_name(&s, self.concat, modifiers.alt, self.mac_alt);
		append_modifier_name(&s, self.concat, modifiers.mac_cmd || modifiers.command, self.mac_cmd);
	}
	else
	{
		append_modifier_name(&s, self.concat, modifiers.ctrl || modifiers.command, self.ctrl);
		append_modifier_name(&s, self.concat, modifiers.alt, self.alt);
		append_modifier_name(&s, self.concat, modifiers.shift, self.shift);
	}
	return s.copy_str(allocator);
}

fn void append_modifier_name(DString* s, String concat, bool active, String name) @private
{
	if (!active) return;
	if (s.len()) s.append(concat);
	s.append(name);
}

<* Associated constants of `ModifierNames` (Rust: `ModifierNames::SYMBOLS`, `ModifierNames::NAMES`). *>
module egui::modifier_names;
import egui;

<* ⌥ ⌃ ⇧ ⌘ - NOTE: not supported by the default egui font. Rust: `ModifierNames::SYMBOLS`. *>
const ModifierNames SYMBOLS = { .is_short = true, .alt = "⌥", .ctrl = "⌃", .shift = "⇧", .mac_cmd = "⌘", .mac_alt = "⌥", .concat = "" };
<* Alt, Ctrl, Shift, Cmd. Rust: `ModifierNames::NAMES`. *>
const ModifierNames NAMES = { .is_short = false, .alt = "Alt", .ctrl = "Ctrl", .shift = "Shift", .mac_cmd = "Cmd", .mac_alt = "Option", .concat = "+" };

// ---------------------------------------------------------------------------------------------------------------------
// KeyboardShortcut (data/input/keyboard_shortcut.rs)

module egui;
import emath, ecolor, epaint, std::io, std::collections::list, std::collections::map, std::collections::set, std::collections::sortedmap, std::core::dstring;

<*
 A keyboard shortcut, e.g. `Ctrl+Alt+W`. Can be used with `InputState.consume_shortcut`
 and `Context.format_shortcut`. Rust: `egui::KeyboardShortcut`.
*>
struct KeyboardShortcut
{
	Modifiers modifiers; // the modifiers that must be held
	Key logical_key; // the key, as the user's keyboard layout names it
}

<* Format as e.g. "Ctrl+Shift+F" (allocated with `allocator`). Rust: `KeyboardShortcut::format`. *>
fn String KeyboardShortcut.format(&self, ModifierNames* names, bool is_mac, Allocator allocator = tmem)
{
	DString s;
	s.init(tmem);
	s.append(names.format(self.modifiers, is_mac, tmem));
	if (s.len()) s.append(names.concat);
	s.append(names.is_short ? self.logical_key.symbol_or_name() : self.logical_key.name());
	return s.copy_str(allocator);
}

<*
 Would consuming this shortcut interfere with editing text (e.g. moving the text cursor, or typing a space)?
 True for any shortcut without modifiers (e.g. `Space`, `A`, `Delete`), and for keys commonly combined with
 modifiers when editing text (e.g. `Alt+ArrowLeft` to move one word, or `Shift+Home` to select to the start
 of a line). Rust: `KeyboardShortcut::conflicts_with_text_editing`.

 Such shortcuts should only be consumed when no text field has keyboard focus.
 See also `Memory.focused` and `Context.egui_wants_keyboard_input`.
*>
fn bool KeyboardShortcut.conflicts_with_text_editing(&self)
{
	if (self.modifiers.is_none()) return true;
	switch (self.logical_key)
	{
		case SPACE: case ARROW_LEFT: case ARROW_RIGHT: case ARROW_UP: case ARROW_DOWN: case HOME: case END: return true;
		default: return false;
	}
}

<* Constructors of `KeyboardShortcut`. *>
module egui::keyboard_shortcut;
import egui;

<* Rust: `KeyboardShortcut::new`. *>
fn KeyboardShortcut new(Modifiers modifiers, Key logical_key) => { modifiers, logical_key };

// ---------------------------------------------------------------------------------------------------------------------
// Pointer buttons, wheel units and sources (pointer_button.rs, mouse_wheel_unit.rs, mouse_wheel_source.rs)

module egui;
import emath, ecolor, epaint, std::io, std::collections::list, std::collections::map, std::collections::set, std::collections::sortedmap, std::core::dstring;

<* Mouse button (or similar for touch input). Rust: `egui::PointerButton`. *>
enum PointerButton : char
{
	<* The primary mouse button is usually the left one. *>
	PRIMARY,
	<*
	 The secondary mouse button is usually the right one,
	 and most often used for context menus or other optional things.
	*>
	SECONDARY,
	<* The tertiary mouse button is usually the middle mouse button (e.g. clicking the scroll wheel). *>
	MIDDLE,
	<* The first extra mouse button on some mice. In web typically corresponds to the Browser back button. *>
	EXTRA1,
	<* The second extra mouse button on some mice. In web typically corresponds to the Browser forward button. *>
	EXTRA2,
}

<* Number of supported pointer buttons. Rust: `egui::NUM_POINTER_BUTTONS`. *>
const sz NUM_POINTER_BUTTONS = 5;

<* The unit associated with the numeric value of a mouse wheel event. Rust: `egui::MouseWheelUnit`. *>
enum MouseWheelUnit : char
{
	<* Number of ui points (logical pixels). *>
	POINT,
	<* Number of lines. *>
	LINE,
	<* Number of pages. *>
	PAGE,
}

<*
 What is driving a MOUSE_WHEEL event: lets a ScrollArea treat a wheel, trackpad fingers and system momentum differently,
 e.g. rubber-band past the edge while the fingers are on the trackpad, but bounce during the system-driven
 momentum phase. Rust: `egui::MouseWheelSource`.

 This is about mice and trackpads. Touch screens don't produce MOUSE_WHEEL events at all;
 they scroll by dragging with the pointer (see `EventKind.TOUCH`).

 Platform-specific:
 * macOS: WHEEL, TRACKPAD or MOMENTUM.
 * Wayland, Windows, X11, web: always UNKNOWN, until winit reports the source.
*>
enum MouseWheelSource : char
{
	<* The platform doesn't say. *>
	UNKNOWN,
	<* A physical wheel, usually on a mouse. *>
	WHEEL,
	<*
	 Fingers moving on a trackpad (or similar touch surface, like a Magic Mouse).

	 Not a touch screen: those scroll by dragging with the pointer, see `EventKind.TOUCH`.

	 On platforms that report a `TouchPhase`, the fingers are on the trackpad from `TouchPhase.START`
	 until `TouchPhase.END`.
	*>
	TRACKPAD,
	<*
	 The system is continuing a finger scroll after the fingers were lifted,
	 with decaying speed, such as the "momentum phase" on macOS.

	 On platforms that report a `TouchPhase`, this gets its own `TouchPhase.START` to `TouchPhase.END`
	 cycle after the finger one.
	*>
	MOMENTUM,
}

// ---------------------------------------------------------------------------------------------------------------------
// Touch (data/input/touch.rs)

<* This is a `u64` as values of this kind can always be obtained by hashing. Rust: `egui::TouchDeviceId`. *>
typedef TouchDeviceId @constinit = ulong;

<* Unique identification of a touch occurrence (finger or pen or ...); valid until the finger is lifted. Rust: `egui::TouchId`. *>
typedef TouchId @constinit = ulong;

<* In what phase a touch event is in. Rust: `egui::TouchPhase`. *>
enum TouchPhase : char
{
	<* User just placed a touch point on the touch surface. *>
	START,
	<*
	 User moves a touch point along the surface. This event is also sent when
	 any attributes (position, force, ...) of the touch point change.
	*>
	MOVE,
	<* User lifted the finger or pen from the surface, or slid off the edge of the surface. *>
	END,
	<*
	 Touch operation has been disrupted by something (various reasons are possible,
	 maybe a pop-up alert or any other kind of interruption which may not have
	 been intended by the user).
	*>
	CANCEL,
}

// ---------------------------------------------------------------------------------------------------------------------
// IME (data/input/ime_event.rs)

<* Which `ImeEvent` this is. *>
enum ImeEventKind : char
{
	<* Notifies when the IME was enabled. *>
	ENABLED,
	<*
	 A new IME candidate is being suggested (`text`, optional active range).

	 An empty preedit string indicates that the IME has been dismissed, while
	 a non-empty preedit string indicates that the IME is active.
	*>
	PREEDIT,
	<*
	 IME composition ended with this final result (`text`).

	 The IME is considered dismissed after this event.
	*>
	COMMIT,
	<*
	 Notifies when the text surrounding the cursor should be deleted.

	 `before_chars` and `after_chars` are the number of characters (not
	 bytes) to delete before and after the cursor, respectively.
	*>
	DELETE_SURROUNDING,
	<* Notifies when the IME was disabled. *>
	DISABLED,
}

<* IME event. `text` is owned like the text of other events (see `RawInput.free`). Rust: `egui::ImeEvent`. *>
struct ImeEvent
{
	ImeEventKind kind; // which event
	String text; // PREEDIT / COMMIT
	bool has_active_range; // PREEDIT: is `active_range_chars_*` set
	usz active_range_chars_start; // PREEDIT: start (in chars) of the active range
	usz active_range_chars_end; // PREEDIT: end (exclusive)
	usz before_chars; // DELETE_SURROUNDING
	usz after_chars; // DELETE_SURROUNDING
}

<* Constructors of `ImeEvent` (Rust: `ImeEvent::...`). *>
module egui::ime_event;
import egui;

<* Rust: `ImeEvent::Enabled`. *>
fn ImeEvent enabled() => { .kind = ENABLED };
<* Rust: `ImeEvent::Preedit { text, active_range_chars: None }`. *>
fn ImeEvent preedit(String text) => { .kind = PREEDIT, .text = text };
<* Rust: `ImeEvent::Preedit { text, active_range_chars: Some(start..end) }`. *>
fn ImeEvent preedit_with_range(String text, usz start, usz end) => { .kind = PREEDIT, .text = text, .has_active_range = true, .active_range_chars_start = start, .active_range_chars_end = end };
<* Rust: `ImeEvent::Commit`. *>
fn ImeEvent commit(String text) => { .kind = COMMIT, .text = text };
<* Rust: `ImeEvent::DeleteSurrounding`. *>
fn ImeEvent delete_surrounding(usz before_chars, usz after_chars) => { .kind = DELETE_SURROUNDING, .before_chars = before_chars, .after_chars = after_chars };
<* Rust: `ImeEvent::Disabled`. *>
fn ImeEvent disabled() => { .kind = DISABLED };

// ---------------------------------------------------------------------------------------------------------------------
// Key (data/key.rs)

module egui;
import emath, ecolor, epaint, std::io, std::collections::list, std::collections::map, std::collections::set, std::collections::sortedmap, std::core::dstring;

<*
 Keyboard keys. egui usually uses logical keys, i.e. after applying any user keymap
 (e.g. a Dvorak user pressing the key labelled "J" on a QWERTY keyboard produces `Key.C`).
 `name_` / `symbol_` back `Key.name` / `Key.symbol_or_name`. Rust: `egui::Key`.
*>
enum Key : char (String name_, String symbol_)
{
	ARROW_DOWN { "Down", "⏷" },
	ARROW_LEFT { "Left", "⏴" },
	ARROW_RIGHT { "Right", "⏵" },
	ARROW_UP { "Up", "⏶" },
	ESCAPE { "Escape", "Escape" },
	TAB { "Tab", "Tab" },
	BACKSPACE { "Backspace", "Backspace" },
	ENTER { "Enter", "Enter" },
	SPACE { "Space", "Space" },
	INSERT { "Insert", "Insert" },
	DELETE { "Delete", "Delete" },
	HOME { "Home", "Home" },
	END { "End", "End" },
	PAGE_UP { "PageUp", "PageUp" },
	PAGE_DOWN { "PageDown", "PageDown" },
	COPY { "Copy", "Copy" },
	CUT { "Cut", "Cut" },
	PASTE { "Paste", "Paste" },
	<* `:` *>
	COLON { "Colon", ":" },
	<* `,` *>
	COMMA { "Comma", "," },
	<* `\` *>
	BACKSLASH { "Backslash", "\\" },
	<* `/` *>
	SLASH { "Slash", "/" },
	<* `|`, a vertical bar *>
	PIPE { "Pipe", "|" },
	<* `?` *>
	QUESTIONMARK { "Questionmark", "?" },
	EXCLAMATIONMARK { "Exclamationmark", "!" },
	OPEN_BRACKET { "OpenBracket", "[" },
	CLOSE_BRACKET { "CloseBracket", "]" },
	OPEN_CURLY_BRACKET { "OpenCurlyBracket", "{" },
	CLOSE_CURLY_BRACKET { "CloseCurlyBracket", "}" },
	<* Also known as "backquote" or "grave". *>
	BACKTICK { "Backtick", "`" },
	<* `-` *>
	MINUS { "Minus", "−" },
	<* `.` *>
	PERIOD { "Period", "." },
	<* `+` *>
	PLUS { "Plus", "+" },
	<* `=` *>
	EQUALS { "Equals", "=" },
	<* `;` *>
	SEMICOLON { "Semicolon", ";" },
	<* `'` *>
	QUOTE { "Quote", "Quote" },
	<* `0` (from main row or numpad) *>
	NUM0 { "0", "0" },
	<* `1` (from main row or numpad) *>
	NUM1 { "1", "1" },
	<* `2` (from main row or numpad) *>
	NUM2 { "2", "2" },
	<* `3` (from main row or numpad) *>
	NUM3 { "3", "3" },
	<* `4` (from main row or numpad) *>
	NUM4 { "4", "4" },
	<* `5` (from main row or numpad) *>
	NUM5 { "5", "5" },
	<* `6` (from main row or numpad) *>
	NUM6 { "6", "6" },
	<* `7` (from main row or numpad) *>
	NUM7 { "7", "7" },
	<* `8` (from main row or numpad) *>
	NUM8 { "8", "8" },
	<* `9` (from main row or numpad) *>
	NUM9 { "9", "9" },
	A { "A", "A" },
	B { "B", "B" },
	C { "C", "C" },
	D { "D", "D" },
	E { "E", "E" },
	F { "F", "F" },
	G { "G", "G" },
	H { "H", "H" },
	I { "I", "I" },
	J { "J", "J" },
	K { "K", "K" },
	L { "L", "L" },
	M { "M", "M" },
	N { "N", "N" },
	O { "O", "O" },
	P { "P", "P" },
	Q { "Q", "Q" },
	R { "R", "R" },
	S { "S", "S" },
	T { "T", "T" },
	U { "U", "U" },
	V { "V", "V" },
	W { "W", "W" },
	X { "X", "X" },
	Y { "Y", "Y" },
	Z { "Z", "Z" },
	F1 { "F1", "F1" },
	F2 { "F2", "F2" },
	F3 { "F3", "F3" },
	F4 { "F4", "F4" },
	F5 { "F5", "F5" },
	F6 { "F6", "F6" },
	F7 { "F7", "F7" },
	F8 { "F8", "F8" },
	F9 { "F9", "F9" },
	F10 { "F10", "F10" },
	F11 { "F11", "F11" },
	F12 { "F12", "F12" },
	F13 { "F13", "F13" },
	F14 { "F14", "F14" },
	F15 { "F15", "F15" },
	F16 { "F16", "F16" },
	F17 { "F17", "F17" },
	F18 { "F18", "F18" },
	F19 { "F19", "F19" },
	F20 { "F20", "F20" },
	F21 { "F21", "F21" },
	F22 { "F22", "F22" },
	F23 { "F23", "F23" },
	F24 { "F24", "F24" },
	F25 { "F25", "F25" },
	F26 { "F26", "F26" },
	F27 { "F27", "F27" },
	F28 { "F28", "F28" },
	F29 { "F29", "F29" },
	F30 { "F30", "F30" },
	F31 { "F31", "F31" },
	F32 { "F32", "F32" },
	F33 { "F33", "F33" },
	F34 { "F34", "F34" },
	F35 { "F35", "F35" },
	<*
	 Back navigation key from multimedia keyboard.
	 Android sends this key on Back button press.
	 Does not work on Web.
	*>
	BROWSER_BACK { "BrowserBack", "BrowserBack" },
	<* Forward navigation key. *>
	BROWSER_FORWARD { "BrowserForward", "BrowserForward" },
	<* Refresh / reload page key. *>
	BROWSER_REFRESH { "BrowserRefresh", "BrowserRefresh" },
	<* Search key. *>
	BROWSER_SEARCH { "BrowserSearch", "BrowserSearch" },
	<* Go to home page key. *>
	BROWSER_HOME { "BrowserHome", "BrowserHome" },
	<* Open favorites / bookmarks key. *>
	BROWSER_FAVORITES { "BrowserFavorites", "BrowserFavorites" },
	<* Stop loading key. *>
	BROWSER_STOP { "BrowserStop", "BrowserStop" },
	<* Play / Pause toggle key. *>
	MEDIA_PLAY_PAUSE { "MediaPlayPause", "MediaPlayPause" },
	<* Next track key. *>
	MEDIA_TRACK_NEXT { "MediaTrackNext", "MediaTrackNext" },
	<* Previous track key. *>
	MEDIA_TRACK_PREVIOUS { "MediaTrackPrevious", "MediaTrackPrevious" },
	<* Stop playback key. *>
	MEDIA_STOP { "MediaStop", "MediaStop" },
	<* Mute audio toggle key. *>
	AUDIO_VOLUME_MUTE { "AudioVolumeMute", "AudioVolumeMute" },
	<* Decrease audio volume key. *>
	AUDIO_VOLUME_DOWN { "AudioVolumeDown", "AudioVolumeDown" },
	<* Increase audio volume key. *>
	AUDIO_VOLUME_UP { "AudioVolumeUp", "AudioVolumeUp" },
	<* Launch mail application key. *>
	LAUNCH_MAIL { "LaunchMail", "LaunchMail" },
	<* Launch application 1 (typically "My Computer") key. *>
	LAUNCH_APP1 { "LaunchApp1", "LaunchApp1" },
	<* Launch application 2 (typically "Calculator") key. *>
	LAUNCH_APP2 { "LaunchApp2", "LaunchApp2" },
	<* Left Shift key. *>
	SHIFT_LEFT { "ShiftLeft", "ShiftLeft" },
	<* Right Shift key. *>
	SHIFT_RIGHT { "ShiftRight", "ShiftRight" },
	<* Left Control key. *>
	CONTROL_LEFT { "ControlLeft", "ControlLeft" },
	<* Right Control key. *>
	CONTROL_RIGHT { "ControlRight", "ControlRight" },
	<* Left Alt / Option key. *>
	ALT_LEFT { "AltLeft", "AltLeft" },
	<* Right Alt / `AltGr` / Option key. *>
	ALT_RIGHT { "AltRight", "AltRight" },
	<* Left Super / Meta / Command / Windows key. *>
	SUPER_LEFT { "SuperLeft", "SuperLeft" },
	<* Right Super / Meta / Command / Windows key. *>
	SUPER_RIGHT { "SuperRight", "SuperRight" },
	<*
	 ISO 102nd key: physically located between the left Shift and Z
	 on ISO layouts. On French AZERTY it produces `<>|`; on UK
	 QWERTY a secondary `\` / `|`. Missing from US ANSI keyboards.
	*>
	INTL_BACKSLASH { "IntlBackslash", "IntlBackslash" },
	<* Caps Lock key. *>
	CAPS_LOCK { "CapsLock", "CapsLock" },
	<* Num Lock key. *>
	NUM_LOCK { "NumLock", "NumLock" },
	<* Scroll Lock key. *>
	SCROLL_LOCK { "ScrollLock", "ScrollLock" },
	<* Print Screen / `SysRq` key. *>
	PRINT_SCREEN { "PrintScreen", "PrintScreen" },
	<* Pause / Break key. *>
	PAUSE { "Pause", "Pause" },
	<* Menu / Apps key (opens context menu). *>
	MENU { "Menu", "Menu" },
	<* Fn / Globe key (Mac keyboard function key). *>
	FN { "Fn", "Fn" },
	<* Eject key (⏏) on Mac keyboards. *>
	EJECT { "Eject", "Eject" },
	<* Help key (found on older PC and Mac keyboards). *>
	HELP { "Help", "Help" },
	<* Power key (toggles power state). *>
	POWER { "Power", "Power" },
	<* Sleep / Standby key. *>
	SLEEP { "Sleep", "Sleep" },
	<* Clear key (on some keyboards/numpads). *>
	CLEAR { "Clear", "Clear" },
}

<* Number of `Key` values. *>
const sz NUM_KEYS = Key::values.len;

<* Human-readable English name, e.g. "Down", "Escape", "A". Rust: `Key::name`. *>
fn String Key.name(self) => self.name_;

<*
 Emoji or name representing the key, e.g. "⏷" for ArrowDown (only symbols the default font supports). Rust: `Key::symbol_or_name`.
*>
fn String Key.symbol_or_name(self) => self.symbol_;

<* Associated items of `Key` (Rust: `Key::ALL`, `Key::from_name`). *>
module egui::key;
import egui;

<* Every key, in the order of Rust's `Key::ALL`. Rust: `Key::ALL`. *>
const Key[] ALL = {
	ARROW_DOWN, ARROW_LEFT, ARROW_RIGHT, ARROW_UP, ESCAPE, TAB, BACKSPACE, ENTER, INSERT, DELETE, HOME, END, PAGE_UP, PAGE_DOWN, COPY, CUT, PASTE, SPACE, COLON, COMMA, MINUS, PERIOD, PLUS, EQUALS, SEMICOLON, OPEN_BRACKET, CLOSE_BRACKET, OPEN_CURLY_BRACKET, CLOSE_CURLY_BRACKET, BACKTICK, BACKSLASH, SLASH, PIPE, QUESTIONMARK, EXCLAMATIONMARK, QUOTE, NUM0, NUM1, NUM2, NUM3, NUM4, NUM5, NUM6, NUM7, NUM8, NUM9, A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z, F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12, F13, F14, F15, F16, F17, F18, F19, F20, F21, F22, F23, F24, F25, F26, F27, F28, F29, F30, F31, F32, F33, F34, F35, BROWSER_BACK, BROWSER_FORWARD, BROWSER_REFRESH, BROWSER_SEARCH, BROWSER_HOME, BROWSER_FAVORITES, BROWSER_STOP, MEDIA_PLAY_PAUSE, MEDIA_TRACK_NEXT, MEDIA_TRACK_PREVIOUS, MEDIA_STOP, AUDIO_VOLUME_MUTE, AUDIO_VOLUME_DOWN, AUDIO_VOLUME_UP, LAUNCH_MAIL, LAUNCH_APP1, LAUNCH_APP2, SHIFT_LEFT, SHIFT_RIGHT, CONTROL_LEFT, CONTROL_RIGHT, ALT_LEFT, ALT_RIGHT, SUPER_LEFT, SUPER_RIGHT, INTL_BACKSLASH, CAPS_LOCK, NUM_LOCK, SCROLL_LOCK, PRINT_SCREEN, PAUSE, MENU, FN, EJECT, HELP, POWER, SLEEP, CLEAR,
};

<*
 Look up a key by its name or symbol (`"ArrowUp"`, `"Up"`, `"⏶"`, `"KeyA"`, `"Numpad1"`, ...). Rust: `Key::from_name`.
 @return? NOT_FOUND : "for an unknown name"
*>
fn Key? from_name(String key)
{
	switch (key)
	{
		case "⏷": case "ArrowDown": case "Down": return ARROW_DOWN;
		case "⏴": case "ArrowLeft": case "Left": return ARROW_LEFT;
		case "⏵": case "ArrowRight": case "Right": return ARROW_RIGHT;
		case "⏶": case "ArrowUp": case "Up": return ARROW_UP;
		case "Escape": case "Esc": return ESCAPE;
		case "Tab": return TAB;
		case "Backspace": return BACKSPACE;
		case "Enter": case "Return": case "NumpadEnter": return ENTER;
		case "Insert": return INSERT;
		case "Delete": return DELETE;
		case "Home": return HOME;
		case "End": return END;
		case "PageUp": return PAGE_UP;
		case "PageDown": return PAGE_DOWN;
		case "Copy": return COPY;
		case "Cut": return CUT;
		case "Paste": return PASTE;
		case " ": case "Space": return SPACE;
		case ":": case "Colon": return COLON;
		case ",": case "Comma": case "NumpadComma": return COMMA;
		case "-": case "−": case "Minus": case "NumpadSubtract": return MINUS;
		case ".": case "Period": case "NumpadDecimal": return PERIOD;
		case "+": case "Plus": case "NumpadAdd": return PLUS;
		case "=": case "Equal": case "Equals": case "NumpadEqual": return EQUALS;
		case ";": case "Semicolon": return SEMICOLON;
		case "\\": case "Backslash": return BACKSLASH;
		case "/": case "Slash": case "NumpadDivide": return SLASH;
		case "|": case "Pipe": return PIPE;
		case "?": case "Questionmark": return QUESTIONMARK;
		case "!": case "Exclamationmark": return EXCLAMATIONMARK;
		case "[": case "OpenBracket": case "BracketLeft": return OPEN_BRACKET;
		case "]": case "CloseBracket": case "BracketRight": return CLOSE_BRACKET;
		case "{": case "OpenCurlyBracket": return OPEN_CURLY_BRACKET;
		case "}": case "CloseCurlyBracket": return CLOSE_CURLY_BRACKET;
		case "`": case "Backtick": case "Backquote": case "Grave": return BACKTICK;
		case "'": case "Quote": return QUOTE;
		case "0": case "Digit0": case "Numpad0": return NUM0;
		case "1": case "Digit1": case "Numpad1": return NUM1;
		case "2": case "Digit2": case "Numpad2": return NUM2;
		case "3": case "Digit3": case "Numpad3": return NUM3;
		case "4": case "Digit4": case "Numpad4": return NUM4;
		case "5": case "Digit5": case "Numpad5": return NUM5;
		case "6": case "Digit6": case "Numpad6": return NUM6;
		case "7": case "Digit7": case "Numpad7": return NUM7;
		case "8": case "Digit8": case "Numpad8": return NUM8;
		case "9": case "Digit9": case "Numpad9": return NUM9;
		case "a": case "A": case "KeyA": return A;
		case "b": case "B": case "KeyB": return B;
		case "c": case "C": case "KeyC": return C;
		case "d": case "D": case "KeyD": return D;
		case "e": case "E": case "KeyE": return E;
		case "f": case "F": case "KeyF": return F;
		case "g": case "G": case "KeyG": return G;
		case "h": case "H": case "KeyH": return H;
		case "i": case "I": case "KeyI": return I;
		case "j": case "J": case "KeyJ": return J;
		case "k": case "K": case "KeyK": return K;
		case "l": case "L": case "KeyL": return L;
		case "m": case "M": case "KeyM": return M;
		case "n": case "N": case "KeyN": return N;
		case "o": case "O": case "KeyO": return O;
		case "p": case "P": case "KeyP": return P;
		case "q": case "Q": case "KeyQ": return Q;
		case "r": case "R": case "KeyR": return R;
		case "s": case "S": case "KeyS": return S;
		case "t": case "T": case "KeyT": return T;
		case "u": case "U": case "KeyU": return U;
		case "v": case "V": case "KeyV": return V;
		case "w": case "W": case "KeyW": return W;
		case "x": case "X": case "KeyX": return X;
		case "y": case "Y": case "KeyY": return Y;
		case "z": case "Z": case "KeyZ": return Z;
		case "F1": return F1;
		case "F2": return F2;
		case "F3": return F3;
		case "F4": return F4;
		case "F5": return F5;
		case "F6": return F6;
		case "F7": return F7;
		case "F8": return F8;
		case "F9": return F9;
		case "F10": return F10;
		case "F11": return F11;
		case "F12": return F12;
		case "F13": return F13;
		case "F14": return F14;
		case "F15": return F15;
		case "F16": return F16;
		case "F17": return F17;
		case "F18": return F18;
		case "F19": return F19;
		case "F20": return F20;
		case "F21": return F21;
		case "F22": return F22;
		case "F23": return F23;
		case "F24": return F24;
		case "F25": return F25;
		case "F26": return F26;
		case "F27": return F27;
		case "F28": return F28;
		case "F29": return F29;
		case "F30": return F30;
		case "F31": return F31;
		case "F32": return F32;
		case "F33": return F33;
		case "F34": return F34;
		case "F35": return F35;
		case "BrowserBack": return BROWSER_BACK;
		case "BrowserForward": return BROWSER_FORWARD;
		case "BrowserRefresh": return BROWSER_REFRESH;
		case "BrowserSearch": return BROWSER_SEARCH;
		case "BrowserHome": return BROWSER_HOME;
		case "BrowserFavorites": return BROWSER_FAVORITES;
		case "BrowserStop": return BROWSER_STOP;
		case "MediaPlayPause": return MEDIA_PLAY_PAUSE;
		case "MediaTrackNext": return MEDIA_TRACK_NEXT;
		case "MediaTrackPrevious": return MEDIA_TRACK_PREVIOUS;
		case "MediaStop": return MEDIA_STOP;
		case "AudioVolumeMute": return AUDIO_VOLUME_MUTE;
		case "AudioVolumeDown": return AUDIO_VOLUME_DOWN;
		case "AudioVolumeUp": return AUDIO_VOLUME_UP;
		case "LaunchMail": return LAUNCH_MAIL;
		case "LaunchApp1": return LAUNCH_APP1;
		case "LaunchApp2": return LAUNCH_APP2;
		case "ShiftLeft": return SHIFT_LEFT;
		case "ShiftRight": return SHIFT_RIGHT;
		case "ControlLeft": return CONTROL_LEFT;
		case "ControlRight": return CONTROL_RIGHT;
		case "AltLeft": return ALT_LEFT;
		case "AltRight": return ALT_RIGHT;
		case "SuperLeft": case "MetaLeft": case "OSLeft": return SUPER_LEFT;
		case "SuperRight": case "MetaRight": case "OSRight": return SUPER_RIGHT;
		case "IntlBackslash": return INTL_BACKSLASH;
		case "CapsLock": return CAPS_LOCK;
		case "NumLock": return NUM_LOCK;
		case "ScrollLock": return SCROLL_LOCK;
		case "PrintScreen": return PRINT_SCREEN;
		case "Pause": return PAUSE;
		case "ContextMenu": case "Menu": case "Apps": return MENU;
		case "Fn": case "FnLock": case "Globe": return FN;
		case "Eject": return EJECT;
		case "Help": return HELP;
		case "Power": return POWER;
		case "Sleep": case "Standby": return SLEEP;
		case "Clear": return CLEAR;
		default: return NOT_FOUND~;
	}
}
// ---------------------------------------------------------------------------------------------------------------------
// Event (data/input/event.rs)

module egui;
import emath, ecolor, epaint, std::io, std::collections::list, std::collections::map, std::collections::set, std::collections::sortedmap, std::core::dstring;

<* Which kind of `Event` this is; selects the field of its union. *>
enum EventKind : char
{
	COPY,               // the integration detected a "copy" event (e.g. Cmd+C)
	CUT,                // the integration detected a "cut" event (e.g. Cmd+X)
	PASTE,              // text = the text pasted (e.g. Cmd+V)
	PASTE_IMAGE,        // image = an image pasted (owned, see `RawInput.free`)
	MIDDLE_CLICK_PASTE, // middle_click_paste = the primary selection pasted with a middle click (Linux)
	TEXT,               // text = typed text (never control characters)
	KEY,                // key = a key was pressed or released
	MODIFIERS_CHANGED,  // modifiers = the new modifier state (may come without a key event)
	POINTER_MOVED,      // pos = the mouse or touch moved to a new place, in points
	MOUSE_MOVED,        // delta = raw mouse movement (unaccelerated, may be outside the window)
	POINTER_BUTTON,     // button = a mouse button was pressed or released (or a touch started or stopped)
	POINTER_GONE,       // the mouse left the window, or the touch was lifted
	ZOOM,               // zoom = a multiplicative zoom factor (pinch gesture, ...)
	ROTATE,             // rotation = rotation in radians this frame, counter-clockwise (two-finger gesture)
	IME,                // ime = an IME event
	TOUCH,              // touch = a touch on a touch screen or touch pad
	MOUSE_WHEEL,        // wheel = a raw mouse wheel event as sent by the backend
	WINDOW_FOCUSED,     // focused = the native window gained or lost focus
	ACCESSKIT_ACTION_REQUEST, // accesskit = an action request from an assistive technology (AccessKit)
}

<* `Event::Key` payload: a key was pressed or released. *>
struct KeyEvent
{
	<*
	 Most of the time, it's the logical key, heeding the active keymap: for instance, if the user has Dvorak
	 keyboard layout, it will be taken into account.

	 If it's impossible to determine the logical key on desktop platforms (say, in case of non-Latin letters),
	 `key` falls back to the value of the corresponding physical key. This is necessary for proper work of
	 standard shortcuts that only respond to Latin-based bindings (such as `Ctrl` + `V`).
	*>
	Key key;
	<* Was it pressed or released? *>
	bool pressed;
	<*
	 If this is a `pressed` event, is it a key-repeat?

	 On many platforms, holding down a key produces many repeated "pressed" events for it, so called key-repeats.
	 Sometimes you will want to ignore such events, and this lets you do that.

	 egui will automatically detect such repeat events and mark them as such here (in `InputState.begin_pass`).
	 Therefore, if you are writing an egui integration, you do not need to set this (just set it to `false`).
	*>
	bool repeat;
	<* The state of the modifier keys at the time of the event. *>
	Modifiers modifiers;
	bool has_physical_key; // is `physical_key` set (Rust: `physical_key: Option<Key>`)
	<*
	 The physical key, corresponding to the actual position on the keyboard (US layout name).

	 This ignores keymaps, so it is not recommended to use this.
	 The only thing it makes sense for is things like games,
	 where e.g. the physical location of WSAD on QWERTY should always map to movement,
	 even if the user is using Dvorak or AZERTY.

	 `eframe` does not (yet) implement this on web.
	*>
	Key physical_key;
}

<* `Event::PointerButton` payload: a mouse button was pressed or released. *>
struct PointerButtonEvent
{
	<* Where is the pointer? *>
	Pos2 pos;
	<* What mouse button? For touches, use `PointerButton.PRIMARY`. *>
	PointerButton button;
	<* Was it the button/touch pressed this frame, or released? *>
	bool pressed;
	<* The state of the modifier keys at the time of the event. *>
	Modifiers modifiers;
}

<* `Event::MouseWheel` payload: a raw mouse wheel event. *>
struct MouseWheelEvent
{
	<* The unit of `delta`: points, lines, or pages. *>
	MouseWheelUnit unit;
	<*
	 The direction of the vector indicates how to move the content that is being viewed.
	 So if you get positive values, the content being viewed should move to the right and down,
	 revealing new things to the left and up.

	 A positive X-value indicates the content is being moved right,
	 as when swiping right on a touch-screen or track-pad with natural scrolling.

	 A positive Y-value indicates the content is being moved down,
	 as when swiping down on a touch-screen or track-pad with natural scrolling.
	*>
	Vec2 delta;
	<* The state of the modifier keys at the time of the event. *>
	Modifiers modifiers;
	<*
	 The phase of the scroll, useful for trackpads. START/END bracket a scroll gesture on platforms
	 that report it.

	 If unknown set this to `TouchPhase.MOVE`.
	*>
	TouchPhase phase;
	<*
	 What is driving the scroll: a wheel, fingers on a trackpad,
	 or the system continuing a finger scroll with momentum.

	 Set this to `MouseWheelSource.UNKNOWN` if unknown.
	*>
	MouseWheelSource source;
}

<* `Event::MiddleClickPaste` payload. *>
struct MiddleClickPasteEvent
{
	<* Where the user clicked, in points. *>
	Pos2 pos;
	<* The contents of the PRIMARY selection (owned). *>
	String text;
}

<* `Event::Touch` payload: a touch on a touch screen or touch pad. *>
struct TouchEvent
{
	<*
	 Hashed device identifier (if available; may be zero).
	 Can be used to separate touches from different devices.
	*>
	TouchDeviceId device_id;
	<* Unique identifier of a finger/pen. Value is stable from touch down to lift-up. *>
	TouchId id;
	<* One of: START, MOVE, END, CANCEL. *>
	TouchPhase phase;
	<* Position of the touch (or where the touch was last detected). *>
	Pos2 pos;
	bool has_force; // is `force` known
	<*
	 Describes how hard the touch device was pressed. May not be known (see `has_force`) if the platform does
	 not support pressure sensitivity.
	 The value is in the range from 0.0 (no pressure) to 1.0 (maximum pressure).
	*>
	float force;
}

<*
 An input event generated by the integration. The texts and the image are owned by the RawInput that holds the event
 (freed by `RawInput.free` / `RawInput.clear_events` with the allocator they were made with). Rust: `egui::Event`.
*>
struct Event
{
	EventKind kind; // selects the union field
	union
	{
		<*
		 PASTE: the integration detected a "paste" event (e.g. Cmd+V).

		 TEXT: text input, e.g. via keyboard. When the user presses enter/return, do not send a TEXT event
		 (just `Key.ENTER`).
		*>
		String text;
		<*
		 PASTE_IMAGE: the integration detected a "paste" event (e.g. Cmd+V) where the clipboard held an
		 image instead of text (e.g. a screenshot, or an image copied from another app).

		 Mirrors `OutputCommandKind.COPY_IMAGE` for the opposite direction. Only emitted when the clipboard
		 has no usable text representation: PASTE still takes priority when both are available.
		*>
		ColorImage* image;
		<*
		 MIDDLE_CLICK_PASTE: paste the X11/Wayland PRIMARY selection where the user middle-clicked.

		 Unlike PASTE, this goes to the hovered `TextEdit` and inserts the text at `pos`.
		*>
		MiddleClickPasteEvent middle_click_paste;
		<*
		 KEY: a key was pressed or released.

		 Note for integration authors: key events that have been processed by IMEs should not be sent to `egui`.
		*>
		KeyEvent key;
		<* MODIFIERS_CHANGED: the set of held modifier keys changed. *>
		Modifiers modifiers;
		<* POINTER_MOVED: the mouse or touch moved to a new place. *>
		Pos2 pos;
		<*
		 MOUSE_MOVED: the mouse moved, the units are unspecified.
		 Represents the actual movement of the mouse, without acceleration or clamped by screen edges.
		 `POINTER_MOVED` and `MOUSE_MOVED` can be sent at the same time.
		 This event is optional. If the integration can not determine unfiltered motion it should not send this event.
		*>
		Vec2 delta;
		<* POINTER_BUTTON: a mouse button was pressed or released (or a touch started or stopped). *>
		PointerButtonEvent button;
		<*
		 ZOOM: zoom scale factor this frame (e.g. from a pinch gesture).

		 * `zoom = 1`: no change.
		 * `zoom < 1`: pinch together
		 * `zoom > 1`: pinch spread

		 Note that egui also implements zooming by holding `Ctrl` and scrolling the mouse wheel,
		 so integrations need NOT emit this event in those cases, just MOUSE_WHEEL.

		 As a user, check `InputState.smooth_scroll_delta` to see if the user did any zooming this frame.
		*>
		float zoom;
		<* ROTATE: rotation in radians this frame, measuring clockwise (e.g. from a rotation gesture). *>
		float rotation;
		<* IME: an IME event. *>
		ImeEvent ime;
		<*
		 TOUCH: on touch screens, report this *in addition to*
		 `POINTER_MOVED`, `POINTER_BUTTON`, `POINTER_GONE`.
		*>
		TouchEvent touch;
		<* MOUSE_WHEEL: a raw mouse wheel event as sent by the backend. Used for scrolling. *>
		MouseWheelEvent wheel;
		<* WINDOW_FOCUSED: the native window gained or lost focus (e.g. the user clicked alt-tab). *>
		bool focused;
		<*
		 ACCESSKIT_ACTION_REQUEST: an assistive technology (e.g. screen reader) requested an action
		 (its `VALUE` string, if any, is owned like the texts).
		*>
		AccessKitActionRequest accesskit;
	}
}

<* Free what the event owns (texts, pasted image) with `allocator`. *>
fn void Event.free(&self, Allocator allocator)
{
	switch (self.kind)
	{
		case TEXT:
		case PASTE:
			alloc::free(allocator, self.text);
		case MIDDLE_CLICK_PASTE:
			alloc::free(allocator, self.middle_click_paste.text);
		case IME:
			if (self.ime.text.ptr) alloc::free(allocator, self.ime.text);
		case PASTE_IMAGE:
			if (self.image)
			{
				self.image.free(allocator);
				alloc::free(allocator, self.image);
			}
		case ACCESSKIT_ACTION_REQUEST:
			self.accesskit.free(allocator);
		default:
			break;
	}
}

<* The list of events of a frame. *>
alias EventList = List{Event};

<* Constructors of `Event` (Rust: `Event::...`). *>
module egui::event;
import egui, emath, ecolor, epaint, std::collections::list;

<* Rust: `Event::Copy`. *>
fn Event copy() => { .kind = COPY };
<* Rust: `Event::Cut`. *>
fn Event cut() => { .kind = CUT };
<* Pasted text, owned like that of `event::text`. Rust: `Event::Paste`. *>
fn Event paste(String text) => { .kind = PASTE, .text = text };
<* A pasted image, allocated (struct and pixels) with the allocator later passed to `RawInput.free`. Rust: `Event::PasteImage`. *>
fn Event paste_image(ColorImage* image) => { .kind = PASTE_IMAGE, .image = image };
<* Middle-click paste of the primary selection; `text` owned like `event::text`. Rust: `Event::MiddleClickPaste`. *>
fn Event middle_click_paste(Pos2 pos, String text) => { .kind = MIDDLE_CLICK_PASTE, .middle_click_paste = { pos, text } };
<* Typed text. `text` must be allocated with the allocator later passed to `RawInput.free`. Rust: `Event::Text`. *>
fn Event text(String text) => { .kind = TEXT, .text = text };
<* A key event (no physical key). Rust: `Event::Key`. *>
fn Event key(Key key, bool pressed, bool repeat, Modifiers modifiers)
	=> { .kind = KEY, .key = { key, pressed, repeat, modifiers, false, key } };
<* A key event with its physical key. Rust: `Event::Key { physical_key: Some(..), .. }`. *>
fn Event key_with_physical(Key key, Key physical_key, bool pressed, bool repeat, Modifiers modifiers)
	=> { .kind = KEY, .key = { key, pressed, repeat, modifiers, true, physical_key } };
<* Rust: `Event::ModifiersChanged`. *>
fn Event modifiers_changed(Modifiers modifiers) => { .kind = MODIFIERS_CHANGED, .modifiers = modifiers };
<* A pointer movement. Rust: `Event::PointerMoved`. *>
fn Event pointer_moved(Pos2 pos) => { .kind = POINTER_MOVED, .pos = pos };
<* Raw mouse movement. Rust: `Event::MouseMoved`. *>
fn Event mouse_moved(Vec2 delta) => { .kind = MOUSE_MOVED, .delta = delta };
<* A button press or release. Rust: `Event::PointerButton`. *>
fn Event pointer_button(Pos2 pos, PointerButton button, bool pressed, Modifiers modifiers)
	=> { .kind = POINTER_BUTTON, .button = { pos, button, pressed, modifiers } };
<* Rust: `Event::PointerGone`. *>
fn Event pointer_gone() => { .kind = POINTER_GONE };
<* Rust: `Event::Zoom`. *>
fn Event zoom(float factor) => { .kind = ZOOM, .zoom = factor };
<* Rust: `Event::Rotate`. *>
fn Event rotate(float radians) => { .kind = ROTATE, .rotation = radians };
<* Rust: `Event::Ime`. *>
fn Event ime(ImeEvent ime) => { .kind = IME, .ime = ime };
<* A touch without force information. Rust: `Event::Touch { force: None, .. }`. *>
fn Event touch(TouchDeviceId device_id, TouchId id, TouchPhase phase, Pos2 pos)
	=> { .kind = TOUCH, .touch = { device_id, id, phase, pos, false, 0 } };
<* A touch with a force (0..=1). Rust: `Event::Touch { force: Some(..), .. }`. *>
fn Event touch_with_force(TouchDeviceId device_id, TouchId id, TouchPhase phase, Pos2 pos, float force)
	=> { .kind = TOUCH, .touch = { device_id, id, phase, pos, true, force } };
<* A scroll. Rust: `Event::MouseWheel`. *>
fn Event mouse_wheel(MouseWheelUnit unit, Vec2 delta, Modifiers modifiers, TouchPhase phase = MOVE, MouseWheelSource source = UNKNOWN)
	=> { .kind = MOUSE_WHEEL, .wheel = { unit, delta, modifiers, phase, source } };
<* Rust: `Event::WindowFocused`. *>
fn Event window_focused(bool focused) => { .kind = WINDOW_FOCUSED, .focused = focused };

// ---------------------------------------------------------------------------------------------------------------------
// EventFilter (data/input/event_filter.rs)

module egui;
import emath, ecolor, epaint, std::io, std::collections::list, std::collections::map, std::collections::set, std::collections::sortedmap, std::core::dstring;

<*
 Controls which events that a focused widget will have exclusive access to.
 Any events not covered by the filter are given to the widget, but are not exclusive. Rust: `egui::EventFilter`.
*>
struct EventFilter
{
	<*
	 If `true`, pressing tab will act on the widget,
	 and NOT move focus away from the focused widget.

	 Default: `false`
	*>
	bool tab;
	<*
	 If `true`, pressing horizontal arrows will act on the
	 widget, and NOT move focus away from the focused widget.

	 Default: `false`
	*>
	bool horizontal_arrows;
	<*
	 If `true`, pressing vertical arrows will act on the
	 widget, and NOT move focus away from the focused widget.

	 Default: `false`
	*>
	bool vertical_arrows;
	<*
	 If `true`, pressing escape will act on the widget,
	 and NOT surrender focus from the focused widget.

	 Default: `false`
	*>
	bool escape;
}

<* Does the filter let this event through to the focused widget? Rust: `EventFilter::matches`. *>
fn bool EventFilter.matches(&self, Event* event)
{
	if (event.kind != KEY) return true;
	switch (event.key.key)
	{
		case TAB: return self.tab;
		case ARROW_UP: case ARROW_DOWN: return self.vertical_arrows;
		case ARROW_RIGHT: case ARROW_LEFT: return self.horizontal_arrows;
		case ESCAPE: return self.escape;
		default: return true;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Hovered / dropped files (hovered_file.rs, dropped_file.rs)

<* A file about to be dropped into egui. Strings are owned like event texts. Rust: `egui::HoveredFile`. *>
struct HoveredFile
{
	<* Set by the native backends; empty = unknown (Rust: `Option<PathBuf>`). *>
	String path;
	<* With the `eframe` web backend, this is set to the mime-type of the file (if available). *>
	String mime;
}

<*
 A file dropped into egui. The integration owns the concrete file handle, letting egui remain independent of
 windowing backends and file APIs. Rust: `egui::DroppedFile` (the async `bytes_async` and `web_file` are not ported).
*>
interface DroppedFile
{
	<* The path of the dropped file (absolute on native, only the file name on the web). Rust: `DroppedFile::path`. *>
	fn String path();
	<*
	 Read the file contents into memory allocated with `allocator`. Rust: `DroppedFile::bytes`.
	 @return? io::FILE_NOT_FOUND : "or any other error when the file cannot be read"
	*>
	fn char[]? bytes(Allocator allocator);
}

<* A shared reference to a dropped file (owned by the integration). Rust: `egui::DroppedFileHandle`. *>
alias DroppedFileHandle = DroppedFile;

// ---------------------------------------------------------------------------------------------------------------------
// SafeAreaInsets (data/input/safe_area_insets.rs)

<*
 The 'safe area' insets of the screen: the area taken up by the status bar, navigation controls, notches, ...
 `rect - insets` is the part of `rect` inside the safe area. Rust: `egui::SafeAreaInsets(MarginF32)`.
*>
struct SafeAreaInsets
{
	MarginF32 margin; // Rust: `.0`
}

<* The rectangle shrunk by the insets. Rust: `impl Sub<SafeAreaInsets> for Rect`. *>
fn Rect Rect.sub_safe_area_insets(self, SafeAreaInsets insets) @operator(-) => self - insets.margin;

<* Are the two insets equal? *>
fn bool SafeAreaInsets.eq(self, SafeAreaInsets other) @operator(==) => self.margin == other.margin;

// ---------------------------------------------------------------------------------------------------------------------
// ViewportId & friends (viewport.rs; here because RawInput and the output need them)

<*
 A unique identifier of a viewport (a native window). This is returned by `Context.viewport_id`.
 Wraps an `Id` (a `ulong`; `ViewportId.root_ui_id` / `viewport_id::from_hash_of` live in egui/viewport.c3).
 Rust: `egui::ViewportId`.
*>
typedef ViewportId @constinit = ulong;

<* Hash for maps and sets. *>
fn uint ViewportId.hash(self) => (uint)((ulong)self ^ ((ulong)self >> 32));

<* A map from viewport ids (unordered). Rust: `egui::ViewportIdMap<T>`. *>
alias ViewportIdMap <Type> = std::collections::map::HashMap {ViewportId, Type};
<* A set of viewport ids. Rust: `egui::ViewportIdSet`. *>
alias ViewportIdSet = std::collections::set::HashSet {ViewportId};
<* A map from viewport ids ordered by id (Rust: `egui::OrderedViewportIdMap<T>`, a BTreeMap). *>
alias OrderedViewportIdMap <Type> = std::collections::sortedmap::SortedMap {ViewportId, Type};

<*
 The OS theme preference of a native window (Rust: `egui::SystemTheme`). Also used for `RawInput.system_theme`,
 where SYSTEM_DEFAULT means "unknown" (Rust: `Option<Theme>::None`).
*>
enum SystemTheme : char
{
	SYSTEM_DEFAULT, // follow the system
	LIGHT, // light theme
	DARK, // dark theme
}

<* An event concerning a viewport. Rust: `egui::ViewportEvent`. *>
enum ViewportEvent : char
{
	<*
	 The user clicked the close-button on the window, or similar.

	 If this is the root viewport, the application will exit
	 after this frame unless you send a `ViewportCommandKind.CANCEL_CLOSE` command.

	 If this is not the root viewport,
	 it is up to the user to hide this viewport the next frame.

	 This event will wake up both the child and parent viewport.
	*>
	CLOSE,
}

<* `ViewportInfo.visible` cannot tell (occlusion unknown). *>
excuse VISIBILITY_UNKNOWN;

<*
 Information about the current viewport, given as input each frame. Backends that cannot tell a value leave its default.
 `decorated` is port-specific (whether the native title bar/border is shown). Rust: `egui::ViewportInfo`.
*>
struct ViewportInfo
{
	<* Are we minimized? *>
	bool minimized;
	<* Are we maximized? *>
	bool maximized;
	<* Are we in fullscreen mode? *>
	bool fullscreen;
	<*
	 Is the window focused and able to receive input?

	 This should be the same as `RawInput.focused`.
	*>
	bool focused;
	bool decorated; // the native title bar/border is shown (port-specific)
	bool has_occluded; // is `occluded` known
	<*
	 Is the window fully occluded (completely covered) by another window?

	 Not all platforms support this.
	 On platforms that don't, this will be unknown (see `has_occluded`) or `false`.
	*>
	bool occluded;
	bool has_parent; // is `parent` set
	<* Parent viewport, if known. *>
	ViewportId parent;
	<* Name of the viewport, if known (borrowed; empty = unknown). *>
	String title;
	ViewportEvent[] events; // the viewport events since the last frame (borrowed)
	<*
	 The OS native pixels-per-point; 0 = unknown.

	 This should always be set, if known.

	 On web this takes browser scaling into account,
	 and corresponds to `window.devicePixelRatio` in JavaScript.
	*>
	float native_pixels_per_point;
	<* Current monitor size in egui points; zero = unknown. *>
	Vec2 monitor_size;
	<*
	 The refresh rate of the current monitor, in Hz.

	 0 if unknown, which it always is on the web.
	*>
	float monitor_refresh_rate;
	bool has_inner_rect; // is `inner_rect` set
	<*
	 The inner rectangle of the native window, in monitor space and ui points scale.

	 This is the content rectangle of the viewport.

	 `eframe` notes: on Android / Wayland, this will never be set since getting the
	 position of the window is not possible.
	*>
	Rect inner_rect;
	bool has_outer_rect; // is `outer_rect` set
	<*
	 The outer rectangle of the native window, in monitor space and ui points scale.

	 This is the content rectangle plus decoration chrome.

	 `eframe` notes: on Android / Wayland, this will never be set since getting the
	 position of the window is not possible.
	*>
	Rect outer_rect;
}

<*
 Is the window considered visible for rendering purposes? Rust: `ViewportInfo::visible`.

 A window is not visible if it is minimized or occluded.
 When not visible, the UI is not painted and rendering is skipped,
 but application logic may still be executed by some integrations.

 Send `ViewportCommandKind.REQUEST_PAINT_WHILE_HIDDEN` to have the ui run and the
 frame painted anyway, e.g. to screenshot or drive an app that sits in the background.

 @return? VISIBILITY_UNKNOWN : "when occlusion is unknown and the window is not minimized"
*>
fn bool? ViewportInfo.visible(&self)
{
	if (self.minimized || (self.has_occluded && self.occluded)) return false;
	if (self.has_occluded) return true;
	return VISIBILITY_UNKNOWN~;
}

<*
 This viewport has been told to close. Rust: `ViewportInfo::close_requested`.

 If this is the root viewport, the application will exit
 after this frame unless you send a `ViewportCommandKind.CANCEL_CLOSE` command.

 If this is not the root viewport,
 it is up to the user to hide this viewport the next frame.
*>
fn bool ViewportInfo.close_requested(&self)
{
	foreach (e : self.events) if (e == CLOSE) return true;
	return false;
}

<* Helper: move the events out, leaving the rest as is. Rust: `ViewportInfo::take`. *>
fn ViewportInfo ViewportInfo.take(&self)
{
	ViewportInfo taken = *self;
	self.events = {};
	return taken;
}

<* Associated items of `ViewportId` (Rust: `ViewportId::ROOT`). *>
module egui::viewport_id;
import egui;

<* The `ViewportId` of the root viewport. Rust: `ViewportId::ROOT`. *>
const ViewportId ROOT = (ViewportId)0;

// ---------------------------------------------------------------------------------------------------------------------
// RawInput (data/input/raw_input.rs)

module egui;
import emath, ecolor, epaint, std::io, std::collections::list, std::collections::map, std::collections::set, std::collections::sortedmap, std::core::dstring;

<*
 What the integration gives to egui at the start of each frame.
 Fields with "0 = unknown" keep the previous frame's value. Lists own their elements' strings (see `free`).
 `viewport` is the info of the viewport `viewport_id` that the pass is for (Rust: `viewports[viewport_id]`; the
 integration gives each viewport (native window) its own RawInput).
 Rust: `egui::RawInput`.

 Set the values that make sense, leave the rest at their defaults (see `RawInput.init`).

 You can check if `egui` is using the inputs using
 `Context.egui_wants_pointer_input` and `Context.egui_wants_keyboard_input`.

 All coordinates are in points (logical pixels) with origin (0, 0) in the top left corner.

 "Points" can be calculated from native physical pixels
 using `pixels_per_point` = `Context.zoom_factor` * `native_pixels_per_point`.
*>
struct RawInput
{
	<* The id of the active viewport. *>
	ViewportId viewport_id;
	<* Info about the active viewport (Rust: `RawInput::viewport()`). *>
	ViewportInfo viewport;
	bool has_safe_area_insets; // is `safe_area_insets` set (else the previous value is kept)
	<*
	 The insets used to only render content in a mobile safe area.

	 When `has_safe_area_insets` is `false` it is treated as "same as last frame".
	*>
	SafeAreaInsets safe_area_insets;
	<*
	 Position and size of the area that egui should use, in points.
	 Usually you would set this to the rectangle from the origin with the size of the screen in points,
	 but you could also constrain egui to some smaller portion of your window if you like.

	 A zero size is treated as "same as last frame", with the default being a very big area.
	*>
	Rect screen_rect;
	float pixels_per_point;    // 0 = unknown (use previous)
	<*
	 Maximum size of one side of the font texture; 0 = unknown.

	 Ask your graphics drivers about this. This corresponds to `GL_MAX_TEXTURE_SIZE`.

	 The default is a very small (but very portable) 2048.
	*>
	sz max_texture_side;
	<*
	 Monotonically increasing time, in seconds. Relative to whatever. Used for animations.
	 If negative (unknown), egui will assume a time delta of `predicted_dt` (default 1/60 seconds).
	*>
	double time;
	<*
	 Should be set to the expected time between frames when painting at vsync speeds.
	 The default for this is 1/60.
	 Can safely be left at its default value.
	*>
	float predicted_dt;
	Modifiers modifiers; // which modifier keys are down at the start of the frame (MODIFIERS_CHANGED events update it)
	<*
	 In-order events received this frame.

	 There is currently no way to know if egui handles a particular event,
	 but you can check if egui is using the keyboard with `Context.egui_wants_keyboard_input`
	 and/or the pointer (mouse/touch) with `Context.egui_is_using_pointer`.
	*>
	EventList events;
	<* Dragged files hovering over egui. *>
	List{HoveredFile} hovered_files;
	<*
	 Dragged files dropped into egui (handles owned by the integration).

	 Note: when using `eframe` on Windows, this will always be empty if drag-and-drop support has
	 been disabled in `ViewportBuilder`.
	*>
	List{DroppedFileHandle} dropped_files;
	<*
	 The native window has the keyboard focus (i.e. is receiving key presses).

	 False when the user alt-tabs away from the application, for instance.
	*>
	bool focused;
	<* Does the OS use dark or light mode? SYSTEM_DEFAULT means "don't know". *>
	SystemTheme system_theme;
}

<*
 Set up an empty input with the default values; events are stored with `allocator`. Rust: `RawInput::default`.
 `hovered_files` / `dropped_files` stay unallocated (integrations that move only `events` between RawInputs can share
 them safely); `init` them with an allocator before pushing.
*>
fn void RawInput.init(&self, Allocator allocator)
{
	*self = { .predicted_dt = 1.0f / 60.0f, .focused = true, .time = -1.0, .viewport = { .focused = true, .decorated = true } };
	self.events.init(allocator);
}

<* Free the lists and everything they own with `allocator` (the one the texts were made with). *>
fn void RawInput.free(&self, Allocator allocator)
{
	self.clear_events(allocator);
	self.events.free();
	self.hovered_files.free();
	self.dropped_files.free();
}

<*
 Remove all events, hovered and dropped files but keep the settings (used by integrations after each frame).
*>
fn void RawInput.clear_events(&self, Allocator allocator)
{
	foreach (&e : self.events) e.free(allocator);
	self.events.clear();
	foreach (f : self.hovered_files)
	{
		if (f.path.ptr) alloc::free(allocator, f.path);
		if (f.mime.ptr) alloc::free(allocator, f.mime);
	}
	self.hovered_files.clear();
	self.dropped_files.clear();
}

<*
 Helper: move volatile (deltas and events), clone the rest; `self` keeps its settings with empty lists
 (re-initialized with `allocator`). Rust: `RawInput::take`.
*>
fn RawInput RawInput.take(&self, Allocator allocator)
{
	RawInput taken = *self;
	taken.viewport = self.viewport.take();
	self.screen_rect = {};
	self.has_safe_area_insets = false;
	self.max_texture_side = 0;
	self.events = {};
	self.events.init(allocator);
	// Rust clones hovered_files; here they move too (their strings are owned once).
	// Both lists keep using `allocator` (capacity 0: nothing is allocated until a file arrives).
	self.dropped_files = {};
	self.dropped_files.init(allocator, 0);
	self.hovered_files = {};
	self.hovered_files.init(allocator, 0);
	return taken;
}

<*
 Add on new input: the newer settings win, the event and file lists are appended (moved out of `newer`, which is
 left with empty lists). Rust: `RawInput::append`.
*>
fn void RawInput.append(&self, RawInput* newer)
{
	self.viewport_id = newer.viewport_id;
	self.viewport = newer.viewport;
	if (newer.screen_rect.is_positive()) self.screen_rect = newer.screen_rect;
	if (newer.max_texture_side > 0) self.max_texture_side = newer.max_texture_side;
	if (newer.pixels_per_point > 0) self.pixels_per_point = newer.pixels_per_point;
	self.time = newer.time; // use latest time
	self.predicted_dt = newer.predicted_dt; // use latest dt
	self.modifiers = newer.modifiers;
	if (newer.events.len() && !self.events.is_initialized()) self.events.init(newer.events.allocator ?: mem);
	foreach (e : newer.events) self.events.push(e);
	newer.events.clear();
	if (newer.hovered_files.len() && !self.hovered_files.is_initialized()) self.hovered_files.init(self.events.allocator ?: mem);
	foreach (f : newer.hovered_files) self.hovered_files.push(f);
	newer.hovered_files.clear();
	if (newer.dropped_files.len() && !self.dropped_files.is_initialized()) self.dropped_files.init(self.events.allocator ?: mem);
	foreach (f : newer.dropped_files) self.dropped_files.push(f);
	newer.dropped_files.clear();
	self.focused = newer.focused;
	self.system_theme = newer.system_theme;
	if (newer.has_safe_area_insets)
	{
		self.has_safe_area_insets = true;
		self.safe_area_insets = newer.safe_area_insets;
	}
}
