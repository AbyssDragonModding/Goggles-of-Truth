// RESTBL: the resource size table (System/Resource/ResourceSizeTable.*.rsizetable.zs) (Zig src/formats/restbl.zig).
//
// The game reserves memory for a file from this table, so a patched file that grew needs a bigger entry, and a new
// file (a cloned actor pack) needs an entry of its own. Paths are found by name (the name table) or, for most, by the
// CRC-32 of the path.
//
// The written table goes into the seed's romfs, so `serialize` must write the same bytes as the Zig reference: CRC
// entries sorted by CRC, then name entries sorted by name bytes (the game binary-searches both).
//
// Faults: malformed data, or a name longer than the name field when writing, return bytes::INVALID_DATA (Zig
// error.InvalidData). Zig's error.OutOfMemory has no C3 counterpart: C3 allocators stop the program when memory runs
// out.
module goggles::formats::restbl;
import goggles::core::bytes;
import goggles::core::hash;
import std::collections::map;
import std::sort;

<* `Restbl.get_size`: the path has no entry, by name or by CRC (Zig returns null). *>
excuse MISSING_ENTRY;

const String MAGIC = "RESTBL";
<* Magic (6), version, name field size, CRC entry count, name entry count. *>
const sz HEADER_SIZE = 0x16;

alias SizeByCrc = HashMap{uint, uint};
<* Keys are copied into the map's allocator (C3's HashMap copies String keys), as Zig dupes each name. *>
alias SizeByName = HashMap{String, uint};

struct Restbl
{
	Allocator allocator;
	uint version;
	<* Size of a name entry's string field (the name, then zeros). *>
	uint name_size;
	SizeByCrc size_by_crc;
	SizeByName size_by_name;
}

<*
 Reads a decompressed table. Names are copied, so `data` may be freed afterwards. Free the result with `free`.

 @return? bytes::INVALID_DATA
*>
fn Restbl? parse(Allocator allocator, char[] data)
{
	if (data.len < HEADER_SIZE || (String)data[:6] != MAGIC) return bytes::INVALID_DATA~;
	Restbl table = {
		.allocator = allocator,
		.version = bytes::u32_at(data, 6)!,
		.name_size = bytes::u32_at(data, 10)!,
	};
	table.size_by_crc.init(allocator);
	table.size_by_name.init(allocator);
	defer catch table.free();

	uint crc_entry_count = bytes::u32_at(data, 14)!;
	uint name_entry_count = bytes::u32_at(data, 18)!;
	sz offset = HEADER_SIZE;
	for (sz i = 0; i < crc_entry_count; i++)
	{
		uint crc = bytes::u32_at(data, offset + i * 8)!;
		uint size = bytes::u32_at(data, offset + i * 8 + 4)!;
		table.size_by_crc.set(crc, size);
	}
	offset += (sz)crc_entry_count * 8;

	// Each name entry: the name field (`name_size` bytes, the name cut at its first zero), then the size.
	sz name_entry_size = (sz)table.name_size + 4;
	for (sz i = 0; i < name_entry_count; i++)
	{
		sz entry_offset = offset + i * name_entry_size;
		char[] field = bytes::slice_at(data, entry_offset, entry_offset + table.name_size)!;
		sz name_end = field.len;
		foreach (index, c : field)
		{
			if (c == 0)
			{
				name_end = index;
				break;
			}
		}
		uint size = bytes::u32_at(data, entry_offset + table.name_size)!;
		table.size_by_name.set((String)field[:name_end], size);
	}
	return table;
}

<* Frees the maps and the copied names (Zig deinit). *>
fn void Restbl.free(&self)
{
	self.size_by_name.free();
	self.size_by_crc.free();
}

<*
 The size entry of `path`: its name entry if it has one, else the entry of its CRC-32 (Zig `get`).

 @return? MISSING_ENTRY
*>
fn uint? Restbl.get_size(&self, char[] path)
{
	if (try size = self.size_by_name.get((String)path)) return size;
	if (try size = self.size_by_crc.get(hash::crc32_checksum(path))) return size;
	return MISSING_ENTRY~;
}

<* True when the CRC of `path` is already taken (by `path` or another path) (Zig `crcTaken`). *>
fn bool Restbl.is_crc_taken(&self, char[] path)
{
	return self.size_by_crc.has_key(hash::crc32_checksum(path));
}

<* Sets the name entry of `path` when it has one, else the entry of its CRC-32, adding it if new (Zig `set`). *>
fn void Restbl.set_size(&self, char[] path, uint size)
{
	if (try slot = self.size_by_name.get_ref((String)path))
	{
		*slot = size;
		return;
	}
	self.size_by_crc.set(hash::crc32_checksum(path), size);
}

<* Byte order of two names, as Zig's std.mem.order: first differing byte, then the shorter name first. *>
fn int compare_name_bytes(String a, String b) @private
{
	sz common_length = a.len < b.len ? a.len : b.len;
	for (sz i = 0; i < common_length; i++)
	{
		if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
	}
	if (a.len == b.len) return 0;
	return a.len < b.len ? -1 : 1;
}

fn int compare_crcs(uint a, uint b) @private => a < b ? -1 : (a > b ? 1 : 0);

<*
 The table's bytes (entries sorted, as the game expects for its binary search), owned by `allocator`.

 @return? bytes::INVALID_DATA : "a name is longer than the name field"
*>
fn char[]? Restbl.serialize(&self, Allocator allocator)
{
	bytes::Buffer out;
	out.init(allocator);
	defer catch out.free();
	out.append(MAGIC);
	out.append_u32(self.version);
	out.append_u32(self.name_size);
	out.append_u32((uint)self.size_by_crc.len());
	out.append_u32((uint)self.size_by_name.len());

	// Keys are unique, so the sort's stability doesn't matter here.
	uint[] crcs = self.size_by_crc.keys(allocator);
	defer alloc::free(allocator, crcs);
	sort::quicksort(crcs, &compare_crcs);
	foreach (crc : crcs)
	{
		out.append_u32(crc);
		out.append_u32(self.size_by_crc.get(crc)!!);
	}

	// `keys` copies String keys, so read the names straight from the map's entries instead.
	String[] names = alloc::new_array(allocator, String, self.size_by_name.len());
	defer alloc::free(allocator, names);
	sz name_index = 0;
	self.size_by_name.@each(; String name, uint size)
	{
		names[name_index++] = name;
	};
	sort::quicksort(names, &compare_name_bytes);
	foreach (name : names)
	{
		if (name.len > self.name_size) return bytes::INVALID_DATA~;
		out.append(name);
		out.append_zeros(self.name_size - name.len);
		out.append_u32(self.size_by_name.get(name)!!);
	}
	return out.to_owned_slice();
}
