# goggles::settings::startinventory (row 36): src/settings/startinventory.zig -> src/settings/startinventory.c3

The Starting Inventory table (the window's list, test plans' `starting_inventory = [...]`) and the helpers that turn a
setting list into per-entry counts, item keys and back. Its order, keys and labels feed the item pool and the spoiler
log's "Starting inventory" line, so the table is a literal copy of Zig's (47 entries, same order).

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Group` (`.equipment, .items, .upgrades, .songs, .hearts`) | `StartingInventoryGroup` (`EQUIPMENT, ITEMS, UPGRADES, SONGS, HEARTS`) |
| `Entry` | `StartingInventoryEntry` |
| `Entry.tiers` / `.label` / `.group` | same names (`String[]`, `String`, `StartingInventoryGroup`) |
| `Entry.max` (u8) | `.max_copies` (`char`) |
| `entry.id()` | `entry.id()` |
| `entry.itemOfCopy(copy)` | `entry.item_of_copy(usz copy)` |
| `entries` | `ENTRIES` (const `StartingInventoryEntry[*]`), `ENTRY_COUNT` (= 47) |
| `Counts` (`[entries.len]u8`) | `StartingInventoryCounts` (`char[ENTRY_COUNT]`) |
| `entryOf(name) ?usize` | `entry_index_of(String name) -> usz?` (`NOT_FOUND~` when unknown) |
| `countsOf(list)` | `counts_of(String[] setting_list) -> StartingInventoryCounts` |
| `unknownNames(alloc, list)` | `unknown_names(Allocator, String[] setting_list) -> String[]` |
| `listOf(alloc, *counts)` | `list_of(Allocator, StartingInventoryCounts* counts) -> String[]` |
| `itemKeysOf(alloc, *counts)` | `item_keys_of(Allocator, StartingInventoryCounts* counts) -> String[]` |
| `single` / `repeated` / `tiered` (private table builders) | not ported: the table is written out with designated initializers |

## Differences from Zig

- The three list functions return an exactly sized slice from `alloc::alloc_array` (Zig returned an `ArrayList`'s
  `items`, meant for an arena). Free the slice with `alloc::free(allocator, slice)` or use `tmem` inside `@pool()`.
  The strings are not copied: `list_of` / `item_keys_of` borrow from the static table, `unknown_names` borrows from the
  input list (same as Zig).
- They cannot fail: C3's allocators panic on out-of-memory instead of returning `error.OutOfMemory`, so there is no
  optional result.
- Single-key entries slice one static key array (`SINGLE_KEYS[i:1]`) because a const struct's slice field needs
  backing storage; tiered entries point at their own `TIERS_*` arrays. Behavior is identical.

## Gotchas

- Name matching is ASCII case-insensitive (Zig `std.ascii.eqlIgnoreCase`), on any tier key: `"longshot"` counts as one
  Hookshot-line copy. Counts cap at `max_copies` silently.
- `item_keys_of` emits a tiered entry's tiers in order (Hookshot, then Longshot); the spoiler shows those as
  "Progressive Hookshot" — that naming is done by the spoiler/progressive code, not here.
- `StartingInventoryCounts` is a fixed array, so `==` compares the arrays element-wise (used by the round-trip test).
