// Tests for goggles::generator::filecache (src/generator/filecache.c3).
//
// The first two tests are the Zig module's own tests. Every pinned value (keys, the finished file's bytes, the stored
// files' names and SHA-256) was printed by a throwaway Zig program built from the frozen src/generator/filecache.zig
// (release 0.8.9) with the same zstd 1.5.7 sources: the same names and bytes mean a cache made by either program is
// used by the other.
//
// Every test works in a fresh folder under the system's temporary folder. Tests that need the game's dictionaries
// (GAME_ROMFS) return early when it is missing, so the suite runs on any computer.
module goggles::tests::generator::filecache;
import goggles::generator::filecache;
import goggles::formats::zstd;
import goggles::core::fs, goggles::core::hash;
import std::io, std::time, std::thread;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

<* A new empty folder under the system's temporary folder (the cache's app folder), allocated with `allocator`. *>
fn String make_scratch_app_folder(Allocator allocator, String test_name) @local
{
	@pool()
	{
		Path temporary_root = path::temp_directory(tmem)!!;
		String folder = fs::join(allocator, (String)temporary_root,
			string::tformat("goggles_filecache_test_%s_%d", test_name, (long)time::now()));
		fs::delete_tree(folder)!!;
		fs::make_path(folder)!!;
		return folder;
	};
}

<* The harness's pattern bytes: byte i is (i * 7 + 3) mod 256. *>
fn char[] make_pattern(Allocator allocator, sz length) @local
{
	char[] data = alloc::alloc_array(allocator, char, length);
	foreach (usz index, &byte : data) *byte = (char)(index * 7 + 3);
	return data;
}

fn bool key_hex_is(CacheKey key, String expected_hex) @local
{
	char[64] key_hex = hash::hex_lower(key);
	return (String)key_hex[..] == expected_hex;
}

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

<* The 32-byte key 0, 1, 2, ... 31 of the Zig test. *>
fn CacheKey counting_key() @local
{
	CacheKey key;
	foreach (index, &byte : key) *byte = (char)index;
	return key;
}

// ---------------------------------------------------------------------------------------------------- Zig's tests

fn void key_of_tells_the_dictionary_and_the_data_apart() @test
{
	CacheKey without_dictionary = filecache::key_of("abc", zstd::NO_DICTIONARY);
	CacheKey empty_dictionary = filecache::key_of("abc", "");
	CacheKey named_dictionary = filecache::key_of("abc", "zs.zsdic");
	CacheKey longer_data = filecache::key_of("abcd", "zs.zsdic");
	assert(!mem::equals(without_dictionary[..], empty_dictionary[..]));
	assert(!mem::equals(empty_dictionary[..], named_dictionary[..]));
	assert(!mem::equals(named_dictionary[..], longer_data[..]));
	CacheKey named_again = filecache::key_of("abc", "zs.zsdic");
	assert(mem::equals(named_dictionary[..], named_again[..]));
}

fn void a_finished_file_is_used_only_when_it_checks_out() @test => @pool()
{
	String app_folder = make_scratch_app_folder(tmem, "finished");
	defer (void)fs::delete_tree(app_folder);
	FileCache cache;
	cache.init(tmem, app_folder)!!;
	defer cache.free();

	CacheKey key = counting_key();
	CacheKey other_key = key;
	other_key[0] ^= 0xFF;
	FinishedFile finished = { .compressed = "pretend these are zstd bytes", .unpacked_length = 1234, .original_unpacked_length = 1200 };

	// nothing stored yet: the caller makes the file as without the cache
	assert(@catch(cache.load_finished(tmem, key)) == filecache::NOT_CACHED);
	cache.store_finished(tmem, key, finished);
	assert(!cache.has_warning());
	assert(cache.finished_stored == 1);

	FinishedFile loaded = cache.load_finished(tmem, key)!!;
	assert(mem::equals(finished.compressed, loaded.compressed));
	assert(finished.unpacked_length == loaded.unpacked_length);
	assert(finished.original_unpacked_length == loaded.original_unpacked_length);
	assert(cache.finished_reused == 1);
	// another key never finds it
	assert(@catch(cache.load_finished(tmem, other_key)) == filecache::NOT_CACHED);

	// a file copied to another key's name: its header names its own key, so it isn't used (and is deleted)
	String path = cache.finished_path(tmem, key);
	String other_path = cache.finished_path(tmem, other_key);
	fs::write_all(other_path, fs::read_all(tmem, path)!!)!!;
	assert(@catch(cache.load_finished(tmem, other_key)) == filecache::NOT_CACHED);
	assert(!fs::is_file(other_path));

	// one damaged byte: not used, deleted, and counted as made again
	char[] damaged = fs::read_all(tmem, path)!!;
	damaged[damaged.len - 3] ^= 0x01;
	fs::write_all(path, damaged)!!;
	assert(@catch(cache.load_finished(tmem, key)) == filecache::NOT_CACHED);
	assert(!fs::is_file(path));
	assert(cache.replaced == 2);

	// cut short: not used either
	cache.store_finished(tmem, key, finished);
	char[] whole = fs::read_all(tmem, path)!!;
	fs::write_all(path, whole[:whole.len - 1])!!;
	assert(@catch(cache.load_finished(tmem, key)) == filecache::NOT_CACHED);
}

// ---------------------------------------------------------------------------------------------------- parity with Zig

fn void keys_match_zig() @test
{
	assert(key_hex_is(filecache::key_of("abc", zstd::NO_DICTIONARY), "2174df6ab8e25fea68cc42917df1c5465ec18c88f7af43cb1a74cb1d687e3c20"));
	assert(key_hex_is(filecache::key_of("abc", ""), "98ac4b7fd3f677a8189d07e834d8e93373834848ab1cbcac6fc12edcb440ccf6"));
	assert(key_hex_is(filecache::key_of("abc", "zs.zsdic"), "fbcba3028b48dbb457c6066a14f31f3a9ffd43fefae0f7db5604085efc171da5"));
	assert(key_hex_is(filecache::key_of("abcd", "zs.zsdic"), "8bcb17e2c0c7783aeff8a22160b46801bc765c74d78756edf263850d0a7a3049"));
	assert(key_hex_is(filecache::key_of("", zstd::NO_DICTIONARY), "c25ae7fd3eff09a43e103a047ff86fb98384a14c3e82a90942e3479957823de6"));
	char[] pattern = make_pattern(mem, 100000);
	defer alloc::free(mem, pattern.ptr);
	assert(key_hex_is(filecache::key_of(pattern, zstd::NO_DICTIONARY), "322c84561958a9d0183d3751c98779741a180e39471a9fbe3a8eb23ea9dd1423"));
	assert(key_hex_is(filecache::key_of(pattern[:40000], "zs.zsdic"), "c9e3eb04849c9d5e51e4a1a02a7e98ecb249752c584cc86abcda2cf1bd26f94f"));
}

fn void finished_file_bytes_match_zig() @test
{
	char[*] zig_finished_file = x"474f475245414431000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1fd204000000000000b0040000000000001c000000000000005134fd9f7d5db44269b6a3b8fcaebd88db8befbbff56f6656c6bcf2c747e36ae70726574656e6420746865736520617265207a737464206279746573";
	FinishedFile finished = { .compressed = "pretend these are zstd bytes", .unpacked_length = 1234, .original_unpacked_length = 1200 };
	char[] built = filecache::build_finished(mem, counting_key(), finished);
	defer alloc::free(mem, built.ptr);
	assert(mem::equals(built, zig_finished_file[..]));
	assert(built.len == filecache::FINISHED_HEADER_SIZE + finished.compressed.len);

	FinishedFile parsed = filecache::parse_finished(built, counting_key())!!;
	assert(mem::equals(parsed.compressed, finished.compressed));
	assert(parsed.unpacked_length == 1234 && parsed.original_unpacked_length == 1200);
	// shorter than a header, or a wrong magic: not a finished file
	assert(@catch(filecache::parse_finished(built[:filecache::FINISHED_HEADER_SIZE - 1], counting_key())) == filecache::NOT_CACHED);
	char[] wrong_magic = alloc::clone_slice(mem, built);
	defer alloc::free(mem, wrong_magic.ptr);
	wrong_magic[7] = '2';
	assert(@catch(filecache::parse_finished(wrong_magic, counting_key())) == filecache::NOT_CACHED);
}

<* Compresses the way the Zig harness did and checks the stored files are the ones Zig wrote. *>
fn void compressed_files_are_stored_and_reused_like_zig() @test => @pool()
{
	String app_folder = make_scratch_app_folder(tmem, "compress");
	defer (void)fs::delete_tree(app_folder);
	FileCache cache;
	cache.init(tmem, app_folder)!!;
	defer cache.free();
	zstd::Context context; // zeroed: no dictionaries, plain files only
	char[] pattern = make_pattern(tmem, 100000);

	char[] plain = cache.compress(tmem, &context, pattern, zstd::NO_DICTIONARY, null)!!;
	char[] small = cache.compress(tmem, &context, pattern[:1000], zstd::NO_DICTIONARY, null)!!;
	assert(cache.hits == 0 && cache.misses == 1);
	// the bytes zs.compress makes, and the file Zig stored for them
	assert(mem::equals(plain, zstd::compress_plain(tmem, pattern)!!));
	assert(mem::equals(small, zstd::compress_plain(tmem, pattern[:1000])!!));
	assert(sha256_hex_is(plain, "10460ffbb2a0425cb9f85d9fce33b320e5eb5cde6b4d31975cec589c82eb2bd6"));
	String stored_path = fs::join(tmem, app_folder, "cache", "zs", "322c84561958a9d0183d3751c98779741a180e39471a9fbe3a8eb23ea9dd1423.zs");
	assert(mem::equals(fs::read_all(tmem, stored_path)!!, plain));
	// only the large file is kept (smaller ones aren't worth a lookup)
	String[] names = fs::list_dir(tmem, cache.dir)!!;
	assert(names.len == 1);

	// the second time it comes from the cache, the same bytes
	char[] again = cache.compress(tmem, &context, pattern, zstd::NO_DICTIONARY, null)!!;
	assert(cache.hits == 1 && cache.misses == 1 && cache.replaced == 0);
	assert(mem::equals(again, plain));

	// a damaged file under the right name is made again, and the output is still right
	char[] damaged = alloc::clone_slice(tmem, plain);
	damaged[damaged.len / 2] ^= 0x40;
	fs::write_all(stored_path, damaged)!!;
	char[] remade = cache.compress(tmem, &context, pattern, zstd::NO_DICTIONARY, null)!!;
	assert(mem::equals(remade, plain));
	assert(cache.replaced == 1 && cache.misses == 2);
	assert(mem::equals(fs::read_all(tmem, stored_path)!!, plain));

	// a file that unpacks to other bytes (here: an empty file's frame) is not used either
	fs::write_all(stored_path, zstd::compress_plain(tmem, "")!!)!!;
	assert(mem::equals(cache.compress(tmem, &context, pattern, zstd::NO_DICTIONARY, null)!!, plain));
	assert(cache.replaced == 2 && cache.misses == 3);
	assert(!cache.has_warning());
}

fn void a_file_with_a_dictionary_matches_zig() @test => @pool()
{
	String zsdic_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
	if (!fs::exists(zsdic_path)) return;
	String app_folder = make_scratch_app_folder(tmem, "dictionary");
	defer (void)fs::delete_tree(app_folder);
	FileCache cache;
	cache.init(tmem, app_folder)!!;
	defer cache.free();
	zstd::Context context;
	context.init(mem, fs::read_all(tmem, zsdic_path)!!)!!;
	defer context.free();
	char[] pattern = make_pattern(tmem, 40000);

	char[] with_dictionary = cache.compress(tmem, &context, pattern, "zs.zsdic", null)!!;
	assert(sha256_hex_is(with_dictionary, "f94f9d15673e80935cb053028517957f3ec917c5b7b9202c67a0bd11a88d09a1"));
	assert(mem::equals(with_dictionary, context.compress(tmem, pattern, "zs.zsdic")!!));
	String stored_path = fs::join(tmem, cache.dir, "c9e3eb04849c9d5e51e4a1a02a7e98ecb249752c584cc86abcda2cf1bd26f94f.zs");
	assert(mem::equals(fs::read_all(tmem, stored_path)!!, with_dictionary));
	assert(mem::equals(cache.compress(tmem, &context, pattern, "zs.zsdic", null)!!, with_dictionary));
	assert(cache.hits == 1 && cache.misses == 1);

	// the same bytes stored under the key of no dictionary are not taken for a file made without one
	CacheKey plain_key = filecache::key_of(pattern, zstd::NO_DICTIONARY);
	char[64] plain_hex = hash::hex_lower(plain_key);
	String plain_name = fs::join(tmem, cache.dir, string::tformat("%s.zs", (String)plain_hex[..]));
	fs::write_all(plain_name, with_dictionary)!!;
	char[] plain = cache.compress(tmem, &context, pattern, zstd::NO_DICTIONARY, null)!!;
	assert(mem::equals(plain, zstd::compress_plain(tmem, pattern)!!));
	assert(cache.replaced == 1);
}

// ---------------------------------------------------------------------------------------------------- the rest

fn void a_folder_that_cannot_be_made_turns_the_cache_off() @test => @pool()
{
	String app_folder = make_scratch_app_folder(tmem, "off");
	defer (void)fs::delete_tree(app_folder);
	// a file where the cache folder should go
	fs::write_all(fs::join(tmem, app_folder, filecache::FOLDER_NAME), "not a folder")!!;
	FileCache cache;
	cache.init(tmem, app_folder)!!;
	defer cache.free();
	zstd::Context context;
	char[] pattern = make_pattern(tmem, 100000);

	char[] compressed = cache.compress(tmem, &context, pattern, zstd::NO_DICTIONARY, null)!!;
	assert(mem::equals(compressed, zstd::compress_plain(tmem, pattern)!!));
	assert(cache.has_warning());
	assert(cache.warning.starts_with("couldn't create "));
	assert(cache.warning.contains(cache.dir));
	assert(cache.warning.ends_with(")"));
	// off for the rest of the seed: nothing more is looked up or counted
	cache.compress(tmem, &context, pattern, zstd::NO_DICTIONARY, null)!!;
	assert(cache.misses == 1 && cache.hits == 0);
	cache.store_finished(tmem, counting_key(), { .compressed = "x" });
	assert(cache.finished_stored == 0);
	assert(@catch(cache.load_finished(tmem, counting_key())) == filecache::NOT_CACHED);
}

fn void trim_deletes_left_over_temporary_files_only() @test => @pool()
{
	String app_folder = make_scratch_app_folder(tmem, "trim");
	defer (void)fs::delete_tree(app_folder);
	FileCache cache;
	cache.init(tmem, app_folder)!!;
	defer cache.free();
	cache.store_finished(tmem, counting_key(), { .compressed = "kept" });
	String left_over = fs::join(tmem, cache.dir, "abc.zs.7.tmp");
	String other_file = fs::join(tmem, cache.dir, "notes.txt");
	fs::write_all(left_over, "half a file")!!;
	fs::write_all(other_file, "not the cache's")!!;
	cache.trim();
	assert(!fs::exists(left_over));
	// under the size limit: everything else stays
	assert(fs::is_file(other_file));
	assert(fs::is_file(cache.finished_path(tmem, counting_key())));
	// a missing folder is no error
	FileCache empty_cache;
	empty_cache.init(tmem, fs::join(tmem, app_folder, "nothing"))!!;
	defer empty_cache.free();
	empty_cache.trim();
}

struct CompressingThread @local
{
	FileCache* cache;
	zstd::Context* context;
	char[] data;
	char[] output;
}

fn int compress_on_thread(void* argument) @local
{
	CompressingThread* job = argument;
	// why: C3 makes scratch memory (tmem, which fs uses) only on the main thread; other threads set it up themselves
	@pool_init(mem, 64 * 1024)
	{
		zstd::ReusableCompression reusable;
		defer reusable.free();
		job.output = job.cache.compress(mem, job.context, job.data, zstd::NO_DICTIONARY, &reusable)!!;
	};
	return 0;
}

fn void several_threads_store_one_file() @test => @pool()
{
	String app_folder = make_scratch_app_folder(tmem, "threads");
	defer (void)fs::delete_tree(app_folder);
	FileCache cache;
	cache.init(tmem, app_folder)!!;
	defer cache.free();
	zstd::Context context;
	char[] pattern = make_pattern(mem, 100000);
	defer alloc::free(mem, pattern.ptr);
	char[] expected = zstd::compress_plain(tmem, pattern)!!;

	CompressingThread[6] jobs;
	Thread[6] threads;
	foreach (index, &job : jobs)
	{
		*job = { .cache = &cache, .context = &context, .data = pattern };
		threads[index].create(&compress_on_thread, job)!!;
	}
	foreach (thread : threads) thread.join()!!;
	foreach (job : jobs)
	{
		assert(mem::equals(job.output, expected));
		alloc::free(mem, job.output.ptr);
	}
	assert(cache.hits + cache.misses == 6);
	assert(!cache.has_warning());
	// one file under the key, and no temporary file left
	String[] names = fs::list_dir(tmem, cache.dir)!!;
	assert(names.len == 1);
	assert(names[0] == "322c84561958a9d0183d3751c98779741a180e39471a9fbe3a8eb23ea9dd1423.zs");
}
