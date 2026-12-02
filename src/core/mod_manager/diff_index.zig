//! mods/cache/diff_index.bin: what each installed mod file changes, kept so the conflicts can be checked again
//! (enabling a mod, the check before a seed is made) without reading and decompressing the files once more.
//!
//! An entry is valid while the mod file's digest and the game file's identity are the ones it was made from: a
//! different game (another .nup or romfs) makes the diff again. Little-endian:
//!   "GMDI", u32 version, u32 entry count, then per entry:
//!   u16 mod id length, id, u16 path length, path, [32] mod file digest, [32] game file key, u8 kind,
//!   u32 range count, then (u64 start, u64 length) per range.

const std = @import("std");
const diff_engine = @import("diff_engine.zig");
const fsmod = @import("../fs.zig");
const Allocator = std.mem.Allocator;

const index_magic = "GMDI";
const index_version: u32 = 1;

/// The game file a diff was made against: BLAKE3 of its identity (size, digest kind and digest; see
/// gamefiles.ContentIdentity), all zeros when the game has no such file.
pub const VanillaKey = [32]u8;
pub const no_vanilla_file: VanillaKey = @splat(0);

pub const CachedDiff = struct {
    mod_file_digest: [32]u8,
    vanilla_key: VanillaKey,
    kind: diff_engine.MutationKind,
    /// owned by the index's allocator
    ranges: []diff_engine.OffsetRange,
};

/// The index in memory, keyed by "<mod id>\x00<path>". Not thread-safe: the manager reads and fills it on one thread.
pub const DiffIndex = struct {
    allocator: Allocator,
    entries: std.StringHashMapUnmanaged(CachedDiff) = .empty,
    /// entries added or removed since it was read
    changed: bool = false,

    pub fn init(allocator: Allocator) DiffIndex {
        return DiffIndex{ .allocator = allocator };
    }

    pub fn deinit(index: *DiffIndex) void {
        var iterator = index.entries.iterator();
        while (iterator.next()) |entry| {
            index.allocator.free(entry.key_ptr.*);
            index.allocator.free(entry.value_ptr.ranges);
        }
        index.entries.deinit(index.allocator);
    }

    fn keyFor(allocator: Allocator, mod_id: []const u8, relative_path: []const u8) Allocator.Error![]u8 {
        return std.fmt.allocPrint(allocator, "{s}\x00{s}", .{ mod_id, relative_path });
    }

    /// The cached diff, when it was made from these very bytes.
    pub fn lookup(index: *const DiffIndex, mod_id: []const u8, relative_path: []const u8, mod_file_digest: [32]u8, vanilla_key: VanillaKey) ?CachedDiff {
        var key_buffer: [1024]u8 = undefined;
        const key = std.fmt.bufPrint(&key_buffer, "{s}\x00{s}", .{ mod_id, relative_path }) catch return null;
        const cached = index.entries.get(key) orelse return null;
        if (!std.mem.eql(u8, &cached.mod_file_digest, &mod_file_digest)) return null;
        if (!std.mem.eql(u8, &cached.vanilla_key, &vanilla_key)) return null;
        return cached;
    }

    /// The cached diff of a mod file whatever game it was made against (the check before a seed, which doesn't read
    /// the game), or null.
    pub fn lookupAnyVanilla(index: *const DiffIndex, mod_id: []const u8, relative_path: []const u8, mod_file_digest: [32]u8) ?CachedDiff {
        var key_buffer: [1024]u8 = undefined;
        const key = std.fmt.bufPrint(&key_buffer, "{s}\x00{s}", .{ mod_id, relative_path }) catch return null;
        const cached = index.entries.get(key) orelse return null;
        if (!std.mem.eql(u8, &cached.mod_file_digest, &mod_file_digest)) return null;
        return cached;
    }

    /// Stores a diff (the ranges are copied).
    pub fn store(index: *DiffIndex, mod_id: []const u8, relative_path: []const u8, diff: CachedDiff) Allocator.Error!void {
        const ranges = try index.allocator.dupe(diff_engine.OffsetRange, diff.ranges);
        errdefer index.allocator.free(ranges);
        const key = try keyFor(index.allocator, mod_id, relative_path);
        errdefer index.allocator.free(key);
        const slot = try index.entries.getOrPut(index.allocator, key);
        if (slot.found_existing) {
            index.allocator.free(key);
            index.allocator.free(slot.value_ptr.ranges);
        }
        slot.value_ptr.* = .{ .mod_file_digest = diff.mod_file_digest, .vanilla_key = diff.vanilla_key, .kind = diff.kind, .ranges = ranges };
        index.changed = true;
    }

    /// Removes every entry of `mod_id` (it was uninstalled).
    pub fn evictMod(index: *DiffIndex, mod_id: []const u8) Allocator.Error!void {
        var doomed_keys: std.ArrayList([]const u8) = .empty;
        defer doomed_keys.deinit(index.allocator);
        var iterator = index.entries.iterator();
        while (iterator.next()) |entry| {
            const key = entry.key_ptr.*;
            if (key.len > mod_id.len and std.mem.startsWith(u8, key, mod_id) and key[mod_id.len] == 0) try doomed_keys.append(index.allocator, key);
        }
        for (doomed_keys.items) |key| {
            const removed = index.entries.fetchRemove(key) orelse continue;
            index.allocator.free(removed.value.ranges);
            index.allocator.free(removed.key);
            index.changed = true;
        }
    }

    pub fn entryCount(index: *const DiffIndex) usize {
        return index.entries.count();
    }

    /// The index as the bytes of diff_index.bin. Allocated with `allocator`.
    pub fn serialize(index: *const DiffIndex, allocator: Allocator) Allocator.Error![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        try out.appendSlice(allocator, index_magic);
        try appendInt(allocator, &out, u32, index_version);
        try appendInt(allocator, &out, u32, @intCast(index.entries.count()));
        var iterator = index.entries.iterator();
        while (iterator.next()) |entry| {
            const key = entry.key_ptr.*;
            const separator = std.mem.indexOfScalar(u8, key, 0) orelse continue;
            const mod_id = key[0..separator];
            const relative_path = key[separator + 1 ..];
            try appendInt(allocator, &out, u16, @intCast(mod_id.len));
            try out.appendSlice(allocator, mod_id);
            try appendInt(allocator, &out, u16, @intCast(relative_path.len));
            try out.appendSlice(allocator, relative_path);
            try out.appendSlice(allocator, &entry.value_ptr.mod_file_digest);
            try out.appendSlice(allocator, &entry.value_ptr.vanilla_key);
            try out.append(allocator, @intFromEnum(entry.value_ptr.kind));
            try appendInt(allocator, &out, u32, @intCast(entry.value_ptr.ranges.len));
            for (entry.value_ptr.ranges) |range| {
                try appendInt(allocator, &out, u64, range.start);
                try appendInt(allocator, &out, u64, range.length);
            }
        }
        return out.toOwnedSlice(allocator);
    }

    /// Reads diff_index.bin's bytes. Damaged or older data gives an empty index (the diffs are made again).
    pub fn deserialize(allocator: Allocator, data: []const u8) Allocator.Error!DiffIndex {
        var index = DiffIndex.init(allocator);
        errdefer index.deinit();
        var reader = ByteReader{ .data = data };
        const magic = reader.take(4) orelse return index;
        if (!std.mem.eql(u8, magic, index_magic)) return index;
        if ((reader.int(u32) orelse return index) != index_version) return index;
        const entry_count = reader.int(u32) orelse return index;
        for (0..entry_count) |_| {
            const mod_id = reader.take(reader.int(u16) orelse return index) orelse return index;
            const relative_path = reader.take(reader.int(u16) orelse return index) orelse return index;
            const mod_file_digest = reader.take(32) orelse return index;
            const vanilla_key = reader.take(32) orelse return index;
            const kind_byte = reader.int(u8) orelse return index;
            const kind = std.enums.fromInt(diff_engine.MutationKind, kind_byte) orelse return index;
            const range_count = reader.int(u32) orelse return index;
            if (range_count > (data.len - reader.offset) / 16) return index;
            const ranges = try allocator.alloc(diff_engine.OffsetRange, range_count);
            defer allocator.free(ranges);
            for (ranges) |*range| range.* = .{ .start = reader.int(u64) orelse return index, .length = reader.int(u64) orelse return index };
            try index.store(mod_id, relative_path, .{
                .mod_file_digest = mod_file_digest[0..32].*,
                .vanilla_key = vanilla_key[0..32].*,
                .kind = kind,
                .ranges = ranges,
            });
        }
        index.changed = false;
        return index;
    }

    /// Reads mods/cache/diff_index.bin (an empty index when there is none yet).
    pub fn load(allocator: Allocator, fs: fsmod.Fs, path: []const u8) Allocator.Error!DiffIndex {
        const data = fs.readAll(allocator, path) catch return DiffIndex.init(allocator);
        defer allocator.free(data);
        return deserialize(allocator, data);
    }

    /// Writes the index when it changed (through a temporary file).
    pub fn saveIfChanged(index: *DiffIndex, allocator: Allocator, fs: fsmod.Fs, path: []const u8) fsmod.FsError!void {
        if (!index.changed) return;
        const data = try index.serialize(allocator);
        defer allocator.free(data);
        try fs.makePath(fsmod.dirname(path));
        try fs.writeAtomic(allocator, path, data);
        index.changed = false;
    }
};

fn appendInt(allocator: Allocator, out: *std.ArrayList(u8), comptime T: type, value: T) Allocator.Error!void {
    var buffer: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buffer, value, .little);
    try out.appendSlice(allocator, &buffer);
}

const ByteReader = struct {
    data: []const u8,
    offset: usize = 0,

    fn take(reader: *ByteReader, count: usize) ?[]const u8 {
        if (reader.data.len - reader.offset < count) return null;
        defer reader.offset += count;
        return reader.data[reader.offset..][0..count];
    }

    fn int(reader: *ByteReader, comptime T: type) ?T {
        const raw = reader.take(@sizeOf(T)) orelse return null;
        return std.mem.readInt(T, raw[0..@sizeOf(T)], .little);
    }
};

test "the diff index survives a round trip and drops an uninstalled mod" {
    const allocator = std.testing.allocator;
    var index = DiffIndex.init(allocator);
    defer index.deinit();
    const ranges = [_]diff_engine.OffsetRange{ .{ .start = 4, .length = 2 }, .{ .start = 90, .length = 10 } };
    try index.store("mod-a", "Model/Link.bfres.zs", .{ .mod_file_digest = @splat(1), .vanilla_key = @splat(2), .kind = .byte_ranges, .ranges = @constCast(&ranges) });
    try index.store("mod-b", "Model/Link.bfres.zs", .{ .mod_file_digest = @splat(3), .vanilla_key = no_vanilla_file, .kind = .new_asset, .ranges = &.{} });

    const bytes = try index.serialize(allocator);
    defer allocator.free(bytes);
    var read_back = try DiffIndex.deserialize(allocator, bytes);
    defer read_back.deinit();
    const cached = read_back.lookup("mod-a", "Model/Link.bfres.zs", @splat(1), @splat(2)).?;
    try std.testing.expectEqual(diff_engine.MutationKind.byte_ranges, cached.kind);
    try std.testing.expectEqualSlices(diff_engine.OffsetRange, &ranges, cached.ranges);
    // made against another game: not used
    try std.testing.expect(read_back.lookup("mod-a", "Model/Link.bfres.zs", @splat(1), @splat(9)) == null);

    try read_back.evictMod("mod-a");
    try std.testing.expectEqual(@as(usize, 1), read_back.entryCount());
    // damaged bytes: an empty index, never a crash
    var damaged = try DiffIndex.deserialize(allocator, bytes[0 .. bytes.len - 5]);
    defer damaged.deinit();
}
