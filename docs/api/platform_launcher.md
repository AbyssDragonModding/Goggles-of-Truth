# goggles::platform::launcher (row 28, src/platform/launcher.zig): Launch Game

Files: `src/platform/launcher.c3` (the plan, the overlay's environment), `src/platform/launcher_start_windows.c3`
(CreateProcessW) and `src/platform/launcher_start_posix.c3` (posix_spawnp), all module
`goggles::platform::launcher`. Not the console launcher program (`src/launcher.c3`, module `goggles::launcher`,
docs/api/launcher.md). `import goggles::platform::launcher;` Cycle group B with overlayinstall
(docs/api/overlayinstall.md).

## Memory
As in Zig (arena use): everything returned is allocated with the `allocator` given and nothing is freed piecewise. Pass
`tmem` inside a `@pool()`, or an arena. Out of memory panics, so `error{OutOfMemory}!` results are plain values.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `LaunchPaths{longshot, emulator, emulator_game}` | `LaunchPaths{...}` same fields (zero = "") |
| `LaunchKind` (= `saves.TargetKind`) | `alias LaunchKind = TargetKind` (LONGSHOT, LONGSHOT_NIGHTLY, TRIFORCE, EMULATOR; `.label()`) |
| `LaunchPlan{kind, argv, working_dir, program, note, profile_folder}` | `LaunchPlan{...}` same fields, `argv` is `String[]` |
| `PlanResult` union `.ready` / `.problem` | `PlanResult{PlanOutcome outcome (READY/PROBLEM); LaunchPlan ready; String problem}` |
| `planLaunch(a, env, out_dir, paths)` | `plan_launch(allocator, &environment, out_dir, paths) -> PlanResult` |
| `LaunchError.LaunchFailed`, `launch(env, plan)` | fault `LAUNCH_FAILED`, `launch(&environment, plan) -> void?` |
| `overlayEnvironment(a, env, plan) ?*const Environ.Map` | `overlay_environment(allocator, &environment, plan) -> EnvironmentVariables*?` (fault `NO_OVERLAY_ENVIRONMENT` = Zig null) |
| `EmulatorMatch`, `emulatorFamily` (private) | `EmulatorMatch{family, main_program}`, `emulator_family(allocator, name) -> EmulatorMatch?` (public, for tests; fault `NOT_AN_EMULATOR_PROGRAM`) |
| `longshot_programs`, `longshot_launcher_programs`, `triforce_programs` (private) | `longshot_programs()`, `longshot_launcher_programs()`, `triforce_programs()` (public, this system's list) |
| other private helpers | `@local` (`find_program_in`, `find_emulator_in`, `program_from_setting`, `find_longshot_launcher`, ...) |
| std's `argvToCommandLineWindows` | `windows_command_line(String[]) -> String?` (Windows only, public for tests; in tmem) |

Zig's `env.fs` is gone (fs functions are called directly); `installedProfileOverlayFolder` no longer takes `env`.

## Differences from Zig
- Starting the program: C3's process::spawn has no working folder or environment, so the per-system files do it as
  Zig's std did (null device on 0/1/2, working folder, handles inherited, not waited for). Windows: the command line
  is a port of Zig's argvToCommandLineWindows (Zig std's own test cases pass); a program path that isn't absolute is
  taken from the working folder, as Zig did. Zig also tried each PATHEXT extension and ran .bat/.cmd through cmd.exe;
  here CreateProcessW gets the path as it is. POSIX: posix_spawnp searches this process's PATH (Zig: the PATH of the
  environment handed over).
- The environment handed to the game (only when the overlay needs one): `EnvironmentVariables` keeps names in upper
  case on Windows and has no order, so the child's block has the same variables and values but names like `PATH`
  where Zig kept `Path`, sorted by name where Zig kept the parent's order. Windows looks names up ignoring case.
  Checked: a real start of cmd.exe by Zig's `launch` and this one, same plan, printed the same variables, values and
  working folder, differing only in that order and case.
- `overlay_environment` copies the variables by reading `environment.variables.value_by_lookup_name` (env.c3 has no
  clone); the copy is in `allocator`.

## Parity
- `test/platform/launcher_test.c3`: the 3 Zig tests (same cases; the linked-save test makes a junction with
  `mklink /J`, no admin rights), Zig std's argvToCommandLineWindows cases, and a real start of the system's shell
  (cmd.exe / /bin/sh, in a scratch folder) checking the working folder and the overlay variables it was given.
- A throwaway harness ran the frozen Zig and this port over one fake tree (spaces in paths, a junction): 33 plans
  (Longshot set/unset/quoted/missing paths and the note, emulators portable/helpers-only/fallback/Ryujinx/missing
  game, Nightly through the install folder, a file, a quoted path, the stable-saves blocker, Triforce, plain/empty
  folders), overlay environments (lists already holding the entry, in other case, empty lists), and every text,
  emulator family and Flatpak check: identical transcripts. Harness: `launcher-overlayinstall-parity-*` in the
  session notes folder.
- The Linux and macOS branches are compiled (`c3c build/test -C --target linux-x64 / macos-x64`), not run.
