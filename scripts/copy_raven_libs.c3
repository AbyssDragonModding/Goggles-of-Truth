<*
 Copies Raven's shared library for this platform (vendor/raven.c3l/linked-libs/<platform>/) next to the programs in
 build/debug and build/release, so the window program, the splash launcher and the test runner (testrun) can find
 raven.dll / libraven.so / libraven.dylib when they start.

 Run it from the project folder after building:

     c3c compile-run --output-dir build scripts/copy_raven_libs.c3

 Other folders can be given after `--`, in place of build/debug and build/release:

     c3c compile-run --output-dir build scripts/copy_raven_libs.c3 -- some/other/folder

 Every folder also gets the Archipelago client's libraries where the platform has them
 (vendor/archipelago.c3l/linked-libs/<platform>/: goggles_archipelago.dll and APCpp.dll on Windows x64,
 libgoggles_archipelago.so and libAPCpp.so on Linux x64), which the
 window (Debug and Release: project.json's `debug` and `release` targets depend on them) and the test runner load
 when they start. The launchers and the command line don't load them; they only sit beside them.

 On Windows the programs also copy these themselves when they start (src/platform/runtime_libraries.c3), so this is
 only needed to fill a folder without running anything. Why not a project.json `exec` step: c3c 0.8.6 runs `exec`
 scripts only with `--trust=full` on every build, and on Windows it fails to start them at all ('__c3exec__' is not
 recognized).
*>
module copy_raven_libs;
import std::io, std::io::file, std::io::path;

const String RAVEN_LINKED_LIBS_FOLDER = "vendor/raven.c3l/linked-libs";
const String[] DEFAULT_DESTINATION_FOLDERS = { "build/debug", "build/release" };
<* The Archipelago client's libraries (Windows x64 and Linux x64 have them). *>
const String ARCHIPELAGO_LINKED_LIBS_FOLDER = "vendor/archipelago.c3l/linked-libs";

excuse UNSUPPORTED_PLATFORM;

<*
 The linked-libs subfolder that holds Raven's shared library for the platform this script is built for. macOS has one
 folder for x64 and Apple Silicon: its library is universal (c3c looks in linked-libs/macos when there is no
 linked-libs/macos-x64 or macos-aarch64).
*>
fn String? raven_platform_folder_name()
{
	$switch:
		$case env::DARWIN: return "macos";
		$case env::ARCH_TYPE != ArchType.X86_64: return UNSUPPORTED_PLATFORM~;
		$case env::WIN32: return "windows-x64";
		$case env::LINUX: return "linux-x64";
		$default: return UNSUPPORTED_PLATFORM~;
	$endswitch
}

<*
 True for the files a program loads when it starts: raven.dll, libraven.so (and its .so.0 / .so.0.3.0 names) and
 libraven*.dylib. raven.lib is only the linker's import library, and .gitkeep only keeps the folder in git.
*>
fn bool is_loaded_shared_library(String file_name)
{
	return file_name.ends_with(".dll") || file_name.ends_with(".dylib") || file_name.contains(".so");
}

<* Copies the shared library files of `source_folder` into `destination_folder`, making the folder if needed. *>
fn usz? copy_shared_library_files(String source_folder, String destination_folder) => @pool()
{
	path::mkdir(destination_folder, recursive: true)!;
	PathList library_files = path::ls(tmem, path::tnew(source_folder)!, no_dirs: true)!;
	usz copied_file_count = 0;
	foreach (library_file : library_files)
	{
		String file_name = library_file.basename();
		if (!is_loaded_shared_library(file_name)) continue;
		String source_file = string::tformat("%s/%s", source_folder, file_name);
		String destination_file = string::tformat("%s/%s", destination_folder, file_name);
		char[] library_bytes = file::load_temp(source_file)!;
		file::save(destination_file, library_bytes)!;
		io::printfn("  %s -> %s", source_file, destination_file);
		copied_file_count++;
	}
	return copied_file_count;
}

fn int main(String[] args)
{
	String? platform_folder_name = raven_platform_folder_name();
	if (catch platform_folder_name)
	{
		io::eprintn("Raven only comes prebuilt for x64 Windows, Linux and macOS; there is no library to copy here.");
		return 1;
	}
	String source_folder = string::tformat("%s/%s", RAVEN_LINKED_LIBS_FOLDER, platform_folder_name);
	if (!path::is_dir(path::tnew(source_folder)!!))
	{
		io::eprintfn("Can't find %s. Run this from the project folder (the one with project.json).", source_folder);
		return 1;
	}

	// args[0] is the script's own program; anything after `--` replaces the default folders.
	String[] destination_folders = args.len > 1 ? args[1..] : DEFAULT_DESTINATION_FOLDERS;
	foreach (destination_folder : destination_folders)
	{
		usz? copied_file_count = copy_shared_library_files(source_folder, destination_folder);
		if (catch copy_fault = copied_file_count)
		{
			io::eprintfn("Couldn't copy Raven's library into %s: %s", destination_folder, copy_fault);
			return 1;
		}
		if (copied_file_count == 0)
		{
			io::eprintfn("%s has no library files to copy.", source_folder);
			return 1;
		}
		String archipelago_source_folder = string::tformat("%s/%s", ARCHIPELAGO_LINKED_LIBS_FOLDER, platform_folder_name);
		// only Windows x64 and Linux x64 have the Archipelago libraries for now: elsewhere the folder is missing
		if (!path::is_dir(path::tnew(archipelago_source_folder)!!)) continue;
		if (catch copy_fault = copy_shared_library_files(archipelago_source_folder, destination_folder))
		{
			io::eprintfn("Couldn't copy the Archipelago libraries into %s: %s", destination_folder, copy_fault);
			return 1;
		}
	}
	return 0;
}
