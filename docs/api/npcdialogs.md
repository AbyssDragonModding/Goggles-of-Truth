# goggles::generator::npcdialogs (row 81, src/generator/npcdialogs.zig): notes for patches

`import goggles::generator::npcdialogs;` Skip NPC Dialogs: the HaveTalked_Special flags whose long talks only talk,
set on a new save. Tests: `test/generator/npcdialogs_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `heardFlags(allocator, world) PatchError![]const []const u8` | `heard_flags(Allocator, World*) -> String[]?` |
| `changes(allocator, world, flags) PatchError![]const gamedata.Change` | `changes(Allocator, World*, String[]) -> Change[]?` |
| `judgeFlow` (private) | `judge_flow(Allocator, Flowchart*, Verdicts*)` (public, for the tests) |
| `std.StringHashMap(bool)` | `Verdicts` (`HashMap{String, bool}`) |
| `case_not_heard` | `CASE_NOT_HEARD` (1) |
| `onlyTalks` | `@local` twin |

What it does, as in Zig:

- `heard_flags` reads every `Event/EventFlow/Npc_*.bfevfl.zs` (a flow that doesn't read is skipped), judges each
  `GameDataActor.EventQueryIsGameDataBool` switch on a `HaveTalked_Special.` flag from its case 1, and returns the
  flags all of whose branches only talk, sorted by their bytes. Faults: `world::GAME_FILES` (no flow folder, a flow
  that can't be read), `bytes::INVALID_DATA` (a flow that doesn't decompress).
- `changes`: `gamedata::bool_change(flag)` (true) for each flag the save data has as a Bool
  (`gamedata::probe_of(world)`); the probe's faults pass through.
- Memory: pass an arena (or `tmem` in a `@pool()`); the flags point into it.

## Differences from Zig

- **None in the result.** A throwaway Zig program built from the frozen sources listed the romfs's 243 heard flags and
  their changes (plus a flag the save data lacks and an Int): its 34299-byte output is pinned in the romfs test.
- The flags are sorted with `sort::quicksort` on a byte comparison (each flag appears once, so stability doesn't
  matter).
