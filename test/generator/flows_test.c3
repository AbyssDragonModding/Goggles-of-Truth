// Tests for goggles::generator::flows (src/generator/flows.c3).
//
// The Zig module (src/generator/flows.zig) has no tests of its own. The synthetic tests below check each helper
// against what the Zig code does, message texts included. `same_results_as_zig_on_every_game_flow` pins the output of
// a throwaway Zig program built from the frozen flows.zig, evfl.zig and Progress.zig: one scenario per game flow
// (all 914 of the romfs's Event/EventFlow/*.bfevfl.zs) using every helper, one line each (failure messages, indices,
// sub flow list sizes and an FNV-1a fingerprint of the written bytes). It reads the extracted romfs and is skipped
// when that is missing. Set GOGGLES_FLOWS_DUMP to a file path to have it write its lines there for comparison.
module goggles::tests::generator::flows;
import goggles::generator::flows;
import goggles::generator::patchset;
import goggles::formats::evfl;
import goggles::formats::zstd;
import goggles::core::progress;
import goggles::core::fs;
import std::io, std::os::env;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------------------- helpers

fn evfl::NameList name_list(Allocator allocator, String[] names) @local
{
	evfl::NameList list;
	list.init(allocator, initial_capacity: 0);
	foreach (name : names) list.push(name);
	return list;
}

<*
 A small flowchart "Talk":
   actors   0 EventSystemActor (params Who="Placeholder"), 1 Npc (actions Talk, Wave; query Ask)
   events   0 Npc.Talk {Line=1} -> 1, 1 Npc.Talk {Line=2} -> 2, 2 call Other/Start -> 3, 3 Npc.Wave -> end,
            4 call Other/Late (reached by nothing), 5 sub flow switch (reached by nothing)
   entries  Start -> 0, Late -> 3
*>
fn evfl::Document talk_flow(Allocator a) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = "Talk";
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);

	evfl::Actor system = evfl::new_actor("EventSystemActor");
	system.params = evfl::container_from(a, { { "Who", evfl::string_param("Placeholder") } });
	flowchart.actors.push(system);
	evfl::Actor npc = evfl::new_actor("Npc");
	npc.actions = name_list(a, { "Talk", "Wave" });
	npc.queries = name_list(a, { "Ask" });
	flowchart.actors.push(npc);

	flowchart.events.push(evfl::make_action("Talk1", { 1, 0 }, 1, evfl::container_from(a, { { "Line", evfl::int_param(1) } })));
	flowchart.events.push(evfl::make_action("Talk2", { 1, 0 }, 2, evfl::container_from(a, { { "Line", evfl::int_param(2) } })));
	flowchart.events.push(evfl::make_sub_flow("CallStart", "Other", "Start", 3, null));
	flowchart.events.push(evfl::make_action("Wave", { 1, 1 }, evfl::NONE, null));
	flowchart.events.push(evfl::make_sub_flow("CallLate", "Other", "Late", evfl::NONE, null));
	flowchart.events.push({ .name = "Choose", .kind = SUB_FLOW_SWITCH, .sub_flow_switch = {
		.flowchart = "Other", .entry_point = "Pick" } });

	evfl::EntryPoint start = evfl::new_entry_point("Start");
	start.main_event = 0;
	flowchart.entry_points.push(start);
	evfl::EntryPoint late = evfl::new_entry_point("Late");
	late.main_event = 3;
	flowchart.entry_points.push(late);
	return { .name = "Talk", .flowchart = flowchart };
}

fn bool list_is(evfl::EventIndexList list, ushort[] expected) @local
{
	if (list.len() != expected.len) return false;
	foreach (index, value : expected) if (list[index] != value) return false;
	return true;
}

// --------------------------------------------------------------------------------------------- synthetic

fn void name_lists_compare_by_bytes() @test
{
	String[] names = { "PouchSystemActor", "GameDataActor", "GameDataActor" };
	char[] built = { 'G', 'a', 'm', 'e', 'D', 'a', 't', 'a', 'A', 'c', 't', 'o', 'r' };
	assert(flows::index_of(names, (String)built)!! == 1);
	assert(flows::contains(names, "PouchSystemActor") && !flows::contains(names, "Pouch"));
	assert(@catch(flows::index_of(names, "Missing")) == evfl::NOT_FOUND);
	assert(!flows::contains({}, ""));
}

fn void the_flowchart_must_have_the_expected_name() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		evfl::Document document = talk_flow(tmem);
		assert(flows::expect_flowchart(&document, "Talk", &quiet)!! == document.flowchart);
		assert(@catch(flows::expect_flowchart(&document, "Tal", &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Tal flowchart not found");
		evfl::Document cutscene = { .name = "Cut", .timeline = alloc::new(tmem, evfl::Timeline) };
		assert(@catch(flows::expect_flowchart(&cutscene, "Cut", &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Cut flowchart not found");
	};
}

fn void params_match_loosely() @test
{
	@pool()
	{
		evfl::Container* params = evfl::container_from(tmem, {
			{ "Line", evfl::int_param(2) }, { "Text", evfl::string_param("hi") } });
		assert(flows::params_match(null, {}) && flows::params_match(params, {}));
		assert(!flows::params_match(null, { { "Line", evfl::int_param(2) } }));
		assert(flows::params_match(params, { { "Line", evfl::float_param(2.0f) }, { "Text", evfl::argument_param("hi") } }));
		assert(!flows::params_match(params, { { "Line", evfl::int_param(2) }, { "Gone", evfl::int_param(0) } }));
		assert(!flows::params_match(params, { { "Line", evfl::int_param(3) } }));
	};
}

fn void exactly_one_action_must_match() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		evfl::Flowchart* flowchart = talk_flow(tmem).flowchart;
		assert(flows::find_one_action(flowchart, "Npc", "Talk", { { "Line", evfl::int_param(2) } }, &quiet)!! == 1);
		assert(flows::find_one_action(flowchart, "Npc", "Wave", {}, &quiet)!! == 3);
		assert(@catch(flows::find_one_action(flowchart, "Npc", "Talk", {}, &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "expected one Npc.Talk, found 2");
		assert(@catch(flows::find_one_action(flowchart, "Npc", "Wave", { { "Line", evfl::int_param(1) } }, &quiet)));
		assert(quiet.failure_message() == "expected one Npc.Wave, found 0");
		assert(@catch(flows::find_one_action(flowchart, "Npc", "Jump", {}, &quiet)));
		assert(quiet.failure_message() == "expected one Npc.Jump, found 0");
	};
}

fn void required_actions_and_queries_are_added_once() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		evfl::Flowchart* flowchart = talk_flow(tmem).flowchart;
		ushort[2] wave = flows::require_action(flowchart, tmem, "Npc", "Wave", &quiet)!!;
		assert(wave[0] == 1 && wave[1] == 1);
		ushort[2] jump = flows::require_action(flowchart, tmem, "Npc", "Jump", &quiet)!!;
		assert(jump[0] == 1 && jump[1] == 2 && flowchart.actors[1].actions.len() == 3);
		assert(flows::require_action(flowchart, tmem, "Npc", "Jump", &quiet)!![1] == 2);
		ushort[2] flag = flows::require_query(flowchart, tmem, "EventSystemActor", "CheckFlag", &quiet)!!;
		assert(flag[0] == 0 && flag[1] == 0 && flowchart.actors[0].queries.len() == 1);
		assert(flows::require_query(flowchart, tmem, "Npc", "Ask", &quiet)!![1] == 0);

		assert(@catch(flows::require_action(flowchart, tmem, "Nobody", "Wait", &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "actor Nobody not in Talk");
		assert(@catch(flows::require_query(flowchart, tmem, "Somebody", "Ask", &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "actor Somebody not in Talk");
	};
}

fn void a_system_actor_is_modelled_on_one_already_there() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		evfl::Flowchart* flowchart = talk_flow(tmem).flowchart;
		flows::ensure_system_actor(flowchart, tmem, "PouchSystemActor", "Event/EventFlow/Talk.bfevfl.zs", &quiet)!!;
		assert(flowchart.actors.len() == 3);
		evfl::Actor* pouch = flowchart.actors.get_ref(2);
		assert(pouch.name == "PouchSystemActor" && pouch.entry_point == evfl::NONE && pouch.cut_number == 1);
		assert(pouch.actions.len() == 0 && pouch.secondary_name == "");
		// a copy of EventSystemActor's parameters, not the same container
		assert(pouch.params != flowchart.actors[0].params && pouch.params.is_string("Who", "Placeholder"));
		flowchart.actors[0].params.put(tmem, "Extra", evfl::int_param(1));
		assert(!pouch.params.has("Extra"));
		// already there: nothing happens
		flows::ensure_system_actor(flowchart, tmem, "PouchSystemActor", "x", &quiet)!!;
		flows::ensure_system_actor(flowchart, tmem, "Npc", "x", &quiet)!!;
		assert(flowchart.actors.len() == 3);
		// the written flow has it
		evfl::Document document = { .name = "Talk", .flowchart = flowchart };
		evfl::Document read_back = evfl::read(tmem, flows::write_back(tmem, &document, "Talk", &quiet)!!)!!;
		assert(read_back.flowchart.find_actor("PouchSystemActor")!! == 2);
	};
}

fn void system_actor_templates_go_in_order() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		evfl::Flowchart* flowchart = alloc::new(tmem, evfl::Flowchart);
		flowchart.name = "Order";
		// none at all: refused
		evfl::Actor npc = evfl::new_actor("Npc");
		npc.params = evfl::container_from(tmem, { { "Who", evfl::int_param(0) } });
		flowchart.actors.init(tmem);
		flowchart.actors.push(npc);
		assert(@catch(flows::ensure_system_actor(flowchart, tmem, "PouchSystemActor", "Event/EventFlow/Order.bfevfl.zs",
			&quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Event/EventFlow/Order.bfevfl.zs has no system actor to model PouchSystemActor on");
		// a "...SystemActor" with a secondary name doesn't count; one without does
		evfl::Actor shadowed = evfl::new_actor("ShadowSystemActor");
		shadowed.secondary_name = "Two";
		shadowed.params = evfl::container_from(tmem, { { "From", evfl::string_param("shadowed") } });
		flowchart.actors.push(shadowed);
		assert(@catch(flows::ensure_system_actor(flowchart, tmem, "PouchSystemActor", "o", &quiet)));
		evfl::Actor any_system = evfl::new_actor("CameraSystemActor");
		any_system.params = evfl::container_from(tmem, { { "From", evfl::string_param("any") } });
		flowchart.actors.push(any_system);
		evfl::Actor data_actor = evfl::new_actor("GameDataActor"); // no params: the copy is an empty container
		flowchart.actors.push(data_actor);
		flows::ensure_system_actor(flowchart, tmem, "AAASystemActor", "o", &quiet)!!;
		evfl::Actor* added = flowchart.actors.get_ref(4);
		assert(added.name == "AAASystemActor" && added.params != null && added.params.items.len() == 0);
		// EventSystemActor comes before GameDataActor, GameSystemActor before both
		evfl::Actor event_system = evfl::new_actor("EventSystemActor");
		event_system.params = evfl::container_from(tmem, { { "From", evfl::string_param("event") } });
		flowchart.actors.push(event_system);
		flows::ensure_system_actor(flowchart, tmem, "BBBSystemActor", "o", &quiet)!!;
		assert(flowchart.actors[6].params.is_string("From", "event"));
		evfl::Actor game_system = evfl::new_actor("GameSystemActor");
		game_system.params = evfl::container_from(tmem, { { "From", evfl::string_param("game") } });
		flowchart.actors.push(game_system);
		flows::ensure_system_actor(flowchart, tmem, "CCCSystemActor", "o", &quiet)!!;
		assert(flowchart.actors[8].params.is_string("From", "game"));

		// with only the any-"SystemActor" fallback
		evfl::Flowchart* lone = alloc::new(tmem, evfl::Flowchart);
		lone.name = "Lone";
		evfl::Actor camera = evfl::new_actor("CameraSystemActor");
		camera.params = evfl::container_from(tmem, { { "From", evfl::string_param("any") } });
		lone.actors.init(tmem);
		lone.actors.push(camera);
		flows::ensure_system_actor(lone, tmem, "PouchSystemActor", "o", &quiet)!!;
		assert(lone.actors[1].params.is_string("From", "any"));
	};
}

fn void reached_calls_are_listed_once() @test
{
	@pool()
	{
		evfl::Flowchart* flowchart = talk_flow(tmem).flowchart;
		// the unreached call 4 becomes reached from both entry points through the wave
		*flowchart.events.get_ref(3).next_ref() = 4;
		flows::list_reached_calls(tmem, flowchart, { 4, 5, 99 });
		assert(list_is(flowchart.entry_points[0].sub_flow_events, { 4 }));
		assert(list_is(flowchart.entry_points[1].sub_flow_events, { 4 }));
		flows::list_reached_calls(tmem, flowchart, { 4 });
		assert(list_is(flowchart.entry_points[0].sub_flow_events, { 4 }));

		// every reached call, in event order, after the ones already listed; the switch at 5 joins once reached
		*flowchart.events.get_ref(4).next_ref() = 5;
		flows::list_all_reached_calls(tmem, flowchart);
		assert(list_is(flowchart.entry_points[0].sub_flow_events, { 4, 2, 5 }));
		assert(list_is(flowchart.entry_points[1].sub_flow_events, { 4, 5 }));
		flows::list_all_reached_calls(tmem, flowchart);
		assert(list_is(flowchart.entry_points[0].sub_flow_events, { 4, 2, 5 }));

		// an entry point with no main event reaches nothing
		evfl::EntryPoint empty = evfl::new_entry_point("Empty");
		flowchart.entry_points.push(empty);
		flows::list_all_reached_calls(tmem, flowchart);
		flows::list_reached_calls(tmem, flowchart, { 2 });
		assert(flowchart.entry_points[2].sub_flow_events.len() == 0);
	};
}

fn void unreadable_and_unwritable_flows_are_not_as_expected() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		assert(@catch(flows::read_flow(tmem, "not a flow", "Event/EventFlow/Bad.bfevfl.zs", &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Event/EventFlow/Bad.bfevfl.zs is not a readable event flow");

		evfl::Document document = talk_flow(tmem);
		char[] written = flows::write_back(tmem, &document, "Talk", &quiet)!!;
		evfl::Document read_back = flows::read_flow(tmem, written, "Talk", &quiet)!!;
		assert(read_back.flowchart.events.len() == 6 && read_back.flowchart.entry_points.len() == 2);

		// two entry points of the same name can't be written
		document.flowchart.entry_points.push(evfl::new_entry_point("Start"));
		assert(@catch(flows::write_back(tmem, &document, "Event/EventFlow/Talk.bfevfl.zs", &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Event/EventFlow/Talk.bfevfl.zs: the written flow does not read back as the changed flow");
	};
}

// ------------------------------------------------------------------------------------------ real game flows

<* What the Zig harness printed for the 914 game flows: line count, FNV-1a 64 of all lines (each ending "\n"), and
   the first line. *>
const usz ZIG_LINE_COUNT = 914;
const ulong ZIG_OUTPUT_FINGERPRINT = 0xdaff1eb0cd7752e0;
const String ZIG_FIRST_LINE = "ActionGuide.bfevfl|bad:Event/EventFlow/ActionGuide.bfevfl.zs is not a readable event flow"
	"|ef2:NoSuchFlow flowchart not found|pouch:ok|actors:5|gd:ok|actors:5|one:1|any:1|ra:0,6|rq:0,4"
	"|rn:actor NoSuchActor not in ActionGuide|call:74|subs1:1,0,6,5,1|subs2:1,0,6,5,1|w:0b4bd247f2983227";

<* FNV-1a 64 (the harness's fingerprint). *>
fn ulong fingerprint(char[] data, ulong hash = 0xcbf29ce484222325) @local
{
	foreach (byte : data)
	{
		hash ^= byte;
		hash *= 0x100000001b3;
	}
	return hash;
}

fn void append_sub_flow_counts(DString* line, evfl::Flowchart* flowchart) @local
{
	foreach (index, entry : flowchart.entry_points)
	{
		if (index > 0) line.append(',');
		line.appendf("%d", entry.sub_flow_events.len());
	}
}

<* The harness's scenario for one decompressed flow (`name` without ".zs"), appended to `line`. Allocates with tmem. *>
fn void run_scenario(DString* line, String name, char[] data) @local
{
	Progress quiet = progress::silent();
	String rel = string::tformat("Event/EventFlow/%s.zs", name);
	line.append(name);

	// a damaged copy
	char[] copy = alloc::new_array(tmem, char, data.len);
	copy[..] = data[..];
	ulong seed = (ulong)data.len * 2654435761 + 17;
	seed ^= seed >> 13;
	usz position = (usz)(seed % (ulong)data.len);
	copy[position] ^= 0x5A;
	if (@ok(flows::read_flow(tmem, copy, rel, &quiet)))
	{
		line.append("|bad:ok");
	}
	else
	{
		line.appendf("|bad:%s", quiet.failure_message());
	}

	evfl::Document? read = flows::read_flow(tmem, data, rel, &quiet);
	if (catch read)
	{
		line.appendf("|read:%s", quiet.failure_message());
		return;
	}
	evfl::Document document = read;
	if (document.flowchart == null)
	{
		if (@ok(flows::expect_flowchart(&document, "Anything", &quiet)))
		{
			line.append("|ef:ok");
		}
		else
		{
			line.appendf("|timeline:%s", quiet.failure_message());
		}
	}
	else
	{
		evfl::Flowchart* flowchart = flows::expect_flowchart(&document, document.flowchart.name, &quiet)!!;
		if (@ok(flows::expect_flowchart(&document, "NoSuchFlow", &quiet)))
		{
			line.append("|ef2:ok");
		}
		else
		{
			line.appendf("|ef2:%s", quiet.failure_message());
		}

		if (@ok(flows::ensure_system_actor(flowchart, tmem, "PouchSystemActor", rel, &quiet)))
		{
			line.append("|pouch:ok");
		}
		else
		{
			line.appendf("|pouch:%s", quiet.failure_message());
		}
		line.appendf("|actors:%d", flowchart.actors.len());
		if (@ok(flows::ensure_system_actor(flowchart, tmem, "GameDataActor", rel, &quiet)))
		{
			line.append("|gd:ok");
		}
		else
		{
			line.appendf("|gd:%s", quiet.failure_message());
		}
		line.appendf("|actors:%d", flowchart.actors.len());

		foreach (&event : flowchart.events)
		{
			if (event.kind != ACTION) continue;
			String? actor = flowchart.actor_name(event);
			if (catch actor) continue;
			String? action = flowchart.action_name(event);
			if (catch action) continue;
			evfl::Item[] wanted = {};
			evfl::Container* params = event.action.params;
			if (params != null && params.items.len() > 0) wanted = params.items.array_view()[0:1];
			if (try index = flows::find_one_action(flowchart, actor, action, wanted, &quiet))
			{
				line.appendf("|one:%d", index);
			}
			else
			{
				line.appendf("|one:%s", quiet.failure_message());
			}
			if (try index = flows::find_one_action(flowchart, actor, action, {}, &quiet))
			{
				line.appendf("|any:%d", index);
			}
			else
			{
				line.appendf("|any:%s", quiet.failure_message());
			}
			break;
		}

		if (flowchart.actors.len() > 0)
		{
			String first = flowchart.actors[0].name;
			if (try indices = flows::require_action(flowchart, tmem, first, "HarnessAction", &quiet))
			{
				line.appendf("|ra:%d,%d", indices[0], indices[1]);
			}
			else
			{
				line.appendf("|ra:%s", quiet.failure_message());
			}
			if (try indices = flows::require_query(flowchart, tmem, first, "HarnessQuery", &quiet))
			{
				line.appendf("|rq:%d,%d", indices[0], indices[1]);
			}
			else
			{
				line.appendf("|rq:%s", quiet.failure_message());
			}
		}
		if (@ok(flows::require_action(flowchart, tmem, "NoSuchActor", "X", &quiet)))
		{
			line.append("|rn:ok");
		}
		else
		{
			line.appendf("|rn:%s", quiet.failure_message());
		}

		if (flowchart.entry_points.len() > 0)
		{
			evfl::EntryPoint* entry = flowchart.entry_points.get_ref(0);
			ushort call = flowchart.add_event(tmem, evfl::make_sub_flow("HarnessCall", "HarnessFlow", "HarnessEntry", entry.main_event, null));
			entry.main_event = call;
			line.appendf("|call:%d", call);
			flows::list_reached_calls(tmem, flowchart, { call });
			line.append("|subs1:");
			append_sub_flow_counts(line, flowchart);
		}
		flows::list_all_reached_calls(tmem, flowchart);
		line.append("|subs2:");
		append_sub_flow_counts(line, flowchart);
	}
	if (try written = flows::write_back(tmem, &document, rel, &quiet))
	{
		line.appendf("|w:%016x", fingerprint(written));
	}
	else
	{
		line.appendf("|w:%s", quiet.failure_message());
	}
}

fn void same_results_as_zig_on_every_game_flow() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("flows_test: extracted romfs not found, skipped");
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

	String? dump_path = env::get_var(mem, "GOGGLES_FLOWS_DUMP");
	if (try dump_path)
	{
		defer alloc::free(mem, dump_path);
		fs::write_all(dump_path, output.str_view())!!;
	}
	assert(line_count == ZIG_LINE_COUNT, "%d game flows, Zig had %d", line_count, ZIG_LINE_COUNT);
	assert(first_line == ZIG_FIRST_LINE, "first line differs: %s", first_line);
	assert(fingerprint(output.str_view()) == ZIG_OUTPUT_FINGERPRINT, "the game flows' results differ from Zig's");
}
