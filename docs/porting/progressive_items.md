# Porting guide: Progressive Items

How Goggles of Truth (a Zig randomizer for the Switch 2 remake of Ocarina of Time) gives out upgrades in order,
whatever order the player finds them in, at every kind of check: chests, character gifts, minigames, Business Scrubs,
shop shelves and items lying on the ground. Written for a developer who knows OoT randomizers and Python but not this
codebase or Zig.

Everything here was checked against the code on branch `0.8.x-dev` (version 0.8.3). File and function names are given
so you can read the original; line numbers are left out on purpose, as they move.

> **Status.** Progressive items are always on since 0.8.3: the old "Progressive Items" switch is gone
> (`settings.built_in` lists `progressive_items`, so old settings files still load). Event, chest and shop-shelf
> copies have been played in test seeds. Copies on the ground are the newest part: the header of
> `progressive_pickups.zig` still says "Not tested in-game yet", though two in-game reports from test seed PROGFINAL1
> (an empty caption softlock and a black screen in the Bazaar) were found and fixed there.

---

## 1. The idea in one paragraph

Each upgrade line (Hookshot -> Longshot, Goron Bracelet -> Silver -> Golden Gauntlets, ...) gets one item key,
`Progressive_<line>`. Every tier of that line in the item pool is replaced by a copy of it. The logic counts copies:
owning *n* copies means owning the first *n* tiers. When the player picks up a copy, the game must give the next tier
they don't own yet. The remake has no "progressive item" concept, so each kind of location gets its own trick:

| Location kind | How it picks the tier | Exact for any tier count? |
| --- | --- | --- |
| Event hand-overs (gifts, minigames, scrubs) | The flow asks the pouch "own tier n-1?" from the top tier down, then hands over the right one | Yes |
| Small chests (and big ones with Chest Size Matches Contents) | The game's own conditional chest makes **one** check | Two tiers: yes. Three tiers: only if the player already owns tier 1, so the fill enforces that |
| Items on the ground (freestanding, rupee spots, boss Heart Container spots, Gold Skulltula drops) | A stand-in item "Progressive <line>"; a hook at the end of every item get swaps it for the next tier | Yes |
| Shop shelves | The same, with a stand-in item per shelf | Yes |
| Big chests without Chest Size Matches Contents, invisible chests | Can't check anything | Never hold a copy |

---

## 2. The lines

Defined in `src/logic/progressive.zig` (`chains`). Each tier has its item key and the **pouch actor** name the game's
pouch query asks for. That is usually the `Item_` actor, except the gauntlets: the game keeps them in the pouch as
`Armor_*` actors, and its own flows ask for those (dump: `Npc_Goron_012_Child`, `Npc_Gerudo_004`).

| Line key | Tiers (item key -> pouch actor) | Ground stand-in | Its model |
| --- | --- | --- | --- |
| `Progressive_Ocarina` | `Ocarina_Fairy` -> `Item_Ocarina_Fairy`; `Ocarina_Time` -> `Item_Ocarina_Time` | `Item_Prog_Ocarina` | `Pouch_Ocarina_Fairy` |
| `Progressive_Hookshot` | `Hookshot`; `Longshot` | `Item_Prog_Hookshot` | `Item_Hookshot` |
| `Progressive_Strength` | `Gauntlet_Goron` -> `Armor_Child_Gauntlet_Goron`; `Gauntlet_Silver` -> `Armor_Adult_Gauntlet_Silver`; `Gauntlet_Gold` -> `Armor_Adult_Gauntlet_Gold` | `Item_Prog_Strength` | `Item_Gauntlet_Goron` |
| `Progressive_Scale` | `Scale_Silver`; `Scale_Gold` | `Item_Prog_Scale` | `Item_Scale_Silver` |
| `Progressive_Wallet` | `Wallet_Medium`; `Wallet_Large` | `Item_Prog_Wallet` | `Item_Wallet_Medium` |
| `Progressive_BombBag` | `BombBag_Small`; `BombBag_Medium`; `BombBag_Large` | `Item_Prog_BombBag` | `Item_BombBag_Small` |
| `Progressive_BulletBag` (Deku Seed Bag) | `BulletBag_Medium`; `BulletBag_Large` | `Item_Prog_BulletBag` | `Item_BulletBag_Medium` |
| `Progressive_Quiver` | `Quiver_Medium`; `Quiver_Large` | `Item_Prog_Quiver` | `Item_Quiver_Medium` |

Game facts behind this table:

- There is **no Tycoon's Wallet** in the remake (the dump has only `Item_Wallet_Small/_Medium/_Large`), and the
  Kokiri Wallet is owned from the start, so the wallet line is two tiers.
- A new save already has the base seed bag and quiver (`faststart.zig`, `base_bags_at_start`), so those lines start
  at the Medium tier.
- The Fairy Ocarina's stand-in borrows `Pouch_Ocarina_Fairy`'s model: the Ocarinas' `Item_` actors are the
  *equipment Link wears* and aren't drawn held up (see pitfalls).
- Stand-in names are kept short on purpose (≤ 25 characters, see pitfalls).

In Python this is just data:

```python
from dataclasses import dataclass

@dataclass(frozen=True)
class Tier:
    key: str          # "Longshot"
    pouch_actor: str  # what EventQueryIsExistInPouch asks for

@dataclass(frozen=True)
class Chain:
    key: str                  # "Progressive_Hookshot"
    display_name: str
    tiers: tuple[Tier, ...]   # lowest first
    ground_pickup_item: str   # "Item_Prog_Hookshot"
    ground_pickup_model: str  # "Item_Hookshot"

    def chest_fallback_tier(self) -> Tier:   # the tier below the top one
        return self.tiers[-2]

    def chest_needs_one_copy(self) -> bool:  # three-tier lines
        return len(self.tiers) >= 3
```

---

## 3. Logic: count copies

`src/logic/logic.zig`, `tiersOwned` and the per-line helpers (`hookshotTiers`, `strengthTiers`, ...):

```python
def tiers_owned(state, progressive_item, tiers):
    # copies of the progressive item, plus tiers owned as items of their own
    # (a line with nothing shuffled keeps its vanilla items, found in the game's order)
    return state.count(progressive_item) + sum(state.count(t) for t in tiers)

def hookshot(state):  return tiers_owned(state, "Progressive_Hookshot", ["Hookshot", "Longshot"]) >= 1
def longshot(state):  return tiers_owned(state, "Progressive_Hookshot", ["Hookshot", "Longshot"]) >= 2
```

Every rule that used to ask "has Longshot" asks "owns 2 tiers of the hookshot line". Six of the progressive keys
(Ocarina, Hookshot, Strength, Scale, Wallet, Bomb Bag) are in the logic's `Item` enum and count as progression. The
Deku Seed Bag and Quiver lines are not: the logic never needs them, so the fill places them as junk (they still go
only where a copy can branch: `restrictedJunkRank` places them before free junk).

---

## 4. The fill

All in `src/generator/fill.zig`.

### 4.1 Making lines progressive (`Plan.makeLinesProgressive`)

Runs at the end of `adjustPool`, after the pool is built from the shuffled locations' vanilla items.

```python
def make_lines_progressive(plan):
    for chain in CHAINS:
        if not any(is_tier_of(item, chain) for item in plan.pool):
            continue                       # nothing shuffled: the line keeps its vanilla items
        copy = chain.key
        plan.pool = [copy if is_tier_of(i, chain) else i for i in plan.pool]
        # unshuffled spots that hand out a tier become copies too ("forced"), if they can branch
        for loc, vanilla in plan.fixed.items():
            if vanilla is None or not is_tier_of(vanilla, chain):
                continue
            if not can_give_progressive(plan.settings, loc) or loc.kind == "shop":
                continue                   # can't branch, or an unshuffled shelf keeps its goods
            plan.fixed[loc] = copy
            plan.forced[loc] = copy        # patched like a placement
```

Why the unshuffled spots too: a vanilla Golden Scale at the fishing pond, caught before both shuffled copies are
found, would leave the line one tier short.

### 4.2 Where a copy may go (`canGiveProgressive`, `isGroundSpot`, `Plan.allowed`)

```python
def is_ground_spot(loc):
    return loc.kind in ("freestanding", "rupee", "heart_container", "gs")

def can_give_progressive(settings, loc):
    return (loc.kind in ("event", "shop") or is_ground_spot(loc)
            or chest_can_check_owned(loc, settings.chest_size_matches))

def chest_can_check_owned(loc, chest_size_matches):
    # small chests always; big ones only when Chest Size Matches Contents builds a checking big chest
    return loc.kind == "chest" and (loc.can_check_owned or (chest_size_matches and loc.chest_size == "big"))
```

Inside `Plan.allowed(i, item)`, for a progressive item:

- refused where `canGiveProgressive` is false;
- a three-tier line is refused in every chest when the logic is off (`logic_rules == "none"`): nothing could then
  guarantee the chest rule below;
- on a shop shelf it is always allowed (each shelf sells a stand-in of its own, so any number of copies can be on
  shelves); other items on shelves must be "sold once" (`Plan.soldOnce`).

`Location.can_check_owned` is set by the stage scan (`world.zig`): true only when **every** copy of the chest (child
and adult stage files) has a conditional version (`conditionalChestActor`).

### 4.3 Order and the three-tier chest rule

- `Filler.sortRank`: three-tier lines are placed first (most constrained), then other progression, then the rest.
- `Filler.keepChestsThatNeedOneCopy`: when a copy of a three-tier line is placed, candidate **chests** are kept only
  if the logic can't reach them without one copy of the line. The chest's one check ("own tier 2 -> tier 3, else tier
  2") is only right for a player who already owns tier 1.

```python
def keep_chests_that_need_one_copy(cands, assumed_state, item, chain):
    without = assumed_state.clone()
    without.counts[item] = 0
    for tier in chain.tiers:
        without.counts[tier.key] = 0
    kept = [i for i in cands if loc(i).kind != "chest" or not reachable(i, without)]
    if not kept:
        raise PlacementFailed(f"no location for {item}: its chests need one copy found first")
    return kept
```

- `Plan.mustBeFoundAsChild`: with the Door of Time closed, `Progressive_Ocarina` and `Progressive_BombBag` (and the
  plain tiers) must be somewhere child Link reaches by himself (`Filler.keepSpotsChildReaches`).
- `Plan.markSpotsBehindBombRocks`: the first Bomb Bag (`BombBag_Small` or **any** `Progressive_BombBag` copy, as
  whichever is found first is the first bag) never goes to a spot the logic can't reach with every item except the
  bomb bags and the Megaton Hammer. This is a base rule independent of the logic (a logic mistake once hid the only
  Bomb Bag under the Lost Woods scrub's rock).
- `Filler.restrictedJunkRank`: progressive items count as "restricted" junk-phase items, placed before free junk.

### 4.4 Item Restrictions and Starting Inventory

- `Plan.resolveItemRestrictions`: a restriction naming a line ("Progressive Bomb Bag") or any of its tiers ("Bomb
  Bag") keeps the line's item away too, so one rule works whatever is in the pool.
- `Plan.applyStartingInventory`: a starting tier of a line that is in the pool counts as one copy of the line for the
  logic, and one copy in the pool becomes a Blue Rupee.

### 4.5 Test placements

`Plan.takeExactTierForGroundOrFixedSpot` (test seeds only): a test plan can ask for an exact tier ("Ocarina of
Time") on the ground or in a chest that can't choose; one progressive copy leaves the pool and that tier is placed.
Normal seeds never put an exact tier of a shuffled line anywhere.

---

## 5. Patching, per location kind

`src/generator/patches.zig`, `writePatches` collects a stage edit per placement and an event edit per flow node, then
`patchActor` edits each stage actor.

### 5.1 Event hand-overs (`src/generator/progressive_flows.zig`)

Each hand-over node G (a character gift, minigame prize, scrub sale) becomes a chain of the game's own pouch query,
`PouchSystemActor.EventQueryIsExistInPouch {Actor=<pouch actor>, Num=1}` (case 0 = owned, case 1 = not owned; the
game's Bombchu Bowling flow uses it this way, dump `MiniGame_BombchuBowling` Event76), from the top tier down:

```
own tier 2?  -> G with tier 3
own tier 1?  -> G with tier 2
else         -> G with tier 1
```

Details that matter:

- The first query takes G's **index**, so everything that pointed at G now points at the checks. G moves to a new
  index with its original name (later patches find scrub sale lines by name); its copies are named
  `<G>_RandoProgressive<n>` and the checks `<G>_RandoOwns<n>`.
- A node that only *shows the item window* of an item handed over just before (`world.EventRef.shows_item_only`)
  asks for the highest tier owned instead: by then, that is the tier just given.
- A hand-over *call* (a sub-flow like `GetInEvent`, `GetPouchContent`) creates the named actor in Link's hands. For an
  Ocarina that must be its display actor (`PickupCloner.chestDisplayActor`), not `Item_Ocarina_*`
  (`patches.progressiveTierActors`; see pitfalls, issue #5).
- After adding sub-flow calls, every entry point must list the calls it reaches (`flows.listReachedCalls`); a missing
  one hung the game.

```python
def branch_hand_over(flow, node, chain, tier_actors):
    copies = [flow.copy_event(node, f"{node.name}_RandoProgressive{t+1}", item=tier_actors[t])
              for t in range(len(chain.tiers))]
    choice = copies[0]
    for t in range(1, len(chain.tiers)):          # bottom up, so the top check runs first
        choice = flow.add_switch(f"{node.name}_RandoOwns{t}",
                                 actor="PouchSystemActor", query="EventQueryIsExistInPouch",
                                 params={"Actor": chain.tiers[t-1].pouch_actor, "Num": 1},
                                 cases={0: copies[t], 1: choice})
    flow.put_at_index_of(node, choice)            # the first check takes G's place
```

### 5.2 Chests (`patchActor`, `.chest` branch)

Only `Obj_TBox_A_06` (and `_NoBake`) reads `Drop__CheckActor`: its AI asks the pouch for it and gives
`Drop__DropActor_Substitute` if owned, else `Drop__DropActor`. It uses the small chest's model. **Every other chest
ignores those fields** (test report PROGKOKIRI1: two Progressive Hookshots in Mido's plain chests gave two
Hookshots). So `world.conditionalChestActor` maps `Obj_TBox_A_01` -> `Obj_TBox_A_06` (and the `_NoBake` pair);
big and invisible chests have none.

The patch:

```python
fallback = chain.chest_fallback_tier()          # tier below the top one
top = chain.tiers[-1]
actor["Gyaml"] = checking_chest                 # Obj_TBox_A_06 / _NoBake, or the big "_Tier" chest
dyn["Drop__DropActor"] = chest_shown_actor(fallback.key)
dyn["Drop__CheckActor"] = fallback.pouch_actor
dyn["Drop__DropActor_Substitute"] = chest_shown_actor(top.key)
```

Two tiers: "own tier 1 -> tier 2, else tier 1", exact. Three tiers: "own tier 2 -> tier 3, else tier 2", which is why
the fill only uses chests that need one copy first (4.3).

With Chest Size Matches Contents a key item asks for a big chest. `PickupCloner.bigTierChest` builds
`Obj_TBox_A_02_Tier`: an ActorParam whose `$parent` is the big chest, with `Obj_TBox_A_06`'s AIInfo, ActorHolder,
Drop and Affiliation refs and files, and its AI copied with one body name changed (the small chest's touch sensor is
`GeneralSensor/Sensor`, the big chest's `GeneralSensor/EnemyCheck`). Its RSDB rows are the big chest's with at least
`Obj_TBox_A_06`'s memory. If it can't be built, the chest stays small.

`chestShownActorOf` gives the actor a chest holds for an item: an Ocarina's is a display actor built from its
`Pouch_` actor (with Shuffle Ocarinas), a song's a harp actor (Songs Anywhere).

### 5.3 Items on the ground and shop shelves (`src/generator/progressive_pickups.zig`)

This part is new in this project (not in OotrR or Clawshot).

**Why a pickup can't choose.** Collecting a pickup plays the resident flow `Event/EventFlow/Dm_SY_Get`, started by
game code; the pickup is the guest performer and `EventTriggerAddOwnToPouch` adds its own pouch item. Nothing in that
flow tells one pickup from another, and the pickup's pouch settings (`PouchContentParam`) have no event or
conditional field. Two tier copies stacked at one spot, shown by flags, would need two placements with one save key
(a pickup's "collected" state is saved under its placement hash), so that was rejected.

**What every item get does run** at its end: `ActionGuide:ActionGuide {ActorName}` (`Dm_SY_Get` calls it after
`Default_Get`, `Dm_SY_Get_WithoutPlayer` after its add). Every purchase runs `ActionGuide:ActionGuideForShop` (from
`DisplayShop`, after the purchase autosave). The key-ring code (`keyitems.zig`) already hooks the first one. So:

- **Ground:** each line with a copy on the ground gets one new key item, `Item_Prog_<line>`, shared by all its ground
  copies. Its world pickup is built like any other (section 5.4) and gets `PlayGetEventManyTimes = true` in its pouch
  settings so the second copy's item get plays too.
- **Shelves:** each shelf selling a copy gets its own item `Item_PS<n>_<line>` (n counts the seed's progressive
  shelves from 1, in location order). Why not the line's item: a bought shelf is hidden by its item's `IsGet` flag,
  so that flag must stay set and belong to that shelf alone. The hook marks it applied in a saved flag of its own,
  `RandoProgApplied.<item>`, instead of clearing `IsGet`.

Each stand-in is built by `PickupCloner.keyItem` (the Forest Medallion's pack, `Item_Medal_Forest`, with the first
tier's model and its own `ActorName`), gets a saved `IsGet.<item>` flag listed in the IsGet structure
(`gamedata.addSavedBool`, `addIsGetMember`), and four texts in `ActorMsg/PouchContent.msbt`: Name, Caption,
GetMessage, GetCaption ("It becomes the next one you don't have yet.").

**The hook**, put in front of both ActionGuide entries (each entry has its own copy, the shop one with event names
ending `_Shop`); one block per stand-in, chained:

```
IsGet.<item>?                                (GameDataActor.EventQueryIsGameDataBool, case 0 = true)
  no  -> next stand-in's check
  yes -> ground: set IsGet.<item> = false
         shelf:  RandoProgApplied.<item>? yes -> next check; no -> set it true
      -> own <item>? (pouch query) yes -> remove it (AddOrRemovePouchContent Num=-1)
      -> own tier n-1? -> give tier n ... else give tier 1      (top down, as in 5.1)
         give = PouchSystemActor.EventTriggerAddOrRemovePouchContent {Actor=<tier>, Num=1,
                                                                      IsSetMessageTargetActorName=true}
              -> GetPouchContent:DisplayGetByActorName {ActorName=<tier>}
              -> UISystemActor.EventEventFadeIn {IsWaitEnd=true, Length=1}
              -> (Ocarina) ActionGuide:OpenActionGuideSceenForOcarina
      -> next stand-in's check
... last -> the entry's original first event
```

The "give" is exactly the game's own silent Fairy Ocarina add (`Dm_Kokiri_0155`, Event68) plus the window chests
use. It is **not** a hand-over call, which would create the item in Link's hands (the issue #5 crash).

A Python-shaped sketch of building one block (mirrors `addCheck`):

```python
def add_check(flow, s, suffix, following):
    tiers = s.line.tiers
    gives = []
    for t, tier_actor in enumerate(s.tier_actors):
        after = following
        if s.line.key == "Progressive_Ocarina":
            after = flow.sub_flow(f"RandoProgTutorial_{stem}{t+1}{suffix}",
                                  "ActionGuide", "OpenActionGuideSceenForOcarina", next=after)
        after = flow.action(f"RandoProgFadeIn_{stem}{t+1}{suffix}", "UISystemActor", "EventEventFadeIn",
                            {"IsWaitEnd": True, "Length": 1}, next=after)
        window = flow.sub_flow(f"RandoProgWindow_{stem}{t+1}{suffix}", "GetPouchContent",
                               "DisplayGetByActorName", {"ActorName": tier_actor}, next=after)
        gives.append(flow.action(f"RandoProgGive_{stem}{t+1}{suffix}", "PouchSystemActor",
                                 "EventTriggerAddOrRemovePouchContent",
                                 {"Num": 1, "IsSetMessageTargetActorName": True, "Actor": tier_actor},
                                 next=window))
    choice = gives[0]
    for t in range(1, len(tiers)):
        choice = flow.pouch_switch(f"RandoProgOwns_{stem}{t}{suffix}", tiers[t-1].pouch_actor,
                                   owned=gives[t], not_owned=choice)
    remove = flow.action(f"RandoProgRemove_{stem}{suffix}", "PouchSystemActor",
                         "EventTriggerAddOrRemovePouchContent",
                         {"Num": -1, "IsSetMessageTargetActorName": True, "Actor": s.item}, next=choice)
    held = flow.pouch_switch(f"RandoProgHeld_{stem}{suffix}", s.item, owned=remove, not_owned=choice)
    got_flag = f"IsGet.{s.item}"
    mark_flag = f"RandoProgApplied.{s.item}" if s.once else got_flag
    mark = flow.action(f"RandoProgMark_{stem}{suffix}", "GameDataActor", "EventTriggerSetGameDataBool",
                       {"GameDataName": mark_flag, "Value": s.once, "Index": -1}, next=held)
    apply = flow.bool_switch(f"RandoProgApplied_{stem}{suffix}", mark_flag,
                             true=following, false=mark) if s.once else mark
    return flow.bool_switch(f"RandoProgGot_{stem}{suffix}", got_flag, true=apply, false=following)
```

`GameDataActor` and `PouchSystemActor` are already actors of the ActionGuide flow with their parameters; only the
missing actions and queries are added (`flows.requireQuery` / `requireAction`). Adding a named actor without its
parameters crashed the game (an OotrR finding).

The player sees "Progressive <line>" held up (or bought), then the window of the tier it became. An item got where no
item get runs is applied at the next one.

### 5.4 The pickup and shelf actors for stand-ins

- Ground spots (`patchActor`, `else` branch): `cloner.worldActor(line.ground_pickup_item, auto=True)` builds
  `Obj_Rando_Prog_<line>` and its walk-over copy `Obj_RandoAuto_Prog_<line>`; `restOnOriginalModelBottom` fixes the
  height. See the Freestanding Items guide for how world pickups are built.
- Gold Skulltula drops (`.gs` branch): the Skulltula's `Drop__DropActor` becomes `cloner.tokenActor(ground item)`, a
  pickup built on the Gold Skulltula Token (`Obj_RandoGS_Prog_<line>`).
- Shop shelves (`.shop` branch): `cloner.shopActor(Item_PS<n>_<line>, price)` builds `Shop_Rando_PS<n>_<line>`;
  the placement's Presence becomes "not `IsGet.Item_PS<n>_<line>`".
- `PickupCloner.restLike(stand_in, first_tier_item_actor)` makes every height, shelf-lift, shelf-scale and model-box
  correction keyed by the first tier's own item actor apply to the stand-in too (`modelActorOf` answers the tier's
  `Item_` actor, e.g. `Item_Ocarina_Fairy`, not the `Pouch_` actor lending the model). So a Progressive Strength on
  the ground rests and is culled exactly like a Goron Bracelet pickup did.

---

## 6. Pitfalls learned the hard way

All of these are recorded in code comments with the test report that found them.

1. **Only `Obj_TBox_A_06` checks.** Plain and big chests ignore `Drop__CheckActor` (PROGKOKIRI1). Don't put a copy in a
   chest unless you swap in the checking chest.
2. **Three-tier lines in a one-check chest** skip tier 1 for a player with nothing. Enforce "needs one copy first" in
   the fill, and refuse such chests when the logic is off.
3. **Gauntlets live in the pouch as `Armor_*`.** Asking for `Item_Gauntlet_Silver` never matches.
4. **Don't hand an Ocarina over with a hand-over call.** Its `Item_` actor is worn equipment; creating it in Link's
   hands crashed the game (issue #5, a Business Scrub selling the Ocarina of Time, seed LZ9S6JU9BS). Use a display
   actor for held-up hand-overs, and a silent add elsewhere.
5. **Generated item names over 25 characters crash their item get** (null read, Link holding nothing; OotrR saw 30
   and 33 crash, 25 work). Hence `Item_Prog_*` and `Item_PS<n>_*` (`pickups.max_key_item_name`, checked by a test).
6. **A new item needs its own `ActorName`**: with the template's, every new item counted as the Forest Medallion and
   its `IsGet` flag was never set (OotrR).
7. **A new item must be in the IsGet structure** (`addIsGetMember`), or the game silently never records `IsGet.<item>`.
8. **Every new saved flag grows the save file** by an eight-byte record; the save's size and later offsets must grow
   too (`addSavedBool`, after OotrR), or saves are read wrong.
9. **Never leave a caption empty.** The get window shows the item's caption as a second box; an empty `GetCaption`
   softlocked the game (PROGFINAL1).
10. **Fade back in after the window.** Some items' windows fade the screen out (`GetPouchContent:OpenGetWindow_EarlyFadeOut`,
    e.g. the Golden Gauntlets); bought in the Bazaar, the screen stayed black until the shop menu closed (PROGFINAL1).
11. **List reached sub-flow calls** in each entry point after editing a flow, or the game hangs (Clawshot round 13).
12. **Shelves need one stand-in each**, since the shelf hides itself by its item's `IsGet` flag.

---

## 7. Credits

- The progressive mechanics (event branching, chest use, ground and shelf stand-ins, the ActionGuide hook for tiers)
  are this project's own.
- Built on parts adapted from OotrR (https://github.com/Mozencaz/OotrR, MIT): the new key item recipe (Forest
  Medallion template, own ActorName, RSDB rows, the 25-character limit; `PickupCloner.keyItem`), the ActionGuide hook
  pattern and saved flags of the key rings (`keyitems.zig`), growing the save for new flags and the IsGet structure
  entry (`gamedata.addSavedBool`, `addIsGetMember`), the token-based Gold Skulltula drops and the shop shelf clones.
  The event flow reader/writer is ported from Clawshot (https://github.com/hiKareeem/Clawshot, MIT). See
  `THIRD_PARTY.md`.

---

## 8. Files and functions

| File | What to read |
| --- | --- |
| `src/logic/progressive.zig` | `Tier`, `Chain` (`chestFallbackTier`, `chestNeedsOneCopy`), `chains`, `chainOfProgressiveItem`, `chainOfTierItem`, `chainOfGroundPickupItem` |
| `src/logic/logic.zig` | `tiersOwned` and `hookshotTiers`, `strengthTiers`, `scaleTiers`, `walletTiers`, `bombBagTiers`, `ocarinaTiers` |
| `src/generator/fill.zig` | `canGiveProgressive`, `isGroundSpot`, `progressiveChainOf`, `Plan.makeLinesProgressive`, `Plan.allowed`, `Plan.markSpotsBehindBombRocks`, `Plan.isFirstBombBag`, `Plan.mustBeFoundAsChild`, `Plan.resolveItemRestrictions`, `Plan.applyStartingInventory`, `Plan.takeExactTierForGroundOrFixedSpot`, `Filler.sortRank`, `Filler.keepChestsThatNeedOneCopy` |
| `src/game/world.zig` | `conditionalChestActor`, `chestCanCheckOwned`, `Location.can_check_owned`, `EventRef.held_up` / `shows_item_only`, `ItemTable.actorFor` (a progressive key answers its first tier's actor), `wornEquipmentBase` |
| `src/generator/patches.zig` | `writePatches` (event edits `.progressive`), `patchActor` (chest, shop, gs and ground branches), `checkingChestOf`, `chestShownActorOf`, `progressiveTierActors` |
| `src/generator/progressive_flows.zig` | `branchHandOvers`, `branchOne`, `isOwnsCheck`, `isCopyOf` |
| `src/generator/progressive_pickups.zig` | `needsOf`, `build`, `addFlags`, `addTexts`, `addHook`, `addCheck`, `pouchSwitch`, `boolSwitch` |
| `src/generator/pickups.zig` | `PickupCloner.keyItem`, `restLike`, `modelActorOf`, `bigTierChest`, `chestDisplayActor`, `worldActor`, `tokenActor`, `shopActor` |
| `src/generator/keyitems.zig` | `action_guide_flow` and the key ring hook the progressive hook sits next to |
| `src/generator/gamedata.zig` | `GameDataPatcher.addSavedBool`, `addIsGetMember` |
