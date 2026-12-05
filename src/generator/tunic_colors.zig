//! Link's tunic colors (Cosmetics tab): the Kokiri Tunic (child and adult), the Goron Tunic and the Zora Tunic,
//! each in parts: its vest (Leather), cloth, threading and the linens worn under it.
//!
//! Where the color is. Each tunic's fabric color is its albedo texture, Tex/Mt_Vest_*_Alb.bntx.zs (material Mt_Vest
//! of Player_Child / Player_Adult, Armor_Adult_Goron and Armor_Adult_Zora; the cap is part of the same texture).
//! The Kokiri Tunic is three materials: the vest (Mt_Vest, the "Leather" option), the knit threading of the
//! sleeves, skirt hem and cap (the "Threading" option: Mt_Cloth_Parts_Player_Child and, for the adult,
//! Mt_Angin_Acs_Player_Adult) and the plain cloth under them (the "Cloth" option: material Mt_Cloth, which tiles
//! Angin_Tile_A_Alb and the child's darker Angin_Tile_A_Dark_Alb). Adult Link's linens (undershirt and leggings)
//! are Mt_Inner_Player_Adult. No material parameter holds the color, so the texture itself is recolored.
//!
//! Link's own copies. The cloth tiles are shared: Mido, Saria, the Kokiri beds, the child's hat in the opening and
//! more use them too. So the recolored tile is written as a new file under a name of the same length
//! (`TextureCopy`: Angin_Tile_L_*), the name inside it changed to match, and only Link's models (`link_models`)
//! are pointed at it: each model names the tile once, in its material's texture list (one reference, in no
//! lookup table), so the name is changed in place. The copy gets a size table entry like the game's tile.
//!
//! Finding the fabric by its color (no hand-drawn masks). Every tunic texture is nearly all one hue: green around
//! 95 degrees for Kokiri, red around 350 for Goron, blue around 220 for Zora. Each texel's share of the new color
//! (`fabricShare`) is 1 within `full_strength_half_width` degrees of the tunic's hue, falls to 0 at
//! `fade_out_half_width`, and fades out for nearly grey texels too. That keeps the Goron Tunic's gold trim and tan
//! patches (around 20-40 degrees) and any grey stitching as they are.
//!
//! Recoloring a fabric texel keeps its own light and dark (`recolorTexel`): with the tunic's typical texel
//! (the median hue, saturation and brightness of its fabric) as the reference, the new hue is the chosen hue plus
//! 0.3 of the texel's hue difference from the typical one (the full difference turned red tunics orange and
//! magenta in places), the saturation is the chosen one scaled by the square root of the texel's relative
//! saturation, and the brightness is the texel's scaled by chosen / typical. So the typical texel becomes exactly
//! the chosen color and the weave, folds and stitching keep their contrast.
//!
//! The textures hold unlit colors (the typical Kokiri green is #343E2E), which the game's lighting brightens. The
//! window shows them twice as bright (`display_brightness`) so the swatch looks like the tunic in play: a chosen
//! swatch color is halved before it is used.
//!
//! Writing it back. The game's textures are ASTC (8x8, 10x8, 8x6), which this project reads (formats/astc.zig) but
//! does not write. The recolored texture is written as BC1 sRGB instead (formats/bc1.zig), as the Playable Linkle
//! mod ships these same textures: every mip level is made again from the recolored picture (each half the size of
//! the one before, 2x2 texels averaged), encoded and laid out block linear with one-GOB blocks
//! (formats/bntx.zig rebuildWithImage). A BC1 file is somewhat bigger than the game's ASTC one (the size table
//! grows with it); the four textures add a few MB to a seed.
//!
//! The textures are recolored on several threads (about 75% of the CPU cores, AGENTS.md), one texture each.
//! Cosmetics never change where items are (settings/cosmetics.zig).

const std = @import("std");
const cosmetics_mod = @import("../settings/cosmetics.zig");
const patchset = @import("patchset.zig");
const Progress = @import("../core/Progress.zig");
const threads = @import("../core/threads.zig");
const astc = @import("../formats/astc.zig");
const bc1 = @import("../formats/bc1.zig");
const bc3 = @import("../formats/bc3.zig");
const restbl_mod = @import("../formats/restbl.zig");
const bntx = @import("../formats/bntx.zig");
const ColorOptionKey = cosmetics_mod.ColorOptionKey;
const Cosmetics = cosmetics_mod.Cosmetics;
const PatchError = patchset.PatchError;
const Allocator = std.mem.Allocator;

/// How much brighter the window shows a tunic's texture color than the texture holds it (see above).
pub const display_brightness: f32 = 2.0;

/// A recolored texture written for Link's models only (see above). The names are the same length.
pub const TextureCopy = struct {
    game_texture_name: []const u8,
    copy_texture_name: []const u8,
    copy_file: []const u8,
};

/// Link's models (the child in the opening is a model of its own; Dark Link keeps the game's tiles).
pub const link_models = [_][]const u8{
    "Model/Player_Child.Player_Child.bfres.zs",
    "Model/Player_Child_Op.Player_Child_Op.bfres.zs",
    "Model/Player_Adult.Player_Adult.bfres.zs",
};

/// One color part of a tunic texture (one color option) and how its texels are found.
pub const FabricPart = struct {
    option: ColorOptionKey,
    /// the part's hue (degrees)
    fabric_hue: f32,
    /// texels this close to `fabric_hue` (degrees) are recolored fully
    full_strength_half_width: f32,
    /// texels this far from `fabric_hue` (degrees) or further keep their color
    fade_out_half_width: f32,
    /// how much brighter the window's swatch is than the texture's color (`display_brightness`, but the pale
    /// linens would pass white, and the child's darker cloth tile is kept darker by dividing by more)
    display_brightness: f32 = display_brightness,
    /// every texel is fabric, whatever its hue, and keeps only its brightness: for the nearly grey linens, which
    /// finding by hue would miss
    whole_texture: bool = false,
};

/// The most color parts one texture has (the Goron Tunic's cloth: its red and its gold trim).
pub const max_fabric_parts = 2;

/// One tunic texture and its color parts (each found by its own hue; a part whose option keeps the game's color
/// is left as it is).
pub const TunicTexture = struct {
    file: []const u8,
    parts: []const FabricPart,
    /// written as Link's own copy instead of over the game's file
    copy: ?TextureCopy = null,
};

pub const tunic_textures = [_]TunicTexture{
    .{ .file = "Tex/Mt_Vest_Player_Child_Alb.bntx.zs", .parts = &.{.{ .option = .kokiri_tunic, .fabric_hue = 95, .full_strength_half_width = 45, .fade_out_half_width = 65 }} },
    .{ .file = "Tex/Mt_Vest_Player_Adult_Alb.bntx.zs", .parts = &.{.{ .option = .kokiri_tunic, .fabric_hue = 95, .full_strength_half_width = 45, .fade_out_half_width = 65 }} },
    // the knit threading (sleeves, skirt hem, cap): a yellower green (60-90 degrees) than the vest. The adult's
    // is BC1 with see-through cut-outs (its jagged thread edges), which stay see-through.
    .{ .file = "Tex/Mt_Cloth_Parts_Player_Child_Alb.bntx.zs", .parts = &.{.{ .option = .kokiri_tunic_threading, .fabric_hue = 78, .full_strength_half_width = 30, .fade_out_half_width = 50 }} },
    .{ .file = "Tex/Mt_Angin_Acs_Player_Adult_Alb.bntx.zs", .parts = &.{.{ .option = .kokiri_tunic_threading, .fabric_hue = 72, .full_strength_half_width = 30, .fade_out_half_width = 50 }} },
    // the plain cloth: tiles in BC3 (an alpha channel, kept), shared with other characters (Link's own copies).
    // The darker tile's typical texel is 0.8 as bright as the other's (#324221, #3F522A): 2 / 0.8 keeps it so.
    .{ .file = "Tex/Angin_Tile_A_Alb.bntx.zs", .parts = &.{.{ .option = .kokiri_tunic_cloth, .fabric_hue = 88, .full_strength_half_width = 30, .fade_out_half_width = 50 }}, .copy = .{
        .game_texture_name = "Angin_Tile_A_Alb",
        .copy_texture_name = "Angin_Tile_L_Alb",
        .copy_file = "Tex/Angin_Tile_L_Alb.bntx.zs",
    } },
    .{ .file = "Tex/Angin_Tile_A_Dark_Alb.bntx.zs", .parts = &.{.{ .option = .kokiri_tunic_cloth, .fabric_hue = 88, .full_strength_half_width = 30, .fade_out_half_width = 50, .display_brightness = 2.5 }}, .copy = .{
        .game_texture_name = "Angin_Tile_A_Dark_Alb",
        .copy_texture_name = "Angin_Tile_L_Dark_Alb",
        .copy_file = "Tex/Angin_Tile_L_Dark_Alb.bntx.zs",
    } },
    // adult Link's linens: a pale beige (#978B76), shown 1.5 times as bright (twice would pass white)
    .{ .file = "Tex/Mt_Inner_Player_Adult_Alb.bntx.zs", .parts = &.{.{ .option = .kokiri_tunic_linens, .fabric_hue = 37, .full_strength_half_width = 30, .fade_out_half_width = 60, .display_brightness = 1.5 }} },
    // the Goron and Zora Tunics' own cloth, threading and linens (models Armor_Adult_Goron / Armor_Adult_Zora:
    // materials Mt_Angin, Mt_Angin_Acs, Mt_Inner). The Goron cloth is two parts: its red, and the gold trim and
    // patterns on it (35-40 degrees, typically #8A7047: shown 1.5 times as bright, the tan would pass white).
    .{ .file = "Tex/Mt_Angin_Armor_Adult_Goron_Alb.bntx.zs", .parts = &.{
        .{ .option = .goron_tunic_cloth, .fabric_hue = 357, .full_strength_half_width = 20, .fade_out_half_width = 35 },
        .{ .option = .goron_tunic_threading, .fabric_hue = 37, .full_strength_half_width = 15, .fade_out_half_width = 25, .display_brightness = 1.5 },
    } },
    .{ .file = "Tex/Mt_Inner_Armor_Adult_Goron_Alb.bntx.zs", .parts = &.{.{ .option = .goron_tunic_linens, .fabric_hue = 340, .full_strength_half_width = 0, .fade_out_half_width = 1, .whole_texture = true }} },
    .{ .file = "Tex/Mt_Angin_Armor_Adult_Zora_Alb.bntx.zs", .parts = &.{.{ .option = .zora_tunic_cloth, .fabric_hue = 218, .full_strength_half_width = 35, .fade_out_half_width = 55, .display_brightness = 1.5 }} },
    .{ .file = "Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb.bntx.zs", .parts = &.{.{ .option = .zora_tunic_threading, .fabric_hue = 228, .full_strength_half_width = 35, .fade_out_half_width = 55 }} },
    .{ .file = "Tex/Mt_Inner_Armor_Adult_Zora_Alb.bntx.zs", .parts = &.{.{ .option = .zora_tunic_linens, .fabric_hue = 0, .full_strength_half_width = 0, .fade_out_half_width = 1, .whole_texture = true, .display_brightness = 1.5 }} },
    // narrower: the gold trim and tan patches sit 30-50 degrees from the red
    .{ .file = "Tex/Mt_Vest_Armor_Adult_Goron_Alb.bntx.zs", .parts = &.{.{ .option = .goron_tunic, .fabric_hue = 350, .full_strength_half_width = 20, .fade_out_half_width = 35 }} },
    .{ .file = "Tex/Mt_Vest_Armor_Adult_Zora_Alb.bntx.zs", .parts = &.{.{ .option = .zora_tunic, .fabric_hue = 220, .full_strength_half_width = 35, .fade_out_half_width = 55 }} },
};

comptime {
    for (tunic_textures) |tunic| std.debug.assert(tunic.parts.len >= 1 and tunic.parts.len <= max_fabric_parts);
}

/// Texels at least this saturated count fully as fabric; greyer ones fade out (grey stitching, highlights).
const fabric_saturation_floor: f32 = 0.12;
/// How much of a texel's hue difference from the typical fabric texel the recolored texel keeps.
const kept_hue_spread: f32 = 0.3;
/// The share above which a texel counts toward the fabric's typical color.
const typical_fabric_share: f32 = 0.9;

// --------------------------------------------------------------------------------------------- the color math

/// Hue (degrees, 0-360), saturation and brightness (0-1).
pub const Hsv = struct { hue: f32, saturation: f32, brightness: f32 };

pub fn hsvFromUnitRgb(red: f32, green: f32, blue: f32) Hsv {
    const largest = @max(red, @max(green, blue));
    const smallest = @min(red, @min(green, blue));
    const chroma = largest - smallest;
    var hue: f32 = 0;
    if (chroma > 1e-6) {
        if (largest == red) {
            hue = @mod((green - blue) / chroma, 6.0);
        } else if (largest == green) {
            hue = (blue - red) / chroma + 2.0;
        } else {
            hue = (red - green) / chroma + 4.0;
        }
    }
    return .{
        .hue = hue * 60.0,
        .saturation = if (largest > 1e-6) chroma / largest else 0,
        .brightness = largest,
    };
}

/// The signed difference `hue - reference` in degrees, between -180 and 180.
fn hueDifference(hue: f32, reference: f32) f32 {
    return @mod(hue - reference + 180.0, 360.0) - 180.0;
}

/// How much of the new color a texel takes (0-1): see the file's comment.
pub fn fabricShare(texel: Hsv, part: *const FabricPart) f32 {
    if (part.whole_texture) return 1;
    const distance = @abs(hueDifference(texel.hue, part.fabric_hue));
    const hue_share = std.math.clamp((part.fade_out_half_width - distance) / (part.fade_out_half_width - part.full_strength_half_width), 0, 1);
    const saturation_share = std.math.clamp(texel.saturation / fabric_saturation_floor, 0, 1);
    return hue_share * saturation_share;
}

/// The fabric's typical texel and the color it becomes.
pub const Recoloring = struct {
    typical: Hsv,
    target: Hsv,
    /// only the texel's brightness is kept (its hue and saturation become the target's): for nearly grey
    /// textures (`whole_texture`), whose texels' hues are noise that a kept hue spread would turn into speckles
    keeps_only_brightness: bool = false,

    /// `texel` (0-1 each) recolored, as 0-1 red, green and blue.
    pub fn recolorTexel(self: *const Recoloring, texel: [3]f32, texel_hsv: Hsv, share: f32) [3]f32 {
        if (share <= 0) return texel;
        const new_hue = if (self.keeps_only_brightness) self.target.hue else self.target.hue + kept_hue_spread * hueDifference(texel_hsv.hue, self.typical.hue);
        const relative_saturation = if (!self.keeps_only_brightness and self.typical.saturation > 1e-6) texel_hsv.saturation / self.typical.saturation else 1;
        const new_saturation = std.math.clamp(self.target.saturation * @sqrt(@max(relative_saturation, 0)), 0, 1);
        const relative_brightness = if (self.typical.brightness > 1e-6) texel_hsv.brightness / self.typical.brightness else 1;
        const new_brightness = std.math.clamp(self.target.brightness * relative_brightness, 0, 1);
        const recolored = cosmetics_mod.unitRgbFromHsv(new_hue, new_saturation, new_brightness);
        var mixed: [3]f32 = undefined;
        for (0..3) |channel| mixed[channel] = texel[channel] * (1 - share) + recolored[channel] * share;
        return mixed;
    }
};

/// The texture color a chosen swatch color stands for (the swatch shows it `brightness` times brighter).
pub fn textureTargetOfSwatch(chosen: cosmetics_mod.Rgb, brightness: f32) Hsv {
    const unit = chosen.toUnitFloats();
    return hsvFromUnitRgb(unit[0] / brightness, unit[1] / brightness, unit[2] / brightness);
}

// ----------------------------------------------------------------------------------------------- the picture

/// A picture of red, green and blue texels, row by row.
pub const Picture = struct {
    width: usize,
    height: usize,
    texels: [][3]u8,
    /// which texels are see-through (a BC1 texture's cut-outs), or null when none are
    transparent: ?[]bool = null,
    /// each texel's alpha (a BC3 texture's), or null for none
    alpha: ?[]u8 = null,

    pub fn isTransparent(self: Picture, texel_index: usize) bool {
        const transparent = self.transparent orelse return false;
        return transparent[texel_index];
    }

    /// Half the size (at least 1x1), each texel the average of the 2x2 (or fewer, at an odd edge) it covers. A
    /// texel is see-through when most of what it covers is (a tie stays solid); its color is the average of the
    /// solid texels it covers.
    pub fn halved(self: Picture, allocator: Allocator) error{OutOfMemory}!Picture {
        const width = @max(1, self.width / 2);
        const height = @max(1, self.height / 2);
        const texels = try allocator.alloc([3]u8, width * height);
        const transparent: ?[]bool = if (self.transparent != null) try allocator.alloc(bool, width * height) else null;
        const alpha: ?[]u8 = if (self.alpha != null) try allocator.alloc(u8, width * height) else null;
        for (0..height) |y| for (0..width) |x| {
            var alpha_sum: u32 = 0;
            var solid_sums: [3]u32 = .{ 0, 0, 0 };
            var all_sums: [3]u32 = .{ 0, 0, 0 };
            var solid_count: u32 = 0;
            var count: u32 = 0;
            for (0..2) |dy| for (0..2) |dx| {
                const source_x = x * 2 + dx;
                const source_y = y * 2 + dy;
                if (source_x >= self.width or source_y >= self.height) continue;
                const source_index = source_y * self.width + source_x;
                const source = self.texels[source_index];
                for (0..3) |channel| all_sums[channel] += source[channel];
                if (self.alpha) |source_alpha| alpha_sum += source_alpha[source_index];
                count += 1;
                if (self.isTransparent(source_index)) continue;
                for (0..3) |channel| solid_sums[channel] += source[channel];
                solid_count += 1;
            };
            const sums = if (solid_count > 0) solid_sums else all_sums;
            const averaged_count = if (solid_count > 0) solid_count else count;
            for (0..3) |channel| texels[y * width + x][channel] = @intCast((sums[channel] + averaged_count / 2) / averaged_count);
            if (transparent) |half_transparent| half_transparent[y * width + x] = 2 * solid_count < count;
            if (alpha) |half_alpha| half_alpha[y * width + x] = @intCast((alpha_sum + count / 2) / count);
        };
        return .{ .width = width, .height = height, .texels = texels, .transparent = transparent, .alpha = alpha };
    }
};

/// Level 0 of BC1 texture `texture` (in BNTX file `data`) as a picture, with its see-through texels.
fn decodeBc1LevelZero(allocator: Allocator, data: []const u8, texture: bntx.Texture) (bntx.BntxError || error{OutOfMemory})!Picture {
    const width: usize = texture.width;
    const height: usize = texture.height;
    const blocks_wide = (width + 3) / 4;
    const blocks_high = (height + 3) / 4;
    const texels = try allocator.alloc([3]u8, width * height);
    const transparent = try allocator.alloc(bool, width * height);
    var any_transparent = false;
    for (0..blocks_high) |block_y| for (0..blocks_wide) |block_x| {
        const block_offset = texture.data_offset + bntx.blockLinearByteOffset(block_x * bc1.block_size, block_y, blocks_wide * bc1.block_size, texture.block_height_gobs);
        if (block_offset + bc1.block_size > data.len) return error.InvalidData;
        const block = data[block_offset..][0..bc1.block_size];
        const block_texels = bc1.decodeBlock(block);
        const block_transparent = bc1.transparentTexels(block);
        if (block_transparent != 0) any_transparent = true;
        for (0..4) |texel_y| for (0..4) |texel_x| {
            const x = block_x * 4 + texel_x;
            const y = block_y * 4 + texel_y;
            if (x >= width or y >= height) continue;
            const texel_index = texel_y * 4 + texel_x;
            texels[y * width + x] = block_texels[texel_index];
            transparent[y * width + x] = (block_transparent >> @intCast(texel_index)) & 1 != 0;
        };
    };
    return .{ .width = width, .height = height, .texels = texels, .transparent = if (any_transparent) transparent else null };
}

/// Level 0 of BC3 texture `texture` (in BNTX file `data`) as a picture, with its alpha.
fn decodeBc3LevelZero(allocator: Allocator, data: []const u8, texture: bntx.Texture) (bntx.BntxError || error{OutOfMemory})!Picture {
    const width: usize = texture.width;
    const height: usize = texture.height;
    const blocks_wide = (width + 3) / 4;
    const blocks_high = (height + 3) / 4;
    const texels = try allocator.alloc([3]u8, width * height);
    const alpha = try allocator.alloc(u8, width * height);
    for (0..blocks_high) |block_y| for (0..blocks_wide) |block_x| {
        const block_offset = texture.data_offset + bntx.blockLinearByteOffset(block_x * bc3.block_size, block_y, blocks_wide * bc3.block_size, texture.block_height_gobs);
        if (block_offset + bc3.block_size > data.len) return error.InvalidData;
        const decoded = bc3.decodeBlock(data[block_offset..][0..bc3.block_size]);
        for (0..4) |texel_y| for (0..4) |texel_x| {
            const x = block_x * 4 + texel_x;
            const y = block_y * 4 + texel_y;
            if (x >= width or y >= height) continue;
            texels[y * width + x] = decoded.texels[texel_y * 4 + texel_x];
            alpha[y * width + x] = decoded.alphas[texel_y * 4 + texel_x];
        };
    };
    return .{ .width = width, .height = height, .texels = texels, .alpha = alpha };
}

/// Level 0 of ASTC texture `texture` (in BNTX file `data`) as a picture.
fn decodeAstcLevelZero(allocator: Allocator, data: []const u8, texture: bntx.Texture) (bntx.BntxError || error{OutOfMemory})!Picture {
    const footprint = bntx.astcFootprint(texture.format) orelse return error.InvalidData;
    const footprint_width: usize = footprint[0];
    const footprint_height: usize = footprint[1];
    const width: usize = texture.width;
    const height: usize = texture.height;
    const blocks_wide = (width + footprint_width - 1) / footprint_width;
    const blocks_high = (height + footprint_height - 1) / footprint_height;
    const texels = try allocator.alloc([3]u8, width * height);
    var block_texels: [astc.max_footprint_texels]astc.Rgba = undefined;
    for (0..blocks_high) |block_y| for (0..blocks_wide) |block_x| {
        const block_offset = texture.data_offset + bntx.blockLinearByteOffset(block_x * astc.block_size, block_y, blocks_wide * astc.block_size, texture.block_height_gobs);
        if (block_offset + astc.block_size > data.len) return error.InvalidData;
        astc.decodeBlockOfFootprint(data[block_offset..][0..astc.block_size], footprint[0], footprint[1], &block_texels);
        for (0..footprint_height) |texel_y| for (0..footprint_width) |texel_x| {
            const x = block_x * footprint_width + texel_x;
            const y = block_y * footprint_height + texel_y;
            if (x >= width or y >= height) continue;
            const texel = block_texels[texel_y * footprint_width + texel_x];
            texels[y * width + x] = .{ texel.r, texel.g, texel.b };
        };
    };
    return .{ .width = width, .height = height, .texels = texels };
}

/// The median of values put into 1024 equal bins between `lowest` and `highest`.
const MedianBins = struct {
    const bin_count = 1024;
    lowest: f32,
    highest: f32,
    counts: [bin_count]u32 = @splat(0),
    total: u64 = 0,

    fn add(self: *MedianBins, value: f32) void {
        const position = (value - self.lowest) / (self.highest - self.lowest) * bin_count;
        const bin: usize = @intFromFloat(std.math.clamp(position, 0, bin_count - 1));
        self.counts[bin] += 1;
        self.total += 1;
    }

    fn median(self: *const MedianBins) f32 {
        var seen: u64 = 0;
        for (self.counts, 0..) |count, bin| {
            seen += count;
            if (2 * seen >= self.total) return self.lowest + (@as(f32, @floatFromInt(bin)) + 0.5) / bin_count * (self.highest - self.lowest);
        }
        return (self.lowest + self.highest) / 2;
    }
};

/// A part's typical texel: the median hue, saturation and brightness of the texels that are clearly that part.
pub fn typicalFabricTexel(picture: Picture, part: *const FabricPart) Hsv {
    var hue_differences = MedianBins{ .lowest = -180, .highest = 180 };
    var saturations = MedianBins{ .lowest = 0, .highest = 1 };
    var brightnesses = MedianBins{ .lowest = 0, .highest = 1 };
    for (picture.texels, 0..) |texel, texel_index| {
        if (picture.isTransparent(texel_index)) continue;
        const texel_hsv = hsvFromUnitRgb(unitOf(texel[0]), unitOf(texel[1]), unitOf(texel[2]));
        if (fabricShare(texel_hsv, part) < typical_fabric_share) continue;
        hue_differences.add(hueDifference(texel_hsv.hue, part.fabric_hue));
        saturations.add(texel_hsv.saturation);
        brightnesses.add(texel_hsv.brightness);
    }
    if (hue_differences.total == 0) return .{ .hue = part.fabric_hue, .saturation = 0.25, .brightness = 0.25 };
    return .{
        .hue = @mod(part.fabric_hue + hue_differences.median(), 360.0),
        .saturation = saturations.median(),
        .brightness = brightnesses.median(),
    };
}

fn unitOf(channel: u8) f32 {
    return @as(f32, @floatFromInt(channel)) / 255.0;
}

fn byteOf(unit: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(unit, 0, 1) * 255.0));
}

/// Each part's chosen swatch color, index for index with a texture's `parts` (null: the part keeps its color).
pub const ChosenPartColors = [max_fabric_parts]?cosmetics_mod.Rgb;

/// Recolors `picture` in place: each part of `tunic` toward its chosen color. Every part's share of a texel is
/// found from the texel's own color (before any part changed it), so one part's new color never makes a texel
/// count as another part; where two parts' fades overlap, the texel mixes both new colors.
pub fn recolorPicture(picture: Picture, tunic: *const TunicTexture, chosen_colors: ChosenPartColors) void {
    var recolorings: [max_fabric_parts]?Recoloring = @splat(null);
    for (tunic.parts, 0..) |*part, part_index| {
        const chosen = chosen_colors[part_index] orelse continue;
        recolorings[part_index] = .{
            .typical = typicalFabricTexel(picture, part),
            .target = textureTargetOfSwatch(chosen, part.display_brightness),
            .keeps_only_brightness = part.whole_texture,
        };
    }
    for (picture.texels, 0..) |*texel, texel_index| {
        if (picture.isTransparent(texel_index)) continue;
        const unit = [3]f32{ unitOf(texel[0]), unitOf(texel[1]), unitOf(texel[2]) };
        const texel_hsv = hsvFromUnitRgb(unit[0], unit[1], unit[2]);
        var shares_sum: f32 = 0;
        var recolored_sum: [3]f32 = .{ 0, 0, 0 };
        for (tunic.parts, 0..) |*part, part_index| {
            const recoloring = recolorings[part_index] orelse continue;
            const share = fabricShare(texel_hsv, part);
            if (share <= 0) continue;
            const recolored = recoloring.recolorTexel(unit, texel_hsv, 1);
            for (0..3) |channel| recolored_sum[channel] += recolored[channel] * share;
            shares_sum += share;
        }
        if (shares_sum <= 0) continue;
        // overlapping parts' shares can add past 1: then the texel is all new color, split between them
        const scale: f32 = if (shares_sum > 1) 1 / shares_sum else 1;
        const kept_share = 1 - @min(shares_sum, 1);
        var mixed: [3]f32 = undefined;
        for (0..3) |channel| mixed[channel] = unit[channel] * kept_share + recolored_sum[channel] * scale;
        texel.* = .{ byteOf(mixed[0]), byteOf(mixed[1]), byteOf(mixed[2]) };
    }
}

/// `picture` as one mip level, BC3 when it has alpha values and BC1 otherwise: block linear with one-GOB blocks,
/// padded to whole GOBs.
fn encodeLevel(allocator: Allocator, picture: Picture) error{OutOfMemory}![]u8 {
    const encoded_block_size: usize = if (picture.alpha != null) bc3.block_size else bc1.block_size;
    const blocks_wide = (picture.width + 3) / 4;
    const blocks_high = (picture.height + 3) / 4;
    const width_bytes = blocks_wide * encoded_block_size;
    const level = try allocator.alloc(u8, bntx.levelSizeWithOneGobBlocks(width_bytes, blocks_high));
    @memset(level, 0);
    var block_texels: [bc1.texels_per_block]bc1.Rgb8 = undefined;
    var block_alphas: [bc1.texels_per_block]u8 = undefined;
    for (0..blocks_high) |block_y| for (0..blocks_wide) |block_x| {
        var transparent_texels: u16 = 0;
        for (0..4) |texel_y| for (0..4) |texel_x| {
            // past the edge of a small level: the edge texel again
            const x = @min(block_x * 4 + texel_x, picture.width - 1);
            const y = @min(block_y * 4 + texel_y, picture.height - 1);
            const texel_index = texel_y * 4 + texel_x;
            block_texels[texel_index] = picture.texels[y * picture.width + x];
            if (picture.alpha) |alpha| block_alphas[texel_index] = alpha[y * picture.width + x];
            if (picture.isTransparent(y * picture.width + x)) transparent_texels |= @as(u16, 1) << @intCast(texel_index);
        };
        const offset = bntx.blockLinearByteOffset(block_x * encoded_block_size, block_y, width_bytes, 1);
        if (picture.alpha != null) {
            const block = bc3.encodeBlock(&block_texels, &block_alphas);
            @memcpy(level[offset..][0..bc3.block_size], &block);
        } else {
            const block = if (transparent_texels != 0) bc1.encodeBlockWithTransparency(&block_texels, transparent_texels) else bc1.encodeBlock(&block_texels);
            @memcpy(level[offset..][0..bc1.block_size], &block);
        }
    };
    return level;
}

/// The BNTX file `original` (one of `tunic_textures`, unpacked) with its parts recolored toward `chosen_colors`,
/// as BC1 (BC3 when it has alpha).
pub fn recolorTunicTexture(allocator: Allocator, original: []const u8, tunic: *const TunicTexture, chosen_colors: ChosenPartColors) (bntx.BntxError || error{OutOfMemory})![]u8 {
    const texture = try bntx.textureAt(original, 0);
    // most of the game's textures are ASTC; a few are BC1 (the adult's threading) or BC3 (the cloth tiles)
    var picture = switch (texture.format) {
        bntx.format_bc1_srgb => try decodeBc1LevelZero(allocator, original, texture),
        bntx.format_bc3_srgb => try decodeBc3LevelZero(allocator, original, texture),
        else => try decodeAstcLevelZero(allocator, original, texture),
    };
    recolorPicture(picture, tunic, chosen_colors);
    const level_images = try allocator.alloc([]const u8, texture.mip_count);
    for (level_images, 0..) |*level_image, level| {
        if (level > 0) picture = try picture.halved(allocator);
        level_image.* = try encodeLevel(allocator, picture);
    }
    const new_format = if (picture.alpha != null) bntx.format_bc3_srgb else bntx.format_bc1_srgb;
    const rebuilt = try bntx.rebuildWithImage(allocator, original, new_format, level_images);
    if (tunic.copy) |copy| {
        // the copy's texture is named like its file (the same length: nothing else moves)
        if (renameInPlace(rebuilt, copy.game_texture_name, copy.copy_texture_name) == 0) return error.InvalidData;
    }
    return rebuilt;
}

/// Overwrites every `old_name` in `data` with `new_name` (the same length); returns how many there were.
fn renameInPlace(data: []u8, old_name: []const u8, new_name: []const u8) usize {
    std.debug.assert(old_name.len == new_name.len);
    var count: usize = 0;
    var search_from: usize = 0;
    while (std.mem.indexOfPos(u8, data, search_from, old_name)) |found| {
        @memcpy(data[found..][0..new_name.len], new_name);
        search_from = found + new_name.len;
        count += 1;
    }
    return count;
}

// ------------------------------------------------------------------------------------------------- the patch

/// One texture's work on a worker thread.
const RecolorJob = struct {
    tunic: *const TunicTexture,
    chosen_colors: ChosenPartColors,
    original: []const u8,
    /// the job's own memory (page-backed, so threads never share an allocator's state)
    arena: std.heap.ArenaAllocator,
    result: ?[]u8 = null,
    failed: bool = false,
};

const RecolorQueue = struct {
    jobs: []RecolorJob,
    next_job: std.atomic.Value(usize) = .init(0),

    fn work(self: *RecolorQueue) void {
        while (true) {
            const job_index = self.next_job.fetchAdd(1, .monotonic);
            if (job_index >= self.jobs.len) return;
            const job = &self.jobs[job_index];
            job.result = recolorTunicTexture(job.arena.allocator(), job.original, job.tunic, job.chosen_colors) catch {
                job.failed = true;
                continue;
            };
        }
    }
};

/// Recolors the texture of every tunic with a chosen color. Only warns (never fails the seed): a texture that
/// can't be read keeps the game's colors.
pub fn patchTunicColors(patches: *patchset.PatchSet, restbl: *restbl_mod.Restbl, cosmetics: *const Cosmetics, progress: *Progress) PatchError!void {
    if (!cosmetics.changesTunicColors()) return;
    const allocator = patches.allocator;
    var jobs: std.ArrayList(RecolorJob) = .empty;
    defer {
        for (jobs.items) |*job| job.arena.deinit();
        jobs.deinit(allocator);
    }
    for (&tunic_textures) |*tunic| {
        var chosen_colors: ChosenPartColors = @splat(null);
        var any_chosen = false;
        for (tunic.parts, 0..) |part, part_index| {
            chosen_colors[part_index] = cosmetics.chosenColor(part.option);
            if (chosen_colors[part_index] != null) any_chosen = true;
        }
        if (!any_chosen) continue;
        if (!patches.world.files.exists(tunic.file)) {
            progress.log("warning: tunic colors: {s} is not in the game; that part keeps its color", .{tunic.file});
            continue;
        }
        const original = try patches.read(tunic.file);
        jobs.append(allocator, .{
            .tunic = tunic,
            .chosen_colors = chosen_colors,
            .original = original.data,
            .arena = std.heap.ArenaAllocator.init(std.heap.page_allocator),
        }) catch return error.OutOfMemory;
    }
    if (jobs.items.len == 0) return;

    var queue = RecolorQueue{ .jobs = jobs.items };
    const extra_thread_count = @min(threads.targetThreadCount(), jobs.items.len) -| 1;
    var worker_threads: [tunic_textures.len]std.Thread = undefined;
    var started: usize = 0;
    while (started < extra_thread_count) : (started += 1) {
        worker_threads[started] = std.Thread.spawn(.{}, RecolorQueue.work, .{&queue}) catch break;
    }
    queue.work();
    for (worker_threads[0..started]) |worker_thread| worker_thread.join();

    var textures_recolored: usize = 0;
    for (jobs.items) |*job| {
        const recolored = job.result orelse {
            progress.log("warning: tunic colors: {s} isn't laid out as expected; that part keeps its color", .{job.tunic.file});
            continue;
        };
        const original = try patches.read(job.tunic.file);
        if (job.tunic.copy) |copy| {
            if (!try emitLinksCopy(patches, restbl, copy, job.tunic.file, original, recolored, progress)) continue;
        } else {
            try patches.emitZs(job.tunic.file, original, recolored);
        }
        textures_recolored += 1;
    }
    progress.log("Cosmetics: tunic colors changed ({d} textures)", .{textures_recolored});
}

/// Writes `recolored` as Link's own copy of a shared texture and points Link's models at it. Returns false (with a
/// warning, nothing written) when a model doesn't name the texture as expected.
fn emitLinksCopy(patches: *patchset.PatchSet, restbl: *restbl_mod.Restbl, copy: TextureCopy, game_file: []const u8, original: patchset.Latest, recolored: []const u8, progress: *Progress) PatchError!bool {
    // the size table entry first: a path whose entry (or entry checksum) is taken can't be added safely
    const size_key_of = struct {
        fn key(rel: []const u8) []const u8 {
            return if (std.mem.endsWith(u8, rel, ".zs")) rel[0 .. rel.len - 3] else rel;
        }
    }.key;
    if (restbl.crcTaken(size_key_of(copy.copy_file))) {
        progress.log("warning: tunic colors: {s} can't get a size table entry; that part keeps its color", .{copy.copy_file});
        return false;
    }
    // every Link model naming the texture gets the copy's name (each names it once)
    var renamed_models: [link_models.len]?[]u8 = @splat(null);
    var originals: [link_models.len]patchset.Latest = undefined;
    for (link_models, 0..) |model_file, model_index| {
        if (!patches.world.files.exists(model_file)) continue;
        const model = try patches.read(model_file);
        if (std.mem.indexOf(u8, model.data, copy.game_texture_name) == null) continue;
        const renamed = patches.allocator.dupe(u8, model.data) catch return error.OutOfMemory;
        if (renameInPlace(renamed, copy.game_texture_name, copy.copy_texture_name) != 1) {
            progress.log("warning: tunic colors: {s} names {s} more than once; that part keeps its color", .{ model_file, copy.game_texture_name });
            return false;
        }
        renamed_models[model_index] = renamed;
        originals[model_index] = model;
    }
    for (renamed_models, 0..) |maybe_renamed, model_index| {
        const renamed = maybe_renamed orelse continue;
        try patches.emitZs(link_models[model_index], originals[model_index], renamed);
    }
    // the copy's entry: the game tile's (when it has one; the writer adds however much the copy grew)
    if (restbl.get(size_key_of(game_file))) |game_size| {
        restbl.set(size_key_of(copy.copy_file), game_size) catch return error.OutOfMemory;
    }
    // a new file: its "original" is the game's tile, so the writer's size table step sees how much it grew
    try patches.emit(copy.copy_file, original.data, recolored, original.dictionary, true);
    return true;
}

// ------------------------------------------------------------------------------------------------------ tests

test "hue, saturation and brightness of a few colors" {
    const green = hsvFromUnitRgb(0, 1, 0);
    try std.testing.expectApproxEqAbs(@as(f32, 120), green.hue, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 1), green.saturation, 0.01);
    const grey = hsvFromUnitRgb(0.5, 0.5, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), grey.saturation, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), grey.brightness, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, -20), hueDifference(350, 10), 0.01);
}

fn partOfOption(option: ColorOptionKey) ?*const FabricPart {
    for (&tunic_textures) |*tunic| for (tunic.parts) |*part| {
        if (part.option == option) return part;
    };
    return null;
}

test "the Goron Tunic's red is fabric and its gold trim isn't" {
    const goron = partOfOption(.goron_tunic) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(f32, 1), fabricShare(.{ .hue = 355, .saturation = 0.3, .brightness = 0.2 }, goron));
    try std.testing.expectEqual(@as(f32, 0), fabricShare(.{ .hue = 35, .saturation = 0.5, .brightness = 0.6 }, goron));
    // nearly grey: little share whatever its hue
    try std.testing.expect(fabricShare(.{ .hue = 350, .saturation = 0.02, .brightness = 0.5 }, goron) < 0.2);
}

test "the Goron cloth's gold trim is its threading part, not its red cloth" {
    const cloth = partOfOption(.goron_tunic_cloth) orelse return error.TestUnexpectedResult;
    const threading = partOfOption(.goron_tunic_threading) orelse return error.TestUnexpectedResult;
    const gold = Hsv{ .hue = 37, .saturation = 0.49, .brightness = 0.54 };
    const red = Hsv{ .hue = 357, .saturation = 0.6, .brightness = 0.4 };
    try std.testing.expectEqual(@as(f32, 1), fabricShare(gold, threading));
    try std.testing.expectEqual(@as(f32, 0), fabricShare(gold, cloth));
    try std.testing.expectEqual(@as(f32, 1), fabricShare(red, cloth));
    try std.testing.expectEqual(@as(f32, 0), fabricShare(red, threading));
}

test "a texture's part left at the game color keeps its texels" {
    const allocator = std.testing.allocator;
    const goron_cloth = for (&tunic_textures) |*tunic| {
        if (tunic.parts.len == 2) break tunic;
    } else return error.TestUnexpectedResult;
    // a red texel and a gold one; only the gold (threading) part gets a color
    const red_texel = [3]u8{ 140, 30, 35 };
    const gold_texel = [3]u8{ 138, 112, 71 };
    const texels = try allocator.dupe([3]u8, &.{ red_texel, gold_texel });
    defer allocator.free(texels);
    const picture = Picture{ .width = 2, .height = 1, .texels = texels };
    var chosen_colors: ChosenPartColors = @splat(null);
    chosen_colors[1] = .{ .red = 60, .green = 90, .blue = 220 };
    recolorPicture(picture, goron_cloth, chosen_colors);
    try std.testing.expectEqual(red_texel, picture.texels[0]);
    try std.testing.expect(picture.texels[1][2] > picture.texels[1][0]);
}

test "the typical fabric texel becomes the chosen color, halved for the texture" {
    const typical = Hsv{ .hue = 96, .saturation = 0.26, .brightness = 0.24 };
    const chosen = cosmetics_mod.Rgb{ .red = 200, .green = 40, .blue = 40 };
    const recoloring = Recoloring{ .typical = typical, .target = textureTargetOfSwatch(chosen, display_brightness) };
    const typical_rgb = cosmetics_mod.unitRgbFromHsv(typical.hue, typical.saturation, typical.brightness);
    const recolored = recoloring.recolorTexel(typical_rgb, typical, 1);
    const expected = chosen.toUnitFloats();
    for (recolored, expected) |got, wanted| try std.testing.expectApproxEqAbs(wanted / display_brightness, got, 0.01);
}

test "a halved picture keeps a see-through texel only where most of the 2x2 is" {
    const allocator = std.testing.allocator;
    var texels = [_][3]u8{ .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 200, 100, 0 } };
    var transparent = [_]bool{ true, true, true, false };
    const picture = Picture{ .width = 2, .height = 2, .texels = &texels, .transparent = &transparent };
    const half = try picture.halved(allocator);
    defer allocator.free(half.texels);
    defer allocator.free(half.transparent.?);
    try std.testing.expect(half.isTransparent(0));
    // its color is the solid texel's, not darkened by the see-through ones
    try std.testing.expectEqual(@as(u8, 200), half.texels[0][0]);
}

test "a halved picture averages each 2x2 and stops at 1x1" {
    const allocator = std.testing.allocator;
    var texels = [_][3]u8{ .{ 0, 0, 0 }, .{ 100, 100, 100 }, .{ 200, 200, 200 }, .{ 100, 100, 100 } };
    const picture = Picture{ .width = 2, .height = 2, .texels = &texels };
    const half = try picture.halved(allocator);
    defer allocator.free(half.texels);
    try std.testing.expectEqual(@as(usize, 1), half.width);
    try std.testing.expectEqual(@as(u8, 100), half.texels[0][0]);
    const still_one = try half.halved(allocator);
    defer allocator.free(still_one.texels);
    try std.testing.expectEqual(@as(usize, 1), still_one.width);
}

test "Link's texture copies have names as long as the game's" {
    for (tunic_textures) |tunic| {
        const copy = tunic.copy orelse continue;
        try std.testing.expectEqual(copy.game_texture_name.len, copy.copy_texture_name.len);
    }
}

test {
    _ = bc1;
    _ = bc3;
}
