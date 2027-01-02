<*
 Configuration for `egui_kittest` (Rust: `egui_kittest/src/config.rs`).

 It's loaded once (per process) by searching for a `kittest.toml` file from the current working directory upwards.
 Rust deserializes it with `serde` + the `toml` crate; this port has a small parser for the subset of TOML that
 the documented keys need: `key = value` pairs, `[table]` headers, dotted keys (`windows.threshold = 1.0`), inline
 tables (`windows = { threshold = 1.0 }`), `#` comments, basic and literal strings (`"..."` with escapes, `'...'`),
 integers (with `_` separators, `0x`/`0o`/`0b`), floats (incl. exponents, `inf`, `nan`) and booleans.
 Unknown keys or tables are an error, like Rust's `#[serde(deny_unknown_fields)]`.

 ```toml
 output_path = "tests/snapshots"
 threshold = 2.0

 [mac]
 threshold = 0.6
 ```
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import std::io, std::os::env, std::collections::list, std::collections::maybe, std::math @norecurse, egui_kittest::config;

<* `kittest.toml` could not be parsed or has an unknown key (the details are in the message out-parameter). *>
excuse INVALID_KITTEST_TOML;

<* Per-OS overrides of `Config` (Rust: `OsConfig`, the `[windows]`, `[mac]` and `[linux]` tables). *>
struct OsConfig
{
	<* Override the per-pixel threshold for this OS. *>
	Maybe{float} threshold;
	<* Override the maximum number of failing pixels for this OS (alias: `failed_pixel_count_threshold`). *>
	Maybe{usz} max_failed_pixels;
}

<*
 Configuration for `egui_kittest` (Rust: `egui_kittest::config::Config`).

 It's loaded once (per process) by searching for a `kittest.toml` file from the current working directory upwards
 (see `config::global`).
*>
struct Config
{
	<*
	 The output path for image snapshots.

	 Default is "tests/snapshots" (relative to the working directory / crate root).
	*>
	String output_path_;
	<*
	 The maximum weighted squared YIQ color distance between two corresponding pixels.

	 Pixels that differ by more than this are counted as failing.
	 This is an absolute, per-pixel value, and does not depend on the image dimensions.

	 Default is 0.6.
	*>
	float threshold_;
	<*
	 The number of pixels that may fail the `threshold` before the test is considered failed
	 (alias: `failed_pixel_count_threshold`).

	 Default is 0.
	*>
	usz max_failed_pixels_;
	<*
	 How far past `max_steps` `Harness.try_run` keeps stepping to find out how many
	 steps the ui would have needed.

	 This tells a budget which is slightly too tight apart from a ui that never stops repainting.

	 Default is 100.
	*>
	ulong diagnostic_max_steps_;
	<*
	 Check painted vertical alignment before taking a snapshot.

	 Default is `true`.
	*>
	bool check_painted_vertical_alignment_;
	<*
	 Should `Harness.run` wait for the ui to stop loading?

	 See `HarnessBuilder.with_wait_for_loading`.

	 Default is `true`.
	*>
	bool wait_for_loading_;
	OsConfig windows;
	OsConfig mac;
	OsConfig linux;
	<* `output_path` was allocated by `parse` (and is freed by `free`). *>
	bool owns_output_path;
}

<*
 How far past `max_steps` `Harness.try_run` keeps stepping to find out how many
 steps the ui would have needed. Default is 100. Rust: `Config::diagnostic_max_steps`.
*>
fn ulong Config.diagnostic_max_steps(&self) => self.diagnostic_max_steps_;

<*
 Should `Harness.run` wait for the ui to stop loading? See `HarnessBuilder.with_wait_for_loading`.
 Default is `true`. Rust: `Config::wait_for_loading`.
*>
fn bool Config.wait_for_loading(&self) => self.wait_for_loading_;

<* Check painted vertical alignment before taking a snapshot. Default is `true`. Rust: `Config::check_painted_vertical_alignment`. *>
fn bool Config.check_painted_vertical_alignment(&self) => self.check_painted_vertical_alignment_;

<* The per-OS threshold, with the top-level value as fallback. Rust: `Config::os_threshold`. *>
fn OsThresholdF32 Config.os_threshold(&self)
{
	float fallback = self.threshold_;
	return {
		.windows = self.windows.threshold.has_value ? self.windows.threshold.value : fallback,
		.macos = self.mac.threshold.has_value ? self.mac.threshold.value : fallback,
		.linux = self.linux.threshold.has_value ? self.linux.threshold.value : fallback,
		.fallback = fallback,
	};
}

<* The per-OS number of failing pixels allowed, with the top-level value as fallback. Rust: `Config::os_max_failed_pixels`. *>
fn OsThresholdUsz Config.os_max_failed_pixels(&self)
{
	usz fallback = self.max_failed_pixels_;
	return {
		.windows = self.windows.max_failed_pixels.has_value ? self.windows.max_failed_pixels.value : fallback,
		.macos = self.mac.max_failed_pixels.has_value ? self.mac.max_failed_pixels.value : fallback,
		.linux = self.linux.max_failed_pixels.has_value ? self.linux.max_failed_pixels.value : fallback,
		.fallback = fallback,
	};
}

<*
 The maximum weighted squared YIQ color distance between two corresponding pixels, for the current OS.
 This is an absolute, per-pixel value, and does not depend on the image dimensions.
 Default is 0.6. Rust: `Config::threshold`.
*>
fn float Config.threshold(&self) => self.os_threshold().threshold();

<*
 The number of pixels that may fail the `threshold` before the test is considered failed, for the current OS.
 Default is 0. Rust: `Config::max_failed_pixels`.
*>
fn usz Config.max_failed_pixels(&self) => self.os_max_failed_pixels().threshold();

<*
 The output path for image snapshots. Default is "tests/snapshots" (relative to the working directory / crate root).
 Rust: `Config::output_path`.
*>
fn String Config.output_path(&self) => self.output_path_;

<* Release `output_path` (allocated by `config::parse`). *>
fn void Config.free(&self, Allocator allocator)
{
	if (self.owns_output_path) self.output_path_.free(allocator);
	self.owns_output_path = false;
	self.output_path_ = DEFAULT_OUTPUT_PATH;
}

<*
 Get the global configuration (Rust: `egui_kittest::config()`). See `config::global`.
*>
fn Config* kittest_config() => config::global();

// ---------------------------------------------------------------------------------------------------------------------

<* Constructors and loading of `Config`. *>
module egui_kittest::config @feat(EGUI_KITTEST & !WASM);
import egui_kittest, std::io, std::collections::list, std::collections::maybe, std::core::mem::allocators;

<* The defaults (Rust: `Config::default`). *>
fn Config default_() => {
	.output_path_ = egui_kittest::DEFAULT_OUTPUT_PATH,
	.threshold_ = egui_kittest::DEFAULT_THRESHOLD,
	.max_failed_pixels_ = egui_kittest::DEFAULT_MAX_FAILED_PIXELS,
	.diagnostic_max_steps_ = 100,
	.check_painted_vertical_alignment_ = true,
	.wait_for_loading_ = true,
};

Config g_config @private;
bool g_config_loaded @private;
char[1024] g_config_path @private;
usz g_config_path_len @private;

<*
 Get or load the global configuration (Rust: `Config::global`).

 This is either
  - Based on a `kittest.toml`, found by searching from the current working directory upwards.
  - The default `Config`, if no `kittest.toml` is found.

 Panics if the file can not be read or parsed. Loaded once; its strings are allocated with the libc allocator
 (they live until the process ends).
*>
fn Config* global()
{
	if (g_config_loaded) return &g_config;
	g_config = load_config();
	g_config_loaded = true;
	return &g_config;
}

<* The `kittest.toml` the global config was read from ("" if none). *>
fn String global_path()
{
	(void)global();
	return (String)g_config_path[:g_config_path_len];
}

<*
 Search for `kittest.toml` from the current working directory upwards (Rust: `find_kittest_toml`).
 The path is allocated with `allocator`.
 @return? io::FILE_NOT_FOUND
*>
fn String? find_kittest_toml(Allocator allocator) => @pool()
{
	Path cwd = path::tcwd()!;
	String dir = (String)cwd;
	while (true)
	{
		String candidate = string::tformat("%s/kittest.toml", dir);
		if (file::is_file(candidate)) return candidate.copy(allocator);
		String? parent = dir.path_tdirname();
		if (catch parent) return io::FILE_NOT_FOUND~;
		if (!parent.len || parent == dir || parent == ".") return io::FILE_NOT_FOUND~;
		dir = parent;
	}
}

<* Load the global config: `kittest.toml` if found, else the defaults (Rust: `load_config`). *>
fn Config load_config() @private => @pool()
{
	String? path = find_kittest_toml(tmem);
	if (catch path) return default_();
	usz n = path.len < g_config_path.len ? path.len : g_config_path.len;
	g_config_path[:n] = path[:n];
	g_config_path_len = n;
	char[]? bytes = file::load(tmem, path);
	if (catch err = bytes) abort("Failed to read %s: %s", path, err);
	String message;
	warn_about_deprecated_keys((String)bytes);
	Config? config = parse((String)bytes, &message, &allocators::LIBC_ALLOCATOR);
	if (catch config) abort("Failed to parse %s: %s", path, message);
	return config;
}

<* The old name of `max_failed_pixels` is still accepted, but warned about (Rust: `warn_about_deprecated_keys`). *>
fn void warn_about_deprecated_keys(String config_str) @private
{
	String section = "";
	foreach (raw : config_str.tsplit("\n"))
	{
		String line = raw.trim();
		if (line.starts_with("["))
		{
			String name = line.trim("[] \t\r");
			section = name;
			continue;
		}
		if (!line.starts_with("failed_pixel_count_threshold")) continue;
		String prefix = section.len ? string::tformat("%s.", section) : "";
		io::eprintfn("warning: `%sfailed_pixel_count_threshold` in kittest.toml is deprecated; use `%smax_failed_pixels` instead.", prefix, prefix);
	}
}

<*
 Parse the text of a `kittest.toml` (Rust: `toml::from_str::<Config>`). Missing keys keep their defaults.
 `output_path` is allocated with `allocator` (free with `Config.free`). On failure `message` (if not null) receives
 a description, allocated with tmem.
 @return? egui_kittest::INVALID_KITTEST_TOML
*>
fn Config? parse(String text, String* message = null, Allocator allocator = mem)
{
	Config config = default_();
	TomlParser p = { .text = text, .allocator = allocator, .config = &config, .message = message };
	if (catch err = p.parse_document())
	{
		config.free(allocator);
		return err~;
	}
	return config;
}

// ---------------------------------------------------------------------------------------------------------------------
// The TOML subset parser

<* A parsed TOML value. *>
enum TomlKind : char @private
{
	STRING,
	INTEGER,
	FLOAT,
	BOOL,
	INLINE_TABLE, // parsed by the caller: `{` was seen
}

struct TomlValue @private
{
	TomlKind kind;
	String str; // STRING (tmem)
	long integer;
	double float_;
	bool boolean;
}

struct TomlParser @private
{
	String text;
	usz pos;
	usz line;
	Allocator allocator;
	Config* config;
	String* message;
	bool[16] seen; // keys already set (duplicates are an error in TOML)
	bool[4] seen_table; // "", windows, mac, linux headers
}

<* Fail with a message. *>
macro TomlParser.fail(&self, String fmt, args...) @private
{
	if (self.message) *self.message = string::tformat("line %d: %s", self.line + 1, string::tformat(fmt, ...args));
	return egui_kittest::INVALID_KITTEST_TOML~;
}

fn bool TomlParser.at_end(&self) @private => self.pos >= self.text.len;
fn char TomlParser.peek(&self) @private => self.pos < self.text.len ? self.text[self.pos] : 0;

<* Skip spaces and tabs. *>
fn void TomlParser.skip_ws(&self) @private
{
	while (!self.at_end() && (self.peek() == ' ' || self.peek() == '\t')) self.pos++;
}

<* Skip spaces, a comment and the end of the line; error if anything else follows. *>
fn void? TomlParser.end_line(&self) @private
{
	self.skip_ws();
	if (self.peek() == '#') while (!self.at_end() && self.peek() != '\n') self.pos++;
	if (self.peek() == '\r') self.pos++;
	if (self.at_end()) return;
	if (self.peek() != '\n') return self.fail("expected the end of the line, found '%c'", self.peek());
	self.pos++;
	self.line++;
}

fn bool is_bare_key_char(char c) @private => c.is_alnum() || c == '_' || c == '-';

<* A bare or quoted key. *>
fn String? TomlParser.parse_key_part(&self) @private
{
	self.skip_ws();
	char c = self.peek();
	if (c == '"' || c == '\'')
	{
		TomlValue v = self.parse_string()!;
		return v.str;
	}
	usz start = self.pos;
	while (!self.at_end() && is_bare_key_char(self.peek())) self.pos++;
	if (start == self.pos) return self.fail("expected a key");
	return self.text[start:self.pos - start];
}

<* A dotted key: `a`, `a.b`; at most two parts are meaningful for the config. *>
fn String[]? TomlParser.parse_key(&self) @private
{
	List{String} parts;
	parts.init(tmem);
	while (true)
	{
		parts.push(self.parse_key_part()!);
		self.skip_ws();
		if (self.peek() != '.') break;
		self.pos++;
	}
	return parts.array_view();
}

<* Parse a whole document. *>
fn void? TomlParser.parse_document(&self) @private
{
	String table = "";
	while (!self.at_end())
	{
		self.skip_ws();
		char c = self.peek();
		if (c == '\n' || c == '\r' || c == '#')
		{
			self.end_line()!;
			continue;
		}
		if (c == 0) break;
		if (c == '[')
		{
			self.pos++;
			if (self.peek() == '[') return self.fail("arrays of tables are not supported");
			String[] key = self.parse_key()!;
			self.skip_ws();
			if (self.peek() != ']') return self.fail("expected ']'");
			self.pos++;
			if (key.len != 1) return self.fail("unknown table `%s`", key[0]);
			int index = os_table_index(key[0]);
			if (index < 0) return self.fail("unknown field `%s`, expected one of `output_path`, `threshold`, `max_failed_pixels`, `diagnostic_max_steps`, `check_painted_vertical_alignment`, `wait_for_loading`, `windows`, `mac`, `linux`", key[0]);
			if (self.seen_table[index]) return self.fail("duplicate table `%s`", key[0]);
			self.seen_table[index] = true;
			table = key[0];
			self.end_line()!;
			continue;
		}
		String[] key = self.parse_key()!;
		self.skip_ws();
		if (self.peek() != '=') return self.fail("expected '=' after the key");
		self.pos++;
		self.parse_assignment(table, key)!;
		self.end_line()!;
	}
}

<* 1 / 2 / 3 for `windows` / `mac` / `linux`, -1 otherwise. *>
fn int os_table_index(String name) @private
{
	switch (name)
	{
		case "windows": return 1;
		case "mac": return 2;
		case "linux": return 3;
		default: return -1;
	}
}

<* Parse the value after `key =` (relative to `table`) and store it. *>
fn void? TomlParser.parse_assignment(&self, String table, String[] key) @private
{
	String section = table;
	String name = key[0];
	if (key.len == 2 && !table.len)
	{
		section = key[0];
		name = key[1];
		if (os_table_index(section) < 0) return self.fail("unknown field `%s`", section);
	}
	else if (key.len > 1)
	{
		return self.fail("unknown field `%s`", key[0]);
	}
	self.skip_ws();
	if (self.peek() == '{')
	{
		if (section.len || os_table_index(name) < 0) return self.fail("unknown field `%s`", name);
		self.pos++;
		while (true)
		{
			self.skip_ws();
			if (self.peek() == '}')
			{
				self.pos++;
				return;
			}
			String[] inner = self.parse_key()!;
			if (inner.len != 1) return self.fail("unknown field `%s`", inner[0]);
			self.skip_ws();
			if (self.peek() != '=') return self.fail("expected '=' after the key");
			self.pos++;
			self.parse_assignment(name, inner)!;
			self.skip_ws();
			if (self.peek() == ',')
			{
				self.pos++;
				continue;
			}
			if (self.peek() != '}') return self.fail("expected ',' or '}' in the inline table");
		}
	}
	TomlValue value = self.parse_value()!;
	self.store(section, name, value)!;
}

<* Store a value in the config, checking the key and the type (Rust: serde with `deny_unknown_fields`). *>
fn void? TomlParser.store(&self, String section, String name, TomlValue value) @private
{
	int table = section.len ? os_table_index(section) : 0;
	if (table < 0) return self.fail("unknown field `%s`", section);
	int slot;
	if (table == 0)
	{
		switch (name)
		{
			case "output_path":
				slot = 0;
				if (value.kind != STRING) return self.fail("invalid type for `output_path`, expected a string");
			case "threshold":
				slot = 1;
				if (value.kind != FLOAT && value.kind != INTEGER) return self.fail("invalid type for `threshold`, expected a float");
			case "max_failed_pixels":
			case "failed_pixel_count_threshold":
				slot = 2;
				if (value.kind != INTEGER || value.integer < 0) return self.fail("invalid type for `%s`, expected an unsigned integer", name);
			case "diagnostic_max_steps":
				slot = 3;
				if (value.kind != INTEGER || value.integer < 0) return self.fail("invalid type for `diagnostic_max_steps`, expected an unsigned integer");
			case "check_painted_vertical_alignment":
				slot = 4;
				if (value.kind != BOOL) return self.fail("invalid type for `check_painted_vertical_alignment`, expected a boolean");
			case "wait_for_loading":
				slot = 5;
				if (value.kind != BOOL) return self.fail("invalid type for `wait_for_loading`, expected a boolean");
			default:
				return self.fail("unknown field `%s`, expected one of `output_path`, `threshold`, `max_failed_pixels`, `diagnostic_max_steps`, `check_painted_vertical_alignment`, `wait_for_loading`, `windows`, `mac`, `linux`", name);
		}
	}
	else
	{
		switch (name)
		{
			case "threshold":
				slot = 4 + table * 2;
				if (value.kind != FLOAT && value.kind != INTEGER) return self.fail("invalid type for `threshold`, expected a float");
			case "max_failed_pixels":
			case "failed_pixel_count_threshold":
				slot = 5 + table * 2;
				if (value.kind != INTEGER || value.integer < 0) return self.fail("invalid type for `%s`, expected an unsigned integer", name);
			default:
				return self.fail("unknown field `%s`, expected `threshold` or `max_failed_pixels`", name);
		}
	}
	if (self.seen[slot]) return self.fail("duplicate key `%s`", name);
	self.seen[slot] = true;
	float f = value.kind == INTEGER ? (float)value.integer : (float)value.float_;
	Config* c = self.config;
	switch (slot)
	{
		case 0:
			c.output_path_ = value.str.copy(self.allocator);
			c.owns_output_path = true;
		case 1: c.threshold_ = f;
		case 2: c.max_failed_pixels_ = (usz)value.integer;
		case 3: c.diagnostic_max_steps_ = (ulong)value.integer;
		case 4: c.check_painted_vertical_alignment_ = value.boolean;
		case 5: c.wait_for_loading_ = value.boolean;
		default:
			OsConfig* os = table == 1 ? &c.windows : table == 2 ? &c.mac : &c.linux;
			if (slot % 2 == 0)
			{
				os.threshold = maybe::value{float}(f);
			}
			else
			{
				os.max_failed_pixels = maybe::value{usz}((usz)value.integer);
			}
	}
}

<* A value: string, number or boolean. *>
fn TomlValue? TomlParser.parse_value(&self) @private
{
	self.skip_ws();
	char c = self.peek();
	if (c == '"' || c == '\'') return self.parse_string();
	if (c == '[') return self.fail("arrays are not supported");
	usz start = self.pos;
	while (!self.at_end())
	{
		char d = self.peek();
		if (d == ' ' || d == '\t' || d == '\r' || d == '\n' || d == '#' || d == ',' || d == '}') break;
		self.pos++;
	}
	String word = self.text[start:self.pos - start];
	if (!word.len) return self.fail("expected a value");
	if (word == "true") return { .kind = BOOL, .boolean = true };
	if (word == "false") return { .kind = BOOL, .boolean = false };
	return self.parse_number(word);
}

<* An integer or a float (TOML syntax). *>
fn TomlValue? TomlParser.parse_number(&self, String word) @private
{
	switch (word)
	{
		case "inf": case "+inf": return { .kind = FLOAT, .float_ = double::inf };
		case "-inf": return { .kind = FLOAT, .float_ = -double::inf };
		case "nan": case "+nan": case "-nan": return { .kind = FLOAT, .float_ = double::nan };
	}
	if (word.len > 2 && word[0] == '0' && (word[1] == 'x' || word[1] == 'o' || word[1] == 'b'))
	{
		int base = word[1] == 'x' ? 16 : word[1] == 'o' ? 8 : 2;
		String digits = strip_underscores(word[2..]) ?? self.fail("invalid number `%s`", word)!;
		long? v = digits.to_long(base);
		if (catch v) return self.fail("invalid number `%s`", word);
		return { .kind = INTEGER, .integer = v };
	}
	String clean = strip_underscores(word) ?? self.fail("invalid number `%s`", word)!;
	bool is_float = false;
	foreach (ch : clean) if (ch == '.' || ch == 'e' || ch == 'E') is_float = true;
	String unsigned = clean.len && (clean[0] == '+' || clean[0] == '-') ? clean[1..] : clean;
	if (!unsigned.len || !unsigned[0].is_digit()) return self.fail("invalid value `%s`", word);
	// Leading zeros are not allowed (except a single 0 or before the decimal point).
	if (unsigned.len > 1 && unsigned[0] == '0' && unsigned[1].is_digit()) return self.fail("invalid number `%s`", word);
	if (is_float)
	{
		// TOML: a dot must have digits on both sides.
		foreach (i, ch : clean)
		{
			if (ch != '.') continue;
			if (i == 0 || !clean[i - 1].is_digit() || i + 1 >= clean.len || !clean[i + 1].is_digit()) return self.fail("invalid float `%s`", word);
		}
		double? d = clean.to_double();
		if (catch d) return self.fail("invalid float `%s`", word);
		return { .kind = FLOAT, .float_ = d };
	}
	long? v = clean.to_long();
	if (catch v) return self.fail("invalid integer `%s`", word);
	return { .kind = INTEGER, .integer = v };
}

<* Remove `_` separators; each must be between two digits. *>
fn String? strip_underscores(String word) @private
{
	DString out;
	out.init(tmem);
	foreach (i, ch : word)
	{
		if (ch != '_')
		{
			out.append_char(ch);
			continue;
		}
		if (i == 0 || i + 1 >= word.len || !word[i - 1].is_xdigit() || !word[i + 1].is_xdigit()) return egui_kittest::INVALID_KITTEST_TOML~;
	}
	return out.str_view();
}

<* A basic (`"..."`, with escapes) or literal (`'...'`) single-line string, allocated with tmem. *>
fn TomlValue? TomlParser.parse_string(&self) @private
{
	char quote = self.peek();
	self.pos++;
	if (self.pos + 1 < self.text.len && self.text[self.pos] == quote && self.text[self.pos + 1] == quote)
	{
		return self.fail("multi-line strings are not supported");
	}
	DString out;
	out.init(tmem);
	while (true)
	{
		if (self.at_end() || self.peek() == '\n') return self.fail("unterminated string");
		char c = self.peek();
		self.pos++;
		if (c == quote) break;
		if (c != '\\' || quote == '\'')
		{
			out.append_char(c);
			continue;
		}
		if (self.at_end()) return self.fail("unterminated string");
		char e = self.peek();
		self.pos++;
		switch (e)
		{
			case 'b': out.append_char('\b');
			case 't': out.append_char('\t');
			case 'n': out.append_char('\n');
			case 'f': out.append_char('\f');
			case 'r': out.append_char('\r');
			case 'e': out.append_char(0x1B);
			case '"': out.append_char('"');
			case '\\': out.append_char('\\');
			case 'u':
			case 'U':
				usz n = e == 'u' ? 4 : 8;
				if (self.pos + n > self.text.len) return self.fail("invalid unicode escape");
				uint? cp = self.text[self.pos:n].to_uint(16);
				if (catch cp) return self.fail("invalid unicode escape");
				self.pos += n;
				out.append_char32(cp);
			default:
				return self.fail("invalid escape `\\%c`", e);
		}
	}
	return { .kind = STRING, .str = out.str_view() };
}
