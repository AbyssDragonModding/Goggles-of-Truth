# goggles::formats::msbt (row 35): notes for world / hints / npcrewards / progressive_pickups / textpatches threads

`import goggles::formats::msbt;` Zig -> C3:

- `MsbtError{InvalidData, OutOfMemory}` -> `bytes::INVALID_DATA` (reused from core/bytes). No OutOfMemory (C3 allocators
  stop the program). New excuse `msbt::MISSING_LABEL` only for `Raw.index_of` / `Raw.text` (Zig returns null there).
- `Section{magic, offset, size}` -> `msbt::Section{char[] magic; sz offset; sz size}`.
  `sections(alloc, d) -> []Section` -> `sections(Allocator, char[]) -> msbt::SectionList?` (`List{Section}`, `.free()` it).
- `Label{name, index}` -> `msbt::Label{char[] name; uint index}`. `NewText{label, text}` -> `msbt::NewText{char[] label; char[] text}`;
  literal lists: `msbt::NewText[1] edits = { { "Label", "text\0" } };`, empty list `{}`. Texts are raw: give the terminator.
- `Raw{labels, texts}` -> `msbt::Raw{LabelList labels; TextList texts}` (`List{Label}`, `List{char[]}`; views into the file).
  `raw(alloc, d)` -> `msbt::raw(Allocator, char[]) -> Raw?`; release with `r.free()` (frees only the lists).
  Zig `r.labels.items` / `r.texts.items[i]` -> `r.labels.array_view()` / `r.texts[i]`; `foreach (label : r.labels)`.
  - `r.indexOf(label) orelse ...` -> `uint? r.index_of(label)`: `if (try i = r.index_of(label))` / `if (catch ...)`.
  - `r.text(label) orelse ...` -> `char[]? r.text(label)` (MISSING_LABEL also when the index is past the last text, as Zig).
- `isUtf8(d)` -> `is_utf8(d)`.
- `setRaw(alloc, d, new)` -> `set_raw(Allocator, char[], NewText[]) -> char[]?`;
  `addTexts(alloc, d, new)` -> `add_texts(Allocator, char[], NewText[]) -> char[]?`. Results belong to the allocator
  (`alloc::free(allocator, result)`). Scratch memory also comes from that allocator and is freed before returning
  (no inner `@pool`, so passing `tmem` is safe).
- `parse(alloc, d) -> StringHashMap([]const u8)` -> `parse(Allocator, char[]) -> msbt::PlainTexts?`
  (`HashMap{String, String}`). The map copies its keys; each value is allocated with the allocator. Release with
  `msbt::free_plain_texts(allocator, &texts)`, or pass `tmem` inside a `@pool()` (Zig's callers pass an arena).
  Zig `m.get(k) orelse x` -> `m.get(k) ?? x`; iteration `m.@each(; String label, String text) { ... };`.

Differences from Zig (behavior is the same; checked below):
- `parse`'s keys are copies (Zig's point into the file), so the file's bytes need not outlive the map. Its values are
  copies too (Zig's are views of an arena list); a repeated label frees the earlier value (Zig leaks it into the arena).
- UTF-16 -> UTF-8 is a local encoder (`append_utf16_unit_as_utf8`), not std: one code unit at a time, a surrogate half
  (D800-DFFF) becomes EF BF BD, exactly as Zig's `utf8Encode` failure fallback. A surrogate pair thus gives two U+FFFD.
- Zig's `@intCast` of a label length to u8 (panic in safe builds) is an `assert` (len <= 255) in `write_lbl1_body`.
- A label whose index is past the last text: `set_raw`/`add_texts` replacing it stop the program in safe builds (List
  bounds check), as Zig's slice index does.

Parity: all 1080 MSBT files of USen and EUen (extracted from `Mals/*.Product.110.sarc.zs`, zstd with `zs.zsdic` from
`Pack/ZsDic.pack.zs`) and 11 synthetic files (UTF-16 with tags/surrogates/odd lengths, ATR1, duplicate labels,
zero buckets, non-canonical LBL1, truncated/empty/bad magic) went through a throwaway Zig program built from the frozen
msbt.zig and a C3 program making the same calls (sections, raw, text, parse, set_raw unchanged / with edits / with an
unknown label, add_texts unchanged / with edits): 141116 output lines, identical. Unchanged `set_raw` and `add_texts`
give back every real file byte for byte. All real files are UTF-8 with exactly LBL1 + TXT2, so the UTF-16 path is only
covered by synthetic files.

Tests (`test/formats/msbt_test.c3`): synthetic fixtures with Zig-made SHA-256 pins; the real-file tests read extracted
`.msbt` files from `GOGGLES_MSBT_DIR` (`<lang>/<folder>/<name>.msbt`) and skip when it is unset. Once formats/zstd
exists they can read `Mals/USen.Product.110.sarc.zs` from the romfs directly.

Gotcha: a test fixture `const char[*] X = x"..."` needs slicing with its length (`X[:272]`) to become a `char[]`.
