# Zig-to-C3 Translation Progress

One Zig module per thread, in this order (bottom-up by imports, from the Zig reference at release 0.8.9, commit `2cb4a86`;
`@import("engine")` counts as importing `src/engine.zig`). The `string` module is the Zig String wrapper (vendor/string):
in C3 it maps to `String`/`DString`. Zig allows circular imports; where a module imports one further down the list,
translate that cycle in the same thread or leave a clearly marked stub that the later thread replaces.

Status: `todo`, `done`, `stub` (placeholder only), `n/a` (not needed in C3, with a reason).

| # | Zig module | Lines | Imports (project) | C3 file | Status |
|---|---|---|---|---|---|
| 1 | `src/version.zig` | 30 | - | | todo |
| 2 | `src/core/Progress.zig` | 66 | - | | todo |
| 3 | `src/core/bytes.zig` | 176 | - | | todo |
| 4 | `src/core/error_context.zig` | 37 | - | | todo |
| 5 | `src/core/error_messages.zig` | 267 | - | | todo |
| 6 | `src/core/hash.zig` | 94 | - | | todo |
| 7 | `src/core/seedinfo.zig` | 154 | - | | todo |
| 8 | `src/core/threads.zig` | 34 | - | | todo |
| 9 | `src/formats/astc.zig` | 801 | - | | todo |
| 10 | `src/formats/bc1.zig` | 248 | - | | todo |
| 11 | `src/formats/png.zig` | 193 | - | | todo |
| 12 | `src/formats/toml.zig` | 334 | - | | todo |
| 13 | `src/logic/progressive.zig` | 142 | - | | todo |
| 14 | `src/platform/host.zig` | 49 | - | | todo |
| 15 | `src/settings/startinventory.zig` | 173 | - | | todo |
| 16 | `src/ui/themes.zig` | 159 | - | | todo |
| 17 | `src/ui/wallpaper.zig` | 87 | - | | todo |
| 18 | `src/core/mod_manager/diff_engine.zig` | 412 | - | | todo |
| 19 | `src/overlay/platform/windows/winmm_proxy.zig` | 203 | - | | todo |
| 20 | `src/core/crashlog.zig` | 142 | version.zig | | todo |
| 21 | `src/core/fs.zig` | 280 | platform/host.zig | | todo |
| 22 | `src/core/rng.zig` | 60 | core/hash.zig | | todo |
| 23 | `src/formats/ainb.zig` | 80 | core/bytes.zig | | todo |
| 24 | `src/formats/bc3.zig` | 117 | formats/bc1.zig | | todo |
| 25 | `src/formats/bntx.zig` | 236 | core/bytes.zig | | todo |
| 26 | `src/formats/byml.zig` | 762 | core/bytes.zig | | todo |
| 27 | `src/formats/elink.zig` | 353 | core/bytes.zig, core/hash.zig | | todo |
| 28 | `src/formats/evfl.zig` | 1509 | core/bytes.zig | | todo |
| 29 | `src/formats/evfl_view.zig` | 360 | core/bytes.zig | | todo |
| 30 | `src/formats/msbt.zig` | 286 | core/bytes.zig | | todo |
| 31 | `src/formats/restbl.zig` | 121 | core/bytes.zig, core/hash.zig | | todo |
| 32 | `src/formats/sarc.zig` | 217 | core/bytes.zig, core/hash.zig | | todo |
| 33 | `src/platform/OverlaySettings.zig` | 310 | formats/toml.zig | | todo |
| 34 | `src/platform/elevation.zig` | 290 | platform/host.zig | | todo |
| 35 | `src/platform/updater.zig` | 639 | platform/host.zig, version.zig | | todo |
| 36 | `src/ui/SearchPicker.zig` | 330 | ui/themes.zig | | todo |
| 37 | `src/launcher_flow.zig` | 348 | platform/elevation.zig, platform/updater.zig, version.zig | | todo |
| 38 | `src/core/error_log.zig` | 122 | core/crashlog.zig, core/error_context.zig, version.zig | | todo |
| 39 | `src/core/testplan.zig` | 390 | core/fs.zig, core/seedinfo.zig, formats/toml.zig | | todo |
| 40 | `src/formats/zstd.zig` | 347 | core/threads.zig, formats/sarc.zig | | todo |
| 41 | `src/platform/Env.zig` | 51 | core/fs.zig | | todo |
| 42 | `src/settings/cosmetics.zig` | 674 | core/fs.zig, formats/toml.zig | | todo |
| 43 | `src/core/mod_manager/archive.zig` | 562 | core/fs.zig, core/threads.zig | | todo |
| 44 | `src/core/mod_manager/diff_index.zig` | 235 | core/fs.zig, core/mod_manager/diff_engine.zig | | todo |
| 45 | `src/core/mod_manager/manifest.zig` | 527 | core/fs.zig, core/hash.zig, core/mod_manager/diff_engine.zig | | todo |
| 46 | `src/launcher_splash_model.zig` | 112 | launcher_flow.zig | | todo |
| 47 | `src/formats/nup.zig` | 383 | core/bytes.zig, core/hash.zig, formats/zstd.zig | | todo |
| 48 | `src/generator/filecache.zig` | 412 | core/fs.zig, core/hash.zig, formats/zstd.zig | | todo |
| 49 | `src/platform/longshot.zig` | 666 | core/fs.zig, platform/Env.zig | | todo |
| 50 | `src/launcher.zig` | 83 | launcher_flow.zig, launcher_splash_model.zig, version.zig | | todo |
| 51 | `src/launcher_window.zig` | 278 | formats/toml.zig, launcher_flow.zig, launcher_splash_model.zig, ui/themes.zig, ui/wallpaper.zig, version.zig | | todo |
| 52 | `src/game/gamefiles.zig` | 474 | core/Progress.zig, core/fs.zig, core/hash.zig, formats/nup.zig, platform/host.zig | | todo |
| 53 | `src/generator/compressor.zig` | 118 | core/threads.zig, formats/zstd.zig, generator/filecache.zig | | todo |
| 54 | `src/game/gamecheck.zig` | 163 | core/Progress.zig, core/fs.zig, core/hash.zig, game/gamefiles.zig | | todo |
| 55 | `src/core/mod_manager/vanilla_cache.zig` | 141 | core/Progress.zig, core/fs.zig, core/hash.zig, core/mod_manager/diff_index.zig, formats/zstd.zig, game/gamefiles.zig | | todo |
| 56 | `src/core/mod_manager/install_tree.zig` | 220 | core/mod_manager/archive.zig, core/mod_manager/vanilla_cache.zig | | todo |
| 57 | `src/cli.zig` | 655 | engine.zig | | todo |
| 58 | `src/core/mod_manager/root.zig` | 27 | core/mod_manager/archive.zig, core/mod_manager/diff_engine.zig, core/mod_manager/diff_index.zig, core/mod_manager/install_tree.zig, core/mod_manager/manager.zig, core/mod_manager/manifest.zig, core/mod_manager/vanilla_cache.zig | | todo |
| 59 | `src/game/event_locations.zig` | 755 | game/world.zig | | todo |
| 60 | `src/game/itemicons.zig` | 294 | core/Progress.zig, core/fs.zig, core/threads.zig, formats/astc.zig, formats/bntx.zig, formats/png.zig, game/world.zig | | todo |
| 61 | `src/game/world.zig` | 1592 | core/Progress.zig, core/fs.zig, formats/byml.zig, formats/evfl_view.zig, formats/msbt.zig, formats/sarc.zig, formats/zstd.zig, game/event_locations.zig, game/gamefiles.zig, logic/logic.zig, logic/progressive.zig | | todo |
| 62 | `src/generator/patchset.zig` | 169 | game/world.zig, generator/filecache.zig | | todo |
| 63 | `src/generator/door.zig` | 147 | core/Progress.zig, core/hash.zig, formats/byml.zig, generator/patchset.zig | | todo |
| 64 | `src/generator/enemies.zig` | 705 | core/Progress.zig, core/rng.zig, formats/byml.zig, game/world.zig, generator/patchset.zig | | todo |
| 65 | `src/generator/flows.zig` | 119 | core/Progress.zig, formats/evfl.zig, generator/patchset.zig | | todo |
| 66 | `src/generator/hud_colors.zig` | 234 | core/Progress.zig, formats/astc.zig, formats/bc1.zig, formats/bc3.zig, formats/bntx.zig, generator/patchset.zig, settings/cosmetics.zig | | todo |
| 67 | `src/generator/longshot_vines.zig` | 64 | core/Progress.zig, formats/byml.zig, game/world.zig, generator/patchset.zig | | todo |
| 68 | `src/generator/navi_colors.zig` | 287 | core/Progress.zig, formats/elink.zig, generator/patchset.zig, settings/cosmetics.zig | | todo |
| 69 | `src/generator/titlelogo.zig` | 349 | core/Progress.zig, formats/astc.zig, formats/bntx.zig, formats/zstd.zig, game/gamefiles.zig, game/world.zig, generator/filecache.zig, generator/patchset.zig | | todo |
| 70 | `src/generator/basebags.zig` | 221 | core/Progress.zig, formats/evfl.zig, generator/flows.zig, generator/patchset.zig | | todo |
| 71 | `src/generator/faststart.zig` | 545 | core/Progress.zig, formats/evfl.zig, generator/flows.zig, generator/patchset.zig | | todo |
| 72 | `src/generator/great_fairy_rewards.zig` | 334 | core/Progress.zig, formats/evfl.zig, game/event_locations.zig, generator/flows.zig, generator/patchset.zig | | todo |
| 73 | `src/generator/ocarina_handover.zig` | 285 | core/Progress.zig, formats/evfl.zig, generator/flows.zig, generator/patchset.zig | | todo |
| 74 | `src/generator/pedestal.zig` | 240 | core/Progress.zig, formats/ainb.zig, formats/byml.zig, formats/evfl.zig, game/world.zig, generator/flows.zig, generator/patchset.zig | | todo |
| 75 | `src/generator/pickups.zig` | 1946 | core/Progress.zig, formats/ainb.zig, formats/byml.zig, formats/restbl.zig, formats/sarc.zig, game/world.zig, generator/flows.zig, generator/patchset.zig, logic/progressive.zig | | todo |
| 76 | `src/generator/progressive_flows.zig` | 250 | core/Progress.zig, formats/evfl.zig, formats/evfl_view.zig, generator/flows.zig, generator/patchset.zig, logic/progressive.zig | | todo |
| 77 | `src/generator/rewardmenu.zig` | 110 | core/Progress.zig, formats/evfl.zig, generator/flows.zig, generator/patchset.zig | | todo |
| 78 | `src/generator/tunic_colors.zig` | 811 | core/Progress.zig, core/threads.zig, formats/astc.zig, formats/bc1.zig, formats/bc3.zig, formats/bntx.zig, formats/restbl.zig, generator/hud_colors.zig, generator/patchset.zig, settings/cosmetics.zig | | todo |
| 79 | `src/generator/tunic_preview.zig` | 327 | core/Progress.zig, core/fs.zig, core/threads.zig, formats/zstd.zig, game/gamefiles.zig, generator/tunic_colors.zig, settings/cosmetics.zig | | todo |
| 80 | `src/generator/bunny_hood_speed.zig` | 304 | core/fs.zig, settings/settings.zig | | todo |
| 81 | `src/generator/hardcore.zig` | 1044 | core/Progress.zig, core/bytes.zig, formats/ainb.zig, formats/byml.zig, formats/evfl.zig, formats/restbl.zig, formats/sarc.zig, game/world.zig, generator/bunny_hood_speed.zig, generator/flows.zig, generator/patchset.zig, platform/hardcoresaves.zig | | todo |
| 82 | `src/generator/npc_tables.zig` | 108 | generator/npcrewards.zig | | todo |
| 83 | `src/generator/npcdialogs.zig` | 193 | formats/evfl.zig, game/world.zig, generator/gamedata.zig, generator/patchset.zig | | todo |
| 84 | `src/generator/qol.zig` | 1334 | core/Progress.zig, core/bytes.zig, formats/ainb.zig, formats/byml.zig, formats/evfl.zig, formats/evfl_view.zig, formats/restbl.zig, formats/sarc.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig, generator/pickups.zig, generator/progressive_flows.zig | | todo |
| 85 | `src/generator/storyskip.zig` | 1315 | core/Progress.zig, formats/byml.zig, formats/evfl.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig | | todo |
| 86 | `src/logic/logic.zig` | 1383 | settings/settings.zig | | todo |
| 87 | `src/generator/gamedata.zig` | 1342 | core/Progress.zig, core/hash.zig, formats/byml.zig, game/world.zig, generator/great_fairy_rewards.zig, generator/hardcore.zig, generator/patchset.zig, logic/logic.zig, settings/settings.zig | | todo |
| 88 | `src/generator/teststart.zig` | 1104 | core/Progress.zig, core/fs.zig, core/testplan.zig, formats/ainb.zig, formats/byml.zig, formats/evfl.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig, logic/logic.zig | | todo |
| 89 | `src/generator/fill.zig` | 2294 | core/Progress.zig, core/hash.zig, core/rng.zig, core/seedinfo.zig, game/world.zig, generator/gamedata.zig, logic/logic.zig, logic/progressive.zig, settings/settings.zig | | todo |
| 90 | `src/generator/hints.zig` | 815 | core/Progress.zig, core/rng.zig, formats/byml.zig, formats/evfl.zig, formats/msbt.zig, formats/sarc.zig, game/world.zig, generator/fill.zig, generator/flows.zig, generator/patchset.zig, logic/logic.zig | | todo |
| 91 | `src/generator/npcrewards.zig` | 408 | core/Progress.zig, core/bytes.zig, formats/evfl.zig, formats/msbt.zig, formats/sarc.zig, game/world.zig, generator/fill.zig, generator/flows.zig, generator/npc_tables.zig, generator/patchset.zig, generator/progressive_flows.zig, logic/logic.zig, logic/progressive.zig | | todo |
| 92 | `src/core/seedchecklist.zig` | 1486 | core/fs.zig, core/hash.zig, formats/toml.zig, game/event_locations.zig, generator/hints.zig, logic/logic.zig, platform/gamesave.zig | | todo |
| 93 | `src/generator/keyitems.zig` | 269 | core/Progress.zig, formats/evfl.zig, formats/msbt.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig, generator/pickups.zig, generator/textpatches.zig, logic/logic.zig | | todo |
| 94 | `src/generator/progressive_pickups.zig` | 530 | core/Progress.zig, formats/evfl.zig, formats/msbt.zig, game/world.zig, generator/fill.zig, generator/flows.zig, generator/gamedata.zig, generator/keyitems.zig, generator/patchset.zig, generator/pickups.zig, generator/textpatches.zig, logic/logic.zig, logic/progressive.zig | | todo |
| 95 | `src/generator/patches.zig` | 1803 | core/Progress.zig, core/fs.zig, formats/byml.zig, formats/evfl.zig, formats/evfl_view.zig, formats/restbl.zig, formats/sarc.zig, formats/zstd.zig, game/world.zig, generator/basebags.zig, generator/compressor.zig, generator/door.zig, generator/enemies.zig, generator/faststart.zig, generator/filecache.zig, generator/fill.zig, generator/flows.zig, generator/gamedata.zig, generator/great_fairy_rewards.zig, generator/hardcore.zig, generator/hints.zig, generator/hud_colors.zig, generator/keyitems.zig, generator/longshot_vines.zig, generator/navi_colors.zig, generator/npcdialogs.zig, generator/npcrewards.zig, generator/ocarina_handover.zig, generator/patchset.zig, generator/pedestal.zig, generator/pickups.zig, generator/progressive_flows.zig, generator/progressive_pickups.zig, generator/qol.zig, generator/rewardmenu.zig, generator/storyskip.zig, generator/teststart.zig, generator/textpatches.zig, generator/titlelogo.zig, generator/tunic_colors.zig, logic/logic.zig, logic/progressive.zig, settings/cosmetics.zig | | todo |
| 96 | `src/generator/textpatches.zig` | 518 | core/Progress.zig, formats/evfl.zig, formats/msbt.zig, formats/sarc.zig, game/world.zig, generator/flows.zig, generator/gamedata.zig, generator/patchset.zig, generator/progressive_flows.zig, settings/settings.zig | | todo |
| 97 | `src/overlay/OverlayModel.zig` | 692 | engine.zig | | todo |
| 98 | `src/overlay/overlay_library.zig` | 318 | engine.zig, overlay/OverlayModel.zig | | todo |
| 99 | `src/platform/gamesave.zig` | 550 | core/fs.zig, core/hash.zig, platform/Env.zig, platform/saves.zig | | todo |
| 100 | `src/platform/hardcoresaves.zig` | 536 | core/fs.zig, core/hash.zig, platform/Env.zig, platform/gamesave.zig, platform/saves.zig | | todo |
| 101 | `src/platform/modsfolders.zig` | 626 | core/fs.zig, game/gamefiles.zig, platform/Env.zig, platform/host.zig, platform/longshot.zig, platform/saves.zig | | todo |
| 102 | `src/platform/saves.zig` | 749 | core/fs.zig, core/seedinfo.zig, game/gamefiles.zig, platform/Env.zig, platform/longshot.zig, platform/modsfolders.zig | | todo |
| 103 | `src/core/mod_manager/manager.zig` | 2661 | core/Progress.zig, core/fs.zig, core/hash.zig, core/mod_manager/archive.zig, core/mod_manager/diff_engine.zig, core/mod_manager/diff_index.zig, core/mod_manager/manifest.zig, core/mod_manager/vanilla_cache.zig, core/threads.zig, formats/zstd.zig, platform/Env.zig, platform/longshot.zig, platform/modsfolders.zig, platform/overlayinstall.zig, platform/saves.zig | | todo |
| 104 | `src/generator/generator.zig` | 874 | core/Progress.zig, core/fs.zig, core/hash.zig, core/mod_manager/root.zig, core/rng.zig, core/seedinfo.zig, core/testplan.zig, game/gamecheck.zig, game/world.zig, generator/bunny_hood_speed.zig, generator/filecache.zig, generator/fill.zig, generator/hardcore.zig, generator/hints.zig, generator/patches.zig, generator/teststart.zig, logic/logic.zig, platform/Env.zig, platform/hardcoresaves.zig, platform/longshot.zig, platform/modsfolders.zig, platform/saves.zig, settings/cosmetics.zig, settings/settings.zig, version.zig | | todo |
| 105 | `src/platform/launcher.zig` | 539 | core/fs.zig, platform/Env.zig, platform/host.zig, platform/longshot.zig, platform/overlayinstall.zig, platform/saves.zig | | todo |
| 106 | `src/platform/overlayinstall.zig` | 773 | core/fs.zig, formats/toml.zig, platform/Env.zig, platform/host.zig, platform/launcher.zig, platform/longshot.zig, platform/saves.zig | | todo |
| 107 | `src/settings/custompresets.zig` | 232 | core/fs.zig, formats/toml.zig, platform/Env.zig, settings/settings.zig | | todo |
| 108 | `src/settings/randomize.zig` | 216 | core/rng.zig, settings/settings.zig, settings/startinventory.zig | | todo |
| 109 | `src/settings/settings.zig` | 734 | settings/randomize.zig, settings/startinventory.zig, settings/table.zig | | todo |
| 110 | `src/settings/table.zig` | 1851 | settings/settings.zig | | todo |
| 111 | `src/settings/usersettings.zig` | 403 | core/fs.zig, formats/toml.zig, platform/Env.zig, settings/cosmetics.zig, settings/settings.zig | | todo |
| 112 | `src/ui/pagecheck.zig` | 332 | core/seedchecklist.zig, platform/OverlaySettings.zig, settings/cosmetics.zig, settings/settings.zig | | todo |
| 113 | `src/generator/testseed.zig` | 200 | core/fs.zig, core/seedinfo.zig, core/testplan.zig, generator/generator.zig, platform/longshot.zig, settings/cosmetics.zig, settings/settings.zig, settings/usersettings.zig | | todo |
| 114 | `src/engine.zig` | 151 | core/Progress.zig, core/bytes.zig, core/crashlog.zig, core/error_context.zig, core/error_log.zig, core/error_messages.zig, core/fs.zig, core/hash.zig, core/mod_manager/root.zig, core/rng.zig, core/seedchecklist.zig, core/seedinfo.zig, core/testplan.zig, core/threads.zig, formats/ainb.zig, formats/astc.zig, formats/bntx.zig, formats/byml.zig, formats/evfl.zig, formats/evfl_view.zig, formats/msbt.zig, formats/nup.zig, formats/png.zig, formats/restbl.zig, formats/sarc.zig, formats/toml.zig, formats/zstd.zig, game/event_locations.zig, game/gamecheck.zig, game/gamefiles.zig, game/itemicons.zig, game/world.zig, generator/basebags.zig, generator/bunny_hood_speed.zig, generator/compressor.zig, generator/enemies.zig, generator/filecache.zig, generator/fill.zig, generator/gamedata.zig, generator/generator.zig, generator/great_fairy_rewards.zig, generator/hints.zig, generator/hud_colors.zig, generator/navi_colors.zig, generator/npcdialogs.zig, generator/npcrewards.zig, generator/ocarina_handover.zig, generator/patches.zig, generator/patchset.zig, generator/pedestal.zig, generator/progressive_flows.zig, generator/progressive_pickups.zig, generator/storyskip.zig, generator/testseed.zig, generator/teststart.zig, generator/textpatches.zig, generator/titlelogo.zig, generator/tunic_colors.zig, generator/tunic_preview.zig, logic/logic.zig, logic/progressive.zig, platform/Env.zig, platform/OverlaySettings.zig, platform/gamesave.zig, platform/hardcoresaves.zig, platform/host.zig, platform/launcher.zig, platform/longshot.zig, platform/modsfolders.zig, platform/overlayinstall.zig, platform/saves.zig, platform/updater.zig, settings/cosmetics.zig, settings/custompresets.zig, settings/settings.zig, settings/usersettings.zig, ui/pagecheck.zig, version.zig | | todo |
| 115 | `src/ui/AutoDetectBox.zig` | 70 | engine.zig | | todo |
| 116 | `src/ui/ErrorBox.zig` | 142 | engine.zig | | todo |
| 117 | `src/ui/layout.zig` | 175 | engine.zig | | todo |
| 118 | `src/main.zig` | 69 | engine.zig, ui/App.zig | | todo |
| 119 | `src/ui/ChecklistTab.zig` | 1077 | engine.zig, ui/App.zig, ui/themes.zig | | todo |
| 120 | `src/ui/ModInstallChooser.zig` | 305 | engine.zig, ui/App.zig, ui/themes.zig | | todo |
| 121 | `src/ui/ModManagerTab.zig` | 1576 | engine.zig, ui/App.zig, ui/ModInstallChooser.zig, ui/themes.zig | | todo |
| 122 | `src/ui/TestSeedsTab.zig` | 1016 | engine.zig, ui/App.zig, ui/SearchPicker.zig | | todo |
| 123 | `src/ui/TunicPreviewPopup.zig` | 282 | engine.zig, ui/App.zig | | todo |
| 124 | `src/ui/CosmeticsTab.zig` | 438 | engine.zig, ui/App.zig, ui/TunicPreviewPopup.zig | | todo |
| 125 | `src/ui/App.zig` | 2261 | engine.zig, ui/AutoDetectBox.zig, ui/ChecklistTab.zig, ui/CosmeticsTab.zig, ui/ErrorBox.zig, ui/ModManagerTab.zig, ui/SearchPicker.zig, ui/TestSeedsTab.zig, ui/UiScript.zig, ui/layout.zig, ui/themes.zig, ui/wallpaper.zig | | todo |
| 126 | `src/ui/UiScript.zig` | 540 | engine.zig, ui/App.zig | | todo |
