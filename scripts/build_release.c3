<*
 Builds a complete release of the randomizer into build/release in one command, on any system:

     c3c compile-run --output-dir build scripts/build_release.c3

 It runs this system's release script, which builds everything a player gets:
   Windows  scripts/build_release.ps1: the window, both launchers, the command line, the in-game overlay, Raven's
            library, the Archipelago client's libraries and the Archipelago world (.apworld)
   Linux    scripts/build_release.sh: the same for Linux x64 (the overlay as libgoggles_overlay.so)
   macOS    scripts/build_release_macos.sh: the app bundle, both launchers, the command line and Raven (no overlay
            and no Archipelago client there)
 Those scripts are what the GitHub builds run (.github/workflows/build.yml), so a local release is built the same way.
 Anything after `--` goes on to the script (`-- -SkipOverlay` on Windows, `-- --rebuild-archipelago` on Linux; each
 script's header lists its options).

 c3c can't do this from project.json: `c3c build release` builds the window only, and a target's own build steps
 (`exec`) need `--trust=full` and fail on Windows.
*>
module build_release;
import std::io, std::io::file, std::os::process, std::collections::list;

<* This system's release script, and the program that runs it. *>
const String RELEASE_SCRIPT = env::WIN32 ? "scripts/build_release.ps1"
	: env::DARWIN ? "scripts/build_release_macos.sh" : "scripts/build_release.sh";
const String[] SCRIPT_RUNNER = env::WIN32
	? (String[]){ "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File" }
	: (String[]){ "bash" };

fn int main(String[] args)
{
	if (!file::is_file(RELEASE_SCRIPT))
	{
		io::eprintfn("Can't find %s. Run this from the project folder (the one with project.json).", RELEASE_SCRIPT);
		return 1;
	}
	List{String} command_line;
	command_line.tinit();
	command_line.push_all(SCRIPT_RUNNER);
	command_line.push(RELEASE_SCRIPT);
	// args[0] is the script's own program; the rest came after `--`
	if (args.len > 1) command_line.push_all(args[1..]);
	io::printfn("> %s", string::tjoin(command_line.array_view(), " "));
	int? exit_code = process::run(command_line.array_view(), SpawnOptions.INHERIT_ENV | SpawnOptions.INHERIT_STDIO);
	if (catch start_fault = exit_code)
	{
		io::eprintfn("Couldn't start %s: %s", SCRIPT_RUNNER[0], start_fault);
		return 1;
	}
	if (exit_code != 0) io::eprintfn("\nThe release build failed (see the output above).");
	return exit_code;
}
