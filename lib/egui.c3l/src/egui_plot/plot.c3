<*
 The plot widget (egui_plot/src/plot.rs): `Plot` (builder), `PlotUi` (what the build callback gets) and
 `PlotResponse`.

 A simple plotting library for egui. Check out `Plot` for how to get started.

   egui_plot::plot::new("my_plot").height(200).legend(egui_plot::legend::default_())
       .show(ui, fn (PlotUi* plot_ui, void* user) {
           plot_ui.line(egui_plot::line::new("sine", ((MyApp*)user).points));
       }, app);

 Rust's `show` returns the closure's value in `PlotResponse::inner`; here the callback writes its results
 through `user` instead.
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* No pointer over the plot. *>
excuse NO_POINTER_POS;

<* The plot contents callback. Rust: `FnOnce(&mut PlotUi) -> R`. *>
alias PlotFn = fn void(PlotUi* plot_ui, void* user);

<* A bool (both axes) or a `Vec2b`. Rust: `impl Into<Vec2b>`. *>
macro Vec2b to_vec2b(v) @private
{
	$if $Typeof(v) == bool:
		return vec2b::splat(v);
	$else
		return (Vec2b)v;
	$endif
}

<*
 A 2D plot, e.g. a graph of a function. `Plot` supports multiple lines and points. Rust: `Plot`. Build it with `plot::new(id_salt)` and the builder methods,
 then call `show`. Fields that share a builder's name end in `_`.
*>
struct Plot
{
	String id_salt;  // makes the id
	bool has_id;  // is `id_` set (overrides `id_salt`)
	Id id_;
	Vec2b center_axis;  // keep each axis centered on 0
	Vec2b allow_zoom_;
	Vec2b allow_drag_;
	Vec2b allow_axis_zoom_drag_;
	Vec2b allow_scroll_;
	bool allow_double_click_reset_;
	bool allow_boxed_zoom_;
	Vec2b default_auto_bounds;
	PlotBounds min_auto_bounds;
	Vec2 margin_fraction;
	PointerButton pan_pointer_button_;
	PointerButton boxed_zoom_pointer_button_;
	bool has_linked_axes;
	Id linked_axes_id;
	Vec2b linked_axes;
	bool has_linked_cursors;
	Id linked_cursors_id;
	Vec2b linked_cursors;
	Vec2 min_size_;
	bool has_width;
	float width_;
	bool has_height;
	float height_;
	bool has_data_aspect;
	float data_aspect_;
	bool has_view_aspect;
	float view_aspect_;
	bool invert_x_;
	bool invert_y_;
	bool reset_;
	bool show_x_;
	bool show_y_;
	bool show_crosshair_;
	bool has_label_formatter;
	LabelFormatter label_formatter_;
	bool has_coordinates_formatter;
	Corner coordinates_corner;
	CoordinatesFormatter coordinates_formatter_;
	AxisHints[MAX_AXES] x_axes;
	usz x_axes_len;
	AxisHints[MAX_AXES] y_axes;
	usz y_axes_len;
	bool has_legend;
	Legend legend_config;
	bool has_cursor_color;
	Color32 cursor_color_;
	bool show_background_;
	Vec2b show_axes_;
	Vec2b show_grid_;
	Rangef grid_spacing_;
	GridSpacer[2] grid_spacers;
	bool has_grid_color;
	Color32 grid_color_;
	float grid_strength_exponent;
	bool clamp_grid_;
	Sense sense_;
}

<*
 Set an explicit (global) id for the plot, instead of one made from the id salt.

 This is the final widget id, so it must be globally unique. It is the same `Id` that can be used for
 `plot_memory::load`. Rust: `Plot::id`.
*>
fn Plot Plot.id(self, Id id) { self.has_id = true; self.id_ = id; return self; }
<*
 Width / height ratio of the data: data units per screen point are the same on both axes times `data_aspect`.
 For instance, it can be useful to set this to 1.0 when the two axes show the same unit (circles look round).
 By default the plot window's aspect ratio is used. Rust: `Plot::data_aspect`.
*>
fn Plot Plot.data_aspect(self, float data_aspect) { self.has_data_aspect = true; self.data_aspect_ = data_aspect; return self; }
<*
 Width / height ratio of the plot region. By default no fixed aspect ratio is set (and width/height will fill
 the ui it is in). Rust: `Plot::view_aspect`.
*>
fn Plot Plot.view_aspect(self, float view_aspect) { self.has_view_aspect = true; self.view_aspect_ = view_aspect; return self; }
<*
 Set whether to invert the x-axis (i.e. positive values go to the left). By default the x-axis is not inverted
 (i.e. positive values go to the right). Rust: `Plot::invert_x`.
*>
fn Plot Plot.invert_x(self, bool invert) { self.invert_x_ = invert; return self; }
<*
 Set whether to invert the y-axis (i.e. positive values go down). By default the y-axis is not inverted (i.e.
 positive values go up). Rust: `Plot::invert_y`.
*>
fn Plot Plot.invert_y(self, bool invert) { self.invert_y_ = invert; return self; }
<*
 Width of the plot. By default a plot will fill the ui it is in. If you set `view_aspect`, the width can be
 calculated from the height. Rust: `Plot::width`.
*>
fn Plot Plot.width(self, float width) { self.min_size_.x = width; self.has_width = true; self.width_ = width; return self; }
<*
 Height of the plot. By default a plot will fill the ui it is in. If you set `view_aspect`, the height can be
 calculated from the width. Rust: `Plot::height`.
*>
fn Plot Plot.height(self, float height) { self.min_size_.y = height; self.has_height = true; self.height_ = height; return self; }
<* Minimum size of the plot view (default 64x64). Rust: `Plot::min_size`. *>
fn Plot Plot.min_size(self, Vec2 min_size) { self.min_size_ = min_size; return self; }
<* Show the x-value (e.g. when hovering). Default: true. Rust: `Plot::show_x`. *>
fn Plot Plot.show_x(self, bool show_x) { self.show_x_ = show_x; return self; }
<* Show the y-value (e.g. when hovering). Default: true. Rust: `Plot::show_y`. *>
fn Plot Plot.show_y(self, bool show_y) { self.show_y_ = show_y; return self; }
<* Show the crosshair rulers when hovering. Default: true. Rust: `Plot::show_crosshair`. *>
fn Plot Plot.show_crosshair(self, bool show) { self.show_crosshair_ = show; return self; }
<* Always keep the X-axis centered (x = 0). Default: false. Rust: `Plot::center_x_axis`. *>
fn Plot Plot.center_x_axis(self, bool on) { self.center_axis.x = on; return self; }
<* Always keep the Y-axis centered (y = 0). Default: false. Rust: `Plot::center_y_axis`. *>
fn Plot Plot.center_y_axis(self, bool on) { self.center_axis.y = on; return self; }
<*
 Whether to allow zooming in the plot (ctrl + scroll / pinch), per axis (`bool` or `Vec2b`). Default: true.

 Note: allowing zoom in one axis but not the other may lead to unexpected results if used in combination with
 `data_aspect`. Rust: `Plot::allow_zoom`.
*>
macro Plot Plot.allow_zoom(self, on) { self.allow_zoom_ = to_vec2b(on); return self; }
<* Whether to allow scrolling in the plot (to pan), per axis (`bool` or `Vec2b`). Default: true. Rust: `Plot::allow_scroll`. *>
macro Plot Plot.allow_scroll(self, on) { self.allow_scroll_ = to_vec2b(on); return self; }
<* Whether to allow double clicking to reset the view. Default: true. Rust: `Plot::allow_double_click_reset`. *>
fn Plot Plot.allow_double_click_reset(self, bool on) { self.allow_double_click_reset_ = on; return self; }
<*
 Set the side margin as a fraction of the plot size. Only used for auto bounds. For instance, a value of 0.1
 will add 10% space on both sides. Default: 0.05. Rust: `Plot::set_margin_fraction`.
*>
fn Plot Plot.set_margin_fraction(self, Vec2 margin_fraction) { self.margin_fraction = margin_fraction; return self; }
<*
 Whether to allow zooming in the plot by dragging out a box with the secondary mouse button. Default: true.

 The button to use is specified by `boxed_zoom_pointer_button`. Rust: `Plot::allow_boxed_zoom`.
*>
fn Plot Plot.allow_boxed_zoom(self, bool on) { self.allow_boxed_zoom_ = on; return self; }
<* Config the pointer button to use for drag-to-pan. Default: `PRIMARY`. Rust: `Plot::pan_pointer_button`. *>
fn Plot Plot.pan_pointer_button(self, PointerButton button) { self.pan_pointer_button_ = button; return self; }
<* Config the pointer button to use for boxed zooming. Default: `SECONDARY`. Rust: `Plot::boxed_zoom_pointer_button`. *>
fn Plot Plot.boxed_zoom_pointer_button(self, PointerButton button) { self.boxed_zoom_pointer_button_ = button; return self; }
<*
 Whether to allow dragging in the plot to move the bounds, per axis (`bool` or `Vec2b`). Default: true.

 The button to use is specified by `pan_pointer_button`. Rust: `Plot::allow_drag`.
*>
macro Plot Plot.allow_drag(self, on) { self.allow_drag_ = to_vec2b(on); return self; }
<* Whether to allow dragging in the axis areas to zoom the plot, per axis (`bool` or `Vec2b`). Default: true. Rust: `Plot::allow_axis_zoom_drag`. *>
macro Plot Plot.allow_axis_zoom_drag(self, on) { self.allow_axis_zoom_drag_ = to_vec2b(on); return self; }
<*
 Provide a function to customize the on-hover label for the x and y axis. The formatter returns the text, or
 any fault (e.g. `NO_LABEL`) for no label. Rust: `Plot::label_formatter`.
*>
fn Plot Plot.label_formatter(self, LabelFormatterFn formatter, void* user = null)
{
	self.has_label_formatter = true;
	self.label_formatter_ = { formatter, user };
	return self;
}
<* Show the pointer coordinates in a corner. Rust: `Plot::coordinates_formatter`. *>
fn Plot Plot.coordinates_formatter(self, Corner position, CoordinatesFormatter formatter)
{
	self.has_coordinates_formatter = true;
	self.coordinates_corner = position;
	self.coordinates_formatter_ = formatter;
	return self;
}
<*
 Configure how the grid in the background is spaced apart along the X axis. Default is a log-10 grid, i.e.
 every plot unit is divided into 10 other units (`log_grid_spacer(10)`). Rust: `Plot::x_grid_spacer`.

 A custom spacer (`GridSpacerFn`) should return all marks along the visible range of the X axis. `step_size`
 also determines how thick/faint each line is drawn. For example, if x = 80..=230 is visible and you want big
 marks at steps of 100 and small ones at 25, you can return the marks (value, step_size): (100, 100),
 (200, 100), (125, 25), (150, 25), (175, 25) and (225, 25).

 There are helpers for common cases, see `log_grid_spacer` and `uniform_grid_spacer`.
*>
fn Plot Plot.x_grid_spacer(self, GridSpacer spacer) { self.grid_spacers[0] = spacer; return self; }
<*
 Configure how the grid is spaced apart along the Y axis. Default is a log-10 grid, i.e. every plot unit is
 divided into 10 other units. See `x_grid_spacer` for an explanation. Rust: `Plot::y_grid_spacer`.
*>
fn Plot Plot.y_grid_spacer(self, GridSpacer spacer) { self.grid_spacers[1] = spacer; return self; }
<*
 Set when the grid starts showing, in points (default 8..300). When grid lines are closer than the given
 minimum, they are hidden. When they get further apart they fade in, until they reach the given maximum, at
 which point they are fully opaque. Rust: `Plot::grid_spacing`.
*>
fn Plot Plot.grid_spacing(self, Rangef grid_spacing) { self.grid_spacing_ = grid_spacing; return self; }
<* Clamp the grid to only be visible at the range of data where we have values. Default: false. Rust: `Plot::clamp_grid`. *>
fn Plot Plot.clamp_grid(self, bool clamp_grid) { self.clamp_grid_ = clamp_grid; return self; }
<* Set the sense for the plot rect. Default: `egui::SENSE_CLICK_AND_DRAG`. Rust: `Plot::sense`. *>
fn Plot Plot.sense(self, Sense sense) { self.sense_ = sense; return self; }
<*
 Overwrite the starting and reset bounds used for the x axis, and turn off x auto bounds. Rust:
 `Plot::default_x_bounds`.
 @require min < max : "`min` must be less than `max` in `default_x_bounds`"
*>
fn Plot Plot.default_x_bounds(self, double min, double max)
{
	self.default_auto_bounds.x = false;
	self.min_auto_bounds.min_.x = min;
	self.min_auto_bounds.max_.x = max;
	return self;
}
<*
 Overwrite the starting and reset bounds used for the y axis, and turn off y auto bounds. Rust:
 `Plot::default_y_bounds`.
 @require min < max : "`min` must be less than `max` in `default_y_bounds`"
*>
fn Plot Plot.default_y_bounds(self, double min, double max)
{
	self.default_auto_bounds.y = false;
	self.min_auto_bounds.min_.y = min;
	self.min_auto_bounds.max_.y = max;
	return self;
}
<* Expand bounds to include the given x value. For instance, to always show the y axis, call `plot.include_x(0.0)`. Rust: `Plot::include_x`. *>
fn Plot Plot.include_x(self, double x) { self.min_auto_bounds.extend_with_x(x); return self; }
<* Expand bounds to include the given y value. For instance, to always show the x axis, call `plot.include_y(0.0)`. Rust: `Plot::include_y`. *>
fn Plot Plot.include_y(self, double y) { self.min_auto_bounds.extend_with_y(y); return self; }
<* Set whether the bounds should be automatically set based on data by default, per axis (`bool` or `Vec2b`). This is enabled by default. Rust: `Plot::auto_bounds`. *>
macro Plot Plot.auto_bounds(self, auto_bounds) { self.default_auto_bounds = to_vec2b(auto_bounds); return self; }
<* Expand bounds to fit all items across the x axis, including values given by `include_x`. Deprecated: use `auto_bounds`. Rust: `Plot::auto_bounds_x`. *>
fn Plot Plot.auto_bounds_x(self) { self.default_auto_bounds.x = true; return self; }
<* Expand bounds to fit all items across the y axis, including values given by `include_y`. Deprecated: use `auto_bounds`. Rust: `Plot::auto_bounds_y`. *>
fn Plot Plot.auto_bounds_y(self) { self.default_auto_bounds.y = true; return self; }
<* Show a legend including all named items. Rust: `Plot::legend`. *>
fn Plot Plot.legend(self, Legend legend) { self.has_legend = true; self.legend_config = legend; return self; }
<*
 Whether or not to show the background rect. Can be useful to disable if the plot is overlaid over existing
 content. Default: true. Rust: `Plot::show_background`.
*>
fn Plot Plot.show_background(self, bool show) { self.show_background_ = show; return self; }
<* Show axis labels and grid tick values on the side of the plot, per axis (`bool` or `Vec2b`). Default: true. Rust: `Plot::show_axes`. *>
macro Plot Plot.show_axes(self, show) { self.show_axes_ = to_vec2b(show); return self; }
<* Show a grid overlay on the plot, per axis (`bool` or `Vec2b`). Default: true. Rust: `Plot::show_grid`. *>
macro Plot Plot.show_grid(self, show) { self.show_grid_ = to_vec2b(show); return self; }
<*
 Set the base color for grid lines. By default, grid lines derive their color from the text color of the
 visuals. This override lets you control the grid color independently of text styling. The color is still
 modulated by line strength (fading for denser grid lines). Rust: `Plot::grid_color`.
*>
fn Plot Plot.grid_color(self, Color32 color) { self.has_grid_color = true; self.grid_color_ = color; return self; }
<*
 Controls the contrast between dense and sparse grid lines (the exponent of the grid line fading).

 0.0: all visible grid lines have the same opacity (uniform). 0.5: default, moderate fade for denser lines.
 1.0: maximum fade, dense lines are much fainter than sparse ones.

 The zoom-based density logic is always preserved; this only controls how much the opacity varies between grid
 levels. Default: 0.5. Rust: `Plot::grid_fade`.
*>
fn Plot Plot.grid_fade(self, float fade) { self.grid_strength_exponent = fade; return self; }
<*
 Add this plot to an axis link group so that it shares the bounds of the given axes (`bool` or `Vec2b`) with
 the other plots of the group. A plot cannot belong to more than one axis group.

 The link groups are shared by the whole app, so `group_id` must be globally unique, and the very same id must
 be passed to each plot you want linked together. Create one with `egui::id::new`, or derive one from the
 surrounding `Ui` with `Ui.make_persistent_id`. Rust: `Plot::link_axis`.
*>
macro Plot Plot.link_axis(self, Id group_id, link)
{
	self.has_linked_axes = true;
	self.linked_axes_id = group_id;
	self.linked_axes = to_vec2b(link);
	return self;
}
<*
 Add this plot to a cursor link group so that it shares the cursor position of the given axes (`bool` or
 `Vec2b`) with the other plots of the group. A plot cannot belong to more than one cursor group.

 The link groups are shared by the whole app, so `group_id` must be globally unique, and the very same id must
 be passed to each plot you want linked together. Create one with `egui::id::new`, or derive one from the
 surrounding `Ui` with `Ui.make_persistent_id`. Rust: `Plot::link_cursor`.
*>
macro Plot Plot.link_cursor(self, Id group_id, link)
{
	self.has_linked_cursors = true;
	self.linked_cursors_id = group_id;
	self.linked_cursors = to_vec2b(link);
	return self;
}
<*
 Round grid positions to full pixels to avoid aliasing (improves plot appearance but might have an undesired
 effect when shifting the plot bounds). Deprecated: in this port it has no effect. Rust: `Plot::sharp_grid_lines`.
*>
fn Plot Plot.sharp_grid_lines(self, bool enabled) => self;
<* Resets the plot: resets the view and forgets the memory this frame. Rust: `Plot::reset`. *>
fn Plot Plot.reset(self) { self.reset_ = true; return self; }
<* Set the x axis label of the main x-axis. Default: no label. Rust: `Plot::x_axis_label`. *>
fn Plot Plot.x_axis_label(self, String label) { if (self.x_axes_len > 0) self.x_axes[0].label_ = label; return self; }
<* Set the y axis label of the main y-axis. Default: no label. Rust: `Plot::y_axis_label`. *>
fn Plot Plot.y_axis_label(self, String label) { if (self.y_axes_len > 0) self.y_axes[0].label_ = label; return self; }
<* Set the position of the main x-axis. Rust: `Plot::x_axis_position`. *>
fn Plot Plot.x_axis_position(self, VPlacement placement) { if (self.x_axes_len > 0) self.x_axes[0].placement_ = placement.to_placement(); return self; }
<* Set the position of the main y-axis. Rust: `Plot::y_axis_position`. *>
fn Plot Plot.y_axis_position(self, HPlacement placement) { if (self.y_axes_len > 0) self.y_axes[0].placement_ = placement.to_placement(); return self; }
<*
 Specify a custom formatter for ticks on the main x-axis. Rust: `Plot::x_axis_formatter`.

 @param fmt : "Gets the grid mark to format and the currently shown range on this axis."
*>
fn Plot Plot.x_axis_formatter(self, AxisFormatterFn fmt, void* user = null)
{
	if (self.x_axes_len > 0) self.x_axes[0] = self.x_axes[0].formatter(fmt, user);
	return self;
}
<*
 Specify a custom formatter for ticks on the main y-axis. Rust: `Plot::y_axis_formatter`.

 @param fmt : "Gets the grid mark to format and the currently shown range on this axis."
*>
fn Plot Plot.y_axis_formatter(self, AxisFormatterFn fmt, void* user = null)
{
	if (self.y_axes_len > 0) self.y_axes[0] = self.y_axes[0].formatter(fmt, user);
	return self;
}
<*
 Set the minimum width of the main y-axis, in ui points. The width will automatically expand if any tick mark
 text is wider than this. Rust: `Plot::y_axis_min_width`.
*>
fn Plot Plot.y_axis_min_width(self, float min_width) { if (self.y_axes_len > 0) self.y_axes[0].min_thickness_ = min_width; return self; }
<* Set the main y-axis width by number of digits. Deprecated: use `y_axis_min_width`. Rust: `Plot::y_axis_width`. *>
fn Plot Plot.y_axis_width(self, usz digits) => self.y_axis_min_width(12.0f * (float)digits);
<*
 Set a custom configuration for the x axes (replaces them; at most `MAX_AXES`). More than one axis may be
 specified; the first one is considered the main axis. Rust: `Plot::custom_x_axes`.
*>
fn Plot Plot.custom_x_axes(self, AxisHints[] hints)
{
	self.x_axes_len = math::min((usz)hints.len, MAX_AXES);
	for (usz i = 0; i < self.x_axes_len; i++) self.x_axes[i] = hints[i];
	return self;
}
<*
 Set a custom configuration for the left y axes (replaces them; at most `MAX_AXES`). More than one axis may be
 specified; the first one is considered the main axis. Rust: `Plot::custom_y_axes`.
*>
fn Plot Plot.custom_y_axes(self, AxisHints[] hints)
{
	self.y_axes_len = math::min((usz)hints.len, MAX_AXES);
	for (usz i = 0; i < self.y_axes_len; i++) self.y_axes[i] = hints[i];
	return self;
}
<*
 Set a custom cursor (hover ruler) color; by default it is derived from the theme. You may set the color to
 TRANSPARENT to hide the cursors. Rust: `Plot::cursor_color`.
*>
fn Plot Plot.cursor_color(self, Color32 color) { self.has_cursor_color = true; self.cursor_color_ = color; return self; }

// ---------------------------------------------------------------------------
// Showing

<* A drag by one pointer button this frame. *>
struct DragInfo @private
{
	bool started;
	bool dragged;
	bool stopped;
	Vec2 delta;
}

<*
 Drag state of `button` on the plot. egui only tracks primary-button drags, so drags of other buttons are
 tracked here (started by a press over the plot, kept while the button is held).
*>
fn DragInfo drag_by(Response* response, PlotMemory* mem, PointerButton button) @private
{
	if (button == PRIMARY) return { response.drag_started(), response.dragged(), response.drag_stopped(), response.drag_delta() };
	PointerState* p = &response.ctx.input().pointer;
	usz i = button.ordinal;
	DragInfo d;
	if (p.button_pressed(button) && response.contains_pointer())
	{
		mem.button_drag[i] = true;
		d.started = true;
	}
	if (mem.button_drag[i])
	{
		if (p.button_down(button))
		{
			d.dragged = true;
			d.delta = p.delta;
		}
		else
		{
			d.stopped = true;
			mem.button_drag[i] = false;
		}
	}
	return d;
}

<* The size of the whole widget, allocated in `ui`. Rust: `Plot::allocate_widget_complete_rect`. *>
fn Rect Plot.allocate_widget_complete_rect(&self, Ui* ui)
{
	Vec2 min_size = math::max(self.min_size_, (Vec2){ 1.0f, 1.0f });
	float width;
	if (self.has_width)
	{
		width = self.width_;
	}
	else
	{
		width = self.has_height && self.has_view_aspect ? self.height_ * self.view_aspect_ : ui.available_size_before_wrap().x;
	}
	width = math::max(width, min_size.x);
	float height;
	if (self.has_height)
	{
		height = self.height_;
	}
	else
	{
		height = self.has_view_aspect ? width / self.view_aspect_ : ui.available_size_before_wrap().y;
	}
	height = math::max(height, min_size.y);
	return ui.allocate_space({ width, height });
}

<* A fresh memory. *>
fn PlotMemory Plot.new_memory(&self, Rect plot_rect) => {
	.auto_bounds = self.default_auto_bounds,
	.transform_ = plot_transform::new_with_invert_axis(plot_rect, self.min_auto_bounds, self.center_axis,
		{ self.invert_x_, self.invert_y_ }),
};

<* Load the plot memory, or start a new one (always on reset). Rust: `Plot::load_or_init_memory`. *>
fn PlotMemory Plot.load_or_init_memory(&self, Ui* ui, Id plot_id, Rect plot_rect)
{
	if (self.reset_)
	{
		if (self.has_linked_axes)
		{
			ui.ctx.memory().data.get_or_default(egui::ID_NULL, BoundsLinkGroups).remove(self.linked_axes_id);
		}
		return self.new_memory(plot_rect);
	}
	PlotMemory? m = plot_memory::load(ui.ctx, plot_id);
	if (try m) return m;
	return self.new_memory(plot_rect);
}

<* Paint the plot background. Rust: `Plot::paint_background`. *>
fn void Plot.paint_background(&self, Ui* ui, Rect plot_rect)
{
	if (!self.show_background_) return;
	// Styling framework (null without a stylesheet): `plot`'s background, border and corner radii.
	WidgetVisuals wv = {
		.bg_fill = ui.style.visuals.extreme_bg_color, .weak_bg_fill = ui.style.visuals.extreme_bg_color,
		.bg_stroke = ui.style.visuals.widgets.noninteractive.bg_stroke, .corner_radius = corner_radius::same(2),
		.fg_stroke = { 1.0f, ui.style.visuals.text_color() },
	};
	if (WidgetLook* look = ui.style_look(PLOT, ui.id.with("egui_plot::background"), &wv))
	{
		if (!look.props.is_empty())
		{
			Painter p = ui.painter.with_clip_rect(plot_rect);
			if (look.has_box()) p.add(look.to_shape(plot_rect, ui.ctx, ui.frame_mem()));
			return;
		}
	}
	ui.painter.with_clip_rect(plot_rect).add(shape::rect(plot_rect, corner_radius::same(2), ui.style.visuals.extreme_bg_color,
		ui.style.visuals.widgets.noninteractive.bg_stroke, INSIDE));
}

<* The axis areas and the remaining plot rect. Rust: `axis_widgets`. *>
fn Rect Plot.axis_widgets(&self, PlotMemory* mem, Rect complete_rect, AxisWidget[] x_out, usz* x_len, AxisWidget[] y_out, usz* y_len)
{
	*x_len = 0;
	*y_len = 0;
	Rect rect_left = complete_rect;
	if (self.show_axes_.x)
	{
		Rangef initial_x_range = complete_rect.x_range();
		for (usz k = self.x_axes_len; k > 0; k--)
		{
			usz i = k - 1;
			AxisHints* cfg = &self.x_axes[i];
			float height = cfg.min_thickness_;
			if (mem) height = math::max(height, mem.x_axis_thickness[i]);
			Rect r;
			if (cfg.placement_.to_vplacement() == BOTTOM)
			{
				float bottom = rect_left.bottom();
				rect_left.max.y -= height;
				r = rect::from_x_y_ranges(initial_x_range, { rect_left.bottom(), bottom });
			}
			else
			{
				float top = rect_left.top();
				rect_left.min.y += height;
				r = rect::from_x_y_ranges(initial_x_range, { top, rect_left.top() });
			}
			x_out[(*x_len)++] = axis_widget::new(*cfg, r);
		}
	}
	if (self.show_axes_.y)
	{
		Rangef plot_y_range = rect_left.y_range();
		for (usz k = self.y_axes_len; k > 0; k--)
		{
			usz i = k - 1;
			AxisHints* cfg = &self.y_axes[i];
			float width = cfg.min_thickness_;
			if (mem) width = math::max(width, mem.y_axis_thickness[i]);
			Rect r;
			if (cfg.placement_.to_hplacement() == LEFT)
			{
				float left = rect_left.left();
				rect_left.min.x += width;
				r = rect::from_x_y_ranges({ left, rect_left.left() }, plot_y_range);
			}
			else
			{
				float right = rect_left.right();
				rect_left.max.x -= width;
				r = rect::from_x_y_ranges({ rect_left.right(), right }, plot_y_range);
			}
			y_out[(*y_len)++] = axis_widget::new(*cfg, r);
		}
	}
	// Back to the configured order (they were built last to first).
	for (usz i = 0; i < *x_len / 2; i++) @swap(x_out[i], x_out[*x_len - 1 - i]);
	for (usz i = 0; i < *y_len / 2; i++) @swap(y_out[i], y_out[*y_len - 1 - i]);
	Rect plot_rect = rect_left;
	if (plot_rect.width() <= 0.0f || plot_rect.height() <= 0.0f)
	{
		*x_len = 0;
		*y_len = 0;
		plot_rect = complete_rect;
	}
	for (usz i = 0; i < *x_len; i++) x_out[i].rect = rect::from_x_y_ranges(plot_rect.x_range(), x_out[i].rect.y_range());
	return plot_rect;
}

<*
 Drop hidden items, highlight the legend-hovered item and build the legend (if configured and any item has a
 name). Rust: `Plot::prepare_legend`.
 @return? NO_LEGEND_ENTRIES
*>
fn LegendWidget? Plot.prepare_legend(&self, PlotUi* plot_ui, PlotMemory* mem, Rect plot_rect)
{
	LegendWidget? legend = self.has_legend
		? legend_widget_try_new(plot_rect, self.legend_config, plot_ui.items.array_view(), &mem.hidden_items)
		: NO_LEGEND_ENTRIES~;
	// Retain the visible items, the legend-hovered one highlighted, highlighted items last (stable).
	List{PlotItem} kept;
	kept.init(plot_ui.ctx_.frame_allocator());
	foreach (item : plot_ui.items)
	{
		if (mem.hidden_items.contains(item.id())) continue;
		if (mem.hovered_legend_item != item_id::NONE && item.id() == mem.hovered_legend_item) item.highlight();
		if (!item.highlighted()) kept.push(item);
	}
	foreach (item : plot_ui.items)
	{
		if (!mem.hidden_items.contains(item.id()) && item.highlighted()) kept.push(item);
	}
	plot_ui.items = kept;
	return legend;
}

<* Apply links, modifications and auto bounds; set `mem.transform_`. Rust: `Plot::compute_bounds`. *>
fn void Plot.compute_bounds(&self, Ui* ui, PlotMemory* mem, PlotUi* plot_ui, Rect plot_rect)
{
	PlotBounds bounds = plot_ui.last_plot_transform.bounds_;
	if (self.has_linked_axes)
	{
		if (try linked = ui.ctx.memory().data.get_or_default(egui::ID_NULL, BoundsLinkGroups).get(self.linked_axes_id))
		{
			if (self.linked_axes.x)
			{
				bounds.set_x(linked.bounds);
				mem.auto_bounds.x = linked.auto_bounds.x;
			}
			if (self.linked_axes.y)
			{
				bounds.set_y(linked.bounds);
				mem.auto_bounds.y = linked.auto_bounds.y;
			}
		}
	}
	if (self.allow_double_click_reset_ && plot_ui.response_.double_clicked()) mem.auto_bounds = vec2b::TRUE;
	foreach (m : plot_ui.bounds_modifications)
	{
		switch (m.kind)
		{
			case SET_X:
				bounds.min_.x = m.range[0];
				bounds.max_.x = m.range[1];
				mem.auto_bounds.x = false;
			case SET_Y:
				bounds.min_.y = m.range[0];
				bounds.max_.y = m.range[1];
				mem.auto_bounds.y = false;
			case TRANSLATE:
				bounds.translate((double)m.delta.x, (double)m.delta.y);
				mem.auto_bounds = vec2b::FALSE;
			case AUTO_BOUNDS:
				mem.auto_bounds = m.auto_bounds;
			case ZOOM:
				bounds.zoom(m.zoom_factor, m.center);
				mem.auto_bounds = vec2b::FALSE;
		}
	}
	if (mem.auto_bounds.x) bounds.set_x(self.min_auto_bounds);
	if (mem.auto_bounds.y) bounds.set_y(self.min_auto_bounds);
	bool auto_x = mem.auto_bounds.x && (!self.min_auto_bounds.is_valid_x() || self.default_auto_bounds.x);
	bool auto_y = mem.auto_bounds.y && (!self.min_auto_bounds.is_valid_y() || self.default_auto_bounds.y);
	if (auto_x || auto_y)
	{
		foreach (item : plot_ui.items)
		{
			PlotBounds item_bounds = item.bounds();
			if (auto_x) bounds.merge_x(item_bounds);
			if (auto_y) bounds.merge_y(item_bounds);
		}
		if (auto_x) bounds.add_relative_margin_x(self.margin_fraction);
		if (auto_y) bounds.add_relative_margin_y(self.margin_fraction);
	}
	mem.transform_ = plot_transform::new_with_invert_axis(plot_rect, bounds, self.center_axis, { self.invert_x_, self.invert_y_ });
	if (self.has_data_aspect)
	{
		double aspect = (double)self.data_aspect_;
		if (self.has_linked_axes)
		{
			bool change_x = self.linked_axes.y && !self.linked_axes.x;
			mem.transform_.set_aspect_by_changing_axis(aspect, change_x ? Axis.X : Axis.Y);
		}
		else if (self.default_auto_bounds.any_())
		{
			mem.transform_.set_aspect_by_expanding(aspect);
		}
		else
		{
			mem.transform_.set_aspect_by_changing_axis(aspect, Y);
		}
	}
}

<* Pan, zoom, scroll and box zoom; returns the box-zoom shapes. Rust: `Plot::handle_interactions`. *>
fn Shape[] Plot.handle_interactions(&self, Ui* ui, PlotMemory* mem, PlotUi* plot_ui, Rect plot_rect,
                                    Response[] x_axis_responses, Response[] y_axis_responses)
{
	List{Shape} foreground;
	foreground.init(ui.ctx.frame_allocator());
	Response* response = &plot_ui.response_;
	bool enabled = ui.is_enabled();
	Vec2b allow_drag = self.allow_drag_.and(vec2b::splat(enabled));
	Vec2b allow_zoom = self.allow_zoom_.and(vec2b::splat(enabled));
	Vec2b allow_scroll = self.allow_scroll_.and(vec2b::splat(enabled));
	PointerState* pointer = &ui.ctx.input().pointer;

	DragInfo pan = drag_by(response, mem, self.pan_pointer_button_);
	DragInfo boxd = self.boxed_zoom_pointer_button_ == self.pan_pointer_button_ ? pan : drag_by(response, mem, self.boxed_zoom_pointer_button_);

	if (allow_drag.any_() && pan.dragged)
	{
		*response = response.on_hover_cursor(GRABBING);
		Vec2 delta = -pan.delta;
		if (!allow_drag.x) delta.x = 0.0f;
		if (!allow_drag.y) delta.y = 0.0f;
		mem.transform_.translate_bounds((double)delta.x, (double)delta.y);
		mem.auto_bounds = mem.auto_bounds.and(!allow_drag);
	}

	// Drag an axis to zoom it.
	for (int d = 0; d < 2; d++)
	{
		if (!self.allow_axis_zoom_drag_[d] || !pointer.has_press_origin) continue;
		Response[] responses = d == 0 ? x_axis_responses : y_axis_responses;
		foreach (&axis_response : responses)
		{
			if (!axis_response.dragged()) continue;
			Vec2 delta = axis_response.drag_delta();
			float axis_zoom = 1.0f + math::clamp(0.02f * delta[d], -1.0f, 1.0f);
			Vec2 zoom = { 1.0f, 1.0f };
			if (self.has_data_aspect)
			{
				zoom = { axis_zoom, axis_zoom };
			}
			else
			{
				zoom[d] = axis_zoom;
			}
			if (zoom.x != 1.0f || zoom.y != 1.0f)
			{
				Pos2 zoom_center = plot_rect.center();
				zoom_center[d] = pointer.press_origin[d];
				mem.transform_.zoom(zoom, zoom_center);
				mem.auto_bounds = vec2b::FALSE;
			}
			break;
		}
	}

	if (self.allow_boxed_zoom_)
	{
		Pos2? latest = pointer.latest_pos();
		if (boxd.started && @ok(latest))
		{
			mem.has_last_click_pos_for_zoom = true;
			mem.last_click_pos_for_zoom = latest!!;
		}
		if (try box_end_pos = latest && mem.has_last_click_pos_for_zoom)
		{
			Pos2 box_start_pos = mem.last_click_pos_for_zoom;
			if (boxd.dragged)
			{
				*response = response.on_hover_cursor(CROSSHAIR);   // Rust: CursorIcon::ZoomIn
				Rect r = rect::from_two_pos(box_start_pos, box_end_pos);
				foreground.push(shape::rect_stroke(r, corner_radius::ZERO, { 4.0f, color32::DARK_BLUE }, MIDDLE));
				foreground.push(shape::rect_stroke(r, corner_radius::ZERO, { 2.0f, color32::WHITE }, MIDDLE));
			}
			if (boxd.stopped)
			{
				PlotPoint s = mem.transform_.value_from_position(box_start_pos);
				PlotPoint e = mem.transform_.value_from_position(box_end_pos);
				PlotBounds new_bounds = { math::min(s, e), math::max(s, e) };
				if (new_bounds.is_valid())
				{
					mem.transform_.set_bounds(new_bounds);
					mem.auto_bounds = vec2b::FALSE;
				}
				mem.has_last_click_pos_for_zoom = false;
			}
		}
		if (boxd.stopped) mem.has_last_click_pos_for_zoom = false;
	}

	if (try hover_pos = pointer.latest_pos() && response.contains_pointer())
	{
		if (allow_zoom.any_())
		{
			// Rust uses `zoom_delta_2d` without a data aspect; egui here only has the uniform zoom delta.
			float z = ui.ctx.input().zoom_delta();
			Vec2 zoom_factor = { allow_zoom.x ? z : 1.0f, allow_zoom.y ? z : 1.0f };
			if (zoom_factor.x != 1.0f || zoom_factor.y != 1.0f)
			{
				mem.transform_.zoom(zoom_factor, hover_pos);
				mem.auto_bounds = mem.auto_bounds.and(!allow_zoom);
			}
		}
		if (allow_scroll.any_())
		{
			Vec2 scroll_delta = ui.ctx.input().smooth_scroll_delta;
			if (!allow_scroll.x) scroll_delta.x = 0.0f;
			if (!allow_scroll.y) scroll_delta.y = 0.0f;
			if (scroll_delta.x != 0.0f || scroll_delta.y != 0.0f)
			{
				mem.transform_.translate_bounds(-(double)scroll_delta.x, -(double)scroll_delta.y);
				mem.auto_bounds = vec2b::FALSE;
			}
		}
	}
	return foreground.array_view();
}

<* The marks of axis `axis` for the current transform. *>
fn GridMark[] Plot.grid_marks(&self, PlotTransform* transform, int axis)
{
	PlotBounds b = transform.bounds_;
	GridInput input = { { b.min_[axis], b.max_[axis] }, math::abs(transform.dvalue_dpos()[axis]) * (double)self.grid_spacing_.min };
	return self.grid_spacers[axis].call(input);
}

<* Paint the axis widgets and remember their thickness. Rust: `Plot::render_axis_widgets`. *>
fn void Plot.render_axis_widgets(&self, Ui* ui, PlotMemory* mem, AxisWidget[] x_widgets, AxisWidget[] y_widgets)
{
	PlotBounds bounds = mem.transform_.bounds_;
	GridMark[] x_steps = self.grid_marks(&mem.transform_, 0);
	GridMark[] y_steps = self.grid_marks(&mem.transform_, 1);
	foreach (i, &w : x_widgets)
	{
		w.range = bounds.range_x();
		w.has_transform = true;
		w.transform = mem.transform_;
		w.steps = x_steps;
		float thickness;
		w.ui(ui, X, &thickness);
		if (i < (sz)MAX_AXES) mem.x_axis_thickness[i] = thickness;
	}
	foreach (i, &w : y_widgets)
	{
		w.range = bounds.range_y();
		w.has_transform = true;
		w.transform = mem.transform_;
		w.steps = y_steps;
		float thickness;
		w.ui(ui, Y, &thickness);
		if (i < (sz)MAX_AXES) mem.y_axis_thickness[i] = thickness;
	}
}

<* The cursors other plots of the cursor link group drew since this plot's last frame. Rust: `Plot::collect_cursors`. *>
fn Cursor[] Plot.collect_cursors(&self, Ui* ui, Id plot_id)
{
	if (!self.has_linked_cursors) return {};
	CursorLinkGroup* group = ui.ctx.memory().data.get_or_default(egui::ID_NULL, CursorLinkGroups).entry(self.linked_cursors_id);
	for (usz i = 0; i < group.len; i++)
	{
		if (group.frames[i].id == plot_id)
		{
			group.drain(i + 1);
			break;
		}
	}
	List{Cursor} out;
	out.init(tmem);
	for (usz i = 0; i < group.len; i++)
	{
		for (usz j = 0; j < group.frames[i].len; j++) out.push(group.frames[i].cursors[j]);
	}
	return out.array_view();
}

<* Paint cursor lines. Rust: `Plot::draw_cursor`. *>
fn void draw_cursor(Cursor[] cursors, bool always, List{Shape}* shapes, Color32 line_color, Vec2b draw_cursor_xy,
                    PlotTransform* transform) @private
{
	foreach (c : cursors)
	{
		if (c.kind == HORIZONTAL)
		{
			if (draw_cursor_xy.y || always) shapes.push(horizontal_line(transform.position_from_point({ 0.0, c.y }), transform, line_color));
		}
		else
		{
			if (draw_cursor_xy.x || always) shapes.push(vertical_line(transform.position_from_point({ c.x, 0.0 }), transform, line_color));
		}
	}
}

<* A grid line and its strength, for sorting. *>
struct GridLine @private
{
	Shape shape;
	float strength;
}

<* The grid lines of one axis. Rust: `Plot::paint_grid_direction`. *>
fn void Plot.paint_grid_direction(&self, Ui* ui, List{GridLine}* out, Axis axis, PlotItem[] items, PlotTransform* transform)
{
	int iaxis = (int)axis.ordinal;
	int cross = 1 - iaxis;
	PlotBounds bounds = transform.bounds_;
	double value_cross = math::clamp(0.0, bounds.min_[cross], bounds.max_[cross]);
	GridMark[] steps = self.grid_marks(transform, iaxis);
	PlotBounds clamp_range = NOTHING;
	if (self.clamp_grid_)
	{
		foreach (item : items)
		{
			PlotBounds item_bounds = item.bounds();
			clamp_range.merge_x(item_bounds);
			clamp_range.merge_y(item_bounds);
		}
	}
	Color32 base_color = self.has_grid_color ? self.grid_color_ : ui.style.visuals.text_color();
	// Styling framework (null without a stylesheet): `plot_grid`'s color, unless set in code.
	if (!self.has_grid_color)
	{
		if (StyleProps* sp = ui.style_props(PLOT_GRID)) if (sp.has(COLOR)) base_color = sp.color;
	}
	foreach (step : steps)
	{
		double value_main = step.value;
		if (self.clamp_grid_ && !(clamp_range.min_[iaxis] <= value_main && value_main <= clamp_range.max_[iaxis])) continue;
		PlotPoint value = axis == X ? (PlotPoint){ value_main, value_cross } : (PlotPoint){ value_cross, value_main };
		Pos2 pos_in_gui = transform.position_from_point(value);
		float spacing_in_points = (float)math::abs(transform.dpos_dvalue()[iaxis] * step.step_size);
		if (spacing_in_points <= self.grid_spacing_.min) continue;   // too close together
		float line_strength = emath::remap_clamp(spacing_in_points, self.grid_spacing_, { 0.0f, 1.0f });
		Color32 line_color = base_color.gamma_multiply(math::pow(line_strength, self.grid_strength_exponent));
		Pos2 p0 = pos_in_gui;
		Pos2 p1 = pos_in_gui;
		p0[cross] = transform.frame_.min[cross];
		p1[cross] = transform.frame_.max[cross];
		if (self.clamp_grid_)
		{
			if (axis == X)
			{
				p0.y = transform.position_from_point_y(clamp_range.min_.y);
				p1.y = transform.position_from_point_y(clamp_range.max_.y);
			}
			else
			{
				p0.x = transform.position_from_point_x(clamp_range.min_.x);
				p1.x = transform.position_from_point_x(clamp_range.max_.x);
			}
		}
		out.push({ shape::line_segment(p0, p1, { 1.0f, line_color }), line_strength });
	}
}

<* Paint the grid, weaker lines first. Rust: `Plot::paint_grid`. *>
fn void Plot.paint_grid(&self, Ui* ui, List{Shape}* shapes, PlotItem[] items, PlotTransform* transform)
{
	List{GridLine} lines;
	lines.init(tmem);
	if (self.show_grid_.x) self.paint_grid_direction(ui, &lines, X, items, transform);
	if (self.show_grid_.y) self.paint_grid_direction(ui, &lines, Y, items, transform);
	GridLine[] s = lines.array_view();
	for (usz i = 1; i < s.len; i++)
	{
		GridLine g = s[i];
		usz j = i;
		while (j > 0 && s[j - 1].strength > g.strength)
		{
			s[j] = s[j - 1];
			j--;
		}
		s[j] = g;
	}
	foreach (g : s) shapes.push(g.shape);
}

<* Hover the topmost item near the pointer, or show rulers at the pointer. Rust: `Plot::handle_hover`. *>
fn ItemId Plot.handle_hover(&self, Ui* ui, Pos2 pointer, List{Shape}* shapes, PlotUi* plot_ui, PlotTransform* transform,
                            Vec2b show_xy, List{Cursor}* cursors)
{
	if (!show_xy.any_()) return item_id::NONE;
	float interact_radius_sq = ui.style.interaction.interact_radius * ui.style.interaction.interact_radius;
	bool found = false;
	PlotItem topmost;
	ClosestElem topmost_elem;
	foreach (item : plot_ui.items)
	{
		if (!item.allow_hover()) continue;
		ClosestElem? elem = item.find_closest(pointer, transform);
		if (catch elem) continue;
		if (elem.dist_sq <= interact_radius_sq)
		{
			found = true;
			topmost = item;
			topmost_elem = elem;
		}
	}
	PlotConfig plot = { ui, transform, show_xy.x, show_xy.y, self.show_crosshair_ };
	LabelFormatter* lf = self.has_label_formatter ? &self.label_formatter_ : null;
	if (found)
	{
		topmost.on_hover(&plot_ui.response_, topmost_elem, shapes, cursors, &plot, lf);
		return topmost.id();
	}
	rulers_and_tooltip_at_value(&plot_ui.response_, transform.value_from_position(pointer), "", false, 0, &plot, cursors, lf);
	return item_id::NONE;
}

<* Grid, items, hover and cursors. Rust: `Plot::collect_shapes`. *>
fn ItemId Plot.collect_shapes(&self, Ui* ui, PlotUi* plot_ui, Id plot_id, PlotTransform* transform, Vec2b show_xy,
                              List{Shape}* shapes, List{Cursor}* cursors)
{
	Ui child_ui = ui.new_child_at(transform.frame_, layout::top_down(MIN), "plot_items");
	child_ui.set_clip_rect(transform.frame_.intersect(ui.clip_rect()));
	PlotItem[] items = plot_ui.items.array_view();
	self.paint_grid(ui, shapes, items, transform);
	foreach (item : items) item.shapes(&child_ui, transform, shapes);
	ItemId hovered = item_id::NONE;
	Pos2? hover_pos = plot_ui.response_.hover_pos();
	if (try hover_pos) hovered = self.handle_hover(ui, hover_pos, shapes, plot_ui, transform, show_xy, cursors);
	Color32 line_color = self.has_cursor_color ? self.cursor_color_ : rulers_color(ui);
	Vec2b draw_cursor_xy = { self.has_linked_cursors && self.linked_cursors.x, self.has_linked_cursors && self.linked_cursors.y };
	draw_cursor(self.collect_cursors(ui, plot_id), false, shapes, line_color, draw_cursor_xy, transform);
	draw_cursor(cursors.array_view(), true, shapes, line_color, draw_cursor_xy, transform);
	return hovered;
}

<* Show the pointer coordinates in a corner. Rust: `Plot::show_coordinates`. *>
fn void Plot.show_coordinates(&self, Ui* ui, Response* response, PlotTransform* transform, Painter* painter)
{
	if (!self.has_coordinates_formatter) return;
	Pos2? pointer = response.hover_pos();
	if (catch pointer) return;
	FontId font_id = ui.style.text_style_font(MONOSPACE);
	String text = self.coordinates_formatter_.format(transform.value_from_position(pointer), transform.bounds_, ui.ctx.frame_allocator());
	Rect padded_frame = transform.frame_.shrink(4.0f);
	Align2 anchor;
	Pos2 position;
	switch (self.coordinates_corner)
	{
		case LEFT_TOP: anchor = emath::LEFT_TOP; position = padded_frame.left_top();
		case RIGHT_TOP: anchor = emath::RIGHT_TOP; position = padded_frame.right_top();
		case LEFT_BOTTOM: anchor = emath::LEFT_BOTTOM; position = padded_frame.left_bottom();
		case RIGHT_BOTTOM: anchor = emath::RIGHT_BOTTOM; position = padded_frame.right_bottom();
	}
	Color32 text_color = ui.style.visuals.text_color();
	Galley* galley = painter.layout_no_wrap(text, font_id, text_color);
	Rect r = anchor.anchor_size(position, galley.size());
	painter.rect_filled(r.expand(4.0f), ui.style.visuals.window_corner_radius, ui.style.visuals.extreme_bg_color.gamma_multiply(0.75f));
	painter.galley(r.min, galley, text_color);
}

<*
 Interact with and paint the plot; `build_fn` adds the items. Rust: `Plot::show` (the closure's return value,
 Rust's `PlotResponse::inner`, is passed back through `user` instead).
*>
fn PlotResponse Plot.show(&self, Ui* ui, PlotFn build_fn, void* user = null)
{
	Allocator fa = ui.ctx.frame_allocator();
	Id plot_id = self.has_id ? self.id_ : ui.make_persistent_id(self.id_salt);
	Rect complete_rect = self.allocate_widget_complete_rect(ui);

	AxisWidget[MAX_AXES] x_widgets;
	AxisWidget[MAX_AXES] y_widgets;
	usz x_len;
	usz y_len;
	PlotMemory* stored = ui.ctx.memory().data.get(plot_id, PlotMemory);
	PlotMemory stored_copy;
	if (stored) stored_copy = *stored;
	Rect plot_rect = self.axis_widgets(stored ? &stored_copy : null, complete_rect, &x_widgets, &x_len, &y_widgets, &y_len);

	Response response = ui.allocate_rect(plot_rect, self.sense_);
	Response[MAX_AXES] x_responses;
	Response[MAX_AXES] y_responses;
	for (usz i = 0; i < x_len; i++)
	{
		// Distinct ids per axis (consecutive auto ids may coincide in this egui port).
		ui.advance_cursor_after_rect(x_widgets[i].rect);
		x_responses[i] = ui.interact(x_widgets[i].rect, plot_id.with("x_axis").with_int(i), self.allow_axis_zoom_drag_.x ? egui::SENSE_DRAG : egui::SENSE_HOVER);
		if (self.allow_axis_zoom_drag_.x) x_responses[i] = x_responses[i].on_hover_cursor(RESIZE_HORIZONTAL);
	}
	for (usz i = 0; i < y_len; i++)
	{
		ui.advance_cursor_after_rect(y_widgets[i].rect);
		y_responses[i] = ui.interact(y_widgets[i].rect, plot_id.with("y_axis").with_int(i), self.allow_axis_zoom_drag_.y ? egui::SENSE_DRAG : egui::SENSE_HOVER);
		if (self.allow_axis_zoom_drag_.y) y_responses[i] = y_responses[i].on_hover_cursor(RESIZE_VERTICAL);
	}

	PlotMemory mem = self.load_or_init_memory(ui, plot_id, plot_rect);
	PlotUi plot_ui = {
		.ctx_ = ui.ctx,
		.last_plot_transform = mem.transform_,
		.last_auto_bounds = mem.auto_bounds,
		.response_ = response,
	};
	plot_ui.items.init(fa);
	plot_ui.bounds_modifications.init(fa);
	if (build_fn) build_fn(&plot_ui, user);

	self.paint_background(ui, plot_rect);
	LegendWidget? legend = self.prepare_legend(&plot_ui, &mem, plot_rect);
	bool no_legend_hover = mem.hovered_legend_item == item_id::NONE;
	Vec2b show_xy = { no_legend_hover && self.show_x_, no_legend_hover && self.show_y_ };
	self.compute_bounds(ui, &mem, &plot_ui, plot_rect);
	Shape[] foreground = self.handle_interactions(ui, &mem, &plot_ui, plot_rect, x_responses[:x_len], y_responses[:y_len]);
	self.render_axis_widgets(ui, &mem, x_widgets[:x_len], y_widgets[:y_len]);

	double[2] range_x = mem.transform_.bounds_.range_x();
	foreach (item : plot_ui.items) item.initialize(range_x[0], range_x[1]);

	List{Shape} shapes;
	shapes.init(fa);
	List{Cursor} plot_cursors;
	plot_cursors.init(fa);
	ItemId hovered_plot_item = self.collect_shapes(ui, &plot_ui, plot_id, &mem.transform_, show_xy, &shapes, &plot_cursors);
	Painter painter = ui.painter.with_clip_rect(mem.transform_.frame_);
	foreach (s : shapes) painter.add(s);
	foreach (s : foreground) painter.add(s);
	self.show_coordinates(ui, &plot_ui.response_, &mem.transform_, &painter);

	// Rust: show_legend_and_update_memory
	if (try legend)
	{
		legend.ui(ui);
		mem.hidden_items = legend.hidden_items();
		mem.hovered_legend_item = legend.hovered_item();
		if (mem.hovered_legend_item != item_id::NONE && hovered_plot_item == item_id::NONE) hovered_plot_item = mem.hovered_legend_item;
	}

	if (self.has_linked_cursors)
	{
		ui.ctx.memory().data.get_or_default(egui::ID_NULL, CursorLinkGroups).entry(self.linked_cursors_id)
			.push(plot_id, plot_cursors.array_view());
	}
	if (self.has_linked_axes)
	{
		ui.ctx.memory().data.get_or_default(egui::ID_NULL, BoundsLinkGroups)
			.insert(self.linked_axes_id, { mem.transform_.bounds_, mem.auto_bounds });
	}
	Response final_response = show_xy.any_() ? plot_ui.response_.on_hover_cursor(CROSSHAIR) : plot_ui.response_;
	PlotTransform transform = mem.transform_;
	mem.store(ui.ctx, plot_id);
	ui.advance_cursor_after_rect(complete_rect);
	return { final_response, transform, hovered_plot_item };
}

// ---------------------------------------------------------------------------
// PlotResponse

<*
 What `Plot.show` returns. Rust: `PlotResponse<R>` (without `inner`: results of the build callback go
 through its `user` pointer).
*>
struct PlotResponse
{
	<* The response of the plot (area: hover, clicks, drags). *>
	Response response;
	<* The transform between screen coordinates and plot coordinates (as used this frame). *>
	PlotTransform transform;
	<*
	 The id of a currently hovered item if any (`item_id::NONE` if no item was hovered). A plot item can be
	 hovered either by hovering its representation in the plot (line, marker, etc.) or by hovering the item in
	 the legend.
	*>
	ItemId hovered_plot_item;
}

// ---------------------------------------------------------------------------
// PlotUi

<*
 Provides methods to interact with a plot while building it: add items, read and change the bounds. It is the
 single argument of the callback provided to `Plot.show`. See `Plot` for an example of how to use it.
 Rust: `PlotUi`.
*>
struct PlotUi
{
	Context* ctx_;  // the context (read with `ctx()`)
	List{PlotItem} items;  // the items added this frame (frame allocator)
	usz next_auto_color_idx;  // for `auto_color`
	PlotTransform last_plot_transform;  // last frame's transform
	Vec2b last_auto_bounds;  // last frame's auto-bounds state
	Response response_;  // the plot area response (read with `response()`)
	List{BoundsModification} bounds_modifications;  // applied after the callback
}

<* The next automatic item color (golden-ratio hues). Rust: `PlotUi::auto_color`. *>
fn Color32 PlotUi.auto_color(&self)
{
	usz i = self.next_auto_color_idx++;
	float golden_ratio = (math::sqrt(5.0f) - 1.0f) / 2.0f;   // 0.61803398875
	float h = (float)i * golden_ratio;
	h -= math::floor(h);
	return hsva::new(h, 0.85f, 0.5f, 1.0f).to_color32();
}

<* The context. Rust: `PlotUi::ctx`. *>
fn Context* PlotUi.ctx(&self) => self.ctx_;
<*
 The plot bounds as they were in the last frame. If called on the first frame and the bounds were not further
 specified in the plot builder, this returns bounds centered on the origin. The bounds do not change until the
 plot is drawn. Rust: `PlotUi::plot_bounds`.
*>
fn PlotBounds PlotUi.plot_bounds(&self) => self.last_plot_transform.bounds_;
<*
 Set the plot bounds (turns off auto bounds). Can be useful for implementing alternative plot navigation
 methods. Rust: `PlotUi::set_plot_bounds`.
*>
fn void PlotUi.set_plot_bounds(&self, PlotBounds plot_bounds)
{
	double[2] x = plot_bounds.range_x();
	double[2] y = plot_bounds.range_y();
	self.set_plot_bounds_x(x[0], x[1]);
	self.set_plot_bounds_y(y[0], y[1]);
}
<*
 Set the X bounds (turns off x auto bounds). Can be useful for implementing alternative plot navigation
 methods. Rust: `PlotUi::set_plot_bounds_x`.
*>
fn void PlotUi.set_plot_bounds_x(&self, double min, double max) => self.bounds_modifications.push({ .kind = SET_X, .range = { min, max } });
<*
 Set the Y bounds (turns off y auto bounds). Can be useful for implementing alternative plot navigation
 methods. Rust: `PlotUi::set_plot_bounds_y`.
*>
fn void PlotUi.set_plot_bounds_y(&self, double min, double max) => self.bounds_modifications.push({ .kind = SET_Y, .range = { min, max } });
<*
 Move the plot bounds by `delta_pos` plot units (turns off auto bounds). Can be useful for implementing
 alternative plot navigation methods. Rust: `PlotUi::translate_bounds`.
*>
fn void PlotUi.translate_bounds(&self, Vec2 delta_pos) => self.bounds_modifications.push({ .kind = TRANSLATE, .delta = delta_pos });
<*
 Whether the plot axes were in auto-bounds mode in the last frame. If called on the first frame, this is the
 `Plot`'s default auto-bounds mode. Rust: `PlotUi::auto_bounds`.
*>
fn Vec2b PlotUi.auto_bounds(&self) => self.last_auto_bounds;
<* Set the auto-bounds mode for the plot axes (`bool` or `Vec2b`). Rust: `PlotUi::set_auto_bounds`. *>
macro void PlotUi.set_auto_bounds(&self, auto_bounds)
	=> self.bounds_modifications.push({ .kind = AUTO_BOUNDS, .auto_bounds = to_vec2b(auto_bounds) });
<* The plot area response; can be used to check if the plot was hovered or clicked. Rust: `PlotUi::response`. *>
fn Response* PlotUi.response(&self) => &self.response_;
<*
 Scale the plot bounds around a position in plot coordinates (turns off auto bounds). Can be useful for
 implementing alternative plot navigation methods.

 The plot bounds are divided by `zoom_factor`, therefore `zoom_factor < 1.0` zooms out (increases the visible
 range to show more data), and `zoom_factor > 1.0` zooms in (reduces the visible range to show more detail).
 Rust: `PlotUi::zoom_bounds`.
*>
fn void PlotUi.zoom_bounds(&self, Vec2 zoom_factor, PlotPoint center)
	=> self.bounds_modifications.push({ .kind = ZOOM, .zoom_factor = zoom_factor, .center = center });
<*
 Scale the plot bounds around the hovered position, if any. Can be useful for implementing alternative plot
 navigation methods.

 The plot bounds are divided by `zoom_factor`, therefore `zoom_factor < 1.0` zooms out (increases the visible
 range to show more data), and `zoom_factor > 1.0` zooms in (reduces the visible range to show more detail).
 Rust: `PlotUi::zoom_bounds_around_hovered`.
*>
fn void PlotUi.zoom_bounds_around_hovered(&self, Vec2 zoom_factor)
{
	PlotPoint? p = self.pointer_coordinate();
	if (try p) self.zoom_bounds(zoom_factor, p);
}
<*
 The pointer position in plot coordinates, independent of whether the pointer is in the plot area.
 Rust: `PlotUi::pointer_coordinate`.
 @return? NO_POINTER_POS
*>
fn PlotPoint? PlotUi.pointer_coordinate(&self)
{
	PointerState* p = &self.ctx_.input().pointer;
	Pos2? pos = p.latest_pos();
	if (catch pos) return NO_POINTER_POS~;
	return self.plot_from_screen(pos - self.response_.drag_delta());
}
<* The pointer drag delta this frame in plot units. Rust: `PlotUi::pointer_coordinate_drag_delta`. *>
fn Vec2 PlotUi.pointer_coordinate_drag_delta(&self)
{
	return self.response_.drag_delta() / (Vec2)self.last_plot_transform.dpos_dvalue();
}
<* Read the transform between plot coordinates and screen coordinates (as of last frame). Rust: `PlotUi::transform`. *>
fn PlotTransform* PlotUi.transform(&self) => &self.last_plot_transform;
<* Transform the plot coordinates to screen coordinates. Rust: `PlotUi::screen_from_plot`. *>
fn Pos2 PlotUi.screen_from_plot(&self, PlotPoint position) => self.last_plot_transform.position_from_point(position);
<* Transform the screen coordinates to plot coordinates. Rust: `PlotUi::plot_from_screen`. *>
fn PlotPoint PlotUi.plot_from_screen(&self, Pos2 position) => self.last_plot_transform.value_from_position(position);

<*
 Add an arbitrary item (a value or a pointer to one): it is copied into the frame allocator. No automatic color.
 Rust: `PlotUi::add`.
*>
macro void PlotUi.add(&self, item)
{
	$if $Typeof(item)::kind == TypeKind.POINTER:
		self.items.push((PlotItem)frame_copy(self.ctx_, *item));
	$else
		self.items.push((PlotItem)frame_copy(self.ctx_, item));
	$endif
}
<* Add an arbitrary item by reference: it must stay alive until `show` returns. Rust: `PlotUi::add_item`. *>
fn void PlotUi.add_item(&self, PlotItem item) => self.items.push(item);

<* Add a data line (skipped if empty; TRANSPARENT color: automatic). Rust: `PlotUi::line`. *>
fn void PlotUi.line(&self, Line line)
{
	if (line.series.is_empty()) return;
	if (line.stroke_.color.same_as(color32::TRANSPARENT)) line.stroke_.color = self.auto_color();
	self.items.push(frame_copy(self.ctx_, line));
}
<* Add a polygon; it has to be convex (skipped if empty; TRANSPARENT color: automatic). Rust: `PlotUi::polygon`. *>
fn void PlotUi.polygon(&self, Polygon polygon)
{
	if (polygon.series.is_empty()) return;
	if (polygon.stroke_.color.same_as(color32::TRANSPARENT)) polygon.stroke_.color = self.auto_color();
	self.items.push(frame_copy(self.ctx_, polygon));
}
<* Add a text (skipped if empty). Rust: `PlotUi::text`. *>
fn void PlotUi.text(&self, Text text)
{
	if (text.text.len == 0) return;
	self.items.push(frame_copy(self.ctx_, text));
}
<* Add data points (skipped if empty; TRANSPARENT color: automatic). Rust: `PlotUi::points`. *>
fn void PlotUi.points(&self, Points points)
{
	if (points.series.is_empty()) return;
	if (points.color_.same_as(color32::TRANSPARENT)) points.color_ = self.auto_color();
	self.items.push(frame_copy(self.ctx_, points));
}
<* Add arrows (skipped if empty; TRANSPARENT color: automatic). Rust: `PlotUi::arrows`. *>
fn void PlotUi.arrows(&self, Arrows arrows)
{
	if (arrows.origins.is_empty() || arrows.tips.is_empty()) return;
	if (arrows.color_.same_as(color32::TRANSPARENT)) arrows.color_ = self.auto_color();
	self.items.push(frame_copy(self.ctx_, arrows));
}
<* Add an image. Rust: `PlotUi::image`. *>
fn void PlotUi.image(&self, PlotImage image) => self.items.push(frame_copy(self.ctx_, image));
<*
 Add a horizontal line (TRANSPARENT color: automatic). Can be useful e.g. to show min/max bounds or similar.
 Always fills the full width of the plot. Rust: `PlotUi::hline`.
*>
fn void PlotUi.hline(&self, HLine hline)
{
	if (hline.stroke_.color.same_as(color32::TRANSPARENT)) hline.stroke_.color = self.auto_color();
	self.items.push(frame_copy(self.ctx_, hline));
}
<*
 Add a vertical line (TRANSPARENT color: automatic). Can be useful e.g. to show min/max bounds or similar.
 Always fills the full height of the plot. Rust: `PlotUi::vline`.
*>
fn void PlotUi.vline(&self, VLine vline)
{
	if (vline.stroke_.color.same_as(color32::TRANSPARENT)) vline.stroke_.color = self.auto_color();
	self.items.push(frame_copy(self.ctx_, vline));
}
<*
 Add an axis-aligned span. Spans fill the space between two values on one axis. If both the fill and border
 colors are transparent, a color is auto-assigned (no border color: the fill's). Rust: `PlotUi::span`.
*>
fn void PlotUi.span(&self, Span span)
{
	bool fill_is_transparent = span.fill_color().same_as(color32::TRANSPARENT);
	bool border_is_transparent = span.border_color_value().same_as(color32::TRANSPARENT);
	if (fill_is_transparent && border_is_transparent)
	{
		Color32 c = self.auto_color();
		span = span.fill(c.gamma_multiply(0.15f)).border_color(c);
	}
	else if (border_is_transparent)
	{
		span = span.border_color(span.fill_color());
	}
	self.items.push(frame_copy(self.ctx_, span));
}
<* Add a box plot diagram (skipped if empty; no color: automatic). Rust: `PlotUi::box_plot`. *>
fn void PlotUi.box_plot(&self, BoxPlot box_plot)
{
	if (box_plot.boxes.len == 0) return;
	if (box_plot.default_color.same_as(color32::TRANSPARENT)) box_plot = box_plot.color(self.auto_color());
	self.items.push(frame_copy(self.ctx_, box_plot));
}
<* Add a bar chart (skipped if empty; no color: automatic). Rust: `PlotUi::bar_chart`. *>
fn void PlotUi.bar_chart(&self, BarChart chart)
{
	if (chart.bars.len == 0) return;
	if (chart.default_color.same_as(color32::TRANSPARENT)) chart = chart.color(self.auto_color());
	self.items.push(frame_copy(self.ctx_, chart));
}
<* Add a heatmap (skipped if empty). Rust: `PlotUi::heatmap`. *>
fn void PlotUi.heatmap(&self, Heatmap heatmap)
{
	if (heatmap.values.len == 0) return;
	self.items.push(frame_copy(self.ctx_, heatmap));
}

<* Constructors of `Plot` (Rust: `Plot::...`). *>
module egui_plot::plot;
import egui_plot, egui, emath;

<*
 A plot whose id is made from `id_salt` (must be unique within its parent Ui), with Rust's defaults:
 everything allowed, auto bounds, 5% margin, one x and one y axis, log-10 grid. Rust: `Plot::new`.
*>
fn Plot new(String id_salt)
{
	Plot p = {
		.id_salt = id_salt,
		.allow_zoom_ = vec2b::TRUE,
		.allow_drag_ = vec2b::TRUE,
		.allow_axis_zoom_drag_ = vec2b::TRUE,
		.allow_scroll_ = vec2b::TRUE,
		.allow_double_click_reset_ = true,
		.allow_boxed_zoom_ = true,
		.default_auto_bounds = vec2b::TRUE,
		.min_auto_bounds = egui_plot::NOTHING,
		.margin_fraction = { 0.05f, 0.05f },
		.pan_pointer_button_ = PRIMARY,
		.boxed_zoom_pointer_button_ = SECONDARY,
		.min_size_ = { 64.0f, 64.0f },
		.show_x_ = true,
		.show_y_ = true,
		.show_crosshair_ = true,
		.x_axes_len = 1,
		.y_axes_len = 1,
		.show_background_ = true,
		.show_axes_ = vec2b::TRUE,
		.show_grid_ = vec2b::TRUE,
		.grid_spacing_ = { 8.0f, 300.0f },
		.grid_spacers = { egui_plot::log_grid_spacer(10), egui_plot::log_grid_spacer(10) },
		.grid_strength_exponent = 0.5f,
		.sense_ = egui::SENSE_CLICK_AND_DRAG,
	};
	p.x_axes[0] = axis_hints::new(X);
	p.y_axes[0] = axis_hints::new(Y);
	return p;
}
