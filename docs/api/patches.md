# goggles::generator::patches (row 93, src/generator/patches.zig): notes for the generator

`import goggles::generator::patches;` Writes a seed's mod files: every patch step on the chosen placements, hints,
settings, test start and cosmetics, in Zig's order, then the changed files compressed (on the compressor's threads)
and written under the seed's `romfs` folder with the new resource size table. Tests:
`test/generator/patches_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `WriteError = PatchError \|\| error{SettingFailed, WriteFailed}` | `excuse SETTING_FAILED; excuse WRITE_FAILED;` plus the patch faults (`patchset::NOT_AS_EXPECTED`, `bytes::INVALID_DATA`, `world::GAME_FILES`, `mem::OUT_OF_MEMORY`) |
| `@errorName(err)` of those | `write_fault_name(fault) -> String` ("SettingFailed", "WriteFailed", else `patchset::patch_fault_name`) |
| `Inputs{world, plan, placed: []const ?ItemId, hint_list, out_romfs, cache: ?*FileCache = null, test_start: ?*const teststart.Resolved = null, cosmetics = .{}}` | `Inputs{World* world; Plan* plan; ItemId[] placed; Hint[] hint_list; String out_romfs; FileCache* cache; teststart::Resolved* test_start; Cosmetics cosmetics}`: `fill::NO_ITEM` for a null item, `null` pointers for no cache / no test start; give `.cosmetics = cosmetics::GAME_DEFAULTS` for Zig's `.{}` |
| `writePatches(gpa, allocator, inputs, progress) WriteError![][]const u8` | `write_patches(Allocator gpa, Allocator allocator, Inputs, Progress*) -> String[]?` |
| `pot_with_item_scale` | `POT_WITH_ITEM_SCALE` (1.15f) |
| `pot_reset_actor_name`, `unlinkItemSpotsFromPotResets`, `matchChestOpeningToSize` (private, used by the Zig tests) | `POT_RESET_ACTOR_NAME`, `unlink_item_spots_from_pot_resets(byml::Array*, ulong[]) -> usz`, `match_chest_opening_to_size(byml::Dict*)` (public: the tests call them) |
| the other private helpers and types | `@local` twins (`StageEdit`, `EventEdit` with an `EventEditKind` tag for Zig's union, `ChestSpot`, `PotSaveKeys`...) |

## How the generator calls it (generator.zig, as in Zig)

After the fill and `hints::choose` (skipped with hint distribution "none"), and after the seed folder's earlier build
is cleared: `progress.log("Writing mod files...")`, then per location `placed[i] = filler.placed[i]` or, when that is
`fill::NO_ITEM`, `plan.forced[i]` (the shuffled placements and the forced items, not the vanilla fixed ones), then

```c3
String[] written = patches::write_patches(gpa, arena, {
	.world = game_world, .plan = plan, .placed = to_patch, .hint_list = hint_list,
	.out_romfs = fs::join(arena, mod_root, "romfs"), .cache = cache_or_null,
	.test_start = test_start_or_null, .cosmetics = request.cosmetics,
}, progress)!;
```

and the file cache's lines after it. A fault goes to generator's `patchError` (SETTING_FAILED / WRITE_FAILED /
the patch faults all carry their message in `progress.failure_message()`). The exefs code patch (Bunny Hood speed,
Hardcore), the spoiler, settings.txt, cosmetics.toml and the Death Erases the Save marker are the generator's, not
this module's.

- `gpa`: the scratch arena of each step (`patchset::ScratchArena`, reset by `patches.end_step()` after every step)
  and the compressor's buffers. `allocator` (the generation arena) holds what lives through the run: the edit lists,
  the emitted files, the size table, the returned paths (romfs-relative, "/" separated, in the order written).
- Threads: only the compressor's (`compressor::run`, 75% of the cores); every patch step runs on the calling thread
  in Zig's order, so the log lines come out in Zig's order.
- Files are written with `fs::make_path` + `fs::write_all`; a failure is WRITE_FAILED with Zig's message ("couldn't
  write <path> (<Zig error name>)").

## Differences from Zig

- **None in the bytes or the log.** Checked two ways, both with throwaway harnesses (patches-parity-harness.c3 /
  .zig in the thread's notes) running the generator's fill, hints::choose and write_patches with no file cache:
  - on the .nup, all 75 baseline seeds (`docs/BASELINE.md`) gave every `romfs/` file of the baseline's manifest
    byte for byte (172 to 368 files a seed);
  - on the romfs, the C3 harness and a Zig program built from the frozen sources gave the same files and the same
    log lines on 203 of 203 seeds (158 to 354 files each): the 75 baseline seeds' settings, 16
    cosmetics variants (every color chosen in each tunic blend mode, and a few colors only) and 112 test-plan starts
    from `test_plans/examples` (default, Hell and Potsanity settings).
  Pinned in the tests (romfs): seed 1074 (quality of life), Potsanity with dig spots and fountain fairies plus three
  chosen colors, and a test start (adult Kakariko at night).
- Zig's `appendTo` / `sortedKeys` on `std.StringHashMap` are macros on `HashMap{String, List}` (`append_to(&map,
  ...)`: the map is passed by pointer; a copy that grows would leave the original behind). Every map is read through
  sorted keys, as in Zig, so the order of the files and log lines does not depend on hashing.
- Zig's `{d:.2}` of an f64 (the enemy size line) uses `launcher_splash_model::append_zig_f64_decimal`.
- `evfl_view::View` keeps its own arena on the step's scratch allocator: it is freed before `end_step`.
