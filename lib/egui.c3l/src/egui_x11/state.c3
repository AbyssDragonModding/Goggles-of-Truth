<*
 egui_x11 helpers. The input state itself is `egui_winit::State` (aliased as `egui_x11::State`):
 `Window.handle_event` turns X input events into egui_winit WindowEvents and sends them to the attached State.
*>
module egui_x11 @feat(LINUX);
import std::os::posix, std::io, libc;

<*
 Open a URL (or file) with the desktop's default handler: runs `xdg-open URL` in the
 background through `sh -c '... &'`, so this neither blocks nor leaves a zombie process.
*>
fn void open_url(String url)
{
	@pool()
	{
		ZString zurl = url.zstr_copy(tmem);
		ZString[6] argv = { "sh", "-c", "xdg-open \"$1\" >/dev/null 2>&1 &", "sh", zurl, null };
		libc::Pid_t pid;
		if (posix::spawnp(&pid, "sh", null, null, &argv, posix::environ) != 0)
		{
			io::eprintfn("egui_x11: could not run xdg-open for %s", url);
			return;
		}
		CInt status;
		posix::waitpid(pid, &status, 0);
	};
}

