# goggles::formats::ainb (row 49): notes for hardcore / pedestal / pickups / qol / teststart threads

`import goggles::formats::ainb;` Translated from `src/formats/ainb.zig`: constant inputs of AINB logic files
(Logic/*.logic.module.ainb, Sequence/*.module.ainb, AI/*.root.ainb inside actor packs). Imports `core/bytes` only.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `AinbError.InvalidData` | `bytes::INVALID_DATA` (reused, as sarc/zstd do; only when the data is shorter than the 0x28-byte header) |
| `AinbError.OutOfMemory` | none (C3 allocators stop the program) |
| `constOffsets(a, data, param_name, value) ![]usize` | `find_constant_int_input_offsets(Allocator, char[] data, char[] param_name, int value) -> sz[]?` |
| `Repointed{ data, count }` | `ainb::Repointed { char[] data; sz count; }` |
| `repointStringConst(a, data, param_name, old, new) !Repointed` | `repoint_string_constant(Allocator, char[] data, char[] param_name, char[] old_text, char[] new_text) -> Repointed?` |
| `findCString`, `poolStringOffset` (private) | `find_zero_terminated_name`, `find_pool_string_offset` (`@local`) |

Ownership: the offsets slice and `Repointed.data` belong to the allocator passed in: `alloc::free(allocator, offsets)`,
`alloc::free(allocator, repointed.data)`. `Repointed.data` is always a fresh copy, also when `count` is 0.

Callers: `hardcore` (`"Value"`/12 in SetPouchAndStatusForGameStart, 2 hits; `"GameDataFullName"` in AfterLoadSaveData,
2 hits), `pedestal`, `qol` (Anju `"Int_A"`/7, Saria, the Ocarina bridge), `teststart` (FormalSequence
`"FirstBancParam"`), `pickups` (`"RigidBodyName"` Sensor -> EnemyCheck in Obj_TBox_A_06's AI). Expected counts and
SHA-256 of each result are pinned in `test/formats/ainb_test.c3`.

## Behaviour kept from Zig (on purpose)

- The input scan tries every 4-byte step from 0x74 while `offset < pool - 16`, so the last 16 bytes before the string
  pool are never read as an entry, and misaligned windows are tried too.
- The name offset's top bit is ignored; flags must be `0x01800000` or `0x00800000`; the link must be `0xFFFF`.
- A string pool offset under 16, or a name that isn't found, gives no hits (not a fault). A pool offset past the end
  finds no name, so also no hits.
- `repoint_string_constant` changes nothing (copy, count 0) when the file doesn't end with a zero byte, when `old_text`
  isn't a whole pool string (zero before and after), or when no constant `param_name` input holds its offset.
  Otherwise `new_text` + a zero is appended and every hit gets its pool offset.

## Differences from Zig

- Searching for an **empty** name or old string: Zig's `indexOfPos` returns its start position for an empty needle even
  past the end, so when no zero byte follows, Zig's search loops forever. C3 treats a start past the end as "not
  found" and returns no hits. Results agree whenever Zig finishes; no patch passes an empty name.
- Zig's `@intCast(old_off)` to `i32` would stop the program for a pool offset over 2 GiB; C3 casts (`(int)`). Game
  files are far smaller.
- Zig leaked the copy it made when `constOffsets` failed inside `repointStringConst` (unreachable in practice: the
  header was already read); C3 copies only when returning it.

## Parity check

A throwaway Zig program built from the frozen `ainb.zig` printed: the synthetic file's results (pinned byte for byte),
the generator's 9 real calls (counts, offsets, lengths, SHA-256), and a sweep of all 1942 `.ainb` files directly in
romfs `AI/`, `Logic/`, `Sequence/`: for each file its first 6 distinct constant inputs, `constOffsets` on each and
`repointStringConst` of each string value (about 9,400 repoints, up to 54 hits in one file). The C3 test builds the
same report and matches its SHA-256 (`565735ea...`, 552,961 bytes). Romfs tests return early when the romfs is missing.
