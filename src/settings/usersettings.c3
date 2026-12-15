// user_settings.toml: the randomizer window's saved settings and paths. Zig src/settings/usersettings.zig.
//
// The file sits next to the program. The window loads it when it opens and saves it whenever something changes.
// Deleting it resets everything to the defaults. It's plain TOML, so it can also be edited by hand while the window
// is closed: every setting is listed with its allowed values, and an unknown or invalid value falls back to the
// default (the window's log says which). The file is the same as the Python version's and the Zig version's, byte for
// byte, so all of them read each other's.
//
// Before 0.5.0 the window kept this in ~/.ootr_remake.json. That file is read once if user_settings.toml doesn't
// exist yet, and is left where it is.
//
// Memory: like the Zig code (which was given an arena), `load`, `dumps` and `apply_overrides` free nothing piecewise.
// Strings point into the file's text or are allocated with the allocator given: pass `tmem` inside a `@pool()` or an
// arena that lives as long as the settings.
module goggles::settings::usersettings;
import goggles::settings::settings;
import goggles::settings::table;
import goggles::settings::cosmetics;
import goggles::formats::toml;
import goggles::core::fs;
import goggles::platform::env;
// append_zig_float: a double as Zig's `{d}` prints it (the warnings' text for a decimal number)
import goggles::platform::longshot;
import std::collections::list;

const String FILE_NAME = "user_settings.toml";

<* Raven Dark (src/ui/themes DEFAULT_VALUE; the Goggles of Truth theme was the default up to 0.8.9). *>
const String DEFAULT_THEME = "raven_dark";

<* The pre-0.5.0 settings file, in the user's home folder. *>
const String OLD_JSON_FILE_NAME = ".ootr_remake.json";

<* There is no readable pre-0.5.0 settings file (Zig: loadOldJson returning null). *>
excuse NO_OLD_SETTINGS;
<* The old JSON object has no member of that name. *>
excuse NO_SUCH_MEMBER @local;

const String HEADER = `# Goggles of Truth Randomizer: your settings.
#
# The randomizer window loads this file when it opens and saves it whenever you change something.
# Delete this file to reset everything to the defaults.
# You can also edit it by hand while the window is closed. Every setting below lists its allowed values;
# an unknown or invalid value is ignored and the default is used (the window's log says which).
`;

<* The window's paths. A zeroed Paths is Zig's `Paths{}` (every path ""). *>
struct Paths
{
	<* the .nup or the romfs folder *>
	String game;
	<* the output folder *>
	String output;
	<*
	 Launch Game (platform/launcher): the Longshot game folder or program ("" = the game next to the output folder),
	 the emulator program or its folder ("" = a portable emulator's own), and the game file the emulator boots
	 ("" = the emulator opens without one)
	*>
	String longshot;
	String emulator;
	String emulator_game;
}

<* The window's own options. C3 has no field defaults: start from DEFAULT_APP (Zig's `App{}`), not a zeroed App. *>
struct App
{
	<* the window's theme (src/ui/themes names them; an unknown one is the default, and the window's log says so) *>
	String theme;
	<* the window's bottom frame (presets, settings string, log) folded down to its header *>
	bool bottom_frame_collapsed;
	<*
	 the Cosmetics section's "New Navi and tunic colors for every seed": each Generate rolls new Navi and tunic colors
	 (the built-in presets turn it on). A preference of the window, kept in [app]: a seed's cosmetics.toml records the
	 colors it got, not how they were chosen.
	*>
	bool new_navi_and_tunic_colors_each_seed;
	<*
	 the Cosmetics tab's colors, in their own [cosmetics] table: a preference kept from seed to seed, never part of
	 the settings string (settings/cosmetics says why)
	*>
	Cosmetics cosmetics;
}

const App DEFAULT_APP = { .theme = DEFAULT_THEME, .cosmetics = cosmetics::GAME_DEFAULTS };

<* What `load` found. *>
struct Loaded
{
	Settings settings;
	Paths paths;
	App app;
	<* lines for the window's log *>
	String[] messages;
}

<* The file's path, next to the program. *>
fn String path(Allocator allocator, ProgramEnvironment* environment)
{
	return fs::join(allocator, environment.app_dir, FILE_NAME);
}

// ---------------------------------------------------------------------------------------------- reading

<* Python's repr() of a value, for the warnings (Zig: reprToml). *>
fn String repr_toml(Allocator allocator, toml::Value value) @local
{
	switch (value.kind)
	{
		case STRING: return string::format(allocator, "'%s'", value.string);
		case INT: return string::format(allocator, "%d", value.integer);
		case FLOAT:
			// Zig's `{d}`: plain decimal digits, "inf" / "-inf" (a TOML decimal number too big for a double)
			DString text;
			text.init(allocator);
			if (value.decimal == double::inf)
			{
				text.append("inf");
			}
			else if (value.decimal == -double::inf)
			{
				text.append("-inf");
			}
			else if (value.decimal != value.decimal)
			{
				text.append("nan");
			}
			else
			{
				longshot::append_zig_float(&text, value.decimal);
			}
			return text.str_view();
		case BOOL: return value.boolean ? "True" : "False";
		case ARRAY: return "[...]";
		case OTHER: return "(unreadable)";
	}
}

<* Python's repr() of a setting's value, for the warnings (Zig: reprValue). *>
fn String repr_setting_value(Allocator allocator, SettingValue value) @local
{
	switch (value.kind)
	{
		case BOOLEAN: return value.boolean ? "True" : "False";
		case INT: return string::format(allocator, "%d", value.integer);
		case CHOICE: return string::format(allocator, "'%s'", value.choice);
		case LIST: return "[]";
	}
}

<* A TOML value as a setting's input (Zig: tomlInput). An array is a list only when every item is a string. *>
fn SettingInput toml_input(Allocator allocator, toml::Value value) @local
{
	switch (value.kind)
	{
		case STRING: return { .kind = STRING, .string = value.string };
		case INT: return { .kind = INT, .integer = value.integer };
		case BOOL: return { .kind = BOOLEAN, .boolean = value.boolean };
		case ARRAY:
			String[] list = alloc::alloc_array(allocator, String, value.array.len);
			foreach (index, item : value.array)
			{
				if (item.kind != STRING) return { .kind = OTHER };
				list[index] = item.string;
			}
			return { .kind = LIST, .list = list };
		// no setting takes a decimal number
		case FLOAT:
		case OTHER:
			return { .kind = OTHER };
	}
}

<* Known keys with valid values on top of the defaults; a warning for everything else (Zig: validate). *>
fn Settings validate(Allocator allocator, toml::Entry[] entries, List{String}* warnings, String prefix) @local
{
	return apply_overrides(allocator, settings::defaults(), entries, warnings, prefix);
}

<*
 `base` with each known key in `entries` set to its value (when valid); a warning for everything else, allocated with
 `allocator` (the list grows with its own allocator). A test plan's [settings] table changes a few settings this way
 on top of the user's own or a preset's. Zig: applyOverrides.
*>
fn Settings apply_overrides(Allocator allocator, Settings base, toml::Entry[] entries, List{String}* warnings,
	String prefix)
{
	Settings result = base;
	List{SettingKey} merged_on;
	merged_on.init(allocator);
	defer merged_on.free();
	foreach (entry : entries)
	{
		String name = settings::current_name(entry.key);
		if (settings::is_retired(name)) continue; // now part of every seed, or removed
		if (try target = settings::merged_into(name))
		{
			// e.g. Skip Area Intro Cutscenes = true: Skip Cutscenes, which has the area intros since 0.8.0
			if (entry.value.kind == BOOL && entry.value.boolean) merged_on.push(target);
			continue;
		}
		SettingKey? key = settings::key_by_name(name);
		if (catch key)
		{
			warnings.push(string::format(allocator, "%sunknown setting '%s' ignored (removed in this version, or misspelled)",
				prefix, entry.key));
			continue;
		}
		SettingValue? value = settings::check_input(key, toml_input(allocator, entry.value));
		if (catch value)
		{
			warnings.push(string::format(allocator, "%s%s = %s is not allowed; using the default (%s)", prefix, name,
				repr_toml(allocator, entry.value), repr_setting_value(allocator, settings::spec(key).default_value)));
			continue;
		}
		result.set(key, value);
	}
	settings::apply_merged(&result, merged_on.array_view());
	return result;
}

<* The defaults, with `messages` for the log. *>
fn Loaded defaults_with(List{String}* messages) @local
{
	return { .settings = settings::defaults(), .app = DEFAULT_APP, .messages = messages.array_view() };
}

<*
 Loads the settings, paths and app options. Never fails on a broken file: it gives the defaults and a message.
 Everything is allocated with `allocator` and never freed piecewise (use an arena that lives as long as the settings,
 or `tmem` inside a `@pool`).
*>
fn Loaded load(Allocator allocator, ProgramEnvironment* environment)
{
	List{String} messages;
	messages.init(allocator);
	String file = path(allocator, environment);
	if (!fs::is_file(file))
	{
		if (try loaded = load_old_json(allocator, environment, &messages)) return loaded;
		return defaults_with(&messages);
	}
	char[]? text = fs::read_all(allocator, file);
	if (catch failure = text)
	{
		messages.push(string::format(allocator, "user_settings.toml couldn't be read (%s); using the defaults. It is replaced with the current settings when the window opens.",
			zig_error_name(failure)));
		return defaults_with(&messages);
	}
	sz bad_line = 0;
	toml::Document? document = toml::parse(allocator, (String)text, &bad_line);
	if (catch document)
	{
		// toml::parse fails only with SYNTAX (C3 allocators don't fail; Zig passed OutOfMemory on).
		messages.push(string::format(allocator, "user_settings.toml couldn't be read (line %d is not valid TOML); using the defaults. It is replaced with the current settings when the window opens.",
			bad_line));
		return defaults_with(&messages);
	}
	Paths paths;
	if (try paths_table = document.table("paths"))
	{
		paths.game = string_or(paths_table, "game", paths.game);
		paths.output = string_or(paths_table, "output", paths.output);
		paths.longshot = string_or(paths_table, "longshot", paths.longshot);
		paths.emulator = string_or(paths_table, "emulator", paths.emulator);
		paths.emulator_game = string_or(paths_table, "emulator_game", paths.emulator_game);
	}
	App app = DEFAULT_APP;
	if (try app_table = document.table("app"))
	{
		// `auto_update` (the window's own update check, up to 0.8.1) is no longer used: updates are the launcher's
		// job. Files that still have it load as before; it's left out the next time the file is written.
		app.theme = string_or(app_table, "theme", app.theme);
		if (try collapsed = app_table.get("bottom_frame_collapsed"))
		{
			if (collapsed.kind == BOOL) app.bottom_frame_collapsed = collapsed.boolean;
		}
		if (try new_colors = app_table.get(NEW_COLORS_EACH_SEED_KEY))
		{
			if (new_colors.kind == BOOL) app.new_navi_and_tunic_colors_each_seed = new_colors.boolean;
		}
	}
	if (try cosmetics_table = document.table("cosmetics"))
	{
		app.cosmetics = cosmetics::read_toml_entries(allocator, cosmetics_table.entries.array_view(), &messages,
			"user_settings.toml: ");
	}
	toml::Entry[] entries;
	if (try settings_table = document.table("settings")) entries = settings_table.entries.array_view();
	Settings loaded_settings = validate(allocator, entries, &messages, "user_settings.toml: ");
	return { .settings = loaded_settings, .paths = paths, .app = app, .messages = messages.array_view() };
}

<* The string `key` holds in `table`, or `fallback` when it is missing or not a string. *>
fn String string_or(toml::Table* table, String key, String fallback) @local
{
	if (try value = table.get(key))
	{
		if (value.kind == STRING) return value.string;
	}
	return fallback;
}

<* The name Zig's @errorName gave the same fs failure, so the log reads the same. *>
fn String zig_error_name(fault failure) @local
{
	switch (failure)
	{
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		default: return "IoFailed";
	}
}

<* ~/.ootr_remake.json from before 0.5.0, read once if there is no user_settings.toml (Zig: loadOldJson). *>
fn Loaded? load_old_json(Allocator allocator, ProgramEnvironment* environment, List{String}* messages) @local
{
	String old = fs::join(allocator, environment.home(), OLD_JSON_FILE_NAME);
	char[]? data = fs::read_all(allocator, old);
	if (catch data) return NO_OLD_SETTINGS~;
	OldJsonReader reader = { .text = (String)data, .allocator = allocator };
	OldJsonValue root = reader.read_document()!;
	if (!root.is_object) return NO_OLD_SETTINGS~;

	List{toml::Entry} entries;
	entries.init(allocator);
	if (try settings_object = root.member("settings"))
	{
		if (settings_object.is_object)
		{
			foreach (member : settings_object.members)
			{
				entries.push({ .key = member.name, .value = member.value.as_toml() });
			}
		}
	}
	List{String} warnings;
	warnings.init(allocator);
	Settings old_settings = validate(allocator, entries.array_view(), &warnings, "");
	Paths paths;
	if (try romfs = root.member("romfs"))
	{
		if (romfs.value.kind == STRING) paths.game = romfs.value.string;
	}
	if (try out = root.member("out"))
	{
		if (out.value.kind == STRING) paths.output = out.value.string;
	}
	messages.push(string::format(allocator, "Settings taken over from %s (saved to user_settings.toml from now on).", old));
	foreach (warning : warnings) messages.push(warning);
	return { .settings = old_settings, .paths = paths, .app = DEFAULT_APP, .messages = messages.array_view() };
}

// ---------------------------------------------------------------------------------------------- writing

const String LOWER_HEX_DIGITS @local = "0123456789abcdef";

<* A TOML basic string (a JSON string is a valid one: same escapes), keeping non-ASCII text as it is. *>
fn void append_toml_string(DString* out, String text) @local
{
	out.append_char('"');
	foreach (c : text)
	{
		switch (c)
		{
			case '"': out.append("\\\"");
			case '\\': out.append("\\\\");
			case '\n': out.append("\\n");
			case '\r': out.append("\\r");
			case '\t': out.append("\\t");
			case 0x08: out.append("\\b");
			case 0x0C: out.append("\\f");
			default:
				if (c < 0x20)
				{
					out.append("\\u00");
					out.append_char(LOWER_HEX_DIGITS[c >> 4]);
					out.append_char(LOWER_HEX_DIGITS[c & 0xF]);
				}
				else
				{
					out.append_char(c);
				}
		}
	}
	out.append_char('"');
}

<* A setting's value as TOML: a list is one string per line, or "[]". *>
fn void append_toml_value(DString* out, SettingValue value) @local
{
	switch (value.kind)
	{
		case BOOLEAN: out.append(value.boolean ? "true" : "false");
		case INT: out.appendf("%d", value.integer);
		case CHOICE: append_toml_string(out, value.choice);
		case LIST:
			if (value.list.len == 0)
			{
				out.append("[]");
				return;
			}
			out.append("[\n");
			foreach (item : value.list)
			{
				out.append("    ");
				append_toml_string(out, item);
				out.append(",\n");
			}
			out.append_char(']');
	}
}

<* What a list setting holds, for its comment line. *>
fn String list_description(SettingKey key) @local
{
	switch (key)
	{
		case STARTING_INVENTORY:
			return "a list of item keys, one per copy (\"Hookshot\" twice is the Longshot; items.txt from `goggles_cli test-catalog` names them)";
		case ITEM_RESTRICTIONS:
			return "a list of \"Location | Item\" pairs with the spoiler log's names: that item is never placed at that location";
		default:
			return "a list of location names as the Exclusions tab shows them";
	}
}

<* [app]'s key for App.new_navi_and_tunic_colors_each_seed, and the comment line written above it. *>
const String NEW_COLORS_EACH_SEED_KEY = "new_navi_and_tunic_colors_each_seed";
const String NEW_COLORS_EACH_SEED_COMMENT = "# true = every new seed gets new random Navi and tunic colors (the QOL & Cosmetics tab's switch; choosing a built-in preset turns it on). Default: false\n";

<* The file's text, allocated with `allocator`. *>
fn String dumps(Allocator allocator, Settings* settings_to_write, Paths paths, App app)
{
	DString out;
	out.init(allocator);
	out.append(HEADER);
	out.append("[app]\n");
	out.append("# The window's theme, chosen on the General Settings tab: one of Raven's looks (\"raven_dark\",\n");
	out.append("# \"raven_light\", \"raven_glass_dark\", \"windows_light\", \"macos_dark\", \"gnome_light\", \"native_dark\"...). Default: \"raven_dark\"\n");
	out.append("theme = ");
	append_toml_string(&out, app.theme);
	out.append_char('\n');
	out.append("# true = the window's bottom frame (presets, settings string, log) is folded down to its header. Default: false\n");
	out.append(app.bottom_frame_collapsed ? "bottom_frame_collapsed = true\n" : "bottom_frame_collapsed = false\n");
	out.append(NEW_COLORS_EACH_SEED_COMMENT);
	out.appendf("%s = %s\n", NEW_COLORS_EACH_SEED_KEY, app.new_navi_and_tunic_colors_each_seed ? "true" : "false");
	out.append_char('\n');
	cosmetics::write_toml_table(&out, &app.cosmetics);
	out.append("\n[paths]\n");
	out.append("# Your game (.nup file or extracted romfs folder) and the folder the mod is written to.\n");
	out.append("# Backslashes are written as \\\\ (or use single quotes: game = 'D:\\Games\\game.nup').\n");
	out.append("game = ");
	append_toml_string(&out, paths.game);
	out.append("\noutput = ");
	append_toml_string(&out, paths.output);
	out.append("\n# Launch Game: the Longshot game folder (or its program), the emulator's program (or its folder) and the\n");
	out.append("# game file the emulator starts. Leave empty to use the ones the output folder belongs to.\n");
	out.append("longshot = ");
	append_toml_string(&out, paths.longshot);
	out.append("\nemulator = ");
	append_toml_string(&out, paths.emulator);
	out.append("\nemulator_game = ");
	append_toml_string(&out, paths.emulator_game);
	out.append("\n\n[settings]\n");
	out.appendf("# Preset these settings match: %s. (Informational: a preset is applied from the window.)\n",
		settings::matching_preset(settings_to_write) ?? "none (custom)");

	String section_tab = "";
	String section_group = "";
	foreach (spec : table::SPECS)
	{
		if (!mem::equals(spec.tab, section_tab) || !mem::equals(spec.group, section_group))
		{
			section_tab = spec.tab;
			section_group = spec.group;
			out.appendf("\n# ---- %s: %s\n", spec.tab, spec.group);
		}
		out.appendf("# %s: ", spec.label);
		switch (spec.kind)
		{
			case BOOLEAN:
				out.append("true or false");
			case CHOICE:
				foreach (index, option : spec.options)
				{
					if (index > 0) out.append(", ");
					out.appendf("\"%s\" (%s)", option.value, option.label);
				}
			case INT:
				out.appendf("a whole number from %d to %d", spec.min, spec.max);
			case LIST:
				out.append(list_description(spec.key));
		}
		out.append(". Default: ");
		@pool()
		{
			// the default on the comment's one line (a list's line breaks become spaces)
			DString default_text;
			default_text.init(tmem);
			append_toml_value(&default_text, spec.default_value);
			foreach (c : default_text) out.append_char(c == '\n' ? ' ' : c);
		};
		out.appendf("\n%s = ", spec.key.name());
		append_toml_value(&out, settings_to_write.get(spec.key));
		out.append_char('\n');
	}
	return out.str_view();
}

<*
 Writes the file (through a temporary file, so a crash never leaves half a file), with the [app] options the window
 sets. Fails with the fs fault when it can't be written. Zig returned the fault's name as text (null = saved), which
 the window turned back into the error; C3 gives the fault itself.
*>
fn void? save(ProgramEnvironment* environment, Settings* settings_to_write, Paths paths, App app) => @pool()
{
	String text = dumps(tmem, settings_to_write, paths, app);
	String file = path(tmem, environment);
	fs::write_atomic(file, text)!;
}

// ---------------------------------------------------------------------------------------------- the old JSON file
// ~/.ootr_remake.json, read as strictly as Zig's std.json.parseFromSliceLeaky(std.json.Value, ...) reads it: RFC 8259
// (no trailing commas, no comments, no leading zeros, no byte order mark), strings must be valid UTF-8 without control
// characters and without unpaired surrogate escapes, a duplicate name in any object is an error, and only whitespace
// may follow the document. Any failure means "no old file" (Zig: `catch return null`). Values are kept as Zig's
// jsonToToml turns them into TOML values: booleans, strings, integers that fit an i64, arrays; anything else (null, other
// numbers, an object inside an array or as a setting) is OTHER. Objects keep their members in file order.

struct OldJsonMember @local
{
	String name;
	OldJsonValue value;
}

struct OldJsonValue @local
{
	<* an object: `members` holds its members, `value` is OTHER *>
	bool is_object;
	toml::Value value;
	OldJsonMember[] members;
}

<* The member `name` of an object (NOT_FOUND when there is none). *>
fn OldJsonValue? OldJsonValue.member(&self, String name)
{
	foreach (member : self.members)
	{
		if (mem::equals(member.name, name)) return member.value;
	}
	return NO_SUCH_MEMBER~;
}

<* The value as a TOML value (Zig: jsonToToml): an object is OTHER. *>
fn toml::Value OldJsonValue.as_toml(&self) => self.is_object ? toml::OTHER_VALUE : self.value;

struct OldJsonReader @local
{
	String text;
	usz at;
	Allocator allocator;
}

fn void OldJsonReader.skip_whitespace(&self)
{
	while (self.at < self.text.len)
	{
		char c = self.text[self.at];
		if (c != ' ' && c != '\t' && c != '\n' && c != '\r') break;
		self.at++;
	}
}

fn void? OldJsonReader.expect_literal(&self, String literal)
{
	if (self.text.len - self.at < literal.len || !mem::equals(self.text[self.at:literal.len], literal))
	{
		return NO_OLD_SETTINGS~;
	}
	self.at += literal.len;
}

<* The whole document: one value, then only whitespace. *>
fn OldJsonValue? OldJsonReader.read_document(&self)
{
	OldJsonValue root = self.read_value()!;
	self.skip_whitespace();
	if (self.at != self.text.len) return NO_OLD_SETTINGS~;
	return root;
}

fn OldJsonValue? OldJsonReader.read_value(&self)
{
	self.skip_whitespace();
	if (self.at >= self.text.len) return NO_OLD_SETTINGS~;
	char c = self.text[self.at];
	switch
	{
		case c == '{':
			return self.read_object();
		case c == '[':
			return { .value = self.read_array()! };
		case c == '"':
			return { .value = toml::string_value(self.read_string()!) };
		case c == 't':
			self.expect_literal("true")!;
			return { .value = toml::bool_value(true) };
		case c == 'f':
			self.expect_literal("false")!;
			return { .value = toml::bool_value(false) };
		case c == 'n':
			self.expect_literal("null")!;
			return { .value = toml::OTHER_VALUE };
		case c == '-' || (c >= '0' && c <= '9'):
			return { .value = self.read_number()! };
		default:
			return NO_OLD_SETTINGS~;
	}
}

fn OldJsonValue? OldJsonReader.read_object(&self)
{
	self.at++; // '{'
	List{OldJsonMember} members;
	members.init(self.allocator);
	self.skip_whitespace();
	if (self.at < self.text.len && self.text[self.at] == '}')
	{
		self.at++;
		return { .is_object = true, .value = toml::OTHER_VALUE };
	}
	while (true)
	{
		self.skip_whitespace();
		if (self.at >= self.text.len || self.text[self.at] != '"') return NO_OLD_SETTINGS~;
		String name = self.read_string()!;
		foreach (seen : members) if (mem::equals(seen.name, name)) return NO_OLD_SETTINGS~;
		self.skip_whitespace();
		if (self.at >= self.text.len || self.text[self.at] != ':') return NO_OLD_SETTINGS~;
		self.at++;
		OldJsonValue value = self.read_value()!;
		members.push({ .name = name, .value = value });
		self.skip_whitespace();
		if (self.at >= self.text.len) return NO_OLD_SETTINGS~;
		char c = self.text[self.at++];
		if (c == '}') break;
		if (c != ',') return NO_OLD_SETTINGS~;
	}
	return { .is_object = true, .value = toml::OTHER_VALUE, .members = members.array_view() };
}

fn toml::Value? OldJsonReader.read_array(&self)
{
	self.at++; // '['
	List{toml::Value} items;
	items.init(self.allocator);
	self.skip_whitespace();
	if (self.at < self.text.len && self.text[self.at] == ']')
	{
		self.at++;
		return toml::array_value(items.array_view());
	}
	while (true)
	{
		OldJsonValue item = self.read_value()!;
		items.push(item.as_toml());
		self.skip_whitespace();
		if (self.at >= self.text.len) return NO_OLD_SETTINGS~;
		char c = self.text[self.at++];
		if (c == ']') break;
		if (c != ',') return NO_OLD_SETTINGS~;
	}
	return toml::array_value(items.array_view());
}

<* A number: INT when written like an integer ("-0" isn't) and it fits an i64, else OTHER (Zig: float/number_string). *>
fn toml::Value? OldJsonReader.read_number(&self)
{
	usz start = self.at;
	bool integer_like = true;
	if (self.text[self.at] == '-') self.at++;
	if (self.at >= self.text.len) return NO_OLD_SETTINGS~;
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
		return NO_OLD_SETTINGS~;
	}
	if (self.at < self.text.len && self.text[self.at] == '.')
	{
		integer_like = false;
		self.at++;
		if (self.at >= self.text.len || !ascii::is_digit(self.text[self.at])) return NO_OLD_SETTINGS~;
		while (self.at < self.text.len && ascii::is_digit(self.text[self.at])) self.at++;
	}
	if (self.at < self.text.len && (self.text[self.at] == 'e' || self.text[self.at] == 'E'))
	{
		integer_like = false;
		self.at++;
		if (self.at < self.text.len && (self.text[self.at] == '+' || self.text[self.at] == '-')) self.at++;
		if (self.at >= self.text.len || !ascii::is_digit(self.text[self.at])) return NO_OLD_SETTINGS~;
		while (self.at < self.text.len && ascii::is_digit(self.text[self.at])) self.at++;
	}
	String number = self.text[start:self.at - start];
	if (!integer_like || mem::equals(number, "-0")) return toml::OTHER_VALUE;

	// Base 10 into an i64; out of range is Zig's number_string, so OTHER.
	bool negative = number[0] == '-';
	ulong magnitude = 0;
	foreach (digit : number[(negative ? 1 : 0)..])
	{
		ulong digit_value = (ulong)(digit - '0');
		if (magnitude > (0x8000000000000000 - digit_value) / 10) return toml::OTHER_VALUE;
		magnitude = magnitude * 10 + digit_value;
	}
	if (!negative && magnitude > 0x7FFFFFFFFFFFFFFF) return toml::OTHER_VALUE;
	long value = negative ? (long)(0 - magnitude) : (long)magnitude;
	return toml::int_value(value);
}

fn uint? OldJsonReader.read_hex4(&self)
{
	if (self.text.len - self.at < 4) return NO_OLD_SETTINGS~;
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
			default: return NO_OLD_SETTINGS~;
		}
		value = (value << 4) | digit;
	}
	self.at += 4;
	return value;
}

<*
 The byte length of the UTF-8 sequence starting at `text[at]`, or 0 when the bytes there aren't one valid sequence
 (Zig's check: no overlong forms, no surrogates, nothing past U+10FFFF).
*>
fn usz utf8_sequence_length(String text, usz at) @local
{
	char lead = text[at];
	usz count;
	uint code_point;
	uint minimum;
	switch
	{
		case lead < 0x80:
			return 1;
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
	return count;
}

fn void append_utf8(List{char}* out, uint code_point) @local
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
fn String? OldJsonReader.read_string(&self)
{
	self.at++; // '"'
	List{char} out;
	out.init(self.allocator);
	while (true)
	{
		if (self.at >= self.text.len) return NO_OLD_SETTINGS~;
		char c = self.text[self.at];
		if (c == '"')
		{
			self.at++;
			break;
		}
		if (c < 0x20) return NO_OLD_SETTINGS~;
		if (c != '\\')
		{
			usz length = utf8_sequence_length(self.text, self.at);
			if (length == 0) return NO_OLD_SETTINGS~;
			out.push_all(self.text[self.at:length]);
			self.at += length;
			continue;
		}
		self.at++;
		if (self.at >= self.text.len) return NO_OLD_SETTINGS~;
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
				if (code_unit >= 0xDC00 && code_unit <= 0xDFFF) return NO_OLD_SETTINGS~; // a lone low surrogate
				if (code_unit >= 0xD800 && code_unit <= 0xDBFF)
				{
					// A high surrogate must be followed by a \u low surrogate.
					self.expect_literal("\\u")!;
					uint low = self.read_hex4()!;
					if (low < 0xDC00 || low > 0xDFFF) return NO_OLD_SETTINGS~;
					code_unit = 0x10000 + ((code_unit - 0xD800) << 10) + (low - 0xDC00);
				}
				append_utf8(&out, code_unit);
			default:
				return NO_OLD_SETTINGS~;
		}
	}
	return (String)out.array_view();
}
