// Tests for goggles::formats::sarc (src/formats/sarc.c3).
//
// The Zig module has no tests of its own. Expected outputs here were made by the Zig reference (release 0.8.9): a
// throwaway program built from the frozen src/formats/sarc.zig ran the same list/find/rebuild calls on the same
// archives, and its rebuilt bytes are pinned by SHA-256.
//
// Real game archives: every SARC in the romfs is zstd-compressed (no uncompressed one exists), so a round trip on a
// real archive read straight from the romfs waits for formats/zstd. For this translation 8 game archives (packs from
// Pack/ and Pack/Actor/, Mals/USen.Product.110.sarc, ZsDic.pack; up to 2.3 MB and ~700 files) were decompressed
// outside the repo and run through both the Zig and the C3 code: every listing, identity rebuild and rebuild with
// replacements and additions came out byte-identical, and each identity rebuild reproduced the original archive.
module goggles::tests::formats::sarc;
import goggles::formats::sarc;
import goggles::core::bytes;
import goggles::core::hash;

// Archive A: little-endian, name multiplier 0x65, data at 0x100, files at 0, 0x10 and 0x30 (alignment 16), and the
// third node has no name bit (so `list_files` skips it, while `rebuild` still reads name index 0 for it, as Zig does).
const char[*] ARCHIVE_A = x"534152431400fffe370100000001000000000001534641540c0003006500000087f5e5fc000000010000000008000000fb0b6d16040000011000000013000000133a1fff00000000300000003700000053464e5408000000506172616d2f4f6e652e6267796d6c00506172616d2f54776f2e6267796d6c00556e6e616d65642e62696e00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000004f4e452d44415441000000000000000054574f000000000000000000000000000000000000000000000000000000000068696464656e21";

// Archive B: multiplier 0, so a name's hash is its last character: "b1" and "a1" tie and must keep their order (Zig's
// sort is stable). Files at 0, 0x84 and 0x88 (alignment 4), data at 0x6C (alignment 4).
const char[*] ARCHIVE_B = x"534152431400fffef50000006c00000000000001534641540c0003000000000031000000000000010000000003000000310000000100000184000000880000003200000002000001880000008900000053464e540800000062310000613100006332000000000000000000006265650000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000006161616163";

// Archive C starts with these 0x48 bytes, then zeros up to its data section at 0x6000 (alignment capped at 0x2000),
// then "only file": one file at offset 0, so no offset sets the file alignment (8).
const char[*] ARCHIVE_C_TABLES = x"534152431400fffe096000000060000000000001534641540c00010065000000bc04605400000001000000000900000053464e54080000004f6e6c792e74787400000000";
const sz ARCHIVE_C_DATA_OFFSET = 0x6000;

// A big-endian archive (byte order mark FE FF): readable, but `rebuild` only writes little-endian ones.
const char[*] ARCHIVE_BIG_ENDIAN = x"534152430014feff0000008a000000800100000053464154000c00020000006566abca17010000000000000000000002000e2a8701000004000000080000000a53464e54000800004269672f456e6469616e2e62696e00005a65640000000000000000000000000000000000000000000000000000000000000000000000000042450000000000007a7a";

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

fn char[] make_archive_c(Allocator allocator) @local
{
	char[] archive = alloc::new_array(allocator, char, ARCHIVE_C_DATA_OFFSET + 9);
	archive[0:ARCHIVE_C_TABLES.len] = ARCHIVE_C_TABLES[..];
	archive[ARCHIVE_C_DATA_OFFSET:9] = ((char[])"only file")[..];
	return archive;
}

<*
 Rebuilds `archive` unchanged and with the replacements/additions the Zig comparison program used (first listed file
 becomes "REPLACED:<name>", last listed becomes "x", three files added), and checks both against Zig's digests.
*>
fn void check_rebuilds_match_zig(char[] archive, String identity_sha256, String modified_sha256) @local
{
	sarc::EntryList entries = sarc::list_files(mem, archive)!!;
	defer entries.free();
	sarc::Entry first = entries[0];
	sarc::Entry last = entries[entries.len() - 1];

	char[] identity = sarc::rebuild(mem, archive, {}, {})!!;
	defer alloc::free(mem, identity);
	assert(sha256_hex_is(identity, identity_sha256));

	String first_replacement = string::tformat("REPLACED:%s", (String)first.name);
	sarc::NewFile[] replace = { { first.name, first_replacement }, { last.name, "x" } };
	sarc::NewFile[] add = { { "Added/New1.bin", "hello" }, { "Added/z.txt", "" }, { "A", "1234567890123" } };
	char[] modified = sarc::rebuild(mem, archive, replace, add)!!;
	defer alloc::free(mem, modified);
	assert(sha256_hex_is(modified, modified_sha256));
}

fn void list_files_skips_unnamed_nodes_and_gives_absolute_offsets() @test
{
	sarc::EntryList entries = sarc::list_files(mem, &ARCHIVE_A)!!;
	defer entries.free();
	assert(entries.len() == 2);
	assert((String)entries[0].name == "Param/One.bgyml");
	assert((String)entries[0].data == "ONE-DATA");
	assert(entries[0].start == 256 && entries[0].end == 264);
	assert((String)entries[1].name == "Param/Two.bgyml");
	assert((String)entries[1].data == "TWO");
	assert(entries[1].start == 272 && entries[1].end == 275);
}

fn void find_file_reports_found_and_missing() @test
{
	sarc::Entry found;
	assert(sarc::find_file(mem, &ARCHIVE_A, "Param/Two.bgyml", &found)!!);
	assert((String)found.name == "Param/Two.bgyml");
	assert(found.start == 272 && found.end == 275);
	assert(!sarc::find_file(mem, &ARCHIVE_A, "No/Such/File.bin", &found)!!);
	// the node without the name bit is not listed, so its file cannot be found by name
	assert(!sarc::find_file(mem, &ARCHIVE_A, "Unnamed.bin", &found)!!);
}

fn void rebuild_matches_zig_with_sixteen_byte_alignment() @test
{
	check_rebuilds_match_zig(&ARCHIVE_A,
		"19562e17d7e1dd92b4e198b6886024adbd07df5ad39bbd0867f53ff1e5d0946e",
		"02a709ed0ac048f9964cb446f4842017f2559ef59cca3c3ea06727aa92f2e343");
}

fn void rebuild_keeps_equal_hashes_in_order_like_zig() @test
{
	sarc::EntryList entries = sarc::list_files(mem, &ARCHIVE_B)!!;
	defer entries.free();
	assert(entries.len() == 3);
	assert((String)entries[1].name == "a1" && entries[1].start == 240 && entries[1].end == 244);
	check_rebuilds_match_zig(&ARCHIVE_B,
		"36a8d5534ed08b24af0e5ef7e18f1f5dd5ab5020a69a03ba37c9cfd5776fa616",
		"3c539bd95c541461f0d891b2a1c862f8d861677889c70c85965029aa0861be25");
	// "b1" (hash '1') stays before "a1" (hash '1'), and both sort before "c2" (hash '2')
	char[] identity = sarc::rebuild(mem, &ARCHIVE_B, {}, {})!!;
	defer alloc::free(mem, identity);
	sarc::EntryList rebuilt_entries = sarc::list_files(mem, identity)!!;
	defer rebuilt_entries.free();
	assert((String)rebuilt_entries[0].name == "b1");
	assert((String)rebuilt_entries[1].name == "a1");
	assert((String)rebuilt_entries[2].name == "c2");
}

fn void rebuild_matches_zig_with_a_single_file_and_capped_data_alignment() @test
{
	char[] archive = make_archive_c(mem);
	defer alloc::free(mem, archive);
	sarc::Entry found;
	assert(sarc::find_file(mem, archive, "Only.txt", &found)!!);
	assert(found.start == 24576 && found.end == 24585);
	check_rebuilds_match_zig(archive,
		"94cc058617bd8f3cd719346bd93518101d8e73db679c52cb5e89b9169732e106",
		"d7b1f107e707e63c7da45433abf411a614dab525c1df4239653a57d4f91ddb4a");
}

fn void rebuilt_archive_lists_the_new_contents() @test
{
	sarc::NewFile[] replace = { { "Param/Two.bgyml", "2" } };
	sarc::NewFile[] add = { { "Added/New1.bin", "hello" } };
	char[] rebuilt = sarc::rebuild(mem, &ARCHIVE_A, replace, add)!!;
	defer alloc::free(mem, rebuilt);
	sarc::Entry found;
	assert(sarc::find_file(mem, rebuilt, "Param/Two.bgyml", &found)!!);
	assert((String)found.data == "2");
	assert(sarc::find_file(mem, rebuilt, "Added/New1.bin", &found)!!);
	assert((String)found.data == "hello");
	assert(found.start % 16 == 0);
	assert(bytes::u32_at(rebuilt, 0x8)!! == rebuilt.len);
}

fn void big_endian_archives_read_but_do_not_rebuild() @test
{
	sarc::EntryList entries = sarc::list_files(mem, &ARCHIVE_BIG_ENDIAN)!!;
	defer entries.free();
	assert(entries.len() == 2);
	assert((String)entries[0].name == "Big/Endian.bin" && (String)entries[0].data == "BE");
	assert((String)entries[1].name == "Zed" && (String)entries[1].data == "zz");
	assert(entries[1].start == 0x88 && entries[1].end == 0x8A);
	assert(@catch(sarc::rebuild(mem, &ARCHIVE_BIG_ENDIAN, {}, {})) == bytes::INVALID_DATA);
}

fn void replacing_a_missing_file_fails() @test
{
	sarc::NewFile[] replace = { { "Param/One.bgyml", "1" }, { "No/Such/File.bin", "q" } };
	assert(@catch(sarc::rebuild(mem, &ARCHIVE_A, replace, {})) == sarc::MISSING_ENTRY);
}

fn void malformed_archives_are_invalid_data() @test
{
	sarc::Entry found;
	// shorter than the header, wrong magic
	assert(@catch(sarc::list_files(mem, ARCHIVE_A[:0x13])) == bytes::INVALID_DATA);
	char[*] wrong_magic = ARCHIVE_A;
	wrong_magic[0] = 'Y';
	assert(@catch(sarc::list_files(mem, &wrong_magic)) == bytes::INVALID_DATA);
	assert(@catch(sarc::rebuild(mem, &wrong_magic, {}, {})) == bytes::INVALID_DATA);
	// cut inside the node table, and cut inside the last file's data: find fails even for a file listed earlier
	assert(@catch(sarc::list_files(mem, ARCHIVE_A[:0x40])) == bytes::INVALID_DATA);
	assert(@catch(sarc::find_file(mem, ARCHIVE_B[:ARCHIVE_B.len - 1], "b1", &found)) == bytes::INVALID_DATA);
	assert(@catch(sarc::rebuild(mem, ARCHIVE_B[:ARCHIVE_B.len - 1], {}, {})) == bytes::INVALID_DATA);
}
