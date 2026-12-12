# goggles::core::error_messages (row 7): notes for error_box / settings / any module raising player-facing faults

Zig -> C3 names (`import goggles::core::error_messages;`):
- `PlainErrorMessage { what_happened, what_to_try }` -> same struct, fields are `String`.
- `plainMessageFor(err: anyerror)` -> `error_messages::plain_message_for(fault err)`.
  New: `plain_message_for_error_name(String)` for code that only kept the name.
- `errorFromName(ErrorSet, name) ?anyerror` -> `fault_from_name(fault[] known_faults, String name) -> fault?`
  (pass the set's faults as a list, e.g. `{ fs::NOT_FOUND, fs::ACCESS_DENIED }`); unknown name -> `NO_FAULT_WITH_THAT_NAME~`.
- Message constants are public: `OUT_OF_MEMORY_MESSAGE`, `FILE_MISSING_MESSAGE`, ..., `UNKNOWN_ERROR_MESSAGE`
  (Zig `out_of_memory` -> `OUT_OF_MEMORY_MESSAGE`; `saves_failed` -> `SAVES_FAILED_MESSAGE`, etc.).

How matching works (IMPORTANT for every later thread defining an `excuse`):
- Zig errors were global names, so the switch matched an error from any module. C3 matches by the fault's
  short name (`fault.short_name()`, e.g. `io::FILE_NOT_FOUND` -> "FILE_NOT_FOUND").
- So name your faults as the Zig error name in UPPER_SNAKE: Zig `error.NotAGame` -> `excuse NOT_A_GAME;`,
  `error.GameProgramNotFound` -> `GAME_PROGRAM_NOT_FOUND`, `error.IoFailed` -> `IO_FAILED`. Then the error box shows
  the same explanation as Zig with no extra wiring. Full list of 77 names: the table in test/core/error_messages_test.c3.
- A few C3 std faults are mapped to their Zig std equivalent too: io::NO_PERMISSION/BUSY/READ_ONLY -> access denied,
  io::FILE_NOT_DIR/PATH_COULD_NOT_BE_FOUND -> file missing, io::OUT_OF_SPACE -> disk full, io::INCOMPLETE_WRITE/
  GENERAL_ERROR/UNKNOWN_ERROR -> disk read failed, io::TOO_MANY_DESCRIPTORS -> process failed. mem::OUT_OF_MEMORY,
  io::FILE_NOT_FOUND, io::NAME_TOO_LONG, io::ALREADY_EXISTS match by name already.
- Watch for name clashes: any module's fault named e.g. `TRUNCATED` or `CORRUPT` gets the "game files" explanation.
