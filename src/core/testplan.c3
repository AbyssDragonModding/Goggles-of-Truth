// Test plans: one TOML file that describes a test seed (`goggles_cli test <plan.test.toml>`). Zig src/core/testplan.zig.
//
// A plan says which seed to make (name, seed, settings, items kept away from chosen locations) and how a new game
// starts in it: items at chosen locations, where Link appears (scene, start spot or coordinates, age, an event that
// plays on arrival), the time of day, the items he already owns, quest steps, save flags and which cutscenes count as
// seen. test_plans/TEMPLATE.test.toml explains every key; `goggles_cli test-catalog` lists the names the game accepts.
//
// This file only reads and checks the plan's shape (types, required keys, duplicates). Whether a scene, start spot,
// quest, flag or item exists is checked against the game by generator/teststart.
//
// The plan's text is copied into the seed folder (`test_plan.toml`), so rebuilding the seed makes the same start
// again. The placements also go into settings.txt ("Test placements:"), as they always have, because they decide
// where items are and so which saves fit the seed.
//
// Memory: like the Zig code (which was given an arena), nothing is freed piecewise. Strings point into the plan's text
// or are allocated with the allocator given to `parse`: pass `tmem` inside a `@pool()` or an arena, and keep the text
// alive as long as the plan.
module goggles::core::testplan;
import goggles::formats::toml;
import goggles::core::seedinfo;
import goggles::core::fs;
import std::collections::list;

<* The plan's file name inside a seed folder. *>
const String FILE_NAME_IN_SEED_FOLDER = "test_plan.toml";

<* The plan isn't one this program can use; `Problem.message` says why. Zig: error.InvalidPlan. *>
excuse INVALID_PLAN;
<* The seed folder has no plan, or it can't be read (Zig: `readFromSeedFolder` returning null). *>
excuse NO_PLAN_IN_SEED_FOLDER;

enum Age : char
{
	CHILD,
	ADULT,
}

<* Where a new game puts Link (instead of outside the Kokiri Shop). *>
struct Spawn
{
	<* a scene ("KokiriForest") or one age's version of it ("KokiriForest_Adult"), as `test-catalog` lists them *>
	String scene;
	<* a start spot of that scene by name; "" = the coordinates below, or the scene's default spot *>
	String start_spot;
	<* `position` is set (Zig: `position` not null); false = use the start spot *>
	bool has_position;
	<* exact coordinates in the scene (as the catalog's start spots show them) *>
	float[3] position;
	<* which way Link faces with `position`, in degrees around the vertical axis (0 = the scene's +Z) *>
	float facing_degrees;
	<* an event that starts as soon as the scene is loaded (an EventSetting row, e.g. "SageRoom_MeetRauru"); "" = none *>
	String boot_event;
}

enum FlagValueKind : char
{
	BOOLEAN,
	INTEGER,
	<* an Enum flag's value by name ("Step04") *>
	ENUM_VALUE,
}

<* A save flag's value. Zig's tagged union `FlagValue` becomes a kind plus the field that kind uses. *>
struct FlagValue
{
	FlagValueKind kind;
	union
	{
		bool boolean;
		long integer;
		String enum_value;
	}
}

<* A save flag a new game starts with, by its name in the game's save data. *>
struct FlagSetting
{
	String name;
	FlagValue value;
}

<* A quest (a "challenge": DoorOfTime, Get_StoneOfForest...) and the step a new game starts it at. *>
struct QuestStep
{
	String quest;
	String step;
}

<*
 What a test seed changes about a new game, apart from the item placements.
 Zig's optional fields become a `has_...` flag beside the value. A zeroed StartSetup is Zig's `.{}`.
*>
struct StartSetup
{
	<* false: Link's age isn't changed (child, unless the scene is an adult one) *>
	bool has_age;
	Age age;
	<* false: the normal start outside the Kokiri Shop *>
	bool has_spawn;
	Spawn spawn;
	<* false: the normal time *>
	bool has_time_hour;
	<* 0-23 *>
	char time_hour;
	<* items owned from the start, by the names the spoiler log uses (or item keys) *>
	String[] items;
	QuestStep[] quests;
	FlagSetting[] flags;
	<* cutscenes that count as already seen (they won't play) / not seen yet (they play again), by event name *>
	String[] seen_cutscenes;
	String[] unseen_cutscenes;
}

fn bool StartSetup.is_empty(&self)
{
	return !self.has_age && !self.has_spawn && !self.has_time_hour && self.items.len == 0
		&& self.quests.len == 0 && self.flags.len == 0 && self.seen_cutscenes.len == 0 && self.unseen_cutscenes.len == 0;
}

<* A zeroed TestPlan has Zig's defaults: every text "", every list empty, `start` empty. *>
struct TestPlan
{
	<* the seed folder becomes GoT_<name> (or its legacy GogglesOfTruth_<name> folder, when only that one exists) *>
	String name;
	<* "" = a random seed *>
	String seed;
	<* "" = no settings string: the preset's or the user's settings *>
	String settings_string;
	<* "" = no preset *>
	String preset;
	<* [settings]: user_settings.toml keys changed on top of the settings above *>
	toml::Entry[] setting_overrides;
	<* [place]: location = item *>
	TestPlacement[] placements;
	<* [forbid]: location = item or [items], as Item Restrictions entries ("Location | Item"), added to the settings'
	   own (settings::parse_item_restriction reads them) *>
	String[] item_restrictions;
	StartSetup start;
	<* [cosmetics]: colors as user_settings.toml's [cosmetics] table writes them (settings/cosmetics); they never change
	   placements *>
	toml::Entry[] cosmetics_entries;
}

<* Why a plan was refused (set when `parse` returns INVALID_PLAN). *>
struct Problem
{
	String message;
}

const String[*] KNOWN_TABLES @private = { "", "settings", "place", "forbid", "start", "quests", "flags", "cutscenes", "cosmetics" };
const String[*] KNOWN_TOP_KEYS @private = { "name", "seed", "settings_string", "preset" };
const String[*] KNOWN_START_KEYS @private = { "age", "scene", "start_spot", "position", "facing", "boot_event", "time", "items" };
const String[*] KNOWN_CUTSCENES_KEYS @private = { "seen", "unseen" };

<*
 Reads a plan. Strings point into `text` or are allocated with `allocator` (use an arena or `tmem`). On INVALID_PLAN,
 `problem.message` (allocated with `allocator`) says what is wrong, in words a tester can act on.
 @return? INVALID_PLAN
*>
fn TestPlan? parse(Allocator allocator, String text, Problem* problem)
{
	sz bad_line = 0;
	toml::Document? parsed = toml::parse(allocator, text, &bad_line);
	if (catch parsed)
	{
		return refuse(allocator, problem, "line %d is not TOML this program reads (strings need quotes; tables are [name])", bad_line)~;
	}
	toml::Document document = parsed;
	foreach (table : document.tables)
	{
		if (!is_listed(&KNOWN_TABLES, table.name))
		{
			return refuse(allocator, problem, "unknown table [%s] (known: [settings], [place], [forbid], [start], [quests], [flags], [cutscenes], [cosmetics])", table.name)~;
		}
	}

	// the reader always makes the "" table (keys before the first [table]), so this can't fail
	toml::Table* top = document.table("")!!;
	refuse_unknown_keys(allocator, problem, top, "", &KNOWN_TOP_KEYS)!;
	TestPlan plan = { .name = required_string(allocator, problem, top, "", "name")! };
	if (!is_valid_seed_name(plan.name))
	{
		return refuse(allocator, problem, "name = \"%s\": use letters, digits, '-' and '_' only (it becomes the folder name)", plan.name)~;
	}
	// a missing key leaves the field "", as Zig's `orelse ""`
	read_optional_string(allocator, problem, top, "", "seed", &plan.seed)!;
	read_optional_string(allocator, problem, top, "", "settings_string", &plan.settings_string)!;
	read_optional_string(allocator, problem, top, "", "preset", &plan.preset)!;

	if (try table = document.table("settings")) plan.setting_overrides = table.entries.array_view();
	if (try table = document.table("cosmetics")) plan.cosmetics_entries = table.entries.array_view();

	if (try table = document.table("place")) plan.placements = read_place_table(allocator, problem, table)!;
	if (try table = document.table("forbid")) plan.item_restrictions = read_forbid_table(allocator, problem, table)!;
	if (try table = document.table("start")) read_start_table(allocator, problem, table, &plan.start)!;

	if (try table = document.table("quests"))
	{
		QuestStep[] quests = alloc::new_array(allocator, QuestStep, table.entries.len());
		foreach (index, entry : table.entries.array_view())
		{
			if (entry.value.kind != STRING)
			{
				return refuse(allocator, problem, "[quests] %s: the step must be a quoted name such as \"Step02\" or \"Complete\"", entry.key)~;
			}
			quests[index] = { .quest = entry.key, .step = entry.value.string };
		}
		plan.start.quests = quests;
	}

	if (try table = document.table("flags"))
	{
		FlagSetting[] flags = alloc::new_array(allocator, FlagSetting, table.entries.len());
		foreach (index, entry : table.entries.array_view())
		{
			FlagValue value;
			switch (entry.value.kind)
			{
				case BOOL: value = { .kind = BOOLEAN, .boolean = entry.value.boolean };
				case INT: value = { .kind = INTEGER, .integer = entry.value.integer };
				case STRING: value = { .kind = ENUM_VALUE, .enum_value = entry.value.string };
				default:
					return refuse(allocator, problem, "[flags] \"%s\": the value must be true/false, a whole number or a quoted value name", entry.key)~;
			}
			flags[index] = { .name = entry.key, .value = value };
		}
		plan.start.flags = flags;
	}

	if (try table = document.table("cutscenes"))
	{
		refuse_unknown_keys(allocator, problem, table, "cutscenes", &KNOWN_CUTSCENES_KEYS)!;
		plan.start.seen_cutscenes = optional_string_list(allocator, problem, table, "cutscenes", "seen")!;
		plan.start.unseen_cutscenes = optional_string_list(allocator, problem, table, "cutscenes", "unseen")!;
		foreach (seen : plan.start.seen_cutscenes)
		{
			if (is_listed(plan.start.unseen_cutscenes, seen))
			{
				return refuse(allocator, problem, "[cutscenes] %s is both seen and unseen", seen)~;
			}
		}
	}
	return plan;
}

<* [place]: "Location" = "Item", read as the "LOCATION=ITEM" test placements `goggles_cli generate --place` takes. *>
fn TestPlacement[]? read_place_table(Allocator allocator, Problem* problem, toml::Table* table) @private
{
	TestPlacement[] placements = alloc::new_array(allocator, TestPlacement, table.entries.len());
	foreach (index, entry : table.entries.array_view())
	{
		if (entry.value.kind != STRING)
		{
			return refuse(allocator, problem, "[place] \"%s\": the item must be a quoted name", entry.key)~;
		}
		String text_form = string::format(allocator, "%s=%s", entry.key, entry.value.string);
		TestPlacement? placement = seedinfo::parse_test_placement(text_form);
		if (catch placement)
		{
			return refuse(allocator, problem, "[place] \"%s\" = \"%s\": names can't contain '=' or ';'", entry.key, entry.value.string)~;
		}
		placements[index] = placement;
		foreach (earlier : placements[:index])
		{
			if (earlier.location == placements[index].location)
			{
				return refuse(allocator, problem, "[place] \"%s\" is listed twice", entry.key)~;
			}
		}
	}
	return placements;
}

fn void? read_start_table(Allocator allocator, Problem* problem, toml::Table* table, StartSetup* start) @private
{
	refuse_unknown_keys(allocator, problem, table, "start", &KNOWN_START_KEYS)!;
	String age_text;
	if (read_optional_string(allocator, problem, table, "start", "age", &age_text)!)
	{
		// Zig std.meta.stringToEnum: the exact tag name
		if (age_text == "child")
		{
			start.age = CHILD;
		}
		else if (age_text == "adult")
		{
			start.age = ADULT;
		}
		else
		{
			return refuse(allocator, problem, "[start] age = \"%s\": use \"child\" or \"adult\"", age_text)~;
		}
		start.has_age = true;
	}
	// a missing key leaves the text "", as Zig's `orelse ""`
	String scene;
	String start_spot;
	String boot_event;
	bool has_scene = read_optional_string(allocator, problem, table, "start", "scene", &scene)!;
	bool has_start_spot = read_optional_string(allocator, problem, table, "start", "start_spot", &start_spot)!;
	bool has_boot_event = read_optional_string(allocator, problem, table, "start", "boot_event", &boot_event)!;

	bool has_position = false;
	float[3] position = { 0, 0, 0 };
	if (try value = table.get("position"))
	{
		if (value.kind != ARRAY) return refuse(allocator, problem, "[start] position must be [x, y, z]")~;
		toml::Value[] numbers = value.array;
		if (numbers.len != 3) return refuse(allocator, problem, "[start] position must have three numbers [x, y, z]")~;
		foreach (axis, number : numbers)
		{
			double? coordinate = number.as_number();
			if (catch coordinate) return refuse(allocator, problem, "[start] position must be numbers [x, y, z]")~;
			// Zig @floatCast: the nearest float
			position[axis] = (float)coordinate;
		}
		has_position = true;
	}
	float facing = 0;
	if (try value = table.get("facing"))
	{
		double? degrees = value.as_number();
		if (catch degrees) return refuse(allocator, problem, "[start] facing must be a number of degrees")~;
		facing = (float)degrees;
	}
	if (has_scene)
	{
		if (has_start_spot && has_position) return refuse(allocator, problem, "[start] give start_spot or position, not both")~;
		start.spawn = {
			.scene = scene,
			.start_spot = start_spot,
			.has_position = has_position,
			.position = position,
			.facing_degrees = facing,
			.boot_event = boot_event,
		};
		start.has_spawn = true;
	}
	else if (has_start_spot || has_position || has_boot_event || @ok(table.get("facing")))
	{
		return refuse(allocator, problem, "[start] start_spot, position, facing and boot_event need a scene")~;
	}
	if (try value = table.get("time"))
	{
		if (value.kind != INT) return refuse(allocator, problem, "[start] time must be an hour from 0 to 23")~;
		long hour = value.integer;
		if (hour < 0 || hour > 23) return refuse(allocator, problem, "[start] time = %d: use an hour from 0 to 23", hour)~;
		start.time_hour = (char)hour;
		start.has_time_hour = true;
	}
	start.items = optional_string_list(allocator, problem, table, "start", "items")!;
}

<*
 [forbid]: "Location" = "Item" or ["Item", ...] -> one "Location | Item" entry per item (the Item Restrictions setting's
 form; '|' is its separator, so names can't hold one).
*>
fn String[]? read_forbid_table(Allocator allocator, Problem* problem, toml::Table* table) @private
{
	List{String} restrictions;
	restrictions.init(allocator);
	foreach (&entry : table.entries.array_view())
	{
		toml::Value[] items;
		switch (entry.value.kind)
		{
			case STRING: items = (&entry.value)[:1];
			case ARRAY: items = entry.value.array;
			default: return refuse(allocator, problem, "[forbid] \"%s\": give a quoted item name or a list of them", entry.key)~;
		}
		if (items.len == 0) return refuse(allocator, problem, "[forbid] \"%s\": the list is empty", entry.key)~;
		foreach (item : items)
		{
			if (item.kind != STRING) return refuse(allocator, problem, "[forbid] \"%s\": item names must be quoted", entry.key)~;
			if (@ok(entry.key.index_of_char('|')) || @ok(item.string.index_of_char('|')))
			{
				// the key is named even when the '|' is in the item, as in Zig
				return refuse(allocator, problem, "[forbid] \"%s\": names can't contain '|'", entry.key)~;
			}
			restrictions.push(string::format(allocator, "%s | %s", entry.key, item.string));
		}
	}
	return restrictions.array_view();
}

<* Keeps the reason a plan is refused and returns INVALID_PLAN, so a caller writes `return refuse(...)~;`. *>
fn fault refuse(Allocator allocator, Problem* problem, String format, args...) @private @format(2)
{
	problem.message = string::format(allocator, format, ...args);
	return INVALID_PLAN;
}

fn void? refuse_unknown_keys(Allocator allocator, Problem* problem, toml::Table* table, String table_name, String[] known_keys) @private
{
	toml::Entry[] entries = table.entries.array_view();
	foreach (index, entry : entries)
	{
		if (!is_listed(known_keys, entry.key))
		{
			if (table_name.len == 0) return refuse(allocator, problem, "unknown key %s at the top of the plan", entry.key)~;
			return refuse(allocator, problem, "unknown key %s in [%s]", entry.key, table_name)~;
		}
		foreach (earlier : entries[:index])
		{
			if (earlier.key == entry.key) return refuse(allocator, problem, "%s is given twice", entry.key)~;
		}
	}
}

<*
 Reads the text at `key` into `value` and returns true, or returns false (leaving `value` alone) when the key isn't
 there. A value that isn't text refuses the plan. Zig: `optionalString` returning `?[]const u8` (C3 has no optional
 inside an optional, so presence is the bool).
*>
fn bool? read_optional_string(Allocator allocator, Problem* problem, toml::Table* table, String table_name, String key, String* value) @private
{
	toml::Value? found = table.get(key);
	if (catch found) return false;
	if (found.kind != STRING)
	{
		return refuse(allocator, problem, "%s%s%s must be a quoted text", table_name.len > 0 ? "[" : "", table_name, key)~;
	}
	*value = found.string;
	return true;
}

fn String? required_string(Allocator allocator, Problem* problem, toml::Table* table, String table_name, String key) @private
{
	String value;
	if (!read_optional_string(allocator, problem, table, table_name, key, &value)!)
	{
		return refuse(allocator, problem, "the plan needs %s = \"...\"", key)~;
	}
	if (value.len == 0) return refuse(allocator, problem, "%s can't be empty", key)~;
	return value;
}

<* The list of texts at `key`, or an empty list when the key isn't there. *>
fn String[]? optional_string_list(Allocator allocator, Problem* problem, toml::Table* table, String table_name, String key) @private
{
	toml::Value? found = table.get(key);
	if (catch found) return {};
	if (found.kind != ARRAY) return refuse(allocator, problem, "[%s] %s must be a list such as [\"A\", \"B\"]", table_name, key)~;
	toml::Value[] items = found.array;
	String[] texts = alloc::new_array(allocator, String, items.len);
	foreach (index, item : items)
	{
		if (item.kind != STRING) return refuse(allocator, problem, "[%s] %s must list quoted names", table_name, key)~;
		texts[index] = item.string;
	}
	return texts;
}

fn bool is_listed(String[] list, String name) @private
{
	foreach (entry : list)
	{
		if (entry == name) return true;
	}
	return false;
}

<* A folder name the game and every OS accept: letters, digits, '-' and '_' (ASCII only, as Zig's std.ascii). *>
fn bool is_valid_seed_name(String name) @private
{
	if (name.len == 0 || name.len > 64) return false;
	foreach (c : name)
	{
		if (!(c.is_alnum() || c == '-' || c == '_')) return false;
	}
	return true;
}

<*
 The plan stored in a seed folder (made by `goggles_cli test`), allocated with `allocator`. NO_PLAN_IN_SEED_FOLDER for
 a seed without one, and also for a plan that can't be read: the seed is then rebuilt with the normal start (the caller
 says so). Zig returned null for both and passed OutOfMemory on; C3 passes fs::OUT_OF_MEMORY on.
 @return? NO_PLAN_IN_SEED_FOLDER, fs::OUT_OF_MEMORY
*>
fn String? read_from_seed_folder(Allocator allocator, String seed_folder)
{
	@pool()
	{
		String path = fs::join(tmem, seed_folder, FILE_NAME_IN_SEED_FOLDER);
		if (!fs::is_file(path)) return NO_PLAN_IN_SEED_FOLDER~;
		char[]? data = fs::read_all(allocator, path);
		if (catch failure = data)
		{
			if (failure == fs::OUT_OF_MEMORY) return failure~;
			return NO_PLAN_IN_SEED_FOLDER~;
		}
		return (String)data;
	};
}
