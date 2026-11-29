//! The adult Master Sword pedestal works from Link's first trip to adult on, and Sheik stands aside from it.
//!
//! Read with the decrypted dump (Logic/Market_Adult_Prefab_89da.logic.module.ainb.txt, _7f43, Banc/Market/
//! Market_Adult_Static, AIScheduleParam/Npc_Hylia_Sheik_Adult):
//! - Putting the sword back (Market_Adult_Field_AdultToChild) is the pedestal's attention actor
//!   (Obj_TimeTemple_MasterSword_A_01_b347), which its logic module deletes until SageOfForest_IsCompleted_Exp: in the
//!   remake, adult Link can't go back to child until the Forest Temple is done. The randomizer's logic counts on
//!   changing age whenever Link has been adult (as in the original game and every OoT randomizer), so a seed could
//!   need a child check before the Forest Temple. The module's one flag becomes AllSage_IsAfter_Ready_Exp: true from
//!   the first arrival as adult on (AllSage:Market_Adult_AllSage_Start moves AllSage to Step01; an adult start sets
//!   it too).
//! - Sheik stands behind the pedestal with her arms folded (her default schedule) until she teaches the Prelude of
//!   Light (Market_Adult_GetLightPrelude deletes her, module _7f43). In the original game she and a working pedestal
//!   never meet, as the Prelude scene removes her when the pedestal comes back; with the pedestal working early, her
//!   talk prompt would sit on the sword's. She is moved to the doorway of the pedestal room, opposite the spot where
//!   Link arrives as adult (DestinationAnchor AdultStartPosition, mirrored across the room's middle, z = -34), with
//!   the two anchors she links to (AnchorAction1, AnchorAction2: in front of the pedestal; her schedule walks her
//!   back to them, so moving her alone left her there, test report). Nothing else links to them. Her talk (hints)
//!   and the Prelude scene are unchanged, so the Forest Temple and the Prelude play as before.
//! - Child Link's sword after a trip to adult: every age change swaps the equipped weapon with the other age's
//!   (Event/EventFlow/ReplaceEquipmentForEraChange: PlayerStatus.EquipWeapon <-> PlayerStatus.AnotherEraEquipWeapon).
//!   Going back to child with the other age's slot empty (child Link had no sword equipped), the flow fills it with
//!   the Kokiri Sword first (its Event11, after EventQueryPlayerIsChild says adult), which he always has in the
//!   original game. With the Kokiri Sword shuffled he may not, and came back holding it without having it (0.8.4
//!   and 0.8.5 test reports, Door of Time open). Emptying the slots after the swap didn't take (0.8.5 test reports),
//!   so the fill itself is made to ask first: Kokiri Sword in the pouch -> fill the slot as before; else the slot
//!   stays empty and child Link has no sword until he finds it. Every seed: a Kokiri Sword left at its vanilla spot
//!   can be skipped too.

const std = @import("std");
const byml = @import("../formats/byml.zig");
const evfl = @import("../formats/evfl.zig");
const flows = @import("flows.zig");
const ainb = @import("../formats/ainb.zig");
const patchset = @import("patchset.zig");
const Progress = @import("../core/Progress.zig");
const World = @import("../game/world.zig").World;
const PatchError = patchset.PatchError;

const pedestal_logic = "Logic/Market_Adult_Prefab_89da.logic.module.ainb";
const pedestal_flag_param = "GameDataNameBoolExp";
const pedestal_flag_old = "SageOfForest_IsCompleted_Exp";
const pedestal_flag_new = "AllSage_IsAfter_Ready_Exp";

const temple_placement = "Banc/Market/Market_Adult_Static.bcett.byml.zs";
/// Sheik and the anchors her schedule uses, each with its actor type, all moved to the same spot
const MovedActor = struct { hash: u64, gyaml: []const u8 };
const sheik_and_anchors = [_]MovedActor{
    .{ .hash = 0x250B05BD040DD847, .gyaml = "Npc_Hylia_Sheik_Adult" },
    .{ .hash = 0x2AC75CE579320040, .gyaml = "AnchorAction1" },
    .{ .hash = 0x7DA944BD4DC71802, .gyaml = "AnchorAction2" },
};
/// the pedestal room's doorway, across from AdultStartPosition (120.50, 105.68, -26.70)
const sheik_new_spot = [3]f64{ 120.5, 105.68, -41.3 };

const era_change_flow = "Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs";
const era_change_flowchart = "ReplaceEquipmentForEraChange";
const kokiri_sword = "Weapon_Sword_Kokiri";
const other_age_weapon = "PlayerStatus.AnotherEraEquipWeapon";
const kokiri_sword_check = "RandoKokiriSwordOwned";
/// the pouch query's cases (dump: MiniGame_BombchuBowling Event76; this flow's own Event12)
const case_owned: u32 = 0;
const case_not_owned: u32 = 1;

/// All three edits; a warning (and false) for one this game doesn't match, which the generator reports.
pub fn patchAdultPedestal(world: *World, patches: *patchset.PatchSet, progress: *Progress) PatchError!bool {
    var ok = true;
    if (!world.files.exists(pedestal_logic)) {
        progress.log("warning: {s} not found; adult Link still can't go back to child before the Forest Temple", .{pedestal_logic});
        ok = false;
    } else {
        const orig = try patches.read(pedestal_logic);
        const r = try ainb.repointStringConst(patches.allocator, orig.data, pedestal_flag_param, pedestal_flag_old, pedestal_flag_new);
        if (r.count != 1) {
            progress.log("warning: the adult pedestal's check in {s} not recognised ({d} matches); left as it is", .{ pedestal_logic, r.count });
            ok = false;
        } else {
            try patches.emit(pedestal_logic, orig.data, r.data, null, false);
        }
    }
    if (!try moveSheikAside(patches, progress)) ok = false;
    if (!try patchKokiriSwordFill(world, patches, progress)) ok = false;
    return ok;
}

/// The age change fills child Link's sword slot with the Kokiri Sword only when he has it (see the top of the file).
fn patchKokiriSwordFill(world: *World, patches: *patchset.PatchSet, progress: *Progress) PatchError!bool {
    if (!world.files.exists(era_change_flow)) {
        progress.log("warning: {s} not found; child Link may hold the Kokiri Sword without having it after a trip to adult", .{era_change_flow});
        return false;
    }
    const orig = try patches.read(era_change_flow);
    const changed = askBeforeKokiriSwordFill(patches.allocator, orig.data, progress) catch |err| switch (err) {
        error.NotAsExpected => {
            progress.log("warning: {s}: {s}; child Link may hold the Kokiri Sword without having it after a trip to adult", .{ era_change_flow, progress.failureMessage() });
            return false;
        },
        else => return err,
    };
    try patches.emitZs(era_change_flow, orig, changed);
    return true;
}

/// ReplaceEquipmentForEraChange flow `data` with "owns the Kokiri Sword?" in front of the one action filling the
/// other age's weapon slot with it: owned -> that action, else on to what follows it. error.NotAsExpected (with the
/// reason) when the flow isn't as expected.
fn askBeforeKokiriSwordFill(allocator: std.mem.Allocator, data: []const u8, progress: *Progress) PatchError![]u8 {
    var doc = try flows.readFlow(allocator, data, era_change_flowchart, progress);
    const fc = try flows.expectFlowchart(&doc, era_change_flowchart, progress);
    for (fc.events.items) |e| {
        if (std.mem.eql(u8, e.name, kokiri_sword_check)) return progress.fail(error.NotAsExpected, "the Kokiri Sword check is already there", .{});
    }
    var fill_event: ?u16 = null;
    for (fc.events.items, 0..) |*e, i| {
        if (!fc.isAction(e, "GameDataActor", "EventTriggerSetGameDataString64")) continue;
        const params = e.kind.action.params orelse continue;
        if (!params.isString("GameDataName", other_age_weapon) or !params.isString("Value", kokiri_sword)) continue;
        if (fill_event != null) return progress.fail(error.NotAsExpected, "the Kokiri Sword is put in {s} more than once", .{other_age_weapon});
        fill_event = @intCast(i);
    }
    const fill = fill_event orelse return progress.fail(error.NotAsExpected, "the Kokiri Sword is never put in {s}", .{other_age_weapon});
    const after_fill = fc.events.items[fill].kind.action.next;
    const leading_in = try fc.predecessors(allocator, fill);
    if (leading_in.len == 0) return progress.fail(error.NotAsExpected, "nothing leads to the Kokiri Sword's fill", .{});
    for (fc.entry_points.items) |entry| {
        if (entry.main_event == fill) return progress.fail(error.NotAsExpected, "an entry starts at the Kokiri Sword's fill", .{});
    }

    const owns = try flows.requireQuery(fc, allocator, "PouchSystemActor", "EventQueryIsExistInPouch", progress);
    var cases: std.ArrayList(evfl.Case) = .empty;
    cases.append(allocator, .{ .value = case_owned, .event = fill }) catch return error.OutOfMemory;
    // a case leading nowhere is left out, as the game's own flows do (the flow ends there)
    if (after_fill != evfl.NONE) cases.append(allocator, .{ .value = case_not_owned, .event = after_fill }) catch return error.OutOfMemory;
    const check = try fc.addEvent(allocator, .{ .name = kokiri_sword_check, .kind = .{ .switch_ = .{
        .actor = owns[0],
        .query = owns[1],
        .cases = cases,
        .params = try evfl.Container.from(allocator, &.{
            .{ .name = "Actor", .value = .{ .string = kokiri_sword } },
            .{ .name = "Num", .value = .{ .int = 1 } },
        }),
    } } });
    // what led to the fill now leads to the check (`fill` itself is only reached from the check)
    for (leading_in) |from| redirect(&fc.events.items[from], fill, check);
    return flows.writeBack(allocator, &doc, "ReplaceEquipmentForEraChange (Kokiri Sword)", progress);
}

/// Every link of `e` to event `old` now goes to `new`.
fn redirect(e: *evfl.Event, old: u16, new: u16) void {
    if (e.nextPtr()) |next| {
        if (next.* == old) next.* = new;
    }
    switch (e.kind) {
        .switch_ => |*sw| for (sw.cases.items) |*c| {
            if (c.event == old) c.event = new;
        },
        .sub_flow_switch => |*sw| for (sw.cases.items) |*c| {
            if (c.event == old) c.event = new;
        },
        else => {},
    }
}

fn moveSheikAside(patches: *patchset.PatchSet, progress: *Progress) PatchError!bool {
    const a = patches.allocator;
    const orig = try patches.read(temple_placement);
    const root = byml.loadDict(a, orig.data) catch return error.InvalidData;
    const actors = root.getArray("Actors") orelse return error.InvalidData;
    var moved: usize = 0;
    for (actors.items.items) |v| {
        const actor = v.asDict() orelse continue;
        const h: u64 = @truncate(@as(u128, @bitCast(actor.getInt("Hash") orelse continue)));
        for (sheik_and_anchors) |wanted| {
            if (h != wanted.hash) continue;
            if (!std.mem.eql(u8, actor.getString("Gyaml") orelse "", wanted.gyaml)) continue;
            const translate = actor.getArray("Translate") orelse continue;
            if (translate.items.items.len != 3) continue;
            for (sheik_new_spot, 0..) |coordinate, i| translate.items.items[i] = .{ .float = @floatCast(coordinate) };
            moved += 1;
        }
    }
    // all three or none: Sheik moved without her anchors walks back to the pedestal
    if (moved != sheik_and_anchors.len) {
        progress.log("warning: Sheik's place in the Temple of Time not recognised; she stays by the pedestal", .{});
        return false;
    }
    try patches.emitZs(temple_placement, orig, try byml.dumpDefault(a, .{ .dict = root }));
    return true;
}

test "the age change fills child Link's sword slot with the Kokiri Sword only when he has it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var progress = Progress.silent();

    // as the game's flow: is child? -> no -> fill the other age's slot with the Kokiri Sword -> the shield's steps
    var fc = evfl.Flowchart{ .name = era_change_flowchart };
    var game_data = evfl.Actor{ .name = "GameDataActor", .params = try evfl.Container.create(a) };
    try game_data.actions.append(a, "EventTriggerSetGameDataString64");
    try fc.actors.append(a, game_data);
    var player = evfl.Actor{ .name = "Player_Event", .params = try evfl.Container.create(a) };
    try player.queries.append(a, "EventQueryPlayerIsChild");
    try fc.actors.append(a, player);
    var pouch = evfl.Actor{ .name = "PouchSystemActor", .params = try evfl.Container.create(a) };
    try pouch.queries.append(a, "EventQueryIsExistInPouch");
    try fc.actors.append(a, pouch);
    var child_cases: std.ArrayList(evfl.Case) = .empty;
    try child_cases.append(a, .{ .value = 0, .event = 2 });
    try child_cases.append(a, .{ .value = 1, .event = 1 });
    _ = try fc.addEvent(a, .{ .name = "Event10", .kind = .{ .switch_ = .{ .actor = 1, .query = 0, .cases = child_cases, .params = null } } });
    _ = try fc.addEvent(a, evfl.makeAction("Event11", .{ 0, 0 }, 2, try evfl.Container.from(a, &.{
        .{ .name = "GameDataName", .value = .{ .string = other_age_weapon } },
        .{ .name = "Index", .value = .{ .int = -1 } },
        .{ .name = "Value", .value = .{ .string = kokiri_sword } },
    })));
    _ = try fc.addEvent(a, evfl.makeAction("Event13", .{ 0, 0 }, evfl.NONE, try evfl.Container.from(a, &.{
        .{ .name = "GameDataName", .value = .{ .string = "PlayerStatus.AnotherEraEquipShield" } },
        .{ .name = "Index", .value = .{ .int = -1 } },
        .{ .name = "Value", .value = .{ .string = "" } },
    })));
    try fc.entry_points.append(a, .{ .name = era_change_flowchart, .main_event = 0 });
    const data = try evfl.write(a, &evfl.Document{ .name = era_change_flowchart, .flowchart = &fc });

    const out = try askBeforeKokiriSwordFill(a, data, &progress);
    const result = (try evfl.read(a, out)).flowchart.?;
    const events = result.events.items;
    // adult -> owns the Kokiri Sword? yes -> the fill (then the shield's steps); no -> straight to the shield's steps
    const check = events[events[0].kind.switch_.cases.items[1].event];
    try std.testing.expect(result.isQuery(&check, "PouchSystemActor", "EventQueryIsExistInPouch"));
    try std.testing.expectEqualStrings(kokiri_sword, check.params().?.getString("Actor").?);
    try std.testing.expectEqualStrings("Event11", events[check.kind.switch_.cases.items[0].event].name);
    try std.testing.expectEqual(case_not_owned, check.kind.switch_.cases.items[1].value);
    try std.testing.expectEqualStrings("Event13", events[check.kind.switch_.cases.items[1].event].name);
    // the child case still goes where it went
    try std.testing.expectEqualStrings("Event13", events[events[0].kind.switch_.cases.items[0].event].name);

    // a second time: refused, so the check is never added twice
    try std.testing.expectError(error.NotAsExpected, askBeforeKokiriSwordFill(a, out, &progress));
}
