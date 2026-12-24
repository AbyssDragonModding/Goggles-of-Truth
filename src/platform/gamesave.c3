// Reading the game's own save (slot_NN/progress.sav), for the Checklist tab's Track save (Zig src/platform/gamesave.zig).
// Read only: the save is never written here (set_number_in_place changes bytes the caller holds).
//
// The file, as the game writes it (checked against Longshot saves; the same layout as the game's GameDataList):
//
//   0x00  uint magic 0x01020304, uint format version, uint offset of the data area (where the table ends)
//   0x20  the table: (uint name hash, uint value) pairs up to the data area. A pair whose hash is 0 starts a section
//         and its value is the section's type. The name hash is MurmurHash3 (seed 0) of the flag's name, such as
//         "IsGet.Item_Hookshot" or "DungeonInfo.ForestTemple.SmallKeyNum" (hash::murmur3_flag_hash).
//         type 0  Bool: the value is the flag (0 or 1)
//         type 2  Int: the value is the number
//         type 6  Enum: the value is the MurmurHash3 (seed 0) of the value's name, such as a bottle's contents
//                 "PlayerStatus.AssignableItem.BottleInfo.BottleA.BottleItem" = hash("RedPotion")
//         type 32 Bool64bitKey: one entry, whose value is the offset of a list of ulong keys that runs to the end of
//                 the file. The keys are placed objects that are gone from their stage for good: a freestanding
//                 rupee or item taken (its actor Hash), a Gold Skulltula killed (its actor Hash, and Hash + 2), a
//                 pot broken, a rock lifted.
//   other types (arrays, enums, structs, floats...) aren't read.
//
// Which save: the save folders of the output folder's target (platform/saves.c3): the one Per-Seed Saves says
// belongs to the seed (its goggles_of_truth_seed.txt), else any. Of its slot_NN folders, the progress.sav written
// last: the game writes each autosave to the next slot, so the newest is where the player is now.
//
// MEMORY: running out of memory panics (C3 allocators), so Zig's error.OutOfMemory is gone; the only fault left of
// Zig's ParseError is NOT_A_GAME_SAVE.
module goggles::platform::gamesave;
import std::collections::list, std::collections::map, std::collections::set;
import goggles::core::fs, goggles::core::hash, goggles::core::bytes, goggles::core::wyhash, goggles::platform::saves;
import std::sort;

const String PROGRESS_FILE_NAME = "progress.sav";
const uint SAVE_MAGIC @local = 0x01020304;
// where the (name hash, value) table starts (Zig: `table_start`; public for the tests)
const sz TABLE_START = 0x20;

// The section types the reader knows (Zig: the non-exhaustive enum `SectionType`; any other value is skipped).
const uint SECTION_BOOL_FLAG @local = 0;
const uint SECTION_INT_NUMBER @local = 2;
const uint SECTION_ENUM_VALUE @local = 6;
const uint SECTION_REMOVED_OBJECT_KEYS @local = 32;
// before the table's first section marker: no section (Zig: @enumFromInt(maxInt(u32)))
const uint SECTION_NONE @local = 0xFFFF_FFFF;

// Zig's ParseError.NotAGameSave: the file isn't a progress.sav this reader understands (too short, another magic, a
// table past its end).
excuse NOT_A_GAME_SAVE;
// Zig's null from `number`: the save has no Int flag of that name.
excuse NUMBER_NOT_IN_SAVE;

alias BoolFlagsByNameHash = HashMap{uint, bool};
alias IntNumbersByNameHash = HashMap{uint, uint};
alias EnumValuesByNameHash = HashMap{uint, uint};
alias RemovedObjectKeys = HashSet{ulong};

<* The uint at `offset` of `data`, little-endian. Every caller checked `offset + 4 <= data.len` first. *>
fn uint u32_at_checked(char[] data, sz offset) @local
{
	// cannot fail: the caller's bounds check covers these 4 bytes
	return bytes::u32_at(data, offset)!!;
}

<* The ulong at `offset` of `data`, little-endian. Every caller checked `offset + 8 <= data.len` first. *>
fn ulong u64_at_checked(char[] data, sz offset) @local
{
	// cannot fail: the caller's bounds check covers these 8 bytes
	return bytes::u64_at(data, offset)!!;
}

<* The offset of the data area (the table's end) of a save file's bytes, or NOT_A_GAME_SAVE when they aren't one. *>
fn sz? data_area_offset(char[] data) @local
{
	if (data.len < TABLE_START) return NOT_A_GAME_SAVE~;
	if (u32_at_checked(data, 0) != SAVE_MAGIC) return NOT_A_GAME_SAVE~;
	sz data_offset = (sz)u32_at_checked(data, 8);
	if (data_offset < TABLE_START || data_offset > data.len) return NOT_A_GAME_SAVE~;
	return data_offset;
}

<* The parts of a progress.sav the Checklist reads. Made by `gamesave::parse`; `free()` it (or parse with an arena). *>
struct GameSave
{
	// Bool flags by name hash
	BoolFlagsByNameHash bool_flags;
	// Int flags by name hash
	IntNumbersByNameHash int_numbers;
	// Enum flags by name hash: the hash of the value's name
	EnumValuesByNameHash enum_values;
	// placed objects gone for good (Bool64bitKey keys)
	RemovedObjectKeys removed_object_keys;
}

<* Zig: `GameSave.deinit`. *>
fn void GameSave.free(&self)
{
	self.bool_flags.free();
	self.int_numbers.free();
	self.enum_values.free();
	self.removed_object_keys.free();
}

<*
 Reads a progress.sav's bytes. The result holds no pointer into `data`; its maps are allocated with `allocator`.
 Zig: `GameSave.parse`.
*>
fn GameSave? parse(Allocator allocator, char[] data)
{
	sz data_offset = data_area_offset(data)!;

	GameSave save;
	save.bool_flags.init(allocator);
	save.int_numbers.init(allocator);
	save.enum_values.init(allocator);
	save.removed_object_keys.init(allocator);
	defer catch save.free();
	uint section = SECTION_NONE;
	for (sz pair_at = TABLE_START; pair_at + 8 <= data_offset; pair_at += 8)
	{
		uint name_hash = u32_at_checked(data, pair_at);
		uint value = u32_at_checked(data, pair_at + 4);
		if (name_hash == 0)
		{
			section = value;
			continue;
		}
		switch (section)
		{
			case SECTION_BOOL_FLAG:
				save.bool_flags.set(name_hash, value != 0);
			case SECTION_INT_NUMBER:
				save.int_numbers.set(name_hash, value);
			case SECTION_ENUM_VALUE:
				save.enum_values.set(name_hash, value);
			case SECTION_REMOVED_OBJECT_KEYS:
				if ((sz)value > data.len) return NOT_A_GAME_SAVE~;
				for (sz key_at = (sz)value; key_at + 8 <= data.len; key_at += 8)
				{
					ulong key = u64_at_checked(data, key_at);
					if (key != 0) save.removed_object_keys.add(key);
				}
			default:
				break;
		}
	}
	return save;
}

<* The Bool flag `name` (false when the save has no such flag). *>
fn bool GameSave.flag(&self, String name)
{
	return self.bool_flags.get(hash::murmur3_flag_hash(name)) ?? false;
}

<* The Int flag `name`, or NUMBER_NOT_IN_SAVE (Zig: null) when the save has no such flag. *>
fn uint? GameSave.number(&self, String name)
{
	uint? value = self.int_numbers.get(hash::murmur3_flag_hash(name));
	if (catch value) return NUMBER_NOT_IN_SAVE~;
	return value;
}

<* Does the Enum flag `name` hold the value named `value_name` ("RedPotion")? False when the save has no such flag. *>
fn bool GameSave.enum_is(&self, String name, String value_name)
{
	uint? value_hash = self.enum_values.get(hash::murmur3_flag_hash(name));
	if (catch value_hash) return false;
	return value_hash == hash::murmur3_flag_hash(value_name);
}

<* Does the save have the Enum flag `name` at all? *>
fn bool GameSave.has_enum(&self, String name) => self.enum_values.has_key(hash::murmur3_flag_hash(name));

<* Is the placed object with actor hash `key` gone for good (taken, killed)? Zig: `objectRemoved`. *>
fn bool GameSave.object_removed(&self, ulong key)
{
	return self.removed_object_keys.contains(key);
}

<*
 Sets the Int flag `name` to `value` in a save file's bytes `data`, in place (an Int's value is stored in its table
 entry, so the file keeps its size). False when the file has no such Int or isn't a save file.
 Zig: `GameSave.setNumberInPlace`.
*>
fn bool set_number_in_place(char[] data, String name, uint value)
{
	sz? data_offset = data_area_offset(data);
	if (catch data_offset) return false;
	uint wanted_hash = hash::murmur3_flag_hash(name);
	uint section = SECTION_NONE;
	for (sz pair_at = TABLE_START; pair_at + 8 <= data_offset; pair_at += 8)
	{
		uint name_hash = u32_at_checked(data, pair_at);
		if (name_hash == 0)
		{
			section = u32_at_checked(data, pair_at + 4);
			continue;
		}
		if (section == SECTION_INT_NUMBER && name_hash == wanted_hash)
		{
			bytes::put_u32(data, pair_at + 4, value);
			return true;
		}
	}
	return false;
}

<*
 Every slot's progress.sav of seed `seed_name` among the save folders of `target` (also ones not written yet), in the
 order the folders list them. Allocated with `allocator` (pass an arena or `tmem`: nothing is freed piecewise).
 Zig: `progressFilePaths` (its `env` only carried the file system, gone in C3).
*>
fn String[] progress_file_paths(Allocator allocator, SaveTarget target, String seed_name)
{
	// Per-Seed Saves names the seed each save folder belongs to; without it any save folder is the seed's
	List{String} owned_dirs;
	owned_dirs.init(allocator);
	foreach (save_dir : target.save_dirs)
	{
		String? owner = saves::owner(allocator, save_dir);
		if (catch owner) continue;
		if (saves::is_same_seed(owner, seed_name)) owned_dirs.push(save_dir);
	}
	String[] dirs = owned_dirs.len() > 0 ? owned_dirs.array_view() : target.save_dirs;
	List{String} paths;
	paths.init(allocator);
	foreach (save_dir : dirs)
	{
		String[]? names = fs::list_dir(allocator, save_dir);
		if (catch names) continue;
		foreach (slot_name : names)
		{
			if (!slot_name.starts_with("slot_")) continue;
			paths.push(fs::join(allocator, save_dir, slot_name, PROGRESS_FILE_NAME));
		}
	}
	return paths.array_view();
}

// ------------------------------------------------------------------------------------------------ Track save

<* A save the game wrote since the watcher last read it, whole and parsed. *>
struct WrittenSave
{
	String path;
	GameSave save;
	<* when it was written (its modification time, nanoseconds since 1970) *>
	int128 written_nanoseconds;
	<* its bytes differ from the last ones read for its slot ("slot_02", whatever folder holds it). False for a copy of
	   what was already read: Longshot copies whole save folders (save-work into save, Per-Seed Saves), which writes
	   every slot again, the ones not being played too. Track save goes by these only, so an old slot copied again
	   can't bring an old run back after a new game or a Hardcore reset. *>
	bool contents_changed;
	<* a hash of its bytes (wyhash) *>
	ulong contents_hash;
}

<* What one look at the game's saves found (allocated with the look's scratch allocator). *>
struct SaveLook
{
	// the saves written since the last look, read whole, oldest write first (the last one with changed contents is
	// the save being played)
	WrittenSave[] written_saves;
	// the folder ("slot_02") of the progress.sav written last, for the status line; "" (Zig: null) when the game
	// hasn't saved this seed yet
	String newest_slot_name;
	// a progress.sav that stopped changing but isn't a save this reader understands ("" (Zig: null) when none). It is
	// read again only when the game writes it again, so it's reported once per write.
	String unreadable_path;
}

<* What the watcher knows of one progress.sav (Zig: `SaveWatcher.FileState`). *>
struct WatchedSaveFile
{
	// its stamp at the last look
	FileStamp seen;
	// the stamp it had when last read, when `was_read` (Zig: `read: ?FileStamp`)
	FileStamp read;
	bool was_read;
}

alias WatchedSaveFilesByPath = HashMap{String, WatchedSaveFile};

// A save not written for this long is whole: the game writes one in a few milliseconds (Zig:
// `SaveWatcher.quiet_nanoseconds`).
const int128 SAVE_QUIET_NANOSECONDS = 750 * 1_000_000;

<*
 Follows the game's saves for Track save (the window's Checklist tab and the in-game overlay both use it).

 Why every slot and not only "the newest file": Longshot copies whole save folders at once (its working copy
 save-work into save, Per-Seed Saves swapping a seed's slots in), slot_00 to slot_NN in that order, so the file
 with the newest time is often not the slot the game saved to. Following only that file stuck Track save on an
 old slot until the game happened to write it again: "the tracker stops tracking after a bit". Every slot that
 changed is read instead (all of them are this seed's saves).

 Why a save must hold still before it's read: the game (or Longshot's copy) writes a progress.sav in pieces. A read
 in the middle can still parse (the removed-object list just ends early), and when the last piece lands within
 the same tick of the file system's clock the file's time doesn't change again, so a half save was kept until
 the next save. A save is read once nothing was written to it for SAVE_QUIET_NANOSECONDS (each piece written moves
 its time), and is taken only when it still has the same time and size after the read. A file whose time is
 ahead of this computer's clock (a network drive) is read once it was the same at two looks instead.

 Set up with `init`, `free()` when done.
*>
struct SaveWatcher
{
	// each progress.sav seen: its stamp at the last look and the stamp it had when last read (the map copies the
	// paths into its own allocator, Zig's `gpa`)
	WatchedSaveFilesByPath files;
	// per slot folder name ("slot_02"): a hash of the bytes last read from any copy of it (WrittenSave.contents_changed).
	// Kept by `forget`, so slots that didn't change still don't count as changed after it.
	HashMap{String, ulong} latest_contents_by_slot;
	// the slot whose contents changed last (the one being played), "" before any
	DString played_slot;
	// `forget` was called: the played slot's save counts as changed at the next read of it, so it is applied again
	bool reapply_played_slot;
}

fn SaveWatcher* SaveWatcher.init(&self, Allocator allocator)
{
	self.files.init(allocator);
	self.latest_contents_by_slot.init(allocator);
	self.played_slot.init(allocator);
	return self;
}

<* Zig: `SaveWatcher.deinit`. *>
fn void SaveWatcher.free(&self)
{
	self.files.free();
	self.latest_contents_by_slot.free();
	self.played_slot.free();
}

<*
 Every save is read again at the next look (another seed, Track save switched on, the checklist read again from
 checklist.toml). Of the slots, only the one being played counts as changed again (WrittenSave.contents_changed), so a
 slot holding an older run isn't applied over it; before any slot was seen changing, every slot is.
*>
fn void SaveWatcher.forget(&self)
{
	self.files.clear();
	self.reapply_played_slot = true;
}

<*
 One look at seed `seed_name`'s saves in `target`. `now_nanoseconds`: the wall clock, nanoseconds since 1970 (Zig:
 Io.Timestamp, .real; take wall_clock::now_nanoseconds(), not time::now()). The result lives in `scratch`. Zig: `SaveWatcher.look` (its `env` only carried the file system).
*>
fn SaveLook SaveWatcher.look(&self, Allocator scratch, SaveTarget target, String seed_name, int128 now_nanoseconds)
{
	List{WrittenSave} written_saves;
	written_saves.init(scratch);
	String newest_path;
	int128 newest_mtime;
	bool found_any = false;
	String unreadable_path = "";
	foreach (path : progress_file_paths(scratch, target, seed_name))
	{
		FileStamp? stamp = fs::file_stamp(path);
		if (catch stamp) continue;
		if (!found_any || stamp.modified_nanoseconds > newest_mtime)
		{
			found_any = true;
			newest_path = path;
			newest_mtime = stamp.modified_nanoseconds;
		}

		bool found_existing = self.files.has_key(path);
		if (!found_existing) self.files.set(path, { .seen = stamp });
		// cannot fail: the path was just found or added
		WatchedSaveFile* state = self.files.get_ref(path)!!;
		int128 time_since_written = now_nanoseconds - stamp.modified_nanoseconds;
		bool clock_is_behind = time_since_written < 0;
		bool held_still = time_since_written >= SAVE_QUIET_NANOSECONDS
			|| (clock_is_behind && found_existing && state.seen.equals(stamp));
		state.seen = stamp;
		if (state.was_read && state.read.equals(stamp)) continue;
		if (!held_still) continue;

		// the game may have the file open or be writing it right now: the next look tries again
		char[]? data = fs::read_all(scratch, path);
		if (catch data) continue;
		FileStamp? stamp_after_read = fs::file_stamp(path);
		if (catch stamp_after_read) continue;
		if (!stamp_after_read.equals(stamp) || (ulong)data.len != stamp.size) continue;
		state.read = stamp;
		state.was_read = true;
		GameSave? save = parse(scratch, data);
		if (catch save)
		{
			unreadable_path = path;
			continue;
		}
		written_saves.push({
			.path = path,
			.save = save,
			.written_nanoseconds = stamp.modified_nanoseconds,
			.contents_hash = wyhash::hash(0, data),
		});
	}
	// oldest write first, then which of them hold bytes their slot didn't have (copies of one slot keep one entry)
	WrittenSave[] in_write_order = written_saves.array_view();
	sort::quicksort(in_write_order, &compare_saves_by_write_time);
	bool played_slot_read = false;
	foreach (&written : in_write_order)
	{
		String slot_name = fs::basename(fs::dirname(written.path));
		bool is_played_slot = slot_name == self.played_slot.str_view();
		played_slot_read = played_slot_read || is_played_slot;
		if (try latest = self.latest_contents_by_slot.get(slot_name))
		{
			written.contents_changed = latest != written.contents_hash || (self.reapply_played_slot && is_played_slot);
		}
		else
		{
			written.contents_changed = true;
		}
		self.latest_contents_by_slot.set(slot_name, written.contents_hash);
		if (written.contents_changed && !is_played_slot)
		{
			self.played_slot.clear();
			self.played_slot.append(slot_name);
		}
	}
	if (played_slot_read) self.reapply_played_slot = false;
	return {
		.written_saves = in_write_order,
		.newest_slot_name = found_any ? fs::basename(fs::dirname(newest_path)) : "",
		.unreadable_path = unreadable_path,
	};
}

// ----------------------------------------------------------------------------------------------------- tests

<*
 A small progress.sav for tests: Hookshot got (not the Longshot), 7 tokens, and two objects removed (a Kokiri
 Forest rupee and Gold Skulltula). Allocated with `allocator`. Zig: `testSaveBytes`.
*>
fn char[] test_save_bytes(Allocator allocator)
{
	return test_save_bytes_with_flags(allocator, {});
}

<*
 `test_save_bytes` with the Bool flags `true_flags` set too (a chest's opened flag, a minigame's done flag...), and the
 Enum flags `enum_flags` ({ name, value's name }). Zig: `testSaveBytesWithFlags` (without the Enums).
*>
fn char[] test_save_bytes_with_flags(Allocator allocator, String[] true_flags, String[2][] enum_flags = {})
{
	List{uint[2]} pairs;
	pairs.init(allocator);
	defer pairs.free();
	pairs.push({ 0, 0 }); // Bool
	pairs.push({ hash::murmur3_flag_hash("IsGet.Item_Hookshot"), 1 });
	pairs.push({ hash::murmur3_flag_hash("IsGet.Item_Longshot"), 0 });
	foreach (flag_name : true_flags) pairs.push({ hash::murmur3_flag_hash(flag_name), 1 });
	pairs.push({ 0, 2 }); // Int
	pairs.push({ hash::murmur3_flag_hash("PouchData.Item_Token_Gold.StockNum"), 7 });
	if (enum_flags.len > 0)
	{
		pairs.push({ 0, SECTION_ENUM_VALUE });
		foreach (enum_flag : enum_flags) pairs.push({ hash::murmur3_flag_hash(enum_flag[0]), hash::murmur3_flag_hash(enum_flag[1]) });
	}
	pairs.push({ 0, 32 }); // Bool64bitKey list
	pairs.push({ hash::murmur3_flag_hash("Bool64bitKeys"), 0 }); // offset, written below
	ulong[3] removed_keys = { 6618764049130440222, 17067594426901953848, 0 };

	uint data_offset = (uint)(TABLE_START + pairs.len() * 8);
	char[] data = alloc::new_array(allocator, char, (sz)data_offset + removed_keys.len * 8);
	bytes::put_u32(data, 0, SAVE_MAGIC);
	bytes::put_u32(data, 8, data_offset);
	foreach (pair_index, pair : pairs)
	{
		sz at = TABLE_START + (sz)pair_index * 8;
		bytes::put_u32(data, at, pair[0]);
		bytes::put_u32(data, at + 4, pair_index == pairs.len() - 1 ? data_offset : pair[1]);
	}
	foreach (key_index, key : removed_keys) bytes::put_u64(data, (sz)data_offset + (sz)key_index * 8, key);
	return data;
}

<* For SaveWatcher.look's sort: the save written first comes first. *>
fn int compare_saves_by_write_time(WrittenSave a, WrittenSave b) @local
{
	if (a.written_nanoseconds < b.written_nanoseconds) return -1;
	if (a.written_nanoseconds > b.written_nanoseconds) return 1;
	return 0;
}
