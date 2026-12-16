# goggles::generator::hud_colors (row 73): src/generator/hud_colors.zig -> src/generator/hud_colors.c3

The Cosmetics tab's HUD colors: recolors the hearts and the magic meter pictures in the Common layout texture archive
(`UI/Layout2Archive/Common.*.bntx.zs`) with an image editor's Overlay blend, writing each ASTC 4x4 picture back in place
as BC3 sRGB. Imports patchset, cosmetics, progress, bytes, astc, bc1, bc3, bntx.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `HudPart{option, textures}` | `hud_colors::HudPart { ColorOptionKey option; String[] textures; }` |
| `hud_parts` | `hud_colors::HUD_PARTS` (`HudPart[2]`: hearts, then magic meter) |
| `overlayChannel(base, top) f32` | `hud_colors::overlay_channel(float, float) -> float` |
| `overlayTintedTexel([3]u8, Rgb) [3]u8` | `hud_colors::overlay_tinted_texel(char[3], Rgb) -> char[3]` |
| `tintPictureInPlace(data, texture, tint)` (private) | `hud_colors::tint_picture_in_place(char[], Texture, Rgb) -> void?` (public: the tests call it) |
| `tintHudPart(data, *const HudPart, Rgb, *Progress) BntxError!usize` | `hud_colors::tint_hud_part(char[], HudPart*, Rgb, Progress*) -> usz?` (`bytes::INVALID_DATA`) |
| `patchHudColors(patches, *const Cosmetics, *Progress) PatchError!void` | `hud_colors::patch_hud_colors(PatchSet*, Cosmetics*, Progress*) -> void?` (patchset's faults) |
| `isRewritableInPlace`, `unitOf`, `byteOf` | `@local`: `is_rewritable_in_place`, `unit_of`, `byte_of` |
| `commonArchivePath(...) ?[]const u8` | `@local common_archive_path(PatchSet*, Allocator) -> String?` (`NO_COMMON_ARCHIVE` = Zig's null) |

```c3
hud_colors::patch_hud_colors(&patches, &chosen_cosmetics, &progress)!;   // a patch step; does nothing without a HUD color
```

## Parity

All float math is f32 as in Zig (`0.5f`, `255.0f`, `math::round` half away from zero, `math::clamp`). A throwaway Zig
program on the frozen hud_colors.zig (Zig 0.17.1; Debug and ReleaseFast printed the same) gave the digests pinned in
`test/generator/hud_colors_test.c3`: the overlay over all 65,536 base/tint byte pairs, and 24 recolorings of the
game's real Common archive (4 fixed and 20 random color pairs; hearts only, magic only and both): pictures tinted,
the whole 244 MB file's FNV-1a 64 and the tinted pictures' own digest. C3 matched every one at `-O0` safe and `-O3`.
`patch_hud_colors` end to end (World + PatchSet) emits the same bytes as Zig's case 2, and nothing without a HUD
color. The romfs tests return early when the extracted romfs is missing. Harness: shared notes folder,
`hud_colors-parity-harness.zig`.

## Differences from Zig

None in output. Form only: `commonArchivePath`'s null is the `NO_COMMON_ARCHIVE` fault; `tint_picture_in_place` is
public for the tests; `patch_hud_colors` rethrows any fault from `tint_hud_part` other than `INVALID_DATA` (none can
happen: Zig's switch had only that case).
