# goggles::generator::gamedata (row 55, src/generator/gamedata.zig): notes for fill, textpatches, npcdialogs, qol, storyskip, teststart, keyitems, progressive_pickups and patches

`import goggles::generator::gamedata;` Edits to the new save's defaults (GameData/GameDataList): plain Bool/Int/Enum
defaults, new computed (BoolExp) flags, new saved flags, the Rainbow Bridge formulas, pot and fountain fairy save keys,
and a per-world probe of the unchanged save data. Tests: `test/generator/gamedata_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `PatchError!T` | `T?` with `patchset::NOT_AS_EXPECTED`, `bytes::INVALID_DATA`, `world::GAME_FILES` (as patchset) |
| constants (`forest_exit`, `zora_open`, `bridge_medallions`, `mask_quest_enum`, `saria_gate_new`, ...) | UPPER_CASE (`FOREST_EXIT`, `ZORA_OPEN`, `BRIDGE_MEDALLIONS`, `MASK_QUEST_ENUM`, `SARIA_GATE_NEW`, ...), same values |
| `QuestStep{exp, step}`, `EnumStep{name, value}` | same |
| `BridgeNeeds{medallions: ?i64, stones, tokens: ?i64}` | `BridgeNeeds{has_medallions, medallions, stones, has_tokens, tokens}` (zeroed = Zig's `.{}`) |
| `BridgeNeeds.of(mode, m, t)` / `needs.any()` | `gamedata::bridge_needs_of(mode, m, t)` / `needs.asks_anything()` |
| `bridge_max_entries` | `BRIDGE_MAX_ENTRIES` (`usz`) |
| `RowKind` (`.Bool, .BoolExp, .Int, .Enum, .Struct, .String64Array, .other`) | `RowKind` (`BOOL, BOOL_EXP, INT, ENUM, STRUCT, STRING64_ARRAY, OTHER`); `@tagName(k)` -> `k.tag_name()` (Zig's names) |
| private `Row{kind, kind_name, row}` | `SaveDataRow` (public: the index is a public field) |
| `GameDataPatcher.init(a, rel, original, ?dict, progress)` | `gamedata::patcher_init(a, rel, original, dictionary, progress)` -> `GameDataPatcher?` (`zstd::NO_DICTIONARY` for none) |
| `gd.index` (`AutoHashMap(u64, Row)`) | `gd.index` (`HashMap{ulong, SaveDataRow}`) |
| `hasFlag`, `flagKind` (`?RowKind`), `enumValueNames` (`?[]const Value`), `isBool` | `has_flag`, `flag_kind -> RowKind?`, `enum_value_names -> byml::Value[]?` (fault `gamedata::NO_SUCH_FLAG`), `is_bool` |
| `setBool`, `setStringArray`, `setInt`, `setIntByHash`, `setQuestStep`, `setEnum`, `grantItem` | `set_bool`, `set_string_array`, `set_int`, `set_int_by_hash`, `set_quest_step`, `set_enum`, `grant_item` (all `bool?`) |
| `rainbowBridge(needs)` | `rainbow_bridge(needs)` |
| `addSavedBool(name, default, ?like)` | `add_saved_bool(name, default_value, like = {})`: leave `like` out for Zig's `null` |
| `addSavedIntInFile`, `addIsGetMember`, `addTempInt`, `addBoolExpAny`, `addShopPresence` | `add_saved_int_in_file`, `add_is_get_member`, `add_temp_int` (`void?`), `add_bool_exp_any(name, String[])`, `add_shop_presence` |
| `addRollingGoronFlags`, `rollingGoronFlagsPossible` | `add_rolling_goron_flags`, `rolling_goron_flags_possible` |
| `pouchCountRow(actor)` (`?*Dict`) | `pouch_count_row(actor)` -> `byml::Dict*` (null = none) |
| `finish(patches)` | `finish(PatchSet*)` |
| `Probe`, `probeOf(world)` | `Probe`, `gamedata::probe_of(World*)` -> `GameDataPatcher*?` (kept in `world.probe`, freed by `world.free()`) |
| `isGetExists`, `rollingGoronFixPossible`, `boolExists`, `pouchEntryExists` | `is_get_exists`, `rolling_goron_fix_possible`, `bool_exists`, `pouch_entry_exists` (all `bool?`) |
| `PotKeyResets`, `changePotKeyResets(world, patches, perm, area, progress)` | same struct; `change_pot_key_resets(World*, PatchSet*, ulong[], ulong[], Progress*)` |
| `FountainFairyKeys`, `fountainFairyKeysKeptForGood` | same struct; `fountain_fairy_keys_kept_for_good(World*, PatchSet*, ulong[], Progress*)` |
| private `objectKeyRowIndexFor`, `fountainFairyKeptGoneResetOf`, `permanentResetOf`, `areaEntryResetOf` | public for the tests: `object_key_row_index_for` (returns `sz`), `fountain_fairy_kept_gone_reset_of`, `permanent_reset_of`, `area_entry_reset_of` |
| `ChangeKind` (`.bool_flag` ...) | `ChangeKind` (`BOOL_FLAG, INT_FLAG, QUEST, ENUM_VALUE, STRING_ARRAY, ITEM, NEW_EXP`) |
| `Change{kind, flag, bool_value = true, int_value = 0, text = "", flags = &.{}}` | `Change{kind, flag, bool_value, int_value, text, flags}`: **no field defaults, a zeroed `bool_value` is false**; build with `bool_change(flag, value = true)`, `int_change`, `quest_change`, `enum_change`, `string_array_change`, `item_change`, `new_exp_change` |
| `plannedChanges(a, st, ocarina_bridge_patched)` | `planned_changes(Allocator, Settings*, bool)` -> `Change[]` (in the allocator; pass an arena or `tmem`) |
| `ShopPresence{name, condition, negated, owned}` | same |
| `apply(a, world, patches, st, progress, bridge_ok, start_items, presences, test_changes)` | `apply(Allocator, World*, PatchSet*, Settings*, Progress*, bool, String[], ShopPresence[], Change[])` -> `bool?` |

Memory: like Zig, a patcher's tree, index and new rows live in the allocator given (an arena: patches.allocator or the
probe's own arena) and are never freed one by one. Dictionary keys are not copied, so names passed to the `add_*`
methods only need to outlive the hashing (the rows store hashes, not names).

## Differences from Zig

- **None in the bytes or messages.** A throwaway Zig program built from the frozen sources
  (`gamedata-parity-harness.zig` in the thread's notes; built like the hardcore harness) ran on the extracted romfs:
  `apply` in 19 scenarios (defaults; every option on with start items, shop shelves and a test plan's changes, several
  of them bad; the bridge with 0-7 Medallions, Stones, tokens, All Tokens, Rewards, an unknown requirement; closed Deku
  with Kaepora; an impossible shop shelf; apply twice), two planned-change lists, the pot and fountain fairy keys, the
  probes and the patcher methods keyitems / progressive_pickups use. 908 lines; `the_romfs_scenario_comes_out_as_zigs`
  rebuilds them and matches their length and FNV-1a.
- No baseline seed isolates this module's output (every seed's GameDataList also carries fill's shop shelves and the
  other steps' edits), so the seed-level check waits for patches.
- `Change` has no field defaults (C3 structs have none): use the builders, or set `bool_value = true` in a constant
  table (teststart's `adult_start_changes` relied on Zig's default for `door_opened_flag`).
- `add_saved_bool`'s `like` is a default argument (a null String) instead of Zig's optional.
- The "IsGet.<actor>" names of `add_is_get_member`, `is_get_exists` and `pouch_entry_exists` go into a 256-byte stack
  buffer as Zig's did; a longer actor gives the same refusal (NOT_AS_EXPECTED / false).
- The probe's arena is a `DynamicArenaAllocator` over `world.gpa` (1 MiB pages).

## For the callers

- **fill**: `gamedata::pouch_entry_exists(world, actor)!` and `gamedata::is_get_exists(world, actor)!` (first call reads
  the probe; later calls are lookups).
- **textpatches**: `bridge_needs_of(...)`, `BRIDGE_MEDALLIONS`, `BRIDGE_STONES`, `BRIDGE_STATUS_INTS`,
  `BRIDGE_LIGHT_ARROWS`, `BRIDGE_BOW`, `TOKEN_COUNT`; test `needs.has_medallions` where Zig tested `medallions != null`.
- **npcdialogs**: `GameDataPatcher* probe = gamedata::probe_of(world)!;` then `if (try kind = probe.flag_kind(flag))`
  and `kind == BOOL` -> `gamedata::bool_change(flag)`.
- **qol**: `SARIA_GATE_OLD`/`SARIA_GATE_NEW`, `ZORA_OPEN_QUEST_STEP`, `BRIDGE_QUEST_EXP`, `ROLLING_GORON_PENDING_EXP`,
  `FIRE_QUEST_PAST_STOP_EXP`, `FIRE_QUEST_PAST_TALK_EXP`.
- **storyskip**: `gamedata::bool_exists(world, name)!`.
- **teststart**: `probe_of`, `flag_kind` / `enum_value_names`, `RowKind.tag_name()`, the `*_change` builders.
- **keyitems / progressive_pickups**: `patcher_init(patches.allocator, rel, original.data, original.dictionary,
  progress)!`, `add_saved_bool(flag, false, isget_template)`, `add_is_get_member(actor)`, `add_saved_bool(applied,
  false)`, `finish(patches)`.
- **patches**: `change_pot_key_resets`, `fountain_fairy_keys_kept_for_good`, `rolling_goron_fix_possible`, and `apply`
  with `patches.allocator` (Zig passed its scratch allocator `s`).
