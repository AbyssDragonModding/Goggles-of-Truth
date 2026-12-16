# goggles::overlay::overlay_model (row 124): src/overlay/OverlayModel.zig -> src/overlay/overlay_model.c3

The in-game overlay's model and update (ELM). It is the window's Checklist tab running inside the game. It shows the
checklist (`core/seedchecklist`) of the seed switched on in the game's mods folder, kept in that seed's checklist.toml,
which the window shares. A background thread does all file reading and writing; the view (C++, on the game's render
thread) takes turns with it through `mutex`. `overlay_library.c3` (docs/api/overlay_library.md) is its only caller.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `OverlayModel` (file struct) | `struct OverlayModel` (made in place: it holds a `Mutex`) |
| `OverlayModel.init(gpa, io, env, folder) !OverlayModel` | `model.init(Allocator, ProgramEnvironment, String overlay_folder) -> void?` (fails only when the system can't make a mutex) |
| (none: the overlay lives as long as the game) | `model.free()` (for tests; the thread must not run) |
| `Message` union | `struct Message { MessageKind kind; usz index; bool on; }`; `MessageKind` `TOGGLE_CHECK` ... `RELOAD`, same order and numbers |
| `readConfig`, `update`, `editNotes`, `changeSettings` | `read_config`, `update`, `edit_notes`, `change_settings` |
| `currentNotice() []const u8` | `current_notice() -> String` |
| `iconPixels(name, gray) ?DecodedPicture` | `icon_pixels(String, bool) -> DecodedPicture?` (fault `NO_SUCH_ICON`) |
| `log(comptime fmt, args)` | `log(String format, args...)` (`%s`/`%d`, `@format` checked) |
| `followFilesForever` | `follow_files_forever()`; one round is `follow_files_once(usz look)`; a thread's entry is `follow_files_thread(void*)` (sets up scratch memory with `@pool_init`) |
| `checklist: ?SeedChecklist` | `has_checklist` + `checklist` |
| `location_areas` / `check_object_keys` (`?...`, both null or both set) | `has_locations` + `location_areas` / `check_object_keys` (in `locations_arena`) |
| `?i96` modification times | `KnownTime { bool known; int128 nanoseconds; }`, `NO_TIME`, `.same(other)` (= `std.meta.eql`), `.is(ns)` (= `optional == value`), `modified_time_of(path)` |
| `status_text` / `save_status_text` / `notice_text` (`String`) | `DString`s in the model's allocator |
| `icons: StringHashMapUnmanaged(?DecodedPicture)` | `HashMap{String, CachedIcon}` (`CachedIcon { bool found; DecodedPicture picture; }`) |
| `view_arena`, `locations_arena` | `DynamicArenaAllocator`s (`reset()` = `.retain_capacity`) |
| `std.Io.Timestamp.now(io, .real)` | `wall_clock::now_nanoseconds()` |
| private `playedModsFolder`, `parseLocations`, `activeSeedFolder` | public, for tests: `played_mods_folder(env*, String[]) -> String?`, `parse_locations(arena, text, areas*, keys*)`, `active_seed_folder(a, env*, mods) -> String?` |
| `std.mem.splitScalar`, `trimEnd(.., "\r")`, `std.fmt.parseInt(u64, .., 10)` | `split_keeping_empty`, `trim_end_carriage_returns`, `zig_parse_u64` (sign, `_` between digits, `-0`, overflow as Zig) |
| `std.math.clamp` on floats, `std.meta.eql` on settings | `clamp_like_zig` (NaN becomes the upper bound), `settings_equal` (NaN never equal) |
| `@errorName(err)` of an fs failure | `zig_error_name(fault)` ("NotFound", "AccessDenied", "AlreadyExists", "IoFailed", "OutOfMemory") |
| constants | `FOLLOW_INTERVAL_MS` 250, `LOOKS_PER_FILE_CHECK` 4, `NOTICE_SHOWN_NANOSECONDS` 8 s, `LOG_START_OVER_BYTES` 256 KB, `LOG_FILE_NAME`, `ICON_FILE_NAME_LIMIT` 160 |

## Differences from Zig

- Running out of memory panics (C3), so Zig's OutOfMemory branches are gone. The "out of memory" status text is kept
  for any other fault from loading a checklist.
- `gamesave::SaveWatcher.look` and `hardcoresaves::DeathWatcher.look` can't fail in C3, so Zig's "the saves couldn't be
  looked at" log lines can't happen.
- Zig's background thread stopped only when its sleep was cancelled, which nothing does. C3's sleep can fail only when
  the system interrupts it, and then the loop just goes on. The "stopped following the seed's files" status can't
  happen either.
- `fs` faults print with Zig's names. One case differs, and it comes from `core/fs.c3`, not from this module: when a
  folder sits where checklist.toml goes, Zig's rename failed with IoFailed and C3's fails with AccessDenied. The log
  line and the status line show that name.

## Threads and scratch memory

C3 makes scratch memory (`tmem`, which `@pool` and `string::format` use) only on a program's main thread. The follow
thread sets it up with `@pool_init`. The exported functions turn it on for the game's calling threads
(`overlay_library`). Anything else that runs the model on a new thread must do the same.

## Tests

`test/overlay/overlay_model_test.c3`: Zig's two tests (locations file, the mods folder handed by the launcher), then:
Zig's number and line rules; settings from the view (clamped, NaN, the key change logged); the missing and broken
config; the log starting over past 256 KB; the config's folders; the window's settings and the scan's locations read
again; messages, notes, the checklist.toml write and the notice; icons read once. All in temporary folders.

## Parity with Zig

The parity driver `overlay-parity-driver.py` (in the side-session notes folder) loads a DLL with ctypes. It ran the
Zig-built `goggles_overlay.dll` (`zig build overlay -Doptimize=ReleaseFast` from a copy of the frozen reference) and
the C3 `goggles_overlay_model.dll` through the same script, each on a fresh scratch tree with an emulator-style mods
folder and save folder. Every model state, file and log line came out the same, except the fs name above. The
details are in docs/api/overlay_library.md.
