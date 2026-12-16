# goggles::formats::toml (row 27): notes for cosmetics, usersettings, custompresets, testplan, seedchecklist, OverlaySettings, overlayinstall, launcher_window

`import goggles::formats::toml;` Zig -> C3:

- `error.Syntax` -> `toml::SYNTAX` (excuse). No OutOfMemory (C3 allocators panic), so `TomlError` is just `SYNTAX`.
- `toml.parse(alloc, text, &bad_line)` -> `toml::parse(allocator, text, &bad_line)` returning `Document?`;
  `error_line` is `sz*` (default null). Same line numbers as Zig (checked).
- MEMORY: like Zig's arena use, nothing is freed piecewise. Pass `tmem` inside your `@pool()` (or an arena).
  Don't open an inner `@pool` between parse and use. Strings point into `text` or into the allocator.
- `Value` (tagged union) -> `struct Value { ValueKind kind; union { String string; long integer; double decimal; bool boolean; Value[] array; } }`
  - `ValueKind { STRING, INT, FLOAT, BOOL, ARRAY, OTHER }`. Zig `.int`/`.float`/`.bool` fields are `integer`/`decimal`/`boolean`
    (keywords). Test kinds with `v.kind == INT`, Zig `switch (v)` -> `switch (v.kind)`.
  - Constructors (for usersettings' jsonToToml / cosmetics' literal entries): `toml::string_value(s)`, `int_value(n)`,
    `float_value(x)`, `bool_value(b)`, `array_value(items)`, const `toml::OTHER_VALUE`.
  - `asNumber() ?f64` -> `as_number()` returning `double?` (TYPE_MISMATCH when not INT/FLOAT). `if (try n = v.as_number())`.
- `Entry { String key; Value value; }`.
- `Table { String name; EntryList entries; }` (`EntryList = List{Entry}`). Zig `t.entries.items` -> `t.entries.array_view()`
  (or `foreach (entry : t.entries)`). `t.get(key)` -> `Value?` (NOT_FOUND). Zig `if (t.get("k")) |v|` -> `if (try v = t.get("k"))`.
- `Document { TableList tables; }`. `doc.table(name)` -> `Table*?` (NOT_FOUND), "" = keys before the first [table].
- Zig `[]const toml.Entry` parameters -> `toml::Entry[]`.

Parity: `test/formats/toml_test.c3` has 72 inputs whose expected dumps came from the Zig reference parser
(harness: `toml-parity-harness.zig` in this notes folder; run `zig test harness.zig` next to a copy of toml.zig and
a cosmetics.toml, it prints the C3 table on stderr). Includes the baseline cosmetics.toml (same in all 75 seeds).

Gotchas found:
- Zig's parseInt/parseFloat are re-created (private `parse_zig_integer` / `parse_zig_float`): C3's `String.to_long` takes
  "0x10" as hex with base 10, and `to_double` rejects hex floats without 'p' and huge exponents (Zig: inf / 0).
  Decimal values still come from C3's musl reader (correctly rounded, matches Zig on all cases tried); hex floats
  use a port of Zig's convertHex.
- toml.zig has no writer; the .toml files are written by cosmetics/usersettings etc. themselves.
- C3: `@private` on methods is ignored with a warning (make the struct `@private` instead); a module-level `@test`
  makes every function a test (helpers with parameters fail): put `@test` on each test fn and `@local` on helpers.
  `x""` (empty byte literal) is not allowed; use `""`.
