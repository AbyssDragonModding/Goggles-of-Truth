<*
 Ui: a region of the screen where you add widgets (egui/src/ui.rs).

   ui.label("Hello");
   if (ui.button("Click me").clicked()) count++;
   ui.horizontal(fn (Ui* ui, void* app) { ui.label("Name:"); ... }, app);
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

<* Anything that can be added to a Ui with `ui.add(&widget)`. *>
interface Widget
{
	fn Response ui(Ui* ui);
}

<*
 This is what you use to place widgets.

 Represents a region of the screen with a type of layout (horizontal or vertical). Rust: `egui::Ui`.
*>
struct Ui
{
	<* The id scope of this Ui. See `scope_id` (Rust: `Ui::scope_id`; also the deprecated `Ui::id`). *>
	Id id;
	<* A globally unique, but unstable, id of this Ui. See `unique_id`. *>
	Id unique_id_;
	<*
	 Used to create a unique interact id for some widgets.

	 This value is based on where in the hierarchy of widgets this Ui is in, and it is incremented with each added
	 child widget. This works as an id source only as long as new widgets aren't added or removed. Such ids are
	 therefore only good for ids that have no state.
	*>
	ulong next_auto_id_salt;
	<* The context. *>
	Context* ctx;
	<* Specifies paint layer, clip rectangle and a reference to the context. *>
	Painter painter;
	<* The style (visuals, spacing, etc) of this Ui. *>
	Style style;
	<* Handles the Ui size and the placement of new widgets. *>
	Placer placer;
	<* If false we are unresponsive to input, and all widgets will assume a gray style. *>
	bool enabled;
	<*
	 Set to true in special cases where we do one frame where we size up the contents of the Ui, without actually
	 showing it. See `is_sizing_pass`.
	*>
	bool sizing_pass_;
	<* The UiStack for this Ui; see `stack` (frame allocated; null for a zero-initialized Ui). *>
	UiStack* stack_;
	<* The sense for the Ui background (see `response`). *>
	Sense sense;
	<*
	 Whether `remember_min_rect` was called.

	 In Rust this is an optimization, so that `remember_min_rect` is not called multiple times at the end of a
	 `Ui::scope`.
	*>
	bool min_rect_already_remembered;
	bool close_menu_requested;      // set by a menu item: close the menu this ui belongs to
	Id menu_popup_id;               // the popup (menu) this Ui is inside, or ID_NULL
}

<* The allocator for data that lives until the end of the pass. *>
fn Allocator Ui.frame_mem(&self) @private
{
	if (self.ctx && self.ctx.frame_alloc.ptr) return self.ctx.frame_alloc;
	return tmem;
}

<* Record the Ui that a just registered widget was added to. *>
fn void Context.set_widget_parent(&self, Id id, Id parent_id) @private
{
	sz n = self.widgets_cur.list.len();
	if (n > 0 && self.widgets_cur.list[n - 1].id == id)
	{
		self.widgets_cur.list[n - 1].parent_id = parent_id;
		return;
	}
	if (try w = self.widgets_cur.get(id)) w.parent_id = parent_id;
}

<* Register the Ui itself as a widget (with an empty rect until `remember_min_rect`), as Rust's `Ui::new` does. *>
fn void Ui.register_self(&self, Id parent_id, bool visible = true)
{
	if (!self.ctx) return;
	self.ctx.interact(self.painter.clip_rect, self.painter.layer_id, self.unique_id_, rect::NOTHING, self.sense, self.enabled, visible && self.is_visible());
	self.ctx.set_widget_parent(self.unique_id_, parent_id);
}

<*
 Create a child Ui with the properties of the given builder (by default: the space this Ui has left, the same layout,
 an id derived from "child"). Rust: `Ui::new_child`.

 This is a very low-level function. Usually you are better off using `scope_builder`.

 Note that calling this does not allocate any space in the parent Ui, so after adding widgets to the child Ui you
 probably want to allocate the `min_rect` of the child in the parent Ui using e.g. `advance_cursor_after_rect`.
*>
fn Ui Ui.new_child(&self, UiBuilder ui_builder)
{
	Painter painter = self.painter;
	Rect max_rect = ui_builder.has_max_rect ? ui_builder.max_rect_ : self.available_rect_before_wrap();
	Layout layout = ui_builder.has_layout ? ui_builder.layout_ : self.placer.layout;
	bool enabled = self.enabled && !ui_builder.disabled_ && !ui_builder.invisible_;
	if (ui_builder.has_layer_id) painter.set_layer_id(ui_builder.layer_id_);
	if (ui_builder.invisible_) painter.set_invisible();
	bool sizing_pass = ui_builder.has_sizing_pass ? ui_builder.sizing_pass_ : self.sizing_pass_;
	Sense sense = ui_builder.has_sense ? ui_builder.sense_ : egui::SENSE_HOVER;
	if (sizing_pass)
	{
		layout.cross_justify = false;
		if (layout.cross_align == CENTER) layout.cross_align = MIN;
	}
	IdSource id_source = ui_builder.has_id_source ? ui_builder.id_source : (IdSource){ .kind = CHILD, .salt = id_salt::new("child") };
	Id scope_id;
	Id unique_id;
	if (id_source.kind == EXPLICIT)
	{
		scope_id = unique_id = id_source.id;
	}
	else
	{
		scope_id = self.id.with_salt(id_source.salt);
		unique_id = scope_id.with_int(self.next_auto_id_salt);
	}
	self.next_auto_id_salt++;
	Placer placer = placer::new(max_rect, layout);
	UiStack* stack = alloc::new(self.frame_mem(), UiStack);
	*stack = {
		.unique_id = unique_id,
		.scope_id = scope_id,
		.layout_direction = layout.main_dir,
		.info = ui_builder.ui_stack_info_,
		.parent = self.stack_,
		.min_rect = placer.min_rect(),
		.max_rect = placer.max_rect(),
		.classes = ui_builder.classes,
	};
	Ui child = {
		.id = scope_id,
		.unique_id_ = unique_id,
		.next_auto_id_salt = unique_id.value() + 1,
		.ctx = self.ctx,
		.painter = painter,
		.style = ui_builder.style_ ? *ui_builder.style_ : self.style,
		.placer = placer,
		.enabled = enabled,
		.sizing_pass_ = sizing_pass,
		.stack_ = stack,
		.sense = sense,
		.menu_popup_id = self.menu_popup_id,
	};
	if (ui_builder.disabled_) child.disable();
	self.ctx.register_accesskit_parent(child.unique_id_,
		ui_builder.accessibility_parent_.is_null() ? self.unique_id_ : ui_builder.accessibility_parent_);
	child.register_self(self.unique_id_);
	child.apply_builder_accessibility(&ui_builder);
	return child;
}

<*
 A child Ui at `max_rect` with its own layout; its scope id is derived from this Ui's next auto id and `id_salt`.
 Shorthand for `new_child(ui_builder::new().max_rect(..).layout(..))` with the pre-UiBuilder ids of this port.
*>
fn Ui Ui.new_child_at(&self, Rect max_rect, Layout layout, String id_salt = "child")
{
	Id child_id = self.id.with_int(self.next_auto_id_salt).with(id_salt);
	Ui child = self.new_child(ui_builder::new().max_rect(max_rect).layout(layout).scope_id(child_id));
	child.next_auto_id_salt = (ulong)child_id.with("auto");
	return child;
}

<*
 Set to true in special cases where we do one frame where we size up the contents of the Ui, without actually
 showing it (contents are measured, then laid out properly next frame). Rust: `Ui::is_sizing_pass`.
*>
fn bool Ui.is_sizing_pass(&self) => self.sizing_pass_;
<*
 The stable id scope of this Ui. Rust: `Ui::scope_id`.

 This is stable from one frame to the next, so it should be used as the base for the ids of widgets that store state
 (e.g. window position, or if a collapsing header is open): `ui.scope_id().with("my_widget")`.
 See also `make_persistent_id`.

 This is NOT the id of this particular Ui, but of its scope. A child Ui inherits the scope of its parent (mixed with
 an optional `UiBuilder.id_salt`), so sibling Uis share the same scope unless given different salts.
 Use `push_id` to create a new scope.

 For a globally unique (but unstable) id of this Ui, see `unique_id`.
*>
fn Id Ui.scope_id(&self) => self.id;
<*
 A globally unique, but unstable, id of this Ui. Rust: `Ui::unique_id`.

 This is NOT stable: it is based on where in the widget hierarchy this Ui is, so it changes if widgets are added or
 removed before it. It should therefore only be used for transient interactions (clicks etc), never for storing
 state over time. For a stable id to base widget state on, see `scope_id`.
*>
fn Id Ui.unique_id(&self) => self.unique_id_;
<*
 Mutably borrow the style of this Ui. Changes apply to this Ui and its subsequent children. Rust: `Ui::style_mut`.

 To set the style of all Uis, set the style of the context.
*>
fn Style* Ui.style_mut(&self) => &self.style;
<*
 Replace the style of this Ui; changes apply to this Ui and its subsequent children. Rust: `Ui::set_style`.

 To set the style of all Uis, set the style of the context.
*>
fn void Ui.set_style(&self, Style style) => self.style = style;
<* Reset to the default style set in the context. Rust: `Ui::reset_style`. *>
fn void Ui.reset_style(&self) => self.style = self.ctx.style;
<* Mutably borrow the spacing. Changes apply to this Ui and its subsequent children. Rust: `Ui::spacing_mut`. *>
fn Spacing* Ui.spacing_mut(&self) => &self.style.spacing;
<*
 Mutably borrow the visuals. Changes apply to this Ui and its subsequent children. Rust: `Ui::visuals_mut`.

 To set the visuals of all Uis, set the visuals of the context.
*>
fn Visuals* Ui.visuals_mut(&self) => &self.style.visuals;
<* Is this Ui in a tooltip? Rust: `Ui::is_tooltip`. *>
fn bool Ui.is_tooltip(&self) => self.painter.layer_id.order == TOOLTIP;
<* The UiStack of this Ui: the stack of Uis it is nested in (null for a zero-initialized Ui). Rust: `Ui::stack`. *>
fn UiStack* Ui.stack(&self) => self.stack_;
<* Number of physical pixels for each logical UI point. Rust: `Ui::pixels_per_point`. *>
fn float Ui.pixels_per_point(&self) => self.painter.pixels_per_point();
<*
 Make all further widgets invisible, yet still allocate space. Rust: `Ui::set_invisible`.

 The widgets will not be interactive (`set_invisible` implies `disable`).
 Once invisible, there is no way to make the Ui visible again.
 Usually it is more convenient to use `add_visible`.
*>
fn void Ui.set_invisible(&self)
{
	self.painter.set_invisible();
	self.disable();
}
<*
 Like `set_opacity`, but multiplies the given value with the current opacity. Rust: `Ui::multiply_opacity`.

 See also: `set_opacity` and `opacity`.
*>
fn void Ui.multiply_opacity(&self, float opacity) => self.painter.multiply_opacity(opacity);
<*
 Read the current opacity of the underlying painter. Rust: `Ui::opacity`.

 See also: `set_opacity` and `multiply_opacity`.
*>
fn float Ui.opacity(&self) => self.painter.opacity;
<*
 Create a painter for a sub-region of this Ui. Rust: `Ui::painter_at`.

 The clip rect of the returned painter will be the intersection of the given rectangle and the `clip_rect` of this Ui.
*>
fn Painter Ui.painter_at(&self, Rect rect) => self.painter.with_clip_rect(rect);
<*
 Constrain the rectangle in which we can paint. Rust: `Ui::shrink_clip_rect`.

 Short for `ui.set_clip_rect(ui.clip_rect().intersect(new_clip_rect))`. See also: `clip_rect` and `set_clip_rect`.
*>
fn void Ui.shrink_clip_rect(&self, Rect new_clip_rect) => self.painter.shrink_clip_rect(new_clip_rect);

// ---- accessors

<* The current visuals settings of this Ui. Short for `ui.style.visuals`. *>
fn Visuals* Ui.visuals(&self) => &self.style.visuals;
<* The current spacing options for this Ui. Short for `ui.style.spacing`. *>
fn Spacing* Ui.spacing(&self) => &self.style.spacing;
<* Read the layout of this Ui. *>
fn Layout* Ui.layout(&self) => &self.placer.layout;
<* The layer this Ui paints to. Use this to paint stuff within this Ui. *>
fn LayerId Ui.layer_id(&self) => self.painter.layer_id;
<*
 Screen-space rectangle for clipping what we paint in this Ui.

 This is used, for instance, to avoid painting outside a window that is smaller than its contents.
*>
fn Rect Ui.clip_rect(&self) => self.painter.clip_rect;
<*
 Set the screen-space rectangle for clipping what we paint in this Ui.

 This is used, for instance, to avoid painting outside a window that is smaller than its contents.

 Warning: growing the clip rect might cause unexpected results! When in doubt, use `shrink_clip_rect` instead.
*>
fn void Ui.set_clip_rect(&self, Rect r) => self.painter.clip_rect = r;
<* The input of the current frame. Rust: `ui.input(|i| ..)`. *>
fn InputState* Ui.input(&self) => self.ctx.input();
<* If `false`, the Ui does not allow any interaction and the widgets in it will draw with a gray look. *>
fn bool Ui.is_enabled(&self) => self.enabled;
<*
 If `false`, any widgets added to the Ui will be invisible and non-interactive (e.g. after `set_invisible`, or if a
 parent was made invisible with `UiBuilder.invisible`). Rust: `Ui::is_visible`.
*>
fn bool Ui.is_visible(&self) => self.painter.is_visible();
<*
 Cause the Ui to deny all future interaction; all the widgets will draw with a gray look.

 Usually it is more convenient to use `add_enabled_ui` or `add_enabled`.
 Note that once disabled, there is no way to re-enable the Ui.
*>
fn void Ui.disable(&self)
{
	self.enabled = false;
	if (self.is_visible()) self.painter.multiply_opacity(self.style.visuals.disabled_alpha);
}
<* `set_enabled(false)` disables the Ui; a disabled Ui can't be enabled again. *>
fn void Ui.set_enabled(&self, bool enabled) { if (!enabled) self.disable(); }
<*
 Make the widgets added to this Ui from now on semi-transparent.

 `opacity` must be between 0.0 and 1.0, where 0.0 means fully transparent (i.e. invisible) and 1.0 means fully
 opaque. See also: `opacity` and `multiply_opacity`.
*>
fn void Ui.set_opacity(&self, float o) => self.painter.set_opacity(o);
<* The normal text color. *>
fn Color32 Ui.text_color(&self) => self.style.visuals.text_color();
<* The font of a text style. *>
fn FontId Ui.text_style_font(&self, TextStyle ts) => self.style.text_style_font(ts);

<*
 The id that will be assigned to the next widget added to this Ui, unless it has an explicit id: the hashed auto-id
 salt, so consecutive salts give distinct ids. Rust: `Ui::next_auto_id`.

 It is NOT stable: it changes if widgets are added or removed before it. Do not use it for widgets that store state;
 use `make_persistent_id` for that.
*>
fn Id Ui.next_auto_id(&self) => id::from_int(self.next_auto_id_salt);
<*
 Generate an id for a widget that has persistent state in memory.

 This is the same as `ui.scope_id().with(salt)`. Since it is based on the stable `scope_id`, it is stable over time,
 as long as `salt` is unique within the current id scope.
*>
fn Id Ui.make_persistent_id(&self, String salt) => self.id.with(salt);
<* Same as `ui.next_auto_id().with(salt)`. Like `next_auto_id`, this is NOT stable over time. *>
fn Id Ui.auto_id_with(&self, String salt) => self.next_auto_id().with(salt);
<* Pretend like `count` widgets have been allocated, advancing `next_auto_id`. *>
fn void Ui.skip_ahead_auto_ids(&self, ulong count) => self.next_auto_id_salt += count;

<*
 Where and how large the Ui is already.

 All widgets that have been added to this Ui fit within this rectangle. No matter what, the final Ui will be at least
 this large. This will grow as new widgets are added, but never shrink.
*>
fn Rect Ui.min_rect(&self) => self.placer.min_rect();
<*
 New widgets will try to fit within this rectangle.

 Text labels will wrap to fit within `max_rect`. Separator lines will span the `max_rect`. If a new widget doesn't
 fit within the `max_rect` then the Ui will make room for it by expanding both `min_rect` and `max_rect`.
*>
fn Rect Ui.max_rect(&self) => self.placer.max_rect();
<*
 Where the next widget will be put.

 One side of this will always be infinite: the direction in which new widgets will be added. The opposing side is what
 is incremented. The crossing sides are initialized to `max_rect`. So one can think of `cursor` as a constraint on the
 available region.

 If something has already been added, this will point to `style.spacing.item_spacing` beyond the latest child. The
 cursor can thus be `item_spacing` pixels outside of the `min_rect`.
*>
fn Rect Ui.cursor(&self) => self.placer.cursor();
<* Move where the next widget goes. *>
fn void Ui.set_cursor(&self, Rect cursor) => self.placer.set_cursor(cursor);
<* Size of content; same as `min_rect().size()`. *>
fn Vec2 Ui.min_size(&self) => self.min_rect().size();
<*
 In case of a wrapping layout, how much space is left on this row/column?

 If the layout does not wrap, this is all the space that is available.
*>
fn Rect Ui.available_rect_before_wrap(&self) => self.placer.available_rect_before_wrap();
<*
 The available space at the moment, given the current cursor (in wrapping layouts: the whole width or height).
 Rust: `Ui::available_size`.

 This is how much more space we can take up without overflowing our parent. Shrinks as widgets allocate space and the
 cursor moves. A small size should be interpreted as "as little as possible". An infinite size should be interpreted
 as "as much as you want".
*>
fn Vec2 Ui.available_size(&self) => self.placer.available_size();
<*
 In case of a wrapping layout, how much space is left on this row/column?

 If the layout does not wrap, this will return the same value as `available_size`.
*>
fn Vec2 Ui.available_size_before_wrap(&self) => self.placer.available_rect_before_wrap().size();
<* The available width at the moment, given the current cursor. See `available_size` for more information. *>
fn float Ui.available_width(&self) => self.available_size().x;
<* The available height at the moment, given the current cursor. See `available_size` for more information. *>
fn float Ui.available_height(&self) => self.available_size().y;
<* Set the minimum width of the Ui. This can't shrink the Ui, only make it larger. *>
fn void Ui.set_min_width(&self, float w) => self.placer.set_min_width(w);
<* Set the minimum height of the Ui. This can't shrink the Ui, only make it larger. *>
fn void Ui.set_min_height(&self, float h) => self.placer.set_min_height(h);
<* Set the maximum width of the Ui. You won't be able to shrink it below the current minimum size. *>
fn void Ui.set_max_width(&self, float w) => self.placer.set_max_width(w);
<* Set the maximum height of the Ui. You won't be able to shrink it below the current minimum size. *>
fn void Ui.set_max_height(&self, float h) => self.placer.set_max_height(h);
<* Set both the minimum and maximum width. *>
fn void Ui.set_width(&self, float w) { self.set_min_width(w); self.set_max_width(w); }
<* Set both the minimum and maximum height. *>
fn void Ui.set_height(&self, float h) { self.set_min_height(h); self.set_max_height(h); }
<* Set the minimum size of the Ui. This can't shrink the Ui, only make it larger. *>
fn void Ui.set_min_size(&self, Vec2 s) { self.set_min_width(s.x); self.set_min_height(s.y); }
<* Expand the `min_rect` and `max_rect` of this Ui to include a child at the given rect. *>
fn void Ui.expand_to_include_rect(&self, Rect r) => self.placer.region.expand_to_include_rect(r);
<*
 Ensure we are big enough to contain the given x-coordinate. Rust: `Ui::expand_to_include_x`.

 This is sometimes useful to expand a Ui to stretch to a certain place.
*>
fn void Ui.expand_to_include_x(&self, float x) => self.placer.region.expand_to_include_x(x);
<*
 Ensure we are big enough to contain the given y-coordinate. Rust: `Ui::expand_to_include_y`.

 This is sometimes useful to expand a Ui to stretch to a certain place.
*>
fn void Ui.expand_to_include_y(&self, float y) => self.placer.region.expand_to_include_y(y);
<* Set the maximum size of the Ui. You won't be able to shrink it below the current minimum size. Rust: `Ui::set_max_size`. *>
fn void Ui.set_max_size(&self, Vec2 size) { self.set_max_width(size.x); self.set_max_height(size.y); }
<*
 Make the Ui always fill up the available space (`set_min_size(available_size())`). Rust: `Ui::take_available_space`.

 This can be useful to call inside a panel with `resizable == true` to make sure the resized space is used.
*>
fn void Ui.take_available_space(&self) => self.set_min_size(self.available_size());
<*
 Make the Ui always fill up the available space in the x axis. Rust: `Ui::take_available_width`.

 This can be useful to call inside a side panel with `resizable == true` to make sure the resized space is used.
*>
fn void Ui.take_available_width(&self) => self.set_min_width(self.available_width());
<*
 Make the Ui always fill up the available space in the y axis. Rust: `Ui::take_available_height`.

 This can be useful to call inside a top or bottom panel with `resizable == true` to make sure the resized space is
 used.
*>
fn void Ui.take_available_height(&self) => self.set_min_height(self.available_height());
<*
 Shrink the max width to the current width, so further widgets will try not to be wider than previous widgets.
 Useful for normal vertical layouts. Rust: `Ui::shrink_width_to_current`.
*>
fn void Ui.shrink_width_to_current(&self) => self.set_max_width(self.min_rect().width());
<*
 Shrink the max height to the current height, so further widgets will try not to be taller than previous widgets.
 Rust: `Ui::shrink_height_to_current`.
*>
fn void Ui.shrink_height_to_current(&self) => self.set_max_height(self.min_rect().height());
<* Same as `set_min_width(width.min)` followed by `set_max_width(width.max)`. Rust: `Ui::set_width_range`. *>
fn void Ui.set_width_range(&self, Rangef width) { self.set_min_width(width.min); self.set_max_width(width.max); }
<* Same as `set_min_height(height.min)` followed by `set_max_height(height.max)`. Rust: `Ui::set_height_range`. *>
fn void Ui.set_height_range(&self, Rangef height) { self.set_min_height(height.min); self.set_max_height(height.max); }
<* Where do we expect a zero-sized widget to be placed? Rust: `Ui::next_widget_position`. *>
fn Pos2 Ui.next_widget_position(&self) => self.placer.next_widget_position();
<* Set the height of the current row (in horizontal wrapping layouts). Rust: `Ui::set_row_height`. *>
fn void Ui.set_row_height(&self, float h) => self.placer.set_row_height(h);

<* Wrap width for text added to this Ui. *>
fn float Ui.wrap_width(&self)
{
	if (self.placer.layout.main_wrap || !self.placer.layout.is_horizontal()) return self.available_rect_before_wrap().width();
	return float::inf;
}

// ---- delayed highlights

<* Stored state for `Ui.delayed_highlight`. Rust: `egui::ui::DelayedHighlightState` (private). *>
struct DelayedHighlightState
{
	bool has_hover_start; // is `hover_start` set
	<* When the thing started being hovered or active. *>
	double hover_start;
	<* The strength returned last time. *>
	float strength;
	<* The cumulative frame number (`Context.cumulative_frame_nr`) of the last update. *>
	ulong frame_nr;
}

<*
 How strongly to show a hover highlight, in the range [0, 1]. Rust: `Ui::delayed_highlight`.

 Returns `0.0` until `state` has been `HOVERED` for `style.hover_highlight.delay` seconds, then fades in (with the
 configured easing) to `1.0` over `style.animation_time`. The settings come from `style.hover_highlight`.

 This avoids distracting flashes when the pointer merely passes over something, e.g. the resize line between panels.
 The delay is primarily intended for large highlights, i.e. ones that cover a lot of the screen (like a resize line
 along a whole panel), where flashing is distracting. Small highlights, like on a button, should usually show right
 away.

 While `ACTIVE`, returns `1.0` right away. When `IDLE`, `fade_out` decides how the highlight disappears.

 The `id` must be unique for the thing being highlighted. Requests a repaint when needed.
*>
fn float Ui.delayed_highlight(&self, Id id, HighlightState state, FadeOut fade_out)
{
	Context* ctx = self.ctx;
	float animation_time = self.style.animation_time;
	DelayedHighlight highlight = self.style.hover_highlight;
	Id state_id = id.with("delayed_highlight");
	ulong frame_nr = ctx.cumulative_frame_nr();
	double now = ctx.input().time;
	float dt = ctx.input().stable_dt;
	DelayedHighlightState previous;
	if (try p = ctx.memory().data.get_temp(state_id, DelayedHighlightState))
	{
		if (frame_nr <= p.frame_nr + 1) previous = p;
	}
	bool has_hover_start = state != IDLE;
	double hover_start = previous.has_hover_start ? previous.hover_start : now;
	float strength;
	if (state == ACTIVE)
	{
		strength = 1.0f;
	}
	else if (has_hover_start)
	{
		float hover_duration = (float)(now - hover_start);
		if (hover_duration < highlight.delay)
		{
			ctx.request_repaint_after_secs(highlight.delay - hover_duration);
		}
		else if (hover_duration < highlight.delay + animation_time)
		{
			ctx.request_repaint();
		}
		strength = math::max(highlight.strength(animation_time, hover_duration), previous.strength);
	}
	else if (fade_out == INSTANT)
	{
		strength = 0.0f;
	}
	else
	{
		strength = 0.0f < animation_time ? math::max(previous.strength - dt / animation_time, 0.0f) : 0.0f;
		if (0.0f < strength) ctx.request_repaint();
	}
	if (!has_hover_start && strength <= 0.0f)
	{
		(void)ctx.memory().data.remove_temp(state_id, DelayedHighlightState);
	}
	else
	{
		ctx.memory().data.insert_temp(state_id, (DelayedHighlightState){ has_hover_start, hover_start, strength, frame_nr });
	}
	return strength;
}

<*
 The stroke of a resize line, e.g. the splitter between two panels. Rust: `Ui::resize_line_stroke`.

 While `HOVERED`, fades from `idle_stroke` to the hovered stroke of the widget visuals using `delayed_highlight`, so
 the line doesn't flash every time the pointer passes over it. While `ACTIVE`, shows the active stroke right away.

 Call this every frame, also when idle. The `id` must be unique for the resize line.
*>
fn Stroke Ui.resize_line_stroke(&self, Id id, HighlightState state, Stroke idle_stroke)
{
	float strength = self.delayed_highlight(id, state, INSTANT);
	if (state == ACTIVE) return self.style.visuals.widgets.active.fg_stroke;
	return delayed_highlight::fade_stroke(idle_stroke, self.style.visuals.widgets.hovered.fg_stroke, strength);
}

// ---- allocation

<* Check for clicks, drags and/or hover on a specific region of this Ui (as the widget `id`). Rust: `Ui::interact`. *>
fn Response Ui.interact(&self, Rect rect, Id id, Sense sense) => self.interact_opt(rect, id, sense, {});

<* Check for clicks, drags and/or hover on a specific region of this Ui, with options (e.g. `move_to_top`). Rust: `Ui::interact_opt`. *>
fn Response Ui.interact_opt(&self, Rect rect, Id id, Sense sense, InteractOptions options)
{
	self.ctx.register_accesskit_parent(id, self.unique_id_);
	Response r = self.ctx.interact(self.painter.clip_rect, self.painter.layer_id, id, rect, sense, self.enabled, self.is_visible());
	self.ctx.set_widget_parent(id, self.unique_id_);
	if (options.move_to_top)
	{
		if (try w = self.ctx.widgets_cur.get(id)) self.ctx.widgets_cur.insert(w.layer_id, *w, options);
	}
	r.invisible_ = !self.is_visible();
	return r;
}

<*
 Read the Ui's background Response (the response of the Ui itself). Rust: `Ui::response`.

 Its sense is based on the `UiBuilder.sense` used to create this Ui.

 The rectangle of the Response (and interactive area) is the `min_rect` of the last pass.

 The very first time the Ui is created, this returns a Response with a rect of `rect::NOTHING`.
*>
fn Response Ui.response(&self)
{
	Response? r = self.ctx.read_response(self.unique_id_);
	Response response;
	if (try r)
	{
		response = r;
	}
	else
	{
		response = self.ctx.get_response({ .id = self.unique_id_, .layer_id = self.painter.layer_id, .rect = self.min_rect(),
			.interact_rect = self.painter.clip_rect.intersect(self.min_rect()), .sense = self.sense, .enabled = self.enabled,
			.invisible = !self.is_visible() });
	}
	if (self.should_close()) response.set_close();
	return response;
}

<*
 Register the final rect of this Ui as its widget rect (done by Rust's `Drop for Ui`; called by `scope_builder`
 and the containers). Returns the Ui's response. Rust: `Ui::remember_min_rect`.
*>
fn Response Ui.remember_min_rect(&self)
{
	self.min_rect_already_remembered = true;
	Rect min_rect = self.min_rect();
	Response response = self.ctx.interact(self.painter.clip_rect, self.painter.layer_id, self.unique_id_, min_rect, self.sense, self.enabled, self.is_visible());
	self.ctx.set_widget_parent(self.unique_id_, self.stack_ && self.stack_.parent ? self.stack_.parent.unique_id : self.unique_id_);
	response.invisible_ = !self.is_visible();
	if (self.should_close()) response.set_close();
	return response;
}

<*
 Is the pointer (mouse/touch) above this rectangle in this Ui? Rust: `Ui::rect_contains_pointer`.

 The `clip_rect` and layer of this Ui will be respected, so, for instance, if this Ui is behind some other window,
 this will always return `false`.

 However, this will NOT check if any other widget in the same layer is covering this widget. For that, use
 `Response.contains_pointer` instead.
*>
fn bool Ui.rect_contains_pointer(&self, Rect rect) => self.ctx.rect_contains_pointer(self.painter.layer_id, self.painter.clip_rect.intersect(rect));
<*
 Is the pointer (mouse/touch) above the current Ui? Rust: `Ui::ui_contains_pointer`.

 Equivalent to `ui.rect_contains_pointer(ui.min_rect())`.

 Note that this tests against the current `min_rect`. If you want to test against the final `min_rect`, use
 `response` instead.
*>
fn bool Ui.ui_contains_pointer(&self) => self.rect_contains_pointer(self.min_rect());

<* The ClosableTag of a stack node, if it has one. *>
fn ClosableTag*? UiStack.closable_tag(&self) @private => self.info.tags.get_downcast(closable_tag::NAME, ClosableTag);

<*
 Find and close the first closable parent (popup, menu, modal, ...). Rust: `Ui::close`.

 Use `UiBuilder.closable` to make a Ui closable. You can then use `should_close` to check if it should be closed.

 This is implemented for egui containers, e.g. Popup, Modal, Area, Window, CollapsingHeader. What exactly happens
 when you close a container depends on the container implementation. If you want to close a specific kind of
 container, use `close_kind` instead.

 Also note that this won't bubble up across Areas. If needed, you can check `response.should_close()` and close the
 parent manually (menus do this for example).

 See also: `close_kind`, `should_close`, `will_parent_close`.
*>
fn void Ui.close(&self)
{
	for (UiStack* node = self.stack_; node; node = node.parent)
	{
		if (try tag = node.closable_tag())
		{
			tag.set_close();
			return;
		}
	}
	io::eprintn("egui: called ui.close() on a Ui that has no closable parent.");
}

<*
 Find and close the first closable parent of a specific UiKind. Rust: `Ui::close_kind`.

 This is useful if you want to e.g. close a Window. Since it contains a collapsible, `close` would close the
 collapsible instead. You can close the Window by calling `ui.close_kind(WINDOW)`.

 See also: `close`, `should_close`, `will_parent_close`.
*>
fn void Ui.close_kind(&self, UiKind ui_kind)
{
	for (UiStack* node = self.stack_; node; node = node.parent)
	{
		if (!node.info.has_kind || node.info.kind != ui_kind) continue;
		if (try tag = node.closable_tag())
		{
			tag.set_close();
			return;
		}
	}
	io::eprintfn("egui: called ui.close_kind(%s) on a Ui with no such closable parent.", ui_kind);
}

<*
 Was `close` called on this Ui or any of its children? Rust: `Ui::should_close`.

 Only works if the Ui was created with `UiBuilder.closable`.

 You can also check via this Ui's `Response.should_close`.

 See also: `will_parent_close`, `close`, `close_kind`.
*>
fn bool Ui.should_close(&self)
{
	if (!self.stack_) return false;
	if (try tag = self.stack_.closable_tag()) return tag.should_close();
	return false;
}

<*
 Will this Ui or any of its parents close this frame? Rust: `Ui::will_parent_close`.

 See also: `should_close`, `close`, `close_kind`.
*>
fn bool Ui.will_parent_close(&self)
{
	for (UiStack* node = self.stack_; node; node = node.parent)
	{
		if (try tag = node.closable_tag())
		{
			if (tag.should_close()) return true;
		}
	}
	return false;
}

<*
 Reserve this much space and move the cursor. Returns where to put the widget, and writes an automatic id (which you
 can use for interaction) to `id_out`. Rust: `Ui::allocate_space` (returns `(Id, Rect)`).

 How sizes are negotiated: each widget should have a minimum desired size and a desired size. When asking for space,
 ask AT LEAST for your minimum, and don't ask for more than you need. If you want to fill the space, ask about
 `available_size` and use that.

 You may get MORE space than you asked for, for instance for justified layouts, like in menus.
 You will never get a rectangle that is smaller than the amount of space you asked for.
*>
fn Rect Ui.allocate_space(&self, Vec2 desired_size, Id* id_out = null)
{
	Vec2 original_available = self.available_size_before_wrap();
	Vec2 item_spacing = self.style.spacing.item_spacing;
	Rect frame_rect = self.placer.next_space(desired_size, item_spacing);
	Rect widget_rect = self.placer.justify_and_align(frame_rect, desired_size);
	self.placer.advance_after_rects(frame_rect, widget_rect, item_spacing);
	if (self.ctx) self.debug_paint_expansion(widget_rect, desired_size, original_available);
	if (id_out) *id_out = self.next_auto_id();
	self.next_auto_id_salt++;
	return widget_rect;
}

<* Paint the `style.debug.show_expand_width/height` markers (Rust: in `Ui::allocate_space`). *>
fn void Ui.debug_paint_expansion(&self, Rect rect, Vec2 desired_size, Vec2 original_available) @private
{
	bool too_wide = desired_size.x > original_available.x;
	bool too_high = desired_size.y > original_available.y;
	bool debug_w = self.style.debug.show_expand_width;
	bool debug_h = self.style.debug.show_expand_height;
	if (!((debug_w && too_wide) || (debug_h && too_high))) return;
	self.painter.rect_stroke(rect, epaint::CORNER_RADIUS_ZERO, { 1.0f, color32::LIGHT_BLUE }, INSIDE);
	Stroke stroke = { 2.5f, color32::from_rgb(200, 0, 0) };
	if (debug_w && too_wide)
	{
		self.painter.line_segment(rect.left_top(), rect.left_bottom(), stroke);
		self.painter.line_segment(rect.left_center(), rect.right_center(), stroke);
		self.painter.line_segment({ rect.min.x + original_available.x, rect.min.y }, { rect.min.x + original_available.x, rect.max.y }, stroke);
		self.painter.line_segment(rect.right_top(), rect.right_bottom(), stroke);
	}
	if (debug_h && too_high)
	{
		self.painter.line_segment(rect.left_top(), rect.right_top(), stroke);
		self.painter.line_segment(rect.center_top(), rect.center_bottom(), stroke);
		self.painter.line_segment(rect.left_bottom(), rect.right_bottom(), stroke);
	}
}

<*
 Allocate space for a widget and check for interaction in the space. Rust: `Ui::allocate_response`.

 Returns a Response which contains a rectangle, id, and interaction info.

 How sizes are negotiated: each widget should have a minimum desired size and a desired size. When asking for space,
 ask AT LEAST for your minimum, and don't ask for more than you need. If you want to fill the space, ask about
 `available_size` and use that.

 You may get MORE space than you asked for, for instance for justified layouts, like in menus.
 You will never get a rectangle that is smaller than the amount of space you asked for.
*>
fn Response Ui.allocate_response(&self, Vec2 desired_size, Sense sense)
{
	Id id;
	Rect rect = self.allocate_space(desired_size, &id);
	Response response = self.interact(rect, id, sense);
	response.set_intrinsic_size(desired_size);
	return response;
}

<*
 Allocate space and write to `rect_out` a rect with exactly what you asked for. Rust: `Ui::allocate_exact_size`
 (returns `(Rect, Response)`).

 The response rect will be larger if this is part of a justified layout or similar. This means that if this is a
 narrow widget in a wide justified layout, then the widget will react to interactions outside the written rect.
*>
fn Response Ui.allocate_exact_size(&self, Vec2 desired_size, Sense sense, Rect* rect_out)
{
	Response r = self.allocate_response(desired_size, sense);
	*rect_out = self.placer.align_size_within_rect(desired_size, r.rect);
	return r;
}

<*
 Allocate at least as much space as needed, and interact with that rect. Rust: `Ui::allocate_at_least` (the
 allocated rect is the response's).
*>
fn Response Ui.allocate_at_least(&self, Vec2 desired_size, Sense sense) => self.allocate_response(desired_size, sense);

<*
 Allocate a specific part of the Ui. Rust: `Ui::allocate_rect`.

 Ignore the layout of the Ui: just put my widget here!
 The layout cursor will advance to past this `rect`.
*>
fn Response Ui.allocate_rect(&self, Rect rect, Sense sense)
{
	Id id = self.advance_cursor_after_rect(rect);
	return self.interact(rect, id, sense);
}

<* Allocate a rect without interacting with it: move the cursor past it; returns a new id. Rust: `Ui::advance_cursor_after_rect`. *>
fn Id Ui.advance_cursor_after_rect(&self, Rect rect)
{
	Vec2 item_spacing = self.style.spacing.item_spacing;
	self.placer.advance_after_rects(rect, rect, item_spacing);
	Id id = self.next_auto_id();
	self.next_auto_id_salt++;
	return id;
}

<*
 Convenience function to get a region to paint on: returns the response and writes a painter clipped to it.
 Rust: `Ui::allocate_painter` (returns `(Response, Painter)`).

 Note that egui uses screen coordinates for everything.
*>
fn Response Ui.allocate_painter(&self, Vec2 desired_size, Sense sense, Painter* painter_out)
{
	Response r = self.allocate_response(desired_size, sense);
	*painter_out = self.painter.with_clip_rect(r.rect);
	return r;
}

<*
 Add extra space before the next widget. Rust: `Ui::add_space`.

 The direction is dependent on the layout. Note that `add_space` isn't supported when in a grid layout.

 This will be in addition to the `style.spacing.item_spacing` that is always added, but `item_spacing` won't be
 added again by `add_space`. `min_rect` will expand to contain the space.
*>
fn void Ui.add_space(&self, float amount) => self.placer.advance_cursor(amount);

<* Move to the next row in a grid layout or wrapping layout. Otherwise does nothing. Rust: `Ui::end_row`. *>
fn void Ui.end_row(&self) => self.placer.end_row(self.style.spacing.item_spacing, &self.painter);

// ---- scrolling

<* Same as `scroll_to_rect`, but allows you to specify the scroll animation. Rust: `Ui::scroll_to_rect_animation`. *>
fn void Ui.scroll_to_rect_animation(&self, Rect rect, Align* align, ScrollAnimation animation) => set_scroll_target(self.ctx, rect, align, &animation);
<*
 Adjust the scroll position of any parent ScrollArea so that the cursor (where the next widget goes) becomes visible.
 Rust: `Ui::scroll_to_cursor`.

 If `align` points to `MIN` (top) it means "put the top of the rect at the top of the scroll area", etc.
 If `align` is null, it scrolls just enough to bring the cursor into view.

 See also: `Response.scroll_to_me`, `scroll_to_rect`, `scroll_with_delta`.
*>
fn void Ui.scroll_to_cursor(&self, Align* align = null) => self.scroll_to_cursor_animation(align, self.style.scroll_animation);
<* Same as `scroll_to_cursor`, but allows you to specify the scroll animation. Rust: `Ui::scroll_to_cursor_animation`. *>
fn void Ui.scroll_to_cursor_animation(&self, Align* align, ScrollAnimation animation)
{
	Pos2 target = self.next_widget_position();
	self.scroll_to_rect_animation(rect::from_min_max(target, target), align, animation);
}
<*
 Scroll this many points in the given direction, in the parent ScrollArea (the one under the pointer).
 Rust: `Ui::scroll_with_delta`.

 The delta dictates how the content (i.e. this Ui) should move. A positive X value indicates the content is being
 moved right, as when swiping right on a touch-screen or track-pad with natural scrolling. A positive Y value
 indicates the content is being moved down.

 If this is called multiple times per frame, the deltas will be summed.

 See also: `Response.scroll_to_me`, `scroll_to_rect`, `scroll_to_cursor`.
*>
fn void Ui.scroll_with_delta(&self, Vec2 delta) => self.scroll_with_delta_animation(delta, self.style.scroll_animation);
<*
 Same as `scroll_with_delta`, but takes a scroll animation (Rust: `Ui::scroll_with_delta_animation`). In this port
 the delta is added to this frame's smooth scroll delta.
*>
fn void Ui.scroll_with_delta_animation(&self, Vec2 delta, ScrollAnimation animation)
{
	self.ctx.input().smooth_scroll_delta += delta;
	self.ctx.request_repaint();
}

// ---- child uis with closures

<*
 Create a scoped child Ui, inheriting properties from the parent as specified by the `UiBuilder`, run `add_contents`
 in it, then advance the cursor past it. The response is the child Ui's (see `UiBuilder.sense`).
 Rust: `Ui::scope_builder`.

 In contrast to `new_child`, this allocates the space used by the child.

 See also `scope` and `scope_dyn`.
*>
fn InnerResponse Ui.scope_builder(&self, UiBuilder ui_builder, UiFn add_contents, void* user = null)
	=> self.scope_dyn_shrunk(ui_builder, margin::ZERO, add_contents, user);

<* `scope_builder` but with dynamic dispatch; the same as `scope_builder` in this port (Rust boxes the closure). Rust: `Ui::scope_dyn`. *>
fn InnerResponse Ui.scope_dyn(&self, UiBuilder ui_builder, UiFn add_contents, void* user = null)
	=> self.scope_dyn_shrunk(ui_builder, margin::ZERO, add_contents, user);

<*
 Like `scope_dyn`, but allocate the used rect shrunk by `shrink`. Rust: `Ui::scope_dyn_shrunk`.

 Used for contents that may stick out of the space they take up.
*>
fn InnerResponse Ui.scope_dyn_shrunk(&self, UiBuilder ui_builder, Margin shrink, UiFn add_contents, void* user = null) @private
{
	ulong next_auto_id_salt = self.next_auto_id_salt;
	Ui child = self.new_child(ui_builder);
	self.next_auto_id_salt = next_auto_id_salt; // `scope` increments the auto id only once, like `allocate_space`
	add_contents(&child, user);
	self.close_menu_requested |= child.close_menu_requested;
	Response response = child.remember_min_rect();
	response.rect = response.rect - shrink;
	self.advance_cursor_after_rect(response.rect);
	return { user, response };
}

<*
 Create a scoped child Ui with the same layout. Rust: `Ui::scope`.

 You can use this to temporarily change the style of a sub-region, for instance.

 See also `scope_builder` for more options.
*>
fn InnerResponse Ui.scope(&self, UiFn add_contents, void* user = null) => self.scope_builder(ui_builder::new(), add_contents, user);

<* A child Ui allocated with `new_child`, run, and allocated in this Ui. Deprecated in Rust. Rust: `Ui::allocate_new_ui`. *>
fn InnerResponse Ui.allocate_new_ui(&self, UiBuilder ui_builder, UiFn add_contents, void* user = null)
	=> self.scope_builder(ui_builder, add_contents, user);

<*
 Allocate the given space and then add content to that space, in a child Ui with this Ui's layout.
 Rust: `Ui::allocate_ui`.

 If the contents overflow, more space will be allocated. When finished, the amount of space actually used
 (`min_rect`) will be allocated. So you can request a lot of space and then use less.
*>
fn InnerResponse Ui.allocate_ui(&self, Vec2 desired_size, UiFn add_contents, void* user = null)
	=> self.allocate_ui_with_layout(desired_size, self.placer.layout, add_contents, user);

<*
 Allocate the given space and then add content to that space, in a child Ui with the given layout.
 Rust: `Ui::allocate_ui_with_layout`.

 If the contents overflow, more space will be allocated. When finished, the amount of space actually used
 (`min_rect`) will be allocated. So you can request a lot of space and then use less.
*>
fn InnerResponse Ui.allocate_ui_with_layout(&self, Vec2 desired_size, Layout layout, UiFn add_contents, void* user = null)
{
	Vec2 item_spacing = self.style.spacing.item_spacing;
	Rect frame_rect = self.placer.next_space(desired_size, item_spacing);
	Rect child_rect = self.placer.justify_and_align(frame_rect, desired_size);
	return self.scope_builder(ui_builder::new().max_rect(child_rect).layout(layout), add_contents, user);
}

<* Run `add_contents` in a child Ui placed at `max_rect`. Deprecated in Rust. Rust: `Ui::allocate_ui_at_rect`. *>
fn InnerResponse Ui.allocate_ui_at_rect(&self, Rect max_rect, UiFn add_contents, void* user = null)
	=> self.scope_builder(ui_builder::new().max_rect(max_rect), add_contents, user);

<*
 Run `add_contents` in a child Ui with the given layout. Rust: `Ui::with_layout`.

 The new layout will take up all available space. If you don't want to use up all available space, use
 `allocate_ui_with_layout`.

 See also the helpers `horizontal`, `vertical`, etc.
*>
fn InnerResponse Ui.with_layout(&self, Layout layout, UiFn add_contents, void* user = null)
	=> self.scope_builder(ui_builder::new().layout(layout), add_contents, user);

<* The horizontal layout of `horizontal` & co: right-to-left inside right-aligned layouts. *>
fn Layout Ui.horizontal_layout(&self) @private
	=> self.placer.prefer_right_to_left() ? layout::right_to_left(CENTER) : layout::left_to_right(CENTER);

<*
 Start a Ui with horizontal layout. Rust: `Ui::horizontal`.

 After you have called this, the function registers the contents as any other widget.

 Elements will be centered on the Y axis, i.e. adjusted up and down to lie in the center of the horizontal layout.
 The initial height is `style.spacing.interact_size.y`. Centering is almost always what you want if you are planning
 to mix widgets or use different types of text. If you don't want the contents to be centered, use `horizontal_top`
 instead.

 The returned Response will only have checked for mouse hover but can be used for tooltips (`on_hover_text`). It also
 contains the rect used by the horizontal layout.

 See also `with_layout` for more options.
*>
fn InnerResponse Ui.horizontal(&self, UiFn add_contents, void* user = null)
{
	Vec2 size = { self.available_size_before_wrap().x, self.style.spacing.interact_size.y };
	return self.allocate_ui_with_layout(size, self.horizontal_layout(), add_contents, user);
}

<* Like `horizontal`, but allocates the full vertical height and then centers elements vertically. Rust: `Ui::horizontal_centered`. *>
fn InnerResponse Ui.horizontal_centered(&self, UiFn add_contents, void* user = null)
	=> self.allocate_ui_with_layout(self.available_size_before_wrap(), self.horizontal_layout().with_cross_align(CENTER), add_contents, user);

<* Like `horizontal`, but aligns content with the top (in all the available height). Rust: `Ui::horizontal_top`. *>
fn InnerResponse Ui.horizontal_top(&self, UiFn add_contents, void* user = null)
	=> self.allocate_ui_with_layout(self.available_size_before_wrap(), self.horizontal_layout().with_cross_align(MIN), add_contents, user);

<*
 Start a Ui with horizontal layout that wraps to a new row when it reaches the right edge of the max size.
 Rust: `Ui::horizontal_wrapped`.

 After you have called this, the function registers the contents as any other widget.

 Elements will be centered on the Y axis, i.e. adjusted up and down to lie in the center of the horizontal layout.
 The initial height is `style.spacing.interact_size.y`. Centering is almost always what you want if you are planning
 to mix widgets or use different types of text.

 The returned Response will only have checked for mouse hover but can be used for tooltips (`on_hover_text`). It also
 contains the rect used by the horizontal layout.

 See also `with_layout` for more options.
*>
fn InnerResponse Ui.horizontal_wrapped(&self, UiFn add_contents, void* user = null)
{
	Vec2 size = { self.available_size_before_wrap().x, self.style.spacing.interact_size.y };
	return self.allocate_ui_with_layout(size, self.horizontal_layout().with_main_wrap(true), add_contents, user);
}

<*
 Start a Ui with vertical layout. Widgets will be left-justified. Rust: `Ui::vertical`.

 See also `with_layout` for more options.
*>
fn InnerResponse Ui.vertical(&self, UiFn add_contents, void* user = null) => self.with_layout(layout::top_down(MIN), add_contents, user);
<* Start a Ui with vertical layout. Widgets will be horizontally centered. Rust: `Ui::vertical_centered`. *>
fn InnerResponse Ui.vertical_centered(&self, UiFn add_contents, void* user = null) => self.with_layout(layout::top_down(CENTER), add_contents, user);
<* Start a Ui with vertical layout. Widgets will be horizontally centered and justified (fill full width). Rust: `Ui::vertical_centered_justified`. *>
fn InnerResponse Ui.vertical_centered_justified(&self, UiFn add_contents, void* user = null) => self.with_layout(layout::top_down(CENTER).with_cross_justify(true), add_contents, user);
<*
 Make the next added widget centered and justified in the available space. Rust: `Ui::centered_and_justified`.

 Only one widget may be added to the inner Ui!
*>
fn InnerResponse Ui.centered_and_justified(&self, UiFn add_contents, void* user = null) => self.with_layout(layout::centered_and_justified(TOP_DOWN), add_contents, user);

<*
 Create a child Ui which is indented to the right, with a vertical line on the left (see
 `visuals.indent_has_left_vline` and `spacing.indent_ends_with_horizontal_line`). Rust: `Ui::indent`.

 The `id_salt` here can be anything at all.
 @require self.placer.layout.is_vertical() : "You can only indent vertical layouts"
*>
fn InnerResponse Ui.indent(&self, String id_salt, UiFn add_contents, void* user = null)
{
	float indent = self.style.spacing.indent;
	Rect child_rect = self.placer.available_rect_before_wrap();
	child_rect.min.x += indent;
	Ui child = self.new_child(ui_builder::new().id_salt(id_salt).max_rect(child_rect));
	add_contents(&child, user);
	self.close_menu_requested |= child.close_menu_requested;
	child.remember_min_rect();
	bool left_vline = self.style.visuals.indent_has_left_vline;
	bool end_with_horizontal_line = self.style.spacing.indent_ends_with_horizontal_line;
	if (left_vline || end_with_horizontal_line)
	{
		if (end_with_horizontal_line) child.add_space(4.0f);
		Stroke stroke = self.style.visuals.widgets.noninteractive.bg_stroke;
		Pos2 left_top = child_rect.min - (Vec2){ 0.5f * indent, 0 };
		Pos2 left_bottom = { left_top.x, child.min_rect().max.y - 2.0f };
		if (left_vline) self.painter.line_segment(left_top, left_bottom, stroke);
		if (end_with_horizontal_line)
		{
			float fudge = 2.0f; // looks nicer with button rounding in collapsing headers
			self.painter.line_segment(left_bottom, { child.min_rect().max.x - fudge, left_bottom.y }, stroke);
		}
	}
	return { user, self.allocate_rect(child.min_rect(), SENSE_HOVER) };
}

<* Run `add_contents` in a child Ui with its own id salt, so that widgets inside get unique ids. Rust: `Ui::push_id`. *>
fn InnerResponse Ui.push_id(&self, String id_salt, UiFn add_contents, void* user = null)
	=> self.scope_builder(ui_builder::new().id_salt(id_salt), add_contents, user);

<* Like `push_id`, with an integer salt. Rust: `Ui::push_id` with an integer `id_salt`. *>
fn InnerResponse Ui.push_id_int(&self, ulong id_salt, UiFn add_contents, void* user = null)
	=> self.scope_builder(ui_builder::new().id_salt(id_salt), add_contents, user);

<*
 Add a section that is possibly disabled, i.e. greyed out and non-interactive. Rust: `Ui::add_enabled_ui`.

 If you call `add_enabled_ui` from within an already disabled Ui, the result will always be disabled, even if the
 `enabled` argument is true.

 See also `add_enabled` and `is_enabled`.
*>
fn InnerResponse Ui.add_enabled_ui(&self, bool enabled, UiFn add_contents, void* user = null)
{
	UiBuilder b = ui_builder::new();
	if (!enabled) b = b.disabled();
	return self.scope_builder(b, add_contents, user);
}

<* Like `scope`, but `add_contents` is invisible (it still takes up space) when `visible` is false. Rust: `Ui::add_visible_ui`. *>
fn InnerResponse Ui.add_visible_ui(&self, bool visible, UiFn add_contents, void* user = null)
{
	UiBuilder b = ui_builder::new();
	if (!visible) b = b.invisible();
	return self.scope_builder(b, add_contents, user);
}

<*
 Put the contents into a `frame::group`, visually grouping them together. Rust: `Ui::group`.

 See also `scope`.
*>
fn InnerResponse Ui.group(&self, UiFn add_contents, void* user = null) => frame::group(&self.style).show(self, add_contents, user);

<* Fills the columns of `Ui.columns` (Rust: `impl FnOnce(&mut [Ui]) -> R`). *>
alias ColumnsFn = fn void(Ui[] columns, void* user);

<* Create the column Uis of `columns`/`columns_const` into `columns`; returns the column width. *>
fn float Ui.make_columns(&self, Ui[] columns, Pos2 top_left) @private
{
	usz num_columns = columns.len;
	float spacing = self.style.spacing.item_spacing.x;
	float total_spacing = spacing * ((float)num_columns - 1.0f);
	float column_width = (self.available_width() - total_spacing) / (float)num_columns;
	foreach (col_idx, &column : columns)
	{
		Pos2 pos = top_left + (Vec2){ (float)col_idx * (column_width + spacing), 0.0f };
		Rect child_rect = rect::from_min_max(pos, { pos.x + column_width, self.max_rect().max.y });
		*column = self.new_child(ui_builder::new().max_rect(child_rect).layout(layout::top_down_justified(MIN)));
		column.set_width(column_width);
	}
	return column_width;
}

<* Allocate the space used by the columns of `columns`/`columns_const`. *>
fn void Ui.finish_columns(&self, Ui[] columns, Pos2 top_left, float column_width) @private
{
	float spacing = self.style.spacing.item_spacing.x;
	float total_spacing = spacing * ((float)columns.len - 1.0f);
	float max_column_width = column_width;
	float max_height = 0.0f;
	foreach (&column : columns)
	{
		self.close_menu_requested |= column.close_menu_requested;
		column.remember_min_rect();
		max_column_width = math::max(max_column_width, column.min_rect().width());
		max_height = math::max(column.min_size().y, max_height);
	}
	float total_required_width = total_spacing + max_column_width * (float)columns.len;
	Vec2 size = { math::max(self.available_width(), total_required_width), max_height };
	self.advance_cursor_after_rect(rect::from_min_size(top_left, size));
}

<*
 Temporarily split the Ui into `num_columns` side-by-side columns; `add_contents` gets the column Uis (frame
 allocated). Returns `user`. Rust: `Ui::columns`.
 @require num_columns > 0 : "at least one column"
*>
fn void* Ui.columns(&self, usz num_columns, ColumnsFn add_contents, void* user = null)
{
	Pos2 top_left = self.cursor().min;
	Ui[] columns = alloc::new_array(self.frame_mem(), Ui, (sz)num_columns);
	float column_width = self.make_columns(columns, top_left);
	add_contents(columns, user);
	self.finish_columns(columns, top_left, column_width);
	return user;
}

<*
 Temporarily split the Ui into several columns. The same as `columns`, but uses a constant for the column count
 (the column Uis are on the stack). This allows for compile-time bounds checking. Returns `user`.
 Rust: `Ui::columns_const`.
*>
macro void* Ui.columns_const(&self, $num_col, ColumnsFn add_contents, void* user = null)
{
	$assert $num_col > 0 : "at least one column";
	Pos2 top_left = self.cursor().min;
	Ui[$num_col] columns;
	float column_width = self.make_columns(&columns, top_left);
	add_contents(&columns, user);
	self.finish_columns(&columns, top_left, column_width);
	return user;
}

<*
 Add a Widget to this Ui at a location dependent on the current layout. Rust: `Ui::add`.

 The returned Response can be used to check for interactions, as well as adding tooltips using `on_hover_text`.

 See also `add_sized`, `place` and `put`.
*>
fn Response Ui.add(&self, Widget widget) => widget.ui(self);

<*
 Add a Widget to this Ui with a given size (centered and justified in it). Rust: `Ui::add_sized`.

 The widget will attempt to fit within the given size, but some widgets may overflow.

 To fill all remaining area, use `ui.add_sized(ui.available_size(), widget);`

 See also `add`, `place` and `put`.
*>
fn Response Ui.add_sized(&self, Vec2 size, Widget widget)
{
	Vec2 item_spacing = self.style.spacing.item_spacing;
	Rect frame_rect = self.placer.next_space(size, item_spacing);
	Rect rect = self.placer.justify_and_align(frame_rect, size);
	Ui child = self.new_child(ui_builder::new().max_rect(rect).layout(layout::centered_and_justified(self.placer.layout.main_dir)));
	Response r = widget.ui(&child);
	child.remember_min_rect();
	self.advance_cursor_after_rect(child.min_rect().union_(rect));
	return r;
}

<*
 Add a Widget to this Ui at a specific location (manual layout), centered and justified in it, without affecting
 this Ui's cursor. Rust: `Ui::place`.

 See also `add`, `add_sized` and `put`.
*>
fn Response Ui.place(&self, Rect max_rect, Widget widget)
{
	Ui child = self.new_child(ui_builder::new().max_rect(max_rect).layout(layout::centered_and_justified(TOP_DOWN)));
	Response r = widget.ui(&child);
	child.remember_min_rect();
	return r;
}

<*
 Add a Widget to this Ui at a specific location (manual layout), centered and justified in it, and advance the cursor
 past it. Rust: `Ui::put`.

 See also `add`, `add_sized` and `place`.
*>
fn Response Ui.put(&self, Rect max_rect, Widget widget)
{
	PutCall call = { widget, {} };
	self.scope_builder(ui_builder::new().max_rect(max_rect).layout(layout::centered_and_justified(TOP_DOWN)), fn (Ui* ui, void* data) {
		PutCall* c = data;
		c.response = c.widget.ui(ui);
	}, &call);
	return call.response;
}

struct PutCall @private
{
	Widget widget;
	Response response;
}

<*
 Add a single Widget that is possibly disabled, i.e. greyed out and non-interactive. Rust: `Ui::add_enabled`.

 If you call `add_enabled` from within an already disabled Ui, the widget will always be disabled, even if the
 `enabled` argument is true.

 See also `add_enabled_ui` and `is_enabled`.
*>
fn Response Ui.add_enabled(&self, bool enabled, Widget widget)
{
	if (!self.is_enabled() || enabled) return widget.ui(self);
	Painter old_painter = self.painter;
	self.disable();
	Response r = widget.ui(self);
	self.enabled = true;
	self.painter = old_painter;
	return r;
}

<*
 Add a single Widget that is possibly invisible. Rust: `Ui::add_visible`.

 An invisible widget still takes up the same space as if it were visible.

 If you call `add_visible` from within an already invisible Ui, the widget will always be invisible, even if the
 `visible` argument is true.

 See also `set_invisible` and `is_visible`.
*>
fn Response Ui.add_visible(&self, bool visible, Widget widget)
{
	if (!self.is_visible() || visible) return widget.ui(self);
	Painter old_painter = self.painter;
	bool old_enabled = self.enabled;
	self.set_invisible();
	Response r = widget.ui(self);
	self.painter = old_painter;
	self.enabled = old_enabled;
	return r;
}

<*
 Create something that can be drag-and-dropped. Rust: `Ui::dnd_drag_source`.

 The `id` needs to be globally unique.
 The payload is what will be dropped if the user starts dragging; it is copied (see `drag_and_drop::set_payload`).

 In contrast to `Response.dnd_set_drag_payload`, this function will paint the widget at the mouse cursor (on a
 tooltip layer) while the user is dragging.
*>
macro InnerResponse Ui.dnd_drag_source(&self, Id id, payload, UiFn add_contents, void* user = null)
{
	if (self.ctx.is_being_dragged(id))
	{
		drag_and_drop::set_payload(self.ctx, payload);
		LayerId layer_id = layer_id::new(TOOLTIP, id);
		InnerResponse r = self.scope_builder(ui_builder::new().layer_id(layer_id), add_contents, user);
		if (try pointer_pos = self.ctx.pointer_interact_pos())
		{
			Vec2 delta = pointer_pos - r.response.rect.center();
			self.ctx.transform_layer_shapes(layer_id, ts_transform::from_translation(delta));
		}
		return r;
	}
	InnerResponse r = self.scope(add_contents, user);
	Response dnd_response = self.interact(r.response.rect, id, SENSE_DRAG).on_hover_cursor(GRAB);
	return { r.inner, dnd_response.union_(r.response) };
}

<*
 Surround the given contents with a frame which changes colors when you can drop something onto it: a drop zone for
 drag-and-drop payloads of type `$Payload`.

 If a `$Payload` is released over it this frame, it is written to `*payload_out` (a `$Payload*`, may be null) and
 `*dropped_out` is set to true. Rust: `Ui::dnd_drop_zone` (returns `(InnerResponse, Option<Arc<Payload>>)`).

 The margins, corner radius and shadow of the given frame are always used.

 When nothing is being dragged, the frame's own fill and stroke are kept, unless the frame has no styling of its own
 (transparent fill and no visible stroke, e.g. a default Frame), in which case the inactive widget style is used, so
 the drop zone is still visible. During a drag, the fill and stroke are always replaced with the drop target visuals.
*>
macro InnerResponse Ui.dnd_drop_zone(&self, $Payload, Frame frame, UiFn add_contents, void* user = null, void* payload_out = null, bool* dropped_out = null)
{
	bool is_anything_being_dragged = drag_and_drop::has_any_payload(self.ctx);
	bool can_accept_what_is_being_dragged = drag_and_drop::has_payload_of_type(self.ctx, $Payload);
	FramePrepared prepared = frame.begin(self);
	add_contents(&prepared.content_ui, user);
	self.close_menu_requested |= prepared.content_ui.close_menu_requested;
	Response response = prepared.allocate_space(self);
	bool has_own_styling = prepared.frame.fill_ != color32::TRANSPARENT || !prepared.frame.stroke_.is_empty();
	if (is_anything_being_dragged || !has_own_styling)
	{
		WidgetVisuals style = can_accept_what_is_being_dragged && response.contains_pointer()
			? self.style.visuals.widgets.active : self.style.visuals.widgets.inactive;
		Color32 fill = style.bg_fill;
		Stroke stroke = style.bg_stroke;
		if (is_anything_being_dragged && !can_accept_what_is_being_dragged)
		{
			fill = self.style.visuals.disable(fill);
			stroke.color = self.style.visuals.disable(stroke.color);
		}
		prepared.frame.fill_ = fill;
		prepared.frame.stroke_ = stroke;
	}
	Rect frame_rect = prepared.frame_rect();
	if (self.is_rect_visible(frame_rect)) prepared.paint(&self.painter, frame_rect);
	if (dropped_out) *dropped_out = false;
	if (try payload = response.dnd_release_payload($Payload))
	{
		if (payload_out) *($Payload*)payload_out = payload;
		if (dropped_out) *dropped_out = true;
	}
	return { user, response };
}

<*
 Create a new scope and transform its contents (the shapes painted by `add_contents` on this Ui's layer) with
 `transform`. Rust: `Ui::with_visual_transform`.

 This only affects visuals, inputs will not be transformed. So this is mostly useful to create visual effects on
 interactions, e.g. scaling a button on hover / click.

 Use a layer transform on the context for a persistent transform that also affects inputs.
*>
fn InnerResponse Ui.with_visual_transform(&self, TSTransform transform, UiFn add_contents, void* user = null)
{
	PaintList* list = self.ctx.graphics_.entry(self.painter.layer_id);
	ShapeIdx start_idx = list.next_idx();
	InnerResponse r = self.scope_dyn(ui_builder::new(), add_contents, user);
	list = self.ctx.graphics_.entry(self.painter.layer_id);
	list.transform_range(start_idx, list.next_idx(), transform);
	return r;
}

<* Show where the next widget is going to be placed, for debugging. Rust: `Ui::debug_paint_cursor`. *>
fn void Ui.debug_paint_cursor(&self) => self.placer.debug_paint_cursor(&self.painter, "next");

// ---- convenience widgets

<* Show some text. Shortcut for adding a `label::new(text)`. See also `Label`. *>
fn Response Ui.label(&self, String text) => label::new(text).ui(self);
<* Show colored text. Shortcut for a label of `text` with `color`. *>
fn Response Ui.colored_label(&self, Color32 color, String text) => label::new(text).color(color).ui(self);
<* Show large text. Shortcut for a label with the heading text style (also strong in this port). *>
fn Response Ui.heading(&self, String text) => label::new(text).text_style(HEADING).strong().ui(self);
<* Show monospace (fixed width) text. Shortcut for a label with the monospace text style. *>
fn Response Ui.monospace(&self, String text) => label::new(text).text_style(MONOSPACE).ui(self);
<* Show small text. Shortcut for a label with the small text style. *>
fn Response Ui.small(&self, String text) => label::new(text).text_style(SMALL).ui(self);
<* Show text that stands out a bit (e.g. slightly brighter). Shortcut for a strong label. *>
fn Response Ui.strong(&self, String text) => label::new(text).strong().ui(self);
<* Show text that is weaker (fainter color). Shortcut for a weak label. *>
fn Response Ui.weak(&self, String text) => label::new(text).weak().ui(self);
<* Show text as monospace with a gray background. Shortcut for a code label. *>
fn Response Ui.code(&self, String text) => label::new(text).code().ui(self);
<* A label formatted into the frame allocator: `ui.labelf("Count: %d", n)`. *>
macro Response Ui.labelf(&self, String fmt, ...) => self.label(string::format(self.ctx.frame_alloc, fmt, ...$vaarg));
<*
 A clickable button. Usage: `if (ui.button("Click me").clicked()) { ... }`

 Shortcut for adding a `button::new(text)`. See also `Button`.
*>
fn Response Ui.button(&self, String text) => button::new(text).ui(self);
<*
 A button as small as normal body text. Usage: `if (ui.small_button("Click me").clicked()) { ... }`

 Shortcut for adding a `button::new(text).small()`.
*>
fn Response Ui.small_button(&self, String text) => button::new(text).small().ui(self);
<* Show a checkbox editing `checked`. See also `toggle_value`. *>
fn Response Ui.checkbox(&self, bool* checked, String text) => checkbox::new(checked, text).ui(self);
<* Acts like a checkbox, but looks like a selectable button. Click to toggle the bool. See also `checkbox`. *>
fn Response Ui.toggle_value(&self, bool* selected, String text)
{
	Response r = selectable_label::new(*selected, text).ui(self);
	if (r.clicked())
	{
		*selected = !*selected;
		r.mark_changed();
	}
	return r;
}
<* Show a radio button. Often you want to use `radio_value` instead. *>
fn Response Ui.radio(&self, bool selected, String text) => radio_button::new(selected, text).ui(self);
<* Show a label which can be selected or not. See also `toggle_value`. *>
fn Response Ui.selectable_label(&self, bool selected, String text) => selectable_label::new(selected, text).ui(self);
<* Link to a web page, showing the url. Shortcut for adding a `hyperlink::new(url)`. *>
fn Response Ui.hyperlink(&self, String url) => hyperlink::new(url).ui(self);
<* Link to a web page, showing `text`. Shortcut for adding a `hyperlink::new(url).text(text)`. *>
fn Response Ui.hyperlink_to(&self, String text, String url) => hyperlink::new(url).text(text).ui(self);
<* Text that looks like a hyperlink; handle `.clicked()` yourself. Shortcut for adding a `link::new(text)`. *>
fn Response Ui.link(&self, String text) => link::new(text).ui(self);
<* A dividing line. Shortcut for adding a default `Separator`. *>
fn Response Ui.separator(&self) => separator::new().ui(self);
<* A loading spinner. Shortcut for adding a `spinner::new()`. *>
fn Response Ui.spinner(&self) => spinner::new().ui(self);
<* Show a texture. *>
fn Response Ui.image(&self, TextureId texture_id, Vec2 size) => image::new(texture_id, size).ui(self);
<*
 Show an image from an image source, such as `egui::@include_image("a.png")`. Rust: `ui.image(source)`.

 This will do nothing unless you install some image loaders first! The easiest way to do this is via
 `egui_extras`' `install_image_loaders`.

 The loaders handle caching image data, sampled textures, etc. across frames, so calling this is immediate-mode safe.

 `@include_image` is often the most ergonomic, and the path will be resolved at compile time and embedded in the
 binary. When using a "file://" url on the other hand, you need to make sure the files can be found in the right spot
 at runtime!

 See also `Image`, `ImageSource`.
*>
fn Response Ui.image_source(&self, ImageSource source) => image::from_source(source).ui(self);
<* A bar filled to `progress` (0 to 1). *>
fn Response Ui.progress_bar(&self, float progress) => progress_bar::new(progress).ui(self);
<*
 A one-line text field editing `text` (a `TextBuffer` or `DString*`). Rust: `Ui::text_edit_singleline`.

 No newlines (`\n`) allowed. Pressing the enter key will result in the TextEdit losing focus
 (`response.lost_focus`). See also `TextEdit`.
*>
macro Response Ui.text_edit_singleline(&self, text) => text_edit::singleline(text).ui(self);
<*
 A TextEdit for multiple lines, editing `text` (a `TextBuffer` or `DString*`). Rust: `Ui::text_edit_multiline`.

 Pressing the enter key will create a new line. See also `TextEdit`.
*>
macro Response Ui.text_edit_multiline(&self, text) => text_edit::multiline(text).ui(self);
<* Show a button with the given color. If the user clicks the button, a full color picker is shown. *>
fn Response Ui.color_edit_button_srgba(&self, Color32* color) => color_picker::color_edit_button_srgba(self, color);

<*
 Show a radio button. It is selected if `*current == alternative`; if clicked, `alternative` is assigned to
 `*current`. `current` must point to an enum or integer.
*>
macro Response Ui.radio_value(&self, current, alternative, String text)
{
	Response r = self.radio(*current == alternative, text);
	if (r.clicked() && *current != alternative)
	{
		*current = alternative;
		r.mark_changed();
	}
	return r;
}

<*
 Show selectable text. It is selected if `*current == alternative`; if clicked, `alternative` is assigned to
 `*current`.

 Example: `ui.selectable_value(&my_enum, Enum.ALTERNATIVE, "Alternative")`.

 See also `toggle_value`.
*>
macro Response Ui.selectable_value(&self, current, alternative, String text)
{
	Response r = self.selectable_label(*current == alternative, text);
	if (r.clicked() && *current != alternative)
	{
		*current = alternative;
		r.mark_changed();
	}
	return r;
}

<*
 A CollapsingHeader that starts out collapsed, with a body that is only shown when open.

 The name must be unique within the current parent, or you need to use `CollapsingHeader.id_salt`.
*>
fn CollapsingResponse Ui.collapsing(&self, String heading, UiFn add_body, void* user = null)
	=> collapsing_header::new(heading).show(self, add_body, user);

<*
 Create a menu button that when clicked will show the given menu.

 If called from within a menu this will instead create a button for a sub-menu.

 See also: `close` and `Response.context_menu`.
*>
fn InnerResponse Ui.menu_button(&self, String title, UiFn add_contents, void* user = null)
	=> menu_button::new(title).ui(self, add_contents, user);

<*
 Create a menu button with an image that when clicked will show the given menu (a popup below it, toggled by
 clicking). Inside a menu it is not a sub-menu item (this port's `MenuButton` only has text buttons).
 Rust: `Ui::menu_image_button`.

 See also: `close` and `Response.context_menu`.
*>
fn InnerResponse Ui.menu_image_button(&self, Image image, UiFn add_contents, void* user = null)
{
	Response r = button::opt_image_and_text(&image, null).ui(self);
	(void)popup::from_toggle_button_response(&r).show(add_contents, user);
	return { user, r };
}

<*
 Create a menu button with an image and a text (right of the image) that when clicked will show the given menu.
 Like `menu_image_button`. Rust: `Ui::menu_image_text_button`.

 See also: `close` and `Response.context_menu`.
*>
fn InnerResponse Ui.menu_image_text_button(&self, Image image, WidgetText title, UiFn add_contents, void* user = null)
{
	Response r = button::opt_image_and_text(&image, &title).ui(self);
	(void)popup::from_toggle_button_response(&r).show(add_contents, user);
	return { user, r };
}

<* Close the menu (or popup) this Ui is in. *>
fn void Ui.close_menu(&self)
{
	self.close_menu_requested = true;
	self.ctx.memory().close_popup();
}

// ---- trailing-block macro versions (C3 idiom), e.g.  ui.@horizontal(; Ui* h) { h.label("a"); };

<* Block form of `horizontal`: `ui.@horizontal(; Ui* h) { h.label("a"); };` *>
macro void Ui.@horizontal(&self; @body(Ui* ui))
{
	Vec2 size = { self.available_size_before_wrap().x, self.style.spacing.interact_size.y };
	Vec2 item_spacing = self.style.spacing.item_spacing;
	Rect frame_rect = self.placer.next_space(size, item_spacing);
	Rect child_rect = self.placer.justify_and_align(frame_rect, size);
	ulong salt = self.next_auto_id_salt;
	Ui child = self.new_child(ui_builder::new().max_rect(child_rect).layout(self.horizontal_layout()));
	self.next_auto_id_salt = salt;
	@body(&child);
	self.advance_cursor_after_rect(child.remember_min_rect().rect);
}

<* Block form of `vertical`. *>
macro void Ui.@vertical(&self; @body(Ui* ui))
{
	ulong salt = self.next_auto_id_salt;
	Ui child = self.new_child(ui_builder::new().layout(layout::top_down(MIN)));
	self.next_auto_id_salt = salt;
	@body(&child);
	self.advance_cursor_after_rect(child.remember_min_rect().rect);
}

<*
 Block form of `scope_builder`: run the body in a child Ui built from `ui_builder` and return its response.
 `ui.@scope_builder(ui_builder::new().id_salt("x"); Ui* s) { s.label("a"); };`
*>
macro Response Ui.@scope_builder(&self, UiBuilder ui_builder; @body(Ui* ui))
{
	ulong salt = self.next_auto_id_salt;
	Ui child = self.new_child(ui_builder);
	self.next_auto_id_salt = salt; // `scope` increments the auto id only once, like `allocate_space`
	@body(&child);
	self.close_menu_requested |= child.close_menu_requested;
	Response response = child.remember_min_rect();
	self.advance_cursor_after_rect(response.rect);
	return response;
}

<* Block form of `scope`: `ui.@scope(; Ui* s) { s.style.spacing.item_spacing.y = 0; s.label("a"); };` *>
macro Response Ui.@scope(&self; @body(Ui* ui))
{
	return self.@scope_builder(ui_builder::new(); Ui* child) { @body(child); };
}

<* Block form of `push_id`: `ui.@push_id("row 3"; Ui* r) { r.button("x"); };` *>
macro Response Ui.@push_id(&self, id_salt; @body(Ui* ui))
{
	return self.@scope_builder(ui_builder::new().id_salt(id_salt); Ui* child) { @body(child); };
}

<* Block form of `horizontal_wrapped`: `ui.@horizontal_wrapped(; Ui* h) { h.label("a"); };` *>
macro Response Ui.@horizontal_wrapped(&self; @body(Ui* ui))
{
	Vec2 size = { self.available_size_before_wrap().x, self.style.spacing.interact_size.y };
	Vec2 item_spacing = self.style.spacing.item_spacing;
	Rect frame_rect = self.placer.next_space(size, item_spacing);
	Rect child_rect = self.placer.justify_and_align(frame_rect, size);
	return self.@scope_builder(ui_builder::new().max_rect(child_rect).layout(self.horizontal_layout().with_main_wrap(true)); Ui* child) { @body(child); };
}

<* Constructors of `Ui` (Rust: `Ui::...`). *>
module egui::ui;
import egui, emath, ecolor, epaint, std::math @norecurse;

<*
 A root Ui for a layer, e.g. in an Area or a Panel, at `max_rect` and clipped to `clip_rect`, with the scope id
 `id`. Rust: `Ui::new(ctx, id, UiBuilder::new().layer_id(..).max_rect(..))` (see `from_builder`).
*>
fn Ui new(Context* ctx, LayerId layer_id, Id id, Rect max_rect, Rect clip_rect)
{
	Ui ui = from_builder(ctx, id, ui_builder::new().layer_id(layer_id).max_rect(max_rect));
	ui.painter.clip_rect = clip_rect;
	return ui;
}

<*
 Create a new top-level Ui configured by a UiBuilder (default layer: background; default rect: the content rect; the
 builder must not have an id source). Rust: `Ui::new`.

 Normally you would not use this directly, but instead use a Panel, CentralPanel, Window or Area.
*>
fn Ui from_builder(Context* ctx, Id scope_id, UiBuilder ui_builder)
{
	LayerId layer_id = ui_builder.has_layer_id ? ui_builder.layer_id_ : layer_id::background();
	Rect max_rect = ui_builder.has_max_rect ? ui_builder.max_rect_ : ctx.content_rect();
	Layout layout = ui_builder.has_layout ? ui_builder.layout_ : layout::default_();
	bool disabled = ui_builder.disabled_ || ui_builder.invisible_;
	Sense sense = ui_builder.has_sense ? ui_builder.sense_ : egui::SENSE_HOVER;
	Placer placer = placer::new(max_rect, layout);
	Allocator alloc = ctx.frame_alloc.ptr ? ctx.frame_alloc : tmem;
	UiStack* stack = alloc::new(alloc, UiStack);
	*stack = {
		.unique_id = scope_id,
		.scope_id = scope_id,
		.layout_direction = layout.main_dir,
		.info = ui_builder.ui_stack_info_,
		.min_rect = placer.min_rect(),
		.max_rect = placer.max_rect(),
		.classes = ui_builder.classes.with_class(class::ROOT),
	};
	Ui ui = {
		.id = scope_id,
		.unique_id_ = scope_id,
		.next_auto_id_salt = (ulong)scope_id.with("auto"),
		.ctx = ctx,
		.painter = painter::new(ctx, layer_id, max_rect),
		.style = ui_builder.style_ ? *ui_builder.style_ : ctx.style,
		.placer = placer,
		.enabled = true,
		.sizing_pass_ = ui_builder.has_sizing_pass && ui_builder.sizing_pass_,
		.stack_ = stack,
		.sense = sense,
	};
	if (!ui_builder.accessibility_parent_.is_null()) ctx.register_accesskit_parent(ui.unique_id_, ui_builder.accessibility_parent_);
	ui.register_self(scope_id, !ui_builder.invisible_); // Rust: `visible: !invisible && ui.is_visible()`
	ui.apply_builder_accessibility(&ui_builder);
	if (disabled) ui.disable();
	if (ui_builder.invisible_) ui.set_invisible();
	return ui;
}
