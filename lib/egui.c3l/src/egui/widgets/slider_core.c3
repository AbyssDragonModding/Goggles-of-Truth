<*
 The parts of a slider that do not depend on how many handles it has (egui/src/widgets/slider_core.rs).
 Shared by Slider and RangeSlider so the two cannot drift apart visually.

 A Rust `RangeInclusive<f64>` is a `double[<2>]` here: `{ start, end }`.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* When the user asks for an infinitely large range (e.g. logarithmic from zero), give a scale that this many orders of magnitude in size. *>
const double INF_RANGE_MAGNITUDE @private = 10.0;

<* How values are spread along a slider's rail. Rust: `egui::widgets::slider_core::SliderSpec`. *>
struct SliderSpec
{
	bool logarithmic;  // give the small values as much of the rail as the large ones
	<* For logarithmic sliders, the smallest positive value we are interested in. 1 for integer sliders, maybe 1e-6 for others. *>
	double smallest_positive;
	<* For logarithmic sliders, the largest positive value we are interested in before the slider switches to `INFINITY`, if that is the higher end. Default: INFINITY. *>
	double largest_finite;
}

<* Where a slider's handles may travel, and what a position along that travel means. Rust: `SliderGeometry`. *>
struct SliderGeometry
{
	SliderOrientation orientation;  // which way the rail runs
	HandleShape handle_shape;  // decides how far from the ends a handle may sit
	double[<2>] range;  // what the two ends of the rail stand for; may run high-to-low
	SliderSpec spec;  // how values are spread between those ends
	Rect rect;  // the space the widget was given, handles included
}

<* Half the width of a handle, before any interaction expansion. Rust: `SliderGeometry::handle_radius`. *>
fn float SliderGeometry.handle_radius(&self)
{
	float limit = self.orientation == HORIZONTAL ? self.rect.height() : self.rect.width();
	return limit / 2.5f;
}

<* The positions a handle's center may take, inset so a handle at either end stays inside. Rust: `SliderGeometry::position_range`. *>
fn Rangef SliderGeometry.position_range(&self)
{
	float handle_radius = self.handle_radius();
	if (self.handle_shape.kind == RECT) handle_radius *= self.handle_shape.aspect_ratio;
	if (self.orientation == HORIZONTAL) return self.rect.x_range().shrink(handle_radius);
	// The vertical case has to be flipped because the largest slider value maps to the lowest y value (which is at the top)
	return self.rect.y_range().shrink(handle_radius).flipped();
}

<* The rail, `2 * radius` thick, centered across the widget. Rust: `SliderGeometry::rail_rect`. *>
fn Rect SliderGeometry.rail_rect(&self, float radius)
{
	if (self.orientation == HORIZONTAL)
	{
		return rect::from_min_max({ self.rect.min.x, self.rect.center().y - radius }, { self.rect.max.x, self.rect.center().y + radius });
	}
	return rect::from_min_max({ self.rect.center().x - radius, self.rect.min.y }, { self.rect.center().x + radius, self.rect.max.y });
}

<* Where to paint a handle that sits at `position_1d` along the rail. Rust: `SliderGeometry::marker_center`. *>
fn Pos2 SliderGeometry.marker_center(&self, float position_1d, Rect* rail_rect)
	=> self.orientation == HORIZONTAL ? (Pos2){ position_1d, rail_rect.center().y } : (Pos2){ rail_rect.center().x, position_1d };

<* The space a handle centered on `center` covers, before any interaction expansion. Rust: `SliderGeometry::handle_rect`. *>
fn Rect SliderGeometry.handle_rect(&self, Pos2 center)
{
	float radius = self.handle_radius();
	Vec2 half_size = vec2::splat(radius);
	if (self.handle_shape.kind == RECT)
	{
		float a = self.handle_shape.aspect_ratio;
		half_size = self.orientation == HORIZONTAL ? (Vec2){ radius * a, radius } : (Vec2){ radius, radius * a };
	}
	return rect::from_center_size(center, half_size * 2.0f);
}

<*
 Whether a handle moves towards larger screen coordinates as its value grows. Rust: `SliderGeometry::position_grows_with_value`.

 False on a vertical rail, whose top is its high end, and on a rail that runs high-to-low.
*>
fn bool SliderGeometry.position_grows_with_value(&self)
{
	Rangef position_range = self.position_range();
	return (self.range[0] < self.range[1]) == (position_range.min < position_range.max);
}

<* The coordinate of `pointer_position_2d` along the rail. Rust: `SliderGeometry::pointer_position`. *>
fn float SliderGeometry.pointer_position(&self, Pos2 pointer_position_2d)
	=> self.orientation == HORIZONTAL ? pointer_position_2d.x : pointer_position_2d.y;

<* The value at `position` along the rail (e.g. the mouse position). Rust: `SliderGeometry::value_from_position`. *>
fn double SliderGeometry.value_from_position(&self, float position)
{
	double normalized = (double)emath::remap_clamp(position, self.position_range(), { 0.0f, 1.0f });
	return slider_value_from_normalized(normalized, self.range, &self.spec);
}

<* Where along the rail a handle standing for `value` belongs. Rust: `SliderGeometry::position_from_value`. *>
fn float SliderGeometry.position_from_value(&self, double value)
{
	double normalized = slider_normalized_from_value(value, self.range, &self.spec);
	Rangef r = self.position_range();
	return emath::lerp(r.min, r.max, (float)normalized);
}

<* How much the value changes per point of travel, at `value` (the speed of the DragValue next to the rail). Rust: `SliderGeometry::gradient_at`. *>
fn double SliderGeometry.gradient_at(&self, double value)
{
	float position = self.position_from_value(value);
	return self.value_from_position(position + 0.5f) - self.value_from_position(position - 0.5f);
}

// ----------------------------------------------------------------------------

<* The editable numbers a slider shows beside its rail, one per handle. Rust: `DragValueSettings`. *>
struct DragValueSettings
{
	bool show;  // show them at all
	bool has_speed;  // is `speed` set (Rust: `Option`)
	double speed;  // how fast a number moves per point of drag; default: as fast as its handle
	ValueFormat format;  // how the numbers are written and read back
}

<* The settings a Slider and a RangeSlider have in common. Rust: `SliderCore`. *>
struct SliderCore
{
	double[<2>] range;  // what the two ends of the rail stand for; may run high-to-low
	SliderSpec spec;  // linear or logarithmic
	SliderClamping clamping;  // when values outside `range` are pulled back in
	bool smart_aim;  // guide dragged values towards round numbers
	SliderOrientation orientation;  // which way the rail runs
	WidgetText text;  // a label shown after the widget
	bool has_step;  // is `step` set (Rust: `Option`)
	double step;  // the smallest change a value may take
	DragValueSettings drag_value;  // the editable numbers beside the rail
	bool has_handle_shape;  // is `handle_shape` set; else `Visuals.handle_shape`
	HandleShape handle_shape;  // the shape of the handles
	float width;  // length of the rail; 0: `Spacing.slider_width` (not in Rust)
}

<* The ends of the rail as a low-to-high range, whichever way the rail runs. Rust: `SliderCore::sorted_range`. *>
fn double[<2>] SliderCore.sorted_range(&self)
	=> { math::min(self.range[0], self.range[1]), math::max(self.range[0], self.range[1]) };

<* The values a handle may be set to: the rail, or anything at all if the widget never clamps. Rust: `SliderCore::editable_range`. *>
fn double[<2>] SliderCore.editable_range(&self)
	=> self.clamping == NEVER ? (double[<2>]){ -double::inf, double::inf } : self.sorted_range();

<* A value as read back from the widget's storage. Rust: `SliderCore::existing`. *>
fn double SliderCore.existing(&self, double value)
	=> self.clamping == ALWAYS ? clamp_value_to_range(value, self.range) : value;

<* A value as it is about to be stored: clamped, on the step grid, and rounded. Rust: `SliderCore::rounded`. *>
fn double SliderCore.rounded(&self, double value)
{
	if (self.clamping != NEVER) value = clamp_value_to_range(value, self.range);
	if (self.has_step)
	{
		double start = self.range[0];
		value = start + math::round((value - start) / self.step) * self.step;
	}
	return self.drag_value.format.round(value);
}

<* Where the handles may travel this frame, and what a position there means. Rust: `SliderCore::geometry`. *>
fn SliderGeometry SliderCore.geometry(&self, Rect rect, Ui* ui)
	=> { self.orientation, self.has_handle_shape ? self.handle_shape : ui.style.visuals.handle_shape, self.range, self.spec, rect };

<* The space the rail asks for, handles included. Rust: `SliderCore::desired_size`. *>
fn Vec2 SliderCore.desired_size(&self, Ui* ui)
{
	float thickness = math::max(ui.ctx.fonts().row_height(ui.style.text_style_font(BODY)), ui.style.spacing.interact_size.y);
	float length = self.width > 0.0f ? self.width : ui.style.spacing.slider_width;
	return self.orientation == HORIZONTAL ? (Vec2){ length, thickness } : (Vec2){ thickness, length };
}

<*
 The value `rail_steps` steps along the rail away from `prev_value`: one point along the rail per step, or the
 widget's own `step` in the direction the handle would move. Rust: `SliderCore::stepped_value`.
*>
fn double SliderCore.stepped_value(&self, SliderGeometry* geom, double prev_value, float rail_steps)
{
	float ui_point_per_step = 1.0f; // move this many ui points for each step
	float prev_position = geom.position_from_value(prev_value);
	float new_position = prev_position + ui_point_per_step * rail_steps;
	double new_value;
	if (self.has_step)
	{
		new_value = prev_value + (double)(rail_steps * value_direction(geom)) * self.step;
	}
	else if (self.smart_aim)
	{
		float aim_radius = 0.49f * ui_point_per_step; // Chosen so we don't include `prev_value` in the search.
		new_value = emath::best_in_range_f64(geom.value_from_position(new_position - aim_radius), geom.value_from_position(new_position + aim_radius));
	}
	else
	{
		new_value = geom.value_from_position(new_position);
	}
	if (self.drag_value.format.has_max_decimals)
	{
		// `rounded` rounds, so ensure we reach at the least the next breakpoint
		// (with a little leeway for floating point errors: 0.1 isn't representable in binary).
		double min_increment = 1.0 / math::pow(10.0, (double)self.drag_value.format.max_decimals_);
		if (prev_value < new_value)
		{
			new_value = math::max(new_value, prev_value + min_increment * 1.001);
		}
		else if (new_value < prev_value)
		{
			new_value = math::min(new_value, prev_value - min_increment * 1.001);
		}
	}
	return new_value;
}

<*
 How fast the number beside the rail should move, for a number currently at `value`: `step` when stepped from
 the keyboard, else as fast as the handle. Rust: `SliderCore::drag_value_speed_at`.

 A number stepped from the keyboard moves by `step`, so rounding does not snap it back.
 Otherwise it moves at the rate the handle would, which on a logarithmic rail depends on where the handle is.
*>
fn double SliderCore.drag_value_speed_at(&self, Ui* ui, SliderGeometry* geom, double value)
{
	InputState* input = ui.ctx.input();
	sz arrow_presses = num_key_presses(input, ARROW_UP) + num_key_presses(input, ARROW_RIGHT)
		+ num_key_presses(input, ARROW_DOWN) + num_key_presses(input, ARROW_LEFT);
	if (self.has_step && arrow_presses > 0) return self.step;
	return self.drag_value.has_speed ? self.drag_value.speed : geom.gradient_at(value);
}

<*
 The editable number beside the rail. `bounds` is what the number may be typed or dragged to.
 Whether a value already outside them is pulled in follows `clamping`.
 Rust: `SliderCore::drag_value_ui`.
*>
fn Response SliderCore.drag_value_ui(&self, Ui* ui, double* value, double[<2>] bounds, double speed)
{
	DragValue dv = drag_value::new(value)
		.speed(speed)
		.format(self.drag_value.format)
		.range(bounds[0], bounds[1])
		.clamp_existing_to_range(self.clamping == ALWAYS);
	return dv.ui(ui);
}

// ----------------------------------------------------------------------------
// Painting.

<* Paints the rail and returns it, so the caller can line the fill up with it. Rust: `slider_core::paint_rail`. *>
fn Rect paint_rail(Ui* ui, SliderGeometry* geom)
{
	float rail_radius = math::max(ui.style.spacing.slider_rail_height / 2.0f, 0.0f);
	Rect rail_rect = geom.rail_rect(rail_radius);
	Widgets* w = &ui.style.visuals.widgets;
	ui.painter.rect_filled(rail_rect, w.inactive.corner_radius, w.inactive.bg_fill);
	return rail_rect;
}

<*
 Paints the accent fill over `span` of the rail (screen coordinates along the rail's axis), overhanging each end
 by the corner radius but clipped to the rail. Rust: `slider_core::paint_fill`.
*>
fn void paint_fill(Ui* ui, Rect rail_rect, Rangef span, SliderOrientation orientation, WidgetLook* look = null)
{
	CornerRadius corner_radius = ui.style.visuals.widgets.inactive.corner_radius;
	float span_min = math::min(span.min, span.max);
	float span_max = math::max(span.min, span.max);
	Rect fill_rect = rail_rect;
	if (orientation == HORIZONTAL)
	{
		float overhang = (float)corner_radius.nw;
		fill_rect.min.x = math::max(span_min - overhang, rail_rect.min.x);
		fill_rect.max.x = math::min(span_max + overhang, rail_rect.max.x);
	}
	else
	{
		float overhang = (float)corner_radius.se;
		fill_rect.min.y = math::max(span_min - overhang, rail_rect.min.y);
		fill_rect.max.y = math::min(span_max + overhang, rail_rect.max.y);
	}
	// Styling framework: the fill takes the look's accent color.
	Color32 fill = look && look.props.has(ACCENT_COLOR) ? look.accent_color() : ui.style.visuals.selection.bg_fill;
	ui.painter.rect_filled(fill_rect, corner_radius, fill);
}

<* Paints one handle centered on `center`, in whatever shape the geometry asks for. Rust: `slider_core::paint_handle`. *>
fn void paint_handle(Ui* ui, SliderGeometry* geom, Pos2 center, WidgetVisuals* visuals, WidgetLook* look = null)
{
	float radius = geom.handle_radius();
	if (look && look.is_rich())
	{
		// Styling framework: the handle is painted by the look (a circle has every corner rounded by its radius).
		Rect r = geom.handle_shape.kind == CIRCLE ? rect::from_center_size(center, vec2::splat(2 * (radius + visuals.expansion))) : geom.handle_rect(center).expand(visuals.expansion);
		if (geom.handle_shape.kind == CIRCLE) { float rr = radius + visuals.expansion; look.v.radius = { rr, rr, rr, rr }; }
		ui.paint_styled(look, r);
		return;
	}
	Color32 fill = visuals.bg_fill;
	Stroke stroke = visuals.fg_stroke;
	if (look && look.props.has(ACCENT_COLOR))
	{
		// Styling framework: an accented handle (CSS `accent-color`), lighter while hovered or dragged, with a thin
		// white ring so it stands out from the filled rail.
		Color32 accent = look.accent_color();
		fill = visuals.expansion > 0 ? accent.lerp_to_gamma(ecolor::color32::WHITE, 0.15f) : accent;
		stroke = { 1.5f, ecolor::color32::WHITE };
	}
	if (geom.handle_shape.kind == CIRCLE)
	{
		ui.painter.circle(center, radius + visuals.expansion, fill, stroke);
		return;
	}
	Rect rect = geom.handle_rect(center).expand(visuals.expansion);
	ui.painter.rect(rect, visuals.corner_radius, fill, stroke, INSIDE);
}

// ----------------------------------------------------------------------------
// Interaction.

<* The value a pointer at `pointer_position_2d` is asking for. Rust: `slider_core::value_at_pointer`. *>
fn double value_at_pointer(Ui* ui, SliderGeometry* geom, Pos2 pointer_position_2d, bool smart_aim)
{
	float position = geom.pointer_position(pointer_position_2d);
	if (!smart_aim) return geom.value_from_position(position);
	float aim_rad = aim_radius(ui.ctx.input());
	return emath::best_in_range_f64(geom.value_from_position(position - aim_rad), geom.value_from_position(position + aim_rad));
}

<*
 How many steps along the rail the keyboard asked for this frame; positive steps move the handle towards larger
 screen coordinates: right, or down. An arrow key moves the handle the way it points.
 Also locks the arrow keys along the slider's axis, so stepping does not move focus. Screen reader INCREMENT /
 DECREMENT requests step the value (so they move along the rail the way the value grows). Rust: `slider_core::keyboard_steps`.
*>
fn float keyboard_steps(Ui* ui, Response* response, SliderGeometry* geom)
{
	sz decrement;
	sz increment;
	if (response.has_focus())
	{
		// Pressing arrows in the orientation of the slider should not move focus to the next widget.
		ui.ctx.memory().set_focus_lock_filter(response.id, {
			.horizontal_arrows = geom.orientation == HORIZONTAL,
			.vertical_arrows = geom.orientation == VERTICAL,
		});
		Key dec_key = geom.orientation == HORIZONTAL ? Key.ARROW_LEFT : Key.ARROW_UP;
		// Note that this is for moving the slider position, so up = decrement y coordinate:
		Key inc_key = geom.orientation == HORIZONTAL ? Key.ARROW_RIGHT : Key.ARROW_DOWN;
		decrement = num_key_presses(ui.ctx.input(), dec_key);
		increment = num_key_presses(ui.ctx.input(), inc_key);
	}
	float arrow_steps = (float)increment - (float)decrement;
	InputState* input = ui.ctx.input();
	float value_steps = (float)input.num_accesskit_action_requests(response.id, INCREMENT)
		- (float)input.num_accesskit_action_requests(response.id, DECREMENT);
	return arrow_steps + value_steps * value_direction(geom);
}

<*
 The value a screen reader asked this handle to take. The last request of the frame wins.
 Rust: `slider_core::accesskit_set_value_request`.
*>
fn double? accesskit_set_value_request(Ui* ui, Id id)
{
	double? result = NOT_FOUND~;
	foreach (request : ui.ctx.input().accesskit_action_requests(id, SET_VALUE))
	{
		if (request.has_data && request.data.kind == NUMERIC_VALUE) result = request.data.numeric_value;
	}
	return result;
}

<*
 Tells a screen reader what this handle is worth and how far it may go.

 `bounds` is the reported extent; `editable_range` is where a step is actually accepted, which differs when the
 widget does not clamp. `step` is only reported if `has_step`. Rust: `slider_core::declare_accesskit_slider`.
*>
fn void declare_accesskit_slider(Ui* ui, Id id, double value, double[<2>] bounds, double[<2>] editable_range, bool has_step, double step)
{
	AccessKitNode* builder = ui.ctx.accesskit_node_builder(id);
	if (!builder) return;
	builder.set_min_numeric_value(bounds[0]);
	builder.set_max_numeric_value(bounds[1]);
	if (has_step) builder.set_numeric_value_step(step);
	builder.add_action(SET_VALUE);
	if (value < editable_range[1]) builder.add_action(INCREMENT);
	if (editable_range[0] < value) builder.add_action(DECREMENT);
}

<* Which way along the rail the value grows: 1 towards larger screen coordinates, else -1. *>
fn float value_direction(SliderGeometry* geom) @private => geom.position_grows_with_value() ? 1.0f : -1.0f;

<* Number of presses of `key` this frame (Rust: `InputState::num_presses`). *>
fn sz num_key_presses(InputState* input, Key key)
{
	sz n;
	foreach (&ev : input.events) if (ev.kind == KEY && ev.key.pressed && ev.key.key == key) n++;
	return n;
}

<* How far from the pointer to aim for round values: one physical pixel. Rust: `InputState::aim_radius`. *>
fn float aim_radius(InputState* input) @private => 1.0f / input.pixels_per_point;

// ----------------------------------------------------------------------------
// Helpers for converting slider range to/from normalized [0-1] range. Always clamps.
// Logarithmic sliders are allowed to include zero and infinity, even though mathematically it doesn't make sense.

fn double lerp_f64(double a, double b, double t) @private => (1.0 - t) * a + t * b;

fn double remap_f64(double x, double from_min, double from_max, double to_min, double to_max) @private
	=> lerp_f64(to_min, to_max, (x - from_min) / (from_max - from_min));

<* The value at `normalized` (0..1) along `range`. Rust: `slider_core::value_from_normalized`. *>
fn double slider_value_from_normalized(double normalized, double[<2>] range, SliderSpec* spec)
{
	double min = range[0];
	double max = range[1];
	if (math::is_nan(min) || math::is_nan(max)) return double::nan;
	if (min == max) return min;
	if (min > max) return slider_value_from_normalized(1.0 - normalized, { max, min }, spec);
	if (normalized <= 0.0) return min;
	if (normalized >= 1.0) return max;
	if (!spec.logarithmic) return lerp_f64(min, max, math::clamp(normalized, 0.0, 1.0));
	if (max <= 0.0)
	{
		// non-positive range
		return -slider_value_from_normalized(normalized, { -min, -max }, spec);
	}
	if (0.0 <= min)
	{
		double[2] logs = range_log10(min, max, spec);
		return math::pow(10.0, lerp_f64(logs[0], logs[1], normalized));
	}
	double zero_cutoff = logarithmic_zero_cutoff(min, max);
	if (normalized < zero_cutoff)
	{
		// negative
		return slider_value_from_normalized(remap_f64(normalized, 0.0, zero_cutoff, 0.0, 1.0), { min, 0.0 }, spec);
	}
	// positive
	return slider_value_from_normalized(remap_f64(normalized, zero_cutoff, 1.0, 0.0, 1.0), { 0.0, max }, spec);
}

<* Where `value` is (0..1) along `range`. Rust: `slider_core::normalized_from_value`. *>
fn double slider_normalized_from_value(double value, double[<2>] range, SliderSpec* spec)
{
	double min = range[0];
	double max = range[1];
	if (math::is_nan(min) || math::is_nan(max)) return double::nan;
	if (min == max) return 0.5; // empty range, show center of slider
	if (min > max) return 1.0 - slider_normalized_from_value(value, { max, min }, spec);
	if (value <= min) return 0.0;
	if (value >= max) return 1.0;
	if (!spec.logarithmic) return emath::remap_clamp_f64(value, min, max, 0.0, 1.0);
	if (max <= 0.0)
	{
		// non-positive range
		return slider_normalized_from_value(-value, { -min, -max }, spec);
	}
	if (0.0 <= min)
	{
		double[2] logs = range_log10(min, max, spec);
		return emath::remap_clamp_f64(math::log10(value), logs[0], logs[1], 0.0, 1.0);
	}
	double zero_cutoff = logarithmic_zero_cutoff(min, max);
	if (value < 0.0)
	{
		// negative
		return remap_f64(slider_normalized_from_value(value, { min, 0.0 }, spec), 0.0, 1.0, 0.0, zero_cutoff);
	}
	// positive side
	return remap_f64(slider_normalized_from_value(value, { 0.0, max }, spec), 0.0, 1.0, zero_cutoff, 1.0);
}

<*
 @require spec.logarithmic : "spec must be logarithmic"
 @require min <= max : "min must be less than or equal to max"
*>
fn double[2] range_log10(double min, double max, SliderSpec* spec) @private
{
	if (min == 0.0 && max == double::inf) return { math::log10(spec.smallest_positive), INF_RANGE_MAGNITUDE };
	if (min == 0.0)
	{
		if (spec.smallest_positive < max) return { math::log10(spec.smallest_positive), math::log10(max) };
		return { math::log10(max) - INF_RANGE_MAGNITUDE, math::log10(max) };
	}
	if (max == double::inf)
	{
		if (min < spec.largest_finite) return { math::log10(min), math::log10(spec.largest_finite) };
		return { math::log10(min), math::log10(min) + INF_RANGE_MAGNITUDE };
	}
	return { math::log10(min), math::log10(max) };
}

<*
 Where to put the zero cutoff for logarithmic sliders that cross zero.
 @require min < 0.0 && 0.0 < max : "min must be negative and max positive"
*>
fn double logarithmic_zero_cutoff(double min, double max) @private
{
	double min_magnitude = min == -double::inf ? INF_RANGE_MAGNITUDE : math::abs(math::log10(math::abs(min)));
	double max_magnitude = max == double::inf ? INF_RANGE_MAGNITUDE : math::abs(math::log10(max));
	return min_magnitude / (min_magnitude + max_magnitude);
}

module egui::slider_spec;
import egui;

<* Linear, smallest positive 1e-6, largest finite infinity. Rust: `SliderSpec::default()`. *>
fn SliderSpec default_() => { false, 1e-6, double::inf };

module egui::drag_value_settings;
import egui;

<* Shown, speed from the handle, default format. Rust: `DragValueSettings::default()`. *>
fn DragValueSettings default_() => { .show = true, .format = value_format::default_() };

module egui::slider_core;
import egui;

<* A horizontal, linear, clamping slider over `start..=end`, with a number beside it. Rust: `SliderCore::new`. *>
fn SliderCore new(double start, double end)
	=> { .range = { start, end }, .spec = slider_spec::default_(), .clamping = ALWAYS, .smart_aim = true, .orientation = HORIZONTAL,
	     .drag_value = drag_value_settings::default_() };
