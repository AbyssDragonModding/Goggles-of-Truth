// The shared libraries a program built in this project loads, put next to it when it starts (Windows).
//
// The window, the splash launcher and the test runner load Raven (raven.dll); the window (Debug and Release) and the
// test runner also load the Archipelago client (goggles_archipelago.dll, which loads APCpp.dll). Windows looks for them next to the
// program, but `c3c build` doesn't copy them there: c3c 0.8.6 runs a project's `exec` copy steps only with
// --trust=full, which also makes a plain `c3c build` stop with an error. So the libraries are delay-loaded (the
// /DELAYLOAD link args in vendor/raven.c3l and vendor/archipelago.c3l: loaded at the first call into them, not when the
// program starts), and this module's @init, which runs before `main` and before any test, copies any that are
// missing or different from the project's vendor/<library>.c3l/linked-libs/windows-x64 into the program's folder.
//
// The vendor folder is looked for up to MAX_FOLDERS_UP folders above the program (build/debug/x.exe is two below the
// project). A program away from the project (a release download) finds none and copies nothing: its libraries are
// shipped next to it. A copy that fails (a library in use by another running copy of the program) is skipped: the one
// there is used.
//
// Not in the programs that load neither library: the CLI, the console launcher, the in-game overlay and winmm.dll
// (which runs inside the game). Linux and macOS find Raven (and Linux the Archipelago client) through the rpath of
// vendor/raven.c3l's and vendor/archipelago.c3l's manifests.
module goggles::platform::runtime_libraries;
import goggles::core::fs, goggles::platform::executable;
import std::io, std::io::file, std::io::path;

const bool LOADS_RAVEN = env::WIN32 && !$feat(GOGGLES_CLI) && !$feat(GOGGLES_CONSOLE_LAUNCHER)
	&& !$feat(GOGGLES_OVERLAY_LIBRARY) && !$feat(GOGGLES_WINMM_PROXY_DLL);
const bool LOADS_ARCHIPELAGO = LOADS_RAVEN && $feat(GOGGLES_ARCHIPELAGO);

const usz MAX_FOLDERS_UP = 4;

<* The vendor folders whose libraries this program loads, relative to the project. *>
const String[] RAVEN_FOLDERS @local = { "vendor/raven.c3l/linked-libs/windows-x64" };
const String[] RAVEN_AND_ARCHIPELAGO_FOLDERS @local = { "vendor/raven.c3l/linked-libs/windows-x64", "vendor/archipelago.c3l/linked-libs/windows-x64" };
const String[] LIBRARY_FOLDERS @local = LOADS_ARCHIPELAGO ? RAVEN_AND_ARCHIPELAGO_FOLDERS : RAVEN_FOLDERS;

<* Copies this program's libraries next to it (module comment). Runs before `main` and the tests. *>
fn void put_libraries_next_to_program() @init
{
	$if LOADS_RAVEN:
		@pool()
		{
			String? program = executable::own_path(tmem);
			if (catch program) return;
			String program_folder = fs::dirname(program);
			String folder = program_folder;
			for (usz up = 0; up <= MAX_FOLDERS_UP; up++)
			{
				if (fs::is_dir(fs::join(tmem, folder, LIBRARY_FOLDERS[0])))
				{
					foreach (source : LIBRARY_FOLDERS) copy_libraries(fs::join(tmem, folder, source), program_folder);
					return;
				}
				String parent = fs::dirname(folder);
				if (parent.len == 0 || parent == folder) return;
				folder = parent;
			}
		};
	$endif
}

<* Copies the .dll files of `source_folder` into `program_folder` when missing there or different. *>
fn void copy_libraries(String source_folder, String program_folder) @local
{
	Path? source = path::tnew(source_folder);
	if (catch source) return;
	PathList? files = path::ls(tmem, source, no_dirs: true);
	if (catch files) return;
	foreach (file_path : files)
	{
		String name = file_path.basename();
		if (!name.ends_with(".dll")) continue;
		char[]? library = file::load_temp(fs::join(tmem, source_folder, name));
		if (catch library) continue;
		String destination = fs::join(tmem, program_folder, name);
		if (try present = file::load_temp(destination))
		{
			if (present == library) continue;
		}
		(void)file::save(destination, library);
	}
}
