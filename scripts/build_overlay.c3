<*
 Builds the in-game checklist overlay for Windows x64, the three files "Install to game" copies into the game folder
 (src/platform/overlayinstall.c3): winmm.dll (the loader, project.json's `winmm` target), goggles_overlay.dll (the
 Vulkan layer and the overlay) and goggles_overlay_layer.json (the layer's manifest). They are built into
 build/overlay, then copied into an `overlay` folder next to the randomizer's programs, where Install to game looks
 for them: build/debug/overlay and build/release/overlay.

 Run it from the project folder:

     c3c compile-run --output-dir build scripts/build_overlay.c3

 Other program folders can be given after `--`, in place of build/debug and build/release:

     c3c compile-run --output-dir build scripts/build_overlay.c3 -- build/windows-x64/debug

 The overlay is half C3, half C++ (as in the Zig build's addGameOverlay):
   - the model (src/overlay/overlay_model.c3, overlay_library.c3), built by project.json's `overlay` target;
   - the Vulkan layer and the view (src/overlay/vulkan_layer.cpp, overlay_view.cpp), the Windows input
     (src/overlay/platform/windows/win32_input.cpp) and Dear ImGui 1.93.0 docking (vendor/imgui), with the Vulkan
     headers 1.4.357 (vendor/Vulkan-Headers).
 c3c 0.8.6 compiles only C files (it skips .cpp files in c-sources without a word), so this script compiles the C++
 with clang++ into build/overlay_cpp/goggles_overlay_cpp.lib first, which the `overlay` target links in. Then it runs
 `c3c build overlay` and copies the manifest.

 The C++ flags are Zig's: C++17, no exceptions, Vulkan and ImGui's Vulkan backend loading every function through the
 loader (no prototypes), no ImGui demo windows, a failed ImGui check logged and never closing the game
 (overlay_imconfig.h), and the game keeping the controller. The C runtime and C++ library are the DLL ones
 (-fms-runtime-lib=dll), as c3c links msvcrt.lib and msvcprt.lib: the overlay needs the Visual C++ runtime
 (vcruntime140.dll, msvcp140.dll), as every C3 program here needs vcruntime140.dll. clang++ finds Visual Studio's
 C++ headers and libraries itself. Needs clang++ and llvm-lib (LLVM) on the PATH, and Visual Studio's C++ tools.

 Windows only for now: Zig also built a Linux libgoggles_overlay.so (with the xcb and Wayland input files, which are
 in src/overlay/platform/linux), which needs a Linux target of its own.
*>
module build_overlay;
import std::io, std::io::file, std::io::path, std::os::process, std::collections::list;

<* Where the built files go first (the `winmm` and `overlay` targets' output folder). *>
const String BUILT_OVERLAY_FOLDER = "build/overlay";
<* The program folders that get an `overlay` folder with the three files (overlayinstall.c3's BUILT_OVERLAY_FOLDER_NAME). *>
const String[] DEFAULT_PROGRAM_FOLDERS = { "build/debug", "build/release" };
const String[] INSTALLED_FILE_NAMES = { "winmm.dll", "goggles_overlay.dll", "goggles_overlay_layer.json" };
<* Where the C++ objects and their library go; project.json's `overlay` target links the library from here. *>
const String CPP_OBJECT_FOLDER = "build/overlay_cpp";
const String CPP_LIBRARY_FILE = "build/overlay_cpp/goggles_overlay_cpp.lib";
const String LAYER_MANIFEST_SOURCE = "src/overlay/goggles_overlay_layer.json";
const String LAYER_MANIFEST_FILE_NAME = "goggles_overlay_layer.json";

<* The C++ files of the overlay library, Windows x64 (the Zig build's list for Windows). *>
const String[] OVERLAY_CPP_SOURCES = {
	"vendor/imgui/imgui.cpp",
	"vendor/imgui/imgui_draw.cpp",
	"vendor/imgui/imgui_tables.cpp",
	"vendor/imgui/imgui_widgets.cpp",
	"vendor/imgui/backends/imgui_impl_vulkan.cpp",
	"vendor/imgui/backends/imgui_impl_win32.cpp",
	"src/overlay/vulkan_layer.cpp",
	"src/overlay/overlay_view.cpp",
	"src/overlay/platform/windows/win32_input.cpp",
};

const String[] OVERLAY_CPP_FLAGS = {
	"--target=x86_64-pc-windows-msvc",
	"-std=c++17",
	"-fno-exceptions",
	"-D_HAS_EXCEPTIONS=0",
	"-fms-runtime-lib=dll",
	// a newer Visual Studio library than the installed clang (GitHub's Windows runner: clang 20 with an STL that asks for
	// clang 22) refuses to build without this; the overlay uses nothing the two disagree on
	"-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH",
	"-O2",
	"-DVK_NO_PROTOTYPES=1",
	"-DIMGUI_IMPL_VULKAN_NO_PROTOTYPES=1",
	"-DIMGUI_DISABLE_DEMO_WINDOWS=1",
	// <...> rather than "...": the quotes would be lost on the way to clang++ on Windows (found through -Isrc/overlay)
	"-DIMGUI_USER_CONFIG=<overlay_imconfig.h>",
	"-DIMGUI_IMPL_WIN32_DISABLE_GAMEPAD=1",
	"-Ivendor/imgui",
	"-Ivendor/Vulkan-Headers/include",
	"-Isrc/overlay",
};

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

<* The object file of one C++ source: its file name with .obj, in the C++ object folder. *>
fn String object_file_of(String source_file)
{
	String file_name = source_file[(source_file.rindex_of_char('/') ?? -1) + 1..];
	return string::tformat("%s/%s.obj", CPP_OBJECT_FOLDER, file_name[:file_name.len - ".cpp".len]);
}

<* Compiles every C++ file and puts the objects into one static library. False when a step failed. *>
fn bool build_cpp_library()
{
	path::mkdir(CPP_OBJECT_FOLDER, recursive: true) ?? false;
	List{String} object_files;
	object_files.tinit();
	foreach (source_file : OVERLAY_CPP_SOURCES)
	{
		String object_file = object_file_of(source_file);
		List{String} command_line;
		command_line.tinit();
		command_line.push("clang++");
		command_line.push_all(OVERLAY_CPP_FLAGS);
		command_line.push_all({ "-c", source_file, "-o", object_file });
		if (!run_command_and_report(command_line.array_view())) return false;
		object_files.push(object_file);
	}
	List{String} archive_command;
	archive_command.tinit();
	archive_command.push_all({ "llvm-lib", "/NOLOGO", string::tformat("/OUT:%s", CPP_LIBRARY_FILE) });
	archive_command.push_all(object_files.array_view());
	return run_command_and_report(archive_command.array_view());
}

<* Copies `source_file` to `destination_file`, saying why when it can't. *>
fn bool copy_file_and_report(String source_file, String destination_file)
{
	char[]? file_bytes = file::load_temp(source_file);
	if (catch read_fault = file_bytes)
	{
		io::eprintfn("Couldn't read %s: %s", source_file, read_fault);
		return false;
	}
	if (catch write_fault = file::save(destination_file, file_bytes))
	{
		io::eprintfn("Couldn't write %s: %s", destination_file, write_fault);
		return false;
	}
	io::printfn("  %s -> %s", source_file, destination_file);
	return true;
}

fn int main(String[] args)
{
	$if !env::WIN32:
		io::eprintn("The overlay is built on Windows for now (the Linux library isn't set up for the C3 build yet).");
		return 1;
	$endif
	if (!file::is_file(LAYER_MANIFEST_SOURCE))
	{
		io::eprintfn("Can't find %s. Run this from the project folder (the one with project.json).", LAYER_MANIFEST_SOURCE);
		return 1;
	}
	// args[0] is the script's own program; folders after `--` replace build/debug and build/release.
	String[] program_folders = args.len > 1 ? args[1..] : DEFAULT_PROGRAM_FOLDERS;

	if (!build_cpp_library())
	{
		io::eprintn("\nThe overlay's C++ part didn't build (see the output above).");
		return 1;
	}
	path::mkdir(BUILT_OVERLAY_FOLDER, recursive: true) ?? false;
	foreach (project_target : (String[]){ "winmm", "overlay" })
	{
		if (!run_command_and_report({ "c3c", "build", project_target, "--output-dir", BUILT_OVERLAY_FOLDER }))
		{
			io::eprintfn("\nc3c build %s failed (see the output above).", project_target);
			return 1;
		}
	}
	io::printn("\nCopying the overlay's files:");
	if (!copy_file_and_report(LAYER_MANIFEST_SOURCE, string::tformat("%s/%s", BUILT_OVERLAY_FOLDER, LAYER_MANIFEST_FILE_NAME))) return 1;
	foreach (program_folder : program_folders)
	{
		String overlay_folder = string::tformat("%s/overlay", program_folder);
		path::mkdir(overlay_folder, recursive: true) ?? false;
		foreach (file_name : INSTALLED_FILE_NAMES)
		{
			String source_file = string::tformat("%s/%s", BUILT_OVERLAY_FOLDER, file_name);
			if (!copy_file_and_report(source_file, string::tformat("%s/%s", overlay_folder, file_name))) return 1;
		}
	}
	io::printfn("\nThe overlay is built: %s, and an overlay folder in %s.", BUILT_OVERLAY_FOLDER, string::tjoin(program_folders, " and "));
	return 0;
}
