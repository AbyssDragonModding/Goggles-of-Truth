// A small TOML reader (Zig src/formats/toml.zig) for user_settings.toml, cosmetics.toml, custom presets, test plans and
// the overlay's settings: [tables], key = value lines, comments, basic "..." and literal '...' strings, integers,
// decimal numbers (a test plan's coordinates), booleans and (multi-line) arrays. Anything else (dates, inline tables,
// dotted keys, inf/nan) reads as an OTHER value, which the settings code treats as an invalid value.
//
// Parity with Zig matters here: the settings code reports "line N" for a bad file and treats each value kind
// differently, so every input must give the same tables, values and error line as the Zig reader. That includes the
// odd corners of Zig's own number parsing (`std.fmt.parseInt` / `parseFloat`), which are re-created below instead of
// using C3's `to_long` / `to_double` directly (those accept "0x10" as an integer, need a 'p' in hex floats and reject
// huge exponents, where Zig answers inf or 0).
//
// Memory: like Zig, nothing is freed piece by piece. Pass an arena-like allocator (`tmem` inside the caller's
// `@pool()`, or an arena) and drop everything at once. Strings point into `text` or into that allocator.
module goggles::formats::toml;
import std::collections::list;
import std::core::string;
import std::core::string::conv;

<* The file isn't TOML this reader understands; `parse` writes the line number to `error_line`. Zig: error.Syntax. *>
excuse SYNTAX;

enum ValueKind : char
{
	STRING,
	INT,
	<* A number with a decimal point or an exponent ("1.5", "-2e3"); a whole number is INT. *>
	FLOAT,
	BOOL,
	ARRAY,
	<* Dates, inline tables, inf/nan, words: anything this reader doesn't understand as a value. *>
	OTHER,
}

<* One value. Zig's tagged union `Value` becomes a kind plus the field that kind uses. *>
struct Value
{
	ValueKind kind;
	union
	{
		String string;   // STRING
		long integer;    // INT (Zig `.int`)
		double decimal;  // FLOAT (Zig `.float`)
		bool boolean;    // BOOL (Zig `.bool`)
		Value[] array;   // ARRAY
	}
}

fn Value string_value(String text) => { .kind = STRING, .string = text };
fn Value int_value(long number) => { .kind = INT, .integer = number };
fn Value float_value(double number) => { .kind = FLOAT, .decimal = number };
fn Value bool_value(bool flag) => { .kind = BOOL, .boolean = flag };
fn Value array_value(Value[] items) => { .kind = ARRAY, .array = items };
const Value OTHER_VALUE = { .kind = OTHER };

<* The number, for an integer or a decimal number (a test plan's coordinates may be written either way).
   Zig: `asNumber` returning null; here TYPE_MISMATCH. *>
fn double? Value.as_number(self)
{
	switch (self.kind)
	{
		case INT: return (double)self.integer;
		case FLOAT: return self.decimal;
		default: return TYPE_MISMATCH~;
	}
}

struct Entry
{
	String key;
	Value value;
}

alias EntryList = List{Entry};
alias TableList = List{Table};
alias ValueList = List{Value};

struct Table
{
	String name;
	EntryList entries;
}

<* The first entry named `key`, or NOT_FOUND. *>
fn Value? Table.get(&self, String key)
{
	foreach (entry : self.entries)
	{
		if (entry.key == key) return entry.value;
	}
	return NOT_FOUND~;
}

struct Document
{
	TableList tables;
}

<* The table named `name` ("" for keys before the first [table]), or NOT_FOUND. *>
fn Table*? Document.table(&self, String name)
{
	for (sz index = 0; index < self.tables.len(); index++)
	{
		Table* candidate = self.tables.get_ref(index);
		if (candidate.name == name) return candidate;
	}
	return NOT_FOUND~;
}

<* Parses `text`. Strings point into `text` or are allocated with `allocator` (use an arena or `tmem`). On a syntax
   error, `error_line` (when given) gets the line number, counted from 1.
   @return? SYNTAX *>
fn Document? parse(Allocator allocator, String text, sz* error_line = null)
{
	TomlReader reader = { .allocator = allocator, .text = text, .line = 1 };
	Document document;
	if (catch failure = reader.read_document(&document))
	{
		if (error_line) *error_line = reader.line;
		return failure~;
	}
	return document;
}

// ---------------------------------------------------------------------------------------------------------------------
// The reader (Zig: Parser)

const int END_OF_TEXT @private = -1;

struct TomlReader @private
{
	Allocator allocator;
	String text;
	sz pos;
	<* The line `pos` is on, counted from 1: what a syntax error reports. *>
	sz line;
}

<* The next character, or END_OF_TEXT. *>
fn int TomlReader.peek(&self)
{
	return self.pos < self.text.len ? (int)self.text[self.pos] : END_OF_TEXT;
}

fn void TomlReader.advance(&self)
{
	if (self.pos < self.text.len)
	{
		if (self.text[self.pos] == '\n') self.line++;
		self.pos++;
	}
}

<* Spaces and tabs (not line breaks). *>
fn void TomlReader.skip_blanks(&self)
{
	while (self.peek() == ' ' || self.peek() == '\t') self.advance();
}

fn void TomlReader.skip_comment(&self)
{
	if (self.peek() != '#') return;
	while (self.peek() != END_OF_TEXT && self.peek() != '\n') self.advance();
}

<* Blanks, comments and line breaks (between lines, and inside arrays). *>
fn void TomlReader.skip_space_and_comments(&self)
{
	while (true)
	{
		self.skip_blanks();
		self.skip_comment();
		int next = self.peek();
		if (next != '\n' && next != '\r') return;
		self.advance();
	}
}

<* The rest of the line must be blank or a comment. *>
fn void? TomlReader.end_of_line(&self)
{
	self.skip_blanks();
	self.skip_comment();
	if (self.peek() == '\r') self.advance();
	int next = self.peek();
	if (next == END_OF_TEXT) return;
	if (next != '\n') return SYNTAX~;
	self.advance();
}

fn bool is_bare_key_char(int c) @private
{
	if (c == END_OF_TEXT) return false;
	return ((char)c).is_alnum() || c == '_' || c == '-';
}

fn String? TomlReader.bare_key(&self)
{
	sz start = self.pos;
	while (is_bare_key_char(self.peek())) self.advance();
	if (self.pos == start) return SYNTAX~;
	return self.text[start:self.pos - start];
}

fn String? TomlReader.key(&self)
{
	switch (self.peek())
	{
		case END_OF_TEXT: return SYNTAX~;
		case '"': return self.basic_string();
		case '\'': return self.literal_string();
		default: return self.bare_key();
	}
}

<* '...': no escapes, no line breaks; the result points into the text. *>
fn String? TomlReader.literal_string(&self)
{
	self.advance(); // '
	sz start = self.pos;
	while (true)
	{
		int c = self.peek();
		if (c == END_OF_TEXT || c == '\n') return SYNTAX~;
		if (c == '\'')
		{
			String contents = self.text[start:self.pos - start];
			self.advance();
			return contents;
		}
		self.advance();
	}
}

<* "...": escapes \" \\ \n \t \r \b \f \uXXXX \UXXXXXXXX, no line breaks; the result is allocated. *>
fn String? TomlReader.basic_string(&self)
{
	self.advance(); // "
	DString out;
	out.init(self.allocator);
	while (true)
	{
		int c = self.peek();
		switch (c)
		{
			case END_OF_TEXT:
			case '\n':
				return SYNTAX~;
			case '"':
				self.advance();
				return out.str_view();
			case '\\':
				self.advance();
				int escape = self.peek();
				if (escape == END_OF_TEXT) return SYNTAX~;
				self.advance();
				switch (escape)
				{
					case '"': out.append_char('"');
					case '\\': out.append_char('\\');
					case 'n': out.append_char('\n');
					case 't': out.append_char('\t');
					case 'r': out.append_char('\r');
					case 'b': out.append_char(0x08);
					case 'f': out.append_char(0x0C);
					case 'u':
					case 'U':
						self.append_unicode_escape(&out, escape == 'u' ? 4 : 8)!;
					default:
						return SYNTAX~;
				}
			default:
				out.append_char((char)c);
				self.advance();
		}
	}
}

<* The hex digits of a \u or \U escape, as UTF-8. Zig reads them with `parseInt(u21, digits, 16)` (so a sign or an
   inner '_' is accepted) and `utf8Encode` (which refuses surrogate halves and code points past 0x10FFFF). *>
fn void? TomlReader.append_unicode_escape(&self, DString* out, sz digit_count)
{
	if (self.text.len - self.pos < digit_count) return SYNTAX~;
	long code_point = parse_zig_integer(self.text[self.pos:digit_count], 16) ?? SYNTAX~!;
	if (code_point < 0 || code_point > 0x1FFFFF) return SYNTAX~; // outside u21
	for (sz i = 0; i < digit_count; i++) self.advance();
	if (code_point >= 0xD800 && code_point <= 0xDFFF) return SYNTAX~;
	char[4] utf8;
	// Every code point up to 0x10FFFF encodes into 4 bytes; anything past it is refused, as in Zig.
	sz length = conv::char32_to_utf8((Char32)code_point, &utf8) ?? SYNTAX~!;
	out.append((String)utf8[:length]);
}

fn bool word_ends_at(int c) @private
{
	switch (c)
	{
		case END_OF_TEXT:
		case ',':
		case ']':
		case '#':
		case '\n':
		case '\r':
		case ' ':
		case '\t':
			return true;
		default:
			return false;
	}
}

fn bool contains_any_of(String text, String characters) @private
{
	foreach (c : text)
	{
		foreach (wanted : characters) if (c == wanted) return true;
	}
	return false;
}

fn Value? TomlReader.value(&self)
{
	switch (self.peek())
	{
		case END_OF_TEXT: return SYNTAX~;
		case '"': return string_value(self.basic_string()!);
		case '\'': return string_value(self.literal_string()!);
		case '[': return self.array();
		default: break;
	}
	// a bare word up to the end of the value: a bool, an integer, or something else
	sz start = self.pos;
	while (!word_ends_at(self.peek())) self.advance();
	String word = self.text[start:self.pos - start];
	if (word.len == 0) return SYNTAX~;
	if (word == "true") return bool_value(true);
	if (word == "false") return bool_value(false);

	// Zig copies the word without its '_' digit separators; only make the copy when there is one.
	String digits = word;
	if (contains_any_of(word, "_"))
	{
		DString without_separators;
		without_separators.init(self.allocator, word.len);
		foreach (c : word) if (c != '_') without_separators.append_char(c);
		digits = without_separators.str_view();
	}
	if (try whole_number = parse_zig_integer(digits, 10)) return int_value(whole_number);
	// a decimal number: digits with a '.' or an exponent (inf and nan are not numbers a test plan needs)
	bool looks_decimal = contains_any_of(digits, ".eE")
		&& contains_any_of(digits, "0123456789")
		&& !contains_any_of(digits, "iInN");
	if (looks_decimal)
	{
		if (try decimal_number = parse_zig_float(digits)) return float_value(decimal_number);
	}
	return OTHER_VALUE;
}

fn Value? TomlReader.array(&self)
{
	self.advance(); // [
	ValueList items;
	items.init(self.allocator);
	while (true)
	{
		self.skip_space_and_comments();
		int next = self.peek();
		if (next == END_OF_TEXT) return SYNTAX~;
		if (next == ']')
		{
			self.advance();
			return array_value(items.array_view());
		}
		items.push(self.value()!);
		self.skip_space_and_comments();
		int separator = self.peek();
		if (separator == END_OF_TEXT) return SYNTAX~;
		if (separator == ',')
		{
			self.advance();
		}
		else if (separator != ']')
		{
			return SYNTAX~;
		}
	}
}

fn Table new_table(Allocator allocator, String name) @private
{
	Table table = { .name = name };
	table.entries.init(allocator);
	return table;
}

fn void? TomlReader.read_document(&self, Document* document)
{
	document.tables.init(self.allocator);
	document.tables.push(new_table(self.allocator, ""));
	sz current = 0;
	// a UTF-8 byte order mark is allowed
	if (self.text.starts_with("\xEF\xBB\xBF")) self.pos = 3;
	while (true)
	{
		self.skip_space_and_comments();
		int next = self.peek();
		if (next == END_OF_TEXT) return;
		if (next == '[')
		{
			self.advance();
			self.skip_blanks();
			String name = self.key()!;
			self.skip_blanks();
			if (self.peek() != ']') return SYNTAX~;
			self.advance();
			self.end_of_line()!;
			// a [table] named again adds to the first one
			current = document.tables.len();
			for (sz index = 0; index < document.tables.len(); index++)
			{
				if (document.tables[index].name == name) current = index;
			}
			if (current == document.tables.len()) document.tables.push(new_table(self.allocator, name));
			continue;
		}
		String key = self.key()!;
		self.skip_blanks();
		if (self.peek() != '=') return SYNTAX~;
		self.advance();
		self.skip_blanks();
		Value value = self.value()!;
		self.end_of_line()!;
		document.tables.get_ref(current).entries.push({ .key = key, .value = value });
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Zig's number parsing, re-created

<* The value of one digit character in bases up to 36, or -1. Zig: std.fmt.charToDigit. *>
fn int digit_value(char c) @private
{
	switch
	{
		case c >= '0' && c <= '9': return c - '0';
		case c >= 'a' && c <= 'z': return c - 'a' + 10;
		case c >= 'A' && c <= 'Z': return c - 'A' + 10;
		default: return -1;
	}
}

<* Zig's `std.fmt.parseInt(i64, text, base)` for a non-zero base: an optional '+' or '-', then digits of that base,
   with '_' allowed between them (not first or last). No "0x" prefix, no blanks. Fails past the i64 range. *>
fn long? parse_zig_integer(String text, long base) @private
{
	if (text.len == 0) return TYPE_MISMATCH~;
	bool negative = text[0] == '-';
	String body = (text[0] == '-' || text[0] == '+') ? text[1..] : text;
	if (body.len == 0) return TYPE_MISMATCH~;
	if (body[0] == '_' || body[^1] == '_') return TYPE_MISMATCH~;
	long accumulated = 0;
	foreach (c : body)
	{
		if (c == '_') continue;
		int digit = digit_value(c);
		if (digit < 0 || digit >= base) return TYPE_MISMATCH~;
		accumulated = accumulated.overflow_mul(base)!;
		accumulated = negative ? accumulated.overflow_sub((long)digit)! : accumulated.overflow_add((long)digit)!;
	}
	return accumulated;
}

<* Zig's parseScientific: the exponent after 'e' / 'p': an optional sign and at least one decimal digit. Like Zig it
   stops growing once it passes 0x1000_0000 (the number is then inf or 0 anyway). *>
fn long? parse_exponent(String text, sz* pos) @private
{
	bool negative = false;
	if (*pos < text.len && (text[*pos] == '-' || text[*pos] == '+'))
	{
		negative = text[*pos] == '-';
		(*pos)++;
	}
	if (*pos >= text.len || !text[*pos].is_digit()) return TYPE_MISMATCH~;
	long exponent = 0;
	while (*pos < text.len && text[*pos].is_digit())
	{
		if (exponent < 0x1000_0000) exponent = 10 * exponent + (long)(text[*pos] - (char)'0');
		(*pos)++;
	}
	return negative ? -exponent : exponent;
}

fn sz skip_digits(String text, sz pos, int base) @private
{
	while (pos < text.len && digit_value(text[pos]) >= 0 && digit_value(text[pos]) < base) pos++;
	return pos;
}

<* Zig's `std.fmt.parseFloat(f64, text)` for the words that reach it (no inf / nan: those words contain 'i' or 'n').
   Grammar: optional sign; then decimal digits with an optional '.' and 'e' exponent, or "0x" hex digits with an
   optional '.' and 'p' exponent; at least one digit; nothing after. Decimal values come from C3's correctly rounded
   musl-based reader (the same double Zig's Eisel-Lemire / slow path gives); hex values follow Zig's own convertHex. *>
fn double? parse_zig_float(String text) @private
{
	if (text.len == 0) return TYPE_MISMATCH~;
	bool negative = text[0] == '-';
	sz sign_length = (text[0] == '-' || text[0] == '+') ? 1 : 0;
	if (text.len == sign_length) return TYPE_MISMATCH~;
	String number = text[sign_length..];
	bool is_hex = number.len >= 2 && number[0] == '0' && (number[1] | 0x20) == 'x';
	String body = is_hex ? number[2..] : number;
	int base = is_hex ? 16 : 10;

	sz integer_end = skip_digits(body, 0, base);
	sz fraction_start = integer_end;
	sz fraction_end = integer_end;
	if (integer_end < body.len && body[integer_end] == '.')
	{
		fraction_start = integer_end + 1;
		fraction_end = skip_digits(body, fraction_start, base);
	}
	sz pos = fraction_end;
	if (integer_end + (fraction_end - fraction_start) == 0) return TYPE_MISMATCH~;
	long exponent_number = 0;
	char exponent_letter = is_hex ? 'p' : 'e';
	if (pos < body.len && (body[pos] | 0x20) == exponent_letter)
	{
		pos++;
		exponent_number = parse_exponent(body, &pos)!;
	}
	if (pos != body.len) return TYPE_MISMATCH~;

	if (is_hex) return hex_float_value(body, integer_end, fraction_start, fraction_end, exponent_number, negative);
	return decimal_float_value(body, integer_end, fraction_start, fraction_end, exponent_number, negative);
}

<* A validated decimal number, read by C3's `to_double` from a tidy copy ("[-]INT[.FRACTION]eEXP"). That reader
   answers FLOAT_OUT_OF_RANGE where Zig gives inf or a signed zero, so the out-of-range answer is decided here by the
   number's size: the position of its first non-zero digit plus the exponent. *>
fn double decimal_float_value(String body, sz integer_end, sz fraction_start, sz fraction_end, long exponent_number,
	bool negative) @private
{
	double? value;
	@pool()
	{
		DString tidy;
		tidy.init(tmem, body.len + 24);
		if (negative) tidy.append_char('-');
		if (integer_end == 0) tidy.append_char('0');
		tidy.append(body[:integer_end]);
		if (fraction_end > fraction_start)
		{
			tidy.append_char('.');
			tidy.append(body[fraction_start:fraction_end - fraction_start]);
		}
		tidy.appendf("e%d", exponent_number);
		value = tidy.str_view().to_double();
	};
	if (try number = value) return number;
	// The tidy copy is always a well-formed decimal, so the only refusal left is a number too big or too small for
	// a double (MALFORMED_FLOAT can't happen).
	long digits_before_point = (long)integer_end;
	long digit_index = 0;
	for (sz i = 0; i < integer_end; i++, digit_index++)
	{
		if (body[i] != '0') return out_of_range_float(digits_before_point - digit_index + exponent_number, negative);
	}
	for (sz i = fraction_start; i < fraction_end; i++, digit_index++)
	{
		if (body[i] != '0') return out_of_range_float(digits_before_point - digit_index + exponent_number, negative);
	}
	return negative ? -0.0 : 0.0;
}

<* inf for a huge number, zero for a tiny one, with the number's sign (Zig's answers). *>
fn double out_of_range_float(long magnitude, bool negative) @private
{
	if (magnitude > 0) return negative ? -double::inf : double::inf;
	return negative ? -0.0 : 0.0;
}

<* The digits of a hex float, as Zig's parsePartialNumberBase(base 16) reads them: up to 16 significant digits into a
   64-bit mantissa (wrapping, as Zig's `*%` / `+%`), the exponent in bits. Past 16 significant digits Zig re-reads
   the start while the mantissa is below 10^15 (Zig's min_n_digit_int is decimal even for hex) and marks the number
   "many digits"; that is copied as is. *>
fn double hex_float_value(String body, sz integer_end, sz fraction_start, sz fraction_end, long exponent_number,
	bool negative) @private
{
	const long MAX_MANTISSA_DIGITS = 16;
	const ulong RE_READ_LIMIT = 1_000_000_000_000_000; // min_n_digit_int(u64, 16) = 10^15
	ulong mantissa = 0;
	for (sz i = 0; i < integer_end; i++) mantissa = mantissa * 16 + (ulong)digit_value(body[i]);
	for (sz i = fraction_start; i < fraction_end; i++) mantissa = mantissa * 16 + (ulong)digit_value(body[i]);
	long digit_count = (long)integer_end + (long)(fraction_end - fraction_start);
	long exponent = -(long)(fraction_end - fraction_start) * 4 + exponent_number;
	bool many_digits = false;

	if (digit_count > MAX_MANTISSA_DIGITS)
	{
		digit_count -= MAX_MANTISSA_DIGITS;
		// leading '0's (and the '.') don't count as significant digits
		for (sz i = 0; i < body.len && (body[i] == '0' || body[i] == '.'); i++)
		{
			if (body[i] == '0') digit_count--;
		}
		if (digit_count > 0)
		{
			many_digits = true;
			mantissa = 0;
			sz pos = 0;
			while (mantissa < RE_READ_LIMIT && pos < body.len && digit_value(body[pos]) >= 0 && digit_value(body[pos]) < 16)
			{
				mantissa = mantissa * 16 + (ulong)digit_value(body[pos]);
				pos++;
			}
			if (mantissa >= RE_READ_LIMIT)
			{
				exponent = (long)integer_end - (long)pos;
			}
			else
			{
				pos++; // the '.'
				sz marker = pos;
				while (mantissa < RE_READ_LIMIT && pos < body.len && digit_value(body[pos]) >= 0 && digit_value(body[pos]) < 16)
				{
					mantissa = mantissa * 16 + (ulong)digit_value(body[pos]);
					pos++;
				}
				exponent = (long)marker - (long)pos;
			}
			exponent = exponent * 4 + exponent_number;
		}
	}
	return convert_hex_float(mantissa, exponent, many_digits, negative);
}

<* Zig's convertHex for f64 (from Go's strconv): mantissa * 2^exponent, rounded to nearest even. *>
fn double convert_hex_float(ulong mantissa, long exponent, bool many_digits, bool negative) @private
{
	const long MAX_EXP = 1023;
	const long MIN_EXP = -1022;
	const int MANTISSA_BITS = 52;
	const int FRACTIONAL_BITS = 52;
	const int EXP_BITS = 11;
	const long EXP_BIAS = MIN_EXP - 1;

	if (mantissa == 0) return negative ? -0.0 : 0.0;
	exponent += FRACTIONAL_BITS;
	while (mantissa != 0 && mantissa >> (MANTISSA_BITS + 2) == 0)
	{
		mantissa <<= 1;
		exponent -= 1;
	}
	if (many_digits) mantissa |= 1;
	while (mantissa >> (1 + FRACTIONAL_BITS + 2) != 0)
	{
		mantissa = (mantissa >> 1) | (mantissa & 1);
		exponent += 1;
	}
	// denormalize a too-small number in hopes of making it representable (-2 for the rounding bits)
	while (mantissa > 1 && exponent < MIN_EXP - 2)
	{
		mantissa = (mantissa >> 1) | (mantissa & 1);
		exponent += 1;
	}
	// round using the two bottom bits
	ulong round = mantissa & 3;
	mantissa >>= 2;
	round |= mantissa & 1; // round to even
	exponent += 2;
	if (round == 3)
	{
		mantissa += 1;
		if (mantissa == 1UL << (1 + FRACTIONAL_BITS))
		{
			mantissa >>= 1;
			exponent += 1;
		}
	}
	if (mantissa >> FRACTIONAL_BITS == 0) exponent = EXP_BIAS; // denormal or zero
	if (exponent > MAX_EXP) return negative ? -double::inf : double::inf;
	ulong bits = mantissa & ((1UL << MANTISSA_BITS) - 1);
	bits |= ((ulong)(exponent - EXP_BIAS) & ((1UL << EXP_BITS) - 1)) << MANTISSA_BITS;
	if (negative) bits |= 1UL << (MANTISSA_BITS + EXP_BITS);
	return bitcast(bits, double);
}
