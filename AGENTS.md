# AI Agent Guidelines & Development Rules (C3)

This document outlines the mandatory architecture, coding standards, performance rules, and workflow strategies for developing and maintaining this project in C3.

---

## 1. C3 Idioms & Code Style

- **Modern C3 Syntax & Fault Handling (`excuse`):**
  - Target current C3 compiler standards. **Do not use deprecated `faultdef` syntax**—use the modern `excuse` keyword for defining fault types and C3's optional/fault return types (`Type!`) with `?`, `!!`, and `catch` for explicit error propagation.
  - Never suppress faults silently unless mathematically proven impossible, and document the reason in a comment.
- **Dissallow depreciated functions** Dont use functions marked as depreciated in future versions of C3
- **Struct Methods, Interfaces & Macros:**
  - Attach behavior directly to data structures using C3 struct methods (`fn void GenerationConfig.init(&self, ...)`).
  - Use explicit designated initializers when instantiating structs:
    ```c3
    GenerationConfig config = {
        .seed = 12345,
        .thread_count = 6,
    };
    config.init();
    ```
  - Use **C3 `interface` definitions** (`interface Serializable`, `interface LogicNode`, etc.) when polymorphism or shared behavioral contracts are needed across multiple types, avoiding heavy void-pointer casting or manual vtables.
  - Use **C3 macros (`macro`)** where convenient to eliminate repetitive boilerplate (e.g., logging wrappers, scoped locking, math clamping, or error-context formatting) while keeping macro expansions readable and type-safe.

- **Clear Errors on User End (GUI):**
  - Use `core/error_context.c3` as a helper for formatting and forwarding human-readable error logs to the UI `error_box`.

- **String & Memory Handling:**
  - Use C3's native `String` slices for read-only views and `DString` (`std::core::dstring`) for owned, mutable dynamic strings.
  - Use `@pool()` and the temporary allocator (`tmem`) for short-lived scratch allocations (such as JSON parsing or UI text formatting) so temporary memory is reclaimed deterministically at scope exit.
  - Always pair heap-allocated `DString`s or collections with `defer .free()` to prevent leaks.

- **New Features Written Directly in C3:**
  - Features not ported from external randomizer projects must be written natively in C3 first—do not prototype in Python and translate afterward.

- **Readability & Intent-Driven Naming:**
  - High human readability and future maintainability are **top priorities**.
  - Variable and function names must explicitly describe their business logic/intent (e.g., `calculate_optimal_item_placement` over `calc_placement`, using C3's `snake_case` for functions/variables and `PascalCase` for types/interfaces).
  - Code must be self-documenting. Use clear comment blocks for non-obvious logic decisions.

---

## 2. High Performance Architecture (Priority Rules)

- **Multithreading & Core Utilization (PRIORITY):**
  - Concurrency must be utilized wherever possible (seed generation, logic checking, asset processing) via `std::thread`.
  - Do not hardcode fixed thread limits. Dynamically calculate CPU threads to utilize **all available CPU cores**, for
    full performance (`core/threads.c3`; every parallel step asks it, none picks its own number):
    ```c3
    usz cpu_count = os::num_cpu();
    usz target_threads = max((usz)1, cpu_count);
    ```
  - (Until 0.9.0 the rule was about 75% of the cores, leaving ~25% headroom; the thread count never changes a seed.)

- **Caching Strategy (PRIORITY):**
  - Implement aggressive memoization and cache layers for repetitive operations (world reachability graphs, parsed XML layout trees, static ROM tables).
  - Invalidate caches cleanly when generation parameters change.

- **Build Configuration:**
  - Local builds default to **Debug / Safe** mode (`c3c build`), preserving runtime bounds checks, fault traces, and the window's Debug-only Test Seeds tab.
  - Release builds (published on GitHub) are compiled in **Release** mode (`c3c build -O3` / release target in `project.json`).

---

## 3. Platform & Target Support

- **Cross-Platform Compatibility:**
  - Code must compile natively and cross-compile via `c3c` for:
    - **Linux** (`linux-x64`, `linux-aarch64`)
    - **Windows** (`windows-x64`, `windows-aarch64`)
    - **macOS** (`macos-x64`, `macos-aarch64`)
  - Isolate any OS-specific conditional compilation (`@if(env::WIN32)`, `@if(env::LINUX)`, `@if(env::DARWIN)`) inside dedicated platform abstraction modules.
  - Keep C ABI boundaries clean using `extern fn` and `@export` to support future Archipelago (`APCpp` / `.apworld`) integration.

---

## 4. GUI Architecture (ELM & XML-Driven)

- **Architecture:**
  - GUI implementation strictly follows the **ELM Architecture** (Model-View-Update pattern):
    - **Model:** Represents state deterministically.
    - **Update:** Pure functions returning updated state given a message.
    - **View:** Declarative rendering based on Model state.

- **Modular Page Definitions:**
  - Every UI page/screen must be fully defined in its own independent XML file.
  - Every widget in the page should be defined in the XML only unless it requires dynamic creation.
  - The UI framework loads and parses XML modularly to construct the view components.

---

## 5. Reference Resolution (External Randomizer Logic)

- **Reference Repositories:**
  - Reference 1 (Primary): [OotrR (Mozencaz/OotrR)](https://github.com/Mozencaz/OotrR)
  - Reference 2 (Secondary): [Clawshot (hiKareeem/Clawshot)](https://github.com/hiKareeem/Clawshot)

- **Conflict & Logic Resolution Standard:**
  1. **Feature Alignment:** If a feature exists in both references, analyze both implementations.
  2. **Averaging Logic:** Determine the common behavioral logic between both implementations.
  3. **Priority Tie-Breaker:** Prioritize **OotrR** whenever discrepancies or architectural conflicts arise between the two.

---

## 6. Patch Notes (CHANGELOG.md)

- **Write for the average player, not for developers:**
  - Each bullet says what changed in the game or the window, in a sentence or two of plain language.
  - Leave out internals: actor, flow, flag or file names, file formats, measurements, how the fix works, and test seed names. That detail belongs in code comments and commit messages.
  - Keep notes that matter to players, such as "Not tested in-game yet", "Make a new seed", or "Old settings still work".
- **Keep the version headings as `## <version> - <date>`:** the release workflow copies each version's section into its GitHub Release.
---

## 7. C3 Rewrite: Project-Specific Rules

- **Zig reference:** the frozen Zig source is the worktree `C:\Users\Brenn\Documents\0. Programming\Zig\Goggles-of-Truth-zig-reference`
  (detached at release 0.8.9, commit `2cb4a86`). Read it; never edit it. The live Zig repo (`...\Zig\Goggles-of-Truth`) keeps
  developing on its own branches: later Zig changes are ported separately, after parity.
- **This repo:** branch `c3-rewrite` (an orphan branch of the Goggles-of-Truth repo, checked out as a worktree here). It holds
  only the C3 project.
- **`logic_version`:** Zig's `placement_version` is called `logic_version` in C3, everywhere (code, comments, docs, settings
  text). It keeps the same value and meaning: it goes into every seed's random stream, and changes only when placements change.
  During the rewrite it stayed equal to the Zig reference's `placement_version` ("0.8.8") so seeds matched byte for byte;
  since 0.9.0 it is "0.9.0", because 0.9.0's changes need new placements, and since 0.9.2 it is "0.9.2" (new dungeon
  needs). Seeds are no longer compared with the Zig reference: since 0.9.2 the whole-seed, fill, hints and world tests
  compare with what release 0.9.1 wrote (its logic version "0.9.0", values made at tag 0.9.1). A rule change that moves
  placements is switched by the seed's logic version (`fill.logic_version_at_least`, e.g. logic
  `Options.dungeon_needs_0_9_2`), so older seeds keep their placements.
- **Translation order and status:** `docs/TRANSLATION_PROGRESS.md`. Workflow: `docs/ZIG_TO_C3_TRANSLATION.md`.
- **Raven** (the GUI library) is in `vendor/raven.c3l`, already listed in `project.json`.
- **Raven's shared library** (`raven.dll` / `libraven.so` / `libraven.dylib`) is in `vendor/raven.c3l/linked-libs/<platform>/`.
  The window program, the splash launcher and the test runner (`testrun`) load it, so it must sit next to them. On
  Windows they copy it there themselves when they start (`src/platform/runtime_libraries.c3`: Raven and, in Debug
  builds, the Archipelago DLLs are delay-loaded, and an `@init` copies any missing or changed ones from `vendor/`), so
  a plain `c3c build` / `c3c build release` / `c3c test` is enough. (c3c 0.8.6 can't copy them at build time: a
  project `exec` step needs `--trust=full`, and fails on Windows.) On Linux and macOS a second rpath finds them in
  `vendor/` from `build/<target>/`. To put them in a folder without running anything (to zip it, say):
  `c3c compile-run --output-dir build scripts/copy_raven_libs.c3`.
- **Rebuilding (use this):** `powershell -ExecutionPolicy Bypass -File scripts\rebuild.ps1 <debug|release|all>` on Windows,
  `bash scripts/rebuild.sh <debug|release|all>` on Linux. It cleans `build/` (keeping the player's settings, presets,
  saves, mods, logs, Archipelago yaml files and `checklist_locations.tsv`, and a finished folder of the kind not rebuilt),
  builds every program of that kind in parallel (window, launchers, CLI, overlay, libraries, and for release the
  .apworld) and deletes the byproducts, leaving only `build/debug` and `build/release`. Every rebuild goes through it.
- **Build everything:** `c3c compile-run --output-dir build scripts/build_all.c3` builds every program (debug and release,
  both launchers, the CLI, and on Windows the in-game overlay through `scripts/build_overlay.c3`) for each platform, copies Raven's library next to them, and
  runs the test build for this platform. Other platforms need their cross tools (`--cc`, `--linux-crt` /
  `--linux-crtbegin`, `--macos-sdk`) or are skipped with the reason; the options are at the top of the script.
- **Game data (read-only):** decoded dump in `C:\Users\Brenn\Documents\OOT Remake Rando Research` (its `exefs\` has the decoded
  game code); romfs `D:\Emulation\ROMS\Switch 2\The Legend of Zelda Ocarina of Time_extracted\romfs`.
- **Git:** commit each finished module to `c3-rewrite` with a message ending in
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Never push, merge or touch other branches unless the user asks.
