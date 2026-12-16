# goggles::ui::search_picker (row 113): src/ui/SearchPicker.zig -> src/ui/search_picker.c3

A drop-down whose list you can search: the SearchPicker widget of widgets.xml (a field with the chosen row and a ▾) and
the one shared `Popup` every picker opens (widgets.xml's SearchPopup: a search field over a virtual list, flipped above
the field when there is no room under it). Imports `raven` and `goggles::ui::themes` (the placeholder colour).

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `SearchPicker.init(gpa, face, label, placeholder, ?none_label, editable)` | `SearchPicker.init(&self, Allocator, Widget face, Label label, ZString placeholder, ZString none_label, bool editable)`; `none_label` null = no "none" row |
| `bind(popup, context, ?on_change)` | `bind(&self, Popup*, void* context, PickerChangedCallback on_change)`; `PickerChangedCallback = fn void(void* context)`, may be null |
| `deinit` | `free` |
| `setItems(labels, values)` | `set_items(ZString[] labels, String[] values)` (the strings stay the caller's) |
| `clear`, `pick(?index)`, `select(value) bool`, `refreshColors` | `clear`, `pick(usz)` (`NOTHING_CHOSEN` = null), `select(String) bool`, `refresh_colors` |
| `selected() ?[]const u8` | `selected() -> String?` (fault `NOTHING_PICKED`) |
| `chosenIndex() ?usize` | `chosen_index() -> usz` (`NOTHING_CHOSEN` = null) |
| `typedText()` | `typed_text()` (trimmed of spaces and tabs) |
| `chosen: ?usize`, `typed: []u8` | `usz chosen` (`NOTHING_CHOSEN`), `DString typed` (owned) |
| `none_row` | `NONE_ROW` (`usz::max`, also the value of `NOTHING_CHOSEN`; they never meet: `chosen` is never compared as a row) |
| `popup_gap`, `popup_usual_height` | `POPUP_GAP` (2), `POPUP_USUAL_HEIGHT` (330) |
| `Popup.init(gpa, window) error{PopupNotMade}!Popup` | `Popup.init(&self, Allocator, Window) -> void?` (fault `POPUP_NOT_MADE`) |
| `Popup.bind`, `Popup.deinit` | `Popup.bind`, `Popup.free` |

New in C3, the pure parts (Elm "update"; no Raven, so tested without a window):

- `collect_visible_rows(List{usz}*, ZString[] labels, bool has_none_row, String filter)`: Zig refilter's row list.
- `row_to_select(usz[] visible, usz chosen, bool typed_is_empty, String filter) -> CInt`: its selected row.
- `row_after_arrow_key(CInt row, CInt count, bool down) -> CInt`: onKey's Up/Down.
- `enter_choice(CInt selected_row, usz row_count, bool editable, String text) -> EnterChoice` (`NOTHING`,
  `SELECTED_ROW`, `TYPED_TEXT`): onEnter.
- `popup_placement(field_y, field_height, popup_height, window_height) -> PopupPlacement { opens_above, y }`: open's
  above-or-below choice.
- `contains_ignore_case(haystack, needle)`: Zig `std.ascii.findIgnoreCase != null` (ASCII letters only).
- `SearchPicker.set_choice(usz index, String typed)` (model update), `field_view() -> FieldView { text, is_placeholder }`
  (what the field shows), `index_of_value(String) -> usz`.

## Differences from Zig

- None in behaviour. Optional indexes are `usz` sentinels; the typed text is a DString, so showing it in the field or
  the search box needs no zero-terminated copy (Zig `allocPrintSentinel` each time).
- An allocation failure while copying the typed text panics (C3) instead of keeping the old text (Zig `catch return`).
- `Popup.init` checks the found widgets' types with `get_type()` as Zig's `.as(T)` does (TEXT_INPUT, LIST_VIEW).

## Tests

`test/ui/search_picker_test.c3` with `test/ui/search_picker_zig_values.c3`: 360 refilter cases (15 filters with and
without a none row, 4 chosen rows, 3 typed texts, over 10 labels including an empty one and a non-ASCII one), 30
arrow-key, 48 Enter and 60 placement cases, all made by a throwaway Zig program running the reference's expressions
with Zig's std (harness `search_picker-parity-harness.zig` in the side-session notes folder); plus the model (pick,
typed text, field view, value lookup). Zig has no tests for this file. Nothing calls Raven.

## Gotchas

- **`raven` has its own `Allocator` struct** (Raven's allocator callbacks): a module that imports `raven` and writes
  plain `Allocator` gets Raven's, and `list.init(allocator)` fails with "You can only convert pointers to an interface".
  Write `alloc::Allocator`.
- Methods can't be `@private` (the attribute is ignored with a warning); the callbacks are private free functions.
- Raven callbacks are `fn CInt(Id, Event*, void*)` etc. with the picker/popup as `user_data`; `Widget.find` and
  `get_parent` give `raven::INVALID_ID` for none (Zig null).
