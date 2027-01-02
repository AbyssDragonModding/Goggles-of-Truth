// Every option of every setting through the Archipelago path: the slot plan is made, and Archipelago could win it.
//
// Each variant is the defaults, or a busier mix (the settings of a player's report: keys anywhere, a closed forest,
// tokensanity, shuffled rewards...), with one setting changed to one of its options, and a few random mixes. The
// check is Archipelago's view of the plan: only the items the logic reads count (the world data's "progression"),
// from the start inventory, the pool and the fixed spots (events, found once reached); with all of them the goal
// and every shuffled spot the plan keeps must be reachable.
//
// Archipelago's own fill can't run here. So each variant's player settings file is also left in
// build/archipelago/every_option (with world_data.json beside it, written by world_data_test), and
// apworld/tests/generate_every_option.py makes a seed of each with an installed Archipelago (docs/ARCHIPELAGO.md).
module goggles::tests::archipelago::every_option_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::slot_plan, goggles::archipelago::world_data, goggles::ui::archipelago_tab;
import goggles::game::world, goggles::generator::fill, goggles::logic::logic;
import goggles::settings::settings, goggles::settings::table, goggles::settings::randomize;
import goggles::core::fs, goggles::core::progress, goggles::core::rng;
import std::io;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";
const String PLAYER_FILES_FOLDER = "build/archipelago/every_option";
const String SEED = "every-option";
const usz RANDOM_MIXES = 12;

<*
 The settings of a player's report (2026-12-15): Archipelago couldn't make a seed with them, because the apworld's
 early fill could lock two items where only the other one reaches. Random starting age and forest, keys, boss keys and
 maps anywhere, shuffled rewards, tokensanity, random shopsanity and key rings, two random starting items.
*>
const String BUSY_SETTINGS = "eJxtVO2umzAMfRd-X03TpmlSX8YyxA0RSZzZQah32rvPoRdaSn-0gnP8Efuc8LfrUYQyuDl74qzdpRPMjlP30fXBQ2ECztRdqsxkEKvCRLcWh_m2jCTUIiU4T1B5olbi9y-D5pxvMDI70ELkoGfWamk_v323jGEkraDhkyBhbW9bC28tQgGt1ra1yWwROlmOV7CeUEPazzOiuIGFILISDJwrhkwCxX5jqKcwqwkjoVjrav87H3IFF7RK6OcaOFtfe-Hsra2NCxKyh2uwYS9XjErPqNVtg73iHnOrc4KrP4M6ouPlDV6ChDe1F4rxhB60S1jU9pEKqtKLWlya4KmJ0R53hFleoG22R90V_mTBR6TYynte4G4CwxM5jDE0N318Zd7XDaFSaof5sRPNAJQphYcBjsRtNcnG6SBzD0XCsA4llHAiQDfHaiV15PJE3jsvdhbaWMUc6u15IB3n6zVurtgdpPt6t4CJJxMDdGFxJ5IHNAlwn2HDhRaz3sv-N3Id5pSyUBAH5P1OTHYdhjFEB58UHR5wKpwRBAc6wKv5wOxsxzwQ7SrBn3lV9QnOZTD_Y2R_DLdbKKbAQOtd_CKSbfTNR2CVuLkTVxfsG75_FbbFW2737z89Y6NV";

<* The values a variant tries for `spec`: every option of a choice, both of a switch, the ends of a number. *>
fn SettingValue[] values_to_try(SettingSpec* spec) @local
{
	switch (spec.kind)
	{
		case BOOLEAN:
			SettingValue[] values = alloc::new_array(tmem, SettingValue, 2);
			values[0] = settings::boolean_value(false);
			values[1] = settings::boolean_value(true);
			return values;
		case CHOICE:
			SettingValue[] values = alloc::new_array(tmem, SettingValue, (sz)spec.options.len);
			foreach (index, option : spec.options) values[index] = settings::choice_value(option.value);
			return values;
		case INT:
			SettingValue[] values = alloc::new_array(tmem, SettingValue, 2);
			values[0] = settings::int_value(spec.min);
			values[1] = settings::int_value(spec.max);
			return values;
		case LIST:
			// the starting inventory, excluded spots and item limits: lists of the player's own, not options
			return {};
	}
}

<* A file name's text for `value`. *>
fn String value_text(SettingValue value) @local
{
	switch (value.kind)
	{
		case BOOLEAN: return value.boolean ? "on" : "off";
		case CHOICE: return value.choice;
		case INT: return string::tformat("%d", value.integer);
		case LIST: return "list";
	}
}

<*
 Why Archipelago couldn't win `chosen`'s plan, or "" when it can: the items it collects (the start inventory, the pool,
 then the fixed spots once reached, only those the logic reads) must reach the goal and every location the plan gives
 it.
*>
fn String archipelago_problem(World* game_world, Settings* chosen) @local
{
	DynamicArenaAllocator arena;
	arena.init(mem, 256 * 1024);
	defer arena.free();
	Plan*? made = slot_plan::make_plan(&arena, game_world, chosen, SEED);
	if (catch made) return "the plan couldn't be made";
	Plan* plan = made;
	bool[] unreachable = slot_plan::never_reachable_spots(&arena, plan);
	State found = logic::new_state(&arena, (usz)game_world.items.count(), &plan.options);
	foreach (item : plan.start_inventory) if (logic::is_read_by_logic(item)) found.add(item);
	foreach (item : plan.pool) if (logic::is_read_by_logic(item)) found.add(item);

	usz location_count = (usz)game_world.locations.len();
	bool[] fixed_found = alloc::new_array(&arena, bool, (sz)location_count);
	for (bool more = true; more;)
	{
		more = false;
		for (usz index = 0; index < location_count; index++)
		{
			ItemId item = plan.fixed[index];
			if (fixed_found[index] || plan.is_shuffled[index] || item == fill::NO_ITEM || !logic::is_read_by_logic(item)) continue;
			if (!logic::check(&found, plan.rules[index])) continue;
			fixed_found[index] = true;
			found.add(item);
			more = true;
		}
	}
	if (!found.is(WIN)) return "the goal can't be reached";
	foreach (index : plan.shuffled)
	{
		if (unreachable[index] || logic::check(&found, plan.rules[index])) continue;
		return string::tformat("%s can't be reached", game_world.locations[(sz)index].name);
	}
	return "";
}

<* Checks `chosen` (see archipelago_problem) and leaves its player settings file in PLAYER_FILES_FOLDER as `name`. *>
fn void check_variant(World* game_world, Settings* chosen, String name, usz* checked) @local => @pool()
{
	String problem = archipelago_problem(game_world, chosen);
	assert(problem == "", "%s (%s): %s", name, settings::to_string(tmem, chosen), problem);
	String plan_json = slot_plan::slot_plan_json(tmem, game_world, chosen, SEED)!!;
	String file = string::tformat("%s/%s.yaml", PLAYER_FILES_FOLDER, name);
	(void)fs::write_all(file, archipelago_tab::player_settings_yaml(tmem, "GoT", plan_json));
	(*checked)++;
}

fn void every_option_of_every_setting_makes_a_plan_archipelago_can_win() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("every_option_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	String problem;
	world_data::add_generator_items(game_world, mem, &problem)!!;
	(void)fs::make_path(PLAYER_FILES_FOLDER);

	usz checked = 0;
	Settings[2] bases = { settings::defaults(), settings::from_string(tmem, BUSY_SETTINGS)!! };
	String[2] base_names = { "defaults", "busy" };
	foreach (base_index, base : bases)
	{
		check_variant(game_world, &base, base_names[base_index], &checked);
		foreach (&spec : table::SPECS)
		{
			@pool()
			{
				foreach (value : values_to_try(spec))
				{
					if (value.equals(base.get(spec.key))) continue;
					Settings variant = base;
					variant.set(spec.key, value);
					String name = string::tformat("%s-%s-%s", base_names[base_index], spec.key.name(), value_text(value));
					check_variant(game_world, &variant, name, &checked);
				}
			};
		}
	}
	// the 0.9.2 shuffles all at once (Rocksanity, Grasssanity, Treesanity and Cowsanity, with Potsanity): hundreds of
	// spots of the new kinds in one slot
	foreach (base_index, base : bases)
	{
		Settings variant = base;
		foreach (key : (SettingKey[]){ SHUFFLE_ROCKS, SHUFFLE_GRASS, SHUFFLE_TREES, SHUFFLE_COWS, SHUFFLE_POTS })
		{
			variant.set(key, settings::boolean_value(true));
		}
		check_variant(game_world, &variant, string::tformat("%s-every-0_9_2-shuffle", base_names[base_index]), &checked);
	}
	// random mixes, as the window's Randomize All makes them: options of several settings together
	Rng stream = rng::from_seed(0x60_7A_AB_0E);
	for (usz mix = 0; mix < RANDOM_MIXES; mix++)
	{
		Settings variant = settings::defaults();
		randomize::randomize_settings(&variant, &stream, randomize::scope_all());
		check_variant(game_world, &variant, string::tformat("random-%d", mix), &checked);
	}
	io::printfn("every_option_test: %d variants, player files in %s", checked, PLAYER_FILES_FOLDER);
}
