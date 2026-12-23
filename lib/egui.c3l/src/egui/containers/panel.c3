<*
 Panels: regions along the edges of the screen (or of a Ui), and the central panel that fills the rest
 (egui/src/containers/panel.rs). Add side/top/bottom panels first, then the CentralPanel.

 Panels are `Ui` regions taking up e.g. the left side of a `Ui` or screen. Panels can either be a child of
 a `Ui` (taking up a portion of the parent) or be top-level (taking up a portion of the whole screen).
 Together with `Window`s and `Area`s, top-level panels are the only places where you can put your widgets.

 The order in which you add panels matter!
 The first panel you add will always be the outermost, and the last you add will always be the innermost.
 You must never open one top-level panel from within another panel. Add one panel, then the next.
 Always add any `CentralPanel` last. Add your `Window`s after any top-level panels.

   panel::top("menu").show(ctx, &menu_bar, app);
   panel::left("tools").resizable(true).default_width(180).show(ctx, &tools, app);
   panel::central().show(ctx, &main_contents, app);

 Inside a Ui (Rust's `Panel::show(ui)`), use `show_inside`:

   panel::left("tree").show_inside(ui, &tree, app);
   panel::central().show_inside(ui, &main_contents, app);

 Collapsible panels: `show_collapsible(ui, &expanded, ...)`, `panel::show_switched(ui, &expanded, collapsed, expanded, ...)`.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* `Panel.show_collapsible` / `show_animated`: the panel is fully collapsed, so it was not shown (Rust returns `None`). *>
excuse PANEL_COLLAPSED;

<* Which side of a `Ui` or screen the panel is attached to. Rust: `panel::PanelSide` (with `Side` / `TopBottomSide`). *>
enum PanelSide : char
{
	LEFT,
	RIGHT,
	TOP,
	BOTTOM,
}

<* The UiKind of a panel on this side. Rust: `Side::ui_kind` / `TopBottomSide::ui_kind`. *>
fn UiKind PanelSide.ui_kind(self)
{
	switch (self)
	{
		case LEFT: return LEFT_PANEL;
		case RIGHT: return RIGHT_PANEL;
		case TOP: return TOP_PANEL;
		case BOTTOM: return BOTTOM_PANEL;
	}
}

<* True for top and bottom. *>
fn bool PanelSide.is_horizontal_edge(self) => self == TOP || self == BOTTOM;
<*
 The axis the panel grows along (its size is measured along it): 0 (x) for left/right, 1 (y) for top/bottom.
 Useful as an index into `Vec2`/`Pos2`.
*>
fn int PanelSide.axis(self) => self.is_horizontal_edge() ? 1 : 0;
<* The axis perpendicular to `axis`. *>
fn int PanelSide.cross_axis(self) => 1 - self.axis();
<* Unit vector along `axis`: `(1, 0)` for left/right, `(0, 1)` for top/bottom. *>
fn Vec2 PanelSide.axis_unit(self) => self.is_horizontal_edge() ? (Vec2){ 0, 1 } : (Vec2){ 1, 0 };
<* `-1` for sides at the near edge (`LEFT`, `TOP`), `+1` for sides at the far edge (`RIGHT`, `BOTTOM`). *>
fn float PanelSide.sign(self) => self == LEFT || self == TOP ? -1.0f : 1.0f;
<*
 Outward unit vector from the fixed edge (away from the panel's inner edge, towards the screen edge):
 `(-1, 0)` for `LEFT`, `(+1, 0)` for `RIGHT`, `(0, -1)` for `TOP`, `(0, +1)` for `BOTTOM`.
*>
fn Vec2 PanelSide.dir_vec2(self) => self.axis_unit() * self.sign();
<* Coordinate of the _fixed_ (screen-edge) side of `rect` along the panel's `axis`. *>
fn float PanelSide.fixed_pos(self, Rect rect)
{
	switch (self)
	{
		case LEFT: return rect.min.x;
		case RIGHT: return rect.max.x;
		case TOP: return rect.min.y;
		case BOTTOM: return rect.max.y;
	}
}
<* Coordinate of the _opposite_ (resizable, inner) side of `rect` along the panel's `axis`. *>
fn float PanelSide.resize_pos(self, Rect rect)
{
	switch (self)
	{
		case LEFT: return rect.max.x;
		case RIGHT: return rect.min.x;
		case TOP: return rect.max.y;
		case BOTTOM: return rect.min.y;
	}
}
<*
 The component of `margin` on the panel's _resizable_ edge, i.e. the edge facing the rest of the ui,
 where the separator line goes (a pointer, so it can be changed).
*>
fn ichar* PanelSide.resize_margin_mut(self, Margin* margin)
{
	switch (self)
	{
		case LEFT: return &margin.right;
		case RIGHT: return &margin.left;
		case TOP: return &margin.bottom;
		case BOTTOM: return &margin.top;
	}
}
<* Resize `rect` along the axis by keeping `self` side fixed, and moving the opposite side. *>
fn void PanelSide.set_rect_size(self, Rect* rect, float size)
{
	switch (self)
	{
		case LEFT: rect.max.x = rect.min.x + size;
		case RIGHT: rect.min.x = rect.max.x - size;
		case TOP: rect.max.y = rect.min.y + size;
		case BOTTOM: rect.min.y = rect.max.y - size;
	}
}

<*
 State regarding panels: the persistent size of a panel, stored in Memory under the panel's id (and saved
 by `Memory.save`).
 Rust: `egui::containers::panel::PanelState`. Rust's `PanelState::size()` is `outer_rect.size()` here (the
 `size` field is the size along the panel's axis).
*>
struct PanelState
{
	bool initialized;  // has the state been stored
	float size;  // width (left/right) or height (top/bottom) of the outer rect
	<*
	 The _outer_ rect of the panel, i.e. including the `Frame` margin & border, from the last pass.
	 When animating, this will be shifted in the animation direction, so it is really only the size that
	 you can count on.
	*>
	Rect outer_rect;
}

<* Store the state under `id`. *>
fn void PanelState.store(self, Context* ctx, Id id) @private
{
	self.initialized = true;
	*ctx.memory().data.get_or_default(id, PanelState) = self;
}

<*
 A panel that covers an entire side (`panel::left`, `panel::right`, `panel::top` or `panel::bottom`) of a
 `Ui` or screen. Rust: `egui::Panel` (formerly `SidePanel` / `TopBottomPanel`).

 The order in which you add panels matter!
 The first panel you add will always be the outermost, and the last you add will always be the innermost.
 Always add any `CentralPanel` last.

 Showing the panel: pick the variant that matches the behavior you want:
 `Panel.show` / `Panel.show_inside`: always show the panel.
 `Panel.show_collapsible`: show or hide the panel, with a slide animation in between.
 `panel::show_switched`: animate between two different panels: a thin/collapsed one and a
 thick/expanded one.
*>
struct Panel
{
	Id id;  // persistent id
	PanelSide side;  // edge
	bool resizable_;  // can the user drag the inner edge
	bool drag_to_open_;  // can a collapsed panel be dragged open
	bool show_separator_line_;  // line along the inner edge
	bool has_default_outer_size;  // is `default_outer_size` set (else: fit the contents)
	<* _Outer_ size (including `Frame` margin & border): the width for a vertical panel, or the height for a horizontal panel. *>
	float default_outer_size;
	<* _Outer_ size range (including `Frame` margin & border): the width for a vertical panel, or the height for a horizontal panel. *>
	Rangef outer_size_range;
	<*
	 `1.0` = panel fully visible (the normal case), `0.0` = panel fully slid off-screen toward its fixed edge.
	 Used by `Panel.show_collapsible` to animate a panel sliding in/out.
	 While `slide_fraction != 1.0` the panel does _not_ persist its `PanelState`.
	*>
	float slide_fraction;
	bool has_resize_id_source;  // is `resize_id_source` set (show_switched)
	<*
	 Override for the `Id` under which the resize-handle widget is registered.
	 Used by `panel::show_switched` so the collapsed and expanded panels share a single resize widget --
	 that way a drag on either one can flip `is_expanded` and the gesture survives the swap.
	*>
	Id resize_id_source;
	bool has_collapse_threshold;  // is `collapse_threshold` set (show_switched)
	<*
	 Size below which drag-to-collapse fires, when set. Defaults to `outer_size_range.min`.
	 Used by `panel::show_switched` to set the threshold at the collapsed panel's size, so the swap happens
	 exactly when the slide matches the collapsed size visually.
	*>
	float collapse_threshold;
	bool has_frame;  // is `frame_` set
	Frame frame_;
}

<*
 Can panel be resized by dragging its inner edge? Default is `true` for side panels, `false` for top and bottom panels.
 Rust: `Panel::resizable`.

 If you want your panel to be resizable you also need to make the ui use the available space.
 This can be done by using `Ui.take_available_space`, or using a widget in it that takes up more space as
 you resize it, such as wrapping text (`Ui.horizontal_wrapped`), a `ScrollArea`, a `Separator` or a `TextEdit`.
*>
fn Panel Panel.resizable(self, bool r) { self.resizable_ = r; return self; }
<*
 Can a fully collapsed panel be dragged back open? Default: `true`. Rust: `Panel::drag_to_open`.

 When enabled, a panel that `Panel.show_collapsible` has collapsed all the way still leaves a thin grab
 handle at its fixed edge. The handle is invisible until hovered, at which point it lights up like a
 normal resize handle. Dragging it outward past the minimum size -- or double-clicking it -- reopens the
 panel. This is the counterpart to drag-to-collapse, and like it requires `resizable` to be `true`.
*>
fn Panel Panel.drag_to_open(self, bool d) { self.drag_to_open_ = d; return self; }
<*
 Show a separator line, even when not interacting with it? Default: `true`. Rust: `Panel::show_separator_line`.

 The separator line sits on the panel's inner edge, i.e. the edge facing the rest of the ui.
 It is painted _outside_ the `Frame`'s outline, in room the panel reserves for it in the frame's outer
 margin, so that going from the panel contents outwards you get:
 contents | inner margin | stroke | separator line | outer margin.

 Turning this off removes that reserved room too, so the panel gets no permanent gap along that edge.
 A `resizable` panel still shows a line while hovered or dragged, regardless of this setting. With this
 setting off there is no room reserved for it, so that transient line is painted just outside the frame's
 outline, overlapping the outer margin.
*>
fn Panel Panel.show_separator_line(self, bool s) { self.show_separator_line_ = s; return self; }
<*
 The initial wrapping width (left/right) or height (top/bottom) of the `Panel`, including margins,
 widening the size range to include it. Rust: `Panel::default_size`.
*>
fn Panel Panel.default_size(self, float size)
{
	self.has_default_outer_size = true;
	self.default_outer_size = size;
	self.outer_size_range = { math::min(self.outer_size_range.min, size), math::max(self.outer_size_range.max, size) };
	return self;
}
<* Minimum size (width or height) of the panel, including margins. Rust: `Panel::min_size`. *>
fn Panel Panel.min_size(self, float min_size)
{
	self.outer_size_range = { min_size, math::max(self.outer_size_range.max, min_size) };
	return self;
}
<* Maximum size (width or height) of the panel, including margins. Rust: `Panel::max_size`. *>
fn Panel Panel.max_size(self, float max_size)
{
	self.outer_size_range = { math::min(self.outer_size_range.min, max_size), max_size };
	return self;
}
<* The allowable size range for the panel, including margins (the default size is clamped to it). Rust: `Panel::size_range`. *>
fn Panel Panel.size_range(self, Rangef size_range)
{
	if (self.has_default_outer_size) self.default_outer_size = panel_clamp_to_range(self.default_outer_size, size_range);
	self.outer_size_range = size_range;
	return self;
}
<* Enforce this exact size (width or height), including margins. Rust: `Panel::exact_size`. *>
fn Panel Panel.exact_size(self, float size)
{
	self.has_default_outer_size = true;
	self.default_outer_size = size;
	self.outer_size_range = rangef::point(size);
	return self;
}
<* Change the background color, margins, etc. (replaces the default frame). Rust: `Panel::frame`. *>
fn Panel Panel.frame(self, Frame f) { self.has_frame = true; self.frame_ = f; return self; }

<* Initial width of a side panel. Rust: `SidePanel::default_width`. *>
fn Panel Panel.default_width(self, float w) => self.default_size(w);
<* Initial height of a top/bottom panel. Rust: `TopBottomPanel::default_height`. *>
fn Panel Panel.default_height(self, float h) => self.default_size(h);
<* Minimum width of a side panel. Rust: `SidePanel::min_width`. *>
fn Panel Panel.min_width(self, float w) => self.min_size(w);
<* Minimum height of a top/bottom panel. Rust: `TopBottomPanel::min_height`. *>
fn Panel Panel.min_height(self, float h) => self.min_size(h);
<* Maximum width of a side panel. Rust: `SidePanel::max_width`. *>
fn Panel Panel.max_width(self, float w) => self.max_size(w);
<* Maximum height of a top/bottom panel. Rust: `TopBottomPanel::max_height`. *>
fn Panel Panel.max_height(self, float h) => self.max_size(h);
<* Fixed width. Rust: `SidePanel::exact_width`. *>
fn Panel Panel.exact_width(self, float w) => self.exact_size(w);
<* Fixed height. Rust: `TopBottomPanel::exact_height`. *>
fn Panel Panel.exact_height(self, float h) => self.exact_size(h);
<* A width range. Rust: `SidePanel::width_range`. *>
fn Panel Panel.width_range(self, Rangef r) => self.size_range(r);
<* A height range. Rust: `TopBottomPanel::height_range`. *>
fn Panel Panel.height_range(self, Rangef r) => self.size_range(r);

<* Slide the panel toward its fixed edge. `1.0` = fully visible, `0.0` = fully off-screen. *>
fn Panel Panel.with_slide_fraction(self, float f) @private { self.slide_fraction = f; return self; }
<*
 Register the resize-handle widget under this `Id` instead of the panel's own id.
 Used by `panel::show_switched` to share one widget across the collapsed and expanded panels.
*>
fn Panel Panel.with_resize_id_source(self, Id id) @private { self.has_resize_id_source = true; self.resize_id_source = id; return self; }
<* Override the drag-to-collapse threshold (defaults to `min_size`). *>
fn Panel Panel.with_collapse_threshold(self, float t) @private { self.has_collapse_threshold = true; self.collapse_threshold = t; return self; }

fn float panel_clamp_to_range(float x, Rangef range) @private
{
	Rangef r = range.as_positive();
	return math::clamp(x, r.min, r.max);
}

<*
 `Id` of this panel's resize-handle widget. A panel registers its handle under this same id whether it is
 open, mid-slide, or fully collapsed -- that is what lets one uninterrupted drag collapse the panel and pull
 it back open. `panel::show_switched` points both of its panels at one shared handle the same way.
*>
fn Id Panel.resize_id(&self) @private =>(self.has_resize_id_source ? self.resize_id_source : self.id).with("__resize");

<* The configured `Frame` (or the default side/top panel frame), with room for the separator line in the outer margin. *>
fn Frame Panel.resolve_frame(&self, Style* style) @private
{
	Frame f = self.has_frame ? self.frame_ : frame::side_top_panel(style);
	if (self.show_separator_line_)
	{
		ichar stroke_width = (ichar)math::round(style.visuals.widgets.noninteractive.bg_stroke.width);
		ichar* m = self.side.resize_margin_mut(&f.outer_margin_);
		*m = epaint::sat_i8((float)*m + (float)stroke_width);
	}
	return f;
}

<*
 Get the current _outer_ width or height of the panel (from previous frame), including the `Frame` margin &
 border, or fall back to some default. Always clamped to `outer_size_range` so callers get the size the
 panel would actually render at -- never a stale persisted size from a previous build with a different range.
*>
fn float Panel.outer_size(&self, Ui* ui) @private
{
	int axis = self.side.axis();
	float raw;
	if (try st = panel_state::load(ui.ctx, self.id))
	{
		raw = st.outer_rect.size_along(axis);
		if (raw <= 0.0f) raw = st.size;  // restored by `Memory.load`, which only keeps the size
	}
	else if (self.has_default_outer_size)
	{
		raw = self.default_outer_size;
	}
	else
	{
		Frame f = self.resolve_frame(&ui.style);
		raw = ui.style.spacing.interact_size[axis] + f.total_margin().sum()[axis];
	}
	return panel_clamp_to_range(raw, self.outer_size_range);
}

fn CursorIcon Panel.cursor_icon(&self, float outer_size) @private
{
	float max_for_cursor = self.has_resize_id_source ? float::inf : self.outer_size_range.max;
	if (outer_size <= self.outer_size_range.min)
	{
		switch (self.side)
		{
			case LEFT: return RESIZE_EAST;
			case RIGHT: return RESIZE_WEST;
			case TOP: return RESIZE_SOUTH;
			case BOTTOM: return RESIZE_NORTH;
		}
	}
	if (outer_size < max_for_cursor) return self.side.axis() == 0 ? RESIZE_HORIZONTAL : RESIZE_VERTICAL;
	switch (self.side)
	{
		case LEFT: return RESIZE_WEST;
		case RIGHT: return RESIZE_EAST;
		case TOP: return RESIZE_NORTH;
		case BOTTOM: return RESIZE_SOUTH;
	}
}

<* The stroke of a resize line: `idle` when idle, the hovered/active widget stroke otherwise. Rust: `Ui::resize_line_stroke`. *>
fn Stroke panel_resize_line_stroke(Style* style, HighlightState state, Stroke idle) @private
{
	switch (state)
	{
		case IDLE: return idle;
		case HOVERED: return style.visuals.widgets.hovered.fg_stroke;
		case ACTIVE: return style.visuals.widgets.active.fg_stroke;
	}
}

<*
 The outer size (in points) that assistive technologies asked for this frame, if any.

 The splitter reports the panel size as a fraction of the available space, so SET_VALUE arrives as a fraction, while
 INCREMENT/DECREMENT step the size by `Spacing.interact_size`. The result is unclamped, so the caller can detect
 collapse/expand overshoot just like for a pointer drag. Rust: `Panel::accesskit_resize_request`.
*>
fn float? Panel.accesskit_resize_request(&self, Ui* ui, Id resize_id, float outer_size, float available_size) @private
{
	InputState* input = ui.ctx.input();
	float steps = (float)input.num_accesskit_action_requests(resize_id, INCREMENT)
		- (float)input.num_accesskit_action_requests(resize_id, DECREMENT);
	double? set_fraction = accesskit_set_value_request(ui, resize_id);
	if (steps == 0.0f && !@ok(set_fraction)) return NOT_FOUND~;
	float base_size = outer_size;
	if (try fraction = set_fraction) base_size = (float)math::clamp(fraction, 0.0, 1.0) * available_size;
	float step_size = ui.style.spacing.interact_size[self.side.axis()];
	return base_size + steps * step_size;
}

<*
 Describe a panel resize handle to assistive technologies as a splitter whose value is the panel size as a fraction
 of the available space.

 `reachable` is the range of outer sizes the user can reach with this handle; INCREMENT / DECREMENT are only offered
 when there is room to move in that direction. Rust: `Panel::declare_accesskit_resize_handle`.
*>
fn void Panel.declare_accesskit_resize_handle(&self, Ui* ui, Response* response, float outer_size, Rangef reachable, float available_size) @private
{
	int axis = self.side.axis();
	WidgetInfo info = widget_info::labeled(SPLITTER, ui.is_enabled(), "Resize panel");
	info.has_value = true;
	info.value = panel_size_as_fraction(outer_size, available_size);
	response.widget_info_of(info);
	if (AccessKitNode* node = ui.ctx.accesskit_node_builder(response.id))
	{
		// The divider of a left/right panel is a vertical splitter, and vice versa.
		node.set_orientation(axis == 0 ? VERTICAL : HORIZONTAL);
		node.set_min_numeric_value(panel_size_as_fraction(reachable.min, available_size));
		node.set_max_numeric_value(panel_size_as_fraction(reachable.max, available_size));
		node.set_numeric_value_step(panel_size_as_fraction(ui.style.spacing.interact_size[axis], available_size));
		node.add_action(SET_VALUE);
		if (outer_size < reachable.max) node.add_action(INCREMENT);
		if (reachable.min < outer_size) node.add_action(DECREMENT);
	}
}

<* A panel size as a fraction of the available size (the value of the resize handle's splitter node). *>
fn double panel_size_as_fraction(float size, float available_size) @private
	=> math::clamp((double)size / (double)math::max(available_size, 1.0f), 0.0, 1.0);

<* The resize handle along the inner edge of `outer_rect`. *>
fn Response Panel.resize_panel(&self, Rect outer_rect, Rect available_rect, Ui* ui, bool* is_expanded = null) @private
{
	float resize_pos = self.side.resize_pos(outer_rect);
	Rangef panel_axis_range = rangef::point(resize_pos);
	Rangef cross_range = outer_rect.range_along(self.side.cross_axis());
	Rect resize_rect = self.side.axis() == 0 ? rect::from_x_y_ranges(panel_axis_range, cross_range)
	                                         : rect::from_x_y_ranges(cross_range, panel_axis_range);
	resize_rect = resize_rect.expand2(self.side.axis_unit() * ui.style.interaction.resize_grab_radius_side);
	Response response = ui.interact(resize_rect, self.resize_id(), SENSE_CLICK_AND_DRAG);
	// Expose the resize handle to assistive technologies, its value being the panel size as a fraction of the
	// available space. https://github.com/emilk/egui/issues/8557
	int axis = self.side.axis();
	float available_size = available_rect.size_along(axis);
	// The sizes the user can actually reach. Beyond `outer_size_range`, an expanded panel can be collapsed (size
	// zero), and a collapsed panel can be expanded (drag-to-expand in `show_switched`).
	Rangef reachable = { is_expanded && *is_expanded ? 0.0f : self.outer_size_range.min,
	                     is_expanded && !*is_expanded ? available_size : self.outer_size_range.max };
	self.declare_accesskit_resize_handle(ui, &response, outer_rect.size_along(axis), reachable, available_size);
	return response;
}

<*
 The grab handle of a fully collapsed panel: a thin strip along the panel's fixed edge, invisible until
 hovered. Dragging it outward past the minimum size -- or double-clicking it -- reopens the panel.
 Registering it under the same id as the expanded panel's resize handle also keeps an in-progress
 drag-to-collapse gesture alive, so the user can drag the panel straight back out without releasing.
*>
fn void Panel.collapsed_resize_handle(&self, Ui* ui, bool* is_expanded) @private
{
	PanelSide side = self.side;
	int axis = side.axis();
	Rect available_rect = ui.available_rect_before_wrap();
	float fixed_edge_pos = side.fixed_pos(available_rect);
	Rangef cross_range = available_rect.range_along(side.cross_axis());
	Rect resize_rect = axis == 0 ? rect::from_x_y_ranges(rangef::point(fixed_edge_pos), cross_range)
	                             : rect::from_x_y_ranges(cross_range, rangef::point(fixed_edge_pos));
	side.set_rect_size(&resize_rect, ui.style.interaction.resize_grab_radius_side);
	Id resize_id = self.resize_id();
	Response response = ui.interact(resize_rect, resize_id, SENSE_CLICK_AND_DRAG);
	// Let assistive technologies pull the panel open, mirroring the drag-to-expand gesture below: the collapsed
	// panel has size zero, and asking for any positive size opens it. https://github.com/emilk/egui/issues/8557
	float available_size = available_rect.size_along(axis);
	self.declare_accesskit_resize_handle(ui, &response, 0.0f, { 0.0f, self.outer_size_range.max }, available_size);
	if (try requested_size = self.accesskit_resize_request(ui, resize_id, 0.0f, available_size) && 0.0f < requested_size)
	{
		*is_expanded = true;
	}
	if (response.double_clicked()) *is_expanded = true;
	if (response.hovered() || response.dragged()) ui.ctx.set_cursor_icon(self.cursor_icon(0.0f));
	if (try pointer = response.interact_pointer_pos() && response.dragged())
	{
		float dragged_size = -side.sign() * (pointer[axis] - fixed_edge_pos);
		if (self.outer_size_range.min < dragged_size) *is_expanded = true;
	}
	Stroke stroke = panel_resize_line_stroke(&ui.style, response.highlight_state(), epaint::STROKE_NONE);
	if (stroke.width > 0.0f)
	{
		Painter painter = ui.ctx.layer_painter({ MIDDLE, resize_id }).with_clip_rect(resize_rect);
		float line_pos = fixed_edge_pos - 0.5f * side.sign() * stroke.width;
		if (axis == 0)
		{
			painter.vline(line_pos, cross_range, stroke);
		}
		else
		{
			painter.hline(cross_range, line_pos, stroke);
		}
	}
}

struct PanelContentsCall @private
{
	PanelSide side;
	UiFn add_contents;
	void* user;
}

<*
 Show the panel inside a `Ui`: lay out, paint and resize it inside `parent_ui`, taking space from its
 available rect and moving its cursor past the panel. `is_expanded` is non-null for the animated entry points
 (`show_collapsible`, `show_switched`); then dragging the resize handle past the minimum size collapses the
 panel by setting `*is_expanded = false`, and double-clicks and drags of the handle update it.
*>
fn InnerResponse Panel.show_inside_dyn(&self, Ui* parent_ui, bool* is_expanded, UiFn add_contents, void* user) @private
{
	Context* ctx = parent_ui.ctx;
	PanelSide side = self.side;
	int axis = side.axis();
	Id id = self.id;
	Rect available_rect = parent_ui.available_rect_before_wrap();
	Rangef range = self.outer_size_range.as_positive();
	range.max = math::min(range.max, available_rect.size_along(axis));
	range.min = math::min(range.min, range.max);
	Frame f = self.resolve_frame(&parent_ui.style);
	Rect max_rect = available_rect;
	side.set_rect_size(&max_rect, range.max);

	float outer_size = math::min(self.outer_size(parent_ui), available_rect.size_along(axis));
	Rect outer_rect = available_rect;
	side.set_rect_size(&outer_rect, outer_size);

	bool resize_drag_in_progress = false;
	if (self.resizable_)
	{
		Response? resize_response = ctx.read_response(self.resize_id());
		if (try resize_response && resize_response.double_clicked() && is_expanded) *is_expanded = !*is_expanded;
		// The size the user asked for, before clamping. Either from a pointer drag...
		float? raw_size = NOT_FOUND~;
		if (try resize_response)
		{
			if (try pointer = resize_response.interact_pointer_pos() && (resize_response.dragged() || resize_response.drag_stopped()))
			{
				resize_drag_in_progress = resize_response.dragged();
				raw_size = -side.sign() * (pointer[axis] - side.fixed_pos(outer_rect));
			}
		}
		// ...or from assistive technologies (AccessKit INCREMENT/DECREMENT/SET_VALUE on the resize handle). Both go
		// through the same clamping and collapse/expand logic below. https://github.com/emilk/egui/issues/8557
		if (catch raw_size) raw_size = self.accesskit_resize_request(parent_ui, self.resize_id(), outer_size, available_rect.size_along(axis));
		if (try raw_outer_size = raw_size)
		{
			float prev_outer_size = outer_size;
			outer_size = math::min(panel_clamp_to_range(raw_outer_size, range), available_rect.size_along(axis));
			side.set_rect_size(&outer_rect, outer_size);
			if (is_expanded)
			{
				float collapse_threshold = self.has_collapse_threshold ? self.collapse_threshold : range.min;
				if (raw_outer_size < collapse_threshold && raw_outer_size < prev_outer_size) *is_expanded = false;
				if (range.max < raw_outer_size) *is_expanded = true;
			}
		}
	}
	outer_rect = outer_rect.round_ui();
	float slide_distance = (1.0f - self.slide_fraction) * outer_size;
	Rect shifted_outer_rect = slide_distance == 0.0f ? outer_rect : outer_rect.translate(side.dir_vec2() * slide_distance).round_ui();
	Rect visible_outer_rect = shifted_outer_rect.intersect(max_rect);

	Ui panel_ui = child_ui_with_info(parent_ui, shifted_outer_rect, layout::top_down(MIN), "panel", ui_stack_info::new(side.ui_kind()));
	panel_ui.id = id;
	panel_ui.next_auto_id_salt = (ulong)id.with("auto");
	panel_ui.expand_to_include_rect(shifted_outer_rect);
	panel_ui.set_clip_rect(visible_outer_rect.intersect(parent_ui.clip_rect()));

	// The contents fill the panel's chosen size (they may grow it, up to the maximum). Rust takes the size minus the
	// frame's margins; here it is the contents' max rect, which `Frame.begin` made from the frame as the stylesheet
	// styled it (a `panel` rule's padding, margin or border), so the panel keeps its size instead of growing by the
	// styled margins every frame. Without a stylesheet the two are the same.
	PanelContentsCall call = { side, add_contents, user };
	InnerResponse inner_response = f.show(&panel_ui, fn (Ui* content_ui, void* data) {
		PanelContentsCall* c = data;
		content_ui.id = content_ui.id.with("contents");
		float cross_axis_size = content_ui.max_rect().size_along(c.side.cross_axis());
		float panel_axis_min = math::max(content_ui.max_rect().size_along(c.side.axis()), 0.0f);
		if (c.side.axis() == 0)
		{
			content_ui.set_min_height(cross_axis_size);
			content_ui.set_min_width(panel_axis_min);
		}
		else
		{
			content_ui.set_min_width(cross_axis_size);
			content_ui.set_min_height(panel_axis_min);
		}
		c.add_contents(content_ui, c.user);
	}, &call);
	inner_response.inner = user;
	parent_ui.close_menu_requested |= panel_ui.close_menu_requested;
	if (range.max < inner_response.response.rect.size_along(axis)) side.set_rect_size(&inner_response.response.rect, range.max);
	shifted_outer_rect = inner_response.response.rect;
	visible_outer_rect = shifted_outer_rect.intersect(max_rect);

	// Move the parent's cursor past the panel.
	Rect cursor = parent_ui.cursor();
	switch (side)
	{
		case LEFT: cursor.min.x = visible_outer_rect.max.x;
		case TOP: cursor.min.y = visible_outer_rect.max.y;
		case RIGHT: cursor.max.x = visible_outer_rect.min.x;
		case BOTTOM: cursor.max.y = visible_outer_rect.min.y;
	}
	parent_ui.set_cursor(cursor);
	parent_ui.expand_to_include_rect(visible_outer_rect);

	HighlightState resize_state = IDLE;
	if (self.resizable_) resize_state = self.resize_panel(shifted_outer_rect, available_rect, parent_ui, is_expanded).highlight_state();
	if (resize_state != IDLE) ctx.set_cursor_icon(self.cursor_icon(outer_size));

	bool is_animating = 0.0f < self.slide_fraction && self.slide_fraction < 1.0f;
	if ((!resize_drag_in_progress && !is_animating) || @catch(panel_state::load(ctx, id)))
	{
		PanelState st = { .size = shifted_outer_rect.size_along(axis), .outer_rect = shifted_outer_rect };
		st.store(ctx, id);
	}

	Stroke idle_stroke = self.show_separator_line_ && 0.01f < self.slide_fraction
		? parent_ui.style.visuals.widgets.noninteractive.bg_stroke : epaint::STROKE_NONE;
	Stroke stroke = panel_resize_line_stroke(&parent_ui.style, resize_state, idle_stroke);
	if (0.0f < stroke.width)
	{
		float outer_margin = (float)*side.resize_margin_mut(&f.outer_margin_);
		float outline_edge = side.resize_pos(shifted_outer_rect) + side.sign() * outer_margin;
		float line_pos = outline_edge - 0.5f * side.sign() * stroke.width;
		Rangef cross_range = shifted_outer_rect.range_along(side.cross_axis());
		if (axis == 0)
		{
			parent_ui.painter.vline(line_pos, cross_range, stroke);
		}
		else
		{
			parent_ui.painter.hline(cross_range, line_pos, stroke);
		}
	}
	return inner_response;
}

<*
 Show the panel inside `ui`: it takes space from the ui's available rect and moves the ui's cursor past
 itself, so a following `CentralPanel.show_inside` fills what is left. Rust: `Panel::show` (`show_inside`).
*>
fn InnerResponse Panel.show_inside(&self, Ui* ui, UiFn add_contents, void* user = null)
	=> self.show_inside_dyn(ui, null, add_contents, user);

<*
 Show the panel if `*is_expanded` is `true`, otherwise hide it, with a slide animation in between.
 Rust: `Panel::show_collapsible`.

 During the animation `add_contents` runs against the real panel, and the panel slides off-screen toward its
 fixed edge (clipped against the parent). The parent only reserves the _visible_ portion, so neighboring
 widgets follow.

 `is_expanded` is a pointer so the panel can flip it to `false` when the user drags the resize handle past
 the panel's minimum size, and back to `true` if the user drags the handle outward while the panel is closed.
 When `resizable` is `true`, double-clicking the resize edge also flips `*is_expanded`.

 A fully collapsed panel keeps a thin grab handle at its fixed edge, so the user can drag it back open.
 See `Panel.drag_to_open` to opt out.
 @return? PANEL_COLLAPSED : "the panel is fully collapsed and was not shown"
*>
fn InnerResponse? Panel.show_collapsible(&self, Ui* ui, bool* is_expanded, UiFn add_contents, void* user = null) @maydiscard
{
	float how_expanded = ui.ctx.animate_bool_responsive(self.id.with("animation"), *is_expanded);
	if (how_expanded == 0.0f)
	{
		if (self.resizable_ && self.drag_to_open_) self.collapsed_resize_handle(ui, is_expanded);
		ui.skip_ahead_auto_ids(1);
		return PANEL_COLLAPSED~;
	}
	bool drag_in_progress = false;
	if (try r = ui.ctx.read_response(self.resize_id())) drag_in_progress = r.dragged();
	Panel panel = *self;
	if (how_expanded < 1.0f)
	{
		panel = panel.with_slide_fraction(how_expanded);
		if (!drag_in_progress) panel = panel.resizable(false);  // avoid flicker while animating
	}
	return panel.show_inside_dyn(ui, is_expanded, add_contents, user);
}

<*
 Like `show_collapsible` with a value instead of a pointer (user drags can't change it).
 Rust: `Panel::show_animated_inside` (deprecated there).
 @return? PANEL_COLLAPSED : "the panel is fully collapsed and was not shown"
*>
fn InnerResponse? Panel.show_animated_inside(&self, Ui* ui, bool is_expanded, UiFn add_contents, void* user = null) @maydiscard
	=> self.show_collapsible(ui, &is_expanded, add_contents, user);

<*
 A root Ui covering what is left of the screen (`Context.available_rect`), for the screen-panel variants.
*>
fn Ui panel_screen_ui(Context* ctx, Id id)
{
	Rect avail = ctx.available_rect;
	return ui::new(ctx, layer_id::background(), id.with("__screen"), avail, avail);
}

<* Give the rest of the screen to the next panels. *>
fn void panel_take_screen_rect(Context* ctx, PanelSide side, Rect panel_rect)
{
	switch (side)
	{
		case LEFT: ctx.available_rect.min.x = math::max(ctx.available_rect.min.x, panel_rect.max.x);
		case RIGHT: ctx.available_rect.max.x = math::min(ctx.available_rect.max.x, panel_rect.min.x);
		case TOP: ctx.available_rect.min.y = math::max(ctx.available_rect.min.y, panel_rect.max.y);
		case BOTTOM: ctx.available_rect.max.y = math::min(ctx.available_rect.max.y, panel_rect.min.y);
	}
	ctx.used_by_panels = ctx.used_by_panels.union_(panel_rect);
}

<* Show the panel along an edge of the screen, taking space from `Context.available_rect`. Rust: `SidePanel::show(ctx)`. *>
fn InnerResponse Panel.show(&self, Context* ctx, UiFn add_contents, void* user = null)
{
	Ui ui = panel_screen_ui(ctx, self.id);
	InnerResponse r = self.show_inside_dyn(&ui, null, add_contents, user);
	panel_take_screen_rect(ctx, self.side, r.response.rect.intersect(ui.max_rect()));
	return r;
}

<*
 `show_collapsible` along an edge of the screen. Rust: `SidePanel::show_animated(ctx, ..)`.
 @return? PANEL_COLLAPSED : "the panel is fully collapsed and was not shown"
*>
fn InnerResponse? Panel.show_animated(&self, Context* ctx, bool is_expanded, UiFn add_contents, void* user = null) @maydiscard
{
	Ui ui = panel_screen_ui(ctx, self.id);
	InnerResponse r = self.show_collapsible(&ui, &is_expanded, add_contents, user)!;
	panel_take_screen_rect(ctx, self.side, r.response.rect.intersect(ui.max_rect()));
	return r;
}

<*
 A panel that covers the remainder of the screen, i.e. whatever area is left after adding other panels.
 Rust: `egui::CentralPanel`.

 This acts very similar to `frame::central_panel`, but always expands to use up all available space.

 The order in which you add panels matter!
 The first panel you add will always be the outermost, and the last you add will always be the innermost.
 `CentralPanel` must be added after all other panels!

 NOTE: any `Window`s and `Area`s will cover the top-level `CentralPanel`.
*>
struct CentralPanel
{
	bool has_frame;  // is `frame_` set
	Frame frame_;
}

<* Change the background color, margins, etc. (replaces the default frame). Rust: `CentralPanel::frame`. *>
fn CentralPanel CentralPanel.frame(self, Frame f) { self.has_frame = true; self.frame_ = f; return self; }

<* Show the central panel on the screen: fill what the screen panels left over (Rust: `CentralPanel::show(ctx)`). *>
fn InnerResponse CentralPanel.show(&self, Context* ctx, UiFn add_contents, void* user = null)
{
	Rect rect = ctx.available_rect;
	Id id = id::new("central_panel");
	Ui ui = ui::new(ctx, layer_id::background(), id, rect, rect);
	Response r = self.show_dyn(&ui, id, rect, add_contents, user);
	ctx.used_by_panels = ctx.used_by_panels.union_(rect);
	return { user, r };
}

<*
 Show the panel inside a `Ui`: fill the rest of `ui` (what the panels shown with `Panel.show_inside` left
 over) with this panel (Rust: `CentralPanel::show(ui)`, formerly `show_inside`).
*>
fn InnerResponse CentralPanel.show_inside(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	Rect rect = ui.available_rect_before_wrap();
	Id id = ui.id.with("central_panel");
	Ui child = ui.new_child_at(rect, layout::top_down(MIN), "central_panel");
	child.id = id;
	child.set_clip_rect(rect.intersect(ui.clip_rect()));
	Response r = self.show_dyn(&child, id, rect, add_contents, user);
	ui.close_menu_requested |= child.close_menu_requested;
	ui.expand_to_include_rect(rect);
	Rect cursor = ui.cursor();
	cursor.min.y = rect.max.y;
	ui.set_cursor(cursor);
	return { user, r };
}

<* Paint the frame into `ui` at `rect` and run the contents inside it. *>
fn Response CentralPanel.show_dyn(&self, Ui* ui, Id id, Rect rect, UiFn add_contents, void* user)
{
	Frame f = self.has_frame ? self.frame_ : frame::central_panel(&ui.ctx.style);
	// The whole frame: outer margin, rounded fill and stroke (e.g. eframe::custom_window_frame).
	WidgetLook* look = ui.style_container(CENTRAL_PANEL, &f); // styling framework (null without a stylesheet)
	Rect frame_rect = f.outer_margin_.shrink_rect(rect);
	if (!ui.paint_styled(look, frame_rect)) ui.painter.rect(frame_rect, f.corner_radius_, f.fill_, f.stroke_, INSIDE);
	Ui content = child_ui_with_info(ui, f.inner_margin_.shrink_rect(frame_rect.shrink(f.stroke_.width)), layout::top_down(MIN), "central", ui_stack_info::new(CENTRAL_PANEL).with_frame(f));
	content.id = id.with("contents");
	content.next_auto_id_salt = (ulong)content.id.with("auto");
	add_contents(&content, user);
	ui.close_menu_requested |= content.close_menu_requested;
	return ui.interact(rect, id, SENSE_HOVER);
}

module egui::panel;
import egui, emath, std::math @norecurse;

<*
 Create a panel on the given edge. The `id` only needs to be unique among the panels of the same parent `Ui`,
 e.g. `"my_panel"`. Rust: `Panel::new` (private) / `SidePanel::new` / `TopBottomPanel::new`.
*>
fn Panel side(PanelSide side, String id)
{
	bool vertical_edge = !side.is_horizontal_edge();
	return { .id = id::new(id), .side = side, .resizable_ = vertical_edge, .drag_to_open_ = true,
	         .show_separator_line_ = true, .has_default_outer_size = vertical_edge, .default_outer_size = 200.0f,
	         .outer_size_range = vertical_edge ? (Rangef){ 96.0f, float::inf } : (Rangef){ 20.0f, float::inf },
	         .slide_fraction = 1.0f };
}
<* Create a left panel (resizable). The `id` only needs to be unique among the panels of the same parent `Ui`, e.g. `"my_left_panel"`. Rust: `Panel::left`. *>
fn Panel left(String id) => side(LEFT, id);
<* Create a right panel (resizable). The `id` only needs to be unique among the panels of the same parent `Ui`, e.g. `"my_right_panel"`. Rust: `Panel::right`. *>
fn Panel right(String id) => side(RIGHT, id);
<* Create a top panel, sized to its contents. The `id` only needs to be unique among the panels of the same parent `Ui`. By default this is NOT resizable. Rust: `Panel::top`. *>
fn Panel top(String id) => side(TOP, id);
<* Create a bottom panel, sized to its contents. The `id` only needs to be unique among the panels of the same parent `Ui`. By default this is NOT resizable. Rust: `Panel::bottom`. *>
fn Panel bottom(String id) => side(BOTTOM, id);
<* The central panel. Rust: `CentralPanel::default()`. *>
fn CentralPanel central() => {};

<* Contents of `show_switched`: `expanded` says whether to show the expanded contents. *>
alias SwitchedFn = fn void(Ui* ui, bool expanded, void* user);
<* Contents of `show_animated_between_inside`: `how_expanded` is 0 (collapsed) or 1 (expanded). *>
alias BetweenFn = fn void(Ui* ui, float how_expanded, void* user);

struct SwitchedCall @private
{
	SwitchedFn add_contents;
	void* user;
	bool expanded;
}

<*
 Show either a collapsed or expanded panel, with a nice slide animation between: `collapsed_panel` while
 `*is_expanded` is false and `expanded_panel` while it is true. Rust: `Panel::show_switched`.

 The collapsed panel is shown only when fully collapsed; during the animation, the expanded panel slides
 in/out toward its fixed edge, interpolating its visible size between the two panels' sizes. `add_contents`
 receives `expanded = true` whenever the expanded panel is rendered (including mid-animation), and `false`
 for the collapsed view. Give the two panels distinct ids so their persisted sizes don't overwrite each other.

 The user can resize the panel by dragging its edge. Pulling that edge past the size limits flips
 `*is_expanded`:
 `resizable(true)` on the expanded panel enables drag-to-collapse: shrinking past `min_size` sets
 `*is_expanded = false`.
 `resizable(true)` on the collapsed panel enables drag-to-expand: growing past `max_size` sets
 `*is_expanded = true`. (Use `exact_size` or `max_size` to set a tight cap so a small outward drag is enough
 to trigger the swap.)

 Both panels share a single resize-handle widget under the hood (keyed to the expanded panel's id), so a
 single uninterrupted drag can collapse and re-expand the panel without releasing. Double-clicking the resize
 edge also flips `*is_expanded`.
 @require collapsed_panel.id != expanded_panel.id : "the collapsed and expanded panels need distinct ids"
*>
fn InnerResponse show_switched(Ui* ui, bool* is_expanded, Panel collapsed_panel, Panel expanded_panel, SwitchedFn add_contents, void* user = null)
{
	Id resize_id_source = expanded_panel.id;
	float collapse_threshold = collapsed_panel.outer_size(ui);
	bool drag_in_progress = false;
	if (try r = ui.ctx.read_response(resize_id_source.with("__resize"))) drag_in_progress = r.dragged();
	float how_expanded = ui.ctx.animate_bool_responsive(expanded_panel.id.with("animation"), *is_expanded);
	bool show_expanded_contents = *is_expanded || 0.5f < how_expanded;
	SwitchedCall call = { add_contents, user, show_expanded_contents };
	UiFn contents = fn (Ui* ui, void* data) {
		SwitchedCall* c = data;
		c.add_contents(ui, c.expanded, c.user);
	};
	InnerResponse r;
	if (how_expanded == 0.0f)
	{
		call.expanded = false;
		r = collapsed_panel.with_resize_id_source(resize_id_source).show_inside_dyn(ui, is_expanded, contents, &call);
	}
	else
	{
		Panel expanded = expanded_panel.with_collapse_threshold(collapse_threshold);
		Panel panel = expanded;
		if (how_expanded < 1.0f)
		{
			float expanded_size = drag_in_progress ? math::max(expanded.outer_size_range.min, collapse_threshold) : expanded.outer_size(ui);
			float visible_size = emath::lerp(collapse_threshold, expanded_size, how_expanded);
			float slide_fraction = 0.0f < expanded_size ? visible_size / expanded_size : 1.0f;
			panel = expanded.with_slide_fraction(slide_fraction);
			if (!drag_in_progress) panel = panel.resizable(false);
		}
		r = panel.show_inside_dyn(ui, is_expanded, contents, &call);
	}
	r.inner = user;
	return r;
}

struct BetweenCall @private
{
	BetweenFn add_contents;
	void* user;
}

<* `show_switched` with a fixed `is_expanded`. Rust: `Panel::show_animated_between_inside` (deprecated there). *>
fn InnerResponse show_animated_between_inside(Ui* ui, bool is_expanded, Panel collapsed_panel, Panel expanded_panel, BetweenFn add_contents, void* user = null)
{
	BetweenCall call = { add_contents, user };
	InnerResponse r = show_switched(ui, &is_expanded, collapsed_panel, expanded_panel, fn (Ui* ui, bool expanded, void* data) {
		BetweenCall* c = data;
		c.add_contents(ui, expanded ? 1.0f : 0.0f, c.user);
	}, &call);
	r.inner = user;
	return r;
}

<* `show_animated_between_inside` along an edge of the screen. Rust: `SidePanel::show_animated_between(ctx, ..)`. *>
fn InnerResponse show_animated_between(Context* ctx, bool is_expanded, Panel collapsed_panel, Panel expanded_panel, BetweenFn add_contents, void* user = null)
{
	Ui ui = egui::panel_screen_ui(ctx, expanded_panel.id);
	InnerResponse r = show_animated_between_inside(&ui, is_expanded, collapsed_panel, expanded_panel, add_contents, user);
	egui::panel_take_screen_rect(ctx, expanded_panel.side, r.response.rect.intersect(ui.max_rect()));
	return r;
}

<* Constructors of `CentralPanel`. *>
module egui::central_panel;
import egui;

<* A central panel with the default frame (margins and fill). Rust: `CentralPanel::default`. *>
fn CentralPanel default_() => {};
<* A central panel with no margin or background color. Rust: `CentralPanel::no_frame`. *>
fn CentralPanel no_frame() => { .has_frame = true, .frame_ = frame::new() };
<* A central panel with a background color and some inner margins (same as `default_`). Rust: `CentralPanel::default_margins`. *>
fn CentralPanel default_margins() => {};

<* Loading `PanelState`. *>
module egui::panel_state;
import egui;

<*
 The state of the panel with this id.
 Rust: `PanelState::load`.
 @return? NOT_FOUND : "the panel has not been shown yet"
*>
fn PanelState? load(Context* ctx, Id bar_id)
{
	PanelState* st = ctx.memory().data.get(bar_id, PanelState);
	if (!st || !st.initialized) return NOT_FOUND~;
	return *st;
}
