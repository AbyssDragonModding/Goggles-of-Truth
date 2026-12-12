// Tests for goggles::formats::zstd (src/formats/zstd.c3).
//
// The first two tests are the Zig module's own tests. Every expected value here was printed by a throwaway Zig program
// built from the frozen src/formats/zstd.zig (release 0.8.9) and the same vendored zstd 1.5.7 C sources with the same
// macros as build.zig: compressed bytes are pinned by length and SHA-256 (the short fox frame byte for byte), and the
// dictionaries digest and the XXH3 vectors by value.
//
// Tests that read the game's romfs (GAME_ROMFS) return early when it is missing, so the suite runs on any computer.
module goggles::tests::formats::zstd;
import goggles::formats::zstd;
import goggles::formats::sarc;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::rng;
import goggles::core::fs;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

<* The Zig test's large file: compressible but not trivially (short random runs repeated at random distances). *>
fn char[] make_zig_test_large_file(Allocator allocator) @local
{
	char[] data = alloc::alloc_array(allocator, char, (sz)(zstd::LARGE_FILE_SIZE + 3 * 1024 * 1024));
	rng::Xoshiro256 random = rng::xoshiro256_from_seed(86);
	foreach (usz index, &byte : data) *byte = index % 64 < 40 ? (char)(index / 64) : random.random_byte();
	return data;
}

<* The harness's pattern bytes: byte i is (i * 7 + 3) mod 256. *>
fn char[] make_pattern(Allocator allocator, sz length) @local
{
	char[] data = alloc::alloc_array(allocator, char, length);
	foreach (usz index, &byte : data) *byte = (char)(index * 7 + 3);
	return data;
}

<* The romfs file at `relative_path`, or an empty slice (ptr null) when the romfs or the file is missing. *>
fn char[] read_romfs_file(String relative_path) @local
{
	@pool()
	{
		String path = GAME_ROMFS.tconcat(relative_path);
		if (!fs::exists(path)) return {};
		return fs::read_all(mem, path)!!;
	};
}

// ---------------------------------------------------------------------------------------------------- Zig's tests

fn void a_large_file_compresses_the_same_on_any_number_of_workers_and_unpacks_again() @test
{
	char[] data = make_zig_test_large_file(mem);
	defer alloc::free(mem, data.ptr);
	assert(sha256_hex_is(data, "bb58d761d0487234ea4551929aaca9bec1869bd521db598b2e37a0bce4752dc1"));
	char[] one_worker = zstd::compress_large_file(mem, data, null, 1)!!;
	defer alloc::free(mem, one_worker.ptr);
	char[] four_workers = zstd::compress_large_file(mem, data, null, 4)!!;
	defer alloc::free(mem, four_workers.ptr);
	assert(one_worker == four_workers);
	char[] back = zstd::decompress_plain(mem, four_workers)!!;
	defer alloc::free(mem, back.ptr);
	assert(back == data);
	// and the same bytes as Zig's compressPlain wrote for it (which takes the large-file path on this machine's workers)
	assert(one_worker.len == 7919465);
	assert(sha256_hex_is(one_worker, "13894d5b728dc03e7b8566c97ae99bd0448f3d0c9fd5da6e24af1b547964817c"));
}

fn void plain_round_trip() @test
{
	String text = "the quick brown fox jumps over the lazy dog, the quick brown fox";
	char[] packed_bytes = zstd::compress_plain(mem, text)!!;
	defer alloc::free(mem, packed_bytes.ptr);
	char[] back = zstd::decompress_plain(mem, packed_bytes)!!;
	defer alloc::free(mem, back.ptr);
	assert((String)back == text);
}

// ---------------------------------------------------------------------------------------------------- parity

fn void compressed_bytes_match_zig_without_a_dictionary() @test
{
	char[*] zig_fox_frame = x"28b52ffd2040ad0100d40274686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672c20010085892a03";
	char[] fox_frame = zstd::compress_plain(mem, "the quick brown fox jumps over the lazy dog, the quick brown fox")!!;
	defer alloc::free(mem, fox_frame.ptr);
	assert(fox_frame == zig_fox_frame[..]);

	char[] pattern = make_pattern(mem, 100000);
	defer alloc::free(mem, pattern.ptr);
	char[] pattern_frame = zstd::compress_plain(mem, pattern)!!;
	defer alloc::free(mem, pattern_frame.ptr);
	assert(pattern_frame.len == 279);
	assert(sha256_hex_is(pattern_frame, "10460ffbb2a0425cb9f85d9fce33b320e5eb5cde6b4d31975cec589c82eb2bd6"));
}

fn void a_reused_context_writes_the_same_bytes() @test
{
	char[] pattern = make_pattern(mem, 100000);
	defer alloc::free(mem, pattern.ptr);
	zstd::ReusableCompression reusable;
	defer reusable.free();
	for (int round = 0; round < 3; round++)
	{
		char[] frame = zstd::compress_plain_reusing(mem, pattern[:50000 + round * 20000], &reusable)!!;
		defer alloc::free(mem, frame.ptr);
		char[] fresh = zstd::compress_plain(mem, pattern[:50000 + round * 20000])!!;
		defer alloc::free(mem, fresh.ptr);
		assert(frame == fresh);
	}
	char[] last = zstd::compress_plain_reusing(mem, pattern, &reusable)!!;
	defer alloc::free(mem, last.ptr);
	assert(sha256_hex_is(last, "10460ffbb2a0425cb9f85d9fce33b320e5eb5cde6b4d31975cec589c82eb2bd6"));
}

fn void library_is_zstd_1_5_7() @test
{
	assert(zstd::library_version() == 10507);
}

fn void bad_frames_are_invalid_data() @test
{
	char[*] garbage = x"00112233445566778899";
	assert(@catch(zstd::decompress_plain(mem, &garbage)) == bytes::INVALID_DATA);
	char[] frame = zstd::compress_plain(mem, "the quick brown fox jumps over the lazy dog, the quick brown fox")!!;
	defer alloc::free(mem, frame.ptr);
	// truncated: no input left and nothing more comes out
	assert(@catch(zstd::decompress_plain(mem, frame[:frame.len - 4])) == bytes::INVALID_DATA);
	assert(@catch(zstd::decompress_plain(mem, frame[:10])) == bytes::INVALID_DATA);
}

fn void empty_input_round_trips() @test
{
	char[] frame = zstd::compress_plain(mem, "")!!;
	defer alloc::free(mem, frame.ptr);
	char[] back = zstd::decompress_plain(mem, frame)!!;
	defer alloc::free(mem, back.ptr);
	assert(back.len == 0);
}

fn void xxhash3_matches_zig() @test
{
	sz[*] lengths = { 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 96, 97, 127, 128, 129, 200, 239, 240,
		241, 255, 256, 1000, 1024, 1025, 1088, 2048, 5000, 100000 };
	ulong[*] zig_hashes = {
		0x2d06800538d394c2, 0x13e608bc156defed, 0x1c9074b93943b86c, 0xa9088dda485b481c, 0x6d9253b16c8b1ed3,
		0x998620e10e3a4b37, 0x8e8291ad89127e2e, 0x60539db630471163, 0xfeff668361d723a8, 0x9ec169f4a98231c1,
		0xb8c859b0f030b585, 0x714a04408e79b80f, 0xed41ac283d0674b3, 0x19ff4ee1d6ba1a55, 0x3e44983ad21679c8,
		0x1353bea3d0ebf7e1, 0x287eb1fa9e4be2c1, 0x829218de4d798646, 0xf084e7cfbc624743, 0x1daa83271a8e7b7c,
		0x998fa0631fd78d0b, 0x67425a03650261bf, 0xc664bf3311c6abc4, 0x746cd0025327bf5b, 0x1d861931c1f3cafa,
		0x64556dc6b462a6cf, 0x8beadd3a8874fe17, 0xb67b6637a76e6c39, 0x3c38817f6d79c0da, 0x6c4f14bd97bd9e82,
		0x9b81661c641c72b1, 0x806c2072ed713576, 0x2f8781e01841f0da, 0xabe604813ba62ed1, 0x799aaddd7339581d,
		0x0c056f6fcc340974,
	};
	char[] pattern = make_pattern(mem, 100000);
	defer alloc::free(mem, pattern.ptr);
	foreach (index, length : lengths) assert(zstd::xxhash3_64(pattern[:length]) == zig_hashes[index], "length %d", length);
}

// ---------------------------------------------------------------------------------------------------- game files

fn void the_game_dictionaries_load_as_in_zig() @test
{
	char[] zsdic_pack = read_romfs_file("Pack/ZsDic.pack.zs");
	if (!zsdic_pack.ptr) return;
	defer alloc::free(mem, zsdic_pack.ptr);
	zstd::Context context;
	context.init(mem, zsdic_pack)!!;
	defer context.free();
	assert(context.dictionary_count() == 4);
	assert(context.dictionaries_digest() == 0xca78224102677b80);
}

fn void a_game_archive_decompresses_rebuilds_and_recompresses_as_in_zig() @test
{
	char[] zsdic_pack = read_romfs_file("Pack/ZsDic.pack.zs");
	if (!zsdic_pack.ptr) return;
	defer alloc::free(mem, zsdic_pack.ptr);
	char[] game_file = read_romfs_file("Pack/DungeonRoomEnvParam.pack.zs");
	if (!game_file.ptr) return;
	defer alloc::free(mem, game_file.ptr);
	zstd::Context context;
	context.init(mem, zsdic_pack)!!;
	defer context.free();

	zstd::Decompressed archive = context.decompress(mem, game_file)!!;
	defer alloc::free(mem, archive.data.ptr);
	assert(archive.dictionary == "pack.zsdic");
	assert(archive.data.len == 1460);
	assert(sha256_hex_is(archive.data, "677aa69086702c98537512345b3b528187ca3d4a1cbb99b0da8a0fa57d8f5f79"));

	// the follow-up left by formats/sarc: a real archive rebuilt with nothing changed is the same archive
	char[] rebuilt = sarc::rebuild(mem, archive.data, {}, {})!!;
	defer alloc::free(mem, rebuilt.ptr);
	assert(rebuilt == archive.data);

	char[] recompressed = context.compress(mem, rebuilt, archive.dictionary)!!;
	defer alloc::free(mem, recompressed.ptr);
	assert(recompressed.len == 397);
	assert(sha256_hex_is(recompressed, "0b64d0232d63934dbfafae0bf97bbc8772a2cd3c9f75f9f617ca174cde9a82fb"));
	zstd::Decompressed again = context.decompress(mem, recompressed)!!;
	defer alloc::free(mem, again.data.ptr);
	assert(again.data == archive.data && again.dictionary == "pack.zsdic");
}

fn void a_large_game_archive_recompresses_as_in_zig() @test
{
	char[] zsdic_pack = read_romfs_file("Pack/ZsDic.pack.zs");
	if (!zsdic_pack.ptr) return;
	defer alloc::free(mem, zsdic_pack.ptr);
	char[] game_file = read_romfs_file("Mals/USen.Product.110.sarc.zs");
	if (!game_file.ptr) return;
	defer alloc::free(mem, game_file.ptr);
	zstd::Context context;
	context.init(mem, zsdic_pack)!!;
	defer context.free();

	zstd::Decompressed archive = context.decompress(mem, game_file)!!;
	defer alloc::free(mem, archive.data.ptr);
	assert(archive.dictionary == "zs.zsdic");
	assert(archive.data.len == 2373416);
	assert(sha256_hex_is(archive.data, "3a0ebe63ebb4f1538746216f1b53a0dc1366fbe70b1628c735fb9a04a1c48d0d"));
	char[] rebuilt = sarc::rebuild(mem, archive.data, {}, {})!!;
	defer alloc::free(mem, rebuilt.ptr);
	assert(rebuilt == archive.data);

	context.prepare(archive.dictionary)!!;
	zstd::ReusableCompression reusable;
	defer reusable.free();
	char[] recompressed = context.compress_reusing(mem, archive.data, archive.dictionary, &reusable)!!;
	defer alloc::free(mem, recompressed.ptr);
	assert(recompressed.len == 606461);
	assert(sha256_hex_is(recompressed, "2b19bf71d3947abbe136a6b3848cfa35ff61db227f7308498164eef624ba5540"));
}

fn void dictionary_compression_matches_zig_for_small_and_large_files() @test
{
	char[] zsdic_pack = read_romfs_file("Pack/ZsDic.pack.zs");
	if (!zsdic_pack.ptr) return;
	defer alloc::free(mem, zsdic_pack.ptr);
	zstd::Context context;
	context.init(mem, zsdic_pack)!!;
	defer context.free();

	char[] pattern = make_pattern(mem, 100000);
	defer alloc::free(mem, pattern.ptr);
	char[] pattern_frame = context.compress(mem, pattern, "zs.zsdic")!!;
	defer alloc::free(mem, pattern_frame.ptr);
	assert(pattern_frame.len == 280);
	assert(sha256_hex_is(pattern_frame, "ed7e20bd159a33ab0f3849f96457b33a40c701bf824b31470499a320c8422ff2"));

	char[] large = make_zig_test_large_file(mem);
	defer alloc::free(mem, large.ptr);
	char[] large_frame = context.compress(mem, large, "pack.zsdic")!!;
	defer alloc::free(mem, large_frame.ptr);
	assert(large_frame.len == 7919466);
	assert(sha256_hex_is(large_frame, "3ef8d00e054abbd96c34de459d47a63294691225e670a7b345a7e529673e5f04"));
	zstd::Decompressed back = context.decompress(mem, large_frame)!!;
	defer alloc::free(mem, back.data.ptr);
	assert(back.data == large && back.dictionary == "pack.zsdic");

	// no dictionary is plain zstd
	char[] plain_frame = context.compress(mem, pattern, zstd::NO_DICTIONARY)!!;
	defer alloc::free(mem, plain_frame.ptr);
	assert(sha256_hex_is(plain_frame, "10460ffbb2a0425cb9f85d9fce33b320e5eb5cde6b4d31975cec589c82eb2bd6"));
	zstd::Decompressed plain_back = context.decompress(mem, plain_frame)!!;
	defer alloc::free(mem, plain_back.data.ptr);
	assert(plain_back.dictionary.ptr == null && plain_back.data == pattern);
}

fn void unknown_dictionaries_are_refused() @test
{
	char[] zsdic_pack = read_romfs_file("Pack/ZsDic.pack.zs");
	if (!zsdic_pack.ptr) return;
	defer alloc::free(mem, zsdic_pack.ptr);
	zstd::Context context;
	context.init(mem, zsdic_pack)!!;
	defer context.free();
	assert(@catch(context.compress(mem, "data", "missing.zsdic")) == zstd::UNKNOWN_DICTIONARY);
	assert(@catch(context.prepare("missing.zsdic")) == zstd::UNKNOWN_DICTIONARY);
	// an empty name is a name, not "no dictionary" (as Zig's "" is not null)
	assert(@catch(context.compress(mem, "data", "")) == zstd::UNKNOWN_DICTIONARY);
	context.prepare(zstd::NO_DICTIONARY)!!;
}

fn void a_bad_dictionary_pack_is_invalid_data() @test
{
	char[] not_an_archive = zstd::compress_plain(mem, "this is not a SARC archive at all")!!;
	defer alloc::free(mem, not_an_archive.ptr);
	zstd::Context context;
	assert(@catch(context.init(mem, not_an_archive)) == bytes::INVALID_DATA);
}
