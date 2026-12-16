// goggles::core::hash: the hashes the game files use (and a few the randomizer uses itself).
// Translated from the Zig src/core/hash.zig (reference release 0.8.9). Zig name -> C3 name:
//   mm3 -> murmur3_flag_hash, sarcNameHash -> sarc_name_hash, crc32 -> crc32_checksum, sha256 -> sha256_digest,
//   blake3 -> blake3_digest, hexLower -> hex_lower, seedFromText -> seed_from_text.
//
// Parity: seed_from_text seeds every random stream of a seed, and the flag/SARC hashes name entries in the game files,
// so every result here must match Zig bit for bit. Zig's wrapping operators (*%, +%) map to plain C3 unsigned math,
// which wraps (it never traps, also in safe builds).
module goggles::core::hash;
import std::hash::crc32, std::bits;
import goggles::core::blake3_tree, goggles::platform::sha256_hardware;

const DIGEST_SIZE = 32;

<*
 MurmurHash3 x86 32-bit with seed 0: the key of every save-data flag in GameData/GameDataList and of AINB node names.
*>
fn uint murmur3_flag_hash(char[] name)
{
	const uint C1 = 0xCC9E2D51;
	const uint C2 = 0x1B873593;
	uint h = 0;
	usz block_count = name.len / 4;

	for (usz block = 0; block < block_count; block++)
	{
		char[] bytes = name[block * 4 : 4];
		uint k = read_u32_little_endian(bytes);
		k *= C1;
		k = k.rotl(15);
		k *= C2;
		h ^= k;
		h = h.rotl(13);
		h = h * 5 + 0xE6546B64;
	}

	char[] tail = name[block_count * 4..];
	if (tail.len > 0)
	{
		uint k = 0;
		foreach (shift, byte : tail) k |= (uint)byte << (uint)(8 * shift);
		k *= C1;
		k = k.rotl(15);
		k *= C2;
		h ^= k;
	}

	// Zig @truncate: only the low 32 bits of the length go in
	h ^= (uint)name.len;
	h ^= h >> 16;
	h *= 0x85EBCA6B;
	h ^= h >> 13;
	h *= 0xC2B2AE35;
	h ^= h >> 16;
	return h;
}

<*
 The name hash of a SARC archive entry. Bytes above 0x7F count as negative (signed char), as in the game's tools.
*>
fn uint sarc_name_hash(char[] name, uint multiplier)
{
	uint h = 0;
	foreach (byte : name)
	{
		int signed_byte = byte < 0x80 ? (int)byte : (int)byte - 0x100;
		// Zig @bitCast(i32 -> u32): same bits, so -1 becomes 0xFFFFFFFF
		h = h * multiplier + bitcast(signed_byte, uint);
	}
	return h;
}

<*
 CRC-32 (zlib's), used by the resource size table for paths without a name entry.
*>
fn uint crc32_checksum(char[] data) => crc32::hash(data);

<*
 SHA-256 of `data`: with the processor's SHA instructions when it has them (platform/sha256_hardware; the same digest,
 about ten times faster), else the standard library's code.
*>
fn char[DIGEST_SIZE] sha256_digest(char[] data) => sha256_hardware::sha256_digest(data);

<*
 BLAKE3 of `data`: for large files (the file cache's finished files). Several times faster than SHA-256 on a CPU
 without SHA instructions. Inputs of 4 MB and more are hashed on every core (core/blake3_tree; the same digest).
*>
fn char[DIGEST_SIZE] blake3_digest(char[] data) => blake3_tree::digest(data);

<*
 Lower-case hexadecimal of a digest.
*>
fn char[DIGEST_SIZE * 2] hex_lower(char[DIGEST_SIZE] digest)
{
	const String DIGITS = "0123456789abcdef";
	char[DIGEST_SIZE * 2] text;
	foreach (i, byte : digest)
	{
		text[i * 2] = DIGITS[byte >> 4];
		text[i * 2 + 1] = DIGITS[byte & 0xF];
	}
	return text;
}

<*
 A 64-bit seed for a PRNG stream, from the SHA-256 of a text (the first 8 bytes, little-endian).
 Every random choice of a seed comes from a stream seeded this way, so a seed is the same on every platform.
*>
fn ulong seed_from_text(char[] text)
{
	char[DIGEST_SIZE] digest = sha256_digest(text);
	ulong seed = 0;
	for (usz i = 0; i < 8; i++) seed |= (ulong)digest[i] << (ulong)(8 * i);
	return seed;
}

<*
 @require bytes.len == 4
*>
fn uint read_u32_little_endian(char[] bytes) @private
{
	return (uint)bytes[0] | (uint)bytes[1] << 8 | (uint)bytes[2] << 16 | (uint)bytes[3] << 24;
}
