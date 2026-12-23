<*
 Layout and placement of widgets within a Ui (egui/src/layout.rs, placer.rs). The grid layout is in grid.c3.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* Main layout direction. *>
enum Direction : char
{
	LEFT_TO_RIGHT, // horizontal
	RIGHT_TO_LEFT, // horizontal, from the right
	TOP_DOWN, // vertical
	BOTTOM_UP, // vertical, from the bottom
}

<* Left to right or right to left? *>
fn bool Direction.is_horizontal(self) => self == LEFT_TO_RIGHT || self == RIGHT_TO_LEFT;
<* Top down or bottom up? *>
fn bool Direction.is_vertical(self) => !self.is_horizontal();

<* The layout of a Ui, e.g. "vertical & centered": direction, wrapping, alignment and justification. *>
struct Layout
{
	<* Main axis direction. *>
	Direction main_dir;
	<*
	 If true, wrap around when reaching the end of the main direction. For instance, for `LEFT_TO_RIGHT` this will
	 wrap to a new row when we reach the right side of the `max_rect`.
	*>
	bool main_wrap;
	<* How to align things on the main axis. *>
	Align main_align;
	<* Justify the main axis? *>
	bool main_justify;
	<*
	 How to align things on the cross axis. For vertical layouts: put things to left, center or right?
	 For horizontal layouts: put things to top, center or bottom?
	*>
	Align cross_align;
	<*
	 Justify the cross axis? For vertical layouts justify means all widgets get maximum width.
	 For horizontal layouts justify means all widgets get maximum height.
	*>
	bool cross_justify;
}

<* Is the main direction horizontal? *>
fn bool Layout.is_horizontal(&self) => self.main_dir.is_horizontal();
<* Is the main direction vertical? *>
fn bool Layout.is_vertical(&self) => self.main_dir.is_vertical();
<* Horizontal alignment of widgets, e.g. for when aligning text within a button. *>
fn Align Layout.horizontal_align(&self) => self.is_horizontal() ? self.main_align : self.cross_align;
<* Vertical alignment of widgets, e.g. for when aligning text within a button. *>
fn Align Layout.vertical_align(&self) => self.is_vertical() ? self.main_align : self.cross_align;
<* Do widgets fill the width? *>
fn bool Layout.horizontal_justify(&self) => self.is_horizontal() ? self.main_justify : self.cross_justify;
<* Do widgets fill the height? *>
fn bool Layout.vertical_justify(&self) => self.is_vertical() ? self.main_justify : self.cross_justify;
<* Alignment in both directions, e.g. for when aligning text within a button. *>
fn Align2 Layout.align2(&self) => { self.horizontal_align(), self.vertical_align() };
<* Should nested horizontal layouts go right to left? *>
fn bool Layout.prefer_right_to_left(&self) => self.main_dir == RIGHT_TO_LEFT || (self.is_vertical() && self.cross_align == MAX);

<*
 A copy that wraps widgets when we overflow the main axis. For instance, for left-to-right layouts, setting this to
 `true` will put widgets on a new row if we would overflow the right side of the Ui's `max_rect`.
*>
fn Layout Layout.with_main_wrap(self, bool w) { self.main_wrap = w; return self; }
<* A copy with this alignment to use on the main axis. *>
fn Layout Layout.with_main_align(self, Align a) { self.main_align = a; return self; }
<* A copy with main axis justification set. Justify here means "take up all available space". *>
fn Layout Layout.with_main_justify(self, bool j) { self.main_justify = j; return self; }
<*
 A copy with this alignment to use on the cross axis.

 The "cross" axis is the one orthogonal to the main axis. For instance: in left-to-right layout, the main axis is
 horizontal and the cross axis is vertical.
*>
fn Layout Layout.with_cross_align(self, Align a) { self.cross_align = a; return self; }
<*
 A copy that justifies (or not) widgets along the cross axis. Justify here means "take up all available space".

 The "cross" axis is the one orthogonal to the main axis. For instance: in left-to-right layout, the main axis is
 horizontal and the cross axis is vertical.
*>
fn Layout Layout.with_cross_justify(self, bool j) { self.cross_justify = j; return self; }

<* The cursor of an empty Ui. *>
fn Rect Layout.initial_cursor(&self, Rect max_rect)
{
	Rect cursor = max_rect;
	switch (self.main_dir)
	{
		case LEFT_TO_RIGHT: cursor.max.x = float::inf;
		case RIGHT_TO_LEFT: cursor.min.x = -float::inf;
		case TOP_DOWN: cursor.max.y = float::inf;
		case BOTTOM_UP: cursor.min.y = -float::inf;
	}
	return cursor;
}

<* An empty region within `max_rect`. *>
fn Region Layout.region_from_max_rect(&self, Rect max_rect)
{
	Region region = { .min_rect = rect::NOTHING, .max_rect = max_rect, .cursor = self.initial_cursor(max_rect) };
	Pos2 seed = self.next_widget_position(&region);
	region.min_rect = rect::from_pos(seed);
	return region;
}

<* The free space for the next widget. *>
fn Rect Layout.available_rect_before_wrap(&self, Region* region) => self.available_from_cursor_max_rect(region.cursor, region.max_rect);

<* Given the cursor in the region, how much space is available for the next widget? *>
fn Rect Layout.available_from_cursor_max_rect(&self, Rect cursor, Rect max_rect)
{
	Rect avail = max_rect;
	switch (self.main_dir)
	{
		case LEFT_TO_RIGHT:
			avail.min.x = cursor.min.x;
			avail.max.x = math::max(avail.max.x, cursor.min.x);
			if (self.main_wrap) { avail.min.y = cursor.min.y; avail.max.y = cursor.max.y; }
		case RIGHT_TO_LEFT:
			avail.max.x = cursor.max.x;
			avail.min.x = math::min(avail.min.x, cursor.max.x);
			if (self.main_wrap) { avail.min.y = cursor.min.y; avail.max.y = cursor.max.y; }
		case TOP_DOWN:
			avail.min.y = cursor.min.y;
			avail.max.y = math::max(avail.max.y, cursor.min.y);
			if (self.main_wrap) { avail.min.x = cursor.min.x; avail.max.x = cursor.max.x; }
		case BOTTOM_UP:
			avail.max.y = cursor.max.y;
			avail.min.y = math::min(avail.min.y, cursor.max.y);
			if (self.main_wrap) { avail.min.x = cursor.min.x; avail.max.x = cursor.max.x; }
	}
	avail = avail.intersect(cursor);
	if (avail.max.x < avail.min.x)
	{
		float x = 0.5f * (avail.min.x + avail.max.x);
		avail.min.x = avail.max.x = x;
	}
	if (avail.max.y < avail.min.y)
	{
		float y = 0.5f * (avail.min.y + avail.max.y);
		avail.min.y = avail.max.y = y;
	}
	return avail;
}

<*
 Returns where to put the next widget of size `child_size` (its "frame"), handling wrapping.

 The returned frame rect will always be justified along the cross axis. This is what you then pass to
 `advance_after_rects`. Use `justify_and_align` to get the inner widget rect.
*>
fn Rect Layout.next_frame(&self, Region* region, Vec2 child_size, Vec2 spacing)
{
	if (!self.main_wrap) return self.next_frame_ignore_wrap(region, child_size);
	Vec2 available_size = self.available_rect_before_wrap(region).size();
	Region r = *region;
	switch (self.main_dir)
	{
		case LEFT_TO_RIGHT:
			if (available_size.x < child_size.x && r.max_rect.min.x < r.cursor.min.x)
			{
				float new_row_height = math::max(r.cursor.height(), child_size.y);
				float new_top = r.min_rect.max.y + spacing.y;
				r.cursor = rect::from_min_max({ r.max_rect.min.x, new_top }, { float::inf, new_top + new_row_height });
				r.max_rect.max.y = math::max(r.max_rect.max.y, r.cursor.max.y);
			}
		case RIGHT_TO_LEFT:
			if (available_size.x < child_size.x && r.cursor.max.x < r.max_rect.max.x)
			{
				float new_row_height = math::max(r.cursor.height(), child_size.y);
				float new_top = r.min_rect.max.y + spacing.y;
				r.cursor = rect::from_min_max({ -float::inf, new_top }, { r.max_rect.max.x, new_top + new_row_height });
				r.max_rect.max.y = math::max(r.max_rect.max.y, r.cursor.max.y);
			}
		default:
			break;
	}
	return self.next_frame_ignore_wrap(&r, child_size);
}

<* Like `next_frame`, without wrapping. *>
fn Rect Layout.next_frame_ignore_wrap(&self, Region* region, Vec2 child_size)
{
	Rect available_rect = self.available_rect_before_wrap(region);
	Vec2 frame_size = child_size;
	if ((self.is_vertical() && self.horizontal_align() == CENTER) || self.horizontal_justify())
	{
		frame_size.x = math::max(frame_size.x, available_rect.width());
	}
	if ((self.is_horizontal() && self.vertical_align() == CENTER) || self.vertical_justify())
	{
		frame_size.y = math::max(frame_size.y, available_rect.height());
	}
	Align2 align2;
	switch (self.main_dir)
	{
		case LEFT_TO_RIGHT: align2 = { MIN, self.vertical_align() };
		case RIGHT_TO_LEFT: align2 = { MAX, self.vertical_align() };
		case TOP_DOWN: align2 = { self.horizontal_align(), MIN };
		case BOTTOM_UP: align2 = { self.horizontal_align(), MAX };
	}
	Rect frame_rect = align2.align_size_within_rect(frame_size, available_rect);
	if (self.is_horizontal() && frame_rect.min.y < region.cursor.min.y)
	{
		frame_rect = frame_rect.translate({ 0, region.cursor.min.y - frame_rect.min.y });
	}
	return frame_rect;
}

<* Where would the next tiny widget be centered? *>
fn Pos2 Layout.next_widget_position(&self, Region* region)
{
	Rect frame = self.next_frame_ignore_wrap(region, vec2::ZERO);
	return self.justify_and_align(frame, vec2::ZERO).min;
}

<* Apply justify (fill width/height) and/or alignment to a widget of `child_size` within its frame, after calling `next_frame`. *>
fn Rect Layout.justify_and_align(&self, Rect frame, Vec2 child_size)
{
	if (self.horizontal_justify()) child_size.x = math::max(child_size.x, frame.width());
	if (self.vertical_justify()) child_size.y = math::max(child_size.y, frame.height());
	return self.align2().align_size_within_rect(child_size, frame);
}

<*
 Advance the cursor after a widget was added to a specific rectangle.

 `frame_rect` is the frame inside which a widget was e.g. centered; `widget_rect` is the actual rect used by the
 widget.
*>
fn void Layout.advance_after_rects(&self, Rect* cursor, Rect frame_rect, Rect widget_rect, Vec2 item_spacing)
{
	if (self.main_wrap)
	{
		if (cursor.intersects(frame_rect.shrink(1.0f)))
		{
			*cursor = cursor.union_(frame_rect);
		}
		else
		{
			switch (self.main_dir)
			{
				case LEFT_TO_RIGHT: *cursor = rect::from_min_max({ float::nan, frame_rect.min.y }, { float::inf, frame_rect.max.y });
				case RIGHT_TO_LEFT: *cursor = rect::from_min_max({ -float::inf, frame_rect.min.y }, { float::nan, frame_rect.max.y });
				case TOP_DOWN: *cursor = rect::from_min_max({ frame_rect.min.x, float::nan }, { frame_rect.max.x, float::inf });
				case BOTTOM_UP: *cursor = rect::from_min_max({ frame_rect.min.x, -float::inf }, { frame_rect.max.x, float::nan });
			}
		}
	}
	else
	{
		if (self.is_horizontal())
		{
			cursor.min.y = math::min(cursor.min.y, frame_rect.min.y);
			cursor.max.y = math::max(cursor.max.y, frame_rect.max.y);
		}
		else
		{
			cursor.min.x = math::min(cursor.min.x, frame_rect.min.x);
			cursor.max.x = math::max(cursor.max.x, frame_rect.max.x);
		}
	}
	switch (self.main_dir)
	{
		case LEFT_TO_RIGHT: cursor.min.x = widget_rect.max.x + item_spacing.x;
		case RIGHT_TO_LEFT: cursor.max.x = widget_rect.min.x - item_spacing.x;
		case TOP_DOWN: cursor.min.y = widget_rect.max.y + item_spacing.y;
		case BOTTOM_UP: cursor.max.y = widget_rect.min.y - item_spacing.y;
	}
}

<* Move to the next row in a wrapping layout. Otherwise does nothing. *>
fn void Layout.end_row(&self, Region* region, Vec2 spacing)
{
	if (self.main_wrap)
	{
		if (self.main_dir == LEFT_TO_RIGHT)
		{
			region.cursor = rect::from_min_max({ region.max_rect.min.x, region.min_rect.max.y + spacing.y }, { float::inf, region.min_rect.max.y + spacing.y });
		}
		else if (self.main_dir == RIGHT_TO_LEFT)
		{
			region.cursor = rect::from_min_max({ -float::inf, region.min_rect.max.y + spacing.y }, { region.max_rect.max.x, region.min_rect.max.y + spacing.y });
		}
	}
}

<* Align a size within `outer` as this layout aligns widgets (rounded to the ui grid). Rust: `Layout::align_size_within_rect`. *>
fn Rect Layout.align_size_within_rect(&self, Vec2 size, Rect outer) => self.align2().align_size_within_rect(size, outer).round_ui();

<*
 Amount of space available for a widget. For wrapping layouts, this is the maximum (after wrap): the whole width (or
 height) of the region. Rust: `Layout::available_size` (crate-private).
*>
fn Vec2 Layout.available_size(&self, Region* r)
{
	if (!self.main_wrap) return self.available_from_cursor_max_rect(r.cursor, r.max_rect).size();
	if (self.main_dir.is_horizontal()) return { r.max_rect.width(), r.cursor.height() };
	return { r.cursor.width(), r.max_rect.height() };
}

<* Where a widget of `size` would go, ignoring wrapping and justification. Rust: `Layout::next_widget_space_ignore_wrap_justify` (crate-private). *>
fn Rect Layout.next_widget_space_ignore_wrap_justify(&self, Region* region, Vec2 size)
	=> self.align_size_within_rect(size, self.next_frame_ignore_wrap(region, size));

<* Set the height of the current row (only in horizontal wrapping layouts). Rust: `Layout::set_row_height` (crate-private). *>
fn void Layout.set_row_height(&self, Region* region, float height)
{
	if (self.main_wrap && self.is_horizontal()) region.cursor.max.y = region.cursor.min.y + height;
}

<* Shows where the next widget is going to be placed: paints the cursor and an arrow in the layout direction, with a label, for debugging. Rust: `Layout::paint_text_at_cursor` (crate-private). *>
fn void Layout.paint_text_at_cursor(&self, Painter* painter, Region* region, Stroke stroke, String text)
{
	Rect cursor = region.cursor;
	Pos2 next_pos = self.next_widget_position(region);
	float l = 64.0f;
	Align2 align = self.align2();
	switch (self.main_dir)
	{
		case LEFT_TO_RIGHT:
			painter.line_segment(cursor.left_top(), cursor.left_bottom(), stroke);
			painter.arrow(next_pos, { l, 0.0f }, stroke);
			align.x = MIN;
		case RIGHT_TO_LEFT:
			painter.line_segment(cursor.right_top(), cursor.right_bottom(), stroke);
			painter.arrow(next_pos, { -l, 0.0f }, stroke);
			align.x = MAX;
		case TOP_DOWN:
			painter.line_segment(cursor.left_top(), cursor.right_top(), stroke);
			painter.arrow(next_pos, { 0.0f, l }, stroke);
			align.y = MIN;
		case BOTTOM_UP:
			painter.line_segment(cursor.left_bottom(), cursor.right_bottom(), stroke);
			painter.arrow(next_pos, { 0.0f, -l }, stroke);
			align.y = MAX;
	}
	painter.debug_text(next_pos, align, stroke.color, text);
}

// ---- constructors: `layout::top_down(MIN)`, `layout::left_to_right(CENTER)`, ...
module egui::layout;
import egui, emath;

<* Place elements horizontally, left to right. The `valign` parameter controls how to align elements vertically. Rust: `Layout::left_to_right`. *>
fn Layout left_to_right(Align valign) => { .main_dir = LEFT_TO_RIGHT, .main_align = CENTER, .cross_align = valign };
<* Place elements horizontally, right to left. The `valign` parameter controls how to align elements vertically. Rust: `Layout::right_to_left`. *>
fn Layout right_to_left(Align valign) => { .main_dir = RIGHT_TO_LEFT, .main_align = CENTER, .cross_align = valign };
<* Place elements vertically, top to bottom. Use the provided horizontal alignment. Rust: `Layout::top_down`. *>
fn Layout top_down(Align halign) => { .main_dir = TOP_DOWN, .main_align = CENTER, .cross_align = halign };
<* Top-down layout justified so that buttons etc fill the full available width. Rust: `Layout::top_down_justified`. *>
fn Layout top_down_justified(Align halign) => { .main_dir = TOP_DOWN, .main_align = CENTER, .cross_align = halign, .cross_justify = true };
<* Place elements vertically, bottom up. Use the provided horizontal alignment. Rust: `Layout::bottom_up`. *>
fn Layout bottom_up(Align halign) => { .main_dir = BOTTOM_UP, .main_align = CENTER, .cross_align = halign };
<* A layout from a direction and cross alignment. Rust: `Layout::from_main_dir_and_cross_align`. *>
fn Layout from_main_dir_and_cross_align(Direction dir, Align cross) => { .main_dir = dir, .main_align = CENTER, .cross_align = cross };
<* The default layout: top-down, left-aligned. Rust: `Layout::default`. *>
fn Layout default_() => top_down(MIN);
<*
 For when you want to add a single widget to a layout, and that widget should use up all available space: centered on
 both axes and justified. Only one widget may be added to the inner Ui! Rust: `Layout::centered_and_justified`.
*>
fn Layout centered_and_justified(Direction dir) => { .main_dir = dir, .main_align = CENTER, .main_justify = true, .cross_align = CENTER, .cross_justify = true };

module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------

<*
 This describes the bounds and existing contents of a Ui: what may be used, what has been used, and where the next
 widget goes. It is what is used and updated by Layout when adding new widgets.
*>
struct Region
{
	<*
	 This is the minimal size of the Ui. When adding new widgets, this will generally expand.

	 Always finite.

	 The bounding box of all child widgets, but not necessarily a tight bounding box since a Ui can start with a
	 non-zero `min_rect` size.
	*>
	Rect min_rect;
	<*
	 The maximum size of this Ui. This is a soft max meaning new widgets will try not to expand beyond it, but if they
	 have to, they will.

	 Text will wrap at `max_rect.right()`. Some widgets (like separator lines) will try to fill the full `max_rect`
	 width of the Ui.

	 `max_rect` will always be at least the size of `min_rect`.

	 If the `max_rect` size is zero, it is a signal that child widgets should be as small as possible. If the
	 `max_rect` size is infinite, it is a signal that child widgets should take up as much room as they want.
	*>
	Rect max_rect;
	<*
	 Where the next widget will be put.

	 One side of this will always be infinite: the direction in which new widgets will be added. The opposing side is
	 what is incremented. The crossing sides are initialized to `max_rect`. So one can think of `cursor` as a
	 constraint on the available region.

	 If something has already been added, this will point to `style.spacing.item_spacing` beyond the latest child.
	 The cursor can thus be `style.spacing.item_spacing` pixels outside of the `min_rect`.
	*>
	Rect cursor;
}

<* Expand the `min_rect` and `max_rect` to include a child at the given rect. *>
fn void Region.expand_to_include_rect(&self, Rect r)
{
	self.min_rect = self.min_rect.union_(r);
	self.max_rect = self.max_rect.union_(r);
}

<* Check (in safe mode) that no rectangle has NaNs. Rust: `Region::sanity_check`. *>
fn void Region.sanity_check(&self)
{
	assert(!self.min_rect.any_nan(), "min rect has NaN");
	assert(!self.max_rect.any_nan(), "max rect has NaN");
	assert(!self.cursor.any_nan(), "cursor has NaN");
}

<* Ensure we are big enough to contain the given x-coordinate. This is sometimes useful to expand a Ui to stretch to a certain place. *>
fn void Region.expand_to_include_x(&self, float x)
{
	self.min_rect.extend_with_x(x);
	self.max_rect.extend_with_x(x);
	self.cursor.extend_with_x(x);
}

<* Ensure we are big enough to contain the given y-coordinate. This is sometimes useful to expand a Ui to stretch to a certain place. *>
fn void Region.expand_to_include_y(&self, float y)
{
	self.min_rect.extend_with_y(y);
	self.max_rect.extend_with_y(y);
	self.cursor.extend_with_y(y);
}

// ---------------------------------------------------------------------------

<* Positions widgets in a Ui: either a Layout or a Grid. *>
struct Placer
{
	Layout layout; // how to place widgets
	Region region; // the Ui's rectangles
	<* If set (inside a grid) this takes precedence over `layout`. *>
	GridLayout* grid;
}


<* What has been used so far. *>
fn Rect Placer.min_rect(&self) => self.region.min_rect;
<* What may be used. *>
fn Rect Placer.max_rect(&self) => self.region.max_rect;
<* Where the next widget goes. *>
fn Rect Placer.cursor(&self) => self.region.cursor;
<* Move where the next widget goes. *>
fn void Placer.set_cursor(&self, Rect c) => self.region.cursor = c;
<* The free space for the next widget. *>
fn Rect Placer.available_rect_before_wrap(&self)
{
	if (self.grid) return self.grid.available_rect(&self.region).round_ui();
	return self.layout.available_rect_before_wrap(&self.region);
}

<* Amount of space available for a widget. For wrapping layouts, this is the maximum (after wrap): the whole width or height. Rust: `Placer::available_size`. *>
fn Vec2 Placer.available_size(&self)
{
	if (self.grid) return self.grid.available_rect(&self.region).size();
	return self.layout.available_size(&self.region);
}

<* Where do we expect a zero-sized widget to be placed? Rust: `Placer::next_widget_position`. *>
fn Pos2 Placer.next_widget_position(&self)
{
	if (self.grid) return self.grid.next_cell(self.region.cursor, vec2::ZERO).center();
	return self.layout.next_widget_position(&self.region);
}

<* Is this placing widgets in a grid? Rust: `Placer::is_grid`. *>
fn bool Placer.is_grid(&self) => self.grid != null;
<* Should nested horizontal layouts go right to left? Rust: `Placer::prefer_right_to_left`. *>
fn bool Placer.prefer_right_to_left(&self) => self.layout.prefer_right_to_left();
<* Replace the used area. Rust: `Placer::force_set_min_rect`. *>
fn void Placer.force_set_min_rect(&self, Rect min_rect) => self.region.min_rect = min_rect;
<* Expand the `min_rect` and `max_rect` of this Ui to include a child at the given rect. Rust: `Placer::expand_to_include_rect`. *>
fn void Placer.expand_to_include_rect(&self, Rect rect) => self.region.expand_to_include_rect(rect);
<* Expand the `min_rect` and `max_rect` of this Ui to include a child at the given x-coordinate. Rust: `Placer::expand_to_include_x`. *>
fn void Placer.expand_to_include_x(&self, float x) => self.region.expand_to_include_x(x);
<* Expand the `min_rect` and `max_rect` of this Ui to include a child at the given y-coordinate. Rust: `Placer::expand_to_include_y`. *>
fn void Placer.expand_to_include_y(&self, float y) => self.region.expand_to_include_y(y);
<* Set row height in horizontal wrapping layout. Rust: `Placer::set_row_height`. *>
fn void Placer.set_row_height(&self, float height) => self.layout.set_row_height(&self.region, height);

<* Paint the cursor, for debugging. Rust: `Placer::debug_paint_cursor`. *>
fn void Placer.debug_paint_cursor(&self, Painter* painter, String text)
{
	Stroke stroke = { 1.0f, color32::DEBUG_COLOR };
	if (self.grid)
	{
		Rect rect = self.grid.next_cell(self.region.cursor, vec2::ZERO);
		painter.rect_stroke(rect, corner_radius::same(1), stroke, INSIDE);
		painter.debug_text(emath::CENTER_CENTER.pos_in_rect(&rect), emath::CENTER_CENTER, stroke.color, text);
		return;
	}
	self.layout.paint_text_at_cursor(painter, &self.region, stroke, text);
}

<*
 Returns where to put the next widget of the given size (its frame).

 The returned frame rect will always be justified along the cross axis. This is what you then pass to
 `advance_after_rects`. Use `justify_and_align` to get the inner widget rect.
*>
fn Rect Placer.next_space(&self, Vec2 child_size, Vec2 item_spacing)
{
	if (self.grid) return self.grid.next_cell(self.region.cursor, child_size);
	return self.layout.next_frame(&self.region, child_size, item_spacing);
}

<* Apply justify or alignment after calling `next_space`. *>
fn Rect Placer.justify_and_align(&self, Rect frame, Vec2 child_size)
{
	if (self.grid) return self.grid.align_size_within_rect(child_size, frame);
	return self.layout.justify_and_align(frame, child_size);
}

<* Align a size within a rectangle as this Ui aligns widgets. *>
fn Rect Placer.align_size_within_rect(&self, Vec2 size, Rect outer)
{
	if (self.grid) return self.grid.align_size_within_rect(size, outer);
	return self.layout.align2().align_size_within_rect(size, outer);
}

<*
 Advance the cursor after a widget was added to a specific rectangle and expand the region `min_rect`.

 `frame_rect` is the frame inside which a widget was e.g. centered; `widget_rect` is the actual rect used by the
 widget.
*>
fn void Placer.advance_after_rects(&self, Rect frame_rect, Rect widget_rect, Vec2 item_spacing)
{
	if (self.grid)
	{
		self.grid.advance(&self.region.cursor, frame_rect, widget_rect);
		frame_rect = self.grid.cell_rect_around(frame_rect);
	}
	else
	{
		self.layout.advance_after_rects(&self.region.cursor, frame_rect, widget_rect, item_spacing);
	}
	self.region.expand_to_include_rect(frame_rect);
}

<*
 Advance the cursor by this many points (empty space along the main direction). `min_rect` will expand to contain
 the cursor.

 Note that this isn't supported when in a grid layout.
*>
fn void Placer.advance_cursor(&self, float amount)
{
	switch (self.layout.main_dir)
	{
		case LEFT_TO_RIGHT:
			self.region.cursor.min.x += amount;
			self.region.expand_to_include_x(self.region.cursor.min.x);
		case RIGHT_TO_LEFT:
			self.region.cursor.max.x -= amount;
			self.region.expand_to_include_x(self.region.cursor.max.x);
		case TOP_DOWN:
			self.region.cursor.min.y += amount;
			self.region.expand_to_include_y(self.region.cursor.min.y);
		case BOTTOM_UP:
			self.region.cursor.max.y -= amount;
			self.region.expand_to_include_y(self.region.cursor.max.y);
	}
}

<* Move to the next row in a grid layout or wrapping layout. Otherwise does nothing. *>
fn void Placer.end_row(&self, Vec2 item_spacing, Painter* painter)
{
	if (self.grid)
	{
		self.grid.end_row(&self.region.cursor, painter);
	}
	else
	{
		self.layout.end_row(&self.region, item_spacing);
	}
}

<*
 The alignment the width / height setters size from. On the main axis that is where the layout starts (the left for
 `LEFT_TO_RIGHT`, the bottom for `BOTTOM_UP`, ...), never the centre: as in Rust, where the setters size from
 `next_widget_space_ignore_wrap_justify`, whose frame starts at the cursor on the main axis. Centring there would
 also centre on an unbounded `max_rect` (the content of a `ScrollArea`) and give infinite sizes. On the cross axis
 it is the layout's alignment.
*>
fn Align Placer.sizing_halign(&self) @private
{
	switch (self.layout.main_dir)
	{
		case LEFT_TO_RIGHT: return MIN;
		case RIGHT_TO_LEFT: return MAX;
		default: return self.layout.horizontal_align();
	}
}

<* Like `sizing_halign`, vertically. *>
fn Align Placer.sizing_valign(&self) @private
{
	switch (self.layout.main_dir)
	{
		case TOP_DOWN: return MIN;
		case BOTTOM_UP: return MAX;
		default: return self.layout.vertical_align();
	}
}

<* Set the minimum width of the Ui. This can't shrink the Ui, only make it larger. *>
fn void Placer.set_min_width(&self, float w)
{
	if (w <= 0) return;
	Rect r = self.region.max_rect;
	if (self.sizing_halign() == MAX)
	{
		self.region.expand_to_include_x(r.max.x - w);
	}
	else if (self.sizing_halign() == CENTER)
	{
		self.region.expand_to_include_x(r.center().x - w * 0.5f);
		self.region.expand_to_include_x(r.center().x + w * 0.5f);
	}
	else
	{
		self.region.expand_to_include_x(r.min.x + w);
	}
}

<* Set the minimum height of the Ui. This can't shrink the Ui, only make it larger. *>
fn void Placer.set_min_height(&self, float h)
{
	if (h <= 0) return;
	Rect r = self.region.max_rect;
	if (self.sizing_valign() == MAX)
	{
		self.region.expand_to_include_y(r.max.y - h);
	}
	else
	{
		self.region.expand_to_include_y(r.min.y + h);
	}
}

<* Set the maximum width of the Ui. You won't be able to shrink it below the current minimum size. *>
fn void Placer.set_max_width(&self, float w)
{
	Rect* r = &self.region.max_rect;
	switch (self.sizing_halign())
	{
		case MIN: r.max.x = r.min.x + w;
		case MAX: r.min.x = r.max.x - w;
		case CENTER:
			float c = r.center().x;
			r.min.x = c - w * 0.5f;
			r.max.x = c + w * 0.5f;
	}
	self.region.cursor = self.region.cursor.intersect(rect::EVERYTHING);
}

<* Set the maximum height of the Ui. You won't be able to shrink it below the current minimum size. *>
fn void Placer.set_max_height(&self, float h)
{
	Rect* r = &self.region.max_rect;
	switch (self.sizing_valign())
	{
		case MIN: r.max.y = r.min.y + h;
		case MAX: r.min.y = r.max.y - h;
		case CENTER:
			float c = r.center().y;
			r.min.y = c - h * 0.5f;
			r.max.y = c + h * 0.5f;
	}
}

<* Constructors of `Placer` (Rust: `Placer::...`). *>
module egui::placer;
import egui, emath, ecolor, epaint, std::math @norecurse;

<* A placer for an empty Ui. *>
fn Placer new(Rect max_rect, Layout layout) => { layout, layout.region_from_max_rect(max_rect), null };
