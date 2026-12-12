# goggles::ui::layout (row 114): src/ui/layout.zig -> src/ui/layout.c3

The window's XML: src/ui/main.xml with every page of src/ui/pages put in at its `<!--@@page name@@-->` marker, the
preset tooltip filled in, plus the status-badge looks and colour parsing. Pure (no Raven), imports
`goggles::settings::{settings, table}`. The XML files are the Zig reference's, unchanged, `$embed`ded.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `main_xml`, `widgets_xml`, `app_icon_png` | `MAIN_XML`, `WIDGETS_XML` (String), `APP_ICON_PNG` (char[]) |
| `debug_build` | `DEBUG_BUILD` (`env::COMPILER_SAFE_MODE && COMPILER_OPT_LEVEL == O0`, as launcher_flow) |
| `LayoutError` | fault `PAGE_MARKER_MISSING` (no OutOfMemory / NoSpaceLeft in C3) |
| `PageDefinition`, `page_definitions` | `PageDefinition { marker_name, xml }`, `PAGE_DEFINITIONS[11]` (test_seeds is "" unless DEBUG_BUILD) |
| `windowXml(a) LayoutError![]u8` | `window_xml(Allocator) -> String?` (caller frees; zero-terminated, so `(ZString)xml.ptr` works for Raven) |
| `status_count` | `STATUS_COUNT` (`SettingStatus::len`, 3) |
| `badgeTag(status)` | `badge_tag(SettingStatus) -> String` |
| `BadgeStyle`, `badgeStyles()` | `BadgeStyle { text, background, foreground }`, `badge_styles() -> BadgeStyle[STATUS_COUNT]` (slices of WIDGETS_XML) |
| `preset_items` (comptime array) | `preset_items() -> String[PRESET_ITEM_COUNT]` ("Custom", then `table::PRESETS` names) |
| `rgba(hex) [4]f32` | `rgba(String) -> float[4]` |
| `attribute` (private) | `attribute(String xml, usz from, String name) -> String?` (fault `NO_SUCH_ATTRIBUTE`), public for tests |

## Notes

- main.xml has no `@@preset_items@@` marker (the drop-down's items are set from code by App); Zig's replace of it was a
  no-op too, and so is C3's. Only `@@preset_tip@@` is filled.
- `rgba` reads each pair as Zig's `parseInt(u8, pair, 16) catch 0` did: "+F" is 15, "_F"/"F_"/"-1" are 0.
- Checked against the frozen Zig `windowXml` in a Debug build (with Test Seeds) and a ReleaseFast one (without): byte
  for byte identical, as are the badges, the preset items, 21 colour strings and 60 attribute lookups. The tests pin
  the length and FNV-1a hash of both with every '\r' taken out (Debug 144136 bytes, release 134169), so they hold for
  LF or CRLF checkouts; the repo keeps the XML files LF (`.gitattributes`: `*.xml -text`).
