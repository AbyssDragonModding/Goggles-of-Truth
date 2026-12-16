# goggles::formats::bntx (row 61): src/formats/bntx.zig -> src/formats/bntx.c3

BNTX texture archives (`UI/Layout2Archive/*.bntx.zs`, `UI/Tex/Icon/*.bntx.zs`, `Tex/*.bntx.zs`, once unpacked with
`zstd`): finding a texture's image, the place of each of its blocks (Switch 2 block-linear order), setting its format
in place, and rebuilding a single-texture file around a new image. Imports `core/bytes` only.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `BntxError` (`error{InvalidData}`) | `bytes::INVALID_DATA` (reused, no new excuse; no OutOfMemory: C3 allocators panic) |
| `format_astc_4x4_type` / `format_bc1_srgb` / `format_bc3_srgb` | `bntx::FORMAT_ASTC_4X4_TYPE` / `FORMAT_BC1_SRGB` / `FORMAT_BC3_SRGB` (`uint`) |
| `astcFootprint(format) ?[2]u32` | `bntx::astc_footprint(uint format, uint[2]* footprint) -> bool` (false = Zig's null; `footprint` untouched) |
| `levelSizeWithOneGobBlocks(width_bytes, element_rows)` | `bntx::level_size_with_one_gob_blocks(usz, usz) -> usz` |
| `Texture` | `bntx::Texture` (same fields; `usize` -> `usz`, `[]const u8` name -> `char[]` view into the file) |
| `Texture.blocksWide/blocksHigh/blockOffset` | `Texture.blocks_wide() / blocks_high() / block_offset(uint, uint)` |
| `blockLinearOffset(x, y, width_elements, block_height_gobs)` | `bntx::block_linear_offset(uint, uint, uint, uint) -> usz` |
| `blockLinearByteOffset(x_bytes, y, width_bytes, block_height_gobs)` | `bntx::block_linear_byte_offset(usz, usz, usz, usz) -> usz` |
| `textureCount(data)` | `bntx::texture_count(char[]) -> uint?` |
| `textureAt(data, index)` | `bntx::texture_at(char[], uint) -> Texture?` |
| `rebuildWithImage(allocator, original, new_format, level_images)` | `bntx::rebuild_with_image(Allocator, char[], uint, char[][]) -> char[]?` (owned by the allocator: `alloc::free(allocator, out.ptr)`) |
| `setFormatInPlace(data, texture, new_format)` | `bntx::set_format_in_place(char[], Texture, uint) -> void?` |
| `findTexture(data, name) ?Texture` | `bntx::find_texture(char[], String name, Texture* found) -> bool?` (true + `found` filled; false = Zig's null) |

Struct field defaults: Zig's `Texture` defaults `channel_sources` to `{2, 3, 4, 5}` and `info_offset` to 0. C3 has no
field defaults, so a hand-made `Texture` (the hud_colors / titlelogo tests do this) must set
`.channel_sources = bntx::DEFAULT_CHANNEL_SOURCES` itself; left out it is `{0, 0, 0, 0}`. `info_offset` is 0 either way.

```c3
char[] file = context.decompress(mem, compressed)!!.data;   // zstd::Context
Texture logo;
if (!bntx::find_texture(file, "Logo_USEU_00", &logo)!) return;
usz block_at = logo.block_offset(bx, by);                  // 16-byte ASTC 4x4 / BC3 block
bntx::set_format_in_place(file, logo, bntx::FORMAT_BC3_SRGB)!;
```

## Parity

Checked against throwaway Zig programs built from the frozen bntx.zig (Zig 0.17.1, Debug), with the C3 twin built at
both `-O0` safe and `-O3`: identical output, 206,748 lines, on 649 real game files unpacked from the romfs (all three
Layout2Archive `.bntx`, including the 878-texture Common archive and the 35-texture Title archive; all 129 item icons;
every 40th `Tex/*.bntx`): every texture's fields and block offsets, find, past-the-end, set-format-in-place, rebuilds
with BC1 images of every mip level (and with a wrong level count), the rebuilt file read back; plus 11 truncations and
24 single-byte header mutations of every file under 4 MB; 300,000 random block-linear offsets and level sizes; every
format word's ASTC footprint. Pinned in `test/formats/bntx_test.c3` (a synthetic file and three game files; the game
tests return early without the romfs). Harnesses: shared notes folder, `bntx-bc3-parity-*`.

## Differences from Zig

- Malformed files where Zig would stop on an integer overflow return `INVALID_DATA` instead: an address (texture
  table, BRTI, name, mip table) above `sz::max`, and an image starting before 0x10 in `rebuild_with_image` (Zig's
  `image_start - 0x10`). The parity harness skips those mutations on both sides; every other malformed input gives
  the same answer.
- `rebuild_with_image` frees its output on a fault through a split-out helper (Zig: `errdefer`); same result.
- No `OutOfMemory`: allocation failure panics, as everywhere in the C3 port.
