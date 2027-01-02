// Per-seed saves: each seed keeps its own save slots, in Longshot (stable and Nightly), Triforce and Switch emulators
// (Zig src/platform/saves.zig).
//
// The game keeps all its save data in one folder per account:
//     Longshot (Windows):   %APPDATA%\Longshot\save\<account id>\
//     Longshot (Linux):     ~/.local/share/Longshot/save/<account id>/ (or $XDG_DATA_HOME, or ~/.config)
//     Longshot Nightly:     <profile folder>/saves/save/<account id>/, next to the profile's mods folder (each profile
//                           keeps its own; on disk: %LOCALAPPDATA%\Longshot\data\profiles\default\saves\save\<account>,
//                           and the game's log says "the saves are kept in ...\profiles\default\saves (LONGSHOT_PROFILE)")
//     Triforce:             <game folder>/user/save/<account id>/, next to its mods folder (on disk, and its log says
//                           "its saves are in D:\Games\Triforce\user")
//     emulators:            <NAND folder>/user/save/0000000000000000/<profile>/0400486024DEC000/
//                           (<emulator user folder>/nand, unless its config/qt-config.ini sets nand_directory)
// with the same files in each: option.sav (the game's options), account.sav (a small account-wide table), and the
// six save slots slot_00 ... slot_05 (caption.sav + progress.sav each).
//
// Everything but option.sav belongs to a seed. The seed whose saves are in the game's folder is named in a marker
// file there. Switching to another seed (after generating one, or with "Play This Seed"):
//   1. the game's current slots and account.sav are copied into the seed that owns them:
//      <seed folder>/saves/<account> (a folder Longshot and the emulators don't read); slots no seed owns are copied
//      to save_backups/ instead;
//   2. the game's slots are replaced by the new seed's stored ones, or emptied for a seed that has none (account.sav
//      is then kept), and the marker names the new seed.
// Nothing is deleted before it has been copied somewhere. option.sav is never touched. The game must be closed.
// Removing a seed (remove_seed, the seed list's Remove button) copies its slots in the game into its folder before the
// folder goes to the Recycle Bin, then empties those slots.
//
// Like Longshot stable's save-work folder, Nightly's saves/save-work and Triforce's user/save-tx are the game's own
// working copies while it runs; only the save folders above are switched (the game must be closed anyway).
//
// Switching seeds on and off: Longshot (stable and Nightly) and Triforce skip mod folders starting with "." "-" "_"
// (longshot.c3, modsfolders.c3); emulators of the yuzu family load every folder in load/<title id>/, so a seed is
// switched off by moving it into load/GogglesOfTruth_off/, which they don't read (it isn't a title id).
//
// MEMORY: as in Zig (an arena), everything returned is allocated with the allocator given and nothing is freed
// piecewise: pass `tmem` inside a `@pool()`, or an arena. Running out of memory panics (C3 allocators), so Zig's
// `error.OutOfMemory` is gone: the only fault left of Zig's SaveError is SAVE_FAILED.
module goggles::platform::saves;
import std::collections::list, std::os::process, std::time;
import goggles::core::fs, goggles::core::seedinfo, goggles::core::crashlog, goggles::game::gamefiles;
import goggles::platform::env, goggles::platform::host, goggles::platform::longshot, goggles::platform::modsfolders;

const String TITLE_ID = "0400486024DEC000";
const String MARKER = "goggles_of_truth_seed.txt";
// <seed folder>/saves/<account>: where a seed's stored saves are (Zig: `store`)
const String STORE_FOLDER = "saves";
// Stored saves carry the seed's settings.txt: a folder name used again for a different seed has a different one, and
// its old saves aren't brought back. A rebuild of the same seed (same placements, a newer release) keeps them.
// (Zig: `identity`, private there; public here for the tests.)
const String IDENTITY_FILE = "seed_settings.txt";
// the files in a save folder that don't belong to a seed (Zig: `shared`)
const String[] SHARED_FILES @local = { "option.sav", MARKER, IDENTITY_FILE };
// where an emulator's switched-off seeds go, next to load/<title id> (Zig: `emu_off`)
const String EMULATOR_OFF_FOLDER = "GogglesOfTruth_off";
// the emulator programs that may hold the saves open (Zig: `emulator_exes`)
const String[] EMULATOR_PROGRAM_NAMES = {
	"yuzu", "suyu", "sudachi", "citron", "eden", "torzu", "lichii", "fritchii", "ryujinx", "ryubing"
};

// Zig's SaveError.SaveFailed: the game or emulator is running, a seed can't be found or moved, ... (the messages'
// `failure` says what). Zig's SaveError.OutOfMemory panics here.
excuse SAVE_FAILED;
// Zig's null results: no save target for that folder, no seed of that name, nobody owns the saves, the running
// programs can't be listed.
excuse NOT_A_SAVE_TARGET, SEED_NOT_FOUND, NO_OWNER, RUNNING_PROGRAMS_UNKNOWN;

<* What the output folder belongs to (and what Launch Game starts for it, launcher). *>
enum TargetKind : char
{
	LONGSHOT,          // a Longshot (stable) game's mods folder
	LONGSHOT_NIGHTLY,  // a Longshot Nightly profile's mods folder
	TRIFORCE,          // a Triforce game's mods folder
	EMULATOR,          // an emulator's load/<title id> folder
}

fn String TargetKind.label(self)
{
	switch (self)
	{
		case LONGSHOT: return "Longshot";
		case LONGSHOT_NIGHTLY: return "Longshot Nightly";
		case TRIFORCE: return "Triforce";
		case EMULATOR: return "emulator";
	}
}

<*
 Whether the game skips mod folders whose name starts with "." "-" or "_", so a seed is switched off by renaming it to
 _<name> (the emulators move it to load/GogglesOfTruth_off instead). Zig: `switchesSeedsOffByRenaming`.
*>
fn bool TargetKind.switches_seeds_off_by_renaming(self)
{
	switch (self)
	{
		case LONGSHOT:
		case LONGSHOT_NIGHTLY:
		case TRIFORCE:
			return true;
		case EMULATOR:
			return false;
	}
}

<* Where seeds and their saves are for one output folder. Zero-initialised texts are "" (Zig's defaults). *>
struct SaveTarget
{
	TargetKind kind;
	// where the seeds are (Longshot, Longshot Nightly or Triforce mods/, or load/<title id>/)
	String mods;
	String[] save_dirs;
	// emulators: where switched-off seeds go
	String off;
	// emulators: the emulator's own folder, when it's portable
	String exe_dir;
	// a warning to show (the emulator reads its mods elsewhere)
	String note;
}

<* Messages for the log, and the reason when a step fails (Zig: `Messages`). Set up with `init`. *>
struct SaveMessages
{
	Allocator allocator;
	List{String} lines;
	String failure;
}

fn SaveMessages* SaveMessages.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator, .failure = "" };
	self.lines.init(allocator, 8);
	return self;
}

<* Adds a line (Zig `{s}` / `{d}` are `%s` / `%d` here). *>
fn void SaveMessages.add(&self, String format, args...) @format(1)
{
	self.lines.push(string::format(self.allocator, format, ...args));
}

<* Records why the step failed and returns SAVE_FAILED, for `return messages.fail(...)~;`. *>
fn fault SaveMessages.fail(&self, String format, args...) @format(1)
{
	self.failure = string::format(self.allocator, format, ...args);
	return SAVE_FAILED;
}

<* The name Zig's @errorName gave the same fs failure (fs only returns these), so the messages read the same. *>
fn String zig_error_name(fault failure) @local
{
	switch (failure)
	{
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		default: return "IoFailed";
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Where things are
// ---------------------------------------------------------------------------------------------------------------------

<* "slot_" and one or more digits (Zig: `isSlotName`). *>
fn bool is_slot_name(String name)
{
	if (!name.starts_with("slot_") || name.len == 5) return false;
	foreach (c : name[5..]) if (c < '0' || c > '9') return false;
	return true;
}

fn bool looks_like_save(String folder) @local => @pool()
{
	String[]? names = fs::list_dir(tmem, folder);
	if (catch names) return false;
	foreach (name : names)
	{
		if (name == "option.sav" || name == "account.sav" || is_slot_name(name)) return true;
	}
	return false;
}

fn String[] account_dirs(Allocator allocator, String[] parents) @local
{
	List{String} found;
	found.init(allocator, 4);
	foreach (parent : parents)
	{
		String[]? names = fs::list_dir_sorted(allocator, parent);
		if (catch names) continue;
		foreach (name : names)
		{
			String folder = fs::join(allocator, parent, name);
			if (fs::is_dir(folder) && looks_like_save(folder)) found.push(folder);
		}
	}
	return found.array_view();
}

<* Longshot (stable)'s account save folders (see the top of this file). Zig: `longshotSaveDirs`. *>
fn String[] longshot_save_dirs(Allocator allocator, ProgramEnvironment* environment)
{
	$if host::HOST_SYSTEM == WINDOWS:
		String root = fs::join(allocator, environment.roaming_app_data(allocator), "Longshot", "save");
		return account_dirs(allocator, { root });
	$else
	String data = environment.xdg_data(allocator);
	String config = environment.xdg_config(allocator);
	// Longshot's docs (docs/user/saves.md): ${XDG_DATA_HOME:-~/.local/share}/longshot/save on Linux; the launcher's
	// docs also name longshot/user/save
	return account_dirs(allocator, {
		fs::join(allocator, data, "longshot", "save"),
		fs::join(allocator, data, "longshot", "user", "save"),
		fs::join(allocator, data, "Longshot", "save"),
		fs::join(allocator, config, "Longshot", "save"),
	});
	$endif
}

<* A Longshot Nightly profile's account save folders: <profile>/saves/save/<account>. Zig: `longshotNightlySaveDirs`. *>
fn String[] longshot_nightly_save_dirs(Allocator allocator, String profile_folder)
{
	return account_dirs(allocator, { fs::join(allocator, profile_folder, "saves", "save") });
}

<* A Triforce game's account save folders: <game>/user/save/<account>. Zig: `triforceSaveDirs`. *>
fn String[] triforce_save_dirs(Allocator allocator, String game_folder)
{
	return account_dirs(allocator, { fs::join(allocator, game_folder, "user", "save") });
}

<* The emulator's user folder if `out` is its load/<title id> folder, else NOT_A_SAVE_TARGET. Zig: `emulatorUserDir`. *>
fn String? emulator_user_dir(Allocator allocator, String out)
{
	String? absolute_path = fs::absolute(allocator, out);
	if (catch absolute_path) return NOT_A_SAVE_TARGET~;
	if (!modsfolders::equals_ignoring_ascii_case(fs::basename(absolute_path), TITLE_ID)) return NOT_A_SAVE_TARGET~;
	String load = fs::dirname(absolute_path);
	if (!modsfolders::equals_ignoring_ascii_case(fs::basename(load), "load")) return NOT_A_SAVE_TARGET~;
	return fs::dirname(load);
}

// The emulator's settings don't set that folder (Zig: null from emulatorDirSetting).
excuse SETTING_NOT_SET @local;

<* A folder setting (nand_directory, load_directory) from the emulator's config/qt-config.ini (or config.ini). *>
fn String? emulator_dir_setting(Allocator allocator, String user, String setting) @local
{
	foreach (config_name : (String[]){ "qt-config.ini", "config.ini" })
	{
		String path = fs::join(allocator, user, "config", config_name);
		char[]? data = fs::read_all(allocator, path);
		if (catch data) continue;
		String text = (String)data;
		// Zig: std.mem.splitScalar(u8, data, '\n'), every piece
		sz line_start = 0;
		while (true)
		{
			sz line_end = text.len;
			if (try newline = text[line_start..].index_of_char('\n')) line_end = line_start + newline;
			String line = text[line_start:line_end - line_start].trim(" \t\r");
			if (line.starts_with(setting))
			{
				String rest = line[setting.len..].trim_left(" \t");
				if (rest.len > 0 && rest[0] == '=')
				{
					String value = rest[1..].trim(" \t").trim("\"");
					if (value.len > 0) return gamefiles::normalize_path(allocator, value);
				}
			}
			if (line_end == text.len) break;
			line_start = line_end + 1;
		}
	}
	return SETTING_NOT_SET~;
}

<* The emulator's NAND folder: its qt-config.ini can move it anywhere, else <user>/nand. *>
fn String emulator_nand_dir(Allocator allocator, String user) @local
{
	return emulator_dir_setting(allocator, user, "nand_directory") ?? fs::join(allocator, user, "nand");
}

<* A warning if the emulator reads its mods from another load folder than <user>/load ("" when it doesn't). *>
fn String emulator_load_note(Allocator allocator, String user) @local
{
	String? load = emulator_dir_setting(allocator, user, "load_directory");
	if (catch load) return "";
	String own = fs::join(allocator, user, "load");
	String load_absolute = fs::absolute(allocator, load) ?? load;
	if (fs::same_path(load_absolute, own)) return "";
	return string::format(allocator,
		"this emulator reads its mods from %s, not from this folder: use %s as the output folder",
		load, fs::join(allocator, load, TITLE_ID));
}

fn String[] emulator_save_dirs(Allocator allocator, String user) @local
{
	String base = fs::join(allocator, emulator_nand_dir(allocator, user), "user", "save", "0000000000000000");
	List{String} found;
	found.init(allocator, 4);
	String[]? profiles = fs::list_dir_sorted(allocator, base);
	if (catch profiles) return found.array_view();
	foreach (profile : profiles)
	{
		String profile_dir = fs::join(allocator, base, profile);
		String[]? titles = fs::list_dir(allocator, profile_dir);
		if (catch titles) continue;
		foreach (title : titles)
		{
			if (modsfolders::equals_ignoring_ascii_case(title, TITLE_ID)) found.push(fs::join(allocator, profile_dir, title));
		}
	}
	return found.array_view();
}

<*
 The save target for output folder `out`; NOT_A_SAVE_TARGET (Zig: null) if it isn't a Longshot, Longshot Nightly,
 Triforce or emulator mods folder. Zig: `targetFor`.
*>
fn SaveTarget? target_for(Allocator allocator, ProgramEnvironment* environment, String out)
{
	if (out.len == 0) return NOT_A_SAVE_TARGET~;
	String? absolute_path = fs::absolute(allocator, out);
	if (catch absolute_path) return NOT_A_SAVE_TARGET~;
	if (longshot::is_mods_folder(out))
	{
		return { .kind = LONGSHOT, .mods = absolute_path, .save_dirs = longshot_save_dirs(allocator, environment) };
	}
	if (try profile_folder = modsfolders::longshot_nightly_profile_of(allocator, out))
	{
		return {
			.kind = LONGSHOT_NIGHTLY,
			.mods = absolute_path,
			.save_dirs = longshot_nightly_save_dirs(allocator, profile_folder),
		};
	}
	if (try game_folder = modsfolders::triforce_game_of(allocator, out))
	{
		return { .kind = TRIFORCE, .mods = absolute_path, .save_dirs = triforce_save_dirs(allocator, game_folder) };
	}
	String user = emulator_user_dir(allocator, out)!;
	// portable emulators keep "user" next to the program
	String exe_dir = modsfolders::equals_ignoring_ascii_case(fs::basename(user), "user") ? fs::dirname(user) : "";
	return {
		.kind = EMULATOR,
		.mods = absolute_path,
		.save_dirs = emulator_save_dirs(allocator, user),
		.off = fs::join(allocator, fs::dirname(absolute_path), EMULATOR_OFF_FOLDER),
		.exe_dir = exe_dir,
		.note = emulator_load_note(allocator, user),
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Seeds
// ---------------------------------------------------------------------------------------------------------------------

<* A randomizer seed's folder name, switched on or off ("_" first). Zig: `isSeed`. *>
fn bool is_seed(String name) => longshot::is_seed_name(name.trim_left("_"));

<* GoT_X for "_GoT_X" or "_GoT_X (2)" (and the same for legacy GogglesOfTruth_X folders). Points into `folder_name`. Zig: `seedName`. *>
fn String seed_name(String folder_name)
{
	String name = folder_name.trim_left("_");
	if (name.ends_with(")"))
	{
		if (try open_index = name.rindex_of(" ("))
		{
			String digits = name[open_index + 2 : name.len - 1 - (open_index + 2)];
			bool all_digits = digits.len > 0;
			foreach (c : digits) if (c < '0' || c > '9') all_digits = false;
			if (all_digits) return name[:open_index];
		}
	}
	return name;
}

<*
 Do two seed folder names (or save-folder markers) name the same seed? GoT_X and the legacy GogglesOfTruth_X do, so a
 seed made again under the 0.9.0 name still owns the saves its marker gives the old name (switched off "_" and " (2)"
 copies count too).
*>
fn bool is_same_seed(String first_name, String second_name)
{
	return longshot::seed_name_without_prefix(seed_name(first_name)) == longshot::seed_name_without_prefix(seed_name(second_name));
}

<* One seed folder in a target (Zig: `Seed`). *>
struct SaveTargetSeed
{
	String name;
	String folder;
	bool on;
	// the folder's modification time, nanoseconds since 1970 (Zig: i96)
	int128 mtime;
}

<* Every seed in the target, newest first. Zig: `seeds`. *>
fn SaveTargetSeed[] seeds(Allocator allocator, SaveTarget target)
{
	List{SaveTargetSeed} found;
	found.init(allocator, 8);
	String[2] place_dirs = { target.mods, target.off };
	bool[2] place_is_on = { true, false };
	foreach (place_index, place_dir : place_dirs)
	{
		if (place_dir.len == 0) continue;
		String[]? names = fs::list_dir(allocator, place_dir);
		if (catch names) continue;
		foreach (name : names)
		{
			String folder = fs::join(allocator, place_dir, name);
			if (!fs::is_dir(folder) || !is_seed(name)) continue;
			found.push({
				.name = seed_name(name),
				.folder = folder,
				.on = place_is_on[place_index] && !longshot::is_switched_off(name),
				.mtime = fs::modified_time(folder) ?? 0,
			});
		}
	}
	SaveTargetSeed[] sorted = found.array_view();
	// newest first; a stable sort, as Zig's std.mem.sort (equal times keep the order they were listed in)
	for (usz index = 1; index < sorted.len; index++)
	{
		SaveTargetSeed moving = sorted[index];
		usz place = index;
		while (place > 0 && moving.mtime > sorted[place - 1].mtime)
		{
			sorted[place] = sorted[place - 1];
			place--;
		}
		sorted[place] = moving;
	}
	return sorted;
}

<* The folder of seed `name` (switched on or off); SEED_NOT_FOUND (Zig: null). Zig: `seedFolder`. *>
fn String? seed_folder(Allocator allocator, SaveTarget target, String name)
{
	String? found = SEED_NOT_FOUND~;
	foreach (seed : seeds(allocator, target))
	{
		if (seed.name != name) continue;
		if (seed.on) return seed.folder;
		if (catch found) found = seed.folder;
	}
	return found;
}

<* Makes `name` the only seed the game loads. Returns its folder. Zig: `switchOn`. *>
fn String? switch_on(Allocator allocator, SaveTarget target, String name, SaveMessages* messages)
{
	String? found_folder = seed_folder(allocator, target, name);
	if (catch found_folder) return messages.fail("seed %s not found in %s", name, target.mods)~;
	String folder = found_folder;
	String wanted = fs::join(allocator, target.mods, name);
	if (!fs::same_path(folder, wanted))
	{
		if (fs::exists(wanted)) return messages.fail("can't switch %s on: %s already exists", name, wanted)~;
		if (catch failure = fs::rename(folder, wanted))
		{
			return messages.fail("couldn't move %s (close the game first): %s", folder, zig_error_name(failure))~;
		}
		folder = wanted;
	}
	String[] left;
	switch (target.kind)
	{
		case LONGSHOT:
		case LONGSHOT_NIGHTLY:
		case TRIFORCE:
			longshot::switch_off_other_seeds(allocator, target.mods, name);
			left = longshot::active_seeds(allocator, target.mods, name);
		case EMULATOR:
			left = switch_off_emulator_seeds(allocator, target, name);
	}
	if (left.len > 0)
	{
		return messages.fail("these seeds couldn't be switched off (close the game first): %s",
			string::join(allocator, left, ", "))~;
	}
	return folder;
}

<*
 Moves every other seed out of load/<title id> into load/GogglesOfTruth_off. Returns the ones that failed. Zig:
 `switchOffEmulatorSeeds`.
*>
fn String[] switch_off_emulator_seeds(Allocator allocator, SaveTarget target, String keep)
{
	List{String} failed;
	failed.init(allocator, 4);
	String[]? names = fs::list_dir_sorted(allocator, target.mods);
	if (catch names) return failed.array_view();
	foreach (name : names)
	{
		String path = fs::join(allocator, target.mods, name);
		if (name == keep || !is_seed(name) || !fs::is_dir(path)) continue;
		(void)fs::make_path(target.off);
		String destination = fs::join(allocator, target.off, name);
		for (usz number = 2; fs::exists(destination); number++)
		{
			destination = fs::join(allocator, target.off, string::format(allocator, "%s (%d)", name, number));
		}
		if (catch fs::rename(path, destination)) failed.push(name);
	}
	return failed.array_view();
}

// ---------------------------------------------------------------------------------------------------------------------
// The game must be closed
// ---------------------------------------------------------------------------------------------------------------------

// Zig's std.process.run(.stdout_limit = .limited(16 << 20)): longer output fails the listing.
const sz PROCESS_LIST_LIMIT @local = 16 << 20;

<*
 The program's whole standard output, or a fault when it can't be run or writes more than PROCESS_LIST_LIMIT bytes.
 Zig: std.process.run (its exit code isn't looked at there either), with this program's environment. No console
 window opens (NO_WINDOW), as the program runs from a window. Its error output is captured and dropped, like Zig's; it is read only after the standard
 output, which is fine for tasklist and ps (their error output is a line or two).
*>
fn String? program_output(Allocator allocator, String[] command_line) @local
{
	// INHERIT_ENV: C3 starts the program with no environment variables otherwise, and tasklist then fails ("The
	// specified module could not be found"); Zig's std.process.run passes the program's own environment
	Process child = process::spawn(command_line, SpawnOptions.NO_WINDOW | SpawnOptions.INHERIT_ENV)!;
	defer (void)child.destroy();
	DString output;
	output.init(allocator, 64 * 1024);
	char[4096] buffer;
	while (true)
	{
		sz read_count = child.read_stdout(&buffer[0], buffer.len)!;
		if (read_count <= 0) break;
		output.append(buffer[:read_count]);
		if (output.len() > PROCESS_LIST_LIMIT) return RUNNING_PROGRAMS_UNKNOWN~;
	}
	child.join()!;
	return output.str_view();
}

<* The names of running programs (lower case); RUNNING_PROGRAMS_UNKNOWN (Zig: null) when they can't be listed. *>
fn String[]? process_names(Allocator allocator) @local
{
	String[] command_line = host::HOST_SYSTEM == WINDOWS
		? (String[]){ "tasklist", "/FO", "CSV", "/NH" }
		: (String[]){ "ps", "-A", "-o", "stat=,comm=" };
	String? output = program_output(allocator, command_line);
	if (catch output) return RUNNING_PROGRAMS_UNKNOWN~;
	List{String} names;
	names.init(allocator, 256);
	// Zig: std.mem.splitScalar(u8, stdout, '\n'), every piece
	sz line_start = 0;
	while (true)
	{
		sz line_end = output.len;
		if (try newline = output[line_start..].index_of_char('\n')) line_end = line_start + newline;
		String line = output[line_start:line_end - line_start].trim(" \t\r");
		if (line.len > 0)
		{
			String name;
			bool is_program_line = true;
			if (host::HOST_SYSTEM == WINDOWS)
			{
				if (line[0] != '"')
				{
					is_program_line = false;
				}
				else
				{
					sz end = line.index_of("\",\"") ?? line.len;
					name = line[:end].trim("\"");
				}
			}
			else
			{
				// "<state> <program>". Why the state: a program that has exited but whose parent hasn't collected it
				// yet (a zombie, state Z, "<defunct>") is still listed; a Longshot launcher started by the window
				// stayed so after the game closed, and rebuilding the seed was refused as if the game were running
				sz state_end = line.index_of_char(' ') ?? line.len;
				if (line[0] == 'Z') is_program_line = false;
				name = fs::basename(line[state_end..].trim(" \t"));
			}
			if (is_program_line && name.len > 0) names.push(name.to_lower_copy(allocator));
		}
		if (line_end == output.len) break;
		line_start = line_end + 1;
	}
	return names.array_view();
}

<*
 The name of a running game/emulator program that could have the saves open, "" if none;
 RUNNING_PROGRAMS_UNKNOWN (Zig: null) if that can't be told. Zig: `gameRunning`.
*>
fn String? game_running(Allocator allocator, SaveTarget target)
{
	String[] names = process_names(allocator)!;
	List{String} program_files;
	program_files.init(allocator, 8);
	if (target.kind == EMULATOR && target.exe_dir.len > 0)
	{
		if (try found = fs::list_dir(allocator, target.exe_dir))
		{
			foreach (name : found)
			{
				String lower = name.to_lower_copy(allocator);
				if (lower.ends_with(".exe")) program_files.push(lower);
			}
		}
	}
	foreach (name : names)
	{
		switch (target.kind)
		{
			// the game itself, not its launcher (the launcher doesn't hold the saves)
			case LONGSHOT:
			case LONGSHOT_NIGHTLY:
				if (name.starts_with("longshot") && !name.contains("launcher")) return name;
			case TRIFORCE:
				if (name.starts_with("triforce") && !name.contains("setup") && !name.contains("launcher")) return name;
			case EMULATOR:
				foreach (program_file : program_files) if (program_file == name) return name;
				String stem = name[:name.index_of_char('.') ?? name.len];
				String base = stem[:stem.index_of_char('-') ?? stem.len];
				foreach (emulator : EMULATOR_PROGRAM_NAMES) if (emulator == base) return name;
		}
	}
	return "";
}

// ---------------------------------------------------------------------------------------------------------------------
// The swap
// ---------------------------------------------------------------------------------------------------------------------

<* The seed named in a save folder's marker; NO_OWNER (Zig: null) when there is none. Zig: `owner`. *>
fn String? owner(Allocator allocator, String save_dir)
{
	String path = fs::join(allocator, save_dir, MARKER);
	char[]? data = fs::read_all(allocator, path);
	if (catch data) return NO_OWNER~;
	String name = ((String)data).trim(" \t\r\n");
	if (name.len == 0) return NO_OWNER~;
	return name;
}

<* The names in save folder `folder` that belong to a seed (all but SHARED_FILES), in the order the folder lists them. *>
fn String[] seed_files(Allocator allocator, String folder) @local
{
	List{String} found;
	found.init(allocator, 8);
	String[]? names = fs::list_dir(allocator, folder);
	if (catch names) return found.array_view();
	foreach (name : names)
	{
		bool is_shared = false;
		foreach (shared_name : SHARED_FILES) if (shared_name == name) is_shared = true;
		if (!is_shared) found.push(name);
	}
	return found.array_view();
}

<* A slot folder in `folder` holds something. *>
fn bool has_progress(Allocator allocator, String folder) @local
{
	foreach (name : seed_files(allocator, folder))
	{
		if (!is_slot_name(name)) continue;
		String path = fs::join(allocator, folder, name);
		if (!fs::is_dir(path)) continue;
		String[]? inside = fs::list_dir(allocator, path);
		if (catch inside) continue;
		if (inside.len > 0) return true;
	}
	return false;
}

<* Deletes a file or a folder tree; failures are ignored (as in Zig: the copy over it reports them). *>
fn void remove_any(String path) @local
{
	if (fs::is_dir(path))
	{
		(void)fs::delete_tree(path);
	}
	else
	{
		(void)fs::delete_file(path);
	}
}

fn void? copy_items(Allocator allocator, String source, String destination, String[] names, SaveMessages* messages) @local
{
	if (catch failure = fs::make_path(destination))
	{
		return messages.fail("couldn't create %s: %s", destination, zig_error_name(failure))~;
	}
	foreach (name : names)
	{
		String from = fs::join(allocator, source, name);
		String to = fs::join(allocator, destination, name);
		remove_any(to);
		if (fs::is_dir(from))
		{
			if (catch failure = fs::copy_tree(from, to))
			{
				return messages.fail("couldn't copy %s: %s", from, zig_error_name(failure))~;
			}
		}
		else
		{
			if (catch failure = fs::copy_file(from, to))
			{
				return messages.fail("couldn't copy %s: %s", from, zig_error_name(failure))~;
			}
		}
	}
}

<* <seed folder>/saves/<account> for `seed`; SEED_NOT_FOUND (Zig: null) when the seed isn't in the target. *>
fn String? store_dir(Allocator allocator, SaveTarget target, String seed, String save_dir) @local
{
	String? folder = seed_folder(allocator, target, seed);
	if (catch folder)
	{
		// a marker with a legacy GogglesOfTruth_ name whose seed now has only its GoT_ folder (or the other way round)
		foreach (other : seeds(allocator, target))
		{
			if (is_same_seed(other.name, seed)) return fs::join(allocator, other.folder, STORE_FOLDER, fs::basename(save_dir));
		}
		return SEED_NOT_FOUND~;
	}
	return fs::join(allocator, folder, STORE_FOLDER, fs::basename(save_dir));
}

<*
 The saves of `seed` kept with another folder of the same seed (its legacy GogglesOfTruth_<seed> folder when the seed
 is now GoT_<seed>, or the other way round) for account `save_dir`, when they are there and fit `seed`'s settings.txt
 (the same placements; no record: trusted). SEED_NOT_FOUND when there are none. They are copied, never moved: the
 older folder keeps its own.
*>
fn String? legacy_stored_dir(Allocator allocator, SaveTarget target, String seed, String save_dir) @local
{
	String? seed_folder_now = seed_folder(allocator, target, seed);
	String current_identity = "";
	if (try folder = seed_folder_now)
	{
		current_identity = (String)fs::read_all(allocator, fs::join(allocator, folder, "settings.txt")) ?? "";
	}
	foreach (other : seeds(allocator, target))
	{
		if (other.name == seed || !is_same_seed(other.name, seed)) continue;
		String stored_at = fs::join(allocator, other.folder, STORE_FOLDER, fs::basename(save_dir));
		if (!fs::is_dir(stored_at) || seed_files(allocator, stored_at).len == 0) continue;
		if (try recorded = fs::read_all(allocator, fs::join(allocator, stored_at, IDENTITY_FILE)))
		{
			if (!saves_fit_seed((String)recorded, current_identity)) continue;
		}
		return stored_at;
	}
	return SEED_NOT_FOUND~;
}

<* settings.txt of the seed folder that holds `stored_dir` (<seed>/saves/<account>), "" when unreadable. *>
fn String identity_of(Allocator allocator, String stored_dir) @local
{
	String path = fs::join(allocator, fs::dirname(fs::dirname(stored_dir)), "settings.txt");
	return (String)fs::read_all(allocator, path) ?? "";
}

<*
 Do saves stored with settings.txt `recorded` fit the seed folder's settings.txt now (`current`)? They do when both
 builds place the items the same way (same logic version, seed and settings string), even if a later release rebuilt
 the seed with fixes. A text that can't be read is compared as it is.
*>
fn bool saves_fit_seed(String recorded, String current) @local
{
	SeedInfo? recorded_info = seedinfo::parse_settings_text(recorded);
	if (catch recorded_info) return recorded == current;
	SeedInfo? current_info = seedinfo::parse_settings_text(current);
	if (catch current_info) return recorded == current;
	return recorded_info.has_same_placements(current_info);
}

<* A timestamp for backup folder names (UTC): YYYYMMDD-HHMMSS. *>
fn String stamp(Allocator allocator) @local
{
	long seconds = (long)time::now() / (long)time::SEC;
	UtcDateTime now = crashlog::date_time_from_seconds(seconds);
	return string::format(allocator, "%04d%02d%02d-%02d%02d%02d",
		now.year, now.month, now.day, now.hour, now.minute, now.second);
}

<* Puts `new_seed`'s save slots into the game, after storing the ones there now. The lines say what happened. *>
fn void? switch_saves(Allocator allocator, ProgramEnvironment* environment, SaveTarget target, String new_seed,
	SaveMessages* messages)
{
	if (target.save_dirs.len == 0)
	{
		messages.add("no %s save folder yet (the game hasn't saved): %s starts with new saves", target.kind.label(), new_seed);
		return;
	}
	if (try running = game_running(allocator, target))
	{
		if (running.len > 0) return messages.fail("%s is running; close it first, so its saves can be switched", running)~;
	}
	String backups = fs::join(allocator, environment.app_dir, "save_backups");
	String when = stamp(allocator);
	foreach (save_dir : target.save_dirs)
	{
		switch_save_folder(allocator, target, save_dir, new_seed, backups, when, messages)!;
	}
}

<*
 Rebuilding `seed` (the same seed made again with fixes, the same placements): its saves stay. The game's slots are
 never emptied or moved away for it:
   - slots that are already `seed`'s stay as they are;
   - slots no seed owns are most likely the ones being played with it: they stay in the game too and become `seed`'s
     (a copy goes to save_backups first, in case they were another seed's);
   - slots of another seed are stored with that seed, and `seed`'s stored ones come back, as when switching seeds
     (nothing is deleted before it is copied).
 Zig: `keepSavesForRebuild`.
*>
fn void? keep_saves_for_rebuild(Allocator allocator, ProgramEnvironment* environment, SaveTarget target, String seed,
	SaveMessages* messages)
{
	if (target.save_dirs.len == 0)
	{
		messages.add("no %s save folder yet: nothing to keep", target.kind.label());
		return;
	}
	if (try running = game_running(allocator, target))
	{
		if (running.len > 0) return messages.fail("%s is running; close it first, so its saves stay with %s", running, seed)~;
	}
	String backups = fs::join(allocator, environment.app_dir, "save_backups");
	String when = stamp(allocator);
	foreach (save_dir : target.save_dirs)
	{
		String account = fs::basename(save_dir);
		String? old_owner = owner(allocator, save_dir);
		if (try old_owner && is_same_seed(old_owner, seed))
		{
			// a marker with the seed's legacy GogglesOfTruth_ name: the same seed, now in its GoT_ folder
			if (old_owner != seed) write_marker(allocator, save_dir, seed, messages)!;
			messages.add("%s: %s's saves stay in the game", account, seed);
			continue;
		}
		if (catch old_owner)
		{
			String[] items = seed_files(allocator, save_dir);
			if (has_progress(allocator, save_dir))
			{
				String copy = fs::join(allocator, backups,
					string::format(allocator, "%s before rebuilding %s %s", when, seed, account));
				copy_items(allocator, save_dir, copy, items, messages)!;
				messages.add("%s: the game's slots stay in the game as %s's (a copy is in %s)", account, seed, copy);
			}
			write_marker(allocator, save_dir, seed, messages)!;
			continue;
		}
		switch_save_folder(allocator, target, save_dir, seed, backups, when, messages)!;
	}
}

fn void? write_marker(Allocator allocator, String save_dir, String seed, SaveMessages* messages) @local
{
	String marker_path = fs::join(allocator, save_dir, MARKER);
	String text = string::format(allocator, "%s\n", seed);
	if (catch failure = fs::write_all(marker_path, text))
	{
		return messages.fail("couldn't write %s: %s", marker_path, zig_error_name(failure))~;
	}
}

<* One save folder of switch_saves: store the slots there with the seed that owns them, then bring `new_seed`'s. *>
fn void? switch_save_folder(Allocator allocator, SaveTarget target, String save_dir, String new_seed, String backups,
	String when, SaveMessages* messages) @local
{
	String account = fs::basename(save_dir);
	String? old_owner = owner(allocator, save_dir);
	if (try old_owner && is_same_seed(old_owner, new_seed))
	{
		// a marker with the seed's legacy GogglesOfTruth_ name: the same seed, now in its GoT_ folder
		if (old_owner != new_seed) write_marker(allocator, save_dir, new_seed, messages)!;
		messages.add("%s: already %s's saves", account, new_seed);
		return;
	}
	bool has_old_owner = true;
	if (catch old_owner) has_old_owner = false;
	String old_owner_or_unassigned = old_owner ?? "unassigned";
	String old_owner_or_no_seed = old_owner ?? "no seed";

	// 1. store what's there now
	String[] items = seed_files(allocator, save_dir);
	String? destination = SEED_NOT_FOUND~;
	if (has_old_owner) destination = store_dir(allocator, target, old_owner_or_unassigned, save_dir);
	bool to_backup = false;
	if (catch destination)
	{
		if (has_progress(allocator, save_dir))
		{
			destination = fs::join(allocator, backups,
				string::format(allocator, "%s %s %s", when, old_owner_or_unassigned, account));
			to_backup = true;
		}
	}
	if (try stored_at = destination)
	{
		if (items.len > 0)
		{
			if (fs::is_dir(stored_at) && seed_files(allocator, stored_at).len > 0)
			{
				// why: an older stored copy of that seed's saves is moved aside, never deleted: the game folder may
				// hold fewer slots than it (or none), and a slot only in the older copy would be lost
				String older = fs::join(allocator, backups,
					string::format(allocator, "%s %s (older stored saves) %s", when, old_owner_or_unassigned, account));
				(void)fs::make_path(backups);
				if (catch failure = fs::rename(stored_at, older))
				{
					return messages.fail("couldn't move %s: %s", stored_at, zig_error_name(failure))~;
				}
				messages.add("%s: the older stored saves of %s were moved to %s", account, old_owner_or_no_seed, older);
			}
			copy_items(allocator, save_dir, stored_at, items, messages)!;
			if (!to_backup)
			{
				String identity_path = fs::join(allocator, stored_at, IDENTITY_FILE);
				if (catch failure = fs::write_all(identity_path, identity_of(allocator, stored_at)))
				{
					return messages.fail("couldn't write %s: %s", identity_path, zig_error_name(failure))~;
				}
			}
			messages.add("%s: saves of %s kept in %s", account, old_owner_or_no_seed, stored_at);
		}
	}

	// 2. bring in the new seed's (or empty slots)
	String? source = store_dir(allocator, target, new_seed, save_dir);
	String[] stored = {};
	if (try source && fs::is_dir(source)) stored = seed_files(allocator, source);
	if (stored.len > 0)
	{
		String identity_path = fs::join(allocator, source!!, IDENTITY_FILE);
		// no record: trust it
		bool same = true;
		if (try recorded = fs::read_all(allocator, identity_path))
		{
			same = saves_fit_seed((String)recorded, identity_of(allocator, source!!));
		}
		if (!same)
		{
			String stale = fs::join(allocator, backups,
				string::format(allocator, "%s %s (older seed of that name) %s", when, new_seed, account));
			(void)fs::make_path(backups);
			if (catch failure = fs::rename(source!!, stale))
			{
				return messages.fail("couldn't move %s: %s", source!!, zig_error_name(failure))~;
			}
			messages.add("%s: %s's stored saves are from another seed of the same name; moved to %s", account, new_seed, stale);
			stored = {};
		}
	}
	if (stored.len == 0)
	{
		// nothing stored with the seed itself: the saves kept with its legacy GogglesOfTruth_ folder are its own
		if (try legacy_source = legacy_stored_dir(allocator, target, new_seed, save_dir))
		{
			source = legacy_source;
			stored = seed_files(allocator, legacy_source);
			messages.add("%s: %s's saves come from %s (its folder before the GoT_ name)", account, new_seed, legacy_source);
		}
	}
	foreach (name : items)
	{
		bool in_stored = false;
		foreach (stored_name : stored) if (stored_name == name) in_stored = true;
		if (in_stored || is_slot_name(name)) remove_any(fs::join(allocator, save_dir, name));
	}
	if (stored.len > 0)
	{
		copy_items(allocator, source!!, save_dir, stored, messages)!;
		messages.add("%s: %s's saves restored", account, new_seed);
	}
	else
	{
		messages.add("%s: new saves for %s (empty slots)", account, new_seed);
	}
	write_marker(allocator, save_dir, new_seed, messages)!;
}

<* Switches `name` on (and every other seed off) and gives it its own saves. Zig: `play`. *>
fn void? play(Allocator allocator, ProgramEnvironment* environment, SaveTarget target, String name, SaveMessages* messages)
{
	if (try running = game_running(allocator, target))
	{
		if (running.len > 0) return messages.fail("%s is running; close it first", running)~;
	}
	switch_on(allocator, target, name, messages)!;
	switch_saves(allocator, environment, target, name, messages)!;
}

// ---------------------------------------------------------------------------------------------------------------------
// Removing a seed (written in C3, 0.9.0: the seed list's Remove button)
// ---------------------------------------------------------------------------------------------------------------------

<*
 Where removing a seed puts the save slots that were in the game for it: inside the seed's own folder, next to its
 stored saves (<seed folder>/saves), so they go wherever the folder goes (the Recycle Bin) and can be restored with it.
*>
const String SAVES_IN_GAME_WHEN_REMOVED_FOLDER = "saves_in_game_when_removed";

<* How a removed seed's folder leaves the disk: the window moves it to the Recycle Bin; the tests delete it. *>
alias SeedFolderDiscarder = fn void?(String folder);

<*
 Do the game's saves in a folder whose marker says `marker_seed` belong to seed `seed_name` (in folder `seed_folder`)?
 They do when the marker names it, or names the same seed under its other prefix (GoT_ / GogglesOfTruth_) while no
 other folder of that seed is left to own them.
*>
fn bool saves_belong_to_removed_seed(Allocator allocator, SaveTarget target, String marker_seed, String seed_name,
	String seed_folder) @local
{
	if (marker_seed == seed_name) return true;
	if (!is_same_seed(marker_seed, seed_name)) return false;
	foreach (other : seeds(allocator, target))
	{
		if (is_same_seed(other.name, seed_name) && !fs::same_path(other.folder, seed_folder)) return false;
	}
	return true;
}

<*
 Removes seed `seed_name` (its folder `seed_folder`) and everything it changed in the game, never touching another
 seed's saves or folders:
   1. the game's save slots that are this seed's (their marker names it) are copied into the seed's folder
      (SAVES_IN_GAME_WHEN_REMOVED_FOLDER/<account>), so they leave with it;
   2. the seed's folder, with its stored saves, goes (`discard_folder`: the Recycle Bin);
   3. those save slots and their marker leave the game's save folders: the game starts with empty slots, as before
      any seed (option.sav, the game's own options, and account.sav stay, as when switching seeds);
   4. Longshot Nightly: the seed leaves the profile's mod list (profile.json), unless another folder of the same name
      is still there; emulators: the GogglesOfTruth_off folder goes once no switched-off seed is left in it.
 Nothing is changed before the game is known to be closed and the folder known to be one of the target's seeds. Faults:
 SAVE_FAILED (game running, folder not found, a save that couldn't be copied: nothing is removed), or
 `discard_folder`'s own fault (the folder is still there, and so are the game's slots). The lines say what happened.
*>
fn void? remove_seed(Allocator allocator, SaveTarget target, String seed_name, String seed_folder,
	SeedFolderDiscarder discard_folder, SaveMessages* messages)
{
	if (try running = game_running(allocator, target))
	{
		if (running.len > 0) return messages.fail("%s is running; close it first, then remove the seed", running)~;
	}
	bool listed = false;
	foreach (seed : seeds(allocator, target))
	{
		if (seed.name == seed_name && fs::same_path(seed.folder, seed_folder)) listed = true;
	}
	if (!listed) return messages.fail("%s's folder wasn't found in %s", seed_name, target.mods)~;

	// 1. the save slots in the game that are this seed's go into its folder first
	List{String} save_dirs_to_empty;
	save_dirs_to_empty.init(allocator, 2);
	foreach (save_dir : target.save_dirs)
	{
		String? marker_seed = owner(allocator, save_dir);
		if (catch marker_seed) continue;
		if (!saves_belong_to_removed_seed(allocator, target, marker_seed, seed_name, seed_folder)) continue;
		// every file that belongs to a seed is copied (account.sav too, so the copy is whole); only the slots leave
		String[] items = seed_files(allocator, save_dir);
		if (has_progress(allocator, save_dir))
		{
			String kept_at = fs::join(allocator, seed_folder, SAVES_IN_GAME_WHEN_REMOVED_FOLDER, fs::basename(save_dir));
			copy_items(allocator, save_dir, kept_at, items, messages)!;
		}
		save_dirs_to_empty.push(save_dir);
	}

	// 2. the folder, with every save copied into it
	if (catch failure = discard_folder(seed_folder))
	{
		// the discarder's own fault goes back (the window explains a Recycle Bin's), the reason in the messages
		messages.failure = string::format(messages.allocator, "couldn't remove %s (close the game and any window showing that folder)", seed_folder);
		return failure~;
	}
	messages.add("%s's folder and the saves kept in it are removed", seed_name);

	// 3. the game's slots that were this seed's
	foreach (save_dir : save_dirs_to_empty)
	{
		foreach (name : seed_files(allocator, save_dir)) if (is_slot_name(name)) remove_any(fs::join(allocator, save_dir, name));
		remove_any(fs::join(allocator, save_dir, MARKER));
		messages.add("%s: %s's save slots left the game (it starts with empty slots)", fs::basename(save_dir), seed_name);
	}

	// 4. what the game keeps about its mods
	bool same_name_left = false;
	foreach (seed : seeds(allocator, target)) if (seed.name == seed_name) same_name_left = true;
	if (target.kind == LONGSHOT_NIGHTLY && !same_name_left)
	{
		if (try profile_folder = modsfolders::longshot_nightly_profile_of(allocator, target.mods))
		{
			bool? taken_out = longshot::remove_mod_from_profile(profile_folder, seed_name, longshot::mod_id_of(allocator, seed_name));
			if (catch taken_out)
			{
				messages.add("Longshot's mod list (profile.json) couldn't be changed: remove %s in Longshot's Mods tab", seed_name);
			}
			else if (taken_out)
			{
				messages.add("%s left Longshot's mod list", seed_name);
			}
		}
	}
	if (target.kind == EMULATOR && target.off.len > 0 && fs::is_dir(target.off))
	{
		String[]? left_off = fs::list_dir(allocator, target.off);
		if (try left_off && left_off.len == 0) (void)fs::delete_tree(target.off);
	}
}
