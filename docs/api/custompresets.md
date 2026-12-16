# goggles::settings::custompresets (row 100): src/settings/custompresets.zig -> src/settings/custompresets.c3

The player's saved presets: `custom_presets.toml` next to the program (beside user_settings.toml), each preset a name
and a settings string. Notes for the window's preset drop-down and Save/Delete Preset buttons.

`import goggles::settings::custompresets;`

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `file_name`, `max_name_length` | `FILE_NAME`, `MAX_NAME_LENGTH` (`sz`, bytes) |
| `CustomPresetError` (`OutOfMemory`, `InvalidPresetName`) | excuse `INVALID_PRESET_NAME` (allocators don't fail in C3) |
| `CustomPreset{name, settings_string}` | `CustomPreset { String name; String settings_string; }` (owned by the list's allocator) |
| `CustomPresetList.init(alloc)` / `.deinit()` | `CustomPresetList list; list.init(allocator);` / `list.free()` |
| `list.presets.items` | `list.presets` (`List{CustomPreset}`: `foreach`, `list.presets[i]`, `.len()`) |
| `indexOfName(name) ?usize` | `index_of_name(name) -> sz?` (fault `NO_PRESET_NAMED` = Zig null; exact byte compare) |
| `savePreset(name, string) !usize` | `save_preset(name, string) -> sz?` (`INVALID_PRESET_NAME`; copies both texts) |
| `removePreset(index)` | `remove_preset(sz index)` |
| `validatePresetName(name)` | `validate_preset_name(name) -> void?` (`INVALID_PRESET_NAME`) |
| `path(alloc, env)` | `path(Allocator, ProgramEnvironment*) -> String` |
| `load(alloc, msg_alloc, env, &messages)` | `load(Allocator, Allocator message_allocator, ProgramEnvironment*, List{String}* messages) -> CustomPresetList` |
| `dumps(alloc, &list)` | `dumps(Allocator, CustomPresetList*) -> String` |
| `save(alloc, env, &list) ?[]const u8` | `save(Allocator, ProgramEnvironment*, CustomPresetList*) -> String`: **"" = saved** (Zig null), else Zig's error name ("NotFound", "AccessDenied", "AlreadyExists", "IoFailed", "OutOfMemory") copied with the allocator |

Memory: `load` returns a list owned by `allocator` (free it with `list.free()`); its scratch (path, file, parsed TOML,
settings checks) goes into a `DynamicArenaAllocator` over `allocator` that is freed before it returns, as Zig's arena
was. It opens no `@pool`, so passing `tmem` for the list or the messages is safe. Messages are allocated with
`message_allocator`; the `messages` list grows with its own allocator (init it first). `save` uses a `@pool` for its
scratch.

## Parity

- `test/settings/custompresets_test.c3`: the two Zig tests, plus `custompresets_zig_values.c3` printed by a throwaway
  Zig program running the reference's own custompresets.zig (harness: `custompresets-parity-harness.zig` in the
  side-session notes folder; run `zig test harness.zig` next to a copy of the reference's `src/`):
  - 24 names checked (built-in names in any case, "Custom", `|`, control characters, 40/41 bytes, UTF-8, quotes);
  - 8 save/remove sequences: every returned index or refusal, the list left, and the file text (`dumps`, and the file
    `save` writes, byte for byte);
  - 25 files loaded (no file, a folder of that name, empty, bad TOML, no table, mismatched/non-string/non-array
    entries, unreadable settings strings, refused and duplicate names, escapes and literal strings, a settings string
    with whitespace around it, a BOM, CRLF lines, duplicate keys and tables): the presets, every message and the text
    written back are the same;
  - every file Zig wrote loads back here and writes the same bytes again; a save into a missing folder gives
    "NotFound" in both.

## Differences from Zig

None in the files or messages. Form only: no OutOfMemory, null results are a fault (`index_of_name`) or "" (`save`).
