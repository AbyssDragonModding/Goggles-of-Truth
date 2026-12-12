// Tests for goggles::platform::modsfolders (src/platform/modsfolders.c3): the seven tests of Zig's modsfolders.zig,
// same cases and expectations.
//
// Every test works in a fresh folder under the system's temporary folder, with its own fake environment variables
// (HOME, USERPROFILE, LOCALAPPDATA, APPDATA, XDG_DATA_HOME, XDG_CONFIG_HOME all pointing inside it): the real launcher
// and emulator folders of the user are never read or written.
module goggles::tests::platform::modsfolders;
import goggles::platform::modsfolders, goggles::platform::saves, goggles::platform::env, goggles::platform::host;
import goggles::core::fs;
import std::io, std::time;

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_modsfolders_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

<* A fake home folder for the tests, with the environment variables pointing into it (Zig: `FakeHome`). *>
struct FakeHome @local
{
	String home;
	EnvironmentVariables variables;
	ProgramEnvironment environment;
}

fn void FakeHome.init(&self, String test_name)
{
	self.home = make_scratch_folder(test_name);
	self.variables.init(tmem);
	self.variables.set("HOME", self.home);
	self.variables.set("USERPROFILE", self.home);
	self.variables.set("LOCALAPPDATA", fs::join(tmem, self.home, "local"));
	self.variables.set("APPDATA", fs::join(tmem, self.home, "roaming"));
	self.variables.set("XDG_DATA_HOME", fs::join(tmem, self.home, "data"));
	self.variables.set("XDG_CONFIG_HOME", fs::join(tmem, self.home, "config"));
	self.environment = { .variables = &self.variables, .app_dir = self.home };
}

<* Writes `text` to the path joined from `parts` (folders made as needed); returns the path. *>
fn String write_file(String text, String... parts) @local
{
	String path = fs::join(tmem, ...parts);
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, text)!!;
	return path;
}

<* Where a launcher keeps its data on the system the tests run on (see the top of modsfolders.c3). *>
fn String FakeHome.local_data(&self)
{
	return host::HOST_SYSTEM == WINDOWS ? self.environment.local_app_data(tmem) : self.environment.xdg_data(tmem);
}

fn void nothing_installed_nothing_found() @test => @pool()
{
	FakeHome fake;
	fake.init("nothing");
	defer (void)fs::delete_tree(fake.home);
	assert(modsfolders::find_mods_folders(tmem, &fake.environment).len == 0);
}

fn void every_launcher_is_found_in_its_own_folders_each_nightly_profile_on_its_own() @test => @pool()
{
	FakeHome fake;
	fake.init("every");
	defer (void)fs::delete_tree(fake.home);
	String home = fake.home;

	// Longshot stable: a game folder in the default builds folder
	write_file("version=v3.2.0\n", home, "Games", "Longshot", "stable", "v3.2.0", "longshot_version.txt");

	// Longshot Nightly: two profiles, one with a name; the build each plays named in versions/<id>/version.json
	String nightly_data;
	switch (host::HOST_SYSTEM)
	{
		case WINDOWS: nightly_data = fs::join(tmem, fake.local_data(), "Longshot", "data");
		case MACOS: nightly_data = fs::join(tmem, home, "Library", "Application Support", "Longshot", "data");
		case OTHER_UNIX: nightly_data = fs::join(tmem, fake.local_data(), "longshot", "launcher");
	}
	write_file(`{"name":"Default","version":"abc123","game":"\\\\?\\D:\\Game.nup"}`, nightly_data, "profiles", "default", "profile.json");
	write_file(`{"version":"abc123"}`, nightly_data, "profiles", "p-0a1b2c3d", "profile.json");
	write_file(`{"channel":"nightly","name":"nightly-978-dae49479"}`, nightly_data, "versions", "abc123", "version.json");
	// a folder without profile.json isn't a profile
	write_file("x", nightly_data, "profiles", "leftover", "notes.txt");

	// Triforce: the game folder named only in the launcher's build log (with a space in its name)
	String triforce_game = fs::join(tmem, home, "My Games", "Triforce");
	write_file("version=v0.9.0\nbuilder=x\n", triforce_game, "triforce_version.txt");
	String build_log = string::tformat(
		"# 2026-12-01  make_game.py --nup D:\\Game.nup --out %s --language en-US --fsr\n", triforce_game);
	write_file(build_log, fake.local_data(), "Triforce", "build", "launcher-build.log");

	// Fritchii: its load folder moved by qt-config.ini; Lichii: the default load folder
	String emulator_root = host::HOST_SYSTEM == WINDOWS
		? fake.environment.roaming_app_data(tmem) : fake.environment.xdg_data(tmem);
	String emulator_config = host::HOST_SYSTEM == WINDOWS
		? fs::join(tmem, emulator_root, "fritchii", "config")
		: fs::join(tmem, fake.environment.xdg_config(tmem), "fritchii");
	String moved_load = fs::join(tmem, home, "Mods", "load");
	String qt_config = string::tformat("[Data%%20Storage]\nload_directory\\default=false\nload_directory=%s\n", moved_load);
	write_file(qt_config, emulator_config, "qt-config.ini");
	write_file("[   0.000669] Frontend <Info> Init: Lichii Version: Fritchii v5.8.4 | oot-gather-fix-4f5c53149b\r\n[ 0.1] next\n",
		emulator_root, "fritchii", "log", "eden_log.txt");
	write_file("x", emulator_root, "lichii", "load", "keep.txt");

	FoundModsFolder[] found = modsfolders::find_mods_folders(tmem, &fake.environment);
	assert(found.len == 6, "found %d", found.len);

	assert(found[0].launcher == LONGSHOT_STABLE);
	assert(found[0].version == "v3.2.0");
	assert(fs::basename(found[0].mods_folder) == "mods");

	assert(found[1].launcher == LONGSHOT_NIGHTLY);
	assert(found[1].profile == "Default");
	assert(found[1].version == "nightly-978-dae49479");
	assert(fs::same_path(fs::join(tmem, nightly_data, "profiles", "default", "mods"), found[1].mods_folder));
	assert(fs::basename(found[1].game_file) == "Game.nup"); // without its \\?\ prefix
	assert(!found[1].game_file.starts_with("\\\\?\\"));
	assert(found[2].launcher == LONGSHOT_NIGHTLY);
	assert(found[2].profile == "p-0a1b2c3d"); // no name: the profile's id

	assert(found[3].launcher == TRIFORCE);
	assert(found[3].version == "v0.9.0");
	assert(fs::same_path(fs::join(tmem, triforce_game, "mods"), found[3].mods_folder));

	assert(found[4].launcher == FRITCHII);
	assert(found[4].version == "v5.8.4");
	assert(fs::same_path(fs::join(tmem, moved_load, saves::TITLE_ID), found[4].mods_folder));

	assert(found[5].launcher == LICHII);
	assert(found[5].version == "");
	assert(fs::same_path(fs::join(tmem, emulator_root, "lichii", "load", saves::TITLE_ID), found[5].mods_folder));

	// the generator switches older seeds off by renaming them in the Longshot, Nightly and Triforce folders only
	assert(modsfolders::switches_mods_off_by_renaming(tmem, found[0].mods_folder));
	assert(modsfolders::switches_mods_off_by_renaming(tmem, found[1].mods_folder));
	assert(modsfolders::switches_mods_off_by_renaming(tmem, found[3].mods_folder));
	assert(!modsfolders::switches_mods_off_by_renaming(tmem, found[4].mods_folder));
}

fn void a_nightly_profile_is_known_by_its_save_folder_when_it_has_no_profile_json() @test => @pool()
{
	FakeHome fake;
	fake.init("profile_saves");
	defer (void)fs::delete_tree(fake.home);
	// the Linux layout from a player's report: longshot/launcher/profiles/default/saves/save/<account>
	String profile = fs::join(tmem, fake.home, "longshot", "launcher", "profiles", "default");
	write_file("o", profile, "saves", "save", "5a3c9e1f0b7d24680000000000000001", "option.sav");
	write_file("x", profile, "mods", "keep.txt");
	String mods = fs::join(tmem, profile, "mods");
	String owner = modsfolders::longshot_nightly_profile_of(tmem, mods)!!;
	assert(fs::same_path(fs::absolute(tmem, profile)!!, owner));
	// a folder under "profiles" with neither is still not a profile
	String leftover = fs::join(tmem, fake.home, "longshot", "launcher", "profiles", "leftover");
	write_file("x", leftover, "notes.txt");
	write_file("x", leftover, "mods", "keep.txt");
	assert(!@ok(modsfolders::longshot_nightly_profile_of(tmem, fs::join(tmem, leftover, "mods"))));
}

fn void triforce_build_log_the_newest_builds_folder_first_spaces_kept() @test => @pool()
{
	String log_text =
		"# 2026-11-01 make_game.py --nup D:\\Old.nup --out D:\\Games\\Triforce --language en-US\n"
		"a line without the argument\n"
		"# 2026-12-01 make_game.py --nup D:\\New.nup --out E:\\My Games\\Triforce --fsr";
	String[] folders = modsfolders::game_folders_in_triforce_log(tmem, log_text);
	assert(folders.len == 2);
	assert(folders[0] == "E:\\My Games\\Triforce");
	assert(folders[1] == "D:\\Games\\Triforce");
}

fn void triforce_logs_after_an_update_the_folder_from_update_done_and_play() @test => @pool()
{
	// an updated game's build log (Triforce v0.9.2): no --out, the folder after --update and on the @@done line
	String update_log = "# 2026-12-04 17:05:25  make_game.py --update E:\\My Games\\Triforce --fetch-ngx-sdk --fsr (tools C:\\x)\r\n"
		"@@stage read Reading your game files\r\n"
		"@@done E:\\My Games\\Triforce\r\n";
	String[] from_update = modsfolders::game_folders_in_triforce_log(tmem, update_log);
	assert(from_update.len == 2);
	foreach (folder : from_update) assert(folder == "E:\\My Games\\Triforce");
	// the launcher's own log: Play pressed
	String launcher_log = "2026-12-01 10:16:59.687  play D:\\Games\\Triforce\r\n2026-12-01 10:17:08.753  the game ended\r\n";
	String[] from_launcher = modsfolders::game_folders_in_triforce_log(tmem, launcher_log);
	assert(from_launcher.len == 1);
	assert(from_launcher[0] == "D:\\Games\\Triforce");
}

fn void a_triforce_game_updated_by_its_launcher_is_still_found() @test => @pool()
{
	FakeHome fake;
	fake.init("triforce_update");
	defer (void)fs::delete_tree(fake.home);
	String triforce_game = fs::join(tmem, fake.home, "D", "Triforce");
	write_file("version=v0.9.2\nbuilder=x\n", triforce_game, "triforce_version.txt");
	String build_log = string::tformat(
		"# 2026-12-04  make_game.py --update %s --fetch-ngx-sdk --fsr (tools x)\n@@done %s\n", triforce_game, triforce_game);
	write_file(build_log, fake.local_data(), "Triforce", "build", "launcher-build.log");
	FoundModsFolder[] found = modsfolders::find_mods_folders(tmem, &fake.environment);
	assert(found.len == 1); // named twice in the log, listed once
	assert(found[0].launcher == TRIFORCE);
	assert(found[0].version == "v0.9.2");
	assert(fs::same_path(fs::join(tmem, triforce_game, "mods"), found[0].mods_folder));
}

fn void emulator_settings_and_versions_are_read() @test => @pool()
{
	String ini = "load_directory\\default=false\r\nload_directory=C:/x/load\r\n";
	assert(modsfolders::ini_value(ini, "load_directory")!! == "C:/x/load");
	assert(!@ok(modsfolders::ini_value("load_directory\\default=true\n", "load_directory")));
	assert(modsfolders::yuzu_family_version(tmem, "Lichii Version: Lichii v1.2\n", "Lichii ") == "v1.2");
	assert(modsfolders::yuzu_family_version(tmem, "no version here", "Lichii ") == "");
}
