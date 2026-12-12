# goggles::generator::bunny_hood_speed (row 51): notes for the generator / hardcore threads

`import goggles::generator::bunny_hood_speed;` Translated from `src/generator/bunny_hood_speed.zig`. Builds the Bunny
Hood Speed Boost code patch (an IPS32 file for the game's main executable) and writes it to
`<seed folder>/exefs/E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips`. Every speed's file is byte for byte Zig's
(test/generator/bunny_hood_speed_test.c3, and baseline seed 1074's file).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `patched_executable_build_id`, `patch_file_name` | `PATCHED_EXECUTABLE_BUILD_ID`, `PATCH_FILE_NAME` |
| `ExecutableByteReplacement{ nso_file_offset: u32, replacement_bytes }` | `ExecutableByteReplacement{ uint nso_file_offset; char[] replacement_bytes }` (borrowed bytes) |
| `BunnyHoodSpeedMultiplier` (`.one_and_a_half_times` ...) | `BunnyHoodSpeedMultiplier` (`ONE_AND_A_HALF_TIMES`, `TWO_TIMES`, `TWO_AND_A_HALF_TIMES`, `THREE_TIMES`), each with its `setting_value` ("1.5" ...) |
| `BunnyHoodSpeedMultiplier.fromSettingValue(v)` (`?`, null = off) | `bunny_hood_speed::multiplier_from_setting_value(v) -> BunnyHoodSpeedMultiplier?` (`NO_SPEED_BOOST~` = off or not an option) |
| `m.loadMultiplierInstruction()` | `m.load_multiplier_instruction()` |
| `load_multiplier_instruction_index` | `LOAD_MULTIPLIER_INSTRUCTION_INDEX` |
| `BunnyHoodSpeedCode` (`[199]u8`) | `BunnyHoodSpeedCode` (typedef of `char[199]`) |
| `multiplierCodeBytes(m)` | `multiplier_code_bytes(m)` |
| `bunnyHoodSpeedReplacements(&code)` | `bunny_hood_speed_replacements(&code) -> ExecutableByteReplacement[2]` (points into `code`: keep it alive) |
| `Ips32Error{ OutOfMemory, RecordTooLong, OffsetIsEndMarker }` | `RECORD_TOO_LONG`, `OFFSET_IS_END_MARKER` (no OutOfMemory: allocators panic) |
| `buildIps32PatchFile(alloc, replacements)` | `build_ips32_patch_file(Allocator, ExecutableByteReplacement[]) -> char[]?` |
| `buildBunnyHoodSpeedPatchFile(alloc, m)` | `build_bunny_hood_speed_patch_file(Allocator, m) -> char[]?` |
| `writeBunnyHoodSpeedPatch(alloc, fs, seed_folder, m)` | `write_bunny_hood_speed_patch(Allocator, seed_folder, m) -> String?` (no `fs`) |
| `writeExecutablePatch(alloc, fs, seed_folder, replacements)` | `write_executable_patch(Allocator, seed_folder, replacements) -> String?` (no `fs`) |

Returned files and paths belong to the allocator given: free with `alloc::free(allocator, x.ptr)`. The write
functions fail with the fs faults (`fs::ACCESS_DENIED`, ...) or the two IPS32 faults above.

## For the generator / hardcore threads

- Zig's generator called `BunnyHoodSpeedMultiplier.fromSettingValue(st.choice(.bunny_hood_speed_boost))` and skipped
  the patch on null: in C3, `if (try multiplier = bunny_hood_speed::multiplier_from_setting_value(...))`.
- Hardcore's code patches go into the same file: collect every `ExecutableByteReplacement` (the Bunny Hood's two
  first, as Zig did) and call `write_executable_patch` once. The replacements must stay in that order: the file's
  bytes follow it.

## Differences from Zig

- `build_ips32_patch_file` checks every run before allocating (Zig failed on the first bad run while appending);
  same result: the same fault for the same input, and the same bytes when it succeeds.
- `write_executable_patch` makes its scratch strings (`exefs` folder, the file's bytes) in `tmem` (inside its own
  `@pool`), so it works from any thread that has `@pool_init`.
