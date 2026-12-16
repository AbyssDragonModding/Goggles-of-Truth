// Tests for goggles::core::hash (src/core/hash.c3). The expected values were printed by the Zig reference's
// src/core/hash.zig (release 0.8.9) itself, so these tests pin byte-for-byte parity with Zig.
module goggles::tests::core::hash @test;
import goggles::core::hash;

struct ZigHashCase
{
	String text;
	uint murmur3;
	uint sarc_multiplier_65;
	uint sarc_multiplier_1f;
	uint crc32;
	ulong seed;
	String sha256_hex;
	String blake3_hex;
}

const ZigHashCase[*] ZIG_HASH_CASES = {
	{ "", 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x141CFC9842C4B0E3,
	  "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
	  "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262" },
	{ "a", 0x3C2569B2, 0x00000061, 0x00000061, 0xE8B7BE43, 0xCABD1BCA128197CA,
	  "ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb",
	  "17762fddd969a453925d65717ac3eea21320b66b54342fde15128d6caf21215f" },
	{ "ab", 0x9BBFD75F, 0x000026A7, 0x00000C21, 0x9E83486D, 0x243F4C2EFC208EFB,
	  "fb8e20fc2e4c3f248c60c39bd652f3c1347298bb977b8b4d5903b85055620603",
	  "2dc99999a6aaef3f20349d2ed4057a2b54419545dabb809e6381de1bad8337e2" },
	{ "abc", 0xB3DD93FA, 0x000F4046, 0x00017862, 0x352441C2, 0xEACF018FBF1678BA,
	  "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
	  "6437b3ac38465133ffb63b75273a8db548c558465d79db03fd359c6cd5bd9d85" },
	{ "abcd", 0x43ED676A, 0x06045C02, 0x002D9442, 0xED82CD11, 0x8D33E6D46F26D488,
	  "88d4266fd4e6338d13b845fcf289579d209c897823b9217da3e161936f031589",
	  "8c9c9881805d1a847102d7a42e58b990d088dd88a84f7314d71c838107571f2b" },
	{ "abcde", 0xE89B9AF6, 0x5FB84D2F, 0x0584F463, 0x8587D865, 0xD14168D90EE5BB36,
	  "36bbe50ed96841d10443bcb670d6554f0a34b761be67ec9c4a8ad2c0c44ca42c",
	  "0648c03b5ad9bb6ddf8306eef6a33ebae8f89cb4741150c1ae9cd662fdcc1ee2" },
	{ "hello", 0x248BFA47, 0x8B53BA70, 0x05E918D2, 0x3610A686, 0x0EA3B05FBA4DF22C,
	  "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824",
	  "ea8f163db38682925e4491c5e58d4bb3506ef8c14eb78a86e908c5624a67200f" },
	{ "IsGet_Obj_HeartContainer", 0xFC7039E8, 0xA2FB4A00, 0xF10AE4D6, 0xAF5FD73D, 0x851F08388F389337,
	  "3793388f38081f85713238725f94e2777272be7e009de3cd4219e3d7d8a93a44",
	  "3beb4996fb6bf79bfe34655036cdc332514966965a628bd3c76b54b341cd9d68" },
	// bytes above 0x7F: the SARC hash reads them as negative
	{ "\xff\x80\x7f\x01", 0x187D82A1, 0xFFDC8CFF, 0xFFFDBA83, 0xC1D497C2, 0x8B8974340B806BB2,
	  "b26b800b3474898b5c6c106ddd719a4ac022f60a4f1977d52ad7df901d137c3c",
	  "8da309366f587fa2be512294e772507e6e3ed8baa6588ea7325670731a3bdb76" },
	{ "Ocarina\xe9of\xffTime!", 0x039D1786, 0x71926A92, 0xA889AEFE, 0x51C7878F, 0xCE86D7A94569AECB,
	  "cbae6945a9d786ce525c2741a350765af3c6b4ed3fd5f8d80d089edcdb9a4f97",
	  "bd49d4983e0ef7208e7e1d548826943e617820d8a842fa2a93b88e535ce3bdc3" },
	{ "The quick brown fox jumps over the lazy dog", 0x2E4FF723, 0x28DBC0ED, 0xDBACDD53, 0x414FA339, 0x9480D707B3FBA8D7,
	  "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592",
	  "2f1514181aadccd913abd94cfa592701a5686ab23f8df1dff1b74710febc6d4a" },
};

struct ZigLargeInputCase
{
	usz length;
	uint murmur3;
	uint crc32;
	String sha256_hex;
	String blake3_hex;
}

// Lengths around BLAKE3's 1024-byte chunks, so multi-chunk inputs are covered.
const ZigLargeInputCase[*] ZIG_LARGE_INPUT_CASES = {
	{ 1023, 0x22458F09, 0xE19E9A00, "088dffd828fc6ba469156f35fa7d1243acb23b944afb1dd8270e9264d7a6bc22",
	  "7cc12c8435bc5cdb011ba62b7367601fb7d30b23b32e177f7e41907b210a8673" },
	{ 1024, 0x56530DF1, 0x7C321B5D, "8d7e566766f6bd1bb4cac87cadfde681197f9243f4d2692a0fd12674092212a7",
	  "16f3b22ae43940fb8c8f328b033272ae752c203c3385d00bdda1696540f4c37e" },
	{ 1025, 0x33C8279E, 0x59C0657C, "15b5bbecf752ad00e85ff42843b5dce9df388bc38ab97cf06e528727f5937413",
	  "b8c5c46b114817810a6ed499350cb4d2423cd23dd08d32c137b226d8559b8ab0" },
	{ 2048, 0xFEC4C239, 0x1BD7A130, "7c7272c96bd53928d659650ce0d351531ccca5b7ce618d14f48ec5c8ffd4919f",
	  "634f590a498b3e29165cd8bd32f30a99a2b0d8949a3d7ce35779b6253d8ca0d5" },
	{ 3073, 0x08B53665, 0xC4AE625E, "4b1936240c090730452bf4369ee7e9f8a10bd72aa9077be666f2099a5c4128e8",
	  "64d488124f74083150eaa4cc093452c830ebe400126c22efcd5c9e642a291d3c" },
	{ 5000, 0x5553E54C, 0x8AD9F129, "1e92fd98f113aba0a78e0830ca06e2775912370feab112dfc57bf3258b810595",
	  "a3d69d42e4f8b44ec13499a8c2d7bec15bd61e33716dce27a725ae331dc18165" },
};

fn void murmur3_matches_the_games_flag_hashes()
{
	// the reference value is MurmurHash3_x86_32("hello", seed 0) (the Zig test)
	assert(hash::murmur3_flag_hash("hello") == 0x248BFA47);
	assert(hash::murmur3_flag_hash("") == 0);
}

fn void every_hash_matches_the_zig_reference_on_short_texts()
{
	foreach (zig_case : ZIG_HASH_CASES)
	{
		char[] text = zig_case.text;
		assert(hash::murmur3_flag_hash(text) == zig_case.murmur3, "murmur3 of %s", text);
		assert(hash::sarc_name_hash(text, 0x65) == zig_case.sarc_multiplier_65, "sarc 0x65 of %s", text);
		assert(hash::sarc_name_hash(text, 0x1F) == zig_case.sarc_multiplier_1f, "sarc 0x1F of %s", text);
		assert(hash::crc32_checksum(text) == zig_case.crc32, "crc32 of %s", text);
		assert(hash::seed_from_text(text) == zig_case.seed, "seed of %s", text);
		assert((String)&&hash::hex_lower(hash::sha256_digest(text)) == zig_case.sha256_hex, "sha256 of %s", text);
		assert((String)&&hash::hex_lower(hash::blake3_digest(text)) == zig_case.blake3_hex, "blake3 of %s", text);
	}
}

fn void every_hash_matches_the_zig_reference_on_large_inputs()
{
	// the same pattern as the Zig generator: byte i = (i * 31 + 7) truncated to 8 bits
	char[5000] pattern;
	foreach (i, &byte : pattern) *byte = (char)(i * 31 + 7);
	foreach (zig_case : ZIG_LARGE_INPUT_CASES)
	{
		char[] data = pattern[:zig_case.length];
		assert(hash::murmur3_flag_hash(data) == zig_case.murmur3, "murmur3 of %d bytes", zig_case.length);
		assert(hash::crc32_checksum(data) == zig_case.crc32, "crc32 of %d bytes", zig_case.length);
		assert((String)&&hash::hex_lower(hash::sha256_digest(data)) == zig_case.sha256_hex, "sha256 of %d bytes", zig_case.length);
		assert((String)&&hash::hex_lower(hash::blake3_digest(data)) == zig_case.blake3_hex, "blake3 of %d bytes", zig_case.length);
	}
}
