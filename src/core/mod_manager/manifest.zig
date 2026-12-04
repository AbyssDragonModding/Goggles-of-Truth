//! The Mod Manager's records on disk, next to the program:
//!
//!   mods/
//!     backups/<mod id>/
//!       manifest.json        the mod: its name, the archive it came from, its game files (with a digest each)
//!       source/<archive>     the archive as it was installed, unchanged
//!       data/romfs/...       the mod's game files, unpacked from the archive (never changed afterwards)
//!       data/port/...        an HSML code mod's files instead, by their path in the port's folder
//!     cache/diff_index.bin   what each mod file changes (diff_index.zig)
//!     merged/<path hash>/    merged files, made from several mods (manager.zig)
//!     system_manifest.json   which mods are on, their priority, the player's conflict choices and what was deployed
//!
//! The model types own their texts as `String`s; the JSON documents (`*Document`) are the boundary to the files.

const std = @import("std");
const String = @import("string").String;
const fsmod = @import("../fs.zig");
const diff_engine = @import("diff_engine.zig");
const Allocator = std.mem.Allocator;

pub const mods_folder_name = "mods";
pub const backups_folder_name = "backups";
pub const cache_folder_name = "cache";
pub const merged_folder_name = "merged";
pub const system_manifest_name = "system_manifest.json";
pub const mod_manifest_name = "manifest.json";
pub const mod_data_folder_name = "data";
pub const mod_source_folder_name = "source";
pub const diff_index_name = "diff_index.bin";
pub const romfs_folder_name = "romfs";

/// The format of system_manifest.json and manifest.json (a newer program may add fields; an older one ignores them).
pub const manifest_format: u32 = 1;

/// Whether a mod is used (`has_unresolved_conflict`: switched on, but it shares bytes of a file with another mod
/// switched on and the player hasn't chosen which one wins yet).
pub const ModState = enum {
    disabled,
    enabled,
    has_unresolved_conflict,
};

/// A mod's id: its folder name in mods/backups (lower-case letters, digits and "-").
pub const ModId = struct {
    id: String,
};

/// What one mod file changes compared with the game's own file.
pub const ModDiff = struct {
    /// romfs-relative, "/" between folders ("Model/Link.bfres.zs")
    relative_path: String,
    /// BLAKE3 of the mod's file as stored (compressed when it is a .zs)
    content_digest: [32]u8,
    kind: diff_engine.MutationKind,
    /// sorted byte ranges of the decompressed file (only for `byte_ranges`)
    mutated_ranges: std.ArrayList(diff_engine.OffsetRange),
    /// whether the diff is known (false until it was computed against the game)
    is_evaluated: bool,

    pub fn isNewAsset(diff: *const ModDiff) bool {
        return diff.kind == .new_asset;
    }

    pub fn deinit(diff: *ModDiff, allocator: Allocator) void {
        diff.relative_path.deinit();
        diff.mutated_ranges.deinit(allocator);
    }
};

/// Where a mod's files come from.
pub const ModKind = enum {
    /// installed from an archive: its files are kept in backups/<id>/data/romfs
    archive,
    /// a randomizer seed the generator made: its files stay in the seed's own folder in the mods folder (linked, not
    /// copied); backups/<id> holds only its manifest and, while other mods are merged into some of its files, the
    /// seed's own versions of those files (originals/romfs)
    seed,
    /// an HSML code mod, or HSML itself (archive.findHsmlLayout): installed from an archive, its files kept in
    /// backups/<id>/data/port by their path in the port's root folder ("mods/<Name>/hsml/<mod>.dll"). They go into
    /// the game program's folder, not the mods folder, and aren't game files: never diffed or merged
    code,
};

/// One installed mod.
pub const ModManifest = struct {
    id: ModId,
    display_name: String,
    /// the name the player gave it in the window (empty: none); the id and the folders keep the original name
    custom_name: String,
    version: String,
    /// the archive's file name (kept in backups/<id>/source)
    source_archive: String,
    kind: ModKind = .archive,
    /// a seed: its name ("GogglesOfTruth_ABC") and where its folder is (as last seen: the window follows it when it is
    /// switched on, off "_GogglesOfTruth_ABC", or moved aside by an emulator target); empty while it isn't known
    seed_name: String,
    linked_folder: String,
    /// the folder its files go into in the game's mods folder: the mod's name when it was installed (the name typed
    /// in the install chooser, or the archive's), made safe for a folder name (manager.zig `deployFolderNameFor`);
    /// empty for a mod installed before 0.8.7 until the manager gives it one. A rename in the window keeps it.
    deploy_folder: String,
    state: ModState,
    /// larger wins when two mods change the same bytes and the player hasn't chosen; new mods go on top
    priority: u32,
    diffs: std.ArrayList(ModDiff),

    pub fn init(allocator: Allocator, id: []const u8, display_name: []const u8) Allocator.Error!ModManifest {
        var id_text = try String.from(allocator, id);
        errdefer id_text.deinit();
        var name_text = try String.from(allocator, display_name);
        errdefer name_text.deinit();
        var version_text = try String.from(allocator, "1.0.0");
        errdefer version_text.deinit();
        return ModManifest{
            .id = ModId{ .id = id_text },
            .display_name = name_text,
            .custom_name = String.init(allocator),
            .version = version_text,
            .source_archive = String.init(allocator),
            .seed_name = String.init(allocator),
            .linked_folder = String.init(allocator),
            .deploy_folder = String.init(allocator),
            .state = .disabled,
            .priority = 0,
            .diffs = .empty,
        };
    }

    pub fn deinit(manifest: *ModManifest, allocator: Allocator) void {
        manifest.id.id.deinit();
        manifest.display_name.deinit();
        manifest.custom_name.deinit();
        manifest.version.deinit();
        manifest.source_archive.deinit();
        manifest.seed_name.deinit();
        manifest.linked_folder.deinit();
        manifest.deploy_folder.deinit();
        for (manifest.diffs.items) |*diff| diff.deinit(allocator);
        manifest.diffs.deinit(allocator);
    }

    pub fn idText(manifest: *const ModManifest) []const u8 {
        return manifest.id.id.slice();
    }

    /// The name the window shows: the player's, or the mod's own.
    pub fn shownName(manifest: *const ModManifest) []const u8 {
        return if (manifest.custom_name.length() > 0) manifest.custom_name.slice() else manifest.display_name.slice();
    }

    pub fn isSeed(manifest: *const ModManifest) bool {
        return manifest.kind == .seed;
    }

    /// An HSML code mod (or HSML itself): its files go into the port's folder.
    pub fn isCodeMod(manifest: *const ModManifest) bool {
        return manifest.kind == .code;
    }

    pub fn isSwitchedOn(manifest: *const ModManifest) bool {
        return manifest.state != .disabled;
    }

    pub fn findDiff(manifest: *ModManifest, relative_path: []const u8) ?*ModDiff {
        for (manifest.diffs.items) |*diff| {
            if (std.mem.eql(u8, diff.relative_path.slice(), relative_path)) return diff;
        }
        return null;
    }
};

/// The player's choice for two mods that change the same bytes of one file.
pub const ConflictResolution = struct {
    relative_path: String,
    winner_mod_id: String,
    loser_mod_id: String,

    pub fn deinit(resolution: *ConflictResolution) void {
        resolution.relative_path.deinit();
        resolution.winner_mod_id.deinit();
        resolution.loser_mod_id.deinit();
    }

    /// True when this is the choice for `relative_path` between mods `first` and `second` (either order).
    pub fn decides(resolution: *const ConflictResolution, relative_path: []const u8, first: []const u8, second: []const u8) bool {
        if (!std.mem.eql(u8, resolution.relative_path.slice(), relative_path)) return false;
        const winner = resolution.winner_mod_id.slice();
        const loser = resolution.loser_mod_id.slice();
        return (std.mem.eql(u8, winner, first) and std.mem.eql(u8, loser, second)) or
            (std.mem.eql(u8, winner, second) and std.mem.eql(u8, loser, first));
    }
};

/// The record path of a file the manager merged into a seed's own folder: "seed:<seed id>/<romfs path>" (the seed's
/// folder can move when it is switched on or off, so it is found again from the seed). Removing such a file means
/// putting the seed's own version back (backups/<seed id>/originals/romfs), never deleting it.
pub const seed_overlay_prefix = "seed:";

/// The record path of a code mod's file put into a port's folder: "port:<port folder>|<path in it>" ("|" can't be in
/// a Windows path, and the port folder must be known to tidy up its emptied folders). The port folder is absolute.
pub const port_file_prefix = "port:";
pub const port_file_separator = '|';

/// backups/<id>/data/port: where a code mod's files are kept (`ModKind.code`).
pub const port_folder_name = "port";

/// One file the manager put into the mods folder: its path inside the mods folder (or a seed overlay, see
/// `seed_overlay_prefix`) and the digest of what it was made from.
pub const DeployedFile = struct {
    path_in_mods_folder: String,
    content_digest: [32]u8,
    /// a seed overlay: BLAKE3 of the bytes written, to tell whether the generator wrote the seed again since (zeros
    /// for other files)
    written_digest: [32]u8 = @splat(0),

    pub fn deinit(deployed: *DeployedFile) void {
        deployed.path_in_mods_folder.deinit();
    }
};

/// What the last deploy put where. Only these files are ever removed by the manager.
pub const DeploymentRecord = struct {
    mods_folder: String,
    files: std.ArrayList(DeployedFile),

    pub fn deinit(record: *DeploymentRecord, allocator: Allocator) void {
        record.mods_folder.deinit();
        for (record.files.items) |*file| file.deinit();
        record.files.deinit(allocator);
    }
};

// ------------------------------------------------------------------------------------------ the JSON documents

const DiffDocument = struct {
    path: []const u8,
    digest: []const u8,
};

pub const ModManifestDocument = struct {
    format: u32 = manifest_format,
    id: []const u8,
    display_name: []const u8,
    version: []const u8 = "1.0.0",
    source_archive: []const u8 = "",
    /// the name the player gave it in the window ("": none)
    custom_name: []const u8 = "",
    /// "archive", "seed" or "code"
    kind: []const u8 = "archive",
    /// a seed: its name (GogglesOfTruth_<seed>) and its folder when last seen
    seed_name: []const u8 = "",
    linked_folder: []const u8 = "",
    /// the mod's folder in the game's mods folder ("": not chosen yet)
    deploy_folder: []const u8 = "",
    files: []const DiffDocument = &.{},
};

const InstalledModDocument = struct {
    id: []const u8,
    enabled: bool = false,
    priority: u32 = 0,
};

const ResolutionDocument = struct {
    file: []const u8,
    winner: []const u8,
    loser: []const u8,
};

const DeployedFileDocument = struct {
    path: []const u8,
    digest: []const u8,
    written: []const u8 = "",
};

const DeploymentDocument = struct {
    mods_folder: []const u8 = "",
    files: []const DeployedFileDocument = &.{},
};

const SystemManifestDocument = struct {
    format: u32 = manifest_format,
    mods: []const InstalledModDocument = &.{},
    conflict_resolutions: []const ResolutionDocument = &.{},
    deployment: DeploymentDocument = .{},
};

pub const ManifestError = error{
    /// a manifest isn't valid JSON or misses a field
    InvalidManifest,
    OutOfMemory,
} || fsmod.FsError;

fn digestHex(digest: [32]u8) [64]u8 {
    return @import("../hash.zig").hexLower(digest);
}

fn digestFromHex(text: []const u8) [32]u8 {
    var digest: [32]u8 = @splat(0);
    if (text.len != 64) return digest;
    _ = std.fmt.hexToBytes(&digest, text) catch return @splat(0);
    return digest;
}

/// The mod manifest's JSON text. Allocated with `allocator`.
pub fn modManifestJson(allocator: Allocator, manifest: *const ModManifest) Allocator.Error![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const files = try arena.alloc(DiffDocument, manifest.diffs.items.len);
    for (manifest.diffs.items, files) |*diff, *file| file.* = .{
        .path = diff.relative_path.slice(),
        .digest = try arena.dupe(u8, &digestHex(diff.content_digest)),
    };
    const document = ModManifestDocument{
        .id = manifest.idText(),
        .display_name = manifest.display_name.slice(),
        .version = manifest.version.slice(),
        .source_archive = manifest.source_archive.slice(),
        .custom_name = manifest.custom_name.slice(),
        .kind = @tagName(manifest.kind),
        .seed_name = manifest.seed_name.slice(),
        .linked_folder = manifest.linked_folder.slice(),
        .deploy_folder = manifest.deploy_folder.slice(),
        .files = files,
    };
    return std.json.Stringify.valueAlloc(allocator, document, .{ .whitespace = .indent_2 });
}

/// Reads a mod's manifest.json. Its diffs are listed (path and digest) but not evaluated yet: the diff index
/// (diff_index.zig) fills those in.
pub fn parseModManifest(allocator: Allocator, json_text: []const u8) ManifestError!ModManifest {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const document = std.json.parseFromSliceLeaky(ModManifestDocument, arena_state.allocator(), json_text, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidManifest,
    };
    var manifest = try ModManifest.init(allocator, document.id, document.display_name);
    errdefer manifest.deinit(allocator);
    manifest.version.clear();
    try manifest.version.append(document.version);
    try manifest.source_archive.append(document.source_archive);
    try manifest.custom_name.append(document.custom_name);
    manifest.kind = std.meta.stringToEnum(ModKind, document.kind) orelse .archive;
    try manifest.seed_name.append(document.seed_name);
    try manifest.linked_folder.append(document.linked_folder);
    try manifest.deploy_folder.append(document.deploy_folder);
    for (document.files) |file| {
        var path_text = try String.from(allocator, file.path);
        errdefer path_text.deinit();
        try manifest.diffs.append(allocator, .{
            .relative_path = path_text,
            .content_digest = digestFromHex(file.digest),
            // a code mod's files aren't game files: nothing to compare with the game
            .kind = if (manifest.kind == .code) .new_asset else .whole_file,
            .mutated_ranges = .empty,
            .is_evaluated = manifest.kind == .code,
        });
    }
    return manifest;
}

/// system_manifest.json in memory: the order and state of the mods, the player's choices and the last deploy.
pub const SystemManifest = struct {
    /// installed mods by id (the per-mod details are in backups/<id>/manifest.json)
    mod_states: std.ArrayList(InstalledModState),
    conflict_resolutions: std.ArrayList(ConflictResolution),
    deployment: DeploymentRecord,

    pub const InstalledModState = struct {
        mod_id: String,
        enabled: bool,
        priority: u32,
    };

    pub fn initEmpty(allocator: Allocator) SystemManifest {
        return SystemManifest{
            .mod_states = .empty,
            .conflict_resolutions = .empty,
            .deployment = .{ .mods_folder = String.init(allocator), .files = .empty },
        };
    }

    pub fn deinit(system: *SystemManifest, allocator: Allocator) void {
        for (system.mod_states.items) |*state| state.mod_id.deinit();
        system.mod_states.deinit(allocator);
        for (system.conflict_resolutions.items) |*resolution| resolution.deinit();
        system.conflict_resolutions.deinit(allocator);
        system.deployment.deinit(allocator);
    }

    pub fn parse(allocator: Allocator, json_text: []const u8) ManifestError!SystemManifest {
        var arena_state = std.heap.ArenaAllocator.init(allocator);
        defer arena_state.deinit();
        const document = std.json.parseFromSliceLeaky(SystemManifestDocument, arena_state.allocator(), json_text, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.InvalidManifest,
        };
        var system = initEmpty(allocator);
        errdefer system.deinit(allocator);
        for (document.mods) |mod_document| {
            var id_text = try String.from(allocator, mod_document.id);
            errdefer id_text.deinit();
            try system.mod_states.append(allocator, .{ .mod_id = id_text, .enabled = mod_document.enabled, .priority = mod_document.priority });
        }
        for (document.conflict_resolutions) |resolution_document| {
            var resolution = ConflictResolution{
                .relative_path = try String.from(allocator, resolution_document.file),
                .winner_mod_id = String.init(allocator),
                .loser_mod_id = String.init(allocator),
            };
            errdefer resolution.deinit();
            try resolution.winner_mod_id.append(resolution_document.winner);
            try resolution.loser_mod_id.append(resolution_document.loser);
            try system.conflict_resolutions.append(allocator, resolution);
        }
        try system.deployment.mods_folder.append(document.deployment.mods_folder);
        for (document.deployment.files) |file_document| {
            var path_text = try String.from(allocator, file_document.path);
            errdefer path_text.deinit();
            try system.deployment.files.append(allocator, .{ .path_in_mods_folder = path_text, .content_digest = digestFromHex(file_document.digest), .written_digest = digestFromHex(file_document.written) });
        }
        return system;
    }

    pub fn toJson(system: *const SystemManifest, allocator: Allocator) Allocator.Error![]u8 {
        var arena_state = std.heap.ArenaAllocator.init(allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const mods = try arena.alloc(InstalledModDocument, system.mod_states.items.len);
        for (system.mod_states.items, mods) |*state, *mod_document| mod_document.* = .{
            .id = state.mod_id.slice(),
            .enabled = state.enabled,
            .priority = state.priority,
        };
        const resolutions = try arena.alloc(ResolutionDocument, system.conflict_resolutions.items.len);
        for (system.conflict_resolutions.items, resolutions) |*resolution, *resolution_document| resolution_document.* = .{
            .file = resolution.relative_path.slice(),
            .winner = resolution.winner_mod_id.slice(),
            .loser = resolution.loser_mod_id.slice(),
        };
        const files = try arena.alloc(DeployedFileDocument, system.deployment.files.items.len);
        for (system.deployment.files.items, files) |*file, *file_document| file_document.* = .{
            .path = file.path_in_mods_folder.slice(),
            .digest = try arena.dupe(u8, &digestHex(file.content_digest)),
            .written = if (std.mem.allEqual(u8, &file.written_digest, 0)) "" else try arena.dupe(u8, &digestHex(file.written_digest)),
        };
        const document = SystemManifestDocument{
            .mods = mods,
            .conflict_resolutions = resolutions,
            .deployment = .{ .mods_folder = system.deployment.mods_folder.slice(), .files = files },
        };
        return std.json.Stringify.valueAlloc(allocator, document, .{ .whitespace = .indent_2 });
    }

    pub fn findModState(system: *SystemManifest, mod_id: []const u8) ?*InstalledModState {
        for (system.mod_states.items) |*state| {
            if (std.mem.eql(u8, state.mod_id.slice(), mod_id)) return state;
        }
        return null;
    }

    /// The winner the player chose for `relative_path` between `first` and `second`, or null.
    pub fn chosenWinner(system: *const SystemManifest, relative_path: []const u8, first: []const u8, second: []const u8) ?[]const u8 {
        for (system.conflict_resolutions.items) |*resolution| {
            if (resolution.decides(relative_path, first, second)) return resolution.winner_mod_id.slice();
        }
        return null;
    }

    /// Keeps the player's choice (replacing an earlier one for the same file and mods).
    pub fn recordConflictResolution(system: *SystemManifest, allocator: Allocator, relative_path: []const u8, winner: []const u8, loser: []const u8) Allocator.Error!void {
        for (system.conflict_resolutions.items) |*resolution| {
            if (!resolution.decides(relative_path, winner, loser)) continue;
            resolution.winner_mod_id.clear();
            try resolution.winner_mod_id.append(winner);
            resolution.loser_mod_id.clear();
            try resolution.loser_mod_id.append(loser);
            return;
        }
        var resolution = ConflictResolution{
            .relative_path = try String.from(allocator, relative_path),
            .winner_mod_id = String.init(allocator),
            .loser_mod_id = String.init(allocator),
        };
        errdefer resolution.deinit();
        try resolution.winner_mod_id.append(winner);
        try resolution.loser_mod_id.append(loser);
        try system.conflict_resolutions.append(allocator, resolution);
    }

    /// Drops every choice that names `mod_id` (it was uninstalled).
    pub fn forgetResolutionsOf(system: *SystemManifest, mod_id: []const u8) void {
        var index: usize = 0;
        while (index < system.conflict_resolutions.items.len) {
            const resolution = &system.conflict_resolutions.items[index];
            if (std.mem.eql(u8, resolution.winner_mod_id.slice(), mod_id) or std.mem.eql(u8, resolution.loser_mod_id.slice(), mod_id)) {
                resolution.deinit();
                _ = system.conflict_resolutions.orderedRemove(index);
            } else {
                index += 1;
            }
        }
    }
};

test "the system manifest keeps mods, choices and the deploy record" {
    const allocator = std.testing.allocator;
    var system = SystemManifest.initEmpty(allocator);
    defer system.deinit(allocator);
    try system.mod_states.append(allocator, .{ .mod_id = try String.from(allocator, "linkle-1a2b"), .enabled = true, .priority = 2 });
    try system.recordConflictResolution(allocator, "Model/Link.bfres.zs", "linkle-1a2b", "hd-3c4d");
    try system.recordConflictResolution(allocator, "Model/Link.bfres.zs", "hd-3c4d", "linkle-1a2b");
    try std.testing.expectEqual(@as(usize, 1), system.conflict_resolutions.items.len);
    try system.deployment.mods_folder.append("C:\\mods");
    try system.deployment.files.append(allocator, .{ .path_in_mods_folder = try String.from(allocator, "GogglesModManager_x/romfs/a.zs"), .content_digest = @splat(7) });

    const json_text = try system.toJson(allocator);
    defer allocator.free(json_text);
    var read_back = try SystemManifest.parse(allocator, json_text);
    defer read_back.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 1), read_back.mod_states.items.len);
    try std.testing.expect(read_back.mod_states.items[0].enabled);
    try std.testing.expectEqualStrings("hd-3c4d", read_back.chosenWinner("Model/Link.bfres.zs", "linkle-1a2b", "hd-3c4d").?);
    try std.testing.expectEqualStrings("C:\\mods", read_back.deployment.mods_folder.slice());
    try std.testing.expectEqual(@as(u8, 7), read_back.deployment.files.items[0].content_digest[5]);

    read_back.forgetResolutionsOf("hd-3c4d");
    try std.testing.expectEqual(@as(usize, 0), read_back.conflict_resolutions.items.len);
}
