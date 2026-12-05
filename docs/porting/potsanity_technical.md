# Potsanity: technical reference

How Goggles of Truth (a Zig randomizer for the Switch 2 remake of Ocarina of Time) turns the game's breakable pots
into checks. This is the "what and why" reference: the game data, every file edit, and the reasons behind them. The
companion **Potsanity porting guide** (`docs/porting/potsanity.md`) shows how to rebuild it in Python.

Everything here was checked against the code on branch `0.8.x-dev` (release 0.8.7 in progress, placement version
0.8.6) and against the game dump (romfs with `GameDataList.Product.110`). File and function names are given so you can
read the original; line numbers are left out on purpose. Where older notes disagree with the code, the code wins, and
section 11 lists those disagreements.

The setting is **Potsanity** (`shuffle_pots`), released in 0.8.6.

---

## 1. Summary

- A pot is a check when it is a plain breakable pot (`Obj_Pot_A_01` to `Obj_Pot_A_08`) whose placement hash has a
  save key in `GameData/GameDataList` (`Bool64bitKey`). Adult pots of the two areas with an `_Adult_Alternative`
  stage version (Kakariko Village, Zora's Domain) are left out.
- That gives **474 checks**: 313 in dungeons, 161 in the overworld (counted by the build's own `goggles_cli
  dump-world` on the 1.1.0 romfs; section 4 has the table).
- A shuffled pot's placement gets a new drop (`Dynamic.Drop__DropActor`), loses its drop table, becomes a copy of
  its pot actor that **doesn't respawn** (`Obj_RandoPot_A_0N`), and is **scaled to 1.15**, which is the only visual
  tell.
- The pot's **own save key** (its placement hash) is made permanent in `GameDataList` (ResetTypeValue 88 → 24). That
  is the "collected once" mechanism: the pot stays broken, so its item can't drop again.
- The drop is an ordinary **world pickup** that falls to the floor and is collected by walking into it. It is *not*
  a Gold Skulltula token-style pickup, and nothing uses the "hash ^ 2" key (section 11).
- Logic: the same rules as any other location in that area (dungeon: the whole dungeon; overworld: the area's
  "hidden spots" requirement). There is no pot-specific rule.
- Fill: pots are ground spots. They take any item, including progressive items and their own dungeon's small keys,
  but never that dungeon's map, compass or boss key.

---

## 2. Game data

### 2.1 Stage files

Stages are `Banc/<Folder>/<File>.bcett.byml.zs`: zstd-compressed BYML (the zstd dictionaries are in
`Pack/ZsDic.pack.zs`). The root is a dict whose `Actors` array holds one dict per placement. A typical pot (Market,
child file, from the dump):

```yaml
- Dynamic:
    Drop__DropTable: None
    DefaultDungeonRoomIndex: 3      # dungeons only
  Gyaml: Obj_Pot_A_01
  Hash: 2165030477346767192         # u64 placement id, also Phive.Placement.ID
  IsPhysicsStable: true
  Phive: { Placement: { ID: 2165030477346767192 } }
  Rotate: [-3.141541, -0.03892254, 3.141501]
  SRTHash: 757922725
  Translate: [17.23286, 102.8719, 61.82808]
```

Fields the feature reads:

| Field | Use |
| --- | --- |
| `Gyaml` | actor name: is it a breakable pot? |
| `Hash` | placement id, read as u64 (BYML stores it as U64; a signed reader must mask with `0xFFFF_FFFF_FFFF_FFFF`). It is the location id, the save key, and how the patcher finds the placement again. |
| `Dynamic.Drop__DropActor` | a fixed drop actor (`Obj_Rupee_Blue`, `Obj_Heart`...): the vanilla item |
| `Dynamic.Drop__DropTable` | a drop table name (`DropTable_Obj_Heart`, `None`...): the vanilla item when there is no drop actor |
| `Dynamic.DefaultDungeonRoomIndex` | room number, only for naming dungeon pots |
| `Translate` | position, only for sorting (and so for naming) |

Fields that exist on pots but aren't read or changed: `Rotate`, `SRTHash` (left as it is, even though `Scale` is
added), `IsPhysicsStable`, `Phive`, and on a few pots `Presence`, `Links`, `ExtraCreateRadius`. No pot placement has
a `Scale` in the vanilla game (dump: 0 of 508), so adding one replaces nothing.

Dump counts for the 508 plain-pot placements: 426 have `Dynamic`, 233 a `Drop__DropTable`, 100 a
`Drop__DropActor`, 313 a `DefaultDungeonRoomIndex`.

### 2.2 Which actors are pots (`world.isBreakablePot`)

Exactly `Obj_Pot_A_0` followed by one digit `1`..`8`, with nothing after it. Left out on purpose:

| Actor | Why |
| --- | --- |
| `Obj_Pot_A_02_Respawn`, `_05_Respawn`, `_07_Respawn`, `_08_Respawn` | come back at once (the supply pots before bosses) |
| `Obj_Pot_A_06_Dream` | the boss-rush `DreamWorld` copies |
| `Obj_ShadowTemple_SkullPot_A_01` | the Shadow Temple skull pots aren't plain breakable pots |
| Kakariko cooking pots | not breakable pots |

Folders `BancBasedResource`, `DreamWorld` and `SageRoom` are never scanned, and neither are `Demo_*` stage files.

### 2.3 The pot actor

`Pack/Actor/Obj_Pot_A_01.pack.zs` (SARC). Its ActorParam `Actor/Obj_Pot_A_01.engine__actor__ActorParam.bgyml`:

```yaml
$parent: Work/Actor/Pot.engine__actor__ActorParam.gyml
Components:
  ActorGameDataSetting: ?Component/ActorGameDataSetting/SupplyObject.game__component__ActorGameDataSetting.bgyml
  DropRef: ?Component/DropParam/Drop_ResourceSupply_00.game__component__DropParam.bgyml
  ModelInfoRef: ?Component/ModelInfo/Obj_Pot_A_01.engine__component__ModelInfo.bgyml
  PhysicsRef: ?Component/Physics/Obj_Pot_A_01.engine__component__PhysicsParam.bgyml
  # ... ChemicalRef, DeathRef, DestructionRef, ELinkRef, GameParameterTableRef, LifeRef, ...
```

The parent `Pot` param gives `AIInfoRef: ?AI/AIInfo/Obj_Pot...`, `LiftableRef: ?Component/LiftableParam/Pot_S...`
and so on. `ActorGameDataSetting` is the key part: `SupplyObject` lets a broken pot come back, and rupees use
`NoRespawn` (`Obj_Rupee_Green.pack`, in `Obj_Item_Base`'s ActorParam).

### 2.4 Save keys (`GameData/GameDataList.Product.110.byml.zs`)

`Data.Bool64bitKey` is a list of rows, one per placed object whose state a save can keep:

```yaml
- ExtraByte: 22
  Hash: 630840502432038415     # = the pot placement's Hash
  ResetTypeValue: 88
  SaveFileIndex: 0
```

- Every plain pot that is a check has a row with its own placement hash, ResetTypeValue **88** (dump: 499 of 508
  placements; all 499 are 88). `ExtraByte` varies by area and is never changed.
- The 9 plain pots without a row are all in `GanonCastle` (the collapse / tower stages). They are left out: nothing
  could keep them broken.
- ResetTypeValue bit **64** is what lets the key reset (the object comes back). Rupees' and chests' keys are 24, pots'
  are 88 = 24 | 64.
- Each pot also has a row for `hash ^ 2` with ResetTypeValue 24 (all 499). Rocks, grass, enemies and every Gold
  Skulltula have one too. Potsanity does **not** use it (section 11).

### 2.5 The player's save (`progress.sav`, for Track save)

Read only, in `platform/gamesave.zig`. A table of (u32 MurmurHash3 name hash, u32 value) pairs from 0x20; a pair with
hash 0 starts a section, and its value is the section type. Type **32** (Bool64bitKey) is one entry whose value is the
offset of a u64 list that runs to the end of the file: the keys of placed objects that are currently gone. A broken
pot's own placement hash is in that list. With the reset bit cleared it stays there for good.

---

## 3. Finding the locations (`src/game/world.zig`, `World.scanStages`)

1. Read every `Bool64bitKey` row's `Hash` from `GameDataList` (`savedObjectKeys`).
2. For each `Banc/<Folder>` (skipping the three folders above):
   - `has_adult_alternative` = some file name in the folder contains `_Adult_Alternative`. This is true only for
     `KakarikoVillage` and `ZoraDomain`.
3. For each `<File>.bcett.byml.zs` that isn't `Demo_*`, work out the ages:
   - In a dungeon folder: the dungeon's own ages (Deku Tree, Dodongo's Cavern, Jabu-Jabu and Bottom of the Well are
     child; Spirit Temple is both; the rest are adult).
   - Otherwise: adult if the *first* age marker in the file name is `_Adult`, child if it is `_Child`, both when there
     is none.
4. For each actor where `isBreakablePot(Gyaml)`:
   - skip it if its `Hash` isn't a saved key;
   - skip it if `has_adult_alternative` and the file is adult (both the `_Adult` and the `_Adult_Alternative` files).
     Why: each version places the adult pots with different hashes, and the logic doesn't know which version is
     loaded (it switches after a later quest step);
   - vanilla item = `potVanillaItem(Drop__DropActor, Drop__DropTable)` (section 5);
   - merge with any earlier placement of the same (folder, hash), adding the file's ages and a stage ref (file, hash).

In the real data every pot appears in exactly one file: child and adult files place "the same" pot with different
hashes. So an overworld pot is either child-only or adult-only, and each age's pot is a check of its own. Only
Hyrule Castle (no age marker in its file names) and the Spirit Temple (a both-ages dungeon) have both-ages pots.

### 3.1 Names and ids

- **id**: `stage:<Folder>:<hash in decimal>`, e.g. `stage:Market:2503132981930328096`. Stable across releases.
- **label** (`potLabel`): `Pot` in a dungeon; in the overworld `Child Pot` or `Adult Pot` by the merged ages, `Pot`
  when both.
- **name**: `<region name> <label> <n>[ (room <r>)]`. The region name comes from the game's own location text (the
  `Market` folder is "Hyrule Castle Town", `HountedWasteland` is "Mirage Desert", `InsideGanonCastle` is "Inside
  Ganondorf's Castle"). `n` counts per (folder, label) after sorting every scanned location by folder, then kind
  name, then room (none = 0), then position x, y, z rounded half-to-even to 2 decimals. The room suffix is only there
  when the placement has `DefaultDungeonRoomIndex`.

Examples: `Bottom of the Well Pot 3 (room 1)`, `Fire Temple Pot 15 (room 10)`, `Hyrule Castle Town Child Pot 16`,
`Zora River Child Pot 4`, `Hyrule Castle Pot 2`.

Category `pot`, kind `pot`. Lake Hylia and Lon Lon Ranch have no folder of their own: their pots are `Hyrule Field`
pots.

---

## 4. The 474 locations

| Folder (region name) | Pots | Ages |
| --- | --- | --- |
| ShadowTemple (Shadow Temple) | 60 | adult |
| Market (Hyrule Castle Town) | 54 | 50 child, 4 adult |
| BottomOfTheWell (Bottom of the Well) | 42 | child |
| InsideGanonCastle (Inside Ganondorf's Castle) | 40 | adult |
| DodongoCavern (Dodongo Cavern) | 37 | child |
| SpiritTemple (Spirit Temple) | 30 | both |
| ForestTemple (Forest Temple) | 28 | adult |
| WaterTemple (Water Temple) | 24 | adult |
| InsideJabuJabuBelly (Lord Jabu-Jabu's Belly) | 19 | child |
| FireTemple (Fire Temple) | 18 | adult |
| GerudoFortress (Gerudo Fortress) | 15 | adult |
| IceCavern (Ice Cavern) | 15 | adult |
| GoronCity (Goron City) | 13 | 8 child, 5 adult |
| HyruleField (Hyrule Field, with Lake Hylia and Lon Lon Ranch) | 11 | 9 child, 2 adult |
| KakarikoVillage (Kakariko Village) | 10 | child (adult left out) |
| GerudoValley (Gerudo Valley) | 8 | 4 child, 4 adult |
| HountedWasteland (Mirage Desert) | 8 | 4 child, 4 adult |
| KokiriForest (Kokiri Forest) | 8 | 4 child, 4 adult |
| ZoraFountain (Zora Fountain) | 8 | 6 child, 2 adult |
| ZoraRiver (Zora River) | 8 | 4 child, 4 adult |
| DeathMountainCrater (Death Mountain Crater) | 7 | 5 child, 2 adult |
| HyruleCastle (Hyrule Castle) | 6 | both |
| ZoraDomain (Zora Domain) | 5 | child (adult left out) |

Left out of the 508 plain-pot placements: 25 adult pots in the two Alternative areas (Kakariko 20, Zora's Domain 5)
and 9 pots without a save key (Ganon's Castle). 508 − 25 − 9 = 474.

The 0.8.6 changelog gives no count. Older notes that mention 549 or ~515 pots are counts from before the save-key
and Alternative filters, or counts of other things: use 474.

---

## 5. Vanilla drop (`world.potVanillaItem`)

The vanilla item only decides what goes into the item pool (all of it junk). The rule:

1. If `Drop__DropActor` is one of these, its item:

   | Drop actor | Item key |
   | --- | --- |
   | `Obj_Rupee_Green` / `_Blue` / `_Red` | `Rupee_Green` / `Rupee_Blue` / `Rupee_Red` |
   | `Obj_Heart`, `Obj_Fairy` | `Heart` |
   | `Obj_MagicJar_Small` | `MagicJar_Small` |
   | `Obj_Bomb` | `BombBundle_Small` |
   | `Obj_ArrowBundle_Small` | `ArrowBundle_Small` |
   | `Obj_DekuStick` | `DekuStickBundle_Small` |

2. Else, if `Drop__DropTable` *contains*, in this order: `Heart` → `Heart`, `MagicJar` → `MagicJar_Small`, `Bomb` →
   `BombBundle_Small`, `DekuStick` → `DekuStickBundle_Small`, `RangeWeapon` → `ArrowBundle_Small`.
3. Else `Rupee_Green`. That covers no drop at all, `None`, and tables such as `Drop_ResourceSupply_BeforeBoss`. A pot
   with no drop falls back to the pot's own `DropRef` table (`Drop_ResourceSupply_00`) in the game.

Note the order: a pot with `Drop__DropActor: Obj_Rupee_Blue` **and** `Drop__DropTable: DropTable_Obj_Heart` (2 in
the dump) counts as `Rupee_Blue`. And `Drop_ResourceSupply_BeforeBoss_HeartBomb` contains `Heart` first, so it is
`Heart`.

Result over the 474: Rupee_Green 257, Heart 93, MagicJar_Small 54, Rupee_Blue 28, ArrowBundle_Small 26,
BombBundle_Small 9, DekuStickBundle_Small 5, Rupee_Red 2.

---

## 6. Settings, pool and presets

- `shuffle_pots` (`src/settings/table.zig`): boolean, Items tab, group "Shuffled Locations", label "Potsanity",
  default **off**. Its tooltip warns that the item is found once, so don't throw the pot off a ledge or into water
  or lava, and that adult Kakariko and adult Zora's Domain pots are left out.
- Presets: Beginner off, Standard off, **Expert on**, **Hell on**, Race off. (Expert turning it on is in the 0.8.6
  changelog.)
- `Plan.isShuffledLocation`: category `pot` is shuffled when `shuffle_pots` is on. Each shuffled location adds its
  vanilla item to the pool (`Plan.init`), so the setting adds 474 locations and 474 junk items.
- With the setting off, pot locations still exist in the world (they are scanned either way) but aren't shuffled and
  aren't patched.

### 6.1 Placement version

Pot locations take part in the fill only when the setting is on, but they are scanned every time. Adding the scan in
0.8.6 changed placements for every seed, because the location list and the random stream both changed. The 0.8.6
changelog says "New placement version 0.8.6", and `src/version.zig` keeps `placement_version = "0.8.6"` for 0.8.7.

Anything that changes the pot list, their order, their names or their vanilla items changes placements and needs a
new placement version. That includes the save-key filter, the Alternative filter and `potVanillaItem`. The patch-side
details (the 1.15 scale, the drop-pickup builder, the save-key edit) don't change placements.

---

## 7. Logic (`fill.locationRuleFor`, `src/logic/logic.zig`)

Pots get no rule of their own. `locationRuleFor` gives:

- **Dungeon pots**: `.dungeon` with the dungeon's "done" rule (`dungeonRule`: `deku_done`, `dodongo_done`... for
  Inside Ganon's Castle `ganon_done`), with no extra tool. A pot is in logic once the whole dungeon is.
- **Overworld pots**: `.overworld` with the region, the pot's ages, and the region's `regionExtra` at that age, after
  `regionAccess`:

| Region | Child pots need | Adult pots need |
| --- | --- | --- |
| Kokiri Forest | bombs and Song of Storms | the same (as adult) |
| Hyrule Field | bombs and a scale | bombs, a scale and a hookshot |
| Hyrule Castle Town (Market) | reach it | reach it |
| Hyrule Castle | bombs | bombs |
| Kakariko Village | bombs | (no adult pots) |
| Goron City | bombs | bombs and Silver Gauntlets (`str2`) |
| Death Mountain Crater | bombs | bombs, Goron Tunic and a hookshot |
| Zora River | bombs | bombs and Hover Boots |
| Zora Domain | reach it | (no adult pots) |
| Zora Fountain | a scale | Iron Boots |
| Gerudo Valley | bombs and a scale | bombs, Megaton Hammer and a hookshot |
| Gerudo Fortress | (no child pots) | a hookshot and the Gerudo card |
| Mirage Desert | **never** (child Link can't reach the region) | reach it |

"Bombs" for child Link is `childBombs` (a bag, plus the Goron Bracelet unless the bomb patch makes bag bombs
liftable without it). For adult Link it is `bombs`.

This is the grotto/hidden-spot requirement each region was written with, and it is much stricter than most pots
need: the Market and Kakariko pots stand in the open. Effects:

- Items on overworld pots come late in a seed.
- The 4 child pots in Mirage Desert are never in logic, so the fill never puts progression there.
- The 0.8.6 hand-over note mentions a short-lived `logic.childBreaksPots` (Kokiri Sword, Slingshot, Boomerang or
  bombs). It was removed once pots became liftable again: child Link can always break a pot by lifting and throwing
  it. **No pot rule exists in the current code.**

---

## 8. Fill rules (`src/generator/fill.zig`)

- `isGroundSpot` includes `.pot`, so `canGiveProgressive` is true. A progressive item on a pot drops its line's own
  stand-in pickup (`Chain.ground_pickup_item`; see the Progressive Items guide).
- `dropsTokenPickup` is only for Gold Skulltulas, so `gsRefuses` doesn't apply. A pot drops an ordinary world pickup,
  which every item has, so **any junk can go on a pot**. There is no rule that keeps pots for junk or keeps junk off
  pots.
- `ownDungeonItemFitsLocation`: a dungeon's own small keys may be in its pots; its own map, compass and boss key only
  in its chests (the game only credits those through a chest's opening). Another dungeon's items, and own-dungeon
  items in overworld pots, are refused.
- The general rules apply as everywhere: the first Bomb Bag is never behind a bombable rock
  (`markSpotsBehindBombRocks`; with the logic above that is most overworld pots), magic arrows only where the Bow is
  needed, child-only items only where child Link reaches by himself, Item Restrictions, exclusions, and Barren
  Dungeons (a barren dungeon's pots take rupees).
- Key rings and boss keys in "Any Dungeon" mode can go in dungeon pots but not overworld pots, by the usual key-item
  rule.

---

## 9. Patching

### 9.1 Which pots are edited (`patches.writePatches`)

A shuffled pot whose placed item **equals its vanilla item** is skipped (the general "item == vanilla" rule): it
stays a plain respawning pot with its normal drop and no size change. Every other shuffled pot gets an edit on its
one stage ref, matched by `Hash`, applied by `patchActor`'s `.pot` branch.

### 9.2 The placement edit (`patchActor`, `.pot`)

```
Dynamic.Drop__DropActor = potDropActor(worldActor)      # set (added if missing)
Dynamic.Drop__DropTable                                 # removed
Gyaml  = oneTimePot(Gyaml)                              # Obj_Pot_A_0N -> Obj_RandoPot_A_0N
Scale  = [1.15, 1.15, 1.15]                             # added (f32)
Hash, Translate, Rotate, SRTHash, Phive, Presence       # unchanged
```

`worldActor` is the progressive line's `ground_pickup_item` for a progressive item, else
`World.actorFor(item, .world)`: the item's `Obj_` pickup when there is one (rupees, hearts, Piece of Heart, small
key, bombs...), else its `Item_`/`Weapon_` actor, which the pickup builder clones. The removed drop table matters:
otherwise the pot would also drop its hearts or rupees next to the item.

`patchActor` runs once per edited pot per stage file. The builders below memoise by name, so each pot actor and each
drop actor is built once per seed.

### 9.3 The one-time pot (`PickupCloner.oneTimePot` / `buildOneTimePot`)

For pot actor `Obj_Pot_A_0N`, a new pack `Pack/Actor/Obj_RandoPot_A_0N.pack.zs`:

1. Read `Pack/Actor/Obj_Pot_A_0N.pack.zs` (a SARC). Keep every file.
2. Add `Actor/Obj_RandoPot_A_0N.engine__actor__ActorParam.bgyml`, a BYML at the same BYML version as the pot's
   ActorParam:
   ```yaml
   $parent: Work/Actor/Obj_Pot_A_0N.engine__actor__ActorParam.gyml
   Components:
     ActorNameRef: ?ActorSystem/ActorName/Obj_RandoPot_A_0N.engine__actor__ActorName.bgyml
     ActorGameDataSetting: ?Component/ActorGameDataSetting/NoRespawn.game__component__ActorGameDataSetting.bgyml
   ```
   Everything else (model, AI, lifting, breaking, the drop param) is inherited, so the pot is lifted, thrown and broken
   as usual. The `ActorName` file it names doesn't have to exist in the pack; every clone in this project works the
   same way.
3. **Size table** (`System/Resource/ResourceSizeTable...rsizetable.zs`), new entries only:
   - `Pack/Actor/Obj_RandoPot_A_0N.pack` = the original pack's entry + (new pack bytes − old pack bytes);
   - the new ActorParam path = `scaledParamSize(old entry, new len, old len)`: the entry grown in proportion, plus a
     quarter (`old * new/old * 1.25`, unchanged when not larger).

   An entry that already exists is left alone, and a CRC32 collision is skipped with a warning.
4. **RSDB rows**: in each RSDB table that has an `Obj_Pot_A_0N` row (ActorInfo, GameActorInfo...), a deep copy with
   `__RowId` = the clone and, where the row has `ActorName`, `ActorName` = the clone (`own_actor_name`), inserted in
   sorted order. Why the own name: actors held or loaded together must not all claim the same ActorName. Dampé's dig
   prizes crashed the Graveyard that way in 0.8.6 testing.

The name must fit 25 characters (`max_key_item_name`), which `Obj_RandoPot_A_0N` (17) does. If the pot pack has no
ActorParam, the builder warns and the placement keeps its plain pot.

### 9.4 The drop actor (`PickupCloner.potDropActor`)

1. **Base pickup**:
   - The game's pickups that *hover* where they appear (`Obj_Token_Gold`, `Obj_Heart_Piece`,
     `Obj_Heart_Container`; their own bodies or AI keep them in the air) get a **falling copy**
     `Obj_RandoFall_<name>`: the standard world-pickup build from the template `Obj_Arrow_Fire` with the item's model
     and pouch settings, on the rupee's body. These copies are not given the walk-over swap: a Piece of Heart dropped
     by a pot still needs A.
   - Every other item: `worldActor(actor, auto=true)`. That is the same builder as freestanding items and rupee spots
     (Freestanding Items guide, section 6.4): an `Obj_` pickup as it is, or a clone `Obj_Rando_<item>`, then its
     walk-over copy `Obj_RandoAuto_<item>` (AttentionSender `AutoPickUpItem`). Every built pickup uses the rupee's
     body (`?Component/Physics/Rupee.engine__component__PhysicsParam.bgyml`, from `Obj_Rupee_Green`).
2. **Lowered body** (`buildPotDrop`). A *dropped* pickup comes to rest on its body, whose bottom is the actor's
   origin. A placed pickup can be raised by its placement, but a dropped one can't, so an `Item_` model (drawn around
   its centre) lay half in the floor. Fix: a copy `Obj_RandoDrop_<tail>`, where the tail is the base name after
   `Obj_RandoAuto_`, `Obj_Rando_` or `Obj_RandoFall_` (or after the first `_`). Its body and pickup shapes sit lower:
   - `bottom` = the base actor's model box `ModelAabbMin.Y` (with the project's display-box and recentring fixes);
     `lift` = `max(0, −bottom) + measuredExtraLift(base)`, at most **0.5 m**. No copy when `lift < 0.02` (the base is
     used as is), or when the base's `PhysicsRef` isn't the rupee physics (a body of its own rests as the game made it).
   - In the base pack, copy and rename (`<clone>` = the new name):

     | From | To | Change |
     | --- | --- | --- |
     | `Phive/ShapeParam/Rupee_Body_0.phive__ShapeParam.bgyml` | `Phive/ShapeParam/<clone>_Body.phive__ShapeParam.bgyml` | every dict key `Y` holding a float, at any depth, minus `lift`; skip the `Tensor` and `Axis` subtrees |
     | `Phive/ShapeParam/Rupee_Tgt_0.phive__ShapeParam.bgyml` | `Phive/ShapeParam/<clone>_Tgt.phive__ShapeParam.bgyml` | the same |
     | `Phive/ControllerSetParam/Rupee.phive__ControllerSetParam.bgyml` | `Phive/ControllerSetParam/<clone>.phive__ControllerSetParam.bgyml` | `ShapeNamePathAry[].FilePath` from `Work/Phive/ShapeParam/Rupee_Body_0.phive__ShapeParam.gyml` (and `_Tgt_0`) to the new `Work/....gyml` paths |
     | `Component/Physics/Rupee.engine__component__PhysicsParam.bgyml` | `Component/Physics/<clone>.engine__component__PhysicsParam.bgyml` | `ControllerSetPath` = the new controller set's `Work/....gyml` path |
     | `Actor/<base>.engine__actor__ActorParam.bgyml` | `Actor/<clone>.engine__actor__ActorParam.bgyml` | `Components.PhysicsRef` = `?Component/Physics/<clone>.engine__component__PhysicsParam.bgyml` |

     (`Work/X.gyml` is how a `X.bgyml` file is referenced from another file. Every rewritten BYML keeps its source
     file's BYML version.)
   - The new pack is written as `Pack/Actor/<clone>.pack.zs`. Size table: each new parameter file
     `scaledParamSize(...)` from its source's entry, and the pack = the base pack's entry + growth (if the base was
     itself made this run and has no entry yet, `Obj_Arrow_Fire`'s pack entry + the new pack size).
   - RSDB rows copied from the base (no own-name override).

So a Hookshot in a pot drops `Obj_RandoDrop_Hookshot` (from `Obj_RandoAuto_Hookshot`); a Blue Rupee drops
`Obj_Rupee_Blue` itself (no lift needed); a Piece of Heart drops `Obj_RandoDrop_Heart_Piece` or
`Obj_RandoFall_Heart_Piece`.

### 9.5 Save key made permanent (`gamedata.makeObjectKeysPermanent`)

After all stage files are written, the hashes of all edited pots are collected. In
`GameData/GameDataList.Product.110.byml.zs`, for each one:

```
row = Data.Bool64bitKey[ Hash == pot_hash ]
row.ResetTypeValue = row.ResetTypeValue & ~64        # 88 -> 24, keeps the integer type
```

A hash with no row is skipped with a warning ("that pot comes back once broken"). A row without bit 64 is left
alone. The log line reads "Potsanity: N pots with an item stay broken once broken".

Together with `NoRespawn`, this is the whole "collected once" mechanism:

- The broken pot's own key is set by the game when the pot breaks and no longer resets, so the pot never respawns
  and never drops again.
- The drop itself keeps **no** flag. A 0.8.6 Longshot save after picking up pot items held only the pots' own keys.
  So a pot item that is never picked up (thrown off a ledge, into water or lava, or left behind) is lost for good.
  The tooltip warns about this.

### 9.6 The 15% size tell (`patches.pot_with_item_scale`)

`Scale = [1.15, 1.15, 1.15]` on every edited pot placement. Why a size and not the yellow tint that was asked for:

- **The placement** has no colour parameter. Its blackboard (`Dynamic`) holds only its drop. The only colour
  parameter in the stage files, `OverwriteColorType`, belongs to horses.
- **The model**: `ModelInfo` names only the model. The colour variants there are `.fmab` material animations inside
  the model file, with none for a gold pot.
- **The texture**: `Tex/Rock_Pot_A_*_Alb.bntx` uses formats 0x37/0x38 (not ASTC). This project has no encoder for
  them, and recolouring the shared texture would change every pot anyway.
- A placement's `Scale` belongs to that placement alone, so only pots holding items change.

OotrR does ship a gold pot (`patching/source_textures.py`, `random_pot_Alb.bntx.zstd`, swapped into a model copy).
Section 11 of the porting guide covers that route.

What the tell means: the pot holds **something other than its vanilla drop**. A pot that happens to hold its own
vanilla junk isn't edited (9.1), so it looks plain. A pot holding different junk (a Heart on a Green Rupee pot) is
bigger.

---

## 10. Spoiler log, Checklist and Track save

- **Spoiler log** (`generator.writeSpoiler`): no special case. Shuffled pots are listed under their region's heading
  in `spoiler.txt` "Locations:" (dungeon pots under the dungeon folder's name, overworld pots under the area's, with
  Lake Hylia and Lon Lon Ranch under Hyrule Field). They appear in `spoiler.json` `locations` by name, and in the
  playthrough when they hold progression.
- **Checklist tab**: lists every location by name and hint area. `hints.areaOf` is the dungeon or the folder.
- **Track save** (`core/seedchecklist.saveShowsCheckDone`): the app passes each location's stage-ref hashes
  (`App.locationAreaList`, and `checklist_locations.tsv` for the overlay). A check is done when any of them is in the
  save's removed-object list (2.5). For a pot that is **its own placement hash** (unit test: "Market Child Pot 3" is
  done by its hash, and `hash ^ 2` doesn't mark "Market Child Pot 4"). The pot's key is permanent, so the mark stays.
  Confirmed in-game in 0.8.6.
- Note that Track save marks a pot when it is *broken*, not when its item is picked up (the drop has no flag).

---

## 11. Corrections to older notes

The first 0.8.6 design changed after in-game tests. If you read the hand-over notes or early descriptions, these are
wrong for the released code:

| Older statement | What the code does |
| --- | --- |
| The drop is a Gold Skulltula token-style pickup (`tokenActor`) | An ordinary world pickup that falls (`potDropActor`). The token pickup floated where the pot broke. |
| "Collected once" by the drop's flag = placement hash with bit 1 flipped (`hash ^ 2`) | The token AI records `hash ^ 2` for Gold Skulltulas only. Pot drops set nothing (checked in a Longshot save). Collected once = the pot's own key made permanent + `NoRespawn`. |
| Track key = `hash ^ 2` | Track key = the pot's own hash. |
| Shuffled pots can't be lifted (`unliftablePot`), and child pots need a weapon (`childBreaksPots`) | Pots are liftable as usual; no pot logic rule. |
| A fill rule keeps junk pots clear / junk off pots | No such rule: any item may go on a pot (`dropsTokenPickup` is Gold Skulltulas only). |
| 549 (or ~515) locations | 474 (section 4). |
| All presets off | Expert and Hell turn it on. |

---

## 12. Known limits and what isn't tested in-game

Known limits:

- An item lost with its pot (thrown off a ledge, into water or lava, or never picked up after the pot broke) is gone
  for good in that save.
- Adult Kakariko and adult Zora's Domain pots, the 9 Ganon's Castle pots without a key, the respawning supply pots,
  DreamWorld pots, skull pots and cooking pots are never checks.
- The overworld logic is the strict "hidden spots" rule (section 7). Child pots in Mirage Desert are never in logic.
- A pot holding its own vanilla junk is left plain and respawns (9.1). Harmless, but it isn't marked.
- `SRTHash` isn't recomputed after `Scale` is added (nothing seen go wrong).
- Pots can't be tinted (9.6).

Tested in-game in 0.8.6 (test plans `test_plans/examples/feature_086_potsanity_kakariko.test.toml` and
`feature_086_potsanity_dungeon.test.toml`):

- broken pots holding items stay broken after leaving and coming back;
- Track save marks them;
- the pots are lifted and thrown as usual.

Not yet confirmed in-game at the time of writing (0.8.6 hand-over notes):

- the lowered drop bodies (`Obj_RandoDrop_*`) resting their models on the floor for every item;
- the falling copies (`Obj_RandoFall_*`) of the token, Piece of Heart and Heart Container falling instead of
  hovering;
- the 1.15 scale tell looking right everywhere (it can make a pot poke into a wall or its neighbour).

---

## 13. Files and functions

| File | What to read |
| --- | --- |
| `src/game/world.zig` | `isBreakablePot`, `potLabel`, `potVanillaItem` (and its test), `World.savedObjectKeys`, `World.scanStages` (the `_Adult_Alternative` and saved-key filters), `lessMerged`, `dungeons`, `canon` |
| `src/settings/table.zig` | the `shuffle_pots` entry (tooltip) and the presets |
| `src/generator/fill.zig` | `Plan.isShuffledLocation` (`.pot`), `isGroundSpot`, `canGiveProgressive`, `dropsTokenPickup`, `Plan.ownDungeonItemFitsLocation` (and its pot test), `Plan.allowed`, `locationRuleFor` |
| `src/logic/logic.zig` | `regionAccess`, `regionExtra`, `overworldCheck`, `dungeonRule`, `bombs` / `childBombs` |
| `src/generator/patches.zig` | `writePatches` (the Potsanity block after the stage files), `patchActor` (`.pot`), `pot_with_item_scale`, `markPotHoldingRandomItem` |
| `src/generator/pickups.zig` | `oneTimePot` / `buildOneTimePot`, `potDropActor`, `fallingCopy`, `native_pickups_that_hover`, `buildPotDrop`, `lowerShape`, `scaledParamSize`, `newSize` / `newParamSize` / `setSizes`, `worldActor`, `finish` (`own_actor_name`) |
| `src/generator/gamedata.zig` | `object_key_resets_bit`, `makeObjectKeysPermanent` |
| `src/generator/generator.zig` | `writeSpoiler` |
| `src/core/seedchecklist.zig` | `saveShowsCheckDone` and the "a pot by its own key" test |
| `src/platform/gamesave.zig` | the `progress.sav` layout (removed objects) |
| `src/ui/App.zig` | `locationAreaList` (the hashes Track save looks for) |
