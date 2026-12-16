// Tests for goggles::generator::npcdialogs (src/generator/npcdialogs.c3).
//
// The first test is the Zig module's own. The romfs test compares with a throwaway Zig program built from the frozen
// src/generator/npcdialogs.zig (release 0.8.9; text-parity-harness.zig in the thread's notes), run on the extracted
// romfs: every heard flag `heard_flags` finds (243) and the save-data changes `changes` makes of them plus a flag the
// save data doesn't have and an Int. The output is pinned by its length and FNV-1a. The romfs test returns early when
// the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::npcdialogs_test;
import goggles::generator::npcdialogs, goggles::generator::gamedata;
import goggles::formats::evfl;
import goggles::game::world;
import goggles::core::progress, goggles::core::fs;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------- the Zig module's test

fn Actor test_actor(Allocator a, String name, String action, String query = "") @local
{
	Actor actor = evfl::new_actor(name);
	actor.params = evfl::new_container(a);
	actor.actions.init(a);
	actor.queries.init(a);
	actor.actions.push(action);
	if (query.len) actor.queries.push(query);
	return actor;
}

<* A switch on heard flag `flag`: case 0 (heard) -> `heard_event`, case 1 (not heard) -> `long_event`. *>
fn Event heard_switch(Allocator a, String flag, ushort heard_event, ushort long_event) @local
{
	evfl::CaseList cases;
	cases.init(a);
	cases.push({ .value = 0, .event = heard_event });
	cases.push({ .value = npcdialogs::CASE_NOT_HEARD, .event = long_event });
	return {
		.name = "Heard",
		.kind = SWITCH,
		.switch_event = {
			.actor = 0,
			.query = 0,
			.cases = cases,
			.params = evfl::container_from(a, { { "GameDataName", evfl::string_param(flag) } }),
		},
	};
}

fn Event set_heard(Allocator a, String flag) @local
	=> evfl::make_action("Set", { 0, 0 }, evfl::NONE, evfl::container_from(a, { { "GameDataName", evfl::string_param(flag) } }));

fn void a_long_talk_that_only_talks_is_skipped_one_that_gives_an_item_is_not() @test
{
	@pool()
	{
		Allocator a = tmem;
		Flowchart flowchart = { .name = "Npc_Test" };
		flowchart.actors.init(a);
		flowchart.actors.push(test_actor(a, "GameDataActor", "EventTriggerSetGameDataBool", "EventQueryIsGameDataBool"));
		flowchart.actors.push(test_actor(a, "Npc_Test", "EventTalk"));
		flowchart.actors.push(test_actor(a, "PouchSystemActor", "EventTriggerAddOrRemovePouchContent"));

		// 0: heard A? 0 -> 3 (short line), 1 -> 1 (long talk) -> 2 (set A) -> end
		// 4: heard B? 1 -> 5 (talk) -> 6 (give an item) -> 7 (set B) -> end
		flowchart.add_event(a, heard_switch(a, "HaveTalked_Special.Npc_Test_A", 3, 1));
		flowchart.add_event(a, evfl::make_action("Talk", { 1, 0 }, 2, null));
		flowchart.add_event(a, set_heard(a, "HaveTalked_Special.Npc_Test_A"));
		flowchart.add_event(a, evfl::make_action("Short", { 1, 0 }, evfl::NONE, null));
		flowchart.add_event(a, heard_switch(a, "HaveTalked_Special.Npc_Test_B", 3, 5));
		flowchart.add_event(a, evfl::make_action("Talk2", { 1, 0 }, 6, null));
		flowchart.add_event(a, evfl::make_action("Give", { 2, 0 }, 7, null));
		flowchart.add_event(a, set_heard(a, "HaveTalked_Special.Npc_Test_B"));

		Verdicts verdicts;
		verdicts.init(a);
		npcdialogs::judge_flow(a, &flowchart, &verdicts);
		assert(verdicts.get("HaveTalked_Special.Npc_Test_A")!!);
		assert(!verdicts.get("HaveTalked_Special.Npc_Test_B")!!);
	};
}

// ------------------------------------------------------------------------------- compared with the Zig program

fn ulong fnv1a(char[] data) @local
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

<* The Zig program's names of the change kinds (@tagName). *>
const String[7] CHANGE_KIND_NAMES @local = { "bool_flag", "int_flag", "quest", "enum_value", "string_array", "item", "new_exp" };

<* the Zig program's NPC dialog output: 34299 bytes, 487 lines (243 heard flags, 243 changes) *>
const ulong ZIG_NPC_OUTPUT_FNV = 0xad3728beead69c5b;
const usz ZIG_NPC_OUTPUT_LENGTH = 34299;

fn void the_romfs_flags_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("npcdialogs_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator arena;
	arena.init(mem, 1024 * 1024);
	defer arena.free();
	DString out;
	out.init(mem);
	defer out.free();
	out.append("S npc\n");
	String[] flags = npcdialogs::heard_flags(&arena, game_world)!!;
	foreach (flag : flags) out.appendf("H %s\n", flag);
	List{String} asked;
	asked.init(&arena);
	foreach (flag : flags) asked.push(flag);
	asked.push("HaveTalked_Special.No_Such_Flag");
	asked.push("PlayerStatus.Life");
	foreach (change : npcdialogs::changes(&arena, game_world, asked.array_view())!!)
	{
		out.appendf("C %s %s %s\n", CHANGE_KIND_NAMES[change.kind.ordinal], change.flag, change.bool_value);
	}
	assert((usz)out.len() == ZIG_NPC_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_NPC_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
