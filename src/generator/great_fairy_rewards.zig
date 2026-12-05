//! Great Fairy rewards: each fountain remembers its own reward, not the item it gives in the base game.
//!
//! 0.8.7 report: at the Death Mountain Crater fountain the player was short of rupees, came back with enough, played
//! Zelda's Lullaby, and the Great Fairy went straight to "you want to rest" (the healing scene): the shuffled item
//! (the Iron Boots) could no longer be had.
//!
//! Each fountain's talk (its flow's EntryPoint0, decoded from the .bfevfl.zs) goes:
//!   HavePlayedEvent.<flow>?  no  -> first visit: the offering (pay -> the reward scene, too few rupees -> DontPay2)
//!                            yes -> IsGet.<vanilla reward>?  yes -> RecoverSequence (heal and rest)
//!                                                            no  -> VisitedNoAbility: the offering again
//! HavePlayedEvent.<flow> is set by the first talk, paid or not. The base game can use the reward's owned flag as
//! "already rewarded" because only that fountain gives it; in a seed the vanilla reward (the Double Magic here) can
//! come from anywhere, and owning it closes the fountain after the first unpaid visit (or, at the Death Mountain
//! summit fountain, whose first visit is the first fairy ever met, before any visit at all: Din's Fire found
//! elsewhere).
//!
//! So every seed: each fountain gets a saved flag of its own (`reward_given_flag`, added to the save data by
//! gamedata.zig), set as the fountain's reward scene starts (the entry named like the flow, which both the paid
//! offering and an event transition start), and its "already rewarded" check reads that flag instead. Nothing else
//! reads the new flags, so the base game's own lines about the other fountains (their IsGet checks) stay as they are.
//! Placements don't change.
//!
//! The fountains also open without Din's Fire (`openEveryFountainWithoutDinsFire`): the Triforce mark's flow
//! (TriForcePoint) lets the Great Fairy appear at every fountain but the Death Mountain summit's only once Link owns
//! Din's Fire (in the base game, the summit fairy's gift: Navi says to visit her first). In a seed Din's Fire can be
//! anywhere, even behind another fountain, and the logic doesn't ask for it (0.8.8 report).

const std = @import("std");
const evfl = @import("../formats/evfl.zig");
const flows = @import("flows.zig");
const patchset = @import("patchset.zig");
const Progress = @import("../core/Progress.zig");
const Allocator = std.mem.Allocator;
const Container = evfl.Container;
const PatchError = patchset.PatchError;

pub const GreatFairyFountain = struct {
    /// the flowchart of the fountain's talk and reward scene (Event/EventFlow/<flow_name>.bfevfl.zs)
    flow_name: []const u8,
    /// the item the fountain gives in the base game, whose owned flag (IsGet.<vanilla_reward>) the talk checks
    vanilla_reward: []const u8,
    /// the saved Bool set as the fountain's reward scene starts (also the Checklist tab's done flag)
    reward_given_flag: []const u8,
};

pub const fountains = [_]GreatFairyFountain{
    .{ .flow_name = "Dm_FairyFountain_Power", .vanilla_reward = "Item_FairyBless_MP", .reward_given_flag = "Rando_GreatFairyRewardGiven_Power" },
    .{ .flow_name = "Dm_FairyFountain_Wisdom", .vanilla_reward = "Item_FairyBless_MPDouble", .reward_given_flag = "Rando_GreatFairyRewardGiven_Wisdom" },
    .{ .flow_name = "Dm_FairyFountain_Courage", .vanilla_reward = "Item_FairyBless_DefenseDouble", .reward_given_flag = "Rando_GreatFairyRewardGiven_Courage" },
    .{ .flow_name = "Dm_FairyFountain_Din", .vanilla_reward = "Item_DinFire", .reward_given_flag = "Rando_GreatFairyRewardGiven_Din" },
    .{ .flow_name = "Dm_FairyFountain_Frore", .vanilla_reward = "Item_FaroreWind", .reward_given_flag = "Rando_GreatFairyRewardGiven_Frore" },
    .{ .flow_name = "Dm_FairyFountain_Nayru", .vanilla_reward = "Item_NayruLove", .reward_given_flag = "Rando_GreatFairyRewardGiven_Nayru" },
};

/// The romfs path of `fountain`'s flow; caller owns the returned memory.
pub fn flowPath(allocator: Allocator, fountain: GreatFairyFountain) error{OutOfMemory}![]const u8 {
    return std.fmt.allocPrint(allocator, "Event/EventFlow/{s}.bfevfl.zs", .{fountain.flow_name});
}

/// the healing scene the talk plays once the fountain counts as already rewarded (in Dm_FairyFountain_Din, which
/// the other fountains call)
const recover_entry_point = "RecoverSequence";
/// A bool check (EventQueryIsGameDataBool) answers case 0 for true.
const case_true: u32 = 0;

/// `data` (the fountain's flow) with its "already rewarded" check reading `fountain.reward_given_flag`, set as its
/// reward scene starts. error.NotAsExpected when the flow is not shaped as described at the top of this file.
pub fn rememberRewardPerFountain(allocator: Allocator, data: []const u8, fountain: GreatFairyFountain, progress: *Progress) PatchError![]u8 {
    var doc = try flows.readFlow(allocator, data, fountain.flow_name, progress);
    const fc = doc.flowchart orelse return progress.fail(error.NotAsExpected, "{s} has no flowchart", .{fountain.flow_name});

    // the one check of the vanilla reward's owned flag that leads to the healing scene when true
    var owned_flag_buffer: [96]u8 = undefined;
    const vanilla_owned_flag = std.fmt.bufPrint(&owned_flag_buffer, "IsGet.{s}", .{fountain.vanilla_reward}) catch
        return progress.fail(error.NotAsExpected, "{s}: reward name too long", .{fountain.flow_name});
    var rewarded_check: ?u16 = null;
    var rewarded_checks_found: usize = 0;
    for (fc.events.items, 0..) |*e, i| {
        if (!fc.isQuery(e, "GameDataActor", "EventQueryIsGameDataBool")) continue;
        const params = e.kind.switch_.params orelse continue;
        if (!params.isString("GameDataName", vanilla_owned_flag)) continue;
        if (!leadsToRecoverWhenTrue(fc, e.kind.switch_.cases.items)) continue;
        rewarded_check = @intCast(i);
        rewarded_checks_found += 1;
    }
    if (rewarded_checks_found != 1) return progress.fail(error.NotAsExpected, "{s}: expected 1 check of {s} before the healing scene, found {d}", .{ fountain.flow_name, vanilla_owned_flag, rewarded_checks_found });
    try fc.events.items[rewarded_check.?].kind.switch_.params.?.put(allocator, "GameDataName", .{ .string = fountain.reward_given_flag });

    // the reward scene's entry starts by setting the fountain's flag
    const set_bool = try flows.requireAction(fc, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress);
    const reward_scene = fc.entryPoint(fountain.flow_name) orelse return progress.fail(error.NotAsExpected, "{s} has no reward scene entry", .{fountain.flow_name});
    const scene_start = reward_scene.main_event;
    if (scene_start == evfl.NONE) return progress.fail(error.NotAsExpected, "{s}: the reward scene entry is empty", .{fountain.flow_name});
    const mark_rewarded = try fc.addEvent(allocator, evfl.makeAction(
        fountain.reward_given_flag, // the event is named after the flag it sets (it already starts with "Rando_")
        set_bool,
        scene_start,
        try Container.from(allocator, &.{
            .{ .name = "GameDataName", .value = .{ .string = fountain.reward_given_flag } },
            .{ .name = "Value", .value = .{ .bool = true } },
            .{ .name = "Index", .value = .{ .int = -1 } },
        }),
    ));
    // addEvent grows only the events list; the entry points (and `reward_scene`) stay where they are
    reward_scene.main_event = mark_rewarded;
    return flows.writeBack(allocator, &doc, fountain.flow_name, progress);
}

/// Does the true case of a bool check go to the healing scene?
fn leadsToRecoverWhenTrue(fc: *const evfl.Flowchart, cases: []const evfl.Case) bool {
    for (cases) |c| {
        if (c.value != case_true or c.event >= fc.events.items.len) continue;
        const target = fc.events.items[c.event];
        if (target.kind == .sub_flow and std.mem.eql(u8, target.kind.sub_flow.entry_point, recover_entry_point)) return true;
    }
    return false;
}

/// The Triforce mark's flow, played when Zelda's Lullaby is played on a fountain's mark.
pub const triforce_mark_flow_name = "TriForcePoint";
pub const triforce_mark_flow_path = "Event/EventFlow/TriForcePoint.bfevfl.zs";
/// the owned flag the mark checks before any fountain but the summit's
const dins_fire_owned_flag = "IsGet.Item_DinFire";

/// `data` (the TriForcePoint flow) with every fountain's Great Fairy appearing whether or not Link owns Din's Fire.
/// The mark's branch on the fountain (EventQueryFairyFountainSelectSpecialAbility) leads each fountain but the
/// summit's to a check of IsGet.Item_DinFire (true: the fairy appears; false: Navi talks and nothing happens). Each
/// branch to that check now goes where the check's true case goes. The other checks of Din's Fire (the "all six
/// fairies met" challenge) stay. error.NotAsExpected when the flow is not shaped so.
pub fn openEveryFountainWithoutDinsFire(allocator: Allocator, data: []const u8, progress: *Progress) PatchError![]u8 {
    var doc = try flows.readFlow(allocator, data, triforce_mark_flow_name, progress);
    const fc = doc.flowchart orelse return progress.fail(error.NotAsExpected, "{s} has no flowchart", .{triforce_mark_flow_name});
    const events = fc.events.items;

    var fountain_branches_found: usize = 0;
    var branches_opened: usize = 0;
    for (events) |*e| {
        if (!fc.isQuery(e, "GameSystemActor", "EventQueryFairyFountainSelectSpecialAbility")) continue;
        fountain_branches_found += 1;
        for (e.kind.switch_.cases.items) |*fountain_case| {
            const appears_with_dins_fire = dinsFireCheckTrueTarget(fc, fountain_case.event) orelse continue;
            fountain_case.event = appears_with_dins_fire;
            branches_opened += 1;
        }
    }
    if (fountain_branches_found != 1 or branches_opened == 0) return progress.fail(error.NotAsExpected, "{s}: expected 1 branch on the fountain leading to a Din's Fire check, found {d} branches and {d} checks", .{ triforce_mark_flow_name, fountain_branches_found, branches_opened });
    return flows.writeBack(allocator, &doc, triforce_mark_flow_name, progress);
}

/// When event `index` is a bool check of IsGet.Item_DinFire, the event its true case goes to.
fn dinsFireCheckTrueTarget(fc: *const evfl.Flowchart, index: u16) ?u16 {
    if (index >= fc.events.items.len) return null;
    const check = &fc.events.items[index];
    if (!fc.isQuery(check, "GameDataActor", "EventQueryIsGameDataBool")) return null;
    const params = check.kind.switch_.params orelse return null;
    if (!params.isString("GameDataName", dins_fire_owned_flag)) return null;
    for (check.kind.switch_.cases.items) |c| {
        if (c.value == case_true and c.event < fc.events.items.len) return c.event;
    }
    return null;
}

// ------------------------------------------------------------------------------------------------------------- tests

/// A test flow shaped like TriForcePoint: the branch on the fountain (case 2, the summit, straight to the fairy; the
/// others through the Din's Fire check, false -> Navi) and the challenge's own Din's Fire check, which must stay.
fn testTriforceMarkFlow(a: Allocator) ![]u8 {
    var fc = evfl.Flowchart{ .name = triforce_mark_flow_name };
    var game_data = evfl.Actor{ .name = "GameDataActor", .params = try Container.create(a) };
    try game_data.queries.append(a, "EventQueryIsGameDataBool");
    try fc.actors.append(a, game_data);
    var system = evfl.Actor{ .name = "GameSystemActor", .params = try Container.create(a) };
    try system.queries.append(a, "EventQueryFairyFountainSelectSpecialAbility");
    try system.actions.append(a, "EventWait");
    try fc.actors.append(a, system);

    const wait_params = try Container.from(a, &.{.{ .name = "Frames", .value = .{ .int = 1 } }});
    const fairy_appears = try fc.addEvent(a, evfl.makeAction("Event26", .{ 1, 0 }, evfl.NONE, wait_params));
    const navi_talks = try fc.addEvent(a, evfl.makeAction("Event150", .{ 1, 0 }, evfl.NONE, wait_params));
    var check_cases: std.ArrayList(evfl.Case) = .empty;
    try check_cases.append(a, .{ .value = 0, .event = fairy_appears });
    try check_cases.append(a, .{ .value = 1, .event = navi_talks });
    const dins_fire_check = try fc.addEvent(a, .{ .name = "Event8", .kind = .{ .switch_ = .{
        .actor = 0,
        .query = 0,
        .cases = check_cases,
        .params = try Container.from(a, &.{.{ .name = "GameDataName", .value = .{ .string = dins_fire_owned_flag } }}),
    } } });
    var fountain_cases: std.ArrayList(evfl.Case) = .empty;
    for (0..7) |ability| {
        try fountain_cases.append(a, .{ .value = @intCast(ability), .event = if (ability == 2) fairy_appears else dins_fire_check });
    }
    const fountain_branch = try fc.addEvent(a, .{ .name = "Event132", .kind = .{ .switch_ = .{
        .actor = 1,
        .query = 0,
        .cases = fountain_cases,
        .params = null,
    } } });
    try fc.entry_points.append(a, .{ .name = "Sub_PlayOcarinaSequence_FairyFountain", .main_event = fountain_branch });
    // the "all six fairies met" challenge checks Din's Fire too, and leads elsewhere
    const challenge_done = try fc.addEvent(a, evfl.makeAction("Event135", .{ 1, 0 }, evfl.NONE, wait_params));
    var challenge_cases: std.ArrayList(evfl.Case) = .empty;
    try challenge_cases.append(a, .{ .value = 0, .event = challenge_done });
    const challenge_check = try fc.addEvent(a, .{ .name = "Event137", .kind = .{ .switch_ = .{
        .actor = 0,
        .query = 0,
        .cases = challenge_cases,
        .params = try Container.from(a, &.{.{ .name = "GameDataName", .value = .{ .string = dins_fire_owned_flag } }}),
    } } });
    try fc.entry_points.append(a, .{ .name = "Check_Complete", .main_event = challenge_check });
    const doc = evfl.Document{ .name = triforce_mark_flow_name, .flowchart = &fc };
    return evfl.write(a, &doc);
}

test "every Great Fairy appears without Din's Fire, and the challenge's own Din's Fire check stays" {
    // why: 0.8.8 report; Din's Fire can be anywhere in a seed, even behind another fountain
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var progress = Progress.silent();
    const out = try openEveryFountainWithoutDinsFire(a, try testTriforceMarkFlow(a), &progress);
    const doc = try evfl.read(a, out);
    const fc = doc.flowchart.?;
    const events = fc.events.items;

    const fountain_branch = &events[fc.entryPoint("Sub_PlayOcarinaSequence_FairyFountain").?.main_event];
    try std.testing.expectEqual(@as(usize, 7), fountain_branch.kind.switch_.cases.items.len);
    for (fountain_branch.kind.switch_.cases.items) |c| try std.testing.expectEqualStrings("Event26", events[c.event].name);
    const challenge_check = &events[fc.entryPoint("Check_Complete").?.main_event];
    try std.testing.expectEqualStrings(dins_fire_owned_flag, challenge_check.kind.switch_.params.?.getString("GameDataName").?);
    try std.testing.expectEqualStrings("Event135", events[challenge_check.kind.switch_.cases.items[0].event].name);

    // a flow without the branch is refused
    try std.testing.expectError(error.NotAsExpected, openEveryFountainWithoutDinsFire(a, try testFountainFlow(a, fountains[1]), &progress));
}

/// A test flow shaped like Dm_FairyFountain_Wisdom: the owned check (true -> healing, false -> offering), a line
/// check of another fountain's reward that must stay, and the reward scene entry.
fn testFountainFlow(a: Allocator, fountain: GreatFairyFountain) ![]u8 {
    var fc = evfl.Flowchart{ .name = fountain.flow_name };
    var game_data = evfl.Actor{ .name = "GameDataActor", .params = try Container.create(a) };
    try game_data.queries.append(a, "EventQueryIsGameDataBool");
    try game_data.actions.append(a, "EventTriggerSetGameDataBool");
    try fc.actors.append(a, game_data);
    var system = evfl.Actor{ .name = "GameSystemActor", .params = try Container.create(a) };
    try system.actions.append(a, "EventWait");
    try fc.actors.append(a, system);

    const wait_params = try Container.from(a, &.{.{ .name = "Frames", .value = .{ .int = 1 } }});
    const recover = try fc.addEvent(a, evfl.makeSubFlow("Event14", "Dm_FairyFountain_Din", recover_entry_point, evfl.NONE, null));
    const offering = try fc.addEvent(a, evfl.makeSubFlow("Event13", "Dm_FairyFountain_Din", "VisitedNoAbility", evfl.NONE, null));
    var cases: std.ArrayList(evfl.Case) = .empty;
    try cases.append(a, .{ .value = 0, .event = recover });
    try cases.append(a, .{ .value = 1, .event = offering });
    const owned_check = try fc.addEvent(a, .{ .name = "Event10", .kind = .{ .switch_ = .{
        .actor = 0,
        .query = 0,
        .cases = cases,
        .params = try Container.from(a, &.{
            .{ .name = "Index", .value = .{ .int = -1 } },
            .{ .name = "GameDataName", .value = .{ .string = try std.fmt.allocPrint(a, "IsGet.{s}", .{fountain.vanilla_reward}) } },
        }),
    } } });
    try fc.entry_points.append(a, .{ .name = "EntryPoint0", .main_event = owned_check });
    // the sisters' lines check another reward and lead to a line, not the healing scene
    const line = try fc.addEvent(a, evfl.makeAction("Event60", .{ 1, 0 }, evfl.NONE, wait_params));
    var line_cases: std.ArrayList(evfl.Case) = .empty;
    try line_cases.append(a, .{ .value = 0, .event = line });
    const line_check = try fc.addEvent(a, .{ .name = "Event50", .kind = .{ .switch_ = .{
        .actor = 0,
        .query = 0,
        .cases = line_cases,
        .params = try Container.from(a, &.{.{ .name = "GameDataName", .value = .{ .string = "IsGet.Item_NayruLove" } }}),
    } } });
    try fc.entry_points.append(a, .{ .name = "Sisters", .main_event = line_check });
    const scene = try fc.addEvent(a, evfl.makeAction("Event31", .{ 1, 0 }, evfl.NONE, wait_params));
    try fc.entry_points.append(a, .{ .name = fountain.flow_name, .main_event = scene });
    const doc = evfl.Document{ .name = fountain.flow_name, .flowchart = &fc };
    return evfl.write(a, &doc);
}

test "a Great Fairy heals instead of rewarding only after her own reward scene, not when her vanilla reward is owned" {
    // why: the 0.8.7 report; owning the Double Magic from elsewhere closed the Death Mountain Crater fountain
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var progress = Progress.silent();
    for (fountains) |fountain| {
        const out = try rememberRewardPerFountain(a, try testFountainFlow(a, fountain), fountain, &progress);
        const doc = try evfl.read(a, out);
        const fc = doc.flowchart.?;
        const events = fc.events.items;

        const owned_check = &events[fc.entryPoint("EntryPoint0").?.main_event];
        try std.testing.expectEqualStrings(fountain.reward_given_flag, owned_check.kind.switch_.params.?.getString("GameDataName").?);
        // the other fountain's line check is left alone
        const line_check = &events[fc.entryPoint("Sisters").?.main_event];
        try std.testing.expectEqualStrings("IsGet.Item_NayruLove", line_check.kind.switch_.params.?.getString("GameDataName").?);

        // the reward scene sets the flag first, then plays as before
        const mark = &events[fc.entryPoint(fountain.flow_name).?.main_event];
        try std.testing.expect(fc.isAction(mark, "GameDataActor", "EventTriggerSetGameDataBool"));
        try std.testing.expectEqualStrings(fountain.reward_given_flag, mark.kind.action.params.?.getString("GameDataName").?);
        try std.testing.expect(mark.kind.action.params.?.get("Value").?.bool);
        try std.testing.expectEqualStrings("Event31", events[mark.kind.action.next].name);
    }
}

test "a fountain flow without the expected owned check is refused, not half changed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var progress = Progress.silent();
    // the Wisdom-shaped flow checks the Double Magic; asking for the Power fountain's reward finds no check
    const wisdom = fountains[1];
    const power_named_wisdom = GreatFairyFountain{ .flow_name = wisdom.flow_name, .vanilla_reward = fountains[0].vanilla_reward, .reward_given_flag = wisdom.reward_given_flag };
    try std.testing.expectError(error.NotAsExpected, rememberRewardPerFountain(a, try testFountainFlow(a, wisdom), power_named_wisdom, &progress));
}

test "each fountain's Checklist done flag is its reward flag" {
    // why: HavePlayedEvent.<flow> is set by the first talk, paid or not, so it showed the check done too early
    const event_locations = @import("../game/event_locations.zig").event_locations;
    for (fountains) |fountain| {
        var found = false;
        for (event_locations) |location| {
            if (location.flows.len != 1 or !std.mem.eql(u8, location.flows[0], fountain.flow_name)) continue;
            found = true;
            try std.testing.expectEqualStrings(fountain.vanilla_reward, location.vanilla);
            try std.testing.expectEqual(@as(usize, 1), location.done_flags.len);
            try std.testing.expectEqualStrings(fountain.reward_given_flag, location.done_flags[0]);
        }
        try std.testing.expect(found);
    }
}
