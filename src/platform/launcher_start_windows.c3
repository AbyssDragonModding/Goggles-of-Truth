// Starting Launch Game's program on Windows, for goggles::platform::launcher (launcher.c3, `launch`). Zig started it
// with std.process.spawn(.{ .argv, .cwd = .{ .path = working_dir }, .environ_map, .stdin/.stdout/.stderr = .ignore });
// C3's process::spawn has neither a working folder nor an environment of its own, so this calls CreateProcessW itself
// the way Zig 0.17's processSpawnWindows does (std/Io/Threaded.zig):
//   - the command line is Zig's argvToCommandLineWindows (the program in quotes when it has a space or a control
//     character, and refused when it has a quote; the other arguments quoted with backslashes doubled before a quote);
//   - the null device as input and output, handles inherited, CREATE_UNICODE_ENVIRONMENT;
//   - a program path that isn't absolute is found from the working folder (Zig: "the cwd provided by options is in
//     effect when choosing the executable path");
//   - the environment block (when the overlay needs one) is "NAME=value" entries, WTF-8 turned into UTF-16.
// Differences from Zig: Zig also looked for the program with each PATHEXT extension and ran .bat/.cmd files through
// cmd.exe; here CreateProcessW gets the path as it is (Launch Game's programs are .exe files). The environment block's
// names are as EnvironmentVariables keeps them (A-Z upper case, sorted), where Zig kept each name's own case and
// order; Windows looks variable names up ignoring case.
module goggles::platform::launcher @feat(WIN32);
import std::os::win32, std::core::string, std::collections::list;
import goggles::core::fs, goggles::platform::env;

const uint WIN32_GENERIC_READ @local = 0x8000_0000;
const uint WIN32_GENERIC_WRITE @local = 0x4000_0000;
const uint WIN32_SHARE_READ_WRITE @local = 0x1 | 0x2;
const uint WIN32_OPEN_EXISTING @local = 3;
const uint WIN32_STARTF_USESTDHANDLES @local = 0x100;
const uint WIN32_CREATE_UNICODE_ENVIRONMENT @local = 0x400;

struct Win32SecurityAttributes @local
{
	uint length;
	void* security_descriptor;
	CInt inherit_handle;
}

extern fn void* win32_create_file_w(Char16* name, uint access, uint share, Win32SecurityAttributes* security,
	uint creation, uint flags, void* template_file) @cname("CreateFileW") @local;
extern fn CInt win32_close_handle(void* handle) @cname("CloseHandle") @local;

excuse INVALID_WTF8 @local, INVALID_FIRST_ARGUMENT @local;

<*
 Appends `text` (WTF-8: UTF-8 that may hold unpaired surrogates, as Zig's wtf8ToWtf16Le takes) to `out` as UTF-16.
 INVALID_WTF8 when it isn't WTF-8.
*>
fn void? append_wtf8_as_utf16(List{Char16}* out, String text) @local
{
	usz i = 0;
	while (i < text.len)
	{
		char lead = text[i];
		uint code_point;
		usz length;
		switch
		{
			case lead < 0x80:
				code_point = lead;
				length = 1;
			case lead >= 0xC2 && lead <= 0xDF:
				code_point = lead & 0x1F;
				length = 2;
			case lead >= 0xE0 && lead <= 0xEF:
				code_point = lead & 0x0F;
				length = 3;
			case lead >= 0xF0 && lead <= 0xF4:
				code_point = lead & 0x07;
				length = 4;
			default:
				return INVALID_WTF8~;
		}
		if (i + length > text.len) return INVALID_WTF8~;
		for (usz k = 1; k < length; k++)
		{
			char continuation = text[i + k];
			if (continuation & 0xC0 != 0x80) return INVALID_WTF8~;
			code_point = (code_point << 6) | (continuation & 0x3F);
		}
		// overlong forms and values past U+10FFFF
		if ((length == 3 && code_point < 0x800) || (length == 4 && (code_point < 0x10000 || code_point > 0x10FFFF)))
		{
			return INVALID_WTF8~;
		}
		if (code_point >= 0x10000)
		{
			code_point -= 0x10000;
			out.push((Char16)(0xD800 + (code_point >> 10)));
			out.push((Char16)(0xDC00 + (code_point & 0x3FF)));
		}
		else
		{
			out.push((Char16)code_point);
		}
		i += length;
	}
}

<* `text` as a zero-ended UTF-16 string in scratch memory. *>
fn Char16*? temp_wide(String text) @local
{
	List{Char16} wide;
	wide.init(tmem, text.len + 1);
	append_wtf8_as_utf16(&wide, text)!;
	wide.push(0);
	return wide.entries;
}

<* Zig's argvToCommandLineWindows (see the top of this file). INVALID_FIRST_ARGUMENT for a program with a quote. *>
fn String? windows_command_line(String[] argv)
{
	DString line = dstring::temp_with_capacity(256);
	if (argv.len == 0) return line.str_view();
	String first = argv[0];
	bool first_needs_quotes = first.len == 0;
	foreach (c : first)
	{
		if (c <= ' ') first_needs_quotes = true;
		if (c == '"') return INVALID_FIRST_ARGUMENT~;
	}
	if (first_needs_quotes) line.append_char('"');
	line.append(first);
	if (first_needs_quotes) line.append_char('"');
	foreach (argument : argv[1..])
	{
		line.append_char(' ');
		bool needs_quotes = argument.len == 0;
		foreach (c : argument) if (c <= ' ' || c == '"') needs_quotes = true;
		if (!needs_quotes)
		{
			line.append(argument);
			continue;
		}
		line.append_char('"');
		usz backslash_count = 0;
		foreach (c : argument)
		{
			switch (c)
			{
				case '\\':
					backslash_count++;
				case '"':
					for (usz k = 0; k < backslash_count * 2 + 1; k++) line.append_char('\\');
					line.append_char('"');
					backslash_count = 0;
				default:
					for (usz k = 0; k < backslash_count; k++) line.append_char('\\');
					line.append_char(c);
					backslash_count = 0;
			}
		}
		for (usz k = 0; k < backslash_count * 2; k++) line.append_char('\\');
		line.append_char('"');
	}
	return line.str_view();
}

<* Zig's std.fs.path.isAbsoluteWindows: "\x", "/x", or a drive letter followed by a separator. *>
fn bool is_absolute_windows_path(String path) @local
{
	if (path.len == 0) return false;
	if (path[0] == '\\' || path[0] == '/') return true;
	return path.len >= 3 && path[1] == ':' && (path[2] == '\\' || path[2] == '/');
}

<* Byte order (std.mem.order): whether `a` comes before `b`. *>
fn bool sorts_before(String a, String b) @local
{
	usz shorter = a.len < b.len ? a.len : b.len;
	for (usz i = 0; i < shorter; i++)
	{
		if (a[i] != b[i]) return a[i] < b[i];
	}
	return a.len < b.len;
}

struct EnvironmentEntry @local
{
	String name;
	String value;
}

<*
 "NAME=value" entries sorted by name (Windows expects the block sorted: the CreateProcess documentation), each ended
 by a 0, the block by one more (two for an empty block, as Zig writes it).
*>
fn Char16*? windows_environment_block(EnvironmentVariables* variables) @local
{
	List{EnvironmentEntry} entries;
	entries.init(tmem, variables.count());
	variables.value_by_lookup_name.@each(; String name, String value)
	{
		entries.push({ .name = name, .value = value });
	};
	// insertion sort by name, in byte order (names are upper case here, so this is Windows' case-blind order)
	EnvironmentEntry[] sorted = entries.array_view();
	for (usz i = 1; i < sorted.len; i++)
	{
		EnvironmentEntry moving = sorted[i];
		usz j = i;
		while (j > 0 && sorts_before(moving.name, sorted[j - 1].name))
		{
			sorted[j] = sorted[j - 1];
			j--;
		}
		sorted[j] = moving;
	}
	List{Char16} block;
	block.init(tmem, 4096);
	foreach (entry : sorted)
	{
		append_wtf8_as_utf16(&block, entry.name)!;
		block.push('=');
		append_wtf8_as_utf16(&block, entry.value)!;
		block.push(0);
	}
	block.push(0);
	if (sorted.len == 0) block.push(0);
	return block.entries;
}

<*
 Starts `argv` in `working_dir` with the null device as its input and output, not waited for; `variables` is its
 environment (null: this process's own). False when it can't be started (Zig: error.LaunchFailed).
*>
fn bool start_detached_program(String[] argv, String working_dir, EnvironmentVariables* variables) @private => @pool()
{
	if (argv.len == 0 || argv[0].len == 0) return false;
	String application = is_absolute_windows_path(argv[0]) ? argv[0] : fs::join(tmem, working_dir, argv[0]);
	Char16*? application_wide = temp_wide(application);
	if (catch application_wide) return false;
	String? command_line = windows_command_line(argv);
	if (catch command_line) return false;
	Char16*? command_line_wide = temp_wide(command_line);
	if (catch command_line_wide) return false;
	Char16*? folder_wide = temp_wide(working_dir);
	if (catch folder_wide) return false;
	Char16* environment_block = null;
	if (variables != null)
	{
		Char16*? block = windows_environment_block(variables);
		if (catch block) return false;
		environment_block = block;
	}

	// Zig's `.ignore`: the null device, inherited by the program
	Win32SecurityAttributes inheritable = { .length = Win32SecurityAttributes::size, .inherit_handle = 1 };
	void* null_device = win32_create_file_w(temp_wide("NUL")!!, WIN32_GENERIC_READ | WIN32_GENERIC_WRITE,
		WIN32_SHARE_READ_WRITE, &inheritable, WIN32_OPEN_EXISTING, 0, null);
	if (null_device == win32::INVALID_HANDLE_VALUE) return false;
	defer win32_close_handle(null_device);

	Win32_STARTUPINFOW start_info = {
		.cb = Win32_STARTUPINFOW::size,
		.dwFlags = WIN32_STARTF_USESTDHANDLES,
		.hStdInput = null_device,
		.hStdOutput = null_device,
		.hStdError = null_device,
	};
	Win32_PROCESS_INFORMATION process_info;
	if (!win32::createProcessW(application_wide, command_line_wide, null, null, 1,
		WIN32_CREATE_UNICODE_ENVIRONMENT, environment_block, folder_wide, &start_info, &process_info))
	{
		return false;
	}
	// Zig dropped the child without waiting: the game runs on after the randomizer closes
	win32_close_handle(process_info.hThread);
	win32_close_handle(process_info.hProcess);
	return true;
}
