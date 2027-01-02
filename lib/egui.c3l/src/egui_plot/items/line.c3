<*
 Horizontal and vertical lines filling the plot (egui_plot/src/items/line.rs): `HLine`, `VLine`.
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* A horizontal line filling the full width of the plot. Rust: `HLine`. *>
struct HLine (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	double y;  // where the line is
	Stroke stroke_;  // TRANSPARENT color: automatic
	LineStyle style_;  // solid / dotted / dashed
}

<* A vertical line filling the full height of the plot. Rust: `VLine`. *>
struct VLine (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	double x;  // where the line is
	Stroke stroke_;  // TRANSPARENT color: automatic
	LineStyle style_;  // solid / dotted / dashed
}

<* Add a stroke. Rust: `HLine::stroke`. *>
fn HLine HLine.stroke(self, Stroke stroke) { self.stroke_ = stroke; return self; }
<* Stroke width. A high value means the plot thickens. Rust: `HLine::width`. *>
fn HLine HLine.width(self, float width) { self.stroke_.width = width; return self; }
<* Stroke color. Default is TRANSPARENT, which means a color will be auto-assigned. Rust: `HLine::color`. *>
fn HLine HLine.color(self, Color32 color) { self.stroke_.color = color; return self; }
<* Set the line's style. Default is solid (`line_style::SOLID`). Rust: `HLine::style`. *>
fn HLine HLine.style(self, LineStyle style) { self.style_ = style; return self; }
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `hline::new` is unique and stable for each item, or set unique
 and stable ids with `HLine.id`. Rust: `HLine::name`.
*>
fn HLine HLine.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `HLine::highlight`.
*>
fn HLine HLine.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `HLine::allow_hover`. *>
fn HLine HLine.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `hline::new`. Rust: `HLine::id`.
*>
macro HLine HLine.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Add a stroke. Rust: `VLine::stroke`. *>
fn VLine VLine.stroke(self, Stroke stroke) { self.stroke_ = stroke; return self; }
<* Stroke width. A high value means the plot thickens. Rust: `VLine::width`. *>
fn VLine VLine.width(self, float width) { self.stroke_.width = width; return self; }
<* Stroke color. Default is TRANSPARENT, which means a color will be auto-assigned. Rust: `VLine::color`. *>
fn VLine VLine.color(self, Color32 color) { self.stroke_.color = color; return self; }
<* Set the line's style. Default is solid (`line_style::SOLID`). Rust: `VLine::style`. *>
fn VLine VLine.style(self, LineStyle style) { self.style_ = style; return self; }
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `vline::new` is unique and stable for each item, or set unique
 and stable ids with `VLine.id`. Rust: `VLine::name`.
*>
fn VLine VLine.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `VLine::highlight`.
*>
fn VLine VLine.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `VLine::allow_hover`. *>
fn VLine VLine.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `vline::new`. Rust: `VLine::id`.
*>
macro VLine VLine.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `HLine`. *>
fn void HLine.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	Pos2[] points = alloc::alloc_array(ui.ctx.frame_allocator(), Pos2, 2);
	points[0] = transform.position_from_point({ transform.bounds_.min_.x, self.y });
	points[1] = transform.position_from_point({ transform.bounds_.max_.x, self.y });
	self.style_.style_line(points, path_stroke::from_stroke(self.stroke_), self.base_.highlight, shapes);
}
<* Rust: `PlotItem::initialize` for `HLine` (nothing to do). *>
fn void HLine.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `HLine`. *>
fn Color32 HLine.item_color(&self) @dynamic => self.stroke_.color;
<* Rust: `PlotItem::base` for `HLine`. *>
fn PlotItemBase* HLine.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `HLine` (none). *>
fn PlotGeometry HLine.geometry(&self) @dynamic => { .kind = NONE };
<* Rust: `PlotItem::bounds` for `HLine`: only y. *>
fn PlotBounds HLine.bounds(&self) @dynamic
{
	PlotBounds b = NOTHING;
	b.min_.y = self.y;
	b.max_.y = self.y;
	return b;
}
<* Rust: `PlotItem::find_closest` for `HLine` (no geometry: never hovered). *>
fn ClosestElem? HLine.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic => NO_ELEMENT~;
<* Rust: `PlotItem::on_hover` for `HLine`. *>
fn void HLine.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                       LabelFormatter* label_formatter) @dynamic {}

<* Rust: `PlotItem::shapes` for `VLine`. *>
fn void VLine.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	Pos2[] points = alloc::alloc_array(ui.ctx.frame_allocator(), Pos2, 2);
	points[0] = transform.position_from_point({ self.x, transform.bounds_.min_.y });
	points[1] = transform.position_from_point({ self.x, transform.bounds_.max_.y });
	self.style_.style_line(points, path_stroke::from_stroke(self.stroke_), self.base_.highlight, shapes);
}
<* Rust: `PlotItem::initialize` for `VLine` (nothing to do). *>
fn void VLine.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `VLine`. *>
fn Color32 VLine.item_color(&self) @dynamic => self.stroke_.color;
<* Rust: `PlotItem::base` for `VLine`. *>
fn PlotItemBase* VLine.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `VLine` (none). *>
fn PlotGeometry VLine.geometry(&self) @dynamic => { .kind = NONE };
<* Rust: `PlotItem::bounds` for `VLine`: only x. *>
fn PlotBounds VLine.bounds(&self) @dynamic
{
	PlotBounds b = NOTHING;
	b.min_.x = self.x;
	b.max_.x = self.x;
	return b;
}
<* Rust: `PlotItem::find_closest` for `VLine` (no geometry: never hovered). *>
fn ClosestElem? VLine.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic => NO_ELEMENT~;
<* Rust: `PlotItem::on_hover` for `VLine`. *>
fn void VLine.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                       LabelFormatter* label_formatter) @dynamic {}

<* A 1-point vertical line through `pointer` across the plot frame. Rust: `vertical_line`. *>
fn Shape vertical_line(Pos2 pointer, PlotTransform* transform, Color32 line_color)
{
	Rect frame = transform.frame_;
	return shape::line_segment({ pointer.x, frame.top() }, { pointer.x, frame.bottom() }, { 1.0f, line_color });
}
<* A 1-point horizontal line through `pointer` across the plot frame. Rust: `horizontal_line`. *>
fn Shape horizontal_line(Pos2 pointer, PlotTransform* transform, Color32 line_color)
{
	Rect frame = transform.frame_;
	return shape::line_segment({ frame.left(), pointer.y }, { frame.right(), pointer.y }, { 1.0f, line_color });
}

<* Constructors of `HLine` (Rust: `HLine::...`). *>
module egui_plot::hline;
import egui_plot;

<* A horizontal line at `y`. Rust: `HLine::new`. *>
fn HLine new(String name, double y) => { plot_item_base::new(name), y, { 1.0f, { 0, 0, 0, 0 } }, line_style::SOLID };

<* Constructors of `VLine` (Rust: `VLine::...`). *>
module egui_plot::vline;
import egui_plot;

<* A vertical line at `x`. Rust: `VLine::new`. *>
fn VLine new(String name, double x) => { plot_item_base::new(name), x, { 1.0f, { 0, 0, 0, 0 } }, line_style::SOLID };
