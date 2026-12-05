//! Navi's colors (Cosmetics tab): the color Navi glows with, and her glow when the game warns about an enemy.
//!
//! Two places in the game color Navi, and the patch changes both (the Playable Linkle mod gives its fairy a
//! golden-green glow by changing the same two places, and nothing else of Navi's: that is how they were found).
//!
//! 1. Her glow effects (what the player sees). ELink2/elink2.Product.110.belnk.zs (formats/elink.zig) says which
//!    effect Navi plays when: waiting beside Link, her trail, talking, pointing at things and people, targeting,
//!    and her cutscene glows. Each of those calls can set Red, Green and Blue, which multiply the effect's own
//!    color (1.0 when not set; the game sets none for Navi). The patch gives each of her calls the chosen color
//!    (0-1 each) as those three multipliers, in both of Navi's users: Npc_Navi (in play) and Dm_Npc_Navi
//!    (cutscenes). Which calls get which option is decided by the effect they play (`glowOptionOfEffect`):
//!    the enemy effects (Attention/LockOn_Enemy, LockOn_St/Ed_Enemy) get the enemy glow, the rest the usual glow.
//!    The enemy effects keep their own warning color underneath, so the chosen color tints it (multiplied: a blue
//!    over red turns dark). The table only stores numbers in its direct-value list, so each channel is the nearest
//!    number already there (at most 0.013 off between 0 and 1); changed records are appended (the file grows by a
//!    few kilobytes, and the size table with it).
//!
//! 2. Her body (a small part of the look). Model/Npc_Navi.Npc_Navi.bfres takes its color from a material
//!    animation, Npc_Navi_Color, in Model/Npc_Navi.anim.bfres.zs. It has two variations, Status_Default (her usual
//!    color) and Status_Red (the game turns her red, for example when Link targets an enemy), each setting the same
//!    color parameter on her two body materials. A shader parameter's constant there is four (u32 byte offset, f32
//!    value) pairs, one per channel: (0, red), (4, green), (8, blue), (12, alpha). The game's values are
//!      Status_Default  (0.73, 0.68, 0.60, 1.0)    twice (one per body material)
//!      Status_Red      (1.0, 0.0283, 0.0283, 1.0) twice
//!    The patch looks for those exact runs of pairs and writes the chosen red, green and blue into the three value
//!    slots. Nothing moves, so that file keeps its size.
//!
//! A part not found (another game version) is reported in the log and that part keeps the game's colors.
//!
//! What it was not: recoloring the glow particle effects themselves (Effect/static...vsetb) loaded but changed
//! nothing visible, and so did the body's 1x1 albedo textures. Not changed: her wings' own glow textures
//! (Tex/Npc_Navi_Wings_Emc.00/.01). Cosmetics never change where items are (settings/cosmetics.zig).

const std = @import("std");
const cosmetics_mod = @import("../settings/cosmetics.zig");
const patchset = @import("patchset.zig");
const Progress = @import("../core/Progress.zig");
const elink = @import("../formats/elink.zig");
const ColorOptionKey = cosmetics_mod.ColorOptionKey;
const Cosmetics = cosmetics_mod.Cosmetics;
const PatchError = patchset.PatchError;

/// Navi's material animations: Npc_Navi_Color (Status_Default, Status_Red) and her wing animations.
pub const navi_animation_file = "Model/Npc_Navi.anim.bfres.zs";

/// How many times each color's run of pairs is in the game's file (one per body material).
const expected_runs_per_color: usize = 2;

/// Each of Navi's options' color as the game's file keeps it: the bit patterns of the red, green, blue and alpha
/// floats (null for an option that isn't Navi's).
fn gameColorBits(key: ColorOptionKey) ?[4]u32 {
    return switch (key) {
        // Status_Default: (0.73, 0.68, 0.60, 1.0)
        .navi_glow => .{ 0x3f3ae148, 0x3f2e147b, 0x3f19999a, 0x3f800000 },
        // Status_Red: (1.0, 0.0283, 0.0283, 1.0)
        .navi_red_glow => .{ 0x3f800000, 0x3ce82257, 0x3ce82257, 0x3f800000 },
        // the tunics' colors are textures (generator/tunic_colors.zig)
        else => null,
    };
}

/// The length of one run: four (offset, value) pairs of 4-byte words.
const color_run_length = 4 * 8;

/// True when `bytes` at `run_start` holds the run of pairs (0, r) (4, g) (8, b) (12, a) with exactly these bits.
fn holdsColorRun(bytes: []const u8, run_start: usize, color_bits: [4]u32) bool {
    if (run_start + color_run_length > bytes.len) return false;
    for (color_bits, 0..) |channel_bits, channel_index| {
        const pair_start = run_start + channel_index * 8;
        const channel_byte_offset = std.mem.readInt(u32, bytes[pair_start..][0..4], .little);
        const value_bits = std.mem.readInt(u32, bytes[pair_start + 4 ..][0..4], .little);
        if (channel_byte_offset != channel_index * 4 or value_bits != channel_bits) return false;
    }
    return true;
}

/// Writes the chosen color into every run of the option's game color in `animation_bytes` (4-byte aligned, as the
/// file's values are). Returns how many runs were changed.
pub fn recolorColorRuns(animation_bytes: []u8, key: ColorOptionKey, chosen: cosmetics_mod.Rgb) usize {
    const color_bits = gameColorBits(key) orelse return 0;
    const chosen_unit = chosen.toUnitFloats();
    var runs_changed: usize = 0;
    var run_start: usize = 0;
    while (run_start + color_run_length <= animation_bytes.len) : (run_start += 4) {
        if (!holdsColorRun(animation_bytes, run_start, color_bits)) continue;
        // red, green and blue only: the alpha stays the game's (1.0)
        for (chosen_unit, 0..) |channel_value, channel_index| {
            const value_start = run_start + channel_index * 8 + 4;
            std.mem.writeInt(u32, animation_bytes[value_start..][0..4], @bitCast(channel_value), .little);
        }
        runs_changed += 1;
        run_start += color_run_length - 4;
    }
    return runs_changed;
}

/// Writes the chosen Navi colors into her glow effects (the effect-link table) and her body's color animation.
/// Only warns (never fails the seed): a part that can't be found keeps the game's colors.
pub fn patchNaviColors(patches: *patchset.PatchSet, cosmetics: *const Cosmetics, progress: *Progress) PatchError!void {
    if (!cosmetics.changesNaviColors()) return;
    const effects_tinted = try patchNaviGlowEffects(patches, cosmetics, progress);
    const body_colors_changed = try patchNaviBodyColors(patches, cosmetics, progress);
    progress.log("Cosmetics: Navi's colors changed ({d} glow effects, {d} body colors)", .{ effects_tinted, body_colors_changed });
}

/// Body colors changed (one per option found in the animation).
fn patchNaviBodyColors(patches: *patchset.PatchSet, cosmetics: *const Cosmetics, progress: *Progress) PatchError!usize {
    if (!patches.world.files.exists(navi_animation_file)) {
        progress.log("warning: Navi's colors: {s} is not in the game; her body keeps its colors", .{navi_animation_file});
        return 0;
    }
    var file_arena = patches.fileArena();
    defer file_arena.deinit();
    const file_allocator = file_arena.allocator();
    const original = try patches.readInto(file_allocator, navi_animation_file);
    const patched_bytes = file_allocator.dupe(u8, original.data) catch return error.OutOfMemory;
    var colors_changed: usize = 0;
    for (cosmetics_mod.color_option_specs) |spec| {
        if (!std.mem.eql(u8, spec.group, "Navi")) continue;
        const chosen = cosmetics.chosenColor(spec.key) orelse continue;
        const runs_changed = recolorColorRuns(patched_bytes, spec.key, chosen);
        if (runs_changed != expected_runs_per_color) {
            progress.log("warning: Navi's colors: {s} found {d} times in {s} (expected {d})", .{ spec.label, runs_changed, navi_animation_file, expected_runs_per_color });
        }
        if (runs_changed > 0) colors_changed += 1;
    }
    if (colors_changed == 0) return 0;
    try patches.emitZs(navi_animation_file, original, patched_bytes);
    return colors_changed;
}

// ------------------------------------------------------------------------------------- glow effects (ELink)

/// The effect-link table: which effect each actor plays when, with its color multipliers.
pub const effect_link_file = "ELink2/elink2.Product.110.belnk.zs";

/// Navi's two users in the effect-link table: in play, and in cutscenes.
const navi_effect_users = [_][]const u8{ "Npc_Navi", "Dm_Npc_Navi" };

/// Navi's effects that glow her usual color: waiting beside Link, her trail, talking, pointing at things and
/// people (Gimmick), and her cutscene glows. These are the effects the Playable Linkle mod tints.
const usual_glow_effects = [_][]const u8{
    "Npc_Navi_Wait_00",                      "Npc_Navi_Wait_01",
    "Npc_Navi_Trail_00",                     "Npc_Navi_Trail_01",
    "Npc_Navi_Talk_00",                      "Npc_Navi_Talk_01",
    "Npc_Navi_Attention_Gimmick_00",         "Npc_Navi_LockOn_Gimmick_00",
    "Npc_Navi_LockOn_St_Gimmick_00",         "Npc_Navi_LockOn_Ed_Gimmick_00",
    "Npc_Navi_FarGlow_Demo_00",              "Npc_Navi_WeakSoftParticleGlow_Demo_00",
    "Npc_Navi_SlowGlow_Demo_00",
};

/// Navi's effects for enemies: she flies over to one (Attention) and Link targets it (LockOn, St/Ed: the start and
/// end of targeting). "_01" are the ones inside Lord Jabu-Jabu's belly.
const enemy_glow_effects = [_][]const u8{
    "Npc_Navi_Attention_Enemy_00", "Npc_Navi_Attention_Enemy_01",
    "Npc_Navi_LockOn_Enemy_00",    "Npc_Navi_LockOn_Enemy_01",
    "Npc_Navi_LockOn_St_Enemy_00", "Npc_Navi_LockOn_Ed_Enemy_00",
};

/// Which option colors the effect `effect_name` (null: an effect that isn't a glow, such as a water splash).
pub fn glowOptionOfEffect(effect_name: []const u8) ?ColorOptionKey {
    for (usual_glow_effects) |glow_effect| {
        if (std.mem.eql(u8, effect_name, glow_effect)) return .navi_glow;
    }
    for (enemy_glow_effects) |glow_effect| {
        if (std.mem.eql(u8, effect_name, glow_effect)) return .navi_red_glow;
    }
    return null;
}

/// The effect-link table with Navi's glow effects tinted the chosen colors.
pub const TintedEffectLinks = struct {
    /// the changed file (allocated in the allocator given to `tintNaviGlowEffects`)
    file_bytes: []u8,
    effects_tinted: usize,
};

/// Gives each of Navi's glow effect calls the chosen color of its option as its Red, Green and Blue multipliers.
/// error.InvalidData: the file isn't laid out as expected (or Navi's users or the color parameters are missing).
pub fn tintNaviGlowEffects(allocator: std.mem.Allocator, original: []const u8, cosmetics: *const Cosmetics) elink.ElinkError!TintedEffectLinks {
    const table = try elink.ElinkTable.parse(original);
    const effect_param = (try table.assetParamIndex("RuntimeAssetName")) orelse return error.InvalidData;
    const channel_params = [3]u6{
        (try table.assetParamIndex("Red")) orelse return error.InvalidData,
        (try table.assetParamIndex("Green")) orelse return error.InvalidData,
        (try table.assetParamIndex("Blue")) orelse return error.InvalidData,
    };
    // each option's color as three direct-value words, found once
    var option_channel_words: [cosmetics_mod.color_option_count]?[3]u32 = @splat(null);
    for (std.enums.values(ColorOptionKey)) |key| {
        const chosen = cosmetics.chosenColor(key) orelse continue;
        var channel_words: [3]u32 = undefined;
        for (chosen.toUnitFloats(), 0..) |channel_value, channel_index| {
            channel_words[channel_index] = elink.directValueWord(try table.nearestDirectValue(channel_value));
        }
        option_channel_words[@intFromEnum(key)] = channel_words;
    }

    var writer = try elink.ElinkWriter.init(allocator, &table);
    defer writer.deinit();
    var effects_tinted: usize = 0;
    for (navi_effect_users) |user_name| {
        const user_pos = (try table.findUser(user_name)) orelse return error.InvalidData;
        for (0..try table.assetCallCount(user_pos)) |call_index| {
            const call = try table.assetCall(user_pos, call_index);
            if (call.is_container) continue;
            var params = try table.readAssetParams(call.param_start);
            if (!params.has(effect_param)) continue;
            const effect_name = (try table.nameOfValue(params.value_words[effect_param])) orelse continue;
            const option_key = glowOptionOfEffect(effect_name) orelse continue;
            const channel_words = option_channel_words[@intFromEnum(option_key)] orelse continue;
            for (channel_params, channel_words) |channel_param, channel_word| params.set(channel_param, channel_word);
            try writer.repointCall(call, &params);
            effects_tinted += 1;
        }
    }
    return .{ .file_bytes = try writer.finish(), .effects_tinted = effects_tinted };
}

/// Glow effect calls tinted.
fn patchNaviGlowEffects(patches: *patchset.PatchSet, cosmetics: *const Cosmetics, progress: *Progress) PatchError!usize {
    if (!patches.world.files.exists(effect_link_file)) {
        progress.log("warning: Navi's colors: {s} is not in the game; her glow keeps its colors", .{effect_link_file});
        return 0;
    }
    var file_arena = patches.fileArena();
    defer file_arena.deinit();
    const file_allocator = file_arena.allocator();
    const original = try patches.readInto(file_allocator, effect_link_file);
    const tinted = tintNaviGlowEffects(file_allocator, original.data, cosmetics) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidData => {
            progress.log("warning: Navi's colors: {s} isn't laid out as expected; her glow keeps its colors", .{effect_link_file});
            return 0;
        },
    };
    if (tinted.effects_tinted == 0) return 0;
    try patches.emitZs(effect_link_file, original, tinted.file_bytes);
    return tinted.effects_tinted;
}

// ------------------------------------------------------------------------------------------------ tests

/// A run of pairs as the game's file has it.
fn appendColorRun(out: *std.ArrayList(u8), allocator: std.mem.Allocator, color_bits: [4]u32) !void {
    for (color_bits, 0..) |channel_bits, channel_index| {
        var pair: [8]u8 = undefined;
        std.mem.writeInt(u32, pair[0..4], @intCast(channel_index * 4), .little);
        std.mem.writeInt(u32, pair[4..8], channel_bits, .little);
        try out.appendSlice(allocator, &pair);
    }
}

test "the usual glow's runs get the chosen color and the red glow's stay" {
    const allocator = std.testing.allocator;
    var animation: std.ArrayList(u8) = .empty;
    defer animation.deinit(allocator);
    const white_bits = [4]u32{ 0x3f800000, 0x3f800000, 0x3f800000, 0x3f800000 };
    try animation.appendNTimes(allocator, 0xAB, 16);
    try appendColorRun(&animation, allocator, gameColorBits(.navi_glow).?);
    try appendColorRun(&animation, allocator, white_bits);
    try appendColorRun(&animation, allocator, gameColorBits(.navi_red_glow).?);
    try appendColorRun(&animation, allocator, gameColorBits(.navi_glow).?);
    const changed = recolorColorRuns(animation.items, .navi_glow, .{ .red = 0, .green = 255, .blue = 0 });
    try std.testing.expectEqual(@as(usize, 2), changed);
    // the first run now holds (0, 1, 0) with the game's alpha
    const first_run = animation.items[16..];
    try std.testing.expectEqual(@as(u32, 0), std.mem.readInt(u32, first_run[4..8], .little));
    try std.testing.expectEqual(@as(u32, 0x3f800000), std.mem.readInt(u32, first_run[12..16], .little));
    try std.testing.expectEqual(@as(u32, 0), std.mem.readInt(u32, first_run[20..24], .little));
    try std.testing.expectEqual(@as(u32, 0x3f800000), std.mem.readInt(u32, first_run[28..32], .little));
    // the red glow is left for its own option
    try std.testing.expect(holdsColorRun(animation.items, 16 + 2 * color_run_length, gameColorBits(.navi_red_glow).?));
    // a second pass finds nothing left to change
    try std.testing.expectEqual(@as(usize, 0), recolorColorRuns(animation.items, .navi_glow, .{ .red = 1, .green = 2, .blue = 3 }));
}

test "Navi's effects are sorted into the usual glow and the enemy glow" {
    try std.testing.expectEqual(@as(?ColorOptionKey, .navi_glow), glowOptionOfEffect("Npc_Navi_Wait_00"));
    try std.testing.expectEqual(@as(?ColorOptionKey, .navi_glow), glowOptionOfEffect("Npc_Navi_SlowGlow_Demo_00"));
    try std.testing.expectEqual(@as(?ColorOptionKey, .navi_red_glow), glowOptionOfEffect("Npc_Navi_LockOn_Enemy_01"));
    try std.testing.expectEqual(@as(?ColorOptionKey, null), glowOptionOfEffect("Npc_Navi_WaterSplash_SSSS_00"));
}

test {
    _ = elink;
}
