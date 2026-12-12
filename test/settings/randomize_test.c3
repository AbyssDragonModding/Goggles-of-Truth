// Tests for goggles::settings::randomize (src/settings/randomize.c3): the two Zig test blocks of
// src/settings/randomize.zig. (Draw-for-draw parity with Zig is in settings_zig_parity_test.c3.)
module goggles::tests::settings::randomize_test;
import goggles::settings::settings;
import goggles::settings::randomize;
import goggles::core::rng;

fn void rolls_only_what_is_random_the_same_for_a_seed() @test => @pool()
{
	Settings st = settings::defaults();
	Rolled plain = randomize::roll_random_choices(tmem, &st, "seed A");
	assert(plain.rolls.len == 0);
	st.set(OPEN_FOREST, settings::choice_value("random"));
	st.set(RAINBOW_BRIDGE, settings::choice_value("random"));
	st.set(RANDOM_START_ITEMS, settings::choice_value("3"));
	Rolled first = randomize::roll_random_choices(tmem, &st, "seed A");
	Rolled again = randomize::roll_random_choices(tmem, &st, "seed A");
	assert(!first.settings.is(OPEN_FOREST, "random"));
	assert(!first.settings.is(RAINBOW_BRIDGE, "random"));
	assert(mem::equals(first.settings.choice(OPEN_FOREST), again.settings.choice(OPEN_FOREST)));
	assert(first.settings.starting_inventory().len == 3);
	// Never a bridge that needs all 100 tokens.
	for (usz k = 0; k < 40; k++)
	{
		Rolled rolled = randomize::roll_random_choices(tmem, &st, string::tformat("seed %d", k));
		assert(!rolled.settings.is(RAINBOW_BRIDGE, "all_tokens") && !rolled.settings.is(RAINBOW_BRIDGE, "everything"));
	}
}

fn void the_buttons_leave_logic_rules_the_lists_and_general_settings_alone() @test
{
	Settings st = settings::defaults();
	Rng stream = rng::from_seed(1);
	randomize::randomize_settings(&st, &stream, randomize::scope_all());
	assert(st.is(LOGIC_RULES, settings::spec(LOGIC_RULES).default_value.choice));
	assert(st.starting_inventory().len == 0);
	assert(st.flag(TITLE_SUBTITLE) == settings::spec(TITLE_SUBTITLE).default_value.boolean);
	assert(randomize::has_randomizable(randomize::scope_tab("Quality of Life")));
	assert(!randomize::has_randomizable(randomize::scope_tab("Exclusions")));
}
