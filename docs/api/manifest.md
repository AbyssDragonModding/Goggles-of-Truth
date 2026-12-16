# goggles::core::mod_manager::manifest (row 21, src/core/mod_manager/manifest.zig): notes for manager, the window

`import goggles::core::mod_manager::manifest;` The Mod Manager's records: each mod's `mods/backups/<id>/manifest.json`
and `mods/system_manifest.json`. Both files are the Zig program's **byte for byte**: either program reads what the other
wrote, and writes it back identically.

Files: `src/core/mod_manager/manifest.c3` (the model, the two documents) and `src/core/mod_manager/manifest_json.c3`
(same module: a reader and writer doing what Zig's std.json did for these documents).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `mods_folder_name`, `backups_folder_name`, ..., `romfs_folder_name` | `MODS_FOLDER_NAME`, `BACKUPS_FOLDER_NAME`, `CACHE_FOLDER_NAME`, `MERGED_FOLDER_NAME`, `SYSTEM_MANIFEST_NAME`, `MOD_MANIFEST_NAME`, `MOD_DATA_FOLDER_NAME`, `MOD_SOURCE_FOLDER_NAME`, `DIFF_INDEX_NAME`, `ROMFS_FOLDER_NAME` |
| `manifest_format` | `MANIFEST_FORMAT` (uint 1) |
| `seed_overlay_prefix`, `port_file_prefix`, `port_file_separator`, `port_folder_name` | `SEED_OVERLAY_PREFIX`, `PORT_FILE_PREFIX`, `PORT_FILE_SEPARATOR` ('\|'), `PORT_FOLDER_NAME` |
| `ModState{disabled, enabled, has_unresolved_conflict}` | `ModState{DISABLED, ENABLED, HAS_UNRESOLVED_CONFLICT}` |
| `ModKind{archive, seed, code}` | `ModKind{ARCHIVE, SEED, CODE}`, each with `.json_name` ("archive", "seed", "code") |
| `ModId{id: String}` | `ModId{DString id}` |
| `ModDiff{relative_path, content_digest, kind, mutated_ranges, is_evaluated}`, `deinit(a)` | same fields (`DString`, `char[32]`, `MutationKind`, `List{OffsetRange}`, `bool`), `free()` |
| `ModManifest.init(a, id, name)` | `ModManifest m; m.init(allocator, id, display_name);` |
| `deinit(a)` | `free()` |
| `idText`, `shownName`, `isSeed`, `isCodeMod`, `isSwitchedOn` | `id_text`, `shown_name` (views), `is_seed`, `is_code_mod`, `is_switched_on` |
| `findDiff(path) ?*ModDiff` | `find_diff(path) -> ModDiff*` (null when absent) |
| `ConflictResolution{relative_path, winner_mod_id, loser_mod_id}`, `deinit`, `decides` | same (`DString`s), `free()`, `decides(path, first, second)` |
| `DeployedFile{path_in_mods_folder, content_digest, written_digest = zeros}` | same; leave `.written_digest` out of the initializer for zeros |
| `DeploymentRecord{mods_folder, files}` | `DeploymentRecord{DString mods_folder; List{DeployedFile} files}`, `free()` |
| `ManifestError` (InvalidManifest, OutOfMemory, FsError) | fault `manifest::INVALID_MANIFEST` only (nothing here touches files; out of memory stops the program) |
| `modManifestJson(a, &m) ![]u8` | `manifest::mod_manifest_json(allocator, &m) -> String` (free with `.free(allocator)`) |
| `parseModManifest(a, text) !ModManifest` | `manifest::parse_mod_manifest(allocator, text) -> ModManifest?` |
| `SystemManifest.InstalledModState{mod_id, enabled, priority}` | `InstalledModState{DString mod_id; bool enabled; uint priority}` (top level) |
| `SystemManifest.initEmpty(a)` | `SystemManifest s; s.init(allocator);` |
| `SystemManifest.parse(a, text)` | `manifest::parse_system_manifest(allocator, text) -> SystemManifest?` |
| `toJson(a)` | `to_json(allocator) -> String` |
| `findModState(id) ?*InstalledModState` | `find_mod_state(id) -> InstalledModState*` (null when absent) |
| `chosenWinner(path, a, b) ?[]const u8` | `chosen_winner(path, a, b) -> String?`; Zig's null = fault `manifest::NO_CHOICE` |
| `recordConflictResolution(a, path, winner, loser)` | `record_conflict_resolution(allocator, path, winner, loser)` (no fault) |
| `forgetResolutionsOf(id)` | `forget_resolutions_of(id)` |
| `ModManifestDocument` (pub in Zig, used by nobody else) | private |

## Memory

Every text in a record is a `DString` made with the allocator given to `init` / `parse_*` (Zig's `String` kept its
allocator the same way); `free()` frees the record and all it holds. Put new texts in with `dstring::new(allocator,
text)`, and new lists with `.init(allocator, 0)` (a `List` never given an allocator falls back to `tmem`).
`parse_mod_manifest`, `parse_system_manifest`, `mod_manifest_json` and `to_json` use their own `@pool()`: **don't pass
`tmem`** to the parse functions (the result would be freed with the pool). The JSON functions copy their result to the
allocator given, so `tmem` is fine there.

## What is read and written (the Zig rules, kept exactly)

- Written as `std.json.Stringify` with indent_2: two spaces a level, every field always written in the Zig document's
  order, empty lists as `[]`, no newline at the end. Text that isn't valid UTF-8 is written, as Zig's Stringify does,
  as an array of byte values (and read back from one).
- Read as `std.json.parseFromSliceLeaky(Document, ..., .{ .ignore_unknown_fields = true })`: strict JSON (Zig's
  scanner: no BOM, comments, trailing commas or trailing text; strict UTF-8; paired surrogate escapes), unknown fields
  skipped (but checked as JSON, and they may repeat), a known field twice refused, a missing field without a default
  refused (manifest: `id`, `display_name`; each file: `path`, `digest`; each mod: `id`; each choice: all three;
  each deployed file: `path`, `digest`).
- Numbers (`format`, `priority`, byte arrays) follow Zig's `sliceToInt`: a JSON number or a string holding one;
  integer texts through `parseInt` (sign, `_` between digits, "-0" style zeros), anything with `.`/`e`/`E` (or "-0")
  through `parseFloat(f128)`, which must round to a whole number in range (`7.0`, `0.7e1`, `"0x1.cp2"`, `1e-5000` -> 0
  are accepted; `7.5`, `-1`, `"inf"` are not). The f128 rounding is computed exactly (big integers), ties to even.
- Digests: a 64-character hex text (either case) else all zeros; `written` "" for a zero digest.
- `kind`: exactly "archive", "seed" or "code", anything else ARCHIVE. Every file of a CODE mod reads as NEW_ASSET and
  evaluated, any other as WHOLE_FILE, not evaluated.

## Parity checked

- The Zig test, ported (`test/core/mod_manager/manifest_test.c3`), plus tests of the helpers.
- 249 texts (`manifest_zig_values.c3`, made by a throwaway Zig program running the reference's manifest.zig: harness
  `manifest-parity-harness.zig` and case generator `manifest-parity-cases.py` in the session notes folder): accepted or
  refused, the JSON written back, each diff's kind / evaluated flag, state, priority and helper answers, all identical.
  They cover every field kind, unknown and repeated fields, deep nesting, escapes and surrogates, invalid UTF-8 (both
  directions), byte arrays, digests of every bad shape, and ~140 number forms including exact f128 rounding ties around
  1, 3, 2^-16495 and 2^32. Each text Zig wrote also reads in C3 and is written back unchanged.

## Differences from Zig

- None in what is read or written. Out of memory stops the program instead of returning `error.OutOfMemory`.
- Not emulated: Zig's hex-float parser marks a mantissa of more than 32 hex digits as inexact even when the extra
  digits are zeros, which can turn an exact tie into a round-up. Only a quoted hex number with that many digits in
  `format`/`priority` could tell (never written by either program).
