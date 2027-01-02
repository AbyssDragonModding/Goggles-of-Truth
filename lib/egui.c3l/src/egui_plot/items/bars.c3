<*
 Bar charts and box plots (egui_plot/src/items/bar_chart.rs, box_plot.rs).
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* Decimals that show a value at the given plot units per point: 0..6. *>
fn usz value_decimals(PlotTransform* transform, Orientation orientation) @private
{
	double[<2>] d = transform.dvalue_dpos();
	double scale = orientation == HORIZONTAL ? d.x : d.y;
	double decimals = math::ceil(-math::log10(math::abs(scale)));
	if (!(decimals > 0)) return 0;   // also catches NaN
	return decimals > 6 ? 6 : (usz)decimals;
}

// ---------------------------------------------------------------------------
// Bar

<*
 One bar in a `BarChart`. Potentially floating, allowing stacked bar charts. Width can be changed to allow
 variable-width histograms. Rust: `Bar`. Fields whose Rust names are also builder names end in `_`
 (`name_`, `stroke_`, `fill_`, `base_offset_` with `has_base_offset` for `Option`).
*>
struct Bar (RectElement)
{
	<* Name of the plot element in the diagram (annotated by the default formatter). *>
	String name_;
	<* Which direction the bar faces in the diagram. Default: vertical. *>
	Orientation orientation;
	<* Position on the argument (input) axis: X if vertical, Y if horizontal. *>
	double argument;
	<* Position on the value (output) axis: Y if vertical, X if horizontal. Negative goes down/left. *>
	double value;
	bool has_base_offset;  // is `base_offset_` set
	<* For stacked bars, this denotes where the bar starts. Unset (`has_base_offset` false) if the base axis. *>
	double base_offset_;
	<* Thickness of the bar (default 0.5). *>
	double bar_width;
	<* Line width and color (TRANSPARENT color: the chart's color). *>
	Stroke stroke_;
	<* Fill color (TRANSPARENT: the chart's color). *>
	Color32 fill_;
}

<* Name of this bar chart element. Rust: `Bar::name`. *>
fn Bar Bar.name(self, String name) { self.name_ = name; return self; }
<* Add a custom stroke. Rust: `Bar::stroke`. *>
fn Bar Bar.stroke(self, Stroke stroke) { self.stroke_ = stroke; return self; }
<* Add a custom fill color. Rust: `Bar::fill`. *>
fn Bar Bar.fill(self, Color32 color) { self.fill_ = color; return self; }
<*
 Offset the base of the bar (instead of 0). This offset is on the Y axis for a vertical bar and on the X axis
 for a horizontal bar. Rust: `Bar::base_offset`.
*>
fn Bar Bar.base_offset(self, double offset) { self.has_base_offset = true; self.base_offset_ = offset; return self; }
<* Set the bar width. Rust: `Bar::width`. *>
fn Bar Bar.width(self, double width) { self.bar_width = width; return self; }
<* Set the orientation of the element as vertical (the default). The argument axis is X. Rust: `Bar::vertical`. *>
fn Bar Bar.vertical(self) { self.orientation = VERTICAL; return self; }
<* Set the orientation of the element as horizontal. The argument axis is Y. Rust: `Bar::horizontal`. *>
fn Bar Bar.horizontal(self) { self.orientation = HORIZONTAL; return self; }

<* The lower end of the bar's value range. Rust: `Bar::lower`. *>
fn double Bar.lower(&self)
{
	if (!math::signbit(self.value)) return self.has_base_offset ? self.base_offset_ : 0.0;
	return self.has_base_offset ? self.base_offset_ + self.value : self.value;
}
<* The upper end of the bar's value range. Rust: `Bar::upper`. *>
fn double Bar.upper(&self)
{
	if (!math::signbit(self.value)) return self.has_base_offset ? self.base_offset_ + self.value : self.value;
	return self.has_base_offset ? self.base_offset_ : 0.0;
}

<* Paint the bar. Rust: `Bar::add_shapes`. *>
fn void Bar.add_shapes(&self, PlotTransform* transform, bool highlighted, List{Shape}* shapes)
{
	Stroke stroke = self.stroke_;
	Color32 fill = self.fill_;
	if (highlighted) highlighted_color(&stroke, &fill);
	Rect rect = transform.rect_from_values(self.bounds_min(), self.bounds_max());
	shapes.push(shape::rect(rect, corner_radius::ZERO, fill, stroke, INSIDE));
}

<* Rust: `RectElement::name` for `Bar`. *>
fn String Bar.elem_name(&self) @dynamic => self.name_;
<* Rust: `RectElement::bounds_min` for `Bar`. *>
fn PlotPoint Bar.bounds_min(&self) @dynamic => point_at(self.orientation, self.argument - self.bar_width / 2.0, self.lower());
<* Rust: `RectElement::bounds_max` for `Bar`. *>
fn PlotPoint Bar.bounds_max(&self) @dynamic => point_at(self.orientation, self.argument + self.bar_width / 2.0, self.upper());
<* Rust: `RectElement::values_with_ruler` for `Bar`. *>
fn PlotPoint[] Bar.values_with_ruler(&self, Allocator allocator = tmem) @dynamic
{
	double base = self.has_base_offset ? self.base_offset_ : 0.0;
	PlotPoint[] out = alloc::alloc_array(allocator, PlotPoint, self.has_base_offset ? 2 : 1);
	out[0] = point_at(self.orientation, self.argument, base + self.value);
	if (self.has_base_offset) out[1] = point_at(self.orientation, self.argument, self.base_offset_);
	return out;
}
<* Rust: `RectElement::orientation` for `Bar`. *>
fn Orientation Bar.elem_orientation(&self) @dynamic => self.orientation;
<* Rust: `RectElement::corner_value` for `Bar` (the default: the upper corner). *>
fn PlotPoint Bar.corner_value(&self) @dynamic => self.bounds_max();
<* Rust: `RectElement::default_values_format` for `Bar`. *>
fn String Bar.default_values_format(&self, PlotTransform* transform) @dynamic
	=> format_number(self.value, value_decimals(transform, self.orientation));

// ---------------------------------------------------------------------------
// BarChart

<* Formats the hover text of a bar. Rust: `Fn(&Bar, &BarChart) -> String`. *>
alias BarFormatterFn = fn String(Bar* bar, BarChart* chart, void* user);

<* A bar chart. Rust: `BarChart`. *>
struct BarChart (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	Bar[] bars;  // the bars (copied by `bar_chart::new`)
	Color32 default_color;  // the chart's color
	<* A custom element formatter for the hover text (optional). *>
	BarFormatterFn element_formatter_;
	void* element_formatter_user;  // passed to `element_formatter_`
}

<*
 Set the default color. It is set on all bars that do not already have a specific color (fill at 20%). This is
 the color that shows up in the legend. It can be overridden at the bar level (see `Bar`).
 Default is TRANSPARENT, which means a color will be auto-assigned. Rust: `BarChart::color`.
*>
fn BarChart BarChart.color(self, Color32 color)
{
	self.default_color = color;
	foreach (&b : self.bars)
	{
		if (b.fill_.same_as(color32::TRANSPARENT) && b.stroke_.color.same_as(color32::TRANSPARENT))
		{
			b.fill_ = color.linear_multiply(0.2f);
			b.stroke_.color = color;
		}
	}
	return self;
}
<*
 Set all elements to be in a vertical orientation (the default). The argument axis will be X and bar values
 will be on the Y axis. Rust: `BarChart::vertical`.
*>
fn BarChart BarChart.vertical(self) { foreach (&b : self.bars) b.orientation = VERTICAL; return self; }
<*
 Set all elements to be in a horizontal orientation. The argument axis will be Y and bar values will be on the
 X axis. Rust: `BarChart::horizontal`.
*>
fn BarChart BarChart.horizontal(self) { foreach (&b : self.bars) b.orientation = HORIZONTAL; return self; }
<* Set the width (thickness) of all its elements. Rust: `BarChart::width`. *>
fn BarChart BarChart.width(self, double width) { foreach (&b : self.bars) b.bar_width = width; return self; }
<*
 Add a custom way to format an element (the hover text of the bars). Can be used to display a set number of
 decimals or custom labels. The string must outlive the frame (e.g. `tmem`). Rust: `BarChart::element_formatter`.
*>
fn BarChart BarChart.element_formatter(self, BarFormatterFn formatter, void* user = null)
{
	self.element_formatter_ = formatter;
	self.element_formatter_user = user;
	return self;
}
<*
 Stacks the bars on top of the bars at the same index of `others`. Positive values are stacked on top of other
 positive values (on the highest upper end); negative values are stacked below other negative values (below
 the lowest lower end). Rust: `BarChart::stack_on`.
*>
fn BarChart BarChart.stack_on(self, BarChart*[] others)
{
	foreach (index, &bar : self.bars)
	{
		bool positive = !math::signbit(bar.value);
		bool found = false;
		double best;
		foreach (other : others)
		{
			if (index >= other.bars.len) continue;
			double v = positive ? other.bars[index].upper() : other.bars[index].lower();
			if (!found || (positive ? v > best : v < best)) best = v;
			found = true;
		}
		if (found)
		{
			bar.has_base_offset = true;
			bar.base_offset_ = best;
		}
	}
	return self;
}
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `bar_chart::new` is unique and stable for each item, or set
 unique and stable ids with `BarChart.id`. Rust: `BarChart::name`.
*>
fn BarChart BarChart.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `BarChart::highlight`.
*>
fn BarChart BarChart.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `BarChart::allow_hover`. *>
fn BarChart BarChart.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `bar_chart::new`. Rust: `BarChart::id`.
*>
macro BarChart BarChart.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `BarChart`. *>
fn void BarChart.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	foreach (&b : self.bars) b.add_shapes(transform, self.base_.highlight, shapes);
}
<* Rust: `PlotItem::initialize` for `BarChart` (nothing to do). *>
fn void BarChart.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `BarChart`. *>
fn Color32 BarChart.item_color(&self) @dynamic => self.default_color;
<* Rust: `PlotItem::base` for `BarChart`. *>
fn PlotItemBase* BarChart.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `BarChart` (rects). *>
fn PlotGeometry BarChart.geometry(&self) @dynamic => { .kind = RECTS };
<* Rust: `PlotItem::bounds` for `BarChart`. *>
fn PlotBounds BarChart.bounds(&self) @dynamic
{
	PlotBounds bounds = NOTHING;
	foreach (&b : self.bars) bounds.merge(((RectElement)b).elem_bounds());
	return bounds;
}
<* Rust: `PlotItem::find_closest` for `BarChart`. *>
fn ClosestElem? BarChart.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic
	=> find_closest_rect(self.bars, point, transform);
<* Rust: `PlotItem::on_hover` for `BarChart`. *>
fn void BarChart.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                          LabelFormatter* label_formatter) @dynamic
{
	if (elem.index >= self.bars.len) return;
	Bar* bar = &self.bars[elem.index];
	bar.add_shapes(plot.transform, true, shapes);
	String text;
	if (self.element_formatter_) text = self.element_formatter_(bar, self, self.element_formatter_user);
	add_rulers_and_text(bar, plot, text, self.element_formatter_ != null, shapes, cursors);
}

// ---------------------------------------------------------------------------
// BoxPlot

<* Contains the values of a single box in a box plot: whiskers, quartiles and median. Rust: `BoxSpread`. *>
struct BoxSpread
{
	<*
	 Value of the lower whisker (typically minimum).

	 The whisker is not drawn if `lower_whisker >= quartile1`.
	*>
	double lower_whisker;
	<* Value of the lower box threshold (typically 25% quartile). *>
	double quartile1;
	<* Value of the middle line in the box (typically median). *>
	double median;
	<* Value of the upper box threshold (typically 75% quartile). *>
	double quartile3;
	<*
	 Value of the upper whisker (typically maximum).

	 The whisker is not drawn if `upper_whisker <= quartile3`.
	*>
	double upper_whisker;
}

<*
 A box in a `BoxPlot` diagram. This is a low-level graphical element; it will not compute quartiles and
 whiskers, letting one use their preferred formula. Use `Points` to draw the outliers.
 Rust: `BoxElem`. Fields whose Rust names are also builder names end in `_`
 (`name_`, `stroke_`, `fill_`, `box_width_`, `whisker_width_`).
*>
struct BoxElem (RectElement)
{
	<* Name of the plot element in the diagram (annotated by the default formatter). *>
	String name_;
	<* Which direction the box faces in the diagram. Default: vertical. *>
	Orientation orientation;
	<* Position on the argument (input) axis: X if vertical, Y if horizontal. *>
	double argument;
	<* Values of the box. *>
	BoxSpread spread;
	<* Thickness of the box (default 0.25). *>
	double box_width_;
	<* Width of the whisker at minimum/maximum (default 0.15). *>
	double whisker_width_;
	<* Line width and color (TRANSPARENT color: the plot's color). *>
	Stroke stroke_;
	<* Fill color (TRANSPARENT: the plot's color). *>
	Color32 fill_;
}

<* Name of this box element. Rust: `BoxElem::name`. *>
fn BoxElem BoxElem.name(self, String name) { self.name_ = name; return self; }
<* Add a custom stroke. Rust: `BoxElem::stroke`. *>
fn BoxElem BoxElem.stroke(self, Stroke stroke) { self.stroke_ = stroke; return self; }
<* Add a custom fill color. Rust: `BoxElem::fill`. *>
fn BoxElem BoxElem.fill(self, Color32 color) { self.fill_ = color; return self; }
<* Set the box width. Rust: `BoxElem::box_width`. *>
fn BoxElem BoxElem.box_width(self, double width) { self.box_width_ = width; return self; }
<* Set the whisker width. Rust: `BoxElem::whisker_width`. *>
fn BoxElem BoxElem.whisker_width(self, double width) { self.whisker_width_ = width; return self; }
<* Set the orientation of the element as vertical (the default). The argument axis is X. Rust: `BoxElem::vertical`. *>
fn BoxElem BoxElem.vertical(self) { self.orientation = VERTICAL; return self; }
<* Set the orientation of the element as horizontal. The argument axis is Y. Rust: `BoxElem::horizontal`. *>
fn BoxElem BoxElem.horizontal(self) { self.orientation = HORIZONTAL; return self; }

<* Paint the box. Rust: `BoxElem::add_shapes`. *>
fn void BoxElem.add_shapes(&self, PlotTransform* transform, bool highlighted, List{Shape}* shapes)
{
	Stroke stroke = self.stroke_;
	Color32 fill = self.fill_;
	if (highlighted) highlighted_color(&stroke, &fill);
	Orientation o = self.orientation;
	double a = self.argument;
	double hb = self.box_width_ / 2.0;
	double hw = self.whisker_width_ / 2.0;
	BoxSpread s = self.spread;
	Rect rect = transform.rect_from_values(point_at(o, a - hb, s.quartile1), point_at(o, a + hb, s.quartile3));
	shapes.push(shape::rect(rect, corner_radius::ZERO, fill, stroke, INSIDE));
	shapes.push(box_line(transform, point_at(o, a - hb, s.median), point_at(o, a + hb, s.median), stroke));
	if (s.upper_whisker > s.quartile3)
	{
		shapes.push(box_line(transform, point_at(o, a, s.quartile3), point_at(o, a, s.upper_whisker), stroke));
		if (self.box_width_ > 0.0)
		{
			shapes.push(box_line(transform, point_at(o, a - hw, s.upper_whisker), point_at(o, a + hw, s.upper_whisker), stroke));
		}
	}
	if (s.lower_whisker < s.quartile1)
	{
		shapes.push(box_line(transform, point_at(o, a, s.quartile1), point_at(o, a, s.lower_whisker), stroke));
		if (self.box_width_ > 0.0)
		{
			shapes.push(box_line(transform, point_at(o, a - hw, s.lower_whisker), point_at(o, a + hw, s.lower_whisker), stroke));
		}
	}
}

<* A line segment between two plot points. *>
fn Shape box_line(PlotTransform* transform, PlotPoint v1, PlotPoint v2, Stroke stroke) @private
	=> shape::line_segment(transform.position_from_point(v1), transform.position_from_point(v2), stroke);

<* Rust: `RectElement::name` for `BoxElem`. *>
fn String BoxElem.elem_name(&self) @dynamic => self.name_;
<* Rust: `RectElement::bounds_min` for `BoxElem`. *>
fn PlotPoint BoxElem.bounds_min(&self) @dynamic
	=> point_at(self.orientation, self.argument - math::max(self.box_width_, self.whisker_width_) / 2.0, self.spread.lower_whisker);
<* Rust: `RectElement::bounds_max` for `BoxElem`. *>
fn PlotPoint BoxElem.bounds_max(&self) @dynamic
	=> point_at(self.orientation, self.argument + math::max(self.box_width_, self.whisker_width_) / 2.0, self.spread.upper_whisker);
<* Rust: `RectElement::values_with_ruler` for `BoxElem`. *>
fn PlotPoint[] BoxElem.values_with_ruler(&self, Allocator allocator = tmem) @dynamic
{
	PlotPoint[] out = alloc::alloc_array(allocator, PlotPoint, 5);
	out[0] = point_at(self.orientation, self.argument, self.spread.median);
	out[1] = point_at(self.orientation, self.argument, self.spread.quartile1);
	out[2] = point_at(self.orientation, self.argument, self.spread.quartile3);
	out[3] = point_at(self.orientation, self.argument, self.spread.upper_whisker);
	out[4] = point_at(self.orientation, self.argument, self.spread.lower_whisker);
	return out;
}
<* Rust: `RectElement::orientation` for `BoxElem`. *>
fn Orientation BoxElem.elem_orientation(&self) @dynamic => self.orientation;
<* Rust: `RectElement::corner_value` for `BoxElem`: the top of the upper whisker. *>
fn PlotPoint BoxElem.corner_value(&self) @dynamic => point_at(self.orientation, self.argument, self.spread.upper_whisker);
<* Rust: `RectElement::default_values_format` for `BoxElem`. *>
fn String BoxElem.default_values_format(&self, PlotTransform* transform) @dynamic
{
	int d = (int)math::max(value_decimals(transform, self.orientation), (usz)1);
	BoxSpread s = self.spread;
	return string::tformat("Max = %.*f\nQuartile 3 = %.*f\nMedian = %.*f\nQuartile 1 = %.*f\nMin = %.*f",
		d, s.upper_whisker, d, s.quartile3, d, s.median, d, s.quartile1, d, s.lower_whisker);
}

<* Formats the hover text of a box. Rust: `Fn(&BoxElem, &BoxPlot) -> String`. *>
alias BoxFormatterFn = fn String(BoxElem* elem, BoxPlot* plot, void* user);

<* A diagram containing a series of `BoxElem` elements (box-and-whisker plot). Rust: `BoxPlot`. *>
struct BoxPlot (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	BoxElem[] boxes;  // the boxes (copied by `box_plot::new`)
	Color32 default_color;  // the plot's color
	<* A custom element formatter for the hover text (optional). *>
	BoxFormatterFn element_formatter_;
	void* element_formatter_user;  // passed to `element_formatter_`
}

<*
 Set the default color. It is set on all elements that do not already have a specific color (fill at 20%).
 This is the color that shows up in the legend. It can be overridden at the element level (see `BoxElem`).
 Default is TRANSPARENT, which means a color will be auto-assigned. Rust: `BoxPlot::color`.
*>
fn BoxPlot BoxPlot.color(self, Color32 color)
{
	self.default_color = color;
	foreach (&b : self.boxes)
	{
		if (b.fill_.same_as(color32::TRANSPARENT) && b.stroke_.color.same_as(color32::TRANSPARENT))
		{
			b.fill_ = color.linear_multiply(0.2f);
			b.stroke_.color = color;
		}
	}
	return self;
}
<*
 Set all elements to be in a vertical orientation (the default). The argument axis will be X and values will be
 on the Y axis. Rust: `BoxPlot::vertical`.
*>
fn BoxPlot BoxPlot.vertical(self) { foreach (&b : self.boxes) b.orientation = VERTICAL; return self; }
<*
 Set all elements to be in a horizontal orientation. The argument axis will be Y and values will be on the
 X axis. Rust: `BoxPlot::horizontal`.
*>
fn BoxPlot BoxPlot.horizontal(self) { foreach (&b : self.boxes) b.orientation = HORIZONTAL; return self; }
<*
 Add a custom way to format an element (the hover text of the boxes). Can be used to display a set number of
 decimals or custom labels. The string must outlive the frame. Rust: `BoxPlot::element_formatter`.
*>
fn BoxPlot BoxPlot.element_formatter(self, BoxFormatterFn formatter, void* user = null)
{
	self.element_formatter_ = formatter;
	self.element_formatter_user = user;
	return self;
}
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `box_plot::new` is unique and stable for each item, or set
 unique and stable ids with `BoxPlot.id`. Rust: `BoxPlot::name`.
*>
fn BoxPlot BoxPlot.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `BoxPlot::highlight`.
*>
fn BoxPlot BoxPlot.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `BoxPlot::allow_hover`. *>
fn BoxPlot BoxPlot.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `box_plot::new`. Rust: `BoxPlot::id`.
*>
macro BoxPlot BoxPlot.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `BoxPlot`. *>
fn void BoxPlot.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	foreach (&b : self.boxes) b.add_shapes(transform, self.base_.highlight, shapes);
}
<* Rust: `PlotItem::initialize` for `BoxPlot` (nothing to do). *>
fn void BoxPlot.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `BoxPlot`. *>
fn Color32 BoxPlot.item_color(&self) @dynamic => self.default_color;
<* Rust: `PlotItem::base` for `BoxPlot`. *>
fn PlotItemBase* BoxPlot.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `BoxPlot` (rects). *>
fn PlotGeometry BoxPlot.geometry(&self) @dynamic => { .kind = RECTS };
<* Rust: `PlotItem::bounds` for `BoxPlot`. *>
fn PlotBounds BoxPlot.bounds(&self) @dynamic
{
	PlotBounds bounds = NOTHING;
	foreach (&b : self.boxes) bounds.merge(((RectElement)b).elem_bounds());
	return bounds;
}
<* Rust: `PlotItem::find_closest` for `BoxPlot`. *>
fn ClosestElem? BoxPlot.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic
	=> find_closest_rect(self.boxes, point, transform);
<* Rust: `PlotItem::on_hover` for `BoxPlot`. *>
fn void BoxPlot.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                         LabelFormatter* label_formatter) @dynamic
{
	if (elem.index >= self.boxes.len) return;
	BoxElem* b = &self.boxes[elem.index];
	b.add_shapes(plot.transform, true, shapes);
	String text;
	if (self.element_formatter_) text = self.element_formatter_(b, self, self.element_formatter_user);
	add_rulers_and_text(b, plot, text, self.element_formatter_ != null, shapes, cursors);
}

<* Constructors of `Bar` (Rust: `Bar::...`). *>
module egui_plot::bar;
import egui_plot;

<*
 Create a bar. Its `orientation` is set by its `BarChart` parent (`BarChart.vertical` / `.horizontal`). By
 default the bar is vertical, 0.5 wide, and its base is at zero. Rust: `Bar::new`.

 @param argument : "Position on the argument axis (X if vertical, Y if horizontal)."
 @param height : "Height of the bar (if vertical)."
*>
fn Bar new(double argument, double height) => {
	.argument = argument, .value = height, .bar_width = 0.5, .stroke_ = { 1.0f, { 0, 0, 0, 0 } },
};

<* Constructors of `BarChart` (Rust: `BarChart::...`). *>
module egui_plot::bar_chart;
import egui_plot;

<* A bar chart; `bars` is copied with `allocator`. It defaults to vertically oriented elements. Rust: `BarChart::new`. *>
fn BarChart new(String name, Bar[] bars, Allocator allocator = tmem)
{
	Bar[] copy = alloc::alloc_array(allocator, Bar, bars.len);
	copy[..] = bars[..];
	return { .base_ = plot_item_base::new(name), .bars = copy };
}

<* Constructors of `BoxSpread` (Rust: `BoxSpread::...`). *>
module egui_plot::box_spread;
import egui_plot;

<* The five values of a box. Rust: `BoxSpread::new`. *>
fn BoxSpread new(double lower_whisker, double quartile1, double median, double quartile3, double upper_whisker)
	=> { lower_whisker, quartile1, median, quartile3, upper_whisker };

<* Constructors of `BoxElem` (Rust: `BoxElem::...`). *>
module egui_plot::box_elem;
import egui_plot;

<*
 Create a box element, vertical at `argument`. Its `orientation` is set by its `BoxPlot` parent. See the
 `BoxElem` fields for a detailed description. Rust: `BoxElem::new`.
*>
fn BoxElem new(double argument, BoxSpread spread) => {
	.argument = argument, .spread = spread, .box_width_ = 0.25, .whisker_width_ = 0.15, .stroke_ = { 1.0f, { 0, 0, 0, 0 } },
};

<* Constructors of `BoxPlot` (Rust: `BoxPlot::...`). *>
module egui_plot::box_plot;
import egui_plot;

<*
 Create a plot containing multiple `boxes` (copied with `allocator`). It defaults to vertically oriented
 elements. Rust: `BoxPlot::new`.
*>
fn BoxPlot new(String name, BoxElem[] boxes, Allocator allocator = tmem)
{
	BoxElem[] copy = alloc::alloc_array(allocator, BoxElem, boxes.len);
	copy[..] = boxes[..];
	return { .base_ = plot_item_base::new(name), .boxes = copy };
}
