//! BC3 (DXT5) texture blocks: 4x4 texels in 16 bytes, an alpha block then a BC1 color block. Read and written for
//! recolored textures that keep an alpha channel (the Kokiri Tunic's cloth tiles, generator/tunic_colors.zig).
//!
//! The alpha block: two 8-bit end values, then 16 three-bit indices (48 bits, texel 0 in the lowest bits). With
//! alpha 0 > alpha 1 the eight values are the two ends and six steps between them; otherwise the two ends, four
//! steps between them, 0 and 255. The color block is a BC1 block always read in its four-color mode, whatever the
//! order of its two colors.
//!
//! The alpha encoder writes the eight-value mode between the block's lowest and highest alpha, each texel taking
//! the nearest of the eight (at most 1/14 of the block's alpha range off).

const std = @import("std");
const bc1 = @import("bc1.zig");

pub const block_size = 16;
pub const texels_per_block = bc1.texels_per_block;
const alpha_block_size = 8;

/// One block's texels: red, green and blue, and alpha.
pub const DecodedBlock = struct {
    texels: [texels_per_block]bc1.Rgb8,
    alphas: [texels_per_block]u8,
};

/// Encodes 16 texels and their alpha values (row by row) into one BC3 block.
pub fn encodeBlock(texels: *const [texels_per_block]bc1.Rgb8, alphas: *const [texels_per_block]u8) [block_size]u8 {
    var block: [block_size]u8 = undefined;
    block[0..alpha_block_size].* = encodeAlphaBlock(alphas);
    block[alpha_block_size..].* = bc1.encodeBlock(texels);
    return block;
}

pub fn decodeBlock(block: *const [block_size]u8) DecodedBlock {
    return .{
        .texels = bc1.decodeBlockFourColor(block[alpha_block_size..]),
        .alphas = decodeAlphaBlock(block[0..alpha_block_size]),
    };
}

fn encodeAlphaBlock(alphas: *const [texels_per_block]u8) [alpha_block_size]u8 {
    var highest: u8 = 0;
    var lowest: u8 = 255;
    for (alphas) |alpha| {
        highest = @max(highest, alpha);
        lowest = @min(lowest, alpha);
    }
    var block: [alpha_block_size]u8 = @splat(0);
    block[0] = highest;
    block[1] = lowest;
    // why equal ends are special: with alpha 0 == alpha 1 the block is in its six-value mode; every texel then
    // takes index 0, which is that one value in both modes
    if (highest != lowest) {
        const palette = alphaPalette(highest, lowest);
        var indices: u64 = 0;
        for (alphas, 0..) |alpha, texel_index| {
            var best_index: u64 = 0;
            var best_distance: u32 = std.math.maxInt(u32);
            for (palette, 0..) |palette_alpha, palette_index| {
                const distance = @abs(@as(i32, alpha) - @as(i32, palette_alpha));
                if (distance < best_distance) {
                    best_distance = distance;
                    best_index = palette_index;
                }
            }
            indices |= best_index << @intCast(3 * texel_index);
        }
        std.mem.writeInt(u48, block[2..8], @intCast(indices), .little);
    }
    return block;
}

fn decodeAlphaBlock(block: *const [alpha_block_size]u8) [texels_per_block]u8 {
    const palette = alphaPalette(block[0], block[1]);
    const indices = std.mem.readInt(u48, block[2..8], .little);
    var alphas: [texels_per_block]u8 = undefined;
    for (&alphas, 0..) |*alpha, texel_index| alpha.* = palette[@intCast((indices >> @intCast(3 * texel_index)) & 7)];
    return alphas;
}

fn alphaPalette(first: u8, second: u8) [8]u8 {
    var palette: [8]u8 = .{ first, second, 0, 0, 0, 0, 0, 255 };
    const first_wide: u32 = first;
    const second_wide: u32 = second;
    if (first > second) {
        for (1..7) |step| {
            palette[step + 1] = @intCast(((7 - step) * first_wide + step * second_wide + 3) / 7);
        }
    } else {
        for (1..5) |step| {
            palette[step + 1] = @intCast(((5 - step) * first_wide + step * second_wide + 2) / 5);
        }
        palette[6] = 0;
    }
    return palette;
}

test "a block's colors and alpha values come back close" {
    var texels: [texels_per_block]bc1.Rgb8 = undefined;
    var alphas: [texels_per_block]u8 = undefined;
    for (&texels, &alphas, 0..) |*texel, *alpha, texel_index| {
        texel.* = if (texel_index % 2 == 0) .{ 60, 90, 40 } else .{ 80, 120, 50 };
        alpha.* = @intCast(22 + texel_index * 15);
    }
    const decoded = decodeBlock(&encodeBlock(&texels, &alphas));
    for (decoded.texels, texels) |got, wanted| for (0..3) |channel| {
        try std.testing.expect(@abs(@as(i32, got[channel]) - @as(i32, wanted[channel])) <= 8);
    };
    // the range is 225: each value within half a step (225 / 14) of its own
    for (decoded.alphas, alphas) |got, wanted| try std.testing.expect(@abs(@as(i32, got) - @as(i32, wanted)) <= 17);
}

test "a block of one alpha value keeps it" {
    const texels: [texels_per_block]bc1.Rgb8 = @splat(.{ 10, 20, 30 });
    const alphas: [texels_per_block]u8 = @splat(200);
    const decoded = decodeBlock(&encodeBlock(&texels, &alphas));
    for (decoded.alphas) |alpha| try std.testing.expectEqual(@as(u8, 200), alpha);
}
