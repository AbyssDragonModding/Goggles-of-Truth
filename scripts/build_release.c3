<*
 Builds the release window program and, on Windows, the in-game overlay next to it, so build/release is ready for
 Install to game in one command:

     c3c compile-run --output-dir build scripts/build_release.c3

 Install to game copies the overlay from the `overlay` folder next to the program (src/platform/overlayinstall.c3),
 and a plain `c3c build release` doesn't build it: c3c 0.8.6 runs a target's own build steps (project.json's `exec`)
 only with `--trust=full`, which project.json can't ask for, and those steps don't run on Windows. So this script runs
 `c3c build release`, then scripts/build_overlay.c3 for build/release only (it needs LLVM's clang++ and llvm-lib and
 Visual Studio's C++ tools; see that script). Anything after `--` goes on to `c3c build release` (`-- --no-strip`).

 On Linux and macOS it builds the release program only: the overlay is built on Windows for now. Raven's library and
 the Archipelago libraries are copied next to the program when it first starts (src/platform/runtime_libraries.c3).
*>
module build_release;
import std::io, std::io::file, std::os::process, std::collections::list;

<* The release target's output folder (project.json's `release` target): the overlay goes into its `overlay` folder. *>
const String RELEASE_PROGRAM_FOLDER = "build/release";
const String OVERLAY_BUILD_SCRIPT = "scripts/build_overlay.c3";

<* Runs one command with this console's output, and says whether it ended with exit code 0. *>
fn bool run_command_and_report(String[] command_line)
{
	io::printfn("\n> %s", string::tjoin(command_line, " "));
	int? exit_code = process::run(command_line, SpawnOptions.INHERIT_ENV | SpawnOptions.INHERIT_STDIO);
	if (catch start_fault = exit_code)
	{
		io::eprintfn("Couldn't start %s: %s", command_line[0], start_fault);
		return false;
	}
	return exit_code == 0;
}

fn int main(String[] args)
{
	if (!file::is_file(OVERLAY_BUILD_SCRIPT))
	{
		io::eprintfn("Can't find %s. Run this from the project folder (the one with project.json).", OVERLAY_BUILD_SCRIPT);
		return 1;
	}
	List{String} release_command;
	release_command.tinit();
	release_command.push_all({ "c3c", "build", "release" });
	// args[0] is the script's own program; the rest came after `--`
	if (args.len > 1) release_command.push_all(args[1..]);
	if (!run_command_and_report(release_command.array_view()))
	{
		io::eprintn("\nc3c build release failed (see the output above).");
		return 1;
	}
	$if env::WIN32:
		if (!run_command_and_report({ "c3c", "compile-run", "--output-dir", "build", OVERLAY_BUILD_SCRIPT, "--", RELEASE_PROGRAM_FOLDER }))
		{
			io::eprintn("\nThe release program is built, but the overlay didn't build (see the output above).");
			return 1;
		}
		io::printfn("\nThe release program and the overlay are built in %s: Install to game will copy this overlay.", RELEASE_PROGRAM_FOLDER);
	$else
		io::printfn("\nThe release program is built in %s. The overlay is built on Windows for now.", RELEASE_PROGRAM_FOLDER);
	$endif
	return 0;
}
