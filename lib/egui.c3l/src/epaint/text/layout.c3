<*
 Text layout: LayoutJob -> Galley (Rust: `epaint/src/text/text_layout.rs`).

 Differences from Rust: there is no text shaper (harfrust). Text is split into grapheme clusters; each character
 becomes one glyph (clusters keep their first character's face, rasterizers get whole clusters, and the rest of a
 rasterized cluster becomes zero-width continuation glyphs, like Rust), with pair kerning from the font's GPOS `kern`
 feature or legacy `kern` table; everything after shaping (paragraphs, line breaking,
 elision, alignment/justification, vertical placement, and tessellation of each row into a mesh with backgrounds,
 glyphs, underlines and strikethroughs) follows the Rust code.
*>
module epaint;
import emath, ecolor, std::collections::list, std::math @norecurse;

// ---------------------------------------------------------------------------
// Helpers

<* Represents GUI scale and convenience methods for rounding to pixels. *>
struct PointScale @private
{
	float pixels_per_point;
}

<* Internal: round a point value to the nearest physical pixel. *>
fn float PointScale.round_to_pixel(self, float point) => math::round(point * self.pixels_per_point) / self.pixels_per_point;
<* Internal: floor a point value to a physical pixel. *>
fn float PointScale.floor_to_pixel(self, float point) => math::floor(point * self.pixels_per_point) / self.pixels_per_point;

<* Temporary storage before line-wrapping. *>
struct Paragraph @private
{
	<* Start of the next glyph to be added. In screen-space / physical pixels. *>
	float cursor_x_px;
	<* This is included in case there are no glyphs. *>
	uint section_index_at_start;
	<* The glyphs of the paragraph, not yet wrapped into rows. *>
	List{Glyph} glyphs;
	<* In case of an empty paragraph ("\n"), use this as height. *>
	float empty_paragraph_height;
	<*
	 Where the rows that the paragraph wraps onto start, in points.

	 See `LayoutSection.wrap_indent`.
	*>
	float wrap_indent;
}

fn Paragraph paragraph_from_section_index(Allocator allocator, uint section_index_at_start) @private
{
	Paragraph p = { .section_index_at_start = section_index_at_start };
	p.glyphs.init(allocator);
	return p;
}

<* Rust's `char::is_whitespace`. *>
fn bool is_whitespace_char(uint c) @private
{
	switch (c)
	{
		case 0x09..0x0D:
		case 0x20:
		case 0x85:
		case 0xA0:
		case 0x1680:
		case 0x2000..0x200A:
		case 0x2028:
		case 0x2029:
		case 0x202F:
		case 0x205F:
		case 0x3000:
			return true;
		default:
			return false;
	}
}

<*
 Whitespace where a line may be broken.

 Excludes the no-break spaces, which are used e.g. as thousands separators ("1\u{202F}234").
*>
fn bool is_breaking_space(uint c) @private => is_whitespace_char(c) && c != 0xA0 && c != 0x2007 && c != 0x202F;
fn bool is_cjk_ideograph(uint c) @private => (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF) || (c >= 0x2B740 && c <= 0x2B81F);
fn bool is_kana(uint c) @private => (c >= 0x3040 && c <= 0x309F) || (c >= 0x30A0 && c <= 0x30FF);
fn bool is_cjk(uint c) @private => is_cjk_ideograph(c) || is_kana(c);

<* Characters not permitted at the start of a line in CJK text. *>
fn bool is_cjk_break_allowed(uint c) @private
{
	const String NOT_AT_START = ")]｝〕〉》」』】〙〗〟'\"｠»ヽヾーァィゥェォッャュョヮヵヶぁぃぅぇぉっゃゅょゎゕゖㇰㇱㇲㇳㇴㇵㇶㇷㇸㇹㇺㇻㇼㇽㇾㇿ々〻‐゠–〜?!‼⁇⁈⁉・、:;,。.！％），．：；？］”’…";
	sz i = 0;
	while (i < NOT_AT_START.len)
	{
		sz len;
		if (decode_utf8(NOT_AT_START, i, &len) == c) return false;
		i += len;
	}
	return true;
}

fn bool is_ascii_punctuation(uint c) @private
	=> (c >= 0x21 && c <= 0x2F) || (c >= 0x3A && c <= 0x40) || (c >= 0x5B && c <= 0x60) || (c >= 0x7B && c <= 0x7E);

<* The atlas placement of a glyph from the font cache. *>
macro UvRect glyph_uv_rect(GlyphInfo info) @private
{
	$if $defined(info.uv_rect):
		return info.uv_rect;
	$else
		if (info.uv.width() <= 0.0f || info.uv.height() <= 0.0f) return { .offset = info.offset.min, .size = info.offset.size() };
		return {
			info.offset.min, info.offset.size(),
			{ (ushort)info.uv.min.x, (ushort)info.uv.min.y },
			{ (ushort)info.uv.max.x, (ushort)info.uv.max.y },
		};
	$endif
}

macro bool glyph_is_color(GlyphInfo info) @private
{
	$if $defined(info.is_color):
		return info.is_color;
	$else
		return false;
	$endif
}

// ---------------------------------------------------------------------------
// Entry points

<*
 Layout text into a `Galley` (Rust: `FontsView::layout_job` / the crate-private `text_layout::layout`).

 In most cases you should use `FontsView.layout_job` instead, since that memoizes the input,
 making subsequent layouting of the same text much faster.

 The galley, its rows, glyphs and meshes are allocated with `allocator` (normally the frame allocator / tmem).
 The job's text is referenced, not copied.
*>
fn Galley* Fonts.layout_job(&self, Allocator allocator, LayoutJob job)
{
	float pixels_per_point = self.pixels_per_point;
	job.debug_sanity_check();
	Galley* galley = alloc::new(allocator, Galley);

	if (job.wrap.max_rows == 0)
	{
		// Early-out: no text
		*galley = { .job = job, .rect = rect::ZERO, .mesh_bounds = rect::NOTHING, .pixels_per_point = pixels_per_point, .elided = true };
		galley.rows.init(allocator);
		return galley;
	}

	// For most of this we ignore the y coordinate:
	List{Paragraph} paragraphs;
	paragraphs.init(allocator);
	defer paragraphs.free();
	paragraphs.push(paragraph_from_section_index(allocator, 0));
	foreach (section_index, &section : job.sections)
	{
		self.layout_section(allocator, pixels_per_point, &job, (uint)section_index, section, &paragraphs);
	}

	PointScale point_scale = { pixels_per_point };
	Vec2 intrinsic_size = calculate_intrinsic_size(point_scale, &job, paragraphs.array_view());

	bool elided = false;
	List{PlacedRow} rows = rows_from_paragraphs(allocator, paragraphs.array_view(), &job, pixels_per_point, &elided);
	if (elided && rows.len() > 0)
	{
		Row* last_row = &rows[rows.len() - 1].row;
		self.replace_last_glyph_with_overflow_character(pixels_per_point, &job, last_row);
		if (last_row.glyphs.len() > 0) last_row.size.x = last_row.glyphs[last_row.glyphs.len() - 1].max_x();
	}

	bool justify = job.justify && math::is_finite(job.wrap.max_width);
	if (justify || job.halign != MIN)
	{
		sz num_rows = rows.len();
		foreach (i, &placed_row : rows)
		{
			bool is_last_row = i + 1 == num_rows;
			bool justify_row = justify && !placed_row.ends_with_newline && !is_last_row;
			halign_and_justify_row(point_scale, placed_row, job.halign, job.wrap.max_width, justify_row, job.keep_trailing_whitespace);
		}
	}

	// Calculate the Y positions and tessellate the text:
	galley_from_rows(allocator, galley, point_scale, job, rows, elided, intrinsic_size);
	return galley;
}

<* Lay out text in one color, breaking on `\n` and wrapping at `wrap_width` (Rust: `FontsView::layout`). *>
fn Galley* Fonts.layout(&self, Allocator allocator, String text, FontId font_id, Color32 color, float wrap_width)
	=> self.layout_job(allocator, layout_job::simple(allocator, text, font_id, color, wrap_width));

<* Lay out text in one color without wrapping; `\n` still breaks rows (Rust: `FontsView::layout_no_wrap`). *>
fn Galley* Fonts.layout_no_wrap(&self, Allocator allocator, String text, FontId font_id, Color32 color)
	=> self.layout_job(allocator, layout_job::simple(allocator, text, font_id, color, float::inf));

// ---------------------------------------------------------------------------
// Sections -> paragraphs (ignores the y coordinate)

<*
 Append the glyphs of one section to the paragraphs, starting new paragraphs at `\n`.

 When a cluster maps multiple characters to one visible glyph (e.g. flag emojis), zero-width "continuation"
 glyphs are emitted for the extra characters so that `glyphs.len() == char_count`, an invariant that all cursor
 and selection code relies on.
*>
fn void Fonts.layout_section(&self, Allocator allocator, float pixels_per_point, LayoutJob* job, uint section_index,
                             LayoutSection* section, List{Paragraph}* out_paragraphs)
{
	TextFormat* format = &section.format;
	Font* font = self.font(format.font_id);
	float line_height = format.line_height != 0.0f ? format.line_height : font.row_height;
	float extra_letter_spacing = format.extra_letter_spacing;

	Paragraph* paragraph = &(*out_paragraphs)[out_paragraphs.len() - 1];
	if (paragraph.glyphs.len() == 0)
	{
		paragraph.empty_paragraph_height = line_height;
		paragraph.wrap_indent = section.wrap_indent;
	}
	paragraph.cursor_x_px += (section.leading_space + (float)format.background_margin.left) * pixels_per_point;

	String text = section.byte_range.slice(job.text);
	bool is_first_glyph_in_section = paragraph.glyphs.len() == 0;
	GlyphInfo prev;
	bool has_prev = false;
	sz i = 0;
	while (i < text.len)
	{
		sz len;
		uint chr = decode_utf8(text, i, &len);
		if (chr == '\n' && job.break_on_newline)
		{
			i += len;
			out_paragraphs.push(paragraph_from_section_index(allocator, section_index));
			paragraph = &(*out_paragraphs)[out_paragraphs.len() - 1];
			paragraph.empty_paragraph_height = line_height;
			paragraph.wrap_indent = section.wrap_indent;
			is_first_glyph_in_section = true;
			has_prev = false;
			continue;
		}
		// One grapheme cluster at a time (Rust: `segment_into_runs`); extra letter spacing only between clusters.
		sz cluster_end = grapheme_cluster_end(text, i, job.break_on_newline);
		if (!is_first_glyph_in_section) paragraph.cursor_x_px += extra_letter_spacing * pixels_per_point;
		is_first_glyph_in_section = false;

		if (cluster_end == i + len)
		{
			// A single character:
			GlyphInfo info = self.glyph_info(font, chr);
			if (has_prev) paragraph.cursor_x_px += self.kerning(font, &prev, &info) * pixels_per_point;
			self.push_glyph(paragraph, font, chr, info, line_height, section_index);
			prev = info;
			has_prev = true;
			i = cluster_end;
			continue;
		}

		// A cluster of several characters (base + combining marks, emoji sequences, flags, ...).
		// There is still one glyph per character, or cursors and selections break (Rust: `emit_continuation_glyphs`).
		ClusterGlyph cluster = self.cluster_glyph(font, text[i:cluster_end - i]);
		if (has_prev) paragraph.cursor_x_px += self.kerning(font, &prev, &cluster.info) * pixels_per_point;
		self.push_glyph(paragraph, font, chr, cluster.info, line_height, section_index);
		prev = cluster.info;
		has_prev = true;
		float base_x_px = math::round(paragraph.cursor_x_px - cluster.info.advance_width * pixels_per_point);
		float base_advance = cluster.info.advance_width;
		for (sz j = i + len; j < cluster_end;)
		{
			sz clen;
			uint c = decode_utf8(text, j, &clen);
			j += clen;
			if (!cluster.whole && cluster.face != NO_FACE && self.faces[cluster.face].has_char(c))
			{
				GlyphInfo info = self.face_glyph_info(font, cluster.face, c);
				if (is_combining_mark(c))
				{
					// A shaper gives marks no advance and puts them on their base (harfrust zeroes mark advances).
					// Without GPOS mark attachment, center a mark that has an advance over the base glyph.
					if (info.advance_width > 0.0f)
					{
						float shift = base_x_px / pixels_per_point + 0.5f * (base_advance - info.advance_width)
							- math::round(paragraph.cursor_x_px) / pixels_per_point;
						info.uv_rect.offset.x += shift;
					}
					info.advance_width = 0.0f;
				}
				else
				{
					base_x_px = math::round(paragraph.cursor_x_px);
					base_advance = info.advance_width;
				}
				self.push_glyph(paragraph, font, c, info, line_height, section_index);
			}
			else
			{
				// A zero-width continuation glyph without pixels:
				self.push_glyph(paragraph, font, c, { .font_index = NO_FACE }, line_height, section_index);
			}
		}
		i = cluster_end;
	}

	paragraph.cursor_x_px += (float)format.background_margin.right * pixels_per_point;
}

<* Append a glyph at the paragraph cursor and advance the cursor by its advance width. *>
fn void Fonts.push_glyph(&self, Paragraph* paragraph, Font* font, uint chr, GlyphInfo info, float line_height, uint section_index)
{
	float pixels_per_point = font.pixels_per_point;
	float x_px = math::round(paragraph.cursor_x_px);
	float advance_width_px = info.advance_width * pixels_per_point;
	paragraph.cursor_x_px += advance_width_px;
	// Glyphs from a fallback face keep the family's baseline, but remember their own face's metrics:
	FaceMetrics face_metrics = info.font_index != NO_FACE
		? self.faces[info.font_index].metrics(font.id.size)
		: (FaceMetrics){ font.ascent, font.row_height, 0 };
	paragraph.glyphs.push({
		.chr = chr,
		.pos = { x_px / pixels_per_point, float::nan },
		.advance_width = advance_width_px / pixels_per_point,
		.line_height = line_height,
		.font_ascent = font.ascent,
		.font_height = font.row_height,
		.font_face_ascent = face_metrics.ascent,
		.font_face_height = face_metrics.row_height,
		.uv_rect = glyph_uv_rect(info),
		.is_color = glyph_is_color(info),
		.section_index = section_index,
	});
}

<* Extended pictographic (approximately, UAX #29 `Extended_Pictographic`): emoji that ZWJ sequences join. *>
fn bool is_extended_pictographic(uint c) @private
{
	switch
	{
		case c == 0xA9 || c == 0xAE || c == 0x203C || c == 0x2049 || c == 0x3030 || c == 0x303D || c == 0x3297 || c == 0x3299:
			return true;
		case c >= 0x2122 && c <= 0x2B55:
			return true;
		case c >= 0x1F000 && c <= 0x1FAFF && !(c >= 0x1F1E6 && c <= 0x1F1FF) && !(c >= 0x1F3FB && c <= 0x1F3FF):
			return true;
		default:
			return false;
	}
}

<* Grapheme_Cluster_Break=Extend (approximately) plus ZWJ: never starts a cluster (UAX #29 GB9, GB9a). *>
fn bool is_grapheme_extend(uint c) @private
{
	return is_combining_mark(c)
		|| c == 0x200C || c == 0x200D                 // ZWNJ, ZWJ
		|| (c >= 0xFE00 && c <= 0xFE0F)               // variation selectors
		|| (c >= 0xE0100 && c <= 0xE01EF)
		|| (c >= 0x1F3FB && c <= 0x1F3FF)             // emoji modifiers (skin tones)
		|| (c >= 0xE0020 && c <= 0xE007F);            // tags (subdivision flags)
}

fn bool is_regional_indicator(uint c) @private => c >= 0x1F1E6 && c <= 0x1F1FF;

<*
 Byte end of the (extended) grapheme cluster starting at byte `start` of `text` (Rust: `unicode_segmentation`'s
 `graphemes(true)`). A simplified UAX #29: CR LF, extend characters and ZWJ, emoji ZWJ sequences, regional
 indicator pairs and Hangul jamo; control characters (and `\n` when it breaks paragraphs) stand alone.
*>
fn sz grapheme_cluster_end(String text, sz start, bool break_on_newline = true) @private
{
	sz len;
	uint first = decode_utf8(text, start, &len);
	sz end = start + len;
	if (first == '\r' && end < text.len && text[end] == '\n' && !break_on_newline) return end + 1;
	if (is_control_char(first)) return end;
	uint prev = first;
	bool prev_pictographic = is_extended_pictographic(first);
	sz ri_count = is_regional_indicator(first) ? 1 : 0;
	while (end < text.len)
	{
		uint c = decode_utf8(text, end, &len);
		if (is_control_char(c)) break;
		bool join = false;
		if (is_grapheme_extend(c))
		{
			join = true;
		}
		else if (prev == 0x200D && prev_pictographic && is_extended_pictographic(c))
		{
			join = true; // GB11: emoji ZWJ sequence
		}
		else if (is_regional_indicator(c) && is_regional_indicator(prev) && ri_count % 2 == 1)
		{
			join = true; // GB12/13: flags are pairs of regional indicators
		}
		else if ((prev >= 0x1100 && prev <= 0x115F && c >= 0x1100 && c <= 0x11FF)
			|| (prev >= 0x1160 && prev <= 0x11A7 && c >= 0x1160 && c <= 0x11FF)
			|| (prev >= 0x11A8 && prev <= 0x11FF && c >= 0x11A8 && c <= 0x11FF))
		{
			join = true; // GB6-8: Hangul jamo (L V T)
		}
		if (!join) break;
		if (is_extended_pictographic(c))
		{
			prev_pictographic = true;
		}
		else if (!is_grapheme_extend(c))
		{
			prev_pictographic = false;
		}
		ri_count = is_regional_indicator(c) ? ri_count + 1 : 0;
		prev = c;
		end += len;
	}
	return end;
}

<*
 Calculate the intrinsic size of the text.

 The result is eventually passed to `Response.intrinsic_size`.
 This works by calculating the size of each `Paragraph` (instead of each `Row`).
*>
fn Vec2 calculate_intrinsic_size(PointScale point_scale, LayoutJob* job, Paragraph[] paragraphs) @private
{
	Vec2 intrinsic_size = { 0, 0 };
	foreach (idx, &paragraph : paragraphs)
	{
		// The precise cursor (not the pixel-snapped glyph positions), so side-by-side galleys match one galley.
		float width = paragraph.cursor_x_px / point_scale.pixels_per_point;
		intrinsic_size.x = math::max(intrinsic_size.x, width);
		float height = paragraph.empty_paragraph_height;
		if (paragraph.glyphs.len() > 0)
		{
			height = paragraph.glyphs[0].line_height;
			foreach (&g : paragraph.glyphs) height = math::max(height, g.line_height);
		}
		if (idx == 0) height = math::max(height, job.first_row_min_height);
		intrinsic_size.y += point_scale.round_to_pixel(height);
	}
	return intrinsic_size;
}

fn PlacedRow new_placed_row(Pos2 pos, uint section_index_at_start, List{Glyph} glyphs, Vec2 size, bool ends_with_newline) @private
	=> { .row = { .section_index_at_start = section_index_at_start, .glyphs = glyphs, .size = size, .visuals = row_visuals::DEFAULT },
	     .pos = pos, .ends_with_newline = ends_with_newline };

// ---------------------------------------------------------------------------
// Paragraphs -> rows (ignores the y coordinate)

fn List{PlacedRow} rows_from_paragraphs(Allocator allocator, Paragraph[] paragraphs, LayoutJob* job, float pixels_per_point, bool* elided) @private
{
	List{PlacedRow} rows;
	rows.init(allocator);
	foreach (i, &paragraph : paragraphs)
	{
		if (job.wrap.max_rows <= rows.len())
		{
			*elided = true;
			break;
		}
		bool is_last_paragraph = i + 1 == paragraphs.len;
		if (paragraph.glyphs.len() == 0)
		{
			List{Glyph} glyphs;
			glyphs.init(allocator);
			rows.push(new_placed_row({ 0, float::nan }, paragraph.section_index_at_start, glyphs, { 0, paragraph.empty_paragraph_height }, !is_last_paragraph));
		}
		else
		{
			// Precise cursor position for the width (not the pixel-snapped last glyph).
			float paragraph_width = paragraph.cursor_x_px / pixels_per_point;
			if (paragraph_width <= job.effective_wrap_width())
			{
				// Early-out optimization: the whole paragraph fits on one row (the glyph list moves into the row).
				rows.push(new_placed_row({ 0, float::nan }, paragraph.section_index_at_start, paragraph.glyphs, { paragraph_width, 0 }, !is_last_paragraph));
			}
			else
			{
				line_break(allocator, paragraph, job, &rows, elided);
				rows[rows.len() - 1].ends_with_newline = !is_last_paragraph;
			}
		}
	}
	return rows;
}

const sz NO_CANDIDATE @private = sz::max;

<*
 Keeps track of good places to break a long row of text.
 Will focus primarily on spaces, secondarily on things like `-`.
*>
struct RowBreakCandidates @private
{
	<* Breaking at ` ` or other whitespace is always the primary candidate. *>
	sz space;
	<*
	 Logograms (single character representing a whole word) or kana (Japanese hiragana and katakana) are good candidates for line break.
	*>
	sz cjk;
	<* Breaking anywhere before a CJK character is acceptable too. *>
	sz pre_cjk;
	<* Breaking at a dash is a super-good idea. *>
	sz dash;
	<*
	 This is nicer for things like URLs, e.g. www.
	 example.com.
	*>
	sz punctuation;
	<* Breaking after just any character is sometimes necessary. *>
	sz any_;
}

<* No break candidates yet. *>
const RowBreakCandidates NO_ROW_BREAK_CANDIDATES @private = { NO_CANDIDATE, NO_CANDIDATE, NO_CANDIDATE, NO_CANDIDATE, NO_CANDIDATE, NO_CANDIDATE };

<* Internal: record glyph `index` as a possible row break. *>
fn void RowBreakCandidates.add(&self, sz index, Glyph[] glyphs)
{
	uint chr = glyphs[0].chr;
	if (is_breaking_space(chr))
	{
		self.space = index;
	}
	else if (is_cjk(chr) && (glyphs.len == 1 || is_cjk_break_allowed(glyphs[1].chr)))
	{
		self.cjk = index;
	}
	else if (chr == '-')
	{
		self.dash = index;
	}
	else if (is_ascii_punctuation(chr))
	{
		self.punctuation = index;
	}
	else if (glyphs.len > 1 && is_cjk(glyphs[1].chr))
	{
		self.pre_cjk = index;
	}
	self.any_ = index;
}

<* Internal: the best word-boundary break found so far. *>
fn sz RowBreakCandidates.word_boundary(&self)
{
	sz best = NO_CANDIDATE;
	foreach (c : (sz[3]){ self.space, self.cjk, self.pre_cjk })
	{
		if (c != NO_CANDIDATE && (best == NO_CANDIDATE || c > best)) best = c;
	}
	return best;
}

<* Internal: true if a good place to break the row has been seen. *>
fn bool RowBreakCandidates.has_good_candidate(&self, bool break_anywhere)
	=> break_anywhere ? self.any_ != NO_CANDIDATE : self.word_boundary() != NO_CANDIDATE;

<*
 Internal: the glyph index to break the row at.
 @return? NOT_FOUND
*>
fn sz? RowBreakCandidates.get(&self, bool break_anywhere)
{
	if (break_anywhere)
	{
		if (self.any_ == NO_CANDIDATE) return NOT_FOUND~;
		return self.any_;
	}
	foreach (c : (sz[4]){ self.word_boundary(), self.dash, self.punctuation, self.any_ })
	{
		if (c != NO_CANDIDATE) return c;
	}
	return NOT_FOUND~;
}

<* Internal: drop candidates before glyph `index`. *>
fn void RowBreakCandidates.forget_before_idx(&self, sz index)
{
	foreach (c : (sz*[6]){ &self.space, &self.cjk, &self.pre_cjk, &self.dash, &self.punctuation, &self.any_ })
	{
		if (*c != NO_CANDIDATE && *c < index) *c = NO_CANDIDATE;
	}
}

fn void line_break(Allocator allocator, Paragraph* paragraph, LayoutJob* job, List{PlacedRow}* out_rows, bool* elided) @private
{
	float wrap_width = job.effective_wrap_width();
	RowBreakCandidates candidates = NO_ROW_BREAK_CANDIDATES;
	Glyph[] glyphs = paragraph.glyphs.array_view();

	float first_row_indentation = glyphs[0].pos.x;
	float row_start_x = 0.0f;
	sz row_start_idx = 0;

	// The first row of the paragraph is not indented, the rows it wraps onto are.
	sz first_out_row = out_rows.len();

	for (sz i = 0; i < glyphs.len; i++)
	{
		if (job.wrap.max_rows <= out_rows.len())
		{
			*elided = true;
			break;
		}
		float row_indent = first_out_row < out_rows.len() ? paragraph.wrap_indent : 0.0f;
		float potential_row_width = row_indent + glyphs[i].max_x() - row_start_x;

		if (wrap_width < potential_row_width)
		{
			// Row break:
			sz? last_kept_index = candidates.get(job.wrap.break_anywhere);
			if (first_row_indentation > 0.0f && !candidates.has_good_candidate(job.wrap.break_anywhere))
			{
				// Allow the first row to be completely empty, because we know there will be more space on the next row:
				List{Glyph} empty;
				empty.init(allocator);
				out_rows.push(new_placed_row({ 0, float::nan }, paragraph.section_index_at_start, empty, { 0, 0 }, false));
				row_start_x += first_row_indentation;
				first_row_indentation = 0.0f;
			}
			else if (try last_kept_index)
			{
				List{Glyph} row_glyphs;
				row_glyphs.init(allocator, last_kept_index + 1 - row_start_idx);
				foreach (g : glyphs[row_start_idx..last_kept_index])
				{
					g.pos.x -= row_start_x;
					row_glyphs.push(g);
				}
				uint section_index_at_start = row_glyphs[0].section_index;
				float paragraph_max_x = row_glyphs[row_glyphs.len() - 1].max_x();
				row_indent = first_out_row < out_rows.len() ? paragraph.wrap_indent : 0.0f;
				out_rows.push(new_placed_row({ row_indent, float::nan }, section_index_at_start, row_glyphs, { paragraph_max_x, 0 }, false));

				// Start a new row:
				row_start_idx = last_kept_index + 1;
				row_start_x = glyphs[row_start_idx].pos.x;
				candidates.forget_before_idx(row_start_idx);
				// `row_start_x` now includes the indentation, so later rows must not add it again:
				first_row_indentation = 0.0f;
			}
			// else: found no place to break, so we have to overrun wrap_width.
		}

		candidates.add(i, glyphs[i..]);
	}

	if (row_start_idx < glyphs.len)
	{
		// Final row of text:
		if (job.wrap.max_rows <= out_rows.len())
		{
			*elided = true; // can't fit another row
		}
		else
		{
			float paragraph_min_x = glyphs[row_start_idx].pos.x - row_start_x;
			float paragraph_max_x = glyphs[glyphs.len - 1].max_x() - row_start_x;
			List{Glyph} row_glyphs;
			row_glyphs.init(allocator, glyphs.len - row_start_idx);
			foreach (g : glyphs[row_start_idx..])
			{
				g.pos.x -= row_start_x + paragraph_min_x;
				row_glyphs.push(g);
			}
			uint section_index_at_start = row_glyphs[0].section_index;
			float row_indent = first_out_row < out_rows.len() ? paragraph.wrap_indent : 0.0f;
			out_rows.push(new_placed_row({ row_indent + paragraph_min_x, 0 }, section_index_at_start, row_glyphs,
			                             { paragraph_max_x - paragraph_min_x, 0 }, false));
		}
	}
}

<*
 Trims the last glyphs in the row and replaces it with an overflow character (e.g. `…`).

 Called before we have any Y coordinates.
*>
fn void Fonts.replace_last_glyph_with_overflow_character(&self, float pixels_per_point, LayoutJob* job, Row* row)
{
	uint overflow_character = job.wrap.overflow_character;
	if (overflow_character == 0) return;

	uint section_index = row.glyphs.len() > 0 ? row.glyphs[row.glyphs.len() - 1].section_index : row.section_index_at_start;
	while (true)
	{
		LayoutSection* section = &job.sections[(sz)section_index];
		float extra_letter_spacing = section.format.extra_letter_spacing;
		Font* font = self.font(section.format.font_id);
		GlyphInfo glyph_info = self.glyph_info(font, overflow_character);

		float overflow_glyph_x = row.glyphs.len() > 0 ? row.glyphs[row.glyphs.len() - 1].max_x() + extra_letter_spacing : 0.0f;
		float advance_width_px = glyph_info.advance_width * pixels_per_point;
		float replacement_glyph_width = advance_width_px / pixels_per_point;

		// Check if we're within width budget:
		if (overflow_glyph_x + replacement_glyph_width <= job.effective_wrap_width() || row.glyphs.len() == 0)
		{
			float x_px = math::round(overflow_glyph_x * pixels_per_point);
			float line_height = section.format.line_height != 0.0f ? section.format.line_height : font.row_height;
			row.glyphs.push({
				.chr = overflow_character,
				.pos = { x_px / pixels_per_point, float::nan },
				.advance_width = replacement_glyph_width,
				.line_height = line_height,
				.font_ascent = font.ascent,
				.font_height = font.row_height,
				.font_face_ascent = font.ascent,
				.font_face_height = font.row_height,
				.uv_rect = glyph_uv_rect(glyph_info),
				.is_color = glyph_is_color(glyph_info),
				.section_index = section_index,
			});
			return;
		}

		// We didn't fit: pop the last glyph and try again.
		Glyph last = row.glyphs.pop()!!;
		section_index = last.section_index;
	}
}

<*
 Horizontally align (and maybe justify) the text on a row.

 Ignores the Y coordinate.
*>
fn void halign_and_justify_row(PointScale point_scale, PlacedRow* placed_row, Align halign, float wrap_width, bool justify, bool keep_trailing_whitespace) @private
{
	Glyph[] glyphs = placed_row.glyphs.array_view();
	if (glyphs.len == 0) return;

	sz num_leading_spaces = 0;
	while (num_leading_spaces < glyphs.len && is_whitespace_char(glyphs[num_leading_spaces].chr)) num_leading_spaces++;

	sz range_start;
	sz range_end;
	if (num_leading_spaces == glyphs.len)
	{
		// There is only whitespace
		range_start = 0;
		range_end = glyphs.len;
	}
	else if (keep_trailing_whitespace)
	{
		range_start = num_leading_spaces;
		range_end = glyphs.len;
	}
	else
	{
		sz num_trailing_spaces = 0;
		while (num_trailing_spaces < glyphs.len && is_whitespace_char(glyphs[glyphs.len - 1 - num_trailing_spaces].chr)) num_trailing_spaces++;
		range_start = num_leading_spaces;
		range_end = glyphs.len - num_trailing_spaces;
	}
	sz num_glyphs_in_range = range_end - range_start;
	assert(num_glyphs_in_range > 0, "Should have at least one glyph");

	float original_min_x = glyphs[range_start].logical_rect().min.x;
	float original_max_x = glyphs[range_end - 1].logical_rect().max.x;
	float original_width = original_max_x - original_min_x;

	float target_width = justify && num_glyphs_in_range > 1 ? wrap_width : original_width;

	float target_min_x;
	float target_max_x;
	switch (halign)
	{
		case MIN:
			target_min_x = 0.0f;
			target_max_x = target_width;
		case CENTER:
			target_min_x = -target_width * 0.5f;
			target_max_x = target_width * 0.5f;
		case MAX:
			target_min_x = -target_width;
			target_max_x = 0.0f;
	}

	sz num_spaces_in_range = 0;
	foreach (&g : glyphs[range_start..range_end - 1]) if (is_whitespace_char(g.chr)) num_spaces_in_range++;

	float extra_x_per_glyph = num_glyphs_in_range == 1 ? 0.0f : (target_width - original_width) / ((float)num_glyphs_in_range - 1.0f);
	extra_x_per_glyph = math::max(extra_x_per_glyph, 0.0f); // Don't contract

	float extra_x_per_space = 0.0f;
	if (0 < num_spaces_in_range && num_spaces_in_range < num_glyphs_in_range)
	{
		// Add an integral number of pixels between each glyph, and add the balance to the spaces:
		extra_x_per_glyph = point_scale.floor_to_pixel(extra_x_per_glyph);
		extra_x_per_space = (target_width - original_width - extra_x_per_glyph * ((float)num_glyphs_in_range - 1.0f)) / (float)num_spaces_in_range;
	}

	placed_row.pos.x = point_scale.round_to_pixel(target_min_x);
	float translate_x = -original_min_x - extra_x_per_glyph * (float)range_start;
	foreach (&glyph : glyphs)
	{
		glyph.pos.x += translate_x;
		glyph.pos.x = point_scale.round_to_pixel(glyph.pos.x);
		translate_x += extra_x_per_glyph;
		if (is_whitespace_char(glyph.chr)) translate_x += extra_x_per_space;
	}

	// Note we ignore the leading/trailing whitespace here!
	placed_row.size.x = target_max_x - target_min_x;
}

// ---------------------------------------------------------------------------
// Vertical placement and tessellation

<* Calculate the y positions and tessellate the text, filling in `galley`. *>
fn void galley_from_rows(Allocator allocator, Galley* galley, PointScale point_scale, LayoutJob job, List{PlacedRow} rows, bool elided, Vec2 intrinsic_size) @private
{
	float first_row_min_height = job.first_row_min_height;
	float cursor_y = 0.0f;

	foreach (&placed_row : rows)
	{
		float max_row_height = math::max(first_row_min_height, placed_row.height());
		first_row_min_height = 0.0f;
		foreach (&glyph : placed_row.glyphs) max_row_height = math::max(max_row_height, glyph.line_height);
		max_row_height = point_scale.round_to_pixel(max_row_height);

		// Now position each glyph vertically:
		foreach (&glyph : placed_row.glyphs)
		{
			TextFormat* format = &job.sections[(sz)glyph.section_index].format;
			// `font_ascent` is the row's baseline, whichever face the glyph came from.
			glyph.pos.y = glyph.font_ascent
				// Apply valign to the difference between the row height and this glyph's line height:
				+ format.valign.to_factor() * (max_row_height - glyph.line_height)
				// An explicit line height always centers the text within it, like CSS:
				+ 0.5f * (glyph.line_height - glyph.font_height);
			glyph.pos.y = point_scale.round_to_pixel(glyph.pos.y);
		}

		placed_row.pos.y = cursor_y;
		placed_row.size.y = max_row_height;
		cursor_y += max_row_height;
		cursor_y = point_scale.round_to_pixel(cursor_y);
	}

	FormatSummary summary = format_summary(&job);

	Rect rect = rect::ZERO;
	Rect mesh_bounds = rect::NOTHING;
	sz num_vertices = 0;
	sz num_indices = 0;

	foreach (&placed_row : rows)
	{
		rect = rect.union_(placed_row.rect());
		placed_row.visuals = tessellate_row(allocator, point_scale, &job, &summary, &placed_row.row);
		mesh_bounds = mesh_bounds.union_(placed_row.visuals.mesh_bounds.translate(placed_row.pos));
		num_vertices += placed_row.visuals.mesh.vertices.len();
		num_indices += placed_row.visuals.mesh.indices.len();

		placed_row.section_index_at_start = uint::max; // No longer in use.
		foreach (&glyph : placed_row.glyphs) glyph.section_index = uint::max;
	}

	*galley = {
		.job = job,
		.rows = rows,
		.elided = elided,
		.rect = rect,
		.mesh_bounds = mesh_bounds,
		.num_vertices = num_vertices,
		.num_indices = num_indices,
		.pixels_per_point = point_scale.pixels_per_point,
		.intrinsic_size_ = intrinsic_size,
	};
	if (galley.job.round_output_to_gui) galley.round_output_to_gui();
}

struct FormatSummary @private
{
	bool any_background;
	bool any_underline;
	bool any_strikethrough;
}

fn FormatSummary format_summary(LayoutJob* job) @private
{
	FormatSummary s;
	foreach (&section : job.sections)
	{
		s.any_background |= has_background(&section.format);
		s.any_underline |= !section.format.underline.eq(STROKE_NONE);
		s.any_strikethrough |= !section.format.strikethrough.eq(STROKE_NONE);
	}
	return s;
}

<* Does this format paint anything behind its glyphs? *>
fn bool has_background(TextFormat* format) @private => !format.background.same_as({ 0, 0, 0, 0 }) || !format.background_stroke.is_empty();

fn RowVisuals tessellate_row(Allocator allocator, PointScale point_scale, LayoutJob* job, FormatSummary* format_summary, Row* row) @private
{
	if (row.glyphs.len() == 0) return row_visuals::DEFAULT;

	Mesh mesh;
	mesh.indices.init(allocator, row.glyphs.len() * 6);
	mesh.vertices.init(allocator, row.glyphs.len() * 4);

	if (format_summary.any_background) add_row_backgrounds(allocator, point_scale, job, row, &mesh);

	sz glyph_index_start = mesh.indices.len();
	sz glyph_vertex_start = mesh.vertices.len();
	tessellate_glyphs(point_scale, job, row, &mesh);
	sz glyph_vertex_end = mesh.vertices.len();

	if (format_summary.any_underline) add_row_hline(allocator, point_scale, job, row, &mesh, false);
	if (format_summary.any_strikethrough) add_row_hline(allocator, point_scale, job, row, &mesh, true);

	return { mesh, mesh.calc_bounds(), glyph_index_start, { glyph_vertex_start, glyph_vertex_end } };
}

<* Paint one background run: its fill (rounded if asked) and the outline stroke inside its edge. *>
fn void paint_background_run(Allocator allocator, PointScale point_scale, TextFormat* format, Rect start_rect, float stop_x, Mesh* mesh) @private
{
	Rect rect = rect::from_min_max(start_rect.min, { stop_x, start_rect.max.y });
	rect = (rect + margin_f32::from_i8s(format.background_margin)).expand(format.expand_bg).round_to_pixels(point_scale.pixels_per_point);
	Stroke stroke = format.background_stroke;
	if (format.background_corner_radius.eq({}) && stroke.is_empty())
	{
		// Common-case optimization
		mesh.add_colored_rect(rect, format.background);
		return;
	}
	List{Pos2} points;
	points.init(tmem); // scratch
	Path path;
	path.points.init(tmem); // scratch
	float feathering = 1.0f / point_scale.pixels_per_point;
	if (!format.background.same_as({ 0, 0, 0, 0 }))
	{
		path::rounded_rectangle(&points, rounded_rect::new(rect, corner_radius_f32::from_u8s(format.background_corner_radius)));
		path.clear();
		path.add_line_loop(points.array_view());
		path.fill(feathering, format.background, mesh);
	}
	if (!stroke.is_empty())
	{
		// Paint the stroke inside the background, so it never reaches outside it:
		float half_width = 0.5f * stroke.width;
		CornerRadius corner_radius = format.background_corner_radius - (char)half_width;
		path::rounded_rectangle(&points, rounded_rect::new(rect.shrink(half_width), corner_radius_f32::from_u8s(corner_radius)));
		path.clear();
		path.add_line_loop(points.array_view());
		PathStroke path_stroke = path_stroke::from_stroke(stroke);
		path.stroke_closed(feathering, &path_stroke, mesh);
	}
}

<*
 Create background for glyphs that have them.
 Creates as few rectangular regions as possible.
*>
fn void add_row_backgrounds(Allocator allocator, PointScale point_scale, LayoutJob* job, Row* row, Mesh* mesh) @private
{
	if (row.glyphs.len() == 0) return;
	TextFormat* run_format = null;
	Rect run_rect;
	Rect last_rect = rect::NAN;

	foreach (&glyph : row.glyphs)
	{
		TextFormat* format = &job.sections[(sz)glyph.section_index].format;
		Rect rect = glyph.font_rect();
		if (!has_background(format))
		{
			if (run_format) paint_background_run(allocator, point_scale, run_format, run_rect, last_rect.max.x, mesh);
			run_format = null;
		}
		else if (run_format)
		{
			bool same = run_format.background.same_as(format.background)
				&& run_format.background_stroke.eq(format.background_stroke)
				&& run_rect.min.y == rect.min.y && run_rect.max.y == rect.max.y
				&& run_format.expand_bg == format.expand_bg
				&& run_format.background_margin.eq(format.background_margin)
				&& run_format.background_corner_radius.eq(format.background_corner_radius);
			if (!same)
			{
				paint_background_run(allocator, point_scale, run_format, run_rect, last_rect.max.x, mesh);
				run_format = format;
				run_rect = rect;
			}
		}
		else
		{
			run_format = format;
			run_rect = rect;
		}
		last_rect = rect;
	}
	if (run_format) paint_background_run(allocator, point_scale, run_format, run_rect, last_rect.max.x, mesh);
}

fn void tessellate_glyphs(PointScale point_scale, LayoutJob* job, Row* row, Mesh* mesh) @private
{
	foreach (&glyph : row.glyphs)
	{
		glyph.first_vertex = (uint)mesh.vertices.len();
		UvRect uv_rect = glyph.uv_rect;
		if (uv_rect.is_nothing()) continue;
		Pos2 left_top = glyph.pos + uv_rect.offset;
		left_top.x = point_scale.round_to_pixel(left_top.x);
		left_top.y = point_scale.round_to_pixel(left_top.y);
		Rect rect = rect::from_min_max(left_top, left_top + uv_rect.size);
		Rect uv = rect::from_min_max((Vec2)uv_rect.min, (Vec2)uv_rect.max);

		TextFormat* format = &job.sections[(sz)glyph.section_index].format;
		// Color glyphs are untinted by the tessellator, which also resolves placeholder and override colors.
		Color32 color = format.color;
		if (format.italics)
		{
			uint idx = (uint)mesh.vertices.len();
			mesh.add_triangle(idx, idx + 1, idx + 2);
			mesh.add_triangle(idx + 2, idx + 1, idx + 3);
			Vec2 top_offset = { rect.height() * 0.25f, 0 };
			mesh.vertices.push({ rect.left_top() + top_offset, uv.left_top(), color });
			mesh.vertices.push({ rect.right_top() + top_offset, uv.right_top(), color });
			mesh.vertices.push({ rect.left_bottom(), uv.left_bottom(), color });
			mesh.vertices.push({ rect.right_bottom(), uv.right_bottom(), color });
		}
		else
		{
			mesh.add_rect_with_uv(rect, uv, color);
		}
	}
}

<* Stroke one merged underline/strikethrough segment. *>
fn void hline_segment(Allocator allocator, PointScale point_scale, Stroke stroke, Pos2 start, float stop_x, Mesh* mesh) @private
{
	Path path;
	path.points.init(tmem); // scratch
	path.add_line_segment({ start, { stop_x, start.y } });
	PathStroke path_stroke = path_stroke::from_stroke(stroke);
	path.stroke_open(1.0f / point_scale.pixels_per_point, &path_stroke, mesh);
}

<*
 Add a horizontal line over a row of glyphs: underlines (`strikethrough == false`) or strikethroughs,
 merging runs with the same stroke and y.
*>
fn void add_row_hline(Allocator allocator, PointScale point_scale, LayoutJob* job, Row* row, Mesh* mesh, bool strikethrough) @private
{
	bool has_line = false;
	Stroke line_stroke;
	Pos2 line_start;
	float last_right_x = float::nan;

	foreach (&glyph : row.glyphs)
	{
		TextFormat* format = &job.sections[(sz)glyph.section_index].format;
		Stroke stroke = strikethrough ? format.strikethrough : format.underline;
		float y = strikethrough ? glyph.font_rect().center().y : glyph.font_rect().max.y;
		stroke.round_center_to_pixel(point_scale.pixels_per_point, &y);

		if (stroke.is_empty())
		{
			if (has_line) hline_segment(allocator, point_scale, line_stroke, line_start, last_right_x, mesh);
			has_line = false;
		}
		else if (has_line)
		{
			if (!(line_stroke.eq(stroke) && line_start.y == y))
			{
				hline_segment(allocator, point_scale, line_stroke, line_start, last_right_x, mesh);
				line_stroke = stroke;
				line_start = { glyph.pos.x, y };
			}
		}
		else
		{
			has_line = true;
			line_stroke = stroke;
			line_start = { glyph.pos.x, y };
		}
		last_right_x = glyph.max_x();
	}
	if (has_line) hline_segment(allocator, point_scale, line_stroke, line_start, last_right_x, mesh);
}
