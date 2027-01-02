<*
 Scripts, locales and generic families: the parts of `fontique` (`Script`, `Language`, `GenericFamily`) that
 Rust's `egui_system_font_provider` uses, plus the system locale (Rust: the `sys_locale` crate).
*>
module egui_system_font_provider;
import std::io, std::os::env;

<* `Language.parse`: not a BCP-47 language tag (Rust: `fontique::Language::parse` returning `Err`). *>
excuse INVALID_LOCALE;
<* `Language.script` / `Language.region`: the tag has no such subtag (Rust returns `None`). *>
excuse NO_SUBTAG;
<* `get_locale`: the system has no (usable) locale (Rust: `sys_locale::get_locale` returning `None`). *>
excuse NO_LOCALE;

<*
 A writing system, as a four-letter ISO 15924 code like `Latn` or `Hani`, packed big-endian into 32 bits
 (Rust: `fontique::Script`, a `[u8; 4]` tag). Make one with `script::from_bytes("Latn")`.
*>
typedef Script @constinit = uint;

<* The four-letter ISO 15924 code as bytes, e.g. "Hani". *>
fn char[4] Script.code(self) @private
{
	char[4] s;
	for (int i = 0; i < 4; i++) s[i] = (char)((uint)self >> (24 - 8 * i));
	return s;
}

<* The four-letter ISO 15924 code, e.g. "Hani", allocated with `allocator`. *>
fn String Script.to_string(self, Allocator allocator = tmem)
{
	char[4] code = self.code();
	return ((String)&code).copy(allocator);
}

<* Print the four-letter code. *>
fn sz? Script.to_format(&self, Formatter* f) @dynamic
{
	char[4] code = self.code();
	return f.print((String)&code);
}

<* Constructors of `Script` (Rust: `Script::from_bytes` and `Script::parse`). *>
module egui_system_font_provider::script;
import egui_system_font_provider;

<*
 The script with this four-letter ISO 15924 code (Rust: `Script::from_bytes(*b"Latn")`).
 @require code.len == 4 : "A script code has four letters"
*>
fn Script from_bytes(String code)
	=> (Script)((uint)code[0] << 24 | (uint)code[1] << 16 | (uint)code[2] << 8 | (uint)code[3]);

<*
 Parse a four-letter script code in any letter case, e.g. "hani" → `Hani` (Rust: `Script::parse`).
 @return? egui_system_font_provider::INVALID_LOCALE
*>
fn Script? parse(String code)
{
	if (code.len != 4) return egui_system_font_provider::INVALID_LOCALE~;
	char[4] b;
	foreach (i, c : code)
	{
		if (!c.is_alpha()) return egui_system_font_provider::INVALID_LOCALE~;
		b[i] = i == 0 ? c.to_upper() : c.to_lower();
	}
	return from_bytes((String)b[..]);
}

module egui_system_font_provider;
import std::io;

<*
 A BCP-47 language identifier like `ja`, `zh-Hans` or `de-DE` (Rust: `fontique::Language`).
 Only the language, script and region subtags are kept; variants and extensions are validated and dropped.
 Parse one with `language::parse`. Stored inline, so it can be copied freely.
*>
struct Language
{
	char[8] language_; // lower case, 2-3 or 5-8 letters
	char language_len;
	char[4] script_; // title case, all zero if absent
	char[3] region_; // upper case letters or digits
	char region_len; // 0 if absent
}

<* The language subtag, e.g. "zh" (Rust: `Language::language`). *>
fn String Language.language(&self) => (String)self.language_[:self.language_len];

<*
 The script subtag, e.g. "Hant" (Rust: `Language::script` returning `Option`).
 @return? NO_SUBTAG
*>
fn String? Language.script(&self)
{
	if (self.script_[0] == 0) return NO_SUBTAG~;
	return (String)self.script_[..];
}

<*
 The region subtag, e.g. "TW" (Rust: `Language::region` returning `Option`).
 @return? NO_SUBTAG
*>
fn String? Language.region(&self)
{
	if (self.region_len == 0) return NO_SUBTAG~;
	return (String)self.region_[:self.region_len];
}

<* Are both the same language, script and region? *>
fn bool Language.eq(&self, Language* other)
	=> self.language() == other.language() && self.script_[..] == other.script_[..] && self.region_[:self.region_len] == other.region_[:other.region_len];

<* Print as a BCP-47 tag, e.g. `zh-Hant-TW`. *>
fn sz? Language.to_format(&self, Formatter* f) @dynamic
{
	sz n = f.print(self.language())!;
	if (try s = self.script()) n += f.printf("-%s", s)!;
	if (try r = self.region()) n += f.printf("-%s", r)!;
	return n;
}

<* Constructors of `Language` (Rust: `Language::parse`). *>
module egui_system_font_provider::language;
import egui_system_font_provider, std::core::string, std::io;

<* Are all chars of `s` ASCII letters? *>
fn bool all_alpha(String s) @private
{
	foreach (c : s) if (!c.is_alpha()) return false;
	return true;
}

<* Are all chars of `s` ASCII digits? *>
fn bool all_digit(String s) @private
{
	foreach (c : s) if (!c.is_digit()) return false;
	return true;
}

<* Are all chars of `s` ASCII letters or digits? *>
fn bool all_alnum(String s) @private
{
	foreach (c : s) if (!c.is_alnum()) return false;
	return true;
}

<*
 Parse a BCP-47 language tag like "ja", "zh-Hans-CN" or "de_DE" (`-` or `_` between subtags, any letter case)
 (Rust: `Language::parse`).
 @return? egui_system_font_provider::INVALID_LOCALE
*>
fn Language? parse(String tag)
{
	Language out;
	usz start = 0;
	int part = 0; // 0 language, 1 script, 2 region, 3 variants, 4 extensions
	if (tag.len == 0) return egui_system_font_provider::INVALID_LOCALE~;
	for (usz i = 0; i <= tag.len; i++)
	{
		if (i < tag.len && tag[i] != '-' && tag[i] != '_') continue;
		String sub = tag[start:i - start];
		start = i + 1;
		if (sub.len == 0 || sub.len > 8 || !all_alnum(sub)) return egui_system_font_provider::INVALID_LOCALE~;
		if (part == 0)
		{
			if (!all_alpha(sub) || sub.len == 4 || sub.len < 2) return egui_system_font_provider::INVALID_LOCALE~;
			foreach (j, c : sub) out.language_[j] = c.to_lower();
			out.language_len = (char)sub.len;
			part = 1;
			continue;
		}
		if (part == 4) continue; // inside an extension: anything goes
		if (sub.len == 1)
		{
			part = 4; // an extension (or private use) singleton
			continue;
		}
		if (part <= 1 && sub.len == 4 && all_alpha(sub))
		{
			foreach (j, c : sub) out.script_[j] = j == 0 ? c.to_upper() : c.to_lower();
			part = 2;
			continue;
		}
		if (part <= 2 && ((sub.len == 2 && all_alpha(sub)) || (sub.len == 3 && all_digit(sub))))
		{
			foreach (j, c : sub) out.region_[j] = c.to_upper();
			out.region_len = (char)sub.len;
			part = 3;
			continue;
		}
		// A variant: 5-8 alphanumerics, or 4 starting with a digit.
		if ((sub.len >= 5) || (sub.len == 4 && sub[0].is_digit()))
		{
			part = 3;
			continue;
		}
		return egui_system_font_provider::INVALID_LOCALE~;
	}
	return out;
}

<*
 Like Rust's `parse_locale`: parse `locale`, and log a warning when it is not a language tag.
 @return? egui_system_font_provider::INVALID_LOCALE
*>
fn Language? parse_locale(String locale)
{
	Language? language = parse(locale);
	if (catch err = language)
	{
		io::eprintfn("egui_system_font_provider: Failed to parse locale \"%s\": %s", locale, err);
		return err~;
	}
	return language;
}

module egui_system_font_provider;
import std::io, std::os::env;

<*
 A CSS generic font family, resolved by the operating system (Rust: `fontique::GenericFamily`).
 The provider uses SANS_SERIF, MONOSPACE, SYSTEM_UI, EMOJI, MATH and SERIF.
*>
enum GenericFamily : char
{
	SERIF,
	SANS_SERIF,
	MONOSPACE,
	CURSIVE,
	FANTASY,
	SYSTEM_UI,
	UI_SERIF,
	UI_SANS_SERIF,
	UI_MONOSPACE,
	UI_ROUNDED,
	EMOJI,
	MATH,
	FANG_SONG,
}

// ---------------------------------------------------------------------------------------------------------------------
// The system locale (Rust: the `sys_locale` crate)

extern fn CInt get_user_default_locale_name(Char16* name, CInt len) @cname("GetUserDefaultLocaleName") @feat(WIN32);

<*
 The user's locale as a BCP-47 tag like "en-US", allocated with `allocator` (Rust: `sys_locale::get_locale`).
 Windows: `GetUserDefaultLocaleName`. Elsewhere: `LC_ALL`, then `LC_MESSAGES`, then `LANG`, with the encoding and
 modifier (`.UTF-8`, `@euro`) dropped and `_` turned into `-`; "C" and "POSIX" mean no locale.
 (On macOS, Rust asks CoreFoundation for the preferred languages; this port reads the same variables as on Linux.)
 @return? NO_LOCALE
*>
fn String? get_locale(Allocator allocator = tmem)
{
	$if env::WIN32:
		Char16[85] buf; // LOCALE_NAME_MAX_LENGTH
		CInt n = get_user_default_locale_name(&buf, buf.len);
		if (n <= 1) return NO_LOCALE~;
		return string::from_utf16(allocator, buf[:n - 1]) ?? NO_LOCALE~;
	$else
		foreach (name : (String[]){ "LC_ALL", "LC_MESSAGES", "LANG" })
		{
			String? value = env::tget_var(name);
			if (catch value) continue;
			if (value.len == 0) continue;
			usz end = value.len;
			foreach (i, c : value)
			{
				if (c == '.' || c == '@') { end = (usz)i; break; }
			}
			String tag = value[:end];
			if (tag == "C" || tag == "POSIX" || tag.len == 0) return NO_LOCALE~;
			return tag.replace(allocator, "_", "-");
		}
		return NO_LOCALE~;
	$endif
}
