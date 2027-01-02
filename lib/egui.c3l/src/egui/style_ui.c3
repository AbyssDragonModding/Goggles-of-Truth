<*
 Debug editors of the Style (the `ui` methods of egui/src/style/**.rs): show `style.ui(ui)` in a window to tweak
 the look of egui live. They use the port's widgets (DragValue, Slider, checkboxes, color buttons, collapsing
 headers) and cover the same fields as Rust, in a simpler layout (rows instead of grids).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// Row helpers (Rust: the `ui_slider` / `ui_color` helpers and `impl Widget for &mut Margin | Stroke | ...`
// of style/mod.rs and style/widget_impls.rs)

<* A labeled drag value. *>
macro Response style_ui_drag(Ui* ui, ptr, String label, double min, double max, double speed = 0.1) @private
{
	Response r;
	ui.@horizontal(; Ui* row) {
		r = row.add(&&drag_value::new(ptr).range(min, max).speed(speed));
		row.label(label);
	};
	return r;
}

<* A labeled slider. *>
macro Response style_ui_slider(Ui* ui, ptr, String label, double min, double max) @private
	=> ui.add(&&slider::new(ptr, min, max).text(label));

<* A labeled pair of drag values (x, y). *>
fn void style_ui_vec2(Ui* ui, Vec2* v, String label, float min, float max) @private
{
	ui.@horizontal(; Ui* row) {
		row.add(&&drag_value::new(&(*v)[0]).range(min, max).speed(0.1).prefix("x: "));
		row.add(&&drag_value::new(&(*v)[1]).range(min, max).speed(0.1).prefix("y: "));
		row.label(label);
	};
}

<* A labeled color button. *>
fn void style_ui_color(Ui* ui, Color32* color, String label) @private
{
	ui.@horizontal(; Ui* row) {
		row.color_edit_button_srgba(color);
		row.label(label);
	};
}

<* A labeled stroke: width and color. Rust: `impl Widget for &mut Stroke`. *>
fn void style_ui_stroke(Ui* ui, Stroke* stroke, String label) @private
{
	ui.@horizontal(; Ui* row) {
		row.add(&&drag_value::new(&stroke.width).range(0, 5).speed(0.1).prefix("width: "));
		row.color_edit_button_srgba(&stroke.color);
		row.label(label);
	};
}

<* A labeled margin: left, right, top, bottom. Rust: `impl Widget for &mut Margin`. *>
fn void style_ui_margin(Ui* ui, Margin* m, String label) @private
{
	ui.@horizontal(; Ui* row) {
		row.add(&&drag_value::new(&m.left).range(-100, 100).prefix("L: "));
		row.add(&&drag_value::new(&m.right).range(-100, 100).prefix("R: "));
		row.add(&&drag_value::new(&m.top).range(-100, 100).prefix("T: "));
		row.add(&&drag_value::new(&m.bottom).range(-100, 100).prefix("B: "));
		row.label(label);
	};
}

<* A labeled corner radius: nw, ne, sw, se. Rust: `impl Widget for &mut CornerRadius`. *>
fn void style_ui_corner_radius(Ui* ui, CornerRadius* cr, String label) @private
{
	ui.@horizontal(; Ui* row) {
		row.add(&&drag_value::new(&cr.nw).range(0, 255).prefix("nw: "));
		row.add(&&drag_value::new(&cr.ne).range(0, 255).prefix("ne: "));
		row.add(&&drag_value::new(&cr.sw).range(0, 255).prefix("sw: "));
		row.add(&&drag_value::new(&cr.se).range(0, 255).prefix("se: "));
		row.label(label);
	};
}

<* A labeled shadow: offset, blur, spread and color. Rust: `impl Widget for &mut Shadow`. *>
fn void style_ui_shadow(Ui* ui, Shadow* s, String label) @private
{
	ui.@horizontal(; Ui* row) {
		row.add(&&drag_value::new(&s.offset[0]).range(-100, 100).prefix("x: "));
		row.add(&&drag_value::new(&s.offset[1]).range(-100, 100).prefix("y: "));
		row.add(&&drag_value::new(&s.blur).range(0, 100).prefix("blur: "));
		row.add(&&drag_value::new(&s.spread).range(0, 100).prefix("spread: "));
		row.color_edit_button_srgba(&s.color);
		row.label(label);
	};
}

<* An optional color: a checkbox and, when set, a color button. *>
fn void style_ui_opt_color(Ui* ui, bool* has, Color32* color, String label) @private
{
	ui.@horizontal(; Ui* row) {
		row.checkbox(has, "");
		if (*has) row.color_edit_button_srgba(color);
		row.label(label);
	};
}

<* A labeled optional stroke. *>
fn void style_ui_opt_stroke(Ui* ui, bool* has, Stroke* stroke, String label) @private
{
	ui.@horizontal(; Ui* row) {
		row.checkbox(has, "");
		if (*has)
		{
			row.add(&&drag_value::new(&stroke.width).range(0, 5).speed(0.1));
			row.color_edit_button_srgba(&stroke.color);
		}
		row.label(label);
	};
}

<* A collapsing section showing `T.ui` of the value behind `user`. *>
macro void style_ui_section(Ui* ui, String heading, value) @private
{
	var $Type = $Typeof(*value);
	ui.collapsing(heading, fn (Ui* ui, void* user) { (($Type*)user).ui(ui); }, value);
}

// ---------------------------------------------------------------------------
// Style

<* Edit every part of the style. Rust: `Style::ui`. *>
fn void Style.ui(&self, Ui* ui)
{
	ui.@horizontal(; Ui* row) {
		row.checkbox(&self.has_override_text_style, "Override text style:");
		if (self.has_override_text_style)
		{
			foreach (ts : TextStyle::values) row.radio_value(&self.override_text_style, ts, ts.name());
		}
	};
	ui.@horizontal(; Ui* row) {
		row.checkbox(&self.has_override_text_valign, "Override text valign:");
		if (self.has_override_text_valign)
		{
			row.radio_value(&self.override_text_valign, Align.MIN, "Top");
			row.radio_value(&self.override_text_valign, Align.CENTER, "Center");
			row.radio_value(&self.override_text_valign, Align.MAX, "Bottom");
		}
	};
	ui.@horizontal(; Ui* row) {
		row.label("Text style of DragValue:");
		foreach (ts : TextStyle::values) row.radio_value(&self.drag_value_text_style, ts, ts.name());
	};
	ui.@horizontal(; Ui* row) {
		row.checkbox(&self.has_wrap_mode, "Text wrap mode:");
		if (self.has_wrap_mode)
		{
			row.radio_value(&self.wrap_mode, TextWrapMode.EXTEND, "Extend");
			row.radio_value(&self.wrap_mode, TextWrapMode.WRAP, "Wrap");
			row.radio_value(&self.wrap_mode, TextWrapMode.TRUNCATE, "Truncate");
		}
	};
	style_ui_drag(ui, &self.animation_time, "Animation duration (s)", 0, 1, 0.01);
	ui.checkbox(&self.explanation_tooltips, "Explanation tooltips")
		.on_hover_text("Show explanatory text when hovering DragValue:s and other egui widgets");
	ui.checkbox(&self.url_in_tooltip, "Show url when hovering links");
	ui.checkbox(&self.always_scroll_the_only_direction, "Always scroll the only enabled direction");
	ui.collapsing("Text styles", fn (Ui* ui, void* user) => text_styles_ui(ui, (Style*)user), self);
	style_ui_section(ui, "Spacing", &self.spacing);
	style_ui_section(ui, "Interaction", &self.interaction);
	style_ui_section(ui, "Hover highlight", &self.hover_highlight);
	style_ui_section(ui, "Visuals", &self.visuals);
	style_ui_section(ui, "Scroll animation", &self.scroll_animation);
	style_ui_section(ui, "Debug", &self.debug);
	ui.vertical_centered(fn (Ui* ui, void* user) => reset_button_with(ui, (Style*)user, "Reset style", style::default_()), self);
}

<* Edit the size of each text style. Rust: `text_styles_ui` (private). *>
fn void text_styles_ui(Ui* ui, Style* style) @private
{
	foreach (i, ts : TextStyle::values)
	{
		FontId* font = &style.text_styles[i];
		ui.@horizontal(; Ui* row) {
			row.add(&&label::new(rich_text::new(ts.name()).font(*font)));
			row.add(&&drag_value::new(&font.size).range(4, 48).speed(0.1).suffix(" pt"));
		};
	}
}

// ---------------------------------------------------------------------------
// Spacing, Interaction, DelayedHighlight

<* Edit the spacing. Rust: `Spacing::ui`. *>
fn void Spacing.ui(&self, Ui* ui)
{
	style_ui_vec2(ui, &self.item_spacing, "Item spacing", 0, 20);
	style_ui_margin(ui, &self.window_margin, "Window margin");
	style_ui_vec2(ui, &self.button_padding, "Button padding", 0, 20);
	style_ui_margin(ui, &self.menu_margin, "Menu margin");
	style_ui_drag(ui, &self.indent, "Indent", 0, 100);
	style_ui_vec2(ui, &self.interact_size, "Interact size", 4, 60);
	style_ui_drag(ui, &self.slider_width, "Slider width", 0, 1000);
	style_ui_drag(ui, &self.slider_rail_height, "Slider rail height", 0, 50);
	style_ui_drag(ui, &self.combo_width, "ComboBox width", 0, 1000);
	style_ui_drag(ui, &self.combo_height, "ComboBox height", 0, 1000);
	style_ui_drag(ui, &self.text_edit_width, "TextEdit width", 0, 1000);
	style_ui_drag(ui, &self.extra_text_line_spacing, "Extra text line spacing", -20, 20);
	style_ui_drag(ui, &self.icon_width, "Checkbox/radio icon width", 0, 60);
	style_ui_drag(ui, &self.icon_width_inner, "Checkbox/radio icon inner width", 0, 60);
	style_ui_drag(ui, &self.icon_spacing, "Spacing after checkbox/radio icon", 0, 60);
	style_ui_drag(ui, &self.tooltip_width, "Tooltip wrap width", 0, 1000);
	style_ui_drag(ui, &self.menu_width, "Default menu width", 0, 1000);
	style_ui_drag(ui, &self.menu_spacing, "Menu spacing", 0, 10);
	style_ui_vec2(ui, &self.default_area_size, "Default area size", 0, 1000);
	ui.checkbox(&self.indent_ends_with_horizontal_line, "End indented regions with a horizontal separator");
	style_ui_section(ui, "Scroll bars", &self.scroll);
	ui.vertical_centered(fn (Ui* ui, void* user) => reset_button_with(ui, (Spacing*)user, "Reset spacing", spacing::default_()), self);
}

<* Edit the interaction settings. Rust: `Interaction::ui`. *>
fn void Interaction.ui(&self, Ui* ui)
{
	style_ui_drag(ui, &self.interact_radius, "Interact radius", 0, 20);
	style_ui_drag(ui, &self.resize_grab_radius_side, "Resize grab radius side", 0, 20);
	style_ui_drag(ui, &self.resize_grab_radius_corner, "Resize grab radius corner", 0, 20);
	ui.checkbox(&self.show_tooltips_only_when_still, "Only show tooltips if mouse is still");
	style_ui_drag(ui, &self.tooltip_delay, "Tooltip delay (s)", 0, 1, 0.05);
	style_ui_drag(ui, &self.tooltip_grace_time, "Tooltip grace time (s)", 0, 1, 0.05);
	ui.checkbox(&self.selectable_labels, "Selectable text in labels");
	ui.checkbox(&self.multi_widget_text_select, "Select text across multiple labels");
	ui.vertical_centered(fn (Ui* ui, void* user) => reset_button_with(ui, (Interaction*)user, "Reset interaction settings", interaction::default_()), self);
}

<* Edit the hover highlight delay and easing. Rust: `DelayedHighlight::ui`. *>
fn void DelayedHighlight.ui(&self, Ui* ui)
{
	style_ui_drag(ui, &self.delay, "Delay (s)", 0, 2, 0.01);
	ui.@horizontal(; Ui* row) {
		row.label("Easing:");
		foreach (i, e : Easing::values) row.radio_value(&self.easing, e, Easing::names[i]);
	};
}

// ---------------------------------------------------------------------------
// Scroll styles

<* Is the style equal to a preset? *>
fn bool scroll_style_is(ScrollStyle* style, ScrollStyle preset) @private => mem::equals(style, &preset, ScrollStyle::size);

<* Choose a preset and edit the scroll bars. Rust: `ScrollStyle::ui`. *>
fn void ScrollStyle.ui(&self, Ui* ui)
{
	ui.@horizontal(; Ui* row) {
		row.label("Presets:");
		if (row.selectable_label(scroll_style_is(self, scroll_style::solid()), "Solid").clicked()) *self = scroll_style::solid();
		if (row.selectable_label(scroll_style_is(self, scroll_style::thin()), "Thin").clicked()) *self = scroll_style::thin();
		if (row.selectable_label(scroll_style_is(self, scroll_style::floating()), "Floating").clicked()) *self = scroll_style::floating();
	};
	ui.collapsing("Details", fn (Ui* ui, void* user) => ((ScrollStyle*)user).details_ui(ui), self);
}

<* Edit every scroll bar field. Rust: `ScrollStyle::details_ui`. *>
fn void ScrollStyle.details_ui(&self, Ui* ui)
{
	ui.@horizontal(; Ui* row) {
		row.label("Type:");
		row.radio_value(&self.floating, false, "Solid");
		row.radio_value(&self.floating, true, "Floating");
	};
	style_ui_margin(ui, &self.content_margin, "Content margin");
	style_ui_drag(ui, &self.bar_width, "Full bar width", 0, 32);
	if (self.floating) style_ui_drag(ui, &self.floating_width, "Thin bar width", 0, 32);
	style_ui_drag(ui, &self.floating_allocated_width, "Allocated width", 0, 32);
	style_ui_drag(ui, &self.handle_min_length, "Minimum handle length", 0, 32);
	style_ui_drag(ui, &self.bar_outer_margin, "Outer margin", 0, 32);
	style_ui_drag(ui, &self.bar_inner_margin, "Inner margin", 0, 32);
	ui.checkbox(&self.foreground_color, "Use foreground color");
	if (self.floating)
	{
		style_ui_slider(ui, &self.dormant_background_opacity, "Dormant background opacity", 0, 1);
		style_ui_slider(ui, &self.active_background_opacity, "Active background opacity", 0, 1);
		style_ui_slider(ui, &self.interact_background_opacity, "Interacting background opacity", 0, 1);
		style_ui_slider(ui, &self.dormant_handle_opacity, "Dormant handle opacity", 0, 1);
		style_ui_slider(ui, &self.active_handle_opacity, "Active handle opacity", 0, 1);
		style_ui_slider(ui, &self.interact_handle_opacity, "Interacting handle opacity", 0, 1);
	}
	else
	{
		style_ui_drag(ui, &self.floating_width, "Thin bar width", 0, 32);
	}
	style_ui_section(ui, "Fade", &self.fade);
	style_ui_section(ui, "Kinetic scrolling", &self.kinetic);
}

<* Edit the fade at the edges of scroll areas. Rust: `ScrollFadeStyle::ui`. *>
fn void ScrollFadeStyle.ui(&self, Ui* ui)
{
	style_ui_slider(ui, &self.strength, "Strength", 0, 1);
	style_ui_drag(ui, &self.size, "Size", 0, 100);
}

<* Edit kinetic scrolling. Rust: `KineticScrollStyle::ui`. *>
fn void KineticScrollStyle.ui(&self, Ui* ui)
{
	style_ui_drag(ui, &self.decay_time, "Decay time (s)", 0, 10, 0.01);
	style_ui_drag(ui, &self.stop_distance, "Stop distance", 0, 100);
	ui.checkbox(&self.rubber_band, "Rubber band at the edges");
}

<* Edit the scroll animation. Rust: `ScrollAnimation::ui`. *>
fn void ScrollAnimation.ui(&self, Ui* ui)
{
	style_ui_drag(ui, &self.points_per_second, "Points per second", 0, 10000, 1);
	style_ui_drag(ui, &self.duration.min, "Min duration (s)", 0, self.duration.max, 0.01);
	style_ui_drag(ui, &self.duration.max, "Max duration (s)", self.duration.min, 10, 0.01);
}

// ---------------------------------------------------------------------------
// Visuals

<* Edit the visuals. Rust: `Visuals::ui`. *>
fn void Visuals.ui(&self, Ui* ui)
{
	ui.collapsing("Background colors", fn (Ui* ui, void* user) {
		Visuals* v = user;
		ui.checkbox(&v.button_frame, "Frames around buttons");
		style_ui_color(ui, &v.widgets.inactive.weak_bg_fill, "Buttons");
		style_ui_color(ui, &v.window_fill, "Windows");
		style_ui_color(ui, &v.panel_fill, "Panels");
		style_ui_color(ui, &v.faint_bg_color, "Faint accent");
		style_ui_color(ui, &v.extreme_bg_color, "Extreme");
		style_ui_opt_color(ui, &v.has_text_edit_bg_color, &v.text_edit_bg_color_, "TextEdit background");
		style_ui_color(ui, &v.code_bg_color, "Code background");
	}, self);
	ui.collapsing("Text color", fn (Ui* ui, void* user) {
		Visuals* v = user;
		style_ui_color(ui, &v.widgets.noninteractive.fg_stroke.color, "Label");
		style_ui_color(ui, &v.widgets.inactive.fg_stroke.color, "Unhovered button");
		style_ui_color(ui, &v.widgets.hovered.fg_stroke.color, "Hovered button");
		style_ui_color(ui, &v.widgets.active.fg_stroke.color, "Clicked button");
		style_ui_opt_color(ui, &v.has_override_text_color, &v.override_text_color, "Override text color");
		style_ui_slider(ui, &v.weak_text_alpha, "Weak text alpha", 0, 1);
		style_ui_opt_color(ui, &v.has_weak_text_color, &v.weak_text_color_, "Weak text color");
		style_ui_color(ui, &v.warn_fg_color, "Warnings");
		style_ui_color(ui, &v.error_fg_color, "Errors");
		style_ui_color(ui, &v.hyperlink_color, "Hyperlinks");
	}, self);
	ui.collapsing("Text cursor", fn (Ui* ui, void* user) => ((TextCursorStyle*)user).ui(ui), &self.text_cursor);
	style_ui_section(ui, "Code", &self.code);
	style_ui_section(ui, "IME composition", &self.ime_composition);
	ui.collapsing("Window", fn (Ui* ui, void* user) {
		Visuals* v = user;
		style_ui_color(ui, &v.window_fill, "Fill");
		style_ui_stroke(ui, &v.window_stroke, "Outline");
		style_ui_corner_radius(ui, &v.window_corner_radius, "Corner radius");
		style_ui_shadow(ui, &v.window_shadow, "Shadow");
		ui.checkbox(&v.window_highlight_topmost, "Highlight topmost window");
	}, self);
	ui.collapsing("Menus and popups", fn (Ui* ui, void* user) {
		Visuals* v = user;
		style_ui_corner_radius(ui, &v.menu_corner_radius, "Corner radius");
		style_ui_shadow(ui, &v.popup_shadow, "Shadow");
	}, self);
	style_ui_section(ui, "Widgets", &self.widgets);
	style_ui_section(ui, "Selection", &self.selection);
	style_ui_section(ui, "Grid", &self.grid);
	style_ui_section(ui, "Table", &self.table);
	style_ui_section(ui, "Slider handle", &self.handle_shape);
	ui.collapsing("Misc", fn (Ui* ui, void* user) {
		Visuals* v = user;
		style_ui_drag(ui, &v.resize_corner_size, "Resize corner size", 0, 20);
		style_ui_drag(ui, &v.clip_rect_margin, "Clip rect margin", 0, 20);
		ui.checkbox(&v.collapsing_header_frame, "Frame around collapsing headers");
		ui.checkbox(&v.indent_has_left_vline, "Paint a vertical line to the left of indented regions");
		ui.checkbox(&v.striped, "Default stripes on grids and tables");
		ui.checkbox(&v.slider_trailing_fill, "Add trailing color to sliders");
		ui.checkbox(&v.image_loading_spinners, "Image loading spinners");
		style_ui_slider(ui, &v.disabled_alpha, "Disabled element alpha", 0, 1);
		ui.@horizontal(; Ui* row) {
			row.label("Color picker type:");
			v.numeric_color_space.toggle_button_ui(row);
		};
	}, self);
	ui.vertical_centered(fn (Ui* ui, void* user) => reset_button_with(ui, (Visuals*)user, "Reset visuals",
		((Visuals*)user).dark_mode ? visuals::dark() : visuals::light()), self);
}

<* Edit the text cursor. *>
fn void TextCursorStyle.ui(&self, Ui* ui)
{
	style_ui_stroke(ui, &self.stroke, "Stroke");
	ui.checkbox(&self.preview, "Preview text cursor on hover");
	ui.checkbox(&self.blink, "Blink");
	if (self.blink)
	{
		style_ui_drag(ui, &self.on_duration, "On time (s)", 0, 2, 0.01);
		style_ui_drag(ui, &self.off_duration, "Off time (s)", 0, 2, 0.01);
	}
}

<* Edit the looks of each widget state. Rust: `Widgets::ui`. *>
fn void Widgets.ui(&self, Ui* ui)
{
	ui.label("The style of a widget that you cannot interact with.");
	style_ui_section(ui, "Noninteractive", &self.noninteractive);
	ui.label("The style of an interactive widget, such as a button, at rest.");
	style_ui_section(ui, "Interactive but inactive", &self.inactive);
	ui.label("The style of an interactive widget while you hover it, or when it is highlighted.");
	style_ui_section(ui, "Interactive and hovered", &self.hovered);
	ui.label("The style of an interactive widget as you are clicking or dragging it.");
	style_ui_section(ui, "Interactive and active", &self.active);
	ui.label("The style of a button that has an open menu beneath it (e.g. a combo-box).");
	style_ui_section(ui, "Open menu", &self.open);
}

<* Edit the looks of one widget state. Rust: `WidgetVisuals::ui`. *>
fn void WidgetVisuals.ui(&self, Ui* ui)
{
	style_ui_color(ui, &self.weak_bg_fill, "Optional background fill");
	style_ui_color(ui, &self.bg_fill, "Mandatory background fill");
	style_ui_stroke(ui, &self.bg_stroke, "Outline");
	style_ui_corner_radius(ui, &self.corner_radius, "Corner radius");
	style_ui_stroke(ui, &self.fg_stroke, "Foreground stroke (text)");
	style_ui_drag(ui, &self.expansion, "Expansion", -5, 5);
}

<* Edit the selection colors. Rust: `Selection::ui`. *>
fn void Selection.ui(&self, Ui* ui)
{
	style_ui_color(ui, &self.bg_fill, "Background fill");
	style_ui_stroke(ui, &self.stroke, "Stroke");
}

<* Edit the slider handle shape. Rust: `HandleShape::ui`. *>
fn void HandleShape.ui(&self, Ui* ui)
{
	ui.@horizontal(; Ui* row) {
		row.label("Slider handle:");
		row.radio_value(&self.kind, HandleShapeKind.CIRCLE, "Circle");
		if (row.radio(self.kind == RECT, "Rectangle").clicked() && self.kind != RECT) *self = handle_shape::rect(0.5f);
		if (self.kind == RECT) row.add(&&slider::new(&self.aspect_ratio, 0.1, 3.0).text("Aspect ratio"));
	};
}

<* Edit the look of code. Rust: `CodeVisuals::ui`. *>
fn void CodeVisuals.ui(&self, Ui* ui)
{
	style_ui_color(ui, &self.bg_color, "Background");
	style_ui_stroke(ui, &self.stroke, "Outline");
	style_ui_opt_color(ui, &self.has_text_color, &self.text_color, "Text color");
	style_ui_corner_radius(ui, &self.corner_radius, "Corner radius");
	style_ui_margin(ui, &self.margin, "Margin");
}

<* Edit the IME composition underline. Rust: `ImeComposition::ui`. *>
fn void ImeComposition.ui(&self, Ui* ui)
{
	style_ui_stroke(ui, &self.active_underline_stroke, "Active segment underline");
	style_ui_stroke(ui, &self.inactive_underline_stroke, "Inactive segment underline");
	ui.checkbox(&self.legacy_visuals, "Legacy visuals (underline the whole composition)");
}

<* Edit the grid style. Rust: `GridStyle::ui`. *>
fn void GridStyle.ui(&self, Ui* ui)
{
	ui.checkbox(&self.striped, "Striped");
	style_ui_opt_color(ui, &self.has_stripe_fill, &self.stripe_fill, "Stripe fill");
}

<* Edit the table style. Rust: `TableStyle::ui`. *>
fn void TableStyle.ui(&self, Ui* ui)
{
	ui.checkbox(&self.striped, "Striped");
	style_ui_opt_color(ui, &self.has_stripe_fill, &self.stripe_fill, "Stripe fill");
	style_ui_color(ui, &self.header_fill, "Header fill");
	style_ui_opt_color(ui, &self.has_hovered_row_fill, &self.hovered_row_fill, "Hovered row fill");
	style_ui_opt_color(ui, &self.has_selected_row_fill, &self.selected_row_fill, "Selected row fill");
	style_ui_stroke(ui, &self.outer_stroke, "Outer stroke");
	style_ui_corner_radius(ui, &self.corner_radius, "Corner radius");
	style_ui_stroke(ui, &self.header_stroke, "Header stroke");
	style_ui_stroke(ui, &self.row_stroke, "Row stroke");
	style_ui_stroke(ui, &self.column_stroke, "Column stroke");
	style_ui_opt_stroke(ui, &self.has_resize_stroke, &self.resize_stroke, "Resize stroke");
	style_ui_margin(ui, &self.cell_margin, "Cell margin");
}

<* Edit the debug options. Rust: `DebugOptions::ui`. *>
fn void DebugOptions.ui(&self, Ui* ui)
{
	ui.checkbox(&self.debug_on_hover, "Show widget info on hover");
	ui.checkbox(&self.debug_on_hover_with_all_modifiers, "Show widget info on hover with all modifiers held");
	ui.checkbox(&self.hover_shows_next, "Show next widget placement on hover");
	ui.checkbox(&self.show_expand_width, "Show which widgets make their parent wider");
	ui.checkbox(&self.show_expand_height, "Show which widgets make their parent higher");
	ui.checkbox(&self.show_resize, "Debug resize");
	ui.checkbox(&self.show_interactive_widgets, "Show interactive widgets");
	ui.checkbox(&self.show_widget_hits, "Show widgets under mouse pointer");
	ui.checkbox(&self.warn_if_rect_changes_id, "Warn if a rect changes id between frames");
	ui.checkbox(&self.show_unaligned, "Show rectangles not aligned to integer point coordinates");
	ui.checkbox(&self.show_focused_widget, "Highlight the focused widget");
	ui.vertical_centered(fn (Ui* ui, void* user) => reset_button_with(ui, (DebugOptions*)user, "Reset debug options", debug_options::default_()), self);
}

<*
 Edit a font tweak (scale, offsets, baseline). Variable-font axes are not editable (the port's fonts expose none).
 Rust: `egui::style::font_tweak_ui`.
*>
fn Response font_tweak_ui(Ui* ui, FontTweak* tweak)
{
	Response r = style_ui_drag(ui, &tweak.scale, "Scale", 0.1, 3, 0.01);
	r = r.union_(style_ui_drag(ui, &tweak.y_offset_factor, "y offset factor", -1, 1, 0.01));
	r = r.union_(style_ui_drag(ui, &tweak.y_offset, "y offset", -10, 10, 0.1));
	return r;
}
