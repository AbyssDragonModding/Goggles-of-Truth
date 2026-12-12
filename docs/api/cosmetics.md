# goggles::settings::cosmetics (row 72): src/settings/cosmetics.zig -> src/settings/cosmetics.c3

Colors and looks, kept apart from the settings (never in the settings string, the seed's random stream or
`logic_version`). Written to each seed's `cosmetics.toml` and to user_settings.toml's [cosmetics] table.
Notes for usersettings, the generator's navi_colors / tunic_colors / hud_colors, CosmeticsTab and the rebuild code.

`import goggles::settings::cosmetics;`

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `file_name_in_seed_folder`, `game_default_text`, `tunic_blend_mode_key` | `FILE_NAME_IN_SEED_FOLDER`, `GAME_DEFAULT_TEXT`, `TUNIC_BLEND_MODE_KEY` |
| `HexCodeText` (FixedString(7)), `.slice()` | `HexCodeText { char[7] bytes; }`, `.text()` (points into the value: keep it in a variable first) |
| `Rgb{red, green, blue}` | `Rgb { char red, green, blue; }` |
| `Rgb.parseHexCode(text) ?Rgb` | `cosmetics::parse_hex_code(text) -> Rgb?` (`NOT_A_HEX_CODE`) |
| `color.hexCode()`, `.toUnitFloats()`, `.eql(other)` | `color.hex_code()`, `.to_unit_floats() -> float[3]`, `.equals(other)` |
| `ColorOptionKey.navi_glow` ... | `ColorOptionKey.NAVI_GLOW` ...; `key.toml_key` is Zig's `@tagName` ("navi_glow") |
| `std.meta.stringToEnum(ColorOptionKey, s)` | `cosmetics::color_option_key_named(s) -> ColorOptionKey?` (`UNKNOWN_KEY`) |
| `color_option_count` | `COLOR_OPTION_COUNT` (= `ColorOptionKey::len`, 16) |
| `color_row_specs`, `ColorRowSpec` | `COLOR_ROW_SPECS`, `ColorRowSpec { String id, label, tip; }` |
| `color_option_specs`, `ColorOptionSpec` | `COLOR_OPTION_SPECS`, `ColorOptionSpec` (same fields; `row_id` "" = Zig null) |
| `colorRowIndex(id) ?usize` | `color_row_index(id) -> usz?` (`NO_SUCH_ROW`) |
| `isInRow(key, row_index)` | `is_in_row(key, row_index)` |
| `colorOptionSpec(key) *const` | `color_option_spec(key) -> ColorOptionSpec*` |
| `TunicBlendMode.multiply/overlay/hue` | `TunicBlendMode.MULTIPLY/OVERLAY/HUE`; `mode.toml_key` = the name in TOML |
| `std.meta.stringToEnum(TunicBlendMode, s)` | `tunic_blend_mode_named(s) -> TunicBlendMode?` (`UNKNOWN_KEY`) |
| `tunic_blend_mode_labels` | `TUNIC_BLEND_MODE_LABELS` |
| `Cosmetics{}` | `cosmetics::GAME_DEFAULTS` (**not** a zeroed `Cosmetics`: zero = blend mode MULTIPLY) |
| `cosmetics.chosen_colors[i]: ?Rgb` | `chosen_colors[i]: ChosenColor { bool is_chosen; Rgb color; }` |
| `resetAllColors`, `resetToGameColor`, `chooseColor` | `reset_all_colors()`, `reset_to_game_color(key)`, `choose_color(key, color)` |
| `chosenColor(key) ?Rgb` | `chosen_color(key) -> Rgb?` (`KEEPS_GAME_COLOR`) |
| `shownColor`, `keepsEveryGameColor` | `shown_color`, `keeps_every_game_color` |
| `changesNaviColors/HudColors/TunicColors` | `changes_navi_colors/changes_hud_colors/changes_tunic_colors` |
| `randomizeColor(key, random: std.Random)` | `randomize_color(key, Xoshiro256* random)` (goggles::core::rng; three `float32()` draws) |
| `std.meta.eql(a, b)` | `a.equals(&b)` |
| `rgbFromHsv`, `unitRgbFromHsv`, `hsvFromUnitRgb`, `Hsv` | `rgb_from_hsv`, `unit_rgb_from_hsv -> float[3]`, `hsv_from_unit_rgb`, `Hsv` (all f32) |
| `writeTomlTable(&out, alloc, &c)` | `write_toml_table(DString* out, Cosmetics* c)` (the DString's own allocator) |
| `readTomlEntries(alloc, entries, &warnings, prefix)` | `read_toml_entries(Allocator, toml::Entry[], List{String}* warnings, String prefix) -> Cosmetics` |
| `seedFolderFileText(alloc, &c) ![]const u8` | `seed_folder_file_text(Allocator, Cosmetics*) -> String` |
| `readSeedFolderFile(alloc, fs, folder, &warnings)` | `read_seed_folder_file(Allocator, String folder, List{String}* warnings) -> Cosmetics` (no `fs`) |

Warnings: the text is allocated with the `allocator` argument, the list grows with its own allocator (init it, e.g.
`warnings.init(tmem)`). `read_seed_folder_file` allocates the path, file and parsed document with `allocator` too and
frees nothing (like Zig's arena use): pass `tmem` inside your own `@pool`, and don't open an inner `@pool` between the
call and the use of its warnings.

## Parity

- `test/settings/cosmetics_test.c3`: the six Zig tests, the compile-time table checks, and the baseline: the default
  cosmetics write exactly the `cosmetics.toml` of all 75 baseline seeds (same bytes in each; embedded in the test).
- `test/settings/cosmetics_zig_values.c3` was printed by a throwaway Zig program running the reference's own
  cosmetics.zig (harness: `cosmetics-parity-harness.zig` in the side-session notes folder; Debug and ReleaseFast give
  the same file): 41 hex code texts, 384 HSV->RGB inputs and 517 RGB->HSV inputs compared as float bits, 4 seeds x 40
  randomized colors, 10 [cosmetics] tables read and written back (warnings included), and 6 seed folders (no file,
  bad TOML, no [cosmetics] table, a bad value, a folder named cosmetics.toml, an empty file). All match.

## Differences from Zig

- None in output. Form only: `?Rgb` is `ChosenColor`, row id null is "", defaults come from `GAME_DEFAULTS`, enum
  values are UPPER_CASE with the Zig tag name in `toml_key`, the compile-time order/row checks are a test (the length
  checks stay `$assert`s).
- `parse_hex_code` re-creates Zig's `parseInt(u8, pair, 16)` per pair, odd cases included: "+F" reads as 0x0F and
  "-0" as 0 ("#+F-0+a" is a color in both), '_' is refused.
- Zig's float `@mod` is re-created (`float_mod_like_zig`: fmod, plus the divisor and fmod again for a negative
  dividend), so a hue like -1e-9 wraps to 0, never 360.
- The read-failure warning names the fault as Zig's `@errorName` did ("NotFound", "AccessDenied", "IoFailed", ...).
- `toml::parse` can't run out of memory in C3, so Zig's OutOfMemory pass-through is gone.

## Gotchas

- In C3 `float x * 360.0` is a **double** expression: every f32 literal needs the `f` suffix to keep Zig's f32 math.
- Enum associated values in 0.8.6: `enum E : char (String name) { A { "a" }, }`; count `E::len`, all `E::values`,
  `E::from_ordinal(i)`. `runtime::@enum_lookup` exists but isn't reachable without the module prefix.
- `@local` is ignored on methods (warning): module-private helpers are plain functions.
