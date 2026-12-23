<*
 Syntax highlighting for code (egui_extras/src/syntax_highlighting.rs).

 This is Rust's built-in fallback highlighter (used without the `syntect` feature): a very simple
 tokenizer that works okish for C, C++, JavaScript, TypeScript, JSON, Python, Rust, shell
 scripts, SQL, TOML and YAML.

 The `syntect` backend is replaced by a pure C3 equivalent with the same API: `SyntectTheme` (the seven
 themes egui offers, as color palettes for the token types: `code_theme::from_syntect_theme`),
 `SyntectSettings` (a set of `Syntax` definitions, i.e. tokenizer rules, that you can extend) and
 `highlight_with`. It does not read Sublime `.sublime-syntax`/`.tmTheme` files.

   CodeTheme theme = code_theme::from_memory(ui.ctx, &ui.style);
   syntax_highlighting::code_view_ui(ui, &theme, "fn main() {}", "rs");
*>
module egui_extras::syntax_highlighting;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list, std::core::ascii;

<*
 The kinds of tokens the fallback highlighter tells apart. Rust: `syntax_highlighting::TokenType`.

 Use `CodeTheme.format_mut` to change how each is shown.
*>
enum TokenType : char
{
	COMMENT,        // `// line`, `/* block */`, `# hash` or `-- dash` comments, depending on the language
	FUNCTION,       // an identifier directly followed by `(`
	KEYWORD,        // a reserved word of the language, e.g. `fn` or `SELECT`
	LITERAL,        // any other word, including identifiers and numbers
	STRING_LITERAL, // a quoted string, including its quotes
	PUNCTUATION,    // any other character, e.g. `;` or `{`
	WHITESPACE,     // spaces, tabs and newlines
}

<* A selected color theme: the colors and fonts of the highlighted tokens. Rust: `syntax_highlighting::CodeTheme`. *>
struct CodeTheme
{
	bool dark_mode;            // see `is_dark()`
	TextFormat[TokenType::len] formats;  // per `TokenType` (see `format()`)
}

<* Is this the dark theme? Rust: `CodeTheme::is_dark`. *>
fn bool CodeTheme.is_dark(&self) => self.dark_mode;
<* How tokens of the given type are shown. Rust: `CodeTheme::format`. *>
fn TextFormat* CodeTheme.format(&self, TokenType token_type) => &self.formats[token_type.ordinal];
<*
 Change how tokens of the given type are shown, e.g. to match the colors of your app:
 `theme.format_mut(KEYWORD).color = color32::from_rgb(200, 150, 255);`
 Rust: `CodeTheme::format_mut`.
*>
fn TextFormat* CodeTheme.format_mut(&self, TokenType token_type) => &self.formats[token_type.ordinal];

<*
 This theme with a monospace font of `font_size` for every token. Rust: `CodeTheme::with_font_size`
 (only with the `syntect` feature in Rust; here it changes the font of all token formats).
*>
fn CodeTheme CodeTheme.with_font_size(self, float font_size) => self.with_font_id(font_id::monospace(font_size));

<* This theme with `font_id` for every token. Rust: `CodeTheme::with_font_id` (`syntect` feature in Rust). *>
fn CodeTheme CodeTheme.with_font_id(self, FontId font_id)
{
	foreach (&f : self.formats) f.font_id = font_id;
	return self;
}

<* Is this theme equal to `other`? *>
fn bool CodeTheme.eq(&self, CodeTheme* other)
{
	if (self.dark_mode != other.dark_mode) return false;
	for (int i = 0; i < TokenType::len; i++)
	{
		if (!(self.formats[i] == other.formats[i])) return false;
	}
	return true;
}

<*
 Store the theme in egui Memory (one dark and one light theme, chosen by the Context's style).
 Rust: `CodeTheme::store_in_memory`.
*>
fn void CodeTheme.store_in_memory(self, Context* ctx)
{
	StoredTheme* s = ctx.memory().data.get_or_default(theme_id(ctx.style.visuals.dark_mode), StoredTheme);
	s.has = true;
	s.theme = self;
}

<* A theme saved in egui Memory by `CodeTheme.store_in_memory` (internal; Rust stores `CodeTheme` itself). *>
struct StoredTheme
{
	bool has;
	CodeTheme theme;
}

<* The Memory id of the stored dark or light theme (internal). *>
fn Id theme_id(bool dark) => id::new(dark ? "egui_extras::CodeTheme::dark" : "egui_extras::CodeTheme::light");

const Id SELECTED_TOKEN_ID @private = (Id)0x5E1EC7ED_70CE | 1;

struct SelectedToken @private
{
	TokenType tt;
}

<* Show UI for changing the color theme. Rust: `CodeTheme::ui`. *>
fn void CodeTheme.ui(&self, Ui* ui)
{
	ui.horizontal_top(fn (Ui* ui, void* data) {
		CodeTheme* self = data;
		SelectedToken* selected = ui.ctx.memory().data.get_or_default(SELECTED_TOKEN_ID, SelectedToken);
		ui.vertical(fn (Ui* ui, void* data) {
			CodeTheme* self = data;
			ui.set_width(150.0f);
			ui.horizontal(fn (Ui* ui, void* data) {
				CodeTheme* self = data;
				ui.selectable_value(&self.dark_mode, true, "🌙 Dark theme").on_hover_text("Use the dark mode theme");
				ui.selectable_value(&self.dark_mode, false, "☀️ Light theme").on_hover_text("Use the light mode theme");
			}, self);
			ui.scope(fn (Ui* ui, void* data) {
				CodeTheme* self = data;
				SelectedToken* selected = ui.ctx.memory().data.get_or_default(SELECTED_TOKEN_ID, SelectedToken);
				TokenType[6] tts = { COMMENT, FUNCTION, KEYWORD, LITERAL, STRING_LITERAL, PUNCTUATION };
				String[6] names = { "// comment", "function()", "keyword", "literal", "\"string literal\"", "punctuation ;" };
				for (int i = 0; i < 6; i++)
				{
					TextFormat* format = self.format(tts[i]);
					ui.style.has_override_text_style = true;  // Rust: `override_font_id`
					ui.style.override_text_style = MONOSPACE;
					ui.style.visuals.has_override_text_color = true;
					ui.style.visuals.override_text_color = format.color;
					ui.radio_value(&selected.tt, tts[i], names[i]);
				}
			}, self);
			float size = monospace_font_size(&ui.style);
			CodeTheme reset_value = self.dark_mode ? code_theme::dark(size) : code_theme::light(size);
			if (ui.add_enabled(!self.eq(&reset_value), &&button::new("Reset theme")).clicked()) *self = reset_value;
		}, self);
		ui.add_space(16.0f);
		egui::frame::group(&ui.style).inner_margin(margin::same(2)).show(ui, fn (Ui* ui, void* data) {
			CodeTheme* self = data;
			SelectedToken* selected = ui.ctx.memory().data.get_or_default(SELECTED_TOKEN_ID, SelectedToken);
			ui.style.has_override_text_style = true;
			ui.style.override_text_style = SMALL;
			ui.style.spacing.slider_width = 128.0f;  // controls the color picker size
			color_picker::color_picker_color32(ui, &self.format_mut(selected.tt).color, false);
		}, self);
	}, self);
}

<* The size of the monospace font of `style`. *>
fn float monospace_font_size(Style* style) => style.text_style_font(MONOSPACE).size;

<* The code font: the monospace font of `style`. Rust: `override_font_id` or `TextStyle::Monospace`. *>
fn FontId code_font(Style* style)
	=> style.has_override_text_style ? style.text_style_font(style.override_text_style) : style.text_style_font(MONOSPACE);

<* View some code with syntax highlighting. Rust: `syntax_highlighting::code_view_ui` (the C3 Label cannot select a LayoutJob, so the text is not selectable). *>
fn Response code_view_ui(Ui* ui, CodeTheme* theme, String code, String language)
{
	LayoutJob job = highlight(ui.ctx, &ui.style, theme, code, language);
	job.wrap.max_width = ui.available_width();
	Galley* galley = ui.ctx.layout_job(job);
	Rect rect;
	Response response = ui.allocate_exact_size(galley.size(), egui::SENSE_HOVER, &rect);
	if (ui.is_visible()) ui.painter.galley(rect.min, galley, ui.style.visuals.text_color());
	return response;
}

<*
 Add syntax highlighting to a code string. The job is allocated with the frame allocator
 (Rust memoizes it in a frame cache; here it is computed each call). Rust: `syntax_highlighting::highlight`.
*>
fn LayoutJob highlight(Context* ctx, Style* style, CodeTheme* theme, String code, String language)
{
	Allocator a = ctx.frame_allocator();
	LayoutJob? job = highlight_impl(a, theme, code, language);
	if (try job) return job;
	// Fallback: an unsupported language.
	return layout_job::simple(a, code, code_font(style), theme.dark_mode ? color32::LIGHT_GRAY : color32::DARK_GRAY, float::inf);
}

<* The language is not supported by the fallback highlighter. *>
excuse UNSUPPORTED_LANGUAGE;

<*
 Highlight `text` with the fallback tokenizer. Rust: `Highlighter::highlight_impl` (private).

 @return? UNSUPPORTED_LANGUAGE
*>
fn LayoutJob? highlight_impl(Allocator allocator, CodeTheme* theme, String text, String language)
{
	Language lang = language_new(language)!;
	return tokenize(allocator, theme, text, &lang);
}

<* Run the fallback tokenizer with the rules of `lang`. *>
fn LayoutJob tokenize(Allocator allocator, CodeTheme* theme, String text, Language* lang) @private
{
	LayoutJob job;
	job.init(allocator);
	while (text.len > 0)
	{
		sz end;
		TokenType tt;
		if ((lang.double_slash_comments && text.starts_with("//"))
			|| (lang.double_dash_comments && text.starts_with("--"))
			|| (lang.hash_comments && text.starts_with("#")))
		{
			end = text.index_of_char('\n') ?? text.len;
			tt = COMMENT;
		}
		else if (lang.block_comments && text.starts_with("/*"))
		{
			end = text.len;
			if (try i = text[2..].index_of("*/")) end = i + 4;
			tt = COMMENT;
		}
		else if (try delimiter = find_delimiter(lang, text))
		{
			end = string_literal_len(text, delimiter);
			tt = STRING_LITERAL;
		}
		else if (is_word_char(text[0]))
		{
			end = 1;
			while (end < text.len && is_word_char(text[end])) end++;
			String word = text[:end];
			if (lang.is_keyword(word))
			{
				tt = KEYWORD;
			}
			else if (text[end..].starts_with("(") && !ascii::is_digit(word[0]))
			{
				tt = FUNCTION;
			}
			else
			{
				tt = LITERAL;
			}
		}
		else if (ascii::is_space(text[0]))
		{
			end = 1;
			while (end < text.len && ascii::is_space(text[end])) end++;
			tt = WHITESPACE;
		}
		else
		{
			end = utf8_char_len(text);
			tt = PUNCTUATION;
		}
		job.append(text[:end], 0.0f, theme.formats[tt.ordinal]);
		text = text[end..];
	}
	return job;
}

<* Byte length of the UTF-8 character at the start of `text`. *>
fn sz utf8_char_len(String text) @private
{
	sz end = 1;
	while (end < text.len && (text[end] & 0xC0) == 0x80) end++;
	return end;
}

<* Can this character be part of a word (identifier or keyword)? *>
fn bool is_word_char(char c) @private => ascii::is_alnum(c) || c == '_';

<*
 The string delimiter `text` starts with.
 @return? NOT_FOUND
*>
fn String? find_delimiter(Language* lang, String text) @private
{
	foreach (d : lang.string_delimiters) if (text.starts_with(d)) return d;
	return NOT_FOUND~;
}

<*
 Byte length of the string literal at the start of `text`, including both delimiters.
 A backslash escapes the character after it; an unterminated string ends at the end of its line.
*>
fn sz string_literal_len(String text, String delimiter) @private
{
	String body = text[delimiter.len..];
	for (sz i = 0; i < body.len; i += utf8_char_len(body[i..]))
	{
		if (body[i] == '\\')
		{
			i += utf8_char_len(body[i..]);
			if (i >= body.len) break;
		}
		else if (body[i..].starts_with(delimiter))
		{
			return delimiter.len + i + delimiter.len;
		}
	}
	return text.index_of_char('\n') ?? text.len;
}

<* What the fallback tokenizer knows about a language. Rust: the private `Language`. *>
struct Language @private
{
	bool double_slash_comments; // `// comment`
	bool block_comments;        // `/* comment */`
	bool double_dash_comments;  // `-- comment`
	bool hash_comments;         // `# comment`
	String[] string_delimiters; // longer delimiters first, so `"""` is not read as an empty `""`
	bool case_insensitive_keywords;  // if true, `keywords` are lowercase
	String[] keywords;
}

fn bool Language.is_keyword(&self, String word)
{
	foreach (k : self.keywords)
	{
		if (k.len != word.len) continue;
		bool same = true;
		for (sz i = 0; i < k.len; i++)
		{
			char c = self.case_insensitive_keywords ? ascii::to_lower(word[i]) : word[i];
			if (c != k[i]) { same = false; break; }
		}
		if (same) return true;
	}
	return false;
}

fn bool lang_is(String language, String name) @private
{
	if (language.len != name.len) return false;
	for (sz i = 0; i < name.len; i++) if (ascii::to_lower(language[i]) != name[i]) return false;
	return true;
}

fn Language? language_new(String language) @private
{
	foreach (n : (String[]){ "c", "h", "hpp", "cpp", "c++" }) if (lang_is(language, n)) return LANGUAGE_CPP;
	foreach (n : (String[]){ "js", "javascript", "jsx", "mjs", "ts", "typescript", "tsx" }) if (lang_is(language, n)) return LANGUAGE_JAVASCRIPT;
	foreach (n : (String[]){ "json", "jsonc", "json5" }) if (lang_is(language, n)) return LANGUAGE_JSON;
	foreach (n : (String[]){ "py", "python" }) if (lang_is(language, n)) return LANGUAGE_PYTHON;
	foreach (n : (String[]){ "rs", "rust" }) if (lang_is(language, n)) return LANGUAGE_RUST;
	foreach (n : (String[]){ "bash", "sh", "shell", "zsh" }) if (lang_is(language, n)) return LANGUAGE_SHELL;
	if (lang_is(language, "sql")) return LANGUAGE_SQL;
	if (lang_is(language, "toml")) return LANGUAGE_TOML;
	foreach (n : (String[]){ "yaml", "yml" }) if (lang_is(language, n)) return LANGUAGE_YAML;
	return UNSUPPORTED_LANGUAGE~;
}


// Keywords and delimiters, generated from the Rust source.
const String[] CPP_KEYWORDS @private = {
	"alignas", "alignof", "and_eq", "and", "asm", "atomic_cancel", "atomic_commit", "atomic_noexcept",
	"auto", "bitand", "bitor", "bool", "break", "case", "catch", "char", "char16_t", "char32_t",
	"char8_t", "class", "co_await", "co_return", "co_yield", "compl", "concept", "const_cast", "const",
	"consteval", "constexpr", "constinit", "continue", "decltype", "default", "delete", "do", "double",
	"dynamic_cast", "else", "enum", "explicit", "export", "extern", "false", "float", "for", "friend",
	"goto", "if", "inline", "int", "long", "mutable", "namespace", "new", "noexcept", "not_eq", "not",
	"nullptr", "operator", "or_eq", "or", "private", "protected", "public", "reflexpr", "register",
	"reinterpret_cast", "requires", "return", "short", "signed", "sizeof", "static_assert",
	"static_cast", "static", "struct", "switch", "synchronized", "template", "this", "thread_local",
	"throw", "true", "try", "typedef", "typeid", "typename", "union", "unsigned", "using", "virtual",
	"void", "volatile", "wchar_t", "while", "xor_eq", "xor",
};
const String[] CPP_DELIMITERS @private = { "\"", "'" };
const Language LANGUAGE_CPP @private = { true, true, false, false, CPP_DELIMITERS, false, CPP_KEYWORDS };

const String[] JAVASCRIPT_KEYWORDS @private = {
	"abstract", "as", "async", "await", "break", "case", "catch", "class", "const", "continue",
	"debugger", "declare", "default", "delete", "do", "else", "enum", "export", "extends", "false",
	"finally", "for", "from", "function", "if", "implements", "import", "in", "instanceof", "interface",
	"keyof", "let", "namespace", "new", "null", "of", "private", "protected", "public", "readonly",
	"return", "static", "super", "switch", "this", "throw", "true", "try", "type", "typeof",
	"undefined", "var", "void", "while", "with", "yield",
};
const String[] JAVASCRIPT_DELIMITERS @private = { "\"", "'", "`" };
<* JavaScript and TypeScript. *>
const Language LANGUAGE_JAVASCRIPT @private = { true, true, false, false, JAVASCRIPT_DELIMITERS, false, JAVASCRIPT_KEYWORDS };

const String[] JSON_KEYWORDS @private = {
	"false", "null", "true",
};
const String[] JSON_DELIMITERS @private = { "\"" };
const Language LANGUAGE_JSON @private = { true, true, false, false, JSON_DELIMITERS, false, JSON_KEYWORDS };

const String[] PYTHON_KEYWORDS @private = {
	"and", "as", "assert", "break", "class", "continue", "def", "del", "elif", "else", "except",
	"False", "finally", "for", "from", "global", "if", "import", "in", "is", "lambda", "None",
	"nonlocal", "not", "or", "pass", "raise", "return", "True", "try", "while", "with", "yield",
};
const String[] PYTHON_DELIMITERS @private = { "\"\"\"", "'''", "\"", "'" };
const Language LANGUAGE_PYTHON @private = { false, false, false, true, PYTHON_DELIMITERS, false, PYTHON_KEYWORDS };

const String[] RUST_KEYWORDS @private = {
	"as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
	"false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub",
	"ref", "return", "self", "Self", "static", "struct", "super", "trait", "true", "type", "unsafe",
	"use", "where", "while",
};
const String[] RUST_DELIMITERS @private = { "\"" };
const Language LANGUAGE_RUST @private = { true, true, false, false, RUST_DELIMITERS, false, RUST_KEYWORDS };

const String[] SHELL_KEYWORDS @private = {
	"case", "do", "done", "elif", "else", "esac", "export", "fi", "for", "function", "if", "in",
	"local", "return", "then", "until", "while",
};
const String[] SHELL_DELIMITERS @private = { "\"", "'" };
<* Bash, sh, zsh, … *>
const Language LANGUAGE_SHELL @private = { false, false, false, true, SHELL_DELIMITERS, false, SHELL_KEYWORDS };

const String[] SQL_KEYWORDS @private = {
	"add", "all", "alter", "and", "any", "as", "asc", "between", "by", "case", "cast", "check",
	"column", "constraint", "create", "cross", "database", "default", "delete", "desc", "distinct",
	"drop", "else", "end", "exists", "false", "foreign", "from", "full", "group", "having", "if", "in",
	"index", "inner", "insert", "intersect", "into", "is", "join", "key", "left", "like", "limit",
	"not", "null", "offset", "on", "or", "order", "outer", "primary", "references", "replace", "right",
	"select", "set", "table", "then", "true", "union", "unique", "update", "using", "values", "view",
	"when", "where", "with",
};
const String[] SQL_DELIMITERS @private = { "\"", "'" };
const Language LANGUAGE_SQL @private = { false, false, true, false, SQL_DELIMITERS, true, SQL_KEYWORDS };

const String[] TOML_KEYWORDS @private = {};
const String[] TOML_DELIMITERS @private = { "\"\"\"", "'''", "\"", "'" };
const Language LANGUAGE_TOML @private = { false, false, false, true, TOML_DELIMITERS, false, TOML_KEYWORDS };

const String[] YAML_KEYWORDS @private = {
	"false", "null", "true",
};
const String[] YAML_DELIMITERS @private = { "\"", "'" };
const Language LANGUAGE_YAML @private = { false, false, false, true, YAML_DELIMITERS, false, YAML_KEYWORDS };

<* Constructors of `CodeTheme` (Rust: `CodeTheme::...`). *>
module egui_extras::syntax_highlighting::code_theme;
import egui_extras::syntax_highlighting, egui, epaint, ecolor;

<* Rust: `CodeTheme::default` (`dark(12.0)`). *>
fn CodeTheme default_() => dark(12.0f);

<* Selects either the dark or the light theme based on `style`. Rust: `CodeTheme::from_style`. *>
fn CodeTheme from_style(Style* style)
{
	FontId font_id = syntax_highlighting::code_font(style);
	return style.visuals.dark_mode ? dark_with_font_id(font_id) : light_with_font_id(font_id);
}

<* The dark theme with a monospace font of this size. Rust: `CodeTheme::dark`. *>
fn CodeTheme dark(float font_size) => dark_with_font_id(font_id::monospace(font_size));
<* The light theme with a monospace font of this size. Rust: `CodeTheme::light`. *>
fn CodeTheme light(float font_size) => light_with_font_id(font_id::monospace(font_size));

<* Load the code theme from egui Memory (one dark and one light theme). Rust: `CodeTheme::from_memory`. *>
fn CodeTheme from_memory(Context* ctx, Style* style)
{
	StoredTheme* s = ctx.memory().data.get(syntax_highlighting::theme_id(style.visuals.dark_mode), StoredTheme);
	if (s && s.has) return s.theme;
	float size = syntax_highlighting::monospace_font_size(style);
	return style.visuals.dark_mode ? dark(size) : light(size);
}

fn CodeTheme dark_with_font_id(FontId f) @private
{
	CodeTheme t = { .dark_mode = true };
	t.formats[TokenType.COMMENT.ordinal] = text_format::simple(f, color32::from_gray(120));
	t.formats[TokenType.FUNCTION.ordinal] = text_format::simple(f, color32::from_rgb(220, 190, 110));
	t.formats[TokenType.KEYWORD.ordinal] = text_format::simple(f, color32::from_rgb(255, 100, 100));
	t.formats[TokenType.LITERAL.ordinal] = text_format::simple(f, color32::from_rgb(87, 165, 171));
	t.formats[TokenType.STRING_LITERAL.ordinal] = text_format::simple(f, color32::from_rgb(109, 147, 226));
	t.formats[TokenType.PUNCTUATION.ordinal] = text_format::simple(f, color32::LIGHT_GRAY);
	t.formats[TokenType.WHITESPACE.ordinal] = text_format::simple(f, color32::TRANSPARENT);
	return t;
}

fn CodeTheme light_with_font_id(FontId f) @private
{
	CodeTheme t = { .dark_mode = false };
	t.formats[TokenType.COMMENT.ordinal] = text_format::simple(f, color32::GRAY);
	t.formats[TokenType.FUNCTION.ordinal] = text_format::simple(f, color32::from_rgb(170, 110, 0));
	t.formats[TokenType.KEYWORD.ordinal] = text_format::simple(f, color32::from_rgb(235, 0, 0));
	t.formats[TokenType.LITERAL.ordinal] = text_format::simple(f, color32::from_rgb(153, 134, 255));
	t.formats[TokenType.STRING_LITERAL.ordinal] = text_format::simple(f, color32::from_rgb(37, 203, 105));
	t.formats[TokenType.PUNCTUATION.ordinal] = text_format::simple(f, color32::DARK_GRAY);
	t.formats[TokenType.WHITESPACE.ordinal] = text_format::simple(f, color32::TRANSPARENT);
	return t;
}

// ---------------------------------------------------------------------------
// The `syntect` API, on the fallback tokenizer.

module egui_extras::syntax_highlighting;
import egui, emath, ecolor, epaint, std::collections::list, std::core::ascii;

<* The color themes of the `syntect` highlighter. Rust: `syntax_highlighting::SyntectTheme`. *>
enum SyntectTheme : char
{
	BASE16_EIGHTIES_DARK,
	BASE16_MOCHA_DARK,
	BASE16_OCEAN_DARK,
	BASE16_OCEAN_LIGHT,
	INSPIRED_GITHUB,
	SOLARIZED_DARK,
	SOLARIZED_LIGHT,
}

<* The name shown in the UI. Rust: `SyntectTheme::name`. *>
fn String SyntectTheme.name(self)
{
	switch (self)
	{
		case BASE16_EIGHTIES_DARK: return "Base16 Eighties (dark)";
		case BASE16_MOCHA_DARK: return "Base16 Mocha (dark)";
		case BASE16_OCEAN_DARK: return "Base16 Ocean (dark)";
		case BASE16_OCEAN_LIGHT: return "Base16 Ocean (light)";
		case INSPIRED_GITHUB: return "InspiredGitHub (light)";
		case SOLARIZED_DARK: return "Solarized (dark)";
		case SOLARIZED_LIGHT: return "Solarized (light)";
	}
}

<* The key of the theme in syntect's default theme set. Rust: `SyntectTheme::syntect_key_name`. *>
fn String SyntectTheme.syntect_key_name(self)
{
	switch (self)
	{
		case BASE16_EIGHTIES_DARK: return "base16-eighties.dark";
		case BASE16_MOCHA_DARK: return "base16-mocha.dark";
		case BASE16_OCEAN_DARK: return "base16-ocean.dark";
		case BASE16_OCEAN_LIGHT: return "base16-ocean.light";
		case INSPIRED_GITHUB: return "InspiredGitHub";
		case SOLARIZED_DARK: return "Solarized (dark)";
		case SOLARIZED_LIGHT: return "Solarized (light)";
	}
}

<* Is this a dark theme? Rust: `SyntectTheme::is_dark`. *>
fn bool SyntectTheme.is_dark(self)
{
	switch (self)
	{
		case BASE16_EIGHTIES_DARK:
		case BASE16_MOCHA_DARK:
		case BASE16_OCEAN_DARK:
		case SOLARIZED_DARK:
			return true;
		case BASE16_OCEAN_LIGHT:
		case INSPIRED_GITHUB:
		case SOLARIZED_LIGHT:
			return false;
	}
}

<*
 The colors of the theme per `TokenType`, from the theme's `.tmTheme` (comment, function name,
 keyword, number/constant, string, foreground; whitespace is transparent).
*>
fn Color32[TokenType::len] SyntectTheme.colors(self)
{
	uint[6] c; // comment, function, keyword, literal, string, punctuation
	switch (self)
	{
		case BASE16_EIGHTIES_DARK: c = { 0x747369, 0x6699cc, 0xcc99cc, 0xf99157, 0x99cc99, 0xd3d0c8 };
		case BASE16_MOCHA_DARK: c = { 0x7e705a, 0x8ab3b5, 0xa89bb9, 0xd28b71, 0xbeb55b, 0xd0c8c6 };
		case BASE16_OCEAN_DARK: c = { 0x65737e, 0x8fa1b3, 0xb48ead, 0xd08770, 0xa3be8c, 0xc0c5ce };
		case BASE16_OCEAN_LIGHT: c = { 0xa7adba, 0x8fa1b3, 0xb48ead, 0xd08770, 0xa3be8c, 0x4f5b66 };
		case INSPIRED_GITHUB: c = { 0x969896, 0x795da3, 0xa71d5d, 0x0086b3, 0x183691, 0x323232 };
		case SOLARIZED_DARK: c = { 0x586e75, 0x268bd2, 0x859900, 0xd33682, 0x2aa198, 0x839496 };
		case SOLARIZED_LIGHT: c = { 0x93a1a1, 0x268bd2, 0x859900, 0xd33682, 0x2aa198, 0x657b83 };
	}
	Color32[TokenType::len] out;
	for (int i = 0; i < 6; i++) out[i] = color32::from_rgb((char)(c[i] >> 16), (char)(c[i] >> 8), (char)c[i]);
	out[TokenType.WHITESPACE.ordinal] = color32::TRANSPARENT;
	return out;
}

<*
 The tokenizer rules of one language: a lightweight stand-in for a syntect syntax definition
 (Rust: `syntect::parsing::SyntaxReference`). The slices are borrowed.
*>
struct Syntax
{
	<* The name to look the syntax up by, e.g. "Rust" (case-insensitive). *>
	String name;
	<* File extensions to look the syntax up by, e.g. "rs". *>
	String[] file_extensions;
	<* `// comment` *>
	bool double_slash_comments;
	<* `/* comment */` *>
	bool block_comments;
	<* `-- comment` *>
	bool double_dash_comments;
	<* `# comment` *>
	bool hash_comments;
	<* String delimiters, longer ones first. *>
	String[] string_delimiters;
	<* If true, `keywords` are lowercase and match any case. *>
	bool case_insensitive_keywords;
	String[] keywords;
}

<*
 The syntaxes `highlight_with` knows (Rust: `syntax_highlighting::SyntectSettings`, whose `ps` is a
 syntect `SyntaxSet` and `ts` a `ThemeSet`; here the themes are the `SyntectTheme` palettes).
*>
struct SyntectSettings
{
	<* The syntaxes, looked up by name or file extension (Rust: `ps`). *>
	List{Syntax} ps;
}

<* Find a syntax by name (case-insensitive), else by file extension. Rust: `find_syntax_by_name`/`find_syntax_by_extension`. *>
fn Syntax*? SyntectSettings.find_syntax(&self, String language)
{
	foreach (&s : self.ps) if (lang_is(language, s.name) || ascii_eq_ignore_case(s.name, language)) return s;
	foreach (&s : self.ps)
	{
		foreach (ext : s.file_extensions) if (ascii_eq_ignore_case(ext, language)) return s;
	}
	return NOT_FOUND~;
}

<* Release the list of syntaxes. *>
fn void SyntectSettings.free(&self) => self.ps.free();

fn bool ascii_eq_ignore_case(String a, String b) @private
{
	if (a.len != b.len) return false;
	for (sz i = 0; i < a.len; i++) if (ascii::to_lower(a[i]) != ascii::to_lower(b[i])) return false;
	return true;
}

<*
 Add syntax highlighting to a code string, with custom settings (Rust: `syntax_highlighting::highlight_with`).
 The language is looked up in `settings` by name or file extension; an unknown language is shown in plain
 gray, as in Rust. Colors come from `theme` (see `code_theme::from_syntect_theme`). The job is allocated
 with the frame allocator.
*>
fn LayoutJob highlight_with(Context* ctx, Style* style, CodeTheme* theme, String code, String language, SyntectSettings* settings)
{
	Allocator a = ctx.frame_allocator();
	Syntax*? syntax = settings.find_syntax(language);
	if (catch syntax)
	{
		return layout_job::simple(a, code, code_font(style), theme.dark_mode ? color32::LIGHT_GRAY : color32::DARK_GRAY, float::inf);
	}
	Language lang = {
		syntax.double_slash_comments, syntax.block_comments, syntax.double_dash_comments, syntax.hash_comments,
		syntax.string_delimiters, syntax.case_insensitive_keywords, syntax.keywords
	};
	return tokenize(a, theme, code, &lang);
}

const String[] EXTENSIONS_CPP @private = { "c", "h", "hpp", "cpp", "c++" };
const String[] EXTENSIONS_JAVASCRIPT @private = { "js", "javascript", "jsx", "mjs", "ts", "typescript", "tsx" };
const String[] EXTENSIONS_JSON @private = { "json", "jsonc", "json5" };
const String[] EXTENSIONS_PYTHON @private = { "py", "python" };
const String[] EXTENSIONS_RUST @private = { "rs", "rust" };
const String[] EXTENSIONS_SHELL @private = { "bash", "sh", "shell", "zsh" };
const String[] EXTENSIONS_SQL @private = { "sql" };
const String[] EXTENSIONS_TOML @private = { "toml" };
const String[] EXTENSIONS_YAML @private = { "yaml", "yml" };

<* Add the syntaxes of the built-in tokenizer (see `syntect_settings::default_`). *>
fn void SyntectSettings.add_builtin_syntaxes(&self)
{
	self.ps.push(syntax_of("C++", EXTENSIONS_CPP, LANGUAGE_CPP));
	self.ps.push(syntax_of("JavaScript", EXTENSIONS_JAVASCRIPT, LANGUAGE_JAVASCRIPT));
	self.ps.push(syntax_of("JSON", EXTENSIONS_JSON, LANGUAGE_JSON));
	self.ps.push(syntax_of("Python", EXTENSIONS_PYTHON, LANGUAGE_PYTHON));
	self.ps.push(syntax_of("Rust", EXTENSIONS_RUST, LANGUAGE_RUST));
	self.ps.push(syntax_of("Shell", EXTENSIONS_SHELL, LANGUAGE_SHELL));
	self.ps.push(syntax_of("SQL", EXTENSIONS_SQL, LANGUAGE_SQL));
	self.ps.push(syntax_of("TOML", EXTENSIONS_TOML, LANGUAGE_TOML));
	self.ps.push(syntax_of("YAML", EXTENSIONS_YAML, LANGUAGE_YAML));
}

fn Syntax syntax_of(String name, String[] extensions, Language l) @private
	=> { name, extensions, l.double_slash_comments, l.block_comments, l.double_dash_comments, l.hash_comments, l.string_delimiters, l.case_insensitive_keywords, l.keywords };

<* Constructors of `SyntectSettings` (Rust: `SyntectSettings::...`). *>
module egui_extras::syntax_highlighting::syntect_settings;
import egui_extras::syntax_highlighting;

<*
 The syntaxes of the built-in tokenizer: C/C++, JavaScript/TypeScript, JSON, Python, Rust, shell,
 SQL, TOML and YAML. Rust: `SyntectSettings::default` (syntect's default syntaxes). Free with `free`.
*>
fn SyntectSettings default_(Allocator allocator = mem)
{
	SyntectSettings s;
	s.ps.init(allocator);
	s.add_builtin_syntaxes();
	return s;
}

<* Associated functions of `SyntectTheme` (Rust: `SyntectTheme::...`). *>
module egui_extras::syntax_highlighting::syntect_theme;
import egui_extras::syntax_highlighting;

<* All themes. Rust: `SyntectTheme::all`. *>
fn SyntectTheme[] all()
{
	static SyntectTheme[SyntectTheme::len] all = SyntectTheme::values;
	return all[..];
}

module egui_extras::syntax_highlighting::code_theme;
import egui_extras::syntax_highlighting, egui, epaint, ecolor;

<*
 A theme with the colors of a syntect theme (dark or light as the theme is). Rust: a `CodeTheme` with
 `syntect_theme` set (its constructors pick `Base16MochaDark` and `SolarizedLight`).
*>
fn CodeTheme from_syntect_theme(SyntectTheme syntect_theme, FontId font_id)
{
	CodeTheme t = { .dark_mode = syntect_theme.is_dark() };
	Color32[TokenType::len] colors = syntect_theme.colors();
	for (int i = 0; i < TokenType::len; i++) t.formats[i] = text_format::simple(font_id, colors[i]);
	return t;
}
