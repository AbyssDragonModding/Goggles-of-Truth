// Starting the randomizer window on Windows, for goggles::launcher_flow (launcher_flow.c3, step 4). Zig started it
// with std.process.spawn(.{ .argv, .cwd = app_folder, .stdin/.stdout/.stderr = .ignore }); C3's process::spawn has no
// working folder, so this calls CreateProcessW itself: the launcher's folder as the window's working folder, the
// null device as its input and output, and Zig's names for CreateProcessW's errors (Io/Threaded.zig,
// windowsCreateProcess).
module goggles::launcher_flow @feat(WIN32);
import std::os::win32, std::core::string;

const uint WIN32_GENERIC_READ @local = 0x8000_0000;
const uint WIN32_GENERIC_WRITE @local = 0x4000_0000;
const uint WIN32_SHARE_READ_WRITE @local = 0x1 | 0x2;
const uint WIN32_OPEN_EXISTING @local = 3;
const uint WIN32_STARTF_USESTDHANDLES @local = 0x100;
const uint WIN32_CREATE_UNICODE_ENVIRONMENT @local = 0x400;
const uint WIN32_INFINITE_WAIT @local = 0xFFFF_FFFF;

struct Win32SecurityAttributes @local
{
	uint length;
	void* security_descriptor;
	CInt inherit_handle;
}

extern fn void* win32_create_file_w(Char16* name, uint access, uint share, Win32SecurityAttributes* security,
	uint creation, uint flags, void* template_file) @cname("CreateFileW") @local;
extern fn CInt win32_close_handle(void* handle) @cname("CloseHandle") @local;
extern fn uint win32_get_last_error() @cname("GetLastError") @local;
extern fn uint win32_wait_for_single_object(void* handle, uint milliseconds) @cname("WaitForSingleObject") @local;

<*
 The command line Windows gives the program: each part as it is, or in quotes when it has a space or a tab or is
 empty (a path never holds a quote). The window's command is its program's path alone.
*>
fn String windows_command_line(String[] command) @local
{
	DString line = dstring::temp_with_capacity(256);
	foreach (index, part : command)
	{
		if (index > 0) line.append_char(' ');
		bool needs_quotes = part.len == 0 || part.contains_char(' ') || part.contains_char('\t');
		if (needs_quotes) line.append_char('"');
		line.append(part);
		if (needs_quotes) line.append_char('"');
	}
	return line.str_view();
}

<* Zig's error name for a CreateProcessW failure (windowsCreateProcess's switch). *>
fn String create_process_failure_name(uint error_code) @local
{
	switch (error_code)
	{
		case 2:   // FILE_NOT_FOUND
		case 3:   // PATH_NOT_FOUND
		case 267: // DIRECTORY (the working folder isn't one)
			return "FileNotFound";
		case 5: return "AccessDenied";
		case 123: return "InvalidName";
		case 206: return "NameTooLong";
		case 32: return "FileBusy";
		case 1455: return "SystemResources";
		// the errors the CRT maps to ENOEXEC, and EXE_MACHINE_TYPE_MISMATCH
		case 11:
		case 188..202:
		case 216:
			return "InvalidExe";
		default: return "Unexpected";
	}
}

<* The real `ProgramStarter`: CreateProcessW in `working_folder`, with the null device as input and output. *>
fn String start_program_in_folder(String[] command, String working_folder, bool wait) => @pool()
{
	if (command.len == 0) return "FileNotFound";
	// Zig: a path that isn't valid WTF-8
	WString? program_wide = command[0].to_temp_wstring();
	if (catch program_wide) return "InvalidWtf8";
	WString? command_line_wide = windows_command_line(command).to_temp_wstring();
	if (catch command_line_wide) return "InvalidWtf8";
	WString? folder_wide = working_folder.to_temp_wstring();
	if (catch folder_wide) return "InvalidWtf8";

	// Zig's `.ignore`: the null device, inherited by the window
	Win32SecurityAttributes inheritable = { .length = Win32SecurityAttributes::size, .inherit_handle = 1 };
	void* null_device = win32_create_file_w("NUL".to_temp_wstring()!!, WIN32_GENERIC_READ | WIN32_GENERIC_WRITE,
		WIN32_SHARE_READ_WRITE, &inheritable, WIN32_OPEN_EXISTING, 0, null);
	if (null_device == win32::INVALID_HANDLE_VALUE) return create_process_failure_name(win32_get_last_error());
	defer win32_close_handle(null_device);

	Win32_STARTUPINFOW start_info = {
		.cb = Win32_STARTUPINFOW::size,
		.dwFlags = WIN32_STARTF_USESTDHANDLES,
		.hStdInput = null_device,
		.hStdOutput = null_device,
		.hStdError = null_device,
	};
	Win32_PROCESS_INFORMATION process_info;
	if (!win32::createProcessW(program_wide, (Win32_LPWSTR)command_line_wide, null, null, 1,
		WIN32_CREATE_UNICODE_ENVIRONMENT, null, folder_wide, &start_info, &process_info))
	{
		return create_process_failure_name(win32_get_last_error());
	}
	win32_close_handle(process_info.hThread);
	// why: Zig ignored the wait's result (`_ = child.wait(io) catch {}`)
	if (wait) win32_wait_for_single_object(process_info.hProcess, WIN32_INFINITE_WAIT);
	win32_close_handle(process_info.hProcess);
	return "";
}
