// Tests for goggles::archipelago::world_data (src/archipelago/world_data.c3): the world data file the apworld reads.
// The rules are read back from the JSON and evaluated as the apworld evaluates them (eval_json_rule: a C3 copy of the
// Python), then compared with logic.c3 on random item sets and options: so the file format, not only the rule trees,
// gives the logic's answers. Debug builds only (the GOGGLES_ARCHIPELAGO feature).
module goggles::tests::archipelago::world_data @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::world_data, goggles::archipelago::rules, goggles::archipelago::slot_plan;
import goggles::tests::archipelago::rules_test;
import goggles::logic::logic, goggles::game::world, goggles::generator::fill;
import goggles::core::fs, goggles::core::progress;
import std::encoding::json, std::collections::object, std::io;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

// ------------------------------------------------------------------------------------------------- the JSON evaluator

<* What a JSON rule is evaluated against: the items, the options and the file's named rules (memoized per state). *>
struct JsonEvaluation
{
	State* state;
	Object* named_rules;
	Object* memo;
}

fn Item item_of_key(String key) @local
{
	foreach (usz index, item_key : logic::ITEM_KEYS) if (item_key == key) return Item::from_ordinal(index);
	abort("world_data_test: no item %s", key);
}

fn LogicOption option_of_name(String name) @local
{
	foreach (usz index, option_name : rules::OPTION_NAMES) if (option_name == name) return LogicOption::from_ordinal(index);
	abort("world_data_test: no option %s", name);
}

fn long json_count(JsonEvaluation* e, Object* rule) @local
{
	if (rule.has_key("count_option")) return rules::option_number(e.state.options, option_of_name(rule.get_string("count_option")!!));
	return rule.get_long("count")!!;
}

<* `rule` (the file's format) in the evaluation's state: what the apworld's Python does. *>
fn bool eval_json_rule(JsonEvaluation* e, Object* rule)
{
	if (rule.is_bool()) return rule.b;
	State* s = e.state;
	if (rule.has_key("all"))
	{
		Object* parts = rule.get("all")!!;
		for (sz i = 0; i < parts.get_len(); i++) if (!eval_json_rule(e, parts.get_at(i))) return false;
		return true;
	}
	if (rule.has_key("any"))
	{
		Object* parts = rule.get("any")!!;
		for (sz i = 0; i < parts.get_len(); i++) if (eval_json_rule(e, parts.get_at(i))) return true;
		return false;
	}
	if (rule.has_key("not")) return !eval_json_rule(e, rule.get("not")!!);
	if (rule.has_key("if"))
	{
		return eval_json_rule(e, rule.get("if")!!) ? eval_json_rule(e, rule.get("then")!!) : eval_json_rule(e, rule.get("else")!!);
	}
	if (rule.has_key("has"))
	{
		return (long)s.count(item_of_key(rule.get_string("has")!!).id()) >= json_count(e, rule);
	}
	if (rule.has_key("sum"))
	{
		Object* keys = rule.get("sum")!!;
		long total = 0;
		for (sz i = 0; i < keys.get_len(); i++) total += s.count(item_of_key(keys.get_string_at(i)!!).id());
		return total >= json_count(e, rule);
	}
	if (rule.has_key("owned"))
	{
		Object* keys = rule.get("owned")!!;
		long owned = 0;
		for (sz i = 0; i < keys.get_len(); i++) if (s.count(item_of_key(keys.get_string_at(i)!!).id()) >= 1) owned++;
		return owned >= json_count(e, rule);
	}
	if (rule.has_key("option"))
	{
		usz index = rule.has_key("index") ? (usz)rule.get_long("index")!! : 0;
		return rules::option_flag(s.options, option_of_name(rule.get_string("option")!!), index);
	}
	if (rule.has_key("option_is"))
	{
		LogicOption option = option_of_name(rule.get_string("option_is")!!);
		String value = rule.get_string("value")!!;
		String[] names = &logic::BRIDGE_NAMES;
		if (option == OPEN_FOREST) names = &logic::OPEN_FOREST_NAMES;
		return names[rules::option_choice(s.options, option)] == value;
	}
	if (rule.has_key("rule"))
	{
		String name = rule.get_string("rule")!!;
		if (try known = e.memo.get_bool(name)) return known;
		bool result = eval_json_rule(e, e.named_rules.get(name)!!);
		e.memo.set(name, result);
		return result;
	}
	abort("world_data_test: a rule the evaluator doesn't know");
}

fn bool eval_json(State* s, Object* named_rules, Object* rule) @local
{
	JsonEvaluation e = { .state = s, .named_rules = named_rules, .memo = object::new_obj(tmem) };
	return eval_json_rule(&e, rule);
}

// ------------------------------------------------------------------------------------------------- the tests

fn void ids_are_stable_and_safe_for_archipelago() @test
{
	long hookshot = world_data::stable_id(world_data::ITEM_ID_BASE, "Hookshot");
	assert(hookshot == world_data::stable_id(world_data::ITEM_ID_BASE, "Hookshot"));
	assert(hookshot != world_data::stable_id(world_data::ITEM_ID_BASE, "Longshot"));
	assert(hookshot >= world_data::ITEM_ID_BASE && hookshot < world_data::LOCATION_ID_BASE);
	long location = world_data::stable_id(world_data::LOCATION_ID_BASE, "stage:GerudoValley:17750686910716887133");
	assert(location >= world_data::LOCATION_ID_BASE && location < (1L << 53));
}

fn void a_rule_is_written_in_the_file_format() @test
{
	RuleSet rule_set;
	rule_set.init(mem);
	defer rule_set.free();
	@pool()
	{
		DString out;
		out.tinit();
		world_data::append_rule(&out, rule_set.rule_named("derived.child_out"));
		assert(out.str_view() == `{"any":[{"not":{"option_is":"open_forest","value":"closed"}},{"option":"start_adult"},{"rule":"derived.deku_done"}]}`,
			"derived.child_out is %s", out.str_view());
		out.clear();
		world_data::append_rule(&out, rule_set.rule_named("special.tokens30"));
		assert(out.str_view() == `{"all":[{"rule":"derived.hf_child"},{"has":"Token_Gold","count":30}]}`, "special.tokens30 is %s", out.str_view());
	};
}

<* Every named rule and random location rules, written as JSON, parsed back and evaluated: logic.c3's answers. *>
fn void the_written_rules_give_the_logics_answers() @test
{
	RuleSet rule_set;
	rule_set.init(mem);
	defer rule_set.free();
	TestRandom random = { .state = 0xF11E };
	@pool()
	{
		DString text;
		text.tinit();
		text.append_char('{');
		foreach (index, entry : rule_set.named)
		{
			if (index > 0) text.append_char(',');
			text.appendf("\"%s\":", entry.name);
			world_data::append_rule(&text, entry.rule);
		}
		text.append_char('}');
		Object* named_rules = json::tparse(text.str_view())!!;
		for (usz trial = 0; trial < 1000; trial++)
		{
			@pool()
			{
				Options options = rules_test::random_options(&random);
				State s = logic::new_state(tmem, logic::ITEM_COUNT, &options);
				rules_test::fill_random_items(&random, &s);
				foreach (derived : Derived::values)
				{
					assert(eval_json(&s, named_rules, named_rules.get(rules::derived_rule_name(tmem, derived))!!) == s.is(derived),
						"derived.%s differs in the file (trial %d)", derived.name(), trial);
				}
				for (usz location = 0; location < 20; location++)
				{
					LocationRule location_rule = rules_test::random_location_rule(&random);
					DString written;
					written.tinit();
					world_data::append_rule(&written, rule_set.location_rule(location_rule));
					Object* parsed = json::tparse(written.str_view())!!;
					assert(eval_json(&s, named_rules, parsed) == logic::check(&s, location_rule),
						"a %s location rule differs in the file (trial %d)", location_rule.kind, trial);
				}
			};
		}
	};
}

<*
 The whole file of the real game: it parses, every location is there once with its rule, and the rules match. The
 file and the item sets tried, with logic.c3's answer for every location, are left in build/archipelago
 (world_data.json, rule_cases.json): the apworld's own tests (apworld/tests) check its Python against them.
*>
fn void the_games_world_data_matches_the_logic() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("world_data_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	String problem;
	String text = world_data::world_data_json(mem, game_world, mem, &problem)!!;
	defer text.free(mem);
	TestRandom random = { .state = 0x6A3E };
	DString cases;
	cases.init(mem);
	defer cases.free();
	cases.append("[\n");
	@pool()
	{
		Object* file = json::tparse(text)!!;
		assert(file.get_string("game")!! == world_data::GAME_NAME);
		Object* items = file.get("items")!!;
		Object* locations = file.get("locations")!!;
		Object* named_rules = file.get("rules")!!;
		assert(items.get_len() == game_world.items.count());
		assert(locations.get_len() == game_world.locations.len());
		for (usz trial = 0; trial < 60; trial++)
		{
			@pool()
			{
				Options options = rules_test::random_options(&random);
				State s = logic::new_state(tmem, (usz)game_world.items.count(), &options);
				rules_test::fill_random_items(&random, &s);
				JsonEvaluation e = { .state = &s, .named_rules = named_rules, .memo = object::new_obj(tmem) };
				bool[] reachable = alloc::new_array(tmem, bool, game_world.locations.len());
				foreach (usz index, &location : game_world.locations)
				{
					Object* entry = locations.get_at((sz)index);
					assert(entry.get_string("key")!! == location.id);
					LocationRule location_rule = fill::location_rule_for(location, &game_world.items);
					reachable[index] = logic::check(&s, location_rule);
					assert(eval_json_rule(&e, entry.get("rule")!!) == reachable[index],
						"%s differs in the file (trial %d)", location.name, trial);
				}
				if (trial > 0) cases.append(",\n");
				cases.append("{\"options\":");
				slot_plan::append_options(&cases, &options);
				cases.append(",\"counts\":{");
				bool first = true;
				foreach (usz item, count : s.counts)
				{
					if (count == 0) continue;
					if (!first) cases.append_char(',');
					first = false;
					cases.appendf("\"%s\":%d", game_world.items.name((ItemId)item), count);
				}
				cases.appendf("},\"reachable\":\"%s\"}", slot_plan::bitset_base64(tmem, reachable));
			};
		}
	};
	cases.append("\n]\n");
	(void)fs::make_path("build/archipelago");
	(void)fs::write_all("build/archipelago/world_data.json", text);
	(void)fs::write_all("build/archipelago/rule_cases.json", cases.str_view());
}
