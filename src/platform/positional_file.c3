// A file opened for reading at any offset, from any thread: what goggles::formats::nup needs to read a game package of
// many gigabytes on demand (Zig: std.Io.File with readPositionalAll and stat).
//
// AGENTS.md: OS-specific code stays in the platform modules. C3's std::io::File reads through a C FILE* and its one
// shared cursor (seek, then read), so two threads reading the same file would move each other's cursor. Here every read
// names its own offset: ReadFile with an OVERLAPPED offset on Windows, pread elsewhere, as Zig's std.Io did. The
// handle's own cursor is never used, so one PositionalFile can be read from several threads at once.
//
// Failures are C3's io faults (io::FILE_NOT_FOUND, io::NO_PERMISSION, io::GENERAL_ERROR, ...); the nup reader turns any
// of them into its own READ_FAILED, as the Zig reader did.
module goggles::platform::positional_file;
import std::io, std::os, libc;

<* An open file, read by offset. Start it with `open_for_reading`, end it with `close`. *>
struct PositionalFile
{
	// Windows: the HANDLE. Elsewhere: the file descriptor, widened to a pointer-sized integer.
	iptr native_handle;
}

// ---------------------------------------------------------------------------------------------------------------------
// Windows
// ---------------------------------------------------------------------------------------------------------------------

const uint WIN32_GENERIC_READ @feat(WIN32) = 0x8000_0000;
const uint WIN32_SHARE_READ_WRITE_DELETE @feat(WIN32) = 0x1 | 0x2 | 0x4;
const uint WIN32_OPEN_EXISTING @feat(WIN32) = 3;
const uint WIN32_ATTRIBUTE_NORMAL @feat(WIN32) = 0x80;
// ReadFile's answer for an offset at or past the end of the file.
const uint WIN32_ERROR_HANDLE_EOF @feat(WIN32) = 38;
// The most one ReadFile call is asked for (its count is a 32-bit DWORD).
const usz WIN32_LARGEST_READ @feat(WIN32) = 1 << 30;

extern fn void* win32_create_file(WString path, uint desired_access, uint share_mode, void* security_attributes,
	uint creation_disposition, uint flags_and_attributes, void* template_file) @cname("CreateFileW") @feat(WIN32) @local;
extern fn CInt win32_read_file(void* file, void* buffer, uint bytes_to_read, uint* bytes_read,
	Win32_OVERLAPPED* overlapped) @cname("ReadFile") @feat(WIN32) @local;
extern fn CInt win32_get_file_size_ex(void* file, long* size) @cname("GetFileSizeEx") @feat(WIN32) @local;
extern fn CInt win32_close_handle(void* handle) @cname("CloseHandle") @feat(WIN32) @local;
extern fn uint win32_get_last_error() @cname("GetLastError") @feat(WIN32) @local;

<* The io fault for the calling thread's last Windows error (the codes opening a file meets). *>
fn fault last_windows_fault() @feat(WIN32) @local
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
		// ERROR_ACCESS_DENIED, ERROR_SHARING_VIOLATION, ERROR_LOCK_VIOLATION
		case 5:
		case 32:
		case 33:
			return io::NO_PERMISSION;
		default:
			return io::GENERAL_ERROR;
	}
}

fn PositionalFile? open_windows(String path) @feat(WIN32) @local => @pool()
{
	WString wide_path = path.to_temp_wstring()!;
	void* handle = win32_create_file(wide_path, WIN32_GENERIC_READ, WIN32_SHARE_READ_WRITE_DELETE, null,
		WIN32_OPEN_EXISTING, WIN32_ATTRIBUTE_NORMAL, null);
	if (handle == win32::INVALID_HANDLE_VALUE) return last_windows_fault()~;
	return { .native_handle = (iptr)handle };
}

<* One ReadFile at `offset`; 0 at the end of the file. *>
fn usz? read_once_windows(void* handle, char[] buffer, ulong offset) @feat(WIN32) @local
{
	Win32_OVERLAPPED position;
	position.offset = (uint)offset;
	position.offsetHigh = (uint)(offset >> 32);
	uint bytes_read = 0;
	uint asked = (uint)min((usz)buffer.len, WIN32_LARGEST_READ);
	if (!win32_read_file(handle, buffer.ptr, asked, &bytes_read, &position))
	{
		if (win32_get_last_error() == WIN32_ERROR_HANDLE_EOF) return 0;
		return io::GENERAL_ERROR~;
	}
	return bytes_read;
}

// ---------------------------------------------------------------------------------------------------------------------
// Linux / macOS
// ---------------------------------------------------------------------------------------------------------------------

// O_RDONLY is 0 on both Linux and macOS; SEEK_END is 2.
const CInt POSIX_OPEN_READ_ONLY @feat(!WIN32) = 0;
const CInt POSIX_SEEK_END @feat(!WIN32) = 2;

extern fn CInt posix_open(ZString path, CInt flags, ...) @cname("open") @feat(!WIN32) @local;
extern fn CInt posix_close(CInt file_descriptor) @cname("close") @feat(!WIN32) @local;
extern fn sz posix_pread(CInt file_descriptor, void* buffer, usz count, long offset) @cname("pread") @feat(!WIN32) @local;
extern fn long posix_lseek(CInt file_descriptor, long offset, CInt whence) @cname("lseek") @feat(!WIN32) @local;

fn fault last_posix_fault() @feat(!WIN32) @local
{
	switch (libc::errno())
	{
		case ENOENT: return io::FILE_NOT_FOUND;
		case EACCES:
		case EPERM:
			return io::NO_PERMISSION;
		case EISDIR: return io::FILE_IS_DIR;
		default: return io::GENERAL_ERROR;
	}
}

fn PositionalFile? open_posix(String path) @feat(!WIN32) @local => @pool()
{
	CInt descriptor;
	do
	{
		descriptor = posix_open(path.zstr_tcopy(), POSIX_OPEN_READ_ONLY);
	} while (descriptor < 0 && libc::errno() == EINTR);
	if (descriptor < 0) return last_posix_fault()~;
	return { .native_handle = (iptr)descriptor };
}

<* One pread at `offset`; 0 at the end of the file. *>
fn usz? read_once_posix(CInt descriptor, char[] buffer, ulong offset) @feat(!WIN32) @local
{
	while (true)
	{
		sz bytes_read = posix_pread(descriptor, buffer.ptr, (usz)buffer.len, (long)offset);
		if (bytes_read >= 0) return (usz)bytes_read;
		if (libc::errno() != EINTR) return last_posix_fault()~;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// The calls
// ---------------------------------------------------------------------------------------------------------------------

<* Opens an existing file for reading (other programs may still read, write or delete it). Zig: Dir.openFile. *>
fn PositionalFile? open_for_reading(String path)
{
	$if env::WIN32:
		return open_windows(path);
	$else
		return open_posix(path);
	$endif
}

<* Closes the file. The struct can't be read from afterwards. *>
fn void PositionalFile.close(&self)
{
	$if env::WIN32:
		win32_close_handle((void*)self.native_handle);
	$else
		posix_close((CInt)self.native_handle);
	$endif
	self.native_handle = -1;
}

<* The file's size in bytes, as it is now. Zig: `file.stat(io).size`. *>
fn ulong? PositionalFile.size(&self)
{
	$if env::WIN32:
		long size_in_bytes;
		if (!win32_get_file_size_ex((void*)self.native_handle, &size_in_bytes)) return io::GENERAL_ERROR~;
		return (ulong)size_in_bytes;
	$else
		// why lseek: it moves only this descriptor's cursor, which the reads below never use
		long size_in_bytes = posix_lseek((CInt)self.native_handle, 0, POSIX_SEEK_END);
		if (size_in_bytes < 0) return last_posix_fault()~;
		return (ulong)size_in_bytes;
	$endif
}

<*
 Fills `buffer` from `offset` on, reading again until it is full or the file ends, and returns how many bytes were
 read (less than buffer.len only at the end of the file). Safe to call from several threads at once.
 Zig: File.readPositionalAll.
*>
fn usz? PositionalFile.read_all_at(&self, char[] buffer, ulong offset)
{
	usz total_read = 0;
	while (total_read < (usz)buffer.len)
	{
		char[] rest = buffer[(sz)total_read..];
		$if env::WIN32:
			usz bytes_read = read_once_windows((void*)self.native_handle, rest, offset + total_read)!;
		$else
			usz bytes_read = read_once_posix((CInt)self.native_handle, rest, offset + total_read)!;
		$endif
		if (bytes_read == 0) break;
		total_read += bytes_read;
	}
	return total_read;
}
