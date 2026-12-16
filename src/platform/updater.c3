// Updates from GitHub (Zig src/platform/updater.zig): the launcher (launcher_flow) asks GitHub for the newest release
// of the randomizer, and when it is newer than this one, downloads the ZIP made for this system, unpacks it into the
// program's folder and starts the new window. (Up to 0.8.1 the window had its own Updates card; since 0.8.2 only the
// launcher updates. The window still calls `remove_leftovers` when it opens.)
//
// The releases (.github/workflows/build.yml) are named after the version (tag "0.8.0"), with one ZIP per system:
// Goggles-of-Truth-<version>-<system>.zip, holding one folder Goggles-of-Truth-<version>-<system>/ with the window,
// the command-line tool, the Raven library and the documents (on macOS: the .app and the command-line tool).
//
// Installing, with the program still running:
//   1. the ZIP is downloaded and unpacked into <program folder>/.update (its size is checked against GitHub's)
//   2. the names the release will replace are written to <program folder>/.update-journal (written to a .tmp file
//      first, then renamed, so it is either whole or missing)
//   3. each file and folder of the release takes the place of the one in the program folder; the one there is
//      renamed to <name>.old-update first (a running program and its loaded library can be renamed on every system,
//      not replaced or deleted on Windows). If a step fails, every name is put back.
//   4. the programs get their execute permission back (ZIP unpacking doesn't keep it) on Linux and macOS
//   5. the journal is deleted: the update is complete
//   6. the new program starts; the old one closes. The next start deletes the .old-update files and .update.
// If the computer stops between 2 and 5 (power cut, the program killed), the journal is still there at the next
// start: `undo_interrupted_install` puts every <name>.old-update back, so the old version is whole again.
// What the player made (user_settings.toml, custom_presets.toml, cache, save_backups, crash_logs, error_log.txt,
// logs, seeds) is never in a release; a release entry with one of those names is skipped anyway (KEPT_USER_FILES).
//
// AGENTS.md: OS-specific choices (which ZIP, which files are programs, how files are moved, locked and downloaded)
// are kept here, in a platform module. The other files of this module: updater_zip.c3 (unpacking the ZIP, Zig's
// std.zip), updater_fetch_windows.c3 and updater_fetch_unix.c3 (the HTTPS download, Zig's std.http.Client).
//
// Zig's `error.OutOfMemory` has no counterpart: C3's allocators stop the program when memory runs out.
module goggles::platform::updater;
import std::io, std::os, std::collections::list, libc;
import goggles::version, goggles::platform::host, goggles::platform::native_files, goggles::platform::longshot;
import goggles::core::fs;

const String REPOSITORY = "AbyssDragonModding/Goggles-of-Truth";
const String RELEASES_PAGE = "https://github.com/" +++ REPOSITORY +++ "/releases";
const String LATEST_RELEASE_API @local = "https://api.github.com/repos/" +++ REPOSITORY +++ "/releases/latest";
<* GitHub's API wants a User-Agent: the program's name, nothing about the player *>
const String USER_AGENT = "Goggles-of-Truth-Randomizer/" +++ version::RELEASE_VERSION;
<* Every download URL of a release starts with this (anything else in GitHub's answer is refused) *>
const String RELEASE_DOWNLOAD_PREFIX @local = "https://github.com/" +++ REPOSITORY +++ "/";

<* the folder the release is downloaded and unpacked into, inside the program folder *>
const String STAGING_FOLDER_NAME = ".update";
<* what a replaced file or folder is renamed to until the next start deletes it *>
const String REPLACED_SUFFIX = ".old-update";
<* the list of names an install is replacing, in the program folder while it runs (see the top of the file) *>
const String INSTALL_JOURNAL_NAME = ".update-journal";
const String INSTALL_JOURNAL_TEMPORARY_NAME @local = INSTALL_JOURNAL_NAME +++ ".tmp";
<*
 locked for as long as an install runs, so another program starting meanwhile (the window opened by hand while the
 launcher installs) neither undoes nor cleans up that install. The system drops the lock if the installing program
 dies, so a lock never outlives it.
*>
const String INSTALL_LOCK_NAME = ".update-lock";
<* Zig: readFileAlloc(.limited(1024 * 1024)): a journal this big or bigger is not read *>
const ulong INSTALL_JOURNAL_SIZE_LIMIT @local = 1024 * 1024;

<* build.zig's app_name: the macOS app bundle. Zig: `app_bundle_name`. *>
const String APP_BUNDLE_NAME = version::RANDOMIZER_NAME +++ ".app";
<* The launcher's program file (build.zig), without .exe. Zig: `launcher_program_name`. *>
const String LAUNCHER_PROGRAM_NAME = "goggles_launcher";

// Zig: UpdateError (OutOfMemory aside, see the top of the file).
excuse
{
	// no connection, GitHub didn't answer, or answered with an error. Zig: error.NetworkFailed
	NETWORK_FAILED,
	// GitHub's answer or the ZIP wasn't what a release looks like. Zig: error.BadRelease
	BAD_RELEASE,
	// the files couldn't be written or moved (everything was put back). Zig: error.InstallFailed
	INSTALL_FAILED,
	// Zig's null from newerReleaseFromJson / findReleaseNewerThan: no newer release with this system's ZIP
	NO_NEWER_RELEASE,
}

<*
 The Zig error name of an update fault ("NetworkFailed", "BadRelease", "InstallFailed"), for messages that print it
 (launcher_flow: "The update check failed (InstallFailed)."). Anything else: "OutOfMemory", the only other Zig error.
*>
fn String update_fault_zig_name(fault failure)
{
	switch (failure)
	{
		case NETWORK_FAILED: return "NetworkFailed";
		case BAD_RELEASE: return "BadRelease";
		case INSTALL_FAILED: return "InstallFailed";
		default: return "OutOfMemory";
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// The install lock
// ---------------------------------------------------------------------------------------------------------------------

<* An open, locked .update-lock file (Zig: the Io.File acquireInstallLock returns). *>
struct InstallLock
{
	void* windows_handle @feat(WIN32);
	CInt file_descriptor @feat(!WIN32);
}

const uint WIN32_GENERIC_READ @local @feat(WIN32) = 0x8000_0000;
const uint WIN32_GENERIC_WRITE @local @feat(WIN32) = 0x4000_0000;
const uint WIN32_SHARE_READ_WRITE_DELETE @local @feat(WIN32) = 0x1 | 0x2 | 0x4;
const uint WIN32_OPEN_EXISTING @local @feat(WIN32) = 3;
const uint WIN32_OPEN_ALWAYS @local @feat(WIN32) = 4;
const uint WIN32_FILE_ATTRIBUTE_NORMAL @local @feat(WIN32) = 0x80;
const uint WIN32_LOCKFILE_FAIL_IMMEDIATELY @local @feat(WIN32) = 0x1;
const uint WIN32_LOCKFILE_EXCLUSIVE_LOCK @local @feat(WIN32) = 0x2;
// ERROR_LOCK_VIOLATION: another handle holds the lock (Zig: STATUS_LOCK_NOT_GRANTED)
const uint WIN32_ERROR_LOCK_VIOLATION @local @feat(WIN32) = 33;
// MOVEFILE_WRITE_THROUGH: return once the move is on the disk (the install journal counts on it)
const uint WIN32_MOVEFILE_WRITE_THROUGH @local @feat(WIN32) = 0x8;

<* OVERLAPPED (minwinbase.h): only its offset is used, to lock byte 0 of the file as Zig did. *>
struct Win32Overlapped @local @feat(WIN32)
{
	usz internal;
	usz internal_high;
	uint offset;
	uint offset_high;
	void* event;
}

extern fn void* win32_create_file_for_lock(WString path, uint desired_access, uint share_mode, void* security_attributes,
	uint creation_disposition, uint flags_and_attributes, void* template_file) @cname("CreateFileW") @local @feat(WIN32);
extern fn CInt win32_lock_file_ex(void* file, uint flags, uint reserved, uint bytes_low, uint bytes_high,
	Win32Overlapped* overlapped) @cname("LockFileEx") @local @feat(WIN32);
extern fn CInt win32_unlock_file_ex(void* file, uint reserved, uint bytes_low, uint bytes_high,
	Win32Overlapped* overlapped) @cname("UnlockFileEx") @local @feat(WIN32);
extern fn CInt win32_close_lock_handle(void* handle) @cname("CloseHandle") @local @feat(WIN32);
extern fn uint win32_last_error() @cname("GetLastError") @local @feat(WIN32);
extern fn CInt win32_move_file_with_flags(WString existing, WString new_name, uint flags) @cname("MoveFileExW") @local
	@feat(WIN32);

const CInt POSIX_LOCK_EXCLUSIVE @local @feat(!WIN32) = 2;
const CInt POSIX_LOCK_NON_BLOCKING @local @feat(!WIN32) = 4;
const CInt POSIX_LOCK_UNLOCK @local @feat(!WIN32) = 8;
const CInt POSIX_OPEN_CLOSE_ON_EXEC @local @feat(!WIN32) = env::LINUX ? 0x80000 : 0x100_0000;
extern fn CInt posix_open_file(ZString path, CInt flags, ...) @cname("open") @local @feat(!WIN32);
extern fn CInt posix_flock(CInt file_descriptor, CInt operation) @cname("flock") @local @feat(!WIN32);

<* How taking the lock went (Zig: tryLock's true, false, and its errors). *>
enum LockAttempt @local
{
	LOCKED,
	HELD_ELSEWHERE,
	// a file system without locks (Zig: error.FileLocksUnsupported)
	UNSUPPORTED,
	FAILED,
}

<*
 Opens the lock file: created when missing (`create`, Zig's createFile(.truncate = false), write access) or only an
 existing one (Zig's openFile(.mode = .read_write)).
*>
fn InstallLock? open_lock_file(String path, bool create) @local => @pool()
{
	$if env::WIN32:
		uint access = create ? WIN32_GENERIC_WRITE : WIN32_GENERIC_READ | WIN32_GENERIC_WRITE;
		void* handle = win32_create_file_for_lock(path.to_temp_wstring()!, access, WIN32_SHARE_READ_WRITE_DELETE, null,
			create ? WIN32_OPEN_ALWAYS : WIN32_OPEN_EXISTING, WIN32_FILE_ATTRIBUTE_NORMAL, null);
		if (handle == win32::INVALID_HANDLE_VALUE) return INSTALL_FAILED~;
		return { .windows_handle = handle };
	$else
		CInt flags = (create ? libc::O_WRONLY | libc::O_CREAT : libc::O_RDWR) | POSIX_OPEN_CLOSE_ON_EXEC;
		CInt file_descriptor = posix_open_file(path.zstr_tcopy(), flags, (CInt)0o666);
		if (file_descriptor < 0) return INSTALL_FAILED~;
		return { .file_descriptor = file_descriptor };
	$endif
}

<* Takes the exclusive lock on byte 0 (Windows) or the whole file (flock), without waiting. Zig: tryLock(.exclusive). *>
fn LockAttempt InstallLock.try_lock(&self)
{
	$if env::WIN32:
		Win32Overlapped at_start;
		if (win32_lock_file_ex(self.windows_handle, WIN32_LOCKFILE_EXCLUSIVE_LOCK | WIN32_LOCKFILE_FAIL_IMMEDIATELY, 0, 1, 0,
			&at_start)) return LOCKED;
		return win32_last_error() == WIN32_ERROR_LOCK_VIOLATION ? HELD_ELSEWHERE : FAILED;
	$else
		while (true)
		{
			if (posix_flock(self.file_descriptor, POSIX_LOCK_EXCLUSIVE | POSIX_LOCK_NON_BLOCKING) == 0) return LOCKED;
			switch (libc::errno())
			{
				case EINTR: continue;
				// EWOULDBLOCK is EAGAIN on Linux and macOS
				case EAGAIN: return HELD_ELSEWHERE;
				case EOPNOTSUPP: return UNSUPPORTED;
				default: return FAILED;
			}
		}
	$endif
}

fn void InstallLock.unlock(&self)
{
	$if env::WIN32:
		Win32Overlapped at_start;
		win32_unlock_file_ex(self.windows_handle, 0, 1, 0, &at_start);
	$else
		posix_flock(self.file_descriptor, POSIX_LOCK_UNLOCK);
	$endif
}

fn void InstallLock.close(&self)
{
	$if env::WIN32:
		win32_close_lock_handle(self.windows_handle);
	$else
		libc::close(self.file_descriptor);
	$endif
}

<*
 Takes the install lock: INSTALL_FAILED when another program is installing an update right now.
 Zig: `acquireInstallLock`.
*>
fn InstallLock? acquire_install_lock(String app_folder) => @pool()
{
	InstallLock lock = open_lock_file(fs::join(tmem, app_folder, INSTALL_LOCK_NAME), true)!;
	switch (lock.try_lock())
	{
		case LOCKED:
			return lock;
		// a file system without locks: install without one (nothing else can tell either)
		case UNSUPPORTED:
			return lock;
		case HELD_ELSEWHERE:
		case FAILED:
			lock.close();
			return INSTALL_FAILED~;
	}
}

<* Drops the install lock and deletes its file. Zig: `releaseInstallLock`. *>
fn void release_install_lock(String app_folder, InstallLock lock) => @pool()
{
	lock.unlock();
	lock.close();
	(void)fs::delete_file(fs::join(tmem, app_folder, INSTALL_LOCK_NAME));
}

<* Whether another program is installing an update into `app_folder` right now (holds the install lock). *>
fn bool install_is_running(String app_folder) => @pool()
{
	// no lock file: no install. One that can't be opened (a folder this program can't write): this program couldn't
	// clean up there either, so it doesn't matter.
	InstallLock? lock = open_lock_file(fs::join(tmem, app_folder, INSTALL_LOCK_NAME), false);
	if (catch lock) return false;
	defer lock.close();
	switch (lock.try_lock())
	{
		case LOCKED:
			lock.unlock();
			return false;
		case HELD_ELSEWHERE:
			return true;
		case UNSUPPORTED:
		case FAILED:
			return false;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// What the player made
// ---------------------------------------------------------------------------------------------------------------------

<* What the player made, in the program folder: never replaced by an update, even if a release held the name. *>
const String[] KEPT_USER_FILES = {
	"user_settings.toml",
	"custom_presets.toml",
	"cache",
	"save_backups",
	"crash_logs",
	"error_log.txt",
	"logs",
};

<* True when `name` (an entry of the program folder) is something the player made (KEPT_USER_FILES). *>
fn bool is_kept_user_file(String name)
{
	foreach (kept : KEPT_USER_FILES)
	{
		$if host::FILE_NAMES_IGNORE_CASE:
			if (ascii_equal_ignoring_case(name, kept)) return true;
		$else
			if (name == kept) return true;
		$endif
	}
	return false;
}

<* Zig's std.ascii.eqlIgnoreCase: same length, and the same bytes with A-Z folded to a-z. *>
fn bool ascii_equal_ignoring_case(String first, String second) @local
{
	if (first.len != second.len) return false;
	foreach (index, character : first)
	{
		if (ascii_lower(character) != ascii_lower(second[index])) return false;
	}
	return true;
}

fn char ascii_lower(char character) @local @inline
	=> character >= 'A' && character <= 'Z' ? character + ('a' - 'A') : character;

// ---------------------------------------------------------------------------------------------------------------------
// Releases
// ---------------------------------------------------------------------------------------------------------------------

<*
 A release newer than this program, with the ZIP for this system. Every text is allocated with the allocator given
 to `newer_release_from_json` / `find_release_newer_than`: free it with `free`.
*>
struct Release
{
	String version;
	// the release's page on GitHub (its notes)
	String page_url;
	String asset_name;
	String asset_url;
	ulong asset_size;
}

fn void Release.free(&self, Allocator allocator)
{
	self.version.free(allocator);
	self.page_url.free(allocator);
	self.asset_name.free(allocator);
	self.asset_url.free(allocator);
	*self = {};
}

<* Zig's `releaseSystemName() orelse ...`: the name of this system's ZIP, or "" for a system that has no release. *>
const String RELEASE_SYSTEM_NAME @local = system_name_for_release(env::OS_TYPE, env::ARCH_TYPE);

<*
 The name the release workflow gives a system's ZIP (the part after the version), or "" (Zig: null) for a system
 that has no release. The ARM builds of Windows and Linux are command-line only ("-cli"): the window is never built
 there, so only the launcher asks for those.
*>
macro String system_name_for_release(OsType $os, ArchType $arch) @local @const
{
	$switch $os:
		$case WIN32:
			$switch $arch:
				$case X86_64: return "windows-x64";
				$case AARCH64: return "windows-arm64-cli";
				$default: return "";
			$endswitch
		$case LINUX:
			$switch $arch:
				$case X86_64: return "linux-x64";
				$case AARCH64: return "linux-arm64-cli";
				$default: return "";
			$endswitch
		$case MACOS:
			$switch $arch:
				$case X86_64: return "macos-x64";
				$case AARCH64: return "macos-arm64";
				$default: return "";
			$endswitch
		$default:
			return "";
	$endswitch
}

<* This system's ZIP name (see `system_name_for_release`), or "" (Zig: null) when it has no release. *>
fn String release_system_name() => RELEASE_SYSTEM_NAME;

<* Whether the release for this system has the window (the ARM builds of Windows and Linux are command-line only). *>
const bool RELEASE_HAS_WINDOW = (env::OS_TYPE == WIN32 || env::OS_TYPE == LINUX) ? env::ARCH_TYPE == X86_64
	: (env::OS_TYPE == MACOS ? (env::ARCH_TYPE == X86_64 || env::ARCH_TYPE == AARCH64) : false);

<*
 True when release `candidate` ("0.8.1", or "v0.8.1") is newer than `current`. A tag that isn't a version is never
 newer. Zig: std.SemanticVersion.parse and .order (updater_release.c3).
*>
fn bool is_newer_version(String candidate, String current)
{
	String trimmed = candidate.starts_with("v") ? candidate[1..] : candidate;
	SemanticVersion? new_version = parse_semantic_version(trimmed);
	if (catch new_version) return false;
	SemanticVersion? old_version = parse_semantic_version(current);
	if (catch old_version) return false;
	return compare_semantic_versions(new_version, old_version) > 0;
}

<*
 The release GitHub's "latest release" answer (`json`) describes, if it is newer than `current_version` and has the
 ZIP for `system_name`; NO_NEWER_RELEASE (Zig: null) otherwise. BAD_RELEASE when the answer isn't such JSON, or the
 ZIP's address isn't on this repository's GitHub page.
 Zig: std.json.parseFromSliceLeaky(GitHubRelease, .ignore_unknown_fields = true) (updater_release.c3).
*>
fn Release? newer_release_from_json(Allocator allocator, String json, String current_version, String system_name) => @pool()
{
	GitHubRelease parsed = parse_github_release(json)!;
	if (parsed.draft || parsed.prerelease) return NO_NEWER_RELEASE~;
	if (!is_newer_version(parsed.tag_name, current_version)) return NO_NEWER_RELEASE~;
	String release_version = parsed.tag_name.starts_with("v") ? parsed.tag_name[1..] : parsed.tag_name;
	String wanted = string::tformat("Goggles-of-Truth-%s-%s.zip", release_version, system_name);
	foreach (asset : parsed.assets)
	{
		if (asset.name != wanted) continue;
		if (!asset.browser_download_url.starts_with(RELEASE_DOWNLOAD_PREFIX)) return BAD_RELEASE~;
		return {
			.version = release_version.copy(allocator),
			.page_url = (parsed.html_url.len > 0 ? parsed.html_url : RELEASES_PAGE).copy(allocator),
			.asset_name = asset.name.copy(allocator),
			.asset_url = asset.browser_download_url.copy(allocator),
			.asset_size = asset.size,
		};
	}
	return NO_NEWER_RELEASE~;
}

// ---------------------------------------------------------------------------------------------------------------------
// Downloads
// ---------------------------------------------------------------------------------------------------------------------

<* Gets the bytes of a download as they arrive; a fault stops the download (it fails as NETWORK_FAILED). *>
alias DownloadedBytesSink = fn void?(void* context, char[] bytes);

<*
 Downloads `url` (GET, with `accept` as its Accept header and USER_AGENT), giving the body to `sink` as it arrives.
 NETWORK_FAILED when the download fails or GitHub's final answer (after up to 3 redirects) isn't "200 OK".
 Zig: `fetch` (std.http.Client.fetch). `fetch_from_internet` (updater_fetch_*.c3) is the real one; tests pass fakes.
*>
alias ReleaseFetcher = fn void?(String url, String accept, DownloadedBytesSink sink, void* sink_context);

fn void? append_to_download_text(void* context, char[] bytes) @local
{
	((DString*)context).append_bytes(bytes);
}

<*
 Asks GitHub for the newest release: the one to install, or NO_NEWER_RELEASE (Zig: null) when `current_version` is
 the newest (or no ZIP is made for this system). Takes a few seconds; run it away from the window's thread.
*>
fn Release? find_release_newer_than(Allocator allocator, String current_version)
	=> find_release_newer_than_using(allocator, current_version, &fetch_from_internet);

<* `find_release_newer_than` with the download done by `fetcher` (tests: a fake that never touches the network). *>
fn Release? find_release_newer_than_using(Allocator allocator, String current_version, ReleaseFetcher fetcher) => @pool()
{
	String system_name = release_system_name();
	if (system_name.len == 0) return NO_NEWER_RELEASE~;
	DString body;
	body.init(tmem, 64 * 1024);
	// why: Zig's fetch turned every failure into NetworkFailed
	if (catch fetcher(LATEST_RELEASE_API, "application/vnd.github+json", &append_to_download_text, &body))
	{
		return NETWORK_FAILED~;
	}
	return newer_release_from_json(allocator, body.str_view(), current_version, system_name);
}

<* Gets a line per install step ("Update: unpacking..."). Zig: `progress: *const fn (context, line) void`. *>
alias UpdateLineReporter = fn void(void* context, String line);
<* `received` bytes of `total` (GitHub's size of the ZIP; 0 when it gave none). *>
alias DownloadByteReporter = fn void(void* context, ulong received, ulong total);

<*
 Where the download is, for a progress bar (the launcher's splash screen): called as the ZIP's bytes arrive.
 A `report` of null is Zig's `null` DownloadProgress (no reports).
*>
struct DownloadProgress
{
	void* context;
	DownloadByteReporter report;
}

<* Counts the ZIP's bytes on their way to the file (Zig: DownloadByteCounter). *>
struct DownloadedZipWriter @local
{
	File* file;
	ulong received;
	ulong total;
	DownloadProgress listener;
}

fn void? write_downloaded_zip_bytes(void* context, char[] bytes) @local
{
	DownloadedZipWriter* writer = context;
	io::write_all(writer.file, bytes)!;
	writer.received += bytes.len;
	if (writer.listener.report) writer.listener.report(writer.listener.context, writer.received, writer.total);
}

<*
 Downloads `release`'s ZIP and puts it in place of this program's files in `app_folder` (see the top of the file).
 `progress` gets a line per step; `download_progress` is told how much of the ZIP has arrived.
 Zig: `downloadAndInstallWithProgress`.
*>
fn void? download_and_install_with_progress(Release release, String app_folder, UpdateLineReporter progress,
	void* context, DownloadProgress download_progress)
	=> download_and_install_using(release, app_folder, progress, context, download_progress, &fetch_from_internet);

<* `download_and_install_with_progress` with the download done by `fetcher` (tests: a fake ZIP from memory). *>
fn void? download_and_install_using(Release release, String app_folder, UpdateLineReporter progress, void* context,
	DownloadProgress download_progress, ReleaseFetcher fetcher) => @pool()
{
	// first of all, so nothing else touches the folder's update files meanwhile
	InstallLock install_lock = acquire_install_lock(app_folder)!;
	defer release_install_lock(app_folder, install_lock);
	String staging = fs::join(tmem, app_folder, STAGING_FOLDER_NAME);
	(void)fs::delete_tree(staging);
	if (catch fs::make_path(staging)) return INSTALL_FAILED~;

	// 1. download
	progress(context, string::tformat("Update: downloading %s (%d KB)...", release.asset_name, release.asset_size / 1024));
	String zip_path = fs::join(tmem, staging, release.asset_name);
	{
		File? opened = file::open(zip_path, "wb");
		if (catch opened) return INSTALL_FAILED~;
		File zip_file = opened;
		DownloadedZipWriter writer = { .file = &zip_file, .total = release.asset_size, .listener = download_progress };
		// why: Zig's fetch turned every failure, a write into the file included, into NetworkFailed
		bool download_failed = !@ok(fetcher(release.asset_url, "application/octet-stream",
			&write_downloaded_zip_bytes, &writer));
		bool close_failed = !@ok(zip_file.close());
		if (download_failed) return NETWORK_FAILED~;
		if (close_failed) return INSTALL_FAILED~;
	}
	// a download that stopped early (the connection dropped) is never unpacked
	if (release.asset_size > 0)
	{
		ulong? downloaded_size = fs::file_size(zip_path);
		if (catch downloaded_size) return INSTALL_FAILED~;
		if (downloaded_size != release.asset_size) return NETWORK_FAILED~;
	}

	// unpack
	progress(context, "Update: unpacking...");
	String unpacked = fs::join(tmem, staging, "unpacked");
	if (catch fs::make_path(unpacked)) return INSTALL_FAILED~;
	{
		char[]? zip_bytes = fs::read_all(tmem, zip_path);
		if (catch zip_bytes) return INSTALL_FAILED~;
		if (catch extract_zip(unpacked, zip_bytes)) return BAD_RELEASE~;
	}
	// the release's one folder (Goggles-of-Truth-<version>-<system>)
	if (release_system_name().len == 0) return BAD_RELEASE~;
	String release_folder_name = string::tformat("Goggles-of-Truth-%s-%s", release.version, release_system_name());
	String release_folder = fs::join(tmem, unpacked, release_folder_name);
	String[] names = release_entries_to_install(tmem, release_folder)!;
	if (names.len == 0) return BAD_RELEASE~;

	// 2.-3. move it in, keeping the replaced files until the next start (the journal lists them meanwhile)
	progress(context, "Update: installing...");
	replace_program_files(release_folder, app_folder, names)!;

	// 4. execute permissions
	if (native_files::FILES_HAVE_EXECUTE_BIT) mark_programs_executable(app_folder);

	// 5. complete: an interrupted start no longer undoes it
	(void)fs::delete_file(fs::join(tmem, app_folder, INSTALL_JOURNAL_NAME));
	progress(context, string::tformat("Update: version %s installed.", release.version));
}

// ---------------------------------------------------------------------------------------------------------------------
// Installing
// ---------------------------------------------------------------------------------------------------------------------

<*
 The entries of the unpacked release to move into the program folder: all of them except what the player makes
 (KEPT_USER_FILES; a release never holds those, this keeps it that way). In the folder's listing order.
*>
fn String[]? release_entries_to_install(Allocator allocator, String release_folder) @local
{
	String[] all = list_names(allocator, release_folder)!;
	sz kept_count = 0;
	foreach (name : all)
	{
		if (is_kept_user_file(name))
		{
			name.free(allocator);
			continue;
		}
		all[kept_count++] = name;
	}
	return all[:kept_count];
}

<* The names in `folder` (Zig's listNames: unsorted, as the system lists them); BAD_RELEASE when it can't be read. *>
fn String[]? list_names(Allocator allocator, String folder) @local
{
	String[]? names = native_files::list_names(allocator, folder);
	if (catch names) return BAD_RELEASE~;
	return names;
}

<*
 Writes the install journal: `names`, one per line, into <app_folder>/.update-journal, through a .tmp file renamed
 into place so the journal is never half-written.
*>
fn void? write_install_journal(String app_folder, String[] names) @local => @pool()
{
	String temporary = fs::join(tmem, app_folder, INSTALL_JOURNAL_TEMPORARY_NAME);
	String journal = fs::join(tmem, app_folder, INSTALL_JOURNAL_NAME);
	DString text;
	text.init(tmem);
	foreach (index, name : names)
	{
		if (index > 0) text.append_char('\n');
		text.append_string(name);
	}
	if (catch fs::write_all(temporary, text.str_view())) return INSTALL_FAILED~;
	if (catch native_files::rename_replacing(temporary, journal))
	{
		(void)fs::delete_file(temporary);
		return INSTALL_FAILED~;
	}
}

fn void delete_install_journal(String app_folder) @local => @pool()
{
	(void)fs::delete_file(fs::join(tmem, app_folder, INSTALL_JOURNAL_NAME));
}

<* One entry `replace_program_files` moved in: where it went, and where the one it replaced was kept ("" when none). *>
struct MovedProgramFile @local
{
	String target;
	String kept_old;
}

<*
 Moves every entry `names` of `release_folder` into `app_folder`, the entry there renamed to <name>.old-update
 first. On a failure every name is put back as it was and the journal is deleted. On success the journal stays:
 `download_and_install_with_progress` deletes it once the programs are ready to start.
*>
fn void? replace_program_files(String release_folder, String app_folder, String[] names) @local => @pool()
{
	write_install_journal(app_folder, names)!;
	List{MovedProgramFile} moved;
	moved.init(tmem);
	foreach (name : names)
	{
		String source = fs::join(tmem, release_folder, name);
		String target = fs::join(tmem, app_folder, name);
		String old = target.tconcat(REPLACED_SUFFIX);
		String kept_old = "";
		if (path_exists(target))
		{
			(void)fs::delete_tree(old);
			if (catch move_program_file(target, old))
			{
				put_moved_files_back(app_folder, moved);
				return INSTALL_FAILED~;
			}
			kept_old = old;
		}
		if (catch move_program_file(source, target))
		{
			if (kept_old.len > 0) (void)move_program_file(kept_old, target);
			put_moved_files_back(app_folder, moved);
			return INSTALL_FAILED~;
		}
		moved.push({ .target = target, .kept_old = kept_old });
	}
}

<* Zig's errdefers of replaceProgramFiles: put everything back, newest first, then delete the journal. *>
fn void put_moved_files_back(String app_folder, List{MovedProgramFile} moved) @local
{
	for (sz index = moved.len(); index > 0; index--)
	{
		MovedProgramFile entry = moved[index - 1];
		(void)fs::delete_tree(entry.target);
		if (entry.kept_old.len > 0) (void)move_program_file(entry.kept_old, entry.target);
	}
	delete_install_journal(app_folder);
}

<*
 Whether something is at `path` (following links). As Zig's statFile check: only "not found" means no; any other
 failure (no permission, a file on the way) counts as there.
*>
fn bool path_exists(String path) @local
{
	if (catch failure = native_files::status_of(path, true)) return failure != io::FILE_NOT_FOUND;
	return true;
}

<* Whether a file or folder is at `path`. Zig: `pathIsThere`. *>
fn bool path_is_there(String path) => path_exists(path);

// MoveError in Zig: the move failed (MoveFailed). OutOfMemory has no counterpart (see the top of the file).
excuse MOVE_FAILED;

<*
 Renames the file or folder `from` to `to` (`to` must not exist), also while it is a running program or a loaded
 library. On Windows that needs MoveFileExW: Zig's rename opens the file for writing first, which Windows refuses
 for a running .exe or a loaded .dll (the window's raven.dll, or the launcher's own), so before 0.8.2 an update could
 never move them aside. Linux and macOS rename running files as any other.
*>
fn void? move_program_file(String from, String to) @local => @pool()
{
	$if host::HOST_SYSTEM != WINDOWS:
		if (libc::rename(from.zstr_tcopy(), to.zstr_tcopy()) != 0) return MOVE_FAILED~;
	$else
		Char16[] from_wide = windows_long_path(tmem, from)!;
		Char16[] to_wide = windows_long_path(tmem, to)!;
		if (!win32_move_file_with_flags((WString)from_wide.ptr, (WString)to_wide.ptr, WIN32_MOVEFILE_WRITE_THROUGH))
		{
			return MOVE_FAILED~;
		}
	$endif
}

<*
 `path` for a Windows file function: UTF-16 with a terminating zero (not counted in the slice's length), with the
 \\?\ prefix when it is a long absolute path (past the old 260-character limit). MOVE_FAILED when `path` isn't
 UTF-8 (Zig: InvalidWtf8). Works on every system, so tests can check it anywhere. Zig: `windowsLongPath`.
*>
fn Char16[]? windows_long_path(Allocator allocator, String path) => @pool()
{
	bool long_absolute = path.len >= 240 && path.len > 2 && path[1] == ':';
	String prefixed = path;
	if (long_absolute)
	{
		char[] with_prefix = `\\?\`.tconcat(path);
		foreach (&character : with_prefix)
		{
			if (*character == '/') *character = '\\';
		}
		prefixed = (String)with_prefix;
	}
	Char16[]? wide = prefixed.to_temp_utf16();
	if (catch wide) return MOVE_FAILED~;
	Char16[] result = alloc::alloc_array(allocator, Char16, wide.len + 1);
	result[:wide.len] = wide[..];
	result[wide.len] = 0;
	return result[:wide.len];
}

<* The programs a release holds (ZIP unpacking drops their execute permission on Linux and macOS). *>
fn void mark_programs_executable(String app_folder) @local => @pool()
{
	String[3] programs = { "goggles_of_truth_rando", "goggles_cli", LAUNCHER_PROGRAM_NAME };
	foreach (program : programs) set_executable(fs::join(tmem, app_folder, program));
	if (host::RUNS_FROM_APP_BUNDLE)
	{
		// the window inside the .app (Contents/MacOS holds the program and its library)
		String macos_folder = fs::join(tmem, app_folder, APP_BUNDLE_NAME, "Contents", "MacOS");
		String[]? names = list_names(tmem, macos_folder);
		if (catch names) return;
		foreach (name : names) set_executable(fs::join(tmem, macos_folder, name));
	}
}

<* rwxr-xr-x, quietly (a missing program is skipped). Zig: `setExecutable`. *>
fn void set_executable(String path) @local
{
	if (!path_exists(path)) return;
	(void)native_files::set_permission_bits(path, 0o755);
}

// ---------------------------------------------------------------------------------------------------------------------
// Starting the window
// ---------------------------------------------------------------------------------------------------------------------

<*
 How the window of the release in `app_folder` is started: the program and its arguments. On macOS the .app is
 opened with `open` (so it starts like a double click in Finder); elsewhere the program next to the launcher.
 An empty list (Zig: null) on a system whose release has no window. Every text and the list are allocated with
 `allocator`: free them with `free_window_start_command`.
*>
fn String[] window_start_command(Allocator allocator, String app_folder)
{
	// why: decided at compile time, so the targets without a window (linux-aarch64, windows-aarch64) don't warn about
	// the code after the return
	$if !RELEASE_HAS_WINDOW:
		return {};
	$else
		$switch host::HOST_SYSTEM:
			$case MACOS:
				String[] command = alloc::alloc_array(allocator, String, 2);
				command[0] = "open".copy(allocator);
				command[1] = fs::join(allocator, app_folder, APP_BUNDLE_NAME);
				return command;
			$case WINDOWS:
				String[] command = alloc::alloc_array(allocator, String, 1);
				command[0] = fs::join(allocator, app_folder, "goggles_of_truth_rando.exe");
				return command;
			$default:
				String[] command = alloc::alloc_array(allocator, String, 1);
				command[0] = fs::join(allocator, app_folder, "goggles_of_truth_rando");
				return command;
		$endswitch
	$endif
}

fn void free_window_start_command(Allocator allocator, String[] command)
{
	foreach (part : command) part.free(allocator);
	if (command.len > 0) alloc::free(allocator, command.ptr);
}

<*
 Whether the launcher waits for `window_start_command` (macOS' `open` returns once the app is open; elsewhere the
 command is the window itself, which keeps running).
*>
const bool WINDOW_START_COMMAND_WAITS = host::HOST_SYSTEM == MACOS;

// ---------------------------------------------------------------------------------------------------------------------
// The next start
// ---------------------------------------------------------------------------------------------------------------------

<*
 Puts the old version back after an install that was interrupted (the journal is still there, see the top of the
 file): every listed name with a <name>.old-update gets it back. Names without one are left as they are (new in the
 release, or not reached yet: a rename is whole or not done, never half). True when there was such an install.
 An install that is still running in another program (`install_is_running`) is left alone.
*>
fn bool undo_interrupted_install(String app_folder) => @pool()
{
	if (install_is_running(app_folder)) return false;
	String journal = fs::join(tmem, app_folder, INSTALL_JOURNAL_NAME);
	ulong? journal_size = fs::file_size(journal);
	if (catch journal_size) return false;
	if (journal_size >= INSTALL_JOURNAL_SIZE_LIMIT) return false;
	char[]? text = fs::read_all(tmem, journal);
	if (catch text) return false;
	foreach (name : tokenize_lines(tmem, (String)text))
	{
		// only plain names of the program folder: this file writes the journal, but a path is never trusted
		bool is_plain_name = !name.contains_char('/') && !name.contains_char('\\') && name != ".." && name != ".";
		if (!is_plain_name) continue;
		String target = fs::join(tmem, app_folder, name);
		String old = target.tconcat(REPLACED_SUFFIX);
		if (!path_exists(old)) continue;
		(void)fs::delete_tree(target);
		(void)move_program_file(old, target);
	}
	(void)fs::delete_file(journal);
	return true;
}

<* Zig's std.mem.tokenizeAny(text, "\r\n"): the non-empty runs between line breaks (views into `text`). *>
fn String[] tokenize_lines(Allocator allocator, String text) @local
{
	List{String} lines;
	lines.init(allocator);
	sz start = 0;
	for (sz index = 0; index <= text.len; index++)
	{
		if (index < text.len && text[index] != '\r' && text[index] != '\n') continue;
		if (index > start) lines.push(text[start:index - start]);
		start = index + 1;
	}
	return lines.array_view();
}

<*
 Deletes what an update left behind: the replaced files (<name>.old-update) and the download folder, after putting an
 interrupted install back (`undo_interrupted_install`). Called when the program starts; quiet when there is nothing.
*>
fn void remove_leftovers(String app_folder) => @pool()
{
	// another program is installing an update: its files aren't leftovers yet
	if (install_is_running(app_folder)) return;
	undo_interrupted_install(app_folder);
	(void)fs::delete_tree(fs::join(tmem, app_folder, STAGING_FOLDER_NAME));
	(void)fs::delete_file(fs::join(tmem, app_folder, INSTALL_JOURNAL_TEMPORARY_NAME));
	String[]? names = list_names(tmem, app_folder);
	if (catch names) return;
	foreach (name : names)
	{
		if (!name.ends_with(REPLACED_SUFFIX)) continue;
		(void)fs::delete_tree(fs::join(tmem, app_folder, name));
	}
}
