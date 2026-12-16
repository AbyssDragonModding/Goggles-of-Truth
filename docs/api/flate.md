# goggles::formats::flate (support for rows 37–39): Zig 0.17.1 std.compress.flate -> src/formats/flate.c3

Not a randomizer module: a port of the Zig standard library's deflate compressor, because the settings string (and
so every seed's random stream and spoiler log) is the zlib stream Zig's `std.compress.flate.Compress` writes at level
`.best`. C3's `std::compression::deflate` writes different (valid) bytes. `ui/wallpaper.zig` also compresses with it
(level `.default`) and `formats/png.zig` decompresses with it.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `flate.history_len` / `flate.max_window_len` | `HISTORY_LEN` / `MAX_WINDOW_LEN` |
| `flate.Container` (`.raw, .gzip, .zlib`) | `Container` (`RAW, ZLIB`; gzip not ported) |
| `Compress.Options` and `.level_1` … `.level_9`, `.fastest`, `.default`, `.best` | `Options`, `LEVEL_1` … `LEVEL_9`, `FASTEST`, `DEFAULT`, `BEST` |
| `Compress.init(&writer, window, container, opts)` | `Compressor* c = alloc::new(a, Compressor); c.init(a, container, opts)` (the window is inside the struct; the output is `c.output`, a `List{char}`; `c.free()` frees it) |
| `c.writer.writeAll(data)` | `c.write_all(data)` |
| `c.finish()` | `c.finish()` |
| the whole Allocating-writer dance | `compress(Allocator, char[] data, Container, Options) -> char[]` |
| settings.zig `zlibCompress` (zlib, `.best`) | `zlib_compress_best(Allocator, char[] data) -> char[]` |
| `Decompress.init(&reader, container, window)` + `streamRemaining` | `decompress(Allocator, char[] data, Container) -> char[]?` (`INVALID_STREAM~` for every Zig error) |

## Differences from Zig

- **None in compressed bytes.** The compressor is a line-by-line port of `Compress.zig` (hash chains, lazy matching,
  the token buffer, the stored/fixed/dynamic block choice, zlib-style Huffman tree building with its length limit). A
  Zig harness and a C3 harness ran the same 400 generated inputs (0–300 KB, every level, written in random-size chunks
  so the window fills and slides): every output identical. `test/formats/flate_test.c3` repeats that against the Zig
  values (`flate_zig_values.c3`); `flate_internals_test.c3` ports Zig's `huffman.build`, `buildClen` and `clenHlen`
  tests. Harnesses: the shared notes folder, `settings-parity/`: `flate-parity-harness.zig` / `.c3`.
- `betterMatchLen` returns the exact common length (Zig may return any value up to `old` when the match is not
  longer; callers only compare it with `old`, so the result is the same).
- Not ported: `flush` (only `finish` is used; its `history_end_unhashed` resume path is therefore absent), the gzip
  container, and the `Raw` / `Huffman` compressors.
- The decompressor is a compact puff-style inflater, not a port, but it accepts what Zig's accepts: zlib header with
  CM = 8 and CINFO ≤ 7 (FCHECK/FDICT not checked), the 4-byte Adler-32 footer must be present but is not compared,
  bytes after the stream are ignored, a distance before the start is an error. Zig-only distinctions between error
  kinds collapse into `INVALID_STREAM`. Over-subscribed Huffman codes are rejected; incomplete ones are allowed.

## Gotchas

- `Compressor` is about 330 KB: allocate it (`alloc::new`), never on the stack.
- C3 cannot take `@private` on methods; the internal methods (`rebase`, `add_hash`, …) are visible but not part of the
  API.
