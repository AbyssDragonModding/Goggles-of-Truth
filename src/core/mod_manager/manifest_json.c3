// The JSON side of the Mod Manager's records (manifest.c3): what Zig's std.json did for manifest.zig, on the documents
// it used. Reading follows Zig 0.17.1's `std.json.parseFromSliceLeaky(Document, ..., .{ .ignore_unknown_fields = true })`
// for these document types exactly (which texts are accepted, and the values read); writing follows
// `std.json.Stringify.valueAlloc(..., .{ .whitespace = .indent_2 })`.
module goggles::core::mod_manager::manifest;
import std::collections::list;

// ---------------------------------------------------------------------------------------------------------------------
// Reading: a strict RFC 8259 reader (Zig's std.json.Scanner rules) with Zig's typed-parse rules on top
// ---------------------------------------------------------------------------------------------------------------------
//
// Zig's typed parse, for the field types these documents have:
//   - a struct: a JSON object. A known field given twice is an error (default `duplicate_field_behavior`); unknown
//     fields are skipped (still checked as JSON); a field with no default value that is missing is an error.
//   - `[]const u8`: a JSON string, or a JSON array of numbers 0..255 (what Stringify writes for text that isn't UTF-8).
//   - `u32` / `u8`: a JSON number, or a JSON string holding a number (see `unsigned_from_json_number_text`).
//   - `bool`: `true` or `false` only.
//   - a slice of structs: a JSON array.
// Nothing may follow the document but white space. Every refusal is INVALID_MANIFEST (Zig: error.InvalidManifest).

struct JsonDocumentReader @private
{
	String text;
	sz position;
}

fn void JsonDocumentReader.skip_white_space(&self)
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

<* The next character after white space, not taken. *>
fn char? JsonDocumentReader.peek_after_white_space(&self)
{
	self.skip_white_space();
	if (self.position >= self.text.len) return INVALID_MANIFEST~;
	return self.text[self.position];
}

<* The next character after white space, taken. *>
fn char? JsonDocumentReader.take_after_white_space(&self)
{
	char c = self.peek_after_white_space()!;
	self.position++;
	return c;
}

fn void? JsonDocumentReader.expect_char(&self, char expected)
{
	if (self.take_after_white_space()! != expected) return INVALID_MANIFEST~;
}

fn void? JsonDocumentReader.expect_end_of_document(&self)
{
	self.skip_white_space();
	if (self.position != self.text.len) return INVALID_MANIFEST~;
}

fn void? JsonDocumentReader.expect_word(&self, String word)
{
	self.skip_white_space();
	if (self.text.len - self.position < word.len) return INVALID_MANIFEST~;
	if (self.text[self.position:word.len] != word) return INVALID_MANIFEST~;
	self.position += word.len;
	// why: Zig's scanner reads "truex" as the literal "true" followed by a stray character; that stray character is
	// refused by whatever reads next (a ',' / '}' / ']' / end of document is expected), so nothing to check here
}

<*
 The next field of an object whose '{' was taken: true and its name (decoded, in `tmem`) with the reader at its value,
 or false when the object ends ('}' taken). `is_first_field` is true until the first field was read.
*>
fn bool? JsonDocumentReader.next_field(&self, bool* is_first_field, String* field_name)
{
	char c = self.take_after_white_space()!;
	if (c == '}') return false;
	if (*is_first_field)
	{
		*is_first_field = false;
	}
	else
	{
		if (c != ',') return INVALID_MANIFEST~;
		c = self.take_after_white_space()!;
	}
	if (c != '"') return INVALID_MANIFEST~;
	self.position--;
	*field_name = self.read_string()!;
	self.expect_char(':')!;
	return true;
}

<* Whether another item of an array whose '[' was taken follows (the reader then at it), or the array ends (']' taken). *>
fn bool? JsonDocumentReader.next_item(&self, bool* is_first_item)
{
	if (*is_first_item)
	{
		*is_first_item = false;
		if (self.peek_after_white_space()! != ']') return true;
		self.position++;
		return false;
	}
	char c = self.take_after_white_space()!;
	if (c == ']') return false;
	if (c != ',') return INVALID_MANIFEST~;
	return true;
}

fn int hex_digit_value(char c) @private
{
	switch (c)
	{
		case '0'..'9': return c - '0';
		case 'a'..'f': return c - 'a' + 10;
		case 'A'..'F': return c - 'A' + 10;
		default: return -1;
	}
}

fn uint? JsonDocumentReader.read_four_hex_digits(&self)
{
	if (self.text.len - self.position < 4) return INVALID_MANIFEST~;
	uint code_unit = 0;
	for (sz i = 0; i < 4; i++)
	{
		int digit = hex_digit_value(self.text[self.position + i]);
		if (digit < 0) return INVALID_MANIFEST~;
		code_unit = code_unit << 4 | (uint)digit;
	}
	self.position += 4;
	return code_unit;
}

fn void append_utf8(DString* text, uint code_point) @private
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
 The length of the UTF-8 sequence at `index` when it is well formed as Zig checks it (no overlong forms, no encoded
 surrogate halves, nothing past 0x10FFFF), else 0. The same rule serves Zig's JSON scanner and
 `std.unicode.utf8ValidateSlice`.
*>
fn sz utf8_sequence_length(String text, sz index) @private
{
	char lead = text[index];
	if (lead < 0x80) return 1;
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
		default: return 0;
	}
	if (text.len - index < length) return 0;
	if (text[index + 1] < second_low || text[index + 1] > second_high) return 0;
	for (sz i = 2; i < length; i++)
	{
		if (text[index + i] < 0x80 || text[index + i] > 0xBF) return 0;
	}
	return length;
}

<* Zig's `std.unicode.utf8ValidateSlice`. *>
fn bool is_valid_utf8(String text) @private
{
	sz index = 0;
	while (index < text.len)
	{
		sz length = utf8_sequence_length(text, index);
		if (length == 0) return false;
		index += length;
	}
	return true;
}

<* A JSON string (after white space), escapes decoded, in `tmem`. *>
fn String? JsonDocumentReader.read_string(&self)
{
	if (self.peek_after_white_space()! != '"') return INVALID_MANIFEST~;
	self.position++;
	DString decoded;
	decoded.tinit(16);
	while (true)
	{
		if (self.position >= self.text.len) return INVALID_MANIFEST~;
		char c = self.text[self.position++];
		switch (c)
		{
			case '"':
				return decoded.str_view();
			case '\\':
				if (self.position >= self.text.len) return INVALID_MANIFEST~;
				char escape = self.text[self.position++];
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
						if (code_unit >= 0xDC00 && code_unit <= 0xDFFF) return INVALID_MANIFEST~;
						if (code_unit >= 0xD800 && code_unit <= 0xDBFF)
						{
							if (self.text.len - self.position < 2) return INVALID_MANIFEST~;
							if (self.text[self.position] != '\\' || self.text[self.position + 1] != 'u') return INVALID_MANIFEST~;
							self.position += 2;
							uint low_half = self.read_four_hex_digits()!;
							if (low_half < 0xDC00 || low_half > 0xDFFF) return INVALID_MANIFEST~;
							code_unit = 0x10000 + ((code_unit - 0xD800) << 10) + (low_half - 0xDC00);
						}
						append_utf8(&decoded, code_unit);
					default:
						return INVALID_MANIFEST~;
				}
			case 0x00..0x1F:
				return INVALID_MANIFEST~;
			default:
				if (c < 0x80)
				{
					decoded.append_char(c);
					break;
				}
				sz start = self.position - 1;
				sz length = utf8_sequence_length(self.text, start);
				if (length == 0) return INVALID_MANIFEST~;
				decoded.append(self.text[start:length]);
				self.position = start + length;
		}
	}
}

fn bool is_ascii_digit(char c) @private @inline => c >= '0' && c <= '9';

<* A JSON number (after white space; grammar -?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?): its text, a view. *>
fn String? JsonDocumentReader.read_number_text(&self)
{
	self.skip_white_space();
	String text = self.text;
	sz start = self.position;
	sz i = start;
	if (i < text.len && text[i] == '-') i++;
	if (i >= text.len || !is_ascii_digit(text[i])) return INVALID_MANIFEST~;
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
		if (i >= text.len || !is_ascii_digit(text[i])) return INVALID_MANIFEST~;
		while (i < text.len && is_ascii_digit(text[i])) i++;
	}
	if (i < text.len && (text[i] == 'e' || text[i] == 'E'))
	{
		i++;
		if (i < text.len && (text[i] == '+' || text[i] == '-')) i++;
		if (i >= text.len || !is_ascii_digit(text[i])) return INVALID_MANIFEST~;
		while (i < text.len && is_ascii_digit(text[i])) i++;
	}
	self.position = i;
	return text[start:i - start];
}

<*
 Skips one value of any kind (Zig: `Scanner.skipValue`), still checking it is valid JSON. Field names may repeat in
 it. Open arrays and objects are kept on a list, not by recursion, as Zig's scanner does.
*>
fn void? JsonDocumentReader.skip_value(&self) => @pool()
{
	List{char} open_containers;
	open_containers.init(tmem, 0);
	while (true)
	{
		char first_char = self.peek_after_white_space()!;
		switch (first_char)
		{
			case '{':
				self.position++;
				if (self.peek_after_white_space()! == '}')
				{
					self.position++;
				}
				else
				{
					(void)self.read_string()!;
					self.expect_char(':')!;
					open_containers.push('{');
					continue;
				}
			case '[':
				self.position++;
				if (self.peek_after_white_space()! == ']')
				{
					self.position++;
				}
				else
				{
					open_containers.push('[');
					continue;
				}
			case '"':
				(void)self.read_string()!;
			case 't':
				self.expect_word("true")!;
			case 'f':
				self.expect_word("false")!;
			case 'n':
				self.expect_word("null")!;
			case '-':
			case '0'..'9':
				(void)self.read_number_text()!;
			default:
				return INVALID_MANIFEST~;
		}

		// a value is complete: close the containers it ends
		while (true)
		{
			if (open_containers.is_empty()) return;
			char innermost = open_containers[open_containers.len() - 1];
			char next_char = self.take_after_white_space()!;
			if (next_char == ',')
			{
				if (innermost == '{')
				{
					(void)self.read_string()!;
					self.expect_char(':')!;
				}
				break;
			}
			if ((innermost == '{' && next_char == '}') || (innermost == '[' && next_char == ']'))
			{
				(void)open_containers.pop();
				continue;
			}
			return INVALID_MANIFEST~;
		}
	}
}

<* A `[]const u8` field: a JSON string, or an array of numbers 0..255. In `tmem`. *>
fn String? JsonDocumentReader.read_text(&self)
{
	char first_char = self.peek_after_white_space()!;
	if (first_char == '"') return self.read_string();
	if (first_char != '[') return INVALID_MANIFEST~;
	self.position++;
	DString bytes;
	bytes.tinit(16);
	bool is_first_item = true;
	while (self.next_item(&is_first_item)!)
	{
		bytes.append_char((char)self.read_unsigned(char::max)!);
	}
	return bytes.str_view();
}

<* A `u32` / `u8` field (`max` = its largest value): a JSON number, or a string holding one. *>
fn ulong? JsonDocumentReader.read_unsigned(&self, ulong max)
{
	String number_text;
	if (self.peek_after_white_space()! == '"')
	{
		number_text = self.read_string()!;
	}
	else
	{
		number_text = self.read_number_text()!;
	}
	return unsigned_from_json_number_text(number_text, max);
}

fn bool? JsonDocumentReader.read_bool(&self)
{
	switch (self.peek_after_white_space()!)
	{
		case 't':
			self.expect_word("true")!;
			return true;
		case 'f':
			self.expect_word("false")!;
			return false;
		default:
			return INVALID_MANIFEST~;
	}
}

<* Zig's typed parse refuses a known field seen twice. *>
macro void? mark_field_seen(bool* seen) @private
{
	if (*seen) return INVALID_MANIFEST~;
	*seen = true;
}

// ---------------------------------------------------------------------------------------------------------------------
// Numbers: Zig's `sliceToInt` (std/json/static.zig) for an unsigned field
// ---------------------------------------------------------------------------------------------------------------------

<*
 The unsigned value Zig's JSON parse gives a `u32`/`u8` field for a number's text (`max` = the type's largest value),
 or INVALID_MANIFEST where Zig fails:
   - no '.', 'e', 'E' and not "-0": `std.fmt.parseInt(T, text, 10)` (sign allowed, "_" between digits allowed, a minus
     only before zeros for an unsigned type, overflow refused);
   - otherwise `std.fmt.parseFloat(f128, text)`, which must round to a whole number in range.
*>
fn ulong? unsigned_from_json_number_text(String text, ulong max) @private
{
	bool formatted_like_integer = text != "-0";
	foreach (c : text) if (c == '.' || c == 'e' || c == 'E') formatted_like_integer = false;
	if (formatted_like_integer) return zig_parse_unsigned(text, max);
	return unsigned_from_float_text(text, max);
}

<* Zig's `std.fmt.parseInt(T, text, 10)` for an unsigned T whose largest value is `max`. *>
fn ulong? zig_parse_unsigned(String text, ulong max) @private
{
	if (text.len == 0) return INVALID_MANIFEST~;
	bool negative = false;
	String digits = text;
	if (text[0] == '+' || text[0] == '-')
	{
		negative = text[0] == '-';
		digits = text[1..];
	}
	if (digits.len == 0) return INVALID_MANIFEST~;
	if (digits[0] == '_' || digits[digits.len - 1] == '_') return INVALID_MANIFEST~;
	ulong accumulated = 0;
	foreach (c : digits)
	{
		if (c == '_') continue;
		if (!is_ascii_digit(c)) return INVALID_MANIFEST~;
		ulong digit = (ulong)(c - '0');
		if (accumulated != 0)
		{
			if (accumulated > max / 10) return INVALID_MANIFEST~;
			accumulated *= 10;
		}
		else if (negative)
		{
			// why: Zig negates the first digit into the unsigned type: only 0 fits, and the value then stays 0
			if (digit != 0) return INVALID_MANIFEST~;
			continue;
		}
		if (accumulated > max - digit) return INVALID_MANIFEST~;
		accumulated += digit;
	}
	return accumulated;
}

// A small unsigned big number (32-bit limbs, least significant first, no high zero limbs), in tmem.
alias BigLimbs @private = List{uint};

fn void big_trim(BigLimbs* number) @private
{
	while (!number.is_empty() && (*number)[number.len() - 1] == 0) (void)number.pop();
}

fn bool big_is_zero(BigLimbs* number) @private => number.is_empty();

fn void big_multiply_add(BigLimbs* number, uint factor, uint addend) @private
{
	ulong carry = addend;
	for (sz i = 0; i < number.len(); i++)
	{
		ulong product = (ulong)(*number)[i] * factor + carry;
		(*number)[i] = (uint)product;
		carry = product >> 32;
	}
	if (carry != 0) number.push((uint)carry);
	big_trim(number);
}

fn void big_shift_left(BigLimbs* number, long bits) @private
{
	if (big_is_zero(number) || bits == 0) return;
	long whole_limbs = bits / 32;
	uint part_bits = (uint)(bits % 32);
	if (part_bits != 0)
	{
		uint carry = 0;
		for (sz i = 0; i < number.len(); i++)
		{
			uint limb = (*number)[i];
			(*number)[i] = (limb << part_bits) | carry;
			carry = limb >> (32 - part_bits);
		}
		if (carry != 0) number.push(carry);
	}
	for (long i = 0; i < whole_limbs; i++) number.push_front(0);
}

<* The low `bits` bits of `number` (a copy) and, in `number`, the rest shifted down. *>
fn BigLimbs big_split_low_bits(BigLimbs* number, long bits) @private
{
	BigLimbs low;
	low.init(tmem, 0);
	BigLimbs high;
	high.init(tmem, 0);
	long bit_count = (long)number.len() * 32;
	for (long bit = 0; bit < bit_count; bit++)
	{
		bool is_set = (((*number)[(sz)(bit / 32)] >> (uint)(bit % 32)) & 1) != 0;
		if (!is_set) continue;
		BigLimbs* target = bit < bits ? &low : &high;
		long target_bit = bit < bits ? bit : bit - bits;
		while ((long)target.len() <= target_bit / 32) target.push(0);
		(*target)[(sz)(target_bit / 32)] |= 1u << (uint)(target_bit % 32);
	}
	*number = high;
	return low;
}

fn int big_compare(BigLimbs* a, BigLimbs* b) @private
{
	if (a.len() != b.len()) return a.len() < b.len() ? -1 : 1;
	for (sz i = a.len(); i > 0; i--)
	{
		uint left = (*a)[i - 1];
		uint right = (*b)[i - 1];
		if (left != right) return left < right ? -1 : 1;
	}
	return 0;
}

<* `a - b` for a >= b, as a new number. *>
fn BigLimbs big_subtract(BigLimbs* a, BigLimbs* b) @private
{
	BigLimbs difference;
	difference.init(tmem, a.len());
	long borrow = 0;
	for (sz i = 0; i < a.len(); i++)
	{
		long value = (long)(*a)[i] - borrow - (i < b.len() ? (long)(*b)[i] : 0);
		borrow = value < 0 ? 1 : 0;
		difference.push((uint)(value + borrow * (1L << 32)));
	}
	big_trim(&difference);
	return difference;
}

fn BigLimbs big_copy(BigLimbs* number) @private
{
	BigLimbs copy;
	copy.init(tmem, number.len());
	foreach (limb : *number) copy.push(limb);
	return copy;
}

fn BigLimbs big_from_ulong(ulong value) @private
{
	BigLimbs number;
	number.init(tmem, 2);
	number.push((uint)value);
	number.push((uint)(value >> 32));
	big_trim(&number);
	return number;
}

<* The number as a ulong when it has at most 64 bits, else ulong::max. *>
fn ulong big_to_ulong_saturated(BigLimbs* number) @private
{
	if (number.len() > 2) return ulong::max;
	ulong value = 0;
	for (sz i = number.len(); i > 0; i--) value = value << 32 | (*number)[i - 1];
	return value;
}

<* `fraction * 2^shift <= denominator` (fraction, denominator > 0). *>
fn bool big_scaled_at_most(BigLimbs* fraction, long shift, BigLimbs* denominator) @private
{
	BigLimbs scaled = big_copy(fraction);
	big_shift_left(&scaled, shift);
	return big_compare(&scaled, denominator) <= 0;
}

<*
 Zig's `sliceToInt` float path: `std.fmt.parseFloat(f128, text)` (sign; decimal or "0x" hex digits with '_' between
 digits, '.', an e/E or p/P exponent; or inf/infinity/nan), then the value must be whole ("@round(f) == f") and in
 0..max (-0 counts as 0). The f128 rounding is done exactly: the text's value v is a whole number N after rounding to
 113 significant bits exactly when |v - N| is at most half a unit in the last place of v's binade (ties go to N:
 its significand is even), or, below 1, when v is at most half of f128's smallest subnormal (2^-16495, rounding to 0).
*>
fn ulong? unsigned_from_float_text(String text, ulong max) @private => @pool()
{
	if (text.len == 0) return INVALID_MANIFEST~;
	bool negative = text[0] == '-';
	String rest = text;
	if (text[0] == '-' || text[0] == '+') rest = text[1..];
	if (rest.len == 0) return INVALID_MANIFEST~;

	bool is_hex = rest.len >= 2 && rest[0] == '0' && (rest[1] | 0x20) == 'x';
	String number_part = is_hex ? rest[2..] : rest;
	uint digit_base = is_hex ? 16 : 10;
	char exponent_char = is_hex ? 'p' : 'e';

	// --- Zig's parsePartialNumberBase: digits, '.', digits, exponent; all of the text must be used
	DString digits;
	digits.tinit(16);
	sz index = 0;
	sz underscore_count = 0;
	sz digits_after_point = 0;
	bool seen_point = false;
	while (true)
	{
		while (index < number_part.len)
		{
			char c = number_part[index];
			if (c == '_')
			{
				underscore_count++;
				index++;
				continue;
			}
			if (hex_digit_value(c) < 0 || (digit_base == 10 && !is_ascii_digit(c))) break;
			digits.append_char(c);
			if (seen_point) digits_after_point++;
			index++;
		}
		if (seen_point || index >= number_part.len || number_part[index] != '.') break;
		seen_point = true;
		index++;
	}
	bool parsed_as_number = digits.len() > 0;
	long exponent_number = 0;
	if (parsed_as_number && index < number_part.len && (number_part[index] | 0x20) == exponent_char)
	{
		index++;
		bool negative_exponent = false;
		if (index < number_part.len && (number_part[index] == '-' || number_part[index] == '+'))
		{
			negative_exponent = number_part[index] == '-';
			index++;
		}
		if (index >= number_part.len || !is_ascii_digit(number_part[index]))
		{
			parsed_as_number = false;
		}
		else
		{
			while (index < number_part.len)
			{
				char c = number_part[index];
				if (c == '_')
				{
					underscore_count++;
					index++;
					continue;
				}
				if (!is_ascii_digit(c)) break;
				// why: Zig stops growing the exponent at 0x1000_0000 (far past any representable value)
				if (exponent_number < 0x1000_0000) exponent_number = 10 * exponent_number + (long)(c - '0');
				index++;
			}
			if (negative_exponent) exponent_number = -exponent_number;
		}
	}
	if (parsed_as_number && index != number_part.len) parsed_as_number = false;
	if (parsed_as_number && underscore_count > 0 && !underscores_are_valid(number_part, digit_base)) parsed_as_number = false;
	if (!parsed_as_number)
	{
		// "inf", "infinity", "nan" (any case): never a whole number in range
		return INVALID_MANIFEST~;
	}

	// --- the value: digits * base^-(digits after the point) * (10^exponent or 2^exponent)
	String significant_digits = digits.str_view();
	while (significant_digits.len > 0 && significant_digits[0] == '0') significant_digits = significant_digits[1..];
	if (significant_digits.len == 0) return 0;
	ulong whole_value;
	if (is_hex)
	{
		whole_value = round_binary_value_to_whole(significant_digits, exponent_number - 4 * (long)digits_after_point)!;
	}
	else
	{
		whole_value = round_decimal_value_to_whole(significant_digits, exponent_number - (long)digits_after_point)!;
	}
	if (negative && whole_value != 0) return INVALID_MANIFEST~;
	if (whole_value > max) return INVALID_MANIFEST~;
	return whole_value;
}

<* Zig's `validUnderscores`: every '_' between two digits of the base. *>
fn bool underscores_are_valid(String text, uint digit_base) @private
{
	for (sz i = 0; i < text.len; i++)
	{
		if (text[i] != '_') continue;
		if (i == 0 || i + 1 == text.len) return false;
		if (!is_digit_of_base(text[i - 1], digit_base) || !is_digit_of_base(text[i + 1], digit_base)) return false;
		i++;
	}
	return true;
}

fn bool is_digit_of_base(char c, uint digit_base) @private
{
	if (digit_base == 10) return is_ascii_digit(c);
	return hex_digit_value(c) >= 0;
}

<*
 The whole number a positive value rounds to in f128, given as its whole part and its fraction `fraction /
 denominator` (fraction > 0); INVALID_MANIFEST when it doesn't round to a whole number. The value's binade gives the
 half unit in the last place: 2^(e - 113) for 2^e <= value.
*>
fn ulong? round_fraction_to_whole(ulong whole_part, BigLimbs* fraction, BigLimbs* denominator) @private
{
	BigLimbs distance_to_next = big_subtract(denominator, fraction);
	if (whole_part == 0)
	{
		// binade 2^-1 or below: rounds to 1 within 2^-114 of it, to 0 at or below 2^-16495
		if (big_scaled_at_most(&distance_to_next, 114, denominator)) return 1;
		if (big_scaled_at_most(fraction, 16495, denominator)) return 0;
		return INVALID_MANIFEST~;
	}
	long binade = 63 - (long)whole_part.clz();
	if (big_scaled_at_most(fraction, 113 - binade, denominator)) return whole_part;
	if (big_scaled_at_most(&distance_to_next, 113 - binade, denominator)) return whole_part + 1;
	return INVALID_MANIFEST~;
}

<* Decimal `digits` (no leading zeros) times 10^exponent, rounded as f128, as a whole number (see above). *>
fn ulong? round_decimal_value_to_whole(String digits, long exponent) @private
{
	long digit_count = (long)digits.len;
	// 10^(exponent + digit_count - 1) <= value: at least 10^10 is past every u32
	if (exponent + digit_count - 1 >= 10) return ulong::max;
	// value < 10^-4967 < 2^-16495: rounds to 0
	if (exponent + digit_count <= -4967) return 0;
	if (exponent >= 0)
	{
		ulong value = 0;
		foreach (c : digits) value = value * 10 + (ulong)(c - '0');
		for (long i = 0; i < exponent; i++) value *= 10;
		return value;
	}
	long fraction_digit_count = -exponent;
	long whole_digit_count = digit_count > fraction_digit_count ? digit_count - fraction_digit_count : 0;
	ulong whole_part = 0;
	foreach (c : digits[:(sz)whole_digit_count]) whole_part = whole_part * 10 + (ulong)(c - '0');
	BigLimbs fraction;
	fraction.init(tmem, 0);
	foreach (c : digits[(sz)whole_digit_count..]) big_multiply_add(&fraction, 10, (uint)(c - '0'));
	if (big_is_zero(&fraction)) return whole_part;
	BigLimbs denominator = big_from_ulong(1);
	for (long i = 0; i < fraction_digit_count; i++) big_multiply_add(&denominator, 10, 0);
	return round_fraction_to_whole(whole_part, &fraction, &denominator);
}

<* Hex `digits` (no leading zeros) times 2^exponent, rounded as f128, as a whole number (see above). *>
fn ulong? round_binary_value_to_whole(String digits, long exponent) @private
{
	BigLimbs significand;
	significand.init(tmem, 0);
	foreach (c : digits) big_multiply_add(&significand, 16, (uint)hex_digit_value(c));
	long bit_length = (long)(significand.len() - 1) * 32 + 32 - (long)significand[significand.len() - 1].clz();
	if (exponent + bit_length - 1 >= 32) return ulong::max;
	if (exponent + bit_length <= -16495) return 0;
	if (exponent >= 0)
	{
		big_shift_left(&significand, exponent);
		return big_to_ulong_saturated(&significand);
	}
	BigLimbs fraction = big_split_low_bits(&significand, -exponent);
	ulong whole_part = big_to_ulong_saturated(&significand);
	if (big_is_zero(&fraction)) return whole_part;
	BigLimbs denominator = big_from_ulong(1);
	big_shift_left(&denominator, -exponent);
	return round_fraction_to_whole(whole_part, &fraction, &denominator);
}

// ---------------------------------------------------------------------------------------------------------------------
// Writing: Zig's std.json.Stringify with `.whitespace = .indent_2`
// ---------------------------------------------------------------------------------------------------------------------

<*
 Writes JSON as Stringify does with indent_2: two spaces a level, `"name": value`, an empty array as "[]", no newline
 at the end.
*>
struct JsonDocumentWriter @private
{
	DString* out;
	sz depth;
	// whether the container being written has an item yet (a ',' goes before the next one)
	bool container_has_items;
}

<*
 `text` as a JSON string, quotes included (Zig: Stringify's `encodeJsonString` without escape_unicode; the same as
 goggles::platform::longshot's, repeated here so core doesn't depend on platform): '"', '\' and bytes below 0x20
 escaped (\b \f \n \r \t, else \u00xx), every other byte as it is.
*>
fn void append_json_string(DString* out, String text) @private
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

fn void JsonDocumentWriter.new_line(&self)
{
	self.out.append_char('\n');
	for (sz i = 0; i < self.depth * 2; i++) self.out.append_char(' ');
}

<* Before an item of the open container: ',' when it isn't the first, then its line. *>
fn void JsonDocumentWriter.begin_item(&self)
{
	if (self.container_has_items) self.out.append_char(',');
	self.container_has_items = true;
	self.new_line();
}

fn void JsonDocumentWriter.begin_container(&self, char open)
{
	self.out.append_char(open);
	self.depth++;
	self.container_has_items = false;
}

fn void JsonDocumentWriter.end_container(&self, char close, bool had_items)
{
	self.depth--;
	if (had_items) self.new_line();
	self.out.append_char(close);
	// why: the container just closed is itself an item of the one around it
	self.container_has_items = true;
}

fn void JsonDocumentWriter.field_name(&self, String name)
{
	self.begin_item();
	append_json_string(self.out, name);
	self.out.append(": ");
}

<* A `[]const u8`: a JSON string when it is valid UTF-8, else an array of its byte values (as Stringify writes). *>
fn void JsonDocumentWriter.text_value(&self, String text)
{
	if (is_valid_utf8(text))
	{
		append_json_string(self.out, text);
		return;
	}
	self.begin_container('[');
	foreach (byte : text)
	{
		self.begin_item();
		self.out.appendf("%d", byte);
	}
	self.end_container(']', text.len > 0);
}

fn void JsonDocumentWriter.text_field(&self, String name, String text)
{
	self.field_name(name);
	self.text_value(text);
}

fn void JsonDocumentWriter.unsigned_field(&self, String name, ulong value)
{
	self.field_name(name);
	self.out.appendf("%d", value);
}

fn void JsonDocumentWriter.bool_field(&self, String name, bool value)
{
	self.field_name(name);
	self.out.append(value ? "true" : "false");
}
