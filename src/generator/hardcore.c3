// Hardcore options (Quality of Life tab, "Hardcore" card), translated from src/generator/hardcore.zig (frozen Zig
// reference 0.8.9). Each one is its own switch:
//
//   Start With One Heart      the new save's life and max life start at one heart (save data defaults, applied in
//                             gamedata.apply, and the new-game module: `patch_one_heart_new_game`).
//   Scarce Heart Drops        the drop tables that can drop a recovery heart drop one about a tenth as often
//                             (`make_heart_drops_scarce`).
//   Every Hit Costs a Heart Container, Shield Blocks Take Half Damage, Death Erases the Save: see their own
//   sections.
//
// Life is counted in quarter hearts: PlayerStatus.Life starts at 12 in a new save (three hearts). The player's
// Life/LifeGameDataSyncParam (Pack/Actor/Player_Base.pack) names the two save entries the life component keeps in
// step with: LifeGameDataHash 0x31ab5580 (PlayerStatus.Life) and MaxLifeGameDataHash 0xfbe01da1, the max life, whose
// name isn't known (the save data lists it by hash only, default 12).
//
// Heart drops. A drop table item (Drop/DropSubTable/*.bgyml in an actor's pack) drops a recovery heart when its
// DropActorName is Obj_Heart, or when its Type is "Hp" (mm3 0x6f99542b, the game picks the heart itself; "Mp" is
// 0x31a5056c, magic), or when its Type is "MostDepletedResource" and its MostDepletedResource list names Hp.
// DropProbability is a percentage. The packs listed in `HEART_DROP_PACKS` are every pack whose drop tables hold such
// an item with a chance above 0 (read from the decoded dump, 2026-12-07: 62 enemies, the pots, grass, crates,
// rocks, trees, Ganon's Castle rubble and the Iron Knuckle chairs).
//
// Every file this module emits, and the code patch's runs, are Zig's byte for byte (test/generator/hardcore_test.c3).
module goggles::generator::hardcore;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::restbl, goggles::formats::evfl;
import goggles::formats::ainb, goggles::formats::zstd;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::bunny_hood_speed, goggles::generator::flows;
import goggles::platform::hardcoresaves;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list, std::collections::map;

// The code patches below are stored as their instruction words and handed out as the words' own bytes: the IPS32
// file wants them little-endian, which is how every supported target (x64, aarch64) keeps them in memory.
$assert(!env::BIG_ENDIAN);

<*
 What the BYML lookups and the switch case lookup return when the entry isn't there (Zig: null).
*>
excuse NO_SUCH_ENTRY;

<* The bytes of a constant array of instruction words, little-endian (see above). *>
macro char[] @instruction_bytes(#instruction_words) @local
	=> ((char*)&#instruction_words)[:#instruction_words.len * 4];

// ---------------------------------------------------------------------------------------- Start With One Heart

<* Quarter hearts in one heart. *>
const long LIFE_PER_HEART = 4;
<* The save entry of Link's current life (quarter hearts). *>
const String CURRENT_LIFE_FLAG = "PlayerStatus.Life";
<*
 The save entry of Link's max life (quarter hearts): Player_Base's LifeGameDataSyncParam MaxLifeGameDataHash. Only
 its hash is known.
*>
const ulong MAX_LIFE_FLAG_HASH = 0xfbe01da1;
<* What a new save starts with when Start With One Heart is on. *>
const long ONE_HEART_START_LIFE = LIFE_PER_HEART;

// ------------------------------------------------------------------- Every Hit Costs a Heart Container (code)
//
// A code patch for the game's executable (game v1.1.1), in the same IPS32 file as the Bunny Hood's
// (bunny_hood_speed.c3: offsets are NSO file offsets, memory offset + 0x100). Read from the disassembly:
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
// Tested in-game (0.8.9): hits, the heart bar and the last container's hit. Not tested: whether the save keeps the
// lower max life (the update writes both holders back to the save data on the life > 0 path when the player's sync
// mode is 1 or 2, not checked), and burns, falls and drowning count as hits too (they lower the life the same way).
// Several hits in one frame cost one container.

<* The replaced instruction: `ldr x8, [x19, #0x1c10]` at NSO file offset 0x0049DE04. *>
const uint DAMAGE_HOOK_NSO_FILE_OFFSET = 0x0049DE04;
const uint DAMAGE_HOOK_ORIGINAL_INSTRUCTION = 0xF94E0A68;
<* `bl 0x3C46600` (memory) from memory 0x49DD04. *>
const uint DAMAGE_HOOK_CALL_INSTRUCTION = 0x94DEA23F;
<* Where the new code goes: memory 0x3C46600. *>
const uint CONTAINER_LOSS_CODE_NSO_FILE_OFFSET = 0x03C46700;

const uint[*] CONTAINER_LOSS_HOOK_WORDS @local = { DAMAGE_HOOK_CALL_INSTRUCTION };

<* The new code (assembled with LLVM, checked with llvm-objdump). *>
const uint[*] CONTAINER_LOSS_CODE_WORDS = {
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
};

<* The heart gauge's replaced instruction: `str w9, [x19, #0x75c]` at memory 0x17E380. *>
const uint GAUGE_HOOK_NSO_FILE_OFFSET = 0x0017E480;
const uint GAUGE_HOOK_ORIGINAL_INSTRUCTION = 0xB9075E69;
<* `b 0x3C46660` (memory) from memory 0x17E380. *>
const uint GAUGE_HOOK_BRANCH_INSTRUCTION = 0x14EB20B8;
<* Where the gauge's new code goes: memory 0x3C46660, right after the container-loss code. *>
const uint GAUGE_MAX_CODE_NSO_FILE_OFFSET = 0x03C46760;

const uint[*] GAUGE_HOOK_WORDS @local = { GAUGE_HOOK_BRANCH_INSTRUCTION };

<* The gauge's new code (assembled with LLVM, checked with llvm-objdump). *>
const uint[*] GAUGE_MAX_CODE_WORDS = {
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
};

<* The container-loss code's bytes (for the tests and the patch). *>
fn char[] container_loss_code_bytes() => @instruction_bytes(CONTAINER_LOSS_CODE_WORDS);
<* The heart gauge code's bytes (for the tests and the patch). *>
fn char[] gauge_max_code_bytes() => @instruction_bytes(GAUGE_MAX_CODE_WORDS);

<* The byte runs of the Every Hit Costs a Heart Container patch (static bytes). Zig: containerLossReplacements. *>
fn ExecutableByteReplacement[4] container_loss_replacements()
{
	return {
		{ .nso_file_offset = DAMAGE_HOOK_NSO_FILE_OFFSET, .replacement_bytes = @instruction_bytes(CONTAINER_LOSS_HOOK_WORDS) },
		{ .nso_file_offset = CONTAINER_LOSS_CODE_NSO_FILE_OFFSET, .replacement_bytes = container_loss_code_bytes() },
		{ .nso_file_offset = GAUGE_HOOK_NSO_FILE_OFFSET, .replacement_bytes = @instruction_bytes(GAUGE_HOOK_WORDS) },
		{ .nso_file_offset = GAUGE_MAX_CODE_NSO_FILE_OFFSET, .replacement_bytes = gauge_max_code_bytes() },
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

<* The guard check's store of a successful block (memory 0x384800), as an NSO file offset. *>
const uint SHIELD_BLOCK_HOOK_NSO_FILE_OFFSET = 0x00384900;
<* The game's instruction there: str w9, [x8, #0x58]. *>
const uint SHIELD_BLOCK_ORIGINAL_WORD = 0xB9005909;
<* bl 0x3C466A0 (the new code). *>
const uint SHIELD_BLOCK_HOOK_WORD = 0x94E307A8;
<* The new code (memory 0x3C466A0, right after the heart bar code), as an NSO file offset. *>
const uint SHIELD_BLOCK_CODE_NSO_FILE_OFFSET = 0x03C467A0;
<* Life (quarter hearts) a blocked hit costs. *>
const uint SHIELD_BLOCK_LIFE_COST = 2;

const uint[*] SHIELD_BLOCK_HOOK_WORDS @local = { SHIELD_BLOCK_HOOK_WORD };
const uint[*] SHIELD_BLOCK_CODE_WORDS @local = {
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
	0x7100096C, //       subs w12, w11, #2           half a heart (SHIELD_BLOCK_LIFE_COST)
	0x1A8CB3EC, //       csel w12, wzr, w12, lt      not below 0
	0x2A0B03ED, //       mov  w13, w11
	0x88AD7D4C, //       cas  w13, w12, [x10]
	0x6B0B01BF, //       cmp  w13, w11
	0x54FFFF41, //       b.ne 1b                     changed meanwhile: again
	0xD65F03C0, // done: ret
};

// With Every Hit Costs a Heart Container on too, a heart that blocks empty is a container lost, like a hit's (asked
// for in 0.8.9: two blocks of a full heart cost its container). The code is the one above plus a container check
// after the life went down: when the block emptied a heart (fewer hearts with some life in them: ceil(old / 4) >
// ceil(new / 4)), the max life (the max holder at LC + 0x1C18, receiver + 0x1B90, as the container code uses) goes
// down by one heart; the life stays. A block that leaves 0 life is a death, and the max is left as it is (as the
// container code does for the last heart). Only the heart this block emptied goes, so a container another hurt left
// empty isn't taken with it. x14 and x15 are free there too.

const uint[*] SHIELD_BLOCK_CONTAINER_LOSS_CODE_WORDS @local = {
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
	0x7100096C, //       subs w12, w11, #2           half a heart (SHIELD_BLOCK_LIFE_COST)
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
};

<*
 The byte runs of the Shield Blocks Take Half Damage patch (static bytes); `blocks_cost_containers` (Every Hit Costs
 a Heart Container on too) makes a heart that blocks empty cost its container. Zig: shieldBlockReplacements.
*>
fn ExecutableByteReplacement[2] shield_block_replacements(bool blocks_cost_containers)
{
	char[] code_bytes = blocks_cost_containers
		? @instruction_bytes(SHIELD_BLOCK_CONTAINER_LOSS_CODE_WORDS)
		: @instruction_bytes(SHIELD_BLOCK_CODE_WORDS);
	return {
		{ .nso_file_offset = SHIELD_BLOCK_HOOK_NSO_FILE_OFFSET, .replacement_bytes = @instruction_bytes(SHIELD_BLOCK_HOOK_WORDS) },
		{ .nso_file_offset = SHIELD_BLOCK_CODE_NSO_FILE_OFFSET, .replacement_bytes = code_bytes },
	};
}

// ------------------------------------------------------------------------------------------ Scarce Heart Drops

<* The drop type the game fills with a recovery heart ("Hp"). *>
const uint HEART_DROP_TYPE_HASH = 0x6f99542b;
<* The drop type that drops whichever listed resource Link is lowest on. *>
const uint MOST_DEPLETED_RESOURCE_TYPE_HASH = 0x7e72ece1;
<* An item that names its actor drops a heart when it names Obj_Heart's ActorParam. *>
const String HEART_ACTOR_PARAM_PART = "/Obj_Heart.engine__actor__ActorParam";
<* How much rarer heart drops get: a chance of p percent becomes p / 10 (at least 1 percent, so none goes away). *>
const long HEART_DROP_CHANCE_DIVISOR = 10;

<* Every pack whose drop tables can drop a recovery heart (see the top of this file). *>
const String[*] HEART_DROP_PACKS = {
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

<*
 The rarer chance (percent) for a heart drop's chance `original_chance_percent`: a tenth of it, rounded, and never
 below 1 percent for a drop that could happen before (0 stays 0). Zig: scarceHeartDropChance (@divFloor: the
 rounded sum is never negative here, so C3's truncating division gives the same).
*>
fn long scarce_heart_drop_chance(long original_chance_percent)
{
	if (original_chance_percent <= 0) return original_chance_percent;
	long rounded_tenth = (original_chance_percent + HEART_DROP_CHANCE_DIVISOR / 2) / HEART_DROP_CHANCE_DIVISOR;
	return rounded_tenth < 1 ? 1 : rounded_tenth;
}

<* Does drop table item `item` drop a recovery heart? (See the top of this file for the three ways.) *>
fn bool drop_item_gives_heart(byml::Dict* item)
{
	if (try actor_param = item.get_string("DropActorName"))
	{
		if (actor_param.contains(HEART_ACTOR_PARAM_PART)) return true;
	}
	int128? drop_type = item.get_int("Type");
	if (catch drop_type) return false;
	if (drop_type == HEART_DROP_TYPE_HASH) return true;
	if (drop_type != MOST_DEPLETED_RESOURCE_TYPE_HASH) return false;
	byml::Array*? listed_resources = item.get_array("MostDepletedResource");
	if (catch listed_resources) return false;
	foreach (resource : listed_resources.items)
	{
		int128? resource_type = resource.as_int();
		if (catch resource_type) continue;
		if (resource_type == HEART_DROP_TYPE_HASH) return true;
	}
	return false;
}

<*
 Lowers the chance of every heart-dropping item of drop table `table`. Returns how many items changed. (Zig took an
 allocator for `put`; a C3 dictionary grows with its own.) Zig: makeDropTableHeartsScarce.
*>
fn usz make_drop_table_hearts_scarce(byml::Dict* table)
{
	byml::Array*? items = table.get_array("Items");
	if (catch items) return 0;
	usz changed_items = 0;
	foreach (item_value : items.items)
	{
		byml::Dict*? item = item_value.as_dict();
		if (catch item) continue;
		if (!drop_item_gives_heart(item)) continue;
		byml::Value? chance_value = item.get("DropProbability");
		if (catch chance_value) continue;
		int128? chance = chance_value.as_int();
		if (catch chance) continue;
		long original_chance = (long)chance;
		long scarce_chance = scarce_heart_drop_chance(original_chance);
		if (scarce_chance == original_chance) continue;
		item.put("DropProbability", chance_value.same_int_type(scarce_chance));
		changed_items++;
	}
	return changed_items;
}

fn bool is_drop_table_file(String name_in_pack) @local
{
	return name_in_pack.starts_with("Drop/") && name_in_pack.ends_with(".bgyml");
}

alias NewFileList @local = List{sarc::NewFile};
alias GrowthByName @local = HashMap{String, uint};

<*
 Scarce Heart Drops: rewrites the drop tables of every pack in `HEART_DROP_PACKS` so heart drops are about a tenth
 as likely. A pack this game doesn't have is skipped (the log says so). The resource size table gets bigger entries
 for drop tables that grew. Zig: makeHeartDropsScarce.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA, world::GAME_FILES
*>
fn void? make_heart_drops_scarce(World* game_world, PatchSet* patches, Restbl* resource_sizes, Progress* progress)
{
	Allocator allocator = patches.allocator;
	usz changed_packs = 0;
	usz changed_items_total = 0;
	// why: the same drop table file (by its name inside the pack) is in many packs and has one resource size entry,
	// which must be raised only once, by its biggest growth
	GrowthByName raised_resource_sizes;
	raised_resource_sizes.init(allocator);
	defer raised_resource_sizes.free();
	foreach (pack_path : HEART_DROP_PACKS)
	{
		if (!game_world.files.exists(pack_path))
		{
			progress.log("warning: Scarce Heart Drops: %s not in this game; its heart drops stay as they are", pack_path);
			continue;
		}
		Latest pack = patches.read(pack_path)!;
		sarc::EntryList? files_in_pack = sarc::list_files(allocator, pack.data);
		if (catch files_in_pack)
		{
			return progress.fail(bytes::INVALID_DATA, "Scarce Heart Drops: %s isn't a pack this version can read", pack_path)~;
		}
		NewFileList replaced_files;
		replaced_files.init(allocator);
		foreach (file : files_in_pack)
		{
			String file_name = (String)file.name;
			if (!is_drop_table_file(file_name)) continue;
			byml::Document? document = byml::load(allocator, file.data);
			if (catch document) continue;
			if (!document.has_root) continue;
			byml::Dict*? table = document.root.as_dict();
			if (catch table) continue;
			usz changed_items = make_drop_table_hearts_scarce(table);
			if (changed_items == 0) continue;
			changed_items_total += changed_items;
			byml::Value new_root = byml::dict_value(table);
			char[] new_table = byml::dump(allocator, &new_root, document.version, document.big_endian)!;
			replaced_files.push({ .name = file.name, .data = new_table });
			if (new_table.len > file.data.len)
			{
				uint growth = (uint)(new_table.len - file.data.len);
				uint previous_growth = raised_resource_sizes.get(file_name) ?? 0;
				if (growth > previous_growth)
				{
					if (try listed_size = resource_sizes.get_size(file_name))
					{
						resource_sizes.set_size(file_name, listed_size - previous_growth + growth);
						raised_resource_sizes.set(file_name, growth);
					}
				}
			}
		}
		if (replaced_files.len() == 0) continue;
		char[]? new_pack = sarc::rebuild(allocator, pack.data, replaced_files.array_view(), {});
		if (catch new_pack)
		{
			return progress.fail(bytes::INVALID_DATA, "Scarce Heart Drops: %s couldn't be rebuilt", pack_path)~;
		}
		patches.emit_zs(pack_path, pack, new_pack)!;
		changed_packs++;
	}
	progress.log("Scarce Heart Drops: %d heart drops made rarer in %d packs", changed_items_total, changed_packs);
	make_low_life_heart_bonus_scarce(game_world, patches, progress)!;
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
// formats/byml doesn't read. The values are ints stored in their dictionary entries, so they are rewritten in
// place and the file keeps its size (no resource size change).

<* The game's global drop settings (a loose, uncompressed file). *>
const String DROP_GLOBAL_PARAM_PATH = "GameParameter/DropGlobalParam/Default.game__drop__DropGlobalParam.bgyml";
<* The two per-resource tables of the low-life bonus (see above). *>
const String[*] LOW_LIFE_BONUS_TABLE_NAMES = { "DepletedInfoData1", "DepletedInfoData2" };
<* The bonus numbers of a resource that are made a tenth. *>
const String[*] LOW_LIFE_BONUS_VALUE_NAMES = { "AddProbability", "BadLuckValueMedian", "BadLuckValueUpperAndLowerLimit" };

const char BYML_STRING_KEYED_DICTIONARY_NODE @local = 0xC1;
const char BYML_HASH_KEYED_DICTIONARY_NODE @local = 0x20;
const char BYML_INT_NODE @local = 0xD1;

<*
 Where a dictionary entry's value is: its node type, and the offset of its 4 value bytes (an inline value, or the
 offset of a container).
*>
struct BymlValueSlot
{
	char node_type;
	sz slot_offset;
}

<*
 The index of `key_name` in the BYML key table at `key_table_offset` (NO_SUCH_ENTRY when it isn't there; INVALID_DATA
 when the table runs out of the data). Public for the tests. Zig: findBymlKeyIndex (null for NO_SUCH_ENTRY).

 @return? NO_SUCH_ENTRY, bytes::INVALID_DATA
*>
fn uint? find_byml_key_index(char[] data, sz key_table_offset, String key_name)
{
	uint key_count = bytes::u32_at(data, key_table_offset)! >> 8;
	for (uint key_index = 0; key_index < key_count; key_index++)
	{
		uint string_offset = bytes::u32_at(data, key_table_offset + 4 + 4 * (sz)key_index)!;
		String key_string = (String)bytes::c_string_at(data, key_table_offset + (sz)string_offset)!;
		if (key_string == key_name) return key_index;
	}
	return NO_SUCH_ENTRY~;
}

<*
 The value of key `key_index` in the string-keyed dictionary at `dictionary_offset` (NO_SUCH_ENTRY when it has no such
 entry). Public for the tests. Zig: findBymlDictionaryValue.

 @return? NO_SUCH_ENTRY, bytes::INVALID_DATA
*>
fn BymlValueSlot? find_byml_dictionary_value(char[] data, sz dictionary_offset, uint key_index)
{
	uint header = bytes::u32_at(data, dictionary_offset)!;
	if ((char)header != BYML_STRING_KEYED_DICTIONARY_NODE) return bytes::INVALID_DATA~;
	sz entry_count = (sz)(header >> 8);
	for (sz entry = 0; entry < entry_count; entry++)
	{
		sz entry_offset = dictionary_offset + 4 + 8 * entry;
		uint key_and_type = bytes::u32_at(data, entry_offset)!;
		if ((key_and_type & 0xFFFFFF) == key_index)
		{
			return { .node_type = (char)(key_and_type >> 24), .slot_offset = entry_offset + 4 };
		}
	}
	return NO_SUCH_ENTRY~;
}

<*
 The value of hash `key_hash` in the hash-keyed dictionary at `dictionary_offset` (entries of hash and value, then
 one node type byte per entry); NO_SUCH_ENTRY when it has no such entry. Public for the tests. Zig:
 findBymlHashDictionaryValue.

 @return? NO_SUCH_ENTRY, bytes::INVALID_DATA
*>
fn BymlValueSlot? find_byml_hash_dictionary_value(char[] data, sz dictionary_offset, uint key_hash)
{
	uint header = bytes::u32_at(data, dictionary_offset)!;
	if ((char)header != BYML_HASH_KEYED_DICTIONARY_NODE) return bytes::INVALID_DATA~;
	sz entry_count = (sz)(header >> 8);
	for (sz entry = 0; entry < entry_count; entry++)
	{
		sz entry_offset = dictionary_offset + 4 + 8 * entry;
		if (bytes::u32_at(data, entry_offset)! == key_hash)
		{
			char node_type = bytes::u8_at(data, dictionary_offset + 4 + 8 * entry_count + entry)!;
			return { .node_type = node_type, .slot_offset = entry_offset + 4 };
		}
	}
	return NO_SUCH_ENTRY~;
}

<*
 The offset of the container `key_name` names in the string-keyed dictionary at `dictionary_offset`; INVALID_DATA
 when there is none. Public for the tests. Zig: findBymlContainer.

 @return? bytes::INVALID_DATA
*>
fn sz? find_byml_container(char[] data, sz key_table_offset, sz dictionary_offset, String key_name)
{
	uint? key_index = find_byml_key_index(data, key_table_offset, key_name);
	if (catch failure = key_index) return failure == NO_SUCH_ENTRY ? bytes::INVALID_DATA~ : failure~;
	BymlValueSlot? slot = find_byml_dictionary_value(data, dictionary_offset, key_index);
	if (catch failure = slot) return failure == NO_SUCH_ENTRY ? bytes::INVALID_DATA~ : failure~;
	return (sz)bytes::u32_at(data, slot.slot_offset)!;
}

<*
 Divides the heart's low-life bonus numbers in DropGlobalParam bytes `global_drop_settings` by 10, in place (see
 above). Returns how many numbers changed. INVALID_DATA when the file isn't laid out as expected (the numbers
 changed before that stay changed, as in Zig). Zig: scaleLowLifeHeartBonus.

 @return? bytes::INVALID_DATA
*>
fn usz? scale_low_life_heart_bonus(char[] global_drop_settings)
{
	char[] data = global_drop_settings;
	// why only "YB": the game's files are little-endian; a big-endian file would need every read swapped
	if (data.len < 16 || (String)data[0:2] != "YB") return bytes::INVALID_DATA~;
	sz key_table_offset = (sz)bytes::u32_at(data, 4)!;
	sz root_offset = (sz)bytes::u32_at(data, 12)!;
	sz lottery_offset = find_byml_container(data, key_table_offset, root_offset, "DropLotteryMasterData")!;
	usz changed_values = 0;
	foreach (table_name : LOW_LIFE_BONUS_TABLE_NAMES)
	{
		sz table_offset = find_byml_container(data, key_table_offset, lottery_offset, table_name)!;
		BymlValueSlot? heart_slot = find_byml_hash_dictionary_value(data, table_offset, HEART_DROP_TYPE_HASH);
		if (catch failure = heart_slot)
		{
			if (failure == NO_SUCH_ENTRY) continue;
			return failure~;
		}
		if (heart_slot.node_type != BYML_STRING_KEYED_DICTIONARY_NODE) return bytes::INVALID_DATA~;
		sz heart_bonus_offset = (sz)bytes::u32_at(data, heart_slot.slot_offset)!;
		foreach (value_name : LOW_LIFE_BONUS_VALUE_NAMES)
		{
			uint? key_index = find_byml_key_index(data, key_table_offset, value_name);
			if (catch failure = key_index)
			{
				if (failure == NO_SUCH_ENTRY) continue;
				return failure~;
			}
			BymlValueSlot? slot = find_byml_dictionary_value(data, heart_bonus_offset, key_index);
			if (catch failure = slot)
			{
				if (failure == NO_SUCH_ENTRY) continue;
				return failure~;
			}
			if (slot.node_type != BYML_INT_NODE) return bytes::INVALID_DATA~;
			int original_value = bytes::i32_at(data, slot.slot_offset)!;
			long scarce_value = scarce_heart_drop_chance(original_value);
			if (scarce_value == original_value) continue;
			bytes::put_i32(data, slot.slot_offset, (int)scarce_value);
			changed_values++;
		}
	}
	return changed_values;
}

<*
 Scarce Heart Drops, second part: the low-life heart bonus (see above). A game without the file, or with one laid
 out otherwise, keeps its bonus (the log says so): the drop tables are still made scarce. Zig:
 makeLowLifeHeartBonusScarce.
*>
fn void? make_low_life_heart_bonus_scarce(World* game_world, PatchSet* patches, Progress* progress) @local
{
	if (!game_world.files.exists(DROP_GLOBAL_PARAM_PATH))
	{
		progress.log("warning: Scarce Heart Drops: %s not in this game; the low-life heart bonus stays as it is", DROP_GLOBAL_PARAM_PATH);
		return;
	}
	Latest original = patches.read(DROP_GLOBAL_PARAM_PATH)!;
	char[] scarce_settings = duplicate_bytes(patches.allocator, original.data);
	usz? changed_values = scale_low_life_heart_bonus(scarce_settings);
	if (catch changed_values)
	{
		progress.log("warning: Scarce Heart Drops: %s isn't laid out as expected; the low-life heart bonus stays as it is", DROP_GLOBAL_PARAM_PATH);
		return;
	}
	if (changed_values == 0) return;
	patches.emit(DROP_GLOBAL_PARAM_PATH, original.data, scarce_settings, zstd::NO_DICTIONARY, false)!;
	progress.log("Scarce Heart Drops: %d low-life heart bonus numbers made a tenth", changed_values);
}

<* A copy of `source` in `allocator` (empty stays empty without allocating, as Zig's dupe). *>
fn char[] duplicate_bytes(Allocator allocator, char[] source) @local
{
	if (!source.len) return {};
	char* copy = alloc::malloc(allocator, source.len);
	copy[:source.len] = source[..];
	return copy[:source.len];
}

// ---------------------------------------------------------------------------------------- Start With One Heart
//
// A new game's life doesn't come from the save defaults alone: Sequence/SetPouchAndStatusForGameStart.module.ainb
// sets PlayerStatus.Life and PlayerStatus.MaxLife to 12 (3 hearts) with two SeqOneShotSetGameDataInt nodes (constant
// input "Value" = 12) when a new game starts, after the defaults (0.8.9: the save defaults alone left 3 hearts
// in-game). Both constants become one heart.

const String NEW_GAME_STATUS_MODULE = "Sequence/SetPouchAndStatusForGameStart.module.ainb";
<* The new game's life and max life in that module: 3 hearts. *>
const int NEW_GAME_LIFE_CONSTANT @local = 12;
<* Its two "Value" = 12 inputs: Life and MaxLife. *>
const usz NEW_GAME_LIFE_CONSTANTS_EXPECTED @local = 2;

<*
 Gives a new game one heart: the life constants of the new-game status module (see above). Zig: patchOneHeartNewGame.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA, world::GAME_FILES
*>
fn void? patch_one_heart_new_game(PatchSet* patches, Progress* progress)
{
	Allocator allocator = patches.allocator;
	Latest original = patches.read(NEW_GAME_STATUS_MODULE)!;
	sz[]? value_offsets = ainb::find_constant_int_input_offsets(allocator, original.data, "Value", NEW_GAME_LIFE_CONSTANT);
	if (catch value_offsets)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Start With One Heart: %s isn't readable", NEW_GAME_STATUS_MODULE)~;
	}
	if (value_offsets.len != NEW_GAME_LIFE_CONSTANTS_EXPECTED)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Start With One Heart: %s has %d life constants of %d, expected %d",
			NEW_GAME_STATUS_MODULE, value_offsets.len, NEW_GAME_LIFE_CONSTANT, NEW_GAME_LIFE_CONSTANTS_EXPECTED)~;
	}
	char[] patched = duplicate_bytes(allocator, original.data);
	foreach (offset : value_offsets) bytes::put_i32(patched, (usz)offset, (int)ONE_HEART_START_LIFE);
	patches.emit(NEW_GAME_STATUS_MODULE, original.data, patched, zstd::NO_DICTIONARY, false)!;
	progress.log("Start With One Heart: a new game starts with one heart");
}

// ---------------------------------------------------------------------------------------- Death Erases the Save
//
// The game can't delete a save slot, and nothing it knows at the moment of death reaches a slot (0.8.9, in-game: its
// autosaves are refused during Game Over, and the Game Over save holds the game as it was at the last safety point,
// so neither a flag set then nor a fresh safety point got in). So the deleting is done by Goggles of Truth itself,
// outside the game (platform/hardcoresaves.c3, run by the in-game overlay and the window), and the game only tells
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

<* The save's "this run is over" flag (a new saved Bool), for the load backstop. *>
const String SAVE_IS_DEAD_FLAG = hardcoresaves::DEAD_FLAG;
<* The account's death count (a new saved Int), the one Goggles follows. *>
const String DEATH_COUNT_FLAG = hardcoresaves::DEATH_COUNT_FLAG;
<* option.sav (GameDataList MetaData.SaveDirectory[1]): written by the game on the way to the title screen. *>
const usz DEATH_COUNT_SAVE_FILE_INDEX = 1;
const String GAME_OVER_FLOW = "Event/EventFlow/DmF_SY_GameOver.bfevfl.zs";
const String LOAD_HOOK_MODULE = "Sequence/AfterLoadSaveData.module.ainb";
const String LOAD_HOOK_BOOT_EVENT_FLOW = "Event/EventFlow/ShieldHylianNaviHintBootEvent.bfevfl.zs";
const String LOAD_HOOK_ORIGINAL_FLAG @local = "Sequence_IsRequestBootEventShieldHylianNaviHint";
<* The two reads of the load hook's flag: the check and the clear after it. *>
const usz LOAD_HOOK_FLAG_READS_EXPECTED @local = 2;
const long FAIRY_BOTTLE_ITEM @local = 9;

<*
 Changes the Game Over flow, the save-load hook and its boot event for Death Erases the Save (see above). Zig:
 patchDeathErasesSave.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA, world::GAME_FILES
*>
fn void? patch_death_erases_save(PatchSet* patches, Progress* progress)
{
	patch_game_over_flow(patches, progress)!;
	patch_load_hook(patches, progress)!;
	patch_load_hook_boot_event(patches, progress)!;
	progress.log("Death Erases the Save: a death is counted for the overlay to put the saves back to the start of the run; fairies in bottles don't revive");
}

<* The event switch `switch_event`'s case `case_value` leads to. Zig: switchCaseTarget (null: NO_SUCH_ENTRY). *>
fn ushort? switch_case_target(evfl::SwitchEvent* switch_event, uint case_value) @local
{
	foreach (switch_case : switch_event.cases)
	{
		if (switch_case.value == case_value) return switch_case.event;
	}
	return NO_SUCH_ENTRY~;
}

<* Points case `case_value` of `switch_event` at `target`, adding the case when it has none. Zig: setSwitchCaseTarget. *>
fn void set_switch_case_target(Allocator allocator, evfl::SwitchEvent* switch_event, uint case_value, ushort target) @local
{
	foreach (&switch_case : switch_event.cases)
	{
		if (switch_case.value == case_value)
		{
			switch_case.event = target;
			return;
		}
	}
	if (!switch_event.cases.is_initialized()) switch_event.cases.init(allocator);
	switch_event.cases.push({ .value = case_value, .event = target });
}

<* The Game Over flow's event `name`, or a failure. Zig: requireEvent. *>
fn ushort? require_event(Flowchart* flowchart, String name, Progress* progress) @local
{
	if (try index = flowchart.event_by_name(name)) return index;
	return progress.fail(patchset::NOT_AS_EXPECTED, "Death Erases the Save: %s has no %s", GAME_OVER_FLOW, name)~;
}

<* Event `index` as a switch on query `query`, or a failure. Zig: requireSwitch. *>
fn evfl::SwitchEvent*? require_switch(Flowchart* flowchart, ushort index, String query, Progress* progress) @local
{
	evfl::Event* event = flowchart.event(index)!!; // index came from event_by_name: it is there
	if (event.kind != SWITCH || (flowchart.query_name(event) ?? "") != query)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Death Erases the Save: %s isn't the %s switch", event.name, query)~;
	}
	return &event.switch_event;
}

fn void? patch_game_over_flow(PatchSet* patches, Progress* progress) @local
{
	Allocator allocator = patches.allocator;
	Latest original = patches.read(GAME_OVER_FLOW)!;
	evfl::Document document = flows::read_flow(allocator, original.data, GAME_OVER_FLOW, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "DmF_SY_GameOver", progress)!;

	// 1. no fairy revive: every fairy-bottle switch goes the "no fairy" way (case 1) whatever the pouch holds
	usz fairy_switches = 0;
	foreach (&event : flowchart.events)
	{
		if (event.kind != SWITCH) continue;
		if ((flowchart.query_name(event) ?? "") != "EventQueryIsExistBottleTypeInPouch") continue;
		evfl::Container* params = event.switch_event.params;
		if (params == null) continue;
		evfl::Param? bottle_param = params.get("BottleItem");
		if (catch bottle_param) continue;
		long? bottle_item = bottle_param.as_int();
		if (catch bottle_item) continue;
		if (bottle_item != FAIRY_BOTTLE_ITEM) continue;
		ushort? no_fairy_target = switch_case_target(&event.switch_event, 1);
		if (catch no_fairy_target)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Death Erases the Save: fairy check %s has no 'no fairy' case", event.name)~;
		}
		set_switch_case_target(allocator, &event.switch_event, 0, no_fairy_target);
		fairy_switches++;
	}
	if (fairy_switches == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "Death Erases the Save: no fairy check in %s", GAME_OVER_FLOW)~;

	// 2. mark the save dead and count the death, as the Game Over screen opens
	ushort before_screen = require_event(flowchart, "Event41", progress)!;
	evfl::Event* wait_event = flowchart.event(before_screen)!!; // found by name just above
	if (wait_event.kind != ACTION || !flowchart.is_action(wait_event, "GameSystemActor", "EventWait"))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Death Erases the Save: Event41 isn't the wait before the Game Over screen")~;
	}
	ushort screen_opens = wait_event.action.next;
	ushort[2] add_int = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerAddOrSubGameDataInt", progress)!;
	evfl::Container* count_death_params = evfl::container_from(allocator, {
		{ "GameDataName", evfl::string_param(DEATH_COUNT_FLAG) },
		{ "Value", evfl::int_param(1) },
		{ "Index", evfl::int_param(-1) },
	});
	ushort count_death = flowchart.add_event(allocator, evfl::make_action("GoT_Hardcore_CountDeath", add_int, screen_opens, count_death_params));
	ushort[2] set_bool = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	evfl::Container* mark_dead_params = evfl::container_from(allocator, {
		{ "GameDataName", evfl::string_param(SAVE_IS_DEAD_FLAG) },
		{ "Index", evfl::int_param(-1) },
		{ "Value", evfl::bool_param(true) },
	});
	ushort mark_dead = flowchart.add_event(allocator, evfl::make_action("GoT_Hardcore_MarkDead", set_bool, count_death, mark_dead_params));
	// add_event may have moved the events: look the wait up again
	flowchart.event(before_screen)!!.action.next = mark_dead;

	// 3. both Game Over choices go to the title
	ushort to_title = require_event(flowchart, "Event4", progress)!;
	evfl::SwitchEvent* screen_choice = require_switch(flowchart, require_event(flowchart, "Event1", progress)!, "EventQueryGameOverScreen", progress)!;
	set_switch_case_target(allocator, screen_choice, 0, to_title);
	evfl::SwitchEvent* quit_check = require_switch(flowchart, require_event(flowchart, "Event28", progress)!, "EventQueryGameOverReturnTitleCheckScreen", progress)!;
	set_switch_case_target(allocator, quit_check, 1, to_title);

	char[] new_flow = flows::write_back(allocator, &document, GAME_OVER_FLOW, progress)!;
	patches.emit_zs(GAME_OVER_FLOW, original, new_flow)!;
}

fn void? patch_load_hook(PatchSet* patches, Progress* progress) @local
{
	Latest original = patches.read(LOAD_HOOK_MODULE)!;
	ainb::Repointed? repointed = ainb::repoint_string_constant(patches.allocator, original.data, "GameDataFullName",
		LOAD_HOOK_ORIGINAL_FLAG, SAVE_IS_DEAD_FLAG);
	if (catch repointed)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Death Erases the Save: %s isn't readable", LOAD_HOOK_MODULE)~;
	}
	if (repointed.count != (sz)LOAD_HOOK_FLAG_READS_EXPECTED)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Death Erases the Save: %s reads %s %d times, expected %d",
			LOAD_HOOK_MODULE, LOAD_HOOK_ORIGINAL_FLAG, repointed.count, LOAD_HOOK_FLAG_READS_EXPECTED)~;
	}
	patches.emit(LOAD_HOOK_MODULE, original.data, repointed.data, zstd::NO_DICTIONARY, false)!;
}

fn void? patch_load_hook_boot_event(PatchSet* patches, Progress* progress) @local
{
	Allocator allocator = patches.allocator;
	Latest original = patches.read(LOAD_HOOK_BOOT_EVENT_FLOW)!;
	evfl::Document document = flows::read_flow(allocator, original.data, LOAD_HOOK_BOOT_EVENT_FLOW, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, "ShieldHylianNaviHintBootEvent", progress)!;
	if (flowchart.entry_points.len() != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Death Erases the Save: %s isn't as expected", LOAD_HOOK_BOOT_EVENT_FLOW)~;
	}

	flows::ensure_system_actor(flowchart, allocator, "GameSystemActor", LOAD_HOOK_BOOT_EVENT_FLOW, progress)!;
	ushort[2] set_result = flows::require_action(flowchart, allocator, "GameSystemActor", "EventSetEventResult", progress)!;
	evfl::Container* to_title_params = evfl::container_from(allocator, {
		{ "IsWaitEnd", evfl::bool_param(true) },
		{ "EventResult", evfl::string_param("Title") },
	});
	ushort to_title = flowchart.add_event(allocator, evfl::make_action("GoT_Hardcore_ToTitle", set_result, evfl::NONE, to_title_params));
	ushort[2] set_bool = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	evfl::Container* keep_dead_params = evfl::container_from(allocator, {
		{ "GameDataName", evfl::string_param(SAVE_IS_DEAD_FLAG) },
		{ "Index", evfl::int_param(-1) },
		{ "Value", evfl::bool_param(true) },
	});
	ushort keep_dead = flowchart.add_event(allocator, evfl::make_action("GoT_Hardcore_KeepDead", set_bool, to_title, keep_dead_params));
	flowchart.entry_points.get_ref(0).main_event = keep_dead;

	char[] new_flow = flows::write_back(allocator, &document, LOAD_HOOK_BOOT_EVENT_FLOW, progress)!;
	patches.emit_zs(LOAD_HOOK_BOOT_EVENT_FLOW, original, new_flow)!;
}
