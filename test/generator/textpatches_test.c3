// Tests for goggles::generator::textpatches (src/generator/textpatches.c3).
//
// The first test is the Zig module's own. The romfs test compares with a throwaway Zig program built from the frozen
// src/generator/textpatches.zig (release 0.8.9; text-parity-harness.zig in the thread's notes), run on the extracted
// romfs: the scrubs' sale lines (one of them with a progressive copy of its sale, an item name with a zero byte, no
// scrubs, an unknown event), the altar's bridge status for every Rainbow Bridge requirement (Medallion counts clamped
// both ways, barren dungeons, an unknown region folder, patched twice), the medallions menu line (no reward, one, three,
// an unknown one), is_dungeon_reward and add_to_archives (a message file no archive holds). Every progress line, result
// or failure and emitted file (length, FNV-1a, dictionary) is pinned by the output's length and FNV-1a. The romfs test
// returns early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::textpatches_test;
import goggles::generator::textpatches, goggles::generator::patchset;
import goggles::formats::msbt, goggles::formats::evfl;
import goggles::settings::settings;
import goggles::game::world;
import goggles::core::progress, goggles::core::fs;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------- the Zig module's test

fn void new_texts_get_the_terminator_the_games_own_texts_end_with() @test
{
	@pool()
	{
		msbt::NewText[1] plain = { { "Item_PS1_Scale_Name", "Progressive Scale" } };
		msbt::NewText[] terminated_texts = textpatches::terminate_texts(tmem, &plain);
		assert((String)terminated_texts[0].label == "Item_PS1_Scale_Name");
		assert((String)terminated_texts[0].text == "Progressive Scale\0");
	};
}

// ------------------------------------------------------------------------------------------------ small parts

fn void stones_and_medallions_are_the_dungeon_rewards() @test
{
	assert(textpatches::is_dungeon_reward("Item_Stone_Forest"));
	assert(textpatches::is_dungeon_reward("Item_Medal_Light"));
	assert(!textpatches::is_dungeon_reward("Item_Medal"));
	assert(!textpatches::is_dungeon_reward("Obj_Heart_Piece"));
}

<* With Vanilla the altar only says what Vanilla needs: the title in its colour, then the Light Arrows quest. *>
fn void the_vanilla_bridge_message_names_the_light_arrows_quest() @test
{
	@pool()
	{
		Settings vanilla_settings = settings::defaults();
		vanilla_settings.set(RAINBOW_BRIDGE, settings::choice_value("vanilla"));
		String message = (String)textpatches::bridge_message(tmem, &vanilla_settings, {});
		assert(message == "\x0e\x00\x00\x03\x00\x02\x00\x00\x00Rainbow Bridge to Ganon's Castle\x0e\x00\x00\x03\x00\x02\x00\xff\xff\n"
			"Finish the Shadow and Spirit Temples, then return\nhere to receive the Light Arrows.\x00");
	};
}

<* The barren dungeons go on a second page (tag 0:4), two names a line. *>
fn void barren_dungeons_get_a_page_of_their_own() @test
{
	@pool()
	{
		Settings vanilla_settings = settings::defaults();
		vanilla_settings.set(RAINBOW_BRIDGE, settings::choice_value("vanilla"));
		String[3] barren = { "Forest Temple", "Fire Temple", "Water Temple" };
		String message = (String)textpatches::bridge_message(tmem, &vanilla_settings, &barren);
		assert(message.ends_with("\x0e\x00\x00\x04\x00\x00\x00\x0e\x00\x00\x03\x00\x02\x00\x00\x00Barren Dungeons"
			"\x0e\x00\x00\x03\x00\x02\x00\xff\xff\nForest Temple, Fire Temple\nWater Temple\x00"));
	};
}

// ------------------------------------------------------------------------------- compared with the Zig program

fn ulong fnv1a(char[] data) @local
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

alias LineList @local = List{String};

fn void keep_progress_line(void* context, String line) @local
{
	LineList* lines = context;
	lines.push(line.copy(lines.allocator));
}

<* A fresh patch set (and its memory) for one scenario. *>
struct Run @local
{
	DynamicArenaAllocator keep_arena;
	ScratchArena scratch;
	PatchSet patches;
	LineList lines;
	Progress progress;
	DString* out;
}

fn void Run.init(&self, World* game_world, DString* out)
{
	self.keep_arena.init(mem, 1024 * 1024);
	self.scratch.init(mem);
	self.patches.init(&self.keep_arena, &self.scratch, game_world);
	self.lines.init(&self.keep_arena);
	self.progress = { .context = &self.lines, .write_fn = &keep_progress_line };
	self.out = out;
}

fn void Run.free(&self)
{
	self.patches.free();
	self.scratch.free();
	self.keep_arena.free();
}

fn void Run.print_lines(&self)
{
	foreach (line : self.lines) self.out.appendf("L %s\n", line);
	self.lines.clear();
}

<* The harness's `result` for a step that returns a count. *>
macro void Run.@count_result(&self, String what, #step)
{
	usz? count = #step;
	self.print_lines();
	if (catch failure = count)
	{
		self.out.appendf("E %s %s %s\n", what, patchset::patch_fault_name(failure), self.progress.failure_message());
	}
	else
	{
		self.out.appendf("R %s %d\n", what, count);
	}
	self.patches.end_step();
}

<* The harness's `result` for a step that returns nothing. *>
macro void Run.@void_result(&self, String what, #step)
{
	fault failure = @catch(#step);
	self.print_lines();
	if (failure)
	{
		self.out.appendf("E %s %s %s\n", what, patchset::patch_fault_name(failure), self.progress.failure_message());
	}
	else
	{
		self.out.appendf("R %s ok\n", what);
	}
	self.patches.end_step();
}

fn void Run.print_files(&self)
{
	foreach (rel : self.patches.sorted_paths(&self.keep_arena))
	{
		Patched patched = self.patches.current.get(rel)!!;
		String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
		self.out.appendf("P %s len=%d fnv=%x dict=%s\n", rel, patched.data.len, fnv1a(patched.data), dictionary);
	}
}

<* Adds a copy of scrub event `name` named "<name>_RandoProgressive2" (as progressive_flows makes). *>
fn void Run.add_progressive_copy(&self, String name)
{
	String rel = "Event/EventFlow/Enemy_Scrub_Business_Common.bfevfl.zs";
	Allocator a = self.patches.allocator;
	Latest original = self.patches.read(rel)!!;
	evfl::Document document = evfl::read(a, original.data)!!;
	Flowchart* flowchart = document.flowchart;
	ushort index = flowchart.event_by_name(name)!!;
	Event copy = flowchart.events[index].clone(a);
	copy.name = string::format(a, "%s_RandoProgressive2", name);
	flowchart.add_event(a, copy);
	char[] written = evfl::write(a, &document)!!;
	self.patches.emit_zs(rel, original, written)!!;
	self.patches.end_step();
}

struct BridgeScenario @local
{
	String name;
	String mode;
	long medallions;
	long tokens;
	String[] barren;
}

<* The text part of the Zig program's output, rebuilt. *>
fn void run_text_scenarios(World* game_world, DString* out) @local
{
	// ---- scrubs
	{
		Run run;
		run.init(game_world, out);
		defer run.free();
		out.append("S scrubs\n");
		run.add_progressive_copy("Event645");
		String[3] stick = { "Event322", "Event317", "Event555" };
		String[1] hyrule_field = { "Event645" };
		String[1] crater = { "Event293" };
		Scrub[3] scrubs = {
			{ .events = &stick, .item_name = "Progressive Hookshot" },
			{ .events = &hyrule_field, .item_name = "Bomb\x00chu (10)" },
			{ .events = &crater, .item_name = "Ice Arrows" },
		};
		run.@count_result("scrub", textpatches::write_scrub_text(game_world, &run.patches, &scrubs, &run.progress));
		run.@count_result("scrub-empty", textpatches::write_scrub_text(game_world, &run.patches, {}, &run.progress));
		String[1] unknown = { "Event99999" };
		Scrub[1] bad_scrubs = { { .events = &unknown, .item_name = "x" } };
		run.@count_result("scrub-bad", textpatches::write_scrub_text(game_world, &run.patches, &bad_scrubs, &run.progress));
		run.print_files();
	}

	// ---- bridge
	String[1] one_barren = { "ForestTemple" };
	String[5] many_barren = { "ForestTemple", "FireTemple", "NoSuchFolder", "WaterTemple", "SpiritTemple" };
	BridgeScenario[10] bridges = {
		{ "vanilla", "vanilla", 6, 100, {} },
		{ "medallions3", "medallions", 3, 100, {} },
		{ "medallions0", "medallions", 0, 100, {} },
		{ "medallions9", "medallions", 9, 100, &one_barren },
		{ "stones", "stones", 6, 100, {} },
		{ "tokens20", "tokens", 6, 20, &many_barren },
		{ "all_tokens", "all_tokens", 6, 100, {} },
		{ "rewards", "rewards", 6, 100, {} },
		{ "everything", "everything", 6, 100, &one_barren },
		{ "open", "open", 6, 100, {} },
	};
	foreach (bridge : bridges)
	{
		Run run;
		run.init(game_world, out);
		defer run.free();
		out.appendf("S bridge %s\n", bridge.name);
		Settings seed_settings = settings::defaults();
		seed_settings.set(RAINBOW_BRIDGE, settings::choice_value(bridge.mode));
		seed_settings.set(BRIDGE_MEDALLIONS, settings::int_value(bridge.medallions));
		seed_settings.set(BRIDGE_TOKENS, settings::int_value(bridge.tokens));
		run.@void_result("bridge", textpatches::write_bridge_text(game_world, &run.patches, &seed_settings, bridge.barren, &run.progress));
		if (bridge.name == "everything")
		{
			run.@void_result("bridge-again", textpatches::write_bridge_text(game_world, &run.patches, &seed_settings, bridge.barren, &run.progress));
		}
		run.print_files();
	}

	// ---- start rewards
	String[1] one_reward = { "Item_Medal_Fire" };
	String[3] three_rewards = { "Item_Stone_Forest", "Item_Medal_Light", "Item_Stone_Water" };
	String[1] unknown_reward = { "Item_NoSuchReward" };
	String[][4] reward_sets = { {}, &one_reward, &three_rewards, &unknown_reward };
	foreach (k, reward_set : reward_sets)
	{
		Run run;
		run.init(game_world, out);
		defer run.free();
		out.appendf("S rewards %d\n", k);
		run.@count_result("rewards", textpatches::write_start_reward_text(game_world, &run.patches, reward_set, &run.progress));
		run.print_files();
	}
	String[5] actors = { "Item_Stone_Forest", "Item_Medal_Spirit", "Item_StoneX", "Item_Medal", "Obj_Heart_Piece" };
	foreach (actor : actors) out.appendf("D %s %s\n", actor, textpatches::is_dungeon_reward(actor));

	// ---- add to archives, directly
	{
		Run run;
		run.init(game_world, out);
		defer run.free();
		out.append("S add\n");
		msbt::NewText[2] texts = { { "Rando_Test_A", "Alpha" }, { "Rando_Test_B", "" } };
		run.@count_result("add", textpatches::add_to_archives(game_world, &run.patches, "ActorMsg/PouchContent.msbt", &texts, "test", &run.progress));
		msbt::NewText[1] lone_text = { { "X", "y" } };
		run.@count_result("add-none", textpatches::add_to_archives(game_world, &run.patches, "No/Such.msbt", &lone_text, "test", &run.progress));
		run.print_files();
	}
}

<* the Zig program's output: 5042 bytes, 93 lines (41 emitted files) *>
const ulong ZIG_TEXT_OUTPUT_FNV = 0x454dd69153c81ca8;
const usz ZIG_TEXT_OUTPUT_LENGTH = 5042;

fn void the_romfs_scenarios_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("textpatches_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	run_text_scenarios(game_world, &out);
	assert((usz)out.len() == ZIG_TEXT_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_TEXT_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
