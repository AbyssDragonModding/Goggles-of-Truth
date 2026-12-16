# goggles::generator::basebags (row 65, src/generator/basebags.zig): notes for patches, faststart and logic/progressive

`import goggles::generator::basebags;` Every seed: ActionGuide's two hooked entries (ActionGuide, every item get's end;
ActionGuideForShop, every purchase's) first check, for the Slingshot and then the Bow, "got the weapon and own none of
its three bags?" and then add the base bag and 30 of its ammo. Tests: `test/generator/basebags_test.c3` (the Zig
test, plus a second-run refusal) and `test/generator/pedestal_basebags_parity_test.c3` (romfs scenarios).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `WeaponBags{weapon, stem, bags: [3][]const u8, ammo, ammo_count: i32}` | same fields (`String[3] bags`, `int ammo_count`) |
| `weapon_bags` | `WEAPON_BAGS` (`WeaponBags[2]`: Slingshot, Bow) |
| `baseBagOf(actor) ?[]const u8` | `base_bag_of(String) -> String` (`NO_BASE_BAG`, a null String, when not the Slingshot or the Bow: test `.ptr == null`) |
| `action_guide_flow` | `ACTION_GUIDE_FLOW_PATH` |
| `addHook(a, data, progress) PatchError![]u8` | `add_hook(Allocator, char[] data, Progress*) -> char[]?` |
| `added_prefix`, `pouch_actor_name` | `ADDED_PREFIX`, `POUCH_ACTOR_NAME` (public); the rest (`HOOKED_ENTRIES`, cases, `HookCalls`, `add_weapon_check`, `silent_add_params` (Zig `addParams`), `pouch_switch`, `bool_switch`) are `@local` |

`add_hook` returns the new flow's bytes (allocated with the allocator given, as `flows::write_back`) or
`patchset::NOT_AS_EXPECTED` with Zig's failure message: `ActionGuide already has the base bag checks` (any event
named `RandoBaseBag...`), `ActionGuide has no <entry> entry`, `ActionGuide's <entry> entry is empty`, plus the `flows`
helpers' (`actor PouchSystemActor not in ActionGuide`, `ActionGuide is not a readable event flow`, ...). The caller
(patches.zig, not translated yet) reads `ACTION_GUIDE_FLOW_PATH`, calls `add_hook` after the key-item and progressive
hooks, and turns a refusal into its SettingFailed message.

Added event names, per weapon stem (`SlingShot`, `Bow`) and entry suffix (`""`, `"_Shop"`), in the order they are
added: `RandoBaseBagAmmo_<stem><suffix>`, `...Give_...`, `...Owns_<stem>3...`, `Owns_<stem>2`, `Owns_<stem>1`,
`...Got_...`; the Bow's events are made first, so the Slingshot's check comes first in the entry.

## Differences from Zig

- **None in the bytes until 0.9.0.** On the real ActionGuide (and on three changed copies) the emitted file and failure
  messages matched the Zig harness line for line (see docs/api/pedestal.md, which shares the scenario test). Since
  0.9.0 the hooked ActionGuide is C3's own (the scenario test pins its new digest): see below.

## Deku Sticks and Nuts (0.9.0, C3 only)

`AMMO_BAGS` lists the ammo with no weapon of its own: Deku Sticks (base bag `Item_StickBag_Small`, 10) and Deku Nuts
(`Item_NutBag_Small`, 20), with the names their items are got under (`got_actors`: the chests' and hand-overs'
bundle, the single item, the one lying around). In the `ActionGuide` entry only (it has the got item's `ActorName`;
the shop entry doesn't), `add_hook` puts in front of the weapons' checks:

- `RandoBaseBagKeepGotName`: `GameDataActor.EventTriggerSetGameDataString64 {GameDataName = GOT_ACTOR_NAME, Index = -1,
  Value = argument ActorName}`;
- per ammo, `RandoBaseBagGot_<stem><1..3>`: `EventQueryIsGameDataString64` on each name (case 0 equal, 1 not; read
  from DisplayShop's real cases) -> `Owns_<stem><1..3>` (as the weapons') -> `Give_<stem>` (the base bag) ->
  `Ammo_<stem>` (its capacity) -> the next check.

`GOT_ACTOR_NAME` (`Rando_ActionGuide_GotActorName`) is added to the save data by
`gamedata::GameDataPatcher.add_temp_string64`, shaped like `Shop_SelectItemName` (an unsaved String64: the call
refuses with NOT_AS_EXPECTED otherwise). `brings_its_bag(item)` tells patches that a stick or nut bundle's chest needn't
check for the bag (Refills Need Their Item); the fill still places them as before, so placements don't change.
- `base_bag_of` returns a null String instead of Zig's null.
