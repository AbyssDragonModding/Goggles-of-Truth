// Where this program is: its own path and folder (Zig std.process.executablePathAlloc / executableDirPathAlloc).
// The command-line tool keeps its files there (user_settings.toml, the cache, the Mod Manager's mods, crash_logs),
// as the Zig one did. Each system has its own way to ask: Windows' GetModuleFileNameW, Linux's /proc/self/exe, macOS'
// _NSGetExecutablePath with the links resolved. (src/launcher.c3 has the same lookup for the launcher's own use.)
module goggles::platform::executable;
import goggles::core::fs, goggles::platform::env;
import std::io, std::os, libc;

extern fn uint win32_get_module_file_name_w(void* module_handle, Char16* buffer, uint size) @cname("GetModuleFileNameW") @local @feat(WIN32);
extern fn ZString posix_realpath(ZString path, char* resolved) @cname("realpath") @local @feat(!WIN32);

<*
 This program's own path, allocated with `allocator`. Faults `io::FILE_NOT_FOUND` when the system can't say.

 @param allocator : "for the path"
*>
fn String? own_path(Allocator allocator) => @pool()
{
	$switch:
		$case env::WIN32:
			for (uint capacity = 512; capacity <= 32768; capacity *= 2)
			{
				Char16[] buffer = mem::temp_array(Char16, capacity);
				uint length = win32_get_module_file_name_w(null, buffer.ptr, capacity);
				if (length == 0) return io::FILE_NOT_FOUND~;
				// a full buffer means the path was cut: try a bigger one. The path is WTF-8, as Zig's.
				// (wtf16_to_wtf8 gives a DString's view in tmem: copied out.)
				if (length < capacity) return env::wtf16_to_wtf8(tmem, buffer[:length]).copy(allocator);
			}
			return io::FILE_NOT_FOUND~;
		$case env::DARWIN:
			String path = darwin::executable_path()!;
			char[4096] resolved;
			if (!posix_realpath(path.zstr_tcopy(), &resolved)) return io::FILE_NOT_FOUND~;
			return ((ZString)&resolved).str_view().copy(allocator);
		$default:
			char[4096] link_target;
			sz length = libc::readlink("/proc/self/exe", &link_target, link_target.len);
			if (length <= 0 || length >= link_target.len) return io::FILE_NOT_FOUND~;
			return ((String)link_target[:length]).copy(allocator);
	$endswitch
}

<*
 The folder this program is in, allocated with `allocator`; "." when the system can't say (Zig's command-line tool:
 `executableDirPathAlloc(...) catch "."`).

 @param allocator : "for the folder's path"
*>
fn String own_folder_or_current(Allocator allocator) => @pool()
{
	String? path = own_path(tmem);
	if (catch path) return ".".copy(allocator);
	String folder = fs::dirname(path);
	if (folder.len == 0) return ".".copy(allocator);
	return folder.copy(allocator);
}
