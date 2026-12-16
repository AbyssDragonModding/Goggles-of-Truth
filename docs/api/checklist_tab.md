# goggles::ui::checklist_tab (row 116, src/ui/ChecklistTab.zig -> src/ui/checklist_tab.c3)

The window's Checklist tab (src/ui/pages/checklist.xml): the seed switched on in the output folder as a checklist by
area, the item tracker, the notes, Track save, Install to game and the overlay's two keys. ELM: the model is the
`ChecklistTab` struct, `update(app, ChecklistMessage)` changes it, the `show_*` methods write it into the widgets. Tests:
`test/ui/checklist_tab_test.c3` (+ `checklist_tab_zig_values.c3`).

## What App calls (unchanged from the stub)

| Zig | C3 |
| :-- | :-- |
| `ChecklistTab.init(gpa, root)` | `app.checklist_tab.init(allocator, root)!` (fault `app::WINDOW_FAILED`, text from `app::fail`) |
| `deinit` | `app.checklist_tab.free()` |
| `saveBeforeClosing(app)` | `checklist_tab::save_before_closing(app)` |
| `bindActions(app, tabs)` | `checklist_tab::bind_actions(app, TabView tabs)` |
| `update(app, message)` | `checklist_tab::update(app, ChecklistMessage)` |
| `takeLocationAreas(app, triples)` | `checklist_tab::take_location_areas(app, String[] triples)` (copied into the tab's arena) |

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `Message` union | `ChecklistMessage { kind; row_index; entry_index; icon_size; text; on; slot; item_index }`, `ChecklistMessageKind` (one kind per Zig field; `.text` for notes/filter, `.on` for collapse/Track save) |
| `ListRow` union | `ListRow { ListRowKind kind; usz index }` (`AREA_HEADING`, `CHECK`) |
| `checklist: ?SeedChecklist` | `SeedChecklist checklist` + `bool has_checklist` |
| `location_areas`, `check_object_keys` (optional) | the maps + `bool has_location_areas`; `areas_or_null()` / `object_keys_or_null()` give the pointers seedchecklist takes |
| `?i96` mtimes (`std.meta.eql`) | `SeenTime { bool known; int128 nanoseconds }`, `.equals` (none equals none); `modified_time_of(path)` |
| `problem` / `save_status` / `overlay_keys_notice` + fixed buffers | owned `DString`s; Zig's buffer sizes kept by `bounded_text(text, capacity, fallback)` (512 / 256 / 256), so a too-long text becomes the same fallback literal |
| `icon_textures: StringHashMap(?Texture)` | `HashMap{String, Texture}`; `raven::INVALID_ID` = Zig null (file missing or unreadable) |
| `error.ChecklistProgressUnreadable` | excuse `CHECKLIST_PROGRESS_UNREADABLE` (the error log writes "ChecklistProgressUnreadable") |
| `@errorName(err)` in the log list | `error_log::append_zig_error_name` |
| `Wyhash.hash(@intFromError(err), folder)` | `load_failure_hash(fault, folder)` (only compared with itself: same role, other numbers) |
| `Io.Timestamp.now(.real)` | `wall_clock::now_nanoseconds()` |
| `SaveWatcher.look` / `DeathWatcher.look` failures | C3's `look` cannot fail (docs/api/gamesave.md, hardcoresaves.md): those log branches are gone |
| takeLocationAreas' parsing | `read_location_triples(arena, triples, &areas, &keys)`, using `overlay_model::split_keeping_empty` and `zig_parse_u64` (Zig's `parseInt(u64, s, 10)`: `+`, `-0`, `_` between digits) |

## The pure functions (tested against Zig)

`heading_text`, `check_text`, `row_text`, `list_rows`, `heading_row_above`, `heading_row_of_area`, `row_color_role`
(`RowColor`: `LIST_DEFAULT` = Zig null, `HEADING`, `SUCCESS`), `area_matches_filter`, `seed_line_text`,
`track_save_status_text`, `load_problem_text`, `tracker_tooltip_text`, `icon_file_name`, `initials_of`,
`icon_size_from_slider` (Zig's `clamp(@round(x))`, NaN -> 128), `icon_size_label_text`, `install_status_texts`
(`InstallStatus { label_text; log_line }`, takes the `HostSystem`), `longshot_menu_key_notice`, `refused_key_notice`,
`saved_keys_notice`, `bounded_text`, `read_location_triples`.

## Differences from Zig

- `load_problem_text` has a last branch for a fault other than SPOILER_MISSING / SPOILER_UNREADABLE (Zig's third
  case was OutOfMemory, which panics in C3); it is never reached.
- Callbacks are Raven's C shapes (`fn CInt(Id, Event*, void*)` etc.) with the `App*` as user data; actions go through
  `App.bind_action`.

## Parity

The throwaway Zig program `checklist-tab-parity-harness.zig` (shared notes folder) copies ChecklistTab.zig's pure parts
expression for expression and is built from the frozen sources. Its dump (rows under 7 filters, collapsed and toggled
states, colours, heading rows, seed lines, every tracker entry's tooltip and icon file at every level, initials, icon
sizes incl. NaN/inf, status and problem texts at the buffer limits, 144 install texts, 230 key choices, location
triples with odd hashes) came out byte-identical from C3 for the small spoiler kept in the test (2700 lines, pinned by
hash) and for all 75 baseline seeds' spoiler.json (53 MB).
