//! Hardcore options (Quality of Life tab, "Hardcore" card). Each one is its own switch:
//!
//!   Start With One Heart      the new save's life and max life start at one heart (save data defaults, applied in
//!                             gamedata.apply).
//!   Scarce Heart Drops        the drop tables that can drop a recovery heart drop one about a tenth as often
//!                             (`makeHeartDropsScarce`).
//!   Every Hit Costs a Heart Container, Shield Blocks Take Half Damage, Death Erases the Save: see their own
//!   sections.
//!
//! Life is counted in quarter hearts: PlayerStatus.Life starts at 12 in a new save (three hearts). The player's
//! Life/LifeGameDataSyncParam (Pack/Actor/Player_Base.pack) names the two save entries the life component keeps in
//! step with: LifeGameDataHash 0x31ab5580 (PlayerStatus.Life) and MaxLifeGameDataHash 0xfbe01da1, the max life, whose
//! name isn't known (the save data lists it by hash only, default 12).
//!
//! Heart drops. A drop table item (Drop/DropSubTable/*.bgyml in an actor's pack) drops a recovery heart when its
//! DropActorName is Obj_Heart, or when its Type is "Hp" (mm3 0x6f99542b, the game picks the heart itself; "Mp" is
//! 0x31a5056c, magic), or when its Type is "MostDepletedResource" and its MostDepletedResource list names Hp.
//! DropProbability is a percentage. The packs listed in `heart_drop_packs` are every pack whose drop tables hold such
//! an item with a chance above 0 (read from the decoded dump, 2026-12-07: 62 enemies, the pots, grass, crates,
//! rocks, trees, Ganon's Castle rubble and the Iron Knuckle chairs).

const std = @import("std");
const byml = @import("../formats/byml.zig");
const sarc = @import("../formats/sarc.zig");
const restbl_mod = @import("../formats/restbl.zig");
const world_mod = @import("../game/world.zig");
const patchset = @import("patchset.zig");
const bunny_hood_speed = @import("bunny_hood_speed.zig");
const evfl = @import("../formats/evfl.zig");
const ainb = @import("../formats/ainb.zig");
const byte_io = @import("../core/bytes.zig");
const flows = @import("flows.zig");
const hardcoresaves = @import("../platform/hardcoresaves.zig");
const Progress = @import("../core/Progress.zig");
const Allocator = std.mem.Allocator;
const PatchError = patchset.PatchError;

// ---------------------------------------------------------------------------------------- Start With One Heart

/// Quarter hearts in one heart.
pub const life_per_heart: i64 = 4;
/// The save entry of Link's current life (quarter hearts).
pub const current_life_flag = "PlayerStatus.Life";
/// The save entry of Link's max life (quarter hearts): Player_Base's LifeGameDataSyncParam MaxLifeGameDataHash. Only its
/// hash is known.
pub const max_life_flag_hash: u64 = 0xfbe01da1;
/// What a new save starts with when Start With One Heart is on.
pub const one_heart_start_life: i64 = life_per_heart;

// ------------------------------------------------------------------- Every Hit Costs a Heart Container (code)
//
// A code patch for the game's executable (game v1.1.1), in the same IPS32 file as the Bunny Hood's
// (bunny_hood_speed.zig: offsets are NSO file offsets, memory offset + 0x100). Read from the disassembly:
//
// The Life component's per-frame update (memory 0x49D8C0) takes the hits' damage off the life with
// `life = clamp(life - damage, 0, max)` in a `cas` at 0x49DCF8. The component keeps life in a holder at
// [component + 0x1C10] and max life in one at [component + 0x1C18], each with its value at +0x8; the player's are
// holders kept in step with the save data, whose +0xC is the save entry's hash (0x31AB5580 for the life; 0 for every
// other actor). After a successful `cas`, w10 is the life before and w12 the life after, and x19 is the component.
//
// The hook replaces the first instruction after the `cas`, `ldr x8, [x19, #0x1c10]` at 0x49DD04, with a call into new
// code in the unused space after the game's code (memory 0x3C46600; the Bunny Hood's code ends before 0x3C46500 +
// 0xE0). The new code does that load itself, and when the life went down and the component is the player's, lowers
// the max life by one heart and the life to the max. With one heart container (or less) left, the hit sets the life
// to 0, leaves the max alone, and sets the hit record's "max life at the hit" ([x19 + 0x1CAC]) to 0. Why: with the
// life at 0 the game takes its survive path (0x49ED04), which asks a handler (0x49D6B0 -> delegate 0x2F8DAA0 ->
// 0x2F8DAF0) how much life to give back. That is the full-health protection: a deadly hit taken at full health
// (the record's life before the hit, +0x1CA8, equal to its max at the hit, +0x1CAC, both filled per hit by
// 0x2E47DD0) gives a quarter heart back, so the last container's hit left 1/4 of a heart (0.8.9, in-game). Skipping
// the check in the hit's frame only delayed it (0x49DCC8 reaches it again on a later frame, the record unchanged).
// With the record's max at 0 the life before (at least 1) never equals it, so the protection gives nothing and Link
// dies as with any other deadly hit; the next hit writes the record again. Other "can't die now" states the handler
// knows (its named flags, a global setting) still apply, as in the vanilla game. Why never a max
// of 0: the first version lowered the max to 0 on the last hit, and the game crashed as Link died (Longshot, 0.8.9
// test seed FEAT089HARDHIT: a read at guest 0x150 in an AI worker, with a count of 0x3FFFFFD4 in x22, like a
// negative heart count). It only uses x8 (as the replaced load did) and x14-x16, which nothing reads after; the
// update saved its own return address, so the `bl` may change x30.
//
// The heart gauge (HUD) needs a second hook. It reads the life and max life from the save data each frame (its
// update at memory 0x17DE20; displayed life float at +0x750, target life +0x754, displayed max float +0x758, target
// max +0x75C). It only takes new targets while its displayed max equals its target max (0x17E364-0x17E378), and its
// displayed max only catches up with a changed target max when the displayed life equals the displayed max
// (0x2D83C4, at the end of its layout 0x2D7070), which is how the game adds a container: refill, then add. A max that
// went down while the gauge wasn't full was never caught up, so the removed heart stayed half drawn (white) and the
// gauge ignored every later life change (0.8.9, in-game). The hook replaces `str w9, [x19, #0x75c]` (target max =
// the save's max) at 0x17E380 with a branch to new code after the container-loss code (memory 0x3C46660), which does
// that store and the game's next three instructions (the displayed life starts from the old target life when the
// life changed), then, when the new max is lower than the displayed max, sets the displayed max to it at once and
// keeps the displayed life no higher, and branches back to 0x17DFF8 as the game's code does. The layout then draws
// the new number of hearts. A drain down to the new max isn't animated (12/12 -> 8/8 just shows 8/8); damage below
// it still drains.
//
// Tested in-game (0.8.9): hits, the heart bar and the last container's hit. Not tested: whether the save keeps the lower max life (the update writes both holders back to the save data
// on the life > 0 path when the player's sync mode is 1 or 2, not checked), and burns, falls and drowning count as
// hits too (they lower the life the same way). Several hits in one frame cost one container.

/// The replaced instruction: `ldr x8, [x19, #0x1c10]` at NSO file offset 0x0049DE04.
pub const damage_hook_nso_file_offset: u32 = 0x0049DE04;
pub const damage_hook_original_instruction: u32 = 0xF94E0A68;
/// `bl 0x3C46600` (memory) from memory 0x49DD04.
pub const damage_hook_call_instruction: u32 = 0x94DEA23F;
/// Where the new code goes: memory 0x3C46600.
pub const container_loss_code_nso_file_offset: u32 = 0x03C46700;

const container_loss_hook_bytes = instructionBytes(&.{damage_hook_call_instruction});

/// The new code (assembled with LLVM, checked with llvm-objdump).
const container_loss_code_bytes = instructionBytes(&.{
    0xF94E0A68, //      ldr  x8, [x19, #0x1c10]     the life holder (the replaced instruction)
    0xB40002C8, //      cbz  x8, done
    0x6B0A019F, //      cmp  w12, w10               did the life go down?
    0x5400028A, //      b.ge done
    0xB9400D0E, //      ldr  w14, [x8, #0xc]        the save entry it is kept in step with
    0x528AB00F, //      mov  w15, #0x5580
    0x72A6356F, //      movk w15, #0x31ab, lsl #16  PlayerStatus.Life's hash: the player
    0x6B0F01DF, //      cmp  w14, w15
    0x540001E1, //      b.ne done
    0xF94E0E6E, //      ldr  x14, [x19, #0x1c18]    the max life holder
    0xB40001AE, //      cbz  x14, done
    0xB94009CF, //      ldr  w15, [x14, #0x8]
    0x710011FF, //      cmp  w15, #4                one heart container or less left?
    0x5400010D, //      b.le last_heart
    0x510011EF, //      sub  w15, w15, #4           one heart less
    0xB90009CF, //      str  w15, [x14, #0x8]
    0xB9400910, //      ldr  w16, [x8, #0x8]
    0x6B0F021F, //      cmp  w16, w15
    0x1A90C1F0, //      csel w16, w15, w16, gt      the life no more than the max
    0xB9000910, //      str  w16, [x8, #0x8]
    0xD65F03C0, //      ret
    0xB900091F, // last_heart: str wzr, [x8, #0x8]  the hit kills; the max stays at one heart
    0xB91CAE7F, //      str  wzr, [x19, #0x1cac]    the hit record: not a hit at full health (no 1/4 kept)
    0xD65F03C0, // done: ret
});

/// The heart gauge's replaced instruction: `str w9, [x19, #0x75c]` at memory 0x17E380.
pub const gauge_hook_nso_file_offset: u32 = 0x0017E480;
pub const gauge_hook_original_instruction: u32 = 0xB9075E69;
/// `b 0x3C46660` (memory) from memory 0x17E380.
pub const gauge_hook_branch_instruction: u32 = 0x14EB20B8;
/// Where the gauge's new code goes: memory 0x3C46660, right after the container-loss code.
pub const gauge_max_code_nso_file_offset: u32 = 0x03C46760;

const gauge_hook_bytes = instructionBytes(&.{gauge_hook_branch_instruction});

/// The gauge's new code (assembled with LLVM, checked with llvm-objdump).
const gauge_max_code_bytes = instructionBytes(&.{
    0xB9075E69, //      str   w9, [x19, #0x75c]     target max = the save's max (the replaced instruction)
    0x6B15011F, //      cmp   w8, w21               the game's next three: when the life changed,
    0x54000060, //      b.eq  max_check
    0x1E2202A0, //      scvtf s0, w21               the displayed life starts from the old target life
    0xBD075260, //      str   s0, [x19, #0x750]
    0x1E220121, // max_check: scvtf s1, w9          the new max
    0xBD475A62, //      ldr   s2, [x19, #0x758]     the displayed max
    0x1E222020, //      fcmp  s1, s2
    0x540000CA, //      b.ge  back                  not lower: as the game does
    0xBD075A61, //      str   s1, [x19, #0x758]     displayed max = the new max at once
    0xBD475262, //      ldr   s2, [x19, #0x750]
    0x1E212040, //      fcmp  s2, s1
    0x5400004D, //      b.le  back
    0xBD075261, //      str   s1, [x19, #0x750]     displayed life no higher than it
    0x1714DE58, // back: b 0x17DFF8                 where the game's code goes next
});

fn instructionBytes(comptime instruction_words: []const u32) [instruction_words.len * 4]u8 {
    var bytes: [instruction_words.len * 4]u8 = undefined;
    for (instruction_words, 0..) |word, index| std.mem.writeInt(u32, bytes[index * 4 ..][0..4], word, .little);
    return bytes;
}

/// The byte runs of the Every Hit Costs a Heart Container patch.
pub fn containerLossReplacements() [4]bunny_hood_speed.ExecutableByteReplacement {
    return .{
        .{ .nso_file_offset = damage_hook_nso_file_offset, .replacement_bytes = &container_loss_hook_bytes },
        .{ .nso_file_offset = container_loss_code_nso_file_offset, .replacement_bytes = &container_loss_code_bytes },
        .{ .nso_file_offset = gauge_hook_nso_file_offset, .replacement_bytes = &gauge_hook_bytes },
        .{ .nso_file_offset = gauge_max_code_nso_file_offset, .replacement_bytes = &gauge_max_code_bytes },
    };
}

// ------------------------------------------------------------------------------- Shield Blocks Take Half Damage
//
// A hit Link blocks with his shield costs no life in the game. With this on it costs half a heart (2 quarters).
//
// Where (read from the code, 0.8.9): each frame the life component (LC) has its hit receiver (LC + 0x88, at
// 0x3819B0) go through the hits it got, and for each one the guard check 0x384600 (x0 = the hit receiver) writes how
// the shield took it to its result + 0x58: 1 GuardSuccessNoReaction, 3 GuardSuccess, 6 GuardJustSuccess (the
// GuardResult enum's order; 0 none, 2 dodge, 5 guard break are written elsewhere). All three successes are written
// by one instruction, 0x384800 (str w9, [x8, #0x58]), reached from 0x3847A0, 0x3847F8, 0x3848B4 and 0x3848C4. A
// blocked hit adds nothing to the damage the Life update applies, so it never reaches the Every Hit Costs a Heart
// Container hook: a block costs no container.
//
// The hook replaces that instruction with a bl to the new code, which does the store itself, then (the hit receiver
// saved at [sp + 8] by 0x384698) takes the life holder at LC + 0x1C10 (receiver + 0x1B88, the one the container
// code uses), checks it is the player's (its hash at + 0xC is PlayerStatus.Life, as an enemy's shield blocks go
// through here too) and lowers the life by 2, not below 0, with the same cas loop the game uses. A life of 0 is
// then a death on the next Life update, as any deadly hit (the full-health protection needs a hit's damage, which
// a block has none of). x9 to x13 and the flags are free there (the function only reloads saved registers after
// it, and x30 was saved by its prologue).
// Not tested in-game: whether an attack that keeps touching the shield (a flame, a beam) is checked once or every
// frame (each check costs 2 quarters).

/// The guard check's store of a successful block (memory 0x384800), as an NSO file offset.
pub const shield_block_hook_nso_file_offset: u32 = 0x00384900;
/// The game's instruction there: str w9, [x8, #0x58].
pub const shield_block_original_word: u32 = 0xB9005909;
/// bl 0x3C466A0 (the new code).
pub const shield_block_hook_word: u32 = 0x94E307A8;
/// The new code (memory 0x3C466A0, right after the heart bar code), as an NSO file offset.
pub const shield_block_code_nso_file_offset: u32 = 0x03C467A0;
/// Life (quarter hearts) a blocked hit costs.
pub const shield_block_life_cost: u32 = 2;

const shield_block_hook_bytes = instructionBytes(&.{shield_block_hook_word});
const shield_block_code_bytes = instructionBytes(&.{
    0xB9005909, //       str  w9, [x8, #0x58]        the game's store, done here
    0xF94007EA, //       ldr  x10, [sp, #0x8]        the hit receiver (LC + 0x88)
    0xB400020A, //       cbz  x10, done
    0xF94DC54A, //       ldr  x10, [x10, #0x1b88]    the life holder (LC + 0x1C10)
    0xB40001CA, //       cbz  x10, done
    0xB9400D4B, //       ldr  w11, [x10, #0xc]       its save data hash
    0x528AB00C, //       mov  w12, #0x5580
    0x72A6356C, //       movk w12, #0x31ab, lsl #16  PlayerStatus.Life: Link's, not an enemy's
    0x6B0C017F, //       cmp  w11, w12
    0x54000121, //       b.ne done
    0x9100214A, //       add  x10, x10, #0x8         the life
    0xB940014B, // 1:    ldr  w11, [x10]
    0x7100096C, //       subs w12, w11, #2           half a heart (shield_block_life_cost)
    0x1A8CB3EC, //       csel w12, wzr, w12, lt      not below 0
    0x2A0B03ED, //       mov  w13, w11
    0x88AD7D4C, //       cas  w13, w12, [x10]
    0x6B0B01BF, //       cmp  w13, w11
    0x54FFFF41, //       b.ne 1b                     changed meanwhile: again
    0xD65F03C0, // done: ret
});

// With Every Hit Costs a Heart Container on too, a heart that blocks empty is a container lost, like a hit's (asked
// for in 0.8.9: two blocks of a full heart cost its container). The code is the one above plus a container check
// after the life went down: when the block emptied a heart (fewer hearts with some life in them: ceil(old / 4) >
// ceil(new / 4)), the max life (the max holder at LC + 0x1C18, receiver + 0x1B90, as the container code uses) goes
// down by one heart; the life stays. A block that leaves 0 life is a death, and the max is left as it is (as the
// container code does for the last heart). Only the heart this block emptied goes, so a container another hurt left
// empty isn't taken with it. x14 and x15 are free there too.

const shield_block_container_loss_code_bytes = instructionBytes(&.{
    0xB9005909, //       str  w9, [x8, #0x58]        the game's store, done here
    0xF94007EA, //       ldr  x10, [sp, #0x8]        the hit receiver (LC + 0x88)
    0xB400038A, //       cbz  x10, done
    0xF94DC94E, //       ldr  x14, [x10, #0x1b90]    the max life holder (LC + 0x1C18)
    0xF94DC54A, //       ldr  x10, [x10, #0x1b88]    the life holder (LC + 0x1C10)
    0xB400032A, //       cbz  x10, done
    0xB9400D4B, //       ldr  w11, [x10, #0xc]       its save data hash
    0x528AB00C, //       mov  w12, #0x5580
    0x72A6356C, //       movk w12, #0x31ab, lsl #16  PlayerStatus.Life: Link's, not an enemy's
    0x6B0C017F, //       cmp  w11, w12
    0x54000281, //       b.ne done
    0x9100214A, //       add  x10, x10, #0x8         the life
    0xB940014B, // 1:    ldr  w11, [x10]
    0x7100096C, //       subs w12, w11, #2           half a heart (shield_block_life_cost)
    0x1A8CB3EC, //       csel w12, wzr, w12, lt      not below 0
    0x2A0B03ED, //       mov  w13, w11
    0x88AD7D4C, //       cas  w13, w12, [x10]
    0x6B0B01BF, //       cmp  w13, w11
    0x54FFFF41, //       b.ne 1b                     changed meanwhile: again
    0xB400016E, //       cbz  x14, done
    0x3400014C, //       cbz  w12, done              dead: the max stays
    0x11000D6B, //       add  w11, w11, #3
    0x53027D6B, //       lsr  w11, w11, #2           hearts with life before
    0x11000D8D, //       add  w13, w12, #3
    0x53027DAD, //       lsr  w13, w13, #2           and after
    0x6B0D017F, //       cmp  w11, w13
    0x54000080, //       b.eq done                   no heart emptied
    0xB94009CF, //       ldr  w15, [x14, #0x8]
    0x510011EF, //       sub  w15, w15, #4           one heart container less
    0xB90009CF, //       str  w15, [x14, #0x8]
    0xD65F03C0, // done: ret
});

/// The byte runs of the Shield Blocks Take Half Damage patch; `blocks_cost_containers` (Every Hit Costs a Heart
/// Container on too) makes a heart that blocks empty cost its container.
pub fn shieldBlockReplacements(blocks_cost_containers: bool) [2]bunny_hood_speed.ExecutableByteReplacement {
    const code_bytes: []const u8 = if (blocks_cost_containers) &shield_block_container_loss_code_bytes else &shield_block_code_bytes;
    return .{
        .{ .nso_file_offset = shield_block_hook_nso_file_offset, .replacement_bytes = &shield_block_hook_bytes },
        .{ .nso_file_offset = shield_block_code_nso_file_offset, .replacement_bytes = code_bytes },
    };
}

// ------------------------------------------------------------------------------------------ Scarce Heart Drops

/// The drop type the game fills with a recovery heart ("Hp").
pub const heart_drop_type_hash: u32 = 0x6f99542b;
/// The drop type that drops whichever listed resource Link is lowest on.
pub const most_depleted_resource_type_hash: u32 = 0x7e72ece1;
/// An item that names its actor drops a heart when it names Obj_Heart's ActorParam.
pub const heart_actor_param_part = "/Obj_Heart.engine__actor__ActorParam";
/// How much rarer heart drops get: a chance of p percent becomes p / 10 (at least 1 percent, so none goes away).
pub const heart_drop_chance_divisor: i64 = 10;

/// Every pack whose drop tables can drop a recovery heart (see the header).
pub const heart_drop_packs = [_][]const u8{
    "Pack/Actor/Enemy_Amos.pack.zs",
    "Pack/Actor/Enemy_BabyDodongo.pack.zs",
    "Pack/Actor/Enemy_Beamos.pack.zs",
    "Pack/Actor/Enemy_Beamos_For_High_Place.pack.zs",
    "Pack/Actor/Enemy_Biri.pack.zs",
    "Pack/Actor/Enemy_Bubble_Blue.pack.zs",
    "Pack/Actor/Enemy_Bubble_Green.pack.zs",
    "Pack/Actor/Enemy_Bubble_Green_Big.pack.zs",
    "Pack/Actor/Enemy_Bubble_Red.pack.zs",
    "Pack/Actor/Enemy_Bubble_White.pack.zs",
    "Pack/Actor/Enemy_Dinolfos.pack.zs",
    "Pack/Actor/Enemy_DungeonBoss_Gohma_Egg.pack.zs",
    "Pack/Actor/Enemy_Floormaster.pack.zs",
    "Pack/Actor/Enemy_Floormaster_Truth.pack.zs",
    "Pack/Actor/Enemy_Freezard.pack.zs",
    "Pack/Actor/Enemy_Freezard_Fixed.pack.zs",
    "Pack/Actor/Enemy_Gibdo.pack.zs",
    "Pack/Actor/Enemy_Gohma_Egg.pack.zs",
    "Pack/Actor/Enemy_Gohma_Larva.pack.zs",
    "Pack/Actor/Enemy_Guay.pack.zs",
    "Pack/Actor/Enemy_Guay_Fixed.pack.zs",
    "Pack/Actor/Enemy_Guay_Flock.pack.zs",
    "Pack/Actor/Enemy_Keese.pack.zs",
    "Pack/Actor/Enemy_Keese_Fire.pack.zs",
    "Pack/Actor/Enemy_Keese_Ice.pack.zs",
    "Pack/Actor/Enemy_Keese_Truth.pack.zs",
    "Pack/Actor/Enemy_Leever.pack.zs",
    "Pack/Actor/Enemy_Leever_Fixed.pack.zs",
    "Pack/Actor/Enemy_MiddleBoss_BigOcto.pack.zs",
    "Pack/Actor/Enemy_MiddleBoss_FlareDancer.pack.zs",
    "Pack/Actor/Enemy_Moblin_Club.pack.zs",
    "Pack/Actor/Enemy_Octorok.pack.zs",
    "Pack/Actor/Enemy_Peahat.pack.zs",
    "Pack/Actor/Enemy_Peahat_AircraftCarrier.pack.zs",
    "Pack/Actor/Enemy_Peahat_Larva_Independent.pack.zs",
    "Pack/Actor/Enemy_Poe_Amy.pack.zs",
    "Pack/Actor/Enemy_Poe_Beth.pack.zs",
    "Pack/Actor/Enemy_Poe_Joelle.pack.zs",
    "Pack/Actor/Enemy_Poe_SistersBase.pack.zs",
    "Pack/Actor/Enemy_ReDead.pack.zs",
    "Pack/Actor/Enemy_ReDead_AlwaysRespawn.pack.zs",
    "Pack/Actor/Enemy_Scrub_Mad.pack.zs",
    "Pack/Actor/Enemy_Shabom.pack.zs",
    "Pack/Actor/Enemy_Shabom_AlwaysRespawn.pack.zs",
    "Pack/Actor/Enemy_ShellBlade.pack.zs",
    "Pack/Actor/Enemy_Skulltula.pack.zs",
    "Pack/Actor/Enemy_Skulltula_Truth.pack.zs",
    "Pack/Actor/Enemy_Skullwalltula.pack.zs",
    "Pack/Actor/Enemy_Spike.pack.zs",
    "Pack/Actor/Enemy_Stalchild.pack.zs",
    "Pack/Actor/Enemy_Stalfos.pack.zs",
    "Pack/Actor/Enemy_Stalfos_AlwaysRespawn.pack.zs",
    "Pack/Actor/Enemy_Stalfos_ForChild.pack.zs",
    "Pack/Actor/Enemy_Stinger.pack.zs",
    "Pack/Actor/Enemy_Stinger_UnderWater.pack.zs",
    "Pack/Actor/Enemy_Tailpasaran.pack.zs",
    "Pack/Actor/Enemy_Tektite_Blue.pack.zs",
    "Pack/Actor/Enemy_Tektite_Red.pack.zs",
    "Pack/Actor/Enemy_TorchSlug.pack.zs",
    "Pack/Actor/Enemy_TrickyDoor.pack.zs",
    "Pack/Actor/Enemy_TrickyDoor_SpiritTemple.pack.zs",
    "Pack/Actor/Enemy_Wallmaster.pack.zs",
    "Pack/Actor/Land_Tree_Base_M.pack.zs",
    "Pack/Actor/Obj_BrokenBox_A_01.pack.zs",
    "Pack/Actor/Obj_BrokenBox_A_01_Dream.pack.zs",
    "Pack/Actor/Obj_BrokenBox_A_03.pack.zs",
    "Pack/Actor/Obj_GanonCastle_BrokenRubble_A_01.pack.zs",
    "Pack/Actor/Obj_GanonCastle_BrokenRubble_A_02.pack.zs",
    "Pack/Actor/Obj_GanonCastle_BrokenRubble_A_03.pack.zs",
    "Pack/Actor/Obj_GanonCastle_BrokenRubble_A_04.pack.zs",
    "Pack/Actor/Obj_GanonCastle_BrokenRubble_A_05.pack.zs",
    "Pack/Actor/Obj_Gerudo_PalmFruit_A_01.pack.zs",
    "Pack/Actor/Obj_Gerudo_PalmTree_A_01.pack.zs",
    "Pack/Actor/Obj_InsideGanonCastle_IronKnuckle_Chair_A_01.pack.zs",
    "Pack/Actor/Obj_IronKnuckle_Chair_A_01.pack.zs",
    "Pack/Actor/Obj_IronKnuckle_Chair_A_02.pack.zs",
    "Pack/Actor/Obj_IronKnuckle_Pillar_A_01.pack.zs",
    "Pack/Actor/Obj_Kokiri_Beehive_A_01.pack.zs",
    "Pack/Actor/Obj_LiftRock_A_01.pack.zs",
    "Pack/Actor/Obj_Plant_Grass_A_01.pack.zs",
    "Pack/Actor/Obj_Plant_Grass_A_01_Respawn.pack.zs",
    "Pack/Actor/Obj_Pot_A_01.pack.zs",
    "Pack/Actor/Obj_Pot_A_02.pack.zs",
    "Pack/Actor/Obj_Pot_A_02_Respawn.pack.zs",
    "Pack/Actor/Obj_Pot_A_03.pack.zs",
    "Pack/Actor/Obj_Pot_A_03_Dream.pack.zs",
    "Pack/Actor/Obj_Pot_A_04.pack.zs",
    "Pack/Actor/Obj_Pot_A_05.pack.zs",
    "Pack/Actor/Obj_Pot_A_05_Dream.pack.zs",
    "Pack/Actor/Obj_Pot_A_05_Respawn.pack.zs",
    "Pack/Actor/Obj_Pot_A_06.pack.zs",
    "Pack/Actor/Obj_Pot_A_06_Dream.pack.zs",
    "Pack/Actor/Obj_Pot_A_07.pack.zs",
    "Pack/Actor/Obj_Pot_A_07_Respawn.pack.zs",
    "Pack/Actor/Obj_Pot_A_08.pack.zs",
    "Pack/Actor/Obj_Pot_A_08_Respawn.pack.zs",
    "Pack/Actor/Obj_Tree_A_01.pack.zs",
    "Pack/Actor/Obj_Tree_A_02.pack.zs",
    "Pack/Actor/Obj_Tree_Tutorial_A_01.pack.zs",
    "Pack/Actor/SpawnDropsPeriodically.pack.zs",
    "Pack/FoliageDropParam.pack.zs",
};

/// The rarer chance (percent) for a heart drop's chance `original_chance_percent`: a tenth of it, rounded, and never
/// below 1 percent for a drop that could happen before (0 stays 0).
pub fn scarceHeartDropChance(original_chance_percent: i64) i64 {
    if (original_chance_percent <= 0) return original_chance_percent;
    const rounded_tenth = @divFloor(original_chance_percent + @divFloor(heart_drop_chance_divisor, 2), heart_drop_chance_divisor);
    return @max(1, rounded_tenth);
}

/// Does drop table item `item` drop a recovery heart? (See the header for the three ways.)
pub fn dropItemGivesHeart(item: *const byml.Dict) bool {
    if (item.getString("DropActorName")) |actor_param| {
        if (std.mem.indexOf(u8, actor_param, heart_actor_param_part) != null) return true;
    }
    const drop_type = item.getInt("Type") orelse return false;
    if (drop_type == heart_drop_type_hash) return true;
    if (drop_type != most_depleted_resource_type_hash) return false;
    const listed_resources = item.getArray("MostDepletedResource") orelse return false;
    for (listed_resources.items.items) |resource| {
        if ((resource.asInt() orelse continue) == heart_drop_type_hash) return true;
    }
    return false;
}

/// Lowers the chance of every heart-dropping item of drop table `table`. Returns how many items changed.
pub fn makeDropTableHeartsScarce(allocator: Allocator, table: *byml.Dict) PatchError!usize {
    const items = table.getArray("Items") orelse return 0;
    var changed_items: usize = 0;
    for (items.items.items) |item_value| {
        const item = item_value.asDict() orelse continue;
        if (!dropItemGivesHeart(item)) continue;
        const chance_value = item.get("DropProbability") orelse continue;
        const original_chance: i64 = @intCast(chance_value.asInt() orelse continue);
        const scarce_chance = scarceHeartDropChance(original_chance);
        if (scarce_chance == original_chance) continue;
        try item.put(allocator, "DropProbability", chance_value.sameIntType(scarce_chance));
        changed_items += 1;
    }
    return changed_items;
}

fn isDropTableFile(name_in_pack: []const u8) bool {
    return std.mem.startsWith(u8, name_in_pack, "Drop/") and std.mem.endsWith(u8, name_in_pack, ".bgyml");
}

/// Scarce Heart Drops: rewrites the drop tables of every pack in `heart_drop_packs` so heart drops are about a tenth
/// as likely. A pack this game doesn't have is skipped (the log says so). The resource size table gets bigger entries
/// for drop tables that grew.
pub fn makeHeartDropsScarce(world: *world_mod.World, patches: *patchset.PatchSet, resource_sizes: *restbl_mod.Restbl, progress: *Progress) PatchError!void {
    const allocator = patches.allocator;
    var changed_packs: usize = 0;
    var changed_items_total: usize = 0;
    // why: the same drop table file (by its name inside the pack) is in many packs and has one resource size entry,
    // which must be raised only once, by its biggest growth
    var raised_resource_sizes = std.StringHashMap(u32).init(allocator);
    for (heart_drop_packs) |pack_path| {
        if (!world.files.exists(pack_path)) {
            progress.log("warning: Scarce Heart Drops: {s} not in this game; its heart drops stay as they are", .{pack_path});
            continue;
        }
        const pack = try patches.read(pack_path);
        const files_in_pack = sarc.list(allocator, pack.data) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return progress.fail(error.InvalidData, "Scarce Heart Drops: {s} isn't a pack this version can read", .{pack_path}),
        };
        var replaced_files: std.ArrayList(sarc.NewFile) = .empty;
        for (files_in_pack.items) |file| {
            if (!isDropTableFile(file.name)) continue;
            const document = byml.load(allocator, file.data) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => continue,
            };
            const table = (document.root orelse continue).asDict() orelse continue;
            const changed_items = try makeDropTableHeartsScarce(allocator, table);
            if (changed_items == 0) continue;
            changed_items_total += changed_items;
            const new_table = try byml.dump(allocator, .{ .dict = table }, document.version, document.big_endian);
            replaced_files.append(allocator, .{ .name = file.name, .data = new_table }) catch return error.OutOfMemory;
            if (new_table.len > file.data.len) {
                const growth: u32 = @intCast(new_table.len - file.data.len);
                const previous_growth = raised_resource_sizes.get(file.name) orelse 0;
                if (growth > previous_growth) {
                    if (resource_sizes.get(file.name)) |listed_size| {
                        resource_sizes.set(file.name, listed_size - previous_growth + growth) catch return error.OutOfMemory;
                        raised_resource_sizes.put(file.name, growth) catch return error.OutOfMemory;
                    }
                }
            }
        }
        if (replaced_files.items.len == 0) continue;
        const new_pack = sarc.rebuild(allocator, pack.data, replaced_files.items, &.{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return progress.fail(error.InvalidData, "Scarce Heart Drops: {s} couldn't be rebuilt", .{pack_path}),
        };
        try patches.emitZs(pack_path, pack, new_pack);
        changed_packs += 1;
    }
    progress.log("Scarce Heart Drops: {d} heart drops made rarer in {d} packs", .{ changed_items_total, changed_packs });
    try makeLowLifeHeartBonusScarce(world, patches, progress);
}

// Low-life heart bonus. Besides each drop table's own chances, the game makes hearts likelier while Link's life is
// low (read from the code, 0.8.9): after a drop that wasn't a heart, from a table with an "Hp" item, it adds
// AddProbability to every Hp item's chance and a random BadLuckValueMedian +- BadLuckValueUpperAndLowerLimit to a
// "bad luck" count; at 100 the next such table drops a heart for sure (a heart drop resets both). The numbers are
// in GameParameter/DropGlobalParam (DropLotteryMasterData, DepletedInfoData1 when the life is quite low, else
// DepletedInfoData2 when a bit low), per resource, keyed by its hash. Dividing them by 10 too keeps hearts at about a
// tenth of the game's rate also then (vanilla Hp: 30, 100 +- 50 and 10, 10 +- 10; scarce: 3, 10 +- 5 and 1, 1 +- 1).
//
// Why bytes and not the byml module: these two tables are hash-keyed dictionaries (BYML node 0x20), which
// formats/byml.zig doesn't read. The values are ints stored in their dictionary entries, so they are rewritten in
// place and the file keeps its size (no resource size change).

/// The game's global drop settings (a loose, uncompressed file).
pub const drop_global_param_path = "GameParameter/DropGlobalParam/Default.game__drop__DropGlobalParam.bgyml";
/// The two per-resource tables of the low-life bonus (see above).
pub const low_life_bonus_table_names = [_][]const u8{ "DepletedInfoData1", "DepletedInfoData2" };
/// The bonus numbers of a resource that are made a tenth.
pub const low_life_bonus_value_names = [_][]const u8{ "AddProbability", "BadLuckValueMedian", "BadLuckValueUpperAndLowerLimit" };

const byml_string_keyed_dictionary_node: u8 = 0xC1;
const byml_hash_keyed_dictionary_node: u8 = 0x20;
const byml_int_node: u8 = 0xD1;

/// Where a dictionary entry's value is: its node type, and the offset of its 4 value bytes (an inline value, or the
/// offset of a container).
const BymlValueSlot = struct {
    node_type: u8,
    slot_offset: usize,
};

/// The index of `key_name` in the BYML key table at `key_table_offset`, or null.
fn findBymlKeyIndex(data: []const u8, key_table_offset: usize, key_name: []const u8) byte_io.ReadError!?u32 {
    const key_count = (try byte_io.u32At(data, key_table_offset)) >> 8;
    var key_index: u32 = 0;
    while (key_index < key_count) : (key_index += 1) {
        const string_offset = try byte_io.u32At(data, key_table_offset + 4 + 4 * @as(usize, key_index));
        const key_string = try byte_io.cStringAt(data, key_table_offset + string_offset);
        if (std.mem.eql(u8, key_string, key_name)) return key_index;
    }
    return null;
}

/// The value of key `key_index` in the string-keyed dictionary at `dictionary_offset`, or null.
fn findBymlDictionaryValue(data: []const u8, dictionary_offset: usize, key_index: u32) byte_io.ReadError!?BymlValueSlot {
    const header = try byte_io.u32At(data, dictionary_offset);
    if (@as(u8, @truncate(header)) != byml_string_keyed_dictionary_node) return error.InvalidData;
    const entry_count = header >> 8;
    var entry: usize = 0;
    while (entry < entry_count) : (entry += 1) {
        const entry_offset = dictionary_offset + 4 + 8 * entry;
        const key_and_type = try byte_io.u32At(data, entry_offset);
        if ((key_and_type & 0xFFFFFF) == key_index) {
            return BymlValueSlot{ .node_type = @intCast(key_and_type >> 24), .slot_offset = entry_offset + 4 };
        }
    }
    return null;
}

/// The value of hash `key_hash` in the hash-keyed dictionary at `dictionary_offset` (entries of hash and value, then
/// one node type byte per entry), or null.
fn findBymlHashDictionaryValue(data: []const u8, dictionary_offset: usize, key_hash: u32) byte_io.ReadError!?BymlValueSlot {
    const header = try byte_io.u32At(data, dictionary_offset);
    if (@as(u8, @truncate(header)) != byml_hash_keyed_dictionary_node) return error.InvalidData;
    const entry_count: usize = header >> 8;
    var entry: usize = 0;
    while (entry < entry_count) : (entry += 1) {
        const entry_offset = dictionary_offset + 4 + 8 * entry;
        if ((try byte_io.u32At(data, entry_offset)) == key_hash) {
            const node_type = try byte_io.u8At(data, dictionary_offset + 4 + 8 * entry_count + entry);
            return BymlValueSlot{ .node_type = node_type, .slot_offset = entry_offset + 4 };
        }
    }
    return null;
}

/// The offset of the container `key_name` names in the string-keyed dictionary at `dictionary_offset`.
fn findBymlContainer(data: []const u8, key_table_offset: usize, dictionary_offset: usize, key_name: []const u8) byte_io.ReadError!usize {
    const key_index = (try findBymlKeyIndex(data, key_table_offset, key_name)) orelse return error.InvalidData;
    const slot = (try findBymlDictionaryValue(data, dictionary_offset, key_index)) orelse return error.InvalidData;
    return try byte_io.u32At(data, slot.slot_offset);
}

/// Divides the heart's low-life bonus numbers in DropGlobalParam bytes `global_drop_settings` by 10, in place (see
/// above). Returns how many numbers changed. error.InvalidData when the file isn't laid out as expected.
pub fn scaleLowLifeHeartBonus(global_drop_settings: []u8) byte_io.ReadError!usize {
    const data = global_drop_settings;
    // why only "YB": the game's files are little-endian; a big-endian file would need every read swapped
    if (data.len < 16 or !std.mem.eql(u8, data[0..2], "YB")) return error.InvalidData;
    const key_table_offset: usize = try byte_io.u32At(data, 4);
    const root_offset: usize = try byte_io.u32At(data, 12);
    const lottery_offset = try findBymlContainer(data, key_table_offset, root_offset, "DropLotteryMasterData");
    var changed_values: usize = 0;
    for (low_life_bonus_table_names) |table_name| {
        const table_offset = try findBymlContainer(data, key_table_offset, lottery_offset, table_name);
        const heart_slot = (try findBymlHashDictionaryValue(data, table_offset, heart_drop_type_hash)) orelse continue;
        if (heart_slot.node_type != byml_string_keyed_dictionary_node) return error.InvalidData;
        const heart_bonus_offset: usize = try byte_io.u32At(data, heart_slot.slot_offset);
        for (low_life_bonus_value_names) |value_name| {
            const key_index = (try findBymlKeyIndex(data, key_table_offset, value_name)) orelse continue;
            const slot = (try findBymlDictionaryValue(data, heart_bonus_offset, key_index)) orelse continue;
            if (slot.node_type != byml_int_node) return error.InvalidData;
            const original_value = try byte_io.i32At(data, slot.slot_offset);
            const scarce_value = scarceHeartDropChance(original_value);
            if (scarce_value == original_value) continue;
            byte_io.putI32(data, slot.slot_offset, @intCast(scarce_value));
            changed_values += 1;
        }
    }
    return changed_values;
}

/// Scarce Heart Drops, second part: the low-life heart bonus (see above). A game without the file, or with one laid
/// out otherwise, keeps its bonus (the log says so): the drop tables are still made scarce.
fn makeLowLifeHeartBonusScarce(world: *world_mod.World, patches: *patchset.PatchSet, progress: *Progress) PatchError!void {
    if (!world.files.exists(drop_global_param_path)) {
        progress.log("warning: Scarce Heart Drops: {s} not in this game; the low-life heart bonus stays as it is", .{drop_global_param_path});
        return;
    }
    const original = try patches.read(drop_global_param_path);
    const scarce_settings = patches.allocator.dupe(u8, original.data) catch return error.OutOfMemory;
    const changed_values = scaleLowLifeHeartBonus(scarce_settings) catch {
        progress.log("warning: Scarce Heart Drops: {s} isn't laid out as expected; the low-life heart bonus stays as it is", .{drop_global_param_path});
        return;
    };
    if (changed_values == 0) return;
    try patches.emit(drop_global_param_path, original.data, scarce_settings, null, false);
    progress.log("Scarce Heart Drops: {d} low-life heart bonus numbers made a tenth", .{changed_values});
}

// ---------------------------------------------------------------------------------------- Start With One Heart
//
// A new game's life doesn't come from the save defaults alone: Sequence/SetPouchAndStatusForGameStart.module.ainb
// sets PlayerStatus.Life and PlayerStatus.MaxLife to 12 (3 hearts) with two SeqOneShotSetGameDataInt nodes (constant
// input "Value" = 12) when a new game starts, after the defaults (0.8.9: the save defaults alone left 3 hearts
// in-game). Both constants become one heart.

pub const new_game_status_module = "Sequence/SetPouchAndStatusForGameStart.module.ainb";
/// The new game's life and max life in that module: 3 hearts.
const new_game_life_constant: i32 = 12;
/// Its two "Value" = 12 inputs: Life and MaxLife.
const new_game_life_constants_expected: usize = 2;

/// Gives a new game one heart: the life constants of the new-game status module (see above).
pub fn patchOneHeartNewGame(patches: *patchset.PatchSet, progress: *Progress) PatchError!void {
    const allocator = patches.allocator;
    const original = try patches.read(new_game_status_module);
    const value_offsets = ainb.constOffsets(allocator, original.data, "Value", new_game_life_constant) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return progress.fail(error.NotAsExpected, "Start With One Heart: {s} isn't readable", .{new_game_status_module}),
    };
    if (value_offsets.len != new_game_life_constants_expected) {
        return progress.fail(error.NotAsExpected, "Start With One Heart: {s} has {d} life constants of {d}, expected {d}", .{ new_game_status_module, value_offsets.len, new_game_life_constant, new_game_life_constants_expected });
    }
    const patched = allocator.dupe(u8, original.data) catch return error.OutOfMemory;
    for (value_offsets) |offset| byte_io.putI32(patched, offset, @intCast(one_heart_start_life));
    try patches.emit(new_game_status_module, original.data, patched, null, false);
    progress.log("Start With One Heart: a new game starts with one heart", .{});
}

// ---------------------------------------------------------------------------------------- Death Erases the Save
//
// The game can't delete a save slot, and nothing it knows at the moment of death reaches a slot (0.8.9, in-game: its
// autosaves are refused during Game Over, and the Game Over save holds the game as it was at the last safety point,
// so neither a flag set then nor a fresh safety point got in). So the deleting is done by Goggles of Truth itself,
// outside the game (platform/hardcoresaves.zig, run by the in-game overlay and the window), and the game only tells
// it that Link died:
//
// 1. Game Over (Event/EventFlow/DmF_SY_GameOver): a fairy in a bottle no longer revives Link: each
//    EventQueryIsExistBottleTypeInPouch {BottleItem: 9} switch (9 is the fairy; case 0 = has one, which leads into
//    FairyRecovery) takes its "no fairy" way for both cases. Then, as the Game Over screen opens (after Event41's
//    wait), the dead flag is set and the death count (a new Int in the account's option.sav, not in a slot) goes up
//    by one. The game writes option.sav on the way back to the title screen (0.8.9, in-game: one file written after
//    each death, option.sav), and Goggles, seeing the count higher than the deaths it already handled, deletes the
//    seed's slots. (Before: the temporary save, GameSystemActor.EventSaveAndWaitTemporarySave, which the game didn't
//    write during Game Over either.) Both Game Over choices end in "Title": Continue (Event1, case 0 -> Event5
//    "Retry") would load a slot that is being deleted, so it goes to Event4 "Title" instead, and the quit check's No
//    (Event28, case 1) does too. No Game Over save is asked for (it would write a slot again).
// 2. A backstop for a save that has the flag anyway: loading a save (Sequence/AfterLoadSaveData.module.ainb) reserves
//    the boot event ShieldHylianNaviHintBootEvent when Sequence_IsRequestBootEventShieldHylianNaviHint is set, then
//    clears that flag. Both of its reads are pointed at the dead flag, so a dead save reserves that boot event (the
//    Hylian Shield's Navi hint after loading is lost with this on), which sets the flag again (the load cleared it)
//    and ends with the result "Title", back to the title screen.
//
// Not tested in-game yet: that the count reaches option.sav.

/// The save's "this run is over" flag (a new saved Bool), for the load backstop.
pub const save_is_dead_flag = hardcoresaves.dead_flag;
/// The account's death count (a new saved Int), the one Goggles follows.
pub const death_count_flag = hardcoresaves.death_count_flag;
/// option.sav (GameDataList MetaData.SaveDirectory[1]): written by the game on the way to the title screen.
pub const death_count_save_file_index: usize = 1;
pub const game_over_flow = "Event/EventFlow/DmF_SY_GameOver.bfevfl.zs";
pub const load_hook_module = "Sequence/AfterLoadSaveData.module.ainb";
pub const load_hook_boot_event_flow = "Event/EventFlow/ShieldHylianNaviHintBootEvent.bfevfl.zs";
const load_hook_original_flag = "Sequence_IsRequestBootEventShieldHylianNaviHint";
/// The two reads of the load hook's flag: the check and the clear after it.
const load_hook_flag_reads_expected: usize = 2;
const fairy_bottle_item: i64 = 9;

/// Changes the Game Over flow, the save-load hook and its boot event for Death Erases the Save (see above).
pub fn patchDeathErasesSave(patches: *patchset.PatchSet, progress: *Progress) PatchError!void {
    try patchGameOverFlow(patches, progress);
    try patchLoadHook(patches, progress);
    try patchLoadHookBootEvent(patches, progress);
    progress.log("Death Erases the Save: a death is counted for the overlay to put the saves back to the start of the run; fairies in bottles don't revive", .{});
}

fn switchCaseTarget(switch_event: *const evfl.SwitchEvent, case_value: u32) ?u16 {
    for (switch_event.cases.items) |case| if (case.value == case_value) return case.event;
    return null;
}

fn setSwitchCaseTarget(allocator: Allocator, switch_event: *evfl.SwitchEvent, case_value: u32, target: u16) PatchError!void {
    for (switch_event.cases.items) |*case| {
        if (case.value == case_value) {
            case.event = target;
            return;
        }
    }
    switch_event.cases.append(allocator, .{ .value = case_value, .event = target }) catch return error.OutOfMemory;
}

fn requireEvent(flowchart: *evfl.Flowchart, name: []const u8, progress: *Progress) PatchError!u16 {
    return flowchart.eventByName(name) orelse progress.fail(error.NotAsExpected, "Death Erases the Save: {s} has no {s}", .{ game_over_flow, name });
}

fn requireSwitch(flowchart: *evfl.Flowchart, index: u16, query: []const u8, progress: *Progress) PatchError!*evfl.SwitchEvent {
    const event = flowchart.event(index).?;
    if (event.kind != .switch_ or !std.mem.eql(u8, flowchart.queryName(event) orelse "", query)) {
        return progress.fail(error.NotAsExpected, "Death Erases the Save: {s} isn't the {s} switch", .{ event.name, query });
    }
    return &event.kind.switch_;
}

fn patchGameOverFlow(patches: *patchset.PatchSet, progress: *Progress) PatchError!void {
    const allocator = patches.allocator;
    const original = try patches.read(game_over_flow);
    var document = try flows.readFlow(allocator, original.data, game_over_flow, progress);
    const flowchart = try flows.expectFlowchart(&document, "DmF_SY_GameOver", progress);

    // 1. no fairy revive: every fairy-bottle switch goes the "no fairy" way (case 1) whatever the pouch holds
    var fairy_switches: usize = 0;
    for (flowchart.events.items) |*event| {
        if (event.kind != .switch_) continue;
        if (!std.mem.eql(u8, flowchart.queryName(event) orelse "", "EventQueryIsExistBottleTypeInPouch")) continue;
        const params = event.kind.switch_.params orelse continue;
        const bottle_item = (params.get("BottleItem") orelse continue).asInt() orelse continue;
        if (bottle_item != fairy_bottle_item) continue;
        const no_fairy_target = switchCaseTarget(&event.kind.switch_, 1) orelse
            return progress.fail(error.NotAsExpected, "Death Erases the Save: fairy check {s} has no 'no fairy' case", .{event.name});
        try setSwitchCaseTarget(allocator, &event.kind.switch_, 0, no_fairy_target);
        fairy_switches += 1;
    }
    if (fairy_switches == 0) return progress.fail(error.NotAsExpected, "Death Erases the Save: no fairy check in {s}", .{game_over_flow});

    // 2. mark the save dead and count the death, as the Game Over screen opens
    const before_screen = try requireEvent(flowchart, "Event41", progress);
    const wait_event = flowchart.event(before_screen).?;
    if (wait_event.kind != .action or !flowchart.isAction(wait_event, "GameSystemActor", "EventWait")) {
        return progress.fail(error.NotAsExpected, "Death Erases the Save: Event41 isn't the wait before the Game Over screen", .{});
    }
    const screen_opens = wait_event.kind.action.next;
    const add_int = try flows.requireAction(flowchart, allocator, "GameDataActor", "EventTriggerAddOrSubGameDataInt", progress);
    const count_death_params = try evfl.Container.from(allocator, &.{
        .{ .name = "GameDataName", .value = .{ .string = death_count_flag } },
        .{ .name = "Value", .value = .{ .int = 1 } },
        .{ .name = "Index", .value = .{ .int = -1 } },
    });
    const count_death = try flowchart.addEvent(allocator, evfl.makeAction("GoT_Hardcore_CountDeath", add_int, screen_opens, count_death_params));
    const set_bool = try flows.requireAction(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress);
    const mark_dead_params = try evfl.Container.from(allocator, &.{
        .{ .name = "GameDataName", .value = .{ .string = save_is_dead_flag } },
        .{ .name = "Index", .value = .{ .int = -1 } },
        .{ .name = "Value", .value = .{ .bool = true } },
    });
    const mark_dead = try flowchart.addEvent(allocator, evfl.makeAction("GoT_Hardcore_MarkDead", set_bool, count_death, mark_dead_params));
    flowchart.event(before_screen).?.kind.action.next = mark_dead;

    // 3. both Game Over choices go to the title
    const to_title = try requireEvent(flowchart, "Event4", progress);
    const screen_choice = try requireSwitch(flowchart, try requireEvent(flowchart, "Event1", progress), "EventQueryGameOverScreen", progress);
    try setSwitchCaseTarget(allocator, screen_choice, 0, to_title);
    const quit_check = try requireSwitch(flowchart, try requireEvent(flowchart, "Event28", progress), "EventQueryGameOverReturnTitleCheckScreen", progress);
    try setSwitchCaseTarget(allocator, quit_check, 1, to_title);

    const new_flow = try flows.writeBack(allocator, &document, game_over_flow, progress);
    try patches.emitZs(game_over_flow, original, new_flow);
}

fn patchLoadHook(patches: *patchset.PatchSet, progress: *Progress) PatchError!void {
    const original = try patches.read(load_hook_module);
    const repointed = ainb.repointStringConst(patches.allocator, original.data, "GameDataFullName", load_hook_original_flag, save_is_dead_flag) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return progress.fail(error.NotAsExpected, "Death Erases the Save: {s} isn't readable", .{load_hook_module}),
    };
    if (repointed.count != load_hook_flag_reads_expected) {
        return progress.fail(error.NotAsExpected, "Death Erases the Save: {s} reads {s} {d} times, expected {d}", .{ load_hook_module, load_hook_original_flag, repointed.count, load_hook_flag_reads_expected });
    }
    try patches.emit(load_hook_module, original.data, repointed.data, null, false);
}

fn patchLoadHookBootEvent(patches: *patchset.PatchSet, progress: *Progress) PatchError!void {
    const allocator = patches.allocator;
    const original = try patches.read(load_hook_boot_event_flow);
    var document = try flows.readFlow(allocator, original.data, load_hook_boot_event_flow, progress);
    const flowchart = try flows.expectFlowchart(&document, "ShieldHylianNaviHintBootEvent", progress);
    if (flowchart.entry_points.items.len != 1) return progress.fail(error.NotAsExpected, "Death Erases the Save: {s} isn't as expected", .{load_hook_boot_event_flow});

    try flows.ensureSystemActor(flowchart, allocator, "GameSystemActor", load_hook_boot_event_flow, progress);
    const set_result = try flows.requireAction(flowchart, allocator, "GameSystemActor", "EventSetEventResult", progress);
    const to_title_params = try evfl.Container.from(allocator, &.{
        .{ .name = "IsWaitEnd", .value = .{ .bool = true } },
        .{ .name = "EventResult", .value = .{ .string = "Title" } },
    });
    const to_title = try flowchart.addEvent(allocator, evfl.makeAction("GoT_Hardcore_ToTitle", set_result, evfl.NONE, to_title_params));
    const set_bool = try flows.requireAction(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress);
    const keep_dead_params = try evfl.Container.from(allocator, &.{
        .{ .name = "GameDataName", .value = .{ .string = save_is_dead_flag } },
        .{ .name = "Index", .value = .{ .int = -1 } },
        .{ .name = "Value", .value = .{ .bool = true } },
    });
    const keep_dead = try flowchart.addEvent(allocator, evfl.makeAction("GoT_Hardcore_KeepDead", set_bool, to_title, keep_dead_params));
    flowchart.entry_points.items[0].main_event = keep_dead;

    const new_flow = try flows.writeBack(allocator, &document, load_hook_boot_event_flow, progress);
    try patches.emitZs(load_hook_boot_event_flow, original, new_flow);
}

test "scarce heart drop chances" {
    try std.testing.expectEqual(@as(i64, 0), scarceHeartDropChance(0));
    try std.testing.expectEqual(@as(i64, 1), scarceHeartDropChance(5));
    try std.testing.expectEqual(@as(i64, 1), scarceHeartDropChance(10));
    try std.testing.expectEqual(@as(i64, 2), scarceHeartDropChance(20));
    try std.testing.expectEqual(@as(i64, 10), scarceHeartDropChance(100));
}

/// Test helper: a little-endian BYML like DropGlobalParam: root { DropLotteryMasterData { DepletedInfoData1,
/// DepletedInfoData2 } }, each a hash-keyed dictionary with the heart (and, in the first, magic) bonus numbers.
fn buildTestDropGlobalParam(allocator: Allocator) ![]u8 {
    // the key table, sorted as BYML requires
    const key_names = [_][]const u8{ "AddProbability", "BadLuckValueMedian", "BadLuckValueUpperAndLowerLimit", "DepletedInfoData1", "DepletedInfoData2", "DropLotteryMasterData" };
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const putWord = struct {
        fn put(list: *std.ArrayList(u8), a: Allocator, value: u32) !void {
            var word: [4]u8 = undefined;
            std.mem.writeInt(u32, &word, value, .little);
            try list.appendSlice(a, &word);
        }
    }.put;
    // header: magic, version 7, key table, string table (none), root
    try out.appendSlice(allocator, "YB");
    try out.appendSlice(allocator, &.{ 7, 0 });
    try putWord(&out, allocator, 0x10);
    try putWord(&out, allocator, 0);
    try putWord(&out, allocator, 0); // root offset, set below
    try putWord(&out, allocator, 0xC2 | (@as(u32, key_names.len) << 8));
    var string_offset: u32 = 4 + 4 * @as(u32, key_names.len);
    for (key_names) |name| {
        try putWord(&out, allocator, string_offset);
        string_offset += @intCast(name.len + 1);
    }
    for (key_names) |name| {
        try out.appendSlice(allocator, name);
        try out.append(allocator, 0);
    }
    while (out.items.len % 4 != 0) try out.append(allocator, 0);
    // the bonus dictionaries: { AddProbability, BadLuckValueMedian, BadLuckValueUpperAndLowerLimit }
    const bonus_values = [_][3]u32{ .{ 30, 100, 50 }, .{ 30, 50, 50 }, .{ 10, 10, 10 } };
    var bonus_offsets: [bonus_values.len]u32 = undefined;
    for (bonus_values, 0..) |values, n| {
        bonus_offsets[n] = @intCast(out.items.len);
        try putWord(&out, allocator, 0xC1 | (3 << 8));
        for (values, 0..) |value, key| {
            try putWord(&out, allocator, @as(u32, @intCast(key)) | (@as(u32, 0xD1) << 24));
            try putWord(&out, allocator, value);
        }
    }
    // DepletedInfoData1: heart and magic; DepletedInfoData2: heart only
    const first_table: u32 = @intCast(out.items.len);
    try putWord(&out, allocator, 0x20 | (2 << 8));
    try putWord(&out, allocator, heart_drop_type_hash);
    try putWord(&out, allocator, bonus_offsets[0]);
    try putWord(&out, allocator, 0x31a5056c);
    try putWord(&out, allocator, bonus_offsets[1]);
    try out.appendSlice(allocator, &.{ 0xC1, 0xC1, 0, 0 });
    const second_table: u32 = @intCast(out.items.len);
    try putWord(&out, allocator, 0x20 | (1 << 8));
    try putWord(&out, allocator, heart_drop_type_hash);
    try putWord(&out, allocator, bonus_offsets[2]);
    try out.appendSlice(allocator, &.{ 0xC1, 0, 0, 0 });
    const lottery: u32 = @intCast(out.items.len);
    try putWord(&out, allocator, 0xC1 | (2 << 8));
    try putWord(&out, allocator, 3 | (@as(u32, 0x20) << 24));
    try putWord(&out, allocator, first_table);
    try putWord(&out, allocator, 4 | (@as(u32, 0x20) << 24));
    try putWord(&out, allocator, second_table);
    const root: u32 = @intCast(out.items.len);
    try putWord(&out, allocator, 0xC1 | (1 << 8));
    try putWord(&out, allocator, 5 | (@as(u32, 0xC1) << 24));
    try putWord(&out, allocator, lottery);
    std.mem.writeInt(u32, out.items[12..16], root, .little);
    return out.toOwnedSlice(allocator);
}

test "the low-life heart bonus is made a tenth, and only the heart's" {
    const allocator = std.testing.allocator;
    const settings = try buildTestDropGlobalParam(allocator);
    defer allocator.free(settings);
    const original = try allocator.dupe(u8, settings);
    defer allocator.free(original);
    // 30, 100, 50 and 10, 10, 10 -> 3, 10, 5 and 1, 1, 1: six numbers
    try std.testing.expectEqual(@as(usize, 6), try scaleLowLifeHeartBonus(settings));
    try std.testing.expectEqual(original.len, settings.len);
    const key_table_offset: usize = 0x10;
    const lottery = try findBymlContainer(settings, key_table_offset, std.mem.readInt(u32, settings[12..16], .little), "DropLotteryMasterData");
    const expected = [_][3]i32{ .{ 3, 10, 5 }, .{ 1, 1, 1 } };
    for (low_life_bonus_table_names, expected) |table_name, expected_values| {
        const table = try findBymlContainer(settings, key_table_offset, lottery, table_name);
        const heart_slot = (try findBymlHashDictionaryValue(settings, table, heart_drop_type_hash)).?;
        const heart_bonus = try byte_io.u32At(settings, heart_slot.slot_offset);
        for (low_life_bonus_value_names, expected_values) |value_name, expected_value| {
            const key_index = (try findBymlKeyIndex(settings, key_table_offset, value_name)).?;
            const slot = (try findBymlDictionaryValue(settings, heart_bonus, key_index)).?;
            try std.testing.expectEqual(expected_value, try byte_io.i32At(settings, slot.slot_offset));
        }
    }
    // the magic bonus (30, 50, 50) is the game's
    const first_table = try findBymlContainer(settings, key_table_offset, lottery, "DepletedInfoData1");
    const magic_slot = (try findBymlHashDictionaryValue(settings, first_table, 0x31a5056c)).?;
    const magic_bonus = try byte_io.u32At(settings, magic_slot.slot_offset);
    const add_probability = (try findBymlDictionaryValue(settings, magic_bonus, 0)).?;
    try std.testing.expectEqual(@as(i32, 30), try byte_io.i32At(settings, add_probability.slot_offset));
    // a file that isn't a BYML is refused
    var not_byml: [16]u8 = @splat(0);
    try std.testing.expectError(error.InvalidData, scaleLowLifeHeartBonus(&not_byml));
}

test "only heart-dropping drop table items are made rarer" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const table = try byml.Dict.create(allocator);
    const items = try table.ensureArray(allocator, "Items");
    const makeItem = struct {
        fn make(a: Allocator, drop_actor_name: []const u8, drop_type: u32, chance: i32, depleted: []const u32) !byml.Value {
            const item = try byml.Dict.create(a);
            try item.put(a, "DropActorName", .{ .string = drop_actor_name });
            try item.put(a, "Type", .{ .uint = drop_type });
            try item.put(a, "DropProbability", .{ .int = chance });
            const list = try item.ensureArray(a, "MostDepletedResource");
            for (depleted) |resource| try list.append(a, .{ .uint = resource });
            return .{ .dict = item };
        }
    }.make;
    const rupee_type: u32 = 0x3b58ca14;
    const magic_type: u32 = 0x31a5056c;
    try items.append(allocator, try makeItem(allocator, "", heart_drop_type_hash, 40, &.{}));
    try items.append(allocator, try makeItem(allocator, "Work/Actor/Obj_Heart.engine__actor__ActorParam.gyml", 0x0784a8dc, 100, &.{}));
    try items.append(allocator, try makeItem(allocator, "", most_depleted_resource_type_hash, 30, &.{ magic_type, heart_drop_type_hash }));
    try items.append(allocator, try makeItem(allocator, "", most_depleted_resource_type_hash, 30, &.{magic_type}));
    try items.append(allocator, try makeItem(allocator, "Work/Actor/Obj_Rupee_Green.engine__actor__ActorParam.gyml", rupee_type, 100, &.{}));

    try std.testing.expectEqual(@as(usize, 3), try makeDropTableHeartsScarce(allocator, table));
    const expected_chances = [_]i128{ 4, 10, 3, 30, 100 };
    for (items.items.items, expected_chances) |item, expected| {
        try std.testing.expectEqual(expected, item.asDict().?.getInt("DropProbability").?);
    }
}

test "the container patch calls its code and doesn't overlap the Bunny Hood's" {
    // why: a wrong branch offset jumps into the game's code; overlapping code would break both patches
    const call_from_memory: i64 = damage_hook_nso_file_offset - 0x100;
    const code_memory: i64 = container_loss_code_nso_file_offset - 0x100;
    const word_offset: u32 = @truncate(@as(u64, @bitCast(@divExact(code_memory - call_from_memory, 4))));
    try std.testing.expectEqual(damage_hook_call_instruction, 0x94000000 | (word_offset & 0x03FFFFFF));
    const bunny_code_end = 0x03C46500 + bunny_hood_speed.multiplierCodeBytes(.two_times).len;
    try std.testing.expect(container_loss_code_nso_file_offset >= bunny_code_end);
    // the new code starts with the instruction the call replaced
    try std.testing.expectEqual(damage_hook_original_instruction, std.mem.readInt(u32, container_loss_code_bytes[0..4], .little));
    // it ends before the read-only data (memory 0x3C47000)
    try std.testing.expect(container_loss_code_nso_file_offset + container_loss_code_bytes.len <= 0x3C47000 + 0x100);
}

test "every heart drop pack is a pack path" {
    for (heart_drop_packs) |pack_path| {
        try std.testing.expect(std.mem.startsWith(u8, pack_path, "Pack/"));
        try std.testing.expect(std.mem.endsWith(u8, pack_path, ".pack.zs"));
    }
}

/// Memory address of the target of the `b`/`bl` `instruction` at memory `from` (both 26-bit branch forms).
fn branchTargetMemory(from: i64, instruction: u32) i64 {
    const word_offset: i64 = @as(i26, @bitCast(@as(u26, @truncate(instruction))));
    return from + word_offset * 4;
}

test "the gauge patch branches to its code, back to the game's, and follows the container code" {
    // why: a wrong branch offset jumps into the middle of the game's code
    const nso_to_memory: i64 = -0x100;
    const hook_memory: i64 = @as(i64, gauge_hook_nso_file_offset) + nso_to_memory;
    const code_memory: i64 = @as(i64, gauge_max_code_nso_file_offset) + nso_to_memory;
    try std.testing.expectEqual(@as(u32, 0x14000000), gauge_hook_branch_instruction & 0xFC000000);
    try std.testing.expectEqual(code_memory, branchTargetMemory(hook_memory, gauge_hook_branch_instruction));
    const last_at = gauge_max_code_bytes.len - 4;
    const last_word = std.mem.readInt(u32, gauge_max_code_bytes[last_at..][0..4], .little);
    try std.testing.expectEqual(@as(i64, 0x17DFF8), branchTargetMemory(code_memory + @as(i64, @intCast(last_at)), last_word));
    try std.testing.expectEqual(gauge_hook_original_instruction, std.mem.readInt(u32, gauge_max_code_bytes[0..4], .little));
    try std.testing.expect(gauge_max_code_nso_file_offset >= container_loss_code_nso_file_offset + container_loss_code_bytes.len);
    try std.testing.expect(gauge_max_code_nso_file_offset + gauge_max_code_bytes.len <= 0x3C47000 + 0x100);
}

test "the shield block patch calls its code, which does the game's store, after the heart bar code" {
    // why: a wrong call offset jumps into the middle of the game's code; the code must not overlap the other patches
    const nso_to_memory: i64 = -0x100;
    const hook_memory: i64 = @as(i64, shield_block_hook_nso_file_offset) + nso_to_memory;
    const code_memory: i64 = @as(i64, shield_block_code_nso_file_offset) + nso_to_memory;
    try std.testing.expectEqual(@as(u32, 0x94000000), shield_block_hook_word & 0xFC000000);
    try std.testing.expectEqual(code_memory, branchTargetMemory(hook_memory, shield_block_hook_word));
    try std.testing.expect(shield_block_code_nso_file_offset >= gauge_max_code_nso_file_offset + gauge_max_code_bytes.len);
    for ([_]bool{ false, true }) |blocks_cost_containers| {
        const replacements = shieldBlockReplacements(blocks_cost_containers);
        const code = replacements[1].replacement_bytes;
        try std.testing.expectEqual(shield_block_original_word, std.mem.readInt(u32, code[0..4], .little));
        try std.testing.expect(shield_block_code_nso_file_offset + code.len <= 0x3C47000 + 0x100);
        try std.testing.expectEqual(@as(u32, 0xD65F03C0), std.mem.readInt(u32, code[code.len - 4 ..][0..4], .little));
        // the cost in the subs instruction (subs w12, w11, #imm: imm12 at bit 10) is shield_block_life_cost
        var found_cost = false;
        var at: usize = 0;
        while (at < code.len) : (at += 4) {
            const word = std.mem.readInt(u32, code[at..][0..4], .little);
            if ((word & 0xFFC003FF) == 0x7100016C) {
                try std.testing.expectEqual(shield_block_life_cost, (word >> 10) & 0xFFF);
                found_cost = true;
            }
        }
        try std.testing.expect(found_cost);
    }
    try std.testing.expect(shieldBlockReplacements(true)[1].replacement_bytes.len > shieldBlockReplacements(false)[1].replacement_bytes.len);
}
