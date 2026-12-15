// Tests for goggles::core::mod_manager::manager (src/core/mod_manager/manager.c3): the Zig reference's tests
// (src/core/mod_manager/manager.zig, release 0.8.9), ported one for one. Every folder is made under the system's
// temporary folder (never the repo, the user's mods folders, emulator data or game); the "game" is a tiny made-up
// romfs. The behaviour itself was also compared with a throwaway program built from the frozen Zig sources (see
// docs/api/manager.md).
module goggles::tests::core::mod_manager::manager;
import goggles::core::mod_manager::manager;
import goggles::core::mod_manager::manifest;
import goggles::core::mod_manager::diff_engine;
import goggles::core::mod_manager::diff_index;
import goggles::core::mod_manager::vanilla_cache;
import goggles::core::mod_manager::archive;
import goggles::core::progress;
import goggles::core::hash;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::formats::zstd;
import goggles::platform::env;
import std::io, std::time;
import std::core::mem::alloc;

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_manager_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

fn String read_text(String path) @local => (String)fs::read_all(tmem, path)!!;

fn void write_file(String path, String content) @local
{
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, content)!!;
}

<* Puts a mod straight into the storage, as an install would leave it (no archive, no game): every file a new asset. *>
fn void install_test_mod(ModManager* manager, String mod_id, uint priority, String[2][] files, ModKind kind = ARCHIVE) @local
{
	ModManifest mod;
	mod.init(mem, mod_id, mod_id);
	mod.kind = kind;
	foreach (file : files)
	{
		String path = manager.mod_file_path_in(tmem, &mod, file[0]);
		write_file(path, file[1]);
		ModDiff diff = {
			.relative_path = dstring::new(mem, file[0]),
			.content_digest = hash::blake3_digest(file[1]),
			.kind = NEW_ASSET,
			.is_evaluated = true,
		};
		diff.mutated_ranges.init(mem, 0);
		mod.diffs.push(diff);
	}
	mod.state = ENABLED;
	mod.priority = priority;
	manager.save_mod_manifest(&mod)!!;
	manager.mods.push(mod);
	manager.system.mod_states.push({ .mod_id = dstring::new(mem, mod_id), .enabled = true, .priority = priority });
	manager.sort_by_priority();
	manager.refresh_mod_states();
}

fn void install_test_code_mod(ModManager* manager, String mod_id, uint priority, String[2][] files) @local
{
	install_test_mod(manager, mod_id, priority, files, CODE);
}

fn void uninstall_cleanup_backups_diffs_and_deployed_files_go_the_players_own_mods_stay() @test => @pool()
{
	String root = make_scratch_folder("uninstall");
	String app_dir = fs::join(tmem, root, "app");
	String mods_folder = fs::join(tmem, root, "game_mods");
	// the player's own mod: never touched
	String own_mod_file = fs::join(tmem, mods_folder, "MyOwnMod", "romfs", "Model", "Tree.bfres.zs");
	write_file(own_mod_file, "mine");

	ModManager manager = manager::load(mem, app_dir);
	defer manager.free();
	install_test_mod(&manager, "textures-11111111", 2, { { "Model/Sky.bfres.zs", "sky" } });
	install_test_mod(&manager, "voices-22222222", 1, { { "Sound/Link.bwav", "voice" } });
	manager.diff_index.store("textures-11111111", "Model/Sky.bfres.zs", { .mod_file_digest = hash::blake3_digest("sky"), .vanilla_key = diff_index::NO_VANILLA_FILE, .kind = NEW_ASSET });

	Progress progress = progress::silent();
	DeployReport first = manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(first.files_copied == 2);
	assert(fs::is_file(fs::join(tmem, mods_folder, "textures-11111111", "romfs", "Model", "Sky.bfres.zs")));
	// a second deploy keeps what is there
	DeployReport second = manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(second.files_unchanged == 2);

	manager.uninstall_mod("textures-11111111")!!;
	(void)manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(!fs::exists(fs::join(tmem, mods_folder, "textures-11111111")));
	assert(!fs::exists(fs::join(tmem, app_dir, "mods", "backups", "textures-11111111")));
	assert(@catch(manager.diff_index.lookup_any_vanilla("textures-11111111", "Model/Sky.bfres.zs", hash::blake3_digest("sky"))) == diff_index::NOT_CACHED);
	assert(fs::is_file(fs::join(tmem, mods_folder, "voices-22222222", "romfs", "Sound", "Link.bwav")));
	assert(fs::is_file(own_mod_file));

	// switched off: its deployed files leave the mods folder, its backup stays
	manager.set_mod_enabled("voices-22222222", false)!!;
	DeployReport third = manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(third.files_removed == 1);
	assert(!fs::exists(fs::join(tmem, mods_folder, "voices-22222222")));
	assert(fs::exists(fs::join(tmem, app_dir, "mods", "backups", "voices-22222222")));

	// the records read back the same
	ModManager reloaded = manager::load(mem, app_dir);
	defer reloaded.free();
	assert(reloaded.mods.len() == 1);
	assert(reloaded.mods[0].state == DISABLED);
	(void)fs::delete_tree(root);
}

fn void two_mods_adding_the_same_file_conflict_until_the_player_chooses() @test => @pool()
{
	String root = make_scratch_folder("conflict");
	String app_dir = fs::join(tmem, root, "app");
	String mods_folder = fs::join(tmem, root, "game_mods");

	ModManager manager = manager::load(mem, app_dir);
	defer manager.free();
	install_test_mod(&manager, "red-tunic-11111111", 2, { { "Model/Tunic.txt", "red" } });
	install_test_mod(&manager, "blue-tunic-22222222", 1, { { "Model/Tunic.txt", "blue" } });
	assert(manager.mods[0].state == HAS_UNRESOLVED_CONFLICT);
	manager.save()!!;

	String described = manager::describe_unresolved_conflicts(mem, app_dir)!!;
	defer alloc::free(mem, described.ptr);
	assert(described.contains("Model/Tunic.txt"));
	Progress progress = progress::silent();
	assert(@catch(manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)) == manager::UNRESOLVED_MOD_CONFLICTS);

	manager.resolve_conflict("Model/Tunic.txt", "blue-tunic-22222222", "red-tunic-11111111")!!;
	assert(@catch(manager::describe_unresolved_conflicts(mem, app_dir)) == manager::NO_UNRESOLVED_CONFLICTS);
	assert(manager.mods[0].state == ENABLED);
	(void)fs::delete_tree(root);
}

fn void a_conflict_is_described_down_to_the_bytes_each_mod_writes() @test => @pool()
{
	String root = make_scratch_folder("describe");
	ModManager manager = manager::load(mem, fs::join(tmem, root, "app"));
	defer manager.free();
	install_test_mod(&manager, "red-11111111", 2, { { "UI/Colors.bin", "....RRRR...." } });
	install_test_mod(&manager, "blue-22222222", 1, { { "UI/Colors.bin", "......BBBB.." } });
	// as if diffed against a game file of dots: each mod's ranges
	String[2] mod_ids = { "red-11111111", "blue-22222222" };
	diff_engine::OffsetRange[2] ranges = { { .start = 4, .length = 4 }, { .start = 6, .length = 4 } };
	foreach (index, mod_id : mod_ids)
	{
		ModDiff* diff = manager.find_mod(mod_id).find_diff("UI/Colors.bin");
		diff.kind = BYTE_RANGES;
		diff.mutated_ranges.push(ranges[index]);
	}
	FileConflict[] conflicts = manager.evaluate_file_mutation_conflicts(mem);
	defer alloc::free(mem, conflicts.ptr);
	assert(conflicts.len == 1);
	DString described = manager.describe_conflict_bytes(mem, null, conflicts[0])!!;
	defer described.free();
	// the shared bytes 0x6-0x7, with what each mod writes there ("RR" and "BB")
	assert(described.str_view().contains("0x00000006 to 0x00000007"));
	assert(described.str_view().contains("52 52"));
	assert(described.str_view().contains("42 42"));
	(void)fs::delete_tree(root);
}

<*
 A tiny extracted romfs for tests: an empty dictionary pack (a SARC with no files, zstd-compressed), the Banc folder the
 game check looks for, and the plain files given.
*>
fn void make_test_game(String romfs, String[2][] files) @local
{
	char[] empty_sarc = mem::temp_array(char, 0x28);
	empty_sarc[0:4] = ((char[])"SARC")[..];
	bytes::put_u16(empty_sarc, 0x04, 0x14);
	empty_sarc[6] = 0xFF;
	empty_sarc[7] = 0xFE;
	bytes::put_u32(empty_sarc, 0x08, 0x28);
	bytes::put_u32(empty_sarc, 0x0C, 0x28);
	bytes::put_u16(empty_sarc, 0x10, 0x0100);
	empty_sarc[0x14:4] = ((char[])"SFAT")[..];
	bytes::put_u16(empty_sarc, 0x18, 0x0C);
	bytes::put_u32(empty_sarc, 0x1C, 0x65);
	empty_sarc[0x20:4] = ((char[])"SFNT")[..];
	bytes::put_u16(empty_sarc, 0x24, 0x08);
	char[] pack = zstd::compress_plain(tmem, empty_sarc)!!;
	fs::make_path(fs::join(tmem, romfs, "Banc"))!!;
	write_file(fs::join(tmem, romfs, "Pack", "ZsDic.pack.zs"), (String)pack);
	foreach (file : files) write_file(fs::join(tmem, romfs, file[0]), file[1]);
}

fn void a_seed_is_merged_with_a_mod_in_its_own_folder_and_gets_its_own_file_back() @test => @pool()
{
	String root = make_scratch_folder("seed");
	String game_romfs = fs::join(tmem, root, "game", "romfs");
	String vanilla_table = "................................";
	make_test_game(game_romfs, { { "Data/Table.bin", vanilla_table } });
	String mods_folder = fs::join(tmem, root, "game_mods");
	String seed_folder = fs::join(tmem, mods_folder, "GogglesOfTruth_TEST");
	String seed_file = fs::join(tmem, seed_folder, "romfs", "Data", "Table.bin");
	String seed_table = "SSSS............................";
	write_file(seed_file, seed_table);

	Progress progress = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, game_romfs, &progress)!!;
	defer base.free();
	ModManager manager = manager::load(mem, fs::join(tmem, root, "app"));
	defer manager.free();
	String seed_id = manager.register_seed("GogglesOfTruth_TEST", seed_folder, base, &progress)!!;
	assert(seed_id == "seed-test");
	install_test_mod(&manager, "tweak-11111111", 1, { { "Data/Table.bin", "..........MMMM.................." } });
	manager.evaluate_all_mod_diffs(base, &progress)!!;

	DeployReport merged = manager.deploy_merged_mod_assets(mods_folder, {}, base, &progress)!!;
	assert(merged.files_merged == 1);
	assert(read_text(seed_file) == "SSSS......MMMM..................");
	// the mod's own copy isn't deployed beside the seed
	assert(!fs::exists(fs::join(tmem, mods_folder, "tweak-11111111")));

	// the mod switched off: the seed's own file comes back
	manager.set_mod_enabled("tweak-11111111", false)!!;
	(void)manager.deploy_merged_mod_assets(mods_folder, {}, base, &progress)!!;
	assert(read_text(seed_file) == seed_table);

	// renamed in the window only: the id and folders stay
	manager.rename_mod("seed-test", "My race seed")!!;
	assert(manager.find_mod("seed-test").shown_name() == "My race seed");
	assert(manager.find_mod("seed-test").display_name.str_view() == "GogglesOfTruth_TEST");
	(void)fs::delete_tree(root);
}

fn void a_new_seed_switches_the_older_seeds_off() @test => @pool()
{
	String root = make_scratch_folder("two_seeds");
	String game_romfs = fs::join(tmem, root, "game", "romfs");
	make_test_game(game_romfs, { { "Data/Table.bin", "................................" } });
	// a plain output folder: the generator can't switch the older seed off there, so the Mod Manager must
	String out_folder = fs::join(tmem, root, "out");
	String first_folder = fs::join(tmem, out_folder, "GoT_FIRST");
	String second_folder = fs::join(tmem, out_folder, "GoT_SECOND");
	write_file(fs::join(tmem, first_folder, "romfs", "Data", "Table.bin"), "1111............................");
	write_file(fs::join(tmem, second_folder, "romfs", "Data", "Table.bin"), "2222............................");

	Progress progress = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, game_romfs, &progress)!!;
	defer base.free();
	ModManager manager = manager::load(mem, fs::join(tmem, root, "app"));
	defer manager.free();
	String first_id = manager.register_seed("GoT_FIRST", first_folder, base, &progress)!!.copy(tmem);
	String second_id = manager.register_seed("GoT_SECOND", second_folder, base, &progress)!!.copy(tmem);
	assert(manager.find_mod(first_id).state == DISABLED, "the older seed is switched off");
	assert(manager.find_mod(second_id).state == ENABLED, "the new seed is on");
	// no conflict between the two seeds: only one is on
	foreach (&mod : manager.mods) assert(mod.state != HAS_UNRESOLVED_CONFLICT, "%s has a conflict", mod.id_text());
	// the first seed made again: it is the one on now
	(void)manager.register_seed("GoT_FIRST", first_folder, base, &progress)!!;
	assert(manager.find_mod(first_id).state == ENABLED && manager.find_mod(second_id).state == DISABLED);
	// a list saved with both seeds on (before this rule): the one with the higher priority (the newer) stays on
	manager.find_mod(second_id).state = ENABLED;
	manager.refresh_mod_states();
	assert(manager.find_mod(first_id).state == DISABLED && manager.find_mod(second_id).state == ENABLED);
	(void)fs::delete_tree(root);
}

fn void deployed_mods_get_the_manifests_a_longshot_nightly_profile_needs() @test => @pool()
{
	String root = make_scratch_folder("nightly");
	// <data>/profiles/p-12345678/{profile.json, mods}: a Nightly profile's mods folder
	String profile = fs::join(tmem, root, "data", "profiles", "p-12345678");
	String mods_folder = fs::join(tmem, profile, "mods");
	fs::make_path(mods_folder)!!;
	write_file(fs::join(tmem, profile, "profile.json"), "{\"name\":\"Default\"}");
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = fs::join(tmem, root, "app") };

	ModManager manager = manager::load(mem, environment.app_dir);
	defer manager.free();
	install_test_mod(&manager, "voices-22222222", 1, { { "Sound/Link.bwav", "voice" } });
	Progress progress = progress::silent();
	(void)manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(manager::write_longshot_mod_manifests(mem, &environment, mods_folder, manager.deployed_folder_names(tmem))!! == 1);
	assert(read_text(fs::join(tmem, mods_folder, "voices-22222222", "mod.json")).contains("\"id\": \"local/voices-22222222\""));
	assert(read_text(fs::join(tmem, mods_folder, "voices-22222222", "mod.toml")).contains("id = \"local/voices-22222222\""));
	// switched on in the profile's list, as Longshot.exe mod enable does
	String profile_json = read_text(fs::join(tmem, profile, "profile.json"));
	assert(profile_json.contains("\"path\": \"mods/voices-22222222\""));
	assert(profile_json.contains("\"name\": \"Default\""));
	// one is there already: left as it is
	assert(manager::write_longshot_mod_manifests(mem, &environment, mods_folder, manager.deployed_folder_names(tmem))!! == 0);

	// switched off: the folder goes, manifests and all
	manager.set_mod_enabled("voices-22222222", false)!!;
	(void)manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(!fs::exists(fs::join(tmem, mods_folder, "voices-22222222")));

	// not a Nightly profile's mods folder: nothing is written
	String other_folder = fs::join(tmem, root, "other_mods");
	fs::make_path(fs::join(tmem, other_folder, "x"))!!;
	assert(manager::write_longshot_mod_manifests(mem, &environment, other_folder, { "x" })!! == 0);
	(void)fs::delete_tree(root);
}

fn void mod_ids_are_readable_and_tell_archives_apart() @test => @pool()
{
	char[32] digest;
	digest[..] = 0xAB;
	assert(manager::mod_id_for(tmem, "Linkle Conversion (v2)!", digest).str_view() == "linkle-conversion-v2-abababab");
}

fn void hsml_code_mods_go_into_the_ports_folder_and_only_what_the_manager_put_there_is_removed() @test => @pool()
{
	String root = make_scratch_folder("hsml");
	String app_dir = fs::join(tmem, root, "app");
	String port_folder = fs::join(tmem, root, "Longshot");
	String mods_folder = fs::join(tmem, port_folder, "mods");
	// the player's own HSML file: never touched
	String own_file = fs::join(tmem, port_folder, "hsml", "hsml.txt");
	write_file(own_file, "menu settings");

	ModManager manager = manager::load(mem, app_dir);
	defer manager.free();
	install_test_code_mod(&manager, "hsml-windows-11111111", 1, { { "mfplat.dll", "proxy" }, { "bin/mfplat.dll", "proxy" }, { "hsml/hsml.dll", "core" } });
	install_test_code_mod(&manager, "camera-22222222", 2, { { "mods/Immersive Camera/hsml/camera.dll", "camera" }, { "mods/Immersive Camera/mod.txt", "name = Immersive Camera" } });
	install_test_mod(&manager, "voices-33333333", 3, { { "Sound/Link.bwav", "voice" } });
	// code mods are never game-file conflicts
	assert(manager.evaluate_file_mutation_conflicts(tmem).len == 0);

	Progress progress = progress::silent();
	CodeTargets targets = { .port_folders = { port_folder } };
	DeployReport first = manager.deploy_merged_mod_assets(mods_folder, targets, null, &progress)!!;
	assert(first.code_files_copied == 5);
	assert(first.files_copied == 1);
	assert(!first.hsml_missing);
	String camera_dll = fs::join(tmem, port_folder, "mods", "Immersive Camera", "hsml", "camera.dll");
	assert(read_text(camera_dll) == "camera");
	assert(read_text(fs::join(tmem, port_folder, "bin", "mfplat.dll")) == "proxy");
	assert(fs::is_file(fs::join(tmem, mods_folder, "voices-33333333", "romfs", "Sound", "Link.bwav")));

	// nothing changed: nothing is written again
	DeployReport second = manager.deploy_merged_mod_assets(mods_folder, targets, null, &progress)!!;
	assert(second.code_files_copied == 0);
	assert(second.files_unchanged == 6);

	// the mod switched off: its files and emptied folders go, the mods folder stays
	manager.set_mod_enabled("camera-22222222", false)!!;
	DeployReport third = manager.deploy_merged_mod_assets(mods_folder, targets, null, &progress)!!;
	assert(third.files_removed == 2);
	assert(!fs::exists(fs::join(tmem, port_folder, "mods", "Immersive Camera")));
	assert(fs::is_dir(mods_folder));

	// HSML switched off while the mod is on: HSML's files go, the player's own file in hsml/ keeps that folder
	manager.set_mod_enabled("camera-22222222", true)!!;
	manager.set_mod_enabled("hsml-windows-11111111", false)!!;
	DeployReport fourth = manager.deploy_merged_mod_assets(mods_folder, targets, null, &progress)!!;
	assert(fourth.hsml_missing);
	assert(!fs::exists(fs::join(tmem, port_folder, "mfplat.dll")));
	assert(!fs::exists(fs::join(tmem, port_folder, "hsml", "hsml.dll")));
	assert(read_text(own_file) == "menu settings");

	// a different mfplat.dll the manager didn't put there (another tool's) is left alone, and stays when HSML goes
	fs::write_all(fs::join(tmem, port_folder, "mfplat.dll"), "another tool")!!;
	manager.set_mod_enabled("hsml-windows-11111111", true)!!;
	DeployReport fifth = manager.deploy_merged_mod_assets(mods_folder, targets, null, &progress)!!;
	assert(fifth.code_files_left_alone == 1);
	manager.uninstall_mod("hsml-windows-11111111")!!;
	(void)manager.deploy_merged_mod_assets(mods_folder, targets, null, &progress)!!;
	assert(read_text(fs::join(tmem, port_folder, "mfplat.dll")) == "another tool");
	assert(!fs::exists(fs::join(tmem, port_folder, "bin", "mfplat.dll")));

	// no PC port for the output folder (an emulator's): code mods are skipped and said so; the old ones are removed
	DeployReport no_port = manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(no_port.code_mods_without_port);
	assert(!fs::exists(camera_dll));

	// the records read back: the code mod stays a code mod with its files known
	ModManager reloaded = manager::load(mem, app_dir);
	defer reloaded.free();
	ModManifest* camera = reloaded.find_mod("camera-22222222");
	assert(camera.is_code_mod());
	assert(camera.diffs[0].is_evaluated);
	assert(reloaded.evaluate_file_mutation_conflicts(tmem).len == 0);
	(void)fs::delete_tree(root);
}

fn void mod_txt_values_are_read() @test
{
	String text = "# My mod\nname = Immersive Camera\r\nversion=0.11.0\nrequires = hsml 2.1\n";
	assert(manager::mod_txt_value(text, "name") == "Immersive Camera");
	assert(manager::mod_txt_value(text, "version") == "0.11.0");
	assert(manager::mod_txt_value(text, "author") == "");
}

<* Writes a .zip of stored (uncompressed) entries for tests: `entries` are {name, content}. *>
fn void write_test_zip(String path, String[2][] entries) @local
{
	DString zip_bytes = dstring::new(tmem);
	DString central = dstring::new(tmem);
	foreach (entry : entries)
	{
		String name = entry[0];
		String content = entry[1];
		uint crc = hash::crc32_checksum(content);
		uint local_offset = (uint)zip_bytes.len();
		char[30] local;
		bytes::put_u32(&local, 0, 0x04034b50);
		bytes::put_u16(&local, 4, 20);
		bytes::put_u32(&local, 14, crc);
		bytes::put_u32(&local, 18, (uint)content.len);
		bytes::put_u32(&local, 22, (uint)content.len);
		bytes::put_u16(&local, 26, (ushort)name.len);
		zip_bytes.append((String)local[..]);
		zip_bytes.append(name);
		zip_bytes.append(content);
		char[46] header;
		bytes::put_u32(&header, 0, 0x02014b50);
		bytes::put_u16(&header, 4, 20);
		bytes::put_u16(&header, 6, 20);
		bytes::put_u32(&header, 16, crc);
		bytes::put_u32(&header, 20, (uint)content.len);
		bytes::put_u32(&header, 24, (uint)content.len);
		bytes::put_u16(&header, 28, (ushort)name.len);
		bytes::put_u32(&header, 42, local_offset);
		central.append((String)header[..]);
		central.append(name);
	}
	uint central_offset = (uint)zip_bytes.len();
	zip_bytes.append(central.str_view());
	char[22] end;
	bytes::put_u32(&end, 0, 0x06054b50);
	bytes::put_u16(&end, 8, (ushort)entries.len);
	bytes::put_u16(&end, 10, (ushort)entries.len);
	bytes::put_u32(&end, 12, (uint)central.len());
	bytes::put_u32(&end, 16, central_offset);
	zip_bytes.append((String)end[..]);
	write_file(path, zip_bytes.str_view());
}

fn void an_all_in_one_archive_installs_the_files_the_player_chose() @test => @pool()
{
	String root = make_scratch_folder("chosen");
	String game_romfs = fs::join(tmem, root, "game", "romfs");
	make_test_game(game_romfs, { { "Model/Sword.bin", "vanilla" } });
	Progress progress = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, game_romfs, &progress)!!;
	defer base.free();

	// like the Fierce Deity all-in-one: two romfs folders, a readme, and a variant without a romfs folder
	String archive_path = fs::join(tmem, root, "Fierce Deity All In One.zip");
	write_test_zip(archive_path, {
		{ "Emulator/romfs/System/Size.bin", "emulator table" },
		{ "Fierce Deity/romfs/Model/Armor.bin", "armor" },
		{ "Fierce Deity/romfs/Model/Sword.bin", "sword" },
		{ "Fierce Deity/readme.txt", "read me" },
		{ "Reskin B/Model/Sword.bin", "sword b" },
	});
	ModManager manager = manager::load(mem, fs::join(tmem, root, "app"));
	defer manager.free();

	// as it is packed, it isn't recognised: the window asks the player to choose
	assert(@catch(manager.install_mod_archive(archive_path, base, &progress)) == archive::SEVERAL_MOD_VARIANTS);

	// two files that would both become Model/Sword.bin: refused
	assert(@catch(manager.install_chosen_archive_files(archive_path, {
		.display_name = "Fierce Deity",
		.chosen_names = { "Fierce Deity/romfs/Model/Sword.bin", "Reskin B/Model/Sword.bin" },
	}, base, &progress)) == manager::DUPLICATE_CHOSEN_FILE);

	// the chosen files, by their own romfs folders; the readme isn't a game file and is left out
	String mod_id = manager.install_chosen_archive_files(archive_path, {
		.display_name = "  Fierce Deity  ",
		.chosen_names = { "Emulator/romfs/System/Size.bin", "Fierce Deity/romfs/Model/Armor.bin", "Reskin B/Model/Sword.bin", "Fierce Deity/readme.txt" },
	}, base, &progress)!!;
	ModManifest* mod = manager.find_mod(mod_id);
	assert(mod.display_name.str_view() == "Fierce Deity");
	assert(mod.diffs.len() == 3);
	assert(read_text(manager.mod_file_path_in(tmem, mod, "Model/Sword.bin")) == "sword b");
	assert(read_text(manager.mod_file_path_in(tmem, mod, "System/Size.bin")) == "emulator table");
	// compared with the game's own Model/Sword.bin; Armor.bin is new to the game
	assert(mod.find_diff("Model/Sword.bin").kind != NEW_ASSET);
	assert(mod.find_diff("Model/Armor.bin").kind == NEW_ASSET);

	// the same archive again under another name is another mod
	(void)manager.install_chosen_archive_files(archive_path, { .display_name = "Fierce Deity (emulator)", .chosen_names = { "Emulator/romfs/System/Size.bin" } }, base, &progress)!!;
	assert(manager.mods.len() == 2);
	(void)fs::delete_tree(root);
}

fn void hsml_switch_build_goes_into_the_emulators_mods_folder_and_a_shared_slot_is_named() @test => @pool()
{
	String root = make_scratch_folder("switch");
	String load_folder = fs::join(tmem, root, "fritchii", "load", "0400486024DEC000");
	fs::make_path(load_folder)!!;

	ModManager manager = manager::load(mem, fs::join(tmem, root, "app"));
	defer manager.free();
	install_test_code_mod(&manager, "camera-switch-11111111", 2, { { "immersive-camera/exefs/subsdk6", "camera module" }, { "immersive-camera/head-patch/hide_head.py", "tool" } });
	install_test_code_mod(&manager, "hsml-switch-22222222", 1, { { "HSML/exefs/subsdk3", "hsml module" } });
	assert(manager::code_target_of(manager.find_mod("camera-switch-11111111")) == SWITCH_EMULATOR);

	Progress progress = progress::silent();
	CodeTargets targets = { .emulator_mods_folder = load_folder };
	DeployReport first = manager.deploy_merged_mod_assets(load_folder, targets, null, &progress)!!;
	assert(first.code_files_copied == 3);
	assert(!first.hsml_missing && !first.module_slot_clash);
	assert(read_text(fs::join(tmem, load_folder, "HSML", "exefs", "subsdk3")) == "hsml module");
	assert(read_text(fs::join(tmem, load_folder, "immersive-camera", "exefs", "subsdk6")) == "camera module");

	// a second mod on the same slot: said so
	install_test_code_mod(&manager, "ragdoll-switch-33333333", 3, { { "ragdoll-button/exefs/subsdk6", "ragdoll module" } });
	DeployReport clash = manager.deploy_merged_mod_assets(load_folder, targets, null, &progress)!!;
	assert(clash.module_slot_clash);

	// HSML off: the mods are still put in, and its absence is said; its emptied folder goes
	manager.set_mod_enabled("hsml-switch-22222222", false)!!;
	DeployReport without_hsml = manager.deploy_merged_mod_assets(load_folder, targets, null, &progress)!!;
	assert(without_hsml.hsml_missing);
	assert(!fs::exists(fs::join(tmem, load_folder, "HSML")));

	// a PC port as the output folder: the Switch build isn't put there, and leaves the emulator's folder
	CodeTargets port_targets = { .port_folders = { fs::join(tmem, root, "Longshot") } };
	DeployReport on_pc = manager.deploy_merged_mod_assets(fs::join(tmem, root, "Longshot", "mods"), port_targets, null, &progress)!!;
	assert(on_pc.switch_mods_without_emulator);
	assert(!fs::exists(fs::join(tmem, load_folder, "immersive-camera")));
	(void)fs::delete_tree(root);
}

fn void a_mods_folder_is_named_after_it_safely_and_never_written_over_the_players_own_folder() @test => @pool()
{
	assert(manager::deploy_folder_name_for(tmem, "  _Fierce Deity: All*In?One.  ", "fierce-1") == "Fierce Deity  All In One");
	assert(manager::deploy_folder_name_for(tmem, "GogglesOfTruth_ABC", "x-1") == "Mod GogglesOfTruth_ABC");
	// a mod's folder never looks like a seed's (GoT_<seed> now, the legacy GogglesOfTruth_ before 0.9.0)
	assert(manager::deploy_folder_name_for(tmem, "GoT_ABC", "x-1") == "Mod GoT_ABC");
	assert(manager::deploy_folder_name_for(tmem, "got_abc", "x-1") == "Mod got_abc");
	assert(manager::deploy_folder_name_for(tmem, "___", "empty-1") == "empty-1");

	String root = make_scratch_folder("folders");
	String mods_folder = fs::join(tmem, root, "game_mods");
	// the player's own folder of the same name
	String own_file = fs::join(tmem, mods_folder, "Fierce Deity", "romfs", "Model", "Mine.zs");
	write_file(own_file, "mine");

	ModManager manager = manager::load(mem, fs::join(tmem, root, "app"));
	defer manager.free();
	install_test_mod(&manager, "fierce-11111111", 2, { { "Model/Armor.zs", "armor" } });
	install_test_mod(&manager, "fierce-22222222", 1, { { "Model/Sword.zs", "sword" } });
	foreach (&mod : manager.mods)
	{
		mod.display_name.clear();
		mod.display_name.append("Fierce Deity");
		manager.assign_deploy_folder(mod);
	}
	assert(manager.find_mod("fierce-11111111").deploy_folder.str_view() == "Fierce Deity");
	assert(manager.find_mod("fierce-22222222").deploy_folder.str_view() == "Fierce Deity (2)");

	Progress progress = progress::silent();
	(void)manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(read_text(fs::join(tmem, mods_folder, "Fierce Deity (Mod Manager)", "romfs", "Model", "Armor.zs")) == "armor");
	assert(read_text(fs::join(tmem, mods_folder, "Fierce Deity (2)", "romfs", "Model", "Sword.zs")) == "sword");
	assert(!fs::exists(fs::join(tmem, mods_folder, "Fierce Deity", "romfs", "Model", "Armor.zs")));

	// switched off: its folder goes, the player's stays
	manager.set_mod_enabled("fierce-11111111", false)!!;
	manager.set_mod_enabled("fierce-22222222", false)!!;
	(void)manager.deploy_merged_mod_assets(mods_folder, {}, null, &progress)!!;
	assert(!fs::exists(fs::join(tmem, mods_folder, "Fierce Deity (Mod Manager)")));
	assert(!fs::exists(fs::join(tmem, mods_folder, "Fierce Deity (2)")));
	assert(read_text(own_file) == "mine");
	(void)fs::delete_tree(root);
}

<*
 Not in the Zig reference (0.9.0's safe remove): removing a mod cleans the game's mods folder before the mod is deleted.
 The other mod's version of the file they shared comes back (unmerged, in its own folder), the merged folder leaves a
 Longshot Nightly profile's mod list, and a remove that can't clean up (other mods' unresolved conflict) removes
 nothing: the mod stays installed, switched on and in the game.
*>
fn void removing_a_mod_safely_puts_back_what_it_replaced_or_removes_nothing() @test => @pool()
{
	String root = make_scratch_folder("safe_remove");
	String game_romfs = fs::join(tmem, root, "game", "romfs");
	make_test_game(game_romfs, { { "Data/Table.bin", "................................" } });
	String profile = fs::join(tmem, root, "data", "profiles", "p-12345678");
	String mods_folder = fs::join(tmem, profile, "mods");
	fs::make_path(mods_folder)!!;
	write_file(fs::join(tmem, profile, "profile.json"), "{\"name\":\"Default\"}");
	EnvironmentVariables variables;
	variables.init(tmem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = fs::join(tmem, root, "app") };

	Progress progress = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, game_romfs, &progress)!!;
	defer base.free();
	ModManager manager = manager::load(mem, environment.app_dir);
	defer manager.free();
	install_test_mod(&manager, "tweak-a-11111111", 2, { { "Data/Table.bin", "..........AAAA.................." } });
	install_test_mod(&manager, "tweak-b-22222222", 1, { { "Data/Table.bin", "BBBB............................" } });
	manager.evaluate_all_mod_diffs(base, &progress)!!;
	DeployReport merged = manager.deploy_merged_mod_assets(mods_folder, {}, base, &progress)!!;
	assert(merged.files_merged == 1);
	(void)manager::write_longshot_mod_manifests(mem, &environment, mods_folder, manager.deployed_folder_names(tmem))!!;
	String merged_file = fs::join(tmem, mods_folder, manager::MERGED_DEPLOYED_FOLDER, "romfs", "Data", "Table.bin");
	assert(read_text(merged_file) == "BBBB......AAAA..................");
	assert(read_text(fs::join(tmem, profile, "profile.json")).contains(manager::MERGED_DEPLOYED_FOLDER));

	manager.remove_mod_safely("tweak-a-11111111", mods_folder, {}, base, &progress)!!;
	// the other mod's own version is back, in its own folder; the merge and the removed mod are gone
	assert(read_text(fs::join(tmem, mods_folder, "tweak-b-22222222", "romfs", "Data", "Table.bin")) == "BBBB............................");
	assert(!fs::exists(fs::join(tmem, mods_folder, manager::MERGED_DEPLOYED_FOLDER)));
	assert(!fs::exists(fs::join(tmem, mods_folder, "tweak-a-11111111")));
	assert(!fs::exists(fs::join(tmem, environment.app_dir, "mods", "backups", "tweak-a-11111111")));
	assert(manager.find_mod("tweak-a-11111111") == null);
	// the merged folder left Longshot's list
	assert(!read_text(fs::join(tmem, profile, "profile.json")).contains(manager::MERGED_DEPLOYED_FOLDER));

	// two other mods in a conflict nobody settled: the deploy can't run, so nothing is removed
	install_test_mod(&manager, "red-tunic-33333333", 4, { { "Model/Tunic.txt", "red" } });
	install_test_mod(&manager, "blue-tunic-44444444", 3, { { "Model/Tunic.txt", "blue" } });
	assert(@catch(manager.remove_mod_safely("tweak-b-22222222", mods_folder, {}, base, &progress)) == manager::UNRESOLVED_MOD_CONFLICTS);
	assert(progress.failure_message().contains("Nothing was removed"));
	ModManifest* kept = manager.find_mod("tweak-b-22222222");
	assert(kept != null && kept.state == ENABLED);
	assert(fs::exists(fs::join(tmem, environment.app_dir, "mods", "backups", "tweak-b-22222222")));
	assert(read_text(fs::join(tmem, mods_folder, "tweak-b-22222222", "romfs", "Data", "Table.bin")) == "BBBB............................");
	(void)fs::delete_tree(root);
}
