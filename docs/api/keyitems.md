# goggles::generator::keyitems (row 77, src/generator/keyitems.zig): notes for progressive_pickups and patches

`import goggles::generator::keyitems;` Key rings, boss keys, maps and compasses as items of their own: their packs
(through `pickups::PickupCloner.key_item`), saved flags, texts and the ActionGuide hook that credits them to their
dungeon. Tests: `test/generator/keyitems_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `action_guide_flow` | `ACTION_GUIDE_FLOW` ("Event/EventFlow/ActionGuide.bfevfl.zs") |
| `Kind{ring, boss_key, map, compass}` | `KeyItemKind { RING, BOSS_KEY, MAP, COMPASS }` |
| `KeyItem{kind, folder, name, keys = 0, actor}` | `KeyItem{KeyItemKind kind; String folder; String name; char keys; String actor}` (no default: `keys` is 0 when left out of a literal) |
| `active(allocator, options) ![]KeyItem` | `active(Allocator, Options*) -> KeyItem[]` |
| `build(world, patches, cloner, options, progress) PatchError!usize` | `build(World*, PatchSet*, PickupCloner*, Options*, Progress*) -> usz?` |
| `addHook(allocator, data, items, progress) PatchError![]u8` | `add_hook(Allocator, char[], KeyItem[], Progress*) -> char[]?` |
| the private helpers | `@local` twins |

GOTCHA: `logic` has a `KeyItem` too. A module importing both writes `keyitems::KeyItem` (the compiler refuses the bare
name).

What it does, as in Zig:

- `active`: per `logic::KEY_DUNGEONS` entry a ring (`Item_<ring key>`, its `keys`) when `options.key_ring[i]`, then a
  boss key when `options.boss_key_item[i]` and the dungeon has one; with `options.map_items` a map and a compass per
  `logic::MAP_DUNGEONS` entry (`Item_Map_<short>`, `Item_Compass_<short>`).
- `build`: nothing (0) without key items. Otherwise `cloner.key_item(actor, model)` for each, then the save data
  (`IsGet.<actor>` shaped like `IsGet.Item_Medal_Forest`, its IsGet member, `RandoKeyRing.<folder>` per ring; the
  `DungeonInfo.<folder>.<field>` it writes must exist), the four texts per item in every language
  (`textpatches::add_to_archives`, "key items") and the hook. Returns the number of key items.
- `add_hook`: `RandoKeyHeld_/Done_/Give_/Found_/Applied_<stem>` events in front of the `ActionGuide` entry's first
  event, last item first. Refused when the flow already has a `RandoKey...` event.
- Faults: `patchset::NOT_AS_EXPECTED` with Zig's messages, plus the reads' `world::GAME_FILES` / `bytes::INVALID_DATA`.
  Memory: the step's scratch (`patches.allocator`).

## Differences from Zig

- **None in the bytes or the log.** A throwaway Zig program built from the frozen sources ran `active` and `build`
  (with a real PickupCloner) on the romfs for no key items, some rings and boss keys, every key item with maps and
  compasses (33), and maps built twice: its 9485-byte output (70 emitted file versions) is pinned in the romfs test.
- The GameDataActor query and actions are asked for one statement at a time, in Zig's order (it shows in the flow).
