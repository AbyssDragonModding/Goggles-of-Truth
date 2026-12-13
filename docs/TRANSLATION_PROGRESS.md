# Zig-to-C3 Translation Progress

One Zig module per thread, in this order (bottom-up by imports, from the Zig reference at release 0.8.9, commit `2cb4a86`;
`@import("engine")` counts as importing `src/engine.zig`). The `string` module is the Zig String wrapper (vendor/string):
in C3 it maps to `String`/`DString`.

**Cycle groups:** Zig allows circular imports. Modules that import each other in a circle share a Group letter and
come together in the list; a thread translating one of them may leave a clearly marked stub (`stub`) for a group
member that a later thread replaces, or translate small groups whole.

Status: `todo`, `done`, `stub` (placeholder only), `n/a` (not needed in C3, with a reason).

| # | Zig module | Lines | Group | Imports (project) | C3 file | Status |
|---|---|---|---|---|---|---|
| 1 | `src/core/Progress.zig` | 66 |  | - | `src/core/progress.c3` (`goggles::core::progress`) | done |
| 2 | `src/core/bytes.zig` | 176 |  | - | `src/core/bytes.c3` (`goggles::core::bytes`) | done |
| 3 | `src/version.zig` | 30 |  | - | `src/version.c3` (`goggles::version`) | done |
| 4 | `src/core/crashlog.zig` | 142 |  | version.zig | `src/core/crashlog.c3` (`goggles::core::crashlog`), OS hooks in `src/platform/crash_hooks.c3` | done |
| 5 | `src/core/error_context.zig` | 37 |  | - | `src/core/error_context.c3` (`goggles::core::error_context`) | done |
| 6 | `src/core/error_log.zig` | 122 |  | core/crashlog.zig, core/error_context.zig, version.zig | `src/core/error_log.c3` (`goggles::core::error_log`) | done |
| 7 | `src/core/error_messages.zig` | 267 |  | - | `src/core/error_messages.c3` (`goggles::core::error_messages`) | done |
| 8 | `src/platform/host.zig` | 49 |  | - | `src/platform/host.c3` (`goggles::platform::host`) | done |
| 9 | `src/core/fs.zig` | 280 |  | platform/host.zig | `src/core/fs.c3` + `src/core/fs_paths.c3` (`goggles::core::fs`), `src/platform/native_files.c3` | done |
| 10 | `src/core/hash.zig` | 94 |  | - | `src/core/hash.c3` (`goggles::core::hash`) | done |
| 11 | `src/core/threads.zig` | 34 |  | - | `src/core/threads.c3` | done |
| 12 | `src/core/mod_manager/archive.zig` | 562 |  | core/fs.zig, core/threads.zig | `src/core/mod_manager/archive.c3` (`goggles::core::mod_manager::archive`) | done |
| 13 | `src/core/mod_manager/diff_engine.zig` | 412 |  | - | `src/core/mod_manager/diff_engine.c3` (`goggles::core::mod_manager::diff_engine`) | done |
| 14 | `src/core/mod_manager/diff_index.zig` | 235 |  | core/fs.zig, core/mod_manager/diff_engine.zig | `src/core/mod_manager/diff_index.c3` (`goggles::core::mod_manager::diff_index`) | done |
| 15 | `src/formats/sarc.zig` | 217 |  | core/bytes.zig, core/hash.zig | `src/formats/sarc.c3` (`goggles::formats::sarc`) | done |
| 16 | `src/formats/zstd.zig` | 347 |  | core/threads.zig, formats/sarc.zig | `src/formats/zstd.c3` (`goggles::formats::zstd`) | done |
| 17 | `src/formats/nup.zig` | 383 |  | core/bytes.zig, core/hash.zig, formats/zstd.zig | `src/formats/nup.c3` (`goggles::formats::nup`) | done |
| 18 | `src/game/gamefiles.zig` | 474 |  | core/Progress.zig, core/fs.zig, core/hash.zig, formats/nup.zig, platform/host.zig | `src/game/gamefiles.c3` (`goggles::game::gamefiles`) | done |
| 19 | `src/core/mod_manager/vanilla_cache.zig` | 141 |  | core/Progress.zig, core/fs.zig, core/hash.zig, core/mod_manager/diff_index.zig, formats/zstd.zig, game/gamefiles.zig | `src/core/mod_manager/vanilla_cache.c3` (`goggles::core::mod_manager::vanilla_cache`) | done |
| 20 | `src/core/mod_manager/install_tree.zig` | 220 |  | core/mod_manager/archive.zig, core/mod_manager/vanilla_cache.zig | `src/core/mod_manager/install_tree.c3` (`goggles::core::mod_manager::install_tree`) | done |
| 21 | `src/core/mod_manager/manifest.zig` | 527 |  | core/fs.zig, core/hash.zig, core/mod_manager/diff_engine.zig | `src/core/mod_manager/manifest.c3` (`goggles::core::mod_manager::manifest`) | done |
| 22 | `src/platform/Env.zig` | 51 |  | core/fs.zig | `src/platform/env.c3` (`goggles::platform::env`) | done |
| 23 | `src/platform/longshot.zig` | 666 |  | core/fs.zig, platform/Env.zig | `src/platform/longshot.c3` + `src/platform/longshot_json.c3` (`goggles::platform::longshot`) | done |
| 24 | `src/core/seedinfo.zig` | 154 |  | - | `src/core/seedinfo.c3` (`goggles::core::seedinfo`) | done |
| 25 | `src/platform/modsfolders.zig` | 626 | A | core/fs.zig, game/gamefiles.zig, platform/Env.zig, platform/host.zig, platform/longshot.zig, platform/saves.zig | `src/platform/modsfolders.c3` (`goggles::platform::modsfolders`) | done |
| 26 | `src/platform/saves.zig` | 749 | A | core/fs.zig, core/seedinfo.zig, game/gamefiles.zig, platform/Env.zig, platform/longshot.zig, platform/modsfolders.zig | `src/platform/saves.c3` (`goggles::platform::saves`) | done |
| 27 | `src/formats/toml.zig` | 334 |  | - | `src/formats/toml.c3` (`goggles::formats::toml`) | done |
| 28 | `src/platform/launcher.zig` | 539 | B | core/fs.zig, platform/Env.zig, platform/host.zig, platform/longshot.zig, platform/overlayinstall.zig, platform/saves.zig | `src/platform/launcher.c3` (`goggles::platform::launcher`) | done |
| 29 | `src/platform/overlayinstall.zig` | 773 | B | core/fs.zig, formats/toml.zig, platform/Env.zig, platform/host.zig, platform/launcher.zig, platform/longshot.zig, platform/saves.zig | `src/platform/overlayinstall.c3` (`goggles::platform::overlayinstall`) | done |
| 30 | `src/core/mod_manager/manager.zig` | 2661 |  | core/Progress.zig, core/fs.zig, core/hash.zig, core/mod_manager/archive.zig, core/mod_manager/diff_engine.zig, core/mod_manager/diff_index.zig, core/mod_manager/manifest.zig, core/mod_manager/vanilla_cache.zig, core/threads.zig, formats/zstd.zig, platform/Env.zig, platform/longshot.zig, platform/modsfolders.zig, platform/overlayinstall.zig, platform/saves.zig | `src/core/mod_manager/manager.c3` (`goggles::core::mod_manager::manager`) | done |
| 31 | `src/core/mod_manager/root.zig` | 27 |  | core/mod_manager/archive.zig, core/mod_manager/diff_engine.zig, core/mod_manager/diff_index.zig, core/mod_manager/install_tree.zig, core/mod_manager/manager.zig, core/mod_manager/manifest.zig, core/mod_manager/vanilla_cache.zig | `src/core/mod_manager/mod_manager.c3` (`goggles::core::mod_manager`) | done |
| 32 | `src/core/rng.zig` | 60 |  | core/hash.zig | `src/core/rng.c3` (`goggles::core::rng`) | done |
| 33 | `src/formats/byml.zig` | 762 |  | core/bytes.zig | `src/formats/byml.c3` (`goggles::formats::byml`) | done |
| 34 | `src/formats/evfl_view.zig` | 360 |  | core/bytes.zig | `src/formats/evfl_view.c3` (`goggles::formats::evfl_view`) | done |
| 35 | `src/formats/msbt.zig` | 286 |  | core/bytes.zig | `src/formats/msbt.c3` (`goggles::formats::msbt`) | done |
| 36 | `src/settings/startinventory.zig` | 173 |  | - | `src/settings/startinventory.c3` (`goggles::settings::startinventory`) | done |
| 37 | `src/settings/randomize.zig` | 216 | C | core/rng.zig, settings/settings.zig, settings/startinventory.zig | `src/settings/randomize.c3` (`goggles::settings::randomize`) | done |
| 38 | `src/settings/settings.zig` | 734 | C | settings/randomize.zig, settings/startinventory.zig, settings/table.zig | `src/settings/settings.c3` (`goggles::settings::settings`) | done |
| 39 | `src/settings/table.zig` | 1851 | C | settings/settings.zig | `src/settings/table.c3` (`goggles::settings::table`) | done |
| 40 | `src/logic/logic.zig` | 1383 |  | settings/settings.zig | `src/logic/logic.c3` (`goggles::logic::logic`) | done |
| 41 | `src/logic/progressive.zig` | 142 |  | - | `src/logic/progressive.c3` (`goggles::logic::progressive`) | done |
| 42 | `src/game/event_locations.zig` | 755 | D | game/world.zig | `src/game/event_locations.c3` (`goggles::game::event_locations`) | done |
| 43 | `src/game/world.zig` | 1592 | D | core/Progress.zig, core/fs.zig, formats/byml.zig, formats/evfl_view.zig, formats/msbt.zig, formats/sarc.zig, formats/zstd.zig, game/event_locations.zig, game/gamefiles.zig, logic/logic.zig, logic/progressive.zig | `src/game/world.c3` (`goggles::game::world`) | done |
| 44 | `src/formats/evfl.zig` | 1509 |  | core/bytes.zig | `src/formats/evfl.c3` (`goggles::formats::evfl`) | done |
| 45 | `src/generator/filecache.zig` | 412 |  | core/fs.zig, core/hash.zig, formats/zstd.zig | `src/generator/filecache.c3` (`goggles::generator::filecache`) | done |
| 46 | `src/generator/patchset.zig` | 169 |  | game/world.zig, generator/filecache.zig | `src/generator/patchset.c3` (`goggles::generator::patchset`) | done |
| 47 | `src/generator/flows.zig` | 119 |  | core/Progress.zig, formats/evfl.zig, generator/patchset.zig | `src/generator/flows.c3` (`goggles::generator::flows`) | done |
| 48 | `src/generator/great_fairy_rewards.zig` | 334 |  | core/Progress.zig, formats/evfl.zig, game/event_locations.zig, generator/flows.zig, generator/patchset.zig | `src/generator/great_fairy_rewards.c3` (`goggles::generator::great_fairy_rewards`) | done |
| 49 | `src/formats/ainb.zig` | 80 |  | core/bytes.zig | `src/formats/ainb.c3` (`goggles::formats::ainb`) | done |
| 50 | `src/formats/restbl.zig` | 121 |  | core/bytes.zig, core/hash.zig | `src/formats/restbl.c3` (`goggles::formats::restbl`) | done |
| 51 | `src/generator/bunny_hood_speed.zig` | 304 |  | core/fs.zig, settings/settings.zig | `src/generator/bunny_hood_speed.c3` (`goggles::generator::bunny_hood_speed`) | done |
| 52 | `src/platform/gamesave.zig` | 550 |  | core/fs.zig, core/hash.zig, platform/Env.zig, platform/saves.zig | `src/platform/gamesave.c3` (`goggles::platform::gamesave`) | done |
| 53 | `src/platform/hardcoresaves.zig` | 536 |  | core/fs.zig, core/hash.zig, platform/Env.zig, platform/gamesave.zig, platform/saves.zig | `src/platform/hardcoresaves.c3` (`goggles::platform::hardcoresaves`) | done |
| 54 | `src/generator/hardcore.zig` | 1044 |  | core/Progress.zig, core/bytes.zig, formats/ainb.zig, formats/byml.zig, formats/evfl.zig, formats/restbl.zig, formats/sarc.zig, game/world.zig, generator/bunny_hood_speed.zig, generator/flows.zig, generator/patchset.zig, platform/hardcoresaves.zig | `src/generator/hardcore.c3` (`goggles::generator::hardcore`) | done |
| 55 | `src/generator/gamedata.zig` | 1342 |  | core/Progress.zig, core/hash.zig, formats/byml.zig, game/world.zig, generator/great_fairy_rewards.zig, generator/hardcore.zig, generator/patchset.zig, logic/logic.zig, settings/settings.zig | `src/generator/gamedata.c3` (`goggles::generator::gamedata`) | done |
| 56 | `src/generator/fill.zig` | 2294 |  | core/Progress.zig, core/hash.zig, core/rng.zig, core/seedinfo.zig, game/world.zig, generator/gamedata.zig, logic/logic.zig, logic/progressive.zig, settings/settings.zig | `src/generator/fill.c3` (`goggles::generator::fill`) | done |
| 57 | `src/generator/hints.zig` | 815 |  | core/Progress.zig, core/rng.zig, formats/byml.zig, formats/evfl.zig, formats/msbt.zig, formats/sarc.zig, game/world.zig, generator/fill.zig, generator/flows.zig, generator/patchset.zig, logic/logic.zig | `src/generator/hints.c3` (`goggles::generator::hints`) | done |
| 58 | `src/core/seedchecklist.zig` | 1486 |  | core/fs.zig, core/hash.zig, formats/toml.zig, game/event_locations.zig, generator/hints.zig, logic/logic.zig, platform/gamesave.zig | `src/core/seedchecklist.c3` (`goggles::core::seedchecklist`) | done |
| 59 | `src/core/testplan.zig` | 390 |  | core/fs.zig, core/seedinfo.zig, formats/toml.zig | `src/core/testplan.c3` (`goggles::core::testplan`) | done |
| 60 | `src/formats/astc.zig` | 801 |  | - | `src/formats/astc.c3` (`goggles::formats::astc`) | done |
| 61 | `src/formats/bntx.zig` | 236 |  | core/bytes.zig | `src/formats/bntx.c3` (`goggles::formats::bntx`) | done |
| 62 | `src/formats/png.zig` | 193 |  | - | `src/formats/png.c3` (`goggles::formats::png`) | done |
| 63 | `src/game/gamecheck.zig` | 163 |  | core/Progress.zig, core/fs.zig, core/hash.zig, game/gamefiles.zig | `src/game/gamecheck.c3` (`goggles::game::gamecheck`) | done |
| 64 | `src/game/itemicons.zig` | 294 |  | core/Progress.zig, core/fs.zig, core/threads.zig, formats/astc.zig, formats/bntx.zig, formats/png.zig, game/world.zig | `src/game/itemicons.c3` (`goggles::game::itemicons`) | done |
| 65 | `src/generator/basebags.zig` | 221 |  | core/Progress.zig, formats/evfl.zig, generator/flows.zig, generator/patchset.zig | `src/generator/basebags.c3` (`goggles::generator::basebags`) | done |
| 66 | `src/generator/compressor.zig` | 118 |  | core/threads.zig, formats/zstd.zig, generator/filecache.zig | `src/generator/compressor.c3` (`goggles::generator::compressor`) | done |
| 67 | `src/generator/enemies.zig` | 705 |  | core/Progress.zig, core/rng.zig, formats/byml.zig, game/world.zig, generator/patchset.zig | `src/generator/enemies.c3` (`goggles::generator::enemies`) | done |
| 68 | `src/generator/door.zig` | 147 |  | core/Progress.zig, core/hash.zig, formats/byml.zig, generator/patchset.zig | `src/generator/door.c3` (`goggles::generator::door`) | done |
| 69 | `src/generator/faststart.zig` | 545 |  | core/Progress.zig, formats/evfl.zig, generator/flows.zig, generator/patchset.zig | `src/generator/faststart.c3` (`goggles::generator::faststart`) | done |
| 70 | `src/formats/bc1.zig` | 248 |  | - | `src/formats/bc1.c3` (`goggles::formats::bc1`) | done |
| 71 | `src/formats/bc3.zig` | 117 |  | formats/bc1.zig | `src/formats/bc3.c3` (`goggles::formats::bc3`) | done |
| 72 | `src/settings/cosmetics.zig` | 674 |  | core/fs.zig, formats/toml.zig | `src/settings/cosmetics.c3` (`goggles::settings::cosmetics`) | done |
| 73 | `src/generator/hud_colors.zig` | 234 |  | core/Progress.zig, formats/astc.zig, formats/bc1.zig, formats/bc3.zig, formats/bntx.zig, generator/patchset.zig, settings/cosmetics.zig | `src/generator/hud_colors.c3` (`goggles::generator::hud_colors`) | done |
| 74 | `src/generator/pickups.zig` | 1946 |  | core/Progress.zig, formats/ainb.zig, formats/byml.zig, formats/restbl.zig, formats/sarc.zig, game/world.zig, generator/flows.zig, generator/patchset.zig, logic/progressive.zig | `src/generator/pickups.c3` (`goggles::generator::pickups`) | done |
| 75 | `src/generator/progressive_flows.zig` | 250 |  | core/Progress.zig, formats/evfl.zig, formats/evfl_view.zig, generator/flows.zig, generator/patchset.zig, logic/progressive.zig | `src/generator/progressive_flows.c3` (`goggles::generator::progressive_flows`) | done |
| 76 | `src/generator/textpatches.zig` | 518 |  | core/Progress.zig, formats/evfl.zig, formats/msbt.zig, formats/sarc.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig, generator/progressive_flows.zig, settings/settings.zig | `src/generator/textpatches.c3` (`goggles::generator::textpatches`) | done |
| 77 | `src/generator/keyitems.zig` | 269 |  | core/Progress.zig, formats/evfl.zig, formats/msbt.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig, generator/pickups.zig, generator/textpatches.zig, logic/logic.zig | `src/generator/keyitems.c3` (`goggles::generator::keyitems`) | done |
| 78 | `src/generator/longshot_vines.zig` | 64 |  | core/Progress.zig, formats/byml.zig, game/world.zig, generator/patchset.zig | `src/generator/longshot_vines.c3` (`goggles::generator::longshot_vines`) | done |
| 79 | `src/formats/elink.zig` | 353 |  | core/bytes.zig, core/hash.zig | `src/formats/elink.c3` (`goggles::formats::elink`) | done |
| 80 | `src/generator/navi_colors.zig` | 287 |  | core/Progress.zig, formats/elink.zig, generator/patchset.zig, settings/cosmetics.zig | `src/generator/navi_colors.c3` (`goggles::generator::navi_colors`) | done |
| 81 | `src/generator/npcdialogs.zig` | 193 |  | formats/evfl.zig, game/world.zig, generator/gamedata.zig, generator/patchset.zig | `src/generator/npcdialogs.c3` (`goggles::generator::npcdialogs`) | done |
| 82 | `src/generator/npc_tables.zig` | 108 | E | generator/npcrewards.zig | `src/generator/npc_tables.c3` (`goggles::generator::npc_tables`) | done |
| 83 | `src/generator/npcrewards.zig` | 408 | E | core/Progress.zig, core/bytes.zig, formats/evfl.zig, formats/msbt.zig, formats/sarc.zig, game/world.zig, generator/fill.zig, generator/flows.zig, generator/npc_tables.zig, generator/patchset.zig, generator/progressive_flows.zig, logic/logic.zig, logic/progressive.zig | `src/generator/npcrewards.c3` (`goggles::generator::npcrewards`) | done |
| 84 | `src/generator/ocarina_handover.zig` | 285 |  | core/Progress.zig, formats/evfl.zig, generator/flows.zig, generator/patchset.zig | `src/generator/ocarina_handover.c3` (`goggles::generator::ocarina_handover`) | done |
| 85 | `src/generator/pedestal.zig` | 240 |  | core/Progress.zig, formats/ainb.zig, formats/byml.zig, formats/evfl.zig, game/world.zig, generator/flows.zig, generator/patchset.zig | `src/generator/pedestal.c3` (`goggles::generator::pedestal`) | done |
| 86 | `src/generator/progressive_pickups.zig` | 530 |  | core/Progress.zig, formats/evfl.zig, formats/msbt.zig, game/world.zig, generator/fill.zig, generator/flows.zig, generator/gamedata.zig, generator/keyitems.zig, generator/patchset.zig, generator/pickups.zig, generator/textpatches.zig, logic/logic.zig, logic/progressive.zig | `src/generator/progressive_pickups.c3` (`goggles::generator::progressive_pickups`) | done |
| 87 | `src/generator/qol.zig` | 1334 |  | core/Progress.zig, core/bytes.zig, formats/ainb.zig, formats/byml.zig, formats/evfl.zig, formats/evfl_view.zig, formats/restbl.zig, formats/sarc.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig, generator/pickups.zig, generator/progressive_flows.zig | `src/generator/qol.c3` (`goggles::generator::qol`) | done |
| 88 | `src/generator/rewardmenu.zig` | 110 |  | core/Progress.zig, formats/evfl.zig, generator/flows.zig, generator/patchset.zig | `src/generator/rewardmenu.c3` (`goggles::generator::rewardmenu`) | done |
| 89 | `src/generator/storyskip.zig` | 1315 |  | core/Progress.zig, formats/byml.zig, formats/evfl.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig | `src/generator/storyskip.c3` (`goggles::generator::storyskip`) | done |
| 90 | `src/generator/teststart.zig` | 1104 |  | core/Progress.zig, core/fs.zig, core/testplan.zig, formats/ainb.zig, formats/byml.zig, formats/evfl.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig, logic/logic.zig | `src/generator/teststart.c3` (`goggles::generator::teststart`) | done |
| 91 | `src/generator/titlelogo.zig` | 349 |  | core/Progress.zig, formats/astc.zig, formats/bntx.zig, formats/zstd.zig, game/gamefiles.zig, game/world.zig, generator/filecache.zig, generator/patchset.zig | `src/generator/titlelogo.c3` (`goggles::generator::titlelogo`) | done |
| 92 | `src/generator/tunic_colors.zig` | 811 |  | core/Progress.zig, core/threads.zig, formats/astc.zig, formats/bc1.zig, formats/bc3.zig, formats/bntx.zig, formats/restbl.zig, generator/hud_colors.zig, generator/patchset.zig, settings/cosmetics.zig | `src/generator/tunic_colors.c3` (`goggles::generator::tunic_colors`) | done |
| 93 | `src/generator/patches.zig` | 1803 |  | core/Progress.zig, core/fs.zig, formats/byml.zig, formats/evfl.zig, formats/evfl_view.zig, formats/restbl.zig, formats/sarc.zig, formats/zstd.zig, game/world.zig, generator/basebags.zig, generator/compressor.zig, generator/door.zig, generator/enemies.zig, generator/faststart.zig, generator/filecache.zig, generator/fill.zig, generator/flows.zig, generator/gamedata.zig, generator/great_fairy_rewards.zig, generator/hardcore.zig, generator/hints.zig, generator/hud_colors.zig, generator/keyitems.zig, generator/longshot_vines.zig, generator/navi_colors.zig, generator/npcdialogs.zig, generator/npcrewards.zig, generator/ocarina_handover.zig, generator/patchset.zig, generator/pedestal.zig, generator/pickups.zig, generator/progressive_flows.zig, generator/progressive_pickups.zig, generator/qol.zig, generator/rewardmenu.zig, generator/storyskip.zig, generator/teststart.zig, generator/textpatches.zig, generator/titlelogo.zig, generator/tunic_colors.zig, logic/logic.zig, logic/progressive.zig, settings/cosmetics.zig | `src/generator/patches.c3` (`goggles::generator::patches`) | done |
| 94 | `src/generator/generator.zig` | 874 |  | core/Progress.zig, core/fs.zig, core/hash.zig, core/mod_manager/root.zig, core/rng.zig, core/seedinfo.zig, core/testplan.zig, game/gamecheck.zig, game/world.zig, generator/bunny_hood_speed.zig, generator/filecache.zig, generator/fill.zig, generator/hardcore.zig, generator/hints.zig, generator/patches.zig, generator/teststart.zig, logic/logic.zig, platform/Env.zig, platform/hardcoresaves.zig, platform/longshot.zig, platform/modsfolders.zig, platform/saves.zig, settings/cosmetics.zig, settings/settings.zig, version.zig | `src/generator/generator.c3` (`goggles::generator::generator`) | done |
| 95 | `src/settings/usersettings.zig` | 403 |  | core/fs.zig, formats/toml.zig, platform/Env.zig, settings/cosmetics.zig, settings/settings.zig | `src/settings/usersettings.c3` (`goggles::settings::usersettings`) | done |
| 96 | `src/generator/testseed.zig` | 200 |  | core/fs.zig, core/seedinfo.zig, core/testplan.zig, generator/generator.zig, platform/longshot.zig, settings/cosmetics.zig, settings/settings.zig, settings/usersettings.zig | `src/generator/testseed.c3` (`goggles::generator::testseed`) | done |
| 97 | `src/generator/tunic_preview.zig` | 327 |  | core/Progress.zig, core/fs.zig, core/threads.zig, formats/zstd.zig, game/gamefiles.zig, generator/tunic_colors.zig, settings/cosmetics.zig | `src/generator/tunic_preview.c3` (`goggles::generator::tunic_preview`) | done |
| 98 | `src/platform/OverlaySettings.zig` | 310 |  | formats/toml.zig | `src/platform/overlay_settings.c3` (`goggles::platform::overlay_settings`) | done |
| 99 | `src/platform/updater.zig` | 639 |  | platform/host.zig, version.zig | `src/platform/updater.c3` (`goggles::platform::updater`) | done |
| 100 | `src/settings/custompresets.zig` | 232 |  | core/fs.zig, formats/toml.zig, platform/Env.zig, settings/settings.zig | `src/settings/custompresets.c3` (`goggles::settings::custompresets`) | done |
| 101 | `src/ui/pagecheck.zig` | 332 |  | core/seedchecklist.zig, platform/OverlaySettings.zig, settings/cosmetics.zig, settings/settings.zig | `src/ui/pagecheck.c3` (`goggles::ui::pagecheck`) | done |
| 102 | `src/engine.zig` | 151 |  | core/Progress.zig, core/bytes.zig, core/crashlog.zig, core/error_context.zig, core/error_log.zig, core/error_messages.zig, core/fs.zig, core/hash.zig, core/mod_manager/root.zig, core/rng.zig, core/seedchecklist.zig, core/seedinfo.zig, core/testplan.zig, core/threads.zig, formats/ainb.zig, formats/astc.zig, formats/bntx.zig, formats/byml.zig, formats/evfl.zig, formats/evfl_view.zig, formats/msbt.zig, formats/nup.zig, formats/png.zig, formats/restbl.zig, formats/sarc.zig, formats/toml.zig, formats/zstd.zig, game/event_locations.zig, game/gamecheck.zig, game/gamefiles.zig, game/itemicons.zig, game/world.zig, generator/basebags.zig, generator/bunny_hood_speed.zig, generator/compressor.zig, generator/enemies.zig, generator/filecache.zig, generator/fill.zig, generator/gamedata.zig, generator/generator.zig, generator/great_fairy_rewards.zig, generator/hints.zig, generator/hud_colors.zig, generator/navi_colors.zig, generator/npcdialogs.zig, generator/npcrewards.zig, generator/ocarina_handover.zig, generator/patches.zig, generator/patchset.zig, generator/pedestal.zig, generator/progressive_flows.zig, generator/progressive_pickups.zig, generator/storyskip.zig, generator/testseed.zig, generator/teststart.zig, generator/textpatches.zig, generator/titlelogo.zig, generator/tunic_colors.zig, generator/tunic_preview.zig, logic/logic.zig, logic/progressive.zig, platform/Env.zig, platform/OverlaySettings.zig, platform/gamesave.zig, platform/hardcoresaves.zig, platform/host.zig, platform/launcher.zig, platform/longshot.zig, platform/modsfolders.zig, platform/overlayinstall.zig, platform/saves.zig, platform/updater.zig, settings/cosmetics.zig, settings/custompresets.zig, settings/settings.zig, settings/usersettings.zig, ui/pagecheck.zig, version.zig | `src/engine.c3` (`goggles::engine`) | done |
| 103 | `src/cli.zig` | 655 |  | engine.zig | `src/cli.c3` (`goggles::cli`) | done |
| 104 | `src/platform/elevation.zig` | 290 |  | platform/host.zig | `src/platform/elevation.c3` (`goggles::platform::elevation`) | done |
| 105 | `src/launcher_flow.zig` | 348 |  | platform/elevation.zig, platform/updater.zig, version.zig | `src/launcher_flow.c3` (`goggles::launcher_flow`) | done |
| 106 | `src/launcher_splash_model.zig` | 112 |  | launcher_flow.zig | `src/launcher_splash_model.c3` (`goggles::launcher_splash_model`) | done |
| 107 | `src/launcher.zig` | 83 |  | launcher_flow.zig, launcher_splash_model.zig, version.zig | `src/launcher.c3` (`goggles::launcher`) | done |
| 108 | `src/ui/themes.zig` | 159 |  | - | `src/ui/themes.c3` (`goggles::ui::themes`) | done |
| 109 | `src/ui/wallpaper.zig` | 87 |  | - | `src/ui/wallpaper.c3` (`goggles::ui::wallpaper`) | done |
| 110 | `src/launcher_window.zig` | 278 |  | formats/toml.zig, launcher_flow.zig, launcher_splash_model.zig, ui/themes.zig, ui/wallpaper.zig, version.zig | `src/launcher_window.c3` (`goggles::launcher_window`) | done |
| 111 | `src/ui/AutoDetectBox.zig` | 70 |  | engine.zig | `src/ui/auto_detect_box.c3` (`goggles::ui::auto_detect_box`) | done |
| 112 | `src/ui/ErrorBox.zig` | 142 |  | engine.zig | `src/ui/error_box.c3` (`goggles::ui::error_box`) | done |
| 113 | `src/ui/SearchPicker.zig` | 330 |  | ui/themes.zig | `src/ui/search_picker.c3` (`goggles::ui::search_picker`) | done |
| 114 | `src/ui/layout.zig` | 175 |  | engine.zig | `src/ui/layout.c3` (`goggles::ui::layout`) | done |
| 115 | `src/ui/App.zig` | 2261 | F | engine.zig, ui/AutoDetectBox.zig, ui/ChecklistTab.zig, ui/CosmeticsTab.zig, ui/ErrorBox.zig, ui/ModManagerTab.zig, ui/SearchPicker.zig, ui/TestSeedsTab.zig, ui/UiScript.zig, ui/layout.zig, ui/themes.zig, ui/wallpaper.zig | `src/ui/app.c3` (`goggles::ui::app`) | done |
| 116 | `src/ui/ChecklistTab.zig` | 1077 | F | engine.zig, ui/App.zig, ui/themes.zig | `src/ui/checklist_tab.c3` (`goggles::ui::checklist_tab`) | done |
| 117 | `src/ui/CosmeticsTab.zig` | 438 | F | engine.zig, ui/App.zig, ui/TunicPreviewPopup.zig | `src/ui/cosmetics_tab.c3` (`goggles::ui::cosmetics_tab`) | done |
| 118 | `src/ui/ModInstallChooser.zig` | 305 | F | engine.zig, ui/App.zig, ui/themes.zig | `src/ui/mod_install_chooser.c3` (`goggles::ui::mod_install_chooser`) | done |
| 119 | `src/ui/ModManagerTab.zig` | 1576 | F | engine.zig, ui/App.zig, ui/ModInstallChooser.zig, ui/themes.zig | `src/ui/mod_manager_tab.c3` (`goggles::ui::mod_manager_tab`) | done |
| 120 | `src/ui/TestSeedsTab.zig` | 1016 | F | engine.zig, ui/App.zig, ui/SearchPicker.zig | `src/ui/test_seeds_tab.c3` (`goggles::ui::test_seeds_tab`) | done |
| 121 | `src/ui/TunicPreviewPopup.zig` | 282 | F | engine.zig, ui/App.zig | `src/ui/tunic_preview_popup.c3` (`goggles::ui::tunic_preview_popup`) | done |
| 122 | `src/ui/UiScript.zig` | 540 | F | engine.zig, ui/App.zig | `src/ui/ui_script.c3` (`goggles::ui::ui_script`) | done |
| 123 | `src/main.zig` | 69 |  | engine.zig, ui/App.zig | `src/main.c3` (`goggles`) | done |
| 124 | `src/overlay/OverlayModel.zig` | 692 |  | engine.zig | `src/overlay/overlay_model.c3` (`goggles::overlay::overlay_model`) | done |
| 125 | `src/overlay/overlay_library.zig` | 318 |  | engine.zig, overlay/OverlayModel.zig | `src/overlay/overlay_library.c3` (`goggles::overlay::overlay_library`) | done |
| 126 | `src/overlay/platform/windows/winmm_proxy.zig` | 203 |  | - | `src/overlay/platform/windows/winmm_proxy.c3` (`goggles::overlay::platform::windows::winmm_proxy`) | done |
