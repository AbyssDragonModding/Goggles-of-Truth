<*
 Checks the vertical alignment of painted rows (Rust: `egui_kittest/src/alignment.rs`).
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, epaint, emath, ecolor, std::io, std::collections::list, std::math @norecurse;

<* Content snapped to the pixel grid can be up to half a pixel from the center. The margin allows for floating-point error at a fractional `pixels_per_point`. *>
const float ALIGNMENT_TOLERANCE_PX @private = 0.5f + 1e-3f;
<* Only report rows that already look like they were meant to be centered. *>
const float ALIGNMENT_MAX_OFFSET_POINTS @private = 6.0f;
<* A lone item must be this close to the horizontal center to count as a centered row. *>
const float ALIGNMENT_MAX_LONE_ITEM_X_OFFSET_POINTS @private = 4.0f;

<* One visible paint primitive and its bounds in screen space (Rust: `PaintedShape`). *>
struct PaintedShape @private
{
	Shape* shape;
	Rect bounds;
	bool is_background;
}

<* A filled or outlined rectangle and the shapes painted directly inside it (Rust: `Background`). *>
struct AlignmentBackground @private
{
	Rect bounds;
	<* Only shapes clipped to (a part of) this rect can belong to the background. *>
	Rect clip_rect;
	List{PaintedShape} contents;
}

<*
 One candidate row and the measured offsets of its contents (Rust: `AlignmentIssue`).
 Printable as `Background {bounds}:\n{items}`. `items` is allocated with the allocator given to `alignment_issues`.
*>
struct AlignmentIssue (Printable)
{
	Rect bounds;
	String items;
}

fn sz? AlignmentIssue.to_format(&self, Formatter* f) @dynamic
	=> f.printf("Background %s:\n%s", self.bounds, self.items);

<* Collect diagnostics in paint order (Rust: `alignment_issues`). The result is allocated with `allocator`. *>
fn AlignmentIssue[] alignment_issues(FullOutput* output, Allocator allocator = tmem)
{
	List{AlignmentIssue} issues;
	issues.init(allocator);
	@pool()
	{
		List{AlignmentBackground} backgrounds;
		backgrounds.init(tmem);
		foreach (&clipped : output.shapes)
		{
			if (clipped.clip_rect.is_positive())
			{
				collect_shape(&clipped.shape, clipped.clip_rect, clipped.transform_after_tessellation, &backgrounds);
			}
		}
		AlignmentBackground[] all = backgrounds.array_view();
		foreach (index, &background : all)
		{
			if (try issue = background.alignment_issue(allocator, all[:index], output.pixels_per_point)) issues.push(issue);
		}
	};
	return issues.array_view();
}

<*
 Assign each shape to the most recently painted enclosing background (Rust: `collect_shape`).

 A shape can be clipped more tightly than its background, like the text inside a text
 edit, but not more loosely.
*>
fn void collect_shape(Shape* shape, Rect clip_rect, TSTransform transform, List{AlignmentBackground}* backgrounds) @private
{
	Rect bounds;
	bool is_background = false;
	switch (shape.kind)
	{
		case VEC:
			foreach (&s : shape.vec) collect_shape(s, clip_rect, transform, backgrounds);
			return;
		case NOOP:
		case CALLBACK:
		case CLEAR:
			return;
		case RECT:
			RectShape* r = &shape.rect;
			if (0.0f < r.blur_width || (r.fill.same_as(color32::TRANSPARENT) && r.stroke.is_empty())) return;
			if (!r.brush.has_value && r.angle == 0.0f)
			{
				bounds = r.rect;
				is_background = true;
			}
			else
			{
				bounds = shape.visual_bounding_rect();
			}
		case TEXT:
			TextShape* t = &shape.text;
			if (!t.galley || t.galley.is_empty() || t.opacity_factor == 0.0f) return;
			if (t.angle == 0.0f)
			{
				bounds = t.galley.rect.translate(t.pos.to_vec2());
			}
			else
			{
				bounds = shape.visual_bounding_rect();
			}
		default:
			bounds = shape.visual_bounding_rect();
	}
	bounds = transform.mul_rect(bounds);
	if (!bounds.is_finite() || !bounds.is_positive() || !clip_rect.contains_rect(bounds)) return;

	foreach_r (&background : backgrounds)
	{
		if (!background.bounds.eq(bounds) && background.bounds.contains_rect(bounds) && background.clip_rect.contains_rect(clip_rect))
		{
			background.contents.push({ shape, bounds, is_background });
			break;
		}
	}

	if (is_background)
	{
		AlignmentBackground b = { .bounds = bounds, .clip_rect = clip_rect };
		b.contents.init(tmem);
		backgrounds.push(b);
	}
}

fn float item_offset(PaintedShape* item, float center_y) @private @inline => item.bounds.center().y - center_y;

<*
 Describe a nearby row whose items differ from the background's center (Rust: `Background::alignment_issue`).
 @return? NOT_FOUND : "no issue"
*>
fn AlignmentIssue? AlignmentBackground.alignment_issue(&self, Allocator allocator, AlignmentBackground[] earlier_backgrounds, float pixels_per_point) @private
{
	PaintedShape[] contents = self.contents.array_view();
	if (contents.len == 1
		&& (contents[0].is_background
			|| ALIGNMENT_MAX_LONE_ITEM_X_OFFSET_POINTS < math::abs(contents[0].bounds.center().x - self.bounds.center().x)))
	{
		return NOT_FOUND~;
	}

	float center_y = self.bounds.center().y;
	float max_offset = 0.0f;
	foreach (&item : contents) max_offset = math::max(max_offset, math::abs(item_offset(item, center_y)));
	if (ALIGNMENT_MAX_OFFSET_POINTS < max_offset || max_offset * pixels_per_point <= ALIGNMENT_TOLERANCE_PX) return NOT_FOUND~;

	foreach (&item : contents)
	{
		if (item.shape.kind == TEXT && (item.shape.text.galley.rows.len() != 1 || item.shape.text.angle != 0.0f)) return NOT_FOUND~;
	}
	// Sorted by left edge (stable, like Rust's `sort_by_key`).
	PaintedShape[] sorted = alloc::alloc_array(tmem, PaintedShape, contents.len);
	sorted[..] = contents[..];
	for (usz i = 1; i < sorted.len; i++)
	{
		PaintedShape v = sorted[i];
		usz j = i;
		while (j > 0 && sorted[j - 1].bounds.min.x > v.bounds.min.x)
		{
			sorted[j] = sorted[j - 1];
			j--;
		}
		sorted[j] = v;
	}
	for (usz i = 0; i + 1 < sorted.len; i++)
	{
		if (sorted[i + 1].bounds.min.x < sorted[i].bounds.max.x) return NOT_FOUND~;
	}

	foreach_r (&background : earlier_backgrounds)
	{
		float other_center_y = background.bounds.center().y;
		bool all = true;
		foreach (&item : sorted)
		{
			if (!background.bounds.contains_rect(item.bounds)
				|| math::abs((item.bounds.center().y - other_center_y) * pixels_per_point) > ALIGNMENT_TOLERANCE_PX)
			{
				all = false;
				break;
			}
		}
		if (all) return NOT_FOUND~;
	}

	DString items;
	items.init(tmem);
	foreach (i, &item : sorted)
	{
		if (i) items.append("\n");
		float dy = item_offset(item, center_y) * pixels_per_point;
		String sign = dy < 0.0f ? "-" : "+";
		float abs_dy = math::abs(dy);
		if (item.shape.kind == TEXT)
		{
			items.appendf("  %s%.2f px: text \"%s\" at %s", sign, abs_dy, item.shape.text.galley.text(), item.bounds);
		}
		else
		{
			items.appendf("  %s%.2f px: shape at %s", sign, abs_dy, item.bounds);
		}
	}
	return { self.bounds, items.copy_str(allocator) };
}

<*
 Assert that painted rows which appear intended to be vertically centered are centered
 (Rust: `Harness::assert_painted_vertical_alignment`).

 Call this after running the harness, for example just before taking a snapshot.
 It checks the last frame without rendering an image.

 This heuristic looks for a filled or outlined rectangle followed by a single row of
 shapes that it contains, clipped to (a part of) the same clip rect.
 It measures text using its line box.
 A lone shape also needs to be nearly centered horizontally.
 A row centered in another enclosing rectangle passes.

 Panics if all items in such a row are within six points of the background's vertical
 center, and any item is off by more than half a physical pixel.
*>
fn void Harness.assert_painted_vertical_alignment(&self) => @pool()
{
	AlignmentIssue[] issues = alignment_issues(&self.output_);
	if (!issues.len) return;
	DString s;
	s.init(tmem);
	foreach (i, &issue : issues)
	{
		if (i) s.append("\n");
		s.appendf("%s", issue);
	}
	abort("Painted rows that are almost vertically centered:\n%s", s.str_view());
}
