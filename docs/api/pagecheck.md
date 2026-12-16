# goggles::ui::pagecheck (row 101, src/ui/pagecheck.zig): notes for layout, App, ChecklistTab, CosmeticsTab and engine

`import goggles::ui::pagecheck;` Checks the window's pages (`src/ui/pages/*.xml`) against the tables the window binds
by name: the setting table (`table::SPECS`), the item tracker (`seedchecklist::TRACKER_ENTRIES`), the overlay keys
(`overlay_settings::HOTKEY_NAMES`) and the cosmetic colors and blend modes (`cosmetics`). No window needed. Tests:
`test/ui/pagecheck_test.c3`, one per Zig test.

## The page files

Zig's tests `@embedFile`d the pages; C3 `$embed`s them from `src/ui/pages/` and `src/ui/widgets.xml`, copied unchanged
from the Zig reference (as `src/ui/launcher_splash.xml` was): `general_settings`, `world`, `items`, `dungeon_items`,
`starting_inventory`, `cosmetics`, `quality_of_life`, `exclusions`, `checklist` and `auto_detect`. The other pages
(`error_box`, `mod_*`, `test_seeds`) and `src/ui/main.xml` aren't read by this check: whoever translates the window's
layout (row 114) and App (row 115) copies them the same way. Keep the copies equal to the reference until then: an
edit to a page is an edit to the window, and this check is what keeps it in step with the tables.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `pages` (file + `@embedFile`) | `pagecheck::PAGES` (`Page{String file; String xml}`, 9 pages: not auto_detect, as Zig) |
| `error.PageMismatch` | fault `PAGE_MISMATCH` |
| `escapedAttribute(a, text)` | `escaped_attribute(String) -> String` (in `tmem`) |
| `Found{page, file, at}`, `findOnce(needle)` | `Found`, `find_once(String) -> Found?` |
| test "every setting's row ... matches src/settings/table.zig" | `check_setting_rows() -> void?` |
| test "the exeFS change badge is declared in src/ui/widgets.xml" | `exefs_badge_is_declared() -> bool` |
| test "no page still has a generated-part marker" | `check_no_generated_part_markers() -> void?` |
| test "every item tracker entry has its icon in ... checklist.xml" | `check_tracker_icons() -> void?` |
| test "the Auto Detect box and button have the names and actions the window binds" | `check_auto_detect_names() -> void?` |
| test "the overlay key pickers ... never Insert or Esc" | `check_overlay_key_pickers() -> void?` |
| test "the tunic Blend Mode box ... lists cosmetics.tunic_blend_mode_labels" | `check_tunic_blend_mode_box() -> void?` |
| test "every cosmetic color option has its row ..." | `check_cosmetic_color_rows() -> void?` |

Each check prints what doesn't match to stderr (as Zig's `std.debug.print`), naming `src/settings/table.c3` where Zig
named table.zig, and returns `PAGE_MISMATCH`. Key names are `table::KEY_NAMES` and `ColorOptionKey.toml_key` (the Zig
tag names).

## Parity with Zig

On the unchanged pages both Zig's tests (`zig test` over the frozen sources) and the C3 checks pass. Two rounds of
page edits (a tracker icon renamed, a game color changed, a stray `<!--@@...@@-->` marker, an overlay picker's action
renamed, the Auto Detect list renamed, then an exeFS badge removed and the blend modes reordered) failed the same checks
on both sides, with the same messages: 5 of 8, then 7 of 8.
