// The widget styling framework: the CSS-like text format, its parser and writer (a C3 extension).
//
//   // comments: `// line` and `/* block */`
//   @theme "Aurora";              // the theme's name
//   @base dark;                   // egui's dark or light Visuals as the base layer
//   $accent: #7c5cff;             // variables, used as `$accent`
//   @visuals { panel-fill: #10121a; hovered-bg-fill: #2a2f45; selection-stroke: 1 $accent; }
//   button, selectable { border-radius: 6; padding: 4 10; transition: 120ms ease-out; }
//   button.primary:hover { background: linear-gradient(90deg, $accent, #00c2ff); }
//   window .toolbar > button { box-shadow: 0 2 6 0 rgba(0, 0, 0, 0.4), inset 0 1 0 0 #ffffff20; }
//
// Lengths are points (a `px` / `pt` suffix is allowed), times `ms` or `s`, angles `deg` / `rad` / `turn` or
// `to right` etc. Colors: `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()`, `rgba()` (unmultiplied, alpha 0..1),
// a few names (`white`, `black`, `red`, ..., `transparent`).
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list, std::io;

// ---------------------------------------------------------------------------
// Errors

<* Where and why parsing failed. *>
struct StyleParseError
{
	fault code;          // the fault returned
	uint line;           // 1-based
	uint column;         // 1-based, in bytes
	char[200] buf;
	usz len;
}

<* The error message. *>
fn String StyleParseError.message(&self) => (String)self.buf[:self.len];

<* `line:column: message`. *>
fn sz? StyleParseError.to_format(&self, Formatter* f) @dynamic => f.printf("%d:%d: %s", self.line, self.column, self.message());

// ---------------------------------------------------------------------------
// Parser

<* The state of one `StyleSheet.add_rules` call. *>
struct StyleParser @private
{
	String text;
	usz pos;
	StyleSheet* sheet;
	StyleParseError* err;
}

<*
 Parse `text` and add its rules, variables and settings to this sheet. On failure nothing after the error is
 added; `error` (if given) gets the line, column and message.

 @return? STYLE_SYNTAX_ERROR, STYLE_UNKNOWN_PROPERTY, STYLE_BAD_VALUE, STYLE_UNKNOWN_SELECTOR, STYLE_UNKNOWN_VARIABLE, STYLE_TOO_MANY
*>
fn void? StyleSheet.add_rules(&self, String text, StyleParseError* error = null)
{
	StyleParser p = { .text = text, .sheet = self, .err = error };
	@pool()
	{
		p.parse_sheet()!;
	};
}

<*
 Add one rule from a selector list and declarations, e.g. `add_rule("button.primary:hover", "background: #f00")`.
 @return? STYLE_SYNTAX_ERROR, STYLE_UNKNOWN_PROPERTY, STYLE_BAD_VALUE, STYLE_UNKNOWN_SELECTOR, STYLE_UNKNOWN_VARIABLE, STYLE_TOO_MANY
*>
fn void? StyleSheet.add_rule(&self, String selector, String declarations, StyleParseError* error = null)
{
	@pool()
	{
		self.add_rules(string::tformat("%s { %s }", selector, declarations), error)!;
	};
}

<* Record an error at byte `at` and return `code`. *>
fn fault StyleParser.fail(&self, usz at, fault code, String fmt, args...)
{
	if (self.err)
	{
		uint line = 1;
		uint col = 1;
		for (usz i = 0; i < at && i < self.text.len; i++)
		{
			if (self.text[i] == '\n')
			{
				line++;
				col = 1;
			}
			else
			{
				col++;
			}
		}
		self.err.code = code;
		self.err.line = line;
		self.err.column = col;
		String msg = string::tformat(fmt, ...args);
		usz n = math::min((usz)msg.len, (usz)self.err.buf.len);
		self.err.buf[:n] = msg[:n];
		self.err.len = n;
	}
	return code;
}

<* Skip whitespace and comments. *>
fn void StyleParser.skip_ws(&self) @private
{
	while (self.pos < self.text.len)
	{
		char c = self.text[self.pos];
		if (c == ' ' || c == '\t' || c == '\n' || c == '\r')
		{
			self.pos++;
			continue;
		}
		if (c == '/' && self.pos + 1 < self.text.len)
		{
			char d = self.text[self.pos + 1];
			if (d == '/')
			{
				while (self.pos < self.text.len && self.text[self.pos] != '\n') self.pos++;
				continue;
			}
			if (d == '*')
			{
				usz end = self.pos + 2;
				while (end + 1 < self.text.len && !(self.text[end] == '*' && self.text[end + 1] == '/')) end++;
				self.pos = math::min(end + 2, (usz)self.text.len);
				continue;
			}
		}
		break;
	}
}

fn bool is_ident_char(char c) @private => c.is_alnum() || c == '-' || c == '_';

<* Read an identifier (letters, digits, `-`, `_`). *>
fn String StyleParser.ident(&self) @private
{
	usz start = self.pos;
	while (self.pos < self.text.len && is_ident_char(self.text[self.pos])) self.pos++;
	return self.text[start:self.pos - start];
}

<* Expect character `c` (after whitespace). *>
fn void? StyleParser.expect(&self, char c) @private
{
	self.skip_ws();
	if (self.pos >= self.text.len || self.text[self.pos] != c)
	{
		return self.fail(self.pos, STYLE_SYNTAX_ERROR, "expected '%c'", c)~;
	}
	self.pos++;
}

<* The raw text up to (not including) the next `;` or `}` outside parentheses and quotes, trimmed. *>
fn String StyleParser.raw_value(&self, usz* start_out) @private
{
	self.skip_ws();
	usz start = self.pos;
	int depth = 0;
	char quote = 0;
	while (self.pos < self.text.len)
	{
		char c = self.text[self.pos];
		if (quote)
		{
			if (c == quote) quote = 0;
		}
		else if (c == '"' || c == '\'')
		{
			quote = c;
		}
		else if (c == '(')
		{
			depth++;
		}
		else if (c == ')')
		{
			depth--;
		}
		else if (depth <= 0 && (c == ';' || c == '}'))
		{
			break;
		}
		self.pos++;
	}
	*start_out = start;
	return self.text[start:self.pos - start].trim();
}

<* The whole sheet. *>
fn void? StyleParser.parse_sheet(&self) @private
{
	while (true)
	{
		self.skip_ws();
		if (self.pos >= self.text.len) return;
		char c = self.text[self.pos];
		if (c == '@')
		{
			self.parse_at_rule()!;
		}
		else if (c == '$')
		{
			self.parse_var()!;
		}
		else
		{
			self.parse_rule()!;
		}
	}
}

<* `$name: value;` *>
fn void? StyleParser.parse_var(&self) @private
{
	self.pos++;
	usz at = self.pos;
	String name = self.ident();
	if (!name.len) return self.fail(at, STYLE_SYNTAX_ERROR, "expected a variable name after '$'")~;
	self.expect(':')!;
	usz vstart;
	String raw = self.raw_value(&vstart);
	String value = self.expand_vars(raw, vstart)!;
	self.sheet.set_var(name, value);
	self.end_declaration()!;
}

<* After a value: `;`, or nothing before a `}` / the end. *>
fn void? StyleParser.end_declaration(&self) @private
{
	self.skip_ws();
	if (self.pos < self.text.len && self.text[self.pos] == ';') self.pos++;
}

<* Replace `$name` references in `raw` (which starts at byte `at`) by their values. *>
fn String? StyleParser.expand_vars(&self, String raw, usz at) @private
{
	if (!raw.contains("$")) return raw;
	DString out;
	out.tinit();
	for (usz i = 0; i < raw.len; i++)
	{
		if (raw[i] != '$')
		{
			out.append_char(raw[i]);
			continue;
		}
		usz j = i + 1;
		while (j < raw.len && is_ident_char(raw[j])) j++;
		String name = raw[i + 1:j - i - 1];
		String? v = self.sheet.get_var(name);
		if (catch v) return self.fail(at + i, STYLE_UNKNOWN_VARIABLE, "unknown variable '$%s'", name)~;
		out.append(v);
		i = j - 1;
	}
	return out.str_view();
}

<* `@theme "name";`, `@base dark;`, `@visuals { ... }`. *>
fn void? StyleParser.parse_at_rule(&self) @private
{
	usz at = self.pos;
	self.pos++;
	String kw = self.ident();
	switch (kw)
	{
		case "theme":
			usz vstart;
			String v = self.raw_value(&vstart);
			self.sheet.set_name(unquote(v));
			self.end_declaration()!;
		case "base":
			usz vstart;
			String v = self.raw_value(&vstart);
			switch (v)
			{
				case "dark": self.sheet.base = DARK;
				case "light": self.sheet.base = LIGHT;
				default: return self.fail(vstart, STYLE_BAD_VALUE, "@base must be 'dark' or 'light', not '%s'", v)~;
			}
			self.sheet.has_base = true;
			self.end_declaration()!;
		case "visuals":
			self.expect('{')!;
			while (true)
			{
				self.skip_ws();
				if (self.pos >= self.text.len) return self.fail(self.pos, STYLE_SYNTAX_ERROR, "unterminated @visuals block")~;
				if (self.text[self.pos] == '}')
				{
					self.pos++;
					break;
				}
				self.parse_visuals_decl()!;
			}
		default:
			return self.fail(at, STYLE_SYNTAX_ERROR, "unknown at-rule '@%s'", kw)~;
	}
}

<* `key: value;` inside `@visuals`. *>
fn void? StyleParser.parse_visuals_decl(&self) @private
{
	usz at = self.pos;
	String key = self.ident();
	if (!key.len) return self.fail(at, STYLE_SYNTAX_ERROR, "expected a @visuals key")~;
	self.expect(':')!;
	usz vstart;
	String raw = self.raw_value(&vstart);
	String value = self.expand_vars(raw, vstart)!;
	VisualsSetting s;
	bool found = false;
	foreach (f : VisualsField::values)
	{
		if (!f.per_state)
		{
			if (f.css == key)
			{
				s.field = f;
				found = true;
				break;
			}
			continue;
		}
		foreach (si, sn : VISUALS_STATE_NAMES)
		{
			if (key.len == sn.len + 1 + f.css.len && key.starts_with(sn) && key[sn.len] == '-' && key[sn.len + 1..] == f.css)
			{
				s.field = f;
				s.state = (char)si;
				found = true;
				break;
			}
		}
		if (found) break;
	}
	if (!found) return self.fail(at, STYLE_UNKNOWN_PROPERTY, "unknown @visuals key '%s'", key)~;
	StyleValueReader r = { value, 0, vstart, self };
	switch (s.field.value_type)
	{
		case 0: s.color = r.color()!;
		case 1: s.stroke = r.stroke()!;
		case 2: s.value = r.number()!;
		default:
			String b = r.word();
			switch (b)
			{
				case "true": s.flag = true;
				case "false": s.flag = false;
				default: return self.fail(vstart, STYLE_BAD_VALUE, "expected true or false")~;
			}
	}
	r.expect_end()!;
	self.sheet.visuals_settings.push(s);
	self.end_declaration()!;
}

<* `selectors { declarations }` *>
fn void? StyleParser.parse_rule(&self) @private
{
	usz sel_start = self.pos;
	while (self.pos < self.text.len && self.text[self.pos] != '{' && self.text[self.pos] != '}' && self.text[self.pos] != ';') self.pos++;
	if (self.pos >= self.text.len || self.text[self.pos] != '{')
	{
		return self.fail(sel_start, STYLE_SYNTAX_ERROR, "expected '{' after the selector")~;
	}
	String sel_text = self.text[sel_start:self.pos - sel_start];
	List{StyleSelector} selectors;
	selectors.tinit();
	usz part_start = 0;
	for (usz i = 0; i <= sel_text.len; i++)
	{
		if (i < sel_text.len && sel_text[i] != ',') continue;
		String one = sel_text[part_start:i - part_start];
		selectors.push(self.parse_selector(one, sel_start + part_start)!);
		part_start = i + 1;
	}
	self.pos++; // '{'
	StyleProps props;
	while (true)
	{
		self.skip_ws();
		if (self.pos >= self.text.len) return self.fail(sel_start, STYLE_SYNTAX_ERROR, "unterminated rule (missing '}')")~;
		if (self.text[self.pos] == '}')
		{
			self.pos++;
			break;
		}
		self.parse_declaration(&props)!;
	}
	foreach (s : selectors) self.sheet.push_rule(s, props);
}

<* One selector (no commas), starting at byte `at`. *>
fn StyleSelector? StyleParser.parse_selector(&self, String text, usz at) @private
{
	StyleSelector sel;
	usz i = 0;
	StyleCombinator comb = DESCENDANT;
	while (true)
	{
		while (i < text.len && (text[i] == ' ' || text[i] == '\t' || text[i] == '\n' || text[i] == '\r')) i++;
		if (i >= text.len) break;
		if (text[i] == '>')
		{
			if (sel.len == 0) return self.fail(at + i, STYLE_SYNTAX_ERROR, "a selector can't start with '>'")~;
			comb = CHILD;
			i++;
			continue;
		}
		if (sel.len >= STYLE_MAX_COMPOUNDS) return self.fail(at + i, STYLE_TOO_MANY, "a selector has at most %d parts", STYLE_MAX_COMPOUNDS)~;
		StyleCompound c = { .combinator = comb };
		comb = DESCENDANT;
		usz cstart = i;
		if (text[i] == '*')
		{
			i++;
		}
		else if (is_ident_char(text[i]))
		{
			usz s = i;
			while (i < text.len && is_ident_char(text[i])) i++;
			String name = text[s:i - s];
			WidgetKind? k = widget_kind_from_css(name);
			if (catch k) return self.fail(at + s, STYLE_UNKNOWN_SELECTOR, "unknown widget kind '%s'", name)~;
			c.kind = k;
		}
		while (i < text.len && (text[i] == '.' || text[i] == '#' || text[i] == ':'))
		{
			char sigil = text[i];
			usz s = ++i;
			while (i < text.len && is_ident_char(text[i])) i++;
			String name = text[s:i - s];
			if (!name.len) return self.fail(at + s, STYLE_SYNTAX_ERROR, "expected a name after '%c'", sigil)~;
			switch (sigil)
			{
				case '.':
					if (c.class_count >= STYLE_MAX_SELECTOR_CLASSES) return self.fail(at + s, STYLE_TOO_MANY, "at most %d classes per compound", STYLE_MAX_SELECTOR_CLASSES)~;
					c.classes[c.class_count++] = self.sheet.intern(name);
				case '#':
					c.has_id = true;
					c.id_name = self.sheet.intern(name);
					c.id = id::new(c.id_name);
				default:
					StyleStates? st = style_state_from_css(name);
					if (catch st) return self.fail(at + s, STYLE_UNKNOWN_SELECTOR, "unknown pseudo-class ':%s'", name)~;
					c.states = c.states.union_(st);
			}
		}
		if (i == cstart) return self.fail(at + i, STYLE_SYNTAX_ERROR, "unexpected '%c' in selector", text[i])~;
		sel.parts[sel.len++] = c;
	}
	if (sel.len == 0) return self.fail(at, STYLE_SYNTAX_ERROR, "empty selector")~;
	if (comb == CHILD) return self.fail(at + text.len, STYLE_SYNTAX_ERROR, "a selector can't end with '>'")~;
	return sel;
}

<* `name: value;` inside a rule. *>
fn void? StyleParser.parse_declaration(&self, StyleProps* props) @private
{
	usz at = self.pos;
	String name = self.ident();
	if (!name.len) return self.fail(at, STYLE_SYNTAX_ERROR, "expected a property name")~;
	self.expect(':')!;
	usz vstart;
	String raw = self.raw_value(&vstart);
	if (!raw.len) return self.fail(vstart, STYLE_BAD_VALUE, "missing value for '%s'", name)~;
	String value = self.expand_vars(raw, vstart)!;
	StyleValueReader r = { value, 0, vstart, self };
	r.property(name, at, props)!;
	r.expect_end()!;
	self.end_declaration()!;
}

fn String unquote(String s) @private
{
	if (s.len >= 2 && (s[0] == '"' || s[0] == '\'') && s[^1] == s[0]) return s[1:s.len - 2];
	return s;
}

// ---------------------------------------------------------------------------
// Values

<* Reads one property value. *>
struct StyleValueReader @private
{
	String s;
	usz pos;
	usz at;               // byte offset of `s` in the parsed text (for errors)
	StyleParser* parser;
}

fn void StyleValueReader.skip_ws(&self) @private
{
	while (self.pos < self.s.len && (self.s[self.pos] == ' ' || self.s[self.pos] == '\t' || self.s[self.pos] == '\n' || self.s[self.pos] == '\r')) self.pos++;
}

fn bool StyleValueReader.at_end(&self) @private
{
	self.skip_ws();
	return self.pos >= self.s.len;
}

fn char StyleValueReader.peek(&self) @private
{
	self.skip_ws();
	return self.pos < self.s.len ? self.s[self.pos] : 0;
}

fn fault StyleValueReader.bad(&self, String fmt, args...)
	=> self.parser.fail(self.at + self.pos, STYLE_BAD_VALUE, fmt, ...args);

fn void? StyleValueReader.expect_end(&self) @private
{
	if (!self.at_end()) return self.bad("unexpected '%s'", self.s[self.pos..])~;
}

<* Consume `c` if it is next. *>
fn bool StyleValueReader.eat(&self, char c) @private
{
	if (self.peek() != c) return false;
	self.pos++;
	return true;
}

fn void? StyleValueReader.expect(&self, char c) @private
{
	if (!self.eat(c)) return self.bad("expected '%c'", c)~;
}

<* A word (identifier); "" if none. *>
fn String StyleValueReader.word(&self) @private
{
	self.skip_ws();
	usz start = self.pos;
	while (self.pos < self.s.len && is_ident_char(self.s[self.pos])) self.pos++;
	return self.s[start:self.pos - start];
}

<* Is the next token a word equal to `w`? (Not consumed.) *>
fn bool StyleValueReader.next_word_is(&self, String w) @private
{
	usz save = self.pos;
	String got = self.word();
	self.pos = save;
	return got == w;
}

<* Is a number next? *>
fn bool StyleValueReader.at_number(&self) @private
{
	char c = self.peek();
	if (c.is_digit() || c == '.') return true;
	if ((c == '-' || c == '+') && self.pos + 1 < self.s.len) return self.s[self.pos + 1].is_digit() || self.s[self.pos + 1] == '.';
	return false;
}

<* A number and its unit (`px`, `%`, `deg`, `ms`, ...; "" for none). *>
fn float? StyleValueReader.number_unit(&self, String* unit) @private
{
	if (!self.at_number()) return self.bad("expected a number")~;
	usz start = self.pos;
	if (self.s[self.pos] == '-' || self.s[self.pos] == '+') self.pos++;
	while (self.pos < self.s.len && (self.s[self.pos].is_digit() || self.s[self.pos] == '.')) self.pos++;
	String num = self.s[start:self.pos - start];
	float? v = num.to_float();
	if (catch v) return self.bad("bad number '%s'", num)~;
	usz ustart = self.pos;
	while (self.pos < self.s.len && (self.s[self.pos].is_alpha() || self.s[self.pos] == '%')) self.pos++;
	*unit = self.s[ustart:self.pos - ustart];
	return v;
}

<* A length in points (`px` / `pt` allowed). *>
fn float? StyleValueReader.number(&self) @private
{
	String unit;
	usz save = self.pos;
	float v = self.number_unit(&unit)!;
	switch (unit)
	{
		case "":
		case "px":
		case "pt": return v;
		default:
			self.pos = save;
			return self.bad("unexpected unit '%s' (lengths are points)", unit)~;
	}
}

<* A number or percentage, as a fraction (`50%` = 0.5). *>
fn float? StyleValueReader.fraction(&self) @private
{
	String unit;
	float v = self.number_unit(&unit)!;
	if (unit == "%") return v / 100.0f;
	if (unit == "") return v;
	return self.bad("expected a number or a percentage")~;
}

<* A time in seconds (`150ms`, `0.2s`). *>
fn float? StyleValueReader.time(&self) @private
{
	String unit;
	float v = self.number_unit(&unit)!;
	switch (unit)
	{
		case "ms": return v / 1000.0f;
		case "s":
		case "": return v;
		default: return self.bad("expected a time (ms or s)")~;
	}
}

<* An angle in degrees (`90deg`, `0.25turn`, `1.57rad`). *>
fn float? StyleValueReader.angle(&self) @private
{
	String unit;
	float v = self.number_unit(&unit)!;
	switch (unit)
	{
		case "deg":
		case "": return v;
		case "rad": return v * 180.0f / (float)math::PI;
		case "turn": return v * 360.0f;
		default: return self.bad("expected an angle (deg, rad or turn)")~;
	}
}

<* 1 to 4 lengths, expanded like CSS (`a` / `a b` / `a b c` / `a b c d` -> top right bottom left). *>
fn float[<4>]? StyleValueReader.box4(&self) @private
{
	float[4] v;
	usz n = 0;
	while (n < 4 && self.at_number()) v[n++] = self.number()!;
	if (n == 0) return self.bad("expected 1 to 4 lengths")~;
	switch (n)
	{
		case 1: return { v[0], v[0], v[0], v[0] };
		case 2: return { v[0], v[1], v[0], v[1] };
		case 3: return { v[0], v[1], v[2], v[1] };
		default: return { v[0], v[1], v[2], v[3] };
	}
}

<* Is a color next? *>
fn bool StyleValueReader.at_color(&self) @private
{
	char c = self.peek();
	if (c == '#') return true;
	if (!c.is_alpha()) return false;
	usz save = self.pos;
	String w = self.word();
	self.pos = save;
	if (w == "rgb" || w == "rgba") return true;
	return @ok(named_color(w));
}

<* A color. *>
fn Color32? StyleValueReader.color(&self) @private
{
	char c = self.peek();
	if (c == '#')
	{
		usz start = ++self.pos;
		while (self.pos < self.s.len && self.s[self.pos].is_xdigit()) self.pos++;
		String hex = self.s[start:self.pos - start];
		char[4] ch = { 0, 0, 0, 255 };
		switch (hex.len)
		{
			case 3:
			case 4:
				for (usz i = 0; i < hex.len; i++) ch[i] = hex_digit(hex[i]) * 17;
			case 6:
			case 8:
				for (usz i = 0; i < hex.len / 2; i++) ch[i] = hex_digit(hex[2 * i]) * 16 + hex_digit(hex[2 * i + 1]);
			default:
				self.pos = start - 1;
				return self.bad("bad color '#%s'", hex)~;
		}
		return premultiply(ch[0], ch[1], ch[2], ch[3]);
	}
	usz save = self.pos;
	String w = self.word();
	if (w == "rgb" || w == "rgba")
	{
		self.expect('(')!;
		float[4] v = { 0, 0, 0, 1 };
		for (int i = 0; i < 4; i++)
		{
			if (i > 0)
			{
				if (i == 3 && self.peek() == ')') break;
				if (!self.eat(',') && !self.eat('/') && !self.at_number()) return self.bad("expected ','")~;
			}
			if (i < 3)
			{
				String unit;
				float x = self.number_unit(&unit)!;
				v[i] = unit == "%" ? x * 2.55f : x;
			}
			else
			{
				v[i] = self.fraction()!;
			}
		}
		self.expect(')')!;
		return premultiply(to_u8(v[0]), to_u8(v[1]), to_u8(v[2]), to_u8(v[3] * 255.0f));
	}
	Color32? named = named_color(w);
	if (catch named)
	{
		self.pos = save;
		return self.bad("expected a color")~;
	}
	return named;
}

fn char to_u8(float v) @private => (char)math::clamp(math::round(v), 0.0f, 255.0f);
fn char hex_digit(char c) @private => c.is_digit() ? c - '0' : (c | 0x20) - 'a' + 10;

<* A color from unmultiplied sRGBA, premultiplied in gamma space (so `unpremultiply` round-trips exactly). *>
fn Color32 premultiply(char r, char g, char b, char a)
{
	if (a == 255) return { r, g, b, a };
	return { (char)((r * (uint)a + 127) / 255), (char)((g * (uint)a + 127) / 255), (char)((b * (uint)a + 127) / 255), a };
}

<* The unmultiplied sRGBA of a premultiplied color (inverse of `premultiply`). *>
fn char[<4>] unpremultiply(Color32 c)
{
	if (c[3] == 255 || c[3] == 0) return c;
	uint a = c[3];
	return { (char)math::min((c[0] * 255u + a / 2) / a, 255u), (char)math::min((c[1] * 255u + a / 2) / a, 255u), (char)math::min((c[2] * 255u + a / 2) / a, 255u), c[3] };
}

<* A named color. @return? STYLE_BAD_VALUE *>
fn Color32? named_color(String w) @private
{
	switch (w)
	{
		case "transparent": return { 0, 0, 0, 0 };
		case "white": return { 255, 255, 255, 255 };
		case "black": return { 0, 0, 0, 255 };
		case "red": return { 255, 0, 0, 255 };
		case "green": return { 0, 255, 0, 255 };
		case "blue": return { 0, 0, 255, 255 };
		case "yellow": return { 255, 255, 0, 255 };
		case "cyan": return { 0, 255, 255, 255 };
		case "magenta": return { 255, 0, 255, 255 };
		case "orange": return { 255, 165, 0, 255 };
		case "purple": return { 128, 0, 128, 255 };
		case "gray":
		case "grey": return { 128, 128, 128, 255 };
		case "lightgray":
		case "lightgrey": return { 211, 211, 211, 255 };
		case "darkgray":
		case "darkgrey": return { 64, 64, 64, 255 };
		default: return STYLE_BAD_VALUE~;
	}
}

<* `width color` (either order; `none` for no stroke). *>
fn Stroke? StyleValueReader.stroke(&self) @private
{
	if (self.next_word_is("none"))
	{
		self.word();
		return epaint::STROKE_NONE;
	}
	Stroke s = { 1.0f, { 0, 0, 0, 255 } };
	bool found_any = false;
	for (int i = 0; i < 3 && !self.at_end(); i++)
	{
		if (self.at_number())
		{
			s.width = self.number()!;
			found_any = true;
		}
		else if (self.next_word_is("solid"))
		{
			self.word();
		}
		else if (self.at_color())
		{
			s.color = self.color()!;
			found_any = true;
		}
		else
		{
			break;
		}
	}
	if (!found_any) return self.bad("expected a width and a color")~;
	return s;
}

<* A fill: `none`, a color, `linear-gradient(...)` or `radial-gradient(...)`. *>
fn StyleFill? StyleValueReader.fill(&self) @private
{
	if (self.next_word_is("none"))
	{
		self.word();
		return style_fill::NONE;
	}
	usz save = self.pos;
	String w = self.word();
	if (w == "linear-gradient" || w == "radial-gradient")
	{
		StyleFill f = { .kind = w == "linear-gradient" ? LINEAR : RADIAL, .angle = 180.0f, .center = { 0.5f, 0.5f } };
		self.expect('(')!;
		bool need_comma = false;
		if (f.kind == LINEAR)
		{
			if (self.at_number())
			{
				f.angle = self.angle()!;
				need_comma = true;
			}
			else if (self.next_word_is("to"))
			{
				self.word();
				f.angle = self.direction_words()!;
				need_comma = true;
			}
		}
		else if (self.next_word_is("at") || self.next_word_is("circle") || self.next_word_is("ellipse"))
		{
			if (self.next_word_is("circle") || self.next_word_is("ellipse")) self.word();
			if (self.next_word_is("at"))
			{
				self.word();
				f.center.x = self.fraction()!;
				f.center.y = self.fraction()!;
			}
			need_comma = true;
		}
		if (need_comma) self.expect(',')!;
		bool[STYLE_MAX_STOPS] has_pos;
		while (true)
		{
			if (f.stop_count >= STYLE_MAX_STOPS) return self.bad("at most %d color stops", STYLE_MAX_STOPS)~;
			GradientStop st = { .color = self.color()! };
			if (self.at_number())
			{
				st.pos = self.fraction()!;
				has_pos[f.stop_count] = true;
			}
			f.stops[f.stop_count++] = st;
			if (!self.eat(',')) break;
		}
		self.expect(')')!;
		if (f.stop_count < 2) return self.bad("a gradient needs at least 2 color stops")~;
		fix_stop_positions(&f, &has_pos);
		return f;
	}
	self.pos = save;
	return style_fill::solid(self.color()!);
}

<* `to right`, `to bottom left`, ... as a CSS angle in degrees (for a square box). *>
fn float? StyleValueReader.direction_words(&self) @private
{
	Vec2 d;
	for (int i = 0; i < 2; i++)
	{
		usz save = self.pos;
		String w = self.word();
		switch (w)
		{
			case "top": d.y = -1;
			case "bottom": d.y = 1;
			case "left": d.x = -1;
			case "right": d.x = 1;
			default:
				self.pos = save;
				if (i == 0) return self.bad("expected top, bottom, left or right")~;
				i = 2;
		}
	}
	float deg = math::atan2(d.x, -d.y) * 180.0f / (float)math::PI;
	return deg < 0 ? deg + 360.0f : deg;
}

<* CSS stop position fix-up: first stop defaults to 0, last to 1, missing ones evenly in between, and positions never decrease. *>
fn void fix_stop_positions(StyleFill* f, bool[STYLE_MAX_STOPS]* has_pos) @private
{
	usz n = f.stop_count;
	if (!(*has_pos)[0]) f.stops[0].pos = 0;
	if (!(*has_pos)[n - 1]) f.stops[n - 1].pos = math::max(1.0f, f.stops[0].pos);
	(*has_pos)[0] = true;
	(*has_pos)[n - 1] = true;
	for (usz i = 1; i < n; i++) f.stops[i].pos = math::max(f.stops[i].pos, (*has_pos)[i] ? f.stops[i].pos : -float::max);
	usz i = 1;
	while (i < n)
	{
		if ((*has_pos)[i])
		{
			i++;
			continue;
		}
		usz j = i;
		while (!(*has_pos)[j]) j++;
		float a = f.stops[i - 1].pos;
		float b = f.stops[j].pos;
		for (usz k = i; k < j; k++) f.stops[k].pos = a + (b - a) * (float)(k - i + 1) / (float)(j - i + 1);
		i = j;
	}
	for (usz k = 1; k < n; k++) f.stops[k].pos = math::max(f.stops[k].pos, f.stops[k - 1].pos);
}

<* `[inset] x y [blur [spread]] color`, comma separated, or `none`. *>
fn void? StyleValueReader.shadows(&self, StyleProps* props) @private
{
	props.shadow_count = 0;
	if (self.next_word_is("none"))
	{
		self.word();
		return;
	}
	while (true)
	{
		if (props.shadow_count >= STYLE_MAX_SHADOWS) return self.bad("at most %d shadows", STYLE_MAX_SHADOWS)~;
		BoxShadow sh = { .color = { 0, 0, 0, 128 } };
		float[4] nums;
		usz n = 0;
		bool has_color = false;
		while (!self.at_end() && self.peek() != ',')
		{
			if (self.next_word_is("inset"))
			{
				self.word();
				sh.inset = true;
			}
			else if (self.at_number())
			{
				if (n >= 4) return self.bad("a shadow has at most 4 lengths")~;
				nums[n++] = self.number()!;
			}
			else
			{
				sh.color = self.color()!;
				has_color = true;
			}
		}
		if (n < 2) return self.bad("a shadow needs at least an x and a y offset")~;
		sh.offset = { nums[0], nums[1] };
		if (n > 2) sh.blur = math::max(nums[2], 0.0f);
		if (n > 3) sh.spread = nums[3];
		props.shadows[props.shadow_count++] = sh;
		if (!self.eat(',')) break;
	}
}

<* An easing keyword or `cubic-bezier(x1, y1, x2, y2)`. *>
fn StyleEasing? StyleValueReader.easing(&self) @private
{
	String w = self.word();
	foreach (k : StyleEasingKind::values)
	{
		if (k != CUBIC_BEZIER && k.css == w) return { .kind = k };
	}
	if (w == "cubic-bezier")
	{
		StyleEasing e = { .kind = CUBIC_BEZIER };
		self.expect('(')!;
		for (int i = 0; i < 4; i++)
		{
			if (i > 0) self.expect(',')!;
			String unit;
			e.bezier[i] = self.number_unit(&unit)!;
		}
		self.expect(')')!;
		e.bezier.x = math::clamp(e.bezier.x, 0.0f, 1.0f);
		e.bezier.z = math::clamp(e.bezier.z, 0.0f, 1.0f);
		return e;
	}
	return self.bad("unknown easing '%s'", w)~;
}

<* Set the four properties starting at `first` (box sides or corners). *>
fn void set_sides(StyleProps* p, StyleProp first, float[<4>]* field, float[<4>] v) @private
{
	*field = v;
	for (int i = 0; i < 4; i++) p.set |= prop_bit(prop_offset(first, i));
}

<* Set the four border colors. *>
fn void set_border_colors(StyleProps* p, Color32 c) @private
{
	for (int i = 0; i < 4; i++)
	{
		p.border_color[i] = c;
		p.set |= prop_bit(prop_offset(BORDER_TOP_COLOR, i));
	}
}

<* Parse the value of property `name` (declared at byte `name_at`) into `p`. *>
fn void? StyleValueReader.property(&self, String name, usz name_at, StyleProps* p) @private
{
	switch (name)
	{
		case "background":
		case "background-color":
			p.background = self.fill()!;
			p.set |= prop_bit(BACKGROUND);
			return;
		case "border":
			if (self.next_word_is("none"))
			{
				self.word();
				set_sides(p, BORDER_TOP_WIDTH, &p.border_width, { 0, 0, 0, 0 });
				return;
			}
			Stroke s = self.stroke()!;
			set_sides(p, BORDER_TOP_WIDTH, &p.border_width, { s.width, s.width, s.width, s.width });
			set_border_colors(p, s.color);
			return;
		case "border-top":
		case "border-right":
		case "border-bottom":
		case "border-left":
			int side = name == "border-top" ? 0 : name == "border-right" ? 1 : name == "border-bottom" ? 2 : 3;
			Stroke s = self.stroke()!;
			p.border_width[side] = s.width;
			p.border_color[side] = s.color;
			p.set |= prop_bit(prop_offset(BORDER_TOP_WIDTH, side)) | prop_bit(prop_offset(BORDER_TOP_COLOR, side));
			return;
		case "border-width":
			set_sides(p, BORDER_TOP_WIDTH, &p.border_width, self.box4()!);
			return;
		case "border-color":
			Color32[4] c;
			usz n = 0;
			while (n < 4 && !self.at_end()) c[n++] = self.color()!;
			if (n == 0) return self.bad("expected 1 to 4 colors")~;
			Color32[4] full = n == 1 ? { c[0], c[0], c[0], c[0] } : n == 2 ? { c[0], c[1], c[0], c[1] } : n == 3 ? { c[0], c[1], c[2], c[1] } : c;
			for (int i = 0; i < 4; i++)
			{
				p.border_color[i] = full[i];
				p.set |= prop_bit(prop_offset(BORDER_TOP_COLOR, i));
			}
			return;
		case "border-radius":
			float[<4>] v = self.box4()!;
			set_sides(p, RADIUS_TOP_LEFT, &p.radius, v);
			return;
		case "padding":
			set_sides(p, PADDING_TOP, &p.padding, self.box4()!);
			return;
		case "margin":
			set_sides(p, MARGIN_TOP, &p.margin, self.box4()!);
			return;
		case "outline":
			if (self.next_word_is("none"))
			{
				self.word();
				p.outline_width = 0;
				p.set |= prop_bit(OUTLINE_WIDTH);
				return;
			}
			Stroke s = self.stroke()!;
			p.outline_width = s.width;
			p.outline_color = s.color;
			p.set |= prop_bit(OUTLINE_WIDTH) | prop_bit(OUTLINE_COLOR);
			return;
		case "transition":
			if (self.next_word_is("none"))
			{
				self.word();
				p.transition_duration = 0;
				p.set |= prop_bit(TRANSITION_DURATION);
				return;
			}
			if (self.next_word_is("all")) self.word();
			p.transition_duration = self.time()!;
			p.set |= prop_bit(TRANSITION_DURATION);
			if (!self.at_end())
			{
				p.transition_easing = self.easing()!;
				p.set |= prop_bit(TRANSITION_EASING);
			}
			return;
		case "box-shadow":
			self.shadows(p)!;
			p.set |= prop_bit(BOX_SHADOW);
			return;
		default:
			break;
	}
	StyleProp? prop = style_prop_from_css(name);
	if (catch prop) return self.parser.fail(name_at, STYLE_UNKNOWN_PROPERTY, "unknown property '%s'", name)~;
	switch (prop)
	{
		case BACKGROUND: unreachable();
		case BORDER_TOP_WIDTH:
		case BORDER_RIGHT_WIDTH:
		case BORDER_BOTTOM_WIDTH:
		case BORDER_LEFT_WIDTH:
			p.border_width[prop.ordinal - StyleProp.BORDER_TOP_WIDTH.ordinal] = self.number()!;
		case BORDER_TOP_COLOR:
		case BORDER_RIGHT_COLOR:
		case BORDER_BOTTOM_COLOR:
		case BORDER_LEFT_COLOR:
			p.border_color[prop.ordinal - StyleProp.BORDER_TOP_COLOR.ordinal] = self.color()!;
		case RADIUS_TOP_LEFT:
		case RADIUS_TOP_RIGHT:
		case RADIUS_BOTTOM_RIGHT:
		case RADIUS_BOTTOM_LEFT:
			p.radius[prop.ordinal - StyleProp.RADIUS_TOP_LEFT.ordinal] = self.number()!;
		case BOX_SHADOW: unreachable();
		case PADDING_TOP:
		case PADDING_RIGHT:
		case PADDING_BOTTOM:
		case PADDING_LEFT:
			p.padding[prop.ordinal - StyleProp.PADDING_TOP.ordinal] = self.number()!;
		case MARGIN_TOP:
		case MARGIN_RIGHT:
		case MARGIN_BOTTOM:
		case MARGIN_LEFT:
			p.margin[prop.ordinal - StyleProp.MARGIN_TOP.ordinal] = self.number()!;
		case WIDTH: p.width = self.number()!;
		case HEIGHT: p.height = self.number()!;
		case MIN_WIDTH: p.min_width = self.number()!;
		case MIN_HEIGHT: p.min_height = self.number()!;
		case MAX_WIDTH: p.max_width = self.number()!;
		case MAX_HEIGHT: p.max_height = self.number()!;
		case COLOR: p.color = self.color()!;
		case ACCENT_COLOR: p.accent_color = self.color()!;
		case STROKE_WIDTH: p.stroke_width = self.number()!;
		case FONT_SIZE: p.font_size = self.number()!;
		case FONT_FAMILY:
			self.skip_ws();
			String rest = self.s[self.pos..].trim();
			self.pos = self.s.len;
			String fam = unquote(rest);
			switch (fam)
			{
				case "proportional":
				case "sans-serif": p.font_family = font_family::PROPORTIONAL;
				case "monospace": p.font_family = font_family::MONOSPACE;
				default: p.font_family = font_family::name(self.parser.sheet.intern(fam));
			}
		case FONT_WEIGHT:
			if (self.at_number())
			{
				p.font_weight = self.number()!;
			}
			else
			{
				String w = self.word();
				switch (w)
				{
					case "normal": p.font_weight = 400;
					case "bold": p.font_weight = 700;
					case "bolder": p.font_weight = 900;
					case "lighter": p.font_weight = 300;
					default: return self.bad("expected a font weight")~;
				}
			}
		case LETTER_SPACING: p.letter_spacing = self.number()!;
		case TEXT_ALIGN:
			String w = self.word();
			switch (w)
			{
				case "left":
				case "start": p.text_align = MIN;
				case "center": p.text_align = CENTER;
				case "right":
				case "end": p.text_align = MAX;
				default: return self.bad("expected left, center or right")~;
			}
		case OPACITY: p.opacity = math::clamp(self.fraction()!, 0.0f, 1.0f);
		case EXPANSION: p.expansion = self.number()!;
		case BACKGROUND_IMAGE:
			String w = self.word();
			switch (w)
			{
				case "none": p.background_image = "";
				case "texture":
				case "url":
					self.expect('(')!;
					self.skip_ws();
					usz start = self.pos;
					while (self.pos < self.s.len && self.s[self.pos] != ')') self.pos++;
					String arg = unquote(self.s[start:self.pos - start].trim());
					self.expect(')')!;
					p.background_image = self.parser.sheet.intern(w == "texture" ? string::tformat("texture:%s", arg) : arg);
				default: return self.bad("expected texture(name), url(uri) or none")~;
			}
		case BACKGROUND_SLICE: p.background_slice = self.box4()!;
		case BACKGROUND_TINT: p.background_tint = self.color()!;
		case CURSOR:
			String w = self.word();
			CursorIcon? icon = cursor_from_css(w);
			if (catch icon) return self.bad("unknown cursor '%s'", w)~;
			p.cursor = icon;
		case OUTLINE_WIDTH: p.outline_width = self.number()!;
		case OUTLINE_COLOR: p.outline_color = self.color()!;
		case OUTLINE_OFFSET: p.outline_offset = self.number()!;
		case TRANSITION_DURATION: p.transition_duration = self.time()!;
		case TRANSITION_EASING: p.transition_easing = self.easing()!;
		case GAP: p.gap = self.number()!;
	}
	p.set |= prop_bit(prop);
}

<* The cursor named `name`: CSS names (`pointer`, `not-allowed`, `ew-resize`, ...) or egui's `CursorIcon` names in kebab case. @return? STYLE_BAD_VALUE *>
fn CursorIcon? cursor_from_css(String name)
{
	switch (name)
	{
		case "pointer": return POINTING_HAND;
		case "auto": return DEFAULT;
		default: break;
	}
	foreach (c : CursorIcon::values)
	{
		if (css_ident_eq(cursor_css_name(c), name)) return c;
	}
	return STYLE_BAD_VALUE~;
}

<* The kebab-case name of a cursor (`POINTING_HAND` -> `pointing-hand`; `pointer` is accepted too). *>
fn String cursor_css_name(CursorIcon c, Allocator allocator = tmem)
{
	String s = string::format(allocator, "%s", c);
	char[] b = (char[])s;
	foreach (&ch : b)
	{
		if (*ch == '_')
		{
			*ch = '-';
		}
		else
		{
			*ch = ch.to_lower();
		}
	}
	return s;
}

// ---------------------------------------------------------------------------
// Writing

<* Append a number in the shortest form (`4`, `0.5`, `-1.25`). *>
fn void write_num(DString* out, float v) @private
{
	if (math::abs(v - math::round(v)) < 0.0005f)
	{
		out.appendf("%d", (int)math::round(v));
		return;
	}
	String s = string::tformat("%.3f", v);
	while (s.len > 0 && s[^1] == '0') s = s[:s.len - 1];
	if (s.len > 0 && s[^1] == '.') s = s[:s.len - 1];
	out.append(s);
}

<* Append a color as `#rrggbb` or `#rrggbbaa` (unmultiplied). *>
fn void write_color(DString* out, Color32 c) @private
{
	char[<4>] u = unpremultiply(c);
	if (u[3] == 255)
	{
		out.appendf("#%02x%02x%02x", u[0], u[1], u[2]);
	}
	else
	{
		out.appendf("#%02x%02x%02x%02x", u[0], u[1], u[2], u[3]);
	}
}

<* Append a fill. *>
fn void write_fill(DString* out, StyleFill* f) @private
{
	switch (f.kind)
	{
		case NONE: out.append("none");
		case SOLID: write_color(out, f.stops[0].color);
		case LINEAR:
		case RADIAL:
			if (f.kind == LINEAR)
			{
				out.append("linear-gradient(");
				write_num(out, f.angle);
				out.append("deg");
			}
			else
			{
				out.append("radial-gradient(at ");
				write_num(out, f.center.x * 100.0f);
				out.append("% ");
				write_num(out, f.center.y * 100.0f);
				out.append("%");
			}
			foreach (s : f.stops[:f.stop_count])
			{
				out.append(", ");
				write_color(out, s.color);
				out.append(" ");
				write_num(out, s.pos * 100.0f);
				out.append("%");
			}
			out.append(")");
	}
}

<* Append four numbers, as one if all are equal. *>
fn void write_box4(DString* out, float[<4>] v) @private
{
	if (v[0] == v[1] && v[1] == v[2] && v[2] == v[3])
	{
		write_num(out, v[0]);
		return;
	}
	for (int i = 0; i < 4; i++)
	{
		if (i) out.append(" ");
		write_num(out, v[i]);
	}
}

<* Are all four properties starting at `first` set? *>
fn bool all_sides(StyleProps* p, StyleProp first) @private
{
	for (int i = 0; i < 4; i++) if (!p.has(prop_offset(first, i))) return false;
	return true;
}

<* Append the declarations of `p`, one per line, indented by a tab. Full box groups use their shorthand. *>
fn void write_props(DString* out, StyleProps* p) @private
{
	foreach (prop : StyleProp::values)
	{
		if (!p.has(prop)) continue;
		int side = -1;
		String shorthand;
		float[<4>]* group;
		switch (prop)
		{
			case StyleProp.BORDER_TOP_WIDTH..StyleProp.BORDER_LEFT_WIDTH:
				side = prop.ordinal - StyleProp.BORDER_TOP_WIDTH.ordinal;
				shorthand = "border-width";
				group = &p.border_width;
				if (all_sides(p, StyleProp.BORDER_TOP_WIDTH))
				{
					if (side == 0)
					{
						out.append("\tborder-width: ");
						write_box4(out, p.border_width);
						out.append(";\n");
					}
					continue;
				}
			case StyleProp.BORDER_TOP_COLOR..StyleProp.BORDER_LEFT_COLOR:
				side = prop.ordinal - StyleProp.BORDER_TOP_COLOR.ordinal;
				if (all_sides(p, StyleProp.BORDER_TOP_COLOR))
				{
					if (side == 0)
					{
						out.append("\tborder-color:");
						for (int i = 0; i < 4; i++)
						{
							out.append(" ");
							write_color(out, p.border_color[i]);
						}
						out.append(";\n");
					}
					continue;
				}
			case StyleProp.RADIUS_TOP_LEFT..StyleProp.RADIUS_BOTTOM_LEFT:
				side = prop.ordinal - StyleProp.RADIUS_TOP_LEFT.ordinal;
				if (all_sides(p, StyleProp.RADIUS_TOP_LEFT))
				{
					if (side == 0)
					{
						out.append("\tborder-radius: ");
						write_box4(out, p.radius);
						out.append(";\n");
					}
					continue;
				}
			case StyleProp.PADDING_TOP..StyleProp.PADDING_LEFT:
				side = prop.ordinal - StyleProp.PADDING_TOP.ordinal;
				if (all_sides(p, StyleProp.PADDING_TOP))
				{
					if (side == 0)
					{
						out.append("\tpadding: ");
						write_box4(out, p.padding);
						out.append(";\n");
					}
					continue;
				}
			case StyleProp.MARGIN_TOP..StyleProp.MARGIN_LEFT:
				side = prop.ordinal - StyleProp.MARGIN_TOP.ordinal;
				if (all_sides(p, StyleProp.MARGIN_TOP))
				{
					if (side == 0)
					{
						out.append("\tmargin: ");
						write_box4(out, p.margin);
						out.append(";\n");
					}
					continue;
				}
			default:
				break;
		}
		out.append("\t");
		out.append(prop.css);
		out.append(": ");
		switch (prop)
		{
			case BACKGROUND: write_fill(out, &p.background);
			case StyleProp.BORDER_TOP_WIDTH..StyleProp.BORDER_LEFT_WIDTH: write_num(out, p.border_width[side]);
			case StyleProp.BORDER_TOP_COLOR..StyleProp.BORDER_LEFT_COLOR: write_color(out, p.border_color[side]);
			case StyleProp.RADIUS_TOP_LEFT..StyleProp.RADIUS_BOTTOM_LEFT: write_num(out, p.radius[side]);
			case StyleProp.PADDING_TOP..StyleProp.PADDING_LEFT: write_num(out, p.padding[side]);
			case StyleProp.MARGIN_TOP..StyleProp.MARGIN_LEFT: write_num(out, p.margin[side]);
			case BOX_SHADOW:
				if (p.shadow_count == 0) out.append("none");
				for (char i = 0; i < p.shadow_count; i++)
				{
					BoxShadow s = p.shadows[i];
					if (i) out.append(", ");
					if (s.inset) out.append("inset ");
					write_num(out, s.offset.x);
					out.append(" ");
					write_num(out, s.offset.y);
					out.append(" ");
					write_num(out, s.blur);
					out.append(" ");
					write_num(out, s.spread);
					out.append(" ");
					write_color(out, s.color);
				}
			case WIDTH: write_num(out, p.width);
			case HEIGHT: write_num(out, p.height);
			case MIN_WIDTH: write_num(out, p.min_width);
			case MIN_HEIGHT: write_num(out, p.min_height);
			case MAX_WIDTH: write_num(out, p.max_width);
			case MAX_HEIGHT: write_num(out, p.max_height);
			case COLOR: write_color(out, p.color);
			case ACCENT_COLOR: write_color(out, p.accent_color);
			case STROKE_WIDTH: write_num(out, p.stroke_width);
			case FONT_SIZE: write_num(out, p.font_size);
			case FONT_FAMILY:
				switch (p.font_family.kind)
				{
					case PROPORTIONAL: out.append("proportional");
					case MONOSPACE: out.append("monospace");
					case NAME: out.appendf("\"%s\"", p.font_family.name);
				}
			case FONT_WEIGHT: write_num(out, p.font_weight);
			case LETTER_SPACING: write_num(out, p.letter_spacing);
			case TEXT_ALIGN: out.append(p.text_align == MIN ? "left" : p.text_align == CENTER ? "center" : "right");
			case OPACITY: write_num(out, p.opacity);
			case EXPANSION: write_num(out, p.expansion);
			case BACKGROUND_IMAGE:
				if (!p.background_image.len)
				{
					out.append("none");
				}
				else if (p.background_image.starts_with("texture:"))
				{
					out.appendf("texture(%s)", p.background_image[8..]);
				}
				else
				{
					out.appendf("url(\"%s\")", p.background_image);
				}
			case BACKGROUND_SLICE: write_box4(out, p.background_slice);
			case BACKGROUND_TINT: write_color(out, p.background_tint);
			case CURSOR: out.append(cursor_css_name(p.cursor));
			case OUTLINE_WIDTH: write_num(out, p.outline_width);
			case OUTLINE_COLOR: write_color(out, p.outline_color);
			case OUTLINE_OFFSET: write_num(out, p.outline_offset);
			case TRANSITION_DURATION:
				write_num(out, p.transition_duration * 1000.0f);
				out.append("ms");
			case TRANSITION_EASING:
				StyleEasing e = p.transition_easing;
				out.append(e.kind.css);
				if (e.kind == CUBIC_BEZIER)
				{
					out.append("(");
					for (int i = 0; i < 4; i++)
					{
						if (i) out.append(", ");
						write_num(out, e.bezier[i]);
					}
					out.append(")");
				}
			case GAP: write_num(out, p.gap);
		}
		out.append(";\n");
	}
}

<*
 The sheet as text: name, base, variables, `@visuals` and every rule (in cascade order, one selector each),
 allocated with `allocator`. Parsing the text gives an equivalent sheet.
*>
fn String StyleSheet.to_text(&self, Allocator allocator)
{
	DString out;
	out.init(allocator, 1024);
	if (self.name.len) out.appendf("@theme \"%s\";\n", self.name);
	if (self.has_base) out.appendf("@base %s;\n", self.base.name());
	foreach (v : self.vars) out.appendf("$%s: %s;\n", v.name, v.value);
	if (self.visuals_settings.len())
	{
		out.append("@visuals {\n");
		foreach (s : self.visuals_settings)
		{
			out.append("\t");
			if (s.field.per_state)
			{
				out.append(VISUALS_STATE_NAMES[s.state]);
				out.append("-");
			}
			out.append(s.field.css);
			out.append(": ");
			switch (s.field.value_type)
			{
				case 0: write_color(&out, s.color);
				case 1:
					write_num(&out, s.stroke.width);
					out.append(" ");
					write_color(&out, s.stroke.color);
				case 2: write_num(&out, s.value);
				default: out.append(s.flag ? "true" : "false");
			}
			out.append(";\n");
		}
		out.append("}\n");
	}
	foreach (&r : self.rules)
	{
		out.append("\n");
		r.selector.write(&out);
		out.append(" {\n");
		write_props(&out, &r.props);
		out.append("}\n");
	}
	String s = out.copy_str(allocator);
	out.free();
	return s;
}

<* Write the sheet's text to the file at `path`. @return? io::CANNOT_WRITE, io::FILE_NOT_FOUND *>
fn void? StyleSheet.save_file(&self, String path)
{
	@pool()
	{
		String text = self.to_text(tmem);
		File f = file::open(path, "wb")!;
		defer (void)f.close();
		f.write(text)!;
	};
}
