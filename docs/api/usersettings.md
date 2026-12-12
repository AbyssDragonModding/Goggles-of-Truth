# goggles::settings::usersettings (row 95): src/settings/usersettings.zig -> src/settings/usersettings.c3

The window's `user_settings.toml` (next to the program): settings, paths and window options, plus the one-time
take-over of the pre-0.5.0 `~/.ootr_remake.json`. Notes for testseed (applyOverrides), cli, the window (App), and
custompresets.

`import goggles::settings::usersettings;`

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `file_name` | `FILE_NAME` |
| `default_theme` | `DEFAULT_THEME` |
| `Paths{}` (fields `game, output, longshot, emulator, emulator_game`) | `Paths` (same fields; a zeroed `Paths` / `{}` is Zig's `.{}`) |
| `App{}` (`theme, bottom_frame_collapsed, cosmetics`) | `App` (same fields); **start from `usersettings::DEFAULT_APP`**, not a zeroed App (theme "" and blend mode Multiply) |
| `Loaded` (`settings, paths, app, messages`) | `Loaded` (`String[] messages`) |
| `path(alloc, env)` | `path(Allocator, ProgramEnvironment*) -> String` |
| `applyOverrides(alloc, base, entries, &warnings, prefix)` | `apply_overrides(Allocator, Settings base, toml::Entry[], List{String}* warnings, String prefix) -> Settings` |
| `load(alloc, env) !Loaded` | `load(Allocator, ProgramEnvironment*) -> Loaded` (cannot fail) |
| `dumps(alloc, &st, paths, app)` | `dumps(Allocator, Settings*, Paths, App) -> String` |
| `save(alloc, env, &st, paths, app) !?[]const u8` | `save(ProgramEnvironment*, Settings*, Paths, App) -> void?` (see below) |
| (the old file's name, inline in Zig) | `OLD_JSON_FILE_NAME` (".ootr_remake.json", in the home folder) |

Memory: like Zig's arena use, `load`, `apply_overrides` and `dumps` free nothing piecewise; strings point into the
file's text or the given allocator. Pass an arena that lives as long as the settings, or `tmem` inside your `@pool`
(don't open an inner `@pool` between `load` and the use of its result). `warnings` grows with its own allocator
(`warnings.init(tmem)`), the warning texts come from `allocator`. `save` uses its own `@pool`.

## Differences from Zig

- **None in the file or the log.** The bytes written and the log lines match the Zig reference for 53 varied files
  (`test/settings/usersettings_zig_values.c3`, made by a throwaway Zig program running the reference's own
  usersettings.zig; harness `usersettings-parity-harness.zig` in the side-session notes folder): no file, empty, broken
  TOML (line numbers), a folder named user_settings.toml, CRLF, BOM, invalid UTF-8, escapes and control characters in
  paths, wrong value types, unknown / renamed / retired / merged settings, out-of-range and odd numbers (floats, inf,
  hex, i64 limits), list settings, duplicate tables and keys, a 0.8.1-era file with `auto_update`, and 22 cases with an old JSON
  file (valid, odd values, and every kind of JSON Zig refuses). Each preset's file, test-plan overrides on Expert, and
  the read-back (every written file loads to the same file with no message) match too.
- `save` gives back the fs fault (`fs::NOT_FOUND`, ...) instead of Zig's text of the fault's name (null = saved),
  which the window only turned back into the error (`errorFromName`). Callers: `if (catch failure = usersettings::save(...))`.
- `load` and `save` take no `fs` (C3 has no `Fs` value) and `save` no allocator.
- The old JSON is read by a private strict reader with Zig's std.json acceptance rules (same as settings'
  `from_string` reader, which is private to settings.c3 and returns setting inputs, so it couldn't be shared). It is
  recursive: a file nested tens of thousands of levels deep would overflow the stack, where Zig's reader is not
  recursive. No real ~/.ootr_remake.json is like that.
- Decimal numbers in warnings print as Zig's `{d}` through `longshot::append_zig_float` (goggles::platform::longshot),
  plus "inf" / "-inf" for numbers too big for a double.

## Gotchas

- Name collision: inside this module `settings::` is goggles::settings::settings; the test module is
  `goggles::tests::settings::usersettings` and the values `...::usersettings_zig_values`.
- A read failure's log line names the fault as Zig's `@errorName` did ("NotFound", "AccessDenied", "IoFailed", ...).
