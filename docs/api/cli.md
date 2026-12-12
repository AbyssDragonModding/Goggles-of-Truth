# goggles::cli (row 103, src/cli.zig): goggles_cli, the randomizer without a window

`src/cli.c3` (`module goggles::cli;`) is the command-line tool; `src/platform/executable.c3`
(`goggles::platform::executable`) finds the program's own folder for it. Tests: `test/cli_test.c3`.

## Building and running it

- `c3c build cli` (Debug, `build/debug/goggles_cli`) and `c3c build cli-release` (O3, `build/release/goggles_cli`,
  which `scripts/baseline_diff.py` runs). The targets build the engine's folders (docs/api/engine.md) without Raven;
  the `GOGGLES_CLI` feature turns on `main`, a `@feat` section at the end of src/cli.c3 (as the console launcher's
  `GOGGLES_CONSOLE_LAUNCHER`). The window's program (`c3c build`) and the tests never have that `main`.
- The program's folder (`executable::own_folder_or_current`, "." when the system can't say, as Zig's
  `executableDirPathAlloc catch "."`) is `ProgramEnvironment.app_dir`: user_settings.toml, the file cache (`cache/zs`),
  the Mod Manager's `mods` and `crash_logs` are there.
- `crashlog::install(app_dir, "command-line tool", &print_report_path)` hooks the crash reports (Zig's root `panic`
  and `debug.handleSegfault` declarations).
- On Windows standard error is put in binary mode (`_setmode(2, _O_BINARY)`), so "\n" is written as it is, as Zig did.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `usage` | `cli::USAGE` |
| `CliError{BadArguments, Failed}` | `excuse BAD_ARGUMENTS; excuse FAILED;` |
| `main(init)` | `main(String[])` (feature section) calls `cli::run(Allocator gpa, ProgramEnvironment*, OutStream out, String[] arguments) -> int` |
| `std.debug.print` | `Cli.print(format, ...)`: one write per call to `out` under a mutex (standard error in the program) |
| `Progress.stderrPrinter()` | `Cli.printer()`: the progress lines go to the same `out`, one write per line |
| `@errorName(err)` | `cli::zig_error_name(allocator, fault)`: the fault's name in PascalCase (`error_log::append_zig_error_name`); the faults are named after Zig's errors |
| `optionValue` | `option_value` (`@local`) |
| `std.fmt.parseInt(u32, s, 10)` (icons size) | `cli::parse_zig_u32`: digits, an optional `+` (or `-` before a zero), `_` between digits |
| `cmdGenerate`, `cmdTest`, `cmdTestCatalog`, `cmdCheck`, `cmdScan`, `cmdIcons`, `cmdVanillaTest`, `cmdDumpWorld`, `cmdDumpPlan`, `cmdSelftest`, `cmdCrashTest`, `cmdMods` | `Cli.generate_command`, `test_command`, `test_catalog_command`, `check_command`, `scan_command`, `icons_command`, `vanilla_test_command`, `dump_world_command`, `dump_plan_command`, `selftest_command`, `crash_test_command`, `mods_command` (`void?`) |
| `openWorld(gpa, fs, game, quiet)` | `Cli.open_world(game, quiet) -> World*?` |
| `std.json.fmt(.{ .placement, .hints })` (`--dump-placement`) | `cli::placement_json(allocator, Result*) -> String` (the generator parity harness's writer) |
| `std.json.fmt(rec)` (dump-world) | `append_location_json` (`@local`), Zig's field order, tuples as arrays, nulls as `null` |
| cmdMods' `result` block | `Cli.run_mods_action` |
| `printReportPath` | `cli::print_report_path` |
| `std.heap.ArenaAllocator` per command | a `DynamicArenaAllocator` over the gpa per command |

## For the window (App and its tabs) and the overlay

The window does what these commands do, so they are the shortest examples of the engine's calls:

- a seed: `generate_command` (settings string or user_settings.toml, `--preset`, cosmetics: the user's with
  `--from-user-settings`, the seed's own with `--rebuild`, else the game's: `request.has_cosmetics` false).
- a test seed: `test_command` (testseed::prepare on the user's settings, then generate).
- a rebuild: `generator::check_rebuild` and its three states, as in `generate_command`.
- the Mod Manager: `mods_command` / `run_mods_action` (load, open the game as a `VanillaBase` only for install,
  rescan, deploy and adopt-seed; a game that won't open still lets deploy run).

## Differences from Zig

- `scan`: Zig counted the locations of each kind into a `[7]usize`, but `world.Kind` has nine kinds (shop and fairy
  too): those two wrote past the array and printed whatever was there (the reference printed `shop: 2286859154208`
  for the .nup). C3 counts all nine: `shop: 64`, `fairy: 86` (the nine add up to the 1107 locations). Every other
  line is Zig's.
- `crash-test`: the report is written and its path printed as in Zig; what follows it is C3's own panic text
  (docs/api/crashlog.md).
- Nothing else: every other command's text, exit code and files are Zig's (below).

## Parity (scripts in the shared notes folder: engine-cli-notes.md)

Run against the frozen reference's `zig-out/windows/goggles_cli.exe`, copied to a scratch folder, each side with its
own program folder and an empty `user_settings.toml`, outputs in scratch folders:

- `scripts/baseline_diff.py --cli <C3 release copy>`: the 75 baseline seeds (every file's SHA-256 and the kept files).
- The reference's 82 test plans through `goggles_cli test`, each made twice into the same folder (the second time a
  rebuild): seed folders, placement dumps, the whole text and the exit code.
- 65 cases over every command (`cli-parity.py`; both file caches emptied first, the test plan given a seed): the usage and each argument error, `check` (.nup, romfs, exefs, a
  missing path, a plain file), `scan`, `vanilla-test`, `dump-world` (also into a missing folder), `dump-plan` (also
  with a bad settings string), `selftest`, `icons` (sizes 64, `+3_2`, `-0`, and refused ones), `test-catalog`,
  `generate` (a seed, `--rebuild` of it, `--place` with the Race preset and `--no-cache`, `--from-user-settings`, every refusal), `test` (missing
  and wrong plans), and `mods` (list, check, unknown ids, install of a missing archive, a game that won't open,
  adopt-seed, disable / enable / rename / deploy / rescan / uninstall of the seed): the same text, exit code and files,
  except `scan` above.

Results on 2026-12-12: baseline 75 of 75 identical; test plans 164 of 164 rounds identical; the command cases 63 of 65
identical (the two others are `scan` on the .nup and on the romfs, above). `c3c test` in a clean export: 800 passed.
