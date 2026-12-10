//! Writing a seed: every item placement and setting becomes edits of the game's files, written to the mod folder.
//! (rando/generator.py write_patches.)

const std = @import("std");
const byml = @import("../formats/byml.zig");
const sarc = @import("../formats/sarc.zig");
const evfl = @import("../formats/evfl.zig");
const evfl_view = @import("../formats/evfl_view.zig");
const restbl_mod = @import("../formats/restbl.zig");
const fsmod = @import("../core/fs.zig");
const world_mod = @import("../game/world.zig");
const logic = @import("../logic/logic.zig");
const patchset = @import("patchset.zig");
const fill = @import("fill.zig");
const gamedata = @import("gamedata.zig");
const faststart = @import("faststart.zig");
const qol = @import("qol.zig");
const storyskip = @import("storyskip.zig");
const hints = @import("hints.zig");
const npcrewards = @import("npcrewards.zig");
const rewardmenu = @import("rewardmenu.zig");
const textpatches = @import("textpatches.zig");
const ocarina_handover = @import("ocarina_handover.zig");
const teststart = @import("teststart.zig");
const npcdialogs = @import("npcdialogs.zig");
const door = @import("door.zig");
const pedestal = @import("pedestal.zig");
const titlelogo = @import("titlelogo.zig");
const navi_colors = @import("navi_colors.zig");
const tunic_colors = @import("tunic_colors.zig");
const hud_colors = @import("hud_colors.zig");
const cosmetics_mod = @import("../settings/cosmetics.zig");
const pickups = @import("pickups.zig");
const flows = @import("flows.zig");
const filecache = @import("filecache.zig");
const compressor = @import("compressor.zig");
const keyitems = @import("keyitems.zig");
const progressive_pickups = @import("progressive_pickups.zig");
const basebags = @import("basebags.zig");
const great_fairy_rewards = @import("great_fairy_rewards.zig");
const longshot_vines = @import("longshot_vines.zig");
const enemies = @import("enemies.zig");
const hardcore = @import("hardcore.zig");
const progressive = @import("../logic/progressive.zig");
const progressive_flows = @import("progressive_flows.zig");
const zstd = @import("../formats/zstd.zig");
const Progress = @import("../core/Progress.zig");
const Allocator = std.mem.Allocator;
const PatchError = patchset.PatchError;
const World = world_mod.World;
const ItemId = logic.ItemId;

pub const WriteError = PatchError || error{
    /// a setting can't be applied to this romfs (the Progress failure message says which and why)
    SettingFailed,
    /// the mod folder couldn't be written
    WriteFailed,
};

const bomb_lift_param = "Component/LiftableParam/Item_Bomb.game__component__LiftableParam.bgyml";
const bomb_packs = [_][]const u8{
    "Pack/Actor/Item_Bomb.pack.zs",
    "Pack/Actor/Npc_Hylia_ImperialSoldier_Bomb.pack.zs",
    "Pack/Actor/Obj_BombFlower_A_01.pack.zs",
    "Pack/Actor/Obj_BombFlower_A_04.pack.zs",
    "Pack/Actor/Obj_BombFlower_Fruit_For_Break_Obj_DeathMtTrail_BrokenRock_A_01.pack.zs",
};
/// LiftableGrade granted by the Goron Bracelet
const bracelet_grade: u32 = 3655598229;
/// grade of pots, small rocks, Bombchus (no bracelet needed)
const default_grade: u32 = 3069107721;
const skip_setting = "Event/EventSetting/EventSettingComponent/SkipSetting/DisableSkip.engine__event__SkipSetting.bgyml";

/// Chest "get" events that act out the vanilla item. Get_StoneOfForest_GetSword (the Kokiri Sword chest) plays a scene
/// where Link swings the sword: he ends up holding a Kokiri Sword that isn't in the save. A randomized chest uses the
/// normal chest event instead, and so does the vanilla sword chest with Skip Cutscenes (skip_story_scenes).
const item_get_events = [_][]const u8{"Get_StoneOfForest_GetSword"};

const StageEdit = struct {
    hash: u64,
    loc: usize,
    item: ItemId,
    /// Chest Size Matches Contents: only the chest's size changes (its item stays the game's)
    resize_only: bool = false,
};

const EventEdit = struct {
    offset: usize,
    value: union(enum) {
        actor: []const u8,
        /// an Ocarina handed over by a hand-over call: written as its held-up display actor (built by the pickup
        /// builder, so resolved when the edits are applied), or `fallback` if that can't be built
        held_up_ocarina: struct { item_base: []const u8, fallback: []const u8 },
        /// a progressive item: the hand-over branches on the tiers owned (progressive_flows.zig)
        progressive: ProgressiveHandOver,
        price: i64,
    },
};

const ProgressiveHandOver = struct {
    chain: *const progressive.Chain,
    /// handed over by a hand-over call (world.EventRef.held_up): a held-up Ocarina gets its display actor
    held_up: bool,
    shows_item_only: bool,
};

fn lessString(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.order(u8, x, y) == .lt;
}

fn appendTo(comptime T: type, map: *std.StringHashMap(std.ArrayList(T)), allocator: Allocator, key: []const u8, value: T) PatchError!void {
    const slot = map.getOrPut(key) catch return error.OutOfMemory;
    if (!slot.found_existing) slot.value_ptr.* = .empty;
    slot.value_ptr.append(allocator, value) catch return error.OutOfMemory;
}

fn sortedKeys(comptime V: type, allocator: Allocator, map: *const std.StringHashMap(V)) PatchError![][]const u8 {
    const out = allocator.alloc([]const u8, map.count()) catch return error.OutOfMemory;
    var it = map.keyIterator();
    var i: usize = 0;
    while (it.next()) |k| : (i += 1) out[i] = k.*;
    std.mem.sort([]const u8, out, {}, lessString);
    return out;
}

/// An actor that must exist for an item (patching can't go on without it).
/// The Ocarinas some chest holds, as their display actor (pickups.chestDisplayActor, already built for the chest) and
/// the real Ocarina.
fn ocarinasInChests(allocator: Allocator, world: *World, plan: *fill.Plan, cloner: *pickups.PickupCloner, locs: []const world_mod.Location, placed: []const ?ItemId) PatchError![]const ocarina_handover.Ocarina {
    var out: std.ArrayList(ocarina_handover.Ocarina) = .empty;
    for (placed, 0..) |maybe, i| {
        const item = maybe orelse continue;
        if (locs[i].kind != .chest) continue;
        // a progressive Ocarina's chest holds the line's stand-in item, which the item get turns into the Ocarina
        // (progressive_pickups.zig): no display actor to swap
        if (fill.progressiveChainOf(plan, item) != null) continue;
        const single = [_][]const u8{world.items.name(item)};
        for (single) |key| {
            const base = World.wornEquipmentBase(key) orelse continue;
            const display_actor = (try cloner.chestDisplayActor(base)) orelse continue;
            const real_actor = (try world.actorFor(allocator, key, .event)) orelse continue;
            try ocarina_handover.appendOnce(allocator, &out, .{ .display_actor = display_actor, .real_actor = real_actor });
        }
    }
    return out.items;
}

/// Adds flow `rel` (now `data`) to `list` for storyskip.updateEventInfo, by its flow name ("Event/EventFlow/X.bfevfl.zs" -> X).
fn rememberChangedFlow(allocator: Allocator, list: *std.ArrayList(storyskip.ChangedFlow), rel: []const u8, data: []const u8) PatchError!void {
    const base = fsmod.basename(rel);
    const name = if (std.mem.indexOfScalar(u8, base, '.')) |dot| base[0..dot] else base;
    const doc = evfl.read(allocator, data) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidData => return error.NotAsExpected,
    };
    const flowchart = doc.flowchart orelse return error.NotAsExpected;
    for (list.items) |*known| if (std.mem.eql(u8, known.name, name)) {
        known.flowchart = flowchart;
        return;
    };
    list.append(allocator, .{ .name = name, .flowchart = flowchart }) catch return error.OutOfMemory;
}

/// True when location `i` gets an item of the fill's choosing or a test placement: a shuffled location, or one a
/// test placement took off the shuffled list (Plan.applyTestPlacements). Unshuffled vanilla locations are false.
fn locationGetsPlacedItem(plan: *const fill.Plan, i: usize) bool {
    return plan.is_shuffled[i] or plan.forced[i] != null;
}

fn requireActor(allocator: Allocator, world: *World, item: ItemId, context: World.Context, progress: *Progress) PatchError![]const u8 {
    return (try world.handedOutActorForId(allocator, item, context)) orelse
        progress.fail(error.NotAsExpected, "no actor for item {s} in {s} context", .{ world.items.name(item), @tagName(context) });
}

pub const Inputs = struct {
    world: *World,
    plan: *fill.Plan,
    /// per location: the item placed there (shuffled placements and forced ones)
    placed: []const ?ItemId,
    hint_list: []const hints.Hint,
    out_romfs: []const u8,
    /// the file cache: where compressed files are reused from, or null to compress every file
    cache: ?*filecache.FileCache = null,
    /// a test seed's start (teststart.resolve), or null
    test_start: ?*const teststart.Resolved = null,
    /// how things look (settings/cosmetics.zig): never part of the settings string, never changes placements
    cosmetics: cosmetics_mod.Cosmetics = .{},
};

/// Every changed file goes to `inputs.out_romfs`. Returns the written romfs-relative paths.
///
/// `allocator` (the generation arena) holds what spans the whole run: the edit lists, the emitted files, the size
/// table. Each patch step works in a scratch arena on `gpa` that is cleared when the step is done (patches.endStep):
/// the decompressed originals and parse trees of one step are never all in memory together with the next step's.
pub fn writePatches(gpa: Allocator, allocator: Allocator, inputs: Inputs, progress: *Progress) WriteError![][]const u8 {
    const world = inputs.world;
    const plan = inputs.plan;
    const st = plan.st;
    const placed = inputs.placed;
    const a = allocator;
    const locs = world.locations.items;
    const items = &world.items;

    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    var patches = patchset.PatchSet.init(a, &scratch, world);
    // the current step's scratch memory (cleared by patches.endStep)
    const s = patches.allocator;
    var stage_edits = std.StringHashMap(std.ArrayList(StageEdit)).init(a);
    var event_edits = std.StringHashMap(std.ArrayList(EventEdit)).init(a);
    var shop_presences: std.ArrayList(gamedata.ShopPresence) = .empty;
    const refills = st.flag(.refill_needs_item);

    // Skip Cutscenes: the Kokiri Sword chest uses the normal chest opening even with the sword in it; its sword scene
    // only puts the sword in Link's hand and sets no save flags
    const quick_vanilla = a.alloc(bool, locs.len) catch return error.OutOfMemory;
    @memset(quick_vanilla, false);
    if (st.flag(.skip_story_scenes)) {
        for (locs, 0..) |l, i| {
            if (l.kind == .chest and items.is(l.vanilla, "Sword_Kokiri")) quick_vanilla[i] = true;
        }
    }
    // locations whose stage actors are edited below (Chest Size Matches Contents resizes the others)
    const stage_edited = a.alloc(bool, locs.len) catch return error.OutOfMemory;
    @memset(stage_edited, false);
    for (locs, 0..) |l, i| {
        if (!quick_vanilla[i] or placed[i] != null) continue;
        const item = plan.fixed[i] orelse l.vanilla;
        for (l.stage_refs) |r| try appendTo(StageEdit, &stage_edits, a, r.rel, .{ .hash = r.hash, .loc = i, .item = item });
        stage_edited[i] = true;
    }
    for (placed, 0..) |maybe, i| {
        const item = maybe orelse continue;
        const loc = &locs[i];
        const needs = if (refills and world_mod.chestCanCheckOwned(loc, st.flag(.chest_size_matches))) fill.refillContainer(items.name(item)) else null;
        // a fountain fairy is always changed, its own Recovery Heart included: the fairy's heart becomes a flying
        // heart that stays gone once taken and is saved (a fairy left as it is would come back, untracked)
        if (item == loc.vanilla and !loc.conditional and needs == null and !quick_vanilla[i] and loc.kind != .fairy) continue;
        if (loc.kind == .shop and items.isJunk(item)) continue; // junk on a shelf: the shelf keeps its normal goods
        for (loc.stage_refs) |r| try appendTo(StageEdit, &stage_edits, a, r.rel, .{ .hash = r.hash, .loc = i, .item = item });
        if (loc.stage_refs.len > 0) stage_edited[i] = true;
        if (loc.event_refs.len > 0) {
            const actor = try requireActor(a, world, item, .event, progress);
            // Why: a hand-over call creates the named actor in Link's hands, and an Ocarina's Item_ actor is the
            // equipment Link wears: the game crashed when a Business Scrub sold the Ocarina of Time (issue #5, seed
            // LZ9S6JU9BS). The game's own scenes only ever add an Ocarina silently. Such a call gets the display actor
            // chests already use (pickups.chestDisplayActor), which gives the real Ocarina; silent adds keep it.
            const worn_base = World.wornEquipmentBase(items.name(item));
            const chain = fill.progressiveChainOf(plan, item);
            for (loc.event_refs) |r| {
                const value: @FieldType(EventEdit, "value") = if (chain) |line|
                    .{ .progressive = .{ .chain = line, .held_up = r.held_up, .shows_item_only = r.shows_item_only } }
                else if (r.held_up and worn_base != null)
                    .{ .held_up_ocarina = .{ .item_base = worn_base.?, .fallback = actor } }
                else
                    .{ .actor = actor };
                try appendTo(EventEdit, &event_edits, a, r.rel, .{ .offset = r.offset, .value = value });
            }
        }
    }
    // Chest Size Matches Contents: every other small or big chest (its own item kept, the unshuffled ones too)
    // takes the size its item asks for
    if (st.flag(.chest_size_matches)) {
        for (locs, 0..) |l, i| {
            if (l.kind != .chest or l.chest_size == .none or stage_edited[i]) continue;
            const item = placed[i] orelse plan.fixed[i] orelse l.vanilla;
            if (chestSizeFor(plan, item) == l.chest_size) continue;
            for (l.stage_refs) |r| try appendTo(StageEdit, &stage_edits, a, r.rel, .{ .hash = r.hash, .loc = i, .item = item, .resize_only = true });
        }
    }

    const rt_rel = try world.find(a, "System/Resource", "ResourceSizeTable");
    const rt_original = try patches.read(rt_rel);
    // only the table's dictionary name (owned by the zstd context) is used after this: its bytes are scratch
    const rt_dictionary = rt_original.dictionary;
    var restbl = restbl_mod.Restbl.parse(a, rt_original.data) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidData => return progress.fail(error.NotAsExpected, "the resource size table is not as expected", .{}),
    };
    patches.endStep();

    // items lying in the world need a real pickup actor (pickups.zig)
    var cloner = pickups.PickupCloner.init(world, &patches, &restbl, progress);
    // key rings and dungeon boss keys first: the chests, drops and gifts below place them
    const key_items = try keyitems.build(world, &patches, &cloner, &plan.options, progress);
    patches.endStep();
    if (key_items > 0) progress.log("Dungeon keys: {d} key rings / boss keys made", .{key_items});
    // the progressive items lying in the world and on shop shelves: their stand-in items (after the key items: both
    // add to ActionGuide), before the pickups and shelves below are cloned from them
    const stand_in_needs = try progressive_pickups.needsOf(a, world, placed);
    const stand_ins = try progressive_pickups.build(world, &patches, &cloner, stand_in_needs, progress);
    patches.endStep();
    if (stand_ins > 0) progress.log("Progressive items: {d} stand-in items for copies on the ground, in chests and on shop shelves ({d} shelves)", .{ stand_ins, stand_in_needs.shelves.len });
    // every seed: the Slingshot and the Bow bring their base seed bag and quiver (basebags.zig), checked at the end of
    // every item get, as the key items and progressive pickups are
    {
        const orig = try patches.read(basebags.action_guide_flow);
        const hooked = basebags.addHook(a, orig.data, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "the Slingshot's and Bow's base bags: {s} is not as expected ({s})", .{ basebags.action_guide_flow, progress.failureMessage() }),
            else => return err,
        };
        try patches.emitZs(basebags.action_guide_flow, orig, hooked);
        patches.endStep();
    }

    // Chest Size Matches Contents: where each chest of the patched stage files is and its size, for its keep-away
    // area (matchKeepAwayAreasToChests)
    var chest_spots: std.ArrayList(ChestSpot) = .empty;
    // Potsanity: the save keys of the pots holding a random item (patchActor's .pot case)
    var pot_keys = PotSaveKeys{};
    for (try sortedKeys(std.ArrayList(StageEdit), a, &stage_edits)) |rel| {
        const edits = stage_edits.get(rel).?.items;
        // one stage file at a time: its tree (often tens of MB) is freed before the next one is parsed
        const orig = try patches.read(rel);
        const doc = try byml.load(s, orig.data);
        const root = (doc.root orelse return error.InvalidData).asDict() orelse return error.InvalidData;
        var hits: usize = 0;
        // this stage file's pots replaced by their item start here in pot_keys.replaced_by_item
        const first_replaced_pot = pot_keys.replaced_by_item.items.len;
        if (root.getArray("Actors")) |actors| {
            for (actors.items.items) |av| {
                const actor = av.asDict() orelse continue;
                const h: u64 = @truncate(@as(u128, @bitCast(actor.getInt("Hash") orelse 0)));
                for (edits) |edit| {
                    if (edit.hash != h) continue;
                    hits += 1;
                    try patchActor(s, a, world, plan, &cloner, &shop_presences, &stand_in_needs, &pot_keys, actor, edit, quick_vanilla[edit.loc], refills, progress);
                    if (st.flag(.chest_size_matches) and world.locations.items[edit.loc].kind == .chest) try matchChestOpeningToSize(s, actor);
                }
            }
            try hideBoardsOfSoldShelves(s, actors, edits, world, shop_presences.items);
            const unlinked = unlinkItemSpotsFromPotResets(actors, pot_keys.replaced_by_item.items[first_replaced_pot..]);
            if (unlinked > 0) progress.log("Potsanity: {s}: {d} items lying in a pot's place taken off its pot reset", .{ rel, unlinked });
            if (st.flag(.chest_size_matches)) try rememberChestSpots(a, &chest_spots, rel, actors);
        }
        if (hits != edits.len) return progress.fail(error.NotAsExpected, "{s}: expected {d} actors, patched {d}", .{ rel, edits.len, hits });
        try patches.emitZs(rel, orig, try byml.dumpDefault(s, .{ .dict = root }));
        patches.endStep();
    }
    // Potsanity: the pots holding items come back each time their area is entered again; the pickups lying in a pot's
    // place stay gone for good once taken (gamedata.changePotKeyResets says why)
    if (pot_keys.coming_back.items.len > 0 or pot_keys.replaced_by_item.items.len > 0) {
        const changed = try gamedata.changePotKeyResets(world, &patches, pot_keys.replaced_by_item.items, pot_keys.coming_back.items, progress);
        progress.log("Potsanity: {d} pots come back on every visit ({d} of them only until their item is owned), {d} items lie in a pot's place", .{ changed.made_area_entry, pot_keys.until_owned, changed.made_permanent });
        patches.endStep();
    }
    // Shuffle Fountain Fairies: every fairy's item stays gone once taken, and its taking is saved (Track save)
    if (pot_keys.fountain_fairies.items.len > 0) {
        const fairy_keys = try gamedata.fountainFairyKeysKeptForGood(world, &patches, pot_keys.fountain_fairies.items, progress);
        progress.log("Fountain fairies: {d} flying items, stay gone once taken ({d} save keys kept for good, {d} added)", .{ pot_keys.fountain_fairies.items.len, fairy_keys.made_permanent, fairy_keys.added });
        patches.endStep();
    }
    if (chest_spots.items.len > 0) {
        const moved = try matchKeepAwayAreasToChests(a, &patches, world, chest_spots.items);
        if (moved > 0) progress.log("Chest Size Matches Contents: {d} keep-away areas follow their chest's size", .{moved});
        patches.endStep();
    }

    // Dampé's gravedigging tour: the prize his dig brings up out of the hole shows the placed item (qol.zig says why
    // it stays his own Piece of Heart actor)
    for (locs, 0..) |l, i| {
        if (!std.mem.eql(u8, l.name, qol.dampe_tour_location)) continue;
        const item = placed[i] orelse continue;
        if (item == l.vanilla) continue;
        const model_actor = try requireActor(a, world, item, .world, progress);
        // why: the game's own map, compass and keys credit the dungeon Link is in, so at the Graveyard they would
        // count for nothing (the fill and test plans keep them in their dungeon: fill.ownDungeonItemFitsLocation)
        if (std.mem.startsWith(u8, model_actor, "Item_Dungeon_")) {
            return progress.fail(error.NotAsExpected, "Dampé's gravedigging tour can't give {s}: it only counts inside its dungeon", .{model_actor});
        }
        if (try cloner.dressInModelOf(qol.dampe_dig_prize_actor, model_actor)) {
            progress.log("Dampé's gravedigging tour: the prize he digs up looks like {s}", .{model_actor});
        }
        patches.endStep();
    }

    if (cloner.heights_moved > 0) {
        progress.log("Item heights: {d} placements raised or lowered to rest like the item they replace (largest move {d:.2})", .{ cloner.heights_moved, cloner.largest_height_move });
    }

    if (st.flag(.gs_any_time)) {
        // after the item edits: a Skulltula copied for child Link carries its shuffled drop
        try qol.patchGsAnyTime(world, &patches, progress);
        patches.endStep();
    }
    // the Lake Hylia tree's vines: their Longshot wall goes with the Longshot owned, not the Water Temple chest opened
    // (after the item and Skulltula edits of the same stage files)
    if (try longshot_vines.patch(world, &patches, progress) > 0) progress.log("Lake Hylia tree: the vines take the Longshot once it is owned", .{});
    patches.endStep();
    // Randomize Enemies (and Enemy Size): after every other edit of the stage files, so it reads their latest versions.
    // Its own random streams: no item moves (enemies.zig's comment has the safety rules).
    if (st.flag(.randomize_enemies)) {
        const enemy_totals = try enemies.patch(world, &patches, plan.seed_key, true, st.flag(.randomize_enemy_size), progress);
        progress.log("Enemies: {d} of {d} free-standing enemies changed, {d} resized, in {d} stage files", .{ enemy_totals.swapped, enemy_totals.free_standing, enemy_totals.resized, enemy_totals.stage_files });
    }
    if (st.is(.maps_compasses, "own") or st.is(.boss_keys, "own")) {
        // a map, compass or boss key can end up in a small chest, whose opening didn't credit the dungeon
        _ = try qol.patchSmallChestDungeonItems(&patches, progress);
        patches.endStep();
    }

    // Business Scrubs: the price of each shuffled scrub's purchase calls. A test placement takes its location off
    // the shuffled list, so test-placed scrubs are included too (they kept the vanilla price and sale line before).
    for (0..locs.len) |i| {
        if (!locationGetsPlacedItem(plan, i)) continue;
        const price = plan.scrub_prices[i] orelse continue;
        for (locs[i].price_refs) |r| try appendTo(EventEdit, &event_edits, a, r.rel, .{ .offset = r.offset, .value = .{ .price = price } });
    }
    // flows given an Ocarina's swap and tutorial (ocarina_handover.zig): their event info must list what they call
    var ocarina_changed_flows: std.ArrayList(storyskip.ChangedFlow) = .empty;
    for (try sortedKeys(std.ArrayList(EventEdit), a, &event_edits)) |rel| {
        const orig = try patches.read(rel);
        var v = evfl_view.View.init(s, orig.data) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidData => return progress.fail(error.NotAsExpected, "{s} is not a readable event flow", .{rel}),
        };
        var hand_overs: std.ArrayList(progressive_flows.HandOver) = .empty;
        // Ocarina display actors this flow now hands over (plain or as a progressive tier), for ocarina_handover.zig
        var ocarinas_handed_over: std.ArrayList(ocarina_handover.Ocarina) = .empty;
        for (event_edits.get(rel).?.items) |e| {
            switch (e.value) {
                .price => |p| v.setIntParam(e.offset, @intCast(p)),
                .actor => |actor| try v.setStringParam(e.offset, actor),
                .held_up_ocarina => |o| {
                    const display_actor = (try cloner.chestDisplayActor(o.item_base)) orelse o.fallback;
                    try v.setStringParam(e.offset, display_actor);
                    // the display actor gives no tutorial or button: swapped for the real Ocarina after (ocarina_handover.zig)
                    if (!std.mem.eql(u8, display_actor, o.fallback)) try ocarina_handover.appendOnce(a, &ocarinas_handed_over, .{ .display_actor = display_actor, .real_actor = o.fallback });
                },
                .progressive => |p| {
                    const tier_actors = try progressiveTierActors(s, world, &cloner, p, progress);
                    // the node itself keeps tier 1; the branch adds the others after the plain edits
                    try v.setStringParam(e.offset, tier_actors[0]);
                    hand_overs.append(s, .{ .item_offset = e.offset, .chain = p.chain, .tier_actors = tier_actors, .shows_item_only = p.shows_item_only }) catch return error.OutOfMemory;
                    // a held-up Ocarina tier is its display actor (progressiveTierActors)
                    for (p.chain.tiers, tier_actors) |tier, tier_actor| {
                        const real_actor = (try world.actorFor(a, tier.key, .event)) orelse continue;
                        if (World.wornEquipmentBase(tier.key) != null and !std.mem.eql(u8, tier_actor, real_actor))
                            try ocarina_handover.appendOnce(a, &ocarinas_handed_over, .{ .display_actor = tier_actor, .real_actor = real_actor });
                    }
                },
            }
        }
        v.check(s) catch return progress.fail(error.NotAsExpected, "{s}: the patched flow doesn't parse", .{rel});
        // progressive branches first: their tier copies are hand-overs too, found by the display actor they name
        var flow_data: []const u8 = v.bytesView();
        if (hand_overs.items.len > 0) {
            flow_data = try progressive_flows.branchHandOvers(s, flow_data, &v, hand_overs.items, rel, progress);
            progress.log("Progressive items: {d} hand-overs in {s} give the next tier", .{ hand_overs.items.len, fsmod.basename(rel) });
        }
        if (ocarinas_handed_over.items.len > 0) {
            flow_data = try ocarina_handover.finishHandOvers(a, flow_data, ocarinas_handed_over.items, rel, progress);
            try rememberChangedFlow(a, &ocarina_changed_flows, rel, flow_data);
        }
        try patches.emitZs(rel, orig, flow_data); // emit keeps its own copy
        patches.endStep();
    }

    if (inputs.hint_list.len > 0) {
        try hints.writeText(world, &patches, inputs.hint_list, progress);
        patches.endStep();
    }

    // Business Scrubs: a sale line of its own for each shuffled scrub, naming the item it sells
    var scrubs: std.ArrayList(textpatches.Scrub) = .empty;
    for (0..locs.len) |i| {
        if (!locationGetsPlacedItem(plan, i)) continue;
        const loc = &locs[i];
        if (loc.category != .scrub) continue;
        const item = placed[i] orelse continue;
        for (world_mod.event_locations) |spec| {
            if (!std.mem.eql(u8, spec.name, loc.name) or spec.category != .scrub) continue;
            const named = spec.events orelse continue;
            const names = a.alloc([]const u8, named.len) catch return error.OutOfMemory;
            for (named, 0..) |n, k| names[k] = n.event;
            scrubs.append(a, .{ .events = names, .item_name = try world.itemNameById(a, item) }) catch return error.OutOfMemory;
        }
    }
    if (scrubs.items.len > 0) {
        _ = textpatches.writeScrubText(world, &patches, scrubs.items, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => progress.log("warning: Business Scrub text not changed ({s}); the scrubs still sell their random items", .{progress.failureMessage()}),
            else => return err,
        };
        patches.endStep();
    }

    // flow edits that add events (faststart.zig); after the item edits above, on the latest version
    const FlowEdit = struct {
        what: []const u8,
        rel: []const u8,
        kind: enum { stones_without_mask, opening_without_movie, start_outside, memory_game, dampe_prize_spot, bridge_guard, deku_meeting, quick_chest, epona, malon_visits },
    };
    var flow_edits: std.ArrayList(FlowEdit) = .empty;
    if (st.is(.gossip_stones, "no_mask")) flow_edits.append(a, .{ .what = "Gossip Stones: No Mask of Truth", .rel = hints.gossip_flow, .kind = .stones_without_mask }) catch return error.OutOfMemory;
    // Starting Age: Adult loads the Temple of Time itself (teststart.zig): the Kokiri movie never plays then
    const adult_in_place = plan.options.start_adult and !(if (inputs.test_start) |t| t.warp != null else false);
    if (st.flag(.skip_opening) or adult_in_place) flow_edits.append(a, .{ .what = "Skip Opening Movie", .rel = faststart.opening_flow, .kind = .opening_without_movie }) catch return error.OutOfMemory;
    // every seed: a new game starts outside the Kokiri Shop, without Navi's flight and wake-up scene
    flow_edits.append(a, .{ .what = "New game start", .rel = faststart.opening_flow, .kind = .start_outside }) catch return error.OutOfMemory;
    // every seed: the Lost Woods ocarina game gives its three rewards for one won song
    flow_edits.append(a, .{ .what = "Lost Woods ocarina game", .rel = qol.memory_game_flow, .kind = .memory_game }) catch return error.OutOfMemory;
    // every seed: Dampé's gravedigging tour prize always comes out of the spot in front of the Hylian Shield grave
    // (the game's update has a copy of the flow of its own)
    for ([_][]const u8{ qol.dampe_flow, qol.dampe_flow_update }) |rel| {
        if (world.files.exists(rel)) flow_edits.append(a, .{ .what = "Dampé's gravedigging tour", .rel = rel, .kind = .dampe_prize_spot }) catch return error.OutOfMemory;
    }
    if (!st.is(.rainbow_bridge, "vanilla")) flow_edits.append(a, .{ .what = "Rainbow Bridge", .rel = qol.allsage_flow, .kind = .bridge_guard }) catch return error.OutOfMemory;
    // every seed: Malon's later visits wait until her first one at Hyrule Castle is over (no double Malon and Talon)
    flow_edits.append(a, .{ .what = "Malon and Talon", .rel = qol.malon_step_flow, .kind = .malon_visits }) catch return error.OutOfMemory;
    if (st.flag(.skip_deku_talk) and !st.is(.open_forest, "open")) flow_edits.append(a, .{ .what = "Skip the Great Deku Tree's Talk", .rel = faststart.mido_flow, .kind = .deku_meeting }) catch return error.OutOfMemory;
    if (st.flag(.quick_chests)) flow_edits.append(a, .{ .what = "Chests Without Cutscene", .rel = faststart.chest_flow, .kind = .quick_chest }) catch return error.OutOfMemory;
    if (st.flag(.skip_epona_race)) flow_edits.append(a, .{ .what = "Skip Epona Race", .rel = faststart.epona_song_flow, .kind = .epona }) catch return error.OutOfMemory;
    const dig_spot_gifts = try dampeDigSpotGifts(a, world, plan, locs, placed, progress);
    patches.endStep();
    if (dig_spot_gifts.len > 0) progress.log("Shuffle Dampe's Dig Spots: {d} dig spots give their items on the first dig", .{dig_spot_gifts.len});
    for (flow_edits.items) |fe| {
        const orig = try patches.read(fe.rel);
        const new = (switch (fe.kind) {
            .stones_without_mask => hints.stonesWithoutMask(s, orig.data, progress),
            .opening_without_movie => faststart.openingWithoutMovie(s, orig.data, progress),
            .start_outside => faststart.startOutside(s, orig.data, progress),
            .memory_game => qol.memoryGameAllRewards(s, orig.data, progress),
            .dampe_prize_spot => qol.dampePrizeAtShieldGrave(s, orig.data, dig_spot_gifts, progress),
            .bridge_guard => qol.bridgeQuestGuard(s, orig.data, progress),
            .deku_meeting => faststart.completeDekuMeeting(s, orig.data, progress),
            .quick_chest => faststart.quickChest(s, orig.data, progress),
            .epona => faststart.eponaWithoutRace(s, orig.data, progress),
            .malon_visits => qol.malonLaterVisitsGuard(s, orig.data, progress),
        }) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "{s}: {s} is not as expected in this romfs ({s}); turn the setting off", .{ fe.what, fe.rel, progress.failureMessage() }),
            else => return err,
        };
        try patches.emitZs(fe.rel, orig, new);
        progress.log("{s}: {s} changed", .{ fe.what, fsmod.basename(fe.rel) });
        patches.endStep();
    }

    // every seed: a Great Fairy's "already rewarded" check reads her own reward flag, not her vanilla reward owned
    // (great_fairy_rewards.zig; after the item edits of the same flows, on their latest versions)
    for (great_fairy_rewards.fountains) |fountain| {
        const rel = great_fairy_rewards.flowPath(a, fountain) catch return error.OutOfMemory;
        const orig = try patches.read(rel);
        const new = great_fairy_rewards.rememberRewardPerFountain(s, orig.data, fountain, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.NotAsExpected, "Great Fairy rewards: {s} is not as expected in this romfs ({s})", .{ rel, progress.failureMessage() }),
            else => return err,
        };
        try patches.emitZs(rel, orig, new);
        patches.endStep();
    }
    progress.log("Great Fairies: each fountain gives its reward until her own reward scene has played", .{});

    // every seed: each Great Fairy appears whether or not Link owns Din's Fire (great_fairy_rewards.zig)
    {
        const rel = great_fairy_rewards.triforce_mark_flow_path;
        const orig = try patches.read(rel);
        const new = great_fairy_rewards.openEveryFountainWithoutDinsFire(s, orig.data, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.NotAsExpected, "Great Fairies: {s} is not as expected in this romfs ({s})", .{ rel, progress.failureMessage() }),
            else => return err,
        };
        try patches.emitZs(rel, orig, new);
        patches.endStep();
    }
    progress.log("Great Fairies: every fountain opens without Din's Fire", .{});

    // every seed: the adult Rolling Goron can still be stopped and talked to after the Fire quest moved past him
    // (qol.zig says why); its computed flags are added with the save data (gamedata.addRollingGoronFlags)
    if (try gamedata.rollingGoronFixPossible(world)) {
        const fire_quest = try patches.read(qol.fire_quest_flow);
        const guarded = qol.rollingGoronQuestGuards(s, fire_quest.data, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => blk: {
                progress.log("warning: Rolling Goron: {s} not changed ({s}); he can't be stopped after the Fire quest moves on", .{ fsmod.basename(qol.fire_quest_flow), progress.failureMessage() });
                break :blk null;
            },
            else => return err,
        };
        if (guarded) |new_flow| {
            if (try qol.patchRollingGoronSchedule(world, &patches, progress)) {
                try patches.emitZs(qol.fire_quest_flow, fire_quest, new_flow);
                progress.log("Rolling Goron: he can be stopped and talked to after the Fire quest moves on", .{});
            }
        }
        patches.endStep();
    } else {
        progress.log("warning: Rolling Goron: Fire quest flags not as expected; he can't be stopped after the quest moves on", .{});
    }

    // Ocarinas found in chests: after the chest scenes' item guide, the display actor is swapped for the real Ocarina
    // and its tutorial shown (ocarina_handover.zig). After the flow edits, so Chests Without Cutscene is in place.
    const chest_ocarinas = try ocarinasInChests(a, world, plan, &cloner, locs, placed);
    if (chest_ocarinas.len > 0) {
        for (ocarina_handover.chest_flows) |rel| {
            if (!world.files.exists(rel)) continue;
            const orig = try patches.read(rel);
            const finished = ocarina_handover.finishChestOpenings(a, orig.data, chest_ocarinas, rel, progress) catch |err| switch (err) {
                error.NotAsExpected, error.InvalidData => {
                    progress.log("warning: {s} not changed ({s}); an Ocarina from a chest comes without its tutorial", .{ fsmod.basename(rel), progress.failureMessage() });
                    continue;
                },
                else => return err,
            };
            try patches.emitZs(rel, orig, finished);
            try rememberChangedFlow(a, &ocarina_changed_flows, rel, finished);
        }
        patches.endStep();
    }
    if (ocarina_changed_flows.items.len > 0) {
        const events = try storyskip.updateEventInfo(a, world, &patches, ocarina_changed_flows.items, progress);
        progress.log("Ocarinas: swap and tutorial added to {d} flows (event info updated for {d} events)", .{ ocarina_changed_flows.items.len, events.len });
        patches.endStep();
    }

    if (st.flag(.skip_story_scenes)) {
        // after the item edits: a skipped scene's item (read from the patched scene) is the randomized one
        try storyskip.patchStoryScenes(world, &patches, progress, &storyskip.skips, "Skip Cutscenes", false);
        patches.endStep();
        // the song scenes a stage trigger starts itself (Sheik's Requiem of Spirit)
        try storyskip.patchStandaloneSongScenes(world, &patches, progress);
        patches.endStep();
        // after the DoorOfTime skips: the first pull no longer stops in the Chamber of Sages as child
        try storyskip.patchFirstTripToAdult(world, &patches, progress);
        patches.endStep();
    }
    if (st.flag(.skip_story_scenes)) {
        // the intros whose arrival also advances a quest (the others count as played in the save data)
        try storyskip.patchAreaIntros(world, &patches, progress);
        patches.endStep();
    }
    if (st.flag(.skip_ganon_trials)) {
        // after the story / area skips, which change the same flow
        qol.patchGanonTrials(&patches, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "Skip Ganon's Trials: Defeat_Ganon is not as expected ({s}); turn the setting off", .{progress.failureMessage()}),
            else => return err,
        };
        patches.endStep();
    }

    if (st.is(.shuffle_songs, "anywhere")) {
        const n = try pickups.patchSongModels(world, &patches, &restbl, progress);
        progress.log("Songs Anywhere: {d} songs show Sheik's harp in chests, gifts and shops", .{n});
        patches.endStep();
    }
    // character gifts holding an Ocarina show its chest display actor (npcrewards.builtPropItemBase says why); built
    // here so cloner.finish writes its table rows. The list of changed gifts is used again below, so it is in the
    // generation arena.
    const changed_gifts = npcrewards.changedLocations(a, plan, placed) catch return error.OutOfMemory;
    var gift_built_props: std.ArrayList(npcrewards.BuiltProp) = .empty;
    for (changed_gifts) |gift| {
        const item_base = npcrewards.builtPropItemBase(world.items.name(gift.item)) orelse continue;
        const prop_actor = (try cloner.chestDisplayActor(item_base)) orelse continue;
        gift_built_props.append(a, .{ .item = gift.item, .actor = prop_actor }) catch return error.OutOfMemory;
    }

    // world pickups and shelves: RSDB rows and size-table entries
    try cloner.finish();
    patches.endStep();

    if (st.flag(.bag_bombs_no_bracelet)) {
        // Bag bombs share one LiftableParam resource path; every pack that carries a copy must agree, otherwise
        // whichever pack loads first decides. Bomb flowers keep their own (bracelet) grade.
        for (bomb_packs) |rel| {
            if (!world.files.exists(rel)) continue;
            // the scratch memory is cleared after every pack (also the ones skipped below)
            defer patches.endStep();
            const orig = try patches.read(rel);
            const entry = (sarc.find(s, orig.data, bomb_lift_param) catch return error.InvalidData) orelse
                return progress.fail(error.NotAsExpected, "{s} has no {s}", .{ rel, bomb_lift_param });
            const sub = entry.data;
            const grade = (try byml.loadDict(s, sub)).getInt("LiftGrade") orelse continue;
            if (grade != bracelet_grade) continue;
            const new_sub = try byml.patchRootU32(s, sub, "LiftGrade", default_grade);
            var out: std.ArrayList(u8) = .empty;
            out.appendSlice(s, orig.data[0..entry.start]) catch return error.OutOfMemory;
            out.appendSlice(s, new_sub) catch return error.OutOfMemory;
            out.appendSlice(s, orig.data[entry.end..]) catch return error.OutOfMemory;
            try patches.emitZs(rel, orig, out.items);
        }
    }

    const bridge_ok = st.flag(.shuffle_ocarinas) and try qol.patchOcarinaBridge(world, &patches, progress);
    patches.endStep();

    // three ways to own a start item: a save-data default (IsGet + pouch count: songs, single items), the game's own
    // pouch action for ocarinas (it records which ocarina Link holds), or, for anything else (bags, ammo, rupees,
    // hearts, medallions, tokens...), the gift call at the end of the opening (faststart.giveAtStart)
    var start_by_event: std.ArrayList([]const u8) = .empty;
    var start_gifts: std.ArrayList([]const u8) = .empty;
    var start_items: std.ArrayList([]const u8) = .empty;
    var start_ids: std.ArrayList(usize) = .empty;
    // the Spiritual Stones and medallions a new game starts with, in hand-over order (the medallions menu names them)
    var start_rewards: std.ArrayList([]const u8) = .empty;
    for (plan.start_locs, 0..) |is_start, i| if (is_start) start_ids.append(a, i) catch return error.OutOfMemory;
    std.mem.sort(usize, start_ids.items, locs, struct {
        fn less(l: []world_mod.Location, x: usize, y: usize) bool {
            return std.mem.order(u8, l[x].id, l[y].id) == .lt;
        }
    }.less);
    // a progressive item handed over at the start can't branch: the first copy of a line is its first tier, the
    // next copy the second, and so on (nothing of the line is owned before the start)
    var start_copies = std.StringHashMap(usize).init(a);
    var start_check_items: std.ArrayList(ItemId) = .empty;
    for (start_ids.items) |i| {
        start_check_items.append(a, placed[i] orelse plan.fixed[i] orelse continue) catch return error.OutOfMemory;
    }
    // the Starting Inventory and a test plan's start items, handed over the same ways, after the start checks' (a
    // progressive one gives the next tier after theirs)
    // (Start With One Heart: a test plan's heart items are left out too, as the Starting Inventory's are in fill)
    var test_start_items: std.ArrayList(ItemId) = .empty;
    if (inputs.test_start) |t| for (t.items) |test_item| {
        if (st.flag(.hardcore_one_heart_start) and fill.isHeartItem(plan.itemName(test_item))) continue;
        test_start_items.append(a, test_item) catch return error.OutOfMemory;
    };
    const all_start_items = std.mem.concat(a, ItemId, &.{ start_check_items.items, plan.start_inventory, test_start_items.items }) catch return error.OutOfMemory;
    for (all_start_items) |placed_item| {
        var item = placed_item;
        if (fill.progressiveChainOf(plan, placed_item)) |chain| {
            const slot = start_copies.getOrPut(chain.key) catch return error.OutOfMemory;
            if (!slot.found_existing) slot.value_ptr.* = 0;
            const tier = chain.tiers[@min(slot.value_ptr.*, chain.tiers.len - 1)];
            slot.value_ptr.* += 1;
            item = try items.intern(tier.key);
        }
        const actor = try requireActor(a, world, item, .event, progress);
        if (textpatches.isDungeonReward(actor) and !flows.contains(start_rewards.items, actor)) start_rewards.append(a, actor) catch return error.OutOfMemory;
        if (flows.contains(&faststart.start_by_event, actor)) {
            start_by_event.append(a, actor) catch return error.OutOfMemory;
        } else if (plan.grantable(item) catch |err| return mapFill(err)) {
            start_items.append(a, actor) catch return error.OutOfMemory;
        } else {
            start_gifts.append(a, actor) catch return error.OutOfMemory;
        }
    }
    // a Slingshot or Bow in the start items brings its base bag at the start, added silently like an ocarina (found
    // in the game, the ActionGuide hook adds it: basebags.zig)
    var start_weapons: std.ArrayList([]const u8) = .empty;
    for ([_][]const []const u8{ start_items.items, start_gifts.items, start_by_event.items }) |list| start_weapons.appendSlice(a, list) catch return error.OutOfMemory;
    for (start_weapons.items) |actor| {
        const bag = basebags.baseBagOf(actor) orelse continue;
        if (world.actorExists(bag) and !flows.contains(start_by_event.items, bag)) start_by_event.append(a, bag) catch return error.OutOfMemory;
    }
    // the shelves' computed flags, each once, sorted
    std.mem.sort(gamedata.ShopPresence, shop_presences.items, {}, lessPresence);
    var unique: std.ArrayList(gamedata.ShopPresence) = .empty;
    for (shop_presences.items) |p| {
        if (unique.items.len > 0 and presenceEql(unique.items[unique.items.len - 1], p)) continue;
        unique.append(a, p) catch return error.OutOfMemory;
    }
    // Starting Age: Adult's save data, then a test plan's (applied last, after the settings' own)
    const start_adult = plan.options.start_adult;
    var age_changes: std.ArrayList(gamedata.Change) = .empty;
    if (start_adult) {
        age_changes.appendSlice(a, &teststart.adult_start_changes) catch return error.OutOfMemory;
        // the opened door (door.zig) opens from quest step Ready on, as with Door of Time: Open; Skip Child Zelda
        // already moves the quest further
        if (!st.flag(.skip_child_zelda)) age_changes.append(a, .{ .kind = .enum_value, .flag = gamedata.door_quest_enum, .text = gamedata.door_quest_step }) catch return error.OutOfMemory;
    }
    if (st.flag(.skip_npc_dialogs)) {
        // the long story talks that only talk count as heard (npcdialogs.zig)
        const heard = try npcdialogs.heardFlags(a, world);
        const heard_changes = try npcdialogs.changes(a, world, heard);
        age_changes.appendSlice(a, heard_changes) catch return error.OutOfMemory;
        progress.log("Skip NPC Dialogs: {d} story talks count as heard", .{heard_changes.len});
    }
    const plan_changes: []const gamedata.Change = if (inputs.test_start) |t| t.changes else &.{};
    const test_changes = std.mem.concat(a, gamedata.Change, &.{ age_changes.items, plan_changes }) catch return error.OutOfMemory;
    const gd_ok = gamedata.apply(s, world, &patches, st, progress, bridge_ok, start_items.items, unique.items, test_changes) catch |err| switch (err) {
        error.NotAsExpected => return progress.fail(error.SettingFailed, "Items Shuffled Per Shop: {s}; turn the setting off", .{progress.failureMessage()}),
        else => return err,
    };
    patches.endStep();
    const opening_gifts: []const []const u8 = start_gifts.items;
    if (start_by_event.items.len > 0 or opening_gifts.len > 0) {
        defer patches.endStep();
        const rel = faststart.start_item_flow;
        // after Skip Opening Movie's edit of the same flow, if any
        const orig = try patches.read(rel);
        const new = faststart.giveAtStart(s, orig.data, start_by_event.items, opening_gifts, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "Start items: {s} is not as expected in this romfs ({s})", .{ rel, progress.failureMessage() }),
            else => return err,
        };
        try patches.emitZs(rel, orig, new);
        if (opening_gifts.len > 0) {
            const doc = try evfl.read(s, new);
            _ = storyskip.updateEventInfo(s, world, &patches, &.{.{ .name = "OpeningEvent", .flowchart = doc.flowchart.? }}, progress) catch |err| switch (err) {
                error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "Start items: the opening's event info could not be updated ({s})", .{progress.failureMessage()}),
                else => return err,
            };
        }
        var all: std.ArrayList([]const u8) = .empty;
        all.appendSlice(a, start_by_event.items) catch return error.OutOfMemory;
        all.appendSlice(a, opening_gifts) catch return error.OutOfMemory;
        progress.log("Start items handed over when a new game starts: {s}", .{std.mem.join(a, ", ", all.items) catch return error.OutOfMemory});
    }
    // the new game's start: the medallions menu, Starting Age: Adult and a test plan's start (a test plan's spawn wins
    // over the adult start's place; the adult start's quests, flags and Master Sword stay)
    // the medallions menu only opens when the start hands over a Spiritual Stone or a medallion: without one its
    // "added to Key Items" line would be empty (test report: the menu played with an empty text box)
    var opening_start = teststart.OpeningStart{ .open_important_menu = start_rewards.items.len > 0 };
    if (start_adult) {
        opening_start.quest_steps = &teststart.adult_start_quests;
        opening_start.flags = &teststart.adult_start_flags;
        opening_start.equip = &teststart.adult_start_equip;
        if (adult_in_place) opening_start.in_place = teststart.adult_start_place;
    }
    if (inputs.test_start) |test_start| {
        // a test plan's own spawn: the normal opening, with the change at its end
        if (test_start.warp) |w| opening_start.warp = w;
        opening_start.time_hour = test_start.time_hour;
    }
    // nothing to add (a child start without a Stone or medallion at the start, no test plan start): the opening
    // stays the game's (startAtSpawn refuses an empty start)
    if (!opening_start.isEmpty()) {
        // after the start items' edit of the same flow, so the scene change comes after the items are handed over
        defer patches.endStep();
        const orig = try patches.read(teststart.opening_flow);
        const new = teststart.startAtSpawn(s, orig.data, opening_start, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "New game start: {s} is not as expected ({s})", .{ teststart.opening_flow, progress.failureMessage() }),
            else => return err,
        };
        try patches.emitZs(teststart.opening_flow, orig, new.data);
        if (opening_start.open_important_menu and opening_start.warp == null) progress.log("New game: the medallions menu opens once at the start", .{});
    }
    // the event checks that hand over a Spiritual Stone or a medallion: the medallions menu opens after them too
    // (rewardmenu.zig); a check handed over at the start is the start's
    var reward_hand_overs: std.ArrayList(rewardmenu.RewardHandOver) = .empty;
    for (locs, 0..) |l, i| {
        if (l.event_refs.len == 0 or plan.start_locs[i]) continue;
        const item = placed[i] orelse plan.fixed[i] orelse l.vanilla;
        const actor = (try world.handedOutActorForId(a, item, .event)) orelse continue;
        if (!textpatches.isDungeonReward(actor)) continue;
        var rels: std.ArrayList([]const u8) = .empty;
        for (l.event_refs) |r| if (!flows.contains(rels.items, r.rel)) rels.append(a, r.rel) catch return error.OutOfMemory;
        reward_hand_overs.append(a, .{ .location = l.name, .rels = rels.items, .actor = actor }) catch return error.OutOfMemory;
    }
    const start_menu = opening_start.open_important_menu and opening_start.warp == null;
    // the menu's line: the start's rewards when only the start opens it; "Added to Key Items" when rewards found
    // later open it too (textpatches.writeStartRewardText)
    const menu_line_names_start = start_menu and reward_hand_overs.items.len == 0;
    const menu_line_changed = start_menu or reward_hand_overs.items.len > 0;
    if (menu_line_changed) {
        defer patches.endStep();
        const named: []const []const u8 = if (menu_line_names_start) start_rewards.items else &.{};
        _ = textpatches.writeStartRewardText(world, &patches, named, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "The medallions menu's text: {s}", .{progress.failureMessage()}),
            else => return err,
        };
        if (menu_line_names_start) {
            progress.log("New game: the medallions menu names {s}", .{std.mem.join(a, ", ", start_rewards.items) catch return error.OutOfMemory});
        } else {
            progress.log("The medallions menu says \"Added to Key Items\" (it opens after Spiritual Stones and medallions from event checks)", .{});
        }
    }
    if (adult_in_place) {
        // the new game loads adult Castle Town instead of Kokiri Forest (teststart.firstAreaAdult)
        defer patches.endStep();
        const rel = teststart.first_area_sequence;
        const orig = patches.read(rel) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return progress.fail(error.SettingFailed, "Starting Age: Adult: {s} couldn't be read; start as child", .{rel}),
        };
        const new = teststart.firstAreaAdult(s, orig.data, progress) catch |err| switch (err) {
            error.NotAsExpected => return progress.fail(error.SettingFailed, "Starting Age: Adult: {s}; start as child", .{progress.failureMessage()}),
            else => return err,
        };
        try patches.emit(rel, orig.data, new, null, false);
        progress.log("Starting Age: Adult (a new game loads the Temple of Time as adult, at the Prelude of Light spot, with the Master Sword)", .{});
    }

    if (st.flag(.saria_song_ocarina)) {
        if (gd_ok) {
            try qol.patchSariaSong(world, &patches, progress, gamedata.saria_gate_old, gamedata.saria_gate_new);
        } else {
            progress.log("warning: could not add the ocarina save flag; Saria's Song still needs Zelda", .{});
        }
    }
    if (st.is(.open_forest, "open")) _ = try qol.patchOpenForestMido(&patches, progress);
    if (st.flag(.skip_child_zelda)) _ = try qol.patchKokiriSchedules(world, &patches, progress);
    if (st.is(.open_zora, "open")) _ = try qol.patchOpenZoraArrival(&patches, progress, gamedata.zora_open_quest_step);
    // an adult start needs the door open (OotrR forces Door of Time: Open with it): child Link walks out through it
    if ((st.is(.open_door, "open") or start_adult) and !try door.patchOpenDoor(&patches, progress)) {
        if (start_adult) return progress.fail(error.SettingFailed, "Starting Age: Adult needs the Door of Time open, which could not be applied to this romfs; start as child", .{});
        return progress.fail(error.SettingFailed, "Door of Time: Open could not be applied to this romfs; set the Door of Time to Closed", .{});
    }
    // every seed: the logic counts on changing age whenever Link has been adult (pedestal.zig)
    if (!try pedestal.patchAdultPedestal(world, &patches, progress)) {
        progress.log("warning: the adult Master Sword pedestal may only work after the Forest Temple in this seed", .{});
    }
    patches.endStep();
    // Title Screen Subtitle: the randomizer's name under the title screen's logo (titlelogo.zig)
    if (st.flag(.title_subtitle)) {
        try titlelogo.patchTitleSubtitle(world, &patches, inputs.cache, progress);
        patches.endStep();
    }
    // Cosmetics: Navi's colors (navi_colors.zig); left out when every color is the game's own
    if (inputs.cosmetics.changesNaviColors()) {
        try navi_colors.patchNaviColors(&patches, &inputs.cosmetics, progress);
        patches.endStep();
    }
    // Cosmetics: the tunics' colors (tunic_colors.zig); left out when every tunic keeps the game's color
    if (inputs.cosmetics.changesTunicColors()) {
        try tunic_colors.patchTunicColors(&patches, &restbl, &inputs.cosmetics, progress);
        patches.endStep();
    }
    // Cosmetics: the hearts' and magic meter's colors (hud_colors.zig), after the title screen's subtitle: both are
    // in the Common texture archive, and this step recolors the subtitled one
    if (inputs.cosmetics.changesHudColors()) {
        try hud_colors.patchHudColors(&patches, &inputs.cosmetics, progress);
        patches.endStep();
    }
    if (!st.is(.shuffle_songs, "vanilla")) try qol.patchSongTeaching(world, &patches, progress);
    if (st.flag(.shuffle_weird_egg)) try qol.patchEggHatchGuard(&patches, progress);
    if (st.flag(.dodongo_bag_bombs) and !try qol.patchDodongoBagBombs(world, &patches, &restbl, progress)) {
        // the logic already counted bag bombs for the entrance, so the seed would not be safe
        return progress.fail(error.SettingFailed, "Dodongo's Cavern boulder not recognised in this romfs; turn off 'Bag Bombs Open Dodongo's Cavern'", .{});
    }
    if (st.flag(.anju_one_cucco)) try qol.patchAnju(world, &patches, progress, 1);
    if (st.flag(.big_poe_one)) _ = try qol.patchBigPoeOne(&patches, progress);
    // the small flow edits above each touch one or two files, so they share one step
    patches.endStep();

    // Hardcore: Scarce Heart Drops (hardcore.zig); after the pots and enemies have their own changes, which it keeps
    if (st.flag(.hardcore_scarce_heart_drops)) {
        try hardcore.makeHeartDropsScarce(world, &patches, &restbl, progress);
        patches.endStep();
    }
    // Hardcore: Start With One Heart (hardcore.zig): the new game's own Life and MaxLife; the save defaults are set too
    if (st.flag(.hardcore_one_heart_start)) {
        try hardcore.patchOneHeartNewGame(&patches, progress);
        patches.endStep();
    }
    // Hardcore: Death Erases the Save (hardcore.zig); its saved flag is added with the save data (gamedata.apply)
    if (st.flag(.hardcore_delete_save_on_death)) {
        try hardcore.patchDeathErasesSave(&patches, progress);
        patches.endStep();
    }

    if (st.flag(.skip_cutscenes)) {
        defer patches.endStep();
        // One shared component blocks skipping (opening, credits, title demos); switch it off.
        if (world.files.exists(skip_setting)) {
            const orig = try patches.read(skip_setting);
            const root = try byml.loadDict(s, orig.data);
            if (root.get("IsDisableSkip")) |v| {
                if (v.isTruthy()) {
                    try root.put(s, "IsDisableSkip", .{ .bool = false });
                    try patches.emit(skip_setting, orig.data, try byml.dumpDefault(s, .{ .dict = root }), null, false);
                }
            }
        } else {
            progress.log("warning: cutscene skip setting not found in this romfs; skipped", .{});
        }
    }

    // character gifts and minigames: the model they show and the lines that name the reward follow the shuffled item
    // (the list is used by both steps, so it is in the generation arena)
    const changed = changed_gifts;
    if (menu_line_names_start) {
        // the Deku Tree's display shares the medallions menu's line, which then names the start's rewards
        _ = npcrewards.useItemWindowForKeptImportantDisplays(world, &patches, changed, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "The Deku Tree's reward window: {s}", .{progress.failureMessage()}),
            else => return err,
        };
        patches.endStep();
    }
    if (changed.len > 0) {
        _ = npcrewards.swapModels(world, &patches, changed, gift_built_props.items, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => progress.log("warning: reward models left as they are ({s})", .{progress.failureMessage()}),
            else => return err,
        };
        patches.endStep();
        _ = npcrewards.writeText(world, &patches, changed, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => progress.log("warning: reward text left as it is ({s})", .{progress.failureMessage()}),
            else => return err,
        };
        patches.endStep();
    }
    // after the reward displays above: the medallions menu after each Stone and medallion an event check hands over
    if (reward_hand_overs.items.len > 0) {
        const with_menu = rewardmenu.addMenuAfterRewardHandOvers(&patches, reward_hand_overs.items, progress) catch |err| switch (err) {
            error.NotAsExpected, error.InvalidData => return progress.fail(error.SettingFailed, "The medallions menu after rewards: {s}", .{progress.failureMessage()}),
            else => return err,
        };
        patches.endStep();
        progress.log("Medallions menu: opens after {d} Spiritual Stone / medallion hand-overs", .{with_menu});
    }

    // last of the flow edits, so every other change to DoorOfTime is in: the altar tells the bridge requirement
    textpatches.writeBridgeText(world, &patches, st, plan.barren_dungeons, progress) catch |err| switch (err) {
        error.NotAsExpected, error.InvalidData => progress.log("warning: the Temple of Time altar couldn't show the bridge requirement ({s})", .{progress.failureMessage()}),
        else => return err,
    };
    patches.endStep();

    return writeFiles(gpa, a, world, &patches, &restbl, rt_rel, rt_dictionary, inputs.out_romfs, inputs.cache, progress);
}

fn mapFill(err: fill.FillError) PatchError {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.GameFiles => error.GameFiles,
        error.InvalidData => error.InvalidData,
        else => error.NotAsExpected,
    };
}

/// The order Python sorted the (name, condition, negated, owned) tuples in.
fn lessPresence(_: void, x: gamedata.ShopPresence, y: gamedata.ShopPresence) bool {
    switch (std.mem.order(u8, x.name, y.name)) {
        .lt => return true,
        .gt => return false,
        .eq => {},
    }
    switch (std.mem.order(u8, x.condition, y.condition)) {
        .lt => return true,
        .gt => return false,
        .eq => {},
    }
    if (x.negated != y.negated) return !x.negated;
    return std.mem.order(u8, x.owned, y.owned) == .lt;
}

fn presenceEql(x: gamedata.ShopPresence, y: gamedata.ShopPresence) bool {
    return std.mem.eql(u8, x.name, y.name) and std.mem.eql(u8, x.condition, y.condition) and x.negated == y.negated and std.mem.eql(u8, x.owned, y.owned);
}

/// A chest of a patched stage file: its stage folder, where it stands and its size now.
const ChestSpot = struct { folder: []const u8, spot: [3]f64, size: world_mod.ChestSize };

/// Adds the chests of stage file `rel` (patched, `actors`) to `spots`. `allocator` outlives the file's tree.
fn rememberChestSpots(allocator: Allocator, spots: *std.ArrayList(ChestSpot), rel: []const u8, actors: *const byml.Array) PatchError!void {
    const folder = stageFolderOf(rel) orelse return;
    for (actors.items.items) |chest_value| {
        const chest = chest_value.asDict() orelse continue;
        const chest_actor = chest.getString("Gyaml") orelse continue;
        const size: world_mod.ChestSize = if (std.mem.endsWith(u8, chest_actor, pickups.big_tier_chest_suffix)) .big else world_mod.chestSizeOf(chest_actor);
        if (size == .none) continue;
        const spot = spotOf(chest) orelse continue;
        spots.append(allocator, .{ .folder = folder, .spot = spot, .size = size }) catch return error.OutOfMemory;
    }
}

/// Chest Size Matches Contents: each chest's keep-away area (DropKeepAwayArea_TBox_A_01 / _A_02, at the same spot
/// as its chest, dump: Banc/KokiriForest) takes the size of the chest now there, so the space a big chest needs is
/// kept clear as it is for the game's own big chests. Why every file of the chest's stage folder: the area can be
/// in another of its files than the chest (Kokiri Forest's Deku Shield chest is in _Child_Static, its area in
/// _Child_Dynamic). Returns how many areas changed.
/// `keep` outlives the steps (each folder is one, its files' trees freed after it).
fn matchKeepAwayAreasToChests(keep: Allocator, patches: *patchset.PatchSet, world: *World, spots: []const ChestSpot) PatchError!usize {
    const a = patches.allocator;
    var folders: std.ArrayList([]const u8) = .empty;
    for (spots) |sp| {
        for (folders.items) |f| {
            if (std.mem.eql(u8, f, sp.folder)) break;
        } else folders.append(keep, sp.folder) catch return error.OutOfMemory;
    }
    var moved: usize = 0;
    for (folders.items) |folder| {
        const dir = std.fmt.allocPrint(a, "Banc/{s}", .{folder}) catch return error.OutOfMemory;
        const names = world.files.listDir(a, dir) catch continue;
        for (names) |name| {
            if (!std.mem.endsWith(u8, name, ".bcett.byml.zs") or std.mem.startsWith(u8, name, "Demo_")) continue;
            const rel = std.fmt.allocPrint(a, "{s}/{s}", .{ dir, name }) catch return error.OutOfMemory;
            const orig = try patches.read(rel);
            const doc = try byml.load(a, orig.data);
            const root = (doc.root orelse continue).asDict() orelse continue;
            const actors = root.getArray("Actors") orelse continue;
            var changed: usize = 0;
            for (actors.items.items) |area_value| {
                const area = area_value.asDict() orelse continue;
                const current = area.getString("Gyaml") orelse continue;
                if (!std.mem.eql(u8, current, keep_away_small) and !std.mem.eql(u8, current, keep_away_big)) continue;
                const area_spot = spotOf(area) orelse continue;
                for (spots) |sp| {
                    if (!std.mem.eql(u8, sp.folder, folder) or !sameSpot(sp.spot, area_spot)) continue;
                    const wanted = if (sp.size == .big) keep_away_big else keep_away_small;
                    if (!std.mem.eql(u8, current, wanted)) {
                        try area.put(a, "Gyaml", .{ .string = wanted });
                        changed += 1;
                    }
                    break;
                }
            }
            if (changed > 0) try patches.emitZs(rel, orig, try byml.dumpDefault(a, .{ .dict = root }));
            moved += changed;
        }
        patches.endStep();
    }
    return moved;
}

/// "Banc/KokiriForest/KokiriForest_Child_Dynamic.bcett.byml.zs" -> "KokiriForest"
fn stageFolderOf(rel: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, rel, "Banc/")) return null;
    const rest = rel["Banc/".len..];
    const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return null;
    return rest[0..slash];
}

fn spotOf(actor: *const byml.Dict) ?[3]f64 {
    const t = actor.getArray("Translate") orelse return null;
    if (t.items.items.len != 3) return null;
    var out: [3]f64 = undefined;
    for (t.items.items, 0..) |v, i| out[i] = v.asFloat() orelse return null;
    return out;
}

const keep_away_small = "DropKeepAwayArea_TBox_A_01";
const keep_away_big = "DropKeepAwayArea_TBox_A_02";

fn sameSpot(x: [3]f64, y: [3]f64) bool {
    for (x, y) |xf, yf| if (@abs(xf - yf) > 0.01) return false;
    return true;
}

/// Chest Size Matches Contents: big for a key item (isChestKeyItem), small for anything else.
fn chestSizeFor(plan: *fill.Plan, item: ItemId) world_mod.ChestSize {
    return if (isChestKeyItem(plan, item)) .big else .small;
}

/// A key item for Chest Size Matches Contents, as the classic randomizer's chest sizes: what the logic can need
/// (logic.isProgression: weapons, tools, songs, Spiritual Stones, bottles, progressive upgrades, key rings and boss
/// keys of their own) but the Gold Skulltula Tokens, the Medallions, and every Small Key and Boss Key.
fn isChestKeyItem(plan: *fill.Plan, item: ItemId) bool {
    const name = plan.itemName(item);
    if (std.mem.eql(u8, name, @tagName(logic.Item.Token_Gold))) return false;
    if (logic.isProgression(item)) return true;
    if (fill.isReward(name)) return true;
    if (fill.dungeonItemType(name)) |kind| return kind == .small_keys or kind == .boss_keys;
    return false;
}

// ------------------------------------------------------------------------- Chest Size Matches Contents: the opening
// A chest plays its opening from its GetEventName: the actor's default (blackboard GetEventName: Obj_TBox_A_02 and
// the big chests built from it play Dm_SY_Treasurebox, the long opening; Obj_TBox_A_01 and Obj_TBox_A_06 play
// Dm_SY_TreasureboxSmall, the short one), or the stage's own (Dynamic GetEventName). The stage's own events add a Navi
// comment or a camera move and then play one of the two (dump: every EventTransition to them). Most play the long
// opening, as the dungeon maps, compasses and boss keys were in big chests; Mido's house chests play the short one.
// Moved into a chest of the other size, the opening didn't match it (0.8.3 test report): such a chest gets the
// opening of its size instead, losing the Navi comment.
const big_chest_opening = "Dm_SY_Treasurebox";
const small_chest_opening = "Dm_SY_TreasureboxSmall";
/// the stage's own chest events that play the short opening (Dm_SY_TreasureboxSmall:Success_MidoHouse)
const own_events_with_small_opening = [_][]const u8{"KokiriForest_TreasureBox_NaviChatOff"};
/// the stage's own chest events left as they are: they do more than show the opening (a story flag: the Serenade of
/// Water's SageOfWater_GetWaterSerenade; Nabooru taken away), or belong to a minigame's chests, which keep their sizes
const own_events_kept = [_][]const u8{ "SageOfWater_MelodyGet_Water", "SageOfSpirit_NaboorIsTakenAway" };
const minigame_event_prefix = "MiniGame_";

/// The size of the opening a chest's GetEventName (`event`, null: the actor's default) plays.
fn openingSizeOf(event: ?[]const u8, chest_size: world_mod.ChestSize) world_mod.ChestSize {
    const name = event orelse return chest_size;
    if (std.mem.eql(u8, name, small_chest_opening) or flows.contains(&own_events_with_small_opening, name)) return .small;
    return .big;
}

/// The size of chest actor `chest_actor`, the big chests built to check what the player owns included.
fn finalChestSize(chest_actor: []const u8) world_mod.ChestSize {
    if (std.mem.endsWith(u8, chest_actor, pickups.big_tier_chest_suffix)) {
        return world_mod.chestSizeOf(chest_actor[0 .. chest_actor.len - pickups.big_tier_chest_suffix.len]);
    }
    return world_mod.chestSizeOf(chest_actor);
}

/// Chest Size Matches Contents: the chest plays the opening of its (final) size.
fn matchChestOpeningToSize(a: Allocator, chest: *byml.Dict) PatchError!void {
    const chest_size = finalChestSize(chest.getString("Gyaml") orelse "");
    if (chest_size == .none) return;
    const own_event: ?[]const u8 = if (chest.getDict("Dynamic")) |dyn| dyn.getString("GetEventName") else null;
    if (own_event) |name| {
        if (flows.contains(&own_events_kept, name) or std.mem.startsWith(u8, name, minigame_event_prefix)) return;
    }
    if (openingSizeOf(own_event, chest_size) == chest_size) return;
    const dyn = try chest.ensureDict(a, "Dynamic");
    try dyn.put(a, "GetEventName", .{ .string = if (chest_size == .big) big_chest_opening else small_chest_opening });
}

test "an item lying in a pot's place is taken off its stage's pot reset, other pots stay on it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const item_spot_hash: u64 = 4262167623178799478;
    const plain_pot_hash: u64 = 13260935631141400078;
    const actors = try byml.Array.create(a);
    // a pot reset naming an item spot and a plain pot, and an actor of another kind linking to the item spot
    for ([_][]const u8{ pot_reset_actor_name, "Obj_SomethingElse" }) |gyaml| {
        const actor = try byml.Dict.create(a);
        try actor.put(a, "Gyaml", .{ .string = gyaml });
        const links = try byml.Array.create(a);
        for ([_]u64{ plain_pot_hash, item_spot_hash }) |dst| {
            const link = try byml.Dict.create(a);
            try link.put(a, "Name", .{ .string = "Reference" });
            try link.put(a, "Dst", .{ .uint64 = dst });
            try links.append(a, .{ .dict = link });
        }
        try actor.put(a, "Links", .{ .array = links });
        try actors.append(a, .{ .dict = actor });
    }
    try std.testing.expectEqual(@as(usize, 0), unlinkItemSpotsFromPotResets(actors, &.{}));
    try std.testing.expectEqual(@as(usize, 1), unlinkItemSpotsFromPotResets(actors, &.{item_spot_hash}));
    const reset_links = actors.items.items[0].asDict().?.getArray("Links").?;
    try std.testing.expectEqual(@as(usize, 1), reset_links.items.items.len);
    try std.testing.expectEqual(@as(?i128, plain_pot_hash), reset_links.items.items[0].asDict().?.getInt("Dst"));
    try std.testing.expectEqual(@as(usize, 2), actors.items.items[1].asDict().?.getArray("Links").?.items.items.len);
}

test "a chest plays the opening of its size" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { gyaml: []const u8, event: ?[]const u8, expected: ?[]const u8 };
    const cases = [_]Case{
        // a dungeon map chest (long opening with a Navi comment) made small
        .{ .gyaml = "Obj_TBox_A_01", .event = "InsideTheDekuTree_GetMap", .expected = small_chest_opening },
        // a Mido's house chest (short opening) made big, and one that checks what you own
        .{ .gyaml = "Obj_TBox_A_02", .event = "KokiriForest_TreasureBox_NaviChatOff", .expected = big_chest_opening },
        .{ .gyaml = "Obj_TBox_A_02_NoBake" ++ pickups.big_tier_chest_suffix, .event = "KokiriForest_TreasureBox_NaviChatOff", .expected = big_chest_opening },
        // already matching, the actor's default, or kept for the story: unchanged
        .{ .gyaml = "Obj_TBox_A_02", .event = "ForesetTemple_GetBossKey", .expected = "ForesetTemple_GetBossKey" },
        .{ .gyaml = "Obj_TBox_A_06", .event = null, .expected = null },
        .{ .gyaml = "Obj_TBox_A_01", .event = "SageOfWater_MelodyGet_Water", .expected = "SageOfWater_MelodyGet_Water" },
        // a chest without sizes (invisible) keeps its event
        .{ .gyaml = "Obj_TBox_GlassTruth_A_01", .event = "BottomOfTheWell_GetCompass", .expected = "BottomOfTheWell_GetCompass" },
    };
    for (cases) |case| {
        const chest = try byml.Dict.create(a);
        try chest.put(a, "Gyaml", .{ .string = case.gyaml });
        if (case.event) |event| {
            const dyn = try chest.ensureDict(a, "Dynamic");
            try dyn.put(a, "GetEventName", .{ .string = event });
        }
        try matchChestOpeningToSize(a, chest);
        const got: ?[]const u8 = if (chest.getDict("Dynamic")) |dyn| dyn.getString("GetEventName") else null;
        if (case.expected) |expected| try std.testing.expectEqualStrings(expected, got.?) else try std.testing.expect(got == null);
    }
}

/// The chest of size `size` that checks what the player owns, in place of `original_chest`, or null when there is
/// none: the game's small one (world.conditionalChestActor); a big one only with Chest Size Matches Contents
/// (pickups.bigTierChest), and the small one when that can't be made. A chest without sizes (an invisible chest)
/// keeps its own answer.
fn checkingChestOf(cloner: *pickups.PickupCloner, original_chest: []const u8, size: world_mod.ChestSize, size_matches: bool, progress: *Progress) PatchError!?[]const u8 {
    switch (size) {
        .none => return world_mod.conditionalChestActor(original_chest),
        .small => return world_mod.conditionalChestActor(world_mod.chestOfSize(original_chest, .small) orelse original_chest),
        .big => {
            if (!size_matches) return null;
            const big_chest = world_mod.chestOfSize(original_chest, .big) orelse return null;
            if (try cloner.bigTierChest(big_chest)) |made| return made;
            progress.log("warning: no big chest that checks what you own; {s} stays small for a progressive item", .{original_chest});
            return world_mod.conditionalChestActor(world_mod.chestOfSize(original_chest, .small) orelse original_chest);
        },
    }
}

/// The edit of one placement: a chest's drop, a shelf's actor, a Skulltula's drop or a world pickup. `a` is the stage
/// file's scratch memory (the actor tree's edits); `keep` holds the shop flag names, which outlive the stage file.
fn patchActor(
    a: Allocator,
    keep: Allocator,
    world: *World,
    plan: *fill.Plan,
    cloner: *pickups.PickupCloner,
    shop_presences: *std.ArrayList(gamedata.ShopPresence),
    /// the stand-in items of the progressive copies on shelves (progressive_pickups.zig)
    stand_in_needs: *const progressive_pickups.Needs,
    /// Potsanity: the save keys of the pots holding items, changed after the stage files
    pot_keys: *PotSaveKeys,
    actor: *byml.Dict,
    edit: StageEdit,
    quick_vanilla: bool,
    refills: bool,
    progress: *Progress,
) PatchError!void {
    const loc = &world.locations.items[edit.loc];
    const item = edit.item;
    const name = world.items.name(item);
    switch (loc.kind) {
        .chest => {
            const original_chest = actor.getString("Gyaml") orelse "";
            // Chest Size Matches Contents: the size the item asks for; otherwise the chest's own
            const own_size = world_mod.chestSizeOf(original_chest);
            const size_matches = plan.st.flag(.chest_size_matches);
            const wanted_size = if (size_matches and own_size != .none) chestSizeFor(plan, item) else own_size;
            if (edit.resize_only) {
                if (world_mod.chestOfSize(original_chest, wanted_size)) |sized| try actor.put(a, "Gyaml", .{ .string = sized });
                return;
            }
            const dyn = try actor.ensureDict(a, "Dynamic");
            if (dyn.getString("GetEventName")) |ev| {
                if (flows.contains(&item_get_events, ev) and (item != loc.vanilla or quick_vanilla)) {
                    // the chest's own event hands out its vanilla item again (unsaved), so drop it; with Skip Cutscenes
                    // the vanilla sword also comes from the normal chest opening
                    _ = dyn.remove("GetEventName");
                }
            }
            // A progressive item: its line's stand-in item, as on the ground, which the item get turns into the next
            // tier (progressive_pickups.zig). Why not the game's conditional chest (owns Drop__CheckActor ->
            // Drop__DropActor_Substitute) as before 0.8.5: with the Fairy Ocarina bought from a shelf, the Mido's
            // House chest gave the Fairy Ocarina again (0.8.5 test report, seed XYYQ7WMQZV), and it could only
            // choose between two tiers. The stand-in is exact for every tier.
            if (fill.progressiveChainOf(plan, item)) |chain| {
                if (world_mod.chestOfSize(original_chest, wanted_size)) |sized| {
                    if (!std.mem.eql(u8, sized, original_chest)) try actor.put(a, "Gyaml", .{ .string = sized });
                }
                try dyn.put(a, "Drop__DropActor", .{ .string = chain.ground_pickup_item });
                _ = dyn.remove("Drop__CheckActor");
                _ = dyn.remove("Drop__DropActor_Substitute");
                return;
            }
            // the chest that checks what the player owns, of the wanted size, in this chest's place: the other chests
            // ignore Drop__CheckActor (world.conditionalChestActor, pickups.bigTierChest)
            const conditional_actor = if (refills and fill.refillContainer(name) != null)
                try checkingChestOf(cloner, original_chest, wanted_size, size_matches, progress)
            else
                null;
            const needs = if (conditional_actor != null) fill.refillContainer(name) else null;
            if (needs) |container| {
                if (world.actorExists(container)) {
                    try actor.put(a, "Gyaml", .{ .string = conditional_actor.? });
                    // the game's own conditional chest: owns CheckActor -> Substitute, else DropActor
                    const fallback = (try world.actorFor(a, fill.refill_fallback, .chest)) orelse return progress.fail(error.NotAsExpected, "no chest actor for {s}", .{fill.refill_fallback});
                    try dyn.put(a, "Drop__DropActor", .{ .string = fallback });
                    try dyn.put(a, "Drop__CheckActor", .{ .string = container });
                    try dyn.put(a, "Drop__DropActor_Substitute", .{ .string = try requireActor(a, world, item, .chest, progress) });
                    return;
                }
            }
            if (world_mod.chestOfSize(original_chest, wanted_size)) |sized| {
                if (!std.mem.eql(u8, sized, original_chest)) try actor.put(a, "Gyaml", .{ .string = sized });
            }
            try dyn.put(a, "Drop__DropActor", .{ .string = try chestShownActorOf(a, world, plan, cloner, name, progress) });
            _ = dyn.remove("Drop__CheckActor");
            _ = dyn.remove("Drop__DropActor_Substitute");
        },
        .shop => {
            // a new shelf actor that sells the item once, at its price (pickups.zig, OotrR)
            // a progressive item: the shelf's own stand-in item, whose purchase hands over the next tier and whose
            // IsGet flag hides the shelf once bought (progressive_pickups.zig)
            const event_actor = stand_in_needs.shelfItemAt(edit.loc) orelse try requireActor(a, world, item, .event, progress);
            const shelf_actor = try cloner.shopActor(event_actor, plan.shop_prices[edit.loc].?);
            // a big item (a Heart Container, a permanent upgrade) at half size on the shelf (pickups.shopShelfScale)
            const shelf_scale = try cloner.shopShelfScale(shelf_actor);
            try restOnOriginalModelBottom(a, cloner, actor, shelf_actor, shelf_scale, .{ .location = loc.name });
            if (shelf_scale != 1.0) {
                const scale = try byml.Array.create(a);
                for (0..3) |_| try scale.append(a, .{ .float = @floatCast(shelf_scale) });
                try actor.put(a, "Scale", .{ .array = scale });
            }
            // an item whose model faces sideways (Sheik's harp for a song) turned to face the front (shopShelfTurn)
            // (a song is only on a shelf with Songs Anywhere; the check names the setting it belongs to)
            const shelf_turn = if (plan.st.is(.shuffle_songs, "anywhere")) cloner.shopShelfTurn(shelf_actor) else 0.0;
            if (shelf_turn != 0.0) {
                const rotation = try byml.Array.create(a);
                const old_rotation = actor.getArray("Rotate");
                for (0..3) |axis| {
                    var angle: f64 = 0.0;
                    if (old_rotation) |old| if (axis < old.items.items.len) {
                        angle = old.items.items[axis].asFloat() orelse 0.0;
                    };
                    if (axis == 1) angle += shelf_turn;
                    try rotation.append(a, .{ .float = @floatCast(angle) });
                }
                try actor.put(a, "Rotate", .{ .array = rotation });
            }
            try actor.put(a, "Gyaml", .{ .string = shelf_actor });
            // sold once: the shelf is gone once the item is owned (its IsGet flag; Plan.soldOnce)
            const owned = std.fmt.allocPrint(keep, "IsGet.{s}", .{event_actor}) catch return error.OutOfMemory;
            const presence = try byml.Dict.create(a);
            const story = actor.getDict("Presence");
            const story_flag = if (story) |s| s.getString("FlagName") orelse "" else "";
            if (story_flag.len > 0) {
                // a shelf shown under a story condition of its own (the Kokiri Shop's two copies of each shelf, before /
                // after the Deku Tree): a new computed flag keeps that condition AND not owned
                const neg = if (story.?.get("IsNegation")) |v| v.isTruthy() else false;
                const flag = std.fmt.allocPrint(keep, "Rando_Shop_{s}_{s}{s}", .{ event_actor, if (neg) "Not_" else "", story_flag }) catch return error.OutOfMemory;
                // story_flag is a string of the stage tree, which is freed after this stage file
                const condition = keep.dupe(u8, story_flag) catch return error.OutOfMemory;
                shop_presences.append(keep, .{ .name = flag, .condition = condition, .negated = neg, .owned = owned }) catch return error.OutOfMemory;
                try presence.put(a, "FlagName", .{ .string = flag });
                try presence.put(a, "IsCheckLazy", .{ .bool = false });
                try presence.put(a, "IsNegation", .{ .bool = false });
            } else {
                try presence.put(a, "FlagName", .{ .string = owned });
                try presence.put(a, "IsCheckLazy", .{ .bool = false });
                try presence.put(a, "IsNegation", .{ .bool = true });
            }
            try actor.put(a, "Presence", .{ .dict = presence });
        },
        .pot => {
            // Potsanity, by item (0.8.7, the player's choice after a pot thrown into water, lava or off the map took
            // its item with it): an item there is one of stays in its pot, which comes back until the item is owned;
            // junk stays in its pot, which comes back on every visit as a plain pot does; any other item (a Piece of
            // Heart, a token, a key, a bottle) lies in the pot's place instead of the pot. Why not those in a pot:
            // what a pot drops keeps no save flag of its own, and owning a Piece of Heart, a token or a key doesn't say
            // which copy was picked up, so a pot that came back would hand those out again on every visit.
            const dyn = try actor.ensureDict(a, "Dynamic");
            const world_actor = if (fill.progressiveChainOf(plan, item)) |line| line.ground_pickup_item else try requireActor(a, world, item, .world, progress);
            // the pot's drop table goes: it would drop its hearts or rupees next to the item
            _ = dyn.remove("Drop__DropTable");
            const owned_flag = try potOwnedOnceFlag(a, plan, actor, item);
            if (owned_flag != null or plan.isJunk(item)) {
                // The pot drops the item as a world pickup, which falls to the ground like a rupee and is collected by
                // walking into it (pickups.potDropActor, which also rests its model on the floor; a token-based pickup
                // floated where the pot broke, test report FEAT086POTK). The pot stays the game's own and comes back
                // each time its area is entered again (its save key resets as an enemy's,
                // gamedata.changePotKeyResets), dropping its item again; one holding an item there is one of is gone
                // once the item is owned (its Presence), so it can't be had twice.
                try dyn.put(a, "Drop__DropActor", .{ .string = try cloner.potDropActor(world_actor) });
                if (owned_flag) |flag| {
                    const presence = try byml.Dict.create(a);
                    try presence.put(a, "FlagName", .{ .string = flag });
                    try presence.put(a, "IsCheckLazy", .{ .bool = false });
                    try presence.put(a, "IsNegation", .{ .bool = true });
                    try actor.put(a, "Presence", .{ .dict = presence });
                    pot_keys.until_owned += 1;
                }
                try markPotHoldingRandomItem(a, actor);
                pot_keys.coming_back.append(keep, edit.hash) catch return error.OutOfMemory;
            } else {
                // The item lies in the pot's place, as a freestanding item does: a walk-over pickup (pickups.worldActor)
                // resting on the floor where the pot's bottom was, saved under the pot's own save key, made permanent
                // (gamedata.changePotKeyResets), so it stays gone once taken. The Checklist tab follows that key as it
                // did the pot's.
                _ = dyn.remove("Drop__DropActor");
                const placed_actor = try cloner.worldActor(world_actor, true);
                try restOnOriginalModelBottom(a, cloner, actor, placed_actor, 1.0, null);
                try actor.put(a, "Gyaml", .{ .string = placed_actor });
                pot_keys.replaced_by_item.append(keep, edit.hash) catch return error.OutOfMemory;
            }
        },
        .fairy => {
            // Shuffle Fountain Fairies: the fairy becomes its item flying about as the fairy did (pickups.fairyActor:
            // a copy of the fairy that shows the item and gives it when touched), where the fairy was. The fountain's
            // logic module creates and deletes its fairies by placement (ActorLogicSimpleActor Logic_Create /
            // Logic_Delete), whatever actor the placement holds, so the item appears when the fairies would (the
            // Colossus oasis after the Song of Storms, a grotto on entering it). A progressive item is its line's own
            // pickup item, whose item get hands over the next tier (progressive_pickups.zig). Not tested in-game yet.
            const event_actor = if (fill.progressiveChainOf(plan, item)) |line| line.ground_pickup_item else try requireActor(a, world, item, .event, progress);
            try actor.put(a, "Gyaml", .{ .string = try cloner.fairyActor(event_actor) });
            // its save key, kept for good once set (or added: the grottos' fairies had none), so the item stays gone
            // once taken and the save shows it taken (gamedata.fountainFairyKeysKeptForGood)
            pot_keys.fountain_fairies.append(keep, edit.hash) catch return error.OutOfMemory;
        },
        .gs => {
            // a token-based pickup: floats like a token, is collected by touch, and sets the Skulltula's save flag when
            // collected (pickups.zig), consumables included
            const dyn = try actor.ensureDict(a, "Dynamic");
            // a progressive item: its line's own pickup item, whose item get hands over the next tier
            // (progressive_pickups.zig)
            const event_actor = if (fill.progressiveChainOf(plan, item)) |line| line.ground_pickup_item else try requireActor(a, world, item, .event, progress);
            try dyn.put(a, "Drop__DropActor", .{ .string = try cloner.tokenActor(event_actor) });
        },
        else => {
            // an unchanged vanilla pickup keeps its own actor (and its own A/walk-over behaviour); a progressive item
            // is its line's own pickup item, whose item get hands over the next tier (progressive_pickups.zig)
            const world_actor = if (fill.progressiveChainOf(plan, item)) |line| line.ground_pickup_item else try requireActor(a, world, item, .world, progress);
            const placed_actor = try cloner.worldActor(world_actor, item != loc.vanilla);
            try restOnOriginalModelBottom(a, cloner, actor, placed_actor, 1.0, null);
            try actor.put(a, "Gyaml", .{ .string = placed_actor });
        },
    }
}

/// Potsanity: the save keys (placement hashes) of the pots holding a random item.
const PotSaveKeys = struct {
    /// pots that come back on entering their area again (junk on every visit, an item there is one of until owned)
    coming_back: std.ArrayList(u64) = .empty,
    /// how many of those are gone once their item is owned (potOwnedOnceFlag)
    until_owned: usize = 0,
    /// pots replaced by their item, which stays gone for good once taken
    replaced_by_item: std.ArrayList(u64) = .empty,
    /// Shuffle Fountain Fairies (the same kind of save key edit): every fairy replaced by its item, whose save key
    /// is kept for good (or added, for the fairies that had none)
    fountain_fairies: std.ArrayList(u64) = .empty,
};

/// The actor that brings an area's pots back: when one of the pots its Links name is broken it is set off, and later
/// it clears the save keys of all of them, whatever their ResetTypeValue.
const pot_reset_actor_name = "SupplyItemResetSystemActor";

/// Potsanity: takes the items lying in a pot's place (`replaced_pot_hashes`) off their stage's pot resets
/// (pot_reset_actor_name), so no pot reset counts them as its pots. 0.8.9 report: the tokens and Pieces of Heart in the
/// Castle Town gate room came back long after they were taken and counted again. The main cause was the save key's
/// area reset group (gamedata.changePotKeyResets takes the key out of it); this keeps the pot resets from naming
/// spots that are no pots any more. Every pot reset of the game names only pots of its own stage file (checked over
/// all 160 stage files), so one file at a time is enough. How many links were taken off.
fn unlinkItemSpotsFromPotResets(actors: *byml.Array, replaced_pot_hashes: []const u64) usize {
    if (replaced_pot_hashes.len == 0) return 0;
    var unlinked: usize = 0;
    for (actors.items.items) |actor_value| {
        const reset_actor = actor_value.asDict() orelse continue;
        if (!std.mem.eql(u8, reset_actor.getString("Gyaml") orelse "", pot_reset_actor_name)) continue;
        const links = reset_actor.getArray("Links") orelse continue;
        var link_index: usize = 0;
        while (link_index < links.items.items.len) {
            const linked_pot: ?u64 = if (links.items.items[link_index].asDict()) |link|
                if (link.getInt("Dst")) |dst| @as(u64, @truncate(@as(u128, @bitCast(dst)))) else null
            else
                null;
            const is_item_spot = if (linked_pot) |hash| std.mem.indexOfScalar(u64, replaced_pot_hashes, hash) != null else false;
            if (is_item_spot) {
                _ = links.items.orderedRemove(link_index);
                unlinked += 1;
            } else link_index += 1;
        }
    }
    return unlinked;
}

/// Potsanity: the flag ("IsGet.<actor>") that hides a pot holding `item` once the item is owned (Plan.ownedOnceActor);
/// null for any other item. A pot shown under a story condition of its own (its placement's Presence; two in the game)
/// keeps that condition.
fn potOwnedOnceFlag(a: Allocator, plan: *fill.Plan, actor: *const byml.Dict, item: ItemId) PatchError!?[]const u8 {
    if (actor.get("Presence") != null) return null;
    const owned_once_actor = plan.ownedOnceActor(item) catch |err| switch (err) {
        // why: ownedOnceActor only reads the finished plan, which places nothing, so a failed placement can't come
        // from it; reported as unexpected should that ever change
        error.PlacementFailed => return error.NotAsExpected,
        else => |other| return other,
    };
    const owned_actor = owned_once_actor orelse return null;
    return std.fmt.allocPrint(a, "IsGet.{s}", .{owned_actor}) catch return error.OutOfMemory;
}

/// How much bigger a pot holding a random item is than its plain neighbours (Potsanity's tell). Why a size and not
/// the asked-for yellow tint: a pot placement has no colour parameter (its blackboard holds only its drop; the one
/// colour parameter in the stage files, OverwriteColorType, is the horses'), its model has none either (ModelInfo
/// names only the model; colour variants there are material animations inside the model file), and its texture
/// (Tex/Rock_Pot_A_*_Alb) is in a compressed format this program can't write. A placement's Scale is a parameter of
/// the placement alone, so only these pots change.
pub const pot_with_item_scale: f32 = 1.15;

/// Marks a pot holding a random item (pot_with_item_scale): its placement's Scale, in all three axes.
fn markPotHoldingRandomItem(a: Allocator, actor: *byml.Dict) PatchError!void {
    const scale = try byml.Array.create(a);
    for (0..3) |_| try scale.append(a, .{ .float = pot_with_item_scale });
    try actor.put(a, "Scale", .{ .array = scale });
}

/// Shuffle Dampe's Dig Spots: each dig spot check's item, as the tour's flow edit hands it over
/// (qol.dampePrizeAtShieldGrave); none when the setting is off.
/// The spots bring nothing up out of the hole: the dig is the game's "nothing found" dig, then the item is handed over.
/// Why: giving Dampe an actor in each spot's item's model to bring up (a copy of his Piece of Heart prize, listed among
/// the actors he holds) kept Dampe himself from appearing in the Graveyard at all, even with his AI left as
/// the game's (test reports 0.8.7: FIX087DAMPEHEART and DIAG087DAMPENOAI without him, FIX087DAMPEPOH with his held
/// actors unchanged and him there). The Piece of Heart spot's prize still rises in its item's model (its own actor,
/// dressed in place: writePatches).
fn dampeDigSpotGifts(a: Allocator, world: *World, plan: *fill.Plan, locs: []const world_mod.Location, placed: []const ?ItemId, progress: *Progress) PatchError![]const qol.DigSpotGift {
    var gifts: std.ArrayList(qol.DigSpotGift) = .empty;
    if (!plan.st.flag(.shuffle_dampe_dig_spots)) return gifts.items;
    for (locs, 0..) |l, i| {
        if (l.category != .dig) continue;
        const spot = world_mod.dampeDigSpotNamed(l.name) orelse return progress.fail(error.NotAsExpected, "{s} is not one of Dampe's dig spots", .{l.name});
        // every spot gives its item on the first dig, even its own Blue Rupee, so each one is a check the save marks
        const item = placed[i] orelse plan.fixed[i] orelse l.vanilla;
        const actor = try requireActor(a, world, item, .event, progress);
        // the game's own map, compass and keys credit the dungeon Link is in (fill.ownDungeonItemFitsLocation keeps
        // them off these spots, as off the tour's prize)
        if (std.mem.startsWith(u8, actor, "Item_Dungeon_")) {
            return progress.fail(error.NotAsExpected, "{s} can't give {s}: it only counts inside its dungeon", .{ l.name, actor });
        }
        gifts.append(a, .{ .soil = spot.soil, .dug_flag = spot.dug_flag, .actor = actor }) catch return error.OutOfMemory;
    }
    return gifts.items;
}

/// A shuffled shop shelf links to its board (Shop_Board_Bundle_*, the "x 10" sign under it: a Links entry of the
/// shelf, Name "Reference"). The shelf is hidden once its item is owned (its Presence, set in patchActor), but the
/// board is an actor of its own and stayed (test report, 0.7.5: the Echo Gem bought, its board left). Each such
/// board gets the shelf's Presence, so it goes with it.
/// A shelf without a link (the Kokiri Shop's before-the-Deku-Tree copies) has its board standing at the same spot as
/// an actor of its own, with the same story condition as the shelf had: the nearest such board within 0.75 m is
/// taken. `shop_presences` gives each computed shelf flag's story condition.
fn hideBoardsOfSoldShelves(a: Allocator, actors: *byml.Array, edits: []const StageEdit, world: *World, shop_presences: []const gamedata.ShopPresence) PatchError!void {
    for (actors.items.items) |shelf_value| {
        const shelf = shelf_value.asDict() orelse continue;
        const hash: u64 = @truncate(@as(u128, @bitCast(shelf.getInt("Hash") orelse 0)));
        var is_shuffled_shelf = false;
        for (edits) |edit| if (edit.hash == hash and world.locations.items[edit.loc].kind == .shop) {
            is_shuffled_shelf = true;
        };
        if (!is_shuffled_shelf) continue;
        const presence = shelf.getDict("Presence") orelse continue;
        var board_found = false;
        if (shelf.getArray("Links")) |links| for (links.items.items) |link_value| {
            const link = link_value.asDict() orelse continue;
            if (!std.mem.eql(u8, link.getString("Name") orelse "", "Reference")) continue;
            const target: u64 = @truncate(@as(u128, @bitCast(link.getInt("Dst") orelse continue)));
            for (actors.items.items) |board_value| {
                const board = board_value.asDict() orelse continue;
                const board_hash: u64 = @truncate(@as(u128, @bitCast(board.getInt("Hash") orelse 0)));
                if (board_hash != target) continue;
                if (!std.mem.startsWith(u8, board.getString("Gyaml") orelse "", "Shop_Board_")) continue;
                try board.put(a, "Presence", try (byml.Value{ .dict = presence }).clone(a));
                board_found = true;
            }
        };
        if (board_found) continue;

        // the story condition the shelf had before its sold-once flag (none: a shelf shown at all times)
        const shelf_flag = presence.getString("FlagName") orelse "";
        var story_condition: []const u8 = "";
        var story_negated = false;
        for (shop_presences) |p| if (std.mem.eql(u8, p.name, shelf_flag)) {
            story_condition = p.condition;
            story_negated = p.negated;
        };
        const shelf_pos = placementPosition(shelf) orelse continue;
        var nearest: ?*byml.Dict = null;
        var nearest_distance: f64 = 0.75;
        for (actors.items.items) |board_value| {
            const board = board_value.asDict() orelse continue;
            if (!std.mem.startsWith(u8, board.getString("Gyaml") orelse "", "Shop_Board_Bundle")) continue;
            const board_story = board.getDict("Presence");
            const board_flag = if (board_story) |bs| bs.getString("FlagName") orelse "" else "";
            const board_negated = if (board_story) |bs| (if (bs.get("IsNegation")) |v| v.isTruthy() else false) else false;
            if (!std.mem.eql(u8, board_flag, story_condition) or board_negated != story_negated) continue;
            const board_pos = placementPosition(board) orelse continue;
            const distance = @sqrt((board_pos[0] - shelf_pos[0]) * (board_pos[0] - shelf_pos[0]) +
                (board_pos[1] - shelf_pos[1]) * (board_pos[1] - shelf_pos[1]) +
                (board_pos[2] - shelf_pos[2]) * (board_pos[2] - shelf_pos[2]));
            if (distance < nearest_distance) {
                nearest_distance = distance;
                nearest = board;
            }
        }
        if (nearest) |board| try board.put(a, "Presence", try (byml.Value{ .dict = presence }).clone(a));
    }
}

fn placementPosition(actor: *const byml.Dict) ?[3]f64 {
    const translate = actor.getArray("Translate") orelse return null;
    if (translate.items.items.len != 3) return null;
    return .{
        translate.items.items[0].asFloat() orelse return null,
        translate.items.items[1].asFloat() orelse return null,
        translate.items.items[2].asFloat() orelse return null,
    };
}

/// Moves a placement up or down so `new_actor`'s model rests where the placed actor's model did: by the difference
/// of their model bottoms (pickups.PickupCloner.modelBottom), times the placement's height scale. A placement that
/// keeps its actor, or a model without a known box, is left as it is. Only the height changes, along the world's
/// up axis (Translate's second value; the scenes stand items upright, turned only about that axis).
/// `new_scale`: the scale the new item gets on top of the placement's own (shop shelves: shopShelfScale).
/// `on_shelf`: a shop shelf, which adds the shelf-only corrections (pickups.shelfMeasuredLift).
/// A placement on a shop shelf: its check's name (`location`), which says where the shelf top is
/// (pickups.shelfTopAboveOrigin).
const OnShelf = struct { location: []const u8 };

fn restOnOriginalModelBottom(a: Allocator, cloner: *pickups.PickupCloner, actor: *byml.Dict, new_actor: []const u8, new_scale: f64, shelf: ?OnShelf) PatchError!void {
    const on_shelf = shelf != null;
    const old_actor = actor.getString("Gyaml") orelse return;
    if (std.mem.eql(u8, old_actor, new_actor)) return;
    const old_bottom = (if (shelf) |s| pickups.PickupCloner.shelfTopAboveOrigin(s.location) else null) orelse
        (try cloner.modelBottom(old_actor)) orelse return;
    const new_bottom = (try cloner.modelBottom(new_actor)) orelse return;
    const height_scale: f64 = if (actor.get("Scale")) |scale| switch (scale) {
        .array => |values| if (values.items.items.len == 3) values.items.items[1].asFloat() orelse 1.0 else 1.0,
        else => scale.asFloat() orelse 1.0,
    } else 1.0;
    // why the floor: a pickup is collected at its origin. The worn-armour models (Lens of Truth 0.92 m, Gauntlets
    // 1.17 m above their origin) would need their origin a metre under the surface, where Link can't reach it
    // (HEIGHTTEST1: the Lens in the Kokiri Forest stream couldn't be picked up). Lowered at most 0.35 m, such an item
    // floats a little instead.
    const max_lowering: f64 = 0.35;
    // plus, after that floor, the corrections measured in test seeds (pickups.measuredExtraLift)
    const box_lift = (@as(f64, old_bottom) - @as(f64, new_bottom) * new_scale) * height_scale;
    const measured = cloner.measuredExtraLift(new_actor) + if (on_shelf) cloner.shelfMeasuredLift(new_actor) else 0.0;
    const lift: f64 = @max(-max_lowering, box_lift) + measured * height_scale * new_scale;
    // why: a few millimetres are rounding between two models made to rest the same way; leave those placements alone
    if (@abs(lift) < 0.005) return;
    const translate = actor.getArray("Translate") orelse return;
    if (translate.items.items.len != 3) return;
    const height = translate.items.items[1].asFloat() orelse return;
    translate.items.items[1] = .{ .float = @floatCast(height + lift) };
    cloner.heights_moved += 1;
    if (@abs(lift) > @abs(cloner.largest_height_move)) cloner.largest_height_move = lift;
    _ = a;
}

/// `data` compressed with `dictionary`: through the file cache when there is one (the bytes are the same).
fn compressFile(allocator: Allocator, world: *World, cache: ?*filecache.FileCache, data: []const u8, dictionary: ?[]const u8) zstd.ZstdError![]u8 {
    if (cache) |c| return c.compress(allocator, &world.zs, data, dictionary, null);
    return world.zs.compress(allocator, data, dictionary);
}

/// Writes every changed file (compressed again with its dictionary) and the grown size table.
///
/// The files are compressed first, on several threads (compressor.zig; `gpa` must be thread-safe), then written one
/// by one in path order on this thread, with the size table updated as before. Compressing is most of a seed's time
/// and each file is compressed on its own, so the mod comes out the same as on one thread.
fn writeFiles(gpa: Allocator, a: Allocator, world: *World, patches: *patchset.PatchSet, restbl: *restbl_mod.Restbl, rt_rel: []const u8, rt_dictionary: ?[]const u8, out_romfs: []const u8, cache: ?*filecache.FileCache, progress: *Progress) WriteError![][]const u8 {
    var written: std.ArrayList([]const u8) = .empty;
    const s = patches.allocator;
    const paths = try patches.sortedPaths(a);

    // one job per compressed file, in path order (job_of[i]: the job of paths[i], or null for a file written as it is:
    // uncompressed, or finished from the file cache)
    var jobs: std.ArrayList(compressor.Job) = .empty;
    const job_of = a.alloc(?usize, paths.len) catch return error.OutOfMemory;
    for (paths, 0..) |rel, i| {
        const p = patches.current.get(rel).?;
        job_of[i] = null;
        if (!p.compressed or p.finished != null) continue;
        job_of[i] = jobs.items.len;
        jobs.append(a, compressor.Job{ .data = p.data, .dictionary = p.dictionary }) catch return error.OutOfMemory;
    }
    // the compressed bytes are on `gpa`: each is freed once written, the rest here if writing stops early
    defer for (jobs.items) |j| if (j.out) |bytes| gpa.free(bytes);
    compressor.Compressor.run(gpa, &world.zs, cache, jobs.items) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return progress.fail(error.WriteFailed, "the mod's files could not be compressed ({s})", .{@errorName(err)}),
    };

    for (paths, 0..) |rel, i| {
        defer patches.endStep();
        const p = patches.current.get(rel).?;
        var bytes_out: []const u8 = if (p.finished) |f| f.compressed else p.data;
        if (job_of[i]) |k| {
            const job = &jobs.items[k];
            if (job.failure) |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return progress.fail(error.WriteFailed, "{s} could not be compressed", .{rel}),
            };
            bytes_out = job.out.?;
        }
        try writeOne(s, world, out_romfs, rel, bytes_out, progress);
        if (job_of[i]) |k| {
            // a file a patch asked to keep whole (patchset.storeWhenFinished): stored before its bytes are freed
            if (p.store_finished_as) |finished_key| if (cache) |c| c.storeFinished(gpa, finished_key, .{
                .compressed = bytes_out,
                .unpacked_len = p.data.len,
                .original_unpacked_len = patches.original_len.get(rel).?,
            });
            gpa.free(jobs.items[k].out.?);
            jobs.items[k].out = null;
        }
        const key = if (std.mem.endsWith(u8, rel, ".zs")) rel[0 .. rel.len - 3] else rel;
        if (restbl.get(key)) |old| {
            const before = patches.original_len.get(rel).?;
            const unpacked_len = p.unpackedLen();
            if (unpacked_len > before) restbl.set(key, old + @as(u32, @intCast(unpacked_len - before))) catch return error.OutOfMemory;
        }
        written.append(a, rel) catch return error.OutOfMemory;
    }
    defer patches.endStep();
    const table = restbl.serialize(s) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidData => return progress.fail(error.WriteFailed, "the size table could not be written", .{}),
    };
    const packed_table = compressFile(s, world, cache, table, rt_dictionary) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return progress.fail(error.WriteFailed, "the size table could not be compressed", .{}),
    };
    try writeOne(s, world, out_romfs, rt_rel, packed_table, progress);
    written.append(a, rt_rel) catch return error.OutOfMemory;
    return written.items;
}

fn writeOne(a: Allocator, world: *World, out_romfs: []const u8, rel: []const u8, data: []const u8, progress: *Progress) WriteError!void {
    var parts: std.ArrayList([]const u8) = .empty;
    parts.append(a, out_romfs) catch return error.OutOfMemory;
    var it = std.mem.splitScalar(u8, rel, '/');
    while (it.next()) |part| parts.append(a, part) catch return error.OutOfMemory;
    const path = fsmod.join(a, parts.items) catch return error.OutOfMemory;
    world.fs.makePath(fsmod.dirname(path)) catch |err| return progress.fail(error.WriteFailed, "couldn't create the folder for {s} ({s})", .{ path, @errorName(err) });
    world.fs.writeAll(path, data) catch |err| return progress.fail(error.WriteFailed, "couldn't write {s} ({s})", .{ path, @errorName(err) });
}

/// The actor a chest drops for item key `key`. An item not drawn held up out of a chest gets a display actor of its
/// own (pickups.chestDisplayActor): an Ocarina (only in a chest with Shuffle Ocarinas; the check names the setting it
/// belongs to), or a song with Songs Anywhere (the harp, turning: pickups.songChestActor).
fn chestShownActorOf(a: Allocator, world: *World, plan: *fill.Plan, cloner: *pickups.PickupCloner, item_key: []const u8, progress: *Progress) PatchError![]const u8 {
    // what the item is handed out as: a Weird Egg in a chest gave the egg itself, not the Cucco every other spot
    // hands out (World.handed_out_as says why the Cucco)
    const key = World.handedOutKey(item_key);
    const chest_actor = (try world.actorFor(a, key, .chest)) orelse
        return progress.fail(error.NotAsExpected, "no actor for item {s} in chest context", .{key});
    if (std.mem.startsWith(u8, chest_actor, "Pouch_") and plan.st.flag(.shuffle_ocarinas)) {
        return (try cloner.chestDisplayActor(chest_actor["Pouch_".len..])) orelse chest_actor;
    }
    if (std.mem.startsWith(u8, chest_actor, "Item_Melody_") and plan.st.is(.shuffle_songs, "anywhere")) {
        return (try cloner.songChestActor(chest_actor)) orelse chest_actor;
    }
    return chest_actor;
}

/// The actor each tier of a progressive hand-over is given as, lowest first. A hand-over call creates the actor in
/// Link's hands: an Ocarina there gets the display actor chests use (issue #5: the worn Item_Ocarina_* actor crashed
/// the game when held up); a silent pouch add keeps the Item_ actor.
fn progressiveTierActors(a: Allocator, world: *World, cloner: *pickups.PickupCloner, hand_over: ProgressiveHandOver, progress: *Progress) PatchError![]const []const u8 {
    const tiers = hand_over.chain.tiers;
    const actors = a.alloc([]const u8, tiers.len) catch return error.OutOfMemory;
    for (tiers, 0..) |tier, t| {
        const event_actor = (try world.actorFor(a, tier.key, .event)) orelse
            return progress.fail(error.NotAsExpected, "no actor for {s} (a tier of {s})", .{ tier.key, hand_over.chain.display_name });
        actors[t] = event_actor;
        if (hand_over.held_up) {
            if (World.wornEquipmentBase(tier.key)) |worn_base| actors[t] = (try cloner.chestDisplayActor(worn_base)) orelse event_actor;
        }
    }
    return actors;
}
