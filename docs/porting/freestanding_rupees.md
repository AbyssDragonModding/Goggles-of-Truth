# Porting guide: Freestanding Rupee Randomization

How Goggles of Truth (a Zig randomizer for the Switch 2 remake of Ocarina of Time) turns the 109 green, blue, red and
purple rupees lying around the overworld into checks that can hold any item, collected once each. Written for a
developer who knows OoT randomizers and Python but not this codebase or Zig.

Everything here was checked against the code on branch `0.8.x-dev` (version 0.8.3) and, where it says so, against the
game dump. File and function names are given so you can read the original; line numbers are left out on purpose.

The setting is **Shuffle Freestanding Rupees** (`shuffle_rupees`). Default off; on in the Expert preset, off in
Beginner, Standard and Race.

Rupee spots are patched with the same world-pickup builder as the other items lying in the world. This guide
explains that builder in enough detail to port it, and the **Freestanding Items guide**
(`docs/porting/freestanding_items.md`) has the full step list (pack files, RSDB rows, size table).

---

## 1. Game facts

- Stages are `Banc/<Folder>/<File>.bcett.byml.zs` (zstd-compressed BYML). Each actor placement has `Gyaml` (actor
  name), `Hash` (64-bit placement id), `Translate`, optional `Dynamic` and `Presence` dicts. Child and adult files of
  one area repeat a placement with the same hash.
- The rupee pickups are `Obj_Rupee_Green`, `Obj_Rupee_Blue`, `Obj_Rupee_Red`, `Obj_Rupee_Purple`. They are walk-over
  pickups: their attention setting is `AutoPickUpItem`.
- **Each rupee has its own save flag, keyed by its placement hash.** Checked in the dump: Kokiri Forest rupee hashes
  appear as `Bool64bitKey` entries in `GameData/GameDataList`. So an item put at a rupee spot is collected once,
  without any new flag, as long as the placement keeps its `Hash`.
- **Silver rupees** are puzzle pieces with actors of their own; they are not matched and stay vanilla.
- **Scrub-drop rupees**: three rupees in the Deku Tree appear inside a beaten scrub's flower. They are placed rupees
  whose `Presence.FlagName` starts with `Enemy_Scrub_Deku_ItemDrop`. An item there couldn't be picked up (it got stuck
  behind the flower; 0.4.2 report), so they are skipped.
- Lake Hylia and Lon Lon Ranch have no stage folder of their own; they are inside `Banc/HyruleField`.

The 109 spots per stage folder (dump count, after merging child/adult copies and leaving out the scrub drops and
`Demo_` files; it matches the setting's tooltip):

| Folder | Spots |
| --- | --- |
| HyruleField (with Lake Hylia, Lon Lon Ranch) | 26 |
| ZoraRiver | 20 |
| KokiriForest | 17 |
| ZoraFountain | 16 |
| DeathMountainCrater | 10 |
| Graveyard | 8 |
| DeathMountainTrail | 6 |
| ZoraDomain | 6 |

None is in a dungeon.

---

## 2. Finding the locations (`src/game/world.zig`)

`stageKind` maps the four rupee actors to kind `rupee`, label `Freestanding Rupee`. `World.scanStages` reads every
stage file and merges placements by (folder, hash):

```python
RUPEE_ACTORS = {"Obj_Rupee_Green", "Obj_Rupee_Blue", "Obj_Rupee_Red", "Obj_Rupee_Purple"}
SKIP_FOLDERS = {"BancBasedResource", "DreamWorld", "SageRoom"}

def scan_rupee_spots(fs):
    spots = {}                                            # (folder, hash) -> spot
    for folder in sorted_dirs(fs, "Banc"):
        if folder in SKIP_FOLDERS: continue
        for fname in fs.list(f"Banc/{folder}"):
            if not fname.endswith(".bcett.byml.zs") or fname.startswith("Demo_"): continue
            ages = ages_of_file(folder, fname)            # first "_Adult"/"_Child" marker; none: both
            root = byml_load(zstd_decompress(fs.read(f"Banc/{folder}/{fname}")))
            for actor in root.get("Actors", []):
                g = actor.get("Gyaml")
                if g not in RUPEE_ACTORS: continue
                flag = actor.get("Presence", {}).get("FlagName", "")
                if flag.startswith("Enemy_Scrub_Deku_ItemDrop"): continue
                h = actor["Hash"] & 0xFFFF_FFFF_FFFF_FFFF
                spot = spots.setdefault((folder, h), Spot(folder, h, vanilla_actor=g, pos=translate(actor)))
                spot.ages |= ages
                spot.refs.append((f"Banc/{folder}/{fname}", h))   # patch every file copy
    return spots
```

Per spot:

- vanilla item key: `canon(Gyaml)`, e.g. `Rupee_Blue` (junk);
- stable id `stage:<folder>:<hash>`;
- name `<region name> Freestanding Rupee <n>`, `n` counting per folder after sorting spots by folder, kind, room and
  position (positions rounded to 2 decimals, half-to-even, as Python's `round`). Example: "Kokiri Forest
  Freestanding Rupee 8" is the underwater one next to Mido.

---

## 3. Settings and the pool (`src/settings/table.zig`, `src/generator/fill.zig`)

`Plan.isShuffledLocation` returns `settings.shuffle_rupees` for category `rupee`. Each shuffled spot adds its vanilla
rupee to the item pool (`Plan.init`), so turning the setting on adds 109 spots and 109 rupees of junk. Real items move
onto rupee spots only because the fill spreads progression over every shuffled spot; nothing forces them there.

Nothing else in `adjustPool` touches rupees. Related settings:

- **Refills Need Their Item** (`refill_needs_item`): a refill (arrows, bombs, seeds...) placed anywhere but a chest
  that can check what Link owns becomes a Blue Rupee (`refill_fallback`). Rupee spots can't check, so a refill there is
  a Blue Rupee.
- **Barren Dungeons** fill barren dungeons with rupees first (`fillBarrenSpotsWithRupees`); rupee spots are overworld,
  so this doesn't change them.

---

## 4. What the fill allows on a rupee spot (`Plan.allowed`)

Rupee spots are ground spots (`fill.isGroundSpot`: freestanding, rupee, heart_container, gs). The rules that apply:

1. **Progressive items are allowed** (`canGiveProgressive`): the copy becomes the line's stand-in pickup (Progressive
   Items guide).
2. **The first Bomb Bag is never behind a bombable rock** (`markSpotsBehindBombRocks`): a spot the logic can't reach
   with every item except the bomb bags and the Megaton Hammer never gets `BombBag_Small` or any
   `Progressive_BombBag` copy. With the logic below, that is **every Kokiri Forest rupee spot** (their rule needs
   bombs), and most others.
3. **Own-dungeon items** can't be here (rupee spots are overworld): `allowed` refuses an `@Dungeon` item outside its
   dungeon. Key rings in "Any Dungeon" mode are refused too; "Overworld" and "Anywhere" allow them.
4. **Child-only items** (`mustBeFoundAsChild`, `Filler.keepSpotsChildReaches`): the Kokiri Sword always, and with
   the Door of Time closed the Song of Time, Ocarinas, Spiritual Stones, Slingshot, Boomerang and Bomb Bag, only where
   child Link reaches by himself.
5. Exclusions, Item Restrictions and the Closed Forest Slingshot rule work as everywhere else.

---

## 5. Logic for rupee spots (`fill.locationRuleFor`, `src/logic/logic.zig`)

```python
def location_rule_for(loc):
    if loc.rule_key: return ("special", loc.rule_key)
    if loc.kind == "rupee" and loc.region == "ZoraDomain":
        return "zora_domain_pool"
    ...
    return ("overworld", region=loc.region, child="child" in loc.ages, adult="adult" in loc.ages)

def check(state, rule):
    if rule == "zora_domain_pool":
        # the six blue rupees at the bottom of Zora's Domain's pool
        return (state.is_("zd_child") and scale(state)) or (state.is_("zd_adult") and state.has("HeavyBoot"))
    if rule[0] == "overworld":
        o = rule
        return (o.adult and overworld_check(state, o, "adult")) or (o.child and overworld_check(state, o, "child"))

def overworld_check(state, o, age):
    if not region_access(state, o.region, age): return False
    return region_extra(state, o.region, age)        # the region's "hidden spots" requirement
```

Every other rupee spot gets its region's whole `regionExtra` requirement at the age it is reached:

| Region | Requirement for its rupee spots |
| --- | --- |
| KokiriForest | bombs and Song of Storms |
| HyruleField | bombs, a scale, and (child or a hookshot) |
| ZoraRiver | bombs and (child or Hover Boots) |
| ZoraFountain | child: a scale; adult: Iron Boots |
| DeathMountainCrater | bombs and (child or Goron Tunic + hookshot) |
| DeathMountainTrail | bombs |
| Graveyard | bombs, Sun's Song and Zelda's Lullaby |

("bombs" needs the Goron Bracelet too unless the bomb patch makes bag bombs work without it: `logic.bombs`.)

This is far stricter than the rupees need: most of them lie in the open. The logic was written to be safe for
grottos and hidden spots, and rupee spots reuse it. Effects you will see:

- Items land on rupee spots late in a seed.
- A test plan that forces an item onto a Kokiri Forest rupee spot needs bombs and the Song of Storms (so an Ocarina)
  in logic, which can make such plans fail to generate unless the logic is off.

If you port this, give rupee spots per-spot rules if you can. The stable ids make that easy to key.

---

## 6. Patching a rupee spot (`src/generator/patches.zig`, `src/generator/pickups.zig`)

### 6.1 Which spots are edited

`writePatches` skips a spot whose item is its own vanilla rupee. Every other one gets an edit per stage-file copy,
matched by `Hash`, applied by `patchActor` (the `else` branch):

```python
def patch_rupee_spot(actor, loc, item):
    chain = progressive_chain_of(item)
    world_actor = chain.ground_pickup_item if chain else actor_for(item, context="world")
    placed = cloner.world_actor(world_actor, auto=(item != loc.vanilla))
    rest_on_original_model_bottom(actor, new_actor=placed)    # old actor: the rupee
    actor["Gyaml"] = placed
    # Hash and Presence stay: the spot's own save flag
```

`actor_for(item, "world")` (`ItemTable.actorFor`) tries `Obj_`, `Item_`, `TBox_`, `Weapon_` prefixes, preferring an
actor that has a PouchActorInfo row. So:

- another rupee, a Piece of Heart, bombs, nuts, a small key: the game's own `Obj_` pickup, used as is (a red rupee
  on a green rupee's spot is just `Obj_Rupee_Red`; same model bottom, so no height change);
- a key item (`Item_Hookshot`, a medallion, a song...): cloned into a pickup, `Obj_Rando_<item>`, then its walk-over
  copy `Obj_RandoAuto_<item>`;
- the Weird Egg is written as the Cucco (`handedOutActorForId`).

### 6.2 The world pickup builder, in short (`PickupCloner.worldActor`, `build`, `buildAuto`)

- **Template**: `Obj_Arrow_Fire` (Lake Hylia's Fire Arrows, an `Obj_Item_Base` pickup that gives a key item). The
  clone's ActorParam takes the item's `ActorNameRef`, `ModelInfoRef`, `AnimationRef`, `GameParameterTableRef`,
  `ELinkRef`, `SLinkRef`, `CaptureRef`, read through the item's `$parent` chain.
- **Pouch content**: the template's, with `$parent` = the item's own pouch file and `PouchActor` = the item.
- **Physics: the rupee's own body**, copied from `Obj_Rupee_Green` (`world_physics_files`, `PhysicsRef` =
  `?Component/Physics/Rupee.engine__component__PhysicsParam.bgyml`). This matters most on rupee spots (see 7.1).
- **Walk-over**: `buildAuto` swaps the clone's `AttentionSenderRef` for `AutoPickUpItem` and adds the attention files
  from `Obj_Rupee_Green`, so the item is collected by walking into it, like the rupee it replaces. Pickups with their
  own AI (`Obj_Heart_Piece`, `Obj_Bottle_Letter`) keep needing A.
- **New pack, size table entries** (each grown by the byte difference from the template's), and **RSDB rows**
  (ActorInfo from the template with the item's model fields, `ActorName` and the larger memory sizes; GameActorInfo
  from the template; PouchActorInfo from the item, or the template's if it has none).
- Songs borrow Sheik's harp model; items with an empty animation list keep the template's animations.
- The Ocarina of Time's own pickup `Obj_Ocarina_Time` is rebuilt too, as its native body is a stone box
  (`native_pickups_with_solid_body`).

Full step list: Freestanding Items guide, section 6.4.

### 6.3 Height and culling (`restOnOriginalModelBottom`)

The rupee's model has its origin at its bottom; an `Item_` model has its origin in its middle. The placement moves
up or down by the difference of the model bottoms (ActorInfo `ModelAabbMin.Y`), times the placement's Y scale, lowered
at most 0.35 m, plus measured corrections; changes under 5 mm are skipped:

```python
lift = max(-0.35, (rupee_bottom - item_bottom) * scale_y) + measured_extra_lift(item) * scale_y
if abs(lift) >= 0.005:
    actor["Translate"][1] += lift
```

Model boxes that describe how Link *wears* an item (Gauntlets, Lens of Truth) are replaced by the display box or
recentred, both for the height and for the pickup's own ActorInfo row, because the game culls a model by its box.

---

## 7. Pitfalls learned the hard way

1. **Underwater rupees and solid bodies (0.8.0).** Kokiri Forest has rupees under water by Mido. Pickups cloned from
   the Fire Arrows had its solid body (LayerEntity `Object`, contact `HitToBlockable`): an invisible block above the
   item that Link stood on and couldn't swim past; only the Boomerang got the item (test report: the Ocarina of Time
   on "Kokiri Forest Freestanding Rupee 8", next to Mido; test plan `bugfix_underwater_items.test.toml` checks the
   fix). Fix: every built world pickup takes the rupee's body (`DropItem_0`, `HitOnlyGroundAndObject`), which only
   rests on the ground; its pickup area is also a little larger.
2. **The Ocarina of Time's native pickup is a 2 m stone box** (Box controller, `GroundObject`, Mass 2000, `HitAll`):
   an invisible wall around the item (report from a 0.7.x seed: an Ocarina in Kokiri Forest behind an invisible
   block). As an `Obj_` actor it was used as is and never got the rupee body; it is now rebuilt like any other pickup
   (0.8.3). In 0.8.x the Ocarinas are progressive, so a normal seed puts the stand-in there, not this actor.
3. **The Lens of Truth was hidden in the ground (0.8.1).** Its model box is where it sits on Link's eye (0.92 to
   1.04 m up), so resting it by that box put it 0.25 m into the ground: it could be picked up but not seen (seed
   BWNKNDCCY3, Kokiri Forest's rupee spot 7 by the shop). Fix: its box is recentred on the origin.
4. **Gauntlets floated and vanished**: their box is the pair on Link's arms; a pickup with it was a metre off and
   culled (HEIGHTTEST1). Fix: the `Pouch_Gauntlet_*` display box.
5. **Don't sink a pickup more than 0.35 m**: it is collected at its origin; the Lens in the Kokiri Forest stream
   couldn't be reached.
6. **Iron and Hover Boots sank** a quarter of their height: +0.10 m measured correction.
7. **Scrub-drop rupees** in the Deku Tree spawn inside the scrub's flower; an item there can't be picked up. Skip
   them by their Presence flag.
8. **Keep the placement `Hash`**: it is the rupee's save key. That is what makes "collected once" free.
9. **Conservative logic** makes rupee spots late and can make test plans unplaceable (section 5).
10. **Gold Skulltula drops in mid-air** are why every shuffled ground item is walk-over, not only rupee spots; and a
    Skulltula that dropped a rupee once came back after the rupee was picked up (fixed in 0.7.0). Those are Gold Skulltula
    spots, patched with a token-based pickup instead (`PickupCloner.tokenActor`), not covered here.

---

## 8. Credits

- The rupee locations, the scan, the world pickups cloned from the Fire Arrows, the walk-over copies, the rupee body,
  and the height, box and culling corrections are this project's own (the Zig code ports its own earlier Python
  version).
- Adapted from OotrR (https://github.com/Mozencaz/OotrR, MIT): reading an item through its `$parent` chain and the
  PouchActorInfo row fallback used by the pickup builder (`item_forms.py`), and the new key item recipe used by
  progressive stand-ins. See `THIRD_PARTY.md`.

---

## 9. Files and functions

| File | What to read |
| --- | --- |
| `src/game/world.zig` | `stageKind` (the rupee line and its comment), `scrub_drop_flag`, `World.scanStages`, `canon`, `Location`, `ItemTable.actorFor`, `handedOutActorForId` |
| `src/settings/table.zig` | the `shuffle_rupees` entry (tooltip) and the presets |
| `src/generator/fill.zig` | `Plan.isShuffledLocation`, `Plan.allowed`, `isGroundSpot`, `canGiveProgressive`, `markSpotsBehindBombRocks`, `mustBeFoundAsChild`, `locationRuleFor` (`zora_domain_pool`), `refill_fallback`, `Filler.run` |
| `src/logic/logic.zig` | `LocationRule.zora_domain_pool`, `check`, `overworldCheck`, `regionAccess`, `regionExtra`, `bombs` |
| `src/generator/patches.zig` | `writePatches`, `patchActor` (the `else` branch), `requireActor`, `restOnOriginalModelBottom` |
| `src/generator/pickups.zig` | `PickupCloner.worldActor`, `build`, `buildAuto`, `world_physics_source` / `world_physics_files`, `native_pickups_with_solid_body`, `auto_source` / `auto_files`, `modelBottom`, `display_box_actors`, `recentred_box_actors`, `measured_extra_lift`, `finish` |
| `src/generator/progressive_pickups.zig` | progressive copies on rupee spots (Progressive Items guide) |
