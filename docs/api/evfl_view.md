# goggles::formats::evfl_view (row 34): notes for world / patches / qol / progressive_flows threads

`import goggles::formats::evfl_view;` (`src/formats/evfl_view.c3`, from Zig `src/formats/evfl_view.zig`).

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `View.init(allocator, src) ViewError!View` | `View view; view.init(allocator, src)!;` then `defer view.free();` |
| (arena owned by the caller) | the view owns an arena; `view.free()` releases everything |
| `view.flowcharts` | `view.flowcharts` (`Flowchart[]`) |
| `bytesView()` | `bytes_view()` (`char[]`) |
| `setIntParam(off, v)` | `set_int_param(off, v)` |
| `setCaseTargets(&event, values, targets)` | `set_case_targets(&event, values, targets)!` (`uint[]`s) |
| `setStringParam(off, s)` (`ViewError!void`) | `set_string_param(off, s)` (no fault: Zig's only error was OutOfMemory) |
| `check(allocator)` | `check(allocator)!` |
| `ViewError.InvalidData` | `bytes::INVALID_DATA` (reused from core/bytes) |
| `ViewError.OutOfMemory` | none (C3 allocators stop the program) |
| `Value` (tagged union) | `struct Value { ValueKind kind; union { String text; int int_value; bool bool_value; float float_value; Params* dict; } }` |
| `.string` / `.argument` payload | `kind == STRING` / `ARGUMENT`, read `.text` |
| `.other` | `kind == OTHER` |
| `Params.get / getString / getInt` (return `?T`) | `get / get_string / get_int` return `Value? / String? / long?`; absent -> `evfl_view::NO_SUCH_PARAMETER` |
| `Params.isString(name, expected)` | `is_string(name, expected)` |
| `Params.stringOffset / intOffset` (`?usize`) | `string_offset / int_offset` (`sz?`, absent -> `NO_SUCH_PARAMETER`) |
| `Params.offsets: []?usize` | `sz[] offsets`, null -> `evfl_view::NO_OFFSET` (-1) |
| `EventType.action/switch_/fork/join/sub_flow/other` | `ACTION/SWITCH/FORK/JOIN/SUB_FLOW/OTHER` (plain enum; Zig's numeric values aren't used anywhere) |
| `Event.actor/action/query/flowchart/entry: ?[]const u8` | `String`; absent = null slice: test with `evfl_view::is_present(e.actor)` |
| `Event.next/join: ?u16` | `ushort next; bool has_next;` / `ushort join; bool has_join;` |
| `Event.params: ?*Params` | `Params*` (null when absent) |
| `Event.entry_points: ArrayList([]const u8)` | `EntryPointList` (`List{String}`): `e.entry_points.len()`, `e.entry_points[i]`, `foreach` |
| `reachedFrom(prefix) / reachedFromExactly(name)` | `reached_from / reached_from_exactly` |

Zig `p.getString(k) orelse continue` becomes `String? s = p.get_string(k); if (catch s) continue;` (or `if (try s = ...)`).
Zig `e.action orelse ""` becomes `is_present(e.action) ? e.action : ""`. Note a null `String` already compares equal
to `""` with `==` (length 0), so `e.action == "X"` needs no presence check.

## Differences from Zig

- Ownership: Zig wanted an arena from the caller. The C3 view creates its own `DynamicArenaAllocator` (backed by the
  caller's allocator) for parsed tables and keeps the file bytes in a `List{char}` of the caller's allocator. A failed
  `init` frees everything; a successful one needs `free()`. All names/strings point into the arena or into the bytes,
  so they live until `free()`. Strings that point into the bytes (all of them read from the file) can move when
  `set_string_param` grows the file: re-read the view (or `bytes_view()`) after patching if you need them. Zig had the
  same hazard (`data` is an ArrayList that reallocates).
- `dictionary_names` (Zig `dic`) checks that every dictionary entry lies inside the file before allocating the names.
  Same InvalidData result as Zig on any such file, except that Zig, for an absurd count (e.g. 0xFFFFFFFF), could fail
  with OutOfMemory first, and C3 would have stopped the program on that allocation instead.
- `set_string_param` requires `value.len <= 0xFFFF` (contract; Zig's `@intCast` traps there in safe builds).
  `set_case_targets` requires `values.len == targets.len` (Zig's multi-object `for` asserts the same).

## Parity checks done

All 914 `.bfevfl` of the romfs (`Event/EventFlow`, decompressed outside the repo with Python zstandard and the
ZsDic.pack dictionaries) and 1500 randomly damaged copies were dumped by a throwaway Zig program built from the frozen
evfl_view.zig and by the same dump in C3 (every field, parameter value with float bits, offset, lookup result,
reachability, a patch sequence + `check()` + FNV-1a of the bytes, four truncations). Outputs were byte-identical
(Debug/safe and O3 C3 builds). The repo tests (`test/formats/evfl_view_test.c3`) use a synthetic flow with expected
values from that Zig program; a test on real romfs files waits for formats/zstd (the files are all compressed).

## Gotchas for later threads

- Methods can't be `@private` in C3 0.8.6 (the attribute is ignored with a warning), so the reading helpers
  (`pointer_at`, `read_container`, `read_flowchart`, ...) are callable; treat them as internal.
- A zero-initialized `String` local is the way to make a null slice (`(String)null` doesn't compile).
- The view's `Event*` / `Params*` pointers stay valid across `set_*` calls (they live in the arena, not in the bytes).
