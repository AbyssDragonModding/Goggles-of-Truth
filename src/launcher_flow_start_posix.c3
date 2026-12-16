// Starting the randomizer window on Linux and macOS, for goggles::launcher_flow (launcher_flow.c3, step 4). Zig
// started it with std.process.spawn(.{ .argv, .cwd = app_folder, .stdin/.stdout/.stderr = .ignore }) (fork, chdir,
// /dev/null on 0, 1 and 2, execvpe); C3's process::spawn has no working folder, so this calls posix_spawnp with the
// same steps as file actions, and gives Zig's names for the errors (Io/Threaded.zig: posixExecveat, chdir).
module goggles::launcher_flow @feat(!WIN32);
import std::os::posix, std::core::string, libc;

extern fn CInt posix_spawn_file_actions_addchdir_np(Posix_spawn_file_actions_t* actions, ZString path) @local;
extern fn CInt posix_spawn_file_actions_addopen(Posix_spawn_file_actions_t* actions, CInt fd, ZString path,
	CInt flags, uint mode) @local;

<*
 Zig's error name for errno `code` from starting the program. The chdir and the exec errors land in the same
 posix_spawnp result here, so they share Zig's exec names (Zig's chdir said "SymLinkLoop" for ELOOP, exec "FileSystem").
*>
fn String spawn_failure_name(CInt code) @local
{
	switch (code)
	{
		case libc::Errno.E2BIG: return "SystemResources";
		case libc::Errno.EMFILE: return "ProcessFdQuotaExceeded";
		case libc::Errno.ENAMETOOLONG: return "NameTooLong";
		case libc::Errno.ENFILE: return "SystemFdQuotaExceeded";
		case libc::Errno.ENOMEM: return "SystemResources";
		case libc::Errno.EACCES: return "AccessDenied";
		case libc::Errno.EPERM: return "PermissionDenied";
		case libc::Errno.EINVAL: return "InvalidExe";
		case libc::Errno.ENOEXEC: return "InvalidExe";
		case libc::Errno.EIO: return "FileSystem";
		case libc::Errno.ELOOP: return "FileSystem";
		case libc::Errno.EISDIR: return "IsDir";
		case libc::Errno.ENOENT: return "FileNotFound";
		case libc::Errno.ENOTDIR: return "NotDir";
		case libc::Errno.ETXTBSY: return "FileBusy";
	}
	$if env::DARWIN:
		if (code == libc::Errno.EBADEXEC || code == libc::Errno.EBADARCH) return "InvalidExe";
	$else
		// ELIBBAD (Linux)
		if (code == 80) return "InvalidExe";
	$endif
	return "Unexpected";
}

<* The real `ProgramStarter`: posix_spawnp (searching PATH, as Zig's execvpe) in `working_folder`, with /dev/null. *>
fn String start_program_in_folder(String[] command, String working_folder, bool wait) => @pool()
{
	if (command.len == 0) return "FileNotFound";
	Posix_spawn_file_actions_t actions;
	if (posix::spawn_file_actions_init(&actions)) return "SystemResources";
	defer posix::spawn_file_actions_destroy(&actions);
	// Zig: the working folder first, then /dev/null on the three standard files
	if (posix_spawn_file_actions_addchdir_np(&actions, working_folder.zstr_tcopy())) return "SystemResources";
	if (posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", libc::O_RDWR, 0)) return "SystemResources";
	if (posix::spawn_file_actions_adddup2(&actions, 0, 1)) return "SystemResources";
	if (posix::spawn_file_actions_adddup2(&actions, 0, 2)) return "SystemResources";

	ZString[] argument_list = mem::temp_array(ZString, command.len + 1);
	foreach (index, part : command) argument_list[index] = part.zstr_tcopy();
	argument_list[command.len] = null;

	Pid_t child;
	CInt result = posix::spawnp(&child, argument_list[0], &actions, null, argument_list.ptr, posix::environ);
	if (result != 0) return spawn_failure_name(result);
	if (wait)
	{
		// why: Zig ignored the wait's result (`_ = child.wait(io) catch {}`); EINTR is only retried
		CInt status;
		while (posix::waitpid(child, &status, 0) < 0 && libc::errno() == libc::Errno.EINTR) {}
	}
	return "";
}
