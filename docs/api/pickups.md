# goggles::generator::pickups (row 74, src/generator/pickups.zig): notes for the patches / generator threads

`import goggles::generator::pickups;` New world, pot-drop, Gold Skulltula, fairy, shop-shelf, chest-display and
key-item actors, cloned from game actors. Their packs, size-table entries and (in `finish`) RSDB rows are written. One
module in two files:
- `src/generator/pickups.c3` builds the packs and size entries.
- `src/generator/pickups_rows.c3` holds the height and shelf tables, `finish`, `raise_actor_memory_to_fit` and
  `patch_song_models`.

Tests: `test/generator/pickups_test.c3`, with the Zig scenario's lines in `test/generator/pickups_zig_lines.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `PickupCloner.init(world, patches, restbl, progress)` | `PickupCloner cloner; cloner.init(World*, PatchSet*, Restbl*, Progress*);` then **`cloner.free()`** (new: Zig never freed its maps) |
| `dressInModelOf(target, item) PatchError!bool` | `cloner.dress_in_model_of(target, item) -> bool?` |
| `potDropActor`, `worldActor(actor, auto)`, `tokenActor`, `fairyActor`, `shopActor(actor, i64 price)` | `pot_drop_actor`, `world_actor`, `token_actor`, `fairy_actor`, `shop_actor(actor, long price)`, all `-> String?` |
| `chestDisplayActor`, `songChestActor`, `bigTierChest` (`PatchError!?[]const u8`) | `chest_display_actor`, `song_chest_actor`, `big_tier_chest` `-> String?`; Zig's `null` is a **null String** (`.ptr == null`, the `pickups::NO_NAME` constant) |
| `keyItem(actor, model) PatchError!void` | `cloner.key_item(actor, model) -> void?` |
| `restLike(item, old_actor) PatchError!void` | `cloner.rest_like(item, old_actor)` (void: its only fault was OutOfMemory, which panics in C3) |
| `modelBottom(actor) PatchError!?f32` | `cloner.model_bottom(actor) -> float?`; Zig's `null` (no model box) is the fault `pickups::NO_MODEL_BOX` |
| `shelfTopAboveOrigin(location) ?f32` | `pickups::shelf_top_above_origin(location) -> float?`; unknown location is `NOT_FOUND` |
| `shelfMeasuredLift`, `shopShelfScale` (`PatchError!f64`), `shopShelfTurn`, `measuredExtraLift` | `shelf_measured_lift`, `shop_shelf_scale -> double?`, `shop_shelf_turn`, `measured_extra_lift` |
| `finish() PatchError!void` | `cloner.finish() -> void?` |
| `song_chest_spin_enabled`, `max_key_item_name`, `big_tier_chest_suffix` | `SONG_CHEST_SPIN_ENABLED`, `MAX_KEY_ITEM_NAME`, `BIG_TIER_CHEST_SUFFIX` |
| `scaledParamSize(old, new_len, old_len)` | `pickups::scaled_param_size` |
| `raiseActorMemoryToFit(world, patches, actor, donor) PatchError!bool` | `pickups::raise_actor_memory_to_fit(...) -> bool?` |
| `patchSongModels(world, patches, restbl, progress) PatchError!usize` | `pickups::patch_song_models(...) -> usz?` |

Several helpers are public in C3 so the tests can reach them (the Zig tests read them in the same file):
`keep_flying_item_roaming_instead_of_escaping`, `is_placed_as_built_pickup`, `hovers_where_it_appears`,
`is_native_pickup_with_solid_body`, `never_saves_being_collected`, `pack_of` / `pack_key` / `param_of`, `ref_file`,
`work_path`, `pack_path_of_work` (null String for none), `find_row`.

Faults are patchset's (`NOT_AS_EXPECTED`, `GAME_FILES`, ...) and `bytes::INVALID_DATA`, with the same Progress failure
messages and warnings as Zig.

Zig's `?u32` new-size results are `MaybeSize{known, size}`.

Output order: nothing follows a StringHashMap. `patch_song_models` sorts the song actors by bytes, as Zig does, and
`finish` inserts rows sorted.

## Differences from Zig

- **None in what reaches the mod.** A throwaway Zig program built from the frozen pickups.zig ran two scenarios on
  the extracted romfs. Every progress line, result, height answer (as float bits), emitted file (length, SHA-256,
  dictionary, compression, original length) and the size table written back was printed.
  - Scenario 1 (648 lines): key items, the world, token, pot, fairy and shop actors for 69 items, chest displays, song
    chests, big-tier chests, dressing, `finish`, `raise_actor_memory_to_fit` and `patch_song_models`. It is pinned line
    by line.
  - Scenario 2 (1786 lines): every Item_ and Pouch_ actor of the game (221) through pot, walk-over, token, shop and
    fairy. Then five changed game packs, one for each refusal. It is pinned by line count and SHA-256 of the text.
    Set `GOGGLES_PICKUPS_DUMP=<file>` to have a failing run write its lines.
  - `same_scenario_as_the_zig_pickups` reproduces both exactly. It is skipped without the romfs.
- `PickupCloner.free()` is new. Zig left the cloner's maps to the run's arena.
