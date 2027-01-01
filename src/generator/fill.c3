// Item placement, translated from src/generator/fill.zig (frozen Zig reference 0.8.9). Two halves:
//
//   Plan     which locations are shuffled with these settings, which items go into the pool (with every setting
//            that changes them: key rings, progressive lines, the starting inventory, Barren Dungeons, ...), and
//            which item each shuffled location may take (`Plan.allowed`).
//   Filler   the assumed fill that places the pool: dungeon items, then rewards, songs and other progression (each
//            group placed where the items still to place reach it), then the junk.
//
// Every random draw comes from a stream of its own (`stream_for`) or from the Filler's seeded stream, in exactly the
// Zig order: the placements of a seed must match Zig's byte for byte for the same seed, settings and logic_version.
// The sorts are stable (`mergesort`), as Zig's `std.mem.sort` is.
//
// Memory: like Zig's generation arena, everything a Plan or a Filler makes lives in the allocator given to
// `plan_init` / `filler_init` and is never freed one by one. Pass an arena (the generator's DynamicArenaAllocator).
module goggles::generator::fill;
import goggles::game::world, goggles::game::event_locations, goggles::game::cow_spots;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::settings::settings, goggles::settings::table, goggles::settings::startinventory;
import goggles::settings::randomize;
import goggles::generator::gamedata;
import goggles::core::hash, goggles::core::rng, goggles::core::progress, goggles::core::seedinfo;
import std::collections::list, std::collections::map, std::sort;
import goggles::archipelago::archipelago_item;

<*
 The items could not be placed this time (another attempt may work); the Progress has the reason. Zig:
 FillError.PlacementFailed. The other FillError cases are the faults gamedata passes on (patchset::NOT_AS_EXPECTED,
 bytes::INVALID_DATA, world::GAME_FILES); OutOfMemory has none (C3 allocators panic).
*>
excuse PLACEMENT_FAILED;
<* A search of a list found nothing (Zig: a null index). *>
excuse NOT_IN_LIST;

<* No item at a location (Zig: a null `?ItemId`) in `Plan.fixed`, `Plan.forced` and `Filler.placed`. *>
const ItemId NO_ITEM = 0xFFFF;
<* No price (Zig: a null `?i64`) in `Plan.shop_prices` and `Plan.scrub_prices`. *>
const long NO_PRICE = -0x7FFF_FFFF_FFFF_FFFF - 1;

// ------------------------------------------------------------------------------------------- item groups

<*
 Items a shuffled shelf may not sell. Shop_Rando_ shelves are bought once (pickups), as in OotrR; the token stays off
 shelves, and so do the rewards. (Progressive items can't go on a shelf either: Plan.allowed.) Zig:
 `[_][]const u8{"Token_Gold"} ++ rewards`.
*>
const String[*] SHOP_FORBIDDEN = {
	"Token_Gold", "Stone_Forest", "Stone_Fire", "Stone_Water", "Medal_Forest", "Medal_Fire", "Medal_Water",
	"Medal_Shadow", "Medal_Spirit", "Medal_Light",
};
<*
 Fire, Ice and Light Arrows: each is a bow of its own in the game, so they only go where the Bow is needed first
 (Plan.mark_spots_that_need_the_bow).
*>
const String[*] MAGIC_ARROWS = { "Arrow_Fire", "Arrow_Ice", "Arrow_Light" };
<* OotrR: every shuffled shelf costs 10 rupees. *>
const long SHOP_PRICE = 10;
<*
 Shelves whose purchase the game needs: at least one copy of each stays on sale. The Deku Shield and the tunics are
 sold in one shop only, so they never move.
*>
const String[*] SHOP_KEEP_ONE = {
	"Shop_Weapon_Shield_Deku", "Shop_Weapon_Shield_Hylian", "Shop_Armor_Goron", "Shop_Armor_Zora",
	"Shop_Bottle_BlueFire", "Shop_Bottle_Bug", "Shop_Bottle_Fish", "Shop_Bottle_Fairy",
};
<* The Business Scrubs' price before a seed sets one (and the floor of the game's own prices read from the flows). *>
const long SCRUB_LOW_PRICE = 10;
<*
 What the remake's wallets hold: the Kokiri Wallet 200, the Adult's 500, the Giant's 1,000 rupees (dump:
 ActorMsg/PouchContent.msbt, Item_Wallet_*_Caption). A price above a wallet needs the next one in the logic.
*>
const long CHILD_WALLET = 200;
const long ADULT_WALLET = 500;
const long GIANT_WALLET = 1000;

struct PriceTop @private
{
	String mode;
	long top;
}

const PriceTop[*] PRICE_TOPS @private = {
	{ "random", 99 },
	{ "random_wallet", 200 },
	{ "random_giant", 500 },
	{ "remake_child", CHILD_WALLET },
	{ "remake_adult", ADULT_WALLET },
	{ "remake_giant", GIANT_WALLET },
};

<*
 A price option's top (the wallet it is named after): the classic game's wallets (99, 200, 500) and the remake's
 (CHILD_WALLET, ADULT_WALLET, GIANT_WALLET). NOT_IN_LIST for anything else. Zig: priceTop.
*>
fn long? price_top(String mode) @private
{
	foreach (entry : PRICE_TOPS) if (entry.mode == mode) return entry.top;
	return NOT_IN_LIST~;
}

const String[*] UPGRADES = { "Wallet_Medium", "Wallet_Large", "BombBag_Medium", "BombBag_Large" };
const String[*] REWARDS = {
	"Stone_Forest", "Stone_Fire", "Stone_Water", "Medal_Forest", "Medal_Fire", "Medal_Water",
	"Medal_Shadow", "Medal_Spirit", "Medal_Light",
};

<* Skip Child Zelda: the checks whose items a new save already owns (gamedata.grant_item). *>
const String[*] START_LOCATIONS = { "event:HC Zeldas Letter", "event:HC Malon Egg", "event:Song from Impa" };
<* Starting Age: Adult hands this check over at the start (the Master Sword is never pulled, so Rauru never talks). *>
const String RAURU_LOCATION = "Rauru (Light Medallion)";
<* Barren Dungeons: the dungeons that can be barren (Ganon's Castle never is: the game ends there). *>
const String[*] BARREN_CANDIDATES = {
	"InsideTheDekuTree", "DodongoCavern", "InsideJabuJabuBelly", "ForestTemple", "FireTemple", "WaterTemple",
	"ShadowTemple", "SpiritTemple", "BottomOfTheWell", "GerudoTrainingGround", "IceCavern",
};
<* Barren Dungeons: Random picks 1 to this many. *>
const usz BARREN_RANDOM_MAX @private = 5;

struct SpotOfDungeon @private
{
	String location;
	String dungeon;
}

<* Barren Dungeons: each dungeon's boss reward spot (an event location, so it has no dungeon of its own). *>
const SpotOfDungeon[*] BOSS_REWARD_SPOTS @private = {
	{ "Queen Gohma (Kokiri Emerald)", "InsideTheDekuTree" },
	{ "King Dodongo (Goron Ruby)", "DodongoCavern" },
	{ "Barinade (Zora Sapphire)", "InsideJabuJabuBelly" },
	{ "Phantom Ganon (Forest Medallion)", "ForestTemple" },
	{ "Volvagia (Fire Medallion)", "FireTemple" },
	{ "Morpha (Water Medallion)", "WaterTemple" },
	{ "Bongo Bongo (Shadow Medallion)", "ShadowTemple" },
	{ "Twinrova (Spirit Medallion)", "SpiritTemple" },
};
<*
 Barren Dungeons: other event locations inside a dungeon (they have no dungeon of their own either); they follow the
 barren rule like the dungeon's chests (test seed BR_reward_1 had a medallion on Sheik in a barren Ice Cavern).
*>
const SpotOfDungeon[*] DUNGEON_EVENT_SPOTS @private = {
	{ "Sheik in Ice Cavern", "IceCavern" },
};

<* The dungeon of an event location inside a dungeon (DUNGEON_EVENT_SPOTS), or a null String. *>
fn String event_spot_dungeon(String name) @private
{
	foreach (spot : DUNGEON_EVENT_SPOTS) if (spot.location == name) return spot.dungeon;
	return {};
}

<* The dungeon of a boss reward spot (BOSS_REWARD_SPOTS), or a null String. *>
fn String boss_reward_spot_dungeon(String name) @private
{
	foreach (spot : BOSS_REWARD_SPOTS) if (spot.location == name) return spot.dungeon;
	return {};
}

<*
 Open Death Mountain takes Zelda's Letter out of the seed: a Red Rupee takes its place in the pool, and Zelda's check
 is shuffled (it gets a random item) even with quest rewards off.
*>
const String OPEN_DMT_LETTER_JUNK = "Rupee_Red";
<*
 Skip Child Zelda takes the Weird Egg out of the seed: a Red Rupee takes its place. Why: the egg (handed out as the
 Wake-Up Cucco, world's HANDED_OUT_AS) only wakes Talon by the Hyrule Castle wall (Dm_HrlCastle_0020) so child Link can
 climb to Zelda, and with Skip Child Zelda Zelda is already met and Talon is already at Lon Lon Ranch, so the Cucco
 could never be used (player question, seed Q5X77VCWFE: the egg in a Castle Town pot). Nothing else in the game reads
 it (dump: only Dm_HrlCastle_0020, Goto_HyruleCastle's hatching and a castle guard's lines name it; the adult trade
 sequence never does), and the logic only needs it for meeting Zelda (logic ZELDA_MET).
*>
const String SKIP_ZELDA_EGG_JUNK = "Rupee_Red";

<*
 Is the logic version a seed key starts with ("0.9.2|<seed>|<settings>") at least `major`.`minor`.`patch`? A key
 without a readable version counts as this release's.
*>
fn bool logic_version_at_least(String seed_key, long major, long minor, long patch)
{
	String version = seed_key;
	if (try bar = seed_key.index_of_char('|')) version = seed_key[:bar];
	long[3] parts;
	usz part = 0;
	bool any_digit = false;
	foreach (c : version)
	{
		if (c == '.')
		{
			if (!any_digit || part == 2) return true;
			part++;
			any_digit = false;
			continue;
		}
		if (c < '0' || c > '9') return true;
		parts[part] = parts[part] * 10 + (long)(c - '0');
		any_digit = true;
	}
	if (part != 2 || !any_digit) return true;
	if (parts[0] != major) return parts[0] > major;
	if (parts[1] != minor) return parts[1] > minor;
	return parts[2] >= patch;
}

<*
 The item that takes `item`'s place in the seed when these settings leave it no use, or a null String when it keeps
 its place: Ruto's Letter with an open Zora's Fountain, Zelda's Letter with an open Death Mountain, the Weird Egg with
 Skip Child Zelda. Zig: replacementForUselessItem.
*>
fn String replacement_for_useless_item(Settings* st, String item)
{
	if (item == "Bottle_Letter" && st.is(OPEN_ZORA, "open")) return "Bottle";
	if (item == "ZeldaLetter" && st.is(OPEN_DMT, "open")) return OPEN_DMT_LETTER_JUNK;
	if (item == "WeirdEgg" && st.flag(SKIP_CHILD_ZELDA)) return SKIP_ZELDA_EGG_JUNK;
	return {};
}

<* Items the save can't simply be given (they need ammo, capacity, hearts, magic or a bottle slot set up too). *>
const String[*] START_DENY_PREFIXES @private = {
	"Heart_", "Token_Gold", "Bottle", "BombBag_", "Quiver_", "BulletBag_", "Wallet_", "NutBag_",
	"StickBag_", "Range_", "FairyBless_", "Arrow_", "Bombchu", "Bomb", "Deku", "Rupee_",
	"MagicJar_", "ArrowBundle", "ScrubBusinessSeed",
	// a key ring / dungeon boss key only does something through an item get (keyitems: the ActionGuide hook)
	"KeyRing_", "BossKey_",
};

struct RefillContainer @private
{
	String prefix;
	String container;
}

<*
 Refills that are useless without their container: the item a chest checks for before giving them. Bombchus count
 against the Bomb Bag; Deku Nuts and Sticks have no item of their own, only a bag that a single nut or stick picked up
 gives (a bundle found first was lost).
*>
const RefillContainer[*] REFILL_CONTAINERS @private = {
	{ "ArrowBundle", "Item_Range_Bow" },
	{ "BombBundle", "Item_BombBag_Small" },
	{ "BombchuBundle", "Item_BombBag_Small" },
	{ "DekuSeedBundle", "Item_Range_SlingShot" },
	{ "DekuNutBundle", "Item_NutBag_Small" },
	{ "DekuStickBundle", "Item_StickBag_Small" },
};
const String REFILL_FALLBACK = "Rupee_Blue";

<* Pouch actor a refill needs (e.g. arrows -> Bow), or a null String for anything else. Zig: refillContainer. *>
fn String refill_container(String item)
{
	foreach (refill : REFILL_CONTAINERS) if (item.starts_with(refill.prefix)) return refill.container;
	return {};
}

<* Maps & Compasses "Remove": what their chests hold instead, in place. *>
const String REMOVED_MAP_COMPASS_ITEM @private = "Rupee_Blue";

struct BonusItem @private
{
	String item;
	double weight;
}

<* Maps & Compasses "Start With": what their checks hold instead (item, weight). Never progression. *>
const BonusItem[*] START_WITH_BONUS @private = {
	{ "Rupee_Blue", 3 }, { "Rupee_Red", 5 },
	{ "Rupee_Purple", 4 }, { "Rupee_Gold", 2 },
	{ "BombchuBundle_Medium", 2 }, { "ArrowBundle_Large", 2 },
	{ "DekuNutBundle", 1 }, { "Heart_Piece", 1 },
};

<*
 Whether the settings shuffle `loc` by its kind of check (the setting of its category); is_shuffled_location checks
 shops, dungeon items and a few items first. Zig: categoryShuffled.
*>
fn bool category_shuffled(Settings* st, Location* loc)
{
	switch (loc.category)
	{
		case OCARINA: return st.flag(SHUFFLE_OCARINAS);
		case SONG: return !st.is(SHUFFLE_SONGS, "vanilla");
		case REWARD: return !st.is(SHUFFLE_REWARDS, "vanilla");
		// Dampé's tour Piece of Heart is also shuffled with Shuffle Dampe's Dig Spots on, so that setting shuffles every
		// spot of the tour (with it off, the spot follows Shuffle NPC Rewards as before)
		case NPC:
			return st.flag(SHUFFLE_NPC)
				|| (st.flag(SHUFFLE_DAMPE_DIG_SPOTS) && loc.name == event_locations::DAMPE_TOUR_LOCATION);
		case QUEST: return st.flag(SHUFFLE_QUEST);
		case SCRUB: return st.flag(SHUFFLE_SCRUBS);
		case EGG: return true; // Shuffle Weird Egg (is_shuffled_location checks it)
		case FAIRY: return st.flag(SHUFFLE_FAIRIES);
		case HOUSE: return st.flag(SHUFFLE_HOUSE);
		case GS:
			String tokensanity = st.choice(TOKENSANITY);
			return tokensanity == "all" || (tokensanity == "dungeons" && loc.has_dungeon())
				|| (tokensanity == "overworld" && !loc.has_dungeon());
		case FREESTANDING: return st.flag(SHUFFLE_FREESTANDING);
		case RUPEE: return st.flag(SHUFFLE_RUPEES);
		case HEART_CONTAINER: return st.flag(SHUFFLE_HEART_CONTAINERS);
		case POT: return st.flag(SHUFFLE_POTS);
		case DIG: return st.flag(SHUFFLE_DAMPE_DIG_SPOTS);
		case FOUNTAIN_FAIRY: return st.flag(SHUFFLE_FOUNTAIN_FAIRIES);
		case ROCK: return st.flag(SHUFFLE_ROCKS);
		case GRASS: return st.flag(SHUFFLE_GRASS);
		case TREE: return st.flag(SHUFFLE_TREES);
		case COW: return st.flag(SHUFFLE_COWS);
		case CHEST: return true;
		default: return false;
	}
}

<*
 Can this location hand out a progressive item? Event hand-overs (they branch on what the player owns), chests that
 check what the player owns (world::chest_can_check_owned: the small ones, and with Chest Size Matches Contents the big
 ones too), items lying in the world and shop shelves (is_ground_spot, SHOP: a stand-in item whose item get or purchase
 hands over the next tier, progressive_pickups) can; the other big chests and the invisible ones can't. See
 logic/progressive. Zig: canGiveProgressive.
*>
fn bool can_give_progressive(Settings* st, Location* loc)
{
	// Dampé's dig spots: their hand-over is made by the tour's flow edit (qol.dampePrizeAtShieldGrave), after the
	// progressive hand-overs are branched, so it can only give one item
	if (loc.category == DIG) return false;
	return loc.kind == Kind.EVENT || loc.kind == Kind.SHOP || loc.kind == Kind.COW || is_ground_spot(loc)
		|| world::chest_can_check_owned(loc, st.flag(CHEST_SIZE_MATCHES));
}

<*
 An item lying in the world: a freestanding spot, a rupee spot, a boss Heart Container spot, a Gold Skulltula's or a
 pot's drop. A progressive item there is its line's own pickup (progressive Chain.ground_pickup_item). Zig:
 isGroundSpot.
*>
fn bool is_ground_spot(Location* loc)
{
	switch (loc.kind)
	{
		case FREESTANDING:
		case RUPEE:
		case HEART_CONTAINER:
		case GS:
		case POT:
		case FAIRY:
		case ROCK:
		case GRASS:
		case TREE: // a tree drops its item as a pot does (patches_trees)
			return true;
		case CHEST:
		case EVENT:
		case SHOP:
		case COW: // a cow hands its item over in its event (patches_cows), as a character's gift
			return false;
	}
}

<*
 A spot whose item is a token-based pickup (a Gold Skulltula's drop, patches): it refuses the junk with no pickup of
 its own (Plan.gs_refuses). A pot drops an ordinary world pickup, which any item has. Zig: dropsTokenPickup.
*>
fn bool drops_token_pickup(Location* loc) => loc.kind == Kind.GS;

<* The upgrade line of a progressive item, or null for any other item. Zig: progressiveChainOf. *>
fn Chain* progressive_chain_of(Plan* plan, ItemId item) => plan.world.chain_of_progressive_item(plan.item_name(item));

<* Never shuffled. The Gerudo Membership Card does nothing by itself (the guards check the carpenter rescue). *>
const String[*] ALWAYS_VANILLA @private = { "Token_Gerudo" };

<* Junk with a floating form a Gold Skulltula can drop. *>
const String[*] GS_FLOATING_JUNK @private = { "Shield_Deku", "Shield_Hylian" };

struct NativeDrop @private
{
	String item;
	String actor;
}

<* The consumables with a world pickup of their own. *>
const NativeDrop[*] NATIVE_DROPS @private = {
	{ "BombBundle_Small", "Obj_Bomb" }, { "DekuStickBundle_Small", "Obj_DekuStick" },
	{ "DekuNutBundle", "Obj_DekuNut" }, { "DekuSeedBundle", "Obj_DekuSeed" },
	{ "BombchuBundle_Small", "Obj_Bombchu" },
};

fn bool in_list(String name, String[] list) @private
{
	foreach (entry : list) if (entry == name) return true;
	return false;
}

fn bool starts_with_any(String text, String[] prefixes) @private
{
	foreach (prefix : prefixes) if (text.starts_with(prefix)) return true;
	return false;
}

<* The first index of `item` in `items` (Zig: std.mem.indexOfScalar), or NOT_IN_LIST. *>
fn usz? index_of_item(ItemId[] items, ItemId item) @private
{
	foreach (usz index, entry : items) if (entry == item) return index;
	return NOT_IN_LIST~;
}

<* The first index of `value` in `values`, or NOT_IN_LIST. *>
fn usz? index_of_index(usz[] values, usz value) @private
{
	foreach (usz index, entry : values) if (entry == value) return index;
	return NOT_IN_LIST~;
}

fn bool is_song(String name) => name.starts_with("Melody_");

<* Heart Container or Piece of Heart (item key): what Start With One Heart keeps out of the start. *>
fn bool is_heart_item(String name) => name == "Heart_Container" || name == "Heart_Piece";

fn bool is_reward(String name) => in_list(name, &REWARDS);

<* A dungeon's own item. Zig: DungeonItem (.small_keys, .boss_keys, .maps_compasses). *>
enum DungeonItem : char
{
	SMALL_KEYS,
	BOSS_KEYS,
	MAPS_COMPASSES,
}

<*
 With the "Own Dungeon" choice, does this kind of dungeon item move to another spot of its dungeon? Small keys stay
 where they are in the original: the logic has no door-by-door key model (OotrR and Clawshot count each dungeon's
 locked doors), so a shuffled key could land behind the very door it opens. Boss keys go to chests only
 (own_dungeon_item_fits_location). Zig: ownDungeonModeShuffles.
*>
fn bool own_dungeon_mode_shuffles(DungeonItem dungeon_item) => dungeon_item != SMALL_KEYS;

<* The kind of dungeon item `name` is, or NOT_IN_LIST. Zig: dungeonItemType (null). *>
fn DungeonItem? dungeon_item_type(String name)
{
	if (name.starts_with("Dungeon_SmallKey")) return SMALL_KEYS;
	if (name.starts_with("Dungeon_BossKey")) return BOSS_KEYS;
	if (name.starts_with("Dungeon_Map") || name.starts_with("Dungeon_Compass")) return MAPS_COMPASSES;
	return NOT_IN_LIST~;
}

<* Is `name` a dungeon item of kind `dungeon_item`? (Zig: `dungeonItemType(name) == .x`, false for null.) *>
fn bool is_dungeon_item_of(String name, DungeonItem dungeon_item) @private
{
	if (try found = dungeon_item_type(name)) return found == dungeon_item;
	return false;
}

<* The Key Ring Dungeons choices, in logic KEY_DUNGEONS order. *>
const SettingKey[*] KEY_RING_SETTINGS @private = {
	KEY_RING_FOREST, KEY_RING_FIRE, KEY_RING_WATER, KEY_RING_SHADOW, KEY_RING_SPIRIT, KEY_RING_WELL, KEY_RING_GTG,
	KEY_RING_GANON,
};
// one Key Ring Dungeons setting per key dungeon
$assert(KEY_RING_SETTINGS.len == logic::KEY_DUNGEON_COUNT);

<*
 The size of Zig's `bufPrint` buffers that put a random stream's name in front of the seed key (`key_buf: [1024]u8`).
 A longer text falls back to the seed key alone, as Zig's `catch seed_key` did.
*>
const usz STREAM_KEY_BUFFER_SIZE @private = 1024;

<*
 The random stream named `prefix` ("starting_age|", "shops|", ...) for this seed: Zig's
 `Rng.fromText(std.fmt.bufPrint(&key_buf, "<prefix>{s}", .{seed_key}) catch seed_key)`.
*>
fn Rng stream_for(String prefix, String seed_key) @private
{
	char[STREAM_KEY_BUFFER_SIZE] key_buffer;
	usz length = prefix.len + seed_key.len;
	if (length > key_buffer.len) return rng::from_text(seed_key);
	key_buffer[:prefix.len] = prefix[..];
	key_buffer[prefix.len:seed_key.len] = seed_key[..];
	return rng::from_text(key_buffer[:length]);
}

<*
 Does this seed start as adult Link? Starting Age: Random is drawn from the seed with a stream of its own, so it never
 changes other choices. The generator asks it before the fill too (Kokiri Forest is Open on adult starts). Zig:
 startsAsAdult.
*>
fn bool starts_as_adult(Settings* st, String seed_key)
{
	String mode = st.choice(STARTING_AGE);
	if (mode == "adult") return true;
	if (mode != "random") return false;
	Rng stream = stream_for("starting_age|", seed_key);
	return stream.below(2) == 1;
}

<* Small Keys as key rings (Any Dungeon, Overworld, Anywhere). Zig: keyRingMode. *>
fn bool key_ring_mode(Settings* st)
	=> st.is(SMALL_KEYS, "any_dungeon") || st.is(SMALL_KEYS, "overworld") || st.is(SMALL_KEYS, "anywhere");

<* Boss Keys as items of their own (Any Dungeon, Anywhere). Zig: bossKeyItemMode. *>
fn bool boss_key_item_mode(Settings* st) => st.is(BOSS_KEYS, "any_dungeon") || st.is(BOSS_KEYS, "anywhere");

fn SettingKey setting_of(DungeonItem dungeon_item) @private
{
	switch (dungeon_item)
	{
		case SMALL_KEYS: return SettingKey.SMALL_KEYS;
		case BOSS_KEYS: return SettingKey.BOSS_KEYS;
		case MAPS_COMPASSES: return SettingKey.MAPS_COMPASSES;
	}
}

<*
 Zig's `std.fmt.parseInt(T, text, 10) catch 0` for the digit-only option values the settings table has ("1".."4" for
 Items Shuffled Per Shop, "1".."5" for Barren Dungeons); anything that isn't a plain decimal number is 0.
*>
fn long parse_count_or_zero(String text) @private
{
	if (text.len == 0) return 0;
	long value = 0;
	foreach (character : text)
	{
		if (character < '0' || character > '9') return 0;
		value = value * 10 + (long)(character - '0');
	}
	return value;
}

<*
 A price for `mode`: a random one from 0 up to what the wallet it names holds (price_top), `low` for anything else.
 Derived from a hash of the seed key and the location, so it never depends on the order things are placed in. Zig:
 price (a "<what>-price|<seed key>|<location id>" text in a 1024-byte buffer; a longer one gives `low`).
*>
fn long price_for(String mode, String what, String seed_key, String loc_id, long low, long step) @private
{
	long? highest = price_top(mode);
	if (catch highest) return low;
	// from 0: a random price can be free (the feature request: "truly random per tier of wallet")
	long lowest = 0;
	char[STREAM_KEY_BUFFER_SIZE] text_buffer;
	String[4] parts = { what, "-price|", seed_key, "|" };
	usz length = 0;
	foreach (part : parts) length += part.len;
	length += loc_id.len;
	if (length > text_buffer.len) return low;
	usz at = 0;
	foreach (part : parts)
	{
		text_buffer[at:part.len] = part[..];
		at += part.len;
	}
	text_buffer[at:loc_id.len] = loc_id[..];
	char[hash::DIGEST_SIZE] digest = hash::sha256_digest(text_buffer[:length]);
	ulong number = 0;
	for (usz index = 0; index < 8; index++) number = (number << 8) | (ulong)digest[index];
	if (step > 1)
	{
		ulong choices = (ulong)((highest - lowest) / step + 1);
		return lowest + step * (long)(number % choices);
	}
	return lowest + (long)(number % (ulong)(highest - lowest + 1));
}

// --------------------------------------------------------------------------------------------------- the plan

alias ItemIdList = List{ItemId};
alias IndexList = List{usz};
alias ItemFlagCache = HashMap{ItemId, bool};
alias ItemCountMap = HashMap{ItemId, usz};
alias ItemActorCache = HashMap{ItemId, String};

<* Item Restrictions, resolved: one forbidden item at one location. Zig: Plan.ResolvedRestriction. *>
struct ResolvedRestriction
{
	usz location_index;
	ItemId item;
}

struct Plan
{
	Allocator allocator;
	World* world;
	Settings* st;
	String seed_key;
	Options options;
	<* per location (index into world.locations) *>
	LocationRule[] rules;
	<* a price above the Kokiri Wallet needs the Adult's Wallet (or the Giant's) *>
	bool[] needs_wallet;
	<* a price above the Adult's Wallet: the Giant's Wallet (Random, Giant's Wallet prices) *>
	bool[] needs_giant_wallet;
	bool[] shop_chosen;
	<* NO_PRICE where none *>
	long[] shop_prices;
	<* NO_PRICE where none *>
	long[] scrub_prices;
	<* unshuffled locations and their item (NO_ITEM elsewhere) *>
	ItemId[] fixed;
	<* unshuffled locations that still get a different item (patched like placements; NO_ITEM elsewhere) *>
	ItemId[] forced;
	IndexList shuffled;
	bool[] is_shuffled;
	bool[] excluded;
	bool[] user_excluded;
	<* Item Restrictions: the locations with at least one (a quick test before `restrictions` is searched) *>
	bool[] restricted;
	<*
	 Item Restrictions, resolved: each forbidden item per location (a progressive line's item included when the entry
	 names one of its tiers and the pool holds the line)
	*>
	List{ResolvedRestriction} restrictions;
	<* Item Restrictions entries that do nothing (an unknown name, an unshuffled location), with why, for the log *>
	List{String} restriction_problems;
	<*
	 spots that need bombs or the Megaton Hammer to get at (a bombable rock or wall): the first Bomb Bag never goes
	 there (mark_spots_behind_bomb_rocks)
	*>
	bool[] behind_bomb_rock;
	<*
	 spots the logic can only reach with the Bow: the only spots that take Fire, Ice or Light Arrows
	 (mark_spots_that_need_the_bow)
	*>
	bool[] needs_the_bow;
	<*
	 Kokiri Forest: Closed: the spots in the forest or the Lost Woods (no dungeon, no shop) that child Link reaches with
	 only the Starting Inventory: the only spots for the Kokiri Sword and the Slingshot then
	 (mark_forest_start_spots)
	*>
	bool[] forest_start_spot;
	bool[] start_locs;
	<*
	 Logic version 0.9.2 on: a three-tier line's copy may go in any chest that can give a progressive item. Since 0.8.5 a
	 chest drops the line's stand-in item, which hands over whatever tier is next (patches), so the first tier too; the
	 older rule (keep_chests_that_need_one_copy) was made for the game's one-check conditional chest
	*>
	bool chests_give_every_tier;
	<* Barren Dungeons: shuffled spots in a barren dungeon, which hold rupees only (barren_refuses) *>
	bool[] barren;
	<* the barren dungeons' folders, sorted (for the altar text and the spoiler log) *>
	String[] barren_dungeons;
	<*
	 Barren Dungeons with rewards kept at the reward spots (Vanilla, Dungeon Reward Locations) or songs at the song spots
	 (Vanilla, Song Locations): the barren dungeons' own rewards and songs, which leave those spots and may go anywhere
	 outside the barren dungeons
	*>
	ItemId[] displaced;
	<*
	 Starting Inventory: the items a new game starts with, as the logic counts them (a progressive line's item when the
	 pool holds that line), in hand-over order (apply_starting_inventory)
	*>
	ItemId[] start_inventory;
	<* Starting Inventory names that are no item of this game (the generator's log lists them) *>
	String[] start_inventory_unknown;
	ItemIdList pool;
	<* excluded spots that could only hold a song or a boss reward (their exclusion is ignored) *>
	List{String} exclusion_ignored;
	ItemFlagCache grantable_cache;
	ItemFlagCache sold_once_cache;
	ItemFlagCache gs_refuses_cache;
	<* `copies` has been counted (Zig: `copies != null`) *>
	bool has_copies;
	<* how many copies of each item the seed has (pool and fixed spots), counted on first use *>
	ItemCountMap copies;
	<* Potsanity: per item, the actor whose IsGet flag shows it owned (a null String for none) *>
	ItemActorCache owned_flag_actor_cache;
	<* a test seed's chosen placements in settings.txt form ("" for a normal seed; apply_test_placements) *>
	String test_placements_text;
	<*
	 the settings as chosen, before their Random options were rolled into `st` (settings/randomize): the spoiler's
	 Settings list shows these (null: `st`), and `random_rolls` what this seed rolled
	*>
	Settings* chosen_settings;
	Roll[] random_rolls;
	<*
	 Ice Traps: per location, the item a trap placed there looks like (NO_ITEM where no trap is), chosen once the items
	 are placed (choose_ice_trap_looks, fill_ice_traps.c3)
	*>
	ItemId[] ice_trap_looks;
	<* how many junk items became Ice Traps (turn_junk_into_ice_traps; Random draws the number) *>
	usz ice_traps_made;
	<* the share of checks the Ice Traps setting asked for, in tenths of a percent (Random draws it; 0 for Off) *>
	usz ice_trap_share;
	<* how many checks the pool filled when the traps were made (the share's base) *>
	usz ice_trap_checks;
}

fn bool[] new_flags(Allocator allocator, usz count) @private => alloc::new_array(allocator, bool, (sz)count);

fn ItemId[] new_item_slots(Allocator allocator, usz count) @private
{
	ItemId[] slots = alloc::alloc_array(allocator, ItemId, (sz)count);
	slots[..] = NO_ITEM;
	return slots;
}

fn long[] new_price_slots(Allocator allocator, usz count) @private
{
	long[] slots = alloc::alloc_array(allocator, long, (sz)count);
	slots[..] = NO_PRICE;
	return slots;
}

<*
 Works out the shuffle for these settings (see the module comment). `st` and `seed_key` must outlive the plan. The
 world's item table gains the items the pool needs. Zig: Plan.init.
*>
fn Plan*? plan_init(Allocator allocator, World* game_world, Settings* st, String seed_key)
{
	usz location_count = (usz)game_world.locations.len();
	// Swimming Requires Bronze Scale: this seed's scale line has three tiers. Set for every plan, as the window keeps
	// one World for all its seeds.
	game_world.bronze_scale_line = st.flag(HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE);
	Plan* self = alloc::new(allocator, Plan);
	*self = {
		.allocator = allocator,
		.world = game_world,
		.st = st,
		.seed_key = seed_key,
		.options = logic::options_from_settings(st),
		.rules = alloc::alloc_array(allocator, LocationRule, (sz)location_count),
		.needs_wallet = new_flags(allocator, location_count),
		.needs_giant_wallet = new_flags(allocator, location_count),
		.shop_chosen = new_flags(allocator, location_count),
		.shop_prices = new_price_slots(allocator, location_count),
		.scrub_prices = new_price_slots(allocator, location_count),
		.fixed = new_item_slots(allocator, location_count),
		.forced = new_item_slots(allocator, location_count),
		.is_shuffled = new_flags(allocator, location_count),
		.excluded = new_flags(allocator, location_count),
		.user_excluded = new_flags(allocator, location_count),
		.restricted = new_flags(allocator, location_count),
		.behind_bomb_rock = new_flags(allocator, location_count),
		.needs_the_bow = new_flags(allocator, location_count),
		.forest_start_spot = new_flags(allocator, location_count),
		.start_locs = new_flags(allocator, location_count),
		.barren = new_flags(allocator, location_count),
		.ice_trap_looks = new_item_slots(allocator, location_count),
		.test_placements_text = "",
	};
	self.shuffled.init(allocator);
	self.restrictions.init(allocator);
	self.restriction_problems.init(allocator);
	self.pool.init(allocator);
	self.exclusion_ignored.init(allocator);
	self.grantable_cache.init(allocator);
	self.sold_once_cache.init(allocator);
	self.gs_refuses_cache.init(allocator);
	self.copies.init(allocator);
	self.owned_flag_actor_cache.init(allocator);

	// a seed of an older logic version (the Zig comparisons' "0.8.8") keeps the dungeon needs it was made with
	self.options.dungeon_needs_0_9_2 = logic_version_at_least(seed_key, 0, 9, 2);
	self.chests_give_every_tier = logic_version_at_least(seed_key, 0, 9, 2);
	self.choose_key_items();
	self.choose_starting_age();
	foreach (usz index, &loc : game_world.locations) self.rules[index] = location_rule_for(loc, &game_world.items);
	self.choose_shop_slots();
	self.choose_scrub_prices();

	ItemTable* items = &game_world.items;
	ItemId? zelda_letter = items.lookup("ZeldaLetter");
	ItemId? bottle_letter = items.lookup("Bottle_Letter");
	ItemId? weird_egg = items.lookup("WeirdEgg");
	ItemId bottle = items.intern("Bottle");
	foreach (usz index, &loc : game_world.locations)
	{
		// Open Death Mountain: Zelda's Letter has no use (the gate and the mask shop are open), so her check is shuffled
		// even with quest rewards off: it gets a random item and the letter leaves the pool
		bool zelda_letter_unused = false;
		if (try letter = zelda_letter) zelda_letter_unused = loc.vanilla == letter && st.is(OPEN_DMT, "open");
		if (self.is_shuffled_location(loc, index)! || zelda_letter_unused)
		{
			self.shuffled.push(index);
			self.is_shuffled[index] = true;
			continue;
		}
		self.fixed[index] = loc.vanilla;
		if (is_dungeon_item_of(items.name(loc.vanilla), MAPS_COMPASSES) && st.is(MAPS_COMPASSES, "remove"))
		{
			// Maps & Compasses "Remove": the map's or compass's chest holds junk where it is (test report, EPONAPOE1:
			// shuffled, the chests got random items, which is what "Start With" is for)
			ItemId junk = items.intern(REMOVED_MAP_COMPASS_ITEM);
			self.fixed[index] = junk;
			self.forced[index] = junk;
		}
		if (try letter = bottle_letter)
		{
			if (loc.vanilla == letter && st.is(OPEN_ZORA, "open"))
			{
				// King Zora is already moved: the letter would be a dead item, give an empty bottle
				self.fixed[index] = bottle;
				self.forced[index] = bottle;
			}
		}
		if (try egg = weird_egg)
		{
			if (loc.vanilla == egg)
			{
				// Malon's own egg (Shuffle Weird Egg off) with Skip Child Zelda: its Cucco has no use either
				String junk_name = replacement_for_useless_item(st, "WeirdEgg");
				if (junk_name.ptr != null)
				{
					ItemId junk = items.intern(junk_name);
					self.fixed[index] = junk;
					self.forced[index] = junk;
				}
			}
		}
	}
	foreach (index : self.shuffled)
	{
		Location* loc = self.location(index);
		if (st.is_excluded(loc.id) || st.is_excluded(loc.name)) self.excluded[index] = true;
	}
	if (st.flag(SKIP_CHILD_ZELDA))
	{
		foreach (usz index, &loc : game_world.locations)
		{
			if (in_list(loc.id, &START_LOCATIONS)) self.start_locs[index] = true;
		}
	}
	if (self.options.start_adult)
	{
		// an adult start never pulls the Master Sword, so Rauru never talks: his check is handed over at the start like
		// Skip Child Zelda's
		foreach (usz index, &loc : game_world.locations)
		{
			if (loc.name == RAURU_LOCATION) self.start_locs[index] = true;
		}
	}
	foreach (index : self.shuffled) self.pool.push(self.location(index).vanilla);
	self.adjust_pool()!;
	self.apply_starting_inventory();

	// An excluded spot that can only take a song or a boss reward (Shuffle Songs: Song Locations, rewards at the reward
	// spots) can never be free of progression: excluding even one made every seed fail. Such a spot keeps its exclusion
	// off (the generator logs which).
	ItemIdList junk_items;
	junk_items.init(allocator);
	foreach (item : self.pool)
	{
		String name = items.name(item);
		if (logic::is_progression(item) || @ok(dungeon_item_type(name)) || is_reward(name)) continue;
		if (!junk_items.contains(item)) junk_items.push(item);
	}
	if (junk_items.len() > 0)
	{
		foreach (index : self.shuffled)
		{
			if (!self.excluded[index]) continue;
			bool any_junk_fits = false;
			foreach (junk : junk_items)
			{
				if (self.allowed(index, junk)!)
				{
					any_junk_fits = true;
					break;
				}
			}
			if (!any_junk_fits)
			{
				self.exclusion_ignored.push(self.location(index).name);
				self.excluded[index] = false;
			}
		}
	}
	self.user_excluded[..] = self.excluded[..];
	self.resolve_item_restrictions();
	self.mark_spots_behind_bomb_rocks();
	self.mark_spots_that_need_the_bow();
	self.mark_forest_start_spots();
	self.choose_barren_dungeons()!;
	return self;
}

<*
 Item Restrictions: each "Location | Item" entry as location indexes and item ids. After the pool is built, so a tier's
 name can also stand for its progressive line. An entry that matches nothing is only logged: an old settings file or a
 typo must not stop a seed. Nothing happens without entries, so other seeds keep their placements.
*>
fn void Plan.resolve_item_restrictions(&self)
{
	String[] entries = self.st.item_restrictions();
	if (entries.len == 0) return;
	World* game_world = self.world;
	foreach (entry : entries)
	{
		ItemRestriction? restriction = settings::parse_item_restriction(entry);
		if (catch restriction)
		{
			self.add_restriction_problem("\"%s\": not \"Location | Item\"", entry);
			continue;
		}
		usz? location_index = self.location_index_named(restriction.location);
		if (catch location_index)
		{
			self.add_restriction_problem("\"%s\": no location of that name", entry);
			continue;
		}
		if (!self.is_shuffled[location_index])
		{
			self.add_restriction_problem("\"%s\": that location isn't shuffled with these settings", entry);
			continue;
		}
		bool matched = false;
		// a Progressive line's name covers every tier, so one rule keeps "any Bomb Bag" away with Progressive Items on
		// or off
		foreach (&chain : game_world.progressive_lines())
		{
			if (chain.key != restriction.item && chain.display_name != restriction.item) continue;
			matched = true;
			if (try line_item = game_world.items.lookup(chain.key)) self.add_restriction(location_index, line_item);
			foreach (tier : chain.tiers)
			{
				if (try tier_item = game_world.items.lookup(tier.key)) self.add_restriction(location_index, tier_item);
			}
		}
		for (sz id_index = 0; id_index < game_world.items.count(); id_index++)
		{
			ItemId id = (ItemId)id_index;
			String key = game_world.items.name(id);
			String display_name = game_world.item_name_by_id(self.allocator, id);
			if (key != restriction.item && display_name != restriction.item) continue;
			matched = true;
			self.add_restriction(location_index, id);
			// with Progressive Items the pool holds the line, not the tier: keep the line away too
			Chain* chain = game_world.chain_of_tier_item(key);
			if (chain != null)
			{
				if (try line_item = game_world.items.lookup(chain.key))
				{
					if (self.pool.contains(line_item)) self.add_restriction(location_index, line_item);
				}
			}
		}
		if (!matched) self.add_restriction_problem("\"%s\": no item of that name", entry);
	}
}

<* The index of the location whose name or id is `name`, or NOT_IN_LIST. *>
fn usz? Plan.location_index_named(&self, String name)
{
	foreach (usz index, &loc : self.world.locations)
	{
		if (loc.name == name || loc.id == name) return index;
	}
	return NOT_IN_LIST~;
}

<*
 A state that owns every item the logic reads, three copies each (a hundred Gold Skulltula Tokens), except `left_out`:
 enough copies for every tier and every token count.
*>
fn State Plan.state_with_everything_but(&self, Item[] left_out)
{
	State everything = logic::new_state(self.allocator, (usz)self.world.items.count(), &self.options);
	for (usz index = 0; index < logic::ITEM_COUNT; index++)
	{
		ItemId item = (ItemId)index;
		bool skipped = false;
		foreach (left_out_item : left_out) if (left_out_item.id() == item) skipped = true;
		if (skipped) continue;
		// enough copies for every tier and every token count
		usz copies = item == Item.TOKEN_GOLD.id() ? 100 : 3;
		for (usz copy = 0; copy < copies; copy++) everything.add_keeping_cache(item);
	}
	everything.clear_cache();
	return everything;
}

<*
 The base rule "the first Bomb Bag is never behind a bombable rock": a shuffled spot is behind one when the logic can't
 reach it with every item except the bomb bags and the Megaton Hammer (the logic's only other way through a rock). Why
 a rule of its own, not only the logic: a logic mistake once let a seed hide its only Bomb Bag under the Lost Woods
 scrub's rock (child Link's Hammer), and a second bag tier owned first could do the same. Leaving the Hammer out keeps
 that kind of mistake from opening a rock here.
*>
fn void Plan.mark_spots_behind_bomb_rocks(&self)
{
	Item[*] rock_breakers = { BOMB_BAG_SMALL, BOMB_BAG_MEDIUM, BOMB_BAG_LARGE, PROGRESSIVE_BOMB_BAG, HAMMER };
	State everything = self.state_with_everything_but(&rock_breakers);
	defer everything.deinit(self.allocator);
	foreach (index : self.shuffled)
	{
		if (!logic::check(&everything, self.rules[index])) self.behind_bomb_rock[index] = true;
	}
}

<*
 The base rule "Fire, Ice and Light Arrows only after the Bow" (0.8.6 report: magic arrows found first let Link shoot
 without the Bow). Why: the game's own item table makes each magic arrow a bow of its own (PouchActorInfo Item_Arrow_*:
 WeaponType Bow, ShootableActor NormalArrow), and its pause-menu slot has no Bow check, because the normal game always
 gives the Bow first. So the arrows only go where the logic needs the Bow to get them: a shuffled spot qualifies when
 the logic can't reach it with every item except the Bow.
*>
fn void Plan.mark_spots_that_need_the_bow(&self)
{
	Item[*] the_bow = { RANGE_BOW };
	State everything_but_the_bow = self.state_with_everything_but(&the_bow);
	defer everything_but_the_bow.deinit(self.allocator);
	foreach (index : self.shuffled)
	{
		if (!logic::check(&everything_but_the_bow, self.rules[index])) self.needs_the_bow[index] = true;
	}
}

<*
 Closed Kokiri Forest: the Deku Tree needs the Kokiri Sword and the Slingshot, and the forest can't be left before the
 Deku Tree is done. The logic alone would let either one lie behind other items found in the forest first (a Lost Woods
 spot behind Saria's Song, say), or in the Deku Tree's Slingshot chest, whose room Link can't leave without the
 Slingshot (0.9.2 player report). So with a closed forest both go only to spots in the forest or the Lost Woods that
 child Link reaches with nothing but the Starting Inventory: no dungeon spot, no shop shelf (its price is never sure).
*>
fn void Plan.mark_forest_start_spots(&self)
{
	if (!self.st.is(OPEN_FOREST, "closed") || !self.options.dungeon_needs_0_9_2) return;
	State start = logic::new_state(self.allocator, (usz)self.world.items.count(), &self.options);
	defer start.deinit(self.allocator);
	foreach (item : self.start_inventory) start.add_keeping_cache(item);
	start.clear_cache();
	foreach (index : self.shuffled)
	{
		Location* loc = self.location(index);
		if (loc.has_dungeon() || !loc.has_region() || !logic::is_forest_region(loc.region)) continue;
		if (loc.kind == Kind.SHOP) continue;
		if (self.reachable(index, &start)) self.forest_start_spot[index] = true;
	}
}

<* The Deku Tree's own needs that a closed forest keeps on its start spots (mark_forest_start_spots). *>
fn bool is_forest_start_item(String name) => name == Item.SWORD_KOKIRI.key() || name == Item.RANGE_SLING_SHOT.key();

<* Does a new game start with the Bow (Starting Inventory)? Then the magic arrows may go anywhere. *>
fn bool Plan.starts_with_the_bow(&self)
{
	foreach (item : self.start_inventory) if (self.item_name(item) == Item.RANGE_BOW.key()) return true;
	return false;
}

<* Fire, Ice or Light Arrows, which the game lets Link shoot on their own (mark_spots_that_need_the_bow). *>
fn bool Plan.is_magic_arrow(&self, ItemId item) => in_list(self.item_name(item), &MAGIC_ARROWS);

<* Does a new game start with a Bomb Bag (Starting Inventory)? *>
fn bool Plan.starts_with_bomb_bag(&self)
{
	foreach (item : self.start_inventory) if (self.is_first_bomb_bag(item)) return true;
	return false;
}

<* The first Bomb Bag: the first tier, or any copy of the Progressive Bomb Bag (whichever is found first is it). *>
fn bool Plan.is_first_bomb_bag(&self, ItemId item)
{
	String name = self.item_name(item);
	return name == Item.BOMB_BAG_SMALL.key() || name == Item.PROGRESSIVE_BOMB_BAG.key();
}

fn void Plan.add_restriction(&self, usz location_index, ItemId item)
{
	foreach (restriction : self.restrictions)
	{
		if (restriction.location_index == location_index && restriction.item == item) return;
	}
	self.restrictions.push({ .location_index = location_index, .item = item });
	self.restricted[location_index] = true;
}

fn void Plan.add_restriction_problem(&self, String format, args...) @format(1)
{
	self.restriction_problems.push(string::format(self.allocator, format, ...args));
}

<* Does Item Restrictions keep `item` away from location `location_index`? *>
fn bool Plan.is_restricted(&self, usz location_index, ItemId item)
{
	if (!self.restricted[location_index]) return false;
	foreach (restriction : self.restrictions)
	{
		if (restriction.location_index == location_index && restriction.item == item) return true;
	}
	return false;
}

<* Starting Age: Random is drawn from the seed with a stream of its own, so it never changes other choices. *>
fn void Plan.choose_starting_age(&self)
{
	self.options.start_adult = starts_as_adult(self.st, self.seed_key);
}

<*
 Starting Inventory: the chosen items (settings/startinventory) as the logic counts them, and one copy of each out of
 the pool, a Blue Rupee in its place, so the seed doesn't hide a second one; one the pool doesn't hold leaves its
 unshuffled spot (clear_one_fixed_copy; before logic version 0.9.2, every unshuffled copy). Why a progressive line's item: the logic
 counts that line by its copies once Progressive Items put it in the pool. A song stays in the pool with Song
 Locations (every song spot needs a song; the start copy is a spare). Nothing happens without a starting inventory, so
 other seeds keep their placements.
*>
fn void Plan.apply_starting_inventory(&self)
{
	String[] chosen = self.st.starting_inventory();
	if (chosen.len == 0) return;
	Allocator allocator = self.allocator;
	self.start_inventory_unknown = startinventory::unknown_names(allocator, chosen);
	StartingInventoryCounts counts = startinventory::counts_of(chosen);
	String[] keys = startinventory::item_keys_of(allocator, &counts);
	ItemId blue_rupee = self.world.items.intern(REFILL_FALLBACK);
	// before 0.9.2 every unshuffled copy of a start item was cleared, also when the pool gave one up already
	bool one_copy_per_start_item = logic_version_at_least(self.seed_key, 0, 9, 2);
	ItemIdList counted;
	counted.init(allocator);
	List{String} unknown;
	unknown.init(allocator);
	unknown.push_all(self.start_inventory_unknown);

	foreach (key : keys)
	{
		// Hardcore: Start With One Heart means one heart, whatever the start brings: the heart items aren't handed over
		// and stay in the pool, to be found
		if (self.st.flag(HARDCORE_ONE_HEART_START) && is_heart_item(key)) continue;
		ItemId tier_item;
		if (try known = self.world.items.lookup(key))
		{
			tier_item = known;
		}
		else
		{
			String actor = string::format(allocator, "Item_%s", key);
			if (!self.world.actor_exists(actor))
			{
				unknown.push(key);
				continue;
			}
			tier_item = self.world.items.intern(key);
		}
		ItemId item = tier_item;
		Chain* chain = self.world.chain_of_tier_item(key);
		if (chain != null)
		{
			if (try line_item = self.world.items.lookup(chain.key))
			{
				if (self.pool.contains(line_item)) item = line_item;
			}
		}
		counted.push(item);

		// 1. Remove/replace from shuffled pool
		bool taken_from_pool = false;
		if (!is_song(key) || self.st.is(SHUFFLE_SONGS, "anywhere"))
		{
			if (try at = self.pool.index_of(item))
			{
				self.pool[at] = blue_rupee;
				taken_from_pool = true;
			}
		}

		// 2. Clear from fixed / forced arrays so vanilla locations don't double-grant it
		if (one_copy_per_start_item)
		{
			// one copy per start item: a line with copies both in the pool and on unshuffled spots (Progressive
			// Strength: Darunia's Joy keeps the Goron Bracelet) lost them all, so a start Bracelet left no Golden
			// Gauntlets in the seed and Ganon's Castle out of reach
			if (!taken_from_pool) self.clear_one_fixed_copy(item);
			continue;
		}
		foreach (&fixed_item : self.fixed) if (*fixed_item == item) *fixed_item = NO_ITEM;
		foreach (&forced_item : self.forced) if (*forced_item == item) *forced_item = NO_ITEM;
	}
	self.start_inventory = counted.array_view();
	self.start_inventory_unknown = unknown.array_view();
}

<*
 A start item the pool doesn't hold: the first unshuffled spot that gives it gives nothing more (its forced item too),
 so the vanilla spot doesn't hand over a second copy.
*>
fn void Plan.clear_one_fixed_copy(&self, ItemId item)
{
	foreach (usz index, fixed_item : self.fixed)
	{
		if (fixed_item != item) continue;
		self.fixed[index] = NO_ITEM;
		if (self.forced[index] == item) self.forced[index] = NO_ITEM;
		return;
	}
	foreach (&forced_item : self.forced)
	{
		if (*forced_item != item) continue;
		*forced_item = NO_ITEM;
		return;
	}
}

<* Zig's `std.mem.order(u8, a, b)`: byte by byte, a prefix first. *>
fn int compare_bytes(String a, String b)
{
	usz shorter = a.len < b.len ? a.len : b.len;
	for (usz index = 0; index < shorter; index++)
	{
		if (a[index] != b[index]) return a[index] < b[index] ? -1 : 1;
	}
	if (a.len == b.len) return 0;
	return a.len < b.len ? -1 : 1;
}

<*
 Barren Dungeons: which dungeons are barren (their own random stream), and which of their shuffled spots that marks
 (barren). A spot that can't take any junk item (a song spot with Song Locations, a boss reward spot with rewards at
 the reward spots) is left alone, as exclusions leave it.
*>
fn void? Plan.choose_barren_dungeons(&self)
{
	String mode = self.st.choice(BARREN_DUNGEONS);
	if (mode == "off") return;
	Allocator allocator = self.allocator;
	Rng stream = stream_for("barren_dungeons|", self.seed_key);
	// the table's other options are digits; anything else: none
	usz count = mode == "random" ? 1 + stream.below(BARREN_RANDOM_MAX) : (usz)parse_count_or_zero(mode);

	// the candidates in a fixed order, shuffled, the first `count` taken (Zig's own loop, not Random.shuffle)
	String[BARREN_CANDIDATES.len] candidates = BARREN_CANDIDATES;
	usz k = candidates.len;
	while (k > 1)
	{
		k -= 1;
		usz j = stream.below(k + 1);
		@swap(candidates[k], candidates[j]);
	}
	usz taken = count < candidates.len ? count : candidates.len;
	String[] chosen = alloc::alloc_array(allocator, String, (sz)taken);
	chosen[..] = candidates[:taken];
	mergesort(chosen, &compare_bytes, buffer_allocator: allocator);
	self.barren_dungeons = chosen;

	// a barren dungeon's boss reward, song and boss heart container go elsewhere in the seed (asked for in testing): its
	// boss spot, song spot (Sheik in Ice Cavern) and heart container hold rupees. With rewards / songs anywhere that is
	// the barren rule alone. With them kept at their own kind of spot, the dungeon's own reward or song leaves those
	// spots and may go anywhere outside the barren dungeons, so the others still fill the remaining spots one for one.
	// With them vanilla (heart containers not shuffled) the spot is shuffled in for it.
	ItemIdList displaced;
	displaced.init(allocator);
	foreach (usz index, &loc : self.world.locations)
	{
		if (loc.category != REWARD && loc.category != SONG && loc.category != HEART_CONTAINER) continue;
		String dungeon = boss_reward_spot_dungeon(loc.name);
		if (dungeon.ptr == null) dungeon = event_spot_dungeon(loc.name);
		if (dungeon.ptr == null) dungeon = loc.dungeon;
		if (dungeon.ptr == null) continue;
		if (!in_list(dungeon, chosen)) continue;
		if (!self.is_shuffled[index])
		{
			// Vanilla rewards or songs: the spot and its item join the shuffle
			self.shuffled.push(index);
			self.is_shuffled[index] = true;
			self.fixed[index] = NO_ITEM;
			self.pool.push(loc.vanilla);
		}
		self.barren[index] = true;
		bool kept_to_own_spots;
		switch (loc.category)
		{
			case REWARD: kept_to_own_spots = !self.st.is(SHUFFLE_REWARDS, "anywhere");
			case SONG: kept_to_own_spots = !self.st.is(SHUFFLE_SONGS, "anywhere");
			default: kept_to_own_spots = false;
		}
		if (kept_to_own_spots) displaced.push(loc.vanilla);
	}
	self.displaced = displaced.array_view();

	// the other spots of a barren dungeon that can take a rupee (a spot that can't, the way exclusions leave such a
	// spot, keeps what the other rules give it)
	ItemId rupee = self.world.items.intern(REFILL_FALLBACK);
	foreach (index : self.shuffled)
	{
		Location* loc = self.location(index);
		String dungeon = loc.dungeon;
		if (dungeon.ptr == null) dungeon = event_spot_dungeon(loc.name);
		if (dungeon.ptr == null) continue;
		if (!in_list(dungeon, chosen)) continue;
		if (self.allowed(index, rupee)!) self.barren[index] = true;
	}
}

<*
 An item barren spot `index` can't hold. Barren dungeons hold rupees only (asked for in testing): no key item, boss
 reward, song, key ring or other junk. The dungeon's own small keys, boss key, map and compass stay allowed, since the
 settings keep those inside it (they are only shuffled there).
*>
fn bool Plan.barren_refuses(&self, usz index, ItemId item)
{
	String name = self.item_name(item);
	if (is_rupee_name(name) && !logic::is_progression(item)) return false;
	// Maps & Compasses Anywhere, Barren Dungeons Too: maps and compasses may be there as well
	if (@ok(logic::map_item_of(name)) && self.st.is(MAPS_COMPASSES, "anywhere_barren")) return false;
	sz? at = name.index_of_char('@');
	if (catch at) return true;
	String dungeon = self.location(index).dungeon;
	if (dungeon.ptr == null) return true;
	return dungeon != name[at + 1..];
}

<*
 Test seeds (`goggles_cli generate --place`): each chosen location keeps the chosen item and leaves the shuffle, and
 one copy of that item leaves the item pool, so the pool still fits the locations; the fill places everything else
 around them and its logic counts them like any unshuffled item. Returns a message saying what is wrong (in the plan's
 allocator), or a null String when every placement was applied. Normal seeds have none, so this never changes their
 placements. Zig: applyTestPlacements.
*>
fn String? Plan.apply_test_placements(&self, TestPlacement[] requests)
{
	Allocator allocator = self.allocator;
	foreach (request : requests)
	{
		usz? location_index = self.location_index_named(request.location);
		if (catch location_index)
		{
			return string::format(allocator, "no location named \"%s\" (use the name the spoiler log shows)", request.location);
		}
		if (!self.is_shuffled[location_index]) self.choose_shelf_for_test(location_index);
		if (!self.is_shuffled[location_index])
		{
			return string::format(allocator, "\"%s\" isn't shuffled with these settings, so it can't take a chosen item",
				request.location);
		}
		bool found_in_pool = false;
		usz pool_index;
		foreach (usz index, item : self.pool)
		{
			String display_name = self.world.item_name_by_id(allocator, item);
			if (self.world.items.name(item) == request.item || display_name == request.item)
			{
				pool_index = index;
				found_in_pool = true;
				break;
			}
		}
		ItemId item = NO_ITEM;
		if (found_in_pool)
		{
			item = self.pool[(sz)pool_index];
			self.pool.remove_at((sz)pool_index);
		}
		else
		{
			item = self.take_exact_tier_for_ground_or_fixed_spot(request.item, location_index);
			if (item == NO_ITEM) item = self.take_item_from_outside_the_pool(request.item);
		}
		if (item == NO_ITEM)
		{
			// a tier of an upgrade line isn't in the pool with Progressive Items: say what to place instead
			Chain* chain = self.progressive_line_of_name(request.item);
			if (chain != null)
			{
				return string::format(allocator,
					"no \"%s\" in the item pool: with Progressive Items on, place \"%s\" (each copy gives the next tier)",
					request.item, chain.display_name);
			}
			return string::format(allocator,
				"no \"%s\" left in the item pool (use the name the spoiler log shows; each copy can be placed once)",
				request.item);
		}
		// why refused: a spot that can't choose the tier would give the first tier every time (test report, PROGKOKIRI1
		// plan, before ground spots got the line's own pickup). The fill never puts them there (allowed(),
		// logic/progressive).
		if (progressive_chain_of(self, item) != null && !can_give_progressive(self.st, self.location(location_index)))
		{
			return string::format(allocator,
				"\"%s\" can't hold \"%s\": this big chest or invisible chest can't choose the tier, so it would always give the first one (put progressive items in small chests, items lying in the world, shop shelves or character/event checks)",
				request.location, request.item);
		}
		// why refused: an Ice Trap freezes from its own item get, which a gift or a scrub may skip (takes_ice_trap)
		if (self.is_ice_trap(item) && !self.takes_ice_trap(location_index))
		{
			return string::format(allocator,
				"\"%s\" can't hold \"%s\": Ice Traps only go in chests, pots, items lying in the world, Gold Skulltula drops and shop shelves",
				request.location, request.item);
		}
		// why refused: a Bomb Bag behind a bombable rock can't be reached without itself, and a test seed with its logic
		// off softlocked that way (the base rule every seed keeps: mark_spots_behind_bomb_rocks). Unless the game starts
		// with a bag (Starting Inventory)
		if (self.behind_bomb_rock[location_index] && self.is_first_bomb_bag(item) && !self.starts_with_bomb_bag())
		{
			return string::format(allocator,
				"\"%s\" can't hold \"%s\": it is behind a bombable rock, so it would need bombs to get the Bomb Bag",
				request.location, request.item);
		}
		// why refused: a dungeon's own map, compass or key outside it counts for nothing (the game credits the dungeon
		// Link is in): a test plan put a compass at Dampé's tour and it was never found
		if (!own_dungeon_item_fits_location(self.location(location_index), self.item_name(item)))
		{
			return string::format(allocator,
				"\"%s\" can't hold \"%s\": a dungeon's own map, compass or key only counts in its own dungeon (boss keys, maps and compasses in its chests); set Maps & Compasses or the keys to Anywhere to place them elsewhere",
				request.location, request.item);
		}
		// why refused: magic arrows found before the Bow let Link shoot without it (mark_spots_that_need_the_bow)
		if (!self.needs_the_bow[location_index] && self.is_magic_arrow(item) && !self.starts_with_the_bow())
		{
			return string::format(allocator,
				"\"%s\" can't hold \"%s\": magic arrows only go where the Bow is needed first, or the game would let you shoot them without a Bow",
				request.location, request.item);
		}
		// why refused: a test plan that forbids and places the same pair contradicts itself
		if (self.is_restricted(location_index, item))
		{
			return string::format(allocator, "\"%s\" can't hold \"%s\": Item Restrictions forbid it", request.location,
				request.item);
		}
		usz shuffled_position = index_of_index(self.shuffled.array_view(), location_index)!!;
		self.shuffled.remove_at((sz)shuffled_position);
		self.is_shuffled[location_index] = false;
		self.excluded[location_index] = false;
		self.user_excluded[location_index] = false;
		self.fixed[location_index] = item;
		self.forced[location_index] = item;
	}
	return {};
}

<*
 Test seeds only: a shop shelf Items Shuffled Per Shop didn't choose, asked for by a test placement, is shuffled too,
 with its price, and its own goods join the pool for the placement's item, so the pool still fits the locations. Why:
 which shelves are chosen comes from the seed and the settings, so a plan naming a shelf broke whenever either changed
 (the player's own window settings are a plan's base). Nothing for any other location, with Items Shuffled Per Shop
 off, or for a shelf only there under a story condition the logic doesn't know.
*>
fn void Plan.choose_shelf_for_test(&self, usz location_index)
{
	Location* loc = self.location(location_index);
	if (loc.kind != Kind.SHOP || self.st.choice(SHOPSANITY) == "off") return;
	if (self.world.shop_conditional.contains(loc.id)) return;
	self.shop_chosen[location_index] = true;
	self.shop_prices[location_index] = price_for(self.st.choice(SHOP_PRICES), "shop", self.seed_key, loc.id, SHOP_PRICE, 5);
	self.needs_wallet_for(location_index, self.shop_prices[location_index]);
	self.fixed[location_index] = NO_ITEM;
	self.shuffled.push(location_index);
	self.is_shuffled[location_index] = true;
	self.pool.push(loc.vanilla);
}

<*
 The upgrade line whose tier has key or name `name` ("Bomb Bag" -> Progressive Bomb Bag) when Progressive Items put
 that line's progressive item in the pool, else null. Only for test placement messages.
*>
fn Chain* Plan.progressive_line_of_name(&self, String name)
{
	for (sz index = 0; index < self.world.items.count(); index++)
	{
		ItemId id = (ItemId)index;
		String key = self.world.items.name(id);
		String display_name = self.world.item_name_by_id(self.allocator, id);
		if (key != name && display_name != name) continue;
		Chain* chain = self.world.chain_of_tier_item(key);
		if (chain == null) continue;
		ItemId? line_item = self.world.items.lookup(chain.key);
		if (catch line_item) continue;
		if (self.pool.contains(line_item)) return chain;
	}
	return null;
}

<*
 Test seeds only: a tier of an upgrade line ("Ocarina of Time") asked for at an item lying in the world or a spot that
 can't choose the tier (a big or invisible chest). One copy of the line's progressive item leaves the pool and that
 exact tier is placed instead, so the pool still fits the locations and the logic counts the tier as owned there
 (progressive tiers_owned). Why: the Ocarinas are always progressive, so no seed puts the Ocarina of Time itself on the
 ground (a progressive copy there is the line's own pickup), but how that Ocarina lies on the ground still needs
 checking in-game (test report: an Ocarina in Kokiri Forest behind an invisible block, from a 0.7.x seed). NO_ITEM for
 any other request: a chest or event that can choose the tier gets the "place the progressive item" message instead.
*>
fn ItemId Plan.take_exact_tier_for_ground_or_fixed_spot(&self, String requested_name, usz location_index)
{
	Location* spot = self.location(location_index);
	if (!is_ground_spot(spot) && can_give_progressive(self.st, spot)) return NO_ITEM;
	Chain* chain = self.progressive_line_of_name(requested_name);
	if (chain == null) return NO_ITEM;
	ItemId? line_item = self.world.items.lookup(chain.key);
	if (catch line_item) return NO_ITEM;
	ItemId tier_item = NO_ITEM;
	for (sz index = 0; index < self.world.items.count(); index++)
	{
		ItemId id = (ItemId)index;
		String display_name = self.world.item_name_by_id(self.allocator, id);
		if (self.world.items.name(id) == requested_name || display_name == requested_name)
		{
			tier_item = id;
			break;
		}
	}
	if (tier_item == NO_ITEM) return NO_ITEM;
	sz? line_pool_index = self.pool.index_of(line_item);
	if (catch line_pool_index) return NO_ITEM;
	self.pool.remove_at(line_pool_index);
	return tier_item;
}

<*
 Test seeds only: a requested item the pool doesn't hold but the game has (by its key, e.g. "Bottle_BigPoe" for a Big
 Poe in a bottle at a start check), placed in place of one junk item taken out of the pool, so the pool still fills
 every check exactly. Why: some features need an item no seed shuffles to be tested quickly (the Big Poe buyer).
 NO_ITEM when the game has no such item or the pool has no junk left.
*>
fn ItemId Plan.take_item_from_outside_the_pool(&self, String item_key)
{
	// an item no check holds isn't in the item list yet: added when the game has its item actor ("Item_<key>")
	ItemId outside_item = NO_ITEM;
	// the Archipelago item, by key or name: made by the generator, not in the game (archipelago/archipelago_item;
	// Debug builds only)
	$if $feat(GOGGLES_ARCHIPELAGO):
		if (item_key == archipelago_item::ITEM_KEY || item_key == archipelago_item::ITEM_NAME)
		{
			outside_item = self.world.items.intern(archipelago_item::ITEM_KEY);
		}
	$endif
	if (outside_item != NO_ITEM)
	{
		// found above
	}
	else if (try known = self.world.items.lookup(item_key))
	{
		outside_item = known;
	}
	else
	{
		String item_actor = string::format(self.allocator, "Item_%s", item_key);
		if (!self.world.actor_exists(item_actor)) return NO_ITEM;
		outside_item = self.world.items.intern(item_key);
	}
	foreach (usz index, pool_item : self.pool)
	{
		if (self.is_junk(pool_item))
		{
			self.pool.remove_at((sz)index);
			return outside_item;
		}
	}
	return NO_ITEM;
}

fn Location* Plan.location(&self, usz index) => &self.world.locations[(sz)index];

fn String Plan.item_name(&self, ItemId item) => self.world.items.name(item);

<* Junk to the logic and the fill: the junk items and the Ice Traps (world::is_ice_trap_key). *>
fn bool Plan.is_junk(&self, ItemId item) => world::is_junk_name(self.item_name(item)) || world::is_ice_trap_key(self.item_name(item));

fn usz Plan.count_user_excluded(&self)
{
	usz count = 0;
	foreach (excluded : self.user_excluded) if (excluded) count++;
	return count;
}

<* Can location `index` be reached in state `s`? (its rule, and the wallet a high price needs) *>
fn bool Plan.reachable(&self, usz index, State* s)
{
	if (!logic::check(s, self.rules[index])) return false;
	if (self.needs_giant_wallet[index]) return logic::giant_wallet(s);
	if (self.needs_wallet[index]) return logic::adult_wallet(s);
	return true;
}

<*
 Items Shuffled Per Shop (OotrR): N shelves per shop (1 to 4 at random with "random"), at the shop price, keeping one
 copy on sale of every shelf in SHOP_KEEP_ONE.
*>
fn void Plan.choose_shop_slots(&self)
{
	String mode = self.st.choice(SHOPSANITY);
	if (mode == "off") return;
	Allocator allocator = self.allocator;
	Rng stream = stream_for("shops|", self.seed_key);
	World* game_world = self.world;

	// shops by name, sorted; copies of each shelf actor over all shops
	List{String} shop_names;
	shop_names.init(allocator);
	HashMap{String, usz} copies;
	copies.init(allocator);
	foreach (&loc : game_world.locations)
	{
		if (loc.kind != Kind.SHOP) continue;
		if (!in_list(loc.shop, shop_names.array_view())) shop_names.push(loc.shop);
		usz count = copies.get(loc.vanilla_actor) ?? 0;
		copies.set(loc.vanilla_actor, count + 1);
	}
	mergesort(shop_names.array_view(), &compare_bytes, buffer_allocator: allocator);

	foreach (shop : shop_names)
	{
		long wanted = mode == "random" ? stream.int_range(1, 4) : parse_count_or_zero(mode);
		IndexList slots;
		slots.init(allocator);
		foreach (usz index, &loc : game_world.locations)
		{
			if (loc.kind == Kind.SHOP && loc.shop == shop) slots.push(index);
		}
		mergesort(slots.array_view(), &compare_location_id, game_world.locations.array_view(), buffer_allocator: allocator);
		stream.shuffle(slots.array_view());
		foreach (index : slots)
		{
			if (wanted <= 0) break;
			Location* loc = self.location(index);
			// may be missing under a story condition the logic doesn't know
			if (game_world.shop_conditional.contains(loc.id)) continue;
			// a shelf always there through complementary story conditions (the Kokiri Shop's copies before / after the
			// Deku Tree) keeps them, each AND-ed with sold-out (gamedata.add_shop_presence)
			usz* count = copies.get_ref(loc.vanilla_actor)!!;
			if (in_list(loc.vanilla_actor, &SHOP_KEEP_ONE) && *count <= 1) continue;
			*count -= 1;
			self.shop_chosen[index] = true;
			self.shop_prices[index] = price_for(self.st.choice(SHOP_PRICES), "shop", self.seed_key, loc.id, SHOP_PRICE, 5);
			wanted -= 1;
		}
	}
	foreach (usz index, shop_price : self.shop_prices)
	{
		if (shop_price != NO_PRICE) self.needs_wallet_for(index, shop_price);
	}
}

<* Zig: lessLocationId (location ids are unique, so any sort gives the same order). *>
fn int compare_location_id(usz a, usz b, Location[] locations) @private
	=> compare_bytes(locations[a].id, locations[b].id);

<*
 Small Keys as key rings / Boss Keys outside their temple: which dungeons' keys become items of their own (logic
 Options.key_ring / boss_key_item). Random Dungeons draws each one from the seed.
*>
fn void Plan.choose_key_items(&self)
{
	Settings* st = self.st;
	if (key_ring_mode(st))
	{
		String mode = st.choice(KEY_RINGS);
		Rng stream = stream_for("key_rings|", self.seed_key);
		for (usz index = 0; index < logic::KEY_DUNGEON_COUNT; index++)
		{
			if (mode == "choose")
			{
				self.options.key_ring[index] = st.flag(KEY_RING_SETTINGS[index]);
			}
			else if (mode == "random")
			{
				self.options.key_ring[index] = stream.below(2) == 0;
			}
			else
			{
				self.options.key_ring[index] = true;
			}
		}
	}
	if (boss_key_item_mode(st))
	{
		foreach (usz index, dungeon : logic::KEY_DUNGEONS) self.options.boss_key_item[index] = dungeon.has_boss_key;
	}
}

<* Is the vanilla small key / boss key / map / compass `item` (its location's original item) shuffled? *>
fn bool Plan.dungeon_item_shuffled(&self, DungeonItem dungeon_item, String item)
{
	String mode = self.st.choice(setting_of(dungeon_item));
	if (mode == "vanilla") return false;
	// Maps & Compasses "Remove": their chests hold a Blue Rupee in place (REMOVED_MAP_COMPASS_ITEM), not shuffled;
	// "Start With": the save has them and their chests take random items from the pool
	if (dungeon_item == MAPS_COMPASSES) return mode != "remove";
	if (mode == "own") return own_dungeon_mode_shuffles(dungeon_item);
	// the item's own dungeon ("Dungeon_SmallKey@ForestTemple"); keys outside the key dungeons (the Thieves' Hideout's)
	// stay where they are
	sz? at = item.index_of_char('@');
	if (catch at) return false;
	usz? dungeon_index = logic::key_dungeon_index(item[at + 1..]);
	if (catch dungeon_index) return false;
	switch (dungeon_item)
	{
		// Removed: every key dungeon's key chests get other items; key rings: only the dungeons with a ring
		case SMALL_KEYS: return mode == "remove" || self.options.key_ring[dungeon_index];
		// Ganon's Castle's boss key stays in its chest
		case BOSS_KEYS: return logic::KEY_DUNGEONS[dungeon_index].has_boss_key;
		case MAPS_COMPASSES: return true;
	}
}

fn void Plan.needs_wallet_for(&self, usz index, long price)
{
	if (price > ADULT_WALLET) self.needs_giant_wallet[index] = true;
	if (price > CHILD_WALLET) self.needs_wallet[index] = true;
}

<* Business Scrubs: each shuffled scrub's price, and the wallet it needs when that is above the Kokiri Wallet. *>
fn void Plan.choose_scrub_prices(&self)
{
	if (!self.st.flag(SHUFFLE_SCRUBS)) return;
	String mode = self.st.choice(SCRUB_PRICES);
	foreach (usz index, &loc : self.world.locations)
	{
		if (loc.category != SCRUB) continue;
		long scrub_price = price_for(mode, "scrub", self.seed_key, loc.id, SCRUB_LOW_PRICE, 1);
		self.scrub_prices[index] = scrub_price;
		self.needs_wallet_for(index, scrub_price);
	}
}

fn bool? Plan.is_shuffled_location(&self, Location* loc, usz index)
{
	Settings* st = self.st;
	String item = self.item_name(loc.vanilla);
	if (loc.kind == Kind.SHOP) return self.shop_chosen[index];
	if (try dungeon_item = dungeon_item_type(item)) return self.dungeon_item_shuffled(dungeon_item, item);
	if (item == "Sword_Kokiri" && !st.flag(SHUFFLE_KOKIRI_SWORD)) return false;
	if (in_list(item, &UPGRADES) && !loc.upgrade_ok) return false;
	if (item == "WeirdEgg" && !st.flag(SHUFFLE_WEIRD_EGG)) return false;
	if (in_list(item, &ALWAYS_VANILLA)) return false;
	return category_shuffled(st, loc);
}

fn void Plan.replace_all(&self, String from, String to)
{
	ItemId? from_id = self.world.items.lookup(from);
	if (catch from_id) return;
	ItemId to_id = self.world.items.intern(to);
	foreach (&item : self.pool) if (*item == from_id) *item = to_id;
}

<* The positions of the junk items in the pool, in pool order. *>
fn IndexList Plan.junk_positions(&self)
{
	IndexList junk_at;
	junk_at.init(self.allocator);
	foreach (usz index, item : self.pool) if (self.world.items.is_junk(item)) junk_at.push(index);
	return junk_at;
}

fn void? Plan.adjust_pool(&self)
{
	Settings* st = self.st;
	ItemTable* items = &self.world.items;
	// Ruto's Letter can't be delivered with an open Fountain (an empty bottle takes its place); Open Death Mountain: the
	// Kakariko gate and the Happy Mask Shop are open, Zelda's Letter has no use; Skip Child Zelda: the Weird Egg's Cucco
	// has no one to wake (replacement_for_useless_item)
	String[*] maybe_useless = { "Bottle_Letter", "ZeldaLetter", "WeirdEgg" };
	foreach (item : maybe_useless)
	{
		String replacement = replacement_for_useless_item(st, item);
		if (replacement.ptr != null) self.replace_all(item, replacement);
	}
	if (st.flag(SHUFFLE_OCARINAS))
	{
		// Saria's bridge gift is switched off; her Fairy Ocarina replaces junk
		Rng stream = stream_for("ocarina|", self.seed_key);
		IndexList junk_at = self.junk_positions();
		ItemId fairy = items.intern("Ocarina_Fairy");
		if (junk_at.len() > 0)
		{
			self.pool[(sz)junk_at[(sz)stream.below((usz)junk_at.len())]] = fairy;
		}
		else
		{
			self.pool.push(fairy);
		}
	}
	// (Maps & Compasses "Remove": their chests aren't shuffled, so none of them is in the pool)
	if (st.is(MAPS_COMPASSES, "start_with"))
	{
		// the save already has them (gamedata.planned_changes); their checks get a random bonus
		Rng stream = stream_for("start_maps|", self.seed_key);
		double[START_WITH_BONUS.len] weights;
		foreach (usz index, bonus : START_WITH_BONUS) weights[index] = bonus.weight;
		foreach (&item : self.pool)
		{
			if (is_dungeon_item_of(items.name(*item), MAPS_COMPASSES))
			{
				*item = items.intern(START_WITH_BONUS[stream.weighted(&weights)].item);
			}
		}
	}
	self.key_pool()!;
	String pool_mode = st.choice(ITEM_POOL);
	if (pool_mode == "scarce" || pool_mode == "minimal")
	{
		ItemId red = items.intern("Rupee_Red");
		usz pieces = 0;
		usz containers = 0;
		foreach (&item : self.pool)
		{
			String name = items.name(*item);
			usz* counter;
			if (name == "Heart_Piece")
			{
				counter = &pieces;
			}
			else if (name == "Heart_Container")
			{
				counter = &containers;
			}
			else
			{
				continue;
			}
			*counter += 1;
			if (pool_mode == "minimal" || *counter % 2 == 0) *item = red;
		}
	}
	if (st.flag(HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE)) self.add_bronze_scale_to_pool()!;
	if (st.flag(HARDCORE_CLIMBING_REQUIRES_LADDER)) self.add_to_pool_for_junk(logic::Item.LADDER.id())!;
	self.turn_junk_into_ice_traps();
	self.make_lines_progressive();
}

<*
 Swimming Requires Bronze Scale: the Bronze Scale takes the place of the pool's first junk item, so the pool still
 fills every check exactly. make_lines_progressive then turns it, with the Silver and Gold Scales, into three copies of
 Progressive Scale (the World's scale line has three tiers with this setting, World.bronze_scale_line).
 PLACEMENT_FAILED when the pool has no junk to give up (no seed with the usual settings comes close).
*>
fn void? Plan.add_bronze_scale_to_pool(&self)
{
	self.add_to_pool_for_junk(self.world.items.intern(progressive::BRONZE_SCALE_KEY))!;
}

<*
 Puts `item` in the place of the pool's first junk item, so the pool still fills every check exactly (the Bronze Scale,
 Climbing Requires the Ladder's Ladder). PLACEMENT_FAILED when the pool has no junk to give up.
*>
fn void? Plan.add_to_pool_for_junk(&self, ItemId item)
{
	foreach (&pool_item : self.pool)
	{
		if (!self.is_junk(*pool_item)) continue;
		*pool_item = item;
		return;
	}
	return PLACEMENT_FAILED~;
}

fn bool Plan.is_tier_of(&self, ItemId item, Chain* chain)
{
	Chain* line = self.world.chain_of_tier_item(self.item_name(item));
	return line != null && line == chain;
}

<*
 Progressive items (logic/progressive): an upgrade line with a tier in the item pool becomes progressive. Every tier in
 the pool becomes a copy of the line's progressive item, and so does every unshuffled location that hands out one of
 its tiers and can branch (it is patched like a placement: forced). Why the unshuffled ones too: a vanilla Golden Scale
 at the fishing pond, caught before both shuffled copies are found, would have left the line one tier short. A line
 with nothing shuffled keeps its vanilla items, found in the game's order. Always on since 0.8.3 (the Progressive Items
 setting is built in: settings BUILT_IN).
*>
fn void Plan.make_lines_progressive(&self)
{
	foreach (&chain : self.world.progressive_lines())
	{
		bool tier_in_pool = false;
		foreach (item : self.pool) if (self.is_tier_of(item, chain)) tier_in_pool = true;
		if (!tier_in_pool) continue;
		ItemId copy = self.world.items.intern(chain.key);
		foreach (&item : self.pool) if (self.is_tier_of(*item, chain)) *item = copy;
		foreach (usz index, &fixed_item : self.fixed)
		{
			if (*fixed_item == NO_ITEM) continue;
			if (!self.is_tier_of(*fixed_item, chain)) continue;
			// a location that can't branch keeps its own tier (the logic counts it as one tier of the line); a shop shelf
			// too: an unshuffled shelf keeps selling its own goods
			if (!can_give_progressive(self.st, self.location(index)) || self.location(index).kind == Kind.SHOP) continue;
			*fixed_item = copy;
			self.forced[index] = copy;
		}
	}
}

<*
 The keys in the pool for Small Keys / Boss Keys other than Vanilla and Own Dungeon: a key ring dungeon's small keys
 become its key ring (one of them; the others a Blue Rupee), a temple's boss key its own boss key item, and the removed
 keys Blue Rupees (a new save already holds them, gamedata.planned_changes).
*>
fn void? Plan.key_pool(&self)
{
	Settings* st = self.st;
	ItemTable* items = &self.world.items;
	bool ring_mode = key_ring_mode(st);
	bool remove_keys = st.is(SMALL_KEYS, "remove");
	bool boss_mode = boss_key_item_mode(st);
	bool remove_boss = st.is(BOSS_KEYS, "remove");
	bool map_items = self.options.map_items;
	if (!ring_mode && !remove_keys && !boss_mode && !remove_boss && !map_items) return;
	ItemId blue = items.intern("Rupee_Blue");
	bool[logic::KEY_DUNGEON_COUNT] ring_in_pool;
	foreach (&item : self.pool)
	{
		String name = items.name(*item);
		DungeonItem? dungeon_item = dungeon_item_type(name);
		if (catch dungeon_item) continue;
		sz? at = name.index_of_char('@');
		if (catch at) continue;
		usz? dungeon_index = logic::key_dungeon_index(name[at + 1..]);
		if (catch dungeon_index) continue;
		KeyDungeon dungeon = logic::KEY_DUNGEONS[dungeon_index];
		switch (dungeon_item)
		{
			case SMALL_KEYS:
				if (remove_keys)
				{
					*item = blue;
				}
				else if (ring_mode && self.options.key_ring[dungeon_index])
				{
					*item = ring_in_pool[dungeon_index] ? blue : dungeon.ring.id();
					ring_in_pool[dungeon_index] = true;
				}
			case BOSS_KEYS:
				if (!dungeon.has_boss_key) break;
				if (remove_boss)
				{
					*item = blue;
				}
				else if (boss_mode)
				{
					*item = dungeon.boss_key.id();
				}
			case MAPS_COMPASSES:
				break;
		}
	}
	// Maps & Compasses Anywhere: each map and compass becomes its dungeon's own item (logic map_item_of), placeable
	// anywhere; it counts for its dungeon wherever it is found (keyitems)
	if (map_items)
	{
		foreach (&item : self.pool)
		{
			String name = items.name(*item);
			if (!is_dungeon_item_of(name, MAPS_COMPASSES)) continue;
			sz? at = name.index_of_char('@');
			if (catch at) continue;
			usz? map_dungeon = logic::map_dungeon_index(name[at + 1..]);
			if (catch map_dungeon) continue;
			*item = items.intern(logic::map_item_key(self.allocator, map_dungeon, name.starts_with("Dungeon_Compass")));
		}
	}
	if (!ring_mode) return;
	// a key ring dungeon whose small keys the scan didn't find (none shuffled) still gets its ring, in place of junk
	Rng stream = stream_for("key_ring_junk|", self.seed_key);
	foreach (usz index, dungeon : logic::KEY_DUNGEONS)
	{
		if (!self.options.key_ring[index] || ring_in_pool[index]) continue;
		IndexList junk_at = self.junk_positions();
		// why no message: Zig returns error.PlacementFailed here without one, and the generator reports the Progress's
		// last failure as it is
		if (junk_at.len() == 0) return PLACEMENT_FAILED~;
		self.pool[(sz)junk_at[(sz)stream.below((usz)junk_at.len())]] = dungeon.ring.id();
	}
}

<* Skip Child Zelda: can a new save simply own `item` (its "obtained" flag plus a pouch count of 1)? *>
fn bool? Plan.grantable(&self, ItemId item)
{
	if (try cached = self.grantable_cache.get(item)) return cached;
	String name = self.item_name(item);
	bool ok = !name.contains_char('@') && !is_reward(name) && !starts_with_any(name, &START_DENY_PREFIXES);
	if (ok && !is_song(name))
	{
		String actor = self.world.actor_for(self.allocator, name, ActorContext.EVENT);
		ok = actor.ptr != null ? gamedata::pouch_entry_exists(self.world, actor)! : false;
	}
	self.grantable_cache.set(item, ok);
	return ok;
}

<* Counts the seed's copies of each item (pool and fixed spots) once; later calls keep the first count, as Zig's. *>
fn ItemCountMap* Plan.seed_item_copies(&self)
{
	if (!self.has_copies)
	{
		foreach (pool_item : self.pool) count_up(&self.copies, pool_item);
		foreach (fixed_item : self.fixed) if (fixed_item != NO_ITEM) count_up(&self.copies, fixed_item);
		self.has_copies = true;
	}
	return &self.copies;
}

<*
 Can a shelf sell `item` once? A bought shelf is hidden by its item's IsGet flag, so the item must exist once in the
 seed (a second Piece of Heart found elsewhere would hide an unbought shelf) and have that flag.
*>
fn bool? Plan.sold_once(&self, ItemId item)
{
	if (try cached = self.sold_once_cache.get(item)) return cached;
	ItemCountMap* copies = self.seed_item_copies();
	String name = self.item_name(item);
	bool ok = false;
	String actor = self.world.actor_for(self.allocator, name, ActorContext.EVENT);
	if (actor.ptr != null)
	{
		// bottles: filling an empty bottle (milk, fish, ...) may set the same flag and hide an unbought shelf
		ok = (copies.get(item) ?? 0) <= 1 && !name.starts_with("Bottle") && self.world.actor_exists(actor)
			&& gamedata::is_get_exists(self.world, actor)!;
	}
	self.sold_once_cache.set(item, ok);
	return ok;
}

<*
 Potsanity: the actor whose IsGet flag shows that the one copy of `item` in this seed has been found, or a null String.
 A pot holding such an item is gone once the flag is set (patches, the POT case), so the pot that comes back on every
 visit can't hand the item out twice. Why these items only: the item a pot drops keeps no save flag of its own, so the
 only proof that it was picked up is owning it, and that proves it only for an item
 - there is one of in the seed (its copies, the fixed spots' included),
 - that isn't junk or a bottle (the game's own drops, shops and bottle fillings set those flags too),
 - that isn't a progressive tier (its flag is a tier's, which another copy of the line may set),
 - whose flag no other item of the seed sets and the game doesn't hand out outside the seed's items
   (POTS_NEVER_WAIT_FOR_OWNING: the Deku and Hylian Shields and the tunics on sale, the masks the Happy Mask Shop
   lends; the Mirror Shield, sold nowhere, waits in its pot as the boots do).
 A pot waiting for its item without these could vanish before its item was found. Zig: ownedOnceActor.
*>
fn String? Plan.owned_once_actor(&self, ItemId item)
{
	String item_name = self.item_name(item);
	if (progressive_chain_of(self, item) != null) return {};
	if (world::is_junk_name(item_name) || item_name.starts_with("Bottle")) return {};
	ItemCountMap* copies = self.seed_item_copies();
	if ((copies.get(item) ?? 0) != 1) return {};
	String owned_actor = self.actor_whose_is_get_shows_owned(item)!;
	if (owned_actor.ptr == null) return {};
	foreach (prefix : POTS_NEVER_WAIT_FOR_OWNING) if (owned_actor.starts_with(prefix)) return {};
	// why the order of the other items doesn't matter: any one sharing the flag gives the same answer
	foreach (other_item : copies.keys(self.allocator))
	{
		if (other_item == item) continue;
		String other_owned_actor = self.actor_whose_is_get_shows_owned(other_item)!;
		if (other_owned_actor.ptr == null) continue;
		if (other_owned_actor == owned_actor) return {};
	}
	return owned_actor;
}

<*
 The actors (by name start) whose ownership the game also hands out apart from the seed's items: the shields and
 tunics the shops always sell (SHOP_KEEP_ONE) and the masks the Happy Mask Shop lends. Not the Mirror Shield: no shop
 sells it, so owning it proves its one copy was found.
*>
const String[*] POTS_NEVER_WAIT_FOR_OWNING @private = {
	"Weapon_Shield_Deku", "Weapon_Shield_Hylian", "Armor_Adult_Goron", "Armor_Adult_Zora", "Armor_Goron",
	"Armor_Zora", "Armor_Child_Mask_",
};

<*
 The actor whose IsGet flag the game sets when `item` is owned, or a null String when none is known: the item's own
 (event) actor, or else the equipment it puts on Link, whose flag the game sets instead (the Hover Boots
 "Item_HoverBoot" set IsGet.Armor_Adult_HoverBoot, the Bow IsGet.Weapon_Range_Bow, the Lens of Truth
 IsGet.Armor_GlassTruth: Longshot saves, core/seedchecklist). A null String as well when several equipment actors fit.
*>
fn String? Plan.actor_whose_is_get_shows_owned(&self, ItemId item)
{
	if (try cached = self.owned_flag_actor_cache.get(item)) return cached;
	String found = self.find_actor_whose_is_get_shows_owned(item)!;
	self.owned_flag_actor_cache.set(item, found);
	return found;
}

fn String? Plan.find_actor_whose_is_get_shows_owned(&self, ItemId item)
{
	String event_actor = self.world.actor_for(self.allocator, self.item_name(item), ActorContext.EVENT);
	if (event_actor.ptr == null) return {};
	if (gamedata::is_get_exists(self.world, event_actor)!) return event_actor;
	String base_name = world::canon(event_actor);
	String found = {};
	foreach (prefix : EQUIPMENT_ACTOR_PREFIXES)
	{
		String candidate = string::format(self.allocator, "%s%s", prefix, base_name);
		if (!gamedata::is_get_exists(self.world, candidate)!) continue;
		if (found.ptr != null) return {};
		found = candidate;
	}
	return found;
}

const String[*] EQUIPMENT_ACTOR_PREFIXES @private = { "Weapon_", "Armor_", "Armor_Adult_", "Armor_Child_" };

fn void count_up(ItemCountMap* map, ItemId item) @private
{
	usz count = map.get(item) ?? 0;
	map.set(item, count + 1);
}

<* The game's own world pickup for consumable `item` (it falls when dropped), or a null String. *>
fn String Plan.native_drop(&self, ItemId item)
{
	String name = self.item_name(item);
	String actor = {};
	foreach (drop : NATIVE_DROPS) if (drop.item == name) actor = drop.actor;
	if (actor.ptr == null) actor = self.world.actor_for(self.allocator, name, ActorContext.WORLD);
	if (actor.ptr == null) return {};
	if (actor.starts_with("Obj_") && self.world.actor_exists(actor)) return actor;
	return {};
}

<* Junk a Gold Skulltula can't drop (no floating form, no pickup of its own). *>
fn bool Plan.gs_refuses(&self, ItemId item)
{
	if (try cached = self.gs_refuses_cache.get(item)) return cached;
	String name = self.item_name(item);
	bool refuses = world::is_junk_name(name) && !in_list(name, &GS_FLOATING_JUNK) && self.native_drop(item).ptr == null;
	self.gs_refuses_cache.set(item, refuses);
	return refuses;
}

<*
 Must `item` be placed where child Link reaches it by himself (Filler.keep_spots_child_reaches)? Why (a player's
 report): the logic let the Kokiri Sword lie on the Death Mountain Crater Piece of Heart, which takes adult Link and the
 Hover Boots, because with an adult start or an open Door of Time adult Link counts as reachable.
 - The Kokiri Sword, always: child Link's sword.
 - With the Door of Time closed, what opens it (the Song of Time, an Ocarina, the three Spiritual Stones) and child
   Link's equipment (the Slingshot, the Boomerang, the Bomb Bag): found as child, before the door.
*>
fn bool Plan.must_be_found_as_child(&self, ItemId item)
{
	String name = self.item_name(item);
	if (name == Item.SWORD_KOKIRI.key()) return true;
	if (self.options.open_door) return false;
	Item[*] before_the_door = {
		MELODY_TIME_SONG, PROGRESSIVE_OCARINA, OCARINA_FAIRY, OCARINA_TIME,
		RANGE_SLING_SHOT, Item.BOOMERANG, PROGRESSIVE_BOMB_BAG, BOMB_BAG_SMALL,
		STONE_FOREST, STONE_FIRE, STONE_WATER,
	};
	foreach (child_item : before_the_door) if (name == child_item.key()) return true;
	return false;
}

<*
 May `loc` hold a dungeon's own item (`name` "<item>@<dungeon>": its map, compass or keys as the game's generic ones)?
 Only inside that dungeon: the game credits a generic map, compass or key to the dungeon Link is in, so anywhere else
 it counts for nothing (0.8.6 report: a compass at Dampé's gravedigging tour was never found). Boss keys, maps and
 compasses only count when a chest's opening gives them (qol patchSmallChestDungeonItems); a pickup only puts them in
 the pouch. Zig: Plan.ownDungeonItemFitsLocation.
*>
fn bool own_dungeon_item_fits_location(Location* loc, String name)
{
	sz? at = name.index_of_char('@');
	if (catch at) return true;
	if (!loc.has_dungeon()) return false;
	if (loc.dungeon != name[at + 1..]) return false;
	if (is_dungeon_item_of(name, BOSS_KEYS) || is_dungeon_item_of(name, MAPS_COMPASSES)) return loc.kind == Kind.CHEST;
	return true;
}

<* May shuffled location `index` receive `item`? *>
fn bool? Plan.allowed(&self, usz index, ItemId item)
{
	Settings* st = self.st;
	Location* loc = self.location(index);
	String name = self.item_name(item);
	bool small_or_boss_key = is_dungeon_item_of(name, SMALL_KEYS) || is_dungeon_item_of(name, BOSS_KEYS);
	// excluded: never progression, keys or boss rewards (maps and compasses only show the map, so they may)
	if (self.excluded[index] && (logic::is_progression(item) || is_reward(name) || small_or_boss_key)) return false;
	if (self.barren[index] && self.barren_refuses(index, item)) return false;
	if (self.is_restricted(index, item)) return false;
	if (self.behind_bomb_rock[index] && self.is_first_bomb_bag(item)) return false;
	if (!self.needs_the_bow[index] && self.is_magic_arrow(item) && !self.starts_with_the_bow()) return false;
	bool own_dungeon = name.contains_char('@');
	// Skip Child Zelda's start checks take any item except own-dungeon items: one a save default can hold is set in the
	// new save, any other is handed over when the game starts (faststart giveAtStart)
	if (self.start_locs[index] && own_dungeon) return false;
	// an Ice Trap freezes Link at the end of an item get: only where its own item is got (takes_ice_trap)
	if (world::is_ice_trap_key(name)) return !self.start_locs[index] && self.takes_ice_trap(index);
	Chain* chain = self.world.chain_of_progressive_item(name);
	if (chain != null)
	{
		// a progressive item needs a hand-over that branches on what the player owns (logic/progressive)
		if (!can_give_progressive(st, loc)) return false;
		// without logic nothing makes sure a three-tier line's chest copy is opened with one copy owned (the fill's
		// chest rule, Filler.keep_chests_that_need_one_copy)
		if (chain.chest_needs_one_copy() && loc.kind == Kind.CHEST && st.is(LOGIC_RULES, "none")
			&& !self.chests_give_every_tier) return false;
	}
	if (try key_item = logic::key_item_of(name))
	{
		// handed over at the start (Skip Child Zelda) it would skip the item get that applies it
		if (self.start_locs[index]) return false;
		String mode = st.choice(key_item.ring ? SettingKey.SMALL_KEYS : SettingKey.BOSS_KEYS);
		if (mode == "any_dungeon" && !loc.has_dungeon()) return false;
		if (mode == "overworld" && loc.has_dungeon()) return false;
	}
	if (drops_token_pickup(loc) && self.gs_refuses(item)) return false;
	// Dampé's dig spots hand their item over with the tour's own hand-over call, which creates the named actor in Link's
	// hands: an Ocarina's Item_ actor is the equipment Link wears, which crashed a hand-over (patches writePatches says
	// why), and the dig spots have no display-actor swap
	if (loc.category == DIG && world::worn_equipment_base(name).ptr != null) return false;
	// a barren dungeon's boss spot and song spot take junk like any other spot, and their displaced reward or song goes
	// to an ordinary spot (choose_barren_dungeons)
	bool is_reward_loc = loc.category == REWARD && !self.barren[index];
	bool is_song_loc = loc.category == SONG && !self.barren[index];
	bool displaced = @ok(index_of_item(self.displaced, item));
	if (!st.is(SHUFFLE_REWARDS, "anywhere"))
	{
		if (is_reward(name) && !displaced) return is_reward_loc;
		if (is_reward_loc) return false;
	}
	if (is_song(name) && !displaced)
	{
		if (st.is(SHUFFLE_SONGS, "song")) return is_song_loc;
	}
	else if (is_song_loc && st.is(SHUFFLE_SONGS, "song"))
	{
		return false;
	}
	if (st.is(OPEN_FOREST, "closed") && self.options.dungeon_needs_0_9_2)
	{
		// a closed forest keeps the Kokiri Sword and the Slingshot on its start spots (mark_forest_start_spots)
		if (is_forest_start_item(name) && !self.forest_start_spot[index]) return false;
	}
	else if (name == "Range_SlingShot" && st.is(OPEN_FOREST, "closed"))
	{
		// (an older logic version's rule) the Deku Tree needs it and a closed forest cannot be left before the Deku
		// Tree is done
		bool forest = loc.has_region() && logic::is_forest_region(loc.region);
		if (!is_deku_slingshot_chest(loc, &self.world.items) && (loc.has_dungeon() || !forest)) return false;
	}
	if (own_dungeon) return own_dungeon_item_fits_location(loc, name);
	if (loc.kind == Kind.SHOP)
	{
		// a shelf needs a pouch actor with its own pack
		if (world::is_junk_name(name)) return true; // the shelf keeps its normal goods
		if (in_list(name, &SHOP_FORBIDDEN) || is_reward(name)) return false;
		// a progressive item: the shelf sells a stand-in item of its own, so any number of copies can be on shelves
		// (progressive_pickups)
		if (self.world.chain_of_progressive_item(name) != null) return true;
		return self.sold_once(item);
	}
	return true;
}

<* A rupee item (Rupee_Green, Rupee_Blue, Rupee_Red, Rupee_Purple, Rupee_Gold...): what a barren dungeon holds. *>
fn bool is_rupee_name(String name) @private => name.starts_with("Rupee_");

<*
 The Deku Tree's own Slingshot chest (room 2). Its room can't be left without the Slingshot, so the logic counts it
 only with the Slingshot (logic DEKU_SLINGSHOT_CHEST).
*>
fn bool is_deku_slingshot_chest(Location* loc, ItemTable* items)
{
	if (!loc.has_dungeon()) return false;
	return loc.dungeon == "InsideTheDekuTree" && loc.kind == Kind.CHEST && items.is(loc.vanilla, "Range_SlingShot");
}

<* A location's logic rule (rando/logic.py location_rule). Zig: locationRuleFor. *>
fn LocationRule location_rule_for(Location* loc, ItemTable* items)
{
	if (loc.has_rule_key) return logic::special_rule(loc.rule_key);
	if (!loc.has_region()) return logic::plain_rule(NEVER);
	String region = loc.region;
	if (loc.kind == Kind.RUPEE && region == "ZoraDomain") return logic::plain_rule(ZORA_DOMAIN_POOL);
	if (is_deku_slingshot_chest(loc, items)) return logic::plain_rule(DEKU_SLINGSHOT_CHEST);
	if (region == "GanonCastle" && loc.kind == Kind.GS) return logic::plain_rule(ADULT_ONLY);
	if (loc.has_dungeon())
	{
		Derived? done = logic::dungeon_rule(loc.dungeon);
		if (catch done) return logic::plain_rule(NEVER);
		GsTool gs_tool = NONE;
		if (loc.kind == Kind.GS) gs_tool = loc.ages.only(true, false) ? GsTool.BOOMERANG : GsTool.HOOKSHOT;
		if (loc.kind == Kind.GRASS) return logic::dungeon_grass_rule(done);
		return logic::dungeon_location_rule(done, gs_tool);
	}
	if (loc.category == FOUNTAIN_FAIRY)
	{
		if (try fountain = logic::fairy_fountain_of(region))
		{
			return logic::fountain_fairy_rule(fountain, loc.ages.child, loc.ages.adult);
		}
	}
	if (loc.id == GV_SILVER_BOULDER_CHEST_ID) return logic::plain_rule(GV_SILVER_BOULDER_CHEST);
	if (is_colossus_hand_chest(loc.id)) return logic::dungeon_location_rule(SPIRIT_DONE, NONE);
	Region? found_region = logic::region_by_name(region);
	if (catch found_region) return logic::plain_rule(NEVER);
	bool kf_free = region == "KokiriForest" && loc.kind == Kind.CHEST
		&& (items.is(loc.vanilla, "Sword_Kokiri") || loc.get_event == "KokiriForest_TreasureBox_NaviChatOff");
	return logic::overworld_rule({
		.region = found_region,
		.child = loc.ages.child && child_can_reach(loc, found_region),
		.adult = loc.ages.adult,
		.kf_free = kf_free,
		.is_gs = loc.kind == Kind.GS,
		.bean_gs = loc.presence.contains("MagicBeanSoil"),
		.in_storms_grotto = is_storms_grotto_spot(loc.id),
		.needs_lens = is_invisible_chest(loc.id),
		.needs_grass_cutter = loc.kind == Kind.GRASS,
		.needs_epona_song = loc.kind == Kind.COW,
		.needs_horse_race = loc.kind == Kind.COW && loc.presence == cow_spots::HORSE_RACE_RECORD_FLAG,
	});
}

<*
 The spots inside the overworld grottos whose cover only the Song of Storms lifts (OotrR can_open_storm_grotto,
 Clawshot's remake grottos; the covers are in the game dump). Before 0.8.8 they needed only what their area's other
 grottos need.
*>
const String[*] STORMS_GROTTO_SPOT_IDS @private = {
	// Gerudo Valley, the fortress bank: the chest, the invisible chest and four pots (adult map)
	"stage:GerudoValley:17750686910716887133", "stage:GerudoValley:18413589940135955604",
	"stage:GerudoValley:6896071498853277403", "stage:GerudoValley:3407692112799570510",
	"stage:GerudoValley:15334540056586068351", "stage:GerudoValley:10851977283896645114",
	// Zora's River: four pots on each age's map
	"stage:ZoraRiver:10869334366827386783", "stage:ZoraRiver:8953658065056150046",
	"stage:ZoraRiver:12253865241549498327", "stage:ZoraRiver:4776081376285256939",
	"stage:ZoraRiver:5730330007630899881", "stage:ZoraRiver:5095784848033030406",
	"stage:ZoraRiver:13505325356541728049", "stage:ZoraRiver:8980910965654538945",
	// Hyrule Castle: the Gold Skulltula and two pots
	"stage:HyruleCastle:9162653017526462607", "stage:HyruleCastle:4993011432510724566",
	"stage:HyruleCastle:6050451915923533728",
	// Death Mountain Trail: six rupees
	"stage:DeathMountainTrail:12472730518306029279", "stage:DeathMountainTrail:17286901874670360605",
	"stage:DeathMountainTrail:5008999164523690598", "stage:DeathMountainTrail:6307624256587354938",
	"stage:DeathMountainTrail:991975198297951915", "stage:DeathMountainTrail:9972535766636368278",
	// Hyrule Field: the ReDead grotto chest
	"stage:HyruleField:5755485285664292988",
	// Sacred Forest Meadow: the Wolfos grotto chest
	"stage:SacredForestMeadow:7995233962349162969",
};

fn bool is_storms_grotto_spot(String id) @private => in_list(id, &STORMS_GROTTO_SPOT_IDS);

<*
 Gerudo Valley's storms grotto invisible chest (Obj_TBox_GlassTruth_A_01): only the Lens of Truth shows it (OotrR,
 Clawshot). A location's vanilla_actor is the item it holds, not its chest, so it is named here.
*>
fn bool is_invisible_chest(String id) @private => id == "stage:GerudoValley:18413589940135955604";

<* Gerudo Valley Chest 4 (GV_chest_5 in OotrR): under the river behind the silver boulder (logic LocationRule). *>
const String GV_SILVER_BOULDER_CHEST_ID = "stage:GerudoValley:6463521162691873710";
<*
 The chests on the Colossus statue's hands (Silver Gauntlets, Mirror Shield): their maps are the Desert Colossus
 folder's, but they are opened from inside the Spirit Temple (OotrR, Clawshot), so they follow the temple's rule.
 Before 0.8.8 a child with the Requiem of Spirit and bombs counted as reaching them.
*>
const String[*] COLOSSUS_HAND_CHEST_IDS = {
	"stage:DesertColossus:2490063409521505179",
	"stage:DesertColossus:10012167258643363548",
};

fn bool is_colossus_hand_chest(String id) @private => in_list(id, &COLOSSUS_HAND_CHEST_IDS);

<*
 Does a spot's child copy count for child Link? The child maps hold copies of spots child Link can't get to (report:
 0.8.5 seed R46444UN7F, Closed Door of Time: the logic put the Kokiri Emerald and the Zora's Sapphire in the crater and
 the Goron Ruby in the valley's river, so child Link could never open the Door of Time). As OotrR does
 (remake_world.inaccessible_child_actor):
 * Death Mountain Crater: a spot both ages have counts for adult Link only (the lower crater, its grottos and the
   rupees around the central platform are across lava). Unlike OotrR, a spot only the child map has (the pots and the
   Gold Skulltulas by the entrances and the Bolero of Fire pad) stays child Link's: left out, those two Skulltulas'
   tokens would leave a 100-token bridge out of reach.
 * Gerudo Valley: the fortress bank past the broken bridge (west of x = -15, at y = 80 and above, its grotto included)
   is adult Link's; the river ledges and the crate ledge stay child Link's.
*>
fn bool child_can_reach(Location* loc, Region region) @private
{
	switch (region)
	{
		case DEATH_MOUNTAIN_CRATER: return !loc.ages.adult;
		case GERUDO_VALLEY: return !(loc.pos[0] < -15 && loc.pos[1] >= 80);
		default: return true;
	}
}

// ------------------------------------------------------------------------------------------------- the filler

alias Sphere = List{usz};

<* What a sweep collected. Zig: Sweep. *>
struct Sweep
{
	State state;
	<* per location: collected in the sweep *>
	bool[] got;
	<* the locations collected in each sphere, in order *>
	List{Sphere} spheres;
}

struct Filler
{
	Allocator allocator;
	Plan* plan;
	Rng rng;
	<* per location: the item placed there (NO_ITEM where none) *>
	ItemId[] placed;
	<* placement order (Python's dict order, used where it mattered) *>
	IndexList order;
	bool no_logic;
	Progress* progress;
}

<* A filler for `plan` drawing from a stream seeded with `seed`. Zig: Filler.init. *>
fn Filler filler_init(Allocator allocator, Plan* plan, ulong seed, Progress* progress)
{
	Filler filler = {
		.allocator = allocator,
		.plan = plan,
		.rng = rng::from_seed(seed),
		.placed = new_item_slots(allocator, plan.rules.len),
		.no_logic = plan.st.is(LOGIC_RULES, "none"),
		.progress = progress,
	};
	filler.order.init(allocator);
	return filler;
}

fn void Filler.place(&self, usz index, ItemId item)
{
	if (self.placed[index] == NO_ITEM) self.order.push(index);
	self.placed[index] = item;
}

<* The item at each location: fixed ones and placed ones (NO_ITEM where none). *>
fn ItemId[] Filler.contents(&self)
{
	ItemId[] out = alloc::clone_slice(self.allocator, self.plan.fixed);
	foreach (usz index, item : self.placed) if (item != NO_ITEM) out[index] = item;
	return out;
}

<* Collects everything reachable starting from `base` items, with the items at `items_at`. *>
fn Sweep Filler.sweep(&self, ItemId[] base, ItemId[] items_at)
{
	return self.sweep_with(base, items_at, &self.plan.options);
}

<*
 A sweep under other logic options than the seed's (keep_spots_child_reaches: child Link only). `options` must outlive
 the returned state.
*>
fn Sweep Filler.sweep_with(&self, ItemId[] base, ItemId[] items_at, Options* options)
{
	Allocator allocator = self.allocator;
	State s = logic::new_state(allocator, (usz)self.plan.world.items.count(), options);
	// Starting Inventory: owned from the start, in every sweep (the fill's, the checks', the hints')
	foreach (item : self.plan.start_inventory) s.add_keeping_cache(item);
	foreach (item : base) s.add_keeping_cache(item);
	bool[] got = new_flags(allocator, items_at.len);
	List{Sphere} spheres;
	spheres.init(allocator);
	IndexList new_spots;
	new_spots.init(allocator);
	while (true)
	{
		new_spots.clear();
		// every rule is checked on the state at the start of the sphere, then the sphere's items are added
		foreach (usz index, item : items_at)
		{
			if (item == NO_ITEM || got[index]) continue;
			if (self.plan.reachable(index, &s)) new_spots.push(index);
		}
		if (new_spots.len() == 0) break;
		Sphere sphere;
		sphere.init(allocator, new_spots.len());
		sphere.push_all(new_spots.array_view());
		spheres.push(sphere);
		foreach (index : new_spots)
		{
			got[index] = true;
			s.add_keeping_cache(items_at[index]);
		}
		s.clear_cache();
	}
	return { .state = s, .got = got, .spheres = spheres };
}

<* Assumed fill for `items`, retried locally (a fresh order each time) before giving up. *>
fn void? Filler.place_group(&self, ItemId[] items, ItemId[] unplaced_rest)
{
	ItemId[] snapshot = alloc::clone_slice(self.allocator, self.placed);
	usz order_length = (usz)self.order.len();
	const usz TRIES = 25;
	for (usz attempt = 0; attempt < TRIES; attempt++)
	{
		fault failure = @catch(self.place_group_once(items, unplaced_rest));
		if (!failure) return;
		if (failure != PLACEMENT_FAILED) return failure~;
		self.placed[..] = snapshot[..];
		while ((usz)self.order.len() > order_length) self.order.remove_last();
		if (attempt == TRIES - 1) return failure~;
	}
}

<*
 Most constrained first: the three-tier lines (their chest copies need a copy found first), then other progression,
 then the rest. Zig: Filler.sortRank.
*>
fn char sort_rank(Plan* plan, ItemId item) @private
{
	// a closed forest's Kokiri Sword and Slingshot have only the forest's few no-item spots (mark_forest_start_spots):
	// they go first, before other items take those spots (a test seed with most forest spots chosen ran out)
	if (plan.options.dungeon_needs_0_9_2 && plan.st.is(OPEN_FOREST, "closed") && is_forest_start_item(plan.item_name(item)))
	{
		return 0;
	}
	Chain* chain = progressive_chain_of(plan, item);
	if (chain != null && chain.chest_needs_one_copy()) return 0;
	if (logic::is_progression(item)) return 1;
	return 2;
}

fn int compare_rank(ItemId a, ItemId b, Plan* plan) @private => (int)sort_rank(plan, a) - (int)sort_rank(plan, b);

fn void? Filler.place_group_once(&self, ItemId[] group, ItemId[] unplaced_rest)
{
	Plan* plan = self.plan;
	Allocator allocator = self.allocator;
	ItemId[] items = alloc::clone_slice(allocator, group);
	self.rng.shuffle(items);
	mergesort(items, &compare_rank, plan, buffer_allocator: allocator);
	ItemIdList remaining;
	remaining.init(allocator);
	remaining.push_all(items);

	IndexList empty;
	empty.init(allocator);
	IndexList candidates;
	candidates.init(allocator);
	ItemIdList base;
	base.init(allocator);
	foreach (item : items)
	{
		// one copy of this item leaves the "still to place" list
		if (try at = remaining.index_of(item)) remaining.remove_at(at);

		empty.clear();
		foreach (index : plan.shuffled)
		{
			if (self.placed[index] == NO_ITEM && plan.allowed(index, item)!) empty.push(index);
		}
		if (empty.len() == 0)
		{
			return self.progress.fail(PLACEMENT_FAILED, "no free location can hold %s", plan.item_name(item))~;
		}

		candidates.clear();
		if (self.no_logic || !logic::is_progression(item))
		{
			candidates.push_all(empty.array_view());
		}
		else
		{
			// assume every item still to place is owned; place this one where that state reaches
			base.clear();
			foreach (rest : remaining) if (logic::is_progression(rest)) base.push(rest);
			foreach (rest : unplaced_rest) if (logic::is_progression(rest)) base.push(rest);
			Sweep result = self.sweep(base.array_view(), self.contents());
			foreach (index : empty) if (plan.reachable(index, &result.state)) candidates.push(index);
			Chain* chain = progressive_chain_of(plan, item);
			if (chain != null)
			{
				if (chain.chest_needs_one_copy() && candidates.len() > 0 && !plan.chests_give_every_tier)
				{
					self.keep_chests_that_need_one_copy(&candidates, &result.state, item, chain)!;
				}
			}
			if (candidates.len() == 0)
			{
				return self.progress.fail(PLACEMENT_FAILED, "no reachable location for %s", plan.item_name(item))~;
			}
			if (plan.must_be_found_as_child(item))
			{
				self.keep_spots_child_reaches(&candidates, base.array_view());
				if (candidates.len() == 0)
				{
					return self.progress.fail(PLACEMENT_FAILED, "no location child Link can reach for %s",
						plan.item_name(item))~;
				}
			}
		}
		self.place(candidates[(sz)self.rng.below((usz)candidates.len())], item);
	}
}

<*
 Keeps the candidates child Link reaches by himself, with every item still to place (`base`) but no adult Link and so
 no adult place or equipment (logic Options.child_only), whatever the Starting Age or the Door of Time.
*>
fn void Filler.keep_spots_child_reaches(&self, IndexList* candidates, ItemId[] base)
{
	Options child_options = self.plan.options;
	child_options.child_only = true;
	// an adult start's way back to child Link (out of the Temple of Time) needs adult Link first
	child_options.start_adult = false;
	Sweep child = self.sweep_with(base, self.contents(), &child_options);
	IndexList kept;
	kept.init(self.allocator);
	foreach (index : *candidates) if (self.plan.reachable(index, &child.state)) kept.push(index);
	candidates.clear();
	candidates.push_all(kept.array_view());
}

<*
 A three-tier line's chest copy: the chest's one check ("own tier 2 -> tier 3, else tier 2") gives the right tier only
 to a player who owns the first one. So of the candidate chests only those the logic can't reach without one copy of
 the line stay (`state`: the assumed-fill state); event hand-overs branch on every tier and all stay. (Before
 progressive items, the same rule kept a stronger tier where the weaker one was needed.) Only for seeds before logic
 version 0.9.2: chests drop the line's stand-in item since 0.8.5, which is exact for every tier
 (Plan.chests_give_every_tier).
*>
fn void? Filler.keep_chests_that_need_one_copy(&self, IndexList* candidates, State* state, ItemId item, Chain* chain)
{
	Plan* plan = self.plan;
	State without = state.clone(self.allocator);
	if (item < without.counts.len) without.counts[item] = 0;
	foreach (tier : chain.tiers)
	{
		ItemId? tier_id = plan.world.items.lookup(tier.key);
		if (catch tier_id) continue;
		if (tier_id < without.counts.len) without.counts[tier_id] = 0;
	}
	without.clear_cache();
	IndexList kept;
	kept.init(self.allocator);
	foreach (index : *candidates)
	{
		if (plan.location(index).kind != Kind.CHEST || !plan.reachable(index, &without)) kept.push(index);
	}
	if (kept.len() == 0)
	{
		return self.progress.fail(PLACEMENT_FAILED, "no location for %s: its chests need one copy found first",
			plan.item_name(item))~;
	}
	candidates.clear();
	candidates.push_all(kept.array_view());
}

<* Places the whole pool (see the module comment). PLACEMENT_FAILED: try again with another stream. *>
fn void? Filler.run(&self)
{
	Plan* plan = self.plan;
	Allocator allocator = self.allocator;
	bool anywhere = plan.st.is(SHUFFLE_REWARDS, "anywhere");

	// dungeon items first (they are the most constrained), then rewards, songs, other progression
	ItemIdList dungeon_items;
	dungeon_items.init(allocator);
	ItemIdList reward_items;
	reward_items.init(allocator);
	ItemIdList song_items;
	song_items.init(allocator);
	ItemIdList prog_rest;
	prog_rest.init(allocator);
	ItemIdList junk_rest;
	junk_rest.init(allocator);
	foreach (item : plan.pool)
	{
		String name = plan.item_name(item);
		if (name.contains_char('@'))
		{
			dungeon_items.push(item);
		}
		else if (!anywhere && is_reward(name))
		{
			reward_items.push(item);
		}
		else if (is_song(name))
		{
			song_items.push(item);
		}
		else if (logic::is_progression(item))
		{
			prog_rest.push(item);
		}
		else
		{
			junk_rest.push(item);
		}
	}

	ItemIdList later;
	later.init(allocator);
	foreach (item : reward_items) if (logic::is_progression(item)) later.push(item);
	foreach (item : song_items) if (logic::is_progression(item)) later.push(item);
	foreach (item : prog_rest) if (logic::is_progression(item)) later.push(item);
	self.place_group(dungeon_items.array_view(), later.array_view())!;
	later.clear();
	foreach (item : song_items) if (logic::is_progression(item)) later.push(item);
	foreach (item : prog_rest) if (logic::is_progression(item)) later.push(item);
	self.place_group(reward_items.array_view(), later.array_view())!;
	later.clear();
	foreach (item : prog_rest) if (logic::is_progression(item)) later.push(item);
	self.place_group(song_items.array_view(), later.array_view())!;
	self.place_group(prog_rest.array_view(), {})!;
	self.rng.shuffle(junk_rest.array_view());
	self.place_map_items_before_barren_rupees(&junk_rest)!;
	self.fill_barren_spots_with_rupees(&junk_rest)!;

	// Items Shuffled Per Shop: junk on a shelf leaves its normal goods, so most chosen shelves looked unchanged (0.6.2
	// seed 83WVJZQBZE: 10 of 13). Each empty chosen shelf first takes a real item it can sell once; junk goes on a
	// shelf only when none is left
	IndexList shelves;
	shelves.init(allocator);
	foreach (index : plan.shuffled)
	{
		if (plan.location(index).kind == Kind.SHOP && self.placed[index] == NO_ITEM) shelves.push(index);
	}
	self.rng.shuffle(shelves.array_view());
	foreach (index : shelves)
	{
		foreach (usz k, item : junk_rest)
		{
			if (!plan.is_junk(item) && plan.allowed(index, item)!)
			{
				junk_rest.remove_at((sz)k);
				self.place(index, item);
				break;
			}
		}
	}

	// Skip Child Zelda's start checks are filled like any other check: they take any item (Plan.allowed)
	IndexList empty;
	empty.init(allocator);
	foreach (index : plan.shuffled) if (self.placed[index] == NO_ITEM) empty.push(index);
	// restricted junk first
	mergesort(junk_rest.array_view(), &compare_shop_forbidden_first, plan, buffer_allocator: allocator);
	self.rng.shuffle(empty.array_view());
	bool refills = plan.st.flag(REFILL_NEEDS_ITEM);

	// some junk can't go on a Gold Skulltula (gs_refuses): keep enough other spots free for it
	usz junk_left = 0;
	foreach (item : junk_rest) if (plan.gs_refuses(item)) junk_left += 1;
	foreach (original_item : junk_rest)
	{
		ItemId item = original_item;
		sz spot = -1;
		if (plan.gs_refuses(item))
		{
			junk_left -= 1;
		}
		else
		{
			usz free = 0;
			foreach (index : empty)
			{
				if (self.placed[index] == NO_ITEM && !drops_token_pickup(plan.location(index))) free += 1;
			}
			if (free <= junk_left) spot = self.first_empty(empty.array_view(), item, true, Kind.GS)!;
		}
		if (spot < 0 && refills && refill_container(plan.item_name(item)).ptr != null)
		{
			// only the small chests can check for the container (world conditional_chest_actor); elsewhere the refill
			// becomes a blue rupee
			spot = self.first_empty_checking_chest(empty.array_view(), item)!;
			if (spot < 0) item = plan.world.items.intern(REFILL_FALLBACK);
		}
		if (spot < 0) spot = self.first_empty(empty.array_view(), item, false, Kind.CHEST)!;
		if (spot < 0 && plan.gs_refuses(item)) spot = self.make_room_off_skulltulas(empty.array_view(), &item)!;
		if (spot < 0)
		{
			usz[world::KIND_NAMES.len] left;
			foreach (index : empty) if (self.placed[index] == NO_ITEM) left[plan.location(index).kind.ordinal] += 1;
			DString text;
			text.init(allocator);
			foreach (usz kind_index, count : left)
			{
				if (count == 0) continue;
				if (text.len() > 0) text.append(", ");
				text.appendf("%d %s", count, world::KIND_NAMES[kind_index]);
			}
			return self.progress.fail(PLACEMENT_FAILED, "no location left for %s (empty: %s)", plan.item_name(item),
				text.len() > 0 ? text.str_view() : "none")~;
		}
		self.place((usz)spot, item);
	}
}

<*
 Maps & Compasses Anywhere, Barren Dungeons Too: the maps and compasses go first, each to a random empty spot that may
 hold it (a barren dungeon's too). Why first: the barren spots take their rupees before the rest of the junk
 (fill_barren_spots_with_rupees), so placed with the junk a map could never be in one (6 test seeds: none was).
*>
fn void? Filler.place_map_items_before_barren_rupees(&self, ItemIdList* junk_rest)
{
	Plan* plan = self.plan;
	if (plan.barren_dungeons.len == 0 || !plan.st.is(MAPS_COMPASSES, "anywhere_barren")) return;
	IndexList spots;
	spots.init(self.allocator);
	foreach (index : plan.shuffled) if (self.placed[index] == NO_ITEM) spots.push(index);
	usz k = 0;
	while (k < (usz)junk_rest.len())
	{
		ItemId item = (*junk_rest)[(sz)k];
		if (!@ok(logic::map_item_of(plan.item_name(item))))
		{
			k += 1;
			continue;
		}
		self.rng.shuffle(spots.array_view());
		sz spot = self.first_empty(spots.array_view(), item, false, Kind.CHEST)!;
		if (spot < 0)
		{
			k += 1; // left with the junk: placed with it later
			continue;
		}
		junk_rest.remove_at((sz)k);
		self.place((usz)spot, item);
	}
}

<*
 Barren Dungeons: each empty barren spot takes a rupee from the junk left, before other junk is placed, so the rupees
 aren't used up elsewhere first. When the rupees run out, other junk (ammo, refills: Plan.is_junk) turns into Blue
 Rupees for them; a barren spot no rupee is left for fails the seed with a message. Nothing happens without barren
 dungeons, so other seeds keep their placements.
*>
fn void? Filler.fill_barren_spots_with_rupees(&self, ItemIdList* junk_rest)
{
	Plan* plan = self.plan;
	if (plan.barren_dungeons.len == 0) return;
	IndexList spots;
	spots.init(self.allocator);
	foreach (index : plan.shuffled)
	{
		if (plan.barren[index] && self.placed[index] == NO_ITEM) spots.push(index);
	}
	self.rng.shuffle(spots.array_view());
	ItemId blue_rupee = plan.world.items.intern(REFILL_FALLBACK);
	foreach (index : spots)
	{
		sz rupee_at = -1;
		foreach (usz k, item : *junk_rest)
		{
			if (is_rupee_name(plan.item_name(item)) && plan.allowed(index, item)!)
			{
				rupee_at = (sz)k;
				break;
			}
		}
		if (rupee_at >= 0)
		{
			ItemId rupee = (*junk_rest)[rupee_at];
			junk_rest.remove_at(rupee_at);
			self.place(index, rupee);
			continue;
		}
		sz junk_at = -1;
		foreach (usz k, item : *junk_rest)
		{
			if (plan.is_junk(item))
			{
				junk_at = (sz)k;
				break;
			}
		}
		if (junk_at >= 0)
		{
			if (plan.allowed(index, blue_rupee)!)
			{
				junk_rest.remove_at(junk_at);
				self.place(index, blue_rupee);
				continue;
			}
		}
		// a spot that only takes the dungeon's own items keeps what the other groups gave it; an empty one fails later
		// with "no location left", which names the spot's kind
	}
}

fn int compare_shop_forbidden_first(ItemId a, ItemId b, Plan* plan) @private
	=> (int)restricted_junk_rank(plan, a) - (int)restricted_junk_rank(plan, b);

<* 0 for junk only some locations take: off shop shelves, or a progressive item (only where it can branch). *>
fn char restricted_junk_rank(Plan* plan, ItemId item) @private
{
	if (in_list(plan.item_name(item), &SHOP_FORBIDDEN) || progressive_chain_of(plan, item) != null) return 0;
	return 1;
}

<*
 The first empty chest in `order` that can check what the player owns (Location.can_check_owned) and may hold `item`,
 or -1.
*>
fn sz? Filler.first_empty_checking_chest(&self, usz[] order, ItemId item)
{
	foreach (index : order)
	{
		if (self.placed[index] != NO_ITEM) continue;
		if (!world::chest_can_check_owned(self.plan.location(index), self.plan.st.flag(CHEST_SIZE_MATCHES))) continue;
		if (self.plan.allowed(index, item)!) return (sz)index;
	}
	return -1;
}

<*
 The first empty location in `order` (of kind `kind` when `only_kind`) that may hold `item`, or -1. Zig: firstEmpty
 (`kind: ?Kind`).
*>
fn sz? Filler.first_empty(&self, usz[] order, ItemId item, bool only_kind, Kind kind)
{
	foreach (index : order)
	{
		if (self.placed[index] != NO_ITEM) continue;
		if (only_kind && self.plan.location(index).kind != kind) continue;
		if (self.plan.allowed(index, item)!) return (sz)index;
	}
	return -1;
}

struct KeyedSpot @private
{
	usz loc;
	double key;
}

fn int compare_keyed_spot(KeyedSpot x, KeyedSpot y) @private
{
	if (x.key < y.key) return -1;
	if (y.key < x.key) return 1;
	return 0;
}

<*
 Only Skulltula spots are left for junk a Skulltula can't drop: move a placed item that unlocks nothing (a Piece of
 Heart, ...) onto one and put the junk where it was; moving such an item can't change the logic. With more junk than
 other spots, a Skulltula keeps its own token instead (an extra token only makes the Skulltula House easier). Returns
 the spot for `item` (which may become the token), or -1.
*>
fn sz? Filler.make_room_off_skulltulas(&self, usz[] empty, ItemId* item)
{
	Plan* plan = self.plan;
	IndexList gs_free;
	gs_free.init(self.allocator);
	foreach (index : empty)
	{
		if (self.placed[index] == NO_ITEM && drops_token_pickup(plan.location(index))) gs_free.push(index);
	}

	// the placed locations in a random order
	List{KeyedSpot} others;
	others.init(self.allocator);
	foreach (index : self.order) others.push({ .loc = index, .key = self.rng.fraction() });
	mergesort(others.array_view(), &compare_keyed_spot, buffer_allocator: self.allocator);
	foreach (other_spot : others)
	{
		ItemId moved = self.placed[other_spot.loc];
		Location* other = plan.location(other_spot.loc);
		if (drops_token_pickup(other) || plan.start_locs[other_spot.loc] || logic::is_progression(moved)
			|| plan.is_junk(moved) || !plan.allowed(other_spot.loc, *item)!) continue;
		foreach (gs_spot : gs_free)
		{
			if (plan.allowed(gs_spot, moved)!)
			{
				self.place(gs_spot, moved);
				return (sz)other_spot.loc;
			}
		}
	}
	ItemId? token = plan.world.items.lookup("Token_Gold");
	if (catch token) return -1;
	foreach (gs_spot : gs_free)
	{
		if (plan.allowed(gs_spot, token)!)
		{
			*item = token;
			return (sz)gs_spot;
		}
	}
	return -1;
}
