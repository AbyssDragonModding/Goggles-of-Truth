// goggles_launcher on the command-line only releases (ARM Windows and Linux, where Raven has no library): the
// launcher's steps (src/launcher_flow.c3) shown as lines in the console. Every release with the window uses the
// splash screen of the launcher window instead; the build picks one of the two.
// Translated from Zig src/launcher.zig (release 0.8.9).
//
// The program is the project's `launcher` / `launcher-release` targets (project.json): their GOGGLES_CONSOLE_LAUNCHER
// feature turns on `main` (at the end of the file), which the randomizer's own program and the tests never have.
module goggles::launcher;
import goggles::launcher_flow, goggles::version, goggles::core::fs;
import goggles::platform::env;
import std::io, std::os, std::thread, libc;

// -------------------------------------------------------------------------------------------- the console lines

<* The console lines the player reads (Zig: ConsoleStatus, writing to standard output). *>
struct ConsoleStatus
{
	OutStream out;
	// the last download percentage printed (a line per 10 %)
	ulong last_tenth;
}

fn StatusReporter ConsoleStatus.reporter(&self)
{
	return { .context = self, .report_phase = &print_phase_line, .report_download = &print_download_line };
}

fn void print_phase_line(void* context, Phase phase, String line) @local
{
	ConsoleStatus* self = context;
	// why: Zig ignored the console's write and flush errors (`catch {}`): nothing else could show them
	(void)io::fprintf(self.out, "%s\n", line);
	if (&self.out.flush) (void)self.out.flush();
}

fn void print_download_line(void* context, ulong received, ulong total) @local
{
	ConsoleStatus* self = context;
	if (total == 0) return;
	// (Zig's u64 math: received * 10 past 2^64 stopped its Debug build; it wraps here. A ZIP of 1.8 EB.)
	ulong tenth = received * 10 / total;
	if (tenth == self.last_tenth) return;
	self.last_tenth = tenth;
	(void)io::fprintf(self.out, "  %d%% (%d of %d KB)\n", tenth * 10, received / 1024, total / 1024);
	if (&self.out.flush) (void)self.out.flush();
}

// ----------------------------------------------------------------------------------------------------- the program

<*
 The console launcher (Zig: main): `all_arguments` with the program's own name first, the lines written to `out`.
 Returns the exit code.
*>
fn char run_console_launcher(String[] all_arguments, OutStream out)
{
	ConsoleStatus console = { .out = out };
	StatusReporter status = console.reporter();

	LaunchOptions? options = launcher_flow::parse_launch_options(all_arguments.len > 1 ? all_arguments[1..] : {});
	if (catch failure = options)
	{
		status.phase(PROBLEM, "%s: %s", launcher_flow::parse_fault_zig_name(failure), launcher_flow::USAGE);
		return 2;
	}
	String? launcher_path = own_executable_path(mem);
	if (catch launcher_path)
	{
		status.phase(PROBLEM, "The launcher couldn't find its own folder.");
		return 1;
	}
	defer launcher_path.free(mem);
	// Zig: std.fs.path.dirname(launcher_path) orelse "."
	String app_folder = fs::dirname(launcher_path);
	if (app_folder.len == 0) app_folder = ".";
	status.phase(CHECKING, "%s launcher (version %s)", version::RANDOMIZER_NAME, options.installed_version());

	UpdateOutcome outcome = launcher_flow::run_update(mem, status, options, launcher_path, app_folder);
	if (options.install_only) return outcome.install_only_exit_code.exit_code;
	if (!options.starts_window()) return 0;
	bool started = launcher_flow::start_window(mem, status, app_folder);
	if (outcome.needs_attention || !started) wait_before_closing(status);
	return started ? 0 : 1;
}

<*
 Keeps the console open long enough to read a problem: until Enter when the player can press it, else a few
 seconds.
*>
fn void wait_before_closing(StatusReporter status) @local
{
	if (standard_input_is_a_terminal())
	{
		status.phase(FINISHED, "Press Enter to close.");
		wait_for_enter();
	}
	else
	{
		// why: Zig ignored a failed sleep (`catch {}`)
		(void)thread::sleep_ms(5000);
	}
}

<*
 Reads standard input up to the first Enter (Zig: `takeDelimiter('\n')` with a 256-byte buffer, its error ignored:
 a line longer than the buffer, the end of input or a read error also stop the wait).
*>
fn void wait_for_enter() @local
{
	InStream input = io::stdin();
	for (usz read_count = 0; read_count < 256; read_count++)
	{
		char? byte = input.read_byte();
		if (catch byte) return;
		if (byte == '\n') return;
	}
}

// ------------------------------------------------------------------------------------------------- the system

<* Whether standard input is a console the player can type into (Zig: `File.stdin().isTty`). *>
fn bool standard_input_is_a_terminal() @local
{
	$if env::WIN32:
		uint mode;
		return win32_get_console_mode(win32_get_std_handle(WIN32_STD_INPUT_HANDLE), &mode) != 0;
	$else
		return libc::isatty(0) != 0;
	$endif
}

const uint WIN32_STD_INPUT_HANDLE @local @feat(WIN32) = (uint)-10;
extern fn void* win32_get_std_handle(uint which) @cname("GetStdHandle") @local @feat(WIN32);
extern fn CInt win32_get_console_mode(void* handle, uint* mode) @cname("GetConsoleMode") @local @feat(WIN32);
extern fn uint win32_get_module_file_name_w(void* module_handle, Char16* buffer, uint size) @cname("GetModuleFileNameW") @local @feat(WIN32);
extern fn ZString posix_realpath(ZString path, char* resolved) @cname("realpath") @local @feat(!WIN32);

<*
 This program's own path, allocated with `allocator` (Zig: std.process.executablePathAlloc): Windows'
 GetModuleFileNameW, Linux's /proc/self/exe, macOS' _NSGetExecutablePath with the links resolved.
*>
fn String? own_executable_path(Allocator allocator) => @pool()
{
	$switch:
		$case env::WIN32:
			for (uint capacity = 512; capacity <= 32768; capacity *= 2)
			{
				Char16[] buffer = mem::temp_array(Char16, capacity);
				uint length = win32_get_module_file_name_w(null, buffer.ptr, capacity);
				if (length == 0) return io::FILE_NOT_FOUND~;
				// a full buffer means the path was cut: try a bigger one
				// Zig's path is WTF-8 too. (wtf16_to_wtf8 gives a DString's view, which can't be freed: copied out.)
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

// ----------------------------------------------------------------------------------------------------- main

// Only in the launcher's own program (`c3c build launcher`, feature GOGGLES_CONSOLE_LAUNCHER).
module goggles::launcher @feat(GOGGLES_CONSOLE_LAUNCHER);
import std::io, std::os;

<* _O_BINARY: the C library writes "\n" as it is, not as "\r\n" (Zig wrote the bytes to the console as they are). *>
const CInt WINDOWS_BINARY_MODE @local @feat(WIN32) = 0x8000;

fn int main(String[] arguments)
{
	$if env::WIN32:
		win32::_setmode(1, WINDOWS_BINARY_MODE);
	$endif
	return run_console_launcher(arguments, io::stdout());
}
