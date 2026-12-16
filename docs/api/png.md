# goggles::formats::png (row 62): src/formats/png.zig -> src/formats/png.c3

Writes the Checklist tab's item icons as PNG files (`encode_rgba`, used by `game/itemicons` and the UI script runner)
and reads them back for the in-game overlay (`decode_rgba`). Only 8-bit RGBA, not interlaced. Imports
`goggles::formats::flate` (the Zig-exact deflate port) and `std::hash::crc32`.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `signature` | `png::SIGNATURE` (`char[8]`) |
| `bytes_per_pixel`, `color_type_rgba` | `png::BYTES_PER_PIXEL` (`usz`), `png::COLOR_TYPE_RGBA` (`char`) |
| the 4096 size limit (inline) | `png::MAX_DECODED_SIDE` |
| `EncodeError` (`OutOfMemory` only) | none: `encode_rgba` cannot fail (allocation failure panics, as everywhere in the port) |
| `encodeRgba(allocator, rgba, width, height) ![]u8` | `png::encode_rgba(Allocator, char[] rgba, uint width, uint height) -> char[]` |
| `DecodeError.NotPng`, `.UnsupportedPng` | `png::NOT_PNG`, `png::UNSUPPORTED_PNG` (`excuse`) |
| `DecodedPicture { width, height, pixels }` | `DecodedPicture { uint width; uint height; char[] pixels; }` + `.free(Allocator)` |
| `decodeRgba(allocator, file) !DecodedPicture` | `png::decode_rgba(Allocator, char[] file) -> DecodedPicture?` |
| `paethPredictor` | `png::paeth_predictor(char, char, char) -> char` (public so the test can reach it) |

`encode_rgba` has a `@require` that `rgba.len == width * height * 4` (Zig: `std.debug.assert`). The zlib stream is
`flate::compress(allocator, rows, ZLIB, flate::DEFAULT)`, which is Zig's `Compress` at `.default`.

```c3
char[] file = png::encode_rgba(mem, rgba, width, height);
defer mem::free(file);
DecodedPicture picture = png::decode_rgba(mem, file)!;
defer picture.free(mem);
```

## Parity

A throwaway Zig program and a C3 one (shared notes folder: `png-parity-*`, `png-notes.md`) printed the same 272 lines:
60 generated pictures encoded (1x1 to 256x256; noise, gradient, solid, sparse, four-valued), and 190 files decoded and
re-encoded: every row filter (0 to 4) and mixes of them on sizes 1x1 to 100x37, several IDAT chunks, an extra chunk,
zlib levels 0 and 9, the reference repo's own 341x341 app icon, and every error path (bad filter, RGB, 16-bit,
interlaced, size 0 or over 4096, short IHDR, no IHDR, not a PNG, cut chunks, too little data, bad zlib header, garbage
deflate). `test/formats/png_test.c3` pins the 60 encodes (SHA-256, full bytes when small) and 49 of the decode files
(`png_zig_values.c3`, generated); the app icon is not copied into the repo.

## Differences from Zig

- **Broken zlib streams after the rows.** Zig's `Decompress` is read lazily (`readSliceAll` of exactly the rows'
  bytes): when the rows end in a *stored* block, it stops there, so a missing or cut Adler-32 footer, a missing final
  block, or garbage after that block still decodes. C3's `flate::decompress` reads the whole stream and gives
  `NOT_PNG` for these. With Huffman-coded blocks (what every real encoder, and `encode_rgba`, writes) Zig decodes
  greedily through the end of the stream and rejects the same files C3 does. Valid files decode identically; more
  output than the rows' bytes is ignored on both sides; the Adler-32 checksum is not compared on either side.
- Allocation failure panics instead of returning `OutOfMemory`.
