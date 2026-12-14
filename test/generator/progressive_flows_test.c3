// Tests for goggles::generator::progressive_flows (src/generator/progressive_flows.c3).
//
// The Zig module's two tests are ported (`a_copys_name_marks_its_original`,
// `a_hand_over_branches_on_the_tiers_owned_highest_first`); the synthetic ones after them cover the item window,
// branch_event, the pouch actor added to a flow without one, and the failures.
// `same_results_as_zig_on_every_game_flow` pins the output of a throwaway Zig program built from the frozen
// progressive_flows.zig, flows.zig, evfl.zig, evfl_view.zig, progressive.zig and Progress.zig: one scenario per game
// flow (all 914 of the romfs's Event/EventFlow/*.bfevfl.zs), one line each (failure messages and an FNV-1a
// fingerprint of every written flow). It reads the extracted romfs and is skipped when that is missing. Set
// GOGGLES_PROGRESSIVE_FLOWS_DUMP to a file path to have it write its lines there for comparison.
module goggles::tests::generator::progressive_flows;
import goggles::generator::progressive_flows;
import goggles::generator::flows;
import goggles::generator::patchset;
import goggles::formats::evfl;
import goggles::formats::evfl_view;
import goggles::formats::zstd;
import goggles::logic::progressive;
import goggles::core::progress;
import goggles::core::fs;
import std::io, std::os::env, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String POUCH_ACTOR = "PouchSystemActor";
const String OWNS_QUERY = "EventQueryIsExistInPouch";

// ------------------------------------------------------------------------------------------------- helpers

<*
 The Zig test's flow "TestGift":
   actors   0 `system_actor_name` (no parameters... an empty container), action EventWait
   events   0 EventWait {Frames=1} -> 1, 1 call GetPouchContent/GetPouchContentByActorName {ActorName=Item_Gauntlet_Goron}
   entries  Start -> 0, listing call 1
*>
fn evfl::Flowchart* gift_flowchart(Allocator a, String system_actor_name) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = "TestGift";
	flowchart.actors.init(a);
	flowchart.entry_points.init(a);
	evfl::Actor system = evfl::new_actor(system_actor_name);
	system.params = evfl::new_container(a);
	system.actions.init(a);
	system.actions.push("EventWait");
	flowchart.actors.push(system);
	flowchart.add_event(a, evfl::make_action("Event0", { 0, 0 }, 1, evfl::container_from(a, { { "Frames", evfl::int_param(1) } })));
	flowchart.add_event(a, evfl::make_sub_flow("Event1", "GetPouchContent", "GetPouchContentByActorName", evfl::NONE,
		evfl::container_from(a, { { "ActorName", evfl::string_param("Item_Gauntlet_Goron") } })));
	evfl::EntryPoint entry = evfl::new_entry_point("Start");
	entry.main_event = 0;
	entry.sub_flow_events.init(a);
	entry.sub_flow_events.push(1);
	flowchart.entry_points.push(entry);
	return flowchart;
}

fn char[] gift_flow_bytes(Allocator a, String system_actor_name = "GameSystemActor") @local
{
	evfl::Document document = { .name = "TestGift", .flowchart = gift_flowchart(a, system_actor_name) };
	return evfl::write(a, &document)!!;
}

String[3] gauntlet_actors = { "Item_Gauntlet_Goron", "Item_Gauntlet_Silver", "Item_Gauntlet_Gold" };

fn progressive_flows::HandOver gauntlet_hand_over(usz offset, bool shows_item_only) @local
{
	return {
		.item_offset = offset,
		.chain = progressive::chain_of_progressive_item("Progressive_Strength"),
		.tier_actors = &gauntlet_actors,
		.shows_item_only = shows_item_only,
	};
}

<* Branches the gift flow's call with the gauntlets and reads the result back. *>
fn evfl::Flowchart* branched_gift(Allocator a, bool shows_item_only) @local
{
	char[] data = gift_flow_bytes(a);
	evfl_view::View view;
	view.init(a, data)!!;
	defer view.free();
	usz offset = (usz)view.flowcharts[0].events[1].params.string_offset("ActorName")!!;
	Progress quiet = progress::silent();
	char[] written = progressive_flows::branch_hand_overs(a, data, &view, { gauntlet_hand_over(offset, shows_item_only) }, "TestGift", &quiet)!!;
	return evfl::read(a, written)!!.flowchart;
}

fn String item_of(evfl::Event event, String parameter) @local => event.params().get_string(parameter)!!;

// --------------------------------------------------------------------------------------------- ported tests

fn void a_copys_name_marks_its_original() @test
{
	assert(progressive_flows::is_copy_of("Event322_RandoProgressive2", "Event322"));
	assert(!progressive_flows::is_copy_of("Event3220_RandoProgressive2", "Event322"));
	assert(!progressive_flows::is_copy_of("Event322", "Event322"));
}

fn void a_hand_over_branches_on_the_tiers_owned_highest_first() @test
{
	@pool()
	{
		evfl::Flowchart* result = branched_gift(tmem, false);
		// the wait still leads to index 1, now the check for the Silver Gauntlets
		evfl::Event top = result.events[1];
		assert(result.is_query(&top, POUCH_ACTOR, OWNS_QUERY));
		assert(item_of(top, "Actor") == "Armor_Adult_Gauntlet_Silver");
		evfl::Event owned_silver = result.events[top.switch_event.cases[0].event];
		assert(item_of(owned_silver, "ActorName") == "Item_Gauntlet_Gold");
		evfl::Event lower = result.events[top.switch_event.cases[1].event];
		assert(item_of(lower, "Actor") == "Armor_Child_Gauntlet_Goron");
		evfl::Event owned_bracelet = result.events[lower.switch_event.cases[0].event];
		assert(item_of(owned_bracelet, "ActorName") == "Item_Gauntlet_Silver");
		evfl::Event nothing_owned = result.events[lower.switch_event.cases[1].event];
		assert(nothing_owned.name == "Event1");
		assert(item_of(nothing_owned, "ActorName") == "Item_Gauntlet_Goron");
		// the entry point lists all three calls
		assert(result.entry_points[0].sub_flow_events.len() == 3);
		foreach (listed : result.entry_points[0].sub_flow_events) assert(result.events[listed].kind == SUB_FLOW);
	};
}

// ------------------------------------------------------------------------------------------------ synthetic

fn void tier_checks_are_named_after_the_hand_over() @test
{
	assert(progressive_flows::is_owns_check("Event1_RandoOwns2"));
	assert(!progressive_flows::is_owns_check("Event1_RandoProgressive2"));
	assert(progressive_flows::COPY_SUFFIX == "_RandoProgressive");
	@pool()
	{
		evfl::Flowchart* result = branched_gift(tmem, false);
		// events: 0 wait, 1 check (tier 2), 2 Event1 (tier 1), 3 tier 2 copy, 4 tier 3 copy, 5 check (tier 1)
		assert(result.events.len() == 6);
		assert(result.events[1].name == "Event1_RandoOwns2");
		assert(result.events[2].name == "Event1");
		assert(result.events[3].name == "Event1_RandoProgressive2");
		assert(result.events[4].name == "Event1_RandoProgressive3");
		assert(result.events[5].name == "Event1_RandoOwns1");
		assert(progressive_flows::is_copy_of(result.events[4].name, "Event1"));
		// the cases: 0 owned, 1 not owned
		assert(result.events[1].switch_event.cases[0].value == 0 && result.events[1].switch_event.cases[1].value == 1);
		assert(result.events[5].params().get("Num")!!.as_int()!! == 1);
		// the entry point lists the moved call first (in the old slot's place), then the copies
		assert(result.entry_points[0].sub_flow_events[0] == 2);
	};
}

fn void an_item_window_asks_for_the_tier_just_handed_over() @test
{
	@pool()
	{
		evfl::Flowchart* result = branched_gift(tmem, true);
		evfl::Event top = result.events[1];
		assert(item_of(top, "Actor") == "Armor_Adult_Gauntlet_Gold");
		assert(item_of(result.events[top.switch_event.cases[0].event], "ActorName") == "Item_Gauntlet_Gold");
		evfl::Event lower = result.events[top.switch_event.cases[1].event];
		assert(item_of(lower, "Actor") == "Armor_Adult_Gauntlet_Silver");
		assert(item_of(result.events[lower.switch_event.cases[0].event], "ActorName") == "Item_Gauntlet_Silver");
		assert(item_of(result.events[lower.switch_event.cases[1].event], "ActorName") == "Item_Gauntlet_Goron");
	};
}

String[3] scale_actors = { "Item_Scale_Bronze", "Item_Scale_Silver", "Item_Scale_Gold" };

fn void the_bronze_scale_is_asked_by_its_saved_flag() @test
{
	// Swimming Requires Bronze Scale: the game's pouch query doesn't find the Bronze Scale (in-game, a second
	// Progressive Scale gave it again), so its check reads IsGet.Item_Scale_Bronze; the Silver Scale's stays a pouch query
	@pool()
	{
		evfl::Flowchart* flowchart = gift_flowchart(tmem, "GameSystemActor");
		Progress quiet = progress::silent();
		progressive_flows::HandOver scale_gift = {
			.chain = progressive::chain_of_progressive_item_in(progressive::lines(true), "Progressive_Scale"),
			.tier_actors = &scale_actors,
		};
		progressive_flows::branch_event(tmem, flowchart, 1, "ActorName", scale_gift, "TestGift", &quiet)!!;
		evfl::Event top = flowchart.events[1];
		assert(flowchart.is_query(&top, POUCH_ACTOR, OWNS_QUERY));
		assert(item_of(top, "Actor") == "Item_Scale_Silver");
		assert(item_of(flowchart.events[top.switch_event.cases[0].event], "ActorName") == "Item_Scale_Gold");
		evfl::Event lower = flowchart.events[top.switch_event.cases[1].event];
		assert(flowchart.is_query(&lower, "GameDataActor", "EventQueryIsGameDataBool"));
		assert(item_of(lower, "GameDataName") == "IsGet.Item_Scale_Bronze");
		assert(lower.params().get("Index")!!.as_int()!! == -1);
		assert(lower.switch_event.cases[0].value == 0 && lower.switch_event.cases[1].value == 1);
		assert(item_of(flowchart.events[lower.switch_event.cases[0].event], "ActorName") == "Item_Scale_Silver");
		assert(item_of(flowchart.events[lower.switch_event.cases[1].event], "ActorName") == "Item_Scale_Bronze");
	};
	@pool()
	{
		// a line without such a tier adds no GameDataActor
		evfl::Flowchart* flowchart = gift_flowchart(tmem, "GameSystemActor");
		Progress quiet = progress::silent();
		progressive_flows::branch_event(tmem, flowchart, 1, "ActorName", gauntlet_hand_over(0, false), "TestGift", &quiet)!!;
		assert(!@ok(flowchart.find_actor("GameDataActor")));
	};
}

fn void branch_event_edits_a_flowchart_in_place() @test
{
	@pool()
	{
		evfl::Flowchart* flowchart = gift_flowchart(tmem, "UISystemActor");
		Progress quiet = progress::silent();
		progressive_flows::branch_event(tmem, flowchart, 1, "ActorName", gauntlet_hand_over(0, true), "TestGift", &quiet)!!;
		// a pouch actor modelled on the only system actor there is, with its parameters copied
		ushort pouch = flowchart.find_actor(POUCH_ACTOR)!!;
		assert(pouch == 1);
		assert(flowchart.actors[pouch].params != null && flowchart.actors[pouch].params != flowchart.actors[0].params);
		assert(flowchart.actors[pouch].queries.len() == 1 && flowchart.actors[pouch].queries[0] == OWNS_QUERY);
		assert(flowchart.events.len() == 6);
		assert(item_of(flowchart.events[1], "Actor") == "Armor_Adult_Gauntlet_Gold");
		assert(flowchart.entry_points[0].sub_flow_events.len() == 3);
	};
}

fn void refusals_name_the_flow() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		char[] data = gift_flow_bytes(tmem);
		evfl_view::View view;
		view.init(tmem, data)!!;
		defer view.free();

		// no event parameter at the offset
		char[]? missing = progressive_flows::branch_hand_overs(tmem, data, &view, { gauntlet_hand_over(1, false) }, "Gift.zs", &quiet);
		assert(@catch(missing) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Gift.zs: no hand-over at offset 1");

		// tier actors that don't match the line: refused without a message of its own (as Zig)
		usz offset = (usz)view.flowcharts[0].events[1].params.string_offset("ActorName")!!;
		progressive_flows::HandOver short_line = gauntlet_hand_over(offset, false);
		short_line.tier_actors = gauntlet_actors[:2];
		char[]? mismatched = progressive_flows::branch_hand_overs(tmem, data, &view, { short_line }, "Gift.zs", &quiet);
		assert(@catch(mismatched) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Gift.zs: no hand-over at offset 1");

		// the same node listed twice: after the first branch its slot holds the check, so the second isn't found
		char[]? twice = progressive_flows::branch_hand_overs(tmem, data, &view,
			{ gauntlet_hand_over(offset, false), gauntlet_hand_over(offset, false) }, "Gift.zs", &quiet);
		assert(@catch(twice) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == string::tformat("Gift.zs: no hand-over at offset %d", offset));

		// no system actor to model the pouch actor on
		char[] no_system = gift_flow_bytes(tmem, "Npc");
		evfl_view::View npc_view;
		npc_view.init(tmem, no_system)!!;
		defer npc_view.free();
		char[]? refused = progressive_flows::branch_hand_overs(tmem, no_system, &npc_view, {}, "Npc.zs", &quiet);
		assert(@catch(refused) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Npc.zs has no system actor to model PouchSystemActor on");
	};
}

// ------------------------------------------------------------------------------------- the Zig harness, pinned

// Output of the Zig harness over the 914 game flows (see the file comment).
const usz ZIG_LINE_COUNT = 914;
const String ZIG_FIRST_LINE = "ActionGuide.bfevfl|d:Event/EventFlow/ActionGuide.bfevfl.zs: no hand-over at offset 5208|h:1|b:8cce3ae610c41f18|x:Event/EventFlow/ActionGuide.bfevfl.zs: no hand-over at offset 1|m:NotAsExpected:Event/EventFlow/ActionGuide.bfevfl.zs: no hand-over at offset 1|e:76|w:6360880b77dd9eac";
const ulong ZIG_OUTPUT_FINGERPRINT = 0xd89425a55075b1ff;

fn ulong fingerprint(char[] data, ulong hash = 0xcbf29ce484222325) @local
{
	foreach (byte : data)
	{
		hash ^= byte;
		hash *= 0x100000001b3;
	}
	return hash;
}

<* "<base>_T1" .. "<base>_T<count>" *>
fn String[] numbered_tier_actors(Allocator a, String base, usz count) @local
{
	String[] actors = alloc::new_array(a, String, (sz)count);
	foreach (tier, &actor : actors) *actor = string::format(a, "%s_T%d", base, tier + 1);
	return actors;
}

macro void @append_branch_result(DString* line, String label, #result, Progress* quiet) @local
{
	char[]? written = #result;
	if (try written)
	{
		line.appendf("|%s:%016x", label, fingerprint(written));
	}
	else
	{
		line.appendf("|%s:%s", label, quiet.failure_message());
	}
}

<* The Zig harness's scenario for one decompressed flow (all memory in tmem). *>
fn void run_scenario(DString* line, String name, char[] data) @local
{
	Progress quiet = progress::silent();
	String rel = string::tformat("Event/EventFlow/%s.zs", name);
	line.append(name);

	evfl_view::View view;
	if (catch view.init(tmem, data))
	{
		line.append("|view:fail");
		return;
	}
	defer view.free();
	// hand-overs: the first string parameter naming an Item_ actor of each event, else the first string parameter
	List{progressive_flows::HandOver} hand_overs;
	hand_overs.init(tmem);
	bool has_first = false;
	usz first_offset;
	String first_text = "";
	foreach (view_flowchart : view.flowcharts)
	{
		foreach (event : view_flowchart.events)
		{
			evfl_view::Params* params = event.params;
			if (params == null) continue;
			foreach (value_index, value : params.values)
			{
				if (value.kind != STRING) continue;
				sz offset = params.offsets[value_index];
				if (offset == evfl_view::NO_OFFSET) continue;
				if (!has_first)
				{
					has_first = true;
					first_offset = (usz)offset;
					first_text = value.text;
				}
				if (!value.text.starts_with("Item_")) continue;
				usz count = (usz)hand_overs.len();
				progressive::Chain* chain = &progressive::chains[count % progressive::chains.len];
				hand_overs.push({ .item_offset = (usz)offset, .chain = chain,
					.tier_actors = numbered_tier_actors(tmem, value.text, chain.tiers.len), .shows_item_only = count % 3 == 1 });
				break; // one per event: the branched event's name changes, so a second one is not found
			}
		}
	}
	if (hand_overs.len() == 0 && has_first)
	{
		progressive::Chain* chain = &progressive::chains[2];
		hand_overs.push({ .item_offset = first_offset, .chain = chain,
			.tier_actors = numbered_tier_actors(tmem, first_text, chain.tiers.len), .shows_item_only = false });
	}
	// the first hand-over listed twice: the second is looked up after the first branched its event
	if (hand_overs.len() > 0)
	{
		@append_branch_result(line, "d", progressive_flows::branch_hand_overs(tmem, data, &view, { hand_overs[0], hand_overs[0] }, rel, &quiet), &quiet);
	}
	line.appendf("|h:%d", hand_overs.len());
	@append_branch_result(line, "b", progressive_flows::branch_hand_overs(tmem, data, &view, hand_overs.array_view(), rel, &quiet), &quiet);

	// an offset with no parameter
	progressive::Chain* strength = &progressive::chains[2];
	progressive_flows::HandOver missing = { .item_offset = 1, .chain = strength, .tier_actors = numbered_tier_actors(tmem, "X", 3) };
	@append_branch_result(line, "x", progressive_flows::branch_hand_overs(tmem, data, &view, { missing }, rel, &quiet), &quiet);

	// tier actors that don't match the line
	if (has_first)
	{
		progressive_flows::HandOver wrong = { .item_offset = first_offset, .chain = strength, .tier_actors = numbered_tier_actors(tmem, "X", 2) };
		char[]? written = progressive_flows::branch_hand_overs(tmem, data, &view, { wrong }, rel, &quiet);
		if (try written)
		{
			line.appendf("|m:%016x", fingerprint(written));
		}
		else
		{
			line.appendf("|m:%s:%s", patchset::patch_fault_name(@catch(written)), quiet.failure_message());
		}
	}

	// branch_event on the first event with a string parameter, as an item window
	evfl::Document? document = flows::read_flow(tmem, data, rel, &quiet);
	if (catch document)
	{
		line.appendf("|e:%s", quiet.failure_message());
		return;
	}
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null)
	{
		line.append("|e:timeline");
		return;
	}
	bool has_target = false;
	ushort target_index;
	String target_parameter;
	foreach (event_index, &event : flowchart.events)
	{
		evfl::Container* params = event.params();
		if (params == null) continue;
		foreach (item : params.items)
		{
			if (item.value.kind != STRING) continue;
			has_target = true;
			target_index = (ushort)event_index;
			target_parameter = item.name;
			break;
		}
		if (has_target) break;
	}
	if (!has_target)
	{
		line.append("|e:none");
		return;
	}
	progressive::Chain* chain = &progressive::chains[target_index % progressive::chains.len];
	progressive_flows::HandOver window = { .item_offset = 0, .chain = chain,
		.tier_actors = numbered_tier_actors(tmem, "W", chain.tiers.len), .shows_item_only = true };
	if (catch progressive_flows::branch_event(tmem, flowchart, target_index, target_parameter, window, rel, &quiet))
	{
		line.appendf("|e:%s", quiet.failure_message());
		return;
	}
	line.appendf("|e:%d", flowchart.events.len());
	@append_branch_result(line, "w", flows::write_back(tmem, &document, rel, &quiet), &quiet);
}

fn void same_results_as_zig_on_every_game_flow() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("progressive_flows_test: extracted romfs not found, skipped");
		return;
	}
	char[] dictionary_pack = fs::read_all(mem, GAME_ROMFS +++ "/Pack/ZsDic.pack.zs")!!;
	defer alloc::free(mem, dictionary_pack);
	zstd::Context zs;
	zs.init(mem, dictionary_pack)!!;
	defer zs.free();
	String folder = GAME_ROMFS +++ "/Event/EventFlow";
	String[] names = fs::list_dir_sorted(mem, folder)!!;
	defer fs::free_names(mem, names);

	DString output;
	output.init(mem);
	defer output.free();
	usz line_count = 0;
	String first_line;
	foreach (name : names)
	{
		if (!name.ends_with(".bfevfl.zs")) continue;
		@pool()
		{
			char[] compressed = fs::read_all(tmem, folder.tconcat("/").tconcat(name))!!;
			char[] data = zs.decompress(tmem, compressed)!!.data;
			DString line;
			line.init(tmem);
			run_scenario(&line, name[:name.len - 3], data);
			if (line_count == 0) first_line = line.copy_str(mem);
			output.append(line.str_view());
			output.append('\n');
			line_count++;
		};
	}
	defer alloc::free(mem, first_line);

	String? dump_path = env::get_var(mem, "GOGGLES_PROGRESSIVE_FLOWS_DUMP");
	if (try dump_path)
	{
		defer alloc::free(mem, dump_path);
		fs::write_all(dump_path, output.str_view())!!;
	}
	assert(line_count == ZIG_LINE_COUNT, "%d game flows, Zig had %d", line_count, ZIG_LINE_COUNT);
	assert(first_line == ZIG_FIRST_LINE, "first line differs: %s", first_line);
	assert(fingerprint(output.str_view()) == ZIG_OUTPUT_FINGERPRINT, "the game flows' results differ from Zig's");
}
