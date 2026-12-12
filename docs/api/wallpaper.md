# goggles::ui::wallpaper (row 109): src/ui/wallpaper.zig -> src/ui/wallpaper.c3

The window's wallpaper: a procedural night-sky gradient with four soft glows, made at start-up as an RGB PNG (no image
files shipped). Used by the window (640x420) and the launcher's splash (480x230), through Raven as a texture.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `png(allocator, width, height) ![]u8` | `wallpaper::png(Allocator, uint width, uint height) -> char[]` (caller frees with the same allocator; allocation failure panics) |

Imports `goggles::formats::flate` (Zig's `Compress` at `.default`, bit-exact) and `std::hash::crc32`.

## Differences from Zig

- None in output: the files are byte-identical (checked for 640x420, 480x230, 1920x1080 and odd sizes from 1x1, in C3
  Debug and -O3, against Zig Debug and ReleaseFast).
- `std.math.pow(f64, b, 2)` is written `b * b`: Zig's integer-exponent path squares the frexp mantissa and scales back
  by a power of two, which rounds the same as `b * b` for `b` in [0, 1] (no subnormal squares reach it). The PNG
  hashes confirm it.

## Tests

`test/ui/wallpaper_test.c3`: length and SHA-256 of eight sizes against the Zig files, and the IHDR fields. Zig has no
tests for this file. Harness: `overlay-settings-parity-harness.zig` in the shared notes folder (it prints both
modules' values).
