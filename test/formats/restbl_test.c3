// Tests for goggles::formats::restbl (src/formats/restbl.c3).
//
// The Zig module has no tests of its own. Expected outputs here were made by the Zig reference (release 0.8.9): a
// throwaway program built from the frozen src/formats/restbl.zig ran the same parse/get/set/serialize calls on the same
// tables and printed the bytes (pinned here as hex) or their SHA-256.
//
// The real table (System/Resource/ResourceSizeTable.Product.111.Nin_Ounce_NVN2.rsizetable.zs) is zstd-compressed and
// formats/zstd isn't translated yet, so its test reads an already-decompressed copy named by the GOGGLES_RESTBL_FILE
// environment variable, and skips when that is unset or not a file.
module goggles::tests::formats::restbl;
import goggles::formats::restbl;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;
import std::os::env;

// Version 3, name field 8 bytes. CRC entries out of order, CRC 0x10 twice (the last size wins: 111). Names out of order:
// "zeta", "alpha", "abcdefgh" (fills the field, no zero), "ab" (bytes after its zero ignored) and "" (all zeros).
const char[*] SYNTHETIC_TABLE = x"52455354424c03000000080000000400000005000000300000002c010000100000006400000020000000c8000000100000006f0000007a6574610000000005000000616c7068610000000100000061626364656667680200000061620078797a000003000000000000000000000004000000";

// Zig's serialize of SYNTHETIC_TABLE untouched: CRCs sorted, duplicate gone, names in byte order ("" < "ab" < "abcdefgh"
// < "alpha" < "zeta").
const char[*] SYNTHETIC_WRITTEN = x"52455354424c03000000080000000300000005000000100000006f00000020000000c8000000300000002c010000000000000000000004000000616200000000000003000000616263646566676802000000616c706861000000010000007a6574610000000005000000";

// After set_size("alpha", 9), set_size("NewFile.bin", 77), set_size("NewFile.bin", 78): a new CRC entry 0x86064C9F
// sorted last.
const char[*] SYNTHETIC_EDITED = x"52455354424c03000000080000000400000005000000100000006f00000020000000c8000000300000002c0100009f4c06864e000000000000000000000004000000616200000000000003000000616263646566676802000000616c706861000000090000007a6574610000000005000000";

fn void synthetic_table_reads_like_zig() @test
{
	restbl::Restbl table = restbl::parse(mem, SYNTHETIC_TABLE[..])!!;
	defer table.free();
	assert(table.version == 3 && table.name_size == 8);
	assert(table.size_by_crc.len() == 3 && table.size_by_name.len() == 5);
	assert(table.size_by_crc.get(0x10)!! == 111);
	assert(table.get_size("alpha")!! == 1);
	assert(table.get_size("ab")!! == 3);
	assert(table.get_size("abcdefgh")!! == 2);
	assert(table.get_size("")!! == 4);
	assert(table.get_size("zeta")!! == 5);
	assert(@catch(table.get_size("missing")) == restbl::MISSING_ENTRY);
	assert(@catch(table.get_size("NewFile.bin")) == restbl::MISSING_ENTRY);
	// Names are not CRC entries; crc32("") is 0, also absent.
	assert(!table.is_crc_taken("alpha") && !table.is_crc_taken("") && !table.is_crc_taken("NewFile.bin"));
}

fn void synthetic_table_writes_like_zig() @test
{
	restbl::Restbl table = restbl::parse(mem, SYNTHETIC_TABLE[..])!!;
	defer table.free();
	char[] written = table.serialize(mem)!!;
	defer alloc::free(mem, written);
	assert(mem::equals(written, SYNTHETIC_WRITTEN[..]));

	table.set_size("alpha", 9);
	table.set_size("NewFile.bin", 77);
	table.set_size("NewFile.bin", 78);
	assert(hash::crc32_checksum("NewFile.bin") == 0x86064C9F);
	assert(table.get_size("NewFile.bin")!! == 78 && table.is_crc_taken("NewFile.bin"));
	assert(table.size_by_crc.len() == 4 && table.size_by_name.len() == 5);
	char[] edited = table.serialize(mem)!!;
	defer alloc::free(mem, edited);
	assert(mem::equals(edited, SYNTHETIC_EDITED[..]));

	// A name longer than the name field can't be written.
	table.name_size = 4;
	assert(@catch(table.serialize(mem)) == bytes::INVALID_DATA);
}

fn void parse_rejects_malformed_tables() @test
{
	char[] table = SYNTHETIC_TABLE[..];
	assert(@catch(restbl::parse(mem, table[:0x15])) == bytes::INVALID_DATA);      // shorter than the header
	char[SYNTHETIC_TABLE.len] wrong_magic = SYNTHETIC_TABLE;
	wrong_magic[0] = 'X';
	assert(@catch(restbl::parse(mem, wrong_magic[..])) == bytes::INVALID_DATA);
	assert(@catch(restbl::parse(mem, table[:0x16])) == bytes::INVALID_DATA);      // header only, entries missing
	assert(@catch(restbl::parse(mem, table[:0x16 + 31])) == bytes::INVALID_DATA); // CRC entries cut
	assert(@catch(restbl::parse(mem, table[:table.len - 1])) == bytes::INVALID_DATA); // last size cut
	assert(@catch(restbl::parse(mem, table[:table.len - 6])) == bytes::INVALID_DATA); // last name field cut
}

fn void empty_table_round_trips() @test
{
	char[0x16] header = SYNTHETIC_TABLE[:0x16];
	header[14..] = 0;
	restbl::Restbl table = restbl::parse(mem, header[..])!!;
	defer table.free();
	char[] written = table.serialize(mem)!!;
	defer alloc::free(mem, written);
	char[*] empty_written = x"52455354424c03000000080000000000000000000000";
	assert(mem::equals(written, empty_written[..]));
}

// ------------------------------------------------------------------------------------------------- real game table

<* The decompressed table from GOGGLES_RESTBL_FILE, or "" when it is unset or not a file (the test then skips). *>
fn String decompressed_table_path(Allocator allocator) @local
{
	String? path = env::get_var(allocator, "GOGGLES_RESTBL_FILE");
	if (catch path) return "";
	if (!fs::is_file(path))
	{
		alloc::free(allocator, path);
		return "";
	}
	return path;
}

fn void real_table_matches_zig() @test
{
	String path = decompressed_table_path(mem);
	if (path == "") return;
	defer alloc::free(mem, path);
	char[] data = fs::read_all(mem, path)!!;
	defer alloc::free(mem, data);

	restbl::Restbl table = restbl::parse(mem, data)!!;
	defer table.free();
	assert(table.version == 1 && table.name_size == 160);
	assert(table.size_by_crc.len() == 219968 && table.size_by_name.len() == 10);

	// The game's own table writes back unchanged.
	char[] written = table.serialize(mem)!!;
	defer alloc::free(mem, written);
	assert(mem::equals(written, data));

	String[*] paths = {
		"Tex/Organ_InsideJabu_Jabu_CeilingPlantE_A_Emc.bntx", // a name entry
		"Pack/Actor/Obj_Goggles_Test.pack.zs",
		"Pack/Actor/3DUICamera.pack",                         // a CRC entry
		"Pack/Actor/Item_Heart.pack.zs",
		"Actor/Item_Heart.engine__actor__ActorParam.bgyml",
		"Event/EventFlow/AllSage.bfevfl",                     // a CRC entry
	};
	assert(table.get_size(paths[0])!! == 57736 && !table.is_crc_taken(paths[0]));
	assert(@catch(table.get_size(paths[1])) == restbl::MISSING_ENTRY && !table.is_crc_taken(paths[1]));
	assert(table.get_size(paths[2])!! == 6776 && table.is_crc_taken(paths[2]));
	assert(@catch(table.get_size(paths[3])) == restbl::MISSING_ENTRY && !table.is_crc_taken(paths[3]));
	assert(@catch(table.get_size(paths[4])) == restbl::MISSING_ENTRY && !table.is_crc_taken(paths[4]));
	assert(table.get_size(paths[5])!! == 69936 && table.is_crc_taken(paths[5]));

	table.set_size(paths[0], 400000);
	table.set_size(paths[1], 12345);
	table.set_size(paths[4], 99999);
	table.set_size(paths[2], 7000);
	char[] edited = table.serialize(mem)!!;
	defer alloc::free(mem, edited);
	assert(edited.len == 1761422);
	char[64] edited_sha256 = hash::hex_lower(hash::sha256_digest(edited));
	assert((String)edited_sha256[..] == "fc428ba83892add2464975be4122bd8423c9a0c087b3449046d9332ad43657af");
}
