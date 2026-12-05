//! BNTX texture archives (UI/Layout2Archive/*.bntx.zs): finding one texture's image data and the place of each of its
//! blocks in it, so blocks can be rewritten in place.
//!
//! Read from the remake's Title archive (the layout's pictures): a "BNTX" file whose platform header ("Ounc", the
//! Switch 2) holds the texture count at 0x24 and the address of a table of BRTI (texture info) addresses at 0x28. Each
//! BRTI gives the texture's format, size, mip count, block height (the low 3 bits of its size-range word) and the
//! address of its mip offsets, which are absolute file offsets into the BRTD data block.
//!
//! Image data is block linear, as on the Switch: GOBs of 512 bytes (64 bytes x 8 rows), stacked `block height` GOBs
//! tall, row by row of such stacks. Inside a GOB the Switch 2 orders its 16-byte elements differently from the Switch:
//! element (x, y) of the GOB's 4 x 8 is at bits y0, y1, x0, y2, x1 of its index (lowest first), where the Switch has
//! y0, x0, y1, y2, x1. Found by trying every order on the title logo (Title Logo_USEU_00): this one gives the smoothest
//! picture (95.8% of neighbouring empty blocks alike, the Switch's 90.3%), and blocks written with the Switch's order
//! showed as broken letters (test report, 0.8.4). A compressed texture's "pixels" here are its 4x4 blocks (16 bytes
//! each for ASTC 4x4).
//! Only what the title-screen edit needs is supported: 2D textures, one array layer, mip level 0.

const std = @import("std");
const bytes = @import("../core/bytes.zig");
const Allocator = std.mem.Allocator;

pub const BntxError = error{InvalidData};

const file_magic = "BNTX";
const texture_info_magic = "BRTI";
const texture_count_offset = 0x24;
const texture_info_table_offset = 0x28;

/// BNTX format words (high byte: the type, low byte: the encoding): ASTC 4x4 is type 0x2d.
pub const format_astc_4x4_type: u32 = 0x2d;
/// BC1 with sRGB encoding (type 0x1a, encoding 06): what `rebuildWithImage` writes for a recolored texture.
pub const format_bc1_srgb: u32 = 0x1a06;
pub const format_bc3_srgb: u32 = 0x1c06;
/// ASTC's types run from 4x4 (0x2d) to 12x12 (0x3a), in this order of block footprints.
const astc_footprints = [_][2]u32{
    .{ 4, 4 },  .{ 5, 4 },  .{ 5, 5 },  .{ 6, 5 },   .{ 6, 6 },    .{ 8, 5 },    .{ 8, 6 },
    .{ 8, 8 },  .{ 10, 5 }, .{ 10, 6 }, .{ 10, 8 },  .{ 10, 10 },  .{ 12, 10 },  .{ 12, 12 },
};

/// The block footprint (width, height in texels) of an ASTC format word, or null for any other format.
pub fn astcFootprint(format: u32) ?[2]u32 {
    const format_type = format >> 8;
    if (format_type < format_astc_4x4_type or format_type >= format_astc_4x4_type + astc_footprints.len) return null;
    return astc_footprints[format_type - format_astc_4x4_type];
}

/// The image data of one mip level in GOB rows of one GOB (block height 1, as the game's tunic textures and the
/// Linkle mod's have): its 8-row strips of `width_bytes`, each padded to whole GOBs.
pub fn levelSizeWithOneGobBlocks(width_bytes: usize, element_rows: usize) usize {
    return ((width_bytes + 63) / 64) * ((element_rows + 7) / 8) * 512;
}

/// One texture's level-0 image: where it is and how it is laid out.
pub const Texture = struct {
    name: []const u8,
    format: u32,
    width: u32,
    height: u32,
    /// GOBs per block (2^block_height_log2)
    block_height_gobs: u32,
    mip_count: u32,
    /// absolute offset of mip level 0 in the file
    data_offset: usize,
    data_size: usize,
    /// Where each output channel (R, G, B, A) comes from: 0 = zero, 1 = one, 2..5 = the stored R, G, B, A (the
    /// game's white song icons store R and repeat it: 2, 2, 2, 5).
    channel_sources: [4]u8 = .{ 2, 3, 4, 5 },
    /// absolute offset of its BRTI (texture info), for `setFormatInPlace`
    info_offset: usize = 0,

    /// The texture's width and height in compression blocks (4x4 for ASTC 4x4).
    pub fn blocksWide(self: Texture) u32 {
        return (self.width + 3) / 4;
    }
    pub fn blocksHigh(self: Texture) u32 {
        return (self.height + 3) / 4;
    }

    /// The file offset of block (`block_x`, `block_y`) of a texture with 16-byte blocks.
    pub fn blockOffset(self: Texture, block_x: u32, block_y: u32) usize {
        return self.data_offset + blockLinearOffset(block_x, block_y, self.blocksWide(), self.block_height_gobs);
    }
};

/// The offset of element (`x`, `y`) in a block-linear image `width_elements` wide, of 16-byte elements, with blocks
/// `block_height_gobs` GOBs tall (the Switch 2's order inside a GOB, see above).
pub fn blockLinearOffset(x: u32, y: u32, width_elements: u32, block_height_gobs: u32) usize {
    const bytes_per_element = 16;
    return blockLinearByteOffset(@as(usize, x) * bytes_per_element, y, @as(usize, width_elements) * bytes_per_element, block_height_gobs);
}

/// The offset of byte `x_bytes` of row `y` in a block-linear image whose rows are `width_bytes` long, with blocks
/// `block_height_gobs` GOBs tall: the Switch 2's order inside a GOB (see above) at the level of bytes, so it serves
/// 8-byte elements (BC1) as well as 16-byte ones. The Playable Linkle mod's BC1 tunic textures read as a clean
/// picture with this order and as a scrambled one with the Switch's.
pub fn blockLinearByteOffset(x_bytes: usize, y: usize, width_bytes: usize, block_height_gobs: usize) usize {
    const gob_width_bytes = 64;
    const gob_height_rows = 8;
    const gob_size = 512;
    const width_in_gobs = (width_bytes + gob_width_bytes - 1) / gob_width_bytes;
    const block_rows = gob_height_rows * block_height_gobs;
    const gob_address = (y / block_rows) * gob_size * block_height_gobs * width_in_gobs +
        (x_bytes / gob_width_bytes) * gob_size * block_height_gobs +
        ((y % block_rows) / gob_height_rows) * gob_size;
    const x_in_gob = x_bytes % gob_width_bytes; // 0..63
    const y_in_gob = y % gob_height_rows; // 0..7
    // byte bits 0..3 stay; then y0, y1, x4, y2, x5
    const byte_in_gob = (x_in_gob & 15) | (y_in_gob & 1) << 4 | ((y_in_gob >> 1) & 1) << 5 |
        ((x_in_gob >> 4) & 1) << 6 | (y_in_gob >> 2) << 7 | ((x_in_gob >> 5) & 1) << 8;
    return gob_address + byte_in_gob;
}

/// How many textures BNTX file `data` holds.
pub fn textureCount(data: []const u8) BntxError!u32 {
    if (data.len < 0x40 or !std.mem.eql(u8, data[0..4], file_magic)) return error.InvalidData;
    return bytes.u32At(data, texture_count_offset);
}

/// Texture `index` (below `textureCount`) of BNTX file `data`. Its name points into `data`.
pub fn textureAt(data: []const u8, index: u32) BntxError!Texture {
    if (index >= try textureCount(data)) return error.InvalidData;
    const table = std.math.cast(usize, try bytes.u64At(data, texture_info_table_offset)) orelse return error.InvalidData;
    const info = std.math.cast(usize, try bytes.u64At(data, table + @as(usize, index) * 8)) orelse return error.InvalidData;
    if (!std.mem.eql(u8, try bytes.sliceAt(data, info, info + 4), texture_info_magic)) return error.InvalidData;
    const name_at = std.math.cast(usize, try bytes.u64At(data, info + 0x60)) orelse return error.InvalidData;
    const name_len = try bytes.u16At(data, name_at);
    const mip_table = std.math.cast(usize, try bytes.u64At(data, info + 0x70)) orelse return error.InvalidData;
    const channel_bytes = try bytes.sliceAt(data, info + 0x58, info + 0x5C);
    const texture = Texture{
        .name = try bytes.sliceAt(data, name_at + 2, name_at + 2 + name_len),
        .format = try bytes.u32At(data, info + 0x1C),
        .width = try bytes.u32At(data, info + 0x24),
        .height = try bytes.u32At(data, info + 0x28),
        .block_height_gobs = @as(u32, 1) << @intCast((try bytes.u32At(data, info + 0x34)) & 7),
        .mip_count = try bytes.u16At(data, info + 0x16),
        .data_offset = std.math.cast(usize, try bytes.u64At(data, mip_table)) orelse return error.InvalidData,
        .data_size = try bytes.u32At(data, info + 0x50),
        .channel_sources = channel_bytes[0..4].*,
        .info_offset = info,
    };
    if (texture.data_offset + texture.data_size > data.len) return error.InvalidData;
    return texture;
}

/// A copy of single-texture BNTX file `original` whose image is `level_images` (every mip level, each already
/// block linear with one-GOB blocks and padded to whole GOBs: `levelSizeWithOneGobBlocks`) in format `new_format`.
/// The texture keeps its name, size, mip count and channels. What moves: the image's size (BRTI 0x50), the mip
/// offsets, the BRTD block's size, and the relocation table after it (its position, its own position field and its
/// image section's size), and the file's size. This is the layout of the game's own files and of the Linkle mod's
/// BC1 tunic textures, which differ from the game's only in these fields.
pub fn rebuildWithImage(allocator: Allocator, original: []const u8, new_format: u32, level_images: []const []const u8) (BntxError || error{OutOfMemory})![]u8 {
    if (try textureCount(original) != 1) return error.InvalidData;
    const table = std.math.cast(usize, try bytes.u64At(original, texture_info_table_offset)) orelse return error.InvalidData;
    const info = std.math.cast(usize, try bytes.u64At(original, table)) orelse return error.InvalidData;
    const mip_count: usize = try bytes.u16At(original, info + 0x16);
    if (level_images.len != mip_count) return error.InvalidData;
    const mip_table = std.math.cast(usize, try bytes.u64At(original, info + 0x70)) orelse return error.InvalidData;
    const image_start = std.math.cast(usize, try bytes.u64At(original, mip_table)) orelse return error.InvalidData;
    // the image data block: "BRTD", 4 bytes, its size (u64), then the image
    const image_block = image_start - 0x10;
    if (!std.mem.eql(u8, try bytes.sliceAt(original, image_block, image_block + 4), "BRTD")) return error.InvalidData;
    const relocation_table = try bytes.u32At(original, 0x18);
    if (relocation_table < image_start or relocation_table > original.len) return error.InvalidData;
    if (!std.mem.eql(u8, try bytes.sliceAt(original, relocation_table, relocation_table + 4), "_RLT")) return error.InvalidData;
    const relocation_bytes = original[relocation_table..];

    var image_size: usize = 0;
    for (level_images) |level_image| image_size += level_image.len;
    const new_relocation_table = bytes.alignUp(image_start + image_size, 0x1000);
    const new_length = new_relocation_table + relocation_bytes.len;
    const out = try allocator.alloc(u8, new_length);
    errdefer allocator.free(out);
    @memcpy(out[0..image_start], original[0..image_start]);
    var level_start = image_start;
    for (level_images, 0..) |level_image, level| {
        @memcpy(out[level_start..][0..level_image.len], level_image);
        bytes.putU64(out, mip_table + 8 * level, level_start);
        level_start += level_image.len;
    }
    @memset(out[level_start..new_relocation_table], 0);
    @memcpy(out[new_relocation_table..], relocation_bytes);

    bytes.putU32(out, info + 0x1C, new_format);
    // block height: one GOB (the low 3 bits are its log2)
    bytes.putU32(out, info + 0x34, (try bytes.u32At(original, info + 0x34)) & ~@as(u32, 7));
    bytes.putU32(out, info + 0x50, std.math.cast(u32, image_size) orelse return error.InvalidData);
    bytes.putU64(out, image_block + 8, new_relocation_table - image_block);
    bytes.putU32(out, 0x18, std.math.cast(u32, new_relocation_table) orelse return error.InvalidData);
    bytes.putU32(out, 0x1C, std.math.cast(u32, new_length) orelse return error.InvalidData);
    // the relocation table: its own position, then sections of 0x18 bytes {u64, position u32, size u32, u32, u32}
    bytes.putU32(out, new_relocation_table + 4, std.math.cast(u32, new_relocation_table) orelse return error.InvalidData);
    const section_count = try bytes.u32At(original, relocation_table + 8);
    for (0..section_count) |section_index| {
        const section = new_relocation_table + 0x10 + 0x18 * section_index;
        if (try bytes.u32At(out, section + 8) == image_block) {
            bytes.putU32(out, section + 12, std.math.cast(u32, new_relocation_table - image_block) orelse return error.InvalidData);
        }
    }
    return out;
}

/// Sets texture `texture`'s format word (read from `data` by `textureAt` / `findTexture`) to `new_format`, in place.
/// Only for a format of the same block size and bytes per block, whose image takes the same bytes in the same
/// block-linear places: ASTC 4x4 and BC3 (both 4x4 texels in 16 bytes), so a picture can be rewritten as BC3 over
/// its ASTC blocks without anything else in the archive moving.
pub fn setFormatInPlace(data: []u8, texture: Texture, new_format: u32) BntxError!void {
    if (!std.mem.eql(u8, try bytes.sliceAt(data, texture.info_offset, texture.info_offset + 4), texture_info_magic)) return error.InvalidData;
    bytes.putU32(data, texture.info_offset + 0x1C, new_format);
}

/// The texture named `name` in BNTX file `data`, or null when the file has none by that name.
pub fn findTexture(data: []const u8, name: []const u8) BntxError!?Texture {
    const count = try textureCount(data);
    var index: u32 = 0;
    while (index < count) : (index += 1) {
        const texture = try textureAt(data, index);
        if (std.mem.eql(u8, texture.name, name)) return texture;
    }
    return null;
}

test "block linear offsets follow the Switch 2 GOB layout" {
    // inside the first GOB: y0 is bit 0 of the element index, y1 bit 1, x0 bit 2, y2 bit 3, x1 bit 4
    try std.testing.expectEqual(@as(usize, 0), blockLinearOffset(0, 0, 366, 16));
    try std.testing.expectEqual(@as(usize, 16), blockLinearOffset(0, 1, 366, 16));
    try std.testing.expectEqual(@as(usize, 32), blockLinearOffset(0, 2, 366, 16));
    try std.testing.expectEqual(@as(usize, 64), blockLinearOffset(1, 0, 366, 16));
    try std.testing.expectEqual(@as(usize, 128), blockLinearOffset(0, 4, 366, 16));
    try std.testing.expectEqual(@as(usize, 256), blockLinearOffset(2, 0, 366, 16));
    try std.testing.expectEqual(@as(usize, 496), blockLinearOffset(3, 7, 366, 16));
    // the next GOB down in the same block, then the next GOB column (a whole block of 16 GOBs further)
    try std.testing.expectEqual(@as(usize, 512), blockLinearOffset(0, 8, 366, 16));
    try std.testing.expectEqual(@as(usize, 512 * 16), blockLinearOffset(4, 0, 366, 16));
    // the next row of blocks: past all 92 GOB columns of 16 GOBs (the Title logo text: 366 blocks wide)
    try std.testing.expectEqual(@as(usize, 512 * 16 * 92), blockLinearOffset(0, 128, 366, 16));
}
