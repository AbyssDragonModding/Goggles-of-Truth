// Tests for goggles::generator::hardcore (src/generator/hardcore.c3).
//
// The first six tests are the Zig module's own tests. The others compare with a throwaway Zig program built from the
// frozen src/generator/hardcore.zig (release 0.8.9; hardcore-parity-harness.zig in the thread's notes):
//   - the code patch file for every combo of Every Hit Costs a Heart Container, Shield Blocks Take Half Damage and
//     the Bunny Hood (2x), as the generator collects the runs (runs anywhere);
//   - the extracted romfs: Scarce Heart Drops, Start With One Heart and Death Erases the Save in every combo (in
//     patches.zig's order, a step ending after each), plus two runs that do them twice (to reach two failures):
//     every progress line, the failure, every emitted file (length, FNV-1a, dictionary, compressed flag, original
//     length) and the resource size table written back: 691 lines, pinned by their FNV-1a;
//   - the extracted romfs, all three on: every emitted file as the mod writer stores it (compressed with its
//     dictionary, or raw), its SHA-256. All 106 are baseline seed 1073's files byte for byte (the seed turns every
//     hardcore option on and no other step touches these files), as is its code patch file.
// The romfs tests return early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::hardcore;
import goggles::generator::hardcore, goggles::generator::patchset, goggles::generator::bunny_hood_speed;
import goggles::formats::byml, goggles::formats::restbl;
import goggles::game::world;
import goggles::core::progress, goggles::core::fs, goggles::core::hash, goggles::core::bytes;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------- the Zig module's tests

fn void scarce_heart_drop_chances() @test
{
	assert(hardcore::scarce_heart_drop_chance(0) == 0);
	assert(hardcore::scarce_heart_drop_chance(5) == 1);
	assert(hardcore::scarce_heart_drop_chance(10) == 1);
	assert(hardcore::scarce_heart_drop_chance(20) == 2);
	assert(hardcore::scarce_heart_drop_chance(100) == 10);
}

<*
 Test helper: a little-endian BYML like DropGlobalParam: root { DropLotteryMasterData { DepletedInfoData1,
 DepletedInfoData2 } }, each a hash-keyed dictionary with the heart (and, in the first, magic) bonus numbers.
*>
fn char[] build_test_drop_global_param(Allocator allocator) @local
{
	// the key table, sorted as BYML requires
	String[*] key_names = { "AddProbability", "BadLuckValueMedian", "BadLuckValueUpperAndLowerLimit", "DepletedInfoData1",
		"DepletedInfoData2", "DropLotteryMasterData" };
	Buffer out;
	out.init(allocator);
	// header: magic, version 7, key table, string table (none), root
	out.append("YB");
	out.append({ 7, 0 });
	out.append_u32(0x10);
	out.append_u32(0);
	out.append_u32(0); // root offset, set below
	out.append_u32(0xC2 | ((uint)key_names.len << 8));
	uint string_offset = 4 + 4 * (uint)key_names.len;
	foreach (name : key_names)
	{
		out.append_u32(string_offset);
		string_offset += (uint)name.len + 1;
	}
	foreach (name : key_names)
	{
		out.append(name);
		out.append_byte(0);
	}
	while (out.len() % 4 != 0) out.append_byte(0);
	// the bonus dictionaries: { AddProbability, BadLuckValueMedian, BadLuckValueUpperAndLowerLimit }
	uint[3][3] bonus_values = { { 30, 100, 50 }, { 30, 50, 50 }, { 10, 10, 10 } };
	uint[3] bonus_offsets;
	foreach (n, values : bonus_values)
	{
		bonus_offsets[n] = (uint)out.len();
		out.append_u32(0xC1 | (3 << 8));
		foreach (key, value : values)
		{
			out.append_u32((uint)key | (0xD1u << 24));
			out.append_u32(value);
		}
	}
	// DepletedInfoData1: heart and magic; DepletedInfoData2: heart only
	uint first_table = (uint)out.len();
	out.append_u32(0x20 | (2 << 8));
	out.append_u32(hardcore::HEART_DROP_TYPE_HASH);
	out.append_u32(bonus_offsets[0]);
	out.append_u32(0x31a5056c);
	out.append_u32(bonus_offsets[1]);
	out.append({ 0xC1, 0xC1, 0, 0 });
	uint second_table = (uint)out.len();
	out.append_u32(0x20 | (1 << 8));
	out.append_u32(hardcore::HEART_DROP_TYPE_HASH);
	out.append_u32(bonus_offsets[2]);
	out.append({ 0xC1, 0, 0, 0 });
	uint lottery = (uint)out.len();
	out.append_u32(0xC1 | (2 << 8));
	out.append_u32(3 | (0x20u << 24));
	out.append_u32(first_table);
	out.append_u32(4 | (0x20u << 24));
	out.append_u32(second_table);
	uint root = (uint)out.len();
	out.append_u32(0xC1 | (1 << 8));
	out.append_u32(5 | (0xC1u << 24));
	out.append_u32(lottery);
	out.put_u32(12, root);
	char[] built = out.to_owned_slice();
	out.free();
	return built;
}

fn void the_low_life_heart_bonus_is_made_a_tenth_and_only_the_hearts() @test
{
	char[] settings = build_test_drop_global_param(mem);
	defer alloc::free(mem, settings);
	char[] original = mem::new_array(char, settings.len);
	defer alloc::free(mem, original);
	original[..] = settings[..];
	// 30, 100, 50 and 10, 10, 10 -> 3, 10, 5 and 1, 1, 1: six numbers
	assert(hardcore::scale_low_life_heart_bonus(settings)!! == 6);
	assert(original.len == settings.len);
	sz key_table_offset = 0x10;
	sz lottery = hardcore::find_byml_container(settings, key_table_offset, (sz)bytes::u32_at(settings, 12)!!,
		"DropLotteryMasterData")!!;
	int[3][2] expected = { { 3, 10, 5 }, { 1, 1, 1 } };
	foreach (n, table_name : hardcore::LOW_LIFE_BONUS_TABLE_NAMES)
	{
		sz table = hardcore::find_byml_container(settings, key_table_offset, lottery, table_name)!!;
		BymlValueSlot heart_slot = hardcore::find_byml_hash_dictionary_value(settings, table, hardcore::HEART_DROP_TYPE_HASH)!!;
		sz heart_bonus = (sz)bytes::u32_at(settings, heart_slot.slot_offset)!!;
		foreach (v, value_name : hardcore::LOW_LIFE_BONUS_VALUE_NAMES)
		{
			uint key_index = hardcore::find_byml_key_index(settings, key_table_offset, value_name)!!;
			BymlValueSlot slot = hardcore::find_byml_dictionary_value(settings, heart_bonus, key_index)!!;
			assert(bytes::i32_at(settings, slot.slot_offset)!! == expected[n][v]);
		}
	}
	// the magic bonus (30, 50, 50) is the game's
	sz first_table = hardcore::find_byml_container(settings, key_table_offset, lottery, "DepletedInfoData1")!!;
	BymlValueSlot magic_slot = hardcore::find_byml_hash_dictionary_value(settings, first_table, 0x31a5056c)!!;
	sz magic_bonus = (sz)bytes::u32_at(settings, magic_slot.slot_offset)!!;
	BymlValueSlot add_probability = hardcore::find_byml_dictionary_value(settings, magic_bonus, 0)!!;
	assert(bytes::i32_at(settings, add_probability.slot_offset)!! == 30);
	// a file that isn't a BYML is refused
	char[16] not_byml;
	usz? refused = hardcore::scale_low_life_heart_bonus(&not_byml);
	if (catch failure = refused)
	{
		assert(failure == bytes::INVALID_DATA);
	}
	else
	{
		unreachable("a file that isn't a BYML was read");
	}
}

fn byml::Value make_drop_item(Allocator allocator, String drop_actor_name, uint drop_type, int chance, uint[] depleted) @local
{
	byml::Dict* item = byml::dict_create(allocator);
	item.put("DropActorName", byml::string_value(drop_actor_name));
	item.put("Type", byml::uint_value(drop_type));
	item.put("DropProbability", byml::int_value(chance));
	byml::Array* list = item.ensure_array("MostDepletedResource");
	foreach (resource : depleted) list.append(byml::uint_value(resource));
	return byml::dict_value(item);
}

fn void only_heart_dropping_drop_table_items_are_made_rarer() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 64 * 1024);
	defer arena.free();
	Allocator allocator = &arena;

	byml::Dict* table = byml::dict_create(allocator);
	byml::Array* items = table.ensure_array("Items");
	uint rupee_type = 0x3b58ca14;
	uint magic_type = 0x31a5056c;
	items.append(make_drop_item(allocator, "", hardcore::HEART_DROP_TYPE_HASH, 40, {}));
	items.append(make_drop_item(allocator, "Work/Actor/Obj_Heart.engine__actor__ActorParam.gyml", 0x0784a8dc, 100, {}));
	items.append(make_drop_item(allocator, "", hardcore::MOST_DEPLETED_RESOURCE_TYPE_HASH, 30, { magic_type, hardcore::HEART_DROP_TYPE_HASH }));
	items.append(make_drop_item(allocator, "", hardcore::MOST_DEPLETED_RESOURCE_TYPE_HASH, 30, { magic_type }));
	items.append(make_drop_item(allocator, "Work/Actor/Obj_Rupee_Green.engine__actor__ActorParam.gyml", rupee_type, 100, {}));

	assert(hardcore::make_drop_table_hearts_scarce(table) == 3);
	int128[5] expected_chances = { 4, 10, 3, 30, 100 };
	foreach (n, item : items.items)
	{
		assert(item.as_dict()!!.get_int("DropProbability")!! == expected_chances[n]);
	}
}

fn uint word_at(char[] data, usz at) @local => bytes::u32_at(data, (sz)at)!!;

fn void the_container_patch_calls_its_code_and_does_not_overlap_the_bunny_hoods() @test
{
	// why: a wrong branch offset jumps into the game's code; overlapping code would break both patches
	long call_from_memory = (long)hardcore::DAMAGE_HOOK_NSO_FILE_OFFSET - 0x100;
	long code_memory = (long)hardcore::CONTAINER_LOSS_CODE_NSO_FILE_OFFSET - 0x100;
	assert((code_memory - call_from_memory) % 4 == 0);
	uint word_offset = (uint)(ulong)((code_memory - call_from_memory) / 4);
	assert(hardcore::DAMAGE_HOOK_CALL_INSTRUCTION == (0x94000000 | (word_offset & 0x03FFFFFF)));
	usz bunny_code_end = 0x03C46500 + bunny_hood_speed::multiplier_code_bytes(TWO_TIMES).len;
	assert(hardcore::CONTAINER_LOSS_CODE_NSO_FILE_OFFSET >= bunny_code_end);
	// the new code starts with the instruction the call replaced
	char[] code = hardcore::container_loss_code_bytes();
	assert(word_at(code, 0) == hardcore::DAMAGE_HOOK_ORIGINAL_INSTRUCTION);
	// it ends before the read-only data (memory 0x3C47000)
	assert(hardcore::CONTAINER_LOSS_CODE_NSO_FILE_OFFSET + code.len <= 0x3C47000 + 0x100);
}

fn void every_heart_drop_pack_is_a_pack_path() @test
{
	foreach (pack_path : hardcore::HEART_DROP_PACKS)
	{
		assert(pack_path.starts_with("Pack/"));
		assert(pack_path.ends_with(".pack.zs"));
	}
}

<* Memory address of the target of the `b`/`bl` `instruction` at memory `from` (both 26-bit branch forms). *>
fn long branch_target_memory(long from, uint instruction) @local
{
	// the low 26 bits, sign-extended (Zig: @as(i26, @bitCast(@as(u26, @truncate(instruction)))))
	long word_offset = (long)((int)(instruction << 6) >> 6);
	return from + word_offset * 4;
}

fn void the_gauge_patch_branches_to_its_code_back_to_the_games_and_follows_the_container_code() @test
{
	// why: a wrong branch offset jumps into the middle of the game's code
	long nso_to_memory = -0x100;
	long hook_memory = (long)hardcore::GAUGE_HOOK_NSO_FILE_OFFSET + nso_to_memory;
	long code_memory = (long)hardcore::GAUGE_MAX_CODE_NSO_FILE_OFFSET + nso_to_memory;
	assert((hardcore::GAUGE_HOOK_BRANCH_INSTRUCTION & 0xFC000000) == 0x14000000);
	assert(branch_target_memory(hook_memory, hardcore::GAUGE_HOOK_BRANCH_INSTRUCTION) == code_memory);
	char[] gauge_code = hardcore::gauge_max_code_bytes();
	usz last_at = gauge_code.len - 4;
	uint last_word = word_at(gauge_code, last_at);
	assert(branch_target_memory(code_memory + (long)last_at, last_word) == 0x17DFF8);
	assert(word_at(gauge_code, 0) == hardcore::GAUGE_HOOK_ORIGINAL_INSTRUCTION);
	assert(hardcore::GAUGE_MAX_CODE_NSO_FILE_OFFSET >= hardcore::CONTAINER_LOSS_CODE_NSO_FILE_OFFSET + hardcore::container_loss_code_bytes().len);
	assert(hardcore::GAUGE_MAX_CODE_NSO_FILE_OFFSET + gauge_code.len <= 0x3C47000 + 0x100);
}

fn void the_shield_block_patch_calls_its_code_which_does_the_games_store_after_the_heart_bar_code() @test
{
	// why: a wrong call offset jumps into the middle of the game's code; the code must not overlap the other patches
	long nso_to_memory = -0x100;
	long hook_memory = (long)hardcore::SHIELD_BLOCK_HOOK_NSO_FILE_OFFSET + nso_to_memory;
	long code_memory = (long)hardcore::SHIELD_BLOCK_CODE_NSO_FILE_OFFSET + nso_to_memory;
	assert((hardcore::SHIELD_BLOCK_HOOK_WORD & 0xFC000000) == 0x94000000);
	assert(branch_target_memory(hook_memory, hardcore::SHIELD_BLOCK_HOOK_WORD) == code_memory);
	assert(hardcore::SHIELD_BLOCK_CODE_NSO_FILE_OFFSET >= hardcore::GAUGE_MAX_CODE_NSO_FILE_OFFSET + hardcore::gauge_max_code_bytes().len);
	foreach (blocks_cost_containers : (bool[2]){ false, true })
	{
		ExecutableByteReplacement[2] replacements = hardcore::shield_block_replacements(blocks_cost_containers);
		char[] code = replacements[1].replacement_bytes;
		assert(word_at(code, 0) == hardcore::SHIELD_BLOCK_ORIGINAL_WORD);
		assert(hardcore::SHIELD_BLOCK_CODE_NSO_FILE_OFFSET + code.len <= 0x3C47000 + 0x100);
		assert(word_at(code, code.len - 4) == 0xD65F03C0);
		// the cost in the subs instruction (subs w12, w11, #imm: imm12 at bit 10) is SHIELD_BLOCK_LIFE_COST
		bool found_cost = false;
		for (usz at = 0; at < code.len; at += 4)
		{
			uint word = word_at(code, at);
			if ((word & 0xFFC003FF) == 0x7100016C)
			{
				assert(((word >> 10) & 0xFFF) == hardcore::SHIELD_BLOCK_LIFE_COST);
				found_cost = true;
			}
		}
		assert(found_cost);
	}
	assert(hardcore::shield_block_replacements(true)[1].replacement_bytes.len > hardcore::shield_block_replacements(false)[1].replacement_bytes.len);
}

// ------------------------------------------------------------------------------- compared with the Zig program

fn ulong fnv1a(char[] data) @local
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

alias ReplacementList @local = List{ExecutableByteReplacement};

<* The Zig program's code patch files: every combo, the runs collected as generator.zig does. *>
const String[*] ZIG_CODE_PATCH_LINES = {
	"IPS lose=true shield=false bunny=false len=197 sha=724e457c62f1670ba073f7311336d7462ef23f9b909ab517bc697c9aa3157336",
	"IPS lose=false shield=true bunny=false len=101 sha=a79e01d7fbc09c6a7fbfd435e9f10b45f22c6af22c568ccff4b981dd38b1353a",
	// baseline seed 1073's exefs/E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips
	"IPS lose=true shield=true bunny=false len=337 sha=1501abd38cf612817677d57313eee6258103ee9067beee351e62cce8a2211511",
	"IPS lose=false shield=false bunny=true len=224 sha=43f225f1cc18491389d49e40766b88262a6aa438f6819b051f12f01f81ee03d3",
	"IPS lose=true shield=false bunny=true len=412 sha=a9ad4fe6c57922b83f50fbf95fbad1bb0a11e79834f2630a26e13576524f6001",
	"IPS lose=false shield=true bunny=true len=316 sha=9f99dd86685601987f8889279484122c8b2c8987b6b322efa481d867c274c46c",
	"IPS lose=true shield=true bunny=true len=552 sha=791d327c794234f3ba68db18d994ba32f0b70fc48d1f9b8567356437b25f5084",
};

<* Appends the code patch lines (the Zig program's "IPS" lines) to `out`. *>
fn void append_code_patch_lines(DString* out) @local
{
	for (uint code_combo = 0; code_combo < 8; code_combo++)
	{
		bool lose = code_combo & 1 != 0;
		bool shield = code_combo & 2 != 0;
		bool bunny_on = code_combo & 4 != 0;
		ReplacementList runs;
		runs.init(mem);
		defer runs.free();
		BunnyHoodSpeedCode bunny_code;
		if (bunny_on)
		{
			bunny_code = bunny_hood_speed::multiplier_code_bytes(TWO_TIMES);
			runs.push_all(&&bunny_hood_speed::bunny_hood_speed_replacements(&bunny_code));
		}
		if (lose) runs.push_all(&&hardcore::container_loss_replacements());
		if (shield) runs.push_all(&&hardcore::shield_block_replacements(lose));
		if (runs.len() == 0) continue;
		char[] file = bunny_hood_speed::build_ips32_patch_file(mem, runs.array_view())!!;
		defer alloc::free(mem, file);
		out.appendf("IPS lose=%s shield=%s bunny=%s len=%d sha=%s\n", lose, shield, bunny_on, file.len,
			(String)&&hash::hex_lower(hash::sha256_digest(file)));
	}
}

fn void the_code_patch_files_come_out_as_zigs() @test
{
	DString out;
	out.init(mem);
	defer out.free();
	append_code_patch_lines(&out);
	String[] lines = out.str_view().trim_right("\n").split(mem, "\n");
	defer free(lines);
	assert(lines.len == ZIG_CODE_PATCH_LINES.len, "%d lines", lines.len);
	foreach (n, line : lines) assert(line == ZIG_CODE_PATCH_LINES[n], "line %d: %s", n, line);
}

alias LineList @local = List{String};

fn void keep_progress_line(void* context, String line) @local
{
	LineList* lines = context;
	lines.push(line.copy(lines.allocator));
}

<* The steps of a combo in patches.zig's order, a step ending after each; `twice` does them all again. *>
fn void? run_steps(World* game_world, PatchSet* patches, Restbl* resource_sizes, Progress* progress, bool scarce,
	bool one_heart, bool death, bool twice) @local
{
	for (uint round = 0; round < (twice ? 2 : 1); round++)
	{
		if (scarce)
		{
			hardcore::make_heart_drops_scarce(game_world, patches, resource_sizes, progress)!;
			patches.end_step();
		}
		if (one_heart)
		{
			hardcore::patch_one_heart_new_game(patches, progress)!;
			patches.end_step();
		}
		if (death)
		{
			hardcore::patch_death_erases_save(patches, progress)!;
			patches.end_step();
		}
	}
}

<*
 Runs the hardcore steps for each combo (or only the all-on one, `with_compressed`) on a fresh patch set, appending
 the Zig program's lines to `out` (see the top of this file).
*>
fn void run_scenario(World* game_world, DString* out, bool with_compressed) @local
{
	for (uint combo = 0; combo < 10; combo++)
	{
		bool twice = combo >= 8;
		bool scarce = combo & 1 != 0 || combo == 8;
		bool one_heart = combo & 2 != 0 || combo == 8;
		bool death = combo & 4 != 0 || twice;
		if (with_compressed && combo != 7) continue;
		DynamicArenaAllocator keep_arena;
		keep_arena.init(mem, 1024 * 1024);
		defer keep_arena.free();
		Allocator keep = &keep_arena;
		ScratchArena scratch;
		scratch.init(mem);
		defer scratch.free();
		PatchSet patches;
		patches.init(keep, &scratch, game_world);
		defer patches.free();
		LineList lines;
		lines.init(keep);
		Progress progress = { .context = &lines, .write_fn = &keep_progress_line };

		String table_path = game_world.find(keep, "System/Resource", "ResourceSizeTable")!!;
		Latest table_original = patches.read(table_path)!!;
		Restbl resource_sizes = restbl::parse(keep, table_original.data)!!;
		defer resource_sizes.free();
		patches.end_step();

		out.appendf("COMBO scarce=%s one_heart=%s death=%s twice=%s\n", scarce, one_heart, death, twice);
		fault failure = @catch(run_steps(game_world, &patches, &resource_sizes, &progress, scarce, one_heart, death, twice));
		foreach (line : lines) out.appendf("L %s\n", line);
		if (failure) out.appendf("E %s %s\n", patchset::patch_fault_name(failure), progress.failure_message());
		foreach (rel : patches.sorted_paths(keep))
		{
			Patched patched = patches.current.get(rel)!!;
			String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
			out.appendf("P %s len=%d fnv=%x dict=%s compressed=%s original=%d\n", rel, patched.data.len, fnv1a(patched.data),
				dictionary, patched.compressed, patches.original_length.get(rel)!!);
			if (with_compressed)
			{
				char[] stored = patched.compressed ? game_world.zs.compress(keep, patched.data, patched.dictionary)!! : patched.data;
				out.appendf("Z romfs/%s %s\n", rel, (String)&&hash::hex_lower(hash::sha256_digest(stored)));
			}
		}
		char[] table = resource_sizes.serialize(keep)!!;
		out.appendf("R len=%d fnv=%x\n", table.len, fnv1a(table));
	}
	if (!with_compressed) append_code_patch_lines(out);
}

<* Some of the Zig program's lines for the romfs (the whole output, 691 lines, is pinned by its FNV-1a below). *>
const String[*] ZIG_ROMFS_LINES = {
	"L Scarce Heart Drops: 181 heart drops made rarer in 101 packs",
	"L Scarce Heart Drops: 6 low-life heart bonus numbers made a tenth",
	"L Start With One Heart: a new game starts with one heart",
	"L Death Erases the Save: a death is counted for the overlay to put the saves back to the start of the run; fairies in bottles don't revive",
	"L Scarce Heart Drops: 147 heart drops made rarer in 101 packs",
	"L Scarce Heart Drops: 3 low-life heart bonus numbers made a tenth",
	"E NotAsExpected Start With One Heart: Sequence/SetPouchAndStatusForGameStart.module.ainb has 0 life constants of 12, expected 2",
	"E NotAsExpected Death Erases the Save: Sequence/AfterLoadSaveData.module.ainb reads Sequence_IsRequestBootEventShieldHylianNaviHint 0 times, expected 2",
	"P Event/EventFlow/DmF_SY_GameOver.bfevfl.zs len=66312 fnv=dd80ec4cad87312d dict=zs.zsdic compressed=true original=65656",
	"P Event/EventFlow/ShieldHylianNaviHintBootEvent.bfevfl.zs len=5888 fnv=583577888f95f176 dict=zs.zsdic compressed=true original=4856",
	"P Sequence/AfterLoadSaveData.module.ainb len=13186 fnv=97cec9e1ef521e6e dict=-null- compressed=false original=13151",
	"P GameParameter/DropGlobalParam/Default.game__drop__DropGlobalParam.bgyml len=5644 fnv=8d62f47f92b5c9bf dict=-null- compressed=false original=5644",
	"P Sequence/SetPouchAndStatusForGameStart.module.ainb len=5916 fnv=61758bab158e9cf1 dict=-null- compressed=false original=5916",
	"R len=1761406 fnv=8b21c3323c983f3f",
};
const ulong ZIG_ROMFS_OUTPUT_FNV = 0x437baa3a33524f9c;
const usz ZIG_ROMFS_OUTPUT_LENGTH = 80709;

fn void the_romfs_scenario_comes_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("hardcore_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	run_scenario(game_world, &out, false);
	foreach (zig_line : ZIG_ROMFS_LINES)
	{
		assert(out.str_view().contains(zig_line), "missing: %s", zig_line);
	}
	assert((usz)out.len() == ZIG_ROMFS_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_ROMFS_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}

<*
 Some of the files of baseline seed 1073 (every hardcore option on): their SHA-256 in the seed's manifest
 (seed-baseline/zig/manifest.json), equal to the Zig program's. All 106 files the steps emit match the manifest;
 the whole output is pinned by its FNV-1a below.
*>
const String[*] BASELINE_SEED_1073_FILES = {
	"Z romfs/Event/EventFlow/DmF_SY_GameOver.bfevfl.zs 41b64ee5c7b2a2493991c83dfe8558c6923a2bae29b690aecee23c33773fac80",
	"Z romfs/Event/EventFlow/ShieldHylianNaviHintBootEvent.bfevfl.zs 8a2340d1967ece6453816cbaa83eaab6256fc06c40598cdaf2c69d9c0fd1a2fa",
	"Z romfs/GameParameter/DropGlobalParam/Default.game__drop__DropGlobalParam.bgyml 0cdfcb6a7620ee0b04594b4bc0ae2bac796cb27af964ed8795b1ec63b0fec307",
	"Z romfs/Pack/FoliageDropParam.pack.zs c1edfb9a8dcaf6c6cfd2276074829f4e67d54f09ed56f4ad805463403894c850",
	"Z romfs/Sequence/AfterLoadSaveData.module.ainb 7ea8d0d4a7a6bef1c64fa0c1f40c9de102f6aa29bf7a73dcea9000081cbedf54",
	"Z romfs/Sequence/SetPouchAndStatusForGameStart.module.ainb 3e0b61cf33c142074b832b2ab8b7f3dd049a3707b3280ad9572a5ed3f2e4da4c",
};
const ulong ZIG_SEED_1073_OUTPUT_FNV = 0x753026ba3dc9211;
const usz ZIG_SEED_1073_OUTPUT_LENGTH = 25111;
const usz SEED_1073_EMITTED_FILES = 106;

fn void seed_1073_files_come_out_as_the_baseline() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("hardcore_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	run_scenario(game_world, &out, true);
	foreach (baseline_line : BASELINE_SEED_1073_FILES)
	{
		assert(out.str_view().contains(baseline_line), "differs from the baseline: %s", baseline_line);
	}
	assert((usz)out.str_view().count("\nZ romfs/") == SEED_1073_EMITTED_FILES, "emitted files");
	assert((usz)out.len() == ZIG_SEED_1073_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_SEED_1073_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
