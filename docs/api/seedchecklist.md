# goggles::core::seedchecklist (row 58, src/core/seedchecklist.zig): notes for ChecklistTab, the overlay and engine

`import goggles::core::seedchecklist;` The Checklist tab's model: the checks of one seed (read from its spoiler.json)
grouped by hint area, which are done, the item tracker, the notes and Track save, kept in the seed's checklist.toml.
No window code. Tests: `test/core/seedchecklist_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `spoiler_file_name`, `progress_file_name` | `SPOILER_FILE_NAME`, `PROGRESS_FILE_NAME` |
| `LocationAreas` (`StringHashMapUnmanaged([]const u8)`) | `alias LocationAreas = HashMap{String, String}` (`init(allocator)`, `set`; the map copies its keys but not its values: keep the area keys alive while the checklist is made) |
| `CheckObjectKeys` (`StringHashMapUnmanaged([]const u64)`) | `alias CheckObjectKeys = HashMap{String, ulong[]}` |
| `LoadError{OutOfMemory, SpoilerMissing, SpoilerUnreadable}` | faults `SPOILER_MISSING`, `SPOILER_UNREADABLE` (no OutOfMemory: C3 allocators panic) |
| `Check`, `AreaGroup` | same fields (`location_name`, `item_name`, `area_index`, `done`; `display_name`, `check_start`, `check_count`, `done_count`, `collapsed`) |
| `TrackerGroup` (`.equipment` ...) | `TrackerGroup` (`EQUIPMENT`, `TRADE`, `SONGS`, `SPIRITUAL_STONES_AND_MEDALLIONS`, `DUNGEON_ITEMS`) |
| `TrackerKind` union (`.tiers: []const []const u8`, `.count: u8`) | `TrackerEntry.kind` (`TIERS`/`COUNT`) with `.tiers` (String[]) or `.count` (char) |
| `TrackerEntry.key_dungeon: ?usize` | `has_key_dungeon` + `key_dungeon` (index into `logic::KEY_DUNGEONS`) |
| `TrackerEntry.save_count_flag: ?[]const u8`, `empty_icon: ?[]const u8` | `String`, a null String (`.ptr == null`) when none |
| `tracker_entries` (built at compile time from the logic's dungeon tables), `tracker_entry_count` | `TRACKER_ENTRIES` (113 entries, listed; the test `the_dungeon_buttons_follow_the_logics_dungeon_tables` checks the dungeon part against `logic::KEY_DUNGEONS` / `MAP_DUNGEONS`), `TRACKER_ENTRY_COUNT` |
| `trackerEntryIndex(id) ?usize`, `trackerEntryForItem(name) ?usize` | `tracker_entry_index(String) -> usz?`, `tracker_entry_for_item(String) -> usz?` (`NO_TRACKER_ENTRY`) |
| `SeedChecklist` (its own arena; `deinit`) | `SeedChecklist` (its own `DynamicArenaAllocator` on the heap, so it can be returned by value; `free()`). `tracker_levels`, `tracker_max` are `char[TRACKER_ENTRY_COUNT]`, `tracker_is_key_ring` `bool[...]`; `notes` is a `DString` in the checklist's allocator (`notes.str_view()`) |
| `SeedChecklist.loadFromSeedFolder(gpa, fs, folder, areas)` | `load_from_seed_folder(Allocator, String folder, LocationAreas* areas_or_null) -> SeedChecklist?` |
| `SeedChecklist.fromSpoilerText(gpa, text, folder, areas)` | `from_spoiler_text(Allocator, String text, String folder, LocationAreas* areas_or_null) -> SeedChecklist?` (copies what it keeps) |
| `setNotes`, `toggleCheck`, `toggleCheckAndTrackItem -> ?usize`, `stepTracker`, `stepTrackerBack` | `set_notes`, `toggle_check`, `toggle_check_and_track_item -> usz?`, `step_tracker`, `step_tracker_back` |
| `applyGameSave(save, keys) usize` | `apply_game_save(GameSave*, CheckObjectKeys* keys_or_null) -> usz` |
| `toggleAreaCollapsed`, `setAllAreasCollapsed`, `doneCount`, `trackerText(a, e)` | `toggle_area_collapsed`, `set_all_areas_collapsed`, `done_count`, `tracker_text(Allocator, usz) -> String` |
| `progressText(a) String` | `progress_text(Allocator) -> DString` (free it, or pass `tmem`) |
| `applySavedProgress(scratch, text) TomlError!void` | `apply_saved_progress(Allocator scratch, String text) -> void?` (`toml::SYNTAX`; nothing changed then) |
| `loadProgress(fs) !bool`, `saveProgress(fs, writer)` | `load_progress() -> bool`, `save_progress(ProgressWriter) -> void?` (the `fs` faults) |
| `ProgressWriter{window, overlay}.temporarySuffix()` | `ProgressWriter` (`WINDOW`, `OVERLAY`), `.temporary_suffix()` |
| `saveShowsCheckDone(save, name, keys)` | `save_shows_check_done(GameSave*, String, ulong[]) -> bool` |
| `chestOpenedFlagName(&buf, hash)` | `chest_opened_flag_name(char[CHEST_OPENED_FLAG_BUFFER_LEN]*, ulong) -> String` |
| `TrackerIcon{name, gray}`, `trackerIconFor(e, level) ?TrackerIcon` | `TrackerIcon`, `tracker_icon_for(usz, char) -> TrackerIcon?` (`NO_TRACKER_ICON`) |
| `trackerCornerCount(e, level, ring) ?u8` | `tracker_corner_count(usz, char, bool) -> char?` (`NO_CORNER_COUNT`) |
| `trackerTextFor(a, e, level, max, ring)` | `tracker_text_for(Allocator, usz, char level, char max, bool ring) -> String` |
| (private) `naturalOrder`, `isPotLocationName` | public here for tests and harnesses: `natural_order(String, String) -> int` (-1/0/1), `is_pot_location_name(String)` |

## Reading spoiler.json

Zig used `std.json.parseFromSliceLeaky(std.json.Value, ...)`. C3 has its own reader at the end of the module
(`read_spoiler_locations`) that accepts exactly what that call accepted: the strict scanner (UTF-8 checked in strings,
surrogate pairs, the number grammar, nothing after the document) and an error for a key given twice in any object, at
any depth. It only keeps the root's "seed" (a non-string seed is "") and the string fields of "locations", in the
file's order. It is iterative (no recursion), as Zig's parser.

## For the callers

- **ChecklistTab / overlay:** build `LocationAreas` from the scanned world (`hints::area_of(location)`, skip null
  Strings) and `CheckObjectKeys` (the placed object's actor hashes per check name); both may be null pointers. Keep
  the area keys alive while `from_spoiler_text` runs (the checklist copies what it keeps). Write
  checklist.toml through `save_progress(WINDOW)` from the window and `save_progress(OVERLAY)` from the overlay.
- **Memory:** a checklist owns everything but the notes in its arena; `free()` releases all of it. `progress_text`,
  `tracker_text` and `tracker_text_for` allocate in the allocator given.

## Parity with Zig

A harness pair (scratch `checklist_dump.zig`, built from the frozen sources, and `checklist_dump.c3`) ran over the 75
baseline seeds' spoiler.json (docs/BASELINE.md): reading with and without scanned areas (unknown area keys included),
marking checks and tracker buttons, checklist.toml written and read back, odd and broken TOML, a game save applied with
and without a scan (chests, gifts, dig spots, removed objects, IsGet flags), every item's tracker entry and every
button's text, icon and corner count at each level; then 51 JSON edge cases, pot names, name order, chest flag names
and item names. All 76 output files were identical (about 47 MB). The test suite keeps five seeds and the edge cases
as pins: `the_checklists_of_the_baseline_seeds_come_out_as_zigs` (skipped without seed-baseline) and
`the_json_edge_cases_and_name_rules_come_out_as_zigs`.
