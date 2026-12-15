// goggles::formats::fbx: reading binary FBX files (what Blender, Maya and 3ds Max export), for the Archipelago item's
// model (archipelago/item_model, which takes the first mesh). Written in C3 for 0.9 (not in the Zig reference).
//
// The format: a 27-byte header ("Kaydara FBX Binary  ", a zero, 0x1A, 0x00 and the version, a u32), then a list of
// node records. Each record is its end offset (absolute), its property count and the properties' byte length, its
// name's length (one byte) and name, its properties, then its children: another list of records, ended by an
// all-zero record. A record whose end offset is 0 ends a list. Versions before 7500 write those three numbers as u32,
// later versions as u64 (and their end-of-list record is 25 zero bytes instead of 13).
//
// A property is a type letter and its value: Y (i16), C (one-byte bool), I (i32), L (i64), F (f32), D (f64), S (a
// string) and R (raw bytes), both a u32 length and the bytes, and the arrays i, l, f, d and b: a u32 element count,
// a u32 encoding (0 as they are, 1 zlib-compressed) and a u32 byte length, then the elements. Strings keep FBX's
// "name\x00\x01Class" form as they are.
//
// Everything parsed is allocated with the caller's allocator, meant to be an arena (nothing is freed piece by
// piece). Only in builds with the GOGGLES_ARCHIPELAGO feature, as everything Archipelago.
module goggles::formats::fbx @feat(GOGGLES_ARCHIPELAGO);
import goggles::formats::flate, goggles::core::bytes;
import std::collections::list;

<* Not a binary FBX file (an ASCII FBX, or another file). *>
excuse NOT_FBX;
<* A binary FBX file cut short, or with a record or property that doesn't fit. *>
excuse BROKEN_FBX;

const String MAGIC @local = "Kaydara FBX Binary  ";
const sz HEADER_SIZE @local = 27;
const sz VERSION_OFFSET @local = 23;
<* From this version on a record's three numbers are u64. *>
const uint FIRST_WIDE_VERSION @local = 7500;
<* Why a limit: a broken nesting must not recurse until the stack runs out. *>
const usz MAX_DEPTH @local = 64;

enum PropertyKind : char
{
	INTEGER,
	NUMBER,
	TEXT,
	RAW,
	INTEGER_ARRAY,
	NUMBER_ARRAY,
}

<*
 One property of a node: an integer (Y, C, I, L), a number (F, D), text (S), raw bytes (R), or an array of integers
 (i, l, b) or numbers (f, d); only the field of its kind is set.
*>
struct Property
{
	PropertyKind kind;
	long integer;
	double number;
	String text;
	char[] raw;
	long[] integers;
	double[] numbers;
}

struct Node
{
	String name;
	Property[] properties;
	Node[] children;
}

struct Document
{
	uint version;
	<* the top-level nodes (FBXHeaderExtension, GlobalSettings, Objects, Connections...) *>
	Node[] nodes;
}

<* The first child of `self` named `name`, or null. *>
fn Node* Node.child(&self, String name) => first_named(self.children, name);

<* The first top-level node named `name`, or null. *>
fn Node* Document.node(&self, String name) => first_named(self.nodes, name);

fn Node* first_named(Node[] nodes, String name) @local
{
	foreach (&node : nodes)
	{
		if (node.name == name) return node;
	}
	return null;
}

<* The numbers of the first property of `self`, which must be an array of numbers (f or d); empty otherwise. *>
fn double[] Node.numbers(&self)
{
	if (self.properties.len == 0 || self.properties[0].kind != NUMBER_ARRAY) return {};
	return self.properties[0].numbers;
}

<* The integers of the first property of `self`, which must be an array of integers (i, l or b); empty otherwise. *>
fn long[] Node.integers(&self)
{
	if (self.properties.len == 0 || self.properties[0].kind != INTEGER_ARRAY) return {};
	return self.properties[0].integers;
}

<* The text of the first property of `self`, or "" when it isn't text. *>
fn String Node.text(&self)
{
	if (self.properties.len == 0 || self.properties[0].kind != TEXT) return "";
	return self.properties[0].text;
}

<*
 Reads binary FBX file `file`. Everything is allocated with `allocator` (an arena); strings and raw bytes point into
 `file` where they aren't copies of compressed data, so keep `file` alive while the document is used.

 @return? NOT_FBX, BROKEN_FBX
*>
fn Document? parse(Allocator allocator, char[] file)
{
	if (file.len < HEADER_SIZE || (String)file[:MAGIC.len] != MAGIC || file[MAGIC.len] != 0) return NOT_FBX~;
	uint version = bytes::u32_at(file, VERSION_OFFSET)!!; // inside: the header's length was checked
	Reader reader = { .allocator = allocator, .file = file, .wide = version >= FIRST_WIDE_VERSION };
	sz offset = HEADER_SIZE;
	Node[]? nodes = reader.read_list(&offset, file.len, 0);
	// a read outside the file (bytes::INVALID_DATA) or a broken zlib stream is a broken file too
	if (catch failure = nodes) return failure == mem::OUT_OF_MEMORY ? failure~ : BROKEN_FBX~;
	return { .version = version, .nodes = nodes };
}

struct Reader @local
{
	Allocator allocator;
	char[] file;
	<* the record numbers are u64 (version 7500 and later) *>
	bool wide;
}

<* The records from `*offset` up to the end-of-list record (or `end`), and `*offset` past them. *>
fn Node[]? Reader.read_list(&self, sz* offset, sz end, usz depth)
{
	if (depth > MAX_DEPTH) return BROKEN_FBX~;
	List{Node} nodes;
	nodes.init(self.allocator);
	while (*offset < end)
	{
		sz record_end = self.read_number(offset)!;
		sz property_count = self.read_number(offset)!;
		self.read_number(offset)!; // the properties' byte length: the properties say it themselves
		char name_length = bytes::u8_at(self.file, *offset)!;
		*offset += 1;
		// the end-of-list record: all zero
		if (record_end == 0)
		{
			*offset += name_length;
			break;
		}
		if (record_end > end || record_end < *offset) return BROKEN_FBX~;
		char[] name = bytes::slice_at(self.file, *offset, *offset + name_length)!;
		*offset += name_length;
		if (property_count < 0 || property_count > record_end - *offset) return BROKEN_FBX~;
		Property[] properties = alloc::new_array(self.allocator, Property, property_count);
		foreach (&property : properties) *property = self.read_property(offset, record_end)!;
		Node[] children = {};
		if (*offset < record_end) children = self.read_list(offset, record_end, depth + 1)!;
		*offset = record_end;
		nodes.push({ .name = (String)name, .properties = properties, .children = children });
	}
	return nodes.array_view();
}

<* One of a record's three numbers: u32 before version 7500, u64 from it. *>
fn sz? Reader.read_number(&self, sz* offset)
{
	if (self.wide)
	{
		ulong value = bytes::u64_at(self.file, *offset)!;
		*offset += 8;
		if (value > (ulong)self.file.len) return BROKEN_FBX~;
		return (sz)value;
	}
	uint value = bytes::u32_at(self.file, *offset)!;
	*offset += 4;
	return (sz)value;
}

fn Property? Reader.read_property(&self, sz* offset, sz end)
{
	char type_letter = bytes::u8_at(self.file, *offset)!;
	*offset += 1;
	char[] file = self.file;
	switch (type_letter)
	{
		case 'Y':
			ushort value = bytes::u16_at(file, *offset)!;
			*offset += 2;
			return { .kind = INTEGER, .integer = (long)(short)value };
		case 'C':
			char value = bytes::u8_at(file, *offset)!;
			*offset += 1;
			return { .kind = INTEGER, .integer = value };
		case 'I':
			int value = bytes::i32_at(file, *offset)!;
			*offset += 4;
			return { .kind = INTEGER, .integer = value };
		case 'L':
			ulong value = bytes::u64_at(file, *offset)!;
			*offset += 8;
			return { .kind = INTEGER, .integer = (long)value };
		case 'F':
			float value = bytes::f32_at(file, *offset)!;
			*offset += 4;
			return { .kind = NUMBER, .number = value };
		case 'D':
			ulong bits = bytes::u64_at(file, *offset)!;
			*offset += 8;
			return { .kind = NUMBER, .number = bitcast(bits, double) };
		case 'S':
		case 'R':
			uint length = bytes::u32_at(file, *offset)!;
			*offset += 4;
			char[] value = bytes::slice_at(file, *offset, *offset + (sz)length)!;
			*offset += (sz)length;
			if (type_letter == 'S') return { .kind = TEXT, .text = (String)value };
			return { .kind = RAW, .raw = value };
		case 'i':
		case 'l':
		case 'b':
		case 'f':
		case 'd':
			return self.read_array(offset, type_letter);
		default:
			return BROKEN_FBX~;
	}
}

<* An array property (i, l, b, f or d): its elements, inflated when compressed. *>
fn Property? Reader.read_array(&self, sz* offset, char type_letter)
{
	char[] file = self.file;
	uint count = bytes::u32_at(file, *offset)!;
	uint encoding = bytes::u32_at(file, *offset + 4)!;
	uint stored_length = bytes::u32_at(file, *offset + 8)!;
	*offset += 12;
	char[] stored = bytes::slice_at(file, *offset, *offset + (sz)stored_length)!;
	*offset += (sz)stored_length;
	sz element_size;
	switch (type_letter)
	{
		case 'b': element_size = 1;
		case 'i':
		case 'f': element_size = 4;
		default: element_size = 8;
	}
	char[] elements;
	switch (encoding)
	{
		case 0: elements = stored;
		case 1: elements = flate::decompress(self.allocator, stored, ZLIB)!;
		default: return BROKEN_FBX~;
	}
	if ((sz)elements.len < (sz)count * element_size) return BROKEN_FBX~;
	if (type_letter == 'f' || type_letter == 'd')
	{
		double[] numbers = alloc::new_array(self.allocator, double, (sz)count);
		foreach (usz index, &number : numbers)
		{
			sz at = (sz)index * element_size;
			if (type_letter == 'f')
			{
				*number = bytes::f32_at(elements, at)!!; // inside: the length was checked above
			}
			else
			{
				*number = bitcast(bytes::u64_at(elements, at)!!, double);
			}
		}
		return { .kind = NUMBER_ARRAY, .numbers = numbers };
	}
	long[] integers = alloc::new_array(self.allocator, long, (sz)count);
	foreach (usz index, &integer : integers)
	{
		sz at = (sz)index * element_size;
		switch (type_letter)
		{
			case 'b': *integer = elements[at];
			case 'i': *integer = bytes::i32_at(elements, at)!!; // inside: the length was checked above
			default: *integer = (long)bytes::u64_at(elements, at)!!;
		}
	}
	return { .kind = INTEGER_ARRAY, .integers = integers };
}
