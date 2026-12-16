# goggles::generator::progressive_pickups (row 86, src/generator/progressive_pickups.zig): notes for patches

`import goggles::generator::progressive_pickups;` Progressive items on the ground, in chests and on shop shelves: a
stand-in item per line ("Item_Prog_<line>", shared by the ground and chest copies) and per shelf
("Item_PS<n>_<line>"), each a new key item with its saved flags, texts and the ActionGuide checks that turn it into
the next tier. Tests: `test/generator/progressive_pickups_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `Shelf{location, line: *const Chain, item}` | `Shelf{usz location; Chain* line; String item}` |
| `Needs{ground_lines, shelves}` | `Needs{Chain*[] ground_lines; Shelf[] shelves}` |
| `needs.shelfItemAt(location) ?[]const u8` | `needs.shelf_item_at(usz) -> String` (a null String for none) |
| `needs.count()` | `needs.count() -> usz` |
| `needsOf(allocator, world, placed: []const ?ItemId) PatchError!Needs` | `needs_of(Allocator, World*, ItemId[]) -> Needs?` (`fill::NO_ITEM` for null) |
| `build(world, patches, cloner, needs, progress) PatchError!usize` | `build(World*, PatchSet*, PickupCloner*, Needs, Progress*) -> usz?` |
| `StandIn`, `shelfItemName`, `addHook` (private, used by the Zig tests) | `StandIn`, `shelf_item_name(Allocator, usz, Chain*) -> String?`, `add_hook(Allocator, char[], StandIn[], Progress*) -> char[]?` (public: the tests call them) |
| the other private helpers | `@local` twins |

## How patches calls it (patches.zig, as in Zig)

After `keyitems::build` (both add to ActionGuide) and before any pickup or shelf is cloned:
`Needs needs = progressive_pickups::needs_of(a, world, placed)!; usz made = progressive_pickups::build(world,
&patches, &cloner, needs, progress)!; patches.end_step();` then, when `made > 0`, the log line with
`needs.shelves.len`. Later steps ask `needs.shelf_item_at(index)` for a shelf's item.

- `needs_of`: a progressive item on a ground spot (`fill::is_ground_spot`) or in a chest marks its line (listed in
  `progressive::chains` order); on a shop shelf it gets the next `Item_PS<n>_<line>` (n from 1, location order).
  Fails with `patchset::NOT_AS_EXPECTED` and no message when a name passes `pickups::MAX_KEY_ITEM_NAME` (never with
  the current lines, `shelf_item_names_stay_short_enough`).
- `build`: 0 when nothing is needed. Otherwise each stand-in's tier actors (`World.actor_for(.., EVENT)`; "no item
  actor for <tier>"), `cloner.key_item(item, line.ground_pickup_model)` and `cloner.rest_like(item, first tier
  actor)`, the save data (`IsGet.<item>` shaped like `IsGet.Item_Medal_Forest`, its IsGet member, a shelf's
  `RandoProgApplied.<item>`), four texts per item in every language (`textpatches::add_to_archives`, "progressive
  pickups") and the hook. Returns the number of stand-ins.
- `add_hook`: `RandoProg{Got,Applied,Mark,Held,Remove,Owns,Give,Window,FadeIn,Tutorial}_<stem><tier>[_Shop]` events
  in front of the `ActionGuide` and `ActionGuideForShop` entries, last stand-in first; the new sub flow calls are
  listed on every entry that reaches them. Refused when the flow already has a `RandoProg...` event or lacks the
  Ocarina tutorial entry.
- Faults: `patchset::NOT_AS_EXPECTED` with Zig's messages, plus the reads' `world::GAME_FILES` /
  `bytes::INVALID_DATA`. Memory: the step's scratch (`patches.allocator`).

## Differences from Zig

- **None in the bytes or the log.** A throwaway Zig program built from the frozen sources (`gift-parity-harness.zig`
  in the thread's notes) and its C3 copy gave byte-identical output on all 75 baseline seeds' fill results (keyitems,
  then these steps, then npcrewards on one patch set; 534 stand-in lines, 3 to 14 stand-ins a seed: 220198 bytes) and
  on hand-made spots (every line on the ground, chests, twelve shelves, all of them built twice: refused). Pinned in
  the tests: the hand-made spots (6175 bytes) and seeds 1022, 1028, 1075 (14651 bytes).
- The GameDataActor, PouchSystemActor and UISystemActor calls are asked for one statement at a time, in Zig's order
  (a missing one is appended to its actor, which shows in the file).
