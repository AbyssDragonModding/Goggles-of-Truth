// Starting Launch Game's program on Linux and macOS, for goggles::platform::launcher (launcher.c3, `launch`). Zig
// started it with std.process.spawn(.{ .argv, .cwd = .{ .path = working_dir }, .environ_map, .stdin/.stdout/.stderr =
// .ignore }) (fork, chdir, /dev/null on 0, 1 and 2, exec searching PATH); C3's process::spawn has neither a working
// folder nor an environment of its own, so this calls posix_spawnp with the same steps as file actions (as
// launcher_flow_start_posix.c3 does for the randomizer window). The child is never waited for: the game runs on after
// the randomizer closes.
module goggles::platform::launcher @feat(!WIN32);
import std::os::posix, std::core::string, std::collections::list, libc;
import goggles::platform::env;

extern fn CInt posix_spawn_file_actions_addchdir_np(Posix_spawn_file_actions_t* actions, ZString path) @local;
extern fn CInt posix_spawn_file_actions_addopen(Posix_spawn_file_actions_t* actions, CInt fd, ZString path,
	CInt flags, uint mode) @local;

<*
 Starts `argv` in `working_dir` with /dev/null as its input and output, not waited for; `variables` is its
 environment (null: this process's own). False when it can't be started (Zig: error.LaunchFailed).
*>
fn bool start_detached_program(String[] argv, String working_dir, EnvironmentVariables* variables) @private => @pool()
{
	if (argv.len == 0) return false;
	Posix_spawn_file_actions_t actions;
	if (posix::spawn_file_actions_init(&actions)) return false;
	defer posix::spawn_file_actions_destroy(&actions);
	// Zig: the working folder first, then /dev/null on the three standard files
	if (posix_spawn_file_actions_addchdir_np(&actions, working_dir.zstr_tcopy())) return false;
	if (posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", libc::O_RDWR, 0)) return false;
	if (posix::spawn_file_actions_adddup2(&actions, 0, 1)) return false;
	if (posix::spawn_file_actions_adddup2(&actions, 0, 2)) return false;

	ZString[] argument_list = mem::temp_array(ZString, argv.len + 1);
	foreach (index, part : argv) argument_list[index] = part.zstr_tcopy();
	argument_list[argv.len] = null;

	ZString* environment_list = posix::environ;
	if (variables != null)
	{
		List{ZString} entries;
		entries.init(tmem, variables.count() + 1);
		variables.value_by_lookup_name.@each(; String name, String value)
		{
			entries.push(string::tformat("%s=%s", name, value).zstr_tcopy());
		};
		entries.push(null);
		environment_list = entries.entries;
	}

	Pid_t child;
	return posix::spawnp(&child, argument_list[0], &actions, null, argument_list.ptr, environment_list) == 0;
}
