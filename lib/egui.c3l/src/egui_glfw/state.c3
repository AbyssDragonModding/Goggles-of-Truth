<*
 egui_glfw input helpers. GLFW's callbacks become `egui_winit::WindowEvent`s (window.c3) and the shared
 `egui_winit::State` (re-exported as `egui_glfw::State`) turns those into egui input and applies egui's
 `PlatformOutput`. This file keeps the clipboard read and the URL opener.
*>
module egui_glfw @feat(EGUI_GLFW & !WASM);
import egui, emath, glfw, std::os, std::io;

<* The clipboard holds no text (or the window is gone). *>
excuse CLIPBOARD_UNAVAILABLE;

<*
 The clipboard text, allocated with `allocator`.
 @return? CLIPBOARD_UNAVAILABLE : "if the clipboard holds no text or the window is gone"
*>
fn String? clipboard_text(Allocator allocator, Window* window)
{
	if (!window.handle) return CLIPBOARD_UNAVAILABLE~;
	ZString s = glfw::getClipboardString(window.handle);
	if (!s) return CLIPBOARD_UNAVAILABLE~;
	return s.str_view().copy(allocator);
}

// ---- open_url

<* ShellExecuteW from shell32, used to open URLs. *>
alias ShellExecuteWFn = fn void*(void* hwnd, Char16* op, Char16* file, Char16* params, Char16* dir, CInt show);

<* Open a URL (or file) with the user's default handler: ShellExecuteW, `open` (macOS) or `xdg-open`. *>
fn void open_url(String url)
{
	$switch:
		$case env::WIN32:
			// Resolved once and kept loaded for the rest of the process.
			static ShellExecuteWFn shell_execute;
			if (!shell_execute)
			{
				DylibHandle shell32 = os::dlopen("shell32.dll");
				if (shell32) shell_execute = (ShellExecuteWFn)os::dlsym(shell32, "ShellExecuteW");
			}
			if (!shell_execute)
			{
				io::eprintfn("egui_glfw: cannot open %s: ShellExecuteW is not available", url);
				return;
			}
			@pool()
			{
				Char16* op = "open".to_temp_wstring()!!;
				Char16*? w = url.to_temp_wstring();
				if (catch err = w)
				{
					io::eprintfn("egui_glfw: cannot open %s: %s", url, err);
					return;
				}
				shell_execute(null, op, w, null, null, 1); // SW_SHOWNORMAL
			};
		$case env::POSIX:
			spawn_opener(url);
		$default:
			io::eprintfn("egui_glfw: cannot open %s on this platform", url);
	$endswitch
}

module egui_glfw @feat(EGUI_GLFW & POSIX);
import std::os::posix, std::io, libc;

<* Runs `open URL` (macOS) or `xdg-open URL` in the background through `sh -c '... &'`. *>
fn void spawn_opener(String url)
{
	@pool()
	{
		ZString zurl = url.zstr_copy(tmem);
		ZString cmd = env::DARWIN ? "open \"$1\" >/dev/null 2>&1 &" : "xdg-open \"$1\" >/dev/null 2>&1 &";
		ZString[6] argv = { "sh", "-c", cmd, "sh", zurl, null };
		libc::Pid_t pid;
		if (posix::spawnp(&pid, "sh", null, null, &argv, posix::environ) != 0)
		{
			io::eprintfn("egui_glfw: could not run the URL opener for %s", url);
			return;
		}
		CInt status;
		posix::waitpid(pid, &status, 0);
	};
}
