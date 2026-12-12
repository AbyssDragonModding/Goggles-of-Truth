// Tests for goggles::core::mod_manager::vanilla_cache (src/core/mod_manager/vanilla_cache.c3).
//
// The Zig module (src/core/mod_manager/vanilla_cache.zig, release 0.8.9) has no tests of its own. These check it the
// way the Zig code behaves: every pinned key, digest and message below was printed by a throwaway program built from
// the frozen Zig reference, for the same files. The keys go into mods/cache/diff_index.bin, so equal keys mean
// either program reuses the cache the other wrote. Small romfs folders are written under the system's temporary
// folder (never the repo); the real game (extracted romfs and .nup) is read only, and those tests are skipped when
// it is missing, so the suite runs on any computer.
module goggles::tests::core::mod_manager::vanilla_cache;
import goggles::core::mod_manager::vanilla_cache;
import goggles::core::mod_manager::diff_index;
import goggles::core::progress;
import goggles::core::hash;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::formats::zstd;
import goggles::game::gamefiles;
import std::io, std::time, std::thread;

const String GAME_PACKAGE = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

fn String hex_of(char[32] digest) @local => ((String)hash::hex_lower(digest)[..]).copy(tmem);

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_vanilla_cache_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return folder;
}

fn void write_test_file(String folder, String rel, char[] data) @local
{
	String path = fs::join(tmem, folder, rel);
	fs::make_path(fs::dirname(path))!!;
	fs::write_all(path, data)!!;
}

<* An empty little-endian SARC: header, SFAT with no nodes (name hash multiplier 0x65), SFNT. *>
fn char[] empty_sarc_archive() @local
{
	char[] archive = mem::temp_array(char, 0x28);
	archive[0:4] = ((char[])"SARC")[..];
	bytes::put_u16(archive, 0x04, 0x14);
	archive[6] = 0xFF;
	archive[7] = 0xFE;
	bytes::put_u32(archive, 0x08, 0x28);
	bytes::put_u32(archive, 0x0C, 0x28);
	bytes::put_u16(archive, 0x10, 0x0100);
	archive[0x14:4] = ((char[])"SFAT")[..];
	bytes::put_u16(archive, 0x18, 0x0C);
	bytes::put_u16(archive, 0x1A, 0);
	bytes::put_u32(archive, 0x1C, 0x65);
	archive[0x20:4] = ((char[])"SFNT")[..];
	bytes::put_u16(archive, 0x24, 0x08);
	return archive;
}

<* A zstd frame header naming dictionary ID 123 (which no pack holds), then an empty last block. *>
const char[10] FRAME_WITH_UNKNOWN_DICTIONARY = { 0x28, 0xB5, 0x2F, 0xFD, 0x21, 0x7B, 0x00, 0x01, 0x00, 0x00 };

<*
 A small extracted game: <folder>/romfs with a dictionary pack holding no dictionaries, Banc/bee.txt ("bee"),
 Banc/empty.txt, Banc/sea.txt.zs ("sea" compressed without a dictionary), Banc/bad.zs (not zstd) and
 Banc/unknown.zs (a frame naming a dictionary the pack doesn't hold). Returns the romfs folder.
*>
fn String make_small_romfs(String test_name) @local
{
	String romfs = fs::join(tmem, make_scratch_folder(test_name), "romfs");
	write_test_file(romfs, "Pack/ZsDic.pack.zs", zstd::compress_plain(tmem, empty_sarc_archive())!!);
	write_test_file(romfs, "Banc/bee.txt", "bee");
	write_test_file(romfs, "Banc/empty.txt", "");
	write_test_file(romfs, "Banc/sea.txt.zs", zstd::compress_plain(tmem, "sea")!!);
	write_test_file(romfs, "Banc/bad.zs", "not zstd");
	write_test_file(romfs, "Banc/unknown.zs", &FRAME_WITH_UNKNOWN_DICTIONARY);
	return romfs;
}

<* Zig's vanilla key of a folder file: BLAKE3 of [2 (BLAKE3)][u64 size, little-endian][BLAKE3 of the bytes]. *>
fn char[32] folder_file_key(char[] data) @local
{
	char[41] identity;
	identity[0] = 2;
	bytes::put_u64(&identity, 1, data.len);
	identity[9..] = hash::blake3_digest(data)[..];
	return hash::blake3_digest(&identity);
}

// ------------------------------------------------------------------------------------------------- compressed paths

fn void only_paths_ending_in_zs_are_compressed() @test
{
	assert(vanilla_cache::is_compressed_path("Pack/ZsDic.pack.zs"));
	assert(vanilla_cache::is_compressed_path(".zs"));
	assert(!vanilla_cache::is_compressed_path("Banc/a.txt"));
	assert(!vanilla_cache::is_compressed_path("Banc/a.zs.txt"));
	assert(!vanilla_cache::is_compressed_path("Banc/a.ZS"));
	assert(!vanilla_cache::is_compressed_path(""));
}

// ----------------------------------------------------------------------------------------------------- opening

fn void a_missing_or_wrong_game_is_not_opened_with_zigs_message() @test => @pool()
{
	Progress quiet = progress::silent();
	assert(@catch(vanilla_cache::open(mem, "", &quiet)) == vanilla_cache::GAME_NOT_OPENED);
	assert(quiet.failure_message() == "Choose your game: an extracted romfs folder or a .nup file.");

	String folder = make_scratch_folder("wrong");
	defer (void)fs::delete_tree(folder);
	String missing = fs::join(tmem, folder, "nope");
	assert(@catch(vanilla_cache::open(mem, missing, &quiet)) == vanilla_cache::GAME_NOT_OPENED);
	assert(quiet.failure_message() == string::tformat("%s doesn't exist.", missing));

	assert(@catch(vanilla_cache::open(mem, folder, &quiet)) == vanilla_cache::GAME_NOT_OPENED);
	assert(quiet.failure_message() == "That folder does not look like the game's extracted romfs\n(expected Pack/ZsDic.pack.zs and a Banc folder).");
}

fn void a_dictionary_pack_that_is_not_zstd_is_not_opened() @test => @pool()
{
	String folder = make_scratch_folder("bad_pack");
	defer (void)fs::delete_tree(folder);
	write_test_file(folder, "romfs/Pack/ZsDic.pack.zs", "garbage");
	fs::make_path(fs::join(tmem, folder, "romfs/Banc"))!!;
	Progress quiet = progress::silent();
	// both the romfs folder and the game folder holding it
	assert(@catch(vanilla_cache::open(mem, fs::join(tmem, folder, "romfs"), &quiet)) == vanilla_cache::GAME_NOT_OPENED);
	assert(quiet.failure_message() == "The game's zstd dictionaries couldn't be read.");
	assert(@catch(vanilla_cache::open(mem, folder, &quiet)) == vanilla_cache::GAME_NOT_OPENED);
	assert(quiet.failure_message() == "The game's zstd dictionaries couldn't be read.");
}

// ----------------------------------------------------------------------------------------- a small extracted romfs

fn void folder_keys_are_zigs_and_memoized() @test => @pool()
{
	String romfs = make_small_romfs("keys");
	defer (void)fs::delete_tree(fs::dirname(romfs));
	Progress quiet = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, romfs, &quiet)!!;
	defer base.free();

	// pinned from the Zig reference
	assert(hex_of(base.vanilla_key("Banc/bee.txt")!!) == "38fa55b2380241a33de224a4de334077cd5b1916fdda641c616d59b0edb37c9e");
	assert(hex_of(base.vanilla_key("Banc/empty.txt")!!) == "69c0ce4dff883f93dbc1b88d7b195af92afeb8ca6c69e9ded9e53c8b0ec2693f");
	assert(hex_of(base.vanilla_key("Banc/bad.zs")!!) == "c15e9384475e4d476af9505c3862b4fb277be3b87bb0d54265ec67e9272eda76");
	assert(hex_of(base.vanilla_key("Banc/unknown.zs")!!) == "7a94713a2367ec94fea6985f7ac56185f930a2abd44659d2ef9432fede68fea6");
	assert(base.vanilla_key("Banc/bee.txt")!! == folder_file_key("bee"));
	assert(base.vanilla_key("Banc/sea.txt.zs")!! == folder_file_key(zstd::compress_plain(tmem, "sea")!!));

	// memoized by the path as given: the key stays even after the file changes (Zig remembers it for the session)
	write_test_file(romfs, "Banc/bee.txt", "wasp");
	assert(base.vanilla_key("Banc/bee.txt")!! == folder_file_key("bee"));
	assert(base.vanilla_key("Banc\\bee.txt")!! == folder_file_key("wasp"));

	// no such file: NO_VANILLA_FILE (not memoized); a folder can't be read
	assert(base.vanilla_key("nope.zs")!! == diff_index::NO_VANILLA_FILE);
	write_test_file(romfs, "nope.zs", "now here");
	assert(base.vanilla_key("nope.zs")!! == folder_file_key("now here"));
	assert(@catch(base.vanilla_key("Banc")) == vanilla_cache::READ_FAILED);
	assert(@catch(base.vanilla_key("Banc/")) == vanilla_cache::READ_FAILED);
}

fn void folder_files_decode_as_in_zig() @test => @pool()
{
	String romfs = make_small_romfs("decode");
	defer (void)fs::delete_tree(fs::dirname(romfs));
	Progress quiet = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, romfs, &quiet)!!;
	defer base.free();

	DecodedFile bee = base.read_decoded(tmem, "Banc/bee.txt")!!;
	assert((String)bee.data == "bee" && bee.dictionary.ptr == null);
	DecodedFile empty = base.read_decoded(tmem, "Banc/empty.txt")!!;
	assert(empty.data.len == 0 && empty.dictionary.ptr == null);
	DecodedFile sea = base.read_decoded(tmem, "Banc/sea.txt.zs")!!;
	assert((String)sea.data == "sea" && sea.dictionary.ptr == null);

	assert(@catch(base.read_decoded(tmem, "Banc/bad.zs")) == bytes::INVALID_DATA);
	assert(@catch(base.read_decoded(tmem, "Banc/unknown.zs")) == zstd::UNKNOWN_DICTIONARY);
	assert(@catch(base.read_decoded(tmem, "nope.zs")) == gamefiles::FILE_NOT_FOUND);
	assert(@catch(base.read_decoded(tmem, "Banc")) == vanilla_cache::READ_FAILED);

	assert(base.has_folder("Banc") && base.has_folder("Banc/") && base.has_folder("") && base.has_folder("Pack"));
	assert(!base.has_folder("Banc/bee.txt") && !base.has_folder("nope"));

	// decode takes the stored bytes over: returned as they are for a plain file, freed for a .zs
	char[] stored_plain = alloc::clone_slice(mem, (char[])"plain");
	DecodedFile plain = base.decode(mem, "a.txt", stored_plain)!!;
	assert(plain.data.ptr == stored_plain.ptr);
	alloc::free(mem, plain.data.ptr);
	char[] stored_compressed = zstd::compress_plain(mem, "packed")!!;
	DecodedFile unpacked = base.decode(mem, "a.zs", stored_compressed)!!;
	assert((String)unpacked.data == "packed");
	alloc::free(mem, unpacked.data.ptr);
	assert(@catch(base.decode(mem, "a.zs", alloc::clone_slice(mem, (char[])"junk"))) == bytes::INVALID_DATA);
}

struct DiffingThread @local
{
	VanillaBase* base;
	bool all_matched;
}

fn int read_on_thread(void* argument) @local
{
	DiffingThread* job = argument;
	// why: C3 makes scratch memory (tmem, which gamefiles and fs use) only on the main thread
	@pool_init(mem, 64 * 1024)
	{
		job.all_matched = true;
		for (int round = 0; round < 50; round++)
		{
			if (job.base.vanilla_key("Banc/bee.txt")!! != folder_file_key("bee")) job.all_matched = false;
			if (job.base.vanilla_key("Banc/missing")!! != diff_index::NO_VANILLA_FILE) job.all_matched = false;
			DecodedFile sea = job.base.read_decoded(mem, "Banc/sea.txt.zs")!!;
			if ((String)sea.data != "sea") job.all_matched = false;
			alloc::free(mem, sea.data.ptr);
			if (!job.base.has_folder("Banc")) job.all_matched = false;
		}
	};
	return 0;
}

fn void several_threads_read_one_base() @test => @pool()
{
	String romfs = make_small_romfs("threads");
	defer (void)fs::delete_tree(fs::dirname(romfs));
	Progress quiet = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, romfs, &quiet)!!;
	defer base.free();
	DiffingThread[6] jobs;
	Thread[6] threads;
	foreach (index, &job : jobs)
	{
		*job = { .base = base };
		threads[index].create(&read_on_thread, job)!!;
	}
	foreach (thread : threads) thread.join()!!;
	foreach (job : jobs) assert(job.all_matched);
}

// ---------------------------------------------------------------------------------------------------- the real game

<* What the Zig reference printed for one real game file. *>
struct RealGameCase @local
{
	String path;
	String key_hex;
	usz decoded_size;
	String decoded_sha256_hex;
	String dictionary;
}

fn void check_real_game_case(VanillaBase* base, RealGameCase expected) @local
{
	assert(hex_of(base.vanilla_key(expected.path)!!) == expected.key_hex, "key of %s", expected.path);
	DecodedFile decoded = base.read_decoded(mem, expected.path)!!;
	defer alloc::free(mem, decoded.data.ptr);
	assert(decoded.data.len == expected.decoded_size, "size of %s", expected.path);
	assert(hex_of(hash::sha256_digest(decoded.data)) == expected.decoded_sha256_hex, "bytes of %s", expected.path);
	if (expected.dictionary.len == 0)
	{
		assert(decoded.dictionary.ptr == null);
	}
	else
	{
		assert(decoded.dictionary == expected.dictionary);
	}
}

fn void the_extracted_romfs_gives_zigs_keys_and_files() @test => @pool()
{
	if (!fs::is_dir(GAME_ROMFS))
	{
		io::printn("skipped: no extracted romfs at " +++ GAME_ROMFS);
		return;
	}
	Progress quiet = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, GAME_ROMFS, &quiet)!!;
	defer base.free();
	RealGameCase[] cases = {
		{ "Pack/ZsDic.pack.zs", "73f7bec05288c87cda3e7004c604f67d6557c91deaa54d8d0826bca8eb1ce3bc", 524448,
			"35d3228b060f116d9b69c563caf1325b80c3faab23d21db86b7180bf4bdf3e8e", "" },
		{ "AS/Dm_InsideGanonCastle_BossIn_Npc_Hylia_WU_Zelda_Adult.root.asb.zs", "9318f8e42369b78ecb61e4aaa2cd4aec137ec8ba086accbc3c1a6f426dd4c2a1", 1883,
			"2b3e6c68e1aedc76aa70b7e97153d84af1208e0b3d21f8414104e2ae4bdb7250", "zs.zsdic" },
		{ "AI/AIScheduleFlyMoveToDefault.actionseq.root.ainb", "f2258000b0080e032aa7d1488d8a9b3a4a4cde8241c78332d1efdcf55fdac75d", 20459,
			"2d7a4e27a1d436ed57c0e8dd5e41760c86da6ed8d204cb39aabc5b1e7df2038c", "" },
	};
	foreach (expected : cases) check_real_game_case(base, expected);
	// the path is cleaned the way gamefiles cleans it (a folder's file names are case-insensitive on Windows)
	assert(hex_of(base.vanilla_key("\\Pack//./ZsDic.pack.zs")!!) == cases[0].key_hex);
	assert(base.vanilla_key("Pack/nope.zs")!! == diff_index::NO_VANILLA_FILE);
	assert(@catch(base.vanilla_key("Banc")) == vanilla_cache::READ_FAILED);
	assert(@catch(base.read_decoded(mem, "Banc")) == vanilla_cache::READ_FAILED);
	assert(@catch(base.read_decoded(mem, "nope")) == gamefiles::FILE_NOT_FOUND);
	assert(base.has_folder("Banc") && base.has_folder("/Banc") && !base.has_folder("Pack/ZsDic.pack.zs"));
}

fn void the_game_package_gives_zigs_keys_and_files() @test => @pool()
{
	if (!fs::is_file(GAME_PACKAGE))
	{
		io::printn("skipped: no game package at " +++ GAME_PACKAGE);
		return;
	}
	Progress quiet = progress::silent();
	VanillaBase* base = vanilla_cache::open(mem, GAME_PACKAGE, &quiet)!!;
	defer base.free();
	RealGameCase[] cases = {
		{ "Pack/ZsDic.pack.zs", "3ea46793c8d18b8c48b0700e840d586b6ffee4361c276d465d25da7afd2e4f05", 524448,
			"35d3228b060f116d9b69c563caf1325b80c3faab23d21db86b7180bf4bdf3e8e", "" },
		{ "AS/Dm_InsideGanonCastle_BossIn_Npc_Hylia_WU_Zelda_Adult.root.asb.zs", "71ba9b55da18eb215b5422dcb9516877eb87b7591556290634a6a67cab41b3c0", 1883,
			"2b3e6c68e1aedc76aa70b7e97153d84af1208e0b3d21f8414104e2ae4bdb7250", "zs.zsdic" },
		{ "Model/Npc_Hylia_WU_Zelda_Adult_Animation.Skeleton.bfres.zs", "3c67db69e1eae30bd039c7ee02d4b869aef7566e4220710e5e05bcdb257785f3", 49800,
			"e6bb7e4970c88ae2d9e509c2c15a40b973192155a1f7871922af845ab6392d63", "zs.zsdic" },
	};
	foreach (expected : cases) check_real_game_case(base, expected);
	// a .nup folder is no file: no key and nothing to read, where an extracted folder fails to read
	assert(base.vanilla_key("Banc")!! == diff_index::NO_VANILLA_FILE);
	assert(@catch(base.read_decoded(mem, "Banc")) == gamefiles::FILE_NOT_FOUND);
	assert(base.vanilla_key("nope")!! == diff_index::NO_VANILLA_FILE);
	assert(base.has_folder("Banc") && !base.has_folder("Pack/ZsDic.pack.zs"));
}
