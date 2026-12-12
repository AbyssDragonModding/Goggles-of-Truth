// zstd with the game's dictionaries (Pack/ZsDic.pack.zs), over the vendored C library (vendor/zstd).
// Translated from the Zig src/formats/zstd.zig (release 0.8.9).
//
// Almost every file of the romfs ends in .zs: a zstd frame made with one of the dictionaries in ZsDic.pack.zs (a SARC
// of .zsdic files). The frame header names the dictionary by its ID, so decompressing looks it up; writing a patched
// file uses the dictionary the original was made with (its name is kept with the file).
//
// Compressed files go into the seed's romfs, so they must come out byte for byte as the Zig build wrote them: the same
// zstd 1.5.7 sources built with the same macros (project.json "c-sources"/"cflags", copied from build.zig buildZstd),
// the same level (16), the same dictionaries and the same worker-thread rule for large files.
//
// Faults: malformed data returns bytes::INVALID_DATA (Zig error.InvalidData), a frame or file naming a dictionary the
// game doesn't have returns UNKNOWN_DICTIONARY, a zstd compression error COMPRESS_FAILED, and a zstd context or
// dictionary zstd could not allocate mem::OUT_OF_MEMORY. Memory from C3 allocators never fails (they stop the program).
module goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::threads;
import goggles::formats::sarc;
import std::collections::list;
import std::bits;

<* A frame or a patched file names a dictionary ZsDic.pack.zs doesn't have. Zig: error.UnknownDictionary. *>
excuse UNKNOWN_DICTIONARY;
<* zstd reported an error while compressing. Zig: error.CompressFailed. *>
excuse COMPRESS_FAILED;

// ---------------------------------------------------------------------------------------------------- the C API
// Declared by hand (the few functions used), as in Zig, so no C header is translated at build time.

typedef ZstdDecompressionContext @private = void;
typedef ZstdCompressionContext @private = void;
typedef ZstdDecompressionDictionary @private = void;
typedef ZstdCompressionDictionary @private = void;

struct ZstdInBuffer @private
{
	void* src;
	usz size;
	usz pos;
}

struct ZstdOutBuffer @private
{
	void* dst;
	usz size;
	usz pos;
}

extern fn ZstdDecompressionContext* zstd_create_dctx() @cname("ZSTD_createDCtx") @local;
extern fn usz zstd_free_dctx(ZstdDecompressionContext* dctx) @cname("ZSTD_freeDCtx") @local;
extern fn ZstdCompressionContext* zstd_create_cctx() @cname("ZSTD_createCCtx") @local;
extern fn usz zstd_free_cctx(ZstdCompressionContext* cctx) @cname("ZSTD_freeCCtx") @local;
extern fn ZstdDecompressionDictionary* zstd_create_ddict(void* dict, usz size) @cname("ZSTD_createDDict") @local;
extern fn usz zstd_free_ddict(ZstdDecompressionDictionary* ddict) @cname("ZSTD_freeDDict") @local;
extern fn ZstdCompressionDictionary* zstd_create_cdict(void* dict, usz size, CInt level) @cname("ZSTD_createCDict") @local;
extern fn usz zstd_free_cdict(ZstdCompressionDictionary* cdict) @cname("ZSTD_freeCDict") @local;
extern fn CUInt zstd_get_dict_id_from_dict(void* dict, usz size) @cname("ZSTD_getDictID_fromDict") @local;
extern fn CUInt zstd_get_dict_id_from_frame(void* src, usz size) @cname("ZSTD_getDictID_fromFrame") @local;
extern fn CULongLong zstd_get_frame_content_size(void* src, usz size) @cname("ZSTD_getFrameContentSize") @local;
extern fn usz zstd_dctx_ref_ddict(ZstdDecompressionContext* dctx, ZstdDecompressionDictionary* ddict) @cname("ZSTD_DCtx_refDDict") @local;
extern fn usz zstd_decompress_stream(ZstdDecompressionContext* dctx, ZstdOutBuffer* output, ZstdInBuffer* input) @cname("ZSTD_decompressStream") @local;
extern fn usz zstd_compress_bound(usz size) @cname("ZSTD_compressBound") @local;
extern fn usz zstd_compress_cctx(ZstdCompressionContext* cctx, void* dst, usz capacity, void* src, usz size, CInt level) @cname("ZSTD_compressCCtx") @local;
extern fn usz zstd_compress_using_cdict(ZstdCompressionContext* cctx, void* dst, usz capacity, void* src, usz size, ZstdCompressionDictionary* cdict) @cname("ZSTD_compress_usingCDict") @local;
extern fn usz zstd_cctx_set_parameter(ZstdCompressionContext* cctx, CInt parameter, CInt value) @cname("ZSTD_CCtx_setParameter") @local;
extern fn usz zstd_cctx_ref_cdict(ZstdCompressionContext* cctx, ZstdCompressionDictionary* cdict) @cname("ZSTD_CCtx_refCDict") @local;
extern fn usz zstd_compress2(ZstdCompressionContext* cctx, void* dst, usz capacity, void* src, usz size) @cname("ZSTD_compress2") @local;
extern fn CUInt zstd_is_error(usz code) @cname("ZSTD_isError") @local;
extern fn CUInt zstd_version_number() @cname("ZSTD_versionNumber") @local;

<*
 The zstd library's version (1.5.7 is 10507). A newer library may compress the same data differently, so the file
 cache keys on it. Zig: libraryVersion.
*>
fn uint library_version()
{
	return zstd_version_number();
}

const CULongLong CONTENT_SIZE_UNKNOWN @private = ~(CULongLong)0;
const CULongLong CONTENT_SIZE_ERROR @private = ~(CULongLong)0 - 1;

<* The compression level of patched files (as the Python version wrote them). Zig: level. *>
const CInt LEVEL = 16;

<*
 Files at least this large are compressed by zstd's own worker threads (compress_large_file). Zig: large_file_size.

 Why: the title screen's Common texture archive is 244 MB unpacked. On one thread at level 16 it took about 6 s, long
 after every other file was done, so it alone set how long a first seed took. zstd splits a file this size into jobs
 of a few MB and compresses them at once. The result is still one ordinary zstd frame, a little larger (the jobs can't
 refer back past their overlap), and the same bytes for any number of workers.
*>
const usz LARGE_FILE_SIZE = 16 * 1024 * 1024;

<* zstd's parameter numbers (ZSTD_cParameter in zstd.h). *>
const CInt PARAMETER_COMPRESSION_LEVEL @private = 100;
const CInt PARAMETER_WORKER_COUNT @private = 400;

macro bool is_zstd_error(usz code) @local => zstd_is_error(code) != 0;

<*
 Shrinks a buffer of which the first `used_length` bytes are filled to exactly that length (Zig's
 `allocator.realloc(out, n) catch out[0..n]`). An empty result keeps its buffer, so the slice can still be freed.
*>
fn char[] shrink_to_used(Allocator allocator, char[] buffer, sz used_length) @local
{
	if (used_length == 0 || used_length == buffer.len) return buffer[:used_length];
	char* shrunk = alloc::realloc(allocator, buffer.ptr, used_length);
	return shrunk[:used_length];
}

<*
 Decompresses one plain zstd stream (no dictionary). The result belongs to `allocator`
 (free with `alloc::free(allocator, data)`). Zig: decompressPlain.
*>
fn char[]? decompress_plain(Allocator allocator, char[] compressed)
{
	return decompress_with_dictionary(allocator, compressed, null);
}

<*
 One thread's zstd compression context, kept from one file to the next. Start it zeroed
 (`ReusableCompression reusable;`) and `free()` it when the thread is done. Zig: ReusableCompression.

 Why: a level-16 context holds tens of MB of tables. Made anew for every file, each compression asked the system for
 that much fresh memory, and on Windows threads that touch new memory at the same time wait on each other: a seed's
 150 compressions on 24 threads overlapped only about 4.6 times (0.8.5 measurement: 6.0 s of work in 1.3 s). zstd
 resets a reused context's parameters for every call, so the output is the same either way.
*>
struct ReusableCompression
{
	ZstdCompressionContext* compression_context;
}

<* Frees the kept context (Zig: deinit). The struct can be used again afterwards. *>
fn void ReusableCompression.free(&self)
{
	if (self.compression_context) zstd_free_cctx(self.compression_context);
	self.compression_context = null;
}

fn ZstdCompressionContext*? ReusableCompression.context(&self)
{
	if (!self.compression_context) self.compression_context = zstd_create_cctx();
	if (!self.compression_context) return mem::OUT_OF_MEMORY~;
	return self.compression_context;
}

<* A compression context from `reusable`, or a new one freed by `release_compression` (null: none to reuse). *>
fn ZstdCompressionContext*? take_compression(ReusableCompression* reusable) @local
{
	if (reusable) return reusable.context();
	ZstdCompressionContext* new_context = zstd_create_cctx();
	if (!new_context) return mem::OUT_OF_MEMORY~;
	return new_context;
}

fn void release_compression(ReusableCompression* reusable, ZstdCompressionContext* compression_context) @local
{
	if (!reusable) zstd_free_cctx(compression_context);
}

<* Compresses without a dictionary. The result belongs to `allocator`. Zig: compressPlain. *>
fn char[]? compress_plain(Allocator allocator, char[] data)
{
	return compress_plain_reusing(allocator, data, null);
}

<* Like compress_plain, in `reusable`'s context (null: a new one). Zig: compressPlainReusing. *>
fn char[]? compress_plain_reusing(Allocator allocator, char[] data, ReusableCompression* reusable)
{
	if ((usz)data.len >= LARGE_FILE_SIZE) return compress_large_file(allocator, data, null, threads::target_thread_count());
	ZstdCompressionContext* compression_context = take_compression(reusable)!;
	defer release_compression(reusable, compression_context);
	char[] compressed = alloc::alloc_array(allocator, char, (sz)zstd_compress_bound(data.len));
	usz compressed_length = zstd_compress_cctx(compression_context, compressed.ptr, compressed.len, data.ptr, data.len, LEVEL);
	if (is_zstd_error(compressed_length))
	{
		alloc::free(allocator, compressed.ptr);
		return COMPRESS_FAILED~;
	}
	return shrink_to_used(allocator, compressed, (sz)compressed_length);
}

<*
 Compresses a large file (LARGE_FILE_SIZE and up) on `worker_count` of zstd's own threads, with `dictionary` (null:
 none). `worker_count` changes only the speed: zstd cuts the jobs by the level's settings, not by the worker count.
 Its own context, freed after: a multithreaded one keeps a worker pool and job buffers that a per-thread
 ReusableCompression has no use for. Zig: compressLarge (private there; public here so the tests can call it).
*>
fn char[]? compress_large_file(Allocator allocator, char[] data, ZstdCompressionDictionary* dictionary, usz worker_count)
{
	ZstdCompressionContext* compression_context = zstd_create_cctx();
	if (!compression_context) return mem::OUT_OF_MEMORY~;
	defer zstd_free_cctx(compression_context);
	if (is_zstd_error(zstd_cctx_set_parameter(compression_context, PARAMETER_COMPRESSION_LEVEL, LEVEL))) return COMPRESS_FAILED~;
	// why at least 1: 0 is zstd's one-thread mode, whose bytes differ from the worker mode's
	CInt workers = (CInt)max((usz)1, min(worker_count, (usz)64));
	if (is_zstd_error(zstd_cctx_set_parameter(compression_context, PARAMETER_WORKER_COUNT, workers))) return COMPRESS_FAILED~;
	if (dictionary)
	{
		if (is_zstd_error(zstd_cctx_ref_cdict(compression_context, dictionary))) return COMPRESS_FAILED~;
	}
	char[] compressed = alloc::alloc_array(allocator, char, (sz)zstd_compress_bound(data.len));
	usz compressed_length = zstd_compress2(compression_context, compressed.ptr, compressed.len, data.ptr, data.len);
	if (is_zstd_error(compressed_length))
	{
		alloc::free(allocator, compressed.ptr);
		return COMPRESS_FAILED~;
	}
	return shrink_to_used(allocator, compressed, (sz)compressed_length);
}

<*
 Decompresses with a dictionary (or none). Streams, so frames without a content size work too, and several frames
 one after another come out as one. Zig: decompressWith.
*>
fn char[]? decompress_with_dictionary(Allocator allocator, char[] compressed, ZstdDecompressionDictionary* dictionary) @local
{
	ZstdDecompressionContext* decompression_context = zstd_create_dctx();
	if (!decompression_context) return mem::OUT_OF_MEMORY~;
	defer zstd_free_dctx(decompression_context);
	if (dictionary)
	{
		if (is_zstd_error(zstd_dctx_ref_ddict(decompression_context, dictionary))) return bytes::INVALID_DATA~;
	}

	CULongLong size_hint = zstd_get_frame_content_size(compressed.ptr, compressed.len);
	if (size_hint == CONTENT_SIZE_ERROR) return bytes::INVALID_DATA~;
	usz capacity = size_hint == CONTENT_SIZE_UNKNOWN ? max((usz)compressed.len * 4, (usz)4096) : (usz)size_hint;
	if (capacity == 0) capacity = 1;

	char[] output_buffer = alloc::alloc_array(allocator, char, (sz)capacity);
	ZstdInBuffer input = { .src = compressed.ptr, .size = compressed.len, .pos = 0 };
	sz written = 0;
	while (true)
	{
		ZstdOutBuffer output = { .dst = output_buffer.ptr + written, .size = (usz)(output_buffer.len - written), .pos = 0 };
		usz result = zstd_decompress_stream(decompression_context, &output, &input);
		if (is_zstd_error(result))
		{
			alloc::free(allocator, output_buffer.ptr);
			return bytes::INVALID_DATA~;
		}
		written += (sz)output.pos;
		if (result == 0 && input.pos == input.size) break; // every frame finished and all input used
		if (written == output_buffer.len)
		{
			sz doubled_length = output_buffer.len * 2;
			char* grown = alloc::realloc(allocator, output_buffer.ptr, doubled_length);
			output_buffer = grown[:doubled_length];
		}
		else if (input.pos == input.size && output.pos == 0)
		{
			// truncated frame: no input left and nothing more comes out
			alloc::free(allocator, output_buffer.ptr);
			return bytes::INVALID_DATA~;
		}
	}
	return shrink_to_used(allocator, output_buffer, written);
}

<* One dictionary of ZsDic.pack.zs. *>
struct Dictionary @private
{
	String name;
	uint id;
	char[] data;
	ZstdDecompressionDictionary* decompression_dictionary;
	<* Made on first use: building a compression dictionary is slow. *>
	ZstdCompressionDictionary* compression_dictionary;
}

alias DictionaryList @private = List{Dictionary};

<*
 The game's dictionaries, loaded from the romfs. Zig: Context.

 A dictionary name is a `String`; "no dictionary" is NO_DICTIONARY (the null slice), as Zig's `?[]const u8` null.
 An empty but non-null name is a name like any other (and unknown), as in Zig.
*>
struct Context
{
	Allocator allocator;
	DictionaryList dictionaries;
}

<* "No dictionary": the null slice (Zig's `null` for `?[]const u8`). Test with `name.ptr == null`. *>
const String NO_DICTIONARY = {};

<* A decompressed .zs file. Zig: Context.Decompressed. *>
struct Decompressed
{
	<* Belongs to the allocator passed to `decompress`. *>
	char[] data;
	<* The name of the dictionary the frame was made with (owned by the Context), or NO_DICTIONARY for none. *>
	String dictionary;
}

<*
 Loads the dictionaries. `zsdic_pack`: the bytes of Pack/ZsDic.pack.zs (compressed, as read from the romfs).
 On a fault the Context holds nothing that needs freeing. Zig: Context.init.
*>
fn void? Context.init(&self, Allocator allocator, char[] zsdic_pack)
{
	*self = { .allocator = allocator };
	self.dictionaries.init(allocator);

	char[]? decompressed = decompress_plain(allocator, zsdic_pack);
	if (catch failure = decompressed)
	{
		self.free();
		return failure~;
	}
	char[] archive = decompressed;
	defer alloc::free(allocator, archive.ptr);
	sarc::EntryList? listed = sarc::list_files(allocator, archive);
	if (catch listed)
	{
		self.free();
		return bytes::INVALID_DATA~;
	}
	sarc::EntryList entries = listed;
	defer entries.free();

	foreach (entry : entries)
	{
		String name = (String)alloc::clone_slice(allocator, entry.name);
		char[] data = alloc::clone_slice(allocator, entry.data);
		ZstdDecompressionDictionary* decompression_dictionary = zstd_create_ddict(data.ptr, data.len);
		if (!decompression_dictionary)
		{
			alloc::free(allocator, name.ptr);
			alloc::free(allocator, data.ptr);
			self.free();
			return bytes::INVALID_DATA~;
		}
		uint id = zstd_get_dict_id_from_dict(data.ptr, data.len);
		self.dictionaries.push({
			.name = name,
			.id = id,
			.data = data,
			.decompression_dictionary = decompression_dictionary,
			.compression_dictionary = null,
		});
	}
}

<* Frees every dictionary. Zig: Context.deinit. *>
fn void Context.free(&self)
{
	foreach (dictionary : self.dictionaries)
	{
		zstd_free_ddict(dictionary.decompression_dictionary);
		if (dictionary.compression_dictionary) zstd_free_cdict(dictionary.compression_dictionary);
		alloc::free(self.allocator, dictionary.name.ptr);
		alloc::free(self.allocator, dictionary.data.ptr);
	}
	self.dictionaries.free();
}

<* The number of dictionaries loaded. *>
fn sz Context.dictionary_count(&self) => self.dictionaries.len();

fn Dictionary* Context.dictionary_by_id(&self, uint id)
{
	foreach (&dictionary : self.dictionaries)
	{
		if (dictionary.id == id) return dictionary;
	}
	return null;
}

fn Dictionary* Context.dictionary_by_name(&self, String name)
{
	foreach (&dictionary : self.dictionaries)
	{
		if (dictionary.name == name) return dictionary;
	}
	return null;
}

<*
 A digest of every dictionary (names and bytes), in their order. Files made with them are only the same when the
 dictionaries are, so a cache of finished files keys on it. XXH3-64 with seed 0, as Zig's std.hash.XxHash3.init(0):
 they are a few hundred KB in all. Zig: dictionariesDigest.

 Zig fed the hasher piece by piece; XXH3 gives the same value for the same bytes however they are fed, so this
 hashes them joined in one buffer.
*>
fn ulong Context.dictionaries_digest(&self)
{
	@pool()
	{
		DString joined;
		joined.init(tmem);
		foreach (dictionary : self.dictionaries)
		{
			// why the lengths: so one dictionary's name can never run into the next one's bytes and look the same
			append_u64_little_endian(&joined, dictionary.name.len);
			joined.append(dictionary.name);
			append_u64_little_endian(&joined, dictionary.data.len);
			joined.append((String)dictionary.data);
		}
		return xxhash3_64((char[])joined.str_view());
	};
}

fn void append_u64_little_endian(DString* text, ulong value) @local
{
	for (int byte_index = 0; byte_index < 8; byte_index++) text.append_char((char)(value >> (byte_index * 8)));
}

<*
 Decompresses a .zs file, with the dictionary its frame names. Zig: Context.decompress.
*>
fn Decompressed? Context.decompress(&self, Allocator allocator, char[] compressed)
{
	uint id = zstd_get_dict_id_from_frame(compressed.ptr, compressed.len);
	if (id == 0)
	{
		return { .data = decompress_plain(allocator, compressed)!, .dictionary = NO_DICTIONARY };
	}
	Dictionary* dictionary = self.dictionary_by_id(id);
	if (!dictionary) return UNKNOWN_DICTIONARY~;
	return { .data = decompress_with_dictionary(allocator, compressed, dictionary.decompression_dictionary)!, .dictionary = dictionary.name };
}

<*
 Builds the compression dictionary for `dictionary_name` now (NO_DICTIONARY: none, nothing to do). Compressing from several
 threads at once is safe once every dictionary they use is prepared: a prepared one is only read (zstd allows one
 CDict to be used by many threads). Zig: Context.prepare.
*>
fn void? Context.prepare(&self, String dictionary_name)
{
	if (!dictionary_name.ptr) return;
	Dictionary* dictionary = self.dictionary_by_name(dictionary_name);
	if (!dictionary) return UNKNOWN_DICTIONARY~;
	if (!dictionary.compression_dictionary)
	{
		dictionary.compression_dictionary = zstd_create_cdict(dictionary.data.ptr, dictionary.data.len, LEVEL);
	}
	if (!dictionary.compression_dictionary) return mem::OUT_OF_MEMORY~;
}

<*
 Compresses a patched file with the dictionary its original used (NO_DICTIONARY: none). The result belongs to `allocator`.
 Zig: Context.compress.
*>
fn char[]? Context.compress(&self, Allocator allocator, char[] data, String dictionary_name)
{
	return self.compress_reusing(allocator, data, dictionary_name, null);
}

<* Like compress, in `reusable`'s context (null: a new one). The bytes are the same either way. Zig: compressReusing. *>
fn char[]? Context.compress_reusing(&self, Allocator allocator, char[] data, String dictionary_name, ReusableCompression* reusable)
{
	if (!dictionary_name.ptr) return compress_plain_reusing(allocator, data, reusable);
	Dictionary* dictionary = self.dictionary_by_name(dictionary_name);
	if (!dictionary) return UNKNOWN_DICTIONARY~;

	// The compression dictionary is built once, on first use. Several threads compress at once only after `prepare`
	// has built every dictionary they use (generator/compressor), so this never runs on two threads at once.
	if (!dictionary.compression_dictionary)
	{
		dictionary.compression_dictionary = zstd_create_cdict(dictionary.data.ptr, dictionary.data.len, LEVEL);
	}
	ZstdCompressionDictionary* compression_dictionary = dictionary.compression_dictionary;
	if (!compression_dictionary) return mem::OUT_OF_MEMORY~;
	if ((usz)data.len >= LARGE_FILE_SIZE)
	{
		return compress_large_file(allocator, data, compression_dictionary, threads::target_thread_count());
	}

	ZstdCompressionContext* compression_context = take_compression(reusable)!;
	defer release_compression(reusable, compression_context);
	char[] compressed = alloc::alloc_array(allocator, char, (sz)zstd_compress_bound(data.len));
	usz compressed_length = zstd_compress_using_cdict(compression_context, compressed.ptr, compressed.len, data.ptr, data.len, compression_dictionary);
	if (is_zstd_error(compressed_length))
	{
		alloc::free(allocator, compressed.ptr);
		return COMPRESS_FAILED~;
	}
	return shrink_to_used(allocator, compressed, (sz)compressed_length);
}

// ---------------------------------------------------------------------------------------------------- XXH3-64
// Zig's std.hash.XxHash3 (seed 0) for dictionaries_digest. The vendored zstd builds xxHash with XXH_NO_XXH3, so
// XXH3 is written out here, following the reference xxHash 0.8 scalar code (default secret, seed 0).

const ulong XXH_PRIME32_1 @private = 0x9E3779B1;
const ulong XXH_PRIME32_2 @private = 0x85EBCA77;
const ulong XXH_PRIME32_3 @private = 0xC2B2AE3D;
const ulong XXH_PRIME64_1 @private = 0x9E3779B185EBCA87;
const ulong XXH_PRIME64_2 @private = 0xC2B2AE3D27D4EB4F;
const ulong XXH_PRIME64_3 @private = 0x165667B19E3779F9;
const ulong XXH_PRIME64_4 @private = 0x85EBCA77C2B2AE63;
const ulong XXH_PRIME64_5 @private = 0x27D4EB2F165667C5;
const ulong XXH_PRIME_MX1 @private = 0x165667919E3779F9;
const ulong XXH_PRIME_MX2 @private = 0x9FB21C651E98DF25;

const usz XXH3_STRIPE_LENGTH @private = 64;
const usz XXH3_SECRET_CONSUME_RATE @private = 8;
const usz XXH3_SECRET_SIZE_MIN @private = 136;
const usz XXH3_MIDSIZE_START_OFFSET @private = 3;
const usz XXH3_MIDSIZE_LAST_OFFSET @private = 17;
const usz XXH3_SECRET_LAST_ACCUMULATE_START @private = 7;
const usz XXH3_SECRET_MERGE_ACCUMULATORS_START @private = 11;

<* xxHash's default 192-byte secret (XXH3_kSecret). *>
const char[192] XXH3_DEFAULT_SECRET @private = {
	0xb8, 0xfe, 0x6c, 0x39, 0x23, 0xa4, 0x4b, 0xbe, 0x7c, 0x01, 0x81, 0x2c, 0xf7, 0x21, 0xad, 0x1c,
	0xde, 0xd4, 0x6d, 0xe9, 0x83, 0x90, 0x97, 0xdb, 0x72, 0x40, 0xa4, 0xa4, 0xb7, 0xb3, 0x67, 0x1f,
	0xcb, 0x79, 0xe6, 0x4e, 0xcc, 0xc0, 0xe5, 0x78, 0x82, 0x5a, 0xd0, 0x7d, 0xcc, 0xff, 0x72, 0x21,
	0xb8, 0x08, 0x46, 0x74, 0xf7, 0x43, 0x24, 0x8e, 0xe0, 0x35, 0x90, 0xe6, 0x81, 0x3a, 0x26, 0x4c,
	0x3c, 0x28, 0x52, 0xbb, 0x91, 0xc3, 0x00, 0xcb, 0x88, 0xd0, 0x65, 0x8b, 0x1b, 0x53, 0x2e, 0xa3,
	0x71, 0x64, 0x48, 0x97, 0xa2, 0x0d, 0xf9, 0x4e, 0x38, 0x19, 0xef, 0x46, 0xa9, 0xde, 0xac, 0xd8,
	0xa8, 0xfa, 0x76, 0x3f, 0xe3, 0x9c, 0x34, 0x3f, 0xf9, 0xdc, 0xbb, 0xc7, 0xc7, 0x0b, 0x4f, 0x1d,
	0x8a, 0x51, 0xe0, 0x4b, 0xcd, 0xb4, 0x59, 0x31, 0xc8, 0x9f, 0x7e, 0xc9, 0xd9, 0x78, 0x73, 0x64,
	0xea, 0xc5, 0xac, 0x83, 0x34, 0xd3, 0xeb, 0xc3, 0xc5, 0x81, 0xa0, 0xff, 0xfa, 0x13, 0x63, 0xeb,
	0x17, 0x0d, 0xdd, 0x51, 0xb7, 0xf0, 0xda, 0x49, 0xd3, 0x16, 0x55, 0x26, 0x29, 0xd4, 0x68, 0x9e,
	0x2b, 0x16, 0xbe, 0x58, 0x7d, 0x47, 0xa1, 0xfc, 0x8f, 0xf8, 0xb8, 0xd1, 0x7a, 0xd0, 0x31, 0xce,
	0x45, 0xcb, 0x3a, 0x8f, 0x95, 0x16, 0x04, 0x28, 0xaf, 0xd7, 0xfb, 0xca, 0xbb, 0x4b, 0x40, 0x7e,
};

fn ulong xxh_read64(char* at) @local
{
	ulong value = 0;
	for (int byte_index = 7; byte_index >= 0; byte_index--) value = (value << 8) | at[byte_index];
	return value;
}

fn ulong xxh_read32(char* at) @local
{
	return (ulong)at[0] | (ulong)at[1] << 8 | (ulong)at[2] << 16 | (ulong)at[3] << 24;
}

fn ulong xxh_rotate_left(ulong value, ulong amount) @local => (value << amount) | (value >> (64 - amount));

fn ulong xxh_multiply_fold_64(ulong left, ulong right) @local
{
	uint128 product = (uint128)left * (uint128)right;
	return (ulong)product ^ (ulong)(product >> 64);
}

fn ulong xxh64_avalanche(ulong hash) @local
{
	hash ^= hash >> 33;
	hash *= XXH_PRIME64_2;
	hash ^= hash >> 29;
	hash *= XXH_PRIME64_3;
	hash ^= hash >> 32;
	return hash;
}

fn ulong xxh3_avalanche(ulong hash) @local
{
	hash ^= hash >> 37;
	hash *= XXH_PRIME_MX1;
	hash ^= hash >> 32;
	return hash;
}

fn ulong xxh3_rrmxmx(ulong hash, ulong length) @local
{
	hash ^= xxh_rotate_left(hash, 49) ^ xxh_rotate_left(hash, 24);
	hash *= XXH_PRIME_MX2;
	hash ^= (hash >> 35) + length;
	hash *= XXH_PRIME_MX2;
	return hash ^ (hash >> 28);
}

fn ulong xxh3_mix_16_bytes(char* input, char* secret) @local
{
	return xxh_multiply_fold_64(xxh_read64(input) ^ xxh_read64(secret), xxh_read64(input + 8) ^ xxh_read64(secret + 8));
}

fn void xxh3_accumulate_stripe(ulong[8]* accumulators, char* input, char* secret) @local
{
	for (usz lane = 0; lane < 8; lane++)
	{
		ulong data_value = xxh_read64(input + lane * 8);
		ulong data_key = data_value ^ xxh_read64(secret + lane * 8);
		(*accumulators)[lane ^ 1] += data_value;
		(*accumulators)[lane] += (data_key & 0xFFFFFFFF) * (data_key >> 32);
	}
}

fn void xxh3_scramble(ulong[8]* accumulators, char* secret) @local
{
	for (usz lane = 0; lane < 8; lane++)
	{
		ulong accumulator = (*accumulators)[lane];
		accumulator ^= accumulator >> 47;
		accumulator ^= xxh_read64(secret + lane * 8);
		accumulator *= XXH_PRIME32_1;
		(*accumulators)[lane] = accumulator;
	}
}

fn ulong xxh3_long(char[] input) @local
{
	char* secret = &XXH3_DEFAULT_SECRET;
	usz secret_size = XXH3_DEFAULT_SECRET.len;
	ulong[8] accumulators = {
		XXH_PRIME32_3, XXH_PRIME64_1, XXH_PRIME64_2, XXH_PRIME64_3,
		XXH_PRIME64_4, XXH_PRIME32_2, XXH_PRIME64_5, XXH_PRIME32_1,
	};
	usz stripes_per_block = (secret_size - XXH3_STRIPE_LENGTH) / XXH3_SECRET_CONSUME_RATE;
	usz block_length = XXH3_STRIPE_LENGTH * stripes_per_block;
	usz block_count = (input.len - 1) / block_length;
	for (usz block = 0; block < block_count; block++)
	{
		for (usz stripe = 0; stripe < stripes_per_block; stripe++)
		{
			xxh3_accumulate_stripe(&accumulators, input.ptr + block * block_length + stripe * XXH3_STRIPE_LENGTH,
				secret + stripe * XXH3_SECRET_CONSUME_RATE);
		}
		xxh3_scramble(&accumulators, secret + secret_size - XXH3_STRIPE_LENGTH);
	}
	// the last partial block, then the last stripe (which may overlap it)
	usz last_stripe_count = ((input.len - 1) - block_length * block_count) / XXH3_STRIPE_LENGTH;
	for (usz stripe = 0; stripe < last_stripe_count; stripe++)
	{
		xxh3_accumulate_stripe(&accumulators, input.ptr + block_count * block_length + stripe * XXH3_STRIPE_LENGTH,
			secret + stripe * XXH3_SECRET_CONSUME_RATE);
	}
	xxh3_accumulate_stripe(&accumulators, input.ptr + input.len - XXH3_STRIPE_LENGTH,
		secret + secret_size - XXH3_STRIPE_LENGTH - XXH3_SECRET_LAST_ACCUMULATE_START);

	ulong result = (ulong)input.len * XXH_PRIME64_1;
	char* merge_secret = secret + XXH3_SECRET_MERGE_ACCUMULATORS_START;
	for (usz pair = 0; pair < 4; pair++)
	{
		result += xxh_multiply_fold_64(accumulators[2 * pair] ^ xxh_read64(merge_secret + 16 * pair),
			accumulators[2 * pair + 1] ^ xxh_read64(merge_secret + 16 * pair + 8));
	}
	return xxh3_avalanche(result);
}

<*
 XXH3 64-bit hash of `input` with seed 0 and the default secret: the value Zig's std.hash.XxHash3.hash(0, input) and
 XxHash3.init(0)/update/final give.
*>
fn ulong xxhash3_64(char[] input)
{
	char* secret = &XXH3_DEFAULT_SECRET;
	usz length = input.len;
	char* bytes = input.ptr;
	if (length == 0) return xxh64_avalanche(xxh_read64(secret + 56) ^ xxh_read64(secret + 64));
	if (length <= 3)
	{
		ulong combined = (ulong)bytes[0] << 16 | (ulong)bytes[length >> 1] << 24 | (ulong)bytes[length - 1]
			| (ulong)length << 8;
		ulong bitflip = (xxh_read32(secret) ^ xxh_read32(secret + 4));
		return xxh64_avalanche(combined ^ bitflip);
	}
	if (length <= 8)
	{
		ulong first = xxh_read32(bytes);
		ulong last = xxh_read32(bytes + length - 4);
		ulong bitflip = xxh_read64(secret + 8) ^ xxh_read64(secret + 16);
		ulong joined = last + (first << 32);
		return xxh3_rrmxmx(joined ^ bitflip, length);
	}
	if (length <= 16)
	{
		ulong bitflip_low = xxh_read64(secret + 24) ^ xxh_read64(secret + 32);
		ulong bitflip_high = xxh_read64(secret + 40) ^ xxh_read64(secret + 48);
		ulong input_low = xxh_read64(bytes) ^ bitflip_low;
		ulong input_high = xxh_read64(bytes + length - 8) ^ bitflip_high;
		ulong accumulator = (ulong)length + bswap(input_low) + input_high + xxh_multiply_fold_64(input_low, input_high);
		return xxh3_avalanche(accumulator);
	}
	if (length <= 128)
	{
		ulong accumulator = (ulong)length * XXH_PRIME64_1;
		if (length > 32)
		{
			if (length > 64)
			{
				if (length > 96)
				{
					accumulator += xxh3_mix_16_bytes(bytes + 48, secret + 96);
					accumulator += xxh3_mix_16_bytes(bytes + length - 64, secret + 112);
				}
				accumulator += xxh3_mix_16_bytes(bytes + 32, secret + 64);
				accumulator += xxh3_mix_16_bytes(bytes + length - 48, secret + 80);
			}
			accumulator += xxh3_mix_16_bytes(bytes + 16, secret + 32);
			accumulator += xxh3_mix_16_bytes(bytes + length - 32, secret + 48);
		}
		accumulator += xxh3_mix_16_bytes(bytes, secret);
		accumulator += xxh3_mix_16_bytes(bytes + length - 16, secret + 16);
		return xxh3_avalanche(accumulator);
	}
	if (length <= 240)
	{
		ulong accumulator = (ulong)length * XXH_PRIME64_1;
		usz round_count = length / 16;
		for (usz round = 0; round < 8; round++) accumulator += xxh3_mix_16_bytes(bytes + 16 * round, secret + 16 * round);
		accumulator = xxh3_avalanche(accumulator);
		for (usz round = 8; round < round_count; round++)
		{
			accumulator += xxh3_mix_16_bytes(bytes + 16 * round, secret + 16 * (round - 8) + XXH3_MIDSIZE_START_OFFSET);
		}
		accumulator += xxh3_mix_16_bytes(bytes + length - 16, secret + XXH3_SECRET_SIZE_MIN - XXH3_MIDSIZE_LAST_OFFSET);
		return xxh3_avalanche(accumulator);
	}
	return xxh3_long(input);
}
