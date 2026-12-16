# goggles::core::fs (row 9, src/core/fs.zig): notes for archive, diff_index, gamefiles, vanilla_cache, manifest, Env, longshot, saves, ...

Files: `src/core/fs.c3` (file operations), `src/core/fs_paths.c3` (path text rules, same module),
`src/platform/native_files.c3` (`goggles::platform::native_files`: the Windows/POSIX system calls). `import goggles::core::fs;`

## No `Fs` value any more
Zig passed `fs: fsmod.Fs` (holding std.Io) everywhere. C3 needs no I/O handle and has no zero-size structs, so every
method is a plain function: `env.fs.readAll(a, p)` / `fs.isDir(p)` -> `fs::read_all(a, p)` / `fs::is_dir(p)`.
Drop `fs: Fs` parameters and the `Env.fs` field when translating callers.

## Faults (Zig FsError -> C3 excuses, same names error_messages.c3 already explains)
`error.NotFound` -> `fs::NOT_FOUND`, `AccessDenied` -> `fs::ACCESS_DENIED`, `AlreadyExists` -> `fs::ALREADY_EXISTS`,
`IoFailed` -> `fs::IO_FAILED`, `OutOfMemory` -> `fs::OUT_OF_MEMORY`. Every fallible fs function returns only these.
`try fs.x(...)` -> `fs::x(...)!`; `fs.x(...) catch |e| switch (e)` -> `if (catch e = fs::x(...)) { switch (e) { case fs::NOT_FOUND: ... } }`.

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `Kind` {file, directory, other, missing} | `PathKind` {FILE, DIRECTORY, OTHER, MISSING} |
| `FileStamp{mtime: i96, size: u64}`, `.eql` | `FileStamp{int128 modified_nanoseconds; ulong size}`, `.equals` |
| `kindOf/isFile/isDir/exists/isLink` | `kind_of/is_file/is_dir/exists/is_link` (bool, never fail) |
| `mtime(p) ?i96` | `modified_time(p) -> int128?` (Zig null = a fault here: `fs::modified_time(p) ?? 0`) |
| `fileStamp(p) ?FileStamp` | `file_stamp(p) -> FileStamp?` (`if (try stamp = fs::file_stamp(p))`) |
| `fileSize(p) ?u64` | `file_size(p) -> ulong?` |
| `touch` | `touch(p) -> void?` |
| `readAll(alloc, p) ![]u8` | `read_all(alloc, p) -> char[]?` (free with `alloc::free(alloc, data.ptr)` / `mem::free`) |
| `readStart(p, buf) ![]u8` | `read_start(p, char[] buf) -> char[]?` (slice of buf) |
| `writeAll(p, data)` | `write_all(p, data)` |
| `writeExecutable(p, data)` | `write_executable(p, data)` |
| `writeAtomic(alloc, p, data)` | `write_atomic(p, data)` (**no allocator**: temp name is scratch memory) |
| `writeAtomicThrough(alloc, p, data, suffix)` | `write_atomic_through(p, data, suffix)` (**no allocator**) |
| `makePath` | `make_path` |
| `rename(old, new)` | `rename(old, new)` (replaces a file at `new` on Windows too) |
| `deleteFile` / `deleteTree` | `delete_file` / `delete_tree` (missing path = success; links deleted, never followed) |
| `copyFile(src, dst)` | `copy_file(src, dst)` (temp file `dst.copy.tmp` + rename, like Zig's atomic copy) |
| `copyTree(alloc, src, dst)` | `copy_tree(src, dst)` (**no allocator**) |
| `listDir(alloc, p) ![][]u8` | `list_dir(alloc, p) -> String[]?` (each name + the array from `alloc`) |
| `listDirSorted` | `list_dir_sorted(alloc, p)` |
| `freeNames(alloc, names)` | `fs::free_names(alloc, names)` |
| `sortNames(names)` | `fs::sort_names(names)` (byte order, = std.mem.order) |
| `absolute(alloc, p)` | `absolute(alloc, p) -> String?` |
| `fsmod.join(alloc, &.{a, b, c})` | `fs::join(alloc, a, b, c)` (variadic; a slice: `fs::join(alloc, ...parts)`); returns `String`, cannot fail |
| `fsmod.dirname(p)` / `basename(p)` | `fs::dirname(p)` / `fs::basename(p)` (views into p; dirname "" when none) |
| `fsmod.samePath(a, b)` | `fs::same_path(a, b)` |
| `fsmod.isInside(outer, inner)` | `fs::is_inside(outer, inner)` |
| std.fs.path.resolve (Zig) | `fs::resolve_for(fs::NATIVE_PATH_STYLE, alloc, String[] paths)` |

Extra, for tests or other modules: `PathStyle {WINDOWS, POSIX}`, `fs::NATIVE_PATH_STYLE`, `join_for/dirname_for/
basename_for/resolve_for(style, ...)` (check Windows rules on any OS), `windows_path_kind`, `parse_windows_path`,
`is_separator_for`, `separator_for`. `native_files::FILES_HAVE_EXECUTE_BIT` (= Zig Permissions.has_executable_bit).

## Parity notes
- join/dirname/basename/resolve are ports of Zig 0.17 std.fs.path; test/core/fs_paths_test.c3 runs all 216 of
  std's own join/dirname/basename/resolve cases for both styles, all passing.
- Only difference known: Zig compared drive letters with full Unicode case folding in resolve; C3 folds ASCII only
  (non-ASCII drive letters must match exactly). Windows paths longer than MAX_PATH (260) are not given the `\\?\`
  prefix Zig used internally; long paths fail unless Windows long-path support is on.
- Windows stat uses CreateFileW + GetFileInformationByHandle (nanosecond write time, works on locked files);
  is_link = reparse tag SYMLINK or MOUNT_POINT (junction), so OneDrive placeholders are files, not links.
- Errors with no Zig counterpart in the list map to IO_FAILED, as Zig's mapError did. A folder opened as a file gives
  IO_FAILED on both systems (Zig: IsDir), a file listed as a folder gives NOT_FOUND (Zig: NotDir).

## Gotchas found
- `@test` on the module line marks every function a test, and test functions can't take parameters: put `@test` on
  each test function instead when a test file needs helpers (see test/core/fs_test.c3).
- Top-level `@if(env::WIN32)` is deprecated in 0.8.6: use `@feat(WIN32)` / `@feat(!WIN32)`.
- `Mode_t` is ambiguous (libc and std::os::posix): write `posix::Mode_t`.
- Concurrent `c3c build` from several sessions collides on build/obj: use `c3c build --obj-out <scratch>` and
  `c3c test --obj-out <scratch>`.
- A stray `llvm/` folder (from another session's run, not this one) sits untracked in the repo root.
