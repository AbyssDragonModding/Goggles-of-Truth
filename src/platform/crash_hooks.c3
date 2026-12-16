// How the crash log (src/core/crashlog.c3) hears about crashes the operating system reports: an invalid memory
// access, an illegal instruction, a stack overflow. The OS-specific half of the Zig src/core/crashlog.zig, which got
// these from Zig's own segfault handler (std.debug.attachSegfaultHandler, root.debug.handleSegfault).
//
// AGENTS.md: OS-specific code is kept inside the platform modules, so the crash log itself never checks the system.
//
// How it differs from Zig's handler:
// - Windows: Zig adds a *vectored* exception handler, which sees every exception first, even ones the program would
//   have handled itself. Here it is the *unhandled* exception filter (as C3's own debug handler uses), so a report is
//   only written for an exception nothing handles. The four exceptions and their names are Zig's.
// - Linux/macOS: the same four signals (SIGSEGV, SIGILL, SIGBUS, SIGFPE), names and fault addresses as Zig. No
//   alternative signal stack is set up (Zig's isn't either unless std_options.signal_stack_size is set), so a stack
//   overflow there may stop the program without a report.
// - After the crash log's report, the handler that was there before runs (C3's debug-build handler prints the stack
//   trace; without one the system stops the program), instead of Zig's defaultHandleSegfault.
module goggles::platform::crash_hooks;

<*
 Called once a crash the system reports happens, before the program stops.
 `crash_name` is Zig's name for it ("Segmentation fault", ...); `fault_address` is the memory address involved when
 `fault_address_known` (Zig's `?usize` address).
*>
alias SystemCrashHandler = fn void(String crash_name, uptr fault_address, bool fault_address_known);

<* The system's name as Zig writes it (`@tagName(builtin.os.tag)`): "windows", "linux", "macos". *>
const String SYSTEM_NAME = env::WIN32 ? "windows" : (env::DARWIN ? "macos" : (env::LINUX ? "linux" : "other"));

<* The processor's name as Zig writes it (`@tagName(builtin.cpu.arch)`): "x86_64", "aarch64". *>
const String CPU_ARCHITECTURE_NAME = env::ARCH_TYPE == X86_64 ? "x86_64" : (env::ARCH_TYPE == AARCH64 ? "aarch64" : "other");

<* The longest path the system takes, in bytes (Zig std.fs.max_path_bytes). *>
const sz MAX_PATH_BYTES = env::WIN32 ? 32767 * 3 + 1 : (env::DARWIN ? 1024 : 4096);

SystemCrashHandler crash_handler @private = null;
bool hooks_installed @private = false;

<*
 Has `handler` called on a crash the system reports, from now on. Called again, it only swaps the handler: the hooks
 are installed once.
*>
fn void install_system_crash_handler(SystemCrashHandler handler)
{
	crash_handler = handler;
	if (hooks_installed) return;
	hooks_installed = true;
	install_os_hooks();
}

fn void report_system_crash(String crash_name, uptr fault_address, bool fault_address_known) @private
{
	if (crash_handler) crash_handler(crash_name, fault_address, fault_address_known);
}

// ------------------------------------------------------------------------------------------------------- Windows

module goggles::platform::crash_hooks @feat(WIN32);
import std::os::win32;

const uint EXCEPTION_DATATYPE_MISALIGNMENT @private = 0x80000002;
const uint EXCEPTION_ACCESS_VIOLATION @private = 0xC0000005;
const uint EXCEPTION_ILLEGAL_INSTRUCTION @private = 0xC000001D;
const uint EXCEPTION_STACK_OVERFLOW @private = 0xC00000FD;
const Win32_LONG EXCEPTION_CONTINUE_SEARCH @private = 0;

UnhandledExceptionFilter previous_exception_filter @private = null;

fn void install_os_hooks() @private
{
	previous_exception_filter = win32::setUnhandledExceptionFilter(&on_unhandled_exception);
}

fn Win32_LONG on_unhandled_exception(ExceptionPointers* exception_info) @private
{
	ExceptionRecord* record = exception_info.exception_record;
	// Zig's handleSegfaultWindows: these four, with these names and addresses; any other is passed on unreported
	switch ((uint)record.exception_code)
	{
		case EXCEPTION_DATATYPE_MISALIGNMENT:
			report_system_crash("Unaligned memory access", 0, false);
		case EXCEPTION_ACCESS_VIOLATION:
			// the second number is the address that was read or written
			report_system_crash("Segmentation fault", (uptr)record.exception_information[1], true);
		case EXCEPTION_ILLEGAL_INSTRUCTION:
			// Zig reads the instruction pointer from the context; the exception address is the same instruction
			report_system_crash("Illegal instruction", (uptr)record.exception_address, true);
		case EXCEPTION_STACK_OVERFLOW:
			report_system_crash("Stack overflow", 0, false);
		default:
			break;
	}
	if (previous_exception_filter) return previous_exception_filter(exception_info);
	return EXCEPTION_CONTINUE_SEARCH;
}

// ------------------------------------------------------------------------------------------------ Linux, macOS

module goggles::platform::crash_hooks @feat(LINUX, DARWIN);
import libc;

<* The start of the system's siginfo_t, up to the fault address (64-bit Linux and macOS layouts). *>
struct SignalInfoStart @private
{
	CInt signal_number;
	CInt error_number;
	CInt signal_code;
	// Linux: padding before the union, whose first field for these signals is the address.
	// macOS: si_pid, si_uid, si_status, then si_addr.
	CInt[env::DARWIN ? 3 : 1] fields_before_address;
	void* fault_address;
}

const CInt[4] CRASH_SIGNALS @private = { libc::SIGSEGV, libc::SIGILL, libc::SIGBUS, libc::SIGFPE };
Sigaction[4] previous_signal_actions @private;

fn void install_os_hooks() @private
{
	// Zig's flags, minus SA_RESETHAND: the handler puts the previous action back itself
	Sigaction crash_action = {
		.sa_sigaction = &on_crash_signal,
		.sa_flags = (CInt)(libc::SA_SIGINFO | libc::SA_RESTART | libc::SA_ONSTACK),
	};
	libc::sigemptyset(&crash_action.sa_mask);
	foreach (index, signal : CRASH_SIGNALS) libc::sigaction(signal, &crash_action, &previous_signal_actions[index]);
}

fn void on_crash_signal(CInt signal, void* signal_info, void* context) @private
{
	SignalInfoStart* info = signal_info;
	String crash_name;
	switch (signal)
	{
		case libc::SIGSEGV: crash_name = "Segmentation fault";
		case libc::SIGILL: crash_name = "Illegal instruction";
		case libc::SIGBUS: crash_name = "Bus error";
		default: crash_name = "Arithmetic exception";
	}
	// Zig: on x86_64 Linux an address outside the address space has no fault address (SI_KERNEL)
	const CInt SI_KERNEL = 0x80;
	if (env::LINUX && env::ARCH_TYPE == X86_64 && signal == libc::SIGSEGV && info.signal_code == SI_KERNEL)
	{
		report_system_crash("General protection exception", 0, false);
	}
	else
	{
		report_system_crash(crash_name, (uptr)info.fault_address, true);
	}
	// Pass the crash on: put the previous action back and send the signal again. It is blocked while this handler
	// runs, so it arrives as soon as this returns (the previous handler, or the system stopping the program).
	foreach (index, crash_signal : CRASH_SIGNALS)
	{
		if (crash_signal == signal) libc::sigaction(signal, &previous_signal_actions[index], null);
	}
	libc::raise(signal);
}

// ----------------------------------------------------------------------------------------------- other systems

module goggles::platform::crash_hooks @feat(!WIN32 & !LINUX & !DARWIN);

fn void install_os_hooks() @private
{
	// no system crash hooks here: only panics are reported
}
