// Event flows (Event/EventFlow/*.bfevfl): read into a document and write back in the game's own layout
// (Zig src/formats/evfl.zig).
//
// Ported (through the Zig version and rando/evfl.py) from Clawshot (https://github.com/hiKareeem/Clawshot,
// src/clawshot/formats/evfl.py), MIT License, Copyright (c) 2026 Kareem Albaba and the Clawshot contributors.
// The format notes (from the ZeldaMods wiki's BFEVFL page and the game's own files, version 0.4.0.0):
//
// - An event is 0x30 bytes. Besides the wiki's five types there are two more: 5 calls an entry point and branches
//   on the value it returns (SubFlowSwitch), and 6 ends an entry point returning a 32-bit value (Return).
// - An entry point's variable is 0x10 bytes: an 8-byte value, a u16 count (1), a u16 type (2 int, 3 bool, 4 float).
//   An entry point without variables still owns an empty dictionary of 0x18 zero bytes.
// - The string pool ("STR ") holds every name once, sorted by its bits read from the last byte's lowest bit (the
//   order the radix-tree dictionaries compare in), after a 0x14-byte header.
// - A file holds one flowchart or one timeline, never both.
//
// Writing reproduces the game's layout, so every flow in the game writes back byte-identical: header; flowchart
// pointer array and dictionary; timeline pointer array and dictionary; the flowchart (header, actors, events,
// entry point dictionary, entry points, then per event its cases or forks and parameters, per actor its parameters
// and names, per entry point its sub-flow indices and variables) or the timeline; the string pool; the relocation
// table. References between events, actors and entry points are indices, as in the file; NONE (0xFFFF) is none.
//
// The written bytes go into the seed's romfs, so they must equal the Zig writer's byte for byte.
//
// Memory: like Zig, a read document is never freed piece by piece. Everything is allocated with the allocator given
// to `read` (use an arena, or `tmem` inside the caller's `@pool()`), and strings point into the file's bytes, which
// must outlive the document. Lists inside the document own their allocator (C3 `List`); a list that was never
// initialized (an event built by hand) is initialized with the allocator passed to the first call that adds to it.
module goggles::formats::evfl;
import goggles::core::bytes;
import std::collections::list;
import std::collections::map;
import std::core::mem::allocators;
import std::sort;

<* A lookup found nothing (Zig returned null). *>
excuse NOT_FOUND;

<* "No event / actor / entry point" in an index field. *>
const ushort NONE = 0xFFFF;

const char[*] FILE_MAGIC @private = x"4246455646 4c 0000"; // "BFEVFL\0\0"
const char[*] FILE_VERSION @private = x"00040000";
const char ALIGNMENT_SHIFT @private = 3;
<* How a parameter's `true` is stored (`false` is 0). *>
const uint STORED_BOOL_TRUE @private = 0x80000001;

// container item types (the byte at an item's start)
const char ITEM_ARGUMENT @private = 0;
const char ITEM_CONTAINER @private = 1;
const char ITEM_INT @private = 2;
const char ITEM_BOOL @private = 3;
const char ITEM_FLOAT @private = 4;
const char ITEM_STRING @private = 5;
const char ITEM_FLOAT_ARRAY @private = 9;
const char ITEM_ACTOR_IDENTIFIER @private = 12;

// event types (the byte at 0x8 of an event)
const char EVENT_TYPE_ACTION @private = 0;
const char EVENT_TYPE_SWITCH @private = 1;
const char EVENT_TYPE_FORK @private = 2;
const char EVENT_TYPE_JOIN @private = 3;
const char EVENT_TYPE_SUB_FLOW @private = 4;
const char EVENT_TYPE_SUB_FLOW_SWITCH @private = 5;
const char EVENT_TYPE_RETURN @private = 6;

// ------------------------------------------------------------------------------------------------- the document

alias NameList = List{String};
alias ItemList = List{Item};
alias CaseList = List{Case};
alias EventIndexList = List{ushort};
alias ActorList = List{Actor};
alias EventList = List{Event};
alias EntryPointList = List{EntryPoint};
alias VariableList = List{Variable};
alias ClipList = List{Clip};
alias TriggerList = List{Trigger};
alias CutList = List{Cut};

<* Initializes `list` with `allocator` the first time something is added to it (Zig's unmanaged `.empty` lists take
   the allocator on each append). A C3 List left uninitialized would otherwise pick `tmem` on its own. *>
macro void @init_list_once(#list, Allocator allocator) @private
{
	if (!#list.is_initialized()) #list.init(allocator, initial_capacity: 0);
}

struct ActorIdentifier
{
	String name;
	String secondary_name;
}

<* A parameter's container type. *>
enum ParamKind : char
{
	ARGUMENT,
	CONTAINER,
	INT,
	BOOL,
	FLOAT,
	STRING,
	FLOAT_ARRAY,
	ACTOR_IDENTIFIER,
}

<* A parameter value, keeping its container type. Zig's tagged union `Param` becomes a kind plus the field that kind
   uses (`.int` / `.bool` / `.float` are `integer` / `boolean` / `decimal`, as in formats/toml). *>
struct Param
{
	ParamKind kind;
	union
	{
		String argument;                   // ARGUMENT
		Container* container;              // CONTAINER
		int integer;                       // INT
		bool boolean;                      // BOOL
		float decimal;                     // FLOAT
		String string;                     // STRING
		float[] float_array;               // FLOAT_ARRAY
		ActorIdentifier actor_identifier;  // ACTOR_IDENTIFIER
	}
}

fn Param argument_param(String text) => { .kind = ARGUMENT, .argument = text };
fn Param container_param(Container* params) => { .kind = CONTAINER, .container = params };
fn Param int_param(int number) => { .kind = INT, .integer = number };
fn Param bool_param(bool flag) => { .kind = BOOL, .boolean = flag };
fn Param float_param(float number) => { .kind = FLOAT, .decimal = number };
fn Param string_param(String text) => { .kind = STRING, .string = text };
fn Param float_array_param(float[] values) => { .kind = FLOAT_ARRAY, .float_array = values };
fn Param actor_identifier_param(String name, String secondary_name = "")
	=> { .kind = ACTOR_IDENTIFIER, .actor_identifier = { name, secondary_name } };

<* The text of a string or argument parameter (in the Python version an Argument was a str, so both compared equal
   to plain text). NOT_FOUND for other kinds. *>
fn String? Param.as_string(self)
{
	switch (self.kind)
	{
		case STRING: return self.string;
		case ARGUMENT: return self.argument;
		default: return NOT_FOUND~;
	}
}

<* The number of an int or bool parameter (bool as 0/1). NOT_FOUND for other kinds. *>
fn long? Param.as_int(self)
{
	switch (self.kind)
	{
		case INT: return self.integer;
		case BOOL: return self.boolean ? 1 : 0;
		default: return NOT_FOUND~;
	}
}

<* The value of an int, bool or float parameter as a number (Zig: numberOf). *>
fn double? Param.number_value(self)
{
	switch (self.kind)
	{
		case INT: return (double)self.integer;
		case BOOL: return self.boolean ? 1.0 : 0.0;
		case FLOAT: return (double)self.decimal;
		default: return NOT_FOUND~;
	}
}

<* Equality as the Python version compared values: 1 == 1.0 == true, strings by content. Zig: looseEql. *>
fn bool Param.loose_equals(self, Param other)
{
	if (try double own_number = self.number_value())
	{
		if (try double other_number = other.number_value()) return own_number == other_number;
	}
	switch (self.kind)
	{
		case STRING:
		case ARGUMENT:
			String own_text = self.as_string()!!;
			if (try other_text = other.as_string()) return own_text == other_text;
			return false;
		case ACTOR_IDENTIFIER:
			if (other.kind != ACTOR_IDENTIFIER) return false;
			return self.actor_identifier.name == other.actor_identifier.name
				&& self.actor_identifier.secondary_name == other.actor_identifier.secondary_name;
		case FLOAT_ARRAY:
			if (other.kind != FLOAT_ARRAY) return false;
			if (self.float_array.len != other.float_array.len) return false;
			// element by element with float ==, as Zig's std.mem.eql(f32, ...) (so NaN never equals)
			foreach (index, value : self.float_array)
			{
				if (value != other.float_array[index]) return false;
			}
			return true;
		case CONTAINER:
			if (other.kind != CONTAINER) return false;
			return self.container.loose_equals(other.container);
		default:
			return false;
	}
}

<* A deep copy: containers and float arrays are new, strings are shared. *>
fn Param Param.clone(self, Allocator allocator)
{
	switch (self.kind)
	{
		case CONTAINER:
			return container_param(self.container.clone(allocator));
		case FLOAT_ARRAY:
			float[] copied_values = alloc::new_array(allocator, float, self.float_array.len);
			copied_values[..] = self.float_array[..];
			return float_array_param(copied_values);
		default:
			return self;
	}
}

struct Item
{
	String name;
	Param value;
}

<* Parameters: an ordered list of named values (the order is written to the file). *>
struct Container
{
	ItemList items;
}

<* A new empty container. Zig: Container.create. *>
fn Container* new_container(Allocator allocator)
{
	Container* created = alloc::new(allocator, Container);
	created.items.init(allocator, initial_capacity: 0);
	return created;
}

<* The value of parameter `name`, or NOT_FOUND. *>
fn Param? Container.get(&self, String name)
{
	foreach (item : self.items)
	{
		if (item.name == name) return item.value;
	}
	return NOT_FOUND~;
}

<* The text of string or argument parameter `name`, or NOT_FOUND (missing, or another kind). *>
fn String? Container.get_string(&self, String name)
{
	return self.get(name)!.as_string();
}

fn bool Container.has(&self, String name) => @ok(self.get(name));

<* True when parameter `name` is there and loosely equals `value`. *>
fn bool Container.is(&self, String name, Param value)
{
	Param? found = self.get(name);
	if (catch found) return false;
	return found.loose_equals(value);
}

fn bool Container.is_string(&self, String name, String value)
{
	String? found = self.get_string(name);
	if (catch found) return false;
	return found == value;
}

<* Sets `name` in place when it exists, else adds it at the end. *>
fn void Container.put(&self, Allocator allocator, String name, Param value)
{
	foreach (&item : self.items)
	{
		if (item.name == name)
		{
			item.value = value;
			return;
		}
	}
	@init_list_once(self.items, allocator);
	self.items.push({ name, value });
}

fn Container* Container.clone(&self, Allocator allocator)
{
	Container* copy = new_container(allocator);
	copy.items.reserve(self.items.len());
	foreach (item : self.items) copy.items.push({ item.name, item.value.clone(allocator) });
	return copy;
}

<* Same names with equal values, in any order (Python dict equality). Zig: looseEql. *>
fn bool Container.loose_equals(&self, Container* other)
{
	if (self.items.len() != other.items.len()) return false;
	foreach (item : self.items)
	{
		Param? other_value = other.get(item.name);
		if (catch other_value) return false;
		if (!item.value.loose_equals(other_value)) return false;
	}
	return true;
}

<* Builds a container from (name, value) pairs. Zig: Container.from. *>
fn Container* container_from(Allocator allocator, Item[] pairs)
{
	Container* created = new_container(allocator);
	foreach (pair : pairs) created.put(allocator, pair.name, pair.value);
	return created;
}

<* Clones optional parameters (null stays null). *>
fn Container* clone_params(Allocator allocator, Container* params)
{
	return params ? params.clone(allocator) : null;
}

struct Actor
{
	String name;
	String secondary_name;
	String argument_name;
	NameList actions;
	NameList queries;
	Container* params;
	<* Index of the entry point this actor belongs to (NONE: none). *>
	ushort entry_point;
	char cut_number;
}

<* An actor with Zig's defaults: no secondary or argument name, no actions or queries, no entry point, cut 1. *>
fn Actor new_actor(String name) => { .name = name, .entry_point = NONE, .cut_number = 1 };

struct Case
{
	uint value;
	ushort event;
}

struct ActionEvent
{
	ushort actor;
	ushort action;
	ushort next;
	Container* params;
}

struct SwitchEvent
{
	ushort actor;
	ushort query;
	CaseList cases;
	Container* params;
}

struct ForkEvent
{
	ushort join;
	EventIndexList forks;
}

struct JoinEvent
{
	ushort next;
}

struct SubFlowEvent
{
	<* "" for this file's own flowchart. *>
	String flowchart;
	String entry_point;
	ushort next;
	Container* params;
}

<* Type 5: calls flowchart:entry_point and branches on the value a ReturnEvent there gives. *>
struct SubFlowSwitchEvent
{
	String flowchart;
	String entry_point;
	CaseList cases;
	Container* params;
}

<* Type 6: ends the entry point, returning `value`. *>
struct ReturnEvent
{
	uint value;
}

enum EventKind : char
{
	ACTION,
	SWITCH,
	FORK,
	JOIN,
	SUB_FLOW,
	SUB_FLOW_SWITCH,
	RETURN,
}

<* One event. Zig's `kind` union becomes `kind` plus the field that kind uses (`switch_` / `return_` are
   `switch_event` / `return_event`). *>
struct Event
{
	String name;
	EventKind kind;
	union
	{
		ActionEvent action;
		SwitchEvent switch_event;
		ForkEvent fork;
		JoinEvent join;
		SubFlowEvent sub_flow;
		SubFlowSwitchEvent sub_flow_switch;
		ReturnEvent return_event;
	}
}

<* The `next` link of an action, join or sub-flow event, else null. Zig: nextPtr. *>
fn ushort* Event.next_ref(&self)
{
	switch (self.kind)
	{
		case ACTION: return &self.action.next;
		case JOIN: return &self.join.next;
		case SUB_FLOW: return &self.sub_flow.next;
		default: return null;
	}
}

<* The `next` link of an action, join or sub-flow event, else NOT_FOUND. *>
fn ushort? Event.next(&self)
{
	switch (self.kind)
	{
		case ACTION: return self.action.next;
		case JOIN: return self.join.next;
		case SUB_FLOW: return self.sub_flow.next;
		default: return NOT_FOUND~;
	}
}

<* The parameters of the event kinds that have them (null for none). *>
fn Container* Event.params(&self)
{
	switch (self.kind)
	{
		case ACTION: return self.action.params;
		case SWITCH: return self.switch_event.params;
		case SUB_FLOW: return self.sub_flow.params;
		case SUB_FLOW_SWITCH: return self.sub_flow_switch.params;
		default: return null;
	}
}

<* Appends every event this one can lead to (cases, forks and join, or next) to `out`. *>
fn void Event.targets(&self, EventIndexList* out, Allocator allocator)
{
	@init_list_once(*out, allocator);
	switch (self.kind)
	{
		case SWITCH:
			foreach (switch_case : self.switch_event.cases) out.push(switch_case.event);
		case SUB_FLOW_SWITCH:
			foreach (switch_case : self.sub_flow_switch.cases) out.push(switch_case.event);
		case FORK:
			out.push_all(self.fork.forks.array_view());
			out.push(self.fork.join);
		case ACTION:
			out.push(self.action.next);
		case JOIN:
			out.push(self.join.next);
		case SUB_FLOW:
			out.push(self.sub_flow.next);
		case RETURN:
			break;
	}
}

<* True when this event can lead to `index`. Zig: leadsTo. *>
fn bool Event.leads_to(&self, ushort index)
{
	switch (self.kind)
	{
		case SWITCH:
			foreach (switch_case : self.switch_event.cases)
			{
				if (switch_case.event == index) return true;
			}
		case SUB_FLOW_SWITCH:
			foreach (switch_case : self.sub_flow_switch.cases)
			{
				if (switch_case.event == index) return true;
			}
		case FORK:
			if (self.fork.join == index) return true;
			foreach (fork_target : self.fork.forks)
			{
				if (fork_target == index) return true;
			}
		default:
			if (try next_event = self.next()) return next_event == index;
	}
	return false;
}

macro CaseList @clone_case_list(CaseList original, Allocator allocator) @private
{
	CaseList copy;
	copy.init(allocator, initial_capacity: original.len());
	copy.push_all(original.array_view());
	return copy;
}

<* A deep copy (lists and parameters are new). *>
fn Event Event.clone(self, Allocator allocator)
{
	Event copy = self;
	switch (copy.kind)
	{
		case ACTION:
			copy.action.params = clone_params(allocator, copy.action.params);
		case SWITCH:
			copy.switch_event.cases = @clone_case_list(self.switch_event.cases, allocator);
			copy.switch_event.params = clone_params(allocator, copy.switch_event.params);
		case FORK:
			EventIndexList forks;
			forks.init(allocator, initial_capacity: self.fork.forks.len());
			forks.push_all(self.fork.forks.array_view());
			copy.fork.forks = forks;
		case JOIN:
		case RETURN:
			break;
		case SUB_FLOW:
			copy.sub_flow.params = clone_params(allocator, copy.sub_flow.params);
		case SUB_FLOW_SWITCH:
			copy.sub_flow_switch.cases = @clone_case_list(self.sub_flow_switch.cases, allocator);
			copy.sub_flow_switch.params = clone_params(allocator, copy.sub_flow_switch.params);
	}
	return copy;
}

enum VariableKind : char
{
	INT,
	BOOL,
	FLOAT,
}

struct VariableValue
{
	VariableKind kind;
	union
	{
		long integer;   // INT
		bool boolean;   // BOOL
		float decimal;  // FLOAT
	}
}

struct Variable
{
	String name;
	VariableValue value;
}

struct EntryPoint
{
	String name;
	ushort main_event;
	EventIndexList sub_flow_events;
	VariableList variables;
}

<* An entry point with Zig's defaults: no main event, no sub-flow events, no variables. *>
fn EntryPoint new_entry_point(String name) => { .name = name, .main_event = NONE };

fn bool EntryPoint.has_sub_flow_event(&self, ushort index)
{
	foreach (sub_flow_event : self.sub_flow_events)
	{
		if (sub_flow_event == index) return true;
	}
	return false;
}

struct Flowchart
{
	String name;
	ActorList actors;
	EventList events;
	EntryPointList entry_points;
}

<* The entry point named `name`, or NOT_FOUND. Zig: entryPoint. *>
fn EntryPoint*? Flowchart.entry_point(&self, String name)
{
	foreach (&entry : self.entry_points)
	{
		if (entry.name == name) return entry;
	}
	return NOT_FOUND~;
}

<* The event at `index`, or NOT_FOUND past the end. *>
fn Event*? Flowchart.event(&self, ushort index)
{
	if (index >= self.events.len()) return NOT_FOUND~;
	return self.events.get_ref(index);
}

<* Index of the event named `name`, or NOT_FOUND. *>
fn ushort? Flowchart.event_by_name(&self, String name)
{
	foreach (index, event : self.events)
	{
		if (event.name == name) return (ushort)index;
	}
	return NOT_FOUND~;
}

<* Adds an event at the end; returns its index (truncated to 16 bits as Zig's ReleaseFast @intCast). *>
fn ushort Flowchart.add_event(&self, Allocator allocator, Event new_event)
{
	@init_list_once(self.events, allocator);
	self.events.push(new_event);
	return (ushort)(self.events.len() - 1);
}

<* The actor named `name` without a secondary name, or NOT_FOUND. *>
fn ushort? Flowchart.find_actor(&self, String name)
{
	foreach (index, actor : self.actors)
	{
		if (actor.name == name && actor.secondary_name.len == 0) return (ushort)index;
	}
	return NOT_FOUND~;
}

<* Name of an action event's action (NOT_FOUND for other events or a bad index). *>
fn String? Flowchart.action_name(&self, Event* event)
{
	if (event.kind != ACTION) return NOT_FOUND~;
	ActionEvent action = event.action;
	if (action.actor >= self.actors.len()) return NOT_FOUND~;
	Actor* actor = self.actors.get_ref(action.actor);
	if (action.action >= actor.actions.len()) return NOT_FOUND~;
	return actor.actions[action.action];
}

<* Name of a switch event's query (NOT_FOUND for other events or a bad index). *>
fn String? Flowchart.query_name(&self, Event* event)
{
	if (event.kind != SWITCH) return NOT_FOUND~;
	SwitchEvent query = event.switch_event;
	if (query.actor >= self.actors.len()) return NOT_FOUND~;
	Actor* actor = self.actors.get_ref(query.actor);
	if (query.query >= actor.queries.len()) return NOT_FOUND~;
	return actor.queries[query.query];
}

<* Name of the actor an action or switch event uses (NOT_FOUND otherwise). *>
fn String? Flowchart.actor_name(&self, Event* event)
{
	ushort actor_index;
	switch (event.kind)
	{
		case ACTION: actor_index = event.action.actor;
		case SWITCH: actor_index = event.switch_event.actor;
		default: return NOT_FOUND~;
	}
	if (actor_index >= self.actors.len()) return NOT_FOUND~;
	return self.actors[actor_index].name;
}

<* True for an action event `actor`.`action`. *>
fn bool Flowchart.is_action(&self, Event* event, String actor, String action)
{
	String? found_actor = self.actor_name(event);
	if (catch found_actor) return false;
	String? found_action = self.action_name(event);
	if (catch found_action) return false;
	return found_actor == actor && found_action == action;
}

<* True for a switch event asking `actor`.`query`. *>
fn bool Flowchart.is_query(&self, Event* event, String actor, String query)
{
	String? found_actor = self.actor_name(event);
	if (catch found_actor) return false;
	String? found_query = self.query_name(event);
	if (catch found_query) return false;
	return found_actor == actor && found_query == query;
}

<* Index of `name` in `names`, appending it when missing. *>
fn ushort index_in_or_append(NameList* names, Allocator allocator, String name) @private
{
	foreach (index, existing : *names)
	{
		if (existing == name) return (ushort)index;
	}
	@init_list_once(*names, allocator);
	names.push(name);
	return (ushort)(names.len() - 1);
}

<* (actor index, action index) of `actor_name`.`action`, adding the action to the actor when it is missing.
   NOT_FOUND when the flow has no such actor. Zig: actionIndex. *>
fn ushort[2]? Flowchart.action_index(&self, Allocator allocator, String actor_name, String action)
{
	ushort actor_index = self.find_actor(actor_name)!;
	Actor* actor = self.actors.get_ref(actor_index);
	return { actor_index, index_in_or_append(&actor.actions, allocator, action) };
}

<* Like action_index, for a query. *>
fn ushort[2]? Flowchart.query_index(&self, Allocator allocator, String actor_name, String query)
{
	ushort actor_index = self.find_actor(actor_name)!;
	Actor* actor = self.actors.get_ref(actor_index);
	return { actor_index, index_in_or_append(&actor.queries, allocator, query) };
}

<* Every event reachable from `start` inside this flowchart (sub-flow calls are not followed). The result is a set
   over event indices (true = reachable), allocated with `allocator`. *>
fn bool[] Flowchart.reach(&self, Allocator allocator, ushort start)
{
	sz event_count = self.events.len();
	bool[] seen = alloc::new_array(allocator, bool, event_count);
	EventIndexList stack;
	stack.init(allocator, initial_capacity: 0);
	defer stack.free();
	stack.push(start);
	while (try ushort event_index = stack.pop())
	{
		if (event_index >= event_count || seen[event_index]) continue;
		seen[event_index] = true;
		self.events.get_ref(event_index).targets(&stack, allocator);
	}
	return seen;
}

<* Indices of the events that can lead to `index` (in event order), allocated with `allocator`. *>
fn ushort[] Flowchart.predecessors(&self, Allocator allocator, ushort index)
{
	EventIndexList found;
	found.init(allocator, initial_capacity: 0);
	defer found.free();
	foreach (event_index, &event : self.events)
	{
		if (event.leads_to(index)) found.push((ushort)event_index);
	}
	return found.to_array(allocator);
}

struct Clip
{
	float start;
	float duration;
	ushort actor;
	ushort action;
	<* the byte at 0xC *>
	char unknown;
	Container* params;
}

struct Trigger
{
	ushort clip;
	<* 1 enter, 2 leave (Zig: `type`) *>
	char trigger_type;
}

struct Cut
{
	float start;
	<* the u32 at 0x4 *>
	uint unknown;
	String name;
	Container* params;
}

struct Timeline
{
	String name;
	float duration;
	ActorList actors;
	ClipList clips;
	TriggerList triggers;
	NameList subtimelines;
	CutList cuts;
	Container* params;
}

struct Document
{
	String name;
	<* Exactly one of flowchart and timeline is set (null: not there). *>
	Flowchart* flowchart;
	Timeline* timeline;
}

// ------------------------------------------------------------------------------------------------------- reading

<* Reads the pieces of one file; every result is allocated with `allocator`. *>
struct FlowReader @private
{
	char[] data;
	Allocator allocator;
}

<* A pointer field (an absolute offset), INVALID_DATA when it points past the end of the file. *>
fn sz? FlowReader.pointer_at(&self, sz offset)
{
	ulong target = bytes::u64_at(self.data, offset)!;
	if (target > self.data.len) return bytes::INVALID_DATA~;
	return (sz)target;
}

<* The pascal string at `offset` (a u16 length, then the bytes). *>
fn String? FlowReader.string_at(&self, sz offset)
{
	if (offset == 0 || offset >= self.data.len) return bytes::INVALID_DATA~;
	sz length = bytes::u16_at(self.data, offset)!;
	return (String)bytes::slice_at(self.data, offset + 2, offset + 2 + length)!;
}

<* True when the 4 bytes at `offset` are `magic`; INVALID_DATA when they are past the end. *>
fn bool? FlowReader.has_magic_at(&self, sz offset, String magic)
{
	return (String)bytes::slice_at(self.data, offset, offset + 4)! == magic;
}

<* The names of a dictionary ("DIC "), in entry order. *>
fn String[]? FlowReader.dictionary_names(&self, sz offset)
{
	if (!self.has_magic_at(offset, "DIC ")!) return bytes::INVALID_DATA~;
	uint name_count = bytes::u32_at(self.data, offset + 4)!;
	// Zig allocates the list first and then fails on the first entry past the end; the outcome is the same
	// INVALID_DATA, but a corrupt count can't ask for gigabytes here.
	if ((ulong)self.data.len - (ulong)offset < 0x18 + 0x10 * (ulong)name_count) return bytes::INVALID_DATA~;
	String[] names = alloc::new_array(self.allocator, String, name_count);
	foreach (index, &name : names)
	{
		*name = self.string_at(self.pointer_at(offset + 0x18 + 0x10 * index + 8)!)!;
	}
	return names;
}

<* The container at `offset`, or null when `offset` is 0. INVALID_DATA when the item there isn't a container. *>
fn Container*? FlowReader.container_at(&self, sz offset)
{
	if (offset == 0) return null;
	Param value = self.item_at(offset)!;
	if (value.kind != CONTAINER) return bytes::INVALID_DATA~;
	return value.container;
}

fn Param? FlowReader.item_at(&self, sz offset)
{
	char item_type = bytes::u8_at(self.data, offset)!;
	ushort count = bytes::u16_at(self.data, offset + 2)!;
	sz payload = offset + 0x10;
	switch (item_type)
	{
		case ITEM_CONTAINER:
			String[] names = self.dictionary_names(self.pointer_at(offset + 8)!)!;
			if (names.len != count) return bytes::INVALID_DATA~;
			Container* params = new_container(self.allocator);
			params.items.reserve(count);
			foreach (index, name : names)
			{
				params.items.push({ name, self.item_at(self.pointer_at(payload + 8 * index)!)! });
			}
			return container_param(params);
		case ITEM_ARGUMENT:
			return argument_param(self.string_at(self.pointer_at(payload)!)!);
		case ITEM_STRING:
			return string_param(self.string_at(self.pointer_at(payload)!)!);
		case ITEM_INT:
			return int_param(bytes::i32_at(self.data, payload)!);
		case ITEM_BOOL:
			uint stored = bytes::u32_at(self.data, payload)!;
			if (stored != 0 && stored != STORED_BOOL_TRUE) return bytes::INVALID_DATA~;
			return bool_param(stored == STORED_BOOL_TRUE);
		case ITEM_FLOAT:
			return float_param(bytes::f32_at(self.data, payload)!);
		case ITEM_FLOAT_ARRAY:
			float[] values = alloc::new_array(self.allocator, float, count);
			foreach (index, &value : values) *value = bytes::f32_at(self.data, payload + 4 * index)!;
			return float_array_param(values);
		case ITEM_ACTOR_IDENTIFIER:
			String name = self.string_at(self.pointer_at(payload)!)!;
			String secondary_name = self.string_at(self.pointer_at(payload + 8)!)!;
			return actor_identifier_param(name, secondary_name);
		default:
			return bytes::INVALID_DATA~;
	}
}

<* `count` string pointers starting at `offset`. *>
fn NameList? FlowReader.name_list(&self, sz offset, sz count)
{
	NameList names;
	names.init(self.allocator, initial_capacity: count);
	for (sz index = 0; index < count; index++) names.push(self.string_at(self.pointer_at(offset + 8 * index)!)!);
	return names;
}

<* `count` actors of 0x38 bytes starting at `offset`. *>
fn ActorList? FlowReader.actors(&self, sz offset, sz count)
{
	ActorList actors;
	actors.init(self.allocator, initial_capacity: count);
	for (sz index = 0; index < count; index++)
	{
		sz at = offset + 0x38 * index;
		Actor actor;
		actor.name = self.string_at(self.pointer_at(at)!)!;
		actor.secondary_name = self.string_at(self.pointer_at(at + 8)!)!;
		actor.argument_name = self.string_at(self.pointer_at(at + 0x10)!)!;
		actor.actions = self.name_list(self.pointer_at(at + 0x18)!, bytes::u16_at(self.data, at + 0x30)!)!;
		actor.queries = self.name_list(self.pointer_at(at + 0x20)!, bytes::u16_at(self.data, at + 0x32)!)!;
		actor.params = self.container_at(self.pointer_at(at + 0x28)!)!;
		actor.entry_point = bytes::u16_at(self.data, at + 0x34)!;
		actor.cut_number = bytes::u8_at(self.data, at + 0x36)!;
		actors.push(actor);
	}
	return actors;
}

<* `count` switch cases of 8 bytes (u32 value, u16 event) starting at `offset`. *>
fn CaseList? FlowReader.cases(&self, sz offset, sz count)
{
	CaseList cases;
	cases.init(self.allocator, initial_capacity: count);
	for (sz index = 0; index < count; index++)
	{
		uint value = bytes::u32_at(self.data, offset + 8 * index)!;
		ushort event_index = bytes::u16_at(self.data, offset + 8 * index + 4)!;
		cases.push({ value, event_index });
	}
	return cases;
}

<* The event of 0x30 bytes at `offset`. *>
fn Event? FlowReader.event_at(&self, sz offset)
{
	Event event;
	event.name = self.string_at(self.pointer_at(offset)!)!;
	char event_type = bytes::u8_at(self.data, offset + 8)!;
	// the three u16 fields mean different things per type: next / case count / fork count, actor / join, action / query
	ushort field_a = bytes::u16_at(self.data, offset + 0xA)!;
	ushort field_b = bytes::u16_at(self.data, offset + 0xC)!;
	ushort field_c = bytes::u16_at(self.data, offset + 0xE)!;
	// all four pointers are read (and checked) whatever the type, as Zig does
	sz pointer_10 = self.pointer_at(offset + 0x10)!;
	sz pointer_18 = self.pointer_at(offset + 0x18)!;
	sz pointer_20 = self.pointer_at(offset + 0x20)!;
	sz pointer_28 = self.pointer_at(offset + 0x28)!;
	switch (event_type)
	{
		case EVENT_TYPE_ACTION:
			event.kind = ACTION;
			event.action = { .actor = field_b, .action = field_c, .next = field_a,
				.params = self.container_at(pointer_10)! };
		case EVENT_TYPE_SWITCH:
			event.kind = SWITCH;
			CaseList cases = self.cases(pointer_18, field_a)!;
			event.switch_event = { .actor = field_b, .query = field_c, .cases = cases,
				.params = self.container_at(pointer_10)! };
		case EVENT_TYPE_FORK:
			event.kind = FORK;
			EventIndexList forks;
			forks.init(self.allocator, initial_capacity: field_a);
			for (sz index = 0; index < field_a; index++) forks.push(bytes::u16_at(self.data, pointer_10 + 2 * index)!);
			event.fork = { .join = field_b, .forks = forks };
		case EVENT_TYPE_JOIN:
			event.kind = JOIN;
			event.join = { .next = field_a };
		case EVENT_TYPE_SUB_FLOW:
			event.kind = SUB_FLOW;
			String flowchart_name = self.string_at(pointer_18)!;
			String entry_point_name = self.string_at(pointer_20)!;
			event.sub_flow = { .flowchart = flowchart_name, .entry_point = entry_point_name, .next = field_a,
				.params = self.container_at(pointer_10)! };
		case EVENT_TYPE_SUB_FLOW_SWITCH:
			event.kind = SUB_FLOW_SWITCH;
			String flowchart_name = self.string_at(pointer_20)!;
			String entry_point_name = self.string_at(pointer_28)!;
			CaseList cases = self.cases(pointer_18, field_a)!;
			event.sub_flow_switch = { .flowchart = flowchart_name, .entry_point = entry_point_name, .cases = cases,
				.params = self.container_at(pointer_10)! };
		case EVENT_TYPE_RETURN:
			event.kind = RETURN;
			event.return_event = { .value = (uint)field_b | ((uint)field_c << 16) };
		default:
			return bytes::INVALID_DATA~;
	}
	return event;
}

<* `count` entry points of 0x20 bytes at `offset`, named by the dictionary at `dictionary_offset`. *>
fn EntryPointList? FlowReader.entry_points(&self, sz dictionary_offset, sz offset, sz count)
{
	String[] names;
	if (count > 0) names = self.dictionary_names(dictionary_offset)!;
	if (names.len != count) return bytes::INVALID_DATA~;
	EntryPointList entry_points;
	entry_points.init(self.allocator, initial_capacity: count);
	foreach (index, name : names)
	{
		sz at = offset + 0x20 * index;
		sz sub_flow_events_at = self.pointer_at(at)!;
		sz variable_dictionary_at = self.pointer_at(at + 8)!;
		sz variables_at = self.pointer_at(at + 0x10)!;
		ushort sub_flow_event_count = bytes::u16_at(self.data, at + 0x18)!;
		ushort variable_count = bytes::u16_at(self.data, at + 0x1A)!;
		ushort main_event = bytes::u16_at(self.data, at + 0x1C)!;
		EntryPoint entry = { .name = name, .main_event = main_event };
		entry.sub_flow_events.init(self.allocator, initial_capacity: sub_flow_event_count);
		entry.variables.init(self.allocator, initial_capacity: 0);
		for (sz sub_index = 0; sub_index < sub_flow_event_count; sub_index++)
		{
			entry.sub_flow_events.push(bytes::u16_at(self.data, sub_flow_events_at + 2 * sub_index)!);
		}
		if (variable_count > 0)
		{
			// the dictionary's own count decides how many variables are read (as in Zig)
			String[] variable_names = self.dictionary_names(variable_dictionary_at)!;
			foreach (variable_index, variable_name : variable_names)
			{
				sz variable_at = variables_at + 0x10 * variable_index;
				ulong stored = bytes::u64_at(self.data, variable_at)!;
				ushort value_count = bytes::u16_at(self.data, variable_at + 8)!;
				ushort value_type = bytes::u16_at(self.data, variable_at + 10)!;
				if (value_count != 1) return bytes::INVALID_DATA~;
				VariableValue value;
				switch (value_type)
				{
					case ITEM_INT: value = { .kind = INT, .integer = (long)stored };
					case ITEM_BOOL: value = { .kind = BOOL, .boolean = stored != 0 };
					case ITEM_FLOAT: value = { .kind = FLOAT, .decimal = bitcast((uint)stored, float) };
					default: return bytes::INVALID_DATA~;
				}
				entry.variables.push({ variable_name, value });
			}
		}
		entry_points.push(entry);
	}
	return entry_points;
}

fn Flowchart*? FlowReader.flowchart_at(&self, sz offset)
{
	if (!self.has_magic_at(offset, "EVFL")!) return bytes::INVALID_DATA~;
	ushort actor_count = bytes::u16_at(self.data, offset + 0x10)!;
	ushort event_count = bytes::u16_at(self.data, offset + 0x16)!;
	ushort entry_point_count = bytes::u16_at(self.data, offset + 0x18)!;
	Flowchart* flowchart = alloc::new(self.allocator, Flowchart);
	flowchart.name = self.string_at(self.pointer_at(offset + 0x20)!)!;
	flowchart.actors = self.actors(self.pointer_at(offset + 0x28)!, actor_count)!;
	sz events_at = self.pointer_at(offset + 0x30)!;
	flowchart.events.init(self.allocator, initial_capacity: event_count);
	for (sz index = 0; index < event_count; index++) flowchart.events.push(self.event_at(events_at + 0x30 * index)!);
	sz entry_point_dictionary_at = self.pointer_at(offset + 0x38)!;
	sz entry_points_at = self.pointer_at(offset + 0x40)!;
	flowchart.entry_points = self.entry_points(entry_point_dictionary_at, entry_points_at, entry_point_count)!;
	return flowchart;
}

fn Timeline*? FlowReader.timeline_at(&self, sz offset)
{
	if (!self.has_magic_at(offset, "TLIN")!) return bytes::INVALID_DATA~;
	ushort actor_count = bytes::u16_at(self.data, offset + 0x14)!;
	ushort clip_count = bytes::u16_at(self.data, offset + 0x18)!;
	ushort oneshot_count = bytes::u16_at(self.data, offset + 0x1A)!;
	ushort subtimeline_count = bytes::u16_at(self.data, offset + 0x1C)!;
	ushort cut_count = bytes::u16_at(self.data, offset + 0x1E)!;
	if (oneshot_count != 0) return bytes::INVALID_DATA~; // the game's timelines have no oneshots
	Timeline* timeline = alloc::new(self.allocator, Timeline);
	timeline.name = self.string_at(self.pointer_at(offset + 0x20)!)!;
	timeline.duration = bytes::f32_at(self.data, offset + 0x10)!;
	timeline.actors = self.actors(self.pointer_at(offset + 0x28)!, actor_count)!;
	timeline.clips.init(self.allocator, initial_capacity: 0);
	timeline.triggers.init(self.allocator, initial_capacity: 0);
	timeline.cuts.init(self.allocator, initial_capacity: 0);

	sz clips_at = self.pointer_at(offset + 0x30)!;
	for (sz index = 0; index < clip_count; index++)
	{
		sz at = clips_at + 0x18 * index;
		Clip clip;
		clip.start = bytes::f32_at(self.data, at)!;
		clip.duration = bytes::f32_at(self.data, at + 4)!;
		clip.actor = bytes::u16_at(self.data, at + 8)!;
		clip.action = bytes::u16_at(self.data, at + 0xA)!;
		clip.unknown = bytes::u8_at(self.data, at + 0xC)!;
		clip.params = self.container_at(self.pointer_at(at + 0x10)!)!;
		timeline.clips.push(clip);
	}
	// two triggers (enter and leave) per clip
	sz triggers_at = self.pointer_at(offset + 0x40)!;
	for (sz index = 0; index < 2 * (sz)clip_count; index++)
	{
		ushort clip_index = bytes::u16_at(self.data, triggers_at + 4 * index)!;
		char trigger_type = bytes::u8_at(self.data, triggers_at + 4 * index + 2)!;
		timeline.triggers.push({ clip_index, trigger_type });
	}
	timeline.subtimelines = self.name_list(self.pointer_at(offset + 0x48)!, subtimeline_count)!;
	sz cuts_at = self.pointer_at(offset + 0x50)!;
	for (sz index = 0; index < cut_count; index++)
	{
		sz at = cuts_at + 0x18 * index;
		Cut cut;
		cut.start = bytes::f32_at(self.data, at)!;
		cut.unknown = bytes::u32_at(self.data, at + 4)!;
		cut.name = self.string_at(self.pointer_at(at + 8)!)!;
		cut.params = self.container_at(self.pointer_at(at + 0x10)!)!;
		timeline.cuts.push(cut);
	}
	timeline.params = self.container_at(self.pointer_at(offset + 0x58)!)!;
	return timeline;
}

<*
 Parses a decompressed .bfevfl. Strings point into `data`, which must outlive the document; everything else is
 allocated with `allocator` (use an arena or `tmem`).

 @return? bytes::INVALID_DATA
*>
fn Document? read(Allocator allocator, char[] data)
{
	if (data.len < 0x48) return bytes::INVALID_DATA~;
	if ((String)data[0:8] != (String)FILE_MAGIC[..]) return bytes::INVALID_DATA~;
	if ((String)data[8:4] != (String)FILE_VERSION[..]) return bytes::INVALID_DATA~;
	ushort byte_order_mark = bytes::u16_at(data, 0xC)!;
	if (byte_order_mark != 0xFEFF || data[0xE] != ALIGNMENT_SHIFT) return bytes::INVALID_DATA~;
	uint file_size = bytes::u32_at(data, 0x1C)!;
	if (file_size != data.len) return bytes::INVALID_DATA~;
	ushort flowchart_count = bytes::u16_at(data, 0x20)!;
	ushort timeline_count = bytes::u16_at(data, 0x22)!;
	// Compared without wrapping (Zig's u16 sum traps in Debug on 0xFFFF + 2 and wraps in ReleaseFast; here such a
	// file is simply INVALID_DATA).
	if ((int)flowchart_count + (int)timeline_count != 1) return bytes::INVALID_DATA~;

	FlowReader reader = { .data = data, .allocator = allocator };
	uint name_at = bytes::u32_at(data, 0x10)!;
	if (name_at < 2) return bytes::INVALID_DATA~;
	Document document = { .name = reader.string_at((sz)name_at - 2)! };
	if (flowchart_count != 0)
	{
		document.flowchart = reader.flowchart_at(reader.pointer_at(reader.pointer_at(0x28)!)!)!;
	}
	else
	{
		document.timeline = reader.timeline_at(reader.pointer_at(reader.pointer_at(0x38)!)!)!;
	}
	return document;
}

// ------------------------------------------------------------------------------------------------------- writing

<* Bit `index` of a name as the dictionaries count them: from the lowest bit of the last byte. *>
fn char bit_of(String key, sz index) @private
{
	sz byte_from_end = index >> 3;
	if (byte_from_end >= key.len) return 0;
	return (key[key.len - 1 - byte_from_end] >> (index & 7)) & 1;
}

struct DictionaryEntry
{
	uint bit;
	ushort left;
	ushort right;
}

<*
 The radix-tree entries (bit index, child for 0, child for 1) of a dictionary of `names`, root first, allocated with
 `allocator`. Each name is inserted in order as in a PATRICIA tree: it hangs below the last node that tests a lower
 bit than the first bit in which it differs from the name its search ends at. The root tests no bit (0xFFFFFFFF).

 @return? bytes::INVALID_DATA : "the same name twice"
*>
fn DictionaryEntry[]? dictionary_entries(Allocator allocator, String[] names)
{
	sz node_count = names.len + 1;
	String[] keys = alloc::new_array(allocator, String, node_count);
	defer alloc::free(allocator, keys);
	long[] bits = alloc::new_array(allocator, long, node_count);
	defer alloc::free(allocator, bits);
	ushort[2][] children = alloc::new_array(allocator, ushort[2], node_count);
	defer alloc::free(allocator, children);
	keys[0] = "";
	bits[0] = -1;
	children[0] = { 0, 0 };

	for (sz index = 1; index < node_count; index++)
	{
		String key = names[index - 1];
		// search for the name this one ends at
		sz previous = 0;
		sz current = children[0][0];
		while (bits[previous] < bits[current])
		{
			previous = current;
			current = children[current][bit_of(key, (sz)bits[current])];
		}
		String other = keys[current];
		sz bit_limit = 8 * max(key.len, other.len);
		sz first_differing_bit = 0;
		bool found_difference = false;
		for (sz bit_index = 0; bit_index < bit_limit; bit_index++)
		{
			if (bit_of(key, bit_index) != bit_of(other, bit_index))
			{
				first_differing_bit = bit_index;
				found_difference = true;
				break;
			}
		}
		if (!found_difference) return bytes::INVALID_DATA~; // the same name twice
		// search again, stopping above the first node that tests that bit or a later one
		previous = 0;
		current = children[0][0];
		while (bits[previous] < bits[current] && bits[current] < (long)first_differing_bit)
		{
			previous = current;
			current = children[current][bit_of(key, (sz)bits[current])];
		}
		char side = bit_of(key, first_differing_bit);
		keys[index] = key;
		bits[index] = (long)first_differing_bit;
		children[index] = side == 1 ? (ushort[2]){ (ushort)current, (ushort)index } : (ushort[2]){ (ushort)index, (ushort)current };
		sz slot = previous != 0 ? bit_of(key, (sz)bits[previous]) : 0;
		children[previous][slot] = (ushort)index;
	}

	DictionaryEntry[] entries = alloc::new_array(allocator, DictionaryEntry, node_count);
	foreach (index, &entry : entries)
	{
		*entry = { .bit = (uint)bits[index], .left = children[index][0], .right = children[index][1] };
	}
	return entries;
}

<* A string the pool will hold, with the pointer fields that point at it (filled in when the pool is written). *>
struct PooledString @private
{
	String text;
	List{sz} fields;
	<* The string's offset once the pool is written. *>
	sz position;
	<* The pool's sort key: the bits of `text` read from the lowest bit of its last byte (Zig: bitKey). *>
	char[] sort_key;
}

fn char[] pool_sort_key(Allocator allocator, String text) @private
{
	char[] key = alloc::new_array(allocator, char, text.len);
	foreach (index, byte : text) key[text.len - 1 - index] = reverse_bits(byte);
	return key;
}

<* The byte with its bit order reversed (Zig: @bitReverse). *>
fn char reverse_bits(char byte) @private
{
	char reversed = 0;
	for (int bit = 0; bit < 8; bit++) reversed |= ((byte >> bit) & 1) << (7 - bit);
	return reversed;
}

<* Byte-wise order of two sort keys, a shorter prefix first (Zig: std.mem.order). *>
fn int compare_pool_keys(PooledString* first, PooledString* second) @private
{
	char[] first_key = first.sort_key;
	char[] second_key = second.sort_key;
	sz shared_length = min(first_key.len, second_key.len);
	for (sz index = 0; index < shared_length; index++)
	{
		if (first_key[index] != second_key[index]) return first_key[index] < second_key[index] ? -1 : 1;
	}
	if (first_key.len == second_key.len) return 0;
	return first_key.len < second_key.len ? -1 : 1;
}

fn int compare_offsets(sz first, sz second) @private
{
	if (first == second) return 0;
	return first < second ? -1 : 1;
}

<* Builds one file. `scratch` holds everything but the output (an arena dropped after the write). *>
struct FlowWriter @private
{
	Allocator scratch;
	bytes::Buffer output;
	<* Every pointer field, for the relocation table. *>
	List{sz} relocations;
	<* Every string written so far, in the order first seen, and where each is in that list. *>
	List{PooledString} pooled_strings;
	HashMap{String, sz} pooled_string_index;
}

fn sz FlowWriter.position(&self) => self.output.len();

fn void FlowWriter.put8(&self, sz offset, char value)
{
	self.output.bytes()[offset] = value;
}

fn void FlowWriter.put16(&self, sz offset, ushort value)
{
	self.output.put_u16(offset, value);
}

fn void FlowWriter.put32(&self, sz offset, uint value)
{
	self.output.put_u32(offset, value);
}

fn void FlowWriter.put_magic(&self, sz offset, String magic)
{
	self.output.bytes()[offset:magic.len] = ((char[])magic)[..];
}

<* A pointer field, listed for relocation (null or not, as the game's files do for array fields). *>
fn void FlowWriter.pointer(&self, sz field, sz target)
{
	self.output.put_u64(field, (ulong)target);
	self.relocations.push(field);
}

<* An optional object's pointer: relocated only when it is set. *>
fn void FlowWriter.optional_pointer(&self, sz field, sz target)
{
	if (target != 0) self.pointer(field, target);
}

<* The pool entry for `text`, added when it is new. *>
fn PooledString* FlowWriter.pooled(&self, String text)
{
	if (try sz existing = self.pooled_string_index.get(text)) return self.pooled_strings.get_ref(existing);
	self.pooled_string_index.set(text, self.pooled_strings.len());
	PooledString added = { .text = text };
	added.fields.init(self.scratch, initial_capacity: 0);
	self.pooled_strings.push(added);
	return self.pooled_strings.get_ref(self.pooled_strings.len() - 1);
}

<* A pointer to `text` in the string pool, filled in when the pool is written. *>
fn void FlowWriter.string(&self, sz field, String text)
{
	self.pooled(text).fields.push(field);
	self.relocations.push(field);
}

<* A pascal string (u16 length, bytes, zero) written here; returns its offset. *>
fn sz? FlowWriter.inline_string(&self, String text)
{
	if (text.len > 0xFFFF) return bytes::INVALID_DATA~;
	sz offset = self.position();
	self.output.append_u16((ushort)text.len);
	self.output.append(text);
	self.output.append_byte(0);
	return offset;
}

fn void FlowWriter.item_header(&self, sz offset, char item_type, ushort count)
{
	self.put8(offset, item_type);
	self.put8(offset + 1, 0);
	self.put16(offset + 2, count);
	self.put32(offset + 4, 0);
}

fn sz? FlowWriter.dictionary(&self, String[] names)
{
	self.output.align_to(8);
	sz offset = self.output.reserve(0x18 + 0x10 * names.len);
	self.put_magic(offset, "DIC ");
	self.put32(offset + 4, (uint)names.len);
	DictionaryEntry[] entries = dictionary_entries(self.scratch, names)!;
	defer alloc::free(self.scratch, entries);
	foreach (index, entry : entries)
	{
		sz at = offset + 8 + 0x10 * index;
		self.put32(at, entry.bit);
		self.put16(at + 4, entry.left);
		self.put16(at + 6, entry.right);
		self.string(at + 8, index == 0 ? "" : names[index - 1]);
	}
	return offset;
}

fn sz? FlowWriter.item(&self, Param value)
{
	self.output.align_to(8);
	sz offset = self.position();
	switch (value.kind)
	{
		case CONTAINER:
			ItemList* items = &value.container.items;
			sz item_count = items.len();
			self.output.reserve(0x10 + 8 * item_count);
			self.item_header(offset, ITEM_CONTAINER, (ushort)item_count);
			String[] names = alloc::new_array(self.scratch, String, item_count);
			defer alloc::free(self.scratch, names);
			foreach (index, item : *items) names[index] = item.name;
			self.pointer(offset + 8, self.dictionary(names)!);
			foreach (index, item : *items) self.pointer(offset + 0x10 + 8 * index, self.item(item.value)!);
		case ARGUMENT:
		case STRING:
			self.output.reserve(0x18);
			self.item_header(offset, value.kind == ARGUMENT ? ITEM_ARGUMENT : ITEM_STRING, 1);
			self.pointer(offset + 0x10, self.inline_string(value.as_string()!!)!);
		case ACTOR_IDENTIFIER:
			self.output.reserve(0x20);
			self.item_header(offset, ITEM_ACTOR_IDENTIFIER, 2);
			self.pointer(offset + 0x10, self.inline_string(value.actor_identifier.name)!);
			self.output.align_to(2);
			self.pointer(offset + 0x18, self.inline_string(value.actor_identifier.secondary_name)!);
		case FLOAT_ARRAY:
			self.output.reserve(0x10);
			self.item_header(offset, ITEM_FLOAT_ARRAY, (ushort)value.float_array.len);
			foreach (element : value.float_array) self.output.append_u32(bitcast(element, uint));
		case BOOL:
			self.output.reserve(0x18);
			self.item_header(offset, ITEM_BOOL, 1);
			self.put32(offset + 0x10, value.boolean ? STORED_BOOL_TRUE : 0);
		case INT:
			self.output.reserve(0x18);
			self.item_header(offset, ITEM_INT, 1);
			self.put32(offset + 0x10, (uint)value.integer);
		case FLOAT:
			self.output.reserve(0x18);
			self.item_header(offset, ITEM_FLOAT, 1);
			self.put32(offset + 0x10, bitcast(value.decimal, uint));
	}
	self.output.align_to(8);
	return offset;
}

<* Writes `params` (when set) and points `field` at it. *>
fn void? FlowWriter.container(&self, sz field, Container* params)
{
	if (params) self.pointer(field, self.item(container_param(params))!);
}

fn void FlowWriter.u16_array(&self, sz field, ushort[] values)
{
	self.output.align_to(8);
	sz offset = values.len > 0 ? self.position() : 0;
	foreach (value : values) self.output.append_u16(value);
	self.pointer(field, offset);
}

fn void FlowWriter.case_array(&self, sz field, Case[] cases)
{
	self.output.align_to(8);
	sz offset = cases.len > 0 ? self.position() : 0;
	foreach (switch_case : cases)
	{
		self.output.append_u32(switch_case.value);
		self.output.append_u16(switch_case.event);
		self.output.append_u16(0);
	}
	self.pointer(field, offset);
}

fn void FlowWriter.string_array(&self, sz field, String[] strings)
{
	self.output.align_to(8);
	sz offset = strings.len > 0 ? self.output.reserve(8 * strings.len) : 0;
	foreach (index, text : strings) self.string(offset + 8 * index, text);
	self.pointer(field, offset);
}

fn sz FlowWriter.actor_headers(&self, sz count)
{
	return count > 0 ? self.output.reserve(0x38 * count) : 0;
}

fn void FlowWriter.actor_fields(&self, sz at, Actor* actor)
{
	self.put16(at + 0x30, (ushort)actor.actions.len());
	self.put16(at + 0x32, (ushort)actor.queries.len());
	self.put16(at + 0x34, actor.entry_point);
	self.put8(at + 0x36, actor.cut_number);
	self.put8(at + 0x37, 0);
	self.string(at, actor.name);
	self.string(at + 8, actor.secondary_name);
	self.string(at + 0x10, actor.argument_name);
}

<* Each actor's fields, then its parameters and action and query name arrays. *>
fn void? FlowWriter.actor_data(&self, sz offset, Actor[] actors)
{
	foreach (index, &actor : actors)
	{
		sz at = offset + 0x38 * index;
		self.actor_fields(at, actor);
		self.container(at + 0x28, actor.params)!;
		self.string_array(at + 0x18, actor.actions.array_view());
		self.string_array(at + 0x20, actor.queries.array_view());
	}
}

fn void FlowWriter.event_header(&self, sz offset, char event_type, ushort field_a, ushort field_b, ushort field_c)
{
	self.put8(offset + 8, event_type);
	self.put8(offset + 9, 0);
	self.put16(offset + 0xA, field_a);
	self.put16(offset + 0xC, field_b);
	self.put16(offset + 0xE, field_c);
}

fn void? FlowWriter.event(&self, sz offset, Event* event)
{
	self.string(offset, event.name);
	switch (event.kind)
	{
		case ACTION:
			ActionEvent* action = &event.action;
			self.event_header(offset, EVENT_TYPE_ACTION, action.next, action.actor, action.action);
			self.container(offset + 0x10, action.params)!;
		case SWITCH:
			SwitchEvent* query = &event.switch_event;
			self.event_header(offset, EVENT_TYPE_SWITCH, (ushort)query.cases.len(), query.actor, query.query);
			self.case_array(offset + 0x18, query.cases.array_view());
			self.container(offset + 0x10, query.params)!;
		case FORK:
			ForkEvent* fork = &event.fork;
			self.event_header(offset, EVENT_TYPE_FORK, (ushort)fork.forks.len(), fork.join, 0);
			self.u16_array(offset + 0x10, fork.forks.array_view());
		case JOIN:
			self.event_header(offset, EVENT_TYPE_JOIN, event.join.next, 0, 0);
		case SUB_FLOW:
			SubFlowEvent* sub_flow = &event.sub_flow;
			self.event_header(offset, EVENT_TYPE_SUB_FLOW, sub_flow.next, 0, 0);
			self.container(offset + 0x10, sub_flow.params)!;
			self.string(offset + 0x18, sub_flow.flowchart);
			self.string(offset + 0x20, sub_flow.entry_point);
		case SUB_FLOW_SWITCH:
			SubFlowSwitchEvent* sub_flow_switch = &event.sub_flow_switch;
			self.event_header(offset, EVENT_TYPE_SUB_FLOW_SWITCH, (ushort)sub_flow_switch.cases.len(), 0, 0);
			self.case_array(offset + 0x18, sub_flow_switch.cases.array_view());
			self.container(offset + 0x10, sub_flow_switch.params)!;
			self.string(offset + 0x20, sub_flow_switch.flowchart);
			self.string(offset + 0x28, sub_flow_switch.entry_point);
		case RETURN:
			self.put8(offset + 8, EVENT_TYPE_RETURN);
			self.put8(offset + 9, 0);
			self.put16(offset + 0xA, 0);
			self.put32(offset + 0xC, event.return_event.value);
	}
}

<* The sub-flow event indices, then the variables' dictionary (zeros when there are none) and values. *>
fn void? FlowWriter.entry_point_data(&self, sz offset, EntryPoint* entry)
{
	self.u16_array(offset, entry.sub_flow_events.array_view());
	self.output.align_to(8);
	sz variable_count = entry.variables.len();
	if (variable_count > 0)
	{
		String[] names = alloc::new_array(self.scratch, String, variable_count);
		defer alloc::free(self.scratch, names);
		foreach (index, variable : entry.variables) names[index] = variable.name;
		self.pointer(offset + 8, self.dictionary(names)!);
		sz values_at = self.output.reserve(0x10 * variable_count);
		foreach (index, variable : entry.variables)
		{
			sz at = values_at + 0x10 * index;
			ulong stored;
			ushort value_type;
			switch (variable.value.kind)
			{
				case INT:
					stored = (ulong)variable.value.integer;
					value_type = ITEM_INT;
				case BOOL:
					stored = variable.value.boolean ? 1 : 0;
					value_type = ITEM_BOOL;
				case FLOAT:
					stored = (ulong)bitcast(variable.value.decimal, uint);
					value_type = ITEM_FLOAT;
			}
			self.output.put_u64(at, stored);
			self.put16(at + 8, 1);
			self.put16(at + 10, value_type);
			self.put32(at + 12, 0);
		}
		self.pointer(offset + 0x10, values_at);
	}
	else
	{
		self.output.reserve(0x18);
		self.pointer(offset + 0x10, 0);
	}
}

<* The total action and query counts of `actors` (truncated to 16 bits, as Zig's ReleaseFast @intCast). *>
fn ushort[2] action_counts(Actor[] actors) @private
{
	sz actions = 0;
	sz queries = 0;
	foreach (actor : actors)
	{
		actions += actor.actions.len();
		queries += actor.queries.len();
	}
	return { (ushort)actions, (ushort)queries };
}

fn sz? FlowWriter.flowchart(&self, Flowchart* flowchart)
{
	sz offset = self.output.reserve(0x48);
	self.put_magic(offset, "EVFL");
	ushort[2] counts = action_counts(flowchart.actors.array_view());
	sz entry_point_count = flowchart.entry_points.len();
	self.put16(offset + 0x10, (ushort)flowchart.actors.len());
	self.put16(offset + 0x12, counts[0]);
	self.put16(offset + 0x14, counts[1]);
	self.put16(offset + 0x16, (ushort)flowchart.events.len());
	self.put16(offset + 0x18, (ushort)entry_point_count);
	self.string(offset + 0x20, flowchart.name);
	sz actors_at = self.actor_headers(flowchart.actors.len());
	self.pointer(offset + 0x28, actors_at);
	sz events_at = flowchart.events.len() > 0 ? self.output.reserve(0x30 * flowchart.events.len()) : 0;
	self.pointer(offset + 0x30, events_at);
	String[] entry_point_names = alloc::new_array(self.scratch, String, entry_point_count);
	defer alloc::free(self.scratch, entry_point_names);
	foreach (index, entry : flowchart.entry_points) entry_point_names[index] = entry.name;
	self.pointer(offset + 0x38, self.dictionary(entry_point_names)!);
	sz entry_points_at = entry_point_count > 0 ? self.output.reserve(0x20 * entry_point_count) : 0;
	self.pointer(offset + 0x40, entry_points_at);
	foreach (index, entry : flowchart.entry_points)
	{
		sz at = entry_points_at + 0x20 * index + 0x18;
		self.put16(at, (ushort)entry.sub_flow_events.len());
		self.put16(at + 2, (ushort)entry.variables.len());
		self.put16(at + 4, entry.main_event);
		self.put16(at + 6, 0);
	}
	foreach (index, &event : flowchart.events) self.event(events_at + 0x30 * index, event)!;
	self.actor_data(actors_at, flowchart.actors.array_view())!;
	foreach (index, &entry : flowchart.entry_points) self.entry_point_data(entry_points_at + 0x20 * index, entry)!;
	return offset;
}

<* Where one timeline actor's parameters and name arrays went (they are written before the timeline itself). *>
struct TimelineActorPlace @private
{
	sz params;
	sz actions;
	sz action_fields;
	sz queries;
	sz query_fields;
}

<* The actors' parameters and name arrays come first, then the timeline and its arrays. *>
fn sz? FlowWriter.timeline(&self, Timeline* timeline)
{
	sz actor_count = timeline.actors.len();
	TimelineActorPlace[] places = alloc::new_array(self.scratch, TimelineActorPlace, actor_count);
	defer alloc::free(self.scratch, places);
	foreach (index, &actor : timeline.actors)
	{
		self.output.align_to(8);
		sz params_at = actor.params ? self.item(container_param(actor.params))! : 0;
		self.output.align_to(8);
		sz actions_at = actor.actions.len() > 0 ? self.position() : 0;
		sz action_fields = self.output.reserve(8 * actor.actions.len());
		self.output.align_to(8);
		sz queries_at = actor.queries.len() > 0 ? self.position() : 0;
		sz query_fields = self.output.reserve(8 * actor.queries.len());
		places[index] = { params_at, actions_at, action_fields, queries_at, query_fields };
	}
	self.output.align_to(8);
	sz offset = self.output.reserve(0x60);
	self.put_magic(offset, "TLIN");
	self.put32(offset + 0x10, bitcast(timeline.duration, uint));
	self.put16(offset + 0x14, (ushort)actor_count);
	self.put16(offset + 0x16, action_counts(timeline.actors.array_view())[0]);
	self.put16(offset + 0x18, (ushort)timeline.clips.len());
	self.put16(offset + 0x1A, 0);
	self.put16(offset + 0x1C, (ushort)timeline.subtimelines.len());
	self.put16(offset + 0x1E, (ushort)timeline.cuts.len());
	self.string(offset + 0x20, timeline.name);
	sz actors_at = self.actor_headers(actor_count);
	self.pointer(offset + 0x28, actors_at);
	foreach (index, &actor : timeline.actors)
	{
		sz at = actors_at + 0x38 * index;
		TimelineActorPlace place = places[index];
		self.actor_fields(at, actor);
		foreach (name_index, name : actor.actions) self.string(place.action_fields + 8 * name_index, name);
		foreach (name_index, name : actor.queries) self.string(place.query_fields + 8 * name_index, name);
		self.pointer(at + 0x18, place.actions);
		self.pointer(at + 0x20, place.queries);
		self.optional_pointer(at + 0x28, place.params);
	}
	sz clips_at = timeline.clips.len() > 0 ? self.output.reserve(0x18 * timeline.clips.len()) : 0;
	self.pointer(offset + 0x30, clips_at);
	self.pointer(offset + 0x38, 0); // oneshots: none in the game's timelines
	self.string_array(offset + 0x48, timeline.subtimelines.array_view());
	if (timeline.triggers.len() != 2 * timeline.clips.len()) return bytes::INVALID_DATA~;
	self.output.align_to(8);
	sz triggers_at = timeline.triggers.len() > 0 ? self.position() : 0;
	foreach (trigger : timeline.triggers)
	{
		self.output.append_u16(trigger.clip);
		self.output.append_byte(trigger.trigger_type);
		self.output.append_byte(0);
	}
	self.pointer(offset + 0x40, triggers_at);
	self.output.align_to(8);
	sz cuts_at = timeline.cuts.len() > 0 ? self.output.reserve(0x18 * timeline.cuts.len()) : 0;
	self.pointer(offset + 0x50, cuts_at);
	foreach (index, clip : timeline.clips)
	{
		sz at = clips_at + 0x18 * index;
		self.put32(at, bitcast(clip.start, uint));
		self.put32(at + 4, bitcast(clip.duration, uint));
		self.put16(at + 8, clip.actor);
		self.put16(at + 0xA, clip.action);
		self.put8(at + 0xC, clip.unknown);
		self.container(at + 0x10, clip.params)!;
	}
	foreach (index, cut : timeline.cuts)
	{
		sz at = cuts_at + 0x18 * index;
		self.put32(at, bitcast(cut.start, uint));
		self.put32(at + 4, cut.unknown);
		self.string(at + 8, cut.name);
		self.container(at + 0x10, cut.params)!;
	}
	self.container(offset + 0x58, timeline.params)!;
	return offset;
}

<* Writes the pool and fills in every string pointer. Returns the pool's offset; each string's offset is left in
   its `position`. *>
fn sz? FlowWriter.string_pool(&self)
{
	self.output.align_to(8);
	sz offset = self.output.reserve(0x14);
	List{PooledString*} sorted;
	sorted.init(self.scratch, initial_capacity: self.pooled_strings.len());
	defer sorted.free();
	foreach (&pooled : self.pooled_strings)
	{
		if (pooled.text.len == 0) continue;
		pooled.sort_key = pool_sort_key(self.scratch, pooled.text);
		sorted.push(pooled);
	}
	// distinct strings have distinct keys, so stability doesn't matter
	sort::quicksort(sorted.array_view(), &compare_pool_keys);
	self.put_magic(offset, "STR ");
	self.put32(offset + 0x10, (uint)sorted.len());

	sz empty_string_at = self.inline_string("")!;
	self.output.align_to(2);
	foreach (pooled : sorted)
	{
		pooled.position = self.inline_string(pooled.text)!;
		self.output.align_to(2);
	}
	foreach (&pooled : self.pooled_strings)
	{
		if (pooled.text.len == 0) pooled.position = empty_string_at;
		foreach (field : pooled.fields) self.output.put_u64(field, (ulong)pooled.position);
	}
	return offset;
}

<* The relocation table: each pointer field as a base offset plus a bit mask of the next 32 eight-byte slots. *>
fn sz FlowWriter.relocation_table(&self, sz data_end)
{
	self.output.align_to(8);
	sz offset = self.position();
	sz[] sorted = self.relocations.to_array(self.scratch);
	defer alloc::free(self.scratch, sorted);
	sort::quicksort(sorted, &compare_offsets);
	List{sz} unique;
	unique.init(self.scratch, initial_capacity: sorted.len);
	defer unique.free();
	foreach (field : sorted)
	{
		if (unique.len() == 0 || unique[unique.len() - 1] != field) unique.push(field);
	}
	List{uint[2]} entries; // (base, mask)
	entries.init(self.scratch, initial_capacity: 0);
	defer entries.free();
	sz index = 0;
	while (index < unique.len())
	{
		sz base = unique[index];
		uint mask = 0;
		for (; index < unique.len() && unique[index] < base + 8 * 32; index++)
		{
			mask |= (uint)1 << (uint)((unique[index] - base) / 8);
		}
		entries.push({ (uint)base, mask });
	}
	self.output.append("RELT");
	self.output.append_u32((uint)offset);
	self.output.append_u32(1);
	self.output.append_u32(0);
	self.output.append_u64(0);
	self.output.append_u32(0);
	self.output.append_u32((uint)data_end);
	self.output.append_u32(0);
	self.output.append_u32((uint)entries.len());
	foreach (entry : entries)
	{
		self.output.append_u32(entry[0]);
		self.output.append_u32(entry[1]);
	}
	return offset;
}

fn char[]? FlowWriter.write_document(&self, Document* document)
{
	self.output.reserve(0x48);
	self.output.bytes()[0:8] = FILE_MAGIC[..];
	self.output.bytes()[8:4] = FILE_VERSION[..];
	self.put16(0xC, 0xFEFF);
	self.put8(0xE, ALIGNMENT_SHIFT);
	self.put8(0xF, 0);
	self.put16(0x20, document.flowchart ? 1 : 0);
	self.put16(0x22, document.timeline ? 1 : 0);

	sz block = 0;
	if (document.flowchart)
	{
		sz flowcharts = self.output.reserve(8);
		self.pointer(0x28, flowcharts);
		self.pointer(0x30, self.dictionary({ document.flowchart.name })!);
		self.pointer(0x38, 0);
		self.pointer(0x40, self.dictionary({})!);
		block = self.flowchart(document.flowchart)!;
		self.pointer(flowcharts, block);
	}
	else if (document.timeline)
	{
		self.pointer(0x28, 0);
		self.pointer(0x30, self.dictionary({})!);
		sz timelines = self.output.reserve(8);
		self.pointer(0x38, timelines);
		self.pointer(0x40, self.dictionary({ document.timeline.name })!);
		block = self.timeline(document.timeline)!;
		self.pointer(timelines, block);
	}
	// the header points at the file name's characters (below), unrelocated
	self.pooled(document.name);

	sz pool_at = self.string_pool()!;
	sz data_end = self.position();
	self.put32(block + 4, (uint)(pool_at - block));
	sz relocation_at = self.relocation_table(data_end);
	if (block > 0xFFFF) return bytes::INVALID_DATA~;
	PooledString* file_name = self.pooled(document.name);
	self.put32(0x10, (uint)(file_name.position + 2));
	self.put16(0x14, 0);
	self.put16(0x16, (ushort)block);
	self.put32(0x18, (uint)relocation_at);
	self.put32(0x1C, (uint)self.position());
	return self.output.to_owned_slice();
}

<*
 The decompressed .bfevfl bytes of `document`, laid out as the game's files are. Allocated with `allocator` (free
 with `alloc::free(allocator, file)`).

 INVALID_DATA: not exactly one of flowchart and timeline, a duplicate name in a dictionary, a string over 0xFFFF
 bytes, triggers not two per clip, or the flowchart/timeline past offset 0xFFFF.

 @return? bytes::INVALID_DATA
*>
fn char[]? write(Allocator allocator, Document* document)
{
	if ((document.flowchart == null) == (document.timeline == null)) return bytes::INVALID_DATA~;
	// Zig: an ArenaAllocator over `allocator` for everything but the output
	DynamicArenaAllocator scratch_arena;
	scratch_arena.init(allocator, 64 * 1024);
	defer scratch_arena.free();
	Allocator scratch = &scratch_arena;

	FlowWriter writer = { .scratch = scratch };
	writer.output.init(allocator);
	defer writer.output.free();
	writer.relocations.init(scratch, initial_capacity: 0);
	writer.pooled_strings.init(scratch, initial_capacity: 0);
	writer.pooled_string_index.init(scratch);
	return writer.write_document(document);
}

<*
 Writes `document` and checks that the result reads back and writes the same bytes again (the Python version
 compared the read-back document with the changed one; a stable round trip checks the same thing). Allocated with
 `allocator`; on a mismatch returns INVALID_DATA.

 @return? bytes::INVALID_DATA
*>
fn char[]? write_checked(Allocator allocator, Document* document)
{
	char[] written = write(allocator, document)!;
	defer catch alloc::free(allocator, written);
	DynamicArenaAllocator check_arena;
	check_arena.init(allocator, 64 * 1024);
	defer check_arena.free();
	Document read_back = read(&check_arena, written)!;
	char[] written_again = write(&check_arena, &read_back)!;
	if ((String)written != (String)written_again) return bytes::INVALID_DATA~;
	return written;
}

// --------------------------------------------------------------------------------------------- building helpers

<* A new action event. Zig: makeAction. *>
fn Event make_action(String name, ushort[2] actor_action, ushort next, Container* params)
{
	return { .name = name, .kind = ACTION,
		.action = { .actor = actor_action[0], .action = actor_action[1], .next = next, .params = params } };
}

<* A new sub-flow call. Zig: makeSubFlow. *>
fn Event make_sub_flow(String name, String flowchart_name, String entry_point, ushort next, Container* params)
{
	return { .name = name, .kind = SUB_FLOW,
		.sub_flow = { .flowchart = flowchart_name, .entry_point = entry_point, .next = next, .params = params } };
}
