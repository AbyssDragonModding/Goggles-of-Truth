# goggles::launcher (row 107, src/launcher.zig): the console launcher

File: `src/launcher.c3`. The program `goggles_launcher` for the command-line only releases (ARM Windows and Linux,
where Raven has no library): launcher_flow's steps as console lines. The releases with a window get the splash
launcher (launcher_window, row 110) instead; which one a release ships is the release build's choice, as in build.zig.

## Building
`project.json` has two targets for it: `c3c build launcher-console` (Debug, `build/debug/goggles_launcher[.exe]`) and
`c3c build launcher-console-release` (O3, `build/release/`). (They were `launcher` / `launcher-release` until the
splash launcher, row 110, took those names, as Zig's `zig build launcher` builds the splash launcher wherever Raven
has a library.) Their `sources-override` takes only what the launcher needs (core, formats, game, logic, platform,
settings, version.c3 and the launcher files: no Raven, no generator/ui/overlay, not src/main.c3) and
`dependencies-override` drops Raven. The feature `GOGGLES_CONSOLE_LAUNCHER` turns on `main` (a `@feat` section at the
end of launcher.c3), so the randomizer's program and `c3c test` never have a second `main`. A new folder the
launcher comes to need must be added to both lists.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `ConsoleStatus{writer, last_tenth}`, `.reporter()` | `ConsoleStatus{OutStream out; ulong last_tenth}`, `.reporter()` |
| `main(init) u8` | `main` (feature only) -> `run_console_launcher(String[] all_arguments, OutStream out) -> char` |
| `std.process.executablePathAlloc` | `own_executable_path(Allocator) -> String?` (Windows GetModuleFileNameW as WTF-8, Linux /proc/self/exe, macOS _NSGetExecutablePath + realpath) |
| `waitBeforeClosing` | `wait_before_closing` (private) |

## Differences from Zig
- Zig wrote to standard output through its own buffered writer; C3 writes through the C library and flushes after
  each line, as Zig did. On Windows `main` puts standard output in binary mode, so lines end in "\n" as Zig's did
  (the C library would write "\r\n").
- "Is standard input a console" on Windows is GetConsoleMode (Zig also counted an MSYS/Cygwin terminal pipe as one).
- Waiting for Enter reads byte by byte up to 256 bytes (Zig: `takeDelimiter('\n')` on a 256-byte buffer, its error
  ignored, which also ends the wait after a longer line).
- Zig's "couldn't read the arguments" exit 1 has no counterpart (C3 hands `main` its arguments).
- The download line's `received * 10` wraps past 2^64 where Zig's Debug build stopped (a 1.8 EB download).

## Parity
`test/launcher_test.c3`: the console lines of a whole `--simulate` (pauses left out) and of a wrong option, against
what the Zig reference's own goggles_launcher printed (built from launcher.zig with Zig 0.17.1); the download lines;
the launcher's own path. By hand, the C3 `build/debug/goggles_launcher.exe` and the Zig one printed the same bytes and
exit codes for `--fast`, `--pretend-version`, `--pretend-version old`, `--check-only --nope`, `--simulate` and
`--simulate --no-launch --pretend-version 1.2.3-rc.1+b` (none of them reach the network).
