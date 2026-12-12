# goggles::platform::saves (row 26, src/platform/saves.zig): notes for launcher, manager, generator, gamesave, ui

File: `src/platform/saves.c3`. `import goggles::platform::saves;` Cycle group A with `modsfolders` (see
docs/api/modsfolders.md).

## Memory
As in Zig (arena use): everything returned, and every message line, is allocated with the `allocator` given (the
messages: the allocator given to `SaveMessages.init`). Pass `tmem` inside a `@pool()`, or an arena. Out of memory
panics, so Zig's `SaveError.OutOfMemory` is gone and `error{OutOfMemory}!` results are plain values.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `title_id`, `marker`, `emu_off`, `emulator_exes` | `TITLE_ID`, `MARKER`, `EMULATOR_OFF_FOLDER`, `EMULATOR_PROGRAM_NAMES` |
| `identity` (private) | `IDENTITY_FILE` (public, for the tests); `store` -> `STORE_FOLDER`; `shared` -> `SHARED_FILES` (@local) |
| `SaveError.SaveFailed` | fault `SAVE_FAILED` |
| `TargetKind` {longshot, longshot_nightly, triforce, emulator} | `TargetKind` {LONGSHOT, LONGSHOT_NIGHTLY, TRIFORCE, EMULATOR} |
| `kind.label()`, `kind.switchesSeedsOffByRenaming()` | `kind.label()`, `kind.switches_seeds_off_by_renaming()` |
| `Target{kind, mods, save_dirs, off, exe_dir, note}` | `SaveTarget{...}` same fields (zero texts = Zig's "" defaults) |
| `Messages{.allocator = a}` | `SaveMessages m; m.init(allocator);` |
| `msg.add(fmt, .{...})` | `m.add(fmt, ...)` (`{s}` -> `%s`, `{d}` -> `%d`) |
| `return msg.fail(fmt, .{...})` | `return m.fail(fmt, ...)~;` (`fail` records `failure` and returns the fault `SAVE_FAILED`) |
| `longshotSaveDirs(a, env)` | `longshot_save_dirs(allocator, &environment) -> String[]` |
| `longshotNightlySaveDirs(a, env, profile)` / `triforceSaveDirs(a, env, game)` | `longshot_nightly_save_dirs(allocator, profile)` / `triforce_save_dirs(allocator, game)` |
| `emulatorUserDir(a, env, out) ?[]const u8` | `emulator_user_dir(allocator, out) -> String?` (fault `NOT_A_SAVE_TARGET`) |
| `targetFor(a, env, out) !?Target` | `target_for(allocator, &environment, out) -> SaveTarget?` (fault `NOT_A_SAVE_TARGET` = Zig null) |
| `isSeed(name)` / `seedName(folder_name)` | `is_seed(name)` / `seed_name(folder_name)` (a view into the name) |
| `isSlotName` (private) | `is_slot_name` (public, for the tests) |
| `Seed{name, folder, on, mtime: i96}` | `SaveTargetSeed{name, folder, on, int128 mtime}` |
| `seeds(a, env, target)` | `seeds(allocator, target) -> SaveTargetSeed[]` (newest first, stable) |
| `seedFolder(a, env, target, name) !?[]const u8` | `seed_folder(allocator, target, name) -> String?` (fault `SEED_NOT_FOUND`) |
| `switchOn(a, env, target, name, msg) SaveError![]const u8` | `switch_on(allocator, target, name, &messages) -> String?` (`SAVE_FAILED`) |
| `switchOffEmulatorSeeds(a, env, target, keep)` | `switch_off_emulator_seeds(allocator, target, keep) -> String[]` |
| `gameRunning(a, env, target) ?[]const u8` | `game_running(allocator, target) -> String?` ("" none; fault `RUNNING_PROGRAMS_UNKNOWN` = Zig null) |
| `owner(a, env, save_dir) ?[]const u8` | `owner(allocator, save_dir) -> String?` (fault `NO_OWNER`) |
| `switchSaves(a, env, target, seed, msg)` | `switch_saves(allocator, &environment, target, seed, &messages) -> void?` |
| `keepSavesForRebuild(a, env, target, seed, msg)` | `keep_saves_for_rebuild(allocator, &environment, target, seed, &messages) -> void?` |
| `play(a, env, target, name, msg)` | `play(allocator, &environment, target, name, &messages) -> void?` |

`env` stays only where Zig used `env.app_dir` or environment variables (`target_for`, `longshot_save_dirs`,
`switch_saves`, `keep_saves_for_rebuild`, `play`). Messages that name an fs failure print Zig's `@errorName` text
("NotFound", "AccessDenied", "AlreadyExists", "IoFailed"), so they read as Zig's did.

## Parity
- The 3 Zig tests are in `test/platform/saves_test.c3`, same cases and expectations, plus one new test: the running-
  program check finds the test runner itself in a portable emulator folder (Windows).
- A throwaway harness ran the Zig reference and the C3 port over one scripted fake tree: emulator targets (portable,
  moved NAND, a load_directory note, lower-case title id), Longshot / Nightly / Triforce targets, non-targets, then 12
  switching steps (play, stale seed of the same name, rebuild, unowned slots, failure, occupied name, no save folder)
  with the messages and the whole folder tree after each: identical (backup folder names compared with their time
  stamp masked). Harness: `saves-modsfolders-parity-harness.zig` / `.c3` in the session notes folder.

## Differences from Zig
- Listing running programs (`tasklist /FO CSV /NH`, `ps -A -o comm=`) uses std::os::process: no console window
  (`NO_WINDOW`), the program's environment passed on (`INHERIT_ENV`: **without it tasklist fails**, "The specified
  module could not be found"). Error output is captured and read only after the standard output (Zig read both at
  once); fine for these two commands, whose error output is a line. Output over 16 MiB fails the listing, as in Zig.
- `seeds` sorts with a stable insertion sort (Zig: std.mem.sort, also stable): same order.

## Gotchas
- `return messages.fail(...)~;` works: `~` turns a runtime `fault` value into the optional.
- C3 slices with `..` include the end index: Zig's `s[i + 2 .. s.len - 1]` is `s[i + 2 : s.len - 1 - (i + 2)]`.
- Everything in this module runs `tasklist` (about 1.4 s on Windows) on every switch, as Zig did.
