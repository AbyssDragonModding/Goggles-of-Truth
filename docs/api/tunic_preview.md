# goggles::generator::tunic_preview (row 97): src/generator/tunic_preview.zig -> src/generator/tunic_preview.c3

The Cosmetics page's tunic previews: each tunic texture a color changes, decoded once and halved to about 256 pixels
(on `threads::target_thread_count()` threads, one texture each), then blended on demand with the chosen colors and
blend mode exactly as a seed recolors it (`tunic_colors::recolor_picture`). Imports tunic_colors, cosmetics,
gamefiles, zstd, bc1 (`Rgb8`), threads, progress.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `tile_size`, `max_tiles` | `TILE_SIZE` (256), `MAX_TILES` (4) (`usz`) |
| `PreviewTile{file, label}`, `TunicPreview{row_id, title, tiles}` | same structs (`String`s, `PreviewTile[] tiles`) |
| `tunic_previews` | `TUNIC_PREVIEWS` (`TunicPreview[3]`, same order) |
| `tunicTextureOfFile(comptime file)` (compile error when missing) | `tunic_texture_of_file(String) -> TunicTexture*?` (fault `NOT_A_TUNIC_TEXTURE`) |
| `previewIndexOfOption(key) ?usize` | `preview_index_of_option(ColorOptionKey) -> usz?` (`NO_PREVIEW` for null) |
| `tileIndexOfOption(preview, key) ?usize` | `tile_index_of_option(usz, ColorOptionKey) -> usz?` (`NO_TILE` for null) |
| `tunicTextureOfTile` (private) | `tunic_texture_of_tile(usz, usz) -> TunicTexture*` |
| `RgbaTile{pixels, width, height}` | `RgbaTile { char[] pixels; usz width, height; }` |
| `LoadError{OutOfMemory, NoGame, Unreadable}` | `mem::OUT_OF_MEMORY`, `tunic_preview::NO_GAME`, `tunic_preview::UNREADABLE` |
| `PreviewPictures{arena, pictures: [3][4]?Picture}` | `PreviewPictures { DynamicArenaAllocator arena; bool[4][3] has_picture; Picture[4][3] pictures; }` (index `[preview][tile]` as in Zig) |
| `PreviewPictures.load(gpa, fs, path) LoadError!PreviewPictures` | `previews.load(gpa, path)` -> `void?` (in place, no `fs`); `previews.load_on_threads(gpa, path, n)` for the tests |
| (Zig test built the struct by hand) | `previews.init(gpa)`: empty, arena ready |
| `deinit()` | `free()` |
| `blendedTile(a, p, t, *const Cosmetics) !?RgbaTile` | `blended_tile(Allocator, usz, usz, Cosmetics*) -> RgbaTile?` (`NO_PICTURE` for null; free `pixels` with the allocator) |
| `DecodeJob`, `DecodeQueue`, `decodedSmall`, `copyPicture`, `freePicture`, `rgbaOfPicture` (private) | same, `@local` / snake_case |

```c3
PreviewPictures previews;
previews.load(mem, game_path)!;        // off the window's thread: about a second
defer previews.free();
RgbaTile tile = previews.blended_tile(mem, preview_index, tile_index, &chosen_cosmetics)!;
defer free(tile.pixels);
```

`PreviewPictures` must stay where `init`/`load` put it (its pictures live in its own arena): don't copy it. A failed
`load` leaves nothing to free.

## Parity

A throwaway program built from the frozen tunic_preview.zig (Zig 0.17.1, ReleaseFast) printed, and
`test/generator/tunic_preview_test.c3` pins and matches line for line: every color option's preview and tile index,
then on the extracted romfs every tile's loaded picture (size, texels, see-through texels, alpha) and all 11 tiles
blended in the three blend modes with four sets of colors (all chosen, two random halves, none): 143 lines, the same
on one thread and on several. A path that isn't a game (missing, or an empty folder) is NO_GAME in both. (~4 s at -O0.)
Harness: shared notes folder, `tunic_preview-parity-harness.zig`.

## Differences from Zig

None in output. Form only: the compile-time table checks are a test; `?Picture` is `has_picture`; `load` fills the
struct in place; each job's arena is a `DynamicArenaAllocator` over `mem` (Zig: `page_allocator` arenas), and a job
whose read runs out of memory frees its arena before the fault is returned (Zig left it); worker threads get
`@pool_init`.
