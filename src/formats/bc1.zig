//! BC1 (DXT1) texture blocks: 4x4 texels in 8 bytes, written for recolored textures (the tunics,
//! generator/tunic_colors.zig).
//!
//! Why BC1: the game's own textures are ASTC, and this project only reads ASTC. BC1 is simple to write well, the
//! game takes it (BNTX format 0x1a06, BC1 sRGB: the Playable Linkle mod ships Link's tunic textures this way), and
//! at 8 bytes a block it is about the size of the game's ASTC 8x8.
//!
//! A block: two RGB565 colors (little-endian u16 each), then 16 two-bit indices (u32, texel 0 in the lowest bits,
//! row by row). With color 0 > color 1 the four palette colors are c0, c1, (2*c0 + c1)/3 and (c0 + 2*c1)/3. With
//! color 0 <= color 1 (the three-color mode) they are c0, c1, (c0 + c1)/2 and transparent. Blocks without
//! transparent texels are written in the four-color mode (`encodeBlock`); blocks with some in the three-color mode
//! (`encodeBlockWithTransparency`: the game's adult Kokiri Tunic cloth has see-through cut-outs).
//!
//! How the two colors are chosen: the line through the block's colors that spreads them most (the principal axis
//! of their covariance, by power iteration), its two ends pulled in by 1/16 of the range (so the end colors aren't
//! wasted on a single outlier), rounded to RGB565. Each texel then takes the nearest of the four palette colors.

const std = @import("std");

pub const block_size = 8;
pub const block_texels = 4;
pub const texels_per_block = block_texels * block_texels;

/// One texel's red, green and blue (0-255).
pub const Rgb8 = [3]u8;

/// Encodes 16 texels (row by row) into one BC1 block.
pub fn encodeBlock(texels: *const [texels_per_block]Rgb8) [block_size]u8 {
    const endpoints = endpointColors(texels, 0);
    var packed_first = endpoints[0];
    var packed_second = endpoints[1];
    if (packed_first < packed_second) std.mem.swap(u16, &packed_first, &packed_second);

    var block: [block_size]u8 = undefined;
    std.mem.writeInt(u16, block[0..2], packed_first, .little);
    std.mem.writeInt(u16, block[2..4], packed_second, .little);
    var indices: u32 = 0;
    // why equal colors are special: with color 0 == color 1 the block is in its three-color mode; every texel then
    // takes index 0, which is that one color in both modes
    if (packed_first != packed_second) {
        const palette = fourColorPalette(packed_first, packed_second);
        for (texels, 0..) |texel, texel_index| {
            indices |= nearestPaletteIndex(texel, &palette) << @intCast(2 * texel_index);
        }
    }
    std.mem.writeInt(u32, block[4..8], indices, .little);
    return block;
}

/// Encodes 16 texels (row by row) into one BC1 block in the three-color mode: the texels whose bit is set in
/// `transparent_texels` (bit 0: texel 0) become transparent, the others take the nearest of the three colors.
pub fn encodeBlockWithTransparency(texels: *const [texels_per_block]Rgb8, transparent_texels: u16) [block_size]u8 {
    var block: [block_size]u8 = undefined;
    if (transparent_texels == 0xFFFF) {
        // all transparent: any colors, every index 3
        std.mem.writeInt(u16, block[0..2], 0, .little);
        std.mem.writeInt(u16, block[2..4], 0, .little);
        std.mem.writeInt(u32, block[4..8], 0xFFFF_FFFF, .little);
        return block;
    }
    const endpoints = endpointColors(texels, transparent_texels);
    var packed_first = endpoints[0];
    var packed_second = endpoints[1];
    // the three-color mode is color 0 <= color 1
    if (packed_first > packed_second) std.mem.swap(u16, &packed_first, &packed_second);
    const palette = threeColorPalette(packed_first, packed_second);
    var indices: u32 = 0;
    for (texels, 0..) |texel, texel_index| {
        const is_transparent = (transparent_texels >> @intCast(texel_index)) & 1 != 0;
        const index: u32 = if (is_transparent) 3 else nearestPaletteIndex(texel, palette[0..3]);
        indices |= index << @intCast(2 * texel_index);
    }
    std.mem.writeInt(u16, block[0..2], packed_first, .little);
    std.mem.writeInt(u16, block[2..4], packed_second, .little);
    std.mem.writeInt(u32, block[4..8], indices, .little);
    return block;
}

/// The texels of a block that are transparent (bit 0: texel 0): index 3 of a three-color-mode block.
pub fn transparentTexels(block: *const [block_size]u8) u16 {
    const packed_first = std.mem.readInt(u16, block[0..2], .little);
    const packed_second = std.mem.readInt(u16, block[2..4], .little);
    if (packed_first > packed_second) return 0;
    const indices = std.mem.readInt(u32, block[4..8], .little);
    var transparent: u16 = 0;
    for (0..texels_per_block) |texel_index| {
        if ((indices >> @intCast(2 * texel_index)) & 3 == 3) transparent |= @as(u16, 1) << @intCast(texel_index);
    }
    return transparent;
}

fn nearestPaletteIndex(texel: Rgb8, palette: []const Rgb8) u32 {
    var best_index: u32 = 0;
    var best_distance: u32 = std.math.maxInt(u32);
    for (palette, 0..) |palette_color, palette_index| {
        var distance: u32 = 0;
        for (0..3) |channel| {
            const difference = @as(i32, texel[channel]) - @as(i32, palette_color[channel]);
            distance += @intCast(difference * difference);
        }
        if (distance < best_distance) {
            best_distance = distance;
            best_index = @intCast(palette_index);
        }
    }
    return best_index;
}

/// The block's two end colors (RGB565, in no particular order), from its texels whose bit is clear in
/// `skipped_texels` (at least one must be).
fn endpointColors(texels: *const [texels_per_block]Rgb8, skipped_texels: u16) [2]u16 {
    // the mean and the covariance of the block's colors
    var mean: [3]f32 = .{ 0, 0, 0 };
    var used_count: f32 = 0;
    for (texels, 0..) |texel, texel_index| {
        if ((skipped_texels >> @intCast(texel_index)) & 1 != 0) continue;
        for (0..3) |channel| mean[channel] += @floatFromInt(texel[channel]);
        used_count += 1;
    }
    for (&mean) |*channel_mean| channel_mean.* /= used_count;
    var covariance: [3][3]f32 = .{ .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 } };
    for (texels, 0..) |texel, texel_index| {
        if ((skipped_texels >> @intCast(texel_index)) & 1 != 0) continue;
        var centered: [3]f32 = undefined;
        for (0..3) |channel| centered[channel] = @as(f32, @floatFromInt(texel[channel])) - mean[channel];
        for (0..3) |row| for (0..3) |column| {
            covariance[row][column] += centered[row] * centered[column];
        };
    }
    // the principal axis: a few rounds of power iteration (starting along grey, which a block's spread rarely
    // stands at right angles to)
    var axis: [3]f32 = .{ 1, 1, 1 };
    for (0..8) |_| {
        var next: [3]f32 = .{ 0, 0, 0 };
        for (0..3) |row| for (0..3) |column| {
            next[row] += covariance[row][column] * axis[column];
        };
        const length = @sqrt(next[0] * next[0] + next[1] * next[1] + next[2] * next[2]);
        // a flat block (one color): any axis does
        if (length < 1e-6) break;
        for (0..3) |channel| axis[channel] = next[channel] / length;
    }
    var lowest: f32 = std.math.inf(f32);
    var highest: f32 = -std.math.inf(f32);
    for (texels, 0..) |texel, texel_index| {
        if ((skipped_texels >> @intCast(texel_index)) & 1 != 0) continue;
        var projection: f32 = 0;
        for (0..3) |channel| projection += (@as(f32, @floatFromInt(texel[channel])) - mean[channel]) * axis[channel];
        lowest = @min(lowest, projection);
        highest = @max(highest, projection);
    }
    const inset = (highest - lowest) / 16;
    var color_high: [3]f32 = undefined;
    var color_low: [3]f32 = undefined;
    for (0..3) |channel| {
        color_high[channel] = mean[channel] + (highest - inset) * axis[channel];
        color_low[channel] = mean[channel] + (lowest + inset) * axis[channel];
    }
    return .{ packRgb565(color_high), packRgb565(color_low) };
}

/// Decodes a block read in the four-color mode whatever the order of its colors (BC3's color block).
pub fn decodeBlockFourColor(block: *const [block_size]u8) [texels_per_block]Rgb8 {
    const palette = fourColorPalette(std.mem.readInt(u16, block[0..2], .little), std.mem.readInt(u16, block[2..4], .little));
    const indices = std.mem.readInt(u32, block[4..8], .little);
    var texels: [texels_per_block]Rgb8 = undefined;
    for (&texels, 0..) |*texel, texel_index| texel.* = palette[(indices >> @intCast(2 * texel_index)) & 3];
    return texels;
}

/// Decodes one BC1 block into its 16 texels (row by row; three-color mode's fourth color is black).
pub fn decodeBlock(block: *const [block_size]u8) [texels_per_block]Rgb8 {
    const packed_first = std.mem.readInt(u16, block[0..2], .little);
    const packed_second = std.mem.readInt(u16, block[2..4], .little);
    const indices = std.mem.readInt(u32, block[4..8], .little);
    const palette = if (packed_first > packed_second) fourColorPalette(packed_first, packed_second) else threeColorPalette(packed_first, packed_second);
    var texels: [texels_per_block]Rgb8 = undefined;
    for (&texels, 0..) |*texel, texel_index| texel.* = palette[(indices >> @intCast(2 * texel_index)) & 3];
    return texels;
}

fn fourColorPalette(packed_first: u16, packed_second: u16) [4]Rgb8 {
    const first = unpackRgb565(packed_first);
    const second = unpackRgb565(packed_second);
    var palette: [4]Rgb8 = .{ first, second, undefined, undefined };
    for (0..3) |channel| {
        palette[2][channel] = @intCast((2 * @as(u32, first[channel]) + second[channel] + 1) / 3);
        palette[3][channel] = @intCast((@as(u32, first[channel]) + 2 * @as(u32, second[channel]) + 1) / 3);
    }
    return palette;
}

/// The three-color mode's palette; its fourth entry (transparent) is black.
fn threeColorPalette(packed_first: u16, packed_second: u16) [4]Rgb8 {
    const first = unpackRgb565(packed_first);
    const second = unpackRgb565(packed_second);
    var middle: Rgb8 = undefined;
    for (0..3) |channel| middle[channel] = @intCast((@as(u32, first[channel]) + second[channel]) / 2);
    return .{ first, second, middle, .{ 0, 0, 0 } };
}

fn packRgb565(color: [3]f32) u16 {
    const red: u16 = @intFromFloat(@round(std.math.clamp(color[0], 0, 255) * 31.0 / 255.0));
    const green: u16 = @intFromFloat(@round(std.math.clamp(color[1], 0, 255) * 63.0 / 255.0));
    const blue: u16 = @intFromFloat(@round(std.math.clamp(color[2], 0, 255) * 31.0 / 255.0));
    return red << 11 | green << 5 | blue;
}

fn unpackRgb565(packed_color: u16) Rgb8 {
    const red: u32 = (packed_color >> 11) & 31;
    const green: u32 = (packed_color >> 5) & 63;
    const blue: u32 = packed_color & 31;
    return .{ @intCast((red << 3) | (red >> 2)), @intCast((green << 2) | (green >> 4)), @intCast((blue << 3) | (blue >> 2)) };
}

test "a one-color block comes back as that color (within RGB565's steps)" {
    const color = Rgb8{ 200, 60, 30 };
    const texels: [texels_per_block]Rgb8 = @splat(color);
    const decoded = decodeBlock(&encodeBlock(&texels));
    for (decoded) |texel| for (0..3) |channel| {
        try std.testing.expect(@abs(@as(i32, texel[channel]) - @as(i32, color[channel])) <= 4);
    };
}

test "a two-color block keeps both colors close and each texel on its own side" {
    var texels: [texels_per_block]Rgb8 = undefined;
    for (&texels, 0..) |*texel, texel_index| texel.* = if (texel_index % 2 == 0) .{ 20, 40, 200 } else .{ 220, 200, 30 };
    const decoded = decodeBlock(&encodeBlock(&texels));
    for (decoded, texels) |got, wanted| for (0..3) |channel| {
        // the ends are pulled in by 1/16 of the range, so up to about 15 off on a 200-wide spread
        try std.testing.expect(@abs(@as(i32, got[channel]) - @as(i32, wanted[channel])) <= 20);
    };
}

test "a block with transparent texels keeps them transparent and the others close" {
    var texels: [texels_per_block]Rgb8 = undefined;
    for (&texels, 0..) |*texel, texel_index| texel.* = if (texel_index % 2 == 0) .{ 40, 120, 40 } else .{ 90, 160, 60 };
    const transparent: u16 = 0b1000_0000_0000_0011;
    const block = encodeBlockWithTransparency(&texels, transparent);
    try std.testing.expectEqual(transparent, transparentTexels(&block));
    const decoded = decodeBlock(&block);
    for (decoded, texels, 0..) |got, wanted, texel_index| {
        if ((transparent >> @intCast(texel_index)) & 1 != 0) continue;
        for (0..3) |channel| try std.testing.expect(@abs(@as(i32, got[channel]) - @as(i32, wanted[channel])) <= 20);
    }
    // a four-color block has none
    try std.testing.expectEqual(@as(u16, 0), transparentTexels(&encodeBlock(&texels)));
}
