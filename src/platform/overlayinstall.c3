// "Install to game" (the Checklist tab's button): puts the in-game checklist overlay into the game that the
// output folder (a mods folder) belongs to. Only Longshot (stable and Nightly) and Triforce can load it
// (Zig src/platform/overlayinstall.zig).
//
// ---------------------------------------------------------------------------------------------------------------
// How the overlay gets into the game, and why (checked on this computer, Windows 11, December 2026: Longshot
// nightly-979 and v3.2.0, Triforce v0.9.0)
//
// Both are native PC builds of the game, not emulators. Neither has a plugin, add-on or native-mod loader:
//   - Longshot's mods are only romfs, exefs patches (.ips/.pchtxt) and cheats ("a mod: <name>\romfs, <name>\exefs
//     or <name>\cheats", its own log). It has its own ReShade FX runtime built in (shaders and presets only, not
//     ReShade's add-on API), and its own Dear ImGui menus.
//   - Triforce's mods are romfs folders (triforce_mods.ini only switches them on and off).
// So the overlay uses the one official way to add drawing to a Vulkan program: a Vulkan layer. Both games draw
// with Vulkan (longshot_vk.dll, triforce_vk.dll) and load the Vulkan loader themselves at run time.
//
// Windows: a Vulkan layer is only loaded when the loader is told about it. Registering it for the whole computer
// (an "implicit" layer in the registry) would load it into every Vulkan program and game the player runs, so it is
// enabled for the game's process only, through the loader's environment variables VK_ADD_LAYER_PATH and
// VK_INSTANCE_LAYERS. Those must be set inside the game before it starts Vulkan, so a small loader DLL does that:
//   - Both game programs import winmm.dll (timeBeginPeriod, waveOut...). winmm.dll is not one of Windows' "known
//     DLLs", so Windows loads the one next to the program first. Our winmm.dll (overlay/platform/windows/
//     winmm_proxy.c3) passes every winmm function on to Windows' own winmm.dll and sets the two variables.
//     No game file is changed, and deleting winmm.dll and the goggles_overlay folder removes the overlay.
//   - Not DLL injection into a running process (needs a separate injector program and looks like cheating
//     software to antivirus programs), and not hooking vkQueuePresentKHR by patching code (breaks whenever the
//     game's renderer changes): the layer sits in Vulkan's own call chain.
//
// Linux: there is no winmm.dll trick (a Linux program finds its libraries through the system). The ways in, and
// why this one:
//   - LD_PRELOAD of the overlay library: it would have to replace vkGetInstanceProcAddr, but the games (and the
//     Vulkan loader inside an AppImage) open libvulkan with dlopen and look the functions up with dlsym on that
//     handle, which LD_PRELOAD never sees, so it would also have to replace dlsym itself. It would also go into
//     every program the game's launcher starts (the AppImage runtime, shell scripts, helpers), and glibc drops it
//     for some programs. Fragile, and not the loader's way.
//   - A Vulkan layer the loader finds by itself (what this does): the same layer as on Windows, in Vulkan's own call
//     chain. Its manifest is a user-wide "implicit" layer ($XDG_DATA_HOME/vulkan/implicit_layer.d, the way MangoHud
//     is installed) with an `enable_environment` (GOGGLES_OVERLAY=1): the loader loads it ONLY into programs
//     started with that variable, so no other Vulkan program or game of the user ever sees it. Every Vulkan loader
//     since 2016 honours enable_environment, including one bundled inside an AppImage (it still reads the user's
//     implicit_layer.d). An environment variable also passes from a launcher to the game it starts (the Longshot
//     launcher hands the game its own environment plus HOS_MODS...). VK_INSTANCE_LAYERS would pass on too, but needs
//     the layer's folder in VK_ADD_LAYER_PATH as well (only loaders from 2022 on).
// So Install to game writes, besides the layer: a start script (play_with_goggles_overlay.sh, next to the mods folder:
// the game folder, or a Nightly profile's folder) that sets the variable and starts the game the way Launch Game
// does (Longshot: its `longshot` program; Longshot Nightly: `LongshotLauncher.AppImage --play --profile <profile>`;
// Triforce: its AppImage), and a menu entry for it ($XDG_DATA_HOME/applications). Launch Game in the randomizer sets
// the variable too. Steam: the launch option `GOGGLES_OVERLAY=1 %command%`. Inside the game the layer still checks
// that this game has the overlay installed (goggles_overlay/overlay_config.toml: GOGGLES_OVERLAY_FOLDER from the
// script, else next to the program, one folder up for bin/longshot, or next to $APPIMAGE); elsewhere it only passes
// calls on. GOGGLES_OVERLAY_DISABLE=1 switches it off (`disable_environment`, required of implicit layers).
//   - Flatpak: a Flatpak sandbox sees neither the user's implicit_layer.d nor the library, and doesn't pass the
//     user's environment in, so a game installed as a Flatpak is refused with a notice (neither game is known to
//     ship one). Input works with X11 and XWayland, not with a native Wayland window (overlay/platform/linux/
//     xcb_input.cpp says why). Built on Linux by scripts/build_overlay.c3 (project.json's `overlay-linux`).
//
// Files, Windows (in the game folder, the folder holding longshot.exe, longshot-game.exe or Triforce.exe):
//   winmm.dll                                  the loader (overlay/platform/windows/winmm_proxy.c3)
//   goggles_overlay/goggles_overlay.dll         the layer and the overlay
//   goggles_overlay/goggles_overlay_layer.json  the layer's manifest for the Vulkan loader
//   goggles_overlay/overlay_config.toml         where the randomizer is and which mods folders the game plays
//   goggles_overlay/goggles_archipelago.dll     the Archipelago client and its network library, when the program
//   goggles_overlay/APCpp.dll                   has them next to it: the overlay joins the room itself with them
// Longshot Nightly, also <profile folder>/goggles_overlay/ (the same three files, no winmm.dll): see below.
// Files, Linux:
//   $XDG_DATA_HOME/goggles_overlay/libgoggles_overlay.so          the layer and the overlay (one for every game)
//   $XDG_DATA_HOME/vulkan/implicit_layer.d/goggles_overlay.json   the layer's manifest (only with GOGGLES_OVERLAY=1)
//   <game folder>/goggles_overlay/overlay_config.toml             this game has the overlay
//   <mods folder>/../play_with_goggles_overlay.sh                  starts the game with the overlay
//   $XDG_DATA_HOME/applications/goggles-overlay-<id>.desktop      the same, in the desktop's menu
// A Longshot Nightly build folder (<data>/versions/<id>/builds/<name>) is shared by every profile playing that
// version, so its overlay_config.toml lists every profile's mods folder installed for; the overlay picks the one
// the launcher handed the game (HOS_MODS / LONGSHOT_PROFILE).
//
// Longshot Nightly from nightly-1075 on (checked with nightly-1103-5dffd615, December 2026): the game program is
// longshot-game.exe (no longshot.exe any more), and the launcher builds one folder per set of mods switched on,
// builds/<hash of the mods>, the moment a profile is played with a set it has no build for. So a new seed (a new set
// of mods) plays from a brand-new folder that has no winmm.dll, and the overlay never started. The game still
// imports winmm.dll, and the launcher hands the game its own environment (seen in the running game: our
// VK_ADD_LAYER_PATH, VK_INSTANCE_LAYERS and the launcher's LONGSHOT_* variables side by side). So:
//   - Install to game puts the overlay into every build folder there is (longshot.exe or longshot-game.exe), as
//     before: a build played from Longshot's own launcher has it.
//   - It also puts the overlay (not winmm.dll) into the profile's own folder, <data>/profiles/<id>/goggles_overlay,
//     which no rebuild touches. Launch Game starts the launcher with VK_ADD_LAYER_PATH (that folder) and
//     VK_INSTANCE_LAYERS (the layer) set, so every build of the profile, even one made at that very start, loads the
//     overlay (platform/launcher). winmm.dll then sees the layer already asked for and leaves the variables alone, so
//     the layer is never loaded twice. Linux: Launch Game and the start script name that folder in
//     GOGGLES_OVERLAY_FOLDER instead.
//   - A build made by Longshot's own launcher after Install to game (a new seed played without Launch Game) has no
//     overlay until Install to game is pressed again: nothing of ours runs while that launcher puts a build together.
//
// Which systems: Windows x64 (the games are x64 programs; on Windows on Arm they run emulated, and the x64 overlay
// runs with them) and Linux x86_64 / aarch64 with glibc. macOS: neither game runs there.
// ---------------------------------------------------------------------------------------------------------------
//
// MEMORY: as in Zig (an arena), everything returned is allocated with the allocator given and nothing is freed
// piecewise: pass `tmem` inside a `@pool()`, or an arena. The texts `config_text`, `locations_text`,
// `linux_start_script_text`, `linux_menu_entry_text` and `linux_layer_manifest_text` are single allocations a caller
// may free with `.free(allocator)` (Zig: a String to `deinit`). Running out of memory panics (C3 allocators), so Zig's
// InstallError.OutOfMemory is gone.
module goggles::platform::overlayinstall;
import std::collections::list;
import goggles::core::fs, goggles::core::wyhash, goggles::formats::toml;
import goggles::platform::env, goggles::platform::host, goggles::platform::saves, goggles::platform::longshot;
import goggles::platform::launcher, goggles::platform::longshot_radial_mod;

<* The folder next to the randomizer that holds the built overlay files (the build installs them there). *>
const String BUILT_OVERLAY_FOLDER_NAME = "overlay";
<* The folder made in the game folder. *>
const String INSTALLED_OVERLAY_FOLDER_NAME = "goggles_overlay";
const String LOADER_FILE_NAME = "winmm.dll";
const String OVERLAY_LIBRARY_FILE_NAME = "goggles_overlay.dll";
const String LAYER_MANIFEST_FILE_NAME = "goggles_overlay_layer.json";
<* The Archipelago client's libraries (vendor/archipelago.c3l), copied next to the overlay when the program has them
   (src/overlay/overlay_archipelago.c3 loads them from there). *>
const String[2] ARCHIPELAGO_LIBRARY_FILE_NAMES = { "goggles_archipelago.dll", "APCpp.dll" };
<* Linux: the layer's library, and its implicit-layer manifest *>
const String LINUX_LIBRARY_FILE_NAME = "libgoggles_overlay.so";
const String LINUX_MANIFEST_FILE_NAME = "goggles_overlay.json";
<* Linux: the variable that switches the implicit layer off (=1) *>
const String LINUX_DISABLE_VARIABLE = "GOGGLES_OVERLAY_DISABLE";
<* Linux: the variable that switches the layer on for one program (=1): the loader loads it only then *>
const String LINUX_ENABLE_VARIABLE = "GOGGLES_OVERLAY";
<* Linux: the game's goggles_overlay folder, set by the start script (the layer looks there first) *>
const String LINUX_OVERLAY_FOLDER_VARIABLE = "GOGGLES_OVERLAY_FOLDER";
<* Linux: the start script, next to the mods folder *>
const String LINUX_START_SCRIPT_NAME = "play_with_goggles_overlay.sh";
const String CONFIG_FILE_NAME = "overlay_config.toml";
<* The overlay's own settings (which windows show, the hotkey), in the randomizer's folder next to user_settings.toml. *>
const String SETTINGS_FILE_NAME = "overlay_settings.toml";
<* Each check's area and placed objects from the last game scan (written by the window, read by the overlay). *>
const String LOCATIONS_FILE_NAME = "checklist_locations.tsv";
<*
 The Archipelago server log of a multiworld seed, in the seed's folder: its last lines, written by the window's
 Archipelago tab (Debug builds) while it is joined to the room, and shown by the overlay's Archipelago window. A seed
 without it shows no such window.
*>
const String ARCHIPELAGO_LOG_FILE_NAME = "archipelago_log.txt";
<* The Vulkan layer's name (the same in goggles_overlay_layer.json and the loader). *>
const String LAYER_NAME = "VK_LAYER_GOGGLES_overlay";
<* Text only our winmm.dll holds: tells it apart from another mod's winmm.dll, which is never replaced. *>
const String LOADER_MARKER = "GogglesOfTruthOverlayLoader";

<* The games the overlay can go into. *>
enum OverlayGameKind : char
{
	LONGSHOT,
	LONGSHOT_NIGHTLY,
	TRIFORCE,
}

<* Zig: `displayName`. *>
fn String OverlayGameKind.display_name(self)
{
	switch (self)
	{
		case LONGSHOT: return "Longshot";
		case LONGSHOT_NIGHTLY: return "Longshot (Nightly)";
		case TRIFORCE: return "Triforce";
	}
}

// Zig's InstallError (OutOfMemory panics here). The names are those core/error_messages explains.
<* the overlay is made for Windows and Linux only (see the top of this file) *>
excuse OVERLAY_SYSTEM_UNSUPPORTED;
<* the output folder is empty, or isn't a Longshot or Triforce mods folder (an emulator's, or any other folder) *>
excuse NOT_LONGSHOT_OR_TRIFORCE;
<* the mods folder is Longshot's or Triforce's, but its game program wasn't found (not built yet) *>
excuse GAME_PROGRAM_NOT_FOUND;
<* the randomizer's overlay folder is missing a file (a build without the overlay) *>
excuse OVERLAY_FILES_MISSING;
<* the game folder has a winmm.dll from another mod: it is left alone *>
excuse OTHER_LOADER_PRESENT;
<* a file couldn't be written into the game folder (the game is running, or no permission) *>
excuse GAME_FOLDER_NOT_WRITABLE;
<* Linux: the game is a Flatpak, whose sandbox can't see the overlay (see the top of this file) *>
excuse OVERLAY_FLATPAK_UNSUPPORTED;
<* Zig's null from `installedProfileOverlayFolder`: the overlay isn't installed for this profile *>
excuse PROFILE_OVERLAY_NOT_INSTALLED;
<* Linux: a desktop menu entry with no Exec line that starts the game's launcher (launcher_entry_with_overlay) *>
excuse ENTRY_DOESNT_START_LAUNCHER;

<* Where the overlay goes for one mods folder. Zig: `OverlayTarget`. *>
struct OverlayTarget
{
	OverlayGameKind kind;
	// the mods folder (absolute)
	String mods_folder;
	// every game folder to install into (one, or each build of a Nightly profile's version; none yet for a Nightly
	// profile that was never played)
	String[] game_folders;
	// Longshot Nightly: the profile's own goggles_overlay folder, which Launch Game points the game at (see the top
	// of this file); "" for the other games
	String profile_overlay_folder;
}

<* What `install` did. In the allocator given to it. Zig: `InstallReport`. *>
struct InstallReport
{
	OverlayGameKind kind;
	String[] game_folders;
	// Longshot Nightly: the profile's own goggles_overlay folder (every build Launch Game starts loads it); "" else
	String profile_overlay_folder;
	// Linux: the script that starts the game with the overlay ("" on Windows, where the game always has it, and when
	// the game's program wasn't found to write one)
	String start_script;
	// Linux: the desktop menu entry for the script ("" when none could be written)
	String menu_entry;
	// Linux: the desktop menu entries of the game's own launcher (the Longshot Launcher's) that now start it with the
	// overlay switched on (launcher_entry_with_overlay); none when it has none in the user's menu
	String[] launcher_entries;
}

// longshot-game.exe: Longshot Nightly's game program from nightly-1075 on (see the top of this file)
const String[] WINDOWS_LONGSHOT_GAME_PROGRAMS @local = { "longshot.exe", "longshot-game.exe" };
const String[] WINDOWS_TRIFORCE_GAME_PROGRAMS @local = { "Triforce.exe" };
// longshot-game: the Linux name of Nightly's renamed game program (a guess from the Windows name)
const String[] UNIX_LONGSHOT_GAME_PROGRAMS @local = {
	"longshot", "bin/longshot", "Longshot", "longshot.x86_64", "longshot-game", "bin/longshot-game"
};
const String[] UNIX_TRIFORCE_GAME_PROGRAMS @local = { "Triforce", "Triforce.AppImage", "triforce" };

<*
 The game program's names per kind, on this system (paths inside the game folder). Linux: Longshot's game is
 bin/longshot (its docs/user/advanced.md); Triforce's Linux build is an AppImage (the names launcher knows).
 Zig: `gameProgramNames`.
*>
fn String[] game_program_names(OverlayGameKind kind) @local
{
	switch (kind)
	{
		case LONGSHOT:
		case LONGSHOT_NIGHTLY:
			return host::HOST_SYSTEM == WINDOWS ? WINDOWS_LONGSHOT_GAME_PROGRAMS : UNIX_LONGSHOT_GAME_PROGRAMS;
		case TRIFORCE:
			return host::HOST_SYSTEM == WINDOWS ? WINDOWS_TRIFORCE_GAME_PROGRAMS : UNIX_TRIFORCE_GAME_PROGRAMS;
	}
}

<*
 The game folders the overlay goes into for mods folder `mods_folder`. Faults: NOT_LONGSHOT_OR_TRIFORCE,
 GAME_PROGRAM_NOT_FOUND (never for a Longshot Nightly profile: its own folder takes the overlay before any build).
 Zig: `targetFor`.
*>
fn OverlayTarget? target_for(Allocator allocator, ProgramEnvironment* environment, String mods_folder)
{
	String trimmed = mods_folder.trim(" \t");
	SaveTarget? target = saves::target_for(allocator, environment, trimmed);
	if (catch target) return NOT_LONGSHOT_OR_TRIFORCE~;
	OverlayGameKind kind;
	switch (target.kind)
	{
		case LONGSHOT: kind = LONGSHOT;
		case LONGSHOT_NIGHTLY: kind = LONGSHOT_NIGHTLY;
		case TRIFORCE: kind = TRIFORCE;
		default: return NOT_LONGSHOT_OR_TRIFORCE~;
	}
	List{String} game_folders;
	game_folders.init(allocator, 4);
	String profile_overlay_folder = "";
	switch (kind)
	{
		// the game program sits next to the mods folder
		case LONGSHOT:
		case TRIFORCE:
			String game_folder = fs::dirname(target.mods);
			if (has_game_program(game_folder, kind)) game_folders.push(game_folder);
		// <data>/profiles/<id>/mods -> profile.json "version" (or the launcher's default version)
		// -> <data>/versions/<version>/builds/<each build>
		case LONGSHOT_NIGHTLY:
			String profile_folder = fs::dirname(target.mods);
			profile_overlay_folder = profile_overlay_folder_of(allocator, profile_folder);
			String data_folder = fs::dirname(fs::dirname(profile_folder));
			String version_id = longshot::nightly_profile_version_id(allocator, profile_folder);
			if (version_id.len > 0)
			{
				String builds_folder = fs::join(allocator, data_folder, "versions", version_id, "builds");
				String[] build_names = fs::list_dir_sorted(allocator, builds_folder) ?? {};
				foreach (build_name : build_names)
				{
					String build_folder = fs::join(allocator, builds_folder, build_name);
					if (has_game_program(build_folder, kind)) game_folders.push(build_folder);
				}
			}
	}
	if (game_folders.len() == 0 && kind != LONGSHOT_NIGHTLY) return GAME_PROGRAM_NOT_FOUND~;
	return {
		.kind = kind,
		.mods_folder = target.mods,
		.game_folders = game_folders.array_view(),
		.profile_overlay_folder = profile_overlay_folder,
	};
}

<*
 A Longshot Nightly profile's own goggles_overlay folder (`profile_folder`: <data>/profiles/<id>). In `allocator`.
 Zig: `profileOverlayFolder`.
*>
fn String profile_overlay_folder_of(Allocator allocator, String profile_folder)
	=> fs::join(allocator, profile_folder, INSTALLED_OVERLAY_FOLDER_NAME);

<*
 The overlay folder Launch Game points a Longshot Nightly profile's game at (`profile_folder`: the folder of the
 profile's mods folder), when Install to game put the overlay there: on Windows its layer manifest, on Linux its
 overlay_config.toml (the library is the user's). PROFILE_OVERLAY_NOT_INSTALLED (Zig: null) when it isn't installed
 for this profile. In `allocator`. Zig: `installedProfileOverlayFolder`.
*>
fn String? installed_profile_overlay_folder(Allocator allocator, String profile_folder)
{
	String overlay_folder = profile_overlay_folder_of(allocator, profile_folder);
	String marker_file_name = host::HOST_SYSTEM == WINDOWS ? LAYER_MANIFEST_FILE_NAME : CONFIG_FILE_NAME;
	String marker_path = fs::join(allocator, overlay_folder, marker_file_name);
	if (!fs::is_file(marker_path)) return PROFILE_OVERLAY_NOT_INSTALLED~;
	// why fall back: the folder as found still works where the randomizer and the game run
	return fs::absolute(allocator, overlay_folder) ?? overlay_folder;
}

<* Whether one of the kind's game programs is a file in `folder`. Zig: `hasGameProgram`. *>
fn bool has_game_program(String folder, OverlayGameKind kind) @local => @pool()
{
	foreach (name : game_program_names(kind))
	{
		if (fs::is_file(fs::join(tmem, folder, name))) return true;
	}
	return false;
}

<*
 Installs the overlay for mods folder `mods_folder` from `<app_dir>/overlay` into each of its game folders.
 `launch_paths`: where the programs are, as set in the window (Linux: the start script starts the game the way
 Launch Game does). `allocator` should be an arena (or `tmem`): the report and the scratch work live in it.
 Zig: `install`.
*>
fn InstallReport? install(Allocator allocator, ProgramEnvironment* environment, String mods_folder,
	LaunchPaths launch_paths)
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS:
			return install_windows(allocator, environment, mods_folder);
		$case OTHER_UNIX:
			return install_linux(allocator, environment, mods_folder, launch_paths);
		$default:
			return OVERLAY_SYSTEM_UNSUPPORTED~;
	$endswitch
}

<* Linux: is the overlay's layer installed for this user (its manifest)? Launch Game then sets GOGGLES_OVERLAY=1. *>
fn bool linux_layer_installed(Allocator allocator, ProgramEnvironment* environment)
{
	String data_folder = environment.xdg_data(allocator);
	return fs::is_file(fs::join(allocator, data_folder, "vulkan", "implicit_layer.d", LINUX_MANIFEST_FILE_NAME));
}

<* Is `path` inside a Flatpak's folders (an installed app, or an app's own data)? Zig: `isFlatpakPath`. *>
fn bool is_flatpak_path(String path)
{
	foreach (marker : (String[]){ "/.var/app/", "/flatpak/app/", "/flatpak/runtime/" })
	{
		if (path.contains(marker)) return true;
	}
	return false;
}

<*
 Linux (see the top of this file): the library and the implicit-layer manifest once for the user,
 overlay_config.toml in each game folder, and the start script and its menu entry. Zig: `installLinux`.
*>
fn InstallReport? install_linux(Allocator allocator, ProgramEnvironment* environment, String mods_folder,
	LaunchPaths launch_paths) @local
{
	OverlayTarget target = target_for(allocator, environment, mods_folder)!;
	if (is_flatpak_path(target.mods_folder)) return OVERLAY_FLATPAK_UNSUPPORTED~;
	foreach (game_folder : target.game_folders) if (is_flatpak_path(game_folder)) return OVERLAY_FLATPAK_UNSUPPORTED~;
	// a PROBLEM: the game folder was found, so only the program that starts it is missing (a Nightly profile's
	// launcher): the overlay is still installed, and the game must be started with GOGGLES_OVERLAY=1 some other way
	PlanResult planned = launcher::plan_launch(allocator, environment, target.mods_folder, launch_paths);
	bool has_plan = planned.outcome == READY;
	if (has_plan && is_flatpak_path(planned.ready.program)) return OVERLAY_FLATPAK_UNSUPPORTED~;

	String built_library = fs::join(allocator, environment.app_dir, BUILT_OVERLAY_FOLDER_NAME, LINUX_LIBRARY_FILE_NAME);
	if (!fs::is_file(built_library)) return OVERLAY_FILES_MISSING~;
	String data_folder = environment.xdg_data(allocator);
	String library_folder = fs::join(allocator, data_folder, INSTALLED_OVERLAY_FOLDER_NAME);
	String library_path = fs::join(allocator, library_folder, LINUX_LIBRARY_FILE_NAME);
	String manifest_folder = fs::join(allocator, data_folder, "vulkan", "implicit_layer.d");
	String manifest_path = fs::join(allocator, manifest_folder, LINUX_MANIFEST_FILE_NAME);
	foreach (game_folder : target.game_folders) write_game_config(allocator, environment, game_folder, target.mods_folder)!;
	if (target.profile_overlay_folder.len > 0)
	{
		write_overlay_config(allocator, environment, target.profile_overlay_folder, target.mods_folder)!;
		copy_archipelago_libraries(allocator, environment.app_dir, target.profile_overlay_folder)!;
		install_radial_mod(target)!;
	}
	if (catch fs::make_path(library_folder)) return GAME_FOLDER_NOT_WRITABLE~;
	if (catch fs::make_path(manifest_folder)) return GAME_FOLDER_NOT_WRITABLE~;
	// why read and write instead of copying: the file is replaced in one step (a new file renamed over the old), so a
	// game still running with the old library keeps it whole
	char[]? library_bytes = fs::read_all(allocator, built_library);
	if (catch library_bytes) return OVERLAY_FILES_MISSING~;
	if (catch fs::write_atomic(library_path, library_bytes)) return GAME_FOLDER_NOT_WRITABLE~;
	// the manifest after the library: without it nothing is loaded, so a half-done install does nothing
	String manifest = linux_layer_manifest_text(allocator, library_path);
	if (catch fs::write_atomic(manifest_path, manifest)) return GAME_FOLDER_NOT_WRITABLE~;

	InstallReport report = {
		.kind = target.kind,
		.game_folders = target.game_folders,
		.profile_overlay_folder = target.profile_overlay_folder,
	};
	if (!has_plan) return report;
	LaunchPlan ready = planned.ready;
	// the script names the overlay folder: a Nightly profile's own (every build, even one made at that start), or
	// the one game folder's
	String overlay_folder = "";
	if (target.profile_overlay_folder.len > 0)
	{
		overlay_folder = fs::absolute(allocator, target.profile_overlay_folder) ?? target.profile_overlay_folder;
	}
	else if (target.game_folders.len == 1)
	{
		overlay_folder = fs::join(allocator, target.game_folders[0], INSTALLED_OVERLAY_FOLDER_NAME);
	}
	String script_path = fs::join(allocator, fs::dirname(target.mods_folder), LINUX_START_SCRIPT_NAME);
	String script = linux_start_script_text(allocator, target.kind, ready, overlay_folder);
	if (catch fs::write_executable(script_path, script)) return GAME_FOLDER_NOT_WRITABLE~;
	report.start_script = script_path;

	// the menu entry is a convenience: the script works without it
	String applications_folder = fs::join(allocator, data_folder, "applications");
	String entry_name = linux_menu_entry_file_name(allocator, target.mods_folder);
	String entry_path = fs::join(allocator, applications_folder, entry_name);
	String entry = linux_menu_entry_text(allocator, target.kind, script_path, ready.working_dir);
	if (try fs::make_path(applications_folder))
	{
		if (try fs::write_all(entry_path, entry)) report.menu_entry = entry_path;
	}
	// the launcher's entry in the apps menu, and its icon on the desktop: a copy of that entry, not a link to it
	// (0.9.2 in-game test: the Longshot Launcher started from its desktop icon gave the game no overlay)
	List{String} launcher_entries;
	launcher_entries.init(allocator);
	foreach (folder : (String[]){ applications_folder, linux_desktop_folder(allocator, environment) })
	{
		launcher_entries.push_all(switch_on_overlay_in_launcher_entries(allocator, folder, ready.program));
	}
	report.launcher_entries = launcher_entries.array_view();
	return report;
}

<*
 The user's desktop folder: XDG_DESKTOP_DIR in $XDG_CONFIG_HOME/user-dirs.dirs (`XDG_DESKTOP_DIR="$HOME/Desktop"`, the
 one way it is set), else ~/Desktop. In `allocator`.
*>
fn String linux_desktop_folder(Allocator allocator, ProgramEnvironment* environment) => @pool()
{
	String home = environment.home();
	String dirs_path = fs::join(tmem, environment.xdg_config(tmem), "user-dirs.dirs");
	if (try dirs_bytes = fs::read_all(tmem, dirs_path))
	{
		String? named = desktop_folder_from_user_dirs((String)dirs_bytes, home);
		if (try named) return named.copy(allocator);
	}
	return fs::join(allocator, home, "Desktop");
}

<*
 XDG_DESKTOP_DIR from the text of a user-dirs.dirs file, with a leading $HOME/ replaced by `home`; NOT_SET when the
 file doesn't set it, or sets it to the home folder itself (a desktop that is the home folder: its entries aren't
 icons the user put there). In temporary memory.
*>
fn String? desktop_folder_from_user_dirs(String text, String home)
{
	foreach (raw_line : text.tsplit("\n"))
	{
		String line = raw_line.trim();
		if (!line.starts_with("XDG_DESKTOP_DIR=")) continue;
		String value = line["XDG_DESKTOP_DIR=".len..].trim();
		if (value.len >= 2 && value[0] == '"' && value[^1] == '"') value = value[1:value.len - 2];
		if (value.starts_with("$HOME/"))
		{
			String below_home = value["$HOME/".len..];
			if (below_home.len == 0) return env::NOT_SET~;
			return string::tformat("%s/%s", home, below_home);
		}
		if (value.starts_with("/")) return value;
		return env::NOT_SET~;
	}
	return env::NOT_SET~;
}

<*
 The user's desktop entries in `applications_folder` (the apps menu's or the desktop's) that start `program`, the game's own launcher (the Longshot
 Launcher's AppImage), made to start it with GOGGLES_OVERLAY=1; returns the entries changed now or before. Why: the
 loader loads the layer only into programs started with that variable (see the top of the file), and the launcher
 hands its own environment to the game it starts, so the game played from the launcher's menu entry has the overlay
 too (0.9.2 in-game test: started from the Longshot Launcher, the game had none). Only the user's own folder is
 changed: an entry installed for every user is left alone. A launcher update may write its entry again; Install to
 game then changes it again. An entry that can't be read or written is skipped.
*>
fn String[] switch_on_overlay_in_launcher_entries(Allocator allocator, String applications_folder, String program)
{
	List{String} changed;
	changed.init(allocator);
	if (program.len == 0) return changed.array_view();
	String[]? names = fs::list_dir_sorted(allocator, applications_folder);
	if (catch names) return changed.array_view();
	foreach (name : names)
	{
		// the overlay's own entries already start the start script
		if (!name.ends_with(".desktop") || name.starts_with(LINUX_MENU_ENTRY_PREFIX)) continue;
		String entry_path = fs::join(allocator, applications_folder, name);
		char[]? entry_bytes = fs::read_all(allocator, entry_path);
		if (catch entry_bytes) continue;
		String? new_entry = launcher_entry_with_overlay(allocator, (String)entry_bytes, program);
		if (catch new_entry) continue;
		if (new_entry != (String)entry_bytes)
		{
			// in place, not through a new file: a desktop icon keeps the mark that lets it run (KDE starts an icon on the
			// desktop only with it)
			if (catch fs::write_all(entry_path, new_entry)) continue;
		}
		changed.push(entry_path);
	}
	return changed.array_view();
}

<*
 Desktop entry `entry` with every Exec line that starts `program` starting it with GOGGLES_OVERLAY=1 through env
 (`Exec=env GOGGLES_OVERLAY=1 "<program>" %u`); the entry as it was when each already does. NOT_FOUND when no Exec line
 starts `program`. In `allocator`.
*>
fn String? launcher_entry_with_overlay(Allocator allocator, String entry, String program) => @pool()
{
	String switch_text = string::tformat("env %s=1 ", LINUX_ENABLE_VARIABLE);
	DString text = dstring::temp_with_capacity(entry.len + 64);
	bool starts_program = false;
	usz line_start = 0;
	while (line_start < entry.len)
	{
		usz line_end = entry.len;
		if (try newline = entry[line_start..].index_of_char('\n')) line_end = line_start + (usz)newline + 1;
		String line = entry[line_start:line_end - line_start];
		line_start = line_end;
		if (!line.starts_with("Exec=") || !line.contains(program))
		{
			text.append(line);
			continue;
		}
		starts_program = true;
		String command = line["Exec=".len..];
		text.append("Exec=");
		if (!command.starts_with(switch_text)) text.append(switch_text);
		text.append(command);
	}
	if (!starts_program) return ENTRY_DOESNT_START_LAUNCHER~;
	return text.copy_str(allocator);
}

<*
 The menu entry's file name for mods folder `mods_folder`: goggles-overlay-<Wyhash of the folder, 16 hex digits>
 .desktop (Zig: `{x:0>16}` of `std.hash.Wyhash.hash(0, mods_folder)`). In `allocator`.
*>
fn String linux_menu_entry_file_name(Allocator allocator, String mods_folder)
	=> string::format(allocator, "%s%016x.desktop", LINUX_MENU_ENTRY_PREFIX, wyhash::hash(0, mods_folder));

<* The start of the overlay's own menu entries' file names (linux_menu_entry_file_name). *>
const String LINUX_MENU_ENTRY_PREFIX = "goggles-overlay-";

<*
 The start script: sets GOGGLES_OVERLAY=1 (and the game's overlay folder, when there is one) and starts the game as
 `plan` does, passing on any arguments. In `allocator`. Zig: `linuxStartScriptText`.
*>
fn String linux_start_script_text(Allocator allocator, OverlayGameKind kind, LaunchPlan plan, String overlay_folder)
	=> @pool()
{
	DString text = dstring::temp_with_capacity(512);
	text.append("#!/bin/sh\n");
	text.appendf("# Starts %s with the Goggles of Truth checklist overlay (Home shows and hides it in the game).\n",
		kind.display_name());
	text.append("# Written by the randomizer's Install to game button; pressing it again writes it again.\n");
	text.append("export VK_LOADER_DEBUG=layer\n");
	text.appendf("export %s=1\n", LINUX_ENABLE_VARIABLE);
	if (overlay_folder.len > 0)
	{
		text.appendf("export %s=", LINUX_OVERLAY_FOLDER_VARIABLE);
		append_shell_quoted(&text, overlay_folder);
		text.append("\n");
	}
	text.append("cd ");
	append_shell_quoted(&text, plan.working_dir);
	text.append(" || exit 1\nexec");
	foreach (argument : plan.argv)
	{
		text.append_char(' ');
		append_shell_quoted(&text, argument);
	}
	text.append(" \"$@\"\n");
	return text.copy_str(allocator);
}

<* The desktop menu entry that runs the start script. In `allocator`. Zig: `linuxMenuEntryText`. *>
fn String linux_menu_entry_text(Allocator allocator, OverlayGameKind kind, String script_path, String working_dir)
	=> @pool()
{
	DString text = dstring::temp_with_capacity(512);
	text.append("[Desktop Entry]\nType=Application\n");
	text.appendf("Name=Ocarina of Time (%s) with the Goggles of Truth overlay\n", kind.display_name());
	text.append("Comment=Starts the game with the randomizer's checklist overlay (Home shows and hides it)\n");
	text.append("Exec=");
	append_desktop_exec_quoted(&text, script_path);
	text.append("\nPath=");
	text.append(working_dir);
	text.append("\nTerminal=false\nCategories=Game;\n");
	return text.copy_str(allocator);
}

<* `value` in single quotes for /bin/sh (a ' inside becomes '\''). Zig: `appendShellQuoted`. *>
fn void append_shell_quoted(DString* text, String value) @local
{
	text.append_char('\'');
	foreach (c : value)
	{
		if (c == '\'')
		{
			text.append("'\\''");
		}
		else
		{
			text.append_char(c);
		}
	}
	text.append_char('\'');
}

<*
 `value` as one argument of a .desktop file's Exec key: in double quotes, with ", `, $ and \ escaped by a
 backslash (written as two in the file, the key's own escaping), and % doubled. Zig: `appendDesktopExecQuoted`.
*>
fn void append_desktop_exec_quoted(DString* text, String value) @local
{
	text.append_char('"');
	foreach (c : value)
	{
		switch (c)
		{
			case '"':
			case '`':
			case '$':
			case '\\':
				text.append("\\\\");
				text.append_char(c);
			case '%':
				text.append("%%");
			default:
				text.append_char(c);
		}
	}
	text.append_char('"');
}

<* <game folder>/goggles_overlay/overlay_config.toml, keeping the mods folders it listed already. *>
fn void? write_game_config(Allocator allocator, ProgramEnvironment* environment, String game_folder,
	String mods_folder) @local
{
	String overlay_folder = fs::join(allocator, game_folder, INSTALLED_OVERLAY_FOLDER_NAME);
	write_overlay_config(allocator, environment, overlay_folder, mods_folder)!;
}

<* <overlay_folder>/overlay_config.toml, keeping the mods folders it listed already. *>
fn void? write_overlay_config(Allocator allocator, ProgramEnvironment* environment, String overlay_folder,
	String mods_folder) @local
{
	if (catch fs::make_path(overlay_folder)) return GAME_FOLDER_NOT_WRITABLE~;
	String config_path = fs::join(allocator, overlay_folder, CONFIG_FILE_NAME);
	String old_config = (String)fs::read_all(allocator, config_path) ?? "";
	String config = config_text(allocator, environment.app_dir, mods_folder, old_config);
	if (catch fs::write_atomic(config_path, config)) return GAME_FOLDER_NOT_WRITABLE~;
}

<*
 The Linux implicit layer's manifest, loading the library at `library_path` (absolute). In `allocator`.
 Zig: `linuxLayerManifestText`.
*>
fn String linux_layer_manifest_text(Allocator allocator, String library_path) => @pool()
{
	DString text = dstring::temp_with_capacity(1024);
	text.append("{\n    \"file_format_version\": \"1.2.0\",\n    \"layer\": {\n");
	text.appendf("        \"name\": \"%s\",\n", LAYER_NAME);
	text.append("        \"type\": \"GLOBAL\",\n        \"library_path\": ");
	append_json_string(&text, library_path);
	text.append(",\n        \"api_version\": \"1.4.357\",\n        \"implementation_version\": \"1\",\n");
	text.append("        \"description\": \"Goggles of Truth: the randomizer's checklist and item tracker over Longshot and Triforce (does nothing in other programs)\",\n");
	text.append("        \"functions\": { \"vkNegotiateLoaderLayerInterfaceVersion\": \"vkNegotiateLoaderLayerInterfaceVersion\" },\n");
	// loaded only into a program started with GOGGLES_OVERLAY=1 (the start script, Launch Game, Steam's launch option)
	text.appendf("        \"enable_environment\": { \"%s\": \"1\" },\n", LINUX_ENABLE_VARIABLE);
	text.appendf("        \"disable_environment\": { \"%s\": \"1\" }\n    }\n}\n", LINUX_DISABLE_VARIABLE);
	return text.copy_str(allocator);
}

<* `value` as a JSON string (control characters as \u00XX in lower-case hex). Zig: `appendJsonString`. *>
fn void append_json_string(DString* text, String value) @local
{
	text.append_char('"');
	foreach (c : value)
	{
		switch
		{
			case c == '\\': text.append("\\\\");
			case c == '"': text.append("\\\"");
			case c <= 0x1f: text.appendf("\\u%04x", c);
			default: text.append_char(c);
		}
	}
	text.append_char('"');
}

<* Windows (see the top of this file): winmm.dll and the goggles_overlay folder in each game folder. *>
fn InstallReport? install_windows(Allocator allocator, ProgramEnvironment* environment, String mods_folder) @local
{
	OverlayTarget target = target_for(allocator, environment, mods_folder)!;
	String built_folder = fs::join(allocator, environment.app_dir, BUILT_OVERLAY_FOLDER_NAME);
	String built_loader = fs::join(allocator, built_folder, LOADER_FILE_NAME);
	String built_library = fs::join(allocator, built_folder, OVERLAY_LIBRARY_FILE_NAME);
	String built_manifest = fs::join(allocator, built_folder, LAYER_MANIFEST_FILE_NAME);
	foreach (built_file : (String[]){ built_loader, built_library, built_manifest })
	{
		if (!fs::is_file(built_file)) return OVERLAY_FILES_MISSING~;
	}
	// every game folder is checked before any is written, so a refusal changes nothing
	foreach (game_folder : target.game_folders)
	{
		String installed_loader = fs::join(allocator, game_folder, LOADER_FILE_NAME);
		if (fs::is_file(installed_loader) && !is_our_loader(allocator, installed_loader)) return OTHER_LOADER_PRESENT~;
	}
	foreach (game_folder : target.game_folders)
	{
		String overlay_folder = fs::join(allocator, game_folder, INSTALLED_OVERLAY_FOLDER_NAME);
		write_game_config(allocator, environment, game_folder, target.mods_folder)!;
		// the loader last: without it nothing else is loaded, so a half-done install does nothing
		String[2][] copies = {
			{ built_library, fs::join(allocator, overlay_folder, OVERLAY_LIBRARY_FILE_NAME) },
			{ built_manifest, fs::join(allocator, overlay_folder, LAYER_MANIFEST_FILE_NAME) },
			{ built_loader, fs::join(allocator, game_folder, LOADER_FILE_NAME) },
		};
		copy_archipelago_libraries(allocator, environment.app_dir, overlay_folder)!;
		foreach (copy : copies) if (catch fs::copy_file(copy[0], copy[1])) return GAME_FOLDER_NOT_WRITABLE~;
	}
	// Longshot Nightly: the profile's own folder, which Launch Game points every build at (no winmm.dll: the variables
	// come from Launch Game). The manifest last: without it Launch Game doesn't point the game there.
	if (target.profile_overlay_folder.len > 0)
	{
		write_overlay_config(allocator, environment, target.profile_overlay_folder, target.mods_folder)!;
		// the overlay loaded from here looks for the Archipelago libraries next to itself, as in a game folder
		copy_archipelago_libraries(allocator, environment.app_dir, target.profile_overlay_folder)!;
		String[2][] copies = {
			{ built_library, fs::join(allocator, target.profile_overlay_folder, OVERLAY_LIBRARY_FILE_NAME) },
			{ built_manifest, fs::join(allocator, target.profile_overlay_folder, LAYER_MANIFEST_FILE_NAME) },
		};
		foreach (copy : copies) if (catch fs::copy_file(copy[0], copy[1])) return GAME_FOLDER_NOT_WRITABLE~;
		install_radial_mod(target)!;
	}
	return {
		.kind = target.kind,
		.game_folders = target.game_folders,
		.profile_overlay_folder = target.profile_overlay_folder,
	};
}

<*
 Longshot Nightly: the equipment radial menu's companion script mod into the profile (longshot_radial_mod.c3), so
 choosing an item in the menu equips it. Faults: GAME_FOLDER_NOT_WRITABLE.
*>
fn void? install_radial_mod(OverlayTarget target) @local
{
	if (target.kind != LONGSHOT_NIGHTLY) return;
	if (catch longshot_radial_mod::install_into_profile(fs::dirname(target.mods_folder))) return GAME_FOLDER_NOT_WRITABLE~;
}

<*
 Copies the Archipelago client's libraries from `program_folder` into `overlay_folder` when the program has them
 (a build without Archipelago has none: the overlay then offers no connection). Faults: GAME_FOLDER_NOT_WRITABLE.
*>
fn void? copy_archipelago_libraries(Allocator allocator, String program_folder, String overlay_folder) @local
{
	foreach (name : ARCHIPELAGO_LIBRARY_FILE_NAMES)
	{
		String built = fs::join(allocator, program_folder, name);
		if (!fs::is_file(built)) continue;
		if (catch fs::make_path(overlay_folder)) return GAME_FOLDER_NOT_WRITABLE~;
		if (catch fs::copy_file(built, fs::join(allocator, overlay_folder, name))) return GAME_FOLDER_NOT_WRITABLE~;
	}
}

<* True when the winmm.dll at `path` is the overlay's loader (holds LOADER_MARKER). Zig: `isOurLoader`. *>
fn bool is_our_loader(Allocator allocator, String path) @local
{
	char[]? bytes = fs::read_all(allocator, path);
	if (catch bytes) return false;
	return ((String)bytes).contains(LOADER_MARKER);
}

<*
 overlay_config.toml's text: the randomizer's folder, and `mods_folder` added to the mods folders `old_config`
 lists (a Nightly build folder is shared by profiles). In `allocator`. Zig: `configText`.
*>
fn String config_text(Allocator allocator, String app_dir, String mods_folder, String old_config) => @pool()
{
	// the old file's parse and the list live only until the text is made
	List{String} mods_folders;
	mods_folders.init(tmem, 4);
	mods_folders.push(mods_folder);
	// why ignore a broken old file: it is only ours, and rewriting it is the fix
	if (try document = toml::parse(tmem, old_config, null))
	{
		if (try top = document.table(""))
		{
			if (try listed = top.get("mods_folders"))
			{
				if (listed.kind == ARRAY)
				{
					foreach (value : listed.array)
					{
						if (value.kind != STRING) continue;
						bool known = false;
						foreach (kept : mods_folders) known = known || fs::same_path(kept, value.string);
						if (!known) mods_folders.push(value.string);
					}
				}
			}
		}
	}

	DString text = dstring::temp_with_capacity(512);
	text.append("# The Goggles of Truth checklist overlay (written by the randomizer's Install to game button).\n");
	text.append("# The randomizer's folder: its overlay_settings.toml and checklist_locations.tsv are read from there.\n");
	text.append("app_folder = ");
	append_toml_string(&text, app_dir);
	text.append("\n# The mods folders this game plays (a Longshot Nightly build can play several profiles).\nmods_folders = [\n");
	foreach (folder : mods_folders)
	{
		text.append("    ");
		append_toml_string(&text, folder);
		text.append(",\n");
	}
	text.append("]\n");
	return text.copy_str(allocator);
}

<*
 `value` as a TOML basic string (backslashes and quotes escaped: Windows paths are full of backslashes).
 Zig: `appendTomlString`.
*>
fn void append_toml_string(DString* text, String value)
{
	text.append_char('"');
	foreach (c : value)
	{
		switch (c)
		{
			case '\\': text.append("\\\\");
			case '"': text.append("\\\"");
			case '\n': text.append("\\n");
			case '\t': text.append("\\t");
			default: text.append_char(c);
		}
	}
	text.append_char('"');
}

<*
 checklist_locations.tsv's text from the window's scan (the window's location triples: name, hint area key,
 object hashes in decimal with "," between them; and `rule_texts`, one per triple: the check's logic rule as text,
 logic/rule_text.c3, for Reachable only): one line per check, the fields split by tabs. Without rule texts the line
 has Zig's three fields. In `allocator`. Zig: `locationsText`.
*>
fn String locations_text(Allocator allocator, String[] location_triples, String[] rule_texts = {}) => @pool()
{
	DString text = dstring::temp_with_capacity(4096);
	text.append("# check name\thint area\tobject hashes\tlogic rule (written by Goggles of Truth's game scan, read by the overlay)\n");
	for (usz index = 0; index + 2 < location_triples.len; index += 3)
	{
		text.appendf("%s\t%s\t%s", location_triples[index], location_triples[index + 1], location_triples[index + 2]);
		usz location_index = index / 3;
		if (location_index < rule_texts.len) text.appendf("\t%s", rule_texts[location_index]);
		text.append_char('\n');
	}
	return text.copy_str(allocator);
}
