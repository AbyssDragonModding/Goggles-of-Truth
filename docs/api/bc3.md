# goggles::formats::bc3 (row 71): src/formats/bc3.zig -> src/formats/bc3.c3

BC3 (DXT5) texture blocks: 4x4 texels in 16 bytes, an 8-byte alpha block then a BC1 color block (always read in its
four-color mode). Written for recolored textures that keep alpha (Kokiri Tunic cloth, HUD tints over ASTC 4x4 blocks
via `bntx::set_format_in_place`). Imports `formats/bc1` (see `bc1.md`).

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `block_size` (16) | `bc3::BLOCK_SIZE` (`usz`) |
| `texels_per_block` | `bc3::TEXELS_PER_BLOCK` (= `bc1::TEXELS_PER_BLOCK`) |
| `DecodedBlock{texels, alphas}` | `bc3::DecodedBlock { Rgb8[16] texels; char[16] alphas; }` |
| `encodeBlock(*const [16]Rgb8, *const [16]u8) [16]u8` | `bc3::encode_block(Rgb8[TEXELS_PER_BLOCK]*, char[TEXELS_PER_BLOCK]*) -> char[BLOCK_SIZE]` |
| `decodeBlock(*const [16]u8) DecodedBlock` | `bc3::decode_block(char[BLOCK_SIZE]*) -> DecodedBlock` |

Private (`@local`): `encode_alpha_block`, `decode_alpha_block`, `alpha_palette` (Zig's `encodeAlphaBlock`,
`decodeAlphaBlock`, `alphaPalette`). `Rgb8` is bc1's alias, visible through `import goggles::formats::bc1;`.

```c3
char[bc3::BLOCK_SIZE] block = bc3::encode_block(&texels, &alphas);
DecodedBlock decoded = bc3::decode_block(&block);
```

## Parity

The alpha block is all integer math (palette steps `((7 - step) * a0 + step * a1 + 3) / 7` in `uint`, nearest index by
absolute difference with the lower index winning ties, 48 index bits little-endian); the color block is bc1's, whose
float notes apply. Checked against a throwaway Zig program on the frozen bc3.zig (Zig 0.17.1, Debug), C3 at `-O0` safe
and `-O3`: identical output on 200 edge-case blocks (pairs of alpha levels 0..255 every-third and ramped), 200,000
random blocks (four color kinds x six alpha kinds, encoded then decoded) and 200,000 arbitrary 16-byte blocks decoded
(a quarter with equal alpha ends). Digests and a few blocks byte for byte are pinned in `test/formats/bc3_test.c3`.

## Differences from Zig

None. The Zig tests are the first two tests of `test/formats/bc3_test.c3`.
