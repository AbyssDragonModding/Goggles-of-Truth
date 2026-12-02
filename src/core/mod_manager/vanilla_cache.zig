//! The vanilla base the Mod Manager diffs against: the player's own game (the .nup or extracted romfs chosen on the
//! General Settings tab), read through game/gamefiles.zig like the generator reads it. Nothing is copied out of it:
//! the decompressed files are only held in memory, while one mod is diffed or one file merged.
//!
//! Caching (AGENTS.md): each game file's identity (gamefiles.ContentIdentity: the SHA-256 a .nup keeps in its index,
//! or a BLAKE3 of an extracted file) is remembered, and diffs are cached under it (diff_index.zig), so a diff is
//! only made again when the game itself changes. Merged files are cached too (manager.zig: mods/merged), so the
//! game's file is only read again for a merge whose inputs changed.
//!
//! .zs files are compressed with the game's dictionaries (Pack/ZsDic.pack.zs): both the game's file and the mod's
//! are decompressed before they are compared, and a merged file is compressed again with the dictionary the game's
//! own file uses (the game reads only the .zs form).
//!
//! Thread safety: reading the game is serialized (a .nup is one open file); decompressing happens outside the lock,
//! so several threads diff side by side.

const std = @import("std");
const gamefiles = @import("../../game/gamefiles.zig");
const zstd = @import("../../formats/zstd.zig");
const hash = @import("../hash.zig");
const fsmod = @import("../fs.zig");
const Progress = @import("../Progress.zig");
const diff_index = @import("diff_index.zig");
const Allocator = std.mem.Allocator;

pub const VanillaError = error{
    /// the game couldn't be opened (the Progress failure message says why)
    GameNotOpened,
    ReadFailed,
    InvalidData,
    UnknownDictionary,
    OutOfMemory,
};

pub const zs_extension = ".zs";

pub fn isCompressedPath(relative_path: []const u8) bool {
    return std.mem.endsWith(u8, relative_path, zs_extension);
}

/// A file decompressed (when it is a .zs) and the dictionary its frame named (owned by the zstd context).
pub const DecodedFile = struct {
    data: []u8,
    dictionary: ?[]const u8,
};

pub const VanillaBase = struct {
    gpa: Allocator,
    game: *gamefiles.GameFiles,
    zstd_context: zstd.Context,
    read_lock: std.Io.Mutex = .init,
    io: std.Io,
    /// identity keys already worked out, by path (owned keys)
    vanilla_keys: std.StringHashMapUnmanaged(diff_index.VanillaKey) = .empty,

    /// Opens the game at `game_path` (`gpa` must be thread-safe). Call `deinit` when done.
    pub fn open(gpa: Allocator, fs: fsmod.Fs, game_path: []const u8, progress: *Progress) VanillaError!*VanillaBase {
        const game = gamefiles.GameFiles.open(gpa, fs, game_path, progress) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.GameNotOpened,
        };
        errdefer game.deinit();
        const dictionaries_file = game.read(gpa, "Pack/ZsDic.pack.zs") catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return progress.fail(error.GameNotOpened, "The game's Pack/ZsDic.pack.zs couldn't be read ({s}).", .{@errorName(err)}),
        };
        defer gpa.free(dictionaries_file);
        var zstd_context = zstd.Context.init(gpa, dictionaries_file) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return progress.fail(error.GameNotOpened, "The game's zstd dictionaries couldn't be read.", .{}),
        };
        errdefer zstd_context.deinit();
        const base = gpa.create(VanillaBase) catch return error.OutOfMemory;
        base.* = .{ .gpa = gpa, .game = game, .zstd_context = zstd_context, .io = fs.io };
        return base;
    }

    pub fn deinit(base: *VanillaBase) void {
        var iterator = base.vanilla_keys.iterator();
        while (iterator.next()) |entry| base.gpa.free(entry.key_ptr.*);
        base.vanilla_keys.deinit(base.gpa);
        base.zstd_context.deinit();
        base.game.deinit();
        base.gpa.destroy(base);
    }

    /// Whether the game has `relative_path` (as a file).
    pub fn hasFile(base: *VanillaBase, relative_path: []const u8) bool {
        base.read_lock.lockUncancelable(base.io);
        defer base.read_lock.unlock(base.io);
        return base.game.exists(relative_path) and !base.game.isDir(relative_path);
    }

    /// Whether the game has a folder `relative_path` (to tell a mod's romfs folder when an archive has none named).
    pub fn hasFolder(base: *VanillaBase, relative_path: []const u8) bool {
        base.read_lock.lockUncancelable(base.io);
        defer base.read_lock.unlock(base.io);
        return base.game.isDir(relative_path);
    }

    /// The key a diff against the game's `relative_path` is cached under (`diff_index.no_vanilla_file` when the game
    /// has no such file). Memoized.
    pub fn vanillaKey(base: *VanillaBase, relative_path: []const u8) VanillaError!diff_index.VanillaKey {
        base.read_lock.lockUncancelable(base.io);
        defer base.read_lock.unlock(base.io);
        if (base.vanilla_keys.get(relative_path)) |key| return key;
        const identity = base.game.contentIdentity(base.gpa, relative_path) catch |err| switch (err) {
            error.FileNotFound => return diff_index.no_vanilla_file,
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.ReadFailed,
        };
        var identity_bytes: [1 + 8 + 32]u8 = undefined;
        identity_bytes[0] = @intFromEnum(identity.digest_kind);
        std.mem.writeInt(u64, identity_bytes[1..9], identity.size, .little);
        @memcpy(identity_bytes[9..], &identity.digest);
        const key = hash.blake3(&identity_bytes);
        const owned_path = try base.gpa.dupe(u8, relative_path);
        errdefer base.gpa.free(owned_path);
        try base.vanilla_keys.put(base.gpa, owned_path, key);
        return key;
    }

    /// The game's file, decompressed when it is a .zs; null when the game has no such file. Allocated with `allocator`.
    pub fn readDecoded(base: *VanillaBase, allocator: Allocator, relative_path: []const u8) VanillaError!?DecodedFile {
        const stored = blk: {
            base.read_lock.lockUncancelable(base.io);
            defer base.read_lock.unlock(base.io);
            break :blk base.game.read(allocator, relative_path) catch |err| switch (err) {
                error.FileNotFound => return null,
                error.OutOfMemory => return error.OutOfMemory,
                else => return error.ReadFailed,
            };
        };
        return try base.decode(allocator, relative_path, stored);
    }

    /// `stored` (a file as it is on disk; this takes it over) decompressed when `relative_path` is a .zs.
    pub fn decode(base: *VanillaBase, allocator: Allocator, relative_path: []const u8, stored: []u8) VanillaError!DecodedFile {
        if (!isCompressedPath(relative_path)) return DecodedFile{ .data = stored, .dictionary = null };
        defer allocator.free(stored);
        const decompressed = base.zstd_context.decompress(allocator, stored) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.UnknownDictionary => return error.UnknownDictionary,
            else => return error.InvalidData,
        };
        return DecodedFile{ .data = decompressed.data, .dictionary = decompressed.dictionary };
    }
};
