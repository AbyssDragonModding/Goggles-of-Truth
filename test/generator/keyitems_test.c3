// Tests for goggles::generator::keyitems (src/generator/keyitems.c3).
//
// The Zig module has no tests of its own. The romfs test compares with a throwaway Zig program built from the frozen
// src/generator/keyitems.zig (release 0.8.9; text-parity-harness.zig in the thread's notes), run on the extracted
// romfs: `active` and `build` (with a real PickupCloner) for no key items, a few key rings and boss keys (one asked for
// a dungeon without a boss key), every key item with Maps & Compasses Anywhere, and maps built twice (refused). Every
// key item, progress line, result or failure and emitted file (length, FNV-1a, dictionary) is pinned by the output's
// length and FNV-1a. The romfs test returns early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::keyitems_test;
import goggles::generator::keyitems, goggles::generator::patchset, goggles::generator::pickups;
import goggles::formats::restbl;
import goggles::logic::logic;
import goggles::game::world;
import goggles::core::progress, goggles::core::fs;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------------------ small parts

<* A key ring per dungeon asked for, a boss key only where the dungeon has one, maps and compasses in pairs. *>
fn void the_seeds_key_items_follow_its_options() @test
{
	@pool()
	{
		Options options = logic::default_options();
		assert(keyitems::active(tmem, &options).len == 0);
		options.key_ring[0] = true;
		options.boss_key_item[0] = true;
		options.boss_key_item[5] = true; // Bottom of the Well: no boss key
		keyitems::KeyItem[] items = keyitems::active(tmem, &options);
		assert(items.len == 2);
		assert(items[0].kind == RING && items[0].actor == "Item_KeyRing_ForestTemple" && items[0].keys == 5);
		assert(items[1].kind == BOSS_KEY && items[1].actor == "Item_BossKey_ForestTemple" && items[1].keys == 0);
		options = logic::default_options();
		options.map_items = true;
		items = keyitems::active(tmem, &options);
		assert(items.len == 2 * logic::MAP_DUNGEONS.len);
		assert(items[0].kind == MAP && items[0].actor == "Item_Map_Deku" && items[0].folder == "InsideTheDekuTree");
		assert(items[1].kind == COMPASS && items[1].actor == "Item_Compass_Deku");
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

<* The Zig program's names of the key item kinds (@tagName). *>
const String[4] KIND_NAMES @local = { "ring", "boss_key", "map", "compass" };

struct KeyScenario @local
{
	String name;
	usz[] rings;
	usz[] bosses;
	bool maps;
	bool twice;
}

<* One scenario: a fresh patch set, the key items listed, then `build` (twice for `twice`) and the files. *>
fn void run_key_scenario(World* game_world, DString* out, KeyScenario scenario) @local
{
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 1024 * 1024);
	defer keep_arena.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(&keep_arena, &scratch, game_world);
	defer patches.free();
	LineList lines;
	lines.init(&keep_arena);
	Progress reporter = { .context = &lines, .write_fn = &keep_progress_line };

	out.appendf("S keys %s\n", scenario.name);
	Options options = logic::default_options();
	foreach (index : scenario.rings) options.key_ring[index] = true;
	foreach (index : scenario.bosses) options.boss_key_item[index] = true;
	options.map_items = scenario.maps;
	foreach (item : keyitems::active(&keep_arena, &options))
	{
		out.appendf("K %s %s %s %d %s\n", KIND_NAMES[item.kind.ordinal], item.folder, item.name, item.keys, item.actor);
	}
	String size_table_rel = game_world.find(&keep_arena, "System/Resource", "ResourceSizeTable")!!;
	Latest size_table_original = patches.read(size_table_rel)!!;
	Restbl size_table = restbl::parse(&keep_arena, size_table_original.data)!!;
	defer size_table.free();
	patches.end_step();
	PickupCloner cloner;
	cloner.init(game_world, &patches, &size_table, &reporter);
	defer cloner.free();
	usz rounds = scenario.twice ? 2 : 1;
	for (usz round = 0; round < rounds; round++)
	{
		usz? built = keyitems::build(game_world, &patches, &cloner, &options, &reporter);
		foreach (line : lines) out.appendf("L %s\n", line);
		lines.clear();
		String what = round == 0 ? "build" : "build-again";
		if (catch failure = built)
		{
			out.appendf("E %s %s %s\n", what, patchset::patch_fault_name(failure), reporter.failure_message());
		}
		else
		{
			out.appendf("R %s %d\n", what, built);
		}
		patches.end_step();
	}
	foreach (rel : patches.sorted_paths(&keep_arena))
	{
		Patched patched = patches.current.get(rel)!!;
		String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
		out.appendf("P %s len=%d fnv=%x dict=%s\n", rel, patched.data.len, fnv1a(patched.data), dictionary);
	}
}

<* the Zig program's key item output: 9485 bytes, 137 lines (70 emitted files) *>
const ulong ZIG_KEYS_OUTPUT_FNV = 0xd132490b593fc6e3;
const usz ZIG_KEYS_OUTPUT_LENGTH = 9485;

fn void the_romfs_scenarios_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("keyitems_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	usz[3] some_rings = { 0, 5, 7 };
	usz[3] some_bosses = { 1, 4, 6 };
	usz[8] every_ring = { 0, 1, 2, 3, 4, 5, 6, 7 };
	usz[5] every_boss = { 0, 1, 2, 3, 4 };
	KeyScenario[4] scenarios = {
		{ .name = "none" },
		{ .name = "rings", .rings = &some_rings, .bosses = &some_bosses },
		{ .name = "all", .rings = &every_ring, .bosses = &every_boss, .maps = true },
		{ .name = "maps twice", .maps = true, .twice = true },
	};
	foreach (scenario : scenarios) run_key_scenario(game_world, &out, scenario);
	assert((usz)out.len() == ZIG_KEYS_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_KEYS_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
