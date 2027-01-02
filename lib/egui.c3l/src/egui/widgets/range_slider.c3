<*
 RangeSlider (egui/src/widgets/range_slider.rs): select a range of numbers with a two-handled slider.
 The handles may meet but never cross. Looks and behaves like Slider, but with two handles.

   ui.add(&&range_slider::new(&low, &high, 0, 100).text("Range"));

 Each handle is its own node in the accessibility tree (a slider labelled "<text> low" / "<text> high").
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* One of the two handles of a RangeSlider. *>
enum RangeSliderHandle : char
{
	LOW,
	HIGH,
}

<* The handle grabbed by the current drag, stored in `Memory.data` under the widget id. *>
struct RangeSliderGrab
{
	RangeSliderHandle handle;
}

<*
 Select a range of numbers with a two-handled slider. Rust: `egui::RangeSlider`.

 The handles may meet but never cross. Looks and behaves like `Slider`, but with two handles.

   ui.add(&&range_slider::new(&low, &high, 0, 100).text("Range"));

 The default size is set by `Spacing.slider_width`.
*>
struct RangeSlider (Widget)
{
	Numeric get_set_low;  // the low end
	Numeric get_set_high;  // the high end
	SliderCore core;  // rail, numbers and label
	double min_separation_;  // the closest the two handles may come to each other, in values
}

<* Helper: equivalent to `fixed_decimals(0).smallest_positive(1.0).step_by(1.0)`. Rust: `RangeSlider::integer`. *>
fn RangeSlider RangeSlider.integer(self) => self.fixed_decimals(0).smallest_positive(1.0).step_by(1.0);

<* Show a text label next to the widget (a String or a WidgetText). Rust: `RangeSlider::text`. *>
macro RangeSlider RangeSlider.text(self, text)
{
	$if $Typeof(text)::typeid == WidgetText::typeid:
		self.core.text = text;
	$else
		self.core.text = widget_text::from_str(text);
	$endif
	return self;
}

<* Set the color of the text shown next to the slider. Rust: `RangeSlider::text_color`. *>
fn RangeSlider RangeSlider.text_color(self, Color32 text_color) { self.core.text = self.core.text.color(text_color); return self; }
<*
 The closest the handles may come, in values rather than points. Rust: `RangeSlider::min_separation`.

 Default: `0.0`, which lets the range collapse to nothing.
*>
fn RangeSlider RangeSlider.min_separation(self, double min_separation) { self.min_separation_ = min_separation; return self; }
<* Which way the rail runs. Default: `HORIZONTAL`. Rust: `RangeSlider::orientation`. *>
fn RangeSlider RangeSlider.orientation(self, SliderOrientation orientation) { self.core.orientation = orientation; return self; }
<* Make this a vertical range slider. Rust: `RangeSlider::vertical`. *>
fn RangeSlider RangeSlider.vertical(self) { self.core.orientation = VERTICAL; return self; }
<* Controls when the values are clamped to the range. Default: `SliderClamping.ALWAYS`. Rust: `RangeSlider::clamping`. *>
fn RangeSlider RangeSlider.clamping(self, SliderClamping clamping) { self.core.clamping = clamping; return self; }
<* Guide the values towards round numbers while dragging. Default: `true`. Rust: `RangeSlider::smart_aim`. *>
fn RangeSlider RangeSlider.smart_aim(self, bool smart_aim) { self.core.smart_aim = smart_aim; return self; }

<* Set the minimal change of the values. Value `0.0` effectively disables the feature. Default: `0.0`. Rust: `RangeSlider::step_by`. *>
fn RangeSlider RangeSlider.step_by(self, double step)
{
	self.core.has_step = step != 0.0;
	self.core.step = step;
	return self;
}

<* Change the shape of both handles (for this slider only). Default: `Visuals.handle_shape`. Rust: `RangeSlider::handle_shape`. *>
fn RangeSlider RangeSlider.handle_shape(self, HandleShape handle_shape)
{
	self.core.has_handle_shape = true;
	self.core.handle_shape = handle_shape;
	return self;
}

<* Replace how values are spread along the rail. Rust: `RangeSlider::spec`. *>
fn RangeSlider RangeSlider.spec(self, SliderSpec spec) { self.core.spec = spec; return self; }
<* Give the small values as much of the rail as the large ones. Default: `false`. Rust: `RangeSlider::logarithmic`. *>
fn RangeSlider RangeSlider.logarithmic(self, bool logarithmic) { self.core.spec.logarithmic = logarithmic; return self; }
<*
 For logarithmic sliders that includes zero: what is the smallest positive value you want to be able to select?
 Default: `1e-6`. Rust: `RangeSlider::smallest_positive`.
*>
fn RangeSlider RangeSlider.smallest_positive(self, double smallest_positive) { self.core.spec.smallest_positive = smallest_positive; return self; }
<*
 For logarithmic sliders, the largest positive value we are interested in before the slider switches to
 `INFINITY`, if that is the higher end. Default: `INFINITY`. Rust: `RangeSlider::largest_finite`.
*>
fn RangeSlider RangeSlider.largest_finite(self, double largest_finite) { self.core.spec.largest_finite = largest_finite; return self; }
<* Replace every setting for the numbers beside the rail. Rust: `RangeSlider::drag_value`. *>
fn RangeSlider RangeSlider.drag_value(self, DragValueSettings drag_value) { self.core.drag_value = drag_value; return self; }
<* Show an editable value beside each end of the rail: low before it, high after it. Default: `true`. Rust: `RangeSlider::show_value`. *>
fn RangeSlider RangeSlider.show_value(self, bool show_value) { self.core.drag_value.show = show_value; return self; }

<* How much the numbers beside the rail change per point of drag. Default: the rate the handles move at. Rust: `RangeSlider::drag_value_speed`. *>
fn RangeSlider RangeSlider.drag_value_speed(self, double drag_value_speed)
{
	self.core.drag_value.has_speed = true;
	self.core.drag_value.speed = drag_value_speed;
	return self;
}

<* Replace how the numbers are written and read back. Rust: `RangeSlider::format`. *>
fn RangeSlider RangeSlider.format(self, ValueFormat format) { self.core.drag_value.format = format; return self; }
<*
 Show a prefix before both numbers, e.g. "x: ". Rust: `RangeSlider::prefix`.

 Goes in front of any prefix already set, so `.prefix("b").prefix("a")` shows `ab`.
*>
fn RangeSlider RangeSlider.prefix(self, String prefix) { self.core.drag_value.format = self.core.drag_value.format.prefix(prefix); return self; }
<*
 Add a suffix to both numbers, e.g. a unit (a degree sign or " m"). Rust: `RangeSlider::suffix`.

 Goes after any suffix already set, so `.suffix("a").suffix("b")` shows `ab`.
*>
fn RangeSlider RangeSlider.suffix(self, String suffix) { self.core.drag_value.format = self.core.drag_value.format.suffix(suffix); return self; }
<* Set the minimum number of decimals to display. Default: `0`. Rust: `RangeSlider::min_decimals`. *>
fn RangeSlider RangeSlider.min_decimals(self, sz min_decimals) { self.core.drag_value.format = self.core.drag_value.format.min_decimals(min_decimals); return self; }
<* Set a maximum number of decimals to display. Rust: `RangeSlider::max_decimals`. *>
fn RangeSlider RangeSlider.max_decimals(self, sz max_decimals) { self.core.drag_value.format = self.core.drag_value.format.max_decimals(max_decimals); return self; }
<*
 Set the maximum number of decimals to display, or null to let the widget pick. Rust: `RangeSlider::max_decimals_opt`.

 Values will also be rounded to this number of decimals when it is set.
*>
fn RangeSlider RangeSlider.max_decimals_opt(self, sz* max_decimals) { self.core.drag_value.format = self.core.drag_value.format.max_decimals_opt(max_decimals); return self; }
<* Show exactly this many decimals. Rust: `RangeSlider::fixed_decimals`. *>
fn RangeSlider RangeSlider.fixed_decimals(self, sz num_decimals) { self.core.drag_value.format = self.core.drag_value.format.fixed_decimals(num_decimals); return self; }
<* Set a formatter for both numbers. Rust: `RangeSlider::custom_formatter`. *>
fn RangeSlider RangeSlider.custom_formatter(self, NumFormatter formatter, void* user = null) { self.core.drag_value.format = self.core.drag_value.format.custom_formatter(formatter, user); return self; }
<* Set a parser for both numbers, accepting what `RangeSlider.custom_formatter` writes. Rust: `RangeSlider::custom_parser`. *>
fn RangeSlider RangeSlider.custom_parser(self, NumParser parser, void* user = null) { self.core.drag_value.format = self.core.drag_value.format.custom_parser(parser, user); return self; }
<*
 Display and parse both numbers as binary integers. See `ValueFormat.binary`. Rust: `RangeSlider::binary`.
 @require min_width > 0
*>
fn RangeSlider RangeSlider.binary(self, sz min_width, bool twos_complement) { self.core.drag_value.format = self.core.drag_value.format.binary(min_width, twos_complement); return self; }
<*
 Display and parse both numbers as octal integers. See `ValueFormat.octal`. Rust: `RangeSlider::octal`.
 @require min_width > 0
*>
fn RangeSlider RangeSlider.octal(self, sz min_width, bool twos_complement) { self.core.drag_value.format = self.core.drag_value.format.octal(min_width, twos_complement); return self; }
<*
 Display and parse both numbers as hexadecimal integers. See `ValueFormat.hexadecimal`. Rust: `RangeSlider::hexadecimal`.
 @require min_width > 0
*>
fn RangeSlider RangeSlider.hexadecimal(self, sz min_width, bool twos_complement, bool upper)
{
	self.core.drag_value.format = self.core.drag_value.format.hexadecimal(min_width, twos_complement, upper);
	return self;
}
<* Update the values on each key press while a number is being typed. Default: `true`. Rust: `RangeSlider::update_while_editing`. *>
fn RangeSlider RangeSlider.update_while_editing(self, bool update) { self.core.drag_value.format = self.core.drag_value.format.update_while_editing(update); return self; }
<* Length of the rail (not in Rust, where it is `Spacing.slider_width`). *>
fn RangeSlider RangeSlider.width(self, float width) { self.core.width = width; return self; }

fn double RangeSlider.get_low(&self) @private => self.core.existing(self.get_set_low.get());
fn double RangeSlider.get_high(&self) @private => self.core.existing(self.get_set_high.get());

<*
 What `handle` may be set to, given where the other handle stands: as far as its neighbor, less any separation
 the widget insists on, and never past `within`: the rail for what the widget stores and reports, or all values
 when it never clamps. Rust: the private `RangeSlider::bounds`.
*>
fn double[<2>] RangeSlider.bounds(&self, RangeSliderHandle handle, double low, double high, double[<2>] within)
{
	double min = within[0];
	double max = within[1];
	if (handle == LOW) return { min, math::clamp(high - self.min_separation_, min, max) };
	return { math::clamp(low + self.min_separation_, min, max), max };
}

<* What `handle` may be set to right now. *>
fn double[<2>] RangeSlider.editable_bounds(&self, RangeSliderHandle handle) @private
	=> self.bounds(handle, self.get_low(), self.get_high(), self.core.editable_range());

<*
 Stores `value` for `handle`, rounded and kept on its side of the other handle.

 Rounding can land past the other handle when that one is off the step grid, so the order of the handles is
 enforced after rounding, not before.
*>
fn void RangeSlider.set(&self, RangeSliderHandle handle, double value) @private
{
	double[<2>] bounds = self.editable_bounds(handle);
	value = clamp_value_to_range(self.core.rounded(value), bounds);
	if (handle == LOW)
	{
		self.get_set_low.set(value);
	}
	else
	{
		self.get_set_high.set(value);
	}
}

<*
 The handle a press at `pointer_position_2d` would grab. Rust: the private `nearer_handle`.

 When the handles coincide, the side the pointer is on decides, or a collapsed range could only ever be opened
 in one direction. That side is compared as values, so it holds for vertical rails and for ranges that run
 high-to-low.
*>
fn RangeSliderHandle nearer_handle(SliderGeometry* geom, Pos2 pointer_position_2d, double low, double high) @private
{
	float pointer = geom.pointer_position(pointer_position_2d);
	float to_low = math::abs(pointer - geom.position_from_value(low));
	float to_high = math::abs(pointer - geom.position_from_value(high));
	if (to_low < to_high) return LOW;
	if (to_high < to_low) return HIGH;
	if (geom.value_from_position(pointer) < low) return LOW;
	return HIGH;
}

<* The visuals of one handle: active when grabbed or focused, hovered when a press would grab it. *>
fn WidgetVisuals* RangeSlider.handle_visuals(&self, Ui* ui, Response* response, Response* handle_response, RangeSliderHandle handle,
                                             bool has_dragged, RangeSliderHandle dragged, bool has_hovered, RangeSliderHandle hovered) @private
{
	Widgets* widgets = &ui.style.visuals.widgets;
	if (!ui.is_enabled()) return &widgets.noninteractive;
	if (handle_response.has_focus() || (has_dragged && dragged == handle)) return &widgets.active;
	if ((has_hovered && hovered == handle) || handle_response.highlighted() || response.highlighted()) return &widgets.hovered;
	return &widgets.inactive;
}

<* Just the rail and its handles, no numbers. *>
fn void RangeSlider.range_slider_ui(&self, Ui* ui, Response* response) @private
{
	SliderGeometry geom = self.core.geometry(response.rect, ui);
	double low = self.get_low();
	double high = self.get_high();
	IdTypeMap* data = &ui.ctx.memory().data;

	if (try pointer_position_2d = response.interact_pointer_pos())
	{
		double value = value_at_pointer(ui, &geom, pointer_position_2d, self.core.smart_aim);
		// Decided once per gesture, so dragging one handle into the other does not hand the pointer over.
		RangeSliderGrab* remembered = data.get(response.id, RangeSliderGrab);
		RangeSliderHandle grabbed;
		if (remembered && !response.drag_started())
		{
			grabbed = remembered.handle;
		}
		else
		{
			grabbed = nearer_handle(&geom, pointer_position_2d, low, high);
			data.get_or_default(response.id, RangeSliderGrab).handle = grabbed;
		}
		// Only the grabbed handle is written, so the other keeps what the caller stored.
		self.set(grabbed, value);
		low = self.get_low();
		high = self.get_high();
	}
	if (response.drag_stopped()) data.remove(response.id, RangeSliderGrab);

	// Each handle is its own focus stop, so the keyboard can reach either end of the range.
	Rect low_rect = geom.handle_rect(geom.marker_center(geom.position_from_value(low), &response.rect));
	Rect high_rect = geom.handle_rect(geom.marker_center(geom.position_from_value(high), &response.rect));
	Response low_response = ui.interact(low_rect, response.id.with("low"), SENSE_FOCUSABLE_NONINTERACTIVE);
	Response high_response = ui.interact(high_rect, response.id.with("high"), SENSE_FOCUSABLE_NONINTERACTIVE);

	if (try value = self.stepped_by_keyboard(ui, &geom, &low_response, low)) self.set(LOW, value);
	if (try value = self.stepped_by_keyboard(ui, &geom, &high_response, high)) self.set(HIGH, value);

	// Rounding is applied on the way in, so read back what was actually stored.
	low = self.get_low();
	high = self.get_high();

	foreach (handle : (RangeSliderHandle[]){ LOW, HIGH })
	{
		Response* handle_response = handle == LOW ? &low_response : &high_response;
		double value = handle == LOW ? low : high;
		// A screen reader is told the rail's extent, as for `Slider`, but may step past it when the widget never clamps.
		double[<2>] reported = self.bounds(handle, low, high, self.core.sorted_range());
		double[<2>] editable = self.bounds(handle, low, high, self.core.editable_range());
		declare_accesskit_slider(ui, handle_response.id, value, reported, editable, self.core.has_step, self.core.step);
		handle_response.widget_info_of(widget_info::slider(ui.is_enabled(), value, self.handle_label(ui, handle)));
	}

	// Paint it:
	if (!ui.is_rect_visible(response.rect)) return;
	Rect rail_rect = paint_rail(ui, &geom);
	Pos2 low_center = geom.marker_center(geom.position_from_value(low), &rail_rect);
	Pos2 high_center = geom.marker_center(geom.position_from_value(high), &rail_rect);
	Rangef span = self.core.orientation == HORIZONTAL ? (Rangef){ low_center.x, high_center.x } : (Rangef){ high_center.y, low_center.y };
	// Styling framework (null without a stylesheet): the accent fills the range and colors the handles.
	WidgetVisuals visuals = ui.style.interact(response);
	WidgetLook* look = ui.style_widget(RANGE_SLIDER, response, &visuals);
	paint_fill(ui, rail_rect, span, self.core.orientation, look);

	// The grabbed or focused handle is active; hovering the rail lights up the handle a press there would grab.
	bool has_dragged;
	RangeSliderHandle dragged;
	if (response.is_pointer_button_down_on())
	{
		RangeSliderGrab* g = data.get(response.id, RangeSliderGrab);
		if (g)
		{
			has_dragged = true;
			dragged = g.handle;
		}
	}
	bool has_hovered;
	RangeSliderHandle hovered;
	if (try pos = response.hover_pos())
	{
		if (response.hovered())
		{
			has_hovered = true;
			hovered = nearer_handle(&geom, pos, low, high);
		}
	}
	paint_handle(ui, &geom, low_center, self.handle_visuals(ui, response, &low_response, LOW, has_dragged, dragged, has_hovered, hovered), look);
	paint_handle(ui, &geom, high_center, self.handle_visuals(ui, response, &high_response, HIGH, has_dragged, dragged, has_hovered, hovered), look);
}

<* The value the keyboard or a screen reader asked this handle to take, if either did. *>
fn double? RangeSlider.stepped_by_keyboard(&self, Ui* ui, SliderGeometry* geom, Response* handle, double value) @private
{
	float rail_steps = keyboard_steps(ui, handle, geom);
	// A screen reader naming a value outranks a step, as it does for `Slider`.
	if (try requested = accesskit_set_value_request(ui, handle.id)) return requested;
	if (rail_steps != 0.0f) return self.core.stepped_value(geom, value, rail_steps);
	return NOT_FOUND~;
}

<* The accessible label of `handle`: the slider's text followed by "low" or "high". *>
fn String RangeSlider.handle_label(&self, Ui* ui, RangeSliderHandle handle) @private
{
	String end = handle == LOW ? "low" : "high";
	String text = self.core.text.text();
	return text.len ? ui.ctx.format("%s %s", text, end) : end;
}

<* The editable number for `handle`, bounded so it cannot be typed past the other handle. *>
fn Response RangeSlider.number_ui(&self, Ui* ui, SliderGeometry* probe, RangeSliderHandle handle) @private
{
	double value = handle == LOW ? self.get_low() : self.get_high();
	double[<2>] bounds = self.editable_bounds(handle);
	double edited = value;
	double speed = self.core.drag_value_speed_at(ui, probe, value);
	Response response = self.core.drag_value_ui(ui, &edited, bounds, speed);
	if (edited != value) self.set(handle, edited);
	return response;
}

fn Response RangeSlider.add_contents(&self, Ui* ui) @private
{
	if (self.core.clamping == ALWAYS)
	{
		// As `Slider` does: the caller's values are pulled into range, not just shown so.
		double low = self.get_low();
		double high = self.get_high();
		self.set(LOW, low);
		self.set(HIGH, high);
	}
	double before_low = self.get_low();
	double before_high = self.get_high();
	Vec2 desired_size = self.core.desired_size(ui);
	// The numbers are laid out before the rail exists, so their speed is read off a geometry of the right size.
	SliderGeometry probe = self.core.geometry(rect::from_min_size({ 0, 0 }, desired_size), ui);
	// Each number sits at the end of the rail it belongs to.
	RangeSliderHandle first = self.core.orientation == HORIZONTAL ? RangeSliderHandle.LOW : RangeSliderHandle.HIGH;
	RangeSliderHandle last = self.core.orientation == HORIZONTAL ? RangeSliderHandle.HIGH : RangeSliderHandle.LOW;

	Response[2] value_responses;
	sz n_values;
	if (self.core.drag_value.show) value_responses[n_values++] = self.number_ui(ui, &probe, first);
	Response response = ui.allocate_response(desired_size, SENSE_DRAG);
	self.range_slider_ui(ui, &response);
	if (self.core.drag_value.show) value_responses[n_values++] = self.number_ui(ui, &probe, last);

	if (self.get_low() != before_low || self.get_high() != before_high) response.mark_changed();
	foreach (&value_response : value_responses[:n_values])
	{
		if (value_response.gained_focus() || value_response.has_focus() || value_response.lost_focus())
		{
			// Use the focused DragValue id as the id of the whole widget, so that the focus events work as expected.
			response = value_response.union_(response);
		}
		else
		{
			response = response.union_(*value_response);
		}
	}
	if (!self.core.text.is_empty()) ui.add(&&label::from_rich(self.core.text).wrap(false));
	return response;
}

struct RangeSliderCall @private
{
	RangeSlider* slider;
	Response response;
}

<* Show the range slider, its two numbers and its label. *>
fn Response RangeSlider.ui(&self, Ui* ui) @dynamic
{
	RangeSliderCall call = { self, {} };
	UiFn f = fn (Ui* ui, void* data) {
		RangeSliderCall* c = data;
		c.response = c.slider.add_contents(ui);
	};
	InnerResponse inner = self.core.orientation == HORIZONTAL ? ui.horizontal(f, &call) : ui.vertical(f, &call);
	return call.response.union_(inner.response);
}

module egui::range_slider;
import egui;

<*
 Creates a new horizontal range slider over two numbers of any type. The values are clamped to `min..=max`
 (the range), and `low` is clamped to `high`. Integer types are stepped by 1. Rust: `RangeSlider::new`.
*>
macro RangeSlider new(low, high, min, max)
{
	Numeric l = egui::numeric(low);
	RangeSlider s = { .get_set_low = l, .get_set_high = egui::numeric(high), .core = slider_core::new((double)min, (double)max) };
	return l.is_integer() ? s.integer() : s;
}

<* Creates a range slider over values that cannot be borrowed directly (see `GetSetValue`). Rust: `RangeSlider::from_get_set`. *>
fn RangeSlider from_get_set(double min, double max, GetSetValue get_set_low, void* low_user, GetSetValue get_set_high, void* high_user)
	=> { .get_set_low = egui::numeric_from_get_set(get_set_low, low_user), .get_set_high = egui::numeric_from_get_set(get_set_high, high_user),
	     .core = slider_core::new(min, max) };
