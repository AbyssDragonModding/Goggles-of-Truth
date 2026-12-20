// The Archipelago on this computer (the multiworld program itself, from archipelago.gg), for the Archipelago tab's
// Install Into Archipelago: where it is, and putting this game's world and a player file into it.
//
// An Archipelago folder holds host.yaml, a custom_worlds folder (the .apworld files of games it doesn't ship with) and
// a Players folder (one player file per slot of the next room it generates). Its installers put it in:
//     Windows: %ProgramData%\Archipelago (the installer's default), or a folder the player chose
//     Linux:   the AppImage keeps it in ${XDG_DATA_HOME:-~/.local/share}/Archipelago (0.6.8; older ones used
//              ~/Archipelago, still looked in), or the folder a source checkout is in
//     macOS:   ~/Archipelago (source installs)
// $ARCHIPELAGO_FOLDER names another one. Only with the GOGGLES_ARCHIPELAGO feature, like the tab.
module goggles::platform::archipelago_install @feat(GOGGLES_ARCHIPELAGO);
import goggles::core::fs, goggles::platform::env, goggles::platform::host;

<* The environment variable naming an Archipelago folder the usual places don't have. *>
const String FOLDER_VARIABLE = "ARCHIPELAGO_FOLDER";
const String CUSTOM_WORLDS_FOLDER = "custom_worlds";
const String PLAYERS_FOLDER = "Players";
<* Every Archipelago folder has it (the settings of the host and its programs). *>
const String HOST_SETTINGS_FILE = "host.yaml";

// No Archipelago found on this computer.
excuse NOT_INSTALLED;

<* True when `folder` looks like an Archipelago folder: host.yaml, or a custom_worlds or Players folder. *>
fn bool is_archipelago_folder(String folder) => @pool()
{
	if (folder.len == 0 || !fs::is_dir(folder)) return false;
	return fs::is_file(fs::join(tmem, folder, HOST_SETTINGS_FILE))
		|| fs::is_dir(fs::join(tmem, folder, CUSTOM_WORLDS_FOLDER))
		|| fs::is_dir(fs::join(tmem, folder, PLAYERS_FOLDER));
}

<* The Archipelago folder of this computer ($ARCHIPELAGO_FOLDER first, then the installers' places), in `allocator`. *>
fn String? find_folder(Allocator allocator, ProgramEnvironment* environment) => @pool()
{
	if (try named = environment.get(FOLDER_VARIABLE))
	{
		if (is_archipelago_folder(named)) return named.copy(allocator);
	}
	String[4] candidates;
	usz candidate_count = 0;
	$if host::HOST_SYSTEM == WINDOWS:
		candidates[candidate_count++] = fs::join(tmem, environment.get("ProgramData") ?? "C:\\ProgramData", "Archipelago");
		candidates[candidate_count++] = fs::join(tmem, environment.local_app_data(tmem), "Programs", "Archipelago");
	$endif
	$if host::HOST_SYSTEM == OTHER_UNIX:
		candidates[candidate_count++] = fs::join(tmem, environment.xdg_data(tmem), "Archipelago");
	$endif
	candidates[candidate_count++] = fs::join(tmem, environment.home(), "Archipelago");
	foreach (candidate : candidates[:candidate_count])
	{
		if (is_archipelago_folder(candidate)) return candidate.copy(allocator);
	}
	return NOT_INSTALLED~;
}

<*
 Puts the world `apworld` (named `apworld_file_name`) into `archipelago_folder`'s custom_worlds folder, replacing an
 older one, and the player file `player_file` (named `player_file_name`) into its Players folder. The folders are made
 when missing. A fault is the fs fault of the folder or file that failed.
*>
fn void? install(String archipelago_folder, String apworld_file_name, char[] apworld, String player_file_name,
	char[] player_file) => @pool()
{
	String worlds = fs::join(tmem, archipelago_folder, CUSTOM_WORLDS_FOLDER);
	String players = fs::join(tmem, archipelago_folder, PLAYERS_FOLDER);
	fs::make_path(worlds)!;
	fs::make_path(players)!;
	fs::write_atomic(fs::join(tmem, worlds, apworld_file_name), apworld)!;
	fs::write_atomic(fs::join(tmem, players, player_file_name), player_file)!;
}
