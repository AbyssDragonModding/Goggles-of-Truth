// The Checklist tab's model: the checks of one seed (from its spoiler.json) grouped by hint area, which of them the
// player has marked done, and the item tracker (items, songs, stones and medallions, keys, maps and compasses).
// It is kept in checklist.toml in the seed's folder, written by `progress_text` and read back by
// `apply_saved_progress`. No window code: the Checklist tab shows it, and the tests run without a window.
//
// Areas are the hint areas of generator/hints.c3: a check's dungeon, else its region (stage folder), else what its
// name says. The scanned game knows each check's dungeon and region (`LocationAreas`, filled from the world); without
// a scan only the name is used, and a check whose name says nothing is listed under "Other checks".
//
// Zig: src/core/seedchecklist.zig (release 0.8.9).
module goggles::core::seedchecklist;
import goggles::core::fs;
import goggles::formats::toml;
import goggles::generator::hints;
import goggles::logic::logic;
import goggles::settings::table;
import goggles::platform::gamesave;
import goggles::game::event_locations, goggles::game::tree_spots, goggles::game::cow_spots;
import std::io, std::sort;
import std::collections::list, std::collections::map, std::collections::set;

const String SPOILER_FILE_NAME = "spoiler.json";
<* The spoiler log's text version: the only one with the prices of shop shelves and Business Scrubs. *>
const String SPOILER_TEXT_FILE_NAME = "spoiler.txt";
const String PROGRESS_FILE_NAME = "checklist.toml";

<* Check name -> hint area key ("KokiriForest", "FireTemple"), from the scanned game (hints::area_of of each location). *>
alias LocationAreas = HashMap{String, String};

<* Check name -> the actor hashes of the check's placed object in the stages (from the scanned game). *>
alias CheckObjectKeys = HashMap{String, ulong[]};

<* Zig: LoadError (OutOfMemory panics in C3). *>
excuse
{
	<* the seed folder has no spoiler.json (made by an older version with Create Spoiler Log off) or it can't be read *>
	SPOILER_MISSING,
	<* spoiler.json isn't the JSON the randomizer writes (no "locations" object) *>
	SPOILER_UNREADABLE,
}

<* The lookups below that Zig answered with null. *>
excuse
{
	<* no tracker entry has that id, or the item steps up none (rupees, hearts, ammo...) *>
	NO_TRACKER_ENTRY,
	<* the tracker entry has no icon of the game for that level *>
	NO_TRACKER_ICON,
	<* the tracker entry shows no count in its icon's corner (tiers, a key ring) *>
	NO_CORNER_COUNT,
}

<* One check of the seed: where it is and what it holds. *>
struct Check
{
	String location_name;
	String item_name;
	<* index into `SeedChecklist.areas` *>
	usz area_index;
	bool done;
	<* marked done by Track save (not by hand): unmarked again when the save goes back (rewind_to_game_save) *>
	bool marked_by_save;
	<* a new save of this seed already owns its item (Skip Child Zelda's three, Rauru's with an adult start), so every
	   save shows it done (find_checks_owned_at_start) *>
	bool owned_at_start;
	<* an Archipelago seed's check holding another player's item: that player's name and the item (`item_name` is the
	   stand-in the seed holds); both "" for this player's own items (seedchecklist_archipelago.c3) *>
	String owner_name;
	String owner_item_name;
	<* what it costs in rupees, from spoiler.txt (a shop shelf or a Business Scrub holding a shuffled item; 0: free
	   or unknown). Reachable only asks for the wallet that holds it (seedchecklist_reachable.c3). *>
	long price;
	<* a shop shelf the player has seen (Link walked into its shop; the overlay marks it): until it's bought it shows its
	   item and price (seedchecklist_shops.c3) *>
	bool seen;
	<* a shuffled shop shelf: the game's save flag that shows it bought (shop_shelf_flags.tsv), "" when unknown *>
	String bought_flag;
	<* a shop shelf holding junk: the shelf keeps its normal goods, so `item_name` is never sold there (spoiler.txt's
	   "(normal shop goods)", apply_spoiler_prices) *>
	bool normal_shop_goods;
}

<* The checks of one hint area: `checks[check_start : check_count]`. *>
struct AreaGroup
{
	String display_name;
	usz check_start;
	usz check_count;
	usz done_count;
	<* its checks are hidden in the tab (only the heading shows) *>
	bool collapsed;
}

// ------------------------------------------------------------------------------------------------------- the tracker

enum TrackerGroup : char
{
	EQUIPMENT,
	TRADE,
	SONGS,
	SPIRITUAL_STONES_AND_MEDALLIONS,
	DUNGEON_ITEMS,
}

<* Zig's union TrackerKind: which of `TrackerEntry.tiers` / `TrackerEntry.count` the entry uses. *>
enum TrackerKind : char
{
	<* clicked up through `tiers` (a progressive item's tiers; one name for a plain toggle), then back to none *>
	TIERS,
	<* counted up to `count`, then back to 0. The number is this default unless the seed says otherwise (small keys) *>
	COUNT,
}

struct TrackerEntry
{
	<* the key in checklist.toml, and the button's name (cl_track_<id>) and action (cl.track.<id>) in checklist.xml *>
	String id;
	<* what the button says while the player has none *>
	String label;
	TrackerGroup group;
	TrackerKind kind;
	<* TIERS: the tier names *>
	String[] tiers;
	<* COUNT: the default highest count *>
	char count;
	<* small keys: the dungeon (logic::KEY_DUNGEONS index `key_dungeon`), whose key ring or key count in the spoiler
	   log sets the number (Zig: key_dungeon: ?usize) *>
	bool has_key_dungeon;
	usz key_dungeon;
	<* Track save: per tier, the game's Bool flags that mean it is owned ("IsGet.Item_Hookshot"; alternatives
	   separated by "|"). The highest tier whose flag is set is the level. Small keys: the key ring's flag. *>
	String[] save_tier_flags;
	<* Track save: the game's Int flag holding the count ("PouchData.Item_Token_Gold.StockNum"; a dungeon's
	   SmallKeyNum, the keys held now). A null String when none. *>
	String save_count_flag;
	<* The game's icon of each tier (game/itemicons names: "Item_Hookshot", "OcarinaMelodyIcon_00"); a count has one,
	   or several it goes through in turn (the heart pieces' quarters). Empty: each tier's save flag names it
	   (IsGet.<icon>, PouchData.<icon>.StockNum), see `tracker_icon_name`. *>
	String[] icons;
	<* The icon shown in gray while the player has none (the Bomb Bag's bomb); a null String: the first tier's icon. *>
	String empty_icon;
	<* NONE: every seed has this button. Else the 0.9 setting a seed needs on to have it (see `TrackerFeatures`). *>
	TrackerFeature only_with;
}

<* A 0.9 setting that changes the tracker. *>
enum TrackerFeature : char
{
	NONE,
	<* Climbing Requires the Ladder: the Ladder gets a button *>
	CLIMBING_REQUIRES_LADDER,
}

<*
 The settings of a seed that change its tracker (read from spoiler.json's "settings"; all off for an older seed):
 - Swimming Requires Bronze Scale: the scale button goes Bronze Scale, Silver Scale, Golden Scale (the scale line's
   first copy is the Bronze Scale: logic/progressive's scale_tiers_with_bronze), as `SCALE_ENTRY_WITH_BRONZE_SCALE`;
 - Climbing Requires the Ladder: the Ladder's button (`only_with` CLIMBING_REQUIRES_LADDER) is shown.
 With both off the tracker is the one of 0.8.9 (the Zig reference), checklist.toml included.
*>
struct TrackerFeatures
{
	bool swimming_requires_bronze_scale;
	bool climbing_requires_ladder;
}

<* Does a seed with these settings have tracker entry `entry_index`'s button? *>
fn bool TrackerFeatures.shows(self, usz entry_index)
{
	switch (TRACKER_ENTRIES[entry_index].only_with)
	{
		case NONE: return true;
		case CLIMBING_REQUIRES_LADDER: return self.climbing_requires_ladder;
	}
}

<* Tracker entry `entry_index` as a seed with these settings has it (the scale's three tiers with the Bronze Scale). *>
fn TrackerEntry TrackerFeatures.entry(self, usz entry_index)
{
	if (self.swimming_requires_bronze_scale && entry_index == tracker_entry_index(SCALE_ENTRY_ID)!!) return SCALE_ENTRY_WITH_BRONZE_SCALE;
	return TRACKER_ENTRIES[entry_index];
}

const String SCALE_ENTRY_ID @local = "scale";

<*
 The scale button with Swimming Requires Bronze Scale: the Bronze Scale first. Its flag is the one the generator adds
 to the save (generator/bronze_scale BRONZE_SCALE_FLAG), and its icon (Item_Scale_Bronze, from that flag) the one
 game/itemicons tints from the Silver Scale's, as the generator tints the game's. Gray while none: the Silver Scale's,
 as without the setting.
*>
const TrackerEntry SCALE_ENTRY_WITH_BRONZE_SCALE = {
	.id = SCALE_ENTRY_ID, .label = "Scale", .group = EQUIPMENT, .kind = TIERS,
	.tiers = { "Bronze Scale", "Silver Scale", "Golden Scale" },
	.save_tier_flags = { "IsGet.Item_Scale_Bronze", "IsGet.Item_Scale_Silver", "IsGet.Item_Scale_Gold" },
	.empty_icon = "Item_Scale_Silver",
};

<*
 Every button of the item tracker, in the order checklist.toml lists them: equipment, trade items, songs, stones and
 medallions, then the dungeon items.

 Equipment and trade flags are the game's own (IsGet.<the item's actor name>), as the generator's save-data edits use
 them; each was checked to exist in a Longshot save. The songs' and the stones' and medallions' icons are the game's
 menu pictures (game/itemicons says which is which); OcarinaMelodyIcon_06 is the Scarecrow's song.

 Bottles: up to 4 (Ruto's Letter counts as one, as in the game). Why no count from the save: it keeps one content per
 bottle slot, and an empty bottle and a slot without a bottle read the same ("Empty"). So bottles are counted by the
 checks marked done that held one (by hand or by Track save) and by clicks; the save's IsGet flags (some bottle was
 ever got: every bottle the game has, Ruto's Letter included) only make it at least one.

 Skulltula tokens: the game has 100 Gold Skulltulas; each check holding a token counts one up by itself.

 Pieces of Heart: counted by the checks marked done that held one (by hand or by Track save) and by clicks, up to the
 seed's own number of them (36 without a spoiler count). Why no count from the save: its pouch count of heart pieces
 wasn't seen past one, so it isn't known whether it starts over at each new heart. The icon shows the heart being
 filled: a quarter, a half, three quarters, then the whole heart at every fourth piece.

 The dungeon buttons follow the logic's dungeon tables (Zig builds them at compile time from logic.key_dungeons and
 logic.map_dungeons; the test `the_dungeon_buttons_follow_the_logics_dungeon_tables` checks this list against them):
 small keys and a boss key per key dungeon (Ganon's Castle has a boss key too, though the logic doesn't count it), a
 map and a compass per map dungeon. Their save flags are the dungeon's DungeonInfo.<folder> members and the key
 ring's IsGet flag.
*>
const TrackerEntry[*] TRACKER_ENTRIES = {
	// equipment
	{ .id = "ocarina", .label = "Ocarina", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Fairy Ocarina", "Ocarina of Time" }, .save_tier_flags = { "IsGet.Item_Ocarina_Fairy", "IsGet.Item_Ocarina_Time" } },
	{ .id = "kokiri_sword", .label = "Kokiri Sword", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Kokiri Sword" }, .save_tier_flags = { "IsGet.Weapon_Sword_Kokiri" } },
	{ .id = "biggoron_sword", .label = "Biggoron Sword", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Biggoron Sword" }, .save_tier_flags = { "IsGet.Weapon_Sword_Biggoron|IsGet.Weapon_Sword_Giant" }, .icons = { "Weapon_Sword_Biggoron" } },
	{ .id = "master_sword", .label = "Master Sword", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Master Sword" }, .save_tier_flags = { "IsGet.Weapon_Sword_Master" } },
	{ .id = "deku_shield", .label = "Deku Shield", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Deku Shield" }, .save_tier_flags = { "IsGet.Weapon_Shield_Deku" } },
	{ .id = "mirror_shield", .label = "Mirror Shield", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Mirror Shield" }, .save_tier_flags = { "IsGet.Weapon_Shield_Mirror" } },
	{ .id = "hylian_shield", .label = "Hylian Shield", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Hylian Shield" }, .save_tier_flags = { "IsGet.Weapon_Shield_Hylian" } },
	{ .id = "slingshot", .label = "Slingshot", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Slingshot" }, .save_tier_flags = { "IsGet.Weapon_Range_SlingShot" } },
	{ .id = "deku_seed_bag", .label = "Deku Seed Bag", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Small Seed Bag", "Big Seed Bag", "Biggest Seed Bag" }, .save_tier_flags = { "IsGet.Item_BulletBag_Small", "IsGet.Item_BulletBag_Medium", "IsGet.Item_BulletBag_Large" }, .empty_icon = "Item_DekuSeed" },
	{ .id = "bow", .label = "Bow", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Bow" }, .save_tier_flags = { "IsGet.Weapon_Range_Bow" } },
	{ .id = "quiver", .label = "Quiver", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Small Quiver", "Medium Quiver", "Large Quiver" }, .save_tier_flags = { "IsGet.Item_Quiver_Small", "IsGet.Item_Quiver_Medium", "IsGet.Item_Quiver_Large" }, .empty_icon = "Item_Arrow_Normal" },
	{ .id = "fire_arrow", .label = "Fire Arrow", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Fire Arrow" }, .save_tier_flags = { "IsGet.Item_Arrow_Fire" } },
	{ .id = "ice_arrow", .label = "Ice Arrow", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Ice Arrow" }, .save_tier_flags = { "IsGet.Item_Arrow_Ice" } },
	{ .id = "light_arrow", .label = "Light Arrow", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Light Arrow" }, .save_tier_flags = { "IsGet.Item_Arrow_Light" } },
	{ .id = "bomb_bag", .label = "Bomb Bag", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Bomb Bag", "Big Bomb Bag", "Biggest Bomb Bag" }, .save_tier_flags = { "IsGet.Item_BombBag_Small", "IsGet.Item_BombBag_Medium", "IsGet.Item_BombBag_Large" }, .empty_icon = "Item_Bomb" },
	{ .id = "boomerang", .label = "Boomerang", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Boomerang" }, .save_tier_flags = { "IsGet.Item_Boomerang" } },
	{ .id = "hookshot", .label = "Hookshot", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Hookshot", "Longshot" }, .save_tier_flags = { "IsGet.Item_Hookshot", "IsGet.Item_Longshot" } },
	{ .id = "megaton_hammer", .label = "Megaton Hammer", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Megaton Hammer" }, .save_tier_flags = { "IsGet.Item_Hammer" } },
	{ .id = "lens_of_truth", .label = "Lenses of Truth", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Lenses of Truth" }, .save_tier_flags = { "IsGet.Armor_GlassTruth" } },
	{ .id = "iron_boots", .label = "Iron Boots", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Iron Boots" }, .save_tier_flags = { "IsGet.Armor_Adult_HeavyBoot" } },
	{ .id = "hover_boots", .label = "Hover Boots", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Hover Boots" }, .save_tier_flags = { "IsGet.Armor_Adult_HoverBoot" } },
	{ .id = "strength", .label = "Strength", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Goron's Bracelet", "Silver Gauntlets", "Golden Gauntlets" }, .save_tier_flags = { "IsGet.Armor_Child_Gauntlet_Goron", "IsGet.Armor_Adult_Gauntlet_Silver", "IsGet.Armor_Adult_Gauntlet_Gold" } },
	{ .id = "scale", .label = "Scale", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Silver Scale", "Golden Scale" }, .save_tier_flags = { "IsGet.Item_Scale_Silver", "IsGet.Item_Scale_Gold" } },
	{ .id = "magic", .label = "Magic", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Magic", "Double Magic" }, .save_tier_flags = { "IsGet.Item_FairyBless_MP", "IsGet.Item_FairyBless_MPDouble" } },
	{ .id = "wallet", .label = "Wallet", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Child's Wallet", "Adult's Wallet", "Giant's Wallet" }, .save_tier_flags = { "IsGet.Item_Wallet_Small", "IsGet.Item_Wallet_Medium", "IsGet.Item_Wallet_Large" } },
	{ .id = "double_defense", .label = "Double Defense", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Double Defense" }, .save_tier_flags = { "IsGet.Item_FairyBless_DefenseDouble" } },
	{ .id = "dins_fire", .label = "Din's Fire", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Din's Fire" }, .save_tier_flags = { "IsGet.Item_DinFire" } },
	{ .id = "farores_wind", .label = "Farore's Wind", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Farore's Wind" }, .save_tier_flags = { "IsGet.Item_FaroreWind" } },
	{ .id = "nayrus_love", .label = "Nayru's Love", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Nayru's Love" }, .save_tier_flags = { "IsGet.Item_NayruLove" } },
	{ .id = "bottles", .label = "Bottles", .group = EQUIPMENT, .kind = COUNT, .count = 4, .save_tier_flags = { "IsGet.Item_Bottle|IsGet.Item_Bottle_Milk|IsGet.Item_Bottle_HalfMilk|IsGet.Item_Bottle_Letter|IsGet.Item_Bottle_RedPotion|IsGet.Item_Bottle_GreenPotion|IsGet.Item_Bottle_BluePotion|IsGet.Item_Bottle_Fairy|IsGet.Item_Bottle_Fish|IsGet.Item_Bottle_Bug|IsGet.Item_Bottle_Poe|IsGet.Item_Bottle_BigPoe|IsGet.Item_Bottle_BlueFire" }, .icons = { "Item_Bottle" } },
	{ .id = "gerudo_pass", .label = "Gerudo Pass", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Gerudo Pass" }, .save_tier_flags = { "IsGet.Item_Token_Gerudo" } },
	{ .id = "echo_gem", .label = "Echo Gem", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Echo Gem" }, .save_tier_flags = { "IsGet.Item_AgonyStone" } },
	{ .id = "goron_tunic", .label = "Goron Tunic", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Goron Tunic" }, .save_tier_flags = { "IsGet.Armor_Adult_Goron" } },
	{ .id = "zora_tunic", .label = "Zora Tunic", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Zora Tunic" }, .save_tier_flags = { "IsGet.Armor_Adult_Zora" } },
	{ .id = "skulltula_tokens", .label = "Skulltula Tokens", .group = EQUIPMENT, .kind = COUNT, .count = 100, .save_count_flag = "PouchData.Item_Token_Gold.StockNum" },
	{ .id = "heart_pieces", .label = "Pieces of Heart", .group = EQUIPMENT, .kind = COUNT, .count = 36, .icons = { "CollectHeartPiece_00", "CollectHeartPiece_01", "CollectHeartPiece_02", "CollectHeartBase_00" }, .empty_icon = "CollectHeartPiece_03" },
	// trade items: child (the egg, its cucco, Zelda's Letter, the masks), then adult (Pocket Egg through the Biggoron Receipt)
	{ .id = "weird_egg", .label = "Weird Egg", .group = TRADE, .kind = TIERS, .tiers = { "Weird Egg" }, .save_tier_flags = { "IsGet.Item_WeirdEgg" } },
	{ .id = "child_cucco", .label = "Cucco", .group = TRADE, .kind = TIERS, .tiers = { "Cucco" }, .save_tier_flags = { "IsGet.Item_AlarmCucco" } },
	{ .id = "zeldas_letter", .label = "Zelda's Letter", .group = TRADE, .kind = TIERS, .tiers = { "Zelda's Letter" }, .save_tier_flags = { "IsGet.Item_ZeldaLetter" } },
	{ .id = "keaton_mask", .label = "Keaton Mask", .group = TRADE, .kind = TIERS, .tiers = { "Keaton Mask" }, .save_tier_flags = { "IsGet.Armor_Child_Mask_Keaton" } },
	{ .id = "skull_mask", .label = "Skull Mask", .group = TRADE, .kind = TIERS, .tiers = { "Skull Mask" }, .save_tier_flags = { "IsGet.Armor_Child_Mask_Skull" } },
	{ .id = "spooky_mask", .label = "Spooky Mask", .group = TRADE, .kind = TIERS, .tiers = { "Spooky Mask" }, .save_tier_flags = { "IsGet.Armor_Child_Mask_Spooky" } },
	{ .id = "bunny_hood", .label = "Bunny Hood", .group = TRADE, .kind = TIERS, .tiers = { "Bunny Hood" }, .save_tier_flags = { "IsGet.Armor_Child_Mask_Bunny" } },
	{ .id = "goron_mask", .label = "Goron Mask", .group = TRADE, .kind = TIERS, .tiers = { "Goron Mask" }, .save_tier_flags = { "IsGet.Armor_Child_Mask_Goron" } },
	{ .id = "zora_mask", .label = "Zora Mask", .group = TRADE, .kind = TIERS, .tiers = { "Zora Mask" }, .save_tier_flags = { "IsGet.Armor_Child_Mask_Zora" } },
	{ .id = "gerudo_mask", .label = "Gerudo Mask", .group = TRADE, .kind = TIERS, .tiers = { "Gerudo Mask" }, .save_tier_flags = { "IsGet.Armor_Child_Mask_Gerudo" } },
	{ .id = "mask_of_truth", .label = "Mask of Truth", .group = TRADE, .kind = TIERS, .tiers = { "Mask of Truth" }, .save_tier_flags = { "IsGet.Armor_Child_Mask_Truth" } },
	{ .id = "pocket_egg", .label = "Pocket Egg", .group = TRADE, .kind = TIERS, .tiers = { "Pocket Egg" }, .save_tier_flags = { "IsGet.Item_PocketEgg" } },
	{ .id = "pocket_cucco", .label = "Pocket Cucco", .group = TRADE, .kind = TIERS, .tiers = { "Pocket Cucco" }, .save_tier_flags = { "IsGet.Item_PocketCucco" } },
	{ .id = "cojiro", .label = "Cojiro", .group = TRADE, .kind = TIERS, .tiers = { "Cojiro" }, .save_tier_flags = { "IsGet.Item_CojiroCucco" } },
	{ .id = "odd_mushroom", .label = "Odd Mushroom", .group = TRADE, .kind = TIERS, .tiers = { "Odd Mushroom" }, .save_tier_flags = { "IsGet.Item_OddMushroom" } },
	{ .id = "odd_potion", .label = "Odd Potion", .group = TRADE, .kind = TIERS, .tiers = { "Odd Potion" }, .save_tier_flags = { "IsGet.Item_OddPowder" } },
	{ .id = "poachers_saw", .label = "Poacher's Saw", .group = TRADE, .kind = TIERS, .tiers = { "Poacher's Saw" }, .save_tier_flags = { "IsGet.Item_PoacherSaw" } },
	{ .id = "broken_sword", .label = "Broken Goron's Sword", .group = TRADE, .kind = TIERS, .tiers = { "Broken Goron's Sword" }, .save_tier_flags = { "IsGet.Item_BrokenSword" } },
	{ .id = "prescription", .label = "Prescription", .group = TRADE, .kind = TIERS, .tiers = { "Prescription" }, .save_tier_flags = { "IsGet.Item_Prescription" } },
	{ .id = "eyeball_frog", .label = "Eyeball Frog", .group = TRADE, .kind = TIERS, .tiers = { "Eyeball Frog" }, .save_tier_flags = { "IsGet.Item_EyeballFrog" } },
	{ .id = "eye_drops", .label = "Eye Drops", .group = TRADE, .kind = TIERS, .tiers = { "Eye Drops" }, .save_tier_flags = { "IsGet.Item_EyeDrop" } },
	{ .id = "claim_check", .label = "Claim Check", .group = TRADE, .kind = TIERS, .tiers = { "Claim Check" }, .save_tier_flags = { "IsGet.Item_ClaimCheck" } },
	// songs
	{ .id = "zeldas_lullaby", .label = "Zelda's Lullaby", .group = SONGS, .kind = TIERS, .tiers = { "Zelda's Lullaby" }, .save_tier_flags = { "IsGet.Item_Melody_ZeldaLullaby" }, .icons = { "OcarinaMelodyIcon_00" } },
	{ .id = "eponas_song", .label = "Epona's Song", .group = SONGS, .kind = TIERS, .tiers = { "Epona's Song" }, .save_tier_flags = { "IsGet.Item_Melody_EponaSong" }, .icons = { "OcarinaMelodyIcon_01" } },
	{ .id = "sarias_song", .label = "Saria's Song", .group = SONGS, .kind = TIERS, .tiers = { "Saria's Song" }, .save_tier_flags = { "IsGet.Item_Melody_SariaSong" }, .icons = { "OcarinaMelodyIcon_02" } },
	{ .id = "suns_song", .label = "Sun's Song", .group = SONGS, .kind = TIERS, .tiers = { "Sun's Song" }, .save_tier_flags = { "IsGet.Item_Melody_SunSong" }, .icons = { "OcarinaMelodyIcon_03" } },
	{ .id = "song_of_time", .label = "Song of Time", .group = SONGS, .kind = TIERS, .tiers = { "Song of Time" }, .save_tier_flags = { "IsGet.Item_Melody_TimeSong" }, .icons = { "OcarinaMelodyIcon_04" } },
	{ .id = "song_of_storms", .label = "Song of Storms", .group = SONGS, .kind = TIERS, .tiers = { "Song of Storms" }, .save_tier_flags = { "IsGet.Item_Melody_StormSong" }, .icons = { "OcarinaMelodyIcon_05" } },
	{ .id = "minuet_of_forest", .label = "Minuet of the Forest", .group = SONGS, .kind = TIERS, .tiers = { "Minuet of the Forest" }, .save_tier_flags = { "IsGet.Item_Melody_ForestMinuet" }, .icons = { "OcarinaMelodyIcon_07" } },
	{ .id = "bolero_of_fire", .label = "Bolero of Fire", .group = SONGS, .kind = TIERS, .tiers = { "Bolero of Fire" }, .save_tier_flags = { "IsGet.Item_Melody_FireBolero" }, .icons = { "OcarinaMelodyIcon_08" } },
	{ .id = "serenade_of_water", .label = "Serenade of Water", .group = SONGS, .kind = TIERS, .tiers = { "Serenade of Water" }, .save_tier_flags = { "IsGet.Item_Melody_WaterSerenade" }, .icons = { "OcarinaMelodyIcon_09" } },
	{ .id = "requiem_of_spirit", .label = "Requiem of Spirit", .group = SONGS, .kind = TIERS, .tiers = { "Requiem of Spirit" }, .save_tier_flags = { "IsGet.Item_Melody_SpiritRequiem" }, .icons = { "OcarinaMelodyIcon_10" } },
	{ .id = "nocturne_of_shadow", .label = "Nocturne of Shadow", .group = SONGS, .kind = TIERS, .tiers = { "Nocturne of Shadow" }, .save_tier_flags = { "IsGet.Item_Melody_ShadowNocturne" }, .icons = { "OcarinaMelodyIcon_11" } },
	{ .id = "prelude_of_light", .label = "Prelude of Light", .group = SONGS, .kind = TIERS, .tiers = { "Prelude of Light" }, .save_tier_flags = { "IsGet.Item_Melody_LightPrelude" }, .icons = { "OcarinaMelodyIcon_12" } },
	// spiritual stones and medallions
	{ .id = "kokiri_emerald", .label = "Kokiri Emerald", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Kokiri Emerald" }, .save_tier_flags = { "IsGet.Item_Stone_Forest" }, .icons = { "DataFileImportantIcon_00" } },
	{ .id = "goron_ruby", .label = "Goron Ruby", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Goron Ruby" }, .save_tier_flags = { "IsGet.Item_Stone_Fire" }, .icons = { "DataFileImportantIcon_01" } },
	{ .id = "zora_sapphire", .label = "Zora Sapphire", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Zora Sapphire" }, .save_tier_flags = { "IsGet.Item_Stone_Water" }, .icons = { "DataFileImportantIcon_02" } },
	{ .id = "forest_medallion", .label = "Forest Medallion", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Forest Medallion" }, .save_tier_flags = { "IsGet.Item_Medal_Forest" }, .icons = { "DataFileImportantIcon_04" } },
	{ .id = "fire_medallion", .label = "Fire Medallion", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Fire Medallion" }, .save_tier_flags = { "IsGet.Item_Medal_Fire" }, .icons = { "DataFileImportantIcon_05" } },
	{ .id = "water_medallion", .label = "Water Medallion", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Water Medallion" }, .save_tier_flags = { "IsGet.Item_Medal_Water" }, .icons = { "DataFileImportantIcon_06" } },
	{ .id = "shadow_medallion", .label = "Shadow Medallion", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Shadow Medallion" }, .save_tier_flags = { "IsGet.Item_Medal_Shadow" }, .icons = { "DataFileImportantIcon_08" } },
	{ .id = "spirit_medallion", .label = "Spirit Medallion", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Spirit Medallion" }, .save_tier_flags = { "IsGet.Item_Medal_Spirit" }, .icons = { "DataFileImportantIcon_07" } },
	{ .id = "light_medallion", .label = "Light Medallion", .group = SPIRITUAL_STONES_AND_MEDALLIONS, .kind = TIERS, .tiers = { "Light Medallion" }, .save_tier_flags = { "IsGet.Item_Medal_Light" }, .icons = { "DataFileImportantIcon_03" } },
	// dungeon items: per key dungeon its small keys (and boss key), then per map dungeon its map and compass
	{ .id = "small_keys_ForestTemple", .label = "Keys", .group = DUNGEON_ITEMS, .kind = COUNT, .count = 5, .has_key_dungeon = true, .key_dungeon = 0, .save_tier_flags = { "IsGet.Item_KeyRing_ForestTemple" }, .save_count_flag = "DungeonInfo.ForestTemple.SmallKeyNum", .icons = { "Item_Dungeon_SmallKey" } },
	{ .id = "boss_key_ForestTemple", .label = "Boss Key", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Boss Key" }, .save_tier_flags = { "DungeonInfo.ForestTemple.IsGetBossKey" }, .icons = { "Item_Dungeon_BossKey" } },
	{ .id = "small_keys_FireTemple", .label = "Keys", .group = DUNGEON_ITEMS, .kind = COUNT, .count = 8, .has_key_dungeon = true, .key_dungeon = 1, .save_tier_flags = { "IsGet.Item_KeyRing_FireTemple" }, .save_count_flag = "DungeonInfo.FireTemple.SmallKeyNum", .icons = { "Item_Dungeon_SmallKey" } },
	{ .id = "boss_key_FireTemple", .label = "Boss Key", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Boss Key" }, .save_tier_flags = { "DungeonInfo.FireTemple.IsGetBossKey" }, .icons = { "Item_Dungeon_BossKey" } },
	{ .id = "small_keys_WaterTemple", .label = "Keys", .group = DUNGEON_ITEMS, .kind = COUNT, .count = 6, .has_key_dungeon = true, .key_dungeon = 2, .save_tier_flags = { "IsGet.Item_KeyRing_WaterTemple" }, .save_count_flag = "DungeonInfo.WaterTemple.SmallKeyNum", .icons = { "Item_Dungeon_SmallKey" } },
	{ .id = "boss_key_WaterTemple", .label = "Boss Key", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Boss Key" }, .save_tier_flags = { "DungeonInfo.WaterTemple.IsGetBossKey" }, .icons = { "Item_Dungeon_BossKey" } },
	{ .id = "small_keys_ShadowTemple", .label = "Keys", .group = DUNGEON_ITEMS, .kind = COUNT, .count = 5, .has_key_dungeon = true, .key_dungeon = 3, .save_tier_flags = { "IsGet.Item_KeyRing_ShadowTemple" }, .save_count_flag = "DungeonInfo.ShadowTemple.SmallKeyNum", .icons = { "Item_Dungeon_SmallKey" } },
	{ .id = "boss_key_ShadowTemple", .label = "Boss Key", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Boss Key" }, .save_tier_flags = { "DungeonInfo.ShadowTemple.IsGetBossKey" }, .icons = { "Item_Dungeon_BossKey" } },
	{ .id = "small_keys_SpiritTemple", .label = "Keys", .group = DUNGEON_ITEMS, .kind = COUNT, .count = 5, .has_key_dungeon = true, .key_dungeon = 4, .save_tier_flags = { "IsGet.Item_KeyRing_SpiritTemple" }, .save_count_flag = "DungeonInfo.SpiritTemple.SmallKeyNum", .icons = { "Item_Dungeon_SmallKey" } },
	{ .id = "boss_key_SpiritTemple", .label = "Boss Key", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Boss Key" }, .save_tier_flags = { "DungeonInfo.SpiritTemple.IsGetBossKey" }, .icons = { "Item_Dungeon_BossKey" } },
	{ .id = "small_keys_BottomOfTheWell", .label = "Keys", .group = DUNGEON_ITEMS, .kind = COUNT, .count = 3, .has_key_dungeon = true, .key_dungeon = 5, .save_tier_flags = { "IsGet.Item_KeyRing_Well" }, .save_count_flag = "DungeonInfo.BottomOfTheWell.SmallKeyNum", .icons = { "Item_Dungeon_SmallKey" } },
	{ .id = "small_keys_GerudoTrainingGround", .label = "Keys", .group = DUNGEON_ITEMS, .kind = COUNT, .count = 9, .has_key_dungeon = true, .key_dungeon = 6, .save_tier_flags = { "IsGet.Item_KeyRing_GTG" }, .save_count_flag = "DungeonInfo.GerudoTrainingGround.SmallKeyNum", .icons = { "Item_Dungeon_SmallKey" } },
	{ .id = "small_keys_InsideGanonCastle", .label = "Keys", .group = DUNGEON_ITEMS, .kind = COUNT, .count = 2, .has_key_dungeon = true, .key_dungeon = 7, .save_tier_flags = { "IsGet.Item_KeyRing_Ganon" }, .save_count_flag = "DungeonInfo.InsideGanonCastle.SmallKeyNum", .icons = { "Item_Dungeon_SmallKey" } },
	{ .id = "boss_key_InsideGanonCastle", .label = "Boss Key", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Boss Key" }, .save_tier_flags = { "DungeonInfo.InsideGanonCastle.IsGetBossKey" }, .icons = { "Item_Dungeon_BossKey" } },
	{ .id = "map_InsideTheDekuTree", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.InsideTheDekuTree.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_InsideTheDekuTree", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.InsideTheDekuTree.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_DodongoCavern", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.DodongoCavern.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_DodongoCavern", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.DodongoCavern.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_InsideJabuJabuBelly", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.InsideJabuJabuBelly.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_InsideJabuJabuBelly", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.InsideJabuJabuBelly.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_ForestTemple", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.ForestTemple.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_ForestTemple", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.ForestTemple.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_FireTemple", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.FireTemple.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_FireTemple", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.FireTemple.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_WaterTemple", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.WaterTemple.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_WaterTemple", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.WaterTemple.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_ShadowTemple", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.ShadowTemple.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_ShadowTemple", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.ShadowTemple.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_SpiritTemple", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.SpiritTemple.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_SpiritTemple", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.SpiritTemple.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_BottomOfTheWell", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.BottomOfTheWell.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_BottomOfTheWell", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.BottomOfTheWell.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	{ .id = "map_IceCavern", .label = "Map", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Map" }, .save_tier_flags = { "DungeonInfo.IceCavern.IsGetMap" }, .icons = { "Item_Dungeon_Map" } },
	{ .id = "compass_IceCavern", .label = "Compass", .group = DUNGEON_ITEMS, .kind = TIERS, .tiers = { "Compass" }, .save_tier_flags = { "DungeonInfo.IceCavern.IsGetCompass" }, .icons = { "Item_Dungeon_Compass" } },
	// 0.9 settings' buttons (from FIRST_FEATURE_TRACKER_ENTRY on), last so every 0.8.9 button keeps its index. The
	// Ladder's flag is the one the generator adds (generator/ladder LADDER_FLAG); its icon (Item_Ladder, from that
	// flag) is drawn by game/itemicons, the game having no picture of it.
	{ .id = "ladder", .label = "Ladder", .group = EQUIPMENT, .kind = TIERS, .tiers = { "Ladder" }, .save_tier_flags = { "IsGet.Item_Ladder" }, .only_with = CLIMBING_REQUIRES_LADDER },
};
const usz TRACKER_ENTRY_COUNT = TRACKER_ENTRIES.len;
<* The first entry only some seeds have (`TrackerEntry.only_with`); the ones before are 0.8.9's, in its order. *>
const usz FIRST_FEATURE_TRACKER_ENTRY = TRACKER_ENTRY_COUNT - 1;

<* The tracker entry with `id`, or NO_TRACKER_ENTRY. Zig: trackerEntryIndex. *>
fn usz? tracker_entry_index(String id)
{
	foreach (usz index, entry : TRACKER_ENTRIES) if (entry.id == id) return index;
	return NO_TRACKER_ENTRY~;
}

<* The tracker entry whose id is `id_prefix` followed by `dungeon_folder` ("small_keys_" "FireTemple"), without
   building the id (Zig: trackerEntryIndex("small_keys_" ++ dungeon.folder) at compile time). *>
fn usz? dungeon_tracker_entry_index(String id_prefix, String dungeon_folder) @private
{
	foreach (usz index, entry : TRACKER_ENTRIES)
	{
		if (entry.id.len == id_prefix.len + dungeon_folder.len && entry.id.starts_with(id_prefix)
			&& entry.id[id_prefix.len..] == dungeon_folder) return index;
	}
	return NO_TRACKER_ENTRY~;
}

struct KeyDungeonAlias @local
{
	String folder;
	String name;
}

<* Other names the game's text gives a key dungeon in item names ("Boss Key (Inside Ganondorf's Castle)"). *>
const KeyDungeonAlias[3] KEY_DUNGEON_ALIASES @local = {
	{ .folder = "InsideGanonCastle", .name = "Inside Ganondorf's Castle" },
	{ .folder = "InsideGanonCastle", .name = "Ganondorf's Castle" },
	{ .folder = "GerudoTrainingGround", .name = "Gerudo Training Grounds" },
};

<* True when `item_name` is "<prefix> (<the dungeon's name or an alias>)". Zig: isDungeonItem. *>
fn bool is_dungeon_item(String item_name, String prefix, String dungeon_folder, String dungeon_name) @local
{
	if (!item_name.starts_with(prefix) || !item_name.ends_with(")")) return false;
	// why this guard: Zig slices item_name[prefix.len .. len - 1], and the prefixes all end in "(", so a name that is
	// the prefix alone ends in "(" and not ")" and never gets here; a shorter slice can't happen
	String inside = item_name[prefix.len : item_name.len - 1 - prefix.len];
	if (inside == dungeon_name) return true;
	foreach (dungeon_alias : KEY_DUNGEON_ALIASES)
	{
		if (dungeon_alias.folder == dungeon_folder && inside == dungeon_alias.name) return true;
	}
	return false;
}

struct ItemTrackerName
{
	String item_name;
	String entry_id;
}

<*
 Spoiler log item names -> the tracker entry they step up (besides the dungeon items, matched by their dungeon, the
 songs, stones and medallions, matched by their button's name, and the bottles). A progressive item and each of its
 tiers step up the same entry. The names are the game's own (its item text), as the spoiler log writes them, with the
 usual names of a few items besides.
*>
const ItemTrackerName[*] ITEM_TRACKER_NAMES = {
	{ "Progressive Ocarina", "ocarina" },
	{ "Fairy Ocarina", "ocarina" },
	{ "Ocarina of Time", "ocarina" },
	{ "Kokiri Sword", "kokiri_sword" },
	{ "Master Sword", "master_sword" },
	{ "Biggoron Sword", "biggoron_sword" },
	{ "Giant's Knife", "biggoron_sword" },
	{ "Deku Shield", "deku_shield" },
	{ "Hylian Shield", "hylian_shield" },
	{ "Mirror Shield", "mirror_shield" },
	{ "Fairy Slingshot", "slingshot" },
	{ "Progressive Deku Seed Bag", "deku_seed_bag" },
	{ "Fairy Bow", "bow" },
	{ "Progressive Quiver", "quiver" },
	{ "Fire Arrow", "fire_arrow" },
	{ "Ice Arrow", "ice_arrow" },
	{ "Light Arrow", "light_arrow" },
	{ "Bomb Bag", "bomb_bag" },
	{ "Progressive Bomb Bag", "bomb_bag" },
	{ "Boomerang", "boomerang" },
	{ "Progressive Hookshot", "hookshot" },
	{ "Hookshot", "hookshot" },
	{ "Longshot", "hookshot" },
	{ "Megaton Hammer", "megaton_hammer" },
	{ "Lenses of Truth", "lens_of_truth" },
	{ "Lens of Truth", "lens_of_truth" },
	{ "Iron Boots", "iron_boots" },
	{ "Hover Boots", "hover_boots" },
	{ "Progressive Strength Upgrade", "strength" },
	{ "Goron's Bracelet", "strength" },
	{ "Silver Gauntlets", "strength" },
	{ "Golden Gauntlets", "strength" },
	{ "Progressive Scale", "scale" },
	{ "Silver Scale", "scale" },
	{ "Golden Scale", "scale" },
	{ "Bronze Scale", "scale" },
	{ "Ladder", "ladder" },
	{ "Progressive Magic", "magic" },
	{ "Magic Meter", "magic" },
	{ "Gift of Improved Spin", "magic" },
	{ "Gift of Doubled Magic", "magic" },
	{ "Progressive Wallet", "wallet" },
	{ "Adult's Wallet", "wallet" },
	{ "Giant's Wallet", "wallet" },
	{ "Gift of Halved Damage", "double_defense" },
	{ "Double Defense", "double_defense" },
	{ "Din's Fire", "dins_fire" },
	{ "Farore's Wind", "farores_wind" },
	{ "Nayru's Love", "nayrus_love" },
	{ "Lon Lon Milk", "bottles" },
	{ "Ruto's Letter", "bottles" },
	{ "Gerudo Pass", "gerudo_pass" },
	{ "Gerudo Membership Card", "gerudo_pass" },
	{ "Echo Gem", "echo_gem" },
	{ "Goron Tunic", "goron_tunic" },
	{ "Zora Tunic", "zora_tunic" },
	{ "Weird Egg", "weird_egg" },
	{ "Wake-Up Cucco", "child_cucco" },
	{ "Cucco", "child_cucco" },
	{ "Zelda's Letter", "zeldas_letter" },
	{ "Keaton Mask", "keaton_mask" },
	{ "Skull Mask", "skull_mask" },
	{ "Spooky Mask", "spooky_mask" },
	{ "Bunny Hood", "bunny_hood" },
	{ "Goron Mask", "goron_mask" },
	{ "Zora Mask", "zora_mask" },
	{ "Gerudo Mask", "gerudo_mask" },
	{ "Mask of Truth", "mask_of_truth" },
	{ "Pocket Egg", "pocket_egg" },
	{ "Pocket Cucco", "pocket_cucco" },
	{ "Cojiro", "cojiro" },
	{ "Odd Mushroom", "odd_mushroom" },
	{ "Odd Poultice", "odd_potion" },
	{ "Odd Potion", "odd_potion" },
	{ "Poacher's Saw", "poachers_saw" },
	{ "Broken Goron Sword", "broken_sword" },
	{ "Broken Goron's Sword", "broken_sword" },
	{ "Prescription", "prescription" },
	{ "Eyeball Frog", "eyeball_frog" },
	{ "Specialty Eye Drops", "eye_drops" },
	{ "Eye Drops", "eye_drops" },
	{ "Biggoron Receipt", "claim_check" },
	{ "Claim Check", "claim_check" },
	{ "Zora's Sapphire", "zora_sapphire" },
	{ "Piece of Heart", "heart_pieces" },
	{ "Token", "skulltula_tokens" },
	{ "Gold Skulltula Token", "skulltula_tokens" },
};

<*
 The tracker entry an item of the spoiler log steps up, or NO_TRACKER_ENTRY (rupees, hearts, ammo...): a song, stone or
 medallion by its own name, a bottle (any item named "...Bottle..."), a dungeon's keys, boss key, map or compass by
 its dungeon, and the rest by `ITEM_TRACKER_NAMES`. Zig: trackerEntryForItem.
*>
fn usz? tracker_entry_for_item(String item_name)
{
	foreach (pair : ITEM_TRACKER_NAMES)
	{
		if (pair.item_name == item_name) return tracker_entry_index(pair.entry_id);
	}
	foreach (usz entry_index, entry : TRACKER_ENTRIES)
	{
		if (entry.group != SONGS && entry.group != SPIRITUAL_STONES_AND_MEDALLIONS) continue;
		if (entry.label == item_name) return entry_index;
	}
	if (item_name.contains("Bottle")) return tracker_entry_index("bottles");
	foreach (dungeon : logic::KEY_DUNGEONS)
	{
		if (is_dungeon_item(item_name, "Small Key (", dungeon.folder, dungeon.name)
			|| is_dungeon_item(item_name, "Key Ring (", dungeon.folder, dungeon.name))
		{
			return dungeon_tracker_entry_index("small_keys_", dungeon.folder);
		}
		if (is_dungeon_item(item_name, "Boss Key (", dungeon.folder, dungeon.name))
		{
			return dungeon_tracker_entry_index("boss_key_", dungeon.folder);
		}
	}
	foreach (dungeon : logic::MAP_DUNGEONS)
	{
		if (is_dungeon_item(item_name, "Map (", dungeon.folder, dungeon.name)) return dungeon_tracker_entry_index("map_", dungeon.folder);
		if (is_dungeon_item(item_name, "Compass (", dungeon.folder, dungeon.name)) return dungeon_tracker_entry_index("compass_", dungeon.folder);
	}
	return NO_TRACKER_ENTRY~;
}

<* Is `item_name`'s tracker entry `entry_index`? (Zig: trackerEntryForItem(name) == entry_index, null never equal.) *>
fn bool item_steps_up(String item_name, usz entry_index) @local
{
	if (try found = tracker_entry_for_item(item_name)) return found == entry_index;
	return false;
}

// ----------------------------------------------------------------------------------------------------- the checklist

const usz CHECKLIST_ARENA_PAGE_SIZE @local = 64 * 1024;

<* A tracker level is a byte (Zig: u8): counts from the spoiler log stop here. *>
const usz HIGHEST_LEVEL @local = 255;

<*
 One seed's checklist. Everything it holds (names, checks, areas) lives in its own arena, but the notes, which are kept
 with the allocator it was made with. Release it with `free()`.
*>
struct SeedChecklist
{
	<* the allocator the checklist was made with: the arena's pages and the notes *>
	Allocator allocator;
	<* owns every string and slice below but the notes (Zig: arena; on the heap so the checklist can be returned) *>
	DynamicArenaAllocator* arena;
	<* the seed's folder (checklist.toml is written there) *>
	String seed_folder;
	<* the seed number from spoiler.json ("" if it has none) *>
	String seed_number;
	<* sorted by area (hint order), then by name (numbers in names counted as numbers) *>
	Check[] checks;
	AreaGroup[] areas;
	<* the items spoiler.json lists at places the seed left as they are in the game (its settings didn't shuffle them,
	   such as Freestanding Rupees with that setting off): they aren't checks, but the tracker's counts (Pieces of
	   Heart, small keys) still count them, as the player finds them all the same *>
	String[] unlisted_item_names;
	<* per tracker entry: how far it is clicked up (0 = none) *>
	char[TRACKER_ENTRY_COUNT] tracker_levels;
	<* per tracker entry: the highest level (tiers' count, or the count for this seed) *>
	char[TRACKER_ENTRY_COUNT] tracker_max;
	<* per tracker entry: small keys that this seed gives as one key ring (a toggle) *>
	bool[TRACKER_ENTRY_COUNT] tracker_is_key_ring;
	<* the seed's settings that change the tracker (the Bronze Scale's tier, the Ladder's button) *>
	TrackerFeatures features;
	<* the player's notes (hints, barren areas, what the Rainbow Bridge needs...), in `allocator` *>
	DString notes;
	<* Track save: the tab follows the game's save (kept in checklist.toml). On for a new seed: the player turns it
	   off, and that choice is kept. *>
	bool track_save;
	<* Reachable only: the check list shows only the checks the items on the tracker reach, by the seed's logic (kept
	   in checklist.toml; off for a new seed). seedchecklist_reachable.c3 *>
	bool reachable_only;
	<* the seed's settings as spoiler.json's "settings" lists them (key names and values; lists left out) and its
	   random key ("<logic version>|<seed>|<settings string>", "" when spoiler.json lacks one of them): Reachable only
	   makes the seed's logic options from them. In the arena. *>
	toml::Entry[] seed_settings;
	String seed_key;
	<* an Archipelago slot seed (its folder has archipelago_items.tsv): this slot's items other players hold, and the
	   ones the room has sent that the tracker counted (kept in checklist.toml); seedchecklist_archipelago.c3 *>
	bool is_archipelago_seed;
	ArchipelagoIncomingItem[] archipelago_incoming;
	List{String} archipelago_received;
}

<* Zig: deinit. *>
fn void SeedChecklist.free(&self)
{
	self.notes.free();
	if (self.arena)
	{
		self.arena.free();
		alloc::free(self.allocator, self.arena);
	}
	*self = {};
}

<* Replaces the notes with `text` (copied). Zig: setNotes. *>
fn void SeedChecklist.set_notes(&self, String text)
{
	self.notes.clear();
	self.notes.append(text);
}

<*
 Reads `seed_folder`/spoiler.json. `location_areas` (from the scanned game) sorts the checks into areas; null sorts them
 by name only. Nothing is marked done yet: `apply_saved_progress` does that. Zig: loadFromSeedFolder.
*>
fn SeedChecklist? load_from_seed_folder(Allocator allocator, String seed_folder, LocationAreas* location_areas) => @pool()
{
	String spoiler_path = fs::join(tmem, seed_folder, SPOILER_FILE_NAME);
	char[]? spoiler_text = fs::read_all(tmem, spoiler_path);
	if (catch spoiler_text) return SPOILER_MISSING~;
	// why no fault: a seed without spoiler.txt only loses its prices (Reachable only then asks for no wallet) and
	// lists every location spoiler.json has, shuffled or not
	String spoiler_log_text;
	if (try spoiler_log_bytes = fs::read_all(tmem, fs::join(tmem, seed_folder, SPOILER_TEXT_FILE_NAME))) spoiler_log_text = (String)spoiler_log_bytes;
	SeedChecklist checklist = from_spoiler_text(allocator, (String)spoiler_text, seed_folder, location_areas, spoiler_log_text)!;
	checklist.load_archipelago_items();
	checklist.load_shop_shelf_flags();
	if (spoiler_log_text.len > 0) checklist.apply_spoiler_prices(spoiler_log_text);
	return checklist;
}

struct SortableCheck @local
{
	String location_name;
	String item_name;
	usz area_rank;
	String area_display_name;
}

<* Zig's sort order of the checks: by area rank, then area name, then location name (numbers as numbers). *>
fn int compare_sortable_checks(SortableCheck* x, SortableCheck* y) @local
{
	if (x.area_rank != y.area_rank) return x.area_rank < y.area_rank ? -1 : 1;
	// two area keys can share a rank only when both are unknown to the table: keep them apart by name
	int area_order = compare_bytes(x.area_display_name, y.area_display_name);
	if (area_order != 0) return area_order;
	return natural_order(x.location_name, y.location_name);
}

<* std.mem.order on bytes: -1, 0 or 1. *>
fn int compare_bytes(String left, String right) @local
{
	sz shorter = min(left.len, right.len);
	for (sz i = 0; i < shorter; i++)
	{
		if (left[i] != right[i]) return left[i] < right[i] ? -1 : 1;
	}
	if (left.len == right.len) return 0;
	return left.len < right.len ? -1 : 1;
}

<*
 The checklist of a spoiler.json's text (copied: the checklist owns all it holds, in its own arena of `allocator`).
 `spoiler_log_text` is the seed's spoiler.txt: only the locations its Locations list names are checks (see
 `shuffled_location_names`); "" (no spoiler.txt) makes every location of spoiler.json a check. Zig: fromSpoilerText.
*>
fn SeedChecklist? from_spoiler_text(Allocator allocator, String spoiler_text, String seed_folder, LocationAreas* location_areas,
	String spoiler_log_text = "") => @pool()
{
	SpoilerLocations spoiler = read_spoiler_locations(spoiler_text)!;
	HashMap{String, bool} shuffled_names;
	bool keeps_only_shuffled = shuffled_location_names(spoiler_log_text, spoiler.pairs.array_view(), &shuffled_names);

	SeedChecklist checklist = { .allocator = allocator, .track_save = true };
	checklist.arena = alloc::new(allocator, DynamicArenaAllocator);
	checklist.arena.init(allocator, CHECKLIST_ARENA_PAGE_SIZE);
	checklist.notes.init(allocator);
	Allocator arena = checklist.arena;
	checklist.archipelago_received.init(arena);
	checklist.seed_folder = seed_folder.copy(arena);
	checklist.seed_number = spoiler.seed_number.copy(arena);
	checklist.features = spoiler.features;
	checklist.seed_settings = alloc::new_array(arena, toml::Entry, spoiler.settings.len());
	foreach (usz index, entry : spoiler.settings)
	{
		toml::Value value = entry.value;
		if (value.kind == STRING) value.string = value.string.copy(arena);
		checklist.seed_settings[index] = { .key = entry.key.copy(arena), .value = value };
	}
	bool has_seed_key = spoiler.logic_version.len > 0 && spoiler.seed_number.len > 0 && spoiler.settings_string.len > 0;
	checklist.seed_key = has_seed_key
		? string::format(arena, "%s|%s|%s", spoiler.logic_version, spoiler.seed_number, spoiler.settings_string)
		: "";

	// each check with the area it goes under
	List{SortableCheck} sortable;
	sortable.init(tmem, spoiler.pairs.len());
	List{String} unlisted_item_names;
	unlisted_item_names.init(tmem);
	foreach (pair : spoiler.pairs)
	{
		if (keeps_only_shuffled)
		{
			bool? is_check = shuffled_names.get(pair.location_name);
			if (catch is_check)
			{
				unlisted_item_names.push(pair.item_name.copy(arena));
				continue;
			}
			// a shop shelf selling its normal goods
			if (!is_check) continue;
		}
		String area_key;
		if (location_areas)
		{
			if (try known = location_areas.get(pair.location_name)) area_key = known;
		}
		if (area_key.ptr == null) area_key = hints::area_of_location_name(pair.location_name);
		bool has_area = area_key.ptr != null;
		sortable.push({
			.location_name = pair.location_name.copy(arena),
			.item_name = pair.item_name.copy(arena),
			.area_rank = has_area ? hints::area_rank(area_key) : ~(usz)0,
			.area_display_name = has_area ? area_display_name(arena, area_key) : "Other checks",
		});
	}
	// Zig's std.mem.sort is stable; so is mergesort (checks that compare equal keep the spoiler log's order)
	SortableCheck[] sorted = sortable.array_view();
	sort::mergesort(sorted, &compare_sortable_checks, buffer_allocator: tmem);

	// the area groups: consecutive checks with the same display name (two area keys can have one name, such as Ganon's
	// Castle's two folders; their ranks are next to each other)
	Check[] checks = alloc::new_array(arena, Check, sorted.len);
	List{AreaGroup} areas;
	areas.init(tmem);
	foreach (usz i, item : sorted)
	{
		bool same_area = areas.len() > 0 && areas[areas.len() - 1].display_name == item.area_display_name;
		if (!same_area) areas.push({ .display_name = item.area_display_name, .check_start = i });
		areas.get_ref(areas.len() - 1).check_count++;
		checks[i] = { .location_name = item.location_name, .item_name = item.item_name, .area_index = (usz)areas.len() - 1 };
	}
	checklist.checks = checks;
	checklist.areas = alloc::new_array(arena, AreaGroup, (usz)areas.len());
	foreach (usz i, area : areas) checklist.areas[i] = area;
	checklist.unlisted_item_names = alloc::new_array(arena, String, (usz)unlisted_item_names.len());
	foreach (usz i, item_name : unlisted_item_names) checklist.unlisted_item_names[i] = item_name;
	checklist.count_tracker_maximums();
	checklist.find_checks_owned_at_start();
	return checklist;
}

<* The line before spoiler.txt's Locations list, its last part (generator.write_spoiler). *>
const String SPOILER_LOG_LOCATIONS_HEADING @local = "\nLocations:\n";

<*
 Which of spoiler.json's locations (`pairs`) are checks: the ones spoiler.txt's Locations list names, into `out`
 (in `tmem`). That list holds exactly the locations the generator shuffled (fill.Plan.shuffled), so it follows every
 setting that decides it (Freestanding Rupees, Potsanity, Tokensanity, Dampé's dig spots...) and the seed's own choices
 (shops picked, Barren Dungeons' Heart Containers, Open Mountain's Zelda's Letter). spoiler.json lists every location
 with an item, the ones left as in the game too.

 A row is "    <location> <item>", the location padded with spaces to 55 characters: the row's location is the
 longest of `pairs`' names that starts it and is followed by a space.

 A shop shelf whose row says "(normal shop goods)" (junk on it: the shelf sells what it always does) is set `false`:
 not a check, and not in the Checklist at all.

 Returns false when `spoiler_log_text` has no Locations list (no spoiler.txt): every location is then a check.
*>
const String SPOILER_LOG_TEST_PLACEMENTS_LABEL @local = "Test placements: ";

fn bool shuffled_location_names(String spoiler_log_text, SpoilerPair[] pairs, HashMap{String, bool}* out) @local
{
	out.tinit();
	sz? locations_at = spoiler_log_text.index_of(SPOILER_LOG_LOCATIONS_HEADING);
	if (catch locations_at) return false;
	HashMap{String, bool} spoiler_json_names;
	spoiler_json_names.tinit();
	foreach (pair : pairs) spoiler_json_names.set(pair.location_name, true);
	// a test seed's chosen placements: "Test placements: <location>=<item>; ..." at the top, not in the Locations list
	// (they aren't shuffled), yet each is a check the player finds (a shop shelf selling the item, say)
	foreach (raw_line : spoiler_log_text[:(usz)locations_at].tsplit("\n"))
	{
		String line = raw_line.trim_right("\r");
		if (!line.starts_with(SPOILER_LOG_TEST_PLACEMENTS_LABEL)) continue;
		foreach (placement : line[SPOILER_LOG_TEST_PLACEMENTS_LABEL.len..].tsplit("; "))
		{
			sz? equals_at = placement.index_of_char('=');
			if (catch equals_at) continue;
			String location_name = placement[:equals_at].trim();
			if (spoiler_json_names.has_key(location_name)) out.set(location_name, true);
		}
	}
	foreach (raw_line : spoiler_log_text[(usz)locations_at + SPOILER_LOG_LOCATIONS_HEADING.len..].tsplit("\n"))
	{
		String row = raw_line.trim_right("\r").trim_left(" ");
		String row_location;
		// each place a space ends a possible name, the longest name last
		foreach (usz end, character : row)
		{
			if (character != ' ' || end == 0) continue;
			if (spoiler_json_names.has_key(row[:end])) row_location = row[:end];
		}
		// a shelf holding junk keeps its normal goods: nothing to find there, so it is no check (`false`: left out
		// altogether, its junk isn't one of the items found elsewhere either)
		if (row_location.len > 0) out.set(row_location, !row.ends_with(SPOILER_LOG_NORMAL_SHOP_GOODS));
	}
	return true;
}

<* A shop shelf holding junk in spoiler.txt's Locations list (generator.write_spoiler): it keeps its normal goods. *>
const String SPOILER_LOG_NORMAL_SHOP_GOODS @local = "(normal shop goods)";

<*
 The highest level of each tracker entry for this seed: tiers count their names; small keys are the seed's key ring
 (a toggle) or its small keys, else the dungeon's own number. Zig: countTrackerMaximums.
*>
fn void SeedChecklist.count_tracker_maximums(&self)
{
	for (usz entry_index = 0; entry_index < TRACKER_ENTRY_COUNT; entry_index++)
	{
		TrackerEntry entry = self.features.entry(entry_index);
		self.tracker_max[entry_index] = 1;
		self.tracker_is_key_ring[entry_index] = false;
		switch (entry.kind)
		{
			case TIERS:
				self.tracker_max[entry_index] = (char)entry.tiers.len;
			case COUNT:
				self.tracker_max[entry_index] = entry.count;
				if (entry.id == "heart_pieces")
				{
					// the seed's own number of Pieces of Heart, when its spoiler log has any
					usz heart_piece_count = 0;
					foreach (check : self.checks)
					{
						if (item_steps_up(check.item_name, entry_index)) heart_piece_count++;
					}
					// the ones left where they are in the game are found all the same
					foreach (item_name : self.unlisted_item_names)
					{
						if (item_steps_up(item_name, entry_index)) heart_piece_count++;
					}
					// an Archipelago seed's pieces other players hold count too
					foreach (incoming : self.archipelago_incoming)
					{
						if (item_steps_up(incoming.item_name, entry_index)) heart_piece_count++;
					}
					if (heart_piece_count > 0) self.tracker_max[entry_index] = (char)min(heart_piece_count, HIGHEST_LEVEL);
					continue;
				}
				if (!entry.has_key_dungeon) continue;
				KeyDungeon dungeon = logic::KEY_DUNGEONS[entry.key_dungeon];
				usz small_key_count = 0;
				foreach (check : self.checks)
				{
					if (is_dungeon_item(check.item_name, "Key Ring (", dungeon.folder, dungeon.name)) self.tracker_is_key_ring[entry_index] = true;
					if (is_dungeon_item(check.item_name, "Small Key (", dungeon.folder, dungeon.name)) small_key_count++;
				}
				foreach (item_name : self.unlisted_item_names)
				{
					if (is_dungeon_item(item_name, "Key Ring (", dungeon.folder, dungeon.name)) self.tracker_is_key_ring[entry_index] = true;
					if (is_dungeon_item(item_name, "Small Key (", dungeon.folder, dungeon.name)) small_key_count++;
				}
				foreach (incoming : self.archipelago_incoming)
				{
					if (is_dungeon_item(incoming.item_name, "Key Ring (", dungeon.folder, dungeon.name)) self.tracker_is_key_ring[entry_index] = true;
					if (is_dungeon_item(incoming.item_name, "Small Key (", dungeon.folder, dungeon.name)) small_key_count++;
				}
				if (self.tracker_is_key_ring[entry_index])
				{
					self.tracker_max[entry_index] = 1;
				}
				else if (small_key_count > 0)
				{
					self.tracker_max[entry_index] = (char)min(small_key_count, HIGHEST_LEVEL);
				}
		}
	}
}

// ------------------------------------------------------------------------------------------------------- changes

<* Marks check `check_index` done, or not done again. Zig: toggleCheck. *>
fn void SeedChecklist.toggle_check(&self, usz check_index)
{
	Check* check = &self.checks[check_index];
	check.done = !check.done;
	// a check unmarked (by hand or by a rewind) is no longer the save's; Track save sets it again when it marks one
	check.marked_by_save = false;
	AreaGroup* area = &self.areas[check.area_index];
	if (check.done)
	{
		area.done_count++;
	}
	else
	{
		area.done_count--;
	}
}

<*
 A check double-clicked in the tab: marks it done (or not done again) and steps the tracker entry of its item up (or
 down) by one, without wrapping. Returns that tracker entry, or NO_TRACKER_ENTRY when the item has none.
 Zig: toggleCheckAndTrackItem.
*>
fn usz? SeedChecklist.toggle_check_and_track_item(&self, usz check_index)
{
	self.toggle_check(check_index);
	Check check = self.checks[check_index];
	usz entry_index = tracker_entry_for_item(check.item_name)!;
	char* level = &self.tracker_levels[entry_index];
	if (check.done)
	{
		if (*level < self.tracker_max[entry_index]) (*level)++;
	}
	else
	{
		if (*level > 0) (*level)--;
	}
	return entry_index;
}

<* A left click on tracker entry `entry_index`: the next tier or one more, and back to none after the last. *>
fn void SeedChecklist.step_tracker(&self, usz entry_index)
{
	char* level = &self.tracker_levels[entry_index];
	*level = *level >= self.tracker_max[entry_index] ? 0 : *level + 1;
}

<*
 A right click on tracker entry `entry_index`: the tier before or one less; none stays none (a right click never
 jumps to the last tier, so a stray click can't mark an item found). Zig: stepTrackerBack.
*>
fn void SeedChecklist.step_tracker_back(&self, usz entry_index)
{
	char* level = &self.tracker_levels[entry_index];
	if (*level > 0) (*level)--;
}

<* What following one save did to the checklist (SeedChecklist.follow_game_save). *>
struct SaveFollowed
{
	<* the save went back to an earlier point of the run (a Hardcore death put it back, a new game was started) *>
	bool went_back;
	<* checks Track save had marked that the save no longer shows: unmarked again *>
	usz unmarked;
	<* checks newly marked done *>
	usz newly_done;
}

<* True when `save` shows check `check` done (as apply_game_save decides it). *>
fn bool SeedChecklist.save_shows(&self, GameSave* save, Check check, CheckObjectKeys* check_object_keys) @local
{
	ulong[] object_keys;
	if (check_object_keys)
	{
		if (try known = check_object_keys.get(check.location_name)) object_keys = known;
	}
	// why the check itself: the save has no flag for some of these (Skip Child Zelda never sets Malon's "talked to at the
	// castle" flag, which is what shows her egg given), though a new game owns their items from the start
	if (check.owned_at_start) return true;
	// a shuffled shop shelf: hidden in the game once its item's IsGet flag is set, so the flag shows it bought
	if (check.bought_flag.len > 0 && save.flag(check.bought_flag)) return true;
	return save_shows_check_done(save, check.location_name, object_keys) || self.save_owns_pot_item_there_is_one_of(save, check);
}

<*
 Track save with one save whose contents changed (gamesave WrittenSave.contents_changed): first steps back when the
 save went back to an earlier point of the run (rewind_to_game_save), then marks what it shows (apply_game_save).
*>
fn SaveFollowed SeedChecklist.follow_game_save(&self, GameSave* save, CheckObjectKeys* check_object_keys)
{
	SaveFollowed followed;
	if (self.save_went_back(save, check_object_keys))
	{
		followed.went_back = true;
		followed.unmarked = self.rewind_to_game_save(save, check_object_keys);
	}
	followed.newly_done = self.apply_game_save(save, check_object_keys);
	return followed;
}

<*
 Did `save` go back to an earlier point of the run? Yes when it no longer shows a check Track save marked from an
 earlier save, other than a pot: what the save keeps for a chest, a ground item, a Gold Skulltula or a gift never goes
 away in a run, so the save is a Hardcore death's start snapshot or a new game. A pot's own key can (a pot that comes
 back, gamedata change_pot_key_resets), so a pot alone never counts.
*>
fn bool SeedChecklist.save_went_back(&self, GameSave* save, CheckObjectKeys* check_object_keys) @local
{
	foreach (check : self.checks)
	{
		if (!check.marked_by_save || is_pot_location_name(check.location_name)) continue;
		// nor a shop shelf: its item's IsGet flag can go again in a run (a trade item handed on)
		if (check.bought_flag.len > 0) continue;
		if (!self.save_shows(save, check, check_object_keys)) return true;
	}
	return false;
}

<*
 The save went back (save_went_back): the checks Track save marked that `save` doesn't show are unmarked, and the
 tracker starts over from what the save owns (apply_game_save, run next, raises it again, with the checks still
 marked counted again where the save can't count them). What was marked by hand stays marked; the tracker's own
 clicks are part of the tracker and start over with it. Returns how many checks were unmarked.
*>
fn usz SeedChecklist.rewind_to_game_save(&self, GameSave* save, CheckObjectKeys* check_object_keys)
{
	usz unmarked = 0;
	foreach (usz check_index, check : self.checks)
	{
		if (!check.marked_by_save || self.save_shows(save, check, check_object_keys)) continue;
		self.toggle_check(check_index);
		unmarked++;
	}
	// an Archipelago seed's tracker also counts what the room sent (archipelago_received): left as it is, the room
	// sends a new game its items again
	if (self.is_archipelago_seed) return unmarked;
	self.tracker_levels = {};
	foreach (check : self.checks)
	{
		if (check.marked_by_save) self.step_tracker_for_check_marked_by_save(check.item_name);
	}
	return unmarked;
}

<*
 Track save: marks what the game's save says the player has done and owns. A check is marked done when the save shows
 it (`save_shows_check_done`: a ground item taken, a Gold Skulltula killed, a chest opened, an NPC's gift or a
 minigame's prize given); `check_object_keys` (check name -> the actor hashes of its placed object, from the scanned
 game; may be null) is needed for the ground items, Skulltulas and chests. A newly marked check steps up its item
 where the save can't count it (bottles) or can't overshoot (an item of one tier). Tracker entries go up to what the
 save's flags say. Nothing is unmarked or lowered here (only follow_game_save's rewind does, for a save that went
 back to an earlier point of the run): a check or item the save doesn't know (a shop item, some
 minigames) keeps what the player marked by hand. Returns how many checks were newly marked. Zig: applyGameSave.
*>
fn usz SeedChecklist.apply_game_save(&self, GameSave* save, CheckObjectKeys* check_object_keys)
{
	usz newly_done = 0;
	foreach (usz check_index, check : self.checks)
	{
		if (check.done || !self.save_shows(save, check, check_object_keys)) continue;
		self.toggle_check(check_index);
		self.checks[check_index].marked_by_save = true;
		newly_done++;
		self.step_tracker_for_check_marked_by_save(check.item_name);
	}
	for (usz entry_index = 0; entry_index < TRACKER_ENTRY_COUNT; entry_index++)
	{
		if (!self.features.shows(entry_index)) continue;
		TrackerEntry entry = self.features.entry(entry_index);
		char save_level = save_level_of(entry, save, self.tracker_is_key_ring[entry_index]);
		self.tracker_levels[entry_index] = max(self.tracker_levels[entry_index], min(save_level, self.tracker_max[entry_index]));
	}
	return newly_done;
}

<*
 Potsanity: is pot check `check` done because the save owns its item, there being one of it in the seed? Why: a pot
 holding such an item comes back on entering its area again (generator gamedata change_pot_key_resets), so its own
 save key, cleared then, may never show it in a save (any other pot's item lies in its place, saved for good under the
 pot's key, which save_shows_check_done reads). Only an item of one tier with an IsGet flag (the generator's rule for
 the pots that wait for their item is stricter: patches pot_owned_once_flag). Zig: saveOwnsPotItemThereIsOneOf.
*>
fn bool SeedChecklist.save_owns_pot_item_there_is_one_of(&self, GameSave* save, Check check)
{
	if (!is_pot_location_name(check.location_name)) return false;
	usz? entry_index = tracker_entry_for_item(check.item_name);
	if (catch entry_index) return false;
	TrackerEntry entry = self.features.entry(entry_index);
	bool is_single_tier = entry.kind == TIERS && entry.tiers.len == 1;
	if (!is_single_tier || entry.save_count_flag.ptr != null) return false;
	usz copies_in_seed = 0;
	foreach (other_check : self.checks)
	{
		if (other_check.item_name == check.item_name) copies_in_seed++;
	}
	if (copies_in_seed != 1) return false;
	return save_level_of(entry, save, false) >= 1;
}

<*
 A check Track save just marked done: its item's tracker entry one up, when that can't count wrong. Why only these: an
 entry of one tier can't go past owned, and the bottles have no count in the save. An entry with tiers the save does
 know (Hookshot, then Longshot) is left to the save's flags, so an item the save already shows isn't counted a second
 time. Zig: stepTrackerForCheckMarkedBySave.
*>
fn void SeedChecklist.step_tracker_for_check_marked_by_save(&self, String item_name)
{
	usz? entry_index = tracker_entry_for_item(item_name);
	if (catch entry_index) return;
	TrackerEntry entry = self.features.entry(entry_index);
	bool counted_by_checks;
	switch (entry.kind)
	{
		case TIERS: counted_by_checks = entry.tiers.len == 1;
		case COUNT: counted_by_checks = entry.save_count_flag.ptr == null && !entry.has_key_dungeon;
	}
	if (!counted_by_checks) return;
	char* level = &self.tracker_levels[entry_index];
	if (*level < self.tracker_max[entry_index]) (*level)++;
}

<* Hides area `area_index`'s checks in the tab, or shows them again. *>
fn void SeedChecklist.toggle_area_collapsed(&self, usz area_index)
{
	self.areas[area_index].collapsed = !self.areas[area_index].collapsed;
}

<* Collapse All (true) and Expand All (false). *>
fn void SeedChecklist.set_all_areas_collapsed(&self, bool collapsed)
{
	foreach (&area : self.areas) area.collapsed = collapsed;
}

fn usz SeedChecklist.done_count(&self)
{
	usz count = 0;
	foreach (area : self.areas) count += area.done_count;
	return count;
}

<* What tracker entry `entry_index`'s button says now ("Longshot", "Keys 2/5", "Bottles 0/4"). In `allocator`. *>
fn String SeedChecklist.tracker_text(&self, Allocator allocator, usz entry_index)
{
	return tracker_text_for(allocator, entry_index, self.tracker_levels[entry_index], self.tracker_max[entry_index],
		self.tracker_is_key_ring[entry_index], self.features);
}

// ------------------------------------------------------------------------------------------------ checklist.toml

<*
 checklist.toml's text: the checks marked done, the collapsed areas, the notes and every tracker entry's level.
 In `allocator` (free it). Zig: progressText.
*>
fn DString SeedChecklist.progress_text(&self, Allocator allocator)
{
	DString text;
	text.init(allocator);
	text.append("# The Checklist tab of Goggles of Truth: what you have marked in this seed.\n");
	text.append("# The window writes this file on every change; delete it to start the checklist over.\n\n");
	text.append("seed = ");
	append_quoted(&text, self.seed_number);
	text.append("\n\n[checks]\n# the checks marked done (double-click a check in the tab)\ndone = [\n");
	foreach (check : self.checks)
	{
		if (!check.done) continue;
		text.append("    ");
		append_quoted(&text, check.location_name);
		text.append(",\n");
	}
	text.append("]\n");
	// written only once a shop shelf is seen, so a file without it stays as it was
	bool any_seen = false;
	foreach (check : self.checks) any_seen = any_seen || check.seen;
	if (any_seen)
	{
		text.append("# the shop shelves seen (walked into their shop in the game): they show their item and price\nseen = [\n");
		foreach (check : self.checks)
		{
			if (!check.seen) continue;
			text.append("    ");
			append_quoted(&text, check.location_name);
			text.append(",\n");
		}
		text.append("]\n");
	}
	text.append("\n[areas]\n# the areas collapsed in the tab (double-click an area's heading)\ncollapsed = [\n");
	foreach (area : self.areas)
	{
		if (!area.collapsed) continue;
		text.append("    ");
		append_quoted(&text, area.display_name);
		text.append(",\n");
	}
	text.append("]\n\n[save]\n# Track save: follow the game's save (the toggle on the tab)\ntrack = ");
	text.append(self.track_save ? "true" : "false");
	// written only while it is on, so a file without it stays as it was
	if (self.reachable_only) text.append("\n# Reachable only: show only the checks the tracker's items reach (the toggle on the tab)\nreachable_only = true");
	// written only once Track save has marked something, so a file without it stays as it was
	bool any_marked_by_save = false;
	foreach (check : self.checks) any_marked_by_save = any_marked_by_save || check.marked_by_save;
	if (any_marked_by_save)
	{
		text.append("\n# the checks Track save marked (unmarked again if the save goes back to an earlier point of the run)\nmarked = [\n");
		foreach (check : self.checks)
		{
			if (!check.marked_by_save) continue;
			text.append("    ");
			append_quoted(&text, check.location_name);
			text.append(",\n");
		}
		text.append("]");
	}
	text.append("\n\n[notes]\n# the Notes box, one string per line\nlines = [\n");
	// Zig: splitScalar on '\n', stopping before an empty last piece (a note ending in a new line, or no note)
	String notes = self.notes.str_view();
	usz line_start = 0;
	while (true)
	{
		sz? newline_at = notes[line_start..].index_of_char('\n');
		bool is_last_piece = !@ok(newline_at);
		usz line_end = is_last_piece ? notes.len : line_start + (usz)newline_at!!;
		String line = notes[line_start:line_end - line_start];
		if (is_last_piece && line.len == 0) break;
		text.append("    ");
		append_quoted(&text, trim_end_carriage_returns(line));
		text.append(",\n");
		if (is_last_piece) break;
		line_start = line_end + 1;
	}
	text.append("]\n\n[tracker]\n# how far each tracker button is clicked up (0 = not found yet)\n");
	foreach (usz entry_index, entry : TRACKER_ENTRIES)
	{
		// a button the seed doesn't have isn't written: without the 0.9 settings the file is 0.8.9's
		if (!self.features.shows(entry_index)) continue;
		text.appendf("%s = %d\n", entry.id, (int)self.tracker_levels[entry_index]);
	}
	// only an Archipelago seed has the section: every other seed's file stays as it was
	if (self.is_archipelago_seed)
	{
		text.append("\n[archipelago]\n# the items other players sent you that the tracker counted (the room's record of each)\nreceived = [\n");
		foreach (record_key : self.archipelago_received)
		{
			text.append("    ");
			append_quoted(&text, record_key);
			text.append(",\n");
		}
		text.append("]\n");
	}
	return text;
}

<* Zig: std.mem.trimEnd(u8, line, "\r"). *>
fn String trim_end_carriage_returns(String line) @local
{
	sz end = line.len;
	while (end > 0 && line[end - 1] == '\r') end--;
	return line[:end];
}

<*
 Marks what checklist.toml's `text` says (checks and tracker entries this seed doesn't have are left out). SYNTAX when
 it isn't TOML; nothing is changed then. `scratch` holds the parsed document (an arena or `tmem`).
 Zig: applySavedProgress.
*>
fn void? SeedChecklist.apply_saved_progress(&self, Allocator scratch, String text)
{
	Document document = toml::parse(scratch, text)!;
	if (try checks_table = document.table("checks"))
	{
		if (try done_value = checks_table.get("done"))
		{
			if (done_value.kind == ARRAY)
			{
				HashSet{String} done_names;
				done_names.init(scratch);
				foreach (name_value : done_value.array) if (name_value.kind == STRING) done_names.add(name_value.string);
				foreach (usz check_index, check : self.checks)
				{
					if (!check.done && done_names.contains(check.location_name)) self.toggle_check(check_index);
				}
			}
		}
		// a shelf seen stays seen (as a check marked done stays done): the file only adds to it
		if (try seen_value = checks_table.get("seen"))
		{
			if (seen_value.kind == ARRAY)
			{
				HashSet{String} seen_names;
				seen_names.init(scratch);
				foreach (name_value : seen_value.array) if (name_value.kind == STRING) seen_names.add(name_value.string);
				foreach (&check : self.checks)
				{
					if (seen_names.contains(check.location_name)) check.seen = true;
				}
			}
		}
	}
	if (try areas_table = document.table("areas"))
	{
		if (try collapsed_value = areas_table.get("collapsed"))
		{
			if (collapsed_value.kind == ARRAY)
			{
				foreach (&area : self.areas)
				{
					area.collapsed = false;
					foreach (name_value : collapsed_value.array)
					{
						if (name_value.kind == STRING && name_value.string == area.display_name) area.collapsed = true;
					}
				}
			}
		}
	}
	if (try save_table = document.table("save"))
	{
		if (try track_value = save_table.get("track"))
		{
			if (track_value.kind == BOOL) self.track_save = track_value.boolean;
		}
		self.reachable_only = false;
		if (try reachable_value = save_table.get("reachable_only"))
		{
			if (reachable_value.kind == BOOL) self.reachable_only = reachable_value.boolean;
		}
		// after [checks]: only a check marked done can be the save's
		if (try marked_value = save_table.get("marked"))
		{
			if (marked_value.kind == ARRAY)
			{
				HashSet{String} marked_names;
				marked_names.init(scratch);
				foreach (name_value : marked_value.array) if (name_value.kind == STRING) marked_names.add(name_value.string);
				foreach (&check : self.checks)
				{
					check.marked_by_save = check.done && marked_names.contains(check.location_name);
				}
			}
		}
	}
	if (try notes_table = document.table("notes"))
	{
		if (try lines_value = notes_table.get("lines"))
		{
			if (lines_value.kind == ARRAY)
			{
				DString joined;
				joined.init(scratch);
				foreach (usz line_index, line_value : lines_value.array)
				{
					if (line_value.kind != STRING) continue;
					// why the array's index and not the strings': as Zig, a line after a non-string item gets its '\n'
					if (line_index > 0) joined.append_char('\n');
					joined.append(line_value.string);
				}
				self.set_notes(joined.str_view());
			}
		}
	}
	if (try archipelago_table = document.table("archipelago"))
	{
		if (try received_value = archipelago_table.get("received"))
		{
			// the file's list exactly (not added to): the tracker levels beside it already count those records
			if (received_value.kind == ARRAY)
			{
				self.archipelago_received.clear();
				foreach (key_value : received_value.array)
				{
					if (key_value.kind == STRING) self.archipelago_received.push(key_value.string.copy(self.arena));
				}
			}
		}
	}
	if (try tracker_table = document.table("tracker"))
	{
		foreach (entry : tracker_table.entries)
		{
			usz? entry_index = tracker_entry_index(entry.key);
			if (catch entry_index) continue;
			if (!self.features.shows(entry_index)) continue;
			if (entry.value.kind != INT) continue;
			long level = entry.value.integer;
			long highest = (long)self.tracker_max[entry_index];
			self.tracker_levels[entry_index] = (char)(level < 0 ? 0 : (level > highest ? highest : level));
		}
	}
}

<* Reads `seed_folder`/checklist.toml if there is one. False when it exists but couldn't be read. Zig: loadProgress. *>
fn bool SeedChecklist.load_progress(&self) => @pool()
{
	String path = fs::join(tmem, self.seed_folder, PROGRESS_FILE_NAME);
	if (!fs::is_file(path)) return true;
	char[]? text = fs::read_all(tmem, path);
	if (catch text) return false;
	if (catch self.apply_saved_progress(tmem, (String)text)) return false;
	return true;
}

<* Writes `seed_folder`/checklist.toml as `writer`. The file system's fault when it couldn't be written. *>
fn void? SeedChecklist.save_progress(&self, ProgressWriter writer) => @pool()
{
	DString text = self.progress_text(tmem);
	String path = fs::join(tmem, self.seed_folder, PROGRESS_FILE_NAME);
	fs::write_atomic_through(path, text.str_view(), writer.temporary_suffix())!;
}

<*
 Who writes checklist.toml: the window's Checklist tab or the in-game overlay, often at the same moment (both follow
 the same game save). Each writes through its own temporary file, so neither can move the other's half-written file
 into place (a half file read back started the checklist over).
*>
enum ProgressWriter : char
{
	WINDOW,
	OVERLAY,
}

fn String ProgressWriter.temporary_suffix(self)
{
	switch (self)
	{
		case WINDOW: return ".window.tmp";
		case OVERLAY: return ".overlay.tmp";
	}
}

<*
 Does the save show check `location_name` done? Its placed object (`object_keys`, actor hashes) is gone for good (a
 ground item taken, a Gold Skulltula killed), or is a chest whose opened flag is set, or the check is a gift whose done
 flag is set (EventLocation.done_flags: an NPC's gift, a minigame's prize, a Business Scrub's sale).
 Zig: saveShowsCheckDone.
*>
fn bool save_shows_check_done(GameSave* save, String location_name, ulong[] object_keys)
{
	foreach (key : object_keys)
	{
		if (save.object_removed(key)) return true;
		char[CHEST_OPENED_FLAG_BUFFER_LEN] flag_name_buffer;
		if (save.flag(chest_opened_flag_name(&flag_name_buffer, key))) return true;
		// Tree Shuffle: a tree's own flag, set once its item is taken (the tree's placement saves nothing)
		char[tree_spots::TREE_TAKEN_FLAG_BUFFER_LEN] tree_flag_buffer;
		if (save.flag(tree_spots::tree_taken_flag_name(&tree_flag_buffer, key))) return true;
		// Cowsanity: a cow's own flag, set once it has given its item (the cow saves nothing of its own)
		char[cow_spots::COW_GIFT_FLAG_BUFFER_LEN] cow_flag_buffer;
		if (save.flag(cow_spots::cow_gift_flag_name(&cow_flag_buffer, key))) return true;
	}
	foreach (flag_name : event_done_flags(location_name))
	{
		if (save.flag(flag_name)) return true;
	}
	return false;
}

<*
 Is `location_name` a pot's check (Potsanity)? The game scan names them "<area> Pot <n>", "<area> Child Pot <n>" and
 "<area> Adult Pot <n>" (game/world pot_label), or without the number when the area has one. Zig: isPotLocationName
 (its word iterator skips runs of spaces, and `rest` starts at the next word).
*>
fn bool is_pot_location_name(String location_name)
{
	sz position = 0;
	while (true)
	{
		while (position < location_name.len && location_name[position] == ' ') position++;
		if (position >= location_name.len) return false;
		sz word_start = position;
		while (position < location_name.len && location_name[position] != ' ') position++;
		if (location_name[word_start:position - word_start] != "Pot") continue;
		sz rest_start = position;
		while (rest_start < location_name.len && location_name[rest_start] == ' ') rest_start++;
		String rest = location_name[rest_start..];
		bool number_follows = rest.len > 0 && ascii::is_digit(rest[0]) && !rest.contains(" ");
		if (rest.len == 0 || number_follows) return true;
	}
}

<* The prefix plus the longest ulong in decimal (20 digits) fits. *>
const String CHEST_OPENED_FLAG_PREFIX @local = "IsTreasureBoxOpen.";
const usz CHEST_OPENED_FLAG_BUFFER_LEN = CHEST_OPENED_FLAG_PREFIX.len + 20;

<*
 The Bool flag the game sets when the chest with actor hash `actor_hash` is opened: "IsTreasureBoxOpen." and the hash
 in decimal (found by the hashes of the game's flag table: all 178 chests of the game have one, and a Longshot save
 had exactly the opened chests' flags set). Written into `buffer`. Zig: chestOpenedFlagName.
*>
fn String chest_opened_flag_name(char[CHEST_OPENED_FLAG_BUFFER_LEN]* buffer, ulong actor_hash)
{
	// why !!: the buffer holds the prefix and 20 digits, and no ulong has more than 20 decimal digits
	return (String)io::bprintf(buffer, "%s%d", CHEST_OPENED_FLAG_PREFIX, actor_hash)!!;
}

<*
 The flags that show gift check `location_name` done (event_locations), or none. A Dampe's dig spot check (Shuffle
 Dampe's Dig Spots) is done once its dug flag is set. Zig: eventDoneFlags.
*>
fn String[] event_done_flags(String location_name) @local
{
	foreach (&event_location : event_locations::event_locations)
	{
		if (event_location.name == location_name) return event_location.done_flags;
	}
	DampeDigSpot* spot = event_locations::dampe_dig_spot_named(location_name);
	if (spot) return (&spot.dug_flag)[:1];
	return {};
}

<*
 The level the save's flags give tracker entry `entry`: its Int count, or the highest tier whose flag is set (small
 keys given as a key ring: the ring's flag). Zig: saveLevelOf.
*>
fn char save_level_of(TrackerEntry entry, GameSave* save, bool is_key_ring) @local
{
	if (entry.save_count_flag.ptr != null && !is_key_ring)
	{
		uint count = save.number(entry.save_count_flag) ?? 0;
		return (char)min(count, (uint)HIGHEST_LEVEL);
	}
	char level = 0;
	foreach (usz tier_index, alternatives : entry.save_tier_flags)
	{
		usz name_start = 0;
		while (true)
		{
			sz? bar_at = alternatives[name_start..].index_of_char('|');
			usz name_end = @ok(bar_at) ? name_start + (usz)bar_at!! : alternatives.len;
			if (save.flag(alternatives[name_start:name_end - name_start])) level = (char)(tier_index + 1);
			if (name_end >= alternatives.len) break;
			name_start = name_end + 1;
		}
	}
	return level;
}

<* A tracker icon: the game icon's name (game/itemicons) and whether its gray "not found yet" copy is meant. *>
struct TrackerIcon
{
	String name;
	bool gray;
}

<*
 The icon tracker entry `entry_index` shows at `level` in a seed with `features`: none yet is its empty icon (or its
 first tier's) in gray, a tier is that tier's icon, a count its one icon. NO_TRACKER_ICON when the entry has no icon
 of the game. Zig: trackerIconFor (no `features`).
*>
fn TrackerIcon? tracker_icon_for(usz entry_index, char level, TrackerFeatures features = {})
{
	TrackerEntry entry = features.entry(entry_index);
	if (level == 0)
	{
		if (entry.empty_icon.ptr != null) return { .name = entry.empty_icon, .gray = true };
		return { .name = tracker_icon_name(entry, 1)!, .gray = true };
	}
	usz tier;
	switch (entry.kind)
	{
		case TIERS:
			tier = min((usz)level, (usz)entry.tiers.len);
		case COUNT:
			// a count with several icons shows them in turn: the first at 1, the second at 2... and again from the first
			tier = entry.icons.len > 1 ? ((usz)level - 1) % (usz)entry.icons.len + 1 : 1;
	}
	return { .name = tracker_icon_name(entry, tier)!, .gray = false };
}

<*
 The game icon of tier `tier` (1 = the first) of `entry`: its own icon list, else the actor its save flag names
 (IsGet.<actor>, the first of alternatives; PouchData.<actor>.StockNum for a count). Zig: trackerIconName.
*>
fn String? tracker_icon_name(TrackerEntry entry, usz tier) @local
{
	if (tier == 0) return NO_TRACKER_ICON~;
	if (entry.icons.len > 0) return entry.icons[min(tier, (usz)entry.icons.len) - 1];
	String is_get_prefix = "IsGet.";
	if (tier <= entry.save_tier_flags.len)
	{
		String alternatives = entry.save_tier_flags[tier - 1];
		sz? bar_at = alternatives.index_of_char('|');
		String first = alternatives[:@ok(bar_at) ? (usz)bar_at!! : alternatives.len];
		if (first.starts_with(is_get_prefix)) return first[is_get_prefix.len..];
	}
	if (entry.save_count_flag.ptr != null)
	{
		String count_flag = entry.save_count_flag;
		String pouch_prefix = "PouchData.";
		String stock_suffix = ".StockNum";
		if (count_flag.starts_with(pouch_prefix) && count_flag.ends_with(stock_suffix))
		{
			return count_flag[pouch_prefix.len : count_flag.len - stock_suffix.len - pouch_prefix.len];
		}
	}
	return NO_TRACKER_ICON~;
}

<*
 The count a tracker icon shows in its corner (tokens, bottles, small keys), or NO_CORNER_COUNT for an entry of tiers
 or a key ring. Zig: trackerCornerCount.
*>
fn char? tracker_corner_count(usz entry_index, char level, bool is_key_ring)
{
	if (TRACKER_ENTRIES[entry_index].kind == TIERS || is_key_ring) return NO_CORNER_COUNT~;
	return level;
}

<* What a tracker button says at `level` of `max` in a seed with `features`, in `allocator`. Zig: trackerTextFor. *>
fn String tracker_text_for(Allocator allocator, usz entry_index, char level, char max, bool is_key_ring, TrackerFeatures features = {})
{
	TrackerEntry entry = features.entry(entry_index);
	switch (entry.kind)
	{
		case TIERS:
			if (level == 0) return entry.label.copy(allocator);
			return string::format(allocator, "\u2713 %s", entry.tiers[min((usz)level, (usz)entry.tiers.len) - 1]);
		case COUNT:
			if (is_key_ring) return (level == 0 ? "Key Ring" : "\u2713 Key Ring").copy(allocator);
			return string::format(allocator, "%s %d/%d", entry.label, (int)level, (int)max);
	}
}

<* A hint area's name for a heading: hints::area_name with a capital first letter ("the Lost Woods" -> "The Lost
   Woods"). In `allocator`. Zig: areaDisplayName. *>
fn String area_display_name(Allocator allocator, String area_key) @local
{
	String copy = hints::area_name(area_key).copy(allocator);
	if (copy.len > 0) copy[0] = ascii::to_upper(copy[0]);
	return copy;
}

<* Orders names with their numbers counted as numbers ("Chest 2" before "Chest 10"): -1, 0 or 1. Zig: naturalOrder. *>
fn int natural_order(String left, String right)
{
	sz i = 0;
	sz j = 0;
	while (i < left.len && j < right.len)
	{
		if (ascii::is_digit(left[i]) && ascii::is_digit(right[j]))
		{
			sz left_start = i;
			sz right_start = j;
			while (i < left.len && ascii::is_digit(left[i])) i++;
			while (j < right.len && ascii::is_digit(right[j])) j++;
			String left_digits = trim_leading_zeros(left[left_start:i - left_start]);
			String right_digits = trim_leading_zeros(right[right_start:j - right_start]);
			// more digits (without leading zeros) is the bigger number; the same count compares digit by digit
			if (left_digits.len != right_digits.len) return left_digits.len < right_digits.len ? -1 : 1;
			int digit_order = compare_bytes(left_digits, right_digits);
			if (digit_order != 0) return digit_order;
			continue;
		}
		if (left[i] != right[j]) return left[i] < right[j] ? -1 : 1;
		i++;
		j++;
	}
	sz left_rest = left.len - i;
	sz right_rest = right.len - j;
	if (left_rest == right_rest) return 0;
	return left_rest < right_rest ? -1 : 1;
}

fn String trim_leading_zeros(String digits) @local
{
	sz start = 0;
	while (start < digits.len && digits[start] == '0') start++;
	return digits[start..];
}

<* `value` as a TOML basic string. Zig: appendQuoted. *>
fn void append_quoted(DString* text, String value) @local
{
	text.append_char('"');
	foreach (c : value)
	{
		switch (c)
		{
			case '"': text.append("\\\"");
			case '\\': text.append("\\\\");
			case '\n': text.append("\\n");
			case '\t': text.append("\\t");
			default: text.append_char(c);
		}
	}
	text.append_char('"');
}

// ------------------------------------------------------------------------------------------- reading spoiler.json
//
// Zig read spoiler.json with `std.json.parseFromSliceLeaky(std.json.Value, ...)` (Zig 0.17.1) and then took the root
// object's "seed" and "locations". This reader accepts exactly the texts that call accepted and reads the same two
// fields: the strict RFC 8259 scanner rules (UTF-8 checked inside strings, surrogate pairs in \u escapes, the number
// grammar, nothing but white space after the document), and a key given twice in any one object is an error (the
// default `duplicate_field_behavior`). Objects keep their order (Zig's ObjectMap is an array hash map), so the checks
// come in the spoiler log's order before sorting. Open arrays and objects are kept on a list, not by recursion, as
// Zig's parser does. The scanner pieces follow core/mod_manager/manifest_json.c3's reader of the same Zig rules.

struct SpoilerPair @local
{
	String location_name;
	String item_name;
}

<* What the checklist takes from spoiler.json; strings in `tmem`. *>
struct SpoilerLocations @local
{
	String seed_number;
	<* the "locations" object's fields whose value is a string, in the file's order *>
	List{SpoilerPair} pairs;
	<* the "settings" object's settings that change the tracker (true there; anything else or missing is off) *>
	TrackerFeatures features;
	<* the "settings" object's settings whose value is a string, true/false or a whole number (lists are left out), by
	   key name: the seed's logic options are made from them (seedchecklist_reachable.c3) *>
	List{toml::Entry} settings;
	<* "placement_version" and "settings_string" ("" when missing): with the seed number, the seed's random key *>
	String logic_version;
	String settings_string;
}

enum JsonValueKind : char @local
{
	OBJECT,
	ARRAY,
	STRING,
	OTHER,
}

struct OpenJsonContainer @local
{
	bool is_object;
	<* the root object (its "seed" and "locations" are read) *>
	bool is_root_object;
	<* the root object's "locations" object (its string fields are the checks) *>
	bool is_locations_object;
	<* the root object's "settings" object (the seed's settings by key name: see TrackerFeatures) *>
	bool is_settings_object;
	<* objects: the keys seen so far (a repeat is an error), and the key whose value is being read *>
	HashSet{String} keys;
	String current_key;
	<* the key this container was opened under in its parent object (null String: in an array, or the root) *>
	String key_in_parent;
}

struct SpoilerJsonReader @local
{
	String text;
	sz position;
}

<* Reads spoiler.json's text as Zig did: SPOILER_UNREADABLE for anything Zig refused or without a "locations" object.
   Call inside `@pool()`: the result is in `tmem`. *>
fn SpoilerLocations? read_spoiler_locations(String text) @local
{
	SpoilerJsonReader reader = { .text = text };
	SpoilerLocations found = { .seed_number = "", .logic_version = "", .settings_string = "" };
	found.pairs.init(tmem);
	found.settings.init(tmem);
	bool root_is_object = false;
	bool has_locations_object = false;

	List{OpenJsonContainer} open_containers;
	open_containers.init(tmem);
	while (true)
	{
		// one value starts here; a container is opened, anything else is read whole
		JsonValueKind completed_kind;
		String completed_string;
		bool completed_true = false;
		// the value as a setting's value: a string, true/false or a whole number (OTHER for anything else)
		toml::Value completed_setting = { .kind = OTHER };
		char first_char = reader.peek_after_white_space()!;
		switch (first_char)
		{
			case '{':
			case '[':
				reader.position++;
				bool is_object = first_char == '{';
				OpenJsonContainer container = { .is_object = is_object };
				if (open_containers.is_empty())
				{
					container.is_root_object = is_object;
				}
				else
				{
					OpenJsonContainer* parent = open_containers.get_ref(open_containers.len() - 1);
					if (parent.is_object) container.key_in_parent = parent.current_key;
					container.is_locations_object = is_object && parent.is_root_object && parent.current_key == "locations";
					container.is_settings_object = is_object && parent.is_root_object && parent.current_key == "settings";
				}
				char close_char = is_object ? '}' : ']';
				if (reader.peek_after_white_space()! == close_char)
				{
					reader.position++;
					completed_kind = is_object ? OBJECT : ARRAY;
					break;
				}
				if (is_object)
				{
					container.keys.init(tmem);
					container.current_key = reader.read_object_key(&container.keys)!;
				}
				open_containers.push(container);
				continue;
			case '"':
				completed_string = reader.read_string()!;
				completed_kind = STRING;
				completed_setting = { .kind = STRING, .string = completed_string };
			case 't':
				reader.expect_word("true")!;
				completed_kind = OTHER;
				completed_true = true;
				completed_setting = { .kind = BOOL, .boolean = true };
			case 'f':
				reader.expect_word("false")!;
				completed_kind = OTHER;
				completed_setting = { .kind = BOOL, .boolean = false };
			case 'n':
				reader.expect_word("null")!;
				completed_kind = OTHER;
			case '-':
			case '0'..'9':
				sz number_start = reader.position;
				reader.skip_number()!;
				completed_kind = OTHER;
				// why a failed read is no error: a number that isn't whole is no setting's value (left out)
				if (try whole = text[number_start:reader.position - number_start].to_long()) completed_setting = { .kind = INT, .integer = whole };
			default:
				return SPOILER_UNREADABLE~;
		}

		// a value is complete: give it to its container, then close the containers it ends
		while (true)
		{
			if (open_containers.is_empty())
			{
				// the root value: nothing but white space may follow
				reader.skip_white_space();
				if (reader.position != text.len) return SPOILER_UNREADABLE~;
				root_is_object = completed_kind == OBJECT;
				if (!root_is_object || !has_locations_object) return SPOILER_UNREADABLE~;
				return found;
			}
			OpenJsonContainer* innermost = open_containers.get_ref(open_containers.len() - 1);
			if (innermost.is_root_object)
			{
				if (innermost.current_key == "seed") found.seed_number = completed_kind == STRING ? completed_string : "";
				if (innermost.current_key == "placement_version" && completed_kind == STRING) found.logic_version = completed_string;
				if (innermost.current_key == "settings_string" && completed_kind == STRING) found.settings_string = completed_string;
				if (innermost.current_key == "locations") has_locations_object = completed_kind == OBJECT;
			}
			if (innermost.is_settings_object && completed_setting.kind != OTHER)
			{
				found.settings.push({ .key = innermost.current_key, .value = completed_setting });
			}
			if (innermost.is_settings_object && completed_true)
			{
				if (innermost.current_key == SettingKey.HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE.name()) found.features.swimming_requires_bronze_scale = true;
				if (innermost.current_key == SettingKey.HARDCORE_CLIMBING_REQUIRES_LADDER.name()) found.features.climbing_requires_ladder = true;
			}
			if (innermost.is_locations_object && completed_kind == STRING)
			{
				found.pairs.push({ .location_name = innermost.current_key, .item_name = completed_string });
			}
			char next_char = reader.take_after_white_space()!;
			if (next_char == ',')
			{
				if (innermost.is_object) innermost.current_key = reader.read_object_key(&innermost.keys)!;
				break;
			}
			if ((innermost.is_object && next_char == '}') || (!innermost.is_object && next_char == ']'))
			{
				completed_kind = innermost.is_object ? OBJECT : ARRAY;
				completed_true = false;
				completed_setting = { .kind = OTHER };
				(void)open_containers.pop();
				continue;
			}
			return SPOILER_UNREADABLE~;
		}
	}
}

fn void SpoilerJsonReader.skip_white_space(&self)
{
	while (self.position < self.text.len)
	{
		switch (self.text[self.position])
		{
			case ' ':
			case '\t':
			case '\r':
			case '\n':
				self.position++;
			default:
				return;
		}
	}
}

<* The next character after white space, not taken. *>
fn char? SpoilerJsonReader.peek_after_white_space(&self)
{
	self.skip_white_space();
	if (self.position >= self.text.len) return SPOILER_UNREADABLE~;
	return self.text[self.position];
}

<* The next character after white space, taken. *>
fn char? SpoilerJsonReader.take_after_white_space(&self)
{
	char c = self.peek_after_white_space()!;
	self.position++;
	return c;
}

fn void? SpoilerJsonReader.expect_word(&self, String word)
{
	self.skip_white_space();
	if (self.text.len - self.position < word.len) return SPOILER_UNREADABLE~;
	if (self.text[self.position:word.len] != word) return SPOILER_UNREADABLE~;
	self.position += word.len;
	// why nothing more: Zig's scanner reads "truex" as "true" and a stray character, which whatever is read next
	// refuses (a ',', '}', ']' or the end of the document is expected)
}

<* An object's key (a string, then ':'): an error when the object already had it. *>
fn String? SpoilerJsonReader.read_object_key(&self, HashSet{String}* keys_seen)
{
	if (self.peek_after_white_space()! != '"') return SPOILER_UNREADABLE~;
	String key = self.read_string()!;
	if (keys_seen.contains(key)) return SPOILER_UNREADABLE~;
	keys_seen.add(key);
	if (self.take_after_white_space()! != ':') return SPOILER_UNREADABLE~;
	return key;
}

fn int spoiler_hex_digit_value(char c) @local
{
	switch (c)
	{
		case '0'..'9': return c - '0';
		case 'a'..'f': return c - 'a' + 10;
		case 'A'..'F': return c - 'A' + 10;
		default: return -1;
	}
}

fn uint? SpoilerJsonReader.read_four_hex_digits(&self)
{
	if (self.text.len - self.position < 4) return SPOILER_UNREADABLE~;
	uint code_unit = 0;
	for (sz i = 0; i < 4; i++)
	{
		int digit = spoiler_hex_digit_value(self.text[self.position + i]);
		if (digit < 0) return SPOILER_UNREADABLE~;
		code_unit = code_unit << 4 | (uint)digit;
	}
	self.position += 4;
	return code_unit;
}

fn void spoiler_append_utf8(DString* text, uint code_point) @local
{
	if (code_point < 0x80)
	{
		text.append_char((char)code_point);
	}
	else if (code_point < 0x800)
	{
		text.append_char((char)(0xC0 | (code_point >> 6)));
		text.append_char((char)(0x80 | (code_point & 0x3F)));
	}
	else if (code_point < 0x10000)
	{
		text.append_char((char)(0xE0 | (code_point >> 12)));
		text.append_char((char)(0x80 | ((code_point >> 6) & 0x3F)));
		text.append_char((char)(0x80 | (code_point & 0x3F)));
	}
	else
	{
		text.append_char((char)(0xF0 | (code_point >> 18)));
		text.append_char((char)(0x80 | ((code_point >> 12) & 0x3F)));
		text.append_char((char)(0x80 | ((code_point >> 6) & 0x3F)));
		text.append_char((char)(0x80 | (code_point & 0x3F)));
	}
}

<*
 The length of the UTF-8 sequence at `index` when it is well formed as Zig's scanner checks it (no overlong forms, no
 encoded surrogate halves, nothing past 0x10FFFF), else 0.
*>
fn sz spoiler_utf8_sequence_length(String text, sz index) @local
{
	char lead = text[index];
	if (lead < 0x80) return 1;
	sz length;
	char second_low = 0x80;
	char second_high = 0xBF;
	switch (lead)
	{
		case 0xC2..0xDF: length = 2;
		case 0xE0: length = 3; second_low = 0xA0;
		case 0xE1..0xEC:
		case 0xEE..0xEF: length = 3;
		case 0xED: length = 3; second_high = 0x9F;
		case 0xF0: length = 4; second_low = 0x90;
		case 0xF1..0xF3: length = 4;
		case 0xF4: length = 4; second_high = 0x8F;
		default: return 0;
	}
	if (text.len - index < length) return 0;
	if (text[index + 1] < second_low || text[index + 1] > second_high) return 0;
	for (sz i = 2; i < length; i++)
	{
		if (text[index + i] < 0x80 || text[index + i] > 0xBF) return 0;
	}
	return length;
}

<* A JSON string (the reader at its '"'), escapes decoded, in `tmem`. *>
fn String? SpoilerJsonReader.read_string(&self)
{
	self.position++;
	DString decoded;
	decoded.tinit(16);
	while (true)
	{
		if (self.position >= self.text.len) return SPOILER_UNREADABLE~;
		char c = self.text[self.position++];
		switch (c)
		{
			case '"':
				return decoded.str_view();
			case '\\':
				if (self.position >= self.text.len) return SPOILER_UNREADABLE~;
				char escape = self.text[self.position++];
				switch (escape)
				{
					case '"': decoded.append_char('"');
					case '\\': decoded.append_char('\\');
					case '/': decoded.append_char('/');
					case 'b': decoded.append_char(0x08);
					case 'f': decoded.append_char(0x0C);
					case 'n': decoded.append_char('\n');
					case 'r': decoded.append_char('\r');
					case 't': decoded.append_char('\t');
					case 'u':
						uint code_unit = self.read_four_hex_digits()!;
						// a low half alone is an error; a high half must be followed by "\u" and a low half
						if (code_unit >= 0xDC00 && code_unit <= 0xDFFF) return SPOILER_UNREADABLE~;
						if (code_unit >= 0xD800 && code_unit <= 0xDBFF)
						{
							if (self.text.len - self.position < 2) return SPOILER_UNREADABLE~;
							if (self.text[self.position] != '\\' || self.text[self.position + 1] != 'u') return SPOILER_UNREADABLE~;
							self.position += 2;
							uint low_half = self.read_four_hex_digits()!;
							if (low_half < 0xDC00 || low_half > 0xDFFF) return SPOILER_UNREADABLE~;
							code_unit = 0x10000 + ((code_unit - 0xD800) << 10) + (low_half - 0xDC00);
						}
						spoiler_append_utf8(&decoded, code_unit);
					default:
						return SPOILER_UNREADABLE~;
				}
			case 0x00..0x1F:
				return SPOILER_UNREADABLE~;
			default:
				if (c < 0x80)
				{
					decoded.append_char(c);
					break;
				}
				sz start = self.position - 1;
				sz length = spoiler_utf8_sequence_length(self.text, start);
				if (length == 0) return SPOILER_UNREADABLE~;
				decoded.append(self.text[start:length]);
				self.position = start + length;
		}
	}
}

fn bool spoiler_is_digit(char c) @local @inline => c >= '0' && c <= '9';

<* A JSON number (grammar -?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?). Zig's Value keeps it as a number; the
   checklist never reads one, so it is only checked. *>
fn void? SpoilerJsonReader.skip_number(&self)
{
	String text = self.text;
	sz i = self.position;
	if (i < text.len && text[i] == '-') i++;
	if (i >= text.len || !spoiler_is_digit(text[i])) return SPOILER_UNREADABLE~;
	if (text[i] == '0')
	{
		i++;
	}
	else
	{
		while (i < text.len && spoiler_is_digit(text[i])) i++;
	}
	if (i < text.len && text[i] == '.')
	{
		i++;
		if (i >= text.len || !spoiler_is_digit(text[i])) return SPOILER_UNREADABLE~;
		while (i < text.len && spoiler_is_digit(text[i])) i++;
	}
	if (i < text.len && (text[i] == 'e' || text[i] == 'E'))
	{
		i++;
		if (i < text.len && (text[i] == '+' || text[i] == '-')) i++;
		if (i >= text.len || !spoiler_is_digit(text[i])) return SPOILER_UNREADABLE~;
		while (i < text.len && spoiler_is_digit(text[i])) i++;
	}
	self.position = i;
}
