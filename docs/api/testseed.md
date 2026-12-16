# goggles::generator::testseed (row 96, src/generator/testseed.zig): notes for engine, cli (`test`) and TestSeedsTab

`import goggles::generator::testseed;` Works out the generator request for a test plan's text (core/testplan): the
settings (the plan's settings string, else the caller's base settings without the Bunny Hood code patch; then its
preset, [settings] and [forbid]), its [cosmetics] over the game's own, the folder name `GoT_<name>` (or the plan's legacy `GogglesOfTruth_<name>` folder, when only that one exists), the
seed and whether making it again is a rebuild. Touches nothing on disk. Tests: `test/generator/testseed_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `PrepareError{OutOfMemory, InvalidPlan}` | `excuse INVALID_PLAN;` (`problem.message` says why); `generator::check_rebuild`'s `fs::OUT_OF_MEMORY` is passed on |
| `Prepared{plan, request, notes}` | `Prepared{TestPlan plan; generator::Request request; String[] notes}` |
| `Problem{message = ""}` | `Problem{String message}` (zeroed = Zig's `.{}`) |
| `prepare(a, fs, plan_text, base, game_path, out_dir, &problem) PrepareError!Prepared` | `prepare(Allocator, String plan_text, Settings base, String game_path, String out_dir, Problem*) -> Prepared?` (no `fs`) |
| `request.seed = null` (plan without a seed, no earlier folder) | `request.seed` empty (the generator then draws a random one) |
| `request.switch_back_on_folder = null` | a null String |
| `request.cosmetics = <the plan's>` | `request.cosmetics` + `request.has_cosmetics = true` (always: the plan's colors over the game's own, never the window's) |
| private `withoutCodePatchesFromBaseSettings`, `refuse` | `@local` twins |

Memory: as in Zig's arena use, nothing is freed piecewise: pass `tmem` inside a `@pool()` or an arena that outlives the
`Prepared` (and keep `plan_text` alive: the plan and `request.test_plan_text` point into it).

## How cli `test` uses it (cli.zig cmdTest)

```c3
usersettings::Loaded user = usersettings::load(a, &environment);   // the plan's settings stand on the user's own
testseed::Problem problem;
testseed::Prepared? prepared = testseed::prepare(a, text, user.settings, game, out, &problem);
if (catch prepared) { /* "error: <plan path>: <problem.message>" */ }
foreach (note : prepared.notes) /* print the note */;
Result? made = generator::generate(gpa, a, &environment, prepared.request, null, &progress);
```

## Differences from Zig

None in behavior. `Prepared` holds the request by value (its strings point into the allocator and the plan text).

## Parity

The three Zig tests are ported (Bunny Hood speed from the base, the plan's settings / forbid / folder and a refused
setting, a switched-off folder left alone), plus the rebuild notes (same seed, settings and placements: a rebuild with
the folder's seed; other settings: made anew with that seed; another logic version: made anew). The reference's 82 test
plans through `prepare` + `generator::generate` matched the Zig reference's `goggles_cli test` (seed folders, placement
dumps, notes and full logs), each made twice into the same folder (docs/api/generator.md).
