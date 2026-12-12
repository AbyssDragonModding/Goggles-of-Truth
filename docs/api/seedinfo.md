# goggles::core::seedinfo (row 24): notes for saves, fill, testplan, generator, testseed, engine threads

`import goggles::core::seedinfo;` (no project imports)

Zig -> C3 names:
- `SeedInfo` -> `SeedInfo { String release; String logic_version; String seed; String settings_string; String test_placements; }`
  - field `placement_version` -> `logic_version` (AGENTS.md rule). The FILE line is still `Placement version: ...`:
    whoever writes settings.txt (generator.zig) must keep that exact label, or old/new folders stop matching.
  - `test_placements` has no default in C3: set it to "" in designated inits.
  - `samePlacements(other)` -> `has_same_placements(other)`.
- `TestPlacement { String location; String item; }` (same fields).
- `error.InvalidTestPlacement` -> `seedinfo::INVALID_TEST_PLACEMENT` (excuse). `error.OutOfMemory` dropped (C3 allocators panic).
- `parseTestPlacement(text)` -> `parse_test_placement(text)` returns `TestPlacement?`; views into `text`.
- `formatTestPlacements(allocator, placements)` -> `format_test_placements(allocator, placements)` returns an owned
  `String` (free with `str.free(allocator)`); "" for none (still allocated).
- `parseTestPlacements(allocator, text)` -> `parse_test_placements(allocator, text)` returns `TestPlacement[]?`;
  the array is owned (`mem::free(array)` / `allocator::free(allocator, array)`), its strings view `text`.
  Difference: on a bad part Zig leaked the partial list into the arena; C3 allocates nothing for the caller then.
- `parseSettingsText(text) ?SeedInfo` -> `parse_settings_text(text)` returns `SeedInfo?`; Zig's null is the fault
  `seedinfo::NOT_A_SETTINGS_FILE`. Use `if (try info = seedinfo::parse_settings_text(text))` where Zig did `if (... ) |info|`.
  All strings view `text`: keep the file text alive as long as the SeedInfo.

Parity checked: the 75 baseline settings.txt files parse to identical fields in Zig 0.8.9 and C3; extra edge cases
(trimming, blank values, last line wins, no trailing newline, blank `;` parts) were confirmed against the Zig code.
