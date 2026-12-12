# goggles::core::error_log (row 6): notes for ErrorBox, App, main/cli threads

File: `src/core/error_log.c3` (module `goggles::core::error_log`). `import goggles::core::error_log;`

Zig -> C3:
- `folder_name` / `file_name` -> `error_log::FOLDER_NAME` ("logs") / `error_log::FILE_NAME` ("goggles_error_log.txt").
- `logFilePath(alloc, app_folder) !String` -> `log_file_path(Allocator, String app_folder) -> String`
  (owned by the allocator; cannot fail). `<app_folder><sep>logs<sep>goggles_error_log.txt`, sep = `host::NATIVE_PATH_SEPARATOR`.
- `formatLogEntry(alloc, stamp, context) !String` -> `format_log_entry(Allocator, UtcDateTime, ErrorContext) -> DString`
  (free with `.free()`). Stamp type is `crashlog::UtcDateTime` (Zig `crashlog.DateTime`).
- `appendEntry(alloc, io, app_folder, context) bool` -> `append_entry(Allocator, String app_folder, ErrorContext) -> bool`
  (no `io`). Makes `logs/` (fs::make_path), opens the log for appending, writes the entry. False on any failure; the
  reason is dropped, as in Zig. The allocator is only used inside the call (all freed before it returns).
- New, public for tests/ErrorBox: `append_zig_error_name(DString*, fault)`.

Text parity (checked against the Zig 0.8.9 reference with a throwaway Zig program: 7 crafted entries, the log path, and
a two-entry appended file; harness `error_log-parity-harness.zig` in the session notes folder, run with
`zig test --test-filter harness --dep string -Mroot=src/harness.zig -Mstring=<ref>/vendor/string/src/root.zig`
from a scratch copy of version.zig + core/{error_log,crashlog,error_context}.zig):
- Error name: Zig `@errorName` -> the fault's short name in PascalCase (`io::FILE_NOT_FOUND` -> "FileNotFound",
  `NOT_A_GAME` -> "NotAGame"). Matches Zig whenever the fault is named after the Zig error in UPPER_SNAKE
  (the docs/api/error_messages.md rule). C3-only std faults come out as e.g. "NoPermission".
- Only difference: the place is ErrorContext's `file`, the bare file name ("app.c3"), not Zig's root-relative path
  ("ui/App.zig") (see docs/api/error_context.md).
- Version is `version::RELEASE_VERSION` (Zig `version.version`), time stamp UTC from `time::now()` truncated to seconds.
