# goggles::launcher_splash_model (row 106, src/launcher_splash_model.zig): notes for the launcher window

File: `src/launcher_splash_model.c3`, `import goggles::launcher_splash_model;` (pure: no Raven, no files). The
launcher window (row 110) keeps a `SplashModel`, posts `SplashMessage`s from the flow's worker thread and runs them
through `update_splash` on the UI thread.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `SplashText = FixedString(320)` | `SplashText{char[320] bytes; usz length}`, `.str_view()` |
| `SplashText.fromTruncate(s)` | `splash_text(s)` (cut at 320 bytes, never inside a UTF-8 character) |
| `SplashText.init()` | `{}` |
| `SplashModel{}` (field defaults) | `initial_splash_model()` (CHECKING, "Starting...") |
| `SplashMessage` union `{phase_changed, download_advanced, flow_finished}` | struct `SplashMessage` with `kind`; make it with `phase_changed(phase, String line)`, `download_advanced(received, total)`, `flow_finished(exit_code, needs_attention)` |
| `close_delay_normal_seconds`, `close_delay_problem_seconds` | `CLOSE_DELAY_NORMAL_SECONDS`, `CLOSE_DELAY_PROBLEM_SECONDS` |
| `updateSplash(model, message)` | `update_splash(model, message)` |

`phase_changed` takes the flow's line as a `String` and cuts it as Zig's caller did (`SplashText.fromTruncate(line)`),
so a message holds its own copy and can cross threads.

## Zig's float printing
The detail line is Zig's `"{d:.1} MB of {d:.1} MB ({d}%)"`. Zig's `{d:.1}` rounds the shortest round-trip digits
half-up at one digit, not the exact value as C's `%.1f` does (1.25 MB is "1.3 MB", printf says "1.2"):
`append_zig_f64_decimal(DString*, double, int precision)` (public; precision -1 = `{d}`), the f64 twin of
overlay_settings' `append_zig_f32_decimal`. The percentage is `@round` (half away from zero), as `math::round`.

## Differences from Zig
None in behaviour or text. (A detail line longer than 320 bytes is empty, as Zig's `fmt ... catch init()`; the
numbers can't make one that long.)

## Parity
`test/launcher_splash_model_test.c3`: Zig's two tests; then `test/launcher_splash_model_zig_values.c3`, printed by the
Zig reference (harness `launcher_flow-parity-harness.zig` in the session notes): the first model, 2028 downloads (every
1/16 MB of 25 MB, sizes without a total, chosen ties and edges, 1500 pseudo-random pairs up to 2^64 - 1), every phase
with seven lines (a 400-byte line cut at 320 without splitting a character, an empty line, one starting with "é"),
the end with four exit codes, and `{d:.1}` of 25 chosen doubles: every field identical (floats bit for bit).
