// SARC archives (.pack, .sarc): read, and rebuild with files replaced or added (Zig src/formats/sarc.zig).
//
// Rebuilt archives go into the seed's romfs, so `rebuild` must write the same bytes as the Zig reference: same file
// order (a stable sort by name hash), same name table padding, same file and data-section alignment.
//
// Faults: reading malformed data returns bytes::INVALID_DATA (Zig error.InvalidData); a replacement that names a file
// the archive doesn't have returns MISSING_ENTRY. Zig's error.OutOfMemory has no C3 counterpart: C3 allocators stop
// the program when memory runs out.
module goggles::formats::sarc;
import goggles::core::bytes;
import goggles::core::hash;
import std::collections::list;
import std::sort;
import std::bits;

<* A replacement names a file the archive doesn't have. Zig: error.MissingEntry (SarcError). *>
excuse MISSING_ENTRY;

<* One file of an archive. `name` and `data` point into the archive's bytes. *>
struct Entry
{
	char[] name;
	char[] data;
	<* Absolute offsets of the data inside the archive (end exclusive). *>
	sz start;
	sz end;
}

<* A file to write into an archive. *>
struct NewFile
{
	char[] name;
	char[] data;
}

alias EntryList = List{Entry};

<* The SARC node attribute bit that says the file has a name in the SFNT name table. *>
const uint NODE_HAS_NAME = 0x01000000;

struct SarcHeader @private
{
	bool big_endian;
	sz header_len;
	sz data_offset;
	sz node_count;
	uint name_hash_multiplier;
	sz names_offset;
}

fn ushort? read_u16_with_byte_order(char[] data, sz offset, bool big_endian) @private
{
	ushort value = bytes::u16_at(data, offset)!;
	return big_endian ? bswap(value) : value;
}

fn uint? read_u32_with_byte_order(char[] data, sz offset, bool big_endian) @private
{
	uint value = bytes::u32_at(data, offset)!;
	return big_endian ? bswap(value) : value;
}

fn SarcHeader? read_sarc_header(char[] data) @private
{
	if (data.len < 0x14 || (String)data[0:4] != "SARC") return bytes::INVALID_DATA~;
	// byte order mark: FF FE read little-endian is 0xFEFF
	bool big_endian = !(data[6] == 0xFF && data[7] == 0xFE);
	sz header_len = read_u16_with_byte_order(data, 4, big_endian)!;
	sz data_offset = read_u32_with_byte_order(data, 0xC, big_endian)!;
	sz sfat_offset = header_len;
	sz node_count = read_u16_with_byte_order(data, sfat_offset + 6, big_endian)!;
	uint name_hash_multiplier = read_u32_with_byte_order(data, sfat_offset + 8, big_endian)!;
	return {
		.big_endian = big_endian,
		.header_len = header_len,
		.data_offset = data_offset,
		.node_count = node_count,
		.name_hash_multiplier = name_hash_multiplier,
		.names_offset = sfat_offset + 0xC + node_count * 16 + 8,
	};
}

<*
 Every named file of the archive, in archive order. Entries without a name are left out.
 The caller frees the list (`.free()`), not the entries, which point into `data`.
*>
fn EntryList? list_files(Allocator allocator, char[] data)
{
	SarcHeader header = read_sarc_header(data)!;
	EntryList named_files;
	named_files.init(allocator);
	defer catch named_files.free();
	for (sz node_index = 0; node_index < header.node_count; node_index++)
	{
		sz node_offset = header.header_len + 0xC + node_index * 16;
		uint attributes = read_u32_with_byte_order(data, node_offset + 4, header.big_endian)!;
		uint data_start = read_u32_with_byte_order(data, node_offset + 8, header.big_endian)!;
		uint data_end = read_u32_with_byte_order(data, node_offset + 12, header.big_endian)!;
		// unnamed file: nothing in the game reads one
		if (attributes & NODE_HAS_NAME == 0) continue;
		sz name_offset = header.names_offset + (sz)(attributes & 0xFFFF) * 4;
		char[] name = bytes::c_string_at(data, name_offset)!;
		sz absolute_start = header.data_offset + data_start;
		sz absolute_end = header.data_offset + data_end;
		char[] file_data = bytes::slice_at(data, absolute_start, absolute_end)!;
		named_files.push({ .name = name, .data = file_data, .start = absolute_start, .end = absolute_end });
	}
	return named_files;
}

<*
 Looks up file `name` (Zig: find, which returns ?Entry). Returns true and fills `found_entry` when the archive has
 it, false when it doesn't. Like Zig, every node is read first, so a malformed archive fails even when the file is
 listed before the damage.
*>
fn bool? find_file(Allocator allocator, char[] data, char[] name, Entry* found_entry)
{
	EntryList named_files = list_files(allocator, data)!;
	defer named_files.free();
	foreach (entry : named_files)
	{
		if ((String)entry.name == (String)name)
		{
			*found_entry = entry;
			return true;
		}
	}
	return false;
}

<* The largest power of two (at most `cap`) dividing `n`. *>
fn sz largest_power_of_two_dividing(sz n, sz cap) @private
{
	sz power = 1;
	while (power < cap && n % (power * 2) == 0) power *= 2;
	return power;
}

<* Euclid's algorithm; gcd(0, n) is n, as Zig's std.math.gcd. *>
fn sz greatest_common_divisor(sz a, sz b) @private
{
	while (b != 0)
	{
		sz remainder = a % b;
		a = b;
		b = remainder;
	}
	return a;
}

struct PendingFile @private
{
	char[] name;
	char[] data;
	uint name_hash;
}

fn int compare_by_name_hash(PendingFile* a, PendingFile* b) @private
{
	if (a.name_hash < b.name_hash) return -1;
	return a.name_hash > b.name_hash ? 1 : 0;
}

<*
 Rebuilds a little-endian SARC with files replaced (`replace`, each must exist) and added (`add`).
 Existing files keep their alignment; the archive-wide file alignment is worked out from the original offsets.
 The returned bytes belong to `allocator` (free with `alloc::free(allocator, archive)`).
*>
fn char[]? rebuild(Allocator allocator, char[] data, NewFile[] replace, NewFile[] add)
{
	SarcHeader header = read_sarc_header(data)!;
	if (header.big_endian) return bytes::INVALID_DATA~; // only little-endian archives are written

	List{PendingFile} pending_files;
	pending_files.init(allocator);
	defer pending_files.free();
	bool[] replacement_used = alloc::new_array(allocator, bool, replace.len);
	defer alloc::free(allocator, replacement_used);

	// keep every file, taking replacements in its place
	sz offset_gcd = 0;
	for (sz node_index = 0; node_index < header.node_count; node_index++)
	{
		sz node_offset = header.header_len + 0xC + node_index * 16;
		uint attributes = read_u32_with_byte_order(data, node_offset + 4, false)!;
		uint data_start = read_u32_with_byte_order(data, node_offset + 8, false)!;
		uint data_end = read_u32_with_byte_order(data, node_offset + 12, false)!;
		// why: Zig reads a name here even for nodes without the name bit (unlike list_files); keep that
		char[] name = bytes::c_string_at(data, header.names_offset + (sz)(attributes & 0xFFFF) * 4)!;
		// The first file starts at 0: an offset of 0 divides by anything, so it doesn't change the alignment and is
		// skipped (Zig's std.math.gcd needs one non-zero number).
		if (data_start != 0) offset_gcd = greatest_common_divisor(offset_gcd, data_start);
		char[] file_data = bytes::slice_at(data, header.data_offset + data_start, header.data_offset + data_end)!;
		// every replacement with this name is marked used; the last one wins, as in Zig
		foreach (replacement_index, replacement : replace)
		{
			if ((String)replacement.name == (String)name)
			{
				file_data = replacement.data;
				replacement_used[replacement_index] = true;
			}
		}
		pending_files.push({
			.name = name,
			.data = file_data,
			.name_hash = hash::sarc_name_hash(name, header.name_hash_multiplier),
		});
	}
	foreach (was_used : replacement_used)
	{
		if (!was_used) return MISSING_ENTRY~;
	}
	foreach (added_file : add)
	{
		pending_files.push({
			.name = added_file.name,
			.data = added_file.data,
			.name_hash = hash::sarc_name_hash(added_file.name, header.name_hash_multiplier),
		});
	}

	// archive-wide file alignment (8 for packs) and the alignment of the data section's start
	sz file_alignment = offset_gcd != 0 ? max((sz)4, largest_power_of_two_dividing(offset_gcd, 0x80)) : 8;
	sz data_section_alignment = max((sz)4, largest_power_of_two_dividing(header.data_offset, 0x2000));

	// The game finds files by binary search over the name hashes. Zig's std.mem.sort is stable, so files with equal
	// hashes keep their order: mergesort is stable too (quicksort would not be).
	PendingFile[] sorted_files = pending_files.array_view();
	sort::mergesort(sorted_files, &compare_by_name_hash, buffer_allocator: allocator);

	// name table
	bytes::Buffer name_table;
	name_table.init(allocator);
	defer name_table.free();
	uint[] name_table_index = alloc::new_array(allocator, uint, sorted_files.len);
	defer alloc::free(allocator, name_table_index);
	foreach (file_index, pending : sorted_files)
	{
		name_table_index[file_index] = (uint)(name_table.len() / 4);
		name_table.append(pending.name);
		name_table.append_byte(0);
		name_table.align_to(4);
	}

	sz sfat_size = 0xC + sorted_files.len * 16;
	sz sfnt_offset = 0x14 + sfat_size;
	sz new_data_offset = bytes::align_up(sfnt_offset + 8 + name_table.len(), data_section_alignment);

	bytes::Buffer file_bodies;
	file_bodies.init(allocator);
	defer file_bodies.free();
	bytes::Buffer file_nodes;
	file_nodes.init(allocator);
	defer file_nodes.free();
	foreach (file_index, pending : sorted_files)
	{
		file_bodies.align_to(file_alignment);
		sz body_start = file_bodies.len();
		file_bodies.append(pending.data);
		file_nodes.append_u32(pending.name_hash);
		file_nodes.append_u32(NODE_HAS_NAME | name_table_index[file_index]);
		file_nodes.append_u32((uint)body_start);
		file_nodes.append_u32((uint)file_bodies.len());
	}

	bytes::Buffer archive;
	archive.init(allocator);
	archive.append(data[0:0x14]);
	archive.append("SFAT");
	archive.append_u16(0xC);
	archive.append_u16((ushort)sorted_files.len);
	archive.append_u32(header.name_hash_multiplier);
	archive.append(file_nodes.bytes());
	archive.append("SFNT");
	archive.append_u16(8);
	archive.append_u16(0);
	archive.append(name_table.bytes());
	archive.append_zeros(new_data_offset - archive.len());
	archive.append(file_bodies.bytes());
	archive.put_u32(0x8, (uint)archive.len());
	archive.put_u32(0xC, (uint)new_data_offset);
	return archive.to_owned_slice();
}
