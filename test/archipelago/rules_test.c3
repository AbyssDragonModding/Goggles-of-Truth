// Tests for goggles::archipelago::rules (src/archipelago/rules.c3): the logic's rules written as data must give what
// logic.c3 gives, for every named rule and every kind of location rule, on many random item sets and options. A rule
// changed in logic.c3 and not in the mirror fails here. Debug builds only (the GOGGLES_ARCHIPELAGO feature).
module goggles::tests::archipelago::rules_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::rules, goggles::logic::logic;

const usz TRIALS = 4000;

<* A small fixed random stream (splitmix64), so a failure repeats. *>
struct TestRandom
{
	ulong state;
}

fn ulong TestRandom.next(&self)
{
	self.state += 0x9E3779B97F4A7C15;
	ulong z = self.state;
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

fn ulong TestRandom.below(&self, ulong bound) => self.next() % bound;
fn bool TestRandom.chance(&self, ulong percent) => self.below(100) < percent;

fn Options random_options(TestRandom* random)
{
	Options o = logic::default_options();
	o.bag_bombs_no_bracelet = random.chance(50);
	o.open_forest = OpenForest::from_ordinal(random.below(3));
	o.open_zora = random.chance(50);
	o.open_door = random.chance(50);
	o.saria_song_ocarina = random.chance(50);
	o.dodongo_bag_bombs = random.chance(50);
	o.shuffle_ocarinas = random.chance(50);
	o.open_dmt = random.chance(50);
	o.skip_child_zelda = random.chance(50);
	o.skip_ganon_trials = random.chance(50);
	o.rainbow_bridge = Bridge::from_ordinal(random.below(7));
	o.map_items = random.chance(50);
	o.bridge_medallions = (long)random.below(7);
	o.bridge_tokens = (long)random.below(101);
	o.skip_epona_race = random.chance(50);
	o.skip_mask_quest = random.chance(50);
	o.start_adult = random.chance(30);
	o.child_only = random.chance(10);
	foreach (&ring : o.key_ring) *ring = random.chance(50);
	foreach (&boss_key : o.boss_key_item) *boss_key = random.chance(50);
	o.swimming_requires_bronze_scale = random.chance(50);
	o.climbing_requires_ladder = random.chance(50);
	// the Archipelago rules are this release's logic (an Archipelago slot's seed always has its logic version)
	o.dungeon_needs_0_9_2 = true;
	return o;
}

<* Each item owned with one chance for the whole set (from almost nothing to almost everything), 1 to 3 copies. *>
fn void fill_random_items(TestRandom* random, State* s)
{
	ulong percent = random.below(101);
	foreach (&count : s.counts)
	{
		*count = random.chance(percent) ? (ushort)(1 + random.below(3)) : 0;
	}
	if (random.chance(percent)) s.counts[Item.TOKEN_GOLD.id()] = (ushort)random.below(111);
	s.clear_cache();
}

fn LocationRule random_location_rule(TestRandom* random)
{
	switch (LocationRuleKind::from_ordinal(random.below(LocationRuleKind::values.len)))
	{
		case SPECIAL:
			return logic::special_rule(Special::from_ordinal(random.below(Special::values.len)));
		case DUNGEON:
			LocationRule dungeon = logic::dungeon_location_rule(Derived::from_ordinal(random.below(Derived::values.len)),
				GsTool::from_ordinal(random.below(3)));
			dungeon.dungeon.needs_grass_cutter = random.chance(20);
			return dungeon;
		case OVERWORLD:
			return logic::overworld_rule({
				.region = Region::from_ordinal(random.below(Region::values.len)),
				.child = random.chance(70),
				.adult = random.chance(70),
				.kf_free = random.chance(10),
				.is_gs = random.chance(30),
				.bean_gs = random.chance(30),
				.in_storms_grotto = random.chance(20),
				.needs_lens = random.chance(20),
				.needs_grass_cutter = random.chance(20),
				.needs_epona_song = random.chance(20),
				.needs_horse_race = random.chance(20),
			});
		case FOUNTAIN_FAIRY:
			return logic::fountain_fairy_rule(FairyFountain::from_ordinal(random.below(FairyFountain::values.len)),
				random.chance(70), random.chance(70));
		case ZORA_DOMAIN_POOL: return logic::plain_rule(ZORA_DOMAIN_POOL);
		case DEKU_SLINGSHOT_CHEST: return logic::plain_rule(DEKU_SLINGSHOT_CHEST);
		case ADULT_ONLY: return logic::plain_rule(ADULT_ONLY);
		case GV_SILVER_BOULDER_CHEST: return logic::plain_rule(GV_SILVER_BOULDER_CHEST);
		case NEVER: return logic::plain_rule(NEVER);
	}
}

fn void every_named_rule_matches_the_logic() @test
{
	RuleSet rule_set;
	rule_set.init(mem);
	defer rule_set.free();
	TestRandom random = { .state = 0x60661E5 };
	for (usz trial = 0; trial < TRIALS; trial++)
	{
		@pool()
		{
			Options options = random_options(&random);
			State s = logic::new_state(tmem, logic::ITEM_COUNT, &options);
			fill_random_items(&random, &s);
			Evaluation evaluation;
			evaluation.init(tmem, &rule_set, &s);

			foreach (derived : Derived::values)
			{
				Rule* mirrored = rule_set.rule_named(rules::derived_rule_name(tmem, derived));
				assert(evaluation.eval(mirrored) == s.is(derived), "derived.%s differs (trial %d)", derived.name(), trial);
			}
			foreach (region : Region::values)
			{
				foreach (age : Age::values)
				{
					Rule* access = rule_set.rule_named(rules::region_rule_name(tmem, region, age));
					assert(evaluation.eval(access) == logic::region_access(&s, region, age),
						"region.%s.%s differs (trial %d)", region.name(), rules::age_name(age), trial);
					Rule* extra = rule_set.rule_named(rules::region_extra_rule_name(tmem, region, age));
					assert(evaluation.eval(extra) == logic::region_extra(&s, region, age),
						"region_extra.%s.%s differs (trial %d)", region.name(), rules::age_name(age), trial);
				}
			}
			foreach (special : Special::values)
			{
				Rule* mirrored = rule_set.rule_named(rules::special_rule_name(tmem, special));
				assert(evaluation.eval(mirrored) == logic::special(&s, special), "special.%s differs (trial %d)", special.name(), trial);
			}
			foreach (fountain : FairyFountain::values)
			{
				foreach (age : Age::values)
				{
					Rule* mirrored = rule_set.rule_named(rules::fountain_rule_name(tmem, fountain, age));
					assert(evaluation.eval(mirrored) == logic::fountain_fairy_reachable(&s, fountain, age),
						"fountain %s differs (trial %d)", logic::FAIRY_FOUNTAIN_NAMES[fountain.ordinal], trial);
				}
			}
		};
	}
}

fn void every_kind_of_location_rule_matches_the_logic() @test
{
	RuleSet rule_set;
	rule_set.init(mem);
	defer rule_set.free();
	TestRandom random = { .state = 0xA9C4 };
	for (usz trial = 0; trial < TRIALS; trial++)
	{
		@pool()
		{
			Options options = random_options(&random);
			State s = logic::new_state(tmem, logic::ITEM_COUNT, &options);
			fill_random_items(&random, &s);
			Evaluation evaluation;
			evaluation.init(tmem, &rule_set, &s);
			for (usz location = 0; location < 20; location++)
			{
				LocationRule location_rule = random_location_rule(&random);
				Rule* mirrored = rule_set.location_rule(location_rule);
				assert(evaluation.eval(mirrored) == logic::check(&s, location_rule),
					"a %s location rule differs (trial %d)", location_rule.kind, trial);
			}
		};
	}
}

<* Archipelago's fill expects more items never to lose a location: NOT and SELECT may only test options. *>
fn void only_options_are_negated_or_selected_on() @test
{
	RuleSet rule_set;
	rule_set.init(mem);
	defer rule_set.free();
	foreach (entry : rule_set.named) assert_option_tests_read_options_only(entry.rule, entry.name);
}

fn void assert_option_tests_read_options_only(Rule* rule, String rule_name) @local
{
	if (rule.op == NOT || rule.op == SELECT)
	{
		assert(reads_options_only(rule.parts[0]), "%s negates or selects on items", rule_name);
	}
	foreach (part : rule.parts) assert_option_tests_read_options_only(part, rule_name);
}

fn bool reads_options_only(Rule* rule) @local
{
	switch (rule.op)
	{
		case OPTION:
		case OPTION_IS:
		case CONSTANT:
			return true;
		case ALL:
		case ANY:
		case NOT:
		case SELECT:
			foreach (part : rule.parts) if (!reads_options_only(part)) return false;
			return true;
		default:
			return false;
	}
}
