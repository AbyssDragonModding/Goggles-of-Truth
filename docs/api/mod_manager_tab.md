# goggles::ui::mod_manager_tab (row 119, src/ui/ModManagerTab.zig -> src/ui/mod_manager_tab.c3)

The window's Mod Manager tab (`src/ui/pages/mod_manager.xml` inside the window page): the installed mods highest first,
each with a checkbox, up / down / delete buttons, a right-click menu (Rename, Delete) and drag-to-move; the files two
mods change and the conflict resolver (`pages/mod_conflict_resolver.xml`); Install (with the install chooser for an
archive packed another way, docs/api/mod_install_chooser.md), Reload, Deploy; and the seeds the randomizer made,
followed in the output folder. Installs, reloads, deploys, uninstalls and new seeds run on a worker thread; the
window's timer collects them. ELM: the model is the `ModManagerTab` struct (the engine's `ModManager` and the
`ManagerRows` copied out of it), `update(app, ModManagerMessage)` changes it, `show_all` and the row widgets show it.
Tests: `test/ui/mod_manager_tab_test.c3`.

## What App calls (unchanged from the stub)

| Zig | C3 |
| :-- | :-- |
| `ModManagerTab.init(gpa, env, root)` | `app.mod_manager_tab.init(allocator, environment, root)!` (the tab's widgets by name; the manager loaded from the app folder) |
| `deinit` | `app.mod_manager_tab.free()` (joins the worker first) |
| `bindActions(app)` | `mod_manager_tab::bind_actions(app)` |
| `allowsGeneration(app)` | `mod_manager_tab::allows_generation(app)` (false while a job runs, or with the resolver open while conflicts are unresolved) |
| `adoptNewSeed(app, folder)` | `mod_manager_tab::adopt_new_seed(app, folder)` |
| `installArchive(app, path)` | `mod_manager_tab::install_archive(app, path)` |
| `seedsMayHaveChanged(app)` | `mod_manager_tab::seeds_may_have_changed(app)` |
| `update(app, message)` | `mod_manager_tab::update(app, ModManagerMessage)` |

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `Message` union | `ModManagerMessage { kind; row; position; x, y; text; direction; index; switched_on; incoming_wins }`, `ModManagerMessageKind` (one kind per Zig field) |
| `ModRow`, `ConflictRow` (optional winner / byte detail) | `ModRow`, `ConflictRow` with `has_winner` / `has_byte_detail` |
| the rows' lists + `rebuildRowsFrom`, `clearRows`, `unresolvedCount`, `modRowAt` | `ManagerRows` (`rebuild(ModManager*)`, `clear`, `unresolved_count`, `mod_at`) |
| `manager: ?ModManager` | `ModManager manager` + `bool has_manager` |
| `worker: ?std.Thread`, `std.Thread.Mutex` | `Thread worker` + `bool has_worker`, `Mutex` (the worker runs in `@pool_init`) |
| `Job` with an arena | `Job` with a `DynamicArenaAllocator`; `JobKind { INSTALL, RELOAD, DEPLOY, UNINSTALL, ADOPT_SEED }` |
| the outcome in the mailbox | `JobOutcome` + `bool has_mailbox_outcome` |
| `drag: ?DragState` | `DragState drag` + `bool has_drag` |
| optional widgets | `raven::INVALID_ID` |
| error.NoWinner / NoManager / PathAlreadyExists / RenameBoxNotMade / ResolverNotMade | excuses `NO_WINNER`, `NO_MANAGER`, `PATH_ALREADY_EXISTS`, `RENAME_BOX_NOT_MADE`, `RESOLVER_NOT_MADE` (the error log writes the Zig names) |

## The pure functions (tested against Zig)

- Rows: `mod_info_text`, `ManagerRows.rebuild`, `conflict_row_text`, `resolver_row_text`.
- Resolver: `button_name_of` ("Randomizer" for a seed), `resolver_button_texts(allocator, conflicts, resolver_rows,
  resolver_row)` (the four buttons, "for All" naming the two mods when every file is between the same two, else
  "Older Mods" / "Newer Mods"), `resolver_description`, `generation_stop_detail`.
- Page: `page_summary_text`, `status_label_text`, `target_label_text`, `deploy_summary_text`.
- Jobs: `installed_summary_text`, `reloaded_summary_text`, `uninstalled_summary_text`, `seed_added_summary_text`,
  `job_status_text`, `job_failure_title`, `needs_file_choice` (an install that failed with SEVERAL_MOD_VARIANTS or
  NO_ROMFS_IN_ARCHIVE opens the chooser, once), `deploys_after`.
- Dialogs: `uninstall_question`, `uninstall_box_title`, `delete_item_text`, `rename_title`.
- Dragging: `moved_past_threshold` (5 pixels), `drop_position(row_middles, source_row, mouse_y)`,
  `outlined_row(row_count, source_row, target_position)`.
- Seeds: `switched_off_folder_for(allocator, SaveTarget, seed_name)` (the emulator's off folder, else "_<seed>").

## UiScript accessors (as the stub declared them)

`pending_seed_folder_count`, `mod_row_count`, `mod_row_display_name`, `mod_row_info`, `mod_row_mod_id`,
`conflict_row_count`, `conflict_existing_name`, `conflict_incoming_name`, `conflict_winner_name` (`NO_WINNER`),
`resolver_button_text`, `rename_input_widget`, `resolver_list_widget`, `row_menu_widget`, `manager_root_folder`
(`NO_MANAGER`). The field `job_running` is read directly.

## Differences from Zig

- `start_prepared_job` folds Zig's two early returns (a job already running: silently; the generator busy: a log
  line) into one check, and cleans the game path straight into the job's arena. Same behaviour.
- Callbacks are Raven's C shapes with the `App*` as user data; actions go through `App.bind_action`.
- Allocation failures panic (as everywhere in the C3 port), so Zig's OutOfMemory branches are gone.

## Parity

A throwaway Zig program built from the frozen sources (`tab_view.zig` + `tab_harness.zig`, on the manager's parity
harness) and its C3 twin calling the real functions ran a 262-line script over a fake game and mods tree in a scratch
folder: the manager commands (install, chooser installs, enable, move, rename, resolve, uninstall, seeds, reload,
deploy) with the tab's view printed after each, plus the helpers (deploy summaries for 64 report shapes, drop and
outline grids, the drag threshold, archive stems, switched-off folders, resolver descriptions, the generation stop
detail) and the install chooser over every archive. 208 view dumps (rows, infos, menu and dialog texts, conflict texts
and colours, resolver rows, the button texts for every selected row, summaries, status), 25+ chooser runs and the job
summaries: 15,427 lines, byte-identical. The Zig side carries the manager's documented deploy-record fix
(docs/api/manager.md). The seed "Randomizer" button never came up in the script; the unit tests cover it.
