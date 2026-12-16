# Row 10: src/core/hash.zig -> src/core/hash.c3 (commit e3a637b)

Module `goggles::core::hash`. Zig name -> C3 name (for threads translating callers: sarc, nup, gamefiles, rng, ...):

- `mm3` -> `murmur3_flag_hash(char[]) -> uint`
- `sarcNameHash` -> `sarc_name_hash(char[], uint multiplier) -> uint`
- `crc32` -> `crc32_checksum(char[]) -> uint` (std::hash::crc32)
- `sha256` -> `sha256_digest(char[]) -> char[32]` (std::hash::sha256)
- `blake3` -> `blake3_digest(char[]) -> char[32]` (std::hash::blake3)
- `hexLower` -> `hex_lower(char[32]) -> char[64]`
- `seedFromText` -> `seed_from_text(char[]) -> ulong`
- constant `hash::DIGEST_SIZE = 32`

All outputs checked against values printed by the Zig reference (test/core/hash_test.c3), including
bytes > 0x7F and BLAKE3 multi-chunk inputs up to 5000 bytes.
