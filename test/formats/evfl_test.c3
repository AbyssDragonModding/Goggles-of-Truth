// Tests for goggles::formats::evfl (src/formats/evfl.c3).
//
// The Zig module has one test ("dictionary of one name"), ported first. Everything else pins values made by the Zig
// reference (release 0.8.9): throwaway programs built from the frozen src/formats/evfl.zig wrote the same synthetic
// documents and dictionaries, and ran the same edits on the game's flows, and their bytes are pinned here (SHA-256,
// or the whole file for the small timeline).
//
// Real game flows: set GOGGLES_EVFL_DIR to a folder of decompressed .bfevfl files (the romfs's
// Event/EventFlow/*.bfevfl.zs with the .zs taken off) and every flow there must read and write back byte-identical
// (the Zig CLI's `selftest`), and three pinned flows must give Zig's bytes after the same edits. Without the variable
// those tests do nothing. For this translation all 914 game flows were also compared with Zig directly: plain round
// trips, the edits below, write_checked, and 8 corrupted copies of each flow (one byte changed): every result
// (bytes, or which ones fail to read or write) matched.
module goggles::tests::formats::evfl;
import goggles::formats::evfl;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;
import std::os::env;

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

fn evfl::NameList name_list(Allocator allocator, String[] names) @local
{
	evfl::NameList list;
	list.init(allocator, initial_capacity: 0);
	list.push_all(names);
	return list;
}

fn evfl::CaseList case_list(Allocator allocator, evfl::Case[] cases) @local
{
	evfl::CaseList list;
	list.init(allocator, initial_capacity: 0);
	list.push_all(cases);
	return list;
}

fn evfl::EventIndexList index_list(Allocator allocator, ushort[] indices) @local
{
	evfl::EventIndexList list;
	list.init(allocator, initial_capacity: 0);
	list.push_all(indices);
	return list;
}

<* Every event type, every item type but float arrays and actor identifiers, entry point variables of each type. *>
fn evfl::Document synthetic_flowchart(Allocator a) @local
{
	evfl::Flowchart* flowchart = alloc::new(a, evfl::Flowchart);
	flowchart.name = "Synthetic";
	flowchart.actors.init(a);
	flowchart.events.init(a);
	flowchart.entry_points.init(a);

	evfl::Actor player = evfl::new_actor("Player");
	player.actions = name_list(a, { "Wait", "Talk" });
	player.queries = name_list(a, { "CheckFlag" });
	player.params = evfl::container_from(a, { { "Speed", evfl::float_param(2.0) } });
	flowchart.actors.push(player);
	evfl::Actor npc = evfl::new_actor("Npc");
	npc.secondary_name = "Alt";
	npc.argument_name = "Arg";
	npc.entry_point = 0;
	npc.cut_number = 2;
	flowchart.actors.push(npc);

	flowchart.events.push(evfl::make_action("Start", { 0, 0 }, 1, evfl::container_from(a, {
		{ "Msg", evfl::string_param("Hello") },
		{ "Count", evfl::int_param(3) },
	})));
	flowchart.events.push({ .name = "Ask", .kind = SWITCH, .switch_event = {
		.actor = 0, .query = 0,
		.cases = case_list(a, { { 0, 2 }, { 1, 6 } }),
		.params = evfl::container_from(a, { { "Flag", evfl::string_param("f") } }),
	} });
	flowchart.events.push({ .name = "Split", .kind = FORK, .fork = { .join = 5, .forks = index_list(a, { 3, 4 }) } });
	flowchart.events.push(evfl::make_sub_flow("CallOther", "Other", "Start", 5,
		evfl::container_from(a, { { "X", evfl::bool_param(false) } })));
	flowchart.events.push({ .name = "CallHelper", .kind = SUB_FLOW_SWITCH, .sub_flow_switch = {
		.flowchart = "", .entry_point = "Helper", .cases = case_list(a, { { 7, 5 } }),
	} });
	flowchart.events.push({ .name = "Merge", .kind = JOIN, .join = { .next = 6 } });
	flowchart.events.push({ .name = "Done", .kind = RETURN, .return_event = { .value = 0x12345678 } });

	evfl::EntryPoint main_entry = evfl::new_entry_point("Main");
	main_entry.main_event = 0;
	main_entry.sub_flow_events = index_list(a, { 3, 4 });
	main_entry.variables.init(a);
	main_entry.variables.push({ "Score", { .kind = INT, .integer = -3 } });
	main_entry.variables.push({ "Done", { .kind = BOOL, .boolean = false } });
	main_entry.variables.push({ "Ratio", { .kind = FLOAT, .decimal = 0.5 } });
	flowchart.entry_points.push(main_entry);
	evfl::EntryPoint helper_entry = evfl::new_entry_point("Helper");
	helper_entry.main_event = 6;
	flowchart.entry_points.push(helper_entry);
	return { .name = "Synthetic", .flowchart = flowchart };
}

<* Two actors (one with parameters), two clips with their triggers, a sub-timeline, a cut, timeline parameters with
   a float array, an argument and (in a clip) an actor identifier. *>
fn evfl::Document synthetic_timeline(Allocator a) @local
{
	evfl::Timeline* timeline = alloc::new(a, evfl::Timeline);
	timeline.name = "Cutscene";
	timeline.duration = 12.5;
	evfl::Actor camera = evfl::new_actor("Camera");
	camera.actions = name_list(a, { "Pan", "Zoom" });
	camera.params = evfl::container_from(a, { { "Fov", evfl::float_param(45.0) } });
	timeline.actors.init(a);
	timeline.actors.push(camera);
	evfl::Actor link = evfl::new_actor("Link");
	link.queries = name_list(a, { "Q" });
	timeline.actors.push(link);
	timeline.clips.init(a);
	timeline.clips.push({ .start = 0, .duration = 5, .actor = 0, .action = 1, .unknown = 2,
		.params = evfl::container_from(a, { { "Target", evfl::actor_identifier_param("Link") } }) });
	timeline.clips.push({ .start = 5, .duration = 3, .actor = 0, .action = 0 });
	timeline.triggers.init(a);
	timeline.triggers.push_all({ { 0, 1 }, { 0, 2 }, { 1, 1 }, { 1, 2 } });
	timeline.subtimelines = name_list(a, { "SubA" });
	timeline.cuts.init(a);
	timeline.cuts.push({ .start = 0, .unknown = 1, .name = "Cut1",
		.params = evfl::container_from(a, { { "N", evfl::int_param(1) } }) });
	float[] floats = alloc::new_array(a, float, 3);
	floats[0] = 1;
	floats[1] = 2;
	floats[2] = 3;
	timeline.params = evfl::container_from(a, {
		{ "FloatsList", evfl::float_array_param(floats) },
		{ "Arg", evfl::argument_param("a") },
	});
	return { .name = "Cutscene", .timeline = timeline };
}

// synthetic_timeline as the Zig writer writes it (1112 bytes)
const char[*] SYNTHETIC_TIMELINE_FILE = x"42464556464c000000040000fffe0300f0030000000000011004000058040000000001000000000000000000000000004800000000000000600000000000000068000000000000004449432000000000ffffffff00000000a40300000000000000010000000000004449432001000000ffffffff01000000a4030000000000000000000000000100ee030000000000000100010000000000a800000000000000d0000000000000004449432001000000ffffffff01000000a4030000000000000100000000000100c003000000000000040001000000000000000000000000000000344200000000ca03000000000000fa03000000000000e203000000000000544c494e90020000000000000000000000004841020002000200000001000100ee030000000000006001000000000000d0010000000000000000000000000000080200000000000000020000000000001802000000000000f802000000000000d803000000000000a403000000000000a403000000000000e8000000000000000000000000000000900000000000000002000000ffff01000204000000000000a403000000000000a4030000000000000000000000000000f800000000000000000000000000000000000100ffff0100000000000000a040000001000200000030020000000000000000a0400000404000000000000000000000000000000000d003000000000000000001000000020001000100010002000000000001000000e603000000000000a0020000000000000100010000000000480200000000000070020000000000004449432001000000ffffffff01000000a4030000000000000200000000000100a8030000000000000c0002000000000000000000000000009002000000000000980200000000000004004c696e6b000000000000000000000100010000000000b802000000000000e0020000000000004449432001000000ffffffff01000000a4030000000000000100000000000100c60300000000000002000100000000000000000000000000010000000000000001000200000000001803000000000000500300000000000070030000000000004449432002000000ffffffff02000000a4030000000000000200000000000100b20300000000000000000000010002000a04000000000000090003000000000000000000000000000000803f0000004000004040000000000000010000000000000000000000000088030000000000000100610000000000535452200000000000000000000000000d00000000000000060054617267657400000a00466c6f6174734c69737400000300466f760001004e00030050616e000400537562410000060043616d657261000001005100040043757431000008004375747363656e65000004005a6f6f6d000004004c696e6b000003004172670052454c5410040000010000000000000000000000000000000000000010040000000000000400000028000000cfd4148728010000ffdf8788280200004d1953382803000015080000";

const String SYNTHETIC_FLOWCHART_SHA256 = "39d744cf0e61e1369869fd11cb648a46edc8274f4d23af459ea3adf6c44ee1da";
const sz SYNTHETIC_FLOWCHART_SIZE = 1728;

// ------------------------------------------------------------------------------------------------- dictionaries

fn void dictionary_of_one_name() @test
{
	// the Zig module's own test
	evfl::DictionaryEntry[] entries = evfl::dictionary_entries(mem, { "Event" })!!;
	defer alloc::free(mem, entries);
	assert(entries.len == 2);
	assert(entries[0].bit == 0xFFFFFFFF);
}

fn void check_dictionary(String[] names, evfl::DictionaryEntry[] expected) @local
{
	evfl::DictionaryEntry[] entries = evfl::dictionary_entries(mem, names)!!;
	defer alloc::free(mem, entries);
	assert(entries.len == expected.len);
	foreach (index, entry : entries)
	{
		assert(entry.bit == expected[index].bit && entry.left == expected[index].left
			&& entry.right == expected[index].right, "entry %d of %s", index, names);
	}
}

fn void dictionaries_match_zig() @test
{
	check_dictionary({ "Event" }, { { 0xFFFFFFFF, 1, 0 }, { 0x2, 0, 1 } });
	check_dictionary({ "a", "b", "c" }, { { 0xFFFFFFFF, 1, 0 }, { 0x0, 2, 3 }, { 0x1, 0, 2 }, { 0x1, 1, 3 } });
	check_dictionary({ "Main", "Helper", "Zelda", "Link", "Ganon" },
		{ { 0xFFFFFFFF, 3, 0 }, { 0x1, 0, 2 }, { 0x2, 2, 5 }, { 0x0, 1, 4 }, { 0x1, 3, 4 }, { 0x9, 1, 5 } });
	check_dictionary({ "ab", "ba", "abc", "a" },
		{ { 0xFFFFFFFF, 2, 0 }, { 0x1, 0, 1 }, { 0x0, 1, 3 }, { 0x1, 4, 3 }, { 0x9, 4, 2 } });
	check_dictionary({}, { { 0xFFFFFFFF, 0, 0 } });
}

fn void dictionary_rejects_repeated_and_empty_names() @test
{
	assert(@catch(evfl::dictionary_entries(mem, { "x", "y", "x" })) == bytes::INVALID_DATA);
	// "" can't be told apart from the root's own empty key
	assert(@catch(evfl::dictionary_entries(mem, { "x", "" })) == bytes::INVALID_DATA);
}

// ------------------------------------------------------------------------------------------------- writing and reading

fn void synthetic_flowchart_matches_zig_and_reads_back() @test
{
	@pool()
	{
		evfl::Document document = synthetic_flowchart(tmem);
		char[] file = evfl::write(tmem, &document)!!;
		assert(file.len == SYNTHETIC_FLOWCHART_SIZE);
		assert(sha256_hex_is(file, SYNTHETIC_FLOWCHART_SHA256));
		assert(mem::equals(evfl::write_checked(tmem, &document)!!, file));

		evfl::Document read_back = evfl::read(tmem, file)!!;
		assert(read_back.name == "Synthetic" && read_back.timeline == null);
		evfl::Flowchart* flowchart = read_back.flowchart;
		assert(flowchart.name == "Synthetic");
		assert(flowchart.actors.len() == 2 && flowchart.events.len() == 7 && flowchart.entry_points.len() == 2);

		evfl::Actor* player = flowchart.actors.get_ref(0);
		assert(player.name == "Player" && player.secondary_name == "" && player.argument_name == "");
		assert(player.actions.len() == 2 && player.actions[1] == "Talk" && player.queries[0] == "CheckFlag");
		assert(player.entry_point == evfl::NONE && player.cut_number == 1);
		assert(player.params.is("Speed", evfl::int_param(2)));
		evfl::Actor* npc = flowchart.actors.get_ref(1);
		assert(npc.secondary_name == "Alt" && npc.argument_name == "Arg" && npc.entry_point == 0 && npc.cut_number == 2);
		assert(npc.params == null && npc.actions.len() == 0);

		evfl::Event* start = flowchart.events.get_ref(0);
		assert(start.kind == ACTION && start.action.next == 1);
		assert(flowchart.is_action(start, "Player", "Wait"));
		assert(start.params().is_string("Msg", "Hello") && start.params().get("Count")!!.as_int()!! == 3);
		evfl::Event* ask = flowchart.events.get_ref(1);
		assert(ask.kind == SWITCH && flowchart.is_query(ask, "Player", "CheckFlag"));
		assert(ask.switch_event.cases.len() == 2 && ask.switch_event.cases[1].value == 1 && ask.switch_event.cases[1].event == 6);
		evfl::Event* split = flowchart.events.get_ref(2);
		assert(split.kind == FORK && split.fork.join == 5 && split.fork.forks.len() == 2 && split.fork.forks[1] == 4);
		evfl::Event* call_other = flowchart.events.get_ref(3);
		assert(call_other.kind == SUB_FLOW && call_other.sub_flow.flowchart == "Other");
		assert(call_other.sub_flow.entry_point == "Start" && call_other.sub_flow.next == 5);
		assert(call_other.params().get("X")!!.kind == BOOL && !call_other.params().get("X")!!.boolean);
		evfl::Event* call_helper = flowchart.events.get_ref(4);
		assert(call_helper.kind == SUB_FLOW_SWITCH && call_helper.sub_flow_switch.flowchart == "");
		assert(call_helper.sub_flow_switch.entry_point == "Helper" && call_helper.params() == null);
		assert(flowchart.events[5].kind == JOIN && flowchart.events[5].join.next == 6);
		assert(flowchart.events[6].kind == RETURN && flowchart.events[6].return_event.value == 0x12345678);

		evfl::EntryPoint* main_entry = flowchart.entry_point("Main")!!;
		assert(main_entry.main_event == 0 && main_entry.has_sub_flow_event(4) && !main_entry.has_sub_flow_event(5));
		assert(main_entry.variables.len() == 3);
		assert(main_entry.variables[0].name == "Score" && main_entry.variables[0].value.integer == -3);
		assert(main_entry.variables[1].value.kind == BOOL && !main_entry.variables[1].value.boolean);
		assert(main_entry.variables[2].value.kind == FLOAT && main_entry.variables[2].value.decimal == 0.5);
		evfl::EntryPoint* helper_entry = flowchart.entry_point("Helper")!!;
		assert(helper_entry.main_event == 6 && helper_entry.variables.len() == 0 && helper_entry.sub_flow_events.len() == 0);
		assert(@catch(flowchart.entry_point("Missing")) == evfl::NOT_FOUND);

		// and writes the same bytes again
		assert(mem::equals(evfl::write(tmem, &read_back)!!, file));
	};
}

fn void synthetic_timeline_matches_zig_and_reads_back() @test
{
	@pool()
	{
		evfl::Document document = synthetic_timeline(tmem);
		char[] file = evfl::write(tmem, &document)!!;
		assert(mem::equals(file, SYNTHETIC_TIMELINE_FILE[..]));

		evfl::Document read_back = evfl::read(tmem, &SYNTHETIC_TIMELINE_FILE)!!;
		assert(read_back.name == "Cutscene" && read_back.flowchart == null);
		evfl::Timeline* timeline = read_back.timeline;
		assert(timeline.name == "Cutscene" && timeline.duration == 12.5);
		assert(timeline.actors.len() == 2 && timeline.actors[0].actions[1] == "Zoom" && timeline.actors[1].queries[0] == "Q");
		assert(timeline.actors[0].params.is("Fov", evfl::float_param(45)) && timeline.actors[1].params == null);
		assert(timeline.clips.len() == 2 && timeline.clips[0].action == 1 && timeline.clips[0].unknown == 2);
		evfl::Param target = timeline.clips[0].params.get("Target")!!;
		assert(target.kind == ACTOR_IDENTIFIER && target.actor_identifier.name == "Link");
		assert(target.actor_identifier.secondary_name == "");
		assert(timeline.clips[1].start == 5 && timeline.clips[1].duration == 3 && timeline.clips[1].params == null);
		assert(timeline.triggers.len() == 4 && timeline.triggers[3].clip == 1 && timeline.triggers[3].trigger_type == 2);
		assert(timeline.subtimelines.len() == 1 && timeline.subtimelines[0] == "SubA");
		assert(timeline.cuts.len() == 1 && timeline.cuts[0].name == "Cut1" && timeline.cuts[0].unknown == 1);
		evfl::Param floats = timeline.params.get("FloatsList")!!;
		assert(floats.kind == FLOAT_ARRAY && floats.float_array.len == 3 && floats.float_array[2] == 3);
		assert(timeline.params.get("Arg")!!.kind == ARGUMENT && timeline.params.is_string("Arg", "a"));
		assert(mem::equals(evfl::write(tmem, &read_back)!!, SYNTHETIC_TIMELINE_FILE[..]));
	};
}

fn void read_rejects_damaged_headers() @test
{
	@pool()
	{
		char[] good = &SYNTHETIC_TIMELINE_FILE;
		assert(@ok(evfl::read(tmem, good)));
		assert(@catch(evfl::read(tmem, good[:0x47])) == bytes::INVALID_DATA);
		sz[6] damaged_offsets = { 0, 9, 0xC, 0xE, 0x1C, 0x22 };
		foreach (offset : damaged_offsets)
		{
			char[] copy = alloc::new_array(tmem, char, good.len);
			copy[..] = good[..];
			copy[offset] ^= 0x01;
			assert(@catch(evfl::read(tmem, copy)) == bytes::INVALID_DATA, "offset %x", offset);
		}
		// a file name pointer below 2
		char[] copy = alloc::new_array(tmem, char, good.len);
		copy[..] = good[..];
		bytes::put_u32(copy, 0x10, 1);
		assert(@catch(evfl::read(tmem, copy)) == bytes::INVALID_DATA);
		// cut off at the end (the stored size no longer matches)
		assert(@catch(evfl::read(tmem, good[:good.len - 8])) == bytes::INVALID_DATA);
	};
}

fn void write_rejects_documents_it_cannot_write() @test
{
	@pool()
	{
		evfl::Document flowchart_document = synthetic_flowchart(tmem);
		evfl::Document timeline_document = synthetic_timeline(tmem);
		evfl::Document both = flowchart_document;
		both.timeline = timeline_document.timeline;
		assert(@catch(evfl::write(tmem, &both)) == bytes::INVALID_DATA);
		evfl::Document neither = { .name = "Nothing" };
		assert(@catch(evfl::write(tmem, &neither)) == bytes::INVALID_DATA);

		// two entry points with the same name
		evfl::EntryPoint repeated = evfl::new_entry_point("Main");
		flowchart_document.flowchart.entry_points.push(repeated);
		assert(@catch(evfl::write(tmem, &flowchart_document)) == bytes::INVALID_DATA);
		assert(@catch(evfl::write_checked(tmem, &flowchart_document)) == bytes::INVALID_DATA);

		// triggers must be two per clip
		timeline_document.timeline.triggers.pop()!!;
		assert(@catch(evfl::write(tmem, &timeline_document)) == bytes::INVALID_DATA);

		// an inline string longer than its u16 length
		evfl::Document long_text = synthetic_timeline(tmem);
		char[] text = alloc::new_array(tmem, char, 0x10000);
		long_text.timeline.params.put(tmem, "Arg", evfl::argument_param((String)text));
		assert(@catch(evfl::write(tmem, &long_text)) == bytes::INVALID_DATA);
	};
}

// ------------------------------------------------------------------------------------------------- document helpers

fn void params_compare_loosely() @test
{
	assert(evfl::int_param(1).loose_equals(evfl::float_param(1.0)));
	assert(evfl::bool_param(true).loose_equals(evfl::int_param(1)));
	assert(!evfl::bool_param(false).loose_equals(evfl::int_param(1)));
	assert(evfl::string_param("a").loose_equals(evfl::argument_param("a")));
	assert(!evfl::string_param("a").loose_equals(evfl::int_param(0)));
	assert(evfl::actor_identifier_param("A", "B").loose_equals(evfl::actor_identifier_param("A", "B")));
	assert(!evfl::actor_identifier_param("A", "B").loose_equals(evfl::actor_identifier_param("A")));
	float[2] first = { 1, 2 };
	float[2] second = { 1, 2 };
	float[1] shorter = { 1 };
	assert(evfl::float_array_param(&first).loose_equals(evfl::float_array_param(&second)));
	assert(!evfl::float_array_param(&first).loose_equals(evfl::float_array_param(&shorter)));
	assert(evfl::string_param("x").as_string()!! == "x" && @catch(evfl::int_param(3).as_string()) == evfl::NOT_FOUND);
	assert(evfl::bool_param(true).as_int()!! == 1 && @catch(evfl::float_param(1).as_int()) == evfl::NOT_FOUND);
	@pool()
	{
		// containers: same names and values in any order
		evfl::Container* one = evfl::container_from(tmem, { { "A", evfl::int_param(1) }, { "B", evfl::string_param("b") } });
		evfl::Container* other = evfl::container_from(tmem, { { "B", evfl::argument_param("b") }, { "A", evfl::float_param(1) } });
		assert(evfl::container_param(one).loose_equals(evfl::container_param(other)));
		other.put(tmem, "A", evfl::int_param(2));
		assert(other.items.len() == 2 && !one.loose_equals(other));
	};
}

fn void containers_put_clone_and_look_up() @test
{
	@pool()
	{
		evfl::Container* params = evfl::container_from(tmem, { { "A", evfl::int_param(1) }, { "A", evfl::int_param(2) } });
		assert(params.items.len() == 1 && params.is("A", evfl::int_param(2)));
		assert(params.has("A") && !params.has("B") && !params.is("B", evfl::int_param(2)));
		assert(@catch(params.get_string("A")) == evfl::NOT_FOUND && !params.is_string("A", "2"));
		float[] floats = alloc::new_array(tmem, float, 1);
		params.put(tmem, "F", evfl::float_array_param(floats));
		evfl::Container* copy = evfl::clone_params(tmem, params);
		assert(copy != params && copy.loose_equals(params));
		copy.items.get_ref(1).value.float_array[0] = 5;
		assert(floats[0] == 0); // the float array was copied
		assert(evfl::clone_params(tmem, null) == null);

		// a container that was never initialized takes the allocator of its first put
		evfl::Container empty;
		empty.put(tmem, "X", evfl::bool_param(true));
		assert(empty.items.len() == 1);
	};
}

fn void flowchart_walks_and_edits() @test
{
	@pool()
	{
		evfl::Document document = synthetic_flowchart(tmem);
		evfl::Flowchart* flowchart = document.flowchart;
		assert(flowchart.event_by_name("Merge")!! == 5 && @catch(flowchart.event_by_name("Nope")) == evfl::NOT_FOUND);
		assert(flowchart.find_actor("Player")!! == 0);
		assert(@catch(flowchart.find_actor("Npc")) == evfl::NOT_FOUND); // it has a secondary name
		assert(flowchart.event(6)!!.kind == RETURN && @catch(flowchart.event(7)) == evfl::NOT_FOUND);

		// reach from the start: everything; from the sub-flow call: itself, the join and the return
		bool[] all = flowchart.reach(tmem, 0);
		foreach (reached : all) assert(reached);
		bool[] from_call = flowchart.reach(tmem, 3);
		assert(!from_call[0] && !from_call[2] && from_call[3] && !from_call[4] && from_call[5] && from_call[6]);
		ushort[] into_merge = flowchart.predecessors(tmem, 5);
		assert(into_merge.len == 3 && into_merge[0] == 2 && into_merge[1] == 3 && into_merge[2] == 4);
		evfl::EventIndexList targets;
		flowchart.events.get_ref(2).targets(&targets, tmem);
		assert(targets.len() == 3 && targets[0] == 3 && targets[1] == 4 && targets[2] == 5);
		assert(flowchart.events[1].leads_to(6) && !flowchart.events[1].leads_to(5) && !flowchart.events[6].leads_to(0));

		// names of actions and queries
		evfl::Event* ask = flowchart.events.get_ref(1);
		assert(flowchart.query_name(ask)!! == "CheckFlag" && flowchart.actor_name(ask)!! == "Player");
		assert(@catch(flowchart.action_name(ask)) == evfl::NOT_FOUND && !flowchart.is_action(ask, "Player", "Wait"));
		assert(@catch(flowchart.actor_name(flowchart.events.get_ref(5))) == evfl::NOT_FOUND);

		// adding actions and queries (found ones are not added twice)
		ushort[2] talk = flowchart.action_index(tmem, "Player", "Talk")!!;
		assert(talk[0] == 0 && talk[1] == 1);
		ushort[2] jump = flowchart.action_index(tmem, "Player", "Jump")!!;
		assert(jump[1] == 2 && flowchart.actors[0].actions.len() == 3);
		ushort[2] query = flowchart.query_index(tmem, "Player", "Other")!!;
		assert(query[1] == 1);
		assert(@catch(flowchart.action_index(tmem, "Nobody", "Wait")) == evfl::NOT_FOUND);

		// a new event, linked in
		ushort added = flowchart.add_event(tmem, evfl::make_action("Jumped", jump, 5, null));
		assert(added == 7);
		*flowchart.events.get_ref(0).next_ref() = added;
		assert(flowchart.events[0].next()!! == 7 && flowchart.events.get_ref(1).next_ref() == null);
		assert(@catch(flowchart.events[1].next()) == evfl::NOT_FOUND);

		// a deep copy shares nothing that can change
		evfl::Event copy = flowchart.events[1].clone(tmem);
		copy.switch_event.cases.get_ref(0).event = 0;
		assert(flowchart.events[1].switch_event.cases[0].event == 2);
		assert(copy.params() != flowchart.events[1].params() && copy.params().loose_equals(flowchart.events[1].params()));

		char[] file = evfl::write_checked(tmem, &document)!!;
		evfl::Document read_back = evfl::read(tmem, file)!!;
		assert(read_back.flowchart.events.len() == 8 && read_back.flowchart.is_action(read_back.flowchart.event(7)!!, "Player", "Jump"));
	};
}

// ------------------------------------------------------------------------------------------------- real game flows

<* The decompressed-flow folder from GOGGLES_EVFL_DIR, or "" when it is unset or not a folder (the tests then skip). *>
fn String extracted_flow_folder(Allocator allocator) @local
{
	String? folder = env::get_var(allocator, "GOGGLES_EVFL_DIR");
	if (catch folder) return "";
	if (!fs::is_dir(folder))
	{
		alloc::free(allocator, folder);
		return "";
	}
	return folder;
}

fn void every_game_flow_writes_back_byte_identical() @test
{
	String folder = extracted_flow_folder(mem);
	if (folder == "") return;
	defer alloc::free(mem, folder);
	String[] names = fs::list_dir_sorted(mem, folder)!!;
	defer fs::free_names(mem, names);
	sz checked_flows = 0;
	foreach (name : names)
	{
		if (!name.ends_with(".bfevfl")) continue;
		@pool()
		{
			char[] file = fs::read_all(tmem, folder.tconcat("/").tconcat(name))!!;
			evfl::Document document = evfl::read(tmem, file)!!;
			char[] written = evfl::write(tmem, &document)!!;
			assert(mem::equals(written, file), "%s writes back differently", name);
			checked_flows++;
		};
	}
	assert(checked_flows > 0, "GOGGLES_EVFL_DIR has no .bfevfl files");
}

<* The edits of the Zig comparison program: test parameters, a new action (and a query) on the first actor, the first
   event's next pointed at the new one, a copy of the first event, a sub-flow call, a new entry point with
   variables; for a timeline a new clip with its triggers, a cut, a sub-timeline and parameters. *>
fn void edit_like_the_zig_comparison(Allocator a, evfl::Document* document) @local
{
	float[] floats = alloc::new_array(a, float, 3);
	floats[0] = 1.0;
	floats[1] = -2.5;
	floats[2] = 0.125;
	evfl::Container* inner = evfl::container_from(a, { { "Inner", evfl::int_param(3) } });
	evfl::Container* params = evfl::container_from(a, {
		{ "Int", evfl::int_param(-7) },
		{ "Text", evfl::string_param("hi") },
		{ "Flag", evfl::bool_param(true) },
		{ "Ratio", evfl::float_param(1.5) },
		{ "Arg", evfl::argument_param("ArgName") },
		{ "Who", evfl::actor_identifier_param("Link", "Two") },
		{ "Floats", evfl::float_array_param(floats) },
		{ "Nested", evfl::container_param(inner) },
		{ "Int", evfl::int_param(9) },
	});
	if (document.flowchart)
	{
		evfl::Flowchart* flowchart = document.flowchart;
		ushort[2] actor_action = { 0, 0 };
		if (flowchart.actors.len() > 0)
		{
			String first_actor = flowchart.actors[0].name;
			if (try found = flowchart.action_index(a, first_actor, "GotTestAction")) actor_action = found;
			(void)flowchart.query_index(a, first_actor, "TestQuery");
		}
		ushort new_index = flowchart.add_event(a, evfl::make_action("TestEvent", actor_action, evfl::NONE, params));
		if (flowchart.events.len() > 1)
		{
			ushort* next = flowchart.events.get_ref(0).next_ref();
			if (next) *next = new_index;
			evfl::Event copy = flowchart.events[0].clone(a);
			copy.name = "Clone0";
			flowchart.add_event(a, copy);
		}
		flowchart.add_event(a, evfl::make_sub_flow("TestSub", "", "TestEntry", new_index, null));
		evfl::EntryPoint entry = evfl::new_entry_point("TestEntry");
		entry.main_event = new_index;
		entry.sub_flow_events.init(a);
		entry.sub_flow_events.push((ushort)(flowchart.events.len() - 1));
		entry.variables.init(a);
		entry.variables.push({ "VarInt", { .kind = INT, .integer = -5 } });
		entry.variables.push({ "VarBool", { .kind = BOOL, .boolean = true } });
		entry.variables.push({ "VarFloat", { .kind = FLOAT, .decimal = 2.25 } });
		flowchart.entry_points.push(entry);
	}
	else
	{
		evfl::Timeline* timeline = document.timeline;
		ushort clip_index = (ushort)timeline.clips.len();
		timeline.clips.push({ .start = 1.0, .duration = 2.5, .actor = 0, .action = 0, .unknown = 3, .params = params });
		timeline.triggers.push({ clip_index, 1 });
		timeline.triggers.push({ clip_index, 2 });
		timeline.cuts.push({ .start = 4.0, .unknown = 7, .name = "TestCut" });
		timeline.subtimelines.push("TestSubTimeline");
		if (timeline.params)
		{
			timeline.params.put(a, "Extra", evfl::int_param(1));
		}
		else
		{
			timeline.params = params;
		}
	}
}

struct PinnedFlow @local
{
	String name;
	String unchanged_sha256;
	String edited_sha256;
}

fn void edited_game_flows_match_zig() @test
{
	String folder = extracted_flow_folder(mem);
	if (folder == "") return;
	defer alloc::free(mem, folder);
	PinnedFlow[3] pinned_flows = {
		{ "ActionGuide.bfevfl",
			"275e9ec92e34c08142428d7e0f214139072e28d62d0fc512ab4bb93f7d564a09",
			"22c3c032eef735fced8ded04d26bea786fc7acea0059e6f49271af04d75190c0" },
		{ "WaterTemple_Gimick.bfevfl",
			"e5dafef703e25f5e287de7edfe6f3b090637790520efa24be231d7d52e24cf00",
			"96e3bb7f8526927e9aeed4dc5875456a21609755151ddd653ebbfb57e7025f93" },
		{ "Dm_Awake_Fire.bfevfl", // a timeline
			"f18160599ec00f718500a33573e8f1322d2f59402a80d83d89209942e5bc86aa",
			"c9cb66cdc7b6c08eb54a91f8a0241a0b620ea0f37f4e464c668be2c34fd24eea" },
	};
	foreach (pinned : pinned_flows)
	{
		@pool()
		{
			char[]? read_file = fs::read_all(tmem, folder.tconcat("/").tconcat(pinned.name));
			if (catch read_file) continue;
			char[] file = read_file;
			assert(sha256_hex_is(file, pinned.unchanged_sha256), "%s is not the expected game file", pinned.name);
			evfl::Document document = evfl::read(tmem, file)!!;
			edit_like_the_zig_comparison(tmem, &document);
			char[] edited = evfl::write_checked(tmem, &document)!!;
			assert(sha256_hex_is(edited, pinned.edited_sha256), "%s edits differently from Zig", pinned.name);
		};
	}
}
