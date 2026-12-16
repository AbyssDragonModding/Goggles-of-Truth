// Crash logs (Zig src/core/crashlog.zig): when the program crashes (a panic, or a crash the system reports: an
// invalid memory access, an illegal instruction, a stack overflow), a report is written to
// crash_logs/crash_<date>_<time>.txt next to the program, before the program stops. The report names the program, its
// version and build, the system, what went wrong and where (the stack trace, with file names and lines when the debug
// info is there: the .pdb next to the program on Windows). A player attaches that file to a bug report.
//
// How it is hooked in: the program calls `crashlog::install` once it knows the program's folder. That swaps C3's
// panic function (`builtin::panic`) for `on_panic` and has the platform module (src/platform/crash_hooks.c3) send
// system crashes to `on_system_crash`. After the report, the handler that was there before still runs: it prints the
// crash to the terminal and stops the program.
//
// How it differs from Zig, which declared its handlers in the program's root file (std.debug.FullPanic,
// root.debug.handleSegfault) so they were active from the start:
// - The hooks are installed by `install`. Zig's handlers wrote nothing before `install` either, so the same crashes
//   get reports.
// - The stack trace lines are C3's ("  in <function> (<file>:<line>)"), not Zig's.
// - A panic also names the source file, line and function C3 reports for it (the "At:" line), when it has them.
// - System crashes: see src/platform/crash_hooks.c3 (Windows reports only exceptions nothing handles).
module goggles::core::crashlog;
import std::io, std::io::file, std::io::path, std::os::backtrace, std::atomic::types, std::time;
import goggles::version, goggles::platform::host, goggles::platform::crash_hooks;

const String FOLDER_NAME = "crash_logs";

<*
 Called after the report is written, with its path (the window shows a message box). Runs while crashing: it must not
 depend on anything that may be broken.
*>
alias ReportWrittenCallback = fn void(String report_path);

<*
 The build mode as Zig names it (`@tagName(builtin.mode)`): "Debug" for `c3c build`, "ReleaseFast" for the GitHub
 release builds (O3 without safety checks), "ReleaseSafe" for optimized builds that keep them.
*>
const String BUILD_MODE_NAME = env::COMPILER_SAFE_MODE
	? (env::COMPILER_OPT_LEVEL == O0 ? "Debug" : "ReleaseSafe")
	: "ReleaseFast";

// the folder the program keeps its files in (Env.app_dir), copied: a crash may come after its owner is gone
char[crash_hooks::MAX_PATH_BYTES] app_folder_buffer @local;
sz app_folder_len @local = 0;
// "window" or "command-line tool"
String program_kind @local = "program";
ReportWrittenCallback after_report @local = null;
// set by the first crash: a crash while writing the report doesn't write another
Atomic{bool} already_crashing @local;
// the panic function that was there before `install`: it prints the panic and stops the program
PanicFn previous_panic @local = null;

// Report paths are built here, not on the stack: the crash may be a stack overflow. Only the first crash uses them.
char[crash_hooks::MAX_PATH_BYTES] crash_folder_buffer @local;
char[crash_hooks::MAX_PATH_BYTES] report_path_buffer @local;

<*
 Turns the crash reports on: they go to `<app_folder>/crash_logs`. `kind` is kept as given (a string literal), the
 folder is copied (cut to the longest path the system takes, as Zig does).
*>
fn void install(String app_folder, String kind, ReportWrittenCallback on_report_written = null)
{
	sz copied_len = min(app_folder.len, app_folder_buffer.len);
	app_folder_buffer[:copied_len] = app_folder[:copied_len];
	app_folder_len = copied_len;
	program_kind = kind;
	after_report = on_report_written;

	// hooked once; a second install only changes the folder, kind and callback
	if (previous_panic == null)
	{
		previous_panic = builtin::panic;
		builtin::panic = &on_panic;
	}
	crash_hooks::install_system_crash_handler(&on_system_crash);
}

<* What crashed, for the report. *>
struct CrashDescription
{
	// "Panic" or "Crash"
	String kind;
	// the panic message, or the system crash's name and address
	String what;
	// where C3 says a panic happened (empty when it doesn't know)
	String source_file;
	String function_name;
	int line;
}

<* The panic function (C3's `builtin::panic`): the report, then the panic function that was there before. *>
fn void on_panic(String summary, String file, String function, int line, String format, any[] arguments)
{
	@stack_mem(1024; Allocator message_memory)
	{
		DString message;
		message.init(message_memory);
		if (format.len)
		{
			message.appendf(format, ...arguments);
		}
		else
		{
			message.append(summary);
		}
		write_report({ .kind = "Panic", .what = message.str_view(), .source_file = file,
		               .function_name = function, .line = line });
	};
	previous_panic(summary, file, function, line, format, arguments);
}

<* The crash handler for what the system reports (Zig onSegfault): the report; the platform module passes it on. *>
fn void on_system_crash(String crash_name, uptr fault_address, bool fault_address_known)
{
	char[128] what_buffer;
	String what = crash_name;
	if (fault_address_known)
	{
		// Zig: "{s} at address 0x{x}", or the name alone if that doesn't fit
		what = (String)io::bprintf(&what_buffer, "%s at address 0x%x", crash_name, fault_address) ?? crash_name;
	}
	write_report({ .kind = "Crash", .what = what });
}

fn void write_report(CrashDescription crash) @local
{
	if (app_folder_len == 0) return;
	if (already_crashing.set()) return;
	String app_folder = (String)app_folder_buffer[:app_folder_len];

	UtcDateTime stamp = date_time_from_seconds(seconds_since_1970(time::now()));
	String crash_folder = (String)io::bprintf(&crash_folder_buffer, "%s%c%s", app_folder, host::NATIVE_PATH_SEPARATOR,
	                                  FOLDER_NAME) ?? "";
	if (!crash_folder.len) return;
	if (catch path::mkdir(crash_folder, recursive: true)) return;

	String report_path;
	File? report_file = create_report_file(crash_folder, stamp, &report_path_buffer, &report_path);
	if (catch report_file) return;
	defer (void)report_file.close();
	(void)write_report_text(&report_file, crash, stamp);
	(void)report_file.flush();
	if (after_report) after_report(report_path);
}

<*
 Creates a new report file `<crash_folder>/crash_<date>_<time>.txt`. A second crash in the same second (another
 program of the randomizer) gets _2, _3... up to _99: no report is replaced. The path is built in `path_buffer` and
 returned through `report_path`.
*>
fn File? create_report_file(String crash_folder, UtcDateTime stamp, char[] path_buffer, String* report_path)
{
	for (uint attempt = 1; attempt <= 99; attempt++)
	{
		char[8] suffix_buffer;
		String suffix = attempt == 1 ? "" : (String)io::bprintf(&suffix_buffer, "_%d", attempt)!;
		String path = (String)io::bprintf(path_buffer, "%s%ccrash_%04d-%02d-%02d_%02d-%02d-%02d%s.txt", crash_folder,
		                          host::NATIVE_PATH_SEPARATOR, stamp.year, stamp.month, stamp.day, stamp.hour,
		                          stamp.minute, stamp.second, suffix)!;
		// "x": fail if the file is already there, instead of replacing it (Zig's .exclusive)
		File? report_file = file::open(path, "wbx");
		if (catch open_failure = report_file)
		{
			if (open_failure == io::ALREADY_EXISTS) continue;
			return open_failure~;
		}
		*report_path = path;
		return report_file;
	}
	return io::ALREADY_EXISTS~;
}

<* The report's text (Zig writeReportText), then the stack trace of where it is called from. *>
fn void? write_report_text(OutStream out, CrashDescription crash, UtcDateTime stamp)
{
	io::fprintf(out, "%s crash report\n", version::RANDOMIZER_NAME)!;
	io::fprint(out, "Attach this file to your bug report (GitHub issue or Discord).\n\n")!;
	io::fprintf(out, "Version:  %s (%s build)\n", version::RELEASE_VERSION, BUILD_MODE_NAME)!;
	io::fprintf(out, "Program:  %s\n", program_kind)!;
	io::fprintf(out, "System:   %s %s\n", crash_hooks::SYSTEM_NAME, crash_hooks::CPU_ARCHITECTURE_NAME)!;
	io::fprintf(out, "Time:     %04d-%02d-%02d %02d:%02d:%02d UTC\n\n", stamp.year, stamp.month, stamp.day, stamp.hour,
	            stamp.minute, stamp.second)!;
	io::fprintf(out, "%s: %s\n\n", crash.kind, crash.what)!;
	if (crash.source_file.len)
	{
		io::fprintf(out, "At:       %s:%d, in %s\n\n", crash.source_file, crash.line, crash.function_name)!;
	}
	io::fprint(out, "Where:\n")!;
	write_current_stack_trace(out)!;
}

<*
 The stack trace of the caller, one line a function. The top of the trace is the crash handling itself (this module,
 the platform hooks, the system's exception or signal dispatch, C3's backtrace and panic functions): it is left out,
 so the trace starts where the program crashed. Without debug info the lines say less, or there are none.
*>
fn void? write_current_stack_trace(OutStream out) => @stack_mem(0x2000; Allocator trace_memory)
{
	void*[256] address_buffer;
	void*[] addresses = backtrace::capture_current(&address_buffer);
	BacktraceList? frames = backtrace::symbolize_backtrace(trace_memory, addresses);
	if (catch frames)
	{
		io::fprint(out, "  (no stack trace)\n")!;
		return;
	}
	sz first_crashing_frame = 0;
	foreach (index, &frame : frames)
	{
		if (is_crash_handling_frame(frame)) first_crashing_frame = index + 1;
	}
	// a panic's own frames (the bounds check that failed, ...) come right after the handler's
	while (first_crashing_frame < frames.len() && is_panic_frame(&frames[first_crashing_frame])) first_crashing_frame++;
	// none of it found (no debug info): the whole trace
	if (first_crashing_frame == frames.len()) first_crashing_frame = 0;

	foreach (index, &frame : frames)
	{
		if (index < first_crashing_frame) continue;
		// the program's own frames end at C3's main stub
		if (frame.has_file() && frame.file.ends_with("/lib/std/core/private/main_stub.c3")) break;
		String inline_suffix = frame.is_inline ? " [inline]" : "";
		switch
		{
			case frame.is_unknown():
				io::fprintf(out, "  in ???%s\n", inline_suffix)!;
			case frame.has_file():
				io::fprintf(out, "  in %s (%s:%d)%s\n", frame.function, frame.file, frame.line, inline_suffix)!;
			default:
				io::fprintf(out, "  in %s [%s]%s\n", frame.function, frame.object_file, inline_suffix)!;
		}
	}
}

<*
 Whether a frame is part of handling the crash. Windows names functions without their module, Linux and macOS with
 it, so the source file is checked too.
*>
fn bool is_crash_handling_frame(Backtrace* frame) @local
{
	String function_name = frame.function;
	return function_name.starts_with("goggles.core.crashlog.")
		|| function_name.starts_with("goggles.platform.crash_hooks.")
		|| function_name.starts_with("std.os.backtrace.")
		|| has_source_file(frame, "crashlog.c3")
		|| has_source_file(frame, "crash_hooks.c3")
		|| has_source_file(frame, "backtrace.c3")
		// the system calls the exception filter or signal handler from these
		|| function_name == "KiUserExceptionDispatcher"
		|| function_name == "__restore_rt"
		|| function_name == "_sigtramp";
}

<* Whether a frame is C3's panic machinery (between the handler and the code that panicked). *>
fn bool is_panic_frame(Backtrace* frame) @local
{
	String function_name = frame.function;
	return function_name.starts_with("std.core.runtime.")
		|| function_name.starts_with("std.core.builtin.")
		|| has_source_file(frame, "core_internal.c3")
		|| has_source_file(frame, "builtin_panic.c3");
}

<* Whether the frame's source file is named `file_name` (after a '/' or '\\'). *>
fn bool has_source_file(Backtrace* frame, String file_name) @local
{
	String file = frame.file;
	if (!file.ends_with(file_name)) return false;
	if (file.len == file_name.len) return true;
	char before_name = file[file.len - file_name.len - 1];
	return before_name == '/' || before_name == '\\';
}

<* Whole seconds since 1970 of a C3 time (microseconds); rounds toward zero, as Zig's Io.Timestamp.toSeconds. *>
fn long seconds_since_1970(Time time_now) @local => (long)time_now / (long)time::SEC;

// ----------------------------------------------------------------------------------------------------- UtcDateTime

<* A UTC date and time of day, from seconds since 1970 (also the error log's time stamps: core/error_log). *>
struct UtcDateTime
{
	ushort year;
	char month;
	char day;
	char hour;
	char minute;
	char second;
}

const ushort EPOCH_YEAR @local = 1970;
const ulong SECONDS_PER_DAY @local = 86400;

<*
 The date and time `seconds_since_1970` seconds after 1970-01-01 00:00:00 UTC; earlier times count as 1970-01-01.
 Zig: `DateTime.fromSeconds`, with std.time.epoch's day-by-day year and month counting.
*>
fn UtcDateTime date_time_from_seconds(long seconds_since_1970)
{
	ulong seconds = (ulong)max(seconds_since_1970, 0);
	ulong days_left = seconds / SECONDS_PER_DAY;
	ulong seconds_into_day = seconds % SECONDS_PER_DAY;

	ushort year = EPOCH_YEAR;
	while (days_left >= days_in_year(year))
	{
		days_left -= days_in_year(year);
		year++;
	}
	char month = 1;
	while (days_left >= days_in_month(year, month))
	{
		days_left -= days_in_month(year, month);
		month++;
	}
	return {
		.year = year,
		.month = month,
		.day = (char)days_left + 1,
		.hour = (char)(seconds_into_day / 3600),
		.minute = (char)(seconds_into_day % 3600 / 60),
		.second = (char)(seconds_into_day % 60),
	};
}

<* Zig std.time.epoch.isLeapYear: every 4th year, but not every 100th unless every 400th. *>
fn bool is_leap_year(ushort year) @local
{
	if (year % 4 != 0) return false;
	if (year % 100 != 0) return true;
	return year % 400 == 0;
}

fn ulong days_in_year(ushort year) @local => is_leap_year(year) ? 366 : 365;

<* `month` 1 (January) to 12. *>
fn ulong days_in_month(ushort year, char month) @local
{
	switch (month)
	{
		case 2: return is_leap_year(year) ? 29 : 28;
		case 4:
		case 6:
		case 9:
		case 11: return 30;
		default: return 31;
	}
}
