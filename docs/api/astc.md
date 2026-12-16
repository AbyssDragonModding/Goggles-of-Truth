# goggles::formats::astc (row 60): notes for bntx / itemicons / titlelogo / hud_colors / tunic_colors threads

`import goggles::formats::astc;` Translated from `src/formats/astc.zig`. No project imports (only `std::bits` for the
bit reverse). All integer math: no floats anywhere.

## Zig -> C3

| Zig (`astc.zig`) | C3 (`src/formats/astc.c3`) |
| :--- | :--- |
| `block_size` (16) | `astc::BLOCK_SIZE` (`usz`) |
| `block_texels` (4) | `astc::BLOCK_TEXELS` (`uint`) |
| `texels_per_block` (16) | `astc::TEXELS_PER_BLOCK` (`uint`) |
| `max_footprint_texels` (144) | `astc::MAX_FOOTPRINT_TEXELS` (`uint`) |
| `Rgba{ r, g, b, a: u8 }` | `astc::Rgba { char r, g, b, a; }`, plus `Rgba.equals(other)` (C3 has no `==` on structs) |
| `error_color` | `astc::ERROR_COLOR` (magenta 255, 0, 255, 255) |
| `isFullyTransparent(*const [16]u8) bool` | `is_fully_transparent(char[BLOCK_SIZE]* block) -> bool` |
| `solidBlock(Rgba) [16]u8` | `solid_block(Rgba) -> char[BLOCK_SIZE]` |
| `solidColor(*const [16]u8) ?Rgba` | `solid_color(char[BLOCK_SIZE]* block) -> Rgba?`, fault `astc::NOT_SOLID_BLOCK` for null |
| `decodeBlock(block, *[16]Rgba)` | `decode_block(char[BLOCK_SIZE]* block, Rgba[TEXELS_PER_BLOCK]* texels)` |
| `decodeBlockOfFootprint(block, w, h, []Rgba)` | `decode_block_of_footprint(char[BLOCK_SIZE]* block, uint w, uint h, Rgba[] texels)` |
| private helpers (`tritsOf`, `quintsOf`, `unquantizeColor`, `blockModeOf`, `selectPartition`, ...) | `@private`: `trits_of`, `quints_of`, `unquantize_color`, `unquantize_weight`, `ise_encoding_of`, `ise_bit_count`, `bits_at`, `decode_ise`, `replicate_bits`, `block_mode_of` (returns bool, writes a `BlockMode*`), `select_partition`, `endpoints_of` (returns bool, writes `int[4][2]*`), `decode_block_or_fail` |

Caller patterns:
- Zig `astc.decodeBlock(data[offset..][0..astc.block_size], &texels)` ->
  `astc::decode_block((char[astc::BLOCK_SIZE]*)&data[offset], &texels)` (check `offset + BLOCK_SIZE <= data.len` first, as
  the Zig callers do).
- Zig `var t: [astc.max_footprint_texels]astc.Rgba = undefined; astc.decodeBlockOfFootprint(b, w, h, &t)` ->
  `astc::Rgba[astc::MAX_FOOTPRINT_TEXELS] t; astc::decode_block_of_footprint(b, w, h, &t);` (the array converts to the slice).
- Zig `if (astc.solidColor(&b)) |c| ...` -> `if (try c = astc::solid_color(&b)) ...`; `orelse` -> `?? fallback`.
- `bytes.* = astc.solidBlock(color)` -> `*(char[astc::BLOCK_SIZE]*)&data[at] = astc::solid_block(color);`.

## Differences from Zig

None in output. Details:
- Zig's u32 arithmetic would trap in Debug on overflow; C3 wraps. No block reaches such a line: the Zig reference built
  ReleaseSafe ran over every input below without a single trap. The partition hash wraps on purpose in both (Zig
  `+%`, `-%`, `*%`).
- A footprint whose `width * height` is larger than `texels.len` stops the program in both (slice bounds); a footprint
  outside 4..12 that fits gives the error colour over its `width * height` texels, as in Zig.

## Parity checked

Against a throwaway program built from the frozen `astc.zig` (harness and corpus scripts in the session notes folder,
`astc-parity-*`), by FNV-1a 64 of everything the public API says about each block (texels, transparency, solid colour):
- every input of the helpers (trits, quints, unquantization of every value of every range, bit counts, all 2048 block
  modes, the partition hash for every seed / count / texel): pinned in `test/formats/astc_internals_test.c3`;
- 20 000 000 generated blocks (splitmix64: random bits, every block mode, void extents, LDR endpoint modes with 1..4
  partitions, every footprint plus two outside 4..12) and 3 000 000 from a second generator: identical; the first
  200 000 pinned in `test/formats/astc_test.c3`;
- every distinct block (30 959 017) of 1949 of the game's `.bntx` files (all of UI/Tex/Icon, UI/CustomTex, the layout
  archives' BNTX and every 15th of Tex/), footprints 4x4, 5x4, 5x5, 6x5, 6x6, 8x5, 8x6, 8x8, 10x8, 10x10, 12x10, 12x12:
  identical. One file per footprint is pinned in `astc_test.c3` (read through `zstd::decompress_plain`; skipped when
  the romfs is missing).

## Gotchas for later threads

- Block data in BNTX is block linear (formats/bntx): a texture's blocks are not in raster order. Any 16-byte step of
  the image decodes (that is what the parity tests do), but pictures need `bntx` offsets.
- Zig's `[2][4]i32` is C3's `int[4][2]` (the type reads inside out); indexing order is the same (`ends[0][channel]`).
