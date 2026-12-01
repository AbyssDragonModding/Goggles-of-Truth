//! Writing PNG pictures (the Checklist tab's item icons, cached by Scan Game): 8-bit RGBA, not interlaced, every row
//! with filter 0 (none), the pixels in one zlib stream (std's deflate) in one IDAT chunk.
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
