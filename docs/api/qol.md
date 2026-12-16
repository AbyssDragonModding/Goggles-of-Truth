# goggles::generator::qol (row 87, src/generator/qol.zig): notes for patches

`import goggles::generator::qol;` The quality-of-life patches: every Anju cucco count, the Saria's Song gate, the
Dodongo boulder that bag bombs break, songs taught without the teaching scene, open Zora's Domain arrival, open Kokiri
Forest (Mido), the ocarina bridge trigger, the egg hatching guard, dungeon items in small chests, Kokiri schedules,
Big Poe at one, Gold Skulltulas at any time, Dampé's dig prizes at the shield grave, every memory game reward, the
Ganon trials, Malon's and the bridge quest's guards and the rolling Goron's quest guards and schedule.
Tests: `test/generator/qol_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `patchAnju(world, patches, progress, cuccos)` | `patch_anju(World*, PatchSet*, Progress*, int) -> void?` |
| `patchSariaSong(world, patches, progress, old, new)` | `patch_saria_song(World*, PatchSet*, Progress*, String, String) -> void?` |
| `patchDodongoBagBombs(world, patches, restbl, progress) !bool` | `patch_dodongo_bag_bombs(World*, PatchSet*, Restbl*, Progress*) -> bool?` |
| `patchSongTeaching` | `patch_song_teaching(World*, PatchSet*, Progress*) -> void?` |
| `patchOpenZoraArrival(patches, progress, step) !bool` | `patch_open_zora_arrival(PatchSet*, Progress*, String) -> bool?` |
| `patchOpenForestMido` | `patch_open_forest_mido(PatchSet*, Progress*) -> bool?` |
| `patchOcarinaBridge` | `patch_ocarina_bridge(World*, PatchSet*, Progress*) -> bool?` |
| `patchEggHatchGuard` | `patch_egg_hatch_guard(PatchSet*, Progress*) -> void?` |
| `patchSmallChestDungeonItems !usize` | `patch_small_chest_dungeon_items(PatchSet*, Progress*) -> usz?` |
| `patchKokiriSchedules !usize` | `patch_kokiri_schedules(World*, PatchSet*, Progress*) -> usz?` |
| `patchBigPoeOne !bool` | `patch_big_poe_one(PatchSet*, Progress*) -> bool?` |
| `patchGsAnyTime` | `patch_gs_any_time(World*, PatchSet*, Progress*) -> void?` |
| `DigSpotGift{soil, dug_flag, actor}` | `DigSpotGift{String soil; String dug_flag; String actor}` |
| `dampePrizeAtShieldGrave(a, data, gifts, progress) ![]u8` | `dampe_prize_at_shield_grave(Allocator, char[], DigSpotGift[], Progress*) -> char[]?` |
| `memoryGameAllRewards(a, data, progress) ![]u8` | `memory_game_all_rewards(Allocator, char[], Progress*) -> char[]?` |
| `patchGanonTrials` | `patch_ganon_trials(PatchSet*, Progress*) -> void?` |
| `malonLaterVisitsGuard` / `bridgeQuestGuard` / `rollingGoronQuestGuards` | `malon_later_visits_guard` / `bridge_quest_guard` / `rolling_goron_quest_guards` (`Allocator, char[], Progress*) -> char[]?`) |
| `patchRollingGoronSchedule !bool` | `patch_rolling_goron_schedule(World*, PatchSet*, Progress*) -> bool?` |
| `dampe_flow`, `dampe_flow_update`, `dampe_tour_location`, `dampe_dig_prize_actor`, `dampe_actor`, `memory_game_flow`, `malon_step_flow`, `allsage_flow`, `rolling_goron_schedule`, `fire_quest_flow` | `DAMPE_FLOW`, `DAMPE_FLOW_UPDATE`, `DAMPE_TOUR_LOCATION`, `DAMPE_DIG_PRIZE_ACTOR`, `DAMPE_ACTOR`, `MEMORY_GAME_FLOW`, `MALON_STEP_FLOW`, `ALLSAGE_FLOW`, `ROLLING_GORON_SCHEDULE`, `FIRE_QUEST_FLOW` |
| the private helpers | `@local` twins |

The flow edits that take bytes (`dampe_prize_at_shield_grave`, `memory_game_all_rewards`, the three guards) return the
new flow; the caller emits it (patches.zig: `patches.emit_zs(rel, original, bytes)`), on the `.110` copy too for
Dampé. Faults: `patchset::NOT_AS_EXPECTED` with Zig's messages (through `progress.fail`), plus the reads'
`world::GAME_FILES` / `bytes::INVALID_DATA`. Memory: the step's scratch (`patches.allocator`).

## Differences from Zig

- **None in the bytes or the log.**
- Where Zig wrote `.?` on a lookup that the checks before it make certain, C3 writes `!!` (same panic).
- Dampé: Zig kept a pointer to the spot switch's cases while adding events (which may move them); C3 copies the cases
  first. Same output. A missing predecessor of the tour's hand-over is the module's fault instead of Zig's panic (the
  romfs never reaches it).
- Gold Skulltulas: the stage files are gathered in a list without repeats and sorted (`quicksort`, the keys are all
  different, so the order is Zig's).

## Parity evidence

A throwaway Zig program built from the frozen sources (`qol-parity-harness.zig` in the shared notes) runs on the romfs:
two rounds of every step in patches.zig's order on one patch set (the second sees the first's edits, so the flow
edits refuse, and uses 3 cuccos and Zora `Step05`), then Dampé's edit alone on the original flows with no gifts, one,
an unknown spot and the prize spot. Every progress line, result, failure, emitted file (length, FNV-1a, dictionary,
compressed flag, original length) and the resource size table written back come out the same: 12213 bytes, 173 lines,
FNV-1a `0xb4bba5b5f56737e5`, pinned in the romfs test. `GOGGLES_QOL_DUMP=<path>` writes the C3 output for a diff.
