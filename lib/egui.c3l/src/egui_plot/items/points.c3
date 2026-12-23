<*
 Scatter points, polygons, texts and arrows (egui_plot/src/items/points.rs, polygon.rs, text.rs, arrows.rs).
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

// ---------------------------------------------------------------------------
// Points

<* A set of points. Rust: `Points`. *>
struct Points (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	PlotPoints series;  // the points
	MarkerShape shape_;  // marker shape
	<* Color of the marker. TRANSPARENT means that it will be picked automatically. *>
	Color32 color_;
	<* Whether to fill the marker (default true). Does not apply to all types. *>
	bool filled_;
	<* The maximum extent of the marker from its center (default 1). *>
	float radius_;
	bool has_stems;  // draw stems down to `stems_`
	float stems_;  // y of the stems' end
}

<* Set the shape of the markers (default circle). Rust: `Points::shape`. *>
fn Points Points.shape(self, MarkerShape shape) { self.shape_ = shape; return self; }
<* Set the marker's color (TRANSPARENT: automatic). Rust: `Points::color`. *>
fn Points Points.color(self, Color32 color) { self.color_ = color; return self; }
<* Whether to fill the marker (default true). Rust: `Points::filled`. *>
fn Points Points.filled(self, bool filled) { self.filled_ = filled; return self; }
<* Whether to add stems between the markers and a horizontal reference line at `y_reference`. Rust: `Points::stems`. *>
fn Points Points.stems(self, float y_reference) { self.has_stems = true; self.stems_ = y_reference; return self; }
<* Set the maximum extent of the marker around its position, in ui points (default 1). Rust: `Points::radius`. *>
fn Points Points.radius(self, float radius) { self.radius_ = radius; return self; }
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `points::new` is unique and stable for each item, or set unique
 and stable ids with `Points.id`. Rust: `Points::name`.
*>
fn Points Points.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `Points::highlight`.
*>
fn Points Points.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `Points::allow_hover`. *>
fn Points Points.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `points::new`. Rust: `Points::id`.
*>
macro Points Points.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `Points`. *>
fn void Points.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	const float SQRT_3 = 1.732050808f;
	const float FRAC_1_SQRT_2 = 0.70710678f;
	float radius = self.radius_;
	Stroke stroke = { radius / 5.0f, self.color_ };
	if (self.base_.highlight)
	{
		radius *= math::sqrt(2.0f);
		stroke.width *= 2.0f;
	}
	Color32 default_stroke = stroke.color;
	Stroke stem_stroke = stroke;
	Color32 fill = self.filled_ ? self.color_ : color32::TRANSPARENT;
	float stems_y = self.has_stems ? transform.position_from_point({ 0.0, (double)self.stems_ }).y : 0.0f;
	Allocator a = ui.ctx.frame_allocator();
	foreach (value : self.series.points())
	{
		Pos2 center = transform.position_from_point(value);
		if (self.has_stems) shapes.push(shape::line_segment(center, { center.x, stems_y }, stem_stroke));
		float tf = radius * FRAC_1_SQRT_2;   // half the side of the square inscribed in the circle
		switch (self.shape_)
		{
			case CIRCLE:
				shapes.push(shape::circle_filled(center, radius, fill));
				shapes.push(shape::circle_stroke(center, radius, stroke));
			case DIAMOND:
				Pos2[] pts = alloc::alloc_array(a, Pos2, 4);
				pts[0] = { center.x, center.y - radius };
				pts[1] = { center.x - radius, center.y };
				pts[2] = { center.x, center.y + radius };
				pts[3] = { center.x + radius, center.y };
				shapes.push(shape::convex_polygon(pts, fill, stroke));
			case SQUARE:
				Pos2[] pts = alloc::alloc_array(a, Pos2, 4);
				pts[0] = { center.x - tf, center.y - tf };
				pts[1] = { center.x - tf, center.y + tf };
				pts[2] = { center.x + tf, center.y + tf };
				pts[3] = { center.x + tf, center.y - tf };
				shapes.push(shape::convex_polygon(pts, fill, stroke));
			case CROSS:
				Stroke s = { stroke.width, default_stroke };
				shapes.push(shape::line_segment(center + (Vec2){ -tf, -tf }, center + (Vec2){ tf, tf }, s));
				shapes.push(shape::line_segment(center + (Vec2){ tf, -tf }, center + (Vec2){ -tf, tf }, s));
			case PLUS:
				Stroke s = { stroke.width, default_stroke };
				shapes.push(shape::line_segment(center + (Vec2){ -radius, 0 }, center + (Vec2){ radius, 0 }, s));
				shapes.push(shape::line_segment(center + (Vec2){ 0, -radius }, center + (Vec2){ 0, radius }, s));
			case UP:
			case DOWN:
			case LEFT:
			case RIGHT:
				Vec2[3] dir;
				switch (self.shape_)
				{
					case UP: dir = { { 0, -1 }, { -0.5f * SQRT_3, 0.5f }, { 0.5f * SQRT_3, 0.5f } };
					case DOWN: dir = { { 0, 1 }, { -0.5f * SQRT_3, -0.5f }, { 0.5f * SQRT_3, -0.5f } };
					case LEFT: dir = { { -1, 0 }, { 0.5f, -0.5f * SQRT_3 }, { 0.5f, 0.5f * SQRT_3 } };
					default: dir = { { 1, 0 }, { -0.5f, -0.5f * SQRT_3 }, { -0.5f, 0.5f * SQRT_3 } };
				}
				Pos2[] pts = alloc::alloc_array(a, Pos2, 3);
				for (int i = 0; i < 3; i++) pts[i] = center + dir[i] * radius;
				shapes.push(shape::convex_polygon(pts, fill, stroke));
			case ASTERISK:
				Stroke s = { stroke.width, default_stroke };
				Vec2 vertical = { 0, radius };
				Vec2 diagonal1 = { radius * 0.5f * SQRT_3, radius * 0.5f };
				Vec2 diagonal2 = { radius * 0.5f * SQRT_3, -radius * 0.5f };
				shapes.push(shape::line_segment(center - vertical, center + vertical, s));
				shapes.push(shape::line_segment(center - diagonal1, center + diagonal1, s));
				shapes.push(shape::line_segment(center - diagonal2, center + diagonal2, s));
		}
	}
}
<* Rust: `PlotItem::initialize` for `Points`. *>
fn void Points.initialize(&self, double x_min, double x_max) @dynamic => self.series.generate_points(x_min, x_max);
<* Rust: `PlotItem::color` for `Points`. *>
fn Color32 Points.item_color(&self) @dynamic => self.color_;
<* Rust: `PlotItem::base` for `Points`. *>
fn PlotItemBase* Points.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `Points`. *>
fn PlotGeometry Points.geometry(&self) @dynamic => { POINTS, self.series.points() };
<* Rust: `PlotItem::bounds` for `Points`. *>
fn PlotBounds Points.bounds(&self) @dynamic => self.series.bounds();
<* Rust: `PlotItem::find_closest` for `Points` (the default). *>
fn ClosestElem? Points.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic
	=> default_find_closest(self, point, transform);
<* Rust: `PlotItem::on_hover` for `Points` (the default). *>
fn void Points.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                        LabelFormatter* label_formatter) @dynamic
	=> default_on_hover(self, r, elem, shapes, cursors, plot, label_formatter);

// ---------------------------------------------------------------------------
// Polygon

<* A convex polygon: a closed line through the given points, filled. Rust: `Polygon`. *>
struct Polygon (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	PlotPoints series;  // the corners
	Stroke stroke_;  // TRANSPARENT color: automatic
	bool has_fill_color;  // is `fill_color_` set (else stroke color with `DEFAULT_FILL_ALPHA`)
	Color32 fill_color_;
	LineStyle style_;  // solid / dotted / dashed
}

<* Add a custom outline stroke. Rust: `Polygon::stroke`. *>
fn Polygon Polygon.stroke(self, Stroke stroke) { self.stroke_ = stroke; return self; }
<* Set the stroke width. Rust: `Polygon::width`. *>
fn Polygon Polygon.width(self, float width) { self.stroke_.width = width; return self; }
<* Fill color. Defaults to the stroke color with added transparency (alpha 0.05). Rust: `Polygon::fill_color`. *>
fn Polygon Polygon.fill_color(self, Color32 color) { self.has_fill_color = true; self.fill_color_ = color; return self; }
<* Set the outline's style. Default is solid (`line_style::SOLID`). Rust: `Polygon::style`. *>
fn Polygon Polygon.style(self, LineStyle style) { self.style_ = style; return self; }
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `polygon::new` is unique and stable for each item, or set unique
 and stable ids with `Polygon.id`. Rust: `Polygon::name`.
*>
fn Polygon Polygon.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `Polygon::highlight`.
*>
fn Polygon Polygon.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `Polygon::allow_hover`. *>
fn Polygon Polygon.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `polygon::new`. Rust: `Polygon::id`.
*>
macro Polygon Polygon.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `Polygon`. *>
fn void Polygon.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	PlotPoint[] pts = self.series.points();
	if (pts.len == 0) return;
	Allocator a = ui.ctx.frame_allocator();
	Pos2[] values_tf = alloc::alloc_array(a, Pos2, pts.len + 1);
	foreach (i, v : pts) values_tf[i] = transform.position_from_point(v);
	Color32 fill_color = self.has_fill_color ? self.fill_color_
		: self.stroke_.color.to_rgba().to_opaque().multiply(DEFAULT_FILL_ALPHA).to_color32();
	shapes.push(shape::convex_polygon(values_tf[:pts.len], fill_color, epaint::STROKE_NONE));
	values_tf[pts.len] = values_tf[0];
	self.style_.style_line(values_tf, path_stroke::from_stroke(self.stroke_), self.base_.highlight, shapes);
}
<* Rust: `PlotItem::initialize` for `Polygon`. *>
fn void Polygon.initialize(&self, double x_min, double x_max) @dynamic => self.series.generate_points(x_min, x_max);
<* Rust: `PlotItem::color` for `Polygon`. *>
fn Color32 Polygon.item_color(&self) @dynamic => self.stroke_.color;
<* Rust: `PlotItem::base` for `Polygon`. *>
fn PlotItemBase* Polygon.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `Polygon`. *>
fn PlotGeometry Polygon.geometry(&self) @dynamic => { POINTS, self.series.points() };
<* Rust: `PlotItem::bounds` for `Polygon`. *>
fn PlotBounds Polygon.bounds(&self) @dynamic => self.series.bounds();
<* Rust: `PlotItem::find_closest` for `Polygon` (the default). *>
fn ClosestElem? Polygon.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic
	=> default_find_closest(self, point, transform);
<* Rust: `PlotItem::on_hover` for `Polygon` (the default). *>
fn void Polygon.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                         LabelFormatter* label_formatter) @dynamic
	=> default_on_hover(self, r, elem, shapes, cursors, plot, label_formatter);

// ---------------------------------------------------------------------------
// Text

<* Text inside the plot, placed at a plot position. Rust: `Text`. *>
struct Text (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	String text;  // the text (must outlive the frame)
	PlotPoint position;  // where the anchor is
	Color32 color_;  // TRANSPARENT: the style's text color
	Align2 anchor_;  // which point of the text is at `position` (default center)
}

<* Text color (default: the style's text color). Rust: `Text::color`. *>
fn Text Text.color(self, Color32 color) { self.color_ = color; return self; }
<* Anchor of the text at its position (default center). Rust: `Text::anchor`. *>
fn Text Text.anchor(self, Align2 anchor) { self.anchor_ = anchor; return self; }
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `text::new` is unique and stable for each item, or set unique
 and stable ids with `Text.id`. Rust: `Text::name`.
*>
fn Text Text.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `Text::highlight`.
*>
fn Text Text.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `Text::allow_hover`. *>
fn Text Text.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `text::new`. Rust: `Text::id`.
*>
macro Text Text.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `Text`. *>
fn void Text.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	Color32 color = self.color_.same_as(color32::TRANSPARENT) ? ui.style.visuals.text_color() : self.color_;
	FontId font = ui.style.text_style_font(SMALL);
	Galley* galley = ui.painter.layout_no_wrap(self.text, font, color);
	Pos2 pos = transform.position_from_point(self.position);
	Rect rect = self.anchor_.anchor_size(pos, galley.size());
	shapes.push(shape::galley_with_override_text_color(rect.min, galley, color));
	if (self.base_.highlight)
	{
		shapes.push(shape::rect_stroke(rect.expand(1.0f), corner_radius::same(1), ui.style.visuals.window_stroke, OUTSIDE));
	}
}
<* Rust: `PlotItem::initialize` for `Text`. *>
fn void Text.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `Text`. *>
fn Color32 Text.item_color(&self) @dynamic => self.color_;
<* Rust: `PlotItem::base` for `Text`. *>
fn PlotItemBase* Text.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `Text` (none). *>
fn PlotGeometry Text.geometry(&self) @dynamic => { .kind = NONE };
<* Rust: `PlotItem::bounds` for `Text`: its position. *>
fn PlotBounds Text.bounds(&self) @dynamic
{
	PlotBounds b = NOTHING;
	b.extend_with(self.position);
	return b;
}
<* Rust: `PlotItem::find_closest` for `Text` (no geometry). *>
fn ClosestElem? Text.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic => NO_ELEMENT~;
<* Rust: `PlotItem::on_hover` for `Text`. *>
fn void Text.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                      LabelFormatter* label_formatter) @dynamic {}

// ---------------------------------------------------------------------------
// Arrows

<* A set of arrows. Rust: `Arrows`. *>
struct Arrows (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	PlotPoints origins;  // arrow tails
	PlotPoints tips;  // arrow heads
	bool has_tip_length;  // is `tip_length_` set (else 10% of the arrow)
	float tip_length_;
	Color32 color_;  // TRANSPARENT: automatic
}

<* Set the length of the arrow tips (default 10% of each arrow). Rust: `Arrows::tip_length`. *>
fn Arrows Arrows.tip_length(self, float tip_length) { self.has_tip_length = true; self.tip_length_ = tip_length; return self; }
<* Set the arrows' color (TRANSPARENT: automatic). Rust: `Arrows::color`. *>
fn Arrows Arrows.color(self, Color32 color) { self.color_ = color; return self; }
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `arrows::new` is unique and stable for each item, or set unique
 and stable ids with `Arrows.id`. Rust: `Arrows::name`.
*>
fn Arrows Arrows.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `Arrows::highlight`.
*>
fn Arrows Arrows.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `Arrows::allow_hover`. *>
fn Arrows Arrows.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `arrows::new`. Rust: `Arrows::id`.
*>
macro Arrows Arrows.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `Arrows`. *>
fn void Arrows.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	Stroke stroke = { self.base_.highlight ? 2.0f : 1.0f, self.color_ };
	PlotPoint[] o = self.origins.points();
	PlotPoint[] t = self.tips.points();
	sz n = math::min(o.len, t.len);
	for (sz i = 0; i < n; i++)
	{
		Pos2 origin = transform.position_from_point(o[i]);
		Pos2 tip = transform.position_from_point(t[i]);
		Vec2 vector = tip - origin;
		Rot2 rot = rot2::from_angle((float)math::PI / 4.0f);
		float tip_length = self.has_tip_length ? self.tip_length_ : vector.length() / 10.0f;
		Vec2 dir = vector.normalized();
		shapes.push(shape::line_segment(origin, tip, stroke));
		shapes.push(shape::line_segment(tip, tip - (rot * dir) * tip_length, stroke));
		shapes.push(shape::line_segment(tip, tip - (rot.inverse() * dir) * tip_length, stroke));
	}
}
<* Rust: `PlotItem::initialize` for `Arrows`. *>
fn void Arrows.initialize(&self, double x_min, double x_max) @dynamic
{
	self.origins.generate_points(x_min, x_max);
	self.tips.generate_points(x_min, x_max);
}
<* Rust: `PlotItem::color` for `Arrows`. *>
fn Color32 Arrows.item_color(&self) @dynamic => self.color_;
<* Rust: `PlotItem::base` for `Arrows`. *>
fn PlotItemBase* Arrows.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `Arrows`: the origins. *>
fn PlotGeometry Arrows.geometry(&self) @dynamic => { POINTS, self.origins.points() };
<* Rust: `PlotItem::bounds` for `Arrows`: of the origins. *>
fn PlotBounds Arrows.bounds(&self) @dynamic => self.origins.bounds();
<* Rust: `PlotItem::find_closest` for `Arrows` (the default). *>
fn ClosestElem? Arrows.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic
	=> default_find_closest(self, point, transform);
<* Rust: `PlotItem::on_hover` for `Arrows` (the default). *>
fn void Arrows.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                        LabelFormatter* label_formatter) @dynamic
	=> default_on_hover(self, r, elem, shapes, cursors, plot, label_formatter);

<* Constructors of `Points` (Rust: `Points::...`). *>
module egui_plot::points;
import egui_plot, ecolor;

<* Points named `name`. Rust: `Points::new`. *>
fn Points new(String name, PlotPoints series) => {
	.base_ = plot_item_base::new(name), .series = series, .shape_ = CIRCLE, .filled_ = true, .radius_ = 1.0f,
};

<* Constructors of `Polygon` (Rust: `Polygon::...`). *>
module egui_plot::polygon;
import egui_plot;

<* A polygon through `series`. Rust: `Polygon::new`. *>
fn Polygon new(String name, PlotPoints series) => {
	.base_ = plot_item_base::new(name), .series = series, .stroke_ = { 1.0f, { 0, 0, 0, 0 } }, .style_ = line_style::SOLID,
};

<* Constructors of `Text` (Rust: `Text::...`). *>
module egui_plot::text;
import egui_plot, emath;

<* `text` centered at `position`. Rust: `Text::new`. *>
fn Text new(String name, PlotPoint position, String text) => {
	.base_ = plot_item_base::new(name), .text = text, .position = position, .anchor_ = emath::CENTER_CENTER,
};

<* Constructors of `Arrows` (Rust: `Arrows::...`). *>
module egui_plot::arrows;
import egui_plot;

<* Arrows from `origins[i]` to `tips[i]`. Rust: `Arrows::new`. *>
fn Arrows new(String name, PlotPoints origins, PlotPoints tips) => {
	.base_ = plot_item_base::new(name), .origins = origins, .tips = tips,
};
