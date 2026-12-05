//! ASTC 4x4 blocks (128 bits each): telling a fully transparent block apart, and writing a block of one colour, for
//! text drawn into a texture (the title screen's subtitle).
//!
//! From the ASTC specification (Khronos Data Format Specification, ASTC chapter), bits counted from the least
//! significant bit of byte 0:
//! - a void-extent block (one colour for the whole block) has bits 0..8 = 0x1FC; bit 9 clear means LDR, and its colour
//!   is four 16-bit UNORM values R, G, B, A at bits 64..127;
//! - extent coordinates all ones mean the colour has no extent (bits 12..63), and bits 10..11 are reserved and set.
//! Only these one-colour blocks are written: a 2-colour block with per-texel weights (mode 0x042, endpoint mode 12)
//! drawn as the subtitle didn't show in Longshot (test report, 0.8.4), and the game's own empty areas use void-extent
//! blocks, which every decoder reads.
//!
//! `decodeBlock` reads any LDR 4x4 block into its 16 texels (the Checklist tab's item icons, UI/Tex/Icon): the block
//! mode (weight grid, weight range, dual plane), the partitions and their colour endpoint modes, the integer sequence
//! encoding (bits, trits, quints) of the endpoint values and of the weights (stored from the top of the block, bit
//! reversed), their unquantization, the LDR endpoint modes (0, 1, 4, 5, 6, 8, 9, 10, 12, 13), the partition hash, the
//! weight grid's bilinear infill and the 64-step interpolation. HDR endpoint modes and reserved or malformed blocks
//! give the error colour (magenta), as the specification says.

const std = @import("std");

pub const block_size = 16;
pub const block_texels = 4;

const void_extent_marker: u128 = 0x1FC;
const void_extent_marker_mask: u128 = 0x1FF;
const void_extent_hdr_bit: u128 = 1 << 9;
/// bits 10..11 of a void-extent block are reserved and set
const void_extent_reserved_bits: u128 = 0b11 << 10;
/// the four 13-bit extent coordinates all ones: no extent
const void_extent_no_extent: u128 = ((1 << 52) - 1) << 12;

pub const Rgba = struct { r: u8, g: u8, b: u8, a: u8 };

fn blockBits(block: *const [block_size]u8) u128 {
    return std.mem.readInt(u128, block, .little);
}

/// True for an LDR void-extent block whose alpha is zero: the whole 4x4 area is fully transparent.
pub fn isFullyTransparent(block: *const [block_size]u8) bool {
    const bits = blockBits(block);
    if (bits & void_extent_marker_mask != void_extent_marker) return false;
    if (bits & void_extent_hdr_bit != 0) return false;
    const alpha: u16 = @truncate(bits >> 112);
    return alpha == 0;
}

/// A void-extent block: the whole 4x4 area one colour (each channel 0..255, stored as 16-bit UNORM, value * 257).
/// No extent coordinates (all ones), as the game's own empty blocks.
pub fn solidBlock(color: Rgba) [block_size]u8 {
    var bits: u128 = void_extent_marker | void_extent_reserved_bits | void_extent_no_extent;
    const channels = [4]u8{ color.r, color.g, color.b, color.a };
    for (channels, 0..) |value, i| bits |= @as(u128, @as(u16, value) * 257) << @intCast(64 + 16 * i);
    var out: [block_size]u8 = undefined;
    std.mem.writeInt(u128, &out, bits, .little);
    return out;
}

/// The colour of a void-extent block (the high byte of each 16-bit channel), or null for any other block.
pub fn solidColor(block: *const [block_size]u8) ?Rgba {
    const bits = blockBits(block);
    if (bits & void_extent_marker_mask != void_extent_marker or bits & void_extent_hdr_bit != 0) return null;
    const channel = struct {
        fn of(b: u128, i: u7) u8 {
            return @truncate(b >> (64 + 16 * i + 8));
        }
    }.of;
    return .{ .r = channel(bits, 0), .g = channel(bits, 1), .b = channel(bits, 2), .a = channel(bits, 3) };
}

// ------------------------------------------------------------------------------------------- decoding any block

/// What a malformed, reserved or HDR block decodes to (the specification's error colour).
pub const error_color = Rgba{ .r = 255, .g = 0, .b = 255, .a = 255 };

/// Reads `bit_count` bits of `bits` from bit `first` (lowest first).
fn bitsAt(bits: u128, first: u32, bit_count: u32) u32 {
    if (bit_count == 0 or first >= 128) return 0;
    const shifted = bits >> @intCast(first);
    return @truncate(shifted & ((@as(u128, 1) << @intCast(bit_count)) - 1));
}

/// How values of one range are encoded: `bit_count` plain bits each, plus a trit or a quint when the range has one.
const IseEncoding = struct { trits: bool, quints: bool, bit_count: u5 };

/// The ranges in the specification's order; a range of `levels` holds 0 .. levels - 1.
const ise_levels = [_]u16{ 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24, 32, 40, 48, 64, 80, 96, 128, 160, 192, 256 };

fn iseEncodingOf(levels: u16) IseEncoding {
    var bit_count: u5 = 0;
    var remaining = levels;
    while (remaining % 2 == 0 and remaining > 1) : (remaining /= 2) bit_count += 1;
    return .{ .trits = remaining == 3, .quints = remaining == 5, .bit_count = bit_count };
}

/// The number of bits `value_count` values of range `levels` take in the integer sequence encoding.
fn iseBitCount(value_count: u32, levels: u16) u32 {
    const encoding = iseEncodingOf(levels);
    var total = value_count * encoding.bit_count;
    if (encoding.trits) total += (8 * value_count + 4) / 5;
    if (encoding.quints) total += (7 * value_count + 2) / 3;
    return total;
}

/// The five trits packed in 8 bits (the specification's decoding steps).
fn tritsOf(packed_bits: u32) [5]u8 {
    const t = packed_bits;
    var out: [5]u8 = undefined;
    var c: u32 = undefined;
    if ((t >> 2) & 7 == 7) {
        c = ((t >> 5) & 7) << 2 | (t & 3);
        out[4] = 2;
        out[3] = 2;
    } else {
        c = t & 0x1F;
        if ((t >> 5) & 3 == 3) {
            out[4] = 2;
            out[3] = @intCast((t >> 7) & 1);
        } else {
            out[4] = @intCast((t >> 7) & 1);
            out[3] = @intCast((t >> 5) & 3);
        }
    }
    const c4 = (c >> 4) & 1;
    const c3 = (c >> 3) & 1;
    const c2 = (c >> 2) & 1;
    const c1 = (c >> 1) & 1;
    const c0 = c & 1;
    if (c & 3 == 3) {
        out[2] = 2;
        out[1] = @intCast(c4);
        out[0] = @intCast(c3 << 1 | (c2 & (c3 ^ 1)));
    } else if ((c >> 2) & 3 == 3) {
        out[2] = 2;
        out[1] = 2;
        out[0] = @intCast(c & 3);
    } else {
        out[2] = @intCast(c4);
        out[1] = @intCast((c >> 2) & 3);
        out[0] = @intCast(c1 << 1 | (c0 & (c1 ^ 1)));
    }
    return out;
}

/// The three quints packed in 7 bits (the specification's decoding steps).
fn quintsOf(packed_bits: u32) [3]u8 {
    const q = packed_bits;
    var out: [3]u8 = undefined;
    const q0 = q & 1;
    const q3 = (q >> 3) & 1;
    const q4 = (q >> 4) & 1;
    if ((q >> 1) & 3 == 3 and (q >> 5) & 3 == 0) {
        out[2] = @intCast(q0 << 2 | (q4 & (q0 ^ 1)) << 1 | (q3 & (q0 ^ 1)));
        out[1] = 4;
        out[0] = 4;
        return out;
    }
    var c: u32 = undefined;
    if ((q >> 1) & 3 == 3) {
        out[2] = 4;
        c = ((q >> 3) & 3) << 3 | ((~(q >> 5)) & 3) << 1 | q0;
    } else {
        out[2] = @intCast((q >> 5) & 3);
        c = q & 0x1F;
    }
    if (c & 7 == 5) {
        out[1] = 4;
        out[0] = @intCast((c >> 3) & 3);
    } else {
        out[1] = @intCast((c >> 3) & 3);
        out[0] = @intCast(c & 7);
    }
    return out;
}

/// One decoded value of the integer sequence: its plain bits and its trit or quint (0 when the range has none).
const IseValue = struct { bits: u32, extra: u8 };

/// Decodes `out.len` values of range `levels` from `bits`, starting at bit `first`. The sequence's bits end where its
/// bit count says: a last group of trits or quints that isn't full reads its missing bits as zero (the specification),
/// not from whatever follows in the block.
fn decodeIse(all_bits: u128, first: u32, levels: u16, out: []IseValue) void {
    const end = first + iseBitCount(@intCast(out.len), levels);
    const bits = if (end >= 128) all_bits else all_bits & ((@as(u128, 1) << @intCast(end)) - 1);
    const encoding = iseEncodingOf(levels);
    const b: u32 = encoding.bit_count;
    var at = first;
    var index: usize = 0;
    if (encoding.trits) {
        // blocks of five: m0 T0T1 m1 T2T3 m2 T4 m3 T5T6 m4 T7
        const packed_widths = [5]u32{ 2, 2, 1, 2, 1 };
        while (index < out.len) {
            var packed_bits: u32 = 0;
            var packed_at: u5 = 0;
            var plain: [5]u32 = @splat(0);
            for (0..5) |k| {
                plain[k] = bitsAt(bits, at, b);
                at += b;
                packed_bits |= bitsAt(bits, at, packed_widths[k]) << packed_at;
                at += packed_widths[k];
                packed_at += @intCast(packed_widths[k]);
            }
            const trits = tritsOf(packed_bits);
            for (0..5) |k| {
                if (index >= out.len) break;
                out[index] = .{ .bits = plain[k], .extra = trits[k] };
                index += 1;
            }
        }
    } else if (encoding.quints) {
        // blocks of three: m0 Q0Q1Q2 m1 Q3Q4 m2 Q5Q6
        const packed_widths = [3]u32{ 3, 2, 2 };
        while (index < out.len) {
            var packed_bits: u32 = 0;
            var packed_at: u5 = 0;
            var plain: [3]u32 = @splat(0);
            for (0..3) |k| {
                plain[k] = bitsAt(bits, at, b);
                at += b;
                packed_bits |= bitsAt(bits, at, packed_widths[k]) << packed_at;
                at += packed_widths[k];
                packed_at += @intCast(packed_widths[k]);
            }
            const quints = quintsOf(packed_bits);
            for (0..3) |k| {
                if (index >= out.len) break;
                out[index] = .{ .bits = plain[k], .extra = quints[k] };
                index += 1;
            }
        }
    } else {
        for (out) |*value| {
            value.* = .{ .bits = bitsAt(bits, at, b), .extra = 0 };
            at += b;
        }
    }
}

/// `value` of `bit_count` bits repeated to fill `target_bits` (its top bits first).
fn replicateBits(value: u32, bit_count: u32, target_bits: u32) u32 {
    if (bit_count == 0) return 0;
    var out: u32 = 0;
    var filled: u32 = 0;
    while (filled < target_bits) : (filled += bit_count) out = (out << @intCast(bit_count)) | value;
    return out >> @intCast(filled - target_bits);
}

/// A colour endpoint value of range `levels`, unquantized to 0..255 (the specification's table: C and the bit
/// pattern B per range, then T = D * C + B, T ^= A, (A & 0x80) | (T >> 2)).
fn unquantizeColor(value: IseValue, levels: u16) u8 {
    const encoding = iseEncodingOf(levels);
    const b: u32 = encoding.bit_count;
    if (!encoding.trits and !encoding.quints) return @intCast(replicateBits(value.bits, b, 8));
    const a: u32 = if (value.bits & 1 != 0) 0x1FF else 0;
    const high = value.bits >> 1; // the bits above bit "a": b, cb, dcb...
    var c: u32 = 0;
    var pattern: u32 = 0;
    if (encoding.trits) {
        switch (b) {
            1 => c = 204,
            2 => {
                c = 93; // b000b0bb0
                pattern = high << 8 | high << 4 | high << 2 | high << 1;
            },
            3 => {
                c = 44; // cb000cbcb
                pattern = high << 7 | high << 2 | high;
            },
            4 => {
                c = 22; // dcb000dcb
                pattern = high << 6 | high;
            },
            5 => {
                c = 11; // edcb000ed
                pattern = high << 5 | (high >> 2);
            },
            6 => {
                c = 5; // fedcb000f
                pattern = high << 4 | (high >> 4);
            },
            else => return 0,
        }
    } else {
        switch (b) {
            1 => c = 113,
            2 => {
                c = 54; // b0000bb00
                pattern = high << 8 | high << 3 | high << 2;
            },
            3 => {
                c = 26; // cb0000cbc
                pattern = high << 7 | high << 1 | (high >> 1);
            },
            4 => {
                c = 13; // dcb0000dc
                pattern = high << 6 | (high >> 1);
            },
            5 => {
                c = 6; // edcb0000e
                pattern = high << 5 | (high >> 3);
            },
            else => return 0,
        }
    }
    var t = value.extra * c + pattern;
    t ^= a;
    return @intCast(((a & 0x80) | (t >> 2)) & 0xFF);
}

/// A weight of range `levels`, unquantized to 0..64 (the same steps as the colours, 7-bit, then +1 above 32).
fn unquantizeWeight(value: IseValue, levels: u16) u8 {
    const encoding = iseEncodingOf(levels);
    const b: u32 = encoding.bit_count;
    var result: u32 = undefined;
    if (!encoding.trits and !encoding.quints) {
        result = replicateBits(value.bits, b, 6);
    } else if (b == 0) {
        result = if (encoding.trits) ([3]u32{ 0, 32, 63 })[value.extra] else ([5]u32{ 0, 16, 32, 47, 63 })[value.extra];
    } else {
        const a: u32 = if (value.bits & 1 != 0) 0x7F else 0;
        const high = value.bits >> 1;
        var c: u32 = 0;
        var pattern: u32 = 0;
        if (encoding.trits) {
            switch (b) {
                1 => c = 50,
                2 => {
                    c = 23; // b000b0b
                    pattern = high << 6 | high << 2 | high;
                },
                3 => {
                    c = 11; // cb000cb
                    pattern = high << 5 | high;
                },
                else => return 0,
            }
        } else {
            switch (b) {
                1 => c = 28,
                2 => {
                    c = 13; // b0000b0
                    pattern = high << 6 | high << 1;
                },
                else => return 0,
            }
        }
        var t = value.extra * c + pattern;
        t ^= a;
        result = ((a & 0x20) | (t >> 2)) & 0x3F;
    }
    if (result > 32) result += 1;
    return @intCast(result);
}

/// A block mode's weight grid, weight range and plane count.
const BlockMode = struct { grid_width: u32, grid_height: u32, weight_levels: u16, dual_plane: bool };

/// The block mode of the low 11 bits of a block, or null for a reserved mode (the specification's 2D layouts).
fn blockModeOf(mode: u32) ?BlockMode {
    var range_bits: u32 = (mode >> 4) & 1;
    var high_precision: u32 = (mode >> 9) & 1;
    var dual: u32 = (mode >> 10) & 1;
    const a = (mode >> 5) & 3;
    var width: u32 = 0;
    var height: u32 = 0;
    if (mode & 3 != 0) {
        range_bits |= (mode & 3) << 1;
        var b = (mode >> 7) & 3;
        switch ((mode >> 2) & 3) {
            0 => {
                width = b + 4;
                height = a + 2;
            },
            1 => {
                width = b + 8;
                height = a + 2;
            },
            2 => {
                width = a + 2;
                height = b + 8;
            },
            else => {
                b &= 1;
                if (mode & 0x100 != 0) {
                    width = b + 2;
                    height = a + 2;
                } else {
                    width = a + 2;
                    height = b + 6;
                }
            },
        }
    } else {
        range_bits |= ((mode >> 2) & 3) << 1;
        if ((mode >> 2) & 3 == 0) return null;
        const b = (mode >> 9) & 3;
        switch ((mode >> 7) & 3) {
            0 => {
                width = 12;
                height = a + 2;
            },
            1 => {
                width = a + 2;
                height = 12;
            },
            2 => {
                width = a + 6;
                height = b + 6;
                dual = 0;
                high_precision = 0;
            },
            else => switch ((mode >> 5) & 3) {
                0 => {
                    width = 6;
                    height = 10;
                },
                1 => {
                    width = 10;
                    height = 6;
                },
                else => return null,
            },
        }
    }
    if (range_bits < 2) return null;
    // range bits 2..7 are the six weight ranges of each precision
    const weight_levels_by_index = [12]u16{ 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24, 32 };
    return .{
        .grid_width = width,
        .grid_height = height,
        .weight_levels = weight_levels_by_index[(range_bits - 2) + 6 * high_precision],
        .dual_plane = dual != 0,
    };
}

/// The specification's partition hash: which of `partition_count` partitions texel (`x`, `y`) of a block is in.
/// `small_block`: the block has fewer than 31 texels (4x4, 5x4, 5x5, 6x5), which doubles its coordinates.
fn selectPartition(seed_in: u32, x_in: u32, y_in: u32, partition_count: u32, small_block: bool) u32 {
    const x = if (small_block) x_in << 1 else x_in;
    const y = if (small_block) y_in << 1 else y_in;
    const seed = seed_in +% (partition_count - 1) * 1024;
    var rnum = seed;
    rnum ^= rnum >> 15;
    rnum -%= rnum << 17;
    rnum +%= rnum << 7;
    rnum +%= rnum << 4;
    rnum ^= rnum >> 5;
    rnum +%= rnum << 16;
    rnum ^= rnum >> 7;
    rnum ^= rnum >> 3;
    rnum ^= rnum << 6;
    rnum ^= rnum >> 17;
    var seeds: [12]u32 = .{
        rnum & 0xF,         (rnum >> 4) & 0xF,  (rnum >> 8) & 0xF,  (rnum >> 12) & 0xF,
        (rnum >> 16) & 0xF, (rnum >> 20) & 0xF, (rnum >> 24) & 0xF, (rnum >> 28) & 0xF,
        (rnum >> 18) & 0xF, (rnum >> 22) & 0xF, (rnum >> 26) & 0xF, ((rnum >> 30) | (rnum << 2)) & 0xF,
    };
    for (&seeds) |*s| s.* *= s.*;
    var shift1: u5 = undefined;
    var shift2: u5 = undefined;
    if (seed & 1 != 0) {
        shift1 = if (seed & 2 != 0) 4 else 5;
        shift2 = if (partition_count == 3) 6 else 5;
    } else {
        shift1 = if (partition_count == 3) 6 else 5;
        shift2 = if (seed & 2 != 0) 4 else 5;
    }
    const shift3 = if (seed & 0x10 != 0) shift1 else shift2;
    const shifts = [12]u5{ shift1, shift2, shift1, shift2, shift1, shift2, shift1, shift2, shift3, shift3, shift3, shift3 };
    for (&seeds, shifts) |*s, sh| s.* >>= sh;
    // z is 0 in a 2D block, so seeds 9..12 add nothing
    const a = (seeds[0] *% x +% seeds[1] *% y +% (rnum >> 14)) & 0x3F;
    const b = (seeds[2] *% x +% seeds[3] *% y +% (rnum >> 10)) & 0x3F;
    var c = (seeds[4] *% x +% seeds[5] *% y +% (rnum >> 6)) & 0x3F;
    var d = (seeds[6] *% x +% seeds[7] *% y +% (rnum >> 2)) & 0x3F;
    if (partition_count < 4) d = 0;
    if (partition_count < 3) c = 0;
    if (a >= b and a >= c and a >= d) return 0;
    if (b >= c and b >= d) return 1;
    if (c >= d) return 2;
    return 3;
}

const EndpointMath = struct {
    fn byte(value: i32) i32 {
        return std.math.clamp(value, 0, 255);
    }
    fn blueContract(r: i32, g: i32, b: i32, alpha: i32) [4]i32 {
        return .{ (r + b) >> 1, (g + b) >> 1, b, alpha };
    }
    /// Moves the top bit of `a` into `b` and makes `a` a signed 6-bit offset (the specification's
    /// bit_transfer_signed).
    fn bitTransferSigned(a: *i32, b: *i32) void {
        b.* >>= 1;
        b.* |= a.* & 0x80;
        a.* >>= 1;
        a.* &= 0x3F;
        if (a.* & 0x20 != 0) a.* -= 0x40;
    }
};

/// The two endpoint colours of LDR endpoint mode `mode` from its values (0..255), or null for an HDR mode.
fn endpointsOf(mode: u32, values: []const i32) ?[2][4]i32 {
    const m = EndpointMath;
    var v: [8]i32 = @splat(0);
    for (values, 0..) |value, i| v[i] = value;
    switch (mode) {
        0 => return .{ .{ v[0], v[0], v[0], 255 }, .{ v[1], v[1], v[1], 255 } },
        1 => {
            const l0 = (v[0] >> 2) | (v[1] & 0xC0);
            const l1 = @min(l0 + (v[1] & 0x3F), 255);
            return .{ .{ l0, l0, l0, 255 }, .{ l1, l1, l1, 255 } };
        },
        4 => return .{ .{ v[0], v[0], v[0], v[2] }, .{ v[1], v[1], v[1], v[3] } },
        5 => {
            m.bitTransferSigned(&v[1], &v[0]);
            m.bitTransferSigned(&v[3], &v[2]);
            const l1 = m.byte(v[0] + v[1]);
            return .{ .{ v[0], v[0], v[0], v[2] }, .{ l1, l1, l1, m.byte(v[2] + v[3]) } };
        },
        6 => return .{ .{ (v[0] * v[3]) >> 8, (v[1] * v[3]) >> 8, (v[2] * v[3]) >> 8, 255 }, .{ v[0], v[1], v[2], 255 } },
        8 => {
            if (v[1] + v[3] + v[5] >= v[0] + v[2] + v[4]) return .{ .{ v[0], v[2], v[4], 255 }, .{ v[1], v[3], v[5], 255 } };
            return .{ m.blueContract(v[1], v[3], v[5], 255), m.blueContract(v[0], v[2], v[4], 255) };
        },
        9 => {
            m.bitTransferSigned(&v[1], &v[0]);
            m.bitTransferSigned(&v[3], &v[2]);
            m.bitTransferSigned(&v[5], &v[4]);
            if (v[1] + v[3] + v[5] >= 0) {
                return .{ .{ v[0], v[2], v[4], 255 }, .{ m.byte(v[0] + v[1]), m.byte(v[2] + v[3]), m.byte(v[4] + v[5]), 255 } };
            }
            return .{
                m.blueContract(m.byte(v[0] + v[1]), m.byte(v[2] + v[3]), m.byte(v[4] + v[5]), 255),
                m.blueContract(v[0], v[2], v[4], 255),
            };
        },
        10 => return .{ .{ (v[0] * v[3]) >> 8, (v[1] * v[3]) >> 8, (v[2] * v[3]) >> 8, v[4] }, .{ v[0], v[1], v[2], v[5] } },
        12 => {
            if (v[1] + v[3] + v[5] >= v[0] + v[2] + v[4]) return .{ .{ v[0], v[2], v[4], v[6] }, .{ v[1], v[3], v[5], v[7] } };
            return .{ m.blueContract(v[1], v[3], v[5], v[7]), m.blueContract(v[0], v[2], v[4], v[6]) };
        },
        13 => {
            m.bitTransferSigned(&v[1], &v[0]);
            m.bitTransferSigned(&v[3], &v[2]);
            m.bitTransferSigned(&v[5], &v[4]);
            m.bitTransferSigned(&v[7], &v[6]);
            if (v[1] + v[3] + v[5] >= 0) {
                return .{ .{ v[0], v[2], v[4], v[6] }, .{ m.byte(v[0] + v[1]), m.byte(v[2] + v[3]), m.byte(v[4] + v[5]), m.byte(v[6] + v[7]) } };
            }
            return .{
                m.blueContract(m.byte(v[0] + v[1]), m.byte(v[2] + v[3]), m.byte(v[4] + v[5]), m.byte(v[6] + v[7])),
                m.blueContract(v[0], v[2], v[4], v[6]),
            };
        },
        else => return null,
    }
}

pub const texels_per_block = block_texels * block_texels;

/// Decodes one ASTC 4x4 block into its 16 texels, row by row. Reserved, malformed and HDR blocks give `error_color`.
pub fn decodeBlock(block: *const [block_size]u8, texels: *[texels_per_block]Rgba) void {
    decodeBlockOfFootprint(block, block_texels, block_texels, texels);
}

/// The largest block footprint ASTC has (12x12).
pub const max_footprint_texels = 12 * 12;

/// Decodes one ASTC block of any 2D footprint (4x4 up to 12x12: the game's textures use 8x6, 8x8, 10x8 and others)
/// into its `footprint_width` x `footprint_height` texels, row by row, at the start of `texels`. Reserved, malformed
/// and HDR blocks give `error_color`.
pub fn decodeBlockOfFootprint(block: *const [block_size]u8, footprint_width: u32, footprint_height: u32, texels: []Rgba) void {
    const texel_count = footprint_width * footprint_height;
    if (decodeBlockOrNull(block, footprint_width, footprint_height, texels[0..texel_count])) return;
    @memset(texels[0..texel_count], error_color);
}

/// `decodeBlockOfFootprint`'s work; false when the block can't be decoded.
fn decodeBlockOrNull(block: *const [block_size]u8, footprint_width: u32, footprint_height: u32, texels: []Rgba) bool {
    if (footprint_width < 4 or footprint_height < 4 or footprint_width > 12 or footprint_height > 12) return false;
    const bits = blockBits(block);
    if (bits & void_extent_marker_mask == void_extent_marker) {
        const color = solidColor(block) orelse return false;
        @memset(texels, color);
        return true;
    }
    const mode = blockModeOf(bitsAt(bits, 0, 11)) orelse return false;
    if (mode.grid_width > footprint_width or mode.grid_height > footprint_height) return false;
    const plane_count: u32 = if (mode.dual_plane) 2 else 1;
    const weight_count = mode.grid_width * mode.grid_height * plane_count;
    if (weight_count > 64) return false;
    const weight_bits = iseBitCount(weight_count, mode.weight_levels);
    if (weight_bits < 24 or weight_bits > 96) return false;

    const partition_count = bitsAt(bits, 11, 2) + 1;
    if (mode.dual_plane and partition_count == 4) return false;

    // each partition's endpoint mode, and where the endpoint values start
    var endpoint_modes: [4]u32 = @splat(0);
    var color_start: u32 = undefined;
    var extra_mode_bits: u32 = 0;
    var partition_seed: u32 = 0;
    if (partition_count == 1) {
        endpoint_modes[0] = bitsAt(bits, 13, 4);
        color_start = 17;
    } else {
        partition_seed = bitsAt(bits, 13, 10);
        color_start = 29;
        var encoded = bitsAt(bits, 23, 6);
        if (encoded & 3 == 0) {
            for (0..partition_count) |p| endpoint_modes[p] = (encoded >> 2) & 0xF;
        } else {
            // the rest of the modes sits just below the weights
            extra_mode_bits = 3 * partition_count - 4;
            encoded |= bitsAt(bits, 128 - weight_bits - extra_mode_bits, extra_mode_bits) << 6;
            const base_class = (encoded & 3) - 1;
            var at: u5 = 2;
            var class_offsets: [4]u32 = undefined;
            for (0..partition_count) |p| {
                class_offsets[p] = (encoded >> at) & 1;
                at += 1;
            }
            for (0..partition_count) |p| {
                endpoint_modes[p] = ((base_class + class_offsets[p]) << 2) | ((encoded >> at) & 3);
                at += 2;
            }
        }
    }
    const selector_bits: u32 = if (mode.dual_plane) 2 else 0;
    const color_end = 128 - weight_bits - extra_mode_bits - selector_bits;
    if (color_end <= color_start) return false;
    const plane_two_channel = bitsAt(bits, color_end, selector_bits);

    var color_value_count: u32 = 0;
    for (endpoint_modes[0..partition_count]) |endpoint_mode| color_value_count += ((endpoint_mode >> 2) + 1) * 2;
    if (color_value_count > 18) return false;
    // the endpoints use the largest range whose encoding fits between the header and the weights
    var color_levels: u16 = 0;
    var level_index: usize = ise_levels.len;
    while (level_index > 0) {
        level_index -= 1;
        if (ise_levels[level_index] < 6) break;
        if (iseBitCount(color_value_count, ise_levels[level_index]) <= color_end - color_start) {
            color_levels = ise_levels[level_index];
            break;
        }
    }
    if (color_levels == 0) return false;
    var color_values: [18]IseValue = undefined;
    decodeIse(bits, color_start, color_levels, color_values[0..color_value_count]);

    var endpoints: [4][2][4]i32 = undefined;
    var value_at: usize = 0;
    for (0..partition_count) |p| {
        const value_count = ((endpoint_modes[p] >> 2) + 1) * 2;
        var unquantized: [8]i32 = undefined;
        for (0..value_count) |k| unquantized[k] = unquantizeColor(color_values[value_at + k], color_levels);
        value_at += value_count;
        endpoints[p] = endpointsOf(endpoint_modes[p], unquantized[0..value_count]) orelse return false;
    }

    // the weights are stored from the top of the block down, so they are read from the block bit-reversed
    var weight_values: [64]IseValue = undefined;
    decodeIse(@bitReverse(bits), 0, mode.weight_levels, weight_values[0..weight_count]);
    var grid_weights: [2][64]u8 = undefined;
    for (0..weight_count) |k| {
        grid_weights[k % plane_count][k / plane_count] = unquantizeWeight(weight_values[k], mode.weight_levels);
    }

    // each texel: its weights by the grid's bilinear infill (the specification's fixed-point steps), its partition,
    // and each channel interpolated between the partition's endpoints
    const step_across: u32 = (1024 + footprint_width / 2) / (footprint_width - 1);
    const step_down: u32 = (1024 + footprint_height / 2) / (footprint_height - 1);
    const small_block = footprint_width * footprint_height < 31;
    for (0..footprint_height) |t| for (0..footprint_width) |s| {
        const gs = (step_across * @as(u32, @intCast(s)) * (mode.grid_width - 1) + 32) >> 6;
        const gt = (step_down * @as(u32, @intCast(t)) * (mode.grid_height - 1) + 32) >> 6;
        const js = gs >> 4;
        const fs = gs & 0xF;
        const jt = gt >> 4;
        const ft = gt & 0xF;
        const w11 = (fs * ft + 8) >> 4;
        const w10 = ft - w11;
        const w01 = fs - w11;
        // why w11 is added first: 16 - fs - ft alone goes below zero when fs + ft > 16 (a u32 overflow in debug
        // builds); the sum is never negative, since w11 = round(fs * ft / 16)
        const w00 = 16 + w11 - fs - ft;
        const at = js + jt * mode.grid_width;
        // a neighbour past the grid's edge has no share (its fraction is 0), so the texel's own grid point stands in
        const right = if (js + 1 < mode.grid_width) at + 1 else at;
        const below = if (jt + 1 < mode.grid_height) at + mode.grid_width else at;
        const below_right = if (js + 1 < mode.grid_width) below + 1 else below;
        var texel_weights: [2]u32 = .{ 0, 0 };
        for (0..plane_count) |plane| {
            const grid = grid_weights[plane];
            texel_weights[plane] = (@as(u32, grid[at]) * w00 + @as(u32, grid[right]) * w01 +
                @as(u32, grid[below]) * w10 + @as(u32, grid[below_right]) * w11 + 8) >> 4;
        }
        const partition = if (partition_count > 1) selectPartition(partition_seed, @intCast(s), @intCast(t), partition_count, small_block) else 0;
        const ends = endpoints[partition];
        var channels: [4]u8 = undefined;
        for (0..4) |channel| {
            const weight = if (mode.dual_plane and channel == plane_two_channel) texel_weights[1] else texel_weights[0];
            // each endpoint widened to 16 bits (v * 257), mixed in 64 steps, then its top byte
            const c0: u32 = @as(u32, @intCast(ends[0][channel])) * 257;
            const c1: u32 = @as(u32, @intCast(ends[1][channel])) * 257;
            channels[channel] = @intCast(((c0 * (64 - weight) + c1 * weight + 32) >> 6) >> 8);
        }
        texels[t * footprint_width + s] = .{ .r = channels[0], .g = channels[1], .b = channels[2], .a = channels[3] };
    };
    return true;
}

test "trits and quints decode to every combination once" {
    var seen_trits = std.AutoHashMap([5]u8, void).init(std.testing.allocator);
    defer seen_trits.deinit();
    for (0..256) |packed_bits| {
        const trits = tritsOf(@intCast(packed_bits));
        for (trits) |trit| try std.testing.expect(trit <= 2);
        try seen_trits.put(trits, {});
    }
    try std.testing.expectEqual(@as(u32, 243), seen_trits.count());
    var seen_quints = std.AutoHashMap([3]u8, void).init(std.testing.allocator);
    defer seen_quints.deinit();
    for (0..128) |packed_bits| {
        const quints = quintsOf(@intCast(packed_bits));
        for (quints) |quint| try std.testing.expect(quint <= 4);
        try seen_quints.put(quints, {});
    }
    try std.testing.expectEqual(@as(u32, 125), seen_quints.count());
}

test "weights and colours unquantize onto their full scale" {
    for (ise_levels) |levels| {
        const encoding = iseEncodingOf(levels);
        // a range with a trit or a quint isn't in order of the encoded values: its top is only the lowest bit set and
        // digit 0 (value 1), or the highest digit when it has no plain bits; a range of plain bits tops out all ones
        const has_digit = encoding.trits or encoding.quints;
        const top_bits: u32 = if (!has_digit) (@as(u32, 1) << encoding.bit_count) - 1 else if (encoding.bit_count > 0) 1 else 0;
        const top_digit: u8 = if (encoding.bit_count > 0) 0 else if (encoding.trits) 2 else if (encoding.quints) 4 else 0;
        const top = IseValue{ .bits = top_bits, .extra = top_digit };
        const bottom = IseValue{ .bits = 0, .extra = 0 };
        try std.testing.expectEqual(@as(u8, 0), unquantizeColor(bottom, levels));
        if (levels >= 6) try std.testing.expectEqual(@as(u8, 255), unquantizeColor(top, levels));
        if (levels <= 32) {
            try std.testing.expectEqual(@as(u8, 0), unquantizeWeight(bottom, levels));
            try std.testing.expectEqual(@as(u8, 64), unquantizeWeight(top, levels));
        }
    }
}

test "a dual-plane block with a part-filled last group of quints decodes as the game shows it" {
    // a block of the game's Animal_Fish_Bass icon (block 7, 21): mode 0x452 (4x4 weights, dual plane, quints), endpoint
    // mode 10. Its 32 weights end in a group of quints that isn't full; reading the missing bits from the endpoint data
    // instead of as zeros gave a stray transparent texel. Expected: the texels another decoder (texture2ddecoder) gives
    const block = [16]u8{ 0x52, 0x44, 0xab, 0xfa, 0xb8, 0x20, 0x98, 0xe9, 0x85, 0xfc, 0x1a, 0x85, 0xff, 0xa0, 0xf9, 0x07 };
    const expected = [16][4]u8{
        .{ 105, 102, 94, 0 },   .{ 189, 184, 170, 191 }, .{ 217, 212, 196, 255 }, .{ 217, 212, 196, 255 },
        .{ 161, 157, 145, 0 },  .{ 189, 184, 170, 191 }, .{ 217, 212, 196, 255 }, .{ 217, 212, 196, 255 },
        .{ 161, 157, 145, 0 },  .{ 161, 157, 145, 128 }, .{ 217, 212, 196, 255 }, .{ 217, 212, 196, 255 },
        .{ 133, 129, 120, 0 },  .{ 133, 129, 120, 64 },  .{ 217, 212, 196, 255 }, .{ 217, 212, 196, 255 },
    };
    var texels: [texels_per_block]Rgba = undefined;
    decodeBlock(&block, &texels);
    for (texels, expected) |texel, want| {
        const got = [4]u8{ texel.r, texel.g, texel.b, texel.a };
        // decoders may round the last step differently: within 2
        for (got, want) |g, w| try std.testing.expect(@abs(@as(i16, g) - @as(i16, w)) <= 2);
    }
}

test "a solid block decodes to its colour" {
    const color = Rgba{ .r = 10, .g = 200, .b = 30, .a = 128 };
    var texels: [texels_per_block]Rgba = undefined;
    decodeBlock(&solidBlock(color), &texels);
    for (texels) |texel| try std.testing.expectEqual(color, texel);
}

test "a solid block reads back as its colour and is recognised as transparent only at alpha 0" {
    const purple = Rgba{ .r = 176, .g = 92, .b = 255, .a = 255 };
    const block = solidBlock(purple);
    try std.testing.expectEqual(purple, solidColor(&block).?);
    try std.testing.expect(!isFullyTransparent(&block));
    const clear = solidBlock(.{ .r = 255, .g = 255, .b = 255, .a = 0 });
    try std.testing.expect(isFullyTransparent(&clear));
    // bit for bit the game's own empty block (the most common block of Logo_USEU_00): white, alpha 0, no extent
    try std.testing.expectEqual(@as(u128, 0x0000FFFF_FFFFFFFF_FFFFFFFF_FFFFFDFC), std.mem.readInt(u128, &clear, .little));
}

test "transparent void-extent blocks are recognised" {
    // void extent, LDR, no extent coordinates (all ones), colour RGBA16 = (0, 0, 0, 0)
    var bits: u128 = 0x1FC | (0b11 << 10);
    bits |= @as(u128, (1 << 52) - 1) << 12;
    var block: [16]u8 = undefined;
    std.mem.writeInt(u128, &block, bits, .little);
    try std.testing.expect(isFullyTransparent(&block));
    // the same with alpha 0xFFFF: opaque
    std.mem.writeInt(u128, &block, bits | (@as(u128, 0xFFFF) << 112), .little);
    try std.testing.expect(!isFullyTransparent(&block));
}
