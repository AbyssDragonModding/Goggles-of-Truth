# goggles::generator::longshot_vines (row 78, src/generator/longshot_vines.zig): notes for the patches / generator threads

`import goggles::generator::longshot_vines;` The Lake Hylia tree's vines take the Longshot once the Longshot is
owned: the Hookshot-only invisible wall (`FldObj_AirWall_Hookshot`) in Hyrule Field's child and adult stage files
gets its Presence flag changed from `WaterTemple_Room07_00` (the Longshot chest) to `IsGet.Item_Longshot`.
Tests: `test/generator/longshot_vines_test.c3` (and the romfs scenarios in `test/generator/door_test.c3`).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `patch(world, patches, progress) PatchError!usize` | `longshot_vines::patch(World*, PatchSet*, Progress*) -> usz?` (the number of walls changed) |
| `stage_files`, `wall_actor`, `longshot_chest_flag`, `longshot_owned_flag` | `STAGE_FILES_WITH_THE_WALL`, `WALL_ACTOR`, `LONGSHOT_CHEST_FLAG`, `LONGSHOT_OWNED_FLAG` |

A stage file missing from the game is skipped; one without the wall gets a `note: no Longshot wall ...` line and is
not emitted. Faults: `bytes::INVALID_DATA` when a stage file isn't a BYML dictionary with an `Actors` array (Zig
turned every load error into InvalidData; so does C3), and the read's faults. A file emitted before a later file
fails stays emitted (as in Zig).

## Differences from Zig

- None. The emitted files' SHA-256 for the romfs are pinned in `longshot_vines_test.c3`; the door thread's scenario
  test also covers a second run, a stage file without `Actors` and one without the wall, line for line against Zig.

## New in 0.9.0: the Water Temple gate's switch

`longshot_vines::open_water_temple_gate_switch(World*, PatchSet*, Progress*) -> usz?` does the same to the
invisible wall on the Water Temple gate's hookshot switch at the bottom of Lake Hylia (`FldObj_AirWall_All`, both
stage files): its Presence flag goes from `SageOfWater_IsAfter_Step03_Exp` (the Water Temple quest past the Ice
Cavern step) to `IsGet.Armor_Adult_HeavyBoot` (the Iron Boots owned). Both share `point_walls_at_owned_flag`.
Run right after `patch` in the same step. Test: `the_water_temple_gate_switch_wall_reads_the_iron_boots_flag`.
