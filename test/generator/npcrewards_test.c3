// Tests for goggles::generator::npcrewards (src/generator/npcrewards.c3) and its tables (npc_tables.c3).
//
// The Zig module's one test is ported (`a_gift_holding_an_ocarina_shows_a_built_prop`). `the_tables_are_zigs_bytes`
// pins every table row, decoded straight from the frozen npc_tables.zig (its string escapes included).
// `the_gift_scenarios_come_out_as_zigs` compares with a throwaway Zig program built from the frozen sources (release
// 0.8.9; gift-parity-harness.zig in the thread's notes), run on the extracted romfs: every gift location given one
// item (ten items: progressive lines, Ocarinas, the Weird Egg, junk), nothing changed, a mixed list (an unknown
// location, a progressive item at the Deku Tree's important display) and the failures (an item without an actor, a
// scene changed twice). Each runs use_item_window_for_kept_important_displays, swap_models (with the chest display
// props of pickups for the Ocarinas) and write_text on one patch set; every progress line, result or failure and
// emitted file (length, FNV-1a, dictionary) is pinned by the output's length and FNV-1a. progressive_pickups_test
// runs the same steps on baseline seeds' fill results. The romfs test returns early when the game files are missing,
// so the suite runs on any computer.
module goggles::tests::generator::npcrewards_test;
import goggles::generator::npcrewards, goggles::generator::npc_tables;
import goggles::generator::patchset, goggles::generator::pickups;
import goggles::formats::restbl;
import goggles::logic::logic;
import goggles::game::world;
import goggles::core::progress, goggles::core::fs;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

fn ulong fnv1a(char[] data) @local
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

// ------------------------------------------------------------------------------------------------ small parts

fn void a_gift_holding_an_ocarina_shows_a_built_prop() @test
{
	assert(npcrewards::built_prop_item_base("Progressive_Ocarina") == "Ocarina_Fairy");
	assert(npcrewards::built_prop_item_base("Ocarina_Time") == "Ocarina_Time");
	assert(npcrewards::built_prop_item_base("Ocarina_Fairy") == "Ocarina_Fairy");
	assert(npcrewards::built_prop_item_base("Hookshot").ptr == null);
	assert(npcrewards::built_prop_item_base("BulletBag_Medium").ptr == null);
}

<* Zig's tables, decoded from npc_tables.zig: "location|flow|actor|<0/1>\n" per display row, then
   "location|file|label|old|new|\n" per line: 3967 bytes. *>
const ulong ZIG_TABLES_FNV = 0x0d985444528d78d0;
const usz ZIG_TABLES_LENGTH = 3967;

fn void the_tables_are_zigs_bytes() @test
{
	DString rows;
	rows.init(mem);
	defer rows.free();
	foreach (display : npc_tables::DISPLAY)
	{
		rows.appendf("%s|%s|%s|%s\n", display.location, display.flow, display.actor, display.shows_important_item_display ? "1" : "0");
	}
	foreach (line : npc_tables::LINES)
	{
		rows.appendf("%s|%s|%s|", line.location, line.file, line.label);
		// the fragments hold zero bytes: appended as bytes, not formatted
		rows.append((String)line.old);
		rows.append('|');
		rows.append((String)line.new);
		rows.append("|\n");
		// every new text names the item once
		usz markers = 0;
		foreach (c : line.new) if (c == 0x01) markers++;
		assert(markers == 1, "%s %s", line.file, line.label);
	}
	assert((usz)rows.len() == ZIG_TABLES_LENGTH, "tables length %d", rows.len());
	assert(fnv1a(rows.str_view()) == ZIG_TABLES_FNV, "tables FNV-1a %x", fnv1a(rows.str_view()));
}

// ------------------------------------------------------------------------------- compared with the Zig program

alias LineList @local = List{String};

fn void keep_progress_line(void* context, String line) @local
{
	LineList* lines = context;
	lines.push(line.copy(lines.allocator));
}

<* One scenario's patch set, progress lines and pickup cloner (the chest display props). *>
struct GiftRun @local
{
	DynamicArenaAllocator keep_arena;
	ScratchArena scratch;
	PatchSet patches;
	LineList lines;
	Progress reporter;
	Restbl size_table;
	PickupCloner cloner;
}

fn void GiftRun.init(&self, World* game_world)
{
	self.keep_arena.init(mem, 1024 * 1024);
	self.scratch.init(mem);
	self.patches.init(&self.keep_arena, &self.scratch, game_world);
	self.lines.init(&self.keep_arena);
	self.reporter = { .context = &self.lines, .write_fn = &keep_progress_line };
	String size_table_rel = game_world.find(&self.keep_arena, "System/Resource", "ResourceSizeTable")!!;
	Latest size_table_original = self.patches.read(size_table_rel)!!;
	self.size_table = restbl::parse(&self.keep_arena, size_table_original.data)!!;
	self.patches.end_step();
	self.cloner.init(game_world, &self.patches, &self.size_table, &self.reporter);
}

fn void GiftRun.free(&self)
{
	self.cloner.free();
	self.size_table.free();
	self.patches.free();
	self.scratch.free();
	self.keep_arena.free();
}

fn void GiftRun.print_lines(&self, DString* out)
{
	foreach (line : self.lines) out.appendf("L %s\n", line);
	self.lines.clear();
}

<* "R <what> <count>" or "E <what> <Zig error name> <message>", after the step's progress lines. *>
macro void GiftRun.@result(&self, DString* out, String what, #step)
{
	usz? done = #step;
	self.print_lines(out);
	if (catch failure = done)
	{
		out.appendf("E %s %s %s\n", what, patchset::patch_fault_name(failure), self.reporter.failure_message());
	}
	else
	{
		out.appendf("R %s %d\n", what, done);
	}
	self.patches.end_step();
}

fn void GiftRun.print_files(&self, DString* out)
{
	foreach (rel : self.patches.sorted_paths(&self.keep_arena))
	{
		Patched patched = self.patches.current.get(rel)!!;
		String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
		out.appendf("P %s len=%d fnv=%x dict=%s\n", rel, patched.data.len, fnv1a(patched.data), dictionary);
	}
}

<* The gift steps of patches, as the Zig program makes them: props, the kept display, models, text. *>
fn void gift_steps(DString* out, GiftRun* run, World* game_world, npcrewards::Changed[] changed, bool kept, bool twice) @local
{
	List{npcrewards::BuiltProp} props;
	props.init(&run.keep_arena);
	foreach (gift : changed)
	{
		String name = game_world.items.name(gift.item);
		out.appendf("C %s %s\n", gift.location, name);
		String base = npcrewards::built_prop_item_base(name);
		if (!base.ptr) continue;
		String? prop = run.cloner.chest_display_actor(base);
		if (catch failure = prop)
		{
			out.appendf("B %s %s error %s\n", name, base, patchset::patch_fault_name(failure));
			continue;
		}
		out.appendf("B %s %s %s\n", name, base, prop.ptr ? prop : "-null-");
		if (prop.ptr) props.push({ .item = gift.item, .actor = prop });
	}
	run.print_lines(out);
	if (kept)
	{
		run.@result(out, "kept", npcrewards::use_item_window_for_kept_important_displays(game_world, &run.patches, changed, &run.reporter));
	}
	run.@result(out, "models", npcrewards::swap_models(game_world, &run.patches, changed, props.array_view(), &run.reporter));
	if (twice)
	{
		run.@result(out, "models-again", npcrewards::swap_models(game_world, &run.patches, changed, props.array_view(), &run.reporter));
	}
	run.@result(out, "text", npcrewards::write_text(game_world, &run.patches, changed, &run.reporter));
	if (twice) run.@result(out, "text-again", npcrewards::write_text(game_world, &run.patches, changed, &run.reporter));
	run.print_files(out);
}

fn bool has_name(List{String}* names, String name) @local
{
	foreach (entry : *names) if (entry == name) return true;
	return false;
}

<* the Zig program's gift scenarios: 34689 bytes, 586 lines *>
const ulong ZIG_GIFTS_OUTPUT_FNV = 0xfec63af6a060e5f2;
const usz ZIG_GIFTS_OUTPUT_LENGTH = 34689;

fn void the_gift_scenarios_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("npcrewards_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	DynamicArenaAllocator arena;
	arena.init(mem, 1024 * 1024);
	defer arena.free();

	// every gift location (each once, in table order) given one item
	List{String} gift_locations;
	gift_locations.init(&arena);
	foreach (display : npc_tables::DISPLAY) if (!has_name(&gift_locations, display.location)) gift_locations.push(display.location);
	foreach (line : npc_tables::LINES) if (!has_name(&gift_locations, line.location)) gift_locations.push(line.location);
	String[10] gift_items = { "Progressive_Strength", "Progressive_Ocarina", "Progressive_BulletBag", "Ocarina_Time",
		"WeirdEgg", "Heart_Container", "BombchuBundle_Small", "Rupee_Blue", "Hookshot", "Progressive_Wallet" };
	foreach (item_index, key : gift_items)
	{
		ItemId item = game_world.items.intern(key);
		List{npcrewards::Changed} changed;
		changed.init(&arena);
		foreach (location : gift_locations) changed.push({ .location = location, .item = item });
		GiftRun run;
		run.init(game_world);
		defer run.free();
		out.appendf("S gifts %s\n", key);
		gift_steps(&out, &run, game_world, changed.array_view(), true, item_index == 0);
	}
	{
		GiftRun run;
		run.init(game_world);
		defer run.free();
		out.append("S gifts none\n");
		gift_steps(&out, &run, game_world, {}, true, false);
	}
	{
		GiftRun run;
		run.init(game_world);
		defer run.free();
		out.append("S gifts mixed\n");
		npcrewards::Changed[7] mixed;
		mixed[0] = { .location = "LW Target in Woods", .item = game_world.items.intern("Progressive_Ocarina") };
		mixed[1] = { .location = "GF HBA Quiver", .item = game_world.items.intern("Progressive_Hookshot") };
		mixed[2] = { .location = "GF Horseback Archery", .item = game_world.items.intern("Heart_Piece") };
		mixed[3] = { .location = "Queen Gohma (Kokiri Emerald)", .item = game_world.items.intern("Progressive_Strength") };
		mixed[4] = { .location = "Rauru (Light Medallion)", .item = game_world.items.intern("Ocarina_Fairy") };
		mixed[5] = { .location = "No Such Gift", .item = game_world.items.intern("Hookshot") };
		mixed[6] = { .location = "LW Deku Theater Mask of Truth", .item = game_world.items.intern("Progressive_Scale") };
		gift_steps(&out, &run, game_world, &mixed, false, false);
	}
	{
		GiftRun run;
		run.init(game_world);
		defer run.free();
		out.append("S fail\n");
		npcrewards::Changed[1] bad;
		bad[0] = { .location = "DMT Biggoron", .item = game_world.items.intern("No_Such_Item") };
		gift_steps(&out, &run, game_world, &bad, true, true);
		run.@result(&out, "kept-again", npcrewards::use_item_window_for_kept_important_displays(game_world, &run.patches, &bad, &run.reporter));
	}
	assert((usz)out.len() == ZIG_GIFTS_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_GIFTS_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
