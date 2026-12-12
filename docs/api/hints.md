# goggles::generator::hints (row 57, src/generator/hints.zig): notes for seedchecklist, patches, generator and ChecklistTab

`import goggles::generator::hints;` Gossip Stone hints: which stone says what (`choose`), the sentence (`text`), the
stone lines written into every language archive (`write_text`) and the No Mask of Truth GossipStone flow
(`stones_without_mask`). Also the hint areas the Checklist tab groups its checks by (`area_of`,
`area_of_location_name`, `area_name`, `area_rank`). Tests: `test/generator/hints_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `PatchError!T` | `T?`: `world::GAME_FILES`, `bytes::INVALID_DATA`, `patchset::NOT_AS_EXPECTED` (no OutOfMemory: C3 allocators panic) |
| `Kind` (`.always, .woth, .barren, .item, .sometimes, .random, .junk`), `@tagName(kind)` | `hints::Kind` (`ALWAYS` ... `JUNK`), `kind.tag_name()` ("woth", ...) |
| `Hint{label, kind, area: ?[]const u8 = null, location: ?usize = null, item: ?ItemId = null, line = 0}` | `Hint{String label; Kind kind; String area; usz location; ItemId item; usz line}`: `area` a null String, `location` `hints::NO_LOCATION`, `item` `fill::NO_ITEM` when absent. A zeroed Hint has location 0 and item 0: set both sentinels when making one by hand |
| `gossip_flow` | `hints::GOSSIP_FLOW` |
| `areaOf(loc) ?[]const u8` | `area_of(Location*) -> String` (null String: none) |
| `areaOfLocationName(name) ?[]const u8` | `area_of_location_name(String) -> String` (null String: none) |
| `areaName(?[]const u8)` | `area_name(String)` (a null String gives "somewhere") |
| `areaRank(area)` | `area_rank(String) -> usz` (35 for an area the table doesn't name) |
| `choose(a, world, plan, filler, seed, distribution_name, mask) PatchError![]Hint` | `choose(Allocator, World*, Plan*, Filler*, String seed, String distribution_name, bool mask) -> Hint[]?` |
| `text(a, world, hint, marked)` | `text(Allocator, World*, Hint, bool marked) -> String` (cannot fail; `World*` is only read for an item or location hint) |
| `writeText(world, patches, hints, progress)` | `write_text(World*, PatchSet*, Hint[], Progress*) -> void?` |
| `stonesWithoutMask(a, data, progress)` | `stones_without_mask(Allocator, char[] data, Progress*) -> char[]?` |

## For the callers

- **generator:** `if (!st.is(HINT_DISTRIBUTION, "none")) hint_list = hints::choose(a, world, plan, placed_filler,
  seed, st.choice(HINT_DISTRIBUTION), st.is(GOSSIP_STONES, "mask"))!;`. The spoiler's "Hints (<distribution>):"
  section pads the label to 34 and `kind.tag_name()` to 9, then `hints::text(a, world, h, false)`; spoiler.json's
  "hints" object uses the same text. `hintRecords`: `h.location != hints::NO_LOCATION` -> the location's id,
  `h.item != fill::NO_ITEM` -> `world.items.name(h.item)`.
- **patches:** `hints::write_text(world, &patches, inputs.hint_list, progress)!` (one file arena per language, as Zig;
  logs "Hints: N stones written in M languages"). The flow edit for "no_mask": `hints::stones_without_mask(s,
  orig.data, progress)` on `hints::GOSSIP_FLOW`.
- **seedchecklist / ChecklistTab:** `area_of_location_name`, `area_rank`, `area_name`; ChecklistTab's location list
  uses `area_of(location)` (a null String where Zig gave `orelse ""`).
- **Memory:** pass an arena: stones, hints, the cached sweeps and texts are never freed one by one (as in Zig's
  generation arena). `scan_stones` reads each stage file inside its own `@pool` (Zig reset an arena per file). The
  hint labels are copies in the allocator; areas point to the world or to constant tables.

## Differences from Zig

- **None in the output.** A throwaway Zig program built from the frozen sources (`hints_dump.zig` in the thread's
  notes; built like the fill harness) and a C3 copy (`hints_dump.c3`) wrote, for each of the 75 baseline seeds
  (`docs/BASELINE.md`, on the .nup), the spoiler's Hints section, the stone texts written into all 16 language
  archives (length and FNV-1a of each rebuilt archive), and every hint (label, kind, area, location id, item, junk
  line, marked sentence) of six variants: balanced, strong and an unknown name (balanced) without the mask; balanced,
  strong and useless with it. Plus, once, the No Mask GossipStone flow and the area helpers over all 1,107
  locations. All 76 files are byte-identical, and the 27 seeds with hints match the corpus's `spoiler.txt` Hints
  section. Every kind appears (about 18,000 hints).
- `hints_test.c3` reruns four of those seeds and the world dump on the extracted romfs (which has the two English
  archives only, so its pins are the Zig program's romfs output).
- `area_rank` of an unknown area is `AREA_NAMES.len` (35), as Zig's `area_names.len`.
- `stones_without_mask`: Zig's `@intCast` of an event index to u16 is an `assert`.
- `tag`'s `@intCast` of a parameter length to u16 is an `assert` (only constant tags are made).
- Speed (release builds, the .nup): one harness seed (world load, fill, seven `choose` calls, the stone texts) took
  about 1 s in C3 and 0.4 s in Zig. Not tuned; the sweeps dominate, as in fill.
