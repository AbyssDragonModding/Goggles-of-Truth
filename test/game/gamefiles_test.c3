// Tests for goggles::game::gamefiles (src/game/gamefiles.c3).
//
// The first test is the Zig module's own test. The others check the rest of the module the way the Zig code behaves
// (expected values and messages printed by a throwaway program built from the frozen src/game/gamefiles.zig,
// release 0.8.9): path cleaning, an extracted romfs and small .nup packages built here (written to a fresh folder
// under the system's temporary folder, never the repo), and the real game package and romfs, which are skipped when
// missing, so the suite runs on any computer.
module goggles::tests::game::gamefiles;
import goggles::game::gamefiles;
import goggles::formats::nup;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;
import goggles::core::progress;
import goggles::platform::host;
import std::io, std::time;

const String GAME_PACKAGE = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

fn String hex_of(char[32] digest) @local => ((String)hash::hex_lower(digest)[..]).copy(tmem);

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_gamefiles_test_%s_%d", test_name, (long)time::now()));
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

// ---------------------------------------------------------------------------------------------------- Zig's test

fn void rel_path_is_canonical() @test => @pool()
{
	assert(gamefiles::rel_path(tmem, "\\Pack//./ZsDic.pack.zs") == "Pack/ZsDic.pack.zs");
}

// ------------------------------------------------------------------------------------------------------ path text

fn void rel_path_keeps_parent_steps_and_drops_empty_parts() @test => @pool()
{
	assert(gamefiles::rel_path(tmem, "") == "");
	assert(gamefiles::rel_path(tmem, "././/") == "");
	assert(gamefiles::rel_path(tmem, "a/b/../c") == "a/b/../c");
	assert(gamefiles::rel_path(tmem, "\\\\server\\share\\x") == "server/share/x");
}

<* Each typed path and what the Zig cleanPath / normalizePath made of it on Windows. *>
struct WindowsPathCase @local
{
	String typed;
	String cleaned;
	String normalized;
}

fn void clean_path_and_normalize_path_match_zig_on_windows() @test => @pool()
{
	// why: the drive-letter and separator rules only apply on Windows (host::PATHS_HAVE_DRIVE_PREFIX); decided at
	// compile time, so the other systems don't warn about unreachable cases
	$if host::PATHS_HAVE_DRIVE_PREFIX:
		WindowsPathCase[] cases = {
			{ "\\Pack//./ZsDic.pack.zs", "\\Pack\\ZsDic.pack.zs", "\\Pack\\ZsDic.pack.zs" },
			{ ".", ".", "." },
			{ "/", "\\", "\\" },
			{ "a/b/../c", "a\\c", "a\\c" },
			{ "  \"D:\\Games\\romfs\\\"  ", "D:\\Games\\romfs", "  \"D:\\Games\\romfs\\\"  " },
			{ "file:///D:/My%20Games/romfs", "D:\\My Games\\romfs", "file:\\D:\\My%20Games\\romfs" },
			{ "FILE://host/D:/x%2", "D:\\x%2", "FILE:\\host\\D:\\x%2" },
			{ "file:///home/x%41%+1%-0%-1%_1%zz%4", "\\home\\xA\x01\x00%-1%_1%zz%4", "file:\\home\\x%41%+1%-0%-1%_1%zz%4" },
			{ "\\\\?\\D:\\x\\y\\", "D:\\x\\y", "\\\\?\\D:\\x\\y" },
			{ "//?/D:/x", "D:\\x", "\\\\?\\D:\\x" },
			{ "\\\\server\\share\\x\\..\\..\\..", "\\\\", "\\\\" },
			{ "D:", "D:", "D:" },
			{ "D:x\\..\\..", "D:..", "D:.." },
			{ "C:\\a\\.\\b\\\\", "C:\\a\\b", "C:\\a\\b" },
			{ "../../a", "..\\..\\a", "..\\..\\a" },
			{ "a/../..", "..", ".." },
			{ "'x'", "x", "'x'" },
			{ "\x00 y \x00", "y", "\x00 y \x00" },
			{ "/a/b/../../..", "\\..", "\\.." },
			{ "D:/romfs/Banc/", "D:\\romfs\\Banc", "D:\\romfs\\Banc" },
			{ "file:/x", "file:\\x", "file:\\x" },
			{ "file://", "", "file:" },
			{ "file:///", "\\", "file:" },
			{ " ' \" a \" ' ", "\" a \"", " ' \" a \" ' " },
			{ "a\\.\\..\\..\\b", "..\\b", "..\\b" },
			{ "//", "\\\\", "\\\\" },
			{ "C:/..", "C:\\..", "C:\\.." },
			{ "/..", "\\..", "\\.." },
		};
		foreach (test_case : cases)
		{
			assert(gamefiles::clean_path(tmem, test_case.typed) == test_case.cleaned, "clean_path(%s)", test_case.typed);
			assert(gamefiles::normalize_path(tmem, test_case.typed) == test_case.normalized, "normalize_path(%s)", test_case.typed);
		}
		assert(gamefiles::clean_path(tmem, "") == "");
		assert(gamefiles::clean_path(tmem, " \"\" ") == "");
	$endif
}

// ------------------------------------------------------------------------------------------- an extracted romfs

<* A dump's game folder: <folder>/game/romfs with Pack/ZsDic.pack.zs, Banc/{b.txt,a.txt,Sub/c.txt} and top.txt. *>
fn String make_extracted_game(String folder) @local
{
	String game = fs::join(tmem, folder, "game");
	write_test_file(game, "romfs/Pack/ZsDic.pack.zs", "dictionary");
	write_test_file(game, "romfs/Banc/b.txt", "bee");
	write_test_file(game, "romfs/Banc/a.txt", "ay");
	write_test_file(game, "romfs/Banc/Sub/c.txt", "sea");
	write_test_file(game, "romfs/top.txt", "top");
	return game;
}

fn void find_romfs_takes_the_folder_its_romfs_or_the_romfs_it_is_in() @test => @pool()
{
	String folder = make_scratch_folder("find_romfs");
	defer (void)fs::delete_tree(folder);
	String game = make_extracted_game(folder);
	String romfs = fs::absolute(tmem, fs::join(tmem, game, "romfs"))!!;

	assert(gamefiles::find_romfs(tmem, game)!! == romfs);
	assert(gamefiles::find_romfs(tmem, romfs)!! == romfs);
	assert(gamefiles::find_romfs(tmem, string::tformat(" \"%s\" ", fs::join(tmem, romfs, "Banc", "Sub")))!! == romfs);
	// four steps up at most: romfs/Banc/Sub/x/y is too deep
	String deep = fs::join(tmem, romfs, "Banc", "Sub", "x", "y");
	fs::make_path(deep)!!;
	assert(@catch(gamefiles::find_romfs(tmem, deep)) == gamefiles::NOT_A_GAME);
	assert(@catch(gamefiles::find_romfs(tmem, folder)) == gamefiles::NOT_A_GAME);
	assert(@catch(gamefiles::find_romfs(tmem, fs::join(tmem, folder, "missing"))) == gamefiles::NOT_A_GAME);
	assert(@catch(gamefiles::find_romfs(tmem, "")) == gamefiles::NOT_A_GAME);
}

fn void an_extracted_romfs_reads_like_the_zig_one() @test => @pool()
{
	String folder = make_scratch_folder("folder_game");
	defer (void)fs::delete_tree(folder);
	String game_folder = make_extracted_game(folder);
	Progress quiet = progress::silent();
	GameFiles* game = gamefiles::open(mem, game_folder, &quiet)!!;
	defer game.free();

	assert(game.kind == FOLDER);
	assert(game.romfs == fs::absolute(tmem, fs::join(tmem, game_folder, "romfs"))!!);
	assert(game.exists("Pack\\ZsDic.pack.zs") && game.exists("/Banc/./a.txt") && !game.exists("Banc"));
	assert(game.is_dir("Banc") && game.is_dir("") && game.is_dir("Banc/Sub/") && !game.is_dir("top.txt"));
	assert((String)game.read(tmem, "Banc//b.txt")!! == "bee");
	assert(@catch(game.read(tmem, "nope.txt")) == gamefiles::FILE_NOT_FOUND);

	String[] names = game.list_dir(tmem, "Banc")!!;
	assert(names.len == 3 && names[0] == "Sub" && names[1] == "a.txt" && names[2] == "b.txt");
	String[] root_names = game.list_dir(mem, "")!!;
	assert(root_names.len == 3 && root_names[0] == "Banc" && root_names[1] == "Pack" && root_names[2] == "top.txt");
	fs::free_names(mem, root_names);
	assert(@catch(game.list_dir(tmem, "nope")) == gamefiles::FILE_NOT_FOUND);

	assert(game.find(tmem, "Banc", "b")!! == "Banc/b.txt");
	assert(game.find(tmem, "/Banc", "")!! == "/Banc/Sub");
	assert(@catch(game.find(tmem, "Banc", "z")) == gamefiles::FILE_NOT_FOUND);

	ContentIdentity identity = game.content_identity(tmem, "Banc/a.txt")!!;
	assert(identity.digest_kind == BLAKE3 && (char)identity.digest_kind == 2 && identity.size == 2);
	assert(identity.digest == hash::blake3_digest("ay"));
	assert(@catch(game.content_identity(tmem, "nope")) == gamefiles::FILE_NOT_FOUND);
	// a folder has no exefs to read
	assert(@catch(game.exefs_read(tmem, "main")) == gamefiles::FILE_NOT_FOUND);
}

fn void open_explains_what_is_wrong_with_the_choice() @test => @pool()
{
	String folder = make_scratch_folder("open_errors");
	defer (void)fs::delete_tree(folder);
	Progress quiet = progress::silent();

	assert(@catch(gamefiles::open(mem, " \"\" ", &quiet)) == gamefiles::NOT_A_GAME);
	assert(quiet.failure_message() == "Choose your game: an extracted romfs folder or a .nup file.");

	String missing = fs::join(tmem, folder, "missing.nup");
	assert(@catch(gamefiles::open(mem, missing, &quiet)) == gamefiles::NOT_A_GAME);
	assert(quiet.failure_message() == string::tformat("%s doesn't exist.", missing));

	write_test_file(folder, "game.txt", "not a package");
	String text_file = fs::join(tmem, folder, "game.txt");
	assert(!gamefiles::is_nup(text_file));
	assert(@catch(gamefiles::open(mem, text_file, &quiet)) == gamefiles::NOT_A_GAME);
	assert(quiet.failure_message() == string::tformat("%s is not a .nup package. Choose a .nup file or the extracted romfs folder.", text_file));

	assert(@catch(gamefiles::open(mem, folder, &quiet)) == gamefiles::NOT_A_GAME);
	assert(quiet.failure_message() == "That folder does not look like the game's extracted romfs\n(expected Pack/ZsDic.pack.zs and a Banc folder).");

	// the magic is enough to be taken for a .nup; the reader then refuses it
	write_test_file(folder, "short.bin", "NUP\x01");
	String short_package = fs::join(tmem, folder, "short.bin");
	assert(gamefiles::is_nup(short_package));
	assert(@catch(gamefiles::open(mem, short_package, &quiet)) == gamefiles::INVALID_PACKAGE);
	assert(quiet.failure_message() == string::tformat("%s is not a valid .nup: Truncated", short_package));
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

<*
 The usual test game: folders 0 root {exefs, romfs}, 1 exefs {main}, 2 romfs {Banc, Pack, top.txt}, 3 Banc {a.txt,
 b.txt}, 4 Pack {ZsDic.pack.zs}; files 5 main, 6 top.txt, 7 a.txt, 8 b.txt, 9 ZsDic.pack.zs. `a_name` replaces
 "a.txt" and `banc_children` the Banc folder's children, to build damaged trees.
*>
fn char[] build_test_game(TestPackageRecord[] packages, String a_name = "a.txt", uint[] banc_children = { 7, 8 }, sz corrupt_hash_of = -1) @local
{
	TestFolder[] folders = {
		{ "", { 1, 2 } },
		{ "exefs", { 5 } },
		{ "romfs", { 3, 4, 6 } },
		{ "Banc", banc_children },
		{ "Pack", { 9 } },
	};
	TestFile[] files = {
		{ "main", "the game's code" },
		{ "top.txt", "top" },
		{ a_name, "ay" },
		{ "b.txt", "bee" },
		{ "ZsDic.pack.zs", "dictionary" },
	};
	return build_package(packages, folders, files, corrupt_hash_of);
}

fn TestPackageRecord base_package(ulong title_id = TEST_TITLE_ID, uint version = 0) @local
{
	return { .title_id = title_id, .kind = BASE, .version = version, .root_dir = 0, .exefs_dir = 1, .romfs_dir = 2 };
}

<* Writes `data` to `folder`/`name` and opens it; the fault, if any, with its message in `messages`. *>
fn GameFiles*? open_package(String folder, String name, char[] data, Progress* messages) @local
{
	String path = fs::join(tmem, folder, name);
	fs::write_all(path, data)!!;
	return gamefiles::open(mem, path, messages);
}

fn void a_package_reads_like_the_zig_one() @test => @pool()
{
	String folder = make_scratch_folder("package");
	defer (void)fs::delete_tree(folder);
	char[] package_bytes = build_test_game({ base_package() });
	defer alloc::free(mem, package_bytes.ptr);
	Progress quiet = progress::silent();
	// any extension: the magic decides
	GameFiles* game = open_package(folder, "game.bin", package_bytes, &quiet)!!;
	defer game.free();

	assert(game.kind == NUP && game.has_package && game.package.version == 0);
	assert((String)game.title_id[..] == "0100000000001000");
	assert(game.dirs.len() == 3 && game.files.len() == 4);
	assert(game.exists("Pack\\ZsDic.pack.zs") && game.exists("./Banc//a.txt") && !game.exists("Banc") && !game.exists("main"));
	assert(game.is_dir("") && game.is_dir("/Banc/") && !game.is_dir("top.txt") && !game.is_dir("exefs"));
	assert((String)game.read(tmem, "Banc/b.txt")!! == "bee");
	assert(@catch(game.read(tmem, "Banc/c.txt")) == gamefiles::FILE_NOT_FOUND);

	String[] root_names = game.list_dir(mem, "")!!;
	assert(root_names.len == 3 && root_names[0] == "Banc" && root_names[1] == "Pack" && root_names[2] == "top.txt");
	fs::free_names(mem, root_names);
	assert(@catch(game.list_dir(tmem, "Banc/a.txt")) == gamefiles::FILE_NOT_FOUND);
	assert(game.find(tmem, "Banc", "b")!! == "Banc/b.txt");
	assert(game.find(tmem, "\\Pack", "Zs")!! == "\\Pack/ZsDic.pack.zs");
	assert(@catch(game.find(tmem, "Pack", "x")) == gamefiles::FILE_NOT_FOUND);

	ContentIdentity identity = game.content_identity(tmem, "top.txt")!!;
	assert(identity.digest_kind == SHA256 && (char)identity.digest_kind == 1 && identity.size == 3);
	assert(identity.digest == hash::sha256_digest("top"));
	assert(@catch(game.content_identity(tmem, "Banc")) == gamefiles::FILE_NOT_FOUND);

	assert((String)game.exefs_read(tmem, "main")!! == "the game's code");
	assert(@catch(game.exefs_read(tmem, "main.npdm")) == gamefiles::FILE_NOT_FOUND);
}

fn void a_damaged_file_in_a_package_is_reported() @test => @pool()
{
	String folder = make_scratch_folder("damaged_file");
	defer (void)fs::delete_tree(folder);
	char[] package_bytes = build_test_game({ base_package() }, corrupt_hash_of: 2);
	defer alloc::free(mem, package_bytes.ptr);
	Progress quiet = progress::silent();
	GameFiles* game = open_package(folder, "game.nup", package_bytes, &quiet)!!;
	defer game.free();
	assert(@catch(game.read(tmem, "Banc/a.txt")) == gamefiles::DAMAGED);
	// the stored SHA-256 is what the identity reports: nothing is read
	assert(game.content_identity(tmem, "Banc/a.txt")!!.size == 2);
	assert((String)game.read(tmem, "Banc/b.txt")!! == "bee");
}

fn void the_newest_package_of_the_one_game_is_used() @test => @pool()
{
	String folder = make_scratch_folder("newest");
	defer (void)fs::delete_tree(folder);
	Progress quiet = progress::silent();
	// an update shares the base's application ID (title ID + 0x800) and is newer
	TestPackageRecord update = base_package(TEST_TITLE_ID + 0x800, 65536);
	update.kind = UPDATE;
	TestPackageRecord addon = base_package(0x0100_0000_0000_2001, 99999);
	addon.kind = ADDON;
	char[] package_bytes = build_test_game({ base_package(), update, addon });
	defer alloc::free(mem, package_bytes.ptr);
	GameFiles* game = open_package(folder, "game.nup", package_bytes, &quiet)!!;
	defer game.free();
	assert(game.package.index == 1 && game.package.version == 65536);
	assert((String)game.title_id[..] == "0100000000001800");
}

fn void packages_that_are_not_one_complete_game_are_refused() @test => @pool()
{
	String folder = make_scratch_folder("refused");
	defer (void)fs::delete_tree(folder);
	Progress messages = progress::silent();

	char[] two_games = build_test_game({ base_package(), base_package(0x0100_0000_0000_3000, 1) });
	defer alloc::free(mem, two_games.ptr);
	assert(@catch(open_package(folder, "two_games.nup", two_games, &messages)) == gamefiles::INVALID_PACKAGE);
	assert(messages.failure_message() == "The .nup must hold one game's base or update package.");

	TestPackageRecord addon = base_package();
	addon.kind = ADDON;
	char[] no_game = build_test_game({ addon });
	defer alloc::free(mem, no_game.ptr);
	assert(@catch(open_package(folder, "no_game.nup", no_game, &messages)) == gamefiles::INVALID_PACKAGE);
	assert(messages.failure_message() == "The .nup must hold one game's base or update package.");

	char[] tied = build_test_game({ base_package(), base_package() });
	defer alloc::free(mem, tied.ptr);
	assert(@catch(open_package(folder, "tied.nup", tied, &messages)) == gamefiles::INVALID_PACKAGE);
	assert(messages.failure_message() == "The .nup's newest package has no complete romfs.");

	TestPackageRecord without_romfs = base_package();
	without_romfs.romfs_dir = nup::NO_DIR;
	char[] no_romfs = build_test_game({ without_romfs });
	defer alloc::free(mem, no_romfs.ptr);
	assert(@catch(open_package(folder, "no_romfs.nup", no_romfs, &messages)) == gamefiles::INVALID_PACKAGE);
	assert(messages.failure_message() == "The .nup's newest package has no complete romfs.");
}

fn void damaged_folder_trees_and_unsafe_names_are_refused() @test => @pool()
{
	String folder = make_scratch_folder("trees");
	defer (void)fs::delete_tree(folder);
	Progress messages = progress::silent();

	// the message joins the folder and the name with no "/" between them ("Banc.."), as Zig's "{s}{s}" did
	String[] unsafe_names = { "..", ".", "a/b", "a\\b", "a\x00", "\xC0\xAF", "\xED\xA0\x80", "\xF4\x90\x80\x80", "\xE2\x82" };
	foreach (index, unsafe_name : unsafe_names)
	{
		char[] package_bytes = build_test_game({ base_package() }, a_name: unsafe_name);
		defer alloc::free(mem, package_bytes.ptr);
		String name = string::tformat("unsafe_%d.nup", index);
		assert(@catch(open_package(folder, name, package_bytes, &messages)) == gamefiles::INVALID_PACKAGE, "unsafe name %d", index);
		assert(messages.failure_message() == string::tformat("The .nup has an unsafe file name: Banc%s", unsafe_name));
	}
	// an empty name: the string pool still has to hold the other names, so build it the same way
	char[] empty_name = build_test_game({ base_package() }, a_name: "");
	defer alloc::free(mem, empty_name.ptr);
	assert(@catch(open_package(folder, "empty_name.nup", empty_name, &messages)) == gamefiles::INVALID_PACKAGE);
	assert(messages.failure_message() == "The .nup has an unsafe file name: Banc");
	// valid UTF-8 names are fine
	char[] accented = build_test_game({ base_package() }, a_name: "caf\xC3\xA9 \xF0\x9F\x98\x80.txt");
	defer alloc::free(mem, accented.ptr);
	GameFiles* game = open_package(folder, "accented.nup", accented, &messages)!!;
	assert(game.exists("Banc/caf\xC3\xA9 \xF0\x9F\x98\x80.txt"));
	game.free();

	// Banc lists itself: a folder that appears twice
	char[] cycle = build_test_game({ base_package() }, banc_children: { 7, 3 });
	defer alloc::free(mem, cycle.ptr);
	assert(@catch(open_package(folder, "cycle.nup", cycle, &messages)) == gamefiles::INVALID_PACKAGE);
	assert(messages.failure_message() == "The .nup's folder tree is damaged (a folder appears twice).");

	// a child id past every folder and file
	char[] out_of_range = build_test_game({ base_package() }, banc_children: { 7, 10 });
	defer alloc::free(mem, out_of_range.ptr);
	assert(@catch(open_package(folder, "out_of_range.nup", out_of_range, &messages)) == gamefiles::INVALID_PACKAGE);
	assert(messages.failure_message() == "The .nup's folder tree is damaged (index out of range).");
}

// ------------------------------------------------------------------------------------------------- the real game

fn void the_game_package_reads_as_the_zig_gamefiles_read_it() @test => @pool()
{
	if (!fs::is_file(GAME_PACKAGE)) return;
	Progress quiet = progress::silent();
	GameFiles* game = gamefiles::open(mem, GAME_PACKAGE, &quiet)!!;
	defer game.free();
	assert(game.kind == NUP && (String)game.title_id[..] == "0400486024dec000");
	assert(game.package.index == 0 && game.package.version == 131072 && game.package.exefs_dir == 1 && game.package.romfs_dir == 2);
	assert(game.dirs.len() == 599 && game.files.len() == 186587);

	char[] npdm = game.exefs_read(mem, "main.npdm")!!;
	defer alloc::free(mem, npdm.ptr);
	assert(npdm.len == 1828 && hex_of(hash::sha256_digest(npdm)) == "94c154d83cbaca00d092958cc2b3a0494d7308fe49de8cb33ece7e9e67303ea7");

	ContentIdentity dictionary = game.content_identity(tmem, "\\Pack//./ZsDic.pack.zs")!!;
	assert(dictionary.digest_kind == SHA256 && dictionary.size == 132490);
	char[] dictionary_bytes = game.read(mem, "Pack/ZsDic.pack.zs")!!;
	defer alloc::free(mem, dictionary_bytes.ptr);
	assert(hash::sha256_digest(dictionary_bytes) == dictionary.digest);

	assert(game.list_dir(tmem, "")!!.len == 50 && game.list_dir(tmem, "Banc")!!.len == 35 && game.list_dir(tmem, "Pack/")!!.len == 13);
	assert(game.find(tmem, "/Banc", "Z")!! == "/Banc/ZoraDomain");
	assert(game.list_dir(tmem, "PreComputedCulling/RuntimeId")!!.len == 35313);
}

fn void the_extracted_romfs_reads_as_the_zig_gamefiles_read_it() @test => @pool()
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	GameFiles* game = gamefiles::open(mem, GAME_ROMFS, &quiet)!!;
	defer game.free();
	assert(game.kind == FOLDER);
	ContentIdentity dictionary = game.content_identity(tmem, "Pack/ZsDic.pack.zs")!!;
	assert(dictionary.digest_kind == BLAKE3 && dictionary.size == 132490);
	assert(game.list_dir(tmem, "Banc")!!.len == 35);
	assert(game.find(tmem, "Banc", "Z")!! == "Banc/ZoraDomain");
}
