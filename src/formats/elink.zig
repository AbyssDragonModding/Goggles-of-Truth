//! ELink: the game's effect-link table (ELink2/elink2.Product.110.belnk.zs, an XLink2 "XLNK" file, version 0x24).
//!
//! What it is. Each actor that plays effects has a "user" here (found by the CRC-32 of its name, e.g. "Npc_Navi").
//! A user has asset calls: a key the game asks for ("無し" while Navi waits, "ロックオン" when Link targets) and the
//! effect it plays. A call that is a container (flag 1) only groups other calls. Every other call points to a
//! record of asset parameters: which effect (RuntimeAssetName), its scale, and Red/Green/Blue/Alpha, which multiply
//! the effect's own color (1.0 when not set).
//!
//! What this module does: reads users, calls and their parameter records, and writes a changed record for a call.
//! A changed record never overwrites the old one (other calls can share it): it is appended at the end of the file,
//! the call is pointed at it and the header's data size grows. The Playable Linkle mod changes Navi's glow exactly
//! this way, which is how the layout below was confirmed.
//!
//! Layout (offsets in bytes, all little-endian):
//!   header       0x04 data size (u32), 0x08 version (u32), 0x20 local property name table (u64) with
//!                0x28/0x2c its two counts (u32, 8 bytes per entry), 0x30 direct value count (u32),
//!                0x48 user count (u32), 0x58 name table (u64)
//!   0x60         user name CRC-32s (u32 each, sorted), then 8-aligned the users' positions (u64 each)
//!   then         the parameter definitions: size (u32), user/asset parameter counts (u32), unknown (u32),
//!                trigger parameter count (u64), then 24-byte entries {name (u64, from the string base after the
//!                entries), type (u64), default (u64)}: user parameters, asset parameters, trigger parameters
//!   then         the asset parameter records (a call's parameter start counts from here):
//!                present-mask (u64, bit i = asset parameter i), then one u32 per set bit in bit order. The u32's
//!                top byte says what it is (0: index into the direct values, 1: offset into the name table) and
//!                the low 24 bits are that index or offset.
//!   direct values  f32 each, right after the local property name table
//!   a user       0x04 local property count (u16), 0x08 asset call count (u32), from 0x38 the local property
//!                names (u64 each), the user parameters (u32 each), the calls' sort order (u16 each), then
//!                4-aligned the asset calls (0x30 bytes each): 0x00 key (u64, name table), 0x0a flag (u16, 1 =
//!                container), 0x20 parameter start (u64, from the asset parameter records)

const std = @import("std");
const bytes = @import("../core/bytes.zig");
const hash = @import("../core/hash.zig");
const Allocator = std.mem.Allocator;

pub const ElinkError = error{ InvalidData, OutOfMemory };

const header_magic = "XLNK";
const supported_version: u32 = 0x24;
const user_table_pos: usize = 0x60;
const user_header_length: usize = 0x38;
const asset_call_length: usize = 0x30;
const param_define_header_length: usize = 0x18;
const param_define_entry_length: usize = 24;
const container_flag: u16 = 1;
/// an asset parameter record's u32 values: what the top byte means
const value_kind_direct: u8 = 0;
const value_kind_name: u8 = 1;
const value_index_mask: u32 = 0x00ff_ffff;

/// One asset call of a user.
pub const AssetCall = struct {
    /// where the call's 0x30-byte entry starts in the file
    entry_pos: usize,
    /// a container only groups other calls and has no parameter record
    is_container: bool,
    /// the call's parameter record, counted from the asset parameter records (only for a non-container)
    param_start: u64,
};

/// One asset parameter record: which parameters are set and their values (as the file's u32 words).
pub const AssetParams = struct {
    present_mask: u64 = 0,
    value_words: [64]u32 = @splat(0),

    pub fn has(self: *const AssetParams, param_index: u6) bool {
        return (self.present_mask >> param_index) & 1 == 1;
    }

    /// Sets (or replaces) a parameter's value word.
    pub fn set(self: *AssetParams, param_index: u6, value_word: u32) void {
        self.present_mask |= @as(u64, 1) << param_index;
        self.value_words[param_index] = value_word;
    }

    /// The record's size in the file: the mask and one u32 per set parameter.
    pub fn byteLength(self: *const AssetParams) usize {
        return 8 + 4 * @as(usize, @popCount(self.present_mask));
    }
};

/// A value word pointing at direct value `direct_value_index`.
pub fn directValueWord(direct_value_index: u32) u32 {
    return (@as(u32, value_kind_direct) << 24) | (direct_value_index & value_index_mask);
}

/// A read-only view of an ELink file.
pub const ElinkTable = struct {
    data: []const u8,
    user_count: usize,
    user_pos_table_pos: usize,
    user_param_count: usize,
    asset_param_count: usize,
    /// where the asset parameters' 24-byte definitions start
    asset_param_define_pos: usize,
    /// the parameter names' string base
    param_name_base: usize,
    asset_param_base: usize,
    direct_value_pos: usize,
    direct_value_count: usize,
    name_table_pos: usize,

    pub fn parse(data: []const u8) ElinkError!ElinkTable {
        if (data.len < user_table_pos or !std.mem.eql(u8, data[0..4], header_magic)) return error.InvalidData;
        if (try bytes.u32At(data, 0x08) != supported_version) return error.InvalidData;
        if (try bytes.u32At(data, 0x04) != data.len) return error.InvalidData;
        const user_count: usize = try bytes.u32At(data, 0x48);
        const user_pos_table_pos = bytes.alignUp(user_table_pos + 4 * user_count, 8);
        const param_define_pos = user_pos_table_pos + 8 * user_count;
        const param_define_size: usize = try bytes.u32At(data, param_define_pos);
        const user_param_count: usize = try bytes.u32At(data, param_define_pos + 0x04);
        const asset_param_count: usize = try bytes.u32At(data, param_define_pos + 0x08);
        const trigger_param_count = std.math.cast(usize, try bytes.u64At(data, param_define_pos + 0x10)) orelse return error.InvalidData;
        const entries_pos = param_define_pos + param_define_header_length;
        const local_property_table_pos = std.math.cast(usize, try bytes.u64At(data, 0x20)) orelse return error.InvalidData;
        const local_property_count: usize = try bytes.u32At(data, 0x28);
        const local_property_enum_count: usize = try bytes.u32At(data, 0x2c);
        const table = ElinkTable{
            .data = data,
            .user_count = user_count,
            .user_pos_table_pos = user_pos_table_pos,
            .user_param_count = user_param_count,
            .asset_param_count = asset_param_count,
            .asset_param_define_pos = entries_pos + param_define_entry_length * user_param_count,
            .param_name_base = entries_pos + param_define_entry_length * (user_param_count + asset_param_count + trigger_param_count),
            .asset_param_base = param_define_pos + param_define_size,
            .direct_value_pos = local_property_table_pos + 8 * (local_property_count + local_property_enum_count),
            .direct_value_count = try bytes.u32At(data, 0x30),
            .name_table_pos = std.math.cast(usize, try bytes.u64At(data, 0x58)) orelse return error.InvalidData,
        };
        // why 64: a record's present-mask is a u64, one bit per asset parameter
        if (asset_param_count > 64) return error.InvalidData;
        if (table.asset_param_base > data.len or table.name_table_pos > data.len) return error.InvalidData;
        if (table.direct_value_pos + 4 * table.direct_value_count > data.len) return error.InvalidData;
        return table;
    }

    /// The position of the user called `user_name`, or null when the file has none.
    pub fn findUser(self: *const ElinkTable, user_name: []const u8) ElinkError!?usize {
        const wanted_hash = hash.crc32(user_name);
        for (0..self.user_count) |user_index| {
            if (try bytes.u32At(self.data, user_table_pos + 4 * user_index) != wanted_hash) continue;
            const user_pos = try bytes.u64At(self.data, self.user_pos_table_pos + 8 * user_index);
            return std.math.cast(usize, user_pos) orelse error.InvalidData;
        }
        return null;
    }

    /// The index of the asset parameter called `param_name` ("Red", "RuntimeAssetName"), or null.
    pub fn assetParamIndex(self: *const ElinkTable, param_name: []const u8) ElinkError!?u6 {
        for (0..self.asset_param_count) |param_index| {
            const name_pos = try bytes.u64At(self.data, self.asset_param_define_pos + param_define_entry_length * param_index);
            const name_offset = std.math.cast(usize, name_pos) orelse return error.InvalidData;
            const name = try bytes.cStringAt(self.data, self.param_name_base + name_offset);
            // asset_param_count <= 64 (checked by parse)
            if (std.mem.eql(u8, name, param_name)) return @intCast(param_index);
        }
        return null;
    }

    pub fn assetCallCount(self: *const ElinkTable, user_pos: usize) ElinkError!usize {
        return try bytes.u32At(self.data, user_pos + 0x08);
    }

    /// Asset call `call_index` of the user at `user_pos`.
    pub fn assetCall(self: *const ElinkTable, user_pos: usize, call_index: usize) ElinkError!AssetCall {
        const local_property_count: usize = try bytes.u16At(self.data, user_pos + 0x04);
        const call_count = try self.assetCallCount(user_pos);
        if (call_index >= call_count) return error.InvalidData;
        const sort_table_pos = user_pos + user_header_length + 8 * local_property_count + 4 * self.user_param_count;
        const call_table_pos = bytes.alignUp(sort_table_pos + 2 * call_count, 4);
        const entry_pos = call_table_pos + asset_call_length * call_index;
        if (entry_pos + asset_call_length > self.data.len) return error.InvalidData;
        return .{
            .entry_pos = entry_pos,
            .is_container = (try bytes.u16At(self.data, entry_pos + 0x0a)) & container_flag != 0,
            .param_start = try bytes.u64At(self.data, entry_pos + 0x20),
        };
    }

    /// A non-container call's parameter record.
    pub fn readAssetParams(self: *const ElinkTable, param_start: u64) ElinkError!AssetParams {
        const record_pos = self.asset_param_base + (std.math.cast(usize, param_start) orelse return error.InvalidData);
        var params = AssetParams{ .present_mask = try bytes.u64At(self.data, record_pos) };
        var word_pos = record_pos + 8;
        for (0..64) |param_index| {
            if ((params.present_mask >> @intCast(param_index)) & 1 == 0) continue;
            params.value_words[param_index] = try bytes.u32At(self.data, word_pos);
            word_pos += 4;
        }
        return params;
    }

    /// The string a name-kind value word points to (null when the word holds something else, such as a number).
    pub fn nameOfValue(self: *const ElinkTable, value_word: u32) ElinkError!?[]const u8 {
        if (value_word >> 24 != value_kind_name) return null;
        return try bytes.cStringAt(self.data, self.name_table_pos + (value_word & value_index_mask));
    }

    /// The index of the direct value closest to `wanted` (the file only stores numbers in this table, so a new
    /// color is made of the nearest numbers it already has; between 0 and 1 they are at most 0.026 apart).
    pub fn nearestDirectValue(self: *const ElinkTable, wanted: f32) ElinkError!u32 {
        if (self.direct_value_count == 0) return error.InvalidData;
        var best_index: usize = 0;
        var best_distance = std.math.inf(f32);
        for (0..self.direct_value_count) |value_index| {
            const value = try bytes.f32At(self.data, self.direct_value_pos + 4 * value_index);
            const distance = @abs(value - wanted);
            if (distance < best_distance) {
                best_distance = distance;
                best_index = value_index;
            }
        }
        return std.math.cast(u32, best_index) orelse error.InvalidData;
    }
};

/// Builds a changed copy of an ELink file: new parameter records are appended and calls pointed at them.
pub const ElinkWriter = struct {
    allocator: Allocator,
    table: *const ElinkTable,
    out: std.ArrayList(u8),

    pub fn init(allocator: Allocator, table: *const ElinkTable) ElinkError!ElinkWriter {
        var out: std.ArrayList(u8) = .empty;
        out.appendSlice(allocator, table.data) catch return error.OutOfMemory;
        return .{ .allocator = allocator, .table = table, .out = out };
    }

    pub fn deinit(self: *ElinkWriter) void {
        self.out.deinit(self.allocator);
    }

    /// Appends `params` as a new record (8-aligned) and points `call` at it.
    pub fn repointCall(self: *ElinkWriter, call: AssetCall, params: *const AssetParams) ElinkError!void {
        if (call.is_container) return error.InvalidData;
        const padding = bytes.alignUp(self.out.items.len, 8) - self.out.items.len;
        self.out.appendNTimes(self.allocator, 0, padding) catch return error.OutOfMemory;
        const record_pos = self.out.items.len;
        var record_word: [8]u8 = undefined;
        std.mem.writeInt(u64, &record_word, params.present_mask, .little);
        self.out.appendSlice(self.allocator, &record_word) catch return error.OutOfMemory;
        for (0..64) |param_index| {
            if ((params.present_mask >> @intCast(param_index)) & 1 == 0) continue;
            var value_bytes: [4]u8 = undefined;
            std.mem.writeInt(u32, &value_bytes, params.value_words[param_index], .little);
            self.out.appendSlice(self.allocator, &value_bytes) catch return error.OutOfMemory;
        }
        bytes.putU64(self.out.items, call.entry_pos + 0x20, record_pos - self.table.asset_param_base);
    }

    /// The finished file, with the header's data size updated. The caller owns it (allocated in the writer's
    /// allocator); the writer is left empty.
    pub fn finish(self: *ElinkWriter) ElinkError![]u8 {
        bytes.putU32(self.out.items, 0x04, std.math.cast(u32, self.out.items.len) orelse return error.InvalidData);
        return self.out.toOwnedSlice(self.allocator) catch error.OutOfMemory;
    }
};

// ------------------------------------------------------------------------------------------------ tests

/// A tiny ELink file: one user ("Npc_Test") with a container and two effect calls, asset parameters
/// RuntimeAssetName, Red, Green and Blue, direct values 0, 0.5 and 1, and names "Effect_A" and "Effect_B".
fn buildTestElink(allocator: Allocator) ![]u8 {
    var file: std.ArrayList(u8) = .empty;
    errdefer file.deinit(allocator);
    try file.appendNTimes(allocator, 0, 0x60);
    // users: one CRC-32, then its position (filled in below)
    try file.appendSlice(allocator, &std.mem.toBytes(std.mem.nativeToLittle(u32, hash.crc32("Npc_Test"))));
    try file.appendNTimes(allocator, 0, 4 + 8);
    // parameter definitions: no user or trigger parameters, four asset parameters
    const param_define_pos = file.items.len;
    const param_names = [_][]const u8{ "RuntimeAssetName", "Red", "Green", "Blue" };
    try file.appendNTimes(allocator, 0, param_define_header_length + param_define_entry_length * param_names.len);
    var name_offset: usize = 0;
    for (param_names, 0..) |param_name, param_index| {
        bytes.putU64(file.items, param_define_pos + param_define_header_length + param_define_entry_length * param_index, name_offset);
        try file.appendSlice(allocator, param_name);
        try file.append(allocator, 0);
        name_offset += param_name.len + 1;
    }
    try file.appendNTimes(allocator, 0, bytes.alignUp(file.items.len, 8) - file.items.len);
    bytes.putU32(file.items, param_define_pos, @intCast(file.items.len - param_define_pos));
    bytes.putU32(file.items, param_define_pos + 0x08, param_names.len);
    // two records: RuntimeAssetName = "Effect_A" (name offset 0) and = "Effect_B" (name offset 9)
    for ([_]u32{ 0, 9 }) |effect_name_offset| {
        try file.appendSlice(allocator, &std.mem.toBytes(std.mem.nativeToLittle(u64, 1)));
        try file.appendSlice(allocator, &std.mem.toBytes(std.mem.nativeToLittle(u32, (@as(u32, value_kind_name) << 24) | effect_name_offset)));
        try file.appendNTimes(allocator, 0, 4);
    }
    // direct values (no local properties: they start where the local property table does)
    bytes.putU64(file.items, 0x20, file.items.len);
    bytes.putU32(file.items, 0x30, 3);
    for ([_]f32{ 0, 0.5, 1 }) |direct_value| try file.appendSlice(allocator, &std.mem.toBytes(std.mem.nativeToLittle(u32, @bitCast(direct_value))));
    // the user: three calls (a container, Effect_A, Effect_B) after the sort order
    const user_pos = file.items.len;
    bytes.putU64(file.items, 0x68, user_pos);
    try file.appendNTimes(allocator, 0, user_header_length + 2 * 3 + 2);
    bytes.putU32(file.items, user_pos + 0x08, 3);
    const calls_pos = file.items.len;
    try file.appendNTimes(allocator, 0, asset_call_length * 3);
    bytes.putU16(file.items, calls_pos + 0x0a, container_flag);
    bytes.putU64(file.items, calls_pos + asset_call_length + 0x20, 0);
    bytes.putU64(file.items, calls_pos + 2 * asset_call_length + 0x20, 16);
    // the name table
    bytes.putU64(file.items, 0x58, file.items.len);
    try file.appendSlice(allocator, "Effect_A\x00Effect_B\x00");
    try file.appendNTimes(allocator, 0, bytes.alignUp(file.items.len, 8) - file.items.len);
    bytes.putU32(file.items, 0x48, 1);
    @memcpy(file.items[0..4], header_magic);
    bytes.putU32(file.items, 0x08, supported_version);
    bytes.putU32(file.items, 0x04, @intCast(file.items.len));
    return file.toOwnedSlice(allocator);
}

test "an effect call gets a new record with red, green and blue, and the old record stays" {
    const allocator = std.testing.allocator;
    const original = try buildTestElink(allocator);
    defer allocator.free(original);
    const table = try ElinkTable.parse(original);
    const user_pos = (try table.findUser("Npc_Test")) orelse return error.TestUnexpectedResult;
    try std.testing.expect((try table.findUser("Npc_Other")) == null);
    try std.testing.expectEqual(@as(usize, 3), try table.assetCallCount(user_pos));
    const effect_param = (try table.assetParamIndex("RuntimeAssetName")) orelse return error.TestUnexpectedResult;
    const red_param = (try table.assetParamIndex("Red")) orelse return error.TestUnexpectedResult;
    const blue_param = (try table.assetParamIndex("Blue")) orelse return error.TestUnexpectedResult;
    try std.testing.expect((try table.assetCall(user_pos, 0)).is_container);
    const effect_b_call = try table.assetCall(user_pos, 2);
    var params = try table.readAssetParams(effect_b_call.param_start);
    try std.testing.expectEqualStrings("Effect_B", (try table.nameOfValue(params.value_words[effect_param])).?);
    try std.testing.expectEqual(@as(u32, 1), try table.nearestDirectValue(0.45));
    params.set(red_param, directValueWord(try table.nearestDirectValue(0.95)));
    params.set(blue_param, directValueWord(try table.nearestDirectValue(0.1)));

    var writer = try ElinkWriter.init(allocator, &table);
    defer writer.deinit();
    try writer.repointCall(effect_b_call, &params);
    const changed = try writer.finish();
    defer allocator.free(changed);
    const changed_table = try ElinkTable.parse(changed);
    const changed_call = try changed_table.assetCall(user_pos, 2);
    try std.testing.expect(changed_call.param_start != effect_b_call.param_start);
    const changed_params = try changed_table.readAssetParams(changed_call.param_start);
    try std.testing.expectEqualStrings("Effect_B", (try changed_table.nameOfValue(changed_params.value_words[effect_param])).?);
    try std.testing.expectEqual(directValueWord(2), changed_params.value_words[red_param]);
    try std.testing.expectEqual(directValueWord(0), changed_params.value_words[blue_param]);
    try std.testing.expect(!changed_params.has(red_param + 1));
    // Effect_A's call and the old record are untouched
    const effect_a_params = try changed_table.readAssetParams((try changed_table.assetCall(user_pos, 1)).param_start);
    try std.testing.expectEqual(@as(u64, 1), effect_a_params.present_mask);
    try std.testing.expectEqual(@as(u64, 1), (try changed_table.readAssetParams(effect_b_call.param_start)).present_mask);
}

test "a file that isn't an ELink table is refused" {
    const not_an_elink_table: [0x80]u8 = @splat('x');
    try std.testing.expectError(error.InvalidData, ElinkTable.parse(&not_an_elink_table));
}
