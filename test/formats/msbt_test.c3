// Tests for goggles::formats::msbt (src/formats/msbt.c3).
//
// The Zig module has no tests of its own. Expected values here were made by the Zig reference (release 0.8.9): a
// throwaway program built from the frozen src/formats/msbt.zig ran sections/raw/parse/setRaw/addTexts on the same
// files, and its rewritten bytes are pinned by SHA-256.
//
// Real game files: every MSBT of the remake sits in Mals/<lang>.Product.110.sarc.zs (zstd with the zs.zsdic
// dictionary), so until formats/zstd exists the real-file tests read already-extracted .msbt files from the folder
// named by the GOGGLES_MSBT_DIR environment variable (laid out as <lang>/<folder>/<name>.msbt) and skip when it is
// unset or missing. For this translation all 1080 files of USen and EUen (all UTF-8, all LBL1 + TXT2) were run through
// both the Zig and the C3 code with the same calls: every result came out identical, and an unchanged rewrite gives
// back each original file byte for byte.
module goggles::tests::formats::msbt;
import goggles::formats::msbt;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;
import std::os::env;

// UTF-16, LBL1 (101 buckets) + TXT2: tags, surrogates, an odd byte count, a truncated tag, an empty text, an all-space text (1344 bytes)
const char[*] UTF16_BASIC = x"4d7367537464426efffe000001030200000040050000000000000000000000004c424c31b0030000000000000000000065000000000000002c030000010000002c03000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000000000003803000000000000380300000000000038030000010000003803000001000000440300000100000050030000010000005c030000010000006803000001000000740300000100000080030000010000008c030000010000009803000001000000a403000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b003000000000000b0030000074c6162656c31300a000000074c6162656c303000000000074c6162656c303101000000074c6162656c303202000000074c6162656c303303000000074c6162656c303404000000074c6162656c303505000000074c6162656c303606000000074c6162656c303707000000074c6162656c303808000000074c6162656c303909000000545854324d01000000000000000000000b00000030000000500000007e00000098000000c2000000ee0000000a0100002201000029010000290100003701000020002000480065006c006c006f00200057006f0072006c00640020000a0000004b006f006b0069007200690020000e0000000300040001020304530077006f00720064000f000000030021000000630061006600e9002000ac20200000082000ff0720007f000000700061006900720020003dd800de20006c006f006e006500200000d820006c006f007700200000dc00006200650066006f007200650020006e0075006c006c0000006100660074006500720020006e0075006c006c007400720075006e00630020000e0001000200640067006f006e006500730068006f0072007400200074006100670020000e0001006f00640064004109000d000a0020002000200009006d00690064000e0001000100000064006c0065000000ababab";
// the same texts in UTF-16 with an ATR1 section between LBL1 (7 buckets) and TXT2 (624 bytes)
const char[*] UTF16_ATR = x"4d7367537464426efffe000001030300000070020000000000000000000000004c424c31c0000000000000000000000007000000010000003c0000000100000048000000010000005400000002000000600000000300000078000000020000009c00000001000000b4000000074c6162656c303404000000074c6162656c303505000000074c6162656c303606000000074c6162656c303000000000074c6162656c303707000000074c6162656c303101000000074c6162656c303808000000074c6162656c31300a000000074c6162656c303202000000074c6162656c303909000000074c6162656c303303000000415452310800000000000000000000000b00000000000000abababababababab545854324d01000000000000000000000b00000030000000500000007e00000098000000c2000000ee0000000a0100002201000029010000290100003701000020002000480065006c006c006f00200057006f0072006c00640020000a0000004b006f006b0069007200690020000e0000000300040001020304530077006f00720064000f000000030021000000630061006600e9002000ac20200000082000ff0720007f000000700061006900720020003dd800de20006c006f006e006500200000d820006c006f007700200000dc00006200650066006f007200650020006e0075006c006c0000006100660074006500720020006e0075006c006c007400720075006e00630020000e0001000200640067006f006e006500730068006f0072007400200074006100670020000e0001006f00640064004109000d000a0020002000200009006d00690064000e0001000100000064006c0065000000ababab";
// UTF-8, 3 buckets: tags, a truncated tag, a parameter size running past the end, and the label "Dup" twice (272 bytes)
const char[*] UTF8_DUP = x"4d7367537464426efffe000000030200000010010000000000000000000000004c424c3150000000000000000000000003000000020000001c0000000400000028000000020000004400000001420100000001450400000001430200000001460500000003447570060000000344757007000000014100000000014403000000545854327c000000000000000000000008000000240000002e0000004700000052000000610000006700000067000000710000002020706c61696e200a00746167200e000102007800616220726573740f0001020021007472756e63200e00010200626967200e00010200ff007461696cc3a974c3a90064757020666972737400647570207365636f6e6400abababab";
// UTF-8, LBL1 with no buckets, one text (96 bytes)
const char[*] UTF8_ZERO_BUCKETS = x"4d7367537464426efffe000000030200000060000000000000000000000000004c424c3104000000000000000000000000000000abababababababababababab545854320a000000000000000000000001000000080000007800abababababab";
// UTF-8, an NLI1 section instead of LBL1 (96 bytes)
const char[*] UTF8_NO_LBL = x"4d7367537464426efffe000000030200000060000000000000000000000000004e4c49310800000000000000000000000000000000000000abababababababab545854320a000000000000000000000001000000080000007800abababababab";
// UTF-8, label "Past" points at text 1 of 1 (144 bytes)
const char[*] UTF8_BAD_INDEX = x"4d7367537464426efffe000000030200000090000000000000000000000000004c424c313c000000000000000000000005000000000000002c000000000000002c000000020000002c000000000000003c000000000000003c000000024f6b00000000045061737401000000abababab545854320b000000000000000000000001000000080000006f6b00ababababab";
// UTF-8, an LBL1 body with one stray byte at its end (a rebuild would not give it back) (112 bytes)
const char[*] LBL1_NOT_CANONICAL = x"4d7367537464426efffe000000030200000070000000000000000000000000004c424c3119000000000000000000000001000000020000000c00000001500000000001510100000000ababababababab54585432100000000000000000000000020000000c0000000e00000070007100";

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

<* `msbt::set_raw` result checked against Zig's SHA-256 and size; frees it. *>
fn void check_set_raw(char[] file, msbt::NewText[] new_texts, String expected_sha256, sz expected_size) @local
{
	char[] rewritten = msbt::set_raw(mem, file, new_texts)!!;
	defer alloc::free(mem, rewritten);
	assert(rewritten.len == expected_size);
	assert(sha256_hex_is(rewritten, expected_sha256));
}

fn void check_add_texts(char[] file, msbt::NewText[] new_texts, String expected_sha256, sz expected_size) @local
{
	char[] rewritten = msbt::add_texts(mem, file, new_texts)!!;
	defer alloc::free(mem, rewritten);
	assert(rewritten.len == expected_size);
	assert(sha256_hex_is(rewritten, expected_sha256));
}

<* The edits the Zig comparison program made: first and last label replaced (set_raw), or the first replaced and
 "GotNew_A" (twice), "GotNew_B" and "Z" added (add_texts). *>
fn msbt::NewText[2] set_raw_edits(char[] first_label, char[] last_label) @local
{
	return { { first_label, "New first\0" }, { last_label, "Last\0" } };
}

fn msbt::NewText[5] add_texts_edits(char[] first_label) @local
{
	return {
		{ first_label, "Rep\0" },
		{ "GotNew_A", "Alpha\0" },
		{ "GotNew_B", "Beta\0" },
		{ "GotNew_A", "Alpha2\0" },
		{ "Z", "" },
	};
}

fn void sections_lists_magics_offsets_and_sizes() @test
{
	msbt::SectionList found_sections = msbt::sections(mem, UTF16_ATR[:624])!!;
	defer found_sections.free();
	assert(found_sections.len() == 3);
	assert((String)found_sections[0].magic == "LBL1" && found_sections[0].offset == 32 && found_sections[0].size == 192);
	assert((String)found_sections[1].magic == "ATR1" && found_sections[1].offset == 240 && found_sections[1].size == 8);
	assert((String)found_sections[2].magic == "TXT2" && found_sections[2].offset == 272 && found_sections[2].size == 333);
}

fn void sections_rejects_files_shorter_than_the_header() @test
{
	assert(@catch(msbt::sections(mem, UTF16_BASIC[:0x1F])) == bytes::INVALID_DATA);
	assert(@catch(msbt::sections(mem, "")) == bytes::INVALID_DATA);
}

fn void is_utf8_reads_the_encoding_byte() @test
{
	assert(msbt::is_utf8(UTF8_DUP[:272]));
	assert(!msbt::is_utf8(UTF16_BASIC[:1344]));
	assert(!msbt::is_utf8(UTF8_DUP[:0xC]));
}

fn void raw_reads_labels_in_bucket_order_and_texts_as_views() @test
{
	char[] file = UTF8_DUP[:272];
	msbt::Raw labels_and_texts = msbt::raw(mem, file)!!;
	defer labels_and_texts.free();
	String[8] expected_names = { "B", "E", "C", "F", "Dup", "Dup", "A", "D" };
	uint[8] expected_indexes = { 1, 4, 2, 5, 6, 7, 0, 3 };
	sz[8] expected_text_starts = { 180, 190, 215, 226, 241, 247, 247, 257 };
	sz[8] expected_text_lengths = { 10, 25, 11, 15, 6, 0, 10, 11 };
	assert(labels_and_texts.labels.len() == 8 && labels_and_texts.texts.len() == 8);
	for (sz i = 0; i < 8; i++)
	{
		assert((String)labels_and_texts.labels[i].name == expected_names[i]);
		assert(labels_and_texts.labels[i].index == expected_indexes[i]);
		char[] text = labels_and_texts.texts[i];
		assert(text.ptr - file.ptr == expected_text_starts[i] && text.len == expected_text_lengths[i]);
	}
	// the first label of a name wins
	assert(labels_and_texts.index_of("Dup")!! == 6);
	assert((String)labels_and_texts.text("A")!! == "  plain \n\0");
	assert(@catch(labels_and_texts.text("NoSuchLabel")) == msbt::MISSING_LABEL);
}

fn void raw_text_of_a_label_past_the_last_text_is_missing() @test
{
	msbt::Raw labels_and_texts = msbt::raw(mem, UTF8_BAD_INDEX[:144])!!;
	defer labels_and_texts.free();
	assert(labels_and_texts.labels.len() == 2 && labels_and_texts.texts.len() == 1);
	assert(labels_and_texts.index_of("Past")!! == 1);
	assert(@catch(labels_and_texts.text("Past")) == msbt::MISSING_LABEL);
}

fn void raw_rejects_truncated_files() @test
{
	assert(@catch(msbt::raw(mem, UTF16_BASIC[:672])) == bytes::INVALID_DATA);
	assert(@catch(msbt::raw(mem, UTF16_BASIC[:0x1F])) == bytes::INVALID_DATA);
}

fn void parse_decodes_utf16_one_unit_at_a_time() @test
{
	@pool()
	{
		msbt::PlainTexts plain_texts = msbt::parse(tmem, UTF16_BASIC[:1344])!!;
		assert(plain_texts.len() == 11);
		// trimmed, terminator dropped
		assert(plain_texts["Label00"]!! == "Hello World");
		// a tag with 4 parameter bytes and a closing tag removed
		assert(plain_texts["Label01"]!! == "Kokiri Sword!");
		// 2- and 3-byte UTF-8 (U+00E9, U+20AC, U+0800, U+07FF) and U+007F
		assert(plain_texts["Label02"]!! == (String)x"636166c3a920e282ac20e0a08020dfbf207f");
		// a surrogate pair and two lone halves: every half becomes U+FFFD
		assert(plain_texts["Label03"]!! == (String)x"7061697220efbfbdefbfbd206c6f6e6520efbfbd206c6f7720efbfbd");
		// decoding stops at the first 0 unit
		assert(plain_texts["Label04"]!! == "before null");
		// a tag whose parameters run past the end stops decoding; so does one too short to hold its size
		assert(plain_texts["Label05"]!! == "trunc");
		assert(plain_texts["Label06"]!! == "short tag");
		// a trailing odd byte is ignored
		assert(plain_texts["Label07"]!! == "odd");
		assert(plain_texts["Label08"]!! == "");
		assert(plain_texts["Label09"]!! == "");
		// a tag with no parameters
		assert(plain_texts["Label10"]!! == "middle");
	};
}

fn void parse_decodes_utf8_and_keeps_the_last_text_of_a_repeated_label() @test
{
	msbt::PlainTexts plain_texts = msbt::parse(mem, UTF8_DUP[:272])!!;
	defer msbt::free_plain_texts(mem, &plain_texts);
	assert(plain_texts.len() == 7);
	assert(plain_texts["A"]!! == "plain");
	assert(plain_texts["B"]!! == "tag");
	assert(plain_texts["C"]!! == "trunc");
	assert(plain_texts["D"]!! == "big");
	assert(plain_texts["E"]!! == "été");
	assert(plain_texts["F"]!! == "");
	assert(plain_texts["Dup"]!! == "dup second");
}

fn void parse_skips_labels_past_the_last_text() @test
{
	msbt::PlainTexts plain_texts = msbt::parse(mem, UTF8_BAD_INDEX[:144])!!;
	defer msbt::free_plain_texts(mem, &plain_texts);
	assert(plain_texts.len() == 1);
	assert(plain_texts["Ok"]!! == "ok");
	assert(!plain_texts.has_key("Past"));
}

fn void parse_rejects_other_magics_and_truncated_files() @test
{
	char[1344] wrong_magic = UTF16_BASIC[:1344];
	wrong_magic[7] = 'X';
	assert(@catch(msbt::parse(mem, &wrong_magic)) == bytes::INVALID_DATA);
	assert(@catch(msbt::parse(mem, "")) == bytes::INVALID_DATA);
	assert(@catch(msbt::parse(mem, UTF16_BASIC[:672])) == bytes::INVALID_DATA);
}

fn void set_raw_matches_zig() @test
{
	check_set_raw(UTF16_BASIC[:1344], {}, "c4d81199d2166e5b017ec93721591de6093f46b0e76fb87d7b16672a8bd6460d", 1344);
	check_set_raw(UTF16_BASIC[:1344], &&set_raw_edits("Label10", "Label09"),
		"da0ed2910f756e26b54ed703faa9f251f73de0af67b7b30763ee55de21b14040", 1328);
	// sections other than LBL1 and TXT2 are copied
	check_set_raw(UTF16_ATR[:624], {}, "6b9c944aa5cd38ea839cdc7fcd950817be55ef4c1dacbf542376bed46f9f5633", 624);
	check_set_raw(UTF16_ATR[:624], &&set_raw_edits("Label04", "Label03"),
		"d2ab8e3492baa878a310ff3de38033d273974f048e78cc2e7110f98493d58d7c", 560);
	check_set_raw(UTF8_DUP[:272], {}, "7eae0f018ac87fac5820f6c8357d863877cd089d16b5a49462cef1431668767a", 272);
	check_set_raw(UTF8_DUP[:272], &&set_raw_edits("B", "D"),
		"3115084b989ed1def6f29f8be884ff3c1ba7a35dce4157886b698a32d140b4ab", 256);
	check_set_raw(UTF8_ZERO_BUCKETS[:96], {}, "9766e8c14bcfc9fbb7b2b36fc67cd1658d86e3329a83de1f1b91e1166ab4ef77", 96);
	check_set_raw(UTF8_NO_LBL[:96], {}, "cab3a73b68763ddd402c940c17a302b828b8a743871f4dd601035fe1780e5773", 96);
	check_set_raw(UTF8_BAD_INDEX[:144], {}, "abc6ce054e1cb514ae4c7d3abe058eb885d560c27212e72e72bf37a492b1902c", 144);
	check_set_raw(LBL1_NOT_CANONICAL[:112], {}, "d4a09ac1cef15fbc018344b65b656def2776b5e885704902f18ae13895cdba78", 112);
	check_set_raw(LBL1_NOT_CANONICAL[:112], &&set_raw_edits("P", "Q"),
		"d18d75f3435d9139e727606679fd5e2ca7b71d6d18c7a5aa6424f5cdedc30b0f", 128);
}

fn void set_raw_rejects_unknown_labels_and_bad_files() @test
{
	msbt::NewText[1] unknown_label = { { "NoSuchLabel", "x\0" } };
	assert(@catch(msbt::set_raw(mem, UTF8_DUP[:272], &unknown_label)) == bytes::INVALID_DATA);
	assert(@catch(msbt::set_raw(mem, UTF16_BASIC[:672], {})) == bytes::INVALID_DATA);
	assert(@catch(msbt::set_raw(mem, "", {})) == bytes::INVALID_DATA);
}

fn void add_texts_matches_zig() @test
{
	check_add_texts(UTF16_BASIC[:1344], {}, "c4d81199d2166e5b017ec93721591de6093f46b0e76fb87d7b16672a8bd6460d", 1344);
	check_add_texts(UTF16_BASIC[:1344], &&add_texts_edits("Label10"),
		"8e4f4d9bc7e86f45c7a54a6520753d4574c923840acd6003c31549b3d3358cf2", 1392);
	check_add_texts(UTF8_DUP[:272], {}, "7eae0f018ac87fac5820f6c8357d863877cd089d16b5a49462cef1431668767a", 272);
	check_add_texts(UTF8_DUP[:272], &&add_texts_edits("B"),
		"80f8153e310e6ed86c21634b2954552ab8283586143dcba2f5770e2dada346ab", 304);
	check_add_texts(UTF8_ZERO_BUCKETS[:96], {}, "9766e8c14bcfc9fbb7b2b36fc67cd1658d86e3329a83de1f1b91e1166ab4ef77", 96);
	check_add_texts(UTF8_BAD_INDEX[:144], {}, "abc6ce054e1cb514ae4c7d3abe058eb885d560c27212e72e72bf37a492b1902c", 144);
}

fn void add_texts_finds_its_new_labels() @test
{
	char[] rewritten = msbt::add_texts(mem, UTF8_DUP[:272], &&add_texts_edits("B"))!!;
	defer alloc::free(mem, rewritten);
	msbt::PlainTexts plain_texts = msbt::parse(mem, rewritten)!!;
	defer msbt::free_plain_texts(mem, &plain_texts);
	assert(plain_texts.len() == 10);
	assert(plain_texts["B"]!! == "Rep");
	// the second "GotNew_A" replaced the text the first one added
	assert(plain_texts["GotNew_A"]!! == "Alpha2");
	assert(plain_texts["GotNew_B"]!! == "Beta");
	assert(plain_texts["Z"]!! == "");
}

fn void add_texts_supports_only_canonical_lbl1_and_txt2_files() @test
{
	// three sections
	assert(@catch(msbt::add_texts(mem, UTF16_ATR[:624], {})) == bytes::INVALID_DATA);
	// no LBL1
	assert(@catch(msbt::add_texts(mem, UTF8_NO_LBL[:96], {})) == bytes::INVALID_DATA);
	// an LBL1 that would not rebuild to the same bytes
	assert(@catch(msbt::add_texts(mem, LBL1_NOT_CANONICAL[:112], {})) == bytes::INVALID_DATA);
	// a new label needs a bucket
	msbt::NewText[1] new_label = { { "New", "n\0" } };
	assert(@catch(msbt::add_texts(mem, UTF8_ZERO_BUCKETS[:96], &new_label)) == bytes::INVALID_DATA);
	assert(@catch(msbt::add_texts(mem, UTF16_BASIC[:672], {})) == bytes::INVALID_DATA);
}

// ------------------------------------------------------------------------------------------------- real game files

<* The extracted-MSBT folder from GOGGLES_MSBT_DIR, or "" when it is unset or not a folder (the tests then skip). *>
fn String extracted_msbt_folder(Allocator allocator) @local
{
	String? folder = env::get_var(allocator, "GOGGLES_MSBT_DIR");
	if (catch folder) return "";
	if (!fs::is_dir(folder))
	{
		alloc::free(allocator, folder);
		return "";
	}
	return folder;
}

struct PinnedRealFile @local
{
	String path;
	sz label_count;
	String unchanged_sha256;
	String set_raw_sha256;
	sz set_raw_size;
	String add_texts_sha256;
	sz add_texts_size;
}

fn void pinned_real_files_match_zig() @test
{
	@pool()
	{
		String folder = extracted_msbt_folder(tmem);
		if (folder == "") return;
		PinnedRealFile[4] pinned_files = {
			{ "USen/ActorMsg/PouchContent.msbt", 703,
				"13f27922c4bc16209101c701700eb2b132ec2d93cc6f242838163d058f982e96",
				"9d0a51abb4cd7dcb611505885776132f40f7a90e0f7928482b3955261da1a7f6", 64432,
				"4a69e5b5caea236745880aa98a997347ce0ef1f262fecb87b33ffaa9d9aba5f6", 64496 },
			{ "USen/LocationMsg/Location.msbt", 36,
				"3b7056e3d7983ea1aec944f6d554564daf67a342363010a7388dfa1d5f116d9e",
				"aeddf9b4e145b46413d8d20042c5b8c192951b06e01667d862c891b3ca565f66", 1568,
				"ad07a724082ba8d9898ea4f8f2453b84efeb3ff2abeb6f8851b693c36aa61a6a", 1616 },
			{ "EUen/ActorMsg/Npc.msbt", 90,
				"ce8a04d07c9b06cf1599260c599bda4dc1cb31a2444d937b3c4fad2206f753f6",
				"e50d5e2e2dc939b15e940c40af95e7c1a35515f1045943e07589ae14606de5d7", 4720,
				"4678b1ff30c6e16a52daafe5b5fd68039882a911146ea2bafc39e2df6778d22e", 4768 },
			{ "USen/EventFlowMsg/AllSage.msbt", 8,
				"d6108ef2d4a0619168abbda5c8a5dd4cd1e9b7fe196acdff537398e4aa66925b",
				"8c1570296c8f3a942dde90f2116956c1f8628a1c917547682fa3189f56154430", 1232,
				"f2f5d82667d4e5b848111f9424b54ba103b9f669176b73e81587dd8f5eb091a5", 1328 },
		};
		foreach (pinned : pinned_files)
		{
			String path = folder.tconcat("/").tconcat(pinned.path);
			char[]? read_file = fs::read_all(tmem, path);
			if (catch read_file) continue;
			char[] file = read_file;
			assert(sha256_hex_is(file, pinned.unchanged_sha256), "%s is not the expected game file", pinned.path);
			msbt::Raw labels_and_texts = msbt::raw(tmem, file)!!;
			assert(labels_and_texts.labels.len() == pinned.label_count);
			char[] first_label = labels_and_texts.labels[0].name;
			char[] last_label = labels_and_texts.labels[pinned.label_count - 1].name;
			check_set_raw(file, &&set_raw_edits(first_label, last_label), pinned.set_raw_sha256, pinned.set_raw_size);
			check_add_texts(file, &&add_texts_edits(first_label), pinned.add_texts_sha256, pinned.add_texts_size);
			msbt::PlainTexts plain_texts = msbt::parse(tmem, file)!!;
			assert(plain_texts.len() == pinned.label_count);
		}
	};
}

<* Every .msbt under `folder` (recursively): unchanged rewrites give the file back, and parse reads every label. *>
fn sz check_unchanged_rewrites_in(String folder) @local
{
	sz checked_files = 0;
	String[] names = fs::list_dir_sorted(tmem, folder)!!;
	foreach (name : names)
	{
		String path = folder.tconcat("/").tconcat(name);
		if (fs::is_dir(path))
		{
			checked_files += check_unchanged_rewrites_in(path);
			continue;
		}
		if (!name.ends_with(".msbt")) continue;
		char[] file = fs::read_all(tmem, path)!!;
		char[] unchanged = msbt::set_raw(tmem, file, {})!!;
		assert((String)unchanged == (String)file, "set_raw changed %s", path);
		char[] unchanged_with_labels = msbt::add_texts(tmem, file, {})!!;
		assert((String)unchanged_with_labels == (String)file, "add_texts changed %s", path);
		msbt::Raw labels_and_texts = msbt::raw(tmem, file)!!;
		msbt::PlainTexts plain_texts = msbt::parse(tmem, file)!!;
		assert(plain_texts.len() <= labels_and_texts.labels.len());
		checked_files++;
	}
	return checked_files;
}

fn void every_extracted_real_file_rewrites_unchanged() @test
{
	@pool()
	{
		String folder = extracted_msbt_folder(tmem);
		if (folder == "") return;
		assert(check_unchanged_rewrites_in(folder) > 0, "no .msbt file under %s", folder);
	};
}
