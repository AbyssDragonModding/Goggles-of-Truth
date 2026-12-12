# goggles::logic::logic (row 40): src/logic/logic.zig -> src/logic/logic.c3

The glitchless logic rules: the items the logic reads, the options it depends on, the item state with its cached
derived predicates, and what every kind of location needs (`check`). Imports `goggles::settings::settings` / `table`
(for `options_from_settings`) only.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `ItemId` (`u16`) | `ItemId` (`ushort`) |
| `Item` (`.Sword_Kokiri`, `.Range_SlingShot`, …) | `Item` : ushort (`SWORD_KOKIRI`, `RANGE_SLING_SHOT`, …; camel case split at capitals), same order |
| `@tagName(item)` | `item.key()` (`ITEM_KEYS`, the Zig tag names: "Range_SlingShot") |
| `item.id()`, `item_count` | `item.id()`, `ITEM_COUNT` (73) |
| `isProgression`, `isReadByLogic` | `is_progression`, `is_read_by_logic` |
| `medallions`, `child_stones` | `MEDALLIONS`, `CHILD_STONES` |
| `forest_regions`, `isForestRegion` | `FOREST_REGIONS`, `is_forest_region` |
| `MapDungeon { folder, short, name }`, `map_dungeons` | `MapDungeon { folder, short_name, name }`, `MAP_DUNGEONS` |
| `MapItem`, `mapItemOf` (`?`) | `MapItem`, `map_item_of -> MapItem?` (`NOT_A_MAP_ITEM~`) |
| `mapItemKey(alloc, dungeon, compass)` | `map_item_key(Allocator, usz, bool) -> String` |
| `mapDungeonIndex` (`?usize`) | `map_dungeon_index -> usz?` (`NOT_A_MAP_DUNGEON~`) |
| `KeyDungeon { …, boss: ?Item }`, `key_dungeons` | `KeyDungeon { …, has_boss_key, boss_key }`, `KEY_DUNGEONS`, `KEY_DUNGEON_COUNT` |
| `KeyItem`, `keyItemOf`, `keyDungeonIndex` | `KeyItem`, `key_item_of -> KeyItem?` (`NOT_A_KEY_ITEM~`), `key_dungeon_index -> usz?` (`NOT_A_KEY_DUNGEON~`) |
| `Options` (field defaults), `Options{}` | `Options` (same fields), `default_options()` |
| `Options.OpenForest`, `Options.Bridge` | `OpenForest` (`CLOSED, CLOSED_DEKU, OPEN`), `Bridge` (`VANILLA, MEDALLIONS, …`); `OPEN_FOREST_NAMES`, `BRIDGE_NAMES` |
| `Options.fromSettings(&st)` | `options_from_settings(Settings*)` |
| `Derived` (`.deku_done`, …) | `Derived` (`DEKU_DONE`, …), `DERIVED_NAMES`, `DERIVED_COUNT`, `d.name()` |
| `State.init(alloc, n, &options)` | `new_state(Allocator, usz, Options*)` |
| `deinit`, `clone`, `add`, `addKeepingCache`, `clearCache`, `count`, `has`, `hasN`, `is` | `deinit`, `clone`, `add`, `add_keeping_cache`, `clear_cache`, `count`, `has`, `has_count`, `is` |
| `bombBagTiers` … `ocarinaTiers` | `bomb_bag_tiers` … `ocarina_tiers` (`long`) |
| `bombs`, `childBombs`, `bombsAt`, `hookshot`, `longshot`, `bow`, `lens`, `dins`, `scale`, `goldenScale`, `str1`, `childStr1`, `str2`, `str3`, `adultWallet`, `bottle`, `ocarina`, `song`, `stones`, `moat`, `tokens`, `maskShop`, `maskShopLendsSkullMask`, `maskShopLendsMaskOfTruth`, `giantWallet`, `dungeonKeys` | the same in snake_case (`child_bombs`, `golden_scale`, `child_str1`, `mask_shop_lends_mask_of_truth`, `dungeon_keys`, …), all taking `State*` |
| `all_tokens` | `ALL_TOKENS` |
| `evalDerived` (private) | `eval_derived` (public: the tests call it, as the Zig tests do) |
| `Region` (`.KokiriForest`, …), `regionByName` | `Region` (`KOKIRI_FOREST`, …, `HOUNTED_WASTELAND`), `REGION_NAMES` (folders), `region.name()`, `region_by_name -> Region?` (`UNKNOWN_REGION~`) |
| `Age` | `Age` (`CHILD`, `ADULT`) |
| `regionAccess`, `regionExtra` | `region_access`, `region_extra` |
| `Special` (`.song_impa`, …), `special(s, key)` | `Special` (`SONG_IMPA`, …), `SPECIAL_NAMES`, `key.name()`, `special(s, key)` |
| `dungeonRule` (`?Derived`) | `dungeon_rule -> Derived?` (`NO_DUNGEON_RULE~`) |
| `LocationRule` (union(enum)) | `LocationRule { kind: LocationRuleKind; union { special, dungeon, overworld, fountain_fairy } }` |
| `.{ .special = k }`, `.{ .dungeon = .{ .done, .gs } }`, `.{ .overworld = o }`, `.{ .fountain_fairy = … }`, `.zora_domain_pool` … `.never` | `special_rule(k)`, `dungeon_location_rule(done, gs)`, `overworld_rule(o)`, `fountain_fairy_rule(fountain, child, adult)`, `plain_rule(ZORA_DOMAIN_POOL / DEKU_SLINGSHOT_CHEST / ADULT_ONLY / GV_SILVER_BOULDER_CHEST / NEVER)` |
| `LocationRule.GsTool`, `.Overworld`, `.FountainFairy` | `GsTool` (`NONE, BOOMERANG, HOOKSHOT`), `OverworldLocation`, `FountainFairyLocation`; the dungeon payload is `DungeonLocation` |
| `FairyFountain`, `fairyFountainOf`, `fountainFairyReachable` | `FairyFountain` (`HYRULE_FIELD`, …), `FAIRY_FOUNTAIN_NAMES`, `fairy_fountain_of -> FairyFountain?` (`NO_FAIRY_FOUNTAIN~`), `fountain_fairy_reachable` |
| `check(s, rule)` | `check(State*, LocationRule)` |

## Differences from Zig

- **None in the rules.** `test/logic/logic_zig_parity_test.c3` rebuilds, line for line, the output of a Zig harness
  importing the reference's logic.zig and settings (`logic_zig_values.c3`): every enum name in order; `Options{}` and
  `fromSettings` for the defaults, every preset, every option of the six choices it reads, each switch flipped and a
  few numbers; and for 48 random option sets (key rings, boss keys, start adult, child only included) × 6 random item
  states: the six tier counts and 608 results (every derived rule, special, region access/extra at both ages, fountain,
  primitive, `check` on every rule kind and 48 random overworld rules, the uncached rules, and a fresh clone asked in
  reverse order). Harness and generator: shared notes folder, `logic-parity/`.
- The Zig file's 11 tests are in `test/logic/logic_test.c3`, plus tests of the lookups and defaults.
- Zig's `?T` results are optionals with the faults named above.
- `State.add` on a count already at 65535: Zig traps (Debug), C3 wraps. Unreachable (no item table holds that many).
- `new_state` doesn't fail (C3 allocation panics on out-of-memory instead of returning `error.OutOfMemory`).
- `State.deinit` also empties `counts`.

## Gotchas

- Enum constants that share a name across enums (`ADULT` in `Derived`, `Special` and `Age`; `HYRULE_FIELD` in
  `Region` and `FairyFountain`; `BOOMERANG`/`HOOKSHOT` in `Item` and `GsTool`) resolve by the parameter type; where the
  type can't be inferred write `Item.HOOKSHOT`. `MEDALLIONS` is both the `Item[6]` constant and a `Bridge` value: in a
  `switch` on a `Bridge` write `case Bridge.MEDALLIONS`.
- `Options` has no field defaults: always start from `default_options()`; a zeroed `Options` has
  `bag_bombs_no_bracelet` and `saria_song_ocarina` false and bridge counts 0, unlike Zig's `Options{}`.
- A `State` points at its `Options`: changing the options needs `clear_cache()` before the next `is` (as in Zig).
- In tests, don't name a module `...::logic` (`logic::foo` would resolve to it).
