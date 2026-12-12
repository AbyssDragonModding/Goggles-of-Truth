# goggles::generator::fill (row 56, src/generator/fill.zig): notes for hints, npcrewards, progressive_pickups, patches and generator

`import goggles::generator::fill;` Item placement. `Plan` works out which locations are shuffled with the settings,
the item pool (key rings, progressive lines, the starting inventory, Barren Dungeons, shop shelves and prices, scrub
prices, exclusions, Item Restrictions, test placements) and which item each spot may take; `Filler` places the pool
with the assumed fill (dungeon items, then rewards, songs and other progression, then junk). Tests:
`test/generator/fill_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `FillError!T` | `T?`: `fill::PLACEMENT_FAILED` (another attempt may work; the Progress has the reason), plus the gamedata faults passed on (`patchset::NOT_AS_EXPECTED`, `bytes::INVALID_DATA`, `world::GAME_FILES`). No OutOfMemory (C3 allocators panic) |
| `?ItemId` (in `fixed`, `forced`, `Filler.placed`, `contents()`) | `ItemId` with `fill::NO_ITEM` (0xFFFF) for null |
| `?i64` (`shop_prices`, `scrub_prices`) | `long` with `fill::NO_PRICE` (`long` minimum) for null |
| `?[]const u8` results (`replacementForUselessItem`, `ownedOnceActor`, `nativeDrop`, `applyTestPlacements`) | `String`, a null String (`.ptr == null`) for null |
| `?*const Chain` (`progressiveChainOf`) | `Chain*`, null for none |
| constants (`shop_forbidden`, `magic_arrows`, `shop_price`, `child_wallet`, `upgrades`, `rewards`, `start_locations`, `rauru_location`, `barren_candidates`, `open_dmt_letter_junk`, `skip_zelda_egg_junk`, `refill_fallback`, `gv_silver_boulder_chest_id`, `colossus_hand_chest_ids`, ...) | UPPER_CASE, same values |
| `replacementForUselessItem`, `refillContainer`, `categoryShuffled`, `canGiveProgressive`, `isGroundSpot`, `dropsTokenPickup`, `progressiveChainOf`, `isSong`, `isHeartItem`, `isReward` | snake_case, same arguments (`Settings*`, `Location*`) |
| `DungeonItem` (`.small_keys, .boss_keys, .maps_compasses`), `ownDungeonModeShuffles`, `dungeonItemType` (`?DungeonItem`) | `DungeonItem` (`SMALL_KEYS, BOSS_KEYS, MAPS_COMPASSES`), `own_dungeon_mode_shuffles`, `dungeon_item_type -> DungeonItem?` |
| `startsAsAdult`, `keyRingMode`, `bossKeyItemMode` | `starts_as_adult`, `key_ring_mode`, `boss_key_item_mode` |
| `Plan.ownDungeonItemFitsLocation(loc, name)` | module function `fill::own_dungeon_item_fits_location(Location*, String)` |
| `locationRuleFor(loc, items)`, `isDekuSlingshotChest` | `location_rule_for(Location*, ItemTable*) -> LocationRule`, `is_deku_slingshot_chest` |
| `std.mem.order(u8, a, b)` (sort orders) | `fill::compare_bytes(a, b) -> int` (public: the spoiler and hints sort with it) |
| `Plan.init(a, world, st, seed_key)` (`*Plan`) | `fill::plan_init(Allocator, World*, Settings*, String) -> Plan*?` |
| `Plan` fields | same names; `shuffled` is `List{usz}`, `pool` `List{ItemId}`, `restrictions` `List{ResolvedRestriction}`, `restriction_problems` / `exclusion_ignored` `List{String}`; `copies: ?Map` -> `has_copies` + `copies`; `chosen_settings: ?*Settings` -> `Settings*` (null = `st`) |
| `plan.applyTestPlacements(requests)` (`?[]const u8` problem) | `plan.apply_test_placements(TestPlacement[]) -> String?`: a null String when every request fits, else the problem |
| `location`, `itemName`, `isJunk`, `countUserExcluded`, `reachable`, `isRestricted`, `allowed` | snake_case; `allowed -> bool?` |
| `grantable`, `soldOnce`, `ownedOnceActor`, `seedItemCopies` | `grantable -> bool?`, `sold_once -> bool?`, `owned_once_actor -> String?` (null String: none), `seed_item_copies` |
| `nativeDrop`, `gsRefuses`, `mustBeFoundAsChild` | `native_drop -> String`, `gs_refuses -> bool`, `must_be_found_as_child -> bool` (no fault: they can't fail) |
| `Sweep{state, got, spheres}` | same (`spheres` is `List{List{usz}}`, alias `Sphere = List{usz}`) |
| `Filler.init(a, plan, seed, progress)` | `fill::filler_init(Allocator, Plan*, ulong, Progress*) -> Filler` |
| `filler.run()`, `contents()`, `sweep(base, items_at)`, `sweepWith(base, items_at, options)` | `run() -> void?`, `contents() -> ItemId[]`, `sweep(ItemId[], ItemId[]) -> Sweep`, `sweep_with(..., Options*)` |

## For the callers

- **Memory:** everything a Plan or a Filler makes (arrays, lists, caches, messages) lives in the allocator given to
  `plan_init` / `filler_init` and is never freed one by one, as in Zig's generation arena. Pass an arena (a
  `DynamicArenaAllocator`); the lists are initialised with it, never left zeroed (a zeroed C3 List would allocate on
  `tmem`).
- **The generator's flow** (Zig generator.zig, reproduced in the test's `dump_seed` and in `fill_dump.c3` in the
  thread's notes): `seed_key = "<logic_version>|<seed>|<settings string>"`; `randomize::roll_random_choices`; if
  `starts_as_adult` and Open Forest isn't open, set it open and add the roll "Kokiri Forest" / "Open (adult start)";
  `plan_init`; set `chosen_settings` / `random_rolls`; test placements; a probe `filler_init(.., 0, ..)` sweep of every
  logic item (pool items `logic::is_read_by_logic`, plus the fixed ones) marks the shuffled spots nothing reaches as
  excluded (not with No Logic); then up to 40 attempts, each `filler_init(a, plan, rng::from_text(seed_key).next(), ..)`
  on one stream, retrying on `PLACEMENT_FAILED`, an unbeatable seed (`!sweep.state.is(WIN)`) or, with Guarantee
  Reachable Locations: All, a non-excluded shuffled spot the sweep misses.
- A plan interns item names (progressive lines) into `world.items`, as Zig's does: a World reused for another seed
  numbers those items differently (same placements and spoiler, other ItemIds). The parity outputs load a fresh
  World per seed.
- The `Progress` given to the Filler gets the failure text (`progress.fail`); read it with `failure_message()` right
  after the fault.
- `Plan.allowed`, `grantable`, `sold_once` and `owned_once_actor` can fail with the gamedata faults (they read the
  save data probe through `gamedata::is_get_exists` / `pouch_entry_exists`).

## Differences from Zig

- **None in the placements.** Every random draw is made in the same order from the same streams (`stream_for(prefix,
  seed_key)` reproduces Zig's 1024-byte `bufPrint` fallback; the barren dungeon shuffle is Zig's own Fisher-Yates
  loop), and every sort is stable (`mergesort`, as Zig's `std.mem.sort`).
- Checked against a throwaway Zig program built from the frozen sources (`fill_dump.zig` in the thread's notes; built
  like the hardcore harness), which writes the plan (pool, shuffled spots, fixed and forced items, prices, wallets,
  every flag list, restrictions and their problems, ignored exclusions, barren dungeons, displaced items, starting
  inventory and unknown names), each attempt's failure, every placement, the spoiler's "This seed", "Playthrough" and
  "Locations" sections and the per-item queries (grantable, sold once, Gold Skulltula refuses, child only, owned-once
  actor, native drop, progressive line). The C3 copy (`fill_dump.c3`) gave byte-identical output for:
  - all 75 baseline seeds (`docs/BASELINE.md`): placements, "This seed", "Playthrough" and "Locations" also equal the
    corpus's `placement.json` and `spoiler.txt`;
  - 300 random setting combinations (each changing a random 8-40 % of the 77 choice, number and on/off settings, with
    random starting inventories, exclusions and Item Restrictions, unknown names included, and random test
    placements): every value of every setting fill reads appears; 234 finished, 11 needed a second attempt, 2 failed
    all 40 attempts, 64 test placements were refused (all five refusal messages);
  - those 234 settings again, each with 1-5 test placements taken from its own pool and shuffled spots: 156 placed
    (2 on a second attempt), 26 failed all attempts, 52 refused.
  `the_fill_comes_out_as_zigs` reruns a few of them on the extracted romfs and matches their length and FNV-1a.
- Zig's optionals are sentinels (above). `Filler.contents`, `sweep`, `sweep_with`, `native_drop`, `gs_refuses` and
  `Filler.place` can't fail in C3 (Zig's only error there was OutOfMemory).
- `key_pool` fails with `PLACEMENT_FAILED` without a message, as Zig's did.
- Speed: one seed's plan and fill take about 0.3 s in a release build (Zig: about 0.15 s); not tuned yet.
