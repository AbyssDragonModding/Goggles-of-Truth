// Administrator rights on Windows, for goggles::platform::elevation (elevation.c3): ShellExecuteExW with the "runas"
// verb shows the system's administrator prompt (UAC); the launcher then waits for that copy and reads its exit code.
module goggles::platform::elevation @feat(WIN32) @link("shell32");

<* SHELLEXECUTEINFOW (shellapi.h). *>
struct ShellExecuteInfoW @local
{
	uint cb_size;
	uint f_mask;
	void* hwnd;
	WString lp_verb;
	WString lp_file;
	WString lp_parameters;
	WString lp_directory;
	CInt n_show;
	void* h_inst_app;
	void* lp_id_list;
	WString lp_class;
	void* hkey_class;
	uint dw_hot_key;
	void* h_icon_or_monitor;
	void* h_process;
}

<* SEE_MASK_NOCLOSEPROCESS: keep the started process' handle (to wait for it) *>
const uint SEE_MASK_NO_CLOSE_PROCESS @local = 0x0000_0040;
<* SEE_MASK_NOASYNC: finish starting before returning (the launcher waits anyway) *>
const uint SEE_MASK_NO_ASYNC @local = 0x0000_0100;
const CInt SW_SHOW_NORMAL @local = 1;
const uint INFINITE_WAIT @local = 0xFFFF_FFFF;
<* ERROR_CANCELLED: the player said no to the administrator prompt *>
const uint ERROR_CANCELLED @local = 1223;

extern fn CInt shell_execute_ex_w(ShellExecuteInfoW* info) @cname("ShellExecuteExW") @local;
extern fn uint wait_for_single_object(void* handle, uint milliseconds) @cname("WaitForSingleObject") @local;
extern fn CInt get_exit_code_process(void* process, uint* exit_code) @cname("GetExitCodeProcess") @local;
extern fn CInt close_process_handle(void* handle) @cname("CloseHandle") @local;
extern fn uint get_last_shell_error() @cname("GetLastError") @local;

fn ElevatedRunResult run_elevated_windows(Allocator allocator, String program, String[] arguments) @private => @pool()
{
	DString parameters = windows_parameters(tmem, arguments);
	WString? program_wide = program.to_temp_wstring();
	if (catch program_wide)
	{
		return unavailable_because(dstring::new(allocator, "The launcher's path couldn't be passed to Windows."));
	}
	WString? parameters_wide = parameters.str_view().to_temp_wstring();
	if (catch parameters_wide)
	{
		return unavailable_because(dstring::new(allocator, "The update's options couldn't be passed to Windows."));
	}
	ShellExecuteInfoW info = {
		.cb_size = ShellExecuteInfoW::size,
		.f_mask = SEE_MASK_NO_CLOSE_PROCESS | SEE_MASK_NO_ASYNC,
		.lp_verb = "runas".to_temp_wstring()!!,
		.lp_file = program_wide,
		.lp_parameters = parameters_wide,
		.n_show = SW_SHOW_NORMAL,
	};
	if (!shell_execute_ex_w(&info))
	{
		if (get_last_shell_error() == ERROR_CANCELLED) return { .outcome = DECLINED };
		return unavailable_because(dstring::new(allocator, `Windows couldn't start the launcher as administrator. Right-click the launcher and choose "Run as administrator", or move the randomizer's folder somewhere you can write (your Documents, for example).`));
	}
	void* process = info.h_process;
	if (!process) return finished_with(0);
	defer close_process_handle(process);
	wait_for_single_object(process, INFINITE_WAIT);
	uint exit_code = 1;
	if (!get_exit_code_process(process, &exit_code)) exit_code = 1;
	return finished_with((char)exit_code);
}
