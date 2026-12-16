# goggles::core::testplan (row 59, src/core/testplan.zig): notes for generator, testseed, teststart, TestSeedsTab

`import goggles::core::testplan;` (imports `formats::toml`, `core::seedinfo`, `core::fs`)

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `file_name_in_seed_folder` | `testplan::FILE_NAME_IN_SEED_FOLDER` ("test_plan.toml") |
| `Age { child, adult }` | `Age { CHILD, ADULT }` |
| `Spawn.position: ?[3]f32` | `bool has_position; float[3] position;` |
| `FlagValue` (tagged union) | `FlagValue { FlagValueKind kind; union { bool boolean; long integer; String enum_value; } }`, kinds `BOOLEAN`, `INTEGER`, `ENUM_VALUE`; Zig `switch (f.value)` -> `switch (f.value.kind)` |
| `FlagSetting`, `QuestStep` | same fields |
| `StartSetup.age: ?Age` | `bool has_age; Age age;` |
| `StartSetup.spawn: ?Spawn` | `bool has_spawn; Spawn spawn;` |
| `StartSetup.time_hour: ?u8` | `bool has_time_hour; char time_hour;` |
| `StartSetup.isEmpty()` | `start.is_empty()` |
| `TestPlan` | same fields; `[]const []const u8` -> `String[]`, `[]const toml.Entry` -> `toml::Entry[]`, placements `TestPlacement[]` |
| `PlanError{OutOfMemory, InvalidPlan}` | `testplan::INVALID_PLAN` (excuse); no OutOfMemory (C3 allocators panic) |
| `Problem{ message }` | `Problem { String message; }` (zeroed = Zig's `.{}`) |
| `parse(a, text, &problem) PlanError!TestPlan` | `testplan::parse(allocator, text, &problem)` -> `TestPlan?` |
| `readFromSeedFolder(a, fs, folder) !?[]const u8` | `testplan::read_from_seed_folder(allocator, folder)` -> `String?`; Zig's null is the fault `testplan::NO_PLAN_IN_SEED_FOLDER` (no file, or a file that can't be read); `fs::OUT_OF_MEMORY` is passed on as Zig did |

Zig `if (plan.start.spawn) |spawn|` -> `if (plan.start.has_spawn) { Spawn spawn = plan.start.spawn; ... }`.
`testplan::parse(...) catch |err| switch (err) { error.InvalidPlan => ... problem.message ... }` ->
`if (catch failure = testplan::parse(...)) { /* failure == testplan::INVALID_PLAN */ ... problem.message ... }`.

## Memory
As in Zig (an arena), nothing is freed piecewise: pass `tmem` inside a `@pool()` (or an arena) and keep the plan's text
alive as long as the plan. Strings point into the text, into the toml document or into the allocator; the problem
message is allocated with the same allocator. `setting_overrides` / `cosmetics_entries` are views into the toml
document's entry lists (allocated with the same allocator), as in Zig.

## Parity
- Every message text is the same as Zig's (`{s}`/`{d}` -> `%s`/`%d`), including the oddities: `[start]age must be a quoted
  text` (no space), and a '|' inside a [forbid] item names the key, not the item.
- Checked against a throwaway Zig harness built from the frozen reference (`testplan-parity-harness.zig` in the shared
  notes folder): all 83 `*.test.toml` plans in the reference's `test_plans/` folder (TEMPLATE plus examples) and 83
  crafted plans reaching every check (63 refusals) dump to the identical text in Zig and C3 (every field, floats as
  bits). `test/core/testplan_zig_values.c3` keeps 7 real plans and the 83 crafted ones with Zig's dumps.
- No differences from Zig known, apart from the types above (optionals as `has_` flags, no OutOfMemory).
