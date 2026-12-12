# goggles::ui::auto_detect_box (row 111): src/ui/AutoDetectBox.zig -> src/ui/auto_detect_box.c3

The Auto Detect box (src/ui/pages/auto_detect.xml, `$embed`ded): shown when Auto Detect finds more than one mods
folder; one row per `FoundModsFolder`, the player picks one. Imports `raven` and `goggles::platform::modsfolders`.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `auto_detect_xml` | `AUTO_DETECT_XML` (String) |
| `use_action`, `cancel_action` | `USE_ACTION`, `CANCEL_ACTION` (ZString, for App's action table) |
| `rowText(allocator, found) ![:0]const u8` | `row_text(Allocator, FoundModsFolder) -> ZString` (in the allocator; free it) |
| `show(allocator, window, found) (BoxNotMade \|\| OOM)!void` | `show(Allocator, Window, FoundModsFolder[]) -> void?` (fault `BOX_NOT_MADE`); pass `tmem` |
| `selectedRow(?Widget) ?usize` | `selected_row(Widget) -> usz?` (fault `NO_ROW_SELECTED`) |
| `close(?Widget)` | `close(Widget)` (does nothing for an invalid widget) |

A null `?r.Widget` sender is `raven::INVALID_ID` here (the functions check `is_valid()`).

## Differences from Zig

None in behaviour. The row texts were checked against the frozen Zig `rowText` on every launcher x profile x version
combination (30 rows, byte for byte); the separator is "  ·  ".
