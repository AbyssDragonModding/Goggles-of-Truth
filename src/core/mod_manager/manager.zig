//! The Mod Manager: installs mod archives, keeps them switched on or off in a priority order, finds where two mods
//! change the same game file, merges what can be merged and deploys the result into the game's mods folder.
//!
//! Storage (manifest.zig): every mod is kept unpacked in <program>/mods/backups/<id> with its original archive; the
//! mods folder of the game only ever gets copies, which the manager can always remove and make again.
//!
//! Deploying into the mods folder (the output folder the window already resolves: Longshot, a Longshot Nightly
//! profile, Triforce or an emulator's load folder; platform/modsfolders.zig):
//!   - a file only one switched-on mod has goes to that mod's own folder, <mod's name>/romfs/<path>, as the mod made
//!     it (byte for byte). The folder is named after the mod when it was installed (the name typed in the install
//!     chooser, or the archive's: ModManifest.deploy_folder, `deployFolderNameFor`); when the player has a folder of
//!     that name the manager didn't make, "<name> (Mod Manager)" is used instead, so it is never written into;
//!   - a file several switched-on mods change goes, merged, to GogglesModManager_Merged/romfs/<path>, and to none of
//!     the mods' own folders.
//! So no file is ever in two deployed folders: the merged file always wins (it is the only copy), whatever order
//! the game loads mod folders in. That is how merged files "take top priority" (the design's 3.2.4): Longshot and
//! Triforce keep one copy of a file that two mod folders have, and which one isn't something to rely on.
//! The folders start with neither "-", "_" nor "." (switched off) nor "GogglesOfTruth_" (a randomizer seed, which
//! the generator switches off when it makes a new one).
//!
//! The randomizer's own seeds (GogglesOfTruth_<seed> in the same mods folder) are not managed here: the generator
//! makes, rebuilds and switches them, and a seed is built from the vanilla game, so merging a mod into it would make
//! a seed that no longer rebuilds the same. They are checked instead: after a seed is made, the generator names any
//! mod switched on in the mods folder (the deployed ones included) that replaces some of the seed's files
//! (longshot.modsReplacingSeedFiles), and before it is made, mods conflicting with each other stop it
//! (`validateActiveModConflicts`).
//!
//! Only the files recorded in system_manifest.json's deployment are ever removed from the mods folder: the player's
//! own mods and seeds there are never touched.
//!
//! HSML code mods (manifest.ModKind.code; https://github.com/ClaudioSchmidt/hsml): HSML is a code mod loader for the
//! PC ports (Longshot, Triforce), and it and its mods are unpacked into the port's own folder (the one holding the
//! game program), not into the mods folder: mfplat.dll and hsml/ for HSML itself, mods/<Name>/hsml/<mod>.dll and
//! mods/<Name>/mod.txt for a mod. The deploy copies a switched-on code mod's files there, by the same path
//! (`deployCodeMods`; the port folders are found from the mods folder by `codeTargetsFor`, the way the checklist
//! overlay's Install to game finds them). They are libraries, not game files: they are never compared with the game
//! or merged, and when two code mods have the same file the higher one in the list wins. A file already there that
//! the manager didn't put there (HSML unpacked by hand, say) is left alone, and only files recorded as
//! "port:<port folder>|<path>" are ever removed.
//! HSML's Switch build (and the Switch builds of its mods) are exefs modules instead, one folder each
//! (HSML/exefs/subsdk3, immersive-camera/exefs/subsdk6): those folders go into the emulator's mods folder
//! (load/0400486024DEC000) when the output folder is one, recorded the same way. `CodeTargets` says where both go.

const std = @import("std");
const String = @import("string").String;
const fsmod = @import("../fs.zig");
const hash = @import("../hash.zig");
const threads = @import("../threads.zig");
const Progress = @import("../Progress.zig");
const zstd = @import("../../formats/zstd.zig");
const diff_engine = @import("diff_engine.zig");
const manifest = @import("manifest.zig");
const diff_index_mod = @import("diff_index.zig");
const vanilla_cache = @import("vanilla_cache.zig");
const archive = @import("archive.zig");
const Env = @import("../../platform/Env.zig");
const longshot = @import("../../platform/longshot.zig");
const modsfolders = @import("../../platform/modsfolders.zig");
const overlayinstall = @import("../../platform/overlayinstall.zig");
const saves = @import("../../platform/saves.zig");
const Allocator = std.mem.Allocator;
const Fs = fsmod.Fs;
const ModManifest = manifest.ModManifest;
const ModDiff = manifest.ModDiff;
const SystemManifest = manifest.SystemManifest;
const DiffIndex = diff_index_mod.DiffIndex;
const VanillaBase = vanilla_cache.VanillaBase;

/// Deployed folders in the mods folder: GogglesModManager_<mod id> and GogglesModManager_Merged.
pub const deployed_folder_prefix = "GogglesModManager_";
pub const merged_deployed_folder = deployed_folder_prefix ++ "Merged";

pub const ManagerError = error{
    /// the same archive is installed already
    ModAlreadyInstalled,
    /// no installed mod has that id
    ModNotInstalled,
    /// mods switched on change the same bytes of a file and the player hasn't chosen which one wins
    UnresolvedModConflicts,
    /// two files the player chose to install would become the same game file
    DuplicateChosenFile,
    /// merging needs the game's own files: no game is chosen, or it couldn't be opened
    GameNeededForMerge,
    /// the mods folder is inside the Mod Manager's own storage (or the other way round)
    InvalidModsFolder,
    InvalidManifest,
    InvalidData,
    UnknownDictionary,
    CompressFailed,
} || archive.ArchiveError || vanilla_cache.VanillaError;

/// Two switched-on mods that both change a file in a way that can't be merged by itself.
pub const FileConflict = struct {
    /// romfs-relative path (owned by the manager; valid until it changes)
    relative_path: []const u8,
    first_mod_id: []const u8,
    second_mod_id: []const u8,
    reason: diff_engine.ConflictReason,
    /// the player's choice, or null while it is unresolved
    chosen_winner_id: ?[]const u8,
};

/// The check before a seed is made.
pub const ConflictValidation = struct {
    unresolved_conflicts: []FileConflict,

    pub fn isClear(validation: ConflictValidation) bool {
        return validation.unresolved_conflicts.len == 0;
    }
};

/// What a deploy did.
pub const DeployReport = struct {
    files_copied: usize = 0,
    files_merged: usize = 0,
    files_unchanged: usize = 0,
    files_removed: usize = 0,
    merged_from_cache: usize = 0,
    /// HSML code mods: files copied into the port's folder
    code_files_copied: usize = 0,
    /// code mod files not written because a file the manager didn't put there is in the way
    code_files_left_alone: usize = 0,
    /// PC code mods are switched on, but the output folder belongs to no PC port (an emulator's, or the game isn't
    /// built)
    code_mods_without_port: bool = false,
    /// Switch code mods are switched on, but the output folder isn't an emulator's mods folder
    switch_mods_without_emulator: bool = false,
    /// two Switch modules use the same exefs slot (subsdk<N>): one of them won't load
    module_slot_clash: bool = false,
    /// code mods were put into a port that has no HSML (its own zip isn't installed): they won't load
    hsml_missing: bool = false,
};

pub const PriorityDirection = enum { up, down };

pub const ModManager = struct {
    /// thread-safe (the deploy and the diffs run on several threads)
    gpa: Allocator,
    fs: Fs,
    /// <program folder>/mods
    root_folder: String,
    /// installed mods, highest priority first
    mods: std.ArrayList(ModManifest) = .empty,
    system: SystemManifest,
    diff_index: DiffIndex,

    // ---------------------------------------------------------------------------------------- loading and saving

    /// Reads the Mod Manager's records under `<app_dir>/mods` (nothing there yet: no mods).
    pub fn load(gpa: Allocator, fs: Fs, app_dir: []const u8) Allocator.Error!ModManager {
        const root_path = try fsmod.join(gpa, &.{ app_dir, manifest.mods_folder_name });
        defer gpa.free(root_path);
        var manager = ModManager{
            .gpa = gpa,
            .fs = fs,
            .root_folder = try String.from(gpa, root_path),
            .system = SystemManifest.initEmpty(gpa),
            .diff_index = DiffIndex.init(gpa),
        };
        errdefer manager.deinit();

        const index_path = try manager.storagePath(&.{ manifest.cache_folder_name, manifest.diff_index_name });
        defer gpa.free(index_path);
        manager.diff_index.deinit();
        manager.diff_index = try DiffIndex.load(gpa, fs, index_path);

        const system_path = try manager.storagePath(&.{manifest.system_manifest_name});
        defer gpa.free(system_path);
        if (fs.readAll(gpa, system_path)) |system_text| {
            defer gpa.free(system_text);
            if (SystemManifest.parse(gpa, system_text)) |parsed| {
                manager.system.deinit(gpa);
                manager.system = parsed;
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                // a damaged record: start over (the backups are still there and are listed again below)
                else => {},
            }
        } else |_| {}

        // every backup folder with a readable manifest.json is an installed mod
        const backups_path = try manager.storagePath(&.{manifest.backups_folder_name});
        defer gpa.free(backups_path);
        const folder_names: [][]u8 = fs.listDirSorted(gpa, backups_path) catch &.{};
        defer fsmod.freeNames(gpa, folder_names);
        for (folder_names) |folder_name| {
            const manifest_path = try fsmod.join(gpa, &.{ backups_path, folder_name, manifest.mod_manifest_name });
            defer gpa.free(manifest_path);
            const manifest_text = fs.readAll(gpa, manifest_path) catch continue;
            defer gpa.free(manifest_text);
            var mod = manifest.parseModManifest(gpa, manifest_text) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => continue,
            };
            errdefer mod.deinit(gpa);
            if (!std.mem.eql(u8, mod.idText(), folder_name)) {
                mod.deinit(gpa);
                continue;
            }
            const state = manager.system.findModState(mod.idText());
            mod.state = if (state != null and state.?.enabled) .enabled else .disabled;
            mod.priority = if (state) |s| s.priority else 0;
            try manager.mods.append(gpa, mod);
            if (state == null) try manager.system.mod_states.append(gpa, .{ .mod_id = try String.from(gpa, mod.idText()), .enabled = false, .priority = 0 });
        }
        // a mod whose backup is gone is forgotten
        var state_index: usize = 0;
        while (state_index < manager.system.mod_states.items.len) {
            const state = &manager.system.mod_states.items[state_index];
            if (manager.findModIndex(state.mod_id.slice()) == null) {
                state.mod_id.deinit();
                _ = manager.system.mod_states.orderedRemove(state_index);
            } else state_index += 1;
        }
        manager.sortByPriority();
        manager.applyCachedDiffsWithoutGame();
        // mods installed before their folders were named after them get a name now (kept in their manifest.json)
        for (manager.mods.items) |*mod| {
            if (mod.isSeed() or mod.isCodeMod() or mod.deploy_folder.length() > 0) continue;
            try manager.assignDeployFolder(mod);
            manager.saveModManifest(mod) catch {};
        }
        try manager.refreshModStates();
        return manager;
    }

    pub fn deinit(manager: *ModManager) void {
        for (manager.mods.items) |*mod| mod.deinit(manager.gpa);
        manager.mods.deinit(manager.gpa);
        manager.system.deinit(manager.gpa);
        manager.diff_index.deinit();
        manager.root_folder.deinit();
    }

    /// <program>/mods/<parts...>. Allocated with the manager's allocator.
    fn storagePath(manager: *const ModManager, parts: []const []const u8) Allocator.Error![]u8 {
        var all_parts: [8][]const u8 = undefined;
        all_parts[0] = manager.root_folder.slice();
        for (parts, 1..) |part, index| all_parts[index] = part;
        return fsmod.join(manager.gpa, all_parts[0 .. parts.len + 1]);
    }

    fn modFolderPath(manager: *const ModManager, mod_id: []const u8) Allocator.Error![]u8 {
        return manager.storagePath(&.{ manifest.backups_folder_name, mod_id });
    }

    /// Where a mod's file is kept: backups/<id>/data/romfs/<path>.
    fn modFilePath(manager: *const ModManager, mod_id: []const u8, relative_path: []const u8) Allocator.Error![]u8 {
        return manager.storagePath(&.{ manifest.backups_folder_name, mod_id, manifest.mod_data_folder_name, manifest.romfs_folder_name, relative_path });
    }

    /// Where a code mod's files are kept: backups/<id>/data/port.
    fn codeModFilesRoot(manager: *const ModManager, allocator: Allocator, mod_id: []const u8) Allocator.Error![]u8 {
        return fsmod.join(allocator, &.{ manager.root_folder.slice(), manifest.backups_folder_name, mod_id, manifest.mod_data_folder_name, manifest.port_folder_name });
    }

    /// Writes system_manifest.json and the diff index.
    pub fn save(manager: *ModManager) fsmod.FsError!void {
        for (manager.mods.items) |*mod| {
            const state = manager.system.findModState(mod.idText()) orelse continue;
            state.enabled = mod.isSwitchedOn();
            state.priority = mod.priority;
        }
        try manager.fs.makePath(manager.root_folder.slice());
        const system_text = try manager.system.toJson(manager.gpa);
        defer manager.gpa.free(system_text);
        const system_path = try manager.storagePath(&.{manifest.system_manifest_name});
        defer manager.gpa.free(system_path);
        try manager.fs.writeAtomic(manager.gpa, system_path, system_text);
        const index_path = try manager.storagePath(&.{ manifest.cache_folder_name, manifest.diff_index_name });
        defer manager.gpa.free(index_path);
        try manager.diff_index.saveIfChanged(manager.gpa, manager.fs, index_path);
    }

    fn saveModManifest(manager: *ModManager, mod: *const ModManifest) fsmod.FsError!void {
        const text = try manifest.modManifestJson(manager.gpa, mod);
        defer manager.gpa.free(text);
        const path = try manager.storagePath(&.{ manifest.backups_folder_name, mod.idText(), manifest.mod_manifest_name });
        defer manager.gpa.free(path);
        try manager.fs.writeAtomic(manager.gpa, path, text);
    }

    pub fn findModIndex(manager: *const ModManager, mod_id: []const u8) ?usize {
        for (manager.mods.items, 0..) |*mod, index| {
            if (std.mem.eql(u8, mod.idText(), mod_id)) return index;
        }
        return null;
    }

    pub fn findMod(manager: *ModManager, mod_id: []const u8) ?*ModManifest {
        const index = manager.findModIndex(mod_id) orelse return null;
        return &manager.mods.items[index];
    }

    fn sortByPriority(manager: *ModManager) void {
        std.mem.sort(ModManifest, manager.mods.items, {}, higherPriorityFirst);
    }

    fn higherPriorityFirst(_: void, first: ModManifest, second: ModManifest) bool {
        if (first.priority != second.priority) return first.priority > second.priority;
        return std.mem.order(u8, first.idText(), second.idText()) == .lt;
    }

    // ------------------------------------------------------------------------------------------------- installing

    /// Installs a mod from its archive: kept in backups/<id> (the archive itself and its romfs unpacked), diffed against
    /// the game, switched on at the top of the list. An HSML package (HSML or a code mod: archive.findHsmlLayout) is
    /// kept the same way, its port files unpacked instead, and needs no game (`vanilla` may be null for it). Returns
    /// the new mod's id (owned by the manager). An archive whose layout isn't recognised (several romfs folders, or
    /// none) fails with SeveralModVariants or NoRomfsInArchive: the window then lets the player choose the files
    /// (`installChosenArchiveFiles`).
    pub fn installModArchive(manager: *ModManager, archive_path: []const u8, vanilla: ?*VanillaBase, progress: *Progress) ManagerError![]const u8 {
        return manager.installArchive(archive_path, null, vanilla, progress);
    }

    /// The files of an archive the player chose (the install chooser, like Mod Organizer's), and the mod's name.
    pub const InstallChoice = struct {
        /// the name the mod gets ("": the archive's name)
        display_name: []const u8,
        /// the chosen files' names inside the archive ("/" between folders)
        chosen_names: []const []const u8,
    };

    /// Installs only the files the player chose from an archive (`choice`). Each goes into the romfs by its own
    /// folders (archive.romfsPathOfArchiveName: below its romfs folder, or from the game's own folder); chosen files
    /// that are no game file (a readme) are left out. When the chosen files are HSML's, they install as a code mod.
    /// Two chosen files that would land on the same game file fail (DuplicateChosenFile): the player unticks one.
    pub fn installChosenArchiveFiles(manager: *ModManager, archive_path: []const u8, choice: InstallChoice, vanilla: ?*VanillaBase, progress: *Progress) ManagerError![]const u8 {
        return manager.installArchive(archive_path, choice, vanilla, progress);
    }

    fn installArchive(manager: *ModManager, archive_path: []const u8, choice: ?InstallChoice, vanilla: ?*VanillaBase, progress: *Progress) ManagerError![]const u8 {
        const gpa = manager.gpa;
        const format = archive.ArchiveFormat.ofPath(archive_path) orelse return progress.fail(error.UnsupportedArchive, "{s} isn't a .zip archive.", .{fsmod.basename(archive_path)});
        if (format != .zip) return progress.fail(error.UnsupportedArchive, "{s}: only .zip archives can be installed for now. Unpack it and zip it again.", .{fsmod.basename(archive_path)});

        const archive_bytes = manager.fs.readAll(gpa, archive_path) catch |err| return progress.fail(err, "{s} couldn't be read.", .{archive_path});
        const archive_digest = hash.blake3(archive_bytes);
        gpa.free(archive_bytes);
        const archive_name = fsmod.basename(archive_path);
        const chosen_name: ?[]const u8 = if (choice) |chosen| blk: {
            const trimmed = std.mem.trim(u8, chosen.display_name, " \t\r\n");
            break :blk if (trimmed.len > 0) trimmed else null;
        } else null;
        const display_name = chosen_name orelse std.fs.path.stem(archive_name);
        var id_text = try modIdFor(gpa, display_name, archive_digest);
        defer id_text.deinit();
        if (manager.findModIndex(id_text.slice()) != null) return progress.fail(error.ModAlreadyInstalled, "{s} is installed already.", .{display_name});

        progress.log("Mod Manager: reading {s}", .{archive_name});
        const all_files = try archive.listZipFiles(gpa, manager.fs.io, archive_path);
        defer archive.freeArchiveFiles(gpa, all_files);
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        // the player's choice: only those files (their names stay owned by `all_files`)
        var chosen_files: std.ArrayList(archive.ArchiveFile) = .empty;
        if (choice) |chosen| {
            var wanted: std.StringHashMapUnmanaged(void) = .empty;
            for (chosen.chosen_names) |name| try wanted.put(arena, name, {});
            for (all_files) |file| {
                if (wanted.contains(file.name)) try chosen_files.append(arena, file);
            }
            if (chosen_files.items.len == 0) return progress.fail(error.NoRomfsInArchive, "No file of {s} was chosen.", .{archive_name});
        } else try chosen_files.appendSlice(arena, all_files);
        const files = chosen_files.items;
        const names = try arena.alloc([]const u8, files.len);
        for (files, names) |file, *name| name.* = file.name;

        const hsml_layout = archive.findHsmlLayout(names) catch |err| switch (err) {
            error.SeveralModVariants => return progress.fail(err, "{s} holds HSML files for several systems (more than one game folder layout). Choose only the files for your system.", .{archive_name}),
            else => return err,
        };
        // where each file goes in the romfs (game-file mods)
        var items: std.ArrayList(archive.ExtractionItem) = .empty;
        if (hsml_layout == null) {
            const base = vanilla orelse return progress.fail(error.GameNeededForMerge, "{s} changes the game's files, and comparing them with the game needs your game: choose it on the General Settings tab.", .{archive_name});
            if (choice != null) {
                var archive_name_of: std.StringHashMapUnmanaged([]const u8) = .empty;
                for (files) |*file| {
                    const relative_path = archive.romfsPathOfArchiveName(file.name, base, VanillaBase.hasFolder) orelse continue;
                    const slot = try archive_name_of.getOrPut(arena, relative_path);
                    if (slot.found_existing) return progress.fail(error.DuplicateChosenFile, "{s} and {s} would both become the game's {s}. Untick one of them.", .{ slot.value_ptr.*, file.name, relative_path });
                    slot.value_ptr.* = file.name;
                    try items.append(arena, .{ .file = file, .relative_path = relative_path });
                }
                if (items.items.len == 0) return progress.fail(error.NoRomfsInArchive, "None of the chosen files is a game file: choose files inside a romfs folder (or inside the game's own folders, such as Model or Pack).", .{});
            } else {
                const romfs_root = archive.findModRomfsRoot(names, base, VanillaBase.hasFolder) catch |err| switch (err) {
                    error.SeveralModVariants => return progress.fail(err, "{s} holds several versions of the mod (more than one romfs folder). Choose the files you want.", .{archive_name}),
                    error.NoRomfsInArchive => return progress.fail(err, "{s} has no romfs folder and none of the game's folders, so it isn't packed the usual way. Choose its game files.", .{archive_name}),
                    else => return err,
                };
                for (files) |*file| {
                    if (!std.mem.startsWith(u8, file.name, romfs_root.prefix)) continue;
                    const relative_path = file.name[romfs_root.prefix.len..];
                    if (relative_path.len > 0) try items.append(arena, .{ .file = file, .relative_path = relative_path });
                }
            }
        }

        const mod_folder = try manager.modFolderPath(id_text.slice());
        defer gpa.free(mod_folder);
        manager.fs.deleteTree(mod_folder) catch {}; // a half-made install from before
        errdefer manager.fs.deleteTree(mod_folder) catch {};
        const source_folder = try fsmod.join(gpa, &.{ mod_folder, manifest.mod_source_folder_name });
        defer gpa.free(source_folder);
        try manager.fs.makePath(source_folder);
        const kept_archive = try fsmod.join(gpa, &.{ source_folder, archive_name });
        defer gpa.free(kept_archive);
        try manager.fs.copyFile(archive_path, kept_archive);
        if (hsml_layout) |layout| return manager.installCodeModFiles(archive_path, files, layout, mod_folder, id_text.slice(), display_name, chosen_name, progress);
        const data_romfs = try fsmod.join(gpa, &.{ mod_folder, manifest.mod_data_folder_name, manifest.romfs_folder_name });
        defer gpa.free(data_romfs);
        try manager.fs.makePath(data_romfs);

        const extracted = try archive.extractZipItems(gpa, manager.fs.io, archive_path, items.items, data_romfs);
        defer {
            for (extracted.relative_paths) |relative_path| gpa.free(relative_path);
            gpa.free(extracted.relative_paths);
        }
        if (extracted.relative_paths.len == 0) return progress.fail(error.NoRomfsInArchive, "{s} has an empty romfs folder.", .{archive_name});
        progress.log("Mod Manager: unpacked {d} files ({d} KB) of {s}", .{ extracted.relative_paths.len, extracted.total_bytes / 1024, display_name });

        var mod = try ModManifest.init(gpa, id_text.slice(), display_name);
        errdefer mod.deinit(gpa);
        try mod.source_archive.append(archive_name);
        for (extracted.relative_paths) |relative_path| {
            var path_text = try String.from(gpa, relative_path);
            errdefer path_text.deinit();
            try mod.diffs.append(gpa, .{ .relative_path = path_text, .content_digest = @splat(0), .kind = .whole_file, .mutated_ranges = .empty, .is_evaluated = false });
        }
        const base = vanilla.?; // proven: a game-file mod returned above without the game
        mod.state = .enabled;
        mod.priority = manager.highestPriority() + 1;
        try manager.mods.append(gpa, mod);
        const mod_index = manager.mods.items.len - 1;
        errdefer {
            var appended = manager.mods.pop().?;
            appended.deinit(gpa);
        }

        try manager.evaluateDiffsOfMod(mod_index, base, progress, true);
        return manager.finishInstall(mod_index);
    }

    /// The end of an install: the new mod (`mod_index`, appended) is recorded, switched on, and its id returned.
    fn finishInstall(manager: *ModManager, mod_index: usize) ManagerError![]const u8 {
        const gpa = manager.gpa;
        try manager.assignDeployFolder(&manager.mods.items[mod_index]);
        try manager.saveModManifest(&manager.mods.items[mod_index]);
        var id_text = try String.from(gpa, manager.mods.items[mod_index].idText());
        defer id_text.deinit();
        try manager.system.mod_states.append(gpa, .{ .mod_id = try String.from(gpa, id_text.slice()), .enabled = true, .priority = manager.mods.items[mod_index].priority });
        manager.sortByPriority();
        try manager.refreshModStates();
        try manager.save();
        const installed_index = manager.findModIndex(id_text.slice()).?; // proven: appended by the caller
        return manager.mods.items[installed_index].idText();
    }

    /// Installs an HSML package's port files (`layout`) into backups/<id>/data/port. The name the window shows is the
    /// one the player typed (`chosen_name`), else the mod.txt's "name" when the package holds one mod, else the
    /// archive's name (HSML itself has no mod.txt).
    fn installCodeModFiles(manager: *ModManager, archive_path: []const u8, files: []const archive.ArchiveFile, layout: archive.HsmlLayout, mod_folder: []const u8, mod_id: []const u8, archive_display_name: []const u8, chosen_name: ?[]const u8, progress: *Progress) ManagerError![]const u8 {
        const gpa = manager.gpa;
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const names = try arena.alloc([]const u8, files.len);
        for (files, names) |file, *name| name.* = file.name;
        const module_folders = if (layout.target == .switch_emulator) try archive.switchModuleFolders(arena, layout, names) else &.{};
        var port_files: std.ArrayList(archive.ArchiveFile) = .empty;
        for (files) |file| {
            if (!std.mem.startsWith(u8, file.name, layout.prefix)) continue;
            if (archive.isHsmlPortFile(layout, file.name[layout.prefix.len..], module_folders)) try port_files.append(arena, file);
        }
        const data_port = try fsmod.join(arena, &.{ mod_folder, manifest.mod_data_folder_name, manifest.port_folder_name });
        const destination = if (layout.destination_prefix.len > 0) try fsmod.join(arena, &.{ data_port, layout.destination_prefix }) else data_port;
        try manager.fs.makePath(destination);
        const extracted = try archive.extractZipFilesUnder(gpa, manager.fs.io, archive_path, port_files.items, .{ .prefix = layout.prefix }, destination);
        defer {
            for (extracted.relative_paths) |path| gpa.free(path);
            gpa.free(extracted.relative_paths);
        }
        const archive_name = fsmod.basename(archive_path);
        if (extracted.relative_paths.len == 0) return progress.fail(error.NoRomfsInArchive, "{s} has no files for the game's folder.", .{archive_name});
        progress.log("Mod Manager: unpacked {d} HSML files ({d} KB) of {s}", .{ extracted.relative_paths.len, extracted.total_bytes / 1024, archive_display_name });

        var port_paths: std.ArrayList([]const u8) = .empty;
        for (extracted.relative_paths) |relative_path| try port_paths.append(arena, try std.mem.concat(arena, u8, &.{ layout.destination_prefix, relative_path }));
        const mod_info = try readHsmlModInfo(manager.fs, arena, data_port, port_paths.items);
        var mod = try ModManifest.init(gpa, mod_id, chosen_name orelse if (mod_info.name.len > 0) mod_info.name else archive_display_name);
        errdefer mod.deinit(gpa);
        mod.kind = .code;
        try mod.source_archive.append(archive_name);
        if (mod_info.version.len > 0) {
            mod.version.clear();
            try mod.version.append(mod_info.version);
        }
        try manager.listCodeModFiles(&mod, data_port, port_paths.items);
        mod.state = .enabled;
        mod.priority = manager.highestPriority() + 1;
        try manager.mods.append(gpa, mod);
        errdefer {
            var appended = manager.mods.pop().?;
            appended.deinit(gpa);
        }
        return manager.finishInstall(manager.mods.items.len - 1);
    }

    /// Sets a code mod's file list to `port_paths` (paths in the port's folder, kept under `files_root`), each with its
    /// digest. Nothing is compared with the game: the files are new to it.
    fn listCodeModFiles(manager: *ModManager, mod: *ModManifest, files_root: []const u8, port_paths: []const []const u8) ManagerError!void {
        const gpa = manager.gpa;
        for (mod.diffs.items) |*diff| diff.deinit(gpa);
        mod.diffs.clearRetainingCapacity();
        for (port_paths) |port_path| {
            const stored_path = try fsmod.join(gpa, &.{ files_root, port_path });
            defer gpa.free(stored_path);
            const bytes = try manager.fs.readAll(gpa, stored_path);
            defer gpa.free(bytes);
            var path_text = try String.from(gpa, port_path);
            errdefer path_text.deinit();
            try mod.diffs.append(gpa, .{ .relative_path = path_text, .content_digest = hash.blake3(bytes), .kind = .new_asset, .mutated_ranges = .empty, .is_evaluated = true });
        }
    }

    /// Gives `mod` its folder in the mods folder: from its name (`deployFolderNameFor`), with " (2)", " (3)"... when
    /// another mod has that folder already (names compared ignoring case, as Windows does).
    fn assignDeployFolder(manager: *ModManager, mod: *ModManifest) Allocator.Error!void {
        const gpa = manager.gpa;
        const base_name = try deployFolderNameFor(gpa, mod.display_name.slice(), mod.idText());
        defer gpa.free(base_name);
        var candidate = try String.from(gpa, base_name);
        defer candidate.deinit();
        var number: u32 = 2;
        while (manager.deployFolderTaken(mod, candidate.slice())) : (number += 1) {
            candidate.clear();
            try candidate.appendFmt("{s} ({d})", .{ base_name, number });
        }
        mod.deploy_folder.clear();
        try mod.deploy_folder.append(candidate.slice());
    }

    fn deployFolderTaken(manager: *const ModManager, mod: *const ModManifest, name: []const u8) bool {
        if (std.ascii.eqlIgnoreCase(name, merged_deployed_folder)) return true;
        for (manager.mods.items) |*other| {
            if (other == mod) continue;
            if (std.ascii.eqlIgnoreCase(other.deploy_folder.slice(), name)) return true;
        }
        return false;
    }

    /// The folders of the mods folder the last deploy wrote mods' files into (for Longshot's mod.json). In
    /// `allocator`.
    pub fn deployedFolderNames(manager: *const ModManager, allocator: Allocator) Allocator.Error![]const []const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        for (manager.system.deployment.files.items) |*file| {
            const top = deployedTopFolderOf(file.path_in_mods_folder.slice()) orelse continue;
            for (names.items) |known| {
                if (std.mem.eql(u8, known, top)) break;
            } else try names.append(allocator, try allocator.dupe(u8, top));
        }
        return names.items;
    }

    fn highestPriority(manager: *const ModManager) u32 {
        var highest: u32 = 0;
        for (manager.mods.items) |*mod| highest = @max(highest, mod.priority);
        return highest;
    }

    // -------------------------------------------------------------------------------------------------- the diffs

    /// Fills in each mod's diffs from the diff index without the game (whatever game they were made against): enough
    /// to check conflicts before a seed is made. A diff never made stays a whole-file change (the safe guess).
    fn applyCachedDiffsWithoutGame(manager: *ModManager) void {
        for (manager.mods.items) |*mod| {
            if (mod.isCodeMod()) continue;
            for (mod.diffs.items) |*diff| {
                const cached = manager.diff_index.lookupAnyVanilla(mod.idText(), diff.relative_path.slice(), diff.content_digest) orelse continue;
                diff.kind = cached.kind;
                diff.mutated_ranges.clearRetainingCapacity();
                diff.mutated_ranges.appendSlice(manager.gpa, cached.ranges) catch continue;
                diff.is_evaluated = true;
            }
        }
    }

    /// Diffs every installed mod against the game (from the diff index when it holds them), on about 75% of the CPU
    /// cores.
    pub fn evaluateAllModDiffs(manager: *ModManager, vanilla: *VanillaBase, progress: *Progress) ManagerError!void {
        for (0..manager.mods.items.len) |mod_index| try manager.evaluateDiffsOfMod(mod_index, vanilla, progress, false);
        try manager.refreshModStates();
        manager.save() catch |err| progress.log("Mod Manager: the diff cache couldn't be saved ({s})", .{@errorName(err)});
    }

    /// Reads every mod's files from disk again (Reload): files added, removed or edited by hand in a mod's kept folder
    /// (backups/<id>/data/romfs) or in a seed's folder are listed anew, their digests worked out again and each
    /// compared with the game (the diff index still saves the work for files that didn't change). A mod whose folder
    /// is gone keeps what it had.
    /// Code mods are listed again from backups/<id>/data/port and need no game; `vanilla` null fails on the first
    /// game-file mod or seed.
    pub fn reloadModFilesFromDisk(manager: *ModManager, vanilla: ?*VanillaBase, progress: *Progress) ManagerError!void {
        const gpa = manager.gpa;
        for (0..manager.mods.items.len) |mod_index| {
            var arena_state = std.heap.ArenaAllocator.init(gpa);
            defer arena_state.deinit();
            const arena = arena_state.allocator();
            const mod = &manager.mods.items[mod_index];
            const files_root = switch (mod.kind) {
                .archive => try fsmod.join(arena, &.{ manager.root_folder.slice(), manifest.backups_folder_name, mod.idText(), manifest.mod_data_folder_name, manifest.romfs_folder_name }),
                .seed => if (mod.linked_folder.length() > 0) try fsmod.join(arena, &.{ mod.linked_folder.slice(), manifest.romfs_folder_name }) else continue,
                .code => try manager.codeModFilesRoot(arena, mod.idText()),
            };
            if (!manager.fs.isDir(files_root)) continue;
            var relative_paths: std.ArrayList([]const u8) = .empty;
            try collectFilesBelow(manager.fs, arena, files_root, "", &relative_paths);
            if (mod.isCodeMod()) {
                try manager.listCodeModFiles(mod, files_root, relative_paths.items);
                try manager.saveModManifest(mod);
                continue;
            }
            const base = vanilla orelse return progress.fail(error.GameNeededForMerge, "Reading {s} again means comparing it with the game: choose your game on the General Settings tab.", .{mod.shownName()});
            for (mod.diffs.items) |*diff| diff.deinit(gpa);
            mod.diffs.clearRetainingCapacity();
            for (relative_paths.items) |relative_path| {
                var path_text = try String.from(gpa, relative_path);
                errdefer path_text.deinit();
                try mod.diffs.append(gpa, .{ .relative_path = path_text, .content_digest = @splat(0), .kind = .whole_file, .mutated_ranges = .empty, .is_evaluated = false });
            }
            try manager.evaluateDiffsOfMod(mod_index, base, progress, true);
            try manager.saveModManifest(&manager.mods.items[mod_index]);
        }
        try manager.refreshModStates();
        try manager.save();
    }

    /// Diffs one mod's files. `digests_unknown`: a new install, whose files' digests are worked out here.
    fn evaluateDiffsOfMod(manager: *ModManager, mod_index: usize, vanilla: *VanillaBase, progress: *Progress, digests_unknown: bool) ManagerError!void {
        const gpa = manager.gpa;
        const mod = &manager.mods.items[mod_index];
        if (mod.isCodeMod()) return; // libraries for the port, not game files
        var jobs: std.ArrayList(DiffJob) = .empty;
        defer {
            for (jobs.items) |*job| job.deinit(gpa);
            jobs.deinit(gpa);
        }
        for (mod.diffs.items, 0..) |*diff, diff_index| {
            const vanilla_key = try vanilla.vanillaKey(diff.relative_path.slice());
            if (!digests_unknown) {
                if (manager.diff_index.lookup(mod.idText(), diff.relative_path.slice(), diff.content_digest, vanilla_key)) |cached| {
                    diff.kind = cached.kind;
                    diff.mutated_ranges.clearRetainingCapacity();
                    try diff.mutated_ranges.appendSlice(gpa, cached.ranges);
                    diff.is_evaluated = true;
                    continue;
                }
            }
            try jobs.append(gpa, .{
                .diff_index = diff_index,
                .mod_file_path = try manager.modFilePathIn(gpa, mod, diff.relative_path.slice()),
                .relative_path = diff.relative_path.slice(),
                .vanilla_key = vanilla_key,
            });
        }
        if (jobs.items.len == 0) return;
        progress.log("Mod Manager: comparing {d} files of {s} with the game", .{ jobs.items.len, mod.display_name.slice() });

        var pool = DiffPool{ .gpa = gpa, .fs = manager.fs, .vanilla = vanilla, .jobs = jobs.items };
        archive.runOnWorkerThreads(gpa, &pool, DiffPool.work, jobs.items.len);
        for (jobs.items) |*job| {
            if (job.failure) |failure| return progress.fail(failure, "{s} of {s} couldn't be compared with the game ({s}).", .{ job.relative_path, mod.display_name.slice(), @errorName(failure) });
            const diff = &mod.diffs.items[job.diff_index];
            diff.content_digest = job.content_digest;
            diff.kind = job.kind;
            diff.mutated_ranges.clearRetainingCapacity();
            try diff.mutated_ranges.appendSlice(gpa, job.ranges);
            diff.is_evaluated = true;
            try manager.diff_index.store(mod.idText(), diff.relative_path.slice(), .{
                .mod_file_digest = job.content_digest,
                .vanilla_key = job.vanilla_key,
                .kind = job.kind,
                .ranges = job.ranges,
            });
        }
    }

    // ---------------------------------------------------------------------------------------------- the conflicts

    /// Every pair of switched-on mods that change a file in a way that can't be merged by itself, resolved or not.
    /// Allocated with `allocator` (the texts point into the manager).
    pub fn evaluateFileMutationConflicts(manager: *ModManager, allocator: Allocator) Allocator.Error![]FileConflict {
        var arena_state = std.heap.ArenaAllocator.init(allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var conflicts: std.ArrayList(FileConflict) = .empty;
        errdefer conflicts.deinit(allocator);

        var paths = try manager.layersByPath(arena);
        var iterator = paths.iterator();
        while (iterator.next()) |entry| {
            const layer_refs = entry.value_ptr.items;
            if (layer_refs.len < 2) continue;
            const layers = try arena.alloc(diff_engine.MergeLayer, layer_refs.len);
            for (layer_refs, layers) |layer_ref, *layer| layer.* = layerOf(&manager.mods.items[layer_ref.mod_index], layer_ref);
            for (try diff_engine.findLayerConflicts(arena, layers)) |layer_conflict| {
                const first_id = manager.mods.items[layers[layer_conflict.first].mod_index].idText();
                const second_id = manager.mods.items[layers[layer_conflict.second].mod_index].idText();
                try conflicts.append(allocator, .{
                    .relative_path = entry.key_ptr.*,
                    .first_mod_id = first_id,
                    .second_mod_id = second_id,
                    .reason = layer_conflict.reason,
                    .chosen_winner_id = manager.system.chosenWinner(entry.key_ptr.*, first_id, second_id),
                });
            }
        }
        std.mem.sort(FileConflict, conflicts.items, {}, conflictLessThan);
        return conflicts.toOwnedSlice(allocator);
    }

    /// How many files several switched-on mods change (merged, or settled by a choice); for the tab's summary.
    pub fn countFilesSharedByMods(manager: *ModManager) Allocator.Error!usize {
        var arena_state = std.heap.ArenaAllocator.init(manager.gpa);
        defer arena_state.deinit();
        var paths = try manager.layersByPath(arena_state.allocator());
        var shared_count: usize = 0;
        for (paths.values()) |layer_refs| {
            if (layer_refs.items.len > 1) shared_count += 1;
        }
        return shared_count;
    }

    fn conflictLessThan(_: void, first: FileConflict, second: FileConflict) bool {
        return switch (std.mem.order(u8, first.relative_path, second.relative_path)) {
            .lt => true,
            .gt => false,
            .eq => std.mem.order(u8, first.first_mod_id, second.first_mod_id) == .lt,
        };
    }

    /// The check before a seed is made (and before a deploy): the conflicts the player hasn't resolved yet.
    pub fn validateActiveModConflicts(manager: *ModManager, allocator: Allocator) Allocator.Error!ConflictValidation {
        const all_conflicts = try manager.evaluateFileMutationConflicts(allocator);
        var unresolved_count: usize = 0;
        for (all_conflicts) |conflict| {
            if (conflict.chosen_winner_id == null) {
                all_conflicts[unresolved_count] = conflict;
                unresolved_count += 1;
            }
        }
        const unresolved = allocator.realloc(all_conflicts, unresolved_count) catch all_conflicts[0..unresolved_count];
        return ConflictValidation{ .unresolved_conflicts = unresolved };
    }

    /// Keeps the player's choice: for `relative_path`, `winner_mod_id`'s bytes win over `loser_mod_id`'s.
    pub fn resolveConflict(manager: *ModManager, relative_path: []const u8, winner_mod_id: []const u8, loser_mod_id: []const u8) (Allocator.Error || fsmod.FsError)!void {
        try manager.system.recordConflictResolution(manager.gpa, relative_path, winner_mod_id, loser_mod_id);
        try manager.refreshModStates();
        try manager.save();
    }

    /// A readable account of one conflict down to the bytes: which bytes each mod writes, where they write the same
    /// ones, and what the game, the first mod and the second mod have there (hexadecimal, offsets in the decompressed
    /// file). `vanilla` (the game) is needed to read .zs files and the game's own bytes; without it only the offsets
    /// are listed. Allocated with `allocator`.
    pub fn describeConflictBytes(manager: *ModManager, allocator: Allocator, vanilla: ?*VanillaBase, conflict: FileConflict) ManagerError!String {
        const first_mod = manager.findMod(conflict.first_mod_id) orelse return error.ModNotInstalled;
        const second_mod = manager.findMod(conflict.second_mod_id) orelse return error.ModNotInstalled;
        const first_diff = first_mod.findDiff(conflict.relative_path) orelse return error.ModNotInstalled;
        const second_diff = second_mod.findDiff(conflict.relative_path) orelse return error.ModNotInstalled;
        const first_name = first_mod.shownName();
        const second_name = second_mod.shownName();

        var text = try String.fmt(allocator, "{s}\n", .{conflict.relative_path});
        errdefer text.deinit();
        try appendWhatModWrites(&text, first_name, first_diff);
        try appendWhatModWrites(&text, second_name, second_diff);

        // the decompressed files (null when they can't be read here)
        var first_content: ?[]u8 = null;
        defer if (first_content) |content| allocator.free(content);
        var second_content: ?[]u8 = null;
        defer if (second_content) |content| allocator.free(content);
        var vanilla_content: ?[]u8 = null;
        defer if (vanilla_content) |content| allocator.free(content);
        const needs_game_to_decode = vanilla_cache.isCompressedPath(conflict.relative_path);
        if (vanilla) |base| {
            first_content = try manager.readDecodedModFile(allocator, base, first_mod, conflict.relative_path);
            second_content = try manager.readDecodedModFile(allocator, base, second_mod, conflict.relative_path);
            if (try base.readDecoded(allocator, conflict.relative_path)) |file| vanilla_content = file.data;
        } else if (!needs_game_to_decode) {
            first_content = try manager.readStoredModFile(allocator, first_mod, conflict.relative_path);
            second_content = try manager.readStoredModFile(allocator, second_mod, conflict.relative_path);
        }

        // the bytes to show: both mods' shared ranges, or, when one replaces the whole file or both add it, where the
        // two versions differ
        var shown_ranges: []diff_engine.OffsetRange = &.{};
        defer allocator.free(shown_ranges);
        switch (conflict.reason) {
            .overlapping_ranges => {
                shown_ranges = try diff_engine.rangeListIntersection(allocator, first_diff.mutated_ranges.items, second_diff.mutated_ranges.items);
                try text.appendFmt("Both write {d} {s}:\n", .{ shown_ranges.len, if (shown_ranges.len == 1) "region" else "regions" });
            },
            .whole_file_replaced, .same_new_asset => {
                const first_bytes = first_content orelse {
                    try text.append("Choose your game on the General Settings tab to see the bytes.\n");
                    return text;
                };
                const second_bytes = second_content orelse return text;
                try text.appendFmt("Sizes: {s} {d} bytes, {s} {d} bytes", .{ first_name, first_bytes.len, second_name, second_bytes.len });
                if (vanilla_content) |game| try text.appendFmt(", the game {d} bytes", .{game.len});
                try text.append("\n");
                var differences = try diff_engine.computeFileMutation(allocator, first_bytes[0..@min(first_bytes.len, second_bytes.len)], second_bytes[0..@min(first_bytes.len, second_bytes.len)], .{});
                shown_ranges = differences.ranges;
                differences.ranges = &.{};
                if (first_bytes.len != second_bytes.len) try text.appendFmt("The two versions have different sizes; where their first {d} bytes differ:\n", .{@min(first_bytes.len, second_bytes.len)}) else try text.appendFmt("Where the two versions differ ({d} {s}):\n", .{ shown_ranges.len, if (shown_ranges.len == 1) "region" else "regions" });
            },
        }
        const name_width = @max(@max(first_name.len, second_name.len), "the game".len);
        for (shown_ranges[0..@min(shown_ranges.len, max_described_regions)]) |range| {
            try text.appendFmt("\n  0x{X:0>8} to 0x{X:0>8}  ({d} bytes)\n", .{ range.start, range.endOffset() - 1, range.length });
            if (vanilla_content) |game| try appendBytesLine(&text, "the game", name_width, game, range);
            if (first_content) |content| try appendBytesLine(&text, first_name, name_width, content, range);
            if (second_content) |content| try appendBytesLine(&text, second_name, name_width, content, range);
        }
        if (shown_ranges.len > max_described_regions) try text.appendFmt("\n  and {d} more regions\n", .{shown_ranges.len - max_described_regions});
        if (first_content == null and needs_game_to_decode) try text.append("\nChoose your game on the General Settings tab to see the bytes themselves.\n");
        return text;
    }

    const max_described_regions = 16;
    const max_described_bytes = 32;
    const max_listed_ranges = 8;

    fn appendWhatModWrites(text: *String, mod_name: []const u8, diff: *const ModDiff) Allocator.Error!void {
        switch (if (diff.is_evaluated) diff.kind else .whole_file) {
            .new_asset => try text.appendFmt("{s} adds this file (the game has none).\n", .{mod_name}),
            .whole_file => try text.appendFmt("{s} replaces the whole file.\n", .{mod_name}),
            .unchanged => try text.appendFmt("{s} leaves it as the game has it.\n", .{mod_name}),
            .byte_ranges => {
                var total_bytes: u64 = 0;
                for (diff.mutated_ranges.items) |range| total_bytes += range.length;
                try text.appendFmt("{s} writes {d} bytes in {d} {s}:", .{ mod_name, total_bytes, diff.mutated_ranges.items.len, if (diff.mutated_ranges.items.len == 1) "region" else "regions" });
                for (diff.mutated_ranges.items[0..@min(diff.mutated_ranges.items.len, max_listed_ranges)]) |range| {
                    try text.appendFmt(" 0x{X}-0x{X}", .{ range.start, range.endOffset() - 1 });
                }
                if (diff.mutated_ranges.items.len > max_listed_ranges) try text.appendFmt(" and {d} more", .{diff.mutated_ranges.items.len - max_listed_ranges});
                try text.append("\n");
            },
        }
    }

    /// "    Mod name   AA BB CC ..." for the bytes of `range` (at most `max_described_bytes`).
    fn appendBytesLine(text: *String, name: []const u8, name_width: usize, content: []const u8, range: diff_engine.OffsetRange) Allocator.Error!void {
        try text.appendFmt("    {s}", .{name});
        for (name.len..name_width) |_| try text.appendChar(' ');
        try text.append("  ");
        const start: usize = @intCast(@min(range.start, content.len));
        const end: usize = @intCast(@min(range.endOffset(), content.len, range.start + max_described_bytes));
        if (start >= end) return text.append("(file ends before this)\n");
        for (content[start..end], 0..) |byte, index| {
            if (index > 0) try text.appendChar(' ');
            try text.appendFmt("{X:0>2}", .{byte});
        }
        if (range.length > max_described_bytes) try text.append(" ...");
        try text.append("\n");
    }

    fn readStoredModFile(manager: *const ModManager, allocator: Allocator, mod: *const ModManifest, relative_path: []const u8) ManagerError![]u8 {
        const path = try manager.modFilePathIn(allocator, mod, relative_path);
        defer allocator.free(path);
        return manager.fs.readAll(allocator, path);
    }

    fn readDecodedModFile(manager: *const ModManager, allocator: Allocator, vanilla: *VanillaBase, mod: *const ModManifest, relative_path: []const u8) ManagerError!?[]u8 {
        const stored = try manager.readStoredModFile(allocator, mod, relative_path);
        const decoded = vanilla.decode(allocator, relative_path, stored) catch |err| switch (err) {
            // a .zs the game's dictionaries can't open: its bytes can't be shown
            error.InvalidData, error.UnknownDictionary => return null,
            else => return err,
        };
        return decoded.data;
    }

    /// Sets each mod's state from the conflicts (switched-on mods with an unresolved one show it).
    pub fn refreshModStates(manager: *ModManager) Allocator.Error!void {
        for (manager.mods.items) |*mod| {
            if (mod.state == .has_unresolved_conflict) mod.state = .enabled;
        }
        const validation = try manager.validateActiveModConflicts(manager.gpa);
        defer manager.gpa.free(validation.unresolved_conflicts);
        for (validation.unresolved_conflicts) |conflict| {
            for ([_][]const u8{ conflict.first_mod_id, conflict.second_mod_id }) |mod_id| {
                if (manager.findMod(mod_id)) |mod| mod.state = .has_unresolved_conflict;
            }
        }
    }

    const LayerRef = struct {
        mod_index: usize,
        diff_index: usize,
    };

    /// For every file a switched-on mod changes: the mods that change it (highest priority first). Files a mod has
    /// unchanged from the game are left out. Keys point into the manager; lists in `arena`.
    fn layersByPath(manager: *ModManager, arena: Allocator) Allocator.Error!std.StringArrayHashMapUnmanaged(std.ArrayList(LayerRef)) {
        var paths: std.StringArrayHashMapUnmanaged(std.ArrayList(LayerRef)) = .empty;
        for (manager.mods.items, 0..) |*mod, mod_index| {
            // code mods go into the port's folder, never into the game's files (`deployCodeMods`)
            if (!mod.isSwitchedOn() or mod.isCodeMod()) continue;
            for (mod.diffs.items, 0..) |*diff, diff_index| {
                if (diff.kind == .unchanged) continue;
                const slot = try paths.getOrPut(arena, diff.relative_path.slice());
                if (!slot.found_existing) slot.value_ptr.* = .empty;
                try slot.value_ptr.append(arena, .{ .mod_index = mod_index, .diff_index = diff_index });
            }
        }
        return paths;
    }

    fn layerOf(mod: *const ModManifest, layer_ref: LayerRef) diff_engine.MergeLayer {
        const diff = &mod.diffs.items[layer_ref.diff_index];
        return .{
            .mod_index = layer_ref.mod_index,
            // a diff never made against the game: the safe guess, a whole-file change
            .kind = if (diff.is_evaluated) diff.kind else .whole_file,
            .ranges = diff.mutated_ranges.items,
            .content_digest = diff.content_digest,
        };
    }

    // ---------------------------------------------------------------------------------------- switching, ordering

    pub fn setModEnabled(manager: *ModManager, mod_id: []const u8, enabled: bool) (Allocator.Error || fsmod.FsError || error{ModNotInstalled})!void {
        const mod = manager.findMod(mod_id) orelse return error.ModNotInstalled;
        mod.state = if (enabled) .enabled else .disabled;
        try manager.refreshModStates();
        try manager.save();
    }

    /// Moves a mod one place up (higher priority) or down the list.
    pub fn moveModPriority(manager: *ModManager, mod_id: []const u8, direction: PriorityDirection) (Allocator.Error || fsmod.FsError || error{ModNotInstalled})!void {
        const index = manager.findModIndex(mod_id) orelse return error.ModNotInstalled;
        const other_index = switch (direction) {
            .up => if (index == 0) return else index - 1,
            .down => if (index + 1 >= manager.mods.items.len) return else index + 1,
        };
        // the list is renumbered top to bottom so every mod has its own priority
        std.mem.swap(ModManifest, &manager.mods.items[index], &manager.mods.items[other_index]);
        const count: u32 = @intCast(manager.mods.items.len);
        for (manager.mods.items, 0..) |*mod, position| mod.priority = count - @as(u32, @intCast(position));
        try manager.save();
    }

    /// Moves a mod to `new_position` in the list (0: the top, the highest priority), as dragging it there in the
    /// window does. The list is renumbered so every mod keeps its own priority.
    pub fn moveModToPosition(manager: *ModManager, mod_id: []const u8, new_position: usize) (Allocator.Error || fsmod.FsError || error{ModNotInstalled})!void {
        const index = manager.findModIndex(mod_id) orelse return error.ModNotInstalled;
        const target = @min(new_position, manager.mods.items.len - 1);
        if (target == index) return;
        const moved = manager.mods.orderedRemove(index);
        manager.mods.insertAssumeCapacity(target, moved);
        const count: u32 = @intCast(manager.mods.items.len);
        for (manager.mods.items, 0..) |*mod, position| mod.priority = count - @as(u32, @intCast(position));
        try manager.save();
    }

    /// Uninstalls a mod: its deployed files leave the mods folder (the next deploy, which the caller runs with
    /// `deployMergedModAssets`; this one already stops deploying it), its backup folder, its merged files and its
    /// diffs are deleted, and the player's choices that name it are forgotten.
    pub fn uninstallMod(manager: *ModManager, mod_id: []const u8) (Allocator.Error || fsmod.FsError || error{ModNotInstalled})!void {
        const gpa = manager.gpa;
        const index = manager.findModIndex(mod_id) orelse return error.ModNotInstalled;
        if (manager.mods.items[index].isSeed()) try manager.restoreAllOverlaysOfSeed(mod_id);
        var removed = manager.mods.orderedRemove(index);
        defer removed.deinit(gpa);
        // merged files that used one of its files
        for (removed.diffs.items) |*diff| {
            const merged_folder = try manager.mergedFolderOf(diff.relative_path.slice());
            defer gpa.free(merged_folder);
            manager.fs.deleteTree(merged_folder) catch {};
        }
        const mod_folder = try manager.modFolderPath(removed.idText());
        defer gpa.free(mod_folder);
        try manager.fs.deleteTree(mod_folder);
        try manager.diff_index.evictMod(removed.idText());
        manager.system.forgetResolutionsOf(removed.idText());
        for (manager.system.mod_states.items, 0..) |*state, state_index| {
            if (!std.mem.eql(u8, state.mod_id.slice(), removed.idText())) continue;
            state.mod_id.deinit();
            _ = manager.system.mod_states.orderedRemove(state_index);
            break;
        }
        try manager.refreshModStates();
        try manager.save();
    }

    // ------------------------------------------------------------------------------------------------------- seeds

    /// Adds a seed the generator made (or updates it after a rebuild): its files are listed from `seed_folder`'s
    /// romfs where they are (not copied) and compared with the game. A new seed goes on top of the list, switched on
    /// (the generator just made it the seed the game loads). Returns its id (owned by the manager).
    pub fn registerSeed(manager: *ModManager, seed_name: []const u8, seed_folder: []const u8, vanilla: *VanillaBase, progress: *Progress) ManagerError![]const u8 {
        const gpa = manager.gpa;
        var id_text = try seedIdFor(gpa, seed_name);
        defer id_text.deinit();
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        const seed_romfs = try fsmod.join(arena, &.{ seed_folder, manifest.romfs_folder_name });
        var relative_paths: std.ArrayList([]const u8) = .empty;
        try collectFilesBelow(manager.fs, arena, seed_romfs, "", &relative_paths);
        if (relative_paths.items.len == 0) return progress.fail(error.NoRomfsInArchive, "The seed folder {s} has no romfs files.", .{seed_folder});

        const is_new = manager.findModIndex(id_text.slice()) == null;
        if (is_new) {
            var seed = try ModManifest.init(gpa, id_text.slice(), seed_name);
            errdefer seed.deinit(gpa);
            seed.kind = .seed;
            try seed.seed_name.append(seed_name);
            seed.state = .enabled;
            seed.priority = manager.highestPriority() + 1;
            try manager.mods.append(gpa, seed);
            try manager.system.mod_states.append(gpa, .{ .mod_id = try String.from(gpa, id_text.slice()), .enabled = true, .priority = seed.priority });
        } else {
            // rebuilt: files the generator wrote again hold none of the merges any more
            try manager.forgetRewrittenSeedOverlays(arena, id_text.slice(), seed_folder);
        }
        const seed_index = manager.findModIndex(id_text.slice()).?; // proven: found or appended above
        const seed = &manager.mods.items[seed_index];
        seed.linked_folder.clear();
        try seed.linked_folder.append(seed_folder);
        for (seed.diffs.items) |*diff| diff.deinit(gpa);
        seed.diffs.clearRetainingCapacity();
        for (relative_paths.items) |relative_path| {
            var path_text = try String.from(gpa, relative_path);
            errdefer path_text.deinit();
            try seed.diffs.append(gpa, .{ .relative_path = path_text, .content_digest = @splat(0), .kind = .whole_file, .mutated_ranges = .empty, .is_evaluated = false });
        }
        const mod_folder = try manager.modFolderPath(id_text.slice());
        defer gpa.free(mod_folder);
        try manager.fs.makePath(mod_folder);
        try manager.evaluateDiffsOfMod(seed_index, vanilla, progress, true);
        try manager.saveModManifest(&manager.mods.items[seed_index]);
        manager.sortByPriority();
        try manager.refreshModStates();
        try manager.save();
        return manager.mods.items[manager.findModIndex(id_text.slice()).?].idText(); // proven: registered above
    }

    /// Where a seed is now, as the window finds it (switched on, or off): `folder` "" when it is gone.
    pub const SeedLocation = struct {
        seed_name: []const u8,
        folder: []const u8,
        is_switched_on: bool,
    };

    /// Follows the seeds' folders (the generator and Play This Seed rename them when they switch seeds): each seed
    /// entry gets its folder and on/off state from `locations`; a seed whose folder is gone is removed from the list.
    pub fn updateSeedLocations(manager: *ModManager, locations: []const SeedLocation) (Allocator.Error || fsmod.FsError)!void {
        var index: usize = 0;
        while (index < manager.mods.items.len) {
            const seed = &manager.mods.items[index];
            if (!seed.isSeed()) {
                index += 1;
                continue;
            }
            var found: ?SeedLocation = null;
            for (locations) |location| {
                if (std.mem.eql(u8, location.seed_name, seed.seed_name.slice()) and location.folder.len > 0) found = location;
            }
            if (found) |location| {
                const folder_moved = !std.mem.eql(u8, seed.linked_folder.slice(), location.folder);
                seed.linked_folder.clear();
                try seed.linked_folder.append(location.folder);
                // the folder is kept in its manifest.json, so the next start (or the command-line tool) finds it
                if (folder_moved) try manager.saveModManifest(seed);
                seed.state = if (location.is_switched_on) .enabled else .disabled;
                index += 1;
            } else if (seed.linked_folder.length() > 0 and manager.fs.isDir(seed.linked_folder.slice())) {
                // not in these places (another output folder is chosen): left as it is
                index += 1;
            } else {
                // the seed was deleted: nothing of it to put back, its entry goes
                var seed_id = try String.from(manager.gpa, seed.idText());
                defer seed_id.deinit();
                manager.dropSeedOverlayRecords(seed_id.slice());
                manager.uninstallMod(seed_id.slice()) catch |err| switch (err) {
                    error.ModNotInstalled => index += 1,
                    else => |other| return other,
                };
            }
        }
        try manager.refreshModStates();
        try manager.save();
    }

    /// Gives a mod the name the window shows ("" puts its own name back). Its id and folders keep the original.
    pub fn renameMod(manager: *ModManager, mod_id: []const u8, shown_name: []const u8) (Allocator.Error || fsmod.FsError || error{ModNotInstalled})!void {
        const mod = manager.findMod(mod_id) orelse return error.ModNotInstalled;
        const trimmed = std.mem.trim(u8, shown_name, " \t\r\n");
        mod.custom_name.clear();
        if (!std.mem.eql(u8, trimmed, mod.display_name.slice())) try mod.custom_name.append(trimmed);
        try manager.saveModManifest(mod);
    }

    /// True when `path` holds a file whose BLAKE3 is `digest`.
    fn fileHasDigest(manager: *const ModManager, allocator: Allocator, path: []const u8, digest: [32]u8) bool {
        const bytes = manager.fs.readAll(allocator, path) catch return false;
        defer allocator.free(bytes);
        return std.mem.eql(u8, &hash.blake3(bytes), &digest);
    }

    /// The seed and romfs path of a seed overlay record ("seed:<id>/<path>"), or null.
    fn splitSeedOverlayPath(path_in_record: []const u8) ?struct { seed_id: []const u8, relative_path: []const u8 } {
        if (!isSeedOverlayPath(path_in_record)) return null;
        const rest = path_in_record[manifest.seed_overlay_prefix.len..];
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return null;
        return .{ .seed_id = rest[0..slash], .relative_path = rest[slash + 1 ..] };
    }

    /// Puts a seed's own version of a file back where a merge was written (the record `deployed`). True when it was
    /// put back. When the seed's file is no longer the merge (the generator wrote the seed again), the new file stays
    /// and only the kept original is dropped.
    fn restoreSeedOverlay(manager: *ModManager, arena: Allocator, deployed: *const manifest.DeployedFile) bool {
        const parts = splitSeedOverlayPath(deployed.path_in_mods_folder.slice()) orelse return false;
        const seed = manager.findMod(parts.seed_id) orelse return false;
        const original_path = manager.seedOriginalPath(arena, parts.seed_id, parts.relative_path) catch return false;
        if (!manager.fs.isFile(original_path)) return false;
        defer manager.fs.deleteFile(original_path) catch {};
        if (seed.linked_folder.length() == 0) return false;
        const target_path = fsmod.join(arena, &.{ seed.linked_folder.slice(), manifest.romfs_folder_name, parts.relative_path }) catch return false;
        if (!manager.fileHasDigest(arena, target_path, deployed.written_digest)) return false;
        manager.fs.copyFile(original_path, target_path) catch return false;
        return true;
    }

    /// Puts back every file of seed `seed_id` a merge was written into (it is being removed from the list).
    fn restoreAllOverlaysOfSeed(manager: *ModManager, seed_id: []const u8) Allocator.Error!void {
        var arena_state = std.heap.ArenaAllocator.init(manager.gpa);
        defer arena_state.deinit();
        for (manager.system.deployment.files.items) |*file| {
            const parts = splitSeedOverlayPath(file.path_in_mods_folder.slice()) orelse continue;
            if (std.mem.eql(u8, parts.seed_id, seed_id)) _ = manager.restoreSeedOverlay(arena_state.allocator(), file);
        }
        manager.dropSeedOverlayRecords(seed_id);
    }

    /// Forgets the records of merges written into seed `seed_id` (put back, or the seed is gone).
    fn dropSeedOverlayRecords(manager: *ModManager, seed_id: []const u8) void {
        var index: usize = 0;
        while (index < manager.system.deployment.files.items.len) {
            const file = &manager.system.deployment.files.items[index];
            const parts = splitSeedOverlayPath(file.path_in_mods_folder.slice()) orelse {
                index += 1;
                continue;
            };
            if (std.mem.eql(u8, parts.seed_id, seed_id)) {
                file.deinit();
                _ = manager.system.deployment.files.orderedRemove(index);
            } else index += 1;
        }
    }

    /// After a rebuild: the files of `seed_folder` that no longer hold the merge the manager wrote are the seed's new
    /// own files, so their kept originals and records go (the next deploy merges into them again).
    fn forgetRewrittenSeedOverlays(manager: *ModManager, arena: Allocator, seed_id: []const u8, seed_folder: []const u8) Allocator.Error!void {
        var index: usize = 0;
        while (index < manager.system.deployment.files.items.len) {
            const file = &manager.system.deployment.files.items[index];
            const parts = splitSeedOverlayPath(file.path_in_mods_folder.slice()) orelse {
                index += 1;
                continue;
            };
            const target_path = try fsmod.join(arena, &.{ seed_folder, manifest.romfs_folder_name, parts.relative_path });
            if (!std.mem.eql(u8, parts.seed_id, seed_id) or manager.fileHasDigest(arena, target_path, file.written_digest)) {
                index += 1;
                continue;
            }
            const original_path = try manager.seedOriginalPath(arena, seed_id, parts.relative_path);
            manager.fs.deleteFile(original_path) catch {};
            file.deinit();
            _ = manager.system.deployment.files.orderedRemove(index);
        }
    }

    /// mods/merged/<first 16 hex digits of the path's BLAKE3>: where merged versions of one game file are kept.
    fn mergedFolderOf(manager: *const ModManager, relative_path: []const u8) Allocator.Error![]u8 {
        const path_hex = hash.hexLower(hash.blake3(relative_path));
        return manager.storagePath(&.{ manifest.merged_folder_name, path_hex[0..16] });
    }

    // --------------------------------------------------------------------------------------------------- deploying

    /// Puts the switched-on mods into `mods_folder` (see the top of this file), on about 75% of the CPU cores. Files
    /// already there from the last deploy are kept when unchanged; files no longer wanted are removed (only ones the
    /// manager put there). `vanilla`: the game, needed only when files must be merged (null: no game chosen).
    /// `code_targets`: where HSML code mods go (`codeTargetsFor(mods_folder)`). Refuses while conflicts are unresolved.
    pub fn deployMergedModAssets(manager: *ModManager, mods_folder: []const u8, code_targets: CodeTargets, vanilla: ?*VanillaBase, progress: *Progress) ManagerError!DeployReport {
        const gpa = manager.gpa;
        var report = DeployReport{};
        const validation = try manager.validateActiveModConflicts(gpa);
        defer gpa.free(validation.unresolved_conflicts);
        if (!validation.isClear()) return progress.fail(error.UnresolvedModConflicts, "{d} file conflicts between your mods aren't resolved yet (first: {s}). Choose which mod wins on the Mod Manager tab.", .{ validation.unresolved_conflicts.len, validation.unresolved_conflicts[0].relative_path });

        const mods_folder_absolute = try manager.fs.absolute(gpa, mods_folder);
        defer gpa.free(mods_folder_absolute);
        const storage_absolute = try manager.fs.absolute(gpa, manager.root_folder.slice());
        defer gpa.free(storage_absolute);
        if (mods_folder_absolute.len == 0 or fsmod.isInside(storage_absolute, mods_folder_absolute) or fsmod.isInside(mods_folder_absolute, storage_absolute)) {
            return progress.fail(error.InvalidModsFolder, "The output folder {s} can't hold the Mod Manager's mods: it is its own storage folder. Choose the game's mods folder as the output folder (Auto Detect finds it).", .{mods_folder});
        }

        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const jobs = try manager.planDeployJobs(arena, mods_folder_absolute, try manager.ownedDeployFolders(arena, mods_folder_absolute));

        // what the last deploy left there, by path: unchanged files stay
        const same_mods_folder = fsmod.samePath(manager.system.deployment.mods_folder.slice(), mods_folder_absolute);
        var previously_deployed: std.StringHashMapUnmanaged(*const manifest.DeployedFile) = .empty;
        for (manager.system.deployment.files.items) |*file| {
            // a seed's merged files are where the seed is, whatever the output folder
            if (same_mods_folder or isSeedOverlayPath(file.path_in_mods_folder.slice())) try previously_deployed.put(arena, file.path_in_mods_folder.slice(), file);
        }
        var has_merges = false;
        for (jobs) |*job| {
            if (previously_deployed.get(job.path_in_mods_folder)) |deployed| {
                const still_there = if (job.seed_original_path != null)
                    manager.fileHasDigest(arena, job.target_path, deployed.written_digest)
                else
                    manager.fs.isFile(job.target_path);
                if (std.mem.eql(u8, &deployed.content_digest, &job.content_key) and still_there) {
                    job.is_already_deployed = true;
                    job.written_digest = deployed.written_digest;
                    report.files_unchanged += 1;
                    continue;
                }
            }
            if (job.source == .merge) has_merges = true;
        }
        if (has_merges) {
            const base = vanilla orelse return progress.fail(error.GameNeededForMerge, "Some of your mods change the same files, and merging them needs your game: choose it on the General Settings tab.", .{});
            // a compression dictionary is built on first use, which two threads must not do at the same time
            for (base.zstd_context.dictionaries.items) |dictionary| base.zstd_context.prepare(dictionary.name) catch return error.OutOfMemory;
        }

        // first remove what isn't wanted any more (a file can move from a mod's folder to the merged one)
        const old_mods_folder = manager.system.deployment.mods_folder.slice();
        var wanted_paths: std.StringHashMapUnmanaged(void) = .empty;
        for (jobs) |*job| try wanted_paths.put(arena, job.path_in_mods_folder, {});
        var old_top_folders: std.ArrayList([]const u8) = .empty;
        for (manager.system.deployment.files.items) |*file| {
            const top = deployedTopFolderOf(file.path_in_mods_folder.slice()) orelse continue;
            for (old_top_folders.items) |known| {
                if (std.mem.eql(u8, known, top)) break;
            } else try old_top_folders.append(arena, top);
        }
        for (manager.system.deployment.files.items) |*file| {
            const path_in_folder = file.path_in_mods_folder.slice();
            if (isSeedOverlayPath(path_in_folder)) {
                if (wanted_paths.contains(path_in_folder)) continue;
                if (manager.restoreSeedOverlay(arena, file)) report.files_removed += 1;
                continue;
            }
            if (same_mods_folder and wanted_paths.contains(path_in_folder)) continue;
            // a code mod's file is the code deploy's (`deployCodeMods`); every other record is a file the manager wrote
            if (std.mem.startsWith(u8, path_in_folder, manifest.port_file_prefix)) continue;
            const stale_path = try fsmod.join(arena, &.{ old_mods_folder, path_in_folder });
            manager.fs.deleteFile(stale_path) catch continue;
            report.files_removed += 1;
        }
        try removeEmptyDeployedFolders(manager.fs, arena, old_mods_folder, old_top_folders.items);

        var pool = DeployPool{ .gpa = gpa, .manager = manager, .vanilla = vanilla, .jobs = jobs };
        archive.runOnWorkerThreads(gpa, &pool, DeployPool.work, jobs.len);

        // the record is the files that are there now (a failed one isn't), so the next deploy cleans up exactly
        var new_record_files: std.ArrayList(manifest.DeployedFile) = .empty;
        errdefer {
            for (new_record_files.items) |*file| file.deinit();
            new_record_files.deinit(gpa);
        }
        var first_failure: ?*const DeployJob = null;
        for (jobs) |*job| {
            if (job.failure != null) {
                if (first_failure == null) first_failure = job;
                continue;
            }
            if (!job.is_already_deployed) switch (job.source) {
                .copy => report.files_copied += 1,
                .merge => {
                    report.files_merged += 1;
                    if (job.merged_from_cache) report.merged_from_cache += 1;
                },
            };
            try new_record_files.append(gpa, .{ .path_in_mods_folder = try String.from(gpa, job.path_in_mods_folder), .content_digest = job.content_key, .written_digest = job.written_digest });
        }
        const code_failure = try manager.deployCodeMods(arena, code_targets, progress, &report, &new_record_files);
        for (manager.system.deployment.files.items) |*file| file.deinit();
        manager.system.deployment.files.deinit(gpa);
        manager.system.deployment.files = new_record_files;
        manager.system.deployment.mods_folder.clear();
        try manager.system.deployment.mods_folder.append(mods_folder_absolute);
        try manager.save();
        if (first_failure) |job| return progress.fail(job.failure.?, "{s} couldn't be written to the mods folder ({s}).", .{ job.path_in_mods_folder, @errorName(job.failure.?) });
        if (code_failure) |failure| return progress.fail(failure.err, "{s} couldn't be written into the game's folder ({s}). Close the game first: it keeps its code mods open while it runs.", .{ failure.target_path, @errorName(failure.err) });
        return report;
    }

    /// A code mod file that couldn't be written.
    const CodeDeployFailure = struct {
        target_path: []const u8,
        err: ManagerError,
    };

    /// One code mod file in a port's folder.
    const PortFile = struct {
        port_folder: []const u8,
        /// "mods/<Name>/hsml/<mod>.dll", "/" between folders
        port_path: []const u8,
        content_digest: [32]u8,
    };

    /// "port:<port folder>|<path>": the record of a code mod file (manifest.port_file_prefix).
    fn portRecordPath(arena: Allocator, port_folder: []const u8, port_path: []const u8) Allocator.Error![]u8 {
        return std.fmt.allocPrint(arena, "{s}{s}{c}{s}", .{ manifest.port_file_prefix, port_folder, manifest.port_file_separator, port_path });
    }

    fn splitPortRecordPath(path_in_record: []const u8) ?struct { port_folder: []const u8, port_path: []const u8 } {
        if (!std.mem.startsWith(u8, path_in_record, manifest.port_file_prefix)) return null;
        const rest = path_in_record[manifest.port_file_prefix.len..];
        const separator = std.mem.lastIndexOfScalar(u8, rest, manifest.port_file_separator) orelse return null;
        return .{ .port_folder = rest[0..separator], .port_path = rest[separator + 1 ..] };
    }

    /// Puts the switched-on code mods' files into every port folder of `port_folders` (one, or each build of a
    /// Longshot Nightly profile's version), highest in the list first when two have the same file, and takes out the
    /// code files of the last deploy no longer wanted. Their records are added to `record_files`. A handful of small
    /// files, so this runs on one thread (starting threads would take longer than the copies).
    fn deployCodeMods(manager: *ModManager, arena: Allocator, code_targets: CodeTargets, progress: *Progress, report: *DeployReport, record_files: *std.ArrayList(manifest.DeployedFile)) ManagerError!?CodeDeployFailure {
        const port_folders = code_targets.port_folders;
        const gpa = manager.gpa;
        // what the last deploy put into port folders, by the file's full path
        var previously_deployed: std.StringHashMapUnmanaged(PortFile) = .empty;
        for (manager.system.deployment.files.items) |*file| {
            const parts = splitPortRecordPath(file.path_in_mods_folder.slice()) orelse continue;
            try previously_deployed.put(arena, try fsmod.join(arena, &.{ parts.port_folder, parts.port_path }), .{ .port_folder = parts.port_folder, .port_path = parts.port_path, .content_digest = file.content_digest });
        }

        // what is wanted now (the list is highest priority first: the first mod with a path wins it)
        var wanted: std.StringArrayHashMapUnmanaged(PortFile) = .empty;
        var has_code_mod = false;
        var has_mod_for_hsml = false;
        var has_switch_code_mod = false;
        var has_switch_mod_for_hsml = false;
        // a Switch module's slot ("subsdk3", lower-case) and the folder that uses it
        var module_slots: std.StringHashMapUnmanaged([]const u8) = .empty;
        for (manager.mods.items) |*mod| {
            if (!mod.isSwitchedOn() or !mod.isCodeMod()) continue;
            if (codeTargetOf(mod) == .switch_emulator) {
                has_switch_code_mod = true;
                const emulator_folder = code_targets.emulator_mods_folder orelse continue;
                for (mod.diffs.items) |*diff| {
                    const module_path = diff.relative_path.slice();
                    const target_path = try fsmod.join(arena, &.{ emulator_folder, module_path });
                    if (archive.isSwitchModulePath(module_path)) {
                        const module_folder = module_path[0..std.mem.indexOfScalar(u8, module_path, '/').?]; // proven: a module path has folders
                        if (!std.ascii.eqlIgnoreCase(module_folder, "HSML")) has_switch_mod_for_hsml = true;
                        const slot_name = try std.ascii.allocLowerString(arena, fsmod.basename(module_path));
                        const slot = try module_slots.getOrPut(arena, slot_name);
                        if (slot.found_existing and !std.mem.eql(u8, slot.value_ptr.*, module_folder)) {
                            report.module_slot_clash = true;
                            progress.log("Mod Manager: {s} and {s} both use the exefs slot {s}, so one of them won't load: rename one's exefs/{s} to a slot no other mod folder uses (subsdk0 to subsdk9) in its kept files, then Reload.", .{ slot.value_ptr.*, module_folder, slot_name, slot_name });
                        } else slot.value_ptr.* = module_folder;
                    }
                    const wanted_slot = try wanted.getOrPut(arena, target_path);
                    if (wanted_slot.found_existing) continue;
                    wanted_slot.value_ptr.* = .{ .port_folder = emulator_folder, .port_path = module_path, .content_digest = diff.content_digest };
                }
                continue;
            }
            has_code_mod = true;
            for (mod.diffs.items) |*diff| {
                if (std.mem.startsWith(u8, diff.relative_path.slice(), "mods/")) has_mod_for_hsml = true;
            }
            for (port_folders) |port_folder| {
                for (mod.diffs.items) |*diff| {
                    const target_path = try fsmod.join(arena, &.{ port_folder, diff.relative_path.slice() });
                    const slot = try wanted.getOrPut(arena, target_path);
                    if (slot.found_existing) {
                        progress.log("Mod Manager: {s} is in two code mods; the one higher in the list is used.", .{diff.relative_path.slice()});
                        continue;
                    }
                    slot.value_ptr.* = .{ .port_folder = port_folder, .port_path = diff.relative_path.slice(), .content_digest = diff.content_digest };
                }
            }
        }
        if (has_code_mod and port_folders.len == 0) {
            report.code_mods_without_port = true;
            progress.log("Mod Manager: the PC version of HSML and its mods runs only in Longshot and Triforce (built on this computer), and the output folder isn't one of their mods folders, so they weren't put in. For an emulator, install the Switch zips instead.", .{});
        }
        if (has_switch_code_mod and code_targets.emulator_mods_folder == null) {
            report.switch_mods_without_emulator = true;
            progress.log("Mod Manager: the Switch version of HSML and its mods runs only in an emulator, and the output folder isn't an emulator's mods folder, so they weren't put in. For Longshot or Triforce, install the Windows or Linux zips instead.", .{});
        }

        // files no longer wanted: removed when they are still what the manager wrote (a file the player replaced stays)
        var previous_iterator = previously_deployed.iterator();
        while (previous_iterator.next()) |entry| {
            if (wanted.contains(entry.key_ptr.*)) continue;
            if (manager.fileHasDigest(arena, entry.key_ptr.*, entry.value_ptr.content_digest)) {
                manager.fs.deleteFile(entry.key_ptr.*) catch continue;
                report.files_removed += 1;
                try removeEmptiedPortFolders(manager.fs, arena, entry.value_ptr.port_folder, entry.value_ptr.port_path);
            }
        }

        var failure: ?CodeDeployFailure = null;
        var wanted_iterator = wanted.iterator();
        while (wanted_iterator.next()) |entry| {
            const target_path = entry.key_ptr.*;
            const port_file = entry.value_ptr.*;
            const was_ours = previously_deployed.get(target_path) != null;
            if (manager.fs.isFile(target_path)) {
                if (manager.fileHasDigest(arena, target_path, port_file.content_digest)) {
                    report.files_unchanged += 1;
                    // the same file put there by hand stays the player's: not recorded, never removed
                    if (was_ours) try appendPortRecord(gpa, arena, record_files, port_file);
                    continue;
                }
                if (!was_ours) {
                    report.code_files_left_alone += 1;
                    progress.log("Mod Manager: left {s} alone: a different file the Mod Manager didn't put there is in the way.", .{target_path});
                    continue;
                }
            }
            const source_path = try manager.codeModSourcePath(arena, port_file);
            const written: ManagerError!void = blk: {
                manager.fs.makePath(fsmod.dirname(target_path)) catch |err| break :blk err;
                manager.fs.copyFile(source_path, target_path) catch |err| break :blk err;
                break :blk {};
            };
            written catch |err| {
                if (failure == null) failure = .{ .target_path = target_path, .err = err };
                // the old version, when it is still there, stays recorded so a later deploy can replace or remove it
                if (was_ours and manager.fs.isFile(target_path)) {
                    var kept = port_file;
                    kept.content_digest = previously_deployed.get(target_path).?.content_digest; // proven: was_ours
                    try appendPortRecord(gpa, arena, record_files, kept);
                }
                continue;
            };
            report.code_files_copied += 1;
            try appendPortRecord(gpa, arena, record_files, port_file);
        }

        // a Switch mod without HSML's module beside it has no Mod Menu
        if (has_switch_mod_for_hsml) {
            if (code_targets.emulator_mods_folder) |emulator_folder| {
                const hsml_exefs = try fsmod.join(arena, &.{ emulator_folder, "HSML", "exefs" });
                if (!manager.fs.isDir(hsml_exefs)) {
                    report.hsml_missing = true;
                    progress.log("Mod Manager: HSML itself isn't in {s}: install HSML's Switch zip in the Mod Manager too, and switch HSML on once in the emulator's Add-Ons list.", .{emulator_folder});
                }
            }
        }
        // a code mod without HSML itself in the port won't load
        if (has_mod_for_hsml) {
            for (port_folders) |port_folder| {
                if (!hasHsmlCore(manager.fs, arena, port_folder)) {
                    report.hsml_missing = true;
                    progress.log("Mod Manager: HSML itself isn't in {s}: install HSML's own zip in the Mod Manager too, or the code mods won't load.", .{port_folder});
                }
            }
        }
        return failure;
    }

    /// Where the code mod that has `port_file` keeps it (the first switched-on code mod with that path and digest).
    fn codeModSourcePath(manager: *ModManager, arena: Allocator, port_file: PortFile) Allocator.Error![]const u8 {
        for (manager.mods.items) |*mod| {
            if (!mod.isSwitchedOn() or !mod.isCodeMod()) continue;
            const diff = mod.findDiff(port_file.port_path) orelse continue;
            if (std.mem.eql(u8, &diff.content_digest, &port_file.content_digest)) return manager.modFilePathIn(arena, mod, port_file.port_path);
        }
        return ""; // not reached: every wanted file comes from a switched-on code mod
    }

    /// One file to put into the mods folder.
    const DeployJob = struct {
        /// "GogglesModManager_<id>/romfs/<path>"
        path_in_mods_folder: []const u8,
        target_path: []const u8,
        relative_path: []const u8,
        /// copy: the mod's file's digest; merge: a digest of everything the merged file is made from
        content_key: [32]u8,
        source: union(enum) {
            /// the mod's own file (backups/<id>/data/romfs/<path>)
            copy: []const u8,
            /// the layers to merge, in the order they are written (lowest priority / chosen loser first)
            merge: []const MergeInput,
        },
        /// merged into a seed's own folder: where the seed's own version is kept (backed up before the first merge)
        seed_original_path: ?[]const u8 = null,
        /// a seed overlay: BLAKE3 of the bytes written
        written_digest: [32]u8 = @splat(0),
        is_already_deployed: bool = false,
        merged_from_cache: bool = false,
        failure: ?ManagerError = null,
    };

    const MergeInput = struct {
        mod_file_path: []const u8,
        kind: diff_engine.MutationKind,
        ranges: []const diff_engine.OffsetRange,
    };

    /// Every file the switched-on mods put into the mods folder. Allocated in `arena`.
    /// The folders of `mods_folder` the last deploy wrote files into (the manager's own, by its record).
    fn ownedDeployFolders(manager: *const ModManager, arena: Allocator, mods_folder: []const u8) Allocator.Error!std.StringHashMapUnmanaged(void) {
        var owned: std.StringHashMapUnmanaged(void) = .empty;
        if (!fsmod.samePath(manager.system.deployment.mods_folder.slice(), mods_folder)) return owned;
        for (manager.system.deployment.files.items) |*file| {
            const top = deployedTopFolderOf(file.path_in_mods_folder.slice()) orelse continue;
            try owned.put(arena, top, {});
        }
        return owned;
    }

    /// The folder `mod`'s own files go into in `mods_folder`: its deploy folder, or "<it> (Mod Manager)" when the
    /// player has a folder of that name the manager didn't write (`owned`: the folders it did).
    fn deployFolderIn(manager: *const ModManager, arena: Allocator, mod: *const ModManifest, mods_folder: []const u8, owned: *const std.StringHashMapUnmanaged(void)) Allocator.Error![]const u8 {
        const name = if (mod.deploy_folder.length() > 0) mod.deploy_folder.slice() else try deployFolderNameFor(arena, mod.display_name.slice(), mod.idText());
        if (owned.contains(name)) return name;
        const folder = try fsmod.join(arena, &.{ mods_folder, name });
        if (!manager.fs.exists(folder)) return name;
        return std.fmt.allocPrint(arena, "{s} (Mod Manager)", .{name});
    }

    fn planDeployJobs(manager: *ModManager, arena: Allocator, mods_folder: []const u8, owned_folders: std.StringHashMapUnmanaged(void)) Allocator.Error![]DeployJob {
        var jobs: std.ArrayList(DeployJob) = .empty;
        var paths = try manager.layersByPath(arena);
        var iterator = paths.iterator();
        while (iterator.next()) |entry| {
            const relative_path = entry.key_ptr.*;
            const all_layer_refs = entry.value_ptr.items;
            // mods with byte-for-byte the same file count once (the highest priority one is kept)
            var layer_refs: std.ArrayList(LayerRef) = .empty;
            for (all_layer_refs) |layer_ref| {
                const digest = manager.mods.items[layer_ref.mod_index].diffs.items[layer_ref.diff_index].content_digest;
                var duplicate = false;
                for (layer_refs.items) |kept| {
                    if (std.mem.eql(u8, &manager.mods.items[kept.mod_index].diffs.items[kept.diff_index].content_digest, &digest)) duplicate = true;
                }
                if (!duplicate) try layer_refs.append(arena, layer_ref);
            }

            // a switched-on seed among them: the merge goes into the seed's own folder (a second copy in another
            // folder would leave it to the game which one is used); the seed alone keeps its own file
            var seed_ref: ?LayerRef = null;
            for (layer_refs.items) |layer_ref| {
                if (manager.mods.items[layer_ref.mod_index].isSeed()) seed_ref = layer_ref;
            }
            if (seed_ref != null and layer_refs.items.len == 1) continue;

            if (layer_refs.items.len == 1) {
                const layer_ref = layer_refs.items[0];
                const mod = &manager.mods.items[layer_ref.mod_index];
                const mod_folder_name = try manager.deployFolderIn(arena, mod, mods_folder, &owned_folders);
                const path_in_folder = try std.fmt.allocPrint(arena, "{s}/{s}/{s}", .{ mod_folder_name, manifest.romfs_folder_name, relative_path });
                try jobs.append(arena, .{
                    .path_in_mods_folder = path_in_folder,
                    .target_path = try fsmod.join(arena, &.{ mods_folder, path_in_folder }),
                    .relative_path = relative_path,
                    .content_key = mod.diffs.items[layer_ref.diff_index].content_digest,
                    .source = .{ .copy = try manager.modFilePathIn(arena, mod, relative_path) },
                });
                continue;
            }

            // several mods: the merge order from priorities and the player's choices
            const priorities = try arena.alloc(u32, layer_refs.items.len);
            for (layer_refs.items, priorities) |layer_ref, *priority| priority.* = manager.mods.items[layer_ref.mod_index].priority;
            var precedences: std.ArrayList(diff_engine.LayerPrecedence) = .empty;
            for (layer_refs.items, 0..) |first_ref, first| {
                for (layer_refs.items[first + 1 ..], first + 1..) |second_ref, second| {
                    const first_id = manager.mods.items[first_ref.mod_index].idText();
                    const second_id = manager.mods.items[second_ref.mod_index].idText();
                    const winner_id = manager.system.chosenWinner(relative_path, first_id, second_id) orelse continue;
                    const first_wins = std.mem.eql(u8, winner_id, first_id);
                    try precedences.append(arena, .{ .winner = if (first_wins) first else second, .loser = if (first_wins) second else first });
                }
            }
            const order = try diff_engine.orderLayersForMerge(arena, priorities, precedences.items);
            const inputs = try arena.alloc(MergeInput, order.len);
            var key_hasher = std.crypto.hash.Blake3.init(.{});
            key_hasher.update(relative_path);
            for (order, inputs) |layer_position, *input| {
                const layer_ref = layer_refs.items[layer_position];
                const mod = &manager.mods.items[layer_ref.mod_index];
                const diff = &mod.diffs.items[layer_ref.diff_index];
                input.* = .{
                    // a seed's input is always its kept original (made before the merge is written over the file)
                    .mod_file_path = if (mod.isSeed()) try manager.seedOriginalPath(arena, mod.idText(), relative_path) else try manager.modFilePathIn(arena, mod, relative_path),
                    .kind = if (diff.is_evaluated) diff.kind else .whole_file,
                    .ranges = diff.mutated_ranges.items,
                };
                key_hasher.update(&diff.content_digest);
                key_hasher.update(&[_]u8{@intFromEnum(input.kind)});
            }
            var content_key: [32]u8 = undefined;
            key_hasher.final(&content_key);
            if (seed_ref) |layer_ref| {
                const seed = &manager.mods.items[layer_ref.mod_index];
                if (seed.linked_folder.length() == 0) continue; // its folder isn't known: nothing to merge into
                try jobs.append(arena, .{
                    .path_in_mods_folder = try std.fmt.allocPrint(arena, "{s}{s}/{s}", .{ manifest.seed_overlay_prefix, seed.idText(), relative_path }),
                    .target_path = try fsmod.join(arena, &.{ seed.linked_folder.slice(), manifest.romfs_folder_name, relative_path }),
                    .relative_path = relative_path,
                    .content_key = content_key,
                    .source = .{ .merge = inputs },
                    .seed_original_path = try manager.seedOriginalPath(arena, seed.idText(), relative_path),
                });
                continue;
            }
            const path_in_folder = try std.fmt.allocPrint(arena, "{s}/{s}/{s}", .{ merged_deployed_folder, manifest.romfs_folder_name, relative_path });
            try jobs.append(arena, .{
                .path_in_mods_folder = path_in_folder,
                .target_path = try fsmod.join(arena, &.{ mods_folder, path_in_folder }),
                .relative_path = relative_path,
                .content_key = content_key,
                .source = .{ .merge = inputs },
            });
        }
        return jobs.items;
    }

    /// Where a mod's own version of `relative_path` is: an archive mod's in backups/<id>/data/romfs; a seed's in its
    /// folder, or, while another mod is merged into that file, the seed's own version kept in backups/<id>/originals.
    fn modFilePathIn(manager: *const ModManager, allocator: Allocator, mod: *const ModManifest, relative_path: []const u8) Allocator.Error![]u8 {
        switch (mod.kind) {
            .archive => return fsmod.join(allocator, &.{ manager.root_folder.slice(), manifest.backups_folder_name, mod.idText(), manifest.mod_data_folder_name, manifest.romfs_folder_name, relative_path }),
            .code => return fsmod.join(allocator, &.{ manager.root_folder.slice(), manifest.backups_folder_name, mod.idText(), manifest.mod_data_folder_name, manifest.port_folder_name, relative_path }),
            .seed => {
                const original = try manager.seedOriginalPath(allocator, mod.idText(), relative_path);
                if (manager.fs.isFile(original) or mod.linked_folder.length() == 0) return original;
                allocator.free(original);
                return fsmod.join(allocator, &.{ mod.linked_folder.slice(), manifest.romfs_folder_name, relative_path });
            },
        }
    }

    /// backups/<seed id>/originals/romfs/<path>: the seed's own version of a file other mods are merged into.
    fn seedOriginalPath(manager: *const ModManager, allocator: Allocator, seed_id: []const u8, relative_path: []const u8) Allocator.Error![]u8 {
        return fsmod.join(allocator, &.{ manager.root_folder.slice(), manifest.backups_folder_name, seed_id, seed_originals_folder_name, manifest.romfs_folder_name, relative_path });
    }

    /// The merged file of `job`: from mods/merged when it was made before from the same inputs, else merged now,
    /// compressed again with the game's dictionary when it is a .zs, and kept there. Allocated with `allocator`.
    fn mergedFileBytes(manager: *ModManager, allocator: Allocator, vanilla: *VanillaBase, job: *DeployJob, inputs: []const MergeInput, reusable: *zstd.ReusableCompression) ManagerError![]u8 {
        const merged_folder = try manager.mergedFolderOf(job.relative_path);
        defer manager.gpa.free(merged_folder);
        const key_hex = hash.hexLower(job.content_key);
        const cached_name = try std.fmt.allocPrint(allocator, "{s}.bin", .{key_hex});
        defer allocator.free(cached_name);
        const cached_path = try fsmod.join(allocator, &.{ merged_folder, cached_name });
        defer allocator.free(cached_path);
        if (manager.fs.readAll(allocator, cached_path)) |cached| {
            job.merged_from_cache = true;
            return cached;
        } else |_| {}

        const vanilla_file = try vanilla.readDecoded(allocator, job.relative_path);
        defer if (vanilla_file) |file| allocator.free(file.data);
        var dictionary: ?[]const u8 = if (vanilla_file) |file| file.dictionary else null;

        const layer_contents = try allocator.alloc(diff_engine.LayerContent, inputs.len);
        defer allocator.free(layer_contents);
        var decoded_count: usize = 0;
        defer for (layer_contents[0..decoded_count]) |layer| allocator.free(layer.content);
        for (inputs, layer_contents) |input, *layer| {
            const stored = manager.fs.readAll(allocator, input.mod_file_path) catch |err| return err;
            const decoded = try vanilla.decode(allocator, job.relative_path, stored);
            // a new file: compressed like the mods' own copy
            if (dictionary == null and vanilla_file == null) dictionary = decoded.dictionary;
            layer.* = .{ .kind = input.kind, .ranges = input.ranges, .content = decoded.data };
            decoded_count += 1;
        }
        const merged = try diff_engine.synthesizeMergedFile(allocator, if (vanilla_file) |file| file.data else null, layer_contents);
        const output = if (vanilla_cache.isCompressedPath(job.relative_path)) blk: {
            defer allocator.free(merged);
            break :blk vanilla.zstd_context.compressReusing(allocator, merged, dictionary, reusable) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.UnknownDictionary => return error.UnknownDictionary,
                else => return error.CompressFailed,
            };
        } else merged;
        // kept for the next deploy (best-effort: a merge that isn't cached is only made again)
        manager.fs.makePath(merged_folder) catch return output;
        manager.fs.writeAtomic(allocator, cached_path, output) catch {};
        return output;
    }
};

/// One file of a mod compared with the game, on a worker thread.
const DiffJob = struct {
    diff_index: usize,
    /// owned (the manager's allocator)
    mod_file_path: []u8,
    /// points into the mod's manifest
    relative_path: []const u8,
    vanilla_key: diff_index_mod.VanillaKey,
    content_digest: [32]u8 = @splat(0),
    kind: diff_engine.MutationKind = .whole_file,
    /// owned (the manager's allocator)
    ranges: []diff_engine.OffsetRange = &.{},
    failure: ?ManagerError = null,

    fn deinit(job: *DiffJob, gpa: Allocator) void {
        gpa.free(job.mod_file_path);
        gpa.free(job.ranges);
    }
};

const DiffPool = struct {
    gpa: Allocator,
    fs: Fs,
    vanilla: *VanillaBase,
    jobs: []DiffJob,
    next_job: std.atomic.Value(usize) = .init(0),

    fn work(pool: *DiffPool) void {
        while (true) {
            const job_index = pool.next_job.fetchAdd(1, .monotonic);
            if (job_index >= pool.jobs.len) return;
            const job = &pool.jobs[job_index];
            pool.compare(job) catch |err| {
                job.failure = err;
            };
        }
    }

    fn compare(pool: *DiffPool, job: *DiffJob) ManagerError!void {
        const stored = try pool.fs.readAll(pool.gpa, job.mod_file_path);
        job.content_digest = hash.blake3(stored);
        // why the game's own copy is read whole: the diff is over the decompressed bytes of both
        const vanilla_file = try pool.vanilla.readDecoded(pool.gpa, job.relative_path);
        defer if (vanilla_file) |file| pool.gpa.free(file.data);
        const modded = pool.vanilla.decode(pool.gpa, job.relative_path, stored) catch |err| switch (err) {
            // a .zs the game's dictionaries can't open: it can only replace the file whole
            error.InvalidData, error.UnknownDictionary => {
                job.kind = if (vanilla_file == null) .new_asset else .whole_file;
                return;
            },
            else => return err,
        };
        defer pool.gpa.free(modded.data);
        var mutation = try diff_engine.computeFileMutation(pool.gpa, if (vanilla_file) |file| file.data else null, modded.data, .{});
        job.kind = mutation.kind;
        job.ranges = mutation.ranges;
        mutation.ranges = &.{};
    }
};

const DeployPool = struct {
    gpa: Allocator,
    manager: *ModManager,
    vanilla: ?*VanillaBase,
    jobs: []ModManager.DeployJob,
    next_job: std.atomic.Value(usize) = .init(0),

    fn work(pool: *DeployPool) void {
        var reusable = zstd.ReusableCompression{};
        defer reusable.deinit();
        while (true) {
            const job_index = pool.next_job.fetchAdd(1, .monotonic);
            if (job_index >= pool.jobs.len) return;
            const job = &pool.jobs[job_index];
            if (job.is_already_deployed) continue;
            pool.deployOne(job, &reusable) catch |err| {
                job.failure = err;
            };
        }
    }

    fn deployOne(pool: *DeployPool, job: *ModManager.DeployJob, reusable: *zstd.ReusableCompression) ManagerError!void {
        const fs = pool.manager.fs;
        try fs.makePath(fsmod.dirname(job.target_path));
        switch (job.source) {
            .copy => |source_path| try fs.copyFile(source_path, job.target_path),
            .merge => |inputs| {
                const base = pool.vanilla orelse return error.GameNeededForMerge;
                if (job.seed_original_path) |original_path| {
                    // the seed's own version is kept before anything is written over it (once: a second merge into the
                    // same file finds it already kept)
                    if (!fs.isFile(original_path)) {
                        try fs.makePath(fsmod.dirname(original_path));
                        try fs.copyFile(job.target_path, original_path);
                    }
                }
                const merged = try pool.manager.mergedFileBytes(pool.gpa, base, job, inputs, reusable);
                defer pool.gpa.free(merged);
                try fs.writeAtomic(pool.gpa, job.target_path, merged);
                if (job.seed_original_path != null) job.written_digest = hash.blake3(merged);
            },
        }
    }
};

/// backups/<seed id>/originals: a seed's own versions of the files other mods are merged into.
const seed_originals_folder_name = "originals";

fn isSeedOverlayPath(path_in_record: []const u8) bool {
    return std.mem.startsWith(u8, path_in_record, manifest.seed_overlay_prefix);
}

/// A seed's id from its name: "seed-abc123" for GogglesOfTruth_ABC123 (lower-case letters, digits and "-").
pub fn seedIdFor(allocator: Allocator, seed_name: []const u8) Allocator.Error!String {
    const short_name = if (std.mem.startsWith(u8, seed_name, "GogglesOfTruth_")) seed_name["GogglesOfTruth_".len..] else seed_name;
    var id = try String.from(allocator, "seed-");
    errdefer id.deinit();
    for (short_name) |character| {
        if (std.ascii.isAlphanumeric(character)) try id.appendChar(std.ascii.toLower(character)) else try id.appendChar('-');
    }
    return id;
}

/// Every file below `root`/`relative` (paths relative to `root`, "/" between folders), added to `out` (in `arena`).
fn collectFilesBelow(fs: Fs, arena: Allocator, root: []const u8, relative: []const u8, out: *std.ArrayList([]const u8)) Allocator.Error!void {
    const folder = if (relative.len == 0) root else try fsmod.join(arena, &.{ root, relative });
    const names = fs.listDirSorted(arena, folder) catch return;
    for (names) |name| {
        const child = if (relative.len == 0) try arena.dupe(u8, name) else try std.fmt.allocPrint(arena, "{s}/{s}", .{ relative, name });
        if (fs.isDir(try fsmod.join(arena, &.{ root, child }))) {
            try collectFilesBelow(fs, arena, root, child, out);
        } else {
            try out.append(arena, child);
        }
    }
}

/// Removes the empty folders left inside the deployed GogglesModManager_* folders of `mods_folder` (deepest first).
fn appendPortRecord(gpa: Allocator, arena: Allocator, record_files: *std.ArrayList(manifest.DeployedFile), port_file: ModManager.PortFile) Allocator.Error!void {
    var path_text = try String.from(gpa, try ModManager.portRecordPath(arena, port_file.port_folder, port_file.port_path));
    errdefer path_text.deinit();
    try record_files.append(gpa, .{ .path_in_mods_folder = path_text, .content_digest = port_file.content_digest });
}

/// After a code mod file was removed from a port: its folders that are empty now go too ("mods/<Name>/hsml", then
/// "mods/<Name>"), but never the port folder itself, nor its "mods" and "bin" folders (the game's own).
fn removeEmptiedPortFolders(fs: Fs, arena: Allocator, port_folder: []const u8, port_path: []const u8) Allocator.Error!void {
    var folder_path = fsmod.dirname(port_path);
    while (folder_path.len > 0 and !std.mem.eql(u8, folder_path, ".")) {
        const is_top = std.mem.indexOfAny(u8, folder_path, "/\\") == null;
        if (is_top and (std.ascii.eqlIgnoreCase(folder_path, "mods") or std.ascii.eqlIgnoreCase(folder_path, "bin"))) return;
        const folder = try fsmod.join(arena, &.{ port_folder, folder_path });
        const names = fs.listDir(arena, folder) catch return;
        if (names.len > 0) return;
        fs.deleteTree(folder) catch return;
        if (is_top) return;
        folder_path = fsmod.dirname(folder_path);
    }
}

/// True when HSML itself is in `port_folder` (its core library, Windows or Linux).
fn hasHsmlCore(fs: Fs, arena: Allocator, port_folder: []const u8) bool {
    for ([_][]const u8{ "hsml/hsml.dll", "hsml/libhsml.so" }) |core_path| {
        const path = fsmod.join(arena, &.{ port_folder, core_path }) catch return false;
        if (fs.isFile(path)) return true;
    }
    return false;
}

/// The name and version in an HSML package's mod.txt ("name = My Mod", "version = 1.0.0") when it holds exactly one,
/// else empty texts. `port_paths` are the package's files below `files_root`. Allocated in `arena`.
fn readHsmlModInfo(fs: Fs, arena: Allocator, files_root: []const u8, port_paths: []const []const u8) Allocator.Error!struct { name: []const u8, version: []const u8 } {
    var mod_txt_path: ?[]const u8 = null;
    for (port_paths) |port_path| {
        if (!std.ascii.eqlIgnoreCase(fsmod.basename(port_path), "mod.txt")) continue;
        if (mod_txt_path != null) return .{ .name = "", .version = "" }; // several mods in one package
        mod_txt_path = port_path;
    }
    const found_path = mod_txt_path orelse return .{ .name = "", .version = "" };
    const text = fs.readAll(arena, try fsmod.join(arena, &.{ files_root, found_path })) catch return .{ .name = "", .version = "" };
    return .{ .name = modTxtValue(text, "name"), .version = modTxtValue(text, "version") };
}

/// The value of `key` in a mod.txt ("key = value" lines; "#" starts a comment line), or "".
pub fn modTxtValue(text: []const u8, key: []const u8) []const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        const equals = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..equals], " \t"), key)) continue;
        return std.mem.trim(u8, line[equals + 1 ..], " \t");
    }
    return "";
}

/// Where HSML code mods go for one output folder.
pub const CodeTargets = struct {
    /// the PC ports' root folders (HSML's PC build and its mods), absolute; empty when the output folder isn't a PC
    /// port's mods folder
    port_folders: []const []const u8 = &.{},
    /// the emulator's mods folder (HSML's Switch build and its mods), absolute; null when the output folder isn't one
    emulator_mods_folder: ?[]const u8 = null,
};

/// Where HSML code mods go for mods folder `mods_folder` (HSML's own install steps):
///   - a PC port's: the port's root folder, the one holding the game program (or its bin folder): Longshot, each build
///     of a Longshot Nightly profile's version, Triforce. Found as the checklist overlay finds it
///     (platform/overlayinstall.zig); none while the game isn't built.
///   - an emulator's load/0400486024DEC000: that folder itself, where each module folder goes beside HSML's.
/// In `allocator` (an arena).
pub fn codeTargetsFor(allocator: Allocator, env: *const Env, mods_folder: []const u8) error{OutOfMemory}!CodeTargets {
    if (mods_folder.len == 0) return .{};
    if (try saves.targetFor(allocator, env, mods_folder)) |target| {
        if (target.kind == .emulator) return .{ .emulator_mods_folder = target.mods };
    }
    const target = overlayinstall.targetFor(allocator, env, mods_folder) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{},
    };
    const absolute_folders = try allocator.alloc([]const u8, target.game_folders.len);
    for (target.game_folders, absolute_folders) |folder, *absolute| absolute.* = env.fs.absolute(allocator, folder) catch folder;
    return .{ .port_folders = absolute_folders };
}

/// Where a code mod goes: the Switch build's files are exefs module folders.
pub fn codeTargetOf(mod: *const ModManifest) archive.CodeModTarget {
    for (mod.diffs.items) |*diff| {
        if (archive.isSwitchModulePath(diff.relative_path.slice())) return .switch_emulator;
    }
    return .pc_port;
}

/// A mod's folder name in the game's mods folder, from its name (`display_name`): the characters a folder name can't
/// have become spaces, and a leading "_", "-" or "." (a switched-off folder) and trailing dots and spaces go. A name
/// a randomizer seed or the merged folder has gets "Mod " in front; an empty one is the mod's id. In `allocator`.
pub fn deployFolderNameFor(allocator: Allocator, display_name: []const u8, mod_id: []const u8) Allocator.Error![]u8 {
    var cleaned: std.ArrayList(u8) = .empty;
    defer cleaned.deinit(allocator);
    for (display_name) |character| {
        const is_forbidden = character < 0x20 or std.mem.indexOfScalar(u8, "<>:\"/\\|?*", character) != null;
        try cleaned.append(allocator, if (is_forbidden) ' ' else character);
    }
    var name: []const u8 = std.mem.trim(u8, cleaned.items, " ");
    name = std.mem.trimStart(u8, name, "_-. ");
    name = std.mem.trimEnd(u8, name, ". ");
    if (name.len == 0) return allocator.dupe(u8, mod_id);
    for ([_][]const u8{ "GogglesOfTruth_", "OoTR_Remake_", deployed_folder_prefix }) |taken_prefix| {
        if (std.ascii.startsWithIgnoreCase(name, taken_prefix)) return std.fmt.allocPrint(allocator, "Mod {s}", .{name});
    }
    return allocator.dupe(u8, name);
}

/// The first folder of a deployment record's path ("Fierce Deity" for "Fierce Deity/romfs/Model/x.zs"), or null for a
/// seed overlay or a code mod's file (those aren't in the mods folder's own folders).
fn deployedTopFolderOf(path_in_record: []const u8) ?[]const u8 {
    if (isSeedOverlayPath(path_in_record) or std.mem.startsWith(u8, path_in_record, manifest.port_file_prefix)) return null;
    return path_in_record[0 .. std.mem.indexOfScalar(u8, path_in_record, '/') orelse return null];
}

/// After stale files were removed: each folder in `folder_names` (of the mods folder) the deploy record had files in,
/// when nothing but empty folders (and Longshot's mod.json) is left inside.
fn removeEmptyDeployedFolders(fs: Fs, arena: Allocator, mods_folder: []const u8, folder_names: []const []const u8) Allocator.Error!void {
    if (mods_folder.len == 0) return;
    for (folder_names) |name| {
        const folder = try fsmod.join(arena, &.{ mods_folder, name });
        // the manifests a Longshot Nightly profile needs (`writeLongshotModManifests`) don't keep an emptied folder:
        // Longshot would load an empty mod
        const has_manifest = for (longshot.mod_manifest_files) |manifest_name| {
            if (fs.isFile(try fsmod.join(arena, &.{ folder, manifest_name }))) break true;
        } else false;
        if (has_manifest and try holdsNoFileBut(fs, arena, folder, &longshot.mod_manifest_files)) {
            fs.deleteTree(folder) catch {};
            continue;
        }
        _ = try removeIfEmpty(fs, arena, folder);
    }
}

/// True when the only files anywhere inside `folder` are its own `kept_names` (empty folders don't count).
fn holdsNoFileBut(fs: Fs, arena: Allocator, folder: []const u8, kept_names: []const []const u8) Allocator.Error!bool {
    const names = fs.listDir(arena, folder) catch return false;
    for (names) |name| {
        const child = try fsmod.join(arena, &.{ folder, name });
        if (fs.isDir(child)) {
            var files: std.ArrayList([]const u8) = .empty;
            try collectFilesBelow(fs, arena, child, "", &files);
            if (files.items.len > 0) return false;
        } else {
            const is_kept = for (kept_names) |kept_name| {
                if (std.mem.eql(u8, name, kept_name)) break true;
            } else false;
            if (!is_kept) return false;
        }
    }
    return true;
}

/// A Longshot Nightly profile only loads a mod folder that has a manifest (newer Nightly builds call a bare romfs
/// folder "an emulator's layout" and ask for `Longshot.exe mod import` first). When `mods_folder` is such a profile's,
/// every folder the deploy wrote mods into (`deployed_folders`: ModManager.deployedFolderNames) gets the mod.toml and
/// mod.json Longshot's own import writes (longshot.zig), unless it has them. Returns how many were written. Call it after
/// `deployMergedModAssets`. Seeds get theirs from the generator.
pub fn writeLongshotModManifests(allocator: Allocator, env: *const Env, mods_folder: []const u8, deployed_folders: []const []const u8) !usize {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const nightly_profile = modsfolders.longshotNightlyProfileOf(arena, env, mods_folder) orelse return 0;
    var written_count: usize = 0;
    for (deployed_folders) |folder_name| {
        const mod_name = folder_name;
        const folder = try fsmod.join(arena, &.{ mods_folder, folder_name });
        if (!env.fs.isDir(folder)) continue;
        const has_every_manifest = for (longshot.mod_manifest_files) |manifest_name| {
            if (!env.fs.exists(try fsmod.join(arena, &.{ folder, manifest_name }))) break false;
        } else true;
        if (has_every_manifest) continue;
        try longshot.writeModManifestIfMissing(arena, env, folder, mod_name);
        // first time Longshot sees it: switched on in the profile (a mod it hasn't seen starts off). Later deploys
        // leave the switch to the player.
        _ = try longshot.switchModOnInProfile(arena, env, nightly_profile, folder_name, try longshot.modIdOf(arena, mod_name));
        written_count += 1;
    }
    return written_count;
}

/// Deletes `folder` when nothing but empty folders is inside it; true when it was deleted.
fn removeIfEmpty(fs: Fs, arena: Allocator, folder: []const u8) Allocator.Error!bool {
    if (!fs.isDir(folder)) return false;
    const names = fs.listDir(arena, folder) catch return false;
    var all_removed = true;
    for (names) |name| {
        const child = try fsmod.join(arena, &.{ folder, name });
        if (!try removeIfEmpty(fs, arena, child)) all_removed = false;
    }
    if (!all_removed) return false;
    fs.deleteTree(folder) catch return false;
    return true;
}

/// A mod's id from its name and its archive's digest: "linkle-conversion-1a2b3c4d" (lower-case letters, digits and
/// "-", at most 40 characters of the name).
pub fn modIdFor(allocator: Allocator, display_name: []const u8, archive_digest: [32]u8) Allocator.Error!String {
    var id = String.init(allocator);
    errdefer id.deinit();
    var last_was_dash = true;
    for (display_name) |character| {
        if (id.length() >= 40) break;
        if (std.ascii.isAlphanumeric(character)) {
            try id.appendChar(std.ascii.toLower(character));
            last_was_dash = false;
        } else if (!last_was_dash) {
            try id.appendChar('-');
            last_was_dash = true;
        }
    }
    if (id.length() == 0) try id.append("mod");
    if (!last_was_dash) try id.appendChar('-');
    const digest_hex = hash.hexLower(archive_digest);
    try id.append(digest_hex[0..8]);
    return id;
}

/// The check before a seed is made, for code that keeps no ModManager (the generator, the command-line tool): reads
/// the records under `<app_dir>/mods` (no game needed: the cached diffs are used) and gives a short text naming the
/// unresolved conflicts, or null when there are none. Allocated with `allocator`.
pub fn describeUnresolvedConflicts(allocator: Allocator, fs: Fs, app_dir: []const u8) Allocator.Error!?[]u8 {
    var manager = try ModManager.load(allocator, fs, app_dir);
    defer manager.deinit();
    const validation = try manager.validateActiveModConflicts(allocator);
    defer allocator.free(validation.unresolved_conflicts);
    if (validation.isClear()) return null;
    var text = try String.fmt(allocator, "{d} file conflicts between the mods switched on in the Mod Manager aren't resolved yet:", .{validation.unresolved_conflicts.len});
    defer text.deinit();
    for (validation.unresolved_conflicts[0..@min(validation.unresolved_conflicts.len, 5)]) |conflict| {
        const first_name = manager.findMod(conflict.first_mod_id).?.shownName(); // proven: ids come from the list
        const second_name = manager.findMod(conflict.second_mod_id).?.shownName();
        try text.appendFmt("\n  {s}: {s} and {s}", .{ conflict.relative_path, first_name, second_name });
    }
    if (validation.unresolved_conflicts.len > 5) try text.appendFmt("\n  and {d} more", .{validation.unresolved_conflicts.len - 5});
    try text.append("\nChoose which mod wins for each on the Mod Manager tab, or switch one of them off, then make the seed again.");
    return try text.toOwnedSlice();
}

// ------------------------------------------------------------------------------------------------------- tests

const testing = std.testing;

/// Puts a mod straight into the storage, as an install would leave it (no archive, no game): every file a new asset.
fn installTestMod(manager: *ModManager, mod_id: []const u8, priority: u32, files: []const [2][]const u8) !void {
    const gpa = manager.gpa;
    var mod = try ModManifest.init(gpa, mod_id, mod_id);
    errdefer mod.deinit(gpa);
    for (files) |file| {
        const path = try manager.modFilePath(mod_id, file[0]);
        defer gpa.free(path);
        try manager.fs.makePath(fsmod.dirname(path));
        try manager.fs.writeAll(path, file[1]);
        try mod.diffs.append(gpa, .{ .relative_path = try String.from(gpa, file[0]), .content_digest = hash.blake3(file[1]), .kind = .new_asset, .mutated_ranges = .empty, .is_evaluated = true });
    }
    mod.state = .enabled;
    mod.priority = priority;
    try manager.saveModManifest(&mod);
    try manager.mods.append(gpa, mod);
    try manager.system.mod_states.append(gpa, .{ .mod_id = try String.from(gpa, mod_id), .enabled = true, .priority = priority });
    manager.sortByPriority();
    try manager.refreshModStates();
}

test "uninstall cleanup: backups, diffs and deployed files go, the player's own mods stay" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const root = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    const app_dir = try fsmod.join(a, &.{ root, "app" });
    const mods_folder = try fsmod.join(a, &.{ root, "game_mods" });
    // the player's own mod and a randomizer seed: never touched
    const own_mod_file = try fsmod.join(a, &.{ mods_folder, "MyOwnMod", "romfs", "Model", "Tree.bfres.zs" });
    try fs.makePath(fsmod.dirname(own_mod_file));
    try fs.writeAll(own_mod_file, "mine");

    var manager = try ModManager.load(gpa, fs, app_dir);
    defer manager.deinit();
    try installTestMod(&manager, "textures-11111111", 2, &.{.{ "Model/Sky.bfres.zs", "sky" }});
    try installTestMod(&manager, "voices-22222222", 1, &.{.{ "Sound/Link.bwav", "voice" }});
    try manager.diff_index.store("textures-11111111", "Model/Sky.bfres.zs", .{ .mod_file_digest = hash.blake3("sky"), .vanilla_key = diff_index_mod.no_vanilla_file, .kind = .new_asset, .ranges = &.{} });

    var progress = Progress.silent();
    const first = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expectEqual(@as(usize, 2), first.files_copied);
    const deployed_sky = try fsmod.join(a, &.{ mods_folder, "textures-11111111", "romfs", "Model", "Sky.bfres.zs" });
    try testing.expect(fs.isFile(deployed_sky));
    // a second deploy keeps what is there
    const second = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expectEqual(@as(usize, 2), second.files_unchanged);

    try manager.uninstallMod("textures-11111111");
    _ = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ mods_folder, "textures-11111111" })));
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ app_dir, "mods", "backups", "textures-11111111" })));
    try testing.expect(manager.diff_index.lookupAnyVanilla("textures-11111111", "Model/Sky.bfres.zs", hash.blake3("sky")) == null);
    try testing.expect(fs.isFile(try fsmod.join(a, &.{ mods_folder, "voices-22222222", "romfs", "Sound", "Link.bwav" })));
    try testing.expect(fs.isFile(own_mod_file));

    // switched off: its deployed files leave the mods folder, its backup stays
    try manager.setModEnabled("voices-22222222", false);
    const third = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expectEqual(@as(usize, 1), third.files_removed);
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ mods_folder, "voices-22222222" })));
    try testing.expect(fs.exists(try fsmod.join(a, &.{ app_dir, "mods", "backups", "voices-22222222" })));

    // the records read back the same
    var reloaded = try ModManager.load(gpa, fs, app_dir);
    defer reloaded.deinit();
    try testing.expectEqual(@as(usize, 1), reloaded.mods.items.len);
    try testing.expectEqual(manifest.ModState.disabled, reloaded.mods.items[0].state);
}

test "two mods adding the same file conflict until the player chooses, and the check before a seed says so" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const root = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    const app_dir = try fsmod.join(a, &.{ root, "app" });
    const mods_folder = try fsmod.join(a, &.{ root, "game_mods" });

    var manager = try ModManager.load(gpa, fs, app_dir);
    defer manager.deinit();
    try installTestMod(&manager, "red-tunic-11111111", 2, &.{.{ "Model/Tunic.txt", "red" }});
    try installTestMod(&manager, "blue-tunic-22222222", 1, &.{.{ "Model/Tunic.txt", "blue" }});
    try testing.expectEqual(manifest.ModState.has_unresolved_conflict, manager.mods.items[0].state);
    try manager.save();

    const described = (try describeUnresolvedConflicts(gpa, fs, app_dir)).?;
    defer gpa.free(described);
    try testing.expect(std.mem.indexOf(u8, described, "Model/Tunic.txt") != null);
    var progress = Progress.silent();
    try testing.expectError(error.UnresolvedModConflicts, manager.deployMergedModAssets(mods_folder, .{}, null, &progress));

    try manager.resolveConflict("Model/Tunic.txt", "blue-tunic-22222222", "red-tunic-11111111");
    try testing.expect((try describeUnresolvedConflicts(gpa, fs, app_dir)) == null);
    try testing.expectEqual(manifest.ModState.enabled, manager.mods.items[0].state);
}

test "a conflict is described down to the bytes each mod writes" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const app_dir = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path, "app" }));

    var manager = try ModManager.load(gpa, fs, app_dir);
    defer manager.deinit();
    try installTestMod(&manager, "red-11111111", 2, &.{.{ "UI/Colors.bin", "....RRRR...." }});
    try installTestMod(&manager, "blue-22222222", 1, &.{.{ "UI/Colors.bin", "......BBBB.." }});
    // as if diffed against a game file of dots: each mod's ranges
    for ([_][]const u8{ "red-11111111", "blue-22222222" }, [_]diff_engine.OffsetRange{ .{ .start = 4, .length = 4 }, .{ .start = 6, .length = 4 } }) |mod_id, range| {
        const diff = manager.findMod(mod_id).?.findDiff("UI/Colors.bin").?;
        diff.kind = .byte_ranges;
        try diff.mutated_ranges.append(gpa, range);
    }
    const conflicts = try manager.evaluateFileMutationConflicts(gpa);
    defer gpa.free(conflicts);
    try testing.expectEqual(@as(usize, 1), conflicts.len);
    var described = try manager.describeConflictBytes(gpa, null, conflicts[0]);
    defer described.deinit();
    // the shared bytes 0x6-0x7, with what each mod writes there ("RR" and "BB")
    try testing.expect(std.mem.indexOf(u8, described.slice(), "0x00000006 to 0x00000007") != null);
    try testing.expect(std.mem.indexOf(u8, described.slice(), "52 52") != null);
    try testing.expect(std.mem.indexOf(u8, described.slice(), "42 42") != null);
}

/// A tiny extracted romfs for tests: an empty dictionary pack (a SARC with no files, zstd-compressed), the Banc folder
/// the game check looks for, and the plain files given.
fn makeTestGame(fs: Fs, arena: Allocator, romfs: []const u8, files: []const [2][]const u8) !void {
    var empty_sarc: [0x28]u8 = @splat(0);
    @memcpy(empty_sarc[0..4], "SARC");
    std.mem.writeInt(u16, empty_sarc[4..6], 0x14, .little);
    empty_sarc[6] = 0xFF;
    empty_sarc[7] = 0xFE;
    std.mem.writeInt(u32, empty_sarc[8..12], empty_sarc.len, .little);
    std.mem.writeInt(u32, empty_sarc[12..16], empty_sarc.len, .little);
    std.mem.writeInt(u16, empty_sarc[16..18], 0x100, .little);
    @memcpy(empty_sarc[0x14..0x18], "SFAT");
    std.mem.writeInt(u16, empty_sarc[0x18..0x1A], 0xC, .little);
    std.mem.writeInt(u32, empty_sarc[0x1C..0x20], 0x65, .little);
    @memcpy(empty_sarc[0x20..0x24], "SFNT");
    std.mem.writeInt(u16, empty_sarc[0x24..0x26], 8, .little);
    const pack = try zstd.compressPlain(arena, &empty_sarc);
    try fs.makePath(try fsmod.join(arena, &.{ romfs, "Pack" }));
    try fs.makePath(try fsmod.join(arena, &.{ romfs, "Banc" }));
    try fs.writeAll(try fsmod.join(arena, &.{ romfs, "Pack", "ZsDic.pack.zs" }), pack);
    for (files) |file| {
        const path = try fsmod.join(arena, &.{ romfs, file[0] });
        try fs.makePath(fsmod.dirname(path));
        try fs.writeAll(path, file[1]);
    }
}

test "a seed is merged with a mod in its own folder, and gets its own file back" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const root = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    const game_romfs = try fsmod.join(a, &.{ root, "game", "romfs" });
    const vanilla_table = "................................";
    try makeTestGame(fs, a, game_romfs, &.{.{ "Data/Table.bin", vanilla_table }});
    const mods_folder = try fsmod.join(a, &.{ root, "game_mods" });
    const seed_folder = try fsmod.join(a, &.{ mods_folder, "GogglesOfTruth_TEST" });
    const seed_file = try fsmod.join(a, &.{ seed_folder, "romfs", "Data", "Table.bin" });
    const seed_table = "SSSS............................";
    try fs.makePath(fsmod.dirname(seed_file));
    try fs.writeAll(seed_file, seed_table);

    var progress = Progress.silent();
    const base = try VanillaBase.open(gpa, fs, game_romfs, &progress);
    defer base.deinit();
    var manager = try ModManager.load(gpa, fs, try fsmod.join(a, &.{ root, "app" }));
    defer manager.deinit();
    const seed_id = try manager.registerSeed("GogglesOfTruth_TEST", seed_folder, base, &progress);
    try testing.expectEqualStrings("seed-test", seed_id);
    try installTestMod(&manager, "tweak-11111111", 1, &.{.{ "Data/Table.bin", "..........MMMM.................." }});
    try manager.evaluateAllModDiffs(base, &progress);

    const merged = try manager.deployMergedModAssets(mods_folder, .{}, base, &progress);
    try testing.expectEqual(@as(usize, 1), merged.files_merged);
    try testing.expectEqualStrings("SSSS......MMMM..................", try fs.readAll(a, seed_file));
    // the mod's own copy isn't deployed beside the seed
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ mods_folder, "tweak-11111111" })));

    // the mod switched off: the seed's own file comes back
    try manager.setModEnabled("tweak-11111111", false);
    _ = try manager.deployMergedModAssets(mods_folder, .{}, base, &progress);
    try testing.expectEqualStrings(seed_table, try fs.readAll(a, seed_file));

    // renamed in the window only: the id and folders stay
    try manager.renameMod(seed_id, "My race seed");
    try testing.expectEqualStrings("My race seed", manager.findMod("seed-test").?.shownName());
    try testing.expectEqualStrings("GogglesOfTruth_TEST", manager.findMod("seed-test").?.display_name.slice());
}

test "deployed mods get the manifests a Longshot Nightly profile needs, and an emptied folder still goes" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const root = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    // <data>/profiles/p-12345678/{profile.json, mods}: a Nightly profile's mods folder
    const profile = try fsmod.join(a, &.{ root, "data", "profiles", "p-12345678" });
    const mods_folder = try fsmod.join(a, &.{ profile, "mods" });
    try fs.makePath(mods_folder);
    try fs.writeAll(try fsmod.join(a, &.{ profile, "profile.json" }), "{\"name\":\"Default\"}");
    var environ = std.process.Environ.Map.init(a);
    const env = Env{ .environ = &environ, .fs = fs, .app_dir = try fsmod.join(a, &.{ root, "app" }) };

    var manager = try ModManager.load(gpa, fs, env.app_dir);
    defer manager.deinit();
    try installTestMod(&manager, "voices-22222222", 1, &.{.{ "Sound/Link.bwav", "voice" }});
    var progress = Progress.silent();
    _ = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expectEqual(@as(usize, 1), try writeLongshotModManifests(gpa, &env, mods_folder, try manager.deployedFolderNames(a)));
    const mod_json = try fs.readAll(a, try fsmod.join(a, &.{ mods_folder, "voices-22222222", "mod.json" }));
    try testing.expect(std.mem.indexOf(u8, mod_json, "\"id\": \"local/voices-22222222\"") != null);
    const mod_toml = try fs.readAll(a, try fsmod.join(a, &.{ mods_folder, "voices-22222222", "mod.toml" }));
    try testing.expect(std.mem.indexOf(u8, mod_toml, "id = \"local/voices-22222222\"") != null);
    // switched on in the profile's list, as Longshot.exe mod enable does
    const profile_json = try fs.readAll(a, try fsmod.join(a, &.{ profile, "profile.json" }));
    try testing.expect(std.mem.indexOf(u8, profile_json, "\"path\": \"mods/voices-22222222\"") != null);
    try testing.expect(std.mem.indexOf(u8, profile_json, "\"name\": \"Default\"") != null);
    // one is there already: left as it is
    try testing.expectEqual(@as(usize, 0), try writeLongshotModManifests(gpa, &env, mods_folder, try manager.deployedFolderNames(a)));

    // switched off: the folder goes, manifests and all
    try manager.setModEnabled("voices-22222222", false);
    _ = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ mods_folder, "voices-22222222" })));

    // not a Nightly profile's mods folder: nothing is written
    const other_folder = try fsmod.join(a, &.{ root, "other_mods" });
    try fs.makePath(try fsmod.join(a, &.{ other_folder, "x" }));
    try testing.expectEqual(@as(usize, 0), try writeLongshotModManifests(gpa, &env, other_folder, &.{"x"}));
}

test "mod ids are readable and tell archives apart" {
    var id = try modIdFor(testing.allocator, "Linkle Conversion (v2)!", @splat(0xAB));
    defer id.deinit();
    try testing.expectEqualStrings("linkle-conversion-v2-abababab", id.slice());
}

/// Puts an HSML code mod straight into the storage, as an install would leave it: `files` are paths in the port.
fn installTestCodeMod(manager: *ModManager, mod_id: []const u8, priority: u32, files: []const [2][]const u8) !void {
    const gpa = manager.gpa;
    var mod = try ModManifest.init(gpa, mod_id, mod_id);
    errdefer mod.deinit(gpa);
    mod.kind = .code;
    for (files) |file| {
        const path = try manager.modFilePathIn(gpa, &mod, file[0]);
        defer gpa.free(path);
        try manager.fs.makePath(fsmod.dirname(path));
        try manager.fs.writeAll(path, file[1]);
        try mod.diffs.append(gpa, .{ .relative_path = try String.from(gpa, file[0]), .content_digest = hash.blake3(file[1]), .kind = .new_asset, .mutated_ranges = .empty, .is_evaluated = true });
    }
    mod.state = .enabled;
    mod.priority = priority;
    try manager.saveModManifest(&mod);
    try manager.mods.append(gpa, mod);
    try manager.system.mod_states.append(gpa, .{ .mod_id = try String.from(gpa, mod_id), .enabled = true, .priority = priority });
    manager.sortByPriority();
    try manager.refreshModStates();
}

test "HSML code mods go into the port's folder, and only what the manager put there is removed" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const root = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    const app_dir = try fsmod.join(a, &.{ root, "app" });
    const port_folder = try fsmod.join(a, &.{ root, "Longshot" });
    const mods_folder = try fsmod.join(a, &.{ port_folder, "mods" });
    // the player's own HSML log folder file and a romfs mod in the same mods folder: never touched
    const own_file = try fsmod.join(a, &.{ port_folder, "hsml", "hsml.txt" });
    try fs.makePath(fsmod.dirname(own_file));
    try fs.writeAll(own_file, "menu settings");

    var manager = try ModManager.load(gpa, fs, app_dir);
    defer manager.deinit();
    try installTestCodeMod(&manager, "hsml-windows-11111111", 1, &.{ .{ "mfplat.dll", "proxy" }, .{ "bin/mfplat.dll", "proxy" }, .{ "hsml/hsml.dll", "core" } });
    try installTestCodeMod(&manager, "camera-22222222", 2, &.{ .{ "mods/Immersive Camera/hsml/camera.dll", "camera" }, .{ "mods/Immersive Camera/mod.txt", "name = Immersive Camera" } });
    try installTestMod(&manager, "voices-33333333", 3, &.{.{ "Sound/Link.bwav", "voice" }});
    // code mods are never game-file conflicts
    try testing.expectEqual(@as(usize, 0), (try manager.evaluateFileMutationConflicts(a)).len);

    var progress = Progress.silent();
    const first = try manager.deployMergedModAssets(mods_folder, .{ .port_folders = &.{port_folder} }, null, &progress);
    try testing.expectEqual(@as(usize, 5), first.code_files_copied);
    try testing.expectEqual(@as(usize, 1), first.files_copied);
    try testing.expect(!first.hsml_missing);
    const camera_dll = try fsmod.join(a, &.{ port_folder, "mods", "Immersive Camera", "hsml", "camera.dll" });
    try testing.expectEqualStrings("camera", try fs.readAll(a, camera_dll));
    try testing.expectEqualStrings("proxy", try fs.readAll(a, try fsmod.join(a, &.{ port_folder, "bin", "mfplat.dll" })));
    try testing.expect(fs.isFile(try fsmod.join(a, &.{ mods_folder, "voices-33333333", "romfs", "Sound", "Link.bwav" })));

    // nothing changed: nothing is written again
    const second = try manager.deployMergedModAssets(mods_folder, .{ .port_folders = &.{port_folder} }, null, &progress);
    try testing.expectEqual(@as(usize, 0), second.code_files_copied);
    try testing.expectEqual(@as(usize, 6), second.files_unchanged);

    // the mod switched off: its files and emptied folders go, the mods folder stays
    try manager.setModEnabled("camera-22222222", false);
    const third = try manager.deployMergedModAssets(mods_folder, .{ .port_folders = &.{port_folder} }, null, &progress);
    try testing.expectEqual(@as(usize, 2), third.files_removed);
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ port_folder, "mods", "Immersive Camera" })));
    try testing.expect(fs.isDir(mods_folder));

    // HSML switched off while the mod is on: HSML's files go, the player's own file in hsml/ keeps that folder
    try manager.setModEnabled("camera-22222222", true);
    try manager.setModEnabled("hsml-windows-11111111", false);
    const fourth = try manager.deployMergedModAssets(mods_folder, .{ .port_folders = &.{port_folder} }, null, &progress);
    try testing.expect(fourth.hsml_missing);
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ port_folder, "mfplat.dll" })));
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ port_folder, "hsml", "hsml.dll" })));
    try testing.expectEqualStrings("menu settings", try fs.readAll(a, own_file));

    // a different mfplat.dll the manager didn't put there (another tool's) is left alone, and stays when HSML goes
    try fs.writeAll(try fsmod.join(a, &.{ port_folder, "mfplat.dll" }), "another tool");
    try manager.setModEnabled("hsml-windows-11111111", true);
    const fifth = try manager.deployMergedModAssets(mods_folder, .{ .port_folders = &.{port_folder} }, null, &progress);
    try testing.expectEqual(@as(usize, 1), fifth.code_files_left_alone);
    try manager.uninstallMod("hsml-windows-11111111");
    _ = try manager.deployMergedModAssets(mods_folder, .{ .port_folders = &.{port_folder} }, null, &progress);
    try testing.expectEqualStrings("another tool", try fs.readAll(a, try fsmod.join(a, &.{ port_folder, "mfplat.dll" })));
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ port_folder, "bin", "mfplat.dll" })));

    // no PC port for the output folder (an emulator's): code mods are skipped and said so; the old ones are removed
    const no_port = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expect(no_port.code_mods_without_port);
    try testing.expect(!fs.exists(camera_dll));

    // the records read back: the code mod stays a code mod with its files known
    var reloaded = try ModManager.load(gpa, fs, app_dir);
    defer reloaded.deinit();
    const camera = reloaded.findMod("camera-22222222").?;
    try testing.expect(camera.isCodeMod());
    try testing.expect(camera.diffs.items[0].is_evaluated);
    try testing.expectEqual(@as(usize, 0), (try reloaded.evaluateFileMutationConflicts(a)).len);
}

test "mod.txt values are read" {
    const text = "# My mod\nname = Immersive Camera\r\nversion=0.11.0\nrequires = hsml 2.1\n";
    try testing.expectEqualStrings("Immersive Camera", modTxtValue(text, "name"));
    try testing.expectEqualStrings("0.11.0", modTxtValue(text, "version"));
    try testing.expectEqualStrings("", modTxtValue(text, "author"));
}

/// Writes a .zip of stored (uncompressed) entries for tests: `entries` are {name, content}.
fn writeTestZip(fs: Fs, arena: Allocator, path: []const u8, entries: []const [2][]const u8) !void {
    var bytes: std.ArrayList(u8) = .empty;
    var central: std.ArrayList(u8) = .empty;
    for (entries) |entry| {
        const name = entry[0];
        const content = entry[1];
        const crc = std.hash.Crc32.hash(content);
        const local_offset: u32 = @intCast(bytes.items.len);
        var local: [30]u8 = @splat(0);
        std.mem.writeInt(u32, local[0..4], 0x04034b50, .little);
        std.mem.writeInt(u16, local[4..6], 20, .little);
        std.mem.writeInt(u32, local[14..18], crc, .little);
        std.mem.writeInt(u32, local[18..22], @intCast(content.len), .little);
        std.mem.writeInt(u32, local[22..26], @intCast(content.len), .little);
        std.mem.writeInt(u16, local[26..28], @intCast(name.len), .little);
        try bytes.appendSlice(arena, &local);
        try bytes.appendSlice(arena, name);
        try bytes.appendSlice(arena, content);
        var header: [46]u8 = @splat(0);
        std.mem.writeInt(u32, header[0..4], 0x02014b50, .little);
        std.mem.writeInt(u16, header[4..6], 20, .little);
        std.mem.writeInt(u16, header[6..8], 20, .little);
        std.mem.writeInt(u32, header[16..20], crc, .little);
        std.mem.writeInt(u32, header[20..24], @intCast(content.len), .little);
        std.mem.writeInt(u32, header[24..28], @intCast(content.len), .little);
        std.mem.writeInt(u16, header[28..30], @intCast(name.len), .little);
        std.mem.writeInt(u32, header[42..46], local_offset, .little);
        try central.appendSlice(arena, &header);
        try central.appendSlice(arena, name);
    }
    const central_offset: u32 = @intCast(bytes.items.len);
    try bytes.appendSlice(arena, central.items);
    var end: [22]u8 = @splat(0);
    std.mem.writeInt(u32, end[0..4], 0x06054b50, .little);
    std.mem.writeInt(u16, end[8..10], @intCast(entries.len), .little);
    std.mem.writeInt(u16, end[10..12], @intCast(entries.len), .little);
    std.mem.writeInt(u32, end[12..16], @intCast(central.items.len), .little);
    std.mem.writeInt(u32, end[16..20], central_offset, .little);
    try bytes.appendSlice(arena, &end);
    try fs.makePath(fsmod.dirname(path));
    try fs.writeAll(path, bytes.items);
}

test "an all-in-one archive installs the files the player chose, each by its own romfs folder" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const root = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    const game_romfs = try fsmod.join(a, &.{ root, "game", "romfs" });
    try makeTestGame(fs, a, game_romfs, &.{.{ "Model/Sword.bin", "vanilla" }});
    var progress = Progress.silent();
    const base = try VanillaBase.open(gpa, fs, game_romfs, &progress);
    defer base.deinit();

    // like the Fierce Deity all-in-one: two romfs folders, a readme, and a variant without a romfs folder
    const archive_path = try fsmod.join(a, &.{ root, "Fierce Deity All In One.zip" });
    try writeTestZip(fs, a, archive_path, &.{
        .{ "Emulator/romfs/System/Size.bin", "emulator table" },
        .{ "Fierce Deity/romfs/Model/Armor.bin", "armor" },
        .{ "Fierce Deity/romfs/Model/Sword.bin", "sword" },
        .{ "Fierce Deity/readme.txt", "read me" },
        .{ "Reskin B/Model/Sword.bin", "sword b" },
    });
    var manager = try ModManager.load(gpa, fs, try fsmod.join(a, &.{ root, "app" }));
    defer manager.deinit();

    // as it is packed, it isn't recognised: the window asks the player to choose
    try testing.expectError(error.SeveralModVariants, manager.installModArchive(archive_path, base, &progress));

    // two files that would both become Model/Sword.bin: refused
    try testing.expectError(error.DuplicateChosenFile, manager.installChosenArchiveFiles(archive_path, .{
        .display_name = "Fierce Deity",
        .chosen_names = &.{ "Fierce Deity/romfs/Model/Sword.bin", "Reskin B/Model/Sword.bin" },
    }, base, &progress));

    // the chosen files, by their own romfs folders; the readme isn't a game file and is left out
    const mod_id = try manager.installChosenArchiveFiles(archive_path, .{
        .display_name = "  Fierce Deity  ",
        .chosen_names = &.{ "Emulator/romfs/System/Size.bin", "Fierce Deity/romfs/Model/Armor.bin", "Reskin B/Model/Sword.bin", "Fierce Deity/readme.txt" },
    }, base, &progress);
    const mod = manager.findMod(mod_id).?;
    try testing.expectEqualStrings("Fierce Deity", mod.display_name.slice());
    try testing.expectEqual(@as(usize, 3), mod.diffs.items.len);
    try testing.expectEqualStrings("sword b", try fs.readAll(a, try manager.modFilePathIn(a, mod, "Model/Sword.bin")));
    try testing.expectEqualStrings("emulator table", try fs.readAll(a, try manager.modFilePathIn(a, mod, "System/Size.bin")));
    // compared with the game's own Model/Sword.bin; Armor.bin is new to the game
    try testing.expect(mod.findDiff("Model/Sword.bin").?.kind != .new_asset);
    try testing.expectEqual(diff_engine.MutationKind.new_asset, mod.findDiff("Model/Armor.bin").?.kind);

    // the same archive again under another name is another mod
    _ = try manager.installChosenArchiveFiles(archive_path, .{ .display_name = "Fierce Deity (emulator)", .chosen_names = &.{"Emulator/romfs/System/Size.bin"} }, base, &progress);
    try testing.expectEqual(@as(usize, 2), manager.mods.items.len);
}

test "HSML's Switch build goes into the emulator's mods folder, and a slot two modules use is named" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const root = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    const load_folder = try fsmod.join(a, &.{ root, "fritchii", "load", "0400486024DEC000" });
    try fs.makePath(load_folder);

    var manager = try ModManager.load(gpa, fs, try fsmod.join(a, &.{ root, "app" }));
    defer manager.deinit();
    try installTestCodeMod(&manager, "camera-switch-11111111", 2, &.{ .{ "immersive-camera/exefs/subsdk6", "camera module" }, .{ "immersive-camera/head-patch/hide_head.py", "tool" } });
    try installTestCodeMod(&manager, "hsml-switch-22222222", 1, &.{.{ "HSML/exefs/subsdk3", "hsml module" }});
    try testing.expectEqual(archive.CodeModTarget.switch_emulator, codeTargetOf(manager.findMod("camera-switch-11111111").?));

    var progress = Progress.silent();
    const targets = CodeTargets{ .emulator_mods_folder = load_folder };
    const first = try manager.deployMergedModAssets(load_folder, targets, null, &progress);
    try testing.expectEqual(@as(usize, 3), first.code_files_copied);
    try testing.expect(!first.hsml_missing and !first.module_slot_clash);
    try testing.expectEqualStrings("hsml module", try fs.readAll(a, try fsmod.join(a, &.{ load_folder, "HSML", "exefs", "subsdk3" })));
    try testing.expectEqualStrings("camera module", try fs.readAll(a, try fsmod.join(a, &.{ load_folder, "immersive-camera", "exefs", "subsdk6" })));

    // a second mod on the same slot: said so
    try installTestCodeMod(&manager, "ragdoll-switch-33333333", 3, &.{.{ "ragdoll-button/exefs/subsdk6", "ragdoll module" }});
    const clash = try manager.deployMergedModAssets(load_folder, targets, null, &progress);
    try testing.expect(clash.module_slot_clash);

    // HSML off: the mods are still put in, and its absence is said; its emptied folder goes
    try manager.setModEnabled("hsml-switch-22222222", false);
    const without_hsml = try manager.deployMergedModAssets(load_folder, targets, null, &progress);
    try testing.expect(without_hsml.hsml_missing);
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ load_folder, "HSML" })));

    // a PC port as the output folder: the Switch build isn't put there, and leaves the emulator's folder
    const port_targets = CodeTargets{ .port_folders = &.{try fsmod.join(a, &.{ root, "Longshot" })} };
    const on_pc = try manager.deployMergedModAssets(try fsmod.join(a, &.{ root, "Longshot", "mods" }), port_targets, null, &progress);
    try testing.expect(on_pc.switch_mods_without_emulator);
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ load_folder, "immersive-camera" })));
}

test "a mod's folder is named after it, safely, and never written over the player's own folder" {
    const gpa = testing.allocator;
    const named = try deployFolderNameFor(gpa, "  _Fierce Deity: All*In?One.  ", "fierce-1");
    defer gpa.free(named);
    try testing.expectEqualStrings("Fierce Deity  All In One", named);
    const seed_like = try deployFolderNameFor(gpa, "GogglesOfTruth_ABC", "x-1");
    defer gpa.free(seed_like);
    try testing.expectEqualStrings("Mod GogglesOfTruth_ABC", seed_like);
    const empty = try deployFolderNameFor(gpa, "___", "empty-1");
    defer gpa.free(empty);
    try testing.expectEqualStrings("empty-1", empty);

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_arena = std.heap.ArenaAllocator.init(gpa);
    defer path_arena.deinit();
    const a = path_arena.allocator();
    const fs = Fs.init(testing.io);
    const root = try fs.absolute(a, try fsmod.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    const mods_folder = try fsmod.join(a, &.{ root, "game_mods" });
    // the player's own folder of the same name
    const own_file = try fsmod.join(a, &.{ mods_folder, "Fierce Deity", "romfs", "Model", "Mine.zs" });
    try fs.makePath(fsmod.dirname(own_file));
    try fs.writeAll(own_file, "mine");

    var manager = try ModManager.load(gpa, fs, try fsmod.join(a, &.{ root, "app" }));
    defer manager.deinit();
    try installTestMod(&manager, "fierce-11111111", 2, &.{.{ "Model/Armor.zs", "armor" }});
    try installTestMod(&manager, "fierce-22222222", 1, &.{.{ "Model/Sword.zs", "sword" }});
    for (manager.mods.items) |*mod| {
        mod.display_name.clear();
        try mod.display_name.append("Fierce Deity");
        try manager.assignDeployFolder(mod);
    }
    try testing.expectEqualStrings("Fierce Deity", manager.findMod("fierce-11111111").?.deploy_folder.slice());
    try testing.expectEqualStrings("Fierce Deity (2)", manager.findMod("fierce-22222222").?.deploy_folder.slice());

    var progress = Progress.silent();
    _ = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expectEqualStrings("armor", try fs.readAll(a, try fsmod.join(a, &.{ mods_folder, "Fierce Deity (Mod Manager)", "romfs", "Model", "Armor.zs" })));
    try testing.expectEqualStrings("sword", try fs.readAll(a, try fsmod.join(a, &.{ mods_folder, "Fierce Deity (2)", "romfs", "Model", "Sword.zs" })));
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ mods_folder, "Fierce Deity", "romfs", "Model", "Armor.zs" })));

    // switched off: its folder goes, the player's stays
    try manager.setModEnabled("fierce-11111111", false);
    try manager.setModEnabled("fierce-22222222", false);
    _ = try manager.deployMergedModAssets(mods_folder, .{}, null, &progress);
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ mods_folder, "Fierce Deity (Mod Manager)" })));
    try testing.expect(!fs.exists(try fsmod.join(a, &.{ mods_folder, "Fierce Deity (2)" })));
    try testing.expectEqualStrings("mine", try fs.readAll(a, own_file));
}
