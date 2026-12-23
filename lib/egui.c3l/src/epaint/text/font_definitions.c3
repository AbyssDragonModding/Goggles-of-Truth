<*
 epaint::text::font_definitions (Rust: `epaint/src/text/font_definitions.rs`): FontDefinitions, FontInsert,
 InsertFontFamily, FontPriority, plus the bundled default fonts.
*>
module epaint;
import emath, ecolor, std::collections::list, std::io;

// egui's bundled default fonts (crates/epaint_default_fonts), embedded in the binary.
// Licenses: fonts/UFL.txt (Ubuntu), fonts/Hack-Regular.txt (Hack), fonts/OFL.txt (Noto Emoji),
// fonts/emoji-icon-font-mit-license.txt (emoji-icon-font, also the source of egui-icons, see fonts/egui-icons.txt).
<* Ubuntu-Light, the default proportional font (Rust: `epaint_default_fonts::UBUNTU_LIGHT`). *>
const char[] FONT_UBUNTU_LIGHT = $embed("../../../fonts/Ubuntu-Light.ttf");
<* Hack, the default monospace font (Rust: `epaint_default_fonts::HACK_REGULAR`). *>
const char[] FONT_HACK = $embed("../../../fonts/Hack-Regular.ttf");
<* Noto Emoji, monochrome emoji (Rust: `epaint_default_fonts::NOTO_EMOJI_REGULAR`). *>
const char[] FONT_NOTO_EMOJI = $embed("../../../fonts/NotoEmoji-Regular.ttf");
<* emoji-icon-font, bigger emojis and more (Rust: `epaint_default_fonts::EMOJI_ICON`). *>
const char[] FONT_EMOJI_ICONS = $embed("../../../fonts/emoji-icon-font.ttf");
<* The icons of `egui::special_emojis` (Rust: `epaint_default_fonts::EGUI_ICONS`). *>
const char[] FONT_EGUI_ICONS = $embed("../../../fonts/egui-icons.ttf");

<* Whether an inserted font (or `GlyphRasterizer`) goes before or after the existing fonts of a family (Rust: `FontPriority`). *>
enum FontPriority : char
{
	<*
	 Prefer this font before all existing ones.

	 If a desired glyph exists in this font, it will be used.
	*>
	HIGHEST,
	<*
	 Use this font as a fallback, after all existing ones.

	 This font will only be used if the glyph is not found in any of the previously installed fonts.
	*>
	LOWEST,
}

<* Where in the fallback chain of a `FontFamily` a `FontInsert` goes (Rust: `InsertFontFamily`). *>
struct InsertFontFamily
{
	<* Font family (its name is borrowed). *>
	FontFamily family;
	<* Fallback or Primary font. *>
	FontPriority priority;
}

<*
 A font to add to `FontDefinitions`, and which families to add it to (Rust: `FontInsert`).
 Used by `Context.add_font`.
 Owns its name, a reference to its data, and its family list (with the family names), all allocated from
 `allocator`; release with `FontInsert.free`. Make one with `font_insert::new`.
*>
struct FontInsert
{
	<* Font name. *>
	String name;
	<* A `.ttf` or `.otf` file and a font face index. *>
	FontData data;
	<* Sets the font family and priority. *>
	List{InsertFontFamily} families;
	<*
	 Allocated `name`, `families` and the family names. A FontInsert built as a struct literal leaves it null,
	 which means the heap (`mem`), as `FontProvider` results used to require.
	*>
	Allocator allocator;
}

<* The allocator that owns this insert's memory (see `allocator`). *>
fn Allocator FontInsert.owner(&self) => self.allocator ?: mem;

<* Release the name, data reference and family list. *>
fn void FontInsert.free(&self)
{
	Allocator allocator = self.owner();
	self.name.free(allocator);
	self.data.free();
	foreach (&f : self.families) f.family.free(allocator);
	self.families.free();
}

<* Also add the font to `family` (copying its name) with `priority`. *>
fn void FontInsert.add_family(&self, FontFamily family, FontPriority priority)
{
	Allocator allocator = self.owner();
	if (!self.families.allocator) self.families.init(allocator);
	self.families.push({ family.copy(allocator), priority });
}

<* A deep copy, allocated from `allocator` (Rust: `Clone`). *>
fn FontInsert FontInsert.clone(&self, Allocator allocator = mem)
	=> font_insert::new(self.name, self.data.clone(), self.families.array_view(), allocator);

<* One entry of `FontDataMap`. *>
struct FontDataEntry
{
	<* The font name (owned). *>
	String name;
	<* The font. *>
	FontData data;
}

<*
 `FontDefinitions.font_data`: font name -> font data, sorted by name (Rust: `BTreeMap<String, Arc<FontData>>`).
 Allocates from the allocator given to `init`; a zero-initialized map uses the heap (`mem`).
*>
struct FontDataMap
{
	<* The entries in name order. *>
	List{FontDataEntry} entries;
	<* Owns `entries` and the names. *>
	Allocator allocator;
}

<* Prepare an empty map allocating from `allocator`. *>
fn void FontDataMap.init(&self, Allocator allocator = mem)
{
	self.allocator = allocator;
	self.entries.init(allocator);
}

<* Initialize a zero-valued map on first use (with the heap). *>
fn void FontDataMap.ensure_init(&self)
{
	if (!self.entries.allocator) self.init(self.allocator ?: mem);
}

<* Number of fonts. *>
fn sz FontDataMap.len(&self) => self.entries.len();

<* Index of the first entry not ordered before `name`: where `name` is, or would be inserted. *>
fn sz FontDataMap.lower_bound(&self, String name)
{
	sz lo = 0;
	sz hi = self.entries.len();
	while (lo < hi)
	{
		sz mid = (lo + hi) / 2;
		if (compare_str(self.entries[mid].name, name) < 0) { lo = mid + 1; } else { hi = mid; }
	}
	return lo;
}

<*
 Index of `name`.
 @return? NOT_FOUND
*>
fn sz? FontDataMap.find(&self, String name)
{
	sz i = self.lower_bound(name);
	if (i < self.entries.len() && self.entries[i].name == name) return i;
	return NOT_FOUND~;
}

<* Insert (copying `name`, taking over `data`'s reference), replacing and freeing any font with that name. *>
fn void FontDataMap.insert(&self, String name, FontData data)
{
	self.ensure_init();
	if (try i = self.find(name))
	{
		self.entries[i].data.free();
		self.entries[i].data = data;
		return;
	}
	self.entries.insert_at(self.lower_bound(name), { name.copy(self.allocator), data });
}

<*
 The font with this name.
 @return? NOT_FOUND
*>
fn FontData*? FontDataMap.get(&self, String name)
{
	return &self.entries[self.find(name)!].data;
}

<* Is there a font with this name? *>
fn bool FontDataMap.contains_key(&self, String name) => @ok(self.find(name));

<* Remove and free the font with this name. Returns true if it existed. *>
fn bool FontDataMap.remove(&self, String name)
{
	sz? i = self.find(name);
	if (catch i) return false;
	self.entries[i].name.free(self.allocator);
	self.entries[i].data.free();
	self.entries.remove_at(i);
	return true;
}

<* Free all entries. *>
fn void FontDataMap.free(&self)
{
	foreach (&e : self.entries)
	{
		e.name.free(self.allocator);
		e.data.free();
	}
	self.entries.free();
}

<* One entry of `FamiliesMap`. *>
struct FamilyEntry
{
	<* The family (owned copy of its name). *>
	FontFamily family;
	<* Font names (owned), keys into `FontDefinitions.font_data`, in priority order. *>
	List{String} fonts;
}

<*
 `FontDefinitions.families`: family -> font names, sorted by family (Rust: `BTreeMap<FontFamily, Vec<String>>`).
 Allocates from the allocator given to `init`; a zero-initialized map uses the heap (`mem`).
*>
struct FamiliesMap
{
	<* The entries in family order. *>
	List{FamilyEntry} entries;
	<* Owns `entries`, the font lists and all names. *>
	Allocator allocator;
}

<* Prepare an empty map allocating from `allocator`. *>
fn void FamiliesMap.init(&self, Allocator allocator = mem)
{
	self.allocator = allocator;
	self.entries.init(allocator);
}

<* Initialize a zero-valued map on first use (with the heap). *>
fn void FamiliesMap.ensure_init(&self)
{
	if (!self.entries.allocator) self.init(self.allocator ?: mem);
}

<* Number of families. *>
fn sz FamiliesMap.len(&self) => self.entries.len();

<* Index of the first entry not ordered before `family`: where `family` is, or would be inserted. *>
fn sz FamiliesMap.lower_bound(&self, FontFamily family)
{
	sz lo = 0;
	sz hi = self.entries.len();
	while (lo < hi)
	{
		sz mid = (lo + hi) / 2;
		if (self.entries[mid].family.cmp(family) < 0) { lo = mid + 1; } else { hi = mid; }
	}
	return lo;
}

<*
 Index of `family`.
 @return? NOT_FOUND
*>
fn sz? FamiliesMap.find(&self, FontFamily family)
{
	sz i = self.lower_bound(family);
	if (i < self.entries.len() && self.entries[i].family.cmp(family) == 0) return i;
	return NOT_FOUND~;
}

<*
 The font names of `family` (Rust: `families.get(&family)` / `get_mut`).
 @return? NOT_FOUND
*>
fn List{String}*? FamiliesMap.get(&self, FontFamily family)
{
	return &self.entries[self.find(family)!].fonts;
}

<* The font names of `family`, adding the family with no fonts if missing (Rust: `entry(family).or_default()`). *>
fn List{String}* FamiliesMap.get_or_insert(&self, FontFamily family)
{
	self.ensure_init();
	if (try i = self.find(family)) return &self.entries[i].fonts;
	sz pos = self.lower_bound(family);
	FamilyEntry e = { .family = family.copy(self.allocator) };
	e.fonts.init(self.allocator);
	self.entries.insert_at(pos, e);
	return &self.entries[pos].fonts;
}

<* Set the font names of `family` (copied), replacing any old list (Rust: `insert`). *>
fn void FamiliesMap.insert(&self, FontFamily family, String[] fonts)
{
	List{String}* list = self.get_or_insert(family);
	foreach (s : *list) s.free(self.allocator);
	list.clear();
	foreach (s : fonts) list.push(s.copy(self.allocator));
}

<* Insert a (copied) font name at `index` of the family's list, creating the family if needed. *>
fn void FamiliesMap.insert_font(&self, FontFamily family, sz index, String font)
{
	List{String}* list = self.get_or_insert(family);
	list.insert_at(index < list.len() ? index : list.len(), font.copy(self.allocator));
}

<* Append a (copied) font name to the family's list, creating the family if needed. *>
fn void FamiliesMap.push_font(&self, FontFamily family, String font)
{
	List{String}* list = self.get_or_insert(family);
	list.push(font.copy(self.allocator));
}

<* Is the family present? *>
fn bool FamiliesMap.contains_key(&self, FontFamily family) => @ok(self.find(family));

<* Remove a family. Returns true if it existed. *>
fn bool FamiliesMap.remove(&self, FontFamily family)
{
	sz? i = self.find(family);
	if (catch i) return false;
	FamilyEntry* e = &self.entries[i];
	foreach (s : e.fonts) s.free(self.allocator);
	e.fonts.free();
	e.family.free(self.allocator);
	self.entries.remove_at(i);
	return true;
}

<* Free all entries. *>
fn void FamiliesMap.free(&self)
{
	foreach (&e : self.entries)
	{
		foreach (s : e.fonts) s.free(self.allocator);
		e.fonts.free();
		e.family.free(self.allocator);
	}
	self.entries.free();
}

<*
 Describes a set of pre-configured fonts (Rust: `FontDefinitions`). These are the fonts epaint will use first,
 before falling back to any `FontProvider`.

 Installing your own font:
 ```
 FontDefinitions fonts = font_definitions::default_();
 fonts.font_data.insert("my_font", font_data::from_static(MY_TTF));
 fonts.families.insert_font(font_family::PROPORTIONAL, 0, "my_font"); // highest priority
 fonts.families.push_font(font_family::MONOSPACE, "my_font");        // last fallback
 ctx.set_fonts(fonts);
 ```
 Owns everything in it, allocated from the allocator given to `init` (or to the `font_definitions::` constructors;
 a zero-initialized one uses the heap); `Fonts` takes it over, otherwise release with `FontDefinitions.free`.
*>
struct FontDefinitions (FontProvider)
{
	<* List of font names and their definitions. *>
	FontDataMap font_data;
	<*
	 Which fonts (names) to use for each `FontFamily`: keys into `font_data`.
	 The first font is the primary, then come the fallbacks in order of priority.
	*>
	FamiliesMap families;
}

<* Prepare empty definitions allocating from `allocator`. *>
fn void FontDefinitions.init(&self, Allocator allocator = mem)
{
	self.font_data.init(allocator);
	self.families.init(allocator);
}

<* Release all fonts and families. *>
fn void FontDefinitions.free(&self)
{
	self.font_data.free();
	self.families.free();
}

<* A deep copy allocated from `allocator` (Rust: `Clone`). Font bytes are shared. *>
fn FontDefinitions FontDefinitions.clone(&self, Allocator allocator = mem)
{
	FontDefinitions out;
	out.init(allocator);
	foreach (&e : self.font_data.entries) out.font_data.insert(e.name, e.data.clone());
	foreach (&e : self.families.entries) out.families.insert(e.family, e.fonts.array_view());
	return out;
}

<* Equality (Rust: `==`). *>
fn bool FontDefinitions.eq(&self, FontDefinitions* o)
{
	if (self.font_data.len() != o.font_data.len() || self.families.len() != o.families.len()) return false;
	foreach (i, &e : self.font_data.entries)
	{
		FontDataEntry* f = &o.font_data.entries[i];
		if (e.name != f.name || !e.data.eq(&f.data)) return false;
	}
	foreach (i, &e : self.families.entries)
	{
		FamilyEntry* f = &o.families.entries[i];
		if (!e.family.eq(f.family) || e.fonts.len() != f.fonts.len()) return false;
		foreach (j, s : e.fonts) if (s != f.fonts[j]) return false;
	}
	return true;
}

<*
 The configured fonts are the head of every family's fallback chain (Rust: `impl FontProvider for FontDefinitions`):
 for each family they are handed out in the order they are listed, so the same text looks the same on every machine.

 `FontDefinitions` never discovers anything on demand, and is always the first `FontProvider` asked.

 Panics (like Rust) if a family names a font that is not in `font_data`. Logs and returns nothing for unknown families.
 The inserts are allocated from the definitions' own allocator.
*>
fn void FontDefinitions.fonts_for_family(&self, FontFamily family, List{FontInsert}* out) @dynamic
{
	List{String}*? names = self.families.get(family);
	if (catch names)
	{
		io::eprintfn("epaint: FontFamily::%s is not bound to any fonts", family);
		return;
	}
	foreach (name : *names)
	{
		FontData*? data = self.font_data.get(name);
		if (catch data) abort("No font data found for \"%s\"", name);
		out.push(font_insert::new(name, data.clone(), {}, self.font_data.allocator ?: mem));
	}
}

<* Compare two strings byte-wise (like Rust's `str` Ord). *>
fn int compare_str(String a, String b) @private
{
	sz n = a.len < b.len ? a.len : b.len;
	for (sz i = 0; i < n; i++) if (a[i] != b[i]) return (int)a[i] - (int)b[i];
	return a.len < b.len ? -1 : a.len > b.len ? 1 : 0;
}

<* Constructors of `FontInsert` (Rust: `FontInsert::...`). *>
module epaint::font_insert;
import epaint;

<*
 Rust: `FontInsert::new`. Copies `name` and `families` (family names too) into `allocator`, takes over `data`'s
 reference.
*>
fn FontInsert new(String name, FontData data, InsertFontFamily[] families, Allocator allocator = mem)
{
	FontInsert out = { .name = name.copy(allocator), .data = data, .allocator = allocator };
	out.families.init(allocator);
	foreach (f : families) out.families.push({ f.family.copy(allocator), f.priority });
	return out;
}

<* Constructors of `FontDefinitions` (Rust: `FontDefinitions::...`). *>
module epaint::font_definitions;
import epaint, std::io;

<* No fonts: empty PROPORTIONAL and MONOSPACE families, allocated from `allocator` (Rust: `FontDefinitions::empty`). *>
fn FontDefinitions empty(Allocator allocator = mem)
{
	FontDefinitions defs;
	defs.init(allocator);
	defs.families.insert(font_family::MONOSPACE, {});
	defs.families.insert(font_family::PROPORTIONAL, {});
	return defs;
}

<* The builtin font names. *>
const String[*] BUILTIN_FONT_NAMES @private = { "Ubuntu-Light", "egui-icons", "NotoEmoji-Regular", "emoji-icon-font", "Hack" };
<* List of all the builtin font names used by epaint (Rust: `FontDefinitions::builtin_font_names`). *>
fn String[] builtin_font_names() => &BUILTIN_FONT_NAMES;

<*
 egui's default fonts, exactly as in Rust epaint with the `default_fonts` and `monochrome_emoji_fonts` features:
 Ubuntu-Light (proportional) and Hack (monospace), with egui-icons, Noto Emoji and the emoji icon font as
 fallbacks. Rust: `FontDefinitions::default` (`default` is a keyword in C3). The font bytes are embedded;
 the definitions are allocated from `allocator`.
*>
fn FontDefinitions default_(Allocator allocator = mem)
{
	FontDefinitions defs;
	defs.init(allocator);
	defs.font_data.insert("Hack", font_data::from_static(epaint::FONT_HACK, allocator));
	defs.font_data.insert("Ubuntu-Light", font_data::from_static(epaint::FONT_UBUNTU_LIGHT, allocator));
	FontData icons = font_data::from_static(epaint::FONT_EGUI_ICONS, allocator);
	icons.tweak.scale = 0.90f; // Make smaller
	defs.font_data.insert("egui-icons", icons);
	FontData noto = font_data::from_static(epaint::FONT_NOTO_EMOJI, allocator);
	noto.tweak.scale = 0.81f; // Make smaller
	defs.font_data.insert("NotoEmoji-Regular", noto);
	FontData emoji = font_data::from_static(epaint::FONT_EMOJI_ICONS, allocator);
	emoji.tweak.scale = 0.90f; // Make smaller
	defs.font_data.insert("emoji-icon-font", emoji);
	// Last resort, after the fonts that cover the text of a script:
	String[] fallback = { "egui-icons", "NotoEmoji-Regular", "emoji-icon-font" };
	defs.families.insert(font_family::MONOSPACE, { "Hack", "Ubuntu-Light" }); // Ubuntu-Light: fallback for √ etc
	defs.families.insert(font_family::PROPORTIONAL, { "Ubuntu-Light" });
	foreach (f : fallback)
	{
		defs.families.push_font(font_family::MONOSPACE, f);
		defs.families.push_font(font_family::PROPORTIONAL, f);
	}
	return defs;
}

<*
 C3 extra (not in Rust): fonts from the operating system instead of the bundled ones (smaller binaries):
 Segoe UI / Consolas on Windows, DejaVu on Linux, Arial / Courier New on macOS, plus the bundled egui-icons.
 The definitions and the loaded font files are allocated from `allocator`.

 @return? epaint::FONT_NOT_FOUND
*>
fn FontDefinitions? system(Allocator allocator = mem)
{
	FontDefinitions defs = empty(allocator);
	bool prop = add_first_file(&defs, "proportional", {
		"C:/Windows/Fonts/segoeui.ttf",
		"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
		"/usr/share/fonts/TTF/DejaVuSans.ttf",
		"/usr/share/fonts/dejavu/DejaVuSans.ttf",
		"/System/Library/Fonts/Supplemental/Arial.ttf",
	});
	bool mono = add_first_file(&defs, "monospace", {
		"C:/Windows/Fonts/consola.ttf",
		"/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
		"/usr/share/fonts/TTF/DejaVuSansMono.ttf",
		"/usr/share/fonts/dejavu/DejaVuSansMono.ttf",
		"/System/Library/Fonts/Supplemental/Courier New.ttf",
	});
	bool symbols = add_first_file(&defs, "symbols", {
		"C:/Windows/Fonts/seguisym.ttf",
		"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
	});
	if (!prop && !mono)
	{
		defs.free();
		return epaint::FONT_NOT_FOUND~;
	}
	if (prop) defs.families.push_font(font_family::PROPORTIONAL, "proportional");
	if (mono) defs.families.push_font(font_family::MONOSPACE, "monospace");
	if (prop) defs.families.push_font(font_family::MONOSPACE, "proportional");
	if (mono) defs.families.push_font(font_family::PROPORTIONAL, "monospace");
	if (symbols)
	{
		defs.families.push_font(font_family::PROPORTIONAL, "symbols");
		defs.families.push_font(font_family::MONOSPACE, "symbols");
	}
	FontData icons = font_data::from_static(epaint::FONT_EGUI_ICONS, allocator);
	icons.tweak.scale = 0.90f;
	defs.font_data.insert("egui-icons", icons);
	defs.families.push_font(font_family::PROPORTIONAL, "egui-icons");
	defs.families.push_font(font_family::MONOSPACE, "egui-icons");
	return defs;
}

<* Load the first existing file of `paths` as font `name`, with the allocator of `defs`. *>
fn bool add_first_file(FontDefinitions* defs, String name, String[] paths) @private
{
	Allocator allocator = defs.font_data.allocator ?: mem;
	foreach (path : paths)
	{
		char[]? bytes = file::load(allocator, path);
		if (try bytes)
		{
			defs.font_data.insert(name, font_data::from_owned(bytes, allocator));
			return true;
		}
	}
	return false;
}
