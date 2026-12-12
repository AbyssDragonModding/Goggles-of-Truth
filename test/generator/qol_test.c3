// Tests for goggles::generator::qol (src/generator/qol.c3).
//
// The Zig module has no tests of its own. The romfs test compares with a throwaway Zig program built from the frozen
// src/generator/qol.zig (release 0.8.9; qol-parity-harness.zig in the thread's notes), run on the extracted romfs:
// two rounds of every quality-of-life step in patches.zig's order on one patch set (the second round sees the first's
// edits, so the flow edits refuse, and varies the Anju cucco count and the Zora step), then Dampé's flow edit alone
// on the original flows with other dig spot gift lists (none, one, a spot the dig doesn't know, the prize spot). Every
// progress line, result or failure, emitted file (length, FNV-1a, dictionary, compressed flag, original length) and
// the resource size table written back is pinned by the output's length and FNV-1a. Set GOGGLES_QOL_DUMP to a path
// to write the output there for a diff. The romfs test returns early when the game files are missing, so the suite
// runs on any computer.
module goggles::tests::generator::qol_test;
import goggles::generator::qol, goggles::generator::patchset, goggles::generator::gamedata;
import goggles::formats::restbl;
import goggles::game::world, goggles::game::event_locations;
import goggles::core::progress, goggles::core::fs;
import std::io, std::collections::list, std::os::env;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------------------ small parts

<* Bytes that aren't an event flow are refused by every flow edit, with the failure message set. *>
fn void flow_edits_refuse_what_is_not_a_flow() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		char[] not_a_flow = "not an event flow at all".copy(tmem);
		assert(@catch(qol::memory_game_all_rewards(tmem, not_a_flow, &quiet)));
		assert(@catch(qol::bridge_quest_guard(tmem, not_a_flow, &quiet)));
		assert(@catch(qol::malon_later_visits_guard(tmem, not_a_flow, &quiet)));
		assert(@catch(qol::rolling_goron_quest_guards(tmem, not_a_flow, &quiet)));
		assert(@catch(qol::dampe_prize_at_shield_grave(tmem, not_a_flow, {}, &quiet)));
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

struct Harness @local
{
	DString* out;
	World* game_world;
	PatchSet* patches;
	LineList* lines;
	Progress* reporter;
}

fn void Harness.begin(&self, String step) => self.out.appendf("S %s\n", step);

<* The step's progress lines, then the step closed (the Zig program's `flush`). *>
fn void Harness.flush(&self)
{
	foreach (line : *self.lines) self.out.appendf("L %s\n", line);
	self.lines.clear();
	self.patches.end_step();
}

fn void Harness.fail(&self, fault failure)
{
	self.flush();
	self.out.appendf("E %s %s\n", patchset::patch_fault_name(failure), self.reporter.failure_message());
}

fn void Harness.ok(&self, String format, args...)
{
	self.flush();
	self.out.appendf("R ");
	self.out.appendf(format, ...args);
	self.out.appendf("\n");
}

macro void Harness.@report_bool(&self, #step)
{
	bool? result = #step;
	if (catch failure = result) { self.fail(failure); return; }
	self.ok("%s", result ? "true" : "false");
}

macro void Harness.@report_count(&self, #step)
{
	usz? result = #step;
	if (catch failure = result) { self.fail(failure); return; }
	self.ok("%d", result);
}

macro void Harness.@report_done(&self, #step)
{
	if (catch failure = #step) { self.fail(failure); return; }
	self.ok("done");
}

enum FlowEdit @local
{
	MEMORY,
	DAMPE,
	BRIDGE,
	MALON,
	GORON,
}

<* The Zig program's names of the flow edits (@tagName). *>
const String[5] FLOW_EDIT_NAMES @local = { "memory", "dampe", "bridge", "malon", "goron" };

fn void Harness.flow_edit(&self, FlowEdit kind, String rel, qol::DigSpotGift[] gifts)
{
	self.begin(FLOW_EDIT_NAMES[kind.ordinal]);
	if (!self.game_world.files.exists(rel))
	{
		self.ok("missing %s", rel);
		return;
	}
	Latest original = self.patches.read(rel)!!;
	Allocator scratch = self.patches.allocator;
	char[]? result;
	switch (kind)
	{
		case MEMORY: result = qol::memory_game_all_rewards(scratch, original.data, self.reporter);
		case DAMPE: result = qol::dampe_prize_at_shield_grave(scratch, original.data, gifts, self.reporter);
		case BRIDGE: result = qol::bridge_quest_guard(scratch, original.data, self.reporter);
		case MALON: result = qol::malon_later_visits_guard(scratch, original.data, self.reporter);
		case GORON: result = qol::rolling_goron_quest_guards(scratch, original.data, self.reporter);
	}
	if (catch failure = result)
	{
		self.fail(failure);
		return;
	}
	self.patches.emit_zs(rel, original, result)!!;
	self.ok("%s len=%d fnv=%x", rel, result.len, fnv1a(result));
}

<* One round of every step, in patches.zig's order. *>
fn void Harness.round(&self, Restbl* size_table, qol::DigSpotGift[] gifts, int cuccos, String zora_step)
{
	self.flow_edit(MEMORY, qol::MEMORY_GAME_FLOW, gifts);
	self.flow_edit(DAMPE, qol::DAMPE_FLOW, gifts);
	self.flow_edit(DAMPE, qol::DAMPE_FLOW_UPDATE, gifts);
	self.flow_edit(BRIDGE, qol::ALLSAGE_FLOW, gifts);
	self.flow_edit(MALON, qol::MALON_STEP_FLOW, gifts);
	self.flow_edit(GORON, qol::FIRE_QUEST_FLOW, gifts);

	self.begin("rolling goron schedule");
	self.@report_bool(qol::patch_rolling_goron_schedule(self.game_world, self.patches, self.reporter));
	self.begin("ganon trials");
	self.@report_done(qol::patch_ganon_trials(self.patches, self.reporter));
	self.begin("ocarina bridge");
	self.@report_bool(qol::patch_ocarina_bridge(self.game_world, self.patches, self.reporter));
	self.begin("saria song");
	self.@report_done(qol::patch_saria_song(self.game_world, self.patches, self.reporter, gamedata::SARIA_GATE_OLD, gamedata::SARIA_GATE_NEW));
	self.begin("open forest mido");
	self.@report_bool(qol::patch_open_forest_mido(self.patches, self.reporter));
	self.begin("kokiri schedules");
	self.@report_count(qol::patch_kokiri_schedules(self.game_world, self.patches, self.reporter));
	self.begin("open zora arrival");
	self.@report_bool(qol::patch_open_zora_arrival(self.patches, self.reporter, zora_step));
	self.begin("song teaching");
	self.@report_done(qol::patch_song_teaching(self.game_world, self.patches, self.reporter));
	self.begin("egg hatch guard");
	self.@report_done(qol::patch_egg_hatch_guard(self.patches, self.reporter));
	self.begin("dodongo bag bombs");
	self.@report_bool(qol::patch_dodongo_bag_bombs(self.game_world, self.patches, size_table, self.reporter));
	self.begin("anju");
	self.@report_done(qol::patch_anju(self.game_world, self.patches, self.reporter, cuccos));
	self.begin("big poe one");
	self.@report_bool(qol::patch_big_poe_one(self.patches, self.reporter));
	self.begin("gs any time");
	self.@report_done(qol::patch_gs_any_time(self.game_world, self.patches, self.reporter));
	self.begin("small chest dungeon items");
	self.@report_count(qol::patch_small_chest_dungeon_items(self.patches, self.reporter));
}

<* the Zig program's output: 12213 bytes, 173 lines (50 emitted files) *>
const ulong ZIG_QOL_OUTPUT_FNV = 0xb4bba5b5f56737e5;
const usz ZIG_QOL_OUTPUT_LENGTH = 12213;

fn void the_romfs_rounds_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("qol_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();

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
	Harness harness = { .out = &out, .game_world = game_world, .patches = &patches, .lines = &lines, .reporter = &reporter };

	String size_table_rel = game_world.find(&keep_arena, "System/Resource", "ResourceSizeTable")!!;
	Latest size_table_original = patches.read(size_table_rel)!!;
	Restbl size_table = restbl::parse(&keep_arena, size_table_original.data)!!;
	defer size_table.free();
	patches.end_step();

	// every dig spot's item, as patches.zig's dampeDigSpotGifts makes them
	qol::DigSpotGift[event_locations::dampe_dig_spots.len] gifts;
	foreach (index, spot : event_locations::dampe_dig_spots)
	{
		gifts[index] = { .soil = spot.soil, .dug_flag = spot.dug_flag, .actor = index % 2 == 0 ? "Obj_Rupee_Blue" : "Item_Bomb" };
	}
	// a spot the dig doesn't know, and the prize spot (both refused)
	qol::DigSpotGift[2] bad_gifts = {
		{ .soil = "Soil_A", .dug_flag = "Rando_DampeDig_Soil_A", .actor = "Obj_Rupee_Blue" },
		{ .soil = "Soil_Nowhere", .dug_flag = "Rando_X", .actor = "Obj_Rupee_Blue" },
	};
	qol::DigSpotGift[1] prize_gift = { { .soil = "Soil_BigHit_B", .dug_flag = "Rando_X", .actor = "Obj_Rupee_Blue" } };

	out.appendf("ROUND 1\n");
	harness.round(&size_table, &gifts, 1, gamedata::ZORA_OPEN_QUEST_STEP);
	out.appendf("ROUND 2\n");
	harness.round(&size_table, &gifts, 3, "Step05");

	// the tour's flow edit alone, on the original flows, with other gift lists
	out.appendf("DAMPE\n");
	qol::DigSpotGift[][4] gift_lists = { {}, gifts[0:1], &bad_gifts, &prize_gift };
	String[2] dampe_flows = { qol::DAMPE_FLOW, qol::DAMPE_FLOW_UPDATE };
	foreach (list : gift_lists)
	{
		foreach (rel : dampe_flows)
		{
			harness.begin("dampe alone");
			if (!game_world.files.exists(rel))
			{
				harness.ok("missing %s", rel);
				continue;
			}
			char[] data = game_world.read_zs(patches.allocator, rel)!!.data;
			char[]? edited = qol::dampe_prize_at_shield_grave(patches.allocator, data, list, &reporter);
			if (catch failure = edited)
			{
				harness.fail(failure);
				continue;
			}
			harness.ok("%s len=%d fnv=%x", rel, edited.len, fnv1a(edited));
		}
	}

	foreach (rel : patches.sorted_paths(&keep_arena))
	{
		Patched patched = patches.current.get(rel)!!;
		String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
		out.appendf("P %s len=%d fnv=%x dict=%s compressed=%s original=%d\n", rel, patched.data.len, fnv1a(patched.data),
			dictionary, patched.compressed ? "true" : "false", patches.original_length.get(rel)!!);
	}
	char[] table = size_table.serialize(&keep_arena)!!;
	out.appendf("T len=%d fnv=%x\n", table.len, fnv1a(table));

	String? dump_path = env::get_var(mem, "GOGGLES_QOL_DUMP");
	if (try dump_path)
	{
		defer free(dump_path);
		(void)fs::write_all(dump_path, out.str_view());
	}
	assert((usz)out.len() == ZIG_QOL_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_QOL_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
