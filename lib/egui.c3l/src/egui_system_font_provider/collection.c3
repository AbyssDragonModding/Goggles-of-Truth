<*
 The installed system fonts: the part of `fontique` (`Collection`, `SourceCache`, the per-OS fallback lookups)
 that Rust's `egui_system_font_provider` uses, in pure C3.

 Rust's fontique asks the operating system for its font fallback (DirectWrite, CoreText, fontconfig). This port has
 no such bindings; it instead
 * enumerates the font files in the system font folders (Windows: `%WINDIR%\Fonts` and the per-user
   `%LOCALAPPDATA%\Microsoft\Windows\Fonts`; Linux and BSD: the `<dir>`s of `/etc/fonts/fonts.conf` and its
   includes, else the fontconfig defaults; macOS: `/System/Library/Fonts`, `/Library/Fonts`, `~/Library/Fonts`),
   reading only each face's table directory, `name` and `OS/2` table;
 * resolves generic families and script fallbacks with per-OS tables of family names that mirror what those systems
   pick (e.g. Yu Gothic for Japanese on Windows, Hiragino on macOS, Noto on Linux), plus "Noto Sans <Script>";
 * and, where those miss, searches every installed family for the character, as the OS fallback would.
 Only TrueType-outline (`glyf`) faces are listed, since those are what epaint can render. Fonts are read into
 memory when first used (Rust memory-maps them).
*>
module egui_system_font_provider;
import epaint, epaint::ttf, std::io, std::io::file, std::io::path, std::collections::list, std::os::env;

<* A font file could not be read or is not a TrueType font. *>
excuse UNREADABLE_FONT;
<* `SystemFonts.find_family`: no installed family has that name. *>
excuse NO_FAMILY;

<* One face (font) of an installed font file (Rust: fontique's `FontInfo`). *>
struct FaceInfo
{
	String path; // the font file (owned)
	uint index; // face index in the file (for .ttc collections)
	uint family; // index into `SystemFonts.families`
	uint index_in_family; // position in its family, best match for regular text first (Rust: `FamilyId` pair's `.1`)
	ushort weight; // OS/2 usWeightClass (400 = regular)
	bool italic; // OS/2 fsSelection italic bit
	usz cmap_offset; // file offset of the `cmap` table, 0 if none
	usz cmap_length;
	char[] cmap; // a zero byte and then the cmap table, read on first use (owned)
	bool cmap_loaded;
}

<* A font family: all faces sharing a (typographic) family name (Rust: fontique's `FamilyInfo`). *>
struct FamilyInfo
{
	String name; // owned
	List{uint} faces; // indices into `SystemFonts.faces`, best match for regular text first
}

<* A font file read into memory, shared by all `FontInsert`s made from it (Rust: fontique's `SourceCache`). *>
struct CachedSource
{
	String path; // borrowed from a FaceInfo
	Blob blob;
}

<* The enumerated system fonts (Rust: the private `SystemFonts`, a fontique `Collection` and `SourceCache`). *>
struct SystemFonts
{
	List{FaceInfo} faces;
	List{FamilyInfo} families;
	List{CachedSource} source_cache;
	<* What everything above is allocated with (see `load_system_fonts`). *>
	Allocator allocator;
}

<* Release everything. *>
fn void SystemFonts.free(&self)
{
	Allocator allocator = self.allocator;
	foreach (&f : self.faces)
	{
		f.path.free(allocator);
		if (f.cmap.ptr) alloc::free(allocator, f.cmap.ptr);
	}
	foreach (&f : self.families)
	{
		f.name.free(allocator);
		f.faces.free();
	}
	foreach (&s : self.source_cache) s.blob.free();
	self.faces.free();
	self.families.free();
	self.source_cache.free();
}

<* The name of a family (Rust: `Collection::family_name`). *>
fn String SystemFonts.family_name(&self, uint family) => self.families[(sz)family].name;

<*
 The family with this name, ignoring letter case.
 @return? NO_FAMILY
*>
fn uint? SystemFonts.find_family(&self, String name)
{
	foreach (i, &f : self.families)
	{
		if (f.name.len != name.len) continue;
		bool same = true;
		foreach (j, c : name)
		{
			if (c.to_lower() != f.name[j].to_lower()) { same = false; break; }
		}
		if (same) return (uint)i;
	}
	return NO_FAMILY~;
}

<* Does the face's character map have `c` (reading its `cmap` on first use)? *>
fn bool SystemFonts.cmap_has(&self, uint face, uint c)
{
	FaceInfo* f = &self.faces[(sz)face];
	if (!f.cmap_loaded)
	{
		f.cmap_loaded = true;
		if (f.cmap_offset != 0 && f.cmap_length > 4)
		{
			char[] buf = alloc::new_array(self.allocator, char, (sz)f.cmap_length + 1);
			if (catch read_at(f.path, f.cmap_offset, buf[1..]))
			{
				alloc::free(self.allocator, buf.ptr);
			}
			else
			{
				f.cmap = buf;
			}
		}
	}
	if (!f.cmap.len) return false;
	// Only the cmap of the face is loaded: allow any glyph id (`can_render` checks it against the whole font).
	ttf::FontFile file = { .data = f.cmap, .cmap = { 1, f.cmap.len - 1 }, .num_glyphs = 0xFFFF_FFFF };
	if (catch file.select_cmap()) return false;
	return file.glyph_index(c) != 0;
}

<*
 The bytes of a face's file, read on first use and then shared (Rust: `SourceCache::get`).
 @return? UNREADABLE_FONT
*>
fn Blob? SystemFonts.source(&self, uint face)
{
	String p = self.faces[(sz)face].path;
	foreach (&s : self.source_cache) if (s.path == p) return s.blob;
	char[]? bytes = file::load(self.allocator, p);
	if (catch bytes) return UNREADABLE_FONT~;
	self.source_cache.push({ p, blob::from_owned(bytes, self.allocator) });
	return self.source_cache[^1].blob;
}

<*
 Does the face have a glyph for `c` that epaint can render (Rust: `can_render`)?
 That is a TrueType outline: epaint draws neither CFF outlines nor bitmap (`sbix`, `CBDT`) or `COLR` glyphs.
*>
fn bool SystemFonts.can_render(&self, uint face, uint c)
{
	if (!self.cmap_has(face, c)) return false;
	Blob? blob = self.source(face);
	if (catch blob) return false;
	ttf::FontFile? file = ttf::parse(blob.bytes(), self.faces[(sz)face].index);
	if (catch file) return false;
	uint glyph = file.glyph_index(c);
	if (glyph == 0) return false; // .notdef
	return @ok(file.glyph_range(glyph));
}

<*
 The first of `family_names` that is installed and whose best face can render `c` (Rust: `find_font` over a
 fontique `Query`, which also yields one font per family).
 @return? NO_FAMILY
*>
fn uint? SystemFonts.find_font(&self, String[] family_names, uint c)
{
	foreach (name : family_names)
	{
		uint? family = self.find_family(name);
		if (catch family) continue;
		if (self.families[(sz)family].faces.len() == 0) continue;
		uint face = self.families[(sz)family].faces[0];
		if (self.can_render(face, c)) return face;
	}
	return NO_FAMILY~;
}

<*
 Any installed family whose best face can render `c`, smallest file first (the part of the OS's own fallback that
 the tables of family names don't cover).
 @return? NO_FAMILY
*>
fn uint? SystemFonts.find_any_font(&self, uint c)
{
	foreach (&family : self.families)
	{
		if (family.faces.len() == 0) continue;
		uint face = family.faces[0];
		if (self.can_render(face, c)) return face;
	}
	return NO_FAMILY~;
}

// ---------------------------------------------------------------------------------------------------------------------
// Reading font files

<*
 Read `buf.len` bytes at `offset` of the file at `path`.
 @return? UNREADABLE_FONT
*>
fn void? read_at(String path, usz offset, char[] buf) @private
{
	File? f = file::open(path, "rb");
	if (catch f) return UNREADABLE_FONT~;
	defer (void)f.close();
	read_from(&f, offset, buf)!;
}

<*
 Read `buf.len` bytes at `offset` of an open file.
 @return? UNREADABLE_FONT
*>
fn void? read_from(File* f, usz offset, char[] buf) @private
{
	if (catch f.seek((long)offset)) return UNREADABLE_FONT~;
	usz done = 0;
	while (done < buf.len)
	{
		sz? n = f.read(buf[done..]);
		if (catch n) return UNREADABLE_FONT~;
		if (n == 0) return UNREADABLE_FONT~;
		done += (usz)n;
	}
}

<* Big-endian u16 at `off`. *>
fn uint be16(char[] d, usz off) @private @inline => (uint)d[off] << 8 | d[off + 1];
<* Big-endian u32 at `off`. *>
fn uint be32(char[] d, usz off) @private @inline => (uint)d[off] << 24 | (uint)d[off + 1] << 16 | (uint)d[off + 2] << 8 | d[off + 3];

<*
 The family name of a face from its `name` table bytes: the typographic family (16), else the family (1),
 allocated with `allocator`.
*>
fn String? family_name_from(Allocator allocator, char[] name_table) @private
{
	char[] buf = mem::talloc_array(char, name_table.len + 1);
	buf[1..] = name_table[..];
	ttf::FontFile file = { .data = buf, .name = { 1, name_table.len } };
	if (try s = file.localized_name(allocator, 16))
	{
		if (s.len) return s;
		s.free(allocator);
	}
	return file.localized_name(allocator, 1);
}

<* Add the TrueType faces of one font file to `fonts`. Files that can't be read are skipped. *>
fn void SystemFonts.add_file(&self, String file_path) @private => @pool()
{
	File? f = file::open(file_path, "rb");
	if (catch f) return;
	defer (void)f.close();
	char[12] head;
	if (catch read_from(&f, 0, &head)) return;
	uint[] bases = { 0 };
	if (be32(&head, 0) == ttf::TAG_TTCF)
	{
		uint count = be32(&head, 8);
		if (count == 0 || count > 256) return;
		char[] offsets = mem::talloc_array(char, (sz)(4 * count));
		if (catch read_from(&f, 12, offsets)) return;
		bases = mem::talloc_array(uint, (sz)count);
		for (uint i = 0; i < count; i++) bases[i] = be32(offsets, 4 * (usz)i);
	}
	foreach (index, base : bases)
	{
		char[12] sfnt;
		if (catch read_from(&f, base, &sfnt)) continue;
		uint version = be32(&sfnt, 0);
		if (version != ttf::SFNT_VERSION_1 && version != ttf::TAG_TRUE) continue; // CFF ('OTTO') can't be drawn
		uint num_tables = be16(&sfnt, 4);
		char[] dir = mem::talloc_array(char, (sz)(16 * num_tables));
		if (catch read_from(&f, (usz)base + 12, dir)) continue;
		usz[2] name_t;
		usz[2] cmap_t;
		usz[2] os2_t;
		bool glyf = false;
		for (uint t = 0; t < num_tables; t++)
		{
			usz rec = 16 * (usz)t;
			usz[2] entry = { be32(dir, rec + 8), be32(dir, rec + 12) };
			switch (be32(dir, rec))
			{
				case ttf::TAG_NAME: name_t = entry;
				case ttf::TAG_CMAP: cmap_t = entry;
				case 0x4F532F32: os2_t = entry; // 'OS/2'
				case ttf::TAG_GLYF: glyf = true;
				default: break;
			}
		}
		if (!glyf || name_t[1] == 0 || name_t[1] > 1 << 20 || cmap_t[1] == 0) continue;
		char[] name_bytes = mem::talloc_array(char, (sz)name_t[1]);
		if (catch read_from(&f, name_t[0], name_bytes)) continue;
		String? family_name = family_name_from(self.allocator, name_bytes);
		if (catch family_name) continue;
		FaceInfo face = { .index = (uint)index, .weight = 400, .cmap_offset = cmap_t[0], .cmap_length = cmap_t[1] };
		if (os2_t[1] >= 64)
		{
			char[64] os2;
			if (try read_from(&f, os2_t[0], &os2))
			{
				face.weight = (ushort)be16(&os2, 4);
				face.italic = (be16(&os2, 62) & 1) != 0;
			}
		}
		uint family;
		if (try found = self.find_family(family_name))
		{
			family = found;
			family_name.free(self.allocator);
		}
		else
		{
			self.families.push({ .name = family_name });
			self.families[^1].faces.init(self.allocator);
			family = (uint)self.families.len() - 1;
		}
		face.family = family;
		face.path = file_path.copy(self.allocator);
		self.faces.push(face);
		self.families[(sz)family].faces.push((uint)self.faces.len() - 1);
	}
}

<* How far a face is from regular, upright text: lower is a better default. *>
fn int FaceInfo.distance_from_regular(&self) @private
	=> (self.italic ? 10000 : 0) + (self.weight > 400 ? self.weight - 400 : 400 - self.weight);

<* Sort the faces of each family, best default first, and number them. *>
fn void SystemFonts.sort_families(&self) @private
{
	foreach (&family : self.families)
	{
		uint[] faces = family.faces.array_view();
		for (usz i = 1; i < faces.len; i++)
		{
			uint face = faces[i];
			int key = self.faces[(sz)face].distance_from_regular();
			usz j = i;
			while (j > 0 && self.faces[(sz)faces[j - 1]].distance_from_regular() > key)
			{
				faces[j] = faces[j - 1];
				j--;
			}
			faces[j] = face;
		}
		foreach (i, face : faces) self.faces[(sz)face].index_in_family = (uint)i;
	}
}

<* Is this the file name of a font file (`.ttf`, `.ttc`, `.otf`, `.otc`)? *>
fn bool is_font_file(String name) @private
{
	if (name.len < 4) return false;
	String ext = name[^4..].to_lower_tcopy();
	return ext == ".ttf" || ext == ".ttc" || ext == ".otf" || ext == ".otc";
}

<* Add all font files under `dir`, recursively. *>
fn void SystemFonts.add_dir(&self, String dir) @private => @pool()
{
	path::Path? p = path::tnew(dir);
	if (catch p) return;
	if (!path::is_dir(p)) return;
	PathList? entries = path::ls(tmem, p, no_dirs: true, recursive: true, relative: false);
	if (catch entries) return;
	foreach (entry : entries)
	{
		String s = (String)entry;
		if (is_font_file(s)) self.add_file(s);
	}
}

<*
 Enumerate the installed fonts into memory from `allocator`; release with `free`
 (Rust: `load_system_fonts`, i.e. `Collection::new` with `system_fonts: true`).
*>
fn SystemFonts load_system_fonts(Allocator allocator = mem)
{
	SystemFonts fonts = { .allocator = allocator };
	fonts.faces.init(allocator);
	fonts.families.init(allocator);
	fonts.source_cache.init(allocator);
	@pool()
	{
		foreach (dir : font_dirs()) fonts.add_dir(dir);
	};
	fonts.sort_families();
	return fonts;
}

// ---------------------------------------------------------------------------------------------------------------------
// Where the fonts are

<* The system font folders of this OS, in the temp allocator. *>
fn String[] font_dirs() @private
{
	List{String} dirs;
	dirs.init(tmem);
	$switch:
		$case env::WIN32:
			String windir = env::tget_var("WINDIR") ?? env::tget_var("SystemRoot") ?? "C:\\Windows";
			dirs.push(string::tformat("%s\\Fonts", windir));
			if (try local = env::tget_var("LOCALAPPDATA")) dirs.push(string::tformat("%s\\Microsoft\\Windows\\Fonts", local));
		$case env::DARWIN:
			dirs.push("/System/Library/Fonts");
			dirs.push("/Library/Fonts");
			if (try home = env::tget_var("HOME")) dirs.push(string::tformat("%s/Library/Fonts", home));
		$default:
			fontconfig_dirs("/etc/fonts/fonts.conf", &dirs, 0);
			if (dirs.len() == 0)
			{
				dirs.push("/usr/share/fonts");
				dirs.push("/usr/local/share/fonts");
				if (try home = env::tget_var("HOME"))
				{
					dirs.push(string::tformat("%s/.local/share/fonts", home));
					dirs.push(string::tformat("%s/.fonts", home));
				}
			}
	$endswitch
	return dirs.array_view();
}

<* The text between `<tag ...>` and `</tag>` starting at `start`, with the attributes in `attrs`. *>
struct XmlElement @private
{
	String attrs;
	String text;
	usz end;
}

<* The next `<tag>` element in `xml` from `from`, or NO_FAMILY when there is none. *>
fn XmlElement? next_element(String xml, String tag, usz from) @private
{
	String open = string::tformat("<%s", tag);
	String close = string::tformat("</%s>", tag);
	while (from < xml.len)
	{
		sz? at = xml[from..].index_of(open);
		if (catch at) return NO_FAMILY~;
		usz s = from + (usz)at + open.len;
		from = s;
		if (s >= xml.len || (xml[s] != '>' && xml[s] != ' ' && xml[s] != '\t' && xml[s] != '\n')) continue;
		sz? gt = xml[s..].index_of_char('>');
		if (catch gt) return NO_FAMILY~;
		String attrs = xml[s:(usz)gt];
		usz body = s + (usz)gt + 1;
		if (attrs.len && attrs[^1] == '/') return { attrs, "", body }; // <tag/>
		sz? end = xml[body..].index_of(close);
		if (catch end) return NO_FAMILY~;
		return { attrs, xml[body:(usz)end].trim(), body + (usz)end + close.len };
	}
	return NO_FAMILY~;
}

<* Resolve a fontconfig path: `~/` is the home folder, `prefix="xdg"` is under `$XDG_DATA_HOME`, relative paths are relative to the config file's folder. *>
fn String? fontconfig_path(String text, String attrs, String config_file, bool is_dir) @private
{
	if (text.len == 0) return NO_FAMILY~;
	if (attrs.contains("prefix=\"xdg\""))
	{
		String xdg = env::tget_var("XDG_DATA_HOME") ?? string::tformat("%s/.local/share", env::tget_var("HOME") ?? "");
		if (!is_dir) xdg = env::tget_var("XDG_CONFIG_HOME") ?? string::tformat("%s/.config", env::tget_var("HOME") ?? "");
		return string::tformat("%s/%s", xdg, text);
	}
	if (text.starts_with("~/") || text == "~") return string::tformat("%s%s", env::tget_var("HOME") ?? "", text[1..]);
	if (text[0] == '/') return text;
	sz? slash = config_file.rindex_of_char('/');
	if (catch slash) return text;
	return string::tformat("%s/%s", config_file[:slash], text);
}

<*
 The font folders of a fontconfig configuration: its `<dir>`s, and those of the files and folders it `<include>`s
 (Rust leaves this to libfontconfig).
*>
fn void fontconfig_dirs(String config_file, List{String}* dirs, int depth) @private
{
	if (depth > 8) return;
	if (file::is_dir(config_file))
	{
		path::Path? p = path::tnew(config_file);
		if (catch p) return;
		PathList? entries = path::ls(tmem, p, no_dirs: true, relative: false);
		if (catch entries) return;
		// fontconfig reads the files of an included folder in name order.
		String[] names = mem::talloc_array(String, entries.len());
		foreach (i, e : entries) names[i] = (String)e;
		for (usz i = 1; i < names.len; i++)
		{
			String v = names[i];
			usz j = i;
			while (j > 0 && names[j - 1].compare_to(v) > 0) { names[j] = names[j - 1]; j--; }
			names[j] = v;
		}
		foreach (n : names) if (n.ends_with(".conf")) fontconfig_dirs(n, dirs, depth + 1);
		return;
	}
	char[]? data = file::load(tmem, config_file);
	if (catch data) return;
	String xml = (String)data;
	usz at = 0;
	while (try el = next_element(xml, "dir", at))
	{
		at = el.end;
		if (try dir = fontconfig_path(el.text, el.attrs, config_file, true))
		{
			bool seen = false;
			foreach (d : *dirs) if (d == dir) seen = true;
			if (!seen) dirs.push(dir);
		}
	}
	at = 0;
	while (try el = next_element(xml, "include", at))
	{
		at = el.end;
		if (try inc = fontconfig_path(el.text, el.attrs, config_file, false)) fontconfig_dirs(inc, dirs, depth + 1);
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// What the OS picks: generic families and script fallbacks

<* Append the family names an OS uses for a generic family, best first, (Rust: fontique's per-backend generic families). *>
fn void generic_families(GenericFamily generic, List{String}* out) @private
{
	$switch:
		$case env::WIN32:
			switch (generic)
			{
				case SERIF: case UI_SERIF: out.push_all((String[]){ "Times New Roman", "Cambria", "Georgia" }); return;
				case MONOSPACE: case UI_MONOSPACE: out.push_all((String[]){ "Consolas", "Cascadia Mono", "Courier New", "Lucida Console" }); return;
				case CURSIVE: out.push_all((String[]){ "Comic Sans MS", "Segoe Script" }); return;
				case FANTASY: out.push_all((String[]){ "Impact", "Gabriola" }); return;
				case EMOJI: out.push_all((String[]){ "Segoe UI Emoji", "Segoe UI Symbol" }); return;
				case MATH: out.push_all((String[]){ "Cambria Math", "Segoe UI Symbol" }); return;
				case FANG_SONG: out.push_all((String[]){ "FangSong" }); return;
				case SANS_SERIF: out.push_all((String[]){ "Arial", "Segoe UI", "Tahoma" }); return;
				default: out.push_all((String[]){ "Segoe UI", "Arial", "Tahoma" }); return;
			}
		$case env::DARWIN:
			switch (generic)
			{
				case SERIF: case UI_SERIF: out.push_all((String[]){ "Times", "Times New Roman", "New York" }); return;
				case MONOSPACE: case UI_MONOSPACE: out.push_all((String[]){ "Menlo", "Monaco", "SF Mono", "Courier New" }); return;
				case CURSIVE: out.push_all((String[]){ "Apple Chancery", "Snell Roundhand" }); return;
				case FANTASY: out.push_all((String[]){ "Papyrus", "Chalkduster" }); return;
				case EMOJI: out.push_all((String[]){ "Apple Color Emoji", "Apple Symbols" }); return;
				case MATH: out.push_all((String[]){ "STIX Two Math", "Apple Symbols" }); return;
				case FANG_SONG: out.push_all((String[]){ "STFangsong" }); return;
				case UI_ROUNDED: out.push_all((String[]){ "SF Pro Rounded", "Arial Rounded MT Bold" }); return;
				case SANS_SERIF: out.push_all((String[]){ "Helvetica", "Helvetica Neue", "Arial" }); return;
				default: out.push_all((String[]){ "SF Pro", "System Font", ".AppleSystemUIFont", "Helvetica Neue", "Helvetica", "Lucida Grande" }); return;
			}
		$default:
			switch (generic)
			{
				case SERIF: case UI_SERIF: out.push_all((String[]){ "DejaVu Serif", "Noto Serif", "Liberation Serif", "FreeSerif", "Times New Roman" }); return;
				case MONOSPACE: case UI_MONOSPACE: out.push_all((String[]){ "DejaVu Sans Mono", "Noto Sans Mono", "Liberation Mono", "Ubuntu Mono", "Ubuntu Sans Mono", "FreeMono", "Courier New" }); return;
				case CURSIVE: out.push_all((String[]){ "Comic Neue", "URW Chancery L" }); return;
				case FANTASY: out.push_all((String[]){ "Impact" }); return;
				case EMOJI: out.push_all((String[]){ "Noto Emoji", "Symbola", "Noto Color Emoji", "Twemoji", "DejaVu Sans" }); return;
				case MATH: out.push_all((String[]){ "DejaVu Math TeX Gyre", "Noto Sans Math", "STIX Two Math", "Latin Modern Math", "DejaVu Sans" }); return;
				case FANG_SONG: out.push_all((String[]){ "AR PL UKai CN" }); return;
				default: out.push_all((String[]){ "DejaVu Sans", "Noto Sans", "Ubuntu", "Ubuntu Sans", "Cantarell", "Liberation Sans", "FreeSans", "Arial" }); return;
			}
	$endswitch
}

<* How a Han locale picks between CJK fonts. *>
enum HanFlavor : char @private
{
	SIMPLIFIED, // zh-Hans, zh-CN, zh-SG, and the default
	TRADITIONAL, // zh-Hant, zh-TW, zh-HK, zh-MO
	JAPANESE,
	KOREAN,
}

<* Which CJK fonts a locale wants for Han (no locale, or a non-CJK one: Simplified Chinese, fontique's default). *>
fn HanFlavor han_flavor(Language* locale) @private
{
	if (!locale) return SIMPLIFIED;
	switch (locale.language())
	{
		case "ja": return JAPANESE;
		case "ko": return KOREAN;
		case "zh": return is_simplified_chinese(locale) ? SIMPLIFIED : TRADITIONAL;
		default: return SIMPLIFIED;
	}
}

<* Append the CJK fonts of an OS for a Han flavor, best first. *>
fn void cjk_families(HanFlavor flavor, List{String}* out) @private
{
	$switch:
		$case env::WIN32:
			switch (flavor)
			{
				case SIMPLIFIED: out.push_all((String[]){ "Microsoft YaHei", "Microsoft YaHei UI", "DengXian", "SimSun", "NSimSun", "SimHei" }); return;
				case TRADITIONAL: out.push_all((String[]){ "Microsoft JhengHei", "Microsoft JhengHei UI", "PMingLiU", "MingLiU", "DFKai-SB" }); return;
				case JAPANESE: out.push_all((String[]){ "Yu Gothic", "Yu Gothic UI", "Meiryo", "Meiryo UI", "MS Gothic", "MS UI Gothic", "MS PGothic" }); return;
				case KOREAN: out.push_all((String[]){ "Malgun Gothic", "Gulim", "Dotum", "Batang" }); return;
			}
		$case env::DARWIN:
			switch (flavor)
			{
				case SIMPLIFIED: out.push_all((String[]){ "PingFang SC", "Hiragino Sans GB", "STHeiti", "Heiti SC", "Songti SC" }); return;
				case TRADITIONAL: out.push_all((String[]){ "PingFang TC", "PingFang HK", "Heiti TC", "Songti TC", "LiHei Pro" }); return;
				case JAPANESE: out.push_all((String[]){ "Hiragino Sans", "Hiragino Kaku Gothic ProN", "Hiragino Kaku Gothic Pro", "Osaka" }); return;
				case KOREAN: out.push_all((String[]){ "Apple SD Gothic Neo", "AppleGothic", "AppleMyungjo" }); return;
			}
		$default:
			switch (flavor)
			{
				case SIMPLIFIED: out.push_all((String[]){ "Noto Sans CJK SC", "Noto Sans SC", "Source Han Sans SC", "WenQuanYi Micro Hei", "WenQuanYi Zen Hei", "Droid Sans Fallback", "AR PL UMing CN", "AR PL UKai CN" }); return;
				case TRADITIONAL: out.push_all((String[]){ "Noto Sans CJK TC", "Noto Sans TC", "Noto Sans CJK HK", "Source Han Sans TC", "AR PL UMing TW", "AR PL UMing HK", "WenQuanYi Zen Hei", "Droid Sans Fallback" }); return;
				case JAPANESE: out.push_all((String[]){ "Noto Sans CJK JP", "Noto Sans JP", "Source Han Sans JP", "IPAexGothic", "IPAGothic", "TakaoGothic", "VL Gothic", "Droid Sans Japanese", "Droid Sans Fallback" }); return;
				case KOREAN: out.push_all((String[]){ "Noto Sans CJK KR", "Noto Sans KR", "Source Han Sans KR", "NanumGothic", "UnDotum", "Baekmuk Gulim", "Droid Sans Fallback" }); return;
			}
	$endswitch
}

<* Append the fonts an OS names for a script other than Han (best first), without the "Noto Sans <Script>" fallbacks. *>
fn void script_families(String code, List{String}* out) @private
{
	$switch:
		$case env::WIN32:
			switch (code)
			{
				case "Latn": case "Grek": case "Cyrl": out.push_all((String[]){ "Segoe UI", "Arial", "Tahoma", "Times New Roman" }); return;
				case "Arab": out.push_all((String[]){ "Segoe UI", "Tahoma", "Arial", "Times New Roman" }); return;
				case "Hebr": out.push_all((String[]){ "Segoe UI", "David", "Arial", "Tahoma" }); return;
				case "Armn": case "Geor": out.push_all((String[]){ "Segoe UI", "Sylfaen" }); return;
				case "Thai": out.push_all((String[]){ "Leelawadee UI", "Leelawadee", "Tahoma" }); return;
				case "Laoo": out.push_all((String[]){ "Leelawadee UI", "Lao UI", "DokChampa" }); return;
				case "Khmr": out.push_all((String[]){ "Leelawadee UI", "Khmer UI", "DaunPenh" }); return;
				case "Bugi": out.push_all((String[]){ "Leelawadee UI" }); return;
				case "Deva": case "Beng": case "Guru": case "Gujr": case "Orya": case "Taml": case "Telu": case "Knda":
				case "Mlym": case "Sinh": case "Olck": case "Sora":
					out.push_all((String[]){ "Nirmala UI", "Nirmala Text", "Mangal", "Vrinda", "Raavi", "Shruti", "Kalinga", "Latha", "Gautami", "Tunga", "Kartika", "Iskoola Pota" }); return;
				case "Hira": case "Kana": cjk_families(JAPANESE, out); return;
				case "Hang": cjk_families(KOREAN, out); return;
				case "Bopo": cjk_families(TRADITIONAL, out); return;
				case "Ethi": out.push_all((String[]){ "Ebrima", "Nyala" }); return;
				case "Nkoo": case "Vaii": case "Tfng": case "Adlm": case "Osma": out.push_all((String[]){ "Ebrima" }); return;
				case "Cher": case "Cans": case "Osge": out.push_all((String[]){ "Gadugi", "Plantagenet Cherokee", "Euphemia" }); return;
				case "Tibt": out.push_all((String[]){ "Microsoft Himalaya" }); return;
				case "Mong": out.push_all((String[]){ "Mongolian Baiti" }); return;
				case "Yiii": out.push_all((String[]){ "Microsoft Yi Baiti" }); return;
				case "Thaa": out.push_all((String[]){ "MV Boli" }); return;
				case "Mymr": out.push_all((String[]){ "Myanmar Text" }); return;
				case "Java": out.push_all((String[]){ "Javanese Text" }); return;
				case "Tale": out.push_all((String[]){ "Microsoft Tai Le" }); return;
				case "Talu": out.push_all((String[]){ "Microsoft New Tai Lue" }); return;
				case "Phag": out.push_all((String[]){ "Microsoft PhagsPa" }); return;
				case "Syrc": out.push_all((String[]){ "Estrangelo Edessa", "Segoe UI Historic" }); return;
				case "Lisu": out.push_all((String[]){ "Segoe UI" }); return;
				case "Brai": case "Copt": case "Dsrt": case "Glag": case "Shaw": out.push_all((String[]){ "Segoe UI Symbol", "Segoe UI Historic" }); return;
				default: out.push_all((String[]){ "Segoe UI Historic", "Segoe UI Symbol" }); return;
			}
		$case env::DARWIN:
			switch (code)
			{
				case "Latn": case "Grek": case "Cyrl": out.push_all((String[]){ "Helvetica Neue", "Helvetica", "Lucida Grande", "Times" }); return;
				case "Arab": out.push_all((String[]){ "Geeza Pro", "SF Arabic", "Arial" }); return;
				case "Hebr": out.push_all((String[]){ "Arial Hebrew", "SF Hebrew", "Lucida Grande" }); return;
				case "Armn": out.push_all((String[]){ "Mshtakan", "Helvetica Neue" }); return;
				case "Geor": out.push_all((String[]){ "Helvetica Neue", "Lucida Grande" }); return;
				case "Thai": out.push_all((String[]){ "Thonburi", "Ayuthaya", "Krungthep" }); return;
				case "Laoo": out.push_all((String[]){ "Lao Sangam MN" }); return;
				case "Khmr": out.push_all((String[]){ "Khmer Sangam MN" }); return;
				case "Deva": out.push_all((String[]){ "Kohinoor Devanagari", "Devanagari Sangam MN", "ITF Devanagari" }); return;
				case "Beng": out.push_all((String[]){ "Kohinoor Bangla", "Bangla Sangam MN" }); return;
				case "Guru": out.push_all((String[]){ "Gurmukhi Sangam MN", "Gurmukhi MN" }); return;
				case "Gujr": out.push_all((String[]){ "Kohinoor Gujarati", "Gujarati Sangam MN" }); return;
				case "Orya": out.push_all((String[]){ "Oriya Sangam MN" }); return;
				case "Taml": out.push_all((String[]){ "Tamil Sangam MN", "InaiMathi" }); return;
				case "Telu": out.push_all((String[]){ "Kohinoor Telugu", "Telugu Sangam MN" }); return;
				case "Knda": out.push_all((String[]){ "Kannada Sangam MN" }); return;
				case "Mlym": out.push_all((String[]){ "Malayalam Sangam MN" }); return;
				case "Sinh": out.push_all((String[]){ "Sinhala Sangam MN" }); return;
				case "Mymr": out.push_all((String[]){ "Myanmar Sangam MN" }); return;
				case "Tibt": out.push_all((String[]){ "Kailasa" }); return;
				case "Ethi": out.push_all((String[]){ "Kefa" }); return;
				case "Cher": out.push_all((String[]){ "Galvji", "Plantagenet Cherokee" }); return;
				case "Cans": out.push_all((String[]){ "Euphemia UCAS" }); return;
				case "Mong": out.push_all((String[]){ "Noto Sans Mongolian" }); return;
				case "Hira": case "Kana": cjk_families(JAPANESE, out); return;
				case "Hang": cjk_families(KOREAN, out); return;
				case "Bopo": cjk_families(TRADITIONAL, out); return;
				default: out.push_all((String[]){ "Apple Symbols", "Arial Unicode MS" }); return;
			}
		$default:
			switch (code)
			{
				case "Latn": case "Grek": case "Cyrl": case "Armn": case "Geor": out.push_all((String[]){ "DejaVu Sans", "Noto Sans", "Liberation Sans", "FreeSans", "Ubuntu" }); return;
				case "Arab": out.push_all((String[]){ "Noto Sans Arabic", "Noto Naskh Arabic", "DejaVu Sans", "KacstOne", "FreeSerif" }); return;
				case "Hebr": out.push_all((String[]){ "Noto Sans Hebrew", "DejaVu Sans", "Culmus", "FreeSans" }); return;
				case "Thai": out.push_all((String[]){ "Noto Sans Thai", "Tlwg Typo", "Garuda", "Loma", "Waree" }); return;
				case "Laoo": out.push_all((String[]){ "Noto Sans Lao", "Phetsarath OT" }); return;
				case "Khmr": out.push_all((String[]){ "Noto Sans Khmer", "Khmer OS" }); return;
				case "Deva": out.push_all((String[]){ "Noto Sans Devanagari", "Lohit Devanagari", "FreeSans" }); return;
				case "Beng": out.push_all((String[]){ "Noto Sans Bengali", "Lohit Bengali" }); return;
				case "Guru": out.push_all((String[]){ "Noto Sans Gurmukhi", "Lohit Gurmukhi" }); return;
				case "Gujr": out.push_all((String[]){ "Noto Sans Gujarati", "Lohit Gujarati" }); return;
				case "Orya": out.push_all((String[]){ "Noto Sans Oriya", "Lohit Odia" }); return;
				case "Taml": out.push_all((String[]){ "Noto Sans Tamil", "Lohit Tamil" }); return;
				case "Telu": out.push_all((String[]){ "Noto Sans Telugu", "Lohit Telugu" }); return;
				case "Knda": out.push_all((String[]){ "Noto Sans Kannada", "Lohit Kannada" }); return;
				case "Mlym": out.push_all((String[]){ "Noto Sans Malayalam", "Lohit Malayalam" }); return;
				case "Hira": case "Kana": cjk_families(JAPANESE, out); return;
				case "Hang": cjk_families(KOREAN, out); return;
				case "Bopo": cjk_families(TRADITIONAL, out); return;
				default: out.push_all((String[]){ "FreeSerif", "FreeSans", "Unifont" }); return;
			}
	$endswitch
}

<*
 The fallback fonts of a script for a locale, best first, in the temp allocator (Rust: what fontique returns for a
 `FallbackKey`). After the OS's own names come "Noto Sans <Script>" and "Noto Serif <Script>".
*>
fn String[] fallback_families(Script script, Language* locale) @private
{
	List{String} out;
	out.init(tmem);
	if (script == HAN)
	{
		cjk_families(han_flavor(locale), &out);
		return out.array_view();
	}
	String code = script.to_string();
	script_families(code, &out);
	if (try name = script_name(script))
	{
		out.push(string::tformat("Noto Sans %s", name));
		out.push(string::tformat("Noto Serif %s", name));
	}
	return out.array_view();
}
