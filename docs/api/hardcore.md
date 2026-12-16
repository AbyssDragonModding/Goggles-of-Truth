# goggles::generator::hardcore (row 54, src/generator/hardcore.zig): notes for gamedata, patches and generator

`import goggles::generator::hardcore;` The Hardcore options: Scarce Heart Drops, Start With One Heart, Death Erases
the Save (romfs patch steps), and the code patches of Every Hit Costs a Heart Container and Shield Blocks Take Half
Damage (runs for the shared IPS32 file). Tests: `test/generator/hardcore_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `life_per_heart`, `current_life_flag`, `max_life_flag_hash`, `one_heart_start_life` | `LIFE_PER_HEART` (`long`), `CURRENT_LIFE_FLAG`, `MAX_LIFE_FLAG_HASH` (`ulong`), `ONE_HEART_START_LIFE` (`long`) |
| `damage_hook_*`, `container_loss_code_nso_file_offset`, `gauge_hook_*`, `gauge_max_code_nso_file_offset` | same names in UPPER_CASE (`uint`) |
| `shield_block_*` constants | `SHIELD_BLOCK_HOOK_NSO_FILE_OFFSET`, `SHIELD_BLOCK_ORIGINAL_WORD`, `SHIELD_BLOCK_HOOK_WORD`, `SHIELD_BLOCK_CODE_NSO_FILE_OFFSET`, `SHIELD_BLOCK_LIFE_COST` |
| private `container_loss_code_bytes`, `gauge_max_code_bytes` | `container_loss_code_bytes()`, `gauge_max_code_bytes()` (public, for the tests) |
| `containerLossReplacements()` (`[4]ExecutableByteReplacement`) | `container_loss_replacements()` -> `ExecutableByteReplacement[4]` |
| `shieldBlockReplacements(blocks_cost_containers)` | `shield_block_replacements(bool)` -> `ExecutableByteReplacement[2]` |
| `heart_drop_type_hash`, `most_depleted_resource_type_hash`, `heart_actor_param_part`, `heart_drop_chance_divisor`, `heart_drop_packs` | `HEART_DROP_TYPE_HASH`, `MOST_DEPLETED_RESOURCE_TYPE_HASH`, `HEART_ACTOR_PARAM_PART`, `HEART_DROP_CHANCE_DIVISOR`, `HEART_DROP_PACKS` |
| `scarceHeartDropChance(i64)` | `scarce_heart_drop_chance(long)` |
| `dropItemGivesHeart(*const byml.Dict)` | `drop_item_gives_heart(byml::Dict*)` |
| `makeDropTableHeartsScarce(a, table)` | `make_drop_table_hearts_scarce(byml::Dict*)` -> `usz` (no allocator: a C3 dictionary grows with its own) |
| `makeHeartDropsScarce(world, patches, restbl, progress)` | `make_heart_drops_scarce(World*, PatchSet*, Restbl*, Progress*)` -> `void?` |
| `drop_global_param_path`, `low_life_bonus_table_names`, `low_life_bonus_value_names` | `DROP_GLOBAL_PARAM_PATH`, `LOW_LIFE_BONUS_TABLE_NAMES`, `LOW_LIFE_BONUS_VALUE_NAMES` |
| `scaleLowLifeHeartBonus([]u8)` | `scale_low_life_heart_bonus(char[])` -> `usz?` (`bytes::INVALID_DATA`) |
| private `BymlValueSlot`, `findBymlKeyIndex`, `findBymlDictionaryValue`, `findBymlHashDictionaryValue`, `findBymlContainer` | public (the tests use them) `BymlValueSlot{char node_type; sz slot_offset}`, `find_byml_key_index`, `find_byml_dictionary_value`, `find_byml_hash_dictionary_value`, `find_byml_container`; offsets are `sz` (core/bytes' type); Zig's null is `hardcore::NO_SUCH_ENTRY` |
| `new_game_status_module` | `NEW_GAME_STATUS_MODULE` |
| `patchOneHeartNewGame(patches, progress)` | `patch_one_heart_new_game(PatchSet*, Progress*)` -> `void?` |
| `save_is_dead_flag`, `death_count_flag`, `death_count_save_file_index` | `SAVE_IS_DEAD_FLAG` (= `hardcoresaves::DEAD_FLAG`), `DEATH_COUNT_FLAG`, `DEATH_COUNT_SAVE_FILE_INDEX` (`usz`) |
| `game_over_flow`, `load_hook_module`, `load_hook_boot_event_flow` | `GAME_OVER_FLOW`, `LOAD_HOOK_MODULE`, `LOAD_HOOK_BOOT_EVENT_FLOW` |
| `patchDeathErasesSave(patches, progress)` | `patch_death_erases_save(PatchSet*, Progress*)` -> `void?` |

Faults of the three steps are the patch set's: `patchset::NOT_AS_EXPECTED`, `bytes::INVALID_DATA`, `world::GAME_FILES`,
with the message on the `Progress` (Zig's texts, checked). Everything is allocated with `patches.allocator` (the step's
scratch) and kept by the patch set's emits, as in Zig.

## For the callers

- **patches** (patches.zig's order): after the small flow edits' `end_step`, each step with an `end_step` after it:
  `if (scarce) { hardcore::make_heart_drops_scarce(world, &patches, &resource_sizes, progress)!; patches.end_step(); }`,
  then `patch_one_heart_new_game`, then `patch_death_erases_save`.
- **gamedata**: Start With One Heart sets `MAX_LIFE_FLAG_HASH` and `CURRENT_LIFE_FLAG` to `ONE_HEART_START_LIFE`;
  Death Erases the Save adds `SAVE_IS_DEAD_FLAG` (saved Bool, false) and `DEATH_COUNT_FLAG` (Int in save file
  `DEATH_COUNT_SAVE_FILE_INDEX`).
- **generator**: the code patch runs go after the Bunny Hood's, in Zig's order, into one
  `bunny_hood_speed::write_executable_patch` call: `container_loss_replacements()` when Every Hit Costs a Heart
  Container is on, then `shield_block_replacements(lose_container_per_hit)` when Shield Blocks Take Half Damage is on.
  The runs point at constant data: no lifetime to manage (`List.push_all(&&hardcore::container_loss_replacements())`).

## Differences from Zig

- **None in the bytes or messages.** A throwaway Zig program built from the frozen sources
  (`hardcore-parity-harness.zig` in the thread's notes; built like the enemies harness, zstd from vendor) ran the
  three steps on the extracted romfs in all 8 combos plus two runs that do the steps twice (reaching both
  "0 life constants" and "reads ... 0 times" failures), printing every progress line, the failure, every emitted
  file and the resource size table written back (691 lines), and the IPS32 file of all 7 code patch combos (with and
  without the Bunny Hood). The C3 tests rebuild the same text and match it (FNV-1a and length pinned).
- Baseline seed 1073 (every hardcore option on): all 106 files these steps emit, stored as the mod writer does, and
  its `exefs/E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips` match the seed's manifest byte for byte.
- The instruction words are kept as `uint` arrays and handed out as their own bytes (little-endian targets only,
  checked at compile time) instead of Zig's comptime byte arrays: the same bytes.
- `make_drop_table_hearts_scarce` takes no allocator (see above).
- The resource size table is unchanged on the real game (no drop table grows), so the size-raising branch is not
  exercised by the romfs check; it is a line-for-line translation (u32 arithmetic wraps where Zig would trap on an
  impossible overflow).
