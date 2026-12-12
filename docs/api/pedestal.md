# goggles::generator::pedestal (row 85, src/generator/pedestal.zig): notes for patches and teststart

`import goggles::generator::pedestal;` Every seed: the adult Master Sword pedestal works from Link's first trip to
adult on (its logic module waits for AllSage_IsAfter_Ready_Exp instead of the Forest Temple), Sheik and her two
anchors move to the pedestal room's doorway, and the age change (ReplaceEquipmentForEraChange) fills child Link's
sword slot with the Kokiri Sword only when he owns it. Tests: `test/generator/pedestal_test.c3` (the Zig test) and
`test/generator/pedestal_basebags_parity_test.c3` (romfs scenarios, shared with basebags).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `patchAdultPedestal(world, patches, progress) PatchError!bool` | `patch_adult_pedestal(World*, PatchSet*, Progress*) -> bool?` |
| `askBeforeKokiriSwordFill(a, data, progress)` (private) | `ask_before_kokiri_sword_fill(Allocator, char[] data, Progress*) -> char[]?` (public, for the tests) |
| `patchKokiriSwordFill`, `moveSheikAside`, `redirect` (private) | `patch_kokiri_sword_fill`, `move_sheik_aside`, `redirect_links` (`@local`) |
| `MovedActor{hash, gyaml}`, `sheik_and_anchors` | `MovedActor{actor_hash, actor_type}`, `SHEIK_AND_ANCHORS` |
| `sheik_new_spot` (`[3]f64`) | `SHEIK_NEW_SPOT` (`double[3]`, written as BYML `float` with `(float)`, as Zig's `@floatCast`) |
| `pedestal_logic`, `temple_placement`, `era_change_flow`, ... | `PEDESTAL_LOGIC_PATH`, `TEMPLE_PLACEMENT_PATH`, `ERA_CHANGE_FLOW_PATH`, `ERA_CHANGE_FLOWCHART`, `KOKIRI_SWORD`, `OTHER_AGE_WEAPON_SLOT`, `KOKIRI_SWORD_CHECK_EVENT`, `CASE_OWNED`, `CASE_NOT_OWNED` |

`patch_adult_pedestal` returns false (after a `warning: ...` line on the Progress, Zig's texts) for each edit that
doesn't match this game, and still tries the others; true when all three were made. Faults: `bytes::INVALID_DATA` when
the temple's stage file isn't a BYML dictionary with an Actors array (or `ainb` refuses the logic module), and what
`patches.read` / `emit` return. A refusal of the era-change flow (`patchset::NOT_AS_EXPECTED`) becomes a warning that
quotes the failure message: `the Kokiri Sword check is already there`, `the Kokiri Sword is never put in
PlayerStatus.AnotherEraEquipWeapon`, `... more than once`, `nothing leads to the Kokiri Sword's fill`, `an entry
starts at the Kokiri Sword's fill`, plus the `flows` helpers' messages.

A second run on its own output: the logic module finds 0 matches (warning), Sheik is moved again (same bytes), the
flow refuses (warning): result false, files unchanged.

## Differences from Zig

- **None in the bytes or the lines.** A throwaway Zig program built from the frozen source (the harness
  `pedestal-basebags-parity-harness.zig` in the thread notes) ran both patches on the extracted romfs: clean, again on
  their own output, and 13 changed game files (logic flag renamed, an anchor gone, Sheik's Translate short, Sheik
  twice, no Actors, era flow unreadable / without the fill / with the fill twice / an entry at the fill / without
  PouchSystemActor, and three ActionGuide changes for basebags). Its 98 lines (every progress line, result, and each
  emitted file's length, SHA-256, dictionary, compression and original length) are pinned in
  `same_scenarios_as_the_zig_pedestal_and_base_bags` (skipped without the romfs).
- Not covered by that scenario: the two "file not found" warnings (the real game always has both files).
