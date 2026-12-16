# goggles::game::world (row 42, src/game/world.zig): notes for patchset, fill, hints, pickups, patches and every generator module

`import goggles::game::world;` Scans the game (through gamefiles) into the item table and the list of item locations.
Translated together with `goggles::game::event_locations` (row 43, `docs/api/event_locations.md`), which it imports
for the curated event table (the two modules import each other, as in Zig). Tests: `test/game/world_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `WorldError{GameFiles, InvalidData, OutOfMemory}` | `world::GAME_FILES`, `bytes::INVALID_DATA` (reused, as the format modules do), `mem::OUT_OF_MEMORY` (only when gamefiles reports it) |
| a `null` "not in the table" result | fault `world::NOT_LISTED` for non-text results (`dungeon_ages`, `overworld_folder_ages`, `ItemTable.lookup`); a **null String** (`.ptr == null`) for text (`conditional_chest_actor`, `chest_of_size`, `worn_equipment_base`, `actor_for`, `handed_out_actor_for_id`) |
| `World.init(gpa, fs, path, &progress) !*World` | `world::init(gpa, path, &progress) -> World*?` (no `fs`) |
| `w.deinit()` | `w.free()` (also frees the World) |
| `w.readZs(a, rel)` | `w.read_zs(a, rel) -> zstd::Decompressed?` |
| `w.find(a, folder, prefix)` | `w.find(a, folder, prefix) -> String?` |
| `w.regionName(folder)` | `w.region_name(folder)` |
| `w.itemName(a, key)` / `itemNameById` | `w.item_name(a, key)` / `w.item_name_by_id(a, id)` (always a new string of `a`; Zig sometimes returned the world's own text) |
| `w.actorExists(name)` | `w.actor_exists(name)` |
| `World.Context{chest, event, world}` | `ActorContext{CHEST, EVENT, WORLD}` (write `ActorContext.CHEST` where `Kind.CHEST`/`Category.CHEST` could also fit) |
| `w.actorFor(a, key, ctx) !?[]u8` | `w.actor_for(a, key, ctx) -> String` (null String = none) |
| `w.handedOutActorForId(a, id, ctx)` | `w.handed_out_actor_for_id(a, id, ctx) -> String` |
| `World.handedOutKey(key)`, `World.wornEquipmentBase(key)` | module functions `world::handed_out_key(key)`, `world::worn_equipment_base(key)` |
| `w.location(id) ?*Location` | `w.location(id) -> Location*` (null when none) |
| `w.items`, `w.locations.items`, `w.shelves.items` | `w.items` (`ItemTable`), `w.locations` / `w.shelves` (`List{Location}` / `List{Shelf}`: `foreach (&l : w.locations)`, `w.locations[i]`, `.len()`) |
| `w.actor_packs`, `pouch_rows`, `shop_conditional` (`StringHashMap(void)`) | `HashSet{String}` (`.contains(name)`) |
| `w.item_text`, `region_text` | `HashMap{String, String}` |
| `w.probe`, `w.probe_deinit` | `void* probe`, `ProbeFreeFn probe_deinit` (`fn void(void*)`), called by `free` |
| `ItemTable.init(a)`, `intern`, `lookup` (`?ItemId`), `name`, `count`, `is`, `isJunk` | `table.init(a)`, `intern`, `lookup -> ItemId?`, `name`, `count -> sz`, `is`, `is_junk`, plus `table.free()` (the world's table lives in its arena) |
| `Ages{child, adult}`, `.only(c, a)` | same (zeroed = Zig's defaults) |
| `Kind`, `Category`, `ChestSize` (`.chest` ...) | enums `CHEST` ...; `kind.tag_name()` / `category.tag_name()` / `size.tag_name()` give Zig's tag names |
| `Location` | same fields; `region`, `dungeon`, `shop` null Strings when absent (`has_region()`, `has_dungeon()`, `has_shop()`); `room: ?i128` -> `has_room` + `int128 room`; `rule_key: ?Special` -> `has_rule_key` + `Special rule_key`; `pos` is `double[3]`; offsets are `sz` |
| `StageRef`, `EventRef`, `PriceRef` | same (`ulong hash`, `sz offset`, `long price`) |
| `Shelf.condition: ?ShelfCondition` | `has_condition` + `condition`; `index` is `int128` |
| `NamedEvent.price: ?i64` | `has_price` + `long price` |
| `EventLocation.via: ?[]u8`, `events: ?[]NamedEvent` | `via` null String when absent; `events` empty when absent (`spec.has_named_events()`) |
| `dungeons`, `same_chests`, `unreachable_spots`, `junk` | `DUNGEONS`, `SAME_CHESTS`, `UNREACHABLE_SPOTS`, `JUNK` |
| `fountain_fairy_vanilla`, `shop_slot_vanilla` | `FOUNTAIN_FAIRY_VANILLA`, `SHOP_SLOT_VANILLA` |
| `dungeonAges`, `overworldFolderAges`, `isDungeon`, `isUnreachableSpot`, `isJunkName`, `canon` | `dungeon_ages`, `overworld_folder_ages`, `is_dungeon`, `is_unreachable_spot`, `is_junk_name`, `canon` |
| `conditionalChestActor`, `chestSizeOf`, `chestOfSize`, `chestCanCheckOwned` | `conditional_chest_actor`, `chest_size_of`, `chest_of_size`, `chest_can_check_owned(Location*, bool)` |
| `isFountainFairy`, `isBreakablePot`, `potVanillaItem` | `is_fountain_fairy`, `is_breakable_pot`, `pot_vanilla_item` |
| `roundHalfEven` (private in Zig) | `world::round_half_even` (public for the tests) |
| re-exports `world.event_locations`, `dampe_dig_spots`, ... | not re-exported: `import goggles::game::event_locations;` and use `event_locations::...` |

## Differences from Zig

- **None in the world read.** A throwaway Zig program built from the frozen world.zig and a C3 program dumped every
  item (name, junk, the actors of all three contexts and the handed-out actors), the actor, pouch, item-text and
  region-text tables, every location with all its fields and references (floats as bits), the conditional shop
  slots, the shelves, the progress lines and a few unlisted item names: 11,775 lines, byte-identical, for the real
  .nup and for the extracted romfs (both give the same world: 141 items, 1,107 locations, 120 shelves).
  `test/game/world_test.c3` pins the SHA-256 of that dump (skipped when the game isn't on the computer).
- `item_name` always copies (Zig handed back the world's own text when a name was found and the key had no `@`).
- `load_text` doesn't keep the Mals archive in the world (Zig did, because its parsed texts pointed into it;
  `msbt::parse` copies). Less memory, same texts.
- The `@intCast` of the item table's size to `ItemId` is an `assert` (C3 casts wrap).
- Stage spots, shop slots and stage refs are sorted with `mergesort` (stable, like Zig's `std.mem.sort`).
- Zig's `bufPrint` into 256-byte buffers in `itemName`/`actorFor` is kept (`join_in_buffer`): a prefix + key longer
  than 256 bytes is skipped as in Zig.

## Speed (release builds, warm file cache)

| | Zig | C3 |
| :-- | --: | --: |
| `world::init`, extracted romfs | 97-107 ms | 265-317 ms |
| `world::init`, the .nup | 138-144 ms | 414-453 ms |
| of which before the stage scan (.nup open, actor list, pouch, text) | 63 ms | 172 ms |

Where C3 loses time: `byml::load_dict` of the 160 stage files (18 MB) takes 155-195 ms alone, more than twice Zig's
whole stage scan (67 ms with reads and zstd); on a .nup every read is also checked with SHA-256, which `core/hash` does
without hardware help (the .nup open hashes its 21 MB table of contents, and every event flow and stage file read is
hashed). Debug builds load in about 0.8 s.

## Gotchas for later threads

- **A zeroed C3 collection initialises itself on the temp allocator** on first use (`List.push`, `HashSet.add`,
  `HashMap.set`). Inside a `@pool` that memory is gone when the pool ends: always `init` collections that outlive the
  pool with a real allocator. (A test's global `List` filled from a Progress callback crashed this way.)
- `HashSet{String}` does not copy its values (HashMap copies String keys): copy before adding.
- Everything the world returns lives in its arena until `free()`; `Location` slices (`stage_refs`, ...) point there.
- Call `world::init` with a heap allocator (`mem`), not `tmem`.
- `byml` is the hot spot for anything that re-reads the stage files (patches): worth optimising there, not here.
