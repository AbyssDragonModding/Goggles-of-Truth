// ELink: the game's effect-link table (ELink2/elink2.Product.110.belnk.zs, an XLink2 "XLNK" file, version 0x24)
// (Zig src/formats/elink.zig).
//
// What it is. Each actor that plays effects has a "user" here (found by the CRC-32 of its name, e.g. "Npc_Navi").
// A user has asset calls: a key the game asks for ("無し" while Navi waits, "ロックオン" when Link targets) and the
// effect it plays. A call that is a container (flag 1) only groups other calls. Every other call points to a
// record of asset parameters: which effect (RuntimeAssetName), its scale, and Red/Green/Blue/Alpha, which multiply
// the effect's own color (1.0 when not set).
//
// What this module does: reads users, calls and their parameter records, and writes a changed record for a call.
// A changed record never overwrites the old one (other calls can share it): it is appended at the end of the file,
// the call is pointed at it and the header's data size grows. The Playable Linkle mod changes Navi's glow exactly
// this way, which is how the layout below was confirmed. The written file goes into the seed, so its bytes must match
// the Zig reference exactly.
//
// Layout (offsets in bytes, all little-endian):
//   header       0x04 data size (u32), 0x08 version (u32), 0x20 local property name table (u64) with
//                0x28/0x2c its two counts (u32, 8 bytes per entry), 0x30 direct value count (u32),
//                0x48 user count (u32), 0x58 name table (u64)
//   0x60         user name CRC-32s (u32 each, sorted), then 8-aligned the users' positions (u64 each)
//   then         the parameter definitions: size (u32), user/asset parameter counts (u32), unknown (u32),
//                trigger parameter count (u64), then 24-byte entries {name (u64, from the string base after the
//                entries), type (u64), default (u64)}: user parameters, asset parameters, trigger parameters
//   then         the asset parameter records (a call's parameter start counts from here):
//                present-mask (u64, bit i = asset parameter i), then one u32 per set bit in bit order. The u32's
//                top byte says what it is (0: index into the direct values, 1: offset into the name table) and
//                the low 24 bits are that index or offset.
//   direct values  f32 each, right after the local property name table
//   a user       0x04 local property count (u16), 0x08 asset call count (u32), from 0x38 the local property
//                names (u64 each), the user parameters (u32 each), the calls' sort order (u16 each), then
//                4-aligned the asset calls (0x30 bytes each): 0x00 key (u64, name table), 0x0a flag (u16, 1 =
//                container), 0x20 parameter start (u64, from the asset parameter records)
//
// Positions. Zig keeps every position in a usize and adds them with plain `+`, which wraps in the release build
// (ReleaseFast) on a file with absurd 64-bit fields. Positions here are `usz` with the same (wrapping) arithmetic, and
// every read goes through `read_*_at`, which turns a position past sz::max into INVALID_DATA (Zig's read at such an
// offset is out of bounds too, so the answer is the same).
//
// Faults: malformed data returns bytes::INVALID_DATA (Zig error.InvalidData). Zig's error.OutOfMemory has no C3
// counterpart: C3 allocators stop the program when memory runs out. Zig's null results (no such user, parameter or
// name) are the fault NOT_FOUND.
module goggles::formats::elink;
import goggles::core::bytes;
import goggles::core::hash;
import std::math;

<* `find_user`, `asset_param_index`, `name_of_value`: there is no such user / parameter, or the word isn't a name
   (Zig returns null). *>
excuse NOT_FOUND;

const String HEADER_MAGIC = "XLNK";
const uint SUPPORTED_VERSION = 0x24;
const usz USER_TABLE_POS = 0x60;
const usz USER_HEADER_LENGTH = 0x38;
const usz ASSET_CALL_LENGTH = 0x30;
const usz PARAM_DEFINE_HEADER_LENGTH = 0x18;
const usz PARAM_DEFINE_ENTRY_LENGTH = 24;
const ushort CONTAINER_FLAG = 1;
// an asset parameter record's u32 values: what the top byte means
const char VALUE_KIND_DIRECT = 0;
const char VALUE_KIND_NAME = 1;
const uint VALUE_INDEX_MASK = 0x00ff_ffff;
<* Why 64: a record's present-mask is a u64, one bit per asset parameter. *>
const usz MAX_ASSET_PARAMS = 64;

// ------------------------------------------------------------------------------------------- position helpers

<* `position` as a read offset; positions past sz::max lie outside any data. *>
fn sz? read_offset(usz position) @local
{
	if (position > (usz)sz::max) return bytes::INVALID_DATA~;
	return (sz)position;
}

fn ushort? read_u16_at(char[] data, usz position) @local => bytes::u16_at(data, read_offset(position)!);
fn uint? read_u32_at(char[] data, usz position) @local => bytes::u32_at(data, read_offset(position)!);
fn ulong? read_u64_at(char[] data, usz position) @local => bytes::u64_at(data, read_offset(position)!);
fn float? read_f32_at(char[] data, usz position) @local => bytes::f32_at(data, read_offset(position)!);
fn char[]? read_c_string_at(char[] data, usz position) @local => bytes::c_string_at(data, read_offset(position)!);

<* `n` rounded up to a multiple of `alignment` (a power of two), wrapping like Zig's ReleaseFast alignUp. *>
fn usz align_position_up(usz n, usz alignment) @local => (n + alignment - 1) & ~(alignment - 1);

// --------------------------------------------------------------------------------------------- calls and records

<* One asset call of a user. *>
struct AssetCall
{
	<* where the call's 0x30-byte entry starts in the file *>
	usz entry_pos;
	<* a container only groups other calls and has no parameter record *>
	bool is_container;
	<* the call's parameter record, counted from the asset parameter records (only for a non-container) *>
	ulong param_start;
}

<* One asset parameter record: which parameters are set and their values (as the file's u32 words). Zero it to
   start empty (`AssetParams params;`). *>
struct AssetParams
{
	ulong present_mask;
	uint[64] value_words;
}

<*
 @require param_index < 64 : "an asset parameter index is below 64"
*>
fn bool AssetParams.has(&self, char param_index) => (self.present_mask >> param_index) & 1 == 1;

<*
 Sets (or replaces) a parameter's value word.

 @require param_index < 64 : "an asset parameter index is below 64"
*>
fn void AssetParams.set(&self, char param_index, uint value_word)
{
	self.present_mask |= (ulong)1 << param_index;
	self.value_words[param_index] = value_word;
}

<* A value word pointing at direct value `direct_value_index`. *>
fn uint direct_value_word(uint direct_value_index)
{
	return ((uint)VALUE_KIND_DIRECT << 24) | (direct_value_index & VALUE_INDEX_MASK);
}

// ----------------------------------------------------------------------------------------------------- reading

<* A read-only view of an ELink file (borrows `data`). Make one with `elink::parse`. *>
struct ElinkTable
{
	char[] data;
	usz user_count;
	usz user_pos_table_pos;
	usz user_param_count;
	usz asset_param_count;
	<* where the asset parameters' 24-byte definitions start *>
	usz asset_param_define_pos;
	<* the parameter names' string base *>
	usz param_name_base;
	usz asset_param_base;
	usz direct_value_pos;
	usz direct_value_count;
	usz name_table_pos;
}

<* Reads the header and the parameter definitions' header. INVALID_DATA when `data` isn't a version 0x24 XLNK file
   whose data size is its length, or its tables don't fit. *>
fn ElinkTable? parse(char[] data)
{
	if (data.len < (sz)USER_TABLE_POS || (String)data[:4] != HEADER_MAGIC) return bytes::INVALID_DATA~;
	if (bytes::u32_at(data, 0x08)! != SUPPORTED_VERSION) return bytes::INVALID_DATA~;
	if ((usz)bytes::u32_at(data, 0x04)! != (usz)data.len) return bytes::INVALID_DATA~;
	usz user_count = bytes::u32_at(data, 0x48)!;
	usz user_pos_table_pos = align_position_up(USER_TABLE_POS + 4 * user_count, 8);
	usz param_define_pos = user_pos_table_pos + 8 * user_count;
	usz param_define_size = read_u32_at(data, param_define_pos)!;
	usz user_param_count = read_u32_at(data, param_define_pos + 0x04)!;
	usz asset_param_count = read_u32_at(data, param_define_pos + 0x08)!;
	usz trigger_param_count = read_u64_at(data, param_define_pos + 0x10)!;
	usz entries_pos = param_define_pos + PARAM_DEFINE_HEADER_LENGTH;
	usz local_property_table_pos = bytes::u64_at(data, 0x20)!;
	usz local_property_count = bytes::u32_at(data, 0x28)!;
	usz local_property_enum_count = bytes::u32_at(data, 0x2c)!;
	ElinkTable table = {
		.data = data,
		.user_count = user_count,
		.user_pos_table_pos = user_pos_table_pos,
		.user_param_count = user_param_count,
		.asset_param_count = asset_param_count,
		.asset_param_define_pos = entries_pos + PARAM_DEFINE_ENTRY_LENGTH * user_param_count,
		.param_name_base = entries_pos + PARAM_DEFINE_ENTRY_LENGTH * (user_param_count + asset_param_count + trigger_param_count),
		.asset_param_base = param_define_pos + param_define_size,
		.direct_value_pos = local_property_table_pos + 8 * (local_property_count + local_property_enum_count),
		.direct_value_count = bytes::u32_at(data, 0x30)!,
		.name_table_pos = bytes::u64_at(data, 0x58)!,
	};
	if (asset_param_count > MAX_ASSET_PARAMS) return bytes::INVALID_DATA~;
	if (table.asset_param_base > (usz)data.len || table.name_table_pos > (usz)data.len) return bytes::INVALID_DATA~;
	if (table.direct_value_pos + 4 * table.direct_value_count > (usz)data.len) return bytes::INVALID_DATA~;
	return table;
}

<* The position of the user called `user_name`; NOT_FOUND when the file has none. *>
fn usz? ElinkTable.find_user(&self, String user_name)
{
	uint wanted_hash = hash::crc32_checksum(user_name);
	for (usz user_index = 0; user_index < self.user_count; user_index++)
	{
		if (read_u32_at(self.data, USER_TABLE_POS + 4 * user_index)! != wanted_hash) continue;
		return (usz)read_u64_at(self.data, self.user_pos_table_pos + 8 * user_index)!;
	}
	return NOT_FOUND~;
}

<* The index of the asset parameter called `param_name` ("Red", "RuntimeAssetName"); NOT_FOUND when there is none.
   Always below 64 (checked by `parse`). *>
fn char? ElinkTable.asset_param_index(&self, String param_name)
{
	for (usz param_index = 0; param_index < self.asset_param_count; param_index++)
	{
		usz name_offset = read_u64_at(self.data, self.asset_param_define_pos + PARAM_DEFINE_ENTRY_LENGTH * param_index)!;
		char[] name = read_c_string_at(self.data, self.param_name_base + name_offset)!;
		if ((String)name == param_name) return (char)param_index;
	}
	return NOT_FOUND~;
}

fn usz? ElinkTable.asset_call_count(&self, usz user_pos)
{
	return read_u32_at(self.data, user_pos + 0x08)!;
}

<* Asset call `call_index` of the user at `user_pos`. *>
fn AssetCall? ElinkTable.asset_call(&self, usz user_pos, usz call_index)
{
	usz local_property_count = read_u16_at(self.data, user_pos + 0x04)!;
	usz call_count = self.asset_call_count(user_pos)!;
	if (call_index >= call_count) return bytes::INVALID_DATA~;
	usz sort_table_pos = user_pos + USER_HEADER_LENGTH + 8 * local_property_count + 4 * self.user_param_count;
	usz call_table_pos = align_position_up(sort_table_pos + 2 * call_count, 4);
	usz entry_pos = call_table_pos + ASSET_CALL_LENGTH * call_index;
	if (entry_pos + ASSET_CALL_LENGTH > (usz)self.data.len) return bytes::INVALID_DATA~;
	return {
		.entry_pos = entry_pos,
		.is_container = read_u16_at(self.data, entry_pos + 0x0a)! & CONTAINER_FLAG != 0,
		.param_start = read_u64_at(self.data, entry_pos + 0x20)!,
	};
}

<* A non-container call's parameter record. *>
fn AssetParams? ElinkTable.read_asset_params(&self, ulong param_start)
{
	usz record_pos = self.asset_param_base + (usz)param_start;
	AssetParams params = { .present_mask = read_u64_at(self.data, record_pos)! };
	usz word_pos = record_pos + 8;
	for (char param_index = 0; param_index < 64; param_index++)
	{
		if ((params.present_mask >> param_index) & 1 == 0) continue;
		params.value_words[param_index] = read_u32_at(self.data, word_pos)!;
		word_pos += 4;
	}
	return params;
}

<* The string a name-kind value word points to (a view into the file); NOT_FOUND when the word holds something else,
   such as a number. *>
fn char[]? ElinkTable.name_of_value(&self, uint value_word)
{
	if (value_word >> 24 != VALUE_KIND_NAME) return NOT_FOUND~;
	return read_c_string_at(self.data, self.name_table_pos + (value_word & VALUE_INDEX_MASK))!;
}

<* The index of the direct value closest to `wanted` (the file only stores numbers in this table, so a new color is
   made of the nearest numbers it already has; between 0 and 1 they are at most 0.026 apart). The first of equally
   close values wins. INVALID_DATA when the table has no direct values. *>
fn uint? ElinkTable.nearest_direct_value(&self, float wanted)
{
	if (self.direct_value_count == 0) return bytes::INVALID_DATA~;
	usz best_index = 0;
	float best_distance = float::inf;
	for (usz value_index = 0; value_index < self.direct_value_count; value_index++)
	{
		float value = read_f32_at(self.data, self.direct_value_pos + 4 * value_index)!;
		float distance = math::abs(value - wanted);
		if (distance < best_distance)
		{
			best_distance = distance;
			best_index = value_index;
		}
	}
	// direct_value_count is a u32, so the index fits (Zig's cast can't fail either)
	return (uint)best_index;
}

// ----------------------------------------------------------------------------------------------------- writing

<* Builds a changed copy of an ELink file: new parameter records are appended and calls pointed at them.
   `ElinkWriter writer; writer.init(allocator, &table); defer writer.free();` *>
struct ElinkWriter
{
	Allocator allocator;
	ElinkTable* table;
	bytes::Buffer out;
}

<* Starts from a copy of the table's file (in `allocator`). *>
fn ElinkWriter* ElinkWriter.init(&self, Allocator allocator, ElinkTable* table)
{
	self.allocator = allocator;
	self.table = table;
	self.out.init(allocator);
	self.out.append(table.data);
	return self;
}

fn void ElinkWriter.free(&self)
{
	self.out.free();
}

<* Appends `params` as a new record (8-aligned) and points `call` at it. INVALID_DATA for a container call. *>
fn void? ElinkWriter.repoint_call(&self, AssetCall call, AssetParams* params)
{
	if (call.is_container) return bytes::INVALID_DATA~;
	self.out.align_to(8);
	usz record_pos = (usz)self.out.len();
	self.out.append_u64(params.present_mask);
	for (char param_index = 0; param_index < 64; param_index++)
	{
		if ((params.present_mask >> param_index) & 1 == 0) continue;
		self.out.append_u32(params.value_words[param_index]);
	}
	self.out.put_u64((sz)call.entry_pos + 0x20, (ulong)(record_pos - self.table.asset_param_base));
}

<* The finished file, with the header's data size updated. The caller owns it (allocated in the writer's allocator,
   free with `alloc::free(allocator, file.ptr)`); the writer is left empty. INVALID_DATA when the file grew past 4 GiB
   (the writer keeps its bytes then). *>
fn char[]? ElinkWriter.finish(&self)
{
	if ((usz)self.out.len() > (usz)uint::max) return bytes::INVALID_DATA~;
	self.out.put_u32(0x04, (uint)self.out.len());
	return self.out.to_owned_slice();
}
