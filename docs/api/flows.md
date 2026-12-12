# goggles::generator::flows (row 47, src/generator/flows.zig): notes for faststart, qol, storyskip, hints, npcrewards and every event-flow patch

`import goggles::generator::flows;` Helpers shared by the patch steps that change event flows (`.bfevfl`). Tests:
`test/generator/flows_test.c3`.

A patch step usually goes: `patches.read(rel)` -> `flows::read_flow` -> `flows::expect_flowchart` -> find events with
`find_one_action`, add actions with `require_action` / `require_query`, add system actors with
`ensure_system_actor` -> after adding sub flow calls, `list_reached_calls` -> `flows::write_back` -> `patches.emit_zs`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `PatchError!T` | `T?`; every refusal is `patchset::NOT_AS_EXPECTED` with the message on the `Progress` (Zig's texts) |
| `contains(list, s)` | `contains(String[] names, String name) -> bool` |
| `indexOf(list, s)` (`?usize`) | `index_of(names, name) -> usz?` (`evfl::NOT_FOUND` when missing) |
| `ensureSystemActor(fc, a, name, rel, progress)` | `ensure_system_actor(Flowchart*, Allocator, String name, String rel, Progress*) -> void?` |
| `expectFlowchart(doc, name, progress)` | `expect_flowchart(Document*, String name, Progress*) -> Flowchart*?` |
| `paramsMatch(?*Container, []const Item)` | `params_match(Container* params, Item[] wanted) -> bool` (`params` null = none) |
| `findOneAction(fc, actor, action, wanted, progress)` | `find_one_action(Flowchart*, actor, action, Item[] wanted, Progress*) -> ushort?` |
| `requireAction` / `requireQuery` (`[2]u16`) | `require_action` / `require_query(Flowchart*, Allocator, actor, name, Progress*) -> ushort[2]?` |
| `listReachedCalls(a, fc, added)` | `list_reached_calls(Allocator, Flowchart*, ushort[] added)` (no fault: C3 allocators panic) |
| `listAllReachedCalls(a, fc)` | `list_all_reached_calls(Allocator, Flowchart*)` |
| `writeBack(a, doc, what, progress)` | `write_back(Allocator, Document*, String what, Progress*) -> char[]?` |
| `readFlow(a, data, what, progress)` | `read_flow(Allocator, char[] data, String what, Progress*) -> Document?` |

Argument order is Zig's in every helper (note `list_reached_calls` takes the allocator first, the others after the
flowchart), so call sites translate one to one. Wanted parameters are written as C3 literals:
`flows::find_one_action(fc, "EventSystemActor", "Demo_Message", { { "MessageId", evfl::string_param("X") } }, progress)!`.

Failure messages (identical to Zig's):

| helper | message |
| :-- | :-- |
| `expect_flowchart` | `<name> flowchart not found` (a timeline, or a flowchart of another name) |
| `ensure_system_actor` | `<rel> has no system actor to model <name> on` |
| `find_one_action` | `expected one <actor>.<action>, found <n>` |
| `require_action` / `require_query` | `actor <actor> not in <flowchart name>` |
| `read_flow` | `<what> is not a readable event flow` |
| `write_back` | `<what>: the written flow does not read back as the changed flow` |

## Behavior worth knowing

- `ensure_system_actor` does nothing when an actor `name` (without a secondary name) is there. Otherwise its template is
  GameSystemActor, else EventSystemActor, else GameDataActor, else the first actor whose name ends in "SystemActor"
  and has no secondary name; the new actor gets a deep copy of the template's parameters (an empty container when the
  template has none), and Zig's actor defaults (no entry point, cut 1). It goes at the end of the actor list.
- `params_match` compares with `Param.loose_equals` (an int 2 matches a float 2.0, a string matches an argument of the
  same text). An empty `wanted` matches everything, even an event without parameters.
- `find_one_action` only looks at action events whose actor (no secondary name) and action names match.
- `list_reached_calls` / `list_all_reached_calls` walk each entry point with `Flowchart.reach` (sub flow calls are not
  followed into other flows) and append to the entry point's `sub_flow_events` only what is not listed yet; an entry
  point with no main event (`evfl::NONE`) reaches nothing. The game hangs when an entry point reaches a call it doesn't
  list, so call one of them after adding or re-linking sub flow calls.
- `write_back` uses `evfl::write_checked`: the bytes are allocated with the allocator given (free with
  `alloc::free(allocator, bytes)` if it isn't an arena).

## Memory

Nothing is freed piece by piece (as in Zig): pass the step's scratch allocator (`patches.allocator`) or a
`patches.file_arena()`. Names passed in (actors, actions, queries, `name` of `ensure_system_actor`) are stored in the
flow as given, not copied, so they must outlive the document: string literals do. Lists the helpers grow
(`Flowchart.actors`, `EntryPoint.sub_flow_events`) are initialized with the allocator given when they never were, so a
list never falls back to `tmem` on its own. The reach sets `list_*_reached_calls` make are freed right away (Zig left
them in its arena).

## Differences from Zig

- **None in the bytes.** A throwaway Zig program built from the frozen flows.zig, evfl.zig and Progress.zig (with a
  stub `PatchError` for patchset.zig) ran one scenario on each of the 914 game flows: reading a damaged copy, reading,
  `expect_flowchart` with the right and a wrong name, two `ensure_system_actor` calls, `find_one_action` with and without
  wanted parameters, `require_action` / `require_query` on the first actor and on a missing one, a new sub flow call in
  front of the first entry point with `list_reached_calls`, then `list_all_reached_calls`, and `write_back` (FNV-1a of
  the bytes). Its 914 lines are pinned in `same_results_as_zig_on_every_game_flow` (line count, first line,
  fingerprint of all lines), which reads the extracted romfs directly and skips when it is missing.
- `index_of` returns `evfl::NOT_FOUND` instead of null.
- `read_flow` / `write_back` turn every fault of `evfl::read` / `write_checked` into NOT_AS_EXPECTED; those only fail
  with INVALID_DATA (Zig's OutOfMemory is a panic in C3), so this is Zig's mapping.
