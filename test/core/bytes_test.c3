// Tests for goggles::core::bytes (src/core/bytes.c3).
module goggles::tests::core::bytes @test;
import goggles::core::bytes;

// Zig test "read helpers stay in bounds"
fn void read_helpers_stay_in_bounds()
{
	char[5] data = { 1, 2, 3, 4, 5 };
	assert(bytes::u16_at(&data, 0)!! == 0x0201);
	assert(bytes::u32_at(&data, 1)!! == 0x05040302);
	assert(@catch(bytes::u32_at(&data, 2)) == bytes::INVALID_DATA);
	assert(bytes::u24_at(&data, 0, true)!! == 0x010203);
}

fn void reads_are_little_endian_with_exact_widths()
{
	char[8] data = { 0xFF, 0xFE, 0xFD, 0xFC, 0x01, 0x02, 0x03, 0x84 };
	assert(bytes::u8_at(&data, 7)!! == 0x84);
	assert(bytes::u16_at(&data, 0)!! == 0xFEFF);
	assert(bytes::i32_at(&data, 0)!! == (int)0xFCFDFEFF);
	assert(bytes::i32_at(&data, 0)!! == -50462977);
	assert(bytes::u64_at(&data, 0)!! == 0x84030201FCFDFEFF);
	assert(bytes::u24_at(&data, 0, false)!! == 0xFDFEFF);
	assert(bytes::u24_at(&data, 5, true)!! == 0x020384);
	char[4] one_point_five = { 0x00, 0x00, 0xC0, 0x3F };
	assert(bytes::f32_at(&one_point_five, 0)!! == 1.5f);
}

fn void every_read_rejects_the_byte_past_the_end()
{
	char[8] data;
	assert(@catch(bytes::u8_at(&data, 8)) == bytes::INVALID_DATA);
	assert(@catch(bytes::u16_at(&data, 7)) == bytes::INVALID_DATA);
	assert(@catch(bytes::u24_at(&data, 6, false)) == bytes::INVALID_DATA);
	assert(@catch(bytes::i32_at(&data, 5)) == bytes::INVALID_DATA);
	assert(@catch(bytes::f32_at(&data, 5)) == bytes::INVALID_DATA);
	assert(@catch(bytes::u64_at(&data, 1)) == bytes::INVALID_DATA);
	// the last fitting offset still reads
	assert(@ok(bytes::u16_at(&data, 6)));
	assert(@ok(bytes::u64_at(&data, 0)));
	// why: Zig's `offset + size` would trap for offsets this large; the C3 check must not wrap into a "fits"
	assert(@catch(bytes::u32_at(&data, sz::max - 1)) == bytes::INVALID_DATA);
	assert(@catch(bytes::u24_at(&data, sz::max, true)) == bytes::INVALID_DATA);
}

fn void slices_and_c_strings()
{
	char[] data = "abc\0de";
	assert((String)bytes::slice_at(data, 1, 3)!! == "bc");
	assert(bytes::slice_at(data, 6, 6)!!.len == 0);
	assert(@catch(bytes::slice_at(data, 3, 2)) == bytes::INVALID_DATA);
	assert(@catch(bytes::slice_at(data, 0, 7)) == bytes::INVALID_DATA);
	assert((String)bytes::c_string_at(data, 0)!! == "abc");
	assert(bytes::c_string_at(data, 3)!!.len == 0);
	// "de" has no terminator; an offset at the end finds none either; past the end is rejected outright
	assert(@catch(bytes::c_string_at(data, 4)) == bytes::INVALID_DATA);
	assert(@catch(bytes::c_string_at(data, 6)) == bytes::INVALID_DATA);
	assert(@catch(bytes::c_string_at(data, 7)) == bytes::INVALID_DATA);
}

fn void puts_write_little_endian()
{
	char[18] data;
	bytes::put_u16(&data, 0, 0x1234);
	bytes::put_u32(&data, 2, 0xA1B2C3D4);
	bytes::put_i32(&data, 6, -2);
	bytes::put_u64(&data, 10, 0x0102030405060708);
	char[18] expected = {
		0x34, 0x12, 0xD4, 0xC3, 0xB2, 0xA1, 0xFE, 0xFF, 0xFF,
		0xFF, 0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01,
	};
	// why: == on two char[] slices compares where they point, not their bytes; on arrays it compares the bytes
	assert(data == expected);
	assert(bytes::u64_at(&data, 10)!! == 0x0102030405060708);
	assert(bytes::i32_at(&data, 6)!! == -2);
}

fn void align_up_rounds_to_the_next_multiple()
{
	assert(bytes::align_up(0, 4) == 0);
	assert(bytes::align_up(1, 4) == 4);
	assert(bytes::align_up(4, 4) == 4);
	assert(bytes::align_up(5, 8) == 8);
	assert(bytes::align_up(0x1001, 0x1000) == 0x2000);
	assert(bytes::align_up(7, 1) == 7);
}

fn void buffer_appends_aligns_and_patches()
{
	Buffer buffer;
	buffer.init(mem);
	defer buffer.free();
	assert(buffer.len() == 0);
	buffer.append("AB");
	buffer.append_byte(0x7F);
	buffer.align_to(4);
	assert(buffer.len() == 4);
	buffer.append_u16(0xBEEF);
	buffer.align_with(8, 0xAA);
	sz size_offset = buffer.reserve(4);
	assert(size_offset == 8);
	buffer.append_u32(0xDEADBEEF);
	buffer.append_u64(0x1122334455667788);
	buffer.append_zeros(2);
	buffer.put_u32(size_offset, (uint)buffer.len());
	buffer.put_u16(0, 0x4241);
	char[] expected = {
		0x41, 0x42, 0x7F, 0x00, 0xEF, 0xBE, 0xAA, 0xAA,
		0x1A, 0x00, 0x00, 0x00, 0xEF, 0xBE, 0xAD, 0xDE,
		0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11,
		0x00, 0x00,
	};
	assert(buffer.len() == expected.len && mem::equals(buffer.bytes(), expected));
	buffer.put_u64(16, 1);
	assert(bytes::u64_at(buffer.bytes(), 16)!! == 1);
}

fn void buffer_hands_over_its_bytes_and_empties()
{
	Buffer buffer;
	buffer.init(mem);
	defer buffer.free();
	buffer.append("xyz");
	char[] owned_bytes = buffer.to_owned_slice();
	defer free(owned_bytes);
	assert((String)owned_bytes == "xyz");
	assert(buffer.len() == 0);
	// the buffer stays usable after handing its bytes over
	buffer.append_byte(1);
	assert(buffer.len() == 1);
}
