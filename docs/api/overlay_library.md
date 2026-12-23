# goggles::overlay::overlay_library (row 125): src/overlay/overlay_library.zig -> src/overlay/overlay_library.c3

The overlay library's model part: the C functions of `overlay_model_api.h` (Zig: src/overlay/overlay_model_api.h, which
the C++ view and Vulkan layer called; now the C3 egui view and layer call them), over one `OverlayModel`
(docs/api/overlay_model.md).

## Building it

Since the egui overlay (branch dev-egui) the whole overlay is C3: the Vulkan layer and its painter
(`src/overlay/layer`), the egui view (`src/overlay/overlay_view.c3`, `overlay_view_map.c3`) and the input
(`src/overlay/platform`) call these functions as `overlay_library::goggles_overlay_*` and are built into the same
library by the `overlay` (Windows) and `overlay-linux` targets with the feature `GOGGLES_OVERLAY_LAYER`. The history
below is how it was built while the layer and view were C++.

In Zig, `build.zig` (`addGameOverlay`) linked this file, the model, the C++ Vulkan layer and view, the platform input
files and Dear ImGui into one library: `goggles_overlay.dll` (Windows, always x86_64) or `libgoggles_overlay.so` (Linux).
"Install to game" copies that library.

The C++ half (vulkan_layer.cpp, overlay_view.cpp, platform/*, vendor/imgui, vendor/Vulkan-Headers) was removed once the
C3 egui overlay replaced it. The model can still be built alone, under a name of its own:

- `c3c build overlay-model` writes `build/overlay/goggles_overlay_model.dll` (and `goggles_overlay_model.lib`, sent
  there with `/IMPLIB`). The target is Windows x64, O3, no debug info and no Raven. Its sources are the engine's folders
  as for `cli`, because seedchecklist needs the generator.
- The feature `GOGGLES_OVERLAY_LIBRARY` turns on the file's second section (`@feat(GOGGLES_OVERLAY_LIBRARY)`). It holds
  the library's one model, its start and the 25 exported functions. The randomizer's own programs and the tests
  compile only the first section, so they export nothing.
- It is deliberately **not** called goggles_overlay.dll. A layer library without `vkNegotiateLoaderLayerInterfaceVersion`,
  `vkGetInstanceProcAddr` and `vkGetDeviceProcAddr` would make the Vulkan loader refuse the layer, and the game's Vulkan
  would fail to start.
- Not yet built: the Linux `.so`. Zig built one, with a version script that exported only `vk*` and `goggles_overlay_*`.

## Exports and ABI (checked against the Zig-built goggles_overlay.dll)

- `llvm-readobj --coff-exports`: the C3 DLL exports exactly the 25 `goggles_overlay_*` names Zig's exports. Zig's
  DLL also has the three `vk*` entry points, from its C++ layer.
- Layout: `Text` 16 bytes, `Area` 48, `Check` 40, `TrackerEntry` 88 (`group` at 52, `dungeon_rank` at 80), `Settings`
  32 (`windows_leave_game` at 3, `menu_hotkey_index` at 16, `window_opacity` at 28). Zig asserted these at compile time.
  The sizes are `$assert`ed here. C3 0.8.6 has no compile-time member offset, so
  `the_c_types_have_the_layout_the_view_reads` checks the offsets.
- Texts are never a null pointer: an empty text is `""` (`text_of`).

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Text`, `Area`, `Check`, `TrackerEntry`, `Settings` (extern structs) | the same names (C3 structs have C layout) |
| `Text.of(slice)` | `text_of(String) -> Text` |
| `trackerDungeonOf(id) ?TrackerDungeon` | `tracker_dungeon_of(String) -> TrackerDungeon?` (fault `NOT_A_DUNGEON_ENTRY`) |
| each `export fn goggles_overlay_x` | the same exported name. Its body is a function of an `OverlayModel*` in the first section, so tests can run it: `status_text_of`, `save_status_text_of`, `notice_text_of`, `seed_name_of`, `done_count_of`, `track_save_of`, `area_count_of`, `area_of`, `check_count_of`, `check_of`, `tracker_entry_of`, `notes_of`, `settings_of`, `overlay_settings_from`, `hotkey_name_text` |
| the `switch` in `goggles_overlay_send` | `message_of(CInt, usz, bool) -> Message?` (fault `NOT_A_MESSAGE`: dropped) and the `MESSAGE_*` numbers |
| `gpa = std.heap.c_allocator` | `mem` (C3's heap allocator is malloc) |
| `std.atomic.Value(bool)` + `swap` | `Atomic{bool}` + `compare_exchange` |
| `std.process.Environ.createMap(processEnviron(), gpa)` | `env::process_environment_variables(mem)` |
| `std.Thread.spawn(...).detach()` | `Thread.create(&overlay_model::follow_files_thread, &model)` + `detach()` |

## Differences from Zig

- **Scratch memory on the game's threads.** Every exported function starts with `allow_scratch_memory_on_this_thread()`.
  It sets `allocators::auto_create_temp`, so the calling thread makes its `tmem` the first time it needs one. C3
  makes scratch memory by itself only on the main thread of a C3 program, and a library inside the game has none.
  Without this, the first call that touched `tmem` (`string::format`, any `@pool`) aborted the game. The parity run
  found this. Each calling thread keeps its scratch memory until the thread ends.
- `app_dir` points at the model's own copy of the overlay folder. Zig's pointed at the caller's bytes, which the view
  frees after `goggles_overlay_model_start` returns. Nothing in the overlay reads `app_dir` today.
- The log line for a thread that couldn't start prints C3's fault name, not Zig's error name.

## Tests

`test/overlay/overlay_library_test.c3`: Zig's test (maps, compasses and keys know their dungeon), plus the rank of
the key-only dungeons (16, 17, as Zig: 10 map dungeons + their place in `logic::KEY_DUNGEONS`), the C layout, the
message numbers, empty texts and hotkey names, and the exported functions' bodies on a test model. That covers no
checklist, a checklist, Track save's line, a dungeon key button, and indexes past the end leaving `out` alone.

## Parity with Zig

This used `overlay-parity-driver.py <dll> <root> <transcript> <main|noconfig|badconfig|nomods>` from the side-session
notes folder. It loads one DLL with ctypes in a child process (HOS_MODS set) and builds a fresh scratch tree. The
tree has the overlay folder with its config, the randomizer folder with overlay_settings.toml and icons, an
emulator-style mods folder holding baseline seed 1001's spoiler.json, and a save folder owned by the seed.
The `main` script then goes through these steps, dumping every exported getter after each one:

- the start, and every view message (including out-of-range indexes and an unknown number);
- notes; settings from the view (clamped, NaN); the window rewriting checklist.toml;
- the scan's locations (bad hashes, empty areas, CR line ends);
- a game save (Track save) and Hardcore's start snapshot; an unreadable save; Link's death;
- Track save off and on; the window's keys; an unreadable checklist.toml; Reload;
- icons (gray, missing, broken, over 160 bytes); a view log line;
- seed B without, with a broken and with a good spoiler.json; checklist.toml blocked by a folder, then written again;
- no seed switched on.

The dumps cover all 113 tracker entries, every area and check, the settings, the log, checklist.toml,
overlay_settings.toml and the tree's file CRCs. Runs on 2026-12-12: `noconfig`, `badconfig` and `nomods` came out
identical. `main` (7,600 lines) was identical except the IoFailed / AccessDenied name of the blocked checklist.toml,
which comes from `core/fs.c3`. The CRCs of overlay_config.toml and overlay_log.txt differ only because each tree's
own path is inside them; their text, compared with the path replaced, is the same.
