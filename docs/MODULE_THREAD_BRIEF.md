# Module Translation Thread: Standing Brief

Every module thread follows this. The thread's own prompt only names the module (its row in
`docs/TRANSLATION_PROGRESS.md`).

1. Read `AGENTS.md`, `docs/ZIG_TO_C3_TRANSLATION.md`, `docs/BASELINE.md` and this file.
2. Read the Zig module in the frozen reference
   `C:\Users\Brenn\Documents\0. Programming\Zig\Goggles-of-Truth-zig-reference\src\...` (release 0.8.9, never edit it),
   plus the C3 files already translated that it imports (see the tracker's C3 file column).
3. Translate it to C3 under `src/` in the matching folder, module `goggles::<area>::<name>` (e.g. `src/core/rng.c3` is
   `goggles::core::rng`). Keep exact behavior: same algorithms, same integer widths, wrapping vs. trapping math as in Zig
   (C3 wraps like C, so check every overflow-sensitive line), same output bytes. Follow the playbook's mapping table.
   - `placement_version` is `logic_version` in C3 (value "0.8.8" during the rewrite; "0.9.0" since 0.9.0, "0.9.2" since 0.9.2).
   - Zig's `string` module maps to `String` / `DString`.
   - Zig `test` blocks become C3 tests under `test/` (same cases, same expectations).
   - If the module imports a module that isn't translated yet (a cycle group or a later row), translate the small cycle
     with it, or write a clearly marked stub (`// STUB: replaced by thread for <zig path>`) and mark that row `stub`.
4. `c3c build` with zero warnings, and `c3c test` passes.
5. Once `goggles_cli` exists (after `src/cli.zig`), run `python scripts/baseline_diff.py` and report the result. Before that,
   parity is checked by the module's own tests (port the Zig tests, and add tests comparing against values the Zig code
   produces when that matters, e.g. RNG sequences or hashes).
6. Update the module's row in `docs/TRANSLATION_PROGRESS.md`: the C3 file and status `done` (or `stub`/`n/a` with reason).
7. Commit to `c3-rewrite` (message ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`). Never push.
8. Report: what was translated, test results, anything that differs from Zig or was stubbed, and notes the next
   threads need.
