<*
 Flex: a CSS Flexbox layout container (a C3 extension: Rust egui has no flex layout; the design follows the
 egui_flex crate by lucasmerlin and the CSS Flexible Box Layout spec).

   flex::row().gap(8).justify(SPACE_BETWEEN).show(ui, fn (FlexUi* f, void* user) {
       f.add(flex_item::new().grow(1), &&button::new("A"));
       f.add_ui(flex_item::new(), fn (Ui* ui, void* user) { ui.label("B"); });
   });

 egui is immediate mode, so the sizes of the children are not known before they are added. Like egui_flex, a
 `Flex` remembers the item settings and measured content sizes of the previous pass in egui memory (keyed by the
 container id), lays out every child from them, measures them again while adding them, and asks for a new pass
 (`Context.request_discard`) when anything changed, so there is no visible jitter. New children are added
 invisibly (in a sizing pass) until they have been measured.
*>
module egui;
import emath, std::math @norecurse, std::collections::list;

<* The main axis and its direction (CSS `flex-direction`). *>
enum FlexDirection : char
{
	ROW,            // left to right (CSS `row`, the default)
	ROW_REVERSE,    // right to left (CSS `row-reverse`)
	COLUMN,         // top to bottom (CSS `column`)
	COLUMN_REVERSE, // bottom to top (CSS `column-reverse`)
}

<* The main axis of a direction: 0 (x) for rows, 1 (y) for columns. *>
fn int FlexDirection.main_axis(self) => self == ROW || self == ROW_REVERSE ? 0 : 1;
<* Is the main axis reversed (`row-reverse` / `column-reverse`)? *>
fn bool FlexDirection.is_reverse(self) => self == ROW_REVERSE || self == COLUMN_REVERSE;

<* Whether items break into several lines (CSS `flex-wrap`). *>
enum FlexWrap : char
{
	NO_WRAP,      // one line; items shrink to fit (CSS `nowrap`, the default)
	WRAP,         // break into lines, top to bottom / left to right (CSS `wrap`)
	WRAP_REVERSE, // break into lines in the reverse cross direction (CSS `wrap-reverse`)
}

<*
 How free space is distributed between items along an axis (CSS `justify-content` and `align-content`; also used by
 `CssGrid` for its tracks).

 `STRETCH` only means something for `align-content` (lines grow to fill the cross axis) and grid tracks (`auto`
 tracks grow); for Flex `justify-content` it behaves as `START`, as in CSS. With negative free space (overflow) the
 `SPACE_*` values fall back to `START`, like CSS.
*>
enum JustifyContent : char
{
	START,         // pack at the start (CSS `flex-start` / `start`)
	END,           // pack at the end (CSS `flex-end` / `end`)
	CENTER,        // pack in the center (CSS `center`)
	STRETCH,       // grow to fill (CSS `stretch` / `normal`)
	SPACE_BETWEEN, // equal space between, none at the edges (CSS `space-between`)
	SPACE_AROUND,  // equal space around each, half at the edges (CSS `space-around`)
	SPACE_EVENLY,  // equal space between and at the edges (CSS `space-evenly`)
}

<*
 Where an item goes in its line (Flex) or grid area (CssGrid) on the cross / block axis (CSS `align-items`,
 `align-self`, `justify-items`, `justify-self`).
*>
enum AlignItems : char
{
	STRETCH,  // fill the line / area (CSS `stretch`, the default)
	START,    // at the start (CSS `flex-start` / `start`)
	END,      // at the end (CSS `flex-end` / `end`)
	CENTER,   // centered (CSS `center`)
	<*
	 Bottom edges lined up (CSS `baseline`, with the synthesized baseline CSS uses for boxes without text: the end
	 edge of the item). Only for rows; in columns and grids it behaves as `START`.
	*>
	BASELINE,
}

<* The kind of a `FlexBasis`. *>
enum FlexBasisKind : char
{
	AUTO,    // the content size (CSS `auto` / `content`)
	POINTS,  // a fixed size in points (CSS `<length>`)
	PERCENT, // a percentage of the container's main size (CSS `<percentage>`)
}

<* The initial main size of a flex item, before growing and shrinking (CSS `flex-basis`). *>
struct FlexBasis
{
	FlexBasisKind kind; // auto, points or percent
	float value;        // points, or percent (0..100)
}

<* Same basis? *>
fn bool FlexBasis.equals(self, FlexBasis other) => self.kind == other.kind && self.value == other.value;

<*
 The flex settings of one child (CSS `flex-grow`, `flex-shrink`, `flex-basis`, `align-self`, `order`, `min-width` /
 `min-height` and `max-width` / `max-height`). A C3 extension, after egui_flex's `FlexItem`.

 Build with `flex_item::new()` and pass it to `FlexUi.add` / `FlexUi.add_ui`.
*>
struct FlexItem
{
	float grow_;          // share of the positive free space (CSS `flex-grow`, default 0)
	float shrink_;        // share of the negative free space, weighted by the basis (CSS `flex-shrink`, default 1)
	FlexBasis basis_;     // initial main size (CSS `flex-basis`, default auto)
	bool has_align_self;  // is `align_self_` set (else the container's `align_items`)
	AlignItems align_self_; // cross axis alignment (CSS `align-self`)
	int order_;           // visual order, lowest first, ties in insertion order (CSS `order`, default 0)
	Vec2b has_min_size;   // per axis: is `min_size_` set (else automatic)
	Vec2 min_size_;       // smallest size (CSS `min-width` / `min-height`)
	Vec2 max_size_;       // largest size (CSS `max-width` / `max-height`, default infinite)
}

<* How much of the positive free space this item takes, relative to its siblings (CSS `flex-grow`). Default 0. *>
fn FlexItem FlexItem.grow(self, float grow) { self.grow_ = math::max(grow, 0.0f); return self; }
<* How much this item gives up when the line overflows, weighted by its basis (CSS `flex-shrink`). Default 1. *>
fn FlexItem FlexItem.shrink(self, float shrink) { self.shrink_ = math::max(shrink, 0.0f); return self; }
<* The initial main size, before growing and shrinking (CSS `flex-basis`). Default `flex_basis::auto()`. *>
fn FlexItem FlexItem.basis(self, FlexBasis basis) { self.basis_ = basis; return self; }
<* Shorthand for `basis(flex_basis::points(points))` (CSS `flex-basis: <length>`). *>
fn FlexItem FlexItem.basis_points(self, float points) => self.basis(flex_basis::points(points));
<* Shorthand for `basis(flex_basis::percent(percent))` (CSS `flex-basis: <percentage>`, 0..100). *>
fn FlexItem FlexItem.basis_percent(self, float percent) => self.basis(flex_basis::percent(percent));
<* Override the container's `align_items` for this item (CSS `align-self`). *>
fn FlexItem FlexItem.align_self(self, AlignItems align) { self.has_align_self = true; self.align_self_ = align; return self; }
<* The visual order: lower first, equal orders in insertion order (CSS `order`). Default 0. *>
fn FlexItem FlexItem.order(self, int order) { self.order_ = order; return self; }
<* The smallest size of the item on both axes (CSS `min-width` and `min-height`). *>
fn FlexItem FlexItem.min_size(self, Vec2 size) { self.has_min_size = { true, true }; self.min_size_ = size; return self; }
<* The smallest width of the item (CSS `min-width`). *>
fn FlexItem FlexItem.min_width(self, float w) { self.has_min_size.x = true; self.min_size_.x = w; return self; }
<* The smallest height of the item (CSS `min-height`). *>
fn FlexItem FlexItem.min_height(self, float h) { self.has_min_size.y = true; self.min_size_.y = h; return self; }
<* The largest size of the item on both axes (CSS `max-width` and `max-height`). *>
fn FlexItem FlexItem.max_size(self, Vec2 size) { self.max_size_ = size; return self; }
<* The largest width of the item (CSS `max-width`). *>
fn FlexItem FlexItem.max_width(self, float w) { self.max_size_.x = w; return self; }
<* The largest height of the item (CSS `max-height`). *>
fn FlexItem FlexItem.max_height(self, float h) { self.max_size_.y = h; return self; }

<* Same settings? *>
fn bool FlexItem.equals(&self, FlexItem* o)
{
	return self.grow_ == o.grow_ && self.shrink_ == o.shrink_ && self.basis_.equals(o.basis_)
		&& self.has_align_self == o.has_align_self && (!self.has_align_self || self.align_self_ == o.align_self_)
		&& self.order_ == o.order_ && self.has_min_size == o.has_min_size && self.min_size_ == o.min_size_
		&& self.max_size_ == o.max_size_;
}

<*
 What a container remembers about one child between passes: its settings and its measured sizes.
 Shared by `Flex` and `CssGrid`.
*>
struct LayoutMeasure
{
	<* The content size: the widget's intrinsic size, or the size of the content of an `add_ui` Ui. *>
	Vec2 content;
	<*
	 The automatic minimum size: the intrinsic size for widgets, zero for `add_ui` content, whose Ui may hold
	 widgets that fill whatever space they get (CSS `min-width: 0`).
	*>
	Vec2 min_content;
}

<* Nearly the same sizes (within half a point)? *>
fn bool LayoutMeasure.approx_eq(&self, LayoutMeasure* o)
	=> self.content.approx_eq(o.content, 0.5f) && self.min_content.approx_eq(o.min_content, 0.5f);

<* The settings and measured sizes of one flex item, remembered between passes. *>
struct FlexRecord
{
	FlexItem item;          // its settings
	LayoutMeasure measure;  // its measured sizes
}

<* What a `Flex` remembers between passes (in egui memory, under its id). Owns its list. *>
struct FlexState
{
	List{FlexRecord} records; // one per child, in insertion order
}

<* Free the records. *>
fn void FlexState.free(&self) => self.records.free();

<* Fills a Flex container: called once per pass with the `FlexUi` to add the children to. *>
alias FlexFn = fn void(FlexUi* flex, void* user);

<*
 A CSS Flexbox layout container (CSS `display: flex`). A C3 extension with no Rust egui equivalent, inspired by
 the egui_flex crate.

 Lays out its children along a main axis (`direction`), optionally breaking them into lines (`wrap`), distributes
 the free space with each item's `grow` / `shrink` / `basis` (see `FlexItem`), and aligns them with
 `justify_content`, `align_items` and `align_content`.

 Sizing: a row container is as wide as the available width (CSS block-level), a column container as wide as the
 available width too, and both are as high as their content, unless `width` / `height` / `size` set a fixed size or
 `max_size` limits it. Inside a sizing pass (`Ui.is_sizing_pass`) or with an infinite available width the
 container is as wide as its content.

 Build with `flex::row()`, `flex::column()` or `flex::new(direction)`, then `show`.
*>
struct Flex
{
	FlexDirection direction_;      // main axis (CSS `flex-direction`)
	FlexWrap wrap_;                // line breaking (CSS `flex-wrap`)
	JustifyContent justify_;       // main axis distribution (CSS `justify-content`)
	AlignItems align_items_;       // default cross alignment of the items (CSS `align-items`)
	JustifyContent align_content_; // cross distribution of the lines (CSS `align-content`)
	bool has_gap;                  // is `gap_` set (else `spacing.item_spacing`)
	Vec2 gap_;                     // x: between columns (CSS `column-gap`), y: between rows (CSS `row-gap`)
	Vec2b has_size;                // per axis: is `size_` set
	Vec2 size_;                    // fixed size (CSS `width` / `height`)
	Vec2 max_size_;                // largest size (CSS `max-width` / `max-height`, default infinite)
	bool has_id_salt;              // is `id_salt_` set (else the parent's next auto id)
	IdSalt id_salt_;               // source of the persistent id
}

<* The main axis and its direction (CSS `flex-direction`). *>
fn Flex Flex.direction(self, FlexDirection direction) { self.direction_ = direction; return self; }
<* Break the items into lines when they don't fit (CSS `flex-wrap`). Default `NO_WRAP`. *>
fn Flex Flex.wrap(self, FlexWrap wrap) { self.wrap_ = wrap; return self; }
<* Shorthand for `wrap(WRAP)` / `wrap(NO_WRAP)` (CSS `flex-wrap: wrap`). *>
fn Flex Flex.wrapping(self, bool wrap) => self.wrap(wrap ? WRAP : NO_WRAP);
<* How the free space of a line is distributed between its items (CSS `justify-content`). Default `START`. *>
fn Flex Flex.justify(self, JustifyContent justify) { self.justify_ = justify; return self; }
<* Same as `justify` (CSS `justify-content`). *>
fn Flex Flex.justify_content(self, JustifyContent justify) => self.justify(justify);
<* Where the items go in their line on the cross axis (CSS `align-items`). Default `STRETCH`. *>
fn Flex Flex.align_items(self, AlignItems align) { self.align_items_ = align; return self; }
<* How the lines share the cross axis when wrapping (CSS `align-content`). Default `STRETCH`. *>
fn Flex Flex.align_content(self, JustifyContent align) { self.align_content_ = align; return self; }
<* The space between items and between lines (CSS `gap`). Default: `spacing.item_spacing`. *>
fn Flex Flex.gap(self, float gap) { self.has_gap = true; self.gap_ = { gap, gap }; return self; }
<* The space between columns (x) and rows (y) (CSS `gap: <row-gap> <column-gap>`). *>
fn Flex Flex.gap2(self, Vec2 gap) { self.has_gap = true; self.gap_ = gap; return self; }
<* A fixed width (CSS `width`). *>
fn Flex Flex.width(self, float w) { self.has_size.x = true; self.size_.x = w; return self; }
<* A fixed height (CSS `height`). Needed for `justify` to have space to distribute in a column. *>
fn Flex Flex.height(self, float h) { self.has_size.y = true; self.size_.y = h; return self; }
<* A fixed size (CSS `width` and `height`). *>
fn Flex Flex.size(self, Vec2 size) { self.has_size = { true, true }; self.size_ = size; return self; }
<* The largest size of the container (CSS `max-width` / `max-height`); content-sized axes wrap at it. *>
fn Flex Flex.max_size(self, Vec2 size) { self.max_size_ = size; return self; }
<* A locally unique id for the remembered sizes (a String, IdSalt or integer). Default: the parent's next auto id. *>
macro Flex Flex.id_salt(self, salt) { self.has_id_salt = true; self.id_salt_ = egui::to_id_salt(salt); return self; }

<* One line of a flex layout: the items `ord[start..end]`, its cross size and position. *>
struct FlexLine @private
{
	sz start;        // first item (index into the order)
	sz end;          // one past the last item
	float cross;      // cross size of the line
	float cross_pos;  // cross offset of the line
	float baseline;   // the largest synthesized baseline of its BASELINE items
}

<* A finite, non-negative value (0 for NaN / infinity / negative). *>
fn float sanitize_size(float v) @private => math::is_finite(v) && v > 0 ? v : 0.0f;

<* Clamp `v` to `[lo, hi]`, with `lo` winning over `hi` (as CSS min sizes win over max sizes). *>
fn float clamp_min_wins(float v, float lo, float hi) @private => math::max(math::min(v, hi), lo);

<*
 The offset of the first item and the extra space after each one when `free` space is distributed between `n`
 items as `justify`. `STRETCH` is `START` here (the caller grows the items itself).
*>
fn float[<2>] distribute_space(JustifyContent justify, float free, sz n) @private
{
	if (n == 0) return { 0, 0 };
	float count = (float)n;
	if (free < 0)
	{
		switch (justify)
		{
			case END: return { free, 0 };
			case CENTER: return { free * 0.5f, 0 };
			default: return { 0, 0 };
		}
	}
	switch (justify)
	{
		case START:
		case STRETCH: return { 0, 0 };
		case END: return { free, 0 };
		case CENTER: return { free * 0.5f, 0 };
		case SPACE_BETWEEN: return n > 1 ? (float[<2>]){ 0, free / (count - 1) } : (float[<2>]){ 0, 0 };
		case SPACE_AROUND: return { free / count * 0.5f, free / count };
		case SPACE_EVENLY: return { free / (count + 1), free / (count + 1) };
	}
}

<*
 Lay out `items` with the measured sizes `measures` (both in insertion order) in a container whose inner size is
 `avail` (an infinite axis is sized by the content). Writes each item's rect, relative to the container's top left
 corner, to `out` (insertion order) and returns the container size. Pure: the core of `Flex.show`, exposed for
 tests. `gap` is x: column gap, y: row gap.

 This is the CSS flex layout algorithm (CSS Flexbox 9): flex base and hypothetical sizes, line breaking, resolving
 the flexible lengths (with freezing of min / max violations), cross sizes, `align-content`, `justify-content`,
 `align-items` / `align-self`, then the reverse directions.

 @require items.len == measures.len && out.len >= items.len
*>
fn Vec2 Flex.compute_layout(&self, FlexItem[] items, LayoutMeasure[] measures, Vec2 avail, Vec2 gap, Rect[] out, Allocator scratch = tmem)
{
	sz n = items.len;
	if (self.has_size.x) avail.x = self.size_.x;
	if (self.has_size.y) avail.y = self.size_.y;
	int m = self.direction_.main_axis();
	int c = 1 - m;
	float main_gap = sanitize_size(gap[m]);
	float cross_gap = sanitize_size(gap[c]);
	Vec2 max_size = { math::is_nan(self.max_size_.x) ? float::inf : self.max_size_.x, math::is_nan(self.max_size_.y) ? float::inf : self.max_size_.y };
	bool main_definite = math::is_finite(avail[m]);
	bool cross_definite = math::is_finite(avail[c]);
	float main_limit = math::min(main_definite ? sanitize_size(avail[m]) : float::inf, max_size[m]);

	// Visual order: by `order`, ties in insertion order (a stable sort).
	sz[] ord = alloc::new_array(scratch, sz, n);
	bool any_order = false;
	foreach (i, &it : items)
	{
		ord[i] = i;
		if (it.order_ != 0) any_order = true;
	}
	if (any_order)
	{
		for (sz i = 1; i < n; i++) // insertion sort: stable, and `order` is rarely used on many items
		{
			sz v = ord[i];
			sz j = i;
			while (j > 0 && items[ord[j - 1]].order_ > items[v].order_)
			{
				ord[j] = ord[j - 1];
				j--;
			}
			ord[j] = v;
		}
	}

	// Flex base size, hypothetical main size and min / max main sizes.
	float[] base = alloc::new_array(scratch, float, n);
	float[] hypo = alloc::new_array(scratch, float, n);
	float[] min_main = alloc::new_array(scratch, float, n);
	float[] max_main = alloc::new_array(scratch, float, n);
	float[] target = alloc::new_array(scratch, float, n);
	bool[] frozen = alloc::new_array(scratch, bool, n);
	float[] cross_size = alloc::new_array(scratch, float, n);
	float[] grow = alloc::new_array(scratch, float, n);
	float[] shrink = alloc::new_array(scratch, float, n);
	for (sz i = 0; i < n; i++)
	{
		FlexItem* it = &items[i];
		grow[i] = sanitize_size(it.grow_);
		shrink[i] = sanitize_size(it.shrink_);
		float content = sanitize_size(measures[i].content[m]);
		float b;
		switch (it.basis_.kind)
		{
			case AUTO: b = content;
			case POINTS: b = sanitize_size(it.basis_.value);
			case PERCENT: b = math::is_finite(main_limit) ? sanitize_size(it.basis_.value * 0.01f * main_limit) : content;
		}
		float lo = it.has_min_size[m] ? sanitize_size(it.min_size_[m]) : sanitize_size(measures[i].min_content[m]);
		float hi = math::is_nan(it.max_size_[m]) ? float::inf : math::max(it.max_size_[m], 0.0f);
		min_main[i] = lo;
		max_main[i] = hi;
		base[i] = b;
		hypo[i] = clamp_min_wins(b, lo, hi);
	}

	// Lines.
	List{FlexLine} lines;
	lines.init(scratch, 4);
	if (self.wrap_ == NO_WRAP || !math::is_finite(main_limit))
	{
		lines.push({ .start = 0, .end = n });
	}
	else
	{
		sz start = 0;
		float used = 0;
		for (sz k = 0; k < n; k++)
		{
			float h = hypo[ord[k]];
			if (k > start && used + main_gap + h > main_limit + 0.001f)
			{
				lines.push({ .start = start, .end = k });
				start = k;
				used = h;
			}
			else
			{
				used += (k > start ? main_gap : 0.0f) + h;
			}
		}
		lines.push({ .start = start, .end = n });
	}

	// The container's main size.
	float main_size;
	if (math::is_finite(main_limit) && main_definite)
	{
		main_size = main_limit;
	}
	else
	{
		// max-content: all items on one line, then limited by the max size
		float sum = 0;
		for (sz k = 0; k < n; k++) sum += hypo[ord[k]] + (k > 0 ? main_gap : 0.0f);
		main_size = math::min(sum, max_size[m]);
	}

	// Resolve the flexible lengths of each line (CSS Flexbox 9.7).
	foreach (&line : lines)
	{
		sz count = line.end - line.start;
		if (count == 0) continue;
		float gaps = main_gap * (float)(count - 1);
		float sum_hypo = 0;
		for (sz k = line.start; k < line.end; k++) sum_hypo += hypo[ord[k]];
		bool growing = sum_hypo + gaps < main_size;
		for (sz k = line.start; k < line.end; k++)
		{
			sz i = ord[k];
			float factor = growing ? grow[i] : shrink[i];
			if (factor == 0 || (growing && base[i] > hypo[i]) || (!growing && base[i] < hypo[i]))
			{
				frozen[i] = true;
				target[i] = hypo[i];
			}
			else
			{
				frozen[i] = false;
				target[i] = base[i];
			}
		}
		float initial_free = main_size - gaps;
		for (sz k = line.start; k < line.end; k++) initial_free -= target[ord[k]];
		for (sz iteration = 0; iteration <= count; iteration++)
		{
			float free = main_size - gaps;
			float sum_factor = 0;
			float sum_scaled = 0;
			bool any_unfrozen = false;
			for (sz k = line.start; k < line.end; k++)
			{
				sz i = ord[k];
				if (frozen[i])
				{
					free -= target[i];
					continue;
				}
				any_unfrozen = true;
				free -= base[i];
				sum_factor += growing ? grow[i] : shrink[i];
				sum_scaled += shrink[i] * base[i];
			}
			if (!any_unfrozen) break;
			if (sum_factor < 1)
			{
				float scaled_free = initial_free * sum_factor;
				if (math::abs(scaled_free) < math::abs(free)) free = scaled_free;
			}
			float total_violation = 0;
			for (sz k = line.start; k < line.end; k++)
			{
				sz i = ord[k];
				if (frozen[i]) continue;
				float t = base[i];
				if (free != 0)
				{
					if (growing)
					{
						if (sum_factor > 0) t = base[i] + free * grow[i] / sum_factor;
					}
					else if (sum_scaled > 0)
					{
						t = base[i] + free * shrink[i] * base[i] / sum_scaled;
					}
				}
				float clamped = clamp_min_wins(t, min_main[i], max_main[i]);
				total_violation += clamped - t;
				target[i] = clamped;
				// remember the sign of the violation in `cross_size` (unused until the cross sizes below)
				cross_size[i] = clamped - t;
			}
			for (sz k = line.start; k < line.end; k++)
			{
				sz i = ord[k];
				if (frozen[i]) continue;
				if (total_violation == 0 || (total_violation > 0 && cross_size[i] > 0) || (total_violation < 0 && cross_size[i] < 0))
				{
					frozen[i] = true;
				}
			}
		}
	}

	// Cross sizes: hypothetical cross size of each item, then of each line.
	for (sz i = 0; i < n; i++)
	{
		FlexItem* it = &items[i];
		float lo = it.has_min_size[c] ? sanitize_size(it.min_size_[c]) : 0.0f;
		float hi = math::is_nan(it.max_size_[c]) ? float::inf : math::max(it.max_size_[c], 0.0f);
		cross_size[i] = clamp_min_wins(sanitize_size(measures[i].content[c]), lo, hi);
	}
	float cross_limit = math::min(cross_definite ? sanitize_size(avail[c]) : float::inf, max_size[c]);
	float lines_cross = 0;
	foreach (li, &line : lines)
	{
		float cross = 0;
		float baseline = 0;
		for (sz k = line.start; k < line.end; k++)
		{
			sz i = ord[k];
			cross = math::max(cross, cross_size[i]);
			if (self.item_align(&items[i]) == BASELINE) baseline = math::max(baseline, cross_size[i]);
		}
		line.cross = cross;
		line.baseline = baseline;
		lines_cross += cross + (li > 0 ? cross_gap : 0.0f);
	}
	float cross_size_total;
	if (cross_definite && math::is_finite(cross_limit))
	{
		cross_size_total = cross_limit;
	}
	else
	{
		cross_size_total = math::min(lines_cross, max_size[c]);
	}
	if (self.wrap_ == NO_WRAP)
	{
		// A single-line container: the line is as big as the container (CSS Flexbox 9.4, step 15).
		lines[0].cross = cross_size_total;
		lines[0].cross_pos = 0;
	}
	else
	{
		// align-content
		sz nlines = lines.len();
		float free = cross_size_total - lines_cross;
		if (self.align_content_ == STRETCH && free > 0)
		{
			float extra = free / (float)nlines;
			foreach (&line : lines) line.cross += extra;
			free = 0;
		}
		float[<2>] dist = distribute_space(self.align_content_, free, nlines);
		float pos = dist[0];
		foreach (&line : lines)
		{
			line.cross_pos = pos;
			pos += line.cross + cross_gap + dist[1];
		}
	}

	// Main axis positions (justify-content) and cross positions (align-self), then the reverse directions.
	foreach (&line : lines)
	{
		sz count = line.end - line.start;
		if (count == 0) continue;
		float used = main_gap * (float)(count - 1);
		for (sz k = line.start; k < line.end; k++) used += target[ord[k]];
		float[<2>] dist = distribute_space(self.justify_, main_size - used, count);
		float pos = dist[0];
		for (sz k = line.start; k < line.end; k++)
		{
			sz i = ord[k];
			FlexItem* it = &items[i];
			float main_len = target[i];
			float cross_len = cross_size[i];
			float cross_off = 0;
			switch (self.item_align(it))
			{
				case STRETCH:
					float lo = it.has_min_size[c] ? sanitize_size(it.min_size_[c]) : 0.0f;
					float hi = math::is_nan(it.max_size_[c]) ? float::inf : math::max(it.max_size_[c], 0.0f);
					cross_len = clamp_min_wins(line.cross, lo, hi);
				case START:
					cross_off = 0;
				case END:
					cross_off = line.cross - cross_len;
				case CENTER:
					cross_off = (line.cross - cross_len) * 0.5f;
				case BASELINE:
					cross_off = m == 0 ? line.baseline - cross_len : 0.0f;
			}
			float main_pos = pos;
			float cross_pos = line.cross_pos + cross_off;
			if (self.direction_.is_reverse()) main_pos = main_size - main_pos - main_len;
			if (self.wrap_ == WRAP_REVERSE) cross_pos = cross_size_total - cross_pos - cross_len;
			Vec2 min;
			Vec2 size;
			min[m] = main_pos;
			min[c] = cross_pos;
			size[m] = main_len;
			size[c] = cross_len;
			out[i] = rect::from_min_size(min, size);
			pos += main_len + main_gap + dist[1];
		}
	}
	Vec2 container;
	container[m] = main_size;
	container[c] = cross_size_total;
	return container;
}

<* The cross alignment of `item`: its `align_self`, else the container's `align_items`. *>
fn AlignItems Flex.item_align(&self, FlexItem* item) => item.has_align_self ? item.align_self_ : self.align_items_;

<* The `Ui` given to a `FlexFn`: add the flex items to it, in order, with `add` and `add_ui`. Valid for one pass. *>
struct FlexUi
{
	Ui* ui;                       // the container's Ui (the items are its children)
	Id id;                        // the container id (its state in egui memory)
	Pos2 origin;                  // top left corner of the container
	Rect measure_rect;            // where items without a remembered size are measured (invisibly)
	Rect[] slots;                 // the item rects laid out from the remembered state (frame memory)
	LayoutMeasure[] measures;     // the remembered sizes the slots were laid out from (frame memory)
	List{FlexRecord} records;     // the items added this pass (frame memory)
	bool needs_new_pass;          // was an item added without a remembered size?
}

<* The `Ui` holding the items (for painting behind them, etc.). *>
fn Ui* FlexUi.get_ui(&self) => self.ui;
<* How many items have been added so far this pass. *>
fn sz FlexUi.len(&self) => self.records.len();

<* Where item `index` goes: its laid out rect, or false if it has no remembered size yet. *>
fn bool FlexUi.slot(&self, sz index, Rect* out)
{
	if (index >= self.slots.len) return false;
	*out = self.slots[index].translate(self.origin.to_vec2());
	return true;
}

<*
 Add a widget as a flex item. Where growing or stretching makes the item rect bigger than the widget, the widget
 fills it (justified, like `Ui.add_sized`), so a growing button gets wider. Its text doesn't wrap, and its automatic
 minimum size is its intrinsic size (CSS `min-width: auto`). Returns the widget's response.
*>
fn Response FlexUi.add(&self, FlexItem item, Widget widget)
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
 Add a flex item filled by `add_contents(ui, user)`, in a top-down child Ui whose max rect is the item rect.
 Returns the closure's `user` and the response of the item (its rect is the item rect, or the content if larger).

 The content size is measured in the item rect. It has no automatic minimum size (CSS `min-width: 0`), as its Ui
 may hold widgets that fill whatever they get (a `Separator`, a nested `Flex`): use `FlexItem.min_size` to keep it
 from shrinking below some size.
*>
fn InnerResponse FlexUi.add_ui(&self, FlexItem item, UiFn add_contents, void* user = null)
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

<*
 Add a nested Flex container as a flex item (shorthand for `add_ui` with `nested.show` inside). Returns the
 nested container's response.
*>
fn InnerResponse FlexUi.add_flex(&self, FlexItem item, Flex nested, FlexFn add_contents, void* user = null)
{
	NestedFlexCall call = { nested, add_contents, user, {} };
	self.add_ui(item, fn (Ui* ui, void* data) {
		NestedFlexCall* c = data;
		c.result = c.flex.show(ui, c.add_contents, c.user);
	}, &call);
	return call.result;
}

<*
 The child Ui a widget item is added to: at its slot, justified (filled) only on the axes where the slot is bigger
 than the widget's measured size, so that stretching a button fills it but a slider keeps its natural layout; or,
 for an item with no remembered size yet, invisibly in a sizing pass at the corner of `measure_rect` with no room
 at all. Measuring with no room gives a widget that fills whatever it gets (a `TextEdit` with an infinite desired
 width, a `Separator`, a `ProgressBar`) its smallest size, like CSS min-content, instead of the whole available width,
 which as its automatic minimum size would stop it from ever shrinking; widgets with a natural size (buttons, labels,
 sliders) overflow the empty rect to that size. Text doesn't wrap in it (`TextWrapMode.EXTEND`): a widget's item is
 sized to its unwrapped intrinsic size.
*>
fn Ui layout_widget_child(Ui* parent, sz index, bool known, Rect slot, Rect measure_rect, Vec2 measured) @private
{
	UiBuilder builder = ui_builder::new().id_salt(index);
	if (known)
	{
		Layout layout = {
			.main_dir = TOP_DOWN,
			.main_align = CENTER,
			.main_justify = slot.height() > measured.y + 0.5f,
			.cross_align = CENTER,
			.cross_justify = slot.width() > measured.x + 0.5f,
		};
		builder = builder.max_rect(slot).layout(layout);
	}
	else
	{
		builder = builder.max_rect(rect::from_min_size(measure_rect.min, { 0, 0 })).layout(layout::top_down(MIN)).sizing_pass().invisible();
	}
	Ui child = parent.new_child(builder);
	child.style.has_wrap_mode = true;
	child.style.wrap_mode = EXTEND;
	return child;
}

<*
 The rect a widget item takes in its container: its slot, and the widget where it overflows the slot by a point or
 more. A widget laid out centred in its slot can come out a fraction of a point bigger than measured (text rounding);
 counting that would make the container a little wider than the available width, which an auto-sized window feeds
 back into its width every frame.
*>
fn Rect widget_extent(Rect widget, Rect slot) @private
{
	Rect r = slot;
	if (widget.min.x < slot.min.x - 1) r.min.x = widget.min.x;
	if (widget.min.y < slot.min.y - 1) r.min.y = widget.min.y;
	if (widget.max.x > slot.max.x + 1) r.max.x = widget.max.x;
	if (widget.max.y > slot.max.y + 1) r.max.y = widget.max.y;
	return r;
}

<*
 The measured size of a widget item: its intrinsic size (else its rect), or what its child Ui holds if that is bigger
 (a `Slider`'s response covers only its rail, not its value and text). On an axis where the widget was stretched to
 its slot, the rect and the Ui say nothing about its own size: there the intrinsic size, else the previous
 measurement `measured`, counts.
*>
fn Vec2 measure_widget(Response* r, Rect content, bool known, Rect slot, Vec2 measured) @private
{
	Vec2? intrinsic_opt = r.intrinsic_size();
	bool has_intrinsic = @ok(intrinsic_opt);
	Vec2 intrinsic = intrinsic_opt ?? r.rect.size();
	Vec2 size = math::max(intrinsic, content.size());
	if (known)
	{
		Vec2 slot_size = slot.size();
		for (int ax = 0; ax < 2; ax++)
		{
			if (slot_size[ax] > measured[ax] + 0.5f) size[ax] = has_intrinsic ? intrinsic[ax] : measured[ax];
		}
	}
	return size;
}

<* The arguments of a nested `Flex.show` inside `FlexUi.add_flex` / `GridUi.add_flex`, and its result. *>
struct NestedFlexCall @private
{
	Flex flex;
	FlexFn add_contents;
	void* user;
	InnerResponse result;
}

<*
 Lay out the items that `add_contents(flex_ui, user)` adds and advance the parent's cursor past the container.
 Returns the closure's `user` and the response of the whole container.
*>
fn InnerResponse Flex.show(&self, Ui* ui, FlexFn add_contents, void* user = null)
{
	Context* ctx = ui.ctx;
	Allocator frame = ctx.frame_allocator();
	Id id = self.has_id_salt ? ui.id.with_salt(self.id_salt_) : ui.next_auto_id().with("flex");
	FlexState* state = ctx.memory().data.get_or_default(id, FlexState);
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

	// Lay out the items remembered from the previous pass.
	sz known = state.records.len();
	FlexItem[] items = alloc::new_array(frame, FlexItem, known);
	LayoutMeasure[] measures = alloc::new_array(frame, LayoutMeasure, known);
	foreach (i, &rec : state.records)
	{
		items[i] = rec.item;
		measures[i] = rec.measure;
	}
	Rect[] slots = alloc::new_array(frame, Rect, known);
	Vec2 size = self.compute_layout(items, measures, avail, gap, slots, frame);
	Rect container_rect = rect::from_min_size(available.min, size);
	Vec2 measure_size = { math::is_finite(avail.x) ? avail.x : math::is_finite(available.width()) ? available.width() : 1e6f, 1e6f };

	ulong next_auto_id_salt = ui.next_auto_id_salt;
	Ui container = ui.new_child(ui_builder::new().max_rect(container_rect).layout(layout::top_down(MIN)).id_salt(id));
	ui.next_auto_id_salt = next_auto_id_salt;
	FlexUi flex_ui = {
		.ui = &container,
		.id = id,
		.origin = available.min,
		.measure_rect = rect::from_min_size(available.min, measure_size),
		.slots = slots,
		.measures = measures,
	};
	flex_ui.records.init(frame, math::max(known, (sz)4));
	add_contents(&flex_ui, user);
	ui.close_menu_requested |= container.close_menu_requested;
	container.expand_to_include_rect(container_rect);
	Response response = container.remember_min_rect();
	ui.advance_cursor_after_rect(response.rect);

	// Remember what was measured; lay out again if it changed.
	bool changed = flex_ui.needs_new_pass || flex_ui.records.len() != known;
	if (!changed)
	{
		foreach (i, &rec : flex_ui.records)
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
		foreach (&rec : flex_ui.records) state.records.push(*rec);
		if (ui.is_visible()) ctx.request_discard("Flex item sizes changed");
		ctx.request_repaint();
	}
	return { user, response };
}

<* Constructors of `Flex` (a C3 extension, inspired by egui_flex). *>
module egui::flex;
import egui, emath;

<* A flex container laid out along `direction` (CSS `display: flex; flex-direction: ...`). *>
fn Flex new(FlexDirection direction) => { .direction_ = direction, .max_size_ = emath::VEC2_INFINITY, .align_content_ = STRETCH };
<* A left-to-right flex container (CSS `display: flex`). *>
fn Flex row() => new(ROW);
<* A top-to-bottom flex container (CSS `display: flex; flex-direction: column`). *>
fn Flex column() => new(COLUMN);
<* A horizontal flex container that wraps its items into lines (CSS `flex-flow: row wrap`). *>
fn Flex row_wrap() => new(ROW).wrap(WRAP);

<* Constructors of `FlexItem` (a C3 extension, after egui_flex's `FlexItem`). *>
module egui::flex_item;
import egui, emath;

<* Default item settings (CSS `flex: 0 1 auto`). *>
fn FlexItem new() => { .shrink_ = 1, .max_size_ = emath::VEC2_INFINITY };
<* An item that grows by `grow` and may shrink (CSS `flex: <grow> 1 0`): a basis of zero, so equal `grow`s get equal sizes. *>
fn FlexItem grow(float grow) => new().grow(grow).basis(flex_basis::points(0));
<* An item that neither grows nor shrinks (CSS `flex: none`). *>
fn FlexItem none() => new().shrink(0);

<* Constructors of `FlexBasis` (CSS `flex-basis`). *>
module egui::flex_basis;
import egui;

<* The content size (CSS `flex-basis: auto`). *>
fn FlexBasis auto() => { AUTO, 0 };
<* A fixed size in points (CSS `flex-basis: <length>`). *>
fn FlexBasis points(float points) => { POINTS, points };
<* A percentage (0..100) of the container's main size; `auto` when the container is content-sized (CSS `flex-basis: <percentage>`). *>
fn FlexBasis percent(float percent) => { PERCENT, percent };
