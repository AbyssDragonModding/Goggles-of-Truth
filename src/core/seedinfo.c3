// A seed folder's settings.txt, read back: which release made it, its logic version, its seed and its settings
// string (Zig src/core/seedinfo.zig). Rebuilding a seed makes it again from these, and per-seed saves compare them
// to know whether a folder's stored saves still fit its mod.
//
// settings.txt since 0.7.4:            before 0.7.4 (no placement line):
//     Goggles of Truth Randomizer 0.7.4    Goggles of Truth Randomizer 0.7.3
//     Placement version: 0.7.3             Seed: ABCDEFGHJK
//     Seed: ABCDEFGHJK                     Settings string: eNq...
//     Settings string: eNq...
//     Test placements: Kokiri Forest Chest 1=Bomb Bag; Kokiri Forest Chest 3=Goron Bracelet   (test seeds only)
// Before 0.7.4 the release itself went into the seed's random stream, so an older file's logic version is its
// release.
//
// The file still says "Placement version:" (the line Zig writes and every existing seed folder has); only the code
// calls that value `logic_version`.
//
// Every String this module returns from parsing points into the text it was given (nothing is copied), as in Zig.
module goggles::core::seedinfo;
import std::core::dstring;
import std::collections::list;

<* A "LOCATION=ITEM" test placement that can't be read. Zig: error.InvalidTestPlacement. *>
excuse INVALID_TEST_PLACEMENT;

// Zig's std.mem.trim sets used here: values trim spaces and tabs, settings.txt lines also carriage returns.
const String VALUE_TRIM_SET @private = " \t";
const String LINE_TRIM_SET @private = " \t\r";

struct SeedInfo
{
	<* the release that made the folder ("0.7.4") *>
	String release;
	<* the release whose placements it has (version.c3); the file's "Placement version:" line *>
	String logic_version;
	String seed;
	String settings_string;
	<* a test seed's chosen placements ("" for a normal seed), as written by format_test_placements *>
	String test_placements;
}

<* Two builds of a seed have the same items in the same places (so the same saves fit both). *>
fn bool SeedInfo.has_same_placements(self, SeedInfo other)
{
	return self.logic_version == other.logic_version
		&& self.seed == other.seed
		&& self.settings_string == other.settings_string
		&& self.test_placements == other.test_placements;
}

<*
 A test seed's chosen placement (`goggles_cli generate --place "LOCATION=ITEM"`): the location is a location's name as
 the spoiler log shows it (or its id), the item an item's name as the spoiler log shows it (or its key).
*>
struct TestPlacement
{
	String location;
	String item;
}

<* "LOCATION=ITEM" -> a TestPlacement (pointing into `text`). *>
fn TestPlacement? parse_test_placement(String text)
{
	sz equals = text.index_of_char('=') ?? INVALID_TEST_PLACEMENT~!;
	String location = text[:equals].trim(VALUE_TRIM_SET);
	String item = text[equals + 1..].trim(VALUE_TRIM_SET);
	if (location.len == 0 || item.len == 0 || @ok(item.index_of_char('='))) return INVALID_TEST_PLACEMENT~;
	if (@ok(location.index_of_char(';')) || @ok(item.index_of_char(';'))) return INVALID_TEST_PLACEMENT~;
	return { .location = location, .item = item };
}

<* The settings.txt form: "LOCATION=ITEM; LOCATION=ITEM" ("" for none). The caller frees the result with `allocator`. *>
fn String format_test_placements(Allocator allocator, TestPlacement[] placements)
{
	@pool()
	{
		DString out;
		out.init(tmem);
		foreach (index, placement : placements)
		{
			if (index > 0) out.append("; ");
			out.appendf("%s=%s", placement.location, placement.item);
		}
		return out.copy_str(allocator);
	};
}

<*
 Reads format_test_placements' text back. The array is allocated with `allocator` (the caller frees it); its strings
 point into `text`. Blank parts ("a=b;;c=d", a trailing ";") are skipped, as in Zig.
*>
fn TestPlacement[]? parse_test_placements(Allocator allocator, String text)
{
	@pool()
	{
		List{TestPlacement} found;
		found.init(tmem);
		String remaining = text;
		bool has_more_parts = true;
		while (has_more_parts)
		{
			// Zig std.mem.splitScalar on ';': empty pieces are kept, the last one runs to the end of the text.
			String part = next_piece(&remaining, ';', &has_more_parts);
			if (part.trim(VALUE_TRIM_SET).len > 0) found.push(parse_test_placement(part)!);
		}
		return found.to_array(allocator);
	};
}

<*
 Takes the piece of `remaining` before the next `separator` and moves `remaining` past it, like one step of Zig's
 std.mem.splitScalar. With no separator left it returns all of `remaining` and clears `has_more`.
*>
fn String next_piece(String* remaining, char separator, bool* has_more) @private
{
	String text = *remaining;
	sz? separator_index = text.index_of_char(separator);
	if (catch separator_index)
	{
		*has_more = false;
		*remaining = text[:0];
		return text;
	}
	*remaining = text[separator_index + 1..];
	return text[:separator_index];
}

<*
 Reads settings.txt's text; empty (`~`) when it isn't one (no release line, seed or settings string). The returned
 strings point into `text`. Zig returned null there, so the fault carries no meaning beyond "not a settings.txt".
*>
fn SeedInfo? parse_settings_text(String text)
{
	String? release = NOT_A_SETTINGS_FILE~;
	String? logic_version = NOT_A_SETTINGS_FILE~;
	String? seed = NOT_A_SETTINGS_FILE~;
	String? settings_string = NOT_A_SETTINGS_FILE~;
	String test_placements = "";
	bool is_first_line = true;
	String remaining = text;
	bool has_more_lines = true;
	while (has_more_lines)
	{
		// Zig std.mem.splitScalar on '\n': the last piece runs to the end of the text (it may be empty).
		String raw_line = next_piece(&remaining, '\n', &has_more_lines);
		String line = raw_line.trim(LINE_TRIM_SET);
		if (is_first_line)
		{
			is_first_line = false;
			// "<program name> <release>": the release is the last word
			sz space = line.rindex_of_char(' ') ?? NOT_A_SETTINGS_FILE~!;
			release = line[space + 1..];
			continue;
		}
		if (try value = value_after(line, "Placement version:")) logic_version = value;
		if (try value = value_after(line, "Seed:")) seed = value;
		if (try value = value_after(line, "Settings string:")) settings_string = value;
		if (try value = value_after(line, "Test placements:")) test_placements = value;
	}
	String release_text = release!;
	if (release_text.len == 0) return NOT_A_SETTINGS_FILE~;
	return {
		.release = release_text,
		.logic_version = logic_version ?? release_text,
		.seed = seed!,
		.settings_string = settings_string!,
		.test_placements = test_placements,
	};
}

<* The text isn't a settings.txt (Zig returned null). *>
excuse NOT_A_SETTINGS_FILE;

<* A settings.txt line without the label asked for, or with nothing after it. *>
excuse NO_VALUE @private;

<* The trimmed value after `label` on a line that starts with it; empty (`~`) when absent or blank. *>
fn String? value_after(String line, String label) @private
{
	if (!line.starts_with(label)) return NO_VALUE~;
	String value = line[label.len..].trim(VALUE_TRIM_SET);
	if (value.len == 0) return NO_VALUE~;
	return value;
}
