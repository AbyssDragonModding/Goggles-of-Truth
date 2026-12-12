# goggles::game::gamecheck (row 63, src/game/gamecheck.zig): notes for generator, cli, the window

`import goggles::game::gamecheck;` Checks that the chosen game is the supported one: the SHA-256 of `exefs/main`
must be a known version and the title ID in `exefs/main.npdm` (when readable) the game's. For a .nup the exefs inside
the package gamefiles reads is checked; otherwise the chosen exefs folder, or the one next to (or inside) the romfs.
Tests: `test/game/gamecheck_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `title_id` | `gamecheck::TITLE_ID` ("0400486024dec000") |
| `KnownVersion{sha256, name}`, `known_versions` | `KnownVersion{String sha256; String name}`, `gamecheck::KNOWN_VERSIONS` |
| `Status{ok, missing, wrong_game, unsupported}` | `GameCheckStatus{OK, MISSING, WRONG_GAME, UNSUPPORTED}` |
| `GameCheck{ok, status, message, source, sha256, version}` | `GameCheck` with the same fields (empty strings where Zig defaulted to "") |
| `check(a, fs, exefs_choice, romfs_choice) error{OutOfMemory}!GameCheck` | `gamecheck::check(allocator, exefs_choice, romfs_choice) -> GameCheck?` (only fault: `mem::OUT_OF_MEMORY`) |
| `checkNup(a, fs, path)` | `gamecheck::check_nup(allocator, path) -> GameCheck?` |
| `defaultExefs(a, fs, romfs_choice) !?[]u8` | `gamecheck::default_exefs(allocator, romfs_choice) -> String?`: Zig's **null is the fault `EXEFS_NOT_FOUND`** |
| (arena) | `result.free(allocator)` frees what `check` allocated |

Memory: `message`, `source` and `sha256` are allocated with the allocator given to `check` (an empty one is not
allocated); `version` points at the constant table. Use an arena / `tmem`, or call `GameCheck.free(allocator)`.

Every problem other than running out of memory is a result, not a fault: check `result.ok` and show `result.message`
(Zig's text word for word). The window's fallback when the check itself fails was, in Zig's App.zig,
`{ .ok = false, .status = .missing, .message = "Couldn't read the exefs." }`.

## Differences from Zig

- None in results or messages. "Couldn't read the exefs: <name>" gives Zig's `@errorName` for the fs fault
  (`NotFound`, `AccessDenied`, `AlreadyExists`, `IoFailed`); that path (main exists but can't be read) was not
  reproduced in a test.
- Zig left its scratch (cleaned paths, the npdm) in the caller's arena; C3 keeps scratch in `@pool`.

## Checked against Zig

A throwaway Zig program built from the frozen gamecheck.zig and a C3 one printed the same result line (ok, status,
message, source, sha256, version) for 50 cases: the real .nup, the extracted game (romfs, game folder, romfs/Banc,
file:// URL, chosen exefs), and fakes: missing / empty / directory `main`, no exefs, an exefs inside the romfs, wrong,
right, truncated and doubled ACI0 sections, a non-romfs folder, a missing path, a plain file, and .nup packages that are
truncated, damaged in main or main.npdm, missing main, missing the exefs folder, or of another title; plus
`defaultExefs` on 13 inputs. The unit tests repeat those cases.
