//! The Checklist tab's model: the checks of one seed (from its spoiler.json) grouped by hint area, which of them the
//! player has marked done, and the item tracker (items, songs, stones and medallions, keys, maps and compasses).
//! It is kept in checklist.toml in the seed's folder, written by `progressText` and read back by
//! `applySavedProgress`. No window code: src/ui/ChecklistTab.zig shows it, and the tests here run without a window.
//!
//! Areas are the hint areas of generator/hints.zig: a check's dungeon, else its region (stage folder), else what its
//! name says. The scanned game knows each check's dungeon and region (`LocationAreas`, filled from the world); without
//! a scan only the name is used, and a check whose name says nothing is listed under "Other checks".

const std = @import("std");
const String = @import("string").String;
const fsmod = @import("fs.zig");
const toml = @import("../formats/toml.zig");
const hints = @import("../generator/hints.zig");
const logic = @import("../logic/logic.zig");
const gamesave = @import("../platform/gamesave.zig");
const event_locations_mod = @import("../game/event_locations.zig");
const event_locations = event_locations_mod.event_locations;
const Allocator = std.mem.Allocator;

pub const spoiler_file_name = "spoiler.json";
pub const progress_file_name = "checklist.toml";

/// Check name -> hint area key ("KokiriForest", "FireTemple"), from the scanned game (hints.areaOf of each location).
pub const LocationAreas = std.StringHashMapUnmanaged([]const u8);

pub const LoadError = error{
    OutOfMemory,
    /// the seed folder has no spoiler.json (made by an older version with Create Spoiler Log off) or it can't be read
    SpoilerMissing,
    /// spoiler.json isn't the JSON the randomizer writes (no "locations" object)
    SpoilerUnreadable,
};

/// One check of the seed: where it is and what it holds.
pub const Check = struct {
    location_name: []const u8,
    item_name: []const u8,
    /// index into `SeedChecklist.areas`
    area_index: usize,
    done: bool = false,
};

/// The checks of one hint area: `checks[check_start .. check_start + check_count]`.
pub const AreaGroup = struct {
    display_name: []const u8,
    check_start: usize,
    check_count: usize,
    done_count: usize = 0,
    /// its checks are hidden in the tab (only the heading shows)
    collapsed: bool = false,
};

// ------------------------------------------------------------------------------------------------ the tracker

pub const TrackerGroup = enum { equipment, trade, songs, spiritual_stones_and_medallions, dungeon_items };

pub const TrackerKind = union(enum) {
    /// clicked up through these names (a progressive item's tiers; one name for a plain toggle), then back to none
    tiers: []const []const u8,
    /// counted up to a number, then back to 0. The number is this default unless the seed says otherwise (small keys)
    count: u8,
};

pub const TrackerEntry = struct {
    /// the key in checklist.toml, and the button's name (cl_track_<id>) and action (cl.track.<id>) in checklist.xml
    id: []const u8,
    /// what the button says while the player has none
    label: []const u8,
    group: TrackerGroup,
    kind: TrackerKind,
    /// small keys: the dungeon (logic.key_dungeons), whose key ring or key count in the spoiler log sets the number
    key_dungeon: ?usize = null,
    /// Track save: per tier, the game's Bool flags that mean it is owned ("IsGet.Item_Hookshot"; alternatives
    /// separated by "|"). The highest tier whose flag is set is the level. Small keys: the key ring's flag.
    save_tier_flags: []const []const u8 = &.{},
    /// Track save: the game's Int flag holding the count ("PouchData.Item_Token_Gold.StockNum"; a dungeon's
    /// SmallKeyNum, the keys held now)
    save_count_flag: ?[]const u8 = null,
    /// The game's icon of each tier (game/itemicons.zig names: "Item_Hookshot", "OcarinaMelodyIcon_00"); a count has
    /// one, or several it goes through in turn (the heart pieces' quarters). Empty: each tier's save flag names it
    /// (IsGet.<icon>, PouchData.<icon>.StockNum), see `trackerIconName`.
    icons: []const []const u8 = &.{},
    /// The icon shown in gray while the player has none (the Bomb Bag's bomb); null: the first tier's icon.
    empty_icon: ?[]const u8 = null,
};

/// `entry` with the icons `icons` (one per tier) and, when given, `empty_icon` for "none yet".
fn withIcons(comptime entry: TrackerEntry, comptime icons: []const []const u8, comptime empty_icon: ?[]const u8) TrackerEntry {
    var copy = entry;
    copy.icons = icons;
    copy.empty_icon = empty_icon;
    return copy;
}

fn one(comptime id: []const u8, comptime name: []const u8, comptime group: TrackerGroup, comptime save_flag: []const u8) TrackerEntry {
    return .{ .id = id, .label = name, .group = group, .kind = .{ .tiers = &.{name} }, .save_tier_flags = &.{save_flag} };
}

fn tiered(comptime id: []const u8, comptime label: []const u8, comptime tier_names: []const []const u8, comptime tier_flags: []const []const u8) TrackerEntry {
    return .{ .id = id, .label = label, .group = .equipment, .kind = .{ .tiers = tier_names }, .save_tier_flags = tier_flags };
}

// The flags are the game's own (IsGet.<the item's actor name>), as the generator's save-data edits use them
// (generator/gamedata.zig); each was checked to exist in a Longshot save.
const equipment_entries = [_]TrackerEntry{
    // Ocarina
    tiered("ocarina", "Ocarina", &.{ "Fairy Ocarina", "Ocarina of Time" }, &.{ "IsGet.Item_Ocarina_Fairy", "IsGet.Item_Ocarina_Time" }),
    // Swords
    one("kokiri_sword", "Kokiri Sword", .equipment, "IsGet.Weapon_Sword_Kokiri"),
    withIcons(one("biggoron_sword", "Biggoron Sword", .equipment, "IsGet.Weapon_Sword_Biggoron|IsGet.Weapon_Sword_Giant"), &.{"Weapon_Sword_Biggoron"}, null),
    one("master_sword", "Master Sword", .equipment, "IsGet.Weapon_Sword_Master"),

    // Shields
    one("deku_shield", "Deku Shield", .equipment, "IsGet.Weapon_Shield_Deku"),
    one("mirror_shield", "Mirror Shield", .equipment, "IsGet.Weapon_Shield_Mirror"),
    one("hylian_shield", "Hylian Shield", .equipment, "IsGet.Weapon_Shield_Hylian"),

    // Slingshot
    one("slingshot", "Slingshot", .equipment, "IsGet.Weapon_Range_SlingShot"),
    withIcons(tiered("deku_seed_bag", "Deku Seed Bag", &.{ "Small Seed Bag", "Big Seed Bag", "Biggest Seed Bag" }, &.{ "IsGet.Item_BulletBag_Small", "IsGet.Item_BulletBag_Medium", "IsGet.Item_BulletBag_Large" }), &.{}, "Item_DekuSeed"),

    // Bow and Arrows
    one("bow", "Bow", .equipment, "IsGet.Weapon_Range_Bow"),
    withIcons(tiered("quiver", "Quiver", &.{ "Small Quiver", "Medium Quiver", "Large Quiver" }, &.{ "IsGet.Item_Quiver_Small", "IsGet.Item_Quiver_Medium", "IsGet.Item_Quiver_Large" }), &.{}, "Item_Arrow_Normal"),
    one("fire_arrow", "Fire Arrow", .equipment, "IsGet.Item_Arrow_Fire"),
    one("ice_arrow", "Ice Arrow", .equipment, "IsGet.Item_Arrow_Ice"),
    one("light_arrow", "Light Arrow", .equipment, "IsGet.Item_Arrow_Light"),

    // Bombs
    withIcons(tiered("bomb_bag", "Bomb Bag", &.{ "Bomb Bag", "Big Bomb Bag", "Biggest Bomb Bag" }, &.{ "IsGet.Item_BombBag_Small", "IsGet.Item_BombBag_Medium", "IsGet.Item_BombBag_Large" }), &.{}, "Item_Bomb"),

    // Boomerang
    one("boomerang", "Boomerang", .equipment, "IsGet.Item_Boomerang"),

    // Hookshot
    tiered("hookshot", "Hookshot", &.{ "Hookshot", "Longshot" }, &.{ "IsGet.Item_Hookshot", "IsGet.Item_Longshot" }),

    // Megaton Hammer
    one("megaton_hammer", "Megaton Hammer", .equipment, "IsGet.Item_Hammer"),

    // Lenses of Truth
    one("lens_of_truth", "Lenses of Truth", .equipment, "IsGet.Armor_GlassTruth"),

    // Iron Boots
    one("iron_boots", "Iron Boots", .equipment, "IsGet.Armor_Adult_HeavyBoot"),

    // Hover Boots
    one("hover_boots", "Hover Boots", .equipment, "IsGet.Armor_Adult_HoverBoot"),

    // Strength upgrades
    tiered("strength", "Strength", &.{ "Goron's Bracelet", "Silver Gauntlets", "Golden Gauntlets" }, &.{ "IsGet.Armor_Child_Gauntlet_Goron", "IsGet.Armor_Adult_Gauntlet_Silver", "IsGet.Armor_Adult_Gauntlet_Gold" }),

    // Diving Scales
    tiered("scale", "Scale", &.{ "Silver Scale", "Golden Scale" }, &.{ "IsGet.Item_Scale_Silver", "IsGet.Item_Scale_Gold" }),

    // Magic upgrades
    tiered("magic", "Magic", &.{ "Magic", "Double Magic" }, &.{ "IsGet.Item_FairyBless_MP", "IsGet.Item_FairyBless_MPDouble" }),

    // Wallet upgrades
    tiered("wallet", "Wallet", &.{ "Child's Wallet", "Adult's Wallet", "Giant's Wallet" }, &.{ "IsGet.Item_Wallet_Small", "IsGet.Item_Wallet_Medium", "IsGet.Item_Wallet_Large" }),

    // Double Defense (the game's Gift of Halved Damage, from the Great Fairy outside Ganon's Castle)
    one("double_defense", "Double Defense", .equipment, "IsGet.Item_FairyBless_DefenseDouble"),

    // Magic spells
    one("dins_fire", "Din's Fire", .equipment, "IsGet.Item_DinFire"),
    one("farores_wind", "Farore's Wind", .equipment, "IsGet.Item_FaroreWind"),
    one("nayrus_love", "Nayru's Love", .equipment, "IsGet.Item_NayruLove"),

    // Bottles: up to 4 (Ruto's Letter counts as one, as in the game). Why no count from the save: it keeps one
    // content per bottle slot, and an empty bottle and a slot without a bottle read the same ("Empty"). So bottles
    // are counted by the checks marked done that held one (by hand or by Track save) and by clicks; the save's
    // IsGet flags (some bottle was ever got) only make it at least one.
    .{ .id = "bottles", .label = "Bottles", .group = .equipment, .kind = .{ .count = 4 }, .save_tier_flags = &.{bottle_ever_got_flags}, .icons = &.{"Item_Bottle"} },

    // Key items
    one("gerudo_pass", "Gerudo Pass", .equipment, "IsGet.Item_Token_Gerudo"),
    one("echo_gem", "Echo Gem", .equipment, "IsGet.Item_AgonyStone"),

    // Tunic upgrades
    one("goron_tunic", "Goron Tunic", .equipment, "IsGet.Armor_Adult_Goron"),
    one("zora_tunic", "Zora Tunic", .equipment, "IsGet.Armor_Adult_Zora"),
    // Skulltula tokens
    // the game has 100 Gold Skulltulas; each check holding a token counts one up by itself
    .{ .id = "skulltula_tokens", .label = "Skulltula Tokens", .group = .equipment, .kind = .{ .count = 100 }, .save_count_flag = "PouchData.Item_Token_Gold.StockNum" },

    // Pieces of Heart: counted by the checks marked done that held one (by hand or by Track save) and by clicks, up to
    // the seed's own number of them (36 without a spoiler count). Why no count from the save: its pouch count of heart
    // pieces wasn't seen past one, so it isn't known whether it starts over at each new heart. The icon shows the
    // heart being filled: a quarter, a half, three quarters, then the whole heart at every fourth piece.
    .{
        .id = "heart_pieces",
        .label = "Pieces of Heart",
        .group = .equipment,
        .kind = .{ .count = 36 },
        .icons = &.{ "CollectHeartPiece_00", "CollectHeartPiece_01", "CollectHeartPiece_02", "CollectHeartBase_00" },
        .empty_icon = "CollectHeartPiece_03",
    },
};
/// Every bottle the game has (empty, with something in it, Ruto's Letter): the IsGet flag of any of them means a
/// bottle was got at least once.
const bottle_ever_got_flags = "IsGet.Item_Bottle|IsGet.Item_Bottle_Milk|IsGet.Item_Bottle_HalfMilk|IsGet.Item_Bottle_Letter|" ++
    "IsGet.Item_Bottle_RedPotion|IsGet.Item_Bottle_GreenPotion|IsGet.Item_Bottle_BluePotion|IsGet.Item_Bottle_Fairy|" ++
    "IsGet.Item_Bottle_Fish|IsGet.Item_Bottle_Bug|IsGet.Item_Bottle_Poe|IsGet.Item_Bottle_BigPoe|IsGet.Item_Bottle_BlueFire";

// The trade items, each its own button (the game keeps an IsGet flag per item, and the masks stay once borrowed or
// earned). The flags are the item's pouch actor (the game's PouchActorInfo); each was checked to exist in a Longshot
// save. Child: the egg, its cucco, Zelda's Letter and the masks; adult: Pocket Egg through the Biggoron Receipt.
const trade_entries = [_]TrackerEntry{
    // Child trade sequence
    one("weird_egg", "Weird Egg", .trade, "IsGet.Item_WeirdEgg"),
    one("child_cucco", "Cucco", .trade, "IsGet.Item_AlarmCucco"),
    one("zeldas_letter", "Zelda's Letter", .trade, "IsGet.Item_ZeldaLetter"),
    one("keaton_mask", "Keaton Mask", .trade, "IsGet.Armor_Child_Mask_Keaton"),
    one("skull_mask", "Skull Mask", .trade, "IsGet.Armor_Child_Mask_Skull"),
    one("spooky_mask", "Spooky Mask", .trade, "IsGet.Armor_Child_Mask_Spooky"),
    one("bunny_hood", "Bunny Hood", .trade, "IsGet.Armor_Child_Mask_Bunny"),
    one("goron_mask", "Goron Mask", .trade, "IsGet.Armor_Child_Mask_Goron"),
    one("zora_mask", "Zora Mask", .trade, "IsGet.Armor_Child_Mask_Zora"),
    one("gerudo_mask", "Gerudo Mask", .trade, "IsGet.Armor_Child_Mask_Gerudo"),
    one("mask_of_truth", "Mask of Truth", .trade, "IsGet.Armor_Child_Mask_Truth"),
    // Adult trade sequence
    one("pocket_egg", "Pocket Egg", .trade, "IsGet.Item_PocketEgg"),
    one("pocket_cucco", "Pocket Cucco", .trade, "IsGet.Item_PocketCucco"),
    one("cojiro", "Cojiro", .trade, "IsGet.Item_CojiroCucco"),
    one("odd_mushroom", "Odd Mushroom", .trade, "IsGet.Item_OddMushroom"),
    one("odd_potion", "Odd Potion", .trade, "IsGet.Item_OddPowder"),
    one("poachers_saw", "Poacher's Saw", .trade, "IsGet.Item_PoacherSaw"),
    one("broken_sword", "Broken Goron's Sword", .trade, "IsGet.Item_BrokenSword"),
    one("prescription", "Prescription", .trade, "IsGet.Item_Prescription"),
    one("eyeball_frog", "Eyeball Frog", .trade, "IsGet.Item_EyeballFrog"),
    one("eye_drops", "Eye Drops", .trade, "IsGet.Item_EyeDrop"),
    one("claim_check", "Claim Check", .trade, "IsGet.Item_ClaimCheck"),
};
// The songs' and the stones' and medallions' icons are the game's menu pictures (game/itemicons.zig says which is
// which); OcarinaMelodyIcon_06 is the Scarecrow's song.
const song_entries = [_]TrackerEntry{
    withIcons(one("zeldas_lullaby", "Zelda's Lullaby", .songs, "IsGet.Item_Melody_ZeldaLullaby"), &.{"OcarinaMelodyIcon_00"}, null),
    withIcons(one("eponas_song", "Epona's Song", .songs, "IsGet.Item_Melody_EponaSong"), &.{"OcarinaMelodyIcon_01"}, null),
    withIcons(one("sarias_song", "Saria's Song", .songs, "IsGet.Item_Melody_SariaSong"), &.{"OcarinaMelodyIcon_02"}, null),
    withIcons(one("suns_song", "Sun's Song", .songs, "IsGet.Item_Melody_SunSong"), &.{"OcarinaMelodyIcon_03"}, null),
    withIcons(one("song_of_time", "Song of Time", .songs, "IsGet.Item_Melody_TimeSong"), &.{"OcarinaMelodyIcon_04"}, null),
    withIcons(one("song_of_storms", "Song of Storms", .songs, "IsGet.Item_Melody_StormSong"), &.{"OcarinaMelodyIcon_05"}, null),
    withIcons(one("minuet_of_forest", "Minuet of the Forest", .songs, "IsGet.Item_Melody_ForestMinuet"), &.{"OcarinaMelodyIcon_07"}, null),
    withIcons(one("bolero_of_fire", "Bolero of Fire", .songs, "IsGet.Item_Melody_FireBolero"), &.{"OcarinaMelodyIcon_08"}, null),
    withIcons(one("serenade_of_water", "Serenade of Water", .songs, "IsGet.Item_Melody_WaterSerenade"), &.{"OcarinaMelodyIcon_09"}, null),
    withIcons(one("requiem_of_spirit", "Requiem of Spirit", .songs, "IsGet.Item_Melody_SpiritRequiem"), &.{"OcarinaMelodyIcon_10"}, null),
    withIcons(one("nocturne_of_shadow", "Nocturne of Shadow", .songs, "IsGet.Item_Melody_ShadowNocturne"), &.{"OcarinaMelodyIcon_11"}, null),
    withIcons(one("prelude_of_light", "Prelude of Light", .songs, "IsGet.Item_Melody_LightPrelude"), &.{"OcarinaMelodyIcon_12"}, null),
};

const reward_entries = [_]TrackerEntry{
    withIcons(one("kokiri_emerald", "Kokiri Emerald", .spiritual_stones_and_medallions, "IsGet.Item_Stone_Forest"), &.{"DataFileImportantIcon_00"}, null),
    withIcons(one("goron_ruby", "Goron Ruby", .spiritual_stones_and_medallions, "IsGet.Item_Stone_Fire"), &.{"DataFileImportantIcon_01"}, null),
    withIcons(one("zora_sapphire", "Zora Sapphire", .spiritual_stones_and_medallions, "IsGet.Item_Stone_Water"), &.{"DataFileImportantIcon_02"}, null),
    withIcons(one("forest_medallion", "Forest Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Forest"), &.{"DataFileImportantIcon_04"}, null),
    withIcons(one("fire_medallion", "Fire Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Fire"), &.{"DataFileImportantIcon_05"}, null),
    withIcons(one("water_medallion", "Water Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Water"), &.{"DataFileImportantIcon_06"}, null),
    withIcons(one("shadow_medallion", "Shadow Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Shadow"), &.{"DataFileImportantIcon_08"}, null),
    withIcons(one("spirit_medallion", "Spirit Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Spirit"), &.{"DataFileImportantIcon_07"}, null),
    withIcons(one("light_medallion", "Light Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Light"), &.{"DataFileImportantIcon_03"}, null),
};

/// The dungeon buttons, from the logic's dungeon tables: small keys and a boss key per key dungeon (Ganon's Castle
/// has a boss key too, though the logic doesn't count it), a map and a compass per map dungeon. Their save flags are
/// the dungeon's DungeonInfo.<folder> members and the key ring's IsGet flag.
const dungeon_entries = blk: {
    var entries: []const TrackerEntry = &.{};
    for (logic.key_dungeons, 0..) |dungeon, dungeon_index| {
        entries = entries ++ [_]TrackerEntry{.{
            .id = "small_keys_" ++ dungeon.folder,
            .label = "Keys",
            .group = .dungeon_items,
            .kind = .{ .count = dungeon.keys },
            .key_dungeon = dungeon_index,
            .save_tier_flags = &.{"IsGet.Item_" ++ @tagName(dungeon.ring)},
            .save_count_flag = "DungeonInfo." ++ dungeon.folder ++ ".SmallKeyNum",
            .icons = &.{"Item_Dungeon_SmallKey"},
        }};
        if (dungeon.boss != null or std.mem.eql(u8, dungeon.folder, "InsideGanonCastle")) {
            entries = entries ++ [_]TrackerEntry{.{
                .id = "boss_key_" ++ dungeon.folder,
                .label = "Boss Key",
                .group = .dungeon_items,
                .kind = .{ .tiers = &.{"Boss Key"} },
                .save_tier_flags = &.{"DungeonInfo." ++ dungeon.folder ++ ".IsGetBossKey"},
                .icons = &.{"Item_Dungeon_BossKey"},
            }};
        }
    }
    for (logic.map_dungeons) |dungeon| {
        entries = entries ++ [_]TrackerEntry{
            .{ .id = "map_" ++ dungeon.folder, .label = "Map", .group = .dungeon_items, .kind = .{ .tiers = &.{"Map"} }, .save_tier_flags = &.{"DungeonInfo." ++ dungeon.folder ++ ".IsGetMap"}, .icons = &.{"Item_Dungeon_Map"} },
            .{ .id = "compass_" ++ dungeon.folder, .label = "Compass", .group = .dungeon_items, .kind = .{ .tiers = &.{"Compass"} }, .save_tier_flags = &.{"DungeonInfo." ++ dungeon.folder ++ ".IsGetCompass"}, .icons = &.{"Item_Dungeon_Compass"} },
        };
    }
    const final = entries[0..entries.len].*;
    break :blk final;
};

/// Every button of the item tracker, in the order checklist.toml lists them.
pub const tracker_entries = equipment_entries ++ trade_entries ++ song_entries ++ reward_entries ++ dungeon_entries;
pub const tracker_entry_count = tracker_entries.len;

/// The tracker entry with `id`, or null.
pub fn trackerEntryIndex(id: []const u8) ?usize {
    for (tracker_entries, 0..) |entry, i| if (std.mem.eql(u8, entry.id, id)) return i;
    return null;
}

/// Other names the game's text gives a key dungeon in item names ("Boss Key (Inside Ganondorf's Castle)").
const key_dungeon_aliases = [_]struct { folder: []const u8, name: []const u8 }{
    .{ .folder = "InsideGanonCastle", .name = "Inside Ganondorf's Castle" },
    .{ .folder = "InsideGanonCastle", .name = "Ganondorf's Castle" },
    .{ .folder = "GerudoTrainingGround", .name = "Gerudo Training Grounds" },
};

/// True when `item_name` is "<prefix> (<the dungeon's name or an alias>)".
fn isDungeonItem(item_name: []const u8, prefix: []const u8, dungeon_folder: []const u8, dungeon_name: []const u8) bool {
    if (!std.mem.startsWith(u8, item_name, prefix) or !std.mem.endsWith(u8, item_name, ")")) return false;
    const inside = item_name[prefix.len .. item_name.len - 1];
    if (std.mem.eql(u8, inside, dungeon_name)) return true;
    for (key_dungeon_aliases) |alias| {
        if (std.mem.eql(u8, alias.folder, dungeon_folder) and std.mem.eql(u8, inside, alias.name)) return true;
    }
    return false;
}

/// Spoiler log item names -> the tracker entry they step up (besides the dungeon items, matched by their dungeon,
/// the songs, stones and medallions, matched by their button's name, and the bottles). A progressive item and each
/// of its tiers step up the same entry. The names are the game's own (its item text), as the spoiler log writes
/// them, with the usual names of a few items besides.
const item_tracker_names = [_]struct { item_name: []const u8, entry_id: []const u8 }{
    .{ .item_name = "Progressive Ocarina", .entry_id = "ocarina" },
    .{ .item_name = "Fairy Ocarina", .entry_id = "ocarina" },
    .{ .item_name = "Ocarina of Time", .entry_id = "ocarina" },
    .{ .item_name = "Kokiri Sword", .entry_id = "kokiri_sword" },
    .{ .item_name = "Master Sword", .entry_id = "master_sword" },
    .{ .item_name = "Biggoron Sword", .entry_id = "biggoron_sword" },
    .{ .item_name = "Giant's Knife", .entry_id = "biggoron_sword" },
    .{ .item_name = "Deku Shield", .entry_id = "deku_shield" },
    .{ .item_name = "Hylian Shield", .entry_id = "hylian_shield" },
    .{ .item_name = "Mirror Shield", .entry_id = "mirror_shield" },
    .{ .item_name = "Fairy Slingshot", .entry_id = "slingshot" },
    .{ .item_name = "Progressive Deku Seed Bag", .entry_id = "deku_seed_bag" },
    .{ .item_name = "Fairy Bow", .entry_id = "bow" },
    .{ .item_name = "Progressive Quiver", .entry_id = "quiver" },
    .{ .item_name = "Fire Arrow", .entry_id = "fire_arrow" },
    .{ .item_name = "Ice Arrow", .entry_id = "ice_arrow" },
    .{ .item_name = "Light Arrow", .entry_id = "light_arrow" },
    .{ .item_name = "Bomb Bag", .entry_id = "bomb_bag" },
    .{ .item_name = "Progressive Bomb Bag", .entry_id = "bomb_bag" },
    .{ .item_name = "Boomerang", .entry_id = "boomerang" },
    .{ .item_name = "Progressive Hookshot", .entry_id = "hookshot" },
    .{ .item_name = "Hookshot", .entry_id = "hookshot" },
    .{ .item_name = "Longshot", .entry_id = "hookshot" },
    .{ .item_name = "Megaton Hammer", .entry_id = "megaton_hammer" },
    .{ .item_name = "Lenses of Truth", .entry_id = "lens_of_truth" },
    .{ .item_name = "Lens of Truth", .entry_id = "lens_of_truth" },
    .{ .item_name = "Iron Boots", .entry_id = "iron_boots" },
    .{ .item_name = "Hover Boots", .entry_id = "hover_boots" },
    .{ .item_name = "Progressive Strength Upgrade", .entry_id = "strength" },
    .{ .item_name = "Goron's Bracelet", .entry_id = "strength" },
    .{ .item_name = "Silver Gauntlets", .entry_id = "strength" },
    .{ .item_name = "Golden Gauntlets", .entry_id = "strength" },
    .{ .item_name = "Progressive Scale", .entry_id = "scale" },
    .{ .item_name = "Silver Scale", .entry_id = "scale" },
    .{ .item_name = "Golden Scale", .entry_id = "scale" },
    .{ .item_name = "Progressive Magic", .entry_id = "magic" },
    .{ .item_name = "Magic Meter", .entry_id = "magic" },
    .{ .item_name = "Gift of Improved Spin", .entry_id = "magic" },
    .{ .item_name = "Gift of Doubled Magic", .entry_id = "magic" },
    .{ .item_name = "Progressive Wallet", .entry_id = "wallet" },
    .{ .item_name = "Adult's Wallet", .entry_id = "wallet" },
    .{ .item_name = "Giant's Wallet", .entry_id = "wallet" },
    .{ .item_name = "Gift of Halved Damage", .entry_id = "double_defense" },
    .{ .item_name = "Double Defense", .entry_id = "double_defense" },
    .{ .item_name = "Din's Fire", .entry_id = "dins_fire" },
    .{ .item_name = "Farore's Wind", .entry_id = "farores_wind" },
    .{ .item_name = "Nayru's Love", .entry_id = "nayrus_love" },
    .{ .item_name = "Lon Lon Milk", .entry_id = "bottles" },
    .{ .item_name = "Ruto's Letter", .entry_id = "bottles" },
    .{ .item_name = "Gerudo Pass", .entry_id = "gerudo_pass" },
    .{ .item_name = "Gerudo Membership Card", .entry_id = "gerudo_pass" },
    .{ .item_name = "Echo Gem", .entry_id = "echo_gem" },
    .{ .item_name = "Goron Tunic", .entry_id = "goron_tunic" },
    .{ .item_name = "Zora Tunic", .entry_id = "zora_tunic" },
    .{ .item_name = "Weird Egg", .entry_id = "weird_egg" },
    .{ .item_name = "Wake-Up Cucco", .entry_id = "child_cucco" },
    .{ .item_name = "Cucco", .entry_id = "child_cucco" },
    .{ .item_name = "Zelda's Letter", .entry_id = "zeldas_letter" },
    .{ .item_name = "Keaton Mask", .entry_id = "keaton_mask" },
    .{ .item_name = "Skull Mask", .entry_id = "skull_mask" },
    .{ .item_name = "Spooky Mask", .entry_id = "spooky_mask" },
    .{ .item_name = "Bunny Hood", .entry_id = "bunny_hood" },
    .{ .item_name = "Goron Mask", .entry_id = "goron_mask" },
    .{ .item_name = "Zora Mask", .entry_id = "zora_mask" },
    .{ .item_name = "Gerudo Mask", .entry_id = "gerudo_mask" },
    .{ .item_name = "Mask of Truth", .entry_id = "mask_of_truth" },
    .{ .item_name = "Pocket Egg", .entry_id = "pocket_egg" },
    .{ .item_name = "Pocket Cucco", .entry_id = "pocket_cucco" },
    .{ .item_name = "Cojiro", .entry_id = "cojiro" },
    .{ .item_name = "Odd Mushroom", .entry_id = "odd_mushroom" },
    .{ .item_name = "Odd Poultice", .entry_id = "odd_potion" },
    .{ .item_name = "Odd Potion", .entry_id = "odd_potion" },
    .{ .item_name = "Poacher's Saw", .entry_id = "poachers_saw" },
    .{ .item_name = "Broken Goron Sword", .entry_id = "broken_sword" },
    .{ .item_name = "Broken Goron's Sword", .entry_id = "broken_sword" },
    .{ .item_name = "Prescription", .entry_id = "prescription" },
    .{ .item_name = "Eyeball Frog", .entry_id = "eyeball_frog" },
    .{ .item_name = "Specialty Eye Drops", .entry_id = "eye_drops" },
    .{ .item_name = "Eye Drops", .entry_id = "eye_drops" },
    .{ .item_name = "Biggoron Receipt", .entry_id = "claim_check" },
    .{ .item_name = "Claim Check", .entry_id = "claim_check" },
    .{ .item_name = "Zora's Sapphire", .entry_id = "zora_sapphire" },
    .{ .item_name = "Piece of Heart", .entry_id = "heart_pieces" },
    .{ .item_name = "Token", .entry_id = "skulltula_tokens" },
    .{ .item_name = "Gold Skulltula Token", .entry_id = "skulltula_tokens" },
};

/// The tracker entry an item of the spoiler log steps up, or null (rupees, hearts, ammo...): a song, stone or
/// medallion by its own name, a bottle (any item named "...Bottle..."), a dungeon's keys, boss key, map or compass
/// by its dungeon, and the rest by `item_tracker_names`.
pub fn trackerEntryForItem(item_name: []const u8) ?usize {
    for (item_tracker_names) |pair| {
        if (std.mem.eql(u8, pair.item_name, item_name)) return trackerEntryIndex(pair.entry_id);
    }
    for (tracker_entries, 0..) |entry, entry_index| {
        if (entry.group != .songs and entry.group != .spiritual_stones_and_medallions) continue;
        if (std.mem.eql(u8, entry.label, item_name)) return entry_index;
    }
    if (std.mem.indexOf(u8, item_name, "Bottle") != null) return trackerEntryIndex("bottles");
    inline for (logic.key_dungeons) |dungeon| {
        if (isDungeonItem(item_name, "Small Key (", dungeon.folder, dungeon.name) or isDungeonItem(item_name, "Key Ring (", dungeon.folder, dungeon.name)) {
            return trackerEntryIndex("small_keys_" ++ dungeon.folder);
        }
        if (isDungeonItem(item_name, "Boss Key (", dungeon.folder, dungeon.name)) return trackerEntryIndex("boss_key_" ++ dungeon.folder);
    }
    inline for (logic.map_dungeons) |dungeon| {
        if (isDungeonItem(item_name, "Map (", dungeon.folder, dungeon.name)) return trackerEntryIndex("map_" ++ dungeon.folder);
        if (isDungeonItem(item_name, "Compass (", dungeon.folder, dungeon.name)) return trackerEntryIndex("compass_" ++ dungeon.folder);
    }
    return null;
}

// ------------------------------------------------------------------------------------------------ the checklist

pub const SeedChecklist = struct {
    /// owns every string and slice below
    arena: std.heap.ArenaAllocator,
    /// the seed's folder (checklist.toml is written there)
    seed_folder: []const u8,
    /// the seed number from spoiler.json ("" if it has none)
    seed_number: []const u8,
    /// sorted by area (hint order), then by name (numbers in names counted as numbers)
    checks: []Check,
    areas: []AreaGroup,
    /// per tracker entry: how far it is clicked up (0 = none)
    tracker_levels: [tracker_entry_count]u8 = @splat(0),
    /// per tracker entry: the highest level (tiers' count, or the count for this seed)
    tracker_max: [tracker_entry_count]u8 = @splat(1),
    /// per tracker entry: small keys that this seed gives as one key ring (a toggle)
    tracker_is_key_ring: [tracker_entry_count]bool = @splat(false),
    /// the player's notes (hints, barren areas, what the Rainbow Bridge needs...), in the arena's child allocator
    notes: std.ArrayList(u8) = .empty,
    /// Track save: the tab follows the game's save (kept in checklist.toml). On for a new seed: the player turns it
    /// off, and that choice is kept.
    track_save: bool = true,

    pub fn deinit(self: *SeedChecklist) void {
        self.notes.deinit(self.arena.child_allocator);
        self.arena.deinit();
    }

    /// Replaces the notes with `text` (copied).
    pub fn setNotes(self: *SeedChecklist, text: []const u8) error{OutOfMemory}!void {
        self.notes.clearRetainingCapacity();
        try self.notes.appendSlice(self.arena.child_allocator, text);
    }

    /// Reads `seed_folder`/spoiler.json. `location_areas` (from the scanned game) sorts the checks into areas; null
    /// sorts them by name only. Nothing is marked done yet: `applySavedProgress` does that.
    pub fn loadFromSeedFolder(gpa: Allocator, fs: fsmod.Fs, seed_folder: []const u8, location_areas: ?*const LocationAreas) LoadError!SeedChecklist {
        const spoiler_path = try fsmod.join(gpa, &.{ seed_folder, spoiler_file_name });
        defer gpa.free(spoiler_path);
        const spoiler_text = fs.readAll(gpa, spoiler_path) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.SpoilerMissing,
        };
        defer gpa.free(spoiler_text);
        return fromSpoilerText(gpa, spoiler_text, seed_folder, location_areas);
    }

    /// The checklist of a spoiler.json's text (copied: the checklist owns all it holds, in its own arena of `gpa`).
    pub fn fromSpoilerText(gpa: Allocator, spoiler_text_to_copy: []const u8, seed_folder: []const u8, location_areas: ?*const LocationAreas) LoadError!SeedChecklist {
        // why: the arena is moved into the returned checklist, so nothing may be allocated in it after that
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        // the parsed strings may point into the text, so it lives in the arena too
        const spoiler_text = try a.dupe(u8, spoiler_text_to_copy);
        const seed_folder_copy = try a.dupe(u8, seed_folder);
        const root = std.json.parseFromSliceLeaky(std.json.Value, a, spoiler_text, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.SpoilerUnreadable,
        };
        if (root != .object) return error.SpoilerUnreadable;
        const locations_value = root.object.get("locations") orelse return error.SpoilerUnreadable;
        if (locations_value != .object) return error.SpoilerUnreadable;
        const seed_number: []const u8 = if (root.object.get("seed")) |seed| switch (seed) {
            .string => |text| text,
            else => "",
        } else "";

        // each check with the area it goes under
        const SortableCheck = struct { location_name: []const u8, item_name: []const u8, area_rank: usize, area_display_name: []const u8 };
        var sortable: std.ArrayList(SortableCheck) = .empty;
        var location_iterator = locations_value.object.iterator();
        while (location_iterator.next()) |entry| {
            const item_name: []const u8 = switch (entry.value_ptr.*) {
                .string => |text| text,
                else => continue,
            };
            const location_name = entry.key_ptr.*;
            const area_key: ?[]const u8 = blk: {
                if (location_areas) |areas| if (areas.get(location_name)) |key| break :blk key;
                break :blk hints.areaOfLocationName(location_name);
            };
            try sortable.append(a, .{
                .location_name = location_name,
                .item_name = item_name,
                .area_rank = if (area_key) |key| hints.areaRank(key) else std.math.maxInt(usize),
                .area_display_name = if (area_key) |key| try areaDisplayName(a, key) else "Other checks",
            });
        }
        std.mem.sort(SortableCheck, sortable.items, {}, struct {
            fn before(_: void, x: SortableCheck, y: SortableCheck) bool {
                if (x.area_rank != y.area_rank) return x.area_rank < y.area_rank;
                // two area keys can share a rank only when both are unknown to the table: keep them apart by name
                const area_order = std.mem.order(u8, x.area_display_name, y.area_display_name);
                if (area_order != .eq) return area_order == .lt;
                return naturalOrder(x.location_name, y.location_name) == .lt;
            }
        }.before);

        // the area groups: consecutive checks with the same display name (two area keys can have one name, such as
        // Ganon's Castle's two folders; their ranks are next to each other)
        const checks = try a.alloc(Check, sortable.items.len);
        var areas: std.ArrayList(AreaGroup) = .empty;
        for (sortable.items, 0..) |item, i| {
            const same_area = areas.items.len > 0 and std.mem.eql(u8, areas.items[areas.items.len - 1].display_name, item.area_display_name);
            if (!same_area) try areas.append(a, .{ .display_name = item.area_display_name, .check_start = i, .check_count = 0 });
            areas.items[areas.items.len - 1].check_count += 1;
            checks[i] = .{ .location_name = item.location_name, .item_name = item.item_name, .area_index = areas.items.len - 1 };
        }

        var checklist = SeedChecklist{
            .arena = arena,
            .seed_folder = seed_folder_copy,
            .seed_number = seed_number,
            .checks = checks,
            .areas = areas.items,
        };
        checklist.countTrackerMaximums();
        return checklist;
    }

    /// The highest level of each tracker entry for this seed: tiers count their names; small keys are the seed's
    /// key ring (a toggle) or its small keys, else the dungeon's own number.
    fn countTrackerMaximums(self: *SeedChecklist) void {
        for (tracker_entries, 0..) |entry, entry_index| {
            switch (entry.kind) {
                .tiers => |tier_names| self.tracker_max[entry_index] = @intCast(tier_names.len),
                .count => |default_count| {
                    self.tracker_max[entry_index] = default_count;
                    if (std.mem.eql(u8, entry.id, "heart_pieces")) {
                        // the seed's own number of Pieces of Heart, when its spoiler log has any
                        var heart_piece_count: usize = 0;
                        for (self.checks) |check| {
                            if (trackerEntryForItem(check.item_name) == entry_index) heart_piece_count += 1;
                        }
                        if (heart_piece_count > 0) self.tracker_max[entry_index] = @intCast(@min(heart_piece_count, std.math.maxInt(u8)));
                        continue;
                    }
                    const dungeon_index = entry.key_dungeon orelse continue;
                    const dungeon = logic.key_dungeons[dungeon_index];
                    var small_key_count: usize = 0;
                    for (self.checks) |check| {
                        if (isDungeonItem(check.item_name, "Key Ring (", dungeon.folder, dungeon.name)) self.tracker_is_key_ring[entry_index] = true;
                        if (isDungeonItem(check.item_name, "Small Key (", dungeon.folder, dungeon.name)) small_key_count += 1;
                    }
                    if (self.tracker_is_key_ring[entry_index]) {
                        self.tracker_max[entry_index] = 1;
                    } else if (small_key_count > 0) {
                        self.tracker_max[entry_index] = @intCast(@min(small_key_count, std.math.maxInt(u8)));
                    }
                },
            }
        }
    }

    // -------------------------------------------------------------------------------------------- changes

    /// Marks check `check_index` done, or not done again.
    pub fn toggleCheck(self: *SeedChecklist, check_index: usize) void {
        const check = &self.checks[check_index];
        check.done = !check.done;
        const area = &self.areas[check.area_index];
        if (check.done) area.done_count += 1 else area.done_count -= 1;
    }

    /// A check double-clicked in the tab: marks it done (or not done again) and steps the tracker entry of its item up
    /// (or down) by one, without wrapping. Returns that tracker entry, or null when the item has none.
    pub fn toggleCheckAndTrackItem(self: *SeedChecklist, check_index: usize) ?usize {
        self.toggleCheck(check_index);
        const check = self.checks[check_index];
        const entry_index = trackerEntryForItem(check.item_name) orelse return null;
        const level = &self.tracker_levels[entry_index];
        if (check.done) {
            if (level.* < self.tracker_max[entry_index]) level.* += 1;
        } else {
            if (level.* > 0) level.* -= 1;
        }
        return entry_index;
    }

    /// A left click on tracker entry `entry_index`: the next tier or one more, and back to none after the last.
    pub fn stepTracker(self: *SeedChecklist, entry_index: usize) void {
        const level = &self.tracker_levels[entry_index];
        level.* = if (level.* >= self.tracker_max[entry_index]) 0 else level.* + 1;
    }

    /// A right click on tracker entry `entry_index`: the tier before or one less; none stays none (a right click
    /// never jumps to the last tier, so a stray click can't mark an item found).
    pub fn stepTrackerBack(self: *SeedChecklist, entry_index: usize) void {
        const level = &self.tracker_levels[entry_index];
        if (level.* > 0) level.* -= 1;
    }

    /// Track save: marks what the game's save says the player has done and owns. A check is marked done when the
    /// save shows it (`saveShowsCheckDone`: a ground item taken, a Gold Skulltula killed, a chest opened, an NPC's
    /// gift or a minigame's prize given); `check_object_keys` (check name -> the actor hashes of its placed object,
    /// from the scanned game) is needed for the ground items, Skulltulas and chests. A newly marked check steps up
    /// its item where the save can't count it (bottles) or can't overshoot (an item of one tier). Tracker entries go
    /// up to what the save's flags say. Nothing is ever unmarked or lowered: a check or item the save doesn't know
    /// (a shop item, some minigames) keeps what the player marked by hand. Returns how many checks were newly marked.
    pub fn applyGameSave(self: *SeedChecklist, save: *const gamesave.GameSave, check_object_keys: ?*const CheckObjectKeys) usize {
        var newly_done: usize = 0;
        for (self.checks, 0..) |check, check_index| {
            if (check.done) continue;
            const object_keys: []const u64 = if (check_object_keys) |known| known.get(check.location_name) orelse &.{} else &.{};
            if (!saveShowsCheckDone(save, check.location_name, object_keys) and !self.saveOwnsPotItemThereIsOneOf(save, check)) continue;
            self.toggleCheck(check_index);
            newly_done += 1;
            self.stepTrackerForCheckMarkedBySave(check.item_name);
        }
        for (tracker_entries, 0..) |entry, entry_index| {
            const level = &self.tracker_levels[entry_index];
            const save_level = saveLevelOf(entry, save, self.tracker_is_key_ring[entry_index]);
            level.* = @max(level.*, @min(save_level, self.tracker_max[entry_index]));
        }
        return newly_done;
    }

    /// Potsanity: is pot check `check` done because the save owns its item, there being one of it in the seed? Why: a
    /// pot holding such an item comes back on entering its area again (generator gamedata.changePotKeyResets), so its
    /// own save key, cleared then, may never show it in a save (any other pot's item lies in its place, saved for good
    /// under the pot's key, which saveShowsCheckDone reads). Only an item of one tier with an IsGet flag (the
    /// generator's rule for the pots that wait for their item is stricter: patches.potOwnedOnceFlag).
    fn saveOwnsPotItemThereIsOneOf(self: *const SeedChecklist, save: *const gamesave.GameSave, check: Check) bool {
        if (!isPotLocationName(check.location_name)) return false;
        const entry_index = trackerEntryForItem(check.item_name) orelse return false;
        const entry = tracker_entries[entry_index];
        const is_single_tier = switch (entry.kind) {
            .tiers => |tier_names| tier_names.len == 1,
            .count => false,
        };
        if (!is_single_tier or entry.save_count_flag != null) return false;
        var copies_in_seed: usize = 0;
        for (self.checks) |other_check| {
            if (std.mem.eql(u8, other_check.item_name, check.item_name)) copies_in_seed += 1;
        }
        if (copies_in_seed != 1) return false;
        return saveLevelOf(entry, save, false) >= 1;
    }

    /// A check Track save just marked done: its item's tracker entry one up, when that can't count wrong. Why only
    /// these: an entry of one tier can't go past owned, and the bottles have no count in the save. An entry with
    /// tiers the save does know (Hookshot, then Longshot) is left to the save's flags, so an item the save already
    /// shows isn't counted a second time.
    fn stepTrackerForCheckMarkedBySave(self: *SeedChecklist, item_name: []const u8) void {
        const entry_index = trackerEntryForItem(item_name) orelse return;
        const entry = tracker_entries[entry_index];
        const counted_by_checks = switch (entry.kind) {
            .tiers => |tier_names| tier_names.len == 1,
            .count => entry.save_count_flag == null and entry.key_dungeon == null,
        };
        if (!counted_by_checks) return;
        const level = &self.tracker_levels[entry_index];
        if (level.* < self.tracker_max[entry_index]) level.* += 1;
    }

    /// Hides area `area_index`'s checks in the tab, or shows them again.
    pub fn toggleAreaCollapsed(self: *SeedChecklist, area_index: usize) void {
        self.areas[area_index].collapsed = !self.areas[area_index].collapsed;
    }

    /// Collapse All (true) and Expand All (false).
    pub fn setAllAreasCollapsed(self: *SeedChecklist, collapsed: bool) void {
        for (self.areas) |*area| area.collapsed = collapsed;
    }

    pub fn doneCount(self: *const SeedChecklist) usize {
        var count: usize = 0;
        for (self.areas) |area| count += area.done_count;
        return count;
    }

    /// What tracker entry `entry_index`'s button says now ("Longshot", "Keys 2/5", "Bottles 0/4"). In `allocator`.
    pub fn trackerText(self: *const SeedChecklist, allocator: Allocator, entry_index: usize) error{OutOfMemory}![]u8 {
        return trackerTextFor(allocator, entry_index, self.tracker_levels[entry_index], self.tracker_max[entry_index], self.tracker_is_key_ring[entry_index]);
    }

    // -------------------------------------------------------------------------------------- checklist.toml

    /// checklist.toml's text: the checks marked done, the collapsed areas, the notes and every tracker entry's level.
    /// In `allocator`.
    pub fn progressText(self: *const SeedChecklist, allocator: Allocator) error{OutOfMemory}!String {
        var text = String.init(allocator);
        errdefer text.deinit();
        try text.append("# The Checklist tab of Goggles of Truth: what you have marked in this seed.\n");
        try text.append("# The window writes this file on every change; delete it to start the checklist over.\n\n");
        try text.append("seed = ");
        try appendQuoted(&text, self.seed_number);
        try text.append("\n\n[checks]\n# the checks marked done (double-click a check in the tab)\ndone = [\n");
        for (self.checks) |check| {
            if (!check.done) continue;
            try text.append("    ");
            try appendQuoted(&text, check.location_name);
            try text.append(",\n");
        }
        try text.append("]\n\n[areas]\n# the areas collapsed in the tab (double-click an area's heading)\ncollapsed = [\n");
        for (self.areas) |area| {
            if (!area.collapsed) continue;
            try text.append("    ");
            try appendQuoted(&text, area.display_name);
            try text.append(",\n");
        }
        try text.append("]\n\n[save]\n# Track save: follow the game's save (the toggle on the tab)\ntrack = ");
        try text.append(if (self.track_save) "true" else "false");
        try text.append("\n\n[notes]\n# the Notes box, one string per line\nlines = [\n");
        var note_lines = std.mem.splitScalar(u8, self.notes.items, '\n');
        while (note_lines.next()) |line| {
            if (note_lines.peek() == null and line.len == 0) break;
            try text.append("    ");
            try appendQuoted(&text, std.mem.trimEnd(u8, line, "\r"));
            try text.append(",\n");
        }
        try text.append("]\n\n[tracker]\n# how far each tracker button is clicked up (0 = not found yet)\n");
        for (tracker_entries, 0..) |entry, entry_index| {
            try text.appendFmt("{s} = {d}\n", .{ entry.id, self.tracker_levels[entry_index] });
        }
        return text;
    }

    /// Marks what checklist.toml's `text` says (checks and tracker entries this seed doesn't have are left out).
    /// Error.Syntax when it isn't TOML; nothing is changed then.
    pub fn applySavedProgress(self: *SeedChecklist, scratch: Allocator, text: []const u8) toml.TomlError!void {
        const document = try toml.parse(scratch, text, null);
        if (document.table("checks")) |checks_table| {
            if (checks_table.get("done")) |done_value| if (done_value == .array) {
                var done_names = std.StringHashMapUnmanaged(void).empty;
                for (done_value.array) |name_value| if (name_value == .string) try done_names.put(scratch, name_value.string, {});
                for (self.checks, 0..) |check, check_index| {
                    if (!check.done and done_names.contains(check.location_name)) self.toggleCheck(check_index);
                }
            };
        }
        if (document.table("areas")) |areas_table| {
            if (areas_table.get("collapsed")) |collapsed_value| if (collapsed_value == .array) {
                for (self.areas) |*area| {
                    area.collapsed = false;
                    for (collapsed_value.array) |name_value| {
                        if (name_value == .string and std.mem.eql(u8, name_value.string, area.display_name)) area.collapsed = true;
                    }
                }
            };
        }
        if (document.table("save")) |save_table| {
            if (save_table.get("track")) |track_value| if (track_value == .bool) {
                self.track_save = track_value.bool;
            };
        }
        if (document.table("notes")) |notes_table| {
            if (notes_table.get("lines")) |lines_value| if (lines_value == .array) {
                var joined: std.ArrayList(u8) = .empty;
                for (lines_value.array, 0..) |line_value, line_index| {
                    if (line_value != .string) continue;
                    if (line_index > 0) try joined.append(scratch, '\n');
                    try joined.appendSlice(scratch, line_value.string);
                }
                try self.setNotes(joined.items);
            };
        }
        if (document.table("tracker")) |tracker_table| {
            for (tracker_table.entries.items) |entry| {
                const entry_index = trackerEntryIndex(entry.key) orelse continue;
                const level = switch (entry.value) {
                    .int => |number| number,
                    else => continue,
                };
                self.tracker_levels[entry_index] = @intCast(std.math.clamp(level, 0, self.tracker_max[entry_index]));
            }
        }
    }

    /// Reads `seed_folder`/checklist.toml if there is one. False when it exists but couldn't be read.
    pub fn loadProgress(self: *SeedChecklist, fs: fsmod.Fs) error{OutOfMemory}!bool {
        var scratch = std.heap.ArenaAllocator.init(self.arena.child_allocator);
        defer scratch.deinit();
        const s = scratch.allocator();
        const path = try fsmod.join(s, &.{ self.seed_folder, progress_file_name });
        if (!fs.isFile(path)) return true;
        const text = fs.readAll(s, path) catch return false;
        self.applySavedProgress(s, text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Syntax => return false,
        };
        return true;
    }

    /// Writes `seed_folder`/checklist.toml as `writer`. The file system's error when it couldn't be written.
    pub fn saveProgress(self: *const SeedChecklist, fs: fsmod.Fs, writer: ProgressWriter) (fsmod.FsError || error{OutOfMemory})!void {
        var scratch = std.heap.ArenaAllocator.init(self.arena.child_allocator);
        defer scratch.deinit();
        const s = scratch.allocator();
        var text = try self.progressText(s);
        const path = try fsmod.join(s, &.{ self.seed_folder, progress_file_name });
        try fs.writeAtomicThrough(s, path, text.slice(), writer.temporarySuffix());
    }
};

/// Who writes checklist.toml: the window's Checklist tab or the in-game overlay, often at the same moment (both
/// follow the same game save). Each writes through its own temporary file, so neither can move the other's
/// half-written file into place (a half file read back started the checklist over).
pub const ProgressWriter = enum {
    window,
    overlay,

    pub fn temporarySuffix(self: ProgressWriter) []const u8 {
        return switch (self) {
            .window => ".window.tmp",
            .overlay => ".overlay.tmp",
        };
    }
};

/// Check name -> the actor hashes of the check's placed object in the stages (from the scanned game).
pub const CheckObjectKeys = std.StringHashMapUnmanaged([]const u64);

/// Does the save show check `location_name` done? Its placed object (`object_keys`, actor hashes) is gone for good
/// (a ground item taken, a Gold Skulltula killed), or is a chest whose opened flag is set, or the check is a gift
/// whose done flag is set (EventLocation.done_flags: an NPC's gift, a minigame's prize, a Business Scrub's sale).
pub fn saveShowsCheckDone(save: *const gamesave.GameSave, location_name: []const u8, object_keys: []const u64) bool {
    for (object_keys) |key| {
        if (save.objectRemoved(key)) return true;
        var flag_name_buffer: [chest_opened_flag_buffer_len]u8 = undefined;
        if (save.flag(chestOpenedFlagName(&flag_name_buffer, key))) return true;
    }
    for (eventDoneFlags(location_name)) |flag_name| {
        if (save.flag(flag_name)) return true;
    }
    return false;
}

/// Is `location_name` a pot's check (Potsanity)? The game scan names them "<area> Pot <n>", "<area> Child Pot <n>"
/// and "<area> Adult Pot <n>" (game/world.zig potLabel), or without the number when the area has one.
fn isPotLocationName(location_name: []const u8) bool {
    var words = std.mem.tokenizeScalar(u8, location_name, ' ');
    while (words.next()) |word| {
        if (std.mem.eql(u8, word, "Pot")) {
            const rest = words.rest();
            const number_follows = rest.len > 0 and std.ascii.isDigit(rest[0]) and std.mem.indexOfScalar(u8, rest, ' ') == null;
            if (rest.len == 0 or number_follows) return true;
        }
    }
    return false;
}

/// The prefix plus the longest u64 in decimal (20 digits) fits with room to spare.
const chest_opened_flag_prefix = "IsTreasureBoxOpen.";
const chest_opened_flag_buffer_len = chest_opened_flag_prefix.len + 20;

/// The Bool flag the game sets when the chest with actor hash `actor_hash` is opened: "IsTreasureBoxOpen." and the
/// hash in decimal (found by the hashes of the game's flag table: all 178 chests of the game have one, and a
/// Longshot save had exactly the opened chests' flags set). Written into `buffer`.
pub fn chestOpenedFlagName(buffer: *[chest_opened_flag_buffer_len]u8, actor_hash: u64) []const u8 {
    // why unreachable: the buffer holds the prefix and 20 digits, and no u64 has more than 20 decimal digits
    return std.fmt.bufPrint(buffer, chest_opened_flag_prefix ++ "{d}", .{actor_hash}) catch unreachable;
}

/// The flags that show gift check `location_name` done (event_locations.zig), or none. A Dampe's dig spot check
/// (Shuffle Dampe's Dig Spots) is done once its dug flag is set.
fn eventDoneFlags(location_name: []const u8) []const []const u8 {
    for (event_locations) |event_location| {
        if (std.mem.eql(u8, event_location.name, location_name)) return event_location.done_flags;
    }
    if (event_locations_mod.dampeDigSpotNamed(location_name)) |spot| return (&spot.dug_flag)[0..1];
    return &.{};
}

/// The level the save's flags give tracker entry `entry`: its Int count, or the highest tier whose flag is set
/// (small keys given as a key ring: the ring's flag).
fn saveLevelOf(entry: TrackerEntry, save: *const gamesave.GameSave, is_key_ring: bool) u8 {
    if (entry.save_count_flag) |count_flag| if (!is_key_ring) {
        const count = save.number(count_flag) orelse 0;
        return @intCast(@min(count, std.math.maxInt(u8)));
    };
    var level: u8 = 0;
    for (entry.save_tier_flags, 1..) |alternatives, tier| {
        var names = std.mem.splitScalar(u8, alternatives, '|');
        while (names.next()) |flag_name| {
            if (save.flag(flag_name)) level = @intCast(tier);
        }
    }
    return level;
}

/// A tracker icon: the game icon's name (game/itemicons.zig) and whether its gray "not found yet" copy is meant.
pub const TrackerIcon = struct { name: []const u8, gray: bool };

/// The icon tracker entry `entry_index` shows at `level`: none yet is its empty icon (or its first tier's) in gray,
/// a tier is that tier's icon, a count its one icon. Null when the entry has no icon of the game.
pub fn trackerIconFor(entry_index: usize, level: u8) ?TrackerIcon {
    const entry = tracker_entries[entry_index];
    if (level == 0) {
        if (entry.empty_icon) |empty| return .{ .name = empty, .gray = true };
        return .{ .name = trackerIconName(entry, 1) orelse return null, .gray = true };
    }
    const tier: usize = switch (entry.kind) {
        .tiers => |tier_names| @min(level, tier_names.len),
        // a count with several icons shows them in turn: the first at 1, the second at 2... and again from the first
        .count => if (entry.icons.len > 1) (@as(usize, level) - 1) % entry.icons.len + 1 else 1,
    };
    return .{ .name = trackerIconName(entry, tier) orelse return null, .gray = false };
}

/// The game icon of tier `tier` (1 = the first) of `entry`: its own icon list, else the actor its save flag names
/// (IsGet.<actor>, the first of alternatives; PouchData.<actor>.StockNum for a count).
fn trackerIconName(entry: TrackerEntry, tier: usize) ?[]const u8 {
    if (tier == 0) return null;
    if (entry.icons.len > 0) return entry.icons[@min(tier, entry.icons.len) - 1];
    const is_get_prefix = "IsGet.";
    if (tier <= entry.save_tier_flags.len) {
        const alternatives = entry.save_tier_flags[tier - 1];
        const first = alternatives[0 .. std.mem.indexOfScalar(u8, alternatives, '|') orelse alternatives.len];
        if (std.mem.startsWith(u8, first, is_get_prefix)) return first[is_get_prefix.len..];
    }
    if (entry.save_count_flag) |count_flag| {
        const pouch_prefix = "PouchData.";
        const stock_suffix = ".StockNum";
        if (std.mem.startsWith(u8, count_flag, pouch_prefix) and std.mem.endsWith(u8, count_flag, stock_suffix)) {
            return count_flag[pouch_prefix.len .. count_flag.len - stock_suffix.len];
        }
    }
    return null;
}

/// The count a tracker icon shows in its corner (tokens, bottles, small keys), or null for an entry of tiers or a
/// key ring.
pub fn trackerCornerCount(entry_index: usize, level: u8, is_key_ring: bool) ?u8 {
    return switch (tracker_entries[entry_index].kind) {
        .tiers => null,
        .count => if (is_key_ring) null else level,
    };
}

/// What a tracker button says at `level` of `max`.
pub fn trackerTextFor(allocator: Allocator, entry_index: usize, level: u8, max: u8, is_key_ring: bool) error{OutOfMemory}![]u8 {
    const entry = tracker_entries[entry_index];
    return switch (entry.kind) {
        .tiers => |tier_names| if (level == 0)
            allocator.dupe(u8, entry.label)
        else
            std.fmt.allocPrint(allocator, "\u{2713} {s}", .{tier_names[@min(level, tier_names.len) - 1]}),
        .count => if (is_key_ring)
            (if (level == 0) allocator.dupe(u8, "Key Ring") else allocator.dupe(u8, "\u{2713} Key Ring"))
        else
            std.fmt.allocPrint(allocator, "{s} {d}/{d}", .{ entry.label, level, max }),
    };
}

/// A hint area's name for a heading: hints.areaName with a capital first letter ("the Lost Woods" -> "The Lost
/// Woods"). In `allocator`.
fn areaDisplayName(allocator: Allocator, area_key: []const u8) error{OutOfMemory}![]const u8 {
    const name = hints.areaName(area_key);
    const copy = try allocator.dupe(u8, name);
    if (copy.len > 0) copy[0] = std.ascii.toUpper(copy[0]);
    return copy;
}

/// Orders names with their numbers counted as numbers ("Chest 2" before "Chest 10").
fn naturalOrder(left: []const u8, right: []const u8) std.math.Order {
    var i: usize = 0;
    var j: usize = 0;
    while (i < left.len and j < right.len) {
        if (std.ascii.isDigit(left[i]) and std.ascii.isDigit(right[j])) {
            const left_start = i;
            const right_start = j;
            while (i < left.len and std.ascii.isDigit(left[i])) i += 1;
            while (j < right.len and std.ascii.isDigit(right[j])) j += 1;
            const left_digits = std.mem.trimStart(u8, left[left_start..i], "0");
            const right_digits = std.mem.trimStart(u8, right[right_start..j], "0");
            // more digits (without leading zeros) is the bigger number; the same count compares digit by digit
            if (left_digits.len != right_digits.len) return std.math.order(left_digits.len, right_digits.len);
            const digit_order = std.mem.order(u8, left_digits, right_digits);
            if (digit_order != .eq) return digit_order;
            continue;
        }
        if (left[i] != right[j]) return std.math.order(left[i], right[j]);
        i += 1;
        j += 1;
    }
    return std.math.order(left.len - i, right.len - j);
}

/// `value` as a TOML basic string.
fn appendQuoted(text: *String, value: []const u8) error{OutOfMemory}!void {
    try text.appendChar('"');
    for (value) |c| switch (c) {
        '"' => try text.append("\\\""),
        '\\' => try text.append("\\\\"),
        '\n' => try text.append("\\n"),
        '\t' => try text.append("\\t"),
        else => try text.appendChar(c),
    };
    try text.appendChar('"');
}

// ----------------------------------------------------------------------------------------------------- tests

const test_spoiler =
    \\{"seed": "TESTSEED", "locations": {
    \\  "KF Midos Top Left Chest": "Progressive Hookshot",
    \\  "Fire Temple Chest 10": "Small Key (Fire Temple)",
    \\  "Fire Temple Chest 2": "Small Key (Fire Temple)",
    \\  "Kokiri Forest Chest 6": "Key Ring (Forest Temple)",
    \\  "Some \"Quoted\" Check": "Green Rupee"
    \\}}
;

test "the spoiler's checks are grouped by hint area and sorted by name" {
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer checklist.deinit();
    try std.testing.expectEqualStrings("TESTSEED", checklist.seed_number);
    try std.testing.expectEqual(@as(usize, 5), checklist.checks.len);
    // Kokiri Forest (from "KF "), then the Fire Temple, then the checks whose names say nothing
    try std.testing.expectEqualStrings("Kokiri Forest", checklist.areas[0].display_name);
    try std.testing.expectEqualStrings("The Fire Temple", checklist.areas[1].display_name);
    try std.testing.expectEqualStrings("Other checks", checklist.areas[2].display_name);
    try std.testing.expectEqualStrings("Fire Temple Chest 2", checklist.checks[1].location_name);
    try std.testing.expectEqualStrings("Fire Temple Chest 10", checklist.checks[2].location_name);
}

test "the scanned game's areas come before the names'" {
    var areas = LocationAreas.empty;
    defer areas.deinit(std.testing.allocator);
    try areas.put(std.testing.allocator, "Kokiri Forest Chest 6", "KokiriForest");
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", &areas);
    defer checklist.deinit();
    try std.testing.expectEqualStrings("Kokiri Forest", checklist.areas[0].display_name);
    try std.testing.expectEqual(@as(usize, 2), checklist.areas[0].check_count);
}

test "small keys count the seed's keys, or become a key ring" {
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer checklist.deinit();
    const fire = trackerEntryIndex("small_keys_FireTemple").?;
    const forest = trackerEntryIndex("small_keys_ForestTemple").?;
    const water = trackerEntryIndex("small_keys_WaterTemple").?;
    try std.testing.expectEqual(@as(u8, 2), checklist.tracker_max[fire]);
    try std.testing.expect(checklist.tracker_is_key_ring[forest]);
    try std.testing.expectEqual(@as(u8, 1), checklist.tracker_max[forest]);
    // no Water Temple keys in the log: the dungeon's own number
    try std.testing.expectEqual(@as(u8, 6), checklist.tracker_max[water]);

    const hookshot = trackerEntryIndex("hookshot").?;
    checklist.stepTracker(hookshot);
    checklist.stepTracker(hookshot);
    const text = try checklist.trackerText(std.testing.allocator, hookshot);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("\u{2713} Longshot", text);
    checklist.stepTracker(hookshot);
    try std.testing.expectEqual(@as(u8, 0), checklist.tracker_levels[hookshot]);
}

test "checklist.toml keeps the checks and the tracker" {
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer checklist.deinit();
    checklist.toggleCheck(4);
    checklist.toggleCheck(1);
    try std.testing.expectEqual(@as(usize, 2), checklist.doneCount());
    const bottles = trackerEntryIndex("bottles").?;
    checklist.stepTracker(bottles);
    checklist.stepTracker(bottles);
    var text = try checklist.progressText(std.testing.allocator);
    defer text.deinit();

    var reloaded = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer reloaded.deinit();
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    try reloaded.applySavedProgress(scratch.allocator(), text.slice());
    for (checklist.checks, reloaded.checks) |before, after| try std.testing.expectEqual(before.done, after.done);
    try std.testing.expectEqual(@as(u8, 2), reloaded.tracker_levels[bottles]);
    try std.testing.expectEqualStrings("", reloaded.notes.items);
    try std.testing.expect(!reloaded.areas[0].collapsed);

    // a collapsed area is kept too
    checklist.toggleAreaCollapsed(1);
    var collapsed_text = try checklist.progressText(std.testing.allocator);
    defer collapsed_text.deinit();
    try reloaded.applySavedProgress(scratch.allocator(), collapsed_text.slice());
    try std.testing.expect(!reloaded.areas[0].collapsed);
    try std.testing.expect(reloaded.areas[1].collapsed);
    try std.testing.expectEqual(@as(usize, 1), reloaded.areas[reloaded.checks[1].area_index].done_count);
}

test "names with numbers sort as numbers" {
    try std.testing.expectEqual(std.math.Order.lt, naturalOrder("Chest 2", "Chest 10"));
    try std.testing.expectEqual(std.math.Order.gt, naturalOrder("Chest 10 (room 1)", "Chest 9"));
    try std.testing.expectEqual(std.math.Order.eq, naturalOrder("Chest", "Chest"));
    try std.testing.expectEqual(std.math.Order.lt, naturalOrder("Chest", "Chest 1"));
}

test "the notes are kept, line by line" {
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer checklist.deinit();
    try checklist.setNotes("Bridge: 6 medallions\nBarren: \"Fire Temple\"\n\nWotH: Kakariko");
    var text = try checklist.progressText(std.testing.allocator);
    defer text.deinit();
    var reloaded = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer reloaded.deinit();
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    try reloaded.applySavedProgress(scratch.allocator(), text.slice());
    try std.testing.expectEqualStrings(checklist.notes.items, reloaded.notes.items);
}

test "a done check steps up its item on the tracker, and undoing it steps it down" {
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer checklist.deinit();
    // checks[0] is "KF Midos Top Left Chest": Progressive Hookshot
    const hookshot = trackerEntryIndex("hookshot").?;
    try std.testing.expectEqual(@as(?usize, hookshot), checklist.toggleCheckAndTrackItem(0));
    try std.testing.expectEqual(@as(u8, 1), checklist.tracker_levels[hookshot]);
    _ = checklist.toggleCheckAndTrackItem(0);
    try std.testing.expectEqual(@as(u8, 0), checklist.tracker_levels[hookshot]);
    // a rupee steps nothing
    try std.testing.expectEqual(@as(?usize, null), checklist.toggleCheckAndTrackItem(4));
}

test "spoiler item names find their tracker entries" {
    const expected = [_]struct { item_name: []const u8, entry_id: []const u8 }{
        .{ .item_name = "Progressive Strength Upgrade", .entry_id = "strength" },
        .{ .item_name = "Empty Bottle", .entry_id = "bottles" },
        .{ .item_name = "Lon Lon Milk", .entry_id = "bottles" },
        .{ .item_name = "Saria's Song", .entry_id = "sarias_song" },
        .{ .item_name = "Zora Sapphire", .entry_id = "zora_sapphire" },
        .{ .item_name = "Light Medallion", .entry_id = "light_medallion" },
        .{ .item_name = "Small Key (Fire Temple)", .entry_id = "small_keys_FireTemple" },
        .{ .item_name = "Key Ring (Ganon's Castle)", .entry_id = "small_keys_InsideGanonCastle" },
        .{ .item_name = "Boss Key (Inside Ganondorf's Castle)", .entry_id = "boss_key_InsideGanonCastle" },
        .{ .item_name = "Map (Dodongo's Cavern)", .entry_id = "map_DodongoCavern" },
        .{ .item_name = "Compass (Ice Cavern)", .entry_id = "compass_IceCavern" },
        .{ .item_name = "Token", .entry_id = "skulltula_tokens" },
    };
    for (expected) |pair| try std.testing.expectEqual(trackerEntryIndex(pair.entry_id), trackerEntryForItem(pair.item_name));
    try std.testing.expectEqual(@as(?usize, null), trackerEntryForItem("Blue Rupee"));
}

test "Track save marks the checks and items the game's save holds" {
    const allocator = std.testing.allocator;
    const bytes = try gamesave.testSaveBytes(allocator);
    defer allocator.free(bytes);
    var save = try gamesave.GameSave.parse(allocator, bytes);
    defer save.deinit(allocator);

    var checklist = try SeedChecklist.fromSpoilerText(allocator, test_spoiler, "", null);
    defer checklist.deinit();
    // the rupee check's object is gone in the save; the chest's isn't
    var object_keys = CheckObjectKeys.empty;
    defer object_keys.deinit(allocator);
    try object_keys.put(allocator, "KF Midos Top Left Chest", &.{4349272251343787229});
    try object_keys.put(allocator, "Kokiri Forest Chest 6", &.{6618764049130440222});

    try std.testing.expectEqual(@as(usize, 1), checklist.applyGameSave(&save, &object_keys));
    for (checklist.checks) |check| {
        try std.testing.expectEqual(std.mem.eql(u8, check.location_name, "Kokiri Forest Chest 6"), check.done);
    }
    try std.testing.expectEqual(@as(u8, 1), checklist.tracker_levels[trackerEntryIndex("hookshot").?]);
    try std.testing.expectEqual(@as(u8, 7), checklist.tracker_levels[trackerEntryIndex("skulltula_tokens").?]);
    // nothing is lowered: a tier marked by hand above the save's stays
    checklist.tracker_levels[trackerEntryIndex("scale").?] = 2;
    _ = checklist.applyGameSave(&save, &object_keys);
    try std.testing.expectEqual(@as(u8, 2), checklist.tracker_levels[trackerEntryIndex("scale").?]);
    // done once is enough: applying the same save again marks nothing new
    try std.testing.expectEqual(@as(usize, 0), checklist.applyGameSave(&save, &object_keys));
}

test "Track save is kept in checklist.toml" {
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer checklist.deinit();
    // on for a new seed; switched off, it stays off
    try std.testing.expect(checklist.track_save);
    checklist.track_save = false;
    var text = try checklist.progressText(std.testing.allocator);
    defer text.deinit();
    var reloaded = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer reloaded.deinit();
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    try reloaded.applySavedProgress(scratch.allocator(), text.slice());
    try std.testing.expect(!reloaded.track_save);
}

test "a chest's opened flag is named the way the game's flag table has it" {
    var buffer: [chest_opened_flag_buffer_len]u8 = undefined;
    // Kokiri Forest Chest 4: its flag's hash in the game's GameDataList (set in a Longshot save once it was opened)
    const flag_name = chestOpenedFlagName(&buffer, 4555665598794293658);
    try std.testing.expectEqualStrings("IsTreasureBoxOpen.4555665598794293658", flag_name);
    try std.testing.expectEqual(@as(u32, 0xc8643846), @import("hash.zig").mm3(flag_name));
    // the longest hash still fits
    try std.testing.expectEqualStrings("IsTreasureBoxOpen.18446744073709551615", chestOpenedFlagName(&buffer, std.math.maxInt(u64)));
}

test "every spoiler item name points at a tracker entry that exists" {
    for (item_tracker_names) |pair| {
        if (trackerEntryIndex(pair.entry_id) == null) {
            std.debug.print("item_tracker_names: {s} -> {s}, which is no tracker entry\n", .{ pair.item_name, pair.entry_id });
            return error.TestUnexpectedResult;
        }
    }
    try std.testing.expectEqual(trackerEntryIndex("double_defense"), trackerEntryForItem("Gift of Halved Damage"));
    try std.testing.expectEqual(trackerEntryIndex("odd_potion"), trackerEntryForItem("Odd Poultice"));
    try std.testing.expectEqual(trackerEntryIndex("bunny_hood"), trackerEntryForItem("Bunny Hood"));
}

test "every gift's done flags are filled in, and every tracker id is used once" {
    for (event_locations) |event_location| {
        for (event_location.done_flags) |flag_name| try std.testing.expect(flag_name.len > 0);
    }
    for (tracker_entries, 0..) |entry, entry_index| {
        try std.testing.expectEqual(@as(?usize, entry_index), trackerEntryIndex(entry.id));
    }
}

test "Track save marks opened chests and given gifts, and counts the bottles they held" {
    const allocator = std.testing.allocator;
    const spoiler =
        \\{"seed": "GIFTS", "locations": {
        \\  "Kokiri Forest Chest 4": "Empty Bottle",
        \\  "Kokiri Forest Chest 5": "Lon Lon Milk",
        \\  "Kak Anju as Child": "Empty Bottle",
        \\  "LLR Talons Chickens": "Hover Boots"
        \\}}
    ;
    // Chest 4 opened, Anju's cuccos brought back; Chest 5 and Talon's game not done yet
    const bytes = try gamesave.testSaveBytesWithFlags(allocator, &.{ "IsTreasureBoxOpen.4555665598794293658", "MiniGame_CatchCucco_IsCompleted" });
    defer allocator.free(bytes);
    var save = try gamesave.GameSave.parse(allocator, bytes);
    defer save.deinit(allocator);

    var checklist = try SeedChecklist.fromSpoilerText(allocator, spoiler, "", null);
    defer checklist.deinit();
    var object_keys = CheckObjectKeys.empty;
    defer object_keys.deinit(allocator);
    try object_keys.put(allocator, "Kokiri Forest Chest 4", &.{4555665598794293658});
    try object_keys.put(allocator, "Kokiri Forest Chest 5", &.{12786193094758345086});

    try std.testing.expectEqual(@as(usize, 2), checklist.applyGameSave(&save, &object_keys));
    for (checklist.checks) |check| {
        const expected = std.mem.eql(u8, check.location_name, "Kokiri Forest Chest 4") or std.mem.eql(u8, check.location_name, "Kak Anju as Child");
        try std.testing.expectEqual(expected, check.done);
    }
    // two bottles from the two checks (the save itself can't count them)
    try std.testing.expectEqual(@as(u8, 2), checklist.tracker_levels[trackerEntryIndex("bottles").?]);
    // a gift's flag needs no scan
    var without_scan = try SeedChecklist.fromSpoilerText(allocator, spoiler, "", null);
    defer without_scan.deinit();
    try std.testing.expectEqual(@as(usize, 1), without_scan.applyGameSave(&save, null));
    try std.testing.expectEqual(@as(usize, 0), checklist.applyGameSave(&save, &object_keys));
}

test "Track save: a Dampe's dig spot by its dug flag, a pot by its own key" {
    const allocator = std.testing.allocator;
    const bytes = try gamesave.testSaveBytesWithFlags(allocator, &.{"Rando_DampeDig_Soil_C"});
    defer allocator.free(bytes);
    var save = try gamesave.GameSave.parse(allocator, bytes);
    defer save.deinit(allocator);
    try std.testing.expect(saveShowsCheckDone(&save, "Graveyard Dampe Dig Spot C", &.{}));
    try std.testing.expect(!saveShowsCheckDone(&save, "Graveyard Dampe Dig Spot D", &.{}));
    // the test save's removed objects hold 6618764049130440222: a broken pot holding an item
    try std.testing.expect(saveShowsCheckDone(&save, "Market Child Pot 3", &.{6618764049130440222}));
    try std.testing.expect(!saveShowsCheckDone(&save, "Market Child Pot 4", &.{6618764049130440222 ^ 2}));
}

test "every song steps up its own button, by the spoiler log's name and by the save's flag" {
    const songs = [_]struct { spoiler_name: []const u8, entry_id: []const u8, save_flag: []const u8 }{
        .{ .spoiler_name = "Zelda's Lullaby", .entry_id = "zeldas_lullaby", .save_flag = "IsGet.Item_Melody_ZeldaLullaby" },
        .{ .spoiler_name = "Epona's Song", .entry_id = "eponas_song", .save_flag = "IsGet.Item_Melody_EponaSong" },
        .{ .spoiler_name = "Saria's Song", .entry_id = "sarias_song", .save_flag = "IsGet.Item_Melody_SariaSong" },
        .{ .spoiler_name = "Sun's Song", .entry_id = "suns_song", .save_flag = "IsGet.Item_Melody_SunSong" },
        .{ .spoiler_name = "Song of Time", .entry_id = "song_of_time", .save_flag = "IsGet.Item_Melody_TimeSong" },
        .{ .spoiler_name = "Song of Storms", .entry_id = "song_of_storms", .save_flag = "IsGet.Item_Melody_StormSong" },
        .{ .spoiler_name = "Minuet of the Forest", .entry_id = "minuet_of_forest", .save_flag = "IsGet.Item_Melody_ForestMinuet" },
        .{ .spoiler_name = "Bolero of Fire", .entry_id = "bolero_of_fire", .save_flag = "IsGet.Item_Melody_FireBolero" },
        .{ .spoiler_name = "Serenade of Water", .entry_id = "serenade_of_water", .save_flag = "IsGet.Item_Melody_WaterSerenade" },
        .{ .spoiler_name = "Requiem of Spirit", .entry_id = "requiem_of_spirit", .save_flag = "IsGet.Item_Melody_SpiritRequiem" },
        .{ .spoiler_name = "Nocturne of Shadow", .entry_id = "nocturne_of_shadow", .save_flag = "IsGet.Item_Melody_ShadowNocturne" },
        .{ .spoiler_name = "Prelude of Light", .entry_id = "prelude_of_light", .save_flag = "IsGet.Item_Melody_LightPrelude" },
    };
    for (songs) |song| {
        const entry_index = trackerEntryIndex(song.entry_id).?;
        try std.testing.expectEqual(@as(?usize, entry_index), trackerEntryForItem(song.spoiler_name));
        try std.testing.expectEqualStrings(song.save_flag, tracker_entries[entry_index].save_tier_flags[0]);
    }
}

test "every tracker entry has a game icon for each tier, and none yet is gray" {
    for (tracker_entries, 0..) |entry, entry_index| {
        const empty = trackerIconFor(entry_index, 0) orelse {
            std.debug.print("tracker entry {s} has no icon\n", .{entry.id});
            return error.TestUnexpectedResult;
        };
        try std.testing.expect(empty.gray);
        const top: u8 = switch (entry.kind) {
            .tiers => |tier_names| @intCast(tier_names.len),
            .count => |count| count,
        };
        for (1..@as(usize, top) + 1) |level| try std.testing.expect(!trackerIconFor(entry_index, @intCast(level)).?.gray);
    }
    const bomb_bag = trackerEntryIndex("bomb_bag").?;
    try std.testing.expectEqualStrings("Item_Bomb", trackerIconFor(bomb_bag, 0).?.name);
    try std.testing.expectEqualStrings("Item_BombBag_Small", trackerIconFor(bomb_bag, 1).?.name);
    try std.testing.expectEqualStrings("Item_BombBag_Large", trackerIconFor(bomb_bag, 3).?.name);
    try std.testing.expectEqualStrings("Item_Token_Gold", trackerIconFor(trackerEntryIndex("skulltula_tokens").?, 5).?.name);
    try std.testing.expectEqualStrings("OcarinaMelodyIcon_12", trackerIconFor(trackerEntryIndex("prelude_of_light").?, 1).?.name);
}

test "a right click steps back a tier and stops at none" {
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer checklist.deinit();
    const hookshot = trackerEntryIndex("hookshot").?;
    checklist.stepTracker(hookshot);
    checklist.stepTracker(hookshot);
    checklist.stepTrackerBack(hookshot);
    try std.testing.expectEqual(@as(u8, 1), checklist.tracker_levels[hookshot]);
    checklist.stepTrackerBack(hookshot);
    checklist.stepTrackerBack(hookshot);
    try std.testing.expectEqual(@as(u8, 0), checklist.tracker_levels[hookshot]);
}

test "the Piece of Heart icon fills a heart a quarter at a time, up to the seed's own count" {
    const hearts = trackerEntryIndex("heart_pieces").?;
    try std.testing.expectEqualStrings("CollectHeartPiece_03", trackerIconFor(hearts, 0).?.name);
    try std.testing.expectEqualStrings("CollectHeartPiece_00", trackerIconFor(hearts, 1).?.name);
    try std.testing.expectEqualStrings("CollectHeartPiece_02", trackerIconFor(hearts, 3).?.name);
    try std.testing.expectEqualStrings("CollectHeartBase_00", trackerIconFor(hearts, 4).?.name);
    try std.testing.expectEqualStrings("CollectHeartPiece_00", trackerIconFor(hearts, 5).?.name);
    try std.testing.expectEqual(@as(?u8, 5), trackerCornerCount(hearts, 5, false));

    const spoiler =
        \\{"seed": "HEARTS", "locations": {
        \\  "Kokiri Forest Chest 3": "Piece of Heart",
        \\  "Kokiri Forest Freestanding Rupee 3": "Piece of Heart",
        \\  "LW Skull Kid": "Blue Rupee"
        \\}}
    ;
    var checklist = try SeedChecklist.fromSpoilerText(std.testing.allocator, spoiler, "", null);
    defer checklist.deinit();
    try std.testing.expectEqual(@as(u8, 2), checklist.tracker_max[hearts]);
    // a done check holding one counts it
    for (checklist.checks, 0..) |check, check_index| {
        if (std.mem.eql(u8, check.location_name, "Kokiri Forest Chest 3")) _ = checklist.toggleCheckAndTrackItem(check_index);
    }
    try std.testing.expectEqual(@as(u8, 1), checklist.tracker_levels[hearts]);
}

test "Track save: a pot holding an item there is one of is done once the item is owned" {
    const allocator = std.testing.allocator;
    const spoiler =
        \\{"seed": "POTS", "locations": {
        \\  "Market Child Pot 3": "Hover Boots",
        \\  "Market Child Pot 4": "Mirror Shield",
        \\  "Market Child Pot 5": "Fire Arrow",
        \\  "Kokiri Forest Chest 4": "Fire Arrow",
        \\  "LLR Talons Chickens": "Iron Boots"
        \\}}
    ;
    // owned: the Hover Boots (in one pot), the Fire Arrows (in a pot and a chest), the Iron Boots (not in a pot)
    const bytes = try gamesave.testSaveBytesWithFlags(allocator, &.{ "IsGet.Armor_Adult_HoverBoot", "IsGet.Item_Arrow_Fire", "IsGet.Armor_Adult_HeavyBoot" });
    defer allocator.free(bytes);
    var save = try gamesave.GameSave.parse(allocator, bytes);
    defer save.deinit(allocator);

    var checklist = try SeedChecklist.fromSpoilerText(allocator, spoiler, "", null);
    defer checklist.deinit();
    try std.testing.expectEqual(@as(usize, 1), checklist.applyGameSave(&save, null));
    for (checklist.checks) |check| {
        try std.testing.expectEqual(std.mem.eql(u8, check.location_name, "Market Child Pot 3"), check.done);
    }
}

test "pot check names" {
    try std.testing.expect(isPotLocationName("Market Child Pot 3"));
    try std.testing.expect(isPotLocationName("Kak Adult Pot 12"));
    try std.testing.expect(isPotLocationName("Deku Tree Pot"));
    try std.testing.expect(!isPotLocationName("Kak Potion Shop Item 1"));
    try std.testing.expect(!isPotLocationName("Market Pot House Chest"));
}

/// One writer of the test below: writes checklist.toml `rounds` times as `writer`.
fn writeProgressRepeatedly(checklist: *const SeedChecklist, fs: fsmod.Fs, writer: ProgressWriter, rounds: usize, failed_writes: *std.atomic.Value(usize)) void {
    for (0..rounds) |_| {
        checklist.saveProgress(fs, writer) catch {
            _ = failed_writes.fetchAdd(1, .monotonic);
        };
    }
}

test "checklist.toml written by the window and the overlay at the same moment is never read half-written" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const seed_folder = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const fs = fsmod.Fs.init(std.testing.io);
    const spoiler =
        \\{"seed": "BOTH", "locations": {"KF Midos Top Left Chest": "Hover Boots", "Song from Saria": "Bow",
        \\ "Market Child Pot 3": "Mirror Shield", "LLR Talons Chickens": "Iron Boots"}}
    ;
    // the page allocator: both writers' scratch arenas come from it at once
    var window_checklist = try SeedChecklist.fromSpoilerText(std.heap.page_allocator, spoiler, seed_folder, null);
    defer window_checklist.deinit();
    var overlay_checklist = try SeedChecklist.fromSpoilerText(std.heap.page_allocator, spoiler, seed_folder, null);
    defer overlay_checklist.deinit();
    _ = window_checklist.toggleCheckAndTrackItem(0);
    _ = overlay_checklist.toggleCheckAndTrackItem(1);
    var long_note: std.ArrayList(u8) = .empty;
    for (0..200) |_| try long_note.appendSlice(a, "a long note so the file is written in more than one piece\n");
    try overlay_checklist.setNotes(long_note.items);

    const rounds = 150;
    var failed_writes = std.atomic.Value(usize).init(0);
    const window_thread = try std.Thread.spawn(.{}, writeProgressRepeatedly, .{ &window_checklist, fs, ProgressWriter.window, rounds, &failed_writes });
    const overlay_thread = try std.Thread.spawn(.{}, writeProgressRepeatedly, .{ &overlay_checklist, fs, ProgressWriter.overlay, rounds, &failed_writes });
    const path = try fsmod.join(a, &.{ seed_folder, progress_file_name });
    var whole_reads: usize = 0;
    var half_reads: usize = 0;
    for (0..400) |_| {
        var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer scratch.deinit();
        // the file may be in the middle of being replaced: a failed open is tried again (as the window and overlay do)
        const text = fs.readAll(scratch.allocator(), path) catch continue;
        var reader = SeedChecklist.fromSpoilerText(std.heap.page_allocator, spoiler, seed_folder, null) catch continue;
        defer reader.deinit();
        // every read is one writer's whole file: its own check, and (the overlay's) the whole note or none of it
        const parsed = if (reader.applySavedProgress(scratch.allocator(), text)) |_| true else |_| false;
        const whole = parsed and reader.doneCount() == 1 and
            (reader.notes.items.len == 0 or std.mem.count(u8, reader.notes.items, "one piece") == 200);
        if (whole) whole_reads += 1 else half_reads += 1;
    }
    // the writers finish before anything is checked (a failed check returns, and their checklists go with it)
    window_thread.join();
    overlay_thread.join();
    try std.testing.expectEqual(@as(usize, 0), half_reads);
    try std.testing.expect(whole_reads > 0);
    // most writes land (a rename can fail while the other writer's rename holds the file; the real writers retry)
    try std.testing.expect(failed_writes.load(.monotonic) < rounds);
    // neither writer leaves its temporary file behind
    try std.testing.expect(!fs.exists(try std.fmt.allocPrint(a, "{s}{s}", .{ path, ProgressWriter.window.temporarySuffix() })));
    try std.testing.expect(!fs.exists(try std.fmt.allocPrint(a, "{s}{s}", .{ path, ProgressWriter.overlay.temporarySuffix() })));
}
