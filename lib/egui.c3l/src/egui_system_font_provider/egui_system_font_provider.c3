<*
 Load system fonts on demand for characters that the fonts installed in egui lack.

 `SystemFontProvider` is an `epaint::FontProvider` backed by the installed system fonts (Rust: by `fontique`, which
 uses the operating system's own font fallback; see `collection.c3` for how this port finds them), to find an
 installed font for a script and locale.

 ```c3
 SystemFontProvider provider = system_font_provider::new();
 defer provider.free();
 egui_ctx.add_font_provider(&provider);
 ```
 Rust: crate `egui_system_font_provider`.
*>
module egui_system_font_provider;
import epaint, std::io, std::thread, std::collections::list;

<*
 The fonts, enumerated on a background thread (Rust: `Mutex<Promise<SystemFonts>>`). Internal to `SystemFontProvider`.
*>
struct FontsPromise
{
	Mutex mutex; // guards everything below, and the use of `fonts`
	Thread thread; // enumerates the fonts
	bool ready; // has `thread` been joined
	SystemFonts fonts;
	Allocator allocator; // of this struct and the fonts
}

<* The background thread of a `FontsPromise`. *>
fn int load_fonts_thread(void* promise)
{
	@pool_init(mem, 1 << 20)
	{
		FontsPromise* p = promise;
		p.fonts = load_system_fonts(p.allocator);
	};
	return 0;
}

<* Lock, wait for the fonts (Rust: `Promise::block_until_ready_mut`) and return them. Unlock with `mutex.unlock`. *>
fn SystemFonts* FontsPromise.lock_ready(&self) @private
{
	self.mutex.lock();
	if (!self.ready)
	{
		(void)self.thread.join();
		self.ready = true;
	}
	return &self.fonts;
}

<*
 Finds installed system fonts for characters that the egui fonts lack (Rust: `SystemFontProvider`).

 Uses the system's font fallback (see `collection.c3`), so e.g. 日本語 gets a Japanese font and العربية an Arabic
 font. The font files are read into memory when first used, and shared by every `FontInsert` made from them.

 Enumerating the system fonts can take hundreds of milliseconds, so `system_font_provider::new` starts doing that
 on a background thread. A lookup before it is done blocks until it is.

 It is a handle: copies share the fonts. Register it by pointer (`ctx.add_font_provider(&provider)`), keep it alive
 as long as the context uses it, and release it once with `free`.
*>
struct SystemFontProvider (FontProvider)
{
	<* Loaded on a background thread by `system_font_provider::new`. *>
	FontsPromise* fonts;
	<* The locale used to pick between fonts for the same script; see `with_locale`. Valid if `has_locale`. *>
	Language locale;
	<* Is `locale` set (Rust: `locale: Option<Language>`). *>
	bool has_locale;
}

<*
 The locale used to pick between fonts for the same script,
 e.g. between a Japanese and a Simplified Chinese font for CJK ideographs.

 A BCP-47 language tag like `"ja"` or `"zh-Hans"`. Use `without_locale` for the platform default (Rust: `None`);
 a tag that can't be parsed also means none, with a warning.

 Default: the system locale. Rust: `SystemFontProvider::with_locale(Some(locale))`.
*>
fn SystemFontProvider SystemFontProvider.with_locale(self, String locale) @inline
{
	if (try language = language::parse_locale(locale))
	{
		self.locale = language;
		self.has_locale = true;
	}
	else
	{
		self.has_locale = false;
	}
	return self;
}

<* Use no locale: the platform default. Rust: `SystemFontProvider::with_locale(None)`. *>
fn SystemFontProvider SystemFontProvider.without_locale(self) @inline
{
	self.has_locale = false;
	return self;
}

<* Wait for the background thread and release the fonts. Call once, on one of the copies. *>
fn void SystemFontProvider.free(&self)
{
	FontsPromise* p = self.fonts;
	if (!p) return;
	self.fonts = null;
	p.lock_ready();
	p.fonts.free();
	p.mutex.unlock();
	p.mutex.destroy();
	alloc::free(p.allocator, p);
}

<*
 Find a system font for the first character of `request.cluster`, added at `FontPriority.LOWEST` to
 `request.family` (Rust: `FontProvider::font_for`). Its name is `system:<family>:<index in family>:<face index>`.
 @return? epaint::NO_FONT
*>
fn FontInsert? SystemFontProvider.font_for(&self, FallbackRequest* request) @dynamic
{
	uint? base_char = first_char(request.cluster);
	if (catch base_char) return epaint::NO_FONT~;
	if (!self.fonts) return epaint::NO_FONT~;

	// Blocks if the background thread is not done enumerating the system fonts yet:
	SystemFonts* fonts = self.fonts.lock_ready();
	defer self.fonts.mutex.unlock();

	GenericFamily generic = request.family.kind == MONOSPACE ? GenericFamily.MONOSPACE : GenericFamily.SANS_SERIF;
	Language* locale = self.has_locale ? &self.locale : null;

	uint? font;
	if (try script = script_of(base_char))
	{
		font = find_font_for_script(fonts, generic, script, locale, base_char);
	}
	else
	{
		// Punctuation, symbols, emoji, etc. belong to no script, so there is no fallback for them.
		// Try the generic families instead.
		List{String} families;
		families.init(tmem);
		foreach (g : (GenericFamily[]){ generic, SYSTEM_UI, EMOJI, MATH, SERIF, MONOSPACE }) generic_families(g, &families);
		font = fonts.find_font(families.array_view(), base_char);

		// Fullwidth forms (＂：｜) and CJK punctuation (、。「」) also belong to no script,
		// but only the CJK fonts have them. So try the Han fonts too:
		if (catch font) font = find_font_for_script(fonts, generic, HAN, locale, base_char);
	}
	// Where the OS's named fonts miss, the OS fallback would search all installed fonts:
	if (catch font) font = fonts.find_any_font(base_char);
	if (catch font) return epaint::NO_FONT~;

	FaceInfo* face = &fonts.faces[(sz)font];
	Blob blob = fonts.source(font) ?? epaint::NO_FONT~!;
	String family_name = fonts.family_name(face.family);
	Allocator allocator = self.fonts.allocator;
	FontInsert insert = {
		.name = string::format(allocator, "system:%s:%d:%d", family_name, face.index_in_family, face.index),
		.data = font_data::from_blob(blob.clone(), face.index),
		.allocator = allocator,
	};
	insert.families.init(allocator);
	insert.families.push({ request.family.copy(allocator), LOWEST });
	return insert;
}

<* Constructors of `SystemFontProvider`. *>
module egui_system_font_provider::system_font_provider;
import egui_system_font_provider, std::thread, std::io;

<*
 Start enumerating the system fonts on a background thread. The fonts, and the `FontInsert`s made from them, are
 allocated with `allocator` (it must be thread-safe, like the heap); release with `SystemFontProvider.free`.

 Uses the system locale to pick between fonts (see `SystemFontProvider.with_locale`). Rust: `SystemFontProvider::new`.
*>
fn SystemFontProvider new(Allocator allocator = mem)
{
	FontsPromise* p = alloc::new(allocator, FontsPromise);
	p.allocator = allocator;
	p.mutex.init()!!;
	if (catch p.thread.create(&egui_system_font_provider::load_fonts_thread, p))
	{
		// No threads: enumerate right away.
		p.fonts = egui_system_font_provider::load_system_fonts(allocator);
		p.ready = true;
	}
	SystemFontProvider provider = { .fonts = p };
	@pool()
	{
		if (try locale = egui_system_font_provider::get_locale())
		{
			if (try language = language::parse_locale(locale))
			{
				provider.locale = language; // stored inline
				provider.has_locale = true;
			}
		}
	};
	return provider;
}

<* Same as `new` (Rust: `impl Default for SystemFontProvider`). *>
fn SystemFontProvider default_(Allocator allocator = mem) => new(allocator);

module egui_system_font_provider;
import epaint, std::collections::list;

<* The first character of a UTF-8 string, or NO_FONT for an empty or malformed one. *>
fn uint? first_char(String s) @private
{
	if (s.len == 0) return epaint::NO_FONT~;
	char c = s[0];
	if (c < 0x80) return c;
	usz n = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : c >= 0xC0 ? 2 : 0;
	if (n == 0 || s.len < n) return epaint::NO_FONT~;
	uint cp = c & (0x7F >> n);
	for (usz i = 1; i < n; i++)
	{
		if ((s[i] & 0xC0) != 0x80) return epaint::NO_FONT~;
		cp = cp << 6 | (s[i] & 0x3F);
	}
	return cp;
}

<*
 The first font of `generic` or the fallback fonts of `script` that can render `c`.

 The fallback for a script may be a single font for one locale,
 e.g. a Japanese font for Han, which lacks many Simplified Chinese characters.
 So if the font for `locale` can't render the char, try the other locales of the script.
 Rust: `find_font_for_script`.
 @return? NO_FAMILY
*>
fn uint? find_font_for_script(SystemFonts* fonts, GenericFamily generic, Script script, Language* locale, uint c) @private
{
	Language[] others = other_locales(script);
	for (sz i = -1; i < (sz)others.len; i++)
	{
		Language* l = i < 0 ? locale : &others[i];
		List{String} families;
		families.init(tmem);
		generic_families(generic, &families);
		families.push_all(fallback_families(script, fallback_key(script, l)));
		if (try font = fonts.find_font(families.array_view(), c)) return font;
	}
	return NO_FAMILY~;
}

<* The script Han (ideographs). *>
const Script HAN = (Script)0x48616E69; // "Hani"

<*
 The locales of the Han fonts, starting with Simplified Chinese (Rust: `HAN_LOCALES`).

 Simplified Chinese is `zh-SG` rather than `zh-CN`, because fontique treats `zh-CN`
 as the default Han locale. Its font is whatever the first locale-less Han lookup returned,
 which every `Query::set_fallbacks` does, so it is often the Japanese font.
*>
Language[4] han_locales @private;
<* Has `han_locales` been filled in. *>
bool han_locales_ready @private;

<* `han_locales`, parsed on first use. *>
fn Language[] get_han_locales() @private
{
	if (!han_locales_ready)
	{
		foreach (i, tag : (String[]){ "zh-SG", "zh-TW", "ja", "ko" }) han_locales[i] = language::parse(tag)!!;
		han_locales_ready = true;
	}
	return &han_locales;
}

<*
 The locale to look up a script's fallback for, avoiding fontique's default Han locale (see `han_locales`).
 Rust: `fallback_key` (which builds a `FallbackKey` of the script and this locale).
*>
fn Language* fallback_key(Script script, Language* locale) @private
{
	if (locale && script == HAN && is_simplified_chinese(locale)) return &get_han_locales()[0];
	return locale;
}

<*
 Is this a Simplified Chinese locale, like `zh`, `zh-CN` or `zh-Hans`?

 Mirrors how fontique picks between Simplified and Traditional Chinese. Rust: `is_simplified_chinese`.
*>
fn bool is_simplified_chinese(Language* locale) @private
{
	if (locale.language() != "zh") return false;
	if (try s = locale.script()) if (s == "Hant") return false;
	if (try r = locale.region())
	{
		if (r == "HK" || r == "TW" || r == "MO") return false;
	}
	return true;
}

<*
 Locales to try for a script when the fallback for the preferred locale lacks a char.

 Only Han needs this: its fonts are per locale, and each covers a different set of characters.
 Rust: `other_locales`.
*>
fn Language[] other_locales(Script script) @private => script == HAN ? get_han_locales() : (Language[]){};

<*
 The script of a character, or NO_SUBTAG for characters shared between scripts (punctuation, symbols, …).
 Rust: `script_of` (via the `unicode-script` crate; the table is in `script_table.c3`).
 @return? NO_SUBTAG
*>
fn Script? script_of(uint c) @private
{
	usz lo = 0;
	usz hi = SCRIPT_RANGES.len;
	while (lo < hi)
	{
		usz mid = (lo + hi) / 2;
		if (c < SCRIPT_RANGES[mid].first)
		{
			hi = mid;
		}
		else if (c > SCRIPT_RANGES[mid].last)
		{
			lo = mid + 1;
		}
		else
		{
			String code = SCRIPT_CODES[SCRIPT_RANGES[mid].script];
			if (code == "Zyyy" || code == "Zinh") return NO_SUBTAG~; // Common, Inherited
			return script::from_bytes(code);
		}
	}
	return NO_SUBTAG~; // Unknown
}

<*
 The Unicode name of a script, e.g. "Arabic" (from the `unicode-script` table).
 @return? NO_SUBTAG
*>
fn String? script_name(Script script) @private
{
	String code = script.to_string();
	foreach (i, c : SCRIPT_CODES) if (c == code) return SCRIPT_NAMES[i];
	return NO_SUBTAG~;
}
