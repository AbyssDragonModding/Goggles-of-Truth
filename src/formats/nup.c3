// NUP (NX Package) reader, translated from the Zig src/formats/nup.zig (release 0.8.9). The Zig file is itself a port
// of a55uka/nup (https://github.com/a55uka/nup), MIT License, Copyright (c) 2026 a55uka. Follows SPEC.md v1 and the
// library's format.py, read.py and access.py.
//
// A .nup holds one or more packages (base game, update, DLC), each with its own exefs and romfs folder tree.
// Layout (all little-endian, reserved fields zero):
//
//   superblock  0x80   magic "NUP\x01", header size/version, TOC offset/size/SHA-256, blob offset, file size,
//                      package count, flags, UUID, 32 reserved bytes
//   TOC                header (0x30: "TOC\x01", counts, string pool offset/size), packages (0x40 each),
//                      dirs (0x18 each), files (0x50 each), the children array (u32 node ids), the string pool
//   blob               file extents (16-byte aligned), raw or zstd
//
// A child node id below dir_count is a folder (an index into dirs), else a file (id - dir_count). A folder's children
// are sorted by their bytes, so a name is found by binary search.
//
// Reader conformance (SPEC §6.1): the superblock is validated, the TOC's SHA-256 is checked before anything in it is
// trusted, every offset and size is bounds-checked, and unknown codecs and flags are refused. The file is read on
// demand (positional reads, goggles::platform::positional_file), so a package of many gigabytes is never loaded whole,
// and one Reader can be read from several threads at once.
//
// Faults (Zig NupError): this module's excuses below, bytes::INVALID_DATA (a field that runs past the data) and
// mem::OUT_OF_MEMORY (only when zstd can't make a context). The names are the ones core/error_messages.c3 explains.
//
// Overflow: Zig adds offsets and sizes as u64, which traps on overflow in its Debug build. Here those sums are made in
// 128 bits, so an absurd offset fails closed with the fault the comparison names (as if the sum had no limit) instead.
module goggles::formats::nup;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::formats::zstd;
import goggles::platform::positional_file;

// --------------------------------------------------------------------------------------------------------- faults

<* The superblock or the TOC doesn't start with its magic. *>
excuse BAD_MAGIC;
<* The superblock's format version isn't 1. *>
excuse UNSUPPORTED_VERSION;
<* The file or the TOC ends before what it says it holds. *>
excuse TRUNCATED;
<* A field breaks a rule of the format (reserved bytes, sizes, overlaps, a file that doesn't decompress). *>
excuse CORRUPT;
<* The TOC's SHA-256 isn't the one the superblock stores. *>
excuse TOC_CHECKSUM_MISMATCH;
<* A file's SHA-256 isn't the one the TOC stores (read_file_verified). *>
excuse FILE_CHECKSUM_MISMATCH;
<* A file uses a compression this reader doesn't know. *>
excuse UNKNOWN_CODEC;
<* A flag this reader doesn't know is set. *>
excuse UNKNOWN_FLAGS;
<* An offset or size points outside the file, the TOC or a table. *>
excuse OUT_OF_BOUNDS;
<* The file couldn't be opened or read. *>
excuse READ_FAILED;

// ---------------------------------------------------------------------------------------------------- format.py

const String MAGIC = "NUP\x01";
const String TOC_MAGIC = "TOC\x01";
const sz HEADER_SIZE = 0x80;
const sz PACKAGE_RECORD_SIZE = 0x40;
const sz DIR_RECORD_SIZE = 0x18;
const sz FILE_RECORD_SIZE = 0x50;
const sz TOC_HEADER_SIZE = 0x30;
const ulong EXTENT_ALIGN = 16;
<* "no folder" (a package without exefs or romfs) *>
const uint NO_DIR = 0xFFFF_FFFF;
const char PACKAGE_FLAG_STANDALONE_UPDATE = 0x01;

<* How a file's extent is stored (its ordinal is the byte in the file record). *>
enum Codec : char
{
	RAW,
	ZSTD,
}

<* What a package is (its ordinal is the byte in the package record). *>
enum Kind : char
{
	BASE,
	UPDATE,
	ADDON,
	ADDON_UPDATE,
	SYSTEM,
}

struct Superblock
{
	ushort header_size;
	ushort header_version;
	ulong toc_offset;
	ulong toc_size;
	char[32] toc_sha256;
	ulong blob_offset;
	ulong file_size;
	uint package_count;
	uint flags;
	char[16] uuid;
}

<* True when offset + size > limit, counted without overflow (Zig's u64 sum, which traps rather than wraps). *>
macro bool @end_is_past(ulong offset, ulong size, ulong limit) @local => (uint128)offset + size > limit;

<* Reads and validates the 0x80-byte superblock at the start of `buffer`. Zig: parseSuperblock. *>
fn Superblock? parse_superblock(char[] buffer)
{
	if (buffer.len < HEADER_SIZE) return TRUNCATED~;
	if ((String)buffer[0:3] != MAGIC[0:3]) return BAD_MAGIC~;
	if (buffer[3] != 1) return UNSUPPORTED_VERSION~;
	Superblock superblock = {
		.header_size = bytes::u16_at(buffer, 4)!,
		.header_version = bytes::u16_at(buffer, 6)!,
		.toc_offset = bytes::u64_at(buffer, 8)!,
		.toc_size = bytes::u64_at(buffer, 0x10)!,
		.toc_sha256 = buffer[0x18:32],
		.blob_offset = bytes::u64_at(buffer, 0x38)!,
		.file_size = bytes::u64_at(buffer, 0x40)!,
		.package_count = bytes::u32_at(buffer, 0x48)!,
		.flags = bytes::u32_at(buffer, 0x4C)!,
		.uuid = buffer[0x50:16],
	};
	if (superblock.header_size < HEADER_SIZE) return CORRUPT~;
	foreach (reserved_byte : buffer[0x60..0x7F])
	{
		if (reserved_byte != 0) return CORRUPT~;
	}
	if (superblock.flags != 0) return UNKNOWN_FLAGS~;
	return superblock;
}

// ------------------------------------------------------------------------------------------------------ read.py

struct PackageInfo
{
	sz index;
	ulong title_id;
	Kind kind;
	uint version;
	char flags;
	uint root_dir;
	uint exefs_dir;
	uint romfs_dir;
	ulong meta_offset;
	uint meta_size;
}

<* A folder: its name (pointing into the TOC) and its slots in the children array. *>
struct DirInfo
{
	String name;
	uint first_child;
	uint child_count;
}

<* A file: its name (pointing into the TOC), its unpacked size and SHA-256, and where its bytes are. *>
struct FileInfo
{
	String name;
	ulong size;
	char[32] sha256;
	ulong extent_offset;
	ulong extent_size;
	Codec codec;
}

<* A child reference: a folder or a file, and its index in that array. *>
struct NodeRef
{
	bool is_dir;
	uint index;
	String name;
}

<*
 An open .nup: its tables, read once at open, and the file, read on demand. Every slice belongs to `allocator`; names
 point into `toc`. Use: `nup::Reader reader; reader.open(allocator, path)!; defer reader.close();`
*>
struct Reader
{
	Allocator allocator;
	PositionalFile file;
	Superblock superblock;
	<* the TOC bytes (names point into it) *>
	char[] toc;
	PackageInfo[] packages;
	DirInfo[] dirs;
	FileInfo[] files;
	uint[] children;
}

<* Opens and validates a .nup. On any failure the file is closed again and nothing is left to free. Zig: Reader.open. *>
fn void? Reader.open(&self, Allocator allocator, String path)
{
	PositionalFile file = positional_file::open_for_reading(path) ?? READ_FAILED~!;
	defer catch file.close();

	char[HEADER_SIZE] head;
	usz head_bytes_read = file.read_all_at(&head, 0) ?? READ_FAILED~!;
	if (head_bytes_read < HEADER_SIZE) return TRUNCATED~;
	Superblock superblock = parse_superblock(&head)!;
	ulong real_size = file.size() ?? READ_FAILED~!;
	if (superblock.file_size != real_size) return CORRUPT~;
	if (superblock.toc_offset < HEADER_SIZE) return CORRUPT~;
	// the blob region must not overlap the TOC
	if ((uint128)superblock.blob_offset < (uint128)superblock.toc_offset + superblock.toc_size) return CORRUPT~;
	if (superblock.blob_offset % EXTENT_ALIGN != 0) return CORRUPT~;
	if (@end_is_past(superblock.toc_offset, superblock.toc_size, real_size)) return OUT_OF_BOUNDS~;

	char[] toc = alloc::alloc_array(allocator, char, (sz)superblock.toc_size);
	defer catch alloc::free(allocator, toc.ptr);
	usz toc_bytes_read = file.read_all_at(toc, superblock.toc_offset) ?? READ_FAILED~!;
	if (toc_bytes_read != (usz)toc.len) return TRUNCATED~;
	// why: nothing in the TOC is trusted before its checksum matches
	if (hash::sha256_digest(toc) != superblock.toc_sha256) return TOC_CHECKSUM_MISMATCH~;

	*self = {
		.allocator = allocator,
		.file = file,
		.superblock = superblock,
		.toc = toc,
	};
	defer catch self.free_tables();
	self.parse_toc()!;
	self.check_bounds()!;
}

fn void Reader.free_tables(&self)
{
	alloc::free(self.allocator, self.packages.ptr);
	alloc::free(self.allocator, self.dirs.ptr);
	alloc::free(self.allocator, self.files.ptr);
	alloc::free(self.allocator, self.children.ptr);
	self.packages = {};
	self.dirs = {};
	self.files = {};
	self.children = {};
}

<* Frees the tables and closes the file. Zig: Reader.close. *>
fn void Reader.close(&self)
{
	self.free_tables();
	alloc::free(self.allocator, self.toc.ptr);
	self.toc = {};
	self.file.close();
}

<* The `length` bytes at `offset` in the string pool. Zig: poolString. *>
fn String? pool_string(char[] pool, uint offset, uint length) @local
{
	if (@end_is_past(offset, length, (ulong)pool.len)) return OUT_OF_BOUNDS~;
	return (String)pool[offset:length];
}

<* Reads the TOC's header and its four tables. Zig: parseToc. *>
fn void? Reader.parse_toc(&self)
{
	char[] toc = self.toc;
	if (toc.len < TOC_HEADER_SIZE || (String)toc[0:4] != TOC_MAGIC) return BAD_MAGIC~;
	uint package_count = bytes::u32_at(toc, 4)!;
	ulong dir_count = bytes::u64_at(toc, 8)!;
	ulong file_count = bytes::u64_at(toc, 0x10)!;
	ulong pool_offset = bytes::u64_at(toc, 0x18)!;
	ulong pool_size = bytes::u64_at(toc, 0x20)!;
	if (package_count != self.superblock.package_count) return CORRUPT~;
	// where the children array starts: right after the fixed-size records
	uint128 records_end = (uint128)TOC_HEADER_SIZE + (uint128)package_count * PACKAGE_RECORD_SIZE
		+ (uint128)dir_count * DIR_RECORD_SIZE + (uint128)file_count * FILE_RECORD_SIZE;
	if ((uint128)toc.len < records_end) return TRUNCATED~;
	if (@end_is_past(pool_offset, pool_size, (ulong)toc.len) || pool_offset < records_end) return OUT_OF_BOUNDS~;
	char[] pool = toc[(sz)pool_offset:(sz)pool_size];

	sz position = TOC_HEADER_SIZE;
	self.packages = alloc::alloc_array(self.allocator, PackageInfo, package_count);
	foreach (sz package_index, &package : self.packages)
	{
		char kind_raw = toc[position + 0x18];
		if (kind_raw > Kind.SYSTEM.ordinal) return CORRUPT~;
		if (bytes::u16_at(toc, position + 0x1A)! != 0 || bytes::u32_at(toc, position + 0x1C)! != 0) return CORRUPT~;
		*package = {
			.index = package_index,
			.title_id = bytes::u64_at(toc, position)!,
			.root_dir = bytes::u32_at(toc, position + 8)!,
			.exefs_dir = bytes::u32_at(toc, position + 0xC)!,
			.romfs_dir = bytes::u32_at(toc, position + 0x10)!,
			.version = bytes::u32_at(toc, position + 0x14)!,
			.kind = (Kind)kind_raw,
			.flags = toc[position + 0x19],
			.meta_offset = bytes::u64_at(toc, position + 0x20)!,
			.meta_size = bytes::u32_at(toc, position + 0x28)!,
		};
		position += PACKAGE_RECORD_SIZE;
	}

	self.dirs = alloc::alloc_array(self.allocator, DirInfo, (sz)dir_count);
	foreach (&dir : self.dirs)
	{
		*dir = {
			.name = pool_string(pool, bytes::u32_at(toc, position)!, bytes::u32_at(toc, position + 4)!)!,
			.first_child = bytes::u32_at(toc, position + 8)!,
			.child_count = bytes::u32_at(toc, position + 0xC)!,
		};
		position += DIR_RECORD_SIZE;
	}

	self.files = alloc::alloc_array(self.allocator, FileInfo, (sz)file_count);
	foreach (&file : self.files)
	{
		char codec_raw = toc[position + 0x40];
		char codec_flags = toc[position + 0x41];
		ulong size = bytes::u64_at(toc, position + 8)!;
		ulong extent_offset = bytes::u64_at(toc, position + 0x10)!;
		ulong extent_size = bytes::u64_at(toc, position + 0x18)!;
		if (codec_raw > Codec.ZSTD.ordinal) return UNKNOWN_CODEC~;
		if (codec_flags != 0) return UNKNOWN_FLAGS~;
		// a zero-size file has no extent; a nonzero size needs one
		if (size == 0 && (extent_offset != 0 || extent_size != 0 || codec_raw != 0)) return CORRUPT~;
		if (size != 0 && extent_size == 0) return CORRUPT~;
		*file = {
			.name = pool_string(pool, bytes::u32_at(toc, position)!, bytes::u32_at(toc, position + 4)!)!,
			.size = size,
			.sha256 = toc[position + 0x20:32],
			.extent_offset = extent_offset,
			.extent_size = extent_size,
			.codec = (Codec)codec_raw,
		};
		position += FILE_RECORD_SIZE;
	}

	// the children array fills the gap between the file records and the string pool
	sz slot_end = (sz)pool_offset;
	if ((slot_end - position) % 4 != 0) return CORRUPT~;
	sz child_count = (slot_end - position) / 4;
	self.children = alloc::alloc_array(self.allocator, uint, child_count);
	foreach (sz child_index, &child : self.children) *child = bytes::u32_at(toc, position + child_index * 4)!;
}

<* Checks every extent, folder and package against the file and the tables. Zig: checkBounds. *>
fn void? Reader.check_bounds(&self)
{
	ulong file_size = self.superblock.file_size;
	ulong blob_start = self.superblock.blob_offset;
	foreach (file : self.files)
	{
		if (file.size == 0) continue;
		if (file.extent_offset < blob_start || @end_is_past(file.extent_offset, file.extent_size, file_size)) return OUT_OF_BOUNDS~;
		if (file.extent_offset % EXTENT_ALIGN != 0) return CORRUPT~;
	}
	ulong used_slots = 0;
	foreach (dir : self.dirs)
	{
		if (@end_is_past(dir.first_child, dir.child_count, (ulong)self.children.len)) return OUT_OF_BOUNDS~;
		used_slots += dir.child_count;
	}
	// every child slot belongs to exactly one folder
	if (used_slots != self.children.len) return CORRUPT~;
	bool has_base = false;
	foreach (package : self.packages)
	{
		if (package.root_dir >= self.dirs.len) return OUT_OF_BOUNDS~;
		if (package.exefs_dir != NO_DIR && package.exefs_dir >= self.dirs.len) return OUT_OF_BOUNDS~;
		if (package.romfs_dir != NO_DIR && package.romfs_dir >= self.dirs.len) return OUT_OF_BOUNDS~;
		if (package.meta_size != 0 && @end_is_past(package.meta_offset, package.meta_size, file_size)) return OUT_OF_BOUNDS~;
		if ((package.flags & ~PACKAGE_FLAG_STANDALONE_UPDATE) != 0) return UNKNOWN_FLAGS~;
		if (package.kind == BASE) has_base = true;
	}
	// SPEC §3.1.2: an update needs a base in the same container, or the standalone_update flag
	foreach (package : self.packages)
	{
		if (package.kind == UPDATE && !has_base && (package.flags & PACKAGE_FLAG_STANDALONE_UPDATE) == 0) return CORRUPT~;
	}
}

<* The name of a folder or file. Zig: nodeName. *>
fn String Reader.node_name(&self, NodeRef ref)
{
	return ref.is_dir ? self.dirs[ref.index].name : self.files[ref.index].name;
}

<*
 Reads one file's bytes (decompressed), allocated with `allocator` (free with `alloc::free(allocator, data.ptr)`).
 The size is checked; use `read_file_verified` to check the SHA-256 too. Safe to call from several threads at once.
 Zig: readFile.
*>
fn char[]? Reader.read_file(&self, Allocator allocator, sz file_index)
{
	if (file_index < 0 || file_index >= self.files.len) return OUT_OF_BOUNDS~;
	FileInfo file = self.files[file_index];
	if (file.size == 0) return alloc::alloc_array(allocator, char, 0);
	char[] extent = alloc::alloc_array(allocator, char, (sz)file.extent_size);
	usz? bytes_read = self.file.read_all_at(extent, file.extent_offset);
	if (catch bytes_read)
	{
		alloc::free(allocator, extent.ptr);
		return READ_FAILED~;
	}
	if (bytes_read != (usz)extent.len)
	{
		alloc::free(allocator, extent.ptr);
		return TRUNCATED~;
	}
	char[] data;
	switch (file.codec)
	{
		case RAW:
			data = extent;
		case ZSTD:
			defer alloc::free(allocator, extent.ptr);
			char[]? unpacked = zstd::decompress_plain(allocator, extent);
			if (catch failure = unpacked)
			{
				if (failure == mem::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
				return CORRUPT~;
			}
			data = unpacked;
	}
	if ((ulong)data.len != file.size)
	{
		alloc::free(allocator, data.ptr);
		return CORRUPT~;
	}
	return data;
}

<* Like read_file, and checks the file against the SHA-256 stored in the package. Zig: readFileVerified. *>
fn char[]? Reader.read_file_verified(&self, Allocator allocator, sz file_index)
{
	char[] data = self.read_file(allocator, file_index)!;
	if (hash::sha256_digest(data) != self.files[file_index].sha256)
	{
		alloc::free(allocator, data.ptr);
		return FILE_CHECKSUM_MISMATCH~;
	}
	return data;
}

// ---------------------------------------------------------------------------------------------------- access.py

<* The child with node id `id` (a folder below dir_count, else a file). Zig: nodeRef. *>
fn NodeRef? Reader.node_ref(&self, uint id)
{
	if (id < self.dirs.len) return { .is_dir = true, .index = id, .name = self.dirs[id].name };
	ulong file_index = (ulong)id - (ulong)self.dirs.len;
	if (file_index >= self.files.len) return OUT_OF_BOUNDS~;
	return { .is_dir = false, .index = (uint)file_index, .name = self.files[file_index].name };
}
