# goggles::ui::mod_install_chooser (row 118, src/ui/ModInstallChooser.zig -> src/ui/mod_install_chooser.c3)

The dialog that opens when a mod's .zip isn't packed the usual way (several variants side by side, or no romfs
folder): the archive's folders and files as a tree with a checkbox each, the game file each becomes, a name field,
Tick All / Untick All and a summary line. The Mod Manager tab opens it and installs what was ticked. Pages:
`src/ui/pages/mod_install_chooser.xml` (the dialog) and `src/ui/pages/mod_install_row.xml` (one row). ELM: the model
is `install_tree::InstallTree` plus the fold state, `update_model(ChooserMessage)` changes it without touching a
widget and says what the view must do (`ViewChange`), `update(app, message)` does that. Tests:
`test/ui/mod_install_chooser_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `create(gpa, archive_path, vanilla: ?*VanillaBase) !*ModInstallChooser` | `mod_install_chooser::create(allocator, archive_path, VanillaBase* vanilla)` -> `ModInstallChooser*?` (the archive's faults when it can't be listed) |
| `destroy()` | `chooser.destroy()` (the model and the chooser; the dialog's widgets are Raven's) |
| (none) | `ModInstallChooser chooser; chooser.init(allocator, archive_path)` + `chooser.free()`: the model without an archive (the tests) |
| `open(app, on_closed) !void` | `chooser.open(app, DialogClosedCallback on_closed)` -> `void?` (`CHOOSER_NOT_MADE` when the page can't be made) |
| `close()` | `chooser.close()` |
| `Message` union | `ChooserMessage { ChooserMessageKind kind; usz row; bool chosen }`: `NODE_SWITCHED`, `FOLDER_TOGGLED`, `ALL_SWITCHED`, `TIMER_TICKED` |
| `update(app, message)` | `chooser.update(app, message)` = `update_model` + the view |
| `typedName()` | `typed_name()` ("" while the dialog is closed) |
| `chosenArchiveNames(allocator)` | `chosen_archive_names(allocator)` |
| `canInstall()` | `can_install()` |
| `bindActions(app)` | `mod_install_chooser::bind_actions(app)` (`mi.row.expand`, `mi.choose_all`, `mi.choose_none`; `mi.ok` / `mi.cancel` are the tab's) |
| `std.fs.path.stem(archive_path)` (the name field's start) | `archive_stem(path)` |
| error.ChooserNotMade / RowNotMade | excuses `CHOOSER_NOT_MADE` / `ROW_NOT_MADE` |

## The pure functions (tested against Zig)

- `archive_stem(path)`: Zig's `std.fs.path.stem` of the file name (".zip" stays ".zip").
- `shown_node_indices(allocator, tree)`: the nodes shown, skipping what is inside a folded folder.
- `ModInstallChooser.update_model(message)` -> `ViewChange` (`NONE`, `ROWS_IN_PLACE`, `REMAKE_ROWS_LATER`). A switch
  while the view writes the checkboxes (`updating_view`), or for a row that isn't there, changes nothing. Unfolding
  or folding only marks the rows to be made again on the next timer tick, not inside the arrow's own click.
- `row_info_text(allocator, node, counts)`: "3 files", "1 of 3 files ticked", "→ Model/Link.bfres.zs" or
  "not a game file (left out)". `row_is_ticked(counts)`.
- `summary_of(allocator, ChoiceCheck)` -> `ChooserSummary { text; is_problem; can_install }`.

## UiScript accessors

`shown_row_count()`, `shown_row_name(index)`, `rows_box_widget()`, `name_input_widget()`, `summary_text()`.

## Differences from Zig

- None in what the dialog shows or does.
- Widgets are `raven::INVALID_ID` when the dialog is closed (Zig's optionals).
- Callbacks are Raven's C shapes (`fn void(Id, CInt, void*)` for the checkboxes) with the chooser as user data;
  actions go through `App.bind_action`.

## Parity

Checked with the Mod Manager tab's harness (docs/api/mod_manager_tab.md): a throwaway Zig program built from the frozen
sources and its C3 twin ran the chooser over every archive of the fixture (the manager fixture plus five archives
made to need a choice), before and after the game was opened, each with a run of random messages (folds, ticks,
Tick All / Untick All, rows past the end). After each step both printed every row's name, padding, arrow, tick and
info, the summary and its colour, and the chosen archive names. Byte-identical (part of the 15,427 lines there).
