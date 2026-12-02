//! The Mod Manager's range diff and merge engine (pure: no files, no threads).
//!
//! A mod's file is compared with the game's own (vanilla) copy of the same file, both decompressed. What the mod
//! changed is kept as a sorted list of byte ranges (`OffsetRange`). Two mods that change the same file can be merged
//! automatically when their ranges don't overlap: the merged file is the vanilla file with each mod's changed bytes
//! written over it. When ranges overlap (or a mod replaces the whole file, or two mods add the same new file with
//! different bytes) the player chooses which mod wins; `orderLayersForMerge` turns those choices into the order the
//! layers are written in, so the winner's bytes are written last.
//!
//! Text assets are diffed as bytes too: the game's romfs holds almost no plain text (texts are MSBT inside SARC
//! archives), and a byte range is exact for both.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// A run of changed bytes in a decompressed file: [start, start + length).
pub const OffsetRange = struct {
    start: u64,
    length: u64,

    pub fn endOffset(range: OffsetRange) u64 {
        return range.start + range.length;
    }

    pub fn overlapsRange(range: OffsetRange, other: OffsetRange) bool {
        return range.start < other.endOffset() and other.start < range.endOffset();
    }
};

/// How a mod changes one file.
pub const MutationKind = enum(u8) {
    /// the game has no such file: the mod adds it
    new_asset = 0,
    /// the same length as the game's file, some byte ranges changed
    byte_ranges = 1,
    /// another length (or too many scattered changes to list): the whole file is replaced
    whole_file = 2,
    /// byte for byte the game's own file (it changes nothing)
    unchanged = 3,
};

/// What `computeFileMutation` found. `ranges` is owned by the caller's allocator (empty unless `byte_ranges`).
pub const FileMutation = struct {
    kind: MutationKind,
    ranges: []OffsetRange,

    pub fn deinit(mutation: *FileMutation, allocator: Allocator) void {
        allocator.free(mutation.ranges);
        mutation.ranges = &.{};
    }
};

pub const DiffOptions = struct {
    /// Two changed runs this close together are kept as one range. Why: a recoloured texture or edited table changes
    /// most bytes of a region, with a few equal bytes in between; listing each run apart would make millions of tiny
    /// ranges. The equal bytes inside a joined range are written back as they were, so a merge stays exact; only a
    /// second mod changing those very bytes is reported as an overlap (a safe false alarm).
    joined_gap_bytes: u64 = 16,
    /// More ranges than this and the file counts as replaced whole (the merge would gain nothing).
    max_range_count: usize = 65536,
};

/// Compares a mod's decompressed file with the game's. `vanilla` null: the game has no such file.
pub fn computeFileMutation(allocator: Allocator, vanilla: ?[]const u8, modded: []const u8, options: DiffOptions) Allocator.Error!FileMutation {
    const base = vanilla orelse return FileMutation{ .kind = .new_asset, .ranges = &.{} };
    if (base.len != modded.len) return FileMutation{ .kind = .whole_file, .ranges = &.{} };

    var ranges: std.ArrayList(OffsetRange) = .empty;
    errdefer ranges.deinit(allocator);
    var offset: usize = 0;
    while (offset < base.len) {
        // skip equal bytes quickly, a machine word at a time
        if (offset + 8 <= base.len and std.mem.eql(u8, base[offset..][0..8], modded[offset..][0..8])) {
            offset += 8;
            continue;
        }
        if (base[offset] == modded[offset]) {
            offset += 1;
            continue;
        }
        const run_start = offset;
        while (offset < base.len and base[offset] != modded[offset]) offset += 1;
        const run = OffsetRange{ .start = run_start, .length = offset - run_start };
        if (ranges.items.len > 0) {
            const last = &ranges.items[ranges.items.len - 1];
            if (run.start - last.endOffset() <= options.joined_gap_bytes) {
                last.length = run.endOffset() - last.start;
                continue;
            }
        }
        if (ranges.items.len == options.max_range_count) {
            ranges.deinit(allocator);
            return FileMutation{ .kind = .whole_file, .ranges = &.{} };
        }
        try ranges.append(allocator, run);
    }
    if (ranges.items.len == 0) {
        ranges.deinit(allocator);
        return FileMutation{ .kind = .unchanged, .ranges = &.{} };
    }
    return FileMutation{ .kind = .byte_ranges, .ranges = try ranges.toOwnedSlice(allocator) };
}

/// True when two sorted, non-overlapping range lists share at least one byte.
pub fn rangeListsOverlap(first: []const OffsetRange, second: []const OffsetRange) bool {
    var first_index: usize = 0;
    var second_index: usize = 0;
    while (first_index < first.len and second_index < second.len) {
        const a = first[first_index];
        const b = second[second_index];
        if (a.overlapsRange(b)) return true;
        if (a.endOffset() <= b.start) first_index += 1 else second_index += 1;
    }
    return false;
}

/// The bytes two sorted range lists both cover (sorted, no two touching), allocated with `allocator`: where two mods
/// write the same bytes.
pub fn rangeListIntersection(allocator: Allocator, first: []const OffsetRange, second: []const OffsetRange) Allocator.Error![]OffsetRange {
    var shared: std.ArrayList(OffsetRange) = .empty;
    errdefer shared.deinit(allocator);
    var first_index: usize = 0;
    var second_index: usize = 0;
    while (first_index < first.len and second_index < second.len) {
        const a = first[first_index];
        const b = second[second_index];
        const start = @max(a.start, b.start);
        const end = @min(a.endOffset(), b.endOffset());
        if (start < end) try shared.append(allocator, .{ .start = start, .length = end - start });
        if (a.endOffset() <= b.endOffset()) first_index += 1 else second_index += 1;
    }
    return shared.toOwnedSlice(allocator);
}

/// One enabled mod's version of a file, as the conflict check and the merge see it.
pub const MergeLayer = struct {
    /// the caller's index for the mod (into its own list)
    mod_index: usize,
    kind: MutationKind,
    ranges: []const OffsetRange,
    /// a digest of the mod's file bytes: two mods with the same bytes never conflict
    content_digest: [32]u8,
};

/// Why two mods can't both have their way with a file.
pub const ConflictReason = enum(u8) {
    /// both change some of the same bytes
    overlapping_ranges = 0,
    /// one of them replaces the whole file (another length), so the other's changes can't be laid over it
    whole_file_replaced = 1,
    /// both add the same new file, with different bytes
    same_new_asset = 2,
};

/// Two layers of one file that conflict (`first` and `second` are indices into the layers given).
pub const LayerConflict = struct {
    first: usize,
    second: usize,
    reason: ConflictReason,
};

/// Every pair of layers that can't be merged automatically. Layers with the same bytes, and layers that change
/// nothing, never conflict.
pub fn findLayerConflicts(allocator: Allocator, layers: []const MergeLayer) Allocator.Error![]LayerConflict {
    var conflicts: std.ArrayList(LayerConflict) = .empty;
    errdefer conflicts.deinit(allocator);
    for (layers, 0..) |first, first_index| {
        for (layers[first_index + 1 ..], first_index + 1..) |second, second_index| {
            const reason = conflictReasonBetween(first, second) orelse continue;
            try conflicts.append(allocator, .{ .first = first_index, .second = second_index, .reason = reason });
        }
    }
    return conflicts.toOwnedSlice(allocator);
}

fn conflictReasonBetween(first: MergeLayer, second: MergeLayer) ?ConflictReason {
    if (std.mem.eql(u8, &first.content_digest, &second.content_digest)) return null;
    if (first.kind == .unchanged or second.kind == .unchanged) return null;
    if (first.kind == .new_asset or second.kind == .new_asset) return .same_new_asset;
    if (first.kind == .whole_file or second.kind == .whole_file) return .whole_file_replaced;
    return if (rangeListsOverlap(first.ranges, second.ranges)) .overlapping_ranges else null;
}

/// The player's choice for one conflicting pair: `winner` and `loser` are indices into the layers.
pub const LayerPrecedence = struct {
    winner: usize,
    loser: usize,
};

/// The order to write the layers in (indices into `layers`), so every chosen winner is written after its loser.
/// Without a choice between two layers, the mod with the higher priority (`priorities[layer]`, larger wins) is written
/// later. Choices that contradict each other (a beats b, b beats c, c beats a) can't all hold: priority decides those.
pub fn orderLayersForMerge(allocator: Allocator, priorities: []const u32, precedences: []const LayerPrecedence) Allocator.Error![]usize {
    const layer_count = priorities.len;
    // Kahn's topological sort over "loser before winner", always taking the lowest-priority layer that is free
    var losers_waiting_count = try allocator.alloc(usize, layer_count);
    defer allocator.free(losers_waiting_count);
    @memset(losers_waiting_count, 0);
    for (precedences) |precedence| losers_waiting_count[precedence.winner] += 1;
    var placed = try allocator.alloc(bool, layer_count);
    defer allocator.free(placed);
    @memset(placed, false);

    var order: std.ArrayList(usize) = .empty;
    errdefer order.deinit(allocator);
    while (order.items.len < layer_count) {
        var chosen: ?usize = null;
        for (0..layer_count) |layer| {
            if (placed[layer] or losers_waiting_count[layer] != 0) continue;
            if (chosen == null or writtenEarlier(priorities, layer, chosen.?)) chosen = layer;
        }
        // a cycle of choices: take the lowest-priority layer left and let priority settle the rest
        if (chosen == null) {
            for (0..layer_count) |layer| {
                if (placed[layer]) continue;
                if (chosen == null or writtenEarlier(priorities, layer, chosen.?)) chosen = layer;
            }
        }
        const layer = chosen.?; // proven: fewer layers placed than exist, so one is left
        placed[layer] = true;
        try order.append(allocator, layer);
        for (precedences) |precedence| {
            if (precedence.loser == layer and losers_waiting_count[precedence.winner] > 0) losers_waiting_count[precedence.winner] -= 1;
        }
    }
    return order.toOwnedSlice(allocator);
}

/// Lower priority is written first; equal priorities keep the layers' order.
fn writtenEarlier(priorities: []const u32, layer: usize, other: usize) bool {
    if (priorities[layer] != priorities[other]) return priorities[layer] < priorities[other];
    return layer < other;
}

/// One layer's bytes for `synthesizeMergedFile`: the mod's whole decompressed file.
pub const LayerContent = struct {
    kind: MutationKind,
    ranges: []const OffsetRange,
    content: []const u8,
};

/// The merged file: the game's bytes (`vanilla`, null for a new asset) with each layer written over them in order.
/// A whole-file layer replaces everything written so far; a byte-range layer writes its changed bytes. A range layer
/// that no longer fits (a longer or shorter file was laid under it) is skipped; the conflict check reports that
/// pair, so it only happens when the player chose the whole-file mod to lose and its length still differs.
pub fn synthesizeMergedFile(allocator: Allocator, vanilla: ?[]const u8, layers_in_write_order: []const LayerContent) Allocator.Error![]u8 {
    var merged: std.ArrayList(u8) = .empty;
    errdefer merged.deinit(allocator);
    if (vanilla) |base| try merged.appendSlice(allocator, base);
    for (layers_in_write_order) |layer| {
        switch (layer.kind) {
            .unchanged => {},
            .new_asset, .whole_file => {
                merged.clearRetainingCapacity();
                try merged.appendSlice(allocator, layer.content);
            },
            .byte_ranges => {
                if (layer.content.len != merged.items.len) continue;
                for (layer.ranges) |range| {
                    const start: usize = @intCast(range.start);
                    const end: usize = @intCast(range.endOffset());
                    @memcpy(merged.items[start..end], layer.content[start..end]);
                }
            },
        }
    }
    return merged.toOwnedSlice(allocator);
}

// ------------------------------------------------------------------------------------------------------- tests

const testing = std.testing;

fn digestOf(text: []const u8) [32]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.Blake3.hash(text, &digest, .{});
    return digest;
}

test "changed bytes become ranges, close runs joined" {
    const vanilla = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    const modded_ = "AABBAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACCAA";
    var mutation = try computeFileMutation(testing.allocator, vanilla, modded_, .{ .joined_gap_bytes = 4 });
    defer mutation.deinit(testing.allocator);
    try testing.expectEqual(MutationKind.byte_ranges, mutation.kind);
    try testing.expectEqual(@as(usize, 2), mutation.ranges.len);
    try testing.expectEqual(OffsetRange{ .start = 2, .length = 2 }, mutation.ranges[0]);
    try testing.expectEqual(OffsetRange{ .start = 46, .length = 2 }, mutation.ranges[1]);

    var joined = try computeFileMutation(testing.allocator, "AAAAAAAAAA", "ABAABAAAAA", .{ .joined_gap_bytes = 4 });
    defer joined.deinit(testing.allocator);
    try testing.expectEqual(@as(usize, 1), joined.ranges.len);
    try testing.expectEqual(OffsetRange{ .start = 1, .length = 4 }, joined.ranges[0]);
}

test "another length, the same bytes and a new file" {
    var longer = try computeFileMutation(testing.allocator, "AAAA", "AAAAA", .{});
    defer longer.deinit(testing.allocator);
    try testing.expectEqual(MutationKind.whole_file, longer.kind);
    var same = try computeFileMutation(testing.allocator, "AAAA", "AAAA", .{});
    defer same.deinit(testing.allocator);
    try testing.expectEqual(MutationKind.unchanged, same.kind);
    var new_asset = try computeFileMutation(testing.allocator, null, "fresh", .{});
    defer new_asset.deinit(testing.allocator);
    try testing.expectEqual(MutationKind.new_asset, new_asset.kind);
}

test "clean merge: two mods changing different bytes of one file" {
    const vanilla = "0123456789abcdefghijklmnopqrstuvwxyz0123456789ABCDEF";
    const first_mod = "0123XX6789abcdefghijklmnopqrstuvwxyz0123456789ABCDEF";
    const second_mod = "0123456789abcdefghijklmnopqrstuvwxyz0123456789ABYYEF";
    var first = try computeFileMutation(testing.allocator, vanilla, first_mod, .{ .joined_gap_bytes = 0 });
    defer first.deinit(testing.allocator);
    var second = try computeFileMutation(testing.allocator, vanilla, second_mod, .{ .joined_gap_bytes = 0 });
    defer second.deinit(testing.allocator);

    const layers = [_]MergeLayer{
        .{ .mod_index = 0, .kind = first.kind, .ranges = first.ranges, .content_digest = digestOf(first_mod) },
        .{ .mod_index = 1, .kind = second.kind, .ranges = second.ranges, .content_digest = digestOf(second_mod) },
    };
    const conflicts = try findLayerConflicts(testing.allocator, &layers);
    defer testing.allocator.free(conflicts);
    try testing.expectEqual(@as(usize, 0), conflicts.len);

    const order = try orderLayersForMerge(testing.allocator, &.{ 1, 2 }, &.{});
    defer testing.allocator.free(order);
    const contents = [_]LayerContent{
        .{ .kind = first.kind, .ranges = first.ranges, .content = first_mod },
        .{ .kind = second.kind, .ranges = second.ranges, .content = second_mod },
    };
    var ordered: [2]LayerContent = undefined;
    for (order, 0..) |layer, i| ordered[i] = contents[layer];
    const merged = try synthesizeMergedFile(testing.allocator, vanilla, &ordered);
    defer testing.allocator.free(merged);
    try testing.expectEqualStrings("0123XX6789abcdefghijklmnopqrstuvwxyz0123456789ABYYEF", merged);
}

test "overlap conflict: the chosen winner's bytes are written last" {
    const vanilla = "................................";
    const first_mod = "....AAAAAA......................";
    const second_mod = "......BBBBBB....................";
    var first = try computeFileMutation(testing.allocator, vanilla, first_mod, .{ .joined_gap_bytes = 0 });
    defer first.deinit(testing.allocator);
    var second = try computeFileMutation(testing.allocator, vanilla, second_mod, .{ .joined_gap_bytes = 0 });
    defer second.deinit(testing.allocator);
    const layers = [_]MergeLayer{
        .{ .mod_index = 0, .kind = first.kind, .ranges = first.ranges, .content_digest = digestOf(first_mod) },
        .{ .mod_index = 1, .kind = second.kind, .ranges = second.ranges, .content_digest = digestOf(second_mod) },
    };
    const conflicts = try findLayerConflicts(testing.allocator, &layers);
    defer testing.allocator.free(conflicts);
    try testing.expectEqual(@as(usize, 1), conflicts.len);
    try testing.expectEqual(ConflictReason.overlapping_ranges, conflicts[0].reason);

    // the player picks the first mod, though the second has the higher priority
    const order = try orderLayersForMerge(testing.allocator, &.{ 1, 5 }, &.{.{ .winner = 0, .loser = 1 }});
    defer testing.allocator.free(order);
    try testing.expectEqualSlices(usize, &.{ 1, 0 }, order);
    const contents = [_]LayerContent{
        .{ .kind = first.kind, .ranges = first.ranges, .content = first_mod },
        .{ .kind = second.kind, .ranges = second.ranges, .content = second_mod },
    };
    const ordered = [_]LayerContent{ contents[order[0]], contents[order[1]] };
    const merged = try synthesizeMergedFile(testing.allocator, vanilla, &ordered);
    defer testing.allocator.free(merged);
    try testing.expectEqualStrings("....AAAAAABB....................", merged);
}

test "new asset: two mods adding the same file conflict unless the bytes match" {
    const added = [_]MergeLayer{
        .{ .mod_index = 0, .kind = .new_asset, .ranges = &.{}, .content_digest = digestOf("one") },
        .{ .mod_index = 1, .kind = .new_asset, .ranges = &.{}, .content_digest = digestOf("two") },
        .{ .mod_index = 2, .kind = .new_asset, .ranges = &.{}, .content_digest = digestOf("one") },
    };
    const conflicts = try findLayerConflicts(testing.allocator, &added);
    defer testing.allocator.free(conflicts);
    // 0-1 and 1-2 differ; 0-2 are the same bytes
    try testing.expectEqual(@as(usize, 2), conflicts.len);
    try testing.expectEqual(ConflictReason.same_new_asset, conflicts[0].reason);

    const merged = try synthesizeMergedFile(testing.allocator, null, &.{.{ .kind = .new_asset, .ranges = &.{}, .content = "one" }});
    defer testing.allocator.free(merged);
    try testing.expectEqualStrings("one", merged);
}

test "a whole-file replacement conflicts with any change to the file" {
    const layers = [_]MergeLayer{
        .{ .mod_index = 0, .kind = .whole_file, .ranges = &.{}, .content_digest = digestOf("long file") },
        .{ .mod_index = 1, .kind = .byte_ranges, .ranges = &.{.{ .start = 0, .length = 1 }}, .content_digest = digestOf("x") },
    };
    const conflicts = try findLayerConflicts(testing.allocator, &layers);
    defer testing.allocator.free(conflicts);
    try testing.expectEqual(ConflictReason.whole_file_replaced, conflicts[0].reason);
}

test "the bytes two mods both write" {
    const first = [_]OffsetRange{ .{ .start = 0x40, .length = 8 }, .{ .start = 0x100, .length = 4 } };
    const second = [_]OffsetRange{ .{ .start = 0x44, .length = 12 }, .{ .start = 0x200, .length = 1 } };
    const shared = try rangeListIntersection(testing.allocator, &first, &second);
    defer testing.allocator.free(shared);
    try testing.expectEqualSlices(OffsetRange, &.{.{ .start = 0x44, .length = 4 }}, shared);
}

test "contradicting choices fall back to priority" {
    const order = try orderLayersForMerge(testing.allocator, &.{ 3, 2, 1 }, &.{
        .{ .winner = 0, .loser = 1 },
        .{ .winner = 1, .loser = 2 },
        .{ .winner = 2, .loser = 0 },
    });
    defer testing.allocator.free(order);
    try testing.expectEqual(@as(usize, 3), order.len);
}
