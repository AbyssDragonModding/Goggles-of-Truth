//! The screen's hearts and magic meter colors (Cosmetics tab, the HUD section).
//!
//! Where the color is. The hearts and the magic meter are pictures in the Common layout's texture archive
//! (UI/Layout2Archive/Common...bntx.zs, 244 MB unpacked, the same archive the title screen's subtitle is drawn into:
//! titlelogo.zig), drawn as they are, with no lighting. Their color is in the pictures themselves (no layout
//! material tints them), so the pictures are recolored:
//! - Hearts: the heart (HeartW_00_ASTC4x4), its glow (HeartGlowW_00..04) and its sparkles (HeartKiraKira_00..05).
//!   The gold rim and glow of Double Defense (HeartFrame*, HeartGlowBase_*) keep their gold, and the heart piece
//!   screen's crystal hearts and the map's heart piece icons keep their own colors.
//! - Magic: the meter's fill (MpGaugeCenter_00), its glow and flash (MpGaugeGlow_*, MpGaugeFlash_*) and its sparkles
//!   (MpKiraKira_*). Its frame and grey back (MpGaugeBase*) are not colored.
//!
//! Recoloring: an image editor's Overlay blend mode, the chosen color as a solid layer over the picture (the W3C
//! Compositing and Blending spec's Overlay, `overlayChannel`), channel by channel on each texel's own color: a dark
//! channel (half or below) is multiplied with the color's (2 x base x color) and a light one screened
//! (1 - 2 x (1 - base) x (1 - color)). Darker texels stay darker (the heart's swirl and shading), and white (glow
//! cores, highlights) and black stay as they are. The picture's own color shows through, as in an image editor: a
//! blue over the red heart gives a rose or purple heart. (Until 0.8.9 the blend's base was each texel's lightness,
//! the picture turned grey, so the old color didn't mix in.) A texel's alpha is kept.
//!
//! Writing it back in place. The pictures are ASTC 4x4, which this project reads but does not write. Each is
//! written as BC3 sRGB instead (formats/bc3.zig: colors and the picture's alpha), which also keeps 4x4 texels in 16
//! bytes: every block goes back where its ASTC block was and only the texture's format word changes
//! (bntx.setFormatInPlace), so nothing else in the archive moves and its size stays the same.
//!
//! Cost. Recoloring the pictures (about 200 thousand texels) takes a few milliseconds on one thread; unpacking and
//! packing the archive is most of the time, about a second, and every seed with these colors carries a copy of the
//! archive (as every seed with the title screen's subtitle already does). Cosmetics never change where items are.

const std = @import("std");
const cosmetics_mod = @import("../settings/cosmetics.zig");
const patchset = @import("patchset.zig");
const Progress = @import("../core/Progress.zig");
const astc = @import("../formats/astc.zig");
const bc1 = @import("../formats/bc1.zig");
const bc3 = @import("../formats/bc3.zig");
const bntx = @import("../formats/bntx.zig");
const ColorOptionKey = cosmetics_mod.ColorOptionKey;
const Cosmetics = cosmetics_mod.Cosmetics;
const PatchError = patchset.PatchError;
const Allocator = std.mem.Allocator;

const texture_folder = "UI/Layout2Archive";
const common_archive_prefix = "Common.";
const texture_archive_suffix = ".bntx.zs";

/// One color option's pictures in the Common archive.
pub const HudPart = struct {
    option: ColorOptionKey,
    /// every picture tinted
    textures: []const []const u8,
};

pub const hud_parts = [_]HudPart{
    .{
        .option = .hearts,
        .textures = &.{
            "HeartW_00_ASTC4x4",
            "HeartGlowW_00",    "HeartGlowW_01",    "HeartGlowW_02",    "HeartGlowW_03",    "HeartGlowW_04",
            "HeartKiraKira_00", "HeartKiraKira_01", "HeartKiraKira_02", "HeartKiraKira_03", "HeartKiraKira_04",
            "HeartKiraKira_05",
        },
    },
    .{
        .option = .magic_meter,
        .textures = &.{
            "MpGaugeCenter_00", "MpGaugeGlow_00",  "MpGaugeGlow_01",  "MpGaugeFlash_00", "MpGaugeFlash_01",
            "MpKiraKira_00",    "MpKiraKira_01",   "MpKiraKira_02",
        },
    },
};

// ----------------------------------------------------------------------------------------------- the pictures

/// True for a picture this file can rewrite in place: ASTC 4x4, one mip level.
fn isRewritableInPlace(texture: bntx.Texture) bool {
    return texture.format >> 8 == bntx.format_astc_4x4_type and texture.mip_count == 1;
}

/// One channel of the Overlay blend: `base` (0-1) under `top` (0-1). The W3C Compositing and Blending spec's
/// Overlay(base, top) = HardLight(top, base): Multiply(top, 2 * base) when base <= 0.5, else Screen(top, 2 * base - 1),
/// which is 1 - 2 * (1 - base) * (1 - top).
pub fn overlayChannel(base: f32, top: f32) f32 {
    return if (base <= 0.5) 2 * base * top else 1 - 2 * (1 - base) * (1 - top);
}

/// `texel` with `tint` overlaid on it (see the file's comment).
pub fn overlayTintedTexel(texel: [3]u8, tint: cosmetics_mod.Rgb) [3]u8 {
    const top = tint.toUnitFloats();
    var overlaid: [3]u8 = undefined;
    for (0..3) |channel| overlaid[channel] = byteOf(overlayChannel(unitOf(texel[channel]), top[channel]));
    return overlaid;
}

fn unitOf(channel: u8) f32 {
    return @as(f32, @floatFromInt(channel)) / 255.0;
}

fn byteOf(unit: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(unit, 0, 1) * 255.0));
}

/// Rewrites picture `texture` of BNTX file `data` in place: every texel tinted with `tint` (its alpha kept), each
/// block written as BC3 over its ASTC block, then the texture's format set to BC3 sRGB.
fn tintPictureInPlace(data: []u8, texture: bntx.Texture, tint: cosmetics_mod.Rgb) bntx.BntxError!void {
    var block_texels: [astc.max_footprint_texels]astc.Rgba = undefined;
    var colors: [bc1.texels_per_block]bc1.Rgb8 = undefined;
    var alphas: [bc1.texels_per_block]u8 = undefined;
    for (0..texture.blocksHigh()) |block_y| for (0..texture.blocksWide()) |block_x| {
        const block_offset = texture.blockOffset(@intCast(block_x), @intCast(block_y));
        if (block_offset + astc.block_size > data.len) return error.InvalidData;
        const block = data[block_offset..][0..astc.block_size];
        astc.decodeBlockOfFootprint(block, 4, 4, &block_texels);
        for (block_texels[0..bc1.texels_per_block], &colors, &alphas) |texel, *color, *alpha| {
            alpha.* = texel.a;
            color.* = overlayTintedTexel(.{ texel.r, texel.g, texel.b }, tint);
        }
        block.* = bc3.encodeBlock(&colors, &alphas);
    };
    try bntx.setFormatInPlace(data, texture, bntx.format_bc3_srgb);
}

/// Tints `part`'s pictures in BNTX file `data` (changed in place) with `chosen`. Returns how many pictures were
/// tinted; a picture that isn't in the archive or isn't ASTC 4x4 is skipped with a warning.
pub fn tintHudPart(data: []u8, part: *const HudPart, chosen: cosmetics_mod.Rgb, progress: *Progress) bntx.BntxError!usize {
    var tinted_count: usize = 0;
    for (part.textures) |texture_name| {
        const texture = (try bntx.findTexture(data, texture_name)) orelse {
            progress.log("warning: hud colors: {s} is not in the game; it keeps its color", .{texture_name});
            continue;
        };
        if (!isRewritableInPlace(texture)) {
            progress.log("warning: hud colors: {s} is not the expected kind of picture; it keeps its color", .{texture_name});
            continue;
        }
        try tintPictureInPlace(data, texture, chosen);
        tinted_count += 1;
    }
    return tinted_count;
}

// ------------------------------------------------------------------------------------------------- the patch

/// The Common texture archive's romfs path, or null when the game has none.
fn commonArchivePath(patches: *patchset.PatchSet, allocator: Allocator) error{OutOfMemory}!?[]const u8 {
    const names = patches.world.files.listDir(allocator, texture_folder) catch return null;
    for (names) |name| {
        if (std.mem.startsWith(u8, name, common_archive_prefix) and std.mem.endsWith(u8, name, texture_archive_suffix)) {
            return try std.fmt.allocPrint(allocator, "{s}/{s}", .{ texture_folder, name });
        }
    }
    return null;
}

/// Recolors the hearts and magic meter whose colors are chosen. Only warns (never fails the seed): pictures that
/// can't be read keep the game's colors.
pub fn patchHudColors(patches: *patchset.PatchSet, cosmetics: *const Cosmetics, progress: *Progress) PatchError!void {
    if (!cosmetics.changesHudColors()) return;
    // its own scratch memory: the archive is 244 MB unpacked, freed once its patched copy is handed over
    var file_arena = patches.fileArena();
    defer file_arena.deinit();
    const allocator = file_arena.allocator();
    const archive = (try commonArchivePath(patches, allocator)) orelse {
        progress.log("warning: hud colors: no {s}/{s}..{s} texture archive; the hearts and magic keep their colors", .{ texture_folder, common_archive_prefix, texture_archive_suffix });
        return;
    };
    // the latest version: the title screen's subtitle may already be drawn into it (titlelogo.zig)
    const original = try patches.readInto(allocator, archive);
    const data = allocator.dupe(u8, original.data) catch return error.OutOfMemory;
    var pictures_recolored: usize = 0;
    for (&hud_parts) |*part| {
        const chosen = cosmetics.chosenColor(part.option) orelse continue;
        pictures_recolored += tintHudPart(data, part, chosen, progress) catch |err| switch (err) {
            error.InvalidData => {
                // a picture laid out past the archive's end: nothing is written, so no half-recolored archive
                progress.log("warning: hud colors: {s} isn't laid out as expected; the hearts and magic keep their colors", .{archive});
                return;
            },
        };
    }
    if (pictures_recolored == 0) return;
    try patches.emitZs(archive, original, data);
    progress.log("Cosmetics: hearts and magic colors changed ({d} pictures)", .{pictures_recolored});
}

// ------------------------------------------------------------------------------------------------------ tests

test "every HUD part's option is a HUD option" {
    for (hud_parts) |part| try std.testing.expectEqualStrings("HUD", cosmetics_mod.colorOptionSpec(part.option).group);
}

test "the overlay tint is an image editor's Overlay: half grey becomes the color, white and black stay, darker stays darker" {
    const blue = cosmetics_mod.Rgb{ .red = 40, .green = 80, .blue = 230 };
    // a grey of half light becomes the tint (within rounding)
    const half = overlayTintedTexel(.{ 128, 128, 128 }, blue);
    for (half, [3]u8{ 40, 80, 230 }) |got, wanted| try std.testing.expect(@abs(@as(i32, got) - @as(i32, wanted)) <= 2);
    try std.testing.expectEqual([3]u8{ 255, 255, 255 }, overlayTintedTexel(.{ 255, 255, 255 }, blue));
    try std.testing.expectEqual([3]u8{ 0, 0, 0 }, overlayTintedTexel(.{ 0, 0, 0 }, blue));
    // the heart's own red-orange, channel by channel: its light red screened, its dark green and blue multiplied
    const heart = overlayTintedTexel(.{ 230, 87, 44 }, blue);
    try std.testing.expectEqual([3]u8{ 213, 55, 79 }, heart);
    // a darker swirl texel stays darker in every channel
    const swirl = overlayTintedTexel(.{ 150, 50, 30 }, blue);
    for (swirl, heart) |darker, lighter| try std.testing.expect(darker < lighter);
}

test "a picture rewritten as BC3 keeps its size and its alpha, and only its format word changes" {
    const allocator = std.testing.allocator;
    // a one-texture archive head: a BRTI at 0x40 (format at +0x1C); the picture: 4x4 blocks of 16 bytes
    const info_offset = 0x40;
    const data_offset = 0x200;
    const texture = bntx.Texture{ .name = "test", .format = 0x2d06, .width = 8, .height = 8, .block_height_gobs = 1, .mip_count = 1, .data_offset = data_offset, .data_size = 512, .info_offset = info_offset };
    const data = try allocator.alloc(u8, data_offset + 512);
    defer allocator.free(data);
    @memset(data, 0);
    @memcpy(data[info_offset..][0..4], "BRTI");
    std.mem.writeInt(u32, data[info_offset + 0x1C ..][0..4], 0x2d06, .little);
    const heart_red = astc.solidBlock(.{ .r = 230, .g = 87, .b = 44, .a = 200 });
    for (0..2) |block_y| for (0..2) |block_x| {
        data[texture.blockOffset(@intCast(block_x), @intCast(block_y))..][0..astc.block_size].* = heart_red;
    };
    const before = try allocator.dupe(u8, data);
    defer allocator.free(before);
    try tintPictureInPlace(data, texture, .{ .red = 40, .green = 80, .blue = 230 });
    try std.testing.expectEqual(@as(u32, bntx.format_bc3_srgb), std.mem.readInt(u32, data[info_offset + 0x1C ..][0..4], .little));
    const decoded = bc3.decodeBlock(data[texture.blockOffset(1, 1)..][0..bc3.block_size]);
    for (decoded.alphas) |alpha| try std.testing.expectEqual(@as(u8, 200), alpha);
    // the overlaid heart color (the overlay test's), within BC3's 5-6-5 rounding
    const overlaid = overlayTintedTexel(.{ 230, 87, 44 }, .{ .red = 40, .green = 80, .blue = 230 });
    for (decoded.texels) |texel| for (texel, overlaid) |got, wanted| try std.testing.expect(@abs(@as(i32, got) - @as(i32, wanted)) <= 8);
    // nothing outside the BRTI's format word and the picture changed
    try std.testing.expectEqualSlices(u8, before[0 .. info_offset + 0x1C], data[0 .. info_offset + 0x1C]);
    try std.testing.expectEqualSlices(u8, before[info_offset + 0x20 .. data_offset], data[info_offset + 0x20 .. data_offset]);
}
