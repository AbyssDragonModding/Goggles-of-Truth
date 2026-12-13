// Tests for goggles::core::blake3_tree (src/core/blake3_tree.c3): BLAKE3 cut into pieces hashed on several threads must
// equal the standard library's BLAKE3 for every length. Small pieces (1, 2 and 4 chunks of 1 KB) put many piece
// boundaries and tree shapes into small inputs; the last tests use the real 1 MB pieces.
module goggles::tests::core::blake3_tree;
import goggles::core::blake3_tree, std::hash::blake3;

<* Bytes that differ from chunk to chunk, so a chunk hashed twice, skipped or numbered wrong changes the digest. *>
macro char[] patterned_bytes(usz count) @local
{
	char[] data = mem::alloc_array(char, (sz)count);
	foreach (index, &byte : data) *byte = (char)(index * 13 + (index >> 10) + 5);
	return data;
}

fn void small_pieces_match_the_standard_library() @test
{
	char[] data = patterned_bytes(20_000);
	defer free(data);
	usz[*] piece_chunk_counts = { 1, 2, 4 };
	usz[*] lengths = { 0, 1, 63, 64, 65, 1023, 1024, 1025, 2047, 2048, 2049, 3072, 4095, 4096, 4097, 5000, 7168,
		8191, 8192, 8193, 12_345, 16_384, 16_385, 20_000 };
	foreach (piece_chunk_count : piece_chunk_counts)
	{
		foreach (length : lengths)
		{
			char[] part = data[:length];
			char[32] expected = blake3::hash(part);
			assert(blake3_tree::digest_in_pieces(part, piece_chunk_count, 1) == expected, "%d bytes, pieces of %d chunks, 1 thread", length, piece_chunk_count);
			assert(blake3_tree::digest_in_pieces(part, piece_chunk_count, 7) == expected, "%d bytes, pieces of %d chunks, 7 threads", length, piece_chunk_count);
		}
	}
}

fn void every_length_around_chunk_boundaries_matches() @test
{
	char[] data = patterned_bytes(9 * 1024 + 70);
	defer free(data);
	for (usz length = 0; length <= data.len; length += 61)
	{
		assert(blake3_tree::digest_in_pieces(data[:length], 2, 3) == blake3::hash(data[:length]), "%d bytes", length);
	}
}

fn void large_inputs_match_the_standard_library() @test
{
	char[] data = patterned_bytes(9 * 1024 * 1024 + 777);
	defer free(data);
	usz[*] lengths = { 4 * 1024 * 1024 - 1, 4 * 1024 * 1024, 4 * 1024 * 1024 + 1, 5 * 1024 * 1024 + 300, 8 * 1024 * 1024,
		9 * 1024 * 1024 + 777 };
	foreach (length : lengths)
	{
		assert(blake3_tree::digest(data[:length]) == blake3::hash(data[:length]), "%d bytes", length);
	}
}
