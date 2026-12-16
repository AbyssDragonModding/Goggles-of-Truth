// goggles::settings::startinventory (from src/settings/startinventory.zig, Zig 0.8.9).
//
// Starting Inventory (0.8.0 feature): the items a new game starts with, chosen on the window's Starting Inventory
// tab or in a test plan's [settings] (starting_inventory = ["Hookshot", "Hookshot", "Melody_ZeldaLullaby"]).
//
// The setting is a list of entry ids, one per copy: an entry's id is the item key of its first tier, so a test plan
// can name items the way the item catalog does (items.txt). A tiered entry (Hookshot, then Longshot) gives its tiers
// in order, as a progressive line hands them out; any tier's key counts as one copy, so ["Hookshot", "Longshot"]
// and ["Hookshot", "Hookshot"] both mean the Longshot. Unknown names are left out (the generator's log says which).
//
// The generator (fill Plan.apply_starting_inventory) counts the items in the logic, takes one copy of each out of
// the item pool (a Blue Rupee takes its place) and hands them over like Skip Child Zelda's start checks
// (patches). Boss rewards and dungeon keys aren't offered: their spots and dungeons need them in the pool.
//
// The table's order, keys and labels feed the item pool and the spoiler log's "Starting inventory" line: keep them
// identical to the Zig table.
module goggles::settings::startinventory;

// The window's sections of the list.
enum StartingInventoryGroup : char
{
	EQUIPMENT,
	ITEMS,
	UPGRADES,
	SONGS,
	HEARTS,
}

struct StartingInventoryEntry
{
	// Item keys; with more than one, copy n is tier n (Hookshot, then Longshot). The first is the entry's id.
	String[] tiers;
	// What the window shows.
	String label;
	StartingInventoryGroup group;
	// Copies one start can hold (a tiered entry: its tier count).
	char max_copies;
}

<* The entry's id: the item key of its first tier. *>
fn String StartingInventoryEntry.id(&self) => self.tiers[0];

<*
 The item key copy number `copy` (0-based) hands over; copies past the last tier repeat the last tier.
*>
fn String StartingInventoryEntry.item_of_copy(&self, usz copy)
{
	usz last_tier = (usz)self.tiers.len - 1;
	return self.tiers[copy < last_tier ? copy : last_tier];
}

// The tier lists of the tiered entries (the tiered lines follow logic/progressive).
const String[*] TIERS_STRENGTH = { "Gauntlet_Goron", "Gauntlet_Silver", "Gauntlet_Gold" };
const String[*] TIERS_SCALE = { "Scale_Silver", "Scale_Gold" };
const String[*] TIERS_OCARINA = { "Ocarina_Fairy", "Ocarina_Time" };
const String[*] TIERS_HOOKSHOT = { "Hookshot", "Longshot" };
const String[*] TIERS_BOMB_BAG = { "BombBag_Small", "BombBag_Medium", "BombBag_Large" };
const String[*] TIERS_QUIVER = { "Quiver_Medium", "Quiver_Large" };
const String[*] TIERS_SEED_BAG = { "BulletBag_Medium", "BulletBag_Large" };
const String[*] TIERS_WALLET = { "Wallet_Medium", "Wallet_Large" };

// The single-key entries' keys (a slice needs backing storage; one array, sliced per entry).
const String[*] SINGLE_KEYS = {
	"Sword_Kokiri", "Sword_Biggoron", "Shield_Deku", "Shield_Hylian", "Shield_Mirror", "HeavyBoot", "HoverBoot",
	"Range_SlingShot", "Boomerang", "Range_Bow", "Arrow_Fire", "Arrow_Ice", "Arrow_Light", "Hammer", "GlassTruth",
	"DinFire", "FaroreWind", "NayruLove", "Bottle", "AgonyStone",
	"StickBag_Medium", "NutBag_Medium", "FairyBless_MP", "FairyBless_MPDouble", "FairyBless_DefenseDouble",
	"Melody_ZeldaLullaby", "Melody_EponaSong", "Melody_SariaSong", "Melody_SunSong", "Melody_TimeSong",
	"Melody_StormSong", "Melody_ForestMinuet", "Melody_FireBolero", "Melody_WaterSerenade", "Melody_ShadowNocturne",
	"Melody_SpiritRequiem", "Melody_LightPrelude",
	"Heart_Container", "Heart_Piece",
};

<*
 Every item a start can hold, in the window's order (identical to the Zig `entries` table).
*>
const StartingInventoryEntry[*] ENTRIES = {
	{ .tiers = SINGLE_KEYS[0:1], .label = "Kokiri Sword", .group = EQUIPMENT, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[1:1], .label = "Biggoron Sword", .group = EQUIPMENT, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[2:1], .label = "Deku Shield", .group = EQUIPMENT, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[3:1], .label = "Hylian Shield", .group = EQUIPMENT, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[4:1], .label = "Mirror Shield", .group = EQUIPMENT, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[5:1], .label = "Iron Boots", .group = EQUIPMENT, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[6:1], .label = "Hover Boots", .group = EQUIPMENT, .max_copies = 1 },
	{ .tiers = &TIERS_STRENGTH, .label = "Goron Bracelet / Silver / Golden Gauntlets", .group = EQUIPMENT, .max_copies = 3 },
	{ .tiers = &TIERS_SCALE, .label = "Silver / Golden Scale", .group = EQUIPMENT, .max_copies = 2 },

	{ .tiers = &TIERS_OCARINA, .label = "Fairy Ocarina / Ocarina of Time", .group = ITEMS, .max_copies = 2 },
	{ .tiers = SINGLE_KEYS[7:1], .label = "Fairy Slingshot", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[8:1], .label = "Boomerang", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[9:1], .label = "Fairy Bow", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[10:1], .label = "Fire Arrow", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[11:1], .label = "Ice Arrow", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[12:1], .label = "Light Arrow", .group = ITEMS, .max_copies = 1 },
	{ .tiers = &TIERS_HOOKSHOT, .label = "Hookshot / Longshot", .group = ITEMS, .max_copies = 2 },
	{ .tiers = SINGLE_KEYS[13:1], .label = "Megaton Hammer", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[14:1], .label = "Lens of Truth", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[15:1], .label = "Din's Fire", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[16:1], .label = "Farore's Wind", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[17:1], .label = "Nayru's Love", .group = ITEMS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[18:1], .label = "Empty Bottle", .group = ITEMS, .max_copies = 4 },
	{ .tiers = SINGLE_KEYS[19:1], .label = "Echo Gem (Stone of Agony)", .group = ITEMS, .max_copies = 1 },

	{ .tiers = &TIERS_BOMB_BAG, .label = "Bomb Bag / Bigger / Biggest", .group = UPGRADES, .max_copies = 3 },
	{ .tiers = &TIERS_QUIVER, .label = "Bigger / Biggest Quiver", .group = UPGRADES, .max_copies = 2 },
	{ .tiers = &TIERS_SEED_BAG, .label = "Bigger / Biggest Deku Seed Bag", .group = UPGRADES, .max_copies = 2 },
	{ .tiers = SINGLE_KEYS[20:1], .label = "Bigger Deku Stick Bag", .group = UPGRADES, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[21:1], .label = "Bigger Deku Nut Bag", .group = UPGRADES, .max_copies = 1 },
	{ .tiers = &TIERS_WALLET, .label = "Adult's / Giant's Wallet", .group = UPGRADES, .max_copies = 2 },
	{ .tiers = SINGLE_KEYS[22:1], .label = "Magic (Gift of Improved Spin)", .group = UPGRADES, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[23:1], .label = "Gift of Doubled Magic", .group = UPGRADES, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[24:1], .label = "Gift of Halved Damage", .group = UPGRADES, .max_copies = 1 },

	{ .tiers = SINGLE_KEYS[25:1], .label = "Zelda's Lullaby", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[26:1], .label = "Epona's Song", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[27:1], .label = "Saria's Song", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[28:1], .label = "Sun's Song", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[29:1], .label = "Song of Time", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[30:1], .label = "Song of Storms", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[31:1], .label = "Minuet of Forest", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[32:1], .label = "Bolero of Fire", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[33:1], .label = "Serenade of Water", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[34:1], .label = "Nocturne of Shadow", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[35:1], .label = "Requiem of Spirit", .group = SONGS, .max_copies = 1 },
	{ .tiers = SINGLE_KEYS[36:1], .label = "Prelude of Light", .group = SONGS, .max_copies = 1 },

	{ .tiers = SINGLE_KEYS[37:1], .label = "Heart Container", .group = HEARTS, .max_copies = 17 },
	{ .tiers = SINGLE_KEYS[38:1], .label = "Piece of Heart", .group = HEARTS, .max_copies = 3 },
};

const usz ENTRY_COUNT = ENTRIES.len;

// Copies per entry, indexed like ENTRIES (Zig's Counts).
alias StartingInventoryCounts = char[ENTRY_COUNT];

<*
 ASCII case-insensitive equality (Zig std.ascii.eqlIgnoreCase).
*>
fn bool equals_ignoring_ascii_case(String left, String right) @local
{
	if (left.len != right.len) return false;
	foreach (usz i, char c : left)
	{
		if (c.to_lower() != right[i].to_lower()) return false;
	}
	return true;
}

<*
 The index of the entry whose id or tier key is `name`. Item keys are case-sensitive in the game; the match here
 isn't, so a test plan may write "hookshot". Empty when no entry has that key.
*>
fn usz? entry_index_of(String name)
{
	foreach (usz index, entry : ENTRIES)
	{
		foreach (tier : entry.tiers)
		{
			if (equals_ignoring_ascii_case(tier, name)) return index;
		}
	}
	return NOT_FOUND~;
}

<*
 Copies per entry in a setting list: each name is one copy, capped at the entry's max. Unknown names are skipped.
*>
fn StartingInventoryCounts counts_of(String[] setting_list)
{
	StartingInventoryCounts counts;
	foreach (name : setting_list)
	{
		usz? index = entry_index_of(name);
		if (catch index) continue;
		if (counts[index] < ENTRIES[index].max_copies) counts[index]++;
	}
	return counts;
}

<*
 The names in `setting_list` that are no entry's (for the generator's log). The returned slice is allocated with
 `allocator`; its strings borrow from `setting_list`.
*>
fn String[] unknown_names(Allocator allocator, String[] setting_list)
{
	usz unknown_count = 0;
	foreach (name : setting_list) if (!is_known_name(name)) unknown_count++;
	String[] unknown = alloc::alloc_array(allocator, String, (sz)unknown_count);
	usz written = 0;
	foreach (name : setting_list)
	{
		if (!is_known_name(name)) unknown[written++] = name;
	}
	return unknown;
}

fn bool is_known_name(String name) @local => @ok(entry_index_of(name));

<*
 The setting list for `counts`: each entry's id once per copy, in table order. The returned slice is allocated with
 `allocator`; its strings borrow from the static table.
*>
fn String[] list_of(Allocator allocator, StartingInventoryCounts* counts)
{
	usz total_copies = 0;
	foreach (copies : *counts) total_copies += copies;
	String[] setting_list = alloc::alloc_array(allocator, String, (sz)total_copies);
	usz written = 0;
	foreach (usz index, copies : *counts)
	{
		for (usz copy = 0; copy < copies; copy++) setting_list[written++] = ENTRIES[index].id();
	}
	return setting_list;
}

<*
 The item keys a start with `counts` hands over, in table order (a tiered entry's tiers in order). The returned
 slice is allocated with `allocator`; its strings borrow from the static table.
*>
fn String[] item_keys_of(Allocator allocator, StartingInventoryCounts* counts)
{
	usz total_copies = 0;
	foreach (copies : *counts) total_copies += copies;
	String[] item_keys = alloc::alloc_array(allocator, String, (sz)total_copies);
	usz written = 0;
	foreach (usz index, copies : *counts)
	{
		for (usz copy = 0; copy < copies; copy++) item_keys[written++] = ENTRIES[index].item_of_copy(copy);
	}
	return item_keys;
}
