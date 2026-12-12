// A read-only view of an event flow plus the file offsets of its parameters, for patching a file in place
// (Zig src/formats/evfl_view.zig).
//
// This is the older, simpler reader (rando/formats.py EvflFile). The world scan records where an item parameter
// lives (its file offset), and the generator re-points that one string later without rewriting the file: the new
// string is appended at the end and the pointer, already in the relocation table, gets the new offset.
// For structural edits (new events) use formats/evfl instead.
//
// Memory: Zig asks the caller for an arena. Here the view makes its own arena (backed by the caller's allocator) for
// every parsed table, and keeps the patchable file bytes in a list of the caller's allocator; `View.free()` releases
// both. Every string the view reports (names, parameter values) points into the arena or the view's bytes, so it is
// valid until `free()` (or, for strings inside the bytes, until the next `set_string_param`, which may move them).
//
// Faults: malformed data returns bytes::INVALID_DATA (Zig error.InvalidData). Zig's error.OutOfMemory has no C3
// counterpart: C3 allocators stop the program when memory runs out.
//
// Absent values: Zig's optional fields become, in C3,
// - optional strings (`actor`, `action`, `query`, `flowchart`, `entry`): a null slice (`.ptr == null`, see
//   `is_present`). A present but empty string is a non-null slice of length 0, as in Zig.
// - optional numbers (`next`, `join`): a value plus a `has_next` / `has_join` flag.
// - `params`: a null pointer. Parameter offsets: NO_OFFSET.
// - Params lookups that Zig answers with null return the NO_SUCH_PARAMETER fault.
module goggles::formats::evfl_view;
import goggles::core::bytes;
import std::collections::list;
import std::core::mem::allocators;

<* A Params lookup found no parameter of that name (and kind). Zig: the lookup returned null. *>
excuse NO_SUCH_PARAMETER;

<* `Params.offsets` entry of a value that has no patchable field (Zig: null). *>
const sz NO_OFFSET = -1;

<* Page size of the arena holding a view's parsed tables (game flows are ~50 KiB on average). *>
const sz VIEW_ARENA_PAGE_SIZE = 64 * 1024;

<* True when an optional string field of an Event (actor, action, query, flowchart, entry) is present. *>
macro bool is_present(String optional_string) => optional_string.ptr != null;

// ------------------------------------------------------------------------------------------------- values

enum ValueKind
{
	STRING,
	<* an argument name (container type 0) *>
	ARGUMENT,
	INT,
	BOOL,
	FLOAT,
	DICT,
	<* arrays and actor identifiers: present, but never compared *>
	OTHER,
}

<* A parameter value (Zig: the tagged union Value). Read the field that `kind` names. *>
struct Value
{
	ValueKind kind;
	union
	{
		<* STRING and ARGUMENT *>
		String text;
		int int_value;
		bool bool_value;
		float float_value;
		Params* dict;
	}
}

<* A parameter dictionary, with the offsets of its string and int values. *>
struct Params
{
	String[] names;
	Value[] values;
	<* For each value: the offset of its string pointer (string types) or its int (int type), else NO_OFFSET. *>
	sz[] offsets;
}

fn Value? Params.get(&self, String name)
{
	foreach (index, parameter_name : self.names)
	{
		if (parameter_name == name) return self.values[index];
	}
	return NO_SUCH_PARAMETER~;
}

<* A string parameter (STRING kind only, as Zig: argument names don't count). *>
fn String? Params.get_string(&self, String name)
{
	Value value = self.get(name)!;
	if (value.kind != STRING) return NO_SUCH_PARAMETER~;
	return value.text;
}

<* An int parameter (Python's isinstance(x, int) also took bools, so bools count as 0/1). *>
fn long? Params.get_int(&self, String name)
{
	Value value = self.get(name)!;
	switch (value.kind)
	{
		case INT: return value.int_value;
		case BOOL: return value.bool_value ? 1 : 0;
		default: return NO_SUCH_PARAMETER~;
	}
}

fn bool Params.is_string(&self, String name, String expected)
{
	String? value = self.get_string(name);
	if (catch value) return false;
	return value == expected;
}

<* The offset of string parameter `name`'s pointer field. *>
fn sz? Params.string_offset(&self, String name)
{
	foreach (index, parameter_name : self.names)
	{
		if (parameter_name == name && self.values[index].kind == STRING) return self.offsets[index];
	}
	return NO_SUCH_PARAMETER~;
}

<* The offset of int parameter `name`'s value. *>
fn sz? Params.int_offset(&self, String name)
{
	foreach (index, parameter_name : self.names)
	{
		if (parameter_name == name && self.values[index].kind == INT) return self.offsets[index];
	}
	return NO_SUCH_PARAMETER~;
}

// ------------------------------------------------------------------------------------------------- events

struct Case
{
	uint value;
	uint target;
}

<* Zig: EventType (action = 0 .. sub_flow = 4, other = 255; only the names matter). *>
enum EventType
{
	ACTION,
	SWITCH,
	FORK,
	JOIN,
	SUB_FLOW,
	OTHER,
}

alias EntryPointList = List{String};

struct Event
{
	sz index;
	String name;
	EventType type;
	<* file offset of the event record *>
	sz offset;
	<* null slices when absent (see is_present) *>
	String actor;
	String action;
	String query;
	ushort next;
	bool has_next;
	ushort join;
	bool has_join;
	Case[] cases;
	ushort[] forks;
	<* null when the event has no parameter dictionary *>
	Params* params;
	<* sub-flow calls (null slices when absent) *>
	String flowchart;
	String entry;
	<* the entry points that reach this event *>
	EntryPointList entry_points;
}

<* True when an entry point whose name starts with `prefix` reaches this event. *>
fn bool Event.reached_from(&self, String prefix)
{
	foreach (entry_point : self.entry_points)
	{
		if (entry_point.starts_with(prefix)) return true;
	}
	return false;
}

<* True when the entry point named exactly `name` reaches this event. *>
fn bool Event.reached_from_exactly(&self, String name)
{
	foreach (entry_point : self.entry_points)
	{
		if (entry_point == name) return true;
	}
	return false;
}

struct Flowchart
{
	String name;
	Event[] events;
	String[] entry_points;
}

// ------------------------------------------------------------------------------------------------- the view

struct View
{
	<* allocator of `data` and of the arena's pages *>
	Allocator allocator;
	<* every parsed table (flowcharts, events, params, names) *>
	DynamicArenaAllocator* arena;
	<* the file bytes, patched in place (and grown by set_string_param) *>
	List{char} data;
	Flowchart[] flowcharts;
}

<*
 Reads `source` (copied: the view patches its own bytes). On a fault nothing stays allocated; otherwise release the
 view with `free()`.
*>
fn void? View.init(&self, Allocator allocator, char[] source)
{
	*self = { .allocator = allocator };
	self.arena = alloc::new(allocator, DynamicArenaAllocator);
	self.arena.init(allocator, VIEW_ARENA_PAGE_SIZE);
	self.data.init(allocator, source.len);
	defer catch self.free();
	self.data.push_all(source);
	if (source.len < 0x30 || (String)source[0:6] != "BFEVFL") return bytes::INVALID_DATA~;
	char[] file = self.data.array_view();
	sz flowchart_count = bytes::u16_at(file, 0x20)!;
	sz flowchart_pointer_list = self.pointer_at(0x28)!;
	Flowchart[] flowcharts = alloc::new_array(self.arena, Flowchart, flowchart_count);
	foreach (index, &flowchart : flowcharts)
	{
		*flowchart = self.read_flowchart(self.pointer_at(flowchart_pointer_list + index * 8)!)!;
	}
	self.flowcharts = flowcharts;
}

fn void View.free(&self)
{
	if (self.arena)
	{
		self.arena.free();
		alloc::free(self.allocator, self.arena);
	}
	self.data.free();
	*self = {};
}

<* The current file bytes (Zig: bytesView). They move when set_string_param grows the file. *>
fn char[] View.bytes_view(&self) => self.data.array_view();

<* A file offset stored at `offset` (64-bit); INVALID_DATA when it points past the end of the file. *>
fn sz? View.pointer_at(&self, sz offset)
{
	ulong pointer = bytes::u64_at(self.data.array_view(), offset)!;
	if (pointer > (ulong)self.data.len()) return bytes::INVALID_DATA~;
	return (sz)pointer;
}

<* The length-prefixed string at `string_pointer`, or a null slice when the pointer is 0 (Zig: str). *>
fn String? View.optional_string_at(&self, sz string_pointer)
{
	String absent; // zero-initialized: a null slice
	if (string_pointer == 0) return absent;
	char[] file = self.data.array_view();
	sz length = bytes::u16_at(file, string_pointer)!;
	return (String)bytes::slice_at(file, string_pointer + 2, string_pointer + 2 + length)!;
}

<* The string at `string_pointer`, or "" when the pointer is 0 (Zig: strOrEmpty). *>
fn String? View.string_or_empty_at(&self, sz string_pointer)
{
	String text = self.optional_string_at(string_pointer)!;
	return is_present(text) ? text : "";
}

<* The names of a dictionary (Zig: dic). *>
fn String[]? View.dictionary_names(&self, sz dictionary_pointer)
{
	if (dictionary_pointer == 0) return {};
	char[] file = self.data.array_view();
	uint name_count = bytes::u32_at(file, dictionary_pointer + 4)!;
	// Every name's entry has to lie inside the file (the last one's string pointer ends at pointer + 24 + 16 * count).
	// Zig doesn't check this first, but would fail with the same InvalidData on the first entry outside the file,
	// unless the count is so large that allocating the names runs out of memory (Zig: error.OutOfMemory, C3: a stop).
	if (name_count > 0 && (ulong)dictionary_pointer + 24 + (ulong)name_count * 0x10 > (ulong)file.len)
	{
		return bytes::INVALID_DATA~;
	}
	String[] names = alloc::new_array(self.arena, String, name_count);
	foreach (index, &name : names)
	{
		*name = self.string_or_empty_at(self.pointer_at(dictionary_pointer + 8 + (index + 1) * 0x10 + 8)!)!;
	}
	return names;
}

<*
 The container (parameter value) at `container_pointer`. Returns false when the pointer is 0 (Zig: null), else true
 with the value in `found_value`.
*>
fn bool? View.read_container(&self, sz container_pointer, Value* found_value)
{
	if (container_pointer == 0) return false;
	char[] file = self.data.array_view();
	char container_type = bytes::u8_at(file, container_pointer)!;
	sz item_count = bytes::u16_at(file, container_pointer + 2)!;
	if (container_type == 1)
	{
		String[] names = self.dictionary_names(self.pointer_at(container_pointer + 8)!)!;
		if (names.len < item_count) return bytes::INVALID_DATA~;
		Params* params = alloc::new(self.arena, Params);
		*params = {
			.names = names[:item_count],
			.values = alloc::new_array(self.arena, Value, item_count),
			.offsets = alloc::new_array(self.arena, sz, item_count),
		};
		for (sz index = 0; index < item_count; index++)
		{
			sz item_pointer = self.pointer_at(container_pointer + 0x10 + index * 8)!;
			if (!self.read_container(item_pointer, &params.values[index])!) params.values[index] = { .kind = OTHER };
			params.offsets[index] = NO_OFFSET;
			if (item_pointer != 0)
			{
				char item_type = bytes::u8_at(file, item_pointer)!;
				// string (5, 6) and int (2) values can be patched in place
				if (item_type == 5 || item_type == 6 || item_type == 2) params.offsets[index] = item_pointer + 0x10;
			}
		}
		*found_value = { .kind = DICT, .dict = params };
		return true;
	}
	sz value_offset = container_pointer + 0x10;
	switch (container_type)
	{
		case 0:
			*found_value = { .kind = ARGUMENT, .text = self.string_or_empty_at(self.pointer_at(value_offset)!)! };
		case 2:
			*found_value = { .kind = INT, .int_value = bytes::i32_at(file, value_offset)! };
		case 3:
			*found_value = { .kind = BOOL, .bool_value = bytes::u32_at(file, value_offset)! != 0 };
		case 4:
			*found_value = { .kind = FLOAT, .float_value = bytes::f32_at(file, value_offset)! };
		case 5:
		case 6:
			*found_value = { .kind = STRING, .text = self.string_or_empty_at(self.pointer_at(value_offset)!)! };
		default:
			*found_value = { .kind = OTHER };
	}
	return true;
}

<* The parameter dictionary at `container_pointer`, or null when there is none or the container isn't a dictionary. *>
fn Params*? View.read_event_params(&self, sz container_pointer)
{
	Value container;
	if (!self.read_container(container_pointer, &container)!) return null;
	return container.kind == DICT ? container.dict : null;
}

struct ActorNames @private
{
	String name;
	String[] actions;
	String[] queries;
}

fn Flowchart? View.read_flowchart(&self, sz flowchart_pointer)
{
	char[] file = self.data.array_view();
	sz actor_count = bytes::u16_at(file, flowchart_pointer + 0x10)!;
	sz event_count = bytes::u16_at(file, flowchart_pointer + 0x16)!;
	sz entry_point_count = bytes::u16_at(file, flowchart_pointer + 0x18)!;
	sz actors_pointer = self.pointer_at(flowchart_pointer + 0x28)!;
	sz events_pointer = self.pointer_at(flowchart_pointer + 0x30)!;
	sz entry_point_dictionary = self.pointer_at(flowchart_pointer + 0x38)!;
	sz entry_points_pointer = self.pointer_at(flowchart_pointer + 0x40)!;

	ActorNames[] actors = alloc::new_array(self.arena, ActorNames, actor_count);
	foreach (index, &actor : actors)
	{
		sz actor_record = actors_pointer + index * 0x38;
		sz actions_pointer = self.pointer_at(actor_record + 0x18)!;
		sz queries_pointer = self.pointer_at(actor_record + 0x20)!;
		sz action_count = bytes::u16_at(file, actor_record + 0x30)!;
		sz query_count = bytes::u16_at(file, actor_record + 0x32)!;
		actor.name = self.string_or_empty_at(self.pointer_at(actor_record)!)!;
		actor.actions = alloc::new_array(self.arena, String, action_count);
		foreach (k, &action : actor.actions) *action = self.string_or_empty_at(self.pointer_at(actions_pointer + k * 8)!)!;
		actor.queries = alloc::new_array(self.arena, String, query_count);
		foreach (k, &query : actor.queries) *query = self.string_or_empty_at(self.pointer_at(queries_pointer + k * 8)!)!;
	}

	Event[] events = alloc::new_array(self.arena, Event, event_count);
	foreach (index, &event : events)
	{
		sz event_record = events_pointer + index * 0x30;
		char event_type = bytes::u8_at(file, event_record + 8)!;
		*event = {
			.index = index,
			.name = self.string_or_empty_at(self.pointer_at(event_record)!)!,
			.offset = event_record,
		};
		switch (event_type)
		{
			case 0: event.type = ACTION;
			case 1: event.type = SWITCH;
			case 2: event.type = FORK;
			case 3: event.type = JOIN;
			case 4: event.type = SUB_FLOW;
			default: event.type = OTHER;
		}
		event.entry_points.init(self.arena, 0);
		switch (event_type)
		{
			case 0:
			case 1:
				sz actor_index = bytes::u16_at(file, event_record + 0xC)!;
				ActorNames* actor = actor_index < actors.len ? &actors[actor_index] : null;
				if (actor) event.actor = actor.name;
				sz sub_index = bytes::u16_at(file, event_record + 0xE)!;
				if (event_type == 0)
				{
					event.next = bytes::u16_at(file, event_record + 0xA)!;
					event.has_next = true;
					if (actor)
					{
						if (sub_index >= actor.actions.len) return bytes::INVALID_DATA~;
						event.action = actor.actions[sub_index];
					}
				}
				else
				{
					if (actor)
					{
						if (sub_index >= actor.queries.len) return bytes::INVALID_DATA~;
						event.query = actor.queries[sub_index];
					}
					sz case_count = bytes::u16_at(file, event_record + 0xA)!;
					sz cases_pointer = self.pointer_at(event_record + 0x18)!;
					event.cases = alloc::new_array(self.arena, Case, case_count);
					foreach (k, &switch_case : event.cases)
					{
						*switch_case = {
							.value = bytes::u32_at(file, cases_pointer + k * 8)!,
							.target = bytes::u32_at(file, cases_pointer + k * 8 + 4)!,
						};
					}
				}
				event.params = self.read_event_params(self.pointer_at(event_record + 0x10)!)!;
			case 2:
				sz fork_count = bytes::u16_at(file, event_record + 0xA)!;
				sz forks_pointer = self.pointer_at(event_record + 0x10)!;
				event.join = bytes::u16_at(file, event_record + 0xC)!;
				event.has_join = true;
				event.forks = alloc::new_array(self.arena, ushort, fork_count);
				foreach (k, &fork : event.forks) *fork = bytes::u16_at(file, forks_pointer + k * 2)!;
			case 3:
				event.next = bytes::u16_at(file, event_record + 0xA)!;
				event.has_next = true;
			case 4:
				event.next = bytes::u16_at(file, event_record + 0xA)!;
				event.has_next = true;
				event.params = self.read_event_params(self.pointer_at(event_record + 0x10)!)!;
				event.flowchart = self.optional_string_at(self.pointer_at(event_record + 0x18)!)!;
				event.entry = self.optional_string_at(self.pointer_at(event_record + 0x20)!)!;
			default:
				break;
		}
	}

	// which entry points reach each event (for readable context, and the patches that check it)
	String[] entry_names = self.dictionary_names(entry_point_dictionary)!;
	bool[] seen = alloc::new_array(self.arena, bool, events.len);
	List{sz} stack;
	stack.init(self.arena, 0);
	foreach (k, name : entry_names)
	{
		if (k >= entry_point_count) break;
		sz main_event = bytes::u16_at(file, entry_points_pointer + k * 0x20 + 0x1C)!;
		seen[..] = false;
		stack.clear();
		stack.push(main_event);
		// depth-first, last pushed first (Zig's ArrayList.pop), so the visiting order matches exactly
		while (try event_index = stack.pop())
		{
			if (event_index >= events.len || seen[event_index]) continue;
			seen[event_index] = true;
			Event* event = &events[event_index];
			event.entry_points.push(name);
			if (event.has_next) stack.push(event.next);
			foreach (switch_case : event.cases) stack.push(switch_case.target);
			foreach (fork : event.forks) stack.push(fork);
			if (event.has_join) stack.push(event.join);
		}
	}
	return {
		.name = self.string_or_empty_at(self.pointer_at(flowchart_pointer + 0x20)!)!,
		.events = events,
		.entry_points = entry_names,
	};
}

// ------------------------------------------------------------------------------------------------- patching

<* Overwrites an int parameter in place (same size). *>
fn void View.set_int_param(&self, sz field_offset, int value)
{
	bytes::put_i32(self.data.array_view(), field_offset, value);
}

<*
 Rewrites a switch event's case targets in place: each case whose value is in `values` gets `targets[k]`.

 @require values.len == targets.len : "each value needs its target"
*>
fn void? View.set_case_targets(&self, Event* event, uint[] values, uint[] targets)
{
	sz cases_pointer = self.pointer_at(event.offset + 0x18)!;
	for (sz k = 0; k < event.cases.len; k++)
	{
		uint case_value = bytes::u32_at(self.data.array_view(), cases_pointer + k * 8)!;
		foreach (index, value : values)
		{
			if (value == case_value) bytes::put_u32(self.data.array_view(), cases_pointer + k * 8 + 4, targets[index]);
		}
	}
}

<*
 Re-points one string parameter to a new string appended at the end of the file. The pointer field is already in
 the relocation table, so only its value changes. Never faults (Zig's only error here was OutOfMemory).

 @require value.len <= 0xFFFF : "the string's length is stored in 16 bits"
*>
fn void View.set_string_param(&self, sz field_offset, String value)
{
	while (self.data.len() % 8 != 0) self.data.push(0);
	sz string_offset = self.data.len();
	ushort length = (ushort)value.len;
	self.data.push((char)(length & 0xFF));
	self.data.push((char)(length >> 8));
	self.data.push_all((char[])value);
	self.data.push(0);
	bytes::put_u64(self.data.array_view(), field_offset, (ulong)string_offset);
	while (self.data.len() % 8 != 0) self.data.push(0);
	// header: file size (Zig @intCast, which can't fail on a file this format can hold)
	bytes::put_u32(self.data.array_view(), 0x1C, (uint)self.data.len());
}

<* Checks the patched bytes still parse. `allocator` is used only while checking. *>
fn void? View.check(&self, Allocator allocator)
{
	View reparsed;
	reparsed.init(allocator, self.data.array_view())!;
	reparsed.free();
}
