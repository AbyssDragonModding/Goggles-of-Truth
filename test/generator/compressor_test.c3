// Tests for goggles::generator::compressor (src/generator/compressor.c3).
//
// The first test is the Zig module's own test. The romfs test's pinned lengths and SHA-256 values were printed by a
// throwaway Zig program running the frozen src/generator/compressor.zig (release 0.8.9) on the same 13 game files,
// without a cache and with a cache (cold, then warm), with the same zstd 1.5.7 sources: C3 must give the same bytes
// on one thread and on several, with and without the cache.
//
// The romfs test returns early when GAME_ROMFS is missing, so the suite runs on any computer.
module goggles::tests::generator::compressor;
import goggles::generator::compressor;
import goggles::generator::filecache;
import goggles::formats::zstd;
import goggles::core::fs, goggles::core::hash, goggles::core::threads;
import std::io, std::time;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

<* The romfs file at `relative_path`, or an empty slice (ptr null) when the romfs or the file is missing. *>
fn char[] read_romfs_file(String relative_path) @local
{
	@pool()
	{
		String path = GAME_ROMFS.tconcat(relative_path);
		if (!fs::exists(path)) return {};
		return fs::read_all(mem, path)!!;
	};
}

<* A new empty folder under the system's temporary folder (the cache's app folder), allocated with `allocator`. *>
fn String make_scratch_app_folder(Allocator allocator, String test_name) @local
{
	@pool()
	{
		Path temporary_root = path::temp_directory(tmem)!!;
		String folder = fs::join(allocator, (String)temporary_root,
			string::tformat("goggles_compressor_test_%s_%d", test_name, (long)time::now()));
		fs::delete_tree(folder)!!;
		fs::make_path(folder)!!;
		return folder;
	};
}

fn void free_outputs(Job[] jobs) @local
{
	foreach (&job : jobs)
	{
		alloc::free(mem, job.output.ptr);
		job.output = {};
		job.failure = {};
	}
}

// ---------------------------------------------------------------------------------------------------- Zig's test

fn void threads_give_the_same_bytes_as_one() @test
{
	// a zstd Context without game dictionaries: every job is plain zstd
	zstd::Context zs;
	defer zs.free();

	char[][12] inputs;
	Job[12] jobs;
	foreach (usz n, &input : inputs)
	{
		*input = alloc::alloc_array(mem, char, (sz)(20000 + n * 3000));
		foreach (usz k, &byte : *input) *byte = (char)(k * 7 + n + k / 13);
		jobs[n] = { .data = *input, .dictionary = zstd::NO_DICTIONARY };
	}
	defer foreach (input : inputs) alloc::free(mem, input.ptr);

	compressor::run(mem, &zs, null, &jobs)!!;
	foreach (&job : jobs)
	{
		assert(job.succeeded() && !job.failure);
		char[] one = zs.compress(mem, job.data, zstd::NO_DICTIONARY)!!;
		defer alloc::free(mem, one.ptr);
		assert(mem::equals(one, job.output));
	}
	free_outputs(&jobs);
}

// ---------------------------------------------------------------------------------------------------- C3 only

fn void nothing_to_compress_is_no_error() @test
{
	zstd::Context zs;
	defer zs.free();
	compressor::run(mem, &zs, null, {})!!;
	compressor::run_on_threads(mem, &zs, null, {}, 0)!!;
}

fn void an_unknown_dictionary_fails_before_anything_is_compressed() @test
{
	zstd::Context zs;
	defer zs.free();
	Job[2] jobs = { { .data = "first file", .dictionary = zstd::NO_DICTIONARY }, { .data = "second", .dictionary = "zs.zsdic" } };
	assert(@catch(compressor::run(mem, &zs, null, &jobs)) == zstd::UNKNOWN_DICTIONARY);
	foreach (job : jobs) assert(!job.succeeded() && !job.failure);
}

// ---------------------------------------------------------------------------------------------------- parity with Zig

struct ZigOutput @local
{
	String romfs_path;
	usz unpacked_length;
	usz compressed_length;
	String compressed_sha256;
}

// The Zig program's outputs. Between them: three dictionaries' worth (pack.zsdic, zs.zsdic, none), files below and
// above the cache's MIN_SIZE (32 KiB), and sizes from 20 bytes to 11 MB.
const ZigOutput[13] ZIG_OUTPUTS @local = {
	{ "Pack/AI.Global.Product.111.pack.zs", 11385764, 2027053, "0e4f363194aa345a2ec8f20b4635444f6de4dbe672d3fde40e2caead25110165" },
	{ "Pack/DemoPalette.pack.zs", 2278332, 196023, "3cb62e663508d3d4d6cccde67f1d7a357350d9230d2cbca3355ba5999de933cb" },
	{ "Pack/Bootup.Nin_Ounce_NVN2.pack.zs", 675656, 110859, "4b866d5ff466627c6bf5fc356c7e14312426535da820f984476f2fbed2e22fab" },
	{ "Mals/USen.Product.110.sarc.zs", 2373416, 606461, "2b19bf71d3947abbe136a6b3848cfa35ff61db227f7308498164eef624ba5540" },
	{ "GameData/GameDataList.Product.110.byml.zs", 1462888, 368522, "a75f314de678c05fb276a9fb8ae395d268843d44c7bd513bc2e7fe0158269d9f" },
	{ "RSDB/ActorInfo.Product.111.rstbl.byml.zs", 1934492, 362281, "38a837da2fa45b65cfe66b7fd617fc35d1d0455ad62e4a48a29e1f0cc2f9d93e" },
	{ "Banc/BancBasedResource/AlternativeAnchor.byml.zs", 20, 30, "d92ca977fef9a82b7a6f4278a22299d7e814cda7f28d7003dcb93f8f9209f83c" },
	{ "Banc/BancBasedResource/GmdReset.byml.zs", 11104, 6417, "b2818e71e8e1856e48bc047d0afa4c626642a0228d2fdf71479a0c93af3039f4" },
	{ "Model/Animal_Butterfly.Animal_Butterfly.bfres.zs", 131792, 36366, "54e015aeee1deed559b2ea18c590f3851a937d5fe01ab03d0e4d93c0797469b6" },
	{ "Tex/2dVolume_Texture_00_Dst.bntx.zs", 28784, 20664, "f88485487150c057439eb39e0b1a7c1bbcaa15a0db185fd9e2f2466a7179ddc3" },
	{ "Event/EventFlow/ActionGuide.bfevfl.zs", 20160, 3326, "3f871271048e3a9168253e6a573d4dc648185404969ee30c47f81b7f104b868a" },
	{ "Event/EventFlow/AllSage.bfevfl.zs", 69648, 11042, "824fc486c39ca63a2a8e7544b94daa3b7f7bfaeb85d5aafb1d574b23d6186b81" },
	{ "System/HeapSize/Product.Nin_Ounce_NVN2.HeapDef.byml.zs", 3596, 1464, "f30867ac8515fa91836670d301222a696edb6ec938025b43d025ee2578375b9b" },
};

<* Every job came out as the Zig program's; frees the outputs for the next run. *>
fn void expect_zig_outputs(Job[] jobs) @local
{
	foreach (index, &job : jobs)
	{
		assert(job.succeeded() && !job.failure, "%s failed: %s", ZIG_OUTPUTS[index].romfs_path, job.failure);
		assert(job.output.len == ZIG_OUTPUTS[index].compressed_length, "%s: length %d", ZIG_OUTPUTS[index].romfs_path, job.output.len);
		assert(sha256_hex_is(job.output, ZIG_OUTPUTS[index].compressed_sha256), "%s: other bytes", ZIG_OUTPUTS[index].romfs_path);
	}
	free_outputs(jobs);
}

fn void romfs_files_compress_as_in_zig_on_any_thread_count_with_and_without_the_cache() @test => @pool()
{
	char[] zsdic_pack = read_romfs_file("Pack/ZsDic.pack.zs");
	if (!zsdic_pack.ptr) return;
	defer alloc::free(mem, zsdic_pack.ptr);
	zstd::Context zs;
	zs.init(mem, zsdic_pack)!!;
	defer zs.free();

	Job[ZIG_OUTPUTS.len] jobs;
	foreach (index, &job : jobs)
	{
		char[] game_file = read_romfs_file(ZIG_OUTPUTS[index].romfs_path);
		assert(game_file.ptr, "missing %s", ZIG_OUTPUTS[index].romfs_path);
		defer alloc::free(mem, game_file.ptr);
		zstd::Decompressed unpacked = zs.decompress(mem, game_file)!!;
		assert(unpacked.data.len == ZIG_OUTPUTS[index].unpacked_length);
		*job = { .data = unpacked.data, .dictionary = unpacked.dictionary };
	}
	defer foreach (job : jobs) alloc::free(mem, job.data.ptr);

	// without the cache: one thread, the program's own count, and more threads than this computer may have cores
	compressor::run_on_threads(mem, &zs, null, &jobs, 1)!!;
	expect_zig_outputs(&jobs);
	compressor::run(mem, &zs, null, &jobs)!!;
	expect_zig_outputs(&jobs);
	compressor::run_on_threads(mem, &zs, null, &jobs, 8)!!;
	expect_zig_outputs(&jobs);

	// with a cache: first empty (8 files are big enough to be stored), then holding them all, then on one thread
	String app_folder = make_scratch_app_folder(tmem, "romfs");
	defer (void)fs::delete_tree(app_folder);
	FileCache cache;
	cache.init(mem, app_folder)!!;
	defer cache.free();
	compressor::run_on_threads(mem, &zs, &cache, &jobs, 8)!!;
	expect_zig_outputs(&jobs);
	assert(cache.hits == 0 && cache.misses == 8 && !cache.has_warning());
	compressor::run(mem, &zs, &cache, &jobs)!!;
	expect_zig_outputs(&jobs);
	assert(cache.hits == 8 && cache.misses == 8 && !cache.has_warning());
	compressor::run_on_threads(mem, &zs, &cache, &jobs, 1)!!;
	expect_zig_outputs(&jobs);
	assert(cache.hits == 16 && cache.misses == 8 && cache.replaced == 0);
}
