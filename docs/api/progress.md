# goggles::core::progress (row 1, commit b0e7260) — how callers translate

- Type `Progress` { void* context; ProgressLineWriter write_fn; char[2048] failure; usz failure_len; }
  `alias ProgressLineWriter = fn void(void* context, String line);`
- Zig `Progress.stderrPrinter()` -> `progress::stderr_printer()`; `Progress.silent()` -> `progress::silent()`.
- Zig `progress.log("{s} ({d})", .{a, b})` -> `progress.log("%s (%d)", a, b)` (C3 printf format, `@format` checked).
- Zig `return progress.fail(error.X, "...", .{...})` -> `return progress.fail(X, "...", ...)~;` (fail returns the `fault`).
- `setFailure` -> `set_failure`; `failureMessage()` -> `failure_message()`.
- Window/UI: build one as `Progress p = { .context = &queue, .write_fn = &queue_line };`.
