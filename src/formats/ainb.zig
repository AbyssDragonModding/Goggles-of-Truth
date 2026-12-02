//! Small, careful edits of AINB logic modules (Logic/*.logic.module.ainb): constant inputs and node names.
//!
//! Only what the patches need: an input entry is 16 bytes (name offset, link (0xFFFF = constant), flags, value);
//! names and string constants live in the string pool (its offset is at 0x24), the last section of the file.

const std = @import("std");
const bytes = @import("../core/bytes.zig");
const Allocator = std.mem.Allocator;

pub const AinbError = error{ InvalidData, OutOfMemory };

/// Offsets of the values of constant (unlinked) int inputs named `param_name` holding `value`.
pub fn constOffsets(allocator: Allocator, data: []const u8, param_name: []const u8, value: i32) AinbError![]usize {
    var hits: std.ArrayList(usize) = .empty;
    errdefer hits.deinit(allocator);
    const pool = try bytes.u32At(data, 0x24);
    const target = findCString(data, param_name, pool) orelse return hits.toOwnedSlice(allocator) catch return error.OutOfMemory;
    const name_off = target - pool;
    if (pool < 16) return hits.toOwnedSlice(allocator) catch return error.OutOfMemory;
    var o: usize = 0x74;
    while (o < pool - 16) : (o += 4) {
        const n = try bytes.u32At(data, o);
        const link = try bytes.u32At(data, o + 4);
        const flags = try bytes.u32At(data, o + 8);
        const v = try bytes.i32At(data, o + 12);
        // why: a constant input is unlinked (0xFFFF) and has one of the two "constant" flag values
        if ((n & 0x7FFFFFFF) == name_off and link == 0xFFFF and (flags == 0x01800000 or flags == 0x00800000) and v == value) {
            hits.append(allocator, o + 12) catch return error.OutOfMemory;
        }
    }
    return hits.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

/// Offset of `name` followed by a zero byte, searched from `from`.
fn findCString(data: []const u8, name: []const u8, from: usize) ?usize {
    var start = from;
    while (std.mem.indexOfPos(u8, data, start, name)) |at| {
        if (at + name.len < data.len and data[at + name.len] == 0) return at;
        start = at + 1;
    }
    return null;
}

/// Offset (inside the string pool) of the whole string `s` (preceded and followed by a zero), or null.
fn poolStringOffset(data: []const u8, pool: usize, s: []const u8) ?usize {
    if (pool == 0) return null;
    var start = pool;
    while (std.mem.indexOfPos(u8, data, start, s)) |at| {
        if (at > 0 and data[at - 1] == 0 and at + s.len < data.len and data[at + s.len] == 0) return at - pool;
        start = at + 1;
    }
    return null;
}

pub const Repointed = struct {
    data: []u8,
    count: usize,
};

/// Points every constant string input `param_name` == `old` at `new` (appended to the string pool, the last
/// section). Returns the new bytes and how many inputs changed (0: the data is returned unchanged, copied).
pub fn repointStringConst(allocator: Allocator, data: []const u8, param_name: []const u8, old: []const u8, new: []const u8) AinbError!Repointed {
    const pool = try bytes.u32At(data, 0x24);
    const unchanged = Repointed{ .data = allocator.dupe(u8, data) catch return error.OutOfMemory, .count = 0 };
    if (data.len == 0 or data[data.len - 1] != 0) return unchanged;
    const old_off = poolStringOffset(data, pool, old) orelse return unchanged;
    const hits = try constOffsets(allocator, data, param_name, @intCast(old_off));
    defer allocator.free(hits);
    if (hits.len == 0) return unchanged;
    allocator.free(unchanged.data);

    var out = bytes.Buffer.init(allocator);
    errdefer out.deinit();
    try out.append(data);
    const new_off: i32 = @intCast(out.len() - pool);
    try out.append(new);
    try out.appendByte(0);
    for (hits) |h| bytes.putI32(out.bytes(), h, new_off);
    return Repointed{ .data = try out.toOwnedSlice(), .count = hits.len };
}

/// File offset of node `i` (the node table follows 0x18-byte commands).
pub fn nodeOffset(data: []const u8, i: usize) AinbError!usize {
    return 0x74 + @as(usize, try bytes.u32At(data, 0x0C)) * 0x18 + i * 0x3C;
}

/// The type name of node `i`.
pub fn nodeName(data: []const u8, i: usize) AinbError![]const u8 {
    const pool = try bytes.u32At(data, 0x24);
    const off = try bytes.u32At(data, (try nodeOffset(data, i)) + 8);
    return bytes.cStringAt(data, pool + off);
}

/// The root node of command `command_name` (the command table follows the header at 0x74: 0x18-byte entries, the
/// name's string pool offset first, the root node's index at +0x14), or null when the file has no such command.
pub fn commandRootNode(data: []const u8, command_name: []const u8) AinbError!?u16 {
    const pool = try bytes.u32At(data, 0x24);
    const command_count = try bytes.u32At(data, 0x0C);
    for (0..command_count) |k| {
        const entry = 0x74 + k * 0x18;
        const name = try bytes.cStringAt(data, pool + try bytes.u32At(data, entry));
        if (std.mem.eql(u8, name, command_name)) return try bytes.u16At(data, entry + 0x14);
    }
    return null;
}

/// A case of a selector node (Element_StringSelector): a 16-byte entry holding the node the case leads to, its name,
/// a zero and its condition (a string pool offset). `at` is the entry's file offset.
pub const SelectorCase = struct {
    at: usize,
    target_node: u32,
};

/// The selector case whose condition is the whole string `condition`, or null. Error when more than one entry
/// matches (the patch would not know which selector it changes).
pub fn uniqueSelectorCase(data: []const u8, condition: []const u8) AinbError!?SelectorCase {
    const pool = try bytes.u32At(data, 0x24);
    const node_count = try bytes.u32At(data, 0x10);
    const condition_offset = poolStringOffset(data, pool, condition) orelse return null;
    var found: ?SelectorCase = null;
    var o: usize = 0x74;
    while (o + 16 <= pool) : (o += 4) {
        if (try bytes.u32At(data, o + 12) != condition_offset or try bytes.u32At(data, o + 8) != 0) continue;
        const target = try bytes.u32At(data, o);
        if (target >= node_count) continue;
        if (found != null) return error.InvalidData;
        found = .{ .at = o, .target_node = target };
    }
    return found;
}

/// The condition string of the selector case entry at `at`.
pub fn selectorCaseCondition(data: []const u8, at: usize) AinbError![]const u8 {
    const pool = try bytes.u32At(data, 0x24);
    return bytes.cStringAt(data, pool + try bytes.u32At(data, at + 12));
}

/// Makes the selector case entry at `at` lead to node `target_node`.
pub fn setSelectorCaseTarget(data: []u8, at: usize, target_node: u32) void {
    bytes.putU32(data, at, target_node);
}

/// Turns every constant string input `param_name` == `value` into one linked to output `output` of node `node`, as
/// the game's own linked inputs are written (the link is the node index with the output index in its high half, the
/// flags zero; the constant stays as the default). Returns how many inputs changed.
pub fn linkStringConstInputs(data: []u8, param_name: []const u8, value: []const u8, node: u16, output: u16) AinbError!usize {
    const pool = try bytes.u32At(data, 0x24);
    // whole strings only: the first "Key" in the pool can be the end of a longer name (constOffsets takes it)
    const name_offset = poolStringOffset(data, pool, param_name) orelse return 0;
    const value_offset = poolStringOffset(data, pool, value) orelse return 0;
    if (pool < 16) return 0;
    var changed: usize = 0;
    var entry: usize = 0x74;
    while (entry < pool - 16) : (entry += 4) {
        const name = try bytes.u32At(data, entry);
        const link = try bytes.u32At(data, entry + 4);
        const flags = try bytes.u32At(data, entry + 8);
        const v = try bytes.u32At(data, entry + 12);
        // why: a constant input is unlinked (0xFFFF) and has one of the two "constant" flag values
        if ((name & 0x7FFFFFFF) != name_offset or link != 0xFFFF or (flags != 0x01800000 and flags != 0x00800000) or v != value_offset) continue;
        bytes.putU32(data, entry + 4, @as(u32, node) | (@as(u32, output) << 16));
        bytes.putU32(data, entry + 8, 0);
        changed += 1;
    }
    return changed;
}

test "linkStringConstInputs links a constant input to a node's output" {
    // header up to the string pool (offset at 0x24), one input entry at 0x74, then the pool: "", "Key", "Gold"
    // (constOffsets reads entries ending at least 16 bytes before the pool, hence the 4 spare bytes)
    var data: [0x88 + 10]u8 = @splat(0);
    bytes.putU32(&data, 0x24, 0x88);
    @memcpy(data[0x89..0x8C], "Key");
    @memcpy(data[0x8D..0x91], "Gold");
    bytes.putU32(&data, 0x74, 1); // name: "Key"
    bytes.putU32(&data, 0x78, 0xFFFF); // constant
    bytes.putU32(&data, 0x7C, 0x00800000);
    bytes.putU32(&data, 0x80, 5); // value: "Gold"
    try std.testing.expectEqual(@as(usize, 1), try linkStringConstInputs(&data, "Key", "Gold", 0x26, 0));
    try std.testing.expectEqual(@as(u32, 0x26), try bytes.u32At(&data, 0x78));
    try std.testing.expectEqual(@as(u32, 0), try bytes.u32At(&data, 0x7C));
    try std.testing.expectEqual(@as(u32, 5), try bytes.u32At(&data, 0x80));
}
