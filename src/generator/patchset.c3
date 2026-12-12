// The files a seed changes: each patch reads the latest version of a file and emits its new bytes.
// Zig: src/generator/patchset.zig.
//
// A file can be patched by several steps (the opening's event flow gets the new-game start, the start items and the
// skipped movie): `read` returns an earlier step's output when there is one, else the game's original. At the end
// every changed file is written to the mod folder, compressed again with its original dictionary, and the resource
// size table grows by however much a file grew.
module goggles::generator::patchset;
import goggles::game::world, goggles::generator::filecache, goggles::formats::zstd, goggles::core::bytes;
import std::collections::map, std::sort;

// ----------------------------------------------------------------------------------------------------- faults
//
// The failure modes of a patch (Zig: PatchError):
//   NOT_AS_EXPECTED        a game file isn't laid out as the patch expects (the Progress failure message says what);
//                          the caller decides whether that stops the seed or only skips the setting
//   bytes::INVALID_DATA    Zig's InvalidData
//   world::GAME_FILES      Zig's GameFiles
//   mem::OUT_OF_MEMORY     Zig's OutOfMemory

<* A game file isn't laid out as the patch expects (Zig: error.NotAsExpected). *>
excuse NOT_AS_EXPECTED;

<* Zig's error name of a patch fault, for messages that print it. *>
fn String patch_fault_name(fault failure)
{
	if (failure == NOT_AS_EXPECTED) return "NotAsExpected";
	if (failure == bytes::INVALID_DATA) return "InvalidData";
	if (failure == world::GAME_FILES) return "GameFiles";
	return "OutOfMemory";
}

// ----------------------------------------------------------------------------------------------- file versions

<* The latest version of a file, as `read` returns it. Zig: Latest. *>
struct Latest
{
	char[] data;
	<* the name of the zstd dictionary the file was made with (zstd::NO_DICTIONARY: not a .zs file, or none) *>
	String dictionary;
}

<* A changed file. Zig: Patched. A zeroed Patched has Zig's defaults (no finished file, no cache key). *>
struct Patched
{
	<* the new bytes, unpacked (empty for a finished file: see `finished`) *>
	char[] data;
	String dictionary;
	<* false for the few files the game reads uncompressed (AINB logic modules, some .bgyml) *>
	bool compressed;
	<* Zig `finished != null`: the file was taken whole from the file cache (emit_finished): written as it is, never compressed again. *>
	bool has_finished;
	filecache::FinishedFile finished;
	<*
	 Zig `store_finished_as != null`, set by `store_when_finished`: once compressed, the file is also kept in the file
	 cache under `store_finished_as`, so a later seed can take it whole (emit_finished).
	*>
	bool has_store_finished_as;
	filecache::CacheKey store_finished_as;
}

<* The file's length unpacked (for the size table). Zig: unpackedLen. *>
fn ulong Patched.unpacked_length(&self)
{
	return self.has_finished ? self.finished.unpacked_length : (ulong)self.data.len;
}

// ----------------------------------------------------------------------------------------------- scratch memory

<* The scratch arena's memory kept for the next step after `end_step` (more is given back to the system). *>
const usz SCRATCH_RETAIN = 64 * 1024 * 1024;
<* Size of a scratch arena page (Zig's ArenaAllocator grows its buffers by itself; DynamicArenaAllocator needs one). *>
const sz SCRATCH_PAGE_SIZE @private = 1024 * 1024;

<*
 Counts the bytes the scratch arena takes for its pages from `child`. The arena only takes pages (acquire) while it
 grows and gives them all back at once in `free`, so the count is what it holds until `forget_all`.
*>
struct PageCounter (Allocator) @private
{
	Allocator child;
	usz held_bytes;
}

fn void*? PageCounter.acquire(&self, sz size, AllocInitType init_type, sz alignment = 0) @dynamic
{
	void* memory = self.child.acquire(size, init_type, alignment)!;
	self.held_bytes += (usz)size;
	return memory;
}

fn void*? PageCounter.resize(&self, void* pointer, sz new_size, sz alignment = 0) @dynamic
{
	// why: not used by DynamicArenaAllocator for its pages; passed through for completeness (the count then stays
	// an estimate, only used to decide when to give memory back)
	return self.child.resize(pointer, new_size, alignment);
}

fn void PageCounter.release(&self, void* pointer, bool aligned) @dynamic
{
	self.child.release(pointer, aligned);
}

<*
 Zig: the `std.heap.ArenaAllocator` patches.zig makes on `gpa` and hands to PatchSet.init. Set up with `init`,
 release with `free`; never copy it after `init` (its allocator points into it).
*>
struct ScratchArena
{
	<* what the arena's pages, and every `file_arena`, come from (Zig: child_allocator) *>
	Allocator child;
	PageCounter page_counter;
	DynamicArenaAllocator arena;
}

fn void ScratchArena.init(&self, Allocator child)
{
	self.child = child;
	self.page_counter = { .child = child };
	self.arena.init(&self.page_counter, SCRATCH_PAGE_SIZE);
}

<* The allocator a step works in. *>
fn Allocator ScratchArena.allocator(&self) => &self.arena;

<* Gives every page back to `child`. The arena can be used again afterwards. Zig: deinit. *>
fn void ScratchArena.free(&self)
{
	self.arena.free();
	self.page_counter.held_bytes = 0;
}

<*
 Frees everything allocated so far, keeping the pages for the next use when they total at most `retain_limit`
 bytes, else giving them all back. Zig: `reset(.{ .retain_with_limit = retain_limit })`, which keeps up to the limit
 even then (DynamicArenaAllocator can only keep all its pages or none).
*>
fn void ScratchArena.reset(&self, usz retain_limit)
{
	if (self.page_counter.held_bytes > retain_limit)
	{
		self.free();
		return;
	}
	self.arena.reset();
}

<* The bytes the arena holds from `child` (for the tests). *>
fn usz ScratchArena.held_bytes(&self) => self.page_counter.held_bytes;

// ----------------------------------------------------------------------------------------------- the patch set

alias PatchedMap = HashMap{String, Patched};
alias OriginalLengthMap = HashMap{String, usz};

<*
 Why two allocators: a patch step decompresses originals, parses them into trees and builds intermediate copies,
 and none of that is needed once the step has emitted its files. Steps work in `allocator` (a scratch arena that
 write_patches clears after each step), and `emit` copies the new bytes into `keep`, which lives until the mod is
 written. Clearing the scratch arena between steps is what keeps memory use near the size of the largest step
 instead of the sum of every step. Zig: PatchSet.
*>
struct PatchSet
{
	<* scratch for the current step: cleared by `end_step`, so nothing a later step needs may live here *>
	Allocator allocator;
	<*
	 the generation arena: the emitted files and anything that spans steps (PickupCloner state). An older copy of a
	 file emitted again stays here (as in Zig), so this should be an arena.
	*>
	Allocator keep;
	ScratchArena* scratch;
	World* world;
	<* path -> latest version; iteration order is never used (sorted_paths sorts) *>
	PatchedMap current;
	<* size of each file's untouched original (for the size table) *>
	OriginalLengthMap original_length;
}

<* Zig: PatchSet.init. Release the maps with `free` (the emitted bytes stay in `keep`). *>
fn void PatchSet.init(&self, Allocator keep, ScratchArena* scratch, World* game_world)
{
	*self = {
		.allocator = scratch.allocator(),
		.keep = keep,
		.scratch = scratch,
		.world = game_world,
	};
	self.current.init(keep);
	self.original_length.init(keep);
}

<* Frees the two maps (and their copied paths). Zig never deinits: everything was in the generation arena. *>
fn void PatchSet.free(&self)
{
	self.current.free();
	self.original_length.free();
}

<*
 An arena for one file of a step that goes through many big files (a message archive per language): the caller
 frees it (`defer file_arena.free()`) once that file is emitted, so the step never holds every language's archive at
 once. Use it through a pointer to the returned value (`Allocator a = &file_arena;`). Zig: fileArena.
*>
fn DynamicArenaAllocator PatchSet.file_arena(&self)
{
	DynamicArenaAllocator arena;
	arena.init(self.scratch.child, SCRATCH_PAGE_SIZE);
	return arena;
}

<* Like `read`, with an original's bytes allocated in `allocator` (a file_arena) instead of the step's scratch. Zig: readInto. *>
fn Latest? PatchSet.read_into(&self, Allocator allocator, String rel)
{
	if (try patched = self.current.get(rel))
	{
		// a finished file is only kept compressed: a later patch of it gets it unpacked
		if (patched.has_finished)
		{
			zstd::Decompressed? unpacked = self.world.zs.decompress(allocator, patched.finished.compressed);
			if (catch failure = unpacked)
			{
				if (failure == mem::OUT_OF_MEMORY) return failure~;
				return bytes::INVALID_DATA~;
			}
			return { .data = unpacked.data, .dictionary = unpacked.dictionary };
		}
		return { .data = patched.data, .dictionary = patched.dictionary };
	}
	if (rel.ends_with(".zs"))
	{
		// world::read_zs already reports only GAME_FILES, INVALID_DATA and OUT_OF_MEMORY (Zig's readZs error set)
		zstd::Decompressed unpacked = self.world.read_zs(allocator, rel)!;
		return { .data = unpacked.data, .dictionary = unpacked.dictionary };
	}
	char[]? data = self.world.files.read(allocator, rel);
	if (catch failure = data)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return world::GAME_FILES~;
	}
	return { .data = data, .dictionary = zstd::NO_DICTIONARY };
}

<* Frees everything the finished step allocated in `allocator`. Emitted files are not affected (they are in `keep`). Zig: endStep. *>
fn void PatchSet.end_step(&self)
{
	self.scratch.reset(SCRATCH_RETAIN);
}

<*
 The latest version of a file: an earlier patch's output if any, else the romfs original (decompressed, in the
 step's scratch memory: only valid until the step ends). Zig: read.
*>
fn Latest? PatchSet.read(&self, String rel) => self.read_into(self.allocator, rel);

<*
 Records a file's new bytes (compressed when written, unless `compressed` is false). `original` is the version the
 patch started from: the first time a file is emitted its length is kept for the size table. Zig: emit.
*>
fn void? PatchSet.emit(&self, String rel, char[] original, char[] new_bytes, String dictionary, bool compressed)
{
	if (!self.original_length.has_key(rel))
	{
		ulong length_before;
		if (try earlier = self.current.get(rel))
		{
			length_before = earlier.unpacked_length();
		}
		else
		{
			length_before = (ulong)original.len;
		}
		// why: the map copies its String keys into `keep` (Zig dupes the key by hand)
		self.original_length.set(rel, (usz)length_before);
	}
	// `new_bytes` is usually in the step's scratch memory, which is cleared when the step ends: keep a copy. (A file
	// emitted again later leaves its older copy in `keep`; only a handful of files are patched more than once.)
	char[] kept_bytes = copy_bytes(self.keep, new_bytes)!;
	// a later emit replaces the whole value: a finished file or a store_when_finished request is dropped
	self.current.set(rel, { .data = kept_bytes, .dictionary = dictionary, .compressed = compressed });
}

<* `bytes` copied into `allocator` (an empty slice stays empty without allocating, as Zig's dupe of an empty slice). *>
fn char[]? copy_bytes(Allocator allocator, char[] source) @private
{
	if (!source.len) return "";
	char* copy = alloc::malloc_try(allocator, source.len)!;
	copy[:source.len] = source[..];
	return copy[:source.len];
}

<* Like emit, for a .zs file (compressed with its dictionary). Zig: emitZs. *>
fn void? PatchSet.emit_zs(&self, String rel, Latest original, char[] new_bytes)
{
	return self.emit(rel, original.data, new_bytes, original.dictionary, true);
}

<*
 Records `finished` (from the file cache, allocated in `keep`) as the new version of .zs file `rel`, written to the
 mod as it is. `rel` must not have been emitted before (a finished file stands for the game's original patched, not
 for an earlier step's output). Zig: emitFinished.
*>
fn void? PatchSet.emit_finished(&self, String rel, filecache::FinishedFile finished)
{
	if (self.current.has_key(rel)) return NOT_AS_EXPECTED~;
	// Zig: std.math.cast(usize, ...) orelse InvalidData (only possible where usz is narrower than 64 bits)
	if ((ulong)(usz)finished.original_unpacked_length != finished.original_unpacked_length) return bytes::INVALID_DATA~;
	self.original_length.set(rel, (usz)finished.original_unpacked_length);
	self.current.set(rel, { .data = "", .compressed = true, .has_finished = true, .finished = finished });
}

<*
 Asks for file `rel` (just emitted) to be kept in the file cache under `key` once it is compressed. A later emit of
 `rel` drops the request, since the file is then something else. Zig: storeWhenFinished.
*>
fn void PatchSet.store_when_finished(&self, String rel, filecache::CacheKey key)
{
	if (try patched = self.current.get_ref(rel))
	{
		patched.has_store_finished_as = true;
		patched.store_finished_as = key;
	}
}

<* The changed files' paths, sorted by their bytes. The paths are the map's own keys (valid until `free`). Zig: sortedPaths. *>
fn String[] PatchSet.sorted_paths(&self, Allocator allocator)
{
	String[] paths = alloc::alloc_array(allocator, String, self.current.len());
	usz next_index = 0;
	self.current.@each(; String path, Patched unused)
	{
		paths[next_index++] = path;
	};
	sort::quicksort(paths, &compare_paths_by_bytes);
	return paths;
}

<* Zig's std.mem.order on bytes: unsigned bytes, a prefix first. *>
fn int compare_paths_by_bytes(String* first, String* second) @private
{
	sz shorter = min(first.len, second.len);
	for (sz index = 0; index < shorter; index++)
	{
		char first_byte = (*first)[index];
		char second_byte = (*second)[index];
		if (first_byte != second_byte) return first_byte < second_byte ? -1 : 1;
	}
	if (first.len == second.len) return 0;
	return first.len < second.len ? -1 : 1;
}
