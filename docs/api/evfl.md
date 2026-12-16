# goggles::formats::evfl (row 44): notes for evfl users (generator/flows, npcrewards, hints, storyskip, ...)

`import goggles::formats::evfl;` translates `src/formats/evfl.zig` (event-flow reader/writer). The written bytes go
into the seed's romfs, and match Zig's byte for byte (see Parity).

## Zig -> C3 names

| Zig | C3 |
| --- | --- |
| `error.InvalidData` / `EvflError` | `bytes::INVALID_DATA` (reused from core/bytes). No OutOfMemory: C3 allocators panic. |
| a `null` result (`?T`) | `T?` with `evfl::NOT_FOUND`, except pointers to optional parts (`?*Container`, `nextPtr`): plain pointers, `null` = none |
| `NONE` | `evfl::NONE` (`ushort` 0xFFFF) |
| `read(alloc, data)` | `read(Allocator, char[]) -> Document?` |
| `write(alloc, &doc)` / `writeChecked` | `write(Allocator, Document*) -> char[]?` / `write_checked(...)`; free with `alloc::free(allocator, file)` |
| `dictionaryEntries` | `dictionary_entries(Allocator, String[]) -> DictionaryEntry[]?` (caller frees) |
| `Param` (tagged union) | `struct Param { ParamKind kind; union { argument; container; integer; boolean; decimal; string; float_array; actor_identifier } }` |
| `.{ .int = 3 }`, `.{ .string = "x" }`, ... | `evfl::int_param(3)`, `string_param`, `argument_param`, `bool_param`, `float_param`, `float_array_param`, `container_param`, `actor_identifier_param(name, secondary = "")` |
| `p.asString()` / `asInt()` / `looseEql(a, b)` / `clone` | `p.as_string()` (`String?`), `as_int()` (`long?`), `a.loose_equals(b)`, `p.clone(allocator)` |
| `Container.create(a)` / `Container.from(a, pairs)` | `new_container(a)` / `container_from(a, { { "Name", evfl::int_param(1) }, ... })` |
| `c.get` / `getString` / `has` / `is` / `isString` / `put(a, ..)` / `clone` / `looseEql` | `get` (`Param?`), `get_string` (`String?`), `has`, `is`, `is_string`, `put(allocator, name, value)`, `clone`, `loose_equals` |
| `c.items.items` | `c.items` (a `List{Item}`; `foreach`, `.array_view()`) |
| `cloneParams(a, p)` | `clone_params(a, p)` (null stays null) |
| `EventKind` union, `.switch_` / `.return_` | `Event { String name; EventKind kind; union { action; switch_event; fork; join; sub_flow; sub_flow_switch; return_event } }`; kinds `ACTION SWITCH FORK JOIN SUB_FLOW SUB_FLOW_SWITCH RETURN` |
| `e.nextPtr()` / `e.next()` / `e.params()` / `targets` / `leadsTo` / `clone` | `next_ref()` (`ushort*`, null), `next()` (`ushort?`), `params()` (`Container*`), `targets(&list, allocator)`, `leads_to`, `clone(allocator)` |
| `Trigger.type` | `Trigger.trigger_type` |
| `VariableValue` union `.int/.bool/.float` | `VariableValue { VariableKind kind; union { long integer; bool boolean; float decimal } }` |
| `Flowchart.entryPoint` / `event` / `eventByName` / `addEvent` / `findActor` | `entry_point` (`EntryPoint*?`), `event` (`Event*?`), `event_by_name` (`ushort?`), `add_event(a, e)` (`ushort`), `find_actor` (`ushort?`) |
| `actionName` / `queryName` / `actorName` / `isAction` / `isQuery` | `action_name` / `query_name` / `actor_name` (`String?`), `is_action`, `is_query` |
| `actionIndex` / `queryIndex` (`?[2]u16`) | `action_index` / `query_index` (`ushort[2]?`, NOT_FOUND when no such actor) |
| `reach` / `predecessors` | `reach(a, start) -> bool[]`, `predecessors(a, index) -> ushort[]` (allocated with `a`) |
| `EntryPoint.hasSubFlowEvent` | `has_sub_flow_event` |
| `makeAction` / `makeSubFlow` | `make_action(name, {actor, action}, next, params)` / `make_sub_flow(...)` |
| struct defaults (`Actor`, `EntryPoint`) | C3 has none: `new_actor(name)` (entry_point NONE, cut_number 1), `new_entry_point(name)` (main_event NONE); plain literals elsewhere (`ActionEvent.next` must be set: use `make_action` or write `.next = evfl::NONE`) |
| `std.ArrayList(T)` fields | `List{T}` aliases: `NameList`, `ItemList`, `CaseList`, `EventIndexList`, `ActorList`, `EventList`, `EntryPointList`, `VariableList`, `ClipList`, `TriggerList`, `CutList` |

## Memory

Like Zig: a read document is never freed piece by piece; pass an arena or `tmem` (inside your `@pool()`). Strings point
into the file's bytes, which must outlive the document. `write` builds its scratch data in a `DynamicArenaAllocator`
over the caller's allocator (Zig: ArenaAllocator) and returns only the file.

Lists in the document keep their allocator. A list that was never initialized (a zero `List`) is initialized by
`Container.put`, `Flowchart.add_event`, `action_index`/`query_index` and `Event.targets` with the allocator you pass
them; but a plain `list.push(...)` on an uninitialized List makes C3 pick `tmem` on its own. So `init` lists you fill
yourself (e.g. `entry.variables.init(a)`) when the document must outlive the current `@pool`.

## Differences from Zig

- `read` compares `flowchart count + timeline count != 1` without wrapping: Zig's u16 sum traps in Debug (0xFFFF + 2)
  and wraps in ReleaseFast. Both reject the file in practice; here it is always INVALID_DATA.
- A dictionary's u32 name count is checked against the file size before the name list is allocated. Zig allocates
  first and then fails on the first entry past the end (same INVALID_DATA, or OutOfMemory for a huge count).
- Count fields Zig writes with `@intCast` (more than 0xFFFF actors/events/items, which trap in Zig Debug) are
  truncated, as Zig's ReleaseFast does.
- Lookups return `NOT_FOUND` faults instead of null (`if (try i = fc.event_by_name("X"))`, `?? default`).

## Parity

- The Zig module's single test is ported; the other 11 tests pin Zig's output: synthetic flowchart (SHA-256) and
  timeline (whole file) using every event and item type, 5 dictionaries, header/writer error cases, the helpers.
- With `GOGGLES_EVFL_DIR` set to a folder of decompressed flows, every flow must write back byte-identical (Zig CLI
  `selftest`), and 3 game flows (2 flowcharts, 1 timeline) must give Zig's bytes after a set of edits.
- During translation, a throwaway Zig program built from the frozen evfl.zig and its C3 twin ran over all 914 game
  flows (`Event/EventFlow/*.bfevfl.zs`, decompressed with Python zstandard and the ZsDic dictionaries): plain round
  trips, the edits, write_checked, and 8 one-byte-corrupted copies per flow (7312, of which 2686 fail to read and 20
  fail to write). Every line of output was identical.

## Gotchas found

- `==` on `char[]` compares pointers; the module compares bytes through `(String)` casts.
- C3 0.8.6: `@private` on a method is ignored with a warning (make the struct `@private`); an `if` with an `else`
  needs braces; a macro parameter that must be modified in place has to be a `#expr` parameter.
- `c3c test` links `build/debug/testrun.exe`; while another session's run holds it, linking fails with
  "permission denied". Wait for that run to finish and try again.
