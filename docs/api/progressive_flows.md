# goggles::generator::progressive_flows (row 75, src/generator/progressive_flows.zig): notes for patches, npcrewards, qol, textpatches, ocarina_handover

`import goggles::generator::progressive_flows;` Branches a progressive item's hand-over in an event flow: the node
hands out the next tier the player doesn't own yet, through the game's own pouch query
(PouchSystemActor.EventQueryIsExistInPouch {Actor, Num=1}, case 0 owned, case 1 not owned), asked from the highest
tier down. Tests: `test/generator/progressive_flows_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `HandOver{ item_offset: usize, chain: *const Chain, tier_actors: []const []const u8, shows_item_only }` | `HandOver{ usz item_offset; progressive::Chain* chain; String[] tier_actors; bool shows_item_only; }` |
| `copy_suffix` | `progressive_flows::COPY_SUFFIX` (`"_RandoProgressive"`) |
| `isOwnsCheck(name)` | `is_owns_check(String) -> bool` |
| `isCopyOf(name, original)` | `is_copy_of(String event_name, String original) -> bool` |
| `branchHandOvers(a, data, &view, hand_overs, rel, progress) PatchError![]u8` | `branch_hand_overs(Allocator, char[] data, evfl_view::View*, HandOver[], String rel, Progress*) -> char[]?` |
| `branchEvent(a, fc, event_index, parameter, hand_over, rel, progress) PatchError!void` | `branch_event(Allocator, evfl::Flowchart*, ushort event_index, String parameter, HandOver, String rel, Progress*) -> void?` |

Argument order is Zig's. Every fault is `patchset::NOT_AS_EXPECTED`.

## What a branch looks like

For hand-over event G with tiers 1..n (here n = 3), the events become:

- G's slot: `<G>_RandoOwns<n-1>` (switch on tier n-1 owned: case 0 -> tier n copy, case 1 -> the next check down);
- G moved to the end with its own name, handing out tier 1;
- copies `<G>_RandoProgressive2` .. `<G>_RandoProgressive<n>`;
- the lower checks `<G>_RandoOwns1` .. `<G>_RandoOwns<n-2>`, each added after the copies.

With `shows_item_only` (an item window after a hand-over) each check asks for the tier it shows instead of the one
below it. A sub flow call's entry point lists are fixed: the old slot's listing moves to the moved G, and every
entry point that reaches a copy lists it (`flows::list_reached_calls`).

## Failure messages (identical to Zig's)

| when | message |
| :-- | :-- |
| the flow doesn't read | `<rel> is not a readable event flow` |
| a timeline | `<rel> has no flowchart` |
| no system actor to model PouchSystemActor on | `<rel> has no system actor to model PouchSystemActor on` |
| no string parameter at `item_offset` | `<rel>: no hand-over at offset <n>` |
| `tier_actors.len != chain.tiers.len`, or the node has no parameters | none: NOT_AS_EXPECTED leaves the previous message (Zig does the same) |
| the written flow doesn't read back | `<rel>: the written flow does not read back as the changed flow` |

## Differences from Zig

- **None in the bytes.** A throwaway Zig program built from the frozen progressive_flows.zig (with flows, evfl,
  evfl_view, progressive, Progress and a stub patchset) ran one scenario on each of the 914 game flows: a hand-over
  listed twice, every event's first `Item_` string parameter as a hand-over (chains in turn, every third an item
  window), a missing offset, a short tier list, and `branch_event` as an item window on the first string parameter
  followed by `write_back`. Its output (failure messages and FNV-1a fingerprints of every written flow) is pinned in
  `same_results_as_zig_on_every_game_flow` (914 lines, first line, fingerprint 0xd89425a55075b1ff); the C3 dump was
  byte-identical. The test reads the extracted romfs and skips when it is missing; set
  `GOGGLES_PROGRESSIVE_FLOWS_DUMP=<file>` to dump its lines.
- Zig's `pouchQuery` wrote out the same template search as `flows.ensureSystemActor` (same order, same message);
  C3 calls `flows::ensure_system_actor`.
- Temporary lists (`branched`, `added_calls`, `copies`) are freed at once; the flow's own changes stay in the
  allocator given, as in Zig. Pass the step's scratch allocator or a file arena: the tier actors and the parameter
  name are stored in the flow as given and must outlive it.

## Gotcha (Zig behavior, kept)

- "Two edits of one node branch it once" never happens: after the first branch, G's slot holds the check (another
  name), so looking up the same offset again fails with `no hand-over at offset <n>`. Likewise a second item
  parameter of an already branched event. The harness pins this (its `d:` field fails on every flow). If two
  location edits ever share a node, the seed fails here, in Zig too.
