# goggles::engine (row 102, src/engine.zig): notes for the CLI, the window (App and its tabs) and the overlay

`src/engine.c3` (`module goggles::engine;`) declares nothing. It is the map from Zig's `engine.<name>` to the C3 module
to import. Tests: `test/engine_test.c3`.

## The choice: callers import the modules directly

Zig's `engine.zig` re-exported every engine module (`pub const world = @import("game/world.zig");`), and `cli.zig`,
`App.zig`, the tabs and the overlay wrote `engine.world.World`, `engine.generator.generate(...)`. C3 can't do that the
same way:

- C3 has no module re-export, so `goggles::engine` can't hand out `world` as a name for `goggles::game::world`.
- An `alias` per type or function (`alias World = world::World;`) is visible in every module that imports
  `goggles::engine`, and in this module's submodules. That made names ambiguous before: an alias in
  `goggles::core::mod_manager` broke `VanillaBase` in every submodule (docs/api/manager.md), and `hints::Kind` and
  `world::Kind` already clash when both modules are imported (docs/api/generator.md). An engine full of aliases would
  do that across the whole program.

So **every caller imports the modules it uses**, for example `import goggles::game::world, goggles::generator::generator;`
and writes `world::init(...)`, `generator::generate(...)`. The engine stays a list in one place (src/engine.c3), and
`c3c build cli` builds exactly those modules without Raven.

## Zig -> C3

| Zig `engine.` | C3 module | |
| :-- | :-- | :-- |
| `bytes`, `hash`, `fs`, `rng`, `threads` | `goggles::core::bytes`, `::hash`, `::fs`, `::rng`, `::threads` | `fs` is plain functions (no `Fs` value) |
| `host` | `goggles::platform::host` | |
| `Progress` | `goggles::core::progress` | `progress::Progress`, `progress::stderr_printer()`, `progress::silent()` |
| `version` | `goggles::version` | `version.version` is `version::RELEASE_VERSION`; `placement_version` is `LOGIC_VERSION` |
| `seedinfo`, `testplan`, `crashlog`, `error_messages`, `error_log`, `seedchecklist` | `goggles::core::<same name>` | |
| `error_context`, `ErrorContext` | `goggles::core::error_context`, `error_context::ErrorContext` | |
| `mod_manager` (root) | `goggles::core::mod_manager::manager`, `::manifest`, `::vanilla_cache`, `::archive`, `::diff_engine`, `::diff_index`, `::install_tree` | `ModManager` is `manager::ModManager`, `VanillaBase` `vanilla_cache::VanillaBase`; the root module has no names |
| `zstd`, `sarc`, `byml`, `evfl`, `evfl_view`, `restbl`, `msbt`, `bntx`, `astc`, `png`, `ainb`, `nup`, `toml` | `goggles::formats::<same name>` | |
| `gamefiles`, `gamecheck`, `world`, `itemicons` | `goggles::game::<same name>` | world.zig's re-exports: `goggles::game::event_locations` |
| `settings` (and `settings.startinventory`, `settings.randomize`) | `goggles::settings::settings`, `::startinventory`, `::randomize`, `::table` | |
| `usersettings`, `cosmetics`, `custompresets` | `goggles::settings::<same name>` | |
| `logic`, `progressive` | `goggles::logic::logic`, `goggles::logic::progressive` | |
| `patchset`, `fill`, `generator`, `hints`, `teststart`, `testseed`, `filecache`, `tunic_preview`, `compressor` | `goggles::generator::<same name>` | `generator.zig` is `goggles::generator::generator` |
| `Env` | `goggles::platform::env` | `env::ProgramEnvironment` (`variables`, `app_dir`) |
| `longshot`, `modsfolders`, `saves`, `gamesave`, `hardcoresaves`, `overlayinstall` | `goggles::platform::<same name>` | |
| `OverlaySettings` | `goggles::platform::overlay_settings` | |
| `launcher` | `goggles::platform::launcher` | not `goggles::launcher`, which is the launcher program (src/launcher.c3) |
| `updater` | `goggles::platform::updater` | `parse_semantic_version` is in `goggles::platform::updater_release` |
| `test { _ = ...; }` | (none) | `c3c test` builds every file under `test/`; `test/engine_test.c3` names one thing of each module |

## Building the engine without the window

The `cli` / `cli-release` targets in `project.json` list the engine's folders (`src/core`, `formats`, `game`,
`generator`, `logic`, `platform`, `settings`, `version.c3`, `engine.c3`) without Raven, `src/ui`, `src/overlay` or the
window's `src/main.c3`. They also need `src/launcher_splash_model.c3` and `src/launcher_flow*.c3`: `generator/patches.c3`
prints its numbers with `launcher_splash_model::append_zig_f64_decimal` (a follow-up could move that helper into core).
A window or overlay target adds its own files to the same list.

## Gotchas

- Import the module, not a type: `import goggles::game::world;` then `World*`, `world::init`. Types are found without
  the module prefix once the module is imported, unless two imported modules have the same name (`Kind`): then write
  `world::Kind.SHOP`.
- `launcher::` is ambiguous when both `goggles::launcher` and `goggles::platform::launcher` are imported.

## Differences from Zig

None in behavior: the module has no code. Zig's `engine.zig` is 151 lines of re-exports; the C3 file is their map.
