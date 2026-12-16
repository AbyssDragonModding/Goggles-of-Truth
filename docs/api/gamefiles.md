# goggles::game::gamefiles (row 18, src/game/gamefiles.zig): notes for vanilla_cache, world, modsfolders, saves, gamecheck, generator

`import goggles::game::gamefiles;` The game's files, read from an extracted romfs folder or straight from a `.nup`
(the newest base/update package of the one game in it; every read checked against the stored SHA-256).
Tests: `test/game/gamefiles_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `GameFilesError{NotAGame, InvalidPackage, Damaged, FileNotFound, ReadFailed, OutOfMemory}` | `gamefiles::NOT_A_GAME`, `INVALID_PACKAGE`, `DAMAGED`, `FILE_NOT_FOUND`, `READ_FAILED`; OutOfMemory -> `mem::OUT_OF_MEMORY` (only when the nup reader or fs report it) |
| `nup_magic` | `gamefiles::NUP_MAGIC` ("NUP") |
| `relPath(a, p)` | `gamefiles::rel_path(allocator, p) -> String` (cannot fail) |
| `cleanPath(a, p)` | `gamefiles::clean_path(allocator, p) -> String` |
| `normalizePath(a, p)` | `gamefiles::normalize_path(allocator, p) -> String` |
| `isNup(fs, p)` | `gamefiles::is_nup(p)` (no `fs`) |
| `findRomfs(fs, a, chosen) !?[]u8` | `gamefiles::find_romfs(allocator, chosen) -> String?`: Zig's **null is the fault `NOT_A_GAME`** |
| `ContentIdentity{digest_kind, size, digest}`, `DigestKind{sha256 = 1, blake3 = 2}` | `ContentIdentity{DigestKind digest_kind; ulong size; char[32] digest}`, `constdef DigestKind : char {SHA256 = 1, BLAKE3 = 2}` (`(char)kind` is Zig's `@intFromEnum`, which vanilla_cache puts in its keys) |
| `GameFiles.open(a, fs, chosen, &progress) !*GameFiles` | `gamefiles::open(allocator, chosen, &progress) -> GameFiles*?` (a function, not a method) |
| `gf.deinit()` | **`gf.free()`** (closes the .nup and frees the GameFiles itself) |
| `gf.kind` (`.folder`/`.nup`) | `gf.kind` (`GameFilesKind{FOLDER, NUP}`) |
| `gf.path`, `gf.romfs`, `gf.title_id` | same (`String`, `String`, `char[16]`) |
| `gf.reader: ?nup.Reader`, `gf.package: ?nup.PackageInfo` | `gf.reader` + `gf.has_reader`, `gf.package` + `gf.has_package` |
| `gf.dirs.count()`, `gf.files.count()` | `gf.dirs.len()`, `gf.files.len()` (`HashMap{String, List{NupEntry}}`, `HashMap{String, uint}`) |
| `gf.contentIdentity(a, rel)` | `gf.content_identity(allocator, rel) -> ContentIdentity?` |
| `gf.read(a, rel)` | `gf.read(allocator, rel) -> char[]?` (free with `alloc::free(allocator, data.ptr)`) |
| `gf.exists(rel)`, `gf.isDir(rel)` | `gf.exists(rel)`, `gf.is_dir(rel)` |
| `gf.listDir(a, rel)` | `gf.list_dir(allocator, rel) -> String[]?` (sorted; free with `fs::free_names(allocator, names)` or use `tmem`) |
| `gf.find(a, folder, prefix)` | `gf.find(allocator, folder, prefix) -> String?` |
| `gf.exefsRead(a, name) !?[]u8` | `gf.exefs_read(allocator, name) -> char[]?`: Zig's **null is the fault `FILE_NOT_FOUND`** (gamecheck: `FILE_NOT_FOUND` = "no exefs/main", `DAMAGED`/`READ_FAILED` = "damaged or unreadable") |

Failure messages are Zig's word for word, in `progress.failure_message()`. The "is not a valid .nup: X" message names
the nup fault with Zig's error name (`BadMagic`, `Truncated`, `TocChecksumMismatch`, ...).

## Differences from Zig

- `list_dir` copies the names for a .nup too (Zig handed back names pointing into the package's TOC), so both kinds
  free the same way. Zig's `listDir`/`find` leaked their scratch into the caller's arena; C3 frees its own scratch.
- `list_dir` sorts with `mergesort` (stable, like Zig's `std.mem.sort`), not `fs::sort_names`: that is a quicksort
  that goes quadratic on names already in order, as a .nup's are (the 35,313-name `PreComputedCulling/RuntimeId`
  folder took about 1 s per listing; now 6 ms).
- `exists` / `is_dir` on a .nup: Zig built the canonical path in a 1 KiB stack buffer and answered false when it
  didn't fit; C3 works out the same answer (`zig_rel_path_fits_stack_buffer`, the growth steps of Zig's ArrayList),
  so even absurdly long paths answer as Zig did.
- A damaged tree that names one path twice: Zig's map `put` replaced the earlier entry (and leaked its list); C3's
  `set` replaces it too, with nothing leaked (the maps live in `tree_arena`).
- Methods Zig kept private (`open_nup`, `build_tree`, `absolute_path`, `read_index`, `exefs_file`, `nup_file_index`)
  are callable: C3 ignores `@private` on methods.
- Reading is safe from several threads at once (map lookups are read-only; the nup reader reads positionally).

## Checked against the real game

A throwaway Zig program built from the frozen gamefiles.zig and a C3 program printed the same things for the real
`.nup` (open, package, title ID, counts, exefs reads, edge-case queries, then every folder via `listDir`/`isDir`/
`exists`/`find` and every file's content identity, with 3,731 full verified reads) and for the extracted romfs (the
same walk, identity of every 20th file, 181 full reads): both outputs are byte-identical (187,797 and 175,307
lines). The 30 `cleanPath`/`normalizePath`/`relPath` cases in the tests are the Zig program's output too.

## Speed (release builds, the real 25 GB .nup, warm file cache)

| | Zig | C3 |
| :-- | --: | --: |
| `open` (reader open + tree build) | 56-72 ms | 160-200 ms |
| of which `nup.Reader.open` (SHA-256 of the 21 MB TOC) | 19 ms | 96 ms |
| walk of every folder and file, no reads | ~100 ms | ~400 ms |
| SHA-256 of 64 MB (`core/hash`) | 43 ms | ~300 ms |
| BLAKE3 of 64 MB (`core/hash`) | 9 ms | ~135 ms |

On the extracted romfs (174,098 files) it goes the other way: walking every folder and file with no reads took
Zig 541 s and C3 5.7 s (Zig's per-path `isDir`/`isFile` checks are slow on Windows; C3's fs uses one
GetFileInformationByHandle).

The .nup gap is the hashing in `core/hash` (C3's std SHA-256 has no SHA instructions, BLAKE3 no SIMD), not gamefiles: it
slows the TOC check at open, every verified read, and a folder romfs's content identity. zstd (MSVC-built C, -O2)
adds to the read time. Nothing in `project.json` was changed.
