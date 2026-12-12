# goggles::generator::titlelogo (row 91): src/generator/titlelogo.zig -> src/generator/titlelogo.c3

The title screen's subtitle ("Goggles of Truth Randomizer" in purple under the English logo), drawn as one-colour
ASTC blocks into `Logo_USEU_00` of the Common and Title texture archives (`UI/Layout2Archive/*.bntx.zs`), with the
finished archives reused from the file cache. Imports patchset, filecache, world, gamefiles, progress, bytes, astc,
bntx, zstd. The line's picture, `src/generator/title_subtitle.pgm` (the Zig repo's file, unchanged), is built in with
`$embed` (a path relative to the source file).

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `subtitle` | `titlelogo::SUBTITLE` |
| `texture_folder`, `texture_archive_prefixes`, `texture_archive_suffix`, `logo_texture` (private) | `TEXTURE_FOLDER`, `TEXTURE_ARCHIVE_PREFIXES`, `TEXTURE_ARCHIVE_SUFFIX`, `LOGO_TEXTURE` |
| `subtitle_color`, `english_logo_placement`, `english_logo_width/height`, `min_coverage` (private) | `SUBTITLE_COLOR`, `ENGLISH_LOGO_PLACEMENT`, `ENGLISH_LOGO_WIDTH/HEIGHT`, `MIN_COVERAGE` (public: the tests use them) |
| `subtitle_picture_file` (`@embedFile`) | `SUBTITLE_PICTURE_FILE` (`char[]`, `$embed`) |
| `Placement{top_block, center_block}` | `Placement` (same fields, `uint`) |
| `Coverage{width, height, coverage}` | `Coverage` (same; `coverage` points into the file) |
| `readPgm(file) error{InvalidData}!Coverage` (private) | `read_pgm(char[]) -> Coverage?` (`bytes::INVALID_DATA`) |
| `subtitlePicture()` | `subtitle_picture()` |
| `DrawError.NoRoom` | `titlelogo::NO_ROOM` |
| `drawSubtitle(data, texture, picture, placement)` | `draw_subtitle(char[], Texture, Coverage, Placement) -> void?` |
| `blockAt(data, texture, bx, by)` (private) | `block_at(char[], Texture, uint, uint) -> char[astc::BLOCK_SIZE]*` |
| `patchTitleSubtitle(world, patches, ?*FileCache, progress) PatchError!void` | `patch_title_subtitle(World*, PatchSet*, FileCache* /* null: no cache */, Progress*) -> void?` (patchset's faults) |
| `finished_archive_version` | `FINISHED_ARCHIVE_VERSION` ("2") |
| `FinishedArchiveInputs` | `FinishedArchiveInputs` (same fields; `original` is `gamefiles::ContentIdentity`, `zstd_level` `CInt`) |
| `finishedArchiveKey(inputs) [32]u8` | `finished_archive_key(FinishedArchiveInputs) -> CacheKey` |
| `finishedArchiveKeyOf(world, a, archive) !?[32]u8` (private) | `finished_archive_key_of(World*, Allocator, String, CacheKey* key) -> bool?` (false = Zig's null; only fault `mem::OUT_OF_MEMORY`) |
| `subtitleArchive`, `drawInArchive` (private) | `subtitle_archive`, `draw_in_archive` (`@local`, `bool?`) |

```c3
titlelogo::patch_title_subtitle(game_world, &patches, &file_cache, progress)!;   // or null for no cache
```

## Parity

A throwaway program built from the frozen titlelogo.zig (Zig 0.17.1, ReleaseFast; private items made public in the
copy) printed, and `test/generator/titlelogo_test.c3` pins and matches line for line:
- 20 PGM files read (the real one; odd whitespace, '+'/'-' signs, '_', u32 overflow, short and long files, "0x1"),
  13 finished-archive keys (the Zig test's inputs, a negative zstd level, empty texts), and the line drawn into the
  test's synthetic 1664 x 1280 logo at 9 placements (4 refused with NO_ROOM, nothing drawn);
- on the extracted romfs: each Layout2Archive `.bntx.zs`'s content identity, cache key, logo texture fields and the
  whole archive after drawing; then `patch_title_subtitle` with no cache, an empty file cache (fresh temporary
  folder), the cache filled with stand-in finished archives, and that again with the Common archive already emitted
  by an earlier step: log lines, every emitted path with lengths, dictionary, flags, digest, finished file and
  store key, and the cache's counters. (~12 s at -O0; returns early without the romfs.)
Harness: shared notes folder, `titlelogo-parity-harness.zig`.

## Differences from Zig

None in output. Form only:
- Zig's `parseInt(u32, ..., 10)` for the PGM's width and height is re-created (`zig_parse_uint`: sign, '_' between
  digits, a minus only before zeros, overflow refused), as manifest_json does.
- `draw_subtitle` checks `left + width` and `top + height` in 64 bits; Zig's u32 sums would have stopped the program
  on overflow (no placement comes near it).
- `subtitle_archive` passes on any `load_finished` fault other than `filecache::NOT_CACHED` (Zig's null), as Zig's
  `try` passed on OutOfMemory.
- `patch_title_subtitle` lists the folder into `patches.allocator` (the step's scratch), as Zig did.
