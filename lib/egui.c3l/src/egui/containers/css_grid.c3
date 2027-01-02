<*
 CssGrid: a CSS Grid layout container (a C3 extension: Rust egui only has the simple table-like `egui::Grid`; the
 design follows the CSS Grid Layout spec, and remembers sizes like the egui_flex crate by lucasmerlin).

   css_grid::new().columns({ track::fr(1), track::px(200), track::fr(2) }).gap(8).show(ui, fn (GridUi* g, void* user) {
       g.add(grid_item::new().span_columns(2), &&button::new("Wide"));
       g.add_ui(grid_item::new(), fn (Ui* ui, void* user) { ui.label("Cell"); });
   });

 It is named `CssGrid` because `egui::Grid` (and its crate-private helper `GridLayout`) already exist.

 egui is immediate mode, so the sizes of the children are not known before they are added. Like `Flex`, a CssGrid
 remembers the item settings and measured content sizes of the previous pass in egui memory (keyed by its id),
 places and sizes every track from them, measures the children again while adding them, and asks for a new pass
 (`Context.request_discard`) when anything changed. New children are added invisibly until they have been measured.
*>
module egui;
import emath, std::math @norecurse, std::collections::list;

<* The kind of a `TrackBreadth`. *>
enum TrackBreadthKind : char
{
	AUTO,    // sized by the content (CSS `auto`)
	POINTS,  // a fixed size in points (CSS `<length>`)
	PERCENT, // a percentage of the container size; `auto` when that is content-sized (CSS `<percentage>`)
	FR,      // a share of the leftover space (CSS `<flex>`, `fr`); only as a maximum
}

<* One bound of a track size (CSS `<track-breadth>`). *>
struct TrackBreadth
{
	TrackBreadthKind kind; // auto, points, percent or fr
	float value;           // points, percent (0..100) or fr
}

<* How a `Track` repeats (CSS `repeat()`). *>
enum TrackRepeat : char
{
	ONCE,      // a single track
	COUNT,     // `repeat_count` tracks (CSS `repeat(<n>, ...)`)
	AUTO_FILL, // as many as fit (CSS `repeat(auto-fill, ...)`)
	AUTO_FIT,  // as many as fit, empty ones collapsed (CSS `repeat(auto-fit, ...)`)
}

<*
 The size of a grid track (a column or row): `minmax(min, max)` (CSS `<track-size>`), possibly repeated
 (CSS `repeat()`). Build with the `track::` constructors: `track::px(100)`, `track::fr(1)`, `track::auto()`,
 `track::percent(25)`, `track::minmax(track::px(100), track::fr(1))`, `track::repeat(3, track::fr(1))`,
 `track::auto_fill(track::minmax(track::px(200), track::fr(1)))`.
*>
struct Track
{
	TrackBreadth min;         // smallest size (CSS minimum track sizing function)
	TrackBreadth max;         // largest size (CSS maximum track sizing function)
	TrackRepeat repeat;       // how it repeats
	uint repeat_count;        // copies, with `COUNT`
}

<* Is the maximum a share of the leftover space (an `fr` track)? *>
fn bool Track.is_flexible(&self) => self.max.kind == FR;

<* The auto-placement direction (CSS `grid-auto-flow`). *>
enum GridAutoFlow : char
{
	ROW,    // fill each row, adding rows as needed (CSS `row`, the default)
	COLUMN, // fill each column, adding columns as needed (CSS `column`)
}

<*
 Where a grid child goes and how it is aligned in its area (CSS `grid-column`, `grid-row`, `grid-area`,
 `justify-self`, `align-self`). A C3 extension. Build with `grid_item::new()`.

 Track indices are 0-based: `column(1, 2)` is CSS `grid-column: 2 / span 2`.
*>
struct GridItem
{
	bool has_column;      // is the column start set (else auto-placed)
	sz column_;          // first column (0-based)
	sz column_span_;     // columns spanned (at least 1)
	bool has_row;         // is the row start set (else auto-placed)
	sz row_;             // first row (0-based)
	sz row_span_;        // rows spanned (at least 1)
	uint area_hash;       // the named area (`grid-area: <name>`), hashed; 0: none
	bool has_justify_self; // is `justify_self_` set (else the container's `justify_items`)
	AlignItems justify_self_; // horizontal alignment in the area (CSS `justify-self`)
	bool has_align_self;  // is `align_self_` set (else the container's `align_items`)
	AlignItems align_self_; // vertical alignment in the area (CSS `align-self`)
}

<* Start at column `start` (0-based), spanning `span` columns (CSS `grid-column: <start + 1> / span <span>`). *>
fn GridItem GridItem.column(self, sz start, sz span = 1)
{
	self.has_column = true;
	self.column_ = start;
	self.column_span_ = math::max(span, (sz)1);
	return self;
}
<* Start at row `start` (0-based), spanning `span` rows (CSS `grid-row: <start + 1> / span <span>`). *>
fn GridItem GridItem.row(self, sz start, sz span = 1)
{
	self.has_row = true;
	self.row_ = start;
	self.row_span_ = math::max(span, (sz)1);
	return self;
}
<* Span `span` columns, auto-placed unless `column` is set (CSS `grid-column: span <span>`). *>
fn GridItem GridItem.span_columns(self, sz span) { self.column_span_ = math::max(span, (sz)1); return self; }
<* Span `span` rows, auto-placed unless `row` is set (CSS `grid-row: span <span>`). *>
fn GridItem GridItem.span_rows(self, sz span) { self.row_span_ = math::max(span, (sz)1); return self; }
<* Fill the named area of the container's `areas` template (CSS `grid-area: <name>`). *>
fn GridItem GridItem.area(self, String name) { self.area_hash = area_name_hash(name); return self; }
<* Horizontal alignment in the grid area, overriding the container's `justify_items` (CSS `justify-self`). *>
fn GridItem GridItem.justify_self(self, AlignItems align) { self.has_justify_self = true; self.justify_self_ = align; return self; }
<* Vertical alignment in the grid area, overriding the container's `align_items` (CSS `align-self`). *>
fn GridItem GridItem.align_self(self, AlignItems align) { self.has_align_self = true; self.align_self_ = align; return self; }

<* Same settings? *>
fn bool GridItem.equals(&self, GridItem* o)
{
	return self.has_column == o.has_column && self.column_ == o.column_ && self.column_span_ == o.column_span_
		&& self.has_row == o.has_row && self.row_ == o.row_ && self.row_span_ == o.row_span_
		&& self.area_hash == o.area_hash
		&& self.has_justify_self == o.has_justify_self && (!self.has_justify_self || self.justify_self_ == o.justify_self_)
		&& self.has_align_self == o.has_align_self && (!self.has_align_self || self.align_self_ == o.align_self_);
}

<* A non-zero hash of an area name (FNV-1a). *>
fn uint area_name_hash(String name)
{
	uint h = 2166136261;
	foreach (ch : name) h = (h ^ ch) * 16777619;
	return h == 0 ? 1 : h;
}

<* Where a grid child was placed: its first column and row and how many it spans (0-based). *>
struct GridPlacement
{
	sz column;      // first column
	sz column_span; // columns spanned
	sz row;         // first row
	sz row_span;    // rows spanned
}

<* The settings and measured sizes of one grid child, remembered between passes. *>
struct GridRecord
{
	GridItem item;          // its settings
	LayoutMeasure measure;  // its measured sizes
}

<* What a `CssGrid` remembers between passes (in egui memory, under its id). Owns its list. *>
struct CssGridState
{
	List{GridRecord} records; // one per child, in insertion order
}

<* Free the records. *>
fn void CssGridState.free(&self) => self.records.free();

<* Fills a CssGrid: called once per pass with the `GridUi` to add the children to. *>
alias GridFn = fn void(GridUi* grid, void* user);

<*
 A CSS Grid layout container (CSS `display: grid`). A C3 extension with no Rust egui equivalent (unlike the
 table-like `egui::Grid`).

 The columns and rows are given as track templates (`columns`, `rows`: points, `fr` fractions, `auto`, `minmax`,
 percent, `repeat` including `auto-fill` / `auto-fit`) or named areas (`areas`). Children are placed explicitly
 (`GridItem.column` / `row` / `area`) or automatically (`auto_flow`, optionally `dense`), creating implicit tracks
 (`auto_rows` / `auto_columns`) as needed. Items are aligned in their area with `justify_items` / `align_items` (or
 per item `justify_self` / `align_self`), and the tracks in the container with `justify_content` / `align_content`.

 Sizing: the grid is as wide as the available width (CSS block-level) and as high as its rows, unless `width` /
 `height` / `size` set a fixed size. Inside a sizing pass (`Ui.is_sizing_pass`) or with an infinite available width
 it is as wide as its columns.

 The track and area slices given to the builder are borrowed: they must stay valid until `show` returns.
*>
struct CssGrid
{
	Track[] columns_;              // explicit columns (CSS `grid-template-columns`), borrowed
	Track[] rows_;                 // explicit rows (CSS `grid-template-rows`), borrowed
	String[] areas_;               // named areas, one string per row (CSS `grid-template-areas`), borrowed
	Track auto_columns_;           // size of implicit columns (CSS `grid-auto-columns`, default auto)
	Track auto_rows_;              // size of implicit rows (CSS `grid-auto-rows`, default auto)
	GridAutoFlow auto_flow_;       // auto-placement direction (CSS `grid-auto-flow`)
	bool dense_;                   // fill holes (CSS `grid-auto-flow: dense`)
	bool has_gap;                  // is `gap_` set (else `spacing.item_spacing`)
	Vec2 gap_;                     // x: between columns (CSS `column-gap`), y: between rows (CSS `row-gap`)
	AlignItems justify_items_;     // horizontal alignment in the areas (CSS `justify-items`, default stretch)
	AlignItems align_items_;       // vertical alignment in the areas (CSS `align-items`, default stretch)
	JustifyContent justify_content_; // horizontal distribution of the columns (CSS `justify-content`, default stretch)
	JustifyContent align_content_; // vertical distribution of the rows (CSS `align-content`, default stretch)
	Vec2b has_size;                // per axis: is `size_` set
	Vec2 size_;                    // fixed size (CSS `width` / `height`)
	bool has_id_salt;              // is `id_salt_` set (else the parent's next auto id)
	IdSalt id_salt_;               // source of the persistent id
}

<* The explicit columns (CSS `grid-template-columns`). The slice is borrowed until `show` returns. *>
fn CssGrid CssGrid.columns(self, Track[] tracks) { self.columns_ = tracks; return self; }
<* The explicit rows (CSS `grid-template-rows`). The slice is borrowed until `show` returns. *>
fn CssGrid CssGrid.rows(self, Track[] tracks) { self.rows_ = tracks; return self; }
<* Same as `columns` (CSS `grid-template-columns`). *>
fn CssGrid CssGrid.template_columns(self, Track[] tracks) => self.columns(tracks);
<* Same as `rows` (CSS `grid-template-rows`). *>
fn CssGrid CssGrid.template_rows(self, Track[] tracks) => self.rows(tracks);
<*
 Named areas, one string per row with one whitespace-separated name per column, `.` for an unnamed cell
 (CSS `grid-template-areas`), e.g. `{ "head head", "nav main", "foot foot" }`. Each name must form a rectangle.
 The slice is borrowed until `show` returns.
*>
fn CssGrid CssGrid.areas(self, String[] rows) { self.areas_ = rows; return self; }
<* Same as `areas` (CSS `grid-template-areas`). *>
fn CssGrid CssGrid.template_areas(self, String[] rows) => self.areas(rows);
<* The size of implicit columns, created by placement past the explicit ones (CSS `grid-auto-columns`). Default auto. *>
fn CssGrid CssGrid.auto_columns(self, Track track) { self.auto_columns_ = track; return self; }
<* The size of implicit rows, created by placement past the explicit ones (CSS `grid-auto-rows`). Default auto. *>
fn CssGrid CssGrid.auto_rows(self, Track track) { self.auto_rows_ = track; return self; }
<* Fill rows or columns first when auto-placing (CSS `grid-auto-flow`). Default `ROW`. *>
fn CssGrid CssGrid.auto_flow(self, GridAutoFlow flow) { self.auto_flow_ = flow; return self; }
<* Fill earlier holes with later items when auto-placing (CSS `grid-auto-flow: dense`). *>
fn CssGrid CssGrid.dense(self, bool dense = true) { self.dense_ = dense; return self; }
<* The space between columns and between rows (CSS `gap`). Default: `spacing.item_spacing`. *>
fn CssGrid CssGrid.gap(self, float gap) { self.has_gap = true; self.gap_ = { gap, gap }; return self; }
<* The space between columns (x) and rows (y) (CSS `gap: <row-gap> <column-gap>`). *>
fn CssGrid CssGrid.gap2(self, Vec2 gap) { self.has_gap = true; self.gap_ = gap; return self; }
<* The space between columns (CSS `column-gap`). *>
fn CssGrid CssGrid.column_gap(self, float gap)
{
	if (!self.has_gap) self.gap_.y = gap;
	self.has_gap = true;
	self.gap_.x = gap;
	return self;
}
<* The space between rows (CSS `row-gap`). *>
fn CssGrid CssGrid.row_gap(self, float gap)
{
	if (!self.has_gap) self.gap_.x = gap;
	self.has_gap = true;
	self.gap_.y = gap;
	return self;
}
<* Horizontal alignment of the items in their areas (CSS `justify-items`). Default `STRETCH`. *>
fn CssGrid CssGrid.justify_items(self, AlignItems align) { self.justify_items_ = align; return self; }
<* Vertical alignment of the items in their areas (CSS `align-items`). Default `STRETCH`. *>
fn CssGrid CssGrid.align_items(self, AlignItems align) { self.align_items_ = align; return self; }
<* Horizontal distribution of the columns when they don't fill the width (CSS `justify-content`). Default `STRETCH`. *>
fn CssGrid CssGrid.justify_content(self, JustifyContent justify) { self.justify_content_ = justify; return self; }
<* Vertical distribution of the rows when they don't fill a fixed height (CSS `align-content`). Default `STRETCH`. *>
fn CssGrid CssGrid.align_content(self, JustifyContent align) { self.align_content_ = align; return self; }
<* A fixed width (CSS `width`). *>
fn CssGrid CssGrid.width(self, float w) { self.has_size.x = true; self.size_.x = w; return self; }
<* A fixed height (CSS `height`), giving `fr` rows and `align_content` space to distribute. *>
fn CssGrid CssGrid.height(self, float h) { self.has_size.y = true; self.size_.y = h; return self; }
<* A fixed size (CSS `width` and `height`). *>
fn CssGrid CssGrid.size(self, Vec2 size) { self.has_size = { true, true }; self.size_ = size; return self; }
<* A locally unique id for the remembered sizes (a String, IdSalt or integer). Default: the parent's next auto id. *>
macro CssGrid CssGrid.id_salt(self, salt) { self.has_id_salt = true; self.id_salt_ = egui::to_id_salt(salt); return self; }

<* A named area of the template: its hash and cells. *>
struct GridArea @private
{
	uint hash;
	sz col0, row0, col1, row1; // first and one-past-last column and row
}

<* The named areas of `rows` (CSS `grid-template-areas`); the grid size they need goes to `cols_out` / `rows_out`. *>
fn GridArea[] parse_grid_areas(String[] rows, sz* cols_out, sz* rows_out, Allocator scratch) @private
{
	List{GridArea} areas;
	areas.init(scratch, 8);
	sz max_cols = 0;
	foreach (r, row : rows)
	{
		sz col = 0;
		sz i = 0;
		while (i < row.len)
		{
			while (i < row.len && (row[i] == ' ' || row[i] == '\t')) i++;
			if (i >= row.len) break;
			sz start = i;
			while (i < row.len && row[i] != ' ' && row[i] != '\t') i++;
			String name = row[start:i - start];
			bool is_dot = true;
			foreach (ch : name) if (ch != '.') is_dot = false;
			if (!is_dot)
			{
				uint h = area_name_hash(name);
				bool found = false;
				foreach (&a : areas)
				{
					if (a.hash != h) continue;
					a.col0 = math::min(a.col0, col);
					a.row0 = math::min(a.row0, r);
					a.col1 = math::max(a.col1, col + 1);
					a.row1 = math::max(a.row1, r + 1);
					found = true;
				}
				if (!found) areas.push({ h, col, r, col + 1, r + 1 });
			}
			col++;
		}
		max_cols = math::max(max_cols, col);
	}
	*cols_out = max_cols;
	*rows_out = rows.len;
	return areas.array_view();
}

<* The definite size of a track breadth in a container of size `avail` (infinite: content-sized), or -1 if intrinsic or flexible. *>
fn float TrackBreadth.definite(self, float avail) @private
{
	switch (self.kind)
	{
		case POINTS: return sanitize_size(self.value);
		case PERCENT: return math::is_finite(avail) ? sanitize_size(self.value * 0.01f * avail) : -1.0f;
		default: return -1.0f;
	}
}

<*
 The explicit tracks of `template` (repeats expanded) for a container of size `avail` on that axis.
 `auto_fit_out[k]` tells whether track `k` came from an `auto-fit` repeat (and may be collapsed when empty).
*>
fn Track[] expand_tracks(Track[] template, float avail, float gap, bool** auto_fit_out, Allocator scratch) @private
{
	// The size of one repetition of auto-fill / auto-fit: the other tracks' definite sizes take their room first.
	float fixed = 0;
	sz fixed_count = 0;
	foreach (&t : template)
	{
		if (t.repeat == AUTO_FILL || t.repeat == AUTO_FIT) continue;
		float size = math::max(t.max.definite(avail), t.min.definite(avail));
		sz copies = t.repeat == COUNT ? (sz)t.repeat_count : 1;
		if (size > 0) fixed += size * (float)copies;
		fixed_count += copies;
	}
	List{Track} out;
	out.init(scratch, template.len + 4);
	List{bool} fit;
	fit.init(scratch, template.len + 4);
	bool had_auto_repeat = false;
	foreach (&t : template)
	{
		sz copies = 1;
		switch (t.repeat)
		{
			case ONCE: copies = 1;
			case COUNT: copies = (sz)t.repeat_count;
			case AUTO_FILL:
			case AUTO_FIT:
				copies = 1;
				if (had_auto_repeat) break;
				had_auto_repeat = true;
				float max = t.max.definite(avail);
				float min = t.min.definite(avail);
				float size = max >= 0 ? (min >= 0 ? math::max(min, max) : max) : min;
				if (size > 0 && math::is_finite(avail))
				{
					float room = avail - fixed - gap * (float)fixed_count;
					float n = math::floor((room + gap) / (size + gap));
					copies = n >= 1 ? (sz)math::min(n, 10000.0f) : 1;
				}
		}
		Track single = *t;
		single.repeat = ONCE;
		single.repeat_count = 1;
		for (sz k = 0; k < copies; k++)
		{
			out.push(single);
			fit.push(t.repeat == AUTO_FIT);
		}
	}
	*auto_fit_out = fit.entries;
	return out.array_view();
}

<* Is the rectangle of cells free in the occupancy grid? (`occ` is `blocks * inline_count`, row major by block.) *>
fn bool cells_free(List{bool}* occ, sz inline_count, sz b, sz i, sz span_b, sz span_i) @private
{
	if (i + span_i > inline_count) return false;
	for (sz bb = b; bb < b + span_b; bb++)
	{
		if ((bb + 1) * inline_count > occ.len()) return true; // past the rows made so far: free
		for (sz ii = i; ii < i + span_i; ii++) if ((*occ)[bb * inline_count + ii]) return false;
	}
	return true;
}

<* Mark a rectangle of cells as used, adding blocks (rows when flowing by row) as needed. *>
fn void cells_mark(List{bool}* occ, sz inline_count, sz b, sz i, sz span_b, sz span_i) @private
{
	while (occ.len() < (b + span_b) * inline_count) occ.push(false);
	for (sz bb = b; bb < b + span_b; bb++)
	{
		for (sz ii = i; ii < i + span_i && ii < inline_count; ii++) (*occ)[bb * inline_count + ii] = true;
	}
}

<*
 Size the tracks of one axis (CSS Grid 11.4–11.8, simplified): initialize, size to fit the items (single-span items
 first, then spanning items), maximize, expand the flexible (`fr`) tracks, stretch the `auto` tracks.
 `start` / `span` / `content` / `min_content` are per item along this axis. Collapsed tracks stay zero.
*>
fn float[] size_tracks(Track[] tracks, bool[] collapsed, float avail, float gap, sz[] start, sz[] span,
	float[] content, float[] min_content, bool stretch, Allocator scratch) @private
{
	sz n = tracks.len;
	float[] base = alloc::new_array(scratch, float, n);
	float[] limit = alloc::new_array(scratch, float, n);
	sz live = 0;
	foreach (k, &t : tracks)
	{
		if (collapsed[k]) continue;
		live++;
		float lo = t.min.definite(avail);
		float hi = t.is_flexible() ? float::inf : t.max.definite(avail);
		base[k] = lo >= 0 ? lo : 0.0f;
		limit[k] = hi >= 0 ? hi : (t.is_flexible() ? float::inf : 0.0f); // intrinsic max: grows with the content
		if (limit[k] < base[k]) limit[k] = base[k];
	}
	float gaps = live > 1 ? gap * (float)(live - 1) : 0.0f;

	// Size the tracks to fit their items: single-span items, then by increasing span.
	sz max_span = 1;
	foreach (s : span) max_span = math::max(max_span, s);
	for (sz pass_span = 1; pass_span <= max_span; pass_span++)
	{
		foreach (it, s : span)
		{
			if (s != pass_span) continue;
			sz first = start[it];
			sz last = math::min(first + s, n);
			bool crosses_flexible = false;
			float sum_base = 0;
			float sum_limit = 0;
			sz intrinsic_min = 0;
			sz intrinsic_max = 0;
			sz live_spanned = 0;
			for (sz k = first; k < last; k++)
			{
				if (collapsed[k]) continue;
				live_spanned++;
				if (tracks[k].is_flexible()) crosses_flexible = true;
				sum_base += base[k];
				sum_limit += math::is_finite(limit[k]) ? limit[k] : base[k];
				if (tracks[k].min.definite(avail) < 0) intrinsic_min++;
				if (!tracks[k].is_flexible() && tracks[k].max.definite(avail) < 0) intrinsic_max++;
			}
			if (live_spanned == 0) continue;
			// Items spanning several tracks with a flexible one are sized by the `fr` step instead (CSS 11.5).
			if (crosses_flexible && s > 1) continue;
			float inner_gaps = gap * (float)(live_spanned - 1);
			float extra_min = min_content[it] - inner_gaps - sum_base;
			if (extra_min > 0 && intrinsic_min > 0)
			{
				float each = extra_min / (float)intrinsic_min;
				for (sz k = first; k < last; k++)
				{
					if (!collapsed[k] && tracks[k].min.definite(avail) < 0) base[k] += each;
				}
			}
			float extra_max = content[it] - inner_gaps - sum_limit;
			if (extra_max > 0 && intrinsic_max > 0)
			{
				float each = extra_max / (float)intrinsic_max;
				for (sz k = first; k < last; k++)
				{
					if (!collapsed[k] && !tracks[k].is_flexible() && tracks[k].max.definite(avail) < 0) limit[k] = (math::is_finite(limit[k]) ? limit[k] : base[k]) + each;
				}
			}
		}
	}
	for (sz k = 0; k < n; k++) if (limit[k] < base[k]) limit[k] = base[k];

	// Maximize the tracks: grow the bases toward their limits with the free space.
	{
		float used = gaps;
		foreach (b : base) used += b;
		float free = math::is_finite(avail) ? avail - used : float::inf;
		for (int round = 0; round < 64 && free > 0.001f; round++)
		{
			sz growable = 0;
			for (sz k = 0; k < n; k++) if (!collapsed[k] && !tracks[k].is_flexible() && base[k] < limit[k]) growable++;
			if (growable == 0) break;
			float each = free / (float)growable;
			for (sz k = 0; k < n; k++)
			{
				if (collapsed[k] || tracks[k].is_flexible() || base[k] >= limit[k]) continue;
				float add = math::min(each, limit[k] - base[k]);
				base[k] += add;
				free -= add;
			}
			if (!math::is_finite(free)) break;
		}
	}

	// Expand the flexible tracks.
	float flex_sum = 0;
	for (sz k = 0; k < n; k++) if (!collapsed[k] && tracks[k].is_flexible()) flex_sum += sanitize_size(tracks[k].max.value);
	if (flex_sum > 0)
	{
		float fr_size;
		if (math::is_finite(avail))
		{
			// Find the size of 1fr, treating a track whose base is bigger than its share as inflexible.
			bool[] inflexible = alloc::new_array(scratch, bool, n);
			for (int round = 0; round < 64; round++)
			{
				float leftover = avail - gaps;
				float sum = 0;
				for (sz k = 0; k < n; k++)
				{
					if (collapsed[k]) continue;
					if (tracks[k].is_flexible() && !inflexible[k])
					{
						sum += sanitize_size(tracks[k].max.value);
					}
					else
					{
						leftover -= base[k];
					}
				}
				fr_size = sum > 0 ? math::max(leftover, 0.0f) / math::max(sum, 1.0f) : 0.0f;
				bool again = false;
				for (sz k = 0; k < n; k++)
				{
					if (collapsed[k] || !tracks[k].is_flexible() || inflexible[k]) continue;
					if (base[k] > fr_size * sanitize_size(tracks[k].max.value))
					{
						inflexible[k] = true;
						again = true;
					}
				}
				if (!again) break;
			}
		}
		else
		{
			// Content-sized: 1fr is the largest base / flex, and big enough for the items spanning flexible tracks.
			fr_size = 0;
			for (sz k = 0; k < n; k++)
			{
				if (collapsed[k] || !tracks[k].is_flexible()) continue;
				float f = sanitize_size(tracks[k].max.value);
				if (f > 0) fr_size = math::max(fr_size, f > 1 ? base[k] / f : base[k]);
			}
			foreach (it, s : span)
			{
				sz first = start[it];
				sz last = math::min(first + s, n);
				float flex = 0;
				float fixed = 0;
				sz live_spanned = 0;
				for (sz k = first; k < last; k++)
				{
					if (collapsed[k]) continue;
					live_spanned++;
					if (tracks[k].is_flexible())
					{
						flex += sanitize_size(tracks[k].max.value);
					}
					else
					{
						fixed += base[k];
					}
				}
				if (flex <= 0 || live_spanned == 0) continue;
				float need = content[it] - fixed - gap * (float)(live_spanned - 1);
				fr_size = math::max(fr_size, need / math::max(flex, 1.0f));
			}
		}
		for (sz k = 0; k < n; k++)
		{
			if (collapsed[k] || !tracks[k].is_flexible()) continue;
			base[k] = math::max(base[k], fr_size * sanitize_size(tracks[k].max.value));
		}
	}

	// Stretch the auto tracks into the free space (CSS `justify-content` / `align-content: normal`).
	if (stretch && math::is_finite(avail))
	{
		float used = gaps;
		foreach (b : base) used += b;
		float free = avail - used;
		sz autos = 0;
		for (sz k = 0; k < n; k++) if (!collapsed[k] && tracks[k].max.kind == AUTO) autos++;
		if (free > 0 && autos > 0)
		{
			for (sz k = 0; k < n; k++) if (!collapsed[k] && tracks[k].max.kind == AUTO) base[k] += free / (float)autos;
		}
	}
	for (sz k = 0; k < n; k++) base[k] = collapsed[k] ? 0.0f : sanitize_size(base[k]);
	return base;
}

<*
 The positions of tracks with sizes `sizes` in a container of size `avail` (infinite: content-sized), distributed
 with `justify`. Writes the start of each track to `pos` and returns the container size along the axis.
*>
fn float position_tracks(float[] sizes, bool[] collapsed, float avail, float gap, JustifyContent justify, float[] pos) @private
{
	sz live = 0;
	float total = 0;
	foreach (k, s : sizes)
	{
		if (collapsed[k]) continue;
		total += s + (live > 0 ? gap : 0.0f);
		live++;
	}
	float container = math::is_finite(avail) ? avail : total;
	float[<2>] dist = distribute_space(justify, container - total, live);
	float p = dist[0];
	foreach (k, s : sizes)
	{
		pos[k] = p;
		if (!collapsed[k]) p += s + gap + dist[1];
	}
	return container;
}

<* The track `k` of an axis: an explicit one, or `implicit` past them. *>
fn Track track_at(Track[] explicit, sz k, Track implicit) @private => k < explicit.len ? explicit[k] : implicit;

<*
 Place and lay out `items` with the measured sizes `measures` (both in insertion order) in a container whose inner
 size is `avail` (an infinite axis is sized by the content). Writes each item's rect, relative to the container's top
 left corner, to `out` and, if not empty, its cells to `placements`; returns the container size. Pure: the core of
 `CssGrid.show`, exposed for tests. `gap` is x: column gap, y: row gap.

 The steps follow CSS Grid: expand the templates (`repeat`, `auto-fill`, `auto-fit`), resolve named areas, place
 the items (explicit, then fixed-row, then auto-placed with `grid-auto-flow` and `dense`), add implicit tracks, size
 the columns then the rows (CSS Grid 11), distribute them (`justify-content` / `align-content`) and align the items
 in their areas (`justify-self` / `align-self`).

 @require items.len == measures.len && out.len >= items.len
 @require placements.len == 0 || placements.len >= items.len
*>
fn Vec2 CssGrid.compute_layout(&self, GridItem[] items, LayoutMeasure[] measures, Vec2 avail, Vec2 gap, Rect[] out,
	GridPlacement[] placements = {}, Allocator scratch = tmem)
{
	sz n = items.len;
	if (self.has_size.x) avail.x = self.size_.x;
	if (self.has_size.y) avail.y = self.size_.y;
	gap = { sanitize_size(gap.x), sanitize_size(gap.y) };
	if (math::is_finite(avail.x)) avail.x = sanitize_size(avail.x);
	if (math::is_finite(avail.y)) avail.y = sanitize_size(avail.y);

	// Templates and areas.
	sz area_cols;
	sz area_rows;
	GridArea[] areas = parse_grid_areas(self.areas_, &area_cols, &area_rows, scratch);
	bool* col_fit;
	bool* row_fit;
	Track[] explicit_cols = expand_tracks(self.columns_, avail.x, gap.x, &col_fit, scratch);
	Track[] explicit_rows = expand_tracks(self.rows_, avail.y, gap.y, &row_fit, scratch);
	sz explicit_ncols = math::max(explicit_cols.len, area_cols);
	sz explicit_nrows = math::max(explicit_rows.len, area_rows);

	// Resolve each item's definite positions ([0]: column, [1]: row).
	sz[<2>][] pos_start = alloc::new_array(scratch, sz[<2>], n);
	sz[<2>][] pos_span = alloc::new_array(scratch, sz[<2>], n);
	bool[<2>][] definite = alloc::new_array(scratch, bool[<2>], n);
	foreach (i, &it : items)
	{
		pos_span[i] = { math::max(it.column_span_, (sz)1), math::max(it.row_span_, (sz)1) };
		definite[i] = { it.has_column, it.has_row };
		pos_start[i] = { it.column_, it.row_ };
		if (it.area_hash)
		{
			foreach (&a : areas)
			{
				if (a.hash != it.area_hash) continue;
				pos_start[i] = { a.col0, a.row0 };
				pos_span[i] = { a.col1 - a.col0, a.row1 - a.row0 };
				definite[i] = { true, true };
				break;
			}
		}
		// Keep absurd indices from making huge grids.
		for (int ax = 0; ax < 2; ax++)
		{
			pos_start[i][ax] = math::min(pos_start[i][ax], (sz)100000);
			pos_span[i][ax] = math::min(pos_span[i][ax], (sz)1000);
		}
	}

	// Auto-placement (CSS Grid 8.5), in "inline" (fixed) and "block" (growing) axes.
	int ia = self.auto_flow_ == ROW ? 0 : 1; // the axis filled first
	int ba = 1 - ia;
	sz inline_count = ia == 0 ? explicit_ncols : explicit_nrows;
	for (sz i = 0; i < n; i++)
	{
		inline_count = math::max(inline_count, definite[i][ia] ? pos_start[i][ia] + pos_span[i][ia] : pos_span[i][ia]);
	}
	inline_count = math::max(inline_count, (sz)1);
	List{bool} occ;
	occ.init(scratch, inline_count * 4);
	// 1. Items with both positions.
	for (sz i = 0; i < n; i++)
	{
		if (definite[i][0] && definite[i][1]) cells_mark(&occ, inline_count, pos_start[i][ba], pos_start[i][ia], pos_span[i][ba], pos_span[i][ia]);
	}
	// 2. Items locked to a block (a row when flowing by row).
	bool[] locked = alloc::new_array(scratch, bool, n);
	for (sz i = 0; i < n; i++) locked[i] = definite[i][ba] && !definite[i][ia];
	for (sz i = 0; i < n; i++)
	{
		if (!locked[i]) continue;
		sz b = pos_start[i][ba];
		sz from = 0;
		if (!self.dense_)
		{
			// sparse: after the items placed earlier in this step in the same block
			for (sz j = 0; j < i; j++)
			{
				if (locked[j] && pos_start[j][ba] == b) from = math::max(from, pos_start[j][ia] + pos_span[j][ia]);
			}
		}
		sz col = from;
		while (!cells_free(&occ, inline_count, b, col, pos_span[i][ba], pos_span[i][ia]))
		{
			col++;
			if (col + pos_span[i][ia] > inline_count) break;
		}
		if (col + pos_span[i][ia] > inline_count) col = 0; // no room: overlap at the start of the block
		pos_start[i][ia] = col;
		definite[i][ia] = true;
		cells_mark(&occ, inline_count, b, col, pos_span[i][ba], pos_span[i][ia]);
	}
	// 3. The rest, in order.
	sz cursor_b = 0;
	sz cursor_i = 0;
	for (sz i = 0; i < n; i++)
	{
		if (definite[i][0] && definite[i][1]) continue;
		sz sb = pos_span[i][ba];
		sz si = pos_span[i][ia];
		if (self.dense_)
		{
			cursor_b = 0;
			cursor_i = 0;
		}
		if (definite[i][ia])
		{
			sz col = pos_start[i][ia];
			if (!self.dense_ && col < cursor_i) cursor_b++;
			while (!cells_free(&occ, inline_count, cursor_b, col, sb, si)) cursor_b++;
			pos_start[i][ba] = cursor_b;
			cursor_i = col + si;
		}
		else
		{
			while (true)
			{
				if (cursor_i + si > inline_count)
				{
					cursor_i = 0;
					cursor_b++;
					continue;
				}
				if (cells_free(&occ, inline_count, cursor_b, cursor_i, sb, si)) break;
				cursor_i++;
			}
			pos_start[i][ia] = cursor_i;
			pos_start[i][ba] = cursor_b;
			cursor_i += si;
		}
		definite[i] = { true, true };
		cells_mark(&occ, inline_count, pos_start[i][ba], pos_start[i][ia], sb, si);
	}

	// Track counts and implicit tracks.
	sz ncols = explicit_ncols;
	sz nrows = explicit_nrows;
	for (sz i = 0; i < n; i++)
	{
		ncols = math::max(ncols, pos_start[i][0] + pos_span[i][0]);
		nrows = math::max(nrows, pos_start[i][1] + pos_span[i][1]);
	}
	Track[] cols = alloc::new_array(scratch, Track, ncols);
	Track[] rows = alloc::new_array(scratch, Track, nrows);
	bool[] col_collapsed = alloc::new_array(scratch, bool, ncols);
	bool[] row_collapsed = alloc::new_array(scratch, bool, nrows);
	for (sz k = 0; k < ncols; k++) cols[k] = track_at(explicit_cols, k, self.auto_columns_);
	for (sz k = 0; k < nrows; k++) rows[k] = track_at(explicit_rows, k, self.auto_rows_);
	// auto-fit: empty repeated tracks collapse
	for (sz k = 0; k < explicit_cols.len; k++) col_collapsed[k] = col_fit[k];
	for (sz k = 0; k < explicit_rows.len; k++) row_collapsed[k] = row_fit[k];
	for (sz i = 0; i < n; i++)
	{
		for (sz k = pos_start[i][0]; k < pos_start[i][0] + pos_span[i][0]; k++) col_collapsed[k] = false;
		for (sz k = pos_start[i][1]; k < pos_start[i][1] + pos_span[i][1]; k++) row_collapsed[k] = false;
	}

	// Size the columns, then the rows (with the heights measured at the items' widths).
	sz[] start = alloc::new_array(scratch, sz, n);
	sz[] span = alloc::new_array(scratch, sz, n);
	float[] content = alloc::new_array(scratch, float, n);
	float[] min_content = alloc::new_array(scratch, float, n);
	for (sz i = 0; i < n; i++)
	{
		start[i] = pos_start[i][0];
		span[i] = pos_span[i][0];
		content[i] = sanitize_size(measures[i].content.x);
		min_content[i] = sanitize_size(measures[i].min_content.x);
	}
	float[] col_size = size_tracks(cols, col_collapsed, avail.x, gap.x, start, span, content, min_content, self.justify_content_ == STRETCH, scratch);
	for (sz i = 0; i < n; i++)
	{
		start[i] = pos_start[i][1];
		span[i] = pos_span[i][1];
		content[i] = sanitize_size(measures[i].content.y);
		min_content[i] = sanitize_size(measures[i].min_content.y);
	}
	float[] row_size = size_tracks(rows, row_collapsed, avail.y, gap.y, start, span, content, min_content, self.align_content_ == STRETCH, scratch);
	float[] col_pos = alloc::new_array(scratch, float, ncols);
	float[] row_pos = alloc::new_array(scratch, float, nrows);
	Vec2 size = {
		position_tracks(col_size, col_collapsed, avail.x, gap.x, self.justify_content_, col_pos),
		position_tracks(row_size, row_collapsed, avail.y, gap.y, self.align_content_, row_pos),
	};

	// Align the items in their areas.
	for (sz i = 0; i < n; i++)
	{
		GridItem* it = &items[i];
		Rect area;
		sz c0 = pos_start[i][0];
		sz c1 = c0 + pos_span[i][0] - 1;
		sz r0 = pos_start[i][1];
		sz r1 = r0 + pos_span[i][1] - 1;
		area.min = { col_pos[c0], row_pos[r0] };
		area.max = { col_pos[c1] + col_size[c1], row_pos[r1] + row_size[r1] };
		if (area.max.x < area.min.x) area.max.x = area.min.x;
		if (area.max.y < area.min.y) area.max.y = area.min.y;
		AlignItems[2] align = {
			it.has_justify_self ? it.justify_self_ : self.justify_items_,
			it.has_align_self ? it.align_self_ : self.align_items_,
		};
		Rect r = area;
		for (int ax = 0; ax < 2; ax++)
		{
			float room = area.max[ax] - area.min[ax];
			if (align[ax] == STRETCH) continue;
			// fit-content: the content size, at most the area (but at least the minimum content size)
			float len = math::max(math::min(sanitize_size(measures[i].content[ax]), room), sanitize_size(measures[i].min_content[ax]));
			float off = 0;
			switch (align[ax])
			{
				case END: off = room - len;
				case CENTER: off = (room - len) * 0.5f;
				default: off = 0;
			}
			r.min[ax] = area.min[ax] + off;
			r.max[ax] = r.min[ax] + len;
		}
		out[i] = r;
		if (placements.len) placements[i] = { c0, pos_span[i][0], r0, pos_span[i][1] };
	}
	return size;
}

<* The `Ui` given to a `GridFn`: add the grid children to it, in order, with `add` and `add_ui`. Valid for one pass. *>
struct GridUi
{
	Ui* ui;                       // the container's Ui (the items are its children)
	Id id;                        // the container id (its state in egui memory)
	Pos2 origin;                  // top left corner of the container
	Rect measure_rect;            // where items without a remembered size are measured (invisibly)
	Rect[] slots;                 // the item rects laid out from the remembered state (frame memory)
	LayoutMeasure[] measures;     // the remembered sizes the slots were laid out from (frame memory)
	GridPlacement[] placements;   // the cells of the remembered items (frame memory)
	List{GridRecord} records;     // the items added this pass (frame memory)
	bool needs_new_pass;          // was an item added without a remembered size?
}

<* The `Ui` holding the items (for painting behind them, etc.). *>
fn Ui* GridUi.get_ui(&self) => self.ui;
<* How many items have been added so far this pass. *>
fn sz GridUi.len(&self) => self.records.len();
<*
 The cells item `index` was placed in (as laid out from the remembered state of the previous pass).
 @return? NOT_FOUND : "if the item has not been laid out yet"
*>
fn GridPlacement? GridUi.placement(&self, sz index)
{
	if (index >= self.placements.len) return NOT_FOUND~;
	return self.placements[index];
}

<* Where item `index` goes: its laid out rect, or false if it has no remembered size yet. *>
fn bool GridUi.slot(&self, sz index, Rect* out)
{
	if (index >= self.slots.len) return false;
	*out = self.slots[index].translate(self.origin.to_vec2());
	return true;
}

<*
 Add a widget as a grid child. Where its item rect is bigger than the widget (`STRETCH` alignment), the widget fills
 it (justified, like `Ui.add_sized`). Its text doesn't wrap, and its automatic minimum size is its intrinsic size.
 Returns the widget's response.
*>
fn Response GridUi.add(&self, GridItem item, Widget widget)
{
	sz index = self.records.len();
	Rect slot;
	bool known = self.slot(index, &slot);
	if (!known) self.needs_new_pass = true;
	Vec2 measured = known ? self.measures[index].content : (Vec2){ 0, 0 };
	Ui child = layout_widget_child(self.ui, index, known, slot, self.measure_rect, measured);
	Response r = widget.ui(&child);
	self.ui.close_menu_requested |= child.close_menu_requested;
	child.remember_min_rect();
	Vec2 size = measure_widget(&r, child.min_rect(), known, slot, measured);
	self.records.push({ item, { size, size } });
	if (known) self.ui.expand_to_include_rect(widget_extent(r.rect, slot));
	return r;
}

<*
 Add a grid child filled by `add_contents(ui, user)`, in a top-down child Ui whose max rect is the item rect.
 Returns the closure's `user` and the response of the item (its rect is the item rect, or the content if larger).

 The content size is measured in the item rect. It has no automatic minimum size (as CSS `minmax(0, ...)`), as
 its Ui may hold widgets that fill whatever they get.
*>
fn InnerResponse GridUi.add_ui(&self, GridItem item, UiFn add_contents, void* user = null)
{
	sz index = self.records.len();
	Rect slot;
	bool known = self.slot(index, &slot);
	UiBuilder builder = ui_builder::new().id_salt(index).layout(layout::top_down(MIN));
	if (known)
	{
		builder = builder.max_rect(slot);
	}
	else
	{
		builder = builder.max_rect(self.measure_rect).sizing_pass().invisible();
		self.needs_new_pass = true;
	}
	Ui child = self.ui.new_child(builder);
	add_contents(&child, user);
	self.ui.close_menu_requested |= child.close_menu_requested;
	Vec2 content = child.min_rect().size();
	if (known) child.expand_to_include_rect(slot);
	Response r = child.remember_min_rect();
	self.records.push({ item, { content, { 0, 0 } } });
	if (known) self.ui.expand_to_include_rect(r.rect);
	return { user, r };
}

<* Add a nested Flex container as a grid child (shorthand for `add_ui` with `flex.show` inside). *>
fn InnerResponse GridUi.add_flex(&self, GridItem item, Flex flex, FlexFn add_contents, void* user = null)
{
	NestedFlexCall call = { flex, add_contents, user, {} };
	self.add_ui(item, fn (Ui* ui, void* data) {
		NestedFlexCall* c = data;
		c.result = c.flex.show(ui, c.add_contents, c.user);
	}, &call);
	return call.result;
}

<*
 Lay out the children that `add_contents(grid_ui, user)` adds and advance the parent's cursor past the grid.
 Returns the closure's `user` and the response of the whole grid.
*>
fn InnerResponse CssGrid.show(&self, Ui* ui, GridFn add_contents, void* user = null)
{
	Context* ctx = ui.ctx;
	Allocator frame = ctx.frame_allocator();
	Id id = self.has_id_salt ? ui.id.with_salt(self.id_salt_) : ui.next_auto_id().with("css_grid");
	CssGridState* state = ctx.memory().data.get_or_default(id, CssGridState);
	if (!state.records.allocator) state.records.init(ctx.memory().data.allocator);

	Rect available = ui.available_rect_before_wrap();
	Vec2 gap = self.has_gap ? self.gap_ : ui.style.spacing.item_spacing;
	Vec2 avail = { float::inf, float::inf };
	if (self.has_size.x)
	{
		avail.x = self.size_.x;
	}
	else if (!ui.is_sizing_pass() && math::is_finite(available.width()))
	{
		avail.x = math::max(available.width(), 0.0f);
	}
	if (self.has_size.y) avail.y = self.size_.y;

	sz known = state.records.len();
	GridItem[] items = alloc::new_array(frame, GridItem, known);
	LayoutMeasure[] measures = alloc::new_array(frame, LayoutMeasure, known);
	foreach (i, &rec : state.records)
	{
		items[i] = rec.item;
		measures[i] = rec.measure;
	}
	Rect[] slots = alloc::new_array(frame, Rect, known);
	GridPlacement[] placements = alloc::new_array(frame, GridPlacement, known);
	Vec2 size = self.compute_layout(items, measures, avail, gap, slots, placements, frame);
	Rect container_rect = rect::from_min_size(available.min, size);
	Vec2 measure_size = { math::is_finite(avail.x) ? avail.x : math::is_finite(available.width()) ? available.width() : 1e6f, 1e6f };

	ulong next_auto_id_salt = ui.next_auto_id_salt;
	Ui container = ui.new_child(ui_builder::new().max_rect(container_rect).layout(layout::top_down(MIN)).id_salt(id));
	ui.next_auto_id_salt = next_auto_id_salt;
	GridUi grid_ui = {
		.ui = &container,
		.id = id,
		.origin = available.min,
		.measure_rect = rect::from_min_size(available.min, measure_size),
		.slots = slots,
		.measures = measures,
		.placements = placements,
	};
	grid_ui.records.init(frame, math::max(known, (sz)4));
	add_contents(&grid_ui, user);
	ui.close_menu_requested |= container.close_menu_requested;
	container.expand_to_include_rect(container_rect);
	Response response = container.remember_min_rect();
	ui.advance_cursor_after_rect(response.rect);

	bool changed = grid_ui.needs_new_pass || grid_ui.records.len() != known;
	if (!changed)
	{
		foreach (i, &rec : grid_ui.records)
		{
			if (!rec.item.equals(&items[i]) || !rec.measure.approx_eq(&measures[i]))
			{
				changed = true;
				break;
			}
		}
	}
	if (changed)
	{
		state.records.clear();
		foreach (&rec : grid_ui.records) state.records.push(*rec);
		if (ui.is_visible()) ctx.request_discard("CssGrid item sizes changed");
		ctx.request_repaint();
	}
	return { user, response };
}

<* Constructors of `CssGrid` (a C3 extension: CSS `display: grid`). *>
module egui::css_grid;
import egui;

<* An empty grid: one implicit auto column, rows added as needed; stretch alignment (CSS `display: grid`). *>
fn CssGrid new() => { .auto_columns_ = track::auto(), .auto_rows_ = track::auto(), .justify_content_ = STRETCH, .align_content_ = STRETCH };

<* Constructors of `GridItem` (a C3 extension: CSS grid item placement). *>
module egui::grid_item;
import egui;

<* An auto-placed child spanning one cell (CSS `grid-area: auto`). *>
fn GridItem new() => { .column_span_ = 1, .row_span_ = 1 };
<* A child at column `column` and row `row` (0-based), spanning one cell. *>
fn GridItem at(sz column, sz row) => new().column(column).row(row);
<* A child filling the named template area `name` (CSS `grid-area: <name>`). *>
fn GridItem area(String name) => new().area(name);

<* Constructors of `Track` (CSS `<track-size>` and `repeat()`). *>
module egui::track;
import egui;

<* A fixed size in points (CSS `<length>`, e.g. `200px`). *>
fn Track px(float points) => { { POINTS, points }, { POINTS, points }, ONCE, 1 };
<* Same as `px`. *>
fn Track points(float points) => px(points);
<* A percentage (0..100) of the container size; `auto` when that is content-sized (CSS `<percentage>`). *>
fn Track percent(float percent) => { { PERCENT, percent }, { PERCENT, percent }, ONCE, 1 };
<* A share of the leftover space, at least the items' minimum size (CSS `<flex>`, `1fr` = `minmax(auto, 1fr)`). *>
fn Track fr(float fraction) => { { AUTO, 0 }, { FR, fraction }, ONCE, 1 };
<* Sized by the content, stretched into free space with `STRETCH` content alignment (CSS `auto`). *>
fn Track auto() => { { AUTO, 0 }, { AUTO, 0 }, ONCE, 1 };
<*
 Between `min` and `max` (CSS `minmax(min, max)`): the minimum of `min` and the maximum of `max`, e.g.
 `minmax(px(100), fr(1))` is CSS `minmax(100px, 1fr)`. An `fr` minimum is treated as `auto`, as in CSS.
*>
fn Track minmax(Track min, Track max)
{
	Track t = { min.min, max.max, ONCE, 1 };
	if (t.min.kind == FR) t.min = { AUTO, 0 };
	return t;
}
<* `count` copies of `track` (CSS `repeat(<count>, <track>)`). *>
fn Track repeat(uint count, Track track)
{
	track.repeat = COUNT;
	track.repeat_count = count;
	return track;
}
<* As many copies of `track` as fit the container, at least one (CSS `repeat(auto-fill, <track>)`); needs a definite size in `track`. *>
fn Track auto_fill(Track track) { track.repeat = AUTO_FILL; return track; }
<* Like `auto_fill`, but the empty copies collapse to nothing (CSS `repeat(auto-fit, <track>)`). *>
fn Track auto_fit(Track track) { track.repeat = AUTO_FIT; return track; }
