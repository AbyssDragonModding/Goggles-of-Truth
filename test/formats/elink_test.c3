// Tests for goggles::formats::elink (src/formats/elink.c3).
//
// The first two tests are the Zig module's own tests (with its test file builder ported). Every other expected value
// was printed by a throwaway Zig program built from the frozen src/formats/elink.zig (release 0.8.9): the synthetic
// file and its changed copy byte for byte, and for the game's real table its header fields, parameter indices, Navi's
// users, nearest direct values, a text dump of every user's calls (pinned by length and SHA-256) and a Navi tint like
// generator/navi_colors.zig does (pinned by length and SHA-256).
//
// The real-file test reads ELink2/elink2.Product.110.belnk.zs and Pack/ZsDic.pack.zs from the game's romfs (GAME_ROMFS)
// and returns early when either is missing, so the suite runs on any computer.
module goggles::tests::formats::elink;
import goggles::formats::elink;
import goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

// What Zig's buildTestElink makes (536 bytes).
const char[*] ZIG_TEST_ELINK = x"584c4e4b18020000240000000000000000000000000000000000000000000000280100000000000000000000000000000300000000000000000000000000000000000000000000000100000000000000000000000000000004020000000000005df477d80000000034010000000000009800000000000000040000000000000000000000000000000000000000000000000000000000000000000000000000001100000000000000000000000000000000000000000000001500000000000000000000000000000000000000000000001b000000000000000000000000000000000000000000000052756e74696d6541737365744e616d650052656400477265656e00426c7565000100000000000000000000010000000001000000000000000900000100000000000000000000003f0000803f000000000000000003000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000100000000000000000000000000000004566666563745f41004566666563745f42000000";

// Zig's test file after call 2 (Effect_B) gets Green = nearest(0.95) and Blue = nearest(0.1) and is repointed (556 bytes).
const char[*] ZIG_TEST_ELINK_CHANGED = x"584c4e4b2c020000240000000000000000000000000000000000000000000000280100000000000000000000000000000300000000000000000000000000000000000000000000000100000000000000000000000000000004020000000000005df477d80000000034010000000000009800000000000000040000000000000000000000000000000000000000000000000000000000000000000000000000001100000000000000000000000000000000000000000000001500000000000000000000000000000000000000000000001b000000000000000000000000000000000000000000000052756e74696d6541737365744e616d650052656400477265656e00426c7565000100000000000000000000010000000001000000000000000900000100000000000000000000003f0000803f000000000000000003000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000100100000000000000000000000000004566666563745f41004566666563745f420000000d00000000000000090000010200000000000000";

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

// Offsets and sizes of the Zig test builder (private constants of the module).
const sz USER_HEADER_LENGTH = 0x38;
const sz ASSET_CALL_LENGTH = 0x30;
const sz PARAM_DEFINE_HEADER_LENGTH = 0x18;
const sz PARAM_DEFINE_ENTRY_LENGTH = 24;

<*
 A tiny ELink file: one user ("Npc_Test") with a container and two effect calls, asset parameters
 RuntimeAssetName, Red, Green and Blue, direct values 0, 0.5 and 1, and names "Effect_A" and "Effect_B".
 (Zig: buildTestElink.) Free with alloc::free(allocator, file.ptr).
*>
fn char[] build_test_elink(Allocator allocator) @local
{
	bytes::Buffer file;
	file.init(allocator);
	file.append_zeros(0x60);
	// users: one CRC-32, then its position (filled in below)
	file.append_u32(hash::crc32_checksum("Npc_Test"));
	file.append_zeros(4 + 8);
	// parameter definitions: no user or trigger parameters, four asset parameters
	sz param_define_pos = file.len();
	String[4] param_names = { "RuntimeAssetName", "Red", "Green", "Blue" };
	file.append_zeros(PARAM_DEFINE_HEADER_LENGTH + PARAM_DEFINE_ENTRY_LENGTH * param_names.len);
	sz name_offset = 0;
	foreach (sz param_index, param_name : param_names)
	{
		file.put_u64(param_define_pos + PARAM_DEFINE_HEADER_LENGTH + PARAM_DEFINE_ENTRY_LENGTH * param_index, (ulong)name_offset);
		file.append(param_name);
		file.append_byte(0);
		name_offset += param_name.len + 1;
	}
	file.align_to(8);
	file.put_u32(param_define_pos, (uint)(file.len() - param_define_pos));
	file.put_u32(param_define_pos + 0x08, (uint)param_names.len);
	// two records: RuntimeAssetName = "Effect_A" (name offset 0) and = "Effect_B" (name offset 9)
	foreach (uint effect_name_offset : (uint[2]){ 0, 9 })
	{
		file.append_u64(1);
		file.append_u32((1u << 24) | effect_name_offset);
		file.append_zeros(4);
	}
	// direct values (no local properties: they start where the local property table does)
	file.put_u64(0x20, (ulong)file.len());
	file.put_u32(0x30, 3);
	foreach (float direct_value : (float[3]){ 0, 0.5f, 1 }) file.append_u32(bitcast(direct_value, uint));
	// the user: three calls (a container, Effect_A, Effect_B) after the sort order
	sz user_pos = file.len();
	file.put_u64(0x68, (ulong)user_pos);
	file.append_zeros(USER_HEADER_LENGTH + 2 * 3 + 2);
	file.put_u32(user_pos + 0x08, 3);
	sz calls_pos = file.len();
	file.append_zeros(ASSET_CALL_LENGTH * 3);
	file.put_u16(calls_pos + 0x0a, 1);
	file.put_u64(calls_pos + ASSET_CALL_LENGTH + 0x20, 0);
	file.put_u64(calls_pos + 2 * ASSET_CALL_LENGTH + 0x20, 16);
	// the name table
	file.put_u64(0x58, (ulong)file.len());
	file.append("Effect_A\x00Effect_B\x00");
	file.align_to(8);
	file.put_u32(0x48, 1);
	foreach (index, magic_byte : "XLNK") file.bytes()[index] = magic_byte;
	file.put_u32(0x08, 0x24);
	file.put_u32(0x04, (uint)file.len());
	return file.to_owned_slice();
}

// ---------------------------------------------------------------------------------------------------- Zig's tests

fn void an_effect_call_gets_a_new_record_with_red_green_and_blue_and_the_old_record_stays() @test
{
	char[] original = build_test_elink(mem);
	defer alloc::free(mem, original.ptr);
	elink::ElinkTable table = elink::parse(original)!!;
	usz user_pos = table.find_user("Npc_Test")!!;
	assert(@catch(table.find_user("Npc_Other")) == elink::NOT_FOUND);
	assert(table.asset_call_count(user_pos)!! == 3);
	char effect_param = table.asset_param_index("RuntimeAssetName")!!;
	char red_param = table.asset_param_index("Red")!!;
	char blue_param = table.asset_param_index("Blue")!!;
	assert(table.asset_call(user_pos, 0)!!.is_container);
	elink::AssetCall effect_b_call = table.asset_call(user_pos, 2)!!;
	elink::AssetParams params = table.read_asset_params(effect_b_call.param_start)!!;
	assert((String)table.name_of_value(params.value_words[effect_param])!! == "Effect_B");
	assert(table.nearest_direct_value(0.45f)!! == 1);
	params.set(red_param, elink::direct_value_word(table.nearest_direct_value(0.95f)!!));
	params.set(blue_param, elink::direct_value_word(table.nearest_direct_value(0.1f)!!));

	elink::ElinkWriter writer;
	writer.init(mem, &table);
	defer writer.free();
	writer.repoint_call(effect_b_call, &params)!!;
	char[] changed = writer.finish()!!;
	defer alloc::free(mem, changed.ptr);
	elink::ElinkTable changed_table = elink::parse(changed)!!;
	elink::AssetCall changed_call = changed_table.asset_call(user_pos, 2)!!;
	assert(changed_call.param_start != effect_b_call.param_start);
	elink::AssetParams changed_params = changed_table.read_asset_params(changed_call.param_start)!!;
	assert((String)changed_table.name_of_value(changed_params.value_words[effect_param])!! == "Effect_B");
	assert(changed_params.value_words[red_param] == elink::direct_value_word(2));
	assert(changed_params.value_words[blue_param] == elink::direct_value_word(0));
	assert(!changed_params.has(red_param + 1));
	// Effect_A's call and the old record are untouched
	elink::AssetParams effect_a_params = changed_table.read_asset_params(changed_table.asset_call(user_pos, 1)!!.param_start)!!;
	assert(effect_a_params.present_mask == 1);
	assert(changed_table.read_asset_params(effect_b_call.param_start)!!.present_mask == 1);
}

fn void a_file_that_isnt_an_elink_table_is_refused() @test
{
	char[0x80] not_an_elink_table;
	not_an_elink_table[..] = 'x';
	assert(@catch(elink::parse(&not_an_elink_table)) == bytes::INVALID_DATA);
}

// ------------------------------------------------------------------------------------------ parity with Zig

fn void the_test_file_and_its_changed_copy_match_zig_byte_for_byte() @test
{
	char[] original = build_test_elink(mem);
	defer alloc::free(mem, original.ptr);
	assert(original == ZIG_TEST_ELINK[..]);
	elink::ElinkTable table = elink::parse(original)!!;
	elink::AssetCall call = table.asset_call(table.find_user("Npc_Test")!!, 2)!!;
	elink::AssetParams params = table.read_asset_params(call.param_start)!!;
	params.set(2, elink::direct_value_word(table.nearest_direct_value(0.95f)!!));
	params.set(3, elink::direct_value_word(table.nearest_direct_value(0.1f)!!));
	elink::ElinkWriter writer;
	writer.init(mem, &table);
	defer writer.free();
	writer.repoint_call(call, &params)!!;
	char[] changed = writer.finish()!!;
	defer alloc::free(mem, changed.ptr);
	assert(changed == ZIG_TEST_ELINK_CHANGED[..]);
	// the writer is left empty
	assert(writer.out.len() == 0);
}

fn void bad_files_and_bad_calls_are_invalid_data() @test
{
	char[] original = build_test_elink(mem);
	defer alloc::free(mem, original.ptr);
	assert(@catch(elink::parse(original[:0x5f])) == bytes::INVALID_DATA);     // shorter than the header
	assert(@catch(elink::parse(original[:original.len - 8])) == bytes::INVALID_DATA); // data size isn't the length
	char[] edited = alloc::clone_slice(mem, original);
	defer alloc::free(mem, edited.ptr);
	bytes::put_u32(edited, 0x08, 0x25);
	assert(@catch(elink::parse(edited)) == bytes::INVALID_DATA);               // another version
	edited[..] = original[..];
	bytes::put_u32(edited, 0x30, 1000);
	assert(@catch(elink::parse(edited)) == bytes::INVALID_DATA);               // direct values past the end
	edited[..] = original[..];
	bytes::put_u64(edited, 0x58, ~(ulong)0);
	assert(@catch(elink::parse(edited)) == bytes::INVALID_DATA);               // name table past the end

	elink::ElinkTable table = elink::parse(original)!!;
	usz user_pos = table.find_user("Npc_Test")!!;
	assert(@catch(table.asset_call(user_pos, 3)) == bytes::INVALID_DATA);
	assert(@catch(table.asset_param_index("Alpha")) == elink::NOT_FOUND);
	assert(@catch(table.read_asset_params((ulong)1 << 40)) == bytes::INVALID_DATA);
	assert(@catch(table.read_asset_params((ulong)1 << 63)) == bytes::INVALID_DATA); // a position past sz::max
	assert(@catch(table.name_of_value(elink::direct_value_word(1))) == elink::NOT_FOUND);
	assert(@catch(table.name_of_value((1u << 24) | 0xffffff)) == bytes::INVALID_DATA);
	elink::ElinkWriter writer;
	writer.init(mem, &table);
	defer writer.free();
	elink::AssetParams params;
	assert(@catch(writer.repoint_call(table.asset_call(user_pos, 0)!!, &params)) == bytes::INVALID_DATA); // a container
	assert(writer.out.len() == original.len);
}

<* Zig's harness dump of every user's calls, line for line. *>
fn void dump_every_call(elink::ElinkTable* table, DString* dump, usz* calls_read) @local
{
	char effect_param = table.asset_param_index("RuntimeAssetName")!!;
	for (usz user_index = 0; user_index < table.user_count; user_index++)
	{
		usz user_pos = bytes::u64_at(table.data, (sz)(table.user_pos_table_pos + 8 * user_index))!!;
		usz call_count = table.asset_call_count(user_pos)!!;
		dump.appendf("u%d %d %d\n", user_index, user_pos, call_count);
		for (usz call_index = 0; call_index < call_count; call_index++)
		{
			elink::AssetCall? call = table.asset_call(user_pos, call_index);
			if (catch call)
			{
				dump.appendf(" c%d !\n", call_index);
				continue;
			}
			(*calls_read)++;
			dump.appendf(" c%d %d %s %d", call_index, call.entry_pos, call.is_container ? "true" : "false", call.param_start);
			if (!call.is_container)
			{
				elink::AssetParams? params = table.read_asset_params(call.param_start);
				if (catch params)
				{
					dump.append(" !");
				}
				else
				{
					dump.appendf(" %x", params.present_mask);
					for (char param_index = 0; param_index < 64; param_index++)
					{
						if (params.has(param_index)) dump.appendf(" %x", params.value_words[param_index]);
					}
					if (params.has(effect_param))
					{
						char[]? name = table.name_of_value(params.value_words[effect_param]);
						fault name_failure = @catch(name);
						if (name_failure)
						{
							dump.append(name_failure == elink::NOT_FOUND ? " -" : " ?");
						}
						else
						{
							dump.appendf(" %s", (String)name!!);
						}
					}
				}
			}
			dump.append("\n");
		}
	}
}

const String[13] USUAL_GLOW_EFFECTS = {
	"Npc_Navi_Wait_00", "Npc_Navi_Wait_01", "Npc_Navi_Trail_00", "Npc_Navi_Trail_01", "Npc_Navi_Talk_00",
	"Npc_Navi_Talk_01", "Npc_Navi_Attention_Gimmick_00", "Npc_Navi_LockOn_Gimmick_00", "Npc_Navi_LockOn_St_Gimmick_00",
	"Npc_Navi_LockOn_Ed_Gimmick_00", "Npc_Navi_FarGlow_Demo_00", "Npc_Navi_WeakSoftParticleGlow_Demo_00",
	"Npc_Navi_SlowGlow_Demo_00",
};
const String[6] ENEMY_GLOW_EFFECTS = {
	"Npc_Navi_Attention_Enemy_00", "Npc_Navi_Attention_Enemy_01", "Npc_Navi_LockOn_Enemy_00",
	"Npc_Navi_LockOn_Enemy_01", "Npc_Navi_LockOn_St_Enemy_00", "Npc_Navi_LockOn_Ed_Enemy_00",
};

fn bool is_one_of(String[] names, String name) @local
{
	foreach (candidate : names) if (candidate == name) return true;
	return false;
}

fn void the_games_table_reads_and_writes_as_in_zig() @test
{
	char[] zsdic_pack = read_romfs_file("Pack/ZsDic.pack.zs");
	if (!zsdic_pack.ptr) return;
	defer alloc::free(mem, zsdic_pack.ptr);
	char[] packed_table = read_romfs_file("ELink2/elink2.Product.110.belnk.zs");
	if (!packed_table.ptr) return;
	defer alloc::free(mem, packed_table.ptr);
	zstd::Context context;
	context.init(mem, zsdic_pack)!!;
	defer context.free();
	zstd::Decompressed unpacked = context.decompress(mem, packed_table)!!;
	defer alloc::free(mem, unpacked.data.ptr);
	char[] data = unpacked.data;
	assert(data.len == 2418776);

	elink::ElinkTable table = elink::parse(data)!!;
	assert(table.user_count == 1267 && table.user_pos_table_pos == 5168 && table.user_param_count == 4);
	assert(table.asset_param_count == 58 && table.asset_param_define_pos == 15424 && table.param_name_base == 17152);
	assert(table.asset_param_base == 17984 && table.direct_value_pos == 388660 && table.direct_value_count == 942);
	assert(table.name_table_pos == 2054208);

	assert(table.asset_param_index("RuntimeAssetName")!! == 1);
	assert(table.asset_param_index("Red")!! == 20);
	assert(table.asset_param_index("Green")!! == 21);
	assert(table.asset_param_index("Blue")!! == 22);
	assert(table.asset_param_index("Alpha")!! == 23);
	assert(table.asset_param_index("Scale")!! == 13);
	assert(@catch(table.asset_param_index("Nope")) == elink::NOT_FOUND);

	usz navi_pos = table.find_user("Npc_Navi")!!;
	usz cutscene_navi_pos = table.find_user("Dm_Npc_Navi")!!;
	assert(navi_pos == 1984464 && table.asset_call_count(navi_pos)!! == 77);
	assert(cutscene_navi_pos == 562020 && table.asset_call_count(cutscene_navi_pos)!! == 77);
	assert(@catch(table.find_user("Npc_Nope")) == elink::NOT_FOUND);

	float[13] wanted_values = { 0, 0.1f, 0.2f, 0.25f, 0.45f, 0.5f, 0.95f, 1, -5, 1000, 0.3333f, 0.026f, 0.987f };
	uint[13] zig_nearest = { 0, 46, 37, 56, 86, 17, 178, 3, 204, 414, 375, 804, 453 };
	foreach (index, wanted : wanted_values) assert(table.nearest_direct_value(wanted)!! == zig_nearest[index]);

	DString dump;
	dump.init(mem);
	defer dump.free();
	usz calls_read = 0;
	dump_every_call(&table, &dump, &calls_read);
	assert(calls_read == 23852);
	assert(dump.len() == 1885743);
	assert(sha256_hex_is(dump.str_view(), "c85380ec4255ae35b4de4d7384801508be0b66bc75fd9c1be966be24746e3461"));

	// Navi's glows tinted as generator/navi_colors.zig does, with fixed colors
	char effect_param = table.asset_param_index("RuntimeAssetName")!!;
	char[3] channel_params = { 20, 21, 22 };
	uint[3] usual_words, enemy_words;
	float[3] usual_color = { 0.2f, 0.8f, 0.4f };
	float[3] enemy_color = { 1.0f, 0.1f, 0.1f };
	for (usz channel = 0; channel < 3; channel++)
	{
		usual_words[channel] = elink::direct_value_word(table.nearest_direct_value(usual_color[channel])!!);
		enemy_words[channel] = elink::direct_value_word(table.nearest_direct_value(enemy_color[channel])!!);
	}
	assert(usual_words == (uint[3]){ 0x25, 0x3a, 0x24 } && enemy_words == (uint[3]){ 0x3, 0x2e, 0x2e });
	elink::ElinkWriter writer;
	writer.init(mem, &table);
	defer writer.free();
	usz effects_tinted = 0;
	foreach (user_pos : (usz[2]){ navi_pos, cutscene_navi_pos })
	{
		for (usz call_index = 0; call_index < table.asset_call_count(user_pos)!!; call_index++)
		{
			elink::AssetCall call = table.asset_call(user_pos, call_index)!!;
			if (call.is_container) continue;
			elink::AssetParams params = table.read_asset_params(call.param_start)!!;
			if (!params.has(effect_param)) continue;
			char[]? effect_name = table.name_of_value(params.value_words[effect_param]);
			if (catch effect_name) continue;
			uint[3] words;
			if (is_one_of(&USUAL_GLOW_EFFECTS, (String)effect_name))
			{
				words = usual_words;
			}
			else if (is_one_of(&ENEMY_GLOW_EFFECTS, (String)effect_name))
			{
				words = enemy_words;
			}
			else
			{
				continue;
			}
			for (usz channel = 0; channel < 3; channel++) params.set(channel_params[channel], words[channel]);
			writer.repoint_call(call, &params)!!;
			effects_tinted++;
		}
	}
	char[] tinted = writer.finish()!!;
	defer alloc::free(mem, tinted.ptr);
	assert(effects_tinted == 70);
	assert(tinted.len == 2422792);
	assert(sha256_hex_is(tinted, "d9180c069b31fa0a08aee0717917cb623508686110bf7b3ed128c83ef3fd5108"));
	assert(sha256_hex_is(tinted[data.len..], "3b723db38cff260db6b23a3880d95c0c7cf144961acfddf31235cf20c3e9b8cd"));
}
