# goggles::generator::npc_tables (row 82, src/generator/npc_tables.zig)

`import goggles::generator::npc_tables;` The data npcrewards works from: the gift scenes' display actors and the
reward lines to rewrite. Tests: `test/generator/npcrewards_test.c3` (`the_tables_are_zigs_bytes`).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `display: [_]Display` | `const Display[15] DISPLAY` (`npcrewards::Display`) |
| `lines: [_]Line` | `const Line[24] LINES` (`npcrewards::Line`) |

Same rows in the same order. In `Line.new` the byte 0x01 stands for the highlighted item name. The fragments are the
game's raw UTF-8 text with its tags (`\x0e...`), zero bytes included, so they are compared and appended as bytes,
never passed through a C format string.

## Differences from Zig

- None: every field of every row, decoded from the Zig source's string literals, is pinned by length and FNV-1a.
