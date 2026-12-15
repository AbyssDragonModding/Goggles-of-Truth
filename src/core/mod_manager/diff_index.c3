// mods/cache/diff_index.bin: what each installed mod file changes, kept so the conflicts can be checked again
// (enabling a mod, the check before a seed is made) without reading and decompressing the files once more.
// Zig: src/core/mod_manager/diff_index.zig.
//
// An entry is valid while the mod file's digest and the game file's identity are the ones it was made from: a
// different game (another .nup or romfs) makes the diff again. Little-endian:
//   "GMDI", u32 version, u32 entry count, then per entry:
//   u16 mod id length, id, u16 path length, path, [32] mod file digest, [32] game file key, u8 kind,
//   u32 range count, then (u64 start, u64 length) per range.
//
// The entries are written sorted by their key (mod id, then path, byte by byte), so the same index always gives the
// same file. Until 0.9.0 they were kept in a copy of Zig's StringHashMap and written in its slot order, so the file
// matched the Zig program's byte for byte; the format is unchanged, and either order reads the same.
module goggles::core::mod_manager::diff_index;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::core::mod_manager::diff_engine;
import std::collections::list, std::collections::map;
import std::sort;
import std::core::bitorder;
import std::core::mem::alloc;

<* The index has no diff for this mod file made from these bytes (Zig: lookup's null). *>
excuse NOT_CACHED;

const char[4] INDEX_MAGIC = "GMDI";
const uint INDEX_VERSION = 1;
<* Zig: lookup's `[1024]u8` key buffer: a longer "<mod id>\x00<path>" is never found. *>
const sz LOOKUP_KEY_LIMIT = 1024;

<*
 The game file a diff was made against: BLAKE3 of its identity (size, digest kind and digest; see
 gamefiles.ContentIdentity), all zeros when the game has no such file.
*>
alias VanillaKey = char[32];
const VanillaKey NO_VANILLA_FILE = {};

struct CachedDiff
{
	char[32] mod_file_digest;
	VanillaKey vanilla_key;
	MutationKind kind;
	<* Owned by the index's allocator (a lookup's result borrows them from the index). *>
	OffsetRange[] ranges;
}

<* The entries by "<mod id>\x00<path>" (the map keeps its own copies of the keys). *>
alias DiffEntries = HashMap{String, CachedDiff};

<* The index in memory, keyed by "<mod id>\x00<path>". Not thread-safe: the manager reads and fills it on one thread. *>
struct DiffIndex
{
	Allocator allocator;
	<* Every entry's ranges belong to `allocator` (the keys to the map, in the same allocator). *>
	DiffEntries entries;
	<* Entries added or removed since it was read. *>
	bool changed;
}

<* An empty index (Zig: init). Release it with `free()`. *>
fn DiffIndex* DiffIndex.init(&self, Allocator allocator)
{
	self.allocator = allocator;
	self.entries.init(allocator);
	self.changed = false;
	return self;
}

<* Zig: deinit. *>
fn void DiffIndex.free(&self)
{
	self.entries.@each(; String key, CachedDiff diff)
	{
		free_ranges(self.allocator, diff.ranges);
	};
	self.entries.free();
}

fn void free_ranges(Allocator allocator, OffsetRange[] ranges) @private
{
	if (ranges.len > 0) alloc::free(allocator, ranges.ptr);
}

<* "<mod id>\x00<path>" in `key_bytes`, which must hold mod_id.len + 1 + relative_path.len bytes. *>
fn void write_entry_key(char[] key_bytes, String mod_id, String relative_path) @private
{
	key_bytes[:mod_id.len] = mod_id[..];
	key_bytes[mod_id.len] = 0;
	key_bytes[mod_id.len + 1:relative_path.len] = relative_path[..];
}

<* Zig: keyFor. The key, in tmem (the map copies it when it keeps it). *>
fn String entry_key_for(String mod_id, String relative_path) @private
{
	char[] key_bytes = alloc::alloc_array(tmem, char, mod_id.len + 1 + relative_path.len);
	write_entry_key(key_bytes, mod_id, relative_path);
	return (String)key_bytes;
}

<* The cached diff of this mod file whatever it was made against, or NOT_CACHED (also for keys over 1024 bytes). *>
fn CachedDiff? DiffIndex.find_entry(&self, String mod_id, String relative_path, char[32] mod_file_digest)
{
	if (mod_id.len + 1 + relative_path.len > LOOKUP_KEY_LIMIT) return NOT_CACHED~;
	char[LOOKUP_KEY_LIMIT] key_buffer;
	char[] key = key_buffer[:mod_id.len + 1 + relative_path.len];
	write_entry_key(key, mod_id, relative_path);
	CachedDiff*? cached = self.entries.get_ref((String)key);
	if (catch cached) return NOT_CACHED~;
	if (!mem::equals(cached.mod_file_digest[..], mod_file_digest[..])) return NOT_CACHED~;
	return *cached;
}

<*
 The cached diff, when it was made from these very bytes (the mod file's digest and the game file's key both
 match); else NOT_CACHED. Its ranges belong to the index.
*>
fn CachedDiff? DiffIndex.lookup(&self, String mod_id, String relative_path, char[32] mod_file_digest, VanillaKey vanilla_key)
{
	CachedDiff cached = self.find_entry(mod_id, relative_path, mod_file_digest)!;
	if (!mem::equals(cached.vanilla_key[..], vanilla_key[..])) return NOT_CACHED~;
	return cached;
}

<*
 Zig: lookupAnyVanilla. The cached diff of a mod file whatever game it was made against (the check before a seed,
 which doesn't read the game), or NOT_CACHED.
*>
fn CachedDiff? DiffIndex.lookup_any_vanilla(&self, String mod_id, String relative_path, char[32] mod_file_digest)
{
	return self.find_entry(mod_id, relative_path, mod_file_digest);
}

<* Stores a diff (the ranges are copied); replaces an entry with the same mod id and path. *>
fn void DiffIndex.store(&self, String mod_id, String relative_path, CachedDiff diff)
{
	@pool()
	{
		String key = entry_key_for(mod_id, relative_path);
		if (try replaced = self.entries.get_ref(key)) free_ranges(self.allocator, replaced.ranges);
		self.entries.set(key, {
			.mod_file_digest = diff.mod_file_digest,
			.vanilla_key = diff.vanilla_key,
			.kind = diff.kind,
			.ranges = alloc::clone_slice(self.allocator, diff.ranges),
		});
	};
	self.changed = true;
}

<* Zig: evictMod. Removes every entry of `mod_id` (it was uninstalled). *>
fn void DiffIndex.evict_mod(&self, String mod_id)
{
	@pool()
	{
		// the keys are copied first: removing an entry frees the map's own copy of its key
		List{String} doomed_keys;
		doomed_keys.tinit();
		self.entries.@each(; String key, CachedDiff diff)
		{
			if (key.len > mod_id.len && key[:mod_id.len] == mod_id && key[mod_id.len] == 0) doomed_keys.push(key.copy(tmem));
		};
		foreach (key : doomed_keys)
		{
			free_ranges(self.allocator, self.entries.get_ref(key)!!.ranges); // proven: the key was just found
			self.entries.remove(key);
			self.changed = true;
		}
	};
}

<* Zig: entryCount. *>
fn sz DiffIndex.entry_count(&self) => self.entries.len();

<* Keys in byte order (memcmp), for the file's entry order. *>
fn int compare_keys_by_bytes(String left, String right) @private
{
	sz shared_length = min(left.len, right.len);
	foreach (position, character : left[:shared_length])
	{
		if (character != right[position]) return character < right[position] ? -1 : 1;
	}
	return left.len == right.len ? 0 : (left.len < right.len ? -1 : 1);
}

<* Where the "<mod id>\x00<path>" key splits, or -1 when it has no separator. *>
fn sz separator_position(String key) @private
{
	foreach (position, character : key)
	{
		if (character == 0) return position;
	}
	return -1;
}

<* The index as the bytes of diff_index.bin, the entries sorted by key. Allocated with `allocator` (free with it). *>
fn char[] DiffIndex.serialize(&self, Allocator allocator)
{
	Buffer out;
	out.init(allocator);
	out.append(&INDEX_MAGIC);
	out.append_u32(INDEX_VERSION);
	out.append_u32((uint)self.entries.len());
	String[] sorted_keys = self.entries.keys(tmem);
	sort::quicksort(sorted_keys, &compare_keys_by_bytes);
	foreach (key : sorted_keys)
	{
		CachedDiff* entry = self.entries.get_ref(key)!!; // proven: the key is the map's own
		sz separator = separator_position(key);
		if (separator < 0) continue; // never: store always writes the separator (Zig skips such a key too)
		String mod_id = key[:separator];
		String relative_path = key[separator + 1..];
		// Zig's @intCast trapped on a length over the field's width; C3's cast truncates (ids and paths are short).
		out.append_u16((ushort)mod_id.len);
		out.append(mod_id);
		out.append_u16((ushort)relative_path.len);
		out.append(relative_path);
		out.append(&entry.mod_file_digest);
		out.append(&entry.vanilla_key);
		out.append_byte((char)entry.kind.ordinal);
		out.append_u32((uint)entry.ranges.len);
		foreach (range : entry.ranges)
		{
			out.append_u64(range.start);
			out.append_u64(range.length);
		}
	}
	return out.to_owned_slice();
}

<* Reads diff_index.bin's fields in order; every read past the end is INVALID_DATA (Zig: ByteReader's null). *>
struct ByteReader @private
{
	char[] data;
	sz offset;
}

fn char[]? ByteReader.take(&self, sz count)
{
	if (self.data.len - self.offset < count) return bytes::INVALID_DATA~;
	char[] taken = self.data[self.offset:count];
	self.offset += count;
	return taken;
}

fn char? ByteReader.u8(&self) => self.take(1)![0];
fn ushort? ByteReader.u16(&self) => bitorder::read(self.take(2)!, UShortLE);
fn uint? ByteReader.u32(&self) => bitorder::read(self.take(4)!, UIntLE);
fn ulong? ByteReader.u64(&self) => bitorder::read(self.take(8)!, ULongLE);

<*
 Reads diff_index.bin's bytes into `index` (empty, from `init`). Stops at the first damaged field, keeping the entries
 read before it (Zig returned the index as it stood; `changed` is then true when some were read).
*>
fn void? DiffIndex.read_entries(&self, char[] data)
{
	ByteReader reader = { .data = data };
	if (!mem::equals(reader.take(4)!, (char[])&INDEX_MAGIC)) return;
	if (reader.u32()! != INDEX_VERSION) return;
	uint entry_count = reader.u32()!;
	for (uint entry = 0; entry < entry_count; entry++)
	{
		String mod_id = (String)reader.take(reader.u16()!)!;
		String relative_path = (String)reader.take(reader.u16()!)!;
		char[] mod_file_digest = reader.take(32)!;
		char[] vanilla_key = reader.take(32)!;
		char kind_byte = reader.u8()!;
		if (kind_byte >= MutationKind::len) return; // not a kind Zig's std.enums.fromInt knows
		uint range_count = reader.u32()!;
		if (range_count > (data.len - reader.offset) / 16) return;
		OffsetRange[] ranges = range_count > 0 ? alloc::alloc_array(self.allocator, OffsetRange, range_count) : {};
		defer free_ranges(self.allocator, ranges);
		foreach (&range : ranges)
		{
			*range = { .start = reader.u64()!, .length = reader.u64()! };
		}
		CachedDiff diff = { .kind = MutationKind::from_ordinal(kind_byte), .ranges = ranges };
		diff.mod_file_digest[..] = mod_file_digest[..];
		diff.vanilla_key[..] = vanilla_key[..];
		self.store(mod_id, relative_path, diff);
	}
	self.changed = false;
}

<* Reads diff_index.bin's bytes. Damaged or older data gives an empty index (the diffs are made again). *>
fn DiffIndex deserialize(Allocator allocator, char[] data)
{
	DiffIndex index;
	index.init(allocator);
	// A damaged field only ends the reading early (the entries before it stay, as in Zig): nothing to report.
	(void)index.read_entries(data);
	return index;
}

<* Reads mods/cache/diff_index.bin (an empty index when there is none yet or it can't be read). *>
fn DiffIndex load(Allocator allocator, String path)
{
	char[]? data = fs::read_all(allocator, path);
	if (catch data)
	{
		DiffIndex empty_index;
		empty_index.init(allocator);
		return empty_index;
	}
	defer alloc::free(allocator, data.ptr);
	return deserialize(allocator, data);
}

<* Zig: saveIfChanged. Writes the index when it changed (through a temporary file). Faults: fs's. *>
fn void? DiffIndex.save_if_changed(&self, Allocator allocator, String path)
{
	if (!self.changed) return;
	char[] data = self.serialize(allocator);
	defer alloc::free(allocator, data.ptr);
	fs::make_path(fs::dirname(path))!;
	fs::write_atomic(path, data)!;
	self.changed = false;
}
