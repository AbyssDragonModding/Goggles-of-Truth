// Tests for goggles::generator::gamedata (src/generator/gamedata.c3).
//
// The first four tests are the Zig module's own tests. The romfs test compares with a throwaway Zig program built from
// the frozen src/generator/gamedata.zig (release 0.8.9; gamedata-parity-harness.zig in the thread's notes), which ran
// on the extracted romfs:
//   - `apply` in 19 scenarios (defaults; every option on, with start items, shop shelves and a test plan's changes,
//     some of them bad; Rainbow Bridge with 0 to 7 Medallions, Stones, 25 tokens, All Tokens, Rewards, an unknown
//     requirement; closed Deku with Kaepora; a shelf that can't be made; apply twice): every progress line, the
//     result or failure, and the emitted save data (length, FNV-1a, dictionary, compressed flag);
//   - the planned changes of two of those scenarios, one line each;
//   - `change_pot_key_resets` and then `fountain_fairy_keys_kept_for_good` on keys picked from the save data (plus
//     missing ones and a Bool's), with their counts, warnings and the file;
//   - the probes (`is_get_exists`, `pouch_entry_exists`, `bool_exists`, `rolling_goron_fix_possible`, `flag_kind`,
//     `enum_value_names`);
//   - the patcher's methods as keyitems and progressive_pickups call them (saved Bools shaped like another, IsGet
//     members, saved Ints per save file, temp Ints, ...), then `finish`.
// 908 lines in all, pinned by their length and FNV-1a. The romfs test returns early when the game files are missing,
// so the suite runs on any computer.
module goggles::tests::generator::gamedata_test;
import goggles::generator::gamedata, goggles::generator::patchset, goggles::generator::hardcore;
import goggles::settings::settings, goggles::settings::table;
import goggles::formats::byml;
import goggles::game::world;
import goggles::core::progress, goggles::core::fs, goggles::core::hash;
import std::io, std::collections::list, std::sort;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------- the Zig module's tests

fn void a_new_placed_object_key_goes_in_key_order() @test
{
	@pool()
	{
		byml::Array* rows = byml::array_create(tmem);
		ulong[3] keys = { 10, 20, 30 };
		foreach (key : keys)
		{
			byml::Dict* row = byml::dict_create(tmem);
			row.put("Hash", byml::uint64_value(key));
			rows.append(byml::dict_value(row));
		}
		assert(gamedata::object_key_row_index_for(rows, 5) == 0);
		assert(gamedata::object_key_row_index_for(rows, 25) == 2);
		assert(gamedata::object_key_row_index_for(rows, 99) == 3);
	};
}

fn void a_fountain_fairys_key_is_set_for_good_as_a_rupees() @test
{
	assert(gamedata::fountain_fairy_kept_gone_reset_of(25) == 24);
}

fn void a_pots_key_resets_on_entering_its_area_again_or_is_set_for_good() @test
{
	// a pot's own value -> the enemies' own value
	assert(gamedata::area_entry_reset_of(88) == 280);
	// a pot's own value -> the rupees' own value
	assert(gamedata::permanent_reset_of(88) == 24);
}

fn bool is_mask_quest_change(Change change) @local
{
	if (change.flag == gamedata::MASK_QUEST_ENUM) return true;
	foreach (flag_name : gamedata::MASK_QUEST_DONE_FLAGS) if (change.flag == flag_name) return true;
	return false;
}

<*
 Skip Mask Shop Quest completes the mask quest in the new save, and only with the setting on. Why: a completed quest is
 what makes the shop lend every mask; without the first-talk flag the shop's first talk would still play, and without
 the setting nothing about the quest may change.
*>
fn void skip_mask_shop_quest_completes_the_mask_quest_only_with_the_setting_on() @test
{
	@pool()
	{
		Settings settings_without_skip = settings::defaults();
		foreach (change : gamedata::planned_changes(tmem, &settings_without_skip, true))
		{
			assert(!is_mask_quest_change(change));
		}

		Settings settings_with_skip = settings::defaults();
		settings_with_skip.set(SKIP_MASK_QUEST, settings::boolean_value(true));
		Change[] changes = gamedata::planned_changes(tmem, &settings_with_skip, true);
		bool quest_completed = false;
		usz flags_set = 0;
		foreach (change : changes)
		{
			if (change.kind == ENUM_VALUE && change.flag == gamedata::MASK_QUEST_ENUM)
			{
				assert(change.text == gamedata::MASK_QUEST_COMPLETE_STEP);
				quest_completed = true;
			}
			foreach (flag_name : gamedata::MASK_QUEST_DONE_FLAGS)
			{
				if (change.kind == BOOL_FLAG && change.flag == flag_name && change.bool_value) flags_set += 1;
			}
		}
		assert(quest_completed);
		assert(flags_set == gamedata::MASK_QUEST_DONE_FLAGS.len);
		// the quest enum's hash, as the save data lists it (game_data_flags.yml: Enum 0xea010310, ..., Complete)
		assert(hash::murmur3_flag_hash(gamedata::MASK_QUEST_ENUM) == 0xea010310);
	};
}

// ----------------------------------------------------------------------------------------------- more checks

fn void bridge_requirements_ask_for_their_parts() @test
{
	BridgeNeeds needs = gamedata::bridge_needs_of("medallions", 4, 30);
	assert(needs.has_medallions && needs.medallions == 4 && !needs.stones && !needs.has_tokens);
	needs = gamedata::bridge_needs_of("tokens", 4, 30);
	assert(!needs.has_medallions && needs.has_tokens && needs.tokens == 30);
	needs = gamedata::bridge_needs_of("all_tokens", 4, 30);
	assert(needs.tokens == 100);
	needs = gamedata::bridge_needs_of("everything", 4, 30);
	assert(needs.medallions == 6 && needs.stones && needs.tokens == 100);
	assert(!gamedata::bridge_needs_of("vanilla", 4, 30).asks_anything());
}

fn void the_change_builders_keep_zigs_defaults() @test
{
	// Zig's Change had bool_value = true by default
	assert(gamedata::bool_change("A").bool_value);
	assert(!gamedata::bool_change("A", false).bool_value);
	assert(gamedata::int_change("A", 3).int_value == 3);
	assert(gamedata::quest_change("A", "Step01").text == "Step01");
}

// ------------------------------------------------------------------------------- compared with the Zig program

fn ulong fnv1a(char[] data) @local
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

alias LineList @local = List{String};
alias KeyList @local = List{ulong};

fn void keep_progress_line(void* context, String line) @local
{
	LineList* lines = context;
	lines.push(line.copy(lines.allocator));
}

fn void append_lines(DString* out, LineList* lines) @local
{
	foreach (line : *lines) out.appendf("L %s\n", line);
	lines.clear();
}

fn void append_files(DString* out, PatchSet* patches, Allocator keep) @local
{
	foreach (rel : patches.sorted_paths(keep))
	{
		Patched patched = patches.current.get(rel)!!;
		String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
		out.appendf("P %s len=%d fnv=%x dict=%s compressed=%s\n", rel, patched.data.len, fnv1a(patched.data), dictionary,
			patched.compressed);
	}
}

<* One `apply` scenario of the Zig program. *>
struct Scenario @local
{
	String name;
	Settings settings;
	bool bridge_patched;
	String[] start_items;
	ShopPresence[] presences;
	Change[] test_changes;
	uint times;
}

String[2] any_flags @local = { "IsGet.Item_Ocarina_Fairy", "No_Such_Bool2" };
String[3] start_items @local = { "Item_Ocarina_Fairy", "Weapon_Range_Bow", "No_Such_Actor" };
ShopPresence[2] presences_ok @local = {
	{ .name = "Rando_Test_Shelf_A", .condition = "DoorOfTime_IsAfter_Step01_Exp", .negated = true, .owned = "IsGet.Item_Ocarina_Fairy" },
	{ .name = "Rando_Test_Shelf_B", .condition = "Npc_Hylia_Soldier_003_GateOpen", .negated = false, .owned = "IsGet.Weapon_Range_Bow" },
};
ShopPresence[1] presences_bad @local = {
	{ .name = "Rando_Test_Shelf_C", .condition = "No_Such_Condition", .negated = false, .owned = "IsGet.Item_Ocarina_Fairy" },
};

fn Change[] test_plan_changes(Allocator allocator) @local
{
	Change[] changes = alloc::new_array(allocator, Change, 12);
	changes[0] = gamedata::bool_change("No_Such_Bool");
	changes[1] = gamedata::bool_change(gamedata::FOREST_EXIT, true);
	changes[2] = gamedata::int_change("PlayerStatus.Life", 8);
	changes[3] = gamedata::int_change("IsGet.Item_Ocarina_Fairy", 1);
	changes[4] = gamedata::quest_change("No_Such_Exp", "Step01");
	changes[5] = gamedata::quest_change(gamedata::ZORA_OPEN_QUEST_EXP, "NoSuchStep");
	changes[6] = gamedata::enum_change(gamedata::MASK_QUEST_ENUM, "NoSuchValue");
	changes[7] = gamedata::enum_change("Step_DoorOfTime", "Ready");
	changes[8] = gamedata::string_array_change(gamedata::EPONA_OWNED_LIST, "Animal_Horse_Test");
	changes[9] = gamedata::item_change("Item_Ocarina_Time");
	changes[10] = gamedata::new_exp_change("Rando_Test_Any", &any_flags);
	changes[11] = gamedata::bool_change("HyruleField_ChangeENV", false);
	return changes;
}

macro void @choose(Settings* st, SettingKey key, String value) @local => st.set(key, settings::choice_value(value));
macro void @turn_on(Settings* st, SettingKey key) @local => st.set(key, settings::boolean_value(true));

fn List{Scenario} scenarios(Allocator allocator) @local
{
	List{Scenario} list;
	list.init(allocator);
	list.push({ .name = "defaults", .settings = settings::defaults(), .bridge_patched = true, .times = 1 });
	{
		Settings st = settings::defaults();
		@choose(&st, OPEN_FOREST, "open");
		@choose(&st, OPEN_ZORA, "open");
		@choose(&st, OPEN_DOOR, "open");
		@choose(&st, OPEN_DMT, "open");
		@turn_on(&st, SKIP_EPONA_RACE);
		@turn_on(&st, SKIP_MASK_QUEST);
		@turn_on(&st, SKIP_STORY_SCENES);
		@choose(&st, MAPS_COMPASSES, "start_with");
		@choose(&st, SMALL_KEYS, "remove");
		@choose(&st, BOSS_KEYS, "remove");
		@turn_on(&st, SHUFFLE_OCARINAS);
		@turn_on(&st, SKIP_CHILD_ZELDA);
		@turn_on(&st, SKIP_KAEPORA);
		@turn_on(&st, SKIP_DEKU_TALK);
		@turn_on(&st, SKIP_GANON_TRIALS);
		@turn_on(&st, SARIA_SONG_OCARINA);
		@turn_on(&st, HARDCORE_ONE_HEART_START);
		@turn_on(&st, HARDCORE_DELETE_SAVE_ON_DEATH);
		@turn_on(&st, SHUFFLE_DAMPE_DIG_SPOTS);
		@choose(&st, RAINBOW_BRIDGE, "everything");
		list.push({ .name = "everything", .settings = st, .bridge_patched = false, .start_items = &start_items,
			.presences = &presences_ok, .test_changes = test_plan_changes(allocator), .times = 1 });
	}
	for (long medallions = 0; medallions <= 7; medallions++)
	{
		Settings st = settings::defaults();
		@choose(&st, RAINBOW_BRIDGE, "medallions");
		st.set(BRIDGE_MEDALLIONS, settings::int_value(medallions));
		list.push({ .name = string::format(allocator, "medallions %d", medallions), .settings = st, .bridge_patched = true, .times = 1 });
	}
	String[5] modes = { "stones", "tokens", "all_tokens", "rewards", "unknown_mode" };
	foreach (mode : modes)
	{
		Settings st = settings::defaults();
		@choose(&st, RAINBOW_BRIDGE, mode);
		st.set(BRIDGE_TOKENS, settings::int_value(25));
		list.push({ .name = mode, .settings = st, .bridge_patched = true, .times = 1 });
	}
	{
		Settings st = settings::defaults();
		@choose(&st, OPEN_FOREST, "closed_deku");
		@turn_on(&st, SKIP_KAEPORA);
		@choose(&st, OPEN_DOOR, "open");
		@turn_on(&st, SHUFFLE_OCARINAS);
		@choose(&st, SMALL_KEYS, "remove");
		@turn_on(&st, SKIP_DEKU_TALK);
		list.push({ .name = "closed_deku kaepora", .settings = st, .bridge_patched = true, .times = 1 });
	}
	list.push({ .name = "bad presence", .settings = settings::defaults(), .bridge_patched = true, .presences = &presences_bad, .times = 1 });
	{
		Settings st = settings::defaults();
		@turn_on(&st, HARDCORE_DELETE_SAVE_ON_DEATH);
		list.push({ .name = "twice death", .settings = st, .bridge_patched = true, .times = 2 });
	}
	list.push({ .name = "twice defaults", .settings = settings::defaults(), .bridge_patched = true, .times = 2 });
	return list;
}

const String[7] CHANGE_KIND_NAMES @local = { "bool_flag", "int_flag", "quest", "enum_value", "string_array", "item", "new_exp" };

<* A fresh patch set (and its memory) for one part of the run. *>
struct Run @local
{
	DynamicArenaAllocator keep_arena;
	ScratchArena scratch;
	PatchSet patches;
	LineList lines;
	Progress progress;
}

fn void Run.init(&self, World* game_world)
{
	self.keep_arena.init(mem, 1024 * 1024);
	self.scratch.init(mem);
	self.patches.init(&self.keep_arena, &self.scratch, game_world);
	self.lines.init(&self.keep_arena);
	self.progress = { .context = &self.lines, .write_fn = &keep_progress_line };
}

fn void Run.free(&self)
{
	self.patches.free();
	self.scratch.free();
	self.keep_arena.free();
}

fn String yes_no(bool value) @local => value ? "true" : "false";

<* The Zig program's output, rebuilt. *>
fn void run_zig_program_scenario(World* game_world, DString* out) @local
{
	DynamicArenaAllocator scenario_arena;
	scenario_arena.init(mem, 1024 * 1024);
	defer scenario_arena.free();
	List{Scenario} all_scenarios = scenarios(&scenario_arena);

	// ---- scenarios of apply
	foreach (&scenario : all_scenarios)
	{
		Run run;
		run.init(game_world);
		defer run.free();
		out.appendf("S %s\n", scenario.name);
		for (uint round = 0; round < scenario.times; round++)
		{
			bool? ok = gamedata::apply(run.patches.allocator, game_world, &run.patches, &scenario.settings, &run.progress,
				scenario.bridge_patched, scenario.start_items, scenario.presences, scenario.test_changes);
			append_lines(out, &run.lines);
			if (catch failure = ok)
			{
				out.appendf("E %s %s\n", patchset::patch_fault_name(failure), run.progress.failure_message());
			}
			else
			{
				out.appendf("R ok=%s\n", ok);
			}
			run.patches.end_step();
		}
		append_files(out, &run.patches, &run.keep_arena);
	}

	// ---- planned changes of the "everything" scenario and of closed_deku
	sz[2] listed = { 1, all_scenarios.len() - 4 };
	foreach (index : listed)
	{
		Scenario* scenario = all_scenarios.get_ref(index);
		Change[] changes = gamedata::planned_changes(&scenario_arena, &scenario.settings, false);
		out.appendf("C %s %d\n", scenario.name, changes.len);
		foreach (change : changes)
		{
			out.appendf("c %s %s b=%s i=%d t=%s n=%d\n", CHANGE_KIND_NAMES[change.kind.ordinal], change.flag, change.bool_value,
				change.int_value, change.text, change.flags.len);
		}
	}

	// ---- pot and fountain fairy keys
	{
		Run run;
		run.init(game_world);
		defer run.free();
		Allocator keep = &run.keep_arena;
		String rel = game_world.find(keep, "GameData", "GameDataList")!!;
		Latest original = run.patches.read(rel)!!;
		GameDataPatcher save_data = gamedata::patcher_init(keep, rel, original.data, original.dictionary, &run.progress)!!;
		KeyList supply;
		supply.init(keep);
		KeyList fairies;
		fairies.init(keep);
		foreach (key : save_data.index.keys(keep))
		{
			SaveDataRow row = save_data.index.get(key)!!;
			if (row.kind_name != "Bool64bitKey") continue;
			int128? reset = row.row.get_int("ResetTypeValue");
			if (catch reset) continue;
			if ((reset & 64) != 0) supply.push(key);
			if (reset == 25) fairies.push(key);
		}
		quicksort(supply.array_view());
		quicksort(fairies.array_view());
		out.appendf("K supply=%d fairies=%d\n", supply.len(), fairies.len());
		ulong bool_key = hash::murmur3_flag_hash("HyruleField_ChangeENV");
		KeyList permanent;
		permanent.init(keep);
		KeyList area;
		area.init(keep);
		sz[5] permanent_picks = { 0, 1, 100, 1000, supply.len() - 1 };
		foreach (pick : permanent_picks) if (pick < supply.len()) permanent.push(supply[pick]);
		sz[4] area_picks = { 2, 3, 200, 0 };
		foreach (pick : area_picks) if (pick < supply.len()) area.push(supply[pick]);
		permanent.push(12345);
		permanent.push(bool_key);
		area.push(54321);
		foreach (key : permanent) out.appendf("KP %d\n", key);
		foreach (key : area) out.appendf("KA %d\n", key);
		run.patches.end_step();
		PotKeyResets? counts = gamedata::change_pot_key_resets(game_world, &run.patches, permanent.array_view(),
			area.array_view(), &run.progress);
		append_lines(out, &run.lines);
		if (catch failure = counts)
		{
			out.appendf("E %s\n", patchset::patch_fault_name(failure));
		}
		else
		{
			out.appendf("R permanent=%d area=%d\n", counts.made_permanent, counts.made_area_entry);
		}
		run.patches.end_step();
		KeyList fairy_keys;
		fairy_keys.init(keep);
		foreach (key : fairies) fairy_keys.push(key);
		fairy_keys.push(1);
		fairy_keys.push(0xFFFFFFFFFFFF0000);
		fairy_keys.push(5_000_000_000);
		fairy_keys.push(bool_key);
		if (supply.len() > 5) fairy_keys.push(supply[5]);
		foreach (key : fairy_keys) out.appendf("KF %d\n", key);
		FountainFairyKeys? fairy_result = gamedata::fountain_fairy_keys_kept_for_good(game_world, &run.patches,
			fairy_keys.array_view(), &run.progress);
		append_lines(out, &run.lines);
		if (catch failure = fairy_result)
		{
			out.appendf("E %s %s\n", patchset::patch_fault_name(failure), run.progress.failure_message());
		}
		else
		{
			out.appendf("R permanent=%d added=%d\n", fairy_result.made_permanent, fairy_result.added);
		}
		run.patches.end_step();
		append_files(out, &run.patches, keep);
	}

	// ---- probes
	String[8] actors = { "Item_Ocarina_Fairy", "Weapon_Range_Bow", "Pouch_Amiibo", "Armor_Child_Mask_Bunny", "Item_Token_Gold",
		"No_Such_Actor", "Item_Bottle_Empty", "Weapon_Sword_Kokiri" };
	foreach (actor : actors)
	{
		out.appendf("Q isget %s %s pouch %s\n", actor, gamedata::is_get_exists(game_world, actor)!!,
			gamedata::pouch_entry_exists(game_world, actor)!!);
	}
	String[6] bool_names = { "HyruleField_ChangeENV", "IsGet.Item_Ocarina_Fairy", "PlayerStatus.Life", "No_Such_Flag",
		gamedata::BRIDGE_EXP, "Defeat_Ganon_IsAfter_Step01_Exp" };
	foreach (name : bool_names) out.appendf("Q bool %s %s\n", name, gamedata::bool_exists(game_world, name)!!);
	out.appendf("Q goron %s\n", gamedata::rolling_goron_fix_possible(game_world)!!);
	{
		GameDataPatcher* probe = gamedata::probe_of(game_world)!!;
		String[7] kind_names = { "HyruleField_ChangeENV", "PlayerStatus.Life", "Defeat_Ganon_IsAfter_Step01_Exp",
			gamedata::MASK_QUEST_ENUM, "IsGet", gamedata::EPONA_OWNED_LIST, "No_Such_Flag" };
		foreach (name : kind_names)
		{
			if (try kind = probe.flag_kind(name))
			{
				out.appendf("Q kind %s %s\n", name, kind.tag_name());
			}
			else
			{
				out.appendf("Q kind %s null\n", name);
			}
		}
		String[3] enum_names = { gamedata::MASK_QUEST_ENUM, gamedata::DOOR_QUEST_ENUM, "HyruleField_ChangeENV" };
		foreach (name : enum_names)
		{
			if (try values = probe.enum_value_names(name))
			{
				out.appendf("Q enum %s %d:", name, values.len);
				foreach (value : values) out.appendf(" %s", value.as_string() ?? "?");
				out.append("\n");
			}
			else
			{
				out.appendf("Q enum %s null\n", name);
			}
		}
	}

	// ---- patcher methods as keyitems / progressive_pickups use them
	{
		Run run;
		run.init(game_world);
		defer run.free();
		Allocator keep = &run.keep_arena;
		String rel = game_world.find(keep, "GameData", "GameDataList")!!;
		Latest original = run.patches.read(rel)!!;
		GameDataPatcher gd = gamedata::patcher_init(run.patches.allocator, rel, original.data, original.dictionary, &run.progress)!!;
		out.appendf("M saved_like %s\n", gd.add_saved_bool("IsGet.Rando_TestItem", false, "IsGet.Item_Ocarina_Fairy")!!);
		out.appendf("M saved_like_again %s\n", gd.add_saved_bool("IsGet.Rando_TestItem", false, "IsGet.Item_Ocarina_Fairy")!!);
		out.appendf("M member %s\n", gd.add_is_get_member("Rando_TestItem")!!);
		out.appendf("M member_again %s\n", gd.add_is_get_member("Rando_TestItem")!!);
		out.appendf("M saved_plain %s\n", gd.add_saved_bool("Rando_TestItem_Applied", true)!!);
		if (catch failure = gd.add_saved_bool("Rando_Bad_Like", false, "No_Such_Like"))
		{
			out.appendf("M bad_like E %s\n", patchset::patch_fault_name(failure));
		}
		else
		{
			out.append("M bad_like ?\n");
		}
		out.appendf("M int_file %s\n", gd.add_saved_int_in_file("Rando_TestInt", 1)!!);
		out.appendf("M int_file0 %s\n", gd.add_saved_int_in_file("Rando_TestInt0", 0)!!);
		if (catch failure = gd.add_saved_int_in_file("Rando_TestInt9", 9))
		{
			out.appendf("M int_file9 E %s\n", patchset::patch_fault_name(failure));
		}
		else
		{
			out.append("M int_file9 ?\n");
		}
		out.appendf("M by_hash_bad %s\n", gd.set_int_by_hash(0xdeadbeef, 3)!!);
		out.appendf("M by_hash %s\n", gd.set_int_by_hash(hardcore::MAX_LIFE_FLAG_HASH, 20)!!);
		gd.add_temp_int("Rando_Temp")!!;
		gd.add_temp_int("Rando_Temp")!!;
		String[3] three_flags = { "IsGet.Item_Ocarina_Fairy", "IsGet.Item_Ocarina_Time", "IsGet.Weapon_Range_Bow" };
		out.appendf("M any %s\n", gd.add_bool_exp_any("Rando_Any", &three_flags)!!);
		String[1] one_flag = { "IsGet.Item_Ocarina_Fairy" };
		out.appendf("M any_again %s\n", gd.add_bool_exp_any("Rando_Any", &one_flag)!!);
		out.appendf("M grant %s\n", gd.grant_item("Pouch_Amiibo")!!);
		out.appendf("M grant_missing %s\n", gd.grant_item("No_Such_Actor")!!);
		out.appendf("M strarr %s\n", gd.set_string_array(gamedata::EPONA_OWNED_LIST, gamedata::EPONA_ACTOR)!!);
		out.appendf("M strarr_same %s\n", gd.set_string_array(gamedata::EPONA_OWNED_LIST, gamedata::EPONA_ACTOR)!!);
		out.appendf("M goron %s\n", gd.add_rolling_goron_flags()!!);
		out.appendf("M goron_again %s\n", gd.add_rolling_goron_flags()!!);
		out.appendf("M quest %s\n", gd.set_quest_step(gamedata::ZORA_OPEN_QUEST_EXP, gamedata::ZORA_OPEN_QUEST_STEP)!!);
		out.appendf("M bridge_none %s\n", gd.rainbow_bridge({})!!);
		out.appendf("M has %s %s\n", gd.has_flag("Rando_Any"), gd.is_bool("Rando_TestItem_Applied"));
		out.appendf("M changed %d\n", gd.changed);
		gd.finish(&run.patches)!!;
		append_lines(out, &run.lines);
		append_files(out, &run.patches, keep);
	}
}

<* Some of the Zig program's lines (the whole output, 908 lines, is pinned by its FNV-1a below). *>
const String[*] ZIG_LINES = {
	"S defaults\nR ok=true\nP GameData/GameDataList.Product.110.byml.zs len=1463440 fnv=924b9ab1b608f4d2 dict=zs.zsdic compressed=true\n",
	"L warning: could not give No_Such_Actor at the start\n",
	"L warning: quest for Get_StoneOfWater_IsAfter_Step06_Exp not recognised; skipped\n",
	"L warning: Step_SubEvent_MaskSalesman has no value NoSuchValue; skipped\n",
	"R ok=false\nP GameData/GameDataList.Product.110.byml.zs len=1467704 fnv=c84e618496531238 dict=zs.zsdic compressed=true\n",
	"S medallions 3\nR ok=true\nP GameData/GameDataList.Product.110.byml.zs len=1466080 fnv=4bcb7507785c4fae dict=zs.zsdic compressed=true\n",
	"S tokens\nR ok=true\nP GameData/GameDataList.Product.110.byml.zs len=1464000 fnv=9876a066809e84f2 dict=zs.zsdic compressed=true\n",
	"S closed_deku kaepora\nR ok=true\nP GameData/GameDataList.Product.110.byml.zs len=1463440 fnv=c1a7435a04bafa45 dict=zs.zsdic compressed=true\n",
	"L warning: shop shelf condition No_Such_Condition or IsGet.Item_Ocarina_Fairy not found\nE NotAsExpected shop shelf condition Rando_Test_Shelf_C could not be made\n",
	"E NotAsExpected the save data already has GogglesOfTruth_Hardcore_SaveIsDead\n",
	"E NotAsExpected the save data already has Rando_GreatFairyRewardGiven_Power\n",
	"C everything 143\n",
	"K supply=2444 fairies=575\n",
	"L warning: the save data has no key 12345; that pot keeps the game's own coming back\n",
	"R permanent=5 area=3\n",
	"L warning: the fountain fairy key 829182883 is a Bool in the save data; that fairy's item comes back\nR permanent=575 added=3\n",
	"P GameData/GameDataList.Product.110.byml.zs len=1462960 fnv=278e1149570792cd dict=zs.zsdic compressed=true\n",
	"Q goron true\n",
	"Q enum Step_DoorOfTime 12: NotReady Ready Step01 Step02 Step2_1 Srep2_1_1 Step2_2 Step03 Step04 Step05 Step06 Complete\n",
	"M changed 14\nL warning: save flag No_Such_Like not found as Bool; skipped\nL warning: save entry 0xdeadbeef not found as Int; skipped\n",
	"P GameData/GameDataList.Product.110.byml.zs len=1463456 fnv=8f9fe6f816fb103 dict=zs.zsdic compressed=true\n",
};
const ulong ZIG_OUTPUT_FNV = 0x19864b8e75568158;
const usz ZIG_OUTPUT_LENGTH = 31722;

fn void the_romfs_scenario_comes_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("gamedata_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	run_zig_program_scenario(game_world, &out);
	foreach (zig_line : ZIG_LINES)
	{
		assert(out.str_view().contains(zig_line), "missing: %s", zig_line);
	}
	assert((usz)out.len() == ZIG_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
