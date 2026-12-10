//! Which locations are shuffled and which items go into the pool (Plan), and the assumed fill that places them
//! (Filler).

const std = @import("std");
const world_mod = @import("../game/world.zig");
const logic = @import("../logic/logic.zig");
const progressive = @import("../logic/progressive.zig");
const settings_mod = @import("../settings/settings.zig");
const startinventory = settings_mod.startinventory;
const gamedata = @import("gamedata.zig");
const hash = @import("../core/hash.zig");
const Rng = @import("../core/rng.zig").Rng;
const Progress = @import("../core/Progress.zig");
const seedinfo = @import("../core/seedinfo.zig");
const Allocator = std.mem.Allocator;
const World = world_mod.World;
const Location = world_mod.Location;
const ItemId = logic.ItemId;
const Settings = settings_mod.Settings;

pub const FillError = error{
    /// the items could not be placed this time (another attempt may work); Progress has the reason
    PlacementFailed,
    NotAsExpected,
    InvalidData,
    GameFiles,
    OutOfMemory,
};

// ------------------------------------------------------------------------------------------- item groups

/// Items a shuffled shelf may not sell. Shop_Rando_ shelves are bought once (pickups.zig), as in OotrR; the token
/// stays off shelves, and so do the rewards. (Progressive items can't go on a shelf either: Plan.allowed.)
pub const shop_forbidden = [_][]const u8{"Token_Gold"} ++ rewards;
/// Fire, Ice and Light Arrows: each is a bow of its own in the game, so they only go where the Bow is needed first
/// (Plan.markSpotsThatNeedTheBow)
pub const magic_arrows = [_][]const u8{ "Arrow_Fire", "Arrow_Ice", "Arrow_Light" };
/// OotrR: every shuffled shelf costs 10 rupees
pub const shop_price: i64 = 10;
/// Shelves whose purchase the game needs: at least one copy of each stays on sale. The Deku Shield and the tunics
/// are sold in one shop only, so they never move.
pub const shop_keep_one = [_][]const u8{
    "Shop_Weapon_Shield_Deku", "Shop_Weapon_Shield_Hylian", "Shop_Armor_Goron", "Shop_Armor_Zora",
    "Shop_Bottle_BlueFire",    "Shop_Bottle_Bug",           "Shop_Bottle_Fish", "Shop_Bottle_Fairy",
};
/// the Business Scrubs' price before a seed sets one (and the floor of the game's own prices read from the flows)
pub const scrub_low_price: i64 = 10;
/// What the remake's wallets hold: the Kokiri Wallet 200, the Adult's 500, the Giant's 1,000 rupees (dump:
/// ActorMsg/PouchContent.msbt, Item_Wallet_*_Caption). A price above a wallet needs the next one in the logic.
pub const child_wallet: i64 = 200;
pub const adult_wallet: i64 = 500;
pub const giant_wallet: i64 = 1000;

/// A price option's top (the wallet it is named after): the classic game's wallets (99, 200, 500) and the remake's
/// (child_wallet, adult_wallet, giant_wallet). Null for anything else.
fn priceTop(mode: []const u8) ?i64 {
    const tops = [_]struct { mode: []const u8, top: i64 }{
        .{ .mode = "random", .top = 99 },
        .{ .mode = "random_wallet", .top = 200 },
        .{ .mode = "random_giant", .top = 500 },
        .{ .mode = "remake_child", .top = child_wallet },
        .{ .mode = "remake_adult", .top = adult_wallet },
        .{ .mode = "remake_giant", .top = giant_wallet },
    };
    for (tops) |t| if (std.mem.eql(u8, t.mode, mode)) return t.top;
    return null;
}
pub const upgrades = [_][]const u8{ "Wallet_Medium", "Wallet_Large", "BombBag_Medium", "BombBag_Large" };
pub const rewards = [_][]const u8{
    "Stone_Forest", "Stone_Fire",   "Stone_Water", "Medal_Forest", "Medal_Fire", "Medal_Water",
    "Medal_Shadow", "Medal_Spirit", "Medal_Light",
};

/// Skip Child Zelda: the checks whose items a new save already owns (gamedata.grantItem)
pub const start_locations = [_][]const u8{ "event:HC Zeldas Letter", "event:HC Malon Egg", "event:Song from Impa" };
/// Starting Age: Adult hands this check over at the start (the Master Sword is never pulled, so Rauru never talks)
pub const rauru_location = "Rauru (Light Medallion)";
/// Barren Dungeons: the dungeons that can be barren (Ganon's Castle never is: the game ends there)
pub const barren_candidates = [_][]const u8{
    "InsideTheDekuTree", "DodongoCavern", "InsideJabuJabuBelly", "ForestTemple",         "FireTemple", "WaterTemple",
    "ShadowTemple",      "SpiritTemple",  "BottomOfTheWell",     "GerudoTrainingGround", "IceCavern",
};
/// Barren Dungeons: Random picks 1 to this many
const barren_random_max = 5;
/// Barren Dungeons: each dungeon's boss reward spot (an event location, so it has no dungeon of its own)
const boss_reward_spots = [_]struct { location: []const u8, dungeon: []const u8 }{
    .{ .location = "Queen Gohma (Kokiri Emerald)", .dungeon = "InsideTheDekuTree" },
    .{ .location = "King Dodongo (Goron Ruby)", .dungeon = "DodongoCavern" },
    .{ .location = "Barinade (Zora Sapphire)", .dungeon = "InsideJabuJabuBelly" },
    .{ .location = "Phantom Ganon (Forest Medallion)", .dungeon = "ForestTemple" },
    .{ .location = "Volvagia (Fire Medallion)", .dungeon = "FireTemple" },
    .{ .location = "Morpha (Water Medallion)", .dungeon = "WaterTemple" },
    .{ .location = "Bongo Bongo (Shadow Medallion)", .dungeon = "ShadowTemple" },
    .{ .location = "Twinrova (Spirit Medallion)", .dungeon = "SpiritTemple" },
};
/// Barren Dungeons: other event locations inside a dungeon (they have no dungeon of their own either); they follow
/// the barren rule like the dungeon's chests (test seed BR_reward_1 had a medallion on Sheik in a barren Ice Cavern)
const dungeon_event_spots = [_]struct { location: []const u8, dungeon: []const u8 }{
    .{ .location = "Sheik in Ice Cavern", .dungeon = "IceCavern" },
};

fn eventSpotDungeon(name: []const u8) ?[]const u8 {
    for (dungeon_event_spots) |spot| if (std.mem.eql(u8, spot.location, name)) return spot.dungeon;
    return null;
}
/// Open Death Mountain takes Zelda's Letter out of the seed: a Red Rupee takes its place in the pool, and Zelda's
/// check is shuffled (it gets a random item) even with quest rewards off
pub const open_dmt_letter_junk = "Rupee_Red";
/// Skip Child Zelda takes the Weird Egg out of the seed: a Red Rupee takes its place. Why: the egg (handed out as the
/// Wake-Up Cucco, world.handed_out_as) only wakes Talon by the Hyrule Castle wall (Dm_HrlCastle_0020) so child Link can
/// climb to Zelda, and with Skip Child Zelda Zelda is already met and Talon is already at Lon Lon Ranch, so the Cucco
/// could never be used (player question, seed Q5X77VCWFE: the egg in a Castle Town pot). Nothing else in the game
/// reads it (dump: only Dm_HrlCastle_0020, Goto_HyruleCastle's hatching and a castle guard's lines name it; the adult
/// trade sequence never does), and the logic only needs it for meeting Zelda (logic.zelda_met).
pub const skip_zelda_egg_junk = "Rupee_Red";

/// The item that takes `item`'s place in the seed when these settings leave it no use, or null when it keeps its
/// place: Ruto's Letter with an open Zora's Fountain, Zelda's Letter with an open Death Mountain, the Weird Egg with
/// Skip Child Zelda.
fn replacementForUselessItem(st: *const Settings, item: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, item, "Bottle_Letter") and st.is(.open_zora, "open")) return "Bottle";
    if (std.mem.eql(u8, item, "ZeldaLetter") and st.is(.open_dmt, "open")) return open_dmt_letter_junk;
    if (std.mem.eql(u8, item, "WeirdEgg") and st.flag(.skip_child_zelda)) return skip_zelda_egg_junk;
    return null;
}

test "the Weird Egg leaves the seed with Skip Child Zelda only" {
    var st = Settings.defaults();
    st.set(.skip_child_zelda, .{ .boolean = false });
    try std.testing.expect(replacementForUselessItem(&st, "WeirdEgg") == null);
    st.set(.skip_child_zelda, .{ .boolean = true });
    try std.testing.expectEqualStrings(skip_zelda_egg_junk, replacementForUselessItem(&st, "WeirdEgg").?);
    // other items keep their place
    try std.testing.expect(replacementForUselessItem(&st, "Hookshot") == null);
}
/// Items the save can't simply be given (they need ammo, capacity, hearts, magic or a bottle slot set up too)
const start_deny_prefixes = [_][]const u8{
    "Heart_",    "Token_Gold",  "Bottle",            "BombBag_", "Quiver_",  "BulletBag_", "Wallet_", "NutBag_",
    "StickBag_", "Range_",      "FairyBless_",       "Arrow_",   "Bombchu",  "Bomb",       "Deku",    "Rupee_",
    "MagicJar_", "ArrowBundle", "ScrubBusinessSeed",
    // a key ring / dungeon boss key only does something through an item get (keyitems.zig: the ActionGuide hook)
    "KeyRing_", "BossKey_",
};

/// Refills that are useless without their container: the item a chest checks for before giving them. Bombchus
/// count against the Bomb Bag; Deku Nuts and Sticks have no item of their own, only a bag that a single nut or
/// stick picked up gives (a bundle found first was lost).
const RefillContainer = struct { prefix: []const u8, container: []const u8 };
const refill_containers = [_]RefillContainer{
    .{ .prefix = "ArrowBundle", .container = "Item_Range_Bow" },
    .{ .prefix = "BombBundle", .container = "Item_BombBag_Small" },
    .{ .prefix = "BombchuBundle", .container = "Item_BombBag_Small" },
    .{ .prefix = "DekuSeedBundle", .container = "Item_Range_SlingShot" },
    .{ .prefix = "DekuNutBundle", .container = "Item_NutBag_Small" },
    .{ .prefix = "DekuStickBundle", .container = "Item_StickBag_Small" },
};
pub const refill_fallback = "Rupee_Blue";

/// Pouch actor a refill needs (e.g. arrows -> Bow), or null for anything else.
pub fn refillContainer(item: []const u8) ?[]const u8 {
    for (refill_containers) |r| if (std.mem.startsWith(u8, item, r.prefix)) return r.container;
    return null;
}

/// Maps & Compasses "Remove": what their chests hold instead, in place.
const removed_map_compass_item = "Rupee_Blue";

/// Maps & Compasses "Start With": what their checks hold instead (item, weight). Never progression.
const BonusItem = struct { item: []const u8, weight: f64 };
const start_with_bonus = [_]BonusItem{
    .{ .item = "Rupee_Blue", .weight = 3 },           .{ .item = "Rupee_Red", .weight = 5 },
    .{ .item = "Rupee_Purple", .weight = 4 },         .{ .item = "Rupee_Gold", .weight = 2 },
    .{ .item = "BombchuBundle_Medium", .weight = 2 }, .{ .item = "ArrowBundle_Large", .weight = 2 },
    .{ .item = "DekuNutBundle", .weight = 1 },        .{ .item = "Heart_Piece", .weight = 1 },
};

/// Whether the settings shuffle `loc` by its kind of check (the setting of its category); isShuffledLocation checks
/// shops, dungeon items and a few items first.
pub fn categoryShuffled(st: *const Settings, loc: *const Location) bool {
    return switch (loc.category) {
        .ocarina => st.flag(.shuffle_ocarinas),
        .song => !st.is(.shuffle_songs, "vanilla"),
        .reward => !st.is(.shuffle_rewards, "vanilla"),
        // Dampé's tour Piece of Heart is also shuffled with Shuffle Dampe's Dig Spots on, so that setting
        // shuffles every spot of the tour (with it off, the spot follows Shuffle NPC Rewards as before)
        .npc => st.flag(.shuffle_npc) or (st.flag(.shuffle_dampe_dig_spots) and std.mem.eql(u8, loc.name, world_mod.dampe_tour_location)),
        .quest => st.flag(.shuffle_quest),
        .scrub => st.flag(.shuffle_scrubs),
        .egg => true, // Shuffle Weird Egg (isShuffledLocation checks it)
        .fairy => st.flag(.shuffle_fairies),
        .house => st.flag(.shuffle_house),
        .gs => blk: {
            const t = st.choice(.tokensanity);
            break :blk std.mem.eql(u8, t, "all") or (std.mem.eql(u8, t, "dungeons") and loc.dungeon != null) or
                (std.mem.eql(u8, t, "overworld") and loc.dungeon == null);
        },
        .freestanding => st.flag(.shuffle_freestanding),
        .rupee => st.flag(.shuffle_rupees),
        .heart_container => st.flag(.shuffle_heart_containers),
        .pot => st.flag(.shuffle_pots),
        .dig => st.flag(.shuffle_dampe_dig_spots),
        .fountain_fairy => st.flag(.shuffle_fountain_fairies),
        .chest => true,
        else => false,
    };
}

/// Can this location hand out a progressive item? Event hand-overs (they branch on what the player owns), chests
/// that check what the player owns (world.chestCanCheckOwned: the small ones, and with Chest Size Matches Contents
/// the big ones too), items lying in the world and shop shelves (isGroundSpot, .shop: a stand-in item whose item get or
/// purchase hands over the next tier, generator/progressive_pickups.zig) can; the other big chests and the invisible
/// ones can't. See logic/progressive.zig.
pub fn canGiveProgressive(st: *const Settings, loc: *const world_mod.Location) bool {
    // Dampé's dig spots: their hand-over is made by the tour's flow edit (qol.dampePrizeAtShieldGrave), after the
    // progressive hand-overs are branched, so it can only give one item
    if (loc.category == .dig) return false;
    return loc.kind == .event or loc.kind == .shop or isGroundSpot(loc) or world_mod.chestCanCheckOwned(loc, st.flag(.chest_size_matches));
}

/// An item lying in the world: a freestanding spot, a rupee spot, a boss Heart Container spot, a Gold Skulltula's
/// or a pot's drop. A progressive item there is its line's own pickup (logic/progressive.zig Chain.ground_pickup_item).
pub fn isGroundSpot(loc: *const world_mod.Location) bool {
    return switch (loc.kind) {
        .freestanding, .rupee, .heart_container, .gs, .pot, .fairy => true,
        .chest, .event, .shop => false,
    };
}

/// A spot whose item is a token-based pickup (a Gold Skulltula's drop, patches.zig): it refuses the junk with no
/// pickup of its own (Plan.gsRefuses). A pot drops an ordinary world pickup, which any item has.
pub fn dropsTokenPickup(loc: *const world_mod.Location) bool {
    return loc.kind == .gs;
}

/// The upgrade line of a progressive item, or null for any other item.
pub fn progressiveChainOf(plan: *const Plan, item: ItemId) ?*const progressive.Chain {
    return progressive.chainOfProgressiveItem(plan.itemName(item));
}

/// Never shuffled. The Gerudo Membership Card does nothing by itself (the guards check the carpenter rescue).
const always_vanilla = [_][]const u8{"Token_Gerudo"};

/// Junk with a floating form a Gold Skulltula can drop, and the consumables with a world pickup of their own.
const gs_floating_junk = [_][]const u8{ "Shield_Deku", "Shield_Hylian" };
const NativeDrop = struct { item: []const u8, actor: []const u8 };
const native_drops = [_]NativeDrop{
    .{ .item = "BombBundle_Small", .actor = "Obj_Bomb" },       .{ .item = "DekuStickBundle_Small", .actor = "Obj_DekuStick" },
    .{ .item = "DekuNutBundle", .actor = "Obj_DekuNut" },       .{ .item = "DekuSeedBundle", .actor = "Obj_DekuSeed" },
    .{ .item = "BombchuBundle_Small", .actor = "Obj_Bombchu" },
};

fn inList(name: []const u8, list: []const []const u8) bool {
    for (list) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

fn startsWithAny(s: []const u8, prefixes: []const []const u8) bool {
    for (prefixes) |p| if (std.mem.startsWith(u8, s, p)) return true;
    return false;
}

pub fn isSong(name: []const u8) bool {
    return std.mem.startsWith(u8, name, "Melody_");
}

/// Heart Container or Piece of Heart (item key): what Start With One Heart keeps out of the start.
pub fn isHeartItem(name: []const u8) bool {
    return std.mem.eql(u8, name, "Heart_Container") or std.mem.eql(u8, name, "Heart_Piece");
}

pub fn isReward(name: []const u8) bool {
    return inList(name, &rewards);
}

pub const DungeonItem = enum { small_keys, boss_keys, maps_compasses };

/// With the "Own Dungeon" choice, does this kind of dungeon item move to another spot of its dungeon?
/// Small keys stay where they are in the original: the logic has no door-by-door key model (OotrR and Clawshot
/// count each dungeon's locked doors), so a shuffled key could land behind the very door it opens. Boss keys go to
/// chests only (ownDungeonItemFitsLocation).
pub fn ownDungeonModeShuffles(dtype: DungeonItem) bool {
    return dtype != .small_keys;
}

pub fn dungeonItemType(name: []const u8) ?DungeonItem {
    if (std.mem.startsWith(u8, name, "Dungeon_SmallKey")) return .small_keys;
    if (std.mem.startsWith(u8, name, "Dungeon_BossKey")) return .boss_keys;
    if (std.mem.startsWith(u8, name, "Dungeon_Map") or std.mem.startsWith(u8, name, "Dungeon_Compass")) return .maps_compasses;
    return null;
}

/// The Key Ring Dungeons choices, in logic.key_dungeons order.
const key_ring_settings = [_]settings_mod.Key{ .key_ring_forest, .key_ring_fire, .key_ring_water, .key_ring_shadow, .key_ring_spirit, .key_ring_well, .key_ring_gtg, .key_ring_ganon };

comptime {
    if (key_ring_settings.len != logic.key_dungeons.len) @compileError("one Key Ring Dungeons setting per key dungeon");
}

/// Small Keys as key rings (Any Dungeon, Overworld, Anywhere).
/// Does this seed start as adult Link? Starting Age: Random is drawn from the seed with a stream of its own, so it
/// never changes other choices. The generator asks it before the fill too (Kokiri Forest is Open on adult starts).
pub fn startsAsAdult(st: *const Settings, seed_key: []const u8) bool {
    const mode = st.choice(.starting_age);
    if (std.mem.eql(u8, mode, "adult")) return true;
    if (!std.mem.eql(u8, mode, "random")) return false;
    var key_buf: [1024]u8 = undefined;
    var rng = Rng.fromText(std.fmt.bufPrint(&key_buf, "starting_age|{s}", .{seed_key}) catch seed_key);
    return rng.below(2) == 1;
}

pub fn keyRingMode(st: *const Settings) bool {
    return st.is(.small_keys, "any_dungeon") or st.is(.small_keys, "overworld") or st.is(.small_keys, "anywhere");
}

/// Boss Keys as items of their own (Any Dungeon, Anywhere).
pub fn bossKeyItemMode(st: *const Settings) bool {
    return st.is(.boss_keys, "any_dungeon") or st.is(.boss_keys, "anywhere");
}

fn settingOf(d: DungeonItem) settings_mod.Key {
    return switch (d) {
        .small_keys => .small_keys,
        .boss_keys => .boss_keys,
        .maps_compasses => .maps_compasses,
    };
}

/// A price for `mode`: a random one from 0 up to what the wallet it names holds (priceTop), `low` for anything else.
/// Derived from a hash of the seed key and the location, so it never depends on the order things are placed in.
fn price(mode: []const u8, what: []const u8, seed_key: []const u8, loc_id: []const u8, low: i64, step: i64) i64 {
    if (priceTop(mode)) |highest| {
        // from 0: a random price can be free (the feature request: "truly random per tier of wallet")
        const lowest: i64 = 0;
        var buf: [1024]u8 = undefined;
        const text = std.fmt.bufPrint(&buf, "{s}-price|{s}|{s}", .{ what, seed_key, loc_id }) catch return low;
        const digest = hash.sha256(text);
        const n = std.mem.readInt(u64, digest[0..8], .big);
        if (step > 1) {
            const choices: u64 = @intCast(@divFloor(highest - lowest, step) + 1);
            return lowest + step * @as(i64, @intCast(n % choices));
        }
        return lowest + @as(i64, @intCast(n % @as(u64, @intCast(highest - lowest + 1))));
    }
    return low;
}

// --------------------------------------------------------------------------------------------------- the plan

pub const Plan = struct {
    allocator: Allocator,
    world: *World,
    st: *const Settings,
    seed_key: []const u8,
    options: logic.Options,
    /// per location (index into world.locations)
    rules: []logic.LocationRule,
    /// a price above 99 rupees needs the Adult's Wallet (or the Giant's)
    needs_wallet: []bool,
    /// a price above the Adult's Wallet: the Giant's Wallet (Random, Giant's Wallet prices)
    needs_giant_wallet: []bool,
    shop_chosen: []bool,
    shop_prices: []?i64,
    scrub_prices: []?i64,
    /// unshuffled locations and their item
    fixed: []?ItemId,
    /// unshuffled locations that still get a different item (patched like placements)
    forced: []?ItemId,
    shuffled: std.ArrayList(usize),
    is_shuffled: []bool,
    excluded: []bool,
    user_excluded: []bool,
    /// Item Restrictions: the locations with at least one (a quick test before `restrictions` is searched)
    restricted: []bool,
    /// Item Restrictions, resolved: each forbidden item per location (a progressive line's item included when the
    /// entry names one of its tiers and the pool holds the line)
    restrictions: std.ArrayList(ResolvedRestriction),
    /// Item Restrictions entries that do nothing (an unknown name, an unshuffled location), with why, for the log
    restriction_problems: std.ArrayList([]const u8),
    /// spots that need bombs or the Megaton Hammer to get at (a bombable rock or wall): the first Bomb Bag never goes
    /// there (markSpotsBehindBombRocks)
    behind_bomb_rock: []bool,
    /// spots the logic can only reach with the Bow: the only spots that take Fire, Ice or Light Arrows
    /// (markSpotsThatNeedTheBow)
    needs_the_bow: []bool,
    start_locs: []bool,
    /// Barren Dungeons: shuffled spots in a barren dungeon, which hold rupees only (barrenRefuses)
    barren: []bool,
    /// the barren dungeons' folders, sorted (for the altar text and the spoiler log)
    barren_dungeons: []const []const u8 = &.{},
    /// Barren Dungeons with rewards kept at the reward spots (Vanilla, Dungeon Reward Locations) or songs at the song
    /// spots (Vanilla, Song Locations): the barren dungeons' own rewards and songs, which leave those spots and may
    /// go anywhere outside the barren dungeons
    displaced: []const ItemId = &.{},
    /// Starting Inventory: the items a new game starts with, as the logic counts them (a progressive line's item
    /// when the pool holds that line), in hand-over order (applyStartingInventory)
    start_inventory: []const ItemId = &.{},
    /// Starting Inventory names that are no item of this game (the generator's log lists them)
    start_inventory_unknown: []const []const u8 = &.{},
    pool: std.ArrayList(ItemId),
    /// excluded spots that could only hold a song or a boss reward (their exclusion is ignored)
    exclusion_ignored: std.ArrayList([]const u8),
    grantable_cache: std.AutoHashMap(ItemId, bool),
    sold_once_cache: std.AutoHashMap(ItemId, bool),
    gs_refuses_cache: std.AutoHashMap(ItemId, bool),
    copies: ?std.AutoHashMap(ItemId, usize) = null,
    /// Potsanity: per item, the actor whose IsGet flag shows it owned (Plan.actorWhoseIsGetShowsOwned)
    owned_flag_actor_cache: std.AutoHashMapUnmanaged(ItemId, ?[]const u8) = .empty,
    /// a test seed's chosen placements in settings.txt form ("" for a normal seed; applyTestPlacements)
    test_placements_text: []const u8 = "",
    /// the settings as chosen, before their Random options were rolled into `st` (settings/randomize.zig): the
    /// spoiler's Settings list shows these, and `random_rolls` what this seed rolled
    chosen_settings: ?*const Settings = null,
    random_rolls: []const settings_mod.randomize.Roll = &.{},

    const Self = @This();

    pub fn init(allocator: Allocator, world: *World, st: *const Settings, seed_key: []const u8) FillError!*Self {
        const n = world.locations.items.len;
        const self = allocator.create(Self) catch return error.OutOfMemory;
        self.* = Self{
            .allocator = allocator,
            .world = world,
            .st = st,
            .seed_key = seed_key,
            .options = logic.Options.fromSettings(st),
            .rules = allocator.alloc(logic.LocationRule, n) catch return error.OutOfMemory,
            .needs_wallet = try boolArray(allocator, n),
            .needs_giant_wallet = try boolArray(allocator, n),
            .shop_chosen = try boolArray(allocator, n),
            .shop_prices = try optArray(allocator, i64, n),
            .scrub_prices = try optArray(allocator, i64, n),
            .fixed = try optArray(allocator, ItemId, n),
            .forced = try optArray(allocator, ItemId, n),
            .shuffled = .empty,
            .is_shuffled = try boolArray(allocator, n),
            .excluded = try boolArray(allocator, n),
            .user_excluded = try boolArray(allocator, n),
            .restricted = try boolArray(allocator, n),
            .behind_bomb_rock = try boolArray(allocator, n),
            .needs_the_bow = try boolArray(allocator, n),
            .restrictions = .empty,
            .restriction_problems = .empty,
            .start_locs = try boolArray(allocator, n),
            .barren = try boolArray(allocator, n),
            .pool = .empty,
            .exclusion_ignored = .empty,
            .grantable_cache = std.AutoHashMap(ItemId, bool).init(allocator),
            .sold_once_cache = std.AutoHashMap(ItemId, bool).init(allocator),
            .gs_refuses_cache = std.AutoHashMap(ItemId, bool).init(allocator),
        };
        self.chooseKeyItems();
        self.chooseStartingAge();
        for (world.locations.items, 0..) |*loc, i| self.rules[i] = locationRuleFor(loc, &world.items);
        try self.chooseShopSlots();
        try self.chooseScrubPrices();

        const items = &world.items;
        const zelda_letter = items.lookup("ZeldaLetter");
        const bottle_letter = items.lookup("Bottle_Letter");
        const weird_egg = items.lookup("WeirdEgg");
        const bottle = try world.items.intern("Bottle");
        for (world.locations.items, 0..) |*loc, i| {
            // Open Death Mountain: Zelda's Letter has no use (the gate and the mask shop are open), so her check is
            // shuffled even with quest rewards off: it gets a random item and the letter leaves the pool
            if (try self.isShuffledLocation(loc, i) or (zelda_letter != null and loc.vanilla == zelda_letter.? and st.is(.open_dmt, "open"))) {
                try self.shuffled.append(allocator, i);
                self.is_shuffled[i] = true;
            } else {
                self.fixed[i] = loc.vanilla;
                if (dungeonItemType(items.name(loc.vanilla)) == .maps_compasses and st.is(.maps_compasses, "remove")) {
                    // Maps & Compasses "Remove": the map's or compass's chest holds junk where it is (test report,
                    // EPONAPOE1: shuffled, the chests got random items, which is what "Start With" is for)
                    const junk = try world.items.intern(removed_map_compass_item);
                    self.fixed[i] = junk;
                    self.forced[i] = junk;
                }
                if (bottle_letter != null and loc.vanilla == bottle_letter.? and st.is(.open_zora, "open")) {
                    // King Zora is already moved: the letter would be a dead item, give an empty bottle
                    self.fixed[i] = bottle;
                    self.forced[i] = bottle;
                }
                if (weird_egg != null and loc.vanilla == weird_egg.?) {
                    // Malon's own egg (Shuffle Weird Egg off) with Skip Child Zelda: its Cucco has no use either
                    if (replacementForUselessItem(st, "WeirdEgg")) |junk_name| {
                        const junk = try world.items.intern(junk_name);
                        self.fixed[i] = junk;
                        self.forced[i] = junk;
                    }
                }
            }
        }
        for (self.shuffled.items) |i| {
            const loc = &world.locations.items[i];
            if (st.isExcluded(loc.id) or st.isExcluded(loc.name)) self.excluded[i] = true;
        }
        if (st.flag(.skip_child_zelda)) {
            for (world.locations.items, 0..) |loc, i| {
                if (inList(loc.id, &start_locations)) self.start_locs[i] = true;
            }
        }
        if (self.options.start_adult) {
            // an adult start never pulls the Master Sword, so Rauru never talks: his check is handed over at the
            // start like Skip Child Zelda's
            for (world.locations.items, 0..) |loc, i| {
                if (std.mem.eql(u8, loc.name, rauru_location)) self.start_locs[i] = true;
            }
        }
        for (self.shuffled.items) |i| try self.pool.append(allocator, world.locations.items[i].vanilla);
        try self.adjustPool();
        try self.applyStartingInventory();

        // An excluded spot that can only take a song or a boss reward (Shuffle Songs: Song Locations, rewards at the
        // reward spots) can never be free of progression: excluding even one made every seed fail. Such a spot keeps
        // its exclusion off (generate() logs which).
        var junk_items: std.ArrayList(ItemId) = .empty;
        for (self.pool.items) |item| {
            const name = items.name(item);
            if (logic.isProgression(item) or dungeonItemType(name) != null or isReward(name)) continue;
            if (std.mem.indexOfScalar(ItemId, junk_items.items, item) == null) try junk_items.append(allocator, item);
        }
        if (junk_items.items.len > 0) {
            for (self.shuffled.items) |i| {
                if (!self.excluded[i]) continue;
                var any = false;
                for (junk_items.items) |j| {
                    if (try self.allowed(i, j)) {
                        any = true;
                        break;
                    }
                }
                if (!any) {
                    try self.exclusion_ignored.append(allocator, world.locations.items[i].name);
                    self.excluded[i] = false;
                }
            }
        }
        @memcpy(self.user_excluded, self.excluded);
        try self.resolveItemRestrictions();
        try self.markSpotsBehindBombRocks();
        try self.markSpotsThatNeedTheBow();
        try self.chooseBarrenDungeons();
        return self;
    }

    pub const ResolvedRestriction = struct {
        location_index: usize,
        item: ItemId,
    };

    /// Item Restrictions: each "Location | Item" entry as location indexes and item ids. After the pool is built,
    /// so a tier's name can also stand for its progressive line. An entry that matches nothing is only logged:
    /// an old settings file or a typo must not stop a seed. Nothing happens without entries, so other seeds keep
    /// their placements.
    fn resolveItemRestrictions(self: *Self) FillError!void {
        const entries = self.st.itemRestrictions();
        if (entries.len == 0) return;
        const allocator = self.allocator;
        const world = self.world;
        for (entries) |entry| {
            const restriction = settings_mod.parseItemRestriction(entry) orelse {
                try self.addRestrictionProblem("\"{s}\": not \"Location | Item\"", .{entry});
                continue;
            };
            const location_index = for (world.locations.items, 0..) |*loc, i| {
                if (std.mem.eql(u8, loc.name, restriction.location) or std.mem.eql(u8, loc.id, restriction.location)) break i;
            } else {
                try self.addRestrictionProblem("\"{s}\": no location of that name", .{entry});
                continue;
            };
            if (!self.is_shuffled[location_index]) {
                try self.addRestrictionProblem("\"{s}\": that location isn't shuffled with these settings", .{entry});
                continue;
            }
            var matched = false;
            // a Progressive line's name covers every tier, so one rule keeps "any Bomb Bag" away with Progressive
            // Items on or off
            for (&progressive.chains) |*chain| {
                if (!std.mem.eql(u8, chain.key, restriction.item) and !std.mem.eql(u8, chain.display_name, restriction.item)) continue;
                matched = true;
                if (world.items.lookup(chain.key)) |line_item| try self.addRestriction(location_index, line_item);
                for (chain.tiers) |tier| {
                    if (world.items.lookup(tier.key)) |tier_item| try self.addRestriction(location_index, tier_item);
                }
            }
            for (0..world.items.count()) |id_index| {
                const id: ItemId = @intCast(id_index);
                const key = world.items.name(id);
                const display_name = world.itemNameById(allocator, id) catch return error.OutOfMemory;
                if (!std.mem.eql(u8, key, restriction.item) and !std.mem.eql(u8, display_name, restriction.item)) continue;
                matched = true;
                try self.addRestriction(location_index, id);
                // with Progressive Items the pool holds the line, not the tier: keep the line away too
                if (progressive.chainOfTierItem(key)) |chain| {
                    if (world.items.lookup(chain.key)) |line_item| {
                        if (std.mem.indexOfScalar(ItemId, self.pool.items, line_item) != null) try self.addRestriction(location_index, line_item);
                    }
                }
            }
            if (!matched) try self.addRestrictionProblem("\"{s}\": no item of that name", .{entry});
        }
    }

    /// The base rule "the first Bomb Bag is never behind a bombable rock": a shuffled spot is behind one when the
    /// logic can't reach it with every item except the bomb bags and the Megaton Hammer (the logic's only other way
    /// through a rock). Why a rule of its own, not only the logic: a logic mistake once let a seed hide its only Bomb
    /// Bag under the Lost Woods scrub's rock (child Link's Hammer), and a second bag tier owned first could do the
    /// same. Leaving the Hammer out keeps that kind of mistake from opening a rock here.
    fn markSpotsBehindBombRocks(self: *Self) FillError!void {
        const allocator = self.allocator;
        var everything = logic.State.init(allocator, self.world.items.count(), &self.options) catch return error.OutOfMemory;
        defer everything.deinit(allocator);
        const rock_breakers = [_]logic.Item{ .BombBag_Small, .BombBag_Medium, .BombBag_Large, .Progressive_BombBag, .Hammer };
        for (0..logic.item_count) |index| {
            const item: logic.Item = @fromBackingInt(@intCast(index));
            if (std.mem.indexOfScalar(logic.Item, &rock_breakers, item) != null) continue;
            // enough copies for every tier and every token count
            const copies: usize = if (item == .Token_Gold) 100 else 3;
            for (0..copies) |_| everything.addKeepingCache(item.id());
        }
        everything.clearCache();
        for (self.shuffled.items) |i| {
            if (!logic.check(&everything, self.rules[i])) self.behind_bomb_rock[i] = true;
        }
    }

    /// The base rule "Fire, Ice and Light Arrows only after the Bow" (0.8.6 report: magic arrows found first let Link
    /// shoot without the Bow). Why: the game's own item table makes each magic arrow a bow of its own (PouchActorInfo
    /// Item_Arrow_*: WeaponType Bow, ShootableActor NormalArrow), and its pause-menu slot has no Bow check, because
    /// the normal game always gives the Bow first. So the arrows only go where the logic needs the Bow to get them: a
    /// shuffled spot qualifies when the logic can't reach it with every item except the Bow.
    fn markSpotsThatNeedTheBow(self: *Self) FillError!void {
        const allocator = self.allocator;
        var everything_but_the_bow = logic.State.init(allocator, self.world.items.count(), &self.options) catch return error.OutOfMemory;
        defer everything_but_the_bow.deinit(allocator);
        for (0..logic.item_count) |index| {
            const item: logic.Item = @fromBackingInt(@intCast(index));
            if (item == .Range_Bow) continue;
            // enough copies for every tier and every token count
            const copies: usize = if (item == .Token_Gold) 100 else 3;
            for (0..copies) |_| everything_but_the_bow.addKeepingCache(item.id());
        }
        everything_but_the_bow.clearCache();
        for (self.shuffled.items) |i| {
            if (!logic.check(&everything_but_the_bow, self.rules[i])) self.needs_the_bow[i] = true;
        }
    }

    /// Does a new game start with the Bow (Starting Inventory)? Then the magic arrows may go anywhere.
    fn startsWithTheBow(self: *const Self) bool {
        for (self.start_inventory) |item| if (std.mem.eql(u8, self.itemName(item), @tagName(logic.Item.Range_Bow))) return true;
        return false;
    }

    /// Fire, Ice or Light Arrows, which the game lets Link shoot on their own (markSpotsThatNeedTheBow).
    fn isMagicArrow(self: *const Self, item: ItemId) bool {
        return inList(self.itemName(item), &magic_arrows);
    }

    /// Does a new game start with a Bomb Bag (Starting Inventory)?
    fn startsWithBombBag(self: *const Self) bool {
        for (self.start_inventory) |item| if (self.isFirstBombBag(item)) return true;
        return false;
    }

    /// The first Bomb Bag: the first tier, or any copy of the Progressive Bomb Bag (whichever is found first is it).
    fn isFirstBombBag(self: *const Self, item: ItemId) bool {
        const name = self.itemName(item);
        return std.mem.eql(u8, name, @tagName(logic.Item.BombBag_Small)) or std.mem.eql(u8, name, @tagName(logic.Item.Progressive_BombBag));
    }

    fn addRestriction(self: *Self, location_index: usize, item: ItemId) FillError!void {
        for (self.restrictions.items) |r| if (r.location_index == location_index and r.item == item) return;
        self.restrictions.append(self.allocator, .{ .location_index = location_index, .item = item }) catch return error.OutOfMemory;
        self.restricted[location_index] = true;
    }

    fn addRestrictionProblem(self: *Self, comptime format: []const u8, args: anytype) FillError!void {
        const text = std.fmt.allocPrint(self.allocator, format, args) catch return error.OutOfMemory;
        self.restriction_problems.append(self.allocator, text) catch return error.OutOfMemory;
    }

    /// Does Item Restrictions keep `item` away from location `location_index`?
    pub fn isRestricted(self: *const Self, location_index: usize, item: ItemId) bool {
        if (!self.restricted[location_index]) return false;
        for (self.restrictions.items) |r| if (r.location_index == location_index and r.item == item) return true;
        return false;
    }

    /// Starting Age: Random is drawn from the seed with a stream of its own, so it never changes other choices.
    fn chooseStartingAge(self: *Self) void {
        self.options.start_adult = startsAsAdult(self.st, self.seed_key);
    }

    /// Starting Inventory: the chosen items (settings/startinventory.zig) as the logic counts them, and one copy of
    /// each out of the pool, a Blue Rupee in its place, so the seed doesn't hide a second one. Why a progressive
    /// line's item: the logic counts that line by its copies once Progressive Items put it in the pool. A song
    /// stays in the pool with Song Locations (every song spot needs a song; the start copy is a spare). Nothing
    /// happens without a starting inventory, so other seeds keep their placements.
    fn applyStartingInventory(self: *Self) FillError!void {
        const chosen = self.st.startingInventory();
        if (chosen.len == 0) return;
        const allocator = self.allocator;
        self.start_inventory_unknown = startinventory.unknownNames(allocator, chosen) catch return error.OutOfMemory;
        const counts = startinventory.countsOf(chosen);
        const keys = startinventory.itemKeysOf(allocator, &counts) catch return error.OutOfMemory;
        const blue_rupee = try self.world.items.intern(refill_fallback);
        var counted: std.ArrayList(ItemId) = .empty;
        var unknown: std.ArrayList([]const u8) = .empty;
        unknown.appendSlice(allocator, self.start_inventory_unknown) catch return error.OutOfMemory;

        for (keys) |key| {
            // Hardcore: Start With One Heart means one heart, whatever the start brings: the heart items aren't
            // handed over and stay in the pool, to be found
            if (self.st.flag(.hardcore_one_heart_start) and isHeartItem(key)) continue;
            const tier_item = self.world.items.lookup(key) orelse blk: {
                const actor = std.fmt.allocPrint(allocator, "Item_{s}", .{key}) catch return error.OutOfMemory;
                if (!self.world.actorExists(actor)) {
                    try unknown.append(allocator, key);
                    continue;
                }
                break :blk try self.world.items.intern(key);
            };
            var item = tier_item;
            if (progressive.chainOfTierItem(key)) |chain| {
                if (self.world.items.lookup(chain.key)) |line_item| {
                    if (std.mem.indexOfScalar(ItemId, self.pool.items, line_item) != null) item = line_item;
                }
            }
            try counted.append(allocator, item);

            // 1. Remove/replace from shuffled pool
            if (!isSong(key) or self.st.is(.shuffle_songs, "anywhere")) {
                if (std.mem.indexOfScalar(ItemId, self.pool.items, item)) |k| {
                    self.pool.items[k] = blue_rupee;
                }
            }

            // 2. Clear from fixed / forced arrays so vanilla locations don't double-grant it
            for (self.fixed, 0..) |f, idx| {
                if (f == item) {
                    self.fixed[idx] = null;
                }
            }
            for (self.forced, 0..) |f, idx| {
                if (f == item) {
                    self.forced[idx] = null;
                }
            }
        }
        self.start_inventory = counted.items;
        self.start_inventory_unknown = unknown.items;
    }

    /// Barren Dungeons: which dungeons are barren (their own random stream), and which of their shuffled spots
    /// that marks (barren). A spot that can't take any junk item (a song spot with Song Locations, a boss reward
    /// spot with rewards at the reward spots) is left alone, as exclusions leave it.
    fn chooseBarrenDungeons(self: *Self) FillError!void {
        const mode = self.st.choice(.barren_dungeons);
        if (std.mem.eql(u8, mode, "off")) return;
        const allocator = self.allocator;
        var key_buf: [1024]u8 = undefined;
        var rng = Rng.fromText(std.fmt.bufPrint(&key_buf, "barren_dungeons|{s}", .{self.seed_key}) catch self.seed_key);
        const count: usize = if (std.mem.eql(u8, mode, "random"))
            1 + rng.below(barren_random_max)
        else
            std.fmt.parseInt(usize, mode, 10) catch 0; // the table's other options are digits; anything else: none

        // the candidates in a fixed order, shuffled, the first `count` taken
        var candidates: [barren_candidates.len][]const u8 = barren_candidates;
        var k: usize = candidates.len;
        while (k > 1) {
            k -= 1;
            const j = rng.below(k + 1);
            std.mem.swap([]const u8, &candidates[k], &candidates[j]);
        }
        const chosen = allocator.dupe([]const u8, candidates[0..@min(count, candidates.len)]) catch return error.OutOfMemory;
        std.mem.sort([]const u8, chosen, {}, lessString);
        self.barren_dungeons = chosen;

        // a barren dungeon's boss reward, song and boss heart container go elsewhere in the seed (asked for in
        // testing): its boss spot, song spot (Sheik in Ice Cavern) and heart container hold rupees. With rewards /
        // songs anywhere that is the barren rule alone. With them kept at their own kind of spot, the dungeon's own
        // reward or song leaves those spots and may go anywhere outside the barren dungeons, so the others still fill
        // the remaining spots one for one. With them vanilla (heart containers not shuffled) the spot is shuffled in
        // for it.
        var displaced: std.ArrayList(ItemId) = .empty;
        for (self.world.locations.items, 0..) |*loc, i| {
            if (loc.category != .reward and loc.category != .song and loc.category != .heart_container) continue;
            const boss_dungeon: ?[]const u8 = for (boss_reward_spots) |spot| {
                if (std.mem.eql(u8, spot.location, loc.name)) break spot.dungeon;
            } else null;
            const dungeon = boss_dungeon orelse eventSpotDungeon(loc.name) orelse loc.dungeon orelse continue;
            if (!inList(dungeon, chosen)) continue;
            if (!self.is_shuffled[i]) {
                // Vanilla rewards or songs: the spot and its item join the shuffle
                try self.shuffled.append(allocator, i);
                self.is_shuffled[i] = true;
                self.fixed[i] = null;
                try self.pool.append(allocator, loc.vanilla);
            }
            self.barren[i] = true;
            const kept_to_own_spots = switch (loc.category) {
                .reward => !self.st.is(.shuffle_rewards, "anywhere"),
                .song => !self.st.is(.shuffle_songs, "anywhere"),
                else => false,
            };
            if (kept_to_own_spots) try displaced.append(allocator, loc.vanilla);
        }
        self.displaced = displaced.items;

        // the other spots of a barren dungeon that can take a rupee (a spot that can't, the way exclusions leave
        // such a spot, keeps what the other rules give it)
        const rupee = try self.world.items.intern(refill_fallback);
        for (self.shuffled.items) |i| {
            const loc = &self.world.locations.items[i];
            const dungeon = loc.dungeon orelse eventSpotDungeon(loc.name) orelse continue;
            if (!inList(dungeon, chosen)) continue;
            if (try self.allowed(i, rupee)) self.barren[i] = true;
        }
    }

    /// An item barren spot `i` can't hold. Barren dungeons hold rupees only (asked for in testing): no key item,
    /// boss reward, song, key ring or other junk. The dungeon's own small keys, boss key, map and compass stay
    /// allowed, since the settings keep those inside it (they are only shuffled there).
    fn barrenRefuses(self: *const Self, i: usize, item: ItemId) bool {
        const name = self.itemName(item);
        if (isRupeeName(name) and !logic.isProgression(item)) return false;
        // Maps & Compasses Anywhere, Barren Dungeons Too: maps and compasses may be there as well
        if (logic.mapItemOf(name) != null and self.st.is(.maps_compasses, "anywhere_barren")) return false;
        const at = std.mem.indexOfScalar(u8, name, '@') orelse return true;
        const dungeon = self.world.locations.items[i].dungeon orelse return true;
        return !std.mem.eql(u8, dungeon, name[at + 1 ..]);
    }

    /// Test seeds (`goggles_cli generate --place`): each chosen location keeps the chosen item and leaves the
    /// shuffle, and one copy of that item leaves the item pool, so the pool still fits the locations; the fill
    /// places everything else around them and its logic counts them like any unshuffled item. Returns a message
    /// saying what is wrong, or null when every placement was applied. Normal seeds have none, so this never
    /// changes their placements.
    pub fn applyTestPlacements(self: *Self, requests: []const seedinfo.TestPlacement) FillError!?[]const u8 {
        const allocator = self.allocator;
        for (requests) |request| {
            const location_index = for (self.world.locations.items, 0..) |*loc, i| {
                if (std.mem.eql(u8, loc.name, request.location) or std.mem.eql(u8, loc.id, request.location)) break i;
            } else {
                return std.fmt.allocPrint(allocator, "no location named \"{s}\" (use the name the spoiler log shows)", .{request.location}) catch error.OutOfMemory;
            };
            if (!self.is_shuffled[location_index]) try self.chooseShelfForTest(location_index);
            if (!self.is_shuffled[location_index]) {
                return std.fmt.allocPrint(allocator, "\"{s}\" isn't shuffled with these settings, so it can't take a chosen item", .{request.location}) catch error.OutOfMemory;
            }
            var pool_index: ?usize = null;
            for (self.pool.items, 0..) |item, i| {
                const display_name = self.world.itemNameById(allocator, item) catch return error.OutOfMemory;
                if (std.mem.eql(u8, self.world.items.name(item), request.item) or std.mem.eql(u8, display_name, request.item)) {
                    pool_index = i;
                    break;
                }
            }
            const ground_tier = if (pool_index == null) try self.takeExactTierForGroundOrFixedSpot(request.item, location_index) else null;
            const item = if (pool_index) |chosen_index| self.pool.orderedRemove(chosen_index) else ground_tier orelse (try self.takeItemFromOutsideThePool(request.item)) orelse {
                // a tier of an upgrade line isn't in the pool with Progressive Items: say what to place instead
                if (try self.progressiveLineOfName(request.item)) |chain| {
                    return std.fmt.allocPrint(allocator, "no \"{s}\" in the item pool: with Progressive Items on, place \"{s}\" (each copy gives the next tier)", .{ request.item, chain.display_name }) catch error.OutOfMemory;
                }
                return std.fmt.allocPrint(allocator, "no \"{s}\" left in the item pool (use the name the spoiler log shows; each copy can be placed once)", .{request.item}) catch error.OutOfMemory;
            };
            // why refused: a spot that can't choose the tier would give the first tier every time (test report,
            // PROGKOKIRI1 plan, before ground spots got the line's own pickup). The fill never puts them there
            // (allowed(), logic/progressive.zig).
            if (progressiveChainOf(self, item) != null and !canGiveProgressive(self.st, self.location(location_index))) {
                return std.fmt.allocPrint(allocator, "\"{s}\" can't hold \"{s}\": this big chest or invisible chest can't choose the tier, so it would always give the first one (put progressive items in small chests, items lying in the world, shop shelves or character/event checks)", .{ request.location, request.item }) catch error.OutOfMemory;
            }
            // why refused: a Bomb Bag behind a bombable rock can't be reached without itself, and a test seed with its
            // logic off softlocked that way (the base rule every seed keeps: markSpotsBehindBombRocks). Unless the game
            // starts with a bag (Starting Inventory)
            if (self.behind_bomb_rock[location_index] and self.isFirstBombBag(item) and !self.startsWithBombBag()) {
                return std.fmt.allocPrint(allocator, "\"{s}\" can't hold \"{s}\": it is behind a bombable rock, so it would need bombs to get the Bomb Bag", .{ request.location, request.item }) catch error.OutOfMemory;
            }
            // why refused: a dungeon's own map, compass or key outside it counts for nothing (the game credits the
            // dungeon Link is in): a test plan put a compass at Dampé's tour and it was never found
            if (!ownDungeonItemFitsLocation(self.location(location_index), self.itemName(item))) {
                return std.fmt.allocPrint(allocator, "\"{s}\" can't hold \"{s}\": a dungeon's own map, compass or key only counts in its own dungeon (boss keys, maps and compasses in its chests); set Maps & Compasses or the keys to Anywhere to place them elsewhere", .{ request.location, request.item }) catch error.OutOfMemory;
            }
            // why refused: magic arrows found before the Bow let Link shoot without it (markSpotsThatNeedTheBow)
            if (!self.needs_the_bow[location_index] and self.isMagicArrow(item) and !self.startsWithTheBow()) {
                return std.fmt.allocPrint(allocator, "\"{s}\" can't hold \"{s}\": magic arrows only go where the Bow is needed first, or the game would let you shoot them without a Bow", .{ request.location, request.item }) catch error.OutOfMemory;
            }
            // why refused: a test plan that forbids and places the same pair contradicts itself
            if (self.isRestricted(location_index, item)) {
                return std.fmt.allocPrint(allocator, "\"{s}\" can't hold \"{s}\": Item Restrictions forbid it", .{ request.location, request.item }) catch error.OutOfMemory;
            }
            const shuffled_position = std.mem.indexOfScalar(usize, self.shuffled.items, location_index).?;
            _ = self.shuffled.orderedRemove(shuffled_position);
            self.is_shuffled[location_index] = false;
            self.excluded[location_index] = false;
            self.user_excluded[location_index] = false;
            self.fixed[location_index] = item;
            self.forced[location_index] = item;
        }
        return null;
    }

    /// Test seeds only: a shop shelf Items Shuffled Per Shop didn't choose, asked for by a test placement, is shuffled
    /// too, with its price, and its own goods join the pool for the placement's item, so the pool still fits the
    /// locations. Why: which shelves are chosen comes from the seed and the settings, so a plan naming a shelf broke
    /// whenever either changed (the player's own window settings are a plan's base). Nothing for any other location,
    /// with Items Shuffled Per Shop off, or for a shelf only there under a story condition the logic doesn't know.
    fn chooseShelfForTest(self: *Self, location_index: usize) FillError!void {
        const loc = self.location(location_index);
        if (loc.kind != .shop or std.mem.eql(u8, self.st.choice(.shopsanity), "off")) return;
        if (self.world.shop_conditional.contains(loc.id)) return;
        self.shop_chosen[location_index] = true;
        self.shop_prices[location_index] = price(self.st.choice(.shop_prices), "shop", self.seed_key, loc.id, shop_price, 5);
        self.needsWalletFor(location_index, self.shop_prices[location_index].?);
        self.fixed[location_index] = null;
        self.shuffled.append(self.allocator, location_index) catch return error.OutOfMemory;
        self.is_shuffled[location_index] = true;
        self.pool.append(self.allocator, loc.vanilla) catch return error.OutOfMemory;
    }

    /// Test seeds only: a requested item the pool doesn't hold but the game has (by its key, e.g. "Bottle_BigPoe" for
    /// a Big Poe in a bottle at a start check), placed in place of one junk item taken out of the pool, so the pool
    /// still fills every check exactly. Why: some features need an item no seed shuffles to be tested quickly (the
    /// Big Poe buyer). Null when the game has no such item or the pool has no junk left.
    /// The upgrade line whose tier has key or name `name` ("Bomb Bag" -> Progressive Bomb Bag) when Progressive Items
    /// put that line's progressive item in the pool, else null. Only for test placement messages.
    fn progressiveLineOfName(self: *Self, name: []const u8) FillError!?*const progressive.Chain {
        for (0..self.world.items.count()) |i| {
            const id: ItemId = @intCast(i);
            const key = self.world.items.name(id);
            const display_name = self.world.itemNameById(self.allocator, id) catch return error.OutOfMemory;
            if (!std.mem.eql(u8, key, name) and !std.mem.eql(u8, display_name, name)) continue;
            const chain = progressive.chainOfTierItem(key) orelse continue;
            const line_item = self.world.items.lookup(chain.key) orelse continue;
            if (std.mem.indexOfScalar(ItemId, self.pool.items, line_item) != null) return chain;
        }
        return null;
    }

    /// Test seeds only: a tier of an upgrade line ("Ocarina of Time") asked for at an item lying in the world or a spot
    /// that can't choose the tier (a big or invisible chest). One copy of the line's progressive item
    /// leaves the pool and that exact tier is placed instead, so the pool still fits the locations and the logic
    /// counts the tier as owned there (progressive.tiersOwned). Why: the Ocarinas are always progressive, so no seed
    /// puts the Ocarina of Time itself on the ground (a progressive copy there is the line's own pickup), but how that
    /// Ocarina lies on the ground still needs checking in-game (test report: an Ocarina in Kokiri Forest behind an
    /// invisible block, from a 0.7.x seed). Null for any other request: a chest or event that can choose the tier
    /// gets the "place the progressive item" message instead.
    fn takeExactTierForGroundOrFixedSpot(self: *Self, requested_name: []const u8, location_index: usize) FillError!?ItemId {
        const spot = self.location(location_index);
        if (!isGroundSpot(spot) and canGiveProgressive(self.st, spot)) return null;
        const chain = (try self.progressiveLineOfName(requested_name)) orelse return null;
        const line_item = self.world.items.lookup(chain.key) orelse return null;
        const tier_item = for (0..self.world.items.count()) |i| {
            const id: ItemId = @intCast(i);
            const display_name = self.world.itemNameById(self.allocator, id) catch return error.OutOfMemory;
            if (std.mem.eql(u8, self.world.items.name(id), requested_name) or std.mem.eql(u8, display_name, requested_name)) break id;
        } else return null;
        const line_pool_index = std.mem.indexOfScalar(ItemId, self.pool.items, line_item) orelse return null;
        _ = self.pool.orderedRemove(line_pool_index);
        return tier_item;
    }

    fn takeItemFromOutsideThePool(self: *Self, item_key: []const u8) FillError!?ItemId {
        // an item no check holds isn't in the item list yet: added when the game has its item actor ("Item_<key>")
        const outside_item = self.world.items.lookup(item_key) orelse blk: {
            const item_actor = std.fmt.allocPrint(self.allocator, "Item_{s}", .{item_key}) catch return error.OutOfMemory;
            if (!self.world.actorExists(item_actor)) return null;
            break :blk self.world.items.intern(item_key) catch return error.OutOfMemory;
        };
        for (self.pool.items, 0..) |pool_item, i| if (self.isJunk(pool_item)) {
            _ = self.pool.orderedRemove(i);
            return outside_item;
        };
        return null;
    }

    fn boolArray(allocator: Allocator, n: usize) FillError![]bool {
        const out = allocator.alloc(bool, n) catch return error.OutOfMemory;
        @memset(out, false);
        return out;
    }

    fn optArray(allocator: Allocator, comptime T: type, n: usize) FillError![]?T {
        const out = allocator.alloc(?T, n) catch return error.OutOfMemory;
        @memset(out, null);
        return out;
    }

    pub fn location(self: *const Self, i: usize) *Location {
        return &self.world.locations.items[i];
    }

    pub fn itemName(self: *const Self, item: ItemId) []const u8 {
        return self.world.items.name(item);
    }

    pub fn isJunk(self: *const Self, item: ItemId) bool {
        return world_mod.isJunkName(self.itemName(item));
    }

    pub fn countUserExcluded(self: *const Self) usize {
        var n: usize = 0;
        for (self.user_excluded) |e| if (e) {
            n += 1;
        };
        return n;
    }

    /// Can location `i` be reached in state `s`? (its rule, and the wallet a high price needs)
    pub fn reachable(self: *const Self, i: usize, s: *logic.State) bool {
        if (!logic.check(s, self.rules[i])) return false;
        if (self.needs_giant_wallet[i]) return logic.giantWallet(s);
        if (self.needs_wallet[i]) return logic.adultWallet(s);
        return true;
    }

    /// Items Shuffled Per Shop (OotrR): N shelves per shop (1 to 4 at random with "random"), at the shop price,
    /// keeping one copy on sale of every shelf in shop_keep_one.
    fn chooseShopSlots(self: *Self) FillError!void {
        const mode = self.st.choice(.shopsanity);
        if (std.mem.eql(u8, mode, "off")) return;
        var key_buf: [1024]u8 = undefined;
        var rng = Rng.fromText(std.fmt.bufPrint(&key_buf, "shops|{s}", .{self.seed_key}) catch self.seed_key);
        const locs = self.world.locations.items;

        // shops by name, sorted; copies of each shelf actor over all shops
        var shop_names: std.ArrayList([]const u8) = .empty;
        var copies = std.StringHashMap(usize).init(self.allocator);
        for (locs) |loc| {
            if (loc.kind != .shop) continue;
            if (!inList(loc.shop.?, shop_names.items)) try appendItem([]const u8, &shop_names, self.allocator, loc.shop.?);
            const slot = copies.getOrPut(loc.vanilla_actor) catch return error.OutOfMemory;
            if (!slot.found_existing) slot.value_ptr.* = 0;
            slot.value_ptr.* += 1;
        }
        std.mem.sort([]const u8, shop_names.items, {}, lessString);

        for (shop_names.items) |shop| {
            var wanted: i64 = if (std.mem.eql(u8, mode, "random")) rng.intRange(1, 4) else std.fmt.parseInt(i64, mode, 10) catch 0;
            var slots: std.ArrayList(usize) = .empty;
            for (locs, 0..) |loc, i| {
                if (loc.kind == .shop and std.mem.eql(u8, loc.shop.?, shop)) try appendItem(usize, &slots, self.allocator, i);
            }
            std.mem.sort(usize, slots.items, locs, lessLocationId);
            rng.shuffle(usize, slots.items);
            for (slots.items) |i| {
                if (wanted <= 0) break;
                const loc = &locs[i];
                // may be missing under a story condition the logic doesn't know
                if (self.world.shop_conditional.contains(loc.id)) continue;
                // a shelf always there through complementary story conditions (the Kokiri Shop's copies before /
                // after the Deku Tree) keeps them, each AND-ed with sold-out (gamedata.addShopPresence)
                const count = copies.getPtr(loc.vanilla_actor).?;
                if (inList(loc.vanilla_actor, &shop_keep_one) and count.* <= 1) continue;
                count.* -= 1;
                self.shop_chosen[i] = true;
                self.shop_prices[i] = price(self.st.choice(.shop_prices), "shop", self.seed_key, loc.id, shop_price, 5);
                wanted -= 1;
            }
        }
        for (self.shop_prices, 0..) |p, i| {
            if (p) |v| self.needsWalletFor(i, v);
        }
    }

    /// Small Keys as key rings / Boss Keys outside their temple: which dungeons' keys become items of their own
    /// (logic.Options.key_ring / boss_key_item). Random Dungeons draws each one from the seed.
    fn chooseKeyItems(self: *Self) void {
        const st = self.st;
        if (keyRingMode(st)) {
            const mode = st.choice(.key_rings);
            var key_buf: [1024]u8 = undefined;
            var rng = Rng.fromText(std.fmt.bufPrint(&key_buf, "key_rings|{s}", .{self.seed_key}) catch self.seed_key);
            for (logic.key_dungeons, 0..) |_, i| {
                self.options.key_ring[i] = if (std.mem.eql(u8, mode, "choose"))
                    st.flag(key_ring_settings[i])
                else if (std.mem.eql(u8, mode, "random"))
                    rng.below(2) == 0
                else
                    true;
            }
        }
        if (bossKeyItemMode(st)) {
            for (logic.key_dungeons, 0..) |d, i| self.options.boss_key_item[i] = d.boss != null;
        }
    }

    /// Is the vanilla small key / boss key / map / compass `item` (its location's original item) shuffled?
    fn dungeonItemShuffled(self: *Self, dtype: DungeonItem, item: []const u8) bool {
        const st = self.st;
        const mode = st.choice(settingOf(dtype));
        if (std.mem.eql(u8, mode, "vanilla")) return false;
        // Maps & Compasses "Remove": their chests hold a Blue Rupee in place (removed_map_compass_item), not shuffled;
        // "Start With": the save has them and their chests take random items from the pool
        if (dtype == .maps_compasses) return !std.mem.eql(u8, mode, "remove");
        if (std.mem.eql(u8, mode, "own")) return ownDungeonModeShuffles(dtype);
        // the item's own dungeon ("Dungeon_SmallKey@ForestTemple"); keys outside the key dungeons (the Thieves'
        // Hideout's) stay where they are
        const at = std.mem.indexOfScalar(u8, item, '@') orelse return false;
        const i = logic.keyDungeonIndex(item[at + 1 ..]) orelse return false;
        return switch (dtype) {
            // Removed: every key dungeon's key chests get other items; key rings: only the dungeons with a ring
            .small_keys => std.mem.eql(u8, mode, "remove") or self.options.key_ring[i],
            // Ganon's Castle's boss key stays in its chest
            .boss_keys => logic.key_dungeons[i].boss != null,
            .maps_compasses => true,
        };
    }

    fn needsWalletFor(self: *Self, i: usize, p: i64) void {
        if (p > adult_wallet) self.needs_giant_wallet[i] = true;
        if (p > child_wallet) self.needs_wallet[i] = true;
    }

    /// Business Scrubs: each shuffled scrub's price, and the wallet it needs when that is above 99.
    fn chooseScrubPrices(self: *Self) FillError!void {
        if (!self.st.flag(.shuffle_scrubs)) return;
        const mode = self.st.choice(.scrub_prices);
        for (self.world.locations.items, 0..) |loc, i| {
            if (loc.category != .scrub) continue;
            const p = price(mode, "scrub", self.seed_key, loc.id, scrub_low_price, 1);
            self.scrub_prices[i] = p;
            self.needsWalletFor(i, p);
        }
    }

    fn isShuffledLocation(self: *Self, loc: *const Location, i: usize) FillError!bool {
        const st = self.st;
        const item = self.itemName(loc.vanilla);
        if (loc.kind == .shop) return self.shop_chosen[i];
        if (dungeonItemType(item)) |dtype| return self.dungeonItemShuffled(dtype, item);
        if (std.mem.eql(u8, item, "Sword_Kokiri") and !st.flag(.shuffle_kokiri_sword)) return false;
        if (inList(item, &upgrades) and !loc.upgrade_ok) return false;
        if (std.mem.eql(u8, item, "WeirdEgg") and !st.flag(.shuffle_weird_egg)) return false;
        if (inList(item, &always_vanilla)) return false;
        return categoryShuffled(st, loc);
    }

    fn replaceAll(self: *Self, from: []const u8, to: []const u8) FillError!void {
        const from_id = self.world.items.lookup(from) orelse return;
        const to_id = try self.world.items.intern(to);
        for (self.pool.items) |*item| {
            if (item.* == from_id) item.* = to_id;
        }
    }

    fn adjustPool(self: *Self) FillError!void {
        const st = self.st;
        const items = &self.world.items;
        // Ruto's Letter can't be delivered with an open Fountain (an empty bottle takes its place); Open Death
        // Mountain: the Kakariko gate and the Happy Mask Shop are open, Zelda's Letter has no use; Skip Child Zelda:
        // the Weird Egg's Cucco has no one to wake (replacementForUselessItem)
        for ([_][]const u8{ "Bottle_Letter", "ZeldaLetter", "WeirdEgg" }) |item| {
            if (replacementForUselessItem(st, item)) |replacement| try self.replaceAll(item, replacement);
        }
        if (st.flag(.shuffle_ocarinas)) {
            // Saria's bridge gift is switched off; her Fairy Ocarina replaces junk
            var key_buf: [1024]u8 = undefined;
            var rng = Rng.fromText(std.fmt.bufPrint(&key_buf, "ocarina|{s}", .{self.seed_key}) catch self.seed_key);
            var junk_at: std.ArrayList(usize) = .empty;
            for (self.pool.items, 0..) |item, i| if (items.isJunk(item)) try appendItem(usize, &junk_at, self.allocator, i);
            const fairy = try self.world.items.intern("Ocarina_Fairy");
            if (junk_at.items.len > 0) {
                self.pool.items[junk_at.items[rng.below(junk_at.items.len)]] = fairy;
            } else {
                try appendItem(ItemId, &self.pool, self.allocator, fairy);
            }
        }
        // (Maps & Compasses "Remove": their chests aren't shuffled, so none of them is in the pool)
        if (st.is(.maps_compasses, "start_with")) {
            // the save already has them (gamedata.plannedChanges); their checks get a random bonus
            var key_buf: [1024]u8 = undefined;
            var rng = Rng.fromText(std.fmt.bufPrint(&key_buf, "start_maps|{s}", .{self.seed_key}) catch self.seed_key);
            var weights: [start_with_bonus.len]f64 = undefined;
            for (start_with_bonus, 0..) |b, i| weights[i] = b.weight;
            for (self.pool.items) |*item| {
                if (dungeonItemType(items.name(item.*)) == .maps_compasses) {
                    item.* = try self.world.items.intern(start_with_bonus[rng.weighted(&weights)].item);
                }
            }
        }
        try self.keyPool();
        const pool_mode = st.choice(.item_pool);
        if (std.mem.eql(u8, pool_mode, "scarce") or std.mem.eql(u8, pool_mode, "minimal")) {
            const red = try self.world.items.intern("Rupee_Red");
            var pieces: usize = 0;
            var containers: usize = 0;
            for (self.pool.items) |*item| {
                const n = items.name(item.*);
                const counter = if (std.mem.eql(u8, n, "Heart_Piece")) &pieces else if (std.mem.eql(u8, n, "Heart_Container")) &containers else continue;
                counter.* += 1;
                if (std.mem.eql(u8, pool_mode, "minimal") or counter.* % 2 == 0) item.* = red;
            }
        }
        try self.makeLinesProgressive();
    }

    fn isTierOf(self: *const Self, item: ItemId, chain: *const progressive.Chain) bool {
        const line = progressive.chainOfTierItem(self.itemName(item)) orelse return false;
        return line == chain;
    }

    /// Progressive items (logic/progressive.zig): an upgrade line with a tier in the item pool becomes progressive.
    /// Every tier in the pool becomes a copy of the line's progressive item, and so does every unshuffled location
    /// that hands out one of its tiers and can branch (it is patched like a placement: forced). Why the unshuffled
    /// ones too: a vanilla Golden Scale at the fishing pond, caught before both shuffled copies are found, would have
    /// left the line one tier short. A line with nothing shuffled keeps its vanilla items, found in the game's order.
    /// Always on since 0.8.3 (the Progressive Items setting is built in: settings.built_in).
    fn makeLinesProgressive(self: *Self) FillError!void {
        for (&progressive.chains) |*chain| {
            var tier_in_pool = false;
            for (self.pool.items) |item| {
                if (self.isTierOf(item, chain)) tier_in_pool = true;
            }
            if (!tier_in_pool) continue;
            const copy = try self.world.items.intern(chain.key);
            for (self.pool.items) |*item| {
                if (self.isTierOf(item.*, chain)) item.* = copy;
            }
            for (self.fixed, 0..) |*fixed_item, i| {
                const vanilla_tier = fixed_item.* orelse continue;
                if (!self.isTierOf(vanilla_tier, chain)) continue;
                // a location that can't branch keeps its own tier (the logic counts it as one tier of the line)
                // a shop shelf too: an unshuffled shelf keeps selling its own goods
                if (!canGiveProgressive(self.st, self.location(i)) or self.location(i).kind == .shop) continue;
                fixed_item.* = copy;
                self.forced[i] = copy;
            }
        }
    }

    /// The keys in the pool for Small Keys / Boss Keys other than Vanilla and Own Dungeon: a key ring dungeon's small
    /// keys become its key ring (one of them; the others a Blue Rupee), a temple's boss key its own boss key item,
    /// and the removed keys Blue Rupees (a new save already holds them, gamedata.plannedChanges).
    fn keyPool(self: *Self) FillError!void {
        const st = self.st;
        const items = &self.world.items;
        const ring_mode = keyRingMode(st);
        const remove_keys = st.is(.small_keys, "remove");
        const boss_mode = bossKeyItemMode(st);
        const remove_boss = st.is(.boss_keys, "remove");
        const map_items = self.options.map_items;
        if (!ring_mode and !remove_keys and !boss_mode and !remove_boss and !map_items) return;
        const blue = try items.intern("Rupee_Blue");
        var ring_in_pool: [logic.key_dungeons.len]bool = @splat(false);
        for (self.pool.items) |*item| {
            const name = items.name(item.*);
            const dtype = dungeonItemType(name) orelse continue;
            const at = std.mem.indexOfScalar(u8, name, '@') orelse continue;
            const i = logic.keyDungeonIndex(name[at + 1 ..]) orelse continue;
            const d = logic.key_dungeons[i];
            switch (dtype) {
                .small_keys => {
                    if (remove_keys) {
                        item.* = blue;
                    } else if (ring_mode and self.options.key_ring[i]) {
                        item.* = if (ring_in_pool[i]) blue else d.ring.id();
                        ring_in_pool[i] = true;
                    }
                },
                .boss_keys => if (d.boss) |b| {
                    if (remove_boss) {
                        item.* = blue;
                    } else if (boss_mode) {
                        item.* = b.id();
                    }
                },
                .maps_compasses => {},
            }
        }
        // Maps & Compasses Anywhere: each map and compass becomes its dungeon's own item (logic.mapItemOf), placeable
        // anywhere; it counts for its dungeon wherever it is found (keyitems.zig)
        if (map_items) {
            for (self.pool.items) |*item| {
                const name = items.name(item.*);
                if (dungeonItemType(name) != .maps_compasses) continue;
                const at = std.mem.indexOfScalar(u8, name, '@') orelse continue;
                const d = logic.mapDungeonIndex(name[at + 1 ..]) orelse continue;
                item.* = try items.intern(try logic.mapItemKey(self.allocator, d, std.mem.startsWith(u8, name, "Dungeon_Compass")));
            }
        }
        if (!ring_mode) return;
        // a key ring dungeon whose small keys the scan didn't find (none shuffled) still gets its ring, in place of junk
        var key_buf: [1024]u8 = undefined;
        var rng = Rng.fromText(std.fmt.bufPrint(&key_buf, "key_ring_junk|{s}", .{self.seed_key}) catch self.seed_key);
        for (logic.key_dungeons, 0..) |d, i| {
            if (!self.options.key_ring[i] or ring_in_pool[i]) continue;
            var junk_at: std.ArrayList(usize) = .empty;
            for (self.pool.items, 0..) |item, k| if (items.isJunk(item)) try appendItem(usize, &junk_at, self.allocator, k);
            if (junk_at.items.len == 0) return error.PlacementFailed;
            self.pool.items[junk_at.items[rng.below(junk_at.items.len)]] = d.ring.id();
        }
    }

    /// Skip Child Zelda: can a new save simply own `item` (its "obtained" flag plus a pouch count of 1)?
    pub fn grantable(self: *Self, item: ItemId) FillError!bool {
        if (self.grantable_cache.get(item)) |v| return v;
        const name = self.itemName(item);
        var ok = std.mem.indexOfScalar(u8, name, '@') == null and !isReward(name) and !startsWithAny(name, &start_deny_prefixes);
        if (ok and !isSong(name)) {
            const actor = try self.world.actorFor(self.allocator, name, .event);
            ok = if (actor) |a| try gamedata.pouchEntryExists(self.world, a) else false;
        }
        self.grantable_cache.put(item, ok) catch return error.OutOfMemory;
        return ok;
    }

    /// Can a shelf sell `item` once? A bought shelf is hidden by its item's IsGet flag, so the item must exist once
    /// in the seed (a second Piece of Heart found elsewhere would hide an unbought shelf) and have that flag.
    pub fn soldOnce(self: *Self, item: ItemId) FillError!bool {
        if (self.sold_once_cache.get(item)) |v| return v;
        if (self.copies == null) {
            var copies = std.AutoHashMap(ItemId, usize).init(self.allocator);
            for (self.pool.items) |p| try countUp(&copies, p);
            for (self.fixed) |f| if (f) |x| try countUp(&copies, x);
            self.copies = copies;
        }
        const name = self.itemName(item);
        var ok = false;
        if (try self.world.actorFor(self.allocator, name, .event)) |actor| {
            // bottles: filling an empty bottle (milk, fish, ...) may set the same flag and hide an unbought shelf
            ok = (self.copies.?.get(item) orelse 0) <= 1 and !std.mem.startsWith(u8, name, "Bottle") and
                self.world.actorExists(actor) and try gamedata.isGetExists(self.world, actor);
        }
        self.sold_once_cache.put(item, ok) catch return error.OutOfMemory;
        return ok;
    }

    /// Potsanity: the actor whose IsGet flag shows that the one copy of `item` in this seed has been found, or null.
    /// A pot holding such an item is gone once the flag is set (patches.zig, the .pot case), so the pot that comes back
    /// on every visit can't hand the item out twice. Why these items only: the item a pot drops keeps no save flag of
    /// its own, so the only proof that it was picked up is owning it, and that proves it only for an item
    /// - there is one of in the seed (its copies, the fixed spots' included),
    /// - that isn't junk or a bottle (the game's own drops, shops and bottle fillings set those flags too),
    /// - that isn't a progressive tier (its flag is a tier's, which another copy of the line may set),
    /// - whose flag no other item of the seed sets and the game doesn't hand out outside the seed's items
    ///   (pots_never_wait_for_owning: the Deku and Hylian Shields and the tunics on sale, the masks the Happy Mask
    ///   Shop lends; the Mirror Shield, sold nowhere, waits in its pot as the boots do).
    /// A pot waiting for its item without these could vanish before its item was found.
    pub fn ownedOnceActor(self: *Self, item: ItemId) FillError!?[]const u8 {
        const item_name = self.itemName(item);
        if (progressiveChainOf(self, item) != null) return null;
        if (world_mod.isJunkName(item_name) or std.mem.startsWith(u8, item_name, "Bottle")) return null;
        const copies = try self.seedItemCopies();
        if ((copies.get(item) orelse 0) != 1) return null;
        const owned_actor = (try self.actorWhoseIsGetShowsOwned(item)) orelse return null;
        for (pots_never_wait_for_owning) |prefix| if (std.mem.startsWith(u8, owned_actor, prefix)) return null;
        var other_items = copies.keyIterator();
        while (other_items.next()) |other_item| {
            if (other_item.* == item) continue;
            const other_owned_actor = (try self.actorWhoseIsGetShowsOwned(other_item.*)) orelse continue;
            if (std.mem.eql(u8, other_owned_actor, owned_actor)) return null;
        }
        return owned_actor;
    }

    /// The actors (by name start) whose ownership the game also hands out apart from the seed's items: the shields
    /// and tunics the shops always sell (shop_keep_one) and the masks the Happy Mask Shop lends. Not the Mirror
    /// Shield: no shop sells it, so owning it proves its one copy was found.
    const pots_never_wait_for_owning = [_][]const u8{
        "Weapon_Shield_Deku", "Weapon_Shield_Hylian", "Armor_Adult_Goron", "Armor_Adult_Zora", "Armor_Goron",
        "Armor_Zora",         "Armor_Child_Mask_",
    };

    /// How many copies of each item the seed has (pool and fixed spots).
    fn seedItemCopies(self: *Self) FillError!*const std.AutoHashMap(ItemId, usize) {
        if (self.copies == null) {
            var copies = std.AutoHashMap(ItemId, usize).init(self.allocator);
            for (self.pool.items) |p| try countUp(&copies, p);
            for (self.fixed) |f| if (f) |x| try countUp(&copies, x);
            self.copies = copies;
        }
        return &self.copies.?;
    }

    /// The actor whose IsGet flag the game sets when `item` is owned, or null when none is known: the item's own
    /// (event) actor, or else the equipment it puts on Link, whose flag the game sets instead (the Hover Boots
    /// "Item_HoverBoot" set IsGet.Armor_Adult_HoverBoot, the Bow IsGet.Weapon_Range_Bow, the Lens of Truth
    /// IsGet.Armor_GlassTruth: Longshot saves, core/seedchecklist.zig). Null as well when several equipment actors fit.
    fn actorWhoseIsGetShowsOwned(self: *Self, item: ItemId) FillError!?[]const u8 {
        if (self.owned_flag_actor_cache.get(item)) |cached| return cached;
        const found = try self.findActorWhoseIsGetShowsOwned(item);
        self.owned_flag_actor_cache.put(self.allocator, item, found) catch return error.OutOfMemory;
        return found;
    }

    fn findActorWhoseIsGetShowsOwned(self: *Self, item: ItemId) FillError!?[]const u8 {
        const event_actor = (try self.world.actorFor(self.allocator, self.itemName(item), .event)) orelse return null;
        if (try gamedata.isGetExists(self.world, event_actor)) return event_actor;
        const base_name = world_mod.canon(event_actor);
        var found: ?[]const u8 = null;
        for (equipment_actor_prefixes) |prefix| {
            const candidate = std.fmt.allocPrint(self.allocator, "{s}{s}", .{ prefix, base_name }) catch return error.OutOfMemory;
            if (!try gamedata.isGetExists(self.world, candidate)) continue;
            if (found != null) return null;
            found = candidate;
        }
        return found;
    }

    const equipment_actor_prefixes = [_][]const u8{ "Weapon_", "Armor_", "Armor_Adult_", "Armor_Child_" };

    fn countUp(map: *std.AutoHashMap(ItemId, usize), item: ItemId) FillError!void {
        const slot = map.getOrPut(item) catch return error.OutOfMemory;
        if (!slot.found_existing) slot.value_ptr.* = 0;
        slot.value_ptr.* += 1;
    }

    /// The game's own world pickup for consumable `item` (it falls when dropped), or null.
    pub fn nativeDrop(self: *Self, item: ItemId) FillError!?[]const u8 {
        const name = self.itemName(item);
        var actor: ?[]const u8 = null;
        for (native_drops) |d| if (std.mem.eql(u8, d.item, name)) {
            actor = d.actor;
        };
        if (actor == null) actor = try self.world.actorFor(self.allocator, name, .world);
        const a = actor orelse return null;
        return if (std.mem.startsWith(u8, a, "Obj_") and self.world.actorExists(a)) a else null;
    }

    /// Junk a Gold Skulltula can't drop (no floating form, no pickup of its own).
    pub fn gsRefuses(self: *Self, item: ItemId) FillError!bool {
        if (self.gs_refuses_cache.get(item)) |v| return v;
        const name = self.itemName(item);
        const v = world_mod.isJunkName(name) and !inList(name, &gs_floating_junk) and (try self.nativeDrop(item)) == null;
        self.gs_refuses_cache.put(item, v) catch return error.OutOfMemory;
        return v;
    }

    /// Must `item` be placed where child Link reaches it by himself (Filler.keepSpotsChildReaches)? Why (a player's
    /// report): the logic let the Kokiri Sword lie on the Death Mountain Crater Piece of Heart, which takes adult Link
    /// and the Hover Boots, because with an adult start or an open Door of Time adult Link counts as reachable.
    /// - The Kokiri Sword, always: child Link's sword.
    /// - With the Door of Time closed, what opens it (the Song of Time, an Ocarina, the three Spiritual Stones) and
    ///   child Link's equipment (the Slingshot, the Boomerang, the Bomb Bag): found as child, before the door.
    pub fn mustBeFoundAsChild(self: *const Self, item: ItemId) bool {
        const name = self.itemName(item);
        const always = [_]logic.Item{.Sword_Kokiri};
        for (always) |child_item| if (std.mem.eql(u8, name, @tagName(child_item))) return true;
        if (self.options.open_door) return false;
        const before_the_door = [_]logic.Item{
            .Melody_TimeSong, .Progressive_Ocarina, .Ocarina_Fairy,       .Ocarina_Time,
            .Range_SlingShot, .Boomerang,           .Progressive_BombBag, .BombBag_Small,
        } ++ logic.child_stones;
        for (before_the_door) |child_item| if (std.mem.eql(u8, name, @tagName(child_item))) return true;
        return false;
    }

    /// May `loc` hold a dungeon's own item (`name` "<item>@<dungeon>": its map, compass or keys as the game's generic
    /// ones)? Only inside that dungeon: the game credits a generic map, compass or key to the dungeon Link is in, so
    /// anywhere else it counts for nothing (0.8.6 report: a compass at Dampé's gravedigging tour was never found).
    /// Boss keys, maps and compasses only count when a chest's opening gives them (qol.zig
    /// patchSmallChestDungeonItems); a pickup only puts them in the pouch.
    pub fn ownDungeonItemFitsLocation(loc: *const Location, name: []const u8) bool {
        const at = std.mem.indexOfScalar(u8, name, '@') orelse return true;
        const dungeon = loc.dungeon orelse return false;
        if (!std.mem.eql(u8, dungeon, name[at + 1 ..])) return false;
        const dtype = dungeonItemType(name);
        if (dtype == .boss_keys or dtype == .maps_compasses) return loc.kind == .chest;
        return true;
    }

    /// May shuffled location `i` receive `item`?
    pub fn allowed(self: *Self, i: usize, item: ItemId) FillError!bool {
        const st = self.st;
        const loc = self.location(i);
        const name = self.itemName(item);
        const dtype = dungeonItemType(name);
        // excluded: never progression, keys or boss rewards (maps and compasses only show the map, so they may)
        if (self.excluded[i] and (logic.isProgression(item) or isReward(name) or dtype == .small_keys or dtype == .boss_keys)) return false;
        if (self.barren[i] and self.barrenRefuses(i, item)) return false;
        if (self.isRestricted(i, item)) return false;
        if (self.behind_bomb_rock[i] and self.isFirstBombBag(item)) return false;
        if (!self.needs_the_bow[i] and self.isMagicArrow(item) and !self.startsWithTheBow()) return false;
        const own_dungeon = std.mem.indexOfScalar(u8, name, '@');
        // Skip Child Zelda's start checks take any item except own-dungeon items: one a save default can hold is set
        // in the new save, any other is handed over when the game starts (faststart.giveAtStart)
        if (self.start_locs[i] and own_dungeon != null) return false;
        if (progressive.chainOfProgressiveItem(name)) |chain| {
            // a progressive item needs a hand-over that branches on what the player owns (logic/progressive.zig)
            if (!canGiveProgressive(st, loc)) return false;
            // without logic nothing makes sure a three-tier line's chest copy is opened with one copy owned (the
            // fill's chest rule, Filler.keepChestsThatNeedOneCopy)
            if (chain.chestNeedsOneCopy() and loc.kind == .chest and st.is(.logic_rules, "none")) return false;
        }
        if (logic.keyItemOf(name)) |k| {
            // handed over at the start (Skip Child Zelda) it would skip the item get that applies it
            if (self.start_locs[i]) return false;
            const mode = st.choice(if (k.ring) .small_keys else .boss_keys);
            if (std.mem.eql(u8, mode, "any_dungeon") and loc.dungeon == null) return false;
            if (std.mem.eql(u8, mode, "overworld") and loc.dungeon != null) return false;
        }
        if (dropsTokenPickup(loc) and try self.gsRefuses(item)) return false;
        // Dampé's dig spots hand their item over with the tour's own hand-over call, which creates the named actor in
        // Link's hands: an Ocarina's Item_ actor is the equipment Link wears, which crashed a hand-over (patches.zig
        // writePatches says why), and the dig spots have no display-actor swap
        if (loc.category == .dig and World.wornEquipmentBase(name) != null) return false;
        // a barren dungeon's boss spot and song spot take junk like any other spot, and their displaced reward or
        // song goes to an ordinary spot (chooseBarrenDungeons)
        const is_reward_loc = loc.category == .reward and !self.barren[i];
        const is_song_loc = loc.category == .song and !self.barren[i];
        const displaced = std.mem.indexOfScalar(ItemId, self.displaced, item) != null;
        if (!st.is(.shuffle_rewards, "anywhere")) {
            if (isReward(name) and !displaced) return is_reward_loc;
            if (is_reward_loc) return false;
        }
        if (isSong(name) and !displaced) {
            if (st.is(.shuffle_songs, "song")) return is_song_loc;
        } else if (is_song_loc and st.is(.shuffle_songs, "song")) {
            return false;
        }
        if (std.mem.eql(u8, name, "Range_SlingShot") and st.is(.open_forest, "closed")) {
            // the Deku Tree needs it and a closed forest cannot be left before the Deku Tree is done
            const forest = loc.region != null and logic.isForestRegion(loc.region.?);
            if (!isDekuSlingshotChest(loc, &self.world.items) and (loc.dungeon != null or !forest)) return false;
        }
        if (own_dungeon != null) return ownDungeonItemFitsLocation(loc, name);
        if (loc.kind == .shop) {
            // a shelf needs a pouch actor with its own pack
            if (world_mod.isJunkName(name)) return true; // the shelf keeps its normal goods
            if (inList(name, &shop_forbidden) or isReward(name)) return false;
            // a progressive item: the shelf sells a stand-in item of its own, so any number of copies can be on shelves
            // (generator/progressive_pickups.zig)
            if (progressive.chainOfProgressiveItem(name) != null) return true;
            return self.soldOnce(item);
        }
        return true;
    }
};

fn appendItem(comptime T: type, list: *std.ArrayList(T), allocator: Allocator, item: T) FillError!void {
    list.append(allocator, item) catch return error.OutOfMemory;
}

/// A rupee item (Rupee_Green, Rupee_Blue, Rupee_Red, Rupee_Purple, Rupee_Gold...): what a barren dungeon holds.
fn isRupeeName(name: []const u8) bool {
    return std.mem.startsWith(u8, name, "Rupee_");
}

fn lessString(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn lessLocationId(locs: []Location, a: usize, b: usize) bool {
    return std.mem.order(u8, locs[a].id, locs[b].id) == .lt;
}

/// The Deku Tree's own Slingshot chest (room 2), opened before the Slingshot is ever needed.
pub fn isDekuSlingshotChest(loc: *const Location, items: *const world_mod.ItemTable) bool {
    const dungeon = loc.dungeon orelse return false;
    return std.mem.eql(u8, dungeon, "InsideTheDekuTree") and loc.kind == .chest and items.is(loc.vanilla, "Range_SlingShot");
}

/// A location's logic rule (rando/logic.py location_rule).
pub fn locationRuleFor(loc: *const Location, items: *const world_mod.ItemTable) logic.LocationRule {
    if (loc.rule_key) |key| return .{ .special = key };
    const region = loc.region orelse return .never;
    if (loc.kind == .rupee and std.mem.eql(u8, region, "ZoraDomain")) return .zora_domain_pool;
    if (isDekuSlingshotChest(loc, items)) return .deku_slingshot_chest;
    if (std.mem.eql(u8, region, "GanonCastle") and loc.kind == .gs) return .adult_only;
    if (loc.dungeon) |dungeon| {
        const done = logic.dungeonRule(dungeon) orelse return .never;
        var gs: logic.LocationRule.GsTool = .none;
        if (loc.kind == .gs) gs = if (loc.ages.only(true, false)) .boomerang else .hookshot;
        return .{ .dungeon = .{ .done = done, .gs = gs } };
    }
    if (loc.category == .fountain_fairy) {
        if (logic.fairyFountainOf(region)) |fountain| {
            return .{ .fountain_fairy = .{ .fountain = fountain, .child = loc.ages.child, .adult = loc.ages.adult } };
        }
    }
    if (std.mem.eql(u8, loc.id, gv_silver_boulder_chest_id)) return .gv_silver_boulder_chest;
    if (isColossusHandChest(loc.id)) return .{ .dungeon = .{ .done = .spirit_done, .gs = .none } };
    const r = logic.regionByName(region) orelse return .never;
    const kf_free = std.mem.eql(u8, region, "KokiriForest") and loc.kind == .chest and
        (items.is(loc.vanilla, "Sword_Kokiri") or std.mem.eql(u8, loc.get_event, "KokiriForest_TreasureBox_NaviChatOff"));
    return .{ .overworld = .{
        .region = r,
        .child = loc.ages.child and childCanReach(loc, r),
        .adult = loc.ages.adult,
        .kf_free = kf_free,
        .is_gs = loc.kind == .gs,
        .bean_gs = std.mem.indexOf(u8, loc.presence, "MagicBeanSoil") != null,
        .in_storms_grotto = isStormsGrottoSpot(loc.id),
        .needs_lens = isInvisibleChest(loc.id),
    } };
}

/// The spots inside the overworld grottos whose cover only the Song of Storms lifts (OotrR can_open_storm_grotto,
/// Clawshot's remake grottos; the covers are in the game dump). Before 0.8.8 they needed only what their area's
/// other grottos need.
const storms_grotto_spot_ids = [_][]const u8{
    // Gerudo Valley, the fortress bank: the chest, the invisible chest and four pots (adult map)
    "stage:GerudoValley:17750686910716887133",  "stage:GerudoValley:18413589940135955604",
    "stage:GerudoValley:6896071498853277403",   "stage:GerudoValley:3407692112799570510",
    "stage:GerudoValley:15334540056586068351",  "stage:GerudoValley:10851977283896645114",
    // Zora's River: four pots on each age's map
    "stage:ZoraRiver:10869334366827386783",     "stage:ZoraRiver:8953658065056150046",
    "stage:ZoraRiver:12253865241549498327",     "stage:ZoraRiver:4776081376285256939",
    "stage:ZoraRiver:5730330007630899881",      "stage:ZoraRiver:5095784848033030406",
    "stage:ZoraRiver:13505325356541728049",     "stage:ZoraRiver:8980910965654538945",
    // Hyrule Castle: the Gold Skulltula and two pots
    "stage:HyruleCastle:9162653017526462607",   "stage:HyruleCastle:4993011432510724566",
    "stage:HyruleCastle:6050451915923533728",
    // Death Mountain Trail: six rupees
    "stage:DeathMountainTrail:12472730518306029279", "stage:DeathMountainTrail:17286901874670360605",
    "stage:DeathMountainTrail:5008999164523690598",  "stage:DeathMountainTrail:6307624256587354938",
    "stage:DeathMountainTrail:991975198297951915",   "stage:DeathMountainTrail:9972535766636368278",
    // Hyrule Field: the ReDead grotto chest
    "stage:HyruleField:5755485285664292988",
    // Sacred Forest Meadow: the Wolfos grotto chest
    "stage:SacredForestMeadow:7995233962349162969",
};

fn isStormsGrottoSpot(id: []const u8) bool {
    for (storms_grotto_spot_ids) |grotto_spot_id| {
        if (std.mem.eql(u8, id, grotto_spot_id)) return true;
    }
    return false;
}

/// Gerudo Valley's storms grotto invisible chest (Obj_TBox_GlassTruth_A_01): only the Lens of Truth shows it (OotrR,
/// Clawshot). A location's vanilla_actor is the item it holds, not its chest, so it is named here.
fn isInvisibleChest(id: []const u8) bool {
    return std.mem.eql(u8, id, "stage:GerudoValley:18413589940135955604");
}

/// Gerudo Valley Chest 4 (GV_chest_5 in OotrR): under the river behind the silver boulder (logic.LocationRule).
const gv_silver_boulder_chest_id = "stage:GerudoValley:6463521162691873710";
/// The chests on the Colossus statue's hands (Silver Gauntlets, Mirror Shield): their maps are the Desert Colossus
/// folder's, but they are opened from inside the Spirit Temple (OotrR, Clawshot), so they follow the temple's rule.
/// Before 0.8.8 a child with the Requiem of Spirit and bombs counted as reaching them.
const colossus_hand_chest_ids = [_][]const u8{
    "stage:DesertColossus:2490063409521505179",
    "stage:DesertColossus:10012167258643363548",
};

fn isColossusHandChest(id: []const u8) bool {
    for (colossus_hand_chest_ids) |hand_chest_id| {
        if (std.mem.eql(u8, id, hand_chest_id)) return true;
    }
    return false;
}


/// Does a spot's child copy count for child Link? The child maps hold copies of spots child Link can't get to
/// (report: 0.8.5 seed R46444UN7F, Closed Door of Time: the logic put the Kokiri Emerald and the Zora's Sapphire in
/// the crater and the Goron Ruby in the valley's river, so child Link could never open the Door of Time). As OotrR
/// does (remake_world.inaccessible_child_actor):
/// * Death Mountain Crater: a spot both ages have counts for adult Link only (the lower crater, its grottos and the
///   rupees around the central platform are across lava). Unlike OotrR, a spot only the child map has (the pots and
///   the Gold Skulltulas by the entrances and the Bolero of Fire pad) stays child Link's: left out, those two
///   Skulltulas' tokens would leave a 100-token bridge out of reach.
/// * Gerudo Valley: the fortress bank past the broken bridge (west of x = -15, at y = 80 and above, its grotto
///   included) is adult Link's; the river ledges and the crate ledge stay child Link's.
fn childCanReach(loc: *const Location, region: logic.Region) bool {
    return switch (region) {
        .DeathMountainCrater => !loc.ages.adult,
        .GerudoValley => !(loc.pos[0] < -15 and loc.pos[1] >= 80),
        else => true,
    };
}

test "child Link's copies of the crater's shared spots and the valley's far bank don't count; the boulder chest needs adult tools" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var items = try world_mod.ItemTable.init(arena.allocator());
    const rupee = try items.intern("Rupee_Green");
    const crater_rupee = Location{ .id = "stage:DeathMountainCrater:6794008535785537922", .name = "Death Mountain Crater Freestanding Rupee 7", .region = "DeathMountainCrater", .dungeon = null, .kind = .rupee, .category = .rupee, .ages = .{ .child = true, .adult = true }, .vanilla = rupee, .vanilla_actor = "Obj_Rupee_Green", .pos = .{ 5.7, 117.6, 6.2 } };
    const crater_rupee_rule = locationRuleFor(&crater_rupee, &items).overworld;
    try std.testing.expect(!crater_rupee_rule.child and crater_rupee_rule.adult);
    // a Gold Skulltula only the child crater map has stays child Link's
    const crater_skulltula = Location{ .id = "stage:DeathMountainCrater:1", .name = "Death Mountain Crater Gold Skulltula 1", .region = "DeathMountainCrater", .dungeon = null, .kind = .gs, .category = .gs, .ages = .{ .child = true }, .vanilla = rupee, .vanilla_actor = "Obj_Token_Gold", .pos = .{ -2.9, 128.2, 48.7 } };
    try std.testing.expect(locationRuleFor(&crater_skulltula, &items).overworld.child);
    // the valley: the far bank's chest is adult Link's, the crate ledge's both ages'
    const far_bank_chest = Location{ .id = "stage:GerudoValley:17750686910716887133", .name = "Gerudo Valley Chest 1", .region = "GerudoValley", .dungeon = null, .kind = .chest, .category = .chest, .ages = .{ .child = true, .adult = true }, .vanilla = rupee, .vanilla_actor = "TBox_Rupee_Green", .pos = .{ -47.3, 84.0, -46.0 } };
    try std.testing.expect(!locationRuleFor(&far_bank_chest, &items).overworld.child);
    const ledge_chest = Location{ .id = "stage:GerudoValley:15856256242099990922", .name = "Gerudo Valley Chest 3", .region = "GerudoValley", .dungeon = null, .kind = .chest, .category = .chest, .ages = .{ .child = true, .adult = true }, .vanilla = rupee, .vanilla_actor = "Obj_Heart_Piece", .pos = .{ -9.5, 90.5, 35.0 } };
    try std.testing.expect(locationRuleFor(&ledge_chest, &items).overworld.child);
    const boulder_chest = Location{ .id = gv_silver_boulder_chest_id, .name = "Gerudo Valley Chest 4", .region = "GerudoValley", .dungeon = null, .kind = .chest, .category = .chest, .ages = .{ .child = true, .adult = true }, .vanilla = rupee, .vanilla_actor = "Item_ScrubBusinessSeed", .pos = .{ 31.2, -22.6, 37.0 } };
    try std.testing.expect(locationRuleFor(&boulder_chest, &items) == .gv_silver_boulder_chest);
}

test "grottos, hand chests, unreachable pots, and one chest shown by two map spots" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var items = try world_mod.ItemTable.init(arena.allocator());
    const rupee = try items.intern("Rupee_Green");
    // a storms grotto spot needs the Song of Storms, the valley's invisible chest also the Lens
    const grotto_rupee = Location{ .id = "stage:DeathMountainTrail:12472730518306029279", .name = "Death Mountain Trail Freestanding Rupee 1", .region = "DeathMountainTrail", .dungeon = null, .kind = .rupee, .category = .rupee, .ages = .{ .child = true, .adult = true }, .vanilla = rupee, .vanilla_actor = "Obj_Rupee_Blue" };
    const grotto_rule = locationRuleFor(&grotto_rupee, &items);
    try std.testing.expect(grotto_rule.overworld.in_storms_grotto and !grotto_rule.overworld.needs_lens);
    var grotto_options = logic.Options{ .start_adult = true };
    var grotto_state = try logic.State.init(std.testing.allocator, logic.item_count, &grotto_options);
    defer grotto_state.deinit(std.testing.allocator);
    grotto_state.add(logic.Item.BombBag_Small.id());
    try std.testing.expect(!logic.check(&grotto_state, grotto_rule));
    grotto_state.add(logic.Item.Ocarina_Fairy.id());
    grotto_state.add(logic.Item.Melody_StormSong.id());
    grotto_state.clearCache();
    try std.testing.expect(logic.check(&grotto_state, grotto_rule));
    const invisible_chest = Location{ .id = "stage:GerudoValley:18413589940135955604", .name = "Gerudo Valley Chest 2", .region = "GerudoValley", .dungeon = null, .kind = .chest, .category = .chest, .ages = .{ .adult = true }, .vanilla = rupee, .vanilla_actor = "Obj_Rupee_Purple" };
    const invisible_rule = locationRuleFor(&invisible_chest, &items).overworld;
    try std.testing.expect(invisible_rule.in_storms_grotto and invisible_rule.needs_lens);

    // the Colossus hand chests follow the Spirit Temple
    const hand_chest = Location{ .id = colossus_hand_chest_ids[0], .name = "Desert Colossus Chest 1", .region = "DesertColossus", .dungeon = null, .kind = .chest, .category = .chest, .ages = .{ .child = true, .adult = true }, .vanilla = rupee, .vanilla_actor = "Obj_Rupee_Green" };
    try std.testing.expect(locationRuleFor(&hand_chest, &items).dungeon.done == .spirit_done);
    // the pots nobody can collect are never checks
    try std.testing.expect(world_mod.isUnreachableSpot(14131098108744088630));
    try std.testing.expect(!world_mod.isUnreachableSpot(11141668837643914565));

    // the copies world.same_chests joins are different spots, and the castle map is child Link's only
    for (world_mod.same_chests) |pair| {
        try std.testing.expect(pair.copy_hash != pair.original_hash);
        try std.testing.expect(!pair.ages.child and pair.ages.adult);
    }
    const castle_ages = world_mod.overworldFolderAges("HyruleCastle").?;
    try std.testing.expect(castle_ages.child and !castle_ages.adult);
    try std.testing.expect(world_mod.overworldFolderAges("KakarikoVillage") == null);
}

// ------------------------------------------------------------------------------------------------- the filler

pub const Sweep = struct {
    state: logic.State,
    /// per location: collected in the sweep
    got: []bool,
    /// the locations collected in each sphere, in order
    spheres: std.ArrayList(std.ArrayList(usize)),
};

pub const Filler = struct {
    allocator: Allocator,
    plan: *Plan,
    rng: Rng,
    /// per location: the item placed there
    placed: []?ItemId,
    /// placement order (Python's dict order, used where it mattered)
    order: std.ArrayList(usize),
    no_logic: bool,
    progress: *Progress,

    const Self = @This();

    pub fn init(allocator: Allocator, plan: *Plan, seed: u64, progress: *Progress) FillError!Self {
        return Self{
            .allocator = allocator,
            .plan = plan,
            .rng = Rng.init(seed),
            .placed = try Plan.optArray(allocator, ItemId, plan.rules.len),
            .order = .empty,
            .no_logic = plan.st.is(.logic_rules, "none"),
            .progress = progress,
        };
    }

    fn place(self: *Self, i: usize, item: ItemId) FillError!void {
        if (self.placed[i] == null) try appendItem(usize, &self.order, self.allocator, i);
        self.placed[i] = item;
    }

    /// The item at each location: fixed ones and placed ones.
    pub fn contents(self: *const Self) FillError![]?ItemId {
        const out = self.allocator.dupe(?ItemId, self.plan.fixed) catch return error.OutOfMemory;
        for (self.placed, 0..) |p, i| {
            if (p) |item| out[i] = item;
        }
        return out;
    }

    /// Collects everything reachable starting from `base` items, with the items at `contents`.
    pub fn sweep(self: *Self, base: []const ItemId, items_at: []const ?ItemId) FillError!Sweep {
        return self.sweepWith(base, items_at, &self.plan.options);
    }

    /// A sweep under other logic options than the seed's (keepSpotsChildReaches: child Link only). `options` must
    /// outlive the returned state.
    fn sweepWith(self: *Self, base: []const ItemId, items_at: []const ?ItemId, options: *const logic.Options) FillError!Sweep {
        var s = try logic.State.init(self.allocator, self.plan.world.items.count(), options);
        // Starting Inventory: owned from the start, in every sweep (the fill's, the checks', the hints')
        for (self.plan.start_inventory) |item| s.addKeepingCache(item);
        for (base) |item| s.addKeepingCache(item);
        const got = try Plan.boolArray(self.allocator, items_at.len);
        var spheres: std.ArrayList(std.ArrayList(usize)) = .empty;
        var new: std.ArrayList(usize) = .empty;
        while (true) {
            new.clearRetainingCapacity();
            // every rule is checked on the state at the start of the sphere, then the sphere's items are added
            for (items_at, 0..) |item, i| {
                if (item == null or got[i]) continue;
                if (self.plan.reachable(i, &s)) try appendItem(usize, &new, self.allocator, i);
            }
            if (new.items.len == 0) break;
            var sphere: std.ArrayList(usize) = .empty;
            sphere.appendSlice(self.allocator, new.items) catch return error.OutOfMemory;
            spheres.append(self.allocator, sphere) catch return error.OutOfMemory;
            for (new.items) |i| {
                got[i] = true;
                s.addKeepingCache(items_at[i].?);
            }
            s.clearCache();
        }
        return Sweep{ .state = s, .got = got, .spheres = spheres };
    }

    /// Assumed fill for `items`, retried locally (a fresh order each time) before giving up.
    fn placeGroup(self: *Self, items: []const ItemId, unplaced_rest: []const ItemId) FillError!void {
        const snapshot = self.allocator.dupe(?ItemId, self.placed) catch return error.OutOfMemory;
        const order_len = self.order.items.len;
        const tries = 25;
        var t: usize = 0;
        while (t < tries) : (t += 1) {
            if (self.placeGroupOnce(items, unplaced_rest)) |_| {
                return;
            } else |err| switch (err) {
                error.PlacementFailed => {
                    @memcpy(self.placed, snapshot);
                    self.order.shrinkRetainingCapacity(order_len);
                    if (t == tries - 1) return err;
                },
                else => return err,
            }
        }
    }

    fn sortRank(plan: *const Plan, item: ItemId) u8 {
        // most constrained first: the three-tier lines (their chest copies need a copy found first), then other
        // progression, then the rest
        if (progressiveChainOf(plan, item)) |chain| {
            if (chain.chestNeedsOneCopy()) return 0;
        }
        if (logic.isProgression(item)) return 1;
        return 2;
    }

    fn lessRank(plan: *const Plan, a: ItemId, b: ItemId) bool {
        return sortRank(plan, a) < sortRank(plan, b);
    }

    fn placeGroupOnce(self: *Self, group: []const ItemId, unplaced_rest: []const ItemId) FillError!void {
        const plan = self.plan;
        const items = self.allocator.dupe(ItemId, group) catch return error.OutOfMemory;
        self.rng.shuffle(ItemId, items);
        std.mem.sort(ItemId, items, plan, lessRank);
        var remaining: std.ArrayList(ItemId) = .empty;
        remaining.appendSlice(self.allocator, items) catch return error.OutOfMemory;

        var empty: std.ArrayList(usize) = .empty;
        var cands: std.ArrayList(usize) = .empty;
        var base: std.ArrayList(ItemId) = .empty;
        for (items) |item| {
            // one copy of this item leaves the "still to place" list
            if (std.mem.indexOfScalar(ItemId, remaining.items, item)) |k| _ = remaining.orderedRemove(k);

            empty.clearRetainingCapacity();
            for (plan.shuffled.items) |i| {
                if (self.placed[i] == null and try plan.allowed(i, item)) try appendItem(usize, &empty, self.allocator, i);
            }
            if (empty.items.len == 0) return self.progress.fail(error.PlacementFailed, "no free location can hold {s}", .{plan.itemName(item)});

            cands.clearRetainingCapacity();
            if (self.no_logic or !logic.isProgression(item)) {
                cands.appendSlice(self.allocator, empty.items) catch return error.OutOfMemory;
            } else {
                // assume every item still to place is owned; place this one where that state reaches
                base.clearRetainingCapacity();
                for (remaining.items) |r| if (logic.isProgression(r)) try appendItem(ItemId, &base, self.allocator, r);
                for (unplaced_rest) |r| if (logic.isProgression(r)) try appendItem(ItemId, &base, self.allocator, r);
                var result = try self.sweep(base.items, try self.contents());
                for (empty.items) |i| if (plan.reachable(i, &result.state)) try appendItem(usize, &cands, self.allocator, i);
                if (progressiveChainOf(plan, item)) |chain| {
                    if (chain.chestNeedsOneCopy() and cands.items.len > 0) try self.keepChestsThatNeedOneCopy(&cands, &result.state, item, chain);
                }
                if (cands.items.len == 0) return self.progress.fail(error.PlacementFailed, "no reachable location for {s}", .{plan.itemName(item)});
                if (plan.mustBeFoundAsChild(item)) {
                    try self.keepSpotsChildReaches(&cands, base.items);
                    if (cands.items.len == 0) return self.progress.fail(error.PlacementFailed, "no location child Link can reach for {s}", .{plan.itemName(item)});
                }
            }
            try self.place(cands.items[self.rng.below(cands.items.len)], item);
        }
    }

    /// Keeps the candidates child Link reaches by himself, with every item still to place (`base`) but no adult Link
    /// and so no adult place or equipment (logic.Options.child_only), whatever the Starting Age or the Door of Time.
    fn keepSpotsChildReaches(self: *Self, cands: *std.ArrayList(usize), base: []const ItemId) FillError!void {
        var child_options = self.plan.options;
        child_options.child_only = true;
        // an adult start's way back to child Link (out of the Temple of Time) needs adult Link first
        child_options.start_adult = false;
        var child = try self.sweepWith(base, try self.contents(), &child_options);
        var kept: std.ArrayList(usize) = .empty;
        for (cands.items) |i| if (self.plan.reachable(i, &child.state)) try appendItem(usize, &kept, self.allocator, i);
        cands.clearRetainingCapacity();
        cands.appendSlice(self.allocator, kept.items) catch return error.OutOfMemory;
    }

    /// A three-tier line's chest copy: the chest's one check ("own tier 2 -> tier 3, else tier 2") gives the right
    /// tier only to a player who owns the first one. So of the candidate chests only those the logic can't reach
    /// without one copy of the line stay (`state`: the assumed-fill state); event hand-overs branch on every tier and
    /// all stay. (Before progressive items, the same rule kept a stronger tier where the weaker one was needed.)
    fn keepChestsThatNeedOneCopy(self: *Self, cands: *std.ArrayList(usize), state: *const logic.State, item: ItemId, chain: *const progressive.Chain) FillError!void {
        const plan = self.plan;
        var without = try state.clone(self.allocator);
        if (item < without.counts.len) without.counts[item] = 0;
        for (chain.tiers) |tier| {
            const tier_id = plan.world.items.lookup(tier.key) orelse continue;
            if (tier_id < without.counts.len) without.counts[tier_id] = 0;
        }
        without.clearCache();
        var kept: std.ArrayList(usize) = .empty;
        for (cands.items) |i| {
            if (plan.location(i).kind != .chest or !plan.reachable(i, &without)) try appendItem(usize, &kept, self.allocator, i);
        }
        if (kept.items.len == 0) {
            return self.progress.fail(error.PlacementFailed, "no location for {s}: its chests need one copy found first", .{plan.itemName(item)});
        }
        cands.clearRetainingCapacity();
        cands.appendSlice(self.allocator, kept.items) catch return error.OutOfMemory;
    }

    pub fn run(self: *Self) FillError!void {
        const plan = self.plan;
        const a = self.allocator;
        const anywhere = plan.st.is(.shuffle_rewards, "anywhere");

        // dungeon items first (they are the most constrained), then rewards, songs, other progression
        var dungeon_items: std.ArrayList(ItemId) = .empty;
        var reward_items: std.ArrayList(ItemId) = .empty;
        var song_items: std.ArrayList(ItemId) = .empty;
        var prog_rest: std.ArrayList(ItemId) = .empty;
        var junk_rest: std.ArrayList(ItemId) = .empty;
        for (plan.pool.items) |item| {
            const name = plan.itemName(item);
            if (std.mem.indexOfScalar(u8, name, '@') != null) {
                try appendItem(ItemId, &dungeon_items, a, item);
            } else if (!anywhere and isReward(name)) {
                try appendItem(ItemId, &reward_items, a, item);
            } else if (isSong(name)) {
                try appendItem(ItemId, &song_items, a, item);
            } else if (logic.isProgression(item)) {
                try appendItem(ItemId, &prog_rest, a, item);
            } else {
                try appendItem(ItemId, &junk_rest, a, item);
            }
        }

        var later: std.ArrayList(ItemId) = .empty;
        for ([_][]const ItemId{ reward_items.items, song_items.items, prog_rest.items }) |list| {
            for (list) |i| if (logic.isProgression(i)) try appendItem(ItemId, &later, a, i);
        }
        try self.placeGroup(dungeon_items.items, later.items);
        later.clearRetainingCapacity();
        for ([_][]const ItemId{ song_items.items, prog_rest.items }) |list| {
            for (list) |i| if (logic.isProgression(i)) try appendItem(ItemId, &later, a, i);
        }
        try self.placeGroup(reward_items.items, later.items);
        later.clearRetainingCapacity();
        for (prog_rest.items) |i| if (logic.isProgression(i)) try appendItem(ItemId, &later, a, i);
        try self.placeGroup(song_items.items, later.items);
        try self.placeGroup(prog_rest.items, &.{});
        self.rng.shuffle(ItemId, junk_rest.items);
        try self.placeMapItemsBeforeBarrenRupees(&junk_rest);
        try self.fillBarrenSpotsWithRupees(&junk_rest);

        // Items Shuffled Per Shop: junk on a shelf leaves its normal goods, so most chosen shelves looked unchanged
        // (0.6.2 seed 83WVJZQBZE: 10 of 13). Each empty chosen shelf first takes a real item it can sell once; junk
        // goes on a shelf only when none is left
        var shelves: std.ArrayList(usize) = .empty;
        for (plan.shuffled.items) |i| {
            if (plan.location(i).kind == .shop and self.placed[i] == null) try appendItem(usize, &shelves, a, i);
        }
        self.rng.shuffle(usize, shelves.items);
        for (shelves.items) |i| {
            for (junk_rest.items, 0..) |item, k| {
                if (!plan.isJunk(item) and try plan.allowed(i, item)) {
                    try self.place(i, junk_rest.orderedRemove(k));
                    break;
                }
            }
        }

        // Skip Child Zelda's start checks are filled like any other check: they take any item (Plan.allowed)
        var empty: std.ArrayList(usize) = .empty;
        for (plan.shuffled.items) |i| if (self.placed[i] == null) try appendItem(usize, &empty, a, i);
        // restricted junk first
        std.mem.sort(ItemId, junk_rest.items, plan, lessShopForbiddenFirst);
        self.rng.shuffle(usize, empty.items);
        const refills = plan.st.flag(.refill_needs_item);

        // some junk can't go on a Gold Skulltula (gsRefuses): keep enough other spots free for it
        var junk_left: usize = 0;
        for (junk_rest.items) |item| if (try plan.gsRefuses(item)) {
            junk_left += 1;
        };
        for (junk_rest.items) |original_item| {
            var item = original_item;
            var spot: ?usize = null;
            if (try plan.gsRefuses(item)) {
                junk_left -= 1;
            } else {
                var free: usize = 0;
                for (empty.items) |i| if (self.placed[i] == null and !dropsTokenPickup(plan.location(i))) {
                    free += 1;
                };
                if (free <= junk_left) spot = try self.firstEmpty(empty.items, item, .gs);
            }
            if (spot == null and refills and refillContainer(plan.itemName(item)) != null) {
                // only the small chests can check for the container (world.conditionalChestActor); elsewhere the
                // refill becomes a blue rupee
                spot = try self.firstEmptyCheckingChest(empty.items, item);
                if (spot == null) item = try plan.world.items.intern(refill_fallback);
            }
            if (spot == null) spot = try self.firstEmpty(empty.items, item, null);
            if (spot == null and try plan.gsRefuses(item)) {
                spot = try self.makeRoomOffSkulltulas(empty.items, &item);
            }
            const s = spot orelse {
                var left: [std.meta.tags(world_mod.Kind).len]usize = @splat(0);
                for (empty.items) |i| if (self.placed[i] == null) {
                    left[@backingInt(plan.location(i).kind)] += 1;
                };
                var text: std.ArrayList(u8) = .empty;
                for (std.meta.tags(world_mod.Kind)) |kind| {
                    const n = left[@backingInt(kind)];
                    if (n == 0) continue;
                    if (text.items.len > 0) text.appendSlice(a, ", ") catch return error.OutOfMemory;
                    text.print(a, "{d} {s}", .{ n, @tagName(kind) }) catch return error.OutOfMemory;
                }
                return self.progress.fail(error.PlacementFailed, "no location left for {s} (empty: {s})", .{
                    plan.itemName(item), if (text.items.len > 0) text.items else "none",
                });
            };
            try self.place(s, item);
        }
    }

    /// Maps & Compasses Anywhere, Barren Dungeons Too: the maps and compasses go first, each to a random empty spot that
    /// may hold it (a barren dungeon's too). Why first: the barren spots take their rupees before the rest of the junk
    /// (fillBarrenSpotsWithRupees), so placed with the junk a map could never be in one (6 test seeds: none was).
    fn placeMapItemsBeforeBarrenRupees(self: *Self, junk_rest: *std.ArrayList(ItemId)) FillError!void {
        const plan = self.plan;
        if (plan.barren_dungeons.len == 0 or !plan.st.is(.maps_compasses, "anywhere_barren")) return;
        var spots: std.ArrayList(usize) = .empty;
        for (plan.shuffled.items) |i| if (self.placed[i] == null) try appendItem(usize, &spots, self.allocator, i);
        var k: usize = 0;
        while (k < junk_rest.items.len) {
            const item = junk_rest.items[k];
            if (logic.mapItemOf(plan.itemName(item)) == null) {
                k += 1;
                continue;
            }
            self.rng.shuffle(usize, spots.items);
            const spot = try self.firstEmpty(spots.items, item, null) orelse {
                k += 1; // left with the junk: placed with it later
                continue;
            };
            try self.place(spot, junk_rest.orderedRemove(k));
        }
    }

    /// Barren Dungeons: each empty barren spot takes a rupee from the junk left, before other junk is placed, so the
    /// rupees aren't used up elsewhere first. When the rupees run out, other junk (ammo, refills: Plan.isJunk) turns
    /// into Blue Rupees for them; a barren spot no rupee is left for fails the seed with a message. Nothing happens
    /// without barren dungeons, so other seeds keep their placements.
    fn fillBarrenSpotsWithRupees(self: *Self, junk_rest: *std.ArrayList(ItemId)) FillError!void {
        const plan = self.plan;
        if (plan.barren_dungeons.len == 0) return;
        var spots: std.ArrayList(usize) = .empty;
        for (plan.shuffled.items) |i| {
            if (plan.barren[i] and self.placed[i] == null) try appendItem(usize, &spots, self.allocator, i);
        }
        self.rng.shuffle(usize, spots.items);
        const blue_rupee = try plan.world.items.intern(refill_fallback);
        for (spots.items) |i| {
            const rupee_at = for (junk_rest.items, 0..) |item, k| {
                if (isRupeeName(plan.itemName(item)) and try plan.allowed(i, item)) break k;
            } else null;
            if (rupee_at) |k| {
                try self.place(i, junk_rest.orderedRemove(k));
                continue;
            }
            const junk_at = for (junk_rest.items, 0..) |item, k| {
                if (plan.isJunk(item)) break k;
            } else null;
            if (junk_at) |k| {
                if (try plan.allowed(i, blue_rupee)) {
                    _ = junk_rest.orderedRemove(k);
                    try self.place(i, blue_rupee);
                    continue;
                }
            }
            // a spot that only takes the dungeon's own items keeps what the other groups gave it; an empty one fails
            // later with "no location left", which names the spot's kind
        }
    }

    fn lessShopForbiddenFirst(plan: *Plan, a: ItemId, b: ItemId) bool {
        return restrictedJunkRank(plan, a) < restrictedJunkRank(plan, b);
    }

    /// 0 for junk only some locations take: off shop shelves, or a progressive item (only where it can branch)
    fn restrictedJunkRank(plan: *Plan, item: ItemId) u8 {
        if (inList(plan.itemName(item), &shop_forbidden) or progressiveChainOf(plan, item) != null) return 0;
        return 1;
    }

    /// The first empty chest in `order` that can check what the player owns (Location.can_check_owned) and may hold
    /// `item`.
    fn firstEmptyCheckingChest(self: *Self, order: []const usize, item: ItemId) FillError!?usize {
        for (order) |i| {
            if (self.placed[i] != null) continue;
            if (!world_mod.chestCanCheckOwned(self.plan.location(i), self.plan.st.flag(.chest_size_matches))) continue;
            if (try self.plan.allowed(i, item)) return i;
        }
        return null;
    }

    /// The first empty location in `order` (of kind `kind`, if given) that may hold `item`.
    fn firstEmpty(self: *Self, order: []const usize, item: ItemId, kind: ?world_mod.Kind) FillError!?usize {
        for (order) |i| {
            if (self.placed[i] != null) continue;
            if (kind) |k| if (self.plan.location(i).kind != k) continue;
            if (try self.plan.allowed(i, item)) return i;
        }
        return null;
    }

    /// Only Skulltula spots are left for junk a Skulltula can't drop: move a placed item that unlocks nothing (a Piece
    /// of Heart, ...) onto one and put the junk where it was; moving such an item can't change the logic. With more
    /// junk than other spots, a Skulltula keeps its own token instead (an extra token only makes the Skulltula
    /// House easier). Returns the spot for `item` (which may become the token), or null.
    fn makeRoomOffSkulltulas(self: *Self, empty: []const usize, item: *ItemId) FillError!?usize {
        const plan = self.plan;
        var gs_free: std.ArrayList(usize) = .empty;
        for (empty) |i| if (self.placed[i] == null and dropsTokenPickup(plan.location(i))) try appendItem(usize, &gs_free, self.allocator, i);

        // the placed locations in a random order
        const Keyed = struct { loc: usize, key: f64 };
        var others: std.ArrayList(Keyed) = .empty;
        for (self.order.items) |i| try appendItem(Keyed, &others, self.allocator, Keyed{ .loc = i, .key = self.rng.float() });
        std.mem.sort(Keyed, others.items, {}, struct {
            fn less(_: void, x: Keyed, y: Keyed) bool {
                return x.key < y.key;
            }
        }.less);
        for (others.items) |o| {
            const moved = self.placed[o.loc].?;
            const other = plan.location(o.loc);
            if (dropsTokenPickup(other) or plan.start_locs[o.loc] or logic.isProgression(moved) or plan.isJunk(moved) or
                !try plan.allowed(o.loc, item.*)) continue;
            for (gs_free.items) |g| {
                if (try plan.allowed(g, moved)) {
                    try self.place(g, moved);
                    return o.loc;
                }
            }
        }
        const token = plan.world.items.lookup("Token_Gold") orelse return null;
        for (gs_free.items) |g| {
            if (try plan.allowed(g, token)) {
                item.* = token;
                return g;
            }
        }
        return null;
    }
};

test "Dampe's tour Piece of Heart is shuffled with Shuffle Dampe's Dig Spots on, or with NPC rewards" {
    const tour = Location{
        .id = "event:Npc_Hylia_Dampe_001:Event628",
        .name = world_mod.dampe_tour_location,
        .region = null,
        .dungeon = null,
        .kind = .event,
        .category = .npc,
        .ages = .{ .child = true },
        .vanilla = 0,
        .vanilla_actor = "Obj_Heart_Piece",
        .rule_key = .graveyard_child,
    };
    var other_npc = tour;
    other_npc.name = "LW Skull Kid";
    var dig_spot = tour;
    dig_spot.name = "Graveyard Dampe Dig Spot A";
    dig_spot.category = .dig;

    var st = Settings.defaults();
    // dig spots off: the tour follows Shuffle NPC Rewards, the dig spots stay
    st.set(.shuffle_dampe_dig_spots, .{ .boolean = false });
    st.set(.shuffle_npc, .{ .boolean = true });
    try std.testing.expect(categoryShuffled(&st, &tour));
    try std.testing.expect(!categoryShuffled(&st, &dig_spot));
    // dig spots on: every spot of the tour, the Piece of Heart's too, even with NPC rewards off
    st.set(.shuffle_dampe_dig_spots, .{ .boolean = true });
    st.set(.shuffle_npc, .{ .boolean = false });
    try std.testing.expect(categoryShuffled(&st, &tour));
    try std.testing.expect(categoryShuffled(&st, &dig_spot));
    try std.testing.expect(!categoryShuffled(&st, &other_npc));
    // both off: the tour keeps its Piece of Heart
    st.set(.shuffle_dampe_dig_spots, .{ .boolean = false });
    try std.testing.expect(!categoryShuffled(&st, &tour));
}

test "a dungeon's own map, compass or key never leaves its dungeon (Dampé's tour got one)" {
    const dampe_tour = Location{
        .id = "test_dampe",
        .name = "Graveyard Dampe Gravedigging Tour",
        .region = null,
        .dungeon = null,
        .kind = .event,
        .category = .event,
        .ages = .{ .child = true },
        .vanilla = 0,
        .vanilla_actor = "Obj_Heart_Piece",
    };
    const forest_chest = Location{
        .id = "test_forest_chest",
        .name = "Forest Temple Chest",
        .region = "ForestTemple",
        .dungeon = "ForestTemple",
        .kind = .chest,
        .category = .chest,
        .ages = .{ .adult = true },
        .vanilla = 0,
        .vanilla_actor = "Obj_TBox_A_01",
    };
    try std.testing.expect(!Plan.ownDungeonItemFitsLocation(&dampe_tour, "Dungeon_Compass@ForestTemple"));
    try std.testing.expect(!Plan.ownDungeonItemFitsLocation(&dampe_tour, "Dungeon_Map@ForestTemple"));
    try std.testing.expect(!Plan.ownDungeonItemFitsLocation(&dampe_tour, "Dungeon_SmallKey@ForestTemple"));
    try std.testing.expect(Plan.ownDungeonItemFitsLocation(&forest_chest, "Dungeon_Compass@ForestTemple"));
    try std.testing.expect(!Plan.ownDungeonItemFitsLocation(&forest_chest, "Dungeon_Compass@FireTemple"));
    // an item of no dungeon goes anywhere
    try std.testing.expect(Plan.ownDungeonItemFitsLocation(&dampe_tour, "Hookshot"));
}

test "Own Dungeon keeps small keys in place (no door-by-door key logic) but still moves boss keys, maps and compasses" {
    try std.testing.expect(!ownDungeonModeShuffles(.small_keys));
    try std.testing.expect(ownDungeonModeShuffles(.boss_keys));
    try std.testing.expect(ownDungeonModeShuffles(.maps_compasses));
    // the choice stays in the list, so settings strings made with it still load
    var st = Settings.defaults();
    st.set(.small_keys, .{ .choice = "own" });
    try std.testing.expect(st.is(.small_keys, "own"));
}

test "Dampé's dig spots take no dungeon's own items and no progressive items; pots are ground spots" {
    const dig_spot = Location{
        .id = "dig:Soil_A",
        .name = "Graveyard Dampe Dig Spot A",
        .region = null,
        .dungeon = null,
        .kind = .event,
        .category = .dig,
        .ages = .{ .child = true },
        .vanilla = 0,
        .vanilla_actor = "Obj_Rupee_Blue",
        .rule_key = .graveyard_child,
    };
    for ([_][]const u8{ "Dungeon_Compass@ForestTemple", "Dungeon_Map@WaterTemple", "Dungeon_SmallKey@ShadowTemple", "Dungeon_BossKey@FireTemple" }) |own_item| {
        try std.testing.expect(!Plan.ownDungeonItemFitsLocation(&dig_spot, own_item));
    }
    try std.testing.expect(Plan.ownDungeonItemFitsLocation(&dig_spot, "Hookshot"));
    const st = Settings.defaults();
    try std.testing.expect(!canGiveProgressive(&st, &dig_spot));
    try std.testing.expect(!isGroundSpot(&dig_spot));

    const dungeon_pot = Location{
        .id = "stage:DodongoCavern:1876671093443800633",
        .name = "Dodongo's Cavern Pot 1 (room 2)",
        .region = "DodongoCavern",
        .dungeon = "DodongoCavern",
        .kind = .pot,
        .category = .pot,
        .ages = .{ .child = true },
        .vanilla = 0,
        .vanilla_actor = "Rupee_Green",
        .room = 2,
    };
    try std.testing.expect(isGroundSpot(&dungeon_pot));
    try std.testing.expect(canGiveProgressive(&st, &dungeon_pot));
    // a pot's own dungeon's small key may drop from it; its map, compass and boss key only come from chests
    try std.testing.expect(Plan.ownDungeonItemFitsLocation(&dungeon_pot, "Dungeon_SmallKey@DodongoCavern"));
    try std.testing.expect(!Plan.ownDungeonItemFitsLocation(&dungeon_pot, "Dungeon_Map@DodongoCavern"));
    try std.testing.expect(!Plan.ownDungeonItemFitsLocation(&dungeon_pot, "Dungeon_SmallKey@ForestTemple"));
}

test "magic arrows are the items that wait for the Bow" {
    for ([_][]const u8{ "Arrow_Fire", "Arrow_Ice", "Arrow_Light" }) |arrow| try std.testing.expect(inList(arrow, &magic_arrows));
    try std.testing.expect(!inList("Range_Bow", &magic_arrows));
}
