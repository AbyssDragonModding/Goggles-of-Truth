# goggles::core::mod_manager::diff_index (row 14, src/core/mod_manager/diff_index.zig): notes for vanilla_cache, manager

`import goggles::core::mod_manager::diff_index;` The cache of what each installed mod file changes,
`mods/cache/diff_index.bin`. The file is the Zig program's **byte for byte, entry order included**: either program
reads, and rewrites identically, what the other wrote.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `VanillaKey` (`[32]u8`), `no_vanilla_file` | `diff_index::VanillaKey` (`char[32]`), `diff_index::NO_VANILLA_FILE` |
| `CachedDiff{mod_file_digest, vanilla_key, kind, ranges}` | same fields (`char[32]`, `VanillaKey`, `MutationKind`, `OffsetRange[]`) |
| `DiffIndex.init(a)` | `DiffIndex index; index.init(allocator);` |
| `deinit()` | `free()` |
| `lookup(mod, path, digest, key) ?CachedDiff` | `lookup(mod_id, relative_path, digest, vanilla_key) -> CachedDiff?`; Zig's null = fault `diff_index::NOT_CACHED` (`if (try cached = index.lookup(...))`) |
| `lookupAnyVanilla(mod, path, digest)` | `lookup_any_vanilla(...) -> CachedDiff?` (NOT_CACHED) |
| `store(mod, path, diff) !void` | `store(mod_id, relative_path, diff)` (no fault: allocators stop the program when out of memory) |
| `evictMod(mod) !void` | `evict_mod(mod_id)` |
| `entryCount()` | `entry_count() -> sz` |
| `serialize(a) ![]u8` | `serialize(allocator) -> char[]` (free with `alloc::free(allocator, bytes.ptr)`) |
| `DiffIndex.deserialize(a, data)` | `diff_index::deserialize(allocator, data) -> DiffIndex` (a free function) |
| `DiffIndex.load(a, fs, path)` | `diff_index::load(allocator, path) -> DiffIndex` (no `Fs`) |
| `saveIfChanged(a, fs, path) FsError!void` | `save_if_changed(allocator, path) -> void?` (fs faults) |
| `changed` field | `changed` |

A lookup's `ranges` belong to the index (valid until the next `store`/`evict_mod`/`free`), as in Zig.

## Entry order

Zig wrote the entries in its `StringHashMap`'s slot order. Until 0.9.0 the C3 port kept a copy of that table
(`ZigStringMap`, with Zig's Wyhash) so the file matched Zig's byte for byte. Since 0.9.0 the entries live in C3's
`HashMap{String, CachedDiff}` (which keeps its own copies of the keys) and `serialize` writes them sorted by key, byte
by byte: the same index always gives the same file. The format is unchanged, so an index written in Zig's order still
reads the same.

## Parity checked

- The Zig test, ported (`test/core/mod_manager/diff_index_test.c3`).
- The bytes Zig wrote for that test's index are pinned; C3 writes them, reads them, and keeps the one entry before
  a cut-off as Zig did.
- A 600-step run of stores, lookups and evictions (xorshift-driven, the same steps in a throwaway Zig harness over
  the reference): written bytes (BLAKE3) after every 100 steps, lookup results, a key over lookup's 1024-byte buffer
  (stored, written, never found, as in Zig), a re-read index (whose order differs from the original: entries go in
  in file order), 11 cut-off lengths, a bad kind byte, a huge range count, another version, evicting everything and
  re-filling the tombstones, and a save/load through the file system: all identical to Zig. Since 0.9.0 (entries
  sorted) the counts, lengths and lookups still match Zig's run; the written bytes' BLAKE3s, and which entries a
  cut-off file keeps, are pinned from the sorted order.
- A C3 build loaded the `diff_index.bin` the Zig harness saved (31 entries, lookups found).
- Wyhash: Zig's test vectors plus 17 lengths across every code path (`test/core/wyhash_test.c3`).

## Differences from Zig

- The entries' order in the file: sorted by key since 0.9.0, not Zig's hash map order. Nothing else in the file or
  in what lookups return. A damaged file still gives the entries read before the damage, with
  `changed` true when there were some (Zig's early returns skipped `changed = false`).
- Zig's `@intCast` of a mod id/path over 65535 bytes (or over 2^32 ranges) trapped; C3's cast truncates. Never happens:
  ids and romfs paths are short.
