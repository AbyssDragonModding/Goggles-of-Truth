# goggles::platform::elevation (row 104, src/platform/elevation.zig): notes for launcher_flow

Files: `src/platform/elevation.c3` (everything, macOS and Linux runners), `src/platform/elevation_windows.c3`
(ShellExecuteExW "runas", links shell32). `import goggles::platform::elevation;`

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `FolderWriteAccess{writable, needs_administrator, read_only}` | `FolderWriteAccess{WRITABLE, NEEDS_ADMINISTRATOR, READ_ONLY}` |
| `folderWriteAccess(alloc, io, folder) !FolderWriteAccess` | `folder_write_access(folder) -> FolderWriteAccess` (cannot fail) |
| `ElevatedRunResult` union `{finished: u8, declined, unavailable: String}` | `ElevatedRunResult{ElevatedRunOutcome outcome (FINISHED/DECLINED/UNAVAILABLE); char exit_code; DString explanation}` |
| `runWithAdministratorRights(alloc, io, program, args)` | `run_with_administrator_rights(alloc, program, String[] args)` |
| `manualAdministratorCommand(alloc, program, args) String` | `manual_administrator_command(alloc, program, args) -> DString` |
| `windowsParameters`, `macosAdministratorScript`, `manualCommandText` (private) | `windows_parameters`, `macos_administrator_script`, `manual_command_text` (public, for tests) |

Zig's `String` (vendor/string) is `DString`; the caller frees it (`explanation.free()` when UNAVAILABLE).
launcher_flow's `switch (result) { .finished => |code| ..., .declined => ..., .unavailable => |text| ... }` becomes
`switch (result.outcome) { case FINISHED: result.exit_code ...; case DECLINED: ...; case UNAVAILABLE: result.explanation ... }`.
Zig's `error{OutOfMemory}` has no counterpart (C3 allocators stop the program).

## Differences from Zig
- Every text is byte for byte Zig's: `test/platform/elevation_test.c3` checks Zig's three tests and the Windows
  parameters, AppleScript, sudo command and the "password prompt isn't available" text for 7 more programs and
  argument lists against the Zig reference (updater_zig_values.c3, QUOTE_CASES).
- `folder_write_access` on Windows uses CreateFileW, where Zig used NtCreateFile: only ERROR_ACCESS_DENIED asks for
  administrator rights. Win32 also reports a pending delete of the probe file as access denied (Zig retried, then
  said "writable"); the probe is a fresh name, so this can't happen in practice. A probe path Windows can't take
  (not UTF-8) is WRITABLE, as Zig's BadPathName was.
- macOS: osascript's standard input is /dev/null (Zig's `.ignore`); output and error stay the launcher's. Linux:
  pkexec inherits all three. A program that can't be started is UNAVAILABLE with the sudo text, as Zig; a missing
  pkexec may instead show as exit code 127 (the shell's "not found"), which is UNAVAILABLE too.
- A program stopped by a signal is FINISHED with 1, as Zig's `else => .{ .finished = 1 }` (C3's join reports 1).

## Gotchas
- The tests never call `run_with_administrator_rights` (it would show UAC or a password prompt).
