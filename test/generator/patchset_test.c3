// Tests for goggles::generator::patchset (src/generator/patchset.c3).
//
// patchset.zig has no tests of its own. The first tests check each part without the game (a zeroed World is enough
// for everything but reading an original: its zstd context unpacks plain frames). The last one runs a fixed scenario
// of reads and emits against the extracted romfs (skipped when it is missing, so the suite runs on any computer) and
// compares every line with what a throwaway program built from the frozen patchset.zig (release 0.8.9) printed for
// the same scenario.
module goggles::tests::generator::patchset;
import goggles::generator::patchset;
import goggles::generator::filecache;
import goggles::game::world;
import goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::core::progress;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

<* FNV-1a 64 of `data` (the harness's fingerprint of file bytes). *>
fn ulong fingerprint(char[] data) @local
{
	ulong hash = 0xcbf29ce484222325;
	foreach (byte : data)
	{
		hash ^= byte;
		hash *= 0x100000001b3;
	}
	return hash;
}

fn String text_or_null(String text) @local => text.ptr == null ? "-null-" : text;

fn bool bytes_equal(char[] first, char[] second) @local
{
	if (first.len != second.len) return false;
	foreach (index, byte : first) if (byte != second[index]) return false;
	return true;
}

// --------------------------------------------------------------------------------------- without the game

fn void emit_keeps_a_copy_and_the_first_original_length() @test
{
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 64 * 1024);
	defer keep_arena.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	World game_world;
	PatchSet patches;
	patches.init(&keep_arena, &scratch, &game_world);
	defer patches.free();

	char[] new_bytes = alloc::alloc_array(patches.allocator, char, 5);
	new_bytes[..] = ((char[])"hello")[..];
	patches.emit("Event/Test.bfevfl.zs", "original!", new_bytes, "zs.zsdic", true)!!;
	patches.end_step();

	Latest latest = patches.read("Event/Test.bfevfl.zs")!!;
	assert((String)latest.data == "hello");
	assert(latest.dictionary == "zs.zsdic");
	assert(patches.original_length.get("Event/Test.bfevfl.zs")!! == 9);

	// a second emit starts from the patched version: the original length stays the first one
	patches.emit_zs("Event/Test.bfevfl.zs", latest, "hello, world")!!;
	assert(patches.original_length.get("Event/Test.bfevfl.zs")!! == 9);
	Patched patched = patches.current.get("Event/Test.bfevfl.zs")!!;
	assert((String)patched.data == "hello, world");
	assert(patched.unpacked_length() == 12);
	assert(patched.compressed);
	assert(!patched.has_finished && !patched.has_store_finished_as);
}

fn void a_finished_file_reads_back_unpacked() @test
{
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 64 * 1024);
	defer keep_arena.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	World game_world;
	PatchSet patches;
	patches.init(&keep_arena, &scratch, &game_world);
	defer patches.free();

	char[] compressed = zstd::compress_plain(&keep_arena, "finished bytes")!!;
	FinishedFile finished = { .compressed = compressed, .unpacked_length = 14, .original_unpacked_length = 99 };
	patches.emit_finished("Pack/Finished.pack.zs", finished)!!;
	assert(patches.original_length.get("Pack/Finished.pack.zs")!! == 99);
	Patched patched = patches.current.get("Pack/Finished.pack.zs")!!;
	assert(patched.has_finished && patched.compressed && patched.data.len == 0);
	assert(patched.unpacked_length() == 14);

	DynamicArenaAllocator file_arena = patches.file_arena();
	defer file_arena.free();
	Latest latest = patches.read_into(&file_arena, "Pack/Finished.pack.zs")!!;
	assert((String)latest.data == "finished bytes");
	assert(latest.dictionary.ptr == null);

	// a finished file stands for the original: never over an emitted one
	assert(@catch(patches.emit_finished("Pack/Finished.pack.zs", finished)) == patchset::NOT_AS_EXPECTED);
	patches.emit("Pack/Other.pack.zs", "", "x", zstd::NO_DICTIONARY, true)!!;
	assert(@catch(patches.emit_finished("Pack/Other.pack.zs", finished)) == patchset::NOT_AS_EXPECTED);

	// a damaged one can't be unpacked
	patches.emit_finished("Pack/Broken.pack.zs", { .compressed = "not zstd", .unpacked_length = 8 })!!;
	assert(@catch(patches.read("Pack/Broken.pack.zs")) == bytes::INVALID_DATA);

	// emitting over a finished file replaces it (its original length stays)
	patches.emit("Pack/Finished.pack.zs", "", "new", zstd::NO_DICTIONARY, true)!!;
	patched = patches.current.get("Pack/Finished.pack.zs")!!;
	assert(!patched.has_finished && patched.unpacked_length() == 3);
	assert(patches.original_length.get("Pack/Finished.pack.zs")!! == 99);
}

fn void a_store_request_lasts_until_the_next_emit() @test
{
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 64 * 1024);
	defer keep_arena.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	World game_world;
	PatchSet patches;
	patches.init(&keep_arena, &scratch, &game_world);
	defer patches.free();

	CacheKey key;
	foreach (index, &byte : key) *byte = (char)(index + 1);
	patches.emit("UI/Title.bntx.zs", "", "title", zstd::NO_DICTIONARY, true)!!;
	patches.store_when_finished("UI/Title.bntx.zs", key);
	patches.store_when_finished("Not/Emitted.zs", key);
	assert(patches.current.len() == 1);
	Patched patched = patches.current.get("UI/Title.bntx.zs")!!;
	assert(patched.has_store_finished_as && bytes_equal(&patched.store_finished_as, &key));

	patches.emit("UI/Title.bntx.zs", "", "title again", zstd::NO_DICTIONARY, true)!!;
	patched = patches.current.get("UI/Title.bntx.zs")!!;
	assert(!patched.has_store_finished_as);
}

fn void paths_sort_by_their_bytes() @test
{
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 64 * 1024);
	defer keep_arena.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	World game_world;
	PatchSet patches;
	patches.init(&keep_arena, &scratch, &game_world);
	defer patches.free();

	String[] paths_in_emit_order = { "b", "a", "B", "a/b", "ab", "a\xff", "\xff", "Z", "a0", "" };
	foreach (path : paths_in_emit_order) patches.emit(path, "original", "new", "dic", true)!!;
	String[] sorted = patches.sorted_paths(&keep_arena);
	String[] expected = { "", "B", "Z", "a", "a/b", "a0", "ab", "a\xff", "b", "\xff" };
	assert(sorted.len == expected.len);
	foreach (index, path : sorted) assert(path == expected[index], "position %d: %s", index, path);
}

fn void the_scratch_arena_keeps_its_pages_up_to_the_limit() @test
{
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	Allocator step = scratch.allocator();
	(void)alloc::malloc(step, 3 * 1024 * 1024);
	usz held = scratch.held_bytes();
	assert(held >= 3 * 1024 * 1024);

	// under the limit: the pages stay for the next step, and are used again
	scratch.reset(patchset::SCRATCH_RETAIN);
	assert(scratch.held_bytes() == held);
	(void)alloc::malloc(step, 3 * 1024 * 1024);
	assert(scratch.held_bytes() == held);

	// over the limit: all given back
	scratch.reset(1024);
	assert(scratch.held_bytes() == 0);
	(void)alloc::malloc(step, 1000);
	assert(scratch.held_bytes() > 0);
}

fn void a_missing_original_is_a_game_files_fault() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("patchset_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(mem, &scratch, game_world);
	defer patches.free();
	assert(@catch(patches.read("Nope/missing.bin")) == world::GAME_FILES);
	assert(@catch(patches.read("Nope/missing.bfevfl.zs")) == world::GAME_FILES);
}

// --------------------------------------------------------------------------------------- against the Zig harness

const String EVENT_FLOW_ACTION_GUIDE = "Event/EventFlow/ActionGuide.bfevfl.zs";
const String EVENT_FLOW_ALL_SAGE = "Event/EventFlow/AllSage.bfevfl.zs";
const String EVENT_FLOW_COW = "Event/EventFlow/Animal_Cow.bfevfl.zs";
const String HORSE_LOGIC_MODULE = "AI/HorseMoveByRail.module.ainb";

<* What the Zig harness (patchset_dump.zig in the thread's notes) printed for the romfs. *>
const String[] ZIG_SCENARIO_LINES = {
	"READ orig Event/EventFlow/ActionGuide.bfevfl.zs len=20160 fnv=cb2c47c77907a497 dict=zs.zsdic",
	"READ orig AI/HorseMoveByRail.module.ainb len=1534 fnv=cec34b21cbfec5a6 dict=-null-",
	"READ missing Nope/missing.bin error=GameFiles",
	"READ missing Nope/missing.bfevfl.zs error=GameFiles",
	"STATE after-first count=2",
	" P AI/HorseMoveByRail.module.ainb len=1537 fnv=65870ff59e5cf172 dict=-null- compressed=false finished=false unpacked=1537 original=1534 store=-null-",
	" P Event/EventFlow/ActionGuide.bfevfl.zs len=10080 fnv=452d28bf26b2d67e dict=zs.zsdic compressed=true finished=false unpacked=10080 original=20160 store=-null-",
	"READ patched Event/EventFlow/ActionGuide.bfevfl.zs len=10080 fnv=452d28bf26b2d67e dict=zs.zsdic",
	"emitFinished twice: NotAsExpected",
	"emitFinished emitted: NotAsExpected",
	"READ finished Event/EventFlow/AllSage.bfevfl.zs len=69657 fnv=eaefc33cfc3c1eff dict=zs.zsdic",
	"READ broken Event/EventFlow/Broken.bfevfl.zs error=InvalidData",
	"STATE stored count=4",
	" P AI/HorseMoveByRail.module.ainb len=1537 fnv=65870ff59e5cf172 dict=-null- compressed=false finished=false unpacked=1537 original=1534 store=01080f161d242b323940474e555c636a71787f868d949ba2a9b0b7bec5ccd3da",
	" P Event/EventFlow/ActionGuide.bfevfl.zs len=30240 fnv=e8621778f3241dfe dict=zs.zsdic compressed=true finished=false unpacked=30240 original=20160 store=-null-",
	" P Event/EventFlow/AllSage.bfevfl.zs len=0 fnv=cbf29ce484222325 dict=-null- compressed=true finished=true unpacked=69657 original=4321 store=01080f161d242b323940474e555c636a71787f868d949ba2a9b0b7bec5ccd3da",
	" P Event/EventFlow/Broken.bfevfl.zs len=0 fnv=cbf29ce484222325 dict=-null- compressed=true finished=true unpacked=15 original=0 store=-null-",
	"STATE final count=15",
	" P  len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P AI/HorseMoveByRail.module.ainb len=0 fnv=cbf29ce484222325 dict=-null- compressed=false finished=false unpacked=0 original=1534 store=-null-",
	" P B len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P Event/EventFlow/ActionGuide.bfevfl.zs len=30240 fnv=e8621778f3241dfe dict=zs.zsdic compressed=true finished=false unpacked=30240 original=20160 store=-null-",
	" P Event/EventFlow/AllSage.bfevfl.zs len=10 fnv=49351d382e8d0ff8 dict=zs.zsdic compressed=true finished=false unpacked=10 original=4321 store=-null-",
	" P Event/EventFlow/Animal_Cow.bfevfl.zs len=3 fnv=bff4aa198026f420 dict=zs.zsdic compressed=true finished=false unpacked=3 original=6 store=-null-",
	" P Event/EventFlow/Broken.bfevfl.zs len=0 fnv=cbf29ce484222325 dict=-null- compressed=true finished=true unpacked=15 original=0 store=-null-",
	" P Z len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P a len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P a/b len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P a0 len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P ab len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P a\xff len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P b len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
	" P \xff len=3 fnv=2138d5192571b731 dict=dic compressed=true finished=false unpacked=3 original=8 store=-null-",
};

fn void show_read(List{String}* lines, PatchSet* patches, Allocator allocator, String label, String rel) @local
{
	Latest? latest = patches.read_into(allocator, rel);
	if (catch failure = latest)
	{
		lines.push(string::format(mem, "READ %s %s error=%s", label, rel, patchset::patch_fault_name(failure)));
		return;
	}
	lines.push(string::format(mem, "READ %s %s len=%d fnv=%x dict=%s", label, rel, latest.data.len,
		fingerprint(latest.data), text_or_null(latest.dictionary)));
}

fn void show_all(List{String}* lines, PatchSet* patches, String label) @local => @pool()
{
	String[] paths = patches.sorted_paths(tmem);
	lines.push(string::format(mem, "STATE %s count=%d", label, paths.len));
	foreach (rel : paths)
	{
		Patched patched = patches.current.get(rel)!!;
		DString line;
		line.init(tmem);
		line.appendf(" P %s len=%d fnv=%x dict=%s compressed=%s finished=%s unpacked=%d original=%d store=", rel,
			patched.data.len, fingerprint(patched.data), text_or_null(patched.dictionary), patched.compressed,
			patched.has_finished, patched.unpacked_length(), patches.original_length.get(rel)!!);
		if (patched.has_store_finished_as)
		{
			foreach (byte : patched.store_finished_as) line.appendf("%02x", byte);
		}
		else
		{
			line.append("-null-");
		}
		lines.push(line.copy_str(mem));
	}
}

fn void same_scenario_as_the_zig_patchset() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("patchset_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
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
	List{String} lines;
	lines.init(keep);

	show_read(&lines, &patches, patches.allocator, "orig", EVENT_FLOW_ACTION_GUIDE);
	show_read(&lines, &patches, patches.allocator, "orig", HORSE_LOGIC_MODULE);
	show_read(&lines, &patches, patches.allocator, "missing", "Nope/missing.bin");
	show_read(&lines, &patches, patches.allocator, "missing", "Nope/missing.bfevfl.zs");

	// first emit of the action guide: half of it
	Latest action_guide = patches.read(EVENT_FLOW_ACTION_GUIDE)!!;
	patches.emit_zs(EVENT_FLOW_ACTION_GUIDE, action_guide, action_guide.data[:action_guide.data.len / 2])!!;
	Latest horse = patches.read(HORSE_LOGIC_MODULE)!!;
	char[] grown = alloc::alloc_array(patches.allocator, char, horse.data.len + 3);
	grown[:horse.data.len] = horse.data[..];
	grown[horse.data.len..] = ((char[])"abc")[..];
	patches.emit(HORSE_LOGIC_MODULE, horse.data, grown, zstd::NO_DICTIONARY, false)!!;
	patches.end_step();
	show_all(&lines, &patches, "after-first");
	show_read(&lines, &patches, patches.allocator, "patched", EVENT_FLOW_ACTION_GUIDE);

	// second emit of the action guide (from the patched version): three times the data; the original length stays
	Latest patched_guide = patches.read(EVENT_FLOW_ACTION_GUIDE)!!;
	sz part = patched_guide.data.len;
	char[] three_times = alloc::alloc_array(patches.allocator, char, part * 3);
	for (sz copy_index = 0; copy_index < 3; copy_index++) three_times[copy_index * part:part] = patched_guide.data[..];
	patches.emit_zs(EVENT_FLOW_ACTION_GUIDE, patched_guide, three_times)!!;
	patches.end_step();

	// a finished file (made from the AllSage flow's original, compressed with its dictionary)
	Latest all_sage = patches.read(EVENT_FLOW_ALL_SAGE)!!;
	char[] payload = alloc::alloc_array(keep, char, all_sage.data.len + 9);
	payload[:all_sage.data.len] = all_sage.data[..];
	payload[all_sage.data.len..] = ((char[])"finished!")[..];
	char[] compressed = game_world.zs.compress(keep, payload, all_sage.dictionary)!!;
	patches.end_step();
	patches.emit_finished(EVENT_FLOW_ALL_SAGE, { .compressed = compressed, .unpacked_length = payload.len, .original_unpacked_length = 4321 })!!;
	if (catch failure = patches.emit_finished(EVENT_FLOW_ALL_SAGE, { .compressed = compressed, .unpacked_length = 1, .original_unpacked_length = 1 }))
	{
		lines.push(string::format(mem, "emitFinished twice: %s", patchset::patch_fault_name(failure)));
	}
	if (catch failure = patches.emit_finished(EVENT_FLOW_ACTION_GUIDE, { .compressed = compressed, .unpacked_length = 1, .original_unpacked_length = 1 }))
	{
		lines.push(string::format(mem, "emitFinished emitted: %s", patchset::patch_fault_name(failure)));
	}
	{
		DynamicArenaAllocator file_arena = patches.file_arena();
		defer file_arena.free();
		show_read(&lines, &patches, &file_arena, "finished", EVENT_FLOW_ALL_SAGE);
	}
	// a damaged finished file
	patches.emit_finished("Event/EventFlow/Broken.bfevfl.zs", { .compressed = "not zstd at all", .unpacked_length = 15 })!!;
	show_read(&lines, &patches, patches.allocator, "broken", "Event/EventFlow/Broken.bfevfl.zs");

	// store requests
	CacheKey key;
	foreach (index, &byte : key) *byte = (char)(index * 7 + 1);
	patches.store_when_finished(HORSE_LOGIC_MODULE, key);
	patches.store_when_finished(EVENT_FLOW_ALL_SAGE, key);
	patches.store_when_finished("Not/emitted.zs", key);
	show_all(&lines, &patches, "stored");

	// re-emits drop the request and the finished file
	patches.emit(HORSE_LOGIC_MODULE, "", "", zstd::NO_DICTIONARY, false)!!;
	Latest finished_sage = patches.read(EVENT_FLOW_ALL_SAGE)!!;
	patches.emit_zs(EVENT_FLOW_ALL_SAGE, finished_sage, finished_sage.data[:10])!!;
	patches.end_step();

	// ordering: bytes, prefixes first
	String[] odd_paths = { "b", "a", "B", "a/b", "ab", "a\xff", "\xff", "Z", "a0", "" };
	foreach (path : odd_paths) patches.emit(path, "original", "new", "dic", true)!!;
	patches.emit_zs(EVENT_FLOW_COW, { .data = "abcdef", .dictionary = "zs.zsdic" }, "xyz")!!;
	show_all(&lines, &patches, "final");

	defer { foreach (line : lines) free(line); }
	assert(lines.len() == ZIG_SCENARIO_LINES.len, "%d lines, Zig printed %d", lines.len(), ZIG_SCENARIO_LINES.len);
	foreach (index, line : lines)
	{
		assert(line == ZIG_SCENARIO_LINES[index], "line %d:\n  C3:  %s\n  Zig: %s", index, line, ZIG_SCENARIO_LINES[index]);
	}
}
