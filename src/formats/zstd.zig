//! zstd with the game's dictionaries (Pack/ZsDic.pack.zs), over the vendored C library (vendor/zstd).
//!
//! Almost every file of the romfs ends in .zs: a zstd frame made with one of the dictionaries in ZsDic.pack.zs
//! (a SARC of .zsdic files). The frame header names the dictionary by its ID, so decompressing looks it up; writing
//! a patched file uses the dictionary the original was made with (its name is kept with the file).

const std = @import("std");
const sarc = @import("sarc.zig");
const threads = @import("../core/threads.zig");

pub const ZstdError = error{
    InvalidData,
    UnknownDictionary,
    CompressFailed,
    OutOfMemory,
};

// ---------------------------------------------------------------------------------------------------- the C API
// Declared by hand (the few functions used), so no C header translation is needed at build time.
const ZSTD_DCtx = opaque {};
const ZSTD_CCtx = opaque {};
const ZSTD_DDict = opaque {};
const ZSTD_CDict = opaque {};

const ZSTD_inBuffer = extern struct { src: ?*const anyopaque, size: usize, pos: usize };
const ZSTD_outBuffer = extern struct { dst: ?*anyopaque, size: usize, pos: usize };

extern fn ZSTD_createDCtx() ?*ZSTD_DCtx;
extern fn ZSTD_freeDCtx(dctx: ?*ZSTD_DCtx) usize;
extern fn ZSTD_createCCtx() ?*ZSTD_CCtx;
extern fn ZSTD_freeCCtx(cctx: ?*ZSTD_CCtx) usize;
extern fn ZSTD_createDDict(dict: ?*const anyopaque, size: usize) ?*ZSTD_DDict;
extern fn ZSTD_freeDDict(ddict: ?*ZSTD_DDict) usize;
extern fn ZSTD_createCDict(dict: ?*const anyopaque, size: usize, level: c_int) ?*ZSTD_CDict;
extern fn ZSTD_freeCDict(cdict: ?*ZSTD_CDict) usize;
extern fn ZSTD_getDictID_fromDict(dict: ?*const anyopaque, size: usize) c_uint;
extern fn ZSTD_getDictID_fromFrame(src: ?*const anyopaque, size: usize) c_uint;
extern fn ZSTD_getFrameContentSize(src: ?*const anyopaque, size: usize) c_ulonglong;
extern fn ZSTD_DCtx_refDDict(dctx: ?*ZSTD_DCtx, ddict: ?*const ZSTD_DDict) usize;
extern fn ZSTD_decompressStream(dctx: ?*ZSTD_DCtx, output: *ZSTD_outBuffer, input: *ZSTD_inBuffer) usize;
extern fn ZSTD_compressBound(size: usize) usize;
extern fn ZSTD_compressCCtx(cctx: ?*ZSTD_CCtx, dst: ?*anyopaque, cap: usize, src: ?*const anyopaque, size: usize, level: c_int) usize;
extern fn ZSTD_compress_usingCDict(cctx: ?*ZSTD_CCtx, dst: ?*anyopaque, cap: usize, src: ?*const anyopaque, size: usize, cdict: ?*const ZSTD_CDict) usize;
extern fn ZSTD_CCtx_setParameter(cctx: ?*ZSTD_CCtx, param: c_int, value: c_int) usize;
extern fn ZSTD_CCtx_refCDict(cctx: ?*ZSTD_CCtx, cdict: ?*const ZSTD_CDict) usize;
extern fn ZSTD_compress2(cctx: ?*ZSTD_CCtx, dst: ?*anyopaque, cap: usize, src: ?*const anyopaque, size: usize) usize;
extern fn ZSTD_isError(code: usize) c_uint;
extern fn ZSTD_versionNumber() c_uint;

/// The zstd library's version (1.5.7 is 10507). A newer library may compress the same data differently, so the
/// file cache keys on it.
pub fn libraryVersion() u32 {
    return ZSTD_versionNumber();
}

const content_size_unknown: c_ulonglong = std.math.maxInt(c_ulonglong);
const content_size_error: c_ulonglong = std.math.maxInt(c_ulonglong) - 1;

/// The compression level of patched files (as the Python version wrote them).
pub const level: c_int = 16;

/// Files at least this large are compressed by zstd's own worker threads (compressLarge).
///
/// Why: the title screen's Common texture archive is 244 MB unpacked. On one thread at level 16 it took about 6 s,
/// long after every other file was done, so it alone set how long a first seed took. zstd splits a file this size
/// into jobs of a few MB and compresses them at once. The result is still one ordinary zstd frame, a little larger
/// (the jobs can't refer back past their overlap), and the same bytes for any number of workers.
pub const large_file_size: usize = 16 * 1024 * 1024;

/// zstd's parameter numbers (ZSTD_cParameter in zstd.h).
const parameter_compression_level: c_int = 100;
const parameter_worker_count: c_int = 400;

/// Decompresses one plain zstd stream (no dictionary), allocated with `allocator`.
pub fn decompressPlain(allocator: std.mem.Allocator, src: []const u8) ZstdError![]u8 {
    return decompressWith(allocator, src, null);
}

/// One thread's zstd compression context, kept from one file to the next.
///
/// Why: a level-16 context holds tens of MB of tables. Made anew for every file, each compression asked the system
/// for that much fresh memory, and on Windows threads that touch new memory at the same time wait on each other:
/// a seed's 150 compressions on 24 threads overlapped only about 4.6 times (0.8.5 measurement: 6.0 s of work in
/// 1.3 s). zstd resets a reused context's parameters for every call, so the output is the same either way.
pub const ReusableCompression = struct {
    cctx: ?*ZSTD_CCtx = null,

    pub fn deinit(self: *ReusableCompression) void {
        if (self.cctx) |c| _ = ZSTD_freeCCtx(c);
        self.cctx = null;
    }

    fn context(self: *ReusableCompression) ZstdError!*ZSTD_CCtx {
        if (self.cctx == null) self.cctx = ZSTD_createCCtx();
        return self.cctx orelse error.OutOfMemory;
    }
};

/// A compression context from `reusable`, or a new one freed by `releaseCompression` (null: none to reuse).
fn takeCompression(reusable: ?*ReusableCompression) ZstdError!*ZSTD_CCtx {
    if (reusable) |r| return r.context();
    return ZSTD_createCCtx() orelse error.OutOfMemory;
}

fn releaseCompression(reusable: ?*ReusableCompression, cctx: *ZSTD_CCtx) void {
    if (reusable == null) _ = ZSTD_freeCCtx(cctx);
}

/// Compresses without a dictionary.
pub fn compressPlain(allocator: std.mem.Allocator, src: []const u8) ZstdError![]u8 {
    return compressPlainReusing(allocator, src, null);
}

/// Like compressPlain, in `reusable`'s context (null: a new one).
pub fn compressPlainReusing(allocator: std.mem.Allocator, src: []const u8, reusable: ?*ReusableCompression) ZstdError![]u8 {
    if (src.len >= large_file_size) return compressLarge(allocator, src, null, threads.targetThreadCount());
    const cctx = try takeCompression(reusable);
    defer releaseCompression(reusable, cctx);
    const out = allocator.alloc(u8, ZSTD_compressBound(src.len)) catch return error.OutOfMemory;
    errdefer allocator.free(out);
    const n = ZSTD_compressCCtx(cctx, out.ptr, out.len, src.ptr, src.len, level);
    if (ZSTD_isError(n) != 0) return error.CompressFailed;
    return allocator.realloc(out, n) catch out[0..n];
}

/// Compresses a large file (large_file_size) on `worker_count` of zstd's own threads, with `cdict` (null: none).
/// `worker_count` changes only the speed: zstd cuts the jobs by the level's settings, not by the worker count.
/// Its own context, freed after: a multithreaded one keeps a worker pool and job buffers that a per-thread
/// ReusableCompression has no use for.
fn compressLarge(allocator: std.mem.Allocator, src: []const u8, cdict: ?*const ZSTD_CDict, worker_count: usize) ZstdError![]u8 {
    const cctx = ZSTD_createCCtx() orelse return error.OutOfMemory;
    defer _ = ZSTD_freeCCtx(cctx);
    if (ZSTD_isError(ZSTD_CCtx_setParameter(cctx, parameter_compression_level, level)) != 0) return error.CompressFailed;
    // why at least 1: 0 is zstd's one-thread mode, whose bytes differ from the worker mode's
    const workers: c_int = @intCast(@max(1, @min(worker_count, 64)));
    if (ZSTD_isError(ZSTD_CCtx_setParameter(cctx, parameter_worker_count, workers)) != 0) return error.CompressFailed;
    if (cdict) |d| {
        if (ZSTD_isError(ZSTD_CCtx_refCDict(cctx, d)) != 0) return error.CompressFailed;
    }
    const out = allocator.alloc(u8, ZSTD_compressBound(src.len)) catch return error.OutOfMemory;
    errdefer allocator.free(out);
    const n = ZSTD_compress2(cctx, out.ptr, out.len, src.ptr, src.len);
    if (ZSTD_isError(n) != 0) return error.CompressFailed;
    return allocator.realloc(out, n) catch out[0..n];
}

/// Decompresses with a dictionary (or none). Streams, so frames without a content size work too.
fn decompressWith(allocator: std.mem.Allocator, src: []const u8, ddict: ?*ZSTD_DDict) ZstdError![]u8 {
    const dctx = ZSTD_createDCtx() orelse return error.OutOfMemory;
    defer _ = ZSTD_freeDCtx(dctx);
    if (ddict) |d| {
        if (ZSTD_isError(ZSTD_DCtx_refDDict(dctx, d)) != 0) return error.InvalidData;
    }

    const size_hint = ZSTD_getFrameContentSize(src.ptr, src.len);
    if (size_hint == content_size_error) return error.InvalidData;
    var capacity: usize = if (size_hint == content_size_unknown) @max(src.len * 4, 4096) else @intCast(size_hint);
    if (capacity == 0) capacity = 1;

    var out = allocator.alloc(u8, capacity) catch return error.OutOfMemory;
    errdefer allocator.free(out);
    var input = ZSTD_inBuffer{ .src = src.ptr, .size = src.len, .pos = 0 };
    var written: usize = 0;
    while (true) {
        var output = ZSTD_outBuffer{ .dst = out.ptr + written, .size = out.len - written, .pos = 0 };
        const ret = ZSTD_decompressStream(dctx, &output, &input);
        if (ZSTD_isError(ret) != 0) return error.InvalidData;
        written += output.pos;
        if (ret == 0 and input.pos == input.size) break; // every frame finished and all input used
        if (written == out.len) {
            out = allocator.realloc(out, out.len * 2) catch return error.OutOfMemory;
        } else if (input.pos == input.size and output.pos == 0) {
            return error.InvalidData; // truncated frame: no input left and nothing more comes out
        }
    }
    return allocator.realloc(out, written) catch out[0..written];
}

/// One dictionary of ZsDic.pack.zs.
const Dictionary = struct {
    name: []const u8,
    id: u32,
    data: []const u8,
    ddict: *ZSTD_DDict,
    cdict: ?*ZSTD_CDict, // made on first use: building a compression dictionary is slow
};

/// The game's dictionaries, loaded from the romfs.
pub const Context = struct {
    allocator: std.mem.Allocator,
    dictionaries: std.ArrayList(Dictionary),

    const Self = @This();

    /// `zsdic_pack`: the bytes of Pack/ZsDic.pack.zs (compressed, as read from the romfs).
    pub fn init(allocator: std.mem.Allocator, zsdic_pack: []const u8) ZstdError!Self {
        var self = Self{ .allocator = allocator, .dictionaries = .empty };
        errdefer self.deinit();

        const archive = try decompressPlain(allocator, zsdic_pack);
        defer allocator.free(archive);
        var entries = sarc.list(allocator, archive) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.InvalidData,
        };
        defer entries.deinit(allocator);

        for (entries.items) |entry| {
            const name = allocator.dupe(u8, entry.name) catch return error.OutOfMemory;
            errdefer allocator.free(name);
            const data = allocator.dupe(u8, entry.data) catch return error.OutOfMemory;
            errdefer allocator.free(data);
            const ddict = ZSTD_createDDict(data.ptr, data.len) orelse return error.InvalidData;
            const id: u32 = ZSTD_getDictID_fromDict(data.ptr, data.len);
            self.dictionaries.append(allocator, Dictionary{
                .name = name,
                .id = id,
                .data = data,
                .ddict = ddict,
                .cdict = null,
            }) catch {
                _ = ZSTD_freeDDict(ddict);
                return error.OutOfMemory;
            };
        }
        return self;
    }

    pub fn deinit(self: *Self) void {
        for (self.dictionaries.items) |d| {
            _ = ZSTD_freeDDict(d.ddict);
            if (d.cdict) |c| _ = ZSTD_freeCDict(c);
            self.allocator.free(d.name);
            self.allocator.free(d.data);
        }
        self.dictionaries.deinit(self.allocator);
    }

    fn byId(self: *Self, id: u32) ?*Dictionary {
        for (self.dictionaries.items) |*d| {
            if (d.id == id) return d;
        }
        return null;
    }

    fn byName(self: *Self, name: []const u8) ?*Dictionary {
        for (self.dictionaries.items) |*d| {
            if (std.mem.eql(u8, d.name, name)) return d;
        }
        return null;
    }

    /// A digest of every dictionary (names and bytes), in their order. Files made with them are only the same when the
    /// dictionaries are, so a cache of finished files keys on it. XxHash3: they are a few hundred KB in all.
    pub fn dictionariesDigest(self: *const Self) u64 {
        var hasher = std.hash.XxHash3.init(0);
        var length_bytes: [8]u8 = undefined;
        for (self.dictionaries.items) |d| {
            // why the lengths: so one dictionary's name can never run into the next one's bytes and look the same
            std.mem.writeInt(u64, &length_bytes, d.name.len, .little);
            hasher.update(&length_bytes);
            hasher.update(d.name);
            std.mem.writeInt(u64, &length_bytes, d.data.len, .little);
            hasher.update(&length_bytes);
            hasher.update(d.data);
        }
        return hasher.final();
    }

    pub const Decompressed = struct {
        data: []u8,
        /// The name of the dictionary the frame was made with (owned by the Context), or null for none.
        dictionary: ?[]const u8,
    };

    /// Decompresses a .zs file, with the dictionary its frame names.
    pub fn decompress(self: *Self, allocator: std.mem.Allocator, src: []const u8) ZstdError!Decompressed {
        const id: u32 = ZSTD_getDictID_fromFrame(src.ptr, src.len);
        if (id == 0) {
            return Decompressed{ .data = try decompressPlain(allocator, src), .dictionary = null };
        }
        const dict = self.byId(id) orelse return error.UnknownDictionary;
        return Decompressed{ .data = try decompressWith(allocator, src, dict.ddict), .dictionary = dict.name };
    }

    /// Builds the compression dictionary for `dictionary` now (null: none, nothing to do). Compressing from several
    /// threads at once is safe once every dictionary they use is prepared: a prepared one is only read (zstd allows
    /// one CDict to be used by many threads).
    pub fn prepare(self: *Self, dictionary: ?[]const u8) ZstdError!void {
        const name = dictionary orelse return;
        const dict = self.byName(name) orelse return error.UnknownDictionary;
        if (dict.cdict == null) dict.cdict = ZSTD_createCDict(dict.data.ptr, dict.data.len, level);
        if (dict.cdict == null) return error.OutOfMemory;
    }

    /// Compresses a patched file with the dictionary its original used (null: none).
    pub fn compress(self: *Self, allocator: std.mem.Allocator, data: []const u8, dictionary: ?[]const u8) ZstdError![]u8 {
        return self.compressReusing(allocator, data, dictionary, null);
    }

    /// Like compress, in `reusable`'s context (null: a new one). The bytes are the same either way.
    pub fn compressReusing(self: *Self, allocator: std.mem.Allocator, data: []const u8, dictionary: ?[]const u8, reusable: ?*ReusableCompression) ZstdError![]u8 {
        const name = dictionary orelse return compressPlainReusing(allocator, data, reusable);
        const dict = self.byName(name) orelse return error.UnknownDictionary;

        // The compression dictionary is built once, on first use. Several threads compress at once only after
        // `prepare` has built every dictionary they use (compressor.zig), so this never runs on two threads at once.
        if (dict.cdict == null) dict.cdict = ZSTD_createCDict(dict.data.ptr, dict.data.len, level);
        const cdict = dict.cdict orelse return error.OutOfMemory;
        if (data.len >= large_file_size) return compressLarge(allocator, data, cdict, threads.targetThreadCount());

        const cctx = try takeCompression(reusable);
        defer releaseCompression(reusable, cctx);
        const out = allocator.alloc(u8, ZSTD_compressBound(data.len)) catch return error.OutOfMemory;
        errdefer allocator.free(out);
        const n = ZSTD_compress_usingCDict(cctx, out.ptr, out.len, data.ptr, data.len, cdict);
        if (ZSTD_isError(n) != 0) return error.CompressFailed;
        return allocator.realloc(out, n) catch out[0..n];
    }
};

test "a large file compresses the same on any number of workers and unpacks again" {
    const allocator = std.testing.allocator;
    const data = try allocator.alloc(u8, large_file_size + 3 * 1024 * 1024);
    defer allocator.free(data);
    var random = std.Random.DefaultPrng.init(86);
    // compressible but not trivially: short random runs repeated at random distances
    for (data, 0..) |*b, i| b.* = if (i % 64 < 40) @truncate(i / 64) else random.random().int(u8);
    const one_worker = try compressLarge(allocator, data, null, 1);
    defer allocator.free(one_worker);
    const four_workers = try compressLarge(allocator, data, null, 4);
    defer allocator.free(four_workers);
    try std.testing.expectEqualSlices(u8, one_worker, four_workers);
    const back = try decompressPlain(allocator, four_workers);
    defer allocator.free(back);
    try std.testing.expectEqualSlices(u8, data, back);
}

test "plain round trip" {
    const allocator = std.testing.allocator;
    const text = "the quick brown fox jumps over the lazy dog, the quick brown fox";
    const packed_bytes = try compressPlain(allocator, text);
    defer allocator.free(packed_bytes);
    const back = try decompressPlain(allocator, packed_bytes);
    defer allocator.free(back);
    try std.testing.expectEqualStrings(text, back);
}
