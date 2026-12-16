// Hardcore's Death Erases the Save, the part outside the game: putting the save slots of a seed whose run ended back
// to the start of the run (Zig src/platform/hardcoresaves.zig).
//
// Why outside the game: the game has no way to delete a save slot from an event or a logic module, and nothing it
// knows at the moment of death reaches a save slot (0.8.9, in-game: its autosaves and its temporary save are refused
// during Game Over, and its Game Over save holds the game as it was at the last safety point). What the game does
// write is the account's option.sav, on the way back to the title screen (one file written after each death). So the
// Game Over flow (generator/hardcore) adds one to DEATH_COUNT_FLAG, an Int kept in option.sav, and the in-game
// overlay puts the seed's slots back to the start when an option.sav holds a higher count than the deaths it
// already handled in this game, then sets the count on disk back to 0. Why back to 0: the game counts from 0 again
// each time it starts, Longshot writes option.sav again when the game starts, and the game may write its count again
// after a death; a count left on disk looked like a new death at the next game start (0.8.9, in-game: a game start
// put the saves back, and the real death after it, counted 1 again, was missed). With the count cleared once
// handled, a count above 0 on disk is always a death not handled yet (one the overlay wasn't running for, too).
//
// Who looks: the in-game overlay in Longshot and Triforce (overlay/OverlayModel, with a message over the game), and
// the window's Checklist tab for an emulator's mods folder (ui/ChecklistTab, while the window is open), which the
// overlay can't be put into. Never both for one game: they could copy the same files at the same moment.
//
// The start: the new game's first save (start items already given), kept as the account's start snapshot in
// <seed folder>/hardcore_start_snapshot/<account> once it is the only slot with a save. On a death every slot that
// holds a save gets the snapshot's progress.sav and caption.sav. Why put back and not delete (0.8.9, in-game): with
// the files deleted, the title screen still offered the saves it had read, and Continue went back to the menu when
// it found nothing; with every slot the start, whichever one the game loads is the new run. Why only while it is the
// only slot: later saves are the run's middle, and a death would put the player back there. An account with no
// snapshot (the overlay wasn't installed at the first save) gets its slots deleted as before.
//
// What is put back (or deleted), only for the seed switched on whose folder has SEED_MARKER (written when the seed
// is made with Death Erases the Save on), and only in save folders whose Per-Seed Saves marker names that seed:
//   - every slot_NN/progress.sav and slot_NN/caption.sav of the game's save folders (Longshot's save/<account>),
//   - the same in their working copies, which the game writes while it runs (Longshot's save-work/<account>,
//     Triforce's save-tx/<account>): left there, Longshot would copy them back when it closes,
//   - the same in the seed's own stored saves (<seed folder>/saves/<account>).
// account.sav, option.sav (but for its death count) and the marker stay: they aren't the run's.
//
// MEMORY: everything is allocated with the `scratch` allocator given (pass `tmem` inside a `@pool()`, or an arena);
// nothing is freed piecewise, as in Zig. Running out of memory panics (C3 allocators), so Zig's
// error{OutOfMemory}! results are plain values here. Zig's `env` parameter only carried the file system: it is gone.
module goggles::platform::hardcoresaves;
import std::collections::list;
import goggles::core::fs, goggles::core::hash, goggles::core::bytes, goggles::platform::gamesave, goggles::platform::saves;

<* The file in a seed's folder that says the seed was made with Death Erases the Save. Zig: `seed_marker`. *>
const String SEED_MARKER = "hardcore_death_erases_saves.txt";
<* What that file says (for a player who finds it). Zig: `seed_marker_text`. *>
const String SEED_MARKER_TEXT = "This seed was made with Hardcore: Death Erases the Save. When Link dies, Goggles of Truth (the in-game overlay, or the window for an emulator) puts this seed's save slots back to the start of the run.\n";
<* The save flag the Game Over flow sets (the load backstop's, in the slot: it never reaches a slot file written then). *>
const String DEAD_FLAG = "GogglesOfTruth_Hardcore_SaveIsDead";
<* The account's death count, an Int in option.sav that the Game Over flow adds one to. *>
const String DEATH_COUNT_FLAG = "GogglesOfTruth_Hardcore_DeathCount";
const String OPTION_FILE_NAME = "option.sav";
<* How many deaths were handled (their saves deleted): a number, as text. *>
const String HANDLED_DEATHS_FILE_NAME = "goggles_hardcore_deaths_handled.txt";
<* The files of one save slot. Zig: `slot_file_names`. *>
const String[] SLOT_FILE_NAMES @local = { gamesave::PROGRESS_FILE_NAME, "caption.sav" };
<* The game's working copies of its save folders, beside them: Longshot's save-work, Triforce's save-tx. *>
const String[] WORKING_COPY_FOLDER_NAMES @local = { "save-work", "save-tx" };

<* The folder in a seed's folder that keeps the start snapshots, one folder per account in it. *>
const String START_SNAPSHOT_FOLDER_NAME = "hardcore_start_snapshot";

<* Zig's minInt(i96): "no copy seen yet" for the newest slot copy's write time. *>
const int128 NO_WRITE_TIME_SEEN @local = -((int128)1 << 95);

<* What one look did (all zero: nothing). Zig: `DeathLook`. *>
struct DeathLook
{
	// slot files deleted (0 when there was no new death; only for an account without a start snapshot)
	usz deleted_files;
	// slot files put back to the start snapshot (0 when there was no new death)
	usz replaced_files;
	// files that were to be replaced or deleted but couldn't be (they are tried again at the next look: the death
	// only counts as handled once every slot file is done)
	usz failed_files;
	// the accounts whose start snapshot was taken at this look
	usz snapshots_taken;
}

<* Whether the seed in `seed_folder` was made with Death Erases the Save. Zig: `seedErasesSavesOnDeath`. *>
fn bool seed_erases_saves_on_death(Allocator scratch, String seed_folder)
{
	return fs::is_file(fs::join(scratch, seed_folder, SEED_MARKER));
}

<* Does the Per-Seed Saves marker of `save_dir` name seed `seed_name`? (No marker: no.) *>
fn bool save_folder_belongs_to_seed(Allocator scratch, String save_dir, String seed_name) @local
{
	String? save_owner = saves::owner(scratch, save_dir);
	if (catch save_owner) return false;
	return saves::is_same_seed(save_owner, seed_name);
}

<* The game's working copies of save folder `save_dir` that exist (save-work/<account>, save-tx/<account>), in order. *>
fn void append_working_copies(Allocator scratch, List{String}* folders, String save_dir) @local
{
	String account = fs::basename(save_dir);
	String save_root_parent = fs::dirname(fs::dirname(save_dir));
	foreach (working_copy_name : WORKING_COPY_FOLDER_NAMES)
	{
		String working_copy = fs::join(scratch, save_root_parent, working_copy_name, account);
		if (fs::is_dir(working_copy)) folders.push(working_copy);
	}
}

<*
 Every folder of seed `seed_folder` that holds its saves: the save folders Per-Seed Saves names it in, their working
 copies and the seed's stored saves (only the ones that exist). Allocated with `scratch`. Zig: `seedSaveFolders`.
*>
fn String[] seed_save_folders(Allocator scratch, SaveTarget target, String seed_folder)
{
	String seed_name = saves::seed_name(fs::basename(seed_folder));
	List{String} folders;
	folders.init(scratch);
	foreach (save_dir : target.save_dirs)
	{
		// why the marker check: without it, a save folder of another seed (or of no seed) could be emptied
		if (!save_folder_belongs_to_seed(scratch, save_dir, seed_name)) continue;
		folders.push(save_dir);
		append_working_copies(scratch, &folders, save_dir);
		String stored = fs::join(scratch, seed_folder, "saves", fs::basename(save_dir));
		if (fs::is_dir(stored)) folders.push(stored);
	}
	return folders.array_view();
}

<*
 Follows the death count for one seed in the running game: when it went up, puts the seed's slots back to the start
 (see the top of the file). Made when the game starts (zero-initialised: `DeathWatcher watcher;`); only the thread
 that owns it calls `look`. Zig: `DeathWatcher`.
*>
struct DeathWatcher
{
	// the highest death count whose saves were put back, in this game (the game counts from 0 again each time it
	// starts, and its count can be written again after a death was handled)
	uint deaths_handled;
	// the option.sav files' stamps (summed, wrapping) when they were last read with no death in them, so unchanged
	// files aren't read again; only meaningful when `has_read_stamps` (Zig: `last_read_stamps: ?u128`)
	uint128 last_read_stamps;
	bool has_read_stamps;
}

<*
 One look for seed `seed_folder` (switched on) in `target`. `now_nanoseconds`: the wall clock (nanoseconds since
 1970; take wall_clock::now_nanoseconds(), not time::now(), see docs/api/wall_clock.md): a save file is read only
 once it held still for gamesave::SAVE_QUIET_NANOSECONDS (the game writes it in pieces). `scratch` holds everything
 allocated here. Zig: `DeathWatcher.look`.
*>
fn DeathLook DeathWatcher.look(&self, Allocator scratch, SaveTarget target, String seed_folder, int128 now_nanoseconds)
{
	if (!seed_erases_saves_on_death(scratch, seed_folder)) return {};
	usz snapshots_taken = take_start_snapshots(scratch, target, seed_folder, now_nanoseconds);
	if (snapshots_taken > 0) return { .snapshots_taken = snapshots_taken };
	String[] folders = seed_save_folders(scratch, target, seed_folder);

	List{String} option_paths;
	option_paths.init(scratch);
	uint128 stamps_sum = 0;
	foreach (folder : folders)
	{
		String option_path = fs::join(scratch, folder, OPTION_FILE_NAME);
		FileStamp? stamp = fs::file_stamp(option_path);
		if (catch stamp) continue;
		if (now_nanoseconds - stamp.modified_nanoseconds < gamesave::SAVE_QUIET_NANOSECONDS) return {};
		option_paths.push(option_path);
		// wrapping, as Zig's +%= (C3 unsigned math wraps); the time's bits taken as they are (Zig: @bitCast)
		stamps_sum += (uint128)stamp.modified_nanoseconds + (uint128)stamp.size;
	}
	if (option_paths.len() == 0) return {};
	if (self.has_read_stamps && self.last_read_stamps == stamps_sum) return {};

	uint deaths = count_deaths(scratch, option_paths.array_view());
	if (deaths == 0)
	{
		self.last_read_stamps = stamps_sum;
		self.has_read_stamps = true;
		return {};
	}
	DeathLook result;
	if (deaths > self.deaths_handled)
	{
		result = put_slots_back_to_start(scratch, folders, seed_folder);
		// why only then: with a slot file left (the game had it open), the next look must do it too
		if (result.failed_files > 0) return result;
		self.deaths_handled = deaths;
	}
	// why back to 0: Longshot writes option.sav again when the game starts, and the game may write its count
	// again after a death; a count left on disk would look like a new death then (0.8.9, in-game: a game
	// start put a new run's saves back, and the real death after it was missed). So a count above 0 on disk is
	// always a death not handled yet. (Not read again until the files change: they just did.)
	clear_death_counts(scratch, option_paths.array_view());
	return result;
}

<*
 Sets the death count of every option.sav in `option_paths` that has one above 0 back to 0. A file that can't be
 written now is left (the next look tries again: its count still reads above 0). Zig: `clearDeathCounts`.
*>
fn void clear_death_counts(Allocator scratch, String[] option_paths) @local
{
	foreach (option_path : option_paths)
	{
		char[]? option_bytes = fs::read_all(scratch, option_path);
		if (catch option_bytes) continue;
		GameSave? option_save = gamesave::parse(scratch, option_bytes);
		if (catch option_save) continue;
		defer option_save.free();
		if ((option_save.number(DEATH_COUNT_FLAG) ?? 0) == 0) continue;
		if (!gamesave::set_number_in_place(option_bytes, DEATH_COUNT_FLAG, 0)) continue;
		// a failed write is left for the next look (see above)
		(void)fs::write_all(option_path, option_bytes);
	}
}

<*
 The highest death count among the option.sav files `option_paths` (0 without one). Public for the tests (Zig's
 tests called the private `countDeaths`).
*>
fn uint count_deaths(Allocator scratch, String[] option_paths)
{
	uint deaths = 0;
	foreach (option_path : option_paths)
	{
		char[]? option_bytes = fs::read_all(scratch, option_path);
		if (catch option_bytes) continue;
		GameSave? option_save = gamesave::parse(scratch, option_bytes);
		if (catch option_save) continue;
		defer option_save.free();
		deaths = max(deaths, option_save.number(DEATH_COUNT_FLAG) ?? 0);
	}
	return deaths;
}

<* Puts every slot of seed `seed_folder` back to its start snapshot (see the top of the file). Zig: `putSeedSlotsBackToStart`. *>
fn DeathLook put_seed_slots_back_to_start(Allocator scratch, SaveTarget target, String seed_folder)
{
	return put_slots_back_to_start(scratch, seed_save_folders(scratch, target, seed_folder), seed_folder);
}

<* The start snapshot folder of `account` (a save folder's name) in seed `seed_folder`. Zig: `startSnapshotFolder`. *>
fn String start_snapshot_folder(Allocator scratch, String seed_folder, String account) @local
{
	return fs::join(scratch, seed_folder, START_SNAPSHOT_FOLDER_NAME, account);
}

<*
 Takes the start snapshot of every account of seed `seed_folder` that has none yet and whose live save folders
 (the game's save folder and its working copies, not the seed's stored saves) hold exactly one slot: the new game's
 first save. Its newest copy is taken once it held still. Returns how many snapshots were taken.
 Zig: `takeStartSnapshots`.
*>
fn usz take_start_snapshots(Allocator scratch, SaveTarget target, String seed_folder, int128 now_nanoseconds) @local
{
	String seed_name = saves::seed_name(fs::basename(seed_folder));
	usz snapshots_taken = 0;
	foreach (save_dir : target.save_dirs)
	{
		if (!save_folder_belongs_to_seed(scratch, save_dir, seed_name)) continue;
		String account = fs::basename(save_dir);
		String snapshot_folder = start_snapshot_folder(scratch, seed_folder, account);
		if (fs::is_file(fs::join(scratch, snapshot_folder, gamesave::PROGRESS_FILE_NAME))) continue;

		List{String} live_folders;
		live_folders.init(scratch);
		live_folders.push(save_dir);
		append_working_copies(scratch, &live_folders, save_dir);

		// the one slot holding a save, and the folder with its newest copy ("" = none yet: Zig's null)
		String only_slot_name = "";
		bool has_slot = false;
		bool more_than_one_slot = false;
		String newest_copy_folder = save_dir;
		int128 newest_copy_written = NO_WRITE_TIME_SEEN;
		foreach (folder : live_folders)
		{
			String[]? names = fs::list_dir(scratch, folder);
			if (catch names) continue;
			foreach (slot_name : names)
			{
				if (!slot_name.starts_with("slot_")) continue;
				String progress_path = fs::join(scratch, folder, slot_name, gamesave::PROGRESS_FILE_NAME);
				FileStamp? stamp = fs::file_stamp(progress_path);
				if (catch stamp) continue;
				if (has_slot)
				{
					if (only_slot_name != slot_name) more_than_one_slot = true;
				}
				else
				{
					only_slot_name = slot_name;
					has_slot = true;
				}
				// why >=: the working copies come after the save folder, and the game writes them first, so a
				// tie goes to them
				if (stamp.modified_nanoseconds >= newest_copy_written)
				{
					newest_copy_written = stamp.modified_nanoseconds;
					newest_copy_folder = folder;
				}
			}
		}
		// why not with more than one: the run is past its start (or the overlay came late), and a later save would
		// put a death back to the middle of the run
		if (more_than_one_slot) continue;
		if (!has_slot) continue;
		if (now_nanoseconds - newest_copy_written < gamesave::SAVE_QUIET_NANOSECONDS) continue;
		if (catch fs::make_path(snapshot_folder)) continue;
		// why caption.sav first: progress.sav is what says the snapshot is there
		bool copied_all = true;
		for (usz file_index = SLOT_FILE_NAMES.len; file_index > 0;)
		{
			file_index--;
			String file_name = SLOT_FILE_NAMES[file_index];
			String source = fs::join(scratch, newest_copy_folder, only_slot_name, file_name);
			if (!fs::is_file(source)) continue;
			if (catch fs::copy_file(source, fs::join(scratch, snapshot_folder, file_name)))
			{
				copied_all = false;
				break;
			}
		}
		if (copied_all && fs::is_file(fs::join(scratch, snapshot_folder, gamesave::PROGRESS_FILE_NAME))) snapshots_taken++;
	}
	return snapshots_taken;
}

<*
 Puts every slot holding a save in `folders` back to its account's start snapshot in `seed_folder`; an account
 without one gets its slots deleted (as before snapshots). Empty slots stay empty. Zig: `putSlotsBackToStart`.
*>
fn DeathLook put_slots_back_to_start(Allocator scratch, String[] folders, String seed_folder) @local
{
	DeathLook result;
	foreach (folder : folders)
	{
		String snapshot_folder = start_snapshot_folder(scratch, seed_folder, fs::basename(folder));
		bool has_snapshot = fs::is_file(fs::join(scratch, snapshot_folder, gamesave::PROGRESS_FILE_NAME));
		String[]? names = fs::list_dir(scratch, folder);
		if (catch names) continue;
		foreach (slot_name : names)
		{
			if (!slot_name.starts_with("slot_")) continue;
			bool slot_has_save = fs::exists(fs::join(scratch, folder, slot_name, gamesave::PROGRESS_FILE_NAME));
			foreach (file_name : SLOT_FILE_NAMES)
			{
				String path = fs::join(scratch, folder, slot_name, file_name);
				String snapshot_file = fs::join(scratch, snapshot_folder, file_name);
				if (has_snapshot && slot_has_save && fs::is_file(snapshot_file))
				{
					if (catch fs::copy_file(snapshot_file, path))
					{
						result.failed_files++;
					}
					else
					{
						result.replaced_files++;
					}
					continue;
				}
				if (!fs::exists(path)) continue;
				if (catch fs::delete_file(path))
				{
					result.failed_files++;
				}
				else
				{
					result.deleted_files++;
				}
			}
		}
	}
	return result;
}

<*
 An option.sav holding only the death count (for tests here and in the modules that use this one).
 Zig: the test helper `optionSaveWithDeaths`. Allocated with `allocator`.
*>
fn char[] option_save_with_deaths(Allocator allocator, uint deaths)
{
	uint[2][2] pairs = { { 0, 2 }, { hash::murmur3_flag_hash(DEATH_COUNT_FLAG), deaths } };
	usz data_offset = 0x20 + pairs.len * 8;
	char[] data = alloc::new_array(allocator, char, (sz)data_offset);
	bytes::put_u32(data, 0, 0x01020304);
	bytes::put_u32(data, 8, (uint)data_offset);
	foreach (i, pair : pairs)
	{
		bytes::put_u32(data, (sz)(0x20 + i * 8), pair[0]);
		bytes::put_u32(data, (sz)(0x20 + i * 8 + 4), pair[1]);
	}
	return data;
}
