// Tests for goggles::platform::gamesave (src/platform/gamesave.c3): the five tests of Zig's gamesave.zig, same cases
// and expectations, plus set_number_in_place (untested in Zig) and fixed bytes printed by the Zig reference.
//
// The Track save tests work in a fresh folder under the system's temporary folder: the user's real game and emulator
// save folders are never read or written.
module goggles::tests::platform::gamesave;
import goggles::platform::gamesave, goggles::platform::saves, goggles::platform::wall_clock;
import goggles::core::fs, goggles::core::hash, goggles::core::bytes;
import std::io, std::os, std::time, std::thread, std::atomic, std::collections::list;

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_gamesave_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

fn void a_progress_sav_s_flags_numbers_and_removed_objects() @test => @pool()
{
	char[] data = gamesave::test_save_bytes(tmem);
	GameSave save = gamesave::parse(tmem, data)!!;
	defer save.free();
	assert(save.flag("IsGet.Item_Hookshot"));
	assert(!save.flag("IsGet.Item_Longshot"));
	assert(!save.flag("IsGet.Item_NotInThisSave"));
	assert(save.number("PouchData.Item_Token_Gold.StockNum")!! == 7);
	assert(save.object_removed(6618764049130440222));
	assert(save.object_removed(17067594426901953848));
	assert(!save.object_removed(0));
	assert(!save.object_removed(4349272251343787229));
	// Zig's null
	assert(@catch(save.number("Test.NotInThisSave")) == gamesave::NUMBER_NOT_IN_SAVE);
}

fn void not_a_save() @test => @pool()
{
	assert(@catch(gamesave::parse(tmem, "too short")) == gamesave::NOT_A_GAME_SAVE);
	char[gamesave::TABLE_START] wrong_magic;
	assert(@catch(gamesave::parse(tmem, &wrong_magic)) == gamesave::NOT_A_GAME_SAVE);
	// a table that runs past the file's end
	char[] data = gamesave::test_save_bytes(tmem);
	bytes::put_u32(data, 8, (uint)data.len + 1);
	assert(@catch(gamesave::parse(tmem, data)) == gamesave::NOT_A_GAME_SAVE);
}

<* The bytes the Zig reference's testSaveBytesWithFlags(&.{"IsGet.Item_Longshot"}) makes (printed by a Zig run). *>
fn void test_save_bytes_match_zig() @test => @pool()
{
	char[] data = gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Longshot" });
	char[] expected = x"
		0403020100000000600000000000000000000000000000000000000000000000
		000000000000000058ed98ff01000000bba3ae3800000000bba3ae3801000000
		0000000002000000785973040700000000000000200000007b0348f760000000
		1ec68bc0d592da5b387ded09b446dcec0000000000000000";
	assert(mem::equals(data, expected));
}

fn void set_number_in_place_changes_only_that_int() @test => @pool()
{
	char[] data = gamesave::test_save_bytes(tmem);
	char[] before = alloc::clone_slice(tmem, data);
	assert(gamesave::set_number_in_place(data, "PouchData.Item_Token_Gold.StockNum", 42));
	GameSave save = gamesave::parse(tmem, data)!!;
	assert(save.number("PouchData.Item_Token_Gold.StockNum")!! == 42);
	sz changed_bytes = 0;
	foreach (index, byte : data) if (byte != before[index]) changed_bytes++;
	assert(changed_bytes == 1);
	// a Bool of that name isn't an Int; a missing Int; not a save
	assert(!gamesave::set_number_in_place(data, "IsGet.Item_Hookshot", 5));
	assert(!gamesave::set_number_in_place(data, "Test.Missing", 5));
	char[] not_a_save = { 1, 2, 3 };
	assert(!gamesave::set_number_in_place(not_a_save, "PouchData.Item_Token_Gold.StockNum", 5));
}

<*
 A test progress.sav that knows whether it was read whole: Int flag "Test.Version" = `version`, then `padding_len`
 zero bytes, then `version` removed-object keys at the very end of the file (where a half-written file is cut).
 Allocated with `allocator`. Zig: `versionedTestSaveBytes`.
*>
fn char[] versioned_test_save_bytes(Allocator allocator, uint version, sz padding_len) @local
{
	uint[2][4] pairs = {
		{ 0, 2 }, // Int
		{ hash::murmur3_flag_hash("Test.Version"), version },
		{ 0, 32 }, // Bool64bitKey list: its offset is the data area
		{ hash::murmur3_flag_hash("Bool64bitKeys"), 0 },
	};
	uint data_offset = (uint)(gamesave::TABLE_START + pairs.len * 8);
	char[] data = alloc::new_array(allocator, char, (sz)data_offset + padding_len + (sz)version * 8);
	bytes::put_u32(data, 0, 0x01020304);
	bytes::put_u32(data, 8, data_offset);
	foreach (pair_index, pair : pairs)
	{
		sz at = gamesave::TABLE_START + (sz)pair_index * 8;
		bytes::put_u32(data, at, pair[0]);
		bytes::put_u32(data, at + 4, pair_index == pairs.len - 1 ? data_offset : pair[1]);
	}
	sz keys_at = (sz)data_offset + padding_len;
	for (sz key_index = 0; key_index < version; key_index++)
	{
		bytes::put_u64(data, keys_at + key_index * 8, (ulong)key_index + 1);
	}
	return data;
}

<* A save folder in a test's temporary folder, for the SaveWatcher tests (Zig: `WatcherTestFolder`). *>
struct WatcherTestFolder
{
	String root;
	String save_dir;
	String[1] save_dirs;
}

fn void WatcherTestFolder.create(&self, String test_name)
{
	self.root = make_scratch_folder(test_name);
	self.save_dir = fs::join(tmem, self.root, "save", "0000000000000001");
	self.save_dirs = { self.save_dir };
}

fn void WatcherTestFolder.destroy(&self)
{
	(void)fs::delete_tree(self.root);
}

fn SaveTarget WatcherTestFolder.target(&self)
{
	return { .kind = EMULATOR, .mods = self.root, .save_dirs = &self.save_dirs };
}

fn String WatcherTestFolder.slot_path(&self, String slot_name)
{
	return fs::join(tmem, self.save_dir, slot_name, gamesave::PROGRESS_FILE_NAME);
}

fn void WatcherTestFolder.write_slot(&self, String slot_name, char[] data)
{
	fs::make_path(fs::join(tmem, self.save_dir, slot_name))!!;
	fs::write_all(self.slot_path(slot_name), data)!!;
}

fn int128 WatcherTestFolder.modified_time(&self, String slot_name)
{
	return fs::modified_time(self.slot_path(slot_name))!!;
}

<*
 Track save of a GoT_<seed> seed follows the save folder whose Per-Seed Saves marker still names the seed's legacy
 GogglesOfTruth_<seed> folder (the seed made again under the 0.9.0 name), not another seed's.
*>
fn void track_save_a_got_seed_reads_the_saves_marked_with_its_legacy_goggles_of_truth_name() @test => @pool()
{
	String root = make_scratch_folder("legacy_marker");
	defer (void)fs::delete_tree(root);
	String own_dir = fs::join(tmem, root, "save", "0000000000000001");
	String other_dir = fs::join(tmem, root, "save", "0000000000000002");
	fs::make_path(own_dir)!!;
	fs::make_path(other_dir)!!;
	fs::write_all(fs::join(tmem, own_dir, saves::MARKER), "GogglesOfTruth_ABC\n")!!;
	fs::write_all(fs::join(tmem, other_dir, saves::MARKER), "GoT_XYZ\n")!!;
	foreach (save_dir : (String[2]){ own_dir, other_dir })
	{
		fs::make_path(fs::join(tmem, save_dir, "slot_00"))!!;
	}
	String[2] save_dirs = { own_dir, other_dir };
	SaveTarget target = { .kind = EMULATOR, .mods = root, .save_dirs = &save_dirs };

	String[] paths = gamesave::progress_file_paths(tmem, target, "GoT_ABC");
	assert(paths.len == 1, "%d save paths", paths.len);
	assert(paths[0] == fs::join(tmem, own_dir, "slot_00", gamesave::PROGRESS_FILE_NAME), "%s", paths[0]);
}

const int128 NANOSECONDS_PER_SECOND @local = 1_000_000_000;

fn void track_save_a_save_is_read_once_it_holds_still_and_again_only_after_the_game_writes_it_again() @test => @pool()
{
	WatcherTestFolder folder;
	folder.create("holds_still");
	defer folder.destroy();
	SaveWatcher watcher;
	watcher.init(mem);
	defer watcher.free();
	String seed = "GogglesOfTruth_TEST";

	// no save yet
	SaveLook found = watcher.look(tmem, folder.target(), seed, 0);
	assert(found.written_saves.len == 0);
	assert(found.newest_slot_name == "");

	folder.write_slot("slot_00", gamesave::test_save_bytes(tmem));
	// just written: the game may still be writing it; once it was quiet for a moment it is read
	int128 just_written = folder.modified_time("slot_00");
	found = watcher.look(tmem, folder.target(), seed, just_written);
	assert(found.written_saves.len == 0);
	assert(found.newest_slot_name == "slot_00");
	int128 quiet = just_written + gamesave::SAVE_QUIET_NANOSECONDS;
	found = watcher.look(tmem, folder.target(), seed, quiet);
	assert(found.written_saves.len == 1);
	assert(found.written_saves[0].save.flag("IsGet.Item_Hookshot"));
	// not written again: not read again
	found = watcher.look(tmem, folder.target(), seed, quiet);
	assert(found.written_saves.len == 0);

	// the game saves again (one more flag: another size)
	folder.write_slot("slot_00", gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Longshot" }));
	int128 written_again = folder.modified_time("slot_00");
	found = watcher.look(tmem, folder.target(), seed, written_again);
	assert(found.written_saves.len == 0);
	found = watcher.look(tmem, folder.target(), seed, written_again + gamesave::SAVE_QUIET_NANOSECONDS);
	assert(found.written_saves.len == 1);
	assert(found.written_saves[0].save.flag("IsGet.Item_Longshot"));

	// forget: everything is read again at the next look
	watcher.forget();
	found = watcher.look(tmem, folder.target(), seed, written_again + gamesave::SAVE_QUIET_NANOSECONDS);
	assert(found.written_saves.len == 1);

	// a file system clock ahead of ours: read once it was the same at two looks
	watcher.forget();
	found = watcher.look(tmem, folder.target(), seed, written_again - NANOSECONDS_PER_SECOND);
	assert(found.written_saves.len == 0);
	found = watcher.look(tmem, folder.target(), seed, written_again - NANOSECONDS_PER_SECOND);
	assert(found.written_saves.len == 1);
}

fn void track_save_every_slot_is_followed_so_a_copy_of_all_the_slots_doesnt_hide_the_one_the_game_saved_to() @test => @pool()
{
	WatcherTestFolder folder;
	folder.create("every_slot");
	defer folder.destroy();
	SaveWatcher watcher;
	watcher.init(mem);
	defer watcher.free();
	String seed = "GogglesOfTruth_TEST";

	// Longshot copies slot_00 (where the game just saved: the Longshot) and then slot_01 (an older save): slot_01 is
	// the newest file, yet slot_00's Longshot must be seen
	folder.write_slot("slot_00", gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Longshot" }));
	folder.write_slot("slot_01", gamesave::test_save_bytes(tmem));
	int128 copied = folder.modified_time("slot_01");
	SaveLook found = watcher.look(tmem, folder.target(), seed, copied + gamesave::SAVE_QUIET_NANOSECONDS);
	assert(found.written_saves.len == 2);
	bool longshot_seen = false;
	foreach (written : found.written_saves) longshot_seen = longshot_seen || written.save.flag("IsGet.Item_Longshot");
	assert(longshot_seen);

	// a file that isn't a save is reported, once per write
	folder.write_slot("slot_02", "not a save");
	int128 broken_written = folder.modified_time("slot_02");
	SaveLook broken = watcher.look(tmem, folder.target(), seed, broken_written + gamesave::SAVE_QUIET_NANOSECONDS);
	assert(broken.unreadable_path.ends_with(gamesave::PROGRESS_FILE_NAME));
	SaveLook broken_again = watcher.look(tmem, folder.target(), seed, broken_written + gamesave::SAVE_QUIET_NANOSECONDS);
	assert(broken_again.unreadable_path == "");
}

<* The written save of slot `slot_name` in `found` (there is one). *>
fn WrittenSave written_slot(SaveLook found, String slot_name) @local
{
	foreach (written : found.written_saves)
	{
		if (fs::basename(fs::dirname(written.path)) == slot_name) return written;
	}
	unreachable("slot %s wasn't read", slot_name);
}

<*
 A new game (or a Hardcore reset) in one slot while another slot holds an older run: Longshot copying the save folders
 writes the old slot again, but its bytes didn't change, so Track save doesn't take it as played; after `forget` only
 the slot being played counts as changed again.
*>
fn void track_save_a_slot_copied_again_without_changes_isnt_taken_as_played() @test => @pool()
{
	WatcherTestFolder folder;
	folder.create("copied_slot");
	defer folder.destroy();
	SaveWatcher watcher;
	watcher.init(mem);
	defer watcher.free();
	String seed = "GogglesOfTruth_TEST";
	char[] old_run = gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Longshot" });

	// first look: both slots are new to the watcher
	folder.write_slot("slot_00", old_run);
	folder.write_slot("slot_01", gamesave::test_save_bytes(tmem));
	int128 now = folder.modified_time("slot_01") + gamesave::SAVE_QUIET_NANOSECONDS;
	SaveLook found = watcher.look(tmem, folder.target(), seed, now);
	assert(found.written_saves.len == 2);
	foreach (written : found.written_saves) assert(written.contents_changed);

	// the game saves the new run in slot_01
	folder.write_slot("slot_01", gamesave::test_save_bytes_with_flags(tmem, { "IsGet.Item_Boomerang" }));
	now = folder.modified_time("slot_01") + gamesave::SAVE_QUIET_NANOSECONDS;
	found = watcher.look(tmem, folder.target(), seed, now);
	assert(found.written_saves.len == 1 && written_slot(found, "slot_01").contents_changed);

	// Longshot copies the folder: slot_00 written again with the same bytes
	folder.write_slot("slot_00", old_run);
	now = folder.modified_time("slot_00") + gamesave::SAVE_QUIET_NANOSECONDS;
	found = watcher.look(tmem, folder.target(), seed, now);
	assert(found.written_saves.len == 1 && !written_slot(found, "slot_00").contents_changed);

	// read everything again: only the played slot counts as changed
	watcher.forget();
	found = watcher.look(tmem, folder.target(), seed, now);
	assert(found.written_saves.len == 2);
	assert(!written_slot(found, "slot_00").contents_changed);
	assert(written_slot(found, "slot_01").contents_changed);
	// oldest write first
	assert(found.written_saves[0].written_nanoseconds <= found.written_saves[1].written_nanoseconds);
}

// ------------------------------------------------------------------------- a game that writes its save in pieces

struct GameImitation
{
	String path;
	uint bursts;
	uint rounds_per_burst;
	sz padding_len;
	Atomic{uint} rounds_written;
}

<*
 The game imitated: `bursts` times, rewrites the save `rounds_per_burst` times in a row (each time truncated and
 written in small pieces, with a pause after the first piece, so a half-written save sits there for a moment), then
 rests long enough for the watcher to read it. Zig: `rewriteSaveInPieces`.
*>
fn int rewrite_save_in_pieces(void* argument) @local
{
	GameImitation* game = argument;
	for (uint round = 1; round <= game.bursts * game.rounds_per_burst; round++)
	{
		defer game.rounds_written.store(round, RELEASE);
		char[] data = versioned_test_save_bytes(mem, round, game.padding_len);
		defer alloc::free(mem, data.ptr);
		File? file = file::open(game.path, "wb");
		if (try file)
		{
			for (sz written_len = 0; written_len < data.len;)
			{
				sz piece_end = min(data.len, written_len + 4096);
				if (catch file.write(data[written_len:piece_end - written_len])) break;
				(void)file.flush();
				if (written_len == 0) thread::sleep_ms(2);
				written_len = piece_end;
			}
			(void)file.close();
		}
		bool burst_ended = round % game.rounds_per_burst == 0;
		long rest_ms = burst_ended ? (long)(gamesave::SAVE_QUIET_NANOSECONDS / 1_000_000) + 400 : 1;
		thread::sleep_ms(rest_ms);
	}
	return 0;
}

fn void track_save_a_save_the_game_rewrites_many_times_in_pieces_is_never_taken_half_written_and_the_last_one_is_read() @test => @pool()
{
	WatcherTestFolder folder;
	folder.create("in_pieces");
	defer folder.destroy();
	SaveWatcher watcher;
	watcher.init(mem);
	defer watcher.free();
	uint bursts = 3;
	uint rounds_per_burst = 40;
	uint rounds = bursts * rounds_per_burst;
	folder.write_slot("slot_00", "");

	GameImitation game = {
		.path = folder.slot_path("slot_00"),
		.bursts = bursts,
		.rounds_per_burst = rounds_per_burst,
		.padding_len = 64 * 1024,
	};
	Thread game_thread;
	game_thread.create(&rewrite_save_in_pieces, &game)!!;
	uint last_version_read = 0;
	sz whole_saves_read = 0;
	// looks every few milliseconds (far more often than the window or the overlay) until the game is done
	while (game.rounds_written.load(ACQUIRE) < rounds)
	{
		@pool()
		{
			SaveLook found = watcher.look(tmem, folder.target(), "GogglesOfTruth_TEST", wall_clock::now_nanoseconds());
			foreach (written : found.written_saves)
			{
				uint version = written.save.number("Test.Version")!!;
				// whole: as many keys as its version says (a half-written file is cut in its key list)
				assert(written.save.removed_object_keys.len() == version,
					"save version %d read with %d keys", version, written.save.removed_object_keys.len());
				last_version_read = version;
				whole_saves_read++;
			}
		};
		thread::sleep_ms(3);
	}
	game_thread.join()!!;
	// each burst's last save was read while the game rested (the last one included)
	assert(last_version_read == rounds);
	assert(whole_saves_read >= bursts);
}
