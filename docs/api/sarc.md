# goggles::formats::sarc (row 15): notes for zstd / world / generator threads

`import goggles::formats::sarc;` Zig -> C3:

- `Entry{name, data, start, end}` -> `sarc::Entry{char[] name; char[] data; sz start; sz end}` (views into the archive).
- `NewFile{name, data}` -> `sarc::NewFile{char[] name; char[] data}`; literal lists: `sarc::NewFile[] add = { { "A/b.bin", bytes } };`.
- `list(alloc, data) -> ArrayList(Entry)` -> `list_files(Allocator, char[]) -> sarc::EntryList?` (`List{Entry}`; caller `.free()`s it).
- `find(alloc, data, name) -> ?Entry` -> `find_file(Allocator, char[] data, char[] name, Entry* found) -> bool?`
  (true + fills `found` when present, false when absent, fault on malformed data). Zig `orelse continue` becomes
  `if (!sarc::find_file(a, data, name, &entry)!) continue;`.
- `rebuild(alloc, data, replace, add) -> []u8` -> `rebuild(Allocator, char[], NewFile[] replace, NewFile[] add) -> char[]?`;
  result owned by the allocator (`alloc::free(allocator, archive)`). Empty lists: `{}`.
- Faults: `error.InvalidData` -> `bytes::INVALID_DATA` (reused from core/bytes, not a new excuse);
  `error.MissingEntry` -> `sarc::MISSING_ENTRY`. No OutOfMemory (C3 allocators panic).
- Constant `sarc::NODE_HAS_NAME = 0x01000000`.

Parity: Zig's std.mem.sort is stable; C3 uses `sort::mergesort` (stable; quicksort is not) with the caller's allocator.
Checked byte-identical against a throwaway Zig program built from the frozen sarc.zig on 8 real game archives
(decompressed with Python zstandard + ZsDic dictionaries, outside the repo) and synthetic edge cases; identity rebuilds
reproduce the original game archives exactly.

For formats/zstd (row 16): every SARC in the romfs is .zs-compressed (none uncompressed), so a committed round-trip test on
a real romfs archive was left for that thread: decompress e.g. `Pack/DungeonRoomEnvParam.pack.zs` (1460 bytes raw, uses
`pack.zsdic` from `Pack/ZsDic.pack.zs`, which is itself a plain-zstd SARC) and check `sarc::rebuild(a, raw, {}, {}) == raw`.

Test-file gotcha: a test module marked `@test` makes every fn a test, so helpers with parameters fail to compile; use a
plain module with `@test` on each test fn and `@local` helpers. `char[*] X = x"...";` works for byte fixtures.
