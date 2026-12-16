# goggles::platform::gamesave (row 52, src/platform/gamesave.zig): notes for hardcoresaves, hardcore, checklist, overlay, ui

File: `src/platform/gamesave.c3`. `import goggles::platform::gamesave;` Reads the game's progress.sav (Track save,
hardcore). Read only: nothing here writes a save file (`set_number_in_place` changes bytes the caller holds).

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `progress_file_name` | `PROGRESS_FILE_NAME` |
| `table_start` (private) | `TABLE_START` (public `sz`, for tests) |
| `ParseError.NotAGameSave` | fault `NOT_A_GAME_SAVE` (`OutOfMemory` is gone: C3 allocators panic) |
| `GameSave{bool_flags, int_numbers, removed_object_keys}` | `GameSave{BoolFlagsByNameHash bool_flags; IntNumbersByNameHash int_numbers; RemovedObjectKeys removed_object_keys}` (`HashMap{uint,bool}`, `HashMap{uint,uint}`, `HashSet{ulong}`) |
| `GameSave.parse(a, bytes) ParseError!GameSave` | `gamesave::parse(allocator, data) -> GameSave?` (a module function; maps allocated with `allocator`) |
| `save.deinit(a)` | `save.free()` (not needed with `tmem`/an arena) |
| `save.flag(name) bool` | `save.flag(name)` |
| `save.number(name) ?u32` | `save.number(name) -> uint?` (fault `NUMBER_NOT_IN_SAVE` = Zig null): `save.number(n) ?? 0` |
| `save.objectRemoved(key)` | `save.object_removed(key)` |
| `save.removed_object_keys.count()` | `save.removed_object_keys.len()` |
| `GameSave.setNumberInPlace(bytes, name, v) bool` | `gamesave::set_number_in_place(data, name, value) -> bool` |
| `progressFilePaths(a, env, target, seed) ![]const []const u8` | `progress_file_paths(allocator, target, seed) -> String[]` (no `env`: it only carried `fs`) |
| `WrittenSave{path, save}` | `WrittenSave{String path; GameSave save}` |
| `SaveLook{written_saves, newest_slot_name: ?[]const u8, unreadable_path: ?[]const u8}` | `SaveLook{WrittenSave[] written_saves; String newest_slot_name; String unreadable_path}`: **"" = Zig null** |
| `SaveWatcher.init(gpa)` / `deinit()` | `SaveWatcher w; w.init(allocator);` / `w.free()` |
| `SaveWatcher.quiet_nanoseconds: i96` | `gamesave::SAVE_QUIET_NANOSECONDS` (`int128`, 750 ms) |
| `watcher.forget()` | `watcher.forget()` |
| `watcher.look(scratch, env, target, seed, now_ns: i96) !SaveLook` | `watcher.look(scratch, target, seed, int128 now_nanoseconds) -> SaveLook` (no `env`; cannot fail) |
| `SaveWatcher.FileState{seen, read: ?FileStamp}` | `WatchedSaveFile{FileStamp seen; FileStamp read; bool was_read}` |
| `testSaveBytes(a)` / `testSaveBytesWithFlags(a, flags)` | `test_save_bytes(allocator)` / `test_save_bytes_with_flags(allocator, String[] flags)` -> `char[]` (cannot fail) |

## Memory
- `parse` and `look` allocate everything in the allocator given (pass `tmem` in a `@pool()`, or an arena; a `look`'s
  saves are never freed one by one, as in Zig).
- `SaveWatcher` keeps its paths in the allocator given to `init` (the HashMap copies String keys itself and frees them
  on `forget()`/`free()`).

## Parity
- The five Zig tests are in `test/platform/gamesave_test.c3` (same cases and expectations), plus: the test-save bytes
  compared with bytes printed by the Zig reference, `set_number_in_place` (untested in Zig), and a table that runs
  past the file's end.
- A throwaway harness (`gamesave-parity-harness.zig` / `.c3` in the session notes folder) ran both versions over 400
  synthetic saves (bad magic, short files, data offsets before the table / mid-pair / past the end, unknown and
  repeated section types, removed-key lists at unaligned offsets or past the end, random truncation): every parse
  result (all flags, numbers and keys), every `flag`/`number` lookup and the CRC of every `set_number_in_place`
  result; then `progress_file_paths` over owned / unowned / missing save folders and 8 scripted `SaveWatcher.look`
  steps (quiet, not quiet, unreadable, forget, clock behind). The two transcripts were byte-identical. No real
  progress.sav was found in the reference repo or the research dump; the user's own saves were not touched.

## Differences from Zig
- `SaveLook.newest_slot_name` / `unreadable_path` are "" where Zig had null (C3 struct fields can't be optional).
- The in-pieces test's game thread writes with `File.write` + `flush` (sequential pieces, the same offsets Zig wrote
  positionally) and takes the wall clock from `wall_clock::now_nanoseconds()` (GetSystemTimePreciseAsFileTime /
  clock_gettime(REALTIME)).

## Gotchas
- **Callers passing `now_nanoseconds`: don't use `time::now()` on Windows.** It reads GetSystemTimeAsFileTime, which
  is only as fine as the system tick (up to ~16 ms behind), so a just-written save looks "ahead of the clock" and is
  read after two looks instead of after the quiet time (Zig used the precise clock). Use
  `wall_clock::now_nanoseconds()` (src/platform/wall_clock.c3, docs/api/wall_clock.md), precise on every system.
- `std::os` must be imported for `Win32_FILETIME`.
