<*
 DragValue (egui/src/widgets/drag_value.rs): a numeric value that you can change by dragging the number,
 or by clicking it and typing a new value. More compact than a Slider.

   ui.add(&&drag_value::new(&my_f32).speed(0.1));
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::core::string;

<*
 A numeric value that you can change by dragging the number. More compact than a `Slider`. Rust: `egui::DragValue`.

   ui.add(&&drag_value::new(&my_f32).speed(0.1));
*>
struct DragValue (Widget)
{
	Numeric value;  // the number (Rust: `get_set_value`)
	double speed_;  // change per dragged point
	double[<2>] range_;  // the value is clamped to this when dragged or typed
	bool clamp_existing_to_range_;  // also clamp a value that is already outside the range
	ValueFormat format_;  // how the number is written and read back
	bool has_min_size;  // is `min_size_` set; else `Spacing.interact_size`
	Vec2 min_size_;
	bool clip_text_;  // clip the text while editing it
}

<*
 What the user has typed into a `DragValue` that is being edited as text, and the value it belongs to.
 Rust: the private `EditState`.

 Stored in `Memory.data` between frames, because the text can be something that doesn't (yet) parse to a number,
 e.g. "1." or "-".
*>
struct DragValueEditState
{
	<* The text the user is editing. *>
	DString text;  // the text being typed
	<*
	 The value of the `DragValue` the last time we stored `text`.
	 If the value has changed since then it was changed by something other than this widget, and `text` is stale
	 and must not be written back to the value.
	*>
	double value;  // the value the text belongs to
	bool valid;  // has been set this edit
}

<* Free the text buffer (called by Memory when the state is dropped). *>
fn void DragValueEditState.free(&self) => self.text.free();

<* The unrounded value while dragging (Rust stores a bare `f64` in the temp data). *>
struct DragValuePrecise
{
	double value;
}

<*
 The minimum size of the drag value, in both its dragged and its text-edited state. Rust: `DragValue::min_size`.

 Defaults to `Spacing.interact_size`.
*>
fn DragValue DragValue.min_size(self, Vec2 min_size) { self.has_min_size = true; self.min_size_ = min_size; return self; }
<*
 How much the value changes when dragged one point (logical pixel); shift-drag is 10x slower. Rust: `DragValue::speed`.

 Should be finite and greater than zero.
*>
fn DragValue DragValue.speed(self, double speed) { self.speed_ = speed; return self; }
<*
 Sets valid range for dragging the value; dragging and typing are clamped to it. Rust: `DragValue::range`.

 By default all values are clamped to this range, even when not interacted with.
 You can change this behavior by passing `false` to `DragValue.clamp_existing_to_range`.
*>
fn DragValue DragValue.range(self, double min, double max) { self.range_ = { min, max }; return self; }
<*
 If set to `true`, existing values will be clamped to `DragValue.range` (default: true).
 Rust: `DragValue::clamp_existing_to_range`.

 If `false`, only values entered by the user (via dragging or text editing) will be clamped to the range.

 Without calling `range`, values are not clamped at all.
*>
fn DragValue DragValue.clamp_existing_to_range(self, bool clamp_existing_to_range) { self.clamp_existing_to_range_ = clamp_existing_to_range; return self; }
<* Replace how the number is written and read back. Rust: `DragValue::format`. *>
fn DragValue DragValue.format(self, ValueFormat format) { self.format_ = format; return self; }
<*
 Show a prefix before the number, e.g. "x: ". Rust: `DragValue::prefix`.

 Goes in front of any prefix already set, so `.prefix("b").prefix("a")` shows `ab`.
*>
fn DragValue DragValue.prefix(self, String prefix) { self.format_ = self.format_.prefix(prefix); return self; }
<*
 Add a suffix to the number, this can be e.g. a unit (a degree sign or " m"). Rust: `DragValue::suffix`.

 Goes after any suffix already set, so `.suffix("a").suffix("b")` shows `ab`.
*>
fn DragValue DragValue.suffix(self, String suffix) { self.format_ = self.format_.suffix(suffix); return self; }
<*
 Set a minimum number of decimals to display. Rust: `DragValue::min_decimals`.
 Normally you don't need to pick a precision, as the slider will intelligently pick a precision for you.
 Regardless of precision the slider will use "smart aim" to help the user select nice, round values.
*>
fn DragValue DragValue.min_decimals(self, sz min_decimals) { self.format_ = self.format_.min_decimals(min_decimals); return self; }
<*
 Set a maximum number of decimals to display. Values will also be rounded to this number of decimals.
 Rust: `DragValue::max_decimals`.
 Normally you don't need to pick a precision, as the slider will intelligently pick a precision for you.
 Regardless of precision the slider will use "smart aim" to help the user select nice, round values.
*>
fn DragValue DragValue.max_decimals(self, sz max_decimals) { self.format_ = self.format_.max_decimals(max_decimals); return self; }
<*
 Set the maximum number of decimals to display, or null to let the widget pick (from the speed).
 Rust: `DragValue::max_decimals_opt`.

 Values will also be rounded to this number of decimals when it is set.
*>
fn DragValue DragValue.max_decimals_opt(self, sz* max_decimals) { self.format_ = self.format_.max_decimals_opt(max_decimals); return self; }
<*
 Set an exact number of decimals to display. Values will also be rounded to this number of decimals.
 Rust: `DragValue::fixed_decimals`.
 Normally you don't need to pick a precision, as the slider will intelligently pick a precision for you.
 Regardless of precision the slider will use "smart aim" to help the user select nice, round values.
*>
fn DragValue DragValue.fixed_decimals(self, sz num_decimals) { self.format_ = self.format_.fixed_decimals(num_decimals); return self; }
<*
 Set custom formatter defining how numbers are converted into text. Rust: `DragValue::custom_formatter`.

 A custom formatter takes a `double` for the numeric value and the decimal range, i.e. minimum and maximum
 number of decimal places shown.

 The default formatter is `Style.number_formatter`.

 See also `DragValue.custom_parser`.
*>
fn DragValue DragValue.custom_formatter(self, NumFormatter formatter, void* user = null) { self.format_ = self.format_.custom_formatter(formatter, user); return self; }
<*
 Set custom parser defining how the text input is parsed into a number. Rust: `DragValue::custom_parser`.

 A custom parser takes a `String` to parse into a number and returns a `double` if it was successfully parsed,
 or a fault otherwise.

 See also `DragValue.custom_formatter`.
*>
fn DragValue DragValue.custom_parser(self, NumParser parser, void* user = null) { self.format_ = self.format_.custom_parser(parser, user); return self; }
<*
 Display and parse the number as a binary integer. See `ValueFormat.binary`. Rust: `DragValue::binary`.
 @require min_width > 0
*>
fn DragValue DragValue.binary(self, sz min_width, bool twos_complement) { self.format_ = self.format_.binary(min_width, twos_complement); return self; }
<*
 Display and parse the number as an octal integer. See `ValueFormat.octal`. Rust: `DragValue::octal`.
 @require min_width > 0
*>
fn DragValue DragValue.octal(self, sz min_width, bool twos_complement) { self.format_ = self.format_.octal(min_width, twos_complement); return self; }
<*
 Display and parse the number as a hexadecimal integer. See `ValueFormat.hexadecimal`. Rust: `DragValue::hexadecimal`.
 @require min_width > 0
*>
fn DragValue DragValue.hexadecimal(self, sz min_width, bool twos_complement, bool upper) { self.format_ = self.format_.hexadecimal(min_width, twos_complement, upper); return self; }
<*
 Update the value on each key press when text-editing the value. Rust: `DragValue::update_while_editing`.

 Default: `true`. If `false`, the value will only be updated when user presses enter or deselects the value.
*>
fn DragValue DragValue.update_while_editing(self, bool update) { self.format_ = self.format_.update_while_editing(update); return self; }
<*
 Keep the value inside the widget's width when text-editing it. Rust: `DragValue::clip_text`.

 Default: `false`, which lets the widget widen to fit whatever has been typed, carrying the surrounding layout
 with it. When `true` the widget holds its width and the text scrolls inside it, following the cursor.
*>
fn DragValue DragValue.clip_text(self, bool clip_text) { self.clip_text_ = clip_text; return self; }

<*
 The atoms of the drag value: its prefix, a growing placeholder for the number (custom atom `drag_value::ATOM_ID`),
 and its suffix. This includes any images you have on the `DragValue`. Prefix and suffix are text here.
 Rust: `DragValue::atoms`.
*>
fn Atoms DragValue.atoms(&self)
{
	Atoms atoms;
	if (self.format_.prefix_.len) atoms.push_right(atom::from(self.format_.prefix_));
	atoms.push_right(atom::custom(id::new(drag_value::ATOM_ID), {}).atom_grow(true));
	if (self.format_.suffix_.len) atoms.push_right(atom::from(self.format_.suffix_));
	return atoms;
}

<* Select all text in the `DragValue` text edit widget: all of `value_text` in the TextEdit `widget_id`, stored for `response_id`. Rust: `select_all_text`. *>
fn void select_all_text(Ui* ui, Id widget_id, Id response_id, String value_text) @private
{
	TextEditState state = text_edit::load_state(ui.ctx, widget_id) ?? text_edit_state::default_();
	CCursorRange all = ccursor_range::select_all_str(value_text);
	state.cursor.set_char_range(&all);
	state.store(ui.ctx, response_id);
}

<* Show the value as a button you can drag or click, or as a text field while editing it. *>
fn Response DragValue.ui(&self, Ui* ui) @dynamic
{
	ValueFormat* format = &self.format_;
	Context* ctx = ui.ctx;
	InputState* input = ctx.input();
	Memory* memory = ctx.memory();
	double[<2>] range = self.range_;
	Vec2 min_size = self.has_min_size ? self.min_size_ : ui.style.spacing.interact_size;

	bool shift = input.modifiers.shift_only();
	// The widget has the same ID whether it's in edit or button mode.
	Id id = ui.next_auto_id();
	bool is_slow_speed = shift && memory.interaction.dragged_id == id;

	// When a DragValue receives focus, it is immediately rendered in edit mode.
	bool is_kb_editing = false;
	if (ui.is_enabled())
	{
		memory.interested_in_focus(id, ui.layer_id());
		is_kb_editing = memory.has_focus(id);
	}
	if (memory.gained_focus(id)) memory.data.remove(id, DragValueEditState);

	double old_value = self.value.get();
	double value = old_value;
	double aim_rad = (double)aim_radius(input);

	sz auto_decimals = (sz)math::clamp(math::ceil(math::log10(aim_rad / math::abs(self.speed_))), 0.0, 15.0);
	if (is_slow_speed) auto_decimals++;
	sz max_decimals = math::max(format.has_max_decimals ? format.max_decimals_ : auto_decimals + 2, format.min_decimals_);
	auto_decimals = math::clamp(auto_decimals, format.min_decimals_, max_decimals);

	double change = 0.0;
	if (is_kb_editing)
	{
		// Up/down only: left and right move the caret.
		change += (double)consume_unmodified_key(input, ARROW_UP) - (double)consume_unmodified_key(input, ARROW_DOWN);
	}
	change += (double)input.num_accesskit_action_requests(id, INCREMENT) - (double)input.num_accesskit_action_requests(id, DECREMENT);
	foreach (request : input.accesskit_action_requests(id, SET_VALUE))
	{
		if (request.has_data && request.data.kind == NUMERIC_VALUE) value = request.data.numeric_value;
	}

	if (self.clamp_existing_to_range_) value = clamp_value_to_range(value, range);
	if (change != 0.0)
	{
		value += self.speed_ * change;
		value = emath::round_to_decimals(value, (int)auto_decimals);
	}
	if (old_value != value)
	{
		self.value.set(value);
		memory.data.remove(id, DragValueEditState);
	}

	String value_text = format.format_value(ctx.frame_alloc, value, auto_decimals, max_decimals, &ui.style.number_formatter);
	TextStyle text_style = ui.style.drag_value_text_style;

	if (memory.lost_focus(id))
	{
		// Forget the text even when the edit was cancelled.
		DragValueEditState* edit_state = memory.data.get(id, DragValueEditState);
		bool cancelled = input.key_pressed(ESCAPE);
		// Ignore the text if the value was changed by something else while we were editing it.
		if (edit_state && edit_state.valid && !cancelled && edit_state.value == old_value)
		{
			// We were editing the value as text last frame, but lost focus: apply the last text value.
			if (try parsed_value = format.parse(edit_state.text.str_view()))
			{
				// User edits always clamp:
				self.value.set(clamp_value_to_range(parsed_value, range));
			}
		}
		memory.data.remove(id, DragValueEditState);
	}

	Response response;
	if (is_kb_editing)
	{
		// Keep editing the text from last frame, unless the value was changed by something else in the meantime.
		DragValueEditState* edit_state = memory.data.get_or_default(id, DragValueEditState);
		if (!edit_state.text) edit_state.text.init(memory.allocator ?: mem);
		if (!edit_state.valid || edit_state.value != old_value)
		{
			edit_state.text.clear();
			edit_state.text.append(value_text);
		}
		response = text_edit::singleline(&edit_state.text)
			.clip_text(self.clip_text_)
			.align(ui.layout().align2())
			.min_size(min_size)
			.id(id)
			.desired_width(0.0f) // as small as possible, like the button
			.font(text_style)
			.ui(ui);

		// Select all text when the edit gains focus.
		if (memory.gained_focus(id)) select_all_text(ui, id, response.id, edit_state.text.str_view());

		bool update = format.update_while_editing_ ? response.changed() : (response.lost_focus() && !input.key_pressed(ESCAPE));
		if (update)
		{
			if (try parsed_value = format.parse(edit_state.text.str_view()))
			{
				// User edits always clamp:
				self.value.set(clamp_value_to_range(parsed_value, range));
			}
		}
		// The TextEdit reports every keystroke as a change, but the DragValue has only changed if its value did.
		response.changed_ = false;
		// Remember the value the text belongs to.
		edit_state.value = self.value.get();
		edit_state.valid = true;
	}
	else
	{
		String text = ctx.format("%s%s%s", format.prefix_, value_text, format.suffix_);
		CursorIcon cursor_icon = value <= range[0] ? CursorIcon.RESIZE_EAST : (value < range[1] ? CursorIcon.RESIZE_HORIZONTAL : CursorIcon.RESIZE_WEST);
		response = button::new(text).sense(SENSE_CLICK_AND_DRAG).min_size(min_size).style_kind(DRAG_VALUE).ui(ui);
		response = response.on_hover_cursor(cursor_icon);
		if (ui.style.explanation_tooltips)
		{
			response = response.on_hover_text(ctx.format("%s\nDrag to edit or click to enter a value.\nPress 'Shift' while dragging for better control.",
				(float)value)); // Show full precision value on-hover.
		}
		if (input.pointer.any_pressed() || input.pointer.any_released())
		{
			// Reset memory of precisely dragged value.
			memory.data.remove(id, DragValuePrecise);
		}
		if (response.clicked())
		{
			memory.data.remove(id, DragValueEditState);
			memory.request_focus(id);
			select_all_text(ui, id, response.id, value_text);
		}
		else if (response.dragged())
		{
			ctx.set_cursor_icon(cursor_icon);
			Vec2 mdelta = response.drag_delta();
			float delta_points = mdelta.x - mdelta.y; // Increase to the right and up
			double speed = is_slow_speed ? self.speed_ / 10.0 : self.speed_;
			double delta_value = (double)delta_points * speed;
			if (delta_value != 0.0)
			{
				// Since we round the value being dragged, we need to store the full precision value in memory:
				DragValuePrecise* stored = memory.data.get(id, DragValuePrecise);
				double precise_value = (stored ? stored.value : value) + delta_value;
				double aim_delta = aim_rad * speed;
				double rounded_new_value = emath::best_in_range_f64(precise_value - aim_delta, precise_value + aim_delta);
				rounded_new_value = emath::round_to_decimals(rounded_new_value, (int)auto_decimals);
				// Dragging will always clamp the value to the range.
				rounded_new_value = clamp_value_to_range(rounded_new_value, range);
				self.value.set(rounded_new_value);
				memory.data.get_or_default(id, DragValuePrecise).value = precise_value;
			}
		}
	}
	if (self.value.get() != old_value) response.mark_changed();
	response.widget_info_of(widget_info::drag_value(ui.is_enabled(), value));
	if (AccessKitNode* builder = ctx.accesskit_node_builder(response.id))
	{
		// If either end of the range is unbounded, it's better to leave the corresponding AccessKit field set to None,
		// to allow for platform-specific default behavior.
		if (math::is_finite(range[0])) builder.set_min_numeric_value(range[0]);
		if (math::is_finite(range[1])) builder.set_max_numeric_value(range[1]);
		builder.set_numeric_value_step(self.speed_);
		builder.add_action(SET_VALUE);
		if (value < range[1]) builder.add_action(INCREMENT);
		if (value > range[0]) builder.add_action(DECREMENT);
		// The name field is set to the current value by the button, but we don't want it set that way on this widget
		// type. A prefix or suffix is the visible label of the value, so it names the widget (joined with a space).
		builder.clear_label();
		String prefix = format.prefix_.trim();
		String suffix = format.suffix_.trim();
		if (prefix.len || suffix.len) builder.set_label(prefix.len && suffix.len ? ctx.format("%s %s", prefix, suffix) : prefix.len ? prefix : suffix);
		// Always expose the value as a string. This makes the widget more stable to accessibility users as it switches
		// between edit and button modes (see the Rust source for the VoiceOver details). The value is exposed as a
		// string by the text edit widget when in edit mode.
		if (!is_kb_editing) builder.set_value(ctx.format("%s%s%s", format.prefix_, value_text, format.suffix_));
	}
	return response;
}

module egui::drag_value;
import egui;

<* Present on every DragValue, so it can be styled. Rust: `DragValue::CLASS`. *>
const ClassName CLASS = "egui::drag_value";
<* The id of the custom atom standing for the number in `DragValue.atoms`. Rust: `DragValue::ATOM_ID`. *>
const String ATOM_ID = "drag_value";

<*
 Creates a drag value for `ptr`, any numeric pointer.
 Integer types get a step of one (`max_decimals(0)`), a speed of a quarter per point, and their full range.
 Rust: `DragValue::new(&mut value)`.
*>
macro DragValue new(ptr)
{
	Numeric n = egui::numeric(ptr);
	DragValue dv = { .value = n, .speed_ = 1.0, .range_ = { -double::inf, double::inf }, .clamp_existing_to_range_ = true,
	                 .format_ = value_format::default_() };
	if (n.is_integer()) dv = dv.max_decimals(0).range(n.type_min(), n.type_max()).speed(0.25);
	return dv;
}

<*
 Creates a drag value over a value that cannot be borrowed directly (see `GetSetValue`). Rust: `DragValue::from_get_set`.

 `get_set` is called with null to read the value and with a pointer to the new value to write it,
 and returns the value either way.
*>
fn DragValue from_get_set(GetSetValue get_set, void* user = null)
	=> { .value = egui::numeric_from_get_set(get_set, user), .speed_ = 1.0, .range_ = { -double::inf, double::inf },
	     .clamp_existing_to_range_ = true, .format_ = value_format::default_() };
