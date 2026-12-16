# goggles::generator::filecache (row 45, src/generator/filecache.zig): notes for compressor, patches, patchset, titlelogo, generator

`import goggles::generator::filecache;` The compressed-file cache in `<program folder>/cache/zs`. The folder, file
names (`<sha256 hex>.zs`, `<key hex>.ready`), the key's bytes and the `.ready` layout are exactly Zig's: a cache made
by either program is used by the other (checked both ways: the pinned names and bytes in
`test/generator/filecache_test.c3` come from the Zig code, and a C3 build reused a Zig-made folder: 1 hit, 1 finished
file reused, nothing replaced).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `folder_name`, `min_size`, `size_limit` | `filecache::FOLDER_NAME`, `MIN_SIZE` (`usz`), `SIZE_LIMIT` (`ulong`) |
| (private) `finished_magic`, `finished_extension`, `finished_header_size` | `FINISHED_MAGIC`, `FINISHED_EXTENSION`, `COMPRESSED_EXTENSION` (".zs"), `FINISHED_HEADER_SIZE` (96) |
| `[32]u8` key | `filecache::CacheKey` (`char[32]`) |
| `FinishedFile{compressed, unpacked_len, original_unpacked_len}` | `FinishedFile{compressed, unpacked_length, original_unpacked_length}` |
| `FileCache.init(a, fs, app_dir)` | `FileCache cache; cache.init(allocator, app_dir)!;` (fault only if the lock can't be made) and **`cache.free()`** |
| `cache.compress(a, zs, data, ?dict, ?reusable)` | `cache.compress(allocator, &zs, data, dictionary, reusable)` -> `char[]?` (`zstd::NO_DICTIONARY` / `null`) |
| `cache.loadFinished(a, key) !?FinishedFile` | `cache.load_finished(allocator, key) -> FinishedFile?`: Zig's `null` is the fault `filecache::NOT_CACHED` (`if (try f = ...)`); only other fault `fs::OUT_OF_MEMORY` |
| (arena freed it) | `filecache::free_finished(allocator, finished)` frees what `load_finished` returned |
| `cache.storeFinished(a, key, finished)` | `cache.store_finished(allocator, key, finished)` (never fails) |
| `cache.trim(a)` | `cache.trim()` (**no allocator**: scratch memory) |
| `cache.hits/misses/replaced/finished_reused/finished_stored` | same names (`usz`) |
| `cache.warning: ?[]const u8` | `cache.warning` (`String`, ptr null when none); `cache.has_warning()` |
| (private) `keyOf`, `buildFinished`, `parseFinished`, `finishedPath` | public for the tests: `key_of`, `build_finished`, `parse_finished` (NOT_CACHED on any mismatch), `cache.finished_path` |

## Differences from Zig

- `init` takes no `Fs` (fs has no value any more); the cache owns `dir` and its lock, so call `free()` (Zig left both
  in the seed's arena). Never copy a `FileCache` after `init`: `warning` points into its own buffer (as in Zig).
- `load_finished` returns a fault instead of null; the returned file must be freed with `free_finished` unless the
  allocator is scratch/arena memory.
- `compress`: when checking a cached file runs out of memory, the read file is freed before the fault is returned
  (Zig leaked it into the arena).
- The warning text is the same, `"<what> <dir> (<Zig error name>)"`, with Zig's names (`NotFound`, `AccessDenied`,
  `AlreadyExists`, `IoFailed`, `OutOfMemory`) mapped from the fs faults.
- `trim` sorts with quicksort on (time, place in the listing), which orders like Zig's stable sort on time alone.
- Methods meant as private (`is_off`, `count`, `store`, ...) are callable: C3 ignores `@private` on methods.

## Gotchas for the compressor / generator threads

- **Worker threads must set up scratch memory**: C3 only makes `tmem` on the main thread; any other thread that calls
  into fs (and so `compress`, `trim`, ...) aborts with "Use '@pool_init()'" unless its body runs inside
  `@pool_init(mem, 64 * 1024) { ... };` (see `several_threads_store_one_file` in the test).
- Thread safety is Zig's: several threads may call `compress` at once, each with its own `ReusableCompression`, after
  `zs.prepare(name)` for every dictionary they use.
