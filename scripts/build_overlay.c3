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

 The overlay is all C3, built by c3c alone:
   - the model (src/overlay/overlay_model.c3, overlay_library.c3);
   - the Vulkan layer and its egui painter (src/overlay/layer), the view (src/overlay/overlay_view.c3,
     overlay_view_map.c3) and the input (src/overlay/platform), drawn with egui's core (lib/egui.c3l).
 project.json's `overlay` target builds the DLL; this script runs `c3c build winmm` and `c3c build overlay` and copies
 the manifest.

 Linux x64: one file, libgoggles_overlay.so (Install to game copies it to ~/.local/share/goggles_overlay and writes
 the layer's manifest itself), from project.json's `overlay-linux` target, with the X11 and Wayland input in place of
 the Windows one. It loads libxcb, libwayland-client and libxkbcommon itself when the game runs, so it needs nothing
 but the C library. The Archipelago client isn't linked in on Linux (the `overlay-linux` target says why).
*>
module build_overlay;
import std::io, std::io::file, std::io::path, std::os::process, std::os::env, std::collections::list;

<* Where the built files go first (the `winmm` and `overlay` targets' output folder). *>
const String BUILT_OVERLAY_FOLDER = "build/overlay";
<* The program folders that get an `overlay` folder with the three files (overlayinstall.c3's BUILT_OVERLAY_FOLDER_NAME). *>
const String[] DEFAULT_PROGRAM_FOLDERS = { "build/debug", "build/release" };
const String[] INSTALLED_FILE_NAMES = { "winmm.dll", "goggles_overlay.dll", "goggles_overlay_layer.json" };
const String LAYER_MANIFEST_SOURCE = "src/overlay/goggles_overlay_layer.json";
const String LAYER_MANIFEST_FILE_NAME = "goggles_overlay_layer.json";

<* Linux: what the `overlay-linux` target builds (c3c names a shared library <name>.so), and the name Install to game
   looks for (overlayinstall.c3's LINUX_LIBRARY_FILE_NAME). *>
const String LINUX_BUILT_LIBRARY_FILE = "build/overlay/goggles_overlay.so";
const String LINUX_INSTALLED_LIBRARY_FILE_NAME = "libgoggles_overlay.so";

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

<* Linux: the whole build (see the top of this file), into `program_folders`/overlay. *>
fn int build_linux_overlay(String[] program_folders)
{
	path::mkdir(BUILT_OVERLAY_FOLDER, recursive: true) ?? false;
	if (!run_command_and_report({ "c3c", "build", "overlay-linux", "--output-dir", BUILT_OVERLAY_FOLDER }))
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

<*
 Removes what earlier builds left (build/overlay and each program folder's `overlay` folder), so the folders hold only
 this build's files and an old file can't be installed by mistake. False when something can't be removed: a game or
 the testbed still has the overlay loaded from there.
*>
fn bool clear_old_overlay_files(String[] program_folders)
{
	List{String} folders;
	folders.tinit();
	folders.push(BUILT_OVERLAY_FOLDER);
	foreach (program_folder : program_folders) folders.push(string::tformat("%s/overlay", program_folder));
	foreach (folder : folders)
	{
		if (!file::is_dir(folder)) continue;
		io::printfn("Removing the earlier build in %s", folder);
		if (catch path::rmtree(path::tnew(folder)!!))
		{
			io::eprintfn("Can't remove everything in %s: close what still uses it (the randomizer or the testbed) and build again.", folder);
			return false;
		}
	}
	return true;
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
	if (!clear_old_overlay_files(program_folders)) return 1;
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
