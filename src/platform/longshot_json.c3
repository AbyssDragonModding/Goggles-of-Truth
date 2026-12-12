// JSON for the Longshot files (builds.json, settings.json, profile.json, stable-saves-v1.json): the part of Zig's
// std.json that src/platform/longshot.zig used, ported so the files read and write exactly as the Zig version did.
//
// Why not std::encoding::json: Zig keeps an object's fields in file order (an array hash map) and writes them back in
// that order, keeps integers as integers (1 stays "1", never "1.0"), and refuses anything RFC 8259 doesn't allow
// (comments, trailing commas, a byte-order mark, broken UTF-8, duplicate field names). C3's reader accepts JSONC,
// keeps numbers as doubles and objects in a hash map, so profile.json would come back reordered and changed.
//
// MEMORY: as Zig's arena use (`parseFromSliceLeaky`), nothing is freed piecewise. Every value, string and list is
// allocated with the allocator given to `parse_json` / `read_json`: pass `tmem` inside a `@pool()` (or an arena), and
// don't open an inner `@pool` between parsing and use.
module goggles::platform::longshot;
import std::collections::list, std::core::string, std::io, libc;
import goggles::core::fs;

// The value of a field that isn't there (`JsonObject.get`), or of `json_string` for a field that isn't a string.
excuse JSON_FIELD_MISSING;
// The text isn't JSON Zig's std.json would read (or the file couldn't be read): `read_json` / `parse_json`.
excuse NOT_JSON;

<* Which kind of value a `JsonValue` is (Zig: the tags of std.json.Value). *>
enum JsonKind : char
{
	NULL,
	BOOL,
	// A whole number that fits in a long (no '.', 'e' or 'E' in the text, and not "-0").
	INTEGER,
	// Any other finite number.
	FLOAT,
	// A number kept as its text: a whole number too big for a long, or one that overflows a double ("1e400").
	NUMBER_STRING,
	STRING,
	ARRAY,
	OBJECT,
}

alias JsonValueList = List{JsonValue};
alias JsonMemberList = List{JsonMember};

<* One JSON value (Zig: std.json.Value). Arrays and objects are pointers, so a copy of the value shares them. *>
struct JsonValue
{
	JsonKind kind;
	union
	{
		bool boolean;
		long integer;
		double float_number;
		// STRING: the decoded text; NUMBER_STRING: the number exactly as written.
		String string;
		JsonArray* array;
		JsonObject* object;
	}
}

<* A JSON array (Zig: std.json.Array). *>
struct JsonArray
{
	JsonValueList items;
}

<* One field of a JSON object. *>
struct JsonMember
{
	String name;
	JsonValue value;
}

<*
 A JSON object (Zig: std.json.ObjectMap): its fields in file order. A field set again keeps its place; a new field
 goes last, as in Zig's array hash map. Lookups compare names byte for byte.
*>
struct JsonObject
{
	JsonMemberList members;
}

// ---------------------------------------------------------------------------------------------------------------------
// Building and reading values
// ---------------------------------------------------------------------------------------------------------------------

fn JsonValue json_null() => { .kind = NULL };
fn JsonValue json_bool(bool value) => { .kind = BOOL, .boolean = value };
fn JsonValue json_integer(long value) => { .kind = INTEGER, .integer = value };
fn JsonValue json_text(String text) => { .kind = STRING, .string = text };

<* A new empty array, allocated with `allocator`. *>
fn JsonValue json_empty_array(Allocator allocator)
{
	JsonArray* array = alloc::new(allocator, JsonArray);
	array.items.init(allocator, 4);
	return { .kind = ARRAY, .array = array };
}

<* A new empty object, allocated with `allocator`. *>
fn JsonValue json_empty_object(Allocator allocator)
{
	JsonObject* object = alloc::new(allocator, JsonObject);
	object.members.init(allocator, 4);
	return { .kind = OBJECT, .object = object };
}

<* How many values the array holds. *>
fn sz JsonArray.len(&self) @operator(len) => self.items.len();

<* The value at `index`. *>
fn JsonValue JsonArray.get(&self, sz index) @operator([]) => self.items[index];

<* A pointer to the value at `index`, to change it in place. *>
fn JsonValue* JsonArray.get_ref(&self, sz index) @operator(&[]) => &self.items[index];

<* Adds a value at the end (Zig: `Array.append`). *>
fn void JsonArray.push(&self, JsonValue value) => self.items.push(value);

<* How many fields the object has. *>
fn sz JsonObject.len(&self) @operator(len) => self.members.len();

<* The field `name`'s value; JSON_FIELD_MISSING when there is none (Zig: `ObjectMap.get`, null). *>
fn JsonValue? JsonObject.get(&self, String name)
{
	foreach (member : self.members) if (member.name == name) return member.value;
	return JSON_FIELD_MISSING~;
}

<* A pointer to the field `name`'s value, to change it in place; JSON_FIELD_MISSING when there is none (Zig: `getPtr`). *>
fn JsonValue*? JsonObject.get_ref(&self, String name)
{
	foreach (&member : self.members) if (member.name == name) return &member.value;
	return JSON_FIELD_MISSING~;
}

<*
 Sets field `name` (Zig: `ObjectMap.put`): an existing field keeps its place, a new one goes last. The name is not
 copied: it must live as long as the object (allocate it with the object's allocator, or use a literal).
*>
fn void JsonObject.put(&self, String name, JsonValue value)
{
	if (try existing_value = self.get_ref(name))
	{
		*existing_value = value;
		return;
	}
	self.members.push({ .name = name, .value = value });
}

<* The field `name` of `object` when it is a string (Zig: longshot's `jsonString`); JSON_FIELD_MISSING otherwise. *>
fn String? json_string(JsonObject* object, String name)
{
	JsonValue value = object.get(name)!;
	if (value.kind != STRING) return JSON_FIELD_MISSING~;
	return value.string;
}

<*
 A JSON file read and parsed (Zig: longshot's `readJson`). NOT_JSON when the file can't be read or isn't JSON, as
 Zig returned null for both. Everything is allocated with `allocator` (see MEMORY at the top of this file).
*>
fn JsonValue? read_json(Allocator allocator, String path)
{
	char[]? data = fs::read_all(allocator, path);
	if (catch data) return NOT_JSON~;
	return parse_json(allocator, (String)data);
}

// ---------------------------------------------------------------------------------------------------------------------
// Parsing (Zig: std.json.parseFromSliceLeaky(std.json.Value, ...) with the default options)
// ---------------------------------------------------------------------------------------------------------------------

<* An array or object still being read, with the name of the field whose value comes next (objects only). *>
struct OpenJsonContainer @local
{
	JsonValue container;
	String pending_field_name;
}

struct JsonReader @local
{
	Allocator allocator;
	String text;
	sz position;
}

<*
 The JSON value in `text`, read as Zig's std.json reads a `std.json.Value` with the default options: RFC 8259 only,
 white space being space, tab, CR and LF; strings must be valid UTF-8 with no control characters, and a \u escape of
 a surrogate half must be a complete pair; a repeated field name in one object is an error; nothing may follow the
 value. Numbers: see JsonKind. NOT_JSON on any of these. Everything is allocated with `allocator`; strings without
 escapes are copied too (Zig: `.alloc_always`), so the result doesn't point into `text`.

 Nested values are read with a list of open containers rather than recursion, as Zig's reader did, so deep nesting
 can't overflow the stack.
*>
fn JsonValue? parse_json(Allocator allocator, String text)
{
	JsonReader reader = { .allocator = allocator, .text = text };
	List{OpenJsonContainer} open_containers;
	open_containers.init(allocator, 8);
	defer open_containers.free();

	reader.skip_white_space();
	while (true)
	{
		// Read one value, or open a container and go on to its first value.
		JsonValue completed_value;
		char first_char = reader.peek()!;
		switch (first_char)
		{
			case '{':
				reader.position++;
				reader.skip_white_space();
				if (reader.peek()! == '}')
				{
					reader.position++;
					completed_value = json_empty_object(allocator);
				}
				else
				{
					String first_field_name = reader.read_field_name()!;
					open_containers.push({ .container = json_empty_object(allocator), .pending_field_name = first_field_name });
					continue;
				}
			case '[':
				reader.position++;
				reader.skip_white_space();
				if (reader.peek()! == ']')
				{
					reader.position++;
					completed_value = json_empty_array(allocator);
				}
				else
				{
					open_containers.push({ .container = json_empty_array(allocator) });
					continue;
				}
			case '"':
				completed_value = json_text(reader.read_string()!);
			case 't':
				reader.expect_word("true")!;
				completed_value = json_bool(true);
			case 'f':
				reader.expect_word("false")!;
				completed_value = json_bool(false);
			case 'n':
				reader.expect_word("null")!;
				completed_value = json_null();
			case '-':
			case '0'..'9':
				completed_value = reader.read_number()!;
			default:
				return NOT_JSON~;
		}

		// Put the value into its container; a container closed by it is itself a completed value of the one around it.
		while (true)
		{
			if (open_containers.is_empty())
			{
				reader.skip_white_space();
				if (reader.position != text.len) return NOT_JSON~;
				return completed_value;
			}
			OpenJsonContainer* innermost = &open_containers[open_containers.len() - 1];
			reader.skip_white_space();
			char next_char = reader.next()!;
			if (innermost.container.kind == OBJECT)
			{
				JsonObject* object = innermost.container.object;
				// why: Zig's default `duplicate_field_behavior` is .@"error"
				if (@ok(object.get(innermost.pending_field_name))) return NOT_JSON~;
				object.members.push({ .name = innermost.pending_field_name, .value = completed_value });
				if (next_char == '}')
				{
					completed_value = innermost.container;
					(void)open_containers.pop();
					continue;
				}
				if (next_char != ',') return NOT_JSON~;
				reader.skip_white_space();
				innermost.pending_field_name = reader.read_field_name()!;
				break;
			}
			innermost.container.array.push(completed_value);
			if (next_char == ']')
			{
				completed_value = innermost.container;
				(void)open_containers.pop();
				continue;
			}
			if (next_char != ',') return NOT_JSON~;
			reader.skip_white_space();
			break;
		}
	}
}

fn void JsonReader.skip_white_space(&self)
{
	while (self.position < self.text.len)
	{
		switch (self.text[self.position])
		{
			case ' ':
			case '\t':
			case '\r':
			case '\n':
				self.position++;
			default:
				return;
		}
	}
}

fn char? JsonReader.peek(&self)
{
	if (self.position >= self.text.len) return NOT_JSON~;
	return self.text[self.position];
}

fn char? JsonReader.next(&self)
{
	char c = self.peek()!;
	self.position++;
	return c;
}

fn void? JsonReader.expect_word(&self, String word)
{
	if (self.text.len - self.position < word.len) return NOT_JSON~;
	if (self.text[self.position:word.len] != word) return NOT_JSON~;
	self.position += word.len;
}

<* A field name and its ':' (white space around both skipped), the reader then at the field's value. *>
fn String? JsonReader.read_field_name(&self)
{
	if (self.peek()! != '"') return NOT_JSON~;
	String name = self.read_string()!;
	self.skip_white_space();
	if (self.next()! != ':') return NOT_JSON~;
	self.skip_white_space();
	return name;
}

fn int hex_digit_value(char c) @local
{
	switch (c)
	{
		case '0'..'9': return c - '0';
		case 'a'..'f': return c - 'a' + 10;
		case 'A'..'F': return c - 'A' + 10;
		default: return -1;
	}
}

<* The 4 hex digits after "\u". *>
fn uint? JsonReader.read_four_hex_digits(&self)
{
	if (self.text.len - self.position < 4) return NOT_JSON~;
	uint code_unit = 0;
	for (sz i = 0; i < 4; i++)
	{
		int digit = hex_digit_value(self.text[self.position + i]);
		if (digit < 0) return NOT_JSON~;
		code_unit = code_unit << 4 | (uint)digit;
	}
	self.position += 4;
	return code_unit;
}

<* Writes a code point (at most 0x10FFFF, never a surrogate half) as UTF-8. *>
fn void append_utf8(DString* text, uint code_point) @local
{
	if (code_point < 0x80)
	{
		text.append_char((char)code_point);
	}
	else if (code_point < 0x800)
	{
		text.append_char((char)(0xC0 | (code_point >> 6)));
		text.append_char((char)(0x80 | (code_point & 0x3F)));
	}
	else if (code_point < 0x10000)
	{
		text.append_char((char)(0xE0 | (code_point >> 12)));
		text.append_char((char)(0x80 | ((code_point >> 6) & 0x3F)));
		text.append_char((char)(0x80 | (code_point & 0x3F)));
	}
	else
	{
		text.append_char((char)(0xF0 | (code_point >> 18)));
		text.append_char((char)(0x80 | ((code_point >> 12) & 0x3F)));
		text.append_char((char)(0x80 | ((code_point >> 6) & 0x3F)));
		text.append_char((char)(0x80 | (code_point & 0x3F)));
	}
}

<*
 How many bytes the UTF-8 sequence starting at `index` takes, checked as Zig's JSON scanner checks it (no overlong
 forms, no encoded surrogate halves, nothing past 0x10FFFF); NOT_JSON when it is broken.
*>
fn sz? utf8_sequence_length_checked(String text, sz index) @local
{
	char lead = text[index];
	sz length;
	char second_low = 0x80;
	char second_high = 0xBF;
	switch (lead)
	{
		case 0xC2..0xDF: length = 2;
		case 0xE0: length = 3; second_low = 0xA0;
		case 0xE1..0xEC:
		case 0xEE..0xEF: length = 3;
		case 0xED: length = 3; second_high = 0x9F;
		case 0xF0: length = 4; second_low = 0x90;
		case 0xF1..0xF3: length = 4;
		case 0xF4: length = 4; second_high = 0x8F;
		default: return NOT_JSON~;
	}
	if (text.len - index < length) return NOT_JSON~;
	if (text[index + 1] < second_low || text[index + 1] > second_high) return NOT_JSON~;
	for (sz i = 2; i < length; i++)
	{
		if (text[index + i] < 0x80 || text[index + i] > 0xBF) return NOT_JSON~;
	}
	return length;
}

<* A string (the reader at its opening quote), escapes decoded, copied into the reader's allocator. *>
fn String? JsonReader.read_string(&self) => @pool()
{
	self.position++;
	DString decoded;
	decoded.tinit(16);
	while (true)
	{
		char c = self.next()!;
		switch (c)
		{
			case '"':
				return decoded.copy_str(self.allocator);
			case '\\':
				char escape = self.next()!;
				switch (escape)
				{
					case '"': decoded.append_char('"');
					case '\\': decoded.append_char('\\');
					case '/': decoded.append_char('/');
					case 'b': decoded.append_char(0x08);
					case 'f': decoded.append_char(0x0C);
					case 'n': decoded.append_char('\n');
					case 'r': decoded.append_char('\r');
					case 't': decoded.append_char('\t');
					case 'u':
						uint code_unit = self.read_four_hex_digits()!;
						// a low half alone is an error; a high half must be followed by "\u" and a low half
						if (code_unit >= 0xDC00 && code_unit <= 0xDFFF) return NOT_JSON~;
						if (code_unit >= 0xD800 && code_unit <= 0xDBFF)
						{
							if (self.next()! != '\\' || self.next()! != 'u') return NOT_JSON~;
							uint low_half = self.read_four_hex_digits()!;
							if (low_half < 0xDC00 || low_half > 0xDFFF) return NOT_JSON~;
							code_unit = 0x10000 + ((code_unit - 0xD800) << 10) + (low_half - 0xDC00);
						}
						append_utf8(&decoded, code_unit);
					default:
						return NOT_JSON~;
				}
			case 0x00..0x1F:
				return NOT_JSON~;
			default:
				if (c < 0x80)
				{
					decoded.append_char(c);
					break;
				}
				sz start = self.position - 1;
				sz length = utf8_sequence_length_checked(self.text, start)!;
				decoded.append(self.text[start:length]);
				self.position = start + length;
		}
	}
}

fn bool is_ascii_digit(char c) @private @inline => c >= '0' && c <= '9';

<*
 A number (Zig's grammar: -?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?), then turned into a value as Zig's
 `Value.parseFromNumberSlice` does: no '.', 'e' or 'E' and not "-0" -> INTEGER, or NUMBER_STRING when it overflows a
 long; anything else -> FLOAT, or NUMBER_STRING when it isn't finite as a double.
*>
fn JsonValue? JsonReader.read_number(&self)
{
	String text = self.text;
	sz start = self.position;
	sz i = start;
	if (text[i] == '-') i++;
	if (i >= text.len || !is_ascii_digit(text[i])) return NOT_JSON~;
	if (text[i] == '0')
	{
		i++;
	}
	else
	{
		while (i < text.len && is_ascii_digit(text[i])) i++;
	}
	if (i < text.len && text[i] == '.')
	{
		i++;
		if (i >= text.len || !is_ascii_digit(text[i])) return NOT_JSON~;
		while (i < text.len && is_ascii_digit(text[i])) i++;
	}
	if (i < text.len && (text[i] == 'e' || text[i] == 'E'))
	{
		i++;
		if (i < text.len && (text[i] == '+' || text[i] == '-')) i++;
		if (i >= text.len || !is_ascii_digit(text[i])) return NOT_JSON~;
		while (i < text.len && is_ascii_digit(text[i])) i++;
	}
	self.position = i;
	String number_text = text[start:i - start].copy(self.allocator);

	bool looks_like_integer = number_text != "-0";
	foreach (c : number_text) if (c == '.' || c == 'e' || c == 'E') looks_like_integer = false;
	if (looks_like_integer)
	{
		if (try long integer = parse_whole_number(number_text)) return json_integer(integer);
		return { .kind = NUMBER_STRING, .string = number_text };
	}
	double float_number = libc::strtod(number_text.zstr_copy(self.allocator), null);
	// why: x - x is 0 only for a finite x (NaN and infinities give NaN)
	if (float_number - float_number != 0)
	{
		return { .kind = NUMBER_STRING, .string = number_text };
	}
	return { .kind = FLOAT, .float_number = float_number };
}

<* "-?[0-9]+" as a long; NOT_JSON when it overflows (Zig: parseInt(i64), error.Overflow). *>
fn long? parse_whole_number(String text) @local
{
	bool negative = text[0] == '-';
	// accumulate as a negative number so long::min fits
	long value = 0;
	for (sz i = negative ? 1 : 0; i < text.len; i++)
	{
		long digit = (long)(text[i] - '0');
		if (value < (long::min + digit) / 10) return NOT_JSON~;
		value = value * 10 - digit;
	}
	if (!negative)
	{
		if (value == long::min) return NOT_JSON~;
		return -value;
	}
	return value;
}

// ---------------------------------------------------------------------------------------------------------------------
// Writing (Zig: std.json.Stringify)
// ---------------------------------------------------------------------------------------------------------------------

<*
 `text` as a JSON string, quotes included (Zig: `encodeJsonString` without escape_unicode, what `std.json.fmt` and
 Stringify write): '"', '\' and bytes below 0x20 escaped (\b \f \n \r \t, else \u00xx), every other byte as it is.
*>
fn void append_json_string(DString* out, String text)
{
	out.append_char('"');
	foreach (c : text)
	{
		switch (c)
		{
			case '\\': out.append("\\\\");
			case '"': out.append("\\\"");
			case 0x08: out.append("\\b");
			case 0x0C: out.append("\\f");
			case '\n': out.append("\\n");
			case '\r': out.append("\\r");
			case '\t': out.append("\\t");
			case 0x00..0x07:
			case 0x0B:
			case 0x0E..0x1F:
				out.appendf("\\u%04x", (int)c);
			default:
				out.append_char(c);
		}
	}
	out.append_char('"');
}

<*
 A double as Zig's `{}` prints an f64 (what Stringify writes for a float): the shortest digits that read back as the
 same double, in plain decimal notation however large or small ("1e21" -> "1000000000000000000000", 1e-7 ->
 "0.0000001"), "-0" for negative zero. Only finite values reach here (others stay NUMBER_STRING).

 The digits: the first precision from 1 to 17 whose correctly rounded "%.*e" reads back as the same double. That is
 the shortest round-trip form Zig's Ryu finds, and the closest of that length.
*>
fn void append_zig_float(DString* out, double value)
{
	if (value == 0)
	{
		out.append(1 / value < 0 ? "-0" : "0");
		return;
	}
	char[40] scientific_buffer;
	ZString scientific;
	for (CInt significant_digits = 1; significant_digits <= 17; significant_digits++)
	{
		libc::snprintf(&scientific_buffer, scientific_buffer.len, "%.*e", significant_digits - 1, value);
		scientific = (ZString)&scientific_buffer;
		if (libc::strtod(scientific, null) == value) break;
	}
	// "-d.ddde+XX": split into sign, digits and exponent
	String scientific_text = scientific.str_view();
	sz index = 0;
	if (scientific_text[0] == '-')
	{
		out.append_char('-');
		index = 1;
	}
	char[20] digits;
	sz digit_count = 0;
	while (scientific_text[index] != 'e')
	{
		if (scientific_text[index] != '.') digits[digit_count++] = scientific_text[index];
		index++;
	}
	index++;
	bool negative_exponent = scientific_text[index] == '-';
	index++;
	long exponent = 0;
	while (index < scientific_text.len) exponent = exponent * 10 + (long)(scientific_text[index++] - '0');
	if (negative_exponent) exponent = -exponent;
	while (digit_count > 1 && digits[digit_count - 1] == '0') digit_count--;

	// the value is 0.d1d2...dn * 10^(exponent + 1)
	long point_position = exponent + 1;
	if (point_position <= 0)
	{
		out.append("0.");
		for (long i = 0; i < -point_position; i++) out.append_char('0');
		out.append(digits[:digit_count]);
	}
	else if (point_position >= digit_count)
	{
		out.append(digits[:digit_count]);
		for (long i = (long)digit_count; i < point_position; i++) out.append_char('0');
	}
	else
	{
		out.append(digits[:point_position]);
		out.append_char('.');
		out.append(digits[point_position:digit_count - point_position]);
	}
}

fn void append_indentation(DString* out, sz depth) @local
{
	out.append_char('\n');
	for (sz i = 0; i < depth * 2; i++) out.append_char(' ');
}

<*
 `value` written as Zig's `Stringify.valueAlloc(..., .{ .whitespace = .indent_2 })` writes a std.json.Value: two
 spaces a level, `"name": value`, an empty array or object as "[]" / "{}", no newline at the end.
*>
fn void append_json_indented(DString* out, JsonValue value, sz depth = 0)
{
	switch (value.kind)
	{
		case NULL: out.append("null");
		case BOOL: out.append(value.boolean ? "true" : "false");
		case INTEGER: out.appendf("%d", value.integer);
		case FLOAT: append_zig_float(out, value.float_number);
		case NUMBER_STRING: out.append(value.string);
		case STRING: append_json_string(out, value.string);
		case ARRAY:
			out.append_char('[');
			foreach (i, item : value.array.items)
			{
				if (i > 0) out.append_char(',');
				append_indentation(out, depth + 1);
				append_json_indented(out, item, depth + 1);
			}
			if (value.array.len() > 0) append_indentation(out, depth);
			out.append_char(']');
		case OBJECT:
			out.append_char('{');
			foreach (i, member : value.object.members)
			{
				if (i > 0) out.append_char(',');
				append_indentation(out, depth + 1);
				append_json_string(out, member.name);
				out.append(": ");
				append_json_indented(out, member.value, depth + 1);
			}
			if (value.object.len() > 0) append_indentation(out, depth);
			out.append_char('}');
	}
}

<* `value` as indented JSON text (see append_json_indented), allocated with `allocator`. *>
fn String json_indented_text(Allocator allocator, JsonValue value) => @pool()
{
	DString out;
	out.tinit(256);
	append_json_indented(&out, value);
	return out.copy_str(allocator);
}
