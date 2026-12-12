// Tests for goggles::formats::ainb (src/formats/ainb.c3).
//
// The Zig module has no tests of its own. Every expected value here was printed by a throwaway Zig program built from
// the frozen src/formats/ainb.zig (release 0.8.9): the synthetic file's results byte for byte, the generator's real
// calls on the game's files by count, offsets and SHA-256, and a sweep of every .ainb in the romfs by the SHA-256 of
// its report.
//
// Tests that read the game's romfs (GAME_ROMFS) return early when it is missing, so the suite runs on any computer.
module goggles::tests::formats::ainb;
import goggles::formats::ainb;
import goggles::formats::sarc;
import goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

// A small logic file: header (string pool at 0xC4), five 16-byte input entries from 0x74, then the pool
// "Flag\0Value\0OldFlag\0".
//   0x74  Value          unlinked, flags 0x01800000, 12  -> a hit (value at 0x80)
//   0x84  Value|top bit  unlinked, flags 0x00800000, 12  -> a hit (the name offset's top bit is ignored)
//   0x94  Value          linked (3),                12  -> not a constant
//   0xA4  Flag           unlinked, 11 (= "OldFlag")     -> the string constant re-pointed
//   0xB4  Value          unlinked, 12                   -> never read: the scan stops 16 bytes before the pool
const char[*] SYNTHETIC_LOGIC = x"000000000000000000000000000000000000000000000000000000000000000000000000c40000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000005000000ffff0000000080010c00000005000080ffff0000000080000c0000000500000003000000000080010c00000000000000ffff0000000080010b00000005000000ffff0000000080010c000000466c61670056616c7565004f6c64466c616700";

// SYNTHETIC_LOGIC after repoint_string_constant("Flag", "OldFlag", "New"): "New\0" appended, the input at 0xA4 now
// points at pool offset 0x13.
const char[*] SYNTHETIC_REPOINTED = x"000000000000000000000000000000000000000000000000000000000000000000000000c40000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000005000000ffff0000000080010c00000005000080ffff0000000080000c0000000500000003000000000080010c00000000000000ffff0000000080011300000005000000ffff0000000080010c000000466c61670056616c7565004f6c64466c6167004e657700";

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

<* The romfs file at `relative_path`, or an empty slice (ptr null) when the romfs or the file is missing. *>
fn char[] read_romfs_file(String relative_path) @local
{
	@pool()
	{
		String path = GAME_ROMFS.tconcat(relative_path);
		if (!fs::exists(path)) return {};
		return fs::read_all(mem, path)!!;
	};
}

fn bool offsets_are(char[] data, String param_name, int value, sz[] expected) @local
{
	sz[] offsets = ainb::find_constant_int_input_offsets(mem, data, param_name, value)!!;
	defer alloc::free(mem, offsets);
	return mem::equals(offsets, expected);
}

// ---------------------------------------------------------------------------------------------------- synthetic

fn void constant_int_inputs_are_found_as_in_zig() @test
{
	char[] logic = SYNTHETIC_LOGIC[..];
	assert(offsets_are(logic, "Value", 12, { 0x80, 0x90 }));
	assert(offsets_are(logic, "Flag", 11, { 0xB0 }));
	assert(offsets_are(logic, "Missing", 12, {}));
	assert(offsets_are(logic, "Value", 0, {}));
	assert(offsets_are(logic, "Flag", 12, {}));
	assert(offsets_are(logic, "", 12, {}));    // the first zero byte in the pool: offset 4, no input named that
	assert(offsets_are(logic, "lag", 11, {})); // "lag\0" is found inside "Flag": offset 1, no input named that

	// A pool offset under 16 finds nothing; one past the end finds no name, so nothing (not a fault), as in Zig.
	char[SYNTHETIC_LOGIC.len] small_pool = SYNTHETIC_LOGIC;
	bytes::put_u32(&small_pool, 0x24, 8);
	assert(offsets_are(&small_pool, "Value", 12, {}));
	char[SYNTHETIC_LOGIC.len] far_pool = SYNTHETIC_LOGIC;
	bytes::put_u32(&far_pool, 0x24, 0x200);
	assert(offsets_are(&far_pool, "Value", 12, {}));

	assert(@catch(ainb::find_constant_int_input_offsets(mem, "short", "Value", 1)) == bytes::INVALID_DATA);
	assert(@catch(ainb::find_constant_int_input_offsets(mem, logic[:0x27], "Value", 12)) == bytes::INVALID_DATA);
}

fn void string_constants_are_repointed_as_in_zig() @test
{
	char[] logic = SYNTHETIC_LOGIC[..];
	ainb::Repointed repointed = ainb::repoint_string_constant(mem, logic, "Flag", "OldFlag", "New")!!;
	defer alloc::free(mem, repointed.data);
	assert(repointed.count == 1);
	assert(mem::equals(repointed.data, SYNTHETIC_REPOINTED[..]));

	// "Flag" is a whole pool string, but no "Value" input holds its offset (0): the bytes come back copied.
	ainb::Repointed no_input = ainb::repoint_string_constant(mem, logic, "Value", "Flag", "New")!!;
	defer alloc::free(mem, no_input.data);
	assert(no_input.count == 0 && mem::equals(no_input.data, logic) && no_input.data.ptr != logic.ptr);

	// "lag" is only part of "Flag" and "OldFlag", never a whole string.
	ainb::Repointed partial = ainb::repoint_string_constant(mem, logic, "Flag", "lag", "New")!!;
	defer alloc::free(mem, partial.data);
	assert(partial.count == 0 && mem::equals(partial.data, logic));

	// A file whose pool doesn't end with a zero is left as it is.
	ainb::Repointed unterminated = ainb::repoint_string_constant(mem, logic[:^1], "Flag", "OldFlag", "New")!!;
	defer alloc::free(mem, unterminated.data);
	assert(unterminated.count == 0 && unterminated.data.len == 214);

	assert(@catch(ainb::repoint_string_constant(mem, logic[:0x27], "Flag", "OldFlag", "New")) == bytes::INVALID_DATA);
}

// ---------------------------------------------------------------------------------------------- the game's files

fn void the_generators_constant_reads_match_zig() @test
{
	char[] status = read_romfs_file("Sequence/SetPouchAndStatusForGameStart.module.ainb");
	if (!status.ptr) return;
	defer alloc::free(mem, status.ptr);
	assert(status.len == 5916);
	assert(sha256_hex_is(status, "63ddeaa34e4839eceea2509e20b27b6f3c19f15cd72daf308c799bdfdb6e87b0"));
	assert(offsets_are(status, "Value", 12, { 0x11c8, 0x11e8 })); // Start With One Heart: Life and MaxLife

	char[] cuccos = read_romfs_file("Logic/MiniGame_CatchCucco_c69b.logic.module.ainb");
	if (!cuccos.ptr) return;
	defer alloc::free(mem, cuccos.ptr);
	assert(cuccos.len == 26830);
	assert(offsets_are(cuccos, "Int_A", 7, { 0x4bd8 }));
}

struct RepointCase @local
{
	String relative_path;
	String param_name;
	String old_text;
	String new_text;
	sz input_length;
	sz count;
	sz output_length;
	String output_sha256;
}

fn void the_generators_repoints_match_zig() @test
{
	RepointCase[] cases = {
		{ "Sequence/AfterLoadSaveData.module.ainb", "GameDataFullName", "Sequence_IsRequestBootEventShieldHylianNaviHint",
		  "GogglesOfTruth_Hardcore_SaveIsDead", 13151, 2, 13186, "7ea8d0d4a7a6bef1c64fa0c1f40c9de102f6aa29bf7a73dcea9000081cbedf54" },
		{ "Logic/Market_Adult_Prefab_89da.logic.module.ainb", "GameDataNameBoolExp", "SageOfForest_IsCompleted_Exp",
		  "AllSage_IsAfter_Ready_Exp", 1919, 1, 1945, "8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99" },
		{ "Logic/SacredForestMeadow_Child_Prefab_3265.logic.module.ainb", "GameDataNameBoolExp", "DoorOfTime_IsAfter_Step01_Exp",
		  "RandoOcarinaOwned", 5923, 1, 5941, "d93c76c8706f7a5a139cfcb8212d9637124388dfa049df0c24939329fd8ebe9d" },
		{ "Logic/SacredForestMeadow_Child_Prefab_bbc3.logic.module.ainb", "GameDataNameBoolExp", "DoorOfTime_IsAfter_Step01_Exp",
		  "RandoOcarinaOwned", 3779, 1, 3797, "6a7ac8acb7b2f539e8ec687ad1c64a7e61c4df1fa08f69272601a603989cf569" },
		{ "Logic/KokiriForest_Child_Level_All_02_ddcd.logic.module.ainb", "EventName", "Dm_Kokiri_0150",
		  "Dm_Kokiri_0045", 3933, 1, 3948, "16c578fccc52e48c92c4bbbf0b5ed9aa1b628da7c5c7319e5bcd54c241871f67" },
		{ "Sequence/FormalSequence.root.ainb", "FirstBancParam", "Work/Banc/GameBancParam/KokiriForest_Child.game__banc__GameBancParam.gyml",
		  "Work/Banc/GameBancParam/Market_Adult.game__banc__GameBancParam.gyml", 7383, 1, 7451,
		  "a84e92d3f208cccfa16a3100b1e08d07292242ad6e85c5a923471bead88a1c08" },
		// nothing to change: the same bytes, copied
		{ "Sequence/AfterLoadSaveData.module.ainb", "GameDataFullName", "NoSuchFlagAnywhere", "X", 13151, 0, 13151,
		  "44d2ec34c3f457911da64b2a1cbe898c9a2e6aed47ade3cae82638c4915e1fc3" },
	};
	foreach (test_case : cases)
	{
		char[] original = read_romfs_file(test_case.relative_path);
		if (!original.ptr) return;
		defer alloc::free(mem, original.ptr);
		assert(original.len == test_case.input_length, "%s", test_case.relative_path);
		ainb::Repointed repointed = ainb::repoint_string_constant(mem, original, test_case.param_name, test_case.old_text, test_case.new_text)!!;
		defer alloc::free(mem, repointed.data);
		assert(repointed.count == test_case.count, "%s", test_case.relative_path);
		assert(repointed.data.len == test_case.output_length, "%s", test_case.relative_path);
		assert(sha256_hex_is(repointed.data, test_case.output_sha256), "%s", test_case.relative_path);
	}
}

<* The big-chest clone's AI (pickups): Obj_TBox_A_06's AI, inside its zstd-compressed actor pack. *>
fn void the_chest_ai_in_its_actor_pack_repoints_as_in_zig() @test
{
	char[] zsdic_pack = read_romfs_file("Pack/ZsDic.pack.zs");
	if (!zsdic_pack.ptr) return;
	defer alloc::free(mem, zsdic_pack.ptr);
	char[] actor_pack = read_romfs_file("Pack/Actor/Obj_TBox_A_06.pack.zs");
	if (!actor_pack.ptr) return;
	defer alloc::free(mem, actor_pack.ptr);
	zstd::Context context;
	context.init(mem, zsdic_pack)!!;
	defer context.free();
	zstd::Decompressed archive = context.decompress(mem, actor_pack)!!;
	defer alloc::free(mem, archive.data.ptr);

	sarc::Entry ai_entry;
	assert(sarc::find_file(mem, archive.data, "AI/Obj_TBox_A_06.root.ainb", &ai_entry)!!);
	assert(ai_entry.data.len == 32549);
	assert(sha256_hex_is(ai_entry.data, "65e88d8c91b586d4f5f9de51c56af9349695f291f2940ad7f9444eb48070f45c"));
	ainb::Repointed repointed = ainb::repoint_string_constant(mem, ai_entry.data, "RigidBodyName", "Sensor", "EnemyCheck")!!;
	defer alloc::free(mem, repointed.data);
	assert(repointed.count == 1 && repointed.data.len == 32560);
	assert(sha256_hex_is(repointed.data, "e1e359fc478c99e4b2775e07f806db8c95ecc8ff8f723c06d1bc35f5db02adcc"));
}

// ---------------------------------------------------------------------------------------------------- the sweep

<* The zero-terminated string at `offset`, or false when it starts past the end or has no zero. *>
fn bool zero_terminated_text_at(char[] data, sz offset, char[]* text) @local
{
	if (offset >= data.len) return false;
	for (sz end = offset; end < data.len; end++)
	{
		if (data[end] == 0)
		{
			*text = data[offset..end - 1];
			return true;
		}
	}
	return false;
}

struct ConstantInput @local
{
	uint name_offset;
	int value;
}

<*
 One report line, as the Zig harness wrote it: the file's first 6 distinct constant inputs (name offset, value), each
 with find_constant_int_input_offsets on its name and value, and repoint_string_constant of its value (when it is a
 non-empty pool string) to "GogglesOfTruth_Test": count, length and the first 16 hex digits of the SHA-256.
*>
fn void report_file(DString* report, String relative_path, char[] data) @local
{
	report.append(relative_path);
	report.append(":");
	uint? pool_or_fault = bytes::u32_at(data, 0x24);
	if (catch pool_or_fault)
	{
		report.append(" E\n");
		return;
	}
	sz pool = pool_or_fault;
	ConstantInput[6] inputs;
	sz input_count = 0;
	for (sz offset = 0x74; offset + 16 <= pool && offset + 16 <= data.len && input_count < inputs.len; offset += 4)
	{
		uint name = bytes::u32_at(data, offset)!!;
		uint link = bytes::u32_at(data, offset + 4)!!;
		uint flags = bytes::u32_at(data, offset + 8)!!;
		int value = bytes::i32_at(data, offset + 12)!!;
		if (link != 0xFFFF || (flags != 0x01800000 && flags != 0x00800000)) continue;
		ConstantInput input = { .name_offset = name & 0x7FFFFFFF, .value = value };
		bool seen = false;
		foreach (earlier : inputs[:input_count]) if (earlier.name_offset == input.name_offset && earlier.value == input.value) seen = true;
		if (!seen) inputs[input_count++] = input;
	}
	foreach (input : inputs[:input_count])
	{
		char[] param_name;
		if (!zero_terminated_text_at(data, pool + input.name_offset, &param_name))
		{
			report.append(" s");
			continue;
		}
		report.appendf(" %d,%d=", input.name_offset, input.value);
		sz[]? offsets = ainb::find_constant_int_input_offsets(mem, data, param_name, input.value);
		if (catch offsets)
		{
			report.append("F");
		}
		else
		{
			foreach (offset : offsets) report.appendf("%x.", offset);
			alloc::free(mem, offsets);
		}
		if (input.value < 0) continue;
		char[] old_text;
		if (!zero_terminated_text_at(data, pool + (sz)input.value, &old_text) || old_text.len == 0) continue;
		ainb::Repointed? repointed = ainb::repoint_string_constant(mem, data, param_name, old_text, "GogglesOfTruth_Test");
		if (catch repointed)
		{
			report.append("/F");
			continue;
		}
		char[64] digest_hex = hash::hex_lower(hash::sha256_digest(repointed.data));
		report.appendf("/r%d,%d,%s", repointed.count, repointed.data.len, (String)digest_hex[:16]);
		alloc::free(mem, repointed.data);
	}
	report.append("\n");
}

<* Every .ainb directly in the romfs' AI/, Logic/ and Sequence/ (1942 files), in byte order of their paths. *>
fn void every_game_ainb_reads_and_repoints_as_in_zig() @test
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	DString report;
	report.init(mem);
	defer report.free();
	sz file_count = 0;
	foreach (folder : (String[]){ "AI", "Logic", "Sequence" })
	{
		@pool()
		{
			String folder_path = GAME_ROMFS.tconcat(folder);
			String[] names = fs::list_dir_sorted(mem, folder_path)!!;
			defer fs::free_names(mem, names);
			foreach (name : names)
			{
				if (!name.ends_with(".ainb")) continue;
				String relative_path = string::tformat("%s/%s", folder, name);
				String path = GAME_ROMFS.tconcat(relative_path);
				if (!fs::is_file(path)) continue;
				char[] data = fs::read_all(mem, path)!!;
				defer alloc::free(mem, data.ptr);
				report_file(&report, relative_path, data);
				file_count++;
			}
		};
	}
	assert(file_count == 1942, "%d files", file_count);
	assert(report.len() == 552961, "report of %d bytes", report.len());
	assert(sha256_hex_is(report.str_view(), "565735ea95b1ba3e02be840c408f086fe2f72bb095ff139475ce4e7e417b0420"));
}
