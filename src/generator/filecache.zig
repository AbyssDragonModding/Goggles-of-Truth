//! The file cache (always on since 0.7.3): compressed mod files kept between seeds.
//!
//! Most of a seed's time goes to compressing the patched files again (zstd level 16 with the game's dictionaries);
//! reading the game, from a .nup or an extracted romfs, is a small part of it. Many patched files come out the same
//! from one seed to the next with the same settings: the message archive of every language, most event flows and
//! stage files. So every compressed file is also stored in `<program folder>/cache/zs`, named by the SHA-256 of
//! what it was made from, and when the same uncompressed bytes come up again the stored file is used instead.
//!
//! The mod is byte for byte the same with or without the cache: a file is only taken from the cache when it
//! decompresses to exactly the bytes it stands for (so a damaged or foreign file is never used, it's made again),
//! and the key includes everything else that decides the compressed bytes (the level, the dictionary and the zstd
//! library's version). Nothing here can make a seed fail: if the cache can't be read or written, files are
//! compressed as without it, and `warning` says why.
//!
//! Finished files (since 0.8.5): a patch whose output is the same on every seed and costly to make (the title screen
//! subtitle drawn into the 244 MB Common texture archive, titlelogo.zig) can keep its finished compressed file here
//! too, under a key of what decides it (the original file's identity, the drawing, the zstd level, dictionaries and
//! library version) instead of the unpacked bytes. A later seed copies it into the mod without unpacking the
//! original, patching it or compressing anything. Each is one `<key>.ready` file: a header (below) and the
//! compressed bytes. The header repeats the key and keeps the compressed bytes' length and BLAKE3, so a damaged,
//! cut-short or renamed file is never used (it is deleted and the patch runs as without it). It also keeps the
//! unpacked lengths the size table needs, since the finished file is never unpacked.

const std = @import("std");
const zstd = @import("../formats/zstd.zig");
const fsmod = @import("../core/fs.zig");
const hash = @import("../core/hash.zig");
const Allocator = std.mem.Allocator;
const Fs = fsmod.Fs;
const Sha256 = std.crypto.hash.sha2.Sha256;

/// The cache's folder inside the program's folder.
pub const folder_name = "cache";
/// Its compressed files, in a subfolder so later kinds of cached data get their own.
const zs_folder = "zs";
/// Files smaller than this compress in about a millisecond, about what a cache lookup costs: they aren't cached.
pub const min_size: usize = 32 * 1024;
/// The cache is kept under this size; when it grows past it, the files used longest ago are deleted until it is
/// back under three quarters of it (so it isn't trimmed again on every seed).
pub const size_limit: u64 = 1024 * 1024 * 1024;
/// Raised when the key's layout changes, or the same inputs start to compress to other bytes, so old files are never
/// mistaken for new ones. ("2": files from zstd.large_file_size up are compressed on zstd's worker threads.)
const key_version = "2";

/// The extension of a finished file (see the top of the file).
const finished_extension = ".ready";
/// The first bytes of a finished file; the last character is the header layout's version.
const finished_magic = "GOGREAD1";
/// magic (8) | key (32) | unpacked length (u64) | original's unpacked length (u64) | compressed length (u64) |
/// BLAKE3 of the compressed bytes (32), numbers little-endian, then the compressed bytes
const finished_header_size = finished_magic.len + 32 + 3 * 8 + 32;

/// A patched file's finished compressed bytes, with the unpacked lengths the size table needs.
pub const FinishedFile = struct {
    /// the file as it goes into the mod
    compressed: []const u8,
    /// the length of the patched file unpacked
    unpacked_len: u64,
    /// the length of the game's original unpacked (what the size table's entry was made for)
    original_unpacked_len: u64,
};

pub const FileCache = struct {
    fs: Fs,
    /// <program folder>/cache/zs
    dir: []const u8,
    /// files taken from the cache / compressed and stored
    hits: usize = 0,
    misses: usize = 0,
    /// files in the cache that didn't match what their name stands for (made again)
    replaced: usize = 0,
    /// finished files taken from the cache / stored (loadFinished, storeFinished)
    finished_reused: usize = 0,
    finished_stored: usize = 0,
    /// set once the folder can't be made or a file can't be written: the cache is left alone for the rest of the
    /// seed and this says why (for the log)
    warning: ?[]const u8 = null,
    warning_buffer: [600]u8 = undefined,
    made_dir: bool = false,
    /// Files are compressed on several threads at once (compressor.zig): the counters, the warning and making the
    /// folder happen under this lock. Reading and checking a cached file, compressing and writing one don't need
    /// it, so the threads still work side by side.
    lock: std.Io.Mutex = .init,
    /// numbers the temporary files of stores, so no two are named alike
    next_temporary: std.atomic.Value(u64) = .init(0),

    const Self = @This();

    /// A cache in `<app_dir>/cache/zs`. Nothing is created until the first file is stored.
    pub fn init(allocator: Allocator, fs: Fs, app_dir: []const u8) error{OutOfMemory}!Self {
        return Self{
            .fs = fs,
            .dir = try fsmod.join(allocator, &.{ app_dir, folder_name, zs_folder }),
        };
    }

    /// `data` compressed with `dictionary` (null: none), as `zs.compress` makes it: from the cache when it holds
    /// this file, else compressed (in `reusable`'s context, null: a new one) and stored. Allocated with `allocator`.
    /// Safe to call from several threads at once (each with its own `reusable`).
    pub fn compress(self: *Self, allocator: Allocator, zs: *zstd.Context, data: []const u8, dictionary: ?[]const u8, reusable: ?*zstd.ReusableCompression) zstd.ZstdError![]u8 {
        if (data.len < min_size or self.isOff()) return zs.compressReusing(allocator, data, dictionary, reusable);

        const key = keyOf(data, dictionary);
        const hex = hash.hexLower(key);
        const name = std.fmt.allocPrint(allocator, "{s}.zs", .{hex}) catch return error.OutOfMemory;
        defer allocator.free(name);
        const path = fsmod.join(allocator, &.{ self.dir, name }) catch return error.OutOfMemory;
        defer allocator.free(path);

        if (self.fs.readAll(allocator, path)) |cached| {
            if (try matches(allocator, zs, cached, data, dictionary)) {
                self.count(&self.hits);
                // why: trimming deletes the files used longest ago, so a file in use is marked as just used
                self.fs.touch(path) catch {};
                return cached;
            }
            allocator.free(cached);
            self.count(&self.replaced);
            // deleted, so the new copy can take its name (store never replaces a file that's there)
            self.removeDamaged(path);
        } else |_| {}

        self.count(&self.misses);
        const out = try zs.compressReusing(allocator, data, dictionary, reusable);
        _ = self.store(allocator, path, out);
        return out;
    }

    /// The finished file stored under `key` (allocated with `allocator`; `compressed` points into it), or null when
    /// there is none or it doesn't check out (then it is deleted, so the caller's new one can take its name).
    pub fn loadFinished(self: *Self, allocator: Allocator, key: [32]u8) error{OutOfMemory}!?FinishedFile {
        if (self.isOff()) return null;
        const path = try self.finishedPath(allocator, key);
        defer allocator.free(path);
        const stored = self.fs.readAll(allocator, path) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null, // not there yet (or unreadable): made as without the cache
        };
        const finished = parseFinished(stored, key) orelse {
            allocator.free(stored);
            self.count(&self.replaced);
            self.removeDamaged(path);
            return null;
        };
        self.count(&self.finished_reused);
        // why: trimming deletes the files used longest ago, so a file in use is marked as just used
        self.fs.touch(path) catch {};
        return finished;
    }

    /// Keeps `finished` under `key` for later seeds. Never fails: when it can't be written, `warning` says why.
    pub fn storeFinished(self: *Self, allocator: Allocator, key: [32]u8, finished: FinishedFile) void {
        if (self.isOff()) return;
        const path = self.finishedPath(allocator, key) catch return;
        defer allocator.free(path);
        const file_bytes = buildFinished(allocator, key, finished) catch return;
        defer allocator.free(file_bytes);
        if (self.store(allocator, path, file_bytes)) self.count(&self.finished_stored);
    }

    fn finishedPath(self: *const Self, allocator: Allocator, key: [32]u8) error{OutOfMemory}![]u8 {
        const name = std.fmt.allocPrint(allocator, "{s}{s}", .{ hash.hexLower(key), finished_extension }) catch return error.OutOfMemory;
        defer allocator.free(name);
        return fsmod.join(allocator, &.{ self.dir, name });
    }

    fn isOff(self: *Self) bool {
        self.lock.lockUncancelable(self.fs.io);
        defer self.lock.unlock(self.fs.io);
        return self.warning != null;
    }

    fn count(self: *Self, counter: *usize) void {
        self.lock.lockUncancelable(self.fs.io);
        defer self.lock.unlock(self.fs.io);
        counter.* += 1;
    }

    fn removeDamaged(self: *Self, path: []const u8) void {
        self.lock.lockUncancelable(self.fs.io);
        defer self.lock.unlock(self.fs.io);
        self.fs.deleteFile(path) catch {};
    }

    /// True when the file was written (false: one is there already, or the cache is off and `warning` says why).
    ///
    /// The file is written outside the lock. Why: with it inside, the threads took turns writing (0.8.5
    /// measurement: a new seed's 146 stored files kept the other threads waiting 0.54 s in all, while compressing
    /// them took 0.24 s on 24 threads). Only making the folder and the warning are under the lock.
    fn store(self: *Self, allocator: Allocator, path: []const u8, compressed: []const u8) bool {
        if (!self.readyToStore()) return false;
        // why: two files of one seed can be the same (the US and EU English text): the first one stored is enough
        if (self.fs.isFile(path)) return false;
        // through a temporary file of this call's own (so two threads storing the same file never write into one):
        // a seed stopped halfway never leaves half a file under a real name. Its name ends in ".tmp", so trim
        // deletes one left behind.
        const tmp = std.fmt.allocPrint(allocator, "{s}.{d}.tmp", .{ path, self.next_temporary.fetchAdd(1, .monotonic) }) catch return false;
        defer allocator.free(tmp);
        self.fs.writeAll(tmp, compressed) catch |err| {
            self.fs.deleteFile(tmp) catch {};
            self.warnUnderLock("couldn't write to", err);
            return false;
        };
        self.fs.rename(tmp, path) catch |err| {
            self.fs.deleteFile(tmp) catch {};
            // another thread stored the same file first (and its copy may be open for reading): that one is kept
            if (self.fs.isFile(path)) return false;
            self.warnUnderLock("couldn't write to", err);
            return false;
        };
        return true;
    }

    /// False when the cache is off; else its folder exists (made on the first store).
    fn readyToStore(self: *Self) bool {
        self.lock.lockUncancelable(self.fs.io);
        defer self.lock.unlock(self.fs.io);
        if (self.warning != null) return false;
        if (!self.made_dir) {
            self.fs.makePath(self.dir) catch |err| {
                self.setWarning("couldn't create", err);
                return false;
            };
            self.made_dir = true;
        }
        return true;
    }

    fn warnUnderLock(self: *Self, what: []const u8, err: fsmod.FsError) void {
        self.lock.lockUncancelable(self.fs.io);
        defer self.lock.unlock(self.fs.io);
        if (self.warning == null) self.setWarning(what, err);
    }

    /// Keeps why the cache stopped (in the cache's own buffer: the step's memory is cleared after each file).
    fn setWarning(self: *Self, what: []const u8, err: fsmod.FsError) void {
        self.warning = std.fmt.bufPrint(&self.warning_buffer, "{s} {s} ({s})", .{ what, self.dir, @errorName(err) }) catch "the cache folder couldn't be used";
    }

    /// Deletes the files used longest ago while the cache is over `size_limit`, and any temporary file left by a
    /// seed that was stopped. Only worth calling after files were stored (`misses > 0` or `finished_stored > 0`).
    pub fn trim(self: *Self, allocator: Allocator) void {
        var arena_state = std.heap.ArenaAllocator.init(allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();

        const names = self.fs.listDir(a, self.dir) catch return;
        const Entry = struct { path: []const u8, size: u64, mtime: i96 };
        var entries: std.ArrayList(Entry) = .empty;
        var total: u64 = 0;
        for (names) |n| {
            const p = fsmod.join(a, &.{ self.dir, n }) catch return;
            if (std.mem.endsWith(u8, n, ".tmp")) {
                self.fs.deleteFile(p) catch {};
                continue;
            }
            if (!std.mem.endsWith(u8, n, ".zs") and !std.mem.endsWith(u8, n, finished_extension)) continue;
            const size = self.fs.fileSize(p) orelse continue;
            const mtime = self.fs.mtime(p) orelse continue;
            entries.append(a, Entry{ .path = p, .size = size, .mtime = mtime }) catch return;
            total += size;
        }
        if (total <= size_limit) return;

        const lessByTime = struct {
            fn less(_: void, x: Entry, y: Entry) bool {
                return x.mtime < y.mtime;
            }
        }.less;
        std.mem.sort(Entry, entries.items, {}, lessByTime);
        const target = size_limit / 4 * 3;
        for (entries.items) |e| {
            if (total <= target) break;
            self.fs.deleteFile(e.path) catch continue;
            total -= e.size;
        }
    }
};

/// What a compressed file is named by: everything that decides its bytes. `zs.compress` gives the same output for
/// the same data, level, dictionary and library version, so equal keys mean an equal file.
fn keyOf(data: []const u8, dictionary: ?[]const u8) [32]u8 {
    var h = Sha256.init(.{});
    // unreachable is proven: the longest head is 17 + 1 ("1") + 7 + 11 (any c_int level) + 6 + 10 (any u32 version)
    // + 6 = 58 bytes, under the buffer's 64
    var buf: [64]u8 = undefined;
    const head = std.fmt.bufPrint(&buf, "goggles-zs-cache {s}|level {d}|zstd {d}|dict ", .{ key_version, zstd.level, zstd.libraryVersion() }) catch unreachable;
    h.update(head);
    // why: the length goes first, so a dictionary name can never run into the data and make two inputs look alike
    var len_buf: [8]u8 = undefined;
    const dict_name = dictionary orelse "";
    std.mem.writeInt(u64, &len_buf, dict_name.len, .little);
    h.update(&len_buf);
    h.update(dict_name);
    h.update(if (dictionary == null) "\x00" else "\x01");
    std.mem.writeInt(u64, &len_buf, data.len, .little);
    h.update(&len_buf);
    h.update(data);
    var out: [32]u8 = undefined;
    h.final(&out);
    return out;
}

/// A finished file's bytes: the header, then `finished.compressed`. Allocated with `allocator`.
fn buildFinished(allocator: Allocator, key: [32]u8, finished: FinishedFile) error{OutOfMemory}![]u8 {
    const out = try allocator.alloc(u8, finished_header_size + finished.compressed.len);
    @memcpy(out[0..finished_magic.len], finished_magic);
    @memcpy(out[finished_magic.len..][0..32], &key);
    const lengths_at = finished_magic.len + 32;
    std.mem.writeInt(u64, out[lengths_at..][0..8], finished.unpacked_len, .little);
    std.mem.writeInt(u64, out[lengths_at + 8 ..][0..8], finished.original_unpacked_len, .little);
    std.mem.writeInt(u64, out[lengths_at + 16 ..][0..8], finished.compressed.len, .little);
    @memcpy(out[lengths_at + 24 ..][0..32], &hash.blake3(finished.compressed));
    @memcpy(out[finished_header_size..], finished.compressed);
    return out;
}

/// The finished file in `stored` (pointing into it), or null when it isn't one made under `key`: a wrong magic or
/// key, a length that doesn't match (cut short), or compressed bytes whose BLAKE3 differs (damaged).
fn parseFinished(stored: []const u8, key: [32]u8) ?FinishedFile {
    if (stored.len < finished_header_size) return null;
    if (!std.mem.eql(u8, stored[0..finished_magic.len], finished_magic)) return null;
    if (!std.mem.eql(u8, stored[finished_magic.len..][0..32], &key)) return null;
    const lengths_at = finished_magic.len + 32;
    const unpacked_len = std.mem.readInt(u64, stored[lengths_at..][0..8], .little);
    const original_unpacked_len = std.mem.readInt(u64, stored[lengths_at + 8 ..][0..8], .little);
    const compressed_len = std.mem.readInt(u64, stored[lengths_at + 16 ..][0..8], .little);
    const compressed_digest = stored[lengths_at + 24 ..][0..32];
    const compressed = stored[finished_header_size..];
    if (compressed.len != compressed_len) return null;
    if (!std.mem.eql(u8, &hash.blake3(compressed), compressed_digest)) return null;
    return FinishedFile{ .compressed = compressed, .unpacked_len = unpacked_len, .original_unpacked_len = original_unpacked_len };
}

/// Does `cached` decompress to exactly `data`, with the same dictionary? (Decompressing takes a few milliseconds,
/// far less than compressing at level 16.)
fn matches(allocator: Allocator, zs: *zstd.Context, cached: []const u8, data: []const u8, dictionary: ?[]const u8) error{OutOfMemory}!bool {
    const back = zs.decompress(allocator, cached) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false, // damaged, or made with a dictionary this game doesn't have
    };
    defer allocator.free(back.data);
    const same_dictionary = if (dictionary) |d|
        (if (back.dictionary) |b| std.mem.eql(u8, d, b) else false)
    else
        back.dictionary == null;
    return same_dictionary and std.mem.eql(u8, back.data, data);
}

test "keyOf tells the dictionary and the data apart" {
    const a = keyOf("abc", null);
    const b = keyOf("abc", "");
    const c = keyOf("abc", "zs.zsdic");
    const d = keyOf("abcd", "zs.zsdic");
    try std.testing.expect(!std.mem.eql(u8, &a, &b));
    try std.testing.expect(!std.mem.eql(u8, &b, &c));
    try std.testing.expect(!std.mem.eql(u8, &c, &d));
    const c2 = keyOf("abc", "zs.zsdic");
    try std.testing.expectEqualSlices(u8, &c, &c2);
}

test "a finished file is used only when it checks out" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const fs = Fs.init(std.testing.io);
    var cache = try FileCache.init(a, fs, app_dir);

    var key: [32]u8 = undefined;
    for (&key, 0..) |*b, i| b.* = @intCast(i);
    var other_key = key;
    other_key[0] ^= 0xFF;
    const finished = FinishedFile{ .compressed = "pretend these are zstd bytes", .unpacked_len = 1234, .original_unpacked_len = 1200 };

    // nothing stored yet: the caller makes the file as without the cache
    try std.testing.expect((try cache.loadFinished(a, key)) == null);
    cache.storeFinished(a, key, finished);
    try std.testing.expect(cache.warning == null);
    try std.testing.expectEqual(@as(usize, 1), cache.finished_stored);

    const loaded = (try cache.loadFinished(a, key)).?;
    try std.testing.expectEqualSlices(u8, finished.compressed, loaded.compressed);
    try std.testing.expectEqual(finished.unpacked_len, loaded.unpacked_len);
    try std.testing.expectEqual(finished.original_unpacked_len, loaded.original_unpacked_len);
    try std.testing.expectEqual(@as(usize, 1), cache.finished_reused);
    // another key never finds it
    try std.testing.expect((try cache.loadFinished(a, other_key)) == null);

    // a file copied to another key's name: its header names its own key, so it isn't used (and is deleted)
    const path = try cache.finishedPath(a, key);
    const other_path = try cache.finishedPath(a, other_key);
    try fs.writeAll(other_path, try fs.readAll(a, path));
    try std.testing.expect((try cache.loadFinished(a, other_key)) == null);
    try std.testing.expect(!fs.isFile(other_path));

    // one damaged byte: not used, deleted, and counted as made again
    const damaged = try fs.readAll(a, path);
    damaged[damaged.len - 3] ^= 0x01;
    try fs.writeAll(path, damaged);
    try std.testing.expect((try cache.loadFinished(a, key)) == null);
    try std.testing.expect(!fs.isFile(path));
    try std.testing.expectEqual(@as(usize, 2), cache.replaced);

    // cut short: not used either
    cache.storeFinished(a, key, finished);
    const whole = try fs.readAll(a, path);
    try fs.writeAll(path, whole[0 .. whole.len - 1]);
    try std.testing.expect((try cache.loadFinished(a, key)) == null);
}
