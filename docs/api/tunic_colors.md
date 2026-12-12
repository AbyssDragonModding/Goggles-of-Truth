# goggles::generator::tunic_colors (row 92): src/generator/tunic_colors.zig -> src/generator/tunic_colors.c3

The Cosmetics tab's tunic colors: recolors the Kokiri, Goron and Zora Tunics' albedo textures (`Tex/*_Alb.bntx.zs`),
each part found by its hue, with the page's blend mode (Multiply, Overlay or Hue, the W3C spec's formulas), and writes
them back as BC1 sRGB (BC3 when the texture has alpha) with every mip level rebuilt. The shared cloth tiles become
Link's own copies (`Tex/Angin_Tile_L_*`), with Link's three models renamed to point at them and a size table entry
each. Textures are recolored on `threads::target_thread_count()` threads, one texture each. Imports patchset,
hud_colors (`overlay_channel`), cosmetics, progress, threads, bytes, astc, bc1, bc3, bntx, restbl.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `TextureCopy` | `tunic_colors::TextureCopy { String game_texture_name, copy_texture_name, copy_file; }` |
| `link_models` | `tunic_colors::LINK_MODELS` (`String[3]`) |
| `FabricPart` (`whole_texture = false`) | `FabricPart` (same fields; `whole_texture` is false when left out) |
| `max_fabric_parts` | `MAX_FABRIC_PARTS` (`usz`, 2) |
| `TunicTexture{file, parts, copy: ?TextureCopy = null}` | `TunicTexture { String file; FabricPart[] parts; bool has_copy; TextureCopy copy; }` |
| `tunic_textures` | `TUNIC_TEXTURES` (`TunicTexture[14]`, same order) |
| `Hsv`, `hsvFromUnitRgb` | `tunic_colors::Hsv` (cosmetics has its own `Hsv`: qualify it where both are imported), `hsv_from_unit_rgb` |
| `hueDifference` (private) | `hue_difference` (public: the tests call it) |
| `fabricShare(Hsv, *const FabricPart)` | `fabric_share(Hsv, FabricPart*) -> float` |
| `Recoloring{blend_mode, swatch}`, `.blendedTexel` | `Recoloring`, `.blended_texel(float[3]) -> float[3]` |
| `luminosityOf` (private) | `luminosity_of` (public for the tests); the other spec helpers are `@local` |
| `Picture{width, height, texels, transparent: ?[]bool, alpha: ?[]u8}` | `Picture { usz width, height; Rgb8[] texels; bool has_transparency; bool[] transparent; bool has_alpha; char[] alpha; }` |
| `Picture.isTransparent`, `.halved(allocator)` | `is_transparent(usz)`, `halved(Allocator) -> Picture` (no fault: allocation panics) |
| `unitOf`, `byteOf` (private) | `unit_of`, `byte_of` (public for the tests) |
| `ChosenPartColors` (`[2]?Rgb`) | `alias ChosenPartColors = ChosenColor[MAX_FABRIC_PARTS]` (cosmetics' `ChosenColor{is_chosen, color}`) |
| `recolorPicture(picture, *const TunicTexture, chosen, mode)` | `recolor_picture(Picture, TunicTexture*, ChosenPartColors, TunicBlendMode)` |
| `decodeLevelZero(allocator, data)` | `decode_level_zero(Allocator, char[]) -> Picture?` (`bytes::INVALID_DATA`) |
| `recolorTunicTexture(allocator, original, tunic, chosen, mode)` | `recolor_tunic_texture(Allocator, char[], TunicTexture*, ChosenPartColors, TunicBlendMode) -> char[]?` (use an arena: the intermediate pictures are not freed) |
| `renameInPlace` (private) | `rename_in_place(char[], String, String) -> usz` |
| `patchTunicColors(patches, *Restbl, *const Cosmetics, *Progress) PatchError!void` | `patch_tunic_colors(PatchSet*, Restbl*, Cosmetics*, Progress*) -> void?` (patchset's faults) |
| (none) | `patch_tunic_colors_on_threads(..., usz thread_count)`: the same with a thread count, for the tests |

```c3
tunic_colors::patch_tunic_colors(&patches, &size_table, &chosen_cosmetics, progress)!;   // nothing without a tunic color
```

## Parity

All float math is f32 in Zig's order (`f` literals; `@mod` is `zig_float_mod`: fmod, then `+ b` and fmod again for a
negative dividend, as Zig lowers it; fmod is exact so C3's `%` gives the same bits). A throwaway Zig program on the
frozen tunic_colors.zig (Zig 0.17.1; Debug and ReleaseFast printed the same) printed, and
`test/generator/tunic_colors_test.c3` pins line for line:
- the raw f32 bits of hue, saturation, brightness and every part's share over a 86^3 color grid, the three blends over
  16^3 bases x 6^3 tops, `recolor_picture` on a 32^3 color grid for every texture, mode and color pair (with and without
  see-through texels), and random pictures (odd sizes, transparency, alpha) halved down to 1x1;
- all 14 game textures from the extracted romfs: decoded (ASTC, BC1 with cut-outs, BC3 with alpha), then rebuilt in
  every blend mode with five color pairs (210 files, length and FNV-1a 64);
- `patch_tunic_colors` end to end on a World, PatchSet and the real size table for six cosmetics choices (none, HUD
  only, every part in Hue and in Multiply, the Kokiri cloth alone in Overlay, two parts in Multiply): log lines, every
  emitted path with lengths, dictionary, compressed flag and digest (models renamed, copies added), and the size
  table's entries. The C3 run matches on one thread and on several.
C3 matched every line at `-O0` safe and `-O3`. The romfs tests return early without the romfs (about 75 s at `-O0`).
Harness: shared notes folder, `tunic_colors-parity-harness.zig`.

## Differences from Zig

None in output. Form only: the optionals are `has_*` flags; the comptime part-count check is a test; Zig's per-job
`ArenaAllocator` on `page_allocator` is a `DynamicArenaAllocator` over `mem` (thread-safe heap); worker threads get
`@pool_init`; a job whose recolor fails with any fault is a failed job (Zig: any error), with the same warning.
