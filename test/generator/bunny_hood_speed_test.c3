// Tests for goggles::generator::bunny_hood_speed (src/generator/bunny_hood_speed.c3).
//
// The first six tests are the Zig module's own tests. The patch files for every speed below were printed by a
// throwaway Zig program running the frozen src/generator/bunny_hood_speed.zig (release 0.8.9): C3 must write the same
// bytes for each. The baseline test compares with the patch the Zig reference wrote into baseline seed 1074
// (Bunny Hood speed 2.0) and returns early when the baseline corpus is missing, so the suite runs on any computer.
module goggles::tests::generator::bunny_hood_speed;
import goggles::generator::bunny_hood_speed;
import goggles::settings::settings, goggles::settings::table;
import goggles::core::fs;
import std::io, std::time, std::core::bitorder;

<* The shared mod's E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips, byte for byte (224 bytes); Zig's 1.5x file. *>
const char[*] SHARED_MOD_PATCH_FILE = x"
	495053333200934a9000049c46cc9403c4650000c77f2303d5fd7bbca9fd030091e00701a9e02300bde00316aa9ec42e97000400b4008003
	91e8a300911ece1c97e81740f9680300b4091140f9ca030010e90100b42b1540384c1540387f010c6b610100548cffff3509ad44b9293114
	12ea3fa0523f010a6ba1000054e02340bd01102f1e0008211ee02300bde9c340393f050071e100005409b941b93f0500718b00005408e106
	9109008012080129b8e02340bde00741a9fd7bc4a8ff2303d591bb331741726d6f725f4368696c645f4d61736b5f42756e6e790045454f46";

<* Zig's file at 2.0x. *>
const char[*] ZIG_PATCH_FILE_TWO_TIMES = x"
	495053333200934a9000049c46cc9403c4650000c77f2303d5fd7bbca9fd030091e00701a9e02300bde00316aa9ec42e97000400b4008003
	91e8a300911ece1c97e81740f9680300b4091140f9ca030010e90100b42b1540384c1540387f010c6b610100548cffff3509ad44b9293114
	12ea3fa0523f010a6ba1000054e02340bd0110201e0008211ee02300bde9c340393f050071e100005409b941b93f0500718b00005408e106
	9109008012080129b8e02340bde00741a9fd7bc4a8ff2303d591bb331741726d6f725f4368696c645f4d61736b5f42756e6e790045454f46";

<* Zig's file at 2.5x. *>
const char[*] ZIG_PATCH_FILE_TWO_AND_A_HALF_TIMES = x"
	495053333200934a9000049c46cc9403c4650000c77f2303d5fd7bbca9fd030091e00701a9e02300bde00316aa9ec42e97000400b4008003
	91e8a300911ece1c97e81740f9680300b4091140f9ca030010e90100b42b1540384c1540387f010c6b610100548cffff3509ad44b9293114
	12ea3fa0523f010a6ba1000054e02340bd0190201e0008211ee02300bde9c340393f050071e100005409b941b93f0500718b00005408e106
	9109008012080129b8e02340bde00741a9fd7bc4a8ff2303d591bb331741726d6f725f4368696c645f4d61736b5f42756e6e790045454f46";

<* Zig's file at 3.0x. *>
const char[*] ZIG_PATCH_FILE_THREE_TIMES = x"
	495053333200934a9000049c46cc9403c4650000c77f2303d5fd7bbca9fd030091e00701a9e02300bde00316aa9ec42e97000400b4008003
	91e8a300911ece1c97e81740f9680300b4091140f9ca030010e90100b42b1540384c1540387f010c6b610100548cffff3509ad44b9293114
	12ea3fa0523f010a6ba1000054e02340bd0110211e0008211ee02300bde9c340393f050071e100005409b941b93f0500718b00005408e106
	9109008012080129b8e02340bde00741a9fd7bc4a8ff2303d591bb331741726d6f725f4368696c645f4d61736b5f42756e6e790045454f46";

const String BASELINE_SEED_1074_PATCH =
	"C:/Users/Brenn/Documents/0. Programming/C3/seed-baseline/zig/seed_1074/exefs/E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips";

<* `multiplier`'s patch file (heap), checked to build. *>
fn char[] build_patch_file(BunnyHoodSpeedMultiplier multiplier) @local
{
	return bunny_hood_speed::build_bunny_hood_speed_patch_file(mem, multiplier)!!;
}

<* The target of an AArch64 `bl`/`b` at `instruction_offset` (26-bit word offset, signed). *>
fn uint branch_target(uint instruction_offset, uint instruction_word) @local
{
	int word_offset = ((int)(instruction_word << 6)) >> 6;
	return (uint)((long)instruction_offset + (long)word_offset * 4);
}

// ---------------------------------------------------------------------------------------------------- Zig's tests

fn void rebuilt_patch_at_one_and_a_half_is_the_shared_file() @test
{
	char[] patch_file = build_patch_file(ONE_AND_A_HALF_TIMES);
	defer alloc::free(mem, patch_file.ptr);
	assert(patch_file.len == 224);
	assert(mem::equals(patch_file, SHARED_MOD_PATCH_FILE[..]));
}

fn void another_speed_changes_only_the_multiplier_instruction() @test
{
	// where that instruction is in the file: "IPS32", the hook's record (6 + 4 bytes), the code record's header (6)
	usz instruction_position_in_file = 5 + 6 + 4 + 6 + bunny_hood_speed::LOAD_MULTIPLIER_INSTRUCTION_INDEX * 4;
	BunnyHoodSpeedMultiplier[4] multipliers = { ONE_AND_A_HALF_TIMES, TWO_TIMES, TWO_AND_A_HALF_TIMES, THREE_TIMES };
	uint[4] expected_instructions = {
		0x1E2F1001, // fmov s1, #1.5
		0x1E201001, // fmov s1, #2.0
		0x1E209001, // fmov s1, #2.5
		0x1E211001, // fmov s1, #3.0
	};
	char[] shared = SHARED_MOD_PATCH_FILE[..];
	foreach (usz index, multiplier : multipliers)
	{
		char[] patch_file = build_patch_file(multiplier);
		defer alloc::free(mem, patch_file.ptr);
		assert(patch_file.len == shared.len);
		uint instruction = bitorder::read(patch_file[instruction_position_in_file:4], UIntLE);
		assert(instruction == expected_instructions[index]);
		assert(mem::equals(patch_file[:instruction_position_in_file], shared[:instruction_position_in_file]));
		assert(mem::equals(patch_file[instruction_position_in_file + 4..], shared[instruction_position_in_file + 4..]));
	}
}

fn void setting_values_name_the_multipliers_and_off_is_no_patch() @test
{
	assert(!@ok(bunny_hood_speed::multiplier_from_setting_value("off")));
	assert(bunny_hood_speed::multiplier_from_setting_value("1.5")!! == ONE_AND_A_HALF_TIMES);
	assert(bunny_hood_speed::multiplier_from_setting_value("2.0")!! == TWO_TIMES);
	assert(bunny_hood_speed::multiplier_from_setting_value("2.5")!! == TWO_AND_A_HALF_TIMES);
	assert(bunny_hood_speed::multiplier_from_setting_value("3.0")!! == THREE_TIMES);
	// every option of the setting but "off" has a multiplier
	foreach (option : settings::spec(BUNNY_HOOD_SPEED_BOOST).options)
	{
		bool is_off = mem::equals(option.value, "off");
		assert(is_off == !@ok(bunny_hood_speed::multiplier_from_setting_value(option.value)));
	}
}

fn void hook_calls_the_new_code_and_the_new_code_returns_to_the_replaced_function() @test
{
	BunnyHoodSpeedCode code_bytes = bunny_hood_speed::multiplier_code_bytes(THREE_TIMES);
	ExecutableByteReplacement[2] replacements = bunny_hood_speed::bunny_hood_speed_replacements(&code_bytes);
	ExecutableByteReplacement hook = replacements[0];
	ExecutableByteReplacement new_code = replacements[1];
	uint hook_word = bitorder::read(hook.replacement_bytes[:4], UIntLE);
	assert(hook_word & 0xFC000000 == 0x94000000); // bl
	assert(branch_target(hook.nso_file_offset, hook_word) == new_code.nso_file_offset);
	// the last instruction (before the mask name) is a plain branch back into the game's own code
	String mask_name = "Armor_Child_Mask_Bunny\0";
	usz last_instruction_offset = new_code.replacement_bytes.len - mask_name.len - 4;
	uint last_word = bitorder::read(new_code.replacement_bytes[last_instruction_offset:4], UIntLE);
	assert(last_word & 0xFC000000 == 0x14000000); // b
	assert(branch_target(new_code.nso_file_offset + (uint)last_instruction_offset, last_word) == 0x009353F0);
	assert(((String)new_code.replacement_bytes).ends_with(mask_name));
}

fn void ips32_record_that_cannot_be_written_is_refused() @test
{
	ExecutableByteReplacement[1] empty_run = { { .nso_file_offset = 0x10, .replacement_bytes = "" } };
	if (catch failure = bunny_hood_speed::build_ips32_patch_file(mem, &empty_run))
	{
		assert(failure == bunny_hood_speed::RECORD_TOO_LONG);
	}
	else
	{
		unreachable("an empty run was written");
	}
	ExecutableByteReplacement[1] at_end_marker = { { .nso_file_offset = 0x45454F46, .replacement_bytes = "x" } };
	if (catch failure = bunny_hood_speed::build_ips32_patch_file(mem, &at_end_marker))
	{
		assert(failure == bunny_hood_speed::OFFSET_IS_END_MARKER);
	}
	else
	{
		unreachable("a run at the end marker was written");
	}
}

fn void patch_is_written_to_the_exefs_folder_under_the_build_id() @test
{
	@pool()
	{
		Path temporary_root = path::temp_directory(tmem)!!;
		String scratch_folder = fs::join(tmem, (String)temporary_root,
			string::tformat("goggles_bunny_hood_speed_test_%d", (long)time::now()));
		fs::delete_tree(scratch_folder)!!;
		defer (void)fs::delete_tree(scratch_folder);
		String seed_folder = fs::join(tmem, scratch_folder, "GogglesOfTruth_BUNNY");

		String patch_path = bunny_hood_speed::write_bunny_hood_speed_patch(mem, seed_folder, TWO_TIMES)!!;
		defer alloc::free(mem, patch_path.ptr);
		assert(patch_path.ends_with("E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips"));
		char[] written = fs::read_all(mem, patch_path)!!;
		defer alloc::free(mem, written.ptr);
		char[] expected = build_patch_file(TWO_TIMES);
		defer alloc::free(mem, expected.ptr);
		assert(mem::equals(written, expected));
	};
}

// ------------------------------------------------------------------------------------------- parity with Zig

fn void every_speed_gives_the_zig_reference_file() @test
{
	BunnyHoodSpeedMultiplier[4] multipliers = { ONE_AND_A_HALF_TIMES, TWO_TIMES, TWO_AND_A_HALF_TIMES, THREE_TIMES };
	char[][4] zig_files = {
		SHARED_MOD_PATCH_FILE[..], ZIG_PATCH_FILE_TWO_TIMES[..], ZIG_PATCH_FILE_TWO_AND_A_HALF_TIMES[..],
		ZIG_PATCH_FILE_THREE_TIMES[..],
	};
	foreach (usz index, multiplier : multipliers)
	{
		char[] patch_file = build_patch_file(multiplier);
		defer alloc::free(mem, patch_file.ptr);
		assert(mem::equals(patch_file, zig_files[index]), "speed %s differs from Zig", multiplier.setting_value);
	}
}

fn void every_setting_value_reads_as_zig_reads_it() @test
{
	// Zig: fromSettingValue matched exactly; anything else, including other spellings, is no patch
	String[*] not_options = { "", "off", "1.50", "2", "3.0x", " 1.5", "1.5\0", "OFF" };
	foreach (value : not_options) assert(!@ok(bunny_hood_speed::multiplier_from_setting_value(value)), "%s", value);
}

fn void baseline_seed_1074_has_the_same_patch() @test
{
	if (!fs::exists(BASELINE_SEED_1074_PATCH)) return;
	char[] baseline_file = fs::read_all(mem, BASELINE_SEED_1074_PATCH)!!;
	defer alloc::free(mem, baseline_file.ptr);
	char[] patch_file = build_patch_file(TWO_TIMES);
	defer alloc::free(mem, patch_file.ptr);
	assert(mem::equals(patch_file, baseline_file));
}
