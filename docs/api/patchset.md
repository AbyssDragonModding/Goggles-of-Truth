# goggles::generator::patchset (row 46, src/generator/patchset.zig): notes for flows, door, gamedata, hints, pickups, patches and every patch step

`import goggles::generator::patchset;` The set of changed files: each patch step reads the latest version of a file
(an earlier step's output, else the game's original) and emits its new bytes. Tests:
`test/generator/patchset_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `PatchError{NotAsExpected, InvalidData, GameFiles, OutOfMemory}` | `patchset::NOT_AS_EXPECTED`, `bytes::INVALID_DATA`, `world::GAME_FILES`, `mem::OUT_OF_MEMORY`; `patchset::patch_fault_name(f)` gives Zig's names |
| `PatchError!T` | `T?` |
| `Latest{data, dictionary: ?[]const u8}` | `Latest{char[] data; String dictionary}` (`zstd::NO_DICTIONARY`, null ptr, for none; it is the dictionary's **name**, as zstd's `Decompressed`) |
| `Patched{data, dictionary, compressed, finished: ?FinishedFile = null, store_finished_as: ?[32]u8 = null}` | `Patched{data, dictionary, compressed, has_finished, finished, has_store_finished_as, store_finished_as}` (zeroed = Zig defaults) |
| `p.unpackedLen()` | `p.unpacked_length()` (`ulong`) |
| `std.heap.ArenaAllocator` made by patches.zig and passed as `*ArenaAllocator` | `patchset::ScratchArena`: `scratch.init(gpa)`, `defer scratch.free()`, passed as `ScratchArena*`; never copy it after `init` |
| `PatchSet.init(keep, &scratch, world)` | `PatchSet patches; patches.init(keep, &scratch, world);` and `defer patches.free()` (frees only the two maps) |
| `patches.allocator`, `.keep`, `.scratch`, `.world` | same names |
| `patches.current` (`StringHashMap(Patched)`) | `patches.current` (`HashMap{String, Patched}`: `.get(rel)` -> `Patched?`, `.has_key(rel)`, `.get_ref(rel)`) |
| `patches.original_len` (`StringHashMap(usize)`) | `patches.original_length` (`HashMap{String, usz}`) |
| `fileArena()` -> `ArenaAllocator` | `file_arena()` -> `DynamicArenaAllocator`: `DynamicArenaAllocator fa = patches.file_arena(); defer fa.free(); Allocator la = &fa;` |
| `readInto(a, rel)`, `read(rel)` | `read_into(a, rel)`, `read(rel)` -> `Latest?` |
| `endStep()` | `end_step()` |
| `emit(rel, original, new, ?dict, compressed)` | `emit(rel, original, new_bytes, dictionary, compressed)` -> `void?` (`zstd::NO_DICTIONARY` for null) |
| `emitZs(rel, original, new)` | `emit_zs(rel, original, new_bytes)` |
| `emitFinished(rel, finished)` | `emit_finished(rel, finished)` (`filecache::FinishedFile`) |
| `storeWhenFinished(rel, key)` | `store_when_finished(rel, key)` (`filecache::CacheKey`) |
| `sortedPaths(a)` | `sorted_paths(a)` -> `String[]` (the map's own keys, sorted by bytes like `std.mem.order`; free the array, not the strings) |
| `scratch_retain` | `patchset::SCRATCH_RETAIN` (64 MiB) |

## Differences from Zig

- **None in what reaches the mod.** A throwaway Zig program built from the frozen patchset.zig ran a fixed scenario
  against the extracted romfs (original reads of a .zs and a plain file, missing files, emits and re-emits, a
  finished file read back, a damaged finished file, store requests and their drop, odd path orderings), printing 33
  lines of lengths, FNV-1a fingerprints, dictionaries, flags and the sorted state. The C3 test
  `same_scenario_as_the_zig_patchset` runs the same scenario and matches every line (skipped without the romfs).
- `end_step`: Zig's arena reset keeps up to 64 MiB of its buffers and frees the rest. `DynamicArenaAllocator` can
  only keep every page or none, so `ScratchArena.reset` keeps them all when they total at most 64 MiB and gives them
  all back otherwise (a counting allocator under the arena knows the total). Memory only.
- The scratch arena grows in 1 MiB pages (`DynamicArenaAllocator` needs a page size; a bigger allocation gets its own
  page); so does `file_arena`.
- The maps copy their keys into `keep` themselves (Zig duped them by hand). `free()` exists because C3 callers may
  not use an arena for `keep`; Zig never deinitialised the set. Emitted bytes stay in `keep` either way (an older
  copy of a re-emitted file too, as in Zig): `keep` should be an arena.
- `emit_finished` keeps Zig's `std.math.cast(usize, ...) orelse InvalidData` (only reachable where `usz` is 32 bits).
- An empty `new_bytes` is kept as the empty literal without allocating (Zig's `dupe` of an empty slice).

## Gotchas for later threads

- What `read` returns for an original lives in the step's scratch memory: it is gone after `end_step`. What it
  returns for an emitted file is `keep`'s copy: don't free or change it.
- A finished file read back is decompressed into the allocator given (the scratch or a file arena) on every read.
- `World` must outlive the set (`read` uses `world.files` and `world.zs`). The unit tests use a zeroed `World` for
  everything but reading originals: its zstd context unpacks frames that have no dictionary.
- `current` iteration order is never used for output in Zig either (only `sorted_paths`), so a plain C3 `HashMap`
  is fine here; anything that iterates it for output must go through `sorted_paths`.
