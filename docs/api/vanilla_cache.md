# goggles::core::mod_manager::vanilla_cache (row 19, src/core/mod_manager/vanilla_cache.zig): notes for install_tree, manager

`import goggles::core::mod_manager::vanilla_cache;` The game the Mod Manager diffs against (the .nup or extracted
romfs from General Settings), read through `gamefiles`, with the game's zstd dictionaries loaded. Each game file's
**vanilla key** (what `diff_index` caches diffs under) is Zig's bit for bit, so a `mods/cache/diff_index.bin` written
by either program is reused by the other. Tests: `test/core/mod_manager/vanilla_cache_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `VanillaError{GameNotOpened, ReadFailed, InvalidData, UnknownDictionary, OutOfMemory}` | `vanilla_cache::GAME_NOT_OPENED`, `vanilla_cache::READ_FAILED`, `bytes::INVALID_DATA`, `zstd::UNKNOWN_DICTIONARY`, `mem::OUT_OF_MEMORY` (only when gamefiles/zstd report it) |
| `zs_extension` | `vanilla_cache::ZS_EXTENSION` (".zs") |
| `isCompressedPath(p)` | `vanilla_cache::is_compressed_path(p)` |
| `DecodedFile{data, dictionary: ?[]const u8}` | `DecodedFile{char[] data; String dictionary}`: no dictionary = `zstd::NO_DICTIONARY` (test `dictionary.ptr == null`) |
| `VanillaBase.open(gpa, fs, path, &progress) !*VanillaBase` | `vanilla_cache::open(allocator, path, &progress) -> VanillaBase*?` (a function; no `fs`; `allocator` must be thread-safe, e.g. `mem`) |
| `base.deinit()` | `base.free()` (closes the game, frees the dictionaries, the keys and the base) |
| `base.hasFolder(rel)` | `base.has_folder(rel)` |
| `base.vanillaKey(rel) !VanillaKey` | `base.vanilla_key(rel) -> diff_index::VanillaKey?` |
| `base.readDecoded(a, rel) !?DecodedFile` | `base.read_decoded(allocator, rel) -> DecodedFile?`: Zig's **null is the fault `gamefiles::FILE_NOT_FOUND`** |
| `base.decode(a, rel, stored) !DecodedFile` | `base.decode(allocator, rel, stored) -> DecodedFile?` (takes `stored` over: returns it as is for a non-.zs path, frees it for a .zs) |
| `base.game`, `base.zstd_context` | same fields (`GameFiles*`, `zstd::Context`); `read_lock` is a `Mutex`; `vanilla_keys` a `HashMap{String, VanillaKey}` |

Free `DecodedFile.data` with `alloc::free(allocator, data.ptr)`. `DecodedFile.dictionary` belongs to the base's zstd
Context (valid until `base.free()`); pass it back to `base.zstd_context.compress(...)` to re-compress a merged file
with the game's own dictionary (call `zstd_context.prepare(name)` first when compressing from several threads).

## Behavior worth knowing (same as Zig)

- Key = BLAKE3 of `[digest kind byte (1 SHA-256, 2 BLAKE3)][u64 size LE][32-byte digest]` from
  `gamefiles.content_identity`: a .nup's stored SHA-256, or BLAKE3 of an extracted file (which reads the whole file).
  The same file gives different keys from a .nup and from an extracted romfs.
- Keys are memoized by the path **as given** (not cleaned), for the base's lifetime: a file changed on disk keeps its
  old key until the base is opened again. A missing file gives `diff_index::NO_VANILLA_FILE`, not memoized.
- A folder path: extracted romfs -> `READ_FAILED` (key and read); .nup -> `NO_VANILLA_FILE` / `FILE_NOT_FOUND`.
- Open failures all become `GAME_NOT_OPENED` (OutOfMemory excepted) with gamefiles' message, or "The game's
  Pack/ZsDic.pack.zs couldn't be read (<ZigErrorName>)." / "The game's zstd dictionaries couldn't be read.".
- Reading the game is serialized by `read_lock`; decompressing runs outside it.

## Differences from Zig

- None in keys, decoded bytes, dictionary names, faults or messages.
- Worker threads calling the base need scratch memory (`@pool_init(mem, 64 * 1024) { ... };`): gamefiles uses `tmem`.
- The C3 `Mutex` is a system mutex made in `open`; if the system can't make one, `open` returns that fault (Zig's
  `std.Io.Mutex` needed no setup).
- C3's `HashMap` copies its String keys itself, so callers pass any path (Zig duplicated it before `put`).

## Parity checked

- A throwaway program built from the frozen `vanilla_cache.zig` and a C3 one printed, for 977 paths (every 250th file
  of the 174,098 in the extracted romfs, every 400th .zs, every 40th folder, and odd paths: missing, folders,
  backslashes, `./`, `..`, other letter case): `has_folder`, the key (twice, memoized), and `read_decoded`'s size,
  SHA-256 and dictionary. Byte-identical output for the extracted romfs and for the real .nup, and for small folders
  with a bad .zs and a frame naming an unknown dictionary; open failures gave the same faults and messages.
- The tests pin those Zig values (real game parts skipped when `D:\Emulation\...` is missing) and check six threads
  reading one base at once.
