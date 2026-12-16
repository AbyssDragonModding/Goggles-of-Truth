# goggles::generator::navi_colors (row 80): notes for the patches thread

`import goggles::generator::navi_colors;` Translated from `src/generator/navi_colors.zig`. The Cosmetics tab's Navi
colors: tints her glow effects in the effect-link table (`ELink2/elink2.Product.110.belnk.zs`) and rewrites her body's
color animation (`Model/Npc_Navi.anim.bfres.zs`). Tests: `test/generator/navi_colors_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `patchNaviColors(&patches, &cosmetics, &progress) PatchError!void` | `navi_colors::patch_navi_colors(PatchSet*, Cosmetics*, Progress*) -> void?` (faults: those of `read_into` / `emit_zs`) |
| `navi_animation_file`, `effect_link_file` | `NAVI_ANIMATION_FILE`, `EFFECT_LINK_FILE` |
| `recolorColorRuns(bytes, key, chosen) usize` | `recolor_color_runs(char[], ColorOptionKey, Rgb) -> usz` |
| `gameColorBits(key) ?[4]u32` (private) | `game_color_bits(key) -> uint[4]?` (`NOT_A_NAVI_OPTION` for null) |
| `holdsColorRun`, `color_run_length` (private) | `holds_color_run`, `COLOR_RUN_LENGTH` (public, for the tests) |
| `glowOptionOfEffect(name) ?ColorOptionKey` | `glow_option_of_effect(String) -> ColorOptionKey?` (`NOT_A_GLOW_EFFECT` for null) |
| `TintedEffectLinks{file_bytes, effects_tinted}` | same fields (`char[]`, `usz`) |
| `tintNaviGlowEffects(a, original, &cosmetics) ElinkError!TintedEffectLinks` | `tint_navi_glow_effects(Allocator, char[], Cosmetics*) -> TintedEffectLinks?` (`bytes::INVALID_DATA`; free `file_bytes` with `alloc::free(a, file_bytes.ptr)`) |

`patch_navi_colors` does nothing when no Navi color is chosen. A missing file or a table that isn't laid out as
expected is only a warning line in the log (that part keeps the game's colors), as in Zig. It reads with
`patches.file_arena()` and emits with `emit_zs`, so it leaves nothing in the step's scratch.

## Differences from Zig

- **None in output.** A throwaway Zig program built from the frozen navi_colors.zig ran `patchNaviColors` on the
  extracted romfs for 24 cosmetics cases (none chosen, tunic only, game colors, one-off-from-game colors, black,
  white, extremes and assorted colors, plus a second pass over the first one's output that logs the "found 0 times"
  warnings) and printed every log line and every emitted file's length, original length, dictionary and SHA-256.
  `patching_the_games_files_matches_zig` matches all 89 lines (skipped without the romfs). Harness:
  `navi_colors-parity-harness.zig` in the session notes folder (build like the patchset harness).
- Zig's nulls are faults (`NOT_A_NAVI_OPTION`, `NOT_A_GLOW_EFFECT`); Zig's `?[3]u32` per option is an array plus a
  `bool` per option.
- elink's `NOT_FOUND` for a missing user or parameter becomes `INVALID_DATA` (Zig's `orelse return error.InvalidData`);
  a value word that isn't a name skips the call, and any other elink fault is passed on (Zig's `try ... orelse continue`).
- In `patch_navi_colors`'s glow step every fault but `mem::OUT_OF_MEMORY` from the tint is the "isn't laid out as
  expected" warning (Zig's error set there was only OutOfMemory and InvalidData).
