// goggles::engine: the randomizer engine (game file formats, the world scan, the logic and the generator), without any
// window code, so the command-line tool (src/cli.c3), the window and the tests use it on every target.
// Translated from Zig src/engine.zig (release 0.8.9).
//
// How the hub works in C3 (the choice made for row 102, docs/api/engine.md):
//   Zig's engine.zig re-exported every module (`pub const world = @import("game/world.zig");`) and the window and the
//   CLI reached them through it (`engine.world.World`). C3 has no module re-export, and an `alias` per name would leak
//   into every module that imports this one and make names ambiguous (`VanillaBase`, `Kind`: the Mod Manager and the
//   generator sessions both hit that, see docs/api/manager.md). So this module declares nothing: **callers import the
//   modules they use directly**, and this file is the map from Zig's `engine.<name>` to the C3 module. The same
//   modules are the engine on every target: `c3c build cli` builds them without Raven (project.json).
//
//   Zig engine.<name>           C3 module (import it)                      notes
//   ---- core helpers
//   bytes                       goggles::core::bytes
//   hash                        goggles::core::hash
//   fs                          goggles::core::fs                          plain functions: no `Fs` value to pass
//   rng                         goggles::core::rng
//   threads                     goggles::core::threads
//   host                        goggles::platform::host
//   Progress                    goggles::core::progress                    type progress::Progress
//   version                     goggles::version                           `version` is RELEASE_VERSION
//   seedinfo                    goggles::core::seedinfo
//   testplan                    goggles::core::testplan
//   crashlog                    goggles::core::crashlog
//   error_context, ErrorContext goggles::core::error_context               type error_context::ErrorContext
//   error_messages              goggles::core::error_messages
//   error_log                   goggles::core::error_log
//   seedchecklist               goggles::core::seedchecklist
//   mod_manager                 goggles::core::mod_manager::manager, ::manifest, ::vanilla_cache, ::archive,
//                               ::diff_engine, ::diff_index, ::install_tree (the root module has no names)
//   ---- file formats
//   zstd, sarc, byml, evfl,     goggles::formats::zstd, ::sarc, ::byml, ::evfl, ::evfl_view, ::restbl, ::msbt,
//   evfl_view, restbl, msbt,    ::bntx, ::astc, ::png, ::ainb, ::nup, ::toml
//   bntx, astc, png, ainb, nup,
//   toml
//   ---- the game
//   gamefiles, gamecheck,       goggles::game::gamefiles, ::gamecheck, ::world, ::itemicons (::event_locations,
//   world, itemicons            which world.zig re-exported)
//   ---- settings and logic
//   settings                    goggles::settings::settings (its parts ::table, ::startinventory, ::randomize)
//   usersettings, cosmetics,    goggles::settings::usersettings, ::cosmetics, ::custompresets
//   custompresets
//   logic, progressive          goggles::logic::logic, goggles::logic::progressive
//   ---- the generator
//   patchset, fill, generator,  goggles::generator::patchset, ::fill, ::generator, ::hints, ::teststart, ::testseed,
//   hints, teststart, testseed, ::filecache, ::tunic_preview, ::compressor
//   filecache, tunic_preview,
//   compressor
//   ---- where the seeds go
//   Env                         goggles::platform::env                     type env::ProgramEnvironment
//   longshot, modsfolders,      goggles::platform::longshot, ::modsfolders, ::saves, ::gamesave, ::hardcoresaves,
//   saves, gamesave,            ::overlayinstall
//   hardcoresaves,
//   overlayinstall
//   OverlaySettings             goggles::platform::overlay_settings
//   launcher                    goggles::platform::launcher                (not goggles::launcher: that is the program)
//   updater                     goggles::platform::updater                 (parse_semantic_version: ::updater_release)
//
// Zig's `test { _ = ...; }` block, which pulled every engine module's tests into `zig build test`, has no C3
// counterpart to write: `c3c test` builds every file under test/. test/engine_test.c3 names one thing of each module
// above, so a module that drops out of the build fails there.
module goggles::engine;
