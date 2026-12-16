# goggles::ui::tunic_preview_popup (row 121): src/ui/TunicPreviewPopup.zig -> src/ui/tunic_preview_popup.c3

The picture of a tunic texture that the Cosmetics tab shows beside a tunic colour: under its swatch while the cursor
rests on it, or beside the colour picker while one is open. It reads the game's tunic textures once, on a thread of
its own (`Loader`), and shows the texture blended with the chosen colours (generator::tunic_preview) as the seed
will get it. The popup's content is widgets.xml's `<TunicPreviewPopup/>`. Imports `raven`, `goggles::ui::app`,
`goggles::generator::tunic_preview`, `goggles::settings::cosmetics`.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `init(gpa, window) error{PopupNotMade}!TunicPreviewPopup` | `TunicPreviewPopup.init(&self, alloc::Allocator, Window) -> void?` (fault `POPUP_NOT_MADE`) |
| `deinit` | `free` (waits for a running load; safe to call twice) |
| `Shown`, `Shown.ofOption(option) ?Shown` | `Shown`, `shown_of_option(ColorOptionKey) -> Shown?` (fault `NOT_A_TUNIC_COLOR`) |
| `ensureLoading(fs, game_path)` | `ensure_loading(String game_path)` (no `Fs`: C3's `PreviewPictures.load` takes the path) |
| `pollLoader() bool`, `dropPictures` | `poll_loader() -> bool`, `drop_pictures` |
| `openUnderSwatch`, `openBesidePicker`, `close` | `open_under_swatch`, `open_beside_picker`, `close` |
| `otherPopup() ?r.Widget`, `anotherPopupIsOpen` | `other_popup() -> Widget` (`raven::INVALID_ID` = null), `another_popup_is_open` |
| `showContent`, `blendedTexture`, `destroyTexture`, `onClosed` | `show_content`, `blended_texture`, `destroy_texture`, `on_closed` |
| `statusText(self, shows_picture)` | `status_text(bool is_loading, bool has_load_failure, fault load_failure, bool shows_picture)` (pure) |
| `load_failure: ?LoadError` | `bool has_load_failure` + `fault load_failure` |
| `texture: ?r.Texture` | `Texture texture` (`raven::INVALID_ID` = none) |
| `pictures: ?PreviewPictures` | `PreviewPictures* pictures` (the loader's, allocated with `mem`; null = none) |

New in C3, the pure parts (Elm "update"/"view" without Raven, so tested without a window):

- `popup_y_under_swatch(swatch_y, swatch_height, popup_height, window_height)`: openUnderSwatch's place (below the
  swatch, else above when it fits there).
- `popup_x_beside_picker(picker_x, picker_width, popup_width, window_width)`: openBesidePicker's place (right, else
  left).
- `placing_size(desired_width, desired_height) -> float[2]`: popupSize's size before the popup has been laid out.
- `title_text(alloc, Shown, TunicBlendMode)`: "<texture>: <part> (<blend mode>)".

## Differences from Zig

- The loader thread sets up its own scratch memory (`@pool_init`): C3 makes `tmem` only on the main thread, and
  reading the game uses it.
- `PreviewPictures` can't be copied, so the popup keeps the loader's heap copy instead of a value.
- `drop_pictures` frees the game path only when it owns one and leaves a null String (Zig set `""`, whose free is a
  no-op there): the window's closing frees the popup twice (save_before_closing and free, as Zig's
  saveBeforeClosing and deinit), and another game after a failed one drops again. Freeing a literal there corrupted
  the heap (the window hung or aborted on closing).
- A failed thread start leaves the popup without pictures and without a failure (Zig: the same, `catch return`).
- As in Zig, a swatch so low in the window that the popup fits neither under nor over it gets a popup Raven pushes
  back inside the window, under the cursor, so the preview closes and opens again; scrolled higher it stays.

## Tests

`test/ui/tunic_preview_popup_test.c3` with `test/ui/tunic_preview_popup_zig_values.c3`: every colour option's tile
and title in each blend mode, 126 placement cases, 6 sizes and 16 status lines; with the game's romfs (the path in
the test; skipped when missing) the load through the popup's own thread (a missing game first), then the blended
picture hashes of four seeded colour sets (the Cosmetics tab's message sequence) in every blend mode and the game's
own colours. All made by a throwaway Zig program from the frozen reference (`tabs-parity-harness.zig` in the
side-session notes folder, mode `popup`). The tests never call Raven (the test binary runs without raven.dll): they
end with `drop_pictures`, not `free`, which also destroys the texture.
