// Tests for goggles::formats::byml (src/formats/byml.c3).
//
// The Zig module has one test ("round trip keeps types"), ported first. Every pinned byte string and SHA-256 below was
// made by the Zig reference (release 0.8.9): a throwaway program built from the frozen src/formats/byml.zig wrote the
// same trees, patched the same files and read the same real game files.
//
// Real game files: the romfs has 4617 plain (uncompressed) .bgyml files. During the translation all of them, plus 3600
// corrupted copies, went through both the Zig and the C3 code (parse tree, little- and big-endian writes, re-read of the
// big-endian write, an edited copy, `patch_root_u32`, loose/exact equality, faults): every result was identical. The
// tests at the end re-check a pinned set and the whole-romfs counts when the romfs is on this machine, and skip
// (passing) when it isn't.
module goggles::tests::formats::byml;
import goggles::formats::byml;
import goggles::core::bytes;
import goggles::core::hash;
import std::io;
import std::io::file;
import std::io::path;

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

fn bool bytes_equal(char[] first, char[] second) @local => (String)first == (String)second;

// ---------------------------------------------------------------------------------------------------------------------
// The Zig test

fn void round_trip_keeps_types() @test => @pool()
{
	byml::Dict* root = byml::dict_create(tmem);
	root.put("Name", byml::string_value("Hookshot"));
	root.put("Count", byml::uint_value(3));
	root.put("Big", byml::uint64_value(11738513547087641325));
	root.put("Flag", byml::bool_value(true));
	byml::Array* list = root.ensure_array("List");
	list.append(byml::float_value(1.5));
	list.append(byml::int_value(-2));

	char[] data = byml::dump_default(tmem, byml::dict_value(root))!!;
	byml::Dict* back = byml::load_dict(tmem, data)!!;
	assert(byml::dict_value(root).exact_equals(byml::dict_value(back)));
	assert(back.get_int("Big")!! == (int128)11738513547087641325);
	char[] again = byml::dump_default(tmem, byml::dict_value(back))!!;
	assert(bytes_equal(data, again));
	// the bytes Zig wrote for this tree
	assert(bytes_equal(data, &ZIG_TEST_TREE));
}

const char[*] ZIG_TEST_TREE = x"59420700100000004800000060000000c20500001c00000020000000260000002b000000300000003500000042696700436f756e7400466c6167004c697374004e616d6500000000c20100000c00000015000000486f6f6b73686f7400000000c1050000000000d5a0000000010000d303000000020000d001000000030000c08c000000040000a000000000c0020000d2d100000000c03ffeffffff00000000edfa44b5e093e7a2";

// ---------------------------------------------------------------------------------------------------------------------
// Writing: bytes pinned from Zig

<*
 A tree with everything the writer treats specially: two equal sub-dictionaries in different key orders (written
 once), equal nested arrays (written once), the same 64-bit bits as int64 and uint64 (two values) and a double twice
 (one value), binary data twice (written twice: only containers and 64-bit values are shared), null, empty string,
 non-ASCII text, empty containers, keys whose byte order differs from alphabetical ("B" < "a" < "ab" < "\xFFz"), -0.0,
 and a repeated key appended directly (written in its order: the dictionary sort is stable).
*>
fn byml::Dict* sample_tree(Allocator allocator) @local
{
	byml::Dict* root = byml::dict_create(allocator);
	byml::Dict* first = byml::dict_create(allocator);
	first.put("Speed", byml::float_value(1.25));
	first.put("Id", byml::uint64_value(0x1122334455667788));
	first.put("Name", byml::string_value("Twin"));
	byml::Dict* second = byml::dict_create(allocator);
	second.put("Name", byml::string_value("Twin"));
	second.put("Speed", byml::float_value(1.25));
	second.put("Id", byml::uint64_value(0x1122334455667788));
	root.put("First", byml::dict_value(first));
	root.put("Second", byml::dict_value(second));
	byml::Array* list = root.ensure_array("List");
	list.append(byml::int64_value(0x1122334455667788));
	list.append(byml::uint64_value(0x1122334455667788));
	list.append(byml::double_value(2.5));
	list.append(byml::double_value(2.5));
	list.append(byml::binary_value(x"010203"));
	list.append(byml::binary_value(x"010203"));
	list.append(byml::NULL_VALUE);
	list.append(byml::bool_value(false));
	list.append(byml::int_value(-1));
	list.append(byml::uint_value(0xFFFFFFFF));
	list.append(byml::string_value(""));
	list.append(byml::string_value("\u00e9t\u00e9"));
	list.append(byml::array_value(byml::array_create(allocator)));
	list.append(byml::dict_value(byml::dict_create(allocator)));
	byml::Array* nested = byml::array_create(allocator);
	nested.append(byml::dict_value(first));
	nested.append(byml::float_value(-0.0));
	list.append(byml::array_value(nested));
	list.append(byml::array_value(nested).clone(allocator));
	root.put("ab", byml::string_value("B"));
	root.put("a", byml::string_value("ab"));
	root.put("B", byml::string_value("a"));
	root.put("\xFFz", byml::double_value(-0.0));
	root.entries.push({ .key = "Dup", .value = byml::int_value(1) });
	root.entries.push({ .key = "Dup", .value = byml::int_value(2) });
	return root;
}

const char[*] SAMPLE_LE = x"594207001000000074000000a8000000c20b000034000000360000003a0000004000000043000000480000004d000000540000005a0000005c0000005f000000620000004200447570004669727374004964004c697374004e616d65005365636f6e64005370656564006100616200ff7a000000c2060000200000002100000023000000280000002a0000002d000000330000000042005477696e006100616200c3a974c3a90000c1090000000000a003000000010000d101000000010000d102000000020000c1f4000000040000c010010000060000c1f4000000080000a004000000090000a0010000000a0000d690010000c1030000030000d598010000050000a002000000070000d20000a03fc0100000d4d5d6d6a1a1ffd0d1d3a0a0c0c1c0c0a001000098010000a8010000a8010000640100006c0100000000000000000000ffffffffffffffff000000000500000074010000780100007c0100007c01000003000000010203000300000001020300c0000000c1000000c0020000c1d20000f400000000000080000000000000000000000080887766554433221188776655443322110000000000000440";
const char[*] SAMPLE_BE_V3 = x"425900030000001000000074000000a8c200000b00000034000000360000003a0000004000000043000000480000004d000000540000005a0000005c0000005f000000624200447570004669727374004964004c697374004e616d65005365636f6e64005370656564006100616200ff7a000000c2000006000000200000002100000023000000280000002a0000002d000000330042005477696e006100616200c3a974c3a90000c1000009000000a000000003000001d100000001000001d100000002000002c1000000f4000004c000000110000006c1000000f4000008a000000004000009a00000000100000ad600000190c1000003000003d500000198000005a000000002000007d23fa00000c0000010d4d5d6d6a1a1ffd0d1d3a0a0c0c1c0c0000001a000000198000001a8000001a8000001640000016c0000000000000000ffffffffffffffff000000000000000500000174000001780000017c0000017c00000003010203000000000301020300c0000000c1000000c0000002c1d20000000000f480000000000000008000000000000000112233445566778811223344556677884004000000000000";
const char[*] ARRAY_ROOT = x"5942070010000000340000004c000000c203000014000000170000001c000000220000004964004e616d65005370656564000000c20200001000000015000000170000005477696e00780000c0030000a0c1c100010000006000000060000000c1030000000000d580000000010000a000000000020000d20000a03f000000008877665544332211";
const char[*] NO_ROOT = x"59420700000000000000000000000000";
const char[*] NO_ROOT_BE = x"42590002000000000000000000000000";

fn void sample_tree_writes_the_bytes_zig_writes() @test => @pool()
{
	byml::Dict* root = sample_tree(tmem);
	byml::Value root_value = byml::dict_value(root);
	char[] little = byml::dump_default(tmem, root_value)!!;
	assert(bytes_equal(little, &SAMPLE_LE));
	char[] big = byml::dump(tmem, &root_value, 3, true)!!;
	assert(bytes_equal(big, &SAMPLE_BE_V3));

	// read back: version and byte order kept, both repeated keys kept in order
	byml::Document little_read = byml::load(tmem, little)!!;
	assert(little_read.has_root && little_read.version == 7 && !little_read.big_endian);
	byml::Document big_read = byml::load(tmem, big)!!;
	assert(big_read.has_root && big_read.version == 3 && big_read.big_endian);
	byml::Dict* read_root = little_read.root.dict;
	assert(read_root.entries.len() == root.entries.len());
	assert(read_root.entries[0].key == "B" && read_root.entries[1].key == "Dup" && read_root.entries[2].key == "Dup");
	assert(read_root.entries[1].value.int32 == 1 && read_root.entries[2].value.int32 == 2);
	// Like Zig, equality looks keys up with `get` (the first match), so a dictionary with a repeated key whose values
	// differ is not even equal to itself; without the repeated key the read tree equals the written one.
	assert(!root_value.exact_equals(root_value));
	root.remove("Dup");
	root.remove("Dup");
	read_root.remove("Dup");
	read_root.remove("Dup");
	assert(little_read.root.exact_equals(root_value));
	big_read.root.dict.remove("Dup");
	big_read.root.dict.remove("Dup");
	assert(big_read.root.exact_equals(root_value));
	big_read.root.dict.entries.push({ .key = "Dup", .value = byml::int_value(1) });
	big_read.root.dict.entries.push({ .key = "Dup", .value = byml::int_value(2) });
	assert(bytes_equal(byml::dump(tmem, &big_read.root, big_read.version, big_read.big_endian)!!, big));
	assert(bytes_equal(byml::dump_default(tmem, big_read.root)!!, little));
}

fn void array_roots_and_missing_roots() @test => @pool()
{
	byml::Dict* root = sample_tree(tmem);
	byml::Array* array = byml::array_create(tmem);
	array.append(byml::string_value("x"));
	array.append(byml::dict_value(root.get_dict("First")!!));
	array.append(byml::dict_value(root.get_dict("Second")!!));
	assert(bytes_equal(byml::dump_default(tmem, byml::array_value(array))!!, &ARRAY_ROOT));

	assert(bytes_equal(byml::dump(tmem, null, 7, false)!!, &NO_ROOT));
	assert(bytes_equal(byml::dump(tmem, null, 2, true)!!, &NO_ROOT_BE));
	byml::Document empty = byml::load(tmem, &NO_ROOT_BE)!!;
	assert(!empty.has_root && empty.version == 2 && empty.big_endian && empty.root.kind == NULL);
	assert(@catch(byml::load_dict(tmem, &NO_ROOT)) == bytes::INVALID_DATA);
	assert(@catch(byml::load_dict(tmem, &ARRAY_ROOT)) == bytes::INVALID_DATA);

	// a scalar can't be a root
	assert(@catch(byml::dump_default(tmem, byml::int_value(1))) == bytes::INVALID_DATA);
}

fn void dump_result_belongs_to_the_given_allocator() @test
{
	// heap allocator: the scratch arena is freed inside `dump`, the result is ours to free
	@pool()
	{
		byml::Dict* root = sample_tree(tmem);
		char[] little = byml::dump_default(mem, byml::dict_value(root))!!;
		defer alloc::free(mem, little);
		assert(bytes_equal(little, &SAMPLE_LE));
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Patching in place

const char[*] PATCH_COUNT = x"59420700100000004800000060000000c20500001c00000020000000260000002b000000300000003500000042696700436f756e7400466c6167004c697374004e616d6500000000c20100000c00000015000000486f6f6b73686f7400000000c1050000000000d5a0000000010000d3d4c3b2a1020000d001000000030000c08c000000040000a000000000c0020000d2d100000000c03ffeffffff00000000edfa44b5e093e7a2";
const char[*] PATCH_COUNT_BE = x"42590007000000100000004800000060c20000050000001c00000020000000260000002b000000300000003542696700436f756e7400466c6167004c697374004e616d6500000000c20000010000000c00000015486f6f6b73686f7400000000c1000005000000d5000000a0000001d3a1b2c3d4000002d000000001000003c00000008c000004a000000000c0000002d2d100003fc00000fffffffe00000000a2e793e0b544faed";

fn void patch_root_u32_overwrites_one_integer() @test => @pool()
{
	char[] patched = byml::patch_root_u32(tmem, &ZIG_TEST_TREE, "Count", 0xA1B2C3D4)!!;
	assert(bytes_equal(patched, &PATCH_COUNT));

	byml::Dict* tree = byml::load_dict(tmem, &ZIG_TEST_TREE)!!;
	byml::Value tree_value = byml::dict_value(tree);
	char[] big = byml::dump(tmem, &tree_value, 7, true)!!;
	assert(bytes_equal(byml::patch_root_u32(tmem, big, "Count", 0xA1B2C3D4)!!, &PATCH_COUNT_BE));
	assert(byml::load_dict(tmem, &PATCH_COUNT_BE)!!.get_int("Count")!! == 0xA1B2C3D4);

	// a bool, a missing key, a root that isn't a dictionary
	assert(@catch(byml::patch_root_u32(tmem, &ZIG_TEST_TREE, "Flag", 1)) == bytes::INVALID_DATA);
	assert(@catch(byml::patch_root_u32(tmem, &ZIG_TEST_TREE, "Nope", 1)) == bytes::INVALID_DATA);
	assert(@catch(byml::patch_root_u32(tmem, &ARRAY_ROOT, "Id", 1)) == bytes::INVALID_DATA);
	assert(@catch(byml::patch_root_u32(tmem, x"5942", "Id", 1)) == bytes::INVALID_DATA);
}

// ---------------------------------------------------------------------------------------------------------------------
// Reading malformed files

fn void malformed_files_are_invalid_data() @test => @pool()
{
	// too short, unknown magic
	assert(@catch(byml::load(tmem, x"594207000000000000000000000000")) == bytes::INVALID_DATA);
	assert(@catch(byml::load(tmem, x"58590700000000000000000000000000")) == bytes::INVALID_DATA);
	// an array whose only item points back at the array itself: stopped by the depth limit
	assert(@catch(byml::load(tmem, x"59420700000000000000000010000000c0010000c000000010000000")) == bytes::INVALID_DATA);
	// key index past the key table (no key table at all)
	assert(@catch(byml::load(tmem, x"59420700000000000000000010000000c1010000000000d101000000")) == bytes::INVALID_DATA);
	// string index past the string table, and an unknown type 0xA2, in an array
	assert(@catch(byml::load(tmem, x"59420700000000000000000010000000c0010000a000000000000000")) == bytes::INVALID_DATA);
	assert(@catch(byml::load(tmem, x"59420700000000000000000010000000c0010000a200000000000000")) == bytes::INVALID_DATA);
	// root offset past the end
	assert(@catch(byml::load(tmem, x"59420700000000000000000040000000")) == bytes::INVALID_DATA);
	// the same array, readable: one null
	byml::Document one_null = byml::load(tmem, x"59420700000000000000000010000000c0010000ff00000000000000")!!;
	assert(one_null.root.array.len() == 1 && one_null.root.array.items[0].kind == NULL);
}

// ---------------------------------------------------------------------------------------------------------------------
// Values and containers

fn void numbers_read_across_types() @test
{
	assert(byml::bool_value(true).as_int()!! == 1);
	assert(byml::uint64_value(0xFFFFFFFFFFFFFFFF).as_int()!! == (int128)0xFFFFFFFFFFFFFFFF);
	assert(byml::int64_value(-5).as_int()!! == -5);
	assert(@catch(byml::float_value(1).as_int()) == TYPE_MISMATCH);
	assert(@catch(byml::string_value("1").as_float()) == TYPE_MISMATCH);
	// Zig's @floatFromInt, bit for bit
	assert(bitcast(byml::uint64_value(0xFFFFFFFFFFFFFFFF).as_float()!!, ulong) == 0x43f0000000000000);
	assert(bitcast(byml::int64_value(-0x8000_0000_0000_0000).as_float()!!, ulong) == 0xc3e0000000000000);
	assert(bitcast(byml::uint64_value(0x8000000000000401).as_float()!!, ulong) == 0x43e0000000000001);
	assert(byml::float_value(1.5).as_float()!! == 1.5);
	assert(byml::string_value("x").as_string()!! == "x");
	assert(@catch(byml::NULL_VALUE.as_dict()) == TYPE_MISMATCH);
	assert(@catch(byml::NULL_VALUE.as_array()) == TYPE_MISMATCH);
}

fn void same_int_type_keeps_the_kind_and_truncates() @test
{
	byml::Value as_uint = byml::uint_value(0).same_int_type(-1);
	assert(as_uint.kind == UINT && as_uint.uint32 == 4294967295);
	byml::Value as_int = byml::int_value(0).same_int_type(0x1_0000_0005);
	assert(as_int.kind == INT && as_int.int32 == 5);
	byml::Value as_uint64 = byml::uint64_value(0).same_int_type(-2);
	assert(as_uint64.kind == UINT64 && as_uint64.uint64 == 18446744073709551614);
	byml::Value as_int64 = byml::int64_value(0).same_int_type(-2);
	assert(as_int64.kind == INT64 && as_int64.int64 == -2);
	byml::Value as_bool = byml::bool_value(false).same_int_type(256);
	assert(as_bool.kind == BOOL && as_bool.boolean);
	assert(byml::float_value(0).same_int_type(7).kind == INT); // anything else becomes an int
}

fn void truthiness_like_python() @test => @pool()
{
	assert(!byml::bool_value(false).is_truthy() && byml::bool_value(true).is_truthy());
	assert(!byml::string_value("").is_truthy() && byml::string_value("a").is_truthy());
	assert(!byml::binary_value({}).is_truthy() && byml::binary_value(x"00").is_truthy());
	assert(!byml::NULL_VALUE.is_truthy());
	assert(!byml::int_value(0).is_truthy() && byml::uint64_value(1).is_truthy());
	assert(!byml::float_value(-0.0).is_truthy() && byml::double_value(0.5).is_truthy());
	byml::Array* array = byml::array_create(tmem);
	assert(!byml::array_value(array).is_truthy());
	array.append(byml::NULL_VALUE);
	assert(byml::array_value(array).is_truthy());
	byml::Dict* dict = byml::dict_create(tmem);
	assert(!byml::dict_value(dict).is_truthy());
	dict.put("k", byml::NULL_VALUE);
	assert(byml::dict_value(dict).is_truthy());
}

fn void loose_and_exact_equality() @test => @pool()
{
	// numbers by value across types
	assert(byml::int_value(1).loose_equals(byml::double_value(1.0)));
	assert(byml::bool_value(true).loose_equals(byml::uint64_value(1)));
	assert(byml::float_value(0.5).loose_equals(byml::double_value(0.5)));
	assert(!byml::int_value(1).loose_equals(byml::string_value("1")));
	assert(!byml::int_value(1).exact_equals(byml::uint_value(1)));
	// floats: by value loosely, by bits exactly
	assert(byml::float_value(0.0).loose_equals(byml::float_value(-0.0)));
	assert(!byml::float_value(0.0).exact_equals(byml::float_value(-0.0)));
	// strings and binary by content, not by where they are
	String text = "Hookshot".copy(tmem);
	assert(byml::string_value(text).exact_equals(byml::string_value("Hookshot")));
	char[] binary_copy = alloc::clone_slice(tmem, x"0102");
	assert(byml::binary_value(x"0102").loose_equals(byml::binary_value(binary_copy)));
	assert(byml::binary_value(x"0102").exact_equals(byml::binary_value(binary_copy)));
	assert(!byml::binary_value(x"41").loose_equals(byml::string_value("A")));
	assert(byml::NULL_VALUE.loose_equals(byml::NULL_VALUE) && !byml::NULL_VALUE.loose_equals(byml::int_value(0)));

	// dictionaries in any order; arrays in order
	byml::Dict* first = byml::dict_create(tmem);
	first.put("a", byml::int_value(1));
	first.put("b", byml::string_value("x"));
	byml::Dict* second = byml::dict_create(tmem);
	second.put("b", byml::string_value("x"));
	second.put("a", byml::uint_value(1));
	assert(byml::dict_value(first).loose_equals(byml::dict_value(second)));
	assert(!byml::dict_value(first).exact_equals(byml::dict_value(second)));
	second.put("a", byml::int_value(1));
	assert(byml::dict_value(first).exact_equals(byml::dict_value(second)));
	second.put("c", byml::NULL_VALUE);
	assert(!byml::dict_value(first).loose_equals(byml::dict_value(second)));

	byml::Array* forward = byml::array_create(tmem);
	forward.append(byml::int_value(1));
	forward.append(byml::int_value(2));
	byml::Array* backward = byml::array_create(tmem);
	backward.append(byml::int_value(2));
	backward.append(byml::int_value(1));
	assert(!byml::array_value(forward).loose_equals(byml::array_value(backward)));
	assert(byml::array_value(forward).exact_equals(byml::array_value(forward).clone(tmem)));
}

fn void dictionary_editing() @test => @pool()
{
	byml::Dict* dict = byml::dict_create(tmem);
	dict.put("a", byml::int_value(1));
	dict.put("b", byml::int_value(2));
	dict.put("c", byml::int_value(3));
	dict.put("a", byml::int_value(10)); // in place
	assert(dict.entries.len() == 3 && dict.entries[0].key == "a" && dict.get_int("a")!! == 10);
	assert(dict.remove("b") && !dict.remove("b"));
	assert(dict.entries.len() == 2 && dict.entries[1].key == "c");
	assert(dict.contains("c") && !dict.contains("b"));
	assert(@catch(dict.get("b")) == NOT_FOUND);
	assert(@catch(dict.get_string("a")) == TYPE_MISMATCH);

	// changed through a pointer: changed in the tree
	byml::Value* slot = dict.get_ref("c")!!;
	*slot = slot.same_int_type(30);
	assert(dict.get_int("c")!! == 30);

	// ensure_dict / ensure_array: made once, kept after; a value of another type is replaced (Python's setdefault)
	byml::Dict* dynamic = dict.ensure_dict("Dynamic");
	dynamic.put("Speed", byml::float_value(2));
	assert(dict.ensure_dict("Dynamic") == dynamic && dict.get_dict("Dynamic")!!.get("Speed")!!.float32 == 2);
	byml::Array* replaced = dict.ensure_array("a");
	assert(dict.get_array("a")!! == replaced && replaced.len() == 0 && dict.entries.len() == 3);

	// a clone is independent of the original
	byml::Value copy = byml::dict_value(dict).clone(tmem);
	copy.dict.get_dict("Dynamic")!!.put("Speed", byml::float_value(3));
	assert(dynamic.get("Speed")!!.float32 == 2);
}

// ---------------------------------------------------------------------------------------------------------------------
// Real game files (skipped when the romfs isn't on this machine)

const String ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

struct RealFileExpectation @local
{
	String path;
	<* the Zig write of the unchanged tree is byte-identical to the file *>
	bool writes_back_identically;
	String little_endian_sha256;
	String big_endian_sha256;
	<* the Zig write of `edit_like_the_comparison_program` *>
	String edited_sha256;
	<* `patch_root_u32(first key, 0xDEADBEEF)`: its SHA-256, "" for INVALID_DATA, "-" when the root has no entries *>
	String patched_sha256;
}

const RealFileExpectation[] REAL_FILES = {
	{ "AISchedule/EachFrame/EachFrameBase.game__aischedule__EachFrame.bgyml", true,
	  "772db48fa359cb08355688946e8d0eb21fee33b280342360deb3edc6b94e0552", "216b85cd3c0209a70e3555040b4aca55c9fd684ec954bc93c0343fe90cd83cd4",
	  "6765d51d64d51e96a7b59dd6064120d47054d11418ec9677fc5baf45faa78f44", "-" },
	{ "AISchedule/OnStepStart/OnStepStartBase.game__aischedule__OnStepStart.bgyml", true,
	  "f19609f2f2dff22163823c3bbe54ba4b29ff63a8b65964e5d294eafbf6bd54bc", "fd788821604d22ecb1af43654bb2dda7e8f231d9427f97a96c3369a54a5d95c5",
	  "8d9bee359d49d9b5ca2cef3b7b3c1af22bc9b4e33a3ee413b6189d64f8c81e32", "" },
	{ "System/GameGraphics/LocationalLightScenePlacement/ZoraFountain_Adult.game__gfx__LocationalLightScenePlacement.bgyml", true,
	  "210dd59ab82ed94de7aebcbe6cfeade65e064977f05798759d54a533684bf901", "6d3834348c5fe37c7b2ecbbf2bd99d0103bc63cbc2a0dfc95d9e7031e48f18ee",
	  "e3d971cc8cd34520b25bd015a7420a270ac0fa554af563c596839551e4564161", "6ec25853406d5277a3f9fe6e3fa76cdf019c2d45036ccbcc57d3f3bc7d36be3b" },
	{ "ActorSystem/ActorSystemSetting/GameActorDefault.engine__actor__ActorSystemSetting.bgyml", true,
	  "5f58bc67ff7bcce134123d5fbad9f2acf881d3f5ef5e545ba5fa32e74b332e90", "f96bb2e9cd2ab6523bc2c83b09d2c76d5e6efc9b1ca36def95628084730628e5",
	  "91f4bcb94e83d0e2990b791d97b0d3dc4186e4a5031280e35f51ba727da18e4a", "41477b8fc5956dfef45df48893e64fe732349d11df8356e154d7da52ed85a1e6" },
	{ "Component/AIScheduleParam/Animal_Frog_Yellow.game__component__AIScheduleParam.bgyml", false,
	  "aa3a16ba73a34ccad27bbe55a1786a21a9483e5e40891957470dba036af3ee2d", "f815d9ada4035e2f936138a387361d5be280ecd26fc90377d41602e7251788a4",
	  "67775ccbe6a64707e9fe64e28b54e04520d0b1f20fb4b1d0db7f7d14a73946c0", "" },
	{ "gsys/EnvObjSetMgrParam/UI.gsys__EnvObjSetMgrParam.bgyml", false,
	  "d1937a7b03c1e5f9ab268e852b00f15a41fbfa1aa81fa503481d051f6bcfd02e", "bf8505e218ba63de00bf1dada9aeb80874856efbbc33772cd1eb524aaa44aea3",
	  "17208da7e9559a10afab93c3af29b2b1174ee876915c8c17b2b7eea0f3b86417", "" },
	// has uint64 values
	{ "System/GameGraphics/LocationalLightRigGroupSetting/Demo.game__gfx__LocationalLightRigGroupSetting.bgyml", false,
	  "355c21183226e78131c9362e1f781f4bd2285efb95c6bf908a213842925a1eef", "5757e77f3c7e5b86c758209cc83358e1ac064a2b664e27e7b6e5ddf5ed605209",
	  "82e7b7c4d4554226c333276f8d0d00a9ef8757dc261fd7f448f7d9cea4bfb3bb", "" },
	// the largest .bgyml in the romfs (48 KB)
	{ "Game/UI/StaffRoll/StaffRollSetTable/StaffRoll.game__ui__StaffRollSetTable.bgyml", false,
	  "e47fbc26d6dc67ef135a14206415fa22eebd615c7ac0f3be7dc05bad6c2c3b99", "1e5c09e02fc992cab39189040b290f32e54f2404461cf1d835006d4cf5466eb1",
	  "807ae66f3c32dca631554bb7c0ba7542927d6c44ef8dfd0a34a17a14902aa850", "" },
};

<* The edits the Zig comparison program made: new keys, a list of new values, a shared sub-tree, one key removed. *>
fn byml::Value edit_like_the_comparison_program(Allocator allocator, byml::Value root) @local
{
	byml::Value copy = root.clone(allocator);
	switch (copy.kind)
	{
		case DICT:
			byml::Dict* dict = copy.dict;
			dict.put("ZZ_Goggles", byml::int64_value(-5));
			dict.put("AA_Goggles", byml::double_value(2.5));
			byml::Array* list = dict.ensure_array("MM_List");
			list.append(byml::uint64_value(7));
			list.append(byml::int64_value(7));
			list.append(byml::string_value("Goggles"));
			list.append(byml::binary_value(x"010203"));
			foreach (entry : dict.entries)
			{
				if ((entry.value.kind == DICT || entry.value.kind == ARRAY) && entry.key != "MM_List")
				{
					list.append(entry.value.clone(allocator));
					list.append(entry.value);
					break;
				}
			}
			if (dict.entries.len() > 3) dict.remove(dict.entries[1].key);
		case ARRAY:
			byml::Array* list = copy.array;
			list.append(byml::double_value(-0.0));
			list.append(byml::NULL_VALUE);
			if (list.items.len() > 0) list.append(list.items[0].clone(allocator));
		default:
			break;
	}
	return copy;
}

fn bool romfs_is_here() @local
{
	if (file::is_dir(ROMFS)) return true;
	io::printn("[byml_test] romfs not found: skipping the real-file checks");
	return false;
}

fn void real_files_match_zig() @test
{
	if (!romfs_is_here()) return;
	foreach (expected : REAL_FILES)
	{
		@pool()
		{
			char[] data = file::load(tmem, string::tformat("%s/%s", ROMFS, expected.path))!!;
			byml::Document document = byml::load(tmem, data)!!;
			char[] little = byml::dump(tmem, &document.root, document.version, false)!!;
			assert(bytes_equal(little, data) == expected.writes_back_identically, "%s", expected.path);
			assert(sha256_hex_is(little, expected.little_endian_sha256), "%s", expected.path);
			char[] big = byml::dump(tmem, &document.root, document.version, true)!!;
			assert(sha256_hex_is(big, expected.big_endian_sha256), "%s", expected.path);
			byml::Document big_read = byml::load(tmem, big)!!;
			assert(big_read.root.exact_equals(document.root), "%s", expected.path);
			assert(bytes_equal(byml::dump(tmem, &big_read.root, big_read.version, false)!!, little), "%s", expected.path);

			byml::Value edited = edit_like_the_comparison_program(tmem, document.root);
			assert(sha256_hex_is(byml::dump_default(tmem, edited)!!, expected.edited_sha256), "%s", expected.path);
			// the edit left the read tree alone
			assert(bytes_equal(byml::dump(tmem, &document.root, document.version, false)!!, little), "%s", expected.path);

			if (expected.patched_sha256 == "-")
			{
				assert(document.root.kind != DICT || document.root.dict.entries.len() == 0, "%s", expected.path);
				continue;
			}
			String first_key = document.root.dict.entries[0].key;
			char[]? patched = byml::patch_root_u32(tmem, data, first_key, 0xDEADBEEF);
			if (expected.patched_sha256.len == 0)
			{
				assert(@catch(patched) == bytes::INVALID_DATA, "%s", expected.path);
			}
			else
			{
				assert(sha256_hex_is(patched!!, expected.patched_sha256), "%s", expected.path);
			}
		};
	}
	@pool()
	{
		// one of the 13 files the reader rejects (Zig too)
		char[] rejected = file::load(tmem, ROMFS.tconcat("/BSA/BrainVerbAttributesSetting/Quadruped.game__bsa__BrainVerbAttributesSetting.bgyml"))!!;
		assert(@catch(byml::load(tmem, rejected)) == bytes::INVALID_DATA);
	};
}

<* Every plain .bgyml in the romfs: the counts the Zig reference gave (4617 files, 13 rejected, 3625 written back
   byte-identical), and each readable file survives a big-endian write and re-read. *>
fn void every_romfs_bgyml_reads_as_in_zig() @test
{
	if (!romfs_is_here()) return;
	sz file_count;
	sz rejected_count;
	sz identical_count;
	@pool()
	{
		PathList files = path::ls(tmem, path::tnew(ROMFS)!!, no_dirs: true, recursive: true)!!;
		foreach (relative : files)
		{
			String relative_text = (String)relative;
			if (!relative_text.ends_with(".bgyml")) continue;
			file_count++;
			@pool()
			{
				char[] data = file::load(tmem, string::tformat("%s/%s", ROMFS, relative_text))!!;
				byml::Document? document = byml::load(tmem, data);
				if (catch failure = document)
				{
					assert(failure == bytes::INVALID_DATA);
					rejected_count++;
					continue;
				}
				byml::Value* root = document.has_root ? &document.root : null;
				char[] little = byml::dump(tmem, root, document.version, false)!!;
				if (bytes_equal(little, data)) identical_count++;
				byml::Document big_read = byml::load(tmem, byml::dump(tmem, root, document.version, true)!!)!!;
				assert(big_read.root.exact_equals(document.root), "%s", relative_text);
			};
		}
	};
	assert(file_count == 4617, "%d .bgyml files", file_count);
	assert(rejected_count == 13, "%d rejected", rejected_count);
	assert(identical_count == 3625, "%d identical", identical_count);
}
