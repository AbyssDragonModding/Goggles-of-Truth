# goggles::generator::teststart (row 90, src/generator/teststart.zig): notes for generator, testseed, patches and the Test Seeds tab

`import goggles::generator::teststart;` A test plan's start (`testplan::StartSetup`) checked against the game
(`resolve`), the opening edit that puts it in (`start_at_spawn`), the adult start's pieces (`first_area_adult`,
`ADULT_START_*`), and the names a test plan can use (`build_catalog`, `write_catalog`). Tests:
`test/generator/teststart_test.c3`.

A test seed goes: `resolve(a, world, &plan.start)` -> on `outcome.ready`, the warp and time go into an `OpeningStart`,
`resolved.items` to faststart's start items, `resolved.changes` to gamedata's test changes, `resolved.summary` to the
seed's log -> the patch step reads `teststart::OPENING_FLOW` and calls `start_at_spawn` after faststart's
`give_at_start`. An adult start uses `first_area_adult` on `FIRST_AREA_SEQUENCE` and an `OpeningStart` with
`ADULT_START_QUESTS`, `ADULT_START_FLAGS`, `ADULT_START_EQUIP` and `.has_in_place = true, .in_place = ADULT_START_PLACE`,
plus `ADULT_START_CHANGES` in the save data.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `Warp{..., childhood: ?bool, fade_pattern = fade_black}` | `Warp` with `has_childhood` + `childhood`; no defaults, so set `fade_pattern = FADE_BLACK` (resolve does) |
| `OpeningStart{ warp: ?Warp, time_hour: ?u8, in_place: ?InPlace, ... }` | `has_warp`, `has_time_hour`, `has_in_place` flags; a zeroed `OpeningStart` is Zig's `.{}`; `is_empty()` |
| `Resolved{ warp: ?Warp, time_hour: ?u8, ... }` | `has_warp`, `has_time_hour` flags |
| `Outcome = union { ready: Resolved, problem: []const u8 }` | `struct Outcome { bool ready; Resolved resolved; String problem; }` |
| `resolve(a, world, setup) !Outcome` | `resolve(Allocator, World*, StartSetup*) -> Outcome?` |
| `startAtSpawn(a, data, start, progress)` | `start_at_spawn(Allocator, char[] data, OpeningStart, Progress*) -> SpawnResult?` |
| `firstAreaAdult(a, data, progress)` | `first_area_adult(Allocator, char[] data, Progress*) -> char[]?` |
| `adult_start_changes` (`bool_value` left at Zig's default `true`) | `ADULT_START_CHANGES` (the `true`s written out) |
| `adult_start_place`, `adult_start_quests`, `adult_start_flags`, `adult_start_equip` | `ADULT_START_PLACE`, `ADULT_START_QUESTS`, `ADULT_START_FLAGS`, `ADULT_START_EQUIP` |
| `opening_flow`, `first_area_sequence`, `added_prefix`, `fade_black` | `OPENING_FLOW`, `FIRST_AREA_SEQUENCE`, `ADDED_PREFIX`, `FADE_BLACK` |
| `Catalog.Scene/Quest/Item/Flag/FlagKind` | `CatalogScene`, `CatalogQuest`, `CatalogItem`, `CatalogFlag`, `CatalogFlagKind` (`BOOLEAN`, `INTEGER`, `ENUMERATION`) |
| `CatalogScene.forced_age: ?Age` | `has_forced_age` + `forced_age` |
| `buildCatalog(a, world)` | `build_catalog(Allocator, World*) -> Catalog?` |
| `writeCatalog(a, fs, world, out_folder)` | `write_catalog(Allocator, World*, String out_folder) -> String[]?` (no `fs` parameter; core/fs is plain functions) |
| `findItem(a, world, name) !?ItemId` | `find_item(Allocator, World*, String) -> ItemId?` (`teststart::NO_SUCH_ITEM` for Zig's null) |
| `ageRule` (`forced: ?Age`) | `age_rule(...) -> AgeRule?` with `has_forced` + `forced` |
| `sceneNames`, `startSpots`, `eventRows`, `questNames`, `valueNamed`, `familyOf` | `scene_names`, `start_spots`, `event_rows`, `quest_names`, `value_named` (`String?`), `family_of` |
| `@tagName(age)` | `age_name(Age)` ("child" / "adult") |

Faults: `world::GAME_FILES` (a file missing, or a catalog file that can't be written), `bytes::INVALID_DATA` (a table
or flow that doesn't read), `patchset::NOT_AS_EXPECTED` (with the message on the `Progress`, Zig's texts). Everything is
allocated with the allocator given (use an arena or `tmem` in a `@pool`): nothing is freed piece by piece, as in Zig.
A catalog is copied out with the allocator, so it outlives the scanned game. `resolve` messages (`outcome.problem`) are
for the tester and identical to Zig's.

## Behavior worth knowing

- `start_at_spawn` refuses an empty start ("nothing to add to the opening") and an opening that already has one
  ("a start is already in the opening": any event named `RandoTestStart...`).
- An adult start (`has_in_place`) needs the opening's own time step to be the only `EventTrigger_SetTime` reached from
  Opening_Introduction, so with `has_in_place` leave `has_time_hour` false once faststart's start items are in: Zig
  fails the same way ("expected one the introduction's time step in the opening, found 2").
- `find_item` adds an item to the world's item table when only its `Item_<key>` actor exists, as Zig does.
- The catalog's flags are sorted by name ignoring letter case; Zig used an unstable sort, so two names differing only
  in case could come out in another order. The game has none (the parity test counts them).
- The catalog scan reads thousands of game files: it uses a scratch arena over `world.gpa`, reset for every file.

## Parity

`the_romfs_scenarios_come_out_as_zigs` runs the same scenarios as a Zig program built from the frozen
`teststart.zig` (0.8.9) on the extracted romfs and compares the whole output (2130 lines, 120542 bytes, FNV-1a
`837c3ef54a7c056b`): the eight catalog files, the first area edit, every scene's age rule, start spots and resolves,
25 more resolve requests, every item looked up by key and by name, and 14 opening edits. Set `GOGGLES_TESTSTART_DUMP`
to a file path to write the C3 lines out. Skipped when the romfs is missing.
