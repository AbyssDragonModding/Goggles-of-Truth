<*
 Builds the in-game checklist overlay. Windows x64: the three files "Install to game" copies into the game folder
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

 Linux x64: one file, libgoggles_overlay.so (Install to game copies it to ~/.local/share/goggles_overlay and writes
 the layer's manifest itself). The same C++ files with the X11 and Wayland input (src/overlay/platform/linux) in place
 of the Windows ones, compiled with $CXX (else g++) as position-independent code with hidden symbols into
 build/overlay_cpp/libgoggles_overlay_cpp.a, then project.json's `overlay-linux` target. c3c links a shared library
 with its built-in lld, so the static C++ library (libstdc++.a, from the compiler's own folder, passed with -L) is
 linked in and its symbols kept private: the overlay runs inside the game, which may bring its own. The Archipelago
 client isn't linked in on Linux (the `overlay-linux` target says why). Needs g++ or clang++ with libstdc++.a, and ar.
*>
module build_overlay;
import std::io, std::io::file, std::io::path, std::os::process, std::os::env, std::collections::list;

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

<* Linux: the C++ library project.json's `overlay-linux` target links in, what that target builds (c3c names a shared
   library <name>.so), and the name Install to game looks for (overlayinstall.c3's LINUX_LIBRARY_FILE_NAME). *>
const String LINUX_CPP_LIBRARY_FILE = "build/overlay_cpp/libgoggles_overlay_cpp.a";
const String LINUX_BUILT_LIBRARY_FILE = "build/overlay/goggles_overlay.so";
const String LINUX_INSTALLED_LIBRARY_FILE_NAME = "libgoggles_overlay.so";

<* The C++ files of the overlay library, Linux (the Windows list with the X11 and Wayland input). *>
const String[] LINUX_OVERLAY_CPP_SOURCES = {
	"vendor/imgui/imgui.cpp",
	"vendor/imgui/imgui_draw.cpp",
	"vendor/imgui/imgui_tables.cpp",
	"vendor/imgui/imgui_widgets.cpp",
	"vendor/imgui/backends/imgui_impl_vulkan.cpp",
	"src/overlay/vulkan_layer.cpp",
	"src/overlay/overlay_view.cpp",
	"src/overlay/platform/linux/xcb_input.cpp",
	"src/overlay/platform/linux/wayland_input.cpp",
};

<* The Windows flags' Linux twins: position-independent (a shared library), and every symbol hidden but the layer's
   vk* entry points (GOGGLES_LAYER_EXPORT), so the overlay's Dear ImGui never meets the game's. *>
const String[] LINUX_OVERLAY_CPP_FLAGS = {
	"-std=c++17",
	"-fno-exceptions",
	"-fPIC",
	"-fvisibility=hidden",
	"-fvisibility-inlines-hidden",
	"-O2",
	"-DVK_NO_PROTOTYPES=1",
	"-DIMGUI_IMPL_VULKAN_NO_PROTOTYPES=1",
	"-DIMGUI_DISABLE_DEMO_WINDOWS=1",
	"-DIMGUI_USER_CONFIG=<overlay_imconfig.h>",
	"-Ivendor/imgui",
	"-Ivendor/Vulkan-Headers/include",
	"-Isrc/overlay",
};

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

<* Linux: the C++ compiler, $CXX when set (scripts/linux_toolchain.sh), else g++. *>
fn String linux_cpp_compiler() => env::tget_var("CXX") ?? "g++";

<*
 Linux: the folder of the C++ compiler's static libstdc++.a (and libgcc_eh.a, libgcc.a), which the `overlay-linux`
 target links by name. Empty when the compiler has none (Zig's c++ brings libc++ instead).
*>
fn String linux_static_cpp_library_folder(String cpp_compiler)
{
	char[4096] output_buffer;
	String? printed = process::run_capture_stdout(&output_buffer, { cpp_compiler, "-print-file-name=libstdc++.a" },
		SpawnOptions.INHERIT_ENV);
	if (catch printed) return "";
	String library_file = printed.trim();
	// the compiler prints the bare name back when it has no such file
	if (!library_file.contains("/") || !file::is_file(library_file)) return "";
	return library_file[:library_file.rindex_of_char('/')!!].tcopy();
}

<* Linux: compiles every C++ file and puts the objects into one static library. False when a step failed. *>
fn bool build_linux_cpp_library(String cpp_compiler)
{
	path::mkdir(CPP_OBJECT_FOLDER, recursive: true) ?? false;
	List{String} object_files;
	object_files.tinit();
	foreach (source_file : LINUX_OVERLAY_CPP_SOURCES)
	{
		String object_file = object_file_of(source_file);
		List{String} command_line;
		command_line.tinit();
		command_line.push(cpp_compiler);
		command_line.push_all(LINUX_OVERLAY_CPP_FLAGS);
		command_line.push_all({ "-c", source_file, "-o", object_file });
		if (!run_command_and_report(command_line.array_view())) return false;
		object_files.push(object_file);
	}
	// rcs: a new library each time (an old one would keep objects of files since removed)
	(void)file::delete(LINUX_CPP_LIBRARY_FILE);
	List{String} archive_command;
	archive_command.tinit();
	archive_command.push_all({ "ar", "rcs", LINUX_CPP_LIBRARY_FILE });
	archive_command.push_all(object_files.array_view());
	return run_command_and_report(archive_command.array_view());
}

<* Linux: the whole build (see the top of this file), into `program_folders`/overlay. *>
fn int build_linux_overlay(String[] program_folders)
{
	String cpp_compiler = linux_cpp_compiler();
	String static_library_folder = linux_static_cpp_library_folder(cpp_compiler);
	if (static_library_folder.len == 0)
	{
		io::eprintfn("%s has no static libstdc++.a to link into the overlay: build it with g++ or clang++ (CXX=g++).", cpp_compiler);
		return 1;
	}
	if (!build_linux_cpp_library(cpp_compiler))
	{
		io::eprintn("\nThe overlay's C++ part didn't build (see the output above).");
		return 1;
	}
	path::mkdir(BUILT_OVERLAY_FOLDER, recursive: true) ?? false;
	if (!run_command_and_report({ "c3c", "build", "overlay-linux", "--output-dir", BUILT_OVERLAY_FOLDER,
		"-L", static_library_folder }))
	{
		io::eprintn("\nc3c build overlay-linux failed (see the output above).");
		return 1;
	}
	io::printn("\nCopying the overlay's library:");
	foreach (program_folder : program_folders)
	{
		String overlay_folder = string::tformat("%s/overlay", program_folder);
		path::mkdir(overlay_folder, recursive: true) ?? false;
		String destination_file = string::tformat("%s/%s", overlay_folder, LINUX_INSTALLED_LIBRARY_FILE_NAME);
		if (!copy_file_and_report(LINUX_BUILT_LIBRARY_FILE, destination_file)) return 1;
	}
	io::printfn("\nThe overlay is built: %s, and an overlay folder in %s.", LINUX_BUILT_LIBRARY_FILE, string::tjoin(program_folders, " and "));
	return 0;
}

fn int main(String[] args)
{
	if (!file::is_file(LAYER_MANIFEST_SOURCE))
	{
		io::eprintfn("Can't find %s. Run this from the project folder (the one with project.json).", LAYER_MANIFEST_SOURCE);
		return 1;
	}
	// args[0] is the script's own program; folders after `--` replace build/debug and build/release.
	String[] program_folders = args.len > 1 ? args[1..] : DEFAULT_PROGRAM_FOLDERS;
	$switch:
		$case env::LINUX: return build_linux_overlay(program_folders);
		$case env::WIN32: return build_windows_overlay(program_folders);
		$default:
			io::eprintn("The overlay is built on Windows and Linux only (neither game runs elsewhere).");
			return 1;
	$endswitch
}

<* Windows: the whole build (see the top of this file), into `program_folders`/overlay. *>
fn int build_windows_overlay(String[] program_folders)
{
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
