# goggles::core::error_context (row 5) — notes for error_log, ErrorBox, App, main threads

`import goggles::core::error_context;`

- Zig `ErrorContext` -> C3 struct `ErrorContext { fault failure; String file; uint line; String component; String detail; }`
  - field `err` (anyerror) is renamed `failure` (type `fault`). `detail` defaults to "" (set it in designated inits too).
  - None of the strings are owned (same as Zig).
- `ErrorContext.make(err, "X", @src())` -> `error_context::make(SOME_FAULT, "X")` — a macro; `$$FILE`/`$$LINE` inside a
  macro are the CALLER's (checked on c3c 0.8.6), so no `@src()` argument.
- `.withDetail(d)` -> `.with_detail(d)` (returns a copy).
- `@errorName(context.err)` -> print the fault with `%s`: gives the qualified name, e.g. `io::FILE_NOT_FOUND`
  (Zig gave `FileNotFound`). If error-log/ErrorBox text must match Zig, decide a mapping there.
- DIFFERENCE: `file` is the bare file name (`app.c3`), not Zig's root-relative path (`ui/App.zig`): `$$FILEPATH` is
  absolute and would put the build machine's folders (user name) into binaries.
- Literal contexts in tests: `ErrorContext c = { .failure = io::FILE_NOT_FOUND, .file = "ui/App.zig", .line = 1516, .component = "Seed generation", .detail = "" };`
