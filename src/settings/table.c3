// goggles::settings::table (from src/settings/table.zig, Zig 0.8.9): the setting table, the presets.
//
// Generated once from the Zig table (itself generated from rando/settings.py); edit it here. Every label, option,
// tooltip and preset value is word for word the Zig one. The order of SettingKey is the order of SPECS (a test checks
// it) and the order the window and settings.txt show them in. KEY_NAMES are the Zig tag names: the names in
// user_settings.toml and the settings string.
//
// Zig `Key` is SettingKey (its tags in upper case), `specs` is SPECS, `presets` is PRESETS. Zig fields with defaults
// (options, min, max, from_boolean, changes_game_code, has_own_status_badge) are written out where Zig sets them;
// has_own_status_badge (Zig default true) is written for every setting, since C3 struct fields have no defaults.
module goggles::settings::table;
import goggles::settings::settings;

<* Every setting, in table order (Zig: table.Key). KEY_NAMES[key] is its name. *>
enum SettingKey : char
{
	LOGIC_RULES,
	REACHABLE_LOCATIONS,
	OPEN_FOREST,
	OPEN_DOOR,
	OPEN_ZORA,
	OPEN_DMT,
	STARTING_AGE,
	RAINBOW_BRIDGE,
	BRIDGE_MEDALLIONS,
	BRIDGE_MEDALLIONS_RANDOM,
	BRIDGE_TOKENS,
	BRIDGE_TOKENS_RANDOM,
	SKIP_CHILD_ZELDA,
	SKIP_EPONA_RACE,
	SKIP_MASK_QUEST,
	RANDOMIZE_ENEMIES,
	RANDOMIZE_ENEMY_SIZE,
	SHUFFLE_SONGS,
	SHUFFLE_REWARDS,
	SHUFFLE_OCARINAS,
	SHUFFLE_KOKIRI_SWORD,
	SHUFFLE_WEIRD_EGG,
	SHUFFLE_FREESTANDING,
	SHUFFLE_RUPEES,
	SHUFFLE_HEART_CONTAINERS,
	SHUFFLE_POTS,
	SHUFFLE_DAMPE_DIG_SPOTS,
	SHUFFLE_FOUNTAIN_FAIRIES,
	SHUFFLE_ROCKS,
	SHUFFLE_GRASS,
	SHUFFLE_TREES,
	SHUFFLE_COWS,
	SHUFFLE_NPC,
	SHUFFLE_QUEST,
	SHUFFLE_SCRUBS,
	SCRUB_PRICES,
	SHUFFLE_FAIRIES,
	SHUFFLE_HOUSE,
	TOKENSANITY,
	SHOPSANITY,
	SHOP_PRICES,
	ITEM_POOL,
	REFILL_NEEDS_ITEM,
	CHEST_SIZE_MATCHES,
	ICE_TRAPS,
	ICE_TRAPS_PERCENT_FEWEST,
	ICE_TRAPS_PERCENT_MOST,
	MAPS_COMPASSES,
	SMALL_KEYS,
	KEY_RINGS,
	KEY_RING_FOREST,
	KEY_RING_FIRE,
	KEY_RING_WATER,
	KEY_RING_SHADOW,
	KEY_RING_SPIRIT,
	KEY_RING_WELL,
	KEY_RING_GTG,
	KEY_RING_GANON,
	BOSS_KEYS,
	BARREN_DUNGEONS,
	STARTING_INVENTORY,
	RANDOM_START_ITEMS,
	HINT_DISTRIBUTION,
	GOSSIP_STONES,
	SKIP_CUTSCENES,
	SKIP_STORY_SCENES,
	SKIP_NPC_DIALOGS,
	SKIP_KAEPORA,
	SKIP_OPENING,
	SKIP_DEKU_TALK,
	QUICK_CHESTS,
	BAG_BOMBS_NO_BRACELET,
	DODONGO_BAG_BOMBS,
	GS_ANY_TIME,
	SKIP_GANON_TRIALS,
	SARIA_SONG_OCARINA,
	BUNNY_HOOD_SPEED_BOOST,
	ANJU_ONE_CUCCO,
	BIG_POE_ONE,
	HARDCORE_ONE_HEART_START,
	HARDCORE_SCARCE_HEART_DROPS,
	HARDCORE_LOSE_CONTAINER_PER_HIT,
	HARDCORE_SHIELD_BLOCKS_HALF_DAMAGE,
	HARDCORE_DELETE_SAVE_ON_DEATH,
	HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE,
	HARDCORE_CLIMBING_REQUIRES_LADDER,
	EXCLUDED_LOCATIONS,
	ITEM_RESTRICTIONS,
	TITLE_SUBTITLE,
}

<* The number of settings (Zig: settings.key_count). *>
const usz KEY_COUNT = 89;

<* Each setting's name (Zig: @tagName(key)), indexed by SettingKey. *>
const String[KEY_COUNT] KEY_NAMES = {
	"logic_rules",
	"reachable_locations",
	"open_forest",
	"open_door",
	"open_zora",
	"open_dmt",
	"starting_age",
	"rainbow_bridge",
	"bridge_medallions",
	"bridge_medallions_random",
	"bridge_tokens",
	"bridge_tokens_random",
	"skip_child_zelda",
	"skip_epona_race",
	"skip_mask_quest",
	"randomize_enemies",
	"randomize_enemy_size",
	"shuffle_songs",
	"shuffle_rewards",
	"shuffle_ocarinas",
	"shuffle_kokiri_sword",
	"shuffle_weird_egg",
	"shuffle_freestanding",
	"shuffle_rupees",
	"shuffle_heart_containers",
	"shuffle_pots",
	"shuffle_dampe_dig_spots",
	"shuffle_fountain_fairies",
	"shuffle_rocks",
	"shuffle_grass",
	"shuffle_trees",
	"shuffle_cows",
	"shuffle_npc",
	"shuffle_quest",
	"shuffle_scrubs",
	"scrub_prices",
	"shuffle_fairies",
	"shuffle_house",
	"tokensanity",
	"shopsanity",
	"shop_prices",
	"item_pool",
	"refill_needs_item",
	"chest_size_matches",
	"ice_traps",
	"ice_traps_percent_fewest",
	"ice_traps_percent_most",
	"maps_compasses",
	"small_keys",
	"key_rings",
	"key_ring_forest",
	"key_ring_fire",
	"key_ring_water",
	"key_ring_shadow",
	"key_ring_spirit",
	"key_ring_well",
	"key_ring_gtg",
	"key_ring_ganon",
	"boss_keys",
	"barren_dungeons",
	"starting_inventory",
	"random_start_items",
	"hint_distribution",
	"gossip_stones",
	"skip_cutscenes",
	"skip_story_scenes",
	"skip_npc_dialogs",
	"skip_kaepora",
	"skip_opening",
	"skip_deku_talk",
	"quick_chests",
	"bag_bombs_no_bracelet",
	"dodongo_bag_bombs",
	"gs_any_time",
	"skip_ganon_trials",
	"saria_song_ocarina",
	"bunny_hood_speed_boost",
	"anju_one_cucco",
	"big_poe_one",
	"hardcore_one_heart_start",
	"hardcore_scarce_heart_drops",
	"hardcore_lose_container_per_hit",
	"hardcore_shield_blocks_half_damage",
	"hardcore_delete_save_on_death",
	"hardcore_swimming_requires_bronze_scale",
	"hardcore_climbing_requires_ladder",
	"excluded_locations",
	"item_restrictions",
	"title_subtitle",
};

<* The setting's name, as in user_settings.toml and the settings string (Zig: @tagName). *>
fn String SettingKey.name(self) => KEY_NAMES[self.ordinal];

// ------------------------------------------------------------------------------------------------ the options
// A const struct's slice field needs backing storage: each choice setting's options are an array of their own.

const SettingOption[*] OPTIONS_LOGIC_RULES @private = {
	{ .value = "glitchless", .label = "Glitchless" },
	{ .value = "none", .label = "No Logic (experimental)" },
};
const SettingOption[*] OPTIONS_REACHABLE_LOCATIONS @private = {
	{ .value = "all", .label = "All" },
	{ .value = "beatable", .label = "Required Only (experimental)" },
};
const SettingOption[*] OPTIONS_OPEN_FOREST @private = {
	{ .value = "closed", .label = "Closed" },
	{ .value = "closed_deku", .label = "Closed Deku" },
	{ .value = "open", .label = "Open" },
	{ .value = "random", .label = "Random" },
};
const SettingOption[*] OPTIONS_OPEN_DOOR @private = {
	{ .value = "closed", .label = "Closed" },
	{ .value = "open", .label = "Open" },
	{ .value = "random", .label = "Random" },
};
const SettingOption[*] OPTIONS_OPEN_ZORA @private = {
	{ .value = "closed", .label = "Closed" },
	{ .value = "open", .label = "Open" },
	{ .value = "random", .label = "Random" },
};
const SettingOption[*] OPTIONS_OPEN_DMT @private = {
	{ .value = "closed", .label = "Closed" },
	{ .value = "open", .label = "Open" },
	{ .value = "random", .label = "Random" },
};
const SettingOption[*] OPTIONS_STARTING_AGE @private = {
	{ .value = "child", .label = "Child" },
	{ .value = "adult", .label = "Adult" },
	{ .value = "random", .label = "Random" },
};
const SettingOption[*] OPTIONS_RAINBOW_BRIDGE @private = {
	{ .value = "vanilla", .label = "Vanilla" },
	{ .value = "medallions", .label = "Medallions" },
	{ .value = "stones", .label = "Spiritual Stones" },
	{ .value = "tokens", .label = "Gold Skulltula Tokens" },
	{ .value = "all_tokens", .label = "All Gold Skulltula Tokens (needs further testing)" },
	{ .value = "rewards", .label = "All Medallions & Spiritual Stones (needs further testing)" },
	{ .value = "everything", .label = "All Tokens, Medallions & Stones (needs further testing)" },
	{ .value = "random", .label = "Random" },
};
const SettingOption[*] OPTIONS_SHUFFLE_SONGS @private = {
	{ .value = "vanilla", .label = "Vanilla" },
	{ .value = "song", .label = "Song Locations" },
	{ .value = "anywhere", .label = "Anywhere" },
};
const SettingOption[*] OPTIONS_SHUFFLE_REWARDS @private = {
	{ .value = "vanilla", .label = "Vanilla" },
	{ .value = "reward", .label = "Dungeon Reward Locations" },
	{ .value = "anywhere", .label = "Anywhere" },
};
const SettingOption[*] OPTIONS_SCRUB_PRICES @private = {
	{ .value = "random", .label = "Child Wallet (classic) (0-99 Rupees)" },
	{ .value = "random_wallet", .label = "Adult Wallet (classic) (0-200 Rupees)" },
	{ .value = "random_giant", .label = "Giant Wallet (classic) (0-500 Rupees)" },
	{ .value = "remake_child", .label = "Child Wallet (remake) (0-200 Rupees)" },
	{ .value = "remake_adult", .label = "Adult Wallet (remake) (0-500 Rupees)" },
	{ .value = "remake_giant", .label = "Giant Wallet (remake) (0-1000 Rupees)" },
};
const SettingOption[*] OPTIONS_TOKENSANITY @private = {
	{ .value = "off", .label = "Off" },
	{ .value = "dungeons", .label = "Dungeons Only" },
	{ .value = "overworld", .label = "Overworld Only" },
	{ .value = "all", .label = "All Tokens" },
};
const SettingOption[*] OPTIONS_SHOPSANITY @private = {
	{ .value = "off", .label = "Off" },
	{ .value = "1", .label = "1 Item" },
	{ .value = "2", .label = "2 Items" },
	{ .value = "3", .label = "3 Items" },
	{ .value = "4", .label = "4 Items" },
	{ .value = "random", .label = "1 to 4 Items (Random)" },
};
const SettingOption[*] OPTIONS_SHOP_PRICES @private = {
	{ .value = "random", .label = "Child Wallet (classic) (0-99 Rupees)" },
	{ .value = "random_wallet", .label = "Adult Wallet (classic) (0-200 Rupees)" },
	{ .value = "random_giant", .label = "Giant Wallet (classic) (0-500 Rupees)" },
	{ .value = "remake_child", .label = "Child Wallet (remake) (0-200 Rupees)" },
	{ .value = "remake_adult", .label = "Adult Wallet (remake) (0-500 Rupees)" },
	{ .value = "remake_giant", .label = "Giant Wallet (remake) (0-1000 Rupees)" },
};
const SettingOption[*] OPTIONS_ITEM_POOL @private = {
	{ .value = "balanced", .label = "Balanced" },
	{ .value = "scarce", .label = "Scarce (experimental)" },
	{ .value = "minimal", .label = "Minimal (experimental)" },
};
const SettingOption[*] OPTIONS_ICE_TRAPS @private = {
	{ .value = "off", .label = "Off" },
	{ .value = "scarce", .label = "Scarce (2% of checks)" },
	{ .value = "normal", .label = "Normal (4% of checks)" },
	{ .value = "abundant", .label = "Abundant (8% of checks)" },
	{ .value = "random", .label = "Random (2% to 8% of checks)" },
	{ .value = "custom", .label = "Custom Range" },
};
const SettingOption[*] OPTIONS_MAPS_COMPASSES @private = {
	{ .value = "vanilla", .label = "Vanilla" },
	{ .value = "own", .label = "Own Dungeon" },
	{ .value = "remove", .label = "Remove (replaced by junk)" },
	{ .value = "start_with", .label = "Start With" },
	{ .value = "anywhere", .label = "Anywhere, Not in Barren Dungeons (needs further testing)" },
	{ .value = "anywhere_barren", .label = "Anywhere, Barren Dungeons Too (needs further testing)" },
};
const SettingOption[*] OPTIONS_SMALL_KEYS @private = {
	{ .value = "vanilla", .label = "Vanilla" },
	{ .value = "own", .label = "Own Dungeon (experimental)" },
	{ .value = "remove", .label = "Removed: All Keys From the Start (experimental)" },
	{ .value = "any_dungeon", .label = "Any Dungeon, as Key Rings (experimental)" },
	{ .value = "overworld", .label = "Overworld, as Key Rings (experimental)" },
	{ .value = "anywhere", .label = "Anywhere, as Key Rings (experimental)" },
};
const SettingOption[*] OPTIONS_KEY_RINGS @private = {
	{ .value = "all", .label = "All Dungeons" },
	{ .value = "choose", .label = "Chosen Dungeons" },
	{ .value = "random", .label = "Random Dungeons" },
};
const SettingOption[*] OPTIONS_BOSS_KEYS @private = {
	{ .value = "vanilla", .label = "Vanilla" },
	{ .value = "own", .label = "Own Dungeon (experimental)" },
	{ .value = "remove", .label = "Removed: Boss Keys From the Start (experimental)" },
	{ .value = "any_dungeon", .label = "Any Dungeon (experimental)" },
	{ .value = "anywhere", .label = "Anywhere (experimental)" },
};
const SettingOption[*] OPTIONS_BARREN_DUNGEONS @private = {
	{ .value = "off", .label = "Off" },
	{ .value = "1", .label = "1" },
	{ .value = "2", .label = "2" },
	{ .value = "3", .label = "3" },
	{ .value = "4", .label = "4" },
	{ .value = "5", .label = "5" },
	{ .value = "random", .label = "Random (1 to 5)" },
};
const SettingOption[*] OPTIONS_RANDOM_START_ITEMS @private = {
	{ .value = "off", .label = "Off" },
	{ .value = "1", .label = "1 Item" },
	{ .value = "2", .label = "2 Items" },
	{ .value = "3", .label = "3 Items" },
	{ .value = "4", .label = "4 Items" },
	{ .value = "5", .label = "5 Items" },
	{ .value = "random", .label = "Random (1-5 Items)" },
};
const SettingOption[*] OPTIONS_HINT_DISTRIBUTION @private = {
	{ .value = "none", .label = "No Hints" },
	{ .value = "balanced", .label = "Balanced" },
	{ .value = "strong", .label = "Strong" },
	{ .value = "useless", .label = "Useless" },
};
const SettingOption[*] OPTIONS_GOSSIP_STONES @private = {
	{ .value = "mask", .label = "Mask of Truth Required" },
	{ .value = "no_mask", .label = "No Mask of Truth" },
};
const SettingOption[*] OPTIONS_BUNNY_HOOD_SPEED_BOOST @private = {
	{ .value = "off", .label = "Off" },
	{ .value = "1.5", .label = "1.5x" },
	{ .value = "2.0", .label = "2.0x" },
	{ .value = "2.5", .label = "2.5x" },
	{ .value = "3.0", .label = "3.0x" },
};

// ---------------------------------------------------------------------------------------------- the settings

<* The setting table (Zig: table.specs), in SettingKey order. *>
const SettingSpec[KEY_COUNT] SPECS = {
	{
		.key = LOGIC_RULES,
		.tab = "World",
		.group = "Logic",
		.label = "Logic Rules",
		.kind = CHOICE,
		.options = &OPTIONS_LOGIC_RULES,
		.default_value = { .kind = CHOICE, .choice = "glitchless" },
		.tip = "Glitchless: the seed can always be beaten without glitches. The logic is cautious, so it may expect\n"
			"an item a little earlier than you strictly need it.\n"
			"No Logic: items are placed completely at random; the seed may be unbeatable.",
		.has_own_status_badge = true,
	},
	{
		.key = REACHABLE_LOCATIONS,
		.tab = "World",
		.group = "Logic",
		.label = "Guarantee Reachable Locations",
		.kind = CHOICE,
		.options = &OPTIONS_REACHABLE_LOCATIONS,
		.default_value = { .kind = CHOICE, .choice = "all" },
		.tip = "All: every check in the seed can be reached, so you can collect everything.\n"
			"Required Only: only beating the game is guaranteed; some checks may be out of reach.",
		.has_own_status_badge = true,
	},
	{
		.key = OPEN_FOREST,
		.tab = "World",
		.group = "Open Areas",
		.label = "Kokiri Forest",
		.kind = CHOICE,
		.options = &OPTIONS_OPEN_FOREST,
		.default_value = { .kind = CHOICE, .choice = "closed" },
		.tip = "Closed: as in the original. Mido blocks the Deku Tree until you have a sword and shield, and the\n"
			"Kokiri boy blocks the forest exit until the Deku Tree is beaten.\n"
			"Closed Deku: the forest exit is open from the start; Mido still wants a sword and shield.\n"
			"Open: both are out of the way; you can go to the Deku Tree or leave the forest right away.\n"
			"Random: the seed picks one (the spoiler log says which).\n"
			"A seed that starts as adult always has an Open forest.",
		.has_own_status_badge = true,
	},
	{
		.key = OPEN_DOOR,
		.tab = "World",
		.group = "Open Areas",
		.label = "Door of Time",
		.kind = CHOICE,
		.options = &OPTIONS_OPEN_DOOR,
		.default_value = { .kind = CHOICE, .choice = "closed" },
		.tip = "Open: the Door of Time in the Temple of Time is already open, so you can walk in and pull the\n"
			"Master Sword without the three Spiritual Stones, an ocarina or the Song of Time.\n"
			"Random: the seed picks one (the spoiler log says which).",
		.has_own_status_badge = true,
	},
	{
		.key = OPEN_ZORA,
		.tab = "World",
		.group = "Open Areas",
		.label = "Zora's Fountain",
		.kind = CHOICE,
		.options = &OPTIONS_OPEN_ZORA,
		.default_value = { .kind = CHOICE, .choice = "closed" },
		.tip = "Open: King Zora has already moved aside and stays aside, so Zora's Fountain and Jabu-Jabu can be\n"
			"reached without Ruto's Letter. Ruto still gives her reward in Jabu-Jabu. The quest log's Zora entry\n"
			"stays empty. Ruto's Letter would be useless, so it is replaced by an empty Bottle (wherever it\n"
			"lands, or at Lake Hylia if freestanding items aren't shuffled).\n"
			"Random: the seed picks one (the spoiler log says which).",
		.has_own_status_badge = true,
	},
	{
		.key = OPEN_DMT,
		.tab = "World",
		.group = "Open Areas",
		.label = "Death Mountain",
		.kind = CHOICE,
		.options = &OPTIONS_OPEN_DMT,
		.default_value = { .kind = CHOICE, .choice = "closed" },
		.from_boolean = { "closed", "open" },
		.has_from_boolean = true,
		.tip = "Open: the gate from Kakariko to Death Mountain is open for child Link from the start, so you don't\n"
			"need to show Zelda's Letter to the soldier. The Happy Mask Shop opens too, and the soldier's mask\n"
			"trade is ready. Zelda's Letter has no use then, so it isn't in the seed: a Red Rupee takes its\n"
			"place in the item pool, and Zelda gives a random item, also when quest rewards aren't shuffled.\n"
			"Random: the seed picks Closed or Open (the spoiler log says which).",
		.has_own_status_badge = true,
	},
	{
		.key = STARTING_AGE,
		.tab = "World",
		.group = "Starting Age",
		.label = "Starting Age",
		.kind = CHOICE,
		.options = &OPTIONS_STARTING_AGE,
		.default_value = { .kind = CHOICE, .choice = "child" },
		.tip = "Child: a new game starts as child Link outside the Kokiri Shop, as always.\n"
			"Adult: a new game starts as adult Link on the pedestal platform in the Temple of Time, with the\n"
			"Master Sword, as if he had just pulled it. Rauru's check (the Light Medallion spot) is given at\n"
			"once, the Door of Time is open, and Kokiri Forest is Open (whatever its setting says), so child\n"
			"Link can get back into the forest and to the Deku Tree. Put the Master Sword back to become a child.\n"
			"Random: child or adult, chosen by the seed (the spoiler log says which).",
		.has_own_status_badge = true,
	},
	{
		.key = RAINBOW_BRIDGE,
		.tab = "World",
		.group = "Rainbow Bridge",
		.label = "Rainbow Bridge Requirement",
		.kind = CHOICE,
		.options = &OPTIONS_RAINBOW_BRIDGE,
		.default_value = { .kind = CHOICE, .choice = "vanilla" },
		.tip = "What makes the rainbow bridge to Ganon's Castle appear when you walk up to the castle as adult.\n"
			"Every option also needs the Bow and the Light Arrows, since Ganon can't be beaten without them.\n"
			"Vanilla: as in the original. Beat the Shadow and Spirit Temples, get the Light Arrows from Zelda\n"
			"in the Temple of Time, then the sages build the bridge.\n"
			"Medallions: own the number of medallions set in Medallions Needed (any of the six), plus the Bow\n"
			"and the Light Arrows. Zelda's scene isn't needed.\n"
			"Spiritual Stones: own all three Spiritual Stones (Kokiri Emerald, Goron Ruby, Zora Sapphire),\n"
			"plus the Bow and the Light Arrows. Zelda's scene isn't needed.\n"
			"Gold Skulltula Tokens: own the number of tokens set in Gold Skulltula Tokens Needed, plus the Bow\n"
			"and the Light Arrows. Zelda's scene isn't needed.\n"
			"Once the bridge has appeared it stays. The altar in the Temple of Time tells the requirement and\n"
			"what you have of it (e.g. Medallions: 2/4).\n"
			"All Gold Skulltula Tokens: all 100. All Medallions & Spiritual Stones: all six Medallions and all\n"
			"three Stones. All Tokens, Medallions & Stones: both at once.\n"
			"Random: the seed picks Vanilla, Medallions, Spiritual Stones, Gold Skulltula Tokens or All\n"
			"Medallions & Spiritual Stones (never one that needs all 100 tokens); the spoiler log says which.",
		.has_own_status_badge = true,
	},
	{
		.key = BRIDGE_MEDALLIONS,
		.tab = "World",
		.group = "Rainbow Bridge",
		.label = "Medallions Needed",
		.kind = INT,
		.min = 1,
		.max = 6,
		.default_value = { .kind = INT, .integer = 6 },
		.tip = "For Rainbow Bridge Requirement: Medallions. How many medallions you need for the bridge, out of\n"
			"the six; any of them count.",
		.has_own_status_badge = true,
	},
	{
		.key = BRIDGE_MEDALLIONS_RANDOM,
		.tab = "World",
		.group = "Rainbow Bridge",
		.label = "Random Medallion Count (needs further testing)",
		// the row beside its count has room for this shorter label only
		.page_label = "Random Count",
		.kind = BOOLEAN,
		// a part of its count's row in the World tab, which shows that row's badge only
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The seed picks how many Medallions the bridge needs: from 1 up to Medallions Needed (the spoiler log\n"
			"says how many).",
		.has_own_status_badge = false,
	},
	{
		.key = BRIDGE_TOKENS,
		.tab = "World",
		.group = "Rainbow Bridge",
		.label = "Gold Skulltula Tokens Needed",
		.kind = INT,
		.min = 1,
		.max = 100,
		.default_value = { .kind = INT, .integer = 100 },
		.tip = "For Rainbow Bridge Requirement: Gold Skulltula Tokens. How many Gold Skulltula Tokens you need\n"
			"for the bridge (1 to 100).",
		.has_own_status_badge = true,
	},
	{
		.key = BRIDGE_TOKENS_RANDOM,
		.tab = "World",
		.group = "Rainbow Bridge",
		.label = "Random Token Count (needs further testing)",
		// the row beside its count has room for this shorter label only
		.page_label = "Random Count",
		.kind = BOOLEAN,
		// a part of its count's row in the World tab, which shows that row's badge only
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The seed picks how many Gold Skulltula Tokens the bridge needs: from 1 up to Gold Skulltula Tokens\n"
			"Needed (the spoiler log says how many).",
		.has_own_status_badge = false,
	},
	{
		.key = SKIP_CHILD_ZELDA,
		.tab = "World",
		.group = "Story Skips",
		.label = "Skip Child Zelda",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "A new save starts as if you had already been through Hyrule Castle as a child. You already own\n"
			"the items from Zelda (HC Zeldas Letter), Malon (HC Malon Egg) and Impa (Song from Impa), Malon and\n"
			"Talon are at Lon Lon Ranch, and Hyrule Field has day and night from the start. Those three checks\n"
			"can hold any item. Most come with the new save; bags, ammo, rupees, hearts, medallions and the\n"
			"like are handed over, with their item window, the moment a new game starts. The Weird Egg is\n"
			"left out (Talon is already awake), and a Red Rupee takes its place.",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_EPONA_RACE,
		.tab = "World",
		.group = "Story Skips",
		.label = "Skip Epona Race",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Epona comes to you with just Epona's Song: play it as adult anywhere you can ride (Hyrule Field,\n"
			"Lon Lon Ranch, Gerudo Valley...). You don't need to race Ingo, or to have Malon's check at the\n"
			"ranch as a child first. Lon Lon Ranch and its race are left as they are. Needs a new save.",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_MASK_QUEST,
		.tab = "World",
		.group = "Story Skips",
		.label = "Skip Mask Shop Quest",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "A new save starts with the Happy Mask Shop's quest already done: the Keaton Mask, Skull Mask,\n"
			"Spooky Mask and Bunny Hood count as sold and paid for. Child Link can borrow any mask from the\n"
			"shop right away, the Mask of Truth and the Goron, Zora and Gerudo Masks included. The Keaton Mask\n"
			"still waits for the Kakariko gate to open (Zelda's Letter shown, or Open Death Mountain), as in\n"
			"the game. Needs a new save.",
		.has_own_status_badge = true,
	},
	{
		.key = RANDOMIZE_ENEMIES,
		.tab = "World",
		.group = "Enemies",
		.label = "Randomize Enemies (experimental)",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Enemies standing around in the world and the dungeons become other enemies of the same kind: walkers\n"
			"stay walkers, flyers stay flyers, ceiling Skulltulas may become flyers. Every new enemy can be beaten\n"
			"with a sword. Bosses, mini-bosses, Gold Skulltulas, Deku Scrubs, Deku Babas, and any enemy you must\n"
			"beat to open a door or a chest, or that takes part in a cutscene, are left as they are. Doesn't\n"
			"change where items are.",
		.has_own_status_badge = true,
	},
	{
		.key = RANDOMIZE_ENEMY_SIZE,
		.tab = "World",
		.group = "Enemies",
		.label = "Randomize Enemy Size (experimental)",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "With Randomize Enemies: each of those enemies also gets a random size, from a quarter to three\n"
			"times as big. Enemies in dungeons are never too tall for a doorway, and enemies on walls and ceilings\n"
			"and in water stay closer to their normal size, so they still fit where they live.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_SONGS,
		.tab = "Items",
		.group = "Quest Items",
		.label = "Shuffle Songs",
		.kind = CHOICE,
		.options = &OPTIONS_SHUFFLE_SONGS,
		.default_value = { .kind = CHOICE, .choice = "song" },
		.tip = "Song Locations: every place that teaches a song (Impa, Malon, Saria, Sheik, the Royal Tomb, the\n"
			"windmill and the Ocarina of Time scene) teaches a random song instead.\n"
			"Anywhere: songs can be in any check: lying on the ground, in chests, dropped by Gold\n"
			"Skulltulas, on shop shelves or given by people. A song shows as a harp.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_REWARDS,
		.tab = "Items",
		.group = "Quest Items",
		.label = "Shuffle Spiritual Stones/Medallions",
		.kind = CHOICE,
		.options = &OPTIONS_SHUFFLE_REWARDS,
		.default_value = { .kind = CHOICE, .choice = "vanilla" },
		.tip = "Dungeon Reward Locations: the Spiritual Stones and Medallions are swapped between the bosses.\n"
			"Anywhere: beating a boss gives a random item, and the stones and medallions can be in any check.\n"
			"The story still follows the dungeons you've beaten: the Door of Time opens after the three child\n"
			"dungeons, and the Light Arrows and Ganon's bridge come after the Shadow and Spirit Temples. With a\n"
			"closed Door of Time, all three Spiritual Stones can be found as child. The sage cutscenes play for\n"
			"the dungeon you beat.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_OCARINAS,
		.tab = "Items",
		.group = "Quest Items",
		.label = "Shuffle Ocarinas",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The Fairy Ocarina and the Ocarina of Time are found in random checks. Saria doesn't hand you the\n"
			"Fairy Ocarina on the forest bridge, and Zelda's Ocarina of Time at the castle moat becomes a check.\n"
			"They are two Progressive Ocarinas: the first one you find is the Fairy\n"
			"Ocarina, the second the Ocarina of Time. Either ocarina plays every song and opens the Door of Time.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_KOKIRI_SWORD,
		.tab = "Items",
		.group = "Quest Items",
		.label = "Shuffle Kokiri Sword",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "The Kokiri Sword chest gives a random item, and the sword is found in another check.\n"
			"Off: the sword stays in its chest. It plays the sword's own scene, unless Skip Cutscenes is\n"
			"on: then the chest opens like any other and Link holds the sword up.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_WEIRD_EGG,
		.tab = "Items",
		.group = "Quest Items",
		.label = "Shuffle Weird Egg",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Off: Malon at Hyrule Castle gives the Weird Egg as usual.\n"
			"On: her reward is random and the Weird Egg is in another check. It hatches into the Cucco on the\n"
			"game's usual timer once you have it. Needs NPC & Minigame Rewards shuffled.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_FREESTANDING,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shuffle Freestanding Items",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Items lying in the world become checks: the freestanding Pieces of Heart, the Fire Arrows at\n"
			"Lake Hylia and Ruto's Letter. Walk into a shuffled item to collect it (Pieces of Heart and Ruto's\n"
			"Letter still need A).",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_RUPEES,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shuffle Freestanding Rupees",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The 109 green, blue, red and purple rupees lying around the world (Kokiri Forest, Hyrule Field,\n"
			"Zora's River/Domain/Fountain, Death Mountain, Graveyard) become checks. Walk into one to collect it,\n"
			"and each can only be collected once. Silver rupee puzzles are not changed.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_HEART_CONTAINERS,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shuffle Boss Heart Containers",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "The Heart Container each boss leaves behind becomes a random item.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_POTS,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Potsanity",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The breakable pots in the world and in the dungeons become checks. A pot that holds a random item is\n"
			"gold; break it and its item falls to the ground. It stays broken for good, so\n"
			"each item is found once: don't throw it off a ledge, into water or into lava. The pots of adult Kakariko\n"
			"and adult Zora's Domain are left out.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_DAMPE_DIG_SPOTS,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shuffle Dampe's Dig Spots",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The ten other spots Dampe digs on his gravedigging tour become checks: the first dig at each spot gives\n"
			"its item, later digs give rupees as usual. The Piece of Heart spot in front of the Hylian Shield grave is\n"
			"shuffled too (with this off, it is shuffled with Shuffle NPC Rewards).",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_FOUNTAIN_FAIRIES,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shuffle Fountain Fairies (experimental)",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The small fairies of the fairy fountains become checks, each one an item that flies about like a\n"
			"fairy; touch it to take it. The grottos in Hyrule Field, Sacred Forest Meadow and Zora's River, the\n"
			"fountain in the Graveyard's Shield grave, the Desert Colossus oasis (play the Song of Storms there)\n"
			"and the one in Ganon's Castle. An item stays gone once taken. The Great Fairies' gifts are Shuffle\n"
			"Great Fairy Rewards.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_ROCKS,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Rocksanity",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The small rocks you can lift in the overworld become checks. A rock that holds a random item is dark\n"
			"brown; throw it or break it and its item falls to the ground. Until you pick the item up, the rock is\n"
			"back each time you enter its area again, so a lost item isn't gone. The rocks that hide bugs, the silver\n"
			"boulders and the huge rocks are left out.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_GRASS,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Grasssanity",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The bushes you can cut or lift become checks: Kokiri Forest, the Lost Woods, Sacred Forest Meadow,\n"
			"Hyrule Field, Kakariko, Death Mountain Trail, Zora's River, the Deku Tree and the Bottom of the Well.\n"
			"A bush that holds a random item is dry and yellow-brown; cut it and its item falls to the ground. It\n"
			"grows back each time you come back until you pick its item up, then stays cut for good. Child Link\n"
			"needs the Kokiri Sword or bombs to count on them. The bushes of adult Kakariko are left out.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_TREES,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Treesanity",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The trees you can roll into in Hyrule Field, Kokiri Forest, Hyrule Castle and the Market become\n"
			"checks. A tree that holds a random item has autumn leaves; roll into it and its item falls out. Once\n"
			"you pick the item up, the tree turns green for good. An item you leave behind is back in its tree the\n"
			"next time you come.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_COWS,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Cowsanity",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Every cow becomes a check: the first time you play Epona's Song to a cow, it gives you a random\n"
			"item instead of milk. After that it gives milk as usual. The cows are at Lon Lon Ranch, in Kakariko,\n"
			"in the Hyrule Field and Death Mountain Trail grottos, in Gerudo Valley, at the Gerudo Fortress and in\n"
			"Link's house once you win Malon's horse race. You need an ocarina and Epona's Song. The cows of adult\n"
			"Kakariko are left out.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_NPC,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Character Gifts and Minigames (needs further testing)",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "The rewards people and minigames give are random, as OotrR picks them: Darunia, the rolling Goron,\n"
			"the Lost Woods targets and Skull Kid, the Deku Theater (Skull Mask and Mask of Truth), both shooting\n"
			"galleries, Bombchu Bowling, horseback archery, the diving game, Anju, Talon, the Big Poe buyer,\n"
			"fishing, the lab dive, the frogs, Dampe, the man on the roof and the lost dog. Every branch of one\n"
			"reward (e.g. the Bigger or the Biggest bag) gives the same item; with Progressive Items, an upgrade\n"
			"gives the next one you don't have yet.\n"
			"Never shuffled: the Gerudo Membership Card (the guards check the carpenter rescue, not the card) and\n"
			"the adult trade items (they share the Cucco's slot and would hide it).",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_QUEST,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shuffle Quest Rewards",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Zelda's Letter, the Light Arrows (Temple of Time) and Biggoron's reward give random items.\n"
			"The ocarinas are Shuffle Ocarinas, Malon's egg is Shuffle Weird Egg.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_SCRUBS,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Business Scrubs",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The Business Scrubs that sell one thing once sell a random item instead: the Deku Stick\n"
			"upgrade (Lost Woods bridge), the Deku Nut upgrade (Lost Woods), and the Pieces of Heart in Hyrule\n"
			"Field and Death Mountain Crater. The scrub names the item it sells. Refill scrubs are unchanged.\n"
			"Their price is set by Business Scrub Prices.",
		.has_own_status_badge = true,
	},
	{
		.key = SCRUB_PRICES,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Business Scrub Prices",
		.kind = CHOICE,
		.options = &OPTIONS_SCRUB_PRICES,
		.default_value = { .kind = CHOICE, .choice = "random" },
		.tip = "What the shuffled Business Scrubs charge.\n"
			"Each one picks a random price from 0 up to what that wallet holds: the classic game's wallets (99, 200\n"
			"and 500 rupees) or the remake's (200, 500 and 1,000). A price above 200 needs the Adult's Wallet in the\n"
			"logic, and one above 500 the Giant's Wallet.",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_FAIRIES,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shuffle Great Fairy Rewards",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "The six Great Fairies give random items instead of Din's Fire, Farore's Wind, Nayru's Love and\n"
			"their three blessings (magic, double magic, halved damage).",
		.has_own_status_badge = true,
	},
	{
		.key = SHUFFLE_HOUSE,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shuffle Skulltula House Rewards",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "The Skulltula House rewards for 10, 20, 30, 40 and 50 Gold Skulltula Tokens are random. With\n"
			"Progressive Items its two wallets are found as Progressive Wallets: the first one gives the\n"
			"Adult's Wallet, the second the Giant's Wallet.",
		.has_own_status_badge = true,
	},
	{
		.key = TOKENSANITY,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Tokensanity",
		.kind = CHOICE,
		.options = &OPTIONS_TOKENSANITY,
		.default_value = { .kind = CHOICE, .choice = "off" },
		.tip = "Gold Skulltulas drop a random item instead of a token. It floats where the Skulltula died, like a\n"
			"token, and you collect it by touching it, even while climbing a wall. A Skulltula only stays dead\n"
			"once you've collected its item; if you leave without it, the Skulltula comes back.\n"
			"Rupees, Deku Seeds, magic jars and other refills float and count the same way.",
		.has_own_status_badge = true,
	},
	{
		.key = SHOPSANITY,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Items Shuffled Per Shop",
		.kind = CHOICE,
		.options = &OPTIONS_SHOPSANITY,
		.default_value = { .kind = CHOICE, .choice = "off" },
		.tip = "Shelves in every shop sell random items: Kokiri, Goron and Zora shops, the Market's\n"
			"bazaar, potion shop and Bombchu shop, and Kakariko's bazaar and potion shop. Each can be bought\n"
			"once: a bought shelf is gone for good, also after reloading. One shelf of every purchase you\n"
			"need (Deku and Hylian Shields, tunics, Blue Fire, bugs, fish, fairies) stays on sale. Masks\n"
			"aren't shuffled. Each chosen shelf sells a real item (songs, equipment, spells, key items); it\n"
			"only keeps its normal goods if the seed has no item left that a shelf can sell once.\n"
			"Their price is set by Shop Prices.",
		.has_own_status_badge = true,
	},
	{
		.key = SHOP_PRICES,
		.tab = "Items",
		.group = "Shuffled Locations",
		.label = "Shop Prices",
		.kind = CHOICE,
		.options = &OPTIONS_SHOP_PRICES,
		.default_value = { .kind = CHOICE, .choice = "random" },
		.tip = "What the shuffled shop shelves charge, rounded to 5 rupees.\n"
			"Each one picks a random price from 0 up to what that wallet holds: the classic game's wallets (99, 200\n"
			"and 500 rupees) or the remake's (200, 500 and 1,000). A price above 200 needs the Adult's Wallet in the\n"
			"logic, and one above 500 the Giant's Wallet.",
		.has_own_status_badge = true,
	},
	{
		.key = ITEM_POOL,
		.tab = "Items",
		.group = "Item Pool",
		.label = "Item Pool",
		.kind = CHOICE,
		.options = &OPTIONS_ITEM_POOL,
		.default_value = { .kind = CHOICE, .choice = "balanced" },
		.tip = "Balanced: the same items as the original game.\n"
			"Scarce: half of the Pieces of Heart and Heart Containers become rupees.\n"
			"Minimal: all Pieces of Heart and Heart Containers become rupees.",
		.has_own_status_badge = true,
	},
	{
		.key = REFILL_NEEDS_ITEM,
		.tab = "Items",
		.group = "Item Pool",
		.label = "Refills Need Their Item",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "A chest with arrows, bombs, Bombchus or Deku seeds gives a blue rupee instead until you own the\n"
			"Bow, a Bomb Bag (Bombchus go in the Bomb Bag in the remake) or the Slingshot. Deku Nuts and Deku\n"
			"Sticks work the same way: a bundle only counts once you have picked up a single nut or stick\n"
			"(that gives you their bag), so until then their chests give a blue rupee too. Refills placed\n"
			"anywhere other than a chest are always blue rupees.",
		.has_own_status_badge = true,
	},
	{
		.key = CHEST_SIZE_MATCHES,
		.tab = "Items",
		.group = "Item Pool",
		.label = "Chest Size Matches Contents (needs further testing)",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Chests show what they hold, as in the classic randomizer: key items are in big chests, everything else\n"
			"in small ones. Key items are what the logic can need (weapons, tools, songs, the Spiritual Stones and\n"
			"Medallions, bottles, progressive upgrades...) and every Small Key, Key Ring and Boss Key; Gold\n"
			"Skulltula Tokens, hearts, maps, compasses, rupees and refills are small. A big chest that gives the\n"
			"next tier of a progressive item is one the randomizer makes for this. Invisible chests keep their look.",
		.has_own_status_badge = true,
	},
	{
		.key = ICE_TRAPS,
		.tab = "Items",
		.group = "Item Pool",
		.label = "Ice Traps",
		.kind = CHOICE,
		.options = &OPTIONS_ICE_TRAPS,
		.default_value = { .kind = CHOICE, .choice = "off" },
		.tip = "Some junk items become Ice Traps: each one looks like a real item of the seed (its model, and its name\n"
			"and price on a shop shelf), but picking it up freezes and hurts Link. Traps are only in chests, pots,\n"
			"items lying in the world, Gold Skulltula drops and shop shelves, never character gifts or Business\n"
			"Scrubs. How many is a share of the seed's checks: Scarce 2%, Normal 4%, Abundant 8%, Random anywhere\n"
			"from 2% to 8% (chosen by the seed), Custom Range anywhere between the two percentages you pick, at\n"
			"most 100 traps. Fewer when the seed has less junk. Traps only take junk's place, so every seed stays\n"
			"beatable.",
		.has_own_status_badge = true,
	},
	{
		.key = ICE_TRAPS_PERCENT_FEWEST,
		.tab = "Items",
		.group = "Item Pool",
		.label = "Ice Traps: Fewest %",
		.kind = INT,
		.min = 0,
		.max = 50,
		.default_value = { .kind = INT, .integer = 2 },
		.tip = "For Ice Traps: Custom Range. The smallest share of the seed's checks that may become Ice Traps, in\n"
			"percent; the seed picks a share between this and Most % (the spoiler log says which).",
		.has_own_status_badge = true,
	},
	{
		.key = ICE_TRAPS_PERCENT_MOST,
		.tab = "Items",
		.group = "Item Pool",
		.label = "Ice Traps: Most %",
		.kind = INT,
		.min = 0,
		.max = 50,
		.default_value = { .kind = INT, .integer = 8 },
		.tip = "For Ice Traps: Custom Range. The largest share of the seed's checks that may become Ice Traps, in\n"
			"percent (at most 100 traps, and never more than the seed's junk).",
		.has_own_status_badge = true,
	},
	{
		.key = MAPS_COMPASSES,
		.tab = "Dungeon Items",
		.group = "Dungeon Items",
		.label = "Maps & Compasses",
		.kind = CHOICE,
		.options = &OPTIONS_MAPS_COMPASSES,
		.default_value = { .kind = CHOICE, .choice = "own" },
		.tip = "Vanilla: maps and compasses stay in their usual chests.\n"
			"Own Dungeon: maps and compasses are shuffled among the chests of their own dungeon.\n"
			"Remove: their chests hold a Blue Rupee and you never get them.\n"
			"Start With: a new save already has every dungeon's map and compass, and the chests that held them\n"
			"are randomized like any other check (a bonus item joins the pool for each: rupees up to Gold,\n"
			"Bombchus, ammo, sometimes a Piece of Heart).\n"
			"Anywhere: each dungeon's map and compass can be in any check of the seed, and still count for their\n"
			"own dungeon wherever you find them. Not in Barren Dungeons keeps them out of barren dungeons (those\n"
			"stay rupees only); Barren Dungeons Too lets them be there as well.",
		.has_own_status_badge = true,
	},
	{
		.key = SMALL_KEYS,
		.tab = "Dungeon Items",
		.group = "Dungeon Items",
		.label = "Small Keys",
		.kind = CHOICE,
		.options = &OPTIONS_SMALL_KEYS,
		.default_value = { .kind = CHOICE, .choice = "vanilla" },
		.tip = "Own Dungeon keeps the small keys where they are in the original game for now: the logic doesn't\n"
			"know which locked door each key opens yet, so a shuffled key could end up behind its own door.\n"
			"Removed: every dungeon starts with all its small keys, so every locked door opens; the small key\n"
			"chests hold other items.\n"
			"Key rings: the remake's small keys count for whichever dungeon you pick them up in, so a key can't\n"
			"be placed in another dungeon. Instead each dungeon with a key ring (see Key Ring Dungeons) gets one\n"
			"Key Ring item that gives all of its small keys at once, wherever it is found: in any dungeon, only\n"
			"outside dungeons (Overworld), or anywhere. The small key chests of those dungeons hold other items.\n"
			"The logic expects the key ring before anything in its dungeon. (From OotrR.)",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RINGS,
		.tab = "Dungeon Items",
		.group = "Dungeon Items",
		.label = "Key Ring Dungeons",
		.kind = CHOICE,
		.options = &OPTIONS_KEY_RINGS,
		.default_value = { .kind = CHOICE, .choice = "all" },
		.tip = "For Small Keys as key rings: which dungeons get a key ring (Forest, Fire, Water, Shadow and Spirit\n"
			"Temples, Bottom of the Well, Gerudo Training Ground, Ganon's Castle). Chosen Dungeons: the ones\n"
			"ticked below. Random Dungeons: each one by chance, from the seed. A dungeon without a key ring keeps\n"
			"its small keys where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RING_FOREST,
		.tab = "Dungeon Items",
		.group = "Key Ring Dungeons",
		.label = "Forest Temple",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "With Key Ring Dungeons: Chosen Dungeons, whether the Forest Temple gets a key ring. Without one its small\n"
			"keys stay where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RING_FIRE,
		.tab = "Dungeon Items",
		.group = "Key Ring Dungeons",
		.label = "Fire Temple",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "With Key Ring Dungeons: Chosen Dungeons, whether the Fire Temple gets a key ring. Without one its small\n"
			"keys stay where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RING_WATER,
		.tab = "Dungeon Items",
		.group = "Key Ring Dungeons",
		.label = "Water Temple",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "With Key Ring Dungeons: Chosen Dungeons, whether the Water Temple gets a key ring. Without one its small\n"
			"keys stay where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RING_SHADOW,
		.tab = "Dungeon Items",
		.group = "Key Ring Dungeons",
		.label = "Shadow Temple",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "With Key Ring Dungeons: Chosen Dungeons, whether the Shadow Temple gets a key ring. Without one its small\n"
			"keys stay where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RING_SPIRIT,
		.tab = "Dungeon Items",
		.group = "Key Ring Dungeons",
		.label = "Spirit Temple",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "With Key Ring Dungeons: Chosen Dungeons, whether the Spirit Temple gets a key ring. Without one its small\n"
			"keys stay where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RING_WELL,
		.tab = "Dungeon Items",
		.group = "Key Ring Dungeons",
		.label = "Bottom of the Well",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "With Key Ring Dungeons: Chosen Dungeons, whether the Bottom of the Well gets a key ring. Without one its small\n"
			"keys stay where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RING_GTG,
		.tab = "Dungeon Items",
		.group = "Key Ring Dungeons",
		.label = "Gerudo Training Ground",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "With Key Ring Dungeons: Chosen Dungeons, whether the Gerudo Training Ground gets a key ring. Without one its small\n"
			"keys stay where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = KEY_RING_GANON,
		.tab = "Dungeon Items",
		.group = "Key Ring Dungeons",
		.label = "Ganon's Castle",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "With Key Ring Dungeons: Chosen Dungeons, whether the Ganon's Castle gets a key ring. Without one its small\n"
			"keys stay where they are in the original.",
		.has_own_status_badge = true,
	},
	{
		.key = BOSS_KEYS,
		.tab = "Dungeon Items",
		.group = "Dungeon Items",
		.label = "Boss Keys",
		.kind = CHOICE,
		.options = &OPTIONS_BOSS_KEYS,
		.default_value = { .kind = CHOICE, .choice = "vanilla" },
		.tip = "Own Dungeon puts the boss key in a chest of its own dungeon.\n"
			"Removed: the five temples (Forest, Fire, Water, Shadow, Spirit) start with their boss key; the boss\n"
			"key chests hold other items.\n"
			"Any Dungeon / Anywhere: each temple's boss key becomes an item of its own (\"Boss Key (Forest\n"
			"Temple)\") that opens that temple's boss door wherever it is found: in any dungeon, or anywhere.\n"
			"The logic expects it before anything in its temple. Ganon's Castle's boss key stays where it is.\n"
			"(From OotrR.)",
		.has_own_status_badge = true,
	},
	{
		.key = BARREN_DUNGEONS,
		.tab = "Dungeon Items",
		.group = "Barren Dungeons",
		.label = "Barren Dungeons",
		.kind = CHOICE,
		.options = &OPTIONS_BARREN_DUNGEONS,
		.default_value = { .kind = CHOICE, .choice = "off" },
		.tip = "This many dungeons, chosen by the seed, are barren: nothing in them is needed to finish the game.\n"
			"Their shuffled checks hold rupees only: no key items, songs, boss rewards, key rings or other\n"
			"junk. A barren dungeon's own keys stay in it when keys stay in their own dungeons. The dungeon's\n"
			"boss reward, boss Heart Container and song (Sheik in the Ice Cavern) are put somewhere else in the\n"
			"seed, whatever the reward, song and heart settings; their checks hold rupees too.\n"
			"Dungeons that can be barren: the Deku Tree, Dodongo's Cavern, Jabu-Jabu's Belly, the Forest, Fire,\n"
			"Water, Shadow and Spirit Temples, the Bottom of the Well, the Ice Cavern and the Gerudo Training\n"
			"Ground (never Ganon's Castle).\n"
			"The altar in the Temple of Time names the barren dungeons.",
		.has_own_status_badge = true,
	},
	{
		.key = STARTING_INVENTORY,
		.tab = "Starting Inventory",
		.group = "Starting Inventory",
		.label = "Starting Inventory",
		.kind = LIST,
		.default_value = { .kind = LIST },
		.tip = "Items a new game starts with (the Starting Inventory tab; settings/startinventory.zig lists them). The\n"
			"logic counts them from the start. One copy of each leaves the item pool and a Blue Rupee takes its\n"
			"place (a song stays in the pool with Song Locations, since every song spot needs a song).\n"
			"A tiered item counts up: Hookshot twice is the Longshot.",
		.has_own_status_badge = true,
	},
	{
		.key = RANDOM_START_ITEMS,
		.tab = "Starting Inventory",
		.group = "Random Items",
		.label = "Random Starting Items",
		.kind = CHOICE,
		.options = &OPTIONS_RANDOM_START_ITEMS,
		.default_value = { .kind = CHOICE, .choice = "off" },
		.tip = "A new game also starts with this many random items, on top of the ones chosen above: equipment, items,\n"
			"upgrades, songs or hearts (an upgrade you already start with gives its next tier). The seed picks them;\n"
			"the spoiler log lists them.",
		.has_own_status_badge = true,
	},
	{
		.key = HINT_DISTRIBUTION,
		.tab = "World",
		.group = "Hints",
		.label = "Hint Distribution",
		.kind = CHOICE,
		.options = &OPTIONS_HINT_DISTRIBUTION,
		.default_value = { .kind = CHOICE, .choice = "none" },
		.tip = "What the Gossip Stones say. No Hints: their normal rumors.\n"
			"Balanced: a mix of clues: areas on the Way of the Hero (holding something you can't finish without),\n"
			"areas that are a waste of time, where some major items are, and what some locations hold.\n"
			"Strong: more Way of the Hero and waste-of-time clues, fewer item clues, no joke lines.\n"
			"Useless: every stone tells a joke.\n"
			"A clue that names a location is only put on a stone you can read without that location's item.\n"
			"Hints are listed in the spoiler log.",
		.has_own_status_badge = true,
	},
	{
		.key = GOSSIP_STONES,
		.tab = "World",
		.group = "Hints",
		.label = "Gossip Stones",
		.kind = CHOICE,
		.options = &OPTIONS_GOSSIP_STONES,
		.default_value = { .kind = CHOICE, .choice = "mask" },
		.tip = "Mask of Truth Required: as in the original game, a stone only speaks to child Link wearing the\n"
			"Mask of Truth; otherwise Navi comments on it. Hints then never name something you need to get the mask.\n"
			"No Mask of Truth: every stone speaks to anyone, at any age, with or without the mask.",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_CUTSCENES,
		.tab = "Quality of Life",
		.group = "Cutscenes",
		.label = "Make All Cutscenes Skippable",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Every cutscene can be skipped with the skip button, including the opening, the staff credits and\n"
			"the title-screen demos that normally can't be. Cutscenes still start: items and story progress\n"
			"are given inside them.",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_STORY_SCENES,
		.tab = "Quality of Life",
		.group = "Cutscenes",
		.label = "Skip Cutscenes (needs more testing)",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Since 0.8.0 this also skips the area intros (it was a setting of its own before).\n"
			"\n"
			"The cutscenes that come with quest progress don't play; you get their item straight away:\n"
			"- Temple of Time: the door opening, Ganondorf, pulling the Master Sword, and Rauru's talk in the\n"
			"  Chamber of Sages (his Light Medallion check is given at once);\n"
			"- adult Temple of Time: Sheik's first talk, the sages' talks, Zelda's reveal and the Light Arrows;\n"
			"- after a boss: each sage's awakening and medallion, and the Deku Tree / Darunia / Ruto handing over\n"
			"  the Spiritual Stones;\n"
			"- leaving Kokiri Forest: Saria's goodbye on the bridge (the Fairy Ocarina is given at once);\n"
			"- the Kokiri Sword chest: Link's sword swing and Navi's tip after it (the chest opens like any other);\n"
			"- the rest of each post-boss chain (the Deku Tree's death, Darunia, Ruto, the Deku Sprout, the\n"
			"  lake refilling...), Sheik/Mido/Ruto/Nabooru before the adult temples, and Ganon's Castle's\n"
			"  first visit, trial barriers and tower barrier (not yet tested in-game);\n"
			"- Kakariko Graveyard: the Royal Family's Tomb opening to Zelda's Lullaby, and the Sun's Song stone\n"
			"  inside (its lesson and scene; its check is given at once; not yet tested in-game).\n"
			"Other song lessons, boss intros and the ending still play (Make All Cutscenes Skippable covers those).\n"
			"Tested in-game so far: Rauru's Light Medallion after the Master Sword, the Great Deku Tree after\n"
			"Gohma (his check is given) and Saria's Fairy Ocarina on the bridge. Known to still play: leaving\n"
			"the Temple of Time as adult.\n"
			"\n"
			"Area intros: first-arrival camera pans don't play: Kakariko, Graveyard, Hyrule Castle, Lake Hylia,\n"
			"Gerudo Valley/Fortress, Zora's River/Fountain, Ganon's Castle, and the Fire Temple / Bottom of the\n"
			"Well / Spirit Temple entrances (tested). Those areas count as visited, so their maps work without\n"
			"the intro's area-name banner, and Kaepora still waits at Lake Hylia for his ride.\n"
			"Also skipped, keeping the quest step they start (not yet tested): inside the Deku Tree, Dodongo's\n"
			"Cavern, Death Mountain Trail from Kakariko, Goron City, Death Mountain Crater, Zora's Domain,\n"
			"Lon Lon Ranch, Castle Town, Sacred Forest Meadow, Desert Colossus, Ice Cavern, Shadow Temple,\n"
			"Gerudo Training Ground, the Water Temple, inside Ganon's Castle and the Temple of Time\n"
			"(first entry, and first step out as adult).",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_NPC_DIALOGS,
		.tab = "Quality of Life",
		.group = "Cutscenes",
		.label = "Skip NPC Dialogs (needs more testing)",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Characters' story talks that only tell the story don't play again and again: once a quest has moved\n"
			"on, they skip to their short line (Saria after the Deku Tree, for example). Talks that give an item,\n"
			"teach a song or move a quest on still play.\n"
			"A temporary setting while it is being tested; it will become part of Skip Cutscenes.",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_KAEPORA,
		.tab = "Quality of Life",
		.group = "Cutscenes",
		.label = "Skip Kaepora Gaebora",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Kaepora Gaebora doesn't stop you to talk when you leave Kokiri Forest, in the Lost Woods after\n"
			"Saria's Song, in Hyrule Field (also on the way to Lake Hylia), in front of Hyrule Castle or at\n"
			"Zora's River. The quest menu and the amiibo menu item he unlocks are available anyway, the field\n"
			"music plays, and Castle Town works as if he had talked to you. His optional rides at Lake Hylia\n"
			"and Death Mountain are unchanged.",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_OPENING,
		.tab = "Quality of Life",
		.group = "Cutscenes",
		.label = "Skip Opening Movie",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "A new game doesn't play the opening movie (the narrated prologue and the Great Deku Tree's dream).\n"
			"The game still waits for Kokiri Forest to load.\n"
			"Whatever this is set to, every seed starts outside in front of the Kokiri Shop, without Navi's\n"
			"flight, Navi waking Link or Saria at the door.",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_DEKU_TALK,
		.tab = "Quality of Life",
		.group = "Cutscenes",
		.label = "Skip the Great Deku Tree's Talk",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "The Great Deku Tree's speech when you first reach him doesn't play: his mouth is open and you can\n"
			"walk straight in. With Mido still blocking (Kokiri Forest not Open), this happens when Mido steps\n"
			"aside after seeing your sword and shield.",
		.has_own_status_badge = true,
	},
	{
		.key = QUICK_CHESTS,
		.tab = "Quality of Life",
		.group = "Cutscenes",
		.label = "Chests Without Cutscene",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Big chests open without the camera move and Link's opening animation: the lid opens, Link holds\n"
			"the item up and its message shows. The fanfare starts at once. Small chests keep\n"
			"their own short opening. The Kokiri Sword chest's sword scene is Skip Cutscenes.",
		.has_own_status_badge = true,
	},
	{
		.key = BAG_BOMBS_NO_BRACELET,
		.tab = "Quality of Life",
		.group = "Gameplay",
		.label = "Bag Bombs without Goron Bracelet",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Bombs from the bag can be pulled out and thrown as soon as you have a Bomb Bag. In the remake they\n"
			"normally need the Goron Bracelet, which the original always gave you first. Bomb Flowers still\n"
			"need the bracelet. Off: the logic expects the Goron Bracelet before bombs.",
		.has_own_status_badge = true,
	},
	{
		.key = DODONGO_BAG_BOMBS,
		.tab = "Quality of Life",
		.group = "Gameplay",
		.label = "Bag Bombs Open Dodongo's Cavern",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "A bomb from your Bomb Bag breaks the boulder in front of Dodongo's Cavern when it explodes, like any\n"
			"bombable rock (no cutscene), so you don't need the Goron Bracelet to open it. The bomb flower still\n"
			"plays its cutscene.\n"
			"Off: only the bomb flower next to it works, which needs the bracelet.",
		.has_own_status_badge = true,
	},
	{
		.key = GS_ANY_TIME,
		.tab = "Quality of Life",
		.group = "Gameplay",
		.label = "Gold Skulltulas Day and Night, Any Age",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Night-only Gold Skulltulas are there in the daytime too, and the overworld Gold Skulltulas that\n"
			"only appear for adult Link (Kakariko, Death Mountain Trail, Zora's River and others) are there for\n"
			"child Link too, at the same spot; it's the same Skulltula, so it counts once. Not copied: the ones\n"
			"tied to another object (Lake Hylia, Zora's Domain) and Gerudo's Fortress (child can't go there).\n"
			"The logic doesn't count on this: it still expects night or adult Link for them.",
		.has_own_status_badge = true,
	},
	{
		.key = SKIP_GANON_TRIALS,
		.tab = "Quality of Life",
		.group = "Gameplay",
		.label = "Skip Ganon's Trials",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "The six trials inside Ganon's Castle count as done from the start: the barriers are gone and the\n"
			"way up the tower is open. The trial rooms and their chests are still there. The logic then only\n"
			"needs the rainbow bridge, the Bow and the Light Arrows to beat Ganon (the trial rooms' own\n"
			"checks still expect what the trials need).",
		.has_own_status_badge = true,
	},
	{
		.key = SARIA_SONG_OCARINA,
		.tab = "Quality of Life",
		.group = "Gameplay",
		.label = "Saria's Song With Just an Ocarina",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Saria teaches her song in Sacred Forest Meadow as soon as you own an ocarina (either one);\n"
			"you don't need to meet Zelda first. Works with any Kokiri Forest setting.",
		.has_own_status_badge = true,
	},
	{
		.key = BUNNY_HOOD_SPEED_BOOST,
		.tab = "Quality of Life",
		.group = "Gameplay",
		.label = "Bunny Hood Speed Mult.",
		.kind = CHOICE,
		.options = &OPTIONS_BUNNY_HOOD_SPEED_BOOST,
		.default_value = { .kind = CHOICE, .choice = "off" },
		// it was an on/off switch (1.5x) before: an older settings string with it on still reads
		.from_boolean = { "off", "1.5" },
		.has_from_boolean = true,
		// a patch to the game's code (exefs/main): the window shows the "exeFS change" badge beside its status badge
		.changes_game_code = true,
		.tip = "Child Link runs faster while he wears the Bunny Hood: the speed it gives is multiplied by the\n"
			"chosen amount (1.5x to 3.0x). This changes the game's code, so Longshot adds it only when it\n"
			"builds the game: after making a seed with this on (or with another speed), build the game again\n"
			"in the Longshot launcher before you play (Longshot Nightly). Emulators use it at once. It stays\n"
			"in a Longshot game until the game is built again.",
		.has_own_status_badge = true,
	},
	{
		.key = ANJU_ONE_CUCCO,
		.tab = "Quality of Life",
		.group = "Minigames & NPCs",
		.label = "Anju Needs Only 1 Cucco",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Return a single cucco to Anju's pen in Kakariko to finish her minigame and get the reward.",
		.has_own_status_badge = true,
	},
	{
		.key = BIG_POE_ONE,
		.tab = "Quality of Life",
		.group = "Minigames & NPCs",
		.label = "Poe shop requires only 1 Big Poe",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Sell a single Big Poe to the ghost shop in the adult Market to get his reward (normally five,\n"
			"500 points).",
		.has_own_status_badge = true,
	},
	{
		.key = HARDCORE_ONE_HEART_START,
		.tab = "Quality of Life",
		.group = "Hardcore",
		.label = "Start With One Heart",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "A new game starts with a single heart container instead of three, even when the Starting Inventory\n"
			"has Heart Containers or Pieces of Heart: those are left in the world to be found instead. Hearts\n"
			"found add as usual. The logic doesn't count hearts, so the seed is still beatable.",
		.has_own_status_badge = true,
	},
	{
		.key = HARDCORE_SCARCE_HEART_DROPS,
		.tab = "Quality of Life",
		.group = "Hardcore",
		.label = "Scarce Heart Drops",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Recovery hearts from enemies, grass, pots, crates, rocks and trees drop about one tenth as often,\n"
			"also while Link's life is low (when the game normally drops more of them).\n"
			"Fairies, potions, fairy fountains and the hearts placed in the world still heal as usual.",
		.has_own_status_badge = true,
	},
	{
		.key = HARDCORE_LOSE_CONTAINER_PER_HIT,
		.tab = "Quality of Life",
		.group = "Hardcore",
		.label = "Every Hit Costs a Heart Container",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Every hit that hurts Link also takes away one heart container for good. A hit with only one\n"
			"heart container left is the end: Link dies.",
		.changes_game_code = true,
		.has_own_status_badge = true,
	},
	{
		.key = HARDCORE_SHIELD_BLOCKS_HALF_DAMAGE,
		.tab = "Quality of Life",
		.group = "Hardcore",
		.label = "Shield Blocks Take Half Damage",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Blocking an attack with the shield no longer keeps Link safe: each blocked hit costs half a heart.\n"
			"With Every Hit Costs a Heart Container on too, a heart that blocks empty is a heart container lost.",
		.changes_game_code = true,
		.has_own_status_badge = true,
	},
	{
		.key = HARDCORE_DELETE_SAVE_ON_DEATH,
		.tab = "Quality of Life",
		.group = "Hardcore",
		.label = "Death Resets the Save",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "When Link dies the run is over: the game goes back to the title screen and every save of the seed,\n"
			"autosaves and your own, is put back to the start of the run (its first save, with the starting items).\n"
			"A fairy in a bottle does NOT revive Link with this on.\n"
			"Longshot and Triforce: the in-game overlay handles the saves, so install it (Install to game) before you start.\n"
			"An emulator (like Fritchii): this window handles them, so keep it open while you play.",
		.has_own_status_badge = true,
	},
	{
		.key = HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE,
		.tab = "Quality of Life",
		.group = "Hardcore",
		.label = "Swimming Requires Bronze Scale",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Deep water makes Link drown until he finds the Bronze Scale (the first Progressive Scale).",
		.has_own_status_badge = true,
	},
	{
		.key = HARDCORE_CLIMBING_REQUIRES_LADDER,
		.tab = "Quality of Life",
		.group = "Hardcore",
		.label = "Climbing Requires the Ladder",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = false },
		.tip = "Link can't climb ladders, vines or climbable walls until he finds the Ladder, a new item.",
		.has_own_status_badge = true,
	},
	{
		.key = EXCLUDED_LOCATIONS,
		.tab = "Exclusions",
		.group = "Excluded",
		.label = "Excluded Locations",
		.kind = LIST,
		.default_value = { .kind = LIST },
		.tip = "Checks you exclude never hold anything you need: no progression items, keys or boss rewards,\n"
			"only rupees, ammo, hearts and the like (a map or compass may land there).\n"
			"A song or boss reward spot that can only hold a song or reward with your settings stays included\n"
			"(the log says which). Excluding a great many checks can leave too little room for the required\n"
			"items; generation then fails and says to exclude fewer.",
		.has_own_status_badge = true,
	},
	{
		.key = ITEM_RESTRICTIONS,
		.tab = "Exclusions",
		.group = "Item Restrictions",
		.label = "Item Restrictions",
		.kind = LIST,
		.default_value = { .kind = LIST },
		.tip = "Items that may never be placed at a chosen check, as \"Location | Item\" with the names the spoiler log\n"
			"shows (for example \"LW Deku Scrub Nut Upgrade | Bomb Bag\"). The item still goes somewhere else.\n"
			"A Progressive item's name (\"Progressive Bomb Bag\") covers every tier of it, with Progressive Items on\n"
			"or off; a single tier's name also covers its Progressive item.\n"
			"A name this game doesn't have is ignored (the log says which).",
		.has_own_status_badge = true,
	},
	{
		.key = TITLE_SUBTITLE,
		.tab = "General Settings",
		.group = "Output",
		.label = "Title Screen Subtitle",
		.kind = BOOLEAN,
		.default_value = { .kind = BOOLEAN, .boolean = true },
		.tip = "Adds \"Goggles of Truth Randomizer\" in purple under the title screen's logo (English title screen only),\n"
			"so you can tell a seed is loaded. Off: the title screen stays as in the game, and each seed is about\n"
			"67 MB smaller.",
		.has_own_status_badge = true,
	},
};

// ----------------------------------------------------------------------------------------------- the presets
// Each preset sets every gameplay setting (a test checks it), each to an option that exists.

const SettingKeyValue[*] PRESET_VALUES_BEGINNER @private = {
	{ .key = LOGIC_RULES, .value = { .kind = CHOICE, .choice = "glitchless" } },
	{ .key = REACHABLE_LOCATIONS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = OPEN_FOREST, .value = { .kind = CHOICE, .choice = "open" } },
	{ .key = OPEN_DOOR, .value = { .kind = CHOICE, .choice = "open" } },
	{ .key = OPEN_ZORA, .value = { .kind = CHOICE, .choice = "open" } },
	{ .key = OPEN_DMT, .value = { .kind = CHOICE, .choice = "open" } },
	{ .key = STARTING_AGE, .value = { .kind = CHOICE, .choice = "child" } },
	{ .key = RAINBOW_BRIDGE, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = BRIDGE_MEDALLIONS, .value = { .kind = INT, .integer = 6 } },
	{ .key = BRIDGE_MEDALLIONS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = BRIDGE_TOKENS, .value = { .kind = INT, .integer = 100 } },
	{ .key = BRIDGE_TOKENS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_CHILD_ZELDA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_EPONA_RACE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_MASK_QUEST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = RANDOMIZE_ENEMIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMY_SIZE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_SONGS, .value = { .kind = CHOICE, .choice = "song" } },
	{ .key = SHUFFLE_REWARDS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = SHUFFLE_OCARINAS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_KOKIRI_SWORD, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_WEIRD_EGG, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_FREESTANDING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_RUPEES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_HEART_CONTAINERS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_POTS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_DAMPE_DIG_SPOTS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_FOUNTAIN_FAIRIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_ROCKS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_GRASS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_TREES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_COWS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_NPC, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_QUEST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_SCRUBS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SCRUB_PRICES, .value = { .kind = CHOICE, .choice = "random" } },
	{ .key = SHUFFLE_FAIRIES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_HOUSE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = TOKENSANITY, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = SHOPSANITY, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = SHOP_PRICES, .value = { .kind = CHOICE, .choice = "random" } },
	{ .key = ITEM_POOL, .value = { .kind = CHOICE, .choice = "balanced" } },
	{ .key = REFILL_NEEDS_ITEM, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = CHEST_SIZE_MATCHES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = MAPS_COMPASSES, .value = { .kind = CHOICE, .choice = "start_with" } },
	{ .key = SMALL_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = KEY_RINGS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = KEY_RING_FOREST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_FIRE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WATER, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SHADOW, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SPIRIT, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WELL, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GTG, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GANON, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BOSS_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = BARREN_DUNGEONS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = STARTING_INVENTORY, .value = { .kind = LIST } },
	{ .key = RANDOM_START_ITEMS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = HINT_DISTRIBUTION, .value = { .kind = CHOICE, .choice = "strong" } },
	{ .key = GOSSIP_STONES, .value = { .kind = CHOICE, .choice = "no_mask" } },
	{ .key = SKIP_CUTSCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_STORY_SCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_NPC_DIALOGS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_KAEPORA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_OPENING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_DEKU_TALK, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = QUICK_CHESTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BAG_BOMBS_NO_BRACELET, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = DODONGO_BAG_BOMBS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = GS_ANY_TIME, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_GANON_TRIALS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SARIA_SONG_OCARINA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BUNNY_HOOD_SPEED_BOOST, .value = { .kind = CHOICE, .choice = "2.0" } },
	{ .key = ANJU_ONE_CUCCO, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BIG_POE_ONE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = HARDCORE_ONE_HEART_START, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SCARCE_HEART_DROPS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_LOSE_CONTAINER_PER_HIT, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SHIELD_BLOCKS_HALF_DAMAGE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_DELETE_SAVE_ON_DEATH, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_CLIMBING_REQUIRES_LADDER, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = ICE_TRAPS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = ICE_TRAPS_PERCENT_FEWEST, .value = { .kind = INT, .integer = 2 } },
	{ .key = ICE_TRAPS_PERCENT_MOST, .value = { .kind = INT, .integer = 8 } },
};

const SettingKeyValue[*] PRESET_VALUES_STANDARD @private = {
	{ .key = LOGIC_RULES, .value = { .kind = CHOICE, .choice = "glitchless" } },
	{ .key = REACHABLE_LOCATIONS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = OPEN_FOREST, .value = { .kind = CHOICE, .choice = "closed_deku" } },
	{ .key = OPEN_DOOR, .value = { .kind = CHOICE, .choice = "open" } },
	{ .key = OPEN_ZORA, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = OPEN_DMT, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = STARTING_AGE, .value = { .kind = CHOICE, .choice = "child" } },
	{ .key = RAINBOW_BRIDGE, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = BRIDGE_MEDALLIONS, .value = { .kind = INT, .integer = 6 } },
	{ .key = BRIDGE_MEDALLIONS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = BRIDGE_TOKENS, .value = { .kind = INT, .integer = 100 } },
	{ .key = BRIDGE_TOKENS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_CHILD_ZELDA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_EPONA_RACE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_MASK_QUEST, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMY_SIZE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_SONGS, .value = { .kind = CHOICE, .choice = "song" } },
	{ .key = SHUFFLE_REWARDS, .value = { .kind = CHOICE, .choice = "reward" } },
	{ .key = SHUFFLE_OCARINAS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_KOKIRI_SWORD, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_WEIRD_EGG, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_FREESTANDING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_RUPEES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_HEART_CONTAINERS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_POTS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_DAMPE_DIG_SPOTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_FOUNTAIN_FAIRIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_ROCKS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_GRASS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_TREES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_COWS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_NPC, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_QUEST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_SCRUBS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SCRUB_PRICES, .value = { .kind = CHOICE, .choice = "random" } },
	{ .key = SHUFFLE_FAIRIES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_HOUSE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = TOKENSANITY, .value = { .kind = CHOICE, .choice = "dungeons" } },
	{ .key = SHOPSANITY, .value = { .kind = CHOICE, .choice = "2" } },
	{ .key = SHOP_PRICES, .value = { .kind = CHOICE, .choice = "random" } },
	{ .key = ITEM_POOL, .value = { .kind = CHOICE, .choice = "balanced" } },
	{ .key = REFILL_NEEDS_ITEM, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = CHEST_SIZE_MATCHES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = MAPS_COMPASSES, .value = { .kind = CHOICE, .choice = "own" } },
	{ .key = SMALL_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = KEY_RINGS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = KEY_RING_FOREST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_FIRE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WATER, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SHADOW, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SPIRIT, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WELL, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GTG, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GANON, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BOSS_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = BARREN_DUNGEONS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = STARTING_INVENTORY, .value = { .kind = LIST } },
	{ .key = RANDOM_START_ITEMS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = HINT_DISTRIBUTION, .value = { .kind = CHOICE, .choice = "balanced" } },
	{ .key = GOSSIP_STONES, .value = { .kind = CHOICE, .choice = "mask" } },
	{ .key = SKIP_CUTSCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_STORY_SCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_NPC_DIALOGS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_KAEPORA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_OPENING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_DEKU_TALK, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = QUICK_CHESTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BAG_BOMBS_NO_BRACELET, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = DODONGO_BAG_BOMBS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = GS_ANY_TIME, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_GANON_TRIALS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SARIA_SONG_OCARINA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BUNNY_HOOD_SPEED_BOOST, .value = { .kind = CHOICE, .choice = "2.0" } },
	{ .key = ANJU_ONE_CUCCO, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BIG_POE_ONE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = HARDCORE_ONE_HEART_START, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SCARCE_HEART_DROPS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_LOSE_CONTAINER_PER_HIT, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SHIELD_BLOCKS_HALF_DAMAGE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_DELETE_SAVE_ON_DEATH, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_CLIMBING_REQUIRES_LADDER, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = ICE_TRAPS, .value = { .kind = CHOICE, .choice = "scarce" } },
	{ .key = ICE_TRAPS_PERCENT_FEWEST, .value = { .kind = INT, .integer = 2 } },
	{ .key = ICE_TRAPS_PERCENT_MOST, .value = { .kind = INT, .integer = 8 } },
};

const SettingKeyValue[*] PRESET_VALUES_EXPERT @private = {
	{ .key = LOGIC_RULES, .value = { .kind = CHOICE, .choice = "glitchless" } },
	{ .key = REACHABLE_LOCATIONS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = OPEN_FOREST, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = OPEN_DOOR, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = OPEN_ZORA, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = OPEN_DMT, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = STARTING_AGE, .value = { .kind = CHOICE, .choice = "random" } },
	{ .key = RAINBOW_BRIDGE, .value = { .kind = CHOICE, .choice = "medallions" } },
	{ .key = BRIDGE_MEDALLIONS, .value = { .kind = INT, .integer = 6 } },
	{ .key = BRIDGE_MEDALLIONS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = BRIDGE_TOKENS, .value = { .kind = INT, .integer = 100 } },
	{ .key = BRIDGE_TOKENS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_CHILD_ZELDA, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_EPONA_RACE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_MASK_QUEST, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMY_SIZE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_SONGS, .value = { .kind = CHOICE, .choice = "anywhere" } },
	{ .key = SHUFFLE_REWARDS, .value = { .kind = CHOICE, .choice = "anywhere" } },
	{ .key = SHUFFLE_OCARINAS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_KOKIRI_SWORD, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_WEIRD_EGG, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_FREESTANDING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_RUPEES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_HEART_CONTAINERS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_POTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_DAMPE_DIG_SPOTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_FOUNTAIN_FAIRIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_ROCKS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_GRASS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_TREES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_COWS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_NPC, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_QUEST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_SCRUBS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SCRUB_PRICES, .value = { .kind = CHOICE, .choice = "random_wallet" } },
	{ .key = SHUFFLE_FAIRIES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_HOUSE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = TOKENSANITY, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = SHOPSANITY, .value = { .kind = CHOICE, .choice = "4" } },
	{ .key = SHOP_PRICES, .value = { .kind = CHOICE, .choice = "random_wallet" } },
	{ .key = ITEM_POOL, .value = { .kind = CHOICE, .choice = "balanced" } },
	{ .key = REFILL_NEEDS_ITEM, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = CHEST_SIZE_MATCHES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = MAPS_COMPASSES, .value = { .kind = CHOICE, .choice = "own" } },
	{ .key = SMALL_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = KEY_RINGS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = KEY_RING_FOREST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_FIRE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WATER, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SHADOW, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SPIRIT, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WELL, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GTG, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GANON, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BOSS_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = BARREN_DUNGEONS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = STARTING_INVENTORY, .value = { .kind = LIST } },
	{ .key = RANDOM_START_ITEMS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = HINT_DISTRIBUTION, .value = { .kind = CHOICE, .choice = "balanced" } },
	{ .key = GOSSIP_STONES, .value = { .kind = CHOICE, .choice = "mask" } },
	{ .key = SKIP_CUTSCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_STORY_SCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_NPC_DIALOGS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_KAEPORA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_OPENING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_DEKU_TALK, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = QUICK_CHESTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BAG_BOMBS_NO_BRACELET, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = DODONGO_BAG_BOMBS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = GS_ANY_TIME, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_GANON_TRIALS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SARIA_SONG_OCARINA, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = BUNNY_HOOD_SPEED_BOOST, .value = { .kind = CHOICE, .choice = "2.0" } },
	{ .key = ANJU_ONE_CUCCO, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BIG_POE_ONE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = HARDCORE_ONE_HEART_START, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SCARCE_HEART_DROPS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_LOSE_CONTAINER_PER_HIT, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SHIELD_BLOCKS_HALF_DAMAGE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_DELETE_SAVE_ON_DEATH, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_CLIMBING_REQUIRES_LADDER, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = ICE_TRAPS, .value = { .kind = CHOICE, .choice = "normal" } },
	{ .key = ICE_TRAPS_PERCENT_FEWEST, .value = { .kind = INT, .integer = 2 } },
	{ .key = ICE_TRAPS_PERCENT_MOST, .value = { .kind = INT, .integer = 8 } },
};

const SettingKeyValue[*] PRESET_VALUES_HELL @private = {
	{ .key = LOGIC_RULES, .value = { .kind = CHOICE, .choice = "glitchless" } },
	{ .key = REACHABLE_LOCATIONS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = OPEN_FOREST, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = OPEN_DOOR, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = OPEN_ZORA, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = OPEN_DMT, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = STARTING_AGE, .value = { .kind = CHOICE, .choice = "random" } },
	{ .key = RAINBOW_BRIDGE, .value = { .kind = CHOICE, .choice = "everything" } },
	{ .key = BRIDGE_MEDALLIONS, .value = { .kind = INT, .integer = 6 } },
	{ .key = BRIDGE_MEDALLIONS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = BRIDGE_TOKENS, .value = { .kind = INT, .integer = 100 } },
	{ .key = BRIDGE_TOKENS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_CHILD_ZELDA, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_EPONA_RACE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_MASK_QUEST, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMY_SIZE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_SONGS, .value = { .kind = CHOICE, .choice = "anywhere" } },
	{ .key = SHUFFLE_REWARDS, .value = { .kind = CHOICE, .choice = "anywhere" } },
	{ .key = SHUFFLE_OCARINAS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_KOKIRI_SWORD, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_WEIRD_EGG, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_FREESTANDING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_RUPEES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_HEART_CONTAINERS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_POTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_DAMPE_DIG_SPOTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_FOUNTAIN_FAIRIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_ROCKS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_GRASS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_TREES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_COWS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_NPC, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_QUEST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_SCRUBS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SCRUB_PRICES, .value = { .kind = CHOICE, .choice = "remake_giant" } },
	{ .key = SHUFFLE_FAIRIES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_HOUSE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = TOKENSANITY, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = SHOPSANITY, .value = { .kind = CHOICE, .choice = "4" } },
	{ .key = SHOP_PRICES, .value = { .kind = CHOICE, .choice = "remake_giant" } },
	{ .key = ITEM_POOL, .value = { .kind = CHOICE, .choice = "balanced" } },
	{ .key = REFILL_NEEDS_ITEM, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = CHEST_SIZE_MATCHES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = MAPS_COMPASSES, .value = { .kind = CHOICE, .choice = "anywhere" } },
	{ .key = SMALL_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = KEY_RINGS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = KEY_RING_FOREST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_FIRE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WATER, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SHADOW, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SPIRIT, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WELL, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GTG, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GANON, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BOSS_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = BARREN_DUNGEONS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = STARTING_INVENTORY, .value = { .kind = LIST } },
	{ .key = RANDOM_START_ITEMS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = HINT_DISTRIBUTION, .value = { .kind = CHOICE, .choice = "useless" } },
	{ .key = GOSSIP_STONES, .value = { .kind = CHOICE, .choice = "mask" } },
	{ .key = SKIP_CUTSCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_STORY_SCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_NPC_DIALOGS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_KAEPORA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_OPENING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_DEKU_TALK, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = QUICK_CHESTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BAG_BOMBS_NO_BRACELET, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = DODONGO_BAG_BOMBS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = GS_ANY_TIME, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_GANON_TRIALS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SARIA_SONG_OCARINA, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = BUNNY_HOOD_SPEED_BOOST, .value = { .kind = CHOICE, .choice = "2.0" } },
	{ .key = ANJU_ONE_CUCCO, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BIG_POE_ONE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = HARDCORE_ONE_HEART_START, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = HARDCORE_SCARCE_HEART_DROPS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = HARDCORE_LOSE_CONTAINER_PER_HIT, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SHIELD_BLOCKS_HALF_DAMAGE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = HARDCORE_DELETE_SAVE_ON_DEATH, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_CLIMBING_REQUIRES_LADDER, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = ICE_TRAPS, .value = { .kind = CHOICE, .choice = "abundant" } },
	{ .key = ICE_TRAPS_PERCENT_FEWEST, .value = { .kind = INT, .integer = 2 } },
	{ .key = ICE_TRAPS_PERCENT_MOST, .value = { .kind = INT, .integer = 8 } },
};

const SettingKeyValue[*] PRESET_VALUES_RACE @private = {
	{ .key = LOGIC_RULES, .value = { .kind = CHOICE, .choice = "glitchless" } },
	{ .key = REACHABLE_LOCATIONS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = OPEN_FOREST, .value = { .kind = CHOICE, .choice = "closed_deku" } },
	{ .key = OPEN_DOOR, .value = { .kind = CHOICE, .choice = "open" } },
	{ .key = OPEN_ZORA, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = OPEN_DMT, .value = { .kind = CHOICE, .choice = "closed" } },
	{ .key = STARTING_AGE, .value = { .kind = CHOICE, .choice = "child" } },
	{ .key = RAINBOW_BRIDGE, .value = { .kind = CHOICE, .choice = "medallions" } },
	{ .key = BRIDGE_MEDALLIONS, .value = { .kind = INT, .integer = 4 } },
	{ .key = BRIDGE_MEDALLIONS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = BRIDGE_TOKENS, .value = { .kind = INT, .integer = 100 } },
	{ .key = BRIDGE_TOKENS_RANDOM, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SKIP_CHILD_ZELDA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_EPONA_RACE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_MASK_QUEST, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = RANDOMIZE_ENEMY_SIZE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_SONGS, .value = { .kind = CHOICE, .choice = "song" } },
	{ .key = SHUFFLE_REWARDS, .value = { .kind = CHOICE, .choice = "reward" } },
	{ .key = SHUFFLE_OCARINAS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_KOKIRI_SWORD, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_WEIRD_EGG, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_FREESTANDING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_RUPEES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_HEART_CONTAINERS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_POTS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_DAMPE_DIG_SPOTS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_FOUNTAIN_FAIRIES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_ROCKS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_GRASS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_TREES, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_COWS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SHUFFLE_NPC, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_QUEST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_SCRUBS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = SCRUB_PRICES, .value = { .kind = CHOICE, .choice = "random" } },
	{ .key = SHUFFLE_FAIRIES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SHUFFLE_HOUSE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = TOKENSANITY, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = SHOPSANITY, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = SHOP_PRICES, .value = { .kind = CHOICE, .choice = "random" } },
	{ .key = ITEM_POOL, .value = { .kind = CHOICE, .choice = "balanced" } },
	{ .key = REFILL_NEEDS_ITEM, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = CHEST_SIZE_MATCHES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = MAPS_COMPASSES, .value = { .kind = CHOICE, .choice = "start_with" } },
	{ .key = SMALL_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = KEY_RINGS, .value = { .kind = CHOICE, .choice = "all" } },
	{ .key = KEY_RING_FOREST, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_FIRE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WATER, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SHADOW, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_SPIRIT, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_WELL, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GTG, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = KEY_RING_GANON, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BOSS_KEYS, .value = { .kind = CHOICE, .choice = "vanilla" } },
	{ .key = BARREN_DUNGEONS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = STARTING_INVENTORY, .value = { .kind = LIST } },
	{ .key = RANDOM_START_ITEMS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = HINT_DISTRIBUTION, .value = { .kind = CHOICE, .choice = "strong" } },
	{ .key = GOSSIP_STONES, .value = { .kind = CHOICE, .choice = "no_mask" } },
	{ .key = SKIP_CUTSCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_STORY_SCENES, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_NPC_DIALOGS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_KAEPORA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_OPENING, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_DEKU_TALK, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = QUICK_CHESTS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BAG_BOMBS_NO_BRACELET, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = DODONGO_BAG_BOMBS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = GS_ANY_TIME, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SKIP_GANON_TRIALS, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = SARIA_SONG_OCARINA, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BUNNY_HOOD_SPEED_BOOST, .value = { .kind = CHOICE, .choice = "2.0" } },
	{ .key = ANJU_ONE_CUCCO, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = BIG_POE_ONE, .value = { .kind = BOOLEAN, .boolean = true } },
	{ .key = HARDCORE_ONE_HEART_START, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SCARCE_HEART_DROPS, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_LOSE_CONTAINER_PER_HIT, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SHIELD_BLOCKS_HALF_DAMAGE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_DELETE_SAVE_ON_DEATH, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = HARDCORE_CLIMBING_REQUIRES_LADDER, .value = { .kind = BOOLEAN, .boolean = false } },
	{ .key = ICE_TRAPS, .value = { .kind = CHOICE, .choice = "off" } },
	{ .key = ICE_TRAPS_PERCENT_FEWEST, .value = { .kind = INT, .integer = 2 } },
	{ .key = ICE_TRAPS_PERCENT_MOST, .value = { .kind = INT, .integer = 8 } },
};

<* The presets (Zig: table.presets), in the window's order. Every one has the same time savers (every cutscene skip,
   Ganon's trials skipped, Gold Skulltulas day and night at either age, one Cucco for Anju, one Big Poe for the Poe
   shop, the Bunny Hood at 2x) and new Navi and tunic colors for every seed; the window's preset tooltip says so once
   (layout's PRESET_TIP_INTRO), so each tip names what sets it apart. *>
const Preset[*] PRESETS = {
	{
		.name = "Beginner",
		.tip = "A first randomizer: the world is open from the start (Kokiri Forest, Door of Time, Zora's Fountain,\n"
			"Death Mountain), child Zelda, Epona's race and the Happy Mask Shop's quest are skipped, songs stay at song spots\n"
			"and the stones and medallions where they normally are, the Kokiri Sword stays in its chest, no Gold Skulltula, shop\n"
			"or Business Scrub shuffle, every map and compass from the start, chests whose size shows what they hold, and Strong\n"
			"hints that speak without the Mask of Truth.",
		.values = &PRESET_VALUES_BEGINNER,
		.new_navi_and_tunic_colors_each_seed = true,
	},
	{
		.name = "Standard",
		.tip = "The usual randomizer: the forest exit open (Mido still wants a sword and shield), the Door of Time open, Zora's\n"
			"Fountain and Death Mountain as in the game, child Zelda and Epona's race skipped, the stones and medallions shuffled\n"
			"among the dungeon bosses, the Kokiri Sword, Business Scrubs (up to 99 rupees), the dungeon Gold Skulltulas, Dampe's\n"
			"dig spots, the cows and 2 items per shop shuffled, a few Ice Traps (Scarce), maps and compasses in their own\n"
			"dungeon, and Balanced hints (Mask of Truth needed).",
		.values = &PRESET_VALUES_STANDARD,
		.new_navi_and_tunic_colors_each_seed = true,
	},
	{
		.name = "Expert",
		.tip = "For experienced players: a random starting age (child or adult, the spoiler log says which), everything\n"
			"closed as in the game (child Zelda too), the bridge needs all six medallions, songs and the stones and medallions\n"
			"anywhere, both ocarinas, the Weird Egg, freestanding rupees, pots, rocks, bushes, trees, cows, Dampe's dig spots,\n"
			"every Gold Skulltula, 4 items per shop and Business Scrubs shuffled at random prices up to 200 rupees, Ice Traps\n"
			"(Normal), maps and compasses in their own dungeon, Balanced hints (Mask of Truth needed), and some of the game's\n"
			"own rules: bombs need the Goron Bracelet and Saria needs Zelda's visit.",
		.values = &PRESET_VALUES_EXPERT,
		.new_navi_and_tunic_colors_each_seed = true,
	},
	{
		.name = "Hell",
		.tip = "Expert, made as hard as the tested options go: the bridge needs every Gold Skulltula token, medallion and\n"
			"Spiritual Stone, maps and compasses can be anywhere, shops and Business Scrubs cost up to 1000 rupees (the remake's\n"
			"Giant Wallet prices), the hints are useless, and Link starts with one heart, finds few recovery hearts and loses half\n"
			"a heart for every hit his shield blocks. Ice Traps are Abundant, and pots, rocks, bushes, trees, cows, Dampe's dig\n"
			"spots and everything Expert shuffles are shuffled too.\n"
			"No experimental option is used.",
		.values = &PRESET_VALUES_HELL,
		.new_navi_and_tunic_colors_each_seed = true,
	},
	{
		.name = "Race",
		.tip = "For racing: built like the tournament settings of the classic randomizer, fair and fast for everyone.\n"
			"The forest exit open (Mido still wants a sword and shield), the Door of Time open, child Zelda and Epona's race\n"
			"skipped, the bridge needs 4 medallions, the stones and medallions shuffled among the dungeon bosses, songs at song\n"
			"spots, no Gold Skulltula, shop or Business Scrub shuffle (fewer places to check), every map and compass from the\n"
			"start, chests whose size shows what they hold, Strong hints without the Mask of Truth, and every time saver on. Make\n"
			"one seed and share its settings string with the other racers (turn Create Spoiler Log off on the General Settings\n"
			"tab if no one should see the spoiler).",
		.values = &PRESET_VALUES_RACE,
		.new_navi_and_tunic_colors_each_seed = true,
	},
};
