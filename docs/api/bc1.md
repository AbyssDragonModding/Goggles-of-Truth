# goggles::formats::bc1 (row 70): src/formats/bc1.zig -> src/formats/bc1.c3

BC1 (DXT1) texture blocks: 4x4 texels in 8 bytes. Used to write recolored textures (the tunics) and, through
`decode_block_four_color`, by BC3's color block. No imports besides `std::math`.

Encoded blocks go into seeds, so encoding is byte-identical to Zig, float math included (see "Parity" below).

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `block_size` (8) | `bc1::BLOCK_SIZE` (`usz`) |
| `block_texels` (4) | `bc1::BLOCK_TEXELS` |
| `texels_per_block` (16) | `bc1::TEXELS_PER_BLOCK` |
| `Rgb8` (`[3]u8`) | `Rgb8` (`alias Rgb8 = char[3]`) |
| `encodeBlock(*const [16]Rgb8) [8]u8` | `bc1::encode_block(Rgb8[TEXELS_PER_BLOCK]* texels) -> char[BLOCK_SIZE]` |
| `encodeBlockWithTransparency(texels, u16)` | `bc1::encode_block_with_transparency(texels, ushort transparent_texels) -> char[BLOCK_SIZE]` |
| `transparentTexels(*const [8]u8) u16` | `bc1::transparent_texels(char[BLOCK_SIZE]* block) -> ushort` |
| `decodeBlockFourColor(block)` | `bc1::decode_block_four_color(char[BLOCK_SIZE]* block) -> Rgb8[TEXELS_PER_BLOCK]` |
| `decodeBlock(block)` | `bc1::decode_block(char[BLOCK_SIZE]* block) -> Rgb8[TEXELS_PER_BLOCK]` |

Texels are row by row; bit `n` of a transparency mask is texel `n`. Private helpers (`@local`): `endpointColors` is
`principal_axis_endpoint_colors`, plus `nearest_palette_index`, `four_color_palette`, `three_color_palette`,
`pack_rgb565`, `unpack_rgb565` and the little-endian `pack_block` / `read_u16_little` / `read_u32_little`.

Calling it: pass pointers to fixed arrays, e.g.

```c3
Rgb8[bc1::TEXELS_PER_BLOCK] texels = ...;
char[bc1::BLOCK_SIZE] block = bc1::encode_block(&texels);
```

`encode_block_with_transparency` with a mask of `0xFFFF` writes `00 00 00 00 ff ff ff ff`, as Zig.

## Parity

- All math is 32-bit float, in Zig's operation order; every float literal carries `f` (`31.0f / 255.0f`, `1e-6f`,
  `16.0f`), so nothing widens to double. Rounding is `math::round` (half away from zero, Zig's `@round`); clamping
  is `math::clamp`, minimum/maximum `math::min` / `math::max` (no NaN can reach them).
- No fused multiply-add: Zig's default float mode is strict, and c3c's `-O0`..`-O3` use strict float math. Don't
  build this with `-O4`/`-O5` or `--fp-math=relaxed/fast` without re-running `test/formats/bc1_test.c3`.
- Checked against a throwaway Zig program (frozen bc1.zig, Zig 0.17.1, Debug and ReleaseFast gave the same output)
  fed the same blocks: edge cases, 200,000 random blocks of six kinds with random masks (both encodings, both
  decodings, the transparent texels), and three synthetic images (256x256 gradient, 512x512 pattern with noise,
  1024x1024 cloth with see-through holes). The C3 output matched on every line and digest in both `-O0` (safe) and
  `-O3`. Those digests are pinned in `test/formats/bc1_test.c3`. Only x86-64 was run; aarch64 was not.

## Differences from Zig

None in behavior. The Zig tests are ported as the first three tests of `test/formats/bc1_test.c3`.
