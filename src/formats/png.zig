//! Writing PNG pictures (the Checklist tab's item icons, cached by Scan Game): 8-bit RGBA, not interlaced, every row
//! with filter 0 (none), the pixels in one zlib stream (std's deflate) in one IDAT chunk. Reading them back
//! (`decodeRgba`, for the in-game overlay, which has no picture library): 8-bit RGBA, not interlaced, any row filter.
//!
//! The format (PNG specification): the 8-byte signature, then chunks of a big-endian length, a 4-byte type, the data
//! and a CRC-32 of type and data: IHDR (width, height, bit depth 8, colour type 6 = RGBA, compression 0, filter 0,
//! interlace 0), IDAT, IEND.

const std = @import("std");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;

const signature = "\x89PNG\r\n\x1a\n";
const bytes_per_pixel = 4;
/// colour type 6: red, green, blue and alpha
const color_type_rgba: u8 = 6;

pub const EncodeError = error{OutOfMemory};

/// The PNG file of the `width` x `height` RGBA picture `rgba` (rows top to bottom). In `allocator`.
pub fn encodeRgba(allocator: Allocator, rgba: []const u8, width: u32, height: u32) EncodeError![]u8 {
    std.debug.assert(rgba.len == @as(usize, width) * height * bytes_per_pixel);

    // the rows, each after its filter byte (0: none)
    const row_bytes = @as(usize, width) * bytes_per_pixel;
    const filtered = try allocator.alloc(u8, (row_bytes + 1) * height);
    defer allocator.free(filtered);
    for (0..height) |row| {
        filtered[row * (row_bytes + 1)] = 0;
        @memcpy(filtered[row * (row_bytes + 1) + 1 ..][0..row_bytes], rgba[row * row_bytes ..][0..row_bytes]);
    }
    const compressed = try zlibCompress(allocator, filtered);
    defer allocator.free(compressed);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, signature);
    var header: [13]u8 = undefined;
    std.mem.writeInt(u32, header[0..4], width, .big);
    std.mem.writeInt(u32, header[4..8], height, .big);
    header[8] = 8; // bits per channel
    header[9] = color_type_rgba;
    header[10] = 0; // deflate
    header[11] = 0; // adaptive filtering (each row says its filter)
    header[12] = 0; // not interlaced
    try appendChunk(allocator, &out, "IHDR", &header);
    try appendChunk(allocator, &out, "IDAT", compressed);
    try appendChunk(allocator, &out, "IEND", "");
    return out.toOwnedSlice(allocator);
}

/// `data` as a zlib stream. In `allocator`.
fn zlibCompress(allocator: Allocator, data: []const u8) EncodeError![]u8 {
    // the compressor needs room for at least its header in the output's buffer from the start
    var output = std.Io.Writer.Allocating.initCapacity(allocator, data.len / 2 + 64) catch return error.OutOfMemory;
    defer output.deinit();
    const window = try allocator.alloc(u8, flate.max_window_len);
    defer allocator.free(window);
    // an allocating writer fails only when it runs out of memory (it says WriteFailed), so that is what is returned
    var compressor = flate.Compress.init(&output.writer, window, .zlib, .default) catch return error.OutOfMemory;
    compressor.writer.writeAll(data) catch return error.OutOfMemory;
    compressor.finish() catch return error.OutOfMemory;
    return output.toOwnedSlice() catch return error.OutOfMemory;
}

fn appendChunk(allocator: Allocator, out: *std.ArrayList(u8), chunk_type: *const [4]u8, data: []const u8) EncodeError!void {
    var length: [4]u8 = undefined;
    std.mem.writeInt(u32, &length, @intCast(data.len), .big);
    try out.appendSlice(allocator, &length);
    try out.appendSlice(allocator, chunk_type);
    try out.appendSlice(allocator, data);
    var crc = std.hash.Crc32.init();
    crc.update(chunk_type);
    crc.update(data);
    var crc_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &crc_bytes, crc.final(), .big);
    try out.appendSlice(allocator, &crc_bytes);
}

pub const DecodeError = error{ OutOfMemory, NotPng, UnsupportedPng };

/// An RGBA picture read from a PNG file: `pixels` holds `width` x `height` x 4 bytes, rows top to bottom.
pub const DecodedPicture = struct {
    width: u32,
    height: u32,
    pixels: []u8,
};

/// The pixels of PNG file `file`, which must be 8-bit RGBA and not interlaced (what `encodeRgba` writes; any row
/// filter is undone). In `allocator`. NotPng: not a PNG or cut short; UnsupportedPng: another colour type or depth.
pub fn decodeRgba(allocator: Allocator, file: []const u8) DecodeError!DecodedPicture {
    if (file.len < signature.len or !std.mem.eql(u8, file[0..signature.len], signature)) return error.NotPng;
    var width: u32 = 0;
    var height: u32 = 0;
    var compressed: std.ArrayList(u8) = .empty;
    defer compressed.deinit(allocator);
    var offset: usize = signature.len;
    while (offset + 12 <= file.len) {
        const length = std.mem.readInt(u32, file[offset..][0..4], .big);
        const chunk_type = file[offset + 4 ..][0..4];
        if (offset + 12 + @as(usize, length) > file.len) return error.NotPng;
        const data = file[offset + 8 ..][0..length];
        if (std.mem.eql(u8, chunk_type, "IHDR")) {
            if (data.len < 13) return error.NotPng;
            width = std.mem.readInt(u32, data[0..4], .big);
            height = std.mem.readInt(u32, data[4..8], .big);
            if (data[8] != 8 or data[9] != color_type_rgba or data[12] != 0) return error.UnsupportedPng;
        } else if (std.mem.eql(u8, chunk_type, "IDAT")) {
            try compressed.appendSlice(allocator, data);
        } else if (std.mem.eql(u8, chunk_type, "IEND")) break;
        offset += 12 + @as(usize, length);
    }
    // why a limit: the icons are small, and a broken header must not ask for gigabytes
    if (width == 0 or height == 0 or width > 4096 or height > 4096) return error.NotPng;

    const row_bytes = @as(usize, width) * bytes_per_pixel;
    const filtered = try allocator.alloc(u8, (row_bytes + 1) * height);
    defer allocator.free(filtered);
    var input: std.Io.Reader = .fixed(compressed.items);
    const window = try allocator.alloc(u8, flate.max_window_len);
    defer allocator.free(window);
    var decompressor: flate.Decompress = .init(&input, .zlib, window);
    decompressor.reader.readSliceAll(filtered) catch return error.NotPng;

    const pixels = try allocator.alloc(u8, row_bytes * height);
    errdefer allocator.free(pixels);
    for (0..height) |row| {
        const filter = filtered[row * (row_bytes + 1)];
        const source = filtered[row * (row_bytes + 1) + 1 ..][0..row_bytes];
        const target = pixels[row * row_bytes ..][0..row_bytes];
        const above: ?[]const u8 = if (row > 0) pixels[(row - 1) * row_bytes ..][0..row_bytes] else null;
        for (0..row_bytes) |i| {
            const left: u8 = if (i >= bytes_per_pixel) target[i - bytes_per_pixel] else 0;
            const up: u8 = if (above) |previous| previous[i] else 0;
            const up_left: u8 = if (above != null and i >= bytes_per_pixel) above.?[i - bytes_per_pixel] else 0;
            const predicted: u8 = switch (filter) {
                0 => 0,
                1 => left,
                2 => up,
                3 => @intCast((@as(u16, left) + up) / 2),
                4 => paethPredictor(left, up, up_left),
                else => return error.UnsupportedPng,
            };
            target[i] = source[i] +% predicted;
        }
    }
    return .{ .width = width, .height = height, .pixels = pixels };
}

/// PNG's Paeth filter: whichever of left, up and up-left is nearest to left + up - up-left.
fn paethPredictor(left: u8, up: u8, up_left: u8) u8 {
    const estimate: i16 = @as(i16, left) + up - up_left;
    const left_distance = @abs(estimate - left);
    const up_distance = @abs(estimate - up);
    const up_left_distance = @abs(estimate - up_left);
    if (left_distance <= up_distance and left_distance <= up_left_distance) return left;
    if (up_distance <= up_left_distance) return up;
    return up_left;
}

test "a PNG read back gives the pixels it was written with" {
    const allocator = std.testing.allocator;
    const pixels = [_]u8{ 255, 0, 0, 255, 0, 0, 255, 128, 1, 2, 3, 4, 250, 251, 252, 253 };
    const file = try encodeRgba(allocator, &pixels, 2, 2);
    defer allocator.free(file);
    const picture = try decodeRgba(allocator, file);
    defer allocator.free(picture.pixels);
    try std.testing.expectEqual(@as(u32, 2), picture.width);
    try std.testing.expectEqual(@as(u32, 2), picture.height);
    try std.testing.expectEqualSlices(u8, &pixels, picture.pixels);
    try std.testing.expectError(error.NotPng, decodeRgba(allocator, "not a png"));
}

test "a PNG has its signature, header and a zlib stream that unpacks to the rows" {
    const allocator = std.testing.allocator;
    // 2 x 1: red, then half-transparent blue
    const pixels = [_]u8{ 255, 0, 0, 255, 0, 0, 255, 128 };
    const file = try encodeRgba(allocator, &pixels, 2, 1);
    defer allocator.free(file);
    try std.testing.expectEqualStrings(signature, file[0..8]);
    try std.testing.expectEqualStrings("IHDR", file[12..16]);
    try std.testing.expectEqual(@as(u32, 2), std.mem.readInt(u32, file[16..20], .big));
    try std.testing.expectEqualStrings("IEND", file[file.len - 8 .. file.len - 4]);

    const idat_length = std.mem.readInt(u32, file[33..37], .big);
    try std.testing.expectEqualStrings("IDAT", file[37..41]);
    var input: std.Io.Reader = .fixed(file[41..][0..idat_length]);
    var window: [flate.max_window_len]u8 = undefined;
    var decompressor: flate.Decompress = .init(&input, .zlib, &window);
    var unpacked: [9]u8 = undefined;
    try decompressor.reader.readSliceAll(&unpacked);
    try std.testing.expectEqualSlices(u8, &([_]u8{0} ++ pixels), &unpacked);
}
