//! The base Deku Seed bag and quiver come with the Slingshot and the Bow (every seed). New here (not in OotrR or
//! Clawshot).
//!
//! The base bag and quiver are items of their own (Item_BulletBag_Small, Item_Quiver_Small: the ammo's SmallBagActor,
//! which sets how much Link can carry), and nothing in the game hands them out with the Slingshot or the Bow (the
//! Slingshot's chest event is only a Navi hint): a Slingshot found anywhere came without seeds (test report, 0.7.4).
//! From 0.7.4 to 0.8.5 every new save started with both, which showed a seed bag and a quiver in the pause menu before
//! Link had anything to use them with. Since 0.8.6 they come with their weapon instead, through the hook
//! keyitems.zig and progressive_pickups.zig already use: every item get ends in ActionGuide:ActionGuide (Dm_SY_Get,
//! Dm_SY_GetInEvent, the chests), every purchase in ActionGuide:ActionGuideForShop. Both entries now first check,
//! for each weapon:
//!
//!       IsGet.<weapon>?                      (GameDataActor.EventQueryIsGameDataBool, case 0: true)
//!         yes -> own the base, bigger or biggest bag? (pouch queries) -> any: on to the next check
//!                                                                    -> none: add the base bag, then 30 of its ammo
//!                                                                       (the base bag's capacity: the weapon's own
//!                                                                       get found no room for its ammo)
//!         no  -> on to the next check
//!
//! A bigger bag found before its weapon does the base bag's job, so the base one is never added over it. A weapon in
//! the start items gets its base bag at the start instead (patches.zig), as nothing is "got" there.

const std = @import("std");
const evfl = @import("../formats/evfl.zig");
const flows = @import("flows.zig");
const patchset = @import("patchset.zig");
const Progress = @import("../core/Progress.zig");
const Allocator = std.mem.Allocator;
const PatchError = patchset.PatchError;
const Container = evfl.Container;

/// One weapon and the bags that let it carry ammo, the base one first.
pub const WeaponBags = struct {
    /// the weapon's item actor (its IsGet.<weapon> flag is saved by the game)
    weapon: []const u8,
    /// a short name for the added events
    stem: []const u8,
    /// base, bigger, biggest
    bags: [3][]const u8,
    /// the ammo the base bag holds, and how much of it (the base bag's capacity)
    ammo: []const u8,
    ammo_count: i32,
};

pub const weapon_bags = [_]WeaponBags{
    .{ .weapon = "Weapon_Range_SlingShot", .stem = "SlingShot", .bags = .{ "Item_BulletBag_Small", "Item_BulletBag_Medium", "Item_BulletBag_Large" }, .ammo = "Item_DekuSeed", .ammo_count = 30 },
    .{ .weapon = "Weapon_Range_Bow", .stem = "Bow", .bags = .{ "Item_Quiver_Small", "Item_Quiver_Medium", "Item_Quiver_Large" }, .ammo = "Item_Arrow_Normal", .ammo_count = 30 },
};

/// The base bag of `weapon_actor` when it is the Slingshot or the Bow, else null.
pub fn baseBagOf(weapon_actor: []const u8) ?[]const u8 {
    for (weapon_bags) |w| if (std.mem.eql(u8, w.weapon, weapon_actor)) return w.bags[0];
    return null;
}

pub const action_guide_flow = "Event/EventFlow/ActionGuide.bfevfl.zs";
/// every item get's end, and every purchase's
const hooked_entries = [_]struct { name: []const u8, suffix: []const u8 }{
    .{ .name = "ActionGuide", .suffix = "" },
    .{ .name = "ActionGuideForShop", .suffix = "_Shop" },
};
/// the prefix of every event added here
const added_prefix = "RandoBaseBag";
const pouch_actor_name = "PouchSystemActor";
/// the pouch query's cases (dump: MiniGame_BombchuBowling Event76)
const case_owned: u32 = 0;
const case_not_owned: u32 = 1;
/// a GameData Bool switch takes case 0 when the flag is true (the game's own flows)
const case_true: u32 = 0;
const case_false: u32 = 1;

const HookCalls = struct {
    is_bool: [2]u16,
    owns: [2]u16,
    add_or_remove: [2]u16,
};

fn fmt(allocator: Allocator, comptime format: []const u8, args: anytype) PatchError![]const u8 {
    return std.fmt.allocPrint(allocator, format, args) catch error.OutOfMemory;
}

/// ActionGuide with the base bag checks in front of both hooked entries (the module comment shows them).
pub fn addHook(allocator: Allocator, data: []const u8, progress: *Progress) PatchError![]u8 {
    var doc = try flows.readFlow(allocator, data, "ActionGuide", progress);
    const fc = try flows.expectFlowchart(&doc, "ActionGuide", progress);
    for (fc.events.items) |e| {
        if (std.mem.startsWith(u8, e.name, added_prefix)) return progress.fail(error.NotAsExpected, "ActionGuide already has the base bag checks", .{});
    }
    // GameDataActor and PouchSystemActor are already in the flow with their parameters; only missing actions and
    // queries are added (progressive_pickups.addHook)
    const calls = HookCalls{
        .is_bool = try flows.requireQuery(fc, allocator, "GameDataActor", "EventQueryIsGameDataBool", progress),
        .owns = try flows.requireQuery(fc, allocator, pouch_actor_name, "EventQueryIsExistInPouch", progress),
        .add_or_remove = try flows.requireAction(fc, allocator, pouch_actor_name, "EventTriggerAddOrRemovePouchContent", progress),
    };
    for (hooked_entries) |hooked| {
        const entry = fc.entryPoint(hooked.name) orelse return progress.fail(error.NotAsExpected, "ActionGuide has no {s} entry", .{hooked.name});
        if (entry.main_event == evfl.NONE) return progress.fail(error.NotAsExpected, "ActionGuide's {s} entry is empty", .{hooked.name});
        var following = entry.main_event;
        var k: usize = weapon_bags.len;
        while (k > 0) {
            k -= 1;
            following = try addWeaponCheck(allocator, fc, calls, weapon_bags[k], hooked.suffix, following);
        }
        // `entry` still points into the entry list: only events were added
        entry.main_event = following;
    }
    return flows.writeBack(allocator, &doc, "ActionGuide (base bags)", progress);
}

/// One weapon's check in one entry (event names end in `suffix`), leading to `following` either way; returns its
/// first event.
fn addWeaponCheck(allocator: Allocator, fc: *evfl.Flowchart, calls: HookCalls, w: WeaponBags, suffix: []const u8, following: u16) PatchError!u16 {
    const add_ammo = try fc.addEvent(allocator, evfl.makeAction(try fmt(allocator, "{s}Ammo_{s}{s}", .{ added_prefix, w.stem, suffix }), calls.add_or_remove, following, try addParams(allocator, w.ammo, w.ammo_count)));
    const add_bag = try fc.addEvent(allocator, evfl.makeAction(try fmt(allocator, "{s}Give_{s}{s}", .{ added_prefix, w.stem, suffix }), calls.add_or_remove, add_ammo, try addParams(allocator, w.bags[0], 1)));
    // own any of the bags -> nothing to do; checked base bag first, the last "not owned" adds the base bag
    var bag_check: u16 = add_bag;
    var b: usize = w.bags.len;
    while (b > 0) {
        b -= 1;
        bag_check = try pouchSwitch(allocator, fc, calls.owns, try fmt(allocator, "{s}Owns_{s}{d}{s}", .{ added_prefix, w.stem, b + 1, suffix }), w.bags[b], following, bag_check);
    }
    const got_flag = try fmt(allocator, "IsGet.{s}", .{w.weapon});
    return boolSwitch(allocator, fc, calls.is_bool, try fmt(allocator, "{s}Got_{s}{s}", .{ added_prefix, w.stem, suffix }), got_flag, bag_check, following);
}

/// The parameters of the game's own silent add (Dm_Kokiri_0155 Event68), for `count` of `actor`.
fn addParams(allocator: Allocator, actor: []const u8, count: i32) PatchError!*Container {
    return Container.from(allocator, &.{
        .{ .name = "Num", .value = .{ .int = count } },
        .{ .name = "IsSetMessageTargetActorName", .value = .{ .bool = true } },
        .{ .name = "Actor", .value = .{ .string = actor } },
    });
}

/// A switch on the pouch query: owns `pouch_actor` -> `when_owned`, else `when_not`.
fn pouchSwitch(allocator: Allocator, fc: *evfl.Flowchart, query: [2]u16, name: []const u8, pouch_actor: []const u8, when_owned: u16, when_not: u16) PatchError!u16 {
    var cases: std.ArrayList(evfl.Case) = .empty;
    cases.append(allocator, .{ .value = case_owned, .event = when_owned }) catch return error.OutOfMemory;
    cases.append(allocator, .{ .value = case_not_owned, .event = when_not }) catch return error.OutOfMemory;
    return fc.addEvent(allocator, .{ .name = name, .kind = .{ .switch_ = .{
        .actor = query[0],
        .query = query[1],
        .cases = cases,
        .params = try Container.from(allocator, &.{
            .{ .name = "Actor", .value = .{ .string = pouch_actor } },
            .{ .name = "Num", .value = .{ .int = 1 } },
        }),
    } } });
}

/// A switch on saved Bool `flag`: `when_true` (case 0) or `when_false` (case 1).
fn boolSwitch(allocator: Allocator, fc: *evfl.Flowchart, query: [2]u16, name: []const u8, flag: []const u8, when_true: u16, when_false: u16) PatchError!u16 {
    var cases: std.ArrayList(evfl.Case) = .empty;
    cases.append(allocator, .{ .value = case_true, .event = when_true }) catch return error.OutOfMemory;
    cases.append(allocator, .{ .value = case_false, .event = when_false }) catch return error.OutOfMemory;
    return fc.addEvent(allocator, .{ .name = name, .kind = .{ .switch_ = .{
        .actor = query[0],
        .query = query[1],
        .cases = cases,
        .params = try Container.from(allocator, &.{
            .{ .name = "GameDataName", .value = .{ .string = flag } },
            .{ .name = "Index", .value = .{ .int = -1 } },
        }),
    } } });
}

/// A test flow: ActionGuide's two hooked entries (a wait each) and the actors the hook uses.
fn testActionGuide(a: Allocator) ![]u8 {
    var fc = evfl.Flowchart{ .name = "ActionGuide" };
    for ([_][]const u8{ "GameSystemActor", "GameDataActor", pouch_actor_name }) |name| {
        var actor = evfl.Actor{ .name = name, .params = try Container.create(a) };
        if (std.mem.eql(u8, name, "GameSystemActor")) try actor.actions.append(a, "EventWait");
        try fc.actors.append(a, actor);
    }
    for (hooked_entries, 0..) |hooked, i| {
        _ = try fc.addEvent(a, evfl.makeAction(try std.fmt.allocPrint(a, "Event{d}", .{i}), .{ 0, 0 }, evfl.NONE, try Container.from(a, &.{.{ .name = "Frames", .value = .{ .int = 1 } }})));
        try fc.entry_points.append(a, .{ .name = hooked.name, .main_event = @intCast(i) });
    }
    const doc = evfl.Document{ .name = "ActionGuide", .flowchart = &fc };
    return evfl.write(a, &doc);
}

test "the Slingshot and the Bow bring their base bag and ammo when no bag is owned" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var progress = Progress.silent();
    const out = try addHook(a, try testActionGuide(a), &progress);
    const result = (try evfl.read(a, out)).flowchart.?;
    const events = result.events.items;

    for (result.entry_points.items, 0..) |entry, entry_index| {
        // got the Slingshot? yes -> the bag checks, no -> the Bow's check
        const got_slingshot = &events[entry.main_event];
        try std.testing.expect(std.mem.startsWith(u8, got_slingshot.name, "RandoBaseBagGot_SlingShot"));
        const slingshot_cases = got_slingshot.kind.switch_.cases.items;
        const got_bow = &events[slingshot_cases[1].event];
        try std.testing.expect(std.mem.startsWith(u8, got_bow.name, "RandoBaseBagGot_Bow"));
        // the Bow's "no" goes on to the entry's own first event
        const original_first = got_bow.kind.switch_.cases.items[1].event;
        try std.testing.expectEqualStrings(try std.fmt.allocPrint(a, "Event{d}", .{entry_index}), events[original_first].name);

        // owns the base, then the bigger, then the biggest bag: owned -> on, else the next check; none -> give
        var check = slingshot_cases[0].event;
        for ([_][]const u8{ "Item_BulletBag_Small", "Item_BulletBag_Medium", "Item_BulletBag_Large" }) |bag| {
            const e = &events[check];
            try std.testing.expectEqualStrings(bag, e.kind.switch_.params.?.getString("Actor").?);
            try std.testing.expectEqual(got_bow, &events[e.kind.switch_.cases.items[0].event]);
            check = e.kind.switch_.cases.items[1].event;
        }
        const give_bag = &events[check];
        try std.testing.expectEqualStrings("Item_BulletBag_Small", give_bag.kind.action.params.?.getString("Actor").?);
        const give_ammo = &events[give_bag.kind.action.next];
        try std.testing.expectEqualStrings("Item_DekuSeed", give_ammo.kind.action.params.?.getString("Actor").?);
        try std.testing.expectEqual(@as(i32, 30), give_ammo.kind.action.params.?.get("Num").?.int);
        try std.testing.expectEqual(got_bow, &events[give_ammo.kind.action.next]);
    }
    try std.testing.expectEqualStrings("Item_Quiver_Small", baseBagOf("Weapon_Range_Bow").?);
    try std.testing.expect(baseBagOf("Weapon_Sword_Kokiri") == null);
}
