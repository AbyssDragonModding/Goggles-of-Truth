# Porting guide: Potsanity

How to rebuild Goggles of Truth's **Potsanity** (`shuffle_pots`, released in 0.8.6) in a Python randomizer for the
Switch 2 remake of Ocarina of Time. The examples are shaped to fit OotrR (https://github.com/Mozencaz/OotrR) and
Clawshot (https://github.com/hiKareeem/Clawshot). Written for a developer who knows OoT randomizers and Python but not
this codebase or Zig.

The **Potsanity technical reference** (`docs/porting/potsanity_technical.md`) has every fact this guide relies on:
data formats, counts, the reasons behind each choice, and what is tested in-game. Section numbers like "TR 9.4" point
there. The world-pickup builder that pot drops reuse is explained in full in the **Freestanding Items guide**
(`docs/porting/freestanding_items.md`, section 6.4).

Checked against branch `0.8.x-dev` (placement version 0.8.6) and the romfs with `GameDataList.Product.110`.

---

## 1. The idea in one paragraph

Every plain breakable pot (`Obj_Pot_A_01`..`08`) whose placement hash is a save key in `GameDataList` is a check:
474 of them, after leaving out adult Kakariko / adult Zora's Domain (they have an `_Adult_Alternative` stage
version). A pot holding a different item than its vanilla drop is patched in five ways:

1. its placement's `Dynamic.Drop__DropActor` names a world pickup for the item;
2. its `Drop__DropTable` goes;
3. its `Gyaml` becomes a copy of the pot actor with `NoRespawn`;
4. its placement gets `Scale` 1.15;
5. its own save key loses the "resets" bit (ResetTypeValue 88 → 24).

The pot then stays broken for good, so its item drops once. Nothing needs an event flow or AI edit, and there is no
new save flag. Track the check by the pot's own hash in the save's removed-object list.

---

## 2. What you need

| Need | Format | Python |
| --- | --- | --- |
| Stage files `Banc/*/*.bcett.byml.zs` | zstd (dictionaries in `Pack/ZsDic.pack.zs`) + BYML v7 | `zstandard`; a BYML codec that keeps types (U64 hashes, F32 floats) and the file's version: OotrR `formats/byml_codec.py`, Clawshot `formats/byml.py`, or `oead.byml` |
| `GameData/GameDataList.Product.110.byml.zs` | zstd + BYML | same |
| Actor packs `Pack/Actor/*.pack.zs` | zstd + SARC | OotrR `byml_codec.build_sarc`, Clawshot `formats/sarc.py`, or `oead.Sarc`/`SarcWriter` |
| Size table `System/Resource/ResourceSizeTable.Product.*.rsizetable.zs` | zstd + RESTBL (CRC32-keyed) | OotrR `game/resource_allocations.py`, Clawshot `formats/rstb.py`, or the `restbl` package |
| RSDB `RSDB/ActorInfo.Product.*.rstbl.byml.zs` etc. | zstd + BYML arrays of rows | your BYML codec (OotrR `item_forms.add_rsdb_rows`) |
| Event flows (evfl) | not needed | — |
| AI (AINB) | not needed | — |

No evfl or AINB editing is needed for this design. OotrR's experimental pot shuffle uses an AINB node
(`OneShotSetNonStructGameDataBool`) to write a "collected" flag. This design gets "once only" from the save key
instead, which is simpler and was confirmed in-game (TR 9.5, 10).

---

## 3. Step map: Zig piece → Python

| Zig (Goggles of Truth) | What it does | OotrR home | Clawshot home |
| --- | --- | --- | --- |
| `world.isBreakablePot` | is this `Gyaml` a pot? | `game/extra_sources.py` (kind `pots`) | `census/` |
| `World.savedObjectKeys` | the `Bool64bitKey` hashes | new helper next to `patching/game_defaults.py` | `patch/gamedata.py` |
| `World.scanStages` (pot branch) | find pots, ages, Alternative filter | `extra_sources.py` / `game/remake_world.py` groups | census → `data/locations.toml` |
| `world.potVanillaItem` | vanilla item for the pool | same place | `vanilla_item` in the TOML |
| `potLabel` + naming loop | stable names | AP-style names (your own table) | `name` in the TOML |
| `Plan.isShuffledLocation` (`.pot`) | setting gate | `logic/rando_options.py` `Option('shuffle_pots', ...)` | `data/settings.toml` + `app/settings.toml` |
| `fill.locationRuleFor` / `logic.regionExtra` | logic | `logic/world/regions/*.json` or `remake.json` | `data/world/remake/*.toml` |
| `Plan.allowed` (`ownDungeonItemFitsLocation`) | fill rules | `randomizer/full_randomizer.py` | `generate/fill.py` |
| `patchActor` `.pot` | placement edit | `randomizer_core.py` change records + `byml_writer.patch_strings` | `patch/write.py` `patch_tree` |
| `PickupCloner.oneTimePot` | `Obj_RandoPot_A_0N` pack | `patching/repeatable_adapter.py` style pack builder | `patch/containers.py` |
| `PickupCloner.potDropActor` | falling, lowered drop | your world-pickup builder + a lowered copy | `patch/drops.py` |
| `gamedata.makeObjectKeysPermanent` | ResetTypeValue 88 → 24 | new, next to `set_new_game_defaults` | `patch/gamedata.py` |
| `seedchecklist.saveShowsCheckDone` | tracker | your tracker / overlay | your tracker |

---

## 4. Finding the pots

```python
import os, re
import zstandard as zstd

U64 = 0xFFFF_FFFF_FFFF_FFFF
POT_RE = re.compile(r"^Obj_Pot_A_0[1-8]$")          # not _Respawn, _Dream, skull pots, cooking pots
SKIP_FOLDERS = {"BancBasedResource", "DreamWorld", "SageRoom"}
DUNGEON_AGES = {
    "InsideTheDekuTree": {"child"}, "DodongoCavern": {"child"}, "InsideJabuJabuBelly": {"child"},
    "BottomOfTheWell": {"child"}, "ForestTemple": {"adult"}, "FireTemple": {"adult"},
    "WaterTemple": {"adult"}, "ShadowTemple": {"adult"}, "SpiritTemple": {"child", "adult"},
    "IceCavern": {"adult"}, "GerudoTrainingGround": {"adult"}, "InsideGanonCastle": {"adult"},
    "GanonCastle": {"adult"},
}

def saved_object_keys(fs) -> set[int]:
    """Every Bool64bitKey hash: objects whose broken/taken state a save can keep."""
    root = byml_load(fs.read_zs("GameData/GameDataList.Product.110.byml.zs"))
    return {int(row["Hash"]) & U64 for row in root["Data"].get("Bool64bitKey", [])}

def file_ages(folder: str, fname: str) -> set[str]:
    if folder in DUNGEON_AGES:
        return set(DUNGEON_AGES[folder])
    m = re.search(r"_(Adult|Child)", fname)              # the FIRST marker decides
    if not m:
        return {"child", "adult"}
    return {"adult"} if m.group(1) == "Adult" else {"child"}

def pot_vanilla_item(drop_actor: str, drop_table: str) -> str:
    by_actor = {
        "Obj_Rupee_Green": "Rupee_Green", "Obj_Rupee_Blue": "Rupee_Blue", "Obj_Rupee_Red": "Rupee_Red",
        "Obj_Heart": "Heart", "Obj_Fairy": "Heart", "Obj_MagicJar_Small": "MagicJar_Small",
        "Obj_Bomb": "BombBundle_Small", "Obj_ArrowBundle_Small": "ArrowBundle_Small",
        "Obj_DekuStick": "DekuStickBundle_Small",
    }
    if drop_actor in by_actor:                            # a drop actor wins over a table
        return by_actor[drop_actor]
    for part, item in (("Heart", "Heart"), ("MagicJar", "MagicJar_Small"), ("Bomb", "BombBundle_Small"),
                       ("DekuStick", "DekuStickBundle_Small"), ("RangeWeapon", "ArrowBundle_Small")):
        if part in drop_table:                            # substring, in this order
            return item
    return "Rupee_Green"                                  # no drop, "None", Drop_ResourceSupply_* ...

def scan_pots(fs) -> dict[tuple[str, int], dict]:
    keys = saved_object_keys(fs)
    pots = {}                                             # (folder, hash) -> pot
    for folder in sorted(fs.listdir("Banc")):
        if folder in SKIP_FOLDERS or not fs.isdir(f"Banc/{folder}"):
            continue
        names = fs.listdir(f"Banc/{folder}")
        has_alt = any("_Adult_Alternative" in n for n in names)      # KakarikoVillage, ZoraDomain
        for fname in names:
            if not fname.endswith(".bcett.byml.zs") or fname.startswith("Demo_"):
                continue
            ages = file_ages(folder, fname)
            rel = f"Banc/{folder}/{fname}"
            root = byml_load(fs.read_zs(rel))
            for actor in root.get("Actors", []):
                if not POT_RE.match(actor.get("Gyaml", "")):
                    continue
                h = int(actor["Hash"]) & U64
                if h not in keys:                         # 9 Ganon's Castle pots: nothing keeps them broken
                    continue
                if has_alt and "adult" in ages:           # both adult versions: logic can't tell which loads
                    continue
                dyn = actor.get("Dynamic") or {}
                pot = pots.setdefault((folder, h), {
                    "folder": folder, "hash": h, "actor": actor["Gyaml"], "ages": set(), "refs": [],
                    "vanilla": pot_vanilla_item(dyn.get("Drop__DropActor", ""), dyn.get("Drop__DropTable", "")),
                    "room": dyn.get("DefaultDungeonRoomIndex"),
                    "pos": tuple(round(float(v), 2) for v in actor.get("Translate", [0, 0, 0])),
                })
                pot["ages"] |= ages
                pot["refs"].append((rel, h))
    return pots                                           # 474 on the 1.1.0 romfs
```

`round()` in Python rounds half to even, as the Zig does. If your BYML reader gives signed 64-bit ints, the `& U64`
is required: about half the hashes are above 2^63.

**Check:** `len(scan_pots(fs)) == 474`. Per folder: ShadowTemple 60, Market 54, BottomOfTheWell 42,
InsideGanonCastle 40, DodongoCavern 37, SpiritTemple 30, ForestTemple 28, WaterTemple 24, InsideJabuJabuBelly 19,
FireTemple 18, GerudoFortress 15, IceCavern 15, GoronCity 13, HyruleField 11, KakarikoVillage 10, and 8 each for
GerudoValley, HountedWasteland, KokiriForest, ZoraFountain and ZoraRiver; then DeathMountainCrater 7, HyruleCastle 6,
ZoraDomain 5.

---

## 5. Generating the locations

### 5.1 Names that match Goggles of Truth

Matching the names lets players, trackers and test plans share them ("Hyrule Castle Town Child Pot 16",
"Fire Temple Pot 15 (room 10)"). In Goggles of Truth, `n` counts over *all* scanned stage locations sorted together
(chests, rupees... and pots), but it counts per (folder, label). Pots are the only locations with a "Pot" label, so
sorting the pots alone gives the same numbers:

```python
def pot_label(pot) -> str:
    if pot["folder"] in DUNGEON_AGES:
        return "Pot"
    if pot["ages"] == {"child"}: return "Child Pot"
    if pot["ages"] == {"adult"}: return "Adult Pot"
    return "Pot"                                          # Hyrule Castle (no age marker in its files)

def name_pots(pots, region_name) -> list[dict]:
    """region_name(folder) -> the game's English area text ("Market" -> "Hyrule Castle Town")."""
    ordered = sorted(pots.values(), key=lambda p: (p["folder"], "pot", p["room"] or 0, p["pos"]))
    counters, out = {}, []
    for p in ordered:
        label = pot_label(p)
        n = counters[(p["folder"], label)] = counters.get((p["folder"], label), 0) + 1
        room = f" (room {p['room']})" if p["room"] is not None else ""
        out.append({**p,
                    "id": f"stage:{p['folder']}:{p['hash']}",
                    "name": f"{region_name(p['folder'])} {label} {n}{room}",
                    "kind": "pot", "dungeon": p["folder"] if p["folder"] in DUNGEON_AGES else None})
    return out
```

The region names come from the game's location message file (`World.region_text`). The ones that differ from the
folder name: `Market` → "Hyrule Castle Town", `HountedWasteland` → "Mirage Desert", `InsideGanonCastle` → "Inside
Ganondorf's Castle", `InsideJabuJabuBelly` → "Lord Jabu-Jabu's Belly", `DodongoCavern` → "Dodongo Cavern",
`ZoraDomain` → "Zora Domain", `ZoraRiver` → "Zora River", `ZoraFountain` → "Zora Fountain". Verify the full list
against a Goggles of Truth spoiler log.

### 5.2 OotrR shape

OotrR keys extra sources as `folder#kind#Hash` (`game/extra_sources.py`, e.g. `'GoronCity#pots#13689358890044195995'`)
and names AP locations in `logic/world/locations.json`. A Potsanity entry could be:

```python
# extra_sources.py: a source per pot
key = f"{p['folder']}#pots#{p['hash']}"
source = {"resource": p["refs"][0][0], "actor": p["actor"], "folder": p["folder"], "hash": str(p["hash"]),
          "before": dyn.get("Drop__DropActor", ""), "dynamic": dyn, "position": p["pos"],
          "vanilla": p["vanilla"], "name": p["name"]}
```

```json
"Hyrule Castle Town Child Pot 16": {"type": "Pot", "scene": "Market", "vanilla": "Green Rupee", "categories": ["Pots"]}
```

OotrR's current pot shuffle only takes pots with an explicit `Drop__DropActor`, plus empty `Obj_Pot_A_01`/`A_08`.
This guide takes every pot that has a save key, whatever its drop.

### 5.3 Clawshot shape (`data/locations.toml`)

```toml
[[location]]
id = "2503132981930328096"
kind = "pot"
area = "Market"
name = "Hyrule Castle Town Child Pot 16"
vanilla_item = "Rupee_Green"
ages = ["child"]
stage = "Banc/Market/Market_Child_Static.bcett.byml.zs"
```

Generate the file with the census (`census/`), as the other kinds are. Clawshot's own research
(`plans/rounds/r10-pots.md`) counts 530 pot copies before filtering; after the filters in section 4 there are 474.

---

## 6. Settings and pool

- One boolean, default off. Goggles of Truth turns it on in its Expert and Hell presets.
  - OotrR: `Option('shuffle_pots', 'Items', 'Potsanity', ((False, OK), (True, OK)), False, ..., kind='bool')`. OotrR
    already has a `shuffle_pots` option with values off/all; reuse it.
  - Clawshot: a `[shuffle_pots]` table in `app/settings.toml` (`kind = "boolean"`, `group = "Items"`) and a default in
    `data/settings.toml`.
- When on, each pot is a shuffled location and adds its `vanilla` item to the pool: 474 junk items.
- Seeds: adding the pot scan changes your location list. If your project keeps a placement or seed-compatibility
  version, the scan bumps it (Goggles of Truth bumped `placement_version` to 0.8.6), even when the setting is off, if
  the scan feeds the random stream. Keep the location list in a stable order.

---

## 7. Logic entries

Goggles of Truth gives pots the area's general rule (TR 7):

- dungeon pots: "the whole dungeon";
- overworld pots: reach the area at the pot's age, plus the area's hidden-spot rule.

That is safe but strict. A port with real region logic should do better: give each pot the rule of the room or
sub-region it stands in. Breaking a pot needs nothing (lift and throw it, as either age), so in most cases
**reaching the pot is the whole rule**.

To start out matching Goggles of Truth exactly, here are its rules as OoTR-style rule strings:

```python
# Goggles of Truth regionExtra, per age, as OoTR-style rule strings (the pot must also be reachable at that age)
POT_AREA_RULES = {
    # folder:            (child rule, adult rule)
    "KokiriForest":        ("has_explosives and can_play(Song_of_Storms)", "has_explosives and can_play(Song_of_Storms)"),
    "HyruleField":         ("has_explosives and can_dive", "has_explosives and can_dive and can_use(Hookshot)"),
    "Market":              ("True", "True"),
    "HyruleCastle":        ("has_explosives", "has_explosives"),
    "KakarikoVillage":     ("has_explosives", None),            # no adult pots
    "GoronCity":           ("has_explosives", "has_explosives and can_use(Silver_Gauntlets)"),
    "DeathMountainCrater": ("has_explosives", "has_explosives and can_use(Goron_Tunic) and can_use(Hookshot)"),
    "ZoraRiver":           ("has_explosives", "has_explosives and can_use(Hover_Boots)"),
    "ZoraDomain":          ("True", None),
    "ZoraFountain":        ("can_dive", "can_use(Iron_Boots)"),
    "GerudoValley":        ("has_explosives and can_dive", "has_explosives and can_use(Megaton_Hammer) and can_use(Hookshot)"),
    "GerudoFortress":      (None, "can_use(Hookshot) and Gerudo_Membership_Card"),
    "HountedWasteland":    ("False", "True"),                    # child Link never reaches the desert
}
```

`can_dive` stands for "has a scale". Rename the helpers to your `helpers.json` macros. For explosives, Goggles of
Truth means a Bomb Bag, plus the Goron Bracelet unless its bomb patch is on. That is a remake quirk (bag bombs are
lifted objects), so check how your logic already models it.

Where to put them:

- **OotrR** (`logic/world/regions/*.json`, string rules compiled by `logic/rules.py`): add each pot to its
  sub-region's `locations` with `"True"` (or the room's needs). Use `logic/world/remake.json` `location_rules` with a
  `"why"` for anything remake-specific.
  ```json
  {"region_name": "Market", "locations": {"Hyrule Castle Town Child Pot 16": "is_child"}}
  ```
- **Clawshot** (`data/world/*.toml`, `ast`-parsed rules): add the pots to `[region.locations]`. Clawshot's
  `data/world/remake/pot_drops.toml` already takes pot-only stick and nut events out of logic, and it stays right with
  Potsanity on.
  ```toml
  [region.locations]
  "Hyrule Castle Town Child Pot 16" = "is_child"
  ```

Dungeon pots go in the dungeon's room regions. The Zig code uses "dungeon done" only because it has no room-level
logic.

---

## 8. Fill rules

Port these from `Plan.allowed` (TR 8):

```python
def pot_allows(loc, item) -> bool:
    # progressive items: fine, the pot drops the line's stand-in pickup (any ground spot can)
    # a dungeon's own items: small keys only inside that dungeon; its map, compass, boss key only in chests
    if item.dungeon is not None:
        if loc["dungeon"] != item.dungeon:
            return False
        if item.kind in ("map", "compass", "boss_key"):
            return False
    return True
```

There is no "keep pots for junk" rule and no "keep junk off pots" rule. Any junk works, because a pot drops an
ordinary world pickup, unlike a Gold Skulltula's token-based drop. The general rules still apply, as they do
elsewhere in your fill.

---

## 9. Patch writes

Work per stage file: group the edits by file, load, edit, dump with the same BYML version, and compress with the same
dictionary. Every pot is in exactly one file.

### 9.1 The placement

```python
POT_SCALE = 1.15

def patch_pot_placement(actor: dict, item, vanilla, builder) -> int | None:
    """Returns the pot's hash when it was edited (for the save-key step), else None."""
    if item == vanilla:
        return None                                       # left as is: plain, respawning, normal drop
    world_actor = item.ground_pickup if item.progressive else actor_for(item, context="world")
    dyn = actor.setdefault("Dynamic", {})
    dyn["Drop__DropActor"] = builder.pot_drop_actor(world_actor)       # 9.3
    dyn.pop("Drop__DropTable", None)                     # else it drops its hearts/rupees too
    one_time = builder.one_time_pot(actor["Gyaml"])                     # 9.2
    if one_time:
        actor["Gyaml"] = one_time
    actor["Scale"] = [F32(POT_SCALE)] * 3                 # the tell; no vanilla pot has a Scale
    return int(actor["Hash"]) & U64                       # Hash, Translate, Rotate, SRTHash stay
```

- **OotrR** (`byml_writer.patch_strings` records): `('Actors', idx, 'Dynamic', 'Drop__DropActor')` and
  `('Actors', idx, 'Gyaml')` fit the existing string patcher. Removing `Drop__DropTable` and adding `Scale` change the
  structure, so use `byml_codec.load`/`dump` for pot stage files, or extend the patcher. `randomizer_core.py` already
  adds `Scale` for some Gyaml swaps.
- **Clawshot** (`patch/write.py` `patch_tree`): match by `a.get("Hash") == change.id`, check that `Gyaml` is the
  census value, then apply the edits above. A pot's census `Drop__DropActor` may be missing; don't require it.

### 9.2 The one-time pot actor

```python
POT_NO_RESPAWN = "?Component/ActorGameDataSetting/NoRespawn.game__component__ActorGameDataSetting.bgyml"

def work_path(p: str) -> str:                            # "X.bgyml" -> "Work/X.gyml"
    return "Work/" + p[: -len(".bgyml")] + ".gyml" if p.endswith(".bgyml") else p

def build_one_time_pot(fs, out, restbl, rsdb, pot: str) -> str | None:
    clone = "Obj_RandoPot_" + pot[len("Obj_Pot_"):]       # Obj_Pot_A_03 -> Obj_RandoPot_A_03
    raw = fs.read_zs(f"Pack/Actor/{pot}.pack.zs")         # the decompressed SARC
    pack = sarc_read(raw)                                 # {path: bytes}
    old_param_path = f"Actor/{pot}.engine__actor__ActorParam.bgyml"
    if old_param_path not in pack:
        return None
    old_param_len = len(pack[old_param_path])
    param = {
        "$parent": work_path(old_param_path),
        "Components": {
            "ActorNameRef": f"?ActorSystem/ActorName/{clone}.engine__actor__ActorName.bgyml",
            "ActorGameDataSetting": POT_NO_RESPAWN,       # instead of SupplyObject: don't come back
        },
    }
    new_param_path = f"Actor/{clone}.engine__actor__ActorParam.bgyml"
    new_param = byml_dump(param, version=byml_version(pack[old_param_path]))
    pack[new_param_path] = new_param
    data = sarc_write(pack)
    out.write_zs(f"Pack/Actor/{clone}.pack.zs", data)    # same zstd dictionary as the source pack

    # size table keys are the paths without ".zs"; both entries are new
    restbl_add_new(restbl, f"Pack/Actor/{clone}.pack",
                   restbl[f"Pack/Actor/{pot}.pack"] + max(0, len(data) - len(raw)))
    restbl_add_new(restbl, new_param_path,
                   scaled_param_size(restbl[old_param_path], len(new_param), old_param_len))
    rsdb_copy_rows(rsdb, src=pot, clone=clone, own_actor_name=True)
    return clone
```

The original pack is kept unchanged: the clone is a *new* actor, so plain pots elsewhere keep respawning. Clawshot's
research warns against changing the shared pot pack, and this design doesn't. Memoise by pot name, since there are
only eight pot actors.

Size table and RSDB helpers (TR 9.3):

```python
def scaled_param_size(old_entry: int, new_len: int, old_len: int) -> int:
    """A parameter file's entry is the memory its parsed objects take, not its byte size: grow it in proportion,
    plus a quarter. (Growing it only by the added bytes crashed the game in Goggles of Truth's testing.)"""
    if old_len == 0 or new_len <= old_len:
        return old_entry
    scaled = old_entry * new_len // old_len
    return min(scaled + scaled // 4, 0xFFFF_FFFF)

def restbl_add_new(restbl, path: str, size: int) -> None:
    if path in restbl:
        return                                            # never overwrite an existing entry
    if restbl.crc_taken(path):                            # CRC32 collision with another path
        log(f"warning: size-table hash collision for {path}; skipped")
        return
    restbl[path] = size

def rsdb_copy_rows(rsdb, src: str, clone: str, own_actor_name: bool) -> None:
    for table in rsdb.tables:                             # ActorInfo, GameActorInfo, ... (wherever src has a row)
        row = table.find(src)
        if row is None or table.find(clone):
            continue
        row = deep_copy(row)
        row["__RowId"] = clone
        if own_actor_name and "ActorName" in row:
            row["ActorName"] = clone                      # actors loaded together must not share an ActorName
        table.insert_sorted(row)
```

OotrR has these pieces as `resource_allocations.add_resources` (sorted CRC32 entries) and
`item_forms.add_rsdb_rows`. Clawshot has `formats/rstb.py` and the row transforms in `patch/containers.py`.

### 9.3 The drop actor

```python
HOVERING_PICKUPS = {"Obj_Token_Gold", "Obj_Heart_Piece", "Obj_Heart_Container"}
RUPEE_PHYSICS_REF = "?Component/Physics/Rupee.engine__component__PhysicsParam.bgyml"
MAX_DROP_LIFT = 0.5

def pot_drop_actor(builder, world_actor: str) -> str:
    if world_actor in HOVERING_PICKUPS:
        # these float where they appear: rebuild them as a normal world pickup on the rupee body, name Obj_RandoFall_*
        base = builder.build_world_pickup(world_actor, prefix="Obj_RandoFall_", walk_over=False)
    else:
        # your freestanding-item builder: an Obj_ pickup as is, else a clone Obj_Rando_<item> from Obj_Arrow_Fire,
        # then its walk-over copy Obj_RandoAuto_<item>; all on the rupee body
        base = builder.world_actor(world_actor, walk_over=True)
    return builder.lowered_drop(base) or base
```

`lowered_drop` exists because a dropped pickup rests on its body, and the body's bottom is the actor's origin. An
`Item_` model is drawn around its centre, so without this it lies half in the floor:

```python
def lowered_drop(builder, base: str) -> str | None:
    bottom = builder.model_bottom(base)                  # ActorInfo ModelAabbMin.Y (with your box fixes)
    if bottom is None:
        return None
    lift = min(max(0.0, -bottom) + builder.measured_extra_lift(base), MAX_DROP_LIFT)
    if lift < 0.02:
        return None                                       # rupees, hearts...: already rest on the floor
    pack = sarc_read(builder.read_pack(base))
    param_path = f"Actor/{base}.engine__actor__ActorParam.bgyml"
    param = byml_load(pack[param_path])
    if param["Components"].get("PhysicsRef") != RUPEE_PHYSICS_REF:
        return None                                       # a body of its own (e.g. a small key): leave it
    tail = strip_first_prefix(base, ("Obj_RandoAuto_", "Obj_Rando_", "Obj_RandoFall_")) or base.split("_", 1)[1]
    clone = "Obj_RandoDrop_" + tail

    renames = {}
    for old, stem in (("Phive/ShapeParam/Rupee_Body_0.phive__ShapeParam.bgyml", "Body"),
                      ("Phive/ShapeParam/Rupee_Tgt_0.phive__ShapeParam.bgyml", "Tgt")):
        shape = byml_load(pack[old])
        lower_y(shape, lift)
        new = f"Phive/ShapeParam/{clone}_{stem}.phive__ShapeParam.bgyml"
        pack[new] = byml_dump(shape, version=byml_version(pack[old]))
        renames[work_path(old)] = work_path(new)

    ctrl_old = "Phive/ControllerSetParam/Rupee.phive__ControllerSetParam.bgyml"
    ctrl = byml_load(pack[ctrl_old])
    for entry in ctrl["ShapeNamePathAry"]:
        entry["FilePath"] = renames.get(entry["FilePath"], entry["FilePath"])
    ctrl_new = f"Phive/ControllerSetParam/{clone}.phive__ControllerSetParam.bgyml"
    pack[ctrl_new] = byml_dump(ctrl, version=byml_version(pack[ctrl_old]))

    phys_old = "Component/Physics/Rupee.engine__component__PhysicsParam.bgyml"
    phys = byml_load(pack[phys_old])
    phys["ControllerSetPath"] = work_path(ctrl_new)
    phys_new = f"Component/Physics/{clone}.engine__component__PhysicsParam.bgyml"
    pack[phys_new] = byml_dump(phys, version=byml_version(pack[phys_old]))

    param["Components"]["PhysicsRef"] = "?" + phys_new
    pack[f"Actor/{clone}.engine__actor__ActorParam.bgyml"] = byml_dump(param, version=byml_version(pack[param_path]))

    builder.write_pack(clone, sarc_write(pack))
    # size table: each new file scaled_param_size(...) from its source's entry; the pack = base pack entry + growth
    # (base made this run, so no entry yet: Obj_Arrow_Fire's pack entry + the new pack size). RSDB rows: copy base's.
    return clone

def lower_y(node, lift: float) -> None:
    """Every float under a key "Y" (centres, box corners) minus lift; Tensor and Axis are not positions."""
    if isinstance(node, dict):
        for k, v in node.items():
            if k in ("Tensor", "Axis"):
                continue
            if k == "Y" and isinstance(v, float):
                node[k] = F32(v - lift)
            else:
                lower_y(v, lift)
    elif isinstance(node, list):
        for v in node:
            lower_y(v, lift)
```

The builder must keep the file's float type (F32) and the BYML version. Memoise drop actors by base name: a seed with
50 Green Rupees on pots builds nothing at all, and one with three Hookshots builds one `Obj_RandoDrop_Hookshot`.

### 9.4 The save keys (the "collected once" part)

After all stage files are written:

```python
RESETS_BIT = 64                                           # pots' keys: 88 = 24 | 64; rupees' and chests': 24

def make_object_keys_permanent(gamedata_root: dict, pot_hashes: list[int]) -> int:
    rows = {int(r["Hash"]) & U64: r for r in gamedata_root["Data"]["Bool64bitKey"]}
    changed = 0
    for h in pot_hashes:
        row = rows.get(h)
        if row is None:
            log(f"warning: no save key {h}; that pot comes back once broken")
            continue
        value = int(row["ResetTypeValue"])
        if value & RESETS_BIT:
            row["ResetTypeValue"] = same_int_type(row["ResetTypeValue"], value & ~RESETS_BIT)   # keep I32/U32
            changed += 1
    return changed
```

Write `GameData/GameDataList.Product.110.byml.zs` back with the same BYML version and zstd dictionary. Don't touch
`ExtraByte`, `SaveFileIndex` or `MetaData`: no rows are added, so `SaveDataSize` is unchanged.

OotrR's `patching/game_defaults.py` and Clawshot's `patch/gamedata.py` already load and write this file for new-game
defaults. Add this function next to them, and run it in the same load/write pass if those also change the file.

**Don't use `hash ^ 2`.** Every pot also has a `hash ^ 2` key (ResetTypeValue 24), as Gold Skulltulas do. The
token's AI writes it for Skulltulas only. An early Goggles of Truth design used the token drop and that key, and
in-game saves showed it was never set for pots (TR 11).

---

## 10. Spoiler and tracking

- **Spoiler**: list pots like any other location, by name, under their area (Lake Hylia and Lon Lon Ranch pots are
  in the `HyruleField` folder).
- **Tracker** (OotrR overlay, Clawshot UI): read the save's `progress.sav`. Its table is (u32 MurmurHash3 name hash,
  u32 value) pairs from 0x20. A pair with hash 0 starts a section, and its value is the type. In a type-32 section,
  one entry's value is the offset of a u64 list that runs to the end of the file. A pot check is done when its own
  hash is in that list:

```python
import struct

def removed_object_keys(sav: bytes) -> set[int]:
    data_area = struct.unpack_from("<I", sav, 8)[0]
    section, keys = None, set()
    for off in range(0x20, data_area, 8):
        name_hash, value = struct.unpack_from("<II", sav, off)
        if name_hash == 0:
            section = value
        elif section == 32:
            keys.update(struct.unpack_from(f"<{(len(sav) - value) // 8}Q", sav, value))
    return keys

def pot_done(pot_hash: int, removed: set[int]) -> bool:
    return pot_hash in removed               # broken = done; the drop itself leaves no trace
```

  The magic (0x01020304) is at offset 0, the format version at 4 and the data-area offset at 8. Check them against
  `src/platform/gamesave.zig` before you rely on them. A plain pot's key is in the list only until it resets. A
  Potsanity pot's key is permanent.

---

## 11. Optional: a gold pot instead of the size tell

Goggles of Truth uses `Scale` 1.15 because it can't write the pot textures (formats 0x37/0x38, TR 9.6). A Python
port can do better with OotrR's approach:

- **OotrR** (`patching/source_textures.py`) ships `random_pot_Alb.bntx.zstd`. `gold_model(raw)` renames the albedo
  references in a copy of the model (`Rock_Pot_A_Alb`, `Rock_Pot_A_02..08_Alb` → `random_pot_Alb`), and its
  `visibility_ai` switches models by the collection flag.
- **Combined with this design**: point the `Obj_RandoPot_A_0N` clone's `ModelInfoRef` at a gold model copy. Only
  shuffled pots use the clone, so no AI switch is needed: the pot is gone once broken.

Credit OotrR (MIT) if you reuse its textures or code.

---

## 12. Testing

Offline checks, no game needed:

1. `len(scan_pots(fs)) == 474`, and the per-folder counts in section 4.
2. No location from an `_Adult_Alternative` file, no `Obj_Pot_A_0N_Respawn`, no `_Dream`, and nothing from
   `GanonCastle`.
3. `pot_vanilla_item("Obj_Rupee_Blue", "") == "Rupee_Blue"`, `("", "DropTable_Obj_Heart") == "Heart"`,
   `("", "DropTable_Obj_MagicJar_Small") == "MagicJar_Small"`, `("", "None") == "Rupee_Green"`. Over all 474:
   Rupee_Green 257, Heart 93, MagicJar_Small 54, Rupee_Blue 28, ArrowBundle_Small 26, BombBundle_Small 9,
   DekuStickBundle_Small 5, Rupee_Red 2.
4. Names: compare yours with a Goggles of Truth spoiler log made with Potsanity on, for example
   "Hyrule Castle Town Child Pot 16" = `stage:Market:2503132981930328096`.
5. After patching:
   - every edited pot has `Gyaml` `Obj_RandoPot_A_0N`, a `Drop__DropActor`, no `Drop__DropTable`, and `Scale`
     [1.15] × 3;
   - every `Obj_RandoPot_*`, `Obj_RandoDrop_*` and `Obj_RandoFall_*` pack exists and has its size-table entries
     and RSDB rows;
   - each edited pot's `GameDataList` row has ResetTypeValue 24, and every other row is unchanged.
6. Re-read every file you wrote (zstd → SARC → BYML) to catch encoding mistakes before the game does.

In-game, on Longshot or Triforce (the Goggles of Truth test plans `feature_086_potsanity_kakariko.test.toml` and
`feature_086_potsanity_dungeon.test.toml` are good models):

1. Put a key item, a Piece of Heart, a Gold Skulltula token and boots in the Kakariko child pots. Start as child
   with the Kokiri Sword.
2. Check that the pots are bigger, and are lifted and thrown as usual.
3. Break each one, by throwing it and with the sword. The item must fall and rest *on* the ground. It is collected by
   walking into it (a Piece of Heart needs A). The token must count as a token.
4. Leave the area, wait, and come back. Pots holding items stay gone, and plain pots return.
5. Save, then check the tracker marks the broken pots.
6. Throw a pot into water. The item should be lost: confirm that your tooltip warns players.
7. Try a dungeon pot with that dungeon's small key, a progressive item and a refill.

Watch for:

- **a crash on loading an area**: usually a size-table entry that is too small, or two actors with the same
  ActorName in RSDB;
- **an item stuck in the air**: a hovering native pickup used directly;
- **an item half in the floor**: no lowered drop.

---

## 13. Pitfalls learned the hard way

1. **Token pickups float** where the pot broke, even from a pot thrown at a wall. Pot drops must be falling world
   pickups (0.8.6 test report FEAT086POTK).
2. **The drop records nothing.** "Once only" has to come from the pot (NoRespawn + permanent key). Without that, a
   pot comes back and drops its item again.
3. **Don't make shuffled pots unliftable.** An early version did, so items couldn't be thrown off ledges, but players
   asked for normal pots back. The tooltip warning replaced it.
4. **Hashes are U64.** Mask signed reads.
5. **The Alternative stages** place the same adult pots with different hashes. Skip both versions unless your logic
   knows which one is loaded.
6. **Grow parameter-file size entries in proportion**, not by the added bytes (`scaled_param_size`).
7. **Give every clone its own `ActorName`** in RSDB.
8. **Remove the drop table** when you set the drop actor, or the pot drops its old junk too.
9. **Don't edit a pot whose item is its own vanilla junk**, or edit it consistently. Goggles of Truth leaves it
   plain, so the size tell means "holds something other than its normal drop".

---

## 14. Credits

- Potsanity, the scan, the one-time pot actor, the save-key edit, the lowered drop bodies and the size tell are this
  project's own (Goggles of Truth, Zig).
- The world-pickup builder pot drops reuse adapts OotrR (MIT) for reading an item through its `$parent` chain and
  the PouchActorInfo fallback; see `THIRD_PARTY.md`.
- The gold texture idea in section 11 is OotrR's.

---

## 15. Files and functions

The same table as the technical reference's section 13. Start with `world.zig` `scanStages` and `patches.zig`
`patchActor` `.pot`, then `pickups.zig` `oneTimePot` / `potDropActor` / `buildPotDrop` and `gamedata.zig`
`makeObjectKeysPermanent`.
