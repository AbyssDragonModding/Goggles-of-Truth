// The logic's rules (src/logic/logic.c3) as data, for the Archipelago world (docs/ARCHIPELAGO.md, step 2).
//
// Archipelago places every item of a multiworld itself, in Python (the apworld), so the apworld needs our rules in a
// form it can evaluate. logic.c3 writes them as C3 code over a State; this module writes the same rules once more as
// expression trees (Rule), which the exporter (archipelago/world_data.c3) writes as JSON and the apworld evaluates.
//
// The trees mirror logic.c3 function by function, with the same names. They read:
//   - items, as counts: HAS (one item, at least `count` copies), SUM_AT_LEAST (the copies of several items together:
//     an upgrade line's tiers), OWNED_AT_LEAST (how many of several items are owned at all: the medallions);
//   - the seed's options (logic::Options): OPTION (a bool option, or one key_ring / boss_key_item entry), OPTION_IS
//     (an enum option has a value), and a threshold read from an option (`count_option`: bridge_medallions,
//     bridge_tokens). NOT and SELECT only ever test options, so every tree is monotone in the items, as Archipelago's
//     fill expects;
//   - other named rules (REF): the derived predicates ("derived.adult"), the regions by age ("region.HyruleField.child")
//     and their extra requirements, the curated rules ("special.song_saria") and the fairy fountains.
//
// Why a mirror and not the rules themselves: logic.c3 is the fill's hot path and every seed's placements depend on it;
// changing how it is written risks both. The mirror is checked against it instead: test/archipelago/rules_test.c3
// evaluates every named rule and every kind of location rule both ways on many random item sets and options, so a
// rule changed in logic.c3 and not here fails the tests.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature (the window's Debug and Release builds), as everything Archipelago.
module goggles::archipelago::rules @feat(GOGGLES_ARCHIPELAGO);
import goggles::logic::logic;
import std::collections::list;

// ------------------------------------------------------------------------------------------------- the trees

enum RuleOp : char
{
	<* `value` *>
	CONSTANT,
	<* every one of `parts` *>
	ALL,
	<* any one of `parts` *>
	ANY,
	<* not parts[0] (an option test only) *>
	NOT,
	<* parts[0] (an option test only) ? parts[1] : parts[2] *>
	SELECT,
	<* items[0]: at least `count` copies, or at least option `option`'s number of copies (`count_from_option`) *>
	HAS,
	<* the copies of every one of `items` together: at least `count` *>
	SUM_AT_LEAST,
	<* how many of `items` are owned (one copy or more): at least `count`, or option `option`'s number *>
	OWNED_AT_LEAST,
	<* bool option `option` (KEY_RING / BOSS_KEY_ITEM: its entry `option_index`) *>
	OPTION,
	<* enum option `option` has the value of ordinal `option_value` *>
	OPTION_IS,
	<* the named rule `reference` (its index in the RuleSet: `reference_index`) *>
	REFERENCE,
}

<* The options a rule may read: logic::Options's fields, by the same names (OPTION_NAMES). *>
enum LogicOption : char
{
	BAG_BOMBS_NO_BRACELET,
	OPEN_FOREST,
	OPEN_ZORA,
	OPEN_DOOR,
	SARIA_SONG_OCARINA,
	DODONGO_BAG_BOMBS,
	SHUFFLE_OCARINAS,
	OPEN_DMT,
	SKIP_CHILD_ZELDA,
	SKIP_GANON_TRIALS,
	RAINBOW_BRIDGE,
	MAP_ITEMS,
	BRIDGE_MEDALLIONS,
	BRIDGE_TOKENS,
	SKIP_EPONA_RACE,
	SKIP_MASK_QUEST,
	START_ADULT,
	CHILD_ONLY,
	KEY_RING,
	BOSS_KEY_ITEM,
	SWIMMING_REQUIRES_BRONZE_SCALE,
	CLIMBING_REQUIRES_LADDER,
}

const String[22] OPTION_NAMES = {
	"bag_bombs_no_bracelet", "open_forest", "open_zora", "open_door", "saria_song_ocarina", "dodongo_bag_bombs",
	"shuffle_ocarinas", "open_dmt", "skip_child_zelda", "skip_ganon_trials", "rainbow_bridge", "map_items",
	"bridge_medallions", "bridge_tokens", "skip_epona_race", "skip_mask_quest", "start_adult", "child_only", "key_ring",
	"boss_key_item", "swimming_requires_bronze_scale", "climbing_requires_ladder",
};

fn String LogicOption.name(self) => OPTION_NAMES[self.ordinal];

<* One node of a rule's tree. Which fields mean something follows `op` (RuleOp's notes). *>
struct Rule
{
	RuleOp op;
	bool value;
	Rule*[] parts;
	Item[] items;
	long count;
	bool count_from_option;
	LogicOption option;
	usz option_index;
	usz option_value;
	String reference;
	usz reference_index;
}

<* A rule with a name: what the apworld looks up ("derived.adult"). *>
struct NamedRule
{
	String name;
	Rule* rule;
}

<*
 Every named rule of the logic, and the builders that make trees in its arena. Make it with `init` (which builds every
 named rule) and free it with `free`.
*>
struct RuleSet
{
	DynamicArenaAllocator arena;
	List{NamedRule} named;
}

<* NOT_NAMED: no rule of that name. *>
excuse NOT_NAMED;

fn Allocator RuleSet.allocator(&self) @inline => &self.arena;

fn Rule* RuleSet.node(&self, Rule rule)
{
	Rule* made = alloc::new(self.allocator(), Rule);
	*made = rule;
	return made;
}

fn Rule* RuleSet.yes(&self) => self.node({ .op = CONSTANT, .value = true });
fn Rule* RuleSet.no(&self) => self.node({ .op = CONSTANT, .value = false });
fn Rule* RuleSet.all_of(&self, Rule*... parts) => self.node({ .op = ALL, .parts = alloc::clone_slice(self.allocator(), parts) });
fn Rule* RuleSet.any_of(&self, Rule*... parts) => self.node({ .op = ANY, .parts = alloc::clone_slice(self.allocator(), parts) });
fn Rule* RuleSet.not(&self, Rule* option_test) => self.node({ .op = NOT, .parts = alloc::clone_slice(self.allocator(), (Rule*[]){ option_test }) });
<* `option_test` ? `when_true` : `when_false` (`option_test` reads options only). *>
fn Rule* RuleSet.select(&self, Rule* option_test, Rule* when_true, Rule* when_false)
{
	return self.node({ .op = SELECT, .parts = alloc::clone_slice(self.allocator(), (Rule*[]){ option_test, when_true, when_false }) });
}
fn Rule* RuleSet.has(&self, Item item, long count = 1)
{
	return self.node({ .op = HAS, .items = alloc::clone_slice(self.allocator(), (Item[]){ item }), .count = count });
}
fn Rule* RuleSet.has_option_count(&self, Item item, LogicOption count_option)
{
	return self.node({ .op = HAS, .items = alloc::clone_slice(self.allocator(), (Item[]){ item }), .count_from_option = true, .option = count_option });
}
fn Rule* RuleSet.sum_at_least(&self, Item[] items, long count)
{
	return self.node({ .op = SUM_AT_LEAST, .items = alloc::clone_slice(self.allocator(), items), .count = count });
}
fn Rule* RuleSet.owned_at_least(&self, Item[] items, long count)
{
	return self.node({ .op = OWNED_AT_LEAST, .items = alloc::clone_slice(self.allocator(), items), .count = count });
}
fn Rule* RuleSet.owned_at_least_option(&self, Item[] items, LogicOption count_option)
{
	return self.node({ .op = OWNED_AT_LEAST, .items = alloc::clone_slice(self.allocator(), items), .count_from_option = true, .option = count_option });
}
fn Rule* RuleSet.option(&self, LogicOption option, usz index = 0) => self.node({ .op = OPTION, .option = option, .option_index = index });
fn Rule* RuleSet.option_is(&self, LogicOption option, usz value) => self.node({ .op = OPTION_IS, .option = option, .option_value = value });
<*
 The named rule `name`, a string of the set's arena (it may be named later: `resolve_references` finds it once all are
 named).
*>
fn Rule* RuleSet.ref(&self, String name) => self.node({ .op = REFERENCE, .reference = name });

<* Names `rule` `name` (a string of the set's arena). *>
fn void RuleSet.name_rule(&self, String name, Rule* rule)
{
	self.named.push({ .name = name, .rule = rule });
}

<* The index of the named rule `name`. *>
fn usz? RuleSet.index_of(&self, String name)
{
	foreach (usz index, entry : self.named) if (entry.name == name) return index;
	return NOT_NAMED~;
}

fn Rule* RuleSet.rule_named(&self, String name) => self.named[(sz)self.index_of(name)!!].rule;

<* Fills every REFERENCE's `reference_index`, below `rule`. *>
fn void RuleSet.resolve_references(&self, Rule* rule)
{
	if (rule.op == REFERENCE)
	{
		usz? index = self.index_of(rule.reference);
		if (catch index) abort("archipelago rules: no rule named %s", rule.reference);
		rule.reference_index = index;
		return;
	}
	foreach (part : rule.parts) self.resolve_references(part);
}

// ------------------------------------------------------------------------------------------------- the names

fn String derived_rule_name(Allocator allocator, Derived derived) => string::format(allocator, "derived.%s", derived.name());
fn String special_rule_name(Allocator allocator, Special special) => string::format(allocator, "special.%s", special.name());
fn String age_name(Age age) => age == CHILD ? "child" : "adult";
fn String region_rule_name(Allocator allocator, Region region, Age age)
	=> string::format(allocator, "region.%s.%s", region.name(), age_name(age));
fn String region_extra_rule_name(Allocator allocator, Region region, Age age)
	=> string::format(allocator, "region_extra.%s.%s", region.name(), age_name(age));
fn String fountain_rule_name(Allocator allocator, FairyFountain fountain, Age age)
	=> string::format(allocator, "fountain.%s.%s", logic::FAIRY_FOUNTAIN_NAMES[fountain.ordinal], age_name(age));

fn Rule* RuleSet.derived(&self, Derived derived) => self.ref(derived_rule_name(self.allocator(), derived));
fn Rule* RuleSet.region(&self, Region region, Age age) => self.ref(region_rule_name(self.allocator(), region, age));
fn Rule* RuleSet.region_extra_ref(&self, Region region, Age age) => self.ref(region_extra_rule_name(self.allocator(), region, age));

// ------------------------------------------------------------------------------------------------- the primitives
// (logic.c3's, in its order)

const Item[*] BOMB_BAG_TIERS @local = { PROGRESSIVE_BOMB_BAG, BOMB_BAG_SMALL, BOMB_BAG_MEDIUM, BOMB_BAG_LARGE };
const Item[*] HOOKSHOT_TIERS @local = { PROGRESSIVE_HOOKSHOT, HOOKSHOT, LONGSHOT };
const Item[*] STRENGTH_TIERS @local = { PROGRESSIVE_STRENGTH, GAUNTLET_GORON, GAUNTLET_SILVER, GAUNTLET_GOLD };
const Item[*] SCALE_TIERS @local = { PROGRESSIVE_SCALE, SCALE_SILVER, SCALE_GOLD };
const Item[*] WALLET_TIERS @local = { PROGRESSIVE_WALLET, WALLET_MEDIUM, WALLET_LARGE };
const Item[*] OCARINA_TIERS @local = { PROGRESSIVE_OCARINA, OCARINA_FAIRY, OCARINA_TIME };

fn Rule* RuleSet.bombs(&self)
{
	return self.all_of(self.sum_at_least(&BOMB_BAG_TIERS, 1), self.any_of(self.option(BAG_BOMBS_NO_BRACELET), self.str1()));
}
fn Rule* RuleSet.child_bombs(&self)
{
	return self.all_of(self.sum_at_least(&BOMB_BAG_TIERS, 1), self.any_of(self.option(BAG_BOMBS_NO_BRACELET), self.child_str1()));
}
fn Rule* RuleSet.bombs_at(&self, Age age) => age == CHILD ? self.child_bombs() : self.bombs();
fn Rule* RuleSet.hookshot(&self) => self.sum_at_least(&HOOKSHOT_TIERS, 1);
fn Rule* RuleSet.longshot(&self) => self.sum_at_least(&HOOKSHOT_TIERS, 2);
fn Rule* RuleSet.bow(&self) => self.has(RANGE_BOW);
fn Rule* RuleSet.lens(&self) => self.has(GLASS_TRUTH);
fn Rule* RuleSet.dins(&self) => self.has(DIN_FIRE);
fn Rule* RuleSet.swim(&self) => self.any_of(self.not(self.option(SWIMMING_REQUIRES_BRONZE_SCALE)), self.has(PROGRESSIVE_SCALE));
fn Rule* RuleSet.climb(&self) => self.any_of(self.not(self.option(CLIMBING_REQUIRES_LADDER)), self.has(LADDER));
<* logic: scale_tiers >= 1 + tiers_below_silver_scale (one more copy with Swimming Requires Bronze Scale) *>
fn Rule* RuleSet.scale(&self)
{
	return self.select(self.option(SWIMMING_REQUIRES_BRONZE_SCALE), self.sum_at_least(&SCALE_TIERS, 2), self.sum_at_least(&SCALE_TIERS, 1));
}
fn Rule* RuleSet.golden_scale(&self)
{
	return self.select(self.option(SWIMMING_REQUIRES_BRONZE_SCALE), self.sum_at_least(&SCALE_TIERS, 3), self.sum_at_least(&SCALE_TIERS, 2));
}
fn Rule* RuleSet.str1(&self) => self.sum_at_least(&STRENGTH_TIERS, 1);
fn Rule* RuleSet.child_str1(&self) => self.any_of(self.has(GAUNTLET_GORON), self.has(PROGRESSIVE_STRENGTH));
fn Rule* RuleSet.str2(&self) => self.sum_at_least(&STRENGTH_TIERS, 2);
fn Rule* RuleSet.str3(&self) => self.sum_at_least(&STRENGTH_TIERS, 3);
fn Rule* RuleSet.adult_wallet(&self) => self.sum_at_least(&WALLET_TIERS, 1);
fn Rule* RuleSet.giant_wallet(&self) => self.sum_at_least(&WALLET_TIERS, 2);
fn Rule* RuleSet.bottle(&self)
{
	Rule* letter = self.all_of(self.has(BOTTLE_LETTER), self.derived(ZD_CHILD), self.not(self.option(OPEN_ZORA)));
	return self.any_of(self.has(BOTTLE), self.has(BOTTLE_MILK), letter);
}
fn Rule* RuleSet.ocarina(&self)
{
	return self.any_of(self.sum_at_least(&OCARINA_TIERS, 1), self.all_of(self.not(self.option(SHUFFLE_OCARINAS)), self.derived(DEKU_DONE)));
}
fn Rule* RuleSet.song(&self, Item melody) => self.all_of(self.has(melody), self.ocarina());
fn Rule* RuleSet.stones(&self) => self.all_of(self.derived(DEKU_DONE), self.derived(DODONGO_DONE), self.derived(JABU_DONE));
fn Rule* RuleSet.moat(&self) => self.all_of(self.derived(HF_CHILD), self.stones(), self.derived(ZELDA_MET), self.ocarina());
fn Rule* RuleSet.all_stones(&self) => self.owned_at_least(&logic::CHILD_STONES, logic::CHILD_STONES.len);
fn Rule* RuleSet.all_medallions(&self) => self.owned_at_least(&logic::MEDALLIONS, logic::MEDALLIONS.len);
fn Rule* RuleSet.tokens(&self, long count) => self.has(TOKEN_GOLD, count);
fn Rule* RuleSet.mask_shop(&self) => self.any_of(self.option(OPEN_DMT), self.has(ZELDA_LETTER));
fn Rule* RuleSet.mask_shop_lends_skull_mask(&self)
{
	return self.select(self.option(SKIP_MASK_QUEST), self.derived(HF_CHILD), self.all_of(self.derived(HF_CHILD), self.mask_shop()));
}
fn Rule* RuleSet.mask_shop_lends_mask_of_truth(&self)
{
	return self.select(self.option(SKIP_MASK_QUEST), self.derived(HF_CHILD),
		self.all_of(self.derived(HF_CHILD), self.mask_shop(), self.song(MELODY_SARIA_SONG)));
}
fn Rule* RuleSet.dungeon_keys(&self, usz index)
{
	KeyDungeon dungeon = logic::KEY_DUNGEONS[index];
	Rule* ring = self.select(self.option(KEY_RING, index), self.has(dungeon.ring), self.yes());
	if (!dungeon.has_boss_key) return ring;
	return self.all_of(ring, self.select(self.option(BOSS_KEY_ITEM, index), self.has(dungeon.boss_key), self.yes()));
}

// ------------------------------------------------------------------------------------------------- the derived rules

fn Rule* RuleSet.derived_rule(&self, Derived derived)
{
	switch (derived)
	{
		case DEKU_DONE:
			return self.all_of(self.has(SWORD_KOKIRI), self.has(RANGE_SLING_SHOT), self.swim(), self.climb());
		case CHILD_OUT:
			return self.any_of(self.not(self.option_is(OPEN_FOREST, OpenForest.CLOSED.ordinal)), self.option(START_ADULT), self.derived(DEKU_DONE));
		case ADULT:
			Rule* by_song = self.all_of(self.owned_at_least(&logic::CHILD_STONES, logic::CHILD_STONES.len), self.moat(), self.song(MELODY_TIME_SONG));
			return self.select(self.option(CHILD_ONLY), self.no(),
				self.select(self.option(START_ADULT), self.yes(),
					self.select(self.option(OPEN_DOOR), self.derived(HF_CHILD), by_song)));
		case EPONA:
			return self.all_of(self.derived(ADULT), self.song(MELODY_EPONA_SONG),
				self.any_of(self.option(SKIP_EPONA_RACE), self.all_of(self.derived(HF_CHILD), self.ocarina())));
		case HF_CHILD:
			return self.derived(CHILD_OUT);
		case ZELDA_MET:
			return self.any_of(self.option(SKIP_CHILD_ZELDA), self.all_of(self.derived(HF_CHILD), self.has(WEIRD_EGG), self.swim()));
		case DMT_CHILD:
			return self.all_of(self.derived(HF_CHILD), self.any_of(self.option(OPEN_DMT), self.has(ZELDA_LETTER)));
		case DMC_CHILD:
			return self.all_of(self.derived(DMT_CHILD), self.child_bombs());
		case DMC_ADULT:
			return self.all_of(self.derived(ADULT), self.any_of(self.bombs(), self.has(HAMMER)));
		case ZR_CHILD:
			return self.all_of(self.derived(HF_CHILD), self.child_bombs());
		case ZD_CHILD:
			return self.all_of(self.derived(ZR_CHILD), self.song(MELODY_ZELDA_LULLABY));
		case ZR_ADULT:
			return self.all_of(self.derived(ADULT),
				self.any_of(self.bombs(), self.has(HAMMER), self.scale(), self.all_of(self.has(HEAVY_BOOT), self.swim())));
		case ZD_ADULT:
			return self.all_of(self.derived(ZR_ADULT), self.song(MELODY_ZELDA_LULLABY));
		case SFM_ADULT:
			return self.all_of(self.derived(ADULT), self.any_of(self.song(MELODY_SARIA_SONG), self.song(MELODY_FOREST_MINUET)));
		case ZF_CHILD:
			return self.all_of(self.derived(ZD_CHILD), self.any_of(self.option(OPEN_ZORA), self.has(BOTTLE_LETTER)));
		case ZF_ADULT:
			return self.all_of(self.derived(ZD_ADULT), self.any_of(self.option(OPEN_ZORA), self.derived(ZF_CHILD)));
		case GV_ADULT:
			return self.all_of(self.derived(ADULT), self.any_of(self.longshot(), self.derived(EPONA)));
		case GF_ADULT:
			return self.derived(GV_ADULT);
		case CARD:
			return self.has(TOKEN_GERUDO);
		case WASTELAND:
			return self.all_of(self.derived(GF_ADULT), self.derived(CARD), self.lens(), self.any_of(self.has(HOVER_BOOT), self.longshot()),
				self.climb());
		case COLOSSUS_CHILD:
			return self.song(MELODY_SPIRIT_REQUIEM);
		case COLOSSUS_ADULT:
			return self.all_of(self.derived(ADULT), self.any_of(self.derived(WASTELAND), self.song(MELODY_SPIRIT_REQUIEM)));
		case GORON_TUNIC:
			return self.all_of(self.derived(ADULT), self.any_of(self.bombs(), self.bow(), self.adult_wallet()));
		case ZORA_TUNIC:
			return self.all_of(self.derived(ZD_ADULT), self.any_of(self.all_of(self.derived(ZF_ADULT), self.bottle()), self.giant_wallet()));
		case DODONGO_DONE:
			Rule* entry = self.any_of(self.child_str1(), self.all_of(self.option(DODONGO_BAG_BOMBS), self.child_bombs()));
			return self.all_of(self.derived(DMT_CHILD), entry, self.child_bombs(), self.climb(), self.has(RANGE_SLING_SHOT));
		case JABU_DONE:
			return self.all_of(self.derived(ZF_CHILD), self.bottle(), self.has(BOOMERANG), self.swim(), self.climb());
		case BOTW_DONE:
			return self.all_of(self.derived(HF_CHILD), self.song(MELODY_STORM_SONG), self.lens(), self.child_bombs(),
				self.song(MELODY_ZELDA_LULLABY), self.has(SWORD_KOKIRI), self.dungeon_keys(5), self.swim(), self.climb());
		case FOREST_DONE:
			return self.all_of(self.derived(SFM_ADULT), self.hookshot(), self.bow(), self.str1(), self.dungeon_keys(0), self.swim(),
				self.climb());
		case FIRE_DONE:
			return self.all_of(self.derived(DMC_ADULT), self.derived(GORON_TUNIC), self.has(HAMMER), self.bombs(), self.hookshot(),
				self.bow(), self.song(MELODY_TIME_SONG), self.str1(), self.dungeon_keys(1), self.climb());
		case WATER_DONE:
			return self.all_of(self.derived(ADULT), self.has(HEAVY_BOOT), self.derived(ZORA_TUNIC), self.song(MELODY_ZELDA_LULLABY),
				self.longshot(), self.bow(), self.song(MELODY_TIME_SONG), self.str1(), self.any_of(self.bombs(), self.has(HAMMER)),
				self.dungeon_keys(2), self.swim());
		case SHADOW_DONE:
			return self.all_of(self.derived(ADULT), self.song(MELODY_SHADOW_NOCTURNE), self.dins(), self.lens(), self.has(HOVER_BOOT),
				self.hookshot(), self.bombs(), self.song(MELODY_ZELDA_LULLABY), self.str1(), self.bow(), self.dungeon_keys(3),
				self.swim(), self.climb());
		case SPIRIT_DONE:
			return self.all_of(self.derived(COLOSSUS_ADULT), self.song(MELODY_SPIRIT_REQUIEM), self.str2(), self.hookshot(),
				self.bombs(), self.lens(), self.has(SHIELD_MIRROR), self.bow(), self.has(BOOMERANG), self.song(MELODY_ZELDA_LULLABY),
				self.dungeon_keys(4), self.climb(), self.has(RANGE_SLING_SHOT));
		case ICE_DONE:
			return self.all_of(self.derived(ZF_ADULT), self.bottle(), self.song(MELODY_TIME_SONG), self.swim());
		case GTG_DONE:
			return self.all_of(self.derived(GF_ADULT), self.derived(CARD), self.bow(), self.longshot(), self.lens(), self.has(HEAVY_BOOT),
				self.has(HAMMER), self.str2(), self.song(MELODY_TIME_SONG), self.bombs(), self.derived(ZORA_TUNIC),
				self.dungeon_keys(6), self.swim(), self.climb());
		case BRIDGE:
			Rule* need = self.select(self.option_is(RAINBOW_BRIDGE, Bridge.MEDALLIONS.ordinal), self.owned_at_least_option(&logic::MEDALLIONS, BRIDGE_MEDALLIONS),
				self.select(self.option_is(RAINBOW_BRIDGE, Bridge.STONES.ordinal), self.all_stones(),
				self.select(self.option_is(RAINBOW_BRIDGE, Bridge.TOKENS.ordinal), self.has_option_count(TOKEN_GOLD, BRIDGE_TOKENS),
				self.select(self.option_is(RAINBOW_BRIDGE, Bridge.ALL_TOKENS.ordinal), self.tokens(logic::ALL_TOKENS),
				self.select(self.option_is(RAINBOW_BRIDGE, Bridge.REWARDS.ordinal), self.all_of(self.all_medallions(), self.all_stones()),
				self.select(self.option_is(RAINBOW_BRIDGE, Bridge.EVERYTHING.ordinal),
					self.all_of(self.all_medallions(), self.all_stones(), self.tokens(logic::ALL_TOKENS)),
					self.all_of(self.derived(SHADOW_DONE), self.derived(SPIRIT_DONE))))))));
			return self.all_of(self.derived(ADULT), need, self.bow(), self.has(ARROW_LIGHT));
		case GANON_DONE:
			return self.all_of(self.derived(BRIDGE), self.hookshot(), self.lens(), self.has(HAMMER), self.str3(), self.has(HOVER_BOOT),
				self.bombs(), self.has(ARROW_FIRE), self.has(ARROW_LIGHT), self.bow(), self.bottle(), self.has(SHIELD_MIRROR),
				self.song(MELODY_ZELDA_LULLABY), self.song(MELODY_TIME_SONG), self.derived(GORON_TUNIC), self.longshot(),
				self.dungeon_keys(7));
		case GANON_TOWER:
			return self.select(self.option(SKIP_GANON_TRIALS), self.all_of(self.derived(BRIDGE), self.bow(), self.has(ARROW_LIGHT)),
				self.derived(GANON_DONE));
		case WIN:
			return self.derived(GANON_TOWER);
	}
}

// ------------------------------------------------------------------------------------------------- regions

fn Rule* RuleSet.region_access(&self, Region region, Age age)
{
	if (age == ADULT)
	{
		switch (region)
		{
			case DEATH_MOUNTAIN_CRATER: return self.derived(DMC_ADULT);
			case SACRED_FOREST_MEADOW: return self.derived(SFM_ADULT);
			case ZORA_RIVER: return self.derived(ZR_ADULT);
			case ZORA_DOMAIN: return self.derived(ZD_ADULT);
			case ZORA_FOUNTAIN: return self.derived(ZF_ADULT);
			case GERUDO_VALLEY: return self.derived(GV_ADULT);
			case GERUDO_FORTRESS: return self.derived(GF_ADULT);
			case HOUNTED_WASTELAND: return self.derived(WASTELAND);
			case DESERT_COLOSSUS: return self.derived(COLOSSUS_ADULT);
			default: return self.derived(ADULT);
		}
	}
	switch (region)
	{
		case KOKIRI_FOREST:
		case LOST_WOOD:
			return self.yes();
		case SACRED_FOREST_MEADOW:
			return self.has(SWORD_KOKIRI);
		case HYRULE_FIELD:
		case MARKET:
		case HYRULE_CASTLE:
		case KAKARIKO_VILLAGE:
		case GRAVEYARD:
		case GERUDO_VALLEY:
		case GERUDO_FORTRESS:
			return self.derived(HF_CHILD);
		case DEATH_MOUNTAIN_TRAIL:
		case GORON_CITY:
			return self.derived(DMT_CHILD);
		case DEATH_MOUNTAIN_CRATER: return self.derived(DMC_CHILD);
		case ZORA_RIVER: return self.derived(ZR_CHILD);
		case ZORA_DOMAIN: return self.derived(ZD_CHILD);
		case ZORA_FOUNTAIN: return self.derived(ZF_CHILD);
		case HOUNTED_WASTELAND: return self.no();
		case DESERT_COLOSSUS: return self.derived(COLOSSUS_CHILD);
	}
}

fn Rule* RuleSet.region_extra(&self, Region region, Age age)
{
	bool child = age == CHILD;
	Rule* spot;
	switch (region)
	{
		case KOKIRI_FOREST:
			spot = self.all_of(self.bombs_at(age), self.song(MELODY_STORM_SONG));
		case LOST_WOOD:
		case SACRED_FOREST_MEADOW:
		case HYRULE_CASTLE:
		case DEATH_MOUNTAIN_TRAIL:
			spot = self.bombs_at(age);
		case HYRULE_FIELD:
			spot = child ? self.all_of(self.bombs_at(age), self.scale()) : self.all_of(self.bombs_at(age), self.scale(), self.hookshot());
		case MARKET:
		case ZORA_DOMAIN:
		case HOUNTED_WASTELAND:
			spot = self.yes();
		case KAKARIKO_VILLAGE:
			spot = child ? self.bombs_at(age) : self.all_of(self.bombs_at(age), self.hookshot());
		case GRAVEYARD:
			spot = self.all_of(self.bombs_at(age), self.song(MELODY_SUN_SONG), self.song(MELODY_ZELDA_LULLABY));
		case DEATH_MOUNTAIN_CRATER:
			spot = child ? self.bombs_at(age) : self.all_of(self.bombs_at(age), self.derived(GORON_TUNIC), self.hookshot());
		case GORON_CITY:
			spot = child ? self.bombs_at(age) : self.all_of(self.bombs_at(age), self.str2());
		case ZORA_RIVER:
			spot = child ? self.bombs_at(age) : self.all_of(self.bombs_at(age), self.has(HOVER_BOOT));
		case ZORA_FOUNTAIN:
			spot = child ? self.scale() : self.has(HEAVY_BOOT);
		case GERUDO_VALLEY:
			spot = child ? self.all_of(self.bombs_at(age), self.scale()) : self.all_of(self.bombs_at(age), self.has(HAMMER), self.hookshot());
		case GERUDO_FORTRESS:
			spot = child ? self.no() : self.all_of(self.hookshot(), self.derived(CARD));
		case DESERT_COLOSSUS:
			spot = child ? self.bombs_at(age) : self.all_of(self.bombs_at(age), self.longshot());
	}
	List{Rule*} needs;
	needs.tinit();
	if (logic::region_needs_swim(region)) needs.push(self.swim());
	if (logic::region_needs_climb(region)) needs.push(self.climb());
	if (needs.len() == 0) return spot;
	needs.push(spot);
	return self.all_of(...needs.array_view());
}

// ------------------------------------------------------------------------------------------------- the curated rules

fn Rule* RuleSet.special_rule(&self, Special key)
{
	switch (key)
	{
		case SONG_IMPA: return self.derived(ZELDA_MET);
		case SONG_MALON: return self.all_of(self.derived(HF_CHILD), self.ocarina());
		case SONG_SARIA:
			return self.all_of(self.has(SWORD_KOKIRI), self.ocarina(), self.any_of(self.option(SARIA_SONG_OCARINA), self.derived(ZELDA_MET)));
		case SONG_TOMB: return self.all_of(self.derived(HF_CHILD), self.song(MELODY_ZELDA_LULLABY));
		case SONG_WINDMILL: return self.all_of(self.derived(ADULT), self.ocarina());
		case SONG_OOT:
		case OOT_GIFT:
			return self.moat();
		case SONG_MINUET: return self.derived(SFM_ADULT);
		case SONG_BOLERO: return self.derived(DMC_ADULT);
		case SONG_SERENADE: return self.derived(ICE_DONE);
		case SONG_NOCTURNE:
			return self.all_of(self.derived(ADULT), self.derived(FOREST_DONE), self.derived(FIRE_DONE), self.derived(WATER_DONE));
		case SONG_REQUIEM: return self.all_of(self.derived(ADULT), self.derived(WASTELAND));
		case SONG_PRELUDE: return self.all_of(self.derived(ADULT), self.derived(FOREST_DONE));
		case ADULT: return self.derived(ADULT);
		case FAIRY_DMT:
			return self.all_of(self.any_of(self.all_of(self.derived(DMT_CHILD), self.child_bombs()), self.all_of(self.derived(ADULT), self.bombs())),
				self.song(MELODY_ZELDA_LULLABY));
		case FAIRY_DMC: return self.all_of(self.derived(DMC_ADULT), self.has(HAMMER), self.song(MELODY_ZELDA_LULLABY));
		case FAIRY_OGC: return self.all_of(self.derived(ADULT), self.str3(), self.song(MELODY_ZELDA_LULLABY));
		case FAIRY_HC: return self.all_of(self.derived(HF_CHILD), self.child_bombs(), self.song(MELODY_ZELDA_LULLABY));
		case FAIRY_ZF: return self.all_of(self.derived(ZF_CHILD), self.child_bombs(), self.song(MELODY_ZELDA_LULLABY));
		case FAIRY_COLOSSUS: return self.all_of(self.derived(COLOSSUS_CHILD), self.child_bombs(), self.song(MELODY_ZELDA_LULLABY));
		case HC_CHILD: return self.any_of(self.option(SKIP_CHILD_ZELDA), self.derived(HF_CHILD));
		case ZELDA: return self.derived(ZELDA_MET);
		case DARUNIA: return self.all_of(self.derived(DMT_CHILD), self.song(MELODY_ZELDA_LULLABY), self.song(MELODY_SARIA_SONG));
		case ZD_CHILD: return self.all_of(self.derived(ZD_CHILD), self.swim());
		case ROLLING_GORON: return self.all_of(self.derived(DMT_CHILD), self.child_bombs());
		case LW_TARGET: return self.has(RANGE_SLING_SHOT);
		case MARKET_GALLERY: return self.all_of(self.derived(HF_CHILD), self.has(RANGE_SLING_SHOT));
		case KAK_GALLERY: return self.all_of(self.derived(ADULT), self.bow());
		case BOWLING: return self.all_of(self.derived(HF_CHILD), self.child_bombs());
		case GERUDO_CARD: return self.all_of(self.derived(GF_ADULT), self.hookshot(), self.climb());
		case LIGHT_ARROWS: return self.all_of(self.derived(ADULT), self.derived(SHADOW_DONE), self.derived(SPIRIT_DONE));
		case KAK_CHILD: return self.all_of(self.derived(HF_CHILD), self.climb());
		case LLR_CHILD:
		case FISHING_CHILD:
		case GRAVEYARD_CHILD:
		case MARKET_CHILD:
			return self.derived(HF_CHILD);
		case BIGGORON: return self.all_of(self.derived(ADULT), self.derived(GV_ADULT), self.derived(ZD_ADULT));
		case BIG_POES: return self.all_of(self.derived(EPONA), self.bow(), self.bottle());
		case FISHING_ADULT:
		case GRAVEYARD_ADULT:
			return self.derived(ADULT);
		case LAB_DIVE: return self.all_of(self.derived(HF_CHILD), self.golden_scale());
		case FROGS:
			return self.all_of(self.derived(ZR_CHILD), self.swim(), self.song(MELODY_ZELDA_LULLABY), self.song(MELODY_EPONA_SONG),
				self.song(MELODY_SARIA_SONG), self.song(MELODY_SUN_SONG), self.song(MELODY_TIME_SONG), self.song(MELODY_STORM_SONG));
		case SKULL_KID: return self.song(MELODY_SARIA_SONG);
		case MEMORY_GAME: return self.ocarina();
		case KAK_ADULT_HOOK: return self.all_of(self.derived(ADULT), self.hookshot());
		case HBA: return self.all_of(self.derived(GF_ADULT), self.derived(CARD), self.derived(EPONA), self.bow());
		case TOKENS10: return self.all_of(self.derived(HF_CHILD), self.tokens(10));
		case TOKENS20: return self.all_of(self.derived(HF_CHILD), self.tokens(20));
		case TOKENS30: return self.all_of(self.derived(HF_CHILD), self.tokens(30));
		case TOKENS40: return self.all_of(self.derived(HF_CHILD), self.tokens(40));
		case TOKENS50: return self.all_of(self.derived(HF_CHILD), self.tokens(50));
		case FIRE_ARROWS: return self.all_of(self.derived(ADULT), self.bow(), self.derived(WATER_DONE));
		case SHOP_KOKIRI: return self.yes();
		case SHOP_GORON: return self.any_of(self.derived(DMT_CHILD), self.derived(ADULT));
		case SHOP_ZORA: return self.any_of(self.derived(ZD_CHILD), self.derived(ZD_ADULT));
		case SHOP_BOMBCHU: return self.derived(HF_CHILD);
		case SHOP_MARKET: return self.derived(HF_CHILD);
		case SHOP_KAKARIKO: return self.derived(ADULT);
		case THEATER_SKULL: return self.mask_shop_lends_skull_mask();
		case THEATER_TRUTH: return self.mask_shop_lends_mask_of_truth();
		case SCRUB_LW_BRIDGE: return self.yes();
		case SCRUB_LW_NUTS:
			return self.any_of(self.child_bombs(), self.all_of(self.derived(ADULT), self.any_of(self.bombs(), self.has(HAMMER))));
		case SCRUB_HF: return self.all_of(self.derived(ADULT), self.derived(HF_CHILD), self.child_bombs());
		case SCRUB_DMC: return self.derived(DMC_CHILD);
		case RUTOS_LETTER: return self.all_of(self.derived(HF_CHILD), self.scale());
		case DEKU_DONE: return self.derived(DEKU_DONE);
		case DODONGO_DONE: return self.derived(DODONGO_DONE);
		case JABU_DONE: return self.derived(JABU_DONE);
		case FOREST_DONE: return self.derived(FOREST_DONE);
		case FIRE_DONE: return self.derived(FIRE_DONE);
		case WATER_DONE: return self.derived(WATER_DONE);
		case SHADOW_DONE: return self.derived(SHADOW_DONE);
		case SPIRIT_DONE: return self.derived(SPIRIT_DONE);
	}
}

// ------------------------------------------------------------------------------------------------- the fountains

fn Rule* RuleSet.can_blast_or_smash_at(&self, Age age)
{
	return age == CHILD ? self.child_bombs() : self.any_of(self.bombs(), self.has(HAMMER));
}

<* Grass Patch Shuffle: something that cuts a bush at `age` (logic::can_cut_grass_at). *>
fn Rule* RuleSet.can_cut_grass_at(&self, Age age)
{
	return age == ADULT ? self.yes() : self.any_of(self.has(SWORD_KOKIRI), self.child_bombs());
}

fn Rule* RuleSet.fountain_fairy_reachable(&self, FairyFountain fountain, Age age)
{
	switch (fountain)
	{
		case HYRULE_FIELD: return self.all_of(self.region(HYRULE_FIELD, age), self.can_blast_or_smash_at(age));
		case SACRED_FOREST_MEADOW: return self.region(SACRED_FOREST_MEADOW, age);
		case ZORA_RIVER: return self.all_of(self.region(ZORA_RIVER, age), self.can_blast_or_smash_at(age));
		case GRAVEYARD: return self.all_of(self.region(GRAVEYARD, age), self.can_blast_or_smash_at(age));
		case DESERT_COLOSSUS: return self.all_of(self.region(DESERT_COLOSSUS, age), self.song(MELODY_STORM_SONG));
	}
}

// ------------------------------------------------------------------------------------------------- location rules

fn Rule* RuleSet.overworld_check(&self, OverworldLocation o, Age age)
{
	Rule* reach = self.region(o.region, age);
	// before kf_free: a bush in the forest still needs something that cuts it
	List{Rule*} needs;
	needs.tinit();
	needs.push(reach);
	if (o.needs_grass_cutter) needs.push(self.can_cut_grass_at(age));
	// a cow (Cowsanity, off in Archipelago slots): Epona's Song, and for Link's house's cow the horse race
	if (o.needs_epona_song) needs.push(self.song(MELODY_EPONA_SONG));
	if (o.needs_horse_race) needs.push(self.derived(EPONA));
	if (o.kf_free) return needs.len() == 1 ? reach : self.all_of(...needs.array_view());
	if (o.in_storms_grotto) needs.push(self.song(MELODY_STORM_SONG));
	if (o.needs_lens) needs.push(self.lens());
	if (o.is_gs)
	{
		if (age == CHILD)
		{
			needs.push(self.has(BOOMERANG));
			needs.push(self.child_bombs());
			if (o.bean_gs) needs.push(self.bottle());
		}
		else
		{
			needs.push(self.hookshot());
			needs.push(self.bombs());
		}
	}
	needs.push(self.region_extra_ref(o.region, age));
	return self.all_of(...needs.array_view());
}

<* The tree of a location's rule (logic::check), made of named rules. Its references are resolved. *>
fn Rule* RuleSet.location_rule(&self, LocationRule rule)
{
	Rule* made = self.location_rule_unresolved(rule);
	self.resolve_references(made);
	return made;
}

fn Rule* RuleSet.location_rule_unresolved(&self, LocationRule rule)
{
	switch (rule.kind)
	{
		case SPECIAL:
			return self.ref(special_rule_name(self.allocator(), rule.special));
		case ZORA_DOMAIN_POOL:
			return self.all_of(self.song(MELODY_STORM_SONG), self.swim(),
				self.any_of(self.all_of(self.derived(ZD_CHILD), self.child_bombs()), self.all_of(self.derived(ZD_ADULT), self.any_of(self.bombs(), self.has(HAMMER)))));
		case DEKU_SLINGSHOT_CHEST:
			return self.all_of(self.has(SWORD_KOKIRI), self.climb(), self.has(RANGE_SLING_SHOT));
		case ADULT_ONLY:
			return self.derived(ADULT);
		case GV_SILVER_BOULDER_CHEST:
			return self.all_of(self.derived(GV_ADULT), self.str2(), self.has(HEAVY_BOOT), self.swim());
		case DUNGEON:
			Rule* done = self.derived(rule.dungeon.done);
			if (rule.dungeon.needs_grass_cutter) done = self.all_of(done, self.can_cut_grass_at(CHILD));
			switch (rule.dungeon.gs)
			{
				case NONE: return done;
				case BOOMERANG: return self.all_of(done, self.has(BOOMERANG));
				case HOOKSHOT: return self.all_of(done, self.hookshot());
			}
		case OVERWORLD:
			OverworldLocation o = rule.overworld;
			List{Rule*} ages;
			ages.tinit();
			if (o.adult) ages.push(self.overworld_check(o, ADULT));
			if (o.child) ages.push(self.overworld_check(o, CHILD));
			if (ages.len() == 0) return self.no();
			if (ages.len() == 1) return ages[0];
			return self.any_of(...ages.array_view());
		case FOUNTAIN_FAIRY:
			FountainFairyLocation f = rule.fountain_fairy;
			List{Rule*} ages;
			ages.tinit();
			if (f.adult) ages.push(self.ref(fountain_rule_name(self.allocator(), f.fountain, ADULT)));
			if (f.child) ages.push(self.ref(fountain_rule_name(self.allocator(), f.fountain, CHILD)));
			if (ages.len() == 0) return self.no();
			if (ages.len() == 1) return ages[0];
			return self.any_of(...ages.array_view());
		case NEVER:
			return self.no();
	}
}

// ------------------------------------------------------------------------------------------------- the whole set

<*
 Builds every named rule: the derived predicates, the regions and their extra requirements by age, the curated rules
 and the fairy fountains by age, in that order (the order the exporter writes them).
*>
fn void RuleSet.init(&self, Allocator allocator)
{
	self.arena.init(allocator, 64 * 1024);
	self.named.init(allocator);
	Allocator arena = self.allocator();
	foreach (derived : Derived::values) self.name_rule(derived_rule_name(arena, derived), self.derived_rule(derived));
	foreach (region : Region::values)
	{
		foreach (age : Age::values)
		{
			self.name_rule(region_rule_name(arena, region, age), self.region_access(region, age));
			self.name_rule(region_extra_rule_name(arena, region, age), self.region_extra(region, age));
		}
	}
	foreach (special : Special::values) self.name_rule(special_rule_name(arena, special), self.special_rule(special));
	foreach (fountain : FairyFountain::values)
	{
		foreach (age : Age::values) self.name_rule(fountain_rule_name(arena, fountain, age), self.fountain_fairy_reachable(fountain, age));
	}
	foreach (entry : self.named) self.resolve_references(entry.rule);
}

fn void RuleSet.free(&self)
{
	self.named.free();
	self.arena.free();
}

// ------------------------------------------------------------------------------------------------- evaluating

<* The value of a number option (BRIDGE_MEDALLIONS, BRIDGE_TOKENS). *>
fn long option_number(Options* options, LogicOption option)
{
	switch (option)
	{
		case BRIDGE_MEDALLIONS: return options.bridge_medallions;
		case BRIDGE_TOKENS: return options.bridge_tokens;
		default: abort("archipelago rules: %s is no number option", option.name());
	}
}

<* The value of a bool option (KEY_RING / BOSS_KEY_ITEM: entry `index`). *>
fn bool option_flag(Options* options, LogicOption option, usz index)
{
	switch (option)
	{
		case BAG_BOMBS_NO_BRACELET: return options.bag_bombs_no_bracelet;
		case OPEN_ZORA: return options.open_zora;
		case OPEN_DOOR: return options.open_door;
		case SARIA_SONG_OCARINA: return options.saria_song_ocarina;
		case DODONGO_BAG_BOMBS: return options.dodongo_bag_bombs;
		case SHUFFLE_OCARINAS: return options.shuffle_ocarinas;
		case OPEN_DMT: return options.open_dmt;
		case SKIP_CHILD_ZELDA: return options.skip_child_zelda;
		case SKIP_GANON_TRIALS: return options.skip_ganon_trials;
		case MAP_ITEMS: return options.map_items;
		case SKIP_EPONA_RACE: return options.skip_epona_race;
		case SKIP_MASK_QUEST: return options.skip_mask_quest;
		case START_ADULT: return options.start_adult;
		case CHILD_ONLY: return options.child_only;
		case KEY_RING: return options.key_ring[index];
		case BOSS_KEY_ITEM: return options.boss_key_item[index];
		case SWIMMING_REQUIRES_BRONZE_SCALE: return options.swimming_requires_bronze_scale;
		case CLIMBING_REQUIRES_LADDER: return options.climbing_requires_ladder;
		default: abort("archipelago rules: %s is no bool option", option.name());
	}
}

<* The ordinal of an enum option's value (OPEN_FOREST, RAINBOW_BRIDGE). *>
fn usz option_choice(Options* options, LogicOption option)
{
	switch (option)
	{
		case OPEN_FOREST: return options.open_forest.ordinal;
		case RAINBOW_BRIDGE: return options.rainbow_bridge.ordinal;
		default: abort("archipelago rules: %s is no choice option", option.name());
	}
}

<* The named rules' values while one state is evaluated (each computed once, as State.is caches). *>
struct Evaluation
{
	RuleSet* rules;
	State* state;
	bool[] known;
	bool[] value;
}

fn void Evaluation.init(&self, Allocator allocator, RuleSet* rules, State* state)
{
	*self = { .rules = rules, .state = state };
	self.known = alloc::new_array(allocator, bool, rules.named.len());
	self.value = alloc::new_array(allocator, bool, rules.named.len());
}

<* `rule`'s value in the evaluation's state, as the apworld evaluates it. *>
fn bool Evaluation.eval(&self, Rule* rule)
{
	State* s = self.state;
	switch (rule.op)
	{
		case CONSTANT: return rule.value;
		case ALL:
			foreach (part : rule.parts) if (!self.eval(part)) return false;
			return true;
		case ANY:
			foreach (part : rule.parts) if (self.eval(part)) return true;
			return false;
		case NOT: return !self.eval(rule.parts[0]);
		case SELECT: return self.eval(rule.parts[0]) ? self.eval(rule.parts[1]) : self.eval(rule.parts[2]);
		case HAS:
			long copies_needed = rule.count_from_option ? option_number(s.options, rule.option) : rule.count;
			return (long)s.count(rule.items[0].id()) >= copies_needed;
		case SUM_AT_LEAST:
			long total = 0;
			foreach (item : rule.items) total += s.count(item.id());
			return total >= rule.count;
		case OWNED_AT_LEAST:
			long items_needed = rule.count_from_option ? option_number(s.options, rule.option) : rule.count;
			long owned = 0;
			foreach (item : rule.items) if (s.count(item.id()) >= 1) owned++;
			return owned >= items_needed;
		case OPTION: return option_flag(s.options, rule.option, rule.option_index);
		case OPTION_IS: return option_choice(s.options, rule.option) == rule.option_value;
		case REFERENCE:
			usz index = rule.reference_index;
			if (self.known[index]) return self.value[index];
			// as State.is: a rule that reaches itself reads false
			self.known[index] = true;
			self.value[index] = false;
			bool result = self.eval(self.rules.named[(sz)index].rule);
			self.value[index] = result;
			return result;
	}
}
