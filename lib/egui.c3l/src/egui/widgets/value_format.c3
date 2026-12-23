<*
 How a number is written, read back, and applied while being edited (egui/src/widgets/value_format.rs).
 Used by DragValue, Slider and RangeSlider.
*>
module egui;
import emath, epaint, std::math @norecurse, std::core::string;

<*
 Formats a value for display, given the range of decimals it may show (Rust: `NumFormatter`, a closure
 `Fn(f64, RangeInclusive<usize>) -> String`). Allocate the text with `allocator`; `user` is the pointer given
 to `custom_formatter`.
*>
alias NumFormatter = fn String(Allocator allocator, double value, sz min_decimals, sz max_decimals, void* user);

<*
 Parses what the user typed (Rust: `NumParser`, a closure `Fn(&str) -> Option<f64>`); a fault means "not a number".
 `user` is the pointer given to `custom_parser`.
*>
alias NumParser = fn double?(String text, void* user);

<* The text could not be parsed as a number. *>
excuse NOT_A_NUMBER;

<* Rust's `MINUS_CHAR_STR`: the typographic minus sign used when formatting negative numbers. *>
const String MINUS_CHAR_STR = "\u2212";

<*
 How a number is written, read back, and applied while being edited. Rust: `egui::ValueFormat`.
 Owned by `DragValue`, and by `Slider` and `RangeSlider` for the numbers they show beside the rail.
 The fields are Rust's public fields; the builder methods have the Rust names (fields carry a trailing `_`).
 Rust's binary/octal/hexadecimal closures capture their width: here they are the `radix_*` fields, used when
 no `custom_formatter_` is set.
*>
struct ValueFormat
{
	String prefix_;  // shown before the number, e.g. "x: "
	String suffix_;  // shown after the number, e.g. a unit
	sz min_decimals_;  // show at least this many decimals
	bool has_max_decimals;  // is `max_decimals_` set (Rust: `Option`)
	sz max_decimals_;  // show at most this many decimals, and round values to it
	NumFormatter custom_formatter_;  // turns a value into text (null: the default formatter)
	void* custom_formatter_user;  // passed to `custom_formatter_`
	NumParser custom_parser_;  // turns text back into a value (null: plain decimal numbers)
	void* custom_parser_user;  // passed to `custom_parser_`
	bool update_while_editing_;  // apply each keystroke while typing, rather than on enter
	uint radix;  // 2, 8 or 16 after binary/octal/hexadecimal; 0 otherwise
	sz radix_min_width;  // pad with zeros to this many digits
	bool radix_twos_complement;  // negative numbers as two's complement instead of a minus sign
	bool radix_upper;  // upper case hexadecimal digits
}

<*
 Show a prefix before the number, e.g. "x: ". Rust: `ValueFormat::prefix`.

 Goes in front of any prefix already set, so `.prefix("b").prefix("a")` shows `ab`.
*>
fn ValueFormat ValueFormat.prefix(self, String prefix)
{
	self.prefix_ = self.prefix_.len == 0 ? prefix : string::tformat("%s%s", prefix, self.prefix_);
	return self;
}

<*
 Add a suffix to the number, this can be e.g. a unit (a degree sign or " m"). Rust: `ValueFormat::suffix`.

 Goes after any suffix already set, so `.suffix("a").suffix("b")` shows `ab`.
*>
fn ValueFormat ValueFormat.suffix(self, String suffix)
{
	self.suffix_ = self.suffix_.len == 0 ? suffix : string::tformat("%s%s", self.suffix_, suffix);
	return self;
}

<* Show at least this many decimals. Rust: `ValueFormat::min_decimals`. *>
fn ValueFormat ValueFormat.min_decimals(self, sz min_decimals) { self.min_decimals_ = min_decimals; return self; }

<* Show at most this many decimals; values are also rounded to it. Rust: `ValueFormat::max_decimals`. *>
fn ValueFormat ValueFormat.max_decimals(self, sz max_decimals)
{
	self.has_max_decimals = true;
	self.max_decimals_ = max_decimals;
	return self;
}

<* Set the maximum number of decimals, or null to let the widget pick. Rust: `ValueFormat::max_decimals_opt`. *>
fn ValueFormat ValueFormat.max_decimals_opt(self, sz* max_decimals)
{
	self.has_max_decimals = max_decimals != null;
	self.max_decimals_ = max_decimals ? *max_decimals : 0;
	return self;
}

<* Show exactly this many decimals; values are also rounded to it. Rust: `ValueFormat::fixed_decimals`. *>
fn ValueFormat ValueFormat.fixed_decimals(self, sz num_decimals)
{
	self.min_decimals_ = num_decimals;
	return self.max_decimals(num_decimals);
}

<*
 Set custom formatter defining how numbers are converted into text. Rust: `ValueFormat::custom_formatter`.

 A custom formatter takes a `double` for the numeric value and the decimal range, i.e. minimum and maximum
 number of decimal places shown.

 See also `ValueFormat.custom_parser`.
*>
fn ValueFormat ValueFormat.custom_formatter(self, NumFormatter formatter, void* user = null)
{
	self.custom_formatter_ = formatter;
	self.custom_formatter_user = user;
	return self;
}

<*
 Set custom parser defining how the text input is parsed into a number. Rust: `ValueFormat::custom_parser`.

 A custom parser takes a `String` to parse into a number and returns a `double` if it was successfully parsed,
 or a fault otherwise.

 See also `ValueFormat.custom_formatter`.
*>
fn ValueFormat ValueFormat.custom_parser(self, NumParser parser, void* user = null)
{
	self.custom_parser_ = parser;
	self.custom_parser_user = user;
	return self;
}

<* Format and parse with `radix` (2, 8, 16). *>
fn ValueFormat ValueFormat.with_radix(self, uint radix, sz min_width, bool twos_complement, bool upper) @private
{
	self.custom_formatter_ = null;
	self.custom_parser_ = null;
	self.radix = radix;
	self.radix_min_width = min_width;
	self.radix_twos_complement = twos_complement;
	self.radix_upper = upper;
	return self;
}

<*
 Display and parse numbers as binary integers. Floating point numbers are *not* supported. Rust: `ValueFormat::binary`.

 `min_width` specifies the minimum number of displayed digits; if the number is shorter than this, it will be
 prefixed with additional 0s to match `min_width`.

 If `twos_complement` is true, negative values will be displayed as the 2's complement representation.
 Otherwise they will be prefixed with a '-' sign.
 @require min_width > 0 : "ValueFormat::binary: `min_width` must be greater than 0"
*>
fn ValueFormat ValueFormat.binary(self, sz min_width, bool twos_complement) => self.with_radix(2, min_width, twos_complement, false);

<*
 Display and parse numbers as octal integers. Floating point numbers are *not* supported. Rust: `ValueFormat::octal`.

 `min_width` specifies the minimum number of displayed digits; if the number is shorter than this, it will be
 prefixed with additional 0s to match `min_width`.

 If `twos_complement` is true, negative values will be displayed as the 2's complement representation.
 Otherwise they will be prefixed with a '-' sign.
 @require min_width > 0 : "ValueFormat::octal: `min_width` must be greater than 0"
*>
fn ValueFormat ValueFormat.octal(self, sz min_width, bool twos_complement) => self.with_radix(8, min_width, twos_complement, false);

<*
 Display and parse numbers as hexadecimal integers (`upper`: A-F). Floating point numbers are *not* supported.
 Rust: `ValueFormat::hexadecimal`.

 `min_width` specifies the minimum number of displayed digits; if the number is shorter than this, it will be
 prefixed with additional 0s to match `min_width`.

 If `twos_complement` is true, negative values will be displayed as the 2's complement representation.
 Otherwise they will be prefixed with a '-' sign.
 @require min_width > 0 : "ValueFormat::hexadecimal: `min_width` must be greater than 0"
*>
fn ValueFormat ValueFormat.hexadecimal(self, sz min_width, bool twos_complement, bool upper)
	=> self.with_radix(16, min_width, twos_complement, upper);

<*
 Update the value on each key press when text-editing the value. Rust: `ValueFormat::update_while_editing`.

 Default: `true`. If `false`, the value will only be updated when user presses enter or deselects the value.
*>
fn ValueFormat ValueFormat.update_while_editing(self, bool update) { self.update_while_editing_ = update; return self; }

<* Round `value` to `max_decimals`, if set. Rust: `ValueFormat::round`. *>
fn double ValueFormat.round(&self, double value)
	=> self.has_max_decimals ? emath::round_to_decimals(value, (int)self.max_decimals_) : value;

<*
 Write `value` with between `min_decimals` and `max_decimals` decimals: the custom formatter, a radix, or else
 `default_formatter` (normally `Style.number_formatter`; null: `emath::format_with_decimals_in_range`).
*>
fn String ValueFormat.format_value(&self, Allocator allocator, double value, sz min_decimals, sz max_decimals, NumberFormatter* default_formatter = null)
{
	if (self.custom_formatter_) return self.custom_formatter_(allocator, value, min_decimals, max_decimals, self.custom_formatter_user);
	if (self.radix) return format_radix(allocator, value, self.radix, self.radix_min_width, self.radix_twos_complement, self.radix_upper);
	if (default_formatter) return default_formatter.format(value, (usz)min_decimals, (usz)max_decimals, allocator);
	return emath::format_with_decimals_in_range(allocator, value, (sz)min_decimals, (sz)max_decimals);
}

<* Read back typed text (the custom parser, a radix, or plain decimal numbers). *>
fn double? ValueFormat.parse(&self, String text)
{
	if (self.custom_parser_) return self.custom_parser_(text, self.custom_parser_user);
	if (self.radix) return parse_radix(text, self.radix);
	return default_parser(text);
}

<*
 An integer in `radix`, zero padded to `min_width` digits (Rust's `format!("{:0>w$b}")` etc.). A single
 allocation from `allocator` that the caller frees with `text.free(allocator)`.
*>
fn String format_radix(Allocator allocator, double n, uint radix, sz min_width, bool twos_complement, bool upper)
{
	long v = (long)n;
	bool negative = !twos_complement && n < 0.0;
	ulong u = negative ? (ulong)(-(v)) : (ulong)v;
	char[64] digits;
	sz len = 0;
	do
	{
		uint d = (uint)(u % radix);
		digits[len++] = d < 10 ? (char)('0' + d) : (char)((upper ? 'A' : 'a') + d - 10);
		u /= radix;
	} while (u != 0);
	DString out = dstring::new_with_capacity(tmem, min_width + len + 3);
	if (negative) out.append(MINUS_CHAR_STR);
	for (sz i = len; i < min_width; i++) out.append('0');
	for (sz i = len; i > 0; i--) out.append(digits[i - 1]);
	return out.str_view().copy(allocator);
}

<* Parse an integer in `radix` (Rust: `i64::from_str_radix`): an optional sign, then digits only. *>
fn double? parse_radix(String text, uint radix)
{
	if (text.len == 0) return NOT_A_NUMBER~;
	bool negative = false;
	sz i = 0;
	if (text[0] == '-' || text[0] == '+')
	{
		negative = text[0] == '-';
		i = 1;
		if (text.len == 1) return NOT_A_NUMBER~;
	}
	long v = 0;
	for (; i < text.len; i++)
	{
		char c = text[i];
		uint d;
		switch
		{
			case c >= '0' && c <= '9': d = c - '0';
			case c >= 'a' && c <= 'z': d = c - 'a' + 10;
			case c >= 'A' && c <= 'Z': d = c - 'A' + 10;
			default: return NOT_A_NUMBER~;
		}
		if (d >= radix) return NOT_A_NUMBER~;
		v = v * radix + d;
	}
	return (double)(negative ? -v : v);
}

<*
 Parse a plain decimal number, ignoring whitespace (also thousands separators) and accepting the typographic
 minus sign. Rust: `drag_value::default_parser`.
*>
fn double? default_parser(String text)
{
	DString s = dstring::temp_with_capacity(text.len);
	sz i = 0;
	while (i < text.len)
	{
		sz n;
		uint c = epaint::decode_utf8(text, i, &n);
		i += n;
		if (is_whitespace_char(c)) continue;
		if (c == 0x2212)
		{
			s.append('-');
			continue;
		}
		s.append_char32(c);
	}
	String t = s.str_view();
	if (t.len == 0) return NOT_A_NUMBER~;
	// Only plain numbers: digits, one '.', an exponent, a leading sign; plus "inf"/"nan" like Rust's `f64::from_str`.
	foreach (c : t)
	{
		if (!((c >= '0' && c <= '9') || c == '.' || c == '-' || c == '+' || c == 'e' || c == 'E'
			|| c == 'i' || c == 'n' || c == 'f' || c == 'a' || c == 'I' || c == 'N' || c == 'F' || c == 'A'))
		{
			return NOT_A_NUMBER~;
		}
	}
	return t.to_double() ?? NOT_A_NUMBER~;
}

<* Unicode whitespace (Rust: `char::is_whitespace`). *>
fn bool is_whitespace_char(uint c)
{
	switch (c)
	{
		case ' ': case '\t': case '\n': case '\r': case 0x0B: case 0x0C: case 0x85: case 0xA0: case 0x1680:
		case 0x2028: case 0x2029: case 0x202F: case 0x205F: case 0x3000:
			return true;
		default:
			return c >= 0x2000 && c <= 0x200A;
	}
}

module egui::value_format;
import egui;

<* The default format: no prefix/suffix, automatic decimals, updates while typing. Rust: `ValueFormat::default()`. *>
fn ValueFormat default_() => { .update_while_editing_ = true };
