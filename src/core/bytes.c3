// Little-endian reading and writing helpers shared by every binary format (Zig src/core/bytes.zig).
//
// Reads are bounds-checked: a read past the end of the data returns INVALID_DATA instead of crashing, so a damaged or
// unexpected game file fails cleanly. Writes (`put_*`) are not: like Zig's slice writes they stop the program on a
// bad offset in Debug builds (C3 safe mode checks the slice bounds), so only use them on offsets the caller made.
//
// Bounds checks compare `data.len - offset` instead of Zig's `offset + size > data.len`: the result is the same for
// every offset, but an offset near sz::max can't wrap around (Zig would trap there; here it is INVALID_DATA).
module goggles::core::bytes;
import std::core::bitorder;
import std::collections::list;

<* A read outside the data, or a string without its terminator. Zig: error.InvalidData (ReadError). *>
excuse INVALID_DATA;

<* True when `size` bytes starting at `offset` lie inside `data`, without overflowing for huge offsets. *>
macro bool @range_fits_inside(char[] data, sz offset, sz size) @private
{
	return offset <= data.len && data.len - offset >= size;
}

fn char? u8_at(char[] data, sz offset)
{
	if (offset >= data.len) return INVALID_DATA~;
	return data[offset];
}

fn ushort? u16_at(char[] data, sz offset)
{
	if (!@range_fits_inside(data, offset, 2)) return INVALID_DATA~;
	return bitorder::read(data[offset:2], UShortLE);
}

fn uint? u32_at(char[] data, sz offset)
{
	if (!@range_fits_inside(data, offset, 4)) return INVALID_DATA~;
	return bitorder::read(data[offset:4], UIntLE);
}

fn int? i32_at(char[] data, sz offset)
{
	if (!@range_fits_inside(data, offset, 4)) return INVALID_DATA~;
	return bitorder::read(data[offset:4], IntLE);
}

fn ulong? u64_at(char[] data, sz offset)
{
	if (!@range_fits_inside(data, offset, 8)) return INVALID_DATA~;
	return bitorder::read(data[offset:8], ULongLE);
}

<* The 32 bits at `offset` reinterpreted as a float (no number conversion). *>
fn float? f32_at(char[] data, sz offset)
{
	return bitcast(u32_at(data, offset)!, float);
}

<* A 24-bit little- or big-endian number (BYML node counts and key indices). *>
fn uint? u24_at(char[] data, sz offset, bool big_endian)
{
	if (!@range_fits_inside(data, offset, 3)) return INVALID_DATA~;
	uint byte0 = data[offset];
	uint byte1 = data[offset + 1];
	uint byte2 = data[offset + 2];
	if (big_endian) return (byte0 << 16) | (byte1 << 8) | byte2;
	return byte0 | (byte1 << 8) | (byte2 << 16);
}

<* The bytes from `start` up to (not including) `end`, or INVALID_DATA when that range is outside the data. *>
fn char[]? slice_at(char[] data, sz start, sz end)
{
	if (start > end || end > data.len) return INVALID_DATA~;
	return data[start:end - start];
}

<*
 A zero-terminated string starting at `offset` (the terminator is not included). INVALID_DATA when `offset` is past
 the end or no zero byte follows it.
*>
fn char[]? c_string_at(char[] data, sz offset)
{
	if (offset > data.len) return INVALID_DATA~;
	for (sz terminator_index = offset; terminator_index < data.len; terminator_index++)
	{
		if (data[terminator_index] == 0) return data[offset:terminator_index - offset];
	}
	return INVALID_DATA~;
}

fn void put_u16(char[] data, sz offset, ushort value)
{
	bitorder::write(value, data[offset:2], UShortLE);
}

fn void put_u32(char[] data, sz offset, uint value)
{
	bitorder::write(value, data[offset:4], UIntLE);
}

fn void put_i32(char[] data, sz offset, int value)
{
	bitorder::write(value, data[offset:4], IntLE);
}

fn void put_u64(char[] data, sz offset, ulong value)
{
	bitorder::write(value, data[offset:8], ULongLE);
}

<*
 `n` rounded up to a multiple of `alignment` (a power of two). Wraps like Zig's ReleaseFast on overflow.

 @require alignment > 0 : "alignment must be a power of two"
*>
fn sz align_up(sz n, sz alignment)
{
	return (n + alignment - 1) & ~(alignment - 1);
}

// ------------------------------------------------------------------------------------------------- output buffer

<*
 A growable output buffer with little-endian append helpers. Owns its bytes through `allocator`; release them with
 `free()` (Zig: deinit) or take them with `to_owned_slice()`.

 Zig's append functions return error.OutOfMemory; C3's allocators stop the program when memory runs out instead, so
 these return nothing.
*>
struct Buffer
{
	List{char} written_bytes;
	Allocator allocator;
}

<* An empty buffer: nothing is allocated until the first append (Zig: `.empty`). *>
fn Buffer* Buffer.init(&self, Allocator allocator)
{
	self.allocator = allocator;
	self.written_bytes.init(allocator, initial_capacity: 0);
	return self;
}

fn void Buffer.free(&self)
{
	self.written_bytes.free();
}

fn sz Buffer.len(&self) => self.written_bytes.len();

<* The bytes written so far (a view: appending may move them). *>
fn char[] Buffer.bytes(&self) => self.written_bytes.array_view();

fn void Buffer.append(&self, char[] data)
{
	self.written_bytes.push_all(data);
}

fn void Buffer.append_byte(&self, char value)
{
	self.written_bytes.push(value);
}

fn void Buffer.append_zeros(&self, sz count)
{
	self.written_bytes.reserve(count);
	for (sz appended = 0; appended < count; appended++) self.written_bytes.push(0);
}

fn void Buffer.append_u16(&self, ushort value)
{
	char[2] raw;
	bitorder::write(value, &raw, UShortLE);
	self.append(&raw);
}

fn void Buffer.append_u32(&self, uint value)
{
	char[4] raw;
	bitorder::write(value, &raw, UIntLE);
	self.append(&raw);
}

fn void Buffer.append_u64(&self, ulong value)
{
	char[8] raw;
	bitorder::write(value, &raw, ULongLE);
	self.append(&raw);
}

<*
 Pads with `fill` bytes until the length is a multiple of `alignment`.

 @require alignment > 0 : "alignment must be at least 1"
*>
fn void Buffer.align_with(&self, sz alignment, char fill)
{
	while (self.written_bytes.len() % alignment != 0) self.written_bytes.push(fill);
}

<*
 Pads with zero bytes until the length is a multiple of `alignment`.

 @require alignment > 0 : "alignment must be at least 1"
*>
fn void Buffer.align_to(&self, sz alignment)
{
	self.align_with(alignment, 0);
}

<* Reserves `size` zero bytes and returns their offset (to fill in later with `put_*`). *>
fn sz Buffer.reserve(&self, sz size)
{
	sz offset = self.written_bytes.len();
	self.append_zeros(size);
	return offset;
}

fn void Buffer.put_u16(&self, sz offset, ushort value)
{
	put_u16(self.bytes(), offset, value);
}

fn void Buffer.put_u32(&self, sz offset, uint value)
{
	put_u32(self.bytes(), offset, value);
}

fn void Buffer.put_u64(&self, sz offset, ulong value)
{
	put_u64(self.bytes(), offset, value);
}

<*
 Hands the bytes over to the caller (allocated with this buffer's allocator, free them with it) and leaves the buffer
 empty, as Zig's toOwnedSlice does.
*>
fn char[] Buffer.to_owned_slice(&self)
{
	char[] owned_bytes = self.written_bytes.to_array(self.allocator);
	self.written_bytes.free();
	self.written_bytes.init(self.allocator, initial_capacity: 0);
	return owned_bytes;
}
