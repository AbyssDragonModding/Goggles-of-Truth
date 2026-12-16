// The world data the Archipelago world (the apworld) is made from (docs/ARCHIPELAGO.md, step 2): every item and
// location of the scanned game with its Archipelago id, the options the logic reads, and the logic's rules as trees
// (archipelago/rules.c3), written as one JSON file. The apworld is thin Python: it reads this file and evaluates the
// trees, so the logic stays written once, here in C3.
//
// The JSON (FORMAT_VERSION 1):
//   { "format", "game", "release", "logic_version", "item_id_base", "location_id_base",
//     "options":   [ { "name", "kind": "flag" | "choice" | "number" | "per_key_dungeon", "choices"?: [...] } ],
//     "key_dungeons": [ dungeon names, KEY_DUNGEONS order: the index of a per_key_dungeon option ],
//     "items":     [ { "key", "name", "id", "progression" } ],
//     "locations": [ { "key", "name", "id", "region", "dungeon", "category", "vanilla", "rule" } ],
//     "rules":     { "<name>": <rule>, ... },
//     "locations_hash": the slot plans' check (slot_plan.c3),
//     "default_plan":   the slot plan of the default settings (seed DEFAULT_PLAN_SEED), for a player without one }
// A rule is true / false, or one object:
//   { "all": [rules] }, { "any": [rules] }, { "not": rule }, { "if": rule, "then": rule, "else": rule },
//   { "has": item key, "count": n } or { "has": item key, "count_option": option },
//   { "sum": [item keys], "count": n }   (the copies of the items together),
//   { "owned": [item keys], "count": n } or { "owned": [...], "count_option": option }   (how many are owned),
//   { "option": name } or { "option": name, "index": key dungeon },   { "option_is": name, "value": choice name },
//   { "rule": name }   (a named rule of "rules").
//
// The items: the scanned game's, and those the generator makes (key rings, boss keys, maps and compasses, progressive
// lines, the Bronze Scale and the Ladder): the export makes the plans of the default settings and of every preset first,
// which add them to the world's item table, and adds the maps and compasses and the Bronze Scale by name.
//
// Archipelago ids: an item's and a location's id come from its key (the item key, the location's stable id) by
// stable_id, so they stay the same from one export to the next whatever else changes; a clash is a fault.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature (the window's Debug and Release builds), as everything Archipelago.
module goggles::archipelago::world_data @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::rules, goggles::archipelago::slot_plan, goggles::logic::logic, goggles::logic::progressive;
import goggles::settings::settings, goggles::settings::table;
import goggles::game::world, goggles::generator::fill;
import goggles::core::fs, goggles::platform::longshot, goggles::version;
import std::collections::list, std::hash::fnv64a;

const int FORMAT_VERSION = 1;
const String GAME_NAME = "OoT Remake Goggles of Truth";
<* The seed name of the world data's default slot plan. *>
const String DEFAULT_PLAN_SEED = "archipelago";
<* The world data's file name in the export folder. *>
const String FILE_NAME = "world_data.json";
<* Item ids are ITEM_ID_BASE plus 32 bits of the key's hash, location ids LOCATION_ID_BASE plus: below 2^53 (what
   Archipelago's JSON clients read exactly), and apart from each other. *>
const long ITEM_ID_BASE = 0x47_0000_0000;
const long LOCATION_ID_BASE = 0x48_0000_0000;

<* Two items or two locations got the same id or name (the export's fault message says which). *>
excuse ID_CLASH;
<* The export folder or file couldn't be written. *>
excuse WRITE_FAILED;
<* A plan of the default settings or a preset couldn't be made (`problem` says which). *>
excuse PLAN_FAILED;

<* The Archipelago id of `key` (an item key or a location id) above `base`. *>
fn long stable_id(long base, String key) => base + (long)(fnv64a::hash(key) & 0xFFFF_FFFF);

// ------------------------------------------------------------------------------------------------- rules as JSON

fn void append_string(DString* out, String text) @local => longshot::append_json_string(out, text);

fn void append_string_or_null(DString* out, bool present, String text) @local
{
	if (present)
	{
		append_string(out, text);
	}
	else
	{
		out.append("null");
	}
}

fn void append_item_keys(DString* out, Item[] items) @local
{
	out.append_char('[');
	foreach (index, item : items)
	{
		if (index > 0) out.append_char(',');
		append_string(out, item.key());
	}
	out.append_char(']');
}

fn void append_count(DString* out, Rule* rule) @local
{
	if (rule.count_from_option)
	{
		out.append(",\"count_option\":");
		append_string(out, rule.option.name());
	}
	else
	{
		out.appendf(",\"count\":%d", rule.count);
	}
}

<* The name of an enum option's choice `ordinal`. *>
fn String choice_name(LogicOption option, usz ordinal) @local
{
	switch (option)
	{
		case OPEN_FOREST: return logic::OPEN_FOREST_NAMES[ordinal];
		case RAINBOW_BRIDGE: return logic::BRIDGE_NAMES[ordinal];
		default: abort("archipelago export: %s has no choices", option.name());
	}
}

<* `rule` as JSON (the file's rule format). *>
fn void append_rule(DString* out, Rule* rule)
{
	switch (rule.op)
	{
		case CONSTANT:
			out.append(rule.value ? "true" : "false");
		case ALL:
		case ANY:
			out.append(rule.op == ALL ? "{\"all\":[" : "{\"any\":[");
			foreach (index, part : rule.parts)
			{
				if (index > 0) out.append_char(',');
				append_rule(out, part);
			}
			out.append("]}");
		case NOT:
			out.append("{\"not\":");
			append_rule(out, rule.parts[0]);
			out.append_char('}');
		case SELECT:
			out.append("{\"if\":");
			append_rule(out, rule.parts[0]);
			out.append(",\"then\":");
			append_rule(out, rule.parts[1]);
			out.append(",\"else\":");
			append_rule(out, rule.parts[2]);
			out.append_char('}');
		case HAS:
			out.append("{\"has\":");
			append_string(out, rule.items[0].key());
			append_count(out, rule);
			out.append_char('}');
		case SUM_AT_LEAST:
			out.append("{\"sum\":");
			append_item_keys(out, rule.items);
			append_count(out, rule);
			out.append_char('}');
		case OWNED_AT_LEAST:
			out.append("{\"owned\":");
			append_item_keys(out, rule.items);
			append_count(out, rule);
			out.append_char('}');
		case OPTION:
			out.append("{\"option\":");
			append_string(out, rule.option.name());
			if (rule.option == KEY_RING || rule.option == BOSS_KEY_ITEM) out.appendf(",\"index\":%d", rule.option_index);
			out.append_char('}');
		case OPTION_IS:
			out.append("{\"option_is\":");
			append_string(out, rule.option.name());
			out.append(",\"value\":");
			append_string(out, choice_name(rule.option, rule.option_value));
			out.append_char('}');
		case REFERENCE:
			out.append("{\"rule\":");
			append_string(out, rule.reference);
			out.append_char('}');
	}
}

// ------------------------------------------------------------------------------------------------- options

fn void append_options(DString* out) @local
{
	out.append("\"options\":[");
	foreach (index, option : LogicOption::values)
	{
		if (index > 0) out.append_char(',');
		out.append("{\"name\":");
		append_string(out, option.name());
		switch (option)
		{
			case OPEN_FOREST:
			case RAINBOW_BRIDGE:
				out.append(",\"kind\":\"choice\",\"choices\":[");
				String[] names = &logic::BRIDGE_NAMES;
				if (option == OPEN_FOREST) names = &logic::OPEN_FOREST_NAMES;
				foreach (choice_index, name : names)
				{
					if (choice_index > 0) out.append_char(',');
					append_string(out, name);
				}
				out.append_char(']');
			case BRIDGE_MEDALLIONS:
			case BRIDGE_TOKENS:
				out.append(",\"kind\":\"number\"");
			case KEY_RING:
			case BOSS_KEY_ITEM:
				out.append(",\"kind\":\"per_key_dungeon\"");
			default:
				out.append(",\"kind\":\"flag\"");
		}
		out.append_char('}');
	}
	out.append("],\"key_dungeons\":[");
	foreach (index, dungeon : logic::KEY_DUNGEONS)
	{
		if (index > 0) out.append_char(',');
		append_string(out, dungeon.name);
	}
	out.append(']');
}

// ------------------------------------------------------------------------------------------------- the export

<*
 The name `name` gets in the file: as it is when no earlier one has it, else "name [key]" (Archipelago names must
 differ; two dungeons' small keys can share a name). Records the id and the name. Faults: ID_CLASH when the id was
 seen (`problem`, in `problem_allocator`, says which).
*>
fn String? unique_name(Allocator allocator, List{long}* ids, List{String}* names, long id, String name, String key,
	Allocator problem_allocator, String* problem) @local
{
	if (ids.contains(id))
	{
		*problem = string::format(problem_allocator, "two Archipelago ids are %d (one is %s's)", id, key);
		return ID_CLASH~;
	}
	String chosen = name;
	foreach (seen : *names)
	{
		if (seen == name)
		{
			chosen = string::format(allocator, "%s [%s]", name, key);
			break;
		}
	}
	ids.push(id);
	names.push(chosen);
	return chosen;
}

<*
 Adds the items the generator makes to the world's item table: the plans of the default settings and of every preset
 (key rings, boss keys, progressive lines and what their pools need), and by name the maps and compasses of Maps &
 Compasses Anywhere and the Bronze Scale. Faults: PLAN_FAILED (`problem`, in `problem_allocator`, says which).
*>
fn void? add_generator_items(World* game_world, Allocator problem_allocator, String* problem)
{
	for (usz dungeon = 0; dungeon < logic::MAP_DUNGEONS.len; dungeon++)
	{
		@pool()
		{
			game_world.items.intern(logic::map_item_key(tmem, dungeon, false));
			game_world.items.intern(logic::map_item_key(tmem, dungeon, true));
		};
	}
	game_world.items.intern(progressive::BRONZE_SCALE_KEY);
	bool bronze_scale_line = game_world.bronze_scale_line;
	defer game_world.bronze_scale_line = bronze_scale_line;
	for (usz preset = 0; preset <= table::PRESETS.len; preset++)
	{
		DynamicArenaAllocator arena;
		arena.init(mem, 256 * 1024);
		defer arena.free();
		Settings* chosen = alloc::new(&arena, Settings);
		*chosen = settings::defaults();
		String name = "the default settings";
		if (preset < table::PRESETS.len)
		{
			*chosen = settings::apply_preset(*chosen, &table::PRESETS[preset]);
			name = table::PRESETS[preset].name;
		}
		if (catch slot_plan::make_plan(&arena, game_world, chosen, DEFAULT_PLAN_SEED))
		{
			*problem = string::format(problem_allocator, "the plan of %s couldn't be made", name);
			return PLAN_FAILED~;
		}
	}
}

<*
 The world data of `game_world` as JSON, in `allocator` (a heap allocator: the text grows inside a scratch pool). The
 world's item table gains the generator's items (add_generator_items). Faults: ID_CLASH, PLAN_FAILED (`problem`, in
 `problem_allocator`, says which).
*>
fn String? world_data_json(Allocator allocator, World* game_world, Allocator problem_allocator, String* problem)
{
	add_generator_items(game_world, problem_allocator, problem)!;
	String default_plan;
	{
		Settings defaults = settings::defaults();
		String? made = slot_plan::slot_plan_json(mem, game_world, &defaults, DEFAULT_PLAN_SEED);
		if (catch made)
		{
			*problem = "the plan of the default settings couldn't be made".copy(problem_allocator);
			return PLAN_FAILED~;
		}
		default_plan = made;
	}
	defer default_plan.free(mem);

	RuleSet rule_set;
	rule_set.init(allocator);
	defer rule_set.free();

	DString out;
	out.init(allocator, 1024 * 1024);
	out.appendf("{\"format\":%d,\"game\":", FORMAT_VERSION);
	append_string(&out, GAME_NAME);
	out.append(",\"release\":");
	append_string(&out, version::RELEASE_VERSION);
	out.append(",\"logic_version\":");
	append_string(&out, version::LOGIC_VERSION);
	out.appendf(",\"item_id_base\":%d,\"location_id_base\":%d,", ITEM_ID_BASE, LOCATION_ID_BASE);
	append_options(&out);

	@pool()
	{
		List{long} ids;
		ids.tinit();
		List{String} names;
		names.tinit();

		out.append(",\"items\":[");
		for (usz item = 0; item < (usz)game_world.items.count(); item++)
		{
			ItemId item_id = (ItemId)item;
			String key = game_world.items.name(item_id);
			long id = stable_id(ITEM_ID_BASE, key);
			String? name = unique_name(tmem, &ids, &names, id, game_world.item_name_by_id(tmem, item_id), key, problem_allocator, problem);
			if (catch failure = name)
			{
				out.free();
				return failure~;
			}
			if (item > 0) out.append_char(',');
			out.append("{\"key\":");
			append_string(&out, key);
			out.append(",\"name\":");
			append_string(&out, name);
			out.appendf(",\"id\":%d,\"progression\":%s}", id, logic::is_read_by_logic(item_id) ? "true" : "false");
		}

		ids.clear();
		names.clear();
		out.append("],\"locations\":[");
		foreach (usz index, &location : game_world.locations)
		{
			long id = stable_id(LOCATION_ID_BASE, location.id);
			String? name = unique_name(tmem, &ids, &names, id, location.name, location.id, problem_allocator, problem);
			if (catch failure = name)
			{
				out.free();
				return failure~;
			}
			if (index > 0) out.append_char(',');
			out.append("{\"key\":");
			append_string(&out, location.id);
			out.append(",\"name\":");
			append_string(&out, name);
			out.appendf(",\"id\":%d,\"region\":", id);
			append_string_or_null(&out, location.has_region(), location.region);
			out.append(",\"dungeon\":");
			append_string_or_null(&out, location.has_dungeon(), location.dungeon);
			out.append(",\"category\":");
			append_string(&out, location.category.tag_name());
			out.append(",\"vanilla\":");
			append_string(&out, game_world.items.name(location.vanilla));
			out.append(",\"rule\":");
			append_rule(&out, rule_set.location_rule(fill::location_rule_for(location, &game_world.items)));
			out.append_char('}');
		}
	};

	out.append("],\"rules\":{");
	foreach (index, entry : rule_set.named)
	{
		if (index > 0) out.append_char(',');
		append_string(&out, entry.name);
		out.append_char(':');
		append_rule(&out, entry.rule);
	}
	out.appendf("},\"locations_hash\":\"%016x\",\"default_plan\":", slot_plan::locations_hash(game_world));
	out.append(default_plan);
	out.append("}\n");
	defer out.free();
	return out.copy_str(allocator);
}

<*
 Writes the world data of `game_world` to `folder`/FILE_NAME (the folder is made when missing) and returns the file's
 path, in `allocator`. Faults: ID_CLASH (`problem`, in `allocator`, says which), WRITE_FAILED.
*>
fn String? export_world_data(Allocator allocator, World* game_world, String folder, String* problem)
{
	String json = world_data_json(mem, game_world, allocator, problem)!;
	defer json.free(mem);
	if (catch fs::make_path(folder)) return WRITE_FAILED~;
	String path = fs::join(allocator, folder, FILE_NAME);
	if (catch fs::write_all(path, json))
	{
		path.free(allocator);
		return WRITE_FAILED~;
	}
	return path;
}
