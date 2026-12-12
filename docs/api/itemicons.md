# goggles::game::itemicons (row 64): src/game/itemicons.zig -> src/game/itemicons.c3

The Checklist tab's item icons: taken from the game (UI/Tex/Icon/*.bntx.zs, one texture each, plus the songs,
stones, medallions and heart pieces of the Common layout archive), decoded (ASTC 4x4), scaled down, and written as a
colour and a grayscale PNG each into the cache folder, then a marker file. Decoding, scaling and PNG packing run on
about 75% of the cores; each icon is one job with its own result slot, so the files never depend on the thread count.
Imports `game/world`, `formats/astc`, `bntx`, `png`, `zstd`, `core/fs`, `threads`, `progress`, `bytes`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `cache_folder_parts`, `gray_suffix`, `done_marker_name`, `format_version`, `max_icon_side` | `CACHE_FOLDER_PARTS`, `GRAY_SUFFIX`, `DONE_MARKER_NAME`, `FORMAT_VERSION` ("2"), `MAX_ICON_SIDE` (`uint` 128) |
| `ExtractError{OutOfMemory, GameFiles, InvalidData, CacheNotWritable}` | `mem::OUT_OF_MEMORY` (only when the game files report it), `itemicons::GAME_FILES`, `bytes::INVALID_DATA`, `itemicons::CACHE_NOT_WRITABLE` |
| `Image{width, height, rgba}`, `.deinit(a)` | `Image { uint width; uint height; char[] rgba; }`, `.free(allocator)` |
| `cacheFolder(a, app_dir)` | `cache_folder(allocator, app_dir) -> String` (cannot fail) |
| `iconsReady(a, fs, folder)` | `icons_ready(folder) -> bool` (no allocator or fs: scratch memory) |
| `decodeTexture(a, data, texture)` | `decode_texture(allocator, char[] data, bntx::Texture) -> Image?` (`bytes::INVALID_DATA`) |
| `scaleDown(a, image, max_side)` | `scale_down(allocator, Image, uint max_side) -> Image` (cannot fail) |
| `grayscale(a, image)` | `grayscale(allocator, Image) -> Image` (cannot fail) |
| `extractItemIcons(gpa, fs, world, folder, max_side, &progress)` | `extract_item_icons(gpa, World*, folder, max_side, Progress*) -> usz?` |
| (none) | `extract_item_icons_on_threads(..., usz thread_count)`: the same with a set thread count (tests) |

`gpa` must be thread-safe (`mem`): the workers allocate their pictures and PNGs with it. The files, names and
unpacked archives (the Common archive is 244 MB unpacked) live in a `DynamicArenaAllocator` over `gpa` until the
function returns. Output paths are `"<folder>/<name>.png"` and `"<folder>/<name>_gray.png"` with `/`, as in Zig.

```c3
String folder = itemicons::cache_folder(tmem, app_dir);
if (!itemicons::icons_ready(folder))
{
	usz written = itemicons::extract_item_icons(mem, game_world, folder, itemicons::MAX_ICON_SIDE, &progress)!;
}
```

## Parity

A throwaway Zig program built from the frozen itemicons.zig (Zig 0.17.1, ReleaseFast; harness in the shared notes
folder, `itemicons-parity-harness.zig`, `itemicons-notes.md`) extracted the icons of the extracted romfs and the
.nup (identical: 156 icons, 313 files) at 128 and at 64 pixels. `test/game/itemicons_test.c3` pins the SHA-256 of
each folder's listing (every file's name and SHA-256) and checks that C3 writes the same folder on one thread and on
several, from the romfs and from the .nup, and the same progress line. The two Zig tests are ported, plus
hand-made-texture tests of the channel mapping and the invalid cases, and the marker.

## Differences from Zig

- None in the files written.
- Zig left the PNGs of the remaining jobs unfreed when `makePath` or a write failed; C3 frees every job's PNGs on
  every way out.
- Allocation failure panics (C3), so `make_pngs` never skips an icon for lack of memory; Zig skipped it.
- `listDir` of the layout folder: any fault gives no layout archives (Zig: `catch &.{}`, the same).
