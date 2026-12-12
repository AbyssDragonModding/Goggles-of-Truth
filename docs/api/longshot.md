# goggles::platform::longshot (row 23, src/platform/longshot.zig): notes for modsfolders, saves, launcher, overlayinstall, manager, generator, testseed, engine

Files: `src/platform/longshot.c3` (builds, mods folders, manifests, profiles, seed switching) and
`src/platform/longshot_json.c3` (same module: the JSON reader and writer, Zig's std.json). `import goggles::platform::longshot;`

## Memory
As in Zig (arena use): functions returning lists or text allocate everything with the `allocator` given and free
nothing piecewise. Pass `tmem` inside a `@pool()`, or an arena. JSON values from `read_json` / `parse_json` hold
pointers into that allocator. Functions returning only a bool or nothing take **no allocator** (scratch memory inside).
The texts `mod_id_of`, `mod_manifest_toml`, `legacy_mod_manifest_text`, `json_indented_text` are single allocations a
caller may free with `.free(allocator)`.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `mod_prefix`, `seed_prefixes`, `off_prefixes` | `longshot::MOD_PREFIX`, `SEED_PREFIXES`, `OFF_PREFIXES` |
| `isSeedName` / `isSwitchedOff` | `is_seed_name` / `is_switched_off` |
| `Build{name, folder, nup, default}`, `.mods(a)` | `GameBuild{name, folder, nup, is_default}`, `.mods_folder(allocator)` |
| `launcherDirs(a, env)` | `launcher_dirs(allocator, &environment) -> String[]` |
| `readJson(a, env, path) ?std.json.Value` | `read_json(allocator, path) -> JsonValue?` (fault `NOT_JSON`: unreadable or not JSON) |
| `jsonString(obj, key) ?[]const u8` | `json_string(JsonObject*, key) -> String?` (fault `JSON_FIELD_MISSING`; also when not a string) |
| `isGameFolder(a, env, folder)` | `is_game_folder(folder)` |
| `findBuilds(a, env)` | `find_builds(allocator, &environment) -> GameBuild[]` |
| `launcherNup(a, env)` | `launcher_nup(allocator, &environment) -> String` |
| `gameVersion(a, env, folder)` | `game_version(allocator, folder) -> String` |
| `VersionKey`, `versionKey(v) ?VersionKey`, `VersionKey.less` | `VersionKey`, `version_key(v) -> VersionKey?` (fault `NO_NEWER_BUILD`), `key.less(other)` |
| `naturalLess({}, a, b)` (private) | `natural_less(a, b)` (public, for tests) |
| `isModsFolder(a, env, path)` | `is_mods_folder(path)` |
| `newerBuild(a, env, out) !?Build` | `newer_build(allocator, &environment, mods_folder) -> GameBuild?` (fault `NO_NEWER_BUILD` = Zig null) |
| `mod_manifest_file`, `legacy_mod_manifest_file`, `mod_manifest_files` | `MOD_MANIFEST_FILE`, `LEGACY_MOD_MANIFEST_FILE`, `MOD_MANIFEST_FILES` |
| `modIdOf(a, name)` | `mod_id_of(allocator, name) -> String` |
| `modManifestToml(a, name, exefs)` | `mod_manifest_toml(allocator, name, patches_game_code) -> String` |
| `legacyModManifestText(a, name)` | `legacy_mod_manifest_text(allocator, name) -> String` |
| `writeModManifestIfMissing(a, env, folder, name) !void` | `write_mod_manifest_if_missing(folder, name) -> void?` (fs faults) |
| `switchModOnInProfile(a, env, profile, folder, id) !bool` | `switch_mod_on_in_profile(profile, folder, id) -> bool?` (fs faults on write) |
| `Renamed{old, new}` | `RenamedSeed{old_name, new_name}` |
| `switchOffOtherSeeds(a, env, dir, keep)` | `switch_off_other_seeds(allocator, dir, keep) -> RenamedSeed[]` |
| `activeSeeds(a, env, dir, keep)` | `active_seeds(allocator, dir, keep) -> String[]` |
| `ModClash{mod, shared_files, replaces_texts}` | `ModClash{mod_folder_name, shared_files (usz), replaces_texts}` |
| `modsReplacingSeedFiles(a, env, dir, seed)` | `mods_replacing_seed_files(allocator, dir, seed) -> ModClash[]` |

`env` is passed only where Zig used more than `env.fs` (launcher_dirs, find_builds, launcher_nup, newer_build).

## JSON (Zig std.json.Value -> JsonValue)
- `JsonValue{ JsonKind kind; union { bool boolean; long integer; double float_number; String string; JsonArray* array; JsonObject* object; } }`,
  `JsonKind { NULL, BOOL, INTEGER, FLOAT, NUMBER_STRING, STRING, ARRAY, OBJECT }`. Zig `v == .object` -> `v.kind == OBJECT`,
  `v.object` -> `v.object` (a pointer), `v.string` / `v.bool` -> `v.string` / `v.boolean`.
- `JsonObject`: fields in file order. `obj.get(name) -> JsonValue?` (JSON_FIELD_MISSING), `obj.get_ref(name)` (Zig `getPtr`),
  `obj.put(name, value)` (keeps a field's place; the name isn't copied), `obj.len()`, `foreach (member : obj.members)`.
- `JsonArray`: `arr.len()`, `(*arr)[i]`, `arr.push(v)`, `foreach (v : arr.items)`.
- Build values: `json_null()`, `json_bool(b)`, `json_integer(n)`, `json_text(s)`, `json_empty_array(a)`, `json_empty_object(a)`.
- `parse_json(allocator, text) -> JsonValue?`; `json_indented_text(allocator, value)` = `Stringify.valueAlloc(.., .indent_2)`;
  `append_json_indented(&dstring, value)`; `append_json_string(&dstring, text)` = `std.json.fmt(text, .{})` / `encodeJsonString`;
  `append_zig_float(&dstring, double)` = Zig's `{}` for an f64.
- Reads exactly what Zig's reader reads: strict RFC 8259 (no comments, trailing commas, BOM, trailing text), strict UTF-8,
  paired surrogate escapes only, **duplicate field names refused** (Zig's default). Integers stay integers; too big ->
  NUMBER_STRING (written back as written); floats that overflow ("1e400") -> NUMBER_STRING.
- Parity: `test/platform/longshot_json_test.c3` has 70 inputs whose accept/refuse and indent_2 text came from Zig 0.17.1
  (std.json), floats included; `test/platform/longshot_test.c3` compares profile.json rewrites byte for byte with the Zig
  steps' output. Harness: `longshot-json-parity-harness.zig` in the session notes folder.

## Differences from Zig
- `find_builds` sorts folder names with a stable insertion sort (Zig: std.mem.sort, also stable): same order, ties included.
- Floats are written via `snprintf("%.*e")` + `strtod` (shortest correctly rounded digits that read back), then laid
  out as Zig's `{}`. Same as Zig's Ryu on every case tried; in theory a value whose shortest form isn't the correctly
  rounded one of that length could differ in the last digit. Floats never occur in Longshot's own files.
- Running out of memory panics (C3 allocators) instead of `error.OutOfMemory`, so list functions return plain slices.
- JSON reading keeps open arrays/objects on a list, as Zig does (no recursion); writing recurses, as Zig's Stringify does.

## Gotchas
- `DString.str_view()` is not an owned string: freeing it corrupts the heap (a test hung on it). Return
  `dstring.copy_str(allocator)` when the caller owns the text.
- `c3c test --test-filter longshot` runs just these tests; the runner itself takes `--test-filter` too.
