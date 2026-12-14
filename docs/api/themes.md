# goggles::ui::themes (row 108): src/ui/themes.zig -> src/ui/themes.c3

The window's themes: the randomizer's own (Raven's glass dark look with the Kokiri green accent and the night-sky
wallpaper, `ui/wallpaper`) and Raven's built-in looks, picked on General Settings and kept in user_settings.toml
(`[app] theme`). The first module that imports `raven` (the C3 bindings in `vendor/raven.c3l`).

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Theme { value, label, look, is_randomizer_theme = false }` | `themes::Theme { String value; ZString label; Look look; bool is_randomizer_theme; }` (name clashes with `raven::Theme`: write `themes::Theme` where both are imported) |
| `default_value` | `themes::DEFAULT_VALUE` |
| `themes` | `themes::THEMES` (17 entries, same order, values, labels and looks) |
| `theme_labels`, `theme_values` | `themes::THEME_LABELS` (`ZString[17]`), `themes::THEME_VALUES` (`String[17]`), built at compile time from `THEMES` |
| `indexOfTheme(value) ?usize` | `themes::index_of_theme(String) -> usz?` (`NOT_FOUND`); exact bytes like `std.mem.eql` |
| `r.Color` | `themes::Color { float r, g, b, a; }` and `themes::rgba(r, g, b, a)` (the C3 bindings have no colour struct) |
| `CodeColors { heading, muted, success, danger, placeholder }` | `themes::CodeColors` (same fields, `Color`) |
| `codeColors()` | `themes::code_colors()`; starts as `themes::RANDOMIZER_CODE_COLORS` |
| `applyTheme(theme, ?r.Texture)` | `themes::apply_theme(Theme, Id wallpaper)`: `raven::INVALID_ID` for no wallpaper (Zig null; `optId` gives the same id) |

## Differences from Zig

- None in behaviour. Raven calls map one to one: `r.lookSet` -> `raven::look_set`, `themeSetAccent`, `themeSetWallpaper`,
  `themeSetStyleColor` (C3 takes the four floats), `themeSetStyleMetric`, `themeGetColor` (C3 fills four floats; wrapped
  in a private `theme_color`), `themeGetMetric`, `themeIsDark` (`CInt`, compared with 0).
- Colours are f32 literals (`0.961f`...): the same floats Zig's comptime literals round to.
- `current_code_colors` is a module global, as in Zig (set by `apply_theme` on the UI thread only).

## Tests

`test/ui/themes_test.c3`: the table against a copy of the Zig one, `THEME_LABELS`/`THEME_VALUES` index for index,
`index_of_theme` (exact match only), the starting code colours. Zig has no tests for this file. `apply_theme` needs a
Raven window and is not called by the tests (they ran without raven.dll next to the test program).

## Gotchas

- A `const` initialised by a macro must not declare runtime variables ("Macros with declarations may not be used
  outside of functions"): build the array with a compile-time `var $list` and `+++`, indexing with `$for` (a
  `$foreach` over a const array of structs is refused as a "complex expression").
