# goggles::launcher_flow (row 105, src/launcher_flow.zig): notes for the launcher front-ends

Files (one module, `import goggles::launcher_flow;`): `src/launcher_flow.c3` (options, phases, the update, the window
start), `src/launcher_flow_start_windows.c3` / `src/launcher_flow_start_posix.c3` (starting the window in its folder).
Used by `src/launcher.c3` (the console launcher) and later the splash launcher (launcher_window, row 110).

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `InstallOnlyExitCode{installed = 0, failed = 1, nothing_newer = 3}` | `InstallOnlyExitCode{INSTALLED, FAILED, NOTHING_NEWER}`, the number is `.exit_code` |
| `LaunchOptions` (+ `installedVersion`, `startsWindow`) | `LaunchOptions` (+ `installed_version()`, `starts_window()`); `pretend_version` is a view of the argument |
| `ParseError{UnknownOption, MissingValue, NotAVersion}` | faults `UNKNOWN_OPTION`, `MISSING_VALUE`, `NOT_A_VERSION`; `parse_fault_zig_name(fault)` gives Zig's name |
| `usage` | `USAGE` |
| `parseLaunchOptions(args) ParseError!LaunchOptions` | `parse_launch_options(String[] args) -> LaunchOptions?` |
| `Phase` (.checking ...) | `Phase` (CHECKING ...) |
| `StatusReporter{context, report_phase, report_download}` | same fields (`PhaseReporter`, `DownloadReporter`) |
| `status.phase(.x, "{s} ...", .{a})` | `status.phase(X, "%s ...", a)` (formatted in `@pool`; the line lives for the call) |
| `StatusReporter.updaterLine`, `.downloadBytes` (private) | `report_updater_line`, `report_download_bytes` (public, context = `StatusReporter*`) |
| `UpdateOutcome{install_only_exit_code, needs_attention}` | same |
| `runUpdate(gpa, io, status, options, launcher_path, app_folder)` | `run_update(allocator, status, options, launcher_path, app_folder)` |
| `startWindow(arena, io, status, app_folder) bool` | `start_window(allocator, status, app_folder) -> bool` |
| `debug_build` | `DEBUG_BUILD` (`c3c build`: safe and O0) |

## Fakes for tests (C3 only)
`run_update_using(allocator, status, options, launcher_path, app_folder, LauncherSystem)` and
`start_window_using(allocator, status, app_folder, WindowCommandMaker, ProgramStarter)` take the system calls as
function pointers: `LauncherSystem{find_release, download_and_install, folder_write_access,
run_with_administrator_rights, undo_interrupted_install, remove_leftovers, pause_milliseconds, start_program,
is_debug_build}`. `real_launcher_system()` gives the real ones (updater, elevation, a thread sleep,
`start_program_in_folder`, `DEBUG_BUILD`). `ProgramStarter` returns "" when the program started, else Zig's error name.

## Allocation
`allocator` holds the release (and the administrator prompt's explanation) while the flow runs; everything is given
back before `run_update` returns. Not `tmem`: the updater works inside its own `@pool`.

## Differences from Zig
- Zig's "Out of memory." line (the administrator arguments or result couldn't be allocated) and the OutOfMemory
  branches have no counterpart: C3's allocators stop the program.
- Starting the window: C3's `process::spawn` can't set a working folder, so `start_program_in_folder` calls
  CreateProcessW (Windows) or posix_spawnp with `posix_spawn_file_actions_addchdir_np` (Linux, macOS) itself, with the
  null device as input and output and the launcher's folder as the working folder, as Zig's spawn. The failure names
  are Zig's (CreateProcessW's errors, execve's errnos). On Linux/macOS a failed chdir and a failed exec come back as
  one errno, so they share the exec names (Zig named ELOOP "SymLinkLoop" for the chdir, "FileSystem" for the exec).
  Windows' command line quotes a part that has a space or a tab (the window's command is one path).
  Needs glibc 2.29+ / macOS 10.15+ (addchdir_np).
- `--simulate` with a patch number of 2^64 - 1: the next version wraps to 0 (Zig's Debug build stopped).

## Parity
`test/launcher_flow_test.c3`: Zig's two tests; then `test/launcher_flow_zig_values.c3`, written by the Zig
reference's own launcher_flow.zig (only `debug_build` read from the fake) run against fake updater/elevation modules
(harness `launcher_flow-parity-harness.zig`, `launcher_flow-parity-fake-updater.zig`,
`launcher_flow-parity-fake-elevation.zig` in the session notes): the options of 21 argument lists, 336 updates (every
check result, install result, folder access and administrator answer, six option sets, with and without an
interrupted update and the debug guard, a 1500-byte explanation cut at 1024 bytes mid-UTF-8), three simulations and
five window starts (no window, missing program, Windows' hostname.exe started for real, a text file named .exe, a
missing working folder): identical. Nothing touches the network, replaces a program or shows the administrator prompt.

## Gotchas
- `PhaseReporter`'s line is only valid during the call (it is in the flow's `@pool`): copy what you keep.
- Reporters are called from the thread running the flow, some from inside the updater's `@pool`.
