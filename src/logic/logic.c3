// Glitchless logic for the remake, modelled on the classic randomizer's region rules: what each location needs.
//
// It is deliberately conservative: every location inside a dungeon requires all the items needed to *finish* that
// dungeon, and overworld grottos/hidden spots assume explosives etc. That keeps seeds beatable even where the
// remake's exact layout is unknown, at the cost of making some items appear a little later than strictly needed.
//
// Items are canonical keys (see world.canon), e.g. "Hookshot", "Melody_SariaSong". The ones the logic reads are
// the `Item` enum; their ids are the enum values (the world's item table starts with them in this order).
//
// Translated from the Zig reference's src/logic/logic.zig (release 0.8.9). Every rule, name and order here feeds the
// placement of every seed: keep them exactly as in Zig (logic_version changes only when placements change).
module goggles::logic::logic;
import goggles::settings::settings, goggles::settings::table;

// A name that is no map or compass item ("Map_Forest"). Zig: mapItemOf's null.
excuse NOT_A_MAP_ITEM;
// A folder that is no map dungeon. Zig: mapDungeonIndex's null.
excuse NOT_A_MAP_DUNGEON;
// A name that is no key ring or boss key item. Zig: keyItemOf's null.
excuse NOT_A_KEY_ITEM;
// A folder that is no dungeon with small keys. Zig: keyDungeonIndex's null.
excuse NOT_A_KEY_DUNGEON;
// A stage folder that is no overworld region of the logic. Zig: regionByName's null.
excuse UNKNOWN_REGION;
// A folder that is no dungeon of the logic. Zig: dungeonRule's null.
excuse NO_DUNGEON_RULE;
// An overworld folder without a fairy fountain. Zig: fairyFountainOf's null.
excuse NO_FAIRY_FOUNTAIN;

<* Index into the world's item table. *>
alias ItemId = ushort;

<*
 The items the logic looks at; ITEM_KEYS[item] is the game's canonical item key (the Zig tag name, "Range_SlingShot").
 Everything except the medallions is progression (`is_progression`); anything not listed here is never required (junk
 for the fill). The order is the world's item table order: never change it.

 - PROGRESSIVE_*: one key for every copy of an upgrade line (progressive.c3): each hands out the next tier the player
   doesn't own yet. The logic counts them together with the line's own tiers (tiers_owned).
 - STONE_*: Door of Time: Closed holds them before going adult.
 - KEY_RING_* / BOSS_KEY_*: Small Keys as key rings / Boss Keys outside their temple (KEY_DUNGEONS): items of their own,
   made by the generator (keyitems); the actor is "Item_" + the key.
 - MEDAL_*: not progression: only the rainbow bridge setting reads them.
 - LADDER: Climbing Requires the Ladder's item, made by the generator (generator/ladder). Progression, though listed
   after the medallions: new items go last, so every other item keeps its place in the table.
*>
enum Item : ushort
{
	SWORD_KOKIRI,
	RANGE_SLING_SHOT,
	BOOMERANG,
	BOMB_BAG_SMALL,
	BOMB_BAG_MEDIUM,
	BOMB_BAG_LARGE,
	HOOKSHOT,
	LONGSHOT,
	RANGE_BOW,
	HAMMER,
	HEAVY_BOOT,
	HOVER_BOOT,
	GAUNTLET_GORON,
	GAUNTLET_SILVER,
	GAUNTLET_GOLD,
	SCALE_SILVER,
	SCALE_GOLD,
	ARROW_FIRE,
	ARROW_LIGHT,
	DIN_FIRE,
	GLASS_TRUTH,
	SHIELD_MIRROR,
	BOTTLE,
	BOTTLE_MILK,
	BOTTLE_LETTER,
	WEIRD_EGG,
	ZELDA_LETTER,
	TOKEN_GERUDO,
	WALLET_MEDIUM,
	WALLET_LARGE,
	TOKEN_GOLD,
	MELODY_ZELDA_LULLABY,
	MELODY_EPONA_SONG,
	MELODY_SARIA_SONG,
	MELODY_SUN_SONG,
	MELODY_TIME_SONG,
	MELODY_STORM_SONG,
	MELODY_FOREST_MINUET,
	MELODY_FIRE_BOLERO,
	MELODY_WATER_SERENADE,
	MELODY_SHADOW_NOCTURNE,
	MELODY_SPIRIT_REQUIEM,
	MELODY_LIGHT_PRELUDE,
	OCARINA_FAIRY,
	OCARINA_TIME,
	PROGRESSIVE_OCARINA,
	PROGRESSIVE_HOOKSHOT,
	PROGRESSIVE_STRENGTH,
	PROGRESSIVE_SCALE,
	PROGRESSIVE_WALLET,
	PROGRESSIVE_BOMB_BAG,
	STONE_FOREST,
	STONE_FIRE,
	STONE_WATER,
	KEY_RING_FOREST_TEMPLE,
	KEY_RING_FIRE_TEMPLE,
	KEY_RING_WATER_TEMPLE,
	KEY_RING_SHADOW_TEMPLE,
	KEY_RING_SPIRIT_TEMPLE,
	KEY_RING_WELL,
	KEY_RING_GTG,
	KEY_RING_GANON,
	BOSS_KEY_FOREST_TEMPLE,
	BOSS_KEY_FIRE_TEMPLE,
	BOSS_KEY_WATER_TEMPLE,
	BOSS_KEY_SHADOW_TEMPLE,
	BOSS_KEY_SPIRIT_TEMPLE,
	MEDAL_FOREST,
	MEDAL_FIRE,
	MEDAL_WATER,
	MEDAL_SHADOW,
	MEDAL_SPIRIT,
	MEDAL_LIGHT,
	LADDER,
}

const String[74] ITEM_KEYS = {
	"Sword_Kokiri", "Range_SlingShot", "Boomerang", "BombBag_Small", "BombBag_Medium", "BombBag_Large", "Hookshot",
	"Longshot", "Range_Bow", "Hammer", "HeavyBoot", "HoverBoot", "Gauntlet_Goron", "Gauntlet_Silver", "Gauntlet_Gold",
	"Scale_Silver", "Scale_Gold", "Arrow_Fire", "Arrow_Light", "DinFire", "GlassTruth", "Shield_Mirror", "Bottle",
	"Bottle_Milk", "Bottle_Letter", "WeirdEgg", "ZeldaLetter", "Token_Gerudo", "Wallet_Medium", "Wallet_Large",
	"Token_Gold", "Melody_ZeldaLullaby", "Melody_EponaSong", "Melody_SariaSong", "Melody_SunSong", "Melody_TimeSong",
	"Melody_StormSong", "Melody_ForestMinuet", "Melody_FireBolero", "Melody_WaterSerenade", "Melody_ShadowNocturne",
	"Melody_SpiritRequiem", "Melody_LightPrelude", "Ocarina_Fairy", "Ocarina_Time", "Progressive_Ocarina",
	"Progressive_Hookshot", "Progressive_Strength", "Progressive_Scale", "Progressive_Wallet", "Progressive_BombBag",
	"Stone_Forest", "Stone_Fire", "Stone_Water", "KeyRing_ForestTemple", "KeyRing_FireTemple", "KeyRing_WaterTemple",
	"KeyRing_ShadowTemple", "KeyRing_SpiritTemple", "KeyRing_Well", "KeyRing_GTG", "KeyRing_Ganon",
	"BossKey_ForestTemple", "BossKey_FireTemple", "BossKey_WaterTemple", "BossKey_ShadowTemple", "BossKey_SpiritTemple",
	"Medal_Forest", "Medal_Fire", "Medal_Water", "Medal_Shadow", "Medal_Spirit", "Medal_Light",
	"Ladder",
};

const usz ITEM_COUNT = ITEM_KEYS.len;

fn ItemId Item.id(self) => (ItemId)self.ordinal;

<* The canonical item key ("Range_SlingShot"). Zig: @tagName(item). *>
fn String Item.key(self) => ITEM_KEYS[self.ordinal];

const ItemId FIRST_MEDALLION @private = (ItemId)Item.MEDAL_FOREST.ordinal;

<* True for the items the logic needs (an id outside the enum is never progression). Zig: isProgression. *>
fn bool is_progression(ItemId item) => item < FIRST_MEDALLION || item == Item.LADDER.id();

<*
 True for the items any rule reads: the progression items and the medallions (the rainbow bridge's Medallions, Dungeon
 Rewards and Everything options count them). The out-of-logic probe gives Link all of these; with the progression items
 alone a medallion bridge never opened, and every spot in Ganon's Castle was left junk-only (with Boss Keys Own Dungeon
 the seed failed: Ganon's boss key had nowhere to go). Zig: isReadByLogic.
*>
fn bool is_read_by_logic(ItemId item)
{
	if (is_progression(item)) return true;
	foreach (medallion : MEDALLIONS) if (item == medallion.id()) return true;
	return false;
}

const Item[6] MEDALLIONS = { MEDAL_FOREST, MEDAL_FIRE, MEDAL_WATER, MEDAL_SHADOW, MEDAL_SPIRIT, MEDAL_LIGHT };
const Item[3] CHILD_STONES = { STONE_FOREST, STONE_FIRE, STONE_WATER };

<* Regions a child can reach before leaving a closed Kokiri Forest (the Deku Tree itself excluded). *>
const String[3] FOREST_REGIONS = { "KokiriForest", "LostWood", "SacredForestMeadow" };

fn bool is_forest_region(String region)
{
	foreach (forest_region : FOREST_REGIONS) if (mem::equals(forest_region, region)) return true;
	return false;
}

// ------------------------------------------------------------------------------------- maps and compasses

<*
 The dungeons with a map and a compass. With Maps & Compasses Anywhere each gets a map and a compass item of its own
 ("Map_Forest", "Compass_Forest"; the generator makes them, generator/keyitems), because the game's map and compass are
 generic: one picked up counts for the dungeon Link is standing in. `short_name` (Zig: short) keeps the actor names
 within the game's 25 characters ("Item_Compass_Dodongo").
*>
struct MapDungeon
{
	String folder;
	String short_name;
	String name;
}

const MapDungeon[10] MAP_DUNGEONS = {
	{ .folder = "InsideTheDekuTree", .short_name = "Deku", .name = "Deku Tree" },
	{ .folder = "DodongoCavern", .short_name = "Dodongo", .name = "Dodongo's Cavern" },
	{ .folder = "InsideJabuJabuBelly", .short_name = "Jabu", .name = "Jabu-Jabu's Belly" },
	{ .folder = "ForestTemple", .short_name = "Forest", .name = "Forest Temple" },
	{ .folder = "FireTemple", .short_name = "Fire", .name = "Fire Temple" },
	{ .folder = "WaterTemple", .short_name = "Water", .name = "Water Temple" },
	{ .folder = "ShadowTemple", .short_name = "Shadow", .name = "Shadow Temple" },
	{ .folder = "SpiritTemple", .short_name = "Spirit", .name = "Spirit Temple" },
	{ .folder = "BottomOfTheWell", .short_name = "Well", .name = "Bottom of the Well" },
	{ .folder = "IceCavern", .short_name = "Ice", .name = "Ice Cavern" },
};

struct MapItem
{
	// index into MAP_DUNGEONS
	usz dungeon;
	bool compass;
}

const String MAP_PREFIX @private = "Map_";
const String COMPASS_PREFIX @private = "Compass_";

<* The map or compass item `name` is ("Map_Forest"). Zig: mapItemOf (null: NOT_A_MAP_ITEM). *>
fn MapItem? map_item_of(String name)
{
	foreach (usz index, dungeon : MAP_DUNGEONS)
	{
		if (name.starts_with(MAP_PREFIX) && mem::equals(name[MAP_PREFIX.len..], dungeon.short_name))
		{
			return { .dungeon = index, .compass = false };
		}
		if (name.starts_with(COMPASS_PREFIX) && mem::equals(name[COMPASS_PREFIX.len..], dungeon.short_name))
		{
			return { .dungeon = index, .compass = true };
		}
	}
	return NOT_A_MAP_ITEM~;
}

<* The item key of a map dungeon's map or compass ("Map_Forest"), allocated with `allocator`. Zig: mapItemKey. *>
fn String map_item_key(Allocator allocator, usz dungeon, bool compass)
{
	return string::format(allocator, "%s%s", compass ? COMPASS_PREFIX : MAP_PREFIX, MAP_DUNGEONS[dungeon].short_name);
}

<* The map dungeon whose folder is `folder`. Zig: mapDungeonIndex (null: NOT_A_MAP_DUNGEON). *>
fn usz? map_dungeon_index(String folder)
{
	foreach (usz index, dungeon : MAP_DUNGEONS) if (mem::equals(dungeon.folder, folder)) return index;
	return NOT_A_MAP_DUNGEON~;
}

// ------------------------------------------------------------------------------------- dungeons with small keys

<*
 A dungeon with small keys: its key ring (every small key at once, wherever it is found) and, for the five temples, a
 boss key of its own (`has_boss_key`; Zig: boss: ?Item). `keys`: how many small keys a key ring gives, the Archipelago
 counts OotrR uses (never fewer than the remake's locked doors; an extra key is harmless). Ganon's Castle's boss key
 always stays in its chest.
*>
struct KeyDungeon
{
	String folder;
	String name;
	Item ring;
	char keys;
	bool has_boss_key;
	Item boss_key;
}

const KeyDungeon[8] KEY_DUNGEONS = {
	{ .folder = "ForestTemple", .name = "Forest Temple", .ring = KEY_RING_FOREST_TEMPLE, .keys = 5, .has_boss_key = true, .boss_key = BOSS_KEY_FOREST_TEMPLE },
	{ .folder = "FireTemple", .name = "Fire Temple", .ring = KEY_RING_FIRE_TEMPLE, .keys = 8, .has_boss_key = true, .boss_key = BOSS_KEY_FIRE_TEMPLE },
	{ .folder = "WaterTemple", .name = "Water Temple", .ring = KEY_RING_WATER_TEMPLE, .keys = 6, .has_boss_key = true, .boss_key = BOSS_KEY_WATER_TEMPLE },
	{ .folder = "ShadowTemple", .name = "Shadow Temple", .ring = KEY_RING_SHADOW_TEMPLE, .keys = 5, .has_boss_key = true, .boss_key = BOSS_KEY_SHADOW_TEMPLE },
	{ .folder = "SpiritTemple", .name = "Spirit Temple", .ring = KEY_RING_SPIRIT_TEMPLE, .keys = 5, .has_boss_key = true, .boss_key = BOSS_KEY_SPIRIT_TEMPLE },
	{ .folder = "BottomOfTheWell", .name = "Bottom of the Well", .ring = KEY_RING_WELL, .keys = 3, .has_boss_key = false },
	{ .folder = "GerudoTrainingGround", .name = "Gerudo Training Ground", .ring = KEY_RING_GTG, .keys = 9, .has_boss_key = false },
	{ .folder = "InsideGanonCastle", .name = "Ganon's Castle", .ring = KEY_RING_GANON, .keys = 2, .has_boss_key = false },
};

const usz KEY_DUNGEON_COUNT = KEY_DUNGEONS.len;

<* A key ring or dungeon boss key item, by its item key ("KeyRing_ForestTemple"). *>
struct KeyItem
{
	// index into KEY_DUNGEONS
	usz dungeon;
	bool ring;
}

<* Zig: keyItemOf (null: NOT_A_KEY_ITEM). *>
fn KeyItem? key_item_of(String name)
{
	foreach (usz index, dungeon : KEY_DUNGEONS)
	{
		if (mem::equals(name, dungeon.ring.key())) return { .dungeon = index, .ring = true };
		if (dungeon.has_boss_key && mem::equals(name, dungeon.boss_key.key())) return { .dungeon = index, .ring = false };
	}
	return NOT_A_KEY_ITEM~;
}

<* The index of dungeon `folder` in KEY_DUNGEONS. Zig: keyDungeonIndex (null: NOT_A_KEY_DUNGEON). *>
fn usz? key_dungeon_index(String folder)
{
	foreach (usz index, dungeon : KEY_DUNGEONS) if (mem::equals(dungeon.folder, folder)) return index;
	return NOT_A_KEY_DUNGEON~;
}

// ------------------------------------------------------------------------------------- options

<* Open Forest's choices, as the setting names them ("closed", "closed_deku", "open"). Zig: Options.OpenForest. *>
enum OpenForest : char
{
	CLOSED,
	CLOSED_DEKU,
	OPEN,
}

const String[3] OPEN_FOREST_NAMES = { "closed", "closed_deku", "open" };

<*
 Rainbow Bridge Requirement (its Random is rolled before: settings/randomize), as the setting names them
 ("vanilla", "medallions", ...). Zig: Options.Bridge.
*>
enum Bridge : char
{
	VANILLA,
	MEDALLIONS,
	STONES,
	TOKENS,
	ALL_TOKENS,
	REWARDS,
	EVERYTHING,
}

const String[7] BRIDGE_NAMES = { "vanilla", "medallions", "stones", "tokens", "all_tokens", "rewards", "everything" };

<*
 Generation options the rules depend on (set from the seed's settings before filling). C3 structs have no field
 defaults: start from `default_options()` (Zig: `Options{}`) or `options_from_settings`.
*>
struct Options
{
	bool bag_bombs_no_bracelet;
	OpenForest open_forest;
	bool open_zora;
	bool open_door;
	bool saria_song_ocarina;
	bool dodongo_bag_bombs;
	bool shuffle_ocarinas;
	bool open_dmt;
	bool skip_child_zelda;
	bool skip_ganon_trials;
	Bridge rainbow_bridge;
	// Maps & Compasses Anywhere: maps and compasses are their dungeon's own items (MAP_DUNGEONS)
	bool map_items;
	long bridge_medallions;
	long bridge_tokens;
	bool skip_epona_race;
	// Skip Mask Shop Quest: a new save has the Happy Mask Shop's quest complete, so the shop lends every mask but the
	// Keaton Mask (which still reads the Kakariko gate) from the start.
	bool skip_mask_quest;
	// Starting Age: Adult (or Random that chose adult; the Plan sets it). Adult Link is there from the start, and
	// child Link is one trip to the Temple of Time away: putting the Master Sword back, he walks out of the Temple
	// of Time into Castle Town (and the Kokiri boy at the forest exit is gone, gamedata).
	bool start_adult;
	// Child Link only: adult Link is never reachable, so no adult equipment or adult place counts. The fill's check
	// for the items child Link must find himself (fill.Plan.mustBeFoundAsChild); never set for a seed's logic.
	bool child_only;
	// per KEY_DUNGEONS entry: the dungeon's small keys are its key ring (the Plan sets these: Random Dungeons depends
	// on the seed)
	bool[KEY_DUNGEON_COUNT] key_ring;
	// per KEY_DUNGEONS entry: its boss key is an item of its own (Boss Keys: Any Dungeon / Anywhere)
	bool[KEY_DUNGEON_COUNT] boss_key_item;
	// Swimming Requires Bronze Scale: Link can't swim before the scale line's first copy (the Bronze Scale), so every
	// place the logic counts as needing a swim waits for it (swim), and diving needs one copy more (scale,
	// golden_scale)
	bool swimming_requires_bronze_scale;
	// Climbing Requires the Ladder: Link can't climb (ladders, vines, climbable walls and fences) before he owns the
	// Ladder, so every place the logic counts as needing a climb waits for it (climb)
	bool climbing_requires_ladder;
	// Logic version 0.9.2's dungeon needs (checked against the in-game requirement list): the Slingshot for Dodongo's
	// Cavern and the Spirit Temple, the Longshot for the Gerudo Training Ground, and the Deku Tree's Slingshot chest
	// only with the Slingshot. Off for seeds of an older logic version (the Plan and the checklist set it from the
	// seed's logic version), so their placements and reachable checks stay as they were made; off in Zig's Options{}.
	bool dungeon_needs_0_9_2;
}

<* Zig's `Options{}`: every field at its Zig default. *>
fn Options default_options()
{
	return {
		.bag_bombs_no_bracelet = true,
		.open_forest = CLOSED,
		.saria_song_ocarina = true,
		.rainbow_bridge = VANILLA,
		.bridge_medallions = 6,
		.bridge_tokens = 100,
	};
}

<* Zig: std.meta.stringToEnum(OpenForest, name) orelse .closed. *>
fn OpenForest open_forest_by_name(String name) @private
{
	foreach (usz index, forest_name : OPEN_FOREST_NAMES)
	{
		if (mem::equals(forest_name, name)) return OpenForest::from_ordinal(index);
	}
	return CLOSED;
}

<* Zig: std.meta.stringToEnum(Bridge, name) orelse .vanilla. *>
fn Bridge bridge_by_name(String name) @private
{
	foreach (usz index, bridge_name : BRIDGE_NAMES)
	{
		if (mem::equals(bridge_name, name)) return Bridge::from_ordinal(index);
	}
	return VANILLA;
}

<* The options of a seed's settings; the fields the settings don't hold keep their defaults. Zig: Options.fromSettings. *>
fn Options options_from_settings(Settings* seed_settings)
{
	Options options = default_options();
	options.bag_bombs_no_bracelet = seed_settings.flag(BAG_BOMBS_NO_BRACELET);
	options.open_forest = open_forest_by_name(seed_settings.choice(OPEN_FOREST));
	options.open_zora = seed_settings.is(OPEN_ZORA, "open");
	options.open_door = seed_settings.is(OPEN_DOOR, "open");
	options.saria_song_ocarina = seed_settings.flag(SARIA_SONG_OCARINA);
	options.dodongo_bag_bombs = seed_settings.flag(DODONGO_BAG_BOMBS);
	options.shuffle_ocarinas = seed_settings.flag(SHUFFLE_OCARINAS);
	options.open_dmt = seed_settings.is(OPEN_DMT, "open");
	options.skip_child_zelda = seed_settings.flag(SKIP_CHILD_ZELDA);
	options.skip_ganon_trials = seed_settings.flag(SKIP_GANON_TRIALS);
	options.rainbow_bridge = bridge_by_name(seed_settings.choice(RAINBOW_BRIDGE));
	options.map_items = seed_settings.is(MAPS_COMPASSES, "anywhere") || seed_settings.is(MAPS_COMPASSES, "anywhere_barren");
	options.bridge_medallions = seed_settings.integer(BRIDGE_MEDALLIONS);
	options.bridge_tokens = seed_settings.integer(BRIDGE_TOKENS);
	options.skip_epona_race = seed_settings.flag(SKIP_EPONA_RACE);
	options.skip_mask_quest = seed_settings.flag(SKIP_MASK_QUEST);
	options.swimming_requires_bronze_scale = seed_settings.flag(HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE);
	options.climbing_requires_ladder = seed_settings.flag(HARDCORE_CLIMBING_REQUIRES_LADDER);
	// this release's logic; the Plan turns it off for a seed of an older logic version (fill.plan_init)
	options.dungeon_needs_0_9_2 = true;
	// start_adult, child_only, key_ring and boss_key_item: the Plan sets them (Zig leaves them at their defaults)
	options.start_adult = false;
	options.child_only = false;
	options.key_ring = {};
	options.boss_key_item = {};
	return options;
}

// ------------------------------------------------------------------------------------- state

<* The derived predicates, cached per State (Python's @rule functions). DERIVED_NAMES[d] is the Zig tag name. *>
enum Derived : char
{
	DEKU_DONE,
	CHILD_OUT,
	ADULT,
	EPONA,
	HF_CHILD,
	ZELDA_MET,
	DMT_CHILD,
	DMC_CHILD,
	DMC_ADULT,
	ZR_CHILD,
	ZR_ADULT,
	ZD_CHILD,
	ZD_ADULT,
	SFM_ADULT,
	ZF_CHILD,
	ZF_ADULT,
	GV_ADULT,
	GF_ADULT,
	CARD,
	WASTELAND,
	COLOSSUS_CHILD,
	COLOSSUS_ADULT,
	GORON_TUNIC,
	ZORA_TUNIC,
	DODONGO_DONE,
	JABU_DONE,
	BOTW_DONE,
	FOREST_DONE,
	FIRE_DONE,
	WATER_DONE,
	SHADOW_DONE,
	SPIRIT_DONE,
	ICE_DONE,
	GTG_DONE,
	BRIDGE,
	GANON_DONE,
	GANON_TOWER,
	WIN,
}

const String[38] DERIVED_NAMES = {
	"deku_done", "child_out", "adult", "epona", "hf_child", "zelda_met", "dmt_child", "dmc_child", "dmc_adult",
	"zr_child", "zr_adult", "zd_child", "zd_adult", "sfm_adult", "zf_child", "zf_adult", "gv_adult", "gf_adult", "card",
	"wasteland", "colossus_child", "colossus_adult", "goron_tunic", "zora_tunic", "dodongo_done", "jabu_done",
	"botw_done", "forest_done", "fire_done", "water_done", "shadow_done", "spirit_done", "ice_done", "gtg_done",
	"bridge", "ganon_done", "ganon_tower", "win",
};

const usz DERIVED_COUNT = DERIVED_NAMES.len;

fn String Derived.name(self) => DERIVED_NAMES[self.ordinal];

<* The items the player has, with the derived predicates cached. *>
struct State
{
	ushort[] counts;
	Options* options;
	bool[DERIVED_COUNT] known;
	bool[DERIVED_COUNT] value;
}

<* An empty state for an item table of `item_total` items. Free with `deinit`. *>
fn State new_state(Allocator allocator, usz item_total, Options* options)
{
	return { .counts = alloc::new_array(allocator, ushort, (sz)item_total), .options = options };
}

fn void State.deinit(&self, Allocator allocator)
{
	alloc::free(allocator, self.counts.ptr);
	self.counts = {};
}

<* A copy with its own counts (the cache starts empty). Free with `deinit`. *>
fn State State.clone(&self, Allocator allocator)
{
	return { .counts = alloc::clone_slice(allocator, self.counts), .options = self.options };
}

<*
 Adds one item; the cached predicates are cleared. Zig's `+= 1` traps when a count passes 65535 (unreachable: no item
 table holds that many copies); here it would wrap.
*>
fn void State.add(&self, ItemId item)
{
	if (item < self.counts.len) self.counts[item] += 1;
	self.clear_cache();
}

<* Adds one item without clearing the cache (a sweep adds a whole sphere, then clears once). *>
fn void State.add_keeping_cache(&self, ItemId item)
{
	if (item < self.counts.len) self.counts[item] += 1;
}

fn void State.clear_cache(&self)
{
	self.known = {};
}

fn ushort State.count(&self, ItemId item) => item < self.counts.len ? self.counts[item] : 0;

fn bool State.has(&self, Item item) => self.count(item.id()) >= 1;

<* Zig: hasN. *>
fn bool State.has_count(&self, Item item, long n) => (long)self.count(item.id()) >= n;

<* A derived predicate, computed once per state (the cache is cleared when items are added). *>
fn bool State.is(&self, Derived derived)
{
	usz index = derived.ordinal;
	if (self.known[index]) return self.value[index];
	// guards against accidental recursion: a rule that reaches itself reads false
	self.known[index] = true;
	self.value[index] = false;
	bool result = eval_derived(self, derived);
	self.value[index] = result;
	return result;
}

// ------------------------------------------------------------------------------------- primitives

<*
 How many tiers of an upgrade line the player owns: the copies of its progressive item plus its tiers owned as items of
 their own (an unshuffled line keeps its vanilla items). Owning n of them counts as owning the line's first n tiers:
 that is what progressive copies hand out, and an unshuffled line is found in the game's own order.
*>
fn long tiers_owned(State* s, Item progressive_item, Item[] tiers) @private
{
	long owned = s.count(progressive_item.id());
	foreach (tier : tiers) owned += s.count(tier.id());
	return owned;
}

fn long bomb_bag_tiers(State* s) => tiers_owned(s, PROGRESSIVE_BOMB_BAG, { BOMB_BAG_SMALL, BOMB_BAG_MEDIUM, BOMB_BAG_LARGE });
fn long hookshot_tiers(State* s) => tiers_owned(s, PROGRESSIVE_HOOKSHOT, { HOOKSHOT, LONGSHOT });
fn long strength_tiers(State* s) => tiers_owned(s, PROGRESSIVE_STRENGTH, { GAUNTLET_GORON, GAUNTLET_SILVER, GAUNTLET_GOLD });
fn long scale_tiers(State* s) => tiers_owned(s, PROGRESSIVE_SCALE, { SCALE_SILVER, SCALE_GOLD });
fn long wallet_tiers(State* s) => tiers_owned(s, PROGRESSIVE_WALLET, { WALLET_MEDIUM, WALLET_LARGE });
fn long ocarina_tiers(State* s) => tiers_owned(s, PROGRESSIVE_OCARINA, { OCARINA_FAIRY, OCARINA_TIME });

fn bool bombs(State* s)
{
	bool bag = bomb_bag_tiers(s) >= 1;
	// Bag bombs are lifted objects in the remake: without the bomb patch they need the Goron Bracelet.
	return bag && (s.options.bag_bombs_no_bracelet || str1(s));
}

<* Bombs in child Link's hands: a bag, and with bag bombs lifted, the Goron Bracelet itself (child_str1). *>
fn bool child_bombs(State* s)
{
	bool bag = bomb_bag_tiers(s) >= 1;
	return bag && (s.options.bag_bombs_no_bracelet || child_str1(s));
}

<* Bombs at `age` (child_bombs for child Link). *>
fn bool bombs_at(State* s, Age age) => age == CHILD ? child_bombs(s) : bombs(s);

fn bool hookshot(State* s) => hookshot_tiers(s) >= 1;
fn bool longshot(State* s) => hookshot_tiers(s) >= 2;
fn bool bow(State* s) => s.has(RANGE_BOW);
fn bool lens(State* s) => s.has(GLASS_TRUTH);
fn bool dins(State* s) => s.has(DIN_FIRE);
<*
 Can Link swim? Always, unless Swimming Requires Bronze Scale is on: then deep water kills him until he owns the
 Bronze Scale, the scale line's first copy. Only Progressive Scale copies count: the game checks the Bronze Scale's
 own flag (generator/swim_check), so a Silver or Gold Scale on its own (never in such a seed's pool: the line makes
 every scale a Progressive Scale) would not let him swim.
*>
fn bool swim(State* s) => !s.options.swimming_requires_bronze_scale || s.has(PROGRESSIVE_SCALE);

<*
 Can Link climb? Always, unless Climbing Requires the Ladder is on: then he can't grab a ladder, vine, climbable wall
 or fence until he owns the Ladder (generator/ladder: the game checks its saved flag).
*>
fn bool climb(State* s) => !s.options.climbing_requires_ladder || s.has(LADDER);

<* The scale line's copies below the Silver Scale: the Bronze Scale with Swimming Requires Bronze Scale. *>
fn long tiers_below_silver_scale(State* s) @private => s.options.swimming_requires_bronze_scale ? 1 : 0;

<* The Silver Scale's dive (or better). *>
fn bool scale(State* s) => scale_tiers(s) >= 1 + tiers_below_silver_scale(s);
<* The Golden Scale's dive. *>
fn bool golden_scale(State* s) => scale_tiers(s) >= 2 + tiers_below_silver_scale(s);

<* The Goron Bracelet, or better (a progressive line's first copy is always the bracelet). *>
fn bool str1(State* s) => strength_tiers(s) >= 1;

<*
 Child Link's strength: the Goron Bracelet itself, or a Progressive Strength copy (the first one is always the
 bracelet). Why not any tier: the Silver and Golden Gauntlets are adult Link's equipment (Armor_Adult_Gauntlet_*), so a
 child holding only those lifts nothing, and with a test plan placing one (or a Gauntlet kept in a big chest) they can
 be found before the bracelet. str1 counting them for a child spot could put the only way to bombs behind a bomb flower
 he can't lift, as the Lost Woods rock once did.
*>
fn bool child_str1(State* s) => s.has(GAUNTLET_GORON) || s.count(Item.PROGRESSIVE_STRENGTH.id()) >= 1;

fn bool str2(State* s) => strength_tiers(s) >= 2;
fn bool str3(State* s) => strength_tiers(s) >= 3;

<* The Adult's Wallet or better: prices above 99 rupees. *>
fn bool adult_wallet(State* s) => wallet_tiers(s) >= 1;

fn bool bottle(State* s)
{
	// Ruto's Letter becomes an empty bottle only when it is delivered (impossible if King Zora starts moved)
	bool letter = s.has(BOTTLE_LETTER) && s.is(ZD_CHILD) && !s.options.open_zora;
	return s.has(BOTTLE) || s.has(BOTTLE_MILK) || letter;
}

fn bool ocarina(State* s)
{
	// vanilla: Saria hands over the Fairy Ocarina when you leave the forest after the Deku Tree
	if (ocarina_tiers(s) >= 1) return true;
	return !s.options.shuffle_ocarinas && s.is(DEKU_DONE);
}

fn bool song(State* s, Item melody) => s.has(melody) && ocarina(s);

<*
 The remake never checks which Spiritual Stones / Medallions you hold: the Door of Time quest counts the three child
 dungeon quests (Get_StoneOf*_IsCompleted_Exp), and the later story follows the sage quests. So the logic follows the
 dungeons too, which keeps shuffled rewards honest.
*>
fn bool stones(State* s) => s.is(DEKU_DONE) && s.is(DODONGO_DONE) && s.is(JABU_DONE);

<*
 The Ocarina of Time scene at the castle moat (DoorOfTime Step03 -> Step05). Zelda teaches the Song of Time with an
 ocarina in hand.
*>
fn bool moat(State* s) => s.is(HF_CHILD) && stones(s) && s.is(ZELDA_MET) && ocarina(s);

<* The Gold Skulltula Tokens in the game (Rainbow Bridge All Gold Skulltula Tokens). *>
const long ALL_TOKENS = 100;

fn bool all_stones(State* s) @private
{
	foreach (stone : CHILD_STONES) if (!s.has(stone)) return false;
	return true;
}

fn bool all_medallions(State* s) @private
{
	foreach (medallion : MEDALLIONS) if (!s.has(medallion)) return false;
	return true;
}

fn bool tokens(State* s, long n) => s.has_count(TOKEN_GOLD, n);

<* The Happy Mask Shop's masks read Npc_Hylia_Soldier_003_GateOpen: Zelda's Letter shown at the gate, or Open DMT. *>
fn bool mask_shop(State* s) => s.options.open_dmt || s.has(ZELDA_LETTER);

<*
 Child Link can borrow the Skull Mask (Deku Theater). Its shelf spot reads only the mask quest
 (HappyMaskShop_HasMask_Skull: SubEvent_MaskSalesman past Step01, which follows the Keaton Mask's sale), so with Skip
 Mask Shop Quest the Market is enough.
*>
fn bool mask_shop_lends_skull_mask(State* s)
{
	if (s.options.skip_mask_quest) return s.is(HF_CHILD);
	return s.is(HF_CHILD) && mask_shop(s);
}

<*
 Child Link can borrow the Mask of Truth (Deku Theater, gossip stone hints). Its shelf spot reads only the mask quest
 (HappyMaskShop_HasMask_Truth: past Step07, all four masks sold), so with Skip Mask Shop Quest the Market is enough.
 Otherwise the quest needs the Kakariko gate (Keaton Mask) and the Skull Kid (Saria's Song); the Graveyard kid and the
 running man need nothing more. An approximation: the logic doesn't model the rupees it takes.
*>
fn bool mask_shop_lends_mask_of_truth(State* s)
{
	if (s.options.skip_mask_quest) return s.is(HF_CHILD);
	return s.is(HF_CHILD) && mask_shop(s) && song(s, MELODY_SARIA_SONG);
}

<* The Giant's Wallet: two tiers of the wallet line. *>
fn bool giant_wallet(State* s) => wallet_tiers(s) >= 2;

<*
 The keys of KEY_DUNGEONS[`index`] when they are items of their own: its key ring and its boss key. Why the whole
 dungeon needs them: the logic has no door-by-door model, so like every other item a dungeon needs, they are expected
 before anything in it (a key ring or boss key is never placed inside its own dungeon then).
*>
fn bool dungeon_keys(State* s, usz index)
{
	KeyDungeon dungeon = KEY_DUNGEONS[index];
	if (s.options.key_ring[index] && !s.has(dungeon.ring)) return false;
	if (s.options.boss_key_item[index])
	{
		if (dungeon.has_boss_key && !s.has(dungeon.boss_key)) return false;
	}
	return true;
}

// ------------------------------------------------------------------------------------- the derived rules

<*
 Works a derived predicate out, without the cache (State.is caches it). Zig: evalDerived (private there; public here
 so the tests can call it as the Zig tests do).
*>
fn bool eval_derived(State* s, Derived derived)
{
	Options* o = s.options;
	switch (derived)
	{
		case DEKU_DONE:
			// the shield is bought in the forest shop; the basement is reached by dropping into its water (swim)
			// (the vine walls up to the upper floors: a climb)
			return s.has(SWORD_KOKIRI) && s.has(RANGE_SLING_SHOT) && swim(s) && climb(s);
		case CHILD_OUT:
			// the exit blocker stays until Gohma
			return o.open_forest != CLOSED || o.start_adult || s.is(DEKU_DONE);
		case ADULT:
			// the fill's child-only check (Options.child_only)
			if (o.child_only) return false;
			// Starting Age: Adult
			if (o.start_adult) return true;
			// Door of Time starts open
			if (o.open_door) return s.is(HF_CHILD);
			// The altar reacts to the Song of Time once the moat scene is done; nothing checks which ocarina plays it.
			// The game doesn't read the stone items; the logic still puts all three within child reach so they are in
			// hand before the door, as in the original.
			foreach (stone : CHILD_STONES) if (!s.has(stone)) return false;
			return moat(s) && song(s, MELODY_TIME_SONG);
		case EPONA:
			// Ingo's race needs the Get_Epona quest past ReadyForGetEponaSong, which only child Malon's song scene
			// does; then Epona's Song as adult. Skip Epona Race: the song alone.
			return s.is(ADULT) && song(s, MELODY_EPONA_SONG) && (o.skip_epona_race || (s.is(HF_CHILD) && ocarina(s)));
		case HF_CHILD:
			return s.is(CHILD_OUT);
		case ZELDA_MET:
			// the child path to Zelda's courtyard goes through the castle moat (a swim)
			return o.skip_child_zelda || (s.is(HF_CHILD) && s.has(WEIRD_EGG) && swim(s));
		case DMT_CHILD:
			// the Kakariko gate
			return s.is(HF_CHILD) && (o.open_dmt || s.has(ZELDA_LETTER));
		case DMC_CHILD:
			return s.is(DMT_CHILD) && child_bombs(s);
		case DMC_ADULT:
			return s.is(ADULT) && (bombs(s) || s.has(HAMMER));
		case ZR_CHILD:
			return s.is(HF_CHILD) && child_bombs(s);
		case ZD_CHILD:
			return s.is(ZR_CHILD) && song(s, MELODY_ZELDA_LULLABY);
		case ZR_ADULT:
			// Adult Link into Zora's River: the boulder at the river mouth only breaks with bombs or the Hammer (the
			// remake has no hop past it), else the Lost Woods underwater shortcut with a scale or the Iron Boots
			// (OotrR "ZR Front -> Zora River", "Lost Woods -> Zora River").
			// (Swimming Requires Bronze Scale: the shortcut is a swim with the Iron Boots too)
			return s.is(ADULT) && (bombs(s) || s.has(HAMMER) || scale(s) || (s.has(HEAVY_BOOT) && swim(s)));
		case ZD_ADULT:
			return s.is(ZR_ADULT) && song(s, MELODY_ZELDA_LULLABY);
		case SFM_ADULT:
			// Adult Link past Mido to the meadow: Saria's Song, or the Minuet of Forest's warp (OotrR "LW Beyond Mido").
			return s.is(ADULT) && (song(s, MELODY_SARIA_SONG) || song(s, MELODY_FOREST_MINUET));
		case ZF_CHILD:
			return s.is(ZD_CHILD) && (o.open_zora || s.has(BOTTLE_LETTER));
		case ZF_ADULT:
			// King Zora moved
			return s.is(ZD_ADULT) && (o.open_zora || s.is(ZF_CHILD));
		case GV_ADULT:
			return s.is(ADULT) && (longshot(s) || s.is(EPONA));
		case GF_ADULT:
			return s.is(GV_ADULT);
		case CARD:
			return s.has(TOKEN_GERUDO);
		case WASTELAND:
			// (the gate's guard stands on top of its tower, up a ladder: a climb)
			return s.is(GF_ADULT) && s.is(CARD) && lens(s) && (s.has(HOVER_BOOT) || longshot(s)) && climb(s);
		case COLOSSUS_CHILD:
			return song(s, MELODY_SPIRIT_REQUIEM);
		case COLOSSUS_ADULT:
			return s.is(ADULT) && (s.is(WASTELAND) || song(s, MELODY_SPIRIT_REQUIEM));
		case GORON_TUNIC:
			return s.is(ADULT) && (bombs(s) || bow(s) || adult_wallet(s));
		case ZORA_TUNIC:
			return s.is(ZD_ADULT) && ((s.is(ZF_ADULT) && bottle(s)) || giant_wallet(s));

		// ---- dungeons ("done" = the whole dungeon)
		case DODONGO_DONE:
			// The entrance boulder only reacts to the special bomb flower next to it (Goron Bracelet), unless the
			// bag-bomb patch is on; inside, bombs or bomb flowers both work.
			// a child dungeon in the logic: child Link's bracelet and bombs
			bool entry = child_str1(s) || (o.dodongo_bag_bombs && child_bombs(s));
			// King Dodongo is beaten with bombs thrown into his mouth (OotrR and Clawshot: has_explosives), so a Bomb
			// Bag is needed before the dungeon, not only the bracelet that opens it
			// (its ladders: a climb)
			// and the Slingshot (0.9.2, the in-game requirement list: without it, a 250-seed check found it inside
			// the cavern or behind adult spots in 19 seeds)
			return s.is(DMT_CHILD) && entry && child_bombs(s) && climb(s) && (!o.dungeon_needs_0_9_2 || s.has(RANGE_SLING_SHOT));
		case JABU_DONE:
			// (its climbable walls: a climb)
			return s.is(ZF_CHILD) && bottle(s) && s.has(BOOMERANG) && swim(s) && climb(s);
		// What each dungeon needs somewhere inside, checked against OotrR and Clawshot (0.8.8 logic audit). Why a
		// dungeon needs all of it: the logic has no room-by-room model, so every location in it waits for the lot.
		// Climbing Requires the Ladder: every dungeon whose stage holds a ladder, a climbable vine or wall
		// (region_needs_climb's list) needs a climb; the Water Temple, the Ice Cavern and Ganon's Castle hold none.
		case BOTW_DONE:
			// * Bottom of the Well: Zelda's Lullaby drains the water (the Lens of Truth chest and the underwater
			//   chests) and the Kokiri Sword beats Dead Hand.
			return s.is(HF_CHILD) && song(s, MELODY_STORM_SONG) && lens(s) && child_bombs(s)
				&& song(s, MELODY_ZELDA_LULLABY) && s.has(SWORD_KOKIRI) && dungeon_keys(s, 5) && swim(s) && climb(s);
		case FOREST_DONE:
			// * Forest: the Goron Bracelet pushes the blocks of the Bow room and the straightened hall to the boss.
			// (the courtyard wells: a swim)
			// (the courtyards' vines and the ladder: a climb)
			return s.is(SFM_ADULT) && hookshot(s) && bow(s) && str1(s) && dungeon_keys(s, 0) && swim(s) && climb(s);
		case FIRE_DONE:
			// * Fire: the Goron Bracelet for the boulder maze.
			return s.is(DMC_ADULT) && s.is(GORON_TUNIC) && s.has(HAMMER) && bombs(s) && hookshot(s)
				&& bow(s) && song(s, MELODY_TIME_SONG) && str1(s) && dungeon_keys(s, 1) && climb(s);
		case WATER_DONE:
			// * Water: the Goron Bracelet (dragon statue, central bow target, boss key room) and bombs or the Hammer
			//   (the cracked wall chest, the south basement).
			return s.is(ADULT) && s.has(HEAVY_BOOT) && s.is(ZORA_TUNIC) && song(s, MELODY_ZELDA_LULLABY)
				&& longshot(s) && bow(s) && song(s, MELODY_TIME_SONG) && str1(s) && (bombs(s) || s.has(HAMMER))
				&& dungeon_keys(s, 2) && swim(s);
		case SHADOW_DONE:
			// * Shadow: the Goron Bracelet (the falling spikes chests) and the Bow before the boss (OotrR; Clawshot
			//   names bombs there, so both).
			return s.is(ADULT) && song(s, MELODY_SHADOW_NOCTURNE) && dins(s) && lens(s) && s.has(HOVER_BOOT)
				&& hookshot(s) && bombs(s) && song(s, MELODY_ZELDA_LULLABY) && str1(s) && bow(s) && dungeon_keys(s, 3)
				&& swim(s) && climb(s);
		case SPIRIT_DONE:
			// * Spirit: Zelda's Lullaby (the boss key chest, the statue room and compass chests).
			// (0.9.2: and child Link's Slingshot for the child side, as in the in-game list)
			return s.is(COLOSSUS_ADULT) && song(s, MELODY_SPIRIT_REQUIEM) && str2(s) && hookshot(s) && bombs(s)
				&& lens(s) && s.has(SHIELD_MIRROR) && bow(s) && s.has(BOOMERANG) && song(s, MELODY_ZELDA_LULLABY)
				&& dungeon_keys(s, 4) && climb(s) && (!o.dungeon_needs_0_9_2 || s.has(RANGE_SLING_SHOT));
		case ICE_DONE:
			// * Ice Cavern: the remake's block puzzle chest needs the Song of Time.
			return s.is(ZF_ADULT) && bottle(s) && song(s, MELODY_TIME_SONG) && swim(s);
		case GTG_DONE:
			// * Gerudo Training Ground: the Zora Tunic for the underwater room; the Longshot, not just the Hookshot
			//   (0.9.2, the in-game list: the Hookshot alone let the second copy lie inside it)
			return s.is(GF_ADULT) && s.is(CARD) && bow(s) && (o.dungeon_needs_0_9_2 ? longshot(s) : hookshot(s)) && lens(s) && s.has(HEAVY_BOOT)
				&& s.has(HAMMER) && str2(s) && song(s, MELODY_TIME_SONG) && bombs(s) && s.is(ZORA_TUNIC)
				&& dungeon_keys(s, 6) && swim(s) && climb(s);

		case BRIDGE:
			// The rainbow bridge (Rainbow Bridge Requirement). Every option also needs the Bow and the Light Arrows:
			// the bridge checks them in the game too (gamedata.rainbowBridge), and Ganon needs them.
			bool need;
			switch (o.rainbow_bridge)
			{
				case Bridge.MEDALLIONS:
					long owned_medallions = 0;
					foreach (medallion : MEDALLIONS)
					{
						if (s.has(medallion)) owned_medallions += 1;
					}
					need = owned_medallions >= o.bridge_medallions;
				case STONES:
					// the items themselves (IsGet), not the dungeon quests
					need = all_stones(s);
				case TOKENS:
					need = tokens(s, o.bridge_tokens);
				case ALL_TOKENS:
					need = tokens(s, ALL_TOKENS);
				case REWARDS:
					need = all_medallions(s) && all_stones(s);
				case EVERYTHING:
					need = all_medallions(s) && all_stones(s) && tokens(s, ALL_TOKENS);
				case VANILLA:
					// vanilla: Zelda's Light Arrows scene (the two sage quests)
					need = s.is(SHADOW_DONE) && s.is(SPIRIT_DONE);
			}
			return s.is(ADULT) && need && bow(s) && s.has(ARROW_LIGHT);
		case GANON_DONE:
			// the Fire Trial needs the Goron Tunic and the Longshot (OotrR, Clawshot)
			return s.is(BRIDGE) && hookshot(s) && lens(s) && s.has(HAMMER) && str3(s) && s.has(HOVER_BOOT)
				&& bombs(s) && s.has(ARROW_FIRE) && s.has(ARROW_LIGHT) && bow(s) && bottle(s) && s.has(SHIELD_MIRROR)
				&& song(s, MELODY_ZELDA_LULLABY) && song(s, MELODY_TIME_SONG) && s.is(GORON_TUNIC) && longshot(s)
				&& dungeon_keys(s, 7);
		case GANON_TOWER:
			// Skip Ganon's Trials: the tower is open; Ganondorf needs the Light Arrows (the Master Sword comes with
			// adult)
			if (o.skip_ganon_trials) return s.is(BRIDGE) && bow(s) && s.has(ARROW_LIGHT);
			return s.is(GANON_DONE);
		case WIN:
			return s.is(GANON_TOWER);
	}
}

// ------------------------------------------------------------------------------------- overworld regions

<* Overworld regions (stage folders) with their own access rules. REGION_NAMES[r] is the folder ("HountedWasteland"). *>
enum Region : char
{
	KOKIRI_FOREST,
	LOST_WOOD,
	SACRED_FOREST_MEADOW,
	HYRULE_FIELD,
	MARKET,
	HYRULE_CASTLE,
	KAKARIKO_VILLAGE,
	GRAVEYARD,
	DEATH_MOUNTAIN_TRAIL,
	DEATH_MOUNTAIN_CRATER,
	GORON_CITY,
	ZORA_RIVER,
	ZORA_DOMAIN,
	ZORA_FOUNTAIN,
	GERUDO_VALLEY,
	GERUDO_FORTRESS,
	HOUNTED_WASTELAND,
	DESERT_COLOSSUS,
}

const String[18] REGION_NAMES = {
	"KokiriForest", "LostWood", "SacredForestMeadow", "HyruleField", "Market", "HyruleCastle", "KakarikoVillage",
	"Graveyard", "DeathMountainTrail", "DeathMountainCrater", "GoronCity", "ZoraRiver", "ZoraDomain", "ZoraFountain",
	"GerudoValley", "GerudoFortress", "HountedWasteland", "DesertColossus",
};

fn String Region.name(self) => REGION_NAMES[self.ordinal];

enum Age : char
{
	CHILD,
	ADULT,
}

<* The region of stage folder `name`. Zig: regionByName (null: UNKNOWN_REGION). *>
fn Region? region_by_name(String name)
{
	foreach (usz index, region_name : REGION_NAMES)
	{
		if (mem::equals(region_name, name)) return Region::from_ordinal(index);
	}
	return UNKNOWN_REGION~;
}

<* Can Link reach `region` at `age`? *>
fn bool region_access(State* s, Region region, Age age)
{
	if (age == ADULT)
	{
		switch (region)
		{
			case DEATH_MOUNTAIN_CRATER: return s.is(DMC_ADULT);
			case SACRED_FOREST_MEADOW: return s.is(SFM_ADULT);
			case ZORA_RIVER: return s.is(ZR_ADULT);
			case ZORA_DOMAIN: return s.is(ZD_ADULT);
			case ZORA_FOUNTAIN: return s.is(ZF_ADULT);
			case GERUDO_VALLEY: return s.is(GV_ADULT);
			case GERUDO_FORTRESS: return s.is(GF_ADULT);
			case HOUNTED_WASTELAND: return s.is(WASTELAND);
			case DESERT_COLOSSUS: return s.is(COLOSSUS_ADULT);
			default: return s.is(ADULT);
		}
	}
	switch (region)
	{
		case KOKIRI_FOREST:
		case LOST_WOOD:
			return true;
		case SACRED_FOREST_MEADOW:
			return s.has(SWORD_KOKIRI);
		case HYRULE_FIELD:
		case MARKET:
		case HYRULE_CASTLE:
		case KAKARIKO_VILLAGE:
		case GRAVEYARD:
		case GERUDO_VALLEY:
		case GERUDO_FORTRESS:
			return s.is(HF_CHILD);
		case DEATH_MOUNTAIN_TRAIL:
		case GORON_CITY:
			return s.is(DMT_CHILD);
		case DEATH_MOUNTAIN_CRATER: return s.is(DMC_CHILD);
		case ZORA_RIVER: return s.is(ZR_CHILD);
		case ZORA_DOMAIN: return s.is(ZD_CHILD);
		case ZORA_FOUNTAIN: return s.is(ZF_CHILD);
		case HOUNTED_WASTELAND: return false;
		case DESERT_COLOSSUS: return s.is(COLOSSUS_CHILD);
	}
}

<*
 The regions whose every check the logic counts as needing a swim with Swimming Requires Bronze Scale: they have
 deep water Link may have to cross or dive into, and the logic doesn't know each spot's place. Hyrule Field (Lake
 Hylia) already asks for the Silver Scale's dive (region_extra).
*>
fn bool region_needs_swim(Region region)
{
	switch (region)
	{
		case KOKIRI_FOREST:
		case LOST_WOOD:
		case HYRULE_CASTLE:
		case KAKARIKO_VILLAGE:
		case ZORA_RIVER:
		case ZORA_DOMAIN:
		case ZORA_FOUNTAIN:
		case GERUDO_VALLEY:
			return true;
		default:
			return false;
	}
}

<*
 The regions whose every check the logic counts as needing a climb with Climbing Requires the Ladder: their stages
 hold ladders, climbable vines or walls (Banc: Land_*_Ladder_*, Land_*IvyClimbable*, Land_*_Vine_*,
 FldObj_AirWall_ClimbPlayer), and the logic doesn't know each spot's place. A climbable wall that is part of a
 stage's own ground (Death Mountain Trail's, for one) isn't listed in the stage, so it isn't counted.
*>
fn bool region_needs_climb(Region region)
{
	switch (region)
	{
		case KOKIRI_FOREST:
		case LOST_WOOD:
		case HYRULE_CASTLE:
		case KAKARIKO_VILLAGE:
		case ZORA_RIVER:
		case ZORA_FOUNTAIN:
		case GERUDO_FORTRESS:
		case HOUNTED_WASTELAND:
			return true;
		default:
			return false;
	}
}

<* The extra requirement of a region's grottos and hidden spots at `age`. *>
fn bool region_extra(State* s, Region region, Age age)
{
	if (region_needs_swim(region) && !swim(s)) return false;
	if (region_needs_climb(region) && !climb(s)) return false;
	bool child = age == CHILD;
	switch (region)
	{
		case KOKIRI_FOREST:
			return bombs_at(s, age) && song(s, MELODY_STORM_SONG);
		case LOST_WOOD:
		case SACRED_FOREST_MEADOW:
		case HYRULE_CASTLE:
		case DEATH_MOUNTAIN_TRAIL:
			return bombs_at(s, age);
		case HYRULE_FIELD:
			return bombs_at(s, age) && scale(s) && (child || hookshot(s));
		case MARKET:
		case ZORA_DOMAIN:
		case HOUNTED_WASTELAND:
			return true;
		case KAKARIKO_VILLAGE:
			return bombs_at(s, age) && (child || hookshot(s));
		case GRAVEYARD:
			return bombs_at(s, age) && song(s, MELODY_SUN_SONG) && song(s, MELODY_ZELDA_LULLABY);
		case DEATH_MOUNTAIN_CRATER:
			return bombs_at(s, age) && (child || (s.is(GORON_TUNIC) && hookshot(s)));
		case GORON_CITY:
			return bombs_at(s, age) && (child || str2(s));
		case ZORA_RIVER:
			return bombs_at(s, age) && (child || s.has(HOVER_BOOT));
		case ZORA_FOUNTAIN:
			return child ? scale(s) : s.has(HEAVY_BOOT);
		case GERUDO_VALLEY:
			return bombs_at(s, age) && (child ? scale(s) : (s.has(HAMMER) && hookshot(s)));
		case GERUDO_FORTRESS:
			// the fortress's spots are adult Link's (the Hookshot); child Link has none there
			return !child && hookshot(s) && s.is(CARD);
		case DESERT_COLOSSUS:
			return bombs_at(s, age) && (child || longshot(s));
	}
}

// ------------------------------------------------------------------------------------- locations with their own rule

<*
 Locations with their own rule (events and special freestanding items): the curated rule keys. SPECIAL_NAMES[k] is the
 Zig tag name. SONG_IMPA ...: with Skip Child Zelda, Impa's song, Zelda's and Malon's items are owned from the start
 (zelda_met is true). DEKU_DONE ... SPIRIT_DONE: rule keys that name a derived rule directly (the dungeon rewards).
*>
enum Special : char
{
	SONG_IMPA,
	SONG_MALON,
	SONG_SARIA,
	SONG_TOMB,
	SONG_WINDMILL,
	SONG_OOT,
	OOT_GIFT,
	SONG_MINUET,
	SONG_BOLERO,
	SONG_SERENADE,
	SONG_NOCTURNE,
	SONG_REQUIEM,
	SONG_PRELUDE,
	ADULT,
	FAIRY_DMT,
	FAIRY_DMC,
	FAIRY_OGC,
	FAIRY_HC,
	FAIRY_ZF,
	FAIRY_COLOSSUS,
	HC_CHILD,
	ZELDA,
	DARUNIA,
	ZD_CHILD,
	ROLLING_GORON,
	LW_TARGET,
	MARKET_GALLERY,
	KAK_GALLERY,
	BOWLING,
	GERUDO_CARD,
	LIGHT_ARROWS,
	KAK_CHILD,
	LLR_CHILD,
	BIGGORON,
	BIG_POES,
	FISHING_CHILD,
	FISHING_ADULT,
	LAB_DIVE,
	FROGS,
	GRAVEYARD_CHILD,
	GRAVEYARD_ADULT,
	SKULL_KID,
	MEMORY_GAME,
	KAK_ADULT_HOOK,
	MARKET_CHILD,
	HBA,
	TOKENS10,
	TOKENS20,
	TOKENS30,
	TOKENS40,
	TOKENS50,
	FIRE_ARROWS,
	SHOP_KOKIRI,
	SHOP_GORON,
	SHOP_ZORA,
	SHOP_BOMBCHU,
	SHOP_MARKET,
	SHOP_KAKARIKO,
	THEATER_SKULL,
	THEATER_TRUTH,
	SCRUB_LW_BRIDGE,
	SCRUB_LW_NUTS,
	SCRUB_HF,
	SCRUB_DMC,
	RUTOS_LETTER,
	DEKU_DONE,
	DODONGO_DONE,
	JABU_DONE,
	FOREST_DONE,
	FIRE_DONE,
	WATER_DONE,
	SHADOW_DONE,
	SPIRIT_DONE,
}

const String[73] SPECIAL_NAMES = {
	"song_impa", "song_malon", "song_saria", "song_tomb", "song_windmill", "song_oot", "oot_gift", "song_minuet",
	"song_bolero", "song_serenade", "song_nocturne", "song_requiem", "song_prelude", "adult", "fairy_dmt", "fairy_dmc",
	"fairy_ogc", "fairy_hc", "fairy_zf", "fairy_colossus", "hc_child", "zelda", "darunia", "zd_child", "rolling_goron",
	"lw_target", "market_gallery", "kak_gallery", "bowling", "gerudo_card", "light_arrows", "kak_child", "llr_child",
	"biggoron", "big_poes", "fishing_child", "fishing_adult", "lab_dive", "frogs", "graveyard_child", "graveyard_adult",
	"skull_kid", "memory_game", "kak_adult_hook", "market_child", "hba", "tokens10", "tokens20", "tokens30", "tokens40",
	"tokens50", "fire_arrows", "shop_kokiri", "shop_goron", "shop_zora", "shop_bombchu", "shop_market", "shop_kakariko",
	"theater_skull", "theater_truth", "scrub_lw_bridge", "scrub_lw_nuts", "scrub_hf", "scrub_dmc", "rutos_letter",
	"deku_done", "dodongo_done", "jabu_done", "forest_done", "fire_done", "water_done", "shadow_done", "spirit_done",
};

fn String Special.name(self) => SPECIAL_NAMES[self.ordinal];

fn bool special(State* s, Special key)
{
	switch (key)
	{
		case SONG_IMPA: return s.is(ZELDA_MET);
		case SONG_MALON: return s.is(HF_CHILD) && ocarina(s);
		case SONG_SARIA:
			// Sacred Forest Meadow (child, needs the sword) with an ocarina; meeting Zelda only without the setting
			return s.has(SWORD_KOKIRI) && ocarina(s) && (s.options.saria_song_ocarina || s.is(ZELDA_MET));
		case SONG_TOMB: return s.is(HF_CHILD) && song(s, MELODY_ZELDA_LULLABY);
		case SONG_WINDMILL: return s.is(ADULT) && ocarina(s);
		case SONG_OOT:
		case OOT_GIFT:
			// the Ocarina of Time is thrown at the moat in the same scene as the song
			return moat(s);
		case SONG_MINUET:
			// Sheik teaches it in the meadow
			return s.is(SFM_ADULT);
		case SONG_BOLERO: return s.is(DMC_ADULT);
		case SONG_SERENADE: return s.is(ICE_DONE);
		case SONG_NOCTURNE: return s.is(ADULT) && s.is(FOREST_DONE) && s.is(FIRE_DONE) && s.is(WATER_DONE);
		case SONG_REQUIEM: return s.is(ADULT) && s.is(WASTELAND);
		case SONG_PRELUDE: return s.is(ADULT) && s.is(FOREST_DONE);
		case ADULT: return s.is(ADULT);
		case FAIRY_DMT:
			return ((s.is(DMT_CHILD) && child_bombs(s)) || (s.is(ADULT) && bombs(s))) && song(s, MELODY_ZELDA_LULLABY);
		case FAIRY_DMC: return s.is(DMC_ADULT) && s.has(HAMMER) && song(s, MELODY_ZELDA_LULLABY);
		case FAIRY_OGC: return s.is(ADULT) && str3(s) && song(s, MELODY_ZELDA_LULLABY);
		case FAIRY_HC: return s.is(HF_CHILD) && child_bombs(s) && song(s, MELODY_ZELDA_LULLABY);
		case FAIRY_ZF: return s.is(ZF_CHILD) && child_bombs(s) && song(s, MELODY_ZELDA_LULLABY);
		case FAIRY_COLOSSUS: return s.is(COLOSSUS_CHILD) && child_bombs(s) && song(s, MELODY_ZELDA_LULLABY);
		case HC_CHILD: return s.options.skip_child_zelda || s.is(HF_CHILD);
		case ZELDA: return s.is(ZELDA_MET);
		case DARUNIA: return s.is(DMT_CHILD) && song(s, MELODY_ZELDA_LULLABY) && song(s, MELODY_SARIA_SONG);
		// the diving game: Link swims out to dive for the rupees
		case ZD_CHILD: return s.is(ZD_CHILD) && swim(s);
		case ROLLING_GORON:
			// stop him with a bomb as child
			return s.is(DMT_CHILD) && child_bombs(s);
		case LW_TARGET:
			// Deku Scrub targets in the Lost Woods (child)
			return s.has(RANGE_SLING_SHOT);
		case MARKET_GALLERY: return s.is(HF_CHILD) && s.has(RANGE_SLING_SHOT);
		case KAK_GALLERY: return s.is(ADULT) && bow(s);
		case BOWLING: return s.is(HF_CHILD) && child_bombs(s);
		// (the fortress's ladders and vines lead to the cells: a climb)
		case GERUDO_CARD: return s.is(GF_ADULT) && hookshot(s) && climb(s);
		case LIGHT_ARROWS: return s.is(ADULT) && s.is(SHADOW_DONE) && s.is(SPIRIT_DONE);
		case KAK_CHILD:
			// (Anju's cuccos: one waits up a ladder; Kakariko counts as a climb)
			return s.is(HF_CHILD) && climb(s);
		case LLR_CHILD:
		case FISHING_CHILD:
		case GRAVEYARD_CHILD:
		case MARKET_CHILD:
			return s.is(HF_CHILD);
		case BIGGORON:
			// the whole adult trade sequence: Kakariko, Lost Woods, Kokiri Forest, the Gerudo Valley carpenter, the
			// Death Mountain summit, King Zora and the Lake Hylia lab (its timers can be done on foot)
			return s.is(ADULT) && s.is(GV_ADULT) && s.is(ZD_ADULT);
		case BIG_POES:
			// ten Big Poes in Hyrule Field, on horseback
			return s.is(EPONA) && bow(s) && bottle(s);
		case FISHING_ADULT:
		case GRAVEYARD_ADULT:
			return s.is(ADULT);
		case LAB_DIVE: return s.is(HF_CHILD) && golden_scale(s);
		case FROGS:
			// (the frogs sit in the river: counted as a swim, like the rest of Zora's River)
			return s.is(ZR_CHILD) && swim(s) && song(s, MELODY_ZELDA_LULLABY) && song(s, MELODY_EPONA_SONG)
				&& song(s, MELODY_SARIA_SONG) && song(s, MELODY_SUN_SONG) && song(s, MELODY_TIME_SONG)
				&& song(s, MELODY_STORM_SONG);
		case SKULL_KID: return song(s, MELODY_SARIA_SONG);
		case MEMORY_GAME: return ocarina(s);
		case KAK_ADULT_HOOK: return s.is(ADULT) && hookshot(s);
		case HBA: return s.is(GF_ADULT) && s.is(CARD) && s.is(EPONA) && bow(s);
		case TOKENS10: return s.is(HF_CHILD) && tokens(s, 10);
		case TOKENS20: return s.is(HF_CHILD) && tokens(s, 20);
		case TOKENS30: return s.is(HF_CHILD) && tokens(s, 30);
		case TOKENS40: return s.is(HF_CHILD) && tokens(s, 40);
		case TOKENS50: return s.is(HF_CHILD) && tokens(s, 50);
		case FIRE_ARROWS: return s.is(ADULT) && bow(s) && s.is(WATER_DONE);
		case SHOP_KOKIRI: return true;
		case SHOP_GORON: return s.is(DMT_CHILD) || s.is(ADULT);
		case SHOP_ZORA: return s.is(ZD_CHILD) || s.is(ZD_ADULT);
		case SHOP_BOMBCHU: return s.is(HF_CHILD);
		case SHOP_MARKET:
			// the Market shops are in the child Market only
			return s.is(HF_CHILD);
		case SHOP_KAKARIKO:
			// Kakariko's bazaar and potion shop are in the adult files only
			return s.is(ADULT);
		// Deku Theater: showing the Skull Mask / the Mask of Truth. The logic doesn't model the mask quest; the masks
		// need Zelda's Letter at the Kakariko gate (Happy Mask Shop), the Mask of Truth also the Skull Kid (Saria's
		// Song) and the Graveyard. With Open Death Mountain the gate flag is already set, so no letter is needed.
		// Skip Mask Shop Quest lends both from the start.
		case THEATER_SKULL: return mask_shop_lends_skull_mask(s);
		case THEATER_TRUTH: return mask_shop_lends_mask_of_truth(s);
		case SCRUB_LW_BRIDGE:
			// one-time Business Scrubs (the generator adds the wallet when the price is above the child wallet)
			return true;
		case SCRUB_LW_NUTS:
			// Both grottos are under a cracked rock: bombs, or the Megaton Hammer, which only adult Link can swing (a
			// child-reachable Hammer once let a seed hide its only Bomb Bag under the Lost Woods rock)
			return child_bombs(s) || (s.is(ADULT) && (bombs(s) || s.has(HAMMER)));
		case SCRUB_HF:
			// The remake's Hyrule Field scrub only sells for a password (Enemy_Scrub_Business_Common:
			// HaveReadHrlField_Note07, Enemy_Scrub_Business_Secret_*), written on a Fairy Thought outside that adult
			// Link reads; then child Link buys it (guides). Not confirmed which ages can buy, so the rule asks for
			// both, which works either way.
			return s.is(ADULT) && s.is(HF_CHILD) && child_bombs(s);
		case SCRUB_DMC:
			// child crater only
			return s.is(DMC_CHILD);
		case RUTOS_LETTER: return s.is(HF_CHILD) && scale(s);
		case DEKU_DONE: return s.is(DEKU_DONE);
		case DODONGO_DONE: return s.is(DODONGO_DONE);
		case JABU_DONE: return s.is(JABU_DONE);
		case FOREST_DONE: return s.is(FOREST_DONE);
		case FIRE_DONE: return s.is(FIRE_DONE);
		case WATER_DONE: return s.is(WATER_DONE);
		case SHADOW_DONE: return s.is(SHADOW_DONE);
		case SPIRIT_DONE: return s.is(SPIRIT_DONE);
	}
}

struct DungeonRuleEntry @private
{
	String name;
	Derived rule;
}

const DungeonRuleEntry[13] DUNGEON_RULES @private = {
	{ "InsideTheDekuTree", DEKU_DONE }, { "DodongoCavern", DODONGO_DONE },
	{ "InsideJabuJabuBelly", JABU_DONE }, { "BottomOfTheWell", BOTW_DONE },
	{ "ForestTemple", FOREST_DONE }, { "FireTemple", FIRE_DONE },
	{ "WaterTemple", WATER_DONE }, { "ShadowTemple", SHADOW_DONE },
	{ "SpiritTemple", SPIRIT_DONE }, { "IceCavern", ICE_DONE },
	{ "GerudoTrainingGround", GTG_DONE }, { "InsideGanonCastle", GANON_DONE },
	{ "GanonCastle", GANON_DONE },
};

<* The rule each dungeon's locations follow (the whole dungeon). Zig: dungeonRule (null: NO_DUNGEON_RULE). *>
fn Derived? dungeon_rule(String dungeon)
{
	foreach (entry : DUNGEON_RULES) if (mem::equals(entry.name, dungeon)) return entry.rule;
	return NO_DUNGEON_RULE~;
}

// ------------------------------------------------------------------------------------- location rules

<* What a dungeon Gold Skulltula needs on top of its dungeon. Zig: LocationRule.GsTool. *>
enum GsTool : char
{
	NONE,
	BOOMERANG,
	HOOKSHOT,
}

<* Zig: LocationRule.dungeon's payload. *>
struct DungeonLocation
{
	Derived done;
	GsTool gs;
	<* a grass bush (Grass Patch Shuffle): something that cuts it (can_cut_grass_at, child Link's: the bushes stand in
	   child dungeons) *>
	bool needs_grass_cutter;
}

<* Zig: LocationRule.FountainFairy. *>
struct FountainFairyLocation
{
	FairyFountain fountain;
	bool child;
	bool adult;
}

<* Zig: LocationRule.Overworld (`in_storms_grotto` and `needs_lens` default to false: zero them). *>
struct OverworldLocation
{
	Region region;
	bool child;
	bool adult;
	// the Kokiri Sword chest and the Navi tutorial chest: free once the region is reached
	bool kf_free;
	bool is_gs;
	// a Gold Skulltula in magic bean soil (child needs a bottle of bugs)
	bool bean_gs;
	// a spot inside a grotto whose cover only the Song of Storms lifts
	bool in_storms_grotto;
	// an invisible chest (Obj_TBox_GlassTruth): only the Lens of Truth shows it
	bool needs_lens;
	// a grass bush (Grass Patch Shuffle): something that cuts it at the age (can_cut_grass_at)
	bool needs_grass_cutter;
	// a cow (Cowsanity): it gives its item for Epona's Song, played on an ocarina
	bool needs_epona_song;
	// the cow in Link's house (Cowsanity): it is only there once Malon's horse race record is beaten, on Epona
	bool needs_horse_race;
}

<* Which kind of rule a LocationRule is (Zig: the tag of union(enum) LocationRule). *>
enum LocationRuleKind : char
{
	// a curated rule key (events and special freestanding items)
	SPECIAL,
	// the six blue rupees at the bottom of the Zora's Domain pool
	ZORA_DOMAIN_POOL,
	// the Deku Tree's own Slingshot chest (room 2): its room can't be left without the Slingshot
	DEKU_SLINGSHOT_CHEST,
	// The castle grounds' Gold Skulltula is on the Castle Town side of the rainbow bridge, by the Great Fairy, as in
	// the original game: adult Link only. (Before 0.6.1 it needed all of Ganon's Castle, so 100 tokens could never
	// open a token bridge.)
	ADULT_ONLY,
	// inside a dungeon: the whole dungeon, and for a Gold Skulltula the Boomerang (child dungeon) or a hookshot
	DUNGEON,
	// in the overworld: reach the region at one of the location's ages, then its spot's requirement
	OVERWORLD,
	// a small fairy of an overworld fairy fountain (Shuffle Fountain Fairies): reach its fountain at one of the
	// location's ages (fountain_fairy_reachable)
	FOUNTAIN_FAIRY,
	// Gerudo Valley's chest under the river behind the silver boulder: adult Link lifts the boulder with the Silver
	// Gauntlets and sinks to the chest with the Iron Boots (OotrR "GV Silver Boulder Chest", the team's check sheet)
	GV_SILVER_BOULDER_CHEST,
	// a region the logic doesn't know: never reachable
	NEVER,
}

<*
 A location's rule, worked out once from what it is (world.Location fields). Zig: union(enum) LocationRule; `kind`
 names the payload in use (SPECIAL: `special`, DUNGEON: `dungeon`, OVERWORLD: `overworld`, FOUNTAIN_FAIRY:
 `fountain_fairy`; the other kinds carry none). Build one with the `*_rule` functions below.
*>
struct LocationRule
{
	LocationRuleKind kind;
	union
	{
		Special special;
		DungeonLocation dungeon;
		OverworldLocation overworld;
		FountainFairyLocation fountain_fairy;
	}
}

fn LocationRule special_rule(Special key) => { .kind = SPECIAL, .special = key };
fn LocationRule dungeon_location_rule(Derived done, GsTool gs) => { .kind = DUNGEON, .dungeon = { .done = done, .gs = gs } };
<* A grass bush in a dungeon (Grass Patch Shuffle): the whole dungeon, then something that cuts it. *>
fn LocationRule dungeon_grass_rule(Derived done) => { .kind = DUNGEON, .dungeon = { .done = done, .needs_grass_cutter = true } };
fn LocationRule overworld_rule(OverworldLocation overworld) => { .kind = OVERWORLD, .overworld = overworld };
fn LocationRule fountain_fairy_rule(FairyFountain fountain, bool child, bool adult)
	=> { .kind = FOUNTAIN_FAIRY, .fountain_fairy = { .fountain = fountain, .child = child, .adult = adult } };
<* A rule kind without a payload (ZORA_DOMAIN_POOL, DEKU_SLINGSHOT_CHEST, ADULT_ONLY, GV_SILVER_BOULDER_CHEST, NEVER). *>
fn LocationRule plain_rule(LocationRuleKind kind) => { .kind = kind };

// ------------------------------------------------------------------------------------- the small fairy fountains

<*
 The overworld fairy fountains whose small fairies Shuffle Fountain Fairies makes checks (the Great Fairies' gifts are
 their own setting). The one in Inside Ganon's Castle (the Deku Scrub room) follows its dungeon's rule.
 HYRULE_FIELD: the Hyrule Field fairy grotto; SACRED_FOREST_MEADOW: the meadow's fairy grotto, by its entrance;
 ZORA_RIVER: the Zora's River fairy grotto; GRAVEYARD: the fairy fountain at the back of the Graveyard's Hylian Shield
 grave; DESERT_COLOSSUS: the oasis, which fills with fairies when the Song of Storms is played there.
*>
enum FairyFountain : char
{
	HYRULE_FIELD,
	SACRED_FOREST_MEADOW,
	ZORA_RIVER,
	GRAVEYARD,
	DESERT_COLOSSUS,
}

const String[5] FAIRY_FOUNTAIN_NAMES = {
	"hyrule_field", "sacred_forest_meadow", "zora_river", "graveyard", "desert_colossus",
};

struct FairyFountainEntry @private
{
	String folder;
	FairyFountain fountain;
}

const FairyFountainEntry[5] FAIRY_FOUNTAIN_FOLDERS @private = {
	{ "HyruleField", HYRULE_FIELD },
	{ "SacredForestMeadow", SACRED_FOREST_MEADOW },
	{ "ZoraRiver", ZORA_RIVER },
	{ "Graveyard", GRAVEYARD },
	{ "DesertColossus", DESERT_COLOSSUS },
};

<* The fairy fountain of overworld stage folder `region`. Zig: fairyFountainOf (null: NO_FAIRY_FOUNTAIN). *>
fn FairyFountain? fairy_fountain_of(String region)
{
	foreach (entry : FAIRY_FOUNTAIN_FOLDERS) if (mem::equals(entry.folder, region)) return entry.fountain;
	return NO_FAIRY_FOUNTAIN~;
}

<*
 Something that breaks a grotto's cover rock or a cracked wall at `age`: bombs, or the Megaton Hammer, which only adult
 Link can swing.
*>
fn bool can_blast_or_smash_at(State* s, Age age) @private
{
	return age == CHILD ? child_bombs(s) : (bombs(s) || s.has(HAMMER));
}

<*
 Can Link reach the small fairies of `fountain` at `age`? The rules follow the original game's (OoT randomizer)
 entrances, kept cautious where the remake wasn't checked: the Hyrule Field and Zora's River grottos are under a rock,
 the Graveyard's fountain is behind a cracked wall in the Shield grave, the Sacred Forest Meadow grotto is open, and the
 Colossus oasis fills with fairies after the Song of Storms (DesertColossus_IsStormSongPlayed, its stage's logic module
 creates them).
*>
fn bool fountain_fairy_reachable(State* s, FairyFountain fountain, Age age)
{
	switch (fountain)
	{
		case HYRULE_FIELD: return region_access(s, HYRULE_FIELD, age) && can_blast_or_smash_at(s, age);
		case SACRED_FOREST_MEADOW: return region_access(s, SACRED_FOREST_MEADOW, age);
		case ZORA_RIVER: return region_access(s, ZORA_RIVER, age) && can_blast_or_smash_at(s, age);
		case GRAVEYARD: return region_access(s, GRAVEYARD, age) && can_blast_or_smash_at(s, age);
		case DESERT_COLOSSUS: return region_access(s, DESERT_COLOSSUS, age) && song(s, MELODY_STORM_SONG);
	}
}

<*
 Can Link cut a grass bush at `age` (Grass Patch Shuffle)? Adult Link always holds a sword (the Master Sword); child
 Link needs the Kokiri Sword, or bombs to blow it up. Deku Sticks and the Boomerang cut grass too, but the logic counts
 neither (sticks aren't one of its items; the remake's bushes weren't checked against the Boomerang), so a bush never
 needs them. Lifting a bush breaks it as well, and isn't counted for the same reason.
*>
fn bool can_cut_grass_at(State* s, Age age) => age == ADULT || s.has(SWORD_KOKIRI) || child_bombs(s);

fn bool overworld_check(State* s, OverworldLocation o, Age age) @private
{
	if (!region_access(s, o.region, age)) return false;
	// before kf_free: a bush in the forest still needs something that cuts it
	if (o.needs_grass_cutter && !can_cut_grass_at(s, age)) return false;
	if (o.needs_epona_song && !song(s, MELODY_EPONA_SONG)) return false;
	if (o.needs_horse_race && !s.is(EPONA)) return false;
	if (o.kf_free) return true;
	if (o.in_storms_grotto && !song(s, MELODY_STORM_SONG)) return false;
	if (o.needs_lens && !lens(s)) return false;
	if (o.is_gs)
	{
		if (age == CHILD && !(s.has(BOOMERANG) && child_bombs(s) && (!o.bean_gs || bottle(s)))) return false;
		if (age == ADULT && !(hookshot(s) && bombs(s))) return false;
	}
	return region_extra(s, o.region, age);
}

<* Can a location with rule `rule` be reached in state `s`? *>
fn bool check(State* s, LocationRule rule)
{
	switch (rule.kind)
	{
		case SPECIAL:
			return special(s, rule.special);
		case ZORA_DOMAIN_POOL:
			// They lie in a dry grotto room under Zora's Domain, not in the pool: Clawshot (played) opens its cover
			// with bombs or the Hammer, OotrR with the Song of Storms, so both are asked.
			return song(s, MELODY_STORM_SONG) && swim(s)
				&& ((s.is(ZD_CHILD) && child_bombs(s)) || (s.is(ZD_ADULT) && (bombs(s) || s.has(HAMMER))));
		case DEKU_SLINGSHOT_CHEST:
			// (Climbing Requires the Ladder: up the lobby's vines)
			// The chest's room can't be left without the Slingshot (0.9.2 player report): whatever it holds, Link
			// needs the Slingshot to get back out, so it counts only with the Slingshot (as the rest of the tree).
			return s.has(SWORD_KOKIRI) && climb(s) && (!s.options.dungeon_needs_0_9_2 || s.has(RANGE_SLING_SHOT));
		case ADULT_ONLY:
			return s.is(ADULT);
		case GV_SILVER_BOULDER_CHEST:
			return s.is(GV_ADULT) && str2(s) && s.has(HEAVY_BOOT) && swim(s);
		case DUNGEON:
			if (!s.is(rule.dungeon.done)) return false;
			if (rule.dungeon.needs_grass_cutter && !can_cut_grass_at(s, CHILD)) return false;
			switch (rule.dungeon.gs)
			{
				case NONE: return true;
				case BOOMERANG: return s.has(BOOMERANG);
				case HOOKSHOT: return hookshot(s);
			}
		case OVERWORLD:
			// ages are checked in sorted order ("adult" before "child"), as the Python version did
			OverworldLocation o = rule.overworld;
			return (o.adult && overworld_check(s, o, ADULT)) || (o.child && overworld_check(s, o, CHILD));
		case FOUNTAIN_FAIRY:
			FountainFairyLocation f = rule.fountain_fairy;
			return (f.adult && fountain_fairy_reachable(s, f.fountain, ADULT))
				|| (f.child && fountain_fairy_reachable(s, f.fountain, CHILD));
		case NEVER:
			return false;
	}
}
