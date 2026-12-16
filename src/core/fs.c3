// goggles::core::fs: file system helpers with one short list of faults. Translated from Zig src/core/fs.zig
// (release 0.8.9); the path text rules (join, dirname, basename, resolving, same_path, is_inside) are in
// src/core/fs_paths.c3, the system calls that differ between Windows and Linux/macOS in
// src/platform/native_files.c3.
//
// Paths are absolute or relative to the current folder, with the platform's separators (or "/", which Windows also
// accepts). Every failure is one of this module's five faults, so callers have one short list of failure modes.
//
// Zig passed an `Fs` value (holding std.Io) to every caller; C3 needs no I/O handle, so the methods are plain
// functions: Zig `fs.readAll(allocator, path)` is `fs::read_all(allocator, path)`. Zig functions that returned null
// when a path couldn't be read (mtime, fileStamp, fileSize) return an optional here: `fs::file_size(path) ?? 0`.
module goggles::core::fs;
import goggles::platform::native_files;
import std::io, std::sort;

// Zig: FsError.
excuse
{
	// Nothing at the path, or a file where a folder was expected (Zig: FileNotFound, NotDir).
	NOT_FOUND,
	// No permission, or another program holds the file (Zig: AccessDenied, PermissionDenied, FileBusy).
	ACCESS_DENIED,
	// Something is already at the path (Zig: PathAlreadyExists).
	ALREADY_EXISTS,
	// Every other failure.
	IO_FAILED,
	OUT_OF_MEMORY,
}

<* The fault of this module for a fault from the system calls (Zig: mapError). *>
fn fault map_error(fault failure) @local
{
	switch (failure)
	{
		case NOT_FOUND:
		case ACCESS_DENIED:
		case ALREADY_EXISTS:
		case IO_FAILED:
		case OUT_OF_MEMORY:
			return failure;
		case io::FILE_NOT_FOUND:
		case io::FILE_NOT_DIR:
			return NOT_FOUND;
		case io::NO_PERMISSION:
			return ACCESS_DENIED;
		case io::ALREADY_EXISTS:
			return ALREADY_EXISTS;
		case mem::OUT_OF_MEMORY:
			return OUT_OF_MEMORY;
		default:
			return IO_FAILED;
	}
}

<*
 The fault for a failed open of `path`. Why: Windows refuses to open a folder as a file with "access denied", where
 Zig reported IsDir (an IO_FAILED); the folder check keeps the two systems giving the same fault.
*>
fn fault map_open_error(fault failure, String path) @local
{
	if (failure == io::NO_PERMISSION && is_dir(path)) return IO_FAILED;
	return map_error(failure);
}

<* What is at a path. Zig: `Kind`. *>
enum PathKind : char
{
	FILE,
	DIRECTORY,
	// A device, pipe, socket, ...
	OTHER,
	// Nothing, or the path can't be read.
	MISSING,
}

<* When a file was last written and how big it is (fs::file_stamp). Zig: `FileStamp`. *>
struct FileStamp
{
	// Nanoseconds since 1970 (Zig: i96).
	int128 modified_nanoseconds;
	ulong size;
}

<* Zig: `FileStamp.eql`. *>
fn bool FileStamp.equals(self, FileStamp other)
{
	return self.modified_nanoseconds == other.modified_nanoseconds && self.size == other.size;
}

// ---------------------------------------------------------------------------------------------------------------------
// Looking at paths
// ---------------------------------------------------------------------------------------------------------------------

<* What is at `path` (following links). Zig: `kindOf`. *>
fn PathKind kind_of(String path)
{
	if (path.len == 0) return MISSING;
	NativeFileStatus? status = native_files::status_of(path, true);
	if (catch status) return MISSING;
	switch (status.kind)
	{
		case FILE: return FILE;
		case DIRECTORY: return DIRECTORY;
		default: return OTHER;
	}
}

<* Zig: `isFile`. *>
fn bool is_file(String path) => kind_of(path) == FILE;

<* Zig: `isDir`. *>
fn bool is_dir(String path) => kind_of(path) == DIRECTORY;

<* Zig: `exists`. *>
fn bool exists(String path) => kind_of(path) != MISSING;

<*
 Whether `path` itself is a link (a symbolic link, or on Windows a junction) rather than a regular file or folder.
 The link isn't followed. Zig: `isLink`.
*>
fn bool is_link(String path)
{
	if (path.len == 0) return false;
	NativeFileStatus? status = native_files::status_of(path, false);
	if (catch status) return false;
	return status.kind == LINK;
}

<* Modification time in nanoseconds since 1970; a fault when the path can't be read (Zig: `mtime`, null). *>
fn int128? modified_time(String path)
{
	NativeFileStatus? status = native_files::status_of(path, true);
	if (catch failure = status) return map_error(failure)~;
	return status.modified_nanoseconds;
}

<*
 A file's modification time and size from one look; a fault when the path can't be read (Zig: `fileStamp`, null).
 Two stamps that are equal say the file wasn't written in between (as far as the file system's clock can tell).
*>
fn FileStamp? file_stamp(String path)
{
	NativeFileStatus? status = native_files::status_of(path, true);
	if (catch failure = status) return map_error(failure)~;
	return { .modified_nanoseconds = status.modified_nanoseconds, .size = status.size_in_bytes };
}

<* A file's size in bytes; a fault when the path can't be read (Zig: `fileSize`, null). *>
fn ulong? file_size(String path)
{
	NativeFileStatus? status = native_files::status_of(path, true);
	if (catch failure = status) return map_error(failure)~;
	return status.size_in_bytes;
}

<* Sets a file's modification time to now (the cache keeps the files used last). Zig: `touch`. *>
fn void? touch(String path)
{
	if (catch failure = native_files::set_times_to_now(path)) return map_error(failure)~;
}

// ---------------------------------------------------------------------------------------------------------------------
// Reading and writing
// ---------------------------------------------------------------------------------------------------------------------

<* The whole file, allocated with `allocator` (free with `allocator`). Zig: `readAll`. *>
fn char[]? read_all(Allocator allocator, String path)
{
	// why: a folder opens fine on Linux, and some filesystems (ext4 with hashed folders) give it a size near the
	// largest long, which the allocation below can't meet. Zig answered IsDir (IO_FAILED) before reading.
	if (is_dir(path)) return IO_FAILED~;
	File? file = file::open(path, "rb");
	if (catch failure = file) return map_open_error(failure, path)~;
	defer (void)file.close();
	long? length = file.size();
	if (catch failure = length) return map_error(failure)~;
	if (length > sz::max) return OUT_OF_MEMORY~;
	char[] contents = alloc::alloc_array(allocator, char, (sz)length);
	sz filled = 0;
	// why: read until the end rather than trusting the size alone, as Zig's readFileAlloc did
	while (filled < contents.len)
	{
		sz? read_count = file.read(contents[filled..]);
		if (catch failure = read_count)
		{
			alloc::free(allocator, contents.ptr);
			return map_error(failure)~;
		}
		if (read_count == 0) break;
		filled += read_count;
	}
	return contents[:filled];
}

<* Up to `buffer.len` bytes from the start of a file (fewer when the file is shorter). Zig: `readStart`. *>
fn char[]? read_start(String path, char[] buffer)
{
	File? file = file::open(path, "rb");
	if (catch failure = file) return map_open_error(failure, path)~;
	defer (void)file.close();
	sz filled = 0;
	while (filled < buffer.len)
	{
		sz? read_count = file.read(buffer[filled..]);
		if (catch failure = read_count) return map_error(failure)~;
		if (read_count == 0) break;
		filled += read_count;
	}
	return buffer[:filled];
}

<* Writes `data` to `path`, replacing it; the folder must exist. Zig: `writeAll`. *>
fn void? write_all(String path, char[] data)
{
	File? file = file::open(path, "wb");
	if (catch failure = file) return map_open_error(failure, path)~;
	if (catch failure = io::write_all(&file, data))
	{
		(void)file.close();
		return map_error(failure)~;
	}
	if (catch failure = file.close()) return map_error(failure)~;
}

<*
 Writes `data` to `path` as a program the user can run (a shell script on Linux and macOS: rwxr-xr-x). On Windows,
 where files have no execute bit, the same as `write_all`. Zig: `writeExecutable`.
*>
fn void? write_executable(String path, char[] data)
{
	write_all(path, data)!;
	$if native_files::FILES_HAVE_EXECUTE_BIT:
		if (catch failure = native_files::set_permission_bits(path, 0o755)) return map_error(failure)~;
	$endif
}

<* Writes through a temporary file and a rename, so a crash never leaves half a file. Zig: `writeAtomic`. *>
fn void? write_atomic(String path, char[] data)
{
	return write_atomic_through(path, data, ".tmp");
}

<*
 `write_atomic` with the temporary file named `path` + `temporary_suffix`. Why: a file that two programs write
 (checklist.toml: the window and the in-game overlay) needs one temporary file per writer, or one program can rename
 the other's half-written temporary file into place. Zig: `writeAtomicThrough` (which took an allocator for the
 temporary name; here it is scratch memory).
*>
fn void? write_atomic_through(String path, char[] data, String temporary_suffix) => @pool()
{
	String temporary_path = path.tconcat(temporary_suffix);
	write_all(temporary_path, data)!;
	rename(temporary_path, path)!;
}

// ---------------------------------------------------------------------------------------------------------------------
// Folders, renaming, deleting, copying
// ---------------------------------------------------------------------------------------------------------------------

<* Creates a folder and every missing parent. Zig: `makePath`. *>
fn void? make_path(String path)
{
	if (is_dir(path)) return;
	fault failure = @catch(native_files::make_folder(path));
	if (!failure) return;
	if (failure == io::FILE_NOT_FOUND)
	{
		// the parent is missing: make it, then this folder
		String parent = dirname(path);
		if (parent.len == 0 || parent.len == path.len) return NOT_FOUND~;
		make_path(parent)!;
		failure = @catch(native_files::make_folder(path));
		if (!failure) return;
	}
	// why: another program may have made it in between; a file in the way is Zig's NotDir (NOT_FOUND)
	if (failure == io::ALREADY_EXISTS) return is_dir(path) ? (void)0 : NOT_FOUND~;
	return map_error(failure)~;
}

<* Renames a file or folder, replacing a file at `new_path`. Zig: `rename`. *>
fn void? rename(String old_path, String new_path)
{
	if (catch failure = native_files::rename_replacing(old_path, new_path)) return map_error(failure)~;
}

<* Deletes a file (not a folder). Zig: `deleteFile`. *>
fn void? delete_file(String path)
{
	if (catch failure = native_files::delete_file(path))
	{
		// why: Windows refuses to delete a folder as a file with "access denied", where Zig reported IsDir
		if (failure == io::NO_PERMISSION || failure == io::FILE_IS_DIR)
		{
			NativeFileStatus? status = native_files::status_of(path, false);
			if (try status && status.kind == DIRECTORY) return IO_FAILED~;
		}
		return map_error(failure)~;
	}
}

<*
 Deletes a file or a whole folder. A link is deleted itself, never what it points to; nothing at `path` is not a
 failure. Zig: `deleteTree`.
*>
fn void? delete_tree(String path)
{
	NativeFileStatus? status = native_files::status_of(path, false);
	if (catch failure = status)
	{
		if (failure == io::FILE_NOT_FOUND) return;
		return map_error(failure)~;
	}
	switch (status.kind)
	{
		case LINK:
			if (catch failure = native_files::delete_link(path)) return map_error(failure)~;
		case DIRECTORY:
			@pool()
			{
				String[]? names = native_files::list_names(tmem, path);
				if (catch failure = names) return map_error(failure)~;
				foreach (name : names) delete_tree(join(tmem, path, name))!;
			};
			if (catch failure = native_files::delete_empty_folder(path)) return map_error(failure)~;
		default:
			delete_file(path)!;
	}
}

<* Copies a file (the destination's folder must exist), replacing `dest`. Zig: `copyFile`. *>
fn void? copy_file(String source, String dest) => @pool()
{
	File? input = file::open(source, "rb");
	if (catch failure = input) return map_open_error(failure, source)~;
	defer (void)input.close();
	uint? permission_bits = native_files::permission_bits_of(source);
	if (catch failure = permission_bits) return map_error(failure)~;

	// why: as Zig's copyFile, write a temporary file beside `dest` and rename it into place, so `dest` is never half
	// written
	String temporary_path = dest.tconcat(".copy.tmp");
	File? output = file::open(temporary_path, "wb");
	if (catch failure = output) return map_open_error(failure, temporary_path)~;
	defer catch (void)native_files::delete_file(temporary_path);

	char[] chunk = mem::temp_array(char, 64 * 1024);
	while (true)
	{
		sz? read_count = input.read(chunk);
		if (catch failure = read_count)
		{
			(void)output.close();
			return map_error(failure)~;
		}
		if (read_count == 0) break;
		if (catch failure = io::write_all(&output, chunk[:read_count]))
		{
			(void)output.close();
			return map_error(failure)~;
		}
	}
	if (catch failure = output.close()) return map_error(failure)~;
	$if native_files::FILES_HAVE_EXECUTE_BIT:
		if (catch failure = native_files::set_permission_bits(temporary_path, permission_bits)) return map_error(failure)~;
	$endif
	rename(temporary_path, dest)!;
}

<* Copies a folder and everything inside it. Zig: `copyTree` (which took an allocator for scratch names). *>
fn void? copy_tree(String source, String dest) => @pool()
{
	make_path(dest)!;
	String[] names = list_dir(tmem, source)!;
	foreach (name : names)
	{
		String from = join(tmem, source, name);
		String to = join(tmem, dest, name);
		if (is_dir(from))
		{
			copy_tree(from, to)!;
		}
		else
		{
			copy_file(from, to)!;
		}
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Listing folders
// ---------------------------------------------------------------------------------------------------------------------

<* The names in a folder (unsorted), each allocated with `allocator`. Free with `fs::free_names`. Zig: `listDir`. *>
fn String[]? list_dir(Allocator allocator, String path)
{
	String[]? names = native_files::list_names(allocator, path);
	if (catch failure = names) return map_error(failure)~;
	return names;
}

<* Like list_dir, sorted by name (byte order). Zig: `listDirSorted`. *>
fn String[]? list_dir_sorted(Allocator allocator, String path)
{
	String[] names = list_dir(allocator, path)!;
	sort_names(names);
	return names;
}

<* Frees a list from list_dir / list_dir_sorted. Zig: `freeNames`. *>
fn void free_names(Allocator allocator, String[] names)
{
	foreach (&name : names) name.free(allocator);
	alloc::free(allocator, names.ptr);
}

<* Byte order, shorter first when one name starts the other (Zig: std.mem.order(u8, a, b)). *>
fn int compare_names_by_bytes(String first_name, String second_name) @local
{
	sz shorter_length = min(first_name.len, second_name.len);
	for (sz index = 0; index < shorter_length; index++)
	{
		if (first_name[index] != second_name[index]) return first_name[index] < second_name[index] ? -1 : 1;
	}
	if (first_name.len == second_name.len) return 0;
	return first_name.len < second_name.len ? -1 : 1;
}

<* Sorts names in byte order. Zig: `sortNames`. *>
fn void sort_names(String[] names)
{
	quicksort(names, &compare_names_by_bytes);
}

// ---------------------------------------------------------------------------------------------------------------------
// Absolute paths
// ---------------------------------------------------------------------------------------------------------------------

<*
 The absolute form of `path` (resolved against the current folder; ".." and "." removed), allocated with
 `allocator`. Zig: `absolute`.
*>
fn String? absolute(Allocator allocator, String path) => @pool()
{
	Path? current_folder = path::tcwd();
	if (catch current_folder) return IO_FAILED~;
	String[] steps = { (String)current_folder, path };
	return resolve_for(NATIVE_PATH_STYLE, allocator, steps);
}
