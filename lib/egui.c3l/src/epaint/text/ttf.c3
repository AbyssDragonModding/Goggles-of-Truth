<*
 epaint::ttf: a small TrueType (glyf) font parser and anti-aliased glyph rasterizer.

 This plays the role that the `ab_glyph` / `ab_glyph_rasterizer` crates play for Rust's epaint:
 parse the tables needed for text layout (head, maxp, hhea, hmtx, cmap, loca, glyf, kern, GPOS pair kerning),
 map codepoints to glyphs, read metrics and kerning, and rasterize glyph outlines into
 coverage bitmaps using signed-area accumulation (as in font-rs / ab_glyph_rasterizer).

 Conventions:
 - Font units have y pointing UP (as in the font file).
 - Bitmaps / pixel space have y pointing DOWN. `CoverageBitmap.left/top` is the offset of the
   bitmap's top-left corner from the pen origin (which sits on the baseline).
 - All big-endian reads are bounds checked; malformed data yields `INVALID_FONT`.
*>
module epaint::ttf;
import std::math @norecurse, std::collections::list;

<* Parse errors: malformed data, or a font flavour that is not handled (e.g. CFF). *>
excuse INVALID_FONT, UNSUPPORTED_FONT;
<* `FontFile.localized_name`: the `name` table has no such string. *>
excuse NO_NAME;
<* `FontFile.glyph_box`: the glyph has no outline (e.g. a space). *>
excuse NO_OUTLINE;

<* A 2D point (font units or pixels depending on context). *>
alias Point = float[<2>];

<* Table and version tags of the sfnt container. *>
const uint TAG_TTCF = 0x74746366;
const uint TAG_OTTO = 0x4F54544F;
const uint TAG_TRUE = 0x74727565;
const uint SFNT_VERSION_1 = 0x00010000;
const uint TAG_HEAD = 0x68656164;
const uint TAG_HHEA = 0x68686561;
const uint TAG_HMTX = 0x686D7478;
const uint TAG_MAXP = 0x6D617870;
const uint TAG_CMAP = 0x636D6170;
const uint TAG_LOCA = 0x6C6F6361;
const uint TAG_GLYF = 0x676C7966;
const uint TAG_KERN = 0x6B65726E;
const uint TAG_GPOS = 0x47504F53;
const uint TAG_FVAR = 0x66766172;
const uint TAG_NAME = 0x6E616D65;
const uint TAG_CFF = 0x43464620;
const uint TAG_CFF2 = 0x43464632;

<* Max nesting of composite glyphs before the outline is considered corrupt. *>
const int MAX_COMPOSITE_DEPTH = 8;
<* Max bitmap width/height that rasterize will produce. *>
const int MAX_BITMAP_DIM = 8192;

// Simple glyph flags
<* Simple glyph point flags. *>
const char FLAG_ON_CURVE = 0x01;
const char FLAG_X_SHORT = 0x02;
const char FLAG_Y_SHORT = 0x04;
const char FLAG_REPEAT = 0x08;
const char FLAG_X_SAME = 0x10;
const char FLAG_Y_SAME = 0x20;

// Composite glyph flags
<* Composite glyph component flags. *>
const uint COMP_ARG_1_AND_2_ARE_WORDS = 0x0001;
const uint COMP_ARGS_ARE_XY_VALUES = 0x0002;
const uint COMP_WE_HAVE_A_SCALE = 0x0008;
const uint COMP_MORE_COMPONENTS = 0x0020;
const uint COMP_X_AND_Y_SCALE = 0x0040;
const uint COMP_TWO_BY_TWO = 0x0080;
const uint COMP_SCALED_COMPONENT_OFFSET = 0x0800;

<* Location of a table inside the font data. offset == 0 means "missing". *>
struct Table
{
	usz offset;
	usz length;
}

<* True if the font has this table. *>
fn bool Table.present(self) @inline => self.offset != 0;

<* Horizontal metrics of a glyph, in font units. *>
struct HMetrics
{
	int advance_width;
	int left_side_bearing;
}

<*
 A rasterized glyph.
 `left`/`top`: pixel offset of the bitmap's top-left corner from the pen origin (y down).
 `coverage`: width*height values in [0,1], row-major, top row first.
*>
struct CoverageBitmap
{
	int width;
	int height;
	int left;
	int top;
	float[] coverage;
}

<* True if there is nothing to draw. *>
fn bool CoverageBitmap.is_empty(&self) @inline => self.width <= 0 || self.height <= 0;

<* Coverage at pixel (x, y), 0 outside the bitmap. *>
fn float CoverageBitmap.at(&self, int x, int y)
{
	if (x < 0 || y < 0 || x >= self.width || y >= self.height) return 0;
	return self.coverage[(sz)y * self.width + x];
}

<*
 Release the coverage buffer.
 @param allocator : "The allocator that was passed to rasterize"
*>
fn void CoverageBitmap.free(&self, Allocator allocator)
{
	if (self.coverage.ptr) alloc::free(allocator, self.coverage.ptr);
	*self = {};
}

<*
 A parsed TrueType font. Holds a view into the font data, which must outlive it.
*>
struct FontFile
{
	char[] data;
	int units_per_em;
	int ascender;
	int descender;
	int line_gap;
	uint num_glyphs;
	uint num_h_metrics;
	bool long_loca;
	Table head;
	Table hhea;
	Table hmtx;
	Table maxp;
	Table cmap;
	Table loca;
	Table glyf;
	Table kern;
	Table fvar;
	Table name;
	usz cmap_subtable;    // absolute offset of the chosen cmap subtable, 0 = none
	uint cmap_format;     // 4 or 12
	usz kern_pairs;       // absolute offset of the kern format 0 pair array
	uint kern_npairs;
	Table gpos;
	usz[MAX_GPOS_KERN_LOOKUPS] gpos_kern_lookups; // absolute offsets of the GPOS lookups of the `kern` feature, in lookup order
	uint gpos_kern_lookup_count;
}

<* Max number of GPOS `kern` feature lookups that are applied. *>
const MAX_GPOS_KERN_LOOKUPS = 16;

// ---------------------------------------------------------------------------
// Bounds-checked big-endian readers
// ---------------------------------------------------------------------------

<* Bounds-checked big-endian readers. *>
fn uint? read_u8(char[] d, usz off) @private
{
	if (off >= d.len) return INVALID_FONT~;
	return d[off];
}

<* Read a big-endian u16. *>
fn uint? read_u16(char[] d, usz off) @private
{
	if (off + 2 > d.len) return INVALID_FONT~;
	return (uint)d[off] << 8 | (uint)d[off + 1];
}

<* Read a big-endian i16. *>
fn int? read_i16(char[] d, usz off) @private
{
	return (int)(short)(ushort)read_u16(d, off)!;
}

<* Read a big-endian u32. *>
fn uint? read_u32(char[] d, usz off) @private
{
	if (off + 4 > d.len) return INVALID_FONT~;
	return (uint)d[off] << 24 | (uint)d[off + 1] << 16 | (uint)d[off + 2] << 8 | (uint)d[off + 3];
}

<* Read a signed 2.14 fixed point number. *>
fn float? read_f2dot14(char[] d, usz off) @private
{
	return (float)read_i16(d, off)! / 16384.0f;
}

// ---------------------------------------------------------------------------
// Parsing
// ---------------------------------------------------------------------------

<*
 Parse a TrueType font (or the font at `index` of a TrueType collection; `index` is ignored for a single font).
 The data is not copied and must outlive the returned FontFile.

 @param data : "The raw .ttf / .ttc file contents"
 @param index : "Which face of a collection"
 @return "The parsed font"
 @return? INVALID_FONT, UNSUPPORTED_FONT
*>
fn FontFile? parse(char[] data, uint index = 0)
{
	FontFile f = { .data = data };
	usz base = 0;
	uint version = read_u32(data, 0)!;
	if (version == TAG_TTCF)
	{
		uint count = read_u32(data, 8)!;
		if (count == 0 || index >= count) return INVALID_FONT~;
		base = read_u32(data, 12 + 4 * (usz)index)!;
		version = read_u32(data, base)!;
	}
	if (version != SFNT_VERSION_1 && version != TAG_TRUE && version != TAG_OTTO) return INVALID_FONT~;

	bool has_cff = false;
	uint num_tables = read_u16(data, base + 4)!;
	for (uint i = 0; i < num_tables; i++)
	{
		usz rec = base + 12 + 16 * (usz)i;
		uint tag = read_u32(data, rec)!;
		Table t = { read_u32(data, rec + 8)!, read_u32(data, rec + 12)! };
		if (t.offset == 0 || (ulong)t.offset + t.length > (ulong)data.len) return INVALID_FONT~;
		switch (tag)
		{
			case TAG_HEAD: f.head = t;
			case TAG_HHEA: f.hhea = t;
			case TAG_HMTX: f.hmtx = t;
			case TAG_MAXP: f.maxp = t;
			case TAG_CMAP: f.cmap = t;
			case TAG_LOCA: f.loca = t;
			case TAG_GLYF: f.glyf = t;
			case TAG_KERN: f.kern = t;
			case TAG_GPOS: f.gpos = t;
			case TAG_FVAR: f.fvar = t;
			case TAG_NAME: f.name = t;
			case TAG_CFF:
			case TAG_CFF2: has_cff = true;
			default: break;
		}
	}
	if (!f.glyf.present() || !f.loca.present())
	{
		if (has_cff || version == TAG_OTTO) return UNSUPPORTED_FONT~;
		return INVALID_FONT~;
	}
	if (!f.head.present() || !f.hhea.present() || !f.hmtx.present() || !f.maxp.present()) return INVALID_FONT~;

	// head
	if (f.head.length < 54) return INVALID_FONT~;
	f.units_per_em = (int)read_u16(data, f.head.offset + 18)!;
	if (f.units_per_em < 16 || f.units_per_em > 16384) return INVALID_FONT~;
	int loca_format = read_i16(data, f.head.offset + 50)!;
	if (loca_format != 0 && loca_format != 1) return INVALID_FONT~;
	f.long_loca = loca_format == 1;

	// maxp
	if (f.maxp.length < 6) return INVALID_FONT~;
	f.num_glyphs = read_u16(data, f.maxp.offset + 4)!;
	if (f.num_glyphs == 0) return INVALID_FONT~;

	// hhea
	if (f.hhea.length < 36) return INVALID_FONT~;
	f.ascender = read_i16(data, f.hhea.offset + 4)!;
	f.descender = read_i16(data, f.hhea.offset + 6)!;
	f.line_gap = read_i16(data, f.hhea.offset + 8)!;
	f.num_h_metrics = read_u16(data, f.hhea.offset + 34)!;
	if (f.num_h_metrics == 0 || f.num_h_metrics > f.num_glyphs) return INVALID_FONT~;
	if ((ulong)f.num_h_metrics * 4 > f.hmtx.length) return INVALID_FONT~;

	// loca
	ulong loca_needed = ((ulong)f.num_glyphs + 1) * (f.long_loca ? 4UL : 2UL);
	if (loca_needed > f.loca.length) return INVALID_FONT~;

	// cmap (optional: a font without a usable cmap maps everything to glyph 0)
	if (f.cmap.present()) f.select_cmap()!;

	// kern (optional, ignore if malformed)
	if (f.kern.present())
	{
		if (catch f.select_kern())
		{
			f.kern_pairs = 0;
			f.kern_npairs = 0;
		}
	}
	// GPOS pair kerning (optional, ignore if malformed)
	if (f.gpos.present())
	{
		if (catch f.select_gpos_kern()) f.gpos_kern_lookup_count = 0;
	}
	return f;
}

<* Collect the lookups of the GPOS `kern` feature (of every script), sorted in lookup-list order. *>
fn void? FontFile.select_gpos_kern(&self)
{
	char[] d = self.data[:(usz)self.gpos.offset + self.gpos.length];
	usz gpos = self.gpos.offset;
	usz feature_list = gpos + read_u16(d, gpos + 6)!;
	usz lookup_list = gpos + read_u16(d, gpos + 8)!;
	uint num_lookups = read_u16(d, lookup_list)!;
	uint num_features = read_u16(d, feature_list)!;
	uint[MAX_GPOS_KERN_LOOKUPS] indices;
	uint count = 0;
	for (uint i = 0; i < num_features; i++)
	{
		usz rec = feature_list + 2 + 6 * (usz)i;
		if (read_u32(d, rec)! != 0x6B65726E) continue; // 'kern'
		usz feature = feature_list + read_u16(d, rec + 4)!;
		uint n = read_u16(d, feature + 2)!;
		for (uint k = 0; k < n; k++)
		{
			uint index = read_u16(d, feature + 4 + 2 * (usz)k)!;
			if (index >= num_lookups) continue;
			bool seen = false;
			for (uint m = 0; m < count; m++) if (indices[m] == index) seen = true;
			if (seen || count == MAX_GPOS_KERN_LOOKUPS) continue;
			// Keep sorted: lookups are applied in lookup-list order.
			uint at = count;
			while (at > 0 && indices[at - 1] > index)
			{
				indices[at] = indices[at - 1];
				at--;
			}
			indices[at] = index;
			count++;
		}
	}
	for (uint m = 0; m < count; m++)
	{
		self.gpos_kern_lookups[m] = lookup_list + read_u16(d, lookup_list + 2 + 2 * (usz)indices[m])!;
	}
	self.gpos_kern_lookup_count = count;
}

<* Index of `glyph` in an OpenType coverage table, or NOT_COVERED. *>
fn uint? coverage_index(char[] d, usz coverage, uint glyph) @private
{
	uint format = read_u16(d, coverage)!;
	uint n = read_u16(d, coverage + 2)!;
	uint lo = 0;
	uint hi = n;
	while (lo < hi)
	{
		uint mid = (lo + hi) / 2;
		if (format == 1)
		{
			uint g = read_u16(d, coverage + 4 + 2 * (usz)mid)!;
			if (g == glyph) return mid;
			if (g < glyph) { lo = mid + 1; } else { hi = mid; }
		}
		else if (format == 2)
		{
			usz rec = coverage + 4 + 6 * (usz)mid;
			uint start = read_u16(d, rec)!;
			uint end = read_u16(d, rec + 2)!;
			if (glyph < start) { hi = mid; } else if (glyph > end) { lo = mid + 1; } else { return read_u16(d, rec + 4)! + glyph - start; }
		}
		else
		{
			return INVALID_FONT~;
		}
	}
	return NOT_COVERED~;
}

<* `coverage_index`: the glyph is not in the coverage table. *>
excuse NOT_COVERED;

<* The class of `glyph` in an OpenType class definition table (0 if not listed). *>
fn uint? class_of(char[] d, usz class_def, uint glyph) @private
{
	uint format = read_u16(d, class_def)!;
	if (format == 1)
	{
		uint start = read_u16(d, class_def + 2)!;
		uint n = read_u16(d, class_def + 4)!;
		if (glyph < start || glyph >= start + n) return 0;
		return read_u16(d, class_def + 6 + 2 * (usz)(glyph - start))!;
	}
	if (format != 2) return INVALID_FONT~;
	uint n = read_u16(d, class_def + 2)!;
	uint lo = 0;
	uint hi = n;
	while (lo < hi)
	{
		uint mid = (lo + hi) / 2;
		usz rec = class_def + 4 + 6 * (usz)mid;
		uint start = read_u16(d, rec)!;
		uint end = read_u16(d, rec + 2)!;
		if (glyph < start) { hi = mid; } else if (glyph > end) { lo = mid + 1; } else { return read_u16(d, rec + 4)!; }
	}
	return 0;
}

<* Size in bytes of a GPOS ValueRecord of the given format. *>
fn usz value_record_size(uint format) @private => 2 * (usz)(format & 0xFF).popcount();

<* The XAdvance of a ValueRecord at `rec` (0 if the format has none). *>
fn int? value_x_advance(char[] d, usz rec, uint format) @private
{
	if (!(format & 0x4)) return 0;
	return read_i16(d, rec + 2 * (usz)(format & 0x3).popcount())!;
}

<*
 XAdvance adjustment of the first glyph by a PairPos subtable at `sub`.
 @return? NOT_COVERED : "the subtable does not apply to this pair"
*>
fn int? pair_pos(char[] d, usz sub, uint left, uint right) @private
{
	uint format = read_u16(d, sub)!;
	uint coverage = coverage_index(d, sub + read_u16(d, sub + 2)!, left)!;
	uint vf1 = read_u16(d, sub + 4)!;
	uint vf2 = read_u16(d, sub + 6)!;
	usz size1 = value_record_size(vf1);
	usz size2 = value_record_size(vf2);
	if (format == 1)
	{
		uint num_sets = read_u16(d, sub + 8)!;
		if (coverage >= num_sets) return NOT_COVERED~;
		usz set = sub + read_u16(d, sub + 10 + 2 * (usz)coverage)!;
		uint n = read_u16(d, set)!;
		usz rec_size = 2 + size1 + size2;
		uint lo = 0;
		uint hi = n;
		while (lo < hi)
		{
			uint mid = (lo + hi) / 2;
			usz rec = set + 2 + rec_size * (usz)mid;
			uint second = read_u16(d, rec)!;
			if (second == right) return value_x_advance(d, rec + 2, vf1);
			if (second < right) { lo = mid + 1; } else { hi = mid; }
		}
		return NOT_COVERED~;
	}
	if (format == 2)
	{
		uint class1 = class_of(d, sub + read_u16(d, sub + 8)!, left)!;
		uint class2 = class_of(d, sub + read_u16(d, sub + 10)!, right)!;
		uint class1_count = read_u16(d, sub + 12)!;
		uint class2_count = read_u16(d, sub + 14)!;
		if (class1 >= class1_count || class2 >= class2_count) return NOT_COVERED~;
		usz rec = sub + 16 + ((usz)class1 * class2_count + class2) * (size1 + size2);
		return value_x_advance(d, rec, vf1);
	}
	return NOT_COVERED~;
}

<* GPOS `kern` feature pair adjustment between two glyphs, in font units (0 if none). *>
fn int FontFile.gpos_kerning(&self, uint left_glyph, uint right_glyph)
{
	char[] d = self.data[:(usz)self.gpos.offset + self.gpos.length];
	int total = 0;
	for (uint i = 0; i < self.gpos_kern_lookup_count; i++)
	{
		usz lookup = self.gpos_kern_lookups[i];
		uint type = read_u16(d, lookup) ?? 0;
		uint n = read_u16(d, lookup + 4) ?? 0;
		for (uint k = 0; k < n; k++)
		{
			usz sub = lookup + (read_u16(d, lookup + 6 + 2 * (usz)k) ?? 0);
			uint sub_type = type;
			if (type == 9) // extension
			{
				sub_type = read_u16(d, sub + 2) ?? 0;
				sub += read_u32(d, sub + 4) ?? 0;
			}
			if (sub_type != 2) continue;
			int? adjust = pair_pos(d, sub, left_glyph, right_glyph);
			if (try adjust)
			{
				total += adjust;
				break; // the first subtable that applies wins
			}
		}
	}
	return total;
}

<* Choose the best unicode cmap subtable (format 4 or 12). *>
fn void? FontFile.select_cmap(&self)
{
	char[] d = self.data;
	usz cmap = self.cmap.offset;
	uint n = read_u16(d, cmap + 2)!;
	int best = 0;
	for (uint i = 0; i < n; i++)
	{
		usz rec = cmap + 4 + 8 * (usz)i;
		uint platform = read_u16(d, rec)!;
		uint encoding = read_u16(d, rec + 2)!;
		uint off = read_u32(d, rec + 4)!;
		if (off >= self.cmap.length) continue;
		usz sub = cmap + off;
		uint format = read_u16(d, sub) ?? 0;
		if (format != 4 && format != 12) continue;
		int score;
		switch
		{
			case platform == 3 && encoding == 10: score = 6;
			case platform == 3 && encoding == 1: score = 5;
			case platform == 0: score = format == 12 ? 4 : 3;
			case platform == 3 && encoding == 0: score = 1;
			default: continue;
		}
		if (score > best)
		{
			best = score;
			self.cmap_subtable = sub;
			self.cmap_format = format;
		}
	}
}

<* Locate the first horizontal format 0 subtable of the legacy (Microsoft) kern table. *>
fn void? FontFile.select_kern(&self)
{
	char[] d = self.data[:(usz)self.kern.offset + self.kern.length];
	usz pos = self.kern.offset;
	if (read_u16(d, pos)! != 0) return; // Apple kern (version 1.0) not supported
	uint n = read_u16(d, pos + 2)!;
	pos += 4;
	for (uint i = 0; i < n; i++)
	{
		uint length = read_u16(d, pos + 2)!;
		uint coverage = read_u16(d, pos + 4)!;
		uint format = coverage >> 8;
		// horizontal, not minimum, not cross-stream
		if (format == 0 && (coverage & 0x7) == 0x1)
		{
			uint npairs = read_u16(d, pos + 6)!;
			usz pairs = pos + 14;
			if (pairs + (usz)npairs * 6 > d.len) return INVALID_FONT~;
			self.kern_pairs = pairs;
			self.kern_npairs = npairs;
			return;
		}
		if (length < 6) return INVALID_FONT~;
		pos += length;
	}
}

// ---------------------------------------------------------------------------
// Queries
// ---------------------------------------------------------------------------

<*
 Map a unicode codepoint to a glyph index.
 @return "The glyph index, or 0 (the .notdef glyph) if the font has no glyph for it"
*>
fn uint FontFile.glyph_index(&self, uint codepoint)
{
	return self.lookup_glyph(codepoint) ?? 0;
}

<* Look up `cp` in the chosen cmap subtable. *>
fn uint? FontFile.lookup_glyph(&self, uint cp)
{
	if (self.cmap_subtable == 0) return 0;
	char[] d = self.data[:(usz)self.cmap.offset + self.cmap.length];
	usz sub = self.cmap_subtable;
	uint glyph;
	switch (self.cmap_format)
	{
		case 4:
			if (cp > 0xFFFF) return 0;
			uint seg_x2 = read_u16(d, sub + 6)!;
			uint segs = seg_x2 / 2;
			usz ends = sub + 14;
			usz starts = ends + seg_x2 + 2;
			usz deltas = starts + seg_x2;
			usz ranges = deltas + seg_x2;
			// first segment whose endCode >= cp
			uint lo = 0;
			uint hi = segs;
			while (lo < hi)
			{
				uint mid = (lo + hi) / 2;
				if (read_u16(d, ends + 2 * (usz)mid)! < cp)
				{
					lo = mid + 1;
				}
				else
				{
					hi = mid;
				}
			}
			if (lo >= segs) return 0;
			usz seg = 2 * (usz)lo;
			uint start = read_u16(d, starts + seg)!;
			if (start > cp) return 0;
			uint delta = read_u16(d, deltas + seg)!;
			uint range_offset = read_u16(d, ranges + seg)!;
			if (range_offset == 0)
			{
				glyph = (cp + delta) & 0xFFFF;
			}
			else
			{
				glyph = read_u16(d, ranges + seg + range_offset + 2 * (usz)(cp - start))!;
				if (glyph != 0) glyph = (glyph + delta) & 0xFFFF;
			}
		case 12:
			uint ngroups = read_u32(d, sub + 12)!;
			usz groups = sub + 16;
			uint lo = 0;
			uint hi = ngroups;
			while (lo < hi)
			{
				uint mid = (lo + hi) / 2;
				usz g = groups + 12 * (usz)mid;
				uint start = read_u32(d, g)!;
				uint end = read_u32(d, g + 4)!;
				if (cp < start)
				{
					hi = mid;
				}
				else if (cp > end)
				{
					lo = mid + 1;
				}
				else
				{
					glyph = read_u32(d, g + 8)! + (cp - start);
					break;
				}
			}
		default:
			return 0;
	}
	return glyph < self.num_glyphs ? glyph : 0;
}

<*
 Horizontal metrics of a glyph in font units.
*>
fn HMetrics FontFile.h_metrics(&self, uint glyph)
{
	char[] d = self.data[:(usz)self.hmtx.offset + self.hmtx.length];
	usz h = self.hmtx.offset;
	uint n = self.num_h_metrics;
	if (n == 0) return {};
	if (glyph < n)
	{
		usz rec = h + 4 * (usz)glyph;
		return { (int)(read_u16(d, rec) ?? 0), read_i16(d, rec + 2) ?? 0 };
	}
	int advance = (int)(read_u16(d, h + 4 * (usz)(n - 1)) ?? 0);
	int lsb = read_i16(d, h + 4 * (usz)n + 2 * (usz)(glyph - n)) ?? 0;
	return { advance, lsb };
}

<*
 Kerning between two glyphs, in font units (0 if none): GPOS `kern` feature pair positioning if the font has it,
 else the legacy `kern` table.
*>
fn int FontFile.kerning(&self, uint left_glyph, uint right_glyph)
{
	// A shaper applies the GPOS `kern` feature, and only falls back to the legacy table without it:
	if (self.gpos_kern_lookup_count > 0) return self.gpos_kerning(left_glyph, right_glyph);
	if (self.kern_npairs == 0) return 0;
	char[] d = self.data;
	uint key = left_glyph << 16 | (right_glyph & 0xFFFF);
	uint lo = 0;
	uint hi = self.kern_npairs;
	while (lo < hi)
	{
		uint mid = (lo + hi) / 2;
		usz rec = self.kern_pairs + 6 * (usz)mid;
		uint k = read_u32(d, rec) ?? 0;
		if (k < key)
		{
			lo = mid + 1;
		}
		else if (k > key)
		{
			hi = mid;
		}
		else
		{
			return read_i16(d, rec + 4) ?? 0;
		}
	}
	return 0;
}

<*
 Scale (pixels per font unit) such that ascent - descent == px, like ab_glyph's PxScale.
 @require px >= 0
*>
fn float FontFile.scale_for_pixel_height(&self, float px)
{
	int height = self.ascender - self.descender;
	if (height <= 0) height = self.units_per_em;
	return px / (float)height;
}

<* Byte range [start, end) of a glyph inside the font data. start == end for empty glyphs. *>
fn usz[2]? FontFile.glyph_range(&self, uint glyph)
{
	if (glyph >= self.num_glyphs) return { 0, 0 };
	char[] d = self.data;
	uint a;
	uint b;
	if (self.long_loca)
	{
		usz rec = self.loca.offset + 4 * (usz)glyph;
		a = read_u32(d, rec)!;
		b = read_u32(d, rec + 4)!;
	}
	else
	{
		usz rec = self.loca.offset + 2 * (usz)glyph;
		a = read_u16(d, rec)! * 2;
		b = read_u16(d, rec + 2)! * 2;
	}
	if (a > b || b > self.glyf.length) return INVALID_FONT~;
	if (a == b) return { 0, 0 };
	if (b - a < 10) return INVALID_FONT~;
	return { self.glyf.offset + a, self.glyf.offset + b };
}

<*
 The glyph's bounding box `{ xmin, ymin, xmax, ymax }` from its glyf header, in font units (y up).
 @return? NO_OUTLINE : "for empty glyphs (no contours) or unreadable glyphs"
*>
fn int[4]? FontFile.glyph_box(&self, uint glyph)
{
	usz[2]? r = self.glyph_range(glyph);
	if (catch r) return NO_OUTLINE~;
	if (r[0] == r[1]) return NO_OUTLINE~;
	char[] d = self.data[:r[1]];
	int ncontours = read_i16(d, r[0]) ?? 0;
	if (ncontours == 0) return NO_OUTLINE~;
	int[4] out;
	for (int i = 0; i < 4; i++)
	{
		int? v = read_i16(d, r[0] + 2 + 2 * (usz)i);
		if (catch v) return NO_OUTLINE~;
		out[i] = v;
	}
	return out;
}

<* True if the glyph is a composite glyph (built from other glyphs). *>
fn bool FontFile.is_composite(&self, uint glyph)
{
	usz[2]? r = self.glyph_range(glyph);
	if (catch r) return false;
	if (r[0] == r[1]) return false;
	return (read_i16(self.data[:r[1]], r[0]) ?? 0) < 0;
}

// ---------------------------------------------------------------------------
// Outlines
// ---------------------------------------------------------------------------

<* A line (is_quad == false, ctrl unused) or a quadratic bezier segment. *>
struct OutlineSegment
{
	Point p0;
	Point ctrl;
	Point p1;
	bool is_quad;
}

<* The segments of a glyph outline. *>
alias SegmentList = List{OutlineSegment};

<* Affine transform: x' = a*x + c*y + e, y' = b*x + d*y + f *>
struct Affine
{
	float a, b, c, d, e, f;
}

<* The identity transform. *>
const Affine IDENTITY = { 1, 0, 0, 1, 0, 0 };

<* Transform a point. *>
fn Point Affine.apply(self, Point p) @inline
{
	return { self.a * p.x + self.c * p.y + self.e, self.b * p.x + self.d * p.y + self.f };
}

<* The transform that applies `self` first, then `outer`. *>
fn Affine Affine.then(self, Affine outer)
{
	return {
		outer.a * self.a + outer.c * self.b,
		outer.b * self.a + outer.d * self.b,
		outer.a * self.c + outer.c * self.d,
		outer.b * self.c + outer.d * self.d,
		outer.a * self.e + outer.c * self.f + outer.e,
		outer.b * self.e + outer.d * self.f + outer.f,
	};
}

<*
 Append the glyph's outline (font units, y up) to `out`. Composite glyphs are flattened.
 @param [&inout] out : "Receives the outline segments"
 @return? INVALID_FONT
*>
fn void? FontFile.glyph_outline(&self, uint glyph, SegmentList* out)
{
	return self.build_outline(glyph, IDENTITY, out, 0);
}

<* Append the outline of a glyph, recursing into composite components. *>
fn void? FontFile.build_outline(&self, uint glyph, Affine xf, SegmentList* out, int depth)
{
	if (depth > MAX_COMPOSITE_DEPTH) return INVALID_FONT~;
	usz[2] r = self.glyph_range(glyph)!;
	if (r[0] == r[1]) return;
	char[] d = self.data[:r[1]];  // never read past the end of this glyph
	int ncontours = read_i16(d, r[0])!;
	if (ncontours >= 0) return simple_outline(d, r[0], (uint)ncontours, xf, out);

	usz p = (usz)r[0] + 10;
	while (true)
	{
		uint flags = read_u16(d, p)!;
		uint component = read_u16(d, p + 2)!;
		p += 4;
		float dx;
		float dy;
		bool xy = (flags & COMP_ARGS_ARE_XY_VALUES) != 0;
		if (flags & COMP_ARG_1_AND_2_ARE_WORDS != 0)
		{
			if (xy)
			{
				dx = read_i16(d, p)!;
				dy = read_i16(d, p + 2)!;
			}
			p += 4;
		}
		else
		{
			if (xy)
			{
				dx = (ichar)(char)read_u8(d, p)!;
				dy = (ichar)(char)read_u8(d, p + 1)!;
			}
			p += 2;
		}
		// Point-matching (non XY args) is not supported: treated as zero offset.
		Affine m = { 1, 0, 0, 1, dx, dy };
		if (flags & COMP_WE_HAVE_A_SCALE != 0)
		{
			m.a = m.d = read_f2dot14(d, p)!;
			p += 2;
		}
		else if (flags & COMP_X_AND_Y_SCALE != 0)
		{
			m.a = read_f2dot14(d, p)!;
			m.d = read_f2dot14(d, p + 2)!;
			p += 4;
		}
		else if (flags & COMP_TWO_BY_TWO != 0)
		{
			m.a = read_f2dot14(d, p)!;
			m.b = read_f2dot14(d, p + 2)!;
			m.c = read_f2dot14(d, p + 4)!;
			m.d = read_f2dot14(d, p + 6)!;
			p += 8;
		}
		if (flags & COMP_SCALED_COMPONENT_OFFSET != 0)
		{
			m.e = m.a * dx + m.c * dy;
			m.f = m.b * dx + m.d * dy;
		}
		self.build_outline(component, m.then(xf), out, depth + 1)!;
		if (flags & COMP_MORE_COMPONENTS == 0) break;
	}
}

<* Decode the points of a simple glyph into segments. *>
fn void? simple_outline(char[] d, usz pos, uint ncontours, Affine xf, SegmentList* out) @private
{
	if (ncontours == 0) return;
	usz ends_at = pos + 10;
	uint npts = read_u16(d, ends_at + 2 * (usz)(ncontours - 1))! + 1;
	usz p = ends_at + 2 * (usz)ncontours;
	uint instruction_len = read_u16(d, p)!;
	p += 2 + (usz)instruction_len;

	char[] flags = alloc::new_array(mem, char, (sz)npts);
	defer alloc::free(mem, flags.ptr);
	Point[] pts = alloc::new_array(mem, Point, (sz)npts);
	defer alloc::free(mem, pts.ptr);

	// flags
	for (uint i = 0; i < npts;)
	{
		char fl = (char)read_u8(d, p++)!;
		flags[i++] = fl;
		if (fl & FLAG_REPEAT != 0)
		{
			uint repeat = read_u8(d, p++)!;
			for (; repeat > 0 && i < npts; repeat--) flags[i++] = fl;
		}
	}
	// x coordinates
	int x = 0;
	for (uint i = 0; i < npts; i++)
	{
		char fl = flags[i];
		if (fl & FLAG_X_SHORT != 0)
		{
			int dx = (int)read_u8(d, p++)!;
			x += fl & FLAG_X_SAME != 0 ? dx : -dx;
		}
		else if (fl & FLAG_X_SAME == 0)
		{
			x += read_i16(d, p)!;
			p += 2;
		}
		pts[i].x = (float)x;
	}
	// y coordinates
	int y = 0;
	for (uint i = 0; i < npts; i++)
	{
		char fl = flags[i];
		if (fl & FLAG_Y_SHORT != 0)
		{
			int dy = (int)read_u8(d, p++)!;
			y += fl & FLAG_Y_SAME != 0 ? dy : -dy;
		}
		else if (fl & FLAG_Y_SAME == 0)
		{
			y += read_i16(d, p)!;
			p += 2;
		}
		pts[i].y = (float)y;
	}
	foreach (&pt : pts) *pt = xf.apply(*pt);

	uint start = 0;
	for (uint c = 0; c < ncontours; c++)
	{
		uint end = read_u16(d, ends_at + 2 * (usz)c)!;
		if (end < start || end >= npts) return INVALID_FONT~;
		emit_contour(pts[start..end], flags[start..end], out);
		start = end + 1;
	}
}

<* Convert one TrueType contour (on/off curve points) into lines and quadratic segments. *>
fn void emit_contour(Point[] pts, char[] flags, SegmentList* out) @private
{
	usz n = pts.len;
	if (n < 2) return;
	Point start;
	usz first = 0;
	usz last = n;
	if (flags[0] & FLAG_ON_CURVE != 0)
	{
		start = pts[0];
		first = 1;
	}
	else if (flags[n - 1] & FLAG_ON_CURVE != 0)
	{
		start = pts[n - 1];
		last = n - 1;
	}
	else
	{
		start = (pts[0] + pts[n - 1]) * 0.5f;
	}
	Point cur = start;
	Point ctrl;
	bool has_ctrl = false;
	for (usz i = first; i < last; i++)
	{
		Point q = pts[i];
		if (flags[i] & FLAG_ON_CURVE != 0)
		{
			push_segment(out, cur, ctrl, q, has_ctrl);
			cur = q;
			has_ctrl = false;
			continue;
		}
		if (has_ctrl)
		{
			Point mid = (ctrl + q) * 0.5f;
			out.push({ cur, ctrl, mid, true });
			cur = mid;
		}
		ctrl = q;
		has_ctrl = true;
	}
	push_segment(out, cur, ctrl, start, has_ctrl);
}

<* Append one segment. *>
fn void push_segment(SegmentList* out, Point from, Point ctrl, Point to, bool is_quad) @private @inline
{
	OutlineSegment seg = { from, is_quad ? ctrl : to, to, is_quad };
	out.push(seg);
}

// ---------------------------------------------------------------------------
// Rasterizer
// ---------------------------------------------------------------------------

<*
 Signed-area coverage accumulator (font-rs / ab_glyph_rasterizer style).
 Coordinates are in pixels with y down, (0,0) = top-left of the bitmap.
*>
struct Rasterizer
{
	int width;
	int height;
	int stride;       // width + 2: room for contributions right of the last column
	float[] acc;
	Allocator allocator;
}

<*
 @require width >= 0 && height >= 0
*>
fn void Rasterizer.init(&self, Allocator allocator, int width, int height)
{
	self.width = width;
	self.height = height;
	self.stride = width + 2;
	self.allocator = allocator;
	self.acc = alloc::new_array(allocator, float, (sz)self.stride * height);
}

<* Release the accumulation buffer. *>
fn void Rasterizer.free(&self)
{
	if (self.acc.ptr) alloc::free(self.allocator, self.acc.ptr);
	self.acc = {};
}

<* True if `v` is neither infinite nor NaN. *>
fn bool is_finite(float v) @inline @private => v - v == 0.0f;

<* Clamp `v` into [lo, hi]. *>
fn float clampf(float v, float lo, float hi) @inline @private => v < lo ? lo : (v > hi ? hi : v);

<* Accumulate the signed area of a line segment. *>
fn void Rasterizer.draw_line(&self, Point p0, Point p1)
{
	if (!is_finite(p0.x) || !is_finite(p0.y) || !is_finite(p1.x) || !is_finite(p1.y)) return;
	if (math::abs(p0.y - p1.y) <= 1e-7f) return;
	float w = (float)self.width;
	float dir = 1.0f;
	if (p0.y > p1.y)
	{
		dir = -1.0f;
		Point t = p0;
		p0 = p1;
		p1 = t;
	}
	float h = (float)self.height;
	if (p0.y >= h || p1.y <= 0.0f) return;
	float dxdy = (p1.x - p0.x) / (p1.y - p0.y);
	float x = p0.x;
	if (p0.y < 0.0f) x -= p0.y * dxdy;
	int y_start = p0.y < 0.0f ? 0 : (int)p0.y;
	int y_end = (int)math::ceil(math::min(p1.y, h));
	float[] a = self.acc;
	for (int y = y_start; y < y_end; y++)
	{
		sz line = (sz)y * self.stride;
		float dy = math::min((float)(y + 1), p1.y) - math::max((float)y, p0.y);
		float xnext = x + dxdy * dy;
		float d = dy * dir;
		float cx = clampf(x, 0, w);
		float cxn = clampf(xnext, 0, w);
		float x0 = math::min(cx, cxn);
		float x1 = math::max(cx, cxn);
		float x0floor = math::floor(x0);
		int x0i = (int)x0floor;
		float x1ceil = math::ceil(x1);
		int x1i = (int)x1ceil;
		if (x1i <= x0i + 1)
		{
			float xmf = 0.5f * (cx + cxn) - x0floor;
			a[line + x0i] += d - d * xmf;
			a[line + x0i + 1] += d * xmf;
		}
		else
		{
			float s = 1.0f / (x1 - x0);
			float x0f = x0 - x0floor;
			float a0 = 0.5f * s * (1.0f - x0f) * (1.0f - x0f);
			float x1f = x1 - x1ceil + 1.0f;
			float am = 0.5f * s * x1f * x1f;
			a[line + x0i] += d * a0;
			if (x1i == x0i + 2)
			{
				a[line + x0i + 1] += d * (1.0f - a0 - am);
			}
			else
			{
				float a1 = s * (1.5f - x0f);
				a[line + x0i + 1] += d * (a1 - a0);
				for (int xi = x0i + 2; xi < x1i - 1; xi++) a[line + xi] += d * s;
				float a2 = a1 + (float)(x1i - x0i - 3) * s;
				a[line + x1i - 1] += d * (1.0f - a2 - am);
			}
			a[line + x1i] += d * am;
		}
		x = xnext;
	}
}

<* Accumulate a quadratic bezier by flattening it into line segments. *>
fn void Rasterizer.draw_quad(&self, Point p0, Point p1, Point p2)
{
	Point dev = p0 - 2.0f * p1 + p2;
	float devsq = dev.x * dev.x + dev.y * dev.y;
	if (!(devsq >= 0.333f))
	{
		self.draw_line(p0, p2);
		return;
	}
	// Max distance between curve and polyline is ~ 1 / (4 * sqrt(TOL)) px: TOL = 40 gives ~0.04 px.
	const float TOL = 40.0f;
	float steps = math::floor(math::sqrt(math::sqrt(TOL * devsq)));
	int n = 1 + (int)math::min(steps, 1000.0f);
	float inv = 1.0f / (float)n;
	Point prev = p0;
	for (int i = 1; i < n; i++)
	{
		float t = (float)i * inv;
		float mt = 1.0f - t;
		Point next = p0 * (mt * mt) + p1 * (2.0f * mt * t) + p2 * (t * t);
		self.draw_line(prev, next);
		prev = next;
	}
	self.draw_line(prev, p2);
}

<*
 Convert the accumulated signed area into coverage values in [0,1].
 @require out.len >= (sz)self.width * self.height
*>
fn void Rasterizer.accumulate(&self, float[] out)
{
	for (int y = 0; y < self.height; y++)
	{
		float sum = 0;
		sz row = (sz)y * self.stride;
		sz orow = (sz)y * self.width;
		for (int x = 0; x < self.width; x++)
		{
			sum += self.acc[row + x];
			out[orow + x] = math::min(math::abs(sum), 1.0f);
		}
	}
}

<*
 Rasterize a glyph.

 @param glyph : "The glyph index"
 @param scale : "Pixels per font unit, see scale_for_pixel_height"
 @param subpixel_x : "Horizontal shift in [0,1) applied before rasterizing"
 @param allocator : "Allocator for the coverage buffer (free with CoverageBitmap.free)"
 @return "The coverage bitmap; empty (width == 0) for blank glyphs"
 @return? INVALID_FONT
 @require scale >= 0
*>
fn CoverageBitmap? FontFile.rasterize(&self, Allocator allocator, uint glyph, float scale, float subpixel_x)
{
	SegmentList segs;
	segs.init(mem);
	defer segs.free();
	self.glyph_outline(glyph, &segs)!;
	if (segs.len() == 0 || scale <= 0) return {};

	Affine to_px = { scale, 0, 0, -scale, subpixel_x, 0 };
	float min_x = float::inf;
	float min_y = float::inf;
	float max_x = -float::inf;
	float max_y = -float::inf;
	foreach (&s : segs)
	{
		s.p0 = to_px.apply(s.p0);
		s.p1 = to_px.apply(s.p1);
		s.ctrl = to_px.apply(s.ctrl);
		min_x = math::min(min_x, s.p0.x, s.p1.x, s.ctrl.x);
		min_y = math::min(min_y, s.p0.y, s.p1.y, s.ctrl.y);
		max_x = math::max(max_x, s.p0.x, s.p1.x, s.ctrl.x);
		max_y = math::max(max_y, s.p0.y, s.p1.y, s.ctrl.y);
	}
	if (!is_finite(min_x) || !is_finite(min_y) || !is_finite(max_x) || !is_finite(max_y)) return INVALID_FONT~;
	float fl = math::floor(min_x);
	float ft = math::floor(min_y);
	float fw = math::ceil(max_x) - fl;
	float fh = math::ceil(max_y) - ft;
	if (fw > MAX_BITMAP_DIM || fh > MAX_BITMAP_DIM || math::abs(fl) > 1e8f || math::abs(ft) > 1e8f) return INVALID_FONT~;
	int width = (int)fw;
	int height = (int)fh;
	if (width <= 0 || height <= 0) return {};

	Rasterizer r;
	r.init(mem, width, height);
	defer r.free();
	Point origin = { fl, ft };
	foreach (s : segs)
	{
		if (s.is_quad)
		{
			r.draw_quad(s.p0 - origin, s.ctrl - origin, s.p1 - origin);
		}
		else
		{
			r.draw_line(s.p0 - origin, s.p1 - origin);
		}
	}
	float[] coverage = alloc::new_array(allocator, float, (sz)width * height);
	r.accumulate(coverage);
	return { width, height, (int)fl, (int)ft, coverage };
}

// ---------------------------------------------------------------------------
// Character map enumeration, variation axes and names
// ---------------------------------------------------------------------------

<* Callback of `FontFile.for_each_codepoint`. *>
alias CodepointFn = fn void(uint codepoint, uint glyph, void* user);

<* Call `f` for every codepoint the chosen cmap subtable maps to a real glyph (not .notdef), in ascending order. *>
fn void FontFile.for_each_codepoint(&self, CodepointFn f, void* user)
{
	if (self.cmap_subtable == 0) return;
	char[] d = self.data[:(usz)self.cmap.offset + self.cmap.length];
	usz sub = self.cmap_subtable;
	switch (self.cmap_format)
	{
		case 4:
			uint seg_x2 = read_u16(d, sub + 6) ?? 0;
			uint segs = seg_x2 / 2;
			usz ends = sub + 14;
			usz starts = ends + seg_x2 + 2;
			for (uint i = 0; i < segs; i++)
			{
				uint end = read_u16(d, ends + 2 * (usz)i) ?? 0;
				uint start = read_u16(d, starts + 2 * (usz)i) ?? 0xFFFF;
				if (start == 0xFFFF) continue;
				for (uint cp = start; cp <= end && cp < 0xFFFF; cp++)
				{
					uint g = self.glyph_index(cp);
					if (g) f(cp, g, user);
				}
			}
		case 12:
			uint ngroups = read_u32(d, sub + 12) ?? 0;
			usz groups = sub + 16;
			for (uint i = 0; i < ngroups; i++)
			{
				usz g = groups + 12 * (usz)i;
				uint start = read_u32(d, g) ?? 1;
				uint end = read_u32(d, g + 4) ?? 0;
				uint first = read_u32(d, g + 8) ?? 0;
				if (end > 0x10FFFF) end = 0x10FFFF;
				for (uint cp = start; cp <= end && start <= end; cp++)
				{
					uint glyph = first + (cp - start);
					if (glyph != 0 && glyph < self.num_glyphs) f(cp, glyph, user);
					if (cp == 0x10FFFF) break;
				}
			}
		default:
			return;
	}
}

<* One axis of the `fvar` table of a variable font. *>
struct VariationAxisRecord
{
	<* The axis tag, e.g. 'wght', big-endian packed. *>
	uint tag;
	<* Minimum, default and maximum coordinate. *>
	float min_value;
	float default_value;
	float max_value;
	<* The HIDDEN_AXIS flag. *>
	bool hidden;
	<* The `name` table id of the axis name. *>
	uint name_id;
}

<* The variation axes of the font (empty for static fonts or a malformed `fvar`), allocated with `allocator`. *>
fn VariationAxisRecord[] FontFile.variation_axes(&self, Allocator allocator)
{
	if (!self.fvar.present() || self.fvar.length < 16) return {};
	char[] d = self.data[:(usz)self.fvar.offset + self.fvar.length];
	usz t = self.fvar.offset;
	uint axes_offset = read_u16(d, t + 4) ?? 0;
	uint count = read_u16(d, t + 8) ?? 0;
	uint axis_size = read_u16(d, t + 10) ?? 0;
	if (axes_offset == 0 || axis_size < 20 || (ulong)axes_offset + (ulong)count * axis_size > self.fvar.length) return {};
	VariationAxisRecord[] out = alloc::new_array(allocator, VariationAxisRecord, (sz)count);
	for (uint i = 0; i < count; i++)
	{
		usz a = t + axes_offset + (usz)i * axis_size;
		out[i] = {
			.tag = read_u32(d, a) ?? 0,
			.min_value = (float)(int)(read_u32(d, a + 4) ?? 0) / 65536.0f,
			.default_value = (float)(int)(read_u32(d, a + 8) ?? 0) / 65536.0f,
			.max_value = (float)(int)(read_u32(d, a + 12) ?? 0) / 65536.0f,
			.hidden = ((read_u16(d, a + 16) ?? 0) & 1) != 0,
			.name_id = read_u16(d, a + 18) ?? 0,
		};
	}
	return out;
}

<*
 The English (or else the first) string with this id from the `name` table, as UTF-8 allocated with `allocator`.
 The caller owns the result: free it with `allocator` (also when it is empty).
 @return? NO_NAME
*>
fn String? FontFile.localized_name(&self, Allocator allocator, uint name_id)
{
	if (!self.name.present() || self.name.length < 6) return NO_NAME~;
	char[] d = self.data[:(usz)self.name.offset + self.name.length];
	usz t = self.name.offset;
	uint count = read_u16(d, t + 2)!;
	uint storage = read_u16(d, t + 4)!;
	int best = -1;
	int best_score = 0;
	for (uint i = 0; i < count; i++)
	{
		usz r = t + 6 + 12 * (usz)i;
		uint platform = read_u16(d, r)!;
		uint encoding = read_u16(d, r + 2)!;
		uint language = read_u16(d, r + 4)!;
		if (read_u16(d, r + 6)! != name_id) continue;
		int score;
		switch
		{
			case platform == 3 && (encoding == 1 || encoding == 10) && language == 0x409: score = 4;
			case platform == 1 && encoding == 0 && language == 0: score = 3;
			case platform == 0 || platform == 3: score = 2;
			case platform == 1: score = 1;
			default: continue;
		}
		if (score > best_score) { best_score = score; best = (int)i; }
	}
	if (best < 0) return NO_NAME~;
	usz r = t + 6 + 12 * (usz)best;
	uint platform = read_u16(d, r)!;
	uint len = read_u16(d, r + 8)!;
	usz start = t + storage + read_u16(d, r + 10)!;
	if (start + len > d.len) return NO_NAME~;
	char[] raw = d[start:len];
	DString s;
	s.init(mem);
	defer s.free();
	if (platform == 1)
	{
		foreach (c : raw) s.append_char32(c); // Mac Roman: ASCII part is exact
	}
	else
	{
		for (usz i = 0; i + 1 < raw.len; i += 2)
		{
			uint u = (uint)raw[i] << 8 | raw[i + 1];
			if (u >= 0xD800 && u < 0xDC00 && i + 3 < raw.len)
			{
				uint lo = (uint)raw[i + 2] << 8 | raw[i + 3];
				u = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00);
				i += 2;
			}
			s.append_char32(u);
		}
	}
	return s.copy_str(allocator); // a String of its own: a DString's view can't be freed
}
