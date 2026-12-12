# goggles::generator::npcrewards (row 83, src/generator/npcrewards.zig): notes for patches

`import goggles::generator::npcrewards;` Character gifts and minigames show and name the item they really give: the
gift scenes' reward actors are renamed to the placed item's model, the Deku Tree's "important item" display becomes
the normal item window, and the reward lines name the item ("the {item}") in every language archive. The tables are
in `npc_tables` (`docs/api/npc_tables.md`). Tests: `test/generator/npcrewards_test.c3` (and the seed runs in
`test/generator/progressive_pickups_test.c3`).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `Display{location, flow, actor, shows_important_item_display = false}` | `Display` (same fields; `false` when left out of a literal) |
| `Line{location, file, label, old, new}` | `Line` (same fields) |
| `Changed{location, item}`, `BuiltProp{item, actor}` | same |
| `changedLocations(allocator, plan, placed: []const ?ItemId) ![]Changed` | `changed_locations(Allocator, Plan*, ItemId[]) -> Changed[]` (`fill::NO_ITEM` for null; no fault: Zig's only one was OutOfMemory) |
| `builtPropItemBase(key) ?[]const u8` | `built_prop_item_base(String) -> String` (a null String for none; a view into the key or the chain's tier key) |
| `swapModels(world, patches, changed, built_props, progress) PatchError!usize` | `swap_models(World*, PatchSet*, Changed[], BuiltProp[], Progress*) -> usz?` |
| `useItemWindowForKeptImportantDisplays(world, patches, changed, progress)` | `use_item_window_for_kept_important_displays(...) -> usz?` |
| `writeText(world, patches, changed, progress) PatchError!usize` | `write_text(World*, PatchSet*, Changed[], Progress*) -> usz?` |
| the private helpers (`visibleLen`, `wrap`, `newLine`, `takenBy`, ...) | `@local` twins (`new_line` gives `evfl::NOT_FOUND` for Zig's null) |

## How patches calls it (patches.zig, as in Zig)

1. `Changed[] changed = npcrewards::changed_locations(a, plan, placed);` (generation arena: used by both steps below).
2. For each: `String base = npcrewards::built_prop_item_base(world.items.name(gift.item));` if `base.ptr`,
   `cloner.chest_display_actor(base)!` and, when that isn't null, push `{ gift.item, actor }` to the built props
   (before `cloner.finish()`).
3. When the start's medallions menu shares the Deku Tree's line: `use_item_window_for_kept_important_displays`.
4. When `changed.len > 0`: `swap_models(...)`, then `write_text(...)`. Zig maps their `NotAsExpected` / `InvalidData`
   to a warning line: `if (catch failure = ...) { if (failure == patchset::NOT_AS_EXPECTED || failure ==
   bytes::INVALID_DATA) progress.log(...); else return failure~; }`.

Faults: `patchset::NOT_AS_EXPECTED` with Zig's messages ("<flow> has no flowchart", "no actor for <item>", "no event
actor for <item>", "<flow>: expected one <actor> actor, found <n>", "<flow>: expected one
EventOpenPerformanceImportantMenu, found <n>"), the reads' `world::GAME_FILES` / `bytes::INVALID_DATA`, and
`progressive_flows::branch_event`'s. Memory: the step's scratch (`patches.allocator`); `write_text` reads and rebuilds
one language archive at a time in a `patches.file_arena()`.

## Differences from Zig

- **None in the bytes or the log.** A throwaway Zig program built from the frozen sources (`gift-parity-harness.zig`
  in the thread's notes) and its C3 copy gave byte-identical output:
  - on all 75 baseline seeds' fill results (keyitems, the stand-ins, then these steps on one patch set; 1352 changed
    gifts): 220198 bytes;
  - on hand-made scenarios: every gift location given each of ten items (progressive lines, both Ocarinas with their
    chest display props, the Weird Egg handed out as the Cucco, junk), nothing changed, a mixed list with an unknown
    location, and the failures (an item without an actor, a scene changed twice, the display replaced twice).
  The gift scenarios (34689 bytes) are pinned in `npcrewards_test`, three seeds in `progressive_pickups_test`.
- The tables' byte fragments are pinned against the bytes decoded from `npc_tables.zig` (`the_tables_are_zigs_bytes`).
- Zig's `std.mem.count` / `replaceOwned` / `lastIndexOf` / `indexOfPos` are small local helpers with the same results.
