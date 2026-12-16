# goggles::platform::overlayinstall (row 29, src/platform/overlayinstall.zig): Install to game

File: `src/platform/overlayinstall.c3`. `import goggles::platform::overlayinstall;` Cycle group B with
platform/launcher (docs/api/platform_launcher.md): Linux's start script starts the game the way `plan_launch` says, and
Launch Game asks `installed_profile_overlay_folder` / `linux_layer_installed`.

## Memory
As in Zig (an arena): everything returned is allocated with the `allocator` given; pass `tmem` inside a `@pool()`, or
an arena. The texts (`config_text`, `locations_text`, `linux_*_text`) are single allocations a caller may free with
`.free(allocator)` (Zig: a vendor `String` to `deinit`). Out of memory panics: Zig's `InstallError.OutOfMemory` is gone.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `built_overlay_folder_name`, `installed_overlay_folder_name`, `loader_file_name`, ... `loader_marker` | `BUILT_OVERLAY_FOLDER_NAME`, `INSTALLED_OVERLAY_FOLDER_NAME`, `LOADER_FILE_NAME`, `OVERLAY_LIBRARY_FILE_NAME`, `LAYER_MANIFEST_FILE_NAME`, `LINUX_LIBRARY_FILE_NAME`, `LINUX_MANIFEST_FILE_NAME`, `LINUX_DISABLE_VARIABLE`, `LINUX_ENABLE_VARIABLE`, `LINUX_OVERLAY_FOLDER_VARIABLE`, `LINUX_START_SCRIPT_NAME`, `CONFIG_FILE_NAME`, `SETTINGS_FILE_NAME`, `LOCATIONS_FILE_NAME`, `LAYER_NAME`, `LOADER_MARKER` |
| `OverlayGameKind` {longshot, longshot_nightly, triforce}, `.displayName()` | `OverlayGameKind` {LONGSHOT, LONGSHOT_NIGHTLY, TRIFORCE}, `.display_name()` |
| `InstallError.X` | faults `OVERLAY_SYSTEM_UNSUPPORTED`, `NOT_LONGSHOT_OR_TRIFORCE`, `GAME_PROGRAM_NOT_FOUND`, `OVERLAY_FILES_MISSING`, `OTHER_LOADER_PRESENT`, `GAME_FOLDER_NOT_WRITABLE`, `OVERLAY_FLATPAK_UNSUPPORTED` (the names core/error_messages already maps) |
| `OverlayTarget{kind, mods_folder, game_folders, profile_overlay_folder}` | `OverlayTarget{...}` same fields |
| `InstallReport{kind, game_folders, profile_overlay_folder, start_script, menu_entry}` | `InstallReport{...}` same fields |
| `targetFor(a, env, mods) InstallError!OverlayTarget` | `target_for(allocator, &environment, mods) -> OverlayTarget?` |
| `profileOverlayFolder(a, profile)` | `profile_overlay_folder_of(allocator, profile)` |
| `installedProfileOverlayFolder(a, env, profile) ?[]const u8` | `installed_profile_overlay_folder(allocator, profile) -> String?` (fault `PROFILE_OVERLAY_NOT_INSTALLED` = null) |
| `install(a, env, mods, launch_paths)` | `install(allocator, &environment, mods, launch_paths) -> InstallReport?` |
| `linuxLayerInstalled(a, env)` | `linux_layer_installed(allocator, &environment)` |
| `isFlatpakPath(p)` | `is_flatpak_path(p)` |
| `linuxStartScriptText(a, kind, plan, folder)` / `linuxMenuEntryText` / `linuxLayerManifestText` | `linux_start_script_text` / `linux_menu_entry_text` / `linux_layer_manifest_text` -> `String` |
| the menu entry's name (inline in installLinux) | `linux_menu_entry_file_name(allocator, mods)` ("goggles-overlay-%016x.desktop", `wyhash::hash(0, mods)`) |
| `configText(a, app_dir, mods, old)` | `config_text(allocator, app_dir, mods, old) -> String` |
| `appendTomlString(*String, v)` | `append_toml_string(DString*, v)` |
| `locationsText(a, triples)` | `locations_text(allocator, String[] triples) -> String` |

## Differences from Zig
None in behaviour found. `configText`'s scratch arena is a `@pool()`; the texts are built in tmem and copied out.

## Parity
- `test/platform/overlayinstall_test.c3`: the 6 Zig tests (Windows install on Windows, Linux install on Linux only).
- The throwaway harness (see docs/api/platform_launcher.md) also ran target_for (9 folders), 14 installs in a row on
  Windows (refusals, Longshot, Triforce, Nightly with two builds, a second profile on the shared builds, an unplayed
  profile, a profile.json that isn't JSON, installing again), then compared the whole tree written, every file's bytes
  included: identical to the frozen Zig's. Also config_text (broken old file, non-string items, same folder in other
  case and separators, a [table]), locations_text, the manifest (quotes, backslashes, control characters), the start
  script and menu entry of each kind (quotes, `$`, `%`, backtick) and the Wyhash entry names: identical.
- `install_linux` is compiled for linux-x64, not run (as in Zig, whose Linux overlay was only cross-compiled).
