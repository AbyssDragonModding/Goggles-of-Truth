// Tests for goggles::platform::hardcoresaves (src/platform/hardcoresaves.c3): the six tests of Zig's
// hardcoresaves.zig, same cases and expectations.
//
// Every test works in a fresh folder under the system's temporary folder: the user's real game and emulator save
// folders are never read or written.
module goggles::tests::platform::hardcoresaves;
import goggles::platform::hardcoresaves, goggles::platform::gamesave, goggles::platform::saves, goggles::core::fs;
import std::io, std::time;

const int128 ONE_SECOND @local = 1_000_000_000;
const String TEST_SEED @local = "GogglesOfTruth_HARDDEATH";
const String TEST_ACCOUNT @local = "0000000000000001";

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_hardcoresaves_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

<* Test helper: a file with `data` at `folder`/`name` (folders made as needed). Zig: `writeTestFile`. *>
fn void write_test_file(String folder, String name, char[] data) @local
{
	String path = fs::join(tmem, folder, name);
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, data)!!;
}

<* The text of the file at `path` (the test fails when it can't be read). *>
fn String read_text(String path) @local
{
	return (String)fs::read_all(tmem, path)!!;
}

<* When the file at `path` was last written. *>
fn int128 written_at(String path) @local
{
	return fs::file_stamp(path)!!.modified_nanoseconds;
}

<* `first` then `second`, in scratch memory (Zig: std.mem.concat). *>
fn char[] concat(char[] first, char[] second) @local
{
	char[] joined = alloc::new_array(tmem, char, first.len + second.len);
	joined[:first.len] = first[..];
	joined[first.len:second.len] = second[..];
	return joined;
}

fn void a_death_deletes_only_the_seeds_own_slots() @test => @pool()
{
	String root = make_scratch_folder("own_slots");
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "mods", TEST_SEED);
	String game_saves = fs::join(tmem, root, "saves", "save", TEST_ACCOUNT);
	String working_copy = fs::join(tmem, root, "saves", "save-work", TEST_ACCOUNT);
	String stored = fs::join(tmem, seed_folder, "saves", TEST_ACCOUNT);
	String other_game_saves = fs::join(tmem, root, "other", "save", "0000000000000002");
	foreach (folder : (String[]){ game_saves, working_copy })
	{
		write_test_file(folder, saves::MARKER, TEST_SEED +++ "\n");
		write_test_file(folder, "account.sav", "account");
		write_test_file(folder, "slot_00/progress.sav", "run");
		write_test_file(folder, "slot_00/caption.sav", "caption");
		write_test_file(folder, "slot_03/progress.sav", "manual save");
	}
	write_test_file(stored, "slot_01/progress.sav", "stored run");
	write_test_file(other_game_saves, saves::MARKER, "GogglesOfTruth_OTHER\n");
	write_test_file(other_game_saves, "slot_00/progress.sav", "another seed's run");
	String[] save_dirs = { game_saves, other_game_saves };
	SaveTarget target = { .kind = LONGSHOT_NIGHTLY, .mods = fs::join(tmem, root, "mods"), .save_dirs = save_dirs };

	DeathLook result = hardcoresaves::put_seed_slots_back_to_start(tmem, target, seed_folder);
	assert(result.deleted_files == 7, "deleted %d", result.deleted_files);
	assert(result.failed_files == 0);
	foreach (folder : (String[]){ game_saves, working_copy })
	{
		assert(!fs::exists(fs::join(tmem, folder, "slot_00", "progress.sav")));
		assert(!fs::exists(fs::join(tmem, folder, "slot_03", "progress.sav")));
		assert(fs::exists(fs::join(tmem, folder, "account.sav")));
		assert(fs::exists(fs::join(tmem, folder, saves::MARKER)));
	}
	assert(!fs::exists(fs::join(tmem, stored, "slot_01", "progress.sav")));
	assert(fs::exists(fs::join(tmem, other_game_saves, "slot_00", "progress.sav")));
}

fn void a_seed_without_the_marker_is_never_touched() @test => @pool()
{
	String root = make_scratch_folder("no_marker");
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "mods", "GogglesOfTruth_NORMAL");
	fs::make_path(seed_folder)!!;
	assert(!hardcoresaves::seed_erases_saves_on_death(tmem, seed_folder));
	write_test_file(seed_folder, hardcoresaves::SEED_MARKER, hardcoresaves::SEED_MARKER_TEXT);
	assert(hardcoresaves::seed_erases_saves_on_death(tmem, seed_folder));
}

fn void the_first_save_is_the_start_snapshot_and_a_death_puts_every_slot_back_once() @test => @pool()
{
	// why once per death: the count starts at 0 again each time the game starts, so an earlier game's count, or the
	// same count written again (an option changed), must not put the next run's saves back
	String root = make_scratch_folder("snapshot");
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "mods", TEST_SEED);
	String working_copy = fs::join(tmem, root, "saves", "save-work", TEST_ACCOUNT);
	String game_saves = fs::join(tmem, root, "saves", "save", TEST_ACCOUNT);
	write_test_file(seed_folder, hardcoresaves::SEED_MARKER, hardcoresaves::SEED_MARKER_TEXT);
	write_test_file(game_saves, saves::MARKER, TEST_SEED +++ "\n");
	write_test_file(working_copy, saves::MARKER, TEST_SEED +++ "\n");
	String[] save_dirs = { game_saves };
	SaveTarget target = { .kind = LONGSHOT_NIGHTLY, .mods = fs::join(tmem, root, "mods"), .save_dirs = save_dirs };
	String option_path = fs::join(tmem, working_copy, hardcoresaves::OPTION_FILE_NAME);
	String snapshot_progress = fs::join(tmem, seed_folder, hardcoresaves::START_SNAPSHOT_FOLDER_NAME, TEST_ACCOUNT,
		gamesave::PROGRESS_FILE_NAME);

	// the new game's first save (an older one in save/, the newest in save-work/): the snapshot takes the newest
	write_test_file(game_saves, "slot_00/progress.sav", "start, committed");
	write_test_file(working_copy, "slot_00/caption.sav", "start caption");
	write_test_file(working_copy, "slot_00/progress.sav", "start");
	int128 first_save_write = written_at(fs::join(tmem, working_copy, "slot_00", "progress.sav"));
	DeathWatcher watcher;
	// not taken while it may still be being written
	assert(watcher.look(tmem, target, seed_folder, first_save_write).snapshots_taken == 0);
	assert(watcher.look(tmem, target, seed_folder, first_save_write + 10 * ONE_SECOND).snapshots_taken == 1);
	assert(read_text(snapshot_progress) == "start");

	// the run goes on: more saves, the snapshot stays as it was
	write_test_file(working_copy, "slot_00/progress.sav", "later");
	write_test_file(working_copy, "slot_01/progress.sav", "later still");
	write_test_file(working_copy, "slot_05/progress.sav", "manual save");
	write_test_file(game_saves, "slot_01/progress.sav", "later still, committed");
	int128 later_write = written_at(fs::join(tmem, game_saves, "slot_01", "progress.sav"));
	assert(watcher.look(tmem, target, seed_folder, later_write + 10 * ONE_SECOND).replaced_files == 0);
	assert(read_text(snapshot_progress) == "start");

	// Link died: option.sav written with 1; every slot holding a save is the start again (progress and caption)
	fs::write_all(option_path, hardcoresaves::option_save_with_deaths(tmem, 1))!!;
	int128 death_write = written_at(option_path);
	DeathLook death = watcher.look(tmem, target, seed_folder, death_write + 10 * ONE_SECOND);
	// save-work: slots 00, 01, 05 (2 files each); save: slots 00, 01 (2 files each)
	assert(death.replaced_files == 10, "replaced %d", death.replaced_files);
	assert(death.deleted_files == 0);
	foreach (slot_name : (String[]){ "slot_00", "slot_01", "slot_05" })
	{
		assert(read_text(fs::join(tmem, working_copy, slot_name, "progress.sav")) == "start");
		assert(read_text(fs::join(tmem, working_copy, slot_name, "caption.sav")) == "start caption");
	}
	assert(read_text(fs::join(tmem, game_saves, "slot_01", "progress.sav")) == "start");
	assert(!fs::exists(fs::join(tmem, working_copy, "slot_02", "progress.sav")));
	// and the count on disk is 0 again
	assert(hardcoresaves::count_deaths(tmem, { option_path }) == 0);

	// the next run saves, then option.sav is written again with the same count (an option changed): kept
	write_test_file(working_copy, "slot_00/progress.sav", "new run");
	fs::write_all(option_path, concat(hardcoresaves::option_save_with_deaths(tmem, 1), "pad"))!!;
	int128 option_write = written_at(option_path);
	assert(watcher.look(tmem, target, seed_folder, option_write + 10 * ONE_SECOND).replaced_files == 0);
	assert(read_text(fs::join(tmem, working_copy, "slot_00", "progress.sav")) == "new run");
	assert(hardcoresaves::count_deaths(tmem, { option_path }) == 0);

	// the next death in this game
	// (a few bytes longer again: written in the same clock tick as the last write, a same-size file would look
	// unchanged; the game's writes are seconds apart)
	fs::write_all(option_path, concat(hardcoresaves::option_save_with_deaths(tmem, 2), "padpad"))!!;
	int128 next_death_write = written_at(option_path);
	assert(watcher.look(tmem, target, seed_folder, next_death_write + 10 * ONE_SECOND).replaced_files > 0);
	assert(read_text(fs::join(tmem, working_copy, "slot_00", "progress.sav")) == "start");
}

fn void no_start_snapshot_is_taken_once_the_run_is_past_its_start() @test => @pool()
{
	String root = make_scratch_folder("past_start");
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "mods", TEST_SEED);
	String working_copy = fs::join(tmem, root, "saves", "save-work", TEST_ACCOUNT);
	String game_saves = fs::join(tmem, root, "saves", "save", TEST_ACCOUNT);
	write_test_file(seed_folder, hardcoresaves::SEED_MARKER, hardcoresaves::SEED_MARKER_TEXT);
	write_test_file(game_saves, saves::MARKER, TEST_SEED +++ "\n");
	write_test_file(working_copy, saves::MARKER, TEST_SEED +++ "\n");
	// two slots already (the overlay came late): no snapshot
	write_test_file(working_copy, "slot_00/progress.sav", "run");
	write_test_file(game_saves, "slot_03/progress.sav", "manual save");
	String[] save_dirs = { game_saves };
	SaveTarget target = { .kind = LONGSHOT_NIGHTLY, .mods = fs::join(tmem, root, "mods"), .save_dirs = save_dirs };
	int128 last_write = written_at(fs::join(tmem, game_saves, "slot_03", "progress.sav"));
	DeathWatcher watcher;
	DeathLook result = watcher.look(tmem, target, seed_folder, last_write + 10 * ONE_SECOND);
	assert(result.snapshots_taken == 0);
	assert(!fs::exists(fs::join(tmem, seed_folder, hardcoresaves::START_SNAPSHOT_FOLDER_NAME)));
}

fn void a_death_count_left_on_disk_at_a_game_start_is_handled_once() @test => @pool()
{
	// why: the count is set back to 0 once handled, so one still on disk is a death the overlay missed (it wasn't
	// running); with the count at 0 after that, the game start's own write of option.sav is no death
	String root = make_scratch_folder("left_on_disk");
	defer (void)fs::delete_tree(root);
	String seed_folder = fs::join(tmem, root, "mods", TEST_SEED);
	String working_copy = fs::join(tmem, root, "saves", "save-work", TEST_ACCOUNT);
	String game_saves = fs::join(tmem, root, "saves", "save", TEST_ACCOUNT);
	write_test_file(seed_folder, hardcoresaves::SEED_MARKER, hardcoresaves::SEED_MARKER_TEXT);
	write_test_file(seed_folder, hardcoresaves::START_SNAPSHOT_FOLDER_NAME +++ "/" +++ TEST_ACCOUNT +++ "/progress.sav", "start");
	write_test_file(game_saves, saves::MARKER, TEST_SEED +++ "\n");
	write_test_file(working_copy, saves::MARKER, TEST_SEED +++ "\n");
	write_test_file(working_copy, "slot_00/progress.sav", "run");
	write_test_file(working_copy, "slot_01/progress.sav", "run, later");
	write_test_file(working_copy, hardcoresaves::OPTION_FILE_NAME, hardcoresaves::option_save_with_deaths(tmem, 1));
	String[] save_dirs = { game_saves };
	SaveTarget target = { .kind = LONGSHOT_NIGHTLY, .mods = fs::join(tmem, root, "mods"), .save_dirs = save_dirs };
	String option_path = fs::join(tmem, working_copy, hardcoresaves::OPTION_FILE_NAME);
	int128 write = written_at(option_path);

	DeathWatcher first_game;
	assert(first_game.look(tmem, target, seed_folder, write + 10 * ONE_SECOND).replaced_files > 0);
	assert(read_text(fs::join(tmem, working_copy, "slot_01", "progress.sav")) == "start");
	assert(hardcoresaves::count_deaths(tmem, { option_path }) == 0);

	// the next game start: option.sav written again (count 0 now), a new run's saves: kept
	write_test_file(working_copy, "slot_01/progress.sav", "new run");
	fs::write_all(option_path, concat(hardcoresaves::option_save_with_deaths(tmem, 0), "pad"))!!;
	int128 start_write = written_at(option_path);
	DeathWatcher next_game;
	assert(next_game.look(tmem, target, seed_folder, start_write + 10 * ONE_SECOND).replaced_files == 0);
	assert(read_text(fs::join(tmem, working_copy, "slot_01", "progress.sav")) == "new run");
}

fn void an_int_is_set_in_place_in_a_save_file() @test => @pool()
{
	char[] data = hardcoresaves::option_save_with_deaths(tmem, 3);
	assert(gamesave::set_number_in_place(data, hardcoresaves::DEATH_COUNT_FLAG, 0));
	GameSave parsed = gamesave::parse(tmem, data)!!;
	defer parsed.free();
	assert(parsed.number(hardcoresaves::DEATH_COUNT_FLAG)!! == 0);
	assert(!gamesave::set_number_in_place(data, "NoSuchInt", 1));
}
