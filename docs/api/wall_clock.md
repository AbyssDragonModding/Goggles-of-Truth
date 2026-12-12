# goggles::platform::wall_clock (no Zig file of its own): notes for overlay, checklist, ui, and anything watching saves

File: `src/platform/wall_clock.c3`. `import goggles::platform::wall_clock;` The wall clock as precise as the operating
system keeps it. Zig called `Io.Timestamp.now(.real)` where it needed this (the save watchers' callers and tests);
C3's `time::now()` is not the same on Windows, so the precise read lives here, in a platform module (AGENTS.md: OS
code stays in the platform area).

## Names
| Zig | C3 |
|---|---|
| `Io.Timestamp.now(io, .real).nanoseconds` (an `i96`) | `wall_clock::now_nanoseconds() -> int128` (nanoseconds since 1970-01-01 UTC; cannot fail) |

## How it reads the clock
- Windows: `GetSystemTimePreciseAsFileTime`, turned into nanoseconds since 1970 with
  `native_files::nanoseconds_from_file_time` (the same conversion as the file times `goggles::core::fs` reports).
- Linux and macOS: `clock_gettime(CLOCK_REALTIME)`.

## Gotchas
- **Use it for every `now_nanoseconds` handed to `gamesave::SaveWatcher.look` and `hardcoresaves::DeathWatcher.look`.**
  `time::now()` reads `GetSystemTimeAsFileTime` on Windows, which only moves with the system tick (up to ~16 ms
  behind), so a save written a moment ago looks newer than the clock and is read one look late.
- It is the wall clock: it can jump when the user or the system sets the time. Don't use it to time how long
  something took (use `std::time::clock` for that).
