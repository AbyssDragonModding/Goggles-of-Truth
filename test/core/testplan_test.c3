// Tests for goggles::core::testplan (src/core/testplan.c3): the Zig tests, and plans whose parsed form must match
// what the Zig reference parser gives (testplan_zig_values.c3).
module goggles::tests::core::testplan;
import goggles::core::testplan;
import goggles::core::fs;
import goggles::formats::toml;
import std::core::dstring;
import std::io, std::time;

// Zig test "a full plan"
fn void a_full_plan() @test
{
	@pool()
	{
		Problem problem;
		TestPlan plan = testplan::parse(tmem, `name = "HOOKSHOT1"
preset = "Standard"
[settings]
shuffle_ocarinas = true
[place]
"Kokiri Forest Chest 1" = "Hookshot"
[forbid]
"LW Deku Scrub Nut Upgrade" = ["Bomb Bag", "Progressive Bomb Bag"]
"KF Chest 1" = "Hookshot"
[start]
age = "adult"
scene = "KakarikoVillage"
position = [10, 105.5, -3.25]
facing = 90
boot_event = "SomeEvent"
time = 20
items = ["Bow", "Hover Boots"]
[quests]
DoorOfTime = "Step04"
[flags]
"HyruleField_ChangeENV" = true
"DungeonInfo.ForestTemple.SmallKeyNum" = 3
[cutscenes]
seen = ["Dm_Kokiri_0070"]
unseen = ["Dm_Kokiri_0150"]`, &problem)!!;
		assert(plan.name == "HOOKSHOT1");
		assert(plan.setting_overrides.len == 1);
		assert(plan.placements[0].item == "Hookshot");
		assert(plan.item_restrictions.len == 3);
		assert(plan.item_restrictions[1] == "LW Deku Scrub Nut Upgrade | Progressive Bomb Bag");
		assert(plan.start.has_age && plan.start.age == ADULT);
		assert(plan.start.has_spawn);
		Spawn spawn = plan.start.spawn;
		assert(spawn.scene == "KakarikoVillage");
		assert(spawn.has_position && spawn.position[1] == 105.5f);
		assert(spawn.facing_degrees == 90.0f);
		assert(plan.start.has_time_hour && plan.start.time_hour == 20);
		assert(plan.start.items.len == 2);
		assert(plan.start.quests[0].step == "Step04");
		assert(plan.start.flags[1].value.kind == INTEGER && plan.start.flags[1].value.integer == 3);
		assert(plan.start.unseen_cutscenes[0] == "Dm_Kokiri_0150");
		assert(!plan.start.is_empty());
	};
}

struct MistakeCase @local
{
	String text;
	String says;
}

// Zig test "plans with mistakes are refused with a reason"
fn void plans_with_mistakes_are_refused_with_a_reason() @test
{
	MistakeCase[*] cases = {
		{ "seed = \"X\"", "needs name" },
		{ "name = \"bad name\"", "letters, digits" },
		{ "name = \"A\"\n[start]\nage = \"old\"", "child" },
		{ "name = \"A\"\n[start]\nposition = [1, 2, 3]", "need a scene" },
		{ "name = \"A\"\n[start]\nscene = \"X\"\nstart_spot = \"S\"\nposition = [1, 2, 3]", "not both" },
		{ "name = \"A\"\n[start]\nscene = \"X\"\nposition = [1, 2]", "three numbers" },
		{ "name = \"A\"\n[start]\ntime = 24", "0 to 23" },
		{ "name = \"A\"\n[start]\nspawn = \"X\"", "unknown key spawn" },
		{ "name = \"A\"\n[teleport]", "unknown table" },
		{ "name = \"A\"\n[place]\n\"L\" = \"I\"\n\"L\" = \"J\"", "twice" },
		{ "name = \"A\"\n[forbid]\n\"L\" = 3", "quoted item name" },
		{ "name = \"A\"\n[cutscenes]\nseen = [\"X\"]\nunseen = [\"X\"]", "both seen and unseen" },
		{ "name = \"A\"\n[flags]\n\"F\" = [1]", "true/false" },
	};
	foreach (mistake : cases)
	{
		@pool()
		{
			Problem problem;
			TestPlan? plan = testplan::parse(tmem, mistake.text, &problem);
			if (catch failure = plan)
			{
				assert(failure == testplan::INVALID_PLAN);
				assert(@ok(problem.message.index_of(mistake.says)), "plan %s\n  said: %s\n  expected: %s", mistake.text, problem.message, mistake.says);
				continue;
			}
			assert(false, "plan %s was accepted", mistake.text);
		};
	}
}

// Every plan in testplan_zig_values.c3 (real plans from the Zig reference's test_plans folder and crafted ones that
// reach every check) reads to the same dump as the Zig reference parser printed for it.
fn void plans_read_the_same_as_in_zig() @test
{
	foreach (expected : ZIG_PLAN_DUMPS)
	{
		@pool()
		{
			String dump = dump_plan(expected.text);
			assert(dump == expected.dump, "plan %s\nC3 dump:\n%s\nZig dump:\n%s", expected.id, dump, expected.dump);
		};
	}
}

fn void a_seed_folder_plan_is_read_back() @test
{
	@pool()
	{
		// a fresh folder under the system's temporary folder, never the repo
		Path temporary_root = path::temp_directory(tmem)!!;
		String folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_testplan_test_%d", (long)time::now()));
		fs::delete_tree(folder)!!;
		defer (void)fs::delete_tree(folder);
		fs::make_path(folder)!!;
		assert(!@ok(testplan::read_from_seed_folder(tmem, folder)));
		String plan_text = "name = \"A\"\n";
		fs::write_all(fs::join(tmem, folder, testplan::FILE_NAME_IN_SEED_FOLDER), plan_text)!!;
		String read_back = testplan::read_from_seed_folder(tmem, folder)!!;
		assert(read_back == plan_text);
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// The dump: every field of a parsed plan, or the refusal, in the text the Zig parity harness printed (floats as bits)

fn String dump_plan(String text) @local
{
	DString out;
	out.init(tmem);
	Problem problem;
	TestPlan? parsed = testplan::parse(tmem, text, &problem);
	if (catch failure = parsed)
	{
		out.appendf("ERROR %s\n%s\n", failure == testplan::INVALID_PLAN ? "InvalidPlan" : "?", problem.message);
		return out.str_view();
	}
	TestPlan plan = parsed;
	out.appendf("name: %s\nseed: %s\nsettings_string: %s\npreset: %s\n", plan.name, plan.seed, plan.settings_string, plan.preset);
	dump_entries(&out, "settings", plan.setting_overrides);
	out.appendf("placements: %d\n", plan.placements.len);
	foreach (placement : plan.placements) out.appendf("  %s => %s\n", placement.location, placement.item);
	dump_list(&out, "restrictions", plan.item_restrictions);
	StartSetup start = plan.start;
	if (start.has_age)
	{
		out.appendf("age: %s\n", start.age == CHILD ? "child" : "adult");
	}
	else
	{
		out.append("age: none\n");
	}
	if (start.has_spawn)
	{
		Spawn spawn = start.spawn;
		out.appendf("spawn: scene=%s|spot=%s|", spawn.scene, spawn.start_spot);
		if (spawn.has_position)
		{
			out.appendf("pos=%x,%x,%x", bitcast(spawn.position[0], uint), bitcast(spawn.position[1], uint), bitcast(spawn.position[2], uint));
		}
		else
		{
			out.append("pos=none");
		}
		out.appendf("|facing=%x|boot=%s\n", bitcast(spawn.facing_degrees, uint), spawn.boot_event);
	}
	else
	{
		out.append("spawn: none\n");
	}
	if (start.has_time_hour)
	{
		out.appendf("time: %d\n", start.time_hour);
	}
	else
	{
		out.append("time: none\n");
	}
	dump_list(&out, "items", start.items);
	out.appendf("quests: %d\n", start.quests.len);
	foreach (quest : start.quests) out.appendf("  %s => %s\n", quest.quest, quest.step);
	out.appendf("flags: %d\n", start.flags.len);
	foreach (flag : start.flags)
	{
		switch (flag.value.kind)
		{
			case BOOLEAN: out.appendf("  %s = bool:%s\n", flag.name, flag.value.boolean ? "true" : "false");
			case INTEGER: out.appendf("  %s = int:%d\n", flag.name, flag.value.integer);
			case ENUM_VALUE: out.appendf("  %s = enum:%s\n", flag.name, flag.value.enum_value);
		}
	}
	dump_list(&out, "seen", start.seen_cutscenes);
	dump_list(&out, "unseen", start.unseen_cutscenes);
	dump_entries(&out, "cosmetics", plan.cosmetics_entries);
	out.appendf("empty: %s\n", start.is_empty() ? "true" : "false");
	return out.str_view();
}

fn void dump_value(DString* out, toml::Value value) @local
{
	switch (value.kind)
	{
		case STRING: out.appendf("string:\"%s\"", value.string);
		case INT: out.appendf("int:%d", value.integer);
		case FLOAT: out.appendf("float:%x", bitcast(value.decimal, ulong));
		case BOOL: out.appendf("bool:%s", value.boolean ? "true" : "false");
		case ARRAY:
			out.append("array[");
			foreach (index, item : value.array)
			{
				if (index > 0) out.append(", ");
				dump_value(out, item);
			}
			out.append("]");
		default: out.append("other");
	}
}

fn void dump_entries(DString* out, String label, toml::Entry[] entries) @local
{
	out.appendf("%s: %d\n", label, entries.len);
	foreach (entry : entries)
	{
		out.appendf("  %s = ", entry.key);
		dump_value(out, entry.value);
		out.append("\n");
	}
}

fn void dump_list(DString* out, String label, String[] list) @local
{
	out.appendf("%s: %d\n", label, list.len);
	foreach (text : list) out.appendf("  %s\n", text);
}
