# goggles::generator::compressor (row 66): notes for the patchset / generator threads

`import goggles::generator::compressor;` Translated from `src/generator/compressor.zig`. Compresses many files at once
on about 75% of the CPU cores; every file's bytes are the same on any thread count, with or without the cache, and the
same as Zig's (checked on 13 real game files, see the test).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `Job{ .data, .dictionary }` | `compressor::Job{ .data = ..., .dictionary = ... }` (`zstd::NO_DICTIONARY` for none; leave the rest zeroed) |
| `job.out: ?[]u8` | `job.output` (`char[]`, ptr null until done); `job.succeeded()` |
| `job.failure: ?ZstdError` | `job.failure` (`fault`, null when none): `zstd::UNKNOWN_DICTIONARY`, `zstd::COMPRESS_FAILED`, `bytes::INVALID_DATA`, `mem::OUT_OF_MEMORY`, or an fs fault from the cache's check |
| `Compressor.run(gpa, zs, ?cache, jobs) ZstdError!void` | `compressor::run(Allocator, zstd::Context*, FileCache*, Job[]) -> void?` (cache `null`: none) |
| (none) | `compressor::run_on_threads(allocator, zs, cache, jobs, thread_count)`: same, at most `thread_count` threads (0 counts as 1), for the tests |
| `Compressor` (private state) | `compressor::Compressor` (`work()` is callable: C3 ignores `@private` on methods) |

`run` fails, before compressing anything, only when `zs.prepare` fails for a job's dictionary (unknown name, or zstd
can't build it); a single file's failure goes into its job. Every `output` belongs to the allocator given to `run`:
free with `alloc::free(allocator, job.output.ptr)`.

## Differences from Zig

- **The allocator must be thread-safe**, as in Zig: pass `mem` (the heap), never `tmem` or an arena.
- **Scratch memory**: the threads `run` starts set up their own `tmem` (`@pool_init(mem, 64 * 1024)`); the calling
  thread works too and uses its own, so a caller that is not the main thread must already be inside `@pool_init` (it
  must be anyway to use the cache or fs).
- The largest-first order is made with quicksort instead of Zig's block sort; the comparison is a total order (size,
  then job index), so the order is the same.
- Zig started all threads only if it could allocate their handles and ran everything on the calling thread otherwise;
  C3's allocators panic instead of failing, so that fallback is gone. A thread the system won't start is still
  skipped (the others do its share), as in Zig.
- `run_on_threads` is new (Zig always used `threads.targetThreadCount()`).

## Gotchas

- Jobs are compressed in largest-first order on whatever thread is free, but each job's output is independent of that;
  write the outputs in your own fixed order afterwards (as Zig's caller does).
- Files of `zstd::LARGE_FILE_SIZE` and up are additionally split over zstd's own worker threads inside one job.
