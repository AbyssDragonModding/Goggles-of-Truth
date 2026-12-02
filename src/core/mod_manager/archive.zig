//! Unpacking a mod's archive into the Mod Manager's backups. Only .zip for now: .rar is recognised (`ArchiveFormat`)
//! so the player is told to re-pack it as .zip, and reading it is deferred to a later release (decided 2026-12-01: a
//! native RAR reader is a large job under a restrictive licence; using an installed 7-Zip/UnRAR is the likely way).
//!
//! How mods are laid out for the games the randomizer writes to (platform/modsfolders.zig): a mod is a folder with
//! a "romfs" folder inside, whose files replace or add the game's romfs files by path, for Longshot (stable and
//! Nightly profiles), Triforce and the yuzu-family emulators alike. Mod archives are usually zipped as
//! "<Mod name>/romfs/...", sometimes as "romfs/..." or with the romfs contents at the top ("Model/...", "Pack/...").
//! `findModRomfsRoot` finds the romfs inside, whichever way it was packed; anything beside it (a readme, screenshots,
//! an exefs a PC build doesn't load) is left in the archive copy only.
//! HSML code mods (libraries the HSML loader runs inside the PC ports) are packed port-relative instead:
//! `findHsmlLayout`.
//!
//! .zip is read with std.zip (stored and deflate entries: what mod archives use). The files are unpacked on several
//! threads, about 75% of the CPU cores (core/threads.zig), each with its own handle on the archive.

const std = @import("std");
const fsmod = @import("../fs.zig");
const threads = @import("../threads.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const ArchiveError = error{
    /// not a .zip (or a .rar where those can't be read)
    UnsupportedArchive,
    /// the archive is damaged, or uses a compression method that isn't supported
    ArchiveDamaged,
    /// no romfs folder, and nothing at the top that the game has either
    NoRomfsInArchive,
    /// several romfs folders (a mod with variants to choose from)
    SeveralModVariants,
    /// a file name that would land outside the mod's folder ("..", an absolute path, a drive)
    UnsafeArchivePath,
    OutOfMemory,
} || fsmod.FsError;

pub const ArchiveFormat = enum {
    zip,
    rar,

    pub fn ofPath(path: []const u8) ?ArchiveFormat {
        const extension = std.fs.path.extension(path);
        if (std.ascii.eqlIgnoreCase(extension, ".zip")) return .zip;
        if (std.ascii.eqlIgnoreCase(extension, ".rar")) return .rar;
        return null;
    }
};

/// One file of an archive: its name inside it ("/" between folders, checked to be safe) and where it is.
pub const ArchiveFile = struct {
    name: []u8,
    entry: std.zip.Iterator.Entry,
};

/// The files of a .zip (folders left out). Names allocated with `allocator`; free with `freeArchiveFiles`.
pub fn listZipFiles(allocator: Allocator, io: Io, archive_path: []const u8) ArchiveError![]ArchiveFile {
    const file = Io.Dir.cwd().openFile(io, archive_path, .{}) catch |err| return mapFsError(err);
    defer file.close(io);
    var read_buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &read_buffer);
    var iterator = std.zip.Iterator.init(&reader) catch return error.ArchiveDamaged;

    var files: std.ArrayList(ArchiveFile) = .empty;
    errdefer freeArchiveFiles(allocator, files.items);
    defer files.deinit(allocator);
    var name_buffer: [std.fs.max_path_bytes]u8 = undefined;
    while (iterator.next() catch return error.ArchiveDamaged) |entry| {
        const raw_name = entry.getFilename(&reader, &name_buffer, .{ .allow_backslashes = true }) catch |err| switch (err) {
            error.ZipBadFilename => return error.UnsafeArchivePath,
            else => return error.ArchiveDamaged,
        };
        if (raw_name.len == 0 or raw_name[raw_name.len - 1] == '/') continue; // a folder
        if (!isSafeArchivePath(raw_name)) return error.UnsafeArchivePath;
        const name = try allocator.dupe(u8, raw_name);
        errdefer allocator.free(name);
        try files.append(allocator, .{ .name = name, .entry = entry });
    }
    return files.toOwnedSlice(allocator);
}

pub fn freeArchiveFiles(allocator: Allocator, files: []const ArchiveFile) void {
    for (files) |file| allocator.free(file.name);
    allocator.free(files);
}

/// A name inside an archive that stays inside the folder it is unpacked to: relative, no "." or ".." parts, no drive
/// ("C:"), no empty parts.
pub fn isSafeArchivePath(name: []const u8) bool {
    if (name.len == 0 or name[0] == '/' or name[0] == '\\') return false;
    var parts = std.mem.splitAny(u8, name, "/\\");
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
        if (std.mem.indexOfScalar(u8, part, ':') != null) return false;
    }
    return true;
}

/// Where a mod's romfs is inside its archive: the names' prefix ("" for the top, or "My Mod/romfs/" with its "/").
pub const RomfsRoot = struct {
    prefix: []const u8,
};

/// Finds the mod's romfs in an archive's file names (`names`, "/" between folders). `isGameFolder` tells whether
/// the game has a top-level romfs folder of that name ("Model", "Pack"...): used when no folder is named romfs.
/// `prefix` points into one of `names`.
pub fn findModRomfsRoot(names: []const []const u8, context: anytype, comptime isGameFolder: fn (@TypeOf(context), []const u8) bool) ArchiveError!RomfsRoot {
    // the shortest prefix ending in a "romfs" folder (any case); a second, different one means several variants
    var found_prefix: ?[]const u8 = null;
    for (names) |name| {
        const prefix = romfsPrefixOf(name) orelse continue;
        if (found_prefix) |known| {
            if (std.mem.eql(u8, known, prefix)) continue;
            // a romfs inside the romfs (a folder of the game named romfs) is still the same mod
            if (std.mem.startsWith(u8, prefix, known)) continue;
            if (std.mem.startsWith(u8, known, prefix)) {
                found_prefix = prefix;
                continue;
            }
            return error.SeveralModVariants;
        }
        found_prefix = prefix;
    }
    if (found_prefix) |prefix| return RomfsRoot{ .prefix = prefix };

    // no romfs folder: the romfs contents themselves, at the top or under one folder the archive was made from
    const common_folder = commonTopFolder(names);
    for (names) |name| {
        const inside = if (common_folder) |folder| name[folder.len..] else name;
        const top = inside[0 .. std.mem.indexOfScalar(u8, inside, '/') orelse continue];
        if (isGameFolder(context, top)) return RomfsRoot{ .prefix = if (common_folder) |folder| folder else "" };
    }
    return error.NoRomfsInArchive;
}

/// Where one archive file goes in the game's romfs when the player chose the files by hand (the install chooser): the
/// path below its first folder named romfs ("Fierce Deity/romfs/Model/x.zs" -> "Model/x.zs"), else from its first
/// folder the game has at the top of its romfs ("Option A/Model/x.zs" -> "Model/x.zs"), else null (a readme, a
/// picture: not a game file). `isGameFolder` as in `findModRomfsRoot`. Points into `name`.
pub fn romfsPathOfArchiveName(name: []const u8, context: anytype, comptime isGameFolder: fn (@TypeOf(context), []const u8) bool) ?[]const u8 {
    if (romfsPrefixOf(name)) |prefix| {
        const below = name[prefix.len..];
        return if (below.len > 0) below else null;
    }
    var offset: usize = 0;
    while (std.mem.indexOfScalarPos(u8, name, offset, '/')) |slash| {
        if (isGameFolder(context, name[offset..slash])) return name[offset..];
        offset = slash + 1;
    }
    return null;
}

/// "A/romfs/" for "A/romfs/Model/x.zs" (the first folder named romfs, any case), or null.
fn romfsPrefixOf(name: []const u8) ?[]const u8 {
    var offset: usize = 0;
    while (std.mem.indexOfScalarPos(u8, name, offset, '/')) |slash| {
        const part = name[offset..slash];
        if (std.ascii.eqlIgnoreCase(part, "romfs")) return name[0 .. slash + 1];
        offset = slash + 1;
    }
    return null;
}

/// "Folder/" when every name is inside that one folder, else null.
fn commonTopFolder(names: []const []const u8) ?[]const u8 {
    if (names.len == 0) return null;
    const first_slash = std.mem.indexOfScalar(u8, names[0], '/') orelse return null;
    const folder = names[0][0 .. first_slash + 1];
    for (names) |name| {
        if (!std.mem.startsWith(u8, name, folder)) return null;
    }
    return folder;
}

/// What `extractZipFilesUnder` unpacked.
pub const ExtractionSummary = struct {
    /// romfs-relative paths of the files written (allocated with the caller's allocator)
    relative_paths: [][]u8,
    total_bytes: u64,
};

/// Unpacks every file of `files` under `romfs_root` into `destination_romfs` (keeping the path below the root),
/// on about 75% of the CPU cores. `gpa` must be thread-safe.
pub fn extractZipFilesUnder(gpa: Allocator, io: Io, archive_path: []const u8, files: []const ArchiveFile, romfs_root: RomfsRoot, destination_romfs: []const u8) ArchiveError!ExtractionSummary {
    var items: std.ArrayList(ExtractionItem) = .empty;
    defer items.deinit(gpa);
    for (files) |*file| {
        if (!std.mem.startsWith(u8, file.name, romfs_root.prefix)) continue;
        const relative_path = file.name[romfs_root.prefix.len..];
        if (relative_path.len == 0) continue;
        try items.append(gpa, .{ .file = file, .relative_path = relative_path });
    }
    return extractZipItems(gpa, io, archive_path, items.items, destination_romfs);
}

/// One archive file and where it goes below the destination folder.
pub const ExtractionItem = struct {
    file: *const ArchiveFile,
    /// "/" between folders, checked to be safe (it comes from a safe archive name)
    relative_path: []const u8,
};

/// Unpacks each item to `destination_root`/<its relative path>, on about 75% of the CPU cores. `gpa` must be
/// thread-safe.
pub fn extractZipItems(gpa: Allocator, io: Io, archive_path: []const u8, items: []const ExtractionItem, destination_root: []const u8) ArchiveError!ExtractionSummary {
    const fs = fsmod.Fs.init(io);
    var jobs: std.ArrayList(ExtractionJob) = .empty;
    defer {
        for (jobs.items) |job| gpa.free(job.destination);
        jobs.deinit(gpa);
    }
    var relative_paths: std.ArrayList([]u8) = .empty;
    errdefer {
        for (relative_paths.items) |path| gpa.free(path);
        relative_paths.deinit(gpa);
    }
    var total_bytes: u64 = 0;
    for (items) |item| {
        const file = item.file;
        const relative_path = item.relative_path;
        const destination = try fsmod.join(gpa, &.{ destination_root, relative_path });
        errdefer gpa.free(destination);
        // folders made here, one thread: two threads making the same folder could trip over each other
        try fs.makePath(fsmod.dirname(destination));
        try jobs.append(gpa, .{ .file = file, .destination = destination });
        const owned_relative_path = try gpa.dupe(u8, relative_path);
        errdefer gpa.free(owned_relative_path);
        try relative_paths.append(gpa, owned_relative_path);
        total_bytes += file.entry.uncompressed_size;
    }

    var pool = ExtractionPool{ .io = io, .archive_path = archive_path, .jobs = jobs.items };
    runOnWorkerThreads(gpa, &pool, ExtractionPool.work, jobs.items.len);
    if (pool.failure) |failure| return failure;
    return ExtractionSummary{ .relative_paths = try relative_paths.toOwnedSlice(gpa), .total_bytes = total_bytes };
}

const ExtractionJob = struct {
    file: *const ArchiveFile,
    destination: []const u8,
};

const ExtractionPool = struct {
    io: Io,
    archive_path: []const u8,
    jobs: []const ExtractionJob,
    next_job: std.atomic.Value(usize) = .init(0),
    failure_lock: std.Io.Mutex = .init,
    failure: ?ArchiveError = null,

    fn work(pool: *ExtractionPool) void {
        const archive = Io.Dir.cwd().openFile(pool.io, pool.archive_path, .{}) catch |err| return pool.fail(mapFsError(err));
        defer archive.close(pool.io);
        var read_buffer: [64 * 1024]u8 = undefined;
        var reader = archive.reader(pool.io, &read_buffer);
        while (true) {
            const job_index = pool.next_job.fetchAdd(1, .monotonic);
            if (job_index >= pool.jobs.len) return;
            pool.extractOne(&reader, pool.jobs[job_index]) catch |err| return pool.fail(err);
        }
    }

    fn extractOne(pool: *ExtractionPool, reader: *Io.File.Reader, job: ExtractionJob) ArchiveError!void {
        const output = Io.Dir.cwd().createFile(pool.io, job.destination, .{}) catch |err| return mapFsError(err);
        defer output.close(pool.io);
        var write_buffer: [64 * 1024]u8 = undefined;
        var writer = output.writer(pool.io, &write_buffer);
        job.file.entry.extractTo(reader, &writer.interface) catch |err| switch (err) {
            error.WriteFailed => return error.IoFailed,
            else => return error.ArchiveDamaged,
        };
        writer.end() catch return error.IoFailed;
    }

    fn fail(pool: *ExtractionPool, err: ArchiveError) void {
        pool.failure_lock.lockUncancelable(pool.io);
        defer pool.failure_lock.unlock(pool.io);
        if (pool.failure == null) pool.failure = err;
    }
};

/// Runs `work(context)` on about 75% of the CPU cores (never more threads than `job_count`); this thread works too.
/// Each call of `work` takes jobs until none is left. Without memory for the thread handles it all runs here.
pub fn runOnWorkerThreads(gpa: Allocator, context: anytype, comptime work: fn (@TypeOf(context)) void, job_count: usize) void {
    const wanted_thread_count = @min(threads.targetThreadCount(), job_count);
    const extra_thread_count = if (wanted_thread_count > 0) wanted_thread_count - 1 else 0;
    var no_worker_threads: [0]std.Thread = .{};
    const worker_threads: []std.Thread = gpa.alloc(std.Thread, extra_thread_count) catch no_worker_threads[0..];
    defer gpa.free(worker_threads);
    var started: usize = 0;
    while (started < worker_threads.len) : (started += 1) {
        worker_threads[started] = std.Thread.spawn(.{}, work, .{context}) catch break;
    }
    work(context);
    for (worker_threads[0..started]) |worker_thread| worker_thread.join();
}

fn mapFsError(err: anyerror) fsmod.FsError {
    return switch (err) {
        error.FileNotFound, error.NotDir => error.NotFound,
        error.AccessDenied, error.PermissionDenied, error.FileBusy => error.AccessDenied,
        error.PathAlreadyExists => error.AlreadyExists,
        error.OutOfMemory => error.OutOfMemory,
        else => error.IoFailed,
    };
}

// ------------------------------------------------------------------------------------------ HSML code mods

/// Where an HSML package's port files are inside its archive (HSML: https://github.com/ClaudioSchmidt/hsml, the code
/// mod loader for the PC ports). HSML and its mods are unpacked straight into the port's root folder (the one holding
/// the game program, or its bin folder), so their archives hold port-relative paths:
///   HSML itself     mfplat.dll, bin/mfplat.dll, hsml/hsml.dll, hsml/hsml-ui.dll   (Linux: hsml/libhsml.so, ...)
///   a code mod      mods/<Name>/hsml/<mod>.dll (or .so), mods/<Name>/mod.txt, mods/<Name>/banner.png
/// Some mods may be zipped as the mod's folder alone (<Name>/hsml/<mod>.dll beside <Name>/mod.txt): those files go
/// under mods/ (`destination_prefix`).
///
/// HSML's Switch build, for the emulators (checked against GameBanana's file lists of HSML 2.1.2, Immersive Camera
/// 0.11.2 and Ragdoll Button 1.2.0, December 2026), is an exefs module per folder instead, and those folders go into
/// the emulator's mods folder (load/0400486024DEC000), each beside the other:
///   HSML itself     HSML/exefs/subsdk3
///   a code mod      immersive-camera/exefs/subsdk6 (with the mod's own tools beside exefs)
/// Beside them in the archive: readme and licences, and files for the emulated SD card (OoT-Mods/...), which aren't
/// the mods folder's: left in the archive copy.
pub const HsmlLayout = struct {
    /// the names' prefix of the port's root folder inside the archive ("", or "HSML v2.1.2/" with its "/"); for the
    /// Switch build, of the folder holding the module folders
    prefix: []const u8,
    /// "" (the files are port-relative already) or "mods/" (a lone mod folder)
    destination_prefix: []const u8,
    target: CodeModTarget = .pc_port,
};

/// Where an HSML package goes.
pub const CodeModTarget = enum {
    /// the PC ports (Longshot, Triforce): into the port's root folder
    pc_port,
    /// the Switch emulators: module folders into the emulator's mods folder
    switch_emulator,
};

/// True for "<Folder>/exefs/subsdk<N>": an exefs module the emulator loads (HSML's Switch build and its mods).
pub fn isSwitchModulePath(path: []const u8) bool {
    var parts = std.mem.splitScalar(u8, path, '/');
    const folder = parts.next() orelse return false;
    const exefs = parts.next() orelse return false;
    const module = parts.next() orelse return false;
    if (parts.next() != null or folder.len == 0) return false;
    return std.ascii.eqlIgnoreCase(exefs, "exefs") and isSubsdkName(module);
}

/// "subsdk0" to "subsdk9" (any case).
fn isSubsdkName(name: []const u8) bool {
    return name.len > "subsdk".len and std.ascii.startsWithIgnoreCase(name, "subsdk") and
        std.ascii.isDigit(name["subsdk".len]) and name.len <= "subsdk".len + 2;
}

/// The HSML layout of an archive's file names (`names`, "/" between folders), or null when it holds no HSML files
/// (then it is a game-file mod: `findModRomfsRoot`). The prefix points into one of `names`.
pub fn findHsmlLayout(names: []const []const u8) ArchiveError!?HsmlLayout {
    var found: ?HsmlLayout = null;
    for (names) |name| {
        const candidate = hsmlLayoutOf(name, names) orelse continue;
        if (found) |known| {
            // the PC and the Switch build in one archive
            if (known.target != candidate.target) return error.SeveralModVariants;
            if (std.mem.eql(u8, known.prefix, candidate.prefix)) continue;
            // nested (bin/mfplat.dll under the root's mfplat.dll): the outer one is the port's root
            if (std.mem.startsWith(u8, candidate.prefix, known.prefix)) continue;
            if (std.mem.startsWith(u8, known.prefix, candidate.prefix)) {
                found = candidate;
                continue;
            }
            // two roots side by side: a Windows and a Linux build in one archive, say
            return error.SeveralModVariants;
        }
        found = candidate;
    }
    return found;
}

/// The layout one file name shows, or null: mods/<Name>/hsml/<file>, hsml/<core library>, mfplat.dll, or a lone
/// <Name>/hsml/<library> whose <Name>/mod.txt is in the archive too.
fn hsmlLayoutOf(name: []const u8, names: []const []const u8) ?HsmlLayout {
    var part_starts: [64]usize = undefined;
    var parts: [64][]const u8 = undefined;
    var part_count: usize = 0;
    var offset: usize = 0;
    while (part_count < parts.len) {
        const end = std.mem.indexOfScalarPos(u8, name, offset, '/') orelse name.len;
        part_starts[part_count] = offset;
        parts[part_count] = name[offset..end];
        part_count += 1;
        if (end == name.len) break;
        offset = end + 1;
    }
    const last = part_count - 1;
    // <Folder>/exefs/subsdk<N>: the Switch build
    if (part_count >= 3 and std.ascii.eqlIgnoreCase(parts[last - 1], "exefs") and isSubsdkName(parts[last])) {
        return .{ .prefix = name[0..part_starts[last - 2]], .destination_prefix = "", .target = .switch_emulator };
    }
    for (0..part_count) |index| {
        const part = parts[index];
        const prefix = name[0..part_starts[index]];
        // mods/<Name>/hsml/<file>
        if (std.ascii.eqlIgnoreCase(part, "mods") and index + 3 <= last and std.ascii.eqlIgnoreCase(parts[index + 2], "hsml")) {
            return .{ .prefix = prefix, .destination_prefix = "" };
        }
        // hsml/hsml.dll, hsml/libhsml.so, hsml/libhsml_preload.so: HSML itself
        if (std.ascii.eqlIgnoreCase(part, "hsml") and index + 1 == last) {
            for ([_][]const u8{ "hsml.dll", "libhsml.so", "libhsml_preload.so" }) |core_name| {
                if (std.ascii.eqlIgnoreCase(parts[last], core_name)) return .{ .prefix = prefix, .destination_prefix = "" };
            }
        }
        // mfplat.dll: HSML's starter on Windows
        if (index == last and std.ascii.eqlIgnoreCase(part, "mfplat.dll")) return .{ .prefix = prefix, .destination_prefix = "" };
        // <Name>/hsml/<library> with <Name>/mod.txt: a lone mod folder
        if (index >= 1 and index + 1 == last and std.ascii.eqlIgnoreCase(part, "hsml") and isCodeLibraryName(parts[last])) {
            const mod_folder = name[0..part_starts[index]]; // "<prefix><Name>/"
            for (names) |other| {
                if (other.len == mod_folder.len + "mod.txt".len and std.mem.startsWith(u8, other, mod_folder) and std.ascii.eqlIgnoreCase(other[mod_folder.len..], "mod.txt")) {
                    return .{ .prefix = name[0..part_starts[index - 1]], .destination_prefix = "mods/" };
                }
            }
        }
    }
    return null;
}

/// A .dll or .so file name.
fn isCodeLibraryName(file_name: []const u8) bool {
    const extension = std.fs.path.extension(file_name);
    return std.ascii.eqlIgnoreCase(extension, ".dll") or std.ascii.eqlIgnoreCase(extension, ".so");
}

/// Whether an archive file below the layout's prefix (`relative_name`) goes into the port: the mods, hsml and bin
/// folders and the libraries at the top (a lone mod folder: everything inside it). A readme or licence beside them
/// stays in the archive copy only, so the port's root folder doesn't fill up with them.
/// For the Switch build, `module_folders` are the top folders holding an exefs module (`switchModuleFolders`): only
/// their files go into the emulator's mods folder.
pub fn isHsmlPortFile(layout: HsmlLayout, relative_name: []const u8, module_folders: []const []const u8) bool {
    if (layout.target == .switch_emulator) {
        const top_slash = std.mem.indexOfScalar(u8, relative_name, '/') orelse return false;
        for (module_folders) |folder| {
            if (std.mem.eql(u8, folder, relative_name[0..top_slash])) return true;
        }
        return false;
    }
    const slash = std.mem.indexOfScalar(u8, relative_name, '/') orelse {
        // a file at the top: only HSML's own libraries
        return layout.destination_prefix.len == 0 and isCodeLibraryName(relative_name);
    };
    if (layout.destination_prefix.len > 0) return true;
    const top = relative_name[0..slash];
    for ([_][]const u8{ "mods", "hsml", "bin" }) |port_folder| {
        if (std.ascii.eqlIgnoreCase(top, port_folder)) return true;
    }
    return false;
}

/// The top folders below `layout.prefix` that hold an exefs module (<Folder>/exefs/subsdk<N>). In `allocator`.
pub fn switchModuleFolders(allocator: Allocator, layout: HsmlLayout, names: []const []const u8) Allocator.Error![]const []const u8 {
    var folders: std.ArrayList([]const u8) = .empty;
    for (names) |name| {
        if (!std.mem.startsWith(u8, name, layout.prefix)) continue;
        const relative_name = name[layout.prefix.len..];
        if (!isSwitchModulePath(relative_name)) continue;
        const folder = relative_name[0 .. std.mem.indexOfScalar(u8, relative_name, '/') orelse continue];
        for (folders.items) |known| {
            if (std.mem.eql(u8, known, folder)) break;
        } else try folders.append(allocator, folder);
    }
    return folders.toOwnedSlice(allocator);
}

test "HSML's Switch build goes to the emulator, its modules' folders only" {
    const hsml_switch = [_][]const u8{ "HSML/exefs/subsdk3", "LICENSE", "README.txt" };
    const layout = (try findHsmlLayout(&hsml_switch)).?;
    try std.testing.expectEqual(CodeModTarget.switch_emulator, layout.target);
    try std.testing.expectEqualStrings("", layout.prefix);
    const camera = [_][]const u8{ "README.txt", "OoT-Mods/presets/Immersive WiP.txt", "immersive-camera/exefs/subsdk6", "immersive-camera/head-patch/hide_head.py" };
    const camera_layout = (try findHsmlLayout(&camera)).?;
    const folders = try switchModuleFolders(std.testing.allocator, camera_layout, &camera);
    defer std.testing.allocator.free(folders);
    try std.testing.expectEqual(@as(usize, 1), folders.len);
    try std.testing.expect(isHsmlPortFile(camera_layout, "immersive-camera/head-patch/hide_head.py", folders));
    try std.testing.expect(!isHsmlPortFile(camera_layout, "OoT-Mods/presets/Immersive WiP.txt", folders));
    try std.testing.expect(!isHsmlPortFile(camera_layout, "README.txt", folders));
    try std.testing.expect(isSwitchModulePath("HSML/exefs/subsdk3"));
    try std.testing.expect(!isSwitchModulePath("mods/Camera/hsml/camera.dll"));
    // a PC and a Switch build in one archive: the player chooses
    const both = [_][]const u8{ "pc/mfplat.dll", "pc/hsml/hsml.dll", "switch/HSML/exefs/subsdk3" };
    try std.testing.expectError(error.SeveralModVariants, findHsmlLayout(&both));
}

test "HSML packages are told apart from game-file mods" {
    const loader = [_][]const u8{ "mfplat.dll", "bin/mfplat.dll", "hsml/hsml.dll", "hsml/hsml-ui.dll", "README.txt" };
    const loader_layout = (try findHsmlLayout(&loader)).?;
    try std.testing.expectEqualStrings("", loader_layout.prefix);
    try std.testing.expectEqualStrings("", loader_layout.destination_prefix);
    try std.testing.expect(isHsmlPortFile(loader_layout, "bin/mfplat.dll", &.{}));
    try std.testing.expect(isHsmlPortFile(loader_layout, "mfplat.dll", &.{}));
    try std.testing.expect(!isHsmlPortFile(loader_layout, "README.txt", &.{}));

    const mod = [_][]const u8{ "Camera v1/mods/Immersive Camera/hsml/immersive-camera.dll", "Camera v1/mods/Immersive Camera/mod.txt", "Camera v1/readme.md" };
    const mod_layout = (try findHsmlLayout(&mod)).?;
    try std.testing.expectEqualStrings("Camera v1/", mod_layout.prefix);
    try std.testing.expect(isHsmlPortFile(mod_layout, "mods/Immersive Camera/mod.txt", &.{}));
    try std.testing.expect(!isHsmlPortFile(mod_layout, "readme.md", &.{}));

    const lone = [_][]const u8{ "Ragdoll Button/hsml/ragdoll.dll", "Ragdoll Button/mod.txt", "Ragdoll Button/banner.png", "info.txt" };
    const lone_layout = (try findHsmlLayout(&lone)).?;
    try std.testing.expectEqualStrings("", lone_layout.prefix);
    try std.testing.expectEqualStrings("mods/", lone_layout.destination_prefix);
    try std.testing.expect(isHsmlPortFile(lone_layout, "Ragdoll Button/banner.png", &.{}));
    try std.testing.expect(!isHsmlPortFile(lone_layout, "info.txt", &.{}));

    const romfs_mod = [_][]const u8{ "Linkle/romfs/Model/Link.bfres.zs", "Linkle/hsml.txt" };
    try std.testing.expect((try findHsmlLayout(&romfs_mod)) == null);
    // the Switch build of HSML (an exefs module for emulators) goes to the emulator, not the port
    const switch_build = [_][]const u8{ "HSML/exefs/subsdk3", "HSML/exefs/main.npdm" };
    try std.testing.expectEqual(CodeModTarget.switch_emulator, (try findHsmlLayout(&switch_build)).?.target);

    const two_builds = [_][]const u8{ "windows/mfplat.dll", "windows/hsml/hsml.dll", "linux/hsml/libhsml.so" };
    try std.testing.expectError(error.SeveralModVariants, findHsmlLayout(&two_builds));
}

// ------------------------------------------------------------------------------------------------------- tests

fn gameHasFolder(_: void, name: []const u8) bool {
    return std.mem.eql(u8, name, "Model") or std.mem.eql(u8, name, "Pack");
}

test "the romfs is found however the archive was packed" {
    const nested = [_][]const u8{ "Linkle/readme.txt", "Linkle/romfs/Model/Link.bfres.zs", "Linkle/romfs/Mals/USen.sarc.zs" };
    try std.testing.expectEqualStrings("Linkle/romfs/", (try findModRomfsRoot(&nested, {}, gameHasFolder)).prefix);
    const top = [_][]const u8{ "ROMFS/Model/Link.bfres.zs" };
    try std.testing.expectEqualStrings("ROMFS/", (try findModRomfsRoot(&top, {}, gameHasFolder)).prefix);
    const bare = [_][]const u8{ "Model/Link.bfres.zs", "info.txt" };
    try std.testing.expectEqualStrings("", (try findModRomfsRoot(&bare, {}, gameHasFolder)).prefix);
    const bare_in_folder = [_][]const u8{ "HD Link/Model/Link.bfres.zs", "HD Link/info.txt" };
    try std.testing.expectEqualStrings("HD Link/", (try findModRomfsRoot(&bare_in_folder, {}, gameHasFolder)).prefix);
    const variants = [_][]const u8{ "Option A/romfs/Model/a.zs", "Option B/romfs/Model/a.zs" };
    try std.testing.expectError(error.SeveralModVariants, findModRomfsRoot(&variants, {}, gameHasFolder));
    const nothing = [_][]const u8{ "readme.txt", "pictures/shot.png" };
    try std.testing.expectError(error.NoRomfsInArchive, findModRomfsRoot(&nothing, {}, gameHasFolder));
}

test "a chosen file goes where its romfs folder (or the game's folder) says" {
    try std.testing.expectEqualStrings("Model/Link.bfres.zs", romfsPathOfArchiveName("Fierce Deity/romfs/Model/Link.bfres.zs", {}, gameHasFolder).?);
    try std.testing.expectEqualStrings("Model/Link.bfres.zs", romfsPathOfArchiveName("Option A/Model/Link.bfres.zs", {}, gameHasFolder).?);
    try std.testing.expect(romfsPathOfArchiveName("Fierce Deity/readme.txt", {}, gameHasFolder) == null);
    try std.testing.expect(romfsPathOfArchiveName("Mod/romfs/", {}, gameHasFolder) == null);
}

test "names that would leave the mod's folder are refused" {
    try std.testing.expect(isSafeArchivePath("Mod/romfs/Model/a.zs"));
    try std.testing.expect(!isSafeArchivePath("../evil.dll"));
    try std.testing.expect(!isSafeArchivePath("Mod/../../evil.dll"));
    try std.testing.expect(!isSafeArchivePath("/etc/passwd"));
    try std.testing.expect(!isSafeArchivePath("C:/Windows/evil.dll"));
    try std.testing.expect(!isSafeArchivePath("Mod//a"));
}
