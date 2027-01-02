<*
 Slider (egui/src/widgets/slider.rs), and `Numeric`, the pointer-to-any-number that Slider, DragValue and
 RangeSlider edit.

 They work with any numeric type through `Numeric`, built by a macro from a pointer:
   ui.add(&&slider::new(&my_float, 0, 100).text("Volume"));
   ui.add(&&drag_value::new(&my_int).speed(0.1));
 or with a getter/setter function (Rust's `from_get_set` closures):
   ui.add(&&slider::from_get_set(0, 1, &get_set_gamma, &app));
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::core::string;

<*
 Reads (`new_value` null) or writes (`*new_value`) a value and returns it (Rust: the `FnMut(Option<f64>) -> f64`
 closure of `Slider::from_get_set` / `DragValue::from_get_set`). `user` is the pointer given with the function.
*>
alias GetSetValue = fn double(double* new_value, void* user);

<* The primitive type behind a `Numeric`. *>
enum NumKind : char
{
	F32, F64, I8, I16, I32, I64, U8, U16, U32, U64,
	GET_SET,  // a `GetSetValue` function; `ptr` is its user pointer
}

<* A pointer to a number of any primitive type, or a getter/setter. Rust: the `emath::Numeric` trait + `GetSetValue`. *>
struct Numeric
{
	NumKind kind;  // type of the number
	void* ptr;  // the number (or the user pointer of `get_set`)
	GetSetValue get_set;  // for GET_SET
}

<* Wrap a pointer to any int/float type. *>
macro Numeric numeric(ptr) @builtin
{
	$switch $Typeof(*ptr):
		$case float: return { F32, ptr, null };
		$case double: return { F64, ptr, null };
		$case ichar: return { I8, ptr, null };
		$case short: return { I16, ptr, null };
		$case int: return { I32, ptr, null };
		$case long: return { I64, ptr, null };
		$case char: return { U8, ptr, null };
		$case ushort: return { U16, ptr, null };
		$case uint: return { U32, ptr, null };
		$case ulong: return { U64, ptr, null };
		$default: $error "Unsupported numeric type";
	$endswitch
}

<* A `Numeric` reading and writing through `get_set`. *>
fn Numeric numeric_from_get_set(GetSetValue get_set, void* user) => { GET_SET, user, get_set };

<* True for integer types. Rust: `Numeric::INTEGRAL`. *>
fn bool Numeric.is_integer(&self) => self.kind != F32 && self.kind != F64 && self.kind != GET_SET;

<* The smallest value of the type (-inf for floats). Rust: `Numeric::MIN`. *>
fn double Numeric.type_min(&self)
{
	switch (self.kind)
	{
		case I8: return -128.0;
		case I16: return -32768.0;
		case I32: return -2147483648.0;
		case I64: return (double)long::min;
		case U8: case U16: case U32: case U64: return 0.0;
		default: return -double::inf;
	}
}

<* The largest value of the type (inf for floats). Rust: `Numeric::MAX`. *>
fn double Numeric.type_max(&self)
{
	switch (self.kind)
	{
		case I8: return 127.0;
		case I16: return 32767.0;
		case I32: return 2147483647.0;
		case I64: return (double)long::max;
		case U8: return 255.0;
		case U16: return 65535.0;
		case U32: return 4294967295.0;
		case U64: return (double)ulong::max;
		default: return double::inf;
	}
}

<* Read the value. Rust: `Numeric::to_f64` (or the getter). *>
fn double Numeric.get(&self)
{
	switch (self.kind)
	{
		case F32: return *(float*)self.ptr;
		case F64: return *(double*)self.ptr;
		case I8: return *(ichar*)self.ptr;
		case I16: return *(short*)self.ptr;
		case I32: return *(int*)self.ptr;
		case I64: return *(long*)self.ptr;
		case U8: return *(char*)self.ptr;
		case U16: return *(ushort*)self.ptr;
		case U32: return *(uint*)self.ptr;
		case U64: return *(ulong*)self.ptr;
		case GET_SET: return self.get_set(null, self.ptr);
	}
}

<*
 Write the value, converted like Rust's `as` cast: integers truncate toward zero and saturate at the type's range
 (NaN becomes 0). Rust: `Numeric::from_f64` (or the setter).
*>
fn void Numeric.set(&self, double v)
{
	if (self.is_integer())
	{
		if (v != v) v = 0.0; // NaN
		v = math::trunc(v);
	}
	switch (self.kind)
	{
		case F32: *(float*)self.ptr = (float)v;
		case F64: *(double*)self.ptr = v;
		case I8: *(ichar*)self.ptr = (ichar)math::clamp(v, -128.0, 127.0);
		case I16: *(short*)self.ptr = (short)math::clamp(v, -32768.0, 32767.0);
		case I32: *(int*)self.ptr = (int)math::clamp(v, -2147483648.0, 2147483647.0);
		case I64: *(long*)self.ptr = v >= 9223372036854775807.0 ? long::max : v <= -9223372036854775808.0 ? long::min : (long)v;
		case U8: *(char*)self.ptr = (char)math::clamp(v, 0.0, 255.0);
		case U16: *(ushort*)self.ptr = (ushort)math::clamp(v, 0.0, 65535.0);
		case U32: *(uint*)self.ptr = (uint)math::clamp(v, 0.0, 4294967295.0);
		case U64: *(ulong*)self.ptr = v >= 18446744073709551615.0 ? ulong::max : (ulong)math::max(v, 0.0);
		case GET_SET: self.get_set(&v, self.ptr);
	}
}

<* Decimals needed to show changes of `speed`. *>
fn int auto_decimals(double speed)
{
	if (speed <= 0) return 3;
	return (int)math::clamp(math::ceil(-math::log10(speed)), 0.0, 15.0);
}

<*
 Clamp `x` to `range` (which may run high-to-low), ordering -0.0 before 0.0 like Rust's `f64::total_cmp`.
 Clamp the given value with careful handling of negative zero, and other corner cases.
 Rust: `pub(crate) drag_value::clamp_value_to_range`.
*>
fn double clamp_value_to_range(double x, double[<2>] range)
{
	double min = range[0];
	double max = range[1];
	if (total_cmp(min, max) > 0)
	{
		double t = min;
		min = max;
		max = t;
	}
	if (total_cmp(x, min) <= 0) return min;
	if (total_cmp(x, max) >= 0) return max;
	return x;
}

<* Total order of doubles (Rust: `f64::total_cmp`): -NaN < -inf < ... < -0.0 < 0.0 < ... < inf < NaN. *>
fn int total_cmp(double a, double b)
{
	long ia = bitcast(a, long);
	long ib = bitcast(b, long);
	ia ^= (long)((ulong)(ia >> 63) >> 1);
	ib ^= (long)((ulong)(ib >> 63) >> 1);
	return ia < ib ? -1 : (ia > ib ? 1 : 0);
}

// ----------------------------------------------------------------------------

<* Specifies the orientation of a Slider. Rust: `egui::SliderOrientation`. *>
enum SliderOrientation : char
{
	HORIZONTAL,
	VERTICAL,
}

<* Specifies how values in a Slider are clamped. Rust: `egui::SliderClamping` (default: `ALWAYS`). *>
enum SliderClamping : char
{
	<* Values are not clamped: keyboard edits and dragging the number always work. The slider part is always clamped though. *>
	NEVER,
	<* Users cannot enter new values that are outside the range. Existing values remain intact though. *>
	EDITS,
	<* Always clamp values, even existing ones. *>
	ALWAYS,
}

<*
 Control a number with a slider. Rust: `egui::Slider`.

 The slider range defines the values you get when pulling the slider to the far edges. By default all values are
 clamped to this range, even when not interacted with. You can change this behavior by passing
 `SliderClamping.NEVER` to `Slider.clamping`. The range can include any numbers, and go from low-to-high or
 from high-to-low. The slider consists of three parts: a slider, a value display (a DragValue), and an optional
 text. The user can click the value display to edit its value. It can be turned off with `.show_value(false)`.

   ui.add(&&slider::new(&my_f32, 0, 100).text("My value"));

 The default size is set by `Spacing.slider_width`.
*>
struct Slider (Widget)
{
	Numeric get_set_value;  // the number
	SliderCore core;  // rail, numbers and label
	bool has_trailing_fill;  // is `trailing_fill_` set; else `Visuals.slider_trailing_fill`
	bool trailing_fill_;
	// C3 extension: the size of the whole widget (rail, value box and text) along the rail; see `Slider.fill_width`.
	bool fill_available;     // take all the space available along the rail
	float total_length;      // > 0: take exactly this much
	float min_rail_length_;  // the rail never gets shorter than this (0: `Spacing.interact_size.x`)
}

<*
 Helper: equivalent to `fixed_decimals(0).smallest_positive(1).step_by(1)`. Rust: `Slider::integer`.

 If you use `slider::new` with an integer type this is called for you, but if you want to have a slider for
 picking integer values in a floating point value, use this.
*>
fn Slider Slider.integer(self) => self.fixed_decimals(0).smallest_positive(1.0).step_by(1.0);

<* Show a text next to the slider, e.g. explaining what the slider controls (a String or a WidgetText). Rust: `Slider::text`. *>
macro Slider Slider.text(self, text)
{
	$if $Typeof(text)::typeid == WidgetText::typeid:
		self.core.text = text;
	$else
		self.core.text = widget_text::from_str(text);
	$endif
	return self;
}

<* Set the color of the text shown next to the slider. Rust: `Slider::text_color`. *>
fn Slider Slider.text_color(self, Color32 text_color) { self.core.text = self.core.text.color(text_color); return self; }
<* Vertical or horizontal slider? The default is horizontal. Rust: `Slider::orientation`. *>
fn Slider Slider.orientation(self, SliderOrientation orientation) { self.core.orientation = orientation; return self; }
<* Make this a vertical slider. Rust: `Slider::vertical`. *>
fn Slider Slider.vertical(self) { self.core.orientation = VERTICAL; return self; }
<* Controls when the values will be clamped to the range. Rust: `Slider::clamping`. *>
fn Slider Slider.clamping(self, SliderClamping clamping) { self.core.clamping = clamping; return self; }
<* Keep the value in range: `ALWAYS` or `NEVER`. Rust: the deprecated `Slider::clamp_to_range`. *>
fn Slider Slider.clamp_to_range(self, bool clamp_to_range) => self.clamping(clamp_to_range ? SliderClamping.ALWAYS : SliderClamping.NEVER);
<* Turn smart aim on/off. Default is ON. There is almost no point in turning this off. Rust: `Slider::smart_aim`. *>
fn Slider Slider.smart_aim(self, bool smart_aim) { self.core.smart_aim = smart_aim; return self; }

<*
 Sets the minimal change of the value. Rust: `Slider::step_by`.

 Value `0.0` effectively disables the feature. If the new value is out of range and clamping is enabled,
 you would not have the ability to change the value.

 Default: `0.0` (disabled).
*>
fn Slider Slider.step_by(self, double step)
{
	self.core.has_step = step != 0.0;
	self.core.step = step;
	return self;
}

<*
 Change the shape of the slider handle. Rust: `Slider::handle_shape`.

 This setting can be enabled globally for all sliders with `Visuals.handle_shape`. Changing it here will
 override the above setting ONLY for this individual slider.
*>
fn Slider Slider.handle_shape(self, HandleShape handle_shape)
{
	self.core.has_handle_shape = true;
	self.core.handle_shape = handle_shape;
	return self;
}

<*
 Display trailing color behind the slider's circle. Default is OFF. Rust: `Slider::trailing_fill`.

 This setting can be enabled globally for all sliders with `Visuals.slider_trailing_fill`. Toggling it here
 will override the above setting ONLY for this individual slider.

 The fill color will be taken from `selection.bg_fill` in your `Visuals`, the same as a `ProgressBar`.
*>
fn Slider Slider.trailing_fill(self, bool trailing_fill)
{
	self.has_trailing_fill = true;
	self.trailing_fill_ = trailing_fill;
	return self;
}

<* Replace how values are spread along the rail. Rust: `Slider::spec`. *>
fn Slider Slider.spec(self, SliderSpec spec) { self.core.spec = spec; return self; }
<*
 Make this a logarithmic slider. Rust: `Slider::logarithmic`.

 This is great for when the slider spans a huge range, e.g. from one to a million. The default is OFF.
*>
fn Slider Slider.logarithmic(self, bool logarithmic) { self.core.spec.logarithmic = logarithmic; return self; }
<*
 For logarithmic sliders that includes zero: what is the smallest positive value you want to be able to select?
 The default is `1` for integer sliders and `1e-6` for real sliders. Rust: `Slider::smallest_positive`.
*>
fn Slider Slider.smallest_positive(self, double smallest_positive) { self.core.spec.smallest_positive = smallest_positive; return self; }
<*
 For logarithmic sliders, the largest positive value we are interested in before the slider switches to
 `INFINITY`, if that is the higher end. Default: INFINITY. Rust: `Slider::largest_finite`.
*>
fn Slider Slider.largest_finite(self, double largest_finite) { self.core.spec.largest_finite = largest_finite; return self; }
<* Replace every setting for the number beside the rail. Rust: `Slider::drag_value`. *>
fn Slider Slider.drag_value(self, DragValueSettings drag_value) { self.core.drag_value = drag_value; return self; }
<* Control whether or not the slider shows the current value. Default: `true`. Rust: `Slider::show_value`. *>
fn Slider Slider.show_value(self, bool show_value) { self.core.drag_value.show = show_value; return self; }

<*
 When dragging the value, how fast does it move? Rust: `Slider::drag_value_speed`.

 Unit: values per point (logical pixel). See also `DragValue.speed`.

 By default this is the same speed as when dragging the slider, but you can change it here to for instance have
 a much finer control by dragging the slider value rather than the slider itself.
*>
fn Slider Slider.drag_value_speed(self, double drag_value_speed)
{
	self.core.drag_value.has_speed = true;
	self.core.drag_value.speed = drag_value_speed;
	return self;
}

<* Replace how the number beside the rail is written and read back. Rust: `Slider::format`. *>
fn Slider Slider.format(self, ValueFormat format) { self.core.drag_value.format = format; return self; }
<*
 Show a prefix before the number, e.g. "x: ". Rust: `Slider::prefix`.

 Goes in front of any prefix already set, so `.prefix("b").prefix("a")` shows `ab`.
*>
fn Slider Slider.prefix(self, String prefix) { self.core.drag_value.format = self.core.drag_value.format.prefix(prefix); return self; }
<*
 Add a suffix to the number, this can be e.g. a unit (a degree sign or " m"). Rust: `Slider::suffix`.

 Goes after any suffix already set, so `.suffix("a").suffix("b")` shows `ab`.
*>
fn Slider Slider.suffix(self, String suffix) { self.core.drag_value.format = self.core.drag_value.format.suffix(suffix); return self; }
<*
 Set a minimum number of decimals to display. Rust: `Slider::min_decimals`.

 Normally you don't need to pick a precision, as the slider will intelligently pick a precision for you.
 Regardless of precision the slider will use "smart aim" to help the user select nice, round values.
*>
fn Slider Slider.min_decimals(self, sz min_decimals) { self.core.drag_value.format = self.core.drag_value.format.min_decimals(min_decimals); return self; }
<*
 Set a maximum number of decimals to display. Rust: `Slider::max_decimals`.

 Values will also be rounded to this number of decimals.
 Normally you don't need to pick a precision, as the slider will intelligently pick a precision for you.
 Regardless of precision the slider will use "smart aim" to help the user select nice, round values.
*>
fn Slider Slider.max_decimals(self, sz max_decimals) { self.core.drag_value.format = self.core.drag_value.format.max_decimals(max_decimals); return self; }
<*
 Set the maximum number of decimals to display, or null to let the widget pick. Rust: `Slider::max_decimals_opt`.

 Values will also be rounded to this number of decimals when it is set.
*>
fn Slider Slider.max_decimals_opt(self, sz* max_decimals) { self.core.drag_value.format = self.core.drag_value.format.max_decimals_opt(max_decimals); return self; }
<*
 Set an exact number of decimals to display. Rust: `Slider::fixed_decimals`.

 Values will also be rounded to this number of decimals.
 Normally you don't need to pick a precision, as the slider will intelligently pick a precision for you.
 Regardless of precision the slider will use "smart aim" to help the user select nice, round values.
*>
fn Slider Slider.fixed_decimals(self, sz num_decimals) { self.core.drag_value.format = self.core.drag_value.format.fixed_decimals(num_decimals); return self; }
<*
 Set custom formatter defining how numbers are converted into text. Rust: `Slider::custom_formatter`.

 A custom formatter takes a `double` for the numeric value and the decimal range, i.e. minimum and maximum
 number of decimal places shown.

 The default formatter is `Style.number_formatter`.

 See also `Slider.custom_parser`.
*>
fn Slider Slider.custom_formatter(self, NumFormatter formatter, void* user = null) { self.core.drag_value.format = self.core.drag_value.format.custom_formatter(formatter, user); return self; }
<*
 Set custom parser defining how the text input is parsed into a number. Rust: `Slider::custom_parser`.

 A custom parser takes a `String` to parse into a number and returns a `double` if it was successfully parsed,
 or a fault otherwise.

 See also `Slider.custom_formatter`.
*>
fn Slider Slider.custom_parser(self, NumParser parser, void* user = null) { self.core.drag_value.format = self.core.drag_value.format.custom_parser(parser, user); return self; }

<*
 Display and parse the number as a binary integer. See `ValueFormat.binary`. Rust: `Slider::binary`.
 @require min_width > 0
*>
fn Slider Slider.binary(self, sz min_width, bool twos_complement) { self.core.drag_value.format = self.core.drag_value.format.binary(min_width, twos_complement); return self; }
<*
 Display and parse the number as an octal integer. See `ValueFormat.octal`. Rust: `Slider::octal`.
 @require min_width > 0
*>
fn Slider Slider.octal(self, sz min_width, bool twos_complement) { self.core.drag_value.format = self.core.drag_value.format.octal(min_width, twos_complement); return self; }
<*
 Display and parse the number as a hexadecimal integer. See `ValueFormat.hexadecimal`. Rust: `Slider::hexadecimal`.
 @require min_width > 0
*>
fn Slider Slider.hexadecimal(self, sz min_width, bool twos_complement, bool upper)
{
	self.core.drag_value.format = self.core.drag_value.format.hexadecimal(min_width, twos_complement, upper);
	return self;
}
<*
 Update the value on each key press when text-editing the value. Rust: `Slider::update_while_editing`.

 Default: `true`. If `false`, the value will only be updated when user presses enter or deselects the value.
*>
fn Slider Slider.update_while_editing(self, bool update) { self.core.drag_value.format = self.core.drag_value.format.update_while_editing(update); return self; }
<* Length of the rail (not in Rust, where it is `Spacing.slider_width`). *>
fn Slider Slider.width(self, float width) { self.core.width = width; return self; }

<*
 C3 extension (not in Rust egui): make the whole widget (the rail, the value box and the text) exactly as long as
 the space available along the rail (`Ui.available_width` for a horizontal slider, `available_height` for a
 vertical one), e.g. to fill a table cell or a `CssGrid` `fr` column.

 The value box and the text are laid out first, at their real size (font, prefix, suffix, decimals), and the rail
 gets what is left, so the widget is never longer than the space it is given, unless that is less than the text
 plus `min_rail_length`. Overrides `width` and `Spacing.slider_width`.
*>
fn Slider Slider.fill_width(self) { self.fill_available = true; self.total_length = 0; return self; }

<*
 C3 extension (not in Rust egui): make the whole widget (the rail, the value box and the text) `width` long along
 the rail; the rail gets what the value box and the text leave. See `fill_width`.
*>
fn Slider Slider.desired_width(self, float width) { self.total_length = width; self.fill_available = false; return self; }

<*
 C3 extension: the shortest the rail may get with `fill_width` / `desired_width` when the space is tight.
 Default: `Spacing.interact_size.x`.
*>
fn Slider Slider.min_rail_length(self, float length) { self.min_rail_length_ = length; return self; }

fn double Slider.get_value(&self) @private => self.core.existing(self.get_set_value.get());
fn void Slider.set_value(&self, double value) @private => self.get_set_value.set(self.core.rounded(value));

<* Just the slider, no text. *>
fn void Slider.slider_ui(&self, Ui* ui, Response* response) @private
{
	SliderGeometry geom = self.core.geometry(response.rect, ui);
	if (try pointer_position_2d = response.interact_pointer_pos())
	{
		self.set_value(value_at_pointer(ui, &geom, pointer_position_2d, self.core.smart_aim));
	}
	float rail_steps = keyboard_steps(ui, response, &geom);
	if (rail_steps != 0.0f)
	{
		double prev_value = self.get_value();
		self.set_value(self.core.stepped_value(&geom, prev_value, rail_steps));
	}
	if (try new_value = accesskit_set_value_request(ui, response.id)) self.set_value(new_value);

	// Paint it:
	if (!ui.is_visible()) return;
	double value = self.get_value();
	Rect rail_rect = paint_rail(ui, &geom);
	Pos2 center = geom.marker_center(geom.position_from_value(value), &rail_rect);
	WidgetVisuals visuals = ui.style.interact(response);
	WidgetLook* look = ui.style_widget(SLIDER, response, &visuals); // styling framework (null without a stylesheet)
	bool trailing_fill = self.has_trailing_fill ? self.trailing_fill_ : ui.style.visuals.slider_trailing_fill;
	// Styling framework: like CSS `accent-color` on a range input, an accent fills the rail up to the handle
	// (unless `trailing_fill` was set on this slider) and colors the handle.
	if (!self.has_trailing_fill && look && look.props.has(ACCENT_COLOR)) trailing_fill = true;
	if (trailing_fill)
	{
		// The fill runs from the start of the rail to the handle.
		Rangef span = self.core.orientation == HORIZONTAL ? (Rangef){ rail_rect.min.x, center.x } : (Rangef){ center.y, rail_rect.max.y };
		paint_fill(ui, rail_rect, span, self.core.orientation, look);
	}
	paint_handle(ui, &geom, center, &visuals, look);
}

fn Response Slider.value_ui(&self, Ui* ui, SliderGeometry* geom) @private
{
	double value = self.get_value();
	double speed = self.core.drag_value_speed_at(ui, geom, value);
	Response response = self.core.drag_value_ui(ui, &value, self.core.editable_range(), speed);
	if (value != self.get_value()) self.set_value(value);
	return response;
}

fn Response Slider.add_contents(&self, Ui* ui) @private
{
	if (self.fill_available || self.total_length > 0) return self.add_contents_filled(ui);
	double old_value = self.get_value();
	if (self.core.clamping == ALWAYS) self.set_value(old_value);

	Response response = ui.allocate_response(self.core.desired_size(ui), SENSE_DRAG);
	self.slider_ui(ui, &response);
	if (self.get_value() != old_value) response.mark_changed();
	response.widget_info_of(widget_info::slider(ui.is_enabled(), self.get_value(), self.core.text.text()));
	declare_accesskit_slider(ui, response.id, self.get_value(), self.core.range, self.core.editable_range(), self.core.has_step, self.core.step);
	Rect slider_rect = response.rect;
	Response slider_response = response;
	Id value_id = ID_NULL;

	if (self.core.drag_value.show)
	{
		SliderGeometry geom = self.core.geometry(response.rect, ui);
		Response value_response = self.value_ui(ui, &geom);
		value_id = value_response.id;
		if (value_response.gained_focus() || value_response.has_focus() || value_response.lost_focus())
		{
			// Use the DragValue id as the id of the whole widget, so that the focus events work as expected.
			response = value_response.union_(response);
		}
		else
		{
			// Use the slider id as the id for the whole widget
			response = response.union_(value_response);
		}
	}
	if (!self.core.text.is_empty())
	{
		Response label_response = ui.add(&&label::from_rich(self.core.text).wrap(false));
		// Rust: the text labels both the slider and its number field (for accessibility).
		slider_response.labelled_by(label_response.id);
		if (!value_id.is_null()) ((Response){ .ctx = ui.ctx, .id = value_id }).labelled_by(label_response.id);
	}
	else if (!value_id.is_null())
	{
		// Rust: the caller names `response` (with `labelled_by` or `on_hover_text`), and the other half of the
		// slider shares that name. `response` is the number field while it has focus, and the slider otherwise.
		if (response.id == value_id)
		{
			slider_response.labelled_by(value_id);
		}
		else
		{
			((Response){ .ctx = ui.ctx, .id = value_id }).labelled_by(slider_response.id);
		}
	}
	// Deviation: the response rect stays the rail (Rust unions the value and the label into it), so that
	// `response.rect` locates the part that is dragged.
	response.rect = slider_rect;
	return response;
}

<*
 `add_contents` for `fill_width` / `desired_width` (C3 extension): the value box and the text are laid out first,
 from the far end of the space (a right-to-left / bottom-up child Ui), then the rail fills the rest from the start.
*>
fn Response Slider.add_contents_filled(&self, Ui* ui) @private
{
	double old_value = self.get_value();
	if (self.core.clamping == ALWAYS) self.set_value(old_value);

	bool horizontal = self.core.orientation == HORIZONTAL;
	Vec2 spacing = ui.style.spacing.item_spacing;
	float gap = horizontal ? spacing.x : spacing.y;
	float total = self.total_length > 0 ? self.total_length : (horizontal ? ui.available_width() : ui.available_height());
	if (!math::is_finite(total)) total = ui.style.spacing.slider_width;   // unbounded (e.g. a scroll axis): egui's default
	float min_rail = self.min_rail_length_ > 0 ? self.min_rail_length_ : ui.style.spacing.interact_size.x;
	Vec2 rail_size = self.core.desired_size(ui);   // the thickness across the rail

	// 1. The value box and the text, from the far end.
	Rect avail = ui.available_rect_before_wrap();
	Rect tail_rect = horizontal
		? rect::from_min_size(avail.min, { total, rail_size.y })
		: rect::from_min_size(avail.min, { rail_size.x, total });
	Ui tail = ui.new_child_at(tail_rect, horizontal ? layout::right_to_left(CENTER) : layout::bottom_up(CENTER), "slider_tail");
	Id value_id = ID_NULL;
	Id label_id = ID_NULL;
	Response value_response;
	if (!self.core.text.is_empty())
	{
		label_id = tail.add(&&label::from_rich(self.core.text).wrap(false)).id;
	}
	if (self.core.drag_value.show)
	{
		// The drag speed depends on the rail length: use the longest the rail can be (it is fixed below).
		float rail_guess = math::max(total - (horizontal ? tail.min_rect().width() : tail.min_rect().height()) - gap
			- (horizontal ? ui.style.spacing.interact_size.x : ui.style.spacing.interact_size.y), min_rail);
		Rect guess = horizontal ? rect::from_min_size(avail.min, { rail_guess, rail_size.y }) : rect::from_min_size(avail.min, { rail_size.x, rail_guess });
		SliderGeometry guess_geom = self.core.geometry(guess, ui);
		value_response = self.value_ui(&tail, &guess_geom);
		value_id = value_response.id;
	}
	Rect tail_used = tail.min_rect();
	float tail_len = horizontal ? tail_used.width() : tail_used.height();
	bool has_tail = !value_id.is_null() || !label_id.is_null();

	// 2. The rail fills the rest.
	float rail_len = math::max(total - tail_len - (has_tail ? gap : 0), min_rail);
	Response response = ui.allocate_response(horizontal ? (Vec2){ rail_len, rail_size.y } : (Vec2){ rail_size.x, rail_len }, SENSE_DRAG);
	self.slider_ui(ui, &response);
	if (self.get_value() != old_value) response.mark_changed();
	response.widget_info_of(widget_info::slider(ui.is_enabled(), self.get_value(), self.core.text.text()));
	declare_accesskit_slider(ui, response.id, self.get_value(), self.core.range, self.core.editable_range(), self.core.has_step, self.core.step);
	if (has_tail) ui.advance_cursor_after_rect(tail_used);   // the tail is already placed; make room for it

	Rect slider_rect = response.rect;
	Response slider_response = response;
	if (!value_id.is_null())
	{
		if (value_response.gained_focus() || value_response.has_focus() || value_response.lost_focus())
		{
			response = value_response.union_(response);
		}
		else
		{
			response = response.union_(value_response);
		}
	}
	if (!label_id.is_null())
	{
		slider_response.labelled_by(label_id);
		if (!value_id.is_null()) ((Response){ .ctx = ui.ctx, .id = value_id }).labelled_by(label_id);
	}
	else if (!value_id.is_null())
	{
		if (response.id == value_id)
		{
			slider_response.labelled_by(value_id);
		}
		else
		{
			((Response){ .ctx = ui.ctx, .id = value_id }).labelled_by(slider_response.id);
		}
	}
	response.rect = slider_rect;
	return response;
}

struct SliderCall @private
{
	Slider* slider;
	Response response;
}

<* Show the slider, value field and label in a horizontal (or vertical) layout. *>
fn Response Slider.ui(&self, Ui* ui) @dynamic
{
	SliderCall call = { self, {} };
	UiFn f = fn (Ui* ui, void* data) {
		SliderCall* c = data;
		c.response = c.slider.add_contents(ui);
	};
	InnerResponse inner = self.core.orientation == HORIZONTAL ? ui.horizontal(f, &call) : ui.vertical(f, &call);
	Rect rail = call.response.rect;
	Response response = call.response.union_(inner.response);
	response.rect = rail;
	return response;
}

module egui::slider;
import egui;

<*
 A slider over `min..=max` for any numeric pointer; integer types are stepped by 1 (`integer()`).
 Creates a new horizontal slider.
 The value given will be clamped to the range, unless you change this behavior with `Slider.clamping`.
 Rust: `Slider::new(&mut value, min..=max)`.
*>
macro Slider new(ptr, min, max)
{
	Numeric n = egui::numeric(ptr);
	Slider s = { .get_set_value = n, .core = slider_core::new((double)min, (double)max) };
	return n.is_integer() ? s.integer() : s;
}

<*
 Creates a slider over a value that cannot be borrowed directly: `get_set` is called with null to read the value and
 with a pointer to the new value to write it, and returns the value either way. Rust: `Slider::from_get_set`.
*>
fn Slider from_get_set(double min, double max, GetSetValue get_set, void* user = null)
	=> { .get_set_value = egui::numeric_from_get_set(get_set, user), .core = slider_core::new(min, max) };
