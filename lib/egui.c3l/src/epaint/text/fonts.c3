<*
 Fonts (Rust: `epaint/src/text/fonts.rs`, plus the crate-private `family.rs`, `face_store.rs`, `glyph_atlas.rs`,
 `font_provider.rs` (FontProviders) and `galley_cache.rs`): Fonts, FontsView, ViewportKey, MissingGlyphPolicy.

 The Rust font system shapes with harfrust and rasterizes with skrifa. This port keeps its own TrueType
 parser/rasterizer (`epaint::ttf`): no full shaping (one glyph per codepoint, grouped into grapheme clusters;
 GPOS `kern` pair kerning or the legacy `kern` table; no GSUB ligatures, no GPOS mark attachment, no Unicode
 composition), no hinting, no variable font instancing, no sub-pixel binning (glyphs are cached per codepoint and
 rendered at bin 0). Sizes and vertical metrics follow Rust: the font size is the em size (units per em).
 Fallback chains, font providers, glyph rasterizers, tofu and the per-viewport galley caches follow Rust.
*>
module epaint;
import emath, ecolor, epaint::ttf, std::collections::list, std::collections::map, std::io, std::math @norecurse;
import std::core::mem::allocators, std::sort;

<* Errors of font loading and setup. *>
excuse FONT_NOT_FOUND, NO_FONTS_IN_FAMILY;
<* `TextureAtlas.take_delta` / `Fonts.font_image_delta`: the font texture did not change (Rust returns `None`). *>
excuse NO_DELTA;

<* C3 legacy: the character the old C3 font code drew for missing glyphs. Missing glyphs now draw the `.notdef` glyph ("tofu") as in Rust. *>
const uint REPLACEMENT_CHAR = 0x25FB;
<* C3 legacy: see `REPLACEMENT_CHAR`. *>
const uint FALLBACK_REPLACEMENT_CHAR = '?';

<* Maximum width or height of a glyph rasterized into the font atlas. Must not exceed the minimum atlas width (1024). *>
const sz MAX_GLYPH_SIZE = 1024;

<* `GlyphInfo.font_index` of glyphs that do not come from a font face (rasterizers, synthetic tofu, invisible). *>
const sz NO_FACE = sz::max;

// ---------------------------------------------------------------------------
// UTF-8 helpers

<* Decode the codepoint at byte `i` of `s`, writing its byte length to `len`. Invalid bytes decode as U+FFFD. *>
fn uint decode_utf8(String s, sz i, sz* len)
{
	char c = s[i];
	if (c < 0x80) { *len = 1; return c; }
	sz need;
	uint cp;
	if (c & 0xE0 == 0xC0) { need = 2; cp = c & 0x1F; }
	else if (c & 0xF0 == 0xE0) { need = 3; cp = c & 0x0F; }
	else if (c & 0xF8 == 0xF0) { need = 4; cp = c & 0x07; }
	else { *len = 1; return 0xFFFD; }
	if (i + need > s.len) { *len = 1; return 0xFFFD; }
	for (sz k = 1; k < need; k++)
	{
		char cc = s[i + k];
		if (cc & 0xC0 != 0x80) { *len = 1; return 0xFFFD; }
		cp = (cp << 6) | (cc & 0x3F);
	}
	*len = need;
	return cp;
}

<* Number of codepoints in `s`. *>
fn sz char_count(String s)
{
	sz n = 0;
	for (sz i = 0; i < s.len; i++) if (s[i] & 0xC0 != 0x80) n++;
	return n;
}

<* Byte offset of the `char_index`:th codepoint (or s.len if past the end). *>
fn sz byte_index_from_char_index(String s, sz char_index)
{
	sz n = 0;
	for (sz i = 0; i < s.len; i++)
	{
		if (s[i] & 0xC0 != 0x80)
		{
			if (n == char_index) return i;
			n++;
		}
	}
	return s.len;
}

<* Encode `cp` as UTF-8 into `buf`, returning the used part. *>
fn String encode_utf8(uint cp, char[4]* buf) @private
{
	char[] b = (*buf)[..];
	if (cp < 0x80) { b[0] = (char)cp; return (String)b[:1]; }
	if (cp < 0x800) { b[0] = (char)(0xC0 | cp >> 6); b[1] = (char)(0x80 | (cp & 0x3F)); return (String)b[:2]; }
	if (cp < 0x10000)
	{
		b[0] = (char)(0xE0 | cp >> 12); b[1] = (char)(0x80 | (cp >> 6 & 0x3F)); b[2] = (char)(0x80 | (cp & 0x3F));
		return (String)b[:3];
	}
	b[0] = (char)(0xF0 | cp >> 18); b[1] = (char)(0x80 | (cp >> 12 & 0x3F));
	b[2] = (char)(0x80 | (cp >> 6 & 0x3F)); b[3] = (char)(0x80 | (cp & 0x3F));
	return (String)b[:4];
}

// ---------------------------------------------------------------------------
// Public small types

<*
 Identifies an independently rendered viewport's text-layout cache (Rust: `ViewportKey`).
 `Fonts` shares font faces and its glyph atlas between all viewports, but each viewport needs a separate layout
 cache, so that independently scheduled viewport passes do not evict each other's galleys.
 The zero value is the default key.
*>
struct ViewportKey
{
	<* The key value (Rust: the private `u64`). *>
	ulong value;
}

<* Equality (Rust: `==`). *>
fn bool ViewportKey.eq(self, ViewportKey o) => self.value == o.value;

<* What to do with a character that nothing can draw (Rust: `MissingGlyphPolicy`). *>
enum MissingGlyphPolicy : char
{
	<*
	 Draw a box ("tofu"): the `.notdef` glyph of the family's primary font,
	 or a synthetic box if the family has no font at all. The default.
	*>
	TOFU,
	<*
	 Panic (abort), naming the character and the font family.

	 For tests: a missing glyph is usually a bug, and tofu in a snapshot is easy to miss.
	 Control characters (e.g. `\t`, `\n`) never panic: fonts have no glyphs for them.
	*>
	PANIC,
}

// ---------------------------------------------------------------------------
// Faces and families (crate-private in Rust)

<*
 A specific font face (Rust: crate-private `FontFace` in the `FaceStore`).
 The interface uses points as the unit for everything.
*>
struct FontFace
{
	<* The name the font was installed under, i.e. its key in `FontDefinitions.font_data` (owned). *>
	String name;
	<* The font file (a shared reference). *>
	FontData data;
	<* The parsed font, viewing `data`. *>
	FontFile file;
}

<* Does the face have a real glyph (not `.notdef`) for `chr`? *>
fn bool FontFace.has_char(&self, uint chr) => self.file.glyph_index(chr) != 0;

<*
 Font units -> pixels for `font_size` points at `pixels_per_point`, including the tweak scale
 (Rust: `px_scale_factor(font_size * tweak.scale * pixels_per_point)`: the font size is the em size).
*>
fn float FontFace.px_scale(&self, float font_size, float pixels_per_point)
	=> font_size * pixels_per_point * self.data.tweak.scale / (float)(self.file.units_per_em ? self.file.units_per_em : 1000);

<* Vertical metrics of a face (or a family) at a font size, in points (Rust: the vertical part of `StyledMetrics`). *>
struct FaceMetrics
{
	<* Distance from the top of a row to the baseline, rounded to `GUI_ROUNDING`. *>
	float ascent;
	<* Height of a row: ascent - descent + line gap, each rounded to `GUI_ROUNDING`. *>
	float row_height;
	<* Vertical offset of the glyphs from the `FontTweak`, rounded to `GUI_ROUNDING`. *>
	float y_offset;
}

<* Rust: `FontFace::styled_metrics` (vertical metrics only). *>
fn FaceMetrics FontFace.metrics(&self, float font_size)
{
	float pt_scale = self.px_scale(font_size, 1.0f);
	float ascent = ((float)self.file.ascender * pt_scale).round_ui();
	float descent = ((float)self.file.descender * pt_scale).round_ui();
	float line_gap = ((float)self.file.line_gap * pt_scale).round_ui();
	FontTweak* tweak = &self.data.tweak;
	return {
		.ascent = ascent,
		.row_height = ascent - descent + line_gap,
		.y_offset = (font_size * tweak.scale * tweak.y_offset_factor + tweak.y_offset).round_ui(),
	};
}

<*
 Metrics to lay out text with when the family has no font at all (Rust: `StyledMetrics::without_font`):
 modeled on a typical Latin font, the ascent is 80% of the font size and a row is 120% of it.
*>
fn FaceMetrics face_metrics_without_font(float font_size)
{
	float ascent = (0.8f * font_size).round_ui();
	return { .ascent = ascent, .row_height = math::max((1.2f * font_size).round_ui(), ascent) };
}

<* The fonts that have a character (borrowed face names, in fallback order). *>
struct CharacterFonts
{
	<* The character. *>
	uint chr;
	<* Names of the faces that have it. *>
	List{String} fonts;
}

<* All characters of a family and the fonts that have each, sorted by character (Rust: `BTreeMap<char, Vec<String>>`). *>
struct FontCharacters
{
	<* Sorted by `chr`. *>
	List{CharacterFonts} entries;
}

<* Number of characters. *>
fn sz FontCharacters.len(&self) => self.entries.len();

<*
 The names of the fonts that have `chr` (Rust: `BTreeMap::get`).
 @return? NOT_FOUND
*>
fn String[]? FontCharacters.get(&self, uint chr)
{
	sz lo = 0;
	sz hi = self.entries.len();
	while (lo < hi)
	{
		sz mid = (lo + hi) / 2;
		uint c = self.entries[mid].chr;
		if (c == chr) return self.entries[mid].fonts.array_view();
		if (c < chr) { lo = mid + 1; } else { hi = mid; }
	}
	return NOT_FOUND~;
}

<* Release the lists. *>
fn void FontCharacters.free(&self)
{
	foreach (&e : self.entries) e.fonts.free();
	self.entries.free();
}

<*
 The fallback chain of one `FontFamily`, and the caches for resolving chars against it
 (Rust: crate-private `Family`).

 This is the only place that decides which face renders a given char: first the fonts the providers install up
 front (the configured fonts), then fonts they discover on demand, then the `.notdef` glyph ("tofu") of the
 primary face.
*>
struct Family
{
	<* The family (owned name). *>
	FontFamily name;
	<*
	 Faces (indices) in priority order: the primary first, then the fallbacks.

	 Configured fonts first, then any discovered by the `FontProvider`s.
	*>
	List{sz} chain;
	<*
	 Cache: char -> which face in the fallback chain owns this char (NO_FACE if the family has no font).

	 Fallback choice depends only on charmap support, not on variation coordinates.
	*>
	HashMap{uint, sz} face_cache;
	<* Lazily computed by `Fonts.characters`. *>
	bool has_characters;
	<* Lazily calculated (see `has_characters`): every supported char, and the names of the faces that have it. *>
	FontCharacters characters;
	<* Allocates the name, chain, caches and characters (the `Fonts` allocator). *>
	Allocator allocator;
}

<* The primary face, or NO_FACE. *>
fn sz Family.primary(&self) => self.chain.len() ? self.chain[0] : NO_FACE;

<* Release the caches. *>
fn void Family.free(&self)
{
	self.name.free(self.allocator);
	self.chain.free();
	self.face_cache.free();
	self.characters.free();
}

// ---------------------------------------------------------------------------
// Per-size fonts and glyphs (the interface used by text/layout.c3)

<*
 A cached glyph: where it is in the atlas and how to place it. All in points except `uv` (texels).
 C3 internal (Rust: `GlyphInfo` + `GlyphAllocation`).
*>
struct GlyphInfo
{
	<* Glyph id in its face (0 for non-font glyphs). *>
	uint glyph_id;
	<* Index of the face in `Fonts.faces`, or NO_FACE. *>
	sz font_index;
	<* Advance width in points. *>
	float advance_width;
	<* Quad relative to the pen position on the baseline (y down), in points. *>
	Rect offset;
	<* Texel rect in the atlas; zero size = nothing to draw. *>
	Rect uv;
	<* The atlas placement as in Rust (`GlyphAllocation::uv_rect`). *>
	UvRect uv_rect;
	<* A color glyph (e.g. emoji): do not tint it with the text color. *>
	bool is_color;
}

<* Rasterized glyphs by codepoint. *>
alias GlyphMap = HashMap{uint, GlyphInfo};

<* A font family at a specific size and scale (the old Rust `Font`). Created by `Fonts.font`. *>
struct Font
{
	<* The font id (family name owned). *>
	FontId id;
	<* The scale this font was made for. *>
	float pixels_per_point;
	<* Height of a row, in points. *>
	float row_height;
	<* Ascent, in points (positive). *>
	float ascent;
	<* Glyph cache. *>
	GlyphMap glyphs;
	<* Index into `Fonts.families`. *>
	sz family;
	<* The synthetic tofu box of a family without fonts, rasterized once (Rust caches `fontless_cluster`). *>
	bool has_tofu;
	<* See `has_tofu`. *>
	GlyphInfo tofu;
	<* Multi-codepoint grapheme clusters (the map copies the keys), see `Fonts.cluster_glyph`. *>
	HashMap{String, ClusterGlyph} clusters;
	<* Glyphs of a given face by `face << 32 | codepoint` (no rasterizers asked), see `Fonts.face_glyph_info`. *>
	HashMap{ulong, GlyphInfo} face_glyphs;
}

<* How the first character of a multi-codepoint grapheme cluster is drawn. *>
struct ClusterGlyph
{
	<* The glyph of the first character. *>
	GlyphInfo info;
	<* The glyph draws the whole cluster (a rasterizer did): the other characters get zero-width continuation glyphs. *>
	bool whole;
	<* Otherwise: the face that shapes the cluster (NO_FACE if the family has no font). *>
	sz face;
}

// ---------------------------------------------------------------------------
// Galley cache (crate-private in Rust)

<* A cached galley and the arena holding it. *>
struct CachedGalley @private
{
	<* When it was last used (cache generation). *>
	uint last_used;
	<*
	 Hashes of all other entries this one depends on (the paragraph galleys it is concatenated from, sharing
	 their buffers); allocated in `arena`. Their `last_used` is updated alongside this one so they are not evicted.
	*>
	ulong[] children;
	<* The laid-out galley. *>
	Galley* galley;
	<* Owns the galley's memory. *>
	DynamicArenaAllocator* arena;
}

<*
 Memoizes `LayoutJob` -> `Galley`, so that repeated layout of the same text is cheap
 (Rust: crate-private `GalleyCache`). Entries not used during a frame are evicted in `flush_cache`.
*>
struct GalleyCache
{
	<* Frame counter used to do garbage collection on the cache. *>
	uint generation;
	<* By job hash. *>
	HashMap{ulong, CachedGalley} cache;
	<*
	 Allocates the map, and each galley's arena (and the arena's blocks). Set by `init`;
	 a zero-initialized cache uses the heap (`mem`).
	*>
	Allocator allocator;
}

<* Prepare an empty cache allocating from `allocator`. *>
fn void GalleyCache.init(&self, Allocator allocator = mem)
{
	self.allocator = allocator;
	self.cache.init(allocator);
}

<* Initialize a zero-valued cache on first use (with the heap, see `allocator`). *>
fn void GalleyCache.ensure_init(&self)
{
	if (self.cache.is_initialized()) return;
	self.init(self.allocator ?: mem);
}

<* Release one galley's arena. *>
fn void GalleyCache.free_arena(&self, DynamicArenaAllocator* arena)
{
	arena.free();
	alloc::free(self.allocator, arena);
}

<* Number of cached galleys. *>
fn sz GalleyCache.num_galleys_in_cache(&self) => self.cache.is_initialized() ? self.cache.len() : 0;

<*
 Must be called once per frame to clear the galley cache of galleys not used since the last call
 (Rust: `GalleyCache::flush_cache`).
*>
fn void GalleyCache.flush_cache(&self)
{
	self.ensure_init();
	uint current = self.generation;
	@pool()
	{
		List{ulong} evict;
		evict.tinit();
		self.cache.@each(; ulong key, CachedGalley c)
		{
			if (c.last_used != current) evict.push(key);
		};
		foreach (key : evict)
		{
			CachedGalley c = self.cache.get(key)!!;
			self.free_arena(c.arena);
			self.cache.remove(key);
		}
	};
	self.generation++;
}

<* Free every cached galley. *>
fn void GalleyCache.free(&self)
{
	if (!self.cache.is_initialized()) return;
	self.cache.@each(; ulong key, CachedGalley c)
	{
		self.free_arena(c.arena);
	};
	self.cache.free();
}

<*
 Lay out `job`, or reuse the cached galley (Rust: `GalleyCache::layout`).
 With `allow_split_paragraphs`, a multi-paragraph job is laid out (and cached) one paragraph at a time and the
 paragraphs concatenated, so that editing one paragraph of a long text only re-lays out that paragraph.
*>
fn Galley* GalleyCache.layout(&self, Fonts* fonts, float pixels_per_point, LayoutJob job, bool allow_split_paragraphs = false)
{
	ulong hash;
	return self.layout_internal(fonts, job, pixels_per_point, allow_split_paragraphs, &hash);
}

<* Rust: `GalleyCache::layout_internal`. Writes the cache key to `out_hash`. *>
fn Galley* GalleyCache.layout_internal(&self, Fonts* fonts, LayoutJob job, float pixels_per_point, bool allow_split_paragraphs, ulong* out_hash)
{
	self.ensure_init();
	// Protect against rounding errors in egui layout code: limit max_width to integers (Rust does the same).
	if (job.wrap.max_width < float::inf && job.wrap.max_width > -float::inf) job.wrap.max_width = math::round(job.wrap.max_width);
	ulong hash = (job.hash() ^ (ulong)bitcast(pixels_per_point, uint)) * 0x100000001b3UL;
	*out_hash = hash;
	CachedGalley*? hit = self.cache.get_ref(hash);
	if (try hit)
	{
		hit.last_used = self.generation;
		Galley* galley = hit.galley;
		// Keep the paragraph galleys this one shares buffers with alive while it is alive:
		foreach (child_hash : hit.children)
		{
			CachedGalley*? child = self.cache.get_ref(child_hash);
			if (try child) child.last_used = self.generation;
		}
		return galley;
	}
	DynamicArenaAllocator* arena = alloc::new(self.allocator, DynamicArenaAllocator);
	arena.init(self.allocator, 16 * 1024);
	LayoutJob copy = job.clone(arena);
	Galley* galley;
	ulong[] children;
	if (allow_split_paragraphs && should_cache_each_paragraph_individually(&copy))
	{
		List{Galley*} child_galleys;
		List{ulong} child_hashes;
		child_galleys.init(arena);
		child_hashes.init(arena);
		self.layout_each_paragraph_individually(fonts, &copy, pixels_per_point, &child_galleys, &child_hashes);
		CachedGalley*? same = self.cache.get_ref(hash);
		if (try same)
		{
			// The only paragraph was this very job (e.g. "\n"), now cached on its own: use it
			// (Rust replaces it with an equal concatenation of itself).
			self.free_arena(arena);
			same.last_used = self.generation;
			return same.galley;
		}
		galley = galley::concat(arena, copy, child_galleys.array_view(), pixels_per_point);
		children = child_hashes.array_view();
	}
	else
	{
		float old_ppp = fonts.pixels_per_point;
		fonts.pixels_per_point = pixels_per_point;
		galley = fonts.layout_job(arena, copy);
		fonts.pixels_per_point = old_ppp;
	}
	self.cache.set(hash, { .last_used = self.generation, .children = children, .galley = galley, .arena = arena });
	return galley;
}

<*
 If true, lay out and cache each paragraph (sections separated by newlines) individually
 (Rust: `should_cache_each_paragraph_individually`). Not for elided text (`max_rows` set).

 This makes it much faster to re-layout the full text when only a portion of it has changed since last frame,
 i.e. when editing somewhere in a file with thousands of lines/paragraphs.
*>
fn bool should_cache_each_paragraph_individually(LayoutJob* job) @private
	=> job.break_on_newline && job.wrap.max_rows == sz::max && job.text.contains("\n");

<* Split on `\n` and lay out (and cache) each paragraph individually (Rust: `layout_each_paragraph_individually`). *>
fn void GalleyCache.layout_each_paragraph_individually(&self, Fonts* fonts, LayoutJob* job, float pixels_per_point,
                                                       List{Galley*}* child_galleys, List{ulong}* child_hashes)
{
	sz current_section = 0;
	sz start = 0;
	sz max_rows_remaining = job.wrap.max_rows;
	String text = job.text;
	bool elided = false;
	while (start < text.len && !elided)
	{
		@pool()
		{
			bool is_first_paragraph = start == 0;
			// `end` does not include the `\n`, since we don't want to create an empty row in our split galley:
			sz end = text.len;
			for (sz i = start; i < text.len; i++)
			{
				if (text[i] == '\n')
				{
					end = i;
					break;
				}
			}
			if (end == text.len - 1 && text[^1] == '\n') end += 1; // If the text ends with a newline, include it in the last paragraph.

			LayoutJob paragraph_job = *job;
			paragraph_job.text = text[start:end - start];
			paragraph_job.owns_text = false; // borrows a slice of `job.text`
			paragraph_job.wrap.max_rows = max_rows_remaining;
			paragraph_job.first_row_min_height = is_first_paragraph ? job.first_row_min_height : 0.0f;
			paragraph_job.sections = {};
			paragraph_job.sections.init(tmem);

			// Add overlapping sections:
			for (sz s = current_section; s < job.sections.len(); s++)
			{
				LayoutSection* section = &job.sections[s];
				ByteRange section_range = section.byte_range;
				// `start` and `end` are the byte range of the current paragraph.
				if ((sz)section_range.end <= start)
				{
					current_section++; // The section is behind us
				}
				else if (end < (sz)section_range.start)
				{
					break; // Haven't reached this one yet.
				}
				else
				{
					// Section range overlaps with paragraph range
					ByteRange new_range = {
						section_range.start.saturating_sub(start),
						((ByteIndex)math::min((sz)section_range.end, end)).saturating_sub(start),
					};
					LayoutSection new_section = *section;
					new_section.leading_space = start <= (sz)section_range.start ? section.leading_space : 0.0f;
					new_section.byte_range = new_range;
					paragraph_job.sections.push(new_section);
				}
			}

			ulong hash;
			Galley* galley = self.layout_internal(fonts, paragraph_job, pixels_per_point, false, &hash);
			child_hashes.push(hash);

			// This will prevent us from invalidating cache entries unnecessarily:
			if (max_rows_remaining != sz::max) max_rows_remaining -= galley.rows.len();

			child_galleys.push(galley);
			elided = galley.elided;
			start = end + 1;
		};
	}
}

<* The galley cache of one viewport (Rust: private `ViewportGalleyCache`). *>
struct ViewportGalleyCache
{
	<* Which viewport. *>
	ViewportKey key;
	<* Its galleys. *>
	GalleyCache cache;
	<* Has text been laid out since its last `begin_pass`? *>
	bool used_since_begin_pass;
}

// ---------------------------------------------------------------------------
// Fonts

<*
 The collection of fonts used by epaint (Rust: `Fonts`). Required in order to paint text.
 Create one with `fonts::new` and reuse it; release with `Fonts.free`.
 Comes with a font atlas texture (TEXTURE_DEFAULT) that needs to be used when painting.
 Call `begin_pass` once per viewport pass, and `font_image_delta` once every frame.
 Lay out text with `with_pixels_per_point(..).layout*(..)` (memoized) or `layout_uncached`.
*>
struct Fonts
{
	<* The configured fonts (Rust: private `definitions`; read with `definitions()`). *>
	FontDefinitions definitions_;
	<* C3: the scale used by `font()` and the layout code; set by FontsView / the galley cache. *>
	float pixels_per_point;
	<* The font atlas (Rust: `texture_atlas()`). *>
	TextureAtlas atlas;
	<* Per (FontId, pixels_per_point) glyph caches. *>
	List{Font*} fonts;
	<* Installed faces (Rust: `FaceStore`). *>
	List{FontFace} faces;
	<* Fallback chains (Rust: `families`, indexed by `FamilyKey`). *>
	List{Family} families;
	<* Extra providers, asked after `definitions_` (Rust: `FontProviders`). *>
	List{FontProvider} font_providers;
	<* Fonts discovered so far (Rust: `FontProviders::discovered`). *>
	List{FontInsert} discovered;
	<* In the order they were added. *>
	List{GlyphRasterizer} glyph_rasterizers;
	<* See `missing_glyph_policy()`. *>
	MissingGlyphPolicy missing_glyph_policy_;
	<* One layout cache per viewport (Rust: `galley_caches`), allocated from `allocator`, sorted by key. *>
	List{ViewportGalleyCache*} galley_caches;
	<* Allocator given to `fonts::new`: owns everything above except `definitions_` (which owns itself). *>
	Allocator allocator;
}

<* Release the atlas, caches, faces, providers list and definitions. *>
fn void Fonts.free(&self)
{
	self.clear_families();
	self.fonts.free();
	self.atlas.free();
	self.families.free();
	foreach (&face : self.faces)
	{
		face.name.free(self.allocator);
		face.data.free();
	}
	self.faces.free();
	foreach (&d : self.discovered) d.free();
	self.discovered.free();
	self.font_providers.free();
	foreach (r : self.glyph_rasterizers) r.free();
	self.glyph_rasterizers.free();
	self.clear_galley_caches();
	self.galley_caches.free();
	self.definitions_.free();
}

<* Drop all per-size fonts and their glyph caches (the atlas keeps its pixels). *>
fn void Fonts.clear_cache(&self)
{
	foreach (f : self.fonts)
	{
		f.glyphs.free();
		f.clusters.free(); // frees its (copied) keys
		f.face_glyphs.free();
		f.id.family.free(self.allocator);
		alloc::free(self.allocator, f);
	}
	self.fonts.clear();
}

<* Forget the fallback chains (and the per-size fonts that point at them). *>
fn void Fonts.clear_families(&self)
{
	self.clear_cache();
	foreach (&f : self.families) f.free();
	self.families.clear();
}

<* Drop all galley caches. *>
fn void Fonts.clear_galley_caches(&self)
{
	foreach (c : self.galley_caches)
	{
		c.cache.free();
		alloc::free(self.allocator, c);
	}
	self.galley_caches.clear();
}

<* Start over with an empty atlas (the faces and chains stay). *>
fn void Fonts.reset_atlas(&self, TextOptions options)
{
	self.atlas.free();
	self.atlas = texture_atlas::new({ math::min(options.max_texture_side, (sz)16 * 1024), 32 }, options, self.allocator);
	self.clear_cache();
}

<*
 Also use this glyph rasterizer, e.g. the browser on web, or for custom glyphs.
 See `GlyphRasterizer`. Rust: `with_glyph_rasterizer`.
*>
fn Fonts Fonts.with_glyph_rasterizer(self, GlyphRasterizer glyph_rasterizer)
{
	self.add_glyph_rasterizer(glyph_rasterizer);
	return self;
}

<*
 Also use this glyph rasterizer, e.g. the browser on web, or for custom glyphs.

 Adding a rasterizer whose `GlyphRasterizer.key` is already installed is a no-op,
 so this is safe to call every frame. The Fonts takes ownership: a rejected duplicate is released at once
 (`GlyphRasterizer.free`), an added one when the Fonts is freed or the rasterizer replaced.

 Returns true if it was added. See `GlyphRasterizer`.
*>
fn bool Fonts.add_glyph_rasterizer(&self, GlyphRasterizer glyph_rasterizer)
{
	bool changed = glyph_rasterizer.insert_into(&self.glyph_rasterizers);
	if (changed)
	{
		self.clear_cache();
		self.clear_galley_caches();
	}
	else
	{
		glyph_rasterizer.free();
	}
	return changed;
}

<*
 Replace all glyph rasterizers (copied). Pass an empty list to only use the installed fonts.
 The Fonts takes ownership of the new ones, and releases (`GlyphRasterizer.free`) the installed ones that are not
 among them.
*>
fn void Fonts.set_glyph_rasterizers(&self, GlyphRasterizer[] glyph_rasterizers)
{
	foreach (old : self.glyph_rasterizers)
	{
		bool kept = false;
		foreach (r : glyph_rasterizers) if (r.same(old)) kept = true;
		if (!kept) old.free();
	}
	self.glyph_rasterizers.clear();
	foreach (r : glyph_rasterizers) self.glyph_rasterizers.push(r);
	self.clear_cache();
	self.clear_galley_caches();
}

<*
 Ask these for fonts, after the `FontDefinitions`. The providers are asked in order, and the first font found is
 used. The interface values (and what they point at) must outlive the Fonts. Forgets the fallback chains and the
 discovered fonts. Rust: `with_font_providers`.
*>
fn Fonts Fonts.with_font_providers(self, FontProvider[] font_providers)
{
	self.set_font_providers(font_providers);
	return self;
}

<* See `with_font_providers` (Rust: crate-private `FontsImpl::set_font_providers`). *>
fn void Fonts.set_font_providers(&self, FontProvider[] font_providers)
{
	self.font_providers.clear();
	foreach (p : font_providers) self.font_providers.push(p);
	foreach (&d : self.discovered) d.free();
	self.discovered.clear();
	self.clear_families();
	self.clear_galley_caches();
}

<* The fonts discovered by the FontProviders so far, in the order they were found. Not part of `definitions()`. *>
fn FontInsert[] Fonts.discovered_fonts(&self) => self.discovered.array_view();

<* What to do with characters that nothing can draw (Rust: `with_missing_glyph_policy`). *>
fn Fonts Fonts.with_missing_glyph_policy(self, MissingGlyphPolicy policy)
{
	self.set_missing_glyph_policy(policy);
	return self;
}

<* What to do with characters that nothing can draw (Rust: `set_missing_glyph_policy`). *>
fn void Fonts.set_missing_glyph_policy(&self, MissingGlyphPolicy policy)
{
	if (self.missing_glyph_policy_ == policy) return;
	self.missing_glyph_policy_ = policy;
	self.clear_cache(); // cached glyphs may be tofu
	self.clear_galley_caches();
}

<* See `MissingGlyphPolicy`. *>
fn MissingGlyphPolicy Fonts.missing_glyph_policy(&self) => self.missing_glyph_policy_;

<* The cache of `key`, created if missing. *>
fn ViewportGalleyCache* Fonts.viewport_cache(&self, ViewportKey key)
{
	sz i = 0;
	for (; i < self.galley_caches.len(); i++)
	{
		ViewportGalleyCache* c = self.galley_caches[i];
		if (c.key.value == key.value) return c;
		if (c.key.value > key.value) break;
	}
	ViewportGalleyCache* c = alloc::new(self.allocator, ViewportGalleyCache);
	c.key = key;
	c.cache.init(self.allocator);
	self.galley_caches.insert_at(i, c);
	return c;
}

<*
 Call at the start of each viewport pass with the latest known `TextOptions`.

 Call after painting the previous frame, but before using `Fonts` for the new frame.

 This function will react to changes in `TextOptions`, as well as notice when the font atlas is getting full,
 and handle that (galleys from before are then stale).
*>
fn void Fonts.begin_pass(&self, TextOptions options, ViewportKey viewport_key = {})
{
	if (!self.atlas.options.eq(options) || 0.8f < self.atlas.fill_ratio())
	{
		self.reset_atlas(options);
		self.clear_galley_caches(); // Galleys point into the old atlas.
	}
	ViewportGalleyCache* c = self.viewport_cache(viewport_key);
	c.cache.flush_cache();
	c.used_since_begin_pass = false;
}

<*
 Has any text been laid out in this viewport since its last `begin_pass`?

 While this is `false`, fonts can still be swapped out for this pass without leaving anything laid out with the
 old ones.
*>
fn bool Fonts.used_since_begin_pass(&self, ViewportKey viewport_key)
{
	foreach (c : self.galley_caches) if (c.key.value == viewport_key.value) return c.used_since_begin_pass;
	return false;
}

<*
 The change to the font texture since the last call, allocated with `allocator`. Call at the end of each frame.
 @return? NO_DELTA
*>
fn ImageDelta? Fonts.font_image_delta(&self, Allocator allocator) => self.atlas.take_delta(allocator);

<* The text options in use. *>
fn TextOptions Fonts.options(&self) => self.atlas.options;
<* The configured fonts. *>
fn FontDefinitions* Fonts.definitions(&self) => &self.definitions_;
<* The font atlas. Pass this to the Tessellator. *>
fn TextureAtlas* Fonts.texture_atlas(&self) => &self.atlas;
<* A copy of the full font atlas image, allocated with `allocator` (Rust: `image`). *>
fn ColorImage Fonts.image(&self, Allocator allocator) => self.atlas.image.clone(allocator);
<* Current size of the font image. Pass this to the Tessellator. *>
fn sz[<2>] Fonts.font_image_resolution(&self) => self.atlas.resolution();

<*
 Do the installed fonts have this glyph?

 This does not consult the glyph rasterizers, so it can return `false` for a character that would still render
 via a rasterizer (e.g. the browser on web).
*>
fn bool Fonts.has_glyph(&self, FontId font_id, uint c) => self.family_has_glyph(font_id.family, c);
<*
 Do the installed fonts have all the glyphs in this text?

 See `has_glyph` for the caveat about the glyph rasterizers.
*>
fn bool Fonts.has_glyphs(&self, FontId font_id, String s) => self.family_has_glyphs(font_id.family, s);

<* Number of galleys in all viewport caches. *>
fn sz Fonts.num_galleys_in_cache(&self)
{
	sz n = 0;
	foreach (c : self.galley_caches) n += c.cache.num_galleys_in_cache();
	return n;
}

<* Callback of `retain_galley_caches` (Rust: `FnMut(ViewportKey) -> bool`). *>
alias KeepViewportFn = fn bool (ViewportKey key, void* user);

<* Drop cached layouts belonging to viewports that are no longer alive. *>
fn void Fonts.retain_galley_caches(&self, KeepViewportFn keep, void* user = null)
{
	for (sz i = 0; i < self.galley_caches.len();)
	{
		ViewportGalleyCache* c = self.galley_caches[i];
		if (keep(c.key, user))
		{
			i++;
			continue;
		}
		c.cache.free();
		alloc::free(self.allocator, c);
		self.galley_caches.remove_at(i);
	}
}

<*
 How full is the font atlas?

 This increases as new fonts and/or glyphs are used, but can also decrease in a call to `begin_pass`.
*>
fn float Fonts.font_atlas_fill_ratio(&self) => self.atlas.fill_ratio();

<*
 Lay out some text, bypassing the galley cache; the galley is allocated with `allocator`.

 Prefer `FontsView.layout_job`, which memoizes. This is mostly useful for benchmarking the layout code.
*>
fn Galley* Fonts.layout_uncached(&self, Allocator allocator, float pixels_per_point, LayoutJob job)
	=> self.layout_uncached_for_viewport(allocator, pixels_per_point, {}, job);

<* Lay out text without caching it, marking the viewport as used. *>
fn Galley* Fonts.layout_uncached_for_viewport(&self, Allocator allocator, float pixels_per_point, ViewportKey viewport_key, LayoutJob job)
{
	self.viewport_cache(viewport_key).used_since_begin_pass = true;
	self.pixels_per_point = pixels_per_point;
	return self.layout_job(allocator, job);
}

<*
 Returns a `FontsView` with the given `pixels_per_point` that can be used to do text layout.

 This uses the default layout-cache namespace. Integrations that render multiple independently scheduled
 viewports must use `with_pixels_per_point_for_viewport`.
*>
fn FontsView Fonts.with_pixels_per_point(&self, float pixels_per_point)
	=> self.with_pixels_per_point_for_viewport(pixels_per_point, {});

<*
 Returns a `FontsView` with the given `pixels_per_point` for the specified viewport that can be used to do text
 layout with a viewport-specific galley cache.
*>
fn FontsView Fonts.with_pixels_per_point_for_viewport(&self, float pixels_per_point, ViewportKey viewport_key)
{
	(void)self.viewport_cache(viewport_key); // only to create the cache entry
	self.pixels_per_point = pixels_per_point;
	return { self, pixels_per_point, viewport_key };
}

// ---------------------------------------------------------------------------
// Faces, families and resolution

<*
 Parse a font and add it, unless a font with the same name is already installed
 (Rust: `FaceStore::install`). Clones the data reference.
*>
fn sz? Fonts.install_face(&self, String name, FontData* data)
{
	foreach (i, &f : self.faces) if (f.name == name) return i;
	FontFile file = ttf::parse(data.bytes(), data.index)!;
	self.faces.push({ name.copy(self.allocator), data.clone(), file });
	return self.faces.len() - 1;
}

<* Look up (or build) the fallback chain of a family (Rust: `family_key`). *>
fn sz Fonts.family_key(&self, FontFamily family)
{
	foreach (i, &f : self.families) if (f.name.eq(family)) return i;
	Family fam = { .name = family.copy(self.allocator), .allocator = self.allocator };
	fam.chain.init(self.allocator);
	fam.face_cache.init(self.allocator);
	List{FontInsert} inserts;
	inserts.init(self.allocator);
	self.definitions_.fonts_for_family(family, &inserts);
	foreach (p : self.font_providers) if (&p.fonts_for_family) p.fonts_for_family(family, &inserts);
	foreach (&insert : inserts)
	{
		sz? key = self.install_face(insert.name, &insert.data);
		if (catch err = key) abort("Error parsing \"%s\" TTF/OTF font file: %s", insert.name, err);
		bool found = false;
		foreach (k : fam.chain) if (k == key) found = true;
		if (!found) fam.chain.push(key);
		insert.free();
	}
	inserts.free();
	if (fam.chain.len() == 0) io::eprintfn("epaint: No font provider has any font for FontFamily::%s", family);
	self.families.push(fam);
	return self.families.len() - 1;
}

<* Ask the providers for a font with the first char of `cluster` (Rust: `FontProviders::discover`). *>
fn sz? Fonts.discover(&self, sz family, String cluster)
{
	if (cluster.len == 0) return NOT_FOUND~;
	sz len;
	uint base = decode_utf8(cluster, 0, &len);
	if (is_control_char(base) || is_combining_mark(base)) return NOT_FOUND~;
	FallbackRequest request = { cluster, self.families[family].name };
	foreach (p : self.font_providers)
	{
		if (!&p.font_for) continue;
		FontInsert? insert = p.font_for(&request);
		if (catch insert) continue;
		sz? key = self.install_face(insert.name, &insert.data);
		if (catch err = key)
		{
			io::eprintfn("epaint: Failed to parse font \"%s\" from a font provider: %s", insert.name, err);
			insert.free();
			continue;
		}
		if (!self.faces[key].has_char(base))
		{
			io::eprintfn("epaint: Font \"%s\" from a font provider has no glyph for U+%04X", insert.name, base);
			insert.free();
			continue;
		}
		bool listed = false;
		foreach (f : insert.families) if (f.family.eq(self.families[family].name)) listed = true;
		if (!listed) insert.add_family(self.families[family].name, LOWEST);
		self.discovered.push(insert);
		return key;
	}
	return NOT_FOUND~;
}

<*
 Find which face in the fallback chain owns the first char of `cluster` (Rust: `Family::resolve_cluster`);
 NO_FACE for an empty family.

 Fallback choice depends only on charmap support. Asks the `FontProvider`s (which see the whole grapheme
 cluster) when no face has the char, and falls back to the primary face (whose `.notdef` glyph we then render)
 when they have no font for it either.
*>
fn sz Fonts.resolve_cluster_face(&self, sz family, String cluster)
{
	Family* fam = &self.families[family];
	if (cluster.len == 0) return fam.primary();
	sz len;
	uint c = decode_utf8(cluster, 0, &len);
	sz? cached = fam.face_cache.get(c);
	if (try cached) return cached;
	sz key = NO_FACE;
	foreach (k : fam.chain)
	{
		if (self.faces[k].has_char(c))
		{
			key = k;
			break;
		}
	}
	if (key == NO_FACE)
	{
		sz? found = self.discover(family, cluster);
		fam = &self.families[family];
		if (try found)
		{
			bool contains = false;
			foreach (k : fam.chain) if (k == found) contains = true;
			if (!contains)
			{
				fam.chain.push(found);
				if (fam.has_characters) { fam.characters.free(); fam.has_characters = false; }
			}
			key = found;
		}
		else
		{
			key = fam.primary(); // render its .notdef glyph ("tofu")
		}
	}
	fam.face_cache.set(c, key);
	return key;
}

<* Which face of the chain owns `c` (Rust: `resolve_face`). *>
fn sz Fonts.resolve_face(&self, sz family, uint c)
{
	char[4] buf;
	return self.resolve_cluster_face(family, encode_utf8(c, &buf));
}

<* Do the installed (or discoverable) fonts of the family have `c`? *>
fn bool Fonts.family_has_glyph(&self, FontFamily family, uint c)
{
	sz key = self.resolve_face(self.family_key(family), c);
	return key != NO_FACE && self.faces[key].has_char(c);
}

<* Does the family have all chars of `s`? *>
fn bool Fonts.family_has_glyphs(&self, FontFamily family, String s)
{
	for (sz i = 0; i < s.len;)
	{
		sz len;
		uint c = decode_utf8(s, i, &len);
		i += len;
		if (!self.family_has_glyph(family, c)) return false;
	}
	return true;
}

<* Font names of one character. *>
alias FontNameList = List{String};
<* Character -> font names. *>
alias CharFontsMap = HashMap{uint, FontNameList};

<* Collect state for `Fonts.characters`. *>
struct CharCollect @private
{
	CharFontsMap* map;
	String name;
	Allocator allocator;
}

<* Codepoint callback for `Fonts.characters`. *>
fn void collect_char(uint cp, uint glyph, void* user) @private
{
	CharCollect* cc = user;
	List{String}* list = cc.map.get_or_create_ref(cp);
	if (!list.allocator) list.init(cc.allocator);
	list.push(cc.name);
}

<* Order by character. *>
fn int cmp_character_fonts(CharacterFonts a, CharacterFonts b) @private => a.chr < b.chr ? -1 : a.chr > b.chr ? 1 : 0;

<*
 All characters the fonts of this family support, and the names of the fonts that have each
 (Rust: `characters`). This does not consult the glyph rasterizers.
*>
fn FontCharacters* Fonts.characters(&self, FontFamily family)
{
	sz key = self.family_key(family);
	Family* fam = &self.families[key];
	if (fam.has_characters) return &fam.characters;
	CharFontsMap map;
	map.init(self.allocator);
	foreach (k : fam.chain)
	{
		CharCollect cc = { &map, self.faces[k].name, self.allocator };
		self.faces[k].file.for_each_codepoint(&collect_char, &cc);
	}
	fam.characters.entries.init(self.allocator, math::max(map.len(), (sz)1));
	map.@each(; uint chr, List{String} names)
	{
		fam.characters.entries.push({ chr, names });
	};
	map.free();
	sort::quicksort(fam.characters.entries.array_view(), &cmp_character_fonts);
	fam.has_characters = true;
	return &fam.characters;
}

// ---------------------------------------------------------------------------
// Glyphs

<* The font for this id at the current `pixels_per_point`, created on first use. *>
fn Font* Fonts.font(&self, FontId id)
{
	foreach (f : self.fonts) if (f.id.eq(id) && f.pixels_per_point == self.pixels_per_point) return f;
	sz family = self.family_key(id.family);
	Font* f = alloc::new(self.allocator, Font);
	f.id = { id.size, id.family.copy(self.allocator) };
	f.pixels_per_point = self.pixels_per_point;
	f.glyphs.init(self.allocator);
	f.clusters.init(self.allocator);
	f.face_glyphs.init(self.allocator);
	f.family = family;
	// Rust: `family_metrics`: the metrics of the primary face, or `StyledMetrics::without_font`.
	FaceMetrics m = self.face_metrics(family, NO_FACE, id.size);
	f.ascent = m.ascent;
	f.row_height = m.row_height;
	self.fonts.push(f);
	return f;
}

<* Metrics of `face`, or of the family's primary face if `face` is NO_FACE, or `face_metrics_without_font`. *>
fn FaceMetrics Fonts.face_metrics(&self, sz family, sz face, float font_size)
{
	if (face == NO_FACE) face = self.families[family].primary();
	if (face == NO_FACE) return face_metrics_without_font(font_size);
	return self.faces[face].metrics(font_size);
}

<* C3 convenience: height of a row in this font at the current scale (see `FontsView.row_height`). *>
fn float Fonts.row_height(&self, FontId id) => self.font(id).row_height;

<* Glyph info for a character, rasterizing it into the atlas on first use. *>
fn GlyphInfo Fonts.glyph_info(&self, Font* font, uint chr)
{
	GlyphInfo? cached = font.glyphs.get(chr);
	if (try cached) return cached;
	GlyphInfo info = self.make_glyph(font, chr);
	font.glyphs.set(chr, info);
	return info;
}

<* An invisible glyph with this advance. *>
fn GlyphInfo invisible_glyph(float advance) @private => { .font_index = NO_FACE, .advance_width = advance };

<* Resolve and rasterize `chr`: priority rasterizers, the fallback chain (with discovery), fallback rasterizers, tofu. *>
fn GlyphInfo Fonts.make_glyph(&self, Font* font, uint chr)
{
	if (chr == '\n' || chr == '\r') return invisible_glyph(0);
	sz primary = self.families[font.family].primary();
	FontTweak tweak = primary != NO_FACE ? self.faces[primary].data.tweak : font_tweak::default_();
	if (chr == '\t')
	{
		GlyphInfo space = self.glyph_info(font, ' ');
		return invisible_glyph(space.advance_width * tweak.tab_size);
	}
	if (chr == 0x2009 || chr == 0x202F)
	{
		GlyphInfo space = self.glyph_info(font, ' ');
		return invisible_glyph(space.advance_width * tweak.thin_space_width);
	}
	char[4] buf;
	String cluster = encode_utf8(chr, &buf);
	if (try info = self.rasterize_cluster(HIGHEST, font, cluster)) return info;
	sz face = self.resolve_cluster_face(font.family, cluster);
	if (face != NO_FACE)
	{
		uint gid = self.faces[face].file.glyph_index(chr);
		if (gid) return self.rasterize_glyph(font, face, gid);
	}
	if (try info = self.rasterize_cluster(LOWEST, font, cluster)) return info;
	self.on_missing_glyph(font.family, chr);
	if (face != NO_FACE) return self.rasterize_glyph(font, face, 0); // .notdef ("tofu")
	return self.synthetic_tofu(font);
}

<*
 The glyph of `chr` in `face` alone, without asking any rasterizer: `.notdef` if the face lacks it,
 the synthetic tofu box for NO_FACE. Cached per font. Used for the characters of multi-codepoint clusters.
*>
fn GlyphInfo Fonts.face_glyph_info(&self, Font* font, sz face, uint chr)
{
	if (face == NO_FACE) return self.synthetic_tofu(font);
	ulong key = (ulong)face << 32 | chr;
	GlyphInfo? cached = font.face_glyphs.get(key);
	if (try cached) return cached;
	GlyphInfo info = self.rasterize_glyph(font, face, self.faces[face].file.glyph_index(chr));
	font.face_glyphs.set(key, info);
	return info;
}

<*
 How to draw a grapheme cluster of more than one codepoint (Rust: `segment_into_runs` + `layout_shaped_run`):
 a priority rasterizer for the whole cluster, else the face of its first character (which then also draws the
 following characters it has), else a fallback rasterizer for the whole cluster, else tofu. Cached per font.
*>
fn ClusterGlyph Fonts.cluster_glyph(&self, Font* font, String cluster)
{
	ClusterGlyph? cached = font.clusters.get(cluster);
	if (try cached) return cached;
	ClusterGlyph result;
	sz len;
	uint first = decode_utf8(cluster, 0, &len);
	if (try info = self.rasterize_cluster(HIGHEST, font, cluster))
	{
		result = { info, true, NO_FACE };
	}
	else
	{
		sz face = self.resolve_cluster_face(font.family, cluster);
		if (face != NO_FACE && self.faces[face].has_char(first))
		{
			result = { self.face_glyph_info(font, face, first), false, face };
		}
		else if (try info = self.rasterize_cluster(LOWEST, font, cluster))
		{
			result = { info, true, face };
		}
		else
		{
			self.on_missing_glyph(font.family, first);
			// `.notdef` of the primary face, or the synthetic tofu box for the whole cluster:
			result = { self.face_glyph_info(font, face, first), face == NO_FACE, face };
		}
	}
	font.clusters.set(cluster, result);
	return result;
}

<*
 Rasterize a grapheme cluster using the glyph rasterizers of the given priority (Rust: `rasterize_cluster`).
 They are asked in order, and the first to answer wins.

 Returns `NOT_FOUND~` if there is no such rasterizer, or none of them could handle the cluster.
*>
fn GlyphInfo? Fonts.rasterize_cluster(&self, FontPriority priority, Font* font, String cluster)
{
	foreach (&r : self.glyph_rasterizers)
	{
		if (r.priority != priority) continue;
		GlyphRasterizerRequest request = { cluster, self.families[font.family].name, font.id.size * font.pixels_per_point, 0 };
		bool ok = false;
		GlyphInfo info;
		@pool()
		{
			RasterizedGlyph? glyph = r.rasterize(&request, r.user);
			if (try glyph)
			{
				info = self.raster_glyph_info(font, &glyph);
				ok = true;
			}
		};
		if (ok) return info;
	}
	return NOT_FOUND~;
}

<*
 Put a rasterized glyph in the atlas. Color glyphs (e.g. emoji) skip the color transfer function, which assumes
 white coverage glyphs and discards color.
*>
fn GlyphInfo Fonts.raster_glyph_info(&self, Font* font, RasterizedGlyph* glyph)
{
	GlyphInfo info = invisible_glyph(glyph.advance_px / font.pixels_per_point);
	info.is_color = glyph.bitmap.is_color;
	FontColorTransferFunction transfer = glyph.bitmap.is_color ? font_color_transfer_function::OFF : self.atlas.options.color_transfer_function;
	UvRect? uv = self.allocate_bitmap(&glyph.bitmap, font.pixels_per_point, transfer);
	if (try uv) set_uv(&info, uv);
	return info;
}

<* Fill the rects of `info` from its atlas placement. *>
fn void set_uv(GlyphInfo* info, UvRect uv) @private
{
	info.uv_rect = uv;
	info.offset = rect::from_min_size(uv.offset, uv.size);
	info.uv = rect::from_min_max((Vec2)uv.min, (Vec2)uv.max);
}

<*
 Copy a bitmap into the atlas (Rust: `GlyphAtlas::allocate_bitmap`).

 Never fails for lack of space: the `TextureAtlas` grows in height as needed, and once it hits its maximum it
 starts overwriting old glyphs. We avoid getting there because `Fonts.begin_pass` resets the atlas as soon as its
 fill ratio passes 80%.
 @return? NOT_FOUND : "empty or oversized bitmap"
*>
fn UvRect? Fonts.allocate_bitmap(&self, GlyphBitmap* bitmap, float pixels_per_point, FontColorTransferFunction transfer)
{
	sz w = bitmap.image.size[0];
	sz h = bitmap.image.size[1];
	if (w == 0 || h == 0 || MAX_GLYPH_SIZE < w || MAX_GLYPH_SIZE < h) return NOT_FOUND~;
	sz[<2>] pos = self.atlas.allocate({ w, h });
	for (sz y = 0; y < h; y++)
	{
		for (sz x = 0; x < w; x++) self.atlas.image.set(pos[0] + x, pos[1] + y, transfer.to_atlas_color(bitmap.image.get(x, y)));
	}
	return {
		.offset = bitmap.offset_px / pixels_per_point,
		.size = (Vec2){ (float)w, (float)h } / pixels_per_point,
		.min = (ushort[<2>])pos,
		.max = (ushort[<2>])(pos + { w, h }),
	};
}

<*
 A hollow box the size of a typical glyph, standing on the baseline (Rust: `synthetic_tofu`).

 Drawn for a character when no font has it and the family has no primary font whose `.notdef` glyph we could
 draw instead.
*>
fn GlyphInfo Fonts.synthetic_tofu(&self, Font* font)
{
	if (font.has_tofu) return font.tofu; // the same box for every character (Rust caches it under one key)
	float font_size_px = font.id.size * font.pixels_per_point;
	sz width = (sz)math::max(math::round(0.5f * font_size_px), 2.0f);
	sz height = (sz)math::max(math::round(0.7f * font_size_px), 2.0f);
	sz stroke = (sz)math::max(math::round(font_size_px / 14.0f), 1.0f);
	float side_bearing = math::round(0.1f * font_size_px);
	GlyphInfo info;
	@pool()
	{
		ColorImage image = color_image::filled(tmem, { width, height }, color32::TRANSPARENT);
		for (sz y = 0; y < height; y++)
		{
			for (sz x = 0; x < width; x++)
			{
				if (x < stroke || width - stroke <= x || y < stroke || height - stroke <= y) image.set(x, y, color32::WHITE);
			}
		}
		RasterizedGlyph glyph = { { image, { side_bearing, -(float)height }, false }, (float)width + 2.0f * side_bearing };
		info = self.raster_glyph_info(font, &glyph);
	};
	font.tofu = info;
	font.has_tofu = true;
	return info;
}

<*
 Nothing can draw `chr`: no font, provider, or rasterizer. Call right before drawing tofu for it, so that
 `MissingGlyphPolicy.PANIC` can abort. Control characters are exempt: fonts have no glyphs for them, and drawing
 tofu for e.g. a `\n` in a single-line layout is intentional.
*>
fn void Fonts.on_missing_glyph(&self, sz family, uint chr)
{
	if (self.missing_glyph_policy_ != PANIC || is_control_char(chr)) return;
	Family* fam = &self.families[family];
	@pool()
	{
		DString names;
		names.tinit();
		foreach (k : fam.chain) names.appendf("\"%s\" ", self.faces[k].name);
		String hint = fam.chain.len() == 0
			? "The family has no fonts at all: install some with `FontDefinitions`."
			: "Install a font that has it, add a `FontProvider` or `GlyphRasterizer` that can draw it, or allow tofu with `MissingGlyphPolicy.TOFU`.";
		abort("No glyph for U+%04X in %s. Installed fonts: [%s]. %s", chr, fam.name, names.str_view(), hint);
	};
}

<* Rasterize a glyph of one face into the atlas. *>
fn GlyphInfo Fonts.rasterize_glyph(&self, Font* font, sz fi, uint gid)
{
	FontFace* face = &self.faces[fi];
	float ppp = font.pixels_per_point;
	float s = face.px_scale(font.id.size, ppp);
	ttf::HMetrics hm = face.file.h_metrics(gid);
	GlyphInfo info = { .glyph_id = gid, .font_index = fi, .advance_width = (float)hm.advance_width * s / ppp };
	@pool()
	{
		ttf::CoverageBitmap? bmp = face.file.rasterize(tmem, gid, s, 0.0f);
		if (catch bmp) return info;
		if (bmp.width <= 0 || bmp.height <= 0 || (sz)bmp.width > MAX_GLYPH_SIZE || (sz)bmp.height > MAX_GLYPH_SIZE) return info;
		sz[<2>] pos = self.atlas.allocate({ (sz)bmp.width, (sz)bmp.height });
		FontColorTransferFunction transfer = self.atlas.options.color_transfer_function;
		for (int y = 0; y < bmp.height; y++)
		{
			for (int x = 0; x < bmp.width; x++)
			{
				self.atlas.image.set(pos[0] + x, pos[1] + y, transfer.color_from_coverage(bmp.coverage[y * bmp.width + x]));
			}
		}
		float y_offset = face.metrics(font.id.size).y_offset; // Rust: `StyledMetrics::y_offset_in_points`
		UvRect uv = {
			.offset = { (float)bmp.left / ppp, (float)bmp.top / ppp + y_offset },
			.size = { (float)bmp.width / ppp, (float)bmp.height / ppp },
			.min = (ushort[<2>])pos,
			.max = (ushort[<2>])(pos + { bmp.width, bmp.height }),
		};
		set_uv(&info, uv);
	};
	return info;
}

<* Kerning between two glyphs of the same font face, in points. *>
fn float Fonts.kerning(&self, Font* font, GlyphInfo* prev, GlyphInfo* cur)
{
	if (prev.font_index != cur.font_index || cur.font_index == NO_FACE || prev.glyph_id == 0 || cur.glyph_id == 0) return 0.0f;
	FontFace* face = &self.faces[cur.font_index];
	float s = face.px_scale(font.id.size, font.pixels_per_point);
	return (float)face.file.kerning(prev.glyph_id, cur.glyph_id) * s / font.pixels_per_point;
}

<* C3 convenience: advance of a character in points at the current scale, including tabs and fallbacks. *>
fn float Fonts.glyph_width(&self, FontId id, uint chr) => self.glyph_info(self.font(id), chr).advance_width;

// ---------------------------------------------------------------------------
// FontsView

<*
 The fonts with a given `pixels_per_point` and viewport: what you use to do text layout (Rust: `FontsView<'a>`).
 Get one from `Fonts.with_pixels_per_point`; it borrows the Fonts.
*>
struct FontsView
{
	<* The fonts (borrowed). *>
	Fonts* fonts;
	<* The scale of the layouts. *>
	float pixels_per_point;
	<* Whose galley cache to use. *>
	ViewportKey viewport_key;
}

<* The text options in use. *>
fn TextOptions FontsView.options(&self) => self.fonts.options();
<* The configured fonts. *>
fn FontDefinitions* FontsView.definitions(&self) => self.fonts.definitions();
<* A copy of the full font atlas image, allocated with `allocator`. *>
fn ColorImage FontsView.image(&self, Allocator allocator) => self.fonts.image(allocator);
<* Current size of the font image. *>
fn sz[<2>] FontsView.font_image_resolution(&self) => self.fonts.font_image_resolution();

<*
 Width of this character in points (at 1 pixel per point).

 If no font has it, this returns `0.0`.
*>
fn float FontsView.glyph_width(&self, FontId font_id, uint c)
{
	sz face = self.fonts.resolve_face(self.fonts.family_key(font_id.family), c);
	if (face == NO_FACE) return 0.0f;
	FontFace* f = &self.fonts.faces[face];
	uint gid = f.file.glyph_index(c);
	if (gid == 0) return 0.0f;
	return (float)f.file.h_metrics(gid).advance_width * f.px_scale(font_id.size, 1.0f);
}

<*
 Do the installed fonts have this glyph?

 This does not consult the glyph rasterizers, so it can return `false` for a character that would still render
 via a rasterizer (e.g. the browser on web).
*>
fn bool FontsView.has_glyph(&self, FontId font_id, uint c) => self.fonts.has_glyph(font_id, c);
<*
 Do the installed fonts have all the glyphs in this text?

 See `has_glyph` for the caveat about the glyph rasterizers.
*>
fn bool FontsView.has_glyphs(&self, FontId font_id, String s) => self.fonts.has_glyphs(font_id, s);
<*
 All characters the fonts of this family support, and the names of the fonts that have each.

 This does not consult the glyph rasterizers.
*>
fn FontCharacters* FontsView.characters(&self, FontFamily family) => self.fonts.characters(family);

<*
 Height of one row of text in points.

 Returns a value rounded to `GUI_ROUNDING`.
*>
fn float FontsView.row_height(&self, FontId font_id)
{
	self.fonts.pixels_per_point = self.pixels_per_point;
	return self.fonts.font(font_id).row_height;
}

<* List of all known font families, allocated with `allocator` (names borrowed from the definitions). *>
fn FontFamily[] FontsView.families(&self, Allocator allocator)
{
	FamilyEntry[] entries = self.fonts.definitions_.families.entries.array_view();
	FontFamily[] out = alloc::new_array(allocator, FontFamily, entries.len);
	foreach (i, e : entries) out[i] = e.family;
	return out;
}

<*
 The fonts discovered by the `FontProvider`s so far, in the order they were found.

 These are not part of `definitions()`.
*>
fn FontInsert[] FontsView.discovered_fonts(&self) => self.fonts.discovered_fonts();

<*
 Layout some text.

 This is the most advanced layout function. See also `layout`, `layout_no_wrap` and `layout_delayed_color`.

 The implementation uses memoization so repeated calls are cheap. The galley is owned by the cache: valid until
 it goes unused for a whole pass (it is evicted in the `begin_pass` after that), or the caches are cleared
 (atlas reset, rasterizer changes).
*>
fn Galley* FontsView.layout_job(&self, LayoutJob job)
{
	ViewportGalleyCache* c = self.fonts.viewport_cache(self.viewport_key);
	c.used_since_begin_pass = true;
	return c.cache.layout(self.fonts, self.pixels_per_point, job, true); // Optimization for editing text with many paragraphs.
}

<* Number of galleys in this viewport's cache. *>
fn sz FontsView.num_galleys_in_cache(&self) => self.fonts.viewport_cache(self.viewport_key).cache.num_galleys_in_cache();
<*
 How full is the font atlas?

 This increases as new fonts and/or glyphs are used, but can also decrease in a call to `Fonts.begin_pass`.
*>
fn float FontsView.font_atlas_fill_ratio(&self) => self.fonts.font_atlas_fill_ratio();

<*
 Will wrap text at the given width and line break at `\n`.

 The implementation uses memoization so repeated calls are cheap (see `layout_job`).
*>
fn Galley* FontsView.layout(&self, String text, FontId font_id, Color32 color, float wrap_width)
{
	@pool()
	{
		return self.layout_job(layout_job::simple(tmem, text, font_id, color, wrap_width));
	};
}

<*
 Will line break at `\n`.

 The implementation uses memoization so repeated calls are cheap.
*>
fn Galley* FontsView.layout_no_wrap(&self, String text, FontId font_id, Color32 color)
	=> self.layout(text, font_id, color, float::inf);

<*
 Like `layout`, made for when you want to pick a color for the text later (uses `color32::PLACEHOLDER`).

 The implementation uses memoization so repeated calls are cheap.
*>
fn Galley* FontsView.layout_delayed_color(&self, String text, FontId font_id, float wrap_width)
	=> self.layout(text, font_id, color32::PLACEHOLDER, wrap_width);

<* Constructors of `ViewportKey` (Rust: `ViewportKey::...`). *>
module epaint::viewport_key;
import epaint;

<* Create a stable cache key for an independently rendered viewport (Rust: `ViewportKey::new`). *>
fn ViewportKey new(ulong value) => { value };
<* Rust: `ViewportKey::default()`. *>
fn ViewportKey default_() => { 0 };

<* Constructors of `Fonts` (Rust: `Fonts::...`). *>
module epaint::fonts;
import epaint, std::math @norecurse;

<*
 Create a new Fonts for text layout, taking over `definitions` (Rust: `Fonts::new`). Expensive: create one and reuse it.
 Everything the Fonts allocates (atlas, faces, chains, glyph and galley caches) comes from `allocator`.
*>
fn Fonts new(TextOptions options, FontDefinitions definitions, Allocator allocator = mem)
{
	Fonts f = { .definitions_ = definitions, .pixels_per_point = 1.0f, .allocator = allocator };
	f.atlas = texture_atlas::new({ math::min(options.max_texture_side, (sz)16 * 1024), 32 }, options, allocator);
	f.fonts.init(allocator);
	f.faces.init(allocator);
	f.families.init(allocator);
	f.font_providers.init(allocator);
	f.discovered.init(allocator);
	f.glyph_rasterizers.init(allocator);
	f.galley_caches.init(allocator);
	return f;
}
