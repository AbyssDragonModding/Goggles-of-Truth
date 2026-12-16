// Tests for goggles::core::wyhash (src/core/wyhash.c3): the test vectors of Zig 0.17's std/hash/wyhash.zig (from
// wyhash's own test_vector.cpp), plus the lengths where the one-shot hash changes path (16, 17, 47, 48, 49, 96, 97 bytes),
// pinned from Zig's Wyhash.hash(0, ...).
module goggles::tests::core::wyhash @test;
import goggles::core::wyhash;

fn void zig_test_vectors()
{
	assert(wyhash::hash(0, "") == 0x409638ee2bde459);
	assert(wyhash::hash(1, "a") == 0xa8412d091b5fe0a9);
	assert(wyhash::hash(2, "abc") == 0x32dd92e4b2915153);
	assert(wyhash::hash(3, "message digest") == 0x8619124089a3a16b);
	assert(wyhash::hash(4, "abcdefghijklmnopqrstuvwxyz") == 0x7a43afb61d7f5f40);
	assert(wyhash::hash(5, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789") == 0xff42329b90e50d58);
	assert(wyhash::hash(6, "12345678901234567890123456789012345678901234567890123456789012345678901234567890") == 0xc39cab13b115aad3);
}

fn void every_length_path_matches_zig()
{
	char[200] pattern;
	foreach (index, &byte : pattern) *byte = (char)(index * 7 + 3);
	sz[17] lengths = { 3, 4, 8, 15, 16, 17, 32, 33, 47, 48, 49, 64, 95, 96, 97, 145, 200 };
	ulong[17] zig_hashes = {
		0x5f537215ae3e82f9, 0x6cbf4a473d35cede, 0xdd7753dcc1e7d7a2, 0x2f88fdb9da44ad2b, 0x853aa766ce2f8c64,
		0x8c406b9bd1cbf3ff, 0x73d5bf9042fec682, 0x25cd17aea5279511, 0x62645a794bd2263f, 0x446d9fb23a188f73,
		0x271253a8708703e1, 0xbcf5787e11f15f3a, 0xbf2456fd5a765f20, 0x8461f4e504f284fb, 0xde2063f25fd5deac,
		0x9c89e55d6af66af1, 0x252464e8bd50954c,
	};
	foreach (index, length : lengths) assert(wyhash::hash(0, pattern[:length]) == zig_hashes[index]);
}
