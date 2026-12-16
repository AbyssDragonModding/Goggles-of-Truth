// Tests for goggles::platform::saves (src/platform/saves.c3): the three tests of Zig's saves.zig, same cases and
// expectations.
//
// Every test works in a fresh folder under the system's temporary folder with an empty fake environment: the user's
// real game and emulator save folders are never read or written. (switch_saves and keep_saves_for_rebuild list the
// running programs, as Zig's did: a running emulator, as in Zig, makes the rebuild test fail.)
module goggles::tests::platform::saves;
import goggles::platform::saves, goggles::platform::env, goggles::core::fs;
import std::io, std::time;

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_saves_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

<* Test helper: a file with `text` at `folder`/`name` (folders made as needed). Zig: `writeTestFile`. *>
fn void write_test_file(String folder, String name, String text) @local
{
	String path = fs::join(tmem, folder, name);
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, text)!!;
}

<* The text of `folder`/`name`, or NOT_FOUND-like fault when it can't be read. Zig: `readTestFile`. *>
fn String? read_test_file(String folder, String name) @local
{
	return (String)fs::read_all(tmem, fs::join(tmem, folder, name));
}

fn void seed_names() @test
{
	assert(saves::seed_name("_GogglesOfTruth_X (2)") == "GogglesOfTruth_X");
	assert(saves::seed_name("GogglesOfTruth_X") == "GogglesOfTruth_X");
	assert(saves::seed_name("_GoT_X (2)") == "GoT_X");
	assert(saves::is_seed("_GoT_X") && saves::is_seed("_GogglesOfTruth_X") && !saves::is_seed("_SomeMod"));
	assert(saves::is_slot_name("slot_03"));
	assert(!saves::is_slot_name("slot_x"));
}

fn void a_seeds_new_got_name_and_its_legacy_goggles_of_truth_name_are_the_same_seed() @test
{
	assert(saves::is_same_seed("GoT_X", "GogglesOfTruth_X"));
	assert(saves::is_same_seed("_GogglesOfTruth_X (2)", "GoT_X"));
	assert(saves::is_same_seed("GoT_X", "GoT_X"));
	assert(!saves::is_same_seed("GoT_X", "GoT_Y"));
	assert(!saves::is_same_seed("GoT_X", "GogglesOfTruth_XY"));
}

<*
 A seed made again under the 0.9.0 GoT_ name is the same seed as its legacy GogglesOfTruth_ folder for Per-Seed Saves:
 slots marked with the old name stay in the game, slots stored with the old folder come back, and a marker naming a
 legacy folder that is now only a GoT_ folder stores its slots with that folder.
*>
fn void per_seed_saves_treat_a_got_seed_and_its_legacy_goggles_of_truth_folder_as_one_seed() @test => @pool()
{
	String root = make_scratch_folder("legacy_name");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = root };
	String mods = fs::join(tmem, root, "mods");
	String game_saves = fs::join(tmem, root, "save", "0000000000000001");
	String[] save_dirs = { game_saves };
	SaveTarget target = { .kind = EMULATOR, .mods = mods, .save_dirs = save_dirs };
	String settings_text = "Goggles of Truth Randomizer 0.9.0\nPlacement version: 0.9.0\nSeed: ABC\nSettings string: eNqX\n";
	write_test_file(fs::join(tmem, mods, "GoT_ABC"), "settings.txt", settings_text);
	write_test_file(fs::join(tmem, mods, "_GogglesOfTruth_ABC"), "settings.txt", settings_text);
	write_test_file(fs::join(tmem, mods, "_GoT_OTHER"), "settings.txt",
		"Goggles of Truth Randomizer 0.9.0\nPlacement version: 0.9.0\nSeed: OTHER\nSettings string: eNqY\n");
	SaveMessages messages;
	messages.init(tmem);

	// 1. slots marked with the legacy name stay in the game, now marked with the GoT_ name
	write_test_file(game_saves, saves::MARKER, "GogglesOfTruth_ABC\n");
	write_test_file(game_saves, "slot_00/progress.sav", "my run");
	saves::switch_saves(tmem, &environment, target, "GoT_ABC", &messages)!!;
	assert(read_test_file(game_saves, "slot_00/progress.sav")!! == "my run");
	assert(saves::owner(tmem, game_saves)!! == "GoT_ABC");
	saves::keep_saves_for_rebuild(tmem, &environment, target, "GoT_ABC", &messages)!!;
	assert(read_test_file(game_saves, "slot_00/progress.sav")!! == "my run");

	// 2. another seed in the game, the seed's slots stored with its legacy folder: they come back (copied)
	fs::delete_tree(fs::join(tmem, game_saves, "slot_00"))!!;
	write_test_file(game_saves, saves::MARKER, "GoT_OTHER\n");
	write_test_file(game_saves, "slot_01/progress.sav", "other seed's save");
	String legacy_stored = fs::join(tmem, mods, "_GogglesOfTruth_ABC", "saves", "0000000000000001");
	write_test_file(legacy_stored, "slot_00/progress.sav", "my stored run");
	write_test_file(legacy_stored, saves::IDENTITY_FILE, settings_text);
	saves::switch_saves(tmem, &environment, target, "GoT_ABC", &messages)!!;
	assert(read_test_file(game_saves, "slot_00/progress.sav")!! == "my stored run");
	assert(!@ok(read_test_file(game_saves, "slot_01/progress.sav")));
	assert(read_test_file(fs::join(tmem, mods, "_GoT_OTHER", "saves", "0000000000000001"), "slot_01/progress.sav")!! == "other seed's save");
	assert(read_test_file(legacy_stored, "slot_00/progress.sav")!! == "my stored run");
	assert(saves::owner(tmem, game_saves)!! == "GoT_ABC");

	// 3. a marker naming a legacy folder that is now only a GoT_ folder: its slots are stored with that folder
	write_test_file(game_saves, saves::MARKER, "GogglesOfTruth_OTHER\n");
	saves::switch_saves(tmem, &environment, target, "GoT_ABC", &messages)!!;
	assert(read_test_file(fs::join(tmem, mods, "_GoT_OTHER", "saves", "0000000000000001"), "slot_00/progress.sav")!! == "my stored run");
}

fn void a_rebuild_keeps_the_seeds_saves() @test => @pool()
{
	String root = make_scratch_folder("rebuild");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = root };
	String mods = fs::join(tmem, root, "mods");
	String game_saves = fs::join(tmem, root, "save", "0000000000000001");
	String[] save_dirs = { game_saves };
	SaveTarget target = { .kind = EMULATOR, .mods = mods, .save_dirs = save_dirs };
	String seed = "GogglesOfTruth_REBUILT";
	String other = "GogglesOfTruth_OTHER";
	String settings_text = "Goggles of Truth Randomizer 0.7.4\nPlacement version: 0.7.3\nSeed: REBUILT\nSettings string: eNqX\n";
	write_test_file(fs::join(tmem, mods, seed), "settings.txt", settings_text);
	write_test_file(fs::join(tmem, mods, other), "settings.txt",
		"Goggles of Truth Randomizer 0.7.4\nPlacement version: 0.7.3\nSeed: OTHER\nSettings string: eNqY\n");

	// 1. slots no seed owns (a seed copied in by hand and played): they stay in the game, now the seed's
	write_test_file(game_saves, "slot_00/progress.sav", "my playthrough");
	write_test_file(game_saves, "account.sav", "account");
	SaveMessages messages;
	messages.init(tmem);
	saves::keep_saves_for_rebuild(tmem, &environment, target, seed, &messages)!!;
	assert(read_test_file(game_saves, "slot_00/progress.sav")!! == "my playthrough");
	assert(saves::owner(tmem, game_saves)!! == seed);
	assert(fs::is_dir(fs::join(tmem, root, "save_backups")));

	// 2. the seed's own slots: untouched
	saves::keep_saves_for_rebuild(tmem, &environment, target, seed, &messages)!!;
	assert(read_test_file(game_saves, "slot_00/progress.sav")!! == "my playthrough");

	// 3. another seed's slots in the game: stored with that seed, and the rebuilt seed's stored slots come back
	//    (stored by an older release with the same placements: they still fit)
	write_test_file(game_saves, saves::MARKER, "GogglesOfTruth_OTHER\n");
	String stored = fs::join(tmem, mods, seed, "saves", "0000000000000001");
	fs::delete_tree(fs::join(tmem, game_saves, "slot_00"))!!;
	write_test_file(game_saves, "slot_01/progress.sav", "other seed's save");
	write_test_file(stored, "slot_00/progress.sav", "my playthrough");
	write_test_file(stored, saves::IDENTITY_FILE, "Goggles of Truth Randomizer 0.7.3\nSeed: REBUILT\nSettings string: eNqX\n");
	saves::keep_saves_for_rebuild(tmem, &environment, target, seed, &messages)!!;
	assert(read_test_file(game_saves, "slot_00/progress.sav")!! == "my playthrough");
	assert(!@ok(read_test_file(game_saves, "slot_01/progress.sav")));
	String other_stored = fs::join(tmem, mods, other, "saves", "0000000000000001");
	assert(read_test_file(other_stored, "slot_01/progress.sav")!! == "other seed's save");
	assert(saves::owner(tmem, game_saves)!! == seed);

	// 4. storing never deletes an older stored copy: the game has no slots of OTHER now, OTHER's stored slot_01 is
	//    moved to save_backups instead of being replaced by nothing
	write_test_file(game_saves, saves::MARKER, "GogglesOfTruth_OTHER\n");
	fs::delete_tree(fs::join(tmem, game_saves, "slot_00"))!!;
	saves::switch_saves(tmem, &environment, target, seed, &messages)!!;
	String[] backup_names = fs::list_dir(tmem, fs::join(tmem, root, "save_backups"))!!;
	bool older_copy_found = false;
	foreach (name : backup_names)
	{
		if (!name.contains("older stored saves")) continue;
		String folder = fs::join(tmem, root, "save_backups", name);
		if (try text = read_test_file(folder, "slot_01/progress.sav")) older_copy_found = text == "other seed's save";
	}
	assert(older_copy_found);
}

fn void longshot_nightly_profiles_and_triforce_games_keep_their_saves_next_to_their_mods_folder() @test => @pool()
{
	String root = make_scratch_folder("nightly_triforce");
	defer (void)fs::delete_tree(root);
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = root };
	String account = "5a3c9e1f0b7d24680000000000000001";

	// a Nightly profile: <profile>/mods and <profile>/saves/save/<account>; save-work is the game's working copy
	String profile = fs::join(tmem, root, "data", "profiles", "p-0a1b2c3d");
	write_test_file(profile, "profile.json", `{"name":"Randomizer"}`);
	write_test_file(fs::join(tmem, profile, "saves", "save", account), "option.sav", "o");
	write_test_file(fs::join(tmem, profile, "saves", "save-work", account), "option.sav", "o");
	String profile_mods = fs::join(tmem, profile, "mods");
	write_test_file(fs::join(tmem, profile_mods, "GogglesOfTruth_OLD", "romfs"), "x", "x");
	write_test_file(fs::join(tmem, profile_mods, "GogglesOfTruth_NEW", "romfs"), "x", "x");
	SaveTarget nightly = saves::target_for(tmem, &environment, profile_mods)!!;
	assert(nightly.kind == LONGSHOT_NIGHTLY);
	assert(nightly.save_dirs.len == 1);
	assert(fs::same_path(fs::absolute(tmem, fs::join(tmem, profile, "saves", "save", account))!!, nightly.save_dirs[0]));
	// Play This Seed switches the other seed off by renaming it, as in Longshot stable
	SaveMessages messages;
	messages.init(tmem);
	saves::switch_on(tmem, nightly, "GogglesOfTruth_NEW", &messages)!!;
	assert(fs::is_dir(fs::join(tmem, profile_mods, "_GogglesOfTruth_OLD")));

	// a Triforce game: <game>/mods and <game>/user/save/<account>
	String game = fs::join(tmem, root, "Triforce");
	write_test_file(game, "triforce_version.txt", "version=v0.9.0\n");
	write_test_file(fs::join(tmem, game, "user", "save", account, "slot_00"), "progress.sav", "p");
	String game_mods = fs::join(tmem, game, "mods");
	fs::make_path(game_mods)!!;
	SaveTarget triforce = saves::target_for(tmem, &environment, game_mods)!!;
	assert(triforce.kind == TRIFORCE);
	assert(triforce.save_dirs.len == 1);
	assert(fs::same_path(fs::absolute(tmem, fs::join(tmem, game, "user", "save", account))!!, triforce.save_dirs[0]));
	assert(triforce.kind.switches_seeds_off_by_renaming());

	// a folder named mods that belongs to neither: not a target
	String plain_mods = fs::join(tmem, root, "Other", "mods");
	fs::make_path(plain_mods)!!;
	assert(!@ok(saves::target_for(tmem, &environment, plain_mods)));
}

// Not in Zig: the running-program check finds this test program by its file name in a portable emulator's folder
// (Windows only: tasklist lists programs by .exe name; ps names have no .exe, so elsewhere only "" is checked).
extern fn uint get_module_file_name_w(void* module_handle, Char16* file_name, uint size) @cname("GetModuleFileNameW") @feat(WIN32);

fn void a_running_program_in_a_portable_emulators_folder_is_found() @test => @pool()
{
	String root = make_scratch_folder("running");
	defer (void)fs::delete_tree(root);
	SaveTarget longshot_target = { .kind = LONGSHOT, .mods = root };
	$if env::WIN32:
		Char16[1024] program_path;
		uint length = get_module_file_name_w(null, &program_path[0], program_path.len);
		String program_name = fs::basename(string::from_utf16(tmem, program_path[:length])!!);
		write_test_file(root, program_name, "x");
		SaveTarget target = { .kind = EMULATOR, .mods = root, .exe_dir = root };
		String running = saves::game_running(tmem, target)!!;
		assert(running == program_name.to_lower_copy(tmem), "found [%s]", running);
	$endif
	// this program isn't the game
	if (try running_game = saves::game_running(tmem, longshot_target)) assert(running_game == "");
}

// ---------------------------------------------------------------------------------------------------------------------
// Removing a seed (0.9.0, not in the Zig reference)
// ---------------------------------------------------------------------------------------------------------------------

<* Where the test's discarder puts a removed seed's folder (standing in for the Recycle Bin). *>
String removed_seeds_bin @local;

fn void? move_to_test_bin(String folder) @local
{
	fs::make_path(removed_seeds_bin)!;
	fs::rename(folder, fs::join(tmem, removed_seeds_bin, fs::basename(folder)))!;
}

fn void? refuse_to_discard(String folder) @local => saves::SAVE_FAILED~;

<*
 Removing a seed takes its folder and its save slots in the game (copied into the folder first, so they leave with it),
 and never another seed's folder or saves; a seed not in the target, or a folder that can't be discarded, changes
 nothing in the game.
*>
fn void removing_a_seed_takes_its_folder_and_its_own_saves_only() @test => @pool()
{
	String root = make_scratch_folder("remove_seed");
	defer (void)fs::delete_tree(root);
	removed_seeds_bin = fs::join(tmem, root, "bin");
	String mods = fs::join(tmem, root, "mods");
	String first_account = fs::join(tmem, root, "save", "0000000000000001");
	String second_account = fs::join(tmem, root, "save", "0000000000000002");
	String[] save_dirs = { first_account, second_account };
	// Triforce: the test doesn't depend on an emulator or Longshot being closed on this computer
	SaveTarget target = { .kind = TRIFORCE, .mods = mods, .save_dirs = save_dirs };
	write_test_file(fs::join(tmem, mods, "GoT_A"), "settings.txt", "seed A");
	write_test_file(fs::join(tmem, mods, "GoT_A", "saves", "0000000000000002"), "slot_00/progress.sav", "A stored");
	write_test_file(fs::join(tmem, mods, "_GoT_B"), "settings.txt", "seed B");
	write_test_file(first_account, saves::MARKER, "GoT_A\n");
	write_test_file(first_account, "slot_00/progress.sav", "A in the game");
	write_test_file(first_account, "account.sav", "A's account");
	write_test_file(first_account, "option.sav", "options");
	write_test_file(second_account, saves::MARKER, "GoT_B\n");
	write_test_file(second_account, "slot_01/progress.sav", "B in the game");
	SaveMessages messages;
	messages.init(tmem);

	// a seed that isn't there, and a folder that can't go: nothing changes
	assert(@catch(saves::remove_seed(tmem, target, "GoT_C", fs::join(tmem, mods, "GoT_C"), &move_to_test_bin, &messages)) == saves::SAVE_FAILED);
	assert(@catch(saves::remove_seed(tmem, target, "GoT_A", fs::join(tmem, mods, "GoT_A"), &refuse_to_discard, &messages)) == saves::SAVE_FAILED);
	assert(read_test_file(first_account, "slot_00/progress.sav")!! == "A in the game");
	assert(read_test_file(first_account, saves::MARKER)!! == "GoT_A\n");

	saves::remove_seed(tmem, target, "GoT_A", fs::join(tmem, mods, "GoT_A"), &move_to_test_bin, &messages)!!;
	// the folder left, with the slots that were in the game and its stored ones
	assert(!fs::exists(fs::join(tmem, mods, "GoT_A")));
	String removed = fs::join(tmem, removed_seeds_bin, "GoT_A");
	String kept_from_game = fs::join(tmem, removed, saves::SAVES_IN_GAME_WHEN_REMOVED_FOLDER, "0000000000000001");
	assert(read_test_file(kept_from_game, "slot_00/progress.sav")!! == "A in the game");
	assert(read_test_file(kept_from_game, "account.sav")!! == "A's account");
	assert(read_test_file(removed, "saves/0000000000000002/slot_00/progress.sav")!! == "A stored");
	// its slots and marker left the game; the options and account stay
	assert(!fs::exists(fs::join(tmem, first_account, "slot_00")));
	assert(!fs::exists(fs::join(tmem, first_account, saves::MARKER)));
	assert(read_test_file(first_account, "option.sav")!! == "options");
	assert(read_test_file(first_account, "account.sav")!! == "A's account");
	// the other seed and its saves are untouched
	assert(read_test_file(fs::join(tmem, mods, "_GoT_B"), "settings.txt")!! == "seed B");
	assert(read_test_file(second_account, saves::MARKER)!! == "GoT_B\n");
	assert(read_test_file(second_account, "slot_01/progress.sav")!! == "B in the game");
}
