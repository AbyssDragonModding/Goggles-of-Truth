// The unit tests of Zig 0.17.1's lib/std/compress/flate/Compress.zig for the parts ported to src/formats/flate.c3
// (huffman.build, buildClen, clenHlen), and token.zig's length/distance code tables against RFC 1951. This file is in
// the module itself (test sources only) because those functions are @private.
module goggles::formats::flate;

fn void huffman_build_matches_zig() @test
{
	ushort[8] codes;
	char[8] bits;
	ushort last_nonzero;
	ushort[8] regular_freqs = { 1, 1, 0, 8, 8, 0, 2, 4 };

	uint total = huffman_build(&regular_freqs, &codes, &bits, 15, true, &last_nonzero);
	codes[2] = 0;
	codes[5] = 0;
	assert(bits == (char[8]){ 4, 4, 0, 2, 2, 0, 3, 2 });
	assert(codes == (ushort[8]){ 0b0111, 0b1111, 0, 0b00, 0b10, 0, 0b011, 0b01 });
	assert(total == 54);
	assert(last_nonzero == 7);

	// Limited to 3 bits.
	bits = {};
	total = huffman_build(&regular_freqs, &codes, &bits, 3, true, &last_nonzero);
	codes[2] = 0;
	codes[5] = 0;
	assert(bits == (char[8]){ 3, 3, 0, 2, 2, 0, 3, 3 });
	assert(codes == (ushort[8]){ 0b001, 0b101, 0, 0b00, 0b10, 0, 0b011, 0b111 });
	assert(total == 56);
	assert(last_nonzero == 7);

	// An empty tree still has one code.
	bits = {};
	ushort[2] no_freqs = { 0, 0 };
	total = huffman_build(&no_freqs, codes[:2], bits[:2], 15, true, &last_nonzero);
	assert(bits[0] == 1 && bits[1] == 0);
	assert(codes[0] == 0);
	assert(total == 0);
	assert(last_nonzero == 0);

	// Incomplete codes are completed when they are not allowed.
	ushort[2][3] incomplete_cases = { { 0, 0 }, { 0, 1 }, { 1, 0 } };
	foreach (incomplete : incomplete_cases)
	{
		bits = {};
		total = huffman_build(&incomplete, codes[:2], bits[:2], 15, false, &last_nonzero);
		assert(bits[0] == 1 && bits[1] == 1);
		assert(codes[0] == 0 && codes[1] == 1);
		assert(total == (uint)incomplete[0] + incomplete[1]);
		assert(last_nonzero == 1);
	}
}

fn void build_clen_matches_zig() @test
{
	char[318] out_values;
	char[318] out_extra;
	ushort[19] out_freqs;
	char[31 + 148] dyn_bits;
	char[31] head = { 1, 2, 2, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 0, 1, 0, 0, 1, 0 };
	dyn_bits[:31] = head[..];
	// The rest (138 + 10 zeros) is already zero; the 31st value above is the first of them.
	uint extra_bitsize;
	usz len = build_clen(dyn_bits[:30 + 148], &out_values, &out_extra, &out_freqs, &extra_bitsize);
	char[20] expected_values = { 1, 2, 2, 3, 3, 3, 4, 16, 5, 16, 16, 5, 5, 0, 1, 0, 0, 1, 18, 17 };
	assert(len == 20);
	assert(mem::equals(out_values[:len], expected_values[..]));
	char[20] expected_extra = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 3, 0, 0, 0, 0, 0, 0, 0, 127, 7 };
	assert(mem::equals(out_extra[:len], expected_extra[..]));
	assert(extra_bitsize == 2 + 2 + 2 + 7 + 3);
	assert(out_freqs == (ushort[19]){ 3, 3, 2, 3, 1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 1, 1 });
}

fn void clen_hlen_matches_zig() @test
{
	ushort[19] freqs;
	assert(clen_hlen(&freqs) == 0);
	foreach (usz position, symbol : CODEGEN_ORDER)
	{
		freqs[symbol] = 1;
		uint expected = position + 1 > 4 ? (uint)(position + 1 - 4) : 0;
		assert(clen_hlen(&freqs) == expected);
		freqs[symbol] = 0;
	}
}

fn void length_and_distance_codes_follow_rfc1951() @test
{
	// RFC 1951 3.2.5: length codes 257..285 with their base lengths and extra bits.
	ushort[29] length_bases = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
		131, 163, 195, 227, 258 };
	char[29] length_extra = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
	for (uint code = 0; code < 29; code++)
	{
		assert(len_code_base(code) + 3 == length_bases[code]);
		assert(len_code_extra_bits(code) == length_extra[code]);
	}
	for (uint length = 3; length <= 258; length++)
	{
		uint code = len_code_of((char)(length - 3));
		assert(len_code_base(code) + 3 <= length);
		assert(length - 3 - len_code_base(code) < (1u << len_code_extra_bits(code)) || code == 28);
	}
	for (uint code = 0; code < 30; code++)
	{
		assert(dist_code_base(code) + 1 == DIST_BASE[code]);
		assert(dist_code_extra_bits(code) == DIST_EXTRA[code]);
	}
	for (uint distance = 1; distance <= 32768; distance++)
	{
		uint code = dist_code_of((ushort)(distance - 1));
		assert(dist_code_base(code) + 1 <= distance);
		assert(distance - 1 - dist_code_base(code) < (1u << dist_code_extra_bits(code)));
	}
}
