// The few file system calls that differ between Windows and Linux/macOS, for goggles::core::fs (Zig src/core/fs.zig,
// which got them from std.Io).
//
// AGENTS.md: OS-specific code stays in the platform modules. goggles::core::fs asks here for what C3's standard
// library doesn't do the way the Zig program did:
// - a stat that reports nanosecond write times and tells links, files and folders apart without opening the file
//   for reading (C3's Windows is_file opens the file, so a file another program holds locked looks like a folder);
// - a rename that replaces the destination on Windows too (C's rename() refuses there);
// - deleting a file, a folder or a link without following the link;
// - setting a file's write time to now, and the Unix execute bits.
//
// Failures are returned as C3's own io faults (io::FILE_NOT_FOUND, io::NO_PERMISSION, ...), the way std.Io returned
// Zig's std errors; goggles::core::fs maps them to its short list, as Zig's mapError did.
module goggles::platform::native_files;
import std::io, std::os, std::collections::list, libc;

<* What a path names, as the operating system reports it. *>
enum NativeEntryKind : char
{
	FILE,
	DIRECTORY,
	// A symbolic link, or on Windows a junction (only reported when links aren't followed).
	LINK,
	// A device, pipe, socket, ...
	OTHER,
}

<* One look at a path: its kind, last write time and size (Zig's std.Io.File.Stat, the parts the program uses). *>
struct NativeFileStatus
{
	NativeEntryKind kind;
	// Nanoseconds since 1970-01-01 UTC (Zig: `mtime.nanoseconds`, an i96).
	int128 modified_nanoseconds;
	ulong size_in_bytes;
}

// ---------------------------------------------------------------------------------------------------------------------
// Windows
// ---------------------------------------------------------------------------------------------------------------------

const uint WIN32_FILE_READ_ATTRIBUTES @feat(WIN32) = 0x0080;
const uint WIN32_FILE_WRITE_ATTRIBUTES @feat(WIN32) = 0x0100;
const uint WIN32_SHARE_READ_WRITE_DELETE @feat(WIN32) = 0x1 | 0x2 | 0x4;
const uint WIN32_OPEN_EXISTING @feat(WIN32) = 3;
// Lets CreateFileW open a folder.
const uint WIN32_FLAG_BACKUP_SEMANTICS @feat(WIN32) = 0x0200_0000;
// Opens a link itself instead of what it points to.
const uint WIN32_FLAG_OPEN_REPARSE_POINT @feat(WIN32) = 0x0020_0000;
const uint WIN32_ATTRIBUTE_READONLY @feat(WIN32) = 0x01;
const uint WIN32_ATTRIBUTE_DIRECTORY @feat(WIN32) = 0x10;
const uint WIN32_ATTRIBUTE_REPARSE_POINT @feat(WIN32) = 0x400;
const uint WIN32_INVALID_ATTRIBUTES @feat(WIN32) = 0xFFFF_FFFF;
const uint WIN32_REPARSE_TAG_SYMLINK @feat(WIN32) = 0xA000_000C;
// A junction (also used for mounted volumes).
const uint WIN32_REPARSE_TAG_MOUNT_POINT @feat(WIN32) = 0xA000_0003;
const uint WIN32_FILE_ATTRIBUTE_TAG_INFO_CLASS @feat(WIN32) = 9;
const uint WIN32_MOVEFILE_REPLACE_EXISTING @feat(WIN32) = 0x1;
// 100-nanosecond ticks between 1601-01-01 (the FILETIME epoch) and 1970-01-01.
const int128 WIN32_TICKS_FROM_1601_TO_1970 @feat(WIN32) = 116_444_736_000_000_000;

struct Win32ByHandleFileInformation @feat(WIN32)
{
	uint file_attributes;
	Win32_FILETIME creation_time;
	Win32_FILETIME last_access_time;
	Win32_FILETIME last_write_time;
	uint volume_serial_number;
	uint file_size_high;
	uint file_size_low;
	uint number_of_links;
	uint file_index_high;
	uint file_index_low;
}

struct Win32FileAttributeTagInfo @feat(WIN32)
{
	uint file_attributes;
	uint reparse_tag;
}

extern fn void* win32_create_file(WString path, uint desired_access, uint share_mode, void* security_attributes,
	uint creation_disposition, uint flags_and_attributes, void* template_file) @cname("CreateFileW") @feat(WIN32);
extern fn CInt win32_get_file_information_by_handle(void* file, Win32ByHandleFileInformation* information)
	@cname("GetFileInformationByHandle") @feat(WIN32);
extern fn CInt win32_get_file_information_by_handle_ex(void* file, uint information_class, void* information,
	uint buffer_size) @cname("GetFileInformationByHandleEx") @feat(WIN32);
extern fn CInt win32_set_file_time(void* file, Win32_FILETIME* creation_time, Win32_FILETIME* last_access_time,
	Win32_FILETIME* last_write_time) @cname("SetFileTime") @feat(WIN32);
extern fn CInt win32_move_file_ex(WString old_path, WString new_path, uint flags) @cname("MoveFileExW") @feat(WIN32);
extern fn CInt win32_close_handle(void* handle) @cname("CloseHandle") @feat(WIN32);
extern fn uint win32_get_last_error() @cname("GetLastError") @feat(WIN32);
extern fn uint win32_get_file_attributes(WString path) @cname("GetFileAttributesW") @feat(WIN32);
extern fn CInt win32_set_file_attributes(WString path, uint attributes) @cname("SetFileAttributesW") @feat(WIN32);
extern fn CInt win32_delete_file(WString path) @cname("DeleteFileW") @feat(WIN32);
extern fn CInt win32_remove_directory(WString path) @cname("RemoveDirectoryW") @feat(WIN32);
extern fn CInt win32_create_directory(WString path, void* security_attributes) @cname("CreateDirectoryW") @feat(WIN32);
extern fn void win32_get_system_time_as_file_time(Win32_FILETIME* now) @cname("GetSystemTimeAsFileTime") @feat(WIN32);

<* The io fault for the calling thread's last Windows error (as Zig's std.Io did for the codes the program meets). *>
fn fault last_windows_fault() @feat(WIN32)
{
	switch (win32_get_last_error())
	{
		// ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_INVALID_DRIVE, ERROR_BAD_NETPATH, ERROR_BAD_NET_NAME
		case 2:
		case 3:
		case 15:
		case 53:
		case 67:
			return io::FILE_NOT_FOUND;
		// ERROR_ACCESS_DENIED, ERROR_SHARING_VIOLATION, ERROR_LOCK_VIOLATION (Zig: AccessDenied / FileBusy)
		case 5:
		case 32:
		case 33:
			return io::NO_PERMISSION;
		// ERROR_FILE_EXISTS, ERROR_ALREADY_EXISTS
		case 80:
		case 183:
			return io::ALREADY_EXISTS;
		// ERROR_DIRECTORY: a file where a folder was expected (Zig: NotDir)
		case 267:
			return io::FILE_NOT_DIR;
		// ERROR_DIR_NOT_EMPTY
		case 145:
			return io::DIR_NOT_EMPTY;
		default:
			return io::GENERAL_ERROR;
	}
}

fn int128 nanoseconds_from_file_time(Win32_FILETIME file_time) @feat(WIN32)
{
	ulong ticks_since_1601 = ((ulong)file_time.dwHighDateTime << 32) | file_time.dwLowDateTime;
	return ((int128)ticks_since_1601 - WIN32_TICKS_FROM_1601_TO_1970) * 100;
}

<* Opens `path` with `desired_access` (a file or a folder), for the calls below that work through a handle. *>
fn void*? open_windows_handle(String path, uint desired_access, bool follow_links) @feat(WIN32) => @pool()
{
	WString wide_path = path.to_temp_wstring()!;
	uint flags = WIN32_FLAG_BACKUP_SEMANTICS;
	if (!follow_links) flags |= WIN32_FLAG_OPEN_REPARSE_POINT;
	void* handle = win32_create_file(wide_path, desired_access, WIN32_SHARE_READ_WRITE_DELETE, null,
		WIN32_OPEN_EXISTING, flags, null);
	if (handle == win32::INVALID_HANDLE_VALUE) return last_windows_fault()~;
	return handle;
}

fn NativeFileStatus? status_of_windows(String path, bool follow_links) @feat(WIN32)
{
	void* handle = open_windows_handle(path, WIN32_FILE_READ_ATTRIBUTES, follow_links)!;
	defer win32_close_handle(handle);
	Win32ByHandleFileInformation information;
	if (!win32_get_file_information_by_handle(handle, &information)) return last_windows_fault()~;
	NativeFileStatus status = {
		.kind = (information.file_attributes & WIN32_ATTRIBUTE_DIRECTORY) ? NativeEntryKind.DIRECTORY : NativeEntryKind.FILE,
		.modified_nanoseconds = nanoseconds_from_file_time(information.last_write_time),
		.size_in_bytes = ((ulong)information.file_size_high << 32) | information.file_size_low,
	};
	// why: other reparse points (OneDrive placeholders, deduplicated files) are ordinary files and folders; only
	// symbolic links and junctions are links (what Zig's readLink accepted)
	if (!follow_links && (information.file_attributes & WIN32_ATTRIBUTE_REPARSE_POINT))
	{
		Win32FileAttributeTagInfo tag_info;
		if (win32_get_file_information_by_handle_ex(handle, WIN32_FILE_ATTRIBUTE_TAG_INFO_CLASS, &tag_info,
			(uint)Win32FileAttributeTagInfo::size))
		{
			if (tag_info.reparse_tag == WIN32_REPARSE_TAG_SYMLINK || tag_info.reparse_tag == WIN32_REPARSE_TAG_MOUNT_POINT)
			{
				status.kind = LINK;
			}
		}
	}
	return status;
}

// ---------------------------------------------------------------------------------------------------------------------
// Linux and macOS
// ---------------------------------------------------------------------------------------------------------------------

const uint POSIX_TYPE_MASK @feat(!WIN32) = 0o170000;
const uint POSIX_TYPE_DIRECTORY @feat(!WIN32) = 0o040000;
const uint POSIX_TYPE_FILE @feat(!WIN32) = 0o100000;
const uint POSIX_TYPE_LINK @feat(!WIN32) = 0o120000;
const uint POSIX_PERMISSION_MASK @feat(!WIN32) = 0o7777;
// O_RDWR is 2 on both Linux and macOS.
const CInt POSIX_OPEN_READ_WRITE @feat(!WIN32) = 2;

extern fn CInt posix_open(ZString path, CInt flags, ...) @cname("open") @feat(!WIN32);
extern fn CInt posix_unlink(ZString path) @cname("unlink") @feat(!WIN32);
// A null `times` sets both the access and the write time to now.
extern fn CInt posix_futimens(CInt file_descriptor, void* times) @cname("futimens") @feat(!WIN32);

<* The io fault for errno (the codes the program meets; Zig's std.Io names in the comments). *>
fn fault last_posix_fault() @feat(!WIN32)
{
	switch (libc::errno())
	{
		case ENOENT: return io::FILE_NOT_FOUND;
		case ENOTDIR: return io::FILE_NOT_DIR;
		// AccessDenied, PermissionDenied, FileBusy
		case EACCES:
		case EPERM:
		case ETXTBSY:
		case EBUSY:
			return io::NO_PERMISSION;
		case EEXIST: return io::ALREADY_EXISTS;
		case EISDIR: return io::FILE_IS_DIR;
		case ENOTEMPTY: return io::DIR_NOT_EMPTY;
		default: return io::GENERAL_ERROR;
	}
}

fn NativeFileStatus? status_of_posix(String path, bool follow_links) @feat(!WIN32) => @pool()
{
	Stat stat;
	ZString zero_terminated_path = path.zstr_tcopy();
	CInt result = follow_links ? libc::stat(zero_terminated_path, &stat) : libc::lstat(zero_terminated_path, &stat);
	if (result != 0) return last_posix_fault()~;
	NativeFileStatus status = { .kind = OTHER, .size_in_bytes = (ulong)stat.st_size };
	switch ((uint)stat.st_mode & POSIX_TYPE_MASK)
	{
		case POSIX_TYPE_FILE: status.kind = FILE;
		case POSIX_TYPE_DIRECTORY: status.kind = DIRECTORY;
		case POSIX_TYPE_LINK: status.kind = LINK;
		default: status.kind = OTHER;
	}
	$if env::DARWIN:
		status.modified_nanoseconds = (int128)stat.st_mtimespec.s * 1_000_000_000 + stat.st_mtimespec.ns;
	$else
		status.modified_nanoseconds = (int128)stat.st_mtime * 1_000_000_000 + stat.st_mtime_nsec;
	$endif
	return status;
}

// ---------------------------------------------------------------------------------------------------------------------
// The calls goggles::core::fs uses
// ---------------------------------------------------------------------------------------------------------------------

<* What is at `path`: following links (Zig `statFile(.{})`) or not (`.follow_symlinks = false`). *>
fn NativeFileStatus? status_of(String path, bool follow_links)
{
	$if env::WIN32:
		return status_of_windows(path, follow_links);
	$else
		return status_of_posix(path, follow_links);
	$endif
}

<* Deletes a file (not a folder). On Windows a read-only file is deleted too, as Zig's deleteFile did. *>
fn void? delete_file(String path) => @pool()
{
	$if env::WIN32:
		WString wide_path = path.to_temp_wstring()!;
		if (win32_delete_file(wide_path)) return;
		fault failure = last_windows_fault();
		uint attributes = win32_get_file_attributes(wide_path);
		bool is_read_only_file = attributes != WIN32_INVALID_ATTRIBUTES
			&& (attributes & WIN32_ATTRIBUTE_READONLY) && !(attributes & WIN32_ATTRIBUTE_DIRECTORY);
		if (failure != io::NO_PERMISSION || !is_read_only_file) return failure~;
		if (!win32_set_file_attributes(wide_path, attributes & ~WIN32_ATTRIBUTE_READONLY)) return failure~;
		if (!win32_delete_file(wide_path)) return last_windows_fault()~;
	$else
		if (posix_unlink(path.zstr_tcopy()) != 0) return last_posix_fault()~;
	$endif
}

<* Deletes an empty folder. *>
fn void? delete_empty_folder(String path) => @pool()
{
	$if env::WIN32:
		if (!win32_remove_directory(path.to_temp_wstring()!)) return last_windows_fault()~;
	$else
		if (posix::rmdir(path.zstr_tcopy()) != 0) return last_posix_fault()~;
	$endif
}

<* Deletes a link itself, never what it points to (a Windows folder link or junction is removed as a folder). *>
fn void? delete_link(String path)
{
	$if env::WIN32:
		if (@ok(delete_empty_folder(path))) return;
		delete_file(path)!;
	$else
		delete_file(path)!;
	$endif
}

<* Creates one folder; io::ALREADY_EXISTS when something is already at `path`. *>
fn void? make_folder(String path) => @pool()
{
	$if env::WIN32:
		if (!win32_create_directory(path.to_temp_wstring()!, null)) return last_windows_fault()~;
	$else
		if (posix::mkdir(path.zstr_tcopy(), 0o777) != 0) return last_posix_fault()~;
	$endif
}

<* Renames, replacing a file already at `new_path` on every system (Zig's Dir.rename). *>
fn void? rename_replacing(String old_path, String new_path) => @pool()
{
	$if env::WIN32:
		if (!win32_move_file_ex(old_path.to_temp_wstring()!, new_path.to_temp_wstring()!, WIN32_MOVEFILE_REPLACE_EXISTING))
		{
			return last_windows_fault()~;
		}
	$else
		if (libc::rename(old_path.zstr_tcopy(), new_path.zstr_tcopy()) != 0) return last_posix_fault()~;
	$endif
}

<*
 Sets a file's access and write times to now, through a handle opened for reading and writing (as Zig's touch did, so
 a read-only file or a folder fails the same way).
*>
fn void? set_times_to_now(String path) => @pool()
{
	$if env::WIN32:
		void* handle = open_windows_handle(path, 0x8000_0000 | 0x4000_0000 /* GENERIC_READ | GENERIC_WRITE */, true)!;
		defer win32_close_handle(handle);
		Win32_FILETIME now;
		win32_get_system_time_as_file_time(&now);
		if (!win32_set_file_time(handle, null, &now, &now)) return last_windows_fault()~;
	$else
		CInt file_descriptor = posix_open(path.zstr_tcopy(), POSIX_OPEN_READ_WRITE);
		if (file_descriptor < 0) return last_posix_fault()~;
		defer libc::close(file_descriptor);
		if (posix_futimens(file_descriptor, null) != 0) return last_posix_fault()~;
	$endif
}

<* Whether files have Unix permission bits (an execute bit). Zig: `Io.File.Permissions.has_executable_bit`. *>
const bool FILES_HAVE_EXECUTE_BIT = !env::WIN32;

<* Sets a file's Unix permission bits (`mode` like 0o755). Does nothing on Windows, which has none. *>
fn void? set_permission_bits(String path, uint mode) => @pool()
{
	$if !env::WIN32:
		if (posix::chmod(path.zstr_tcopy(), (posix::Mode_t)mode) != 0) return last_posix_fault()~;
	$endif
}

<* A file's Unix permission bits (0 on Windows), for copying them to a copy of the file as Zig's copyFile did. *>
fn uint? permission_bits_of(String path) => @pool()
{
	$if env::WIN32:
		return 0;
	$else
		Stat stat;
		if (libc::stat(path.zstr_tcopy(), &stat) != 0) return last_posix_fault()~;
		return (uint)stat.st_mode & POSIX_PERMISSION_MASK;
	$endif
}

<* The names in a folder (not "." and ".."), unsorted, each allocated with `allocator`, in a list from `allocator`. *>
fn String[]? list_names(Allocator allocator, String path) => @pool()
{
	List{String} names;
	names.init(tmem);
	defer catch
	{
		foreach (name : names) name.free(allocator);
	}
	$if env::WIN32:
		// FindFirstFileW takes a pattern: the folder followed by \*
		WString pattern = path.tconcat(`\*`).to_temp_wstring()!;
		Win32_WIN32_FIND_DATAW found;
		Win32_HANDLE search = win32::findFirstFileW(pattern, &found);
		if (search == win32::INVALID_HANDLE_VALUE)
		{
			fault failure = last_windows_fault();
			// why: FindFirstFileW on a file reports the path as not found or invalid, where Zig's openDir said NotDir
			if (failure != io::NO_PERMISSION && @ok(status_of(path, true)) && status_of(path, true)!!.kind != DIRECTORY)
			{
				return io::FILE_NOT_DIR~;
			}
			return failure~;
		}
		defer win32::findClose(search);
		do
		{
			String name = string::tfrom_wstring((WString)&found.cFileName)!;
			if (name == "." || name == "..") continue;
			names.push(name.copy(allocator));
		} while (win32::findNextFileW(search, &found));
	$else
		DIRPtr folder = posix::opendir(path.zstr_tcopy());
		if (!folder) return last_posix_fault()~;
		defer posix::closedir(folder);
		Posix_dirent* entry;
		while ((entry = posix::readdir(folder)))
		{
			String name = ((ZString)&entry.name).str_view();
			if (!name || name == "." || name == "..") continue;
			names.push(name.copy(allocator));
		}
	$endif
	String[] result = alloc::new_array(allocator, String, names.len());
	foreach (index, name : names) result[index] = name;
	return result;
}
