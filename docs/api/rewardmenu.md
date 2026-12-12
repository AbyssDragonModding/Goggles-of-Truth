# goggles::generator::rewardmenu (row 88, src/generator/rewardmenu.zig): notes for patches

`import goggles::generator::rewardmenu;` The medallions menu (UISystemActor.EventOpenPerformanceImportantMenu) opens
right after each event check's hand-over of a Spiritual Stone or a medallion. Tests:
`test/generator/rewardmenu_test.c3` and `test/generator/flow_rewards_parity_test.c3` (game flows).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `RewardHandOver{location, rels: []const []const u8, actor}` | `RewardHandOver{String location; String[] rels; String actor}` |
| `addMenuAfterRewardHandOvers(patches, hand_overs, progress) PatchError!usize` | `add_menu_after_reward_hand_overs(PatchSet*, RewardHandOver[], Progress*) -> usz?` |
| `flowNameOf(rel)` (private) | `flow_name_of(String rel) -> String` (public, for the tests; a view into `rel`) |
| `addMenuAfterCallsNaming` | `@local` twin |
| `menu_event_prefix` | `MENU_EVENT_PREFIX` ("Rando_RewardMenu") |

What it does, as in Zig:

- For each hand-over and each of its `rels`: `Dm_Kokiri_0130` with `Item_Stone_Forest` counts as done (the game's own
  menu) without reading the flow. Otherwise the flow is read from the patch set (`patches.read`: the latest version,
  so two checks in one flow both get theirs), and a menu action goes after each sub flow call to GetPouchContent,
  Dm_SY_GetInEvent or Dm_SY_Get whose `ActorName` (string or argument) is the actor; when some of those calls have an
  entry point starting with "Display", only those. The menus are named `Rando_RewardMenu<k>` (k counts per flow and
  hand-over, so two hand-overs in one flow both use `Rando_RewardMenu0`), with `IsWaitEnd = true`. A changed flow
  is emitted with `patches.emit_zs`.
- A hand-over with no such call in any of its flows logs
  `note: <location> hands over <actor> without an item window; no medallions menu after it`.
- Returns the number of menus added. Faults: `patches.read`'s (`world::GAME_FILES` for a missing flow,
  `bytes::INVALID_DATA`), and `patchset::NOT_AS_EXPECTED` with Zig's messages (`<flow> is not a readable event
  flow`, `<flow> has no flowchart`, `<rel> has no system actor to model UISystemActor on`, `actor UISystemActor not
  in <flowchart>`, `<flow>: the written flow does not read back as the changed flow`), `<flow>` being the file name
  up to its first dot. A fault stops the whole call (flows already emitted stay emitted), as in Zig.
- Everything is allocated with `patches.allocator` (the step's scratch arena).

## Differences from Zig

- **None in the bytes or the log.** The parity harness (see docs/api/great_fairy_rewards.md) ran it once per actor
  named by a hand-over call anywhere in the game's flows (73 actors, one shared patch set holding every flow), plus a
  silent hand-over and the Deku Tree's menu: every count, log line and changed file (FNV-1a) matches.
- `flow_name_of` uses `fs::basename` (Zig `std.fs.path.basename`, native separators).
