# goggles::settings::settings (row 37): src/settings/settings.zig -> src/settings/settings.c3

Setting values, the Settings struct, presets, status badges, and the settings string (`to_string` / `from_string`),
which goes into every seed's random stream and spoiler log. The table itself: docs/api/table.md. The zlib compressor:
docs/api/flate.md.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Key`, `specs`, `presets`, `key_count` | `SettingKey`, `table::SPECS`, `table::PRESETS`, `table::KEY_COUNT` (module `goggles::settings::table`) |
| `Kind` (`.boolean, .choice, .int, .list`) | `SettingKind` (`BOOLEAN, CHOICE, INT, LIST`) |
| `Option` | `SettingOption` { `value`, `label` } |
| `Value` (union: `boolean`, `choice`, `int`, `list`) | `SettingValue` { `kind`; union `boolean`, `choice`, `integer`, `list` }; build with `boolean_value`, `choice_value`, `int_value`, `list_value` |
| `Value.eql(a, b)` | `a.equals(b)` |
| `Spec` (`default`, `from_boolean: ?[2]`) | `SettingSpec` (`default_value`, `from_boolean` + `has_from_boolean`, every other field the same) |
| `spec.option(v)` / `spec.optionIndex(v)` (`?`) | `spec.option(v) -> SettingOption?` / `spec.option_index(v) -> usz?` (`VALUE_NOT_ALLOWED~`) |
| `KeyValue` / `Preset` | `SettingKeyValue` / `Preset` |
| `spec(key)` | `spec(key) -> SettingSpec*` |
| `keyByName(name)` (`?Key`) | `key_by_name(name) -> SettingKey?` (`UNKNOWN_SETTING~`) |
| `renamed`, `built_in`, `removed`, `merged` | `RENAMED`, `BUILT_IN`, `REMOVED`, `MERGED` |
| `mergedInto(name)` (`?Key`) | `merged_into(name) -> SettingKey?` (`NOT_MERGED~`) |
| `applyMerged`, `currentName`, `isRetired` | `apply_merged`, `current_name`, `is_retired` |
| `Settings.defaults()` | `settings::defaults()` |
| `get`, `set`, `flag`, `choice`, `is`, `int` | `get`, `set`, `flag`, `choice`, `is`, `integer` |
| `startingInventory`, `excluded`, `itemRestrictions`, `isExcluded` | `starting_inventory`, `excluded`, `item_restrictions`, `is_excluded` |
| `ItemRestriction`, `item_restriction_separator` | `ItemRestriction`, `ITEM_RESTRICTION_SEPARATOR` |
| `parseItemRestriction(entry)` (`?`) | `parse_item_restriction(entry) -> ItemRestriction?` (`NOT_AN_ITEM_RESTRICTION~`) |
| `formatItemRestriction(alloc, r)` | `format_item_restriction(Allocator, r) -> String` |
| `Input` (`boolean, int, string, list, other`) | `SettingInput` { `kind` (`InputKind`: `BOOLEAN, INT, STRING, LIST, OTHER`); union `boolean`, `integer`, `string`, `list` } |
| `checkInput(key, input)` (`?Value`) | `check_input(key, input) -> SettingValue?` (`VALUE_NOT_ALLOWED~`) |
| `applyLegacyScrubs(*st, input, given)` | `apply_legacy_scrubs(Settings*, input, given)` |
| `findPreset(name)` (`?*const Preset`) | `find_preset(name) -> Preset*?` (`NO_SUCH_PRESET~`) |
| `applyPreset`, `non_gameplay_keys`, `isGameplayKey` | `apply_preset`, `NON_GAMEPLAY_KEYS`, `is_gameplay_key` |
| `applyGameplaySettings`, `sameGameplaySettings` | `apply_gameplay_settings`, `same_gameplay_settings` |
| `matchingPreset(*st)` (`?[]const u8`) | `matching_preset(Settings*) -> String?` (`NO_SUCH_PRESET~` = custom) |
| `Status` (`.stable, .testing, .experimental`) | `SettingStatus` (`STABLE, TESTING, EXPERIMENTAL`) |
| `exefs_badge_widget`, `SplitStatus`, `splitStatus(buf, text)`, `badgeWidgetName` | `EXEFS_BADGE_WIDGET`, `SplitStatus`, `split_status(char[] buffer, text)`, `badge_widget_name` |
| `settingStatus(key, null)` | `setting_status(key)` |
| `settingStatus(key, value)` | `setting_option_status(key, value)` |
| `keepSettingsOutsideString(*st, *own)` | `keep_settings_outside_string(Settings*, Settings*)` |
| `toString(alloc, *st)` | `to_string(Allocator, Settings*) -> String` |
| `fromString(alloc, text)` / `StringError` | `from_string(Allocator, String) -> Settings?` (`INVALID_STRING~`) |
| `startinventory`, `randomize` re-exports | import `goggles::settings::startinventory` / `goggles::settings::randomize` directly |

## Differences from Zig

- **None in the settings string.** `to_string` reproduces every "Reported settings string" of the 75 baseline seeds
  (`test/settings/settings_test.c3`, data embedded from the manifest in `settings_baseline_data.c3`), and every
  baseline `--settings` input (Python's zlib) and reported string reads back to the same settings. A Zig harness
  importing the reference's settings.zig/randomize.zig gave identical strings, round trips, rolls, Randomize-button
  results and preset matches for 600 random combinations (lists with quotes, control characters, accents, CJK and
  astral characters), identical `from_string` results for 121 edge cases, and identical split labels/statuses for every
  setting and option; `settings_zig_parity_test.c3` pins all of it (`settings_zig_values.c3`). Harness sources: the
  shared notes folder, `settings-parity/`.
- `from_string` reads JSON with its own strict reader that accepts and rejects what `std.json.parseFromSlice(Value)`
  does (RFC 8259; duplicate names in any object are an error; strings must be valid UTF-8 without raw control
  characters or unpaired `\u` surrogates; integers that fit an i64 are INT, other numbers OTHER). Base64 is decoded as
  Zig's `url_safe_no_pad` decoder (4n+1 lengths, foreign characters and non-zero leftover bits are invalid), after
  trimming whitespace and trailing `=`.
- `to_string` on text that isn't valid UTF-8: undefined in Zig (an `unreachable` in its UTF-8 decoder); here each byte
  of a bad sequence is escaped as `\u00XX`. Valid UTF-8 (everything the table, the window and TOML give) is identical.
- `from_string` allocates the list strings with the given allocator and never frees them one by one (use `tmem` or an
  arena), as Zig's version did with its arena; the intermediate buffers are freed.
- Zig's `?T` results are C3 optionals with the faults named above (C3 has no null optional).
- Zig's comptime checks are tests (docs/api/table.md).

## Gotchas

- Compare strings with `mem::equals`, not `==`.
- In test modules, don't name a module `...::settings` or `...::randomize`: `settings::foo` then resolves to the test
  module (that's why the tests are `goggles::tests::settings::settings_test` / `randomize_test`).
- `split_status` writes into the caller's buffer and returns a slice of it; `setting_status` uses its own 512-byte
  buffer (as Zig).
