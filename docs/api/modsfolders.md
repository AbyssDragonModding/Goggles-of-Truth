# goggles::platform::modsfolders (row 25, src/platform/modsfolders.zig): notes for saves, launcher, generator, ui (Auto Detect)

File: `src/platform/modsfolders.c3`. `import goggles::platform::modsfolders;` Cycle group A with `saves` (each imports
the other: modsfolders uses `saves::TITLE_ID`, saves uses the Nightly/Triforce owner checks).

## Memory
As in Zig (arena use): everything returned is allocated with the `allocator` given, nothing is freed piecewise. Pass
`tmem` inside a `@pool()`, or an arena. Out of memory panics, so Zig's `error{OutOfMemory}!` results are plain values.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `Launcher` {longshot_stable, longshot_nightly, triforce, fritchii, lichii} | `Launcher` {LONGSHOT_STABLE, LONGSHOT_NIGHTLY, TRIFORCE, FRITCHII, LICHII} |
| `launcher.displayName()` | `launcher.display_name()` |
| `FoundModsFolder{launcher, version, profile, mods_folder, game_file}` | same fields (zero texts = Zig's "" defaults) |
| `findModsFolders(a, env)` | `find_mods_folders(allocator, &environment) -> FoundModsFolder[]` |
| `switchesModsOffByRenaming(a, env, path)` | `switches_mods_off_by_renaming(allocator, path) -> bool` |
| `longshotNightlyProfileOf(a, env, path) ?[]const u8` | `longshot_nightly_profile_of(allocator, path) -> String?` (fault `NOT_A_MODS_FOLDER` = Zig null) |
| `triforceGameOf(a, env, path) ?[]const u8` | `triforce_game_of(allocator, path) -> String?` (fault `NOT_A_MODS_FOLDER`) |
| `gameFoldersInTriforceLog(a, text)` | `game_folders_in_triforce_log(allocator, text) -> String[]` (copies) |
| `iniValue(text, key) ?[]const u8` | `ini_value(text, key) -> String?` (fault `INI_KEY_NOT_SET`; points into `text`) |
| `yuzuFamilyVersion(a, log, prefix)` | `yuzu_family_version(allocator, log, prefix) -> String` (a copy) |

Extra (public, used by saves): `equals_ignoring_ascii_case(a, b)` (Zig `std.ascii.eqlIgnoreCase`),
`starts_with_ignoring_ascii_case(text, prefix)` (Zig `std.ascii.startsWithIgnoreCase`).
`env` is passed only where Zig used more than `env.fs` (`find_mods_folders`).

## Parity
- The 7 Zig tests are in `test/platform/modsfolders_test.c3`, same cases and expectations.
- A throwaway harness ran the Zig reference and the C3 port over one scripted fake home (12 mods folders: Longshot
  from builds.json and the default folder, Nightly profiles from `LONGSHOT_LAUNCHER_HOME` and `%LOCALAPPDATA%`
  launcher-settings.json `dataFolder` settings, a broken profile.json, Triforce from three logs, Fritchii with a quoted
  moved load folder and an upper-case version prefix, Lichii) plus Triforce log / ini / version edge cases: identical
  transcripts. Harness: `saves-modsfolders-parity-harness.zig` / `.c3` in the session notes folder.

## Differences from Zig
None in behavior. Zig's nulls are faults (`NOT_A_MODS_FOLDER`, `INI_KEY_NOT_SET`, and the private
`EMULATOR_NOT_INSTALLED`).
