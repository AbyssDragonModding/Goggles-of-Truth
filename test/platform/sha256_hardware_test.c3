// Tests for goggles::platform::sha256_hardware (src/platform/sha256_hardware_*.c3): its SHA-256 must equal the standard
// library's for every length (the padding takes one or two last blocks depending on the length mod 64), from any
// starting address. On a processor without the SHA instructions both sides are the standard library's code.
module goggles::tests::platform::sha256_hardware @test;
import goggles::platform::sha256_hardware, std::hash::sha256;

<* Bytes that differ from block to block, so a block processed twice or skipped changes the digest. *>
macro char[] patterned_bytes(usz count) @local
{
	char[] data = mem::alloc_array(char, (sz)count);
	foreach (index, &byte : data) *byte = (char)(index * 7 + (index >> 9) + 3);
	return data;
}

fn void every_length_up_to_four_blocks_matches_the_standard_library()
{
	char[] data = patterned_bytes(300);
	defer free(data);
	for (usz start = 0; start < 4; start++)
	{
		for (usz length = 0; length + start <= 260; length++)
		{
			char[] part = data[start:length];
			assert(sha256_hardware::sha256_digest(part) == sha256::hash(part), "length %d from offset %d", length, start);
		}
	}
}

fn void large_inputs_match_the_standard_library()
{
	char[] data = patterned_bytes(3_000_001);
	defer free(data);
	usz[*] lengths = { 1_000, 4_096, 65_536, 1_000_063, 3_000_000 };
	foreach (length : lengths)
	{
		assert(sha256_hardware::sha256_digest(data[1:length]) == sha256::hash(data[1:length]), "length %d", length);
	}
}

fn void known_digest_of_abc()
{
	// FIPS 180-2's first example
	char[32] expected = x"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
	assert(sha256_hardware::sha256_digest("abc") == expected);
}

fn void the_hasher_fed_in_parts_matches_the_standard_library()
{
	char[] data = patterned_bytes(70_000);
	defer free(data);
	// part sizes that start, finish and skip over blocks in every way: inside one block, exactly to its end, across one
	usz[*] part_sizes = { 0, 1, 7, 63, 64, 65, 100, 128, 3, 4096, 129 };
	for (usz total = 0; total <= data.len; total += total < 700 ? 1 : 9_973)
	{
		Sha256Hasher hasher;
		hasher.init();
		usz fed = 0;
		usz part = 0;
		while (fed < total)
		{
			usz size = min(part_sizes[part % part_sizes.len], total - fed);
			hasher.update(data[fed:size]);
			fed += size;
			part++;
		}
		assert(hasher.final() == sha256::hash(data[:total]), "%d bytes in parts", total);
	}
}
