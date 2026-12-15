// Tests for goggles::settings::settings and ::table (src/settings/settings.c3, table.c3): the Zig test blocks of
// src/settings/settings.zig, its two comptime checks (table order; every preset sets every gameplay setting, only to
// options that exist), and the baseline: every settings string the Zig CLI reported for the 75 baseline seeds
// (docs/BASELINE.md) must come out of to_string, and every string given on the command line must read back to it.
module goggles::tests::settings::settings_test;
import goggles::settings::settings;
import goggles::settings::table;
import goggles::tests::settings::baseline_data;
import goggles::tests::zig_release_text;

fn void item_restriction_entries() @test => @pool()
{
	ItemRestriction restriction = settings::parse_item_restriction("  LW Deku Scrub Nut Upgrade |Bomb Bag ")!!;
	assert(mem::equals(restriction.location, "LW Deku Scrub Nut Upgrade"));
	assert(mem::equals(restriction.item, "Bomb Bag"));
	assert(@catch(settings::parse_item_restriction("no separator")) == settings::NOT_AN_ITEM_RESTRICTION);
	assert(@catch(settings::parse_item_restriction(" | Bomb Bag")) == settings::NOT_AN_ITEM_RESTRICTION);
	assert(@catch(settings::parse_item_restriction("A | B | C")) == settings::NOT_AN_ITEM_RESTRICTION);
	String text = settings::format_item_restriction(tmem, restriction);
	assert(mem::equals(text, "LW Deku Scrub Nut Upgrade | Bomb Bag"));
}

fn void a_switch_that_became_a_choice_still_reads() @test
{
	SettingInput on = { .kind = BOOLEAN, .boolean = true };
	SettingInput off = { .kind = BOOLEAN, .boolean = false };
	assert(mem::equals(settings::check_input(OPEN_DMT, on)!!.choice, "open"));
	assert(mem::equals(settings::check_input(OPEN_DMT, off)!!.choice, "closed"));
	assert(@catch(settings::check_input(OPEN_DOOR, on)) == settings::VALUE_NOT_ALLOWED);
}

fn void settings_string_round_trip() @test => @pool()
{
	Settings st = settings::defaults();
	st.set(OPEN_FOREST, settings::choice_value("open"));
	st.set(BRIDGE_TOKENS, settings::int_value(40));
	String[*] excluded = { "KF Chest 1", "Zelda é" };
	st.set(EXCLUDED_LOCATIONS, settings::list_value(&excluded));
	String text = settings::to_string(tmem, &st);
	Settings back = settings::from_string(tmem, text)!!;
	assert(back.is(OPEN_FOREST, "open"));
	assert(back.integer(BRIDGE_TOKENS) == 40);
	assert(back.excluded().len == 2);
	assert(mem::equals(back.excluded()[1], "Zelda é"));
}

fn void output_only_settings_stay_out_of_the_settings_string() @test => @pool()
{
	// Why: the settings string is part of every seed's random stream, so turning the title subtitle off must never
	// change the seed.
	Settings defaults = settings::defaults();
	Settings changed = settings::defaults();
	changed.set(TITLE_SUBTITLE, settings::boolean_value(false));
	assert(mem::equals(settings::to_string(tmem, &defaults), settings::to_string(tmem, &changed)));
	// And reading a string back keeps the player's own choices for them.
	Settings read = settings::from_string(tmem, settings::to_string(tmem, &defaults))!!;
	settings::keep_settings_outside_string(&read, &changed);
	assert(!read.flag(TITLE_SUBTITLE));
}

fn void the_presets_only_use_options_that_arent_experimental() @test
{
	// Why: a preset is a one-click choice for players who may not read every tooltip, so it must only pick options
	// that are known to work in-game.
	foreach (preset : table::PRESETS)
	{
		foreach (key_value : preset.values)
		{
			SettingStatus status = key_value.value.kind == CHOICE
				? settings::setting_option_status(key_value.key, key_value.value.choice)
				: settings::setting_status(key_value.key);
			bool turned_on = key_value.value.kind == BOOLEAN ? key_value.value.boolean : true;
			assert(!(status == EXPERIMENTAL && turned_on), "preset %s: %s is experimental", preset.name,
				key_value.key.name());
		}
	}
}

fn void a_custom_preset_carries_the_gameplay_settings_only() @test
{
	Settings source = settings::defaults();
	source.set(OPEN_FOREST, settings::choice_value("open"));
	source.set(TITLE_SUBTITLE, settings::boolean_value(false));
	Settings applied = settings::apply_gameplay_settings(settings::defaults(), &source);
	assert(applied.is(OPEN_FOREST, "open"));
	assert(applied.flag(TITLE_SUBTITLE));
	assert(settings::same_gameplay_settings(&applied, &source));
}

fn void split_status_notes() @test
{
	char[256] buffer;
	SplitStatus a = settings::split_status(&buffer, "Skip Area Intro Cutscenes (needs further testing)");
	assert(mem::equals(a.text, "Skip Area Intro Cutscenes"));
	assert(a.status == TESTING);
	SplitStatus b = settings::split_status(&buffer, "Remove (replaced by junk, experimental)");
	assert(mem::equals(b.text, "Remove (replaced by junk)"));
	assert(b.status == EXPERIMENTAL);
}

// ------------------------------------------------------------------------------- Zig's comptime table checks

fn void the_table_is_in_key_order() @test
{
	// Zig: "settings table out of order" (the table and the Key enum are written separately).
	assert(table::SPECS.len == table::KEY_COUNT);
	assert(table::KEY_NAMES.len == table::KEY_COUNT);
	foreach (usz index, setting : table::SPECS) assert(setting.key.ordinal == index, "table out of order at %d", index);
}

fn void every_preset_sets_every_gameplay_setting_to_an_existing_option() @test
{
	foreach (preset : table::PRESETS)
	{
		usz count = 0;
		foreach (key_value : preset.values)
		{
			SettingSpec* setting = settings::spec(key_value.key);
			assert(key_value.value.kind == setting.kind, "preset %s: wrong kind for %s", preset.name, key_value.key.name());
			if (setting.kind == CHOICE)
			{
				assert(@ok(setting.option(key_value.value.choice)), "preset %s has an unknown option for %s",
					preset.name, key_value.key.name());
			}
			assert(settings::is_gameplay_key(key_value.key), "preset %s sets %s", preset.name, key_value.key.name());
			count++;
		}
		assert(count == table::KEY_COUNT - settings::NON_GAMEPLAY_KEYS.len, "preset %s doesn't set every gameplay setting",
			preset.name);
		// And no setting twice (so the count means every one).
		foreach (usz i, a : preset.values)
		{
			foreach (b : preset.values[i + 1..]) assert(a.key != b.key);
		}
	}
}

fn void every_preset_has_the_shared_time_savers_and_new_colors_each_seed() @test
{
	// Why: the 0.9.0 preset review asked for these in every preset, whatever its difficulty.
	SettingKey[*] always_on = {
		SKIP_CUTSCENES, SKIP_STORY_SCENES, SKIP_NPC_DIALOGS, SKIP_KAEPORA, SKIP_OPENING, SKIP_DEKU_TALK, QUICK_CHESTS,
		SKIP_GANON_TRIALS, GS_ANY_TIME, ANJU_ONE_CUCCO, BIG_POE_ONE,
	};
	foreach (&preset : table::PRESETS)
	{
		Settings applied = settings::apply_preset(settings::defaults(), preset);
		foreach (key : always_on) assert(applied.flag(key), "preset %s: %s is off", preset.name, key.name());
		assert(applied.choice(BUNNY_HOOD_SPEED_BOOST) == "2.0", "preset %s: Bunny Hood isn't 2x", preset.name);
		assert(preset.new_navi_and_tunic_colors_each_seed, "preset %s keeps the chosen colors", preset.name);
		// every cutscene setting is in the list above
		foreach (spec : table::SPECS)
		{
			if (spec.group == "Cutscenes") assert(applied.flag(spec.key), "preset %s: %s is off", preset.name, spec.key.name());
		}
	}
}

fn void the_presets_still_get_harder_in_order() @test
{
	// Beginner opens the world and gives the maps; Hell adds Hardcore options the others don't use.
	Settings beginner = settings::apply_preset(settings::defaults(), settings::find_preset("Beginner")!!);
	Settings hell = settings::apply_preset(settings::defaults(), settings::find_preset("Hell")!!);
	assert(beginner.choice(OPEN_FOREST) == "open" && beginner.choice(MAPS_COMPASSES) == "start_with");
	assert(hell.flag(HARDCORE_ONE_HEART_START) && hell.choice(HINT_DISTRIBUTION) == "useless");
	foreach (&preset : table::PRESETS)
	{
		Settings applied = settings::apply_preset(settings::defaults(), preset);
		// the hardcore options that can end a run stay a player's own choice
		assert(!applied.flag(HARDCORE_DELETE_SAVE_ON_DEATH) && !applied.flag(HARDCORE_LOSE_CONTAINER_PER_HIT));
	}
}

fn void table_basics() @test
{
	assert(table::PRESETS.len == 5);
	assert(mem::equals(table::PRESETS[0].name, "Beginner"));
	assert(mem::equals(table::PRESETS[4].name, "Race"));
	assert(settings::key_by_name("open_forest")!! == OPEN_FOREST);
	assert(@catch(settings::key_by_name("OPEN_FOREST")) == settings::UNKNOWN_SETTING);
	assert(settings::merged_into("skip_area_intros")!! == SKIP_STORY_SCENES);
	assert(mem::equals(settings::current_name("free_bombs"), "bag_bombs_no_bracelet"));
	assert(settings::is_retired("cache_files") && settings::is_retired("unrestricted_items"));
	assert(!settings::is_retired("open_forest"));
	assert(settings::spec(BUNNY_HOOD_SPEED_BOOST).changes_game_code);
	assert(!settings::spec(BRIDGE_TOKENS_RANDOM).has_own_status_badge);
	assert(settings::spec(OPEN_DMT).has_from_boolean);
	assert(settings::spec(BRIDGE_TOKENS).max == 100);
	assert(mem::equals(settings::badge_widget_name(TESTING), "TestingBadge"));
	assert(mem::equals(settings::find_preset("Hell")!!.name, "Hell"));
	Settings defaults = settings::defaults();
	assert(@catch(settings::matching_preset(&defaults)) == settings::NO_SUCH_PRESET);
	Settings standard = settings::apply_preset(defaults, settings::find_preset("Standard")!!);
	assert(mem::equals(settings::matching_preset(&standard)!!, "Standard"));
	// Tooltips are joined lines, word for word (spot check of the first setting's).
	assert(mem::equals(settings::spec(LOGIC_RULES).tip,
		"Glitchless: the seed can always be beaten without glitches. The logic is cautious, so it may expect\n"
		"an item a little earlier than you strictly need it.\n"
		"No Logic: items are placed completely at random; the seed may be unbeatable."));
}

// --------------------------------------------------------------------------------------------- the baseline

fn Settings settings_of_case(BaselineCase* baseline)
{
	Settings st = settings::defaults();
	// the baseline was made with the Zig reference's presets
	if (baseline.preset.len > 0) st = settings::apply_preset(st, zig_release_text::find_zig_preset(baseline.preset)!!);
	foreach (change : baseline.changes)
	{
		SettingKey key = settings::key_by_name(change.name)!!;
		SettingInput input = { .kind = change.kind };
		switch (change.kind)
		{
			case BOOLEAN: input.boolean = change.boolean;
			case INT: input.integer = change.integer;
			case STRING: input.string = change.text;
			case LIST: input.list = change.list;
			case OTHER: unreachable();
		}
		st.set(key, settings::check_input(key, input)!!);
	}
	return st;
}

fn void baseline_settings_strings_match_zig() @test => @pool()
{
	usz seeds = 0;
	foreach (&baseline : baseline_data::BASELINE_CASES)
	{
		Settings st = settings_of_case(baseline);
		String text = settings::to_string(tmem, &st);
		assert(mem::equals(text, baseline.reported_string), "seeds %s: %s, Zig reported %s", baseline.seed_ids, text,
			baseline.reported_string);
		seeds += baseline.seed_ids.tsplit(" ").len;
	}
	assert(seeds == baseline_data::BASELINE_SEED_COUNT);
}

fn void baseline_input_strings_read_back() @test => @pool()
{
	foreach (&baseline : baseline_data::BASELINE_CASES)
	{
		Settings expected = settings_of_case(baseline);
		// The CLI's --settings string (Python's zlib), and the string it reported (this encoder's), both read back.
		String[2] texts = { baseline.input_string, baseline.reported_string };
		foreach (text : texts)
		{
			if (text.len == 0) continue;
			Settings read = settings::from_string(tmem, text)!!;
			foreach (setting : table::SPECS)
			{
				assert(read.get(setting.key).equals(expected.get(setting.key)), "seeds %s: %s differs",
					baseline.seed_ids, setting.key.name());
			}
			assert(mem::equals(settings::to_string(tmem, &read), baseline.reported_string));
		}
	}
}
