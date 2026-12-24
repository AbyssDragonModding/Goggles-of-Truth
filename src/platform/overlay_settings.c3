// goggles::platform::overlay_settings: the in-game overlay's own settings (Zig src/platform/OverlaySettings.zig):
// which of its windows show, the two keys that show and hide them (one for the Checks and Items trackers, one for the
// Goggles of Truth bar and the Settings window), the size of the item icons and how see-through the windows are, and
// (0.9.2, experimental, off by default) the equipment radial menu with its two keys and controller combo. Kept
// in overlay_settings.toml in the randomizer's folder (next to user_settings.toml), so every game the overlay is
// installed into shares them. The overlay's Settings window and the randomizer window's Checklist tab (the two key
// pickers) change them.
//
// The keys and Longshot (nightly-1103, December 2026): Longshot's own in-game menu opens with F1 always, and with
// Insert or Esc as the player chooses in that menu (its "Which keys open and close this menu" setting). So Insert and
// Esc can't be the overlay's keys: both would open Longshot's menu too. They aren't in `HOTKEY_NAMES` (no picker
// offers them), and a settings file that still names one (Insert was the bar's key before) gets the default instead.
// Other keys Longshot also uses (F1, F8, F11) can be chosen, with a warning (`check_hotkey_choice`).
// Used by the overlay (src/overlay, through the engine module) and by the window (the Checklist tab).
//
// Differences from Zig: C3 structs have no field defaults, so the defaults are `OverlaySettings.DEFAULTS` (Zig:
// `OverlaySettings{}`); `to_text` writes a DString; the refusals are excuses (`check_hotkey_choice` / `with_hotkey`
// return Optionals). The text `to_text` writes is the same bytes as Zig's, Zig's `{d:.2}` float printing included.
module goggles::platform::overlay_settings;
import goggles::formats::toml;
import std::core::dstring, std::core::string, std::math, libc;

<*
 The keys the overlay can be shown and hidden with: keys a game seldom uses. The names are the ones written in
 overlay_settings.toml and in the Checklist tab's two key pickers (the checklist page XML lists the same, in this
 order); the Windows and Linux key codes are in src/overlay/platform/*, looked up by these names. Insert and Esc aren't
 here: they open Longshot's own menu (see the top of this file).
*>
const ZString[*] HOTKEY_NAMES = {
	"Home", "End", "Delete", "Page Up", "Page Down", "Pause", "Scroll Lock",
	"F1",   "F2",  "F3",     "F4",      "F5",        "F6",    "F7",
	"F8",   "F9",  "F10",    "F11",     "F12",
};
<* Home: the Checks and Items windows (the tests check the name) *>
const usz DEFAULT_HOTKEY_INDEX = 0;
<* F9: the Goggles of Truth bar and the Settings window. Not Insert any more (it opens Longshot's menu since
   nightly-1103); F9 is a key Longshot doesn't use. (The tests check the name.) *>
const usz DEFAULT_MENU_HOTKEY_INDEX = 15;
<* Page Up: opens the equipment radial menu's gear (the keyboard's stand-in for Left Trigger + D-pad Up) *>
const usz DEFAULT_RADIAL_GEAR_KEY_INDEX = 3;
<* Page Down: opens the equipment radial menu's items (for Left Trigger + D-pad Down) *>
const usz DEFAULT_RADIAL_ITEMS_KEY_INDEX = 4;

<*
 The controller buttons the equipment radial menu can be opened with (experimental), as overlay_settings.toml and the
 overlay's Settings window name them. Xbox names, as XInput reports them; a PlayStation or Switch controller's buttons
 sit in the same places. Bit `i` of the overlay's pad state is button `i` (src/overlay/platform).
*>
const ZString[*] PAD_BUTTON_NAMES = {
	"Left Trigger", "Right Trigger", "Left Bumper", "Right Bumper",
	"D-pad Up", "D-pad Down", "D-pad Left", "D-pad Right",
	"A", "B", "X", "Y", "Back", "Start", "Left Stick Click", "Right Stick Click",
};
<* Left Trigger: held, then a D-pad direction opens a radial menu; letting go of it chooses *>
const usz DEFAULT_RADIAL_PAD_HOLD_INDEX = 0;
<* D-pad Up (with the held button): the gear *>
const usz DEFAULT_RADIAL_PAD_GEAR_INDEX = 4;
<* D-pad Down (with the held button): the items *>
const usz DEFAULT_RADIAL_PAD_ITEMS_INDEX = 5;

<* Keys that open Longshot's own in-game menu, which the overlay must never take (any case; "Esc" and "Escape" are
   the same key). *>
const String[*] LONGSHOT_MENU_KEY_NAMES @local = { "Insert", "Esc", "Escape" };

struct LongshotSharedKey @local
{
	String name;
	String warning;
}

<* Keys Longshot also uses for something else, with what the player is told when they choose one. *>
const LongshotSharedKey[*] LONGSHOT_SHARED_KEYS @local = {
	{ .name = "F1", .warning = "F1 also opens Longshot's own menu, so both will open when you press it." },
	{ .name = "F8", .warning = "F8 also opens Longshot's mod inspector when mods are switched on." },
	{ .name = "F11", .warning = "F11 also switches Longshot between a window and full screen." },
};

const float MIN_ICON_SIZE = 16;
const float MAX_ICON_SIZE = 96;
const float MIN_WINDOW_OPACITY = 0.2f;
const float MAX_WINDOW_OPACITY = 1.0f;
<* The Map window's icons: a multiple of the size that fits the map frame (overlay_view.cpp's mapIconBaseSize). *>
const float MIN_MAP_ICON_SCALE = 1.0f;
const float MAX_MAP_ICON_SCALE = 6.0f;
<* why 2: the frame-fitted size alone (12 to 30 px) was too small to read over the game, and 3.5 (0.9.1) covered
   too much of the map *>
const float DEFAULT_MAP_ICON_SCALE = 2.0f;

<* One of the overlay's looks: `value` is what overlay_settings.toml keeps (`theme = "raven_dark"`) and the name of its
   stylesheet in the overlay folder (themes/raven_dark.css, src/overlay/themes), `label` what its Settings window shows. *>
struct OverlayTheme
{
	String value;
	ZString label;
}

<* The overlay's looks, in the order its Settings window lists them. Hyrulian (Triforce gold and Hyrule green) is the
   default; the other four follow the randomizer window's Raven looks of the same names. *>
const OverlayTheme[*] OVERLAY_THEMES = {
	{ .value = "hyrulian", .label = "Hyrulian" },
	{ .value = "raven_dark", .label = "Raven Dark" },
	{ .value = "raven_light", .label = "Raven Light" },
	{ .value = "raven_glass_dark", .label = "Raven Glass Dark" },
	{ .value = "raven_glass_light", .label = "Raven Glass Light" },
};
const uint DEFAULT_THEME_INDEX = 0;

struct OverlaySettings
{
	<* the Checks window (the checks by area) *>
	bool show_checks_window;
	<* the Items window (the item tracker) *>
	bool show_items_window;
	<* the Notes window (the seed's notes; 0.9.0: a window of its own, it was part of the Items window) *>
	bool show_notes_window;
	<* the Map window (in development, off by default: the game's maps with each check's spot) *>
	bool show_map_window;
	<* index into `HOTKEY_NAMES`: shows and hides the Checks and Items windows *>
	usz hotkey_index;
	<* index into `HOTKEY_NAMES`: shows and hides the Goggles of Truth bar and the Settings window *>
	usz menu_hotkey_index;
	<* the tracker icons' size in pixels *>
	float icon_size;
	<* how solid the windows' backgrounds are: 0.2 (mostly see-through) to 1 (solid) *>
	float window_opacity;
	<* the Checks and Items windows show when the game starts (else they wait for their key) *>
	bool visible_at_start;
	<* a window dragged past the game window's edge becomes a window of its own on the desktop (else it
	   stays inside the game window) *>
	bool windows_leave_game;
	<* the Map window's icons: MIN_MAP_ICON_SCALE to MAX_MAP_ICON_SCALE times the size that fits the map frame *>
	float map_icon_scale;
	<* index into `OVERLAY_THEMES`: the overlay's look *>
	uint theme_index;
	<* the Checks, Items, Notes and Map windows draw without their tab bar (the title strip at their top), so only
	   what they show covers the game; the Settings and Archipelago windows always keep theirs *>
	bool hide_window_headers;
	<* the Checks, Items, Notes and Map windows stay where they are: no move, dock or undock (a click can't pull one
	   out by accident); they can still be resized *>
	bool lock_windows;
	<* the equipment radial menu (experimental, off by default; works only with Longshot): a key or a controller
	   button combo opens a ring of Link's owned items to equip *>
	bool radial_menu_enabled;
	<* indexes into `HOTKEY_NAMES`: the keys that open the radial menu's gear and items (never the two keys above) *>
	usz radial_gear_key_index;
	usz radial_items_key_index;
	<* indexes into `PAD_BUTTON_NAMES`: the button held, and the two pressed with it for the gear and the items *>
	usz radial_pad_hold_index;
	usz radial_pad_gear_index;
	usz radial_pad_items_index;
}

<* The settings with nothing changed (Zig: `OverlaySettings{}`, the field defaults). *>
const OverlaySettings DEFAULTS = {
	.show_checks_window = true,
	.show_items_window = true,
	.show_notes_window = true,
	.show_map_window = false,
	.hotkey_index = DEFAULT_HOTKEY_INDEX,
	.menu_hotkey_index = DEFAULT_MENU_HOTKEY_INDEX,
	.icon_size = 32,
	.window_opacity = 0.9f,
	.visible_at_start = false,
	.windows_leave_game = true,
	.map_icon_scale = DEFAULT_MAP_ICON_SCALE,
	.theme_index = DEFAULT_THEME_INDEX,
	.hide_window_headers = false,
	.lock_windows = false,
	.radial_menu_enabled = false,
	.radial_gear_key_index = DEFAULT_RADIAL_GEAR_KEY_INDEX,
	.radial_items_key_index = DEFAULT_RADIAL_ITEMS_KEY_INDEX,
	.radial_pad_hold_index = DEFAULT_RADIAL_PAD_HOLD_INDEX,
	.radial_pad_gear_index = DEFAULT_RADIAL_PAD_GEAR_INDEX,
	.radial_pad_items_index = DEFAULT_RADIAL_PAD_ITEMS_INDEX,
};

<*
 The settings in overlay_settings.toml's `text`; what is missing or wrong keeps its default. A key that can't be used
 (unknown, one of Longshot's menu keys, or the other key's) gets its default too. `scratch` holds the parsed file
 (`tmem` inside the caller's `@pool()`, or an arena): nothing of it is kept in the result.
*>
fn OverlaySettings from_text(Allocator scratch, String text)
{
	OverlaySettings settings = DEFAULTS;
	// why a broken file isn't an error: the defaults are a fine overlay, and the next change rewrites the file
	toml::Document? document = toml::parse(scratch, text, null);
	if (catch document) return settings;
	toml::Table*? overlay_table = document.table("overlay");
	if (catch overlay_table) return settings;
	if (try value = overlay_table.get("show_checks_window") && value.kind == BOOL)
	{
		settings.show_checks_window = value.boolean;
	}
	if (try value = overlay_table.get("show_items_window") && value.kind == BOOL)
	{
		settings.show_items_window = value.boolean;
	}
	if (try value = overlay_table.get("show_notes_window") && value.kind == BOOL)
	{
		settings.show_notes_window = value.boolean;
	}
	if (try value = overlay_table.get("show_map_window") && value.kind == BOOL)
	{
		settings.show_map_window = value.boolean;
	}
	if (try value = overlay_table.get("visible_at_start") && value.kind == BOOL)
	{
		settings.visible_at_start = value.boolean;
	}
	if (try value = overlay_table.get("windows_leave_game") && value.kind == BOOL)
	{
		settings.windows_leave_game = value.boolean;
	}
	if (try value = overlay_table.get("hide_window_headers") && value.kind == BOOL)
	{
		settings.hide_window_headers = value.boolean;
	}
	if (try value = overlay_table.get("lock_windows") && value.kind == BOOL)
	{
		settings.lock_windows = value.boolean;
	}
	if (try value = overlay_table.get("hotkey") && value.kind == STRING)
	{
		if (try index = hotkey_index_of(value.string)) settings.hotkey_index = index;
	}
	if (try value = overlay_table.get("menu_hotkey") && value.kind == STRING)
	{
		if (try index = hotkey_index_of(value.string)) settings.menu_hotkey_index = index;
	}
	settings.separate_hotkeys();
	if (try value = overlay_table.get("radial_menu") && value.kind == BOOL)
	{
		settings.radial_menu_enabled = value.boolean;
	}
	if (try value = overlay_table.get("radial_gear_key") && value.kind == STRING)
	{
		if (try index = hotkey_index_of(value.string)) settings.radial_gear_key_index = index;
	}
	if (try value = overlay_table.get("radial_items_key") && value.kind == STRING)
	{
		if (try index = hotkey_index_of(value.string)) settings.radial_items_key_index = index;
	}
	if (try value = overlay_table.get("radial_pad_hold") && value.kind == STRING)
	{
		if (try index = pad_button_index_of(value.string)) settings.radial_pad_hold_index = index;
	}
	if (try value = overlay_table.get("radial_pad_gear") && value.kind == STRING)
	{
		if (try index = pad_button_index_of(value.string)) settings.radial_pad_gear_index = index;
	}
	if (try value = overlay_table.get("radial_pad_items") && value.kind == STRING)
	{
		if (try index = pad_button_index_of(value.string)) settings.radial_pad_items_index = index;
	}
	settings.separate_radial_menu_bindings();
	if (try value = overlay_table.get("icon_size") && try size = value.as_number())
	{
		settings.icon_size = clamp_like_zig((float)size, MIN_ICON_SIZE, MAX_ICON_SIZE);
	}
	if (try value = overlay_table.get("window_opacity") && try opacity = value.as_number())
	{
		settings.window_opacity = clamp_like_zig((float)opacity, MIN_WINDOW_OPACITY, MAX_WINDOW_OPACITY);
	}
	if (try value = overlay_table.get("map_icon_scale") && try scale = value.as_number())
	{
		settings.map_icon_scale = clamp_like_zig((float)scale, MIN_MAP_ICON_SCALE, MAX_MAP_ICON_SCALE);
	}
	if (try value = overlay_table.get("theme") && value.kind == STRING)
	{
		if (try index = theme_index_of(value.string)) settings.theme_index = (uint)index;
	}
	return settings;
}

<* The index in `OVERLAY_THEMES` of the theme kept as `value` (any case). @return? NOT_FOUND *>
fn usz? theme_index_of(String value)
{
	foreach (index, theme : OVERLAY_THEMES)
	{
		if (equal_ignoring_ascii_case(theme.value, value)) return (usz)index;
	}
	return NOT_FOUND~;
}

<* The theme's value in overlay_settings.toml (the default's for an index past the list). *>
fn String OverlaySettings.theme_value(self)
	=> OVERLAY_THEMES[self.theme_index < OVERLAY_THEMES.len ? self.theme_index : DEFAULT_THEME_INDEX].value;

<*
 Zig's `std.math.clamp(value, lower, upper)`: `@max(lower, @min(value, upper))`, where @min and @max give the other
 operand when one is NaN (so NaN becomes `upper`).
*>
fn float clamp_like_zig(float value, float lower, float upper) @local
{
	float below_upper = value != value ? upper : (value < upper ? value : upper);
	return below_upper > lower ? below_upper : lower;
}

<*
 True when overlay_settings.toml's `text` names Insert or Esc as a key (Insert was the bar's key before Longshot took
 it): `from_text` gave that key its default instead, and the window tells the player so.
*>
fn bool names_longshot_menu_key(Allocator scratch, String text)
{
	toml::Document? document = toml::parse(scratch, text, null);
	if (catch document) return false;
	toml::Table*? overlay_table = document.table("overlay");
	if (catch overlay_table) return false;
	foreach (key : (String[]){ "hotkey", "menu_hotkey" })
	{
		toml::Value? value = overlay_table.get(key);
		if (catch value) continue;
		if (value.kind != STRING) continue;
		foreach (menu_key_name : LONGSHOT_MENU_KEY_NAMES)
		{
			if (equal_ignoring_ascii_case(value.string.trim(" \t"), menu_key_name)) return true;
		}
	}
	return false;
}

<*
 When both keys are the same one (a hand-edited file): the bar's key goes back to its default, or, when that is the
 trackers' key, the trackers' key goes back to its own default. (Private in Zig; C3 ignores @local on methods.)
*>
fn void OverlaySettings.separate_hotkeys(&self)
{
	if (self.hotkey_index != self.menu_hotkey_index) return;
	if (self.hotkey_index != DEFAULT_MENU_HOTKEY_INDEX)
	{
		self.menu_hotkey_index = DEFAULT_MENU_HOTKEY_INDEX;
	}
	else
	{
		self.hotkey_index = DEFAULT_HOTKEY_INDEX;
	}
}

<*
 Keeps the radial menu's keys and buttons apart (a hand-edited file, or the show/hide keys changed onto one of them):
 a radial key that is one of the two show/hide keys or the other radial key goes back to its default, or, when that is
 taken too, to the first key nobody uses; the same for the three controller buttons. The show/hide keys never move.
*>
fn void OverlaySettings.separate_radial_menu_bindings(&self)
{
	usz[2] show_hide_keys = { self.hotkey_index, self.menu_hotkey_index };
	self.radial_gear_key_index = free_binding_index(self.radial_gear_key_index, DEFAULT_RADIAL_GEAR_KEY_INDEX, &show_hide_keys, HOTKEY_NAMES.len);
	usz[3] taken_keys = { self.hotkey_index, self.menu_hotkey_index, self.radial_gear_key_index };
	self.radial_items_key_index = free_binding_index(self.radial_items_key_index, DEFAULT_RADIAL_ITEMS_KEY_INDEX, &taken_keys, HOTKEY_NAMES.len);
	if (self.radial_pad_hold_index >= PAD_BUTTON_NAMES.len) self.radial_pad_hold_index = DEFAULT_RADIAL_PAD_HOLD_INDEX;
	usz[1] held_button = { self.radial_pad_hold_index };
	self.radial_pad_gear_index = free_binding_index(self.radial_pad_gear_index, DEFAULT_RADIAL_PAD_GEAR_INDEX, &held_button, PAD_BUTTON_NAMES.len);
	usz[2] taken_buttons = { self.radial_pad_hold_index, self.radial_pad_gear_index };
	self.radial_pad_items_index = free_binding_index(self.radial_pad_items_index, DEFAULT_RADIAL_PAD_ITEMS_INDEX, &taken_buttons, PAD_BUTTON_NAMES.len);
}

<* `wanted` when it is below `count` and not in `taken`; else `fallback` when that isn't taken; else the first free
   index (0 if every one is taken, which the lists' lengths make impossible). *>
fn usz free_binding_index(usz wanted, usz fallback, usz[] taken, usz count) @local
{
	if (wanted < count && !index_is_taken(wanted, taken)) return wanted;
	if (fallback < count && !index_is_taken(fallback, taken)) return fallback;
	for (usz index = 0; index < count; index++)
	{
		if (!index_is_taken(index, taken)) return index;
	}
	return 0;
}

fn bool index_is_taken(usz index, usz[] taken) @local
{
	foreach (taken_index : taken) if (taken_index == index) return true;
	return false;
}

<* The index of button `name` in `PAD_BUTTON_NAMES` (any case); NOT_FOUND otherwise. *>
fn usz? pad_button_index_of(String name)
{
	foreach (index, known : PAD_BUTTON_NAMES)
	{
		if (equal_ignoring_ascii_case(known.str_view(), name.trim(" \t"))) return (usz)index;
	}
	return NOT_FOUND~;
}

<* The name of a radial menu key (`HOTKEY_NAMES`) or button (`PAD_BUTTON_NAMES`); the first for an index out of range. *>
fn ZString radial_key_name(usz index) => HOTKEY_NAMES[index < HOTKEY_NAMES.len ? index : 0];
fn ZString pad_button_name(usz index) => PAD_BUTTON_NAMES[index < PAD_BUTTON_NAMES.len ? index : 0];

<* The index of key `name` in `HOTKEY_NAMES` (any case); NOT_FOUND otherwise (Insert and Esc are never found). *>
fn usz? hotkey_index_of(String name)
{
	foreach (index, known : HOTKEY_NAMES)
	{
		if (equal_ignoring_ascii_case(known.str_view(), name)) return (usz)index;
	}
	return NOT_FOUND~;
}

<* Zig's `std.ascii.eqlIgnoreCase`: same length, and the same bytes once ASCII letters are lower-cased. *>
fn bool equal_ignoring_ascii_case(String left, String right) @local
{
	if (left.len != right.len) return false;
	foreach (index, c : left)
	{
		if (ascii_lower(c) != ascii_lower(right[index])) return false;
	}
	return true;
}

fn char ascii_lower(char c) @local => c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;

// Why a key can't be the overlay's, for the window's error box (core/error_messages explains each; the names are the
// ones it looks up). Zig: `HotkeyRefusal`.
<* Insert or Esc: they open Longshot's own in-game menu *>
excuse OVERLAY_KEY_OPENS_LONGSHOT_MENU;
<* the overlay's other key is that key already *>
excuse OVERLAY_KEYS_THE_SAME;
<* not a key the overlay can use (not one of `HOTKEY_NAMES`) *>
excuse OVERLAY_KEY_UNKNOWN;

<* A key the overlay can use, and what the player is told about it ("" when nothing). *>
struct AcceptedHotkey
{
	usz index;
	<* a key Longshot also uses: what happens when it is pressed; "" for a key only the overlay uses *>
	String warning;
}

<*
 Can key `name` be one of the overlay's two keys while the other one is `other_hotkey_index` (into `HOTKEY_NAMES`)?
 Refused: Longshot's menu keys (Insert, Esc), the other key, and names that aren't keys. Accepted with a warning: keys
 Longshot also uses (F1, F8, F11).
*>
fn AcceptedHotkey? check_hotkey_choice(String name, usz other_hotkey_index)
{
	String trimmed_name = name.trim(" \t");
	foreach (menu_key_name : LONGSHOT_MENU_KEY_NAMES)
	{
		if (equal_ignoring_ascii_case(trimmed_name, menu_key_name)) return OVERLAY_KEY_OPENS_LONGSHOT_MENU~;
	}
	usz? index = hotkey_index_of(trimmed_name);
	if (catch index) return OVERLAY_KEY_UNKNOWN~;
	if (index == other_hotkey_index) return OVERLAY_KEYS_THE_SAME~;
	foreach (shared_key : LONGSHOT_SHARED_KEYS)
	{
		if (equal_ignoring_ascii_case(trimmed_name, shared_key.name)) return { .index = index, .warning = shared_key.warning };
	}
	return { .index = index, .warning = "" };
}

<* Which of the two keys. *>
enum HotkeySlot : char
{
	<* shows and hides the Checks and Items windows *>
	TRACKERS,
	<* shows and hides the Goggles of Truth bar and the Settings window *>
	MENU,
}

<* What `with_hotkey` gives: the changed settings and the warning for the key ("" when none). *>
struct HotkeyChange
{
	OverlaySettings settings;
	String warning;
}

<*
 These settings with key `slot` set to `name`, when `check_hotkey_choice` accepts it (the warning is returned with
 it); a refusal (unchanged settings) otherwise.
*>
fn HotkeyChange? OverlaySettings.with_hotkey(self, HotkeySlot slot, String name)
{
	usz other_hotkey_index = slot == TRACKERS ? self.menu_hotkey_index : self.hotkey_index;
	AcceptedHotkey accepted = check_hotkey_choice(name, other_hotkey_index)!;
	OverlaySettings changed = self;
	switch (slot)
	{
		case TRACKERS: changed.hotkey_index = accepted.index;
		case MENU: changed.menu_hotkey_index = accepted.index;
	}
	return { .settings = changed, .warning = accepted.warning };
}

<* The name of key `slot` ("Home"); the first key for an index out of range. *>
fn ZString OverlaySettings.hotkey_name(self, HotkeySlot slot)
{
	usz index = slot == TRACKERS ? self.hotkey_index : self.menu_hotkey_index;
	return HOTKEY_NAMES[index < HOTKEY_NAMES.len ? index : 0];
}

<* overlay_settings.toml's text, in `allocator` (the caller frees it). *>
fn DString OverlaySettings.to_text(self, Allocator allocator)
{
	DString text;
	text.init(allocator, 1024);
	text.append("# The Goggles of Truth in-game overlay's settings (its Settings window and the randomizer's Checklist tab write this file).\n\n[overlay]\n");
	text.appendf("# the keys can be: %s", HOTKEY_NAMES[0]);
	foreach (name : HOTKEY_NAMES[1..]) text.appendf(", %s", name);
	text.append("\n# (not Insert or Esc: they open Longshot's own menu)");
	text.appendf("\n# shows and hides the Checks and Items windows\nhotkey = \"%s\"\n", self.hotkey_name(TRACKERS));
	text.appendf("# shows and hides the Goggles of Truth bar and the Settings window\nmenu_hotkey = \"%s\"\n", self.hotkey_name(MENU));
	text.appendf("show_checks_window = %s\n", bool_text(self.show_checks_window));
	text.appendf("show_items_window = %s\n", bool_text(self.show_items_window));
	// why only when hidden: the Notes window is new in 0.9.0, and a file with it shown reads (and is written) the same
	// as the Zig reference's, whose tests compare the files byte for byte
	if (!self.show_notes_window) text.append("show_notes_window = false\n");
	// the same for the Map window (in development), written only when it is on
	if (self.show_map_window) text.append("# the Map window\nshow_map_window = true\n");
	// written only when on, as show_map_window: a file with the default reads (and is written) as before
	if (self.hide_window_headers) text.append("# the Checks, Items, Notes and Map windows have no tab bar\nhide_window_headers = true\n");
	if (self.lock_windows) text.append("# the Checks, Items, Notes and Map windows can't be moved, docked or undocked\nlock_windows = true\n");
	// the radial menu (0.9.2, experimental): each line only when it isn't what a file without it reads back as (the
	// defaults, moved off the show/hide keys), as show_map_window: a file with the defaults reads (and is written) the
	// same as the Zig reference's
	OverlaySettings implied = self;
	implied.radial_gear_key_index = DEFAULT_RADIAL_GEAR_KEY_INDEX;
	implied.radial_items_key_index = DEFAULT_RADIAL_ITEMS_KEY_INDEX;
	implied.radial_pad_hold_index = DEFAULT_RADIAL_PAD_HOLD_INDEX;
	implied.radial_pad_gear_index = DEFAULT_RADIAL_PAD_GEAR_INDEX;
	implied.radial_pad_items_index = DEFAULT_RADIAL_PAD_ITEMS_INDEX;
	implied.separate_radial_menu_bindings();
	if (self.radial_menu_enabled) text.append("# the equipment radial menu (experimental; works only with Longshot)\nradial_menu = true\n");
	if (self.radial_gear_key_index != implied.radial_gear_key_index) text.appendf("radial_gear_key = \"%s\"\n", radial_key_name(self.radial_gear_key_index));
	if (self.radial_items_key_index != implied.radial_items_key_index) text.appendf("radial_items_key = \"%s\"\n", radial_key_name(self.radial_items_key_index));
	if (self.radial_pad_hold_index != implied.radial_pad_hold_index) text.appendf("radial_pad_hold = \"%s\"\n", pad_button_name(self.radial_pad_hold_index));
	if (self.radial_pad_gear_index != implied.radial_pad_gear_index) text.appendf("radial_pad_gear = \"%s\"\n", pad_button_name(self.radial_pad_gear_index));
	if (self.radial_pad_items_index != implied.radial_pad_items_index) text.appendf("radial_pad_items = \"%s\"\n", pad_button_name(self.radial_pad_items_index));
	text.appendf("visible_at_start = %s\n", bool_text(self.visible_at_start));
	text.appendf("# a window dragged past the game window's edge becomes a window of its own\nwindows_leave_game = %s\n", bool_text(self.windows_leave_game));
	text.append("icon_size = ");
	// Zig: `{d}` of @round(icon_size): the shortest digits, in plain decimal notation
	append_zig_f32_decimal(&text, (float)math::round(self.icon_size), -1);
	text.append("\n# how solid the windows' backgrounds are: 0.2 (see-through) to 1 (solid)\nwindow_opacity = ");
	append_zig_f32_decimal(&text, self.window_opacity, 2);
	text.append("\n");
	// the Map window's icon size, written only when changed: like show_map_window, so a file with the default reads
	// (and is written) the same as the Zig reference's
	if (self.map_icon_scale != DEFAULT_MAP_ICON_SCALE)
	{
		text.append("# the Map window's icons: 1 (fits the map) to 6 times that\nmap_icon_scale = ");
		append_zig_f32_decimal(&text, self.map_icon_scale, 2);
		text.append("\n");
	}
	// the look, written only when it isn't the default (Hyrulian), for the same reason
	if (self.theme_index != DEFAULT_THEME_INDEX && self.theme_index < OVERLAY_THEMES.len)
	{
		text.append("# the overlay's look:");
		foreach (index, theme : OVERLAY_THEMES) text.appendf("%s %s", index == 0 ? "" : ",", theme.value);
		text.appendf("\ntheme = \"%s\"\n", self.theme_value());
	}
	return text;
}

fn String bool_text(bool value) @local => value ? "true" : "false";

<*
 An f32 as Zig's `{d}` (`precision` < 0) or `{d:.N}` (`precision` = N) prints it (std.fmt.float, Zig 0.17.1):
 the shortest digits that read back as the same f32 (Ryu), then, with a precision, those digits rounded at that
 decimal place by looking at the one digit after it only (5 and up rounds up), and the result in plain decimal
 notation padded with zeros to the precision. This is not C's printf: 0.835f32 (0.83499997...) prints "0.84", since
 its shortest digits are 835. "nan", "-nan", "inf", "-inf" for the special values; "-0" keeps its sign. (Zig's
 "9999 -> 10000" step never fires: its isPowerOf10 is true only for 0. Kept as written. Public for the tests.)

 The shortest digits: the first count from 1 to 9 whose correctly rounded "%.*e" reads back as the same f32, which
 is the shortest form Ryu finds and the closest of that length.
*>
fn void append_zig_f32_decimal(DString* out, float value, int precision)
{
	bool negative = bitcast(value, uint) >> 31 != 0;
	if ((bitcast(value, uint) & 0x7F80_0000) == 0x7F80_0000)
	{
		// the sign is printed for NaN too ("-nan")
		if (negative) out.append_char('-');
		out.append(value != value ? "nan" : "inf");
		return;
	}
	// the shortest digits as mantissa * 10^exponent (Zig's FloatDecimal)
	ulong mantissa = 0;
	long exponent = 0;
	if (value != 0)
	{
		char[48] scientific_buffer;
		ZString scientific;
		for (CInt significant_digits = 1; significant_digits <= 9; significant_digits++)
		{
			libc::snprintf(&scientific_buffer, scientific_buffer.len, "%.*e", significant_digits - 1, (double)value);
			scientific = (ZString)&scientific_buffer;
			if (libc::strtof(scientific, null) == value) break;
		}
		String scientific_text = scientific.str_view();
		usz index = scientific_text[0] == '-' ? 1 : 0;
		long digit_count = 0;
		while (scientific_text[index] != 'e')
		{
			if (scientific_text[index] != '.')
			{
				mantissa = mantissa * 10 + (ulong)(scientific_text[index] - '0');
				digit_count++;
			}
			index++;
		}
		index++;
		bool negative_exponent = scientific_text[index] == '-';
		index++;
		long written_exponent = 0;
		while (index < scientific_text.len) written_exponent = written_exponent * 10 + (long)(scientific_text[index++] - '0');
		if (negative_exponent) written_exponent = -written_exponent;
		// d.ddd e X is dddd * 10^(X - (count - 1)); Ryu strips the trailing zeros
		exponent = written_exponent - (digit_count - 1);
		while (mantissa != 0 && mantissa % 10 == 0)
		{
			mantissa /= 10;
			exponent++;
		}
	}

	// Zig's `round` (mode .decimal)
	if (precision >= 0)
	{
		long digit_length = decimal_length(mantissa);
		long round_digit = 0;
		if (exponent > 0)
		{
			round_digit = (digit_length - 1) + precision + exponent;
		}
		else
		{
			long min_exp_required = -exponent;
			if (precision + digit_length > min_exp_required) round_digit = precision + digit_length - min_exp_required;
		}
		if (round_digit < digit_length)
		{
			for (long i = round_digit + 1; i < digit_length; i++)
			{
				mantissa /= 10;
				exponent++;
			}
			if (mantissa % 10 >= 5)
			{
				mantissa /= 10;
				mantissa++;
				exponent++;
				// e.g. 9999 -> 10000
				if (is_power_of_ten(mantissa))
				{
					mantissa /= 10;
					exponent++;
				}
			}
		}
	}

	// Zig's `formatDecimal`
	char[24] digits;
	long digit_length = decimal_length(mantissa);
	ulong remaining = mantissa;
	for (long i = digit_length - 1; i >= 0; i--)
	{
		digits[i] = (char)('0' + remaining % 10);
		remaining /= 10;
	}
	if (negative) out.append_char('-');
	long point_offset = exponent + digit_length;
	if (point_offset <= 0)
	{
		// 0.000001234
		out.append("0.");
		long written_after_point = -point_offset + digit_length;
		for (long i = 0; i < -point_offset; i++) out.append_char('0');
		out.append((String)digits[:digit_length]);
		if (precision >= 0)
		{
			if (precision > written_after_point)
			{
				for (long i = written_after_point; i < precision; i++) out.append_char('0');
			}
			else
			{
				// Zig moves its end back to the precision (dropping digits past it, and the point for precision 0)
				out.chop((usz)((long)out.len() - (written_after_point - precision) - (precision == 0 ? 1 : 0)));
			}
		}
	}
	else if (point_offset >= digit_length)
	{
		// 123456000
		out.append((String)digits[:digit_length]);
		for (long i = digit_length; i < point_offset; i++) out.append_char('0');
		if (precision > 0)
		{
			out.append_char('.');
			for (long i = 0; i < precision; i++) out.append_char('0');
		}
	}
	else
	{
		// 12345.6789
		out.append((String)digits[:point_offset]);
		out.append_char('.');
		out.append((String)digits[point_offset:digit_length - point_offset]);
		if (precision >= 0)
		{
			long written_after_point = digit_length - point_offset;
			if (precision > written_after_point)
			{
				for (long i = written_after_point; i < precision; i++) out.append_char('0');
			}
			else
			{
				out.chop((usz)((long)out.len() - (written_after_point - precision) - (precision == 0 ? 1 : 0)));
			}
		}
	}
}

fn long decimal_length(ulong value) @local
{
	long length = 1;
	while (value >= 10)
	{
		value /= 10;
		length++;
	}
	return length;
}

fn bool is_power_of_ten(ulong value) @local
{
	while (value != 0)
	{
		if (value % 10 != 0) return false;
		value /= 10;
	}
	return true;
}
