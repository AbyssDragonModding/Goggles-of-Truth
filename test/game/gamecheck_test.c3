// Tests for goggles::game::gamecheck (src/game/gamecheck.c3).
//
// The Zig module has no tests of its own. These check the C3 module against what a throwaway program built from the
// frozen src/game/gamecheck.zig (release 0.8.9) printed for the same inputs: game folders and small .nup packages
// built here (in a fresh folder under the system's temporary folder, never the repo), some of them damaged, and the
// real game package and extracted game, which are skipped when missing, so the suite runs on any computer.
module goggles::tests::game::gamecheck;
import goggles::game::gamecheck;
import goggles::game::gamefiles;
import goggles::formats::nup;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;
import std::io, std::time;

const String GAME_PACKAGE = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String GAME_FOLDER = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted";

const String SUPPORTED_SHA256 = "7db9ddfda088c22d219ef13496decd7077c68cd67d4b37f53f4ac46a082768f2";
const String UNSUPPORTED_MESSAGE_START = "Sorry, this game version isn't supported. It may be outdated, or newer than this release "
	"of the randomizer. Please update the game and the randomizer to their latest versions.\n(SHA-256 of exefs/main: ";
const String EXEFS_ADVICE = ". Extract the exefs from your game the same way as the romfs and keep both side by side "
	"(<game>/romfs and <game>/exefs), or choose the game's .nup file.";

// SHA-256s of the fake exefs/main files below, as the Zig program printed them
const String FAKE_CODE_SHA256 = "d1336294eeef3ae8da861a4a654c40e77cd082edf2aa34f2e9d5c3421e8f3599";
const String INNER_CODE_SHA256 = "f1596efcfce5bc9e98bacba5cd62805130a753dad459cf9cdc61019459a81c8c";
const String NUP_CODE_SHA256 = "7ced746503adb0b9edc8d532fd153c36ef66b2cc6cb80571aed0497d09edd463";

// ---------------------------------------------------------------------------------------------------------- helpers

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_gamecheck_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return folder;
}

fn void write_test_file(String folder, String rel, String text) @local
{
	String path = fs::join(tmem, folder, rel);
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, text)!!;
}

<* An extracted romfs at `folder`/`rel` (just what gamefiles needs to take it for one). *>
fn void write_test_romfs(String folder, String rel) @local
{
	String romfs = fs::join(tmem, folder, rel);
	write_test_file(romfs, "Pack/ZsDic.pack.zs", "dictionary");
	fs::make_path(fs::join(tmem, romfs, "Banc"))!!;
}

<* A main.npdm: a header, then an ACI0 section with `program_id` at +0x10, then `padding` zero bytes. *>
fn String npdm_with(ulong program_id, sz padding = 0x20) @local
{
	bytes::Buffer npdm;
	npdm.init(tmem);
	npdm.append("META");
	npdm.append_zeros(0x40);
	npdm.append("ACI0");
	npdm.append_zeros(0xC);
	npdm.append_u64(program_id);
	npdm.append_zeros(padding);
	return (String)npdm.bytes();
}

<* The path as `check` shows it (its own path cleaning). *>
fn String shown(String folder, String rel = "") @local
{
	return gamefiles::clean_path(tmem, rel.len > 0 ? fs::join(tmem, folder, rel) : folder);
}

<* Checks with the heap allocator (so `GameCheck.free` runs) and returns a scratch copy. *>
fn GameCheck check_copy(String exefs_choice, String romfs_choice) @local
{
	GameCheck result = gamecheck::check(mem, exefs_choice, romfs_choice)!!;
	GameCheck copy = result;
	copy.message = result.message.tcopy();
	copy.source = result.source.tcopy();
	copy.sha256 = result.sha256.tcopy();
	result.free(mem);
	assert(result.message.len == 0 && result.source.len == 0);
	return copy;
}

fn void assert_missing(GameCheck result, String message, String source) @local
{
	assert(!result.ok && result.status == MISSING);
	assert(result.message == message, "message: %s", result.message);
	assert(result.source == source, "source: %s", result.source);
	assert(result.sha256 == "" && result.version == "");
}

fn void assert_unsupported(GameCheck result, String sha256_hex, String source) @local
{
	assert(!result.ok && result.status == UNSUPPORTED);
	assert(result.message == string::tformat("%s%s)", UNSUPPORTED_MESSAGE_START, sha256_hex), "message: %s", result.message);
	assert(result.source == source, "source: %s", result.source);
	assert(result.sha256 == sha256_hex && result.version == "");
}

fn void assert_wrong_game(GameCheck result, String shown_title_id, String source) @local
{
	assert(!result.ok && result.status == WRONG_GAME);
	assert(result.message == string::tformat("This game is a different title (title ID %s, expected 0400486024DEC000).", shown_title_id),
		"message: %s", result.message);
	assert(result.source == source, "source: %s", result.source);
	assert(result.sha256 == "" && result.version == "");
}

fn void assert_supported(GameCheck result, String source) @local
{
	assert(result.ok && result.status == OK);
	assert(result.message == "Supported game version (v1.1.1).");
	assert(result.source == source, "source: %s", result.source);
	assert(result.sha256 == SUPPORTED_SHA256 && result.version == "v1.1.1");
}

// --------------------------------------------------------------------------------------------------- the constants

fn void the_supported_game_and_version_are_zigs() @test
{
	assert(gamecheck::TITLE_ID == "0400486024dec000");
	assert(gamecheck::KNOWN_VERSIONS.len == 1);
	assert(gamecheck::KNOWN_VERSIONS[0].sha256 == SUPPORTED_SHA256 && gamecheck::KNOWN_VERSIONS[0].name == "v1.1.1");
}

// ------------------------------------------------------------------------------------------------- game folders

fn void nothing_chosen_asks_for_the_exefs() @test => @pool()
{
	String expected = string::tformat("exefs folder not found in the romfs folder's parent%s", EXEFS_ADVICE);
	assert_missing(check_copy("", ""), expected, "");
	assert_missing(check_copy("", " "), expected, "");
	assert(@catch(gamecheck::default_exefs(tmem, "")) == gamecheck::EXEFS_NOT_FOUND);

	// a result in scratch memory outlives the check's own scratch
	GameCheck scratch_result = gamecheck::check(tmem, "", "")!!;
	char[] later_scratch = mem::temp_array(char, 4096);
	later_scratch[..] = 0x55;
	assert(scratch_result.message == expected && later_scratch.len == 4096);
}

fn void a_romfs_without_an_exefs_is_explained() @test => @pool()
{
	String folder = make_scratch_folder("no_exefs");
	defer (void)fs::delete_tree(folder);
	write_test_romfs(folder, "plain/romfs");
	fs::make_path(fs::join(tmem, folder, "notromfs"))!!;
	write_test_file(folder, "notnup.bin", "not a package");

	String expected = string::tformat("exefs folder not found in %s%s", shown(folder, "plain"), EXEFS_ADVICE);
	// the romfs, the game folder or a folder inside the romfs all lead to the same romfs
	assert_missing(check_copy("", fs::join(tmem, folder, "plain/romfs")), expected, "");
	assert_missing(check_copy("", fs::join(tmem, folder, "plain")), expected, "");
	assert_missing(check_copy("", fs::join(tmem, folder, "plain/romfs/Banc")), expected, "");
	assert(@catch(gamecheck::default_exefs(tmem, fs::join(tmem, folder, "plain/romfs"))) == gamecheck::EXEFS_NOT_FOUND);

	foreach (rel : (String[]){ "notromfs", "nowhere", "notnup.bin" })
	{
		assert_missing(check_copy("", fs::join(tmem, folder, rel)), string::tformat("%s is not the game's romfs folder (it holds "
			"Banc, Event, Pack, RSDB...). Choose the romfs folder or the game's .nup file.", shown(folder, rel)), "");
		assert(@catch(gamecheck::default_exefs(tmem, fs::join(tmem, folder, rel))) == gamecheck::EXEFS_NOT_FOUND);
	}
}

fn void an_exefs_without_main_is_explained() @test => @pool()
{
	String folder = make_scratch_folder("no_main");
	defer (void)fs::delete_tree(folder);
	write_test_romfs(folder, "emptyexefs/romfs");
	fs::make_path(fs::join(tmem, folder, "emptyexefs/exefs"))!!;
	write_test_romfs(folder, "mainisdir/romfs");
	fs::make_path(fs::join(tmem, folder, "mainisdir/exefs/main"))!!;
	write_test_romfs(folder, "nonpdm/romfs");
	write_test_file(folder, "nonpdm/exefs/main", "fake code");

	foreach (rel : (String[]){ "emptyexefs/exefs", "mainisdir/exefs" })
	{
		String game = fs::dirname(fs::join(tmem, folder, rel));
		String exefs = shown(folder, rel);
		assert_missing(check_copy("", fs::join(tmem, game, "romfs")),
			string::tformat("No 'main' file in %s. Choose the game's extracted exefs folder.", exefs), exefs);
	}
	assert(gamecheck::default_exefs(tmem, fs::join(tmem, folder, "emptyexefs"))!! == shown(folder, "emptyexefs/exefs"));

	// a chosen exefs wins over the one next to the romfs, even when it is wrong
	foreach (rel : (String[]){ "nowhere", "nonpdm/exefs/main" })
	{
		String exefs = shown(folder, rel);
		assert_missing(check_copy(fs::join(tmem, folder, rel), fs::join(tmem, folder, "nonpdm/romfs")),
			string::tformat("No 'main' file in %s. Choose the game's extracted exefs folder.", exefs), exefs);
	}
}

fn void an_unknown_main_is_unsupported() @test => @pool()
{
	String folder = make_scratch_folder("unsupported");
	defer (void)fs::delete_tree(folder);
	write_test_romfs(folder, "nonpdm/romfs");
	write_test_file(folder, "nonpdm/exefs/main", "fake code");
	write_test_romfs(folder, "righttitle/romfs");
	write_test_file(folder, "righttitle/exefs/main", "fake code");
	write_test_file(folder, "righttitle/exefs/main.npdm", npdm_with(0x0400486024dec000));
	// an ACI0 too close to the end has no readable title ID: it isn't checked
	write_test_romfs(folder, "shortnpdm/romfs");
	write_test_file(folder, "shortnpdm/exefs/main", "fake code");
	write_test_file(folder, "shortnpdm/exefs/main.npdm", "xxACI0" "0123456789abcdef01");

	String exefs = shown(folder, "nonpdm/exefs");
	assert_unsupported(check_copy("", fs::join(tmem, folder, "nonpdm/romfs")), FAKE_CODE_SHA256, exefs);
	assert_unsupported(check_copy("", fs::join(tmem, folder, "nonpdm")), FAKE_CODE_SHA256, exefs);
	// a typed path is cleaned: quotes and a trailing separator go
	assert_unsupported(check_copy(string::tformat("\"%s/\"", fs::join(tmem, folder, "nonpdm/exefs")), ""), FAKE_CODE_SHA256, exefs);
	assert_unsupported(check_copy("", fs::join(tmem, folder, "righttitle/romfs")), FAKE_CODE_SHA256, shown(folder, "righttitle/exefs"));
	assert_unsupported(check_copy("", fs::join(tmem, folder, "shortnpdm/romfs")), FAKE_CODE_SHA256, shown(folder, "shortnpdm/exefs"));
}

fn void another_title_is_the_wrong_game() @test => @pool()
{
	String folder = make_scratch_folder("wrong_title");
	defer (void)fs::delete_tree(folder);
	write_test_romfs(folder, "wrongtitle/romfs");
	write_test_file(folder, "wrongtitle/exefs/main", "fake code");
	write_test_file(folder, "wrongtitle/exefs/main.npdm", npdm_with(0x0100_0000_0000_1000));
	// the first ACI0 is the one read
	write_test_romfs(folder, "twoaci/romfs");
	write_test_file(folder, "twoaci/exefs/main", "x");
	write_test_file(folder, "twoaci/exefs/main.npdm",
		string::tformat("%s%s", npdm_with(0xFFFF_FFFF_FFFF_FFFF, 0), npdm_with(0x0400486024dec000)));

	assert_wrong_game(check_copy("", fs::join(tmem, folder, "wrongtitle/romfs")), "0100000000001000", shown(folder, "wrongtitle/exefs"));
	assert_wrong_game(check_copy("", fs::join(tmem, folder, "twoaci/romfs")), "FFFFFFFFFFFFFFFF", shown(folder, "twoaci/exefs"));
}

fn void an_exefs_inside_the_romfs_is_found() @test => @pool()
{
	String folder = make_scratch_folder("inner");
	defer (void)fs::delete_tree(folder);
	write_test_romfs(folder, "inner/romfs");
	write_test_file(folder, "inner/romfs/exefs/main", "inner code");
	write_test_romfs(folder, "innerdir/romfs");
	fs::make_path(fs::join(tmem, folder, "innerdir/romfs/exefs"))!!;
	// an exefs holding main wins over an empty one next to the romfs
	write_test_romfs(folder, "innerboth/romfs");
	fs::make_path(fs::join(tmem, folder, "innerboth/exefs"))!!;
	write_test_file(folder, "innerboth/romfs/exefs/main", "inner code");

	assert_unsupported(check_copy("", fs::join(tmem, folder, "inner/romfs")), INNER_CODE_SHA256, shown(folder, "inner/romfs/exefs"));
	String inner_folder_exefs = shown(folder, "innerdir/romfs/exefs");
	assert_missing(check_copy("", fs::join(tmem, folder, "innerdir/romfs")),
		string::tformat("No 'main' file in %s. Choose the game's extracted exefs folder.", inner_folder_exefs), inner_folder_exefs);
	assert_unsupported(check_copy("", fs::join(tmem, folder, "innerboth/romfs")), INNER_CODE_SHA256, shown(folder, "innerboth/romfs/exefs"));

	assert(gamecheck::default_exefs(tmem, fs::join(tmem, folder, "inner/romfs"))!! == shown(folder, "inner/romfs/exefs"));
	assert(gamecheck::default_exefs(tmem, fs::join(tmem, folder, "innerdir/romfs"))!! == inner_folder_exefs);
	assert(gamecheck::default_exefs(tmem, fs::join(tmem, folder, "innerboth"))!! == shown(folder, "innerboth/romfs/exefs"));
}

// ------------------------------------------------------------------------------------------- packages built here

<* A folder of a test package: its name and the node ids of its children (folders first in id order, then files). *>
struct TestFolder @local
{
	String name;
	uint[] children;
}

<* A file of a test package (stored raw). *>
struct TestFile @local
{
	String name;
	String data;
}

<* A package record of a test package. *>
struct TestPackageRecord @local
{
	ulong title_id;
	nup::Kind kind;
	uint version;
	char flags;
	uint root_dir;
	uint exefs_dir;
	uint romfs_dir;
}

<*
 A .nup with the given packages, folders and files (node id = folder index, or folder count + file index), every
 file stored raw. `corrupt_hash_of` stores a wrong SHA-256 for that file index (-1: none). Belongs to `mem`.
*>
fn char[] build_package(TestPackageRecord[] packages, TestFolder[] folders, TestFile[] files, sz corrupt_hash_of = -1) @local
{
	DString pool;
	pool.tinit();
	uint[2][] folder_names = mem::temp_array(uint[2], folders.len);
	uint[2][] file_names = mem::temp_array(uint[2], files.len);
	foreach (index, folder : folders)
	{
		folder_names[index] = { (uint)pool.len(), (uint)folder.name.len };
		pool.append(folder.name);
	}
	foreach (index, file : files)
	{
		file_names[index] = { (uint)pool.len(), (uint)file.name.len };
		pool.append(file.name);
	}

	bytes::Buffer toc;
	toc.init(mem);
	defer toc.free();
	toc.append("TOC\x01");
	toc.append_u32((uint)packages.len);
	toc.append_u64((ulong)folders.len);
	toc.append_u64((ulong)files.len);
	sz pool_offset_field = toc.reserve(8);
	toc.append_u64((ulong)pool.len());
	toc.append_zeros(nup::TOC_HEADER_SIZE - toc.len());
	foreach (package : packages)
	{
		toc.append_u64(package.title_id);
		toc.append_u32(package.root_dir);
		toc.append_u32(package.exefs_dir);
		toc.append_u32(package.romfs_dir);
		toc.append_u32(package.version);
		toc.append_byte((char)package.kind.ordinal);
		toc.append_byte(package.flags);
		toc.append_zeros(nup::PACKAGE_RECORD_SIZE - 0x1A);
	}
	uint first_child = 0;
	foreach (index, folder : folders)
	{
		toc.append_u32(folder_names[index][0]);
		toc.append_u32(folder_names[index][1]);
		toc.append_u32(first_child);
		toc.append_u32((uint)folder.children.len);
		toc.append_zeros(8);
		first_child += (uint)folder.children.len;
	}
	sz[] extent_offset_fields = mem::temp_array(sz, files.len);
	foreach (index, file : files)
	{
		toc.append_u32(file_names[index][0]);
		toc.append_u32(file_names[index][1]);
		toc.append_u64((ulong)file.data.len);
		extent_offset_fields[index] = toc.reserve(8);
		toc.append_u64((ulong)file.data.len);
		char[32] digest = hash::sha256_digest(file.data);
		if (index == corrupt_hash_of) digest[0] ^= 1;
		toc.append(&digest);
		toc.append_byte((char)nup::Codec.RAW.ordinal);
		toc.append_zeros(nup::FILE_RECORD_SIZE - 0x41);
	}
	foreach (folder : folders) foreach (child : folder.children) toc.append_u32(child);
	toc.put_u64(pool_offset_field, (ulong)toc.len());
	toc.append(pool.str_view());

	ulong blob_offset = (ulong)bytes::align_up(nup::HEADER_SIZE + toc.len(), (sz)nup::EXTENT_ALIGN);
	ulong next_extent = blob_offset;
	foreach (index, file : files)
	{
		if (file.data.len == 0) continue;
		toc.put_u64(extent_offset_fields[index], next_extent);
		next_extent = (ulong)bytes::align_up((sz)(next_extent + file.data.len), (sz)nup::EXTENT_ALIGN);
	}

	bytes::Buffer package_bytes;
	package_bytes.init(mem);
	defer package_bytes.free();
	package_bytes.append(nup::MAGIC);
	package_bytes.append_u16((ushort)nup::HEADER_SIZE);
	package_bytes.append_u16(1);
	package_bytes.append_u64(nup::HEADER_SIZE);
	package_bytes.append_u64((ulong)toc.len());
	char[32] toc_digest = hash::sha256_digest(toc.bytes());
	package_bytes.append(&toc_digest);
	package_bytes.append_u64(blob_offset);
	sz file_size_field = package_bytes.reserve(8);
	package_bytes.append_u32((uint)packages.len);
	package_bytes.append_u32(0);
	package_bytes.append_zeros(nup::HEADER_SIZE - package_bytes.len());
	package_bytes.append(toc.bytes());
	foreach (file : files)
	{
		if (file.data.len == 0) continue;
		package_bytes.align_to((sz)nup::EXTENT_ALIGN);
		package_bytes.append(file.data);
	}
	package_bytes.put_u64(file_size_field, (ulong)package_bytes.len());
	return package_bytes.to_owned_slice();
}

const ulong TEST_TITLE_ID = 0x0100_0000_0000_1000;


fn void write_test_package(String folder, String name, TestPackageRecord[] packages, TestFolder[] folders, TestFile[] files, sz corrupt_hash_of = -1) @local
{
	char[] package_bytes = build_package(packages, folders, files, corrupt_hash_of);
	defer alloc::free(mem, package_bytes.ptr);
	fs::write_all(fs::join(tmem, folder, name), package_bytes)!!;
}

fn void packages_are_checked_by_their_own_exefs() @test => @pool()
{
	String folder = make_scratch_folder("packages");
	defer (void)fs::delete_tree(folder);
	write_test_file(folder, "short.nup", "NUP\x01");
	TestPackageRecord base = { .title_id = 0x0400486024dec000, .kind = BASE, .version = 0, .root_dir = 0, .exefs_dir = 1, .romfs_dir = 2 };
	TestFolder[] main_only_tree = { { "", { 1, 2 } }, { "exefs", { 5 } }, { "romfs", { 3, 4, 6 } }, { "Banc", { 7 } }, { "Pack", { 8 } } };
	TestFile[] main_only_files = { { "main", "nup code" }, { "top.txt", "top" }, { "a.txt", "ay" }, { "ZsDic.pack.zs", "dictionary" } };
	write_test_package(folder, "good.nup", { base }, main_only_tree, main_only_files);
	write_test_package(folder, "damaged.nup", { base }, main_only_tree, main_only_files, 0);
	TestFolder[] npdm_tree = { { "", { 1, 2 } }, { "exefs", { 5, 6 } }, { "romfs", { 3, 4, 7 } }, { "Banc", { 8 } }, { "Pack", { 9 } } };
	TestFile[] npdm_files = { { "main", "nup code" }, { "main.npdm", npdm_with(0x0100_0000_0000_1000) }, { "top.txt", "top" }, { "a.txt", "ay" }, { "ZsDic.pack.zs", "dictionary" } };
	write_test_package(folder, "wrongtitle.nup", { base }, npdm_tree, npdm_files);
	write_test_package(folder, "damagednpdm.nup", { base }, npdm_tree, npdm_files, 1);
	TestFile[] npdm_only_files = { { "main.npdm", npdm_with(0x0400486024dec000) }, { "top.txt", "top" }, { "a.txt", "ay" }, { "ZsDic.pack.zs", "dictionary" } };
	write_test_package(folder, "nomain.nup", { base }, main_only_tree, npdm_only_files);
	TestPackageRecord without_exefs = base;
	without_exefs.exefs_dir = nup::NO_DIR;
	TestFolder[] no_exefs_tree = { { "", { 1 } }, { "romfs", { 2, 3, 4 } }, { "Banc", { 5 } }, { "Pack", { 6 } } };
	TestFile[] no_exefs_files = { { "top.txt", "top" }, { "a.txt", "ay" }, { "ZsDic.pack.zs", "dictionary" } };
	write_test_package(folder, "noexefs.nup", { without_exefs }, no_exefs_tree, no_exefs_files);

	String short_package = shown(folder, "short.nup");
	assert_missing(check_copy("", short_package), string::tformat("%s is not a valid .nup: Truncated", short_package), short_package);
	String good = shown(folder, "good.nup");
	assert_unsupported(check_copy("", good), NUP_CODE_SHA256, good);
	// a .nup's own exefs is checked, whatever exefs folder was chosen
	assert_unsupported(check_copy(fs::join(tmem, folder, "nowhere"), good), NUP_CODE_SHA256, good);
	String damaged = shown(folder, "damaged.nup");
	assert_missing(check_copy("", damaged), string::tformat("exefs/main in %s is damaged or unreadable.", damaged), damaged);
	String wrong_title = shown(folder, "wrongtitle.nup");
	assert_wrong_game(check_copy("", wrong_title), "0100000000001000", wrong_title);
	// a damaged main.npdm only means the title ID isn't checked
	String damaged_npdm = shown(folder, "damagednpdm.nup");
	assert_unsupported(check_copy("", damaged_npdm), NUP_CODE_SHA256, damaged_npdm);
	foreach (name : (String[]){ "nomain.nup", "noexefs.nup" })
	{
		String package_path = shown(folder, name);
		assert_missing(check_copy("", package_path), "The .nup has no exefs/main to check the game version with.", package_path);
	}
	// a .nup is no game folder
	assert(@catch(gamecheck::default_exefs(tmem, good)) == gamecheck::EXEFS_NOT_FOUND);
}

// ------------------------------------------------------------------------------------------------- the real game

fn void the_game_package_is_supported() @test => @pool()
{
	if (!fs::is_file(GAME_PACKAGE)) return;
	assert_supported(check_copy("", GAME_PACKAGE), shown(GAME_PACKAGE));
}

fn void the_extracted_game_is_supported() @test => @pool()
{
	if (!fs::is_dir(GAME_FOLDER)) return;
	String exefs = shown(GAME_FOLDER, "exefs");
	assert_supported(check_copy("", fs::join(tmem, GAME_FOLDER, "romfs")), exefs);
	assert_supported(check_copy("", GAME_FOLDER), exefs);
	assert_supported(check_copy("", fs::join(tmem, GAME_FOLDER, "romfs/Banc")), exefs);
	assert_supported(check_copy(fs::join(tmem, GAME_FOLDER, "exefs"), ""), exefs);
	assert(gamecheck::default_exefs(tmem, fs::join(tmem, GAME_FOLDER, "romfs/Banc"))!! == exefs);
}
