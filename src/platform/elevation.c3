// Administrator rights for the launcher's updates (Zig src/platform/elevation.zig): whether the program folder can be
// written, and running the launcher again with administrator rights when it can't (an install in C:\Program Files,
// /opt or /Applications owned by another user).
//
// Each system has its own way, all kept in this module (AGENTS.md section 3: OS-specific code in a platform module):
//   - Windows: ShellExecuteExW with the "runas" verb, which shows the system's administrator prompt (UAC), then
//     waits for that copy of the launcher and reads its exit code (elevation_windows.c3).
//   - macOS: osascript's `do shell script ... with administrator privileges`, the system's password prompt.
//   - Linux: pkexec (polkit), the desktop's password prompt. Without pkexec, or when it can't ask (no polkit agent),
//     the launcher tells the player the command to run with sudo instead.
// The copy with administrator rights only installs (`--install-only`): the window is started by the launcher the
// player started, so it doesn't run as administrator.
//
// Zig's `error{OutOfMemory}` has no counterpart: C3's allocators stop the program when memory runs out. Zig's
// `String` (vendor/string) is DString here; the caller frees every DString it gets.
module goggles::platform::elevation;
import std::io, std::os, std::os::process, libc;
import goggles::platform::host;

enum FolderWriteAccess : char
{
	// the launcher can write the folder itself
	WRITABLE,
	// the folder belongs to the system or another user: administrator rights can write it
	NEEDS_ADMINISTRATOR,
	// the folder can't be written at all (a read-only disk or mount): administrator rights don't help
	READ_ONLY,
}

<* The file written (and deleted at once) to try the folder. *>
const String WRITE_PROBE_NAME @local = ".goggles-launcher-write-test";

const uint WIN32_GENERIC_WRITE @local @feat(WIN32) = 0x4000_0000;
const uint WIN32_SHARE_READ_WRITE_DELETE @local @feat(WIN32) = 0x1 | 0x2 | 0x4;
const uint WIN32_CREATE_ALWAYS @local @feat(WIN32) = 2;
const uint WIN32_FILE_ATTRIBUTE_NORMAL @local @feat(WIN32) = 0x80;
const uint WIN32_ERROR_ACCESS_DENIED @local @feat(WIN32) = 5;
extern fn void* win32_create_probe_file(WString path, uint desired_access, uint share_mode, void* security_attributes,
	uint creation_disposition, uint flags_and_attributes, void* template_file) @cname("CreateFileW") @local @feat(WIN32);
extern fn CInt win32_close_probe_file(void* handle) @cname("CloseHandle") @local @feat(WIN32);
extern fn uint win32_probe_error() @cname("GetLastError") @local @feat(WIN32);
extern fn CInt win32_delete_probe_file(WString path) @cname("DeleteFileW") @local @feat(WIN32);

const CInt POSIX_OPEN_CLOSE_ON_EXEC @local @feat(!WIN32) = env::LINUX ? 0x80000 : 0x100_0000;
extern fn CInt posix_open_probe_file(ZString path, CInt flags, ...) @cname("open") @local @feat(!WIN32);
extern fn CInt posix_unlink_probe_file(ZString path) @cname("unlink") @local @feat(!WIN32);

<*
 Whether `folder` can be written, found by creating and deleting a small file in it. Zig: `folderWriteAccess`
 (its createFile: replacing a file there, write access). Only "access denied" (and on Linux and macOS "not
 permitted") asks for administrator rights, and only a read-only file system is READ_ONLY; anything else (a full
 disk, a vanished folder) is WRITABLE: asking for rights won't fix it, the install reports it.
*>
fn FolderWriteAccess folder_write_access(String folder) => @pool()
{
	DString probe_path;
	probe_path.init(tmem);
	probe_path.append_string(folder);
	probe_path.append_char(host::NATIVE_PATH_SEPARATOR);
	probe_path.append_string(WRITE_PROBE_NAME);
	$if env::WIN32:
		WString? wide_path = probe_path.str_view().to_temp_wstring();
		// why: Zig's createFile failed with BadPathName for a path Windows can't take, which counts as writable
		if (catch wide_path) return WRITABLE;
		void* probe = win32_create_probe_file(wide_path, WIN32_GENERIC_WRITE, WIN32_SHARE_READ_WRITE_DELETE, null,
			WIN32_CREATE_ALWAYS, WIN32_FILE_ATTRIBUTE_NORMAL, null);
		if (probe == win32::INVALID_HANDLE_VALUE)
		{
			return win32_probe_error() == WIN32_ERROR_ACCESS_DENIED ? NEEDS_ADMINISTRATOR : WRITABLE;
		}
		win32_close_probe_file(probe);
		win32_delete_probe_file(wide_path);
	$else
		ZString path = probe_path.str_view().zstr_tcopy();
		CInt probe = posix_open_probe_file(path, libc::O_WRONLY | libc::O_CREAT | libc::O_TRUNC | POSIX_OPEN_CLOSE_ON_EXEC,
			(CInt)0o666);
		if (probe < 0)
		{
			switch (libc::errno())
			{
				case EACCES:
				case EPERM:
					return NEEDS_ADMINISTRATOR;
				case EROFS:
					return READ_ONLY;
				default:
					return WRITABLE;
			}
		}
		libc::close(probe);
		posix_unlink_probe_file(path);
	$endif
	return WRITABLE;
}

enum ElevatedRunOutcome : char
{
	// the copy with administrator rights ran and exited with `exit_code`
	FINISHED,
	// the player said no to the system's prompt (or closed it)
	DECLINED,
	// this system has no way the launcher can ask; `explanation` says what the player can do instead
	UNAVAILABLE,
}

<* What `run_with_administrator_rights` got (Zig: the union ElevatedRunResult). *>
struct ElevatedRunResult
{
	ElevatedRunOutcome outcome;
	// FINISHED: the exit code (Zig: `.finished`)
	char exit_code;
	// UNAVAILABLE: the text for the player, owned by the caller (Zig: `.unavailable`); empty otherwise
	DString explanation;
}

fn ElevatedRunResult finished_with(char exit_code) @private => { .outcome = FINISHED, .exit_code = exit_code };

fn ElevatedRunResult unavailable_because(DString explanation) @private => { .outcome = UNAVAILABLE, .explanation = explanation };

<*
 Runs `program` with `arguments` and administrator rights, after the system's prompt, and waits for it.
 The result's `explanation` text belongs to the caller (`allocator`).
*>
fn ElevatedRunResult run_with_administrator_rights(Allocator allocator, String program, String[] arguments)
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS:
			return run_elevated_windows(allocator, program, arguments);
		$case MACOS:
			return run_elevated_macos(allocator, program, arguments);
		$default:
			return run_elevated_linux(allocator, program, arguments);
	$endswitch
}

<* What to type in a terminal to run the update with administrator rights by hand (Linux and macOS). *>
fn DString manual_administrator_command(Allocator allocator, String program, String[] arguments)
{
	DString command;
	command.init(allocator);
	command.append_string("sudo ");
	append_shell_quoted(&command, program);
	foreach (argument : arguments)
	{
		command.append_char(' ');
		append_shell_quoted(&command, argument);
	}
	return command;
}

<* Appends `text` in single quotes for a POSIX shell ('it'\''s' for a quote inside). *>
fn void append_shell_quoted(DString* out, String text) @local
{
	out.append_char('\'');
	foreach (character : text)
	{
		if (character == '\'')
		{
			out.append_string(`'\''`);
		}
		else
		{
			out.append_char(character);
		}
	}
	out.append_char('\'');
}

// ----------------------------------------------------------------------------------------------------------- Windows

<*
 The command line of `arguments` for ShellExecuteExW: each one in double quotes, a quote inside doubled by a
 backslash (the rules of CommandLineToArgvW for arguments without trailing backslashes).
*>
fn DString windows_parameters(Allocator allocator, String[] arguments)
{
	DString parameters;
	parameters.init(allocator);
	foreach (index, argument : arguments)
	{
		if (index > 0) parameters.append_char(' ');
		parameters.append_char('"');
		foreach (character : argument)
		{
			if (character == '"')
			{
				parameters.append_string(`\"`);
			}
			else
			{
				parameters.append_char(character);
			}
		}
		parameters.append_char('"');
	}
	return parameters;
}

// ----------------------------------------------------------------------------------------------------------- macOS

<* Appends `text` as an AppleScript string literal ("..." with \ and " escaped). *>
fn void append_apple_script_string(DString* out, String text) @local
{
	out.append_char('"');
	foreach (character : text)
	{
		if (character == '"' || character == '\\') out.append_char('\\');
		out.append_char(character);
	}
	out.append_char('"');
}

<*
 The AppleScript that runs the command with the system's password prompt:
 do shell script (quoted form of "<program>") & " " & (quoted form of "<argument>") ... with administrator privileges
*>
fn DString macos_administrator_script(Allocator allocator, String program, String[] arguments)
{
	DString script;
	script.init(allocator);
	script.append_string("do shell script (quoted form of ");
	append_apple_script_string(&script, program);
	script.append_string(")");
	foreach (argument : arguments)
	{
		script.append_string(` & " " & (quoted form of `);
		append_apple_script_string(&script, argument);
		script.append_string(")");
	}
	script.append_string(" with administrator privileges");
	return script;
}

<* A file descriptor reading nothing, for a program's standard input (Zig: `.stdin = .ignore`, /dev/null). *>
fn CInt open_null_input() @local @feat(!WIN32)
{
	return posix_open_probe_file("/dev/null", libc::O_RDONLY | POSIX_OPEN_CLOSE_ON_EXEC);
}

fn ElevatedRunResult run_elevated_macos(Allocator allocator, String program, String[] arguments) @local @feat(!WIN32)
	=> @pool()
{
	DString script = macos_administrator_script(tmem, program, arguments);
	String[3] command_line = { "/usr/bin/osascript", "-e", script.str_view() };
	CInt null_input = open_null_input();
	if (null_input < 0) return unavailable_because(manual_command_text(allocator, program, arguments));
	defer libc::close(null_input);
	// standard output and error stay the launcher's (Zig's spawn inherited them)
	Process? child = process::spawn(&command_line, SpawnOptions.INHERIT_ENV, {}, process::bind(null_input),
		process::INHERIT, process::INHERIT);
	if (catch child) return unavailable_because(manual_command_text(allocator, program, arguments));
	defer (void)child.destroy();
	CInt? exit_code = child.join();
	if (catch exit_code) return unavailable_because(manual_command_text(allocator, program, arguments));
	// osascript exits with 1 both when the player cancels the prompt and when the command fails; the launcher checks
	// the folder afterwards either way. (A program stopped by a signal: 1, as C3's join reports it.)
	return finished_with((char)exit_code);
}

// ----------------------------------------------------------------------------------------------------------- Linux

// pkexec's exit codes when it didn't run the program (polkit docs): 126 the player dismissed the prompt or wasn't
// allowed, 127 no polkit agent could ask
const char PKEXEC_DISMISSED @local = 126;
const char PKEXEC_NOT_AUTHORIZED @local = 127;

fn ElevatedRunResult run_elevated_linux(Allocator allocator, String program, String[] arguments) @local @feat(!WIN32)
	=> @pool()
{
	String[] command_line = alloc::new_array(tmem, String, arguments.len + 2);
	command_line[0] = "pkexec";
	command_line[1] = program;
	command_line[2..] = arguments[..];
	// the password prompt may be pkexec's own text prompt: standard input, output and error stay the launcher's
	Process? child = process::spawn(command_line, SpawnOptions.INHERIT_ENV | SpawnOptions.INHERIT_STDIO);
	if (catch child) return unavailable_because(manual_command_text(allocator, program, arguments));
	defer (void)child.destroy();
	CInt? exit_code = child.join();
	if (catch exit_code) return unavailable_because(manual_command_text(allocator, program, arguments));
	switch ((char)exit_code)
	{
		case PKEXEC_DISMISSED:
			return { .outcome = DECLINED };
		case PKEXEC_NOT_AUTHORIZED:
			return unavailable_because(manual_command_text(allocator, program, arguments));
		default:
			return finished_with((char)exit_code);
	}
}

<* The explanation when the system's prompt can't be used: the command to type in a terminal. *>
fn DString manual_command_text(Allocator allocator, String program, String[] arguments) => @pool()
{
	DString command = manual_administrator_command(tmem, program, arguments);
	DString text;
	text.init(allocator);
	text.appendf("The system's password prompt isn't available. To install the update, open a terminal and run:\n  %s\nor move the randomizer's folder somewhere you can write (your home folder, for example).", command.str_view());
	return text;
}
