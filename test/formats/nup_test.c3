// Tests for goggles::formats::nup (src/formats/nup.c3).
//
// The first test is the Zig module's own test. The others check the rest of the reader the way the Zig code behaves:
// a small package built here (written to a fresh folder under the system's temporary folder, never the repo), and the
// real game package (GAME_PACKAGE), whose expected values were printed by a throwaway Zig program built from the
// frozen src/formats/nup.zig (release 0.8.9). The real-package test returns early when the package is missing, so the
// suite runs on any computer.
module goggles::tests::formats::nup;
import goggles::formats::nup;
import goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;
import std::io, std::time;

const String GAME_PACKAGE = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_nup_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return folder;
}

// ---------------------------------------------------------------------------------------------------- Zig's test

fn void superblock_rejects_bad_magic() @test
{
	char[nup::HEADER_SIZE] buffer;
	assert(@catch(nup::parse_superblock(&buffer)) == nup::BAD_MAGIC);
	buffer[0:4] = nup::MAGIC[0:4];
	bytes::put_u16(&buffer, 4, (ushort)nup::HEADER_SIZE);
	nup::parse_superblock(&buffer)!!;
}

// ------------------------------------------------------------------------------------------------ the superblock

<* A valid superblock: the magic, the header size and nothing else. *>
fn char[nup::HEADER_SIZE] minimal_superblock() @local
{
	char[nup::HEADER_SIZE] buffer;
	buffer[0:4] = nup::MAGIC[0:4];
	bytes::put_u16(&buffer, 4, (ushort)nup::HEADER_SIZE);
	return buffer;
}

fn void superblock_refuses_what_the_format_forbids() @test
{
	char[nup::HEADER_SIZE] buffer = minimal_superblock();
	assert(@catch(nup::parse_superblock(buffer[:nup::HEADER_SIZE - 1])) == nup::TRUNCATED);

	buffer = minimal_superblock();
	buffer[3] = 2;
	assert(@catch(nup::parse_superblock(&buffer)) == nup::UNSUPPORTED_VERSION);

	buffer = minimal_superblock();
	bytes::put_u16(&buffer, 4, 0x7F);
	assert(@catch(nup::parse_superblock(&buffer)) == nup::CORRUPT);

	buffer = minimal_superblock();
	buffer[0x7F] = 1; // last reserved byte
	assert(@catch(nup::parse_superblock(&buffer)) == nup::CORRUPT);

	buffer = minimal_superblock();
	bytes::put_u32(&buffer, 0x4C, 1);
	assert(@catch(nup::parse_superblock(&buffer)) == nup::UNKNOWN_FLAGS);
}

fn void superblock_fields_are_read_little_endian() @test
{
	char[nup::HEADER_SIZE] buffer = minimal_superblock();
	bytes::put_u16(&buffer, 6, 3);
	bytes::put_u64(&buffer, 8, 0x80);
	bytes::put_u64(&buffer, 0x10, 0x1234_5678_9ABC);
	foreach (index, &byte : buffer[0x18:32]) *byte = (char)index;
	bytes::put_u64(&buffer, 0x38, 0x4000);
	bytes::put_u64(&buffer, 0x40, 0x5_0000_0000);
	bytes::put_u32(&buffer, 0x48, 7);
	foreach (index, &byte : buffer[0x50:16]) *byte = (char)(0xF0 + index);
	nup::Superblock superblock = nup::parse_superblock(&buffer)!!;
	assert(superblock.header_size == 0x80 && superblock.header_version == 3);
	assert(superblock.toc_offset == 0x80 && superblock.toc_size == 0x1234_5678_9ABC);
	assert(superblock.toc_sha256[0] == 0 && superblock.toc_sha256[31] == 31);
	assert(superblock.blob_offset == 0x4000 && superblock.file_size == 0x5_0000_0000);
	assert(superblock.package_count == 7 && superblock.flags == 0);
	assert(superblock.uuid[0] == 0xF0 && superblock.uuid[15] == 0xFF);
}

// ------------------------------------------------------------------------------------------ a package built here

const String RAW_FILE_TEXT = "a raw file, stored as is";
const String PACKED_FILE_TEXT = "a zstd file, the quick brown fox jumps over the lazy dog, the quick brown fox";

<*
 A small .nup: one base package whose root folder holds "exefs" (empty) and "romfs", and romfs holds "a.txt" (raw),
 "b.bin" (zstd) and "empty" (zero bytes). Node ids: folders 0 root, 1 exefs, 2 romfs; files 3, 4, 5.
 The result belongs to `mem`. `corrupt_stored_hash` stores a wrong SHA-256 for a.txt.
*>
fn char[] build_small_package(bool corrupt_stored_hash = false) @local
{
	char[] packed_file = zstd::compress_plain(mem, PACKED_FILE_TEXT)!!;
	defer alloc::free(mem, packed_file.ptr);
	String pool = "exefsromfsa.txtb.binempty";

	bytes::Buffer toc;
	toc.init(mem);
	defer toc.free();
	// header: magic, package count, dir count, file count, pool offset (filled below), pool size
	toc.append(TOC_MAGIC_BYTES);
	toc.append_u32(1);
	toc.append_u64(3);
	toc.append_u64(3);
	sz pool_offset_field = toc.reserve(8);
	toc.append_u64((ulong)pool.len);
	toc.append_zeros(nup::TOC_HEADER_SIZE - toc.len());
	// the package: title id, root/exefs/romfs folders, version, kind base, no flags, no meta
	toc.append_u64(0x0100_0000_0000_1000);
	toc.append_u32(0);
	toc.append_u32(1);
	toc.append_u32(2);
	toc.append_u32(65536);
	toc.append_byte((char)nup::Kind.BASE.ordinal);
	toc.append_zeros(nup::PACKAGE_RECORD_SIZE - 0x19);
	// folders: name offset/length, first child, child count, 8 unused bytes
	uint[4][3] dir_fields = { { 0, 0, 0, 2 }, { 0, 5, 2, 0 }, { 5, 5, 2, 3 } };
	foreach (fields : dir_fields)
	{
		foreach (field : fields) toc.append_u32(field);
		toc.append_zeros(8);
	}
	// files, with their extents placed after the TOC (filled in once the blob offset is known)
	char[][3] file_data = { RAW_FILE_TEXT, packed_file, {} };
	char[][3] unpacked_data = { RAW_FILE_TEXT, PACKED_FILE_TEXT, {} };
	uint[2][3] file_names = { { 10, 5 }, { 15, 5 }, { 20, 5 } };
	sz[3] extent_offset_fields;
	foreach (file_index, data : file_data)
	{
		toc.append_u32(file_names[file_index][0]);
		toc.append_u32(file_names[file_index][1]);
		toc.append_u64((ulong)unpacked_data[file_index].len);
		extent_offset_fields[file_index] = toc.reserve(8);
		toc.append_u64((ulong)data.len);
		char[32] digest = hash::sha256_digest(unpacked_data[file_index]);
		if (corrupt_stored_hash && file_index == 0) digest[0] ^= 1;
		toc.append(&digest);
		toc.append_byte(file_index == 1 ? (char)nup::Codec.ZSTD.ordinal : (char)nup::Codec.RAW.ordinal);
		toc.append_zeros(nup::FILE_RECORD_SIZE - 0x41);
	}
	// children: root -> exefs, romfs; romfs -> its three files (sorted by name)
	foreach (child : (uint[]){ 1, 2, 3, 4, 5 }) toc.append_u32(child);
	toc.put_u64(pool_offset_field, (ulong)toc.len());
	toc.append(pool);

	ulong toc_offset = nup::HEADER_SIZE;
	ulong blob_offset = (ulong)bytes::align_up(nup::HEADER_SIZE + toc.len(), (sz)nup::EXTENT_ALIGN);
	ulong next_extent = blob_offset;
	foreach (file_index, data : file_data)
	{
		if (data.len == 0) continue; // a zero-size file has no extent
		toc.put_u64(extent_offset_fields[file_index], next_extent);
		next_extent = (ulong)bytes::align_up((sz)(next_extent + data.len), (sz)nup::EXTENT_ALIGN);
	}

	bytes::Buffer package;
	package.init(mem);
	defer package.free();
	package.append(nup::MAGIC);
	package.append_u16((ushort)nup::HEADER_SIZE);
	package.append_u16(1);
	package.append_u64(toc_offset);
	package.append_u64((ulong)toc.len());
	char[32] toc_digest = hash::sha256_digest(toc.bytes());
	package.append(&toc_digest);
	package.append_u64(blob_offset);
	sz file_size_field = package.reserve(8);
	package.append_u32(1);
	package.append_u32(0);
	package.append_zeros(nup::HEADER_SIZE - package.len());
	package.append(toc.bytes());
	foreach (data : file_data)
	{
		if (data.len == 0) continue;
		package.align_to((sz)nup::EXTENT_ALIGN);
		package.append(data);
	}
	package.put_u64(file_size_field, (ulong)package.len());
	return package.to_owned_slice();
}

const char[] TOC_MAGIC_BYTES = "TOC\x01";

<* Writes `data` as a .nup in `folder` and returns its path (scratch memory). *>
fn String write_package(String folder, String name, char[] data) @local
{
	String path = fs::join(tmem, folder, name);
	fs::write_all(path, data)!!;
	return path;
}

fn void a_small_package_opens_and_reads_back() @test => @pool()
{
	String folder = make_scratch_folder("small");
	defer (void)fs::delete_tree(folder);
	char[] package_bytes = build_small_package();
	defer alloc::free(mem, package_bytes.ptr);
	String path = write_package(folder, "small.nup", package_bytes);

	nup::Reader reader;
	reader.open(mem, path)!!;
	defer reader.close();
	assert(reader.superblock.file_size == package_bytes.len);
	assert(reader.packages.len == 1 && reader.dirs.len == 3 && reader.files.len == 3 && reader.children.len == 5);
	nup::PackageInfo package = reader.packages[0];
	assert(package.index == 0 && package.title_id == 0x0100_0000_0000_1000 && package.kind == BASE);
	assert(package.version == 65536 && package.root_dir == 0 && package.exefs_dir == 1 && package.romfs_dir == 2);

	nup::NodeRef exefs = reader.node_ref(1)!!;
	assert(exefs.is_dir && exefs.index == 1 && exefs.name == "exefs");
	nup::NodeRef packed = reader.node_ref(4)!!;
	assert(!packed.is_dir && packed.index == 1 && packed.name == "b.bin" && reader.node_name(packed) == "b.bin");
	assert(@catch(reader.node_ref(6)) == nup::OUT_OF_BOUNDS);

	nup::DirInfo romfs = reader.dirs[package.romfs_dir];
	assert(romfs.name == "romfs" && romfs.first_child == 2 && romfs.child_count == 3);
	assert(reader.files[0].codec == RAW && reader.files[1].codec == ZSTD && reader.files[2].size == 0);

	char[] raw = reader.read_file_verified(mem, 0)!!;
	defer alloc::free(mem, raw.ptr);
	assert((String)raw == RAW_FILE_TEXT);
	char[] unpacked = reader.read_file_verified(mem, 1)!!;
	defer alloc::free(mem, unpacked.ptr);
	assert((String)unpacked == PACKED_FILE_TEXT);
	char[] empty = reader.read_file_verified(mem, 2)!!;
	defer alloc::free(mem, empty.ptr);
	assert(empty.len == 0);
	assert(@catch(reader.read_file(mem, 3)) == nup::OUT_OF_BOUNDS);
}

fn void damaged_packages_are_refused() @test => @pool()
{
	String folder = make_scratch_folder("damaged");
	defer (void)fs::delete_tree(folder);
	char[] package_bytes = build_small_package();
	defer alloc::free(mem, package_bytes.ptr);
	nup::Reader reader;

	assert(@catch(reader.open(mem, fs::join(tmem, folder, "missing.nup"))) == nup::READ_FAILED);

	// one TOC byte changed: the checksum no longer matches
	package_bytes[nup::HEADER_SIZE + 0x40] ^= 1;
	String path = write_package(folder, "toc.nup", package_bytes);
	assert(@catch(reader.open(mem, path)) == nup::TOC_CHECKSUM_MISMATCH);
	package_bytes[nup::HEADER_SIZE + 0x40] ^= 1;

	// a byte missing at the end: the size in the superblock is wrong
	path = write_package(folder, "short.nup", package_bytes[:package_bytes.len - 1]);
	assert(@catch(reader.open(mem, path)) == nup::CORRUPT);

	// only the header
	path = write_package(folder, "head.nup", package_bytes[:nup::HEADER_SIZE - 1]);
	assert(@catch(reader.open(mem, path)) == nup::TRUNCATED);

	// a file whose stored SHA-256 is wrong: read_file still reads it, read_file_verified refuses it
	char[] wrong_hash = build_small_package(corrupt_stored_hash: true);
	defer alloc::free(mem, wrong_hash.ptr);
	path = write_package(folder, "hash.nup", wrong_hash);
	reader.open(mem, path)!!;
	defer reader.close();
	char[] raw = reader.read_file(mem, 0)!!;
	defer alloc::free(mem, raw.ptr);
	assert((String)raw == RAW_FILE_TEXT);
	assert(@catch(reader.read_file_verified(mem, 0)) == nup::FILE_CHECKSUM_MISMATCH);
}

// ------------------------------------------------------------------------------------------- the real game package

fn void the_game_package_reads_as_the_zig_reader_read_it() @test => @pool()
{
	if (!fs::is_file(GAME_PACKAGE)) return;
	nup::Reader reader;
	reader.open(mem, GAME_PACKAGE)!!;
	defer reader.close();

	nup::Superblock superblock = reader.superblock;
	assert(superblock.header_size == 128 && superblock.header_version == 1);
	assert(superblock.toc_offset == 128 && superblock.toc_size == 21163024);
	assert((String)hash::hex_lower(superblock.toc_sha256)[..] == "c60730417594ad6d37ccf35385f885fa44a587e52cf949585c11b8ef83331a63");
	assert(superblock.blob_offset == 21163152 && superblock.file_size == 25020741061);
	assert(superblock.package_count == 1 && superblock.flags == 0);
	assert(reader.packages.len == 1 && reader.dirs.len == 601 && reader.files.len == 186592 && reader.children.len == 187192);

	nup::PackageInfo package = reader.packages[0];
	assert(package.title_id == 0x0400486024dec000 && package.kind == UPDATE && package.version == 131072);
	assert(package.flags == nup::PACKAGE_FLAG_STANDALONE_UPDATE);
	assert(package.root_dir == 0 && package.exefs_dir == 1 && package.romfs_dir == 2);
	assert(package.meta_offset == 25020701072 && package.meta_size == 39989);

	nup::DirInfo exefs = reader.dirs[package.exefs_dir];
	nup::NodeRef first_exefs_file = reader.node_ref(reader.children[exefs.first_child])!!;
	assert(!first_exefs_file.is_dir && first_exefs_file.index == 0 && first_exefs_file.name == "main");

	// exefs/main is stored raw, main.npdm compressed; the hashes are the data's (and the TOC's)
	nup::FileInfo main = reader.files[0];
	assert(main.codec == RAW && main.size == 29953289 && main.extent_offset == 21163152);
	char[] main_data = reader.read_file_verified(mem, 0)!!;
	defer alloc::free(mem, main_data.ptr);
	assert(sha256_hex_is(main_data, "7db9ddfda088c22d219ef13496decd7077c68cd67d4b37f53f4ac46a082768f2"));
	assert(reader.files[1].name == "main.npdm" && reader.files[1].codec == ZSTD && reader.files[1].extent_size == 1259);
	char[] npdm = reader.read_file_verified(mem, 1)!!;
	defer alloc::free(mem, npdm.ptr);
	assert(npdm.len == 1828 && sha256_hex_is(npdm, "94c154d83cbaca00d092958cc2b3a0494d7308fe49de8cb33ece7e9e67303ea7"));

	// a romfs file, also against the extracted romfs when it is there
	assert(reader.files[6].name == "DeadHand_Hand.brain.landbattle.module.ainb");
	char[] ainb = reader.read_file_verified(mem, 6)!!;
	defer alloc::free(mem, ainb.ptr);
	assert(ainb.len == 596 && sha256_hex_is(ainb, "361033dc3782e396e7e03d144162f7bf57256cd63a0fca317db8a2f51d5b0ca3"));
	String extracted_path = GAME_ROMFS.tconcat("AI/DeadHand_Hand.brain.landbattle.module.ainb");
	if (fs::is_file(extracted_path))
	{
		char[] extracted = fs::read_all(mem, extracted_path)!!;
		defer alloc::free(mem, extracted.ptr);
		assert(mem::equals(extracted, ainb));
	}
}
