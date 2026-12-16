// The file cache (always on since 0.7.3): compressed mod files kept between seeds. Zig: src/generator/filecache.zig.
//
// Most of a seed's time goes to compressing the patched files again (zstd level 16 with the game's dictionaries);
// reading the game, from a .nup or an extracted romfs, is a small part of it. Many patched files come out the same
// from one seed to the next with the same settings: the message archive of every language, most event flows and
// stage files. So every compressed file is also stored in `<program folder>/cache/zs`, named by the SHA-256 of
// what it was made from, and when the same uncompressed bytes come up again the stored file is used instead.
//
// The mod is byte for byte the same with or without the cache: a file is only taken from the cache when it
// decompresses to exactly the bytes it stands for (so a damaged or foreign file is never used, it's made again),
// and the key includes everything else that decides the compressed bytes (the level, the dictionary and the zstd
// library's version). Nothing here can make a seed fail: if the cache can't be read or written, files are
// compressed as without it, and `warning` says why.
//
// Finished files (since 0.8.5): a patch whose output is the same on every seed and costly to make (the title screen
// subtitle drawn into the 244 MB Common texture archive, titlelogo) can keep its finished compressed file here
// too, under a key of what decides it (the original file's identity, the drawing, the zstd level, dictionaries and
// library version) instead of the unpacked bytes. A later seed copies it into the mod without unpacking the
// original, patching it or compressing anything. Each is one `<key>.ready` file: a header (below) and the
// compressed bytes. The header repeats the key and keeps the compressed bytes' length and BLAKE3, so a damaged,
// cut-short or renamed file is never used (it is deleted and the patch runs as without it). It also keeps the
// unpacked lengths the size table needs, since the finished file is never unpacked.
//
// The folder, the file names and both file layouts are exactly the Zig version's: a cache made by either program is
// used by the other.
module goggles::generator::filecache;
import goggles::core::fs, goggles::core::hash, goggles::core::bytes, goggles::formats::zstd;
import goggles::platform::sha256_hardware;
import std::thread, std::atomic::types, std::collections::list, std::sort, std::io;

<* The cache's folder inside the program's folder. *>
const String FOLDER_NAME = "cache";
<* Its compressed files, in a subfolder so later kinds of cached data get their own. *>
const String COMPRESSED_FILES_FOLDER @private = "zs";
<* Files smaller than this compress in about a millisecond, about what a cache lookup costs: they aren't cached. *>
const usz MIN_SIZE = 32 * 1024;
<*
 The cache is kept under this size; when it grows past it, the files used longest ago are deleted until it is
 back under three quarters of it (so it isn't trimmed again on every seed).
*>
const ulong SIZE_LIMIT = 1024 * 1024 * 1024;
<*
 Raised when the key's layout changes, or the same inputs start to compress to other bytes, so old files are never
 mistaken for new ones. ("2": files from zstd::LARGE_FILE_SIZE up are compressed on zstd's worker threads.)
*>
const String KEY_VERSION @private = "2";

<* The extension of a compressed file. *>
const String COMPRESSED_EXTENSION = ".zs";
<* The extension of a finished file (see the top of the file). *>
const String FINISHED_EXTENSION = ".ready";
<* The first bytes of a finished file; the last character is the header layout's version. *>
const String FINISHED_MAGIC = "GOGREAD1";
<*
 magic (8) | key (32) | unpacked length (u64) | original's unpacked length (u64) | compressed length (u64) |
 BLAKE3 of the compressed bytes (32), numbers little-endian, then the compressed bytes
*>
const usz FINISHED_HEADER_SIZE = FINISHED_MAGIC.len + hash::DIGEST_SIZE + 3 * 8 + hash::DIGEST_SIZE;
const usz FINISHED_LENGTHS_OFFSET @private = FINISHED_MAGIC.len + hash::DIGEST_SIZE;

<* A cache key: the SHA-256 of what a file was made from. *>
alias CacheKey = char[hash::DIGEST_SIZE];

<* A patched file's finished compressed bytes, with the unpacked lengths the size table needs. Zig: FinishedFile. *>
struct FinishedFile
{
	<* the file as it goes into the mod *>
	char[] compressed;
	<* the length of the patched file unpacked *>
	ulong unpacked_length;
	<* the length of the game's original unpacked (what the size table's entry was made for) *>
	ulong original_unpacked_length;
}

<*
 The cache of one seed. Zig: FileCache.

 Set up with `init` and released with `free`; never copy it after `init` (`warning` points into its own buffer).
 Safe to use from several threads at once: the counters, the warning and making the folder happen under `lock`.
 Reading and checking a cached file, compressing and writing one don't need it, so the threads still work side by side.
*>
struct FileCache
{
	Allocator allocator;
	<* <program folder>/cache/zs (owned, from `allocator`) *>
	String dir;
	<* files taken from the cache / compressed and stored *>
	usz hits;
	usz misses;
	<* files in the cache that didn't match what their name stands for (made again) *>
	usz replaced;
	<* finished files taken from the cache / stored (load_finished, store_finished) *>
	usz finished_reused;
	usz finished_stored;
	<*
	 Set once the folder can't be made or a file can't be written: the cache is left alone for the rest of the
	 seed and this says why (for the log). The null String (ptr null) while the cache works; Zig: null.
	*>
	String warning;
	char[600] warning_buffer;
	bool made_dir;
	Mutex lock;
	<* numbers the temporary files of stores, so no two are named alike *>
	Atomic{ulong} next_temporary;
}

<*
 A cache in `<app_dir>/cache/zs`. Nothing is created until the first file is stored. Zig: FileCache.init.
 Fails only when the system can't make the lock.
*>
fn void? FileCache.init(&self, Allocator allocator, String app_dir)
{
	*self = {
		.allocator = allocator,
		.dir = fs::join(allocator, app_dir, FOLDER_NAME, COMPRESSED_FILES_FOLDER),
	};
	if (catch failure = self.lock.init())
	{
		alloc::free(allocator, self.dir.ptr);
		self.dir = {};
		return failure~;
	}
}

<* Releases the folder's path and the lock. (Zig kept both in the seed's arena.) *>
fn void FileCache.free(&self)
{
	self.lock.destroy();
	alloc::free(self.allocator, self.dir.ptr);
	self.dir = {};
}

<* True once the cache is off for this seed (`warning` says why). *>
fn bool FileCache.has_warning(&self) => self.warning.ptr != null;

<*
 `data` compressed with `dictionary` (zstd::NO_DICTIONARY: none), as `zs.compress` makes it: from the cache when it
 holds this file, else compressed (in `reusable`'s context, null: a new one) and stored. Allocated with `allocator`.
 Safe to call from several threads at once (each with its own `reusable`). Zig: compress.
*>
fn char[]? FileCache.compress(&self, Allocator allocator, zstd::Context* zs, char[] data, String dictionary, zstd::ReusableCompression* reusable)
{
	if (data.len < MIN_SIZE || self.is_off()) return zs.compress_reusing(allocator, data, dictionary, reusable);

	CacheKey key = key_of(data, dictionary);
	String path = self.path_for(allocator, key, COMPRESSED_EXTENSION);
	defer alloc::free(allocator, path.ptr);

	if (try cached = fs::read_all(allocator, path))
	{
		bool? same = matches(allocator, zs, cached, data, dictionary);
		if (catch failure = same)
		{
			alloc::free(allocator, cached.ptr);
			return failure~;
		}
		if (same)
		{
			self.count(&self.hits);
			// why: trimming deletes the files used longest ago, so a file in use is marked as just used
			(void)fs::touch(path);
			return cached;
		}
		alloc::free(allocator, cached.ptr);
		self.count(&self.replaced);
		// deleted, so the new copy can take its name (store never replaces a file that's there)
		self.remove_damaged(path);
	}

	self.count(&self.misses);
	char[] compressed = zs.compress_reusing(allocator, data, dictionary, reusable)!;
	self.store(allocator, path, compressed);
	return compressed;
}

<*
 The finished file stored under `key` (allocated with `allocator`: free `compressed`'s file with
 `free_finished`), or NOT_CACHED when there is none or it doesn't check out (then it is deleted, so the caller's
 new one can take its name). Zig: loadFinished (null there). The only other fault is fs::OUT_OF_MEMORY (a file too
 large to hold), which Zig passed on as OutOfMemory too.
*>
fn FinishedFile? FileCache.load_finished(&self, Allocator allocator, CacheKey key)
{
	if (self.is_off()) return NOT_CACHED~;
	String path = self.finished_path(allocator, key);
	defer alloc::free(allocator, path.ptr);
	char[]? read = fs::read_all(allocator, path);
	if (catch failure = read)
	{
		if (failure == fs::OUT_OF_MEMORY) return failure~;
		return NOT_CACHED~; // not there yet (or unreadable): made as without the cache
	}
	char[] stored = read;
	FinishedFile? finished = parse_finished(stored, key);
	if (catch finished)
	{
		alloc::free(allocator, stored.ptr);
		self.count(&self.replaced);
		self.remove_damaged(path);
		return NOT_CACHED~;
	}
	self.count(&self.finished_reused);
	// why: trimming deletes the files used longest ago, so a file in use is marked as just used
	(void)fs::touch(path);
	return finished;
}

<*
 Frees what `load_finished` returned (the whole stored file, of which `compressed` is the tail). Zig freed it with
 the step's arena.
*>
fn void free_finished(Allocator allocator, FinishedFile finished)
{
	if (finished.compressed.ptr) alloc::free(allocator, finished.compressed.ptr - FINISHED_HEADER_SIZE);
}

<* Keeps `finished` under `key` for later seeds. Never fails: when it can't be written, `warning` says why. Zig: storeFinished. *>
fn void FileCache.store_finished(&self, Allocator allocator, CacheKey key, FinishedFile finished)
{
	if (self.is_off()) return;
	String path = self.finished_path(allocator, key);
	defer alloc::free(allocator, path.ptr);
	char[] file_bytes = build_finished(allocator, key, finished);
	defer alloc::free(allocator, file_bytes.ptr);
	if (self.store(allocator, path, file_bytes)) self.count(&self.finished_stored);
}

<* `<dir>/<key in hex>.ready`, allocated with `allocator`. Zig: finishedPath (private there; public for the tests). *>
fn String FileCache.finished_path(&self, Allocator allocator, CacheKey key)
{
	return self.path_for(allocator, key, FINISHED_EXTENSION);
}

<* `<dir>/<key in hex><extension>`, allocated with `allocator`. *>
fn String FileCache.path_for(&self, Allocator allocator, CacheKey key, String extension)
{
	char[hash::DIGEST_SIZE * 2] key_hex = hash::hex_lower(key);
	char[hash::DIGEST_SIZE * 2 + 8] name_buffer;
	name_buffer[:key_hex.len] = key_hex[..];
	name_buffer[key_hex.len:extension.len] = extension[..];
	return fs::join(allocator, self.dir, (String)name_buffer[:key_hex.len + extension.len]);
}

<* Why load_finished found nothing to use (Zig returned null). *>
excuse NOT_CACHED;

fn bool FileCache.is_off(&self)
{
	self.lock.lock();
	defer self.lock.unlock();
	return self.has_warning();
}

fn void FileCache.count(&self, usz* counter)
{
	self.lock.lock();
	defer self.lock.unlock();
	(*counter)++;
}

fn void FileCache.remove_damaged(&self, String path)
{
	self.lock.lock();
	defer self.lock.unlock();
	(void)fs::delete_file(path);
}

<*
 True when the file was written (false: one is there already, or the cache is off and `warning` says why).

 The file is written outside the lock. Why: with it inside, the threads took turns writing (0.8.5
 measurement: a new seed's 146 stored files kept the other threads waiting 0.54 s in all, while compressing
 them took 0.24 s on 24 threads). Only making the folder and the warning are under the lock.
*>
fn bool FileCache.store(&self, Allocator allocator, String path, char[] contents)
{
	if (!self.ready_to_store()) return false;
	// why: two files of one seed can be the same (the US and EU English text): the first one stored is enough
	if (fs::is_file(path)) return false;
	// through a temporary file of this call's own (so two threads storing the same file never write into one):
	// a seed stopped halfway never leaves half a file under a real name. Its name ends in ".tmp", so trim
	// deletes one left behind.
	ulong temporary_number = self.next_temporary.add(1, RELAXED);
	String temporary_path = string::format(allocator, "%s.%d.tmp", path, temporary_number);
	defer alloc::free(allocator, temporary_path.ptr);
	if (catch failure = fs::write_all(temporary_path, contents))
	{
		(void)fs::delete_file(temporary_path);
		self.warn_under_lock("couldn't write to", failure);
		return false;
	}
	if (catch failure = fs::rename(temporary_path, path))
	{
		(void)fs::delete_file(temporary_path);
		// another thread stored the same file first (and its copy may be open for reading): that one is kept
		if (fs::is_file(path)) return false;
		self.warn_under_lock("couldn't write to", failure);
		return false;
	}
	return true;
}

<* False when the cache is off; else its folder exists (made on the first store). *>
fn bool FileCache.ready_to_store(&self)
{
	self.lock.lock();
	defer self.lock.unlock();
	if (self.has_warning()) return false;
	if (!self.made_dir)
	{
		if (catch failure = fs::make_path(self.dir))
		{
			self.set_warning("couldn't create", failure);
			return false;
		}
		self.made_dir = true;
	}
	return true;
}

fn void FileCache.warn_under_lock(&self, String what, fault failure)
{
	self.lock.lock();
	defer self.lock.unlock();
	if (!self.has_warning()) self.set_warning(what, failure);
}

<*
 Keeps why the cache stopped (in the cache's own buffer: the step's memory is cleared after each file), as
 "<what> <dir> (<Zig's error name>)", or a short text when that doesn't fit the buffer.
*>
fn void FileCache.set_warning(&self, String what, fault failure)
{
	char[]? written = io::bprintf(&self.warning_buffer, "%s %s (%s)", what, self.dir, zig_error_name(failure));
	if (catch written)
	{
		self.warning = "the cache folder couldn't be used";
		return;
	}
	self.warning = (String)written;
}

<* The name Zig's @errorName gave the same failure (fs only returns these), so the log reads the same. *>
fn String zig_error_name(fault failure) @private
{
	switch (failure)
	{
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		default: return "IoFailed";
	}
}

struct CacheEntry @private
{
	String path;
	ulong size;
	int128 modified_nanoseconds;
	<* its place in the folder listing: ties in time keep that order, as Zig's stable sort did *>
	sz listing_index;
}

fn int compare_entries_by_time(CacheEntry* first, CacheEntry* second) @private
{
	if (first.modified_nanoseconds != second.modified_nanoseconds)
	{
		return first.modified_nanoseconds < second.modified_nanoseconds ? -1 : 1;
	}
	if (first.listing_index == second.listing_index) return 0;
	return first.listing_index < second.listing_index ? -1 : 1;
}

<*
 Deletes the files used longest ago while the cache is over SIZE_LIMIT, and any temporary file left by a
 seed that was stopped. Only worth calling after files were stored (`misses > 0` or `finished_stored > 0`).
 Zig: trim (it took an allocator for its scratch arena; this uses scratch memory).
*>
fn void FileCache.trim(&self)
{
	@pool()
	{
		String[]? listed = fs::list_dir(tmem, self.dir);
		if (catch listed) return;
		String[] names = listed;
		List{CacheEntry} entries;
		entries.init(tmem);
		ulong total = 0;
		foreach (name : names)
		{
			String path = fs::join(tmem, self.dir, name);
			if (name.ends_with(".tmp"))
			{
				(void)fs::delete_file(path);
				continue;
			}
			if (!name.ends_with(COMPRESSED_EXTENSION) && !name.ends_with(FINISHED_EXTENSION)) continue;
			ulong? size = fs::file_size(path);
			if (catch size) continue;
			int128? modified = fs::modified_time(path);
			if (catch modified) continue;
			entries.push({ .path = path, .size = size, .modified_nanoseconds = modified, .listing_index = entries.len() });
			total += size;
		}
		if (total <= SIZE_LIMIT) return;

		// oldest first; a sort keyed on (time, listing place) orders like Zig's stable std.mem.sort on time alone
		CacheEntry[] oldest_first = entries.array_view();
		sort::quicksort(oldest_first, &compare_entries_by_time);
		ulong target = SIZE_LIMIT / 4 * 3;
		foreach (entry : oldest_first)
		{
			if (total <= target) break;
			if (catch fs::delete_file(entry.path)) continue;
			total -= entry.size;
		}
	};
}

<*
 What a compressed file is named by: everything that decides its bytes. `zs.compress` gives the same output for
 the same data, level, dictionary and library version, so equal keys mean an equal file.
 Zig: keyOf (private there; public for the tests).
*>
fn CacheKey key_of(char[] data, String dictionary)
{
	// the SHA instructions when the processor has them: this hashes every cached file (32 KB and up), the largest 244 MB
	Sha256Hasher hasher;
	hasher.init();
	// The longest head is 17 + 1 ("2") + 7 + 11 (any CInt level) + 6 + 10 (any uint version) + 6 = 58 bytes, under
	// the buffer's 64, so this never fails: the `!!` can't trigger.
	char[64] head_buffer;
	char[] head = io::bprintf(&head_buffer, "goggles-zs-cache %s|level %d|zstd %d|dict ", KEY_VERSION, zstd::LEVEL, zstd::library_version())!!;
	hasher.update(head);
	// why: the length goes first, so a dictionary name can never run into the data and make two inputs look alike
	char[8] length_bytes;
	bytes::put_u64(&length_bytes, 0, (ulong)dictionary.len);
	hasher.update(&length_bytes);
	hasher.update(dictionary);
	hasher.update(dictionary.ptr == null ? "\x00" : "\x01");
	bytes::put_u64(&length_bytes, 0, (ulong)data.len);
	hasher.update(&length_bytes);
	hasher.update(data);
	return hasher.final();
}

<* A finished file's bytes: the header, then `finished.compressed`. Allocated with `allocator`. Zig: buildFinished. *>
fn char[] build_finished(Allocator allocator, CacheKey key, FinishedFile finished)
{
	char[] file_bytes = alloc::alloc_array(allocator, char, FINISHED_HEADER_SIZE + finished.compressed.len);
	file_bytes[:FINISHED_MAGIC.len] = FINISHED_MAGIC[..];
	file_bytes[FINISHED_MAGIC.len:hash::DIGEST_SIZE] = key[..];
	bytes::put_u64(file_bytes, FINISHED_LENGTHS_OFFSET, finished.unpacked_length);
	bytes::put_u64(file_bytes, FINISHED_LENGTHS_OFFSET + 8, finished.original_unpacked_length);
	bytes::put_u64(file_bytes, FINISHED_LENGTHS_OFFSET + 16, (ulong)finished.compressed.len);
	file_bytes[FINISHED_LENGTHS_OFFSET + 24:hash::DIGEST_SIZE] = hash::blake3_digest(finished.compressed)[..];
	file_bytes[FINISHED_HEADER_SIZE..] = finished.compressed[..];
	return file_bytes;
}

<*
 The finished file in `stored` (pointing into it), or NOT_CACHED when it isn't one made under `key`: a wrong magic
 or key, a length that doesn't match (cut short), or compressed bytes whose BLAKE3 differs (damaged).
 Zig: parseFinished (private there; public for the tests).
*>
fn FinishedFile? parse_finished(char[] stored, CacheKey key)
{
	if (stored.len < FINISHED_HEADER_SIZE) return NOT_CACHED~;
	if (!mem::equals(stored[:FINISHED_MAGIC.len], (char[])FINISHED_MAGIC)) return NOT_CACHED~;
	if (!mem::equals(stored[FINISHED_MAGIC.len:hash::DIGEST_SIZE], key[..])) return NOT_CACHED~;
	// the header is FINISHED_HEADER_SIZE long (checked above), so these reads are inside it
	ulong unpacked_length = bytes::u64_at(stored, FINISHED_LENGTHS_OFFSET)!!;
	ulong original_unpacked_length = bytes::u64_at(stored, FINISHED_LENGTHS_OFFSET + 8)!!;
	ulong compressed_length = bytes::u64_at(stored, FINISHED_LENGTHS_OFFSET + 16)!!;
	char[] compressed_digest = stored[FINISHED_LENGTHS_OFFSET + 24:hash::DIGEST_SIZE];
	char[] compressed = stored[FINISHED_HEADER_SIZE..];
	if ((ulong)compressed.len != compressed_length) return NOT_CACHED~;
	CacheKey actual_digest = hash::blake3_digest(compressed);
	if (!mem::equals(actual_digest[..], compressed_digest)) return NOT_CACHED~;
	return { .compressed = compressed, .unpacked_length = unpacked_length, .original_unpacked_length = original_unpacked_length };
}

<*
 Does `cached` decompress to exactly `data`, with the same dictionary? (Decompressing takes a few milliseconds,
 far less than compressing at level 16.) Fails only when out of memory. Zig: matches.
*>
fn bool? matches(Allocator allocator, zstd::Context* zs, char[] cached, char[] data, String dictionary) @private
{
	zstd::Decompressed? decompressed = zs.decompress(allocator, cached);
	if (catch failure = decompressed)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return false; // damaged, or made with a dictionary this game doesn't have
	}
	defer alloc::free(allocator, decompressed.data.ptr);
	bool same_dictionary;
	if (dictionary.ptr != null)
	{
		same_dictionary = decompressed.dictionary.ptr != null && decompressed.dictionary == dictionary;
	}
	else
	{
		same_dictionary = decompressed.dictionary.ptr == null;
	}
	return same_dictionary && mem::equals(decompressed.data, data);
}
