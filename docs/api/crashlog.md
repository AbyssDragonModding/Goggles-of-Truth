# goggles::core::crashlog (row 4): notes for error_log, main/cli and the window threads

Files: `src/core/crashlog.c3` (module `goggles::core::crashlog`) + new `src/platform/crash_hooks.c3`
(`goggles::platform::crash_hooks`, the OS-specific half: Windows unhandled-exception filter, POSIX sigaction).

Zig -> C3 (`import goggles::core::crashlog;`):
- `folder_name` -> `crashlog::FOLDER_NAME` ("crash_logs")
- `install(app_folder, kind, on_report_written)` -> `crashlog::install(String app_folder, String kind, ReportWrittenCallback cb = null)`
  `alias ReportWrittenCallback = fn void(String report_path);`
  **Hooks are installed by `install`** (C3 has no root-file `panic`/`debug.handleSegfault` decls): it swaps
  `builtin::panic` for `crashlog::on_panic` (chaining the previous one) and hooks system crashes. So main/cli just call
  `install` once the app folder is known; nothing to declare in the root file.
- `onPanic` -> `on_panic` (C3 `PanicFn` signature); `onSegfault` -> `on_system_crash(String name, uptr addr, bool addr_known)`.
- `DateTime` -> **`crashlog::UtcDateTime`** (renamed: `std::time` has its own `DateTime`, an import of both is ambiguous).
  `DateTime.fromSeconds(s)` -> `crashlog::date_time_from_seconds(long)`. Fields: ushort year, char month/day/hour/minute/second.
  error_log.zig uses this for its time stamps.
- Extra public helpers (used by tests): `create_report_file(folder, stamp, path_buffer, &report_path) -> File?`,
  `write_report_text(OutStream, CrashDescription, UtcDateTime) -> void?`, `BUILD_MODE_NAME` ("Debug"/"ReleaseSafe"/"ReleaseFast").
- `crash_hooks::SYSTEM_NAME` / `CPU_ARCHITECTURE_NAME` (Zig `@tagName(os.tag)` / `@tagName(cpu.arch)`), `crash_hooks::MAX_PATH_BYTES` (Zig std.fs.max_path_bytes).

Differences from Zig (report text is not parity-checked):
- Windows: unhandled exception filter instead of Zig's vectored handler (no report for exceptions something handles).
- POSIX: no alt signal stack, so a stack overflow there may stop without a report (Zig the same unless signal_stack_size set).
- Stack trace lines are C3's format; panics get an extra `At:       file:line, in function` line.
- After the report the previous handler runs (C3's own printer in debug; the stdlib's Windows filter also prints in release).

C3 gotchas found:
- `fault` is a keyword: `if (catch fault = x)` doesn't parse; use another name.
- `@local` is per module *section*: helpers shared between `module x @feat(WIN32);` sections in one file need `@private`.
- Top-level `@if(env::...)` is deprecated (a note, counts against "zero warnings"): use `@feat(WIN32)`, `@feat(LINUX, DARWIN)`, `@feat(!WIN32 & !LINUX)`.
- `io::bprintf` returns `char[]?`: cast with `(String)`.
- `file::open(path, "wbx")` = exclusive create; an existing file gives `io::ALREADY_EXISTS`.
- Windows backtrace function names are unqualified ("write_report"); Linux/macOS are qualified. Filter frames by file too.
