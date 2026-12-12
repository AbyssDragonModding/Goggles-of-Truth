# goggles::generator::door (row 68, src/generator/door.zig): notes for the patches / generator threads

`import goggles::generator::door;` Door of Time: Open. Two edits: the door's logic module (`Step06` becomes `Ready`,
same size) and the child Master Sword pedestal's AI group in `Market_Child_Static` (moved to the ungated Spirit Temple
module, keeping the first-pull request and the sword). Tests: `test/generator/door_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `patchOpenDoor(patches, progress) PatchError!bool` | `door::patch_open_door(PatchSet*, Progress*) -> bool?` |
| `doorLogic(a, data, progress)` (private) | `door::open_door_logic(Allocator, char[], Progress*) -> char[]?` (public, for the tests) |
| `openPedestal(a, data, progress)` (private) | `door::open_pedestal(Allocator, char[], Progress*) -> char[]?` (public, for the tests) |
| `Binding{id, hash, actor_type}`, `draw_bindings` | `PedestalBinding{id, actor_hash, actor_type}`, `PEDESTAL_DRAW_BINDINGS` |
| `door_logic_rel`, `door_logic_sha256`, `placement`, `draw_group`, `draw_logic`, `ungated_logic` | `DOOR_LOGIC_PATH`, `DOOR_LOGIC_SHA256`, `PEDESTAL_PLACEMENT_PATH`, `PEDESTAL_DRAW_GROUP_HASH`, `GATED_DRAW_LOGIC`, `UNGATED_DRAW_LOGIC` |
| `bindingOf`, `asU64` | `binding_of` (NOT_FOUND for none), `hash_field` / `hash_field_is` (private) |

Faults: `patchset::NOT_AS_EXPECTED` from the two edit functions (with a Progress failure message);
`patch_open_door` turns it into a `warning: Door of Time not opened (...)` line and `false`, as Zig did. A logic
module that can't be read is the same warning (unless the read ran out of memory). `bytes::INVALID_DATA` (the
pedestal file isn't BYML) and the placement read's faults pass through.

Both files are emitted only when both edits succeed: the logic module uncompressed (`zstd::NO_DICTIONARY`,
`compressed = false`), the stage file with `emit_zs`.

## Differences from Zig

- **None in what reaches the mod.** A throwaway Zig program built from the frozen door.zig and longshot_vines.zig ran
  fixed scenarios on the extracted romfs: the clean patch, the same patch again on its own output, and fourteen
  changed game files (one per way the door patch or the vines patch refuses one). It printed every progress line,
  result and emitted file (length, SHA-256, dictionary, compression, original length): 91 lines, which
  `same_scenarios_as_the_zig_door_and_vines` reproduces exactly (skipped without the romfs).
- Zig unwraps a reference's `Id` with `.?` after the binding check: a reference without an `Id` (possible only when
  another reference repeats a binding's id) was undefined behaviour in a release build. C3 reads it as "" and fails
  with "the child pedestal group is not as expected".
- `std.mem.replaceOwned` is a copy with the one occurrence overwritten (the module checks there is exactly one).
