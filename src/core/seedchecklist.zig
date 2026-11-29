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
const Allocator = std.mem.Allocator;

pub const spoiler_file_name = "spoiler.json";
pub const progress_file_name = "checklist.toml";

/// Check name -> hint area key ("KokiriForest", "FireTemple"), from the scanned game (hints.areaOf of each location).
pub const LocationAreas = std.StringHashMapUnmanaged([]const u8);

pub const LoadError = error{
    OutOfMemory,
    /// the seed folder has no spoiler.json (Create Spoiler Log was off) or it can't be read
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

pub const TrackerGroup = enum { equipment, songs, spiritual_stones_and_medallions, dungeon_items };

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
};

fn one(comptime id: []const u8, comptime name: []const u8, comptime group: TrackerGroup, comptime save_flag: []const u8) TrackerEntry {
    return .{ .id = id, .label = name, .group = group, .kind = .{ .tiers = &.{name} }, .save_tier_flags = &.{save_flag} };
}

fn tiered(comptime id: []const u8, comptime label: []const u8, comptime tier_names: []const []const u8, comptime tier_flags: []const []const u8) TrackerEntry {
    return .{ .id = id, .label = label, .group = .equipment, .kind = .{ .tiers = tier_names }, .save_tier_flags = tier_flags };
}

// The flags are the game's own (IsGet.<the item's actor name>), as the generator's save-data edits use them
// (generator/gamedata.zig); each was checked to exist in a Longshot save.
const equipment_entries = [_]TrackerEntry{
    tiered("ocarina", "Ocarina", &.{ "Fairy Ocarina", "Ocarina of Time" }, &.{ "IsGet.Item_Ocarina_Fairy", "IsGet.Item_Ocarina_Time" }),
    one("kokiri_sword", "Kokiri Sword", .equipment, "IsGet.Weapon_Sword_Kokiri"),
    one("biggoron_sword", "Biggoron Sword", .equipment, "IsGet.Weapon_Sword_Biggoron|IsGet.Weapon_Sword_Giant"),
    tiered("slingshot", "Slingshot", &.{ "Fairy Slingshot", "Bigger Seed Bag", "Biggest Seed Bag" }, &.{ "IsGet.Weapon_Range_SlingShot|IsGet.Item_BulletBag_Small", "IsGet.Item_BulletBag_Medium", "IsGet.Item_BulletBag_Large" }),
    tiered("bow", "Bow", &.{ "Fairy Bow", "Big Quiver", "Biggest Quiver" }, &.{ "IsGet.Weapon_Range_Bow|IsGet.Item_Quiver_Small", "IsGet.Item_Quiver_Medium", "IsGet.Item_Quiver_Large" }),
    tiered("bomb_bag", "Bomb Bag", &.{ "Bomb Bag", "Big Bomb Bag", "Biggest Bomb Bag" }, &.{ "IsGet.Item_BombBag_Small", "IsGet.Item_BombBag_Medium", "IsGet.Item_BombBag_Large" }),
    one("boomerang", "Boomerang", .equipment, "IsGet.Item_Boomerang"),
    tiered("hookshot", "Hookshot", &.{ "Hookshot", "Longshot" }, &.{ "IsGet.Item_Hookshot", "IsGet.Item_Longshot" }),
    one("megaton_hammer", "Megaton Hammer", .equipment, "IsGet.Item_Hammer"),
    one("lens_of_truth", "Lenses of Truth", .equipment, "IsGet.Armor_GlassTruth"),
    tiered("strength", "Strength", &.{ "Goron's Bracelet", "Silver Gauntlets", "Golden Gauntlets" }, &.{ "IsGet.Armor_Child_Gauntlet_Goron", "IsGet.Armor_Adult_Gauntlet_Silver", "IsGet.Armor_Adult_Gauntlet_Gold" }),
    tiered("scale", "Scale", &.{ "Silver Scale", "Golden Scale" }, &.{ "IsGet.Item_Scale_Silver", "IsGet.Item_Scale_Gold" }),
    one("iron_boots", "Iron Boots", .equipment, "IsGet.Armor_Adult_HeavyBoot"),
    one("hover_boots", "Hover Boots", .equipment, "IsGet.Armor_Adult_HoverBoot"),
    one("mirror_shield", "Mirror Shield", .equipment, "IsGet.Weapon_Shield_Mirror"),
    tiered("magic", "Magic", &.{ "Magic", "Double Magic" }, &.{ "IsGet.Item_FairyBless_MP", "IsGet.Item_FairyBless_MPDouble" }),
    tiered("wallet", "Wallet", &.{ "Adult's Wallet", "Giant's Wallet" }, &.{ "IsGet.Item_Wallet_Medium", "IsGet.Item_Wallet_Large" }),
    one("fire_arrow", "Fire Arrow", .equipment, "IsGet.Item_Arrow_Fire"),
    one("ice_arrow", "Ice Arrow", .equipment, "IsGet.Item_Arrow_Ice"),
    one("light_arrow", "Light Arrow", .equipment, "IsGet.Item_Arrow_Light"),
    one("dins_fire", "Din's Fire", .equipment, "IsGet.Item_DinFire"),
    one("farores_wind", "Farore's Wind", .equipment, "IsGet.Item_FaroreWind"),
    one("nayrus_love", "Nayru's Love", .equipment, "IsGet.Item_NayruLove"),
    // the save says which kinds of bottle were ever got, not how many: bottles stay counted by checks and clicks
    .{ .id = "bottles", .label = "Bottles", .group = .equipment, .kind = .{ .count = 5 } },
    one("zeldas_letter", "Zelda's Letter", .equipment, "IsGet.Item_ZeldaLetter"),
    one("weird_egg", "Weird Egg", .equipment, "IsGet.Item_WeirdEgg"),
    one("gerudo_pass", "Gerudo Pass", .equipment, "IsGet.Item_Token_Gerudo"),
    // the game has 100 Gold Skulltulas; each check holding a token counts one up by itself
    .{ .id = "skulltula_tokens", .label = "Skulltula Tokens", .group = .equipment, .kind = .{ .count = 100 }, .save_count_flag = "PouchData.Item_Token_Gold.StockNum" },
};

const song_entries = [_]TrackerEntry{
    one("zeldas_lullaby", "Zelda's Lullaby", .songs, "IsGet.Item_Melody_ZeldaLullaby"),
    one("eponas_song", "Epona's Song", .songs, "IsGet.Item_Melody_EponaSong"),
    one("sarias_song", "Saria's Song", .songs, "IsGet.Item_Melody_SariaSong"),
    one("suns_song", "Sun's Song", .songs, "IsGet.Item_Melody_SunSong"),
    one("song_of_time", "Song of Time", .songs, "IsGet.Item_Melody_TimeSong"),
    one("song_of_storms", "Song of Storms", .songs, "IsGet.Item_Melody_StormSong"),
    one("minuet_of_forest", "Minuet of the Forest", .songs, "IsGet.Item_Melody_ForestMinuet"),
    one("bolero_of_fire", "Bolero of Fire", .songs, "IsGet.Item_Melody_FireBolero"),
    one("serenade_of_water", "Serenade of Water", .songs, "IsGet.Item_Melody_WaterSerenade"),
    one("requiem_of_spirit", "Requiem of Spirit", .songs, "IsGet.Item_Melody_SpiritRequiem"),
    one("nocturne_of_shadow", "Nocturne of Shadow", .songs, "IsGet.Item_Melody_ShadowNocturne"),
    one("prelude_of_light", "Prelude of Light", .songs, "IsGet.Item_Melody_LightPrelude"),
};

const reward_entries = [_]TrackerEntry{
    one("kokiri_emerald", "Kokiri Emerald", .spiritual_stones_and_medallions, "IsGet.Item_Stone_Forest"),
    one("goron_ruby", "Goron Ruby", .spiritual_stones_and_medallions, "IsGet.Item_Stone_Fire"),
    one("zora_sapphire", "Zora Sapphire", .spiritual_stones_and_medallions, "IsGet.Item_Stone_Water"),
    one("forest_medallion", "Forest Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Forest"),
    one("fire_medallion", "Fire Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Fire"),
    one("water_medallion", "Water Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Water"),
    one("shadow_medallion", "Shadow Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Shadow"),
    one("spirit_medallion", "Spirit Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Spirit"),
    one("light_medallion", "Light Medallion", .spiritual_stones_and_medallions, "IsGet.Item_Medal_Light"),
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
        }};
        if (dungeon.boss != null or std.mem.eql(u8, dungeon.folder, "InsideGanonCastle")) {
            entries = entries ++ [_]TrackerEntry{.{
                .id = "boss_key_" ++ dungeon.folder,
                .label = "Boss Key",
                .group = .dungeon_items,
                .kind = .{ .tiers = &.{"Boss Key"} },
                .save_tier_flags = &.{"DungeonInfo." ++ dungeon.folder ++ ".IsGetBossKey"},
            }};
        }
    }
    for (logic.map_dungeons) |dungeon| {
        entries = entries ++ [_]TrackerEntry{
            .{ .id = "map_" ++ dungeon.folder, .label = "Map", .group = .dungeon_items, .kind = .{ .tiers = &.{"Map"} }, .save_tier_flags = &.{"DungeonInfo." ++ dungeon.folder ++ ".IsGetMap"} },
            .{ .id = "compass_" ++ dungeon.folder, .label = "Compass", .group = .dungeon_items, .kind = .{ .tiers = &.{"Compass"} }, .save_tier_flags = &.{"DungeonInfo." ++ dungeon.folder ++ ".IsGetCompass"} },
        };
    }
    const final = entries[0..entries.len].*;
    break :blk final;
};

/// Every button of the item tracker, in the order checklist.toml lists them.
pub const tracker_entries = equipment_entries ++ song_entries ++ reward_entries ++ dungeon_entries;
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
/// and the bottles). A progressive item and each of its tiers step up the same entry.
const item_tracker_names = [_]struct { item_name: []const u8, entry_id: []const u8 }{
    .{ .item_name = "Progressive Ocarina", .entry_id = "ocarina" },        .{ .item_name = "Fairy Ocarina", .entry_id = "ocarina" },
    .{ .item_name = "Ocarina of Time", .entry_id = "ocarina" },            .{ .item_name = "Kokiri Sword", .entry_id = "kokiri_sword" },
    .{ .item_name = "Biggoron Sword", .entry_id = "biggoron_sword" },      .{ .item_name = "Giant's Knife", .entry_id = "biggoron_sword" },
    .{ .item_name = "Fairy Slingshot", .entry_id = "slingshot" },          .{ .item_name = "Progressive Deku Seed Bag", .entry_id = "slingshot" },
    .{ .item_name = "Fairy Bow", .entry_id = "bow" },                      .{ .item_name = "Progressive Quiver", .entry_id = "bow" },
    .{ .item_name = "Bomb Bag", .entry_id = "bomb_bag" },                  .{ .item_name = "Progressive Bomb Bag", .entry_id = "bomb_bag" },
    .{ .item_name = "Boomerang", .entry_id = "boomerang" },                .{ .item_name = "Progressive Hookshot", .entry_id = "hookshot" },
    .{ .item_name = "Hookshot", .entry_id = "hookshot" },                  .{ .item_name = "Longshot", .entry_id = "hookshot" },
    .{ .item_name = "Megaton Hammer", .entry_id = "megaton_hammer" },      .{ .item_name = "Lenses of Truth", .entry_id = "lens_of_truth" },
    .{ .item_name = "Lens of Truth", .entry_id = "lens_of_truth" },        .{ .item_name = "Progressive Strength Upgrade", .entry_id = "strength" },
    .{ .item_name = "Goron's Bracelet", .entry_id = "strength" },          .{ .item_name = "Silver Gauntlets", .entry_id = "strength" },
    .{ .item_name = "Golden Gauntlets", .entry_id = "strength" },          .{ .item_name = "Progressive Scale", .entry_id = "scale" },
    .{ .item_name = "Silver Scale", .entry_id = "scale" },                 .{ .item_name = "Golden Scale", .entry_id = "scale" },
    .{ .item_name = "Iron Boots", .entry_id = "iron_boots" },              .{ .item_name = "Hover Boots", .entry_id = "hover_boots" },
    .{ .item_name = "Mirror Shield", .entry_id = "mirror_shield" },        .{ .item_name = "Progressive Magic", .entry_id = "magic" },
    .{ .item_name = "Magic Meter", .entry_id = "magic" },                  .{ .item_name = "Gift of Doubled Magic", .entry_id = "magic" },
    .{ .item_name = "Progressive Wallet", .entry_id = "wallet" },          .{ .item_name = "Adult's Wallet", .entry_id = "wallet" },
    .{ .item_name = "Giant's Wallet", .entry_id = "wallet" },              .{ .item_name = "Fire Arrow", .entry_id = "fire_arrow" },
    .{ .item_name = "Ice Arrow", .entry_id = "ice_arrow" },                .{ .item_name = "Light Arrow", .entry_id = "light_arrow" },
    .{ .item_name = "Din's Fire", .entry_id = "dins_fire" },               .{ .item_name = "Farore's Wind", .entry_id = "farores_wind" },
    .{ .item_name = "Nayru's Love", .entry_id = "nayrus_love" },           .{ .item_name = "Lon Lon Milk", .entry_id = "bottles" },
    .{ .item_name = "Ruto's Letter", .entry_id = "bottles" },              .{ .item_name = "Zelda's Letter", .entry_id = "zeldas_letter" },
    .{ .item_name = "Weird Egg", .entry_id = "weird_egg" },                .{ .item_name = "Gerudo Pass", .entry_id = "gerudo_pass" },
    .{ .item_name = "Gerudo Membership Card", .entry_id = "gerudo_pass" }, .{ .item_name = "Zora's Sapphire", .entry_id = "zora_sapphire" },
    .{ .item_name = "Token", .entry_id = "skulltula_tokens" },              .{ .item_name = "Gold Skulltula Token", .entry_id = "skulltula_tokens" },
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
    /// Track save: the tab follows the game's save (kept in checklist.toml)
    track_save: bool = false,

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

    /// One click on tracker entry `entry_index`: the next tier or one more, and back to none after the last.
    pub fn stepTracker(self: *SeedChecklist, entry_index: usize) void {
        const level = &self.tracker_levels[entry_index];
        level.* = if (level.* >= self.tracker_max[entry_index]) 0 else level.* + 1;
    }

    /// Track save: marks what the game's save says the player has done and owns. Checks whose object the save lists
    /// as gone (`check_object_keys`: check name -> the actor hashes of its placed object, from the scanned game) are
    /// marked done; tracker entries go up to what the save's flags say. Nothing is ever unmarked or lowered: a check
    /// or item the save doesn't know (an NPC's gift, a shop item, a bottle) keeps what the player marked by hand.
    /// Returns how many checks were newly marked done.
    pub fn applyGameSave(self: *SeedChecklist, save: *const gamesave.GameSave, check_object_keys: ?*const CheckObjectKeys) usize {
        var newly_done: usize = 0;
        if (check_object_keys) |object_keys| {
            for (self.checks, 0..) |check, check_index| {
                if (check.done) continue;
                const keys = object_keys.get(check.location_name) orelse continue;
                for (keys) |key| {
                    if (!save.objectRemoved(key)) continue;
                    self.toggleCheck(check_index);
                    newly_done += 1;
                    break;
                }
            }
        }
        for (tracker_entries, 0..) |entry, entry_index| {
            const level = &self.tracker_levels[entry_index];
            const save_level = saveLevelOf(entry, save, self.tracker_is_key_ring[entry_index]);
            level.* = @max(level.*, @min(save_level, self.tracker_max[entry_index]));
        }
        return newly_done;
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

    /// Writes `seed_folder`/checklist.toml. The file system's error when it couldn't be written.
    pub fn saveProgress(self: *const SeedChecklist, fs: fsmod.Fs) (fsmod.FsError || error{OutOfMemory})!void {
        var scratch = std.heap.ArenaAllocator.init(self.arena.child_allocator);
        defer scratch.deinit();
        const s = scratch.allocator();
        var text = try self.progressText(s);
        const path = try fsmod.join(s, &.{ self.seed_folder, progress_file_name });
        try fs.writeAtomic(s, path, text.slice());
    }
};

/// Check name -> the actor hashes of the check's placed object in the stages (from the scanned game).
pub const CheckObjectKeys = std.StringHashMapUnmanaged([]const u64);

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
    checklist.track_save = true;
    var text = try checklist.progressText(std.testing.allocator);
    defer text.deinit();
    var reloaded = try SeedChecklist.fromSpoilerText(std.testing.allocator, test_spoiler, "", null);
    defer reloaded.deinit();
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    try reloaded.applySavedProgress(scratch.allocator(), text.slice());
    try std.testing.expect(reloaded.track_save);
}
