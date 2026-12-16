// AINB: small, careful edits of the game's AI/logic node files (Logic/*.logic.module.ainb, Sequence/*.module.ainb,
// AI/*.root.ainb): constant inputs (Zig src/formats/ainb.zig).
//
// Only what the patches need. An input entry is 16 bytes: name offset, link (0xFFFF = constant, unlinked), flags,
// value. Names and string constants live in the string pool (its offset is at 0x24), the last section of the file.
//
// Patched files go into the seed's romfs, so offsets, counts and output bytes must match the Zig reference exactly.
//
// Faults: data too short to hold what is read returns bytes::INVALID_DATA (Zig error.InvalidData). Zig's
// error.OutOfMemory has no C3 counterpart: C3 allocators stop the program when memory runs out.
module goggles::formats::ainb;
import goggles::core::bytes;
import std::collections::list;

<* Where the string pool's offset is stored in the header. *>
const sz STRING_POOL_OFFSET_FIELD = 0x24;
<* Where the scan for input entries starts. *>
const sz FIRST_INPUT_SCAN_OFFSET = 0x74;
<* One input entry: name offset, link, flags, value (4 bytes each). *>
const sz INPUT_ENTRY_SIZE = 16;
<* The link of an input that is a constant (not linked to another node's output). *>
const uint UNLINKED_INPUT = 0xFFFF;
<* The two flag values a constant input carries. *>
const uint CONSTANT_INPUT_FLAGS_A = 0x01800000;
const uint CONSTANT_INPUT_FLAGS_B = 0x00800000;
<* The top bit of an input's name offset is a flag, not part of the offset. *>
const uint NAME_OFFSET_MASK = 0x7FFFFFFF;

alias OffsetList = List{sz};

<*
 The result of `repoint_string_constant`: the new bytes (owned by the allocator passed in) and how many inputs changed.
*>
struct Repointed
{
	char[] data;
	sz count;
}

<*
 Offsets of the values of constant (unlinked) int inputs named `param_name` holding `value` (Zig constOffsets).
 The slice belongs to `allocator`: free it with `alloc::free(allocator, offsets)`.

 @return? bytes::INVALID_DATA : "the header or an input entry lies past the end of the data"
*>
fn sz[]? find_constant_int_input_offsets(Allocator allocator, char[] data, char[] param_name, int value)
{
	sz pool = bytes::u32_at(data, STRING_POOL_OFFSET_FIELD)!;
	sz? target = find_zero_terminated_name(data, param_name, pool);
	if (catch target) return {};
	sz name_offset = target - pool;
	if (pool < INPUT_ENTRY_SIZE) return {};

	OffsetList hits;
	hits.init(allocator);
	defer hits.free();
	// Every 4-byte step is tried, as in Zig: entries aren't parsed, just recognised by their shape.
	for (sz offset = FIRST_INPUT_SCAN_OFFSET; offset < pool - INPUT_ENTRY_SIZE; offset += 4)
	{
		uint name = bytes::u32_at(data, offset)!;
		uint link = bytes::u32_at(data, offset + 4)!;
		uint flags = bytes::u32_at(data, offset + 8)!;
		int constant_value = bytes::i32_at(data, offset + 12)!;
		// why: a constant input is unlinked (0xFFFF) and has one of the two "constant" flag values
		bool is_constant = link == UNLINKED_INPUT && (flags == CONSTANT_INPUT_FLAGS_A || flags == CONSTANT_INPUT_FLAGS_B);
		if ((sz)(name & NAME_OFFSET_MASK) == name_offset && is_constant && constant_value == value)
		{
			hits.push(offset + 12);
		}
	}
	return hits.to_array(allocator);
}

<*
 Points every constant string input `param_name` == `old_text` at `new_text`, appended to the string pool (the last
 section). Returns the new bytes and how many inputs changed; with 0 the data is returned unchanged, copied
 (Zig repointStringConst).

 @return? bytes::INVALID_DATA : "the header or an input entry lies past the end of the data"
*>
fn Repointed? repoint_string_constant(Allocator allocator, char[] data, char[] param_name, char[] old_text, char[] new_text)
{
	sz pool = bytes::u32_at(data, STRING_POOL_OFFSET_FIELD)!;
	// The pool must end with a zero, so the appended string starts right after one.
	if (data.len == 0 || data[^1] != 0) return copy_unchanged(allocator, data);
	sz? old_offset = find_pool_string_offset(data, pool, old_text);
	if (catch old_offset) return copy_unchanged(allocator, data);
	// Zig's @intCast(old_off) to i32: a pool offset past 2 GiB can't happen in a game file (Zig would stop there).
	sz[] hits = find_constant_int_input_offsets(allocator, data, param_name, (int)old_offset)!;
	defer alloc::free(allocator, hits);
	if (hits.len == 0) return copy_unchanged(allocator, data);

	bytes::Buffer out;
	out.init(allocator);
	defer out.free();
	out.append(data);
	int new_offset = (int)(out.len() - pool);
	out.append(new_text);
	out.append_byte(0);
	foreach (hit : hits) bytes::put_i32(out.bytes(), hit, new_offset);
	return { .data = out.to_owned_slice(), .count = hits.len };
}

fn Repointed copy_unchanged(Allocator allocator, char[] data) @local
{
	return { .data = alloc::clone_slice(allocator, data), .count = 0 };
}

<*
 First position at or after `start` where `needle` occurs in `data`, as Zig's std.mem.indexOfPos.
 One difference: Zig returns `start` for an empty needle even past the end; here past the end is "none", so the
 callers' loops end instead of running forever (no patch searches for an empty name).
*>
fn sz? index_of_from(char[] data, sz start, char[] needle) @private
{
	if (needle.len > data.len) return NOT_FOUND~;
	if (needle.len == 0) return start <= data.len ? start : NOT_FOUND~;
	for (sz at = start; at <= data.len - needle.len; at++)
	{
		if (mem::equals(data[at:needle.len], needle)) return at;
	}
	return NOT_FOUND~;
}

<* Not found: the Zig functions return null. *>
excuse NOT_FOUND @private;

<* Offset of `name` followed by a zero byte, searched from `from` (Zig findCString). *>
fn sz? find_zero_terminated_name(char[] data, char[] name, sz from) @local
{
	sz start = from;
	while (true)
	{
		sz at = index_of_from(data, start, name)!;
		if (at + name.len < data.len && data[at + name.len] == 0) return at;
		start = at + 1;
	}
}

<*
 Offset (inside the string pool) of the whole string `text`, preceded and followed by a zero (Zig poolStringOffset).
*>
fn sz? find_pool_string_offset(char[] data, sz pool, char[] text) @private
{
	if (pool == 0) return NOT_FOUND~;
	sz start = pool;
	while (true)
	{
		sz at = index_of_from(data, start, text)!;
		if (at > 0 && data[at - 1] == 0 && at + text.len < data.len && data[at + text.len] == 0) return at - pool;
		start = at + 1;
	}
}
