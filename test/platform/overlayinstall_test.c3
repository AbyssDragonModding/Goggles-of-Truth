// Tests for goggles::platform::overlayinstall (src/platform/overlayinstall.c3): the six tests of Zig's
// overlayinstall.zig, same cases and expectations (the Windows install test runs on Windows, the Linux one on Linux,
// as in Zig).
//
// Every install works in a fresh folder under the system's temporary folder with an empty fake environment (Linux:
// XDG_DATA_HOME points into it): no real game, mods folder, launcher or the user's own data folder is touched.
module goggles::tests::platform::overlayinstall;
import goggles::platform::overlayinstall, goggles::platform::launcher, goggles::platform::env;
import goggles::platform::host, goggles::platform::longshot, goggles::formats::toml, goggles::core::fs;
import std::io, std::time, goggles::platform::native_files;

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_overlayinstall_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

fn void overlay_config_keeps_the_mods_folders_installed_before() @test => @pool()
{
	String first = overlayinstall::config_text(tmem, "C:\\Goggles", "C:\\Longshot\\data\\profiles\\default\\mods", "");
	toml::Document document = toml::parse(tmem, first, null)!!;
	assert(document.table("")!!.get("app_folder")!!.string == "C:\\Goggles");

	String second = overlayinstall::config_text(tmem, "C:\\Goggles", "C:\\Longshot\\data\\profiles\\p-1\\mods", first);
	toml::Document reread = toml::parse(tmem, second, null)!!;
	toml::Value[] folders = reread.table("")!!.get("mods_folders")!!.array;
	assert(folders.len == 2);
	assert(folders[0].string == "C:\\Longshot\\data\\profiles\\p-1\\mods");
	assert(folders[1].string == "C:\\Longshot\\data\\profiles\\default\\mods");

	// the same folder again is listed once
	String third = overlayinstall::config_text(tmem, "C:\\Goggles", "C:\\Longshot\\data\\profiles\\p-1\\mods", second);
	toml::Document once = toml::parse(tmem, third, null)!!;
	assert(once.table("")!!.get("mods_folders")!!.array.len == 2);
}

fn void checklist_locations_has_one_line_per_check() @test => @pool()
{
	String text = overlayinstall::locations_text(tmem,
		{ "KF Midos Top Left Chest", "KokiriForest", "1,2", "Song from Saria", "", "" });
	assert(text.contains("KF Midos Top Left Chest\tKokiriForest\t1,2\n"));
	assert(text.contains("Song from Saria\t\t\n"));
	// with the scan's logic rules: a fourth column
	String with_rules = overlayinstall::locations_text(tmem,
		{ "KF Midos Top Left Chest", "KokiriForest", "1,2", "Song from Saria", "", "" }, { "adult_only", "special:song_saria" });
	assert(with_rules.contains("KF Midos Top Left Chest\tKokiriForest\t1,2\tadult_only\n"));
	assert(with_rules.contains("Song from Saria\t\t\tspecial:song_saria\n"));
}

fn void the_linux_layers_manifest_is_json_naming_the_library_and_the_switch_off_variable() @test => @pool()
{
	String text = overlayinstall::linux_layer_manifest_text(tmem,
		"/home/player/.local/share/goggles_overlay/libgoggles_overlay.so");
	longshot::JsonValue parsed = longshot::parse_json(tmem, text)!!;
	longshot::JsonObject* layer = parsed.object.get("layer")!!.object;
	assert(layer.get("name")!!.string == overlayinstall::LAYER_NAME);
	assert(layer.get("library_path")!!.string == "/home/player/.local/share/goggles_overlay/libgoggles_overlay.so");
	assert(layer.get("disable_environment")!!.object.get(overlayinstall::LINUX_DISABLE_VARIABLE)!!.string == "1");
	// only programs started with the variable get it
	assert(layer.get("enable_environment")!!.object.get(overlayinstall::LINUX_ENABLE_VARIABLE)!!.string == "1");
}

fn void the_linux_start_script_sets_the_switch_and_starts_the_game_as_launch_game_does() @test => @pool()
{
	LaunchPlan plan = {
		.kind = LONGSHOT_NIGHTLY,
		.argv = { "/home/pat/.local/share/longshot/LongshotLauncher.AppImage", "--play", "--profile", "/home/pat/it's here/p-1" },
		.working_dir = "/home/pat/.local/share/longshot",
		.program = "/home/pat/.local/share/longshot/LongshotLauncher.AppImage",
	};
	String script = overlayinstall::linux_start_script_text(tmem, LONGSHOT_NIGHTLY, plan, "");
	assert(script.starts_with("#!/bin/sh\n"));
	assert(script.contains("export GOGGLES_OVERLAY=1\n"));
	assert(!script.contains("GOGGLES_OVERLAY_FOLDER"));
	assert(script.contains("exec '/home/pat/.local/share/longshot/LongshotLauncher.AppImage' '--play' '--profile' '/home/pat/it'\\''s here/p-1' \"$@\"\n"));

	String with_folder = overlayinstall::linux_start_script_text(tmem, TRIFORCE, plan, "/games/Triforce/goggles_overlay");
	assert(with_folder.contains("export GOGGLES_OVERLAY_FOLDER='/games/Triforce/goggles_overlay'\n"));

	String entry = overlayinstall::linux_menu_entry_text(tmem, TRIFORCE,
		"/games/My \"Tri\" $force/play_with_goggles_overlay.sh", "/games");
	assert(entry.contains("Exec=\"/games/My \\\\\"Tri\\\\\" \\\\$force/play_with_goggles_overlay.sh\"\n"));
	assert(overlayinstall::is_flatpak_path("/home/pat/.var/app/org.example.Game/data/mods"));
	assert(!overlayinstall::is_flatpak_path("/home/pat/.local/share/longshot/profiles/p-1/mods"));
}

fn void the_longshot_launchers_menu_entry_starts_it_with_the_overlay_switched_on() @test => @pool()
{
	String program = "/home/pat/.local/share/longshot/LongshotLauncher.AppImage";
	String entry = "[Desktop Entry]\nType=Application\nName=Longshot Launcher\n"
		"Exec=\"/home/pat/.local/share/longshot/LongshotLauncher.AppImage\" %u\n"
		"TryExec=/home/pat/.local/share/longshot/LongshotLauncher.AppImage\nCategories=Game;\n";
	String changed = overlayinstall::launcher_entry_with_overlay(tmem, entry, program)!!;
	assert(changed == "[Desktop Entry]\nType=Application\nName=Longshot Launcher\n"
		"Exec=env GOGGLES_OVERLAY=1 \"/home/pat/.local/share/longshot/LongshotLauncher.AppImage\" %u\n"
		"TryExec=/home/pat/.local/share/longshot/LongshotLauncher.AppImage\nCategories=Game;\n", "%s", changed);
	// a second install leaves it as it is
	assert(overlayinstall::launcher_entry_with_overlay(tmem, changed, program)!! == changed);
	// another program's entry isn't changed
	assert(@catch(overlayinstall::launcher_entry_with_overlay(tmem, "[Desktop Entry]\nExec=firefox %u\n", program))
		== overlayinstall::ENTRY_DOESNT_START_LAUNCHER);

	// in a folder: the launcher's entry changes, the others and the overlay's own entry don't
	String root = make_scratch_folder("launcher_entries");
	defer (void)fs::delete_tree(root);
	fs::make_path(root)!!;
	String launcher_path = fs::join(tmem, root, "longshot-launcher.desktop");
	String other_path = fs::join(tmem, root, "firefox.desktop");
	String own_path = fs::join(tmem, root, "goggles-overlay-0123456789abcdef.desktop");
	String other_entry = "[Desktop Entry]\nExec=firefox %u\n";
	String own_entry = "[Desktop Entry]\nExec=\"/home/pat/.local/share/longshot/LongshotLauncher.AppImage\" --play\n";
	fs::write_all(launcher_path, entry)!!;
	fs::write_all(other_path, other_entry)!!;
	fs::write_all(own_path, own_entry)!!;
	String[] entries = overlayinstall::switch_on_overlay_in_launcher_entries(tmem, root, program);
	assert(entries.len == 1 && entries[0] == launcher_path);
	assert((String)fs::read_all(tmem, launcher_path)!! == changed);
	assert((String)fs::read_all(tmem, other_path)!! == other_entry);
	assert((String)fs::read_all(tmem, own_path)!! == own_entry);
	$if host::HOST_SYSTEM != WINDOWS:
		// a desktop icon keeps the mark that lets it run (KDE starts one only with it)
		String icon_path = fs::join(tmem, root, "icon", "longshot-launcher.desktop");
		fs::make_path(fs::dirname(icon_path))!!;
		fs::write_executable(icon_path, entry)!!;
		assert(overlayinstall::switch_on_overlay_in_launcher_entries(tmem, fs::dirname(icon_path), program).len == 1);
		assert((String)fs::read_all(tmem, icon_path)!! == changed);
		assert((native_files::permission_bits_of(icon_path)!! & 0o100) != 0);
	$endif
}

fn void the_desktop_folder_comes_from_user_dirs() @test => @pool()
{
	String dirs = "# written by xdg-user-dirs-update\nXDG_DOWNLOAD_DIR=\"$HOME/Downloads\"\nXDG_DESKTOP_DIR=\"$HOME/Schreibtisch\"\n";
	assert(overlayinstall::desktop_folder_from_user_dirs(dirs, "/home/pat")!! == "/home/pat/Schreibtisch");
	assert(overlayinstall::desktop_folder_from_user_dirs("XDG_DESKTOP_DIR=\"/data/desk\"\n", "/home/pat")!! == "/data/desk");
	// the home folder itself, or not set: none
	assert(@catch(overlayinstall::desktop_folder_from_user_dirs("XDG_DESKTOP_DIR=\"$HOME/\"\n", "/home/pat")) == env::NOT_SET);
	assert(@catch(overlayinstall::desktop_folder_from_user_dirs("XDG_DESKTOP_DIR=\"$HOME\"\n", "/home/pat")));
	assert(@catch(overlayinstall::desktop_folder_from_user_dirs("XDG_MUSIC_DIR=\"$HOME/Music\"\n", "/home/pat")));
}

fn void the_overlay_goes_into_a_nightly_profiles_builds_and_a_triforce_game_never_over_another_mods_winmm() @test
	=> @pool()
{
	$if host::HOST_SYSTEM != WINDOWS:
		return;
	$else
		String root = make_scratch_folder("windows");
		defer (void)fs::delete_tree(root);
		EnvironmentVariables variables;
		variables.init(tmem);
		String app_dir = fs::join(tmem, root, "Goggles");
		ProgramEnvironment environment = { .variables = &variables, .app_dir = app_dir };
		String built = fs::join(tmem, app_dir, overlayinstall::BUILT_OVERLAY_FOLDER_NAME);
		fs::make_path(built)!!;
		foreach (name : (String[]){ overlayinstall::LOADER_FILE_NAME, overlayinstall::OVERLAY_LIBRARY_FILE_NAME,
			overlayinstall::LAYER_MANIFEST_FILE_NAME })
		{
			fs::write_all(fs::join(tmem, built, name),
				name == overlayinstall::LOADER_FILE_NAME ? "MZ " +++ overlayinstall::LOADER_MARKER : "built")!!;
		}

		// the Archipelago client's libraries next to the program: each overlay folder gets them
		foreach (name : overlayinstall::ARCHIPELAGO_LIBRARY_FILE_NAMES) fs::write_all(fs::join(tmem, app_dir, name), "dll")!!;

		// Longshot Nightly: <data>/profiles/p-1 plays version v1, which has one build with the game in it
		String profile = fs::join(tmem, root, "data", "profiles", "p-1");
		String profile_mods = fs::join(tmem, profile, "mods");
		fs::make_path(profile_mods)!!;
		fs::write_all(fs::join(tmem, profile, "profile.json"), "{\"version\":\"v1\"}")!!;
		// a Nightly profile never played yet (no build): the profile's own folder still takes the overlay
		assert(!@ok(overlayinstall::installed_profile_overlay_folder(tmem, profile)));
		InstallReport unbuilt = overlayinstall::install(tmem, &environment, profile_mods, {})!!;
		assert(unbuilt.game_folders.len == 0);
		assert(@ok(overlayinstall::installed_profile_overlay_folder(tmem, profile)));

		// an old build (longshot.exe) and a nightly-1103 build of one set of mods (longshot-game.exe, builds/<hash>)
		String build_folder = fs::join(tmem, root, "data", "versions", "v1", "builds", "default");
		fs::make_path(build_folder)!!;
		fs::write_all(fs::join(tmem, build_folder, "longshot.exe"), "")!!;
		String mods_set_build_folder = fs::join(tmem, root, "data", "versions", "v1", "builds", "422f126fd442c6f4");
		fs::make_path(mods_set_build_folder)!!;
		fs::write_all(fs::join(tmem, mods_set_build_folder, "longshot-game.exe"), "")!!;
		fs::make_path(fs::join(tmem, root, "data", "versions", "v1", "builds", "unfinished"))!!;

		InstallReport nightly = overlayinstall::install(tmem, &environment, profile_mods, {})!!;
		assert(nightly.kind == LONGSHOT_NIGHTLY);
		assert(nightly.game_folders.len == 2);
		foreach (folder : (String[]){ build_folder, mods_set_build_folder })
		{
			assert(fs::is_file(fs::join(tmem, folder, overlayinstall::LOADER_FILE_NAME)));
			assert(fs::is_file(fs::join(tmem, folder, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME,
				overlayinstall::OVERLAY_LIBRARY_FILE_NAME)));
			String config = (String)fs::read_all(tmem, fs::join(tmem, folder, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME,
				overlayinstall::CONFIG_FILE_NAME))!!;
			assert(config.contains("p-1"));
		}
		// the profile's own folder: the layer and its config, but no winmm.dll (Launch Game sets the variables)
		String profile_overlay = overlayinstall::installed_profile_overlay_folder(tmem, profile)!!;
		assert(fs::same_path(fs::absolute(tmem, nightly.profile_overlay_folder)!!, profile_overlay));
		assert(fs::is_file(fs::join(tmem, profile_overlay, overlayinstall::OVERLAY_LIBRARY_FILE_NAME)));
		assert(fs::is_file(fs::join(tmem, profile_overlay, overlayinstall::CONFIG_FILE_NAME)));
		foreach (name : overlayinstall::ARCHIPELAGO_LIBRARY_FILE_NAMES)
		{
			assert(fs::is_file(fs::join(tmem, profile_overlay, name)));
			assert(fs::is_file(fs::join(tmem, build_folder, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME, name)));
		}
		assert(!fs::is_file(fs::join(tmem, profile, overlayinstall::LOADER_FILE_NAME)));
		// installing again replaces our own loader
		overlayinstall::install(tmem, &environment, profile_mods, {})!!;

		// Triforce: the game next to its mods folder; another mod's winmm.dll there is left alone
		String triforce = fs::join(tmem, root, "Triforce");
		String triforce_mods = fs::join(tmem, triforce, "mods");
		fs::make_path(triforce_mods)!!;
		fs::write_all(fs::join(tmem, triforce, "triforce_version.txt"), "version=v0.9.0\n")!!;
		fs::write_all(fs::join(tmem, triforce, "Triforce.exe"), "")!!;
		fs::write_all(fs::join(tmem, triforce, overlayinstall::LOADER_FILE_NAME), "MZ another mod")!!;
		assert(@catch(overlayinstall::install(tmem, &environment, triforce_mods, {})) == overlayinstall::OTHER_LOADER_PRESENT);
		assert(!fs::is_dir(fs::join(tmem, triforce, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME)));

		// anything else is refused with the Longshot-or-Triforce notice
		assert(@catch(overlayinstall::install(tmem, &environment, root, {})) == overlayinstall::NOT_LONGSHOT_OR_TRIFORCE);
		assert(@catch(overlayinstall::install(tmem, &environment, "", {})) == overlayinstall::NOT_LONGSHOT_OR_TRIFORCE);
	$endif
}

fn void linux_install_to_game_puts_in_the_layer_switched_on_only_by_goggles_overlay_and_a_start_script() @test
	=> @pool()
{
	$if host::HOST_SYSTEM != OTHER_UNIX:
		return;
	$else
		String root = make_scratch_folder("linux");
		defer (void)fs::delete_tree(root);
		EnvironmentVariables variables;
		variables.init(tmem);
		// the layer goes into the user's data folder: a test one here
		variables.set("XDG_DATA_HOME", fs::join(tmem, root, "data"));
		String app_dir = fs::join(tmem, root, "Goggles");
		ProgramEnvironment environment = { .variables = &variables, .app_dir = app_dir };
		fs::make_path(fs::join(tmem, app_dir, overlayinstall::BUILT_OVERLAY_FOLDER_NAME))!!;
		fs::write_all(fs::join(tmem, app_dir, overlayinstall::BUILT_OVERLAY_FOLDER_NAME,
			overlayinstall::LINUX_LIBRARY_FILE_NAME), "\x7fELF built")!!;

		// a Triforce game (an AppImage) next to its mods folder
		String triforce = fs::join(tmem, root, "Triforce");
		String triforce_mods = fs::join(tmem, triforce, "mods");
		fs::make_path(triforce_mods)!!;
		fs::write_all(fs::join(tmem, triforce, "triforce_version.txt"), "version=v0.9.0\n")!!;
		fs::write_executable(fs::join(tmem, triforce, "Triforce.AppImage"), "#!/bin/sh\n")!!;

		assert(!overlayinstall::linux_layer_installed(tmem, &environment));
		InstallReport report = overlayinstall::install(tmem, &environment, triforce_mods, {})!!;
		assert(report.kind == TRIFORCE);
		assert(overlayinstall::linux_layer_installed(tmem, &environment));
		String data = fs::join(tmem, root, "data");
		assert((String)fs::read_all(tmem, fs::join(tmem, data, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME,
			overlayinstall::LINUX_LIBRARY_FILE_NAME))!! == "\x7fELF built");
		String manifest = (String)fs::read_all(tmem, fs::join(tmem, data, "vulkan", "implicit_layer.d",
			overlayinstall::LINUX_MANIFEST_FILE_NAME))!!;
		assert(manifest.contains("\"enable_environment\": { \"GOGGLES_OVERLAY\": \"1\" }"));
		assert(fs::is_file(fs::join(tmem, triforce, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME,
			overlayinstall::CONFIG_FILE_NAME)));

		// the start script, next to the mods folder, starting the AppImage with the switch on (its execute bits:
		// fs::write_executable, tested in test/core/fs_test.c3)
		assert(report.start_script == fs::join(tmem, triforce, overlayinstall::LINUX_START_SCRIPT_NAME));
		String script = (String)fs::read_all(tmem, report.start_script)!!;
		assert(script.contains("export GOGGLES_OVERLAY=1\n"));
		assert(script.contains("Triforce.AppImage' \"$@\"\n"));
		// and its menu entry
		assert(report.menu_entry.starts_with(fs::join(tmem, data, "applications")));
		String entry = (String)fs::read_all(tmem, report.menu_entry)!!;
		assert(entry.contains(overlayinstall::LINUX_START_SCRIPT_NAME));
	$endif
}

fn void linux_install_to_game_finds_a_nightly_profiles_build_through_the_launchers_default_version() @test
	=> @pool()
{
	$if host::HOST_SYSTEM != OTHER_UNIX:
		return;
	$else
		String root = make_scratch_folder("linux_nightly");
		defer (void)fs::delete_tree(root);
		EnvironmentVariables variables;
		variables.init(tmem);
		variables.set("XDG_DATA_HOME", fs::join(tmem, root, "data"));
		String app_dir = fs::join(tmem, root, "Goggles");
		ProgramEnvironment environment = { .variables = &variables, .app_dir = app_dir };
		fs::make_path(fs::join(tmem, app_dir, overlayinstall::BUILT_OVERLAY_FOLDER_NAME))!!;
		fs::write_all(fs::join(tmem, app_dir, overlayinstall::BUILT_OVERLAY_FOLDER_NAME,
			overlayinstall::LINUX_LIBRARY_FILE_NAME), "\x7fELF built")!!;

		// the Linux launcher's layout (nightly-1747, December 2026): profile.json without "version", the version in
		// launcher/library.json's "default", and the game program longshot-game in builds/default
		String longshot_data = fs::join(tmem, root, "data", "longshot");
		String profile = fs::join(tmem, longshot_data, "profiles", "p-3ba15087");
		String profile_mods = fs::join(tmem, profile, "mods");
		fs::make_path(profile_mods)!!;
		fs::write_all(fs::join(tmem, profile, "profile.json"), "{\"name\":\"Randomizer\",\"v\":1}")!!;
		fs::make_path(fs::join(tmem, longshot_data, "launcher"))!!;
		fs::write_all(fs::join(tmem, longshot_data, "launcher", "library.json"),
			"{\"default\":\"05b58675ea1efee1\",\"format\":1}")!!;
		String build_folder = fs::join(tmem, longshot_data, "versions", "05b58675ea1efee1", "builds", "default");
		fs::make_path(build_folder)!!;
		fs::write_executable(fs::join(tmem, build_folder, "longshot-game"), "#!/bin/sh\n")!!;

		assert(longshot::nightly_profile_version_id(tmem, profile) == "05b58675ea1efee1");
		InstallReport report = overlayinstall::install(tmem, &environment, profile_mods, {})!!;
		assert(report.kind == LONGSHOT_NIGHTLY);
		assert(report.game_folders.len == 1);
		assert(fs::same_path(report.game_folders[0], build_folder));
		assert(fs::is_file(fs::join(tmem, build_folder, overlayinstall::INSTALLED_OVERLAY_FOLDER_NAME,
			overlayinstall::CONFIG_FILE_NAME)));
		assert(@ok(overlayinstall::installed_profile_overlay_folder(tmem, profile)));
		assert(overlayinstall::linux_layer_installed(tmem, &environment));
	$endif
}
