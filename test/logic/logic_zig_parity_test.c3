// Parity with the Zig reference's src/logic/logic.zig: rebuilds, from the C3 module, the exact lines a Zig harness
// printed (logic_zig_values.c3): the enum names, the options of many settings, and for 48 random option sets with 6
// random item states each, the tier counts and 608 rule results (every derived rule, every special, every region's
// access and extra at both ages, the fairy fountains, the primitives, check() on every kind of location rule and 48
// random overworld rules, the uncached rules, and a fresh clone asked in reverse order). The random cases come from
// the same splitmix64 stream the harness used, drawn in the same order.
module goggles::tests::logic::logic_zig_parity_test;
import goggles::logic::logic;
import goggles::settings::settings;
import goggles::settings::table;
import goggles::tests::logic::logic_zig_values;
import goggles::tests::zig_release_text;
import std::io;

// ------------------------------------------------------------------------------------- the harness's random stream

struct SplitMix @local
{
	ulong state;
}

fn ulong SplitMix.next(&self)
{
	self.state += 0x9E3779B97F4A7C15;
	ulong z = self.state;
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

fn ulong SplitMix.below(&self, ulong n) => self.next() % n;
fn bool SplitMix.bit(&self) => self.below(2) == 1;

// ------------------------------------------------------------------------------------- the harness's lines

fn void append_options(DString* out, Options o) @local
{
	out.appendf("%d%d%d%d%d%d%d%d%d%d%d%d %d %d %d%d%d%d",
		(int)o.bag_bombs_no_bracelet, (int)o.open_forest.ordinal, (int)o.open_zora, (int)o.open_door,
		(int)o.saria_song_ocarina, (int)o.dodongo_bag_bombs, (int)o.shuffle_ocarinas, (int)o.open_dmt,
		(int)o.skip_child_zelda, (int)o.skip_ganon_trials, (int)o.rainbow_bridge.ordinal, (int)o.map_items,
		o.bridge_medallions, o.bridge_tokens, (int)o.skip_epona_race, (int)o.skip_mask_quest, (int)o.start_adult,
		(int)o.child_only);
	out.append(" ");
	foreach (b : o.key_ring) out.appendf("%d", (int)b);
	out.append(" ");
	foreach (b : o.boss_key_item) out.appendf("%d", (int)b);
}

<* Compares the next expected line with `actual`, printing both on a mismatch. *>
fn void expect_line(String[] expected, usz* index, String actual) @local
{
	assert(*index < expected.len, "more lines than the Zig harness printed");
	String wanted = expected[*index];
	if (!mem::equals(wanted, actual))
	{
		io::printfn("line %d differs:\n  zig: %s\n  c3:  %s", *index, wanted, actual);
	}
	assert(mem::equals(wanted, actual));
	*index += 1;
}

fn void name_line(DString* out, String title, String[] names) @local
{
	out.clear();
	out.append(title);
	foreach (name : names)
	{
		out.append(" ");
		out.append(name);
	}
}

fn void every_enum_name_and_order_matches_zig() @test
{
	@pool()
	{
		DString line;
		line.init(tmem);
		usz index = 0;
		// the items Zig had (the ones added since come last)
		name_line(&line, "ITEMS", logic::ITEM_KEYS[:zig_release_text::ZIG_ITEM_COUNT]);
		expect_line(&logic_zig_values::ZIG_NAME_LINES, &index, line.str_view());
		name_line(&line, "DERIVED", &logic::DERIVED_NAMES);
		expect_line(&logic_zig_values::ZIG_NAME_LINES, &index, line.str_view());
		name_line(&line, "REGIONS", &logic::REGION_NAMES);
		expect_line(&logic_zig_values::ZIG_NAME_LINES, &index, line.str_view());
		name_line(&line, "SPECIAL", &logic::SPECIAL_NAMES);
		expect_line(&logic_zig_values::ZIG_NAME_LINES, &index, line.str_view());
		name_line(&line, "FOUNTAINS", &logic::FAIRY_FOUNTAIN_NAMES);
		expect_line(&logic_zig_values::ZIG_NAME_LINES, &index, line.str_view());
		assert(index == logic_zig_values::ZIG_NAME_LINES.len);
	};
}

fn void options_from_settings_match_zig() @test
{
	const SettingKey[6] CHOICE_KEYS = { OPEN_FOREST, OPEN_ZORA, OPEN_DOOR, OPEN_DMT, RAINBOW_BRIDGE, MAPS_COMPASSES };
	const SettingKey[8] FLAG_KEYS = {
		BAG_BOMBS_NO_BRACELET, SARIA_SONG_OCARINA, DODONGO_BAG_BOMBS, SHUFFLE_OCARINAS, SKIP_CHILD_ZELDA,
		SKIP_GANON_TRIALS, SKIP_EPONA_RACE, SKIP_MASK_QUEST,
	};
	@pool()
	{
		DString line;
		line.init(tmem);
		usz index = 0;

		line.append("OPTIONS_DEFAULT ");
		append_options(&line, logic::default_options());
		expect_line(&logic_zig_values::ZIG_OPTION_LINES, &index, line.str_view());

		Settings defaults = settings::defaults();
		line.clear();
		line.append("FROM_DEFAULTS ");
		append_options(&line, logic::options_from_settings(&defaults));
		expect_line(&logic_zig_values::ZIG_OPTION_LINES, &index, line.str_view());

		// the Zig reference's presets: its option lines were recorded with them
		foreach (&preset : zig_release_text::ZIG_PRESETS)
		{
			Settings applied = settings::apply_preset(settings::defaults(), preset);
			line.clear();
			line.appendf("PRESET %s ", preset.name);
			append_options(&line, logic::options_from_settings(&applied));
			expect_line(&logic_zig_values::ZIG_OPTION_LINES, &index, line.str_view());
		}
		foreach (key : CHOICE_KEYS)
		{
			foreach (option : settings::spec(key).options)
			{
				Settings changed = settings::defaults();
				changed.set(key, settings::choice_value(option.value));
				line.clear();
				line.appendf("CHOICE %s=%s ", key.name(), option.value);
				append_options(&line, logic::options_from_settings(&changed));
				expect_line(&logic_zig_values::ZIG_OPTION_LINES, &index, line.str_view());
			}
		}
		foreach (key : FLAG_KEYS)
		{
			Settings changed = settings::defaults();
			changed.set(key, settings::boolean_value(!changed.flag(key)));
			line.clear();
			line.appendf("FLAG %s ", key.name());
			append_options(&line, logic::options_from_settings(&changed));
			expect_line(&logic_zig_values::ZIG_OPTION_LINES, &index, line.str_view());
		}
		foreach (long n : (long[4]){ 0, 1, 3, 6 })
		{
			Settings changed = settings::defaults();
			changed.set(BRIDGE_MEDALLIONS, settings::int_value(n));
			changed.set(BRIDGE_TOKENS, settings::int_value(n * 17));
			line.clear();
			line.appendf("INT %d ", n);
			append_options(&line, logic::options_from_settings(&changed));
			expect_line(&logic_zig_values::ZIG_OPTION_LINES, &index, line.str_view());
		}
		assert(index == logic_zig_values::ZIG_OPTION_LINES.len);
	};
}

// ------------------------------------------------------------------------------------- the random cases

const Item[12] MELODIES @local = {
	MELODY_ZELDA_LULLABY, MELODY_EPONA_SONG, MELODY_SARIA_SONG, MELODY_SUN_SONG, MELODY_TIME_SONG, MELODY_STORM_SONG,
	MELODY_FOREST_MINUET, MELODY_FIRE_BOLERO, MELODY_WATER_SERENADE, MELODY_SHADOW_NOCTURNE, MELODY_SPIRIT_REQUIEM,
	MELODY_LIGHT_PRELUDE,
};

struct ResultBits @local
{
	bool[2048] bits;
	usz count;
}

fn void ResultBits.put(&self, bool value)
{
	self.bits[self.count] = value;
	self.count += 1;
}

<* The harness's evaluate(): the same questions in the same order on the same state. *>
fn void evaluate(State* s, SplitMix* random, DString* out) @local
{
	out.appendf("%d,%d,%d,%d,%d,%d;", logic::bomb_bag_tiers(s), logic::hookshot_tiers(s), logic::strength_tiers(s),
		logic::scale_tiers(s), logic::wallet_tiers(s), logic::ocarina_tiers(s));
	ResultBits r;
	for (usz d = 0; d < logic::DERIVED_COUNT; d++) r.put(s.is(Derived::from_ordinal(d)));
	for (usz k = 0; k < logic::SPECIAL_NAMES.len; k++) r.put(logic::special(s, Special::from_ordinal(k)));
	for (usz region_index = 0; region_index < logic::REGION_NAMES.len; region_index++)
	{
		Region region = Region::from_ordinal(region_index);
		r.put(logic::region_access(s, region, CHILD));
		r.put(logic::region_access(s, region, ADULT));
		r.put(logic::region_extra(s, region, CHILD));
		r.put(logic::region_extra(s, region, ADULT));
	}
	for (usz f = 0; f < logic::FAIRY_FOUNTAIN_NAMES.len; f++)
	{
		r.put(logic::fountain_fairy_reachable(s, FairyFountain::from_ordinal(f), CHILD));
		r.put(logic::fountain_fairy_reachable(s, FairyFountain::from_ordinal(f), ADULT));
	}
	r.put(logic::bombs(s));
	r.put(logic::child_bombs(s));
	r.put(logic::bombs_at(s, CHILD));
	r.put(logic::bombs_at(s, ADULT));
	r.put(logic::hookshot(s));
	r.put(logic::longshot(s));
	r.put(logic::bow(s));
	r.put(logic::lens(s));
	r.put(logic::dins(s));
	r.put(logic::scale(s));
	r.put(logic::golden_scale(s));
	r.put(logic::str1(s));
	r.put(logic::child_str1(s));
	r.put(logic::str2(s));
	r.put(logic::str3(s));
	r.put(logic::adult_wallet(s));
	r.put(logic::bottle(s));
	r.put(logic::ocarina(s));
	r.put(logic::stones(s));
	r.put(logic::moat(s));
	r.put(logic::mask_shop(s));
	r.put(logic::mask_shop_lends_skull_mask(s));
	r.put(logic::mask_shop_lends_mask_of_truth(s));
	r.put(logic::giant_wallet(s));
	r.put(logic::tokens(s, 10));
	r.put(logic::tokens(s, 100));
	for (usz i = 0; i < logic::KEY_DUNGEON_COUNT; i++) r.put(logic::dungeon_keys(s, i));
	foreach (melody : MELODIES) r.put(logic::song(s, melody));
	for (usz d = 0; d < logic::DERIVED_COUNT; d++)
	{
		for (usz gs = 0; gs < 3; gs++)
		{
			r.put(logic::check(s, logic::dungeon_location_rule(Derived::from_ordinal(d), GsTool::from_ordinal(gs))));
		}
	}
	r.put(logic::check(s, logic::plain_rule(ZORA_DOMAIN_POOL)));
	r.put(logic::check(s, logic::plain_rule(DEKU_SLINGSHOT_CHEST)));
	r.put(logic::check(s, logic::plain_rule(ADULT_ONLY)));
	r.put(logic::check(s, logic::plain_rule(GV_SILVER_BOULDER_CHEST)));
	r.put(logic::check(s, logic::plain_rule(NEVER)));
	for (usz k = 0; k < logic::SPECIAL_NAMES.len; k++) r.put(logic::check(s, logic::special_rule(Special::from_ordinal(k))));
	for (usz f = 0; f < logic::FAIRY_FOUNTAIN_NAMES.len; f++)
	{
		FairyFountain fountain = FairyFountain::from_ordinal(f);
		r.put(logic::check(s, logic::fountain_fairy_rule(fountain, true, false)));
		r.put(logic::check(s, logic::fountain_fairy_rule(fountain, false, true)));
		r.put(logic::check(s, logic::fountain_fairy_rule(fountain, true, true)));
	}
	for (usz i = 0; i < 48; i++)
	{
		// the harness draws the fields in declaration order
		OverworldLocation o;
		o.region = Region::from_ordinal(random.below(18));
		o.child = random.bit();
		o.adult = random.bit();
		o.kf_free = random.below(8) == 0;
		o.is_gs = random.bit();
		o.bean_gs = random.bit();
		o.in_storms_grotto = random.below(4) == 0;
		o.needs_lens = random.below(4) == 0;
		r.put(logic::check(s, logic::overworld_rule(o)));
	}
	for (usz d = 0; d < logic::DERIVED_COUNT; d++) r.put(logic::eval_derived(s, Derived::from_ordinal(d)));
	State copy = s.clone(tmem);
	defer copy.deinit(tmem);
	for (usz k = logic::SPECIAL_NAMES.len; k > 0; k--) r.put(logic::special(&copy, Special::from_ordinal(k - 1)));
	for (usz j = 0; j < r.count; j += 4)
	{
		int digit = 0;
		for (usz k = 0; k < 4; k++)
		{
			digit <<= 1;
			if (j + k < r.count && r.bits[j + k]) digit |= 1;
		}
		out.appendf("%x", digit);
	}
}

fn void every_rule_matches_zig_for_random_options_and_item_states() @test
{
	const int OPTION_CASES = 48;
	const int STATES_PER_CASE = 6;
	SplitMix random = { .state = 0x4C4F474943 };
	usz index = 0;
	for (int case_number = 0; case_number < OPTION_CASES; case_number++)
	{
		@pool()
		{
			Options o = logic::default_options();
			o.bag_bombs_no_bracelet = random.bit();
			o.open_forest = OpenForest::from_ordinal(random.below(3));
			o.open_zora = random.bit();
			o.open_door = random.bit();
			o.saria_song_ocarina = random.bit();
			o.dodongo_bag_bombs = random.bit();
			o.shuffle_ocarinas = random.bit();
			o.open_dmt = random.bit();
			o.skip_child_zelda = random.bit();
			o.skip_ganon_trials = random.bit();
			o.rainbow_bridge = Bridge::from_ordinal(random.below(7));
			o.map_items = random.bit();
			o.bridge_medallions = (long)random.below(8);
			o.bridge_tokens = (long)random.below(121);
			o.skip_epona_race = random.bit();
			o.skip_mask_quest = random.bit();
			o.start_adult = random.below(3) == 0;
			o.child_only = random.below(8) == 0;
			foreach (&b : o.key_ring) *b = random.below(3) == 0;
			foreach (&b : o.boss_key_item) *b = random.below(3) == 0;
			DString line;
			line.init(tmem);
			line.appendf("CASE %d ", case_number);
			append_options(&line, o);
			expect_line(&logic_zig_values::ZIG_CASE_LINES, &index, line.str_view());
			for (int state_number = 0; state_number < STATES_PER_CASE; state_number++)
			{
				State s = logic::new_state(tmem, logic::ITEM_COUNT, &o);
				defer s.deinit(tmem);
				ulong percent;
				switch (random.below(4))
				{
					case 0: percent = 25;
					case 1: percent = 50;
					case 2: percent = 75;
					default: percent = 95;
				}
				// the items Zig had: the ones added since stay out (their settings are off), so the stream is drawn as Zig drew it
				for (usz item_index = 0; item_index < zig_release_text::ZIG_ITEM_COUNT; item_index++)
				{
					if (random.below(100) >= percent) continue;
					ItemId item = (ItemId)item_index;
					ulong copies = item == Item.TOKEN_GOLD.id() ? random.below(121) : 1 + random.below(3);
					for (ulong c = 0; c < copies; c++) s.add_keeping_cache(item);
				}
				s.clear_cache();
				line.clear();
				evaluate(&s, &random, &line);
				expect_line(&logic_zig_values::ZIG_CASE_LINES, &index, line.str_view());
			}
		};
	}
	assert(index == logic_zig_values::ZIG_CASE_LINES.len);
}
