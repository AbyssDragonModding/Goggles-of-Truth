# goggles::ui::test_seeds_tab (row 120): src/ui/TestSeedsTab.zig -> src/ui/test_seeds_tab.c3

The Test Seeds tab (Debug builds only: App makes it inside `$if layout::DEBUG_BUILD:`, and the release window XML has
no such tab). A form for a test plan (core/testplan): name, seed, base settings, [settings] lines, placed and
forbidden items, where and when Link starts, start items, quests, flags and cutscenes. The plan's text is shown as
it is built; it can be saved, loaded, or turned straight into a test seed (`app.start_test_seed`). The pickers list
what the scanned game has (the catalog App hands over with `take_catalog`). Every widget is in the window XML.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `init(gpa, root)`, `deinit` | `TestSeedsTab.init(&self, alloc::Allocator, Widget root) -> void?`, `free` |
| `bindActions(app)`, `setBusy`, `allPickers` | `bind_actions(App*)`, `set_busy(bool)`, `all_pickers() -> SearchPicker*[13]` |
| `takeCatalog(app, arena, catalog)` | `take_catalog(App*, CatalogBox*)` (the tab owns and frees the box) |
| `ItemRow`, `StoryRow` (union), `Base` | `ItemRow`, `StoryRow { kind (StoryRowKind), first, second }`, `Base` |
| the tab's four lists, `clearLists` | `PlanLists { overrides, item_rows, start_item_rows, story_rows }`, `PlanLists.clear` |
| `addItemRow`'s list part, `addItemRowNamed` | `PlanLists.add_item_row`, `add_item_row_named` |
| `setQuest`, `setFlag`, `setCutscene` | `PlanLists.set_quest`, `set_flag`, `set_cutscene` |
| onOverrideAdd's list part | `PlanLists.set_override(key_name, value)` |
| fillFromPlan's list part | `PlanLists.fill_from_plan(TestPlan*)` |
| fillFromPlan's base, age and time | `base_of_plan`, `age_row_of_plan`, `time_row_of_plan` |
| `planText(self, app, a)` | `plan_text(alloc, PlanForm*)` (pure; `PlanForm` holds what the widgets say) |
| `chosenSpot` | `chosen_spot(usz spot_choice, StartSpot[]) -> StartSpot?` (fault `NO_SPOT`) |
| `quoted`, `tomlValueText` | `quoted`, `toml_value_text` |
| `chosenScene`, `chosenQuest`, `pickedSetting`, `pickedFlag` | same in snake_case, faults `NO_SCENE`, `NO_QUEST`, `NO_SETTING`, `NO_FLAG` |
| `removedRow(sender, count) ?usize` | `removed_row(Widget, sz) -> sz?` (fault `NO_ROW`) |
| `on…` handlers | `on_…` handlers (private) |

New in C3, the pure parts (tested without a window): `scene_label`, `event_label`, `flag_label`, `spot_label`,
`spot_rows`, `setting_value_rows`, `changeable_setting_rows`, `story_row_text`, `item_row_text`, `zig_f32_text`
(Zig's `{d}` / `{d:.N}` of an f32), `radians_to_degrees`, and `parses_as_zig_f64` / `parses_as_zig_i64`: which texts
Zig's `std.fmt.parseFloat(f64)` and `parseInt(i64, 10)` take (underscores between digits, `inf`, `nan`, hex floats,
a sign), since a position, facing or flag number is written only when Zig would have read it.

## Differences from Zig

- None in behaviour. Optional indexes are `usz` sentinels (`search_picker::NOTHING_CHOSEN`); a scene or boot event
  not picked is `has_scene` / `has_boot_event` false.
- The list rows own copies of their strings (PlanLists' allocator), as Zig's did with `appendOwned`.

## Tests

`test/ui/test_seeds_tab_test.c3` with `test/ui/test_seeds_tab_zig_values.c3`: quoting, 67 number texts, the
pickers' labels (spots, scenes, flags, an event), every setting and its value rows, the list rules and plan texts of
78 hand-made forms (the texts by length and hash), and every example plan of the frozen reference
(`test_plans/examples`; skipped when missing) read into the form, written out again, and the request testseed makes
from the written text and from the original (seed, mod name, settings string, placements, plan text, rebuild,
cosmetics, notes). All made by a throwaway Zig program from the frozen reference (`tabs-parity-harness.zig` in the
side-session notes folder, mode `testseeds`). Plus hand tests of row removal and the base drop-down.
