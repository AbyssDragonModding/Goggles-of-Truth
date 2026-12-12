# goggles::generator::generator (row 94, src/generator/generator.zig): notes for testseed, engine, cli and the window

`import goggles::generator::generator;` Makes one seed: checks the game and the Mod Manager's conflicts, rolls the
Random options, plans and places the items (40 attempts), chooses hints, writes the mod folder (patches, the exefs code
patch, spoiler.txt / spoiler.json, settings.txt, cosmetics.toml, the Death Erases the Save marker, test_plan.toml),
then switches the output folder's other seeds off and the saves over. Tests: `test/generator/generator_test.c3`.

`src/generator/generator.c3` was the area's comment-only root module (`goggles::generator`); it now holds this module.
Nothing imported the root module.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `GenerateError{GenerationFailed, OutOfMemory}` | `excuse GENERATION_FAILED;` (the Progress failure message says why) and `mem::OUT_OF_MEMORY` (a world scan or a failed `fs::absolute` / cache lock, as Zig mapped them) |
| `Request{...}` with Zig defaults | `Request`: a **zeroed Request is Zig's `.{}`**. `seed`, `mod_name`, `test_plan_text`, `switch_back_on_folder` are null Strings for Zig's null (an empty `seed` / `mod_name` also means none, as in Zig) |
| `Request.use_file_cache = true` | `bool no_file_cache` (turned round so zero keeps the cache on; `goggles_cli --no-cache` sets it) |
| `Request.cosmetics = .{}` | `Cosmetics cosmetics; bool has_cosmetics;`: read only when `has_cosmetics`, else `cosmetics::GAME_DEFAULTS` (a zeroed Cosmetics would be blend mode MULTIPLY). `request.chosen_cosmetics()` gives the one used |
| `Request.test_placements: []const TestPlacement` | `TestPlacement[] test_placements` |
| `Result{seed, settings_string, mod_root, file_count, placement, hints}` | same fields; every string in `result_allocator`; **`result.free(result_allocator)`** releases them (or pass an arena) |
| `HintRecord{label, kind, area: ?, location: ?, item: ?, line}` | same; null String = Zig null; `kind` is the constant tag name (not allocated) |
| `Placement{location, item}` | same |
| `randomSeed(io, *[10]u8)` | `random_seed(char[10]*) -> String` (from `random::entropy()`, see below) |
| `generate(gpa, result_allocator, env, request, world_in: ?*World, progress) GenerateError!Result` | `generate(Allocator gpa, Allocator result_allocator, ProgramEnvironment*, Request, World* world_in, Progress*) -> Result?` (`world_in` null: scanned here and freed) |
| `settingsText(a, seed, sstr, test_placements_text)` | `settings_text(Allocator, seed, settings_string, test_placements_text) -> String` (keeps the file's label `Placement version:`) |
| `RebuildCheck` union `.ready(info) / .not_a_seed / .other_placements(info)` | `RebuildCheck{RebuildState state; SeedInfo info}`, `RebuildState{READY, NOT_A_SEED, OTHER_PLACEMENTS}` |
| `checkRebuild(a, fs, folder) error{OutOfMemory}!RebuildCheck` | `check_rebuild(Allocator, String seed_folder) -> RebuildCheck?` (only fault `fs::OUT_OF_MEMORY`; the info's strings view the settings.txt text kept in the allocator) |
| `placementMismatchMessage(a, name, info)` | `placement_mismatch_message(Allocator, String seed_name, SeedInfo) -> String` |
| `generated_entries` (private) | `GENERATED_ENTRIES` (public) |
| `@errorName` in messages | `zig_error_name(fault) -> String` (fs faults, the IPS32 faults, PlacementFailed, NoSuchItem, else `patches::write_fault_name`) |
| private `planError`, `patchError`, `refuseWhileGameHoldsOtherSeeds`, `switchOtherSeeds`, `clearEarlierBuild`, `writeSpoiler`, `placementList`, `hintRecords`, `padded`, `valueText`, `jsonValue`, `lessPair` | `@local` twins with snake_case names |

`Env` is `ProgramEnvironment*` (only `app_dir` and the variables are read; the file system is `goggles::core::fs`).
`std.json.fmt` of a string is `longshot::append_json_string` (Zig's escaping: `"`, `\`, control bytes; UTF-8 as is).
`std.SemanticVersion` is `updater::parse_semantic_version` / `compare_semantic_versions` (src/platform/updater_release.c3).

## How a caller makes a seed (cli `generate`, as cli.zig)

```c3
Settings st = settings::defaults();                         // or settings::from_string(a, s)!, then a preset
Request request = { .game_path = game, .out_dir = out, .settings = st, .seed = seed, .mod_name = name,
                    .exefs = exefs, .no_file_cache = no_cache, .test_placements = places, .rebuild = rebuild };
if (have_cosmetics) { request.cosmetics = cosmetics; request.has_cosmetics = true; }
Progress progress = progress::stderr_printer();
Result? made = generator::generate(mem, mem, &environment, request, null, &progress);
if (catch failure = made) { /* "Generation failed: %s", failure_message() or the fault name */ }
defer made.free(mem);
```

The `--dump-placement` file is the CLI's (cli.zig, not this module): Zig's `std.json.fmt(.{ .placement, .hints })`,
compact: `{"placement":[{"location":..,"item":..},...],"hints":[{"label":..,"kind":..,"area":null|..,"location":..,"item":..,"line":N},...]}`
(strings through `longshot::append_json_string`). The test's `write_placement_json` writes it that way.

## Threads and memory

- One `DynamicArenaAllocator` over `gpa` per seed holds everything and is freed when `generate` returns (Zig's arena).
- `gpa` must be thread-safe (C3's heap is): `patches::write_patches` compresses on the compressor's threads (75% of
  the cores, Zig's rule, in compressor.c3). The generator starts no threads of its own, as in Zig.
- The file cache is `<app_dir>/cache/zs`; it is released (`FileCache.free`) when `generate` returns.
- A World passed in (`world_in`) gets the plan's interned item names (progressive lines) added, as in Zig: reusing one
  World across seeds gives the same placements and files (ItemIds differ, names don't). Parity runs scanned a fresh
  World per seed, as the command line does.

## Differences from Zig

- `random_seed` draws from C3's `random::entropy()` (time, addresses and a counter, hashed) instead of the OS's random
  source: only the seed name depends on it, and it needs to be unpredictable to nobody.
- Out of memory panics in C3 allocators; the places Zig mapped other failures to OutOfMemory (`fs::absolute`, a kept
  test plan that can't be read for a reason other than "none", the file-cache lock) return `mem::OUT_OF_MEMORY`.
- Nothing else: messages, log lines, files and their order are Zig's.

## Parity (checked with throwaway harnesses, in the shared notes folder: generator-notes.md)

- All 75 baseline seeds (docs/BASELINE.md) on the .nup, made as `goggles_cli generate` makes them (settings string or
  defaults, then a preset; the file cache in a scratch program folder): every file the seed wrote (romfs, exefs,
  spoiler.txt, spoiler.json, settings.txt, cosmetics.toml, the placement dump) has the manifest's SHA-256; 75 of 75.
- The reference's 82 test plans (`test_plans/examples`, a seed added to the plans without one) through
  `testseed::prepare` + `generate`, against the Zig reference's own `goggles_cli test`, twice each into the same folders
  (the second time the rebuild path): seed folders, placement dumps and full logs (paths and time masked) compared.
- `test/generator/generator_test.c3` makes baseline seeds 1001 (with the file cache), 1070 (hints) and 1073 (Hardcore:
  code patch and marker) on the .nup and compares each folder's digest with the manifest's, then rebuilds 1073 in its
  folder; it also checks the refusal of an output folder inside the romfs and a missing game.
