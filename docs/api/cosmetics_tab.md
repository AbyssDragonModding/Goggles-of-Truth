# goggles::ui::cosmetics_tab (row 117): src/ui/CosmeticsTab.zig -> src/ui/cosmetics_tab.c3

The Cosmetics tab: a colour picker per colour option (settings/cosmetics), the hex code beside each one that isn't
the game's own, Randomize / Game Color buttons per option, per row and for all, and the tunic blend mode drop-down.
Colours are kept apart from the settings (they never change a placement) and saved to user_settings.toml half a
second after the last change, or when the window closes. Resting the cursor on a tunic swatch, or opening its colour
picker, shows the tunic preview (goggles::ui::tunic_preview_popup). Every widget is in the window XML.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Message` (union) | `CosmeticsMessage { kind, key, color, row_index, blend_mode }`, `CosmeticsMessageKind` |
| `init(gpa, window, root)` | `CosmeticsTab.init(&self, alloc::Allocator, Window, Widget root) -> void?` |
| `bindActions(app, saved_cosmetics)` | `bind_actions(App*, Cosmetics saved_cosmetics)` |
| `saveBeforeClosing`, `update(app, message)` | `save_before_closing(App*)`, `update(App*, CosmeticsMessage)` |
| `deinit` | `free` |
| `hoveredTunicOption` | `find_hovered_tunic_option() -> ColorOptionKey?` (the name `hovered_tunic_option` is a field) |
| `followTunicSwatchHover`, `followTunicColorPicker`, `startLivePreview`, `showLivePreviewOfChange` | same names in snake_case |
| `windowRandomSource(app)` | `window_random_source() -> Xoshiro256` (seeded from `random::entropy`, as Zig's from the OS) |
| `showAll`, `showTunicBlendMode`, `showColorOption`, `showColorCode` | same names in snake_case |
| `unitColor`, `rgbFromUnitColor`, `unitToByte` | `unit_color(Rgb) -> float[4]`, `rgb_from_unit_color`, `unit_to_byte` |
| `on…` handlers | `on_…` handlers (private) |

New in C3, the pure parts (Elm "update"; tested without a window):

- `update_colors(Cosmetics*, CosmeticsMessage, Xoshiro256*) -> bool`: update's model part (true when a colour or
  the blend mode changed, so the tab shows it and starts the save timer).
- `SaveTimer { colors_unsaved, quiet_ticks }` with `mark_changed()` and `tick() -> bool` (true on the tick that should
  save: `SAVE_DELAY_TICKS` quiet ticks after the last change).
- `color_code_text(alloc, Cosmetics*, key)`: the code beside a swatch ("" for the game's own colour).
- `option_of_action(action, prefix) -> ColorOptionKey?`, `row_of_action(action, prefix) -> usz?`: the action names'
  parts (`RANDOMIZE_ACTION_PREFIX` …).
- `is_tunic_option(key)`.

## Differences from Zig

- None in behaviour. The random source is C3's Xoshiro256 seeded like Zig's DefaultPrng (core/rng), so a given seed
  picks the same colours.

## Tests

`test/ui/cosmetics_tab_test.c3` with `test/ui/cosmetics_tab_zig_values.c3`: unit_to_byte for every byte value, the
float just below it and the half-way points, plus odd floats (negatives, infinities, NaN); every game colour and its
code; a fixed sequence of every message under four seeds with the colours after each step, the codes and the saved
cosmetics.toml; the save timer over a fixed tick/change pattern; the action names. All made by a throwaway Zig
program from the frozen reference (`tabs-parity-harness.zig` in the side-session notes folder, mode `cosmetics`).
Plus hand tests: a picked colour equal to the shown one changes nothing, Reset All keeps the blend mode, the save
delay. `message_sequence` and `SEEDS` are public so the popup's test reuses them.
