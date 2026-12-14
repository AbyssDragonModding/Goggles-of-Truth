// Tests for goggles::generator::progressive_pickups (src/generator/progressive_pickups.c3).
//
// The Zig module's three tests are ported (`the_hook_gives_the_next_tier_of_a_ground_pickup`,
// `a_shelfs_item_is_applied_once_by_its_own_flag`, `shelf_item_names_stay_short_enough`). The romfs tests compare with
// a throwaway Zig program built from the frozen sources (release 0.8.9; gift-parity-harness.zig in the thread's
// notes):
// - `the_stand_in_scenarios_come_out_as_zigs`: progressive items put on chosen ground spots, chests and shop shelves
//   (and on event spots, which need no stand-in), then needs_of and build (twice for one: refused), and the gift steps
//   of npcrewards after them;
// - `three_seeds_come_out_as_zigs`: baseline seeds 1022, 1028 and 1075 (the most shelves, changed gifts and an Ocarina
//   prop) run through the fill as generator.zig does, then keyitems::build, needs_of / build and npcrewards on one
//   patch set, as patches.zig does. All 75 baseline seeds gave the same 220198 bytes as Zig (docs/api).
// Every progress line, result or failure and emitted file (length, FNV-1a, dictionary) is pinned by the output's
// length and FNV-1a. The romfs tests return early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::progressive_pickups_test;
import goggles::generator::progressive_pickups, goggles::generator::npcrewards, goggles::generator::keyitems;
import goggles::generator::patchset, goggles::generator::pickups, goggles::generator::fill;
import goggles::formats::evfl, goggles::formats::restbl;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::game::world;
import goggles::settings::settings, goggles::settings::randomize;
import goggles::core::progress, goggles::core::fs, goggles::core::rng;
import goggles::version;
import std::io, std::collections::list;

<* The Zig reference's placement_version: the seeds compared here are the Zig program's, made with it (the
 release's own logic_version is newer since 0.9.0 changed the placements). *>
const String ZIG_LOGIC_VERSION @local = "0.8.8";

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String OCARINA_TUTORIAL_ENTRY = "OpenActionGuideSceenForOcarina";

// ------------------------------------------------------------------------------------- the Zig module's tests

<* The Zig tests' flow: ActionGuide's two hooked entries (a wait each), the Ocarina tutorial entry, and the actors the
   hook uses. *>
fn char[] test_action_guide(Allocator a) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = "ActionGuide";
	flowchart.actors.init(a);
	flowchart.entry_points.init(a);
	foreach (name : (String[4]){ "GameSystemActor", "GameDataActor", "PouchSystemActor", "UISystemActor" })
	{
		evfl::Actor actor = evfl::new_actor(name);
		actor.params = evfl::new_container(a);
		actor.actions.init(a);
		if (name == "GameSystemActor") actor.actions.push("EventWait");
		flowchart.actors.push(actor);
	}
	foreach (index, entry_name : (String[3]){ "ActionGuide", "ActionGuideForShop", OCARINA_TUTORIAL_ENTRY })
	{
		flowchart.add_event(a, evfl::make_action(string::format(a, "Event%d", index), { 0, 0 }, evfl::NONE,
			evfl::container_from(a, { { "Frames", evfl::int_param(1) } })));
		evfl::EntryPoint entry = evfl::new_entry_point(entry_name);
		entry.main_event = (ushort)index;
		flowchart.entry_points.push(entry);
	}
	evfl::Document document = { .name = "ActionGuide", .flowchart = flowchart };
	return evfl::write(a, &document)!!;
}

fn String text_of(evfl::Event* event, String name) @local => event.params().get_string(name)!!;

fn void the_hook_gives_the_next_tier_of_a_ground_pickup() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		char[] data = test_action_guide(tmem);
		Chain* strength = progressive::chain_of_progressive_item("Progressive_Strength");
		Chain* ocarina = progressive::chain_of_progressive_item("Progressive_Ocarina");
		String[3] strength_actors = { "Item_Gauntlet_Goron", "Item_Gauntlet_Silver", "Item_Gauntlet_Gold" };
		String[2] ocarina_actors = { "Item_Ocarina_Fairy", "Item_Ocarina_Time" };
		progressive_pickups::StandIn[2] stand_ins = {
			{ .item = ocarina.ground_pickup_item, .line = ocarina, .once = false, .tier_actors = &ocarina_actors },
			{ .item = strength.ground_pickup_item, .line = strength, .once = false, .tier_actors = &strength_actors },
		};
		char[] written = progressive_pickups::add_hook(tmem, data, &stand_ins, &quiet)!!;
		evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
		evfl::Event[] events = result.events.array_view();
		evfl::EntryPoint entry = result.entry_points[0];

		// first: got the Progressive Ocarina? (the items in the order given)
		evfl::Event* got_ocarina = &events[entry.main_event];
		assert(result.is_query(got_ocarina, "GameDataActor", "EventQueryIsGameDataBool"));
		assert(text_of(got_ocarina, "GameDataName") == "IsGet.Item_Prog_Ocarina");
		// not got -> the Strength check -> not got -> the entry's original wait
		evfl::Event* got_strength = &events[got_ocarina.switch_event.cases[1].event];
		assert(text_of(got_strength, "GameDataName") == "IsGet.Item_Prog_Strength");
		assert(events[got_strength.switch_event.cases[1].event].name == "Event0");

		// got -> clear the flag -> held? -> remove -> own the Silver Gauntlets? (the highest check first)
		evfl::Event* clear = &events[got_strength.switch_event.cases[0].event];
		assert(text_of(clear, "GameDataName") == "IsGet.Item_Prog_Strength");
		assert(!clear.params().get("Value")!!.boolean);
		evfl::Event* held = &events[clear.action.next];
		assert(text_of(held, "Actor") == "Item_Prog_Strength");
		evfl::Event* remove = &events[held.switch_event.cases[0].event];
		assert(remove.params().get("Num")!!.integer == -1);
		evfl::Event* owns_silver = &events[remove.action.next];
		assert(remove.action.next == held.switch_event.cases[1].event);
		assert(text_of(owns_silver, "Actor") == "Armor_Adult_Gauntlet_Silver");
		evfl::Event* give_gold = &events[owns_silver.switch_event.cases[0].event];
		assert(text_of(give_gold, "Actor") == "Item_Gauntlet_Gold");
		evfl::Event* window_gold = &events[give_gold.action.next];
		assert(window_gold.sub_flow.entry_point == "DisplayGetByActorName");
		assert(text_of(window_gold, "ActorName") == "Item_Gauntlet_Gold");
		evfl::Event* fade_in = &events[window_gold.sub_flow.next];
		assert(result.is_action(fade_in, "UISystemActor", "EventEventFadeIn"));
		assert(events[fade_in.action.next].name == "Event0");
		evfl::Event* owns_bracelet = &events[owns_silver.switch_event.cases[1].event];
		assert(text_of(owns_bracelet, "Actor") == "Armor_Child_Gauntlet_Goron");
		evfl::Event* give_bracelet = &events[owns_bracelet.switch_event.cases[1].event];
		assert(text_of(give_bracelet, "Actor") == "Item_Gauntlet_Goron");

		// an Ocarina's window leads to its tutorial, then on to the Strength check
		evfl::Event* clear_ocarina = &events[got_ocarina.switch_event.cases[0].event];
		evfl::Event* held_ocarina = &events[clear_ocarina.action.next];
		evfl::Event* owns_fairy = &events[held_ocarina.switch_event.cases[1].event];
		evfl::Event* give_time = &events[owns_fairy.switch_event.cases[0].event];
		assert(text_of(give_time, "Actor") == "Item_Ocarina_Time");
		evfl::Event* tutorial = &events[events[events[give_time.action.next].sub_flow.next].action.next];
		assert(tutorial.sub_flow.entry_point == OCARINA_TUTORIAL_ENTRY);
		assert(got_ocarina.switch_event.cases[1].event == tutorial.sub_flow.next);

		// the entry lists every call it now reaches
		foreach (listed : entry.sub_flow_events) assert(events[listed].kind == SUB_FLOW);
		assert(entry.sub_flow_events.len() == 2 + 2 + 3);
		// the shop entry has its own copy of the checks, ending in its own first event
		evfl::EntryPoint shop_entry = result.entry_points[1];
		evfl::Event* shop_got = &events[shop_entry.main_event];
		assert(shop_got.name.ends_with("_Shop"));
		evfl::Event* shop_got_strength = &events[shop_got.switch_event.cases[1].event];
		assert(events[shop_got_strength.switch_event.cases[1].event].name == "Event1");
	};
}

fn void a_shelfs_item_is_applied_once_by_its_own_flag() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		char[] data = test_action_guide(tmem);
		Chain* hookshot = progressive::chain_of_progressive_item("Progressive_Hookshot");
		String name = progressive_pickups::shelf_item_name(tmem, 1, hookshot)!!;
		assert(name == "Item_PS1_Hookshot");
		String[2] actors = { "Item_Hookshot", "Item_Longshot" };
		progressive_pickups::StandIn[1] stand_ins = { { .item = name, .line = hookshot, .once = true, .tier_actors = &actors } };
		char[] written = progressive_pickups::add_hook(tmem, data, &stand_ins, &quiet)!!;
		evfl::Flowchart* result = evfl::read(tmem, written)!!.flowchart;
		evfl::Event[] events = result.events.array_view();

		// got it? -> applied? yes -> the entry's first event; no -> mark applied (true) -> held? ...
		evfl::Event* got = &events[result.entry_points[1].main_event];
		assert(text_of(got, "GameDataName") == "IsGet.Item_PS1_Hookshot");
		evfl::Event* applied = &events[got.switch_event.cases[0].event];
		assert(text_of(applied, "GameDataName") == "RandoProgApplied.Item_PS1_Hookshot");
		assert(events[applied.switch_event.cases[0].event].name == "Event1");
		evfl::Event* mark = &events[applied.switch_event.cases[1].event];
		assert(text_of(mark, "GameDataName") == "RandoProgApplied.Item_PS1_Hookshot");
		assert(mark.params().get("Value")!!.boolean);
		// the shelf's item stays in the pouch (the shop doesn't sell it again): straight on to the tier checks
		evfl::Event* owns_hookshot = &events[mark.action.next];
		assert(text_of(owns_hookshot, "Actor") == "Item_Hookshot");
		foreach (event : events) assert(!event.name.contains("Remove_PS1_Hookshot"));
	};
}

fn void shelf_item_names_stay_short_enough() @test
{
	@pool()
	{
		foreach (&line : progressive::chains)
		{
			String name = progressive_pickups::shelf_item_name(tmem, 999, line)!!;
			assert(name.len <= pickups::MAX_KEY_ITEM_NAME);
		}
	};
}

<* A hook asked for twice is refused, as is a flow without the Ocarina tutorial entry. *>
fn void a_flow_is_hooked_once() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		Chain* scale = progressive::chain_of_progressive_item("Progressive_Scale");
		String[2] actors = { "Item_Scale_Silver", "Item_Scale_Gold" };
		progressive_pickups::StandIn[1] stand_ins = { { .item = scale.ground_pickup_item, .line = scale, .tier_actors = &actors } };
		char[] once = progressive_pickups::add_hook(tmem, test_action_guide(tmem), &stand_ins, &quiet)!!;
		assert(@catch(progressive_pickups::add_hook(tmem, once, &stand_ins, &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "ActionGuide already has the progressive pickup checks");
		String[1] one_actor = { "Item_Scale_Silver" };
		stand_ins[0].tier_actors = &one_actor;
		assert(@catch(progressive_pickups::add_hook(tmem, test_action_guide(tmem), &stand_ins, &quiet)) == patchset::NOT_AS_EXPECTED);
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

<* One scenario's patch set, progress lines and pickup cloner. *>
struct PatchRun @local
{
	DynamicArenaAllocator keep_arena;
	ScratchArena scratch;
	PatchSet patches;
	LineList lines;
	Progress reporter;
	Restbl size_table;
	PickupCloner cloner;
}

fn void PatchRun.init(&self, World* game_world)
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

fn void PatchRun.free(&self)
{
	self.cloner.free();
	self.size_table.free();
	self.patches.free();
	self.scratch.free();
	self.keep_arena.free();
}

fn void PatchRun.print_lines(&self, DString* out)
{
	foreach (line : self.lines) out.appendf("L %s\n", line);
	self.lines.clear();
}

<* "R <what> <count>" or "E <what> <Zig error name> <message>", after the step's progress lines. *>
macro void PatchRun.@result(&self, DString* out, String what, #step)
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

fn void PatchRun.print_files(&self, DString* out)
{
	foreach (rel : self.patches.sorted_paths(&self.keep_arena))
	{
		Patched patched = self.patches.current.get(rel)!!;
		String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
		out.appendf("P %s len=%d fnv=%x dict=%s\n", rel, patched.data.len, fnv1a(patched.data), dictionary);
	}
}

fn String or_null(String text) @local => text.ptr ? text : "-null-";

<* The steps of patches.zig on one patch set: key items (with a plan), the stand-ins, then the gifts. *>
fn void patch_steps(DString* out, PatchRun* run, World* game_world, Plan* plan, ItemId[] placed, bool twice) @local
{
	Allocator a = &run.keep_arena;
	if (plan) run.@result(out, "keys", keyitems::build(game_world, &run.patches, &run.cloner, &plan.options, &run.reporter));
	progressive_pickups::Needs? needs = progressive_pickups::needs_of(a, game_world, placed);
	if (catch failure = needs)
	{
		out.appendf("E needs %s\n", patchset::patch_fault_name(failure));
	}
	else
	{
		foreach (line : needs.ground_lines) out.appendf("N ground %s\n", line.key);
		foreach (shelf : needs.shelves)
		{
			out.appendf("N shelf %d %s %s at=%s\n", shelf.location, shelf.line.key, shelf.item, or_null(needs.shelf_item_at(shelf.location)));
		}
		out.appendf("N count %d at0=%s\n", needs.count(), or_null(needs.shelf_item_at(0)));
		run.@result(out, "stand-ins", progressive_pickups::build(game_world, &run.patches, &run.cloner, needs, &run.reporter));
		if (twice) run.@result(out, "stand-ins-again", progressive_pickups::build(game_world, &run.patches, &run.cloner, needs, &run.reporter));
	}
	npcrewards::Changed[] changed = plan ? npcrewards::changed_locations(a, plan, placed) : {};
	List{npcrewards::BuiltProp} props;
	props.init(a);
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
		out.appendf("B %s %s %s\n", name, base, or_null(prop));
		if (prop.ptr) props.push({ .item = gift.item, .actor = prop });
	}
	run.print_lines(out);
	if (plan)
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

struct Spots @local
{
	String name;
	usz ground;
	usz chests;
	usz shops;
	bool twice;
}

<* the Zig program's stand-in scenarios: 6175 bytes, 105 lines *>
const ulong ZIG_STAND_INS_OUTPUT_FNV = 0x24623e63f5f6ddb8;
const usz ZIG_STAND_INS_OUTPUT_LENGTH = 6175;

fn void the_stand_in_scenarios_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("progressive_pickups_test: extracted romfs not found, skipped");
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
	usz location_count = (usz)game_world.locations.len();
	usz chain_count = progressive::chains.len;
	Spots[4] spot_sets = {
		{ .name = "ground", .ground = 8 },
		{ .name = "chests", .chests = 3 },
		{ .name = "shops", .shops = 12 },
		{ .name = "all", .ground = 3, .chests = 2, .shops = 5, .twice = true },
	};
	foreach (spots : spot_sets)
	{
		PatchRun run;
		run.init(game_world);
		defer run.free();
		out.appendf("S stand-ins %s\n", spots.name);
		ItemId[] placed = alloc::alloc_array(&arena, ItemId, (sz)location_count);
		placed[..] = fill::NO_ITEM;
		usz ground = 0;
		usz chests = 0;
		usz shops = 0;
		foreach (usz index, &loc : game_world.locations)
		{
			if (fill::is_ground_spot(loc) && ground < spots.ground)
			{
				placed[index] = game_world.items.intern(progressive::chains[(ground * 3) % chain_count].key);
				ground++;
			}
			else if (loc.kind == CHEST && chests < spots.chests)
			{
				placed[index] = game_world.items.intern(progressive::chains[(chests + 1) % chain_count].key);
				chests++;
			}
			else if (loc.kind == SHOP && shops < spots.shops)
			{
				placed[index] = game_world.items.intern(progressive::chains[(shops * 5) % chain_count].key);
				shops++;
			}
			else if (loc.kind == EVENT && index % 7 == 0)
			{
				// an event hand-over branches in its flow: no stand-in
				placed[index] = game_world.items.intern("Progressive_Hookshot");
			}
		}
		patch_steps(&out, &run, game_world, null, placed, spots.twice);
	}
	assert((usz)out.len() == ZIG_STAND_INS_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_STAND_INS_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}

<* One baseline seed as generator.zig fills it (the probe's exclusions, up to 40 attempts on one stream), then the
   patch steps on its placements. A fresh World per seed (a plan interns item names). *>
fn void run_seed(DString* out, String id, String seed, String settings_string) @local
{
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator arena;
	arena.init(mem, 1024 * 1024);
	defer arena.free();
	Allocator a = &arena;
	out.appendf("S seed %s\n", id);

	Settings chosen = settings::from_string(a, settings_string)!!;
	String seed_key = string::format(a, "%s|%s|%s", ZIG_LOGIC_VERSION, seed, settings_string);
	Rolled rolled = randomize::roll_random_choices(a, &chosen, seed_key);
	Settings* rolled_settings = alloc::new(a, Settings);
	*rolled_settings = rolled.settings;
	if (fill::starts_as_adult(rolled_settings, seed_key) && !rolled_settings.is(OPEN_FOREST, "open"))
	{
		rolled_settings.set(OPEN_FOREST, settings::choice_value("open"));
	}
	Plan* plan = fill::plan_init(a, game_world, rolled_settings, seed_key)!!;
	plan.chosen_settings = &chosen;
	{
		Filler probe = fill::filler_init(a, plan, 0, &quiet);
		List{ItemId} everything;
		everything.init(a);
		foreach (item : plan.pool) if (logic::is_read_by_logic(item)) everything.push(item);
		foreach (item : plan.fixed) if (item != fill::NO_ITEM) everything.push(item);
		ItemId[] none = alloc::alloc_array(a, ItemId, (sz)plan.fixed.len);
		none[..] = fill::NO_ITEM;
		Sweep full = probe.sweep(everything.array_view(), none);
		foreach (index : plan.shuffled)
		{
			if (!plan.reachable(index, &full.state) && !chosen.is(LOGIC_RULES, "none")) plan.excluded[index] = true;
		}
	}
	Rng stream = rng::from_text(seed_key);
	Filler* filler = null;
	for (usz attempt = 1; attempt <= 40; attempt++)
	{
		Filler* candidate = alloc::new(a, Filler);
		*candidate = fill::filler_init(a, plan, stream.next(), &quiet);
		if (catch failure = candidate.run())
		{
			assert(failure == fill::PLACEMENT_FAILED);
			continue;
		}
		if (!chosen.is(LOGIC_RULES, "none"))
		{
			Sweep result = candidate.sweep({}, candidate.contents());
			if (!result.state.is(WIN)) continue;
			if (chosen.is(REACHABLE_LOCATIONS, "all"))
			{
				usz missing = 0;
				foreach (index : plan.shuffled) if (!result.got[index] && !plan.excluded[index]) missing++;
				if (missing > 0) continue;
			}
		}
		filler = candidate;
		break;
	}
	assert(filler != null, "seed %s: no fill", id);
	PatchRun run;
	run.init(game_world);
	defer run.free();
	patch_steps(out, &run, game_world, plan, filler.contents(), false);
}

<* the Zig program's output for baseline seeds 1022, 1028 and 1075: 14651 bytes, 243 lines *>
const ulong ZIG_SEEDS_OUTPUT_FNV = 0x0dd7be1eacfc54f0;
const usz ZIG_SEEDS_OUTPUT_LENGTH = 14651;

fn void three_seeds_come_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("progressive_pickups_test: extracted romfs not found, skipped");
		return;
	}
	DString out;
	out.init(mem);
	defer out.free();
	// the settings strings of docs/BASELINE.md's seeds (seed-baseline/zig/seed_<id>/settings.txt)
	run_seed(&out, "1022", "1022", "eJx9kMFOxDAMRP8l5z1y2p-xnMRNA6kd2QnVCvHvmAIFaYFLFPl5Zmy_BOTHCcIEaaYk4bpgM7qEiAWibNGABaJiokbjpFmycHHw1XWStfKAXG1ojXNU4XB1r4acKIdL2LAbJNk6mpGrwjNybQ0dKVaOsntYzYUcbZSxNbcwp4ZaEcxTQZL_Gc9ISzojdK3pcFTkLBvsrvWJHa_S_6fmM4ybw4ejMJelEWTcur-1gHUZLh066Rt_DnFX_61XaUfN7-nIt30lpR85OjvRneTY6b7q6_9hs1PVDFTKqRmoo_q58Djmx94uGPJEfG7sZwivb2lpvbQ");
	run_seed(&out, "1028", "1028", "eJx9kMFuwzAIht_F5x536ssgbBOXNYEI40XVtHcvrbZsUrZdLIuP78f4PaG8DlAhKKMUTecJ506nlLFB1iV3EIVsWGgm32nVqtICfHXt5MLiULm7cR7OKumcRg-593RKhixZtwjk2igQvZHdPKQWtKMxQo9k0BJ3wT22FxsZVuNCMSsZLXglaIziD_Gi67-wo7Dfgr08C2OaZoKKyxonN-irephug77x5xMO9d96jTa0-hiOctsuZPRjjo2V6KA8NzpWY_k_YjZiq0Ct7Y6jefwc4PMrDaXqEoLrlWTfGOc5fdwBPUGy9A");
	run_seed(&out, "1075", "1075", "eJxtjzEOwzAIRe_C3LFTL2Nhl8RWXIgwVmRVvXvsDqmUdH3_wYc3eCnFLdQKPAC5bZGU4AZZ5hSc1kwjYOEBlTBE9JlcloCWhEfoCW3ALpQoa0FO1jq_f0Gdpu6vYl01rfRjShvq89R7hHUluoyUoNVfqfB8XvPCnP-8ZbIQHxd2Bz47PbJdSQ");
	assert((usz)out.len() == ZIG_SEEDS_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_SEEDS_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
