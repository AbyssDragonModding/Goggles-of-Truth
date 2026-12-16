// goggles::settings::settings (from src/settings/settings.zig, Zig 0.8.9).
//
// Setting definitions (shared by the window, the command-line tool and the settings string), presets, the settings
// string, and the test-status badges.
//
// The table itself is in table.c3 (SPECS, PRESETS). A setting's value is a SettingValue; choice values always point
// at the option text in the table, so a Settings struct never owns memory except its lists (Excluded Locations,
// Item Restrictions, Starting Inventory), which point at memory their owner keeps (the window's list, or the
// generation's allocator).
//
// The settings string (to_string) goes into every seed's random stream and spoiler log, so it is written exactly as
// the Zig build wrote it: the settings that differ from the defaults as sorted compact JSON (Python json.dumps style,
// ASCII only), zlib-compressed by goggles::formats::flate (a bit-exact port of Zig's std.compress.flate at `.best`)
// and URL-safe base64 without padding.
module goggles::settings::settings;
import goggles::settings::table;
import goggles::formats::flate;
import std::collections::list;
import std::sort;

<* A settings string that isn't valid base64, zlib or JSON (Zig: error.InvalidString). *>
excuse INVALID_STRING;
<* No setting has that name (Zig: keyByName returned null). *>
excuse UNKNOWN_SETTING;
<* The value isn't allowed for the setting (Zig: checkInput returned null). *>
excuse VALUE_NOT_ALLOWED;
<* No preset has that name, or the settings match no preset (Zig: findPreset / matchingPreset returned null). *>
excuse NO_SUCH_PRESET;
<* Not a "Location | Item" entry (Zig: parseItemRestriction returned null). *>
excuse NOT_AN_ITEM_RESTRICTION;
<* A merged setting name with no setting it went into (Zig: mergedInto returned null). *>
excuse NOT_MERGED;

enum SettingKind : char
{
	BOOLEAN,
	CHOICE,
	INT,
	LIST,
}

struct SettingOption
{
	String value;
	String label;
}

<*
 A setting's value (Zig: the tagged union `Value`): `kind` says which field holds it. Zig's `int` field is
 `integer` (`int` is a C3 type name).
*>
struct SettingValue
{
	SettingKind kind;
	union
	{
		bool boolean;
		String choice;
		long integer;
		String[] list;
	}
}

fn SettingValue boolean_value(bool value) => { .kind = BOOLEAN, .boolean = value };
fn SettingValue choice_value(String value) => { .kind = CHOICE, .choice = value };
fn SettingValue int_value(long value) => { .kind = INT, .integer = value };
fn SettingValue list_value(String[] value) => { .kind = LIST, .list = value };

<* Same kind and same value (lists: same strings in the same order). Zig: Value.eql. *>
fn bool SettingValue.equals(self, SettingValue other)
{
	if (self.kind != other.kind) return false;
	switch (self.kind)
	{
		case BOOLEAN: return self.boolean == other.boolean;
		case CHOICE: return mem::equals(self.choice, other.choice);
		case INT: return self.integer == other.integer;
		case LIST: return lists_equal(self.list, other.list);
	}
}

fn bool lists_equal(String[] a, String[] b) @private
{
	if (a.len != b.len) return false;
	foreach (index, text : a) if (!mem::equals(text, b[index])) return false;
	return true;
}

<*
 One setting of the table (Zig: Spec). C3 has no field defaults, so the table writes `has_own_status_badge` for every
 setting; `options` is empty and `min`/`max` are 0 when Zig leaves them out.
*>
struct SettingSpec
{
	SettingKey key;
	String tab;
	String group;
	String label;
	SettingKind kind;
	SettingOption[] options;
	long min;
	long max;
	<* Zig: `default` (a C3 keyword). *>
	SettingValue default_value;
	String tip;
	<*
	 A choice that was an on/off switch before: the options an old false / true means (Death Mountain's Closed /
	 Open), so older settings strings and user_settings.toml still read. Only when `has_from_boolean` (Zig: null).
	*>
	String[2] from_boolean;
	bool has_from_boolean;
	<*
	 The setting changes the game's code (a patch in the seed's exefs folder) rather than its data files: the window
	 shows the "exeFS change" badge (EXEFS_BADGE_WIDGET) beside its status badge.
	*>
	bool changes_game_code;
	<*
	 false: the setting's row shows no status badge of its own, because the switch sits in another setting's row as
	 part of it (the Rainbow Bridge's Random Medallion / Token Count beside the count it picks).
	*>
	bool has_own_status_badge;
	<*
	 The label its row shows on the page, when that differs from `label` (empty: `label`, without its status note): a
	 shorter text where the row has no room. `label` stays the setting's name everywhere else (user_settings.toml, the
	 Test Seeds tab, the spoiler log). src/ui/pagecheck.c3 checks the row against this one.
	*>
	String page_label;
}

<* The option `value`, as the table's own text (so it outlives any input). Zig: Spec.option. *>
fn SettingOption? SettingSpec.option(&self, String value)
{
	foreach (candidate : self.options)
	{
		if (mem::equals(candidate.value, value)) return candidate;
	}
	return VALUE_NOT_ALLOWED~;
}

<* The index of option `value`. Zig: Spec.optionIndex. *>
fn usz? SettingSpec.option_index(&self, String value)
{
	foreach (usz index, candidate : self.options)
	{
		if (mem::equals(candidate.value, value)) return index;
	}
	return VALUE_NOT_ALLOWED~;
}

<* Zig: KeyValue. *>
struct SettingKeyValue
{
	SettingKey key;
	SettingValue value;
}

struct Preset
{
	String name;
	String tip;
	SettingKeyValue[] values;
	<*
	 Choosing the preset in the window also turns on the Cosmetics section's "New Navi and tunic colors for every
	 seed": each Generate then rolls new Navi and tunic colors. Cosmetics aren't settings (settings/cosmetics says
	 why), so this changes how the seed looks, never where items are.
	*>
	bool new_navi_and_tunic_colors_each_seed;
}

<* The table entry of `key` (Zig: spec). *>
fn SettingSpec* spec(SettingKey key) => &table::SPECS[key.ordinal];

<* The setting named `name` (as in user_settings.toml and the settings string). Zig: keyByName. *>
fn SettingKey? key_by_name(String name)
{
	foreach (usz index, key_name : table::KEY_NAMES)
	{
		if (mem::equals(key_name, name)) return SettingKey::from_ordinal(index);
	}
	return UNKNOWN_SETTING~;
}

<* Settings that were renamed (old name, new name). Zig: renamed. *>
const String[2][1] RENAMED = { { "free_bombs", "bag_bombs_no_bracelet" } };
<*
 Settings now part of every seed. cache_files (Cache Compressed Files, 0.7.2) is always on since 0.7.3: an old
 user_settings.toml line is ignored. progressive_items (Progressive Items, 0.8.0) is always on since 0.8.3, now that
 progressive items can lie on the ground and be sold (generator/progressive_pickups): an old settings string or file
 with it off is read as on. create_spoiler (Create Spoiler Log) and per_seed_saves (Per-Seed Saves) are always on
 since 0.8.6: every seed writes its spoiler log and keeps its own save slots; an old user_settings.toml line with them
 off is ignored. Zig: built_in.
*>
const String[5] BUILT_IN = { "skip_saria_intro", "cache_files", "progressive_items", "create_spoiler", "per_seed_saves" };
<* Settings that were removed. Zig: removed. *>
const String[1] REMOVED = { "unrestricted_items" };

<*
 Settings merged into another (old name, new name): an old settings string or file with the old one on turns the new
 one on. Skip Area Intro Cutscenes (skip_area_intros) is part of Skip Cutscenes since 0.8.0. Zig: merged.
*>
const String[2][1] MERGED = { { "skip_area_intros", "skip_story_scenes" } };

<* The setting `name` was merged into (MERGED). Zig: mergedInto. *>
fn SettingKey? merged_into(String name)
{
	foreach (pair : MERGED)
	{
		if (mem::equals(pair[0], name)) return key_by_name(pair[1]);
	}
	return NOT_MERGED~;
}

<* Turns on each setting an old, merged setting that was on went into (`merged_on`: the merged settings seen on). *>
fn void apply_merged(Settings* settings, SettingKey[] merged_on)
{
	foreach (key : merged_on) settings.set(key, boolean_value(true));
}

<* The current name of a setting that may have been renamed. Zig: currentName. *>
fn String current_name(String name)
{
	foreach (pair : RENAMED)
	{
		if (mem::equals(pair[0], name)) return pair[1];
	}
	return name;
}

<* A setting name that is built in or removed now. Zig: isRetired. *>
fn bool is_retired(String name)
{
	foreach (retired : BUILT_IN) if (mem::equals(retired, name)) return true;
	foreach (retired : REMOVED) if (mem::equals(retired, name)) return true;
	return false;
}

<* One seed's settings. *>
struct Settings
{
	SettingValue[table::KEY_COUNT] values;
}

<* Every setting at its default. *>
fn Settings defaults()
{
	Settings defaults_of_table;
	foreach (usz index, setting : table::SPECS) defaults_of_table.values[index] = setting.default_value;
	return defaults_of_table;
}

fn SettingValue Settings.get(&self, SettingKey key) => self.values[key.ordinal];

fn void Settings.set(&self, SettingKey key, SettingValue value)
{
	self.values[key.ordinal] = value;
}

<* A switch's value (false when the setting isn't a switch). *>
fn bool Settings.flag(&self, SettingKey key)
{
	SettingValue value = self.get(key);
	return value.kind == BOOLEAN ? value.boolean : false;
}

<* A choice's value ("" when the setting isn't a choice). *>
fn String Settings.choice(&self, SettingKey key)
{
	SettingValue value = self.get(key);
	return value.kind == CHOICE ? value.choice : "";
}

<* True when choice setting `key` is `value`. *>
fn bool Settings.is(&self, SettingKey key, String value) => mem::equals(self.choice(key), value);

<* A number's value (0 when the setting isn't a number). Zig: int. *>
fn long Settings.integer(&self, SettingKey key)
{
	SettingValue value = self.get(key);
	return value.kind == INT ? value.integer : 0;
}

fn String[] Settings.list(&self, SettingKey key)
{
	SettingValue value = self.get(key);
	return value.kind == LIST ? value.list : {};
}

<* Starting Inventory: entry ids, one per copy (startinventory.c3). *>
fn String[] Settings.starting_inventory(&self) => self.list(STARTING_INVENTORY);

fn String[] Settings.excluded(&self) => self.list(EXCLUDED_LOCATIONS);

<* Item Restrictions: "Location | Item" entries (parse_item_restriction reads one). *>
fn String[] Settings.item_restrictions(&self) => self.list(ITEM_RESTRICTIONS);

fn bool Settings.is_excluded(&self, String name)
{
	foreach (excluded_name : self.excluded()) if (mem::equals(excluded_name, name)) return true;
	return false;
}

<* One Item Restrictions entry: `item` is never placed at `location` (both as the spoiler log names them). *>
struct ItemRestriction
{
	String location;
	String item;
}

<*
 The separator of an Item Restrictions entry ("LW Deku Scrub Nut Upgrade | Bomb Bag"). Why '|': no location or item
 name uses it, while '@' is in own-dungeon item keys and '=' separates test placements.
*>
const char ITEM_RESTRICTION_SEPARATOR = '|';

fn String trim_chars(String text, String characters) @private
{
	usz start = 0;
	usz end = text.len;
	while (start < end && contains_byte(characters, text[start])) start++;
	while (end > start && contains_byte(characters, text[end - 1])) end--;
	return text[start:end - start];
}

fn bool contains_byte(String characters, char byte) @private
{
	foreach (c : characters) if (c == byte) return true;
	return false;
}

<* "Location | Item" -> its two names (trimmed, pointing into `entry`). Zig: parseItemRestriction. *>
fn ItemRestriction? parse_item_restriction(String entry)
{
	sz? separator_at = entry.index_of_char(ITEM_RESTRICTION_SEPARATOR);
	if (catch separator_at) return NOT_AN_ITEM_RESTRICTION~;
	String location = trim_chars(entry[:separator_at], " \t");
	String item = trim_chars(entry[separator_at + 1..], " \t");
	if (location.len == 0 || item.len == 0 || contains_byte(item, ITEM_RESTRICTION_SEPARATOR))
	{
		return NOT_AN_ITEM_RESTRICTION~;
	}
	return { .location = location, .item = item };
}

<* The entry text of a restriction, allocated with `allocator`. Zig: formatItemRestriction. *>
fn String format_item_restriction(Allocator allocator, ItemRestriction restriction)
{
	return string::format(allocator, "%s %c %s", restriction.location, ITEM_RESTRICTION_SEPARATOR, restriction.item);
}

// ------------------------------------------------------------------------------------- values from outside

enum InputKind : char
{
	BOOLEAN,
	INT,
	STRING,
	LIST,
	<* Anything else (a float, a table, a mixed list): never valid. *>
	OTHER,
}

<* A value read from user_settings.toml or the settings string's JSON, before it is checked. Zig: Input. *>
struct SettingInput
{
	InputKind kind;
	union
	{
		bool boolean;
		long integer;
		String string;
		String[] list;
	}
}

<*
 The checked value of `input` for setting `key` (VALUE_NOT_ALLOWED when it isn't allowed). Choice values are
 returned as the table's own text; a list keeps pointing at the input's strings. Zig: checkInput.
*>
fn SettingValue? check_input(SettingKey key, SettingInput input)
{
	SettingSpec* setting = spec(key);
	switch (setting.kind)
	{
		case BOOLEAN:
			if (input.kind != BOOLEAN) return VALUE_NOT_ALLOWED~;
			return boolean_value(input.boolean);
		case CHOICE:
			if (input.kind == BOOLEAN)
			{
				if (!setting.has_from_boolean) return VALUE_NOT_ALLOWED~;
				return choice_value(setting.from_boolean[input.boolean ? 1 : 0]);
			}
			if (input.kind != STRING) return VALUE_NOT_ALLOWED~;
			SettingOption option = setting.option(input.string)!;
			return choice_value(option.value);
		case INT:
			if (input.kind != INT) return VALUE_NOT_ALLOWED~;
			if (input.integer < setting.min || input.integer > setting.max) return VALUE_NOT_ALLOWED~;
			return int_value(input.integer);
		case LIST:
			if (input.kind != LIST) return VALUE_NOT_ALLOWED~;
			return list_value(input.list);
	}
}

<*
 Applies an older settings file's quirks: before 0.5.0's price settings the scrub setting held the price ("off",
 "low", "regular", "random"). Returns true when `input` was such a value (and was applied). Zig: applyLegacyScrubs.
*>
fn bool apply_legacy_scrubs(Settings* settings, SettingInput input, bool scrub_prices_given)
{
	if (input.kind != STRING) return false;
	String old = input.string;
	String[4] known = { "off", "low", "regular", "random" };
	foreach (known_value : known)
	{
		if (mem::equals(known_value, old))
		{
			bool was_on = !mem::equals(old, "off");
			settings.set(SHUFFLE_SCRUBS, boolean_value(was_on));
			if (was_on && !scrub_prices_given)
			{
				if (try option = spec(SCRUB_PRICES).option(old)) settings.set(SCRUB_PRICES, choice_value(option.value));
			}
			return true;
		}
	}
	return false;
}

// ------------------------------------------------------------------------------------------------- presets

fn Preset*? find_preset(String name)
{
	foreach (&preset : table::PRESETS)
	{
		if (mem::equals(preset.name, name)) return preset;
	}
	return NO_SUCH_PRESET~;
}

<* `settings` with `preset` applied (Excluded Locations, Item Restrictions and the title subtitle are kept). *>
fn Settings apply_preset(Settings settings, Preset* preset)
{
	Settings out = settings;
	foreach (key_value : preset.values) out.set(key_value.key, key_value.value);
	return out;
}

<*
 The settings a preset leaves alone: they decide what is excluded and where and how things are written, not how the
 seed plays. Zig: non_gameplay_keys.
*>
const SettingKey[3] NON_GAMEPLAY_KEYS = { EXCLUDED_LOCATIONS, ITEM_RESTRICTIONS, TITLE_SUBTITLE };

fn bool is_gameplay_key(SettingKey key)
{
	foreach (non_gameplay : NON_GAMEPLAY_KEYS) if (non_gameplay == key) return false;
	return true;
}

<* `settings` with every gameplay setting taken from `source` (a saved custom preset); the others are kept. *>
fn Settings apply_gameplay_settings(Settings settings, Settings* source)
{
	Settings out = settings;
	foreach (setting : table::SPECS)
	{
		SettingKey key = setting.key;
		if (is_gameplay_key(key)) out.set(key, source.get(key));
	}
	return out;
}

<* Whether two settings play the same: every gameplay setting is equal. *>
fn bool same_gameplay_settings(Settings* a, Settings* b)
{
	foreach (setting : table::SPECS)
	{
		SettingKey key = setting.key;
		if (is_gameplay_key(key) && !a.get(key).equals(b.get(key))) return false;
	}
	return true;
}

<* Name of the preset `settings` matches exactly (NO_SUCH_PRESET: custom). Zig: matchingPreset. *>
fn String? matching_preset(Settings* settings) => matching_preset_among(settings, &table::PRESETS);

<* Name of the first of `presets` that `settings` matches exactly (NO_SUCH_PRESET: none). *>
fn String? matching_preset_among(Settings* settings, Preset[] presets)
{
	foreach (preset : presets)
	{
		bool all_match = true;
		foreach (key_value : preset.values)
		{
			if (!settings.get(key_value.key).equals(key_value.value))
			{
				all_match = false;
				break;
			}
		}
		if (all_match) return preset.name;
	}
	return NO_SUCH_PRESET~;
}

// ---------------------------------------------------------------------------------------------- test status

<*
 A setting's state, shown as a badge in the window. (The 0.8.0 "new feature" state and its label note are gone: its
 badge widget became the "exeFS change" badge, SettingSpec.changes_game_code.) Zig: Status.
*>
enum SettingStatus : char
{
	STABLE,
	TESTING,
	EXPERIMENTAL,
}

<*
 The badge of src/ui/widgets.xml the window shows beside the status badge of a setting that changes the game's code
 (SettingSpec.changes_game_code). Not a status: such a setting has its status badge as well.
*>
const String EXEFS_BADGE_WIDGET = "ExeFsBadge";

struct SplitStatus
{
	String text;
	SettingStatus status;
}

<* Zig std.ascii.findIgnoreCase != null: `needle` occurs in `haystack`, ignoring ASCII case. *>
fn bool contains_ignore_case(String haystack, String needle) @private
{
	if (needle.len > haystack.len) return false;
	for (usz start = 0; start + needle.len <= haystack.len; start++)
	{
		bool same = true;
		for (usz k = 0; k < needle.len; k++)
		{
			if (ascii::to_lower(haystack[start + k]) != ascii::to_lower(needle[k]))
			{
				same = false;
				break;
			}
		}
		if (same) return true;
	}
	return false;
}

fn bool is_status_note(String text) @private
{
	return contains_ignore_case(text, "experimental") || contains_ignore_case(text, "testing")
		|| contains_ignore_case(text, "not working");
}

<* Zig std.ascii.isWhitespace: space, tab, line feed, carriage return, vertical tab, form feed. *>
fn bool is_ascii_whitespace(char c) @private => c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == 0x0B || c == 0x0C;

<* A bounded append (Zig's appendBounded: what doesn't fit is dropped). *>
macro void append_bounded(char[] buffer, usz* length, char byte) @private
{
	if (*length < buffer.len) buffer[(*length)++] = byte;
}

<*
 "Skip Area Intro Cutscenes" and TESTING for "Skip Area Intro Cutscenes (needs further testing)".
 "testing" anywhere in a note means In Testing (partly confirmed in-game); otherwise "experimental" or "not working"
 means Experimental; no such note means Stable. A note inside other text ("Remove (replaced by junk, experimental)")
 keeps the rest: "Remove (replaced by junk)". The text is written into `buffer` (what doesn't fit is dropped).
 Zig: splitStatus.
*>
fn SplitStatus split_status(char[] buffer, String text)
{
	SettingStatus status = STABLE;
	usz length = 0;
	usz i = 0;
	while (i < text.len)
	{
		// A "(...)" without nested parentheses whose inside names a status.
		if (text[i] == '(')
		{
			usz close = i + 1;
			while (close < text.len && text[close] != '(' && text[close] != ')') close++;
			if (close < text.len && text[close] == ')' && is_status_note(text[i + 1:close - i - 1]))
			{
				String note = text[i + 1:close - i - 1];
				if (contains_ignore_case(note, "testing"))
				{
					status = TESTING;
				}
				else if (status == STABLE)
				{
					status = EXPERIMENTAL;
				}
				// Drop the whitespace before the note.
				while (length > 0 && is_ascii_whitespace(buffer[length - 1])) length--;
				// Keep the note's parts that aren't status words.
				usz kept = 0;
				usz part_start = 0;
				while (true)
				{
					usz part_end = part_start;
					while (part_end < note.len && note[part_end] != ',') part_end++;
					String part = note[part_start:part_end - part_start];
					if (!is_status_note(part))
					{
						foreach (c : kept == 0 ? " (" : ", ") append_bounded(buffer, &length, c);
						foreach (c : trim_chars(part, " \t")) append_bounded(buffer, &length, c);
						kept++;
					}
					if (part_end == note.len) break;
					part_start = part_end + 1;
				}
				if (kept > 0) append_bounded(buffer, &length, ')');
				i = close + 1;
				continue;
			}
		}
		append_bounded(buffer, &length, text[i]);
		i++;
	}
	return { .text = trim_chars((String)buffer[:length], " \t\n"), .status = status };
}

<*
 The status badge widget of src/ui/widgets.xml for `status` (the window shows it beside each setting; the page check
 test, src/ui/pagecheck, checks each row has the right one). Zig: badgeWidgetName.
*>
fn String badge_widget_name(SettingStatus status)
{
	switch (status)
	{
		case STABLE: return "StableBadge";
		case TESTING: return "TestingBadge";
		case EXPERIMENTAL: return "ExperimentalBadge";
	}
}

<* The status of setting `key` itself (Zig: settingStatus(key, null)). *>
fn SettingStatus setting_status(SettingKey key)
{
	char[512] buffer;
	return split_status(&buffer, spec(key).label).status;
}

<*
 The status of setting `key` with option `value`: for a choice setting, the option's status when it has a note,
 else the setting's own (Zig: settingStatus(key, value)).
*>
fn SettingStatus setting_option_status(SettingKey key, String value)
{
	char[512] buffer;
	SettingSpec* setting = spec(key);
	SettingStatus own = split_status(&buffer, setting.label).status;
	if (setting.kind == CHOICE)
	{
		String label = "";
		if (try option = setting.option(value)) label = option.label;
		SettingStatus option_status = split_status(&buffer, label).status;
		if (option_status != STABLE) return option_status;
	}
	return own;
}

// ------------------------------------------------------------------------------------------ settings string

<*
 Settings that only decide where and how things are written, not what the seed is: left out of the settings string
 (and so of every seed's random stream). Zig: not_in_string.
*>
const SettingKey[1] NOT_IN_STRING @private = { TITLE_SUBTITLE };

<* `settings` (read from a settings string) with the settings the string leaves out taken from `own`. *>
fn void keep_settings_outside_string(Settings* settings, Settings* own)
{
	foreach (key : NOT_IN_STRING) settings.set(key, own.get(key));
}

const char[16] LOWER_HEX_DIGITS @private = "0123456789abcdef";

fn void append_text(List{char}* out, String text) @private
{
	foreach (c : text) out.push(c);
}

fn void append_unicode_escape(List{char}* out, uint code_unit) @private
{
	append_text(out, "\\u");
	for (int shift = 12; shift >= 0; shift -= 4) out.push(LOWER_HEX_DIGITS[(code_unit >> shift) & 0xF]);
}

<*
 The code point of the UTF-8 sequence starting at `text[at]` and its byte length, or a 0 length when the bytes there
 aren't one valid sequence (Zig's Utf8View.init check: no overlong forms, no surrogates, nothing past U+10FFFF).
*>
fn uint decode_utf8(String text, usz at, usz* length) @private
{
	char lead = text[at];
	*length = 0;
	usz count;
	uint code_point;
	uint minimum;
	switch
	{
		case lead < 0x80:
			*length = 1;
			return lead;
		case (lead & 0xE0) == 0xC0:
			count = 2;
			code_point = lead & 0x1F;
			minimum = 0x80;
		case (lead & 0xF0) == 0xE0:
			count = 3;
			code_point = lead & 0x0F;
			minimum = 0x800;
		case (lead & 0xF8) == 0xF0:
			count = 4;
			code_point = lead & 0x07;
			minimum = 0x10000;
		default:
			return 0;
	}
	if (at + count > text.len) return 0;
	for (usz k = 1; k < count; k++)
	{
		char continuation = text[at + k];
		if ((continuation & 0xC0) != 0x80) return 0;
		code_point = (code_point << 6) | (continuation & 0x3F);
	}
	if (code_point < minimum || code_point > 0x10FFFF || (code_point >= 0xD800 && code_point <= 0xDFFF)) return 0;
	*length = count;
	return code_point;
}

<*
 A JSON string as Python's json.dumps writes it (ASCII only: other characters as \uXXXX, lower-case hex, astral
 ones as surrogate pairs). Zig: writeJsonString. Text that isn't valid UTF-8 is undefined in Zig (an `unreachable`
 in its decoder); here each byte of an invalid sequence is written as \u00XX.
*>
fn void write_json_string(List{char}* out, String text) @private
{
	out.push('"');
	usz at = 0;
	while (at < text.len)
	{
		usz length;
		uint code_point = decode_utf8(text, at, &length);
		if (length == 0)
		{
			append_unicode_escape(out, text[at]);
			at++;
			continue;
		}
		at += length;
		switch (code_point)
		{
			case '"': append_text(out, "\\\"");
			case '\\': append_text(out, "\\\\");
			case '\n': append_text(out, "\\n");
			case '\r': append_text(out, "\\r");
			case '\t': append_text(out, "\\t");
			case 0x08: append_text(out, "\\b");
			case 0x0C: append_text(out, "\\f");
			default:
				if (code_point >= 0x20 && code_point < 0x7F)
				{
					out.push((char)code_point);
				}
				else if (code_point < 0x10000)
				{
					append_unicode_escape(out, code_point);
				}
				else
				{
					uint offset = code_point - 0x10000;
					append_unicode_escape(out, 0xD800 + (offset >> 10));
					append_unicode_escape(out, 0xDC00 + (offset & 0x3FF));
				}
		}
	}
	out.push('"');
}

const String BASE64_URL_ALPHABET @private = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

<* URL-safe base64 without padding (Zig: std.base64.url_safe_no_pad.Encoder). *>
fn String base64_url_encode(Allocator allocator, char[] data) @private
{
	usz full_groups = data.len / 3;
	usz rest = data.len % 3;
	usz size = full_groups * 4 + (rest == 0 ? 0 : rest + 1);
	char[] out = alloc::alloc_array(allocator, char, (sz)size);
	usz at = 0;
	usz k = 0;
	for (; k + 3 <= data.len; k += 3)
	{
		uint group = ((uint)data[k] << 16) | ((uint)data[k + 1] << 8) | data[k + 2];
		out[at++] = BASE64_URL_ALPHABET[(group >> 18) & 63];
		out[at++] = BASE64_URL_ALPHABET[(group >> 12) & 63];
		out[at++] = BASE64_URL_ALPHABET[(group >> 6) & 63];
		out[at++] = BASE64_URL_ALPHABET[group & 63];
	}
	if (rest == 1)
	{
		uint group = (uint)data[k] << 16;
		out[at++] = BASE64_URL_ALPHABET[(group >> 18) & 63];
		out[at++] = BASE64_URL_ALPHABET[(group >> 12) & 63];
	}
	else if (rest == 2)
	{
		uint group = ((uint)data[k] << 16) | ((uint)data[k + 1] << 8);
		out[at++] = BASE64_URL_ALPHABET[(group >> 18) & 63];
		out[at++] = BASE64_URL_ALPHABET[(group >> 12) & 63];
		out[at++] = BASE64_URL_ALPHABET[(group >> 6) & 63];
	}
	return (String)out;
}

<*
 URL-safe base64 without padding, decoded as Zig's url_safe_no_pad.Decoder does: a length of 4n+1, a character
 outside the alphabet (padding included) or non-zero leftover bits is INVALID_STRING.
*>
fn char[]? base64_url_decode(Allocator allocator, String text) @private
{
	if (text.len % 4 == 1) return INVALID_STRING~;
	char[] out = alloc::alloc_array(allocator, char, (sz)(text.len / 4 * 3 + text.len % 4 * 3 / 4));
	defer catch alloc::free(allocator, out);
	usz at = 0;
	uint accumulator = 0;
	uint accumulated_bits = 0;
	foreach (c : text)
	{
		uint digit;
		switch
		{
			case c >= 'A' && c <= 'Z': digit = c - 'A';
			case c >= 'a' && c <= 'z': digit = c - 'a' + 26;
			case c >= '0' && c <= '9': digit = c - '0' + 52;
			case c == '-': digit = 62;
			case c == '_': digit = 63;
			default: return INVALID_STRING~;
		}
		accumulator = ((accumulator << 6) | digit) & 0xFFF;
		accumulated_bits += 6;
		if (accumulated_bits >= 8)
		{
			accumulated_bits -= 8;
			out[at++] = (char)(accumulator >> accumulated_bits);
		}
	}
	if (accumulated_bits > 4 || (accumulator & ((1u << accumulated_bits) - 1)) != 0) return INVALID_STRING~;
	return out;
}

<*
 The settings string: the settings that differ from the defaults, as sorted compact JSON, zlib-compressed
 (flate level BEST) and URL-safe base64 without padding. Allocated with `allocator`. Zig: toString.
*>
fn String to_string(Allocator allocator, Settings* settings) => @pool()
{
	List{SettingKey} keys;
	keys.init(tmem);
	foreach (setting : table::SPECS)
	{
		bool left_out = false;
		foreach (key : NOT_IN_STRING) if (key == setting.key) left_out = true;
		if (left_out) continue;
		if (!settings.get(setting.key).equals(setting.default_value)) keys.push(setting.key);
	}
	// Sorted by name (Zig: std.mem.sort with lessKeyName; the names are unique, so any sort gives this order).
	sort::insertionsort(keys.array_view(), fn int(SettingKey a, SettingKey b) => compare_names(a.name(), b.name()));

	List{char} json;
	json.init(tmem, 256);
	json.push('{');
	foreach (usz index, key : keys)
	{
		if (index > 0) json.push(',');
		write_json_string(&json, key.name());
		json.push(':');
		SettingValue value = settings.get(key);
		switch (value.kind)
		{
			case BOOLEAN: append_text(&json, value.boolean ? "true" : "false");
			case INT: append_text(&json, string::tformat("%d", value.integer));
			case CHOICE: write_json_string(&json, value.choice);
			case LIST:
				json.push('[');
				foreach (usz item_index, item : value.list)
				{
					if (item_index > 0) json.push(',');
					write_json_string(&json, item);
				}
				json.push(']');
		}
	}
	json.push('}');

	char[] compressed = flate::zlib_compress_best(tmem, json.array_view());
	return base64_url_encode(allocator, compressed);
}

<* Byte order of two names (Zig: std.mem.order(u8, a, b)). *>
fn int compare_names(String a, String b) @private
{
	usz shorter = a.len < b.len ? a.len : b.len;
	for (usz k = 0; k < shorter; k++)
	{
		if (a[k] != b[k]) return a[k] < b[k] ? -1 : 1;
	}
	if (a.len == b.len) return 0;
	return a.len < b.len ? -1 : 1;
}

<*
 Reads a settings string. Unknown settings and invalid values are ignored (the defaults stay); the strings of list
 settings are allocated with `allocator` and never freed one by one (use `tmem` or an arena). Zig: fromString.
*>
fn Settings? from_string(Allocator allocator, String text)
{
	String trimmed = trim_chars(text, " \t\r\n");
	// Accept padded and unpadded strings.
	usz unpadded_len = trimmed.len;
	while (unpadded_len > 0 && trimmed[unpadded_len - 1] == '=') unpadded_len--;

	char[]? raw = base64_url_decode(allocator, trimmed[:unpadded_len]);
	if (catch raw) return INVALID_STRING~;
	defer alloc::free(allocator, raw);
	char[]? json = flate::decompress(allocator, raw, ZLIB);
	if (catch json) return INVALID_STRING~;
	defer alloc::free(allocator, json);

	JsonReader reader = { .text = (String)json, .allocator = allocator };
	reader.read_document()!;

	Settings settings = defaults();
	SettingInput legacy_scrubs;
	bool has_legacy_scrubs = false;
	bool scrub_prices_given = false;
	List{SettingKey} merged_on;
	merged_on.init(allocator);
	defer merged_on.free();
	foreach (member : reader.members)
	{
		if (mem::equals(member.name, "scrub_prices")) scrub_prices_given = true;
		String name = current_name(member.name);
		SettingInput input = member.input;
		if (try target = merged_into(name))
		{
			if (input.kind == BOOLEAN && input.boolean) merged_on.push(target);
			continue;
		}
		SettingKey? key = key_by_name(name);
		if (catch key) continue;
		if (key == SHUFFLE_SCRUBS && input.kind == STRING)
		{
			legacy_scrubs = input;
			has_legacy_scrubs = true;
			continue;
		}
		if (try value = check_input(key, input)) settings.set(key, value);
	}
	reader.members.free();
	if (has_legacy_scrubs) apply_legacy_scrubs(&settings, legacy_scrubs, scrub_prices_given);
	// After the rest, so an old setting that was on wins over its new setting's default.
	apply_merged(&settings, merged_on.array_view());
	return settings;
}

// ---------------------------------------------------------------------------------------------- JSON reading
// The settings string's JSON, read as strictly as Zig's std.json.parseFromSlice(std.json.Value, ...) reads it: RFC 8259
// (no trailing commas, no comments, no leading zeros), strings must be valid UTF-8 without control characters and
// without unpaired surrogate escapes, a duplicate name in any object is an error, and only whitespace may follow the
// document. A top-level value that isn't an object is INVALID_STRING too (fromString's check). Only the top-level
// members are kept, as SettingInput values (Zig: jsonInput): integers that fit an i64 are INT, other numbers OTHER.

struct JsonMember @private
{
	String name;
	SettingInput input;
}

struct JsonReader @private
{
	String text;
	usz at;
	Allocator allocator;
	List{JsonMember} members;
}

fn void JsonReader.skip_whitespace(&self)
{
	while (self.at < self.text.len)
	{
		char c = self.text[self.at];
		if (c != ' ' && c != '\t' && c != '\n' && c != '\r') break;
		self.at++;
	}
}

fn void? JsonReader.expect_literal(&self, String literal)
{
	if (self.text.len - self.at < literal.len || !mem::equals(self.text[self.at:literal.len], literal))
	{
		return INVALID_STRING~;
	}
	self.at += literal.len;
}

fn void? JsonReader.read_document(&self)
{
	self.members.init(self.allocator);
	self.skip_whitespace();
	if (self.at >= self.text.len || self.text[self.at] != '{') return INVALID_STRING~;
	self.read_object(true)!;
	self.skip_whitespace();
	if (self.at != self.text.len) return INVALID_STRING~;
}

<* An object; at the top level its members are kept in `members`. *>
fn void? JsonReader.read_object(&self, bool is_top_level)
{
	self.at++; // '{'
	List{String} names;
	names.init(self.allocator);
	defer names.free();
	self.skip_whitespace();
	if (self.at < self.text.len && self.text[self.at] == '}')
	{
		self.at++;
		return;
	}
	while (true)
	{
		self.skip_whitespace();
		if (self.at >= self.text.len || self.text[self.at] != '"') return INVALID_STRING~;
		String name = self.read_string()!;
		foreach (seen : names) if (mem::equals(seen, name)) return INVALID_STRING~;
		names.push(name);
		self.skip_whitespace();
		if (self.at >= self.text.len || self.text[self.at] != ':') return INVALID_STRING~;
		self.at++;
		SettingInput input = self.read_value()!;
		if (is_top_level) self.members.push({ .name = name, .input = input });
		self.skip_whitespace();
		if (self.at >= self.text.len) return INVALID_STRING~;
		char c = self.text[self.at++];
		if (c == '}') return;
		if (c != ',') return INVALID_STRING~;
	}
}

<* Any value, as a SettingInput (arrays of strings are LIST, other arrays and objects OTHER). *>
fn SettingInput? JsonReader.read_value(&self)
{
	self.skip_whitespace();
	if (self.at >= self.text.len) return INVALID_STRING~;
	char c = self.text[self.at];
	switch
	{
		case c == '{':
			self.read_object(false)!;
			return { .kind = OTHER };
		case c == '[':
			return self.read_array();
		case c == '"':
			return { .kind = STRING, .string = self.read_string()! };
		case c == 't':
			self.expect_literal("true")!;
			return { .kind = BOOLEAN, .boolean = true };
		case c == 'f':
			self.expect_literal("false")!;
			return { .kind = BOOLEAN, .boolean = false };
		case c == 'n':
			self.expect_literal("null")!;
			return { .kind = OTHER };
		case c == '-' || (c >= '0' && c <= '9'):
			return self.read_number();
		default:
			return INVALID_STRING~;
	}
}

fn SettingInput? JsonReader.read_array(&self)
{
	self.at++; // '['
	List{String} strings;
	strings.init(self.allocator);
	bool all_strings = true;
	self.skip_whitespace();
	if (self.at < self.text.len && self.text[self.at] == ']')
	{
		self.at++;
	}
	else
	{
		while (true)
		{
			SettingInput item = self.read_value()!;
			if (item.kind == STRING)
			{
				strings.push(item.string);
			}
			else
			{
				all_strings = false;
			}
			self.skip_whitespace();
			if (self.at >= self.text.len) return INVALID_STRING~;
			char c = self.text[self.at++];
			if (c == ']') break;
			if (c != ',') return INVALID_STRING~;
		}
	}
	if (!all_strings)
	{
		strings.free();
		return { .kind = OTHER };
	}
	String[] list = strings.to_array(self.allocator);
	strings.free();
	return { .kind = LIST, .list = list };
}

<* A number: INT when written like an integer ("-0" isn't) and it fits an i64, else OTHER (Zig: float/number_string). *>
fn SettingInput? JsonReader.read_number(&self)
{
	usz start = self.at;
	bool integer_like = true;
	if (self.text[self.at] == '-') self.at++;
	if (self.at >= self.text.len) return INVALID_STRING~;
	if (self.text[self.at] == '0')
	{
		self.at++;
	}
	else if (self.text[self.at] >= '1' && self.text[self.at] <= '9')
	{
		while (self.at < self.text.len && ascii::is_digit(self.text[self.at])) self.at++;
	}
	else
	{
		return INVALID_STRING~;
	}
	if (self.at < self.text.len && self.text[self.at] == '.')
	{
		integer_like = false;
		self.at++;
		if (self.at >= self.text.len || !ascii::is_digit(self.text[self.at])) return INVALID_STRING~;
		while (self.at < self.text.len && ascii::is_digit(self.text[self.at])) self.at++;
	}
	if (self.at < self.text.len && (self.text[self.at] == 'e' || self.text[self.at] == 'E'))
	{
		integer_like = false;
		self.at++;
		if (self.at < self.text.len && (self.text[self.at] == '+' || self.text[self.at] == '-')) self.at++;
		if (self.at >= self.text.len || !ascii::is_digit(self.text[self.at])) return INVALID_STRING~;
		while (self.at < self.text.len && ascii::is_digit(self.text[self.at])) self.at++;
	}
	String number = self.text[start:self.at - start];
	if (!integer_like || mem::equals(number, "-0")) return { .kind = OTHER };

	// Base 10 into an i64; out of range is Zig's number_string, so OTHER.
	bool negative = number[0] == '-';
	ulong magnitude = 0;
	foreach (digit : number[(negative ? 1 : 0)..])
	{
		ulong digit_value = (ulong)(digit - '0');
		if (magnitude > (0x8000000000000000 - digit_value) / 10) return { .kind = OTHER };
		magnitude = magnitude * 10 + digit_value;
	}
	if (!negative && magnitude > 0x7FFFFFFFFFFFFFFF) return { .kind = OTHER };
	long value = negative ? (long)(0 - magnitude) : (long)magnitude;
	return { .kind = INT, .integer = value };
}

fn uint? JsonReader.read_hex4(&self)
{
	if (self.text.len - self.at < 4) return INVALID_STRING~;
	uint value = 0;
	for (usz k = 0; k < 4; k++)
	{
		char c = self.text[self.at + k];
		uint digit;
		switch
		{
			case c >= '0' && c <= '9': digit = c - '0';
			case c >= 'a' && c <= 'f': digit = c - 'a' + 10;
			case c >= 'A' && c <= 'F': digit = c - 'A' + 10;
			default: return INVALID_STRING~;
		}
		value = (value << 4) | digit;
	}
	self.at += 4;
	return value;
}

fn void append_utf8(List{char}* out, uint code_point) @private
{
	switch
	{
		case code_point < 0x80:
			out.push((char)code_point);
		case code_point < 0x800:
			out.push((char)(0xC0 | (code_point >> 6)));
			out.push((char)(0x80 | (code_point & 0x3F)));
		case code_point < 0x10000:
			out.push((char)(0xE0 | (code_point >> 12)));
			out.push((char)(0x80 | ((code_point >> 6) & 0x3F)));
			out.push((char)(0x80 | (code_point & 0x3F)));
		default:
			out.push((char)(0xF0 | (code_point >> 18)));
			out.push((char)(0x80 | ((code_point >> 12) & 0x3F)));
			out.push((char)(0x80 | ((code_point >> 6) & 0x3F)));
			out.push((char)(0x80 | (code_point & 0x3F)));
	}
}

<* A string (at its opening quote), decoded and allocated with the reader's allocator. *>
fn String? JsonReader.read_string(&self)
{
	self.at++; // '"'
	List{char} out;
	out.init(self.allocator);
	defer catch out.free();
	while (true)
	{
		if (self.at >= self.text.len) return INVALID_STRING~;
		char c = self.text[self.at];
		if (c == '"')
		{
			self.at++;
			break;
		}
		if (c < 0x20) return INVALID_STRING~;
		if (c != '\\')
		{
			usz length;
			decode_utf8(self.text, self.at, &length);
			if (length == 0) return INVALID_STRING~;
			out.push_all(self.text[self.at:length]);
			self.at += length;
			continue;
		}
		self.at++;
		if (self.at >= self.text.len) return INVALID_STRING~;
		char escape = self.text[self.at++];
		switch (escape)
		{
			case '"': out.push('"');
			case '\\': out.push('\\');
			case '/': out.push('/');
			case 'b': out.push(0x08);
			case 'f': out.push(0x0C);
			case 'n': out.push('\n');
			case 'r': out.push('\r');
			case 't': out.push('\t');
			case 'u':
				uint code_unit = self.read_hex4()!;
				if (code_unit >= 0xDC00 && code_unit <= 0xDFFF) return INVALID_STRING~; // a lone low surrogate
				if (code_unit >= 0xD800 && code_unit <= 0xDBFF)
				{
					// A high surrogate must be followed by a \u low surrogate.
					self.expect_literal("\\u")!;
					uint low = self.read_hex4()!;
					if (low < 0xDC00 || low > 0xDFFF) return INVALID_STRING~;
					code_unit = 0x10000 + ((code_unit - 0xD800) << 10) + (low - 0xDC00);
				}
				append_utf8(&out, code_unit);
			default:
				return INVALID_STRING~;
		}
	}
	String decoded = (String)out.to_array(self.allocator);
	out.free();
	return decoded;
}
