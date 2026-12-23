<*
 Axes (egui_plot/src/axis.rs): `Axis`, `AxisHints` (axis configuration), the axis widget that paints tick
 labels, and `PlotTransform` (plot <-> screen coordinates).
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse;

<* Gap between tick labels and axis label, in units of the axis label height. *>
const float AXIS_LABEL_GAP @private = 0.25f;

<* X or Y axis. Rust: `Axis` (usable as an index: `X` = 0, `Y` = 1 via `.ordinal`). *>
enum Axis : char
{
	X,  // horizontal
	Y,  // vertical
}

<*
 Formats a tick label: the mark and the shown `{ min, max }` range of the axis; return a `tmem` string.
 Rust: `AxisFormatterFn` (`Fn(GridMark, &RangeInclusive<f64>) -> String`).
*>
alias AxisFormatterFn = fn String(GridMark mark, double[2] range, void* user);

<* Formats with as many decimals as the step size needs. Rust: `AxisHints::default_formatter`. *>
fn String default_axis_formatter(GridMark mark, double[2] range, void* user) @private
{
	// Example: If the step to the next tick is `0.01`, we should use 2 decimals of precision.
	long num = (long)-math::round(math::log10(mark.step_size));
	sz num_decimals = num < 0 ? 0 : (sz)num;
	return emath::format_with_decimals_in_range(tmem, mark.value, num_decimals, num_decimals);
}

<* Axis configuration: label, tick formatter, placement, spacing. Rust: `AxisHints`. *>
struct AxisHints
{
	String label_;  // axis label ("" = none)
	AxisFormatterFn formatter_;  // tick label formatter
	void* formatter_user;  // passed to `formatter_`
	float min_thickness_;  // minimum thickness of the axis area
	Placement placement_;  // where the axis goes
	Rangef label_spacing_;  // labels fade in between these spacings
	bool has_tick_label_color;  // is `tick_label_color_` set
	Color32 tick_label_color_;
	bool has_tick_label_font;  // is `tick_label_font_` set
	FontId tick_label_font_;
}

<*
 Specify a custom formatter for ticks. Rust: `AxisHints::formatter`.

 @param fmt : "Gets the raw tick mark (value and step size) and the currently shown range on this axis."
*>
fn AxisHints AxisHints.formatter(self, AxisFormatterFn fmt, void* user = null) { self.formatter_ = fmt; self.formatter_user = user; return self; }
<* Axis label (default none). Rust: `AxisHints::label`. *>
fn AxisHints AxisHints.label(self, String label) { self.label_ = label; return self; }
<* Minimum thickness of the axis. Rust: `AxisHints::min_thickness`. *>
fn AxisHints AxisHints.min_thickness(self, float min_thickness) { self.min_thickness_ = min_thickness; return self; }
<* Deprecated: use `min_thickness` instead. Specify the maximum number of digits for ticks. Rust: `AxisHints::max_digits`. *>
fn AxisHints AxisHints.max_digits(self, usz digits) => self.min_thickness(12.0f * (float)digits);
<*
 Specify the placement of the axis. For an x-axis use `VPlacement`, for a y-axis `HPlacement` (converted with
 `VPlacement.to_placement()` / `HPlacement.to_placement()`). Rust: `AxisHints::placement`.
*>
fn AxisHints AxisHints.placement(self, Placement placement) { self.placement_ = placement; return self; }
<*
 Set the minimum spacing between labels. When labels get closer together than `range.min`, they become
 invisible; when they get further apart than `range.max`, they are at full opacity.

 Labels can never be closer together than the `Plot.grid_spacing` setting. Rust: `AxisHints::label_spacing`.
*>
fn AxisHints AxisHints.label_spacing(self, Rangef range) { self.label_spacing_ = range; return self; }
<* Color of the tick labels. Rust: `AxisHints::tick_label_color`. *>
fn AxisHints AxisHints.tick_label_color(self, Color32 color) { self.has_tick_label_color = true; self.tick_label_color_ = color; return self; }
<* Font of the tick labels. Rust: `AxisHints::tick_label_font`. *>
fn AxisHints AxisHints.tick_label_font(self, FontId font) { self.has_tick_label_font = true; self.tick_label_font_ = font; return self; }

<* Format a mark with the configured formatter. *>
fn String AxisHints.format(&self, GridMark mark, double[2] range)
	=> self.formatter_ ? self.formatter_(mark, range, self.formatter_user) : default_axis_formatter(mark, range, null);

<* An axis area: paints the tick labels and the axis label. Rust: `AxisWidget` (crate-private). *>
struct AxisWidget
{
	double[2] range;  // shown range of the axis
	AxisHints hints;  // configuration
	Rect rect;  // where the labels go
	bool has_transform;  // is `transform` set
	PlotTransform transform;
	GridMark[] steps;  // the marks
}

<* Paint the axis; returns its response and the thickness it needed. Rust: `AxisWidget::ui`. *>
fn Response AxisWidget.ui(&self, Ui* ui, Axis axis, float* thickness_out)
{
	Response response = ui.interact(self.rect, ui.next_auto_id().with("axis_widget"), egui::SENSE_HOVER);
	ui.skip_ahead_auto_ids(1);
	*thickness_out = 0.0f;
	if (!self.has_transform) return response;
	float tick_labels_thickness = self.add_tick_labels(ui, axis);
	*thickness_out = tick_labels_thickness;
	if (self.hints.label_.len == 0) return response;

	Color32 color = ui.style.visuals.text_color();
	// Styling framework (null without a stylesheet): `plot_axis`'s color.
	if (StyleProps* sp = ui.style_props(PLOT_AXIS)) if (sp.has(COLOR)) color = sp.color;
	Galley* galley = ui.painter.layout_no_wrap(self.hints.label_, ui.style.text_style_font(BODY), color);
	Vec2 size = galley.size();
	Pos2 text_pos;
	Rect r = response.rect;
	if (self.hints.placement_ == LEFT_BOTTOM)
	{
		text_pos = axis == X ? (Pos2){ r.center_bottom().x - size.x * 0.5f, r.max.y - size.y * (1.0f + AXIS_LABEL_GAP) }
		                     : (Pos2){ r.min.x - size.y * AXIS_LABEL_GAP, r.center().y + size.x * 0.5f };
	}
	else
	{
		text_pos = axis == X ? (Pos2){ r.center().x - size.x * 0.5f, r.min.y + size.y * AXIS_LABEL_GAP }
		                     : (Pos2){ r.max.x - size.y * (1.0f - AXIS_LABEL_GAP), r.center().y + size.x * 0.5f };
	}
	*thickness_out = tick_labels_thickness + size.y * (1.0f + AXIS_LABEL_GAP);
	float angle = axis == X ? 0.0f : -(float)math::PI / 2.0f;
	ui.painter.add(rotated_text(text_pos, galley, color, angle, text_pos));
	return response;
}

<* Paint the tick labels; returns the thickness they need. Rust: `AxisWidget::add_tick_labels`. *>
fn float AxisWidget.add_tick_labels(&self, Ui* ui, Axis axis)
{
	const float SIDE_MARGIN = 4.0f;   // margin on both sides of the text on the Y axis
	FontId font_id = self.hints.has_tick_label_font ? self.hints.tick_label_font_ : ui.style.text_style_font(BODY);
	// Styling framework (null without a stylesheet): `plot_axis`'s color and font size, unless set in code.
	StyleProps* sp = ui.style_props(PLOT_AXIS);
	if (sp && sp.has(FONT_SIZE) && !self.hints.has_tick_label_font) font_id.size = sp.font_size;
	bool styled_color = sp && sp.has(COLOR);
	Rangef label_spacing = self.hints.label_spacing_;
	float thickness = 0.0f;
	PlotTransform* transform = &self.transform;
	foreach (step : self.steps)
	{
		String text = self.hints.format(step, self.range);
		if (text.len == 0) continue;
		float spacing_in_points = (float)math::abs(transform.dpos_dvalue()[axis.ordinal] * step.step_size);
		if (spacing_in_points <= label_spacing.min) continue;   // too close together
		// Fade in labels as they get further apart.
		float strength = emath::remap_clamp(spacing_in_points, label_spacing, { 0.0f, 1.0f });
		Color32 text_color = self.hints.has_tick_label_color ? self.hints.tick_label_color_.gamma_multiply(math::sqrt(strength))
		                   : styled_color ? sp.color.gamma_multiply(math::sqrt(strength))
		                                  : color_from_strength(ui, strength);
		Galley* galley = ui.painter.layout_no_wrap(text, font_id, text_color);
		Vec2 galley_size = galley.size();
		if (axis == Y) galley_size.x += 2.0f * SIDE_MARGIN;
		if (spacing_in_points < galley_size[axis.ordinal]) continue;   // the galley won't fit
		if (axis == X)
		{
			thickness = math::max(thickness, galley_size.y);
			float center_x = transform.position_from_point_x(step.value);
			float y = self.hints.placement_.to_vplacement() == BOTTOM ? self.rect.min.y : self.rect.max.y - galley_size.y;
			ui.painter.galley({ center_x - galley_size.x / 2.0f, y }, galley, text_color);
		}
		else
		{
			thickness = math::max(thickness, galley_size.x);
			float center_y = transform.position_from_point_y(step.value);
			float x = self.hints.placement_.to_hplacement() == LEFT ? self.rect.max.x - galley_size.x + SIDE_MARGIN
			                                                       : self.rect.min.x + SIDE_MARGIN;
			ui.painter.galley({ x, center_y - galley_size.y / 2.0f }, galley, text_color);
		}
	}
	return thickness;
}

// ---------------------------------------------------------------------------
// PlotTransform

<*
 The screen rectangle and the plot bounds, and the mapping between them. Rust: `PlotTransform`.
 Read the fields with `frame()` / `bounds()`.
*>
struct PlotTransform
{
	Rect frame_;  // the screen rectangle
	PlotBounds bounds_;  // the plot bounds
	Vec2b centered;  // always center the x-range / y-range of the bounds
	Vec2b inverted_axis;  // invert the x / y axis
}

<* The ui-space rectangle. Rust: `PlotTransform::frame`. *>
fn Rect PlotTransform.frame(&self) => self.frame_;
<* The plot-space bounds. Rust: `PlotTransform::bounds`. *>
fn PlotBounds PlotTransform.bounds(&self) => self.bounds_;
<* Replace the bounds. Rust: `PlotTransform::set_bounds`. *>
fn void PlotTransform.set_bounds(&self, PlotBounds bounds) => self.bounds_ = bounds;

<* Move the bounds by a screen-space delta `(dx, dy)` (centered axes don't move). Rust: `PlotTransform::translate_bounds`. *>
fn void PlotTransform.translate_bounds(&self, double dx, double dy)
{
	if (self.centered.x) dx = 0;
	if (self.centered.y) dy = 0;
	double[<2>] d = self.dvalue_dpos();
	self.bounds_.translate(dx * d.x, dy * d.y);
}

<* Zoom by a relative factor (> 1 zooms in) around the screen position `center`. Rust: `PlotTransform::zoom`. *>
fn void PlotTransform.zoom(&self, Vec2 zoom_factor, Pos2 center)
{
	PlotPoint c = self.value_from_position(center);
	PlotBounds new_bounds = self.bounds_;
	new_bounds.zoom(zoom_factor, c);
	if (new_bounds.is_valid()) self.bounds_ = new_bounds;
}

<* Screen x of a plot x value. Rust: `PlotTransform::position_from_point_x`. *>
fn float PlotTransform.position_from_point_x(&self, double value)
{
	double l = self.frame_.left();
	double r = self.frame_.right();
	return (float)(self.inverted_axis.x ? emath::remap_f64(value, self.bounds_.min_.x, self.bounds_.max_.x, r, l)
	                                     : emath::remap_f64(value, self.bounds_.min_.x, self.bounds_.max_.x, l, r));
}
<* Screen y of a plot y value (y grows upwards in the plot). Rust: `PlotTransform::position_from_point_y`. *>
fn float PlotTransform.position_from_point_y(&self, double value)
{
	double t = self.frame_.top();
	double b = self.frame_.bottom();
	return (float)(self.inverted_axis.y ? emath::remap_f64(value, self.bounds_.min_.y, self.bounds_.max_.y, t, b)
	                                     : emath::remap_f64(value, self.bounds_.min_.y, self.bounds_.max_.y, b, t));
}
<* Screen position of a plot point. Rust: `PlotTransform::position_from_point`. *>
fn Pos2 PlotTransform.position_from_point(&self, PlotPoint value)
	=> { self.position_from_point_x(value.x), self.position_from_point_y(value.y) };

<* Plot point at a screen position. Rust: `PlotTransform::value_from_position`. *>
fn PlotPoint PlotTransform.value_from_position(&self, Pos2 pos)
{
	double l = self.frame_.left();
	double r = self.frame_.right();
	double t = self.frame_.top();
	double b = self.frame_.bottom();
	double x = self.inverted_axis.x ? emath::remap_f64(pos.x, r, l, self.bounds_.min_.x, self.bounds_.max_.x)
	                                : emath::remap_f64(pos.x, l, r, self.bounds_.min_.x, self.bounds_.max_.x);
	double y = self.inverted_axis.y ? emath::remap_f64(pos.y, t, b, self.bounds_.min_.y, self.bounds_.max_.y)
	                                : emath::remap_f64(pos.y, b, t, self.bounds_.min_.y, self.bounds_.max_.y);
	return { x, y };
}

<*
 Transform a rectangle of plot values (spanned by two points) to a screen-coordinate rectangle. This typically
 means that the rect is mirrored vertically (top becomes bottom and vice versa), since the plot's coordinate
 system has +Y up, while egui has +Y down. Rust: `PlotTransform::rect_from_values`.
*>
fn Rect PlotTransform.rect_from_values(&self, PlotPoint value1, PlotPoint value2)
	=> rect::from_two_pos(self.position_from_point(value1), self.position_from_point(value2));

<* Screen points per plot unit on x. Rust: `PlotTransform::dpos_dvalue_x`. *>
fn double PlotTransform.dpos_dvalue_x(&self)
	=> (self.inverted_axis.x ? -1.0 : 1.0) * (double)self.frame_.width() / self.bounds_.width();
<* Screen points per plot unit on y (negative: screen y grows down). Rust: `PlotTransform::dpos_dvalue_y`. *>
fn double PlotTransform.dpos_dvalue_y(&self)
	=> (self.inverted_axis.y ? 1.0 : -1.0) * (double)self.frame_.height() / self.bounds_.height();
<* Screen points per plot unit. Rust: `PlotTransform::dpos_dvalue`. *>
fn double[<2>] PlotTransform.dpos_dvalue(&self) => { self.dpos_dvalue_x(), self.dpos_dvalue_y() };
<* Plot units per screen point. Rust: `PlotTransform::dvalue_dpos`. *>
fn double[<2>] PlotTransform.dvalue_dpos(&self) => 1.0 / self.dpos_dvalue();

<* scale.x / scale.y: 1 means the same scale on both axes. *>
fn double PlotTransform.aspect(&self)
	=> (self.bounds_.width() / (double)self.frame_.width()) / (self.bounds_.height() / (double)self.frame_.height());

<* Set the aspect ratio by expanding x or y (never contracts). Rust: `set_aspect_by_expanding`. *>
fn void PlotTransform.set_aspect_by_expanding(&self, double aspect)
{
	double current_aspect = self.aspect();
	if (math::abs(current_aspect - aspect) < 1e-5) return;
	if (current_aspect < aspect)
	{
		self.bounds_.expand_x((aspect / current_aspect - 1.0) * self.bounds_.width() * 0.5);
	}
	else
	{
		self.bounds_.expand_y((current_aspect / aspect - 1.0) * self.bounds_.height() * 0.5);
	}
}

<* Set the aspect ratio by changing the given axis. Rust: `set_aspect_by_changing_axis`. *>
fn void PlotTransform.set_aspect_by_changing_axis(&self, double aspect, Axis axis)
{
	double current_aspect = self.aspect();
	if (math::abs(current_aspect - aspect) < 1e-5) return;
	if (axis == X)
	{
		self.bounds_.expand_x((aspect / current_aspect - 1.0) * self.bounds_.width() * 0.5);
	}
	else
	{
		self.bounds_.expand_y((current_aspect / aspect - 1.0) * self.bounds_.height() * 0.5);
	}
}

<* Constructors of `PlotTransform` (Rust: `PlotTransform::...`). *>
module egui_plot::plot_transform;
import egui_plot, egui, emath;

<*
 A transform, sanitizing the bounds: non-finite axes become [-1, 1], zero-size axes are centered on their value
 with the other axis' size (or 1), and `center_axis` axes are made symmetric. Rust: `PlotTransform::new`.
*>
fn PlotTransform new(Rect frame, PlotBounds bounds, Vec2b center_axis)
{
	PlotBounds new_bounds = bounds;
	if (!bounds.is_finite_x())
	{
		new_bounds.set_x(plot_bounds::new_symmetrical(1.0));
	}
	else if (bounds.width() <= 0.0)
	{
		new_bounds.set_x_center_width(bounds.center().x, bounds.is_valid_y() ? bounds.height() : 1.0);
	}
	if (!bounds.is_finite_y())
	{
		new_bounds.set_y(plot_bounds::new_symmetrical(1.0));
	}
	else if (bounds.height() <= 0.0)
	{
		new_bounds.set_y_center_height(bounds.center().y, bounds.is_valid_x() ? bounds.width() : 1.0);
	}
	if (center_axis.x) new_bounds.make_x_symmetrical();
	if (center_axis.y) new_bounds.make_y_symmetrical();
	return { .frame_ = frame, .bounds_ = new_bounds, .centered = center_axis };
}

<* Like `new`, with inverted axes. Rust: `PlotTransform::new_with_invert_axis`. *>
fn PlotTransform new_with_invert_axis(Rect frame, PlotBounds bounds, Vec2b center_axis, Vec2b invert_axis)
{
	PlotTransform t = new(frame, bounds, center_axis);
	t.inverted_axis = invert_axis;
	return t;
}

<* Constructors of `AxisHints` (Rust: `AxisHints::...`). *>
module egui_plot::axis_hints;
import egui_plot, emath;

<* Default configuration for `axis`: no label, default formatter, min thickness 14. Rust: `AxisHints::new`. *>
fn AxisHints new(Axis axis) => {
	.min_thickness_ = 14.0f,
	.placement_ = LEFT_BOTTOM,
	.label_spacing_ = axis == X ? (Rangef){ 60.0f, 80.0f } : (Rangef){ 20.0f, 30.0f },   // x labels can get wide
};
<* Default configuration of an x-axis. Rust: `AxisHints::new_x`. *>
fn AxisHints new_x() => new(X);
<* Default configuration of a y-axis. Rust: `AxisHints::new_y`. *>
fn AxisHints new_y() => new(Y);

<* Constructors of `AxisWidget` (Rust: `AxisWidget::...`). *>
module egui_plot::axis_widget;
import egui_plot, emath;

<* An axis widget for `rect`. If `rect` has a width or height of 0, it is calculated from ticks and text. Rust: `AxisWidget::new`. *>
fn AxisWidget new(AxisHints hints, Rect rect) => { .hints = hints, .rect = rect };
