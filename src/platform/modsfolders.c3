// Auto Detect (the button next to the output folder's Browse): finds the mods folder of every supported game
// launcher or emulator installed on the computer, so a seed can be written straight into it (Zig
// src/platform/modsfolders.zig).
//
// Each launcher below says where it keeps its mods folder and how that was found out. "On disk" means it was
// checked against a real install (Windows 11, December 2026); "docs" means only the project's own docs or source.
//
// Longshot, stable (https://git.magicbean.dev/MagicBeanDev/Longshot)
//   The launcher builds the game into a game folder (<user>/Games/Longshot/stable/v3.2.0 by default) and lists it in
//   builds.json; mods go in <game folder>/mods. Found exactly as before Auto Detect (longshot::find_builds). On disk.
//
// Longshot, Nightly: the new profiles
//   Nightly builds go into <data>/versions/<id>/builds/<name> and no longer read a mods folder next to the game:
//   each profile has its own, <data>/profiles/<profile id>/mods/<ModName>/romfs (a mod is still a folder holding
//   romfs). Profile ids are "default" or "p-" and 8 hex digits; profile.json in the profile folder has "name" (as the
//   launcher shows it; optional), "version" (the id of the build it plays, whose versions/<id>/version.json has the
//   build's "name", such as "nightly-978-dae49479") and "game" (the .nup).
//     Windows: %LOCALAPPDATA%\Longshot\data                          (on disk; the game's own log says
//              "mods: none in %USERPROFILE%\AppData\Local\Longshot/data\profiles\default\mods")
//     Linux:   ${XDG_DATA_HOME:-~/.local/share}/longshot/launcher  (a player's report: saves in
//              longshot/launcher/profiles/default/saves/save/<account>); ${XDG_DATA_HOME:-~/.local/share}/longshot,
//              no "data" folder in between, is looked at too (docs: LongshotLauncher's docs/paths.md)
//     macOS:   ~/Library/Application Support/Longshot/data           (a guess: no doc names a macOS path)
//     anywhere: the folder in the launcher's launcher-settings.json "dataFolder" (Settings > folders; docs: the
//              launcher's src/preferences/folders.rs), when it is set
//   A shared <data>/mods folder (loaded by every profile) exists too; it isn't offered, since a seed belongs to one
//   profile's saves. New mod folders load without a mods.json entry, and folders starting with "-" or "_" are off
//   (docs: Longshot's docs/dev/reference/mods.md and profiles.md).
//
// Triforce (https://triforceproject.com): a recompiled PC build of the game, like Longshot
//   The game is built into a folder the player chooses; triforce_version.txt there has "version=v0.9.0". Mods go in
//   <game folder>/mods/<ModName>/romfs, the same layout as Longshot ("-"/"_" folders are off; the header of its
//   tools/host/mods.c). The chosen folder is written down only in the launcher's logs: make_game.py's "--out <folder>"
//   for the first build, "--update <folder>" for every update after it (so once the launcher has updated the game,
//   its build logs have no "--out" any more: seen with v0.9.1 and v0.9.2), "@@done <folder>" and "play <folder>":
//     Windows: %LOCALAPPDATA%\Triforce\build\launcher-build.log (and .old.log), %LOCALAPPDATA%\Triforce\launcher\
//              launcher.log, %LOCALAPPDATA%\Programs\Triforce\setup.log   (on disk, Triforce v0.9.0 to v0.9.2)
//     Linux:   ${XDG_DATA_HOME:-~/.local/share}/Triforce/build/launcher-build.log (a guess: the Linux build is a
//              test AppImage and its site names no folders). <user>/Games/Triforce is looked at too.
//   Windows is the only system the site supports; there is no macOS build.
//
// Fritchii (https://github.com/Frizti/Fritchii) and Lichii (https://github.com/zortos293/Lichii): Switch emulators
//   of the yuzu/Eden family (Fritchii is a fork of Lichii). Mods go in <load folder>/0400486024DEC000/<ModName>/romfs,
//   the load folder being <user folder>/load unless config/qt-config.ini sets "load_directory=". The user folder
//   (from src/common/fs/fs_paths.h and path_util.cpp):
//     Windows:       %APPDATA%\fritchii, %APPDATA%\lichii             (Fritchii on disk; Lichii docs. Fritchii's public
//                    source still says "eden", but its release writes to %APPDATA%\fritchii)
//     Linux, macOS:  ${XDG_DATA_HOME:-~/.local/share}/<name>, settings in ${XDG_CONFIG_HOME:-~/.config}/<name>  (docs)
//   The version is on the first line of log/eden_log.txt: "Lichii Version: Fritchii v5.8.4 | ..." (on disk). A
//   portable install (a "user" folder next to the program) can't be found without knowing where the program is:
//   choose its load/0400486024DEC000 folder with Browse.
//
// MEMORY: as in Zig (an arena), functions returning lists or text allocate everything with the allocator given and
// free nothing piecewise: pass `tmem` inside a `@pool()`, or an arena. Running out of memory panics (C3 allocators),
// so Zig's `error{OutOfMemory}!` results are plain values here.
module goggles::platform::modsfolders;
import std::collections::list;
import goggles::core::fs, goggles::game::gamefiles, goggles::platform::env, goggles::platform::host;
import goggles::platform::longshot, goggles::platform::saves;

<* The launchers and emulators Auto Detect knows. *>
enum Launcher : char
{
	LONGSHOT_STABLE,
	LONGSHOT_NIGHTLY,
	TRIFORCE,
	FRITCHII,
	LICHII,
}

<* The name the player knows it by (Zig: `displayName`). *>
fn String Launcher.display_name(self)
{
	switch (self)
	{
		case LONGSHOT_STABLE: return "Longshot";
		case LONGSHOT_NIGHTLY: return "Longshot (Nightly)";
		case TRIFORCE: return "Triforce";
		case FRITCHII: return "Fritchii";
		case LICHII: return "Lichii";
	}
}

<*
 One mods folder found. Paths and texts are allocated with the allocator given to `find_mods_folders`. Zero-initialised
 texts are "" (Zig's defaults).
*>
struct FoundModsFolder
{
	Launcher launcher;
	// the build's version ("v3.2.0", "nightly-978-dae49479", "Fritchii v5.8.4"), "" when unknown
	String version;
	// the Longshot Nightly profile's name ("Default"), "" for the others
	String profile;
	// the folder seeds are written to (it may not exist yet: the launcher makes it when it first needs it)
	String mods_folder;
	// the game file the launcher uses (its .nup), "" when unknown: fills the game field when that is empty
	String game_file;
}

<*
 Every supported mods folder on this computer, in a fixed order: Longshot (its default build first), Longshot Nightly
 profiles, Triforce, Fritchii, Lichii. The same folder is listed once. Allocated with `allocator` (an arena or tmem).
 Zig: `findModsFolders`.
*>
fn FoundModsFolder[] find_mods_folders(Allocator allocator, ProgramEnvironment* environment)
{
	List{FoundModsFolder} found;
	found.init(allocator, 8);
	foreach (build : longshot::find_builds(allocator, environment))
	{
		String version = longshot::game_version(allocator, build.folder);
		add_unless_listed(allocator, &found, {
			.launcher = LONGSHOT_STABLE,
			.version = version.len > 0 ? version : build.name,
			.mods_folder = build.mods_folder(allocator),
			.game_file = build.nup,
		});
	}
	foreach (profile : find_longshot_nightly_profiles(allocator, environment)) add_unless_listed(allocator, &found, profile);
	foreach (game : find_triforce_games(allocator, environment)) add_unless_listed(allocator, &found, game);
	foreach (emulator : YUZU_FAMILY_EMULATORS)
	{
		if (try emulator_folder = find_yuzu_family_emulator(allocator, environment, emulator))
		{
			add_unless_listed(allocator, &found, emulator_folder);
		}
	}
	return found.array_view();
}

fn void add_unless_listed(Allocator allocator, List{FoundModsFolder}* found, FoundModsFolder candidate) @local
{
	String candidate_path = fs::absolute(allocator, candidate.mods_folder) ?? candidate.mods_folder;
	foreach (listed : *found)
	{
		String listed_path = fs::absolute(allocator, listed.mods_folder) ?? listed.mods_folder;
		if (fs::same_path(candidate_path, listed_path)) return;
	}
	found.push(candidate);
}

<*
 True when `path` is a mods folder of a launcher that loads every folder in it and skips the ones whose name starts
 with "-" or "_" (the generator switches older seeds off there by renaming them): a Longshot game's mods folder, a
 Longshot Nightly profile's, or a Triforce game's. Zig: `switchesModsOffByRenaming`.
*>
fn bool switches_mods_off_by_renaming(Allocator allocator, String path)
{
	if (longshot::is_mods_folder(path)) return true;
	if (try longshot_nightly_profile_of(allocator, path)) return true;
	if (try triforce_game_of(allocator, path)) return true;
	return false;
}

// The folder given isn't a mods folder of that kind (Zig: null from longshotNightlyProfileOf / triforceGameOf).
excuse NOT_A_MODS_FOLDER;

<*
 The Longshot Nightly profile folder whose mods folder `path` is (Launch Game plays that profile). NOT_A_MODS_FOLDER
 where Zig returned null. Zig: `longshotNightlyProfileOf`.
*>
fn String? longshot_nightly_profile_of(Allocator allocator, String path)
{
	String owner = mods_folder_owner(allocator, path)!;
	if (!is_longshot_nightly_profile(owner)) return NOT_A_MODS_FOLDER~;
	return owner;
}

<*
 The Triforce game folder whose mods folder `path` is (Launch Game starts the game there). NOT_A_MODS_FOLDER where
 Zig returned null. Zig: `triforceGameOf`.
*>
fn String? triforce_game_of(Allocator allocator, String path)
{
	String owner = mods_folder_owner(allocator, path)!;
	if (!is_triforce_game_folder(owner)) return NOT_A_MODS_FOLDER~;
	return owner;
}

<* The folder holding `path` when `path` is a folder named "mods" (ASCII case ignored). *>
fn String? mods_folder_owner(Allocator allocator, String path) @local
{
	if (path.len == 0) return NOT_A_MODS_FOLDER~;
	String? absolute_path = fs::absolute(allocator, path);
	if (catch absolute_path) return NOT_A_MODS_FOLDER~;
	if (!equals_ignoring_ascii_case(fs::basename(absolute_path), "mods")) return NOT_A_MODS_FOLDER~;
	return fs::dirname(absolute_path);
}

<* `first` and `second` equal, ASCII letters compared without case (Zig: std.ascii.eqlIgnoreCase). *>
fn bool equals_ignoring_ascii_case(String first, String second)
{
	if (first.len != second.len) return false;
	foreach (index, c : first)
	{
		if (ascii_lower(c) != ascii_lower(second[index])) return false;
	}
	return true;
}

<* `text` starts with `prefix`, ASCII letters compared without case (Zig: std.ascii.startsWithIgnoreCase). *>
fn bool starts_with_ignoring_ascii_case(String text, String prefix)
{
	if (prefix.len > text.len) return false;
	return equals_ignoring_ascii_case(text[:prefix.len], prefix);
}

fn char ascii_lower(char c) @local @inline => (c >= 'A' && c <= 'Z') ? c + ('a' - 'A') : c;

// ---------------------------------------------------------------------------------------------------------------------
// Longshot Nightly
// ---------------------------------------------------------------------------------------------------------------------

const String NIGHTLY_PROFILES_FOLDER = "profiles";
const String NIGHTLY_VERSIONS_FOLDER = "versions";
const String NIGHTLY_PROFILE_FILE = "profile.json";

<*
 A Nightly profile folder: its parent is a "profiles" folder, and it has profile.json or the profile's own save folder
 (saves/save). Why the save folder too: a Linux player's profile was found by its saves alone (report, 0.8.5), so a
 profile isn't missed for want of profile.json.
*>
fn bool is_longshot_nightly_profile(String folder) @local => @pool()
{
	if (!equals_ignoring_ascii_case(fs::basename(fs::dirname(folder)), NIGHTLY_PROFILES_FOLDER)) return false;
	if (fs::is_file(fs::join(tmem, folder, NIGHTLY_PROFILE_FILE))) return true;
	return fs::is_dir(fs::join(tmem, folder, "saves", "save"));
}

<* The Nightly data folders to look in (see the top of this file), the launcher's own setting first. *>
fn String[] longshot_nightly_data_folders(Allocator allocator, ProgramEnvironment* environment) @local
{
	List{String} folders;
	folders.init(allocator, 6);
	foreach (launcher_dir : longshot::launcher_dirs(allocator, environment))
	{
		String settings_file = fs::join(allocator, launcher_dir, "launcher-settings.json");
		JsonValue? launcher_settings = longshot::read_json(allocator, settings_file);
		if (catch launcher_settings) continue;
		if (launcher_settings.kind != OBJECT) continue;
		String? data_folder = longshot::json_string(launcher_settings.object, "dataFolder");
		if (catch data_folder) continue;
		if (data_folder.len == 0) continue;
		String cleaned = gamefiles::clean_path(allocator, data_folder);
		// the setting may name the data folder itself or the Longshot folder holding it
		folders.push(cleaned);
		folders.push(fs::join(allocator, cleaned, "data"));
	}
	switch (host::HOST_SYSTEM)
	{
		case WINDOWS:
			folders.push(fs::join(allocator, environment.local_app_data(allocator), "Longshot", "data"));
		// Linux: a player's saves were in ~/.local/share/longshot/launcher/profiles/default/saves/save/<account>
		// (report, 0.8.5), so the data folder is longshot/launcher there; longshot itself (the docs) is kept too
		case MACOS:
			folders.push(fs::join(allocator, environment.home(), "Library", "Application Support", "Longshot", "data"));
			folders.push(fs::join(allocator, environment.xdg_data(allocator), "longshot", "launcher"));
			folders.push(fs::join(allocator, environment.xdg_data(allocator), "longshot"));
		case OTHER_UNIX:
			folders.push(fs::join(allocator, environment.xdg_data(allocator), "longshot", "launcher"));
			folders.push(fs::join(allocator, environment.xdg_data(allocator), "longshot"));
	}
	return folders.array_view();
}

<* Every Longshot Nightly profile: one mods folder each, named by the profile and the build it plays. *>
fn FoundModsFolder[] find_longshot_nightly_profiles(Allocator allocator, ProgramEnvironment* environment) @local
{
	List{FoundModsFolder} profiles;
	profiles.init(allocator, 4);
	foreach (data_folder : longshot_nightly_data_folders(allocator, environment))
	{
		String profiles_folder = fs::join(allocator, data_folder, NIGHTLY_PROFILES_FOLDER);
		String[]? profile_ids = fs::list_dir_sorted(allocator, profiles_folder);
		if (catch profile_ids) continue;
		foreach (profile_id : profile_ids)
		{
			String profile_folder = fs::join(allocator, profiles_folder, profile_id);
			if (!is_longshot_nightly_profile(profile_folder)) continue;
			String profile_name = profile_id;
			String version_id = "";
			String game_file = "";
			if (try profile_json = longshot::read_json(allocator, fs::join(allocator, profile_folder, NIGHTLY_PROFILE_FILE)))
			{
				if (profile_json.kind == OBJECT)
				{
					if (try name = longshot::json_string(profile_json.object, "name"))
					{
						if (name.len > 0) profile_name = name;
					}
					version_id = longshot::json_string(profile_json.object, "version") ?? "";
					game_file = gamefiles::clean_path(allocator, longshot::json_string(profile_json.object, "game") ?? "");
				}
			}
			profiles.push({
				.launcher = LONGSHOT_NIGHTLY,
				.version = nightly_build_name(allocator, data_folder, version_id),
				.profile = profile_name,
				.mods_folder = fs::join(allocator, profile_folder, "mods"),
				.game_file = game_file,
			});
		}
	}
	return profiles.array_view();
}

<* The name of Nightly build `version_id` ("nightly-978-dae49479", from versions/<id>/version.json), or the id. *>
fn String nightly_build_name(Allocator allocator, String data_folder, String version_id) @local
{
	if (version_id.len == 0) return "";
	String version_file = fs::join(allocator, data_folder, NIGHTLY_VERSIONS_FOLDER, version_id, "version.json");
	JsonValue? version_json = longshot::read_json(allocator, version_file);
	if (catch version_json) return version_id;
	if (version_json.kind != OBJECT) return version_id;
	return longshot::json_string(version_json.object, "name") ?? version_id;
}

// ---------------------------------------------------------------------------------------------------------------------
// Triforce
// ---------------------------------------------------------------------------------------------------------------------

const String TRIFORCE_VERSION_FILE = "triforce_version.txt";

<* A Triforce game folder: the launcher writes triforce_version.txt there, next to the game. *>
fn bool is_triforce_game_folder(String folder) @local => @pool()
{
	return fs::is_file(fs::join(tmem, folder, TRIFORCE_VERSION_FILE));
}

<*
 The launcher's logs that name the game folder (see the top of this file), the most telling first: the newest build's
 log, the launcher's own log, the setup's log, then the build log before that one.
*>
fn String[] triforce_launcher_logs(Allocator allocator, ProgramEnvironment* environment) @local
{
	List{String} logs;
	logs.init(allocator, 4);
	String launcher_data = host::HOST_SYSTEM == WINDOWS
		? environment.local_app_data(allocator)
		: environment.xdg_data(allocator);
	logs.push(fs::join(allocator, launcher_data, "Triforce", "build", "launcher-build.log"));
	logs.push(fs::join(allocator, launcher_data, "Triforce", "launcher", "launcher.log"));
	if (host::HOST_SYSTEM == WINDOWS)
	{
		// TriforceSetup.exe installs the launcher into %LOCALAPPDATA%\Programs\Triforce and keeps setup.log there
		logs.push(fs::join(allocator, launcher_data, "Programs", "Triforce", "setup.log"));
	}
	logs.push(fs::join(allocator, launcher_data, "Triforce", "build", "launcher-build.old.log"));
	return logs.array_view();
}

<* How a Triforce log line names the game folder, and where the folder's name ends. *>
struct TriforceFolderMention @local
{
	// the text right before the folder
	String marker;
	// the text right after the folder ("" for the line's end); a folder can have spaces in its name
	String ends_before;
}

// Every way the launcher's logs name the game folder (as Triforce v0.9.0 to v0.9.2 write them, December 2026):
//   make_game.py --nup <game file> --out <folder> --language ...   the first build (build log, setup.log)
//   make_game.py --update <folder> --fetch-ngx-sdk ...             every update since: once the launcher has updated
//                                                                  the game, its build logs no longer have --out
//   @@done <folder>                                                the end of a build or update (build log)
//   <time>  play <folder>                                          Play pressed (launcher.log)
const TriforceFolderMention[*] TRIFORCE_FOLDER_MENTIONS @local = {
	{ .marker = "--out ", .ends_before = " --" },
	{ .marker = "--update ", .ends_before = " --" },
	{ .marker = "@@done ", .ends_before = "" },
	{ .marker = "  play ", .ends_before = "" },
};

<*
 The game folders a Triforce launcher log names (`TRIFORCE_FOLDER_MENTIONS`), the newest line first. Each folder is a
 copy allocated with `allocator`. Zig: `gameFoldersInTriforceLog`.
*>
fn String[] game_folders_in_triforce_log(Allocator allocator, String log_text)
{
	List{String} folders;
	folders.init(allocator, 4);
	// Zig: std.mem.splitScalar(u8, log_text, '\n'), every piece (the last one too, even when empty)
	sz line_start = 0;
	while (true)
	{
		sz line_end = log_text.len;
		if (try newline = log_text[line_start..].index_of_char('\n')) line_end = line_start + newline;
		String line = log_text[line_start:line_end - line_start];
		foreach (mention : TRIFORCE_FOLDER_MENTIONS)
		{
			sz? marker_start = line.index_of(mention.marker);
			if (catch marker_start) continue;
			sz value_start = marker_start + mention.marker.len;
			sz value_end = line.len;
			if (mention.ends_before.len > 0)
			{
				if (try found_end = line[value_start..].index_of(mention.ends_before)) value_end = value_start + found_end;
			}
			String folder = line[value_start:value_end - value_start].trim(" \t\r\"");
			if (folder.len == 0) continue;
			folders.insert_at(0, folder.copy(allocator));
			break;
		}
		if (line_end == log_text.len) break;
		line_start = line_end + 1;
	}
	return folders.array_view();
}

<* The version in a Triforce game folder's triforce_version.txt ("v0.9.0"), or "". *>
fn String triforce_version(Allocator allocator, String folder) @local
{
	String path = fs::join(allocator, folder, TRIFORCE_VERSION_FILE);
	char[]? data = fs::read_all(allocator, path);
	if (catch data) return "";
	String text = (String)data;
	sz line_start = 0;
	while (true)
	{
		sz line_end = text.len;
		if (try newline = text[line_start..].index_of_char('\n')) line_end = line_start + newline;
		String line = text[line_start:line_end - line_start];
		if (line.starts_with("version=")) return line["version=".len..].trim(" \t\r");
		if (line_end == text.len) return "";
		line_start = line_end + 1;
	}
}

<*
 Every Triforce game folder found (one with triforce_version.txt): the ones the launcher's logs name, then
 <user>/Games/Triforce. Each folder once.
*>
fn FoundModsFolder[] find_triforce_games(Allocator allocator, ProgramEnvironment* environment) @local
{
	List{String} candidates;
	candidates.init(allocator, 8);
	foreach (log_path : triforce_launcher_logs(allocator, environment))
	{
		char[]? log_text = fs::read_all(allocator, log_path);
		if (catch log_text) continue;
		foreach (folder : game_folders_in_triforce_log(allocator, (String)log_text)) candidates.push(folder);
	}
	candidates.push(fs::join(allocator, environment.home(), "Games", "Triforce"));
	List{FoundModsFolder} games;
	games.init(allocator, 4);
	foreach (folder : candidates)
	{
		if (!is_triforce_game_folder(folder)) continue;
		bool already_listed = false;
		foreach (listed : games)
		{
			if (fs::same_path(fs::dirname(listed.mods_folder), folder))
			{
				already_listed = true;
				break;
			}
		}
		if (already_listed) continue;
		games.push({
			.launcher = TRIFORCE,
			.version = triforce_version(allocator, folder),
			.mods_folder = fs::join(allocator, folder, "mods"),
		});
	}
	return games.array_view();
}

// ---------------------------------------------------------------------------------------------------------------------
// yuzu-family emulators
// ---------------------------------------------------------------------------------------------------------------------

struct YuzuFamilyEmulator @local
{
	Launcher launcher;
	// the user folder's name (EDEN_DIR in its fs_paths.h, as its release uses it)
	String folder_name;
	// the word before the version on the log's first line ("Fritchii" in "Fritchii v5.8.4"), dropped
	String version_prefix;
}

const YuzuFamilyEmulator[*] YUZU_FAMILY_EMULATORS @local = {
	{ .launcher = FRITCHII, .folder_name = "fritchii", .version_prefix = "Fritchii " },
	{ .launcher = LICHII, .folder_name = "lichii", .version_prefix = "Lichii " },
};

<* The emulator's user folder and its settings folder (see the top of this file). *>
struct EmulatorFolders @local
{
	String user;
	String config;
}

fn EmulatorFolders yuzu_family_folders(Allocator allocator, ProgramEnvironment* environment, YuzuFamilyEmulator emulator) @local
{
	$if host::HOST_SYSTEM == WINDOWS:
		String user = fs::join(allocator, environment.roaming_app_data(allocator), emulator.folder_name);
		return { .user = user, .config = fs::join(allocator, user, "config") };
	$else
		return {
			.user = fs::join(allocator, environment.xdg_data(allocator), emulator.folder_name),
			.config = fs::join(allocator, environment.xdg_config(allocator), emulator.folder_name),
		};
	$endif
}

// The emulator hasn't been run on this computer (Zig: null from findYuzuFamilyEmulator).
excuse EMULATOR_NOT_INSTALLED;

<* The emulator's mods folder for this game, if the emulator has been run on this computer (its user folder exists). *>
fn FoundModsFolder? find_yuzu_family_emulator(Allocator allocator, ProgramEnvironment* environment,
	YuzuFamilyEmulator emulator) @local
{
	EmulatorFolders folders = yuzu_family_folders(allocator, environment, emulator);
	if (!fs::is_dir(folders.user)) return EMULATOR_NOT_INSTALLED~;
	String qt_config_path = fs::join(allocator, folders.config, "qt-config.ini");
	String qt_config = (String)fs::read_all(allocator, qt_config_path) ?? "";
	String load_folder;
	if (try configured = ini_value(qt_config, "load_directory"))
	{
		load_folder = gamefiles::clean_path(allocator, configured);
	}
	else
	{
		load_folder = fs::join(allocator, folders.user, "load");
	}
	String log_path = fs::join(allocator, folders.user, "log", "eden_log.txt");
	String log_text = (String)fs::read_all(allocator, log_path) ?? "";
	return {
		.launcher = emulator.launcher,
		.version = yuzu_family_version(allocator, log_text, emulator.version_prefix),
		.mods_folder = fs::join(allocator, load_folder, saves::TITLE_ID),
	};
}

// The ini file doesn't set the key (Zig: null from iniValue).
excuse INI_KEY_NOT_SET;

<*
 The value of `key=` in an ini file's text (the first one, not "key\default="), INI_KEY_NOT_SET when it isn't set (or
 is set to nothing). Points into `ini_text`. Zig: `iniValue`.
*>
fn String? ini_value(String ini_text, String key)
{
	sz line_start = 0;
	while (true)
	{
		sz line_end = ini_text.len;
		if (try newline = ini_text[line_start..].index_of_char('\n')) line_end = line_start + newline;
		String line = ini_text[line_start:line_end - line_start].trim(" \t\r");
		if (line.starts_with(key))
		{
			String rest = line[key.len..].trim_left(" \t");
			if (rest.len > 0 && rest[0] == '=')
			{
				String value = rest[1..].trim(" \t").trim("\"");
				if (value.len > 0) return value;
				return INI_KEY_NOT_SET~;
			}
		}
		if (line_end == ini_text.len) return INI_KEY_NOT_SET~;
		line_start = line_end + 1;
	}
}

<*
 The version on the emulator log's first "Version:" line ("Lichii Version: Fritchii v5.8.4 | oot-gather-fix" ->
 "v5.8.4" with `prefix` "Fritchii "), or "". A copy allocated with `allocator`. Zig: `yuzuFamilyVersion`.
*>
fn String yuzu_family_version(Allocator allocator, String log_text, String prefix)
{
	const String MARKER = "Version: ";
	sz? marker_index = log_text.index_of(MARKER);
	if (catch marker_index) return "";
	sz start = marker_index + MARKER.len;
	sz line_end = log_text.len;
	if (try end_offset = log_text[start..].index_of_chars("\r\n")) line_end = start + end_offset;
	sz field_end = line_end;
	if (try bar_offset = log_text[start:line_end - start].index_of(" |")) field_end = start + bar_offset;
	String version = log_text[start:field_end - start].trim(" \t");
	if (starts_with_ignoring_ascii_case(version, prefix)) version = version[prefix.len..];
	return version.copy(allocator);
}
