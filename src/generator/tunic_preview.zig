//! The tunic previews of the window's Cosmetics page: resting the cursor on a tunic's color swatch, or choosing its
//! color in the color picker, shows the texture that color changes, blended in by the chosen Blend Mode as a seed
//! would get it.
//!
//! What is shown. Each tunic color changes one texture of the adult tunic (`tunic_previews`, one tile each): its
//! Leather (the vest and cap), its Cloth (the Kokiri cloth tile, or the Goron cloth with its gold Threading on it:
//! both Goron colors show that one), its Threading or its Linens (`tileIndexOfOption`). A tile is the whole texture
//! (its UV layout), made smaller. The recolor is the generator's own (tunic_colors.recolorPicture): the same parts,
//! fabric shares and blend, with every color the texture holds.
//!
//! Cost and caching (AGENTS.md). Reading and decoding the textures takes a moment (about 15 million texels of ASTC
//! in all), so `PreviewPictures.load` does it once, on several threads (about 75% of the cores, one texture each),
//! and keeps each texture halved down to about `tile_size`: blending a tile afterwards takes well under a
//! millisecond. The window keeps the loaded pictures until the game it points at changes.

const std = @import("std");
const cosmetics_mod = @import("../settings/cosmetics.zig");
const tunic_colors = @import("tunic_colors.zig");
const gamefiles = @import("../game/gamefiles.zig");
const zstd = @import("../formats/zstd.zig");
const fsmod = @import("../core/fs.zig");
const threads = @import("../core/threads.zig");
const Progress = @import("../core/Progress.zig");
const Picture = tunic_colors.Picture;
const Allocator = std.mem.Allocator;

/// A tile's picture is halved until halving again would make it smaller than this (so its larger side is from
/// `tile_size` to just under twice it).
pub const tile_size = 256;

/// One tile of a preview: a tunic texture and the parts it holds.
pub const PreviewTile = struct {
    /// one of tunic_colors.tunic_textures' files
    file: []const u8,
    label: []const u8,
};

/// One tunic's preview: what the swatches of its Cosmetics row show.
pub const TunicPreview = struct {
    /// the cosmetics.color_row_specs id of the tunic's row
    row_id: []const u8,
    title: []const u8,
    tiles: []const PreviewTile,
};

pub const max_tiles = 4;

pub const tunic_previews = [_]TunicPreview{
    .{ .row_id = "kokiri_tunic", .title = "Kokiri Tunic", .tiles = &.{
        .{ .file = "Tex/Mt_Vest_Player_Adult_Alb.bntx.zs", .label = "Leather" },
        .{ .file = "Tex/Angin_Tile_A_Alb.bntx.zs", .label = "Cloth" },
        .{ .file = "Tex/Mt_Angin_Acs_Player_Adult_Alb.bntx.zs", .label = "Threading" },
        .{ .file = "Tex/Mt_Inner_Player_Adult_Alb.bntx.zs", .label = "Linens" },
    } },
    .{ .row_id = "goron_tunic", .title = "Goron Tunic", .tiles = &.{
        .{ .file = "Tex/Mt_Vest_Armor_Adult_Goron_Alb.bntx.zs", .label = "Leather" },
        // why one tile for two parts: the red cloth and its gold trim are one texture
        .{ .file = "Tex/Mt_Angin_Armor_Adult_Goron_Alb.bntx.zs", .label = "Cloth and Threading" },
        .{ .file = "Tex/Mt_Inner_Armor_Adult_Goron_Alb.bntx.zs", .label = "Linens" },
    } },
    .{ .row_id = "zora_tunic", .title = "Zora Tunic", .tiles = &.{
        .{ .file = "Tex/Mt_Vest_Armor_Adult_Zora_Alb.bntx.zs", .label = "Leather" },
        .{ .file = "Tex/Mt_Angin_Armor_Adult_Zora_Alb.bntx.zs", .label = "Cloth" },
        .{ .file = "Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb.bntx.zs", .label = "Threading" },
        .{ .file = "Tex/Mt_Inner_Armor_Adult_Zora_Alb.bntx.zs", .label = "Linens" },
    } },
};

comptime {
    for (tunic_previews) |preview| {
        if (preview.tiles.len > max_tiles) @compileError("a tunic preview has more than max_tiles tiles");
        if (cosmetics_mod.colorRowIndex(preview.row_id) == null) @compileError("tunic preview " ++ preview.row_id ++ " names no color row");
        for (preview.tiles) |tile| _ = tunicTextureOfFile(tile.file);
    }
}

/// The tunic_colors.tunic_textures entry of `file` (a compile error when there is none).
fn tunicTextureOfFile(comptime file: []const u8) *const tunic_colors.TunicTexture {
    for (&tunic_colors.tunic_textures) |*tunic| {
        if (std.mem.eql(u8, tunic.file, file)) return tunic;
    }
    @compileError("tunic preview texture " ++ file ++ " is not in tunic_colors.tunic_textures");
}

/// The index into `tunic_previews` of the preview whose row holds color option `key`; null for a color that isn't
/// a tunic's.
pub fn previewIndexOfOption(key: cosmetics_mod.ColorOptionKey) ?usize {
    const row_id = cosmetics_mod.colorOptionSpec(key).row_id orelse return null;
    for (tunic_previews, 0..) |preview, preview_index| {
        if (std.mem.eql(u8, preview.row_id, row_id)) return preview_index;
    }
    return null;
}

/// The tile of preview `preview_index` whose texture color option `key` changes; null when none does.
pub fn tileIndexOfOption(preview_index: usize, key: cosmetics_mod.ColorOptionKey) ?usize {
    for (0..tunic_previews[preview_index].tiles.len) |tile_index| {
        for (tunicTextureOfTile(preview_index, tile_index).parts) |part| {
            if (part.option == key) return tile_index;
        }
    }
    return null;
}

/// A tile ready to show: tightly packed RGBA8 (straight alpha), row by row.
pub const RgbaTile = struct {
    pixels: []u8,
    width: usize,
    height: usize,
};

pub const LoadError = error{
    OutOfMemory,
    /// the window's game path isn't a game (or none is chosen yet)
    NoGame,
    /// the game's texture dictionary (Pack/ZsDic.pack.zs) couldn't be read
    Unreadable,
};

/// Every preview's textures, decoded and made small (see the file's comment). A tile whose texture couldn't be read
/// is null.
pub const PreviewPictures = struct {
    arena: std.heap.ArenaAllocator,
    pictures: [tunic_previews.len][max_tiles]?Picture,

    /// Reads, decodes and shrinks every preview texture of the game at `game_path` (an extracted romfs folder or a
    /// .nup), on several threads. Slow (about a second): call it off the window's thread.
    pub fn load(gpa: Allocator, fs: fsmod.Fs, game_path: []const u8) LoadError!PreviewPictures {
        var progress = Progress.silent();
        const files = gamefiles.GameFiles.open(gpa, fs, game_path, &progress) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.NoGame,
        };
        defer files.deinit();
        const dictionary_pack = files.read(gpa, "Pack/ZsDic.pack.zs") catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.Unreadable,
        };
        defer gpa.free(dictionary_pack);
        var decompressor = zstd.Context.init(gpa, dictionary_pack) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.Unreadable,
        };
        defer decompressor.deinit();

        var self = PreviewPictures{ .arena = std.heap.ArenaAllocator.init(gpa), .pictures = @splat(@splat(null)) };
        errdefer self.arena.deinit();

        // reading and unpacking one file at a time (the .nup reader and the decompressor are not shared between
        // threads); decoding, the slow part, on several threads
        var jobs: [tunic_previews.len * max_tiles]DecodeJob = undefined;
        var job_count: usize = 0;
        defer for (jobs[0..job_count]) |*job| job.arena.deinit();
        for (tunic_previews, 0..) |preview, preview_index| {
            for (preview.tiles, 0..) |tile, tile_index| {
                var job = DecodeJob{ .preview_index = preview_index, .tile_index = tile_index, .arena = std.heap.ArenaAllocator.init(std.heap.page_allocator) };
                const raw = files.read(job.arena.allocator(), tile.file) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => {
                        // a missing texture leaves its tile empty
                        job.arena.deinit();
                        continue;
                    },
                };
                const unpacked = decompressor.decompress(job.arena.allocator(), raw) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => {
                        job.arena.deinit();
                        continue;
                    },
                };
                job.bntx_data = unpacked.data;
                jobs[job_count] = job;
                job_count += 1;
            }
        }

        var queue = DecodeQueue{ .jobs = jobs[0..job_count] };
        const extra_thread_count = @min(threads.targetThreadCount(), job_count) -| 1;
        var worker_threads: [jobs.len]std.Thread = undefined;
        var started: usize = 0;
        while (started < extra_thread_count) : (started += 1) {
            worker_threads[started] = std.Thread.spawn(.{}, DecodeQueue.work, .{&queue}) catch break;
        }
        queue.work();
        for (worker_threads[0..started]) |worker_thread| worker_thread.join();

        for (jobs[0..job_count]) |*job| {
            const small = job.small orelse continue;
            self.pictures[job.preview_index][job.tile_index] = try copyPicture(self.arena.allocator(), small);
        }
        return self;
    }

    pub fn deinit(self: *PreviewPictures) void {
        self.arena.deinit();
    }

    /// Tile `tile_index` of preview `preview_index` with `cosmetics`' colors blended in by its tunic blend mode, as
    /// the seed would get it (a part keeping the game's color is left as it is). Null when that texture couldn't be
    /// read. The pixels are allocated with `allocator`.
    pub fn blendedTile(self: *const PreviewPictures, allocator: Allocator, preview_index: usize, tile_index: usize, cosmetics: *const cosmetics_mod.Cosmetics) error{OutOfMemory}!?RgbaTile {
        const original = self.pictures[preview_index][tile_index] orelse return null;
        const tunic = tunicTextureOfTile(preview_index, tile_index);
        const recolored = try copyPicture(allocator, original);
        defer freePicture(allocator, recolored);
        var chosen_colors: tunic_colors.ChosenPartColors = @splat(null);
        for (tunic.parts, 0..) |part, part_index| chosen_colors[part_index] = cosmetics.chosenColor(part.option);
        tunic_colors.recolorPicture(recolored, tunic, chosen_colors, cosmetics.tunic_blend_mode);
        return try rgbaOfPicture(allocator, recolored);
    }
};

/// The tunic_colors.tunic_textures entry of a tile.
fn tunicTextureOfTile(preview_index: usize, tile_index: usize) *const tunic_colors.TunicTexture {
    inline for (tunic_previews, 0..) |preview, known_preview_index| {
        inline for (preview.tiles, 0..) |tile, known_tile_index| {
            if (preview_index == known_preview_index and tile_index == known_tile_index) return comptime tunicTextureOfFile(tile.file);
        }
    }
    // why unreachable: `pictures` only holds tiles of `tunic_previews`, so every index pair reaching here is one of them
    unreachable;
}

/// One texture's decoding, on a worker thread.
const DecodeJob = struct {
    preview_index: usize,
    tile_index: usize,
    /// the job's own memory (page-backed, so threads never share an allocator's state)
    arena: std.heap.ArenaAllocator,
    /// the unpacked BNTX file
    bntx_data: []const u8 = &.{},
    /// the decoded picture halved down to about `tile_size`; null when the texture isn't laid out as expected
    small: ?Picture = null,
};

const DecodeQueue = struct {
    jobs: []DecodeJob,
    next_job: std.atomic.Value(usize) = .init(0),

    fn work(self: *DecodeQueue) void {
        while (true) {
            const job_index = self.next_job.fetchAdd(1, .monotonic);
            if (job_index >= self.jobs.len) return;
            const job = &self.jobs[job_index];
            job.small = decodedSmall(job.arena.allocator(), job.bntx_data) catch null;
        }
    }
};

/// BNTX file `bntx_data` decoded and halved until halving again would go under `tile_size`.
fn decodedSmall(allocator: Allocator, bntx_data: []const u8) !Picture {
    var picture = try tunic_colors.decodeLevelZero(allocator, bntx_data);
    while (@max(picture.width, picture.height) / 2 >= tile_size) picture = try picture.halved(allocator);
    return picture;
}

fn copyPicture(allocator: Allocator, picture: Picture) error{OutOfMemory}!Picture {
    var copy = picture;
    copy.texels = try allocator.dupe([3]u8, picture.texels);
    errdefer allocator.free(copy.texels);
    copy.transparent = if (picture.transparent) |transparent| try allocator.dupe(bool, transparent) else null;
    errdefer if (copy.transparent) |transparent| allocator.free(transparent);
    copy.alpha = if (picture.alpha) |alpha| try allocator.dupe(u8, alpha) else null;
    return copy;
}

fn freePicture(allocator: Allocator, picture: Picture) void {
    allocator.free(picture.texels);
    if (picture.transparent) |transparent| allocator.free(transparent);
    if (picture.alpha) |alpha| allocator.free(alpha);
}

/// `picture` as RGBA8: a see-through texel has alpha 0, a texel with an alpha value keeps it, the rest are opaque.
fn rgbaOfPicture(allocator: Allocator, picture: Picture) error{OutOfMemory}!RgbaTile {
    const pixels = try allocator.alloc(u8, picture.texels.len * 4);
    for (picture.texels, 0..) |texel, texel_index| {
        pixels[texel_index * 4 ..][0..3].* = texel;
        pixels[texel_index * 4 + 3] = if (picture.isTransparent(texel_index)) 0 else if (picture.alpha) |alpha| alpha[texel_index] else 255;
    }
    return .{ .pixels = pixels, .width = picture.width, .height = picture.height };
}

// ------------------------------------------------------------------------------------------------------ tests

test "every tunic color option has a preview, and Navi's and the HUD's have none" {
    for (cosmetics_mod.color_option_specs) |spec| {
        const is_tunic = std.mem.eql(u8, spec.group, "Tunics");
        try std.testing.expectEqual(is_tunic, previewIndexOfOption(spec.key) != null);
    }
}

test "every tunic color option shows the one texture it changes" {
    for (cosmetics_mod.color_option_specs) |spec| {
        const preview_index = previewIndexOfOption(spec.key) orelse continue;
        _ = tileIndexOfOption(preview_index, spec.key) orelse return error.TestUnexpectedResult;
    }
    // the Goron cloth and its gold threading are one texture: both colors show it
    const goron_index = previewIndexOfOption(.goron_tunic_cloth).?;
    try std.testing.expectEqual(tileIndexOfOption(goron_index, .goron_tunic_cloth), tileIndexOfOption(goron_index, .goron_tunic_threading));
    // the Kokiri Leather swatch shows the vest, not the cloth
    const kokiri_index = previewIndexOfOption(.kokiri_tunic).?;
    try std.testing.expectEqualStrings("Leather", tunic_previews[kokiri_index].tiles[tileIndexOfOption(kokiri_index, .kokiri_tunic).?].label);
}

test "a preview tile is blended with the chosen color and mode, and a part at the game color keeps it" {
    const allocator = std.testing.allocator;
    var previews = PreviewPictures{ .arena = std.heap.ArenaAllocator.init(allocator), .pictures = @splat(@splat(null)) };
    defer previews.deinit();
    // the Goron cloth tile: a red cloth texel and a gold threading one
    const goron_index = previewIndexOfOption(.goron_tunic_cloth).?;
    var texels = [_][3]u8{ .{ 140, 30, 35 }, .{ 138, 112, 71 } };
    previews.pictures[goron_index][1] = .{ .width = 2, .height = 1, .texels = &texels };
    var cosmetics = cosmetics_mod.Cosmetics{};
    cosmetics.chooseColor(.goron_tunic_cloth, .{ .red = 40, .green = 60, .blue = 200 });
    cosmetics.tunic_blend_mode = .multiply;
    const tile = (try previews.blendedTile(allocator, goron_index, 1, &cosmetics)).?;
    defer allocator.free(tile.pixels);
    try std.testing.expectEqual(@as(usize, 2), tile.width);
    // the red texel multiplied by the blue, the gold one (threading, at the game's color) as it was, both opaque
    try std.testing.expectEqualSlices(u8, &.{ 22, 7, 27, 255 }, tile.pixels[0..4]);
    try std.testing.expectEqualSlices(u8, &.{ 138, 112, 71, 255 }, tile.pixels[4..8]);
    // the cached picture itself is unchanged
    try std.testing.expectEqual([3]u8{ 140, 30, 35 }, texels[0]);
    // a tile whose texture couldn't be read has nothing to show
    try std.testing.expect(try previews.blendedTile(allocator, goron_index, 0, &cosmetics) == null);
}
