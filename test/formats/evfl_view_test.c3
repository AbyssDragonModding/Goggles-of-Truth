// Tests for goggles::formats::evfl_view (src/formats/evfl_view.c3).
//
// The Zig module has no tests of its own. These run on a synthetic event flow (built by a throwaway script to cover
// every event type, every parameter kind, a nested dictionary, a null parameter, an entry-point dictionary longer
// than the entry-point table, and a sub-flow with no entry name). Every expected value, including the bytes after
// the pinned patch sequence (length and FNV-1a 64 hash), came from a throwaway program built from the frozen Zig
// src/formats/evfl_view.zig (release 0.8.9) reading the same bytes.
//
// Real game flows: every .bfevfl in the romfs is zstd-compressed, so a test reading them waits for formats/zstd. For
// this translation all 914 game flows (Event/EventFlow) were decompressed outside the repo and dumped by both the Zig
// and the C3 view (every flowchart, event, parameter, offset and lookup, entry-point reachability, a patch sequence
// with check(), and four truncations each), plus 1500 randomly damaged copies: the outputs were byte-identical.
module goggles::tests::formats::evfl_view;
import goggles::formats::evfl_view;
import goggles::core::bytes;

const char[*] SYNTHETIC_FLOW =
	x"42464556464c0000000000000000000000000000000000000000000080050000010000000000000030000000000000003800000000000000"
	x"0000000000000000000000000000000001000000000005000200000000000000800000000000000090000000000000000801000000000000"
	x"d8040000000000004005000000000000090053796e7468657469630000000000c80000000000000000000000000000000000000000000000"
	x"d000000000000000f0000000000000000000000000000000020001000000000003004e7063000000e000000000000000e800000000000000"
	x"040054616c6b00000400476976650000f800000000000000080041736b5965734e6f0000000000002e040000000000000000010000000100"
	x"0803000000000000000000000000000000000000000000000000000000000000480400000000000001000200000000000000000000000000"
	x"380400000000000000000000000000000000000000000000500400000000000002000100040000004e040000000000000000000000000000"
	x"0000000000000000000000000000000056040000000000000300040000000000000000000000000000000000000000000000000000000000"
	x"00000000000000005c040000000000000400ffff000000008804000000000000d00400000000000000000000000000000000000000000000"
	x"02000000000000000000000000000000fbffffff000000000300000000000000000000000000000001000000000000000400000000000000"
	x"00000000000000000000c03f0000000005000000000000000000000000000000580200000000000001005800000000000100010000000000"
	x"780200000000000040020000000000000000000001000000000000000000000000000000000000000000000000000000a002000000000000"
	x"0500496e6e65720006000000000000000000000000000000c002000000000000050052757065650000000000000000000000000000000000"
	x"e00200000000000007004172674e616d65000000000000000700000000000000000000000000000000000000000000000100080000000000"
	x"5803000000000000a802000000000000f80100000000000010020000000000002802000000000000c8020000000000006002000000000000"
	x"f00200000000000000000000000000000000000008000000000000000000000000000000000000000000000000000000f003000000000000"
	x"0000000000000000f80300000000000000000000000000000004000000000000000000000000000008040000000000000000000000000000"
	x"1004000000000000000000000000000016040000000000000000000000000000200400000000000000000000000000002604000000000000"
	x"04004974656d00000500436f756e74000400466c6167000005005363616c650003004172670006004e657374656400000300417272000500"
	x"456d707479000300457630000000000000000000020000000100000004000000030045763100030003004576320003004576330003004576"
	x"34000000000000000500000000000000000000000000000080040000000000000400426f6d6200000100010000000000a004000000000000"
	x"68040000000000000000000001000000000000000000000000000000000000000000000000000000c80400000000000004004974656d0000"
	x"05004f7468657200000000000300000000000000000000000000000000000000000000000000000020050000000000000000000000000000"
	x"28050000000000000000000000000000340500000000000005005374617274000800537461727454776f00000600556e7573656400000000"
	x"0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
	x"0000000002000000";

// Offsets the Zig view reported for the synthetic flow's patchable parameters.
const sz EV0_ITEM_POINTER = 696;
const sz EV0_COUNT_VALUE = 520;
const sz EV0_NESTED_INNER_POINTER = 592;
const sz EV4_ITEM_POINTER = 1144;

fn ulong fnv1a_64(char[] data) @local
{
	ulong hash = 0xcbf29ce484222325;
	foreach (byte : data)
	{
		hash ^= byte;
		hash *= 0x100000001b3;
	}
	return hash;
}

fn void reads_flowchart_and_entry_points() @test
{
	evfl_view::View view;
	view.init(mem, &SYNTHETIC_FLOW)!!;
	defer view.free();
	assert(view.flowcharts.len == 1);
	evfl_view::Flowchart* flowchart = &view.flowcharts[0];
	assert(flowchart.name == "Synthetic");
	assert(flowchart.events.len == 5);
	// the dictionary names all three, though only two entry points exist
	assert(flowchart.entry_points.len == 3);
	assert(flowchart.entry_points[0] == "Start" && flowchart.entry_points[1] == "StartTwo");
	assert(flowchart.entry_points[2] == "Unused");
	assert((String)view.bytes_view() == (String)SYNTHETIC_FLOW[..]);
}

fn void reads_every_event_type() @test
{
	evfl_view::View view;
	view.init(mem, &SYNTHETIC_FLOW)!!;
	defer view.free();
	evfl_view::Event[] events = view.flowcharts[0].events;

	evfl_view::Event* action = &events[0];
	assert(action.index == 0 && action.name == "Ev0" && action.type == ACTION && action.offset == 264);
	assert(action.actor == "Npc" && action.action == "Give");
	assert(!evfl_view::is_present(action.query));
	assert(action.query == "");  // an absent string still compares as empty
	assert(action.has_next && action.next == 1 && !action.has_join);
	assert(action.params != null);

	evfl_view::Event* switch_event = &events[1];
	assert(switch_event.type == SWITCH && switch_event.offset == 312);
	assert(switch_event.actor == "Npc" && switch_event.query == "AskYesNo");
	assert(!evfl_view::is_present(switch_event.action));
	assert(!switch_event.has_next);
	assert(switch_event.cases.len == 2);
	assert(switch_event.cases[0].value == 0 && switch_event.cases[0].target == 2);
	assert(switch_event.cases[1].value == 1 && switch_event.cases[1].target == 4);
	assert(switch_event.params == null);

	evfl_view::Event* fork = &events[2];
	assert(fork.type == FORK && !evfl_view::is_present(fork.actor));
	assert(fork.has_join && fork.join == 4 && !fork.has_next);
	assert(fork.forks.len == 1 && fork.forks[0] == 3);

	evfl_view::Event* join = &events[3];
	assert(join.type == JOIN && join.has_next && join.next == 4);

	evfl_view::Event* sub_flow = &events[4];
	assert(sub_flow.type == SUB_FLOW && sub_flow.has_next && sub_flow.next == 0xFFFF);
	assert(sub_flow.flowchart == "Other");
	assert(!evfl_view::is_present(sub_flow.entry));
	assert(sub_flow.params != null && sub_flow.params.string_offset("Item")!! == EV4_ITEM_POINTER);
}

fn void entry_points_reach_events_depth_first() @test
{
	evfl_view::View view;
	view.init(mem, &SYNTHETIC_FLOW)!!;
	defer view.free();
	evfl_view::Event[] events = view.flowcharts[0].events;
	assert(events[0].entry_points.len() == 1 && events[0].entry_points[0] == "Start");
	assert(events[1].entry_points.len() == 1);
	for (sz index = 2; index < 5; index++)
	{
		assert(events[index].entry_points.len() == 2);
		assert(events[index].entry_points[0] == "Start" && events[index].entry_points[1] == "StartTwo");
	}
	assert(events[0].reached_from("Sta") && events[0].reached_from_exactly("Start"));
	assert(!events[0].reached_from("StartT") && !events[0].reached_from_exactly("Sta"));
	assert(events[3].reached_from("StartT") && events[3].reached_from_exactly("StartTwo"));
	// the third dictionary name has no entry point record, so it reaches nothing
	foreach (&event : events) assert(!event.reached_from("Unused"));
}

fn void reads_every_parameter_kind() @test
{
	evfl_view::View view;
	view.init(mem, &SYNTHETIC_FLOW)!!;
	defer view.free();
	evfl_view::Params* params = view.flowcharts[0].events[0].params;
	assert(params.names.len == 8);

	assert(params.values[0].kind == STRING && params.values[0].text == "Rupee");
	assert(params.offsets[0] == EV0_ITEM_POINTER);
	assert(params.values[1].kind == INT && params.values[1].int_value == -5);
	assert(params.offsets[1] == EV0_COUNT_VALUE);
	assert(params.values[2].kind == BOOL && params.values[2].bool_value);
	assert(params.offsets[2] == evfl_view::NO_OFFSET);
	assert(params.values[3].kind == FLOAT && bitcast(params.values[3].float_value, uint) == 0x3fc00000);
	assert(params.values[4].kind == ARGUMENT && params.values[4].text == "ArgName");
	assert(params.offsets[4] == evfl_view::NO_OFFSET);
	assert(params.values[5].kind == DICT);
	evfl_view::Params* nested = params.values[5].dict;
	assert(nested.names.len == 1 && nested.names[0] == "Inner");
	assert(nested.values[0].kind == STRING && nested.values[0].text == "X");
	assert(nested.offsets[0] == EV0_NESTED_INNER_POINTER);
	// type 7 (an array) and a null item pointer are both OTHER
	assert(params.values[6].kind == OTHER && params.values[7].kind == OTHER);
	assert(params.offsets[6] == evfl_view::NO_OFFSET && params.offsets[7] == evfl_view::NO_OFFSET);
}

fn void parameter_lookups_match_zig() @test
{
	evfl_view::View view;
	view.init(mem, &SYNTHETIC_FLOW)!!;
	defer view.free();
	evfl_view::Params* params = view.flowcharts[0].events[0].params;

	assert(params.get("Count")!!.int_value == -5);
	assert(@catch(params.get("Missing")) == evfl_view::NO_SUCH_PARAMETER);

	assert(params.get_string("Item")!! == "Rupee");
	assert(@catch(params.get_string("Arg")) == evfl_view::NO_SUCH_PARAMETER);
	assert(@catch(params.get_string("Count")) == evfl_view::NO_SUCH_PARAMETER);

	// bools count as ints (0/1), floats don't
	assert(params.get_int("Count")!! == -5);
	assert(params.get_int("Flag")!! == 1);
	assert(@catch(params.get_int("Scale")) == evfl_view::NO_SUCH_PARAMETER);
	assert(@catch(params.get_int("Item")) == evfl_view::NO_SUCH_PARAMETER);

	assert(params.is_string("Item", "Rupee"));
	assert(!params.is_string("Item", "Rupe"));
	assert(!params.is_string("Arg", "ArgName"));
	assert(!params.is_string("Missing", ""));

	assert(params.string_offset("Item")!! == EV0_ITEM_POINTER);
	assert(@catch(params.string_offset("Count")) == evfl_view::NO_SUCH_PARAMETER);
	assert(params.int_offset("Count")!! == EV0_COUNT_VALUE);
	assert(@catch(params.int_offset("Flag")) == evfl_view::NO_SUCH_PARAMETER);
	assert(@catch(params.int_offset("Item")) == evfl_view::NO_SUCH_PARAMETER);
}

fn void patches_in_place_and_reparses() @test
{
	evfl_view::View view;
	view.init(mem, &SYNTHETIC_FLOW)!!;
	defer view.free();
	view.set_string_param(EV0_ITEM_POINTER, "Bow");
	view.set_int_param(EV0_COUNT_VALUE, 99);
	view.set_case_targets(&view.flowcharts[0].events[1], { 1 }, { 3 })!!;

	char[] patched = view.bytes_view();
	// the string goes at the old end (already 8-aligned): length, bytes, terminator, then padding to 8
	assert(patched.len == SYNTHETIC_FLOW.len + 8);
	assert(bytes::u64_at(patched, EV0_ITEM_POINTER)!! == SYNTHETIC_FLOW.len);
	assert(bytes::u16_at(patched, SYNTHETIC_FLOW.len)!! == 3);
	assert((String)patched[SYNTHETIC_FLOW.len + 2:4] == "Bow\0");
	assert(bytes::u32_at(patched, 0x1C)!! == patched.len);
	view.check(mem)!!;

	evfl_view::View reparsed;
	reparsed.init(mem, patched)!!;
	defer reparsed.free();
	evfl_view::Event[] events = reparsed.flowcharts[0].events;
	assert(events[0].params.get_string("Item")!! == "Bow");
	assert(events[0].params.get_int("Count")!! == 99);
	assert(events[1].cases[0].target == 2 && events[1].cases[1].target == 3);
}

fn void patch_sequence_matches_zig_bytes() @test
{
	evfl_view::View view;
	view.init(mem, &SYNTHETIC_FLOW)!!;
	defer view.free();
	view.set_string_param(EV0_ITEM_POINTER, "PatchedString");
	view.set_int_param(EV0_COUNT_VALUE, -12345);
	view.set_case_targets(&view.flowcharts[0].events[1], { 0, 999 }, { 2, 5 })!!;
	view.set_string_param(EV4_ITEM_POINTER, "");
	view.check(mem)!!;
	assert(view.bytes_view().len == 1432);
	assert(fnv1a_64(view.bytes_view()) == 0x2cfd5c532b70bdf4);
}

fn void malformed_flows_are_invalid_data() @test
{
	char[] flow = &SYNTHETIC_FLOW;
	evfl_view::View view;
	// a cut that keeps every record still reads, as in Zig
	view.init(mem, flow[:SYNTHETIC_FLOW.len - 1])!!;
	view.free();
	assert(@catch(view.init(mem, flow[:SYNTHETIC_FLOW.len / 2])) == bytes::INVALID_DATA);
	assert(@catch(view.init(mem, flow[:0x30])) == bytes::INVALID_DATA);
	assert(@catch(view.init(mem, flow[:0x2F])) == bytes::INVALID_DATA);
	assert(@catch(view.init(mem, {})) == bytes::INVALID_DATA);

	char[SYNTHETIC_FLOW.len] damaged = SYNTHETIC_FLOW;
	damaged[0] = 'X';
	assert(@catch(view.init(mem, &damaged)) == bytes::INVALID_DATA);
	// the action event's action index points past the actor's two actions
	damaged = SYNTHETIC_FLOW;
	damaged[264 + 0xE] = 2;
	assert(@catch(view.init(mem, &damaged)) == bytes::INVALID_DATA);
	// a dictionary claiming more names than the file can hold
	damaged = SYNTHETIC_FLOW;
	bytes::put_u32(&damaged, 0x4D8 + 4, 0xFFFFFFFF);
	assert(@catch(view.init(mem, &damaged)) == bytes::INVALID_DATA);
}
