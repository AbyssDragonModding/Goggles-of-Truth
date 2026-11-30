# Porting guide: Freestanding Item Randomization

How Goggles of Truth (a Zig randomizer for the Switch 2 remake of Ocarina of Time) turns the items lying in the world
(Lake Hylia's Fire Arrows, Ruto's Letter, the freestanding Pieces of Heart, the small keys on dungeon floors) into
checks, and how it makes *any* item lie there and be collectable. Written for a developer who knows OoT randomizers
and Python but not this codebase or Zig.

Everything here was checked against the code on branch `0.8.x-dev` (version 0.8.3) and, where it says so, against the
game dump. File and function names are given so you can read the original; line numbers are left out on purpose.

The setting is **Shuffle Freestanding Items** (`shuffle_freestanding`, default on, on in every built-in preset). The
same machinery serves the freestanding rupees (`shuffle_rupees`, its own guide), the boss Heart Container spots
(`shuffle_heart_containers`) and, with a different template, Gold Skulltula drops.

---

## 1. Game file basics you need

- **Stages** are `Banc/<Folder>/<File>.bcett.byml.zs`: zstd-compressed BYML. The root has an `Actors` array; each
  actor (a *placement*) is a dict with `Gyaml` (the actor name), `Hash` (a 64-bit placement id), `Translate`,
  `Rotate`, `Scale`, an optional `Dynamic` dict (per-placement parameters) and an optional `Presence` dict
  (`FlagName`, `IsNegation`: show the actor only while a flag is set / not set).
- A folder has several files for one area: `_Child`, `_Adult`, `_Static`, `_Dynamic`, `_Alternative` variants. The
  same placement appears in the child and adult files with the **same hash**.
- Lake Hylia and Lon Lon Ranch have no folder of their own: they are inside `Banc/HyruleField` (dump: the Fire Arrows
  are in `HyruleField_Adult_Static`, Ruto's Letter in `HyruleField_Child_Static`).
- **Actors** are `Pack/Actor/<Name>.pack.zs`: a SARC archive holding the actor's `Actor/<Name>.engine__actor__ActorParam.bgyml`
  (with a `Components` dict of `...Ref` entries pointing at other files in the pack, and maybe a `$parent`) plus
  those component files.
- **RSDB** tables (`RSDB/ActorInfo...`, `GameActorInfo...`, `PouchActorInfo...`) have one row per actor
  (`__RowId` = actor name). ActorInfo has the model fields, the model box (`ModelAabbMin` / `ModelAabbMax`), the
  `ActorName` and memory sizes (`InstanceHeapSize`, `PreActorRenderInfoHeapSize`).
- The **resource size table** (`System/Resource/ResourceSizeTable...`, RESTBL) must have an entry for every new file,
  or the game can't load it.
- **Save flags of pickups are keyed by placement hash.** Checked in the dump: the hashes of the Fire Arrows and of
  Kokiri Forest's green rupees appear as `Bool64bitKey` entries in `GameData/GameDataList`. As long as the patch keeps
  the placement's `Hash`, whatever item is put there is collected once.

---

## 2. Finding the locations (`src/game/world.zig`)

### 2.1 Which actors are freestanding spots (`stageKind`)

| `Gyaml` | Kind | Label in the location name |
| --- | --- | --- |
| `Obj_Arrow_Fire` | freestanding | `Freestanding` (Lake Hylia's Fire Arrows) |
| `Obj_Bottle_Letter` | freestanding | `Freestanding` (Ruto's Letter, Lake Hylia) |
| `Obj_Heart_Piece`, `Obj_GerudoValley_Heart_Piece` | freestanding | `Freestanding Heart Piece` |
| `Obj_Dungeon_SmallKey` | freestanding | `Freestanding Small Key` |
| `Obj_Heart_Container` | heart_container | `Heart Container` (own setting) |
| `Obj_Rupee_Green/Blue/Red/Purple` | rupee | `Freestanding Rupee` (own setting) |
| `Enemy_Skulltula_Gold` | gs | `Gold Skulltula` (Tokensanity) |

The dump has, after merging child/adult copies: the Fire Arrows, Ruto's Letter, 14 freestanding Pieces of Heart
(two each in Death Mountain Crater, Hyrule Field, Kakariko, Zora's Fountain and Zora's River; one each on Death
Mountain Trail, the Desert Colossus, the Graveyard, and Gerudo Valley's own `Obj_GerudoValley_Heart_Piece`) and two
freestanding small keys (Bottom of the Well, Shadow Temple).

### 2.2 The scan (`World.scanStages`)

```python
SKIP_FOLDERS = {"BancBasedResource", "DreamWorld", "SageRoom"}

def ages_of_file(folder, fname):
    if folder in DUNGEON_AGES:                      # fixed per dungeon (Spirit Temple: both)
        return DUNGEON_AGES[folder]
    m = re.search(r"_(Adult|Child)", fname)         # the FIRST marker wins
    if m and m.group(1) == "Adult": return {"adult"}
    if m and m.group(1) == "Child": return {"child"}
    return {"child", "adult"}

def scan_stages(fs):
    merged = {}                                     # (folder, hash) -> spot
    for folder in sorted_dirs(fs, "Banc"):
        if folder in SKIP_FOLDERS: continue
        for fname in fs.list(f"Banc/{folder}"):
            if not fname.endswith(".bcett.byml.zs") or fname.startswith("Demo_"): continue
            ages = ages_of_file(folder, fname)
            root = byml_load(zstd_decompress(fs.read(f"Banc/{folder}/{fname}")))
            for actor in root.get("Actors", []):
                g = actor.get("Gyaml")
                kind = stage_kind(g)
                if kind is None: continue
                h = actor.get("Hash", 0) & 0xFFFF_FFFF_FFFF_FFFF
                presence_flag = actor.get("Presence", {}).get("FlagName", "")
                if kind.kind == "rupee" and presence_flag.startswith("Enemy_Scrub_Deku_ItemDrop"):
                    continue                        # rupees spawned by beaten scrubs (rupee guide)
                spot = merged.setdefault((folder, h), new_spot(folder, h, kind, g, actor))
                spot.ages |= ages                   # one spot, both ages if it is in both files
                spot.refs.append((f"Banc/{folder}/{fname}", h))   # every file copy gets patched
    ...
```

Then, per spot (`scanStages`, end):

- **Vanilla item key** = `canon(Gyaml)`: the actor name without its `Obj_`/`Item_`/... prefix;
  `GerudoValley_Heart_Piece` becomes `Heart_Piece`; a dungeon item gets `@<dungeon folder>`
  (`Dungeon_SmallKey@ShadowTemple`).
- **Stable id** = `stage:<folder>:<hash>` (survives regeneration and is what settings like exclusions accept).
- **Readable name** = `<region name> <label> <n>` plus ` (room <r>)` when the placement has
  `Dynamic.DefaultDungeonRoomIndex`; `n` counts per (folder, label) after sorting spots by folder, kind, room and
  position (rounded to 2 decimals, Python-style half-to-even).
- **Special rules**: `Obj_Arrow_Fire` gets rule key `fire_arrows`, `Obj_Bottle_Letter` gets `rutos_letter`
  (`specialRule`).
- `region` is the folder; `dungeon` is the folder when it is a dungeon.

---

## 3. Settings and which spots are shuffled (`src/generator/fill.zig`)

`Plan.isShuffledLocation` decides per location; the order of the checks matters:

```python
def is_shuffled(loc):
    item = name(loc.vanilla)
    if loc.kind == "shop": return shop_chosen[loc]
    if dungeon_item_type(item):                 # small keys, boss keys, maps, compasses
        return dungeon_item_shuffled(item)      # -> the Small Keys setting, NOT shuffle_freestanding
    ...                                         # Kokiri Sword, upgrades, Weird Egg, always-vanilla items
    return {
        "freestanding": settings.shuffle_freestanding,
        "rupee": settings.shuffle_rupees,
        "heart_container": settings.shuffle_heart_containers,
        "chest": True,
        # gs: tokensanity; events: their own settings
    }.get(loc.category, False)
```

So:

- The **Fire Arrows, Ruto's Letter and the Pieces of Heart** follow `shuffle_freestanding`.
- The two **freestanding small keys** follow **Small Keys** (`small_keys`): vanilla stays put; "Own Dungeon" shuffles
  them inside their dungeon; "Removed" empties every key dungeon's key spots for other items, and the key-ring modes
  do the same only in dungeons that have a key ring (`dungeonItemShuffled`).
- Each shuffled spot adds its vanilla item to the pool (`Plan.init`). Then `adjustPool` changes the pool:
  - Open Zora's Fountain: `Bottle_Letter` becomes an empty `Bottle` (King Zora is already moved). An unshuffled
    letter spot is *forced* to hold a Bottle instead.
  - Item Pool Scarce / Minimal: every second (Scarce) or every (Minimal) Piece of Heart and Heart Container becomes
    a Red Rupee.

---

## 4. What the fill allows there (`Plan.allowed`)

Freestanding spots have few rules of their own; these are the ones that touch them:

1. **Excluded spots** take no progression, rewards, small keys or boss keys.
2. **The first Bomb Bag is never behind a bombable rock** (`markSpotsBehindBombRocks`). A spot is "behind a rock" when
   the logic can't reach it with *every* item except the bomb bags and the Megaton Hammer:

   ```python
   def mark_spots_behind_bomb_rocks(plan):
       everything = State()
       for item in LOGIC_ITEMS:
           if item in ("BombBag_Small", "BombBag_Medium", "BombBag_Large", "Progressive_BombBag", "Hammer"):
               continue
           for _ in range(100 if item == "Token_Gold" else 3):
               everything.add(item)
       for i in plan.shuffled:
           if not check(everything, plan.rules[i]):
               plan.behind_bomb_rock[i] = True
   # in allowed(): if behind_bomb_rock[i] and is_first_bomb_bag(item): return False
   ```

   Why a rule of its own and not only the logic: a logic mistake once let a seed hide its only Bomb Bag under the
   Lost Woods scrub's rock (reachable with child Link's Hammer). The Hammer is left out so that kind of mistake can't
   open a rock here. "First Bomb Bag" is `BombBag_Small` or any `Progressive_BombBag` copy.
3. **Progressive items are allowed**: a ground spot can hold a copy (`canGiveProgressive` via `isGroundSpot`); it
   becomes the line's stand-in pickup (see the Progressive Items guide).
4. **Own-dungeon items**: a dungeon's boss key, map and compass may only be in **chests** of their dungeon. Why: they
   only count for the dungeon when a chest's opening gives them; a pickup only puts them in the pouch. Small keys may
   lie on the ground of their own dungeon.
5. **Key rings / boss key items**: "Any Dungeon" only in dungeons, "Overworld" only outside them.
6. **Child-only items** (`mustBeFoundAsChild`): the Kokiri Sword always, and with the Door of Time closed the Song of
   Time, the Ocarinas, the Spiritual Stones, the Slingshot, the Boomerang and the Bomb Bag must be where child Link gets
   them by himself. A player's report found the Kokiri Sword on the Death Mountain Crater Piece of Heart, which needs
   adult Link and the Hover Boots; the logic had allowed it because with an adult start adult Link counts as reachable.
7. **Closed Forest Slingshot**: only in the Deku Tree's Slingshot chest or the forest regions.
8. **Junk with "Refill Needs Item"**: a refill (arrows, bombs, ...) is only useful with its container, and only a
   checking chest can test that; at a freestanding spot it becomes a Blue Rupee.

The fill itself is ordinary assumed fill: dungeon items, then rewards, songs, other progression (each placed where
the state with all still-unplaced progression reaches it), then junk into what is left (`Filler.run`).

---

## 5. Logic for these spots (`fill.locationRuleFor`, `src/logic/logic.zig`)

```python
def location_rule_for(loc):
    if loc.rule_key: return ("special", loc.rule_key)              # Fire Arrows, Ruto's Letter
    if loc.region is None: return "never"
    if loc.kind == "rupee" and loc.region == "ZoraDomain": return "zora_domain_pool"
    ...
    if loc.dungeon: return ("dungeon", dungeon_rule(loc.dungeon))   # the WHOLE dungeon must be beatable
    return ("overworld", region=loc.region, child="child" in loc.ages, adult="adult" in loc.ages)
```

- **Fire Arrows** (`special`, `fire_arrows`): adult, a bow, and the Water Temple done (the lake refilled).
- **Ruto's Letter** (`rutos_letter`): child Link reaches Hyrule Field and has a scale.
- **Dungeon spots** (the small keys): the rule for finishing the whole dungeon (`dungeonRule`). The logic is
  deliberately conservative.
- **Overworld spots** (the Pieces of Heart): reachable at one of the spot's ages (`regionAccess`) **and** the region's
  "grottos and hidden spots" requirement (`regionExtra`), checked adult first then child:

| Region | `regionExtra` (at that age) |
| --- | --- |
| KokiriForest | bombs and Song of Storms |
| LostWood, SacredForestMeadow, HyruleCastle, DeathMountainTrail | bombs |
| HyruleField | bombs, a scale, and (child or a hookshot) |
| Market, ZoraDomain, HountedWasteland | nothing |
| KakarikoVillage | bombs and (child or a hookshot) |
| Graveyard | bombs, Sun's Song, Zelda's Lullaby |
| DeathMountainCrater | bombs and (child or Goron Tunic + hookshot) |
| GoronCity | bombs and (child or Silver Gauntlets) |
| ZoraRiver | bombs and (child or Hover Boots) |
| ZoraFountain | child: a scale; adult: Iron Boots |
| GerudoValley | bombs and (child: a scale; adult: Hammer + hookshot) |
| GerudoFortress | adult, a hookshot, the Gerudo Card |
| DesertColossus | bombs and (child or Longshot) |

This is a rough model (every freestanding Piece of Heart in a region gets the region's whole hidden-spot
requirement). It keeps seeds beatable at the cost of putting things later than strictly needed. If you port the
mechanic, you will want your own per-spot rules; the scan gives you stable ids to key them by.

---

## 6. Patching a placement (`src/generator/patches.zig`)

### 6.1 Which placements are edited (`writePatches`)

An item at its own vanilla spot is left alone (no edit), so an unchanged Piece of Heart keeps its own actor and
behaviour. Every other placement adds one edit per stage-file copy (`Location.stage_refs`), matched later by `Hash`.

### 6.2 The edit (`patchActor`, the `else` branch for freestanding / rupee / heart_container)

```python
def patch_ground_placement(actor, loc, item):
    chain = progressive_chain_of(item)
    if chain:
        world_actor = chain.ground_pickup_item                  # "Item_Prog_Hookshot"
    else:
        world_actor = actor_for(item, context="world")          # see 6.3
    placed = cloner.world_actor(world_actor, auto=(item != loc.vanilla))
    rest_on_original_model_bottom(actor, new_actor=placed)      # fix the height (6.6)
    actor["Gyaml"] = placed
    # Hash, Presence, Translate x/z, Rotate stay: the save flag stays the spot's own
```

### 6.3 Which actor stands for an item (`ItemTable.actorFor`, world context)

```python
def actor_for(key, context):
    if is_key_item(key) or is_map_item(key): return f"Item_{key}"     # key rings, boss keys, map items (generated)
    if chain := progressive_chain_of(key):   return actor_for(chain.tiers[0].key, context)
    base = key.split("@")[0]
    order = {"world": ["Obj_", "Item_", "TBox_", "Weapon_"], ...}[context]
    for p in order:                                   # a real item first: has a PouchActorInfo row
        if f"{p}{base}" in pouch_rows and actor_exists(f"{p}{base}"): return f"{p}{base}"
    for p in order:
        if actor_exists(f"{p}{base}"): return f"{p}{base}"
    return None
```

`patches.requireActor` uses `handedOutActorForId`, so a Weird Egg is written as the Cucco (`AlarmCucco`): an egg found
after the moment the game hatches it never hatched.

So a Piece of Heart, a rupee, a bomb drop or a small key gets the game's own `Obj_` pickup; a Hookshot, a song, a
medallion gets its `Item_` actor, which the cloner turns into a pickup.

### 6.4 Building a world pickup (`src/generator/pickups.zig`, `PickupCloner`)

Most key items only have an `Item_` actor: what the item-get scene shows in Link's hands. Placed in the world it just
lies there. Pickups must be `Obj_Item_Base` actors. So:

```python
def world_actor(actor, auto):
    base = actor
    if not actor.startswith("Obj_") or actor in NATIVE_PICKUPS_WITH_SOLID_BODY:   # ["Obj_Ocarina_Time"]
        base = cached("world", actor, lambda: build(actor, template="Obj_Arrow_Fire", prefix="Obj_Rando_")) or actor
    if not auto or not base.startswith("Obj_"):
        return base
    return cached("auto", base, lambda: build_auto(base)) or base
```

`build(src, template="Obj_Arrow_Fire", prefix="Obj_Rando_")` makes `Obj_Rando_<src after its first underscore>`
(`Item_Hookshot` -> `Obj_Rando_Hookshot`). The template is Lake Hylia's Fire Arrows: an `Obj_Item_Base` pickup that
gives a key item. Step by step:

1. **ActorParam**: the template's, with these refs taken from the item, if it has them: `ActorNameRef`,
   `ModelInfoRef`, `AnimationRef`, `GameParameterTableRef`, `ELinkRef`, `SLinkRef`, `CaptureRef`. The item's
   components are read **through its `$parent` chain** (`resolvedComponents`), child entries winning: the bigger
   bags, quivers and wallets inherit their pouch settings from the smaller one (reading only the item's own file once
   made a pickup that played and gave nothing).
2. **Animations**: an item whose animation list is empty (medallions, Spiritual Stones, the generated key rings and
   boss keys) keeps the template's `AnimationRef`, which holds the common item animations including the turn. With the
   empty list, the pickup lay still.
3. **Songs** have no model (`Item_Melody_*` points at the rupee model as a placeholder): their pickups take Sheik's
   harp (`Dm_Item_Sheik_Harp`) ModelInfo. The name and get text stay the song's.
4. **Pouch content** (`PouchContentParam`): the template's, with `$parent` = the item's own pouch file (as a
   `Work/....gyml` path) and `PouchActor` = `Work/Actor/<src>.engine__actor__ActorParam.gyml` (an `Obj_` source keeps
   the `PouchActor` its own pouch file names). `IsPickedUpEmitXlinkKey` / `PickedUpEmitXlinkKey` are removed. A
   progressive stand-in also gets `PlayGetEventManyTimes = true`. Written as
   `Component/PouchContentParam/<clone>.game__component__PouchContentParam.bgyml`.
5. **Physics: the rupee's body, not the Fire Arrows'.** Copy from `Obj_Rupee_Green`'s pack:
   `Component/Physics/Rupee.engine__component__PhysicsParam.bgyml`,
   `Phive/ControllerSetParam/Rupee.phive__ControllerSetParam.bgyml`,
   `Phive/RigidBodyEntityParam/DropItem_0.phive__RigidBodyEntityParam.bgyml`,
   `Phive/ShapeParam/Rupee_Body_0.phive__ShapeParam.bgyml`, `Phive/ShapeParam/Rupee_Tgt_0.phive__ShapeParam.bgyml`,
   `Phive/ContactCollectionEntityParam/HitOnlyGroundAndObject.phive__ContactCollectionEntityParam.bgyml`, and set
   `PhysicsRef` to the first one. Why in the pitfalls.
6. **The item's other files**: every file of the item's pack the template lacks, except `Actor/` and `AI/` files.
7. **Emit** the new pack (`Pack/Actor/<clone>.pack.zs`, same compression dictionary as the template).
8. **Size table**: an entry for the pack, the new ActorParam, the new pouch file and each added file, each
   = the template's matching entry (or the pouch file's, for others) **plus the growth in bytes** (`newSize`). Skip an
   entry whose path's CRC is already taken (log a warning).
9. **RSDB rows** (written once at the end, `PickupCloner.finish`), sorted into place by `__RowId`:
   - ActorInfo: the template's row, with the item's `FmdbName`, `ModelProjectName`, `AnimationResources` (unless the
     template's animations were kept), `ModelAabbMax`, `ModelAabbMin`, `ELinkUserName`, `SLinkUserName`; a borrowed
     model's fields (songs: the harp); the display box or recentred box (6.6); the item's own `ActorName`; and the
     larger of each memory size (`InstanceHeapSize`, `PreActorRenderInfoHeapSize`).
   - GameActorInfo: the template's row.
   - PouchActorInfo: the **item's** row, or the template's if the item has none (OotrR's fallback), so the pickup is
     still a pouch item.

`build_auto(src)` makes the **walk-over copy** `Obj_RandoAuto_<tail>`:

```python
def build_auto(src):
    param = load_actor_param(src)
    ref = param["Components"].get("AttentionSenderRef")
    if ref is None: return None
    if "AutoPickUpItem" in ref: return None            # already walk-over (rupees, Obj_Item_Base drops)
    if "AIInfoRef" in param["Components"]: return None  # own AI (Pieces of Heart): keeps needing A
    param["Components"]["AttentionSenderRef"] = \
        "?Component/AttentionSenderParam/AutoPickUpItem.game__component__AttentionSenderParam.bgyml"
    add = files_from("Obj_Rupee_Green", [
        "Component/AttentionSenderParam/AutoPickUpItem.game__component__AttentionSenderParam.bgyml",
        "Attention/ClientParam/Auto_Item_Catch.game__attention__ClientParam.bgyml",
        "Attention/ClientParam/LookOnly_Middle_Small.game__attention__ClientParam.bgyml",
    ], skip_if_present=True)
    # new pack = src's pack + those files + the new ActorParam; size entries as in build();
    # RSDB rows = copies of src's rows with the new __RowId
```

`auto` is true for every placement whose item isn't the spot's own, so shuffled items are collected by walking into
them. The game's own pickups with an AI of their own (`Obj_Heart_Piece`, `Obj_Bottle_Letter`: their ActorParam has an
`AIInfoRef`) are used as they are and still need A wherever they are placed, as the setting's tooltip says. The vanilla
Fire Arrows left in place need A too (the template does).

### 6.5 Memory: size table first, then heap sizes

When the game crashes *creating* a changed actor, look first at the size table entries of the files inside its pack
(missing or too small), and only then at its heap sizes: the Graveyard crash in testing was the size table
(`dressInModelOf`'s comment). `build` handles both: size entries grown by the byte difference, and ActorInfo memory
sizes raised to at least the item's.

### 6.6 Resting height and culling (`patches.restOnOriginalModelBottom`, `PickupCloner.modelBottom`)

The game's `Obj_` pickups have their origin at the model's bottom; `Item_` models at their middle. An item put in
another's place floated or sank by the difference. So the placement is moved up or down so the new model's bottom
rests where the old one's did:

```python
MAX_LOWERING = 0.35   # metres

def rest_on_original_model_bottom(actor, new_actor, new_scale=1.0):
    old_actor = actor["Gyaml"]
    if old_actor == new_actor: return
    old_bottom = model_bottom(old_actor)           # ActorInfo ModelAabbMin.Y of the model shown
    new_bottom = model_bottom(new_actor)
    if old_bottom is None or new_bottom is None: return
    height_scale = scale_y(actor)                  # Scale[1], or a scalar Scale, or 1
    box_lift = (old_bottom - new_bottom * new_scale) * height_scale
    measured = measured_extra_lift(new_actor)      # in-game corrections, see below
    lift = max(-MAX_LOWERING, box_lift) + measured * height_scale * new_scale
    if abs(lift) < 0.005: return                   # rounding between models made to rest alike
    actor["Translate"][1] += lift                  # Y is up; scenes stand items upright
```

`model_bottom` looks up the model **shown** (`modelActorOf`: a walk-over copy's source, a clone's item or borrowed
model, a progressive stand-in's first tier), with two kinds of fix:

- **Worn boxes.** Some items' ActorInfo box is how Link *wears* them. The Gauntlets' box is the pair on his arms,
  1.17 m up and 1.6 m wide; a pickup with it rested a metre off and wasn't drawn at all, because **the game culls a
  model by its box** (test seed HEIGHTTEST1). They take their `Pouch_` actor's box instead (`display_box_actors`:
  `Item_Gauntlet_Silver/Gold/Goron` -> `Pouch_Gauntlet_*`), for the height and in the pickup's own ActorInfo row.
- **Recentred boxes.** The Lens of Truth's box is where it sits on Link's eye (0.92 to 1.04 m up) and there is no
  `Pouch_` actor to borrow from: its box is moved down to be centred on the origin, same size (`recentred_box_actors`,
  `recentreBox`).
- **Measured corrections** (`measured_extra_lift`): the Iron and Hover Boots +0.10 m (they sank a quarter of their
  height, HEIGHTTEST1).
- **The 0.35 m floor**: a pickup is collected at its origin. Worn-armour models would otherwise need their origin a
  metre under the surface, where Link can't reach it (the Lens in the Kokiri Forest stream couldn't be picked up).
  Lowered at most 0.35 m, such an item floats a little instead.

---

## 7. Pitfalls learned the hard way

1. **Solid bodies block Link.** `Obj_Arrow_Fire`'s body is a solid object (LayerEntity `Object`, contact
   `HitToBlockable`). Every pickup cloned from it had a box Link stood on: an item under water (Kokiri Forest's rupees
   by Mido) couldn't be reached by swimming down; only the Boomerang got it. A rupee's body (`DropItem_0`:
   SmallObject, `HitOnlyGroundAndObject`) only rests on the ground, and its pickup area is a little larger. Fixed in
   0.8.0 by giving every built world pickup the rupee's physics.
2. **The Ocarina of Time's own pickup is a 2 x 2 x 2 m stone box.** `Obj_Ocarina_Time` (the one Zelda throws in the
   moat) has `Physics/ObjectDefault` -> ControllerSet Box, LayerEntity `GroundObject`, Mass 2000, contact `HitAll`:
   lying at a random spot it was an invisible wall Link couldn't walk into. Being an `Obj_` actor, it was used as is
   and never got the rupee body. It is now built like any other world pickup (`native_pickups_with_solid_body`).
   Dump check: no other `Obj_` pickup with pouch settings has that body.
3. **A only, or walk-over?** The Fire Arrows template needs A. A Gold Skulltula on a wall drops its item in mid-air,
   where Link climbing can touch it but not press A; so every shuffled ground item gets the walk-over copy. Pieces of
   Heart keep their AI and still need A.
4. **Read components through `$parent`.** Bigger bags inherit their pouch settings; a pickup without them plays its
   get and gives nothing.
5. **Empty animation lists** make a pickup lie still; keep the template's.
6. **Songs' models are the rupee placeholder**: borrow the harp.
7. **Worn model boxes** make pickups float, sink or disappear (culled). Use the display box or recentre it.
8. **Don't sink pickups too far**: they are collected at the origin.
9. **Boss keys, maps and compasses on the ground don't count for their dungeon**: keep them in chests.
10. **Child-only items on adult-only spots**: the logic's "adult is reachable" with an adult start let the Kokiri
    Sword land on the Death Mountain Crater Piece of Heart; check child reachability separately.
11. **Generated item names over 25 characters crash their item get** (`pickups.max_key_item_name`); this bites new
    items (key rings, progressive stand-ins), so keep generated `Item_` names short.
12. **Keep the placement's `Hash`**: it is the save key. Changing it makes the spot collectable again (or makes two
    spots share a flag).

---

## 8. Credits

- The stage scan, the location kinds, the `Obj_Rando_` world pickups cloned from the Fire Arrows, the walk-over
  copies, the rupee body, the solid-body fix, and the height, box and culling corrections are this project's own
  (the Zig code is a port of its own earlier Python version).
- Adapted from OotrR (https://github.com/Mozencaz/OotrR, MIT, `src/oot_rando/game/item_forms.py` and
  `patching/soul_adapter.py`): reading an item's components through its `$parent` chain (`resolve_components`), the
  PouchActorInfo row fallback (`add_rsdb_rows`), merging an item's game parameters into a pickup's (used for Gold
  Skulltula drops, `_merge_game_parameters`), the token-based Gold Skulltula drops and shop shelves, and the new key
  item recipe with its 25-character limit. See `THIRD_PARTY.md`.

---

## 9. Files and functions

| File | What to read |
| --- | --- |
| `src/game/world.zig` | `stageKind`, `specialRule`, `World.scanStages`, `canon`, `hasEarlierChild`, `dungeons` / `dungeonAges`, `Location`, `ItemTable.actorFor`, `handedOutActorForId` |
| `src/settings/table.zig` | the `shuffle_freestanding`, `small_keys` and `item_pool` entries and the presets |
| `src/generator/fill.zig` | `Plan.isShuffledLocation`, `dungeonItemShuffled`, `Plan.adjustPool`, `Plan.allowed`, `markSpotsBehindBombRocks`, `isFirstBombBag`, `mustBeFoundAsChild`, `isGroundSpot`, `locationRuleFor`, `Filler.run` |
| `src/logic/logic.zig` | `regionAccess`, `regionExtra`, `special` (`fire_arrows`, `rutos_letter`), `dungeonRule`, `LocationRule`, `check`, `overworldCheck` |
| `src/generator/patches.zig` | `writePatches` (which placements get edits), `patchActor` (the `else` branch), `requireActor`, `restOnOriginalModelBottom` |
| `src/generator/pickups.zig` | `PickupCloner.worldActor`, `build`, `buildAuto`, `resolvedComponents`, `world_physics_source` / `world_physics_files`, `native_pickups_with_solid_body`, `modelBottom`, `modelActorOf`, `display_box_actors`, `recentred_box_actors`, `measured_extra_lift`, `newSize` / `setSizes`, `finish`, `raiseMemoryToFit` |
| `src/generator/progressive_pickups.zig` | progressive copies on the ground (see the Progressive Items guide) |
