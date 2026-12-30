// Reachable only (the Checklist tab's and the in-game overlay's switch): the check list shows only the checks the items
// on the tracker reach, by the seed's own logic (logic/logic.c3), the one the generator placed the items with.
//
// Shop shelves and Business Scrubs also need a wallet that holds their price (read from spoiler.txt), as the
// generator asked when it placed their items.
//
// Three things are needed:
//   - each check's logic rule (`CheckRules`): fill.location_rule_for needs the scanned game, so the window's scan
//     works them out and writes them into checklist_locations.tsv for the overlay (logic/rule_text.c3);
//   - the seed's logic options (`seed_logic`): from spoiler.json's settings, as the generator made them (its Starting
//     Age: Random from the seed's random key, key rings from the key ring items the seed holds);
//   - the items owned (`tracker_state`): each tracker button's level as the logic's items.
//
// The logic is cautious (logic.c3): a check inside a dungeon counts only once the whole dungeon can be finished, so
// dungeon checks show late. Checks marked done always show, and so does a check whose rule isn't known (no scan yet,
// or a newer window wrote a rule this version can't read). Seeds made with Logic: None show every check.
module goggles::core::seedchecklist;
import goggles::logic::logic;
import goggles::settings::settings, goggles::settings::table, goggles::settings::usersettings;
import goggles::generator::fill;
import goggles::formats::toml;
import std::collections::list, std::collections::map;

<* The line that starts spoiler.txt's list of every location and its item (generator.write_spoiler). *>
const String SPOILER_TEXT_LOCATIONS_HEADING @local = "Locations:";
<* How a price ends an item's text there: "Hookshot  [150 rupees]". *>
const String SPOILER_TEXT_PRICE_END @local = " rupees]";
<* A shop shelf holding junk there: the shelf keeps its normal goods (generator.write_spoiler). *>
const String SPOILER_TEXT_NORMAL_SHOP_GOODS @local = "(normal shop goods)";

<*
 Reads each check's price from spoiler.txt's Locations list, where a shop shelf or a Business Scrub holding a
 shuffled item ends its row with "[N rupees]". A row is "    <location> <item>", the location padded with spaces:
 the check is the one whose name starts the row and is followed by a space (the longest one, should two names start
 alike). Rows that match no check, or prices that aren't numbers, are left out. Why spoiler.txt: spoiler.json has no
 prices, and every seed has spoiler.txt. Also marks the shop shelves whose row says "(normal shop goods)"
 (Check.normal_shop_goods).
*>
fn void SeedChecklist.apply_spoiler_prices(&self, String spoiler_text)
{
	sz? locations_at = spoiler_text.index_of(SPOILER_TEXT_LOCATIONS_HEADING);
	if (catch locations_at) return;
	foreach (raw_line : spoiler_text[locations_at..].tsplit("\n"))
	{
		String row = raw_line.trim_right("\r").trim_left(" ");
		if (row.ends_with(SPOILER_TEXT_NORMAL_SHOP_GOODS))
		{
			// a shelf holding junk keeps its normal goods: the junk is never on sale there
			Check* shelf = self.check_starting_row(row);
			if (shelf) shelf.normal_shop_goods = true;
			continue;
		}
		if (!row.ends_with(SPOILER_TEXT_PRICE_END)) continue;
		sz? open_at = row.rindex_of_char('[');
		if (catch open_at) continue;
		usz digits_start = (usz)open_at + 1;
		usz digits_end = row.len - SPOILER_TEXT_PRICE_END.len;
		if (digits_end <= digits_start) continue;
		long? price = row[digits_start:digits_end - digits_start].to_long();
		if (catch price) continue;
		Check* priced = self.check_starting_row(row);
		if (priced) priced.price = price;
	}
}

<* The check whose name starts spoiler.txt row `row`, followed by a space (the longest such name), or null. *>
fn Check* SeedChecklist.check_starting_row(&self, String row) @local
{
	usz best_match_length = 0;
	Check* found = null;
	foreach (&check : self.checks)
	{
		String name = check.location_name;
		if (name.len <= best_match_length || name.len >= row.len) continue;
		if (row.starts_with(name) && row[name.len] == ' ')
		{
			best_match_length = name.len;
			found = check;
		}
	}
	return found;
}

<* Can Link pay `price` rupees with the wallets the tracker shows? The generator's wallet sizes (fill.needs_wallet_for). *>
fn bool can_pay(logic::State* state, long price) @local
{
	if (price > fill::ADULT_WALLET) return logic::giant_wallet(state);
	if (price > fill::CHILD_WALLET) return logic::adult_wallet(state);
	return true;
}

<* Check name -> its logic rule, from the scanned game (the window's scan, or checklist_locations.tsv). *>
alias CheckRules = HashMap{String, LocationRule};

<* What the seed's logic needs to be asked. *>
struct SeedLogic
{
	<* why the list can't be filtered (FILTERED when it can) *>
	ReachableFilter filter;
	logic::Options options;
}

<* What Reachable only does for a seed. *>
enum ReachableFilter : char
{
	<* the list shows the checks the tracker's items reach *>
	FILTERED,
	<* the seed was made with Logic: None: every check counts as reachable *>
	NO_LOGIC,
	<* spoiler.json has no settings (a seed from before they were written there): every check shows *>
	NO_SEED_SETTINGS,
	<* no game scan yet (or one from an older version), so no check's rule is known: every check shows *>
	NO_SCAN,
}

<*
 A tracker button and the logic item it stands for. ONE_PER_LEVEL: one copy per level (a progressive line's copies:
 the logic counts tiers by copies, logic.tiers_owned). ONE_PER_LEVEL_AFTER_FIRST: the wallet, whose first level is
 the Child's Wallet Link starts with.
*>
enum TrackerLogicCount : char
{
	ONE_PER_LEVEL,
	ONE_PER_LEVEL_AFTER_FIRST,
}

struct TrackerLogicItem
{
	String entry_id;
	logic::Item item;
	TrackerLogicCount count;
}

<*
 The tracker buttons the logic reads (the rest: shields but the Mirror Shield, masks, adult trade items, magic and so
 on, the logic never asks for). Bottles and dungeon keys are worked out in `tracker_state` itself. The Scale: its
 levels are the scale line's copies with or without the Bronze Scale (logic.swim and logic.scale count them so).
*>
const TrackerLogicItem[*] TRACKER_LOGIC_ITEMS = {
	{ "ocarina", PROGRESSIVE_OCARINA, ONE_PER_LEVEL },
	{ "kokiri_sword", SWORD_KOKIRI, ONE_PER_LEVEL },
	{ "mirror_shield", SHIELD_MIRROR, ONE_PER_LEVEL },
	{ "slingshot", RANGE_SLING_SHOT, ONE_PER_LEVEL },
	{ "bow", RANGE_BOW, ONE_PER_LEVEL },
	{ "fire_arrow", ARROW_FIRE, ONE_PER_LEVEL },
	{ "light_arrow", ARROW_LIGHT, ONE_PER_LEVEL },
	{ "bomb_bag", PROGRESSIVE_BOMB_BAG, ONE_PER_LEVEL },
	{ "boomerang", BOOMERANG, ONE_PER_LEVEL },
	{ "hookshot", PROGRESSIVE_HOOKSHOT, ONE_PER_LEVEL },
	{ "megaton_hammer", HAMMER, ONE_PER_LEVEL },
	{ "lens_of_truth", GLASS_TRUTH, ONE_PER_LEVEL },
	{ "iron_boots", HEAVY_BOOT, ONE_PER_LEVEL },
	{ "hover_boots", HOVER_BOOT, ONE_PER_LEVEL },
	{ "strength", PROGRESSIVE_STRENGTH, ONE_PER_LEVEL },
	{ "scale", PROGRESSIVE_SCALE, ONE_PER_LEVEL },
	{ "ladder", LADDER, ONE_PER_LEVEL },
	{ "wallet", PROGRESSIVE_WALLET, ONE_PER_LEVEL_AFTER_FIRST },
	{ "dins_fire", DIN_FIRE, ONE_PER_LEVEL },
	{ "gerudo_pass", TOKEN_GERUDO, ONE_PER_LEVEL },
	{ "skulltula_tokens", TOKEN_GOLD, ONE_PER_LEVEL },
	{ "weird_egg", WEIRD_EGG, ONE_PER_LEVEL },
	{ "zeldas_letter", ZELDA_LETTER, ONE_PER_LEVEL },
	{ "zeldas_lullaby", MELODY_ZELDA_LULLABY, ONE_PER_LEVEL },
	{ "eponas_song", MELODY_EPONA_SONG, ONE_PER_LEVEL },
	{ "sarias_song", MELODY_SARIA_SONG, ONE_PER_LEVEL },
	{ "suns_song", MELODY_SUN_SONG, ONE_PER_LEVEL },
	{ "song_of_time", MELODY_TIME_SONG, ONE_PER_LEVEL },
	{ "song_of_storms", MELODY_STORM_SONG, ONE_PER_LEVEL },
	{ "minuet_of_forest", MELODY_FOREST_MINUET, ONE_PER_LEVEL },
	{ "bolero_of_fire", MELODY_FIRE_BOLERO, ONE_PER_LEVEL },
	{ "serenade_of_water", MELODY_WATER_SERENADE, ONE_PER_LEVEL },
	{ "requiem_of_spirit", MELODY_SPIRIT_REQUIEM, ONE_PER_LEVEL },
	{ "nocturne_of_shadow", MELODY_SHADOW_NOCTURNE, ONE_PER_LEVEL },
	{ "prelude_of_light", MELODY_LIGHT_PRELUDE, ONE_PER_LEVEL },
	{ "kokiri_emerald", STONE_FOREST, ONE_PER_LEVEL },
	{ "goron_ruby", STONE_FIRE, ONE_PER_LEVEL },
	{ "zora_sapphire", STONE_WATER, ONE_PER_LEVEL },
	{ "forest_medallion", MEDAL_FOREST, ONE_PER_LEVEL },
	{ "fire_medallion", MEDAL_FIRE, ONE_PER_LEVEL },
	{ "water_medallion", MEDAL_WATER, ONE_PER_LEVEL },
	{ "shadow_medallion", MEDAL_SHADOW, ONE_PER_LEVEL },
	{ "spirit_medallion", MEDAL_SPIRIT, ONE_PER_LEVEL },
	{ "light_medallion", MEDAL_LIGHT, ONE_PER_LEVEL },
};

<* The spoiler log's name of Ruto's Letter (a bottle on the tracker; an item of its own to the logic). *>
const String RUTOS_LETTER_NAME @local = "Ruto's Letter";

<*
 Marks the checks whose items a new save of this seed already owns (`Check.owned_at_start`), as the generator hands
 them over (fill.Plan's start_locs): with Skip Child Zelda, Zelda's Letter, Malon's egg and Impa's song
 (fill::START_LOCATIONS); with an adult start, Rauru's (fill::RAURU_LOCATION; Starting Age Random drawn from the seed's
 random key). Nothing for a spoiler.json without settings.
*>
fn void SeedChecklist.find_checks_owned_at_start(&self) => @pool()
{
	if (self.seed_settings.len == 0) return;
	List{String} warnings;
	warnings.init(tmem);
	Settings seed_settings = usersettings::apply_overrides(tmem, settings::defaults(), self.seed_settings, &warnings, "");
	bool skips_child_zelda = seed_settings.flag(SKIP_CHILD_ZELDA);
	bool starts_adult = self.seed_key.len > 0
		? fill::starts_as_adult(&seed_settings, self.seed_key)
		: seed_settings.is(STARTING_AGE, "adult");
	const String EVENT_PREFIX = "event:";
	foreach (&check : self.checks)
	{
		if (skips_child_zelda)
		{
			foreach (location_id : fill::START_LOCATIONS)
			{
				String name = location_id.starts_with(EVENT_PREFIX) ? location_id[EVENT_PREFIX.len..] : location_id;
				if (name == check.location_name) check.owned_at_start = true;
			}
		}
		if (starts_adult && check.location_name == fill::RAURU_LOCATION) check.owned_at_start = true;
	}
}

<*
 The seed's logic options, as the generator had them (generator.c3, fill.Plan): its settings, its Starting Age (Random
 drawn from the seed's random key), Boss Keys as items of their own, and the dungeons whose small keys are a key ring
 (the seed holds that ring: the tracker knows, `tracker_is_key_ring`). Logic: None, or no settings in spoiler.json:
 `filter` says the list can't be filtered.
*>
fn SeedLogic SeedChecklist.seed_logic(&self) => @pool()
{
	if (self.seed_settings.len == 0) return { .filter = NO_SEED_SETTINGS };
	List{String} warnings;
	warnings.init(tmem);
	Settings seed_settings = usersettings::apply_overrides(tmem, settings::defaults(), self.seed_settings, &warnings, "");
	if (seed_settings.is(LOGIC_RULES, "none")) return { .filter = NO_LOGIC };
	logic::Options options = logic::options_from_settings(&seed_settings);
	// why the plain setting without a random key: a spoiler log without one can't have a Random age to draw again
	options.start_adult = self.seed_key.len > 0
		? fill::starts_as_adult(&seed_settings, self.seed_key)
		: seed_settings.is(STARTING_AGE, "adult");
	// the dungeon needs of the logic version the seed was made with (a log without a random key: this release's)
	if (self.seed_key.len > 0) options.dungeon_needs_0_9_2 = fill::logic_version_at_least(self.seed_key, 0, 9, 2);
	if (fill::boss_key_item_mode(&seed_settings))
	{
		foreach (usz index, dungeon : logic::KEY_DUNGEONS) options.boss_key_item[index] = dungeon.has_boss_key;
	}
	foreach (usz index, dungeon : logic::KEY_DUNGEONS)
	{
		if (try entry_index = dungeon_tracker_entry_index("small_keys_", dungeon.folder))
		{
			options.key_ring[index] = self.tracker_is_key_ring[entry_index];
		}
	}
	return { .filter = FILTERED, .options = options };
}

<*
 The logic's items for what the tracker shows (its levels), for `options` (kept by pointer: it must outlive the
 state). Free with `deinit(allocator)`.
*>
fn logic::State SeedChecklist.tracker_state(&self, Allocator allocator, logic::Options* options)
{
	logic::State state = logic::new_state(allocator, logic::ITEM_COUNT, options);
	foreach (logic_item : TRACKER_LOGIC_ITEMS)
	{
		usz? entry_index = tracker_entry_index(logic_item.entry_id);
		// why this can't fail: the test `every_tracker_logic_item_names_a_tracker_button` checks every id
		if (catch entry_index) continue;
		usz level = self.tracker_levels[entry_index];
		usz copies = level;
		if (logic_item.count == ONE_PER_LEVEL_AFTER_FIRST) copies = level > 0 ? level - 1 : 0;
		for (usz copy = 0; copy < copies; copy++) state.add_keeping_cache(logic_item.item.id());
	}

	// Bottles: Ruto's Letter is one of them on the tracker; to the logic it is an item of its own, which becomes a
	// bottle once delivered (logic.bottle). It counts as the letter once the check that holds it is marked done.
	usz bottle_count = self.tracker_levels[tracker_entry_index("bottles")!!];
	bool has_rutos_letter = false;
	foreach (check : self.checks)
	{
		if (check.done && check.item_name == RUTOS_LETTER_NAME) has_rutos_letter = true;
	}
	if (has_rutos_letter && bottle_count > 0)
	{
		state.add_keeping_cache(logic::Item.BOTTLE_LETTER.id());
		bottle_count--;
	}
	for (usz copy = 0; copy < bottle_count; copy++) state.add_keeping_cache(logic::Item.BOTTLE.id());

	// Dungeon keys: the logic reads only key rings and boss keys that are items of their own (logic.dungeon_keys)
	foreach (dungeon : logic::KEY_DUNGEONS)
	{
		if (try keys_entry = dungeon_tracker_entry_index("small_keys_", dungeon.folder))
		{
			if (self.tracker_is_key_ring[keys_entry] && self.tracker_levels[keys_entry] > 0) state.add_keeping_cache(dungeon.ring.id());
		}
		if (!dungeon.has_boss_key) continue;
		if (try boss_key_entry = dungeon_tracker_entry_index("boss_key_", dungeon.folder))
		{
			if (self.tracker_levels[boss_key_entry] > 0) state.add_keeping_cache(dungeon.boss_key.id());
		}
	}
	state.clear_cache();
	return state;
}

<*
 Which checks Reachable only shows (`shown[i]` for `checks[i]`; `shown.len` is the check count): the ones marked done,
 the ones whose rule isn't known, and the ones the tracker's items reach. `rules` null: no scan yet. Returns what the
 filter did (anything but FILTERED: every check is shown).
*>
fn ReachableFilter SeedChecklist.mark_shown_checks(&self, CheckRules* rules, bool[] shown) => @pool()
{
	foreach (&check_shown : shown) *check_shown = true;
	ReachableFilter filter = self.reachable_filter(rules);
	if (filter != FILTERED) return filter;
	SeedLogic seed = self.seed_logic();
	logic::State state = self.tracker_state(tmem, &seed.options);
	foreach (usz check_index, check : self.checks)
	{
		if (check_index >= shown.len) break;
		if (check.done) continue;
		LocationRule? rule = rules.get(check.location_name);
		if (catch rule) continue;
		// a price above a wallet needs the next wallet, as the generator placed it (fill.Plan.reachable)
		shown[check_index] = logic::check(&state, rule) && can_pay(&state, check.price);
	}
	return FILTERED;
}

<* What Reachable only can do for this seed now (`rules` null: no scan yet), without working out which checks. *>
fn ReachableFilter SeedChecklist.reachable_filter(&self, CheckRules* rules)
{
	// no rules at all: checklist_locations.tsv from a version before Reachable only (the window scans again)
	if (!rules || rules.len() == 0) return NO_SCAN;
	return self.seed_logic().filter;
}

<* What the seed line says while Reachable only is on but can't filter ("" when it filters). *>
fn String ReachableFilter.note(self)
{
	switch (self)
	{
		case FILTERED: return "";
		case NO_LOGIC: return "Reachable only: this seed has no logic, so every check shows";
		case NO_SEED_SETTINGS: return "Reachable only: this seed's spoiler log has no settings (make it again to use it)";
		case NO_SCAN: return "Reachable only: needs a game scan (Scan Game)";
	}
}
