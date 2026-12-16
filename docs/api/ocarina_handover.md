# goggles::generator::ocarina_handover (row 84, src/generator/ocarina_handover.zig): notes for patches and progressive_pickups

`import goggles::generator::ocarina_handover;` An Ocarina handed over held up (its display actor
`Item_Rando_Ocarina_<x>`) is swapped for the real Ocarina right after, with the item guide and the Ocarina tutorial;
the same check goes after the chest scenes' item guide calls. Tests: `test/generator/ocarina_handover_test.c3` (the
Zig tests and refusals) and `test/generator/flow_rewards_parity_test.c3` (game flows).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `Ocarina{display_actor, real_actor}` | same |
| `std.ArrayList(Ocarina)` | `ocarina_handover::OcarinaList` (`List{Ocarina}`) |
| `appendOnce(a, *list, ocarina) PatchError!void` | `append_once(Allocator, OcarinaList*, Ocarina)` (no fault: C3 allocators panic; a list never initialized is initialized with the allocator) |
| `finishHandOvers(a, data, ocarinas, rel, progress) PatchError![]u8` | `finish_hand_overs(Allocator, char[] data, Ocarina[], String rel, Progress*) -> char[]?` |
| `finishChestOpenings(a, data, ocarinas, rel, progress)` | `finish_chest_openings(Allocator, char[] data, Ocarina[], String rel, Progress*) -> char[]?` |
| `chest_flows` | `CHEST_FLOWS` (`String[2]`: big chests, small chests) |
| `ocarina_tutorial_entry` (private) | `OCARINA_TUTORIAL_ENTRY` (public, for the tests) |
| `namesActor`, `ensurePouchActor`, `pouchChange`, `addedName`, `finishOne`, `addSwap` | `@local` twins (`names_actor`, ...) |

Refusals are `patchset::NOT_AS_EXPECTED` with Zig's message on the `Progress`: `<rel> is not a readable event flow`,
`<rel> has no flowchart`, `<rel> has no system actor to model PouchSystemActor on`, `actor PouchSystemActor not in
<flowchart>`, `<rel>: no hand-over of an Ocarina's display actor`, `<rel>: no item guide call for the chest's item`.

Behavior worth knowing:

- A hand-over is any sub flow call (not one this module added, whose name holds `_RandoOcarina`) with a **string**
  parameter equal to a display actor (an argument of the same text doesn't count). Each call is matched to the first
  Ocarina it names. Running the patch again on its output adds a second swap after the same calls (the added events
  are skipped, the original calls are not), as in Zig.
- The added events are named `<call>_RandoOcarina{Tutorial,Guide,Add,Swap,Check}`; in the chest scenes
  `<guide call>_<real actor>_RandoOcarina...`, one set per Ocarina, the first Ocarina's check first.
- The two new ActionGuide calls of each swap are added to every entry point that now reaches them
  (`flows::list_reached_calls`).
- The `Ocarina` names are stored in the flow as given: they must outlive the document.

## Differences from Zig

- **None in the bytes.** The parity harness (see docs/api/great_fairy_rewards.md) ran `finish_hand_overs` on all 914
  game flows with three Ocarinas (one naming the flow's first string parameter of a sub flow call: 290 flows
  changed), again on each output, `finish_chest_openings` on every flow, and the two chest scenes with 0, 1 and 3
  Ocarinas; every fingerprint and message matches.
- `finishOne` / the chest loop return a bare `NotAsExpected` (no message) when a call has no next link; that can't
  happen for a sub flow call. Kept the same (no message).
