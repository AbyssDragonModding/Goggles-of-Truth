// AINB: adding new nodes to a game AI file, and pointing a command at another root node. New in 0.9.0, written in C3
// (the Zig reference only edits constants: ainb.c3). Used by Swimming Requires Bronze Scale (generator/bronze_scale)
// to put a check in front of Link's swim action.
//
// The layout, as the game's files (version 0x408) lay it out, each part starting where the one before ends:
//
//   header (0x74 bytes)          counts, and the absolute offset of each section below
//   commands (0x18 each)         name, GUID, root node
//   node entries (0x3C each)     type, index, flags, type name and its murmur3, body offset, query range, GUID
//   global parameters            (0x20)
//   node bodies                  per node: property ranges (6 types), input/output ranges (6 types), the counts and
//                                bases of its 10 plug kinds, then its plug offsets and plug records
//   attachments, their indices   (0x3C, 0x40)
//   properties                   (0x2C) 6 offsets, one per type, then each type's entries
//   inputs and outputs           (0x34) 12 offsets (inputs and outputs of each type), then the entries
//   multi links, transitions, ?  (0x38, 0x30, 0x50)
//   query list                   (0x4C) per node, the query nodes it evaluates (their place among query nodes)
//   expressions, modules, ...    (0x44, 0x5C, 0x68, 0x70, 0x48, 0x6C, 0x28)
//   string pool                  (0x24) the last section: names, texts, all as offsets into it
//
// Checked against all 5036 distinct AINB files in the game (0.9.0 research): that order holds in every file without
// attachments. Types: 0 int, 1 bool, 2 float, 3 string, 4 vec3, 5 user-defined (a pointer, with a class name).
//
// How nodes are added: each part grows at its own end (the new node entries after the last one, the new bodies after
// the last body, each new property or input/output entry at the end of its type's table, the new query list entries
// at the list's end, new strings at the end of the pool), and every absolute offset past the growth moves with it.
// Nothing an existing node refers to moves within its table, so the existing nodes are untouched. Files with parts
// whose inner offsets this code doesn't know (attachments, expressions, transitions, enum fixes) are refused untouched
// (bytes::INVALID_DATA): none of them is in the files patched. Multi links hold no offsets (a source node and output,
// and flags, 8 bytes each: Obj_Pot.root's MultiBool queries), so their section only moves.
//
// What the game writes, copied here (all found in the game's files, 0.9.0 research):
// - an input read from another node's output names it in a Generic plug (kind 0) of the reading node: 8 bytes
//   (node, input name) in a node of a game class (type 0), 16 bytes (the same and 8 zero bytes) in an element node
//   (selectors, sequences: type > 0); and the reading node lists that query node in the query list;
// - except a user-defined (pointer) input: there the node giving the output has the Generic plug, naming the
//   reading node and the output;
// - a child is a Child plug (kind 2): 8 bytes (node, name: "True"/"False" for a bool selector, "" otherwise);
// - an output's name has its top bit set when some input reads it;
// - a node without plugs has all its plug counts and bases zero; one with plugs, each kind's base is the plugs
//   before it.
module goggles::formats::ainb;
import goggles::core::bytes, goggles::core::hash;
import std::collections::list;

<* The parameter types, in the file's order. *>
enum ParamType : char
{
	INT,
	BOOL,
	FLOAT,
	STRING,
	VEC3,
	USER_DEFINED,
}

<* The plug kinds a new node may have. *>
const char PLUG_KIND_GENERIC = 0;
const char PLUG_KIND_CHILD = 2;

<* A node flag: the node is a query (the graph asks it for values; it doesn't run as a step). *>
const char NODE_FLAG_QUERY = 0x01;
<*
 A node flag: a command starts at this node. Every command's root node has it, in all of the game's AINB files (0.9.2
 research: 5878 roots, none without it); a command pointed at a node without it crashes the game as the actor is made
 (0.9.2 in-game test: FEAT092ALL5's dry bushes). set_command_root_node moves it.
*>
const char NODE_FLAG_ROOT = 0x04;
<* Where a node entry keeps its flags. *>
const sz NODE_ENTRY_FLAGS_OFFSET = 0x06;
<* The type of a node of a game class (named by its type name); higher types are the built-in elements. *>
const ushort NODE_TYPE_USER_DEFINED = 0;
const ushort NODE_TYPE_SIMULTANEOUS = 3;
const ushort NODE_TYPE_BOOL_SELECTOR = 7;

<* The flags of a constant input whose value is the node's default, and of one whose value isn't. *>
const uint CONSTANT_INPUT_AT_DEFAULT = 0x01800000;
const uint CONSTANT_INPUT_CHANGED = 0x00800000;
<* The top bit of an output's name offset: some input reads the output. *>
const uint OUTPUT_IS_READ = 0x80000000;

<* A property (a constant setting of the node). `text` is the value of a string one. *>
struct NewProperty
{
	ParamType type;
	String name;
	uint value;
	String text;
}

<*
 An input: a constant (`value`, or `text` for a string) or read from output `source_output` of node
 `source_node` (`linked`). A user-defined one has a class name.
*>
struct NewInput
{
	ParamType type;
	String name;
	String class_name;
	bool linked;
	ushort source_node;
	ushort source_output;
	uint flags;
	uint value;
	String text;
}

<* An output. A user-defined one has a class name. `read`: some input reads it. *>
struct NewOutput
{
	ParamType type;
	String name;
	String class_name;
	bool read;
}

<* A plug of kind PLUG_KIND_GENERIC or PLUG_KIND_CHILD: the node it names and its name. *>
struct NewPlug
{
	char kind;
	ushort target_node;
	String name;
}

<*
 A node to add. Nodes added together are numbered from the file's node count on, in order, so they can name each
 other. `type_name` only for a NODE_TYPE_USER_DEFINED node (an element node has the empty name). `queries`: the
 query nodes it evaluates (those its inputs read).
*>
struct NewNode
{
	ushort node_type;
	String type_name;
	char flags;
	NewProperty[] properties;
	NewInput[] inputs;
	NewOutput[] outputs;
	NewPlug[] plugs;
	ushort[] queries;
	char[16] guid;
}

// ------------------------------------------------------------------------------------------------- the layout

const sz HEADER_SIZE @local = 0x74;
const sz COMMAND_ENTRY_SIZE @local = 0x18;
const sz NODE_ENTRY_SIZE @local = 0x3C;
const sz NODE_BODY_HEADER_SIZE @local = 0xA4;
const sz BODY_IO_RANGES @local = 0x30;
const sz BODY_PLUG_INFO @local = 0x90;
const usz PLUG_KIND_COUNT @local = 10;
const usz IO_SLOT_COUNT @local = 12;
const usz PARAM_TYPE_COUNT @local = 6;
const sz QUERY_ENTRY_SIZE @local = 4;
const sz[6] PROPERTY_ENTRY_SIZES @local = { 12, 12, 12, 12, 20, 16 };
const sz[6] INPUT_ENTRY_SIZES @local = { 16, 16, 16, 16, 24, 20 };
const sz[6] OUTPUT_ENTRY_SIZES @local = { 4, 4, 4, 4, 4, 8 };

const sz FILE_VERSION_FIELD @local = 0x04;
const sz COMMAND_COUNT_FIELD @local = 0x0C;
const sz NODE_COUNT_FIELD @local = 0x10;
const sz QUERY_NODE_COUNT_FIELD @local = 0x14;
const sz ATTACHMENT_COUNT_FIELD @local = 0x18;
const sz GLOBALS_FIELD @local = 0x20;
const sz ENUM_FIXES_FIELD @local = 0x28;
const sz PROPERTIES_FIELD @local = 0x2C;
const sz TRANSITIONS_FIELD @local = 0x30;
const sz IO_FIELD @local = 0x34;
const sz MULTI_LINKS_FIELD @local = 0x38;
const sz ATTACHMENTS_FIELD @local = 0x3C;
const sz ATTACHMENT_INDICES_FIELD @local = 0x40;
const sz EXPRESSIONS_FIELD @local = 0x44;
const sz CHILD_REPLACEMENTS_FIELD @local = 0x48;
const sz QUERIES_FIELD @local = 0x4C;
const sz SECTION_0X50_FIELD @local = 0x50;
const sz SECTION_0X54_FIELD @local = 0x54;
const sz SECTION_0X58_FIELD @local = 0x58;
const sz MODULES_FIELD @local = 0x5C;
const sz SECTION_0X68_FIELD @local = 0x68;
const sz SECTION_0X6C_FIELD @local = 0x6C;
const sz SECTION_0X70_FIELD @local = 0x70;

const uint SUPPORTED_VERSION @local = 0x408;

<*
 The places of the file in order, for "what moves when a part grows": an offset moves when it points past the
 growth, or right at it and to a place after the part that grew (an empty table or section starts where the one
 before it ends).
*>
enum Place : int @local
{
	NODE_ENTRIES,
	GLOBALS,
	NODE_BODIES,
	ATTACHMENTS,
	ATTACHMENT_INDICES,
	PROPERTIES_INT, PROPERTIES_BOOL, PROPERTIES_FLOAT, PROPERTIES_STRING, PROPERTIES_VEC3, PROPERTIES_USER_DEFINED,
	INPUTS_INT, OUTPUTS_INT, INPUTS_BOOL, OUTPUTS_BOOL, INPUTS_FLOAT, OUTPUTS_FLOAT,
	INPUTS_STRING, OUTPUTS_STRING, INPUTS_VEC3, OUTPUTS_VEC3, INPUTS_USER_DEFINED, OUTPUTS_USER_DEFINED,
	MULTI_LINKS,
	TRANSITIONS,
	SECTION_0X50,
	QUERIES,
	EXPRESSIONS,
	MODULES,
	SECTION_0X68,
	SECTION_0X70,
	CHILD_REPLACEMENTS,
	SECTION_0X6C,
	ENUM_FIXES,
	STRING_POOL,
}

<* A header field holding a section's offset, and the place it starts. *>
struct SectionField @local
{
	sz field;
	Place place;
}

<* Every header field holding an absolute offset, in file order (0 = the section is absent). *>
const SectionField[*] SECTION_FIELDS @local = {
	{ GLOBALS_FIELD, GLOBALS },
	{ ATTACHMENTS_FIELD, ATTACHMENTS },
	{ ATTACHMENT_INDICES_FIELD, ATTACHMENT_INDICES },
	{ PROPERTIES_FIELD, PROPERTIES_INT },
	{ IO_FIELD, INPUTS_INT },
	{ MULTI_LINKS_FIELD, MULTI_LINKS },
	{ TRANSITIONS_FIELD, TRANSITIONS },
	{ SECTION_0X50_FIELD, SECTION_0X50 },
	{ QUERIES_FIELD, QUERIES },
	{ EXPRESSIONS_FIELD, EXPRESSIONS },
	{ MODULES_FIELD, MODULES },
	{ SECTION_0X68_FIELD, SECTION_0X68 },
	{ SECTION_0X70_FIELD, SECTION_0X70 },
	{ CHILD_REPLACEMENTS_FIELD, CHILD_REPLACEMENTS },
	{ SECTION_0X6C_FIELD, SECTION_0X6C },
	{ ENUM_FIXES_FIELD, ENUM_FIXES },
	{ STRING_POOL_OFFSET_FIELD, STRING_POOL },
};

// ------------------------------------------------------------------------------------------------- reading

<* How many nodes the file has. *>
fn uint? node_count(char[] data) => bytes::u32_at(data, NODE_COUNT_FIELD);

<* The file offset of node `index`'s entry. *>
fn sz? node_entry_offset(char[] data, usz index)
{
	uint command_count = bytes::u32_at(data, COMMAND_COUNT_FIELD)!;
	return HEADER_SIZE + (sz)command_count * COMMAND_ENTRY_SIZE + (sz)index * NODE_ENTRY_SIZE;
}

<* The string at pool offset `offset` (the top bits of a name offset are flags, masked off). *>
fn String? pool_string(char[] data, uint offset)
{
	sz pool = bytes::u32_at(data, STRING_POOL_OFFSET_FIELD)!;
	return (String)bytes::c_string_at(data, pool + (sz)(offset & 0x3FFFFFFF));
}

<* Node `index`'s type name ("" for an element node). *>
fn String? node_type_name(char[] data, usz index)
{
	sz entry = node_entry_offset(data, index)!;
	return pool_string(data, bytes::u32_at(data, entry + 0x08)!);
}

<* Node `index`'s type (NODE_TYPE_USER_DEFINED or an element's). *>
fn ushort? node_type(char[] data, usz index) => bytes::u16_at(data, node_entry_offset(data, index)!);

<* The file offset of command `name`'s entry, or NOT_FOUND. *>
fn sz? command_entry_offset(char[] data, String name)
{
	uint command_count = bytes::u32_at(data, COMMAND_COUNT_FIELD)!;
	for (usz command = 0; command < command_count; command++)
	{
		sz entry = HEADER_SIZE + (sz)command * COMMAND_ENTRY_SIZE;
		if (pool_string(data, bytes::u32_at(data, entry)!)! == name) return entry;
	}
	return NOT_FOUND~;
}

<* The root node of command `name`. *>
fn ushort? command_root_node(char[] data, String name) => bytes::u16_at(data, command_entry_offset(data, name)! + 0x14);

<*
 Makes command `name` start at node `root`, and moves NODE_FLAG_ROOT with it: the new root gets it, and the old one
 loses it unless another command still starts there.
*>
fn void? set_command_root_node(char[] data, String name, ushort root)
{
	sz entry = command_entry_offset(data, name)!;
	uint node_total = node_count(data)!;
	if (root >= node_total) return bytes::INVALID_DATA~;
	ushort old_root = bytes::u16_at(data, entry + 0x14)!;
	bytes::put_u16(data, entry + 0x14, root);
	if (old_root != root && old_root < node_total && !is_a_command_root(data, old_root)!)
	{
		data[node_entry_offset(data, old_root)! + NODE_ENTRY_FLAGS_OFFSET] &= (char)~NODE_FLAG_ROOT;
	}
	data[node_entry_offset(data, root)! + NODE_ENTRY_FLAGS_OFFSET] |= NODE_FLAG_ROOT;
}

<* Whether some command starts at node `node`. *>
fn bool? is_a_command_root(char[] data, ushort node) @local
{
	uint command_count = bytes::u32_at(data, COMMAND_COUNT_FIELD)!;
	for (usz command = 0; command < command_count; command++)
	{
		if (bytes::u16_at(data, HEADER_SIZE + (sz)command * COMMAND_ENTRY_SIZE + 0x14)! == node) return true;
	}
	return false;
}

<* A plug as the file has it: the node it names and its name. *>
struct Plug
{
	uint target_node;
	String name;
}

<* Node `index`'s plugs of kind `kind`, in order, allocated with `allocator`. *>
fn Plug[]? node_plugs(Allocator allocator, char[] data, usz index, char kind)
{
	if (kind >= PLUG_KIND_COUNT) return bytes::INVALID_DATA~;
	sz body = bytes::u32_at(data, node_entry_offset(data, index)! + 0x14)!;
	char count = bytes::u8_at(data, body + BODY_PLUG_INFO + 2 * (sz)kind)!;
	char base = bytes::u8_at(data, body + BODY_PLUG_INFO + 2 * (sz)kind + 1)!;
	Plug[] plugs = alloc::new_array(allocator, Plug, count);
	foreach (plug_index, &plug : plugs)
	{
		sz record = bytes::u32_at(data, body + NODE_BODY_HEADER_SIZE + 4 * ((sz)base + (sz)plug_index))!;
		plug.target_node = bytes::u32_at(data, record)!;
		plug.name = pool_string(data, bytes::u32_at(data, record + 4)!)!;
	}
	return plugs;
}

<*
 Points node `index`'s plug of kind `kind` named `name` at node `target` instead, in place (the plug keeps its name
 and its place). Refuses (bytes::INVALID_DATA) a missing node, a target past the last node, and a name the node has
 for none or several of its plugs of that kind.

 @return? bytes::INVALID_DATA
*>
fn void? set_plug_target(char[] data, usz index, char kind, String name, uint target)
{
	if (kind >= PLUG_KIND_COUNT || target >= node_count(data)!) return bytes::INVALID_DATA~;
	sz body = bytes::u32_at(data, node_entry_offset(data, index)! + 0x14)!;
	char count = bytes::u8_at(data, body + BODY_PLUG_INFO + 2 * (sz)kind)!;
	char base = bytes::u8_at(data, body + BODY_PLUG_INFO + 2 * (sz)kind + 1)!;
	sz found_record = -1;
	for (sz plug_index = 0; plug_index < count; plug_index++)
	{
		sz record = bytes::u32_at(data, body + NODE_BODY_HEADER_SIZE + 4 * ((sz)base + plug_index))!;
		if (pool_string(data, bytes::u32_at(data, record + 4)!)! != name) continue;
		if (found_record >= 0) return bytes::INVALID_DATA~;
		found_record = record;
	}
	if (found_record < 0) return bytes::INVALID_DATA~;
	bytes::put_u32(data, found_record, target);
}

<*
 Points node `index`'s plug number `place` (counted among its plugs of kind `kind`) at node `target` instead, in place:
 for plugs without a name of their own (a Simultaneous's children). Refuses (bytes::INVALID_DATA) a missing node or
 plug, and a target past the last node.

 @return? bytes::INVALID_DATA
*>
fn void? set_plug_target_at(char[] data, usz index, char kind, usz place, uint target)
{
	if (kind >= PLUG_KIND_COUNT || target >= node_count(data)!) return bytes::INVALID_DATA~;
	sz body = bytes::u32_at(data, node_entry_offset(data, index)! + 0x14)!;
	char count = bytes::u8_at(data, body + BODY_PLUG_INFO + 2 * (sz)kind)!;
	char base = bytes::u8_at(data, body + BODY_PLUG_INFO + 2 * (sz)kind + 1)!;
	if (place >= count) return bytes::INVALID_DATA~;
	sz record = bytes::u32_at(data, body + NODE_BODY_HEADER_SIZE + 4 * ((sz)base + (sz)place))!;
	bytes::put_u32(data, record, target);
}

<* The query nodes node `index` evaluates, as their places among the file's query nodes, allocated with `allocator`. *>
fn ushort[]? node_query_places(Allocator allocator, char[] data, usz index)
{
	sz entry = node_entry_offset(data, index)!;
	ushort base = bytes::u16_at(data, entry + 0x24)!;
	ushort count = bytes::u16_at(data, entry + 0x26)!;
	sz queries = bytes::u32_at(data, QUERIES_FIELD)!;
	ushort[] places = alloc::new_array(allocator, ushort, count);
	foreach (query_index, &place : places)
	{
		*place = bytes::u16_at(data, queries + ((sz)base + (sz)query_index) * QUERY_ENTRY_SIZE)!;
	}
	return places;
}

<* An input or output of a node, as the file has it. *>
struct Param
{
	String name;
	uint link;
	uint flags;
	uint value;
}

<*
 Node `index`'s inputs (`outputs` false) or outputs of type `type`, allocated with `allocator`. For an input,
 `link` is its source (node in the low half, output in the high one; 0xFFFF in the low half: a constant) and
 `value` its constant (a pool offset for a string). An output has only a name (its top bit, OUTPUT_IS_READ, is kept
 in `flags`).
*>
fn Param[]? node_params(Allocator allocator, char[] data, usz index, ParamType type, bool outputs)
{
	sz body = bytes::u32_at(data, node_entry_offset(data, index)! + 0x14)!;
	sz range = body + BODY_IO_RANGES + (sz)type.ordinal * 16 + (outputs ? 8 : 0);
	uint base = bytes::u32_at(data, range)!;
	uint count = bytes::u32_at(data, range + 4)!;
	usz slot = (usz)type.ordinal * 2 + (outputs ? (usz)1 : (usz)0);
	sz table = bytes::u32_at(data, (sz)bytes::u32_at(data, IO_FIELD)! + 4 * (sz)slot)!;
	sz entry_size = outputs ? OUTPUT_ENTRY_SIZES[type.ordinal] : INPUT_ENTRY_SIZES[type.ordinal];
	Param[] params = alloc::new_array(allocator, Param, count);
	foreach (param_index, &param : params)
	{
		sz at = table + ((sz)base + (sz)param_index) * entry_size;
		uint name = bytes::u32_at(data, at)!;
		param.name = pool_string(data, name)!;
		if (outputs)
		{
			param.flags = name & OUTPUT_IS_READ;
			continue;
		}
		// a user-defined input has its class name first
		sz link_at = type == USER_DEFINED ? at + 8 : at + 4;
		param.link = bytes::u32_at(data, link_at)!;
		param.flags = bytes::u32_at(data, link_at + 4)!;
		param.value = type == USER_DEFINED ? 0 : bytes::u32_at(data, link_at + 8)!;
	}
	return params;
}

<*
 Node `index`'s properties of type `type` (int, bool, float or string: `value` is the value, a pool offset for a
 string), allocated with `allocator`.
*>
fn Param[]? node_properties(Allocator allocator, char[] data, usz index, ParamType type)
{
	if (type == VEC3 || type == USER_DEFINED) return bytes::INVALID_DATA~;
	sz body = bytes::u32_at(data, node_entry_offset(data, index)! + 0x14)!;
	uint base = bytes::u32_at(data, body + 8 * (sz)type.ordinal)!;
	uint count = bytes::u32_at(data, body + 8 * (sz)type.ordinal + 4)!;
	sz table = bytes::u32_at(data, (sz)bytes::u32_at(data, PROPERTIES_FIELD)! + 4 * (sz)type.ordinal)!;
	Param[] properties = alloc::new_array(allocator, Param, count);
	foreach (property_index, &property : properties)
	{
		sz at = table + ((sz)base + (sz)property_index) * PROPERTY_ENTRY_SIZES[type.ordinal];
		property.name = pool_string(data, bytes::u32_at(data, at)!)!;
		property.flags = bytes::u32_at(data, at + 4)!;
		property.value = bytes::u32_at(data, at + 8)!;
	}
	return properties;
}

<* Whether append_nodes can grow `data` (the module comment says which files it refuses). *>
fn bool can_append_nodes(char[] data) => @ok(check_growable(data));

// ------------------------------------------------------------------------------------------------- writing

<* The file being grown: its bytes (re-made at each insertion, in `allocator`). *>
struct GrowingFile @local
{
	Allocator allocator;
	char[] data;
}

<* The place an offset in the IO table header points at. *>
fn Place io_place(usz slot) @local => Place::from_ordinal((int)Place.INPUTS_INT.ordinal + (int)slot);
fn Place property_place(usz type) @local => Place::from_ordinal((int)Place.PROPERTIES_INT.ordinal + (int)type);

<* Whether an offset `value` pointing at place `place` moves when `count` bytes go in at `at`, the end of `grown`. *>
fn bool moves(uint value, Place place, sz at, Place grown) @local
{
	if ((sz)value > at) return true;
	return (sz)value == at && place.ordinal > grown.ordinal;
}

<*
 Puts `count` zero bytes at `at`, the end of place `grown`, and moves every absolute offset past it: the header's,
 the node bodies', their plugs', and the property and input/output tables' headers.
*>
fn void? GrowingFile.grow(&self, sz at, sz count, Place grown)
{
	if (count == 0) return;
	char[] old_data = self.data;
	char[] new_data = alloc::new_array(self.allocator, char, (usz)(old_data.len + count));
	new_data[:at] = old_data[:at];
	new_data[at + count..] = old_data[at..];
	self.data = new_data;
	char[] data = self.data;

	foreach (section : SECTION_FIELDS)
	{
		uint value = bytes::u32_at(data, section.field)!;
		if (value != 0 && moves(value, section.place, at, grown)) bytes::put_u32(data, section.field, value + (uint)count);
	}
	uint total_nodes = node_count(data)!;
	for (usz node = 0; node < total_nodes; node++)
	{
		sz entry = node_entry_offset(data, node)!;
		uint body = bytes::u32_at(data, entry + 0x14)!;
		// a node entry made but not filled yet (no body: 0) has nothing to move
		if (body == 0) continue;
		if (moves(body, NODE_BODIES, at, grown))
		{
			body += (uint)count;
			bytes::put_u32(data, entry + 0x14, body);
		}
		usz plug_total = plug_count_of(data, body)!;
		for (usz plug = 0; plug < plug_total; plug++)
		{
			sz slot = (sz)body + NODE_BODY_HEADER_SIZE + 4 * (sz)plug;
			uint record = bytes::u32_at(data, slot)!;
			if (moves(record, NODE_BODIES, at, grown)) bytes::put_u32(data, slot, record + (uint)count);
		}
	}
	sz properties = bytes::u32_at(data, PROPERTIES_FIELD)!;
	for (usz type = 0; type < PARAM_TYPE_COUNT; type++)
	{
		uint value = bytes::u32_at(data, properties + 4 * (sz)type)!;
		if (moves(value, property_place(type), at, grown)) bytes::put_u32(data, properties + 4 * (sz)type, value + (uint)count);
	}
	sz io = bytes::u32_at(data, IO_FIELD)!;
	for (usz slot = 0; slot < IO_SLOT_COUNT; slot++)
	{
		uint value = bytes::u32_at(data, io + 4 * (sz)slot)!;
		if (moves(value, io_place(slot), at, grown)) bytes::put_u32(data, io + 4 * (sz)slot, value + (uint)count);
	}
}

<* How many plug offsets a node body lists (the 10 kinds' counts and bases index one table). *>
fn usz? plug_count_of(char[] data, sz body) @local
{
	usz end = 0;
	for (usz kind = 0; kind < PLUG_KIND_COUNT; kind++)
	{
		char count = bytes::u8_at(data, body + BODY_PLUG_INFO + 2 * (sz)kind)!;
		char base = bytes::u8_at(data, body + BODY_PLUG_INFO + 2 * (sz)kind + 1)!;
		if (count > 0) end = max(end, (usz)base + (usz)count);
	}
	return end;
}

<* The pool offset of `text`, added to the end of the pool (the file's last section) when it isn't there. *>
fn uint? GrowingFile.intern(&self, String text)
{
	sz pool = bytes::u32_at(self.data, STRING_POOL_OFFSET_FIELD)!;
	// the empty string: a zero right after another (or the pool's first byte, when it is a zero)
	if (text.len == 0)
	{
		for (sz at = pool; at < self.data.len; at++)
		{
			if (self.data[at] == 0 && (at == pool || self.data[at - 1] == 0)) return (uint)(at - pool);
		}
	}
	else if (try found = find_pool_string_offset(self.data, pool, text))
	{
		return (uint)found;
	}
	sz at = self.data.len;
	self.grow(at, (sz)text.len + 1, STRING_POOL)!;
	self.data[at:text.len] = ((char[])text)[..];
	return (uint)(at - pool);
}

<* The start and end of input/output table `slot` (2 * type for inputs, 2 * type + 1 for outputs). *>
fn sz[2]? io_table_bounds(char[] data, usz slot) @local
{
	sz io = bytes::u32_at(data, IO_FIELD)!;
	sz start = bytes::u32_at(data, io + 4 * (sz)slot)!;
	sz end = slot + 1 < IO_SLOT_COUNT ? (sz)bytes::u32_at(data, io + 4 * (sz)(slot + 1))! : (sz)bytes::u32_at(data, MULTI_LINKS_FIELD)!;
	if (end < start) return bytes::INVALID_DATA~;
	return { start, end };
}

<* The start and end of property table `type`. *>
fn sz[2]? property_table_bounds(char[] data, usz type) @local
{
	sz properties = bytes::u32_at(data, PROPERTIES_FIELD)!;
	sz start = bytes::u32_at(data, properties + 4 * (sz)type)!;
	sz end = type + 1 < PARAM_TYPE_COUNT ? (sz)bytes::u32_at(data, properties + 4 * (sz)(type + 1))! : (sz)bytes::u32_at(data, IO_FIELD)!;
	if (end < start) return bytes::INVALID_DATA~;
	return { start, end };
}

<* The start and end of the query list (it ends where the next present section starts). *>
fn sz[2]? query_list_bounds(char[] data) @local
{
	sz start = bytes::u32_at(data, QUERIES_FIELD)!;
	sz end = bytes::u32_at(data, EXPRESSIONS_FIELD)!;
	if (end == 0) end = bytes::u32_at(data, MODULES_FIELD)!;
	if (end < start) return bytes::INVALID_DATA~;
	return { start, end };
}

<* Refuses (bytes::INVALID_DATA) a file this code can't grow safely (see the module comment). *>
fn void? check_growable(char[] data) @local
{
	if (data.len < HEADER_SIZE || (String)data[:4] != "AIB ") return bytes::INVALID_DATA~;
	if (bytes::u32_at(data, FILE_VERSION_FIELD)! != SUPPORTED_VERSION) return bytes::INVALID_DATA~;
	if (bytes::u32_at(data, ATTACHMENT_COUNT_FIELD)! != 0) return bytes::INVALID_DATA~;
	if (bytes::u32_at(data, EXPRESSIONS_FIELD)! != 0) return bytes::INVALID_DATA~;
	if (bytes::u32_at(data, SECTION_0X54_FIELD)! != 0 || bytes::u32_at(data, SECTION_0X58_FIELD)! != 0) return bytes::INVALID_DATA~;
	uint multi_links = bytes::u32_at(data, MULTI_LINKS_FIELD)!;
	uint transitions = bytes::u32_at(data, TRANSITIONS_FIELD)!;
	uint section_0x50 = bytes::u32_at(data, SECTION_0X50_FIELD)!;
	uint queries = bytes::u32_at(data, QUERIES_FIELD)!;
	// the sections between the input/output table and the query list: the multi links may hold entries (each a source
	// node and output, and flags: no offsets, so the section moves whole, as the pots' MultiBool queries need), the
	// transitions and section 0x50 hold entries this code doesn't move: empty only
	if (multi_links > transitions || transitions != section_0x50 || section_0x50 != queries) return bytes::INVALID_DATA~;
	if (bytes::u32_at(data, (sz)bytes::u32_at(data, ENUM_FIXES_FIELD)!)! != 0) return bytes::INVALID_DATA~;
	if (data[^1] != 0) return bytes::INVALID_DATA~;
	// the new bodies go where the attachments start
	if (bytes::u32_at(data, ATTACHMENTS_FIELD)! == 0) return bytes::INVALID_DATA~;
	// every section starts where an earlier one ends or later
	uint previous = 0;
	foreach (section : SECTION_FIELDS)
	{
		uint value = bytes::u32_at(data, section.field)!;
		if (value == 0) continue;
		if (value < previous || value > data.len) return bytes::INVALID_DATA~;
		previous = value;
	}
}

<* The body size of `node`: its header, plug offsets and plug records. *>
fn sz body_size_of(NewNode* node) @local
{
	sz size = NODE_BODY_HEADER_SIZE + 4 * (sz)node.plugs.len;
	foreach (plug : node.plugs) size += plug_record_size(node, plug);
	return size;
}

<* A plug record's size: a Generic plug in an element node has 8 more (zero) bytes. *>
fn sz plug_record_size(NewNode* node, NewPlug plug) @local
{
	return plug.kind == PLUG_KIND_GENERIC && node.node_type != NODE_TYPE_USER_DEFINED ? 16 : 8;
}

<*
 The file `data` with `nodes` added as nodes N, N+1, ... (N: its node count), allocated with `allocator` (meant to
 be an arena: the copies made on the way are not freed). Nothing in the file leads to them yet: point a command
 (set_command_root_node) or a plug of a new node at the old nodes.

 @return? bytes::INVALID_DATA : "a file this code can't grow (module comment), or a node naming a node that doesn't exist, a plug kind or parameter type this code doesn't write, or more than 255 plugs"
*>
fn char[]? append_nodes(Allocator allocator, char[] data, NewNode[] nodes)
{
	check_growable(data)!;
	uint old_node_count = node_count(data)!;
	uint old_query_node_count = bytes::u32_at(data, QUERY_NODE_COUNT_FIELD)!;
	usz total_nodes = (usz)old_node_count + nodes.len;
	if (total_nodes > 0xFFFF) return bytes::INVALID_DATA~;

	// what each new node names must exist, and be what it's said to be
	foreach (&node : nodes)
	{
		if (node.plugs.len > 255) return bytes::INVALID_DATA~;
		foreach (plug : node.plugs)
		{
			if (plug.kind != PLUG_KIND_GENERIC && plug.kind != PLUG_KIND_CHILD) return bytes::INVALID_DATA~;
			if (plug.target_node >= total_nodes) return bytes::INVALID_DATA~;
		}
		foreach (property : node.properties)
		{
			if (property.type == VEC3 || property.type == USER_DEFINED) return bytes::INVALID_DATA~;
		}
		foreach (input : node.inputs)
		{
			if (input.type == VEC3) return bytes::INVALID_DATA~;
			if (input.linked && input.source_node >= total_nodes) return bytes::INVALID_DATA~;
		}
		foreach (output : node.outputs)
		{
			if (output.type == VEC3) return bytes::INVALID_DATA~;
		}
		foreach (query : node.queries)
		{
			if (query >= total_nodes) return bytes::INVALID_DATA~;
		}
	}
	// each query a node evaluates as its place among the query nodes (an old node's before the file is grown)
	List{ushort} query_places;
	query_places.init(allocator);
	foreach (&node : nodes)
	{
		foreach (query : node.queries)
		{
			query_places.push(query_place_of(data, nodes, old_node_count, old_query_node_count, query)!);
		}
	}

	GrowingFile file = { .allocator = allocator, .data = alloc::clone_slice(allocator, data) };

	// 1. the node entries, after the last one; filled in below (body 0 until then)
	sz entries_at = node_entry_offset(file.data, old_node_count)!;
	file.grow(entries_at, (sz)nodes.len * NODE_ENTRY_SIZE, NODE_ENTRIES)!;
	bytes::put_u32(file.data, NODE_COUNT_FIELD, (uint)total_nodes);

	// 2. the bodies, after the last one (where the attachments start)
	sz bodies_size = 0;
	foreach (&node : nodes) bodies_size += body_size_of(node);
	sz bodies_at = bytes::u32_at(file.data, ATTACHMENTS_FIELD)!;
	file.grow(bodies_at, bodies_size, NODE_BODIES)!;

	// 3. the property and input/output entries, at the end of each type's table; the table sizes before them are
	// the bases of the new nodes' first entries
	usz[6] property_counts;
	usz[6] first_new_property;
	usz[IO_SLOT_COUNT] io_counts;
	usz[IO_SLOT_COUNT] first_new_io;
	foreach (&node : nodes)
	{
		foreach (property : node.properties) property_counts[property.type.ordinal]++;
		foreach (input : node.inputs) io_counts[2 * (usz)input.type.ordinal]++;
		foreach (output : node.outputs) io_counts[2 * (usz)output.type.ordinal + 1]++;
	}
	for (usz type = 0; type < PARAM_TYPE_COUNT; type++)
	{
		sz[2] bounds = property_table_bounds(file.data, type)!;
		first_new_property[type] = (usz)((bounds[1] - bounds[0]) / PROPERTY_ENTRY_SIZES[type]);
		file.grow(bounds[1], (sz)property_counts[type] * PROPERTY_ENTRY_SIZES[type], property_place(type))!;
	}
	for (usz slot = 0; slot < IO_SLOT_COUNT; slot++)
	{
		sz[2] bounds = io_table_bounds(file.data, slot)!;
		sz entry_size = slot % 2 == 0 ? INPUT_ENTRY_SIZES[slot / 2] : OUTPUT_ENTRY_SIZES[slot / 2];
		first_new_io[slot] = (usz)((bounds[1] - bounds[0]) / entry_size);
		file.grow(bounds[1], (sz)io_counts[slot] * entry_size, io_place(slot))!;
	}

	// 4. the query list entries, at its end
	sz[2] query_bounds = query_list_bounds(file.data)!;
	usz first_new_query = (usz)((query_bounds[1] - query_bounds[0]) / QUERY_ENTRY_SIZE);
	file.grow(query_bounds[1], (sz)query_places.len() * QUERY_ENTRY_SIZE, QUERIES)!;

	usz new_query_nodes = 0;
	foreach (&node : nodes)
	{
		if ((node.flags & NODE_FLAG_QUERY) != 0) new_query_nodes++;
	}
	bytes::put_u32(file.data, QUERY_NODE_COUNT_FIELD, old_query_node_count + (uint)new_query_nodes);

	// 5. each node: entry, body, entries (strings go to the pool's end as they come: nothing above moves)
	usz[6] next_property = first_new_property;
	usz[IO_SLOT_COUNT] next_io = first_new_io;
	usz next_query = first_new_query;
	sz body_at = bodies_at;
	foreach (node_offset, &node : nodes)
	{
		usz node_index = (usz)old_node_count + (usz)node_offset;
		uint type_name = file.intern(node.node_type == NODE_TYPE_USER_DEFINED ? node.type_name : "")!;
		uint type_name_hash = node.node_type == NODE_TYPE_USER_DEFINED ? hash::murmur3_flag_hash(node.type_name) : 0;
		sz entry = node_entry_offset(file.data, node_index)!;
		bytes::put_u16(file.data, entry + 0x00, node.node_type);
		bytes::put_u16(file.data, entry + 0x02, (ushort)node_index);
		file.data[entry + 0x06] = node.flags;
		bytes::put_u32(file.data, entry + 0x08, type_name);
		bytes::put_u32(file.data, entry + 0x0C, type_name_hash);
		bytes::put_u32(file.data, entry + 0x14, (uint)body_at);
		if (node.queries.len > 0)
		{
			bytes::put_u16(file.data, entry + 0x24, (ushort)next_query);
			bytes::put_u16(file.data, entry + 0x26, (ushort)node.queries.len);
		}
		file.data[entry + 0x2C:16] = node.guid[..];
		sz[2] query_list = query_list_bounds(file.data)!;
		foreach (query : node.queries)
		{
			bytes::put_u16(file.data, query_list[0] + (sz)next_query * QUERY_ENTRY_SIZE, query_places[(sz)(next_query - first_new_query)]);
			next_query++;
		}

		// property ranges and entries
		for (usz type = 0; type < PARAM_TYPE_COUNT; type++)
		{
			usz count = 0;
			foreach (property : node.properties)
			{
				if ((usz)property.type.ordinal == type) count++;
			}
			bytes::put_u32(file.data, body_at + 8 * (sz)type, (uint)next_property[type]);
			bytes::put_u32(file.data, body_at + 8 * (sz)type + 4, (uint)count);
		}
		foreach (property : node.properties)
		{
			usz type = (usz)property.type.ordinal;
			uint name = file.intern(property.name)!;
			uint value = property.type == STRING ? file.intern(property.text)! : property.value;
			sz at = property_table_bounds(file.data, type)![0] + (sz)next_property[type] * PROPERTY_ENTRY_SIZES[type];
			bytes::put_u32(file.data, at, name);
			bytes::put_u32(file.data, at + 4, 0);
			bytes::put_u32(file.data, at + 8, value);
			next_property[type]++;
		}

		// input/output ranges and entries
		for (usz type = 0; type < PARAM_TYPE_COUNT; type++)
		{
			usz input_total = 0;
			usz output_total = 0;
			foreach (input : node.inputs)
			{
				if ((usz)input.type.ordinal == type) input_total++;
			}
			foreach (output : node.outputs)
			{
				if ((usz)output.type.ordinal == type) output_total++;
			}
			sz ranges = body_at + BODY_IO_RANGES + 16 * (sz)type;
			bytes::put_u32(file.data, ranges, (uint)next_io[2 * type]);
			bytes::put_u32(file.data, ranges + 4, (uint)input_total);
			bytes::put_u32(file.data, ranges + 8, (uint)next_io[2 * type + 1]);
			bytes::put_u32(file.data, ranges + 12, (uint)output_total);
		}
		foreach (input : node.inputs)
		{
			usz slot = 2 * (usz)input.type.ordinal;
			uint name = file.intern(input.name)!;
			uint class_name = input.type == USER_DEFINED ? file.intern(input.class_name)! : 0;
			// a string input holds its text also when it is read from another node (the game's files do: the default)
			uint value = input.type == STRING ? file.intern(input.text)! : input.value;
			sz at = io_table_bounds(file.data, slot)![0] + (sz)next_io[slot] * INPUT_ENTRY_SIZES[slot / 2];
			bytes::put_u32(file.data, at, name);
			sz link_at = at + 4;
			if (input.type == USER_DEFINED)
			{
				bytes::put_u32(file.data, at + 4, class_name);
				link_at = at + 8;
			}
			bytes::put_u16(file.data, link_at, input.linked ? input.source_node : (ushort)UNLINKED_INPUT);
			bytes::put_u16(file.data, link_at + 2, input.linked ? input.source_output : 0);
			bytes::put_u32(file.data, link_at + 4, input.flags);
			bytes::put_u32(file.data, link_at + 8, input.type == USER_DEFINED ? 0 : value);
			next_io[slot]++;
		}
		foreach (output : node.outputs)
		{
			usz slot = 2 * (usz)output.type.ordinal + 1;
			uint name = file.intern(output.name)!;
			uint class_name = output.type == USER_DEFINED ? file.intern(output.class_name)! : 0;
			sz at = io_table_bounds(file.data, slot)![0] + (sz)next_io[slot] * OUTPUT_ENTRY_SIZES[slot / 2];
			bytes::put_u32(file.data, at, name | (output.read ? OUTPUT_IS_READ : 0));
			if (output.type == USER_DEFINED) bytes::put_u32(file.data, at + 4, class_name);
			next_io[slot]++;
		}

		// plugs: grouped by kind in the offset table, each kind's base the plugs before it
		if (node.plugs.len > 0)
		{
			usz plugs_before = 0;
			for (usz kind = 0; kind < PLUG_KIND_COUNT; kind++)
			{
				usz count = 0;
				foreach (plug : node.plugs)
				{
					if (plug.kind == kind) count++;
				}
				file.data[body_at + BODY_PLUG_INFO + 2 * (sz)kind] = (char)count;
				file.data[body_at + BODY_PLUG_INFO + 2 * (sz)kind + 1] = (char)plugs_before;
				plugs_before += count;
			}
			sz record_at = body_at + NODE_BODY_HEADER_SIZE + 4 * (sz)node.plugs.len;
			usz slot_index = 0;
			for (usz kind = 0; kind < PLUG_KIND_COUNT; kind++)
			{
				foreach (plug : node.plugs)
				{
					if (plug.kind != kind) continue;
					uint name = file.intern(plug.name)!;
					bytes::put_u32(file.data, body_at + NODE_BODY_HEADER_SIZE + 4 * (sz)slot_index, (uint)record_at);
					bytes::put_u32(file.data, record_at, plug.target_node);
					bytes::put_u32(file.data, record_at + 4, name);
					record_at += plug_record_size(node, plug);
					slot_index++;
				}
			}
		}
		body_at += body_size_of(node);
	}
	return file.data;
}

<*
 Query node `query`'s place among the file's query nodes once `nodes` are added (an old node keeps its place: new
 nodes come after). Not a query node: bytes::INVALID_DATA.
*>
fn ushort? query_place_of(char[] data, NewNode[] nodes, uint old_node_count, uint old_query_node_count, ushort query) @local
{
	if (query < old_node_count)
	{
		if ((bytes::u8_at(data, node_entry_offset(data, query)! + 6)! & NODE_FLAG_QUERY) == 0) return bytes::INVALID_DATA~;
		usz place = 0;
		for (usz node = 0; node < query; node++)
		{
			if ((bytes::u8_at(data, node_entry_offset(data, node)! + 6)! & NODE_FLAG_QUERY) != 0) place++;
		}
		return (ushort)place;
	}
	usz new_index = (usz)(query - old_node_count);
	if ((nodes[new_index].flags & NODE_FLAG_QUERY) == 0) return bytes::INVALID_DATA~;
	usz place = old_query_node_count;
	for (usz node = 0; node < new_index; node++)
	{
		if ((nodes[node].flags & NODE_FLAG_QUERY) != 0) place++;
	}
	return (ushort)place;
}
