//! Bunny Hood Speed Boost (Quality of Life): a code patch for the game's executable (exefs/main) that makes child
//! Link run faster while he wears the Bunny Hood: 1.5x, 2.0x, 2.5x or 3.0x (the setting's choice).
//!
//! The patch is the IPS32 file a player shared as a mod ("Bunny Hood Speed Boost/exefs/<build id>.ips"), rebuilt
//! here from its instructions so the randomizer needs no file beside it. At 1.5x it is that file byte for byte;
//! another speed changes only the one instruction that loads the multiplier (`fmov s1, #<speed>`). The seed gets it as
//!     <seed folder>/exefs/E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips
//! the layout emulators and Longshot read ExeFS patches from: the file's name is the build ID of the main executable
//! it patches (game v1.1.1, gamecheck.known_versions). Longshot compiles the game's code ahead of time, so it applies
//! ExeFS patches only when it builds the game again (Longshot's game/mods.c), and only to a mod with a mod.toml (mod.json before Nightly 2026-12-01)
//! (a Nightly profile's seed folder has one: generator.zig). Emulators apply it at every start.
//!
//! What the two records change (offsets as IPS32 gives them: into the NSO file, its 0x100-byte header included):
//!   0x00934A90  one instruction: a call (bl) in the code that works out Link's running speed now calls the
//!               new code below instead of the game's function at 0x009353F0.
//!   0x03C46500  new code in unused space at the end of the code: it looks up the mask actor Link wears; when
//!               its name is "Armor_Child_Mask_Bunny" (the Bunny Hood) and its state bits (& 0x1FFF000) are
//!               0x1FF0000, the speed in s0 is multiplied by the chosen speed. It then releases the reference it took and
//!               jumps on to the game's own function at 0x009353F0, which the call reached before.
//!               (Read from the disassembly; which value s0 holds is the patch author's knowledge, not checked.)
//!
//! Nothing here changes where items are: the setting is a Quality of Life option only.

const std = @import("std");
const fsmod = @import("../core/fs.zig");
const Allocator = std.mem.Allocator;
const Fs = fsmod.Fs;

/// The build ID of the game's main executable (v1.1.1) the patch is written for: the IPS file's name.
pub const patched_executable_build_id = "E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348";

/// The patch file's name in the seed's exefs folder.
pub const patch_file_name = patched_executable_build_id ++ ".ips";

/// One run of bytes the patch writes into the executable.
pub const ExecutableByteReplacement = struct {
    /// where, as IPS32 counts it (NSO file offset, header included)
    nso_file_offset: u32,
    replacement_bytes: []const u8,
};

/// AArch64 instructions as the executable stores them (little-endian words), as bytes.
fn instructionBytes(comptime instruction_words: []const u32) [instruction_words.len * 4]u8 {
    var bytes: [instruction_words.len * 4]u8 = undefined;
    for (instruction_words, 0..) |word, index| std.mem.writeInt(u32, bytes[index * 4 ..][0..4], word, .little);
    return bytes;
}

/// How much faster the Bunny Hood makes child Link: the setting's options ("1.5" ... "3.0"; "off" is no patch).
pub const BunnyHoodSpeedMultiplier = enum {
    one_and_a_half_times,
    two_times,
    two_and_a_half_times,
    three_times,

    /// The multiplier for the setting's value, or null for "off" (or anything that isn't an option).
    pub fn fromSettingValue(setting_value: []const u8) ?BunnyHoodSpeedMultiplier {
        if (std.mem.eql(u8, setting_value, "1.5")) return .one_and_a_half_times;
        if (std.mem.eql(u8, setting_value, "2.0")) return .two_times;
        if (std.mem.eql(u8, setting_value, "2.5")) return .two_and_a_half_times;
        if (std.mem.eql(u8, setting_value, "3.0")) return .three_times;
        return null;
    }

    /// `fmov s1, #<multiplier>`: AArch64's 8-bit float immediate holds each of these exactly (imm8 0x78 for 1.5,
    /// 0x00 for 2.0, 0x04 for 2.5, 0x08 for 3.0, in bits 13-20; checked with LLVM's assembler).
    pub fn loadMultiplierInstruction(multiplier: BunnyHoodSpeedMultiplier) u32 {
        return switch (multiplier) {
            .one_and_a_half_times => 0x1E2F1001,
            .two_times => 0x1E201001,
            .two_and_a_half_times => 0x1E209001,
            .three_times => 0x1E211001,
        };
    }
};

/// The hook: `bl 0x03C46500` at 0x00934A90 (the call into the new code).
const speed_calculation_hook_bytes = instructionBytes(&.{0x94CC469C});

/// Which instruction of the new code loads the multiplier (the `fmov s1` below).
const load_multiplier_instruction_index = 27;

/// The new code at 0x03C46500, as the shared file has it (1.5x); addresses in the comments are NSO file offsets
/// like the IPS records'.
const shared_multiplier_code_bytes = instructionBytes(&.{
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
    0x1E2F1001, // fmov  s1, #1.5                    the boost (load_multiplier_instruction_index)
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
}) ++ "Armor_Child_Mask_Bunny\x00".*;

/// The new code with `multiplier`'s instruction in place.
pub const BunnyHoodSpeedCode = [shared_multiplier_code_bytes.len]u8;

pub fn multiplierCodeBytes(multiplier: BunnyHoodSpeedMultiplier) BunnyHoodSpeedCode {
    var code_bytes = shared_multiplier_code_bytes;
    std.mem.writeInt(u32, code_bytes[load_multiplier_instruction_index * 4 ..][0..4], multiplier.loadMultiplierInstruction(), .little);
    return code_bytes;
}

/// Every byte run of the patch, in the order the shared IPS file has them; points into `code_bytes`.
pub fn bunnyHoodSpeedReplacements(code_bytes: *const BunnyHoodSpeedCode) [2]ExecutableByteReplacement {
    return .{
        .{ .nso_file_offset = 0x00934A90, .replacement_bytes = &speed_calculation_hook_bytes },
        .{ .nso_file_offset = 0x03C46500, .replacement_bytes = code_bytes },
    };
}

pub const Ips32Error = error{ OutOfMemory, RecordTooLong, OffsetIsEndMarker };

const ips32_header = "IPS32";
const ips32_end_marker = "EEOF";

/// An IPS32 patch file of `replacements`: "IPS32", then per run a 4-byte big-endian offset, a 2-byte big-endian
/// length and the bytes, then "EEOF". Allocated with `allocator`.
pub fn buildIps32PatchFile(allocator: Allocator, replacements: []const ExecutableByteReplacement) Ips32Error![]u8 {
    var patch_file: std.ArrayList(u8) = .empty;
    errdefer patch_file.deinit(allocator);
    try patch_file.appendSlice(allocator, ips32_header);
    for (replacements) |replacement| {
        // why: a run at the end marker's own value would read as the end of the file
        if (replacement.nso_file_offset == std.mem.readInt(u32, ips32_end_marker, .big)) return error.OffsetIsEndMarker;
        // a length of 0 means a run-length record in IPS, so an empty run can't be written either
        if (replacement.replacement_bytes.len == 0 or replacement.replacement_bytes.len > std.math.maxInt(u16)) return error.RecordTooLong;
        var record_header: [6]u8 = undefined;
        std.mem.writeInt(u32, record_header[0..4], replacement.nso_file_offset, .big);
        std.mem.writeInt(u16, record_header[4..6], @intCast(replacement.replacement_bytes.len), .big);
        try patch_file.appendSlice(allocator, &record_header);
        try patch_file.appendSlice(allocator, replacement.replacement_bytes);
    }
    try patch_file.appendSlice(allocator, ips32_end_marker);
    return patch_file.toOwnedSlice(allocator);
}

/// The whole IPS32 file for `multiplier`, allocated with `allocator`.
pub fn buildBunnyHoodSpeedPatchFile(allocator: Allocator, multiplier: BunnyHoodSpeedMultiplier) Ips32Error![]u8 {
    const code_bytes = multiplierCodeBytes(multiplier);
    const replacements = bunnyHoodSpeedReplacements(&code_bytes);
    return buildIps32PatchFile(allocator, &replacements);
}

/// Writes the Bunny Hood Speed Boost patch for `multiplier` into `seed_folder`/exefs (made if missing). Returns the
/// patch file's path, allocated with `allocator`.
pub fn writeBunnyHoodSpeedPatch(allocator: Allocator, fs: Fs, seed_folder: []const u8, multiplier: BunnyHoodSpeedMultiplier) (Ips32Error || fsmod.FsError)![]u8 {
    const code_bytes = multiplierCodeBytes(multiplier);
    const replacements = bunnyHoodSpeedReplacements(&code_bytes);
    return writeExecutablePatch(allocator, fs, seed_folder, &replacements);
}

/// Writes one IPS32 file of `replacements` (every code patch the seed has: the Bunny Hood's, the Hardcore ones,
/// hardcore.zig) into `seed_folder`/exefs (made if missing). Why one file: the emulators read one patch file per
/// executable, named by its build ID. Returns the patch file's path, allocated with `allocator`.
pub fn writeExecutablePatch(allocator: Allocator, fs: Fs, seed_folder: []const u8, replacements: []const ExecutableByteReplacement) (Ips32Error || fsmod.FsError)![]u8 {
    const exefs_folder = try fsmod.join(allocator, &.{ seed_folder, "exefs" });
    defer allocator.free(exefs_folder);
    try fs.makePath(exefs_folder);
    const patch_file = try buildIps32PatchFile(allocator, replacements);
    defer allocator.free(patch_file);
    const patch_path = try fsmod.join(allocator, &.{ exefs_folder, patch_file_name });
    errdefer allocator.free(patch_path);
    try fs.writeAll(patch_path, patch_file);
    return patch_path;
}

// --------------------------------------------------------------------------------------------------------- tests

const testing = std.testing;

/// The shared mod's E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips, byte for byte (224 bytes).
const shared_mod_patch_file_hex =
    "495053333200934a9000049c46cc9403c4650000c77f2303d5fd7bbca9fd030091e00701a9e02300bde00316aa9ec42e97000400b40080" ++
    "0391e8a300911ece1c97e81740f9680300b4091140f9ca030010e90100b42b1540384c1540387f010c6b610100548cffff3509ad44b929" ++
    "311412ea3fa0523f010a6ba1000054e02340bd01102f1e0008211ee02300bde9c340393f050071e100005409b941b93f0500718b000054" ++
    "08e1069109008012080129b8e02340bde00741a9fd7bc4a8ff2303d591bb331741726d6f725f4368696c645f4d61736b5f42756e6e7900" ++
    "45454f46";

test "at 1.5x the rebuilt patch is the shared mod's IPS file byte for byte" {
    var expected: [shared_mod_patch_file_hex.len / 2]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, shared_mod_patch_file_hex);
    const patch_file = try buildBunnyHoodSpeedPatchFile(testing.allocator, .one_and_a_half_times);
    defer testing.allocator.free(patch_file);
    try testing.expectEqual(@as(usize, 224), patch_file.len);
    try testing.expectEqualSlices(u8, &expected, patch_file);
}

test "another speed changes only the instruction that loads the multiplier" {
    var shared: [shared_mod_patch_file_hex.len / 2]u8 = undefined;
    _ = try std.fmt.hexToBytes(&shared, shared_mod_patch_file_hex);
    // where that instruction is in the file: "IPS32", the hook's record (6 + 4 bytes), the code record's header (6)
    const instruction_position_in_file = 5 + 6 + 4 + 6 + load_multiplier_instruction_index * 4;
    const expected_instructions = [_]struct { multiplier: BunnyHoodSpeedMultiplier, instruction: u32 }{
        .{ .multiplier = .one_and_a_half_times, .instruction = 0x1E2F1001 }, // fmov s1, #1.5
        .{ .multiplier = .two_times, .instruction = 0x1E201001 }, // fmov s1, #2.0
        .{ .multiplier = .two_and_a_half_times, .instruction = 0x1E209001 }, // fmov s1, #2.5
        .{ .multiplier = .three_times, .instruction = 0x1E211001 }, // fmov s1, #3.0
    };
    for (expected_instructions) |expected| {
        const patch_file = try buildBunnyHoodSpeedPatchFile(testing.allocator, expected.multiplier);
        defer testing.allocator.free(patch_file);
        try testing.expectEqual(shared.len, patch_file.len);
        try testing.expectEqual(expected.instruction, std.mem.readInt(u32, patch_file[instruction_position_in_file..][0..4], .little));
        try testing.expectEqualSlices(u8, shared[0..instruction_position_in_file], patch_file[0..instruction_position_in_file]);
        try testing.expectEqualSlices(u8, shared[instruction_position_in_file + 4 ..], patch_file[instruction_position_in_file + 4 ..]);
    }
}

test "the setting's values name the multipliers; off is no patch" {
    try testing.expectEqual(@as(?BunnyHoodSpeedMultiplier, null), BunnyHoodSpeedMultiplier.fromSettingValue("off"));
    try testing.expectEqual(@as(?BunnyHoodSpeedMultiplier, .one_and_a_half_times), BunnyHoodSpeedMultiplier.fromSettingValue("1.5"));
    try testing.expectEqual(@as(?BunnyHoodSpeedMultiplier, .two_times), BunnyHoodSpeedMultiplier.fromSettingValue("2.0"));
    try testing.expectEqual(@as(?BunnyHoodSpeedMultiplier, .two_and_a_half_times), BunnyHoodSpeedMultiplier.fromSettingValue("2.5"));
    try testing.expectEqual(@as(?BunnyHoodSpeedMultiplier, .three_times), BunnyHoodSpeedMultiplier.fromSettingValue("3.0"));
    // every option of the setting but "off" has a multiplier
    const settings = @import("../settings/settings.zig");
    for (settings.spec(.bunny_hood_speed_boost).options) |option| {
        const is_off = std.mem.eql(u8, option.value, "off");
        try testing.expectEqual(is_off, BunnyHoodSpeedMultiplier.fromSettingValue(option.value) == null);
    }
}

/// The target of an AArch64 `bl`/`b` at `instruction_offset` (26-bit word offset, signed).
fn branchTarget(instruction_offset: u32, instruction_word: u32) u32 {
    const word_offset: i32 = @as(i32, @bitCast(instruction_word << 6)) >> 6;
    return @intCast(@as(i64, instruction_offset) + @as(i64, word_offset) * 4);
}

test "the hook calls the new code, and the new code returns to the function the hook replaced" {
    const code_bytes = multiplierCodeBytes(.three_times);
    const replacements = bunnyHoodSpeedReplacements(&code_bytes);
    const hook = replacements[0];
    const new_code = replacements[1];
    const hook_word = std.mem.readInt(u32, hook.replacement_bytes[0..4], .little);
    try testing.expectEqual(@as(u32, 0x94000000), hook_word & 0xFC000000); // bl
    try testing.expectEqual(new_code.nso_file_offset, branchTarget(hook.nso_file_offset, hook_word));
    // the last instruction (before the mask name) is a plain branch back into the game's own code
    const last_instruction_offset = new_code.replacement_bytes.len - "Armor_Child_Mask_Bunny\x00".len - 4;
    const last_word = std.mem.readInt(u32, new_code.replacement_bytes[last_instruction_offset..][0..4], .little);
    try testing.expectEqual(@as(u32, 0x14000000), last_word & 0xFC000000); // b
    try testing.expectEqual(@as(u32, 0x009353F0), branchTarget(new_code.nso_file_offset + @as(u32, @intCast(last_instruction_offset)), last_word));
    try testing.expect(std.mem.endsWith(u8, new_code.replacement_bytes, "Armor_Child_Mask_Bunny\x00"));
}

test "an IPS32 record that can't be written is refused" {
    const empty_run = [_]ExecutableByteReplacement{.{ .nso_file_offset = 0x10, .replacement_bytes = "" }};
    try testing.expectError(error.RecordTooLong, buildIps32PatchFile(testing.allocator, &empty_run));
    const at_end_marker = [_]ExecutableByteReplacement{.{ .nso_file_offset = 0x45454F46, .replacement_bytes = "x" }};
    try testing.expectError(error.OffsetIsEndMarker, buildIps32PatchFile(testing.allocator, &at_end_marker));
}

test "the patch is written to the seed's exefs folder under the executable's build ID" {
    var temporary_folder = testing.tmpDir(.{});
    defer temporary_folder.cleanup();
    const fs = Fs.init(testing.io);
    const seed_folder = try fsmod.join(testing.allocator, &.{ ".zig-cache", "tmp", &temporary_folder.sub_path, "GogglesOfTruth_BUNNY" });
    defer testing.allocator.free(seed_folder);
    const patch_path = try writeBunnyHoodSpeedPatch(testing.allocator, fs, seed_folder, .two_times);
    defer testing.allocator.free(patch_path);
    try testing.expect(std.mem.endsWith(u8, patch_path, "E0F3CCFAF50065AE4EA01EB5AEB13B1A45DA3348.ips"));
    const written = try fs.readAll(testing.allocator, patch_path);
    defer testing.allocator.free(written);
    const expected = try buildBunnyHoodSpeedPatchFile(testing.allocator, .two_times);
    defer testing.allocator.free(expected);
    try testing.expectEqualSlices(u8, expected, written);
}
