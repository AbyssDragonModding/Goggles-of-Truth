// Tests for goggles::core::mod_manager::archive (src/core/mod_manager/archive.c3): the Zig reference's
// src/core/mod_manager/archive.zig tests (release 0.8.9), same cases and expectations, plus .zip round trips in a
// fresh folder under the system's temporary folder (never the repo).
module goggles::tests::core::mod_manager::archive;
import goggles::core::mod_manager::archive;
import goggles::core::fs;
import std::io, std::time, std::atomic::types;

fn bool game_has_folder(void* context, String name) @local
{
	return mem::equals(name, "Model") || mem::equals(name, "Pack");
}

fn void hsml_switch_build_goes_to_the_emulator_its_modules_folders_only() @test
{
	String[] hsml_switch = { "HSML/exefs/subsdk3", "LICENSE", "README.txt" };
	HsmlLayout layout = archive::find_hsml_layout(hsml_switch)!!;
	assert(layout.target == SWITCH_EMULATOR);
	assert(mem::equals(layout.prefix, ""));
	String[] camera = { "README.txt", "OoT-Mods/presets/Immersive WiP.txt", "immersive-camera/exefs/subsdk6", "immersive-camera/head-patch/hide_head.py" };
	HsmlLayout camera_layout = archive::find_hsml_layout(camera)!!;
	String[] folders = archive::switch_module_folders(mem, camera_layout, camera);
	defer alloc::free(mem, folders.ptr);
	assert(folders.len == 1);
	assert(archive::is_hsml_port_file(camera_layout, "immersive-camera/head-patch/hide_head.py", folders));
	assert(!archive::is_hsml_port_file(camera_layout, "OoT-Mods/presets/Immersive WiP.txt", folders));
	assert(!archive::is_hsml_port_file(camera_layout, "README.txt", folders));
	assert(archive::is_switch_module_path("HSML/exefs/subsdk3"));
	assert(!archive::is_switch_module_path("mods/Camera/hsml/camera.dll"));
	// a PC and a Switch build in one archive: the player chooses
	String[] both = { "pc/mfplat.dll", "pc/hsml/hsml.dll", "switch/HSML/exefs/subsdk3" };
	assert(@catch(archive::find_hsml_layout(both)) == archive::SEVERAL_MOD_VARIANTS);
}

fn void hsml_packages_are_told_apart_from_game_file_mods() @test
{
	String[] loader = { "mfplat.dll", "bin/mfplat.dll", "hsml/hsml.dll", "hsml/hsml-ui.dll", "README.txt" };
	HsmlLayout loader_layout = archive::find_hsml_layout(loader)!!;
	assert(mem::equals(loader_layout.prefix, ""));
	assert(mem::equals(loader_layout.destination_prefix, ""));
	assert(archive::is_hsml_port_file(loader_layout, "bin/mfplat.dll", {}));
	assert(archive::is_hsml_port_file(loader_layout, "mfplat.dll", {}));
	assert(!archive::is_hsml_port_file(loader_layout, "README.txt", {}));

	String[] mod = { "Camera v1/mods/Immersive Camera/hsml/immersive-camera.dll", "Camera v1/mods/Immersive Camera/mod.txt", "Camera v1/readme.md" };
	HsmlLayout mod_layout = archive::find_hsml_layout(mod)!!;
	assert(mem::equals(mod_layout.prefix, "Camera v1/"));
	assert(archive::is_hsml_port_file(mod_layout, "mods/Immersive Camera/mod.txt", {}));
	assert(!archive::is_hsml_port_file(mod_layout, "readme.md", {}));

	String[] lone = { "Ragdoll Button/hsml/ragdoll.dll", "Ragdoll Button/mod.txt", "Ragdoll Button/banner.png", "info.txt" };
	HsmlLayout lone_layout = archive::find_hsml_layout(lone)!!;
	assert(mem::equals(lone_layout.prefix, ""));
	assert(mem::equals(lone_layout.destination_prefix, "mods/"));
	assert(archive::is_hsml_port_file(lone_layout, "Ragdoll Button/banner.png", {}));
	assert(!archive::is_hsml_port_file(lone_layout, "info.txt", {}));

	String[] romfs_mod = { "Linkle/romfs/Model/Link.bfres.zs", "Linkle/hsml.txt" };
	assert(@catch(archive::find_hsml_layout(romfs_mod)) == archive::NOT_AN_HSML_PACKAGE);
	// the Switch build of HSML (an exefs module for emulators) goes to the emulator, not the port
	String[] switch_build = { "HSML/exefs/subsdk3", "HSML/exefs/main.npdm" };
	assert(archive::find_hsml_layout(switch_build)!!.target == SWITCH_EMULATOR);

	String[] two_builds = { "windows/mfplat.dll", "windows/hsml/hsml.dll", "linux/hsml/libhsml.so" };
	assert(@catch(archive::find_hsml_layout(two_builds)) == archive::SEVERAL_MOD_VARIANTS);
}

fn void the_romfs_is_found_however_the_archive_was_packed() @test
{
	String[] nested = { "Linkle/readme.txt", "Linkle/romfs/Model/Link.bfres.zs", "Linkle/romfs/Mals/USen.sarc.zs" };
	assert(mem::equals(archive::find_mod_romfs_root(nested, null, &game_has_folder)!!.prefix, "Linkle/romfs/"));
	String[] top = { "ROMFS/Model/Link.bfres.zs" };
	assert(mem::equals(archive::find_mod_romfs_root(top, null, &game_has_folder)!!.prefix, "ROMFS/"));
	String[] bare = { "Model/Link.bfres.zs", "info.txt" };
	assert(mem::equals(archive::find_mod_romfs_root(bare, null, &game_has_folder)!!.prefix, ""));
	String[] bare_in_folder = { "HD Link/Model/Link.bfres.zs", "HD Link/info.txt" };
	assert(mem::equals(archive::find_mod_romfs_root(bare_in_folder, null, &game_has_folder)!!.prefix, "HD Link/"));
	String[] variants = { "Option A/romfs/Model/a.zs", "Option B/romfs/Model/a.zs" };
	assert(@catch(archive::find_mod_romfs_root(variants, null, &game_has_folder)) == archive::SEVERAL_MOD_VARIANTS);
	String[] nothing = { "readme.txt", "pictures/shot.png" };
	assert(@catch(archive::find_mod_romfs_root(nothing, null, &game_has_folder)) == archive::NO_ROMFS_IN_ARCHIVE);
}

fn void a_chosen_file_goes_where_its_romfs_folder_or_the_games_folder_says() @test
{
	assert(mem::equals(archive::romfs_path_of_archive_name("Fierce Deity/romfs/Model/Link.bfres.zs", null, &game_has_folder)!!, "Model/Link.bfres.zs"));
	assert(mem::equals(archive::romfs_path_of_archive_name("Option A/Model/Link.bfres.zs", null, &game_has_folder)!!, "Model/Link.bfres.zs"));
	assert(@catch(archive::romfs_path_of_archive_name("Fierce Deity/readme.txt", null, &game_has_folder)) == archive::NOT_A_GAME_FILE);
	assert(@catch(archive::romfs_path_of_archive_name("Mod/romfs/", null, &game_has_folder)) == archive::NOT_A_GAME_FILE);
}

fn void names_that_would_leave_the_mods_folder_are_refused() @test
{
	assert(archive::is_safe_archive_path("Mod/romfs/Model/a.zs"));
	assert(!archive::is_safe_archive_path("../evil.dll"));
	assert(!archive::is_safe_archive_path("Mod/../../evil.dll"));
	assert(!archive::is_safe_archive_path("/etc/passwd"));
	assert(!archive::is_safe_archive_path("C:/Windows/evil.dll"));
	assert(!archive::is_safe_archive_path("Mod//a"));
}

// ------------------------------------------------------------------------------------- not in the Zig tests

fn void archive_formats_come_from_the_extension() @test
{
	assert(archive::archive_format_of_path("C:/mods/Linkle.ZIP")!! == ZIP);
	assert(archive::archive_format_of_path("mods/Linkle.v2.rar")!! == RAR);
	assert(@catch(archive::archive_format_of_path("Linkle.7z")) == archive::UNSUPPORTED_ARCHIVE);
	// a hidden file named ".zip" has no extension (Zig's std.fs.path.extension)
	assert(@catch(archive::archive_format_of_path("mods/.zip")) == archive::UNSUPPORTED_ARCHIVE);
}

<*
 A zip written by Python's zipfile: Mod/readme.txt (stored), the folder Mod/romfs/, Mod/romfs/Model/a.zs (deflate,
 "hello hello hello hello hello") and Mod/romfs/b.txt (stored, "stored!").
*>
const char[] MOD_ZIP @local = x"504b03041400000000000060815de178727b07000000070000000e0000004d6f642f726561646d652e74787472656164206d65504b03041400000000000060815d0000000000000000000000000a0000004d6f642f726f6d66732f504b03041400000008000060815df6d253380b0000001d000000140000004d6f642f726f6d66732f4d6f64656c2f612e7a73cb48cdc9c957c8c04e0200504b03041400000000000060815da265ef0907000000070000000f0000004d6f642f726f6d66732f622e74787473746f72656421504b010214001400000000000060815de178727b07000000070000000e00000000000000000000008001000000004d6f642f726561646d652e747874504b010214001400000000000060815d0000000000000000000000000a00000000000000000000008001330000004d6f642f726f6d66732f504b010214001400000008000060815df6d253380b0000001d00000014000000000000000000000080015b0000004d6f642f726f6d66732f4d6f64656c2f612e7a73504b010214001400000000000060815da265ef0907000000070000000f00000000000000000000008001980000004d6f642f726f6d66732f622e747874504b05060000000004000400f3000000cc0000000000";
<* Mod/romfs/a.zs, then ../evil.dll. *>
const char[] EVIL_ZIP @local = x"504b03041400000000000060815d43beb7e801000000010000000e0000004d6f642f726f6d66732f612e7a7361504b03041400000000000060815d8316dc8c01000000010000000b0000002e2e2f6576696c2e646c6c78504b010214001400000000000060815d43beb7e801000000010000000e00000000000000000000008001000000004d6f642f726f6d66732f612e7a73504b010214001400000000000060815d8316dc8c01000000010000000b000000000000000000000080012d0000002e2e2f6576696c2e646c6c504b0506000000000200020075000000570000000000";

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_archive_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return folder;
}

fn void a_zip_is_listed_and_its_romfs_unpacked() @test => @pool()
{
	String folder = make_scratch_folder("unpack");
	defer (void)fs::delete_tree(folder);
	String zip_path = fs::join(tmem, folder, "Linkle.zip");
	fs::write_all(zip_path, MOD_ZIP)!!;

	ArchiveFile[] files = archive::list_zip_files(mem, zip_path)!!;
	defer archive::free_archive_files(mem, files);
	// the folder entry is left out
	assert(files.len == 3);
	assert(mem::equals(files[0].name, "Mod/readme.txt"));
	assert(mem::equals(files[1].name, "Mod/romfs/Model/a.zs"));
	assert(files[1].entry.compression_method == 8);
	assert(files[1].entry.uncompressed_size == 29);
	assert(mem::equals(files[2].name, "Mod/romfs/b.txt"));

	String[] names = { files[0].name, files[1].name, files[2].name };
	RomfsRoot romfs_root = archive::find_mod_romfs_root(names, null, &game_has_folder)!!;
	assert(mem::equals(romfs_root.prefix, "Mod/romfs/"));
	String destination = fs::join(tmem, folder, "backup", "romfs");
	ExtractionSummary summary = archive::extract_zip_files_under(mem, zip_path, files, romfs_root, destination)!!;
	defer summary.free(mem);
	assert(summary.relative_paths.len == 2);
	assert(mem::equals(summary.relative_paths[0], "Model/a.zs"));
	assert(mem::equals(summary.relative_paths[1], "b.txt"));
	assert(summary.total_bytes == 29 + 7);
	assert(mem::equals((String)fs::read_all(tmem, fs::join(tmem, destination, "Model", "a.zs"))!!, "hello hello hello hello hello"));
	assert(mem::equals((String)fs::read_all(tmem, fs::join(tmem, destination, "b.txt"))!!, "stored!"));
	assert(!fs::exists(fs::join(tmem, destination, "readme.txt")));
}

fn void unsafe_damaged_and_missing_archives_are_refused() @test => @pool()
{
	String folder = make_scratch_folder("refused");
	defer (void)fs::delete_tree(folder);
	String evil_path = fs::join(tmem, folder, "evil.zip");
	fs::write_all(evil_path, EVIL_ZIP)!!;
	assert(@catch(archive::list_zip_files(mem, evil_path)) == archive::UNSAFE_ARCHIVE_PATH);

	String cut_path = fs::join(tmem, folder, "cut.zip");
	fs::write_all(cut_path, MOD_ZIP[:MOD_ZIP.len - 5])!!;
	assert(@catch(archive::list_zip_files(mem, cut_path)) == archive::ARCHIVE_DAMAGED);

	assert(@catch(archive::list_zip_files(mem, fs::join(tmem, folder, "missing.zip"))) == fs::NOT_FOUND);

	// a damaged deflate stream: listed fine, refused when unpacked
	char[] damaged = mem::temp_array(char, MOD_ZIP.len);
	damaged[..] = MOD_ZIP[..];
	// the deflate data of Mod/romfs/Model/a.zs starts at 0x5B + 30 + 20
	damaged[0x5B + 30 + 20] = 0xFF;
	String damaged_path = fs::join(tmem, folder, "damaged.zip");
	fs::write_all(damaged_path, damaged)!!;
	ArchiveFile[] files = archive::list_zip_files(mem, damaged_path)!!;
	defer archive::free_archive_files(mem, files);
	assert(@catch(archive::extract_zip_files_under(mem, damaged_path, files, { .prefix = "Mod/romfs/Model/" },
		fs::join(tmem, folder, "out"))) == archive::ARCHIVE_DAMAGED);
}

struct CountingJobs @local
{
	Atomic{usz} next_job;
	Atomic{usz} done_count;
	usz job_count;
}

fn void take_counting_jobs(void* context) @local
{
	CountingJobs* jobs = context;
	while (jobs.next_job.add(1) < jobs.job_count) jobs.done_count.add(1);
}

fn void every_job_runs_once_on_the_worker_threads() @test
{
	foreach (job_count : (usz[]){ 0, 1, 7, 1000 })
	{
		CountingJobs jobs = { .job_count = job_count };
		archive::run_on_worker_threads(mem, &jobs, &take_counting_jobs, job_count);
		assert(jobs.done_count.load() == job_count);
	}
}
