// goggles::settings::custompresets (from src/settings/custompresets.zig, Zig 0.8.9).
//
// custom_presets.toml: the presets a player saves from the window, next to the built-in ones.
//
// The file sits next to the program, beside user_settings.toml. Each custom preset is a name and a settings string
// (the same text the window's Copy button gives), so a preset can be shared like any settings string. Applying one
// sets every gameplay setting, like a built-in preset; Excluded Locations and the Title Screen Subtitle are kept as
// they are (settings::apply_gameplay_settings).
//
//     [custom_presets]
//     names = ["My Race", "Chill"]
//     settings = ["eJy...", "eJy..."]
//
// The file written and read is byte for byte the Zig one, so presets saved by the Zig program carry over.
//
// Differences from Zig, in form only:
// - C3 allocators don't fail, so CustomPresetError is just INVALID_PRESET_NAME and load/dumps/path cannot fail.
// - Zig's `?usize` from indexOfName is an `sz?` with the fault NO_PRESET_NAMED.
// - Zig's save returned an error text or null; here it returns the error text or "" (saved).
// - Zig's deinit is free.
module goggles::settings::custompresets;
import goggles::settings::settings;
import goggles::settings::table;
import goggles::formats::toml;
import goggles::core::fs;
import goggles::platform::env;
import std::collections::list;

const String FILE_NAME = "custom_presets.toml";

<* A preset name longer than this (in bytes) is refused: it has to fit in the drop-down. *>
const sz MAX_NAME_LENGTH = 40;

const String HEADER @local =
	"# Goggles of Truth Randomizer: your saved presets.\n"
	"#\n"
	"# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n"
	"# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n";

excuse INVALID_PRESET_NAME, NO_PRESET_NAMED;

<* One saved preset. Both texts are owned by the list's allocator. *>
struct CustomPreset
{
	String name;
	String settings_string;
}

<* The saved presets, in the order they were first saved. *>
struct CustomPresetList
{
	Allocator allocator;
	List{CustomPreset} presets;
}

fn void CustomPresetList.init(&self, Allocator allocator)
{
	self.allocator = allocator;
	self.presets.init(allocator);
}

fn void CustomPresetList.free(&self)
{
	foreach (preset : self.presets) free_preset_texts(self.allocator, preset);
	self.presets.free();
}

fn void free_preset_texts(Allocator allocator, CustomPreset preset) @local
{
	alloc::free(allocator, preset.name.ptr);
	alloc::free(allocator, preset.settings_string.ptr);
}

<* The index of the preset named `name` (compared exactly). @return? NO_PRESET_NAMED *>
fn sz? CustomPresetList.index_of_name(&self, String name)
{
	foreach (index, preset : self.presets)
	{
		if (mem::equals(preset.name, name)) return index;
	}
	return NO_PRESET_NAMED~;
}

<*
 Saves `settings_string` under `name`: a preset with that name is replaced, otherwise a new one is added at the end.
 Returns the preset's index. The texts are copied.
 @return? INVALID_PRESET_NAME
*>
fn sz? CustomPresetList.save_preset(&self, String name, String settings_string)
{
	validate_preset_name(name)!;
	CustomPreset preset = {
		.name = name.copy(self.allocator),
		.settings_string = settings_string.copy(self.allocator),
	};
	if (try index = self.index_of_name(name))
	{
		free_preset_texts(self.allocator, self.presets[index]);
		self.presets[index] = preset;
		return index;
	}
	self.presets.push(preset);
	return self.presets.len() - 1;
}

fn void CustomPresetList.remove_preset(&self, sz index)
{
	CustomPreset removed = self.presets[index];
	self.presets.remove_at(index);
	free_preset_texts(self.allocator, removed);
}

<*
 A custom preset may not be empty or take the name of a built-in preset or of "Custom" (the drop-down's entry for
 settings no preset matches), so every name in the drop-down means one thing.
 @return? INVALID_PRESET_NAME
*>
fn void? validate_preset_name(String name)
{
	if (name.len == 0 || name.len > MAX_NAME_LENGTH) return INVALID_PRESET_NAME~;
	if (equals_ignoring_ascii_case(name, "Custom")) return INVALID_PRESET_NAME~;
	foreach (built_in : table::PRESETS)
	{
		if (equals_ignoring_ascii_case(name, built_in.name)) return INVALID_PRESET_NAME~;
	}
	// why: a line break or "|" (the drop-down's item separator) would break the list
	foreach (c : name)
	{
		if (c < 0x20 || c == '|') return INVALID_PRESET_NAME~;
	}
}

<* Zig's std.ascii.eqlIgnoreCase. *>
fn bool equals_ignoring_ascii_case(String first, String second) @local
{
	if (first.len != second.len) return false;
	foreach (index, c : first)
	{
		if (ascii_lower(c) != ascii_lower(second[index])) return false;
	}
	return true;
}

fn char ascii_lower(char c) @local => c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;

<* The file's path, allocated with `allocator`. *>
fn String path(Allocator allocator, ProgramEnvironment* environment)
{
	return fs::join(allocator, environment.app_dir, FILE_NAME);
}

<*
 The saved presets (an empty list when there is no file), owned by `allocator` (free with `list.free()`). Unreadable
 entries are skipped and named in `messages`: lines for the window's log, allocated with `message_allocator` (the
 list grows with its own allocator). Everything else it reads is scratch, freed before it returns.
*>
fn CustomPresetList load(Allocator allocator, Allocator message_allocator, ProgramEnvironment* environment,
	List{String}* messages)
{
	CustomPresetList list;
	list.init(allocator);

	// Zig's arena over `allocator`: not @pool/tmem, which would free the caller's tmem allocations (the list or the
	// messages) if the caller passed tmem.
	DynamicArenaAllocator scratch_arena;
	scratch_arena.init(allocator, 16 * 1024);
	defer scratch_arena.free();
	Allocator scratch = &scratch_arena;

	String file = path(scratch, environment);
	if (!fs::is_file(file)) return list;
	char[]? text = fs::read_all(scratch, file);
	if (catch failure = text)
	{
		messages.push(string::format(message_allocator, "%s couldn't be read (%s); no saved presets.", FILE_NAME,
			zig_error_name(failure)));
		return list;
	}
	sz bad_line = 0;
	toml::Document? document = toml::parse(scratch, (String)text, &bad_line);
	if (catch document)
	{
		// toml::parse fails only with SYNTAX (C3 allocators don't fail; Zig passed OutOfMemory on).
		messages.push(string::format(message_allocator,
			"%s couldn't be read (line %d is not valid TOML); no saved presets.", FILE_NAME, bad_line));
		return list;
	}
	toml::Table*? table = document.table("custom_presets");
	if (catch table) return list;
	toml::Value[] names = array_of(table, "names");
	toml::Value[] strings = array_of(table, "settings");
	sz pair_count = min(names.len, strings.len);
	for (sz index = 0; index < pair_count; index++)
	{
		if (names[index].kind != STRING || strings[index].kind != STRING) continue;
		String name = names[index].string;
		String settings_string = strings[index].string;
		// why: a settings string from an older or newer version may not read; skip it rather than lose the others
		if (catch settings::from_string(scratch, settings_string))
		{
			messages.push(string::format(message_allocator,
				"%s: preset '%s' has a settings string this version can't read; skipped.", FILE_NAME, name));
			continue;
		}
		if (catch list.save_preset(name, settings_string))
		{
			// save_preset fails only with INVALID_PRESET_NAME.
			messages.push(string::format(message_allocator, "%s: preset name '%s' can't be used; skipped.",
				FILE_NAME, name));
		}
	}
	return list;
}

<* The array under `key`, or none when there is no such key or it isn't an array. *>
fn toml::Value[] array_of(toml::Table* table, String key) @local
{
	toml::Value? value = table.get(key);
	if (catch value) return {};
	return value.kind == ARRAY ? value.array : {};
}

<* The file's text for `list`, allocated with `allocator`. *>
fn String dumps(Allocator allocator, CustomPresetList* list)
{
	DString out;
	out.init(allocator);
	out.append(HEADER);
	out.append("\n[custom_presets]\nnames = [");
	foreach (index, preset : list.presets)
	{
		if (index > 0) out.append(", ");
		append_toml_string(&out, preset.name);
	}
	out.append("]\nsettings = [");
	foreach (index, preset : list.presets)
	{
		if (index > 0) out.append(", ");
		append_toml_string(&out, preset.settings_string);
	}
	out.append("]\n");
	return out.str_view();
}

<* A basic TOML string: quotes and backslashes escaped (validate_preset_name keeps control characters out). *>
fn void append_toml_string(DString* out, String text) @local
{
	out.append('"');
	foreach (c : text)
	{
		if (c == '"' || c == '\\') out.append('\\');
		out.append(c);
	}
	out.append('"');
}

<*
 Writes the file (through a temporary file). Returns "" when it was saved, otherwise the error's text (Zig's error
 name, allocated with `allocator`). Zig returned null for saved.
*>
fn String save(Allocator allocator, ProgramEnvironment* environment, CustomPresetList* list) => @pool()
{
	String text = dumps(tmem, list);
	String file = path(tmem, environment);
	if (catch failure = fs::write_atomic(file, text))
	{
		return zig_error_name(failure).copy(allocator);
	}
	return "";
}

<* The Zig error name `@errorName` gave for a fs fault (the messages keep Zig's words). *>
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
