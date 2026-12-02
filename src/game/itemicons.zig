//! The Checklist tab's item icons, taken from the game by Scan Game and kept as PNG files in the randomizer's cache
//! folder (cache/item_icons next to the program): each icon in colour (<name>.png, for what the player has) and in
//! grayscale (<name>_gray.png, for what they don't have yet).
//!
//! Where they come from:
//! - UI/Tex/Icon/<pouch actor>.bntx.zs: one texture per item (Item_Hookshot, Armor_Child_Mask_Bunny...);
//! - the Common layout archive (UI/Layout2Archive/Common.*.bntx.zs): the songs (OcarinaMelodyIcon_00..12, in the
//!   order Zelda's Lullaby, Epona's Song, Saria's Song, Sun's Song, Song of Time, Song of Storms, the Scarecrow's,
//!   Minuet, Bolero, Serenade, Requiem, Nocturne, Prelude) and the Spiritual Stones and Medallions
//!   (DataFileImportantIcon_00..08: Kokiri Emerald, Goron Ruby, Zora Sapphire, then the Light, Forest, Fire, Water,
//!   Spirit and Shadow Medallions), and the Piece of Heart's heart (CollectHeartPiece_00..03: a quarter, a half,
//!   three quarters, empty; CollectHeartBase_00: whole). Matched by looking at the pictures.
//! Every one is ASTC 4x4 (formats/astc.zig decodes it), block linear in the Switch 2 layout (formats/bntx.zig).
//! An icon is scaled down to at most `max_icon_side` pixels: the tab shows them at 16..128 pixels, and the game's are
//! up to 341 pixels square, which would take ~150 MB as textures.
//!
//! The files are read and unpacked on the calling thread (the game's file access is shared); the decoding, scaling and
//! PNG packing run on about 75% of the CPU cores (core/threads.zig, AGENTS.md). A marker file says the folder is
//! complete, so later scans don't extract again; `format_version` changes when what is written changes.

const std = @import("std");
const astc = @import("../formats/astc.zig");
const bntx = @import("../formats/bntx.zig");
const png = @import("../formats/png.zig");
const fsmod = @import("../core/fs.zig");
const threads = @import("../core/threads.zig");
const Progress = @import("../core/Progress.zig");
const World = @import("world.zig").World;
const Allocator = std.mem.Allocator;

/// The cache folder's subfolder for the icons.
pub const cache_folder_parts = [_][]const u8{ "cache", "item_icons" };
/// The grayscale copy of icon <name> is <name><gray_suffix>.png.
pub const gray_suffix = "_gray";
/// Written last; holds `format_version`.
pub const done_marker_name = "extracted.txt";
pub const format_version = "2";
/// The largest side an icon is kept at.
pub const max_icon_side = 128;

const icon_folder = "UI/Tex/Icon";
const icon_file_suffix = ".bntx.zs";
const layout_archive_folder = "UI/Layout2Archive";
const common_archive_prefix = "Common.";
/// The Common archive's textures that are icons the tab uses.
const common_icon_prefixes = [_][]const u8{ "OcarinaMelodyIcon_", "DataFileImportantIcon_", "CollectHeartPiece_", "CollectHeartBase_" };

pub const ExtractError = error{ OutOfMemory, GameFiles, InvalidData, CacheNotWritable };

/// An RGBA picture, rows top to bottom.
pub const Image = struct {
    width: u32,
    height: u32,
    rgba: []u8,

    pub fn deinit(self: Image, allocator: Allocator) void {
        allocator.free(self.rgba);
    }
};

/// The icon cache folder of the randomizer in `app_dir`. In `allocator`.
pub fn cacheFolder(allocator: Allocator, app_dir: []const u8) error{OutOfMemory}![]u8 {
    return fsmod.join(allocator, &.{ app_dir, cache_folder_parts[0], cache_folder_parts[1] });
}

/// True when `folder` holds a complete extraction of this format.
pub fn iconsReady(allocator: Allocator, fs: fsmod.Fs, folder: []const u8) bool {
    const marker = fsmod.join(allocator, &.{ folder, done_marker_name }) catch return false;
    defer allocator.free(marker);
    const text = fs.readAll(allocator, marker) catch return false;
    defer allocator.free(text);
    return std.mem.eql(u8, std.mem.trim(u8, text, " \r\n"), format_version);
}

// ----------------------------------------------------------------------------------------------- the pictures

/// Texture `texture` of BNTX file `data` (ASTC 4x4, level 0) as RGBA, with the texture's channel mapping applied.
pub fn decodeTexture(allocator: Allocator, data: []const u8, texture: bntx.Texture) (error{ OutOfMemory, InvalidData })!Image {
    if (texture.format >> 8 != bntx.format_astc_4x4_type) return error.InvalidData;
    if (texture.width == 0 or texture.height == 0) return error.InvalidData;
    const rgba = try allocator.alloc(u8, @as(usize, texture.width) * texture.height * 4);
    errdefer allocator.free(rgba);
    var texels: [astc.texels_per_block]astc.Rgba = undefined;
    for (0..texture.blocksHigh()) |block_y| for (0..texture.blocksWide()) |block_x| {
        const offset = texture.blockOffset(@intCast(block_x), @intCast(block_y));
        if (offset + astc.block_size > data.len) return error.InvalidData;
        astc.decodeBlock(data[offset..][0..astc.block_size], &texels);
        for (0..astc.block_texels) |ty| for (0..astc.block_texels) |tx| {
            const x = block_x * astc.block_texels + tx;
            const y = block_y * astc.block_texels + ty;
            if (x >= texture.width or y >= texture.height) continue;
            const texel = texels[ty * astc.block_texels + tx];
            const stored = [4]u8{ texel.r, texel.g, texel.b, texel.a };
            const at = (y * texture.width + x) * 4;
            for (0..4) |channel| {
                rgba[at + channel] = switch (texture.channel_sources[channel]) {
                    0 => 0,
                    1 => 255,
                    2...5 => |source| stored[source - 2],
                    else => stored[channel],
                };
            }
        };
    };
    return .{ .width = texture.width, .height = texture.height, .rgba = rgba };
}

/// `image` scaled down so its longer side is at most `max_side` (an area average, weighted by alpha so transparent
/// pixels don't darken the edges); a copy when it is small enough already. In `allocator`.
pub fn scaleDown(allocator: Allocator, image: Image, max_side: u32) error{OutOfMemory}!Image {
    const longer = @max(image.width, image.height);
    if (longer <= max_side) return .{ .width = image.width, .height = image.height, .rgba = try allocator.dupe(u8, image.rgba) };
    const width = @max(1, image.width * max_side / longer);
    const height = @max(1, image.height * max_side / longer);
    const rgba = try allocator.alloc(u8, @as(usize, width) * height * 4);
    for (0..height) |y| for (0..width) |x| {
        // the source pixels this one covers
        const x0 = x * image.width / width;
        const x1 = @max(x0 + 1, (x + 1) * image.width / width);
        const y0 = y * image.height / height;
        const y1 = @max(y0 + 1, (y + 1) * image.height / height);
        var sums: [3]u64 = .{ 0, 0, 0 };
        var alpha_sum: u64 = 0;
        for (y0..y1) |sy| for (x0..x1) |sx| {
            const at = (sy * image.width + sx) * 4;
            const alpha: u64 = image.rgba[at + 3];
            for (0..3) |channel| sums[channel] += @as(u64, image.rgba[at + channel]) * alpha;
            alpha_sum += alpha;
        };
        const count: u64 = (x1 - x0) * (y1 - y0);
        const out = (y * width + x) * 4;
        for (0..3) |channel| rgba[out + channel] = if (alpha_sum == 0) 0 else @intCast(sums[channel] / alpha_sum);
        rgba[out + 3] = @intCast(alpha_sum / count);
    };
    return .{ .width = width, .height = height, .rgba = rgba };
}

/// A grayscale copy of `image` that keeps its transparency (luma by ITU-R 601: 0.299 R + 0.587 G + 0.114 B). In
/// `allocator`.
pub fn grayscale(allocator: Allocator, image: Image) error{OutOfMemory}!Image {
    const rgba = try allocator.dupe(u8, image.rgba);
    var at: usize = 0;
    while (at < rgba.len) : (at += 4) {
        const luma: u32 = (@as(u32, rgba[at]) * 299 + @as(u32, rgba[at + 1]) * 587 + @as(u32, rgba[at + 2]) * 114) / 1000;
        rgba[at] = @intCast(luma);
        rgba[at + 1] = @intCast(luma);
        rgba[at + 2] = @intCast(luma);
    }
    return .{ .width = image.width, .height = image.height, .rgba = rgba };
}

// ---------------------------------------------------------------------------------------------- the extraction

/// One icon to make: its texture in its (unpacked) archive, and the PNG files made from it.
const IconJob = struct {
    name: []const u8,
    archive: []const u8,
    texture: bntx.Texture,
    color_png: ?[]u8 = null,
    gray_png: ?[]u8 = null,
};

/// The jobs, shared by the worker threads; each takes the next job by `next_job`.
const JobQueue = struct {
    jobs: []IconJob,
    next_job: std.atomic.Value(usize) = .init(0),
    /// thread-safe (std.heap.smp_allocator): each worker allocates its own pictures
    allocator: Allocator,
    max_side: u32,

    fn work(queue: *JobQueue) void {
        while (true) {
            const index = queue.next_job.fetchAdd(1, .monotonic);
            if (index >= queue.jobs.len) return;
            makePngs(queue.allocator, &queue.jobs[index], queue.max_side);
        }
    }
};

/// Job `job`'s colour and grayscale PNG files; left null when its texture can't be decoded (that icon is skipped).
fn makePngs(allocator: Allocator, job: *IconJob, max_side: u32) void {
    const full = decodeTexture(allocator, job.archive, job.texture) catch return;
    defer full.deinit(allocator);
    const small = scaleDown(allocator, full, max_side) catch return;
    defer small.deinit(allocator);
    const gray = grayscale(allocator, small) catch return;
    defer gray.deinit(allocator);
    const color_png = png.encodeRgba(allocator, small.rgba, small.width, small.height) catch return;
    const gray_png = png.encodeRgba(allocator, gray.rgba, gray.width, gray.height) catch {
        allocator.free(color_png);
        return;
    };
    job.color_png = color_png;
    job.gray_png = gray_png;
}

/// Extracts the item icons of scanned game `world` into `folder` (colour and grayscale PNGs, then the marker).
/// Each is scaled down to at most `max_side` pixels (`max_icon_side` for the tab). Returns how many icons were
/// written. `gpa` must be thread-safe (the workers allocate with it).
pub fn extractItemIcons(gpa: Allocator, fs: fsmod.Fs, world: *World, folder: []const u8, max_side: u32, progress: *Progress) ExtractError!usize {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var jobs: std.ArrayList(IconJob) = .empty;

    // the item icons: one texture per file
    const names = world.files.listDir(arena, icon_folder) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.GameFiles,
    };
    for (names) |name| {
        if (!std.mem.endsWith(u8, name, icon_file_suffix)) continue;
        const rel = try fsmod.join(arena, &.{ icon_folder, name });
        const data = (world.readZs(arena, rel) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        }).data;
        if ((bntx.textureCount(data) catch 0) == 0) continue;
        const texture = bntx.textureAt(data, 0) catch continue;
        try jobs.append(arena, .{ .name = name[0 .. name.len - icon_file_suffix.len], .archive = data, .texture = texture });
    }

    // the songs, stones and medallions from the Common layout archive (244 MB unpacked, kept until the end)
    const layout_names = world.files.listDir(arena, layout_archive_folder) catch &.{};
    for (layout_names) |name| {
        if (!std.mem.startsWith(u8, name, common_archive_prefix) or !std.mem.endsWith(u8, name, icon_file_suffix)) continue;
        const rel = try fsmod.join(arena, &.{ layout_archive_folder, name });
        const data = (world.readZs(arena, rel) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        }).data;
        const count = bntx.textureCount(data) catch continue;
        for (0..count) |index| {
            const texture = bntx.textureAt(data, @intCast(index)) catch continue;
            for (common_icon_prefixes) |prefix| {
                if (std.mem.startsWith(u8, texture.name, prefix)) try jobs.append(arena, .{ .name = texture.name, .archive = data, .texture = texture });
            }
        }
        break;
    }
    if (jobs.items.len == 0) return error.InvalidData;

    // decode on ~75% of the cores (never more threads than icons); the calling thread works too
    var queue = JobQueue{ .jobs = jobs.items, .allocator = gpa, .max_side = max_side };
    const thread_count = @min(threads.targetThreadCount(), jobs.items.len);
    var workers: std.ArrayList(std.Thread) = .empty;
    for (1..thread_count) |_| {
        // why carry on without it: a thread that can't start only makes the extraction slower
        const worker = std.Thread.spawn(.{}, JobQueue.work, .{&queue}) catch break;
        try workers.append(arena, worker);
    }
    queue.work();
    for (workers.items) |worker| worker.join();

    fs.makePath(folder) catch return error.CacheNotWritable;
    var written: usize = 0;
    for (jobs.items) |job| {
        const color_png = job.color_png orelse continue;
        defer gpa.free(color_png);
        const gray_png = job.gray_png.?;
        defer gpa.free(gray_png);
        const color_path = try std.fmt.allocPrint(arena, "{s}/{s}.png", .{ folder, job.name });
        const gray_path = try std.fmt.allocPrint(arena, "{s}/{s}" ++ gray_suffix ++ ".png", .{ folder, job.name });
        fs.writeAtomic(arena, color_path, color_png) catch return error.CacheNotWritable;
        fs.writeAtomic(arena, gray_path, gray_png) catch return error.CacheNotWritable;
        written += 1;
    }
    const marker = try fsmod.join(arena, &.{ folder, done_marker_name });
    fs.writeAtomic(arena, marker, format_version) catch return error.CacheNotWritable;
    progress.log("Checklist: {d} item icons taken from the game ({d} threads)", .{ written, thread_count });
    return written;
}

test "scaling down averages by alpha and keeps small pictures as they are" {
    const allocator = std.testing.allocator;
    // 2 x 2: two opaque red pixels and two transparent black ones -> one pixel, red at half alpha
    var pixels = [_]u8{ 255, 0, 0, 255, 0, 0, 0, 0, 255, 0, 0, 255, 0, 0, 0, 0 };
    const image = Image{ .width = 2, .height = 2, .rgba = &pixels };
    const small = try scaleDown(allocator, image, 1);
    defer small.deinit(allocator);
    try std.testing.expectEqual(@as(u32, 1), small.width);
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 127 }, small.rgba);
    const same = try scaleDown(allocator, image, 4);
    defer same.deinit(allocator);
    try std.testing.expectEqualSlices(u8, &pixels, same.rgba);
}

test "grayscale keeps alpha" {
    const allocator = std.testing.allocator;
    var pixels = [_]u8{ 255, 0, 0, 77 };
    const gray = try grayscale(allocator, .{ .width = 1, .height = 1, .rgba = &pixels });
    defer gray.deinit(allocator);
    try std.testing.expectEqualSlices(u8, &.{ 76, 76, 76, 77 }, gray.rgba);
}
