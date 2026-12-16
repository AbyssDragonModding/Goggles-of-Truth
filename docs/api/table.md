# goggles::settings::table (row 38): src/settings/table.zig -> src/settings/table.c3

Every setting (tab, group, label, kind, options, limits, default, tooltip) and the five presets. Generated once from
the Zig file by a script (shared notes folder, `settings-parity/gen_table.py`), so every label, option, tooltip and preset value is
word for word Zig's; edit the C3 file directly from now on.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Key` (`.logic_rules`, …) | `SettingKey` (`LOGIC_RULES`, …), same order |
| `@tagName(key)` | `key.name()` (from `KEY_NAMES`, the Zig tag names) |
| `settings.key_count` | `KEY_COUNT` (80) |
| `specs` | `SPECS` (`SettingSpec[KEY_COUNT]`) |
| `presets` | `PRESETS` (`Preset[*]`: Beginner, Standard, Expert, Hell, Race) |
| a spec's `.options = &.{ ... }` | `OPTIONS_<KEY>` const arrays (private), sliced into `.options` |
| a preset's `.values = &.{ ... }` | `PRESET_VALUES_<NAME>` const arrays (private) |
| multi-line `\\` tooltips | adjacent C3 string literals joined with `\n` (no trailing newline, as in Zig) |

The types (`SettingSpec`, `SettingOption`, `SettingValue`, `Preset`, `SettingKeyValue`) live in
`goggles::settings::settings` (docs/api/settings.md).

## Differences from Zig

- C3 struct fields have no defaults: `has_own_status_badge` is written for every setting (true unless Zig says false),
  `from_boolean` becomes `from_boolean` + `has_from_boolean`, `default` is `default_value` (`default` is a keyword),
  and a value's `int` is `integer`.
- Zig's comptime checks (table in key order; every preset sets every gameplay setting, only to existing options, and
  none of the non-gameplay ones) are tests in `test/settings/settings_test.c3`.

## Gotchas

- Enum ↔ index: `key.ordinal` and `SettingKey::from_ordinal(i)` (C3 0.8.6; there is no `SettingKey.values` list:
  iterate `SPECS` and use `.key`).
