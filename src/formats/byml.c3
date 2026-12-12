// BYML (Zig src/formats/byml.zig): version 7, little-endian (big-endian is read and written too), a type-preserving
// tree that is read and written back.
//
// Every node keeps its exact BYML type, so a file that is read and written back without changes keeps its types:
//   string 0xA0, binary 0xA1, array 0xC0, dictionary 0xC1, bool 0xD0, int (s32) 0xD1, float (f32) 0xD2,
//   uint (u32) 0xD3, int64 0xD4, uint64 0xD5, double 0xD6, null 0xFF.
//
// Parity with Zig matters: written BYML goes into the seed's romfs, so `dump` must write the same bytes as the Zig
// writer (same key/string table order, same sorted dictionaries, same de-duplication of identical sub-trees, same
// breadth-first layout and alignment).
//
// Containers are pointers, so a sub-dictionary taken out of a tree and changed is changed in the tree (the way the
// patches edit "Dynamic" parameters in place). All nodes are allocated with the allocator given to `load` (or to
// `Dict.create` / `Array.create`), and each container remembers that allocator for its own growth. Like Zig, nothing is
// freed piece by piece: use an arena (or `tmem` inside the caller's `@pool()`) and drop the whole tree at once.
module goggles::formats::byml;
import goggles::core::bytes;
import std::collections::list;
import std::collections::map;
import std::sort;
import std::bits;

// Zig's BymlError is { InvalidData, OutOfMemory }. InvalidData is `bytes::INVALID_DATA` (shared with core/bytes, so a
// failed read from there and a bad BYML node are the same fault); OutOfMemory doesn't exist (C3 allocators panic).

enum ValueKind : char
{
	STRING,
	BINARY,
	BOOL,
	<* signed 32-bit (0xD1) *>
	INT,
	<* 32-bit float (0xD2) *>
	FLOAT,
	<* unsigned 32-bit (0xD3) *>
	UINT,
	INT64,
	UINT64,
	DOUBLE,
	NULL,
	ARRAY,
	DICT,
}

<*
 One node. Zig's tagged union `Value` becomes a kind plus the field that kind uses. The Zig field names that are C3
 keywords or type names are spelled out: `.bool` -> `boolean`, `.int` -> `int32`, `.float` -> `float32`,
 `.uint` -> `uint32`, `.double` -> `float64`.
*>
struct Value
{
	ValueKind kind;
	union
	{
		String string;   // STRING
		char[] binary;   // BINARY
		bool boolean;    // BOOL
		int int32;       // INT
		float float32;   // FLOAT
		uint uint32;     // UINT
		long int64;      // INT64
		ulong uint64;    // UINT64
		double float64;  // DOUBLE
		Array* array;    // ARRAY
		Dict* dict;      // DICT
	}
}

fn Value string_value(String text) => { .kind = STRING, .string = text };
fn Value binary_value(char[] data) => { .kind = BINARY, .binary = data };
fn Value bool_value(bool flag) => { .kind = BOOL, .boolean = flag };
fn Value int_value(int number) => { .kind = INT, .int32 = number };
fn Value float_value(float number) => { .kind = FLOAT, .float32 = number };
fn Value uint_value(uint number) => { .kind = UINT, .uint32 = number };
fn Value int64_value(long number) => { .kind = INT64, .int64 = number };
fn Value uint64_value(ulong number) => { .kind = UINT64, .uint64 = number };
fn Value double_value(double number) => { .kind = DOUBLE, .float64 = number };
fn Value array_value(Array* items) => { .kind = ARRAY, .array = items };
fn Value dict_value(Dict* entries) => { .kind = DICT, .dict = entries };
const Value NULL_VALUE = { .kind = NULL };

<* The number, for any integer type (and bool, as 0/1); TYPE_MISMATCH otherwise (Zig: null). *>
fn int128? Value.as_int(self)
{
	switch (self.kind)
	{
		case INT: return self.int32;
		case UINT: return self.uint32;
		case INT64: return self.int64;
		case UINT64: return self.uint64;
		case BOOL: return self.boolean ? 1 : 0;
		default: return TYPE_MISMATCH~;
	}
}

<* The number, for any integer or floating-point type; TYPE_MISMATCH otherwise (Zig: null). *>
fn double? Value.as_float(self)
{
	switch (self.kind)
	{
		case FLOAT: return self.float32;
		case DOUBLE: return self.float64;
		default:
			int128 whole = self.as_int()!;
			return whole_number_as_double(whole);
	}
}

<*
 Zig's @floatFromInt on an i128. Every integer here came from a 64-bit BYML value, so it fits a long or a ulong, and
 converting through those rounds the same way without needing the 128-bit conversion from compiler-rt.
*>
fn double whole_number_as_double(int128 whole) @private
{
	if (whole >= -0x8000_0000_0000_0000 && whole <= 0x7FFF_FFFF_FFFF_FFFF) return (double)(long)whole;
	if (whole >= 0 && whole <= 0xFFFF_FFFF_FFFF_FFFF) return (double)(ulong)whole;
	// Outside 64 bits (only reachable by a caller passing such a number): split into two exact halves.
	bool negative = whole < 0;
	uint128 magnitude = negative ? (uint128)(-whole) : (uint128)whole;
	double result = (double)(ulong)(magnitude >> 64) * 18446744073709551616.0 + (double)(ulong)magnitude;
	return negative ? -result : result;
}

<* The text, for a string; TYPE_MISMATCH otherwise. *>
fn String? Value.as_string(self)
{
	if (self.kind != STRING) return TYPE_MISMATCH~;
	return self.string;
}

<* The dictionary, for a dictionary; TYPE_MISMATCH otherwise. *>
fn Dict*? Value.as_dict(self)
{
	if (self.kind != DICT) return TYPE_MISMATCH~;
	return self.dict;
}

<* The array, for an array; TYPE_MISMATCH otherwise. *>
fn Array*? Value.as_array(self)
{
	if (self.kind != ARRAY) return TYPE_MISMATCH~;
	return self.array;
}

<* Python-style truth: false, 0, "", empty containers and null are false. *>
fn bool Value.is_truthy(self)
{
	switch (self.kind)
	{
		case BOOL: return self.boolean;
		case STRING: return self.string.len > 0;
		case BINARY: return self.binary.len > 0;
		case NULL: return false;
		case ARRAY: return self.array.items.len() > 0;
		case DICT: return self.dict.entries.len() > 0;
		case FLOAT: return self.float32 != 0;
		case DOUBLE: return self.float64 != 0;
		default: return (self.as_int() ?? 0) != 0;
	}
}

<*
 Equality as the Python version compared values: numbers by value across types (1 == 1.0 == true), strings by content,
 containers by their contents (dictionaries in any order).
*>
fn bool Value.loose_equals(self, Value other)
{
	int128? self_whole = self.as_int();
	int128? other_whole = other.as_int();
	if (try self_whole && try other_whole) return self_whole == other_whole;
	double? self_number = self.as_float();
	double? other_number = other.as_float();
	if (try self_number && try other_number) return self_number == other_number;
	switch (self.kind)
	{
		case STRING:
			if (try other_text = other.as_string()) return self.string == other_text;
			return false;
		case BINARY:
			return other.kind == BINARY && (String)self.binary == (String)other.binary;
		case NULL:
			return other.kind == NULL;
		case ARRAY:
			return other.kind == ARRAY && arrays_equal(self.array, other.array, false);
		case DICT:
			return other.kind == DICT && dicts_equal(self.dict, other.dict, false);
		default:
			return false;
	}
}

<* Type-exact equality (floats compared by their bits): two values that write the same bytes. *>
fn bool Value.exact_equals(self, Value other)
{
	if (self.kind != other.kind) return false;
	switch (self.kind)
	{
		case STRING: return self.string == other.string;
		case BINARY: return (String)self.binary == (String)other.binary;
		case BOOL: return self.boolean == other.boolean;
		case INT: return self.int32 == other.int32;
		case UINT: return self.uint32 == other.uint32;
		case INT64: return self.int64 == other.int64;
		case UINT64: return self.uint64 == other.uint64;
		case FLOAT: return bitcast(self.float32, uint) == bitcast(other.float32, uint);
		case DOUBLE: return bitcast(self.float64, ulong) == bitcast(other.float64, ulong);
		case NULL: return true;
		case ARRAY: return arrays_equal(self.array, other.array, true);
		case DICT: return dicts_equal(self.dict, other.dict, true);
	}
}

<* Same length and pairwise equal items, compared exactly or loosely (Zig passes the comparison function). *>
fn bool arrays_equal(Array* first, Array* second, bool exact) @private
{
	if (first.items.len() != second.items.len()) return false;
	foreach (index, item : first.items)
	{
		Value other = second.items[index];
		if (exact ? !item.exact_equals(other) : !item.loose_equals(other)) return false;
	}
	return true;
}

<*
 Same number of entries and every key of `first` found in `second` with an equal value, in any order (Zig's
 dictsEqlUnordered and dictsEqlSorted, which only differ in the value comparison).
*>
fn bool dicts_equal(Dict* first, Dict* second, bool exact) @private
{
	if (first.entries.len() != second.entries.len()) return false;
	foreach (entry : first.entries)
	{
		Value? other = second.get(entry.key);
		if (catch other) return false;
		if (exact ? !entry.value.exact_equals(other) : !entry.value.loose_equals(other)) return false;
	}
	return true;
}

<* A deep copy (containers are new, allocated with `allocator`; strings are shared, they are never changed in place). *>
fn Value Value.clone(self, Allocator allocator)
{
	switch (self.kind)
	{
		case ARRAY:
			Array* copy = array_create(allocator);
			copy.items.reserve(self.array.items.len());
			foreach (item : self.array.items) copy.items.push(item.clone(allocator));
			return array_value(copy);
		case DICT:
			Dict* copy = dict_create(allocator);
			copy.entries.reserve(self.dict.entries.len());
			foreach (entry : self.dict.entries)
			{
				copy.entries.push({ .key = entry.key, .value = entry.value.clone(allocator) });
			}
			return dict_value(copy);
		default:
			return self;
	}
}

<* The same kind of integer holding `n`, truncated to its width (keeps a field's BYML type when its value changes). *>
fn Value Value.same_int_type(self, int128 n)
{
	switch (self.kind)
	{
		case UINT: return uint_value((uint)n);
		case INT64: return int64_value((long)n);
		case UINT64: return uint64_value((ulong)n);
		case BOOL: return bool_value(n != 0);
		default: return int_value((int)n);
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Containers

alias ValueList = List{Value};
alias EntryList = List{Entry};

struct Array
{
	ValueList items;
}

<* A new empty array allocated with `allocator`, which it also grows with. Zig: Array.create. *>
fn Array* array_create(Allocator allocator)
{
	Array* array = alloc::new(allocator, Array);
	array.items.init(allocator, 0);
	return array;
}

<* Zig's `append(allocator, value)`: the array grows with the allocator it was made with. *>
fn void Array.append(&self, Value value) => self.items.push(value);

fn sz Array.len(&self) => self.items.len();

struct Entry
{
	String key;
	Value value;
}

<* A dictionary that keeps the order its keys were read or added in (BYML writes them sorted anyway). *>
struct Dict
{
	EntryList entries;
}

<* A new empty dictionary allocated with `allocator`, which it also grows with. Zig: Dict.create. *>
fn Dict* dict_create(Allocator allocator)
{
	Dict* dict = alloc::new(allocator, Dict);
	dict.entries.init(allocator, 0);
	return dict;
}

<* The value of the first entry named `key`, or NOT_FOUND (Zig: null). *>
fn Value? Dict.get(&self, String key)
{
	foreach (entry : self.entries)
	{
		if (entry.key == key) return entry.value;
	}
	return NOT_FOUND~;
}

<* Where the value of the first entry named `key` is kept, to change it in place, or NOT_FOUND. Zig: getPtr. *>
fn Value*? Dict.get_ref(&self, String key)
{
	for (sz index = 0; index < self.entries.len(); index++)
	{
		Entry* entry = self.entries.get_ref(index);
		if (entry.key == key) return &entry.value;
	}
	return NOT_FOUND~;
}

fn bool Dict.contains(&self, String key) => @ok(self.get(key));

<* The string at `key`; NOT_FOUND or TYPE_MISMATCH otherwise (Zig: null for both). *>
fn String? Dict.get_string(&self, String key) => self.get(key).as_string();

<* The integer (or bool) at `key`; NOT_FOUND or TYPE_MISMATCH otherwise (Zig: null for both). *>
fn int128? Dict.get_int(&self, String key) => self.get(key).as_int();

<* The dictionary at `key`; NOT_FOUND or TYPE_MISMATCH otherwise (Zig: null for both). *>
fn Dict*? Dict.get_dict(&self, String key) => self.get(key).as_dict();

<* The array at `key`; NOT_FOUND or TYPE_MISMATCH otherwise (Zig: null for both). *>
fn Array*? Dict.get_array(&self, String key) => self.get(key).as_array();

<* Sets `key` (in place when it exists, else at the end). The key is not copied: it must outlive the tree. *>
fn void Dict.put(&self, String key, Value value)
{
	if (try slot = self.get_ref(key))
	{
		*slot = value;
		return;
	}
	self.entries.push({ .key = key, .value = value });
}

<* Removes the first entry named `key`, keeping the others in order; true when it was there. *>
fn bool Dict.remove(&self, String key)
{
	foreach (index, entry : self.entries)
	{
		if (entry.key == key)
		{
			self.entries.remove_at(index);
			return true;
		}
	}
	return false;
}

<*
 The dictionary at `key`, made (empty, with this dictionary's allocator) when there is no dictionary there (Python's
 setdefault(key, {})). Like Zig, a non-dictionary value at `key` is replaced.
*>
fn Dict* Dict.ensure_dict(&self, String key)
{
	if (try existing = self.get_dict(key)) return existing;
	Dict* created = dict_create(self.entries.allocator);
	self.put(key, dict_value(created));
	return created;
}

<* The array at `key`, made (empty, with this dictionary's allocator) when there is no array there. *>
fn Array* Dict.ensure_array(&self, String key)
{
	if (try existing = self.get_array(key)) return existing;
	Array* created = array_create(self.entries.allocator);
	self.put(key, array_value(created));
	return created;
}

// ---------------------------------------------------------------------------------------------------------------------
// Reading

<* A read file. Zig's `root: ?Value` is `has_root` + `root` (`root` is NULL_VALUE when the file has none). *>
struct Document
{
	bool has_root;
	Value root;
	ushort version;
	bool big_endian;
}

<* Deepest nesting of containers a file may have: a malformed file could point a container at itself. *>
const sz MAX_CONTAINER_DEPTH @private = 256;

struct BymlReader @private
{
	char[] data;
	bool big;
	String[] keys;
	String[] strings;
	Allocator allocator;
	sz depth;
}

fn uint? BymlReader.u32_at(&self, sz offset)
{
	uint raw = bytes::u32_at(self.data, offset)!;
	return self.big ? bswap(raw) : raw;
}

fn ulong? BymlReader.u64_at(&self, sz offset)
{
	ulong raw = bytes::u64_at(self.data, offset)!;
	return self.big ? bswap(raw) : raw;
}

<* The 24-bit entry count after a node's type byte. *>
fn uint? BymlReader.count(&self, sz offset) => bytes::u24_at(self.data, offset + 1, self.big);

<* A key or string table (its type byte isn't checked, as in Zig); empty when `offset` is 0. *>
fn String[]? BymlReader.string_table(&self, sz offset)
{
	if (offset == 0) return {};
	uint string_count = self.count(offset)!;
	String[] table = alloc::new_array(self.allocator, String, string_count);
	foreach (index, &text : table)
	{
		sz text_at = offset + self.u32_at(offset + 4 + index * 4)!;
		*text = (String)bytes::c_string_at(self.data, text_at)!;
	}
	return table;
}

<* The value of type `node_type` whose 4-byte field is at `offset` (inline, or an offset to the data). *>
fn Value? BymlReader.value(&self, char node_type, sz offset)
{
	switch (node_type)
	{
		case 0xC0:
		case 0xC1:
		case 0xA1:
			return self.node(node_type, self.u32_at(offset)!);
		case 0xA0:
			uint string_index = self.u32_at(offset)!;
			if (string_index >= self.strings.len) return bytes::INVALID_DATA~;
			return string_value(self.strings[string_index]);
		case 0xD0: return bool_value(self.u32_at(offset)! != 0);
		case 0xD1: return int_value(bitcast(self.u32_at(offset)!, int));
		case 0xD2: return float_value(bitcast(self.u32_at(offset)!, float));
		case 0xD3: return uint_value(self.u32_at(offset)!);
		case 0xD4: return int64_value(bitcast(self.u64_at(self.u32_at(offset)!)!, long));
		case 0xD5: return uint64_value(self.u64_at(self.u32_at(offset)!)!);
		case 0xD6: return double_value(bitcast(self.u64_at(self.u32_at(offset)!)!, double));
		case 0xFF: return NULL_VALUE;
		default: return bytes::INVALID_DATA~;
	}
}

<*
 The out-of-line node at `offset`: binary data when `node_type` is 0xA1, else the container whose own type byte is at
 `offset` (the type the parent gave is not checked against it, as in Zig).
*>
fn Value? BymlReader.node(&self, char node_type, sz offset)
{
	self.depth++;
	defer self.depth--;
	if (self.depth > MAX_CONTAINER_DEPTH) return bytes::INVALID_DATA~;

	if (node_type == 0xA1)
	{
		uint binary_size = self.u32_at(offset)!;
		return binary_value(bytes::slice_at(self.data, offset + 4, offset + 4 + binary_size)!);
	}
	char actual_type = bytes::u8_at(self.data, offset)!;
	uint entry_count = self.count(offset)!;
	if (actual_type == 0xC0)
	{
		char[] item_types = bytes::slice_at(self.data, offset + 4, offset + 4 + entry_count)!;
		sz values_at = offset + 4 + bytes::align_up(entry_count, 4);
		Array* array = array_create(self.allocator);
		array.items.reserve(entry_count);
		foreach (index, item_type : item_types)
		{
			array.items.push(self.value(item_type, values_at + index * 4)!);
		}
		return array_value(array);
	}
	if (actual_type == 0xC1)
	{
		Dict* dict = dict_create(self.allocator);
		dict.entries.reserve(entry_count);
		for (sz index = 0; index < entry_count; index++)
		{
			sz entry_at = offset + 4 + index * 8;
			uint key_index = bytes::u24_at(self.data, entry_at, self.big)!;
			if (key_index >= self.keys.len) return bytes::INVALID_DATA~;
			char entry_type = bytes::u8_at(self.data, entry_at + 3)!;
			dict.entries.push({ .key = self.keys[key_index], .value = self.value(entry_type, entry_at + 4)! });
		}
		return dict_value(dict);
	}
	return bytes::INVALID_DATA~;
}

<*
 Reads a BYML file. Strings and binary data point into `data`, which must outlive the tree; nodes and tables are
 allocated with `allocator` (an arena: on a fault, what was read so far is not freed, as in Zig).
 @return? bytes::INVALID_DATA
*>
fn Document? load(Allocator allocator, char[] data)
{
	if (data.len < 16) return bytes::INVALID_DATA~;
	bool big;
	if (data[0] == 'Y' && data[1] == 'B')
	{
		big = false;
	}
	else if (data[0] == 'B' && data[1] == 'Y')
	{
		big = true;
	}
	else
	{
		return bytes::INVALID_DATA~;
	}

	BymlReader reader = { .data = data, .big = big, .allocator = allocator };
	ushort raw_version = bytes::u16_at(data, 2)!;
	ushort version = big ? bswap(raw_version) : raw_version;
	reader.keys = reader.string_table(reader.u32_at(4)!)!;
	reader.strings = reader.string_table(reader.u32_at(8)!)!;
	uint root_offset = reader.u32_at(12)!;
	if (root_offset == 0) return { .has_root = false, .root = NULL_VALUE, .version = version, .big_endian = big };
	Value root = reader.node(bytes::u8_at(data, root_offset)!, root_offset)!;
	return { .has_root = true, .root = root, .version = version, .big_endian = big };
}

<*
 Reads a BYML file whose root must be a dictionary.
 @return? bytes::INVALID_DATA
*>
fn Dict*? load_dict(Allocator allocator, char[] data)
{
	Document document = load(allocator, data)!;
	if (!document.has_root || document.root.kind != DICT) return bytes::INVALID_DATA~;
	return document.root.dict;
}

<*
 Overwrites a top-level 32-bit integer (int or uint) in place (same size): returns a patched copy allocated with
 `allocator`. INVALID_DATA when the root isn't a dictionary or has no such integer.
 @return? bytes::INVALID_DATA
*>
fn char[]? patch_root_u32(Allocator allocator, char[] data, String key, uint new_value)
{
	DynamicArenaAllocator key_table_arena;
	key_table_arena.init(allocator, 4096);
	defer key_table_arena.free();

	BymlReader reader = { .data = data, .big = data.len > 1 && data[0] == 'B', .allocator = &key_table_arena };
	reader.keys = reader.string_table(reader.u32_at(4)!)!;
	uint root_offset = reader.u32_at(12)!;
	if (bytes::u8_at(data, root_offset)! != 0xC1) return bytes::INVALID_DATA~;
	uint entry_count = reader.count(root_offset)!;
	for (sz index = 0; index < entry_count; index++)
	{
		sz entry_at = (sz)root_offset + 4 + index * 8;
		uint key_index = bytes::u24_at(data, entry_at, reader.big)!;
		if (key_index < reader.keys.len && reader.keys[key_index] == key)
		{
			// Zig indexes data[entry_at + 3] directly (a crash past the end); here that is INVALID_DATA.
			char entry_type = bytes::u8_at(data, entry_at + 3)!;
			if (entry_type != 0xD1 && entry_type != 0xD3) return bytes::INVALID_DATA~;
			char[] patched = alloc::clone_slice(allocator, data);
			bytes::put_u32(patched, entry_at + 4, reader.big ? bswap(new_value) : new_value);
			return patched;
		}
	}
	return bytes::INVALID_DATA~;
}

// ---------------------------------------------------------------------------------------------------------------------
// Writing

fn char type_of(Value value) @private
{
	switch (value.kind)
	{
		case STRING: return 0xA0;
		case BINARY: return 0xA1;
		case ARRAY: return 0xC0;
		case DICT: return 0xC1;
		case BOOL: return 0xD0;
		case INT: return 0xD1;
		case FLOAT: return 0xD2;
		case UINT: return 0xD3;
		case INT64: return 0xD4;
		case UINT64: return 0xD5;
		case DOUBLE: return 0xD6;
		case NULL: return 0xFF;
	}
}

<* Byte order, then length (Zig's std.mem.order): -1, 0 or 1. The key and string tables are sorted with this. *>
fn int compare_bytes(String* first, String* second) @private
{
	sz shorter = min(first.len, second.len);
	for (sz index = 0; index < shorter; index++)
	{
		char first_byte = (*first)[index];
		char second_byte = (*second)[index];
		if (first_byte != second_byte) return first_byte < second_byte ? -1 : 1;
	}
	if (first.len == second.len) return 0;
	return first.len < second.len ? -1 : 1;
}

<*
 FNV-1a (64-bit), used only to group candidate sub-trees for de-duplication: which identical sub-tree is reused is
 decided by `exact_equals`, so the hash function never shows in the output (Zig used Wyhash).
*>
struct StructuralHasher @private
{
	ulong state;
}

const ulong FNV_OFFSET_BASIS @private = 0xcbf29ce484222325;
const ulong FNV_PRIME @private = 0x100000001b3;

fn void StructuralHasher.update(&self, char[] data)
{
	foreach (byte : data)
	{
		self.state ^= byte;
		self.state *= FNV_PRIME;
	}
}

fn void StructuralHasher.update_u32(&self, uint number)
{
	char[4] number_bytes = bitcast(number, char[4]);
	self.update(&number_bytes);
}

fn void StructuralHasher.update_u64(&self, ulong number)
{
	char[8] number_bytes = bitcast(number, char[8]);
	self.update(&number_bytes);
}

<* A structural hash, equal for values that are `exact_equals` (for de-duplicating identical sub-trees). *>
fn void structural_hash(Value value, StructuralHasher* hasher) @private
{
	hasher.update({ type_of(value) });
	switch (value.kind)
	{
		case STRING: hasher.update(value.string);
		case BINARY: hasher.update(value.binary);
		case BOOL: hasher.update({ value.boolean ? 1 : 0 });
		case INT: hasher.update_u32(bitcast(value.int32, uint));
		case UINT: hasher.update_u32(value.uint32);
		case INT64: hasher.update_u64(bitcast(value.int64, ulong));
		case UINT64: hasher.update_u64(value.uint64);
		case FLOAT: hasher.update_u32(bitcast(value.float32, uint));
		case DOUBLE: hasher.update_u64(bitcast(value.float64, ulong));
		case NULL: break;
		case ARRAY:
			foreach (item : value.array.items) structural_hash(item, hasher);
		case DICT:
			// order-independent: combine the entries' hashes with a (wrapping) sum
			ulong sum = 0;
			foreach (entry : value.dict.entries)
			{
				StructuralHasher entry_hasher = { .state = FNV_OFFSET_BASIS };
				entry_hasher.update(entry.key);
				structural_hash(entry.value, &entry_hasher);
				sum += entry_hasher.state;
			}
			hasher.update_u64(sum);
	}
}

<* An out-of-line value whose 4-byte offset field at `field` is filled in once the value is written. *>
struct PendingValue @private
{
	sz field;
	Value value;
}

<* A container already written at `offset`; `next_with_same_hash` chains the ones with equal hashes (-1 ends it). *>
struct WrittenContainer @private
{
	Value value;
	uint offset;
	sz next_with_same_hash;
}

<* The first and last WrittenContainer (indices) with one hash, so candidates are tried in the order written. *>
struct WrittenChain @private
{
	sz first;
	sz last;
}

alias PendingList @private = List{PendingValue};
alias WrittenList @private = List{WrittenContainer};
alias TableIndexMap @private = HashMap{String, uint};
alias WrittenByHashMap @private = HashMap{ulong, WrittenChain};
alias OffsetByRawMap @private = HashMap{ulong, uint};

struct BymlWriter @private
{
	<* Scratch memory for the writer's own lists and maps (an arena freed when `dump` returns). *>
	Allocator scratch;
	bool big;
	bytes::Buffer out;
	TableIndexMap key_index;
	TableIndexMap string_index;
	PendingList pending;
	WrittenList written;
	WrittenByHashMap written_by_hash;
}

fn void BymlWriter.put32(&self, sz offset, uint number)
{
	self.out.put_u32(offset, self.big ? bswap(number) : number);
}

fn void BymlWriter.append32(&self, uint number)
{
	self.out.append_u32(self.big ? bswap(number) : number);
}

fn void BymlWriter.append24(&self, uint number)
{
	if (self.big)
	{
		self.out.append({ (char)(number >> 16), (char)(number >> 8), (char)number });
	}
	else
	{
		self.out.append({ (char)number, (char)(number >> 8), (char)(number >> 16) });
	}
}

<* Every dictionary key and every string in the tree, into the two index maps (values set later). *>
fn void BymlWriter.collect_keys_and_strings(&self, Value value)
{
	switch (value.kind)
	{
		case DICT:
			foreach (entry : value.dict.entries)
			{
				self.key_index.set(entry.key, 0);
				self.collect_keys_and_strings(entry.value);
			}
		case ARRAY:
			foreach (item : value.array.items) self.collect_keys_and_strings(item);
		case STRING:
			self.string_index.set(value.string, 0);
		default:
			break;
	}
}

<* Writes a string table (type 0xC2); returns its offset (0 when empty). *>
fn uint BymlWriter.string_table(&self, String[] table)
{
	if (table.len == 0) return 0;
	self.out.align_to(4);
	sz start = self.out.len();
	self.out.append_byte(0xC2);
	self.append24((uint)table.len);
	uint text_offset = (uint)(4 + 4 * (table.len + 1));
	foreach (text : table)
	{
		self.append32(text_offset);
		text_offset += (uint)(text.len + 1);
	}
	self.append32(text_offset);
	foreach (text : table)
	{
		self.out.append(text);
		self.out.append_byte(0);
	}
	return (uint)start;
}

<* Writes an inline value (or a zero placeholder for out-of-line data, queued in `pending`). *>
fn void BymlWriter.inline_value(&self, Value value)
{
	switch (value.kind)
	{
		case BOOL: self.append32(value.boolean ? 1 : 0);
		case INT: self.append32(bitcast(value.int32, uint));
		case FLOAT: self.append32(bitcast(value.float32, uint));
		case UINT: self.append32(value.uint32);
		// every string was collected into the table before writing, so the lookup can't fail
		case STRING: self.append32(self.string_index.get(value.string)!!);
		case NULL: self.append32(0);
		default:
			self.pending.push({ .field = self.out.len(), .value = value });
			self.append32(0);
	}
}

<*
 Writes an array or dictionary node; returns its offset. Dictionary entries are written sorted by key index with a
 stable sort (Zig's std.mem.sort is stable, which matters only for a dictionary with a repeated key). Insertion sort:
 dictionaries read from game files are already sorted, which makes it linear.
*>
fn uint BymlWriter.container(&self, Value value)
{
	self.out.align_to(4);
	uint start = (uint)self.out.len();
	switch (value.kind)
	{
		case ARRAY:
			self.out.append_byte(0xC0);
			self.append24((uint)value.array.items.len());
			foreach (item : value.array.items) self.out.append_byte(type_of(item));
			self.out.align_to(4);
			foreach (item : value.array.items) self.inline_value(item);
		case DICT:
			Entry[] sorted = alloc::clone_slice(self.scratch, value.dict.entries.array_view());
			uint[] sorted_key_indices = alloc::new_array(self.scratch, uint, sorted.len);
			for (sz index = 0; index < sorted.len; index++)
			{
				Entry entry = sorted[index];
				uint entry_key_index = self.key_index.get(entry.key)!!;
				sz insert_at = index;
				while (insert_at > 0 && sorted_key_indices[insert_at - 1] > entry_key_index)
				{
					sorted[insert_at] = sorted[insert_at - 1];
					sorted_key_indices[insert_at] = sorted_key_indices[insert_at - 1];
					insert_at--;
				}
				sorted[insert_at] = entry;
				sorted_key_indices[insert_at] = entry_key_index;
			}
			self.out.append_byte(0xC1);
			self.append24((uint)sorted.len);
			foreach (index, entry : sorted)
			{
				self.append24(sorted_key_indices[index]);
				self.out.append_byte(type_of(entry.value));
				self.inline_value(entry.value);
			}
		default:
			unreachable("only arrays and dictionaries are containers");
	}
	return start;
}

<* The offset of an identical container already written, else writes it. *>
fn uint BymlWriter.shared_container(&self, Value value)
{
	StructuralHasher hasher = { .state = FNV_OFFSET_BASIS };
	structural_hash(value, &hasher);
	ulong value_hash = hasher.state;
	if (try chain = self.written_by_hash.get(value_hash))
	{
		for (sz candidate = chain.first; candidate >= 0; candidate = self.written[candidate].next_with_same_hash)
		{
			WrittenContainer written = self.written[candidate];
			if (written.value.exact_equals(value)) return written.offset;
		}
	}
	uint offset = self.container(value);
	sz new_index = self.written.len();
	self.written.push({ .value = value, .offset = offset, .next_with_same_hash = -1 });
	// `container` doesn't touch this map, but look the chain up again anyway rather than hold a reference across it
	if (try WrittenChain* chain = self.written_by_hash.get_ref(value_hash))
	{
		self.written.get_ref(chain.last).next_with_same_hash = new_index;
		chain.last = new_index;
	}
	else
	{
		self.written_by_hash.set(value_hash, { .first = new_index, .last = new_index });
	}
	return offset;
}

<* The keys of `index_map`, sorted by their bytes, with each one's position stored back as its index. *>
fn String[] sorted_table(TableIndexMap* index_map, Allocator scratch) @private
{
	String[] table = index_map.keys(scratch);
	sort::quicksort(table, &compare_bytes);
	foreach (position, text : table) index_map.set(text, (uint)position);
	return table;
}

<*
 Writes a tree as BYML (little-endian unless `big_endian`); `root` null writes a file without a root. Identical
 sub-trees are written once, as Nintendo's tools do; children follow their parents breadth-first. Returns bytes
 allocated with `allocator` (free with `alloc::free(allocator, result)`). INVALID_DATA when the root is not an array
 or a dictionary.
 @return? bytes::INVALID_DATA
*>
fn char[]? dump(Allocator allocator, Value* root, ushort version, bool big_endian)
{
	DynamicArenaAllocator scratch_arena;
	scratch_arena.init(allocator, 64 * 1024);
	defer scratch_arena.free();
	Allocator scratch = &scratch_arena;

	BymlWriter writer = { .scratch = scratch, .big = big_endian };
	writer.out.init(allocator);
	defer catch writer.out.free();
	writer.key_index.init(scratch);
	writer.string_index.init(scratch);
	writer.pending.init(scratch);
	writer.written.init(scratch);
	writer.written_by_hash.init(scratch);

	// key and string tables, sorted by their bytes
	if (root) writer.collect_keys_and_strings(*root);
	String[] keys = sorted_table(&writer.key_index, scratch);
	String[] strings = sorted_table(&writer.string_index, scratch);

	writer.out.append_zeros(16);
	uint key_table = writer.string_table(keys);
	uint string_table = writer.string_table(strings);

	uint root_offset = 0;
	if (root)
	{
		if (root.kind != ARRAY && root.kind != DICT) return bytes::INVALID_DATA~;
		root_offset = writer.container(*root);
	}

	// breadth-first: containers and binary data, then the 64-bit values
	PendingList deferred;
	deferred.init(scratch);
	for (sz index = 0; index < writer.pending.len(); index++)
	{
		PendingValue pending = writer.pending[index];
		uint offset;
		switch (pending.value.kind)
		{
			case ARRAY:
			case DICT:
				offset = writer.shared_container(pending.value);
			case BINARY:
				writer.out.align_to(4);
				offset = (uint)writer.out.len();
				writer.append32((uint)pending.value.binary.len);
				writer.out.append(pending.value.binary);
			default:
				deferred.push(pending);
				continue;
		}
		writer.put32(pending.field, offset);
	}

	// 64-bit values, each distinct one (by type and bits) written once
	OffsetByRawMap int64_offsets;
	OffsetByRawMap uint64_offsets;
	OffsetByRawMap double_offsets;
	int64_offsets.init(scratch);
	uint64_offsets.init(scratch);
	double_offsets.init(scratch);
	foreach (pending : deferred)
	{
		ulong raw;
		OffsetByRawMap* offsets_of_type;
		switch (pending.value.kind)
		{
			case INT64:
				raw = bitcast(pending.value.int64, ulong);
				offsets_of_type = &int64_offsets;
			case UINT64:
				raw = pending.value.uint64;
				offsets_of_type = &uint64_offsets;
			case DOUBLE:
				raw = bitcast(pending.value.float64, ulong);
				offsets_of_type = &double_offsets;
			default:
				unreachable("only 64-bit values are deferred");
		}
		uint offset;
		if (try known_offset = offsets_of_type.get(raw))
		{
			offset = known_offset;
		}
		else
		{
			writer.out.align_to(8);
			offset = (uint)writer.out.len();
			writer.out.append_u64(big_endian ? bswap(raw) : raw);
			offsets_of_type.set(raw, offset);
		}
		writer.put32(pending.field, offset);
	}
	writer.out.align_to(4);

	char[] header = writer.out.bytes();
	if (big_endian)
	{
		header[0] = 'B';
		header[1] = 'Y';
		header[2] = (char)(version >> 8);
		header[3] = (char)version;
	}
	else
	{
		header[0] = 'Y';
		header[1] = 'B';
		header[2] = (char)version;
		header[3] = (char)(version >> 8);
	}
	writer.put32(4, key_table);
	writer.put32(8, string_table);
	writer.put32(12, root_offset);
	return writer.out.to_owned_slice();
}

<*
 Writes a tree as little-endian BYML version 7 (what most patches write).
 @return? bytes::INVALID_DATA
*>
fn char[]? dump_default(Allocator allocator, Value root) => dump(allocator, &root, 7, false);
