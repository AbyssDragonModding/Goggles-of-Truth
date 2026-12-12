# goggles::formats::nup (row 17, src/formats/nup.zig): notes for gamefiles / engine / longshot threads

Files: `src/formats/nup.c3` (`goggles::formats::nup`, the reader) and `src/platform/positional_file.c3`
(`goggles::platform::positional_file`, the thread-safe positional file reads it needs). Tests: `test/formats/nup_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `magic`, `toc_magic` | `nup::MAGIC`, `nup::TOC_MAGIC` (`String`) |
| `header_size`, `package_record_size`, `dir_record_size`, `file_record_size`, `toc_header_size` | `HEADER_SIZE`, `PACKAGE_RECORD_SIZE`, `DIR_RECORD_SIZE`, `FILE_RECORD_SIZE`, `TOC_HEADER_SIZE` (`sz`) |
| `extent_align` | `EXTENT_ALIGN` (`ulong`) |
| `no_dir` | `nup::NO_DIR` (`uint`) |
| `package_flag_standalone_update` | `PACKAGE_FLAG_STANDALONE_UPDATE` (`char`) |
| `Codec{raw, zstd}` / `Kind{base, update, addon, addon_update, system}` | `Codec{RAW, ZSTD}` / `Kind{BASE, UPDATE, ADDON, ADDON_UPDATE, SYSTEM}` (`.ordinal` = the byte in the record) |
| `Superblock`, `PackageInfo`, `DirInfo`, `FileInfo`, `NodeRef` | same names, same fields (`usize` -> `sz`, names are `String`) |
| `parseSuperblock(buf)` | `nup::parse_superblock(char[]) -> Superblock?` |
| `Reader.open(a, io, path)` | `nup::Reader reader; reader.open(allocator, path)!;` (no `io`) |
| `reader.close()` | `reader.close()` |
| `reader.nodeName(ref)` / `reader.nodeRef(id)` | `reader.node_name(ref)` / `reader.node_ref(id) -> NodeRef?` |
| `reader.readFile(a, i)` / `readFileVerified(a, i)` | `reader.read_file(allocator, i)` / `reader.read_file_verified(allocator, i)` -> `char[]?` (free with `alloc::free(allocator, data.ptr)`) |
| `reader.packages/dirs/files/children/superblock/toc` | same fields (slices owned by the reader) |

Faults (Zig `NupError`, same names core/error_messages.c3 already maps): `nup::BAD_MAGIC`, `UNSUPPORTED_VERSION`,
`TRUNCATED`, `CORRUPT`, `TOC_CHECKSUM_MISMATCH`, `FILE_CHECKSUM_MISMATCH`, `UNKNOWN_CODEC`, `UNKNOWN_FLAGS`,
`OUT_OF_BOUNDS`, `READ_FAILED`; `InvalidData` -> `bytes::INVALID_DATA` (cannot happen after the size checks, kept as
Zig had it); `OutOfMemory` -> `mem::OUT_OF_MEMORY` (only when zstd can't make a context; C3 allocators stop the
program otherwise). Zig's `catch |err| switch (err)` in gamefiles -> `if (catch failure = reader.open(...)) { switch (failure) { case nup::BAD_MAGIC: ... } }`.

## Differences from Zig

- **Overflow**: Zig sums offsets and sizes as `u64` (`toc_offset + toc_size`, `extent_offset + extent_size`,
  `meta_offset + meta_size`, the TOC record total). Zig's Debug build traps on overflow; C3 would wrap. The C3 reader
  sums in 128 bits instead, so a hostile offset fails closed with the fault the comparison names. Same answer for
  every input where Zig doesn't trap.
- **Positional reads** go through `goggles::platform::positional_file` (ReadFile + OVERLAPPED offset on Windows,
  pread elsewhere), as Zig's `readPositionalAll` did: C3's `std::io::File` shares one cursor, which isn't safe
  across threads. `read_file` / `read_file_verified` can be called from several threads on one Reader, as in Zig.
  `PositionalFile.size()` uses GetFileSizeEx / lseek(SEEK_END) (Zig: `stat`).
- `read_file` with a negative index returns `OUT_OF_BOUNDS` (Zig's index was unsigned).
- `Reader.open` fills `*self`; on failure it leaves nothing to free or close (Zig's errdefers did the same).
- No key or crypto handling: the Zig reader has none (a .nup is plain data checked by SHA-256), so neither does this.

## Checked against the real package

`D:\Emulation\ROMS\Switch 2\The Legend of Zelda Ocarina of TIme.nup` (25 GB, 1 package: an update with the
standalone flag, 601 folders, 186,592 files, 187,192 child slots). A throwaway Zig program built from the frozen
nup.zig and a C3 program printed the superblock, every package, the whole tree (every folder and file record with its
path, size, codec, extent and stored SHA-256) and then read every file with `read_file_verified` and hashed it: both
outputs are byte-identical, and every file passed verification. The extracted romfs holds 174,098 of the package's
186,587 romfs files (other-language fonts and text are left out); every one of those has the same size and SHA-256
as in the package, and the folder has no file the package lacks. The repo test pins the superblock, counts, package,
and three files' hashes (exefs/main raw, main.npdm zstd, one romfs file) and returns early when the package is missing.
