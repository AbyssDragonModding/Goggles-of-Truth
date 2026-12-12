# goggles::platform::hardcoresaves (row 53, src/platform/hardcoresaves.zig): notes for hardcore, overlay, ui (ChecklistTab)

File: `src/platform/hardcoresaves.c3`. `import goggles::platform::hardcoresaves;` Death Erases the Save outside the
game: the start snapshot of a seed's first save, and putting the seed's slots back to it when option.sav's death
count goes up.

## Memory
Everything is allocated with the `scratch` allocator given (pass `tmem` inside a `@pool()`, or an arena); nothing is
freed piecewise, as in Zig. Out of memory panics, so Zig's `error{OutOfMemory}!` results are plain values. Zig's
`env` parameter only carried the file system and is gone everywhere.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `seed_marker`, `seed_marker_text` | `SEED_MARKER`, `SEED_MARKER_TEXT` |
| `dead_flag`, `death_count_flag` | `DEAD_FLAG`, `DEATH_COUNT_FLAG` |
| `option_file_name`, `handled_deaths_file_name`, `start_snapshot_folder_name` | `OPTION_FILE_NAME`, `HANDLED_DEATHS_FILE_NAME`, `START_SNAPSHOT_FOLDER_NAME` |
| `slot_file_names`, `working_copy_folder_names` (private) | `SLOT_FILE_NAMES`, `WORKING_COPY_FOLDER_NAMES` (`@local`) |
| `DeathLook{deleted_files, replaced_files, failed_files, snapshots_taken}` | `DeathLook{usz ...}` same fields (zero-init = Zig's defaults) |
| `seedErasesSavesOnDeath(a, env, seed_folder)` | `seed_erases_saves_on_death(scratch, seed_folder)` |
| `seedSaveFolders(scratch, env, target, seed_folder)` | `seed_save_folders(scratch, target, seed_folder) -> String[]` |
| `DeathWatcher{deaths_handled, last_read_stamps: ?u128}` | `DeathWatcher{uint deaths_handled; uint128 last_read_stamps; bool has_read_stamps}`: `DeathWatcher watcher;` (zero) = Zig's `.{}` |
| `watcher.look(scratch, env, target, seed_folder, now_ns: i96)` | `watcher.look(scratch, target, seed_folder, int128 now_nanoseconds) -> DeathLook` |
| `putSeedSlotsBackToStart(scratch, env, target, seed_folder)` | `put_seed_slots_back_to_start(scratch, target, seed_folder)` |
| `countDeaths` (private) | `count_deaths(scratch, String[] option_paths) -> uint` (public, for the tests) |
| `clearDeathCounts`, `takeStartSnapshots`, `putSlotsBackToStart`, `startSnapshotFolder` | same names in snake_case, `@local` |
| test helper `optionSaveWithDeaths(a, deaths)` | `option_save_with_deaths(allocator, deaths) -> char[]` (public: for hardcore's and the overlay's tests) |

## Parity
- The six Zig tests are in `test/platform/hardcoresaves_test.c3`, same cases and expectations.
- A throwaway harness (`hardcoresaves-parity-harness.zig` / `.c3` in the session notes folder) ran one scripted set of
  synthetic save trees through both versions: owner matching (marker with spaces/CR and a "_X (3)" name, another
  seed's, none, a missing save folder), save-work/save-tx working copies, stored saves, `slot_`-prefixed names
  (`slot_x` counts, `slotty` doesn't), snapshots with and without caption.sav, a slot with caption only, a slot file
  that can't be replaced (a folder in its place), then 14 `DeathWatcher.look` steps (no marker, not quiet, snapshot,
  two slots, unchanged stamps, option.sav too new, deaths in two option files, a bad option.sav, failed files retried,
  a count below the handled one, a new watcher, no option files). Every result and the whole tree (bytes in hex)
  after each step were identical. The user's real saves were not touched.

## Differences from Zig
- None in behavior. `last_read_stamps` is a value plus `has_read_stamps` (C3 struct fields can't be optional); the
  stamp sum wraps as Zig's `+%=` did.

## Gotchas
- `now_nanoseconds` must be the precise wall clock on Windows (see docs/api/gamesave.md: not `time::now()`). This
  module only takes it as a parameter; the caller (overlay / Checklist tab) needs the precise clock helper, which is
  still in `test/platform/gamesave_test.c3`.
