# goggles::core::mod_manager::manager (rows 30-31, src/core/mod_manager/manager.zig + root.zig): notes for the engine and the Mod Manager tab

File: `src/core/mod_manager/manager.c3`. `import goggles::core::mod_manager::manager;`
The Mod Manager: installs mod archives into its storage (`<program folder>/mods`), keeps them on or off in a priority
order, finds the files two mods both change, merges what can be merged, and deploys the result into the game's mods
folder (and HSML code mods into the PC port's folder or the emulator's load folder). The comment at the top of
manager.c3 says how it fits together. Tests: `test/core/mod_manager/manager_test.c3` (the nine Zig tests, plus one for
`mod_txt_value`); every folder is under the system's temporary folder.

`src/core/mod_manager/mod_manager.c3` is `module goggles::core::mod_manager;` (Zig's root.zig). It declares **no
aliases**: C3 submodules see their parent module's names, so an alias such as `VanillaBase` there made the name
ambiguous inside vanilla_cache, install_tree and the others. Import the submodule you need instead:

| Zig (root.zig) | C3 |
| :-- | :-- |
| `mod_manager.ModManager` | `manager::ModManager` |
| `mod_manager.VanillaBase` | `vanilla_cache::VanillaBase` |
| `mod_manager.FileConflict` | `manager::FileConflict` |
| `mod_manager.ModManifest`, `ModState` | `manifest::ModManifest`, `manifest::ModState` |
| `mod_manager.InstallTree` | `install_tree::InstallTree` |

manager.c3's own short names for other modules' types (`ModManifest`, `VanillaBase`, `ProgramEnvironment`...) are
`@local` aliases, so they don't leak into code that imports manager: name them by their own module.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `ModManager.load(gpa, fs, app_dir) !ModManager` | `manager::load(Allocator gpa, String app_dir) -> ModManager` (no Fs: goggles::core::fs is called directly; `gpa` must be thread-safe, `mem` is) |
| `manager.deinit()` | `manager.free()` |
| `manager.mods.items` (highest priority first) | `manager.mods` (`List{ModManifest}`) |
| `save() FsError!void` | `save() -> void?` |
| `findModIndex(id) ?usize` | `find_mod_index(id) -> sz?` (fault `MOD_NOT_INSTALLED`) |
| `findMod(id) ?*ModManifest` | `find_mod(id) -> ModManifest*` (null when none) |
| `installModArchive(path, ?*VanillaBase, *Progress) ![]const u8` | `install_mod_archive(path, VanillaBase*, Progress*) -> String?` (the new mod's id, owned by the manager) |
| `installChosenArchiveFiles(path, InstallChoice, vanilla, progress)` | `install_chosen_archive_files(path, InstallChoice, VanillaBase*, Progress*) -> String?` |
| `InstallChoice{display_name, chosen_names}` | `InstallChoice{String display_name; String[] chosen_names}` (from `install_tree.chosen_archive_names`) |
| `deployedFolderNames(allocator)` | `deployed_folder_names(Allocator) -> String[]` |
| `evaluateAllModDiffs(*VanillaBase, progress)` | `evaluate_all_mod_diffs(VanillaBase*, Progress*) -> void?` |
| `reloadModFilesFromDisk(?*VanillaBase, progress)` | `reload_mod_files_from_disk(VanillaBase*, Progress*) -> void?` |
| `evaluateFileMutationConflicts(allocator) ![]FileConflict` | `evaluate_file_mutation_conflicts(Allocator) -> FileConflict[]` |
| `FileConflict.chosen_winner_id == null` | `!conflict.has_chosen_winner()` (the null String) |
| `countFilesSharedByMods()` | `count_files_shared_by_mods() -> usz` |
| `validateActiveModConflicts(allocator)` / `isClear()` | `validate_active_mod_conflicts(Allocator) -> ConflictValidation` / `is_clear()` |
| `resolveConflict(path, winner, loser)` | `resolve_conflict(path, winner, loser) -> void?` |
| `describeConflictBytes(allocator, ?*VanillaBase, conflict) !String` | `describe_conflict_bytes(Allocator, VanillaBase*, FileConflict) -> DString?` |
| `refreshModStates()` | `refresh_mod_states()` |
| `setModEnabled(id, bool)` | `set_mod_enabled(id, bool) -> void?` |
| `moveModPriority(id, .up/.down)` | `move_mod_priority(id, PriorityDirection.UP/DOWN) -> void?` |
| `moveModToPosition(id, usize)` | `move_mod_to_position(id, usz) -> void?` |
| `uninstallMod(id)`, `renameMod(id, name)` | `uninstall_mod(id)`, `rename_mod(id, name)` (`void?`) |
| `registerSeed(name, folder, *VanillaBase, progress) ![]const u8` | `register_seed(name, folder, VanillaBase*, Progress*) -> String?` |
| `SeedLocation{seed_name, folder, is_switched_on}`, `updateSeedLocations([]SeedLocation)` | same fields, `update_seed_locations(SeedLocation[]) -> void?` |
| `deployMergedModAssets(mods_folder, CodeTargets, ?*VanillaBase, progress) !DeployReport` | `deploy_merged_mod_assets(mods_folder, CodeTargets, VanillaBase*, Progress*) -> DeployReport?` |
| `DeployReport` (usize counters, bools) | `DeployReport` (`usz` counters, same bools, same names in snake_case) |
| `CodeTargets{port_folders, emulator_mods_folder: ?[]const u8}` | `CodeTargets{String[] port_folders; String emulator_mods_folder}`, `has_emulator_mods_folder()` |
| `codeTargetsFor(allocator, *const Env, mods_folder)` | `manager::code_targets_for(Allocator, ProgramEnvironment*, mods_folder) -> CodeTargets` |
| `codeTargetOf(*const ModManifest)` | `manager::code_target_of(ModManifest*)` |
| `seedIdFor`, `modIdFor` (return String) | `manager::seed_id_for(Allocator, name)`, `manager::mod_id_for(Allocator, name, char[32] digest)` (return `DString`) |
| `modTxtValue(text, key)` | `manager::mod_txt_value(text, key) -> String` (a view of `text`) |
| `deployFolderNameFor(allocator, display_name, id)` | `manager::deploy_folder_name_for(Allocator, display_name, id) -> String` |
| `writeLongshotModManifests(allocator, env, mods_folder, folders) !usize` | `manager::write_longshot_mod_manifests(Allocator, ProgramEnvironment*, mods_folder, String[]) -> usz?` |
| `describeUnresolvedConflicts(allocator, fs, app_dir) !?[]u8` | `manager::describe_unresolved_conflicts(Allocator, app_dir) -> String?` (fault `NO_UNRESOLVED_CONFLICTS` is Zig's null) |
| `deployed_folder_prefix`, `merged_deployed_folder` | `DEPLOYED_FOLDER_PREFIX`, `MERGED_DEPLOYED_FOLDER` |
| `error.ModAlreadyInstalled` ... `error.InvalidModsFolder` | `MOD_ALREADY_INSTALLED`, `MOD_NOT_INSTALLED`, `UNRESOLVED_MOD_CONFLICTS`, `DUPLICATE_CHOSEN_FILE`, `GAME_NEEDED_FOR_MERGE`, `INVALID_MODS_FOLDER` (core/error_messages maps them by name); the archive, vanilla_cache, fs and zstd faults pass through |
| `@errorName(err)` in a message | `manager::zig_error_name(fault)` (the Zig name, "InvalidData"), used in the deploy failure messages |

Every failure that Zig reported through `progress.fail` sets the same `progress.failure_message()` text.

## Differences from Zig

- None in what is installed, merged, deployed, removed, recorded (system_manifest.json, manifest.json, diff_index.bin,
  the merge cache) or said (log lines, failure messages): see Parity.
- A deploy where some file couldn't be written: Zig's `errdefer` freed the new deployment record after it had already
  become `system.deployment.files`, so the next save read freed memory (it crashed the parity run). C3 keeps the record.
- An install that fails after the mod was added to the list: Zig freed the mod's texts twice (`deinit` + `pop`); C3
  removes and frees it once.
- Reading a mod's file in the diff workers: Zig leaked the stored bytes when decoding failed; C3 frees them.
- `move_mod_to_position` takes a `usz`; mod ids, names and paths are `String` (views valid until the list changes).

## Parity checked

A throwaway program built from the frozen Zig sources (release 0.8.9, with only the deploy record fix above patched
into the scratch copy) and its C3 twin ran the same 208-command script over a fake tree built by a Python script (real
zstd dictionaries and two .zs files read from the extracted romfs; 17 zip archives; a game mods folder with a seed and
the player's own folders; a Longshot folder, a second port, an emulator load folder and a Longshot Nightly profile).
The script covers installs (refused, already installed, chosen files, code mods, Switch modules), conflicts and their
descriptions with and without the game, resolutions, priorities, renames, enabling, uninstalls, seeds and their
overlays and locations, reloads after hand edits, re-evaluation, deploys to several folders (merged, cached,
unchanged, removed, code mods left alone, module slot clash, HSML missing, refused storage folders), Longshot mod
manifests and the helpers. After every state-changing step the whole tree was dumped (every file's size and BLAKE3,
JSON and text files in full). The 5,329-line transcripts are byte-identical (after CRLF -> LF).
The harness and fixture builder are in the shared session notes (manager-parity-*).
