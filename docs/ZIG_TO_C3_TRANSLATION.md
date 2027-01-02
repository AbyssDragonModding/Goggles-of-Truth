# Zig-to-C3 Translation Playbook

This document defines the step-by-step workflow and translation rules for porting the existing Zig randomizer codebase to C3 without introducing regressions or subtle RNG/logic bugs.

---

## 1. Repository & Worktree Setup

Before translating any code, isolate the rewrite in a dedicated Git worktree so the working Zig `main` branch and the C3 rewrite remain on disk side-by-side:

```bash
# From the root of the Zig repository (on main)
git worktree add ../randomizer-c3 -b c3-rewrite
```

- **Main directory (`./`):** Stays on `main` (Zig) as the immutable reference implementation.
- **Worktree directory (`../randomizer-c3`):** Uses branch `c3-rewrite` where the C3 project (`project.json`, `src/`, `test/`) lives.

---

## 2. Baseline Seed Corpus (50–100 Seeds)

Before porting logic modules, generate a deterministic baseline corpus from the working Zig binary using **50 to 100 fixed seeds** covering standard, edge-case, and complex preset configurations:

```bash
mkdir -p ../seed-baseline/zig ../seed-baseline/c3

for seed in $(seq 1001 1075); do
  ./zig-out/bin/randomizer --seed "$seed" --spoiler-out "../seed-baseline/zig/spoiler_${seed}.txt"
done
```

- **Parity Requirement:** Every milestone in the C3 rewrite must produce **byte-for-byte identical spoiler logs** (and identical patched ROM/output hashes) across all 50–100 seeds before moving to the next phase.

---

## 3. Thread-per-Module Translation Workflow

To prevent context window drift, hallucinated APIs, and excessive token consumption:

1. **Convert one Zig module per fresh AI chat thread.** Do not translate the entire codebase in a single conversation.
2. **Provide only what that thread needs:**
   - The new C3 `AGENTS.md`
   - This `ZIG_TO_C3_TRANSLATION.md`
   - The target `.zig` source file being translated
   - Any already-translated C3 header/struct definitions that the module imports
3. **Recommended Porting Order (Bottom-Up):**
   1. `project.json` & build setup (`c3c init`)
   2. Core types, constants, and `excuse` fault definitions
   3. Deterministic PRNG & math/bitwise utilities (verify RNG sequence parity immediately)
   4. Data models, JSON/XML parsers, and caching layers (`@pool()` / `tmem` + `DString`)
   5. World graph, reachability solver, and item placement engine
   6. Multithreaded seed runner (75% CPU core target) & CLI entry point
   7. Run the 50–100 seed diff suite to confirm 100% logic parity
   8. ELM + XML-driven GUI and `core/error_context.c3`

---

## 4. Zig-to-C3 Semantic Translation Rules

When translating Zig constructs into idiomatic C3, strictly follow these mappings:

| Zig Construct | Idiomatic C3 Equivalent | Notes & Pitfalls |
| :--- | :--- | :--- |
| `const MyError = error{ ... };` | `excuse MyFault { ... }` | **Never use `faultdef`** (deprecated). Use `excuse` and return `ReturnType!`. |
| `try expr` / `expr catch \|err\|` | `expr!` / `expr ?? fallback` | Use `!` to propagate faults upward; unwrap or handle explicitly with `catch` / `??`. |
| `pub fn init(self: *Foo)` | `fn void Foo.init(&self)` | Attach functions as C3 struct methods using `&self` or `self` receiver syntax. |
| `comptime` interface / tagged union | `interface` or tagged `union` | Use C3 `interface` when dynamic dispatch/shared contracts simplify module boundaries. |
| Repetitive boilerplate / inline helpers | `macro` | Use `macro` where convenient for clean logging, clamping, or scoped cleanup. |
| `std.heap.ArenaAllocator` | `@pool() { ... }` + `tmem` | Use `@pool()` for scoped scratch allocations; clone persistent strings to heap `DString`. |
| `[]const u8` / `ArrayList(u8)` | `String` / `DString` | Use `String` for borrowed views and `DString` (with `defer str.free()`) for owned text. |
| `+%` / `-%` / `*%` (wrapping math) | Standard C3 integer arithmetic or explicit bitmasks | **CRITICAL:** Zig traps on overflow in Debug; C3 wraps on signed/unsigned overflow like C. Verify bit-widths and shifts in PRNG/hash code! |
| `@intCast` / `@truncate` / `@bitCast` | `(Type)val` / `bitcast(val, Type)` | Double-check signedness and truncation width so RNG seeds and masks never drift. |
| `defer` / `errdefer` | `defer` / `defer catch` | Use `defer catch cleanup();` in C3 for Zig's `errdefer` behavior. |

---

## 5. Verification Checklist Per Module

Before closing a module's translation thread and committing to `c3-rewrite`:

- [ ] Compiles cleanly with `c3c build` with zero warnings.
- [ ] Uses `excuse` (no `faultdef`), C3 struct methods, `interface` where appropriate, and `DString`/`@pool()` for strings.
- [ ] Every heap allocation has a clear owner and matching `defer .free()`.
- [ ] Automated diff script passes across all **50–100 baseline seeds** with zero differences in spoiler logs.
---

## 6. How This Repo Was Actually Set Up

- The worktree is `C:\Users\Brenn\Documents\0. Programming\C3\goggles-of-truth-randomizer`, branch `c3-rewrite`, made as an
  orphan branch so it holds only the C3 project (no Zig files mixed into `src/`).
- The Zig reference is a separate frozen worktree, `...\Zig\Goggles-of-Truth-zig-reference`, at release 0.8.9 (`2cb4a86`), so
  ongoing Zig development doesn't move the parity target.
- The Zig binary is `goggles_cli` (not `randomizer`): baseline seeds come from
  `zig-out/windows/goggles_cli.exe generate --game <game> --out <dir> --seed <S> [--settings <string>] --dump-placement <file.json>`
  plus the spoiler log each seed writes. The baseline corpus lives in `C:\Users\Brenn\Documents\0. Programming\C3\seed-baseline`.
- `placement_version` is renamed `logic_version` in C3 ("0.8.8", Zig's value, during the rewrite; "0.9.0" since 0.9.0, "0.9.2" since 0.9.2).
- Build: `c3c build` makes the Debug target (`build/debug/`), `c3c build release` the O3 release (`build/release/`),
  `c3c test` runs `test/`. Sources live in one folder per Zig area (`src/core`, `formats`, `game`, `generator`,
  `logic`, `platform`, `settings`, `ui`, `overlay`); a module's name follows its path: `src/core/rng.c3` is
  `module goggles::core::rng;`. Tests go under `test/<area>/`.
- Baseline: `python scripts/baseline_generate.py` makes the 75-seed corpus with the Zig reference (seed list and
  notes in `docs/BASELINE.md`); `python scripts/baseline_diff.py` runs the C3 `build/release/goggles_cli.exe` with the
  same arguments into `seed-baseline/c3/` and fails on any difference. The C3 command-line tool must therefore take the
  same `generate` arguments as the Zig one.
