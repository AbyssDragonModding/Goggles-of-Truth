// Tests for Reachable only (src/core/seedchecklist_reachable.c3, src/logic/rule_text.c3): the tracker's levels as the
// logic's items, the seed's logic options from spoiler.json, a few known rules, and the rule texts the scan writes.
module goggles::tests::core::seedchecklist_reachable_test;
import goggles::core::seedchecklist;
import goggles::logic::logic;
import goggles::settings::settings, goggles::settings::table, goggles::settings::usersettings;
import goggles::generator::fill;
import goggles::formats::toml;
import std::collections::list;

fn usz entry(String id) @local => seedchecklist::tracker_entry_index(id)!!;

fn usz check_named(SeedChecklist* checklist, String location_name) @local
{
	foreach (usz check_index, check : checklist.checks) if (check.location_name == location_name) return check_index;
	unreachable("no check %s", location_name);
}

<* A spoiler.json of the shape the generator writes, with `settings` as the "settings" object's members. *>
fn String reachable_spoiler(String settings_members) @local
{
	return string::tformat(`{"version": "0.9.0", "placement_version": "0.9.0", "seed": "REACH", "settings_string": "abc",
 "settings": {%s}, "locations": {
  "KF Kokiri Sword Chest": "Kokiri Sword",
  "KF Midos Top Left Chest": "Progressive Hookshot",
  "Forest Temple First Room Chest": "Key Ring (Forest Temple)",
  "Forest Temple Boss Key Chest": "Boss Key (Forest Temple)",
  "ZD King Zora Thawed": "Ruto's Letter",
  "Fire Temple Chest 2": "Small Key (Fire Temple)"
}}`, settings_members);
}

fn SeedChecklist checklist_with(String settings_members) @local
{
	return seedchecklist::from_spoiler_text(mem, reachable_spoiler(settings_members), "", null)!!;
}

// ------------------------------------------------------------------------------------- tracker -> logic items

fn void the_tracker_levels_become_the_logics_items() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless"`);
	defer checklist.free();
	checklist.tracker_levels[entry("hookshot")] = 2;
	checklist.tracker_levels[entry("strength")] = 3;
	checklist.tracker_levels[entry("bomb_bag")] = 1;
	checklist.tracker_levels[entry("ocarina")] = 1;
	checklist.tracker_levels[entry("kokiri_sword")] = 1;
	checklist.tracker_levels[entry("song_of_time")] = 1;
	checklist.tracker_levels[entry("kokiri_emerald")] = 1;
	checklist.tracker_levels[entry("light_medallion")] = 1;
	checklist.tracker_levels[entry("skulltula_tokens")] = 37;
	checklist.tracker_levels[entry("gerudo_pass")] = 1;
	// the Child's Wallet (level 1) is the one Link starts with: no upgrade; the Giant's Wallet (3) is two
	checklist.tracker_levels[entry("wallet")] = 1;
	// the Biggoron Sword and the masks: nothing the logic reads
	checklist.tracker_levels[entry("biggoron_sword")] = 1;
	checklist.tracker_levels[entry("bunny_hood")] = 1;

	logic::Options options = logic::default_options();
	logic::State state = checklist.tracker_state(tmem, &options);
	assert(state.count(logic::Item.PROGRESSIVE_HOOKSHOT.id()) == 2);
	assert(logic::longshot(&state));
	assert(logic::str3(&state));
	assert(logic::bombs(&state));
	assert(logic::ocarina(&state));
	assert(logic::song(&state, MELODY_TIME_SONG));
	assert(!logic::song(&state, MELODY_STORM_SONG));
	assert(state.has(SWORD_KOKIRI) && state.has(STONE_FOREST) && state.has(MEDAL_LIGHT) && state.has(TOKEN_GERUDO));
	assert(state.count(logic::Item.TOKEN_GOLD.id()) == 37);
	assert(!logic::adult_wallet(&state));
	checklist.tracker_levels[entry("wallet")] = 3;
	logic::State richer = checklist.tracker_state(tmem, &options);
	assert(logic::giant_wallet(&richer));
	// nothing else was given
	usz total = 0;
	foreach (count : richer.counts) total += count;
	assert(total == 2 + 3 + 1 + 1 + 1 + 1 + 1 + 1 + 37 + 1 + 2);
}

fn void the_scale_counts_with_and_without_the_bronze_scale() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless"`);
	defer checklist.free();
	checklist.tracker_levels[entry("scale")] = 1;
	// without Swimming Requires Bronze Scale the first level is the Silver Scale
	logic::Options options = logic::default_options();
	logic::State silver = checklist.tracker_state(tmem, &options);
	assert(logic::swim(&silver) && logic::scale(&silver) && !logic::golden_scale(&silver));
	// with it, the first level is the Bronze Scale: Link swims, but can't dive yet
	options.swimming_requires_bronze_scale = true;
	logic::State bronze = checklist.tracker_state(tmem, &options);
	assert(logic::swim(&bronze) && !logic::scale(&bronze));
	checklist.tracker_levels[entry("scale")] = 0;
	logic::State none = checklist.tracker_state(tmem, &options);
	assert(!logic::swim(&none));
}

fn void rutos_letter_counts_as_the_letter_once_its_check_is_done() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless"`);
	defer checklist.free();
	logic::Options options = logic::default_options();
	checklist.tracker_levels[entry("bottles")] = 2;
	logic::State two_bottles = checklist.tracker_state(tmem, &options);
	assert(two_bottles.count(logic::Item.BOTTLE.id()) == 2 && !two_bottles.has(BOTTLE_LETTER));
	// marking the letter's check done steps the bottles up to 3 and makes one of them the letter
	(void)checklist.toggle_check_and_track_item(check_named(&checklist, "ZD King Zora Thawed"));
	assert(checklist.tracker_levels[entry("bottles")] == 3);
	logic::State with_letter = checklist.tracker_state(tmem, &options);
	assert(with_letter.count(logic::Item.BOTTLE.id()) == 2 && with_letter.has(BOTTLE_LETTER));
}

fn void key_rings_and_boss_keys_become_their_dungeons_items() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless", "boss_keys": "anywhere", "small_keys": "anywhere"`);
	defer checklist.free();
	logic::Options options = logic::default_options();
	checklist.tracker_levels[entry("small_keys_ForestTemple")] = 1;
	checklist.tracker_levels[entry("boss_key_ForestTemple")] = 1;
	// the Fire Temple's small keys are no ring in this seed: the logic doesn't count them
	checklist.tracker_levels[entry("small_keys_FireTemple")] = 1;
	logic::State state = checklist.tracker_state(tmem, &options);
	assert(state.has(KEY_RING_FOREST_TEMPLE) && state.has(BOSS_KEY_FOREST_TEMPLE));
	assert(!state.has(KEY_RING_FIRE_TEMPLE));
}

fn void every_tracker_logic_item_names_a_tracker_button() @test
{
	foreach (logic_item : seedchecklist::TRACKER_LOGIC_ITEMS) assert(@ok(seedchecklist::tracker_entry_index(logic_item.entry_id)), "%s", logic_item.entry_id);
}

// ------------------------------------------------------------------------------------- the seed's logic options

fn void the_seeds_logic_options_come_from_its_spoiler_log() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless", "open_forest": "open", "open_zora": "open",
  "rainbow_bridge": "tokens", "bridge_tokens": 30, "starting_age": "adult", "boss_keys": "any_dungeon",
  "small_keys": "anywhere", "hardcore_climbing_requires_ladder": true, "starting_inventory": ["Bow"]`);
	defer checklist.free();
	assert(checklist.seed_key == "0.9.0|REACH|abc");
	SeedLogic seed = checklist.seed_logic();
	assert(seed.filter == FILTERED);
	logic::Options options = seed.options;
	assert(options.open_forest == OPEN && options.open_zora);
	assert(options.rainbow_bridge == TOKENS && options.bridge_tokens == 30);
	assert(options.start_adult);
	assert(options.climbing_requires_ladder);
	// Boss Keys: Any Dungeon: every temple's boss key is an item of its own
	assert(options.boss_key_item[0] && options.boss_key_item[4] && !options.boss_key_item[5]);
	// key rings: the dungeons whose ring the seed holds (the Forest Temple's here), not the Fire Temple's loose keys
	assert(options.key_ring[0] && !options.key_ring[1]);
}

fn void a_random_starting_age_is_drawn_again_from_the_seeds_key() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless", "starting_age": "random"`);
	defer checklist.free();
	List{String} warnings;
	warnings.init(tmem);
	Settings seed_settings = usersettings::apply_overrides(tmem, settings::defaults(), checklist.seed_settings, &warnings, "");
	assert(checklist.seed_logic().options.start_adult == fill::starts_as_adult(&seed_settings, "0.9.0|REACH|abc"));
}

fn void a_seed_without_logic_or_settings_shows_every_check() @test => @pool()
{
	SeedChecklist no_logic = checklist_with(`"logic_rules": "none"`);
	defer no_logic.free();
	assert(no_logic.seed_logic().filter == NO_LOGIC);
	SeedChecklist older = seedchecklist::from_spoiler_text(mem, `{"seed": "OLD", "locations": {"KF Kokiri Sword Chest": "Kokiri Sword"}}`, "", null)!!;
	defer older.free();
	assert(older.seed_logic().filter == NO_SEED_SETTINGS);
	assert(older.seed_key == "");

	CheckRules rules;
	rules.init(tmem);
	rules.set("KF Kokiri Sword Chest", logic::plain_rule(NEVER));
	bool[1] shown;
	assert(older.mark_shown_checks(&rules, &shown) == NO_SEED_SETTINGS);
	assert(shown[0]);
	// no scan (no rules) says so too
	assert(older.mark_shown_checks(null, &shown) == NO_SCAN);
	CheckRules no_rules;
	no_rules.init(tmem);
	assert(no_logic.reachable_filter(&no_rules) == NO_SCAN);
}

// ------------------------------------------------------------------------------------- which checks show

fn void known_rules_decide_which_checks_show() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless"`);
	defer checklist.free();
	CheckRules rules;
	rules.init(tmem);
	// the Kokiri Sword chest: free once Kokiri Forest is reached, which a child start always is
	rules.set("KF Kokiri Sword Chest", logic::overworld_rule({ .region = KOKIRI_FOREST, .child = true, .kf_free = true }));
	// a Forest Temple chest: the whole temple
	rules.set("Forest Temple First Room Chest", logic::dungeon_location_rule(FOREST_DONE, NONE));
	// adult Link only
	rules.set("KF Midos Top Left Chest", logic::plain_rule(ADULT_ONLY));
	rules.set("Fire Temple Chest 2", logic::plain_rule(NEVER));
	// "ZD King Zora Thawed" and "Forest Temple Boss Key Chest" have no rule: always shown
	bool[] shown = alloc::new_array(tmem, bool, (sz)checklist.checks.len);
	assert(checklist.mark_shown_checks(&rules, shown) == FILTERED);
	assert(shown[check_named(&checklist, "KF Kokiri Sword Chest")]);
	assert(!shown[check_named(&checklist, "Forest Temple First Room Chest")]);
	assert(!shown[check_named(&checklist, "KF Midos Top Left Chest")]);
	assert(!shown[check_named(&checklist, "Fire Temple Chest 2")]);
	assert(shown[check_named(&checklist, "ZD King Zora Thawed")]);
	assert(shown[check_named(&checklist, "Forest Temple Boss Key Chest")]);

	// a check marked done always shows, whatever the logic says
	checklist.toggle_check(check_named(&checklist, "Fire Temple Chest 2"));
	checklist.mark_shown_checks(&rules, shown);
	assert(shown[check_named(&checklist, "Fire Temple Chest 2")]);
}

fn void the_door_of_time_opens_adult_checks_once_the_tracker_has_what_it_needs() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless", "open_forest": "open", "open_door": "open"`);
	defer checklist.free();
	CheckRules rules;
	rules.init(tmem);
	rules.set("KF Midos Top Left Chest", logic::plain_rule(ADULT_ONLY));
	usz adult_check = check_named(&checklist, "KF Midos Top Left Chest");
	bool[] shown = alloc::new_array(tmem, bool, (sz)checklist.checks.len);
	// Open Forest and an open Door of Time: adult Link with nothing on the tracker
	checklist.mark_shown_checks(&rules, shown);
	assert(shown[adult_check]);

	SeedChecklist closed = checklist_with(`"logic_rules": "glitchless", "open_forest": "open", "open_door": "closed"`);
	defer closed.free();
	closed.mark_shown_checks(&rules, shown);
	assert(!shown[adult_check]);
	// the closed door: the three stones and their dungeons, Zelda, an ocarina and the Song of Time
	foreach (id : (String[]){ "kokiri_sword", "slingshot", "bomb_bag", "boomerang", "zeldas_lullaby", "ocarina",
		"song_of_time", "kokiri_emerald", "goron_ruby", "zora_sapphire", "weird_egg", "zeldas_letter", "strength" })
	{
		closed.tracker_levels[entry(id)] = 1;
	}
	closed.tracker_levels[entry("bottles")] = 1;
	closed.mark_shown_checks(&rules, shown);
	assert(!shown[adult_check]);
	// Jabu-Jabu's Belly needs King Zora moved: Ruto's Letter delivered (its check done counts it)
	closed.toggle_check(check_named(&closed, "ZD King Zora Thawed"));
	closed.mark_shown_checks(&rules, shown);
	assert(shown[adult_check]);
}

// ------------------------------------------------------------------------------------- checklist.toml

fn void reachable_only_is_kept_in_checklist_toml() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless"`);
	defer checklist.free();
	DString off_text = checklist.progress_text(tmem);
	// off: the file stays as it was before Reachable only
	assert(!off_text.str_view().contains("reachable_only"));
	checklist.reachable_only = true;
	DString on_text = checklist.progress_text(tmem);
	assert(on_text.str_view().contains("reachable_only = true"));

	SeedChecklist reread = checklist_with(`"logic_rules": "glitchless"`);
	defer reread.free();
	reread.apply_saved_progress(tmem, on_text.str_view())!!;
	assert(reread.reachable_only);
	reread.apply_saved_progress(tmem, off_text.str_view())!!;
	assert(!reread.reachable_only);
}

// ------------------------------------------------------------------------------------- rule texts

fn void every_rule_kind_comes_back_from_its_text() @test => @pool()
{
	LocationRule[*] rules = {
		logic::special_rule(SONG_SARIA),
		logic::dungeon_location_rule(FOREST_DONE, HOOKSHOT),
		logic::dungeon_location_rule(DEKU_DONE, BOOMERANG),
		logic::dungeon_grass_rule(WATER_DONE),
		logic::overworld_rule({ .region = KOKIRI_FOREST, .child = true, .kf_free = true }),
		logic::overworld_rule({ .region = LOST_WOOD, .child = true, .adult = true, .needs_grass_cutter = true }),
		logic::overworld_rule({ .region = GERUDO_VALLEY, .adult = true, .in_storms_grotto = true, .needs_lens = true }),
		logic::overworld_rule({ .region = HOUNTED_WASTELAND, .child = true, .adult = true, .is_gs = true, .bean_gs = true }),
		logic::fountain_fairy_rule(DESERT_COLOSSUS, false, true),
		logic::plain_rule(ZORA_DOMAIN_POOL),
		logic::plain_rule(DEKU_SLINGSHOT_CHEST),
		logic::plain_rule(ADULT_ONLY),
		logic::plain_rule(GV_SILVER_BOULDER_CHEST),
		logic::plain_rule(NEVER),
	};
	foreach (rule : rules)
	{
		String text = rule.to_text(tmem);
		LocationRule back = logic::rule_from_text(text)!!;
		assert(back.to_text(tmem) == text, "%s", text);
		assert(back.kind == rule.kind);
	}
	assert(logic::special_rule(SONG_SARIA).to_text(tmem) == "special:song_saria");
	assert(logic::dungeon_location_rule(FOREST_DONE, HOOKSHOT).to_text(tmem) == "dungeon:forest_done:hookshot");
	assert(logic::overworld_rule({ .region = KOKIRI_FOREST, .child = true, .kf_free = true }).to_text(tmem) == "overworld:KokiriForest:cf");
	assert(logic::plain_rule(NEVER).to_text(tmem) == "never");
	// a grass bush (Grass Patch Shuffle) marks its cutter: a fourth dungeon part, an overworld flag
	assert(logic::dungeon_grass_rule(WATER_DONE).to_text(tmem).ends_with(":x"));
	assert(logic::overworld_rule({ .region = LOST_WOOD, .child = true, .needs_grass_cutter = true }).to_text(tmem).ends_with("x"));
	assert(logic::rule_from_text("dungeon:water_done:none:x")!!.dungeon.needs_grass_cutter);
	LocationRule storms = logic::rule_from_text("overworld:GerudoValley:las")!!;
	assert(storms.overworld.region == GERUDO_VALLEY && storms.overworld.adult && storms.overworld.in_storms_grotto
		&& storms.overworld.needs_lens && !storms.overworld.child);
}

fn void an_unknown_rule_text_is_refused() @test
{
	foreach (text : (String[]){ "", "special", "special:no_such_rule", "dungeon:forest_done", "overworld:Nowhere:c",
		"never:x", "flying", "dungeon:forest_done:none:extra:more" })
	{
		assert(!@ok(logic::rule_from_text(text)), "%s", text);
	}
}

// ------------------------------------------------------------------------------------- shop and scrub prices

<* spoiler.txt's rows as generator.write_spoiler pads them: four spaces, the location padded to 55, a space, the item. *>
fn String spoiler_row(String location, String item) @local
{
	DString row;
	row.init(tmem);
	row.append("    ");
	row.append(location);
	for (usz n = location.len; n < 55; n++) row.append_char(' ');
	row.append_char(' ');
	row.append(item);
	row.append_char('\n');
	return row.str_view();
}

fn void prices_are_read_from_spoiler_txts_locations() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless"`);
	defer checklist.free();
	String long_name = "Forest Temple Boss Key Chest";
	String text = string::tformat("Playthrough:\n  Sphere 1\n%s\nLocations:\n  Kokiri Forest\n%s%s%s  Zora's Domain\n%s",
		// the playthrough has no prices; a priced row there would be someone else's text: only Locations is read
		spoiler_row("KF Kokiri Sword Chest", "Kokiri Sword  [999 rupees]"),
		spoiler_row("KF Kokiri Sword Chest", "Kokiri Sword  [250 rupees]"),
		spoiler_row("KF Midos Top Left Chest", "(normal shop goods)"),
		// a name past the padding is followed by one space
		string::tformat("    %s%s Boss Key (Forest Temple)  [600 rupees]\n", long_name, "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"),
		spoiler_row("ZD King Zora Thawed", "Ruto's Letter  [lots of rupees]"));
	checklist.apply_spoiler_prices(text);
	assert(checklist.checks[check_named(&checklist, "KF Kokiri Sword Chest")].price == 250);
	assert(checklist.checks[check_named(&checklist, "KF Midos Top Left Chest")].price == 0);
	// "Forest Temple Boss Key Chestxxx..." is no check of this seed
	assert(checklist.checks[check_named(&checklist, long_name)].price == 0);
	assert(checklist.checks[check_named(&checklist, "ZD King Zora Thawed")].price == 0);
	checklist.apply_spoiler_prices(string::tformat("Locations:\n    %s Boss Key (Forest Temple)  [600 rupees]\n", long_name));
	assert(checklist.checks[check_named(&checklist, long_name)].price == 600);
}

fn void a_price_above_a_wallet_waits_for_the_next_wallet() @test => @pool()
{
	SeedChecklist checklist = checklist_with(`"logic_rules": "glitchless"`);
	defer checklist.free();
	CheckRules rules;
	rules.init(tmem);
	rules.set("KF Kokiri Sword Chest", logic::overworld_rule({ .region = KOKIRI_FOREST, .child = true, .kf_free = true }));
	usz shelf = check_named(&checklist, "KF Kokiri Sword Chest");
	bool[] shown = alloc::new_array(tmem, bool, (sz)checklist.checks.len);
	// 200 fits the Child's Wallet
	checklist.checks[shelf].price = 200;
	checklist.mark_shown_checks(&rules, shown);
	assert(shown[shelf]);
	// 250 needs the Adult's Wallet (level 2), 600 the Giant's (level 3)
	checklist.checks[shelf].price = 250;
	checklist.mark_shown_checks(&rules, shown);
	assert(!shown[shelf]);
	checklist.tracker_levels[entry("wallet")] = 2;
	checklist.mark_shown_checks(&rules, shown);
	assert(shown[shelf]);
	checklist.checks[shelf].price = 600;
	checklist.mark_shown_checks(&rules, shown);
	assert(!shown[shelf]);
	checklist.tracker_levels[entry("wallet")] = 3;
	checklist.mark_shown_checks(&rules, shown);
	assert(shown[shelf]);
}
