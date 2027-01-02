<*
 epaint::text types (Rust: `epaint/src/text/text_layout_types.rs`): LayoutJob (what to lay out),
 TextFormat, TextWrapping, and Galley (the laid out result) with its rows, glyphs and cursor queries.

 Memory: a LayoutJob's `sections` list owns its allocator (passed to `init` / the `layout_job::` constructors);
 `append` concatenates the text with that same allocator, after which the job owns its text (`owns_text`) and
 `LayoutJob.free` releases it. A job built on an arena / the frame allocator need not be freed. Galleys, their rows, glyphs and meshes are all
 allocated with the allocator passed to `Fonts.layout_job` (normally the frame allocator / tmem).
*>
module epaint;
import emath, ecolor, std::collections::list, std::math @norecurse, std::core::string;

// ---------------------------------------------------------------------------
// Hashing helper (Rust: `impl Hash`)

<* FNV-1a hasher used by the `hash` methods of the text types. *>
struct TextHasher @private
{
	ulong h;
}

<* A `TextHasher` in its initial state (the FNV-1a offset basis). *>
const TextHasher TEXT_HASHER_INIT @private = { 0xcbf29ce484222325 };
<* Internal: hash one byte. *>
fn void TextHasher.byte(&self, char b)
{
	self.h ^= b;
	self.h *= 0x100000001b3;
}
<* Internal: hash a 64-bit value. *>
fn void TextHasher.u64(&self, ulong v)
{
	for (int i = 0; i < 8; i++) self.byte((char)(v >> (i * 8)));
}
<* Like Rust's `OrderedFloat`: -0 == +0 and all NaNs hash the same. *>
fn void TextHasher.f32(&self, float f)
{
	if (f == 0.0f) f = 0.0f;
	if (f != f) f = float::nan;
	self.u64(bitcast(f, uint));
}
<* Internal: hash a byte slice. *>
fn void TextHasher.bytes(&self, char[] b)
{
	self.u64((ulong)b.len);
	foreach (c : b) self.byte(c);
}
<* Internal: hash a stroke. *>
fn void TextHasher.stroke(&self, Stroke s)
{
	self.f32(s.width);
	self.u64(bitcast(s.color, uint));
}

// ---------------------------------------------------------------------------
// LayoutJob

<*
 Describes the task of laying out text (Rust: `LayoutJob`).

 This supports mixing different fonts, color and formats (underline etc).

 Pass this to `Fonts.layout_job` (or `FontsView.layout_job`).
 Create with `init` (Rust: `LayoutJob::default`) or the `layout_job::` constructors.

 Example:
 ```
 LayoutJob job;
 job.init(tmem);
 TextFormat format = text_format::simple(font_id::new(14.0f, font_family::PROPORTIONAL), color32::WHITE);
 job.append("Hello ", 0.0f, format);
 format = text_format::simple(font_id::new(14.0f, font_family::MONOSPACE), color32::BLACK);
 job.append("World!", 0.0f, format);
 ```
*>
struct LayoutJob
{
	<* The complete text of this job, referenced by `LayoutSection`. *>
	String text;
	<*
	 The different sections, which can have different fonts, colors, etc.

	 Invariant: the sections are ordered by their `byte_range`, and together cover the whole of `text` with no gaps
	 and no overlaps. That is: the first section starts at byte 0, the last section ends at `text.len`,
	 and each section starts exactly where the previous one ended. This is checked by `debug_sanity_check`.
	*>
	List{LayoutSection} sections;
	<* Controls the text wrapping and elision. *>
	TextWrapping wrap;
	<*
	 The first row must be at least this high.
	 This is in case we lay out text that is the continuation of some earlier text (sharing the same row),
	 in which case this will be the height of the earlier text. In other cases, set this to `0.0`.
	*>
	float first_row_min_height;
	<*
	 If `true`, all `\n` characters will result in a new paragraph, starting on a new row.

	 If `false`, all `\n` characters will be ignored and show up as the `.notdef` glyph ("tofu").

	 Default: `true`.
	*>
	bool break_on_newline;
	<* How to horizontally align the text (`Align` MIN = left, CENTER, MAX = right). *>
	Align halign;
	<* Justify text so that word-wrapped rows fill the whole `TextWrapping.max_width`. *>
	bool justify;
	<* Round output sizes using GUI rounding, to avoid rounding errors in layout code. Default: `true`. *>
	bool round_output_to_gui;
	<*
	 If `false` (default), trailing whitespace is ignored when computing horizontal alignment (`halign`).
	 This is desirable for labels so that e.g. "Hello " centers the same as "Hello".

	 If `true`, trailing whitespace is included in the row width used for alignment.
	 This is desirable for text editors where the user expects to see their spaces.
	*>
	bool keep_trailing_whitespace;
	<*
	 C3: `text` was allocated from the sections' allocator (by `append` or `clone`), so the job frees it on growth and
	 in `free`. False when `text` is borrowed (the `layout_job::` constructors reference the caller's string).
	*>
	bool owns_text;
}

<* Prepare an empty job with the default settings (Rust: `LayoutJob::default`). The allocator is used for sections and appended text. *>
fn void LayoutJob.init(&self, Allocator allocator)
{
	*self = { .wrap = text_wrapping::DEFAULT, .break_on_newline = true, .halign = MIN, .round_output_to_gui = true };
	self.sections.init(allocator);
}

<* Free the sections list, and the text if the job owns it (see `owns_text`). *>
fn void LayoutJob.free(&self)
{
	if (self.owns_text && self.sections.allocator) self.text.free(self.sections.allocator);
	self.text = "";
	self.owns_text = false;
	self.sections.free();
}

<* A deep copy: text and sections are copied with `allocator`, which also becomes the copy's allocator (Rust: `Clone`). *>
fn LayoutJob LayoutJob.clone(&self, Allocator allocator)
{
	LayoutJob job = *self;
	job.text = self.text.copy(allocator);
	job.owns_text = true;
	job.sections = {};
	job.sections.init(allocator, self.sections.len());
	foreach (&s : self.sections) job.sections.push(*s);
	return job;
}

<*
 Clear the text and sections while preserving the layout settings (Rust: `LayoutJob::clear`).
 An owned text buffer is kept (empty) and released by the next `append` or `free`.
*>
fn void LayoutJob.clear(&self)
{
	self.text = self.text[:0];
	self.sections.clear();
}

<* True if the job has no sections (Rust: `LayoutJob::is_empty`). *>
fn bool LayoutJob.is_empty(&self) => self.sections.len() == 0;

<*
 Helper for adding a new section when building a `LayoutJob` (Rust: `LayoutJob::append`).
 The text is concatenated using the sections' allocator (a zero-initialized job uses `tmem` for both), and the
 job then owns it: the previous buffer is released if it was owned, and `free` releases the new one.

 If the appended text has the same `TextFormat` as the last section and no `leading_space`,
 it is merged into that section instead of adding a new one.
 This keeps the section count down and lets kerning work across the appended text,
 since shaping is done per `LayoutSection`.
*>
fn void LayoutJob.append(&self, String text, float leading_space, TextFormat format)
{
	if (!self.sections.allocator) self.sections.init(tmem);
	Allocator allocator = self.sections.allocator;
	sz start = self.text.len;
	String old = self.text;
	self.text = old.len ? old.concat(allocator, text) : text.copy(allocator);
	if (self.owns_text) old.free(allocator);
	self.owns_text = true;
	ByteRange byte_range = { (ByteIndex)start, (ByteIndex)self.text.len };
	if (leading_space == 0.0f && self.sections.len() > 0)
	{
		LayoutSection* last = &self.sections[self.sections.len() - 1];
		if (last.format == format)
		{
			last.byte_range.end = byte_range.end;
			return;
		}
	}
	LayoutSection section = layout_section::new(byte_range, format);
	section.leading_space = leading_space;
	self.sections.push(section);
}

<*
 The `TextFormat` of the section containing the character starting at the given byte index
 (Rust: `LayoutJob::format_at_byte`).

 If the index is past the end, the format of the last section is returned.

 The job must have at least one section (Rust panics otherwise).
 Assumes `sections` are ordered by increasing `byte_range` (as produced by `append`).
 @require self.sections.len() > 0 : "LayoutJob has no sections"
*>
fn TextFormat* LayoutJob.format_at_byte(&self, ByteIndex byte_idx)
{
	self.debug_sanity_check();
	// partition_point: first section whose end > byte_idx
	sz lo = 0;
	sz hi = self.sections.len();
	while (lo < hi)
	{
		sz mid = (lo + hi) / 2;
		if (self.sections[mid].byte_range.end <= byte_idx) { lo = mid + 1; } else { hi = mid; }
	}
	if (lo >= self.sections.len()) lo = self.sections.len() - 1;
	return &self.sections[lo].format;
}

<*
 Check the `sections` invariant: ordered, covering the whole text with no gaps and no overlaps
 (Rust: `LayoutJob::debug_sanity_check`). Only does anything in safe (debug) builds.
*>
fn void LayoutJob.debug_sanity_check(&self)
{
	$if env::COMPILER_SAFE_MODE:
		if (self.sections.len() == 0)
		{
			assert(self.text.len == 0, "LayoutJob has text but no sections: %s", self.text);
			return;
		}
		assert(self.sections[0].byte_range.start == 0, "First LayoutSection must start at byte 0");
		assert((sz)self.sections[self.sections.len() - 1].byte_range.end == self.text.len, "Last LayoutSection must end at the end of the text");
		foreach (i, &s : self.sections)
		{
			assert(s.byte_range.start <= s.byte_range.end, "LayoutSection has a reversed byte_range");
			if (i > 0) assert(self.sections[i - 1].byte_range.end == s.byte_range.start, "LayoutSections must be ordered with no gaps and no overlaps");
		}
	$endif
}

<*
 The height of the tallest font used in the job (Rust: `LayoutJob::font_height`, which takes a `FontsView`).

 The value is rounded to `GUI_ROUNDING`.
*>
fn float LayoutJob.font_height(&self, Fonts* fonts)
{
	float max_height = 0.0f;
	foreach (&section : self.sections) max_height = math::max(max_height, fonts.row_height(section.format.font_id));
	return max_height;
}

<* The wrap width, with a small margin when rounding output to the GUI grid (Rust: `LayoutJob::effective_wrap_width`). *>
fn float LayoutJob.effective_wrap_width(&self)
{
	// On a previous pass we may have rounded down by at most 0.5 and reported that as a width.
	// egui may then set that width as the max width for subsequent frames: we must not wrap earlier.
	return self.round_output_to_gui ? self.wrap.max_width + 0.5f : self.wrap.max_width;
}

<* Equality of all fields (Rust: `==`). *>
fn bool LayoutJob.eq(&self, LayoutJob* o)
{
	if (self.text != o.text || self.sections.len() != o.sections.len()) return false;
	foreach (i, &s : self.sections) if (!s.eq(&o.sections[i])) return false;
	return self.wrap == o.wrap && self.first_row_min_height == o.first_row_min_height
		&& self.break_on_newline == o.break_on_newline && self.halign == o.halign && self.justify == o.justify
		&& self.round_output_to_gui == o.round_output_to_gui && self.keep_trailing_whitespace == o.keep_trailing_whitespace;
}

<* 64-bit hash of all fields, e.g. for galley caching (Rust: `impl Hash for LayoutJob`). *>
fn ulong LayoutJob.hash(&self)
{
	TextHasher h = TEXT_HASHER_INIT;
	h.bytes(self.text);
	h.u64((ulong)self.sections.len());
	foreach (&s : self.sections) h.u64(s.hash());
	h.u64(self.wrap.hash());
	h.f32(self.first_row_min_height);
	h.byte((char)self.break_on_newline);
	h.byte((char)self.halign.ordinal);
	h.byte((char)self.justify);
	h.byte((char)self.round_output_to_gui);
	h.byte((char)self.keep_trailing_whitespace);
	return h.h;
}

// ---------------------------------------------------------------------------
// LayoutSection

<*
 A contiguous range of `LayoutJob.text` that shares the same `TextFormat` (Rust: `LayoutSection`).

 The sections of a `LayoutJob` are ordered and together cover the whole text with no gaps and no overlaps.
 See `LayoutJob.sections` for the full invariant.

 Text is shaped on a per-section basis: each section is an independent shaping run.
 This means kerning (and ligatures, not supported here) is only correct within a single section,
 and not across the boundary between two adjacent sections.
 For this reason `LayoutJob.append` merges consecutive sections when possible.
*>
struct LayoutSection
{
	<* Can be used for first row indentation. *>
	float leading_space;
	<*
	 Where the rows that a paragraph wraps onto start, in points.

	 Use it for a hanging indent, e.g. so the wrapped rows of a list item line up with the text after its bullet
	 instead of with the bullet.

	 The value of the section that holds the first character of a paragraph applies to that whole paragraph.
	 The first row of a paragraph is never indented by it: use `leading_space` for that.

	 Only applies to left-aligned text that is neither justified nor centered.
	*>
	float wrap_indent;
	<* Range into `LayoutJob.text`. *>
	ByteRange byte_range;
	<* How to format the text in this section (font, color, etc). *>
	TextFormat format;
}

<* Equality (Rust: `==`). *>
fn bool LayoutSection.eq(&self, LayoutSection* o)
	=> self.leading_space == o.leading_space && self.wrap_indent == o.wrap_indent && self.byte_range == o.byte_range && self.format == o.format;

<* 64-bit hash (Rust: `impl Hash for LayoutSection`). *>
fn ulong LayoutSection.hash(&self)
{
	TextHasher h = TEXT_HASHER_INIT;
	h.f32(self.leading_space);
	h.f32(self.wrap_indent);
	h.u64((ulong)self.byte_range.start);
	h.u64((ulong)self.byte_range.end);
	h.u64(self.format.hash());
	return h.h;
}

// ---------------------------------------------------------------------------
// Tag, IntoTag, VariationCoords

<* A 4-byte OpenType tag, e.g. a font variation axis like "wght" (Rust: `font_types::Tag`, re-exported). *>
struct Tag
{
	<* The four bytes of the tag. *>
	char[4] value;
}

<* The tag as a big-endian `uint` (Rust: `Tag::to_u32`). *>
fn uint Tag.to_u32(self) => (uint)self.value[0] << 24 | (uint)self.value[1] << 16 | (uint)self.value[2] << 8 | (uint)self.value[3];
<* Equality (Rust: `==`). *>
fn bool Tag.eq(self, Tag o) @operator(==) => self.to_u32() == o.to_u32();

<* A (tag, coordinate) pair of `VariationCoords` (Rust: the tuple `(Tag, f32)`). *>
struct TagCoord
{
	<* The axis tag, e.g. "wght". *>
	Tag tag;
	<* The coordinate (value) along that axis. *>
	float coord;
}

<* Maximum number of coordinates a `VariationCoords` holds (Rust uses a growable `SmallVec`). *>
const VARIATION_COORDS_CAPACITY = 8;

<*
 List of font variation coordinates by axis tag (Rust: `VariationCoords`). If more than one coordinate for a given axis
 is provided, the last one added is used. Stored inline (up to `VARIATION_COORDS_CAPACITY`) so `TextFormat` stays a
 plain value; zero-initialized = empty (Rust: `Default`), nothing to free.
*>
struct VariationCoords
{
	<* Inline storage; only the first `len` are used. *>
	TagCoord[VARIATION_COORDS_CAPACITY] items;
	<* Number of coordinates in use. *>
	sz len;
}

<* The coordinates as a slice (Rust: `AsRef<[(Tag, f32)]>`). *>
fn TagCoord[] VariationCoords.as_ref(&self) => self.items[:self.len];
<* The coordinates as a mutable slice (Rust: `AsMut<[(Tag, f32)]>`). *>
fn TagCoord[] VariationCoords.as_mut(&self) => self.items[:self.len];

<*
 Add a variation coordinate to the list (Rust: `VariationCoords::push`). `tag` is anything `tag::into_tag` accepts.
 @require self.len < VARIATION_COORDS_CAPACITY : "VariationCoords is full"
*>
macro void VariationCoords.push(&self, tag, float coord)
{
	self.items[self.len++] = { tag::into_tag(tag), coord };
}

<*
 Remove the coordinate at the given index (Rust: `VariationCoords::remove`).
 @require index < self.len
*>
fn void VariationCoords.remove(&self, sz index)
{
	for (sz i = index; i + 1 < self.len; i++) self.items[i] = self.items[i + 1];
	self.len--;
}

<* Remove all coordinates (Rust: `VariationCoords::clear`). *>
fn void VariationCoords.clear(&self) => self.len = 0;

<* Equality (Rust: `==`). *>
fn bool VariationCoords.eq(&self, VariationCoords* o)
{
	if (self.len != o.len) return false;
	for (sz i = 0; i < self.len; i++)
	{
		if (self.items[i].tag != o.items[i].tag || self.items[i].coord != o.items[i].coord) return false;
	}
	return true;
}

<* 64-bit hash (Rust: `impl Hash for VariationCoords`). *>
fn ulong VariationCoords.hash(&self)
{
	TextHasher h = TEXT_HASHER_INIT;
	h.u64((ulong)self.len);
	foreach (tc : self.as_ref())
	{
		h.u64(tc.tag.to_u32());
		h.f32(tc.coord);
	}
	return h.h;
}

// ---------------------------------------------------------------------------
// TextFormat

<* Formatting option for a section of text (Rust: `TextFormat`). Default: `text_format::DEFAULT`. *>
struct TextFormat
{
	<* Which font and size to use. *>
	FontId font_id;
	<*
	 Extra spacing between letters, in points.

	 Default: 0.0.
	*>
	float extra_letter_spacing;
	<*
	 Explicit line height of the text in points.

	 This is the distance between the bottom row of two subsequent lines of text.

	 If 0 (the default; Rust: `None`), the line height is determined by the font.

	 If the line height differs from the height of the font, the text is vertically centered within the line height
	 (like in CSS), regardless of `valign`.

	 For even text it is recommended you round this to an even number of pixels.
	*>
	float line_height;
	<* Text color. *>
	Color32 color;
	<* Background color. The background covers the font, not `line_height`. *>
	Color32 background;
	<*
	 Amount to expand background fill by.

	 This does not affect the layout, so the background may overlap neighboring text.

	 Default: 1.0
	*>
	float expand_bg;
	<*
	 Inner margin of the `background`: the space between the text and the edges of the background.
	 A positive margin makes the background bigger than the text.

	 The left and right margins take up space in the layout, so the background never overlaps neighboring text.
	 The top and bottom margins are only visual: they do not affect the layout, since that would change the row height.
	 Use negative top and bottom margins to keep the backgrounds of adjacent rows apart.

	 This is applied in addition to `expand_bg`.

	 Default: zero.
	*>
	Margin background_margin;
	<*
	 Corner radius of the `background`.

	 Default: zero.
	*>
	CornerRadius background_corner_radius;
	<*
	 Outline of the `background`, painted inside its edge.

	 Default: none.
	*>
	Stroke background_stroke;
	<* Font variation coordinates. They take precedence over `FontTweak.coords`. Stored only: no variable fonts here. *>
	VariationCoords coords;
	<* Slant the glyphs. *>
	bool italics;
	<* Underline, at the bottom of the font, not of `line_height`. *>
	Stroke underline;
	<* Strikethrough, at the middle of the font, not of `line_height`. *>
	Stroke strikethrough;
	<*
	 If you use a small font and TOP (`Align.MIN`) you can get the effect of raised text.

	 If you use a small font and BOTTOM (`Align.MAX`) you get the effect of a subscript.

	 If you use `Align.CENTER`, you get text that is centered around a common center-line, which is nice when
	 mixing emojis and normal text in e.g. a button.

	 The alignment is applied to the difference between the height of the row and the `line_height` of this section.
	 Any extra space from an explicit `line_height` is always split evenly above and below the text.

	 Default: `Align.MAX` (bottom).
	*>
	Align valign;
}

<* Equality (Rust: `==`). *>
fn bool TextFormat.eq(self, TextFormat o) @operator(==)
{
	return self.font_id.eq(o.font_id) && self.extra_letter_spacing == o.extra_letter_spacing && self.line_height == o.line_height
		&& self.color.same_as(o.color) && self.background.same_as(o.background) && self.expand_bg == o.expand_bg
		&& self.background_margin.eq(o.background_margin)
		&& self.background_corner_radius.eq(o.background_corner_radius)
		&& self.background_stroke.eq(o.background_stroke) && self.coords.eq(&o.coords) && self.italics == o.italics
		&& self.underline.eq(o.underline) && self.strikethrough.eq(o.strikethrough) && self.valign == o.valign;
}

<* 64-bit hash (Rust: `impl Hash for TextFormat`). *>
fn ulong TextFormat.hash(&self)
{
	TextHasher h = TEXT_HASHER_INIT;
	h.u64(self.font_id.hash());
	h.f32(self.extra_letter_spacing);
	if (self.line_height != 0.0f) h.f32(self.line_height);
	h.u64(bitcast(self.color, uint));
	h.u64(bitcast(self.background, uint));
	h.f32(self.expand_bg);
	h.f32((float)self.background_margin.left);
	h.f32((float)self.background_margin.right);
	h.f32((float)self.background_margin.top);
	h.f32((float)self.background_margin.bottom);
	h.f32((float)self.background_corner_radius.nw);
	h.f32((float)self.background_corner_radius.ne);
	h.f32((float)self.background_corner_radius.sw);
	h.f32((float)self.background_corner_radius.se);
	h.stroke(self.background_stroke);
	h.u64(self.coords.hash());
	h.byte((char)self.italics);
	h.stroke(self.underline);
	h.stroke(self.strikethrough);
	h.byte((char)self.valign.ordinal);
	return h.h;
}

// ---------------------------------------------------------------------------
// TextWrapMode / TextWrapping

<* How to wrap and elide text; a short form of `TextWrapping` for high-level APIs (Rust: `TextWrapMode`). *>
enum TextWrapMode : char
{
	<* The text should expand the `Ui` size when reaching its boundary. *>
	EXTEND,
	<* The text should wrap to the next line when reaching the `Ui` boundary. *>
	WRAP,
	<*
	 The text should be elided using "…" when reaching the `Ui` boundary.

	 Note that using `TextWrapping` and `LayoutJob` offers more control over the elision.
	*>
	TRUNCATE,
}

<*
 Controls the text wrapping and elision of a `LayoutJob` (Rust: `TextWrapping`). Default: `text_wrapping::DEFAULT`.
*>
struct TextWrapping
{
	<*
	 Wrap text so that no row is wider than this.

	 If you would rather truncate text that doesn't fit, set `max_rows` to `1`.

	 Set `max_width` to `float::inf` to turn off wrapping and elision.

	 Note that `\n` always produces a new row if `LayoutJob.break_on_newline` is `true`.
	*>
	float max_width;
	<*
	 Maximum amount of rows the text galley should have.

	 If this limit is reached, text will be truncated and `overflow_character` appended to the final row.
	 You can detect this by checking `Galley.elided`.

	 If set to `0`, no text will be outputted.

	 If set to `1`, a single row will be outputted, eliding the text after `max_width` is reached.
	 When you set `max_rows = 1`, it is recommended you also set `break_anywhere` to `true`.

	 Default value: `sz::max`.
	*>
	sz max_rows;
	<*
	 If `true`: Allow breaking between any characters.
	 If `false` (default): prefer breaking between words, etc.

	 NOTE: Due to limitations in the current implementation, when truncating text using `max_rows` the text may be
	 truncated in the middle of a word even if `break_anywhere` is `false`.
	 Therefore it is recommended to set `break_anywhere` to `true` whenever `max_rows` is set to `1`.
	*>
	bool break_anywhere;
	<*
	 Character to use to represent elided text.

	 The default is `…`.

	 If 0 (Rust: `None`), no character will be used (but the text will still be elided).
	*>
	uint overflow_character;
}

<* Equality (Rust: `==`). *>
fn bool TextWrapping.eq(self, TextWrapping o) @operator(==)
	=> self.max_width == o.max_width && self.max_rows == o.max_rows && self.break_anywhere == o.break_anywhere && self.overflow_character == o.overflow_character;

<* 64-bit hash (Rust: `impl Hash for TextWrapping`). *>
fn ulong TextWrapping.hash(self)
{
	TextHasher h = TEXT_HASHER_INIT;
	h.f32(self.max_width);
	h.u64((ulong)self.max_rows);
	h.byte((char)self.break_anywhere);
	h.u64(self.overflow_character);
	return h.h;
}

// ---------------------------------------------------------------------------
// UvRect

<*
 Where a glyph ended up in the font atlas, in UV coordinates, and how to place it (Rust: `epaint::text::UvRect`).
*>
struct UvRect
{
	<* X/Y offset for nice rendering (unit: points). *>
	Vec2 offset;
	<* Screen size (in points) of this glyph. Note that the height is different from the font height. *>
	Vec2 size;
	<* Top left corner UV in texture (texels). *>
	ushort[<2>] min;
	<* Bottom right corner (exclusive, texels). *>
	ushort[<2>] max;
}

<* True if the glyph has no pixels (Rust: `UvRect::is_nothing`). *>
fn bool UvRect.is_nothing(&self) => self.min == self.max;

// ---------------------------------------------------------------------------
// Galley, PlacedRow, Row, RowVisuals, Glyph

<*
 Text that has been laid out, ready for painting (Rust: `Galley`).

 You can create a Galley using `Fonts.layout_job` (or `FontsView.layout_job`).

 It needs to be recreated if the underlying font atlas texture changes, which happens under these conditions:
 - `pixels_per_point` or `max_texture_side` change. These parameters are set in `Fonts.begin_pass`.
   When using egui they can change at any time.
 - The atlas has become full. This can happen any time a new glyph is added to the atlas,
   which in turn can happen any time new text is laid out.

 The name comes from typography, where a "galley" is a metal tray containing a column of set type,
 usually the size of a page of text.

 `intrinsic_size_` is Rust's `pub(crate)` field: read it through `intrinsic_size()`.
 Rust also lets a Galley deref to its `&str`: use `text()`.
*>
struct Galley
{
	<*
	 The job that this galley is the result of (Rust: `Arc<LayoutJob>`).
	 Contains the original string and style sections.
	*>
	LayoutJob job;
	<*
	 Rows of text, from top to bottom, and their offsets.

	 The number of characters in all rows sum up to the character count of `job.text` unless `elided` is `true`.

	 Note that a paragraph (a piece of text separated with `\n`) can be split up into multiple rows.
	*>
	List{PlacedRow} rows;
	<* Set to true if the text was truncated due to `TextWrapping.max_rows`. *>
	bool elided;
	<*
	 Bounding rect.

	 `rect.min.y` is always 0.0.

	 With `LayoutJob.halign`:
	 * `Align.MIN` (left): `rect.min.x == 0.0`
	 * `Align.CENTER`: `rect.center().x == 0.0`
	 * `Align.MAX` (right): `rect.max.x == 0.0`
	*>
	Rect rect;
	<* Tight bounding box around all the meshes in all the rows. Can be used for culling. *>
	Rect mesh_bounds;
	<* Total number of vertices in all the row meshes. *>
	sz num_vertices;
	<* Total number of indices in all the row meshes. *>
	sz num_indices;
	<*
	 The number of physical pixels for each logical point.
	 Since this affects the layout, we keep track of it so that we can warn if this has changed once we get to
	 tessellation.
	*>
	float pixels_per_point;
	<* Unrounded intrinsic size, see `intrinsic_size()`. *>
	Vec2 intrinsic_size_;
}

<*
 A `Row` with its position in the galley (Rust: `PlacedRow`, which derefs to its `Row` (an `Arc<Row>`):
 here the row is an inline member, so its fields and methods are reachable directly).
*>
struct PlacedRow
{
	<* The underlying unpositioned `Row`. *>
	inline Row row;
	<*
	 The position of this `Row` relative to the galley.

	 This is rounded to the closest pixel in order to produce crisp, pixel-perfect text.
	*>
	Pos2 pos;
	<*
	 If true, this PlacedRow came from a paragraph ending with a `\n`.
	 The `\n` itself is omitted from the row's `glyphs`.
	 A `\n` in the input text always creates a new PlacedRow below it,
	 so that text that ends with `\n` has an empty PlacedRow last.
	 This also implies that the last PlacedRow in a `Galley` always has `ends_with_newline == false`.
	*>
	bool ends_with_newline;
}

<*
 A row of glyphs (Rust: `Row`). Glyph positions are relative to the row.
 `section_index_at_start` is Rust's `pub(crate)` field, only used during layout.
*>
struct Row
{
	<*
	 This is included in case there are no glyphs.

	 Rust's `pub(crate)` field, only used during layout.
	*>
	uint section_index_at_start;
	<* One for each `char`. *>
	List{Glyph} glyphs;
	<* Logical size based on font heights etc. Includes leading and trailing whitespace. *>
	Vec2 size;
	<* The mesh, ready to be rendered. *>
	RowVisuals visuals;
}

<* The tessellated output of a row (Rust: `RowVisuals`). Default: `row_visuals::DEFAULT`. *>
struct RowVisuals
{
	<*
	 The tessellated text, using non-normalized (texel) UV coordinates.
	 That is, you need to divide the uv coordinates by the texture size.
	*>
	Mesh mesh;
	<*
	 Bounds of the mesh, and can be used for culling.
	 Does NOT include leading or trailing whitespace glyphs!!
	*>
	Rect mesh_bounds;
	<*
	 The number of triangle indices added before the first glyph triangle.

	 This can be used to insert more triangles after the background but before the glyphs,
	 i.e. for text selection visualization.
	*>
	sz glyph_index_start;
	<*
	 The range `{ start, end }` of vertices in the mesh that contain glyphs
	 (as opposed to background, underlines, strikethrough, etc).

	 The glyph vertices come after backgrounds (if any), but before any underlines and strikethrough.
	*>
	sz[2] glyph_vertex_range;
}

<* A positioned glyph in a `Row` (Rust: `Glyph`). *>
struct Glyph
{
	<* The character (unicode codepoint) this glyph represents. *>
	uint chr;
	<*
	 Baseline position, relative to the row.
	 Logical position: `pos.y` is the same for all chars of the same `TextFormat`.
	*>
	Pos2 pos;
	<* Logical width of the glyph. *>
	float advance_width;
	<*
	 Height of this row of text.

	 Usually same as `font_height`, unless explicitly overridden by `TextFormat.line_height`.
	*>
	float line_height;
	<* The ascent of this font. *>
	float font_ascent;
	<* The row/line height of this font. *>
	float font_height;
	<* The ascent of the sub-font within the font (`FontFace`). *>
	float font_face_ascent;
	<* The row/line height of the sub-font within the font (`FontFace`). *>
	float font_face_height;
	<* Position and size of the glyph in the font texture, in texels. *>
	UvRect uv_rect;
	<* Whether this glyph carries its own color, e.g. a color emoji. *>
	bool is_color;
	<*
	 Index into `LayoutJob.sections`. Decides color etc.

	 Rust's `pub(crate)` field, only used during layout.
	*>
	uint section_index;
	<* Which is our first vertex in `RowVisuals.mesh`. *>
	uint first_vertex;
}

<* Advance width by line height (Rust: `Glyph::size`). *>
fn Vec2 Glyph.size(&self) => { self.advance_width, self.line_height };
<* Right edge of the glyph's advance (Rust: `Glyph::max_x`). *>
fn float Glyph.max_x(&self) => self.pos.x + self.advance_width;
<* Same y range for all characters with the same format (Rust: `Glyph::logical_rect`). *>
fn Rect Glyph.logical_rect(&self) => rect::from_min_size(self.pos - (Vec2){ 0, self.font_ascent }, self.size());
<*
 The rect of the font around this glyph, from the top to the bottom of the font (Rust: `Glyph::font_rect`).

 Unlike `logical_rect`, the height of this rect ignores `TextFormat.line_height`.
*>
fn Rect Glyph.font_rect(&self) => rect::from_min_size(self.pos - (Vec2){ 0, self.font_ascent }, { self.advance_width, self.font_height });

<*
 The text on this row, excluding the implicit `\n` if any (Rust: `Row::text`). A single allocation from
 `allocator` (even when empty) that the caller frees with `text.free(allocator)`.
*>
fn String Row.text(&self, Allocator allocator)
{
	DString s;
	s.init(tmem, self.glyphs.len() + 1);
	foreach (&g : self.glyphs) s.append_char32(g.chr);
	return s.str_view().copy(allocator);
}

<* Excludes the implicit `\n` after the row, if any (Rust: `Row::char_count_excluding_newline`). *>
fn CharIndex Row.char_count_excluding_newline(&self) => (CharIndex)self.glyphs.len();

<* Closest char at the desired x coordinate in row-relative coordinates, in `[0, char_count_excluding_newline()]` (Rust: `Row::char_at`). *>
fn CharIndex Row.char_at(&self, float desired_x)
{
	foreach (i, &glyph : self.glyphs)
	{
		if (desired_x < glyph.logical_rect().center().x) return (CharIndex)i;
	}
	return self.char_count_excluding_newline();
}

<* Row-relative x of the cursor before `column` (Rust: `Row::x_offset`). *>
fn float Row.x_offset(&self, CharIndex column)
{
	if ((sz)column < self.glyphs.len()) return self.glyphs[(sz)column].pos.x;
	return self.size.x;
}

<* Height of the row (Rust: `Row::height`). *>
fn float Row.height(&self) => self.size.y;

<*
 Logical bounding rectangle based on font heights etc. (Rust: `PlacedRow::rect`).

 This includes the `LayoutSection.leading_space`.
*>
fn Rect PlacedRow.rect(&self) => rect::from_min_size(self.pos, self.size);

<* Like `rect` but excluding the `LayoutSection.leading_space` (Rust: `PlacedRow::rect_without_leading_space`). *>
fn Rect PlacedRow.rect_without_leading_space(&self)
{
	float x = self.pos.x + (self.glyphs.len() > 0 ? self.glyphs[0].pos.x : 0.0f);
	float right = self.pos.x + self.size.x;
	return rect::from_min_max({ x, self.pos.y }, { right, self.pos.y + self.size.y });
}

<* Top of the row (Rust: `PlacedRow::min_y`). *>
fn float PlacedRow.min_y(&self) => self.rect().min.y;
<* Bottom of the row (Rust: `PlacedRow::max_y`). *>
fn float PlacedRow.max_y(&self) => self.rect().max.y;
<* Includes the implicit `\n` after the row, if any (Rust: `PlacedRow::char_count_including_newline`). *>
fn CharIndex PlacedRow.char_count_including_newline(&self) => (CharIndex)(self.glyphs.len() + (self.ends_with_newline ? 1 : 0));

<* True if the job has no sections (Rust: `Galley::is_empty`). *>
fn bool Galley.is_empty(&self) => self.job.is_empty();
<* The full, non-elided text of the input job (Rust: `Galley::text`). *>
fn String Galley.text(&self) => self.job.text;
<* Size of the bounding rect (Rust: `Galley::size`). *>
fn Vec2 Galley.size(&self) => self.rect.size();

<* The size a non-wrapped, non-truncated, non-justified version of the text would have (Rust: `Galley::intrinsic_size`). *>
fn Vec2 Galley.intrinsic_size(&self) => self.job.round_output_to_gui ? self.intrinsic_size_.round_ui() : self.intrinsic_size_;

<* Round row sizes and the bounding rect to the GUI grid (Rust: `pub(crate) Galley::round_output_to_gui`). *>
fn void Galley.round_output_to_gui(&self)
{
	foreach (&placed_row : self.rows) placed_row.size = placed_row.size.round_ui();
	Rect* rect = &self.rect;
	bool did_exceed_wrap_width_by_a_lot = rect.width() > self.job.wrap.max_width + 1.0f;
	*rect = rect.round_ui();
	if (!did_exceed_wrap_width_by_a_lot)
	{
		// Make sure we don't report being wider than the wrap width the user picked:
		rect.max.x = math::min(rect.max.x, rect.min.x + self.job.wrap.max_width).floor_ui();
	}
}

// ---------------------------------------------------------------------------
// Physical positions

<* Internal: the cursor rectangle at the end of the galley. *>
fn Rect Galley.end_pos(&self)
{
	if (self.rows.len() == 0) return rect::from_min_max({ 0, 0 }, { 0, 0 });
	PlacedRow* row = &self.rows[self.rows.len() - 1];
	float x = row.rect().max.x;
	return rect::from_min_max({ x, row.min_y() }, { x, row.max_y() });
}

<* A zero-width rect at the layout cursor (Rust: `Galley::pos_from_layout_cursor`). *>
fn Rect Galley.pos_from_layout_cursor(&self, LayoutCursor* layout_cursor)
{
	if (layout_cursor.row >= self.rows.len()) return self.end_pos();
	PlacedRow* row = &self.rows[layout_cursor.row];
	float x = row.x_offset(layout_cursor.column) + row.pos.x;
	return rect::from_min_max({ x, row.min_y() }, { x, row.max_y() });
}

<* A zero-width rect at the cursor (Rust: `Galley::pos_from_cursor`). *>
fn Rect Galley.pos_from_cursor(&self, CCursor cursor)
{
	LayoutCursor lc = self.layout_from_cursor(cursor);
	return self.pos_from_layout_cursor(&lc);
}

<*
 Cursor at the given position within the galley (Rust: `Galley::cursor_from_pos`).
 A position above the galley gives the start and below gives the end, for drag-selection.
*>
fn CCursor Galley.cursor_from_pos(&self, Vec2 pos)
{
	const float VMARGIN = 5.0f; // vertical margin around galley improves text selection UX
	if (self.rows.len() > 0 && pos.y < self.rows[0].min_y() - VMARGIN) return self.begin();
	if (self.rows.len() > 0 && self.rows[self.rows.len() - 1].max_y() + VMARGIN < pos.y) return self.end();

	float best_y_dist = float::inf;
	CCursor cursor;
	CharIndex ccursor_index = 0;
	foreach (&row : self.rows)
	{
		float min_y = row.min_y();
		float max_y = row.max_y();
		bool is_pos_within_row = min_y <= pos.y && pos.y <= max_y;
		float y_dist = math::min(math::abs(min_y - pos.y), math::abs(max_y - pos.y));
		if (is_pos_within_row || y_dist < best_y_dist)
		{
			best_y_dist = y_dist;
			// char_at is Row-relative, not PlacedRow-relative:
			CharIndex column = row.char_at(pos.x - row.pos.x);
			bool prefer_next_row = column < row.char_count_excluding_newline();
			cursor = { ccursor_index + column, prefer_next_row };
			if (is_pos_within_row) return cursor;
		}
		ccursor_index += row.char_count_including_newline();
	}
	return cursor;
}

// ---------------------------------------------------------------------------
// Cursor positions and conversions

<*
 Cursor to the first character (Rust: `Galley::begin`).

 This is the same as the zero-initialized `CCursor`.
*>
fn CCursor Galley.begin(&self) => {};

<* Cursor to one-past the last character (Rust: `Galley::end`). *>
fn CCursor Galley.end(&self)
{
	if (self.rows.len() == 0) return {};
	CCursor ccursor = { 0, true };
	foreach (&row : self.rows) ccursor.index += row.char_count_including_newline();
	return ccursor;
}

<* Row/column of a character cursor; the result is clamped (Rust: `Galley::layout_from_cursor`). *>
fn LayoutCursor Galley.layout_from_cursor(&self, CCursor cursor)
{
	bool prefer_next_row = cursor.prefer_next_row;
	CharIndex it = 0;
	foreach (row_nr, &row : self.rows)
	{
		CharIndex row_char_count = row.char_count_excluding_newline();
		if (it <= cursor.index && cursor.index <= it + row_char_count)
		{
			CharIndex column = cursor.index - it;
			bool select_next_row_instead = prefer_next_row && !row.ends_with_newline && column >= row_char_count;
			if (!select_next_row_instead) return { row_nr, column };
		}
		it += row.char_count_including_newline();
	}
	if (self.rows.len() == 0) return {};
	return { self.rows.len() - 1, self.rows[self.rows.len() - 1].char_count_including_newline() };
}

<* Character cursor of a row/column cursor (Rust: private `Galley::cursor_from_layout`). *>
fn CCursor Galley.cursor_from_layout(&self, LayoutCursor layout_cursor)
{
	if (layout_cursor.row >= self.rows.len()) return self.end();
	bool prefer_next_row = layout_cursor.column < self.rows[layout_cursor.row].char_count_excluding_newline();
	CCursor it = { 0, prefer_next_row };
	foreach (row_nr, &row : self.rows)
	{
		if (row_nr == layout_cursor.row)
		{
			it.index += math::min(layout_cursor.column, row.char_count_excluding_newline());
			return it;
		}
		it.index += row.char_count_including_newline();
	}
	return it;
}

<* One character to the left (Rust: `Galley::cursor_left_one_character`). *>
fn CCursor Galley.cursor_left_one_character(&self, CCursor* cursor)
{
	if (cursor.index == 0) return {};
	// Prefer the next row when navigating: putting the cursor at the start of a row is more often useful.
	return { cursor.index - 1, true };
}

<* One character to the right (Rust: `Galley::cursor_right_one_character`). *>
fn CCursor Galley.cursor_right_one_character(&self, CCursor* cursor)
	=> { math::min(cursor.index + 1, self.end().index), true };

<* Clamp the cursor to the galley (Rust: `Galley::clamp_cursor`). *>
fn CCursor Galley.clamp_cursor(&self, CCursor* cursor) => self.cursor_from_layout(self.layout_from_cursor(*cursor));

<*
 Cursor one row up, keeping the horizontal position (Rust: `Galley::cursor_up_one_row`).
 `h_pos` is Rust's `Option<f32>` in/out: on input NaN (or a null pointer) means `None` (use the cursor's x);
 on output it holds the x to keep for the next vertical move, or NaN for `None`.
*>
fn CCursor Galley.cursor_up_one_row(&self, CCursor* cursor, float* h_pos = null)
{
	LayoutCursor layout_cursor = self.layout_from_cursor(*cursor);
	float x = h_pos && *h_pos == *h_pos ? *h_pos : self.pos_from_layout_cursor(&layout_cursor).center().x;
	if (layout_cursor.row == 0)
	{
		if (h_pos) *h_pos = float::nan;
		return {};
	}
	sz new_row = layout_cursor.row - 1;
	CharIndex column = self.rows[new_row].char_at(x - self.rows[new_row].pos.x);
	if (h_pos) *h_pos = x;
	return self.cursor_from_layout({ new_row, column });
}

<*
 Cursor one row down, keeping the horizontal position (Rust: `Galley::cursor_down_one_row`).
 `h_pos` works as in `cursor_up_one_row`.
*>
fn CCursor Galley.cursor_down_one_row(&self, CCursor* cursor, float* h_pos = null)
{
	LayoutCursor layout_cursor = self.layout_from_cursor(*cursor);
	float x = h_pos && *h_pos == *h_pos ? *h_pos : self.pos_from_layout_cursor(&layout_cursor).center().x;
	if (layout_cursor.row + 1 < self.rows.len())
	{
		sz new_row = layout_cursor.row + 1;
		CharIndex column = self.rows[new_row].char_at(x - self.rows[new_row].pos.x);
		if (h_pos) *h_pos = x;
		return self.cursor_from_layout({ new_row, column });
	}
	if (h_pos) *h_pos = float::nan;
	return self.end();
}

<* Cursor at the start of the row holding `cursor` (Rust: `Galley::cursor_begin_of_row`). *>
fn CCursor Galley.cursor_begin_of_row(&self, CCursor* cursor)
{
	LayoutCursor layout_cursor = self.layout_from_cursor(*cursor);
	return self.cursor_from_layout({ layout_cursor.row, 0 });
}

<* Cursor at the end of the row holding `cursor` (Rust: `Galley::cursor_end_of_row`). An empty galley gives the start. *>
fn CCursor Galley.cursor_end_of_row(&self, CCursor* cursor)
{
	if (self.rows.len() == 0) return {};
	LayoutCursor layout_cursor = self.layout_from_cursor(*cursor);
	return self.cursor_from_layout({ layout_cursor.row, self.rows[layout_cursor.row].char_count_excluding_newline() });
}

<* Cursor at the start of the paragraph holding `cursor` (Rust: `Galley::cursor_begin_of_paragraph`). *>
fn CCursor Galley.cursor_begin_of_paragraph(&self, CCursor* cursor)
{
	LayoutCursor layout_cursor = self.layout_from_cursor(*cursor);
	layout_cursor.column = 0;
	while (layout_cursor.row > 0 && layout_cursor.row - 1 < self.rows.len() && !self.rows[layout_cursor.row - 1].ends_with_newline)
	{
		layout_cursor.row--;
	}
	return self.cursor_from_layout(layout_cursor);
}

<* Cursor at the end of the paragraph holding `cursor` (Rust: `Galley::cursor_end_of_paragraph`). An empty galley gives the start. *>
fn CCursor Galley.cursor_end_of_paragraph(&self, CCursor* cursor)
{
	if (self.rows.len() == 0) return {};
	LayoutCursor layout_cursor = self.layout_from_cursor(*cursor);
	while (true)
	{
		PlacedRow* row = &self.rows[layout_cursor.row];
		if (row.ends_with_newline || layout_cursor.row == self.rows.len() - 1)
		{
			layout_cursor.column = row.char_count_excluding_newline();
			break;
		}
		layout_cursor.row++;
	}
	return self.cursor_from_layout(layout_cursor);
}

// ---------------------------------------------------------------------------
// Constructor sub-modules

<* Constructors of `LayoutJob` (Rust: `LayoutJob::...`). The allocator is used for sections and appended text. *>
module epaint::layout_job;
import epaint, emath, ecolor, std::collections::list;

fn LayoutJob one_section(Allocator allocator, String text, TextFormat format) @private
{
	LayoutJob job;
	job.init(allocator);
	job.text = text;
	job.sections.push(layout_section::new(byte_range::full(text), format));
	return job;
}

<* Break on `\n` and at the given wrap width (Rust: `LayoutJob::simple`). `text` is referenced, not copied. *>
fn LayoutJob simple(Allocator allocator, String text, FontId font_id, Color32 color, float wrap_width)
{
	LayoutJob job = one_section(allocator, text, text_format::simple(font_id, color));
	job.wrap.max_width = wrap_width;
	return job;
}

<* Break on `\n` (Rust: `LayoutJob::simple_format`). `text` is referenced, not copied. *>
fn LayoutJob simple_format(Allocator allocator, String text, TextFormat format) => one_section(allocator, text, format);

<*
 Does not break on `\n`, but shows the `.notdef` glyph ("tofu") instead (Rust: `LayoutJob::simple_singleline`).
 `text` is referenced, not copied.
*>
fn LayoutJob simple_singleline(Allocator allocator, String text, FontId font_id, Color32 color)
{
	LayoutJob job = one_section(allocator, text, text_format::simple(font_id, color));
	job.break_on_newline = false;
	return job;
}

<* One section with the given format, breaking on `\n` (Rust: `LayoutJob::single_section`). `text` is referenced, not copied. *>
fn LayoutJob single_section(Allocator allocator, String text, TextFormat format) => one_section(allocator, text, format);

<* Constructors of `LayoutSection` (Rust: `LayoutSection::...`). *>
module epaint::layout_section;
import epaint;

<* A section with no `leading_space` and no `wrap_indent` (Rust: `LayoutSection::new`). *>
fn LayoutSection new(ByteRange byte_range, TextFormat format) => { .byte_range = byte_range, .format = format };

<* Constructors of `TextFormat` (Rust: `TextFormat::...`). *>
module epaint::text_format;
import epaint, emath, ecolor;

<* The default format: default font, gray, bottom-aligned (Rust: `TextFormat::default`). *>
const TextFormat DEFAULT = { .font_id = { 14.0f, font_family::PROPORTIONAL }, .color = { 160, 160, 160, 255 }, .expand_bg = 1.0f, .valign = MAX };

<* Just a font and a color (Rust: `TextFormat::simple`). *>
fn TextFormat simple(FontId font_id, Color32 color)
{
	TextFormat f = DEFAULT;
	f.font_id = font_id;
	f.color = color;
	return f;
}

<* Constructors of `TextWrapping` (Rust: `TextWrapping::...`). *>
module epaint::text_wrapping;
import epaint;

<* No wrapping, unlimited rows, word breaking, '…' as overflow character (Rust: `TextWrapping::default`). *>
const TextWrapping DEFAULT = { float::inf, sz::max, false, 0x2026 };

<* Create from a `TextWrapMode` and an available width (Rust: `TextWrapping::from_wrap_mode_and_width`). *>
fn TextWrapping from_wrap_mode_and_width(TextWrapMode mode, float max_width)
{
	switch (mode)
	{
		case EXTEND: return no_max_width();
		case WRAP: return wrap_at_width(max_width);
		case TRUNCATE: return truncate_at_width(max_width);
	}
}

<* A row can be as long as it needs to be (Rust: `TextWrapping::no_max_width`). *>
fn TextWrapping no_max_width() => DEFAULT;

<* A row can be at most `max_width` wide but can wrap in any number of lines (Rust: `TextWrapping::wrap_at_width`). *>
fn TextWrapping wrap_at_width(float max_width)
{
	TextWrapping w = DEFAULT;
	w.max_width = max_width;
	return w;
}

<* Elide text that doesn't fit within the given width, replaced with '…' (Rust: `TextWrapping::truncate_at_width`). *>
fn TextWrapping truncate_at_width(float max_width) => { max_width, 1, true, 0x2026 };

<* Constructors of `RowVisuals` (Rust: `RowVisuals::...`). *>
module epaint::row_visuals;
import epaint, emath;

<* Empty mesh with `Rect::NOTHING` bounds (Rust: `RowVisuals::default`). *>
const RowVisuals DEFAULT = { .mesh_bounds = emath::RECT_NOTHING };

<* Constructors of `Galley` (Rust: `Galley::...`). *>
module epaint::galley;
import epaint, emath, std::collections::list, std::math @norecurse;

<*
 Append each galley under the previous one (Rust: `Galley::concat`). Rows are copied (sharing glyph and mesh buffers
 with the source galleys); the result is allocated with `allocator`.
*>
fn Galley* concat(Allocator allocator, LayoutJob job, Galley*[] galleys, float pixels_per_point)
{
	Galley* merged = alloc::new(allocator, Galley);
	*merged = { .job = job, .rect = rect::ZERO, .mesh_bounds = rect::NOTHING, .pixels_per_point = pixels_per_point };
	merged.rows.init(allocator);
	foreach (i, galley : galleys)
	{
		float current_y_offset = merged.rect.height();
		bool is_last_galley = i + 1 == galleys.len;
		foreach (row_idx, &placed_row : galley.rows)
		{
			Pos2 new_pos = (placed_row.pos + (Vec2){ 0, current_y_offset }).round_to_pixels(pixels_per_point);
			merged.mesh_bounds = merged.mesh_bounds.union_(placed_row.visuals.mesh_bounds.translate(new_pos));
			merged.rect = merged.rect.union_(rect::from_min_size(new_pos, placed_row.size));
			bool is_last_row_in_galley = row_idx + 1 == galley.rows.len();
			// Since we remove the `\n` when splitting rows, we need to add it back here:
			PlacedRow copy = *placed_row;
			copy.pos = new_pos;
			copy.ends_with_newline = placed_row.ends_with_newline || (!is_last_galley && is_last_row_in_galley);
			merged.rows.push(copy);
		}
		merged.num_vertices += galley.num_vertices;
		merged.num_indices += galley.num_indices;
		merged.elided |= galley.elided;
		merged.intrinsic_size_.x = math::max(merged.intrinsic_size_.x, galley.intrinsic_size_.x);
		merged.intrinsic_size_.y += galley.intrinsic_size_.y;
	}
	if (merged.job.round_output_to_gui) merged.round_output_to_gui();
	return merged;
}

<* Helpers for `Tag` and the `IntoTag` trait (Rust: `font_types::Tag::...`, `IntoTag::into_tag`). *>
module epaint::tag;
import epaint;

<* Invalid tag: not four printable ASCII characters. *>
excuse INVALID_TAG;

<* A tag from four bytes (Rust: `Tag::new`). *>
fn Tag new(char[4] bytes) => { bytes };

<* A tag from a big-endian `uint` (Rust: `Tag::from_u32`). *>
fn Tag from_u32(uint v) => { { (char)(v >> 24), (char)(v >> 16), (char)(v >> 8), (char)v } };

<*
 A tag from four printable ASCII bytes (Rust: `Tag::new_checked`).
 @return? INVALID_TAG
*>
fn Tag? new_checked(char[] bytes)
{
	if (bytes.len != 4) return INVALID_TAG~;
	foreach (b : bytes) if (b < 0x20 || b > 0x7E) return INVALID_TAG~;
	return { { bytes[0], bytes[1], bytes[2], bytes[3] } };
}

<*
 Parse a tag from a string of 1-4 ASCII characters, padded with spaces (Rust: `Tag::from_str`).
 @return? INVALID_TAG
*>
fn Tag? from_str(String s)
{
	if (s.len == 0 || s.len > 4) return INVALID_TAG~;
	char[4] b = { ' ', ' ', ' ', ' ' };
	foreach (i, c : s) b[i] = c;
	return new_checked(&b);
}

<*
 Convert anything tag-like into a `Tag` (Rust: the `IntoTag` trait): a `Tag`, an integer (`from_u32`),
 a `char[4]` / `char[4]*` or a `String`. Invalid tags panic, like Rust's `expect`.
*>
macro Tag into_tag(x)
{
	$switch:
		$case $Typeof(x)::typeid == Tag::typeid: return x;
		$case types::is_int($Typeof(x)): return from_u32((uint)x);
		$case $Typeof(x)::typeid == char[4]::typeid: return new_checked(&x)!!;
		$case $Typeof(x)::typeid == char[4]*::typeid: return new_checked(x)!!;
		$default: return from_str((String)x)!!;
	$endswitch
}

<* Constructors of `VariationCoords` (Rust: `VariationCoords::...`). *>
module epaint::variation_coords;
import epaint;

<*
 Create a list of variation coordinates from a sequence of (tag, value) pairs (Rust: `VariationCoords::new`).

 Example:
 ```
 VariationCoords coords = variation_coords::new({
 	{ tag::from_str("wght")!!, 500.0f },
 	{ tag::from_str("wdth")!!, 75.0f },
 });
 ```
*>
fn VariationCoords new(TagCoord[] values)
{
	VariationCoords c;
	foreach (v : values) c.push(v.tag, v.coord);
	return c;
}
