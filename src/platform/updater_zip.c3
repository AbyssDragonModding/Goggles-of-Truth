// Unpacking a release's ZIP, for goggles::platform::updater (updater.c3). Zig: std.zip.extract(dest, reader, .{})
// (Zig 0.17.1 lib/std/zip.zig), with its default options: no backslashes in names, checksums not verified.
//
// A port of the same checks in the same order: the end record (and the ZIP64 one), every central directory entry,
// the local header that must agree with it, and the names (no "..", no leading '/', no '\'). Entries are stored or
// deflated (the deflate stream is read with goggles::formats::flate). Each entry is written as soon as it is read, so
// a ZIP that turns out bad halfway leaves the entries before it, as Zig did; the updater only cares whether it worked.
//
// The whole ZIP is read into memory first (a release is a few tens of MB), where Zig read the file piece by piece.
module goggles::platform::updater;
import std::io, std::collections::list;
import goggles::core::fs, goggles::formats::flate, goggles::platform::native_files;

// Every reason Zig's zip.extract failed (ZipNoEndRecord, ZipBadFilename, EndOfStream, ...): the ZIP isn't one Zig
// would unpack. The updater turns it into BAD_RELEASE, as Zig's `catch return error.BadRelease` did.
excuse ZIP_NOT_UNPACKED;

const uint ZIP_CENTRAL_FILE_HEADER_SIGNATURE @local = 0x0201_4b50; // "PK\x01\x02"
const uint ZIP_LOCAL_FILE_HEADER_SIGNATURE @local = 0x0403_4b50;   // "PK\x03\x04"
const uint ZIP_END_RECORD_SIGNATURE @local = 0x0605_4b50;          // "PK\x05\x06"
const uint ZIP_END_RECORD64_SIGNATURE @local = 0x0606_4b50;        // "PK\x06\x06"
const uint ZIP_END_LOCATOR64_SIGNATURE @local = 0x0706_4b50;       // "PK\x06\x07"
const ushort ZIP_EXTRA_ZIP64_INFO @local = 0x1;
const ushort ZIP_METHOD_STORE @local = 0;
const ushort ZIP_METHOD_DEFLATE @local = 8;
// sizes of Zig's extern structs
const ulong ZIP_LOCAL_FILE_HEADER_SIZE @local = 30;
const ulong ZIP_CENTRAL_FILE_HEADER_SIZE @local = 46;
const ulong ZIP_END_RECORD_SIZE @local = 22;
const ulong ZIP_END_RECORD64_SIZE @local = 56;
const ulong ZIP_END_LOCATOR64_SIZE @local = 20;
<*
 Zig: the size of extract's file name buffer, std.fs.max_path_bytes (PATH_MAX on Linux and macOS; 32767 UTF-16
 units * 3 + 1 on Windows). A longer name fails (ZipInsufficientBuffer).
*>
const ulong ZIP_LONGEST_FILE_NAME @local = env::WIN32 ? 32767 * 3 + 1 : (env::DARWIN ? 1024 : 4096);

<* The ZIP's bytes, read at offsets; reading past the end fails (Zig: seekTo + takeStruct -> EndOfStream). *>
struct ZipBytes @local
{
	char[] data;
}

fn char[]? ZipBytes.slice(&self, ulong offset, ulong length)
{
	if (offset > self.data.len || length > self.data.len - offset) return ZIP_NOT_UNPACKED~;
	return self.data[(usz)offset:(usz)length];
}

fn ushort? ZipBytes.u16_at(&self, ulong offset)
{
	char[] bytes = self.slice(offset, 2)!;
	return (ushort)bytes[0] | (ushort)bytes[1] << 8;
}

fn uint? ZipBytes.u32_at(&self, ulong offset)
{
	char[] bytes = self.slice(offset, 4)!;
	return (uint)bytes[0] | (uint)bytes[1] << 8 | (uint)bytes[2] << 16 | (uint)bytes[3] << 24;
}

fn ulong? ZipBytes.u64_at(&self, ulong offset)
{
	return (ulong)self.u32_at(offset)! | (ulong)self.u32_at(offset + 4)! << 32;
}

fn ushort read_u16_le(char[] bytes, usz offset) @local => (ushort)bytes[offset] | (ushort)bytes[offset + 1] << 8;
fn uint read_u32_le(char[] bytes, usz offset) @local
	=> (uint)read_u16_le(bytes, offset) | (uint)read_u16_le(bytes, offset + 2) << 16;
fn ulong read_u64_le(char[] bytes, usz offset) @local
	=> (ulong)read_u32_le(bytes, offset) | (ulong)read_u32_le(bytes, offset + 4) << 32;

<* Zig: EndRecord (the end of central directory record). *>
struct ZipEndRecord @local
{
	ushort disk_number;
	ushort central_directory_disk_number;
	ushort record_count_disk;
	ushort record_count_total;
	uint central_directory_size;
	uint central_directory_offset;
	ushort comment_len;
}

fn bool ZipEndRecord.needs_zip64(&self)
{
	return self.record_count_disk == ushort::max || self.record_count_total == ushort::max
		|| self.central_directory_size == uint::max || self.central_directory_offset == uint::max;
}

<*
 Zig: EndRecord.findFile: the end record whose comment runs exactly to the end of the file, trying comment lengths
 0, 1, 2, ... up to 65535.
*>
fn ZipEndRecord? find_zip_end_record(ZipBytes* zip) @local
{
	ulong end_position = zip.data.len;
	ulong record_length_max = min(end_position, ZIP_END_RECORD_SIZE + ushort::max);
	ulong comment_len = 0;
	while (true)
	{
		ulong record_length = comment_len + ZIP_END_RECORD_SIZE;
		if (record_length > record_length_max) return ZIP_NOT_UNPACKED~;
		ulong start = end_position - record_length;
		if (zip.u32_at(start)!! == ZIP_END_RECORD_SIGNATURE && zip.u16_at(start + 20)!! == comment_len)
		{
			return {
				.disk_number = zip.u16_at(start + 4)!!,
				.central_directory_disk_number = zip.u16_at(start + 6)!!,
				.record_count_disk = zip.u16_at(start + 8)!!,
				.record_count_total = zip.u16_at(start + 10)!!,
				.central_directory_size = zip.u32_at(start + 12)!!,
				.central_directory_offset = zip.u32_at(start + 16)!!,
				.comment_len = (ushort)comment_len,
			};
		}
		if (comment_len == ushort::max) return ZIP_NOT_UNPACKED~;
		comment_len++;
	}
}

<* Zig: zip.Iterator (where the central directory is, and how far it has been read). *>
struct ZipIterator @local
{
	ulong record_count;
	ulong directory_offset;
	ulong directory_size;
	ulong record_index;
	ulong record_offset;
}

<* Zig: Iterator.init: the end record, and the ZIP64 end record when the plain one says so. *>
fn ZipIterator? start_zip_iterator(ZipBytes* zip) @local
{
	ZipEndRecord end_record = find_zip_end_record(zip)!;
	if (end_record.record_count_disk != ushort::max && end_record.record_count_disk > end_record.record_count_total)
	{
		return ZIP_NOT_UNPACKED~;
	}
	if (end_record.disk_number != 0 || end_record.central_directory_disk_number != 0) return ZIP_NOT_UNPACKED~;
	bool counts_valid = end_record.record_count_disk != ushort::max && end_record.record_count_total != ushort::max;
	if (counts_valid && end_record.record_count_disk != end_record.record_count_total) return ZIP_NOT_UNPACKED~;

	ZipIterator iterator = {
		.record_count = end_record.record_count_total,
		.directory_offset = end_record.central_directory_offset,
		.directory_size = end_record.central_directory_size,
	};
	if (!end_record.needs_zip64()) return iterator;

	ulong locator_end_offset = (ulong)end_record.comment_len + ZIP_END_RECORD_SIZE + ZIP_END_LOCATOR64_SIZE;
	ulong stream_length = zip.data.len;
	if (locator_end_offset > stream_length) return ZIP_NOT_UNPACKED~;
	char[] locator = zip.slice(stream_length - locator_end_offset, ZIP_END_LOCATOR64_SIZE)!;
	if (read_u32_le(locator, 0) != ZIP_END_LOCATOR64_SIGNATURE) return ZIP_NOT_UNPACKED~;
	// zip64_disk_count must be 0 and total_disk_count 1
	if (read_u32_le(locator, 4) != 0) return ZIP_NOT_UNPACKED~;
	if (read_u32_le(locator, 16) != 1) return ZIP_NOT_UNPACKED~;

	char[] record64 = zip.slice(read_u64_le(locator, 8), ZIP_END_RECORD64_SIZE)!;
	if (read_u32_le(record64, 0) != ZIP_END_RECORD64_SIGNATURE) return ZIP_NOT_UNPACKED~;
	// end_record_size: exactly the record without its first 12 bytes
	if (read_u64_le(record64, 4) != ZIP_END_RECORD64_SIZE - 12) return ZIP_NOT_UNPACKED~;
	// version_needed_to_extract
	if (read_u16_le(record64, 14) > 45) return ZIP_NOT_UNPACKED~;
	ulong record_count_disk = read_u64_le(record64, 24);
	ulong record_count_total = read_u64_le(record64, 32);
	ulong directory_size = read_u64_le(record64, 40);
	ulong directory_offset = read_u64_le(record64, 48);
	bool is_multidisk = read_u32_le(record64, 16) != 0 || read_u32_le(record64, 20) != 0
		|| record_count_disk != record_count_total;
	if (is_multidisk) return ZIP_NOT_UNPACKED~;

	if (end_record.record_count_total == ushort::max)
	{
		iterator.record_count = record_count_total;
	}
	else if (end_record.record_count_total != record_count_total)
	{
		return ZIP_NOT_UNPACKED~;
	}
	if (end_record.central_directory_offset == uint::max)
	{
		iterator.directory_offset = directory_offset;
	}
	else if (end_record.central_directory_offset != directory_offset)
	{
		return ZIP_NOT_UNPACKED~;
	}
	if (end_record.central_directory_size == uint::max)
	{
		iterator.directory_size = directory_size;
	}
	else if (end_record.central_directory_size != directory_size)
	{
		return ZIP_NOT_UNPACKED~;
	}
	return iterator;
}

<* Zig: Iterator.Entry: one file or folder of the central directory. *>
struct ZipEntry @local
{
	ushort version_needed_to_extract;
	ushort flags;
	ushort compression_method;
	ushort last_modification_time;
	ushort last_modification_date;
	ulong header_zip_offset;
	uint crc32;
	uint filename_len;
	ulong compressed_size;
	ulong uncompressed_size;
	ulong file_offset;
}

<* The sizes and offset a ZIP64 extra field may replace (Zig: FileExtents). *>
struct ZipFileExtents @local
{
	ulong uncompressed_size;
	ulong compressed_size;
	ulong local_file_header_offset;
}

<*
 Zig: readZip64FileExtents: the 64-bit values for each 32-bit field that is all ones, in order. `central` adds the
 local header offset and disk number fields (a central directory header); a disk number other than 0 fails.
*>
fn void? read_zip64_file_extents(uint uncompressed_size, uint compressed_size, uint local_file_header_offset,
	ushort disk_number, bool central, ZipFileExtents* extents, char[] data) @local
{
	usz data_offset = 0;
	if (uncompressed_size == uint::max)
	{
		if (data_offset + 8 > data.len) return ZIP_NOT_UNPACKED~;
		extents.uncompressed_size = read_u64_le(data, data_offset);
		data_offset += 8;
	}
	if (compressed_size == uint::max)
	{
		if (data_offset + 8 > data.len) return ZIP_NOT_UNPACKED~;
		extents.compressed_size = read_u64_le(data, data_offset);
		data_offset += 8;
	}
	if (!central) return;
	if (local_file_header_offset == uint::max)
	{
		if (data_offset + 8 > data.len) return ZIP_NOT_UNPACKED~;
		extents.local_file_header_offset = read_u64_le(data, data_offset);
		data_offset += 8;
	}
	if (disk_number == ushort::max)
	{
		if (data_offset + 4 > data.len) return ZIP_NOT_UNPACKED~;
		if (read_u32_le(data, data_offset) != 0) return ZIP_NOT_UNPACKED~;
		data_offset += 4;
	}
}

<*
 Zig: the extra-field loop of Iterator.next and Entry.extractTo: each (id, size, data) record; a record running past
 the field fails; the ZIP64 record (id 1) gives the 64-bit extents.
*>
fn void? read_zip_extra_field(char[] extra, uint uncompressed_size, uint compressed_size, uint local_file_header_offset,
	ushort disk_number, bool central, ZipFileExtents* extents) @local
{
	usz extra_offset = 0;
	while (extra_offset + 4 <= extra.len)
	{
		ushort header_id = read_u16_le(extra, extra_offset);
		usz data_size = read_u16_le(extra, extra_offset + 2);
		usz end = extra_offset + 4 + data_size;
		if (end > extra.len) return ZIP_NOT_UNPACKED~;
		if (header_id == ZIP_EXTRA_ZIP64_INFO)
		{
			read_zip64_file_extents(uncompressed_size, compressed_size, local_file_header_offset, disk_number, central,
				extents, extra[extra_offset + 4:data_size])!;
		}
		extra_offset = end;
	}
}

<* Zig: Iterator.next: the next central directory entry, or false at the end (the directory's size must add up). *>
fn bool? ZipIterator.next(&self, ZipBytes* zip, ZipEntry* entry)
{
	if (self.record_index == self.record_count)
	{
		if (self.record_offset != self.directory_size) return ZIP_NOT_UNPACKED~;
		return false;
	}
	ulong header_zip_offset = self.directory_offset + self.record_offset;
	char[] header = zip.slice(header_zip_offset, ZIP_CENTRAL_FILE_HEADER_SIZE)!;
	if (read_u32_le(header, 0) != ZIP_CENTRAL_FILE_HEADER_SIGNATURE) return ZIP_NOT_UNPACKED~;
	ushort filename_len = read_u16_le(header, 28);
	ushort extra_len = read_u16_le(header, 30);
	ushort comment_len = read_u16_le(header, 32);
	self.record_index++;
	self.record_offset += ZIP_CENTRAL_FILE_HEADER_SIZE + (ulong)filename_len + extra_len + comment_len;

	ushort flags = read_u16_le(header, 8);
	// encrypted
	if (flags & 1) return ZIP_NOT_UNPACKED~;
	ushort disk_number = read_u16_le(header, 34);
	if (disk_number != 0) return ZIP_NOT_UNPACKED~;

	uint compressed_size = read_u32_le(header, 20);
	uint uncompressed_size = read_u32_le(header, 24);
	uint local_file_header_offset = read_u32_le(header, 42);
	ZipFileExtents extents = {
		.uncompressed_size = uncompressed_size,
		.compressed_size = compressed_size,
		.local_file_header_offset = local_file_header_offset,
	};
	if (extra_len > 0)
	{
		char[] extra = zip.slice(header_zip_offset + ZIP_CENTRAL_FILE_HEADER_SIZE + filename_len, extra_len)!;
		read_zip_extra_field(extra, uncompressed_size, compressed_size, local_file_header_offset, disk_number, true,
			&extents)!;
	}
	*entry = {
		.version_needed_to_extract = read_u16_le(header, 6),
		.flags = flags,
		.compression_method = read_u16_le(header, 10),
		.last_modification_time = read_u16_le(header, 12),
		.last_modification_date = read_u16_le(header, 14),
		.header_zip_offset = header_zip_offset,
		.crc32 = read_u32_le(header, 16),
		.filename_len = filename_len,
		.compressed_size = extents.compressed_size,
		.uncompressed_size = extents.uncompressed_size,
		.file_offset = extents.local_file_header_offset,
	};
	return true;
}

fn bool ZipEntry.method_is_supported(&self)
	=> self.compression_method == ZIP_METHOD_STORE || self.compression_method == ZIP_METHOD_DEFLATE;

<* Zig: isBadFilename: empty, starting with '/', or with a ".." part. *>
fn bool is_bad_zip_file_name(String file_name) @local
{
	if (file_name.len == 0 || file_name[0] == '/') return true;
	sz start = 0;
	for (sz index = 0; index <= file_name.len; index++)
	{
		if (index < file_name.len && file_name[index] != '/') continue;
		if (file_name[start:index - start] == "..") return true;
		start = index + 1;
	}
	return false;
}

<* Zig: Entry.getFilename with allow_backslashes = false. *>
fn String? ZipEntry.file_name(&self, ZipBytes* zip)
{
	if (self.filename_len > ZIP_LONGEST_FILE_NAME) return ZIP_NOT_UNPACKED~;
	if (!self.method_is_supported()) return ZIP_NOT_UNPACKED~;
	String file_name = (String)zip.slice(self.header_zip_offset + ZIP_CENTRAL_FILE_HEADER_SIZE, self.filename_len)!;
	if (file_name.contains_char('\\')) return ZIP_NOT_UNPACKED~;
	if (is_bad_zip_file_name(file_name)) return ZIP_NOT_UNPACKED~;
	return file_name;
}

<*
 Zig: Entry.extractTo: checks the local header against the central directory entry, then gives the entry's bytes
 (stored, or inflated), allocated with `allocator`.
*>
fn char[]? ZipEntry.contents(&self, Allocator allocator, ZipBytes* zip)
{
	if (!self.method_is_supported()) return ZIP_NOT_UNPACKED~;
	char[] local_header = zip.slice(self.file_offset, ZIP_LOCAL_FILE_HEADER_SIZE)!;
	if (read_u32_le(local_header, 0) != ZIP_LOCAL_FILE_HEADER_SIGNATURE) return ZIP_NOT_UNPACKED~;
	if (read_u16_le(local_header, 4) != self.version_needed_to_extract) return ZIP_NOT_UNPACKED~;
	if (read_u16_le(local_header, 10) != self.last_modification_time) return ZIP_NOT_UNPACKED~;
	if (read_u16_le(local_header, 12) != self.last_modification_date) return ZIP_NOT_UNPACKED~;
	if (read_u16_le(local_header, 6) != self.flags) return ZIP_NOT_UNPACKED~;
	uint local_crc32 = read_u32_le(local_header, 14);
	if (local_crc32 != 0 && local_crc32 != self.crc32) return ZIP_NOT_UNPACKED~;
	uint local_compressed_size = read_u32_le(local_header, 18);
	uint local_uncompressed_size = read_u32_le(local_header, 22);
	ushort local_filename_len = read_u16_le(local_header, 26);
	ushort local_extra_len = read_u16_le(local_header, 28);
	ZipFileExtents extents = {
		.uncompressed_size = local_uncompressed_size,
		.compressed_size = local_compressed_size,
	};
	if (local_extra_len > 0)
	{
		char[] extra = zip.slice(self.file_offset + ZIP_LOCAL_FILE_HEADER_SIZE + local_filename_len, local_extra_len)!;
		read_zip_extra_field(extra, local_uncompressed_size, local_compressed_size, 0, 0, false, &extents)!;
	}
	if (extents.compressed_size != 0 && extents.compressed_size != self.compressed_size) return ZIP_NOT_UNPACKED~;
	if (extents.uncompressed_size != 0 && extents.uncompressed_size != self.uncompressed_size) return ZIP_NOT_UNPACKED~;
	if (local_filename_len != self.filename_len) return ZIP_NOT_UNPACKED~;

	ulong data_offset = self.file_offset + ZIP_LOCAL_FILE_HEADER_SIZE + local_filename_len + local_extra_len;
	if (self.compression_method == ZIP_METHOD_STORE)
	{
		// Zig: streamExact64(uncompressed_size); a file that ends sooner fails (ZipDecompressTruncated)
		return (char[])((String)zip.slice(data_offset, self.uncompressed_size)!).copy(allocator);
	}
	// deflate: the raw stream starts at the data (Zig, too, gave the inflater everything after it)
	if (data_offset > zip.data.len) return ZIP_NOT_UNPACKED~;
	char[]? inflated = flate::decompress(allocator, zip.data[(usz)data_offset..], RAW);
	if (catch inflated) return ZIP_NOT_UNPACKED~;
	if (inflated.len < self.uncompressed_size)
	{
		alloc::free(allocator, inflated.ptr);
		return ZIP_NOT_UNPACKED~;
	}
	return inflated[:(usz)self.uncompressed_size];
}

<*
 Zig: Entry.extract: a name ending in '/' is a folder (made with its parents; it must have no bytes); anything
 else a file, made only if nothing is at its place yet (Zig's createFile(.exclusive = true)) after its folders.
*>
fn void? ZipEntry.extract(&self, ZipBytes* zip, String destination) => @pool()
{
	String file_name = self.file_name(zip)!;
	if (file_name[^1] == '/')
	{
		if (self.uncompressed_size != 0) return ZIP_NOT_UNPACKED~;
		if (catch fs::make_path(fs::join(tmem, destination, file_name[:file_name.len - 1]))) return ZIP_NOT_UNPACKED~;
		return;
	}
	String path = fs::join(tmem, destination, file_name);
	String parent = fs::dirname(path);
	if (parent.len > 0)
	{
		if (catch fs::make_path(parent)) return ZIP_NOT_UNPACKED~;
	}
	if (@ok(native_files::status_of(path, false))) return ZIP_NOT_UNPACKED~;
	// the file exists (empty) before its bytes are read, as with Zig's createFile then extractTo
	if (catch fs::write_all(path, "")) return ZIP_NOT_UNPACKED~;
	char[] contents = self.contents(tmem, zip)!;
	if (catch fs::write_all(path, contents)) return ZIP_NOT_UNPACKED~;
}

<*
 Unpacks the ZIP `zip_data` into the folder `destination` (which must exist). Zig: std.zip.extract(dest, &reader,
 .{}). ZIP_NOT_UNPACKED for every failure; entries unpacked before it stay.
*>
fn void? extract_zip(String destination, char[] zip_data)
{
	ZipBytes zip = { .data = zip_data };
	ZipIterator iterator = start_zip_iterator(&zip)!;
	ZipEntry entry;
	while (iterator.next(&zip, &entry)!) entry.extract(&zip, destination)!;
}
