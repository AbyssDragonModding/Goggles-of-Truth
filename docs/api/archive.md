# goggles::core::mod_manager::archive (row 12, src/core/mod_manager/archive.zig): notes for install_tree, manager

File: `src/core/mod_manager/archive.c3`. `import goggles::core::mod_manager::archive;`
Tests: `test/core/mod_manager/archive_test.c3` (the 5 Zig tests, plus zip round trips and the thread helper).

## Faults
Zig `ArchiveError` -> this module's `UNSUPPORTED_ARCHIVE`, `ARCHIVE_DAMAGED`, `NO_ROMFS_IN_ARCHIVE`,
`SEVERAL_MOD_VARIANTS`, `UNSAFE_ARCHIVE_PATH` (the names error_messages.c3 already maps), plus fs's `NOT_FOUND`,
`ACCESS_DENIED`, `ALREADY_EXISTS`, `IO_FAILED`, `OUT_OF_MEMORY`. Zig's `null` results became faults:
`NOT_A_GAME_FILE` (romfsPathOfArchiveName), `NOT_AN_HSML_PACKAGE` (findHsmlLayout), `UNSUPPORTED_ARCHIVE`
(ArchiveFormat.ofPath).

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `ArchiveFormat{zip, rar}`, `.ofPath(p) ?ArchiveFormat` | `ArchiveFormat{ZIP, RAR}`, `archive_format_of_path(p) -> ArchiveFormat?` (UNSUPPORTED_ARCHIVE for null) |
| `ArchiveFile{name, entry: std.zip.Iterator.Entry}` | `ArchiveFile{String name; ZipEntry entry}` (`ZipEntry` has std.zip's fields; `flags` and `compression_method` are plain `ushort`) |
| `listZipFiles(a, io, path)` | `list_zip_files(Allocator, String path) -> ArchiveFile[]?` |
| `freeArchiveFiles(a, files)` | `free_archive_files(Allocator, ArchiveFile[])` |
| `isSafeArchivePath` | `is_safe_archive_path` |
| `RomfsRoot{prefix}` | `RomfsRoot{String prefix}` |
| `findModRomfsRoot(names, context, comptime isGameFolder)` | `find_mod_romfs_root(String[] names, void* context, GameFolderCheck) -> RomfsRoot?` |
| `romfsPathOfArchiveName(name, context, isGameFolder) ?[]const u8` | `romfs_path_of_archive_name(...) -> String?` (NOT_A_GAME_FILE for null) |
| the `isGameFolder` function | `alias GameFolderCheck = fn bool(void* context, String folder_name)`; pass `null` for Zig's `{}` |
| `ExtractionSummary{relative_paths, total_bytes}` | same fields; `summary.free(allocator)` frees the paths and the array |
| `ExtractionItem{file: *const ArchiveFile, relative_path}` | `ExtractionItem{ArchiveFile* file; String relative_path}` |
| `extractZipFilesUnder(gpa, io, path, files, root, dest)` | `extract_zip_files_under(Allocator, String path, ArchiveFile[], RomfsRoot, String dest) -> ExtractionSummary?` |
| `extractZipItems(gpa, io, path, items, dest)` | `extract_zip_items(Allocator, String path, ExtractionItem[], String dest) -> ExtractionSummary?` |
| `runOnWorkerThreads(gpa, context, comptime work, job_count)` | `run_on_worker_threads(Allocator, void* context, WorkerFunction work, usz job_count)`, `alias WorkerFunction = fn void(void* context)` |
| `HsmlLayout{prefix, destination_prefix, target = .pc_port}` | `HsmlLayout{String prefix; String destination_prefix; CodeModTarget target}` (no field default: always give `target`) |
| `CodeModTarget{pc_port, switch_emulator}` | `CodeModTarget{PC_PORT, SWITCH_EMULATOR}` |
| `isSwitchModulePath` / `findHsmlLayout` / `isHsmlPortFile` | `is_switch_module_path` / `find_hsml_layout -> HsmlLayout?` / `is_hsml_port_file` |
| `switchModuleFolders(a, layout, names) ![]const []const u8` | `switch_module_folders(Allocator, HsmlLayout, String[]) -> String[]` (free the array with `alloc::free(a, folders.ptr)`; names point into `names`) |

`run_on_worker_threads` (manager.zig's diff and deploy pools use it): the threads it starts have scratch memory
(`@pool_init`), the calling thread works too and needs its own. `allocator` must be thread-safe (`mem`).
`extract_*` likewise: their allocator is used from one thread only, but pass a thread-safe one as Zig asked.

## The .zip reader
Zig used std.zip; C3 has no zip reader that behaves the same, so `archive.c3` holds a port of Zig 0.17.1's
std.zip parts archive.zig used (EndRecord.findFile, Iterator.init/next with zip64, Entry.getFilename with
allow_backslashes, Entry.extractTo): the same checks in the same order, every std.zip error -> ARCHIVE_DAMAGED and
ZipBadFilename -> UNSAFE_ARCHIVE_PATH as archive.zig mapped them. As in Zig: the name buffer is `max_path_bytes`
(Windows 98302, Linux 4096, macOS 1024: a longer name is ARCHIVE_DAMAGED), an unsupported compression method fails
the listing (even on a folder entry), CRCs are not checked, the read is not limited to `compressed_size`, a deflate
stream is read only until `uncompressed_size` bytes are out (more is ignored, fewer is ARCHIVE_DAMAGED).
The deflate data is inflated as it is read, straight into the output file (a table-driven inflater accepting what
formats/flate.c3's does, which matches Zig's Decompress), so a large file never sits in memory.

Parity check (harnesses in the shared notes folder: `archive-parity-*`): 483 archives made by Python (every zlib level
and strategy, window sizes 2^9..2^15, stored, data descriptors, zip64 forced, comments up to 65535 bytes with a fake
end record inside, unsafe names, bzip2/lzma, encrypted, every local/central header mismatch, truncations and ~350
byte-mutated archives and deflate streams) and 600 random name sets through every layout function: the Zig and C3
transcripts (listing with every entry field, extraction result, relative paths, total bytes, all layout results) are
identical, and so is every unpacked file of every extraction that succeeded.

## Differences from Zig
- Zig's `listZipFiles` frees its list twice when it fails after its first file (the `defer files.deinit` runs before
  the `errdefer freeArchiveFiles(.., files.items)`): a crash in Debug/ReleaseSafe, a double free in ReleaseFast.
  C3 returns the fault and frees once. Worth fixing in the Zig repo too.
- A file whose entry fails partway through: Zig and C3 may leave different partial bytes in it (C3 had written the
  64 KB chunks before the failure where Zig left it empty). The extraction fails the same way either way.
- Iterator.next added the record length as u16 (wraps in ReleaseFast for a name + extra + comment over 65489 bytes,
  traps in Debug): C3 wraps, as the release build did.
- C3's file `size()` uses ftell, 32-bit in its Windows libc binding: the archive's size is taken from the file system
  instead (`fs::file_size`), so archives over 2 GB work.
- Out-of-memory for the thread handles still falls back to this thread alone (`alloc_array_try`); other allocations
  panic as everywhere in the C3 port.
