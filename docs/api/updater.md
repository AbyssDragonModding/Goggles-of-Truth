# goggles::platform::updater (row 99, src/platform/updater.zig): notes for launcher_flow and the window

Files (one module, `import goggles::platform::updater;`):
`src/platform/updater.c3` (constants, the install lock, releases, installing, the next start),
`updater_release.c3` (std.SemanticVersion and the typed read of GitHub's JSON),
`updater_zip.c3` (std.zip.extract), `updater_fetch_windows.c3` (WinHTTP) and `updater_fetch_unix.c3` (curl): the HTTPS
download that was std.http.Client.

## No `Io`, no allocator for the install
Zig passed `allocator, io` everywhere. Only functions that return allocated data take an `Allocator` here
(`newer_release_from_json`, `find_release_newer_than`, `window_start_command`, `windows_long_path`); the rest use
`@pool`/`tmem` inside. Zig's `error.OutOfMemory` has no counterpart (C3 allocators stop the program).

## Faults (Zig UpdateError and nulls)
`error.NetworkFailed` -> `updater::NETWORK_FAILED`, `BadRelease` -> `BAD_RELEASE`, `InstallFailed` -> `INSTALL_FAILED`.
Zig's `null` "no newer release" is the fault `updater::NO_NEWER_RELEASE` (`newer_release_from_json`,
`find_release_newer_than`). launcher_flow printed `@errorName(err)` ("The update check failed (InstallFailed)."):
`updater::update_fault_zig_name(fault)` gives "NetworkFailed" / "BadRelease" / "InstallFailed" (anything else
"OutOfMemory").

```c3
Release? found = updater::find_release_newer_than(arena, installed_version);
if (catch failure = found)
{
    if (failure == updater::NO_NEWER_RELEASE) { /* up to date */ }
    else if (failure == updater::NETWORK_FAILED) { ... } // BAD_RELEASE, other: update_fault_zig_name(failure)
}
```

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `repository`, `releases_page` | `REPOSITORY`, `RELEASES_PAGE` |
| `staging_folder_name`, `replaced_suffix`, `install_journal_name`, `install_lock_name` | `STAGING_FOLDER_NAME`, `REPLACED_SUFFIX`, `INSTALL_JOURNAL_NAME`, `INSTALL_LOCK_NAME` |
| `kept_user_files`, `isKeptUserFile` | `KEPT_USER_FILES`, `is_kept_user_file` |
| `app_bundle_name`, `launcher_program_name` | `APP_BUNDLE_NAME`, `LAUNCHER_PROGRAM_NAME` |
| `release_has_window`, `window_start_command_waits` | `RELEASE_HAS_WINDOW`, `WINDOW_START_COMMAND_WAITS` |
| `Release{version, page_url, asset_name, asset_url, asset_size}` | `Release` (same fields, `String`s from the allocator; `release.free(allocator)`) |
| `releaseSystemName() ?[]const u8` | `release_system_name() -> String` (**"" = Zig null**) |
| `isNewerVersion(a, b)` | `is_newer_version(a, b)` |
| `newerReleaseFromJson(alloc, json, cur, sys) !?Release` | `newer_release_from_json(alloc, json, cur, sys) -> Release?` |
| `findReleaseNewerThan(alloc, io, cur)` | `find_release_newer_than(alloc, cur)`; `find_release_newer_than_using(alloc, cur, fetcher)` for tests |
| `DownloadProgress{context, report}` | `DownloadProgress{void* context; DownloadByteReporter report}` (`report` null = Zig's `null` progress) |
| `downloadAndInstallWithProgress(alloc, io, release, folder, progress, ctx, dl)` | `download_and_install_with_progress(release, folder, progress, ctx, dl)` (`UpdateLineReporter progress`); `download_and_install_using(..., fetcher)` for tests |
| `windowStartCommand(alloc, folder) !?[]const []const u8` | `window_start_command(alloc, folder) -> String[]` (**empty = Zig null**; free with `free_window_start_command(alloc, cmd)`) |
| `pathIsThere(io, p)` | `path_is_there(p)` |
| `installIsRunning`, `undoInterruptedInstall`, `removeLeftovers` | `install_is_running(folder)`, `undo_interrupted_install(folder)`, `remove_leftovers(folder)` |
| `acquireInstallLock` / `releaseInstallLock` (private in Zig, used by its tests) | `acquire_install_lock(folder) -> InstallLock?`, `release_install_lock(folder, lock)` |
| `windowsLongPath` (private) | `windows_long_path(alloc, path) -> Char16[]?` (any OS; zero after the slice) |
| `std.zip.extract(dir, reader, .{})` | `extract_zip(folder, bytes)` (fault `ZIP_NOT_UNPACKED`) |
| `std.SemanticVersion.parse` / `.order` | `parse_semantic_version(text) -> SemanticVersion?` / `compare_semantic_versions(a, b) -> int` (-1/0/1) |

`ReleaseFetcher = fn void?(String url, String accept, DownloadedBytesSink sink, void* ctx)` is the download;
`fetch_from_internet` is the real one. Tests pass fakes so nothing touches the network.

## Differences from Zig
- **HTTPS**: C3's standard library has no TLS. Windows uses WinHTTP, Linux and macOS run `curl` (`--silent --location
  --max-redirs 3 --noproxy * --user-agent ... --header "Accept: ..." --write-out %{http_code}`). Same request
  (GET, User-Agent `Goggles-of-Truth-Randomizer/0.8.9`, the Accept header, no proxy, up to 3 redirects), the body
  is read whole, then the final status must be 200, as Zig's fetch. A Linux without curl fails the check with
  NETWORK_FAILED (Zig needed nothing). Zig also asked for gzip and decompressed it; the body bytes are the same.
- Download progress is reported per piece received (WinHTTP: up to 64 KB, curl: its pipe reads), where Zig reported
  each 16 KB of its buffer. Totals and the final report are the same.
- A write into the ZIP file failing during the download is NETWORK_FAILED, closing it INSTALL_FAILED (Zig: the same,
  except that its last ~80 KB still in buffers failed as INSTALL_FAILED at the flush).
- The ZIP is read into memory, then unpacked by a port of std.zip (same checks, same order). The deflate stream is
  inflated by goggles::formats::flate as a whole: a stream corrupt *after* the entry's bytes, or missing its final
  block after them, fails here where Zig (which stopped reading at the entry's size) may have unpacked it. The central
  directory's running offset is added in 64 bits (Zig added the three name/extra/comment lengths in u16, which
  traps or wraps past 65535).
- GitHub's JSON is read with the program's Zig-compatible reader (`longshot::parse_json`), then typed as Zig's
  parseFromSliceLeaky did (strings or byte arrays for texts, bools, numbers or numeric strings for sizes, unknown
  fields skipped). Differences: a repeated *unknown* field name anywhere is refused (Zig skipped unknown values
  unchecked); a size written as a string is read as an integer (Zig's parseInt: sign, '_') or as a plain decimal
  float, not Zig parseFloat's hex, "inf"/"nan" or '_' forms (refused here, and only "0x..." forms could be whole);
  float sizes are checked in double precision (Zig: f128), which only matters for values that round near 2^64 or
  below 1e-308.
- `windows_long_path` takes UTF-8; Zig took WTF-8, so an unpaired surrogate encoded in the path fails here.
- The lock is LockFileEx on byte 0 (Windows) and flock (Linux, macOS), as Zig's NtLockFile / flock.
- `folder_write_access` and friends are in goggles::platform::elevation (docs/api/elevation.md).

## Parity
- `test/platform/updater_test.c3`: Zig's five tests; then against `updater_zig_values.c3`, printed by the Zig
  reference on Windows (harness `updater-parity-harness.zig` and `updater-zip-corpus.py` in the session notes):
  63 version pairs, 61 GitHub answers (sizes in 35 spellings), 13 long paths, 16 kept-file names, 45 ZIPs
  (stored, deflated, comments, ZIP64 local and end records, data descriptors, 25 broken ones): all identical.
  Plus whole installs from fake downloads (success, rollback, size mismatch, lock held, wrong folder).

## Gotchas
- The fetcher, the line reporter and the byte reporter are called inside the updater's own `@pool`: anything they
  keep must not be in `tmem`.
- `window_start_command` allocates even "open"; free the whole list with `free_window_start_command`.
