// Bunny Hood Speed Boost (Quality of Life): a code patch for the game's executable (exefs/main) that makes child
// Link run faster while he wears the Bunny Hood: 1.5x, 2.0x, 2.5x or 3.0x (the setting's choice).
// Translated from src/generator/bunny_hood_speed.zig (Zig reference 0.8.9).
//
// The patch is the IPS32 file a player shared as a mod ("Bunny Hood Speed Boost/exefs/<build id>.ips"), rebuilt
// here from its instructions so the randomizer needs no file beside it. At 1.5x it is that file byte for byte;
// another speed changes only the one instruction that loads the multiplier (`fmov s1, #<speed>`). The seed gets it as
//     <seed folder>/exefs/E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips
// the layout emulators and Longshot read ExeFS patches from: the file's name is the build ID of the main executable
// it patches (game v1.1.1, gamecheck.known_versions). Longshot compiles the game's code ahead of time, so it applies
// ExeFS patches only when it builds the game again (Longshot's game/mods.c), and only to a mod with a mod.toml
// (mod.json before Nightly 2026-12-01) (a Nightly profile's seed folder has one: generator). Emulators apply it at
// every start.
//
// What the two records change (offsets as IPS32 gives them: into the NSO file, its 0x100-byte header included):
//   0x00934A90  one instruction: a call (bl) in the code that works out Link's running speed now calls the
//               new code below instead of the game's function at 0x009353F0.
//   0x03C46500  new code in unused space at the end of the code: it looks up the mask actor Link wears; when
//               its name is "Armor_Child_Mask_Bunny" (the Bunny Hood) and its state bits (& 0x1FFF000) are
//               0x1FF0000, the speed in s0 is multiplied by the chosen speed. It then releases the reference it
//               took and jumps on to the game's own function at 0x009353F0, which the call reached before.
//               (Read from the disassembly; which value s0 holds is the patch author's knowledge, not checked.)
//
// Nothing here changes where items are: the setting is a Quality of Life option only.
module goggles::generator::bunny_hood_speed;
import goggles::core::fs;
import std::core::bitorder;

// Zig: Ips32Error (its OutOfMemory has no counterpart: C3's allocators panic instead of failing).
excuse
{
	// A run with no bytes (a length of 0 means a run-length record in IPS) or more than 65535 bytes.
	RECORD_TOO_LONG,
	// A run at the end marker's own offset ("EEOF" read as a number) would read as the end of the file.
	OFFSET_IS_END_MARKER,
}

<* The build ID of the game's main executable (v1.1.1) the patch is written for: the IPS file's name. *>
const String PATCHED_EXECUTABLE_BUILD_ID = "E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348";

<* The patch file's name in the seed's exefs folder. *>
const String PATCH_FILE_NAME = PATCHED_EXECUTABLE_BUILD_ID +++ ".ips";

<* One run of bytes the patch writes into the executable. *>
struct ExecutableByteReplacement
{
	<* where, as IPS32 counts it (NSO file offset, header included) *>
	uint nso_file_offset;
	char[] replacement_bytes;
}

<* How much faster the Bunny Hood makes child Link: the setting's options ("1.5" ... "3.0"; "off" is no patch). *>
enum BunnyHoodSpeedMultiplier : char (String setting_value)
{
	ONE_AND_A_HALF_TIMES { "1.5" },
	TWO_TIMES { "2.0" },
	TWO_AND_A_HALF_TIMES { "2.5" },
	THREE_TIMES { "3.0" },
}

// Zig: BunnyHoodSpeedMultiplier.fromSettingValue returned null for "off" (or anything that isn't an option).
excuse NO_SPEED_BOOST;

<* The multiplier for the setting's value; NO_SPEED_BOOST for "off" (or anything that isn't an option). *>
fn BunnyHoodSpeedMultiplier? multiplier_from_setting_value(String setting_value)
{
	foreach (multiplier : BunnyHoodSpeedMultiplier::values)
	{
		if (mem::equals(multiplier.setting_value, setting_value)) return multiplier;
	}
	return NO_SPEED_BOOST~;
}

<*
 `fmov s1, #<multiplier>`: AArch64's 8-bit float immediate holds each of these exactly (imm8 0x78 for 1.5, 0x00 for
 2.0, 0x04 for 2.5, 0x08 for 3.0, in bits 13-20; checked with LLVM's assembler).
*>
fn uint BunnyHoodSpeedMultiplier.load_multiplier_instruction(self)
{
	switch (self)
	{
		case ONE_AND_A_HALF_TIMES: return 0x1E2F1001;
		case TWO_TIMES: return 0x1E201001;
		case TWO_AND_A_HALF_TIMES: return 0x1E209001;
		case THREE_TIMES: return 0x1E211001;
	}
}

<* The hook: `bl 0x03C46500` at 0x00934A90 (the call into the new code), as the executable stores it. *>
const char[4] SPEED_CALCULATION_HOOK_BYTES = { 0x9C, 0x46, 0xCC, 0x94 };

<* Which instruction of the new code loads the multiplier (the `fmov s1` below). *>
const usz LOAD_MULTIPLIER_INSTRUCTION_INDEX = 27;

<* The mask's name the new code compares against, with its terminating zero; it follows the instructions. *>
const String BUNNY_HOOD_MASK_NAME_WITH_TERMINATOR = "Armor_Child_Mask_Bunny\0";

<*
 The new code at 0x03C46500, as the shared file has it (1.5x); addresses in the comments are NSO file offsets like
 the IPS records'. Stored as little-endian words, as AArch64 executables hold them.
*>
const uint[*] SHARED_MULTIPLIER_CODE_INSTRUCTIONS = {
	0xD503237F, // pacibsp
	0xA9BC7BFD, // stp   x29, x30, [sp, #-0x40]!
	0x910003FD, // mov   x29, sp
	0xA90107E0, // stp   x0, x1, [sp, #0x10]        keep the call's arguments
	0xBD0023E0, // str   s0, [sp, #0x20]             keep the speed
	0xAA1603E0, // mov   x0, x22
	0x972EC49E, // bl    0x007F7790                  look up the worn mask
	0xB4000400, // cbz   x0, done
	0x91038000, // add   x0, x0, #0xe0
	0x9100A3E8, // add   x8, sp, #0x28
	0x971CCE1E, // bl    0x00379DA0                  its actor (a counted reference, at [sp, #0x28])
	0xF94017E8, // ldr   x8, [sp, #0x28]
	0xB4000368, // cbz   x8, done
	0xF9401109, // ldr   x9, [x8, #0x20]             its name
	0x100003CA, // adr   x10, "Armor_Child_Mask_Bunny"
	0xB40001E9, // cbz   x9, release
	0x3840152B, // compare: ldrb w11, [x9], #1
	0x3840154C, //          ldrb w12, [x10], #1
	0x6B0C017F, //          cmp  w11, w12
	0x54000161, //          b.ne release              another mask
	0x35FFFF8C, //          cbnz w12, compare
	0xB944AD09, // ldr   w9, [x8, #0x4ac]            the mask's state
	0x12143129, // and   w9, w9, #0x1fff000
	0x52A03FEA, // mov   w10, #0x1ff0000
	0x6B0A013F, // cmp   w9, w10
	0x540000A1, // b.ne  release                     not being worn
	0xBD4023E0, // ldr   s0, [sp, #0x20]
	0x1E2F1001, // fmov  s1, #1.5                    the boost (LOAD_MULTIPLIER_INSTRUCTION_INDEX)
	0x1E210800, // fmul  s0, s0, s1
	0xBD0023E0, // str   s0, [sp, #0x20]
	0x3940C3E9, // release: ldrb w9, [sp, #0x30]     a counted reference?
	0x7100053F, //          cmp  w9, #1
	0x540000E1, //          b.ne done
	0xB941B909, //          ldr  w9, [x8, #0x1b8]
	0x7100053F, //          cmp  w9, #1
	0x5400008B, //          b.lt done
	0x9106E108, //          add  x8, x8, #0x1b8
	0x12800009, //          mov  w9, #-1
	0xB8290108, //          ldadd w9, w8, [x8]       give the reference back
	0xBD4023E0, // done:    ldr  s0, [sp, #0x20]     the (boosted) speed
	0xA94107E0, // ldp   x0, x1, [sp, #0x10]
	0xA8C47BFD, // ldp   x29, x30, [sp], #0x40
	0xD50323FF, // autibsp
	0x1733BB91, // b     0x009353F0                  on to the game's own function
};

const usz MULTIPLIER_CODE_INSTRUCTIONS_SIZE @private = SHARED_MULTIPLIER_CODE_INSTRUCTIONS.len * 4;

<* The new code with a multiplier's instruction in place: the instructions, then the mask's name (199 bytes). *>
typedef BunnyHoodSpeedCode = char[MULTIPLIER_CODE_INSTRUCTIONS_SIZE + BUNNY_HOOD_MASK_NAME_WITH_TERMINATOR.len];

<* The new code with `multiplier`'s `fmov s1` in place of the shared file's 1.5x one. *>
fn BunnyHoodSpeedCode multiplier_code_bytes(BunnyHoodSpeedMultiplier multiplier)
{
	char[MULTIPLIER_CODE_INSTRUCTIONS_SIZE + BUNNY_HOOD_MASK_NAME_WITH_TERMINATOR.len] code_bytes;
	foreach (usz index, instruction_word : SHARED_MULTIPLIER_CODE_INSTRUCTIONS)
	{
		if (index == LOAD_MULTIPLIER_INSTRUCTION_INDEX) instruction_word = multiplier.load_multiplier_instruction();
		bitorder::write(instruction_word, code_bytes[index * 4:4], UIntLE);
	}
	code_bytes[MULTIPLIER_CODE_INSTRUCTIONS_SIZE..] = BUNNY_HOOD_MASK_NAME_WITH_TERMINATOR[..];
	return (BunnyHoodSpeedCode)code_bytes;
}

<* Every byte run of the patch, in the order the shared IPS file has them; points into `code_bytes`. *>
fn ExecutableByteReplacement[2] bunny_hood_speed_replacements(BunnyHoodSpeedCode* code_bytes)
{
	return {
		{ .nso_file_offset = 0x00934A90, .replacement_bytes = &SPEED_CALCULATION_HOOK_BYTES },
		{ .nso_file_offset = 0x03C46500, .replacement_bytes = (char[])(*code_bytes)[..] },
	};
}

const String IPS32_HEADER @private = "IPS32";
const String IPS32_END_MARKER @private = "EEOF";
<* "EEOF" read as a big-endian offset: a record there would read as the end of the file. *>
const uint IPS32_END_MARKER_AS_OFFSET @private = 0x45454F46;
const usz IPS32_RECORD_HEADER_SIZE @private = 6;
const usz IPS32_LONGEST_RECORD @private = 0xFFFF; // the largest 2-byte length

<*
 An IPS32 patch file of `replacements`: "IPS32", then per run a 4-byte big-endian offset, a 2-byte big-endian length
 and the bytes, then "EEOF". Allocated with `allocator` (free with `alloc::free(allocator, file.ptr)`).
*>
fn char[]? build_ips32_patch_file(Allocator allocator, ExecutableByteReplacement[] replacements)
{
	// Checked before anything is allocated; Zig checked each run as it appended it, with the same result.
	usz patch_file_size = IPS32_HEADER.len + IPS32_END_MARKER.len;
	foreach (replacement : replacements)
	{
		// why: a run at the end marker's own value would read as the end of the file
		if (replacement.nso_file_offset == IPS32_END_MARKER_AS_OFFSET) return OFFSET_IS_END_MARKER~;
		// a length of 0 means a run-length record in IPS, so an empty run can't be written either
		usz run_length = replacement.replacement_bytes.len;
		if (run_length == 0 || run_length > IPS32_LONGEST_RECORD) return RECORD_TOO_LONG~;
		patch_file_size += IPS32_RECORD_HEADER_SIZE + run_length;
	}

	char[] patch_file = alloc::new_array(allocator, char, (sz)patch_file_size);
	usz write_position = 0;
	patch_file[write_position:IPS32_HEADER.len] = IPS32_HEADER[..];
	write_position += IPS32_HEADER.len;
	foreach (replacement : replacements)
	{
		usz run_length = replacement.replacement_bytes.len;
		bitorder::write(replacement.nso_file_offset, patch_file[write_position:4], UIntBE);
		bitorder::write((ushort)run_length, patch_file[write_position + 4:2], UShortBE);
		write_position += IPS32_RECORD_HEADER_SIZE;
		patch_file[write_position:run_length] = replacement.replacement_bytes[..];
		write_position += run_length;
	}
	patch_file[write_position:IPS32_END_MARKER.len] = IPS32_END_MARKER[..];
	return patch_file;
}

<* The whole IPS32 file for `multiplier`, allocated with `allocator`. *>
fn char[]? build_bunny_hood_speed_patch_file(Allocator allocator, BunnyHoodSpeedMultiplier multiplier)
{
	BunnyHoodSpeedCode code_bytes = multiplier_code_bytes(multiplier);
	ExecutableByteReplacement[2] replacements = bunny_hood_speed_replacements(&code_bytes);
	return build_ips32_patch_file(allocator, &replacements);
}

<*
 Writes the Bunny Hood Speed Boost patch for `multiplier` into `seed_folder`/exefs (made if missing). Returns the
 patch file's path, allocated with `allocator`.
*>
fn String? write_bunny_hood_speed_patch(Allocator allocator, String seed_folder, BunnyHoodSpeedMultiplier multiplier)
{
	BunnyHoodSpeedCode code_bytes = multiplier_code_bytes(multiplier);
	ExecutableByteReplacement[2] replacements = bunny_hood_speed_replacements(&code_bytes);
	return write_executable_patch(allocator, seed_folder, &replacements);
}

<*
 Writes one IPS32 file of `replacements` (every code patch the seed has: the Bunny Hood's, the Hardcore ones,
 hardcore) into `seed_folder`/exefs (made if missing). Why one file: the emulators read one patch file per executable,
 named by its build ID. Returns the patch file's path, allocated with `allocator`.
*>
fn String? write_executable_patch(Allocator allocator, String seed_folder, ExecutableByteReplacement[] replacements)
{
	@pool()
	{
		String exefs_folder = fs::join(tmem, seed_folder, "exefs");
		fs::make_path(exefs_folder)!;
		char[] patch_file = build_ips32_patch_file(tmem, replacements)!;
		String patch_path = fs::join(allocator, exefs_folder, PATCH_FILE_NAME);
		if (catch write_failure = fs::write_all(patch_path, patch_file))
		{
			alloc::free(allocator, patch_path.ptr);
			return write_failure~;
		}
		return patch_path;
	};
}
