# goggles::generator::enemies (row 67, src/generator/enemies.zig): notes for the patches thread

`import goggles::generator::enemies;` Randomize Enemies and Randomize Enemy Size: free-standing enemies in the stage
files become other species of the same habitat and (with the size setting) get a random size. The safety rules are in
the file's header comment. Tests: `test/generator/enemies_test.c3`. Also adds `goggles::core::zig_math`
(`src/core/zig_math.c3`, tests `test/core/zig_math_test.c3`): Zig's own f64 `@log` / `@exp`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `Habitat` (`.ground` ...) | `Habitat` (`GROUND`, `FLYING`, `CEILING`, `WALL`, `WATER_SURFACE`, `WATER_WALKER`) |
| `Species{actor, habitat, can_replace, instance_heap_size: u32, model_height: f32}` | same fields (`String`, `uint`, `float`) |
| `species_table` | `enemies::species_table` (a `Species[31]` global, not a const: a species is identified by its entry's address, as in Zig; never written) |
| `speciesOf(actor) ?*const Species` | `species_of(actor) -> Species*` (null = not in the table) |
| `replacementFits(original, replacement)` | `replacement_fits(Species*, Species*)` |
| `max_new_species_per_stage`, `max_dungeon_enemy_height` | `MAX_NEW_SPECIES_PER_STAGE` (`usz`), `MAX_DUNGEON_ENEMY_HEIGHT` |
| `SizeRange{min, max}`, `sizeRangeFor`, `clampedSize` | same struct, `size_range_for`, `clamped_size` |
| `randomSize` (private) | `random_size(Rng*, SizeRange)` (public, for the tests) |
| `Options{swap_species, randomize_size, in_dungeon}` | `StageOptions` (same fields) |
| `StageResult`, `Totals` (fields default 0) | same (zeroed = Zig's defaults; counts are `usz`) |
| `randomizeStage(a, root, options, &species_rng, &size_rng) PatchError!StageResult` | `randomize_stage(Allocator, byml::Dict* root, StageOptions, Rng*, Rng*) -> StageResult` (only allocates, so no fault: C3 allocators panic) |
| `patch(world, patches, seed_key, swap, size, progress) PatchError!Totals` | `patch(World*, PatchSet*, String seed_key, bool, bool, Progress*) -> Totals?` |

`patch` faults: `patchset::NOT_AS_EXPECTED` (Banc can't be listed; the Progress failure message says so),
`bytes::INVALID_DATA` ("<rel> is not as expected": a stage file isn't BYML), and whatever `patches.read` /
`emit_zs` report. As in Zig it calls `patches.end_step()` after every stage file (so it must run as its own step,
and everything `randomize_stage` allocated in the step's scratch is gone afterwards).

For the patches thread (patches.zig `writePatches`): after the Longshot-vines step, when `randomize_enemies` is on:
`Totals enemy_totals = enemies::patch(world, &patches, plan.seed_key, true, settings.flag(RANDOMIZE_ENEMY_SIZE), progress)!;`
then the same progress line as Zig.

## Differences from Zig

- None in output. `@log` / `@exp` are Zig's compiler_rt functions (ports of musl), which round some f64 results
  differently from the C runtime's `log` / `exp` behind C3's `math::ln` / `math::exp` (on Windows 2,000,000 size
  draws hash differently). `core/zig_math` ports them line by line (no fused multiply-adds: C3 emits plain
  `fmul`/`fadd`, like Zig) and matches a Zig 0.17.1 build (Debug and ReleaseFast) over 2M log and 3M exp inputs
  across the whole domain (subnormals, overflow, NaN, infinities), plus Zig's `ldexp` rounding. For the romfs's
  actual draws the f32 Scale values happen to come out the same either way, so this is a safety net, not a fix
  that changed a file.
- `species_table` is a mutable global, so `&species_table[i]` is a stable identity (a C3 `const` array can't be
  addressed). Treat it as read-only.
- `become_species` takes the allocator explicitly (Zig passed `a`); `byml::Dict.put` grows with the dictionary's
  own allocator, as the C3 byml does everywhere.
- Zig's `std.mem.sort` of folder and file names -> `fs::sort_names` (byte order; names are unique, so stability
  doesn't matter). `patch`'s name lists live in a `DynamicArenaAllocator` on `world.gpa` (Zig's list arena).

## Parity checked

A throwaway Zig program built from the frozen enemies.zig (`enemies_dump.zig` / `enemies_synthetic.zig` in the
thread's notes folder) and the C3 tests produce the same lines:
- the extracted romfs: `patch` for 7 seed keys and settings combos (both on, each alone, both off; seed 1072's key)
  with every emitted file's length, FNV-1a, dictionary and original length; and `randomize_stage` on each of the
  160 stage files on its own with its result, written bytes and both random streams' states afterwards
  (259 lines, 47,640 bytes, pinned by FNV-1a);
- the .nup with baseline seed 1072's seed key: the 27 emitted files compressed as the mod writer does (SHA-256).
  7 of them (Desert Colossus x2, Hyrule Castle, Jabu-Jabu, adult Market, Water Temple, child Zora's Fountain) are
  byte for byte seed 1072's own files in `seed-baseline/zig/manifest.json`; the other 20 also hold item edits made
  by earlier steps, which only `goggles_cli` will reproduce (baseline_diff.py once patches is translated);
- two synthetic stages (the Zig tests' Keese and Market stages): written bytes and stream states.
Removing the species shuffle makes the three parity tests fail. The romfs and .nup tests skip when the game is missing.
