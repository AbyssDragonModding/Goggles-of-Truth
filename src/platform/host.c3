// What differs between the operating systems the randomizer runs on (Windows, Linux, macOS), in one place
// (Zig src/platform/host.zig).
//
// AGENTS.md: OS-specific code is kept inside the platform modules. The rest of the program asks here instead of
// checking env::WIN32 / env::DARWIN itself, so every difference between the systems can be found and changed in this
// file (and in the other platform modules: env, longshot and saves).
//
// Everything here is a compile-time constant, so callers can branch on it with `$if` / `$switch` and the code for the
// other systems is never compiled (as Zig's comptime `switch (host.host_system)` does).
module goggles::platform::host;

<* The operating systems the program is built for, as far as the program's behaviour differs between them. *>
enum HostSystem : char
{
	WINDOWS,
	MACOS,
	// Linux and every other Unix-like system.
	OTHER_UNIX,
}

<* The system this build runs on. Zig: `host_system`. *>
const HostSystem HOST_SYSTEM = env::WIN32 ? HostSystem.WINDOWS : (env::DARWIN ? HostSystem.MACOS : HostSystem.OTHER_UNIX);

<* The separator the system writes between folder names: '\' on Windows, '/' elsewhere. Zig: `native_path_separator`. *>
const char NATIVE_PATH_SEPARATOR = HOST_SYSTEM == WINDOWS ? '\\' : '/';

<*
 Whether paths start with a drive letter ("D:") or a network share ("\\server") instead of a single "/".
 Zig: `paths_have_drive_prefix`.
*>
const bool PATHS_HAVE_DRIVE_PREFIX = HOST_SYSTEM == WINDOWS;

<*
 Whether the default file system ignores letter case in names (Windows' NTFS and macOS' APFS do; Linux' don't),
 so "D:/Games" and "d:/games" are the same folder. Zig: `file_names_ignore_case`.
*>
const bool FILE_NAMES_IGNORE_CASE = HOST_SYSTEM == WINDOWS || HOST_SYSTEM == MACOS;

<*
 Whether the window runs from a macOS application bundle (X.app/Contents/MacOS), whose own folder must not be
 written to. Zig: `runs_from_app_bundle`.
*>
const bool RUNS_FROM_APP_BUNDLE = HOST_SYSTEM == MACOS;

<* The program that opens a folder in the system's file manager. Zig: `folder_opener_command`. *>
const String FOLDER_OPENER_COMMAND = HOST_SYSTEM == WINDOWS ? "explorer" : (HOST_SYSTEM == MACOS ? "open" : "xdg-open");

<*
 The file dialog pattern of program files (Launch Game's emulator Browse). Zero-terminated, as the file dialog takes
 a C string. Zig: `program_file_patterns`.
*>
const ZString PROGRAM_FILE_PATTERNS = HOST_SYSTEM == WINDOWS ? "*.exe" : (HOST_SYSTEM == MACOS ? "*.app" : "*");
