# goggles::formats::zstd (row 16): notes for nup / world / filecache / compressor / manager threads

`import goggles::formats::zstd;` Translated from `src/formats/zstd.zig`. The C library is the same zstd 1.5.7 the Zig
build used, copied to `vendor/zstd/` (BSD licence, `LICENSE`/`COPYING` kept) and compiled by c3c from
`project.json` (`c-sources`, `c-include-dirs`, `cflags`): the same 26 files and the same macros as `build.zig`
`buildZstd` (`ZSTD_DISABLE_ASM`, `ZSTD_MULTITHREAD`, `ZSTD_MULTITHREAD_SUPPORT_DEFAULT=0`, `XXH_NAMESPACE=ZSTD_`).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `ZstdError.InvalidData` | `bytes::INVALID_DATA` (reused, as sarc does) |
| `ZstdError.UnknownDictionary` | `zstd::UNKNOWN_DICTIONARY` |
| `ZstdError.CompressFailed` | `zstd::COMPRESS_FAILED` |
| `ZstdError.OutOfMemory` | `mem::OUT_OF_MEMORY` (only when zstd can't create a context/dictionary; C3 allocators panic) |
| `libraryVersion()` | `library_version() -> uint` (10507) |
| `level` | `zstd::LEVEL` (`CInt`, 16) |
| `large_file_size` | `zstd::LARGE_FILE_SIZE` (`usz`, 16 MiB) |
| `decompressPlain(a, src)` | `decompress_plain(Allocator, char[]) -> char[]?` |
| `compressPlain` / `compressPlainReusing` | `compress_plain(a, data)` / `compress_plain_reusing(a, data, ReusableCompression*)` |
| `compressLarge` (private) | `compress_large_file(a, data, dictionary*, worker_count)` (public, for the tests; pass `null`) |
| `ReusableCompression{}` / `.deinit()` | `zstd::ReusableCompression reusable;` (zeroed) / `reusable.free()` |
| `Context.init(a, pack)` / `deinit` | `zstd::Context context; context.init(a, pack)!;` / `context.free()` |
| `Context.dictionariesDigest()` | `context.dictionaries_digest() -> ulong` |
| `Context.decompress(a, src) -> Decompressed` | `context.decompress(a, src) -> zstd::Decompressed?` (`.data`, `.dictionary`) |
| `Context.prepare(?name)` | `context.prepare(String)` |
| `Context.compress` / `compressReusing` | `context.compress(a, data, String)` / `context.compress_reusing(a, data, String, ReusableCompression*)` |
| (none) | `context.dictionary_count()`, `zstd::xxhash3_64(char[])` |

Every returned byte slice belongs to the allocator passed in: free with `alloc::free(allocator, data.ptr)`.
`Decompressed.dictionary` points into the Context (valid until `context.free()`).

## Differences from Zig

- **No dictionary**: Zig's `?[]const u8` null is `zstd::NO_DICTIONARY`, the null `String` (test with `name.ptr == null`).
  An empty but non-null name such as `""` is a name, unknown, as in Zig. Store `Decompressed.dictionary` as is and pass
  it back to `compress`; never replace a missing one with `""`.
- **dictionaries_digest**: Zig used `std.hash.XxHash3` (streamed). zstd's bundled xxHash is built without XXH3
  (`XXH_NO_XXH3`), so XXH3-64 (seed 0, default secret) is written out in C3 (`xxhash3_64`) and hashes the same bytes
  joined in one buffer (XXH3 gives the same value either way). Checked against Zig for 36 lengths covering every
  branch (0..100000) and on the real dictionaries (`0xca78224102677b80`).
- `Context.init` leaves nothing to free when it fails (Zig's errdefer did the same).
- C compiler: on Windows c3c compiles the C with MSVC `cl` (Zig used clang). Output is the same: every pinned frame
  in `test/formats/zstd_test.c3` (no dictionary, each game dictionary, the 19 MB multithreaded path with and without a
  dictionary, and two real game archives) matches the Zig program byte for byte. `-std=c99` was dropped from `cflags`
  because `cl` rejects it with a warning; zstd needs no flag for it.

## Gotchas for later threads

- Thread safety (unchanged from Zig): call `context.prepare(name)` for every dictionary before compressing from several
  threads; give each thread its own `ReusableCompression`.
- Files of `LARGE_FILE_SIZE` and up are compressed on zstd's worker threads (`threads::target_thread_count()`, capped at
  64, at least 1); the bytes are the same for any worker count but differ from the one-thread mode, so never set 0.
- Re-compressed game files are not the game's own bytes (the game used other settings); parity is with Zig, not the game.
- Cross-compiling: the C3 side compiles for all six targets (`compile-only --target ...`), and the zstd C sources compile
  for all six with `zig cc -target` (same macros). c3c compiles `c-sources` with the host C compiler, so a cross build
  of the whole project needs a cross C compiler set with `--cc`/`"cc"` (e.g. `zig cc`), or building on each OS.
- `vendor/zstd` should be listed in the project's third-party notice when one is written (the Zig repo had
  `THIRD_PARTY.md`).
